@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0installers\manage_windows.ps1" -Action Launch %*
exit /b %errorlevel%
