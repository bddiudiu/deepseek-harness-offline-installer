[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][ValidateSet("Launch", "Shutdown")][string]$Action,
    [ValidateRange(1, 65535)][int]$Port = 3080,
    [switch]$NoOpen,
    [string]$Workspace
)

. (Join-Path $PSScriptRoot "common_windows.ps1")

$State = Read-InstallerState
$InstallHome = Assert-SafeProductPath ([string]$State.install_home)
$DshHome = [string]$State.dsh_home
$Entrypoints = Assert-DshRuntime -InstallHome $InstallHome
Set-DshProcessEnvironment -InstallHome $InstallHome -DshHome $DshHome

if ($Action -eq "Shutdown") {
    if (Stop-DshWebServer -State $State) {
        Write-Host "DeepSeek Harness Web UI stopped."
    } else {
        Write-Host "DeepSeek Harness Web UI is not running."
    }
    exit 0
}

$PidPath = Get-DshPidPath -DshHome $DshHome
if (Test-Path -LiteralPath $PidPath -PathType Leaf) {
    try {
        $PidState = Get-Content -LiteralPath $PidPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $Existing = Get-Process -Id ([int]$PidState.pid) -ErrorAction SilentlyContinue
        if ($null -ne $Existing) {
            $ActualNode = $null
            try { $ActualNode = [System.IO.Path]::GetFullPath($Existing.Path) } catch { $ActualNode = $null }
            $ExpectedNode = [System.IO.Path]::GetFullPath($Entrypoints.Node)
            if ($null -eq $ActualNode) {
                throw "The recorded DeepSeek Harness process exists, but its executable path cannot be verified; PID state was preserved."
            }
            if ($null -ne $ActualNode -and $ActualNode.Equals($ExpectedNode, [StringComparison]::OrdinalIgnoreCase)) {
                $ParsedPort = 0
                $RecordedPort = if (
                    [int]::TryParse([string]$PidState.port, [ref]$ParsedPort) -and
                    $ParsedPort -ge 1 -and $ParsedPort -le 65535
                ) { $ParsedPort } else { $Port }
                try {
                    $Response = Invoke-WebRequest -UseBasicParsing -Uri "http://127.0.0.1:$RecordedPort" -TimeoutSec 2
                    if ($Response.StatusCode -ge 200 -and $Response.StatusCode -lt 500) {
                        if (-not $NoOpen) { Start-Process "http://127.0.0.1:$RecordedPort" }
                        Write-Host "DeepSeek Harness is already running at http://127.0.0.1:$RecordedPort"
                        exit 0
                    }
                } catch {}
                throw "The recorded DeepSeek Harness process exists but is not ready on port $RecordedPort."
            }
        }
    } catch {
        if ($_.Exception.Message -like "The recorded DeepSeek Harness process exists*") { throw }
    }
    Remove-Item -LiteralPath $PidPath -Force -ErrorAction SilentlyContinue
}

if ([string]::IsNullOrWhiteSpace($Workspace)) { $Workspace = (Get-Location).Path }
$Workspace = [System.IO.Path]::GetFullPath($Workspace)
if (-not (Test-Path -LiteralPath $Workspace -PathType Container)) {
    throw "Workspace directory does not exist: $Workspace"
}
$LogDirectory = Join-Path $DshHome "logs"
New-Item -ItemType Directory -Force -Path $LogDirectory | Out-Null
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $PidPath) | Out-Null
$StdoutLog = Join-Path $LogDirectory "dsh-web.out.log"
$StderrLog = Join-Path $LogDirectory "dsh-web.err.log"
$Arguments = '"' + $Entrypoints.Dsh.Replace('"', '\"') + '" web --port ' + $Port
if ($NoOpen) { $Arguments += " --no-open" }
$Process = Start-Process -FilePath $Entrypoints.Node -ArgumentList $Arguments -WorkingDirectory $Workspace `
    -WindowStyle Hidden -RedirectStandardOutput $StdoutLog -RedirectStandardError $StderrLog -PassThru
Write-InstallerState -Path $PidPath -State ([ordered]@{
    pid = $Process.Id
    port = $Port
    install_home = $InstallHome
    started_at = [DateTime]::UtcNow.ToString("o")
})

$Ready = $false
for ($Attempt = 0; $Attempt -lt 60; $Attempt++) {
    Start-Sleep -Milliseconds 500
    if ($Process.HasExited) { break }
    try {
        $Response = Invoke-WebRequest -UseBasicParsing -Uri "http://127.0.0.1:$Port" -TimeoutSec 2
        if ($Response.StatusCode -ge 200 -and $Response.StatusCode -lt 500) { $Ready = $true; break }
    } catch {}
}
if (-not $Ready) {
    if ($Process.HasExited) {
        Remove-Item -LiteralPath $PidPath -Force -ErrorAction SilentlyContinue
        throw "DeepSeek Harness exited during startup. See $StderrLog"
    }
    Write-Warning "Server is still starting. Check $StdoutLog and $StderrLog if the page does not load."
}
Write-Host "DeepSeek Harness Web UI: http://127.0.0.1:$Port"
