$ErrorActionPreference = "Stop"

$desktopDir = $PSScriptRoot
$buildEnv = Join-Path $desktopDir ".build-venv"
$python = Join-Path $buildEnv "Scripts\python.exe"

if (-not (Test-Path $python)) {
    $systemPython = Get-Command python -ErrorAction SilentlyContinue
    if (-not $systemPython) {
        throw "Python is required for the first desktop build. Install Python 3 and rerun this script."
    }
    & $systemPython.Source -m venv $buildEnv
    if ($LASTEXITCODE -ne 0) { throw "Could not create the desktop build environment." }
}

& $python -m pip install --disable-pip-version-check -r (Join-Path $desktopDir "build-requirements.txt")
if ($LASTEXITCODE -ne 0) { throw "Could not install desktop build dependencies." }

$arguments = @(
    "-m", "PyInstaller",
    "--clean",
    "--noconfirm",
    "--windowed",
    "--onedir",
    "--name", "JustSayIt",
    "--distpath", (Join-Path $desktopDir "dist"),
    "--workpath", (Join-Path $desktopDir "build"),
    "--specpath", $desktopDir,
    "--paths", $desktopDir,
    (Join-Path $desktopDir "app.py")
)
& $python @arguments
if ($LASTEXITCODE -ne 0) { throw "PyInstaller failed to build JustSayIt.exe." }

& (Join-Path $desktopDir "install-desktop-shortcut.ps1")
if ($LASTEXITCODE -ne 0) { throw "The desktop shortcut could not be created." }

Write-Host "Built JustSayIt and created the desktop shortcut."
