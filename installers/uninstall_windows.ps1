[CmdletBinding()]
param(
    [switch]$RemoveHome,
    [switch]$NoPause
)

. (Join-Path $PSScriptRoot "common_windows.ps1")

try {
    $State = Read-InstallerState
    $InstallHome = Assert-SafeProductPath ([string]$State.install_home)
    $DshHome = Assert-SafeDshHomePath -Path ([string]$State.dsh_home)
    $PortableMode = [bool]$State.portable
    $RemovableHome = $null
    if ($RemoveHome -or (Test-TruthyValue $env:DSH_UNINSTALL_REMOVE_HOME)) {
        $RemovableHome = Assert-RemovableDshHome -Path $DshHome
    }
    if (-not $PortableMode) {
        $ManifestPath = Join-Path $InstallHome "manifest.json"
        if (-not (Test-Path -LiteralPath $ManifestPath -PathType Leaf)) {
            throw "Refusing to remove an install root without its product manifest: $InstallHome"
        }
    }
    Stop-DshWebServer -State $State | Out-Null

    if ($PortableMode) {
        Remove-Item -LiteralPath (Join-Path $InstallHome "bin") -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath ([string]$State.state_path) -Force -ErrorAction SilentlyContinue
        Write-Host "Portable launchers removed. The extracted offline payload was preserved."
    } else {
        Remove-UserPathEntry -Entry (Join-Path $InstallHome "bin")
        $SavedInstallHome = [Environment]::GetEnvironmentVariable("DSH_INSTALL_HOME", "User")
        if ($SavedInstallHome -and $SavedInstallHome.Equals($InstallHome, [StringComparison]::OrdinalIgnoreCase)) {
            [Environment]::SetEnvironmentVariable("DSH_INSTALL_HOME", $null, "User")
        }
        $SavedDshHome = [Environment]::GetEnvironmentVariable("DSH_HOME", "User")
        if ($SavedDshHome -and $SavedDshHome.Equals($DshHome, [StringComparison]::OrdinalIgnoreCase)) {
            [Environment]::SetEnvironmentVariable("DSH_HOME", $null, "User")
        }
        Remove-Item -LiteralPath $InstallHome -Recurse -Force
        Remove-Item -LiteralPath ([string]$State.state_path) -Force -ErrorAction SilentlyContinue
        Write-Host "DeepSeek Harness runtime removed: $InstallHome"
    }

    if ($null -ne $RemovableHome) {
        Remove-Item -LiteralPath $RemovableHome -Recurse -Force
        Write-Host "DeepSeek Harness user data removed: $RemovableHome"
    } else {
        Write-Host "User data preserved: $DshHome"
    }
} catch {
    Write-Error $_
    exit 1
} finally {
    if (-not $NoPause -and -not (Test-TruthyValue $env:DSH_NO_PAUSE) -and $Host.Name -eq "ConsoleHost") {
        Write-Host ""
        Write-Host "Press Enter to close..."
        [void](Read-Host)
    }
}
