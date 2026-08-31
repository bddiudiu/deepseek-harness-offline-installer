@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0installers\install_windows.ps1" -Repair -NoStart %*
exit /b %errorlevel%
