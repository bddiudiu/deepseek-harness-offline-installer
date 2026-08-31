@echo off
setlocal
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dp0installers\install_windows_silent.ps1" %*
exit /b %errorlevel%
