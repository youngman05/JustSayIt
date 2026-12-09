param(
    [string]$ApkPath
)

$ErrorActionPreference = 'Stop'

$sdkPath = Join-Path $env:LOCALAPPDATA 'Android\Sdk'
$adbPath = Join-Path $sdkPath 'platform-tools\adb.exe'
if (-not $ApkPath) {
    $ApkPath = Join-Path $PSScriptRoot 'JustSayIt-Android.apk'
    if (-not (Test-Path -LiteralPath $ApkPath)) {
        $ApkPath = Join-Path $PSScriptRoot 'mobile\build\app\outputs\flutter-apk\app-release.apk'
    }
}

if (-not (Test-Path -LiteralPath $adbPath)) {
    throw "找不到 Android Debug Bridge：$adbPath。请先安装 Android SDK Platform-Tools。"
}
if (-not (Test-Path -LiteralPath $ApkPath)) {
    throw "找不到安装包：$ApkPath。请从 GitHub Releases 下载 APK，或先构建手机版。"
}

$deviceOutput = & $adbPath devices
$authorizedDevices = @(
    $deviceOutput | Select-Object -Skip 1 | ForEach-Object {
        if ($_ -match '^([^\s]+)\s+device$') { $Matches[1] }
    }
)

if ($authorizedDevices.Count -ne 1) {
    throw "需要连接并授权一台 Android 手机（USB 调试）；当前检测到 $($authorizedDevices.Count) 台。`n$($deviceOutput -join "`n")"
}

& $adbPath -s $authorizedDevices[0] install -r $ApkPath
if ($LASTEXITCODE -ne 0) {
    throw "APK 安装失败，adb 退出码：$LASTEXITCODE。"
}

Write-Host 'Just Say It 已安装到 Android 手机。'
