# STM32 project selector: list / build / flash one project.
#
#   powershell -File tools\STM32.ps1 list
#   powershell -File tools\STM32.ps1 build  -Project ADC_NTC
#   powershell -File tools\STM32.ps1 flash  -Project LED -Method dap
#   powershell -File tools\STM32.ps1 flash  -Project Aaaaaa.CODE\ADC_NTC -Method stlink
#   powershell -File tools\STM32.ps1 reset  -Current -Method dap
#   powershell -File tools\STM32.ps1 build  -Current     # build the last selected project
#
# Flashing methods: stlink (default, interface/stlink.cfg)
#                   dap    (CMSIS-DAP, interface/cmsis-dap.cfg)
#
# Two project kinds are supported:
#   unified    CMakeLists.txt contains stm32_cube_project()  -> built in workspace build/Debug
#   standalone CubeMX generated CMake project (CMakePresets.json + cmake/) -> built in its own folder
# Either way the selected ELF is published as build/Debug/firmware.elf.
param(
    [Parameter(Position = 0)]
    [ValidateSet('list', 'build', 'flash', 'reset')]
    [string]$Action = 'list',

    [string]$Project,

    [switch]$Current,

    [ValidateSet('stlink', 'dap')]
    [string]$Method = 'stlink',

    [switch]$AskMethod,

    [string]$OpenOcdTarget,

    [string]$Interface = ''
)

$ErrorActionPreference = 'Stop'

$root       = Split-Path -Parent $PSScriptRoot
# 工具链根目录：默认 C:\ST（STM32CubeIDE 默认安装位置），可用 STM32_TOOLS_ROOT 覆盖
$toolsRoot  = if ($env:STM32_TOOLS_ROOT) { $env:STM32_TOOLS_ROOT.TrimEnd('\') } else { 'C:\ST' }
$cmake      = Join-Path $toolsRoot 'tools\cmake\bin\cmake.exe'
$openocd    = Join-Path $toolsRoot 'openocd\bin\openocd.exe'
$ocdScripts = Join-Path $toolsRoot 'openocd\openocd\scripts'
$buildDir   = Join-Path $root 'build\Debug'
$firmware   = Join-Path $buildDir 'firmware.elf'
$marker     = Join-Path $root 'build\active-project.json'
$cache      = Join-Path $buildDir 'CMakeCache.txt'

# Tools are used by both unified and standalone builds.
$env:PATH = (Join-Path $toolsRoot 'gcc-arm\bin') + ';' +
            (Join-Path $toolsRoot 'tools\cmake\bin') + ';' +
            (Join-Path $toolsRoot 'tools\ninja') + ';' +
            (Join-Path $toolsRoot 'openocd\bin') + ';' + $env:PATH

function Get-ActiveTarget {
    if (-not (Test-Path -LiteralPath $cache)) { return '' }
    $m = Select-String -LiteralPath $cache -Pattern '^STM32_ACTIVE_TARGET:STRING=(.*)$' | Select-Object -First 1
    if ($m) { return $m.Matches[0].Groups[1].Value }
    return ''
}

function Get-InterfaceForMethod {
    param([string]$Name)
    switch ($Name) {
        'stlink' { return 'interface/stlink.cfg' }
        'dap'    { return 'interface/cmsis-dap.cfg' }
        default  { throw "Unknown flashing method: $Name" }
    }
}

function Select-Method {
    Write-Host ''
    Write-Host 'Select flashing method:' -ForegroundColor Cyan
    Write-Host '  [1] ST-Link'
    Write-Host '  [2] USB DAP-Link (CMSIS-DAP)'
    $sel = Read-Host 'Method (Enter = ST-Link)'
    if ([string]::IsNullOrWhiteSpace($sel)) { return 'stlink' }
    switch ($sel.Trim()) {
        '1' { return 'stlink' }
        '2' { return 'dap' }
        default { throw "Invalid method selection: $sel" }
    }
}

function Get-Marker {
    if (-not (Test-Path -LiteralPath $marker)) { return $null }
    try {
        return [System.IO.File]::ReadAllText($marker, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    } catch {
        return $null
    }
}

function Write-Marker {
    param($ProjectInfo)
    $dir = Split-Path -Parent $marker
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $obj = [pscustomobject]@{
        Name   = $ProjectInfo.Name
        Target = $ProjectInfo.Target
        Kind   = $ProjectInfo.Kind
        Dir    = $ProjectInfo.Dir
    }
    $json = $obj | ConvertTo-Json -Compress
    [System.IO.File]::WriteAllText($marker, $json, (New-Object System.Text.UTF8Encoding($false)))
}

function Get-Projects {
    $excluded = @('build', 'cmake', 'tools', '.vscode', '.git', 'dsh-plugins')
    $markerInfo = Get-Marker
    $activeCache = Get-ActiveTarget
    $result = New-Object System.Collections.Generic.List[object]

    Get-ChildItem -LiteralPath $root -Recurse -File -Filter '*.ioc' -ErrorAction SilentlyContinue | ForEach-Object {
        $rel = $_.FullName.Substring($root.Length + 1)
        $top = ($rel -split '[\\/]')[0]
        if ($top -in $excluded) { return }
        if ($rel -match '(^|\\)build(\\|$)') { return }

        $dir = $_.DirectoryName
        $cmakeLists = Join-Path $dir 'CMakeLists.txt'
        if (-not (Test-Path -LiteralPath $cmakeLists)) { return }

        $text = [System.IO.File]::ReadAllText($cmakeLists, [System.Text.Encoding]::UTF8)
        $helper = [regex]::Match($text, 'stm32_cube_project\s*\(\s*([A-Za-z0-9_.\-]+)')

        if ($helper.Success) {
            $kind = 'unified'
            $target = $helper.Groups[1].Value
        }
        else {
            $hasPresets = Test-Path -LiteralPath (Join-Path $dir 'CMakePresets.json')
            $hasCMakeDir = Test-Path -LiteralPath (Join-Path $dir 'cmake')
            if ($hasPresets -and $hasCMakeDir) { $kind = 'standalone' } else { $kind = 'unsupported' }

            $pm = [regex]::Match($text, 'set\s*\(\s*CMAKE_PROJECT_NAME\s+([A-Za-z0-9_.\-]+)')
            if (-not $pm.Success) { $pm = [regex]::Match($text, 'project\s*\(\s*([A-Za-z0-9_.\-]+)') }
            if ($pm.Success) { $target = $pm.Groups[1].Value } else { $target = $_.BaseName }
        }

        $family = ''
        $iocText = [System.IO.File]::ReadAllText($_.FullName, [System.Text.Encoding]::UTF8)
        $fm = [regex]::Match($iocText, '(?m)^Mcu\.Family=(.+)$')
        if ($fm.Success) { $family = $fm.Groups[1].Value.Trim() }

        $isActive = $false
        if ($markerInfo -and $markerInfo.Dir) {
            $isActive = ($markerInfo.Dir -eq $dir)
        }
        elseif ($activeCache) {
            $isActive = ($target -eq $activeCache)
        }

        $result.Add([pscustomobject]@{
            Name   = (Split-Path $dir -Leaf)
            Target = $target
            Dir    = $dir
            RelDir = $dir.Substring($root.Length + 1)
            Family = $family
            Kind   = $kind
            Active = $isActive
        })
    }

    return @($result | Sort-Object Target)
}

function Show-Projects {
    param($Projects)
    Write-Host ''
    Write-Host 'Projects in this workspace:' -ForegroundColor Cyan
    $i = 0
    foreach ($p in $Projects) {
        $i++
        $mark = ''
        if ($p.Active) { $mark = '  <== current' }
        $warn = ''
        if ($p.Kind -eq 'unsupported') { $warn = '  [unsupported CMakeLists]' }
        Write-Host ("  [{0}] {1,-18} target={2,-18} {3,-9} {4,-10} {5}{6}{7}" -f $i, $p.Name, $p.Target, $p.Family, $p.Kind, $p.RelDir, $warn, $mark)
    }
    Write-Host ''
}

function Select-Project {
    param($Projects, [string]$Name, [switch]$UseCurrent)

    if ($UseCurrent) {
        $m = Get-Marker
        if ($m -and $m.Dir) {
            $hit = @($Projects | Where-Object { $_.Dir -eq $m.Dir })
            if ($hit.Count -eq 1) { return $hit[0] }
        }
        $active = Get-ActiveTarget
        if ($active) {
            $hit = @($Projects | Where-Object { $_.Target -eq $active })
            if ($hit.Count -eq 1) { return $hit[0] }
        }
        return $Projects[0]
    }

    if ($Name) {
        $candidate = $Name
        if (-not [System.IO.Path]::IsPathRooted($Name)) {
            $candidate = Join-Path $root $Name
        }
        $resolved = ''
        try { $resolved = (Resolve-Path -LiteralPath $candidate -ErrorAction Stop).Path } catch { }

        $hits = @($Projects | Where-Object {
            $_.Target -eq $Name -or $_.Name -eq $Name -or
            ($resolved -and $_.Dir -eq $resolved) -or
            $_.Dir.EndsWith('\' + $Name, [System.StringComparison]::OrdinalIgnoreCase)
        })
        if ($hits.Count -eq 1) { return $hits[0] }
        if ($hits.Count -gt 1) {
            throw "Project '$Name' matches multiple folders. Use a target name."
        }
        throw "Project '$Name' not found. Run 'powershell -File tools\STM32.ps1 list'."
    }

    if ($Projects.Count -eq 1) { return $Projects[0] }
    Show-Projects $Projects
    $sel = Read-Host 'Select project number (Enter = current project)'
    if ([string]::IsNullOrWhiteSpace($sel)) {
        $cur = @($Projects | Where-Object { $_.Active }) | Select-Object -First 1
        if ($cur) { return $cur }
        return $Projects[0]
    }
    $idx = 0
    if (-not [int]::TryParse($sel, [ref]$idx) -or $idx -lt 1 -or $idx -gt $Projects.Count) {
        throw "Invalid selection: $sel"
    }
    return $Projects[$idx - 1]
}

function Get-OpenOcdTarget {
    param([string]$Family, [string]$Override)
    if ($Override) { return $Override }
    switch -Regex ($Family) {
        '^STM32F0$' { return 'target/stm32f0x.cfg' }
        '^STM32F1$' { return 'target/stm32f1x.cfg' }
        '^STM32F2$' { return 'target/stm32f2x.cfg' }
        '^STM32F3$' { return 'target/stm32f3x.cfg' }
        '^STM32F4$' { return 'target/stm32f4x.cfg' }
        '^STM32F7$' { return 'target/stm32f7x.cfg' }
        '^STM32G0$' { return 'target/stm32g0x.cfg' }
        '^STM32G4$' { return 'target/stm32g4x.cfg' }
        '^STM32L0$' { return 'target/stm32l0x.cfg' }
        '^STM32L1$' { return 'target/stm32l1x.cfg' }
        '^STM32L4$' { return 'target/stm32l4x.cfg' }
        '^STM32L5$' { return 'target/stm32l5x.cfg' }
        '^STM32H7$' { return 'target/stm32h7x.cfg' }
        '^STM32WB$' { return 'target/stm32wbx.cfg' }
        '^STM32WL$' { return 'target/stm32wlx.cfg' }
        default { throw "Unknown chip family '$Family'. Pass -OpenOcdTarget target/stm32xxx.cfg." }
    }
}

function Get-CompileCommandEntries {
    param([string]$Path)
    $list = New-Object System.Collections.Generic.List[object]
    try {
        $parsed = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    } catch {
        return $list
    }
    foreach ($item in @($parsed)) {
        if ($item -is [System.Array]) {
            foreach ($sub in $item) { if ($sub.file) { $list.Add($sub) } }
        }
        elseif ($item.file) {
            $list.Add($item)
        }
    }
    return $list
}

function Update-CompileCommands {
    $combined = Join-Path $root 'build\compile_commands.json'
    $files = @(Get-ChildItem -LiteralPath $root -Recurse -File -Filter 'compile_commands.json' -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -ne $combined })

    $seen = New-Object 'System.Collections.Generic.HashSet[string]'
    $merged = New-Object System.Collections.Generic.List[object]
    foreach ($f in $files) {
        foreach ($e in (Get-CompileCommandEntries $f.FullName)) {
            if ($e.file -and $seen.Add($e.file)) { $merged.Add($e) }
        }
    }
    if ($merged.Count -eq 0) {
        $json = '[]'
    }
    else {
        $json = ConvertTo-Json -InputObject $merged.ToArray() -Depth 8 -Compress
        if ($merged.Count -eq 1) { $json = "[$json]" }
    }

    $dir = Split-Path -Parent $combined
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [System.IO.File]::WriteAllText($combined, $json, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host "[STM32] compile_commands.json updated ($($merged.Count) entries)" -ForegroundColor DarkGray
}

function Build-Project {
    param($ProjectInfo)

    if ($ProjectInfo.Kind -eq 'unsupported') {
        throw "Project '$($ProjectInfo.Name)' has no supported CMake integration. See docs/新建工程指南.md."
    }

    Write-Host ''
    Write-Host "[STM32] Project : $($ProjectInfo.Name)" -ForegroundColor Green
    Write-Host "[STM32] Target  : $($ProjectInfo.Target) ($($ProjectInfo.Kind))"
    Write-Host "[STM32] Folder  : $($ProjectInfo.Dir)"
    Write-Host ''

    if ($ProjectInfo.Kind -eq 'unified') {
        & $cmake --preset debug "-DSTM32_ACTIVE_TARGET=$($ProjectInfo.Target)"
        if ($LASTEXITCODE -ne 0) { throw "CMake configure failed (exit $LASTEXITCODE)." }

        # 'firmware' depends on the active target, so only this project is compiled.
        & $cmake --build --preset debug --target firmware
        if ($LASTEXITCODE -ne 0) { throw "Build failed (exit $LASTEXITCODE)." }
    }
    else {
        Push-Location $ProjectInfo.Dir
        try {
            & $cmake --preset Debug
            if ($LASTEXITCODE -ne 0) { throw "CMake configure failed (exit $LASTEXITCODE)." }

            & $cmake --build --preset Debug
            if ($LASTEXITCODE -ne 0) { throw "Build failed (exit $LASTEXITCODE)." }
        }
        finally {
            Pop-Location
        }

        $elf = Join-Path $ProjectInfo.Dir "build\Debug\$($ProjectInfo.Target).elf"
        if (-not (Test-Path -LiteralPath $elf)) {
            $candidate = Get-ChildItem -LiteralPath (Join-Path $ProjectInfo.Dir 'build\Debug') -Filter '*.elf' -File -ErrorAction SilentlyContinue | Select-Object -First 1
            if (-not $candidate) { throw "Build finished but no .elf was found in $($ProjectInfo.Dir)\build\Debug." }
            $elf = $candidate.FullName
        }

        if (-not (Test-Path -LiteralPath $buildDir)) { New-Item -ItemType Directory -Path $buildDir -Force | Out-Null }
        Copy-Item -LiteralPath $elf -Destination $firmware -Force
    }

    Update-CompileCommands

    if (-not (Test-Path -LiteralPath $firmware)) { throw "firmware.elf is missing after build." }

    Write-Marker $ProjectInfo
    $size = (Get-Item -LiteralPath $firmware).Length
    Write-Host ''
    Write-Host "[STM32] firmware.elf ready: $firmware ($size bytes)" -ForegroundColor Green
}

$projects = @(Get-Projects)
if ($projects.Count -eq 0) {
    Write-Host 'No STM32 projects found (.ioc + CMakeLists.txt in the same folder).' -ForegroundColor Yellow
    exit 1
}

try {
    switch ($Action) {
        'list' {
            Show-Projects $projects
        }
        'build' {
            $p = Select-Project $projects $Project -UseCurrent:$Current
            Build-Project $p
            Write-Host '[STM32] Done. Press F5 to debug this project.' -ForegroundColor Green
        }
        'flash' {
            if ($AskMethod) { $Method = Select-Method }
            $p = Select-Project $projects $Project -UseCurrent:$Current
            Build-Project $p

            $ocdTarget = Get-OpenOcdTarget -Family $p.Family -Override $OpenOcdTarget
            $cfgPath = Join-Path $ocdScripts $ocdTarget
            if (-not (Test-Path -LiteralPath $cfgPath)) { throw "OpenOCD target config not found: $cfgPath" }

            $iface = if ($Interface) { $Interface } else { Get-InterfaceForMethod $Method }
            $ifacePath = Join-Path $ocdScripts $iface
            if (-not (Test-Path -LiteralPath $ifacePath)) { throw "OpenOCD interface config not found: $ifacePath" }
            $label = if ($iface -match 'cmsis-dap') { 'USB DAP-Link (CMSIS-DAP)' } elseif ($iface -match 'stlink') { 'ST-Link' } else { $iface }

            $elf = $firmware.Replace('\', '/')
            Write-Host ''
            Write-Host "[STM32] Method: $label"
            Write-Host "[STM32] Flashing $($p.Target) via $ocdTarget ..." -ForegroundColor Green
            & $openocd -s $ocdScripts -f $iface -f $ocdTarget -c "program `"$elf`" verify reset exit"
            if ($LASTEXITCODE -ne 0) { throw "OpenOCD failed (exit $LASTEXITCODE)." }
            Write-Host '[STM32] Flash OK.' -ForegroundColor Green
        }
        'reset' {
            if ($AskMethod) { $Method = Select-Method }
            $p = Select-Project $projects $Project -UseCurrent:$Current

            $ocdTarget = Get-OpenOcdTarget -Family $p.Family -Override $OpenOcdTarget
            $cfgPath = Join-Path $ocdScripts $ocdTarget
            if (-not (Test-Path -LiteralPath $cfgPath)) { throw "OpenOCD target config not found: $cfgPath" }

            $iface = if ($Interface) { $Interface } else { Get-InterfaceForMethod $Method }
            $ifacePath = Join-Path $ocdScripts $iface
            if (-not (Test-Path -LiteralPath $ifacePath)) { throw "OpenOCD interface config not found: $ifacePath" }
            $label = if ($iface -match 'cmsis-dap') { 'USB DAP-Link (CMSIS-DAP)' } elseif ($iface -match 'stlink') { 'ST-Link' } else { $iface }

            Write-Host "[STM32] Reset $($p.Target) via $label ..." -ForegroundColor Green
            & $openocd -s $ocdScripts -f $iface -f $ocdTarget -c "init; reset run; shutdown"
            if ($LASTEXITCODE -ne 0) { throw "OpenOCD failed (exit $LASTEXITCODE)." }
            Write-Host '[STM32] Reset OK.' -ForegroundColor Green
        }
    }
}
catch {
    Write-Host ''
    Write-Host ("[STM32] ERROR: " + $_.Exception.Message) -ForegroundColor Red
    exit 1
}
