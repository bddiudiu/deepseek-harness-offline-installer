[CmdletBinding()]
param(
    [switch]$Portable,
    [switch]$Repair,
    [switch]$NoStart,
    [switch]$NoPath,
    [switch]$NoPause
)

. (Join-Path $PSScriptRoot "common_windows.ps1")

$BundleRoot = Get-BundleRoot
$PayloadManifestPath = Join-Path $BundleRoot "manifest.json"
$PayloadRuntime = Join-Path $BundleRoot "runtime"
if (-not (Test-Path -LiteralPath $PayloadManifestPath -PathType Leaf)) {
    throw "Bundle manifest is missing: $PayloadManifestPath"
}
if (-not (Test-Path -LiteralPath (Join-Path $PayloadRuntime "node\node.exe") -PathType Leaf)) {
    throw "This installer is not a Windows x64 bundle."
}
$PayloadManifest = Get-Content -LiteralPath $PayloadManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
if ([string]$PayloadManifest.platform -ne "win-x64") {
    throw "Expected a win-x64 bundle, found $($PayloadManifest.platform)."
}

$PortableMode = $Portable -or (Test-TruthyValue $env:DSH_PORTABLE_MODE)
$StatePath = if ($PortableMode) {
    Get-PortableInstallerStatePath -BundleRoot $BundleRoot
} else {
    Get-GlobalInstallerStatePath
}
$ExistingState = if (Test-Path -LiteralPath $StatePath -PathType Leaf) {
    Get-Content -LiteralPath $StatePath -Raw -Encoding UTF8 | ConvertFrom-Json
} else {
    $null
}
if ($PortableMode) {
    $InstallHome = Assert-SafeProductPath $BundleRoot
} elseif (-not [string]::IsNullOrWhiteSpace($env:DSH_INSTALL_HOME)) {
    $InstallHome = Assert-SafeProductPath $env:DSH_INSTALL_HOME
} elseif ($null -ne $ExistingState -and -not [string]::IsNullOrWhiteSpace([string]$ExistingState.install_home)) {
    $InstallHome = Assert-SafeProductPath ([string]$ExistingState.install_home)
} else {
    $InstallHome = Assert-SafeProductPath (Get-WindowsDefaultInstallHome)
}
$DshHome = if (-not [string]::IsNullOrWhiteSpace($env:DSH_HOME)) {
    Resolve-DshHome
} elseif ($null -ne $ExistingState -and -not [string]::IsNullOrWhiteSpace([string]$ExistingState.dsh_home)) {
    [System.IO.Path]::GetFullPath([string]$ExistingState.dsh_home)
} elseif ($PortableMode) {
    Join-Path $BundleRoot ".dsh"
} else {
    Resolve-DshHome
}
$DshHome = Assert-SafeDshHomePath -Path $DshHome
$PortableDefaultDshHome = [System.IO.Path]::GetFullPath((Join-Path $BundleRoot ".dsh")).TrimEnd('\')
if (-not $PortableMode -or -not $DshHome.Equals($PortableDefaultDshHome, [StringComparison]::OrdinalIgnoreCase)) {
    Assert-DisjointProductPaths -InstallHome $InstallHome -DshHome $DshHome
}
$ProgramFilesRoot = if ($env:ProgramFiles) { $env:ProgramFiles } else { "C:\Program Files" }
$ProgramDataRoot = if ($env:ProgramData) { $env:ProgramData } else { "C:\ProgramData" }
$RequiresAdministrator = -not $PortableMode -and (
    (Test-PathUnderRoot -Path $InstallHome -Root $ProgramFilesRoot) -or
    (Test-PathUnderRoot -Path $DshHome -Root $ProgramDataRoot)
)
if ($RequiresAdministrator -and -not (Test-IsAdministrator)) {
    throw "Windows default installation writes to $InstallHome and $DshHome and requires administrator rights. Run install.cmd and accept the UAC prompt, or run install-silent.cmd from an elevated shell."
}
New-Item -ItemType Directory -Force -Path $DshHome | Out-Null
if (-not $PortableMode -and (Test-PathUnderRoot -Path $DshHome -Root $ProgramDataRoot)) {
    Grant-DshHomeAccess -Path $DshHome
}
$HomeMarker = Join-Path $DshHome ".deepseek-harness-home"
$HomeMarkerCreated = -not (Test-Path -LiteralPath $HomeMarker)
$PreviousStateBytes = if (Test-Path -LiteralPath $StatePath -PathType Leaf) {
    [System.IO.File]::ReadAllBytes($StatePath)
} else {
    $null
}
$Backup = $null
$PreviousUserInstallHome = Get-TargetUserEnvironmentVariable -Name "DSH_INSTALL_HOME"
$PreviousUserDshHome = Get-TargetUserEnvironmentVariable -Name "DSH_HOME"
$PreviousUserPath = Get-TargetUserEnvironmentVariable -Name "Path"
$PreviousUserPathKind = Get-TargetUserEnvironmentValueKind -Name "Path"

try {
    if ($null -ne $ExistingState) {
        Stop-DshWebServer -State $ExistingState | Out-Null
    }

    if (-not $PortableMode) {
        $Parent = Split-Path -Parent $InstallHome
        New-Item -ItemType Directory -Force -Path $Parent | Out-Null
        $Stage = "$InstallHome.new-$PID"
        $Backup = "$InstallHome.backup-$PID"
        Remove-Item -LiteralPath $Stage -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $Backup -Recurse -Force -ErrorAction SilentlyContinue
        New-Item -ItemType Directory -Force -Path $Stage | Out-Null
        Copy-Item -LiteralPath $PayloadRuntime -Destination (Join-Path $Stage "runtime") -Recurse -Force
        foreach ($Name in @("manifest.json", "README.md", "README.zh-CN.md", "LICENSE", "THIRD_PARTY_NOTICES.md")) {
            Copy-Item -LiteralPath (Join-Path $BundleRoot $Name) -Destination (Join-Path $Stage $Name) -Force
        }
        Copy-Item -LiteralPath (Join-Path $BundleRoot "licenses") -Destination (Join-Path $Stage "licenses") -Recurse -Force
        Copy-Item -LiteralPath (Join-Path $BundleRoot "installers") -Destination (Join-Path $Stage "installer") -Recurse -Force
        if (Test-Path -LiteralPath $InstallHome) { Move-Item -LiteralPath $InstallHome -Destination $Backup }
        try {
            Move-Item -LiteralPath $Stage -Destination $InstallHome
        } catch {
            if (Test-Path -LiteralPath $Backup) { Move-Item -LiteralPath $Backup -Destination $InstallHome }
            throw
        }
    }

    $BinHome = Join-Path $InstallHome "bin"
    New-Item -ItemType Directory -Force -Path $BinHome | Out-Null
    $InstalledScriptDirectory = if ($PortableMode) { "installers" } else { "installer" }
    $DshHomeCmd = Escape-CmdLiteral $DshHome
    $DshShim = @"
@echo off
setlocal
if not defined DSH_HOME set "DSH_HOME=$DshHomeCmd"
set "DSH_INSTALL_HOME=%~dp0.."
set "PATH=%~dp0..\runtime\app\node_modules\.bin;%~dp0..\runtime\node;%PATH%"
"%~dp0..\runtime\node\node.exe" "%~dp0..\runtime\app\node_modules\@deepseek-ai\dsh\lib\bin.js" %*
exit /b %errorlevel%
"@
    Write-Utf8NoBom -Path (Join-Path $BinHome "dsh.cmd") -Content $DshShim

    $LaunchShim = @"
@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\installer\manage_windows.ps1" -Action Launch %*
exit /b %errorlevel%
"@
    $ShutdownShim = @"
@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\installer\manage_windows.ps1" -Action Shutdown %*
exit /b %errorlevel%
"@
    $VerifyShim = @"
@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\installer\verify_windows.ps1" %*
exit /b %errorlevel%
"@
    $LaunchShim = $LaunchShim.Replace("\installer\", "\$InstalledScriptDirectory\")
    $ShutdownShim = $ShutdownShim.Replace("\installer\", "\$InstalledScriptDirectory\")
    $VerifyShim = $VerifyShim.Replace("\installer\", "\$InstalledScriptDirectory\")
    Write-Utf8NoBom -Path (Join-Path $BinHome "dsh-launch.cmd") -Content $LaunchShim
    Write-Utf8NoBom -Path (Join-Path $BinHome "dsh-shutdown.cmd") -Content $ShutdownShim
    Write-Utf8NoBom -Path (Join-Path $BinHome "dsh-verify.cmd") -Content $VerifyShim

    $State = [ordered]@{
        schema_version = 1
        install_home = $InstallHome
        dsh_home = $DshHome
        portable = [bool]$PortableMode
        platform = "win-x64"
        dsh_version = [string]$PayloadManifest.deepseek_harness.version
        installed_at = [DateTime]::UtcNow.ToString("o")
        bundle_root = $BundleRoot
    }
    $Entrypoints = Assert-DshRuntime -InstallHome $InstallHome
    Set-DshProcessEnvironment -InstallHome $InstallHome -DshHome $DshHome
    $DetectedVersion = & $Entrypoints.Node $Entrypoints.Dsh --version
    if ($LASTEXITCODE -ne 0 -or $DetectedVersion.Trim() -ne [string]$PayloadManifest.deepseek_harness.version) {
        throw "Installed dsh version check failed. Expected $($PayloadManifest.deepseek_harness.version), found $DetectedVersion."
    }

    Write-DshHomeMarker -DshHome $DshHome
    Write-InstallerState -State $State -Path $StatePath

    if (-not $PortableMode) {
        $StateDirectory = Get-InstallerStateDirectory
        New-Item -ItemType Directory -Force -Path $StateDirectory | Out-Null
        Copy-Item -LiteralPath (Join-Path $BundleRoot "installers\common_windows.ps1") -Destination $StateDirectory -Force
        Copy-Item -LiteralPath (Join-Path $BundleRoot "installers\uninstall_windows.ps1") -Destination $StateDirectory -Force
        Copy-Item -LiteralPath (Join-Path $BundleRoot "uninstall.cmd") -Destination $StateDirectory -Force
        Set-TargetUserEnvironmentVariable -Name "DSH_INSTALL_HOME" -Value $InstallHome
        Set-TargetUserEnvironmentVariable -Name "DSH_HOME" -Value $DshHome
        if (-not $NoPath) { Add-UserPathEntry -Entry $BinHome }
        $StateUninstallCmd = Escape-CmdLiteral (Join-Path $StateDirectory "uninstall.cmd")
        $UninstallShim = @"
@echo off
call "$StateUninstallCmd" %*
exit /b %errorlevel%
"@
        Write-Utf8NoBom -Path (Join-Path $BinHome "dsh-uninstall.cmd") -Content $UninstallShim
    }

    if (-not $PortableMode -and (Test-Path -LiteralPath $Backup)) {
        Remove-Item -LiteralPath $Backup -Recurse -Force
    }
    Write-Host "DeepSeek Harness $($PayloadManifest.deepseek_harness.version) installed successfully."
    Write-Host "Runtime: $InstallHome"
    Write-Host "User data: $DshHome"
    Write-Host "No API key was read or written by the installer. Configure it in Settings -> Models."

    $SkipStart = $NoStart -or (Test-TruthyValue $env:DSH_NO_START)
    if (-not $SkipStart) {
        try {
            & (Join-Path $InstallHome "$InstalledScriptDirectory\manage_windows.ps1") -Action Launch
        } catch {
            Write-Warning "Installation succeeded, but the Web UI did not start: $($_.Exception.Message)"
        }
    }
} catch {
    if (-not $PortableMode -and $null -ne $Backup -and (Test-Path -LiteralPath $Backup)) {
        Remove-Item -LiteralPath $InstallHome -Recurse -Force -ErrorAction SilentlyContinue
        Move-Item -LiteralPath $Backup -Destination $InstallHome
    }
    if ($null -ne $PreviousStateBytes) {
        $StateParent = Split-Path -Parent $StatePath
        New-Item -ItemType Directory -Force -Path $StateParent | Out-Null
        [System.IO.File]::WriteAllBytes($StatePath, $PreviousStateBytes)
    } else {
        Remove-Item -LiteralPath $StatePath -Force -ErrorAction SilentlyContinue
    }
    if (-not $PortableMode) {
        Set-TargetUserEnvironmentVariable -Name "DSH_INSTALL_HOME" -Value $PreviousUserInstallHome
        Set-TargetUserEnvironmentVariable -Name "DSH_HOME" -Value $PreviousUserDshHome
        if (-not $NoPath) {
            Set-TargetUserEnvironmentVariable -Name "Path" -Value $PreviousUserPath -Kind $PreviousUserPathKind
        }
    }
    if ($HomeMarkerCreated) {
        Remove-Item -LiteralPath $HomeMarker -Force -ErrorAction SilentlyContinue
    }
    Write-Error $_
    exit 1
} finally {
    if (-not $NoPause -and -not (Test-TruthyValue $env:DSH_NO_PAUSE) -and $Host.Name -eq "ConsoleHost") {
        Write-Host ""
        Write-Host "Press Enter to close..."
        [void](Read-Host)
    }
}
