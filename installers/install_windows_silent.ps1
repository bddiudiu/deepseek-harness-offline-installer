[CmdletBinding()]
param(
    [switch]$Portable,
    [switch]$NoPath,
    [string]$StatusFile,
    [string]$LogFile
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

function Resolve-OutputPath {
    param([Parameter(Mandatory = $true)][string]$Path)
    return [System.IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($Path))
}

function Test-TruthyValue {
    param([AllowNull()][string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return $false }
    return @("1", "true", "yes", "on") -contains $Value.Trim().ToLowerInvariant()
}

function Ensure-ParentDirectory {
    param([Parameter(Mandatory = $true)][string]$Path)
    $Parent = Split-Path -Parent $Path
    if ($Parent) { New-Item -ItemType Directory -Force -Path $Parent | Out-Null }
}

function Write-Utf8NoBomText {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Content
    )
    Ensure-ParentDirectory -Path $Path
    $Encoding = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Content, $Encoding)
}

function Write-StatusSnapshot {
    param(
        [Parameter(Mandatory = $true)][string]$State,
        [AllowNull()][object]$Ok,
        [Parameter(Mandatory = $true)][int]$ExitCode,
        [Parameter(Mandatory = $true)][string]$Message,
        [AllowNull()][object]$InstallerState
    )
    if (-not $ResolvedStatusFile) { return }
    $Now = [DateTimeOffset]::UtcNow.ToString("o")
    $Payload = [ordered]@{
        schema_version = 1
        state = $State
        ok = $Ok
        exit_code = $ExitCode
        message = $Message
        portable = [bool]$PortableMode
        pid = $PID
        started_at = $StartedAt
        updated_at = $Now
        finished_at = if ($State -eq "running") { $null } else { $Now }
        bundle_dir = $BundleRoot
        install_home = if ($null -eq $InstallerState) { $null } else { [string]$InstallerState.install_home }
        dsh_home = if ($null -eq $InstallerState) { $null } else { [string]$InstallerState.dsh_home }
        log_file = $ResolvedLogFile
    }
    $Temporary = "{0}.{1}.tmp" -f $ResolvedStatusFile, [Guid]::NewGuid().ToString("N")
    Write-Utf8NoBomText -Path $Temporary -Content (($Payload | ConvertTo-Json -Depth 4) + "`n")
    Move-Item -LiteralPath $Temporary -Destination $ResolvedStatusFile -Force
}

function Read-ResultState {
    $StatePath = if ($PortableMode) {
        Join-Path $BundleRoot ".dsh-installer-state.json"
    } else {
        if ([string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) { return $null }
        Join-Path $env:LOCALAPPDATA "DeepSeekHarness\installer-state.json"
    }
    if (-not (Test-Path -LiteralPath $StatePath -PathType Leaf)) { return $null }
    return (Get-Content -LiteralPath $StatePath -Raw -Encoding UTF8 | ConvertFrom-Json)
}

$BundleRoot = Split-Path -Parent $PSScriptRoot
$InstallScript = Join-Path $PSScriptRoot "install_windows.ps1"
if (-not (Test-Path -LiteralPath $InstallScript -PathType Leaf)) {
    throw "Missing installer PowerShell script: $InstallScript"
}
$StartedAt = [DateTimeOffset]::UtcNow.ToString("o")
$PortableMode = $Portable -or (Test-TruthyValue $env:DSH_PORTABLE_MODE)
$ResolvedStatusFile = if ([string]::IsNullOrWhiteSpace($StatusFile)) {
    $null
} else {
    Resolve-OutputPath -Path $StatusFile
}
$ResolvedLogFile = if (-not [string]::IsNullOrWhiteSpace($LogFile)) {
    Resolve-OutputPath -Path $LogFile
} elseif ($ResolvedStatusFile) {
    [System.IO.Path]::ChangeExtension($ResolvedStatusFile, ".log")
} else {
    Join-Path ([System.IO.Path]::GetTempPath()) ("deepseek-harness-install-{0}.log" -f [Guid]::NewGuid().ToString("N"))
}

Write-StatusSnapshot -State "running" -Ok $null -ExitCode 259 -Message "DeepSeek Harness installation is running." -InstallerState $null

$PowerShellExe = (Get-Command powershell.exe -ErrorAction Stop).Source
$ChildArguments = @(
    "-NoProfile",
    "-NonInteractive",
    "-ExecutionPolicy", "Bypass",
    "-File", $InstallScript,
    "-NoStart",
    "-NoPause"
)
if ($Portable) { $ChildArguments += "-Portable" }
if ($NoPath) { $ChildArguments += "-NoPath" }

$ChildExitCode = 1
try {
    $Output = @(& $PowerShellExe @ChildArguments 2>&1 | ForEach-Object { $_.ToString() })
    $ChildExitCode = $LASTEXITCODE
    Write-Utf8NoBomText -Path $ResolvedLogFile -Content (($Output -join "`r`n") + "`r`n")
    $ResultState = Read-ResultState
    if ($ChildExitCode -ne 0) {
        Write-StatusSnapshot -State "failed" -Ok $false -ExitCode $ChildExitCode -Message "DeepSeek Harness installation failed. See the log file." -InstallerState $ResultState
        exit $ChildExitCode
    }
    if ($null -eq $ResultState) {
        throw "Installer completed without writing installer state."
    }
    Write-StatusSnapshot -State "succeeded" -Ok $true -ExitCode 0 -Message "DeepSeek Harness installation completed successfully." -InstallerState $ResultState
    exit 0
} catch {
    $Failure = $_ | Out-String
    $ExistingLog = if (Test-Path -LiteralPath $ResolvedLogFile -PathType Leaf) {
        Get-Content -LiteralPath $ResolvedLogFile -Raw -Encoding UTF8
    } else {
        ""
    }
    Write-Utf8NoBomText -Path $ResolvedLogFile -Content ($ExistingLog + $Failure)
    Write-StatusSnapshot -State "failed" -Ok $false -ExitCode $ChildExitCode -Message $_.Exception.Message -InstallerState (Read-ResultState)
    exit $ChildExitCode
}
