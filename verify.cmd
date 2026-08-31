@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0installers\verify_windows.ps1" %*
exit /b %errorlevel%
