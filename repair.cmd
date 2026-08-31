@echo off
setlocal
call "%~dp0install.cmd" -Repair -NoStart %*
exit /b %errorlevel%
