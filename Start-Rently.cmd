@echo off
set "SCRIPT=%~dp0Start-Rently.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%"
set "LAUNCHER_EXIT=%ERRORLEVEL%"
echo.
if "%LAUNCHER_EXIT%"=="0" (
    echo Rently launcher finished.
) else (
    echo Rently launcher failed with exit code %LAUNCHER_EXIT%. Review the error above.
)
pause
exit /b %LAUNCHER_EXIT%
