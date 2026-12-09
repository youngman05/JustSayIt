param(
    [string]$ExePath = (Join-Path $PSScriptRoot "dist\JustSayIt\JustSayIt.exe")
)

$ErrorActionPreference = "Stop"
$resolvedExePath = (Resolve-Path -LiteralPath $ExePath).Path
$desktopPath = [Environment]::GetFolderPath("DesktopDirectory")
$shortcutPath = Join-Path $desktopPath "Just Say It.lnk"
$shell = New-Object -ComObject WScript.Shell
$shortcut = $shell.CreateShortcut($shortcutPath)
$shortcut.TargetPath = $resolvedExePath
$shortcut.WorkingDirectory = Split-Path -Parent $resolvedExePath
$shortcut.Description = "Just Say It 桌面语音输入桥接"
$shortcut.IconLocation = "$resolvedExePath,0"
$shortcut.Save()

Write-Host "Desktop shortcut: $shortcutPath"
