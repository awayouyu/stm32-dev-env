# STM32 environment self-check (ASCII output so Windows PowerShell 5.1 shows it correctly)
$ErrorActionPreference = 'SilentlyContinue'
$root = Split-Path -Parent $PSScriptRoot

$toolsRoot = if ($env:STM32_TOOLS_ROOT) { $env:STM32_TOOLS_ROOT.TrimEnd('\') } else { 'C:\ST' }
$gcc    = Join-Path $toolsRoot 'gcc-arm\bin\arm-none-eabi-gcc.exe'
$gdb    = Join-Path $toolsRoot 'gcc-arm\bin\arm-none-eabi-gdb.exe'
$cmake  = Join-Path $toolsRoot 'tools\cmake\bin\cmake.exe'
$ninja  = Join-Path $toolsRoot 'tools\ninja\ninja.exe'
$openocd = Join-Path $toolsRoot 'openocd\bin\openocd.exe'

function Get-VersionLine {
    param([string]$Exe, [string[]]$Arguments)
    if (-not (Test-Path -LiteralPath $Exe)) { return 'MISSING' }
    $lines = @(& $Exe @Arguments 2>&1 | ForEach-Object { "$_" })
    $line = $lines | Where-Object { $_ -and $_.Trim() } | Select-Object -First 1
    if ($line) { return $line.Trim() }
    return 'UNKNOWN'
}

$openocdVersion = 'MISSING'
if (Test-Path -LiteralPath $openocd) {
    $openocdVersion = (cmd /c "`"$openocd`" --version 2>&1" | Where-Object { $_ } | Select-Object -First 1)
}

Write-Host ''
Write-Host '=== STM32 toolchain ===' -ForegroundColor Cyan
'{0,-10} {1}' -f 'GCC',   (Get-VersionLine $gcc @('--version'))
'{0,-10} {1}' -f 'GDB',   (Get-VersionLine $gdb @('--version'))
'{0,-10} {1}' -f 'CMake', (Get-VersionLine $cmake @('--version'))
'{0,-10} {1}' -f 'Ninja', (Get-VersionLine $ninja @('--version'))
'{0,-10} {1}' -f 'OpenOCD', $openocdVersion

Write-Host ''
Write-Host '=== Workspace projects ===' -ForegroundColor Cyan
$excluded = @('cmake', 'tools', 'build', '.vscode', '.git', 'dsh-plugins')
$projectDirs = New-Object System.Collections.Generic.List[string]

Get-ChildItem -LiteralPath $root -Directory | Where-Object {
    $_.Name -notin $excluded -and (Test-Path -LiteralPath (Join-Path $_.FullName 'CMakeLists.txt'))
} | ForEach-Object { $projectDirs.Add($_.FullName) }

Get-ChildItem -LiteralPath $root -Recurse -File -Filter '*.ioc' -ErrorAction SilentlyContinue | ForEach-Object {
    $rel = $_.FullName.Substring($root.Length + 1)
    $top = ($rel -split '[\\/]')[0]
    if ($top -notin $excluded) { $projectDirs.Add($_.DirectoryName) }
}

$projectDirs = @($projectDirs | Sort-Object -Unique)
if ($projectDirs.Count -eq 0) {
    Write-Host '  (none) - put a CubeMX project in a subfolder and add CMakeLists.txt' -ForegroundColor Yellow
}
else {
    foreach ($d in $projectDirs) {
        $rel = $d.Substring($root.Length + 1)
        $cm = Join-Path $d 'CMakeLists.txt'
        if (-not (Test-Path -LiteralPath $cm)) {
            Write-Host ("  + " + $rel + "  [missing CMakeLists.txt]") -ForegroundColor Yellow
            continue
        }
        $txt = [System.IO.File]::ReadAllText($cm, [System.Text.Encoding]::UTF8)
        if ($txt -match 'stm32_cube_project\s*\(') {
            $kind = 'unified'
        }
        elseif (Test-Path -LiteralPath (Join-Path $d 'CMakePresets.json')) {
            $kind = 'standalone'
        }
        else {
            $kind = 'unsupported'
        }
        Write-Host ("  + " + $rel + "  [" + $kind + "]")
    }
}

$cache = Join-Path $root 'build\Debug\CMakeCache.txt'
$marker = Join-Path $root 'build\active-project.json'
$active = ''
if (Test-Path -LiteralPath $marker) {
    try { $active = (Get-Content -LiteralPath $marker -Raw -Encoding UTF8 | ConvertFrom-Json).Target } catch { }
}
if (-not $active -and (Test-Path -LiteralPath $cache)) {
    $m = Select-String -LiteralPath $cache -Pattern '^STM32_ACTIVE_TARGET:STRING=(.*)$' | Select-Object -First 1
    if ($m) { $active = $m.Matches[0].Groups[1].Value }
}
Write-Host ("  selected project: " + $(if ($active) { $active } else { '(not selected)' }))

Write-Host ''
Write-Host '=== Build output ===' -ForegroundColor Cyan
$fw = Join-Path $root 'build\Debug\firmware.elf'
if (Test-Path -LiteralPath $fw) {
    $f = Get-Item -LiteralPath $fw
    Write-Host ("  firmware.elf : {0:N0} bytes, {1}" -f $f.Length, $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))
}
else {
    Write-Host '  firmware.elf : not built yet (Ctrl+Shift+B)' -ForegroundColor Yellow
}

Write-Host ''
Write-Host '=== Debug probes ===' -ForegroundColor Cyan
$stlink = Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.FriendlyName -match 'ST-?Link' }
if ($stlink) {
    $stlink | ForEach-Object { Write-Host ("  ST-Link      : " + $_.FriendlyName + " (" + $_.Status + ")") }
}
else {
    Write-Host '  ST-Link      : not detected' -ForegroundColor Yellow
}

$dapAll = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -match 'VID_0ABC&PID_5720' })
$dap = @($dapAll | Where-Object { $_.InstanceId -notmatch '&MI_' }) | Select-Object -First 1
if (-not $dap) { $dap = $dapAll | Select-Object -First 1 }
if ($dap) {
    $dapName = if ($dap.InstanceId -match 'CT117E_M4') { 'CT117E_M4' } else { $dap.FriendlyName }
    Write-Host ("  USB DAP-Link : " + $dapName + " (" + $dap.Status + ")")
}
else {
    Write-Host '  USB DAP-Link : not detected' -ForegroundColor Yellow
}

Write-Host ''
Write-Host '=== SVD ===' -ForegroundColor Cyan
foreach ($name in @('STM32G431.svd', 'STM32F103.svd')) {
    $svd = Join-Path (Join-Path $toolsRoot 'svd') $name
    if (Test-Path -LiteralPath $svd) { Write-Host ("  " + $name + " : OK") }
    else { Write-Host ("  " + $name + " : missing") -ForegroundColor Yellow }
}

Write-Host ''
Write-Host 'Next: tasks "STM32: select project and build", "STM32: select project and flash (ST-Link / USB DAP-Link)".' -ForegroundColor Green
Write-Host ''
