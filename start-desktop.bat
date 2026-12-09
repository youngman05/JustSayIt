@echo off
setlocal
set "PACKAGED_APP=%~dp0desktop\dist\JustSayIt\JustSayIt.exe"
if exist "%PACKAGED_APP%" (
    start "" "%PACKAGED_APP%"
    exit /b 0
)
cd /d "%~dp0desktop"
python app.py
if errorlevel 1 (
    echo.
    echo Desktop app exited with an error. Make sure Python and dependencies are installed.
    pause
)
endlocal
