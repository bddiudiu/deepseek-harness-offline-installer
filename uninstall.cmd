@echo off
setlocal

call :maybe_elevate %*
if "%DSH_ELEVATION_STARTED%"=="1" exit /b 0

set "UNINSTALL_PS1=%~dp0installers\uninstall_windows.ps1"
if not exist "%UNINSTALL_PS1%" set "UNINSTALL_PS1=%~dp0uninstall_windows.ps1"
if not exist "%UNINSTALL_PS1%" (
  echo Missing uninstaller PowerShell script: %UNINSTALL_PS1%
  exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%UNINSTALL_PS1%" %*
exit /b %errorlevel%

:maybe_elevate
set "DSH_ELEVATION_STARTED="
if "%DSH_NO_ELEVATE%"=="1" exit /b 0
if /I "%DSH_PORTABLE_MODE%"=="1" exit /b 0
if /I "%DSH_PORTABLE_MODE%"=="true" exit /b 0
if exist "%~dp0.dsh-installer-state.json" exit /b 0
call :is_admin
if "%ERRORLEVEL%"=="0" exit /b 0
call :capture_installer_user_sid
echo Requesting administrator privileges to uninstall DeepSeek Harness...
set "DSH_ELEVATED_COMMAND=/d /c set ""DSH_INSTALLER_USER_SID=%DSH_INSTALLER_USER_SID%"" ^&^& ""%~f0"" %*"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$process = Start-Process -FilePath $env:ComSpec -ArgumentList $env:DSH_ELEVATED_COMMAND -Verb RunAs -Wait -PassThru; exit $process.ExitCode"
if not "%ERRORLEVEL%"=="0" exit /b %ERRORLEVEL%
set "DSH_ELEVATION_STARTED=1"
exit /b 0

:capture_installer_user_sid
if defined DSH_INSTALLER_USER_SID exit /b 0
for /f "usebackq delims=" %%A in (`powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "[System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value" 2^>nul`) do set "DSH_INSTALLER_USER_SID=%%A"
exit /b 0

:is_admin
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "if ((New-Object System.Security.Principal.WindowsPrincipal([System.Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)) { exit 0 } else { exit 1 }" >nul 2>nul
exit /b %ERRORLEVEL%
