$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

function Test-TruthyValue {
    param([AllowNull()][string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return $false }
    return @("1", "true", "yes", "on") -contains $Value.Trim().ToLowerInvariant()
}

function Get-BundleRoot {
    return (Split-Path -Parent $PSScriptRoot)
}

function Get-WindowsDefaultInstallHome {
    $ProgramFilesRoot = if ($env:ProgramFiles) { $env:ProgramFiles } else { "C:\Program Files" }
    return (Join-Path $ProgramFilesRoot "StarSoftComm\ZhanClaw\Deepseek")
}

function Get-WindowsDefaultDshHome {
    $ProgramDataRoot = if ($env:ProgramData) { $env:ProgramData } else { "C:\ProgramData" }
    return (Join-Path $ProgramDataRoot "SSC\Deepseek")
}

function Test-PathUnderRoot {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Root
    )
    $FullPath = [System.IO.Path]::GetFullPath($Path).TrimEnd('\')
    $FullRoot = [System.IO.Path]::GetFullPath($Root).TrimEnd('\')
    return (
        $FullPath.Equals($FullRoot, [StringComparison]::OrdinalIgnoreCase) -or
        $FullPath.StartsWith("$FullRoot\", [StringComparison]::OrdinalIgnoreCase)
    )
}

function Test-IsAdministrator {
    $Identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    $Principal = New-Object System.Security.Principal.WindowsPrincipal($Identity)
    return $Principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-CurrentUserSid {
    return [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
}

function Get-InstallerTargetUserSid {
    if ($env:DSH_INSTALLER_USER_SID -and $env:DSH_INSTALLER_USER_SID -match '^S-\d-\d+-.+') {
        return $env:DSH_INSTALLER_USER_SID
    }
    return Get-CurrentUserSid
}

function Get-InstallerTargetUserProfile {
    $TargetSid = Get-InstallerTargetUserSid
    if ($TargetSid -eq (Get-CurrentUserSid)) {
        $CurrentProfile = [Environment]::GetFolderPath("UserProfile")
        if (-not [string]::IsNullOrWhiteSpace($CurrentProfile)) { return $CurrentProfile }
    }
    try {
        $ProfileKey = "Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$TargetSid"
        $ProfilePath = (Get-ItemProperty -LiteralPath $ProfileKey -Name "ProfileImagePath" -ErrorAction Stop).ProfileImagePath
        if (-not [string]::IsNullOrWhiteSpace($ProfilePath)) {
            return [Environment]::ExpandEnvironmentVariables($ProfilePath)
        }
    } catch {
    }
    throw "Unable to resolve the installer target user profile for SID $TargetSid."
}

function Open-TargetUserEnvironmentKey {
    param([Parameter(Mandatory = $true)][bool]$Writable)
    $UsersRoot = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
        [Microsoft.Win32.RegistryHive]::Users,
        [Microsoft.Win32.RegistryView]::Default
    )
    try {
        $KeyPath = "$(Get-InstallerTargetUserSid)\Environment"
        $Key = if ($Writable) {
            $UsersRoot.CreateSubKey($KeyPath)
        } else {
            $UsersRoot.OpenSubKey($KeyPath, $false)
        }
        if ($null -eq $Key) { throw "Could not open HKEY_USERS\$KeyPath" }
        return $Key
    } finally {
        $UsersRoot.Dispose()
    }
}

function Get-TargetUserEnvironmentVariable {
    param([Parameter(Mandatory = $true)][string]$Name)
    $Key = $null
    try {
        $Key = Open-TargetUserEnvironmentKey -Writable $false
        return $Key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    } catch {
        return $null
    } finally {
        if ($null -ne $Key) { $Key.Dispose() }
    }
}

function Get-TargetUserEnvironmentValueKind {
    param([Parameter(Mandatory = $true)][string]$Name)
    $Key = $null
    try {
        $Key = Open-TargetUserEnvironmentKey -Writable $false
        try { return $Key.GetValueKind($Name) } catch { return [Microsoft.Win32.RegistryValueKind]::String }
    } catch {
        return [Microsoft.Win32.RegistryValueKind]::String
    } finally {
        if ($null -ne $Key) { $Key.Dispose() }
    }
}

function Set-TargetUserEnvironmentVariable {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [AllowNull()][string]$Value,
        [Microsoft.Win32.RegistryValueKind]$Kind = [Microsoft.Win32.RegistryValueKind]::String
    )
    $Key = Open-TargetUserEnvironmentKey -Writable $true
    try {
        if ($null -eq $Value) {
            $Key.DeleteValue($Name, $false)
        } else {
            $Key.SetValue($Name, $Value, $Kind)
        }
    } finally {
        $Key.Dispose()
    }
}

function Get-InstallerStateDirectory {
    if ((Get-InstallerTargetUserSid) -eq (Get-CurrentUserSid) -and -not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        return (Join-Path $env:LOCALAPPDATA "DeepSeekHarness")
    }
    return (Join-Path (Get-InstallerTargetUserProfile) "AppData\Local\DeepSeekHarness")
}

function Get-GlobalInstallerStatePath {
    return (Join-Path (Get-InstallerStateDirectory) "installer-state.json")
}

function Get-PortableInstallerStatePath {
    param([string]$BundleRoot = (Get-BundleRoot))
    return (Join-Path $BundleRoot ".dsh-installer-state.json")
}

function Read-InstallerState {
    param([string]$BundleRoot = (Get-BundleRoot))
    $PortableState = Get-PortableInstallerStatePath -BundleRoot $BundleRoot
    $Candidates = if (Test-TruthyValue $env:DSH_PORTABLE_MODE) {
        @($PortableState)
    } else {
        @($PortableState, (Get-GlobalInstallerStatePath))
    }
    foreach ($Candidate in $Candidates) {
        if (Test-Path -LiteralPath $Candidate -PathType Leaf) {
            $State = Get-Content -LiteralPath $Candidate -Raw -Encoding UTF8 | ConvertFrom-Json
            if ([string]::IsNullOrWhiteSpace([string]$State.install_home)) {
                throw "Installer state is missing install_home: $Candidate"
            }
            $State | Add-Member -NotePropertyName state_path -NotePropertyValue $Candidate -Force
            return $State
        }
    }
    throw "DeepSeek Harness is not installed. Run install.cmd first."
}

function Write-Utf8NoBom {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Content
    )
    $Parent = Split-Path -Parent $Path
    if ($Parent) { New-Item -ItemType Directory -Force -Path $Parent | Out-Null }
    $Encoding = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Content, $Encoding)
}

function Write-InstallerState {
    param(
        [Parameter(Mandatory = $true)][System.Collections.IDictionary]$State,
        [Parameter(Mandatory = $true)][string]$Path
    )
    $Temporary = "{0}.{1}.tmp" -f $Path, [Guid]::NewGuid().ToString("N")
    Write-Utf8NoBom -Path $Temporary -Content (($State | ConvertTo-Json -Depth 6) + "`n")
    Move-Item -LiteralPath $Temporary -Destination $Path -Force
}

function Resolve-DshHome {
    if (-not [string]::IsNullOrWhiteSpace($env:DSH_HOME)) {
        return [System.IO.Path]::GetFullPath($env:DSH_HOME)
    }
    return (Get-WindowsDefaultDshHome)
}

function Grant-DshHomeAccess {
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Get-Command icacls.exe -ErrorAction SilentlyContinue)) {
        throw "icacls.exe was not found; cannot grant standard Users modify access to $Path."
    }
    & icacls.exe $Path /grant "*S-1-5-32-545:(OI)(CI)M" /T /C | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "Could not grant standard Users modify access to $Path."
    }
}

function Write-DshHomeMarker {
    param([Parameter(Mandatory = $true)][string]$DshHome)
    $Marker = Join-Path $DshHome ".deepseek-harness-home"
    if (Test-Path -LiteralPath $Marker) {
        if (-not (Test-Path -LiteralPath $Marker -PathType Leaf)) {
            throw "Refusing an invalid DSH_HOME marker: $Marker"
        }
        $Existing = (Get-Content -LiteralPath $Marker -Raw -Encoding UTF8).Trim()
        if ($Existing -ne "deepseek-harness-offline-installer:1") {
            throw "Refusing to overwrite an unknown DSH_HOME marker: $Marker"
        }
        return
    }
    Write-Utf8NoBom -Path $Marker -Content "deepseek-harness-offline-installer:1`n"
}

function Assert-SafeDshHomePath {
    param([Parameter(Mandatory = $true)][string]$Path)
    $Full = [System.IO.Path]::GetFullPath($Path).TrimEnd('\')
    $UserProfile = [System.IO.Path]::GetFullPath((Get-InstallerTargetUserProfile)).TrimEnd('\')
    $Forbidden = @(
        [System.IO.Path]::GetPathRoot($Full),
        $UserProfile,
        $env:LOCALAPPDATA,
        $env:APPDATA,
        $env:ProgramData,
        $env:ProgramFiles,
        ${env:ProgramFiles(x86)},
        $env:WINDIR,
        [System.IO.Path]::GetTempPath()
    ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object {
        [System.IO.Path]::GetFullPath($_).TrimEnd('\')
    }
    if ($Forbidden | Where-Object { $Full.Equals($_, [StringComparison]::OrdinalIgnoreCase) }) {
        throw "Refusing broad DSH_HOME path: $Full"
    }
    if ($UserProfile.StartsWith("$Full\", [StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing an ancestor of the user profile as DSH_HOME: $Full"
    }
    if ($Full.Length -lt 12) { throw "DSH_HOME is unexpectedly broad: $Full" }
    return $Full
}

function Assert-RemovableDshHome {
    param([Parameter(Mandatory = $true)][string]$Path)
    $Full = Assert-SafeDshHomePath -Path $Path
    $Marker = Join-Path $Full ".deepseek-harness-home"
    if (-not (Test-Path -LiteralPath $Marker -PathType Leaf)) {
        throw "Refusing to remove an unmarked DSH_HOME: $Full"
    }
    $MarkerValue = (Get-Content -LiteralPath $Marker -Raw -Encoding UTF8).Trim()
    if ($MarkerValue -ne "deepseek-harness-offline-installer:1") {
        throw "Refusing to remove DSH_HOME with an invalid marker: $Full"
    }
    return $Full
}

function Assert-SafeProductPath {
    param([Parameter(Mandatory = $true)][string]$Path)
    $Full = [System.IO.Path]::GetFullPath($Path).TrimEnd('\')
    $Forbidden = @(
        [System.IO.Path]::GetPathRoot($Full),
        [Environment]::GetFolderPath("UserProfile"),
        $env:LOCALAPPDATA,
        $env:APPDATA,
        $env:ProgramFiles,
        ${env:ProgramFiles(x86)}
    ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object {
        [System.IO.Path]::GetFullPath($_).TrimEnd('\')
    }
    if ($Forbidden -contains $Full) {
        throw "Refusing to use a broad system or user directory as the install root: $Full"
    }
    if ($Full.Length -lt 12) { throw "Install root is unexpectedly broad: $Full" }
    return $Full
}

function Assert-DisjointProductPaths {
    param(
        [Parameter(Mandatory = $true)][string]$InstallHome,
        [Parameter(Mandatory = $true)][string]$DshHome
    )
    $Runtime = [System.IO.Path]::GetFullPath($InstallHome).TrimEnd('\')
    $Data = [System.IO.Path]::GetFullPath($DshHome).TrimEnd('\')
    if (
        $Runtime.Equals($Data, [StringComparison]::OrdinalIgnoreCase) -or
        $Runtime.StartsWith("$Data\", [StringComparison]::OrdinalIgnoreCase) -or
        $Data.StartsWith("$Runtime\", [StringComparison]::OrdinalIgnoreCase)
    ) {
        throw "DSH_INSTALL_HOME and DSH_HOME must be separate directories: runtime=$Runtime; data=$Data"
    }
}

function Get-DshEntrypoints {
    param([Parameter(Mandatory = $true)][string]$InstallHome)
    $Node = Join-Path $InstallHome "runtime\node\node.exe"
    $Dsh = Join-Path $InstallHome "runtime\app\node_modules\@deepseek-ai\dsh\lib\bin.js"
    $PnpmBin = Join-Path $InstallHome "runtime\app\node_modules\.bin"
    return [ordered]@{ Node = $Node; Dsh = $Dsh; PnpmBin = $PnpmBin }
}

function Assert-DshRuntime {
    param([Parameter(Mandatory = $true)][string]$InstallHome)
    $Entrypoints = Get-DshEntrypoints -InstallHome $InstallHome
    foreach ($Path in @($Entrypoints.Node, $Entrypoints.Dsh, (Join-Path $InstallHome "manifest.json"))) {
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
            throw "Installed runtime file is missing: $Path"
        }
    }
    return $Entrypoints
}

function Set-DshProcessEnvironment {
    param(
        [Parameter(Mandatory = $true)][string]$InstallHome,
        [Parameter(Mandatory = $true)][string]$DshHome
    )
    $Entrypoints = Get-DshEntrypoints -InstallHome $InstallHome
    $env:DSH_HOME = $DshHome
    $env:DSH_INSTALL_HOME = $InstallHome
    $env:PATH = "$($Entrypoints.PnpmBin);$(Join-Path $InstallHome 'runtime\node');$env:PATH"
}

function Get-DshPidPath {
    param([Parameter(Mandatory = $true)][string]$DshHome)
    return (Join-Path $DshHome "run\dsh-web.pid.json")
}

function Test-DshHttpReady {
    param(
        [Parameter(Mandatory = $true)][ValidateRange(1, 65535)][int]$Port,
        [int]$TimeoutSeconds = 2
    )
    $Client = $null
    $Response = $null
    try {
        Add-Type -AssemblyName System.Net.Http -ErrorAction Stop
        $Client = New-Object System.Net.Http.HttpClient
        $Client.Timeout = [TimeSpan]::FromSeconds($TimeoutSeconds)
        $Response = $Client.GetAsync("http://127.0.0.1:$Port").GetAwaiter().GetResult()
        $StatusCode = [int]$Response.StatusCode
        return ($StatusCode -ge 200 -and $StatusCode -lt 500)
    } catch {
        return $false
    } finally {
        if ($null -ne $Response) { $Response.Dispose() }
        if ($null -ne $Client) { $Client.Dispose() }
    }
}

function Stop-DshWebServer {
    param([Parameter(Mandatory = $true)][object]$State)
    $PidPath = Get-DshPidPath -DshHome ([string]$State.dsh_home)
    if (-not (Test-Path -LiteralPath $PidPath -PathType Leaf)) { return $false }
    $ProcessId = $null
    try {
        $PidState = Get-Content -LiteralPath $PidPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $ProcessId = [int]$PidState.pid
        $Process = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
        if ($null -eq $Process) {
            Remove-Item -LiteralPath $PidPath -Force -ErrorAction SilentlyContinue
            return $false
        }
        $ExpectedNode = [System.IO.Path]::GetFullPath((Get-DshEntrypoints -InstallHome ([string]$State.install_home)).Node)
        $ActualNode = $null
        try { $ActualNode = [System.IO.Path]::GetFullPath($Process.Path) } catch { $ActualNode = $null }
        if ($null -eq $ActualNode -or -not $ActualNode.Equals($ExpectedNode, [StringComparison]::OrdinalIgnoreCase)) {
            throw "PID file points to a process that is not this installation's Node runtime; refusing to stop PID $ProcessId."
        }
        Stop-Process -Id $ProcessId -Force
        $Process.WaitForExit(10000) | Out-Null
        Remove-Item -LiteralPath $PidPath -Force -ErrorAction SilentlyContinue
        return $true
    } catch {
        if ($_.Exception.Message -like "*not this installation's Node runtime*") { throw }
        throw "Failed to stop DeepSeek Harness PID $ProcessId; PID state was preserved. $($_.Exception.Message)"
    }
}

function Get-UserPathValue {
    $Value = Get-TargetUserEnvironmentVariable -Name "Path"
    if ($null -eq $Value) { return "" }
    return $Value
}

function Add-UserPathEntry {
    param([Parameter(Mandatory = $true)][string]$Entry)
    $Current = Get-UserPathValue
    $Parts = @($Current -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if (-not ($Parts | Where-Object { $_.TrimEnd('\').Equals($Entry.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase) })) {
        $Kind = Get-TargetUserEnvironmentValueKind -Name "Path"
        Set-TargetUserEnvironmentVariable -Name "Path" -Value (($Parts + $Entry) -join ';') -Kind $Kind
    }
}

function Remove-UserPathEntry {
    param([Parameter(Mandatory = $true)][string]$Entry)
    $Parts = @(Get-UserPathValue -split ';' | Where-Object {
        -not [string]::IsNullOrWhiteSpace($_) -and
        -not $_.TrimEnd('\').Equals($Entry.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)
    })
    $Kind = Get-TargetUserEnvironmentValueKind -Name "Path"
    $Value = if ($Parts.Count -eq 0) { $null } else { $Parts -join ';' }
    Set-TargetUserEnvironmentVariable -Name "Path" -Value $Value -Kind $Kind
}

function Escape-CmdLiteral {
    param([Parameter(Mandatory = $true)][string]$Value)
    return $Value.Replace("%", "%%")
}
