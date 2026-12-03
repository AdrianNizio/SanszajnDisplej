@echo off
rem Launcher for the Sunshine display switch installer.
rem Keep this file next to the "installation scripts" folder and double-click it.
rem The installer asks Windows for administrator rights by itself.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0installation scripts\install-sunshine-display-switch.ps1"
if %errorlevel% neq 0 (
    echo.
    echo Installer exited with an error ^(code %errorlevel%^). See the messages above.
    pause
)
