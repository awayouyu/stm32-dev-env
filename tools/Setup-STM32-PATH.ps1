<#
.SYNOPSIS
    将 STM32 工具链永久加入当前用户的 PATH（可选）。

.DESCRIPTION
    仅修改 HKCU 用户环境变量，不需要管理员权限，不影响系统级 PATH。
    VS Code 工作区本身已内置路径，不运行本脚本也能正常编译/烧录/调试；
    只有在你希望「任意终端」都能直接使用 arm-none-eabi-gcc / cmake / ninja /
    openocd 时才需要执行。

.PARAMETER Remove
    移除本脚本添加的路径。

.EXAMPLE
    .\tools\Setup-STM32-PATH.ps1

.EXAMPLE
    .\tools\Setup-STM32-PATH.ps1 -Remove
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [switch]$Remove,
    [string]$Root = $(if ($env:STM32_TOOLS_ROOT) { $env:STM32_TOOLS_ROOT } else { 'C:\ST' })
)

$ErrorActionPreference = 'Stop'

$entries = @(
    (Join-Path $Root 'gcc-arm\bin'),
    (Join-Path $Root 'openocd\bin'),
    (Join-Path $Root 'tools\cmake\bin'),
    (Join-Path $Root 'tools\ninja')
)

foreach ($e in $entries) {
    if (-not (Test-Path -LiteralPath $e)) {
        Write-Warning "路径不存在：$e（仍会写入 PATH，请确认工具链版本）"
    }
}

$current = [Environment]::GetEnvironmentVariable('PATH', 'User')
if ([string]::IsNullOrEmpty($current)) { $current = '' }

$parts = @($current -split ';' | Where-Object { $_ -ne '' } | ForEach-Object { $_.TrimEnd('\') })

if ($Remove) {
    $new = @($parts | Where-Object { $entries -notcontains $_ })
    $action = '移除 STM32 工具链路径'
}
else {
    $new = @($parts)
    foreach ($e in $entries) {
        if ($new -notcontains $e) { $new += $e }
    }
    $action = '追加 STM32 工具链路径'
}

$joined = $new -join ';'
if ($joined -eq ($parts -join ';')) {
    Write-Host '用户 PATH 已是最新，无需更改。'
    return
}

if ($PSCmdlet.ShouldProcess('HKCU\Environment 的 PATH', $action)) {
    [Environment]::SetEnvironmentVariable('PATH', $joined, 'User')
    Write-Host "已$($action)："
    $entries | ForEach-Object { Write-Host "  $_" }
    Write-Host '新开的终端 / 重启后的 VS Code 生效。'
}
