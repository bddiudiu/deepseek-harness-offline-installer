[CmdletBinding()]
param()

. (Join-Path $PSScriptRoot "common_windows.ps1")

$State = Read-InstallerState
$InstallHome = Assert-SafeProductPath ([string]$State.install_home)
$Entrypoints = Assert-DshRuntime -InstallHome $InstallHome
$Manifest = Get-Content -LiteralPath (Join-Path $InstallHome "manifest.json") -Raw -Encoding UTF8 | ConvertFrom-Json
if ([string]$Manifest.platform -ne "win-x64") { throw "Installed manifest platform is not win-x64." }

$ProbeHome = Join-Path ([System.IO.Path]::GetTempPath()) ("dsh-verify-" + [Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force -Path $ProbeHome | Out-Null
try {
    Set-DshProcessEnvironment -InstallHome $InstallHome -DshHome $ProbeHome
    $Version = & $Entrypoints.Node $Entrypoints.Dsh --version
    if ($LASTEXITCODE -ne 0) { throw "dsh --version exited with code $LASTEXITCODE" }
    if ($Version.Trim() -ne [string]$Manifest.deepseek_harness.version) {
        throw "Version mismatch: manifest=$($Manifest.deepseek_harness.version), runtime=$Version"
    }
    $Help = & $Entrypoints.Node $Entrypoints.Dsh web --help 2>&1
    if ($LASTEXITCODE -ne 0 -or ($Help -join "`n") -notmatch "--port") {
        throw "dsh web --help smoke check failed."
    }
} finally {
    Remove-Item -LiteralPath $ProbeHome -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host "Verification passed: DeepSeek Harness $Version at $InstallHome"
