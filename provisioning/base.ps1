# herdr-sandbox-base-contract: 60
param(
    [ValidateSet('Registry', 'Development', 'Library', 'Prepare')]
    [string]$Phase = 'Development',
    [string]$ProjectProvisioningDirectory = '',
    [string]$WorkspacesDirectory = 'C:\Workspaces',
    [string]$PackagePlanPath = '',
    [string]$PackageCacheDirectory = '',
    [string]$PreparedInputsPath = '',
    [string]$UserProvisioningPath = '',
    [Parameter(Mandatory = $true)]
    [string]$ProcessOwnerPath,
    [switch]$AudioOutputEnabled,
    [switch]$AudioInputEnabled,
    [switch]$PreserveWindowsProtections,
    [AllowEmptyCollection()]
    [Collections.Generic.List[string]]$DevelopmentFailures,
    [AllowEmptyCollection()]
    [Collections.Generic.List[string]]$OptionalFailures,
    [string]$StepStatePath = '',
    [switch]$Resume
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
$script:ProvisioningPreparation = $Phase -ceq 'Prepare'
if ($script:ProvisioningPreparation) { $script:PreparedPackageMetadata = @{} }
$global:HerdrSandboxPreparedInputs = $null

if (-not [IO.Path]::IsPathRooted($ProcessOwnerPath) -or
    -not (Test-Path -LiteralPath $ProcessOwnerPath -PathType Leaf)) {
    throw "Provisioning process owner is missing: $ProcessOwnerPath"
}
$processOwnerFile = Get-Item -LiteralPath $ProcessOwnerPath -Force
if (($processOwnerFile.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or
    $processOwnerFile.Length -le 0 -or $processOwnerFile.Length -gt 524288 -or
    -not [IO.File]::ReadAllText($ProcessOwnerPath).Contains('// herdr-sandbox-provisioning-process-contract: 3')) {
    throw "Provisioning process owner has an unsupported identity: $ProcessOwnerPath"
}
if ($null -eq ('HerdrSandbox.ProvisioningProcess' -as [type])) {
    Add-Type -Path $ProcessOwnerPath
}
if ([HerdrSandbox.ProvisioningProcess]::ContractVersion -ne 3 -or
    [HerdrSandbox.ProvisioningProcess]::MaximumGroupTasks -ne 2) {
    throw 'Provisioning process owner contract is invalid.'
}
$global:HerdrSandboxActiveProvisioningNativeGroup = $null
$global:HerdrSandboxActiveProvisioningNativeRoles = @()

function Get-ProvisioningBoundedDiagnosticText {
    param(
        [AllowEmptyString()]
        [string]$Text,
        [Parameter(Mandatory = $true)]
        [int]$MaximumBytes
    )

    if ([string]::IsNullOrEmpty($Text)) {
        return ''
    }
    $encoding = [Text.Encoding]::UTF8
    $bytes = $encoding.GetBytes($Text)
    if ($bytes.Length -le $MaximumBytes) {
        return $Text
    }
    $marker = "`n... diagnostic truncated; original UTF-8 bytes: $($bytes.Length) ...`n"
    $markerBytes = $encoding.GetByteCount($marker)
    $contentBudget = $MaximumBytes - $markerBytes - 16
    $headLength = [int][Math]::Floor($contentBudget / 2)
    $tailLength = $contentBudget - $headLength
    return ($encoding.GetString($bytes, 0, $headLength) + $marker +
        $encoding.GetString($bytes, $bytes.Length - $tailLength, $tailLength))
}

function Write-ProvisioningProgress {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message
    )

    $activeRoles = @()
    $activeRolesVariable = Get-Variable -Name 'HerdrSandboxActiveProvisioningNativeRoles' -Scope Global -ErrorAction SilentlyContinue
    if ($null -ne $activeRolesVariable) {
        $activeRoles = @($activeRolesVariable.Value | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
    }
    if ($activeRoles.Count -ne 0) {
        $Message += ' (parallel: ' + ($activeRoles -join ', ') + ')'
    }
    Write-Host "[development-provisioning] $Message"
    $statusDirectory = [string]$env:HERDR_SANDBOX_STATUS_DIRECTORY
    if ([string]::IsNullOrWhiteSpace($statusDirectory)) { return }
    if (-not [IO.Path]::IsPathRooted($statusDirectory) -or
        -not (Test-Path -LiteralPath $statusDirectory -PathType Container)) {
        throw "Provisioning status directory is unavailable: $statusDirectory"
    }
    $progressPath = Join-Path $statusDirectory 'progress.json'
    $temporaryPath = $progressPath + '.' + [Guid]::NewGuid().ToString('N') + '.tmp'
    $progress = [ordered]@{
        schemaVersion = 1
        phase = 'development-provisioning'
        message = $Message
    } | ConvertTo-Json -Compress
    [IO.File]::WriteAllText($temporaryPath, $progress, (New-Object Text.UTF8Encoding($false)))
    $publicationError = $null
    for ($attempt = 1; $attempt -le 30; $attempt += 1) {
        $backupPath = $null
        try {
            if (Test-Path -LiteralPath $progressPath -PathType Leaf) {
                $backupPath = $progressPath + '.' + [Guid]::NewGuid().ToString('N') + '.bak'
                [IO.File]::Replace($temporaryPath, $progressPath, $backupPath, $true)
            } else {
                [IO.File]::Move($temporaryPath, $progressPath)
            }
            return
        } catch [IO.IOException] {
            $publicationError = $_.Exception
        } catch [UnauthorizedAccessException] {
            $publicationError = $_.Exception
        } finally {
            if (-not [string]::IsNullOrWhiteSpace($backupPath)) {
                try { [IO.File]::Delete($backupPath) } catch { }
            }
        }
        Start-Sleep -Milliseconds 100
    }
    throw "Progress status publication failed after 30 attempts: $($publicationError.Message)"
}

function Write-ProvisioningTiming {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Role,
        [Parameter(Mandatory = $true)]
        [double]$Seconds
    )

    Write-Host ('[timing] {0}: {1:N1}s' -f $Role, $Seconds)
    $statusDirectory = [string]$env:HERDR_SANDBOX_STATUS_DIRECTORY
    if ([string]::IsNullOrWhiteSpace($statusDirectory)) { return }
    try {
        if (-not [IO.Path]::IsPathRooted($statusDirectory) -or
            -not (Test-Path -LiteralPath $statusDirectory -PathType Container)) {
            throw "Timing status directory is unavailable: $statusDirectory"
        }
        $record = [ordered]@{
            schemaVersion = 1
            role = $Role
            elapsedMilliseconds = [long][Math]::Round($Seconds * 1000)
            recordedAtUTC = [DateTime]::UtcNow.ToString('o')
        } | ConvertTo-Json -Compress
        $timingPath = Join-Path $statusDirectory 'timings.jsonl'
        $existing = @()
        if (Test-Path -LiteralPath $timingPath -PathType Leaf) {
            $timingInfo = Get-Item -LiteralPath $timingPath -Force
            if (($timingInfo.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or
                $timingInfo.Length -gt 262144) {
                throw "Provisioning timing file is unsafe or exceeds 262144 bytes: $timingPath"
            }
            $existing = @([IO.File]::ReadAllLines($timingPath) | Select-Object -Last 127)
        }
        $temporaryTimingPath = $timingPath + '.' + [Guid]::NewGuid().ToString('N') + '.tmp'
        $backupTimingPath = $timingPath + '.' + [Guid]::NewGuid().ToString('N') + '.bak'
        try {
            [IO.File]::WriteAllLines($temporaryTimingPath, [string[]](@($existing) + $record),
                (New-Object Text.UTF8Encoding($false)))
            if (Test-Path -LiteralPath $timingPath -PathType Leaf) {
                [IO.File]::Replace($temporaryTimingPath, $timingPath, $backupTimingPath, $true)
            } else {
                [IO.File]::Move($temporaryTimingPath, $timingPath)
            }
        } finally {
            foreach ($temporaryPath in @($temporaryTimingPath, $backupTimingPath)) {
                if (Test-Path -LiteralPath $temporaryPath) {
                    [IO.File]::Delete($temporaryPath)
                }
            }
        }
    } catch {
        Write-Warning "Provisioning timing persistence failed: $($_.Exception.Message)"
    }
}

if ($Phase -notin @('Library','Prepare')) {
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Provision mode requires an elevated Windows PowerShell process.'
}
if ($Phase -ne 'Registry') {
$ToolVersionPlanPath = Join-Path (Split-Path -Parent $PackagePlanPath) 'tool-versions.json'
foreach ($requiredPath in @($ProjectProvisioningDirectory, $WorkspacesDirectory, $PackagePlanPath, $ToolVersionPlanPath)) {
    if ([string]::IsNullOrWhiteSpace($requiredPath)) {
        throw 'Provisioning requires ProjectProvisioningDirectory and WorkspacesDirectory.'
    }
}
}
}

function Read-ProvisioningToolVersionPlan {
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not [IO.Path]::IsPathRooted($Path) -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Tool version plan is missing: $Path"
    }
    $info = Get-Item -LiteralPath $Path -Force
    if (($info.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or
        $info.Length -le 0 -or $info.Length -gt 131072) {
        throw "Tool version plan is not a bounded regular file: $Path"
    }
    $plan = [IO.File]::ReadAllText($Path) | ConvertFrom-Json
    $properties = @($plan.PSObject.Properties.Name | Sort-Object)
    $tools = @($plan.tools)
    if (($properties -join '|') -cne 'schemaVersion|tools' -or
        $plan.schemaVersion -isnot [int] -or [int]$plan.schemaVersion -ne 2 -or $tools.Count -gt 64) {
        throw 'Tool version plan has an unsupported contract.'
    }
    $versions = @{}
    $series = @{}
    $sources = @{}
    $owners = @{}
    $lastTool = ''
    foreach ($entry in $tools) {
        $entryProperties = @($entry.PSObject.Properties.Name | Sort-Object)
        $tool = [string]$entry.tool
        $version = [string]$entry.version
        $family = [string]$entry.series
        $source = [string]$entry.source
        $entryOwners = @($entry.owners)
        if (($entryProperties -join '|') -cne 'owners|series|source|tool|version' -or
            $entry.tool -isnot [string] -or $entry.version -isnot [string] -or $entry.series -isnot [string] -or $entry.source -isnot [string] -or
            $tool -notmatch '^[A-Za-z0-9@][A-Za-z0-9._+@/-]{0,127}$' -or
            (-not [string]::IsNullOrEmpty($version) -and $version -notmatch '^[A-Za-z0-9][A-Za-z0-9._+-]{0,127}$') -or
            (-not [string]::IsNullOrEmpty($family) -and $family -notmatch '^[A-Za-z0-9][A-Za-z0-9._+-]{0,127}$') -or
            $source -notin @('explicit-provisioning', 'explicit-project-version', 'project-version-file', 'stack-default') -or
            $entryOwners.Count -eq 0 -or $entryOwners.Count -gt 32 -or
            (-not [string]::IsNullOrEmpty($lastTool) -and
                [string]::Compare($lastTool, $tool, [StringComparison]::OrdinalIgnoreCase) -ge 0) -or
            $versions.ContainsKey($tool)) {
            throw "Tool version plan entry is invalid: $tool"
        }
        $lastOwner = ''
        foreach ($owner in $entryOwners) {
            if ($owner -isnot [string] -or [string]::IsNullOrWhiteSpace([string]$owner) -or
                [string]$owner -match '[\r\n\x00]' -or
                (-not [string]::IsNullOrEmpty($lastOwner) -and
                    [string]::Compare($lastOwner, [string]$owner, [StringComparison]::Ordinal) -ge 0)) {
                throw "Tool version plan owner is invalid for $tool."
            }
            $lastOwner = [string]$owner
        }
        $versions[$tool] = $version
        $series[$tool] = $family
        $sources[$tool] = $source
        $owners[$tool] = @($entryOwners)
        $lastTool = $tool
    }
    return [pscustomobject]@{ Versions = $versions; Series = $series; Sources = $sources; Owners = $owners }
}

if ($Phase -notin @('Library','Prepare','Registry')) {
    $global:HerdrSandboxToolVersionPlan = Read-ProvisioningToolVersionPlan -Path $ToolVersionPlanPath
} else {
    $global:HerdrSandboxToolVersionPlan = [pscustomobject]@{ Versions = @{}; Series = @{}; Sources = @{}; Owners = @{} }
}

function Get-ProvisioningToolVersion {
    param(
        [Parameter(Mandatory = $true)][string]$Tool,
        [AllowEmptyString()][string]$Requested = ''
    )
    if (-not $global:HerdrSandboxToolVersionPlan.Versions.ContainsKey($Tool)) {
        if (Test-ProvisioningPreparation) { $global:HerdrSandboxToolVersionPlan.Versions[$Tool] = $Requested }
        return $Requested
    }
    $resolved = [string]$global:HerdrSandboxToolVersionPlan.Versions[$Tool]
    if (-not [string]::IsNullOrWhiteSpace($Requested) -and
        -not [string]::IsNullOrWhiteSpace($resolved) -and
        -not [string]::Equals($Requested, $resolved, [StringComparison]::Ordinal)) {
        throw "Tool $Tool requested version $Requested after preflight resolved $resolved."
    }
    if ([string]::IsNullOrWhiteSpace($resolved) -and -not [string]::IsNullOrWhiteSpace($Requested)) {
        $global:HerdrSandboxToolVersionPlan.Versions[$Tool] = $Requested
        return $Requested
    }
    return $resolved
}

function Get-ProvisioningToolSeries {
    param(
        [Parameter(Mandatory = $true)][string]$Tool,
        [AllowEmptyString()][string]$Requested = ''
    )
    if (-not $global:HerdrSandboxToolVersionPlan.Series.ContainsKey($Tool)) {
        if (Test-ProvisioningPreparation) { $global:HerdrSandboxToolVersionPlan.Series[$Tool] = $Requested }
        return $Requested
    }
    $resolved = [string]$global:HerdrSandboxToolVersionPlan.Series[$Tool]
    if (-not [string]::IsNullOrWhiteSpace($Requested) -and
        -not [string]::IsNullOrWhiteSpace($resolved) -and
        -not [string]::Equals($Requested, $resolved, [StringComparison]::Ordinal)) {
        throw "Tool $Tool requested series $Requested after preflight resolved $resolved."
    }
    if ([string]::IsNullOrWhiteSpace($resolved) -and -not [string]::IsNullOrWhiteSpace($Requested)) {
        $global:HerdrSandboxToolVersionPlan.Series[$Tool] = $Requested
        return $Requested
    }
    return $resolved
}

function Get-ProvisioningToolVersionSource {
    param([Parameter(Mandatory = $true)][string]$Tool)
    if (-not $global:HerdrSandboxToolVersionPlan.Sources.ContainsKey($Tool)) { return '' }
    return [string]$global:HerdrSandboxToolVersionPlan.Sources[$Tool]
}

function Read-ProvisioningPackagePlan {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if (-not [IO.Path]::IsPathRooted($Path) -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "WinGet package plan is missing: $Path"
    }
    $info = Get-Item -LiteralPath $Path -Force
    if (($info.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or
        $info.Length -le 0 -or $info.Length -gt 65536) {
        throw "WinGet package plan is not a bounded regular file: $Path"
    }
    $plan = [IO.File]::ReadAllText($Path) | ConvertFrom-Json
    $properties = @($plan.PSObject.Properties.Name | Sort-Object)
    $defaults = @($plan.defaults)
    $additions = @($plan.additions)
    if (($properties -join '|') -cne 'additions|defaults|schemaVersion|windowsTerminalEdition' -or
        $plan.schemaVersion -isnot [int] -or $plan.windowsTerminalEdition -isnot [string] -or
        [int]$plan.schemaVersion -ne 1 -or
        [string]$plan.windowsTerminalEdition -notin @('stable', 'preview') -or
        $defaults.Count -eq 0 -or $defaults.Count -gt 15 -or $additions.Count -gt 64) {
        throw 'WinGet package plan has an unsupported contract.'
    }
    $known = @{}
    foreach ($id in @(
        'Microsoft.PowerShell',
        'Nushell.Nushell',
        'Starship.Starship',
        'junegunn.fzf',
        'BurntSushi.ripgrep.MSVC',
        'rhysd.actionlint',
        'Git.Git',
        'GitHub.cli',
        'Tailscale.Tailscale',
        'WinDirStat.WinDirStat',
        'Voidstar.FilePilot',
        'ZedIndustries.Zed',
        'Microsoft.UI.Xaml.2.8',
        'Microsoft.WindowsTerminal',
        'Microsoft.WindowsTerminal.Preview'
    )) {
        $known[$id] = $true
    }
    $projectStackPackages = @{}
    foreach ($id in @('GoLang.Go', 'OpenJS.NodeJS', 'Gyan.FFmpeg', 'NSIS.NSIS',
        'Oven-sh.Bun', 'zig.zig', 'Rustlang.Rustup', 'nextest.cargo-nextest', 'Casey.Just',
        'TradingView.TradingViewDesktop', 'astral-sh.uv', 'Kitware.CMake', 'KhronosGroup.VulkanSDK',
        'Microsoft.EdgeWebView2Runtime', 'Cockos.REAPER')) {
        $projectStackPackages[$id] = $true
    }
    $enabled = @{}
    $versions = @{}
    foreach ($group in @(
        [pscustomobject]@{ Entries = $defaults; Defaults = $true },
        [pscustomobject]@{ Entries = $additions; Defaults = $false }
    )) {
        foreach ($entry in @($group.Entries)) {
            $entryProperties = @($entry.PSObject.Properties.Name | Sort-Object)
            $id = [string]$entry.id
            $version = [string]$entry.version
            if (($entryProperties -join '|') -cne 'id|version' -or
                $entry.id -isnot [string] -or $entry.version -isnot [string] -or
                $id -notmatch '^[A-Za-z0-9][A-Za-z0-9._+-]{0,127}$' -or
                (-not [string]::IsNullOrEmpty($version) -and
                    $version -notmatch '^[A-Za-z0-9][A-Za-z0-9._+-]{0,127}$') -or
                $enabled.ContainsKey($id) -or $known.ContainsKey($id) -ne [bool]$group.Defaults -or
                (-not [bool]$group.Defaults -and
                    ($projectStackPackages.ContainsKey($id) -or
                        $id -match '^Python\.Python\.\d+\.\d+$' -or
                        $id -match '^Microsoft\.DotNet\.SDK\.\d+$' -or
                        $id -match '^Microsoft\.OpenJDK\.\d+$'))) {
                throw "WinGet package plan entry is invalid: $id"
            }
            $enabled[$id] = $true
            $versions[$id] = $version
        }
    }
    foreach ($id in @('Microsoft.PowerShell', 'Nushell.Nushell')) {
        if (-not $enabled.ContainsKey($id)) {
            throw "WinGet package plan is missing Core package $id."
        }
    }
    $terminalID = 'Microsoft.WindowsTerminal'
    $otherTerminalID = 'Microsoft.WindowsTerminal.Preview'
    if ([string]$plan.windowsTerminalEdition -ceq 'preview') {
        $terminalID = 'Microsoft.WindowsTerminal.Preview'
        $otherTerminalID = 'Microsoft.WindowsTerminal'
    }
    $terminalEnabled = $enabled.ContainsKey($terminalID)
    if ($enabled.ContainsKey($otherTerminalID) -or
        $terminalEnabled -ne $enabled.ContainsKey('Microsoft.UI.Xaml.2.8')) {
        throw 'WinGet package plan Windows Terminal selection is inconsistent.'
    }
    return [pscustomobject]@{
        Data = $plan
        Enabled = $enabled
        Versions = $versions
        TerminalID = $terminalID
    }
}

if ($Phase -notin @('Library','Prepare','Registry')) {
    $provisioningPackagePlan = Read-ProvisioningPackagePlan -Path $PackagePlanPath
    $WindowsTerminalEdition = [string]$provisioningPackagePlan.Data.windowsTerminalEdition
}

function Test-ProvisioningPackageEnabled {
    param([Parameter(Mandatory = $true)][string]$Id)
    return $provisioningPackagePlan.Enabled.ContainsKey($Id)
}

function Get-ProvisioningPackageVersion {
    param([Parameter(Mandatory = $true)][string]$Id)
    if (-not (Test-ProvisioningPackageEnabled -Id $Id)) {
        throw "WinGet package is not enabled in the resolved plan: $Id"
    }
    return [string]$provisioningPackagePlan.Versions[$Id]
}

function Install-ProvisioningNushell {
    param([string]$Version = '')
    $packageID = 'Nushell.Nushell'
    if ($Version -eq '') { $Version = Get-ProvisioningPackageVersion -Id $packageID }
    $metadata = Get-ProvisioningWinGetMetadata -Role 'Nushell' -Id $packageID -Version $Version `
        -Architecture 'x64' -InstallerType 'wix'
    if ([string]$metadata.Id -cne $packageID -or [string]$metadata.Architecture -cne 'x64' -or
        [string]$metadata.InstallerType -cne 'wix' -or
        [string]$metadata.Version -notmatch '^(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)$') {
        throw "Nushell metadata is unsupported: $($metadata.Id) $($metadata.Version) $($metadata.Architecture)"
    }
    $Version = [string]$metadata.Version

    Write-Output "Installing Nushell $Version..."
    Install-ProvisioningCachedPackage -Role 'Nushell' -Metadata $metadata -DownloadSource 'WinGet' `
        -Adapter 'MSI' -ExecutableName 'nu.exe' -InstallerArguments @('ALLUSERS=1')

}

function Initialize-ProvisioningPowerShellProfile {
    $path = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell\profile.ps1'
    Assert-ProvisioningPathAncestors $path
    $directory = Split-Path -Parent $path
    New-Item -ItemType Directory -Path $directory -Force | Out-Null
    $lines = @'
$env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
'@
    if ((Test-ProvisioningPackageEnabled -Id 'Starship.Starship') -and (Test-ProvisioningDependencyReady 'Package Starship.Starship')) {
        $lines += "`r`nInvoke-Expression (&starship init powershell)"
    }
    if (-not (Test-ProvisioningWorkstation)) {
        $lines += @'

$env:PLAYWRIGHT_MCP_EXTENSION_TOKEN = [Environment]::GetEnvironmentVariable('PLAYWRIGHT_MCP_EXTENSION_TOKEN', 'Machine')
'@
    }
    $lines += "`r`n"
    if (Test-Path -LiteralPath $path) {
        $item = Get-Item -LiteralPath $path -Force
        if ($item.PSIsContainer -or $item.Length -gt 1048576) { throw 'Existing PowerShell profile is unsafe.' }
    }
    [IO.File]::WriteAllText($path, $lines, (New-Object Text.UTF8Encoding($false)))
    if ([IO.File]::ReadAllText($path) -cne $lines) { throw 'PowerShell profile read-back failed.' }
}

function Initialize-ProvisioningNushell {
    param([string]$Version = '')

    # WinGet owns the selected installation scope. Its per-user installation is
    # just as valid as its machine installation; do not guess a second path here.
    $resolvedCommand = Get-Command 'nu.exe' -CommandType Application -ErrorAction Stop |
        Select-Object -First 1
    $expectedCommand = [IO.Path]::GetFullPath([string]$resolvedCommand.Source)
    Assert-ProvisioningPathAncestors $expectedCommand
    if (-not (Test-Path -LiteralPath $expectedCommand -PathType Leaf) -or
        ((Get-Item -LiteralPath $expectedCommand -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Nushell command is missing or unsafe: $expectedCommand"
    }
    Invoke-ProvisioningNative -Role 'Nushell command smoke' -FilePath $expectedCommand `
        -ArgumentList @('--version') -TimeoutSeconds 30 | Out-Null

    $nushellDataDirectory = [IO.Path]::GetFullPath((Join-Path $env:APPDATA 'nushell'))
    $expectedAppDataRoot = [IO.Path]::GetFullPath($env:APPDATA).TrimEnd('\') + '\'
    if (-not $nushellDataDirectory.StartsWith($expectedAppDataRoot, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Nushell data directory is outside the guest user profile: $nushellDataDirectory"
    }
    $nushellVendorDirectory = Join-Path $nushellDataDirectory 'vendor'
    $nushellAutoloadDirectory = Join-Path $nushellVendorDirectory 'autoload'
    foreach ($directory in @($nushellDataDirectory, $nushellVendorDirectory, $nushellAutoloadDirectory)) {
        if (-not (Test-Path -LiteralPath $directory)) {
            New-Item -ItemType Directory -Path $directory | Out-Null
        }
        $directoryInfo = Get-Item -LiteralPath $directory -Force
        if (-not $directoryInfo.PSIsContainer -or
            ($directoryInfo.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Nushell initialization directory is unsafe: $directory"
        }
    }

    $nushellInitializationLines = New-Object 'Collections.Generic.List[string]'
    $nushellInitializationLines.Add('$env.config.show_banner = false')
    $expectedStarshipShell = ''
    if ((Test-ProvisioningPackageEnabled -Id 'Starship.Starship') -and (Test-ProvisioningDependencyReady 'Package Starship.Starship')) {
        $starshipCommand = Get-Command 'starship.exe' -CommandType Application -ErrorAction Stop |
            Select-Object -First 1
        $starshipInitialization = @(Invoke-ProvisioningNative -Role 'Nushell Starship initialization generation' `
            -FilePath $starshipCommand.Source -ArgumentList @('init', 'nu') -TimeoutSeconds 30)
        if ($starshipInitialization.Count -eq 0) {
            throw 'Starship returned empty Nushell initialization.'
        }
        foreach ($line in $starshipInitialization) { $nushellInitializationLines.Add([string]$line) }
        $expectedStarshipShell = 'nu'
    }
    $nushellInitialization = [string]::Join(
        [Environment]::NewLine,
        [string[]]$nushellInitializationLines.ToArray()
    ) + [Environment]::NewLine
    $initializationName = if (Test-ProvisioningWorkstation) { 'herdr-workstation.nu' } else { 'herdr-sandbox.nu' }
    $nushellInitializationPath = Join-Path $nushellAutoloadDirectory $initializationName
    if (Test-Path -LiteralPath $nushellInitializationPath) {
        $initializationInfo = Get-Item -LiteralPath $nushellInitializationPath -Force
        if ($initializationInfo.PSIsContainer -or
            ($initializationInfo.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Nushell initialization file is unsafe: $nushellInitializationPath"
        }
    }
    if (-not (Test-Path -LiteralPath $nushellInitializationPath -PathType Leaf) -or
        [IO.File]::ReadAllText($nushellInitializationPath) -cne $nushellInitialization) {
        # This product-owned vendor/autoload file is generated configuration, not
        # the user's config.nu. Starship's generated session data can change on
        # every run, so both transports must refresh it through this same owner.
        [IO.File]::WriteAllText(
            $nushellInitializationPath,
            $nushellInitialization,
            (New-Object Text.UTF8Encoding($false))
        )
    }
    if ([IO.File]::ReadAllText($nushellInitializationPath) -cne $nushellInitialization) {
        throw 'Nushell initialization read-back failed.'
    }
    $nushellProbeOutput = @(Invoke-ProvisioningNative -Role 'Nushell initialization smoke' `
        -FilePath $expectedCommand -ArgumentList @(
            '--no-config-file',
            '--commands',
            ('source ($nu.data-dir | path join "vendor/autoload/' + $initializationName + '"); [$nu.data-dir, $env.config.show_banner, ($env.STARSHIP_SHELL? | default "")] | to json --raw')
        ) -TimeoutSeconds 30)
    try {
        $nushellProbe = @((($nushellProbeOutput -join [Environment]::NewLine) | ConvertFrom-Json))
    } catch {
        throw "Nushell initialization returned invalid JSON: $($_.Exception.Message)"
    }
    if ($nushellProbe.Count -ne 3 -or
        [IO.Path]::GetFullPath([string]$nushellProbe[0]) -ine $nushellDataDirectory -or
        [bool]$nushellProbe[1] -ne $false -or [string]$nushellProbe[2] -cne $expectedStarshipShell) {
        throw 'Nushell Starship and banner configuration verification failed.'
    }
    Write-Output "Nushell ready: $Version"
}

function New-ProvisioningNativeSpec {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Role,
        [Parameter(Mandatory = $true)]
        [object]$FilePath,
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [string[]]$ArgumentList,
        [int[]]$SuccessExitCodes = @(0),
        [switch]$TerminateDescendantsAfterRootExit,
        [int]$TimeoutSeconds = 1800,
        [string]$WorkingDirectory = ''
    )

    $acceptedExitCodes = @{}
    foreach ($successExitCode in @($SuccessExitCodes)) {
        if ($successExitCode -lt 0 -or $successExitCode -gt 65535 -or
            $acceptedExitCodes.ContainsKey([int]$successExitCode)) {
            throw "$Role success exit-code contract is empty, duplicate, or out of bounds."
        }
        $acceptedExitCodes[[int]$successExitCode] = $true
    }
    if ($acceptedExitCodes.Count -eq 0 -or $acceptedExitCodes.Count -gt 8) {
        throw "$Role success exit-code contract is empty, duplicate, or out of bounds."
    }

    $pathValues = @($FilePath)
    if ($pathValues.Count -ne 1) {
        throw "$Role executable resolved to $($pathValues.Count) values; expected exactly one."
    }
    $resolvedFilePath = [string]$pathValues[0]
    if ([string]::IsNullOrWhiteSpace($resolvedFilePath)) {
        throw "$Role executable path is empty."
    }
    $command = Get-Command $resolvedFilePath -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $command) {
        throw "$Role executable is not available: $resolvedFilePath"
    }
    if ($TimeoutSeconds -lt 1 -or $TimeoutSeconds -gt 7200) {
        throw "$Role timeout must be between 1 and 7200 seconds."
    }
    if ([string]::IsNullOrWhiteSpace($WorkingDirectory)) {
        $location = Get-Location
        if ([string]$location.Provider.Name -cne 'FileSystem') {
            throw "$Role requires a filesystem working directory."
        }
        $WorkingDirectory = [string]$location.ProviderPath
    }
    if (-not [IO.Path]::IsPathRooted($WorkingDirectory) -or
        -not (Test-Path -LiteralPath $WorkingDirectory -PathType Container)) {
        throw "$Role working directory is unavailable: $WorkingDirectory"
    }

    $spec = New-Object HerdrSandbox.ProvisioningProcessSpec
    $spec.Role = $Role
    $spec.FilePath = [string]$command.Source
    $spec.Arguments = [string[]]@($ArgumentList)
    $spec.WorkingDirectory = [IO.Path]::GetFullPath($WorkingDirectory)
    $spec.TimeoutMilliseconds = $TimeoutSeconds * 1000
    $spec.SuccessExitCodes = [int[]]@($acceptedExitCodes.Keys | Sort-Object)
    $spec.TerminateDescendantsAfterRootExit = [bool]$TerminateDescendantsAfterRootExit
    return $spec
}

function ConvertFrom-ProvisioningNativeOutput {
    param([AllowEmptyString()][string]$Text)

    if ([string]::IsNullOrEmpty($Text)) { return @() }
    $trimmed = $Text.TrimEnd([char[]]@("`r", "`n"))
    if ([string]::IsNullOrEmpty($trimmed)) { return @() }
    return @($trimmed -split "`r?`n")
}

function Invoke-ProvisioningNativeResult {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Role,
        [Parameter(Mandatory = $true)]
        [object]$FilePath,
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [string[]]$ArgumentList,
        [int[]]$SuccessExitCodes = @(0),
        [switch]$TerminateDescendantsAfterRootExit,
        [switch]$ForwardOutput,
        [switch]$SeparateErrorOutput,
        [switch]$AsStandardUser,
        [int]$TimeoutSeconds = 1800,
        [string]$WorkingDirectory = ''
    )

    $spec = New-ProvisioningNativeSpec -Role $Role -FilePath $FilePath -ArgumentList $ArgumentList `
        -SuccessExitCodes $SuccessExitCodes `
        -TerminateDescendantsAfterRootExit:$TerminateDescendantsAfterRootExit `
        -TimeoutSeconds $TimeoutSeconds -WorkingDirectory $WorkingDirectory
    $spec.ForwardOutput = [bool]$ForwardOutput
    $spec.SeparateErrorOutput = [bool]$SeparateErrorOutput
    $spec.AsStandardUser = [bool]$AsStandardUser
    Write-ProvisioningProgress -Message $Role
    $stopwatch = [Diagnostics.Stopwatch]::StartNew()
    try {
        $result = [HerdrSandbox.ProvisioningProcess]::Run($spec)
    } finally {
        $stopwatch.Stop()
    }
    Write-ProvisioningTiming -Role $Role -Seconds $stopwatch.Elapsed.TotalSeconds
    return $result
}

function Invoke-ProvisioningNative {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Role,
        [Parameter(Mandatory = $true)]
        [object]$FilePath,
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [string[]]$ArgumentList,
        [int[]]$SuccessExitCodes = @(0),
        [switch]$TerminateDescendantsAfterRootExit,
        [switch]$SeparateErrorOutput,
        [int]$TimeoutSeconds = 1800,
        [string]$WorkingDirectory = ''
    )

    # Every invocation owns the complete tree. The opt-in cleanup applies only after the root is terminal.
    $result = Invoke-ProvisioningNativeResult -Role $Role -FilePath $FilePath -ArgumentList $ArgumentList `
        -SuccessExitCodes $SuccessExitCodes `
        -SeparateErrorOutput:$SeparateErrorOutput `
        -TerminateDescendantsAfterRootExit:$TerminateDescendantsAfterRootExit `
        -TimeoutSeconds $TimeoutSeconds -WorkingDirectory $WorkingDirectory
    $output = @(ConvertFrom-ProvisioningNativeOutput -Text ([string]$result.Output))
    if (-not $result.Succeeded) {
        $details = Get-ProvisioningBoundedDiagnosticText `
            -Text ((@($result.Output, $result.ErrorOutput) -join [Environment]::NewLine).Trim()) -MaximumBytes 3000
        if ($result.TimedOut) {
            throw "$Role exceeded $TimeoutSeconds seconds. $details"
        }
        if ($result.Stopped) {
            throw [OperationCanceledException]::new("$Role was stopped before completion. $details")
        }
        throw "$Role failed with exit code $($result.ExitCode). $details"
    }
    if ($SeparateErrorOutput -and -not [string]::IsNullOrWhiteSpace($result.ErrorOutput)) {
        Write-Warning ([string]$result.ErrorOutput)
    }
    return $output
}

function Invoke-ProvisioningExtensionScript {
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('User', 'Project')]
        [string]$Kind,
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [string]$WorkspaceName = '',
        [string]$ProjectDirectory = ''
    )

    try {
        if ($Kind -ceq 'Project') {
            & $Path -ProjectDirectory $ProjectDirectory
            return
        }
        & $Path
    } catch {
        if ($_.Exception -is [OperationCanceledException]) { throw }
        if ($Kind -ceq 'Project') {
            throw [InvalidOperationException]::new("Custom project provisioning profile for workspace `"$WorkspaceName`" (<workspace>\.herdr-sandbox\provision.ps1) failed: $($_.Exception.Message)", $_.Exception)
        }
        throw [InvalidOperationException]::new("Custom global user provisioning profile (%APPDATA%\herdr-sandbox\user.ps1) failed: $($_.Exception.Message)", $_.Exception)
    }
}

function Test-ProvisioningTerminalError {
    param([Parameter(Mandatory = $true)][Exception]$Exception)
    for ($cause = $Exception; $null -ne $cause; $cause = $cause.InnerException) {
        if ($cause -is [OperationCanceledException] -or
            $cause -is [Management.Automation.PipelineStoppedException] -or
            $cause.Data['ProvisioningTerminal'] -eq $true) { return $true }
    }
    return $false
}

function Get-ProvisioningStepFingerprint {
    param([string[]]$Files = @(), [string[]]$Values = @())
    $parts = @($Values)
    foreach ($path in $Files) {
        $item = Get-Item -LiteralPath $path -Force
        if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw [Security.SecurityException]::new("Provisioning step input is unsafe: $path")
        }
        $parts += (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
    }
    $hash = [Security.Cryptography.SHA256]::Create()
    try {
        return [BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes(
            (ConvertTo-Json -InputObject @($parts) -Compress)))).Replace('-', '').ToLowerInvariant()
    } finally { $hash.Dispose() }
}

function Initialize-ProvisioningSteps {
    param([string]$Path, [bool]$Resume, [string[]]$ImplementationFiles)
    # Profiles execute in separate script scopes in this same provisioning process.
    $global:HerdrSandboxStepState = @{
        Path = $Path
        Steps = @{}
        Results = [ordered]@{}
        Implementation = Get-ProvisioningStepFingerprint -Files $ImplementationFiles
        StackImplementation = ''
    }
    if ([string]::IsNullOrEmpty($Path)) { return }
    if (-not [IO.Path]::IsPathRooted($Path)) { throw 'Provisioning step state path must be absolute.' }
    for ($parent = Split-Path -Parent $Path; $parent; $parent = Split-Path -Parent $parent) {
        $item = Get-Item -LiteralPath $parent -Force
        if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw [Security.SecurityException]::new('Provisioning step state parent is unsafe.')
        }
    }
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $item = Get-Item -LiteralPath $Path -Force
    if ($item.PSIsContainer -or $item.Length -gt 65536 -or
        ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw [Security.SecurityException]::new('Provisioning step state is unsafe or oversized.')
    }
    $state = [IO.File]::ReadAllText($Path) | ConvertFrom-Json
    if ((@($state.PSObject.Properties.Name | Sort-Object) -join '|') -cne 'schemaVersion|steps' -or
        $state.schemaVersion -ne 1 -or $null -eq $state.steps -or @($state.steps).Count -gt 128) {
        throw 'Provisioning step state has an unsupported contract.'
    }
    $seen = @{}
    foreach ($step in @($state.steps)) {
        if ((@($step.PSObject.Properties.Name | Sort-Object) -join '|') -cne 'fingerprint|name' -or
            [string]$step.name -notmatch '^[A-Za-z0-9][A-Za-z0-9 ._+-]{0,255}$' -or
            [string]$step.fingerprint -cnotmatch '^[0-9a-f]{64}$' -or $seen.ContainsKey([string]$step.name)) {
            throw 'Provisioning step state contains an invalid or duplicate entry.'
        }
        $seen[[string]$step.name] = $true
        if ($Resume) { $global:HerdrSandboxStepState.Steps[[string]$step.name] = [string]$step.fingerprint }
    }
}

function Save-ProvisioningSteps {
    if ([string]::IsNullOrEmpty($global:HerdrSandboxStepState.Path)) { return }
    $steps = @($global:HerdrSandboxStepState.Steps.Keys | Sort-Object | ForEach-Object {
        [ordered]@{ name = $_; fingerprint = $global:HerdrSandboxStepState.Steps[$_] }
    })
    if ($steps.Count -gt 128) { throw 'Provisioning step state exceeds its bounded contract.' }
    $temporary = $global:HerdrSandboxStepState.Path + '.' + [Guid]::NewGuid().ToString('N') + '.tmp'
    try {
        [IO.File]::WriteAllText($temporary, ([ordered]@{ schemaVersion = 1; steps = $steps } |
            ConvertTo-Json -Depth 4 -Compress), (New-Object Text.UTF8Encoding($false)))
        if (Test-Path -LiteralPath $global:HerdrSandboxStepState.Path) {
            [IO.File]::Replace($temporary, $global:HerdrSandboxStepState.Path, [NullString]::Value)
        } else { [IO.File]::Move($temporary, $global:HerdrSandboxStepState.Path) }
    } catch {
        $_.Exception.Data['ProvisioningTerminal'] = $true
        throw
    } finally {
        if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force }
    }
}

function Invoke-ProvisioningStep {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][scriptblock]$Action,
        [string[]]$InputFiles = @(),
        [string[]]$InputValues = @(),
        [ref]$Disposition,
        [AllowEmptyCollection()][Collections.Generic.List[string]]$Failures,
        [switch]$Transient
    )
    if (-not $Transient) {
    $fingerprint = Get-ProvisioningStepFingerprint -Files $InputFiles `
        -Values (@($global:HerdrSandboxStepState.Implementation) + $InputValues)
    if ($global:HerdrSandboxStepState.Steps[$Name] -ceq $fingerprint) {
        if ($null -ne $Disposition) { $Disposition.Value = 'retained' }
        Write-ProvisioningProgress -Message "Keeping completed step: $Name"
        return
    }
    # Invalidate before execution, so interruption cannot retain old success.
    $global:HerdrSandboxStepState.Steps.Remove($Name)
    Save-ProvisioningSteps
    }
    $optionalCount = $OptionalFailures.Count
    $failureCount = if ($null -ne $Failures) { $Failures.Count } else { 0 }
    & $Action
    $developmentFailed = $null -ne $Failures -and $Failures.Count -gt $failureCount
    if ($OptionalFailures.Count -eq $optionalCount -and -not $developmentFailed) {
        if (-not $Transient) {
            $global:HerdrSandboxStepState.Steps[$Name] = $fingerprint
            Save-ProvisioningSteps
        }
        if ($null -ne $Disposition) { $Disposition.Value = 'succeeded' }
    } elseif ($null -ne $Disposition) {
        $Disposition.Value = if ($developmentFailed) { 'failed' } else { 'unavailable' }
    }
}

function Invoke-ProvisioningIndependentStep {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][scriptblock]$Action,
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][Collections.Generic.List[string]]$Failures,
        [string[]]$InputFiles = @(),
        [string[]]$InputValues = @(),
        [System.Collections.IDictionary]$Results,
        [string[]]$Requires = @(),
        [switch]$Transient
    )

    if ($null -eq $Results) { $Results = $global:HerdrSandboxStepState.Results }
    if ($null -ne $Results) {
        $blocked = @($Requires | Where-Object { -not $Results.Contains($_) -or $Results[$_].status -notin @('succeeded', 'retained') })
        if ($blocked.Count -gt 0) {
            $message = 'Required steps did not succeed: ' + ($blocked -join ', ')
            $Results[$Name] = [ordered]@{ status = 'blocked'; message = $message }
            $Failures.Add("${Name}: $message")
            Write-Warning "${Name}: $message"
            return
        }
    }
    try {
        $disposition = 'succeeded'
        Invoke-ProvisioningStep -Name $Name -Action $Action -InputFiles $InputFiles -InputValues $InputValues -Disposition ([ref]$disposition) -Failures $Failures -Transient:$Transient
        if ($null -ne $Results) { $Results[$Name] = [ordered]@{ status = $disposition; message = '' } }
    } catch {
        if (Test-ProvisioningTerminalError -Exception $_.Exception) { throw }
        $message = Get-ProvisioningBoundedDiagnosticText -Text "$Name`: $($_.Exception.Message)" -MaximumBytes 3000
        $Failures.Add($message)
        if ($null -ne $Results) { $Results[$Name] = [ordered]@{ status = 'failed'; message = $message } }
        Write-Warning "$message Independent provisioning will continue."
    }
}

function Invoke-ProvisioningStackStep {
    param([string]$Name, [scriptblock]$Action, [string[]]$Requires = @(), [string[]]$InputValues = @(), [switch]$Retain)
    # Stack actions also restore process-local environments. Their enclosing
    # profile owns durable completion; package adapters retain installed work.
    if (Test-ProvisioningPreparation) { & $Action; return }
    if (Test-ProvisioningWorkstation) {
        if (-not (Test-ProvisioningDependencyReady $Name)) { & $Action }
        return
    }
    $failureOwner = Get-Variable -Name DevelopmentFailures -ErrorAction SilentlyContinue
    if ($null -eq $failureOwner -or $null -eq $failureOwner.Value) { & $Action; return }
    $inputs = @($global:HerdrSandboxStepState.StackImplementation) + $InputValues
    foreach ($dependency in $Requires) { $inputs += @($dependency, [string](Test-ProvisioningDependencyReady $dependency)) }
    $fingerprint = Get-ProvisioningStepFingerprint -Values $inputs
    $results = $global:HerdrSandboxStepState.Results
    if ($results.Contains($Name) -and $results[$Name].Contains('inputs') -and $results[$Name].inputs -ceq $fingerprint) {
        if ($results[$Name].status -in @('failed','blocked')) { $failureOwner.Value.Add("$Name remains unavailable in this run; no repeated attempt.") }
        elseif ($results[$Name].status -eq 'unavailable') { $OptionalFailures.Add("$Name remains unavailable in this run.") }
        return
    }
    Invoke-ProvisioningIndependentStep -Name $Name -Action $Action -Requires $Requires -Transient:(-not $Retain) `
        -Failures $failureOwner.Value -InputValues $inputs
    $results[$Name].inputs = $fingerprint
}

function Start-ProvisioningNativeGroup {
    param(
        [Parameter(Mandatory = $true)]
        [Collections.IDictionary[]]$Tasks
    )

    if ($Tasks.Count -ne [HerdrSandbox.ProvisioningProcess]::MaximumGroupTasks) {
        throw 'A provisioning native group requires exactly two tasks.'
    }
    if ($null -ne $global:HerdrSandboxActiveProvisioningNativeGroup) {
        throw 'A provisioning native group is already active.'
    }
    $allowedProperties = @('Role', 'FilePath', 'ArgumentList', 'SuccessExitCodes', 'TimeoutSeconds', 'WorkingDirectory')
    $specs = @()
    foreach ($task in $Tasks) {
        $unknownProperties = @($task.Keys | Where-Object { [string]$_ -notin $allowedProperties })
        if ($unknownProperties.Count -ne 0 -or -not $task.Contains('Role') -or -not $task.Contains('FilePath')) {
            throw "Provisioning native group task has an unsupported contract: $($unknownProperties -join ', ')"
        }
        $arguments = if ($task.Contains('ArgumentList')) { [string[]]@($task['ArgumentList']) } else { [string[]]@() }
        $exitCodes = if ($task.Contains('SuccessExitCodes')) { [int[]]@($task['SuccessExitCodes']) } else { [int[]]@(0) }
        $timeout = if ($task.Contains('TimeoutSeconds')) { [int]$task['TimeoutSeconds'] } else { 1800 }
        $workingDirectory = if ($task.Contains('WorkingDirectory')) { [string]$task['WorkingDirectory'] } else { '' }
        $specs += New-ProvisioningNativeSpec -Role ([string]$task['Role']) -FilePath $task['FilePath'] `
            -ArgumentList $arguments -SuccessExitCodes $exitCodes -TimeoutSeconds $timeout `
            -WorkingDirectory $workingDirectory
    }
    $typedSpecs = [HerdrSandbox.ProvisioningProcessSpec[]]@($specs)
    $roles = @($typedSpecs | ForEach-Object { $_.Role })
    Write-ProvisioningProgress -Message ('Starting parallel work: ' + ($roles -join ', '))
    $group = [HerdrSandbox.ProvisioningProcess]::StartGroup($typedSpecs)
    $global:HerdrSandboxActiveProvisioningNativeGroup = $group
    $global:HerdrSandboxActiveProvisioningNativeRoles = $roles
    return $group
}

function Complete-ProvisioningNativeGroup {
    param(
        [Parameter(Mandatory = $true)]
        [HerdrSandbox.ProvisioningProcessGroup]$Group,
        [ref]$TaskResults
    )

    if (-not [object]::ReferenceEquals($global:HerdrSandboxActiveProvisioningNativeGroup, $Group)) {
        throw 'Provisioning native group is not the active group.'
    }
    try {
        $results = @($Group.Complete())
        if ($null -ne $TaskResults) { $TaskResults.Value = $results }
    } finally {
        $Group.Dispose()
        $global:HerdrSandboxActiveProvisioningNativeGroup = $null
        $global:HerdrSandboxActiveProvisioningNativeRoles = @()
    }
    $failures = @()
    foreach ($result in $results) {
        Write-ProvisioningTiming -Role ([string]$result.Role) -Seconds ([double]$result.ElapsedMilliseconds / 1000.0)
        if (-not $result.Succeeded) {
            $state = "exit code $($result.ExitCode)"
            if ($result.TimedOut) { $state = 'timeout' }
            elseif ($result.Stopped) { $state = 'stopped' }
            $detail = Get-ProvisioningBoundedDiagnosticText -Text ([string]$result.Output) -MaximumBytes 3000
            $failures += "$($result.Role): $state. $detail"
        }
    }
    if ($failures.Count -ne 0) {
        throw ('Parallel provisioning failed: ' + ($failures -join ' | '))
    }
    Write-ProvisioningProgress -Message ('Parallel work completed: ' + (($results | ForEach-Object { $_.Role }) -join ', '))
    return $results
}

function Stop-ProvisioningNativeGroup {
    param(
        [Parameter(Mandatory = $true)]
        [HerdrSandbox.ProvisioningProcessGroup]$Group
    )

    if ([object]::ReferenceEquals($global:HerdrSandboxActiveProvisioningNativeGroup, $Group)) {
        try {
            $Group.Stop()
        } finally {
            $Group.Dispose()
            $global:HerdrSandboxActiveProvisioningNativeGroup = $null
            $global:HerdrSandboxActiveProvisioningNativeRoles = @()
        }
    }
}

function Update-ProvisioningPath {
    # Preparation exposes its private tools only to this process. Replacing that
    # PATH with registry values would discard the just-prepared command directory.
    if (Test-ProvisioningPreparation) { return }
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $entries = @($machinePath, $userPath)
    $windowsApps = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps'
    if ((Test-Path -LiteralPath $windowsApps -PathType Container) -and
        @(@($entries -join ';') -split ';' | Where-Object {
                -not [string]::IsNullOrWhiteSpace($_) -and $_.TrimEnd('\') -ieq $windowsApps.TrimEnd('\')
            }).Count -eq 0) {
        $entries += $windowsApps
    }
    $env:Path = @($entries | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -join ';'
}

function Wait-ProvisioningCommandAvailable {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Role,
        [Parameter(Mandatory = $true)]
        [string]$Name,
        [int]$TimeoutSeconds = 120,
        [int]$DelayMilliseconds = 500,
        [AllowEmptyCollection()]
        [string[]]$CommandSourceExclusion = @()
    )

    if ($TimeoutSeconds -lt 1 -or $TimeoutSeconds -gt 300 -or
        $DelayMilliseconds -lt 25 -or $DelayMilliseconds -gt 2000) {
        throw "$Role command readiness settings are out of bounds."
    }
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    do {
        Update-ProvisioningPath
        $commands = @(Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue)
        foreach ($sourceExclusion in @($CommandSourceExclusion)) {
            if (-not [string]::IsNullOrWhiteSpace([string]$sourceExclusion)) {
                $pattern = [string]$sourceExclusion
                $commands = @($commands | Where-Object { ([string]$_.Source) -notlike $pattern })
            }
        }
        $command = $commands | Select-Object -First 1
        if ($null -ne $command) {
            return $command.Source
        }
        Start-Sleep -Milliseconds $DelayMilliseconds
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "$Role command did not become available within $TimeoutSeconds seconds: $Name"
}

function Add-ProvisioningMachinePath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Directory
    )

    if (-not (Test-Path -LiteralPath $Directory -PathType Container)) {
        throw "PATH directory is missing: $Directory"
    }
    $target = Get-ProvisioningEnvironmentTarget
    $machinePath = [Environment]::GetEnvironmentVariable('Path', $target)
    $entries = @($machinePath -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $directoryPath = $Directory.TrimEnd('\')
    $otherEntries = @($entries | Where-Object {
            -not [string]::Equals($_.TrimEnd('\'), $directoryPath, [StringComparison]::OrdinalIgnoreCase)
        })
    $updatedPath = (@($Directory) + $otherEntries) -join ';'
    if (-not [string]::Equals([string]$machinePath, $updatedPath, [StringComparison]::Ordinal)) {
        [Environment]::SetEnvironmentVariable('Path', $updatedPath, $target)
    }
    if (Test-ProvisioningPreparation) { return }
    Update-ProvisioningPath
}

function Get-ProvisioningPath {
    param([string]$RelativePath = '')
    $root = [Environment]::GetEnvironmentVariable('HERDR_PROVISIONING_ROOT', 'Process')
    if ([string]::IsNullOrEmpty($root)) { $root = 'C:\HerdrSandbox' }
    if (($PackageCacheDirectory -ne '' -or (Test-ProvisioningWorkstation)) -and $RelativePath -match '^cache(?:[\\/](.*))?$') {
        # Downloads are machine-local, hash-verified reusable inputs, not per-run
        # control state. This also keeps VS layouts below its 80-character limit.
        $RelativePath = [string]$Matches[1]
        $root = if ($PackageCacheDirectory -ne '') { $PackageCacheDirectory } else { Join-Path $env:ProgramData 'herdr-workstation\cache' }
    } elseif ((Test-ProvisioningWorkstation) -and $RelativePath -match '^(?:visual-studio|toolchains[\\/]visual-studio)(?:[\\/]|$)') {
        # VS layout and installation paths have vendor length limits. These are
        # machine tool inputs/effects, not per-attempt control-state directories.
        $root = Join-Path $env:ProgramData 'herdr-workstation'
    }
    if ($root -notmatch '^[A-Za-z]:\\') { throw [Security.SecurityException]::new('Provisioning root must be an absolute local drive path.') }
    $root = [IO.Path]::GetFullPath($root).TrimEnd('\')
    if ($root.Length -le 2) { throw [Security.SecurityException]::new('Provisioning root must not be a drive root.') }
    $result = $root
    if (-not [string]::IsNullOrEmpty($RelativePath)) {
        $result = [IO.Path]::GetFullPath((Join-Path $root $RelativePath))
        if (-not $result.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase)) { throw [Security.SecurityException]::new('Provisioning path escapes its selected root.') }
    }
    Assert-ProvisioningPathAncestors $result
    return $result
}

function Assert-ProvisioningPathAncestors {
    param([string]$Path)
    for ($current = $Path; $current; $current = Split-Path -Parent $current) {
        if (Test-Path -LiteralPath $current) {
            $item = Get-Item -LiteralPath $current -Force
            if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or ($current -ine $Path -and -not $item.PSIsContainer)) {
                throw [Security.SecurityException]::new("Provisioning path has an unsafe ancestor: $current")
            }
        }
    }
}

function Get-ProvisioningEnvironmentTarget {
    if (Test-ProvisioningPreparation) { return 'Process' }
    if (Test-ProvisioningWorkstation) { return 'User' }
    return 'Machine'
}

function Get-ProvisioningUserPath {
    param([string]$RelativePath)
    if (-not (Test-ProvisioningWorkstation)) { return Get-ProvisioningPath $RelativePath }
    if (-not [IO.Path]::IsPathRooted($env:LOCALAPPDATA)) { throw 'Local application data is not absolute.' }
    $root = [IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'herdr-workstation')).TrimEnd('\')
    $result = [IO.Path]::GetFullPath((Join-Path $root $RelativePath))
    if (-not $result.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase)) { throw [Security.SecurityException]::new('User runtime path escapes its selected root.') }
    Assert-ProvisioningPathAncestors $result
    return $result
}

function Test-ProvisioningWorkstation {
    return $env:HERDR_PROVISIONING_TARGET -ceq 'workstation'
}

function Test-ProvisioningPreparation {
    $preparation = Get-Variable -Name ProvisioningPreparation -Scope Script -ErrorAction SilentlyContinue
    return $null -ne $preparation -and [bool]$preparation.Value
}

function Get-ProvisioningPreparedMetadata {
    param([string]$Id, [string]$Architecture, [string]$InstallerType, [string]$Scope = '', [string]$Version = '', [object]$Inputs = $global:HerdrSandboxPreparedInputs)
    if ($null -eq $Inputs) { return $null }
    $preparedMatches = @($Inputs.packages | Where-Object {
        $_.metadata.Id -ieq $Id -and $_.metadata.Architecture -ieq $Architecture -and
        $_.metadata.InstallerType -ieq $InstallerType -and $_.metadata.Scope -ieq $Scope -and
        ($Version -eq '' -or $_.metadata.Version -ceq $Version)
    })
    if ($preparedMatches.Count -ne 1) { throw "Materialized input for $Id ($Architecture/$InstallerType/$Scope/$Version) is missing or ambiguous." }
    return $preparedMatches[0].metadata
}

function Test-ProvisioningDependencyReady {
    param([string]$Name, [string]$Version = '')
    if ((Test-ProvisioningPreparation) -and $Name.StartsWith('Package ', [StringComparison]::Ordinal)) {
        $id = $Name.Substring(8)
        if ($Version -eq '') { $Version = [string]$provisioningPackagePlan.Versions[$id] }
        $prepared = @($script:PreparedPackageMetadata.Values | Where-Object {
            $_.metadata.Id -ieq $id -and ($Version -eq '' -or $_.metadata.Version -ceq $Version)
        })
        return $prepared.Count -eq 1
    }
    if (-not (Test-ProvisioningWorkstation)) {
        $state = Get-Variable -Name HerdrSandboxStepState -Scope Global -ErrorAction SilentlyContinue
        return $null -ne $state -and $state.Value.Results.Contains($Name) -and $state.Value.Results[$Name].status -in @('succeeded','retained')
    }
    $ready = Get-Variable -Name HerdrWorkstationReadySteps -Scope Global -ErrorAction SilentlyContinue
    return $null -ne $ready -and $Name -in @($ready.Value)
}

function Assert-ProvisioningCachePath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $cacheRoot = Get-ProvisioningPath 'cache'
    $fullPath = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    if ($fullPath -ine $cacheRoot -and
        -not $fullPath.StartsWith($cacheRoot + '\', [StringComparison]::OrdinalIgnoreCase)) {
        throw "Cache path escapes ${cacheRoot}: $fullPath"
    }
    $current = $fullPath
    while ($current.Length -ge $cacheRoot.Length) {
        if (Test-Path -LiteralPath $current) {
            $item = Get-Item -LiteralPath $current -Force
            if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw [Security.SecurityException]::new("Cache path contains a reparse point: $current")
            }
        }
        if ($current -ieq $cacheRoot) {
            break
        }
        $parent = Split-Path -Parent $current
        if ([string]::IsNullOrWhiteSpace($parent) -or $parent -ieq $current) {
            throw "Cache path parent resolution failed: $fullPath"
        }
        $current = $parent.TrimEnd('\')
    }
}

function Assert-ProvisioningCacheTree {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    Assert-ProvisioningCachePath -Path $Path
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        return
    }
    $pending = New-Object 'System.Collections.Generic.List[string]'
    $pending.Add([IO.Path]::GetFullPath($Path)) | Out-Null
    while ($pending.Count -gt 0) {
        $index = $pending.Count - 1
        $directory = $pending[$index]
        $pending.RemoveAt($index)
        foreach ($item in @(Get-ChildItem -LiteralPath $directory -Force)) {
            Assert-ProvisioningCachePath -Path $item.FullName
            if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw [Security.SecurityException]::new("Cache tree contains a reparse point: $($item.FullName)")
            }
            if ($item.PSIsContainer) {
                $pending.Add($item.FullName) | Out-Null
            }
        }
    }
}

function Remove-ProvisioningGuestPackageStage {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [int]$Attempts = 20,
        [int]$DelayMilliseconds = 500,
        [string]$StageRoot = (Get-ProvisioningPath 'staging\packages'),
        [switch]$BestEffort
    )

    $stageRoot = [IO.Path]::GetFullPath($StageRoot).TrimEnd('\')
    $fullPath = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    if (-not $fullPath.StartsWith($stageRoot + '\', [StringComparison]::OrdinalIgnoreCase)) {
        throw "Guest package stage path escapes $stageRoot`: $fullPath"
    }
    if ($Attempts -lt 1 -or $Attempts -gt 60 -or $DelayMilliseconds -lt 0 -or $DelayMilliseconds -gt 2000) {
        throw 'Guest package stage cleanup retry settings are out of bounds.'
    }
    $lastFailure = $null
    for ($attempt = 1; $attempt -le $Attempts; $attempt++) {
        try {
            if (-not (Test-Path -LiteralPath $fullPath)) {
                return $true
            }
            Remove-Item -LiteralPath $fullPath -Recurse -Force -ErrorAction Stop
            if (Test-Path -LiteralPath $fullPath) {
                throw "Guest package stage still exists after removal: $fullPath"
            }
            return $true
        } catch {
            $lastFailure = $_
            if ($attempt -lt $Attempts) {
                Start-Sleep -Milliseconds $DelayMilliseconds
            }
        }
    }
    $details = Get-ProvisioningBoundedDiagnosticText -Text ([string]$lastFailure.Exception.Message) -MaximumBytes 1200
    $message = "Guest package stage cleanup failed after $Attempts attempts: $fullPath. $details"
    if ($BestEffort) {
        Write-Warning $message
        return $false
    }
    throw $message
}

function Get-ProvisioningMetadataValue {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string[]]$Lines,
        [Parameter(Mandatory = $true)]
        [string]$Pattern,
        [Parameter(Mandatory = $true)]
        [string]$Name
    )

    $values = @()
    foreach ($line in $Lines) {
        if ($line -match $Pattern) {
            $values += [string]$Matches[1]
        }
    }
    if ($values.Count -ne 1 -or [string]::IsNullOrWhiteSpace($values[0])) {
        throw "WinGet metadata field $Name resolved to $($values.Count) values; expected exactly one."
    }
    return $values[0].Trim()
}

function Invoke-ProvisioningWinGet {
    param(
        [Parameter(Mandatory = $true)][string]$Role,
        [string]$FilePath = 'winget.exe',
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][string[]]$ArgumentList,
        [int]$TimeoutSeconds = 1800,
        [switch]$Result,
        [switch]$ForwardOutput,
        [switch]$AsStandardUser
    )

    $command = Get-Command $FilePath -CommandType Application -ErrorAction Stop | Select-Object -First 1
    # One WinGet path for both targets. The generic process owner knows nothing
    # about packaged activation; it contains this PS5 parent and its descendants.
    $invocation = @{ FilePath = [string]$command.Source; Arguments = [string[]]@($ArgumentList) } | ConvertTo-Json -Compress
    $encodedInvocation = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($invocation))
    $launcher = '$ErrorActionPreference = ''Stop''; $ProgressPreference = ''SilentlyContinue''; [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false); $call = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(''' + $encodedInvocation + ''')) | ConvertFrom-Json; $arguments = [string[]]@($call.Arguments); & $call.FilePath @arguments; exit $LASTEXITCODE'
    $native = @{
        Role = $Role
        FilePath = Join-Path $PSHOME 'powershell.exe'
        ArgumentList = [string[]]@('-NoLogo', '-NoProfile', '-NonInteractive', '-WindowStyle', 'Hidden',
            '-EncodedCommand', [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($launcher)))
        TimeoutSeconds = $TimeoutSeconds
    }
    if ($Result) {
        return Invoke-ProvisioningNativeResult @native -ForwardOutput:$ForwardOutput -AsStandardUser:$AsStandardUser
    }
    return Invoke-ProvisioningNative @native
}

function Resolve-ProvisioningWinGetNumericFamilyID {
    param(
        [Parameter(Mandatory = $true)][string]$Role,
        [Parameter(Mandatory = $true)][string]$Prefix,
        [ValidateSet('major', 'series')][string]$SuffixKind = 'major'
    )

    $lines = @(Invoke-ProvisioningWinGet -Role "$Role package-family resolution" `
        -ArgumentList @('search', '--id', $Prefix, '--source', 'winget', '--accept-source-agreements', '--disable-interactivity') |
        ForEach-Object { [string]$_ })
    $suffixPattern = if ($SuffixKind -eq 'series') { '\d+\.\d+' } else { '\d+' }
    $pattern = '(?<![A-Za-z0-9._-])' + [regex]::Escape($Prefix) + '(?<suffix>' + $suffixPattern + ')(?![A-Za-z0-9._-])'
    $candidates = @{}
    foreach ($line in $lines) {
        foreach ($match in [regex]::Matches($line, $pattern, [Text.RegularExpressions.RegexOptions]::IgnoreCase)) {
            $id = $Prefix + $match.Groups['suffix'].Value
            try {
                $sortVersion = if ($SuffixKind -eq 'series') {
                    [Version]$match.Groups['suffix'].Value
                } else {
                    [long]$match.Groups['suffix'].Value
                }
            } catch { continue }
            $candidates[$id] = $sortVersion
        }
    }
    if ($candidates.Count -eq 0) {
        throw "$Role did not resolve a stable numeric WinGet package family for $Prefix."
    }
    return [string](@($candidates.GetEnumerator() | Sort-Object `
        @{ Expression = 'Value'; Descending = $true }, @{ Expression = 'Key'; Descending = $false })[0].Key)
}

function Get-ProvisioningGitHubAssetMetadata {
    param(
        [Parameter(Mandatory = $true)][string]$Role,
        [Parameter(Mandatory = $true)][string]$Repository,
        [Parameter(Mandatory = $true)][string]$AssetName,
        [Parameter(Mandatory = $true)][string]$Id,
        [Parameter(Mandatory = $true)][string]$Architecture,
        [Parameter(Mandatory = $true)][string]$InstallerType,
        [Parameter(Mandatory = $true)][string]$PayloadName,
        [string]$Version = '',
        [int]$MajorVersion = 0
    )

    if ($Repository -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' -or $AssetName -match '[/\\]') {
        throw "$Role GitHub release request is invalid."
    }
    $prepared = Get-ProvisioningPreparedMetadata -Id $Id -Architecture $Architecture -InstallerType $InstallerType -Version $Version
    if ($null -ne $prepared) { return $prepared }
    $headers = @{ Accept = 'application/vnd.github+json'; 'User-Agent' = 'herdr-sandbox' }
    if ($Version) {
        if ($Version -notmatch '^\d+\.\d+\.\d+$' -or ($MajorVersion -gt 0 -and ([Version]$Version).Major -ne $MajorVersion)) {
            throw "$Role requested version is outside its supported stable release series."
        }
        $release = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repository/releases/tags/v$Version" -Headers $headers -TimeoutSec 30
    } elseif ($MajorVersion -gt 0) {
        $release = $null
        for ($page = 1; $page -le 10; $page++) {
            $releases = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repository/releases?per_page=100&page=$page" -Headers $headers -TimeoutSec 30
            $matching = @($releases | Where-Object {
                -not $_.draft -and -not $_.prerelease -and [string]$_.tag_name -match ('^v?' + $MajorVersion + '\.\d+\.\d+$')
            } | Sort-Object { [Version](([string]$_.tag_name).TrimStart('v')) } -Descending)
            if ($matching.Count -gt 0) { $release = $matching[0]; break }
            if ($releases.Count -lt 100) { break }
        }
        if ($null -eq $release) { throw "$Role has no published stable $MajorVersion.x release in the bounded official release listing." }
    } else {
        $release = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repository/releases/latest" -Headers $headers -TimeoutSec 30
    }
    $tag = [string]$release.tag_name
    if ([bool]$release.draft -or [bool]$release.prerelease -or
        $tag -notmatch '^v?(?<version>(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*))$') {
        throw "$Role latest GitHub release is not a stable semantic version: $tag"
    }
    $version = [string]$Matches['version']
    $assets = @($release.assets | Where-Object { [string]$_.name -ceq $AssetName })
    if ($assets.Count -ne 1) {
        throw "$Role latest GitHub release resolved $($assets.Count) matching assets; expected one."
    }
    $asset = $assets[0]
    $digest = [string]$asset.digest
    if ($digest -notmatch '^sha256:(?<sha>[0-9a-f]{64})$') {
        throw "$Role latest GitHub asset does not publish a SHA-256 digest."
    }
    $sha256 = [string]$Matches['sha']
    $url = [string]$asset.browser_download_url
    $expectedPrefix = "https://github.com/$Repository/releases/download/$tag/"
    if (-not $url.StartsWith($expectedPrefix, [StringComparison]::Ordinal) -or
        [IO.Path]::GetFileName(([Uri]$url).AbsolutePath) -cne $AssetName) {
        throw "$Role latest GitHub asset URL is unexpected: $url"
    }
    return [pscustomobject]@{
        Id = $Id
        Version = $version
        Architecture = $Architecture
        InstallerType = $InstallerType
        Scope = ''
        Url = $url
        Sha256 = $sha256.ToUpperInvariant()
        PayloadName = $PayloadName
    }
}

function Get-ProvisioningWinGetMetadata {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Role,
        [Parameter(Mandatory = $true)]
        [string]$Id,
        [string]$Version = '',
        [string]$VersionTool = '',
        [ValidateSet('x64', 'x86')]
        [string]$Architecture = 'x64',
        [Parameter(Mandatory = $true)]
        [string]$InstallerType,
        [string]$Scope = '',
        [ValidateSet('', '.exe', '.msi', '.zip', '.msix', '.msixbundle', '.appx', '.appxbundle')]
        [string]$PayloadExtension = ''
    )

    $prepared = Get-ProvisioningPreparedMetadata -Id $Id -Architecture $Architecture -InstallerType $InstallerType -Scope $Scope -Version $Version
    if ($null -ne $prepared) { return $prepared }
    if (Test-ProvisioningWorkstation) {
        $metadata = Get-ProvisioningDownloadedMetadata -Role $Role -Id $Id -Version $Version -Architecture $Architecture `
            -InstallerType $InstallerType -Scope $Scope -PayloadExtension $PayloadExtension
        $tool = if ([string]::IsNullOrWhiteSpace($VersionTool)) { $Id } else { $VersionTool }
        $null = Get-ProvisioningToolVersion -Tool $tool -Requested ([string]$metadata.Version)
        return $metadata
    }

    $arguments = @(
        'show', '--id', $Id, '--exact', '--source', 'winget',
        '--architecture', $Architecture, '--installer-type', $InstallerType,
        '--accept-source-agreements', '--disable-interactivity'
    )
    if (-not [string]::IsNullOrWhiteSpace($Version)) {
        $arguments += @('--version', $Version)
    }
    if (-not [string]::IsNullOrWhiteSpace($Scope)) {
        $arguments += @('--scope', $Scope)
    }
    $lines = @(Invoke-ProvisioningWinGet -Role "$Role metadata resolution" -ArgumentList $arguments |
        ForEach-Object { [string]$_ })
    $resolvedID = Get-ProvisioningMetadataValue -Lines $lines -Name 'PackageIdentifier' `
        -Pattern '^Found .+ \[([A-Za-z0-9._+-]+)\](?: Version .+)?$'
    $resolvedVersion = Get-ProvisioningMetadataValue -Lines $lines -Name 'PackageVersion' `
        -Pattern '^Version:\s*(\S(?:.*\S)?)\s*$'
    $installerURL = Get-ProvisioningMetadataValue -Lines $lines -Name 'InstallerUrl' `
        -Pattern '^\s*Installer Url:\s*(https://\S+)\s*$'
    $installerSHA256 = (Get-ProvisioningMetadataValue -Lines $lines -Name 'InstallerSha256' `
        -Pattern '^\s*Installer SHA256:\s*([A-Fa-f0-9]{64})\s*$').ToUpperInvariant()
    if ($resolvedID -cne $Id) {
        throw "$Role metadata resolved package $resolvedID instead of $Id."
    }
    if (-not [string]::IsNullOrWhiteSpace($Version) -and $resolvedVersion -cne $Version) {
        throw "$Role metadata resolved version $resolvedVersion instead of $Version."
    }
    $uri = [Uri]$installerURL
    if ($uri.Scheme -cne 'https' -or [string]::IsNullOrWhiteSpace($uri.Host)) {
        throw "$Role installer URL is not a valid HTTPS URL: $installerURL"
    }
    $extension = [IO.Path]::GetExtension($uri.AbsolutePath).ToLowerInvariant()
    $supportedExtensions = @('.exe', '.msi', '.zip', '.msix', '.msixbundle', '.appx', '.appxbundle')
    # A selected installer contract may use an HTTPS download endpoint rather
    # than a filename. The adapter's explicit payload type owns its local name;
    # the selected manifest and SHA-256 own the downloaded content identity.
    if (-not [string]::IsNullOrWhiteSpace($PayloadExtension)) {
        $extension = $PayloadExtension
    }
    if ($extension -notin $supportedExtensions) {
        throw "$Role installer URL has an unsupported extension: $extension"
    }
    $tool = if ([string]::IsNullOrWhiteSpace($VersionTool)) { $Id } else { $VersionTool }
    $null = Get-ProvisioningToolVersion -Tool $tool -Requested $resolvedVersion
    return [pscustomobject]@{
        Id = $resolvedID
        Version = $resolvedVersion
        Architecture = $Architecture
        InstallerType = $InstallerType
        Scope = $Scope
        Url = $installerURL
        Sha256 = $installerSHA256
        PayloadName = 'payload' + $extension
    }
}

function Get-ProvisioningSafeCacheName {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Value
    )

    $safe = $Value -replace '[^A-Za-z0-9._+-]', '_'
    if ([string]::IsNullOrWhiteSpace($safe)) {
        throw "Cache identity is empty after normalization: $Value"
    }
    return $safe
}

function Get-ProvisioningDownloadedMetadata {
    param([string]$Role, [string]$Id, [string]$Version, [string]$Architecture, [string]$InstallerType, [string]$Scope, [string]$PayloadExtension)
    $runner = [string]$env:HERDR_PROVISIONING_RUNNER
    if ([string]::IsNullOrEmpty($runner) -or -not (Test-Path -LiteralPath $runner -PathType Leaf)) { throw 'Native metadata inspector is unavailable.' }
    $stage = Join-Path (Get-ProvisioningPath 'staging\packages') ([Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $stage -Force | Out-Null
    $lock = $null
    try {
        # WinGet publishes invariant selected-installer YAML after its verified
        # download. Do not parse localized console labels or download twice.
        $arguments = @('download','--id',$Id,'--exact','--source','winget','--architecture',$Architecture,
            '--installer-type',$InstallerType,'--skip-dependencies','--download-directory',$stage,
            '--accept-package-agreements','--accept-source-agreements','--disable-interactivity')
        if ($Version) { $arguments += @('--version',$Version) }
        if ($Scope) { $arguments += @('--scope',$Scope) }
        Invoke-ProvisioningWinGet -Role "$Role selected installer download" -ArgumentList $arguments -TimeoutSeconds 600 | Out-Null
        $arguments = @('workstation','inspect-download','--directory',$stage,'--id',$Id,'--architecture',$Architecture,'--type',$InstallerType)
        if ($Version) { $arguments += @('--version',$Version) }
        if ($Scope) { $arguments += @('--scope',$Scope) }
        if ($PayloadExtension) { $arguments += @('--extension',$PayloadExtension) }
        $json = (Invoke-ProvisioningNative -Role "$Role selected manifest inspection" -FilePath $runner -ArgumentList $arguments -TimeoutSeconds 120) -join "`n"
        $metadata = $json | ConvertFrom-Json
        $packageRoot = Join-Path (Get-ProvisioningPath 'cache\packages') (Get-ProvisioningSafeCacheName -Value $metadata.Id)
        Assert-ProvisioningCachePath -Path $packageRoot
        New-Item -ItemType Directory -Path $packageRoot -Force | Out-Null
        $lock = [IO.File]::Open((Join-Path $packageRoot '.lock'), [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        $entry = (Get-ProvisioningSafeCacheName -Value $metadata.Version) + '-' + $metadata.Sha256.Substring(0,16).ToLowerInvariant()
        Publish-ProvisioningPackageCacheEntry -PackageRoot $packageRoot -EntryDirectory (Join-Path $packageRoot $entry) -GuestPayloadPath $metadata.PayloadPath -Metadata $metadata
        $metadata.PSObject.Properties.Remove('PayloadPath')
        return $metadata
    } finally {
        if ($null -ne $lock) { $lock.Dispose() }
        if (Test-Path -LiteralPath $stage) { Remove-ProvisioningGuestPackageStage -Path $stage -Attempts 1 -DelayMilliseconds 0 | Out-Null }
    }
}

function Install-ProvisioningOpenCode {
    param([string]$Version = '')
    $metadata = Get-ProvisioningGitHubAssetMetadata -Role 'OpenCode stable 1.x' -Repository 'anomalyco/opencode' `
        -AssetName 'opencode-windows-x64-baseline.zip' -Id 'Anomaly.OpenCode' -Architecture 'x64' `
        -InstallerType 'zip' -PayloadName 'opencode.zip' -MajorVersion 1 -Version $Version
    Install-ProvisioningCachedPackage -Role 'OpenCode stable 1.x' -Metadata $metadata -DownloadSource 'Direct' `
        -Adapter 'Portable' -ExecutableName 'opencode.exe'
    if (Test-ProvisioningPreparation) { return }
    $actual = Assert-ProvisioningCommand -Role 'OpenCode stable 1.x' -Name 'opencode.exe' `
        -VersionArguments @('--version') -ExpectedPattern '^1\.\d+\.\d+'
    Write-Output "OpenCode ready: $actual"
}

function Copy-ProvisioningCachedPackage {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Directory,
        [Parameter(Mandatory = $true)]
        [object]$Metadata,
        [Parameter(Mandatory = $true)]
        [string]$Destination
    )

    try {
        if (-not (Test-Path -LiteralPath $Directory -PathType Container)) {
            return $false
        }
        $directoryInfo = Get-Item -LiteralPath $Directory -Force
        if (($directoryInfo.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            return $false
        }
        $items = @(Get-ChildItem -LiteralPath $Directory -Force)
        if ($items.Count -ne 2 -or @($items | Where-Object { $_.PSIsContainer }).Count -ne 0) {
            return $false
        }
        $descriptorPath = Join-Path $Directory 'complete.json'
        $payloadPath = Join-Path $Directory $Metadata.PayloadName
        if (-not (Test-Path -LiteralPath $descriptorPath -PathType Leaf) -or
            -not (Test-Path -LiteralPath $payloadPath -PathType Leaf)) {
            return $false
        }
        $payloadInfo = Get-Item -LiteralPath $payloadPath -Force
        $descriptorInfo = Get-Item -LiteralPath $descriptorPath -Force
        if (($payloadInfo.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or
            ($descriptorInfo.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            return $false
        }
        $descriptor = [IO.File]::ReadAllText($descriptorPath) | ConvertFrom-Json
        $expectedProperties = @('architecture', 'id', 'installerType', 'payloadName', 'schemaVersion', 'scope', 'sha256', 'url', 'version')
        $actualProperties = @($descriptor.PSObject.Properties.Name | Sort-Object)
        if (($actualProperties -join '|') -cne ($expectedProperties -join '|')) {
            return $false
        }
        if ([int]$descriptor.schemaVersion -ne 1 -or
            [string]$descriptor.id -cne $Metadata.Id -or
            [string]$descriptor.version -cne $Metadata.Version -or
            [string]$descriptor.architecture -cne $Metadata.Architecture -or
            [string]$descriptor.installerType -cne $Metadata.InstallerType -or
            [string]$descriptor.scope -cne $Metadata.Scope -or
            [string]$descriptor.url -cne $Metadata.Url -or
            [string]$descriptor.sha256 -cne $Metadata.Sha256 -or
            [string]$descriptor.payloadName -cne $Metadata.PayloadName) {
            return $false
        }
    } catch {
        return $false
    }
    # Verify only the copy we will execute. A corrupt cache entry remains a miss;
    # copy/read failures stay terminal rather than being hidden by a new download.
    Copy-Item -LiteralPath $payloadPath -Destination $Destination -Force
    $actualHash = (Get-FileHash -LiteralPath $Destination -Algorithm SHA256).Hash.ToUpperInvariant()
    return $actualHash -ceq $Metadata.Sha256
}

function Copy-ProvisioningPackageToGuest {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Source,
        [Parameter(Mandatory = $true)]
        [string]$Destination,
        [Parameter(Mandatory = $true)]
        [string]$ExpectedSHA256
    )

    Copy-Item -LiteralPath $Source -Destination $Destination -Force
    $actualHash = (Get-FileHash -LiteralPath $Destination -Algorithm SHA256).Hash.ToUpperInvariant()
    if ($actualHash -cne $ExpectedSHA256) {
        throw [Security.SecurityException]::new("Guest-local package copy hash mismatch: $Destination")
    }
}

function Get-ProvisioningDownloadedPackage {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Role,
        [Parameter(Mandatory = $true)]
        [object]$Metadata,
        [Parameter(Mandatory = $true)]
        [string]$DownloadDirectory,
        [Parameter(Mandatory = $true)]
        [string]$GuestPayloadPath
    )

    $arguments = @(
        'download', '--id', $Metadata.Id, '--exact', '--source', 'winget',
        '--version', $Metadata.Version, '--architecture', $Metadata.Architecture,
        '--installer-type', $Metadata.InstallerType, '--skip-dependencies',
        '--download-directory', $DownloadDirectory, '--accept-package-agreements',
        '--accept-source-agreements', '--disable-interactivity'
    )
    if (-not [string]::IsNullOrWhiteSpace($Metadata.Scope)) {
        $arguments += @('--scope', $Metadata.Scope)
    }
    Invoke-ProvisioningWinGet -Role "$Role package download" -ArgumentList $arguments | Out-Null
    $directories = @(Get-ChildItem -LiteralPath $DownloadDirectory -Directory -Force)
    if ($directories.Count -ne 0) {
        throw "$Role package download produced unexpected dependency directories."
    }
    $files = @(Get-ChildItem -LiteralPath $DownloadDirectory -File -Force)
    $payloads = @($files | Where-Object { $_.Extension -ine '.yaml' })
    if ($payloads.Count -ne 1) {
        throw "$Role package download produced $($payloads.Count) payloads; expected one."
    }
    # WinGet owns its manifest and download verification. Bind the copy we execute
    # to the resolved package hash, including when the download changes afterward.
    Copy-ProvisioningPackageToGuest -Source $payloads[0].FullName -Destination $GuestPayloadPath `
        -ExpectedSHA256 $Metadata.Sha256
}

function Publish-ProvisioningPackageCacheEntry {
    param(
        [Parameter(Mandatory = $true)]
        [string]$PackageRoot,
        [Parameter(Mandatory = $true)]
        [string]$EntryDirectory,
        [Parameter(Mandatory = $true)]
        [string]$GuestPayloadPath,
        [Parameter(Mandatory = $true)]
        [object]$Metadata
    )

    Assert-ProvisioningCachePath -Path $PackageRoot
    $staging = Join-Path $PackageRoot ('.stage-' + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $staging | Out-Null
    Assert-ProvisioningCachePath -Path $staging
    $displaced = ''
    $promotionSucceeded = $false
    $primaryFailure = $null
    $cleanupFailure = $null
    try {
        $stagedPayload = Join-Path $staging $Metadata.PayloadName
        Copy-ProvisioningPackageToGuest -Source $GuestPayloadPath -Destination $stagedPayload `
            -ExpectedSHA256 $Metadata.Sha256
        $descriptor = [ordered]@{
            schemaVersion = 1
            id = $Metadata.Id
            version = $Metadata.Version
            architecture = $Metadata.Architecture
            installerType = $Metadata.InstallerType
            scope = $Metadata.Scope
            url = $Metadata.Url
            sha256 = $Metadata.Sha256
            payloadName = $Metadata.PayloadName
        } | ConvertTo-Json -Compress
        [IO.File]::WriteAllText((Join-Path $staging 'complete.json'), $descriptor, (New-Object Text.UTF8Encoding($false)))
        if (Test-Path -LiteralPath $EntryDirectory) {
            Assert-ProvisioningCachePath -Path $EntryDirectory
            $displaced = Join-Path $PackageRoot ('.invalid-' + [Guid]::NewGuid().ToString('N'))
            Move-Item -LiteralPath $EntryDirectory -Destination $displaced
        }
        try {
            Move-Item -LiteralPath $staging -Destination $EntryDirectory
        } catch {
            $promotionFailure = $_
            $rollbackFailure = $null
            try {
                if (-not [string]::IsNullOrWhiteSpace($displaced) -and
                    (Test-Path -LiteralPath $displaced) -and
                    -not (Test-Path -LiteralPath $EntryDirectory)) {
                    Move-Item -LiteralPath $displaced -Destination $EntryDirectory
                    $displaced = ''
                }
            } catch {
                $rollbackFailure = $_
            }
            if ($null -ne $rollbackFailure) {
                Write-Warning "Package cache rollback also failed: $($rollbackFailure.Exception.Message)"
            }
            throw $promotionFailure
        }
        $promotionSucceeded = $true
    } catch {
        $primaryFailure = $_
    } finally {
        try {
            if (Test-Path -LiteralPath $staging) {
                Assert-ProvisioningCacheTree -Path $staging
                Remove-Item -LiteralPath $staging -Recurse -Force
            }
        } catch {
            $cleanupFailure = $_
        }
        try {
            if ($promotionSucceeded -and -not [string]::IsNullOrWhiteSpace($displaced) -and
                (Test-Path -LiteralPath $displaced)) {
                Assert-ProvisioningCacheTree -Path $displaced
                Remove-Item -LiteralPath $displaced -Recurse -Force
            }
        } catch {
            if ($null -eq $cleanupFailure) {
                $cleanupFailure = $_
            }
        }
    }
    if ($null -ne $primaryFailure) {
        if ($null -ne $cleanupFailure) {
            Write-Warning "Package cache cleanup also failed: $($cleanupFailure.Exception.Message)"
        }
        throw $primaryFailure
    }
    if ($null -ne $cleanupFailure) {
        throw $cleanupFailure
    }
}

function Assert-ProvisioningAuthenticodeSignature {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Role,
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $signature = Get-AuthenticodeSignature -LiteralPath $Path
    if ($signature.Status -ne [System.Management.Automation.SignatureStatus]::Valid) {
        throw [Security.SecurityException]::new("$Role Authenticode signature is not valid: $($signature.Status)")
    }
}

function Test-ProvisioningWinGetVersionEquivalent {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Actual,
        [Parameter(Mandatory = $true)]
        [string]$Expected
    )

    if ($Actual -ceq $Expected) {
        return $true
    }
    $actualVersion = $null
    $expectedVersion = $null
    if (-not [Version]::TryParse($Actual, [ref]$actualVersion) -or
        -not [Version]::TryParse($Expected, [ref]$expectedVersion)) {
        return $false
    }
    return $actualVersion.Major -eq $expectedVersion.Major -and
        $actualVersion.Minor -eq $expectedVersion.Minor -and
        [Math]::Max(0, $actualVersion.Build) -eq [Math]::Max(0, $expectedVersion.Build) -and
        [Math]::Max(0, $actualVersion.Revision) -eq [Math]::Max(0, $expectedVersion.Revision)
}

function Test-ProvisioningWinGetListOutput {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string[]]$Lines,
        [Parameter(Mandatory = $true)]
        [object]$Metadata
    )

    $installedVersions = @($Lines | ForEach-Object {
            $fields = @(([string]$_ -split '\s+') | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            $lineVersion = ''
            for ($index = 0; $index -lt ($fields.Count - 1); $index++) {
                if ($fields[$index] -ieq [string]$Metadata.Id) {
                    $lineVersion = [string]$fields[$index + 1]
                }
            }
            if (-not [string]::IsNullOrWhiteSpace($lineVersion)) { $lineVersion }
        } | Sort-Object -Unique)
    if ($installedVersions.Count -eq 0) {
        return $false
    }
    $expectedVersion = [string]$Metadata.Version
    if (-not [string]::IsNullOrWhiteSpace($expectedVersion) -and
        @($installedVersions | Where-Object {
                Test-ProvisioningWinGetVersionEquivalent -Actual $_ -Expected $expectedVersion
            }).Count -eq 0) {
        return $false
    }
    return $true
}

function Test-ProvisioningWinGetPackageInstalled {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Metadata
    )

    $result = Invoke-ProvisioningWinGet -Result -Role "$($Metadata.Id) installed-package inspection" `
        -ArgumentList @(
            'list', '--id', [string]$Metadata.Id, '--exact', '--source', 'winget',
            '--accept-source-agreements', '--disable-interactivity'
        )
    if ($result.ExitCode -ne 0) {
        return $false
    }
    $lines = @(ConvertFrom-ProvisioningNativeOutput -Text ([string]$result.Output))
    return Test-ProvisioningWinGetListOutput -Lines $lines -Metadata $Metadata
}

function Confirm-ProvisioningWinGetReadback {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Role,
        [Parameter(Mandatory = $true)]
        [object]$Metadata,
        [Parameter(Mandatory = $true)]
        [bool]$Verified
    )

    if ($Verified) {
        return
    }
    Write-Warning "$Role installation command succeeded, but WinGet could not confirm package $($Metadata.Id) at resolved version $($Metadata.Version). Provisioning will continue; verify the package if its tooling is required."
}

function Test-ProvisioningPortablePackageInstalled {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Metadata,
        [Parameter(Mandatory = $true)]
        [string]$ExecutableName,
        [string[]]$VersionArguments = @('--version'),
        [ValidateSet('Command', 'File')]
        [string]$VersionSource = 'Command'
    )

    if ([string]::IsNullOrWhiteSpace($ExecutableName)) {
        return $false
    }
    $toolRoot = Join-Path (Get-ProvisioningPath 'tools') (Get-ProvisioningSafeCacheName -Value $Metadata.Id)
    try {
        if (-not (Test-Path -LiteralPath $toolRoot -PathType Container)) {
            return $false
        }
        $root = Get-Item -LiteralPath $toolRoot -Force
        if (($root.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            return $false
        }
        $items = @(Get-ChildItem -LiteralPath $toolRoot -Recurse -Force)
        if (@($items | Where-Object {
                    ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0
                }).Count -ne 0) {
            return $false
        }
        $commands = @($items | Where-Object { -not $_.PSIsContainer -and $_.Name -ieq $ExecutableName })
        if ($commands.Count -ne 1) {
            return $false
        }
        if ($VersionSource -eq 'File') {
            if ([string]$commands[0].VersionInfo.FileVersion -cne [string]$Metadata.Version) {
                return $false
            }
        } else {
            $result = Invoke-ProvisioningNativeResult -Role "$($Metadata.Id) portable version inspection" `
                -FilePath $commands[0].FullName -ArgumentList $VersionArguments
            $versionOutput = @(ConvertFrom-ProvisioningNativeOutput -Text ([string]$result.Output))
            $exitCode = $result.ExitCode
            $versionPattern = '(?<![0-9A-Za-z])' + [Regex]::Escape([string]$Metadata.Version) + '(?![0-9A-Za-z])'
            if ($exitCode -ne 0) {
                return $false
            }
            if (($versionOutput -join [Environment]::NewLine) -notmatch $versionPattern) {
                return $false
            }
        }
        Add-ProvisioningMachinePath -Directory $commands[0].Directory.FullName
        $resolvedCommands = @(Get-Command $ExecutableName -CommandType Application -ErrorAction SilentlyContinue)
        return @($resolvedCommands | Where-Object { $_.Source -ieq $commands[0].FullName }).Count -eq 1
    } catch {
        return $false
    }
}

function Test-ProvisioningRustupInstalled {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Metadata
    )

    if ([string]::IsNullOrWhiteSpace($env:CARGO_HOME)) {
        return $false
    }
    $executable = Join-Path $env:CARGO_HOME 'bin\rustup.exe'
    try {
        if (-not (Test-Path -LiteralPath $executable -PathType Leaf)) {
            return $false
        }
        $file = Get-Item -LiteralPath $executable -Force
        if (($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            return $false
        }
        $result = Invoke-ProvisioningNativeResult -Role 'Rustup installed-version inspection' `
            -FilePath $executable -ArgumentList @('--version')
        $versionOutput = @(ConvertFrom-ProvisioningNativeOutput -Text ([string]$result.Output))
        $exitCode = $result.ExitCode
        $versionPattern = '^rustup ' + [Regex]::Escape([string]$Metadata.Version) +
            ' \([0-9a-f]{7,40} [0-9]{4}-[0-9]{2}-[0-9]{2}\)$'
        if ($exitCode -ne 0) {
            return $false
        }
        if (@($versionOutput | Where-Object { $_ -match $versionPattern }).Count -ne 1) {
            return $false
        }
        return $true
    } catch {
        return $false
    }
}

function Get-ProvisioningGeistMonoExpectedFontNames {
    return @(
        'GeistMonoNerdFont-Bold.otf',
        'GeistMonoNerdFont-Regular.otf'
    )
}

function Initialize-ProvisioningFontNativeMethods {
    if ($null -ne ('HerdrSandboxFontNativeMethods' -as [type])) { return }
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class HerdrSandboxFontNativeMethods
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct LOGFONT
    {
        public int lfHeight;
        public int lfWidth;
        public int lfEscapement;
        public int lfOrientation;
        public int lfWeight;
        public byte lfItalic;
        public byte lfUnderline;
        public byte lfStrikeOut;
        public byte lfCharSet;
        public byte lfOutPrecision;
        public byte lfClipPrecision;
        public byte lfQuality;
        public byte lfPitchAndFamily;

        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
        public string lfFaceName;
    }

    [UnmanagedFunctionPointer(CallingConvention.Winapi)]
    private delegate int FontEnumerationCallback(
        IntPtr logFont, IntPtr textMetric, uint fontType, IntPtr parameter);

    [DllImport("gdi32.dll", CharSet = CharSet.Unicode)]
    public static extern int AddFontResourceExW(string name, uint flags, IntPtr reserved);

    [DllImport("gdi32.dll")]
    private static extern IntPtr CreateCompatibleDC(IntPtr deviceContext);

    [DllImport("gdi32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool DeleteDC(IntPtr deviceContext);

    [DllImport("gdi32.dll", EntryPoint = "EnumFontFamiliesExW", CharSet = CharSet.Unicode)]
    private static extern int EnumFontFamiliesExW(
        IntPtr deviceContext, ref LOGFONT filter, FontEnumerationCallback callback,
        IntPtr parameter, uint flags);

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern IntPtr SendMessageTimeoutW(
        IntPtr window, uint message, UIntPtr wParam, IntPtr lParam,
        uint flags, uint timeoutMilliseconds, out UIntPtr result);

    public static bool HasFamily(string family)
    {
        LOGFONT filter = new LOGFONT();
        filter.lfCharSet = 1;
        filter.lfFaceName = family;
        IntPtr deviceContext = CreateCompatibleDC(IntPtr.Zero);
        if (deviceContext == IntPtr.Zero)
        {
            throw new InvalidOperationException("CreateCompatibleDC failed.");
        }
        bool found = false;
        FontEnumerationCallback callback = delegate(
            IntPtr logFont, IntPtr textMetric, uint fontType, IntPtr parameter)
        {
            found = true;
            return 0;
        };
        try
        {
            EnumFontFamiliesExW(deviceContext, ref filter, callback, IntPtr.Zero, 0);
            GC.KeepAlive(callback);
            return found;
        }
        finally
        {
            if (!DeleteDC(deviceContext))
            {
                throw new InvalidOperationException("DeleteDC failed.");
            }
        }
    }
}
'@
}

function Test-ProvisioningFontReadAccess {
    param([Parameter(Mandatory = $true)][string]$Path)

    $acl = Get-Acl -LiteralPath $Path -ErrorAction Stop
    $rules = @($acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]))
    $read = [Security.AccessControl.FileSystemRights]::ReadAndExecute
    foreach ($sid in @('S-1-5-32-545', 'S-1-15-2-1', 'S-1-15-2-2')) {
        $allowed = 0
        foreach ($rule in $rules) {
            if ($rule.AccessControlType -eq 'Deny') { return $false }
            if ($rule.IdentityReference.Value -eq $sid) { $allowed = $allowed -bor $rule.FileSystemRights }
        }
        if (($allowed -band $read) -ne $read) { return $false }
    }
    return $true
}

function Test-ProvisioningGeistMonoFontInstalled {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Metadata
    )

    try {
        $fontRoot = Join-Path $env:WINDIR 'Fonts'
        $fontRegistry = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts'
        foreach ($name in @(Get-ProvisioningGeistMonoExpectedFontNames)) {
            $fontPath = Join-Path $fontRoot $name
            Assert-ProvisioningPathAncestors -Path $fontPath
            if (-not (Test-Path -LiteralPath $fontPath -PathType Leaf)) { return $false }
            $registeredPath = Get-ItemPropertyValue -LiteralPath $fontRegistry -Name $name -ErrorAction Stop
            if ($registeredPath -ine $fontPath) { return $false }
            if (-not (Test-ProvisioningFontReadAccess -Path $fontPath)) { return $false }
        }
        Initialize-ProvisioningFontNativeMethods
        return [HerdrSandboxFontNativeMethods]::HasFamily('GeistMono NF')
    } catch {
        return $false
    }
}

function Test-ProvisioningXamlFrameworkInstalled {
    param([Parameter(Mandatory = $true)][Version]$MinimumVersion)

    $frameworks = @(Get-AppxPackage -Name 'Microsoft.UI.Xaml.2.8' -ErrorAction Stop | Where-Object {
        $_.PackageFamilyName -ceq 'Microsoft.UI.Xaml.2.8_8wekyb3d8bbwe' -and
        $_.IsFramework -and [string]$_.Status -eq 'Ok' -and
        [string]$_.Architecture -in @('X64', 'Neutral') -and [Version]$_.Version -ge $MinimumVersion
    })
    return $frameworks.Count -gt 0
}

function Test-ProvisioningPackageInstalled {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Metadata,
        [Parameter(Mandatory = $true)]
        [string]$Adapter,
        [string]$ExecutableName = '',
        [string[]]$PortableVersionArguments = @('--version'),
        [ValidateSet('Command', 'File')]
        [string]$PortableVersionSource = 'Command'
    )

    switch ($Adapter) {
        { $_ -in @('Portable', 'PortableExecutable') } {
            return Test-ProvisioningPortablePackageInstalled -Metadata $Metadata -ExecutableName $ExecutableName `
                -VersionArguments $PortableVersionArguments -VersionSource $PortableVersionSource
        }
        'GeistMonoFont' {
            return Test-ProvisioningGeistMonoFontInstalled -Metadata $Metadata
        }
        'Rustup' {
            return Test-ProvisioningRustupInstalled -Metadata $Metadata
        }
        'MSIX' {
            if ([string]$Metadata.Id -ceq 'Microsoft.UI.Xaml.2.8') {
                return Test-ProvisioningXamlFrameworkInstalled -MinimumVersion ([Version]$Metadata.Version)
            }
            return Test-ProvisioningWinGetPackageInstalled -Metadata $Metadata
        }
        { $_ -in @('Exe', 'Inno', 'NSIS', 'MSI', 'Burn') } {
            return Test-ProvisioningWinGetPackageInstalled -Metadata $Metadata
        }
        default {
            return $false
        }
    }
}

function Install-ProvisioningGeistMonoFontPayload {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Role,
        [Parameter(Mandatory = $true)]
        [object]$Metadata,
        [Parameter(Mandatory = $true)]
        [string]$PayloadPath
    )

    if ([string]$Metadata.Id -cne 'NerdFonts.GeistMono' -or [string]$Metadata.Version -notmatch '^\d+\.\d+\.\d+$' -or
        [string]$Metadata.Architecture -cne 'neutral' -or [string]$Metadata.InstallerType -cne 'zip') {
        throw "$Role metadata does not match the resolved GeistMono Nerd Font contract."
    }
    $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw "$Role system-wide installation requires an elevated administrator account. No private font installation was attempted."
    }
    $fontRoot = Join-Path $env:WINDIR 'Fonts'
    Assert-ProvisioningPathAncestors -Path $fontRoot
    $oldRoot = Join-Path (Get-ProvisioningPath 'tools') (Get-ProvisioningSafeCacheName -Value $Metadata.Id)
    $fontRegistry = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts'
    $expectedFontNames = @(Get-ProvisioningGeistMonoExpectedFontNames)
    # The package owner removes this attempt-local extraction with its verified ZIP.
    $extractRoot = Join-Path (Split-Path -Parent $PayloadPath) 'fonts'
    New-Item -ItemType Directory -Path $extractRoot -ErrorAction Stop | Out-Null
    $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
    Invoke-ProvisioningNative -Role "$Role cached extraction" -FilePath $tar `
        -ArgumentList ([string[]](@('-xf', $PayloadPath, '-C', $extractRoot) + $expectedFontNames)) | Out-Null
    $extractedItems = @(Get-ChildItem -LiteralPath $extractRoot -Recurse -Force)
    foreach ($item in $extractedItems) {
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw [Security.SecurityException]::new("$Role archive produced a reparse point: $($item.FullName)")
        }
        if ($item.PSIsContainer -or $item.DirectoryName -cne $extractRoot) {
            throw "$Role archive produced a non-flat entry: $($item.FullName)"
        }
    }
    if ($extractedItems.Count -ne $expectedFontNames.Count) {
        throw "$Role extracted $($extractedItems.Count) font files; expected $($expectedFontNames.Count)."
    }
    $familyFonts = @(Get-ChildItem -LiteralPath $extractRoot -File -Filter 'GeistMonoNerdFont-*.otf' |
        Sort-Object Name)
    if (($familyFonts.Name -join '|') -cne ($expectedFontNames -join '|')) {
        throw "$Role selected font files do not match the GeistMono Nerd Font family contract."
    }
    # Validate both destinations before changing either registration. Only the exact
    # former path for this target is eligible for repair; never adopt other installs.
    $registrations = Get-ItemProperty -LiteralPath $fontRegistry
    foreach ($font in $familyFonts) {
        $destination = Join-Path $fontRoot $font.Name
        Assert-ProvisioningPathAncestors -Path $destination
        $property = $registrations.PSObject.Properties[$font.Name]
        if ($null -ne $property -and [string]$property.Value -ine $destination -and
            [string]$property.Value -ine (Join-Path $oldRoot $font.Name)) {
            throw "$Role preserves an unrecognized font registration: $($font.Name)"
        }
        if (Test-Path -LiteralPath $destination) {
            if ((Get-FileHash -LiteralPath $destination -Algorithm SHA256).Hash -cne
                (Get-FileHash -LiteralPath $font.FullName -Algorithm SHA256).Hash) {
                throw "$Role preserves a different existing font file: $destination. Remove or update it through its owning installer first."
            }
        }
    }
    Initialize-ProvisioningFontNativeMethods
    # SSH provisioning and the desktop need the same installed font collection.
    # AddFontResourceEx alone loads only the calling Windows session.
    foreach ($font in $familyFonts) {
        $destination = Join-Path $fontRoot $font.Name
        if (-not (Test-Path -LiteralPath $destination)) {
            # Create in Fonts rather than copying the private source's security descriptor.
            $inputFont = [IO.File]::OpenRead($font.FullName)
            try {
                $output = [IO.File]::Open($destination, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
                try { $inputFont.CopyTo($output) }
                catch {
                    # CreateNew proves this invocation owns the incomplete file.
                    $output.Dispose()
                    [IO.File]::Delete($destination)
                    throw
                } finally { $output.Dispose() }
            } finally { $inputFont.Dispose() }
        }
        if (-not (Test-ProvisioningFontReadAccess -Path $destination)) {
            throw "$Role requires normal Windows Fonts read permissions: $destination"
        }
        if ((Get-FileHash -LiteralPath $destination -Algorithm SHA256).Hash -cne
            (Get-FileHash -LiteralPath $font.FullName -Algorithm SHA256).Hash) {
            throw "$Role installed font hash mismatch: $destination"
        }
        New-ItemProperty -LiteralPath $fontRegistry -Name $font.Name -Value $destination `
            -PropertyType String -Force | Out-Null
        $added = [HerdrSandboxFontNativeMethods]::AddFontResourceExW($destination, 0, [IntPtr]::Zero)
        if ($added -le 0) {
            throw "$Role failed to add font resource: $($font.Name)"
        }
    }
    $messageResult = [UIntPtr]::Zero
    $messageSent = [HerdrSandboxFontNativeMethods]::SendMessageTimeoutW(
        [IntPtr]0xffff, 0x001d, [UIntPtr]::Zero, [IntPtr]::Zero, 0x0002, 5000, [ref]$messageResult)
    if ($messageSent -eq [IntPtr]::Zero) {
        throw "$Role failed to broadcast WM_FONTCHANGE."
    }
    if (-not (Test-ProvisioningGeistMonoFontInstalled -Metadata $Metadata)) {
        throw "$Role installed font registration or GDI family read-back failed."
    }
}

function Install-ProvisioningPackagePayload {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Role,
        [Parameter(Mandatory = $true)]
        [object]$Metadata,
        [Parameter(Mandatory = $true)]
        [string]$PayloadPath,
        [Parameter(Mandatory = $true)]
        [ValidateSet('Exe', 'Inno', 'NSIS', 'MSI', 'Burn', 'MSIX', 'Portable', 'Rustup', 'GeistMonoFont', 'PortableExecutable')]
        [string]$Adapter,
        [string]$ExecutableName = '',
        [string]$CommandAlias = '',
        [switch]$AsStandardUser,
        [string[]]$InstallerArguments = @(),
        [int[]]$InstallerSuccessExitCodes = @(0),
        [string]$CommandSourceExclusion = '',
        [switch]$DeferCommandReadiness,
        [switch]$RequireAuthenticodeSignature
    )

    if ($RequireAuthenticodeSignature) {
        Assert-ProvisioningAuthenticodeSignature -Role $Role -Path $PayloadPath
    }
    switch ($Adapter) {
        'Exe' {
            if ($InstallerArguments.Count -eq 0) {
                throw "$Role EXE adapter requires explicit installer arguments."
            }
            Invoke-ProvisioningNative -Role "$Role cached installation" -FilePath $PayloadPath `
                -ArgumentList $InstallerArguments `
                -SuccessExitCodes $InstallerSuccessExitCodes | Out-Null
        }
        'Inno' {
            if ([string]::IsNullOrWhiteSpace($ExecutableName)) {
                throw "$Role Inno adapter requires ExecutableName."
            }
            Invoke-ProvisioningNative -Role "$Role cached installation" -FilePath $PayloadPath `
                -ArgumentList @('/SP-', '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART') | Out-Null
        }
        'NSIS' {
            $result = Invoke-ProvisioningNativeResult -Role "$Role cached installation" -FilePath $PayloadPath `
                -ArgumentList (@('/S') + $InstallerArguments) -AsStandardUser:$AsStandardUser -ForwardOutput
            if (-not $result.Succeeded) { throw "$Role installation failed with exit $($result.ExitCode): $($result.Output)" }
        }
        'MSI' {
            Invoke-ProvisioningNative -Role "$Role cached installation" -FilePath "$env:SystemRoot\System32\msiexec.exe" `
                -ArgumentList (@('/i', $PayloadPath, '/quiet', '/norestart') + $InstallerArguments) | Out-Null
        }
        'Burn' {
            $burnArguments = if ($InstallerArguments.Count -eq 0) {
                @('/quiet', '/norestart', 'InstallAllUsers=1', 'PrependPath=1')
            } else {
                @($InstallerArguments)
            }
            Invoke-ProvisioningNative -Role "$Role cached installation" -FilePath $PayloadPath `
                -ArgumentList $burnArguments `
                -SuccessExitCodes $InstallerSuccessExitCodes | Out-Null
        }
        'MSIX' {
            Add-AppxPackage -Path $PayloadPath -ErrorAction Stop | Out-Null
        }
        'PortableExecutable' {
            if ([string]::IsNullOrWhiteSpace($ExecutableName) -or
                [IO.Path]::GetFileName($ExecutableName) -cne $ExecutableName -or
                [IO.Path]::GetExtension($ExecutableName) -ine '.exe') {
                throw "$Role portable executable adapter requires one .exe file name."
            }
            $toolRoot = Join-Path (Get-ProvisioningPath 'tools') (Get-ProvisioningSafeCacheName -Value $Metadata.Id)
            if (Test-Path -LiteralPath $toolRoot) {
                $existingRoot = Get-Item -LiteralPath $toolRoot -Force
                $existingItems = @(Get-ChildItem -LiteralPath $toolRoot -Recurse -Force)
                if (($existingRoot.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or
                    @($existingItems | Where-Object {
                            ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0
                        }).Count -ne 0) {
                    throw [Security.SecurityException]::new("$Role portable executable root contains a reparse point: $toolRoot")
                }
                Remove-Item -LiteralPath $toolRoot -Recurse -Force
            }
            New-Item -ItemType Directory -Path $toolRoot | Out-Null
            $installedExecutable = Join-Path $toolRoot $ExecutableName
            Copy-Item -LiteralPath $PayloadPath -Destination $installedExecutable
            $installedItems = @(Get-ChildItem -LiteralPath $toolRoot -Force)
            $installedHash = (Get-FileHash -LiteralPath $installedExecutable -Algorithm SHA256).Hash.ToUpperInvariant()
            if ($installedItems.Count -ne 1 -or $installedItems[0].PSIsContainer -or
                ($installedItems[0].Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or
                $installedHash -cne [string]$Metadata.Sha256) {
                throw "$Role portable executable copy verification failed: $installedExecutable"
            }
            Add-ProvisioningMachinePath -Directory $toolRoot
        }
        'Portable' {
            if ([string]::IsNullOrWhiteSpace($ExecutableName)) {
                throw "$Role portable adapter requires ExecutableName."
            }
            $toolRoot = Join-Path (Get-ProvisioningPath 'tools') (Get-ProvisioningSafeCacheName -Value $Metadata.Id)
            if (Test-Path -LiteralPath $toolRoot) {
                Remove-Item -LiteralPath $toolRoot -Recurse -Force
            }
            New-Item -ItemType Directory -Path $toolRoot | Out-Null
            $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
            Invoke-ProvisioningNative -Role "$Role cached extraction" -FilePath $tar `
                -ArgumentList @('-xf', $PayloadPath, '-C', $toolRoot) | Out-Null
            foreach ($item in @(Get-ChildItem -LiteralPath $toolRoot -Recurse -Force)) {
                if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                    throw [Security.SecurityException]::new("$Role archive produced a reparse point: $($item.FullName)")
                }
            }
            $commands = @(Get-ChildItem -LiteralPath $toolRoot -File -Recurse -Filter $ExecutableName)
            if ($commands.Count -ne 1) {
                throw "$Role archive contains $($commands.Count) $ExecutableName files; expected one."
            }
            if (($commands[0].Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw [Security.SecurityException]::new("$Role executable is a reparse point: $($commands[0].FullName)")
            }
            if ($CommandAlias) {
                if ([IO.Path]::GetFileName($CommandAlias) -cne $CommandAlias -or $CommandAlias -notmatch '^[A-Za-z0-9._-]+\.exe$') {
                    throw "$Role portable command alias is unsafe."
                }
                $aliasPath = Join-Path $commands[0].Directory.FullName $CommandAlias
                if (Test-Path -LiteralPath $aliasPath) { throw "$Role portable command alias collides with an archive entry." }
                Copy-Item -LiteralPath $commands[0].FullName -Destination $aliasPath
                if ((Get-FileHash -LiteralPath $aliasPath -Algorithm SHA256).Hash -cne (Get-FileHash -LiteralPath $commands[0].FullName -Algorithm SHA256).Hash) {
                    throw [Security.SecurityException]::new("$Role portable command alias hash mismatch.")
                }
            }
            Add-ProvisioningMachinePath -Directory $commands[0].Directory.FullName
        }
        'Rustup' {
            $rustupInstaller = Join-Path (Split-Path -Parent $PayloadPath) 'rustup-init.exe'
            if ($rustupInstaller -ine $PayloadPath) {
                if (Test-Path -LiteralPath $rustupInstaller) {
                    throw "$Role guest stage already contains rustup-init.exe."
                }
                Copy-Item -LiteralPath $PayloadPath -Destination $rustupInstaller
                $rustupInstallerHash = (Get-FileHash -LiteralPath $rustupInstaller -Algorithm SHA256).Hash.ToUpperInvariant()
                if ($rustupInstallerHash -cne [string]$Metadata.Sha256) {
                    throw [Security.SecurityException]::new("$Role guest installer copy hash mismatch: $rustupInstallerHash")
                }
            }
            Invoke-ProvisioningNative -Role "$Role cached installation" -FilePath $rustupInstaller `
                -ArgumentList $InstallerArguments | Out-Null
        }
        'GeistMonoFont' {
            Install-ProvisioningGeistMonoFontPayload -Role $Role -Metadata $Metadata -PayloadPath $PayloadPath
        }
    }
    Update-ProvisioningPath
    if (-not $DeferCommandReadiness -and -not [string]::IsNullOrWhiteSpace($ExecutableName)) {
        Wait-ProvisioningCommandAvailable -Role $Role -Name $ExecutableName `
            -CommandSourceExclusion $CommandSourceExclusion | Out-Null
    }
}

function Get-ProvisioningDirectPackage {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Role,
        [Parameter(Mandatory = $true)]
        [object]$Metadata,
        [Parameter(Mandatory = $true)]
        [string]$GuestPayloadPath
    )

    $downloadStopwatch = [Diagnostics.Stopwatch]::StartNew()
    try {
        Write-ProvisioningProgress -Message "$Role package download"
        # PowerShell 5.1 byte-level progress throttles large downloads. Keep the
        # phase status above, without rendering progress for every received block.
        $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest -Uri $Metadata.Url -OutFile $GuestPayloadPath
    } finally {
        $downloadStopwatch.Stop()
        Write-ProvisioningTiming -Role "$Role package download" -Seconds $downloadStopwatch.Elapsed.TotalSeconds
    }
    $actualHash = (Get-FileHash -LiteralPath $GuestPayloadPath -Algorithm SHA256).Hash.ToUpperInvariant()
    if ($actualHash -cne [string]$Metadata.Sha256) {
        throw [Security.SecurityException]::new("$Role downloaded package hash mismatch: $actualHash")
    }
}

function Install-ProvisioningCachedPackage {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Role,
        [Parameter(Mandatory = $true)]
        [object]$Metadata,
        [Parameter(Mandatory = $true)]
        [ValidateSet('WinGet', 'Direct')]
        [string]$DownloadSource,
        [Parameter(Mandatory = $true)]
        [ValidateSet('Exe', 'Inno', 'NSIS', 'MSI', 'Burn', 'MSIX', 'Portable', 'Rustup', 'GeistMonoFont', 'PortableExecutable')]
        [string]$Adapter,
        [string]$ExecutableName = '',
        [string]$CommandAlias = '',
        [switch]$AsStandardUser,
        [string[]]$InstallerArguments = @(),
        [int[]]$InstallerSuccessExitCodes = @(0),
        [string]$CommandSourceExclusion = '',
        [string[]]$PortableVersionArguments = @('--version'),
        [ValidateSet('Command', 'File')]
        [string]$PortableVersionSource = 'Command',
        [switch]$DeferCommandReadiness,
        [switch]$RequireAuthenticodeSignature,
        [string]$ResolvedDirectPayloadPath = '',
        [ref]$VerifiedMsixIdentity
    )

    $packageStopwatch = [Diagnostics.Stopwatch]::StartNew()
    $metadata = $Metadata
    if (-not [string]::IsNullOrWhiteSpace($ResolvedDirectPayloadPath) -and $DownloadSource -ne 'Direct') {
        throw "$Role resolved direct payload requires the Direct download owner."
    }
    Update-ProvisioningPath
    if ($null -ne $VerifiedMsixIdentity) {
        if ($Adapter -cne 'MSIX') { throw 'Verified MSIX identity requires the MSIX adapter.' }
        $VerifiedMsixIdentity.Value = $null
    }
    if ($Adapter -ne 'GeistMonoFont' -and $null -eq $VerifiedMsixIdentity -and -not (Test-ProvisioningPreparation) -and (Test-ProvisioningPackageInstalled -Metadata $metadata -Adapter $Adapter -ExecutableName $ExecutableName `
            -PortableVersionArguments $PortableVersionArguments -PortableVersionSource $PortableVersionSource)) {
        Write-Host "$Role is already installed; resolved version for this run: $($metadata.Version)"
        $packageStopwatch.Stop()
        Write-ProvisioningTiming -Role "$Role package total" -Seconds $packageStopwatch.Elapsed.TotalSeconds
        return
    }
    $cacheOwner = Get-ProvisioningPath 'cache'
    $cacheRoot = Join-Path $cacheOwner 'packages'
    if (-not (Test-Path -LiteralPath $cacheOwner -PathType Container)) {
        throw "The writable package cache directory is missing: $cacheOwner"
    }
    Assert-ProvisioningCachePath -Path $cacheOwner
    New-Item -ItemType Directory -Path $cacheRoot -Force | Out-Null
    Assert-ProvisioningCachePath -Path $cacheRoot
    $packageRoot = Join-Path $cacheRoot (Get-ProvisioningSafeCacheName -Value $metadata.Id)
    New-Item -ItemType Directory -Path $packageRoot -Force | Out-Null
    Assert-ProvisioningCachePath -Path $packageRoot
    $entryName = (Get-ProvisioningSafeCacheName -Value $metadata.Version) + '-' + $metadata.Sha256.Substring(0, 16).ToLowerInvariant()
    $entryDirectory = Join-Path $packageRoot $entryName
    $lockPath = Join-Path $packageRoot '.lock'
    $lock = $null
    $guestStage = Join-Path (Get-ProvisioningPath 'staging\packages') ([Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $guestStage -Force | Out-Null
    $guestPayload = Join-Path $guestStage $metadata.PayloadName
    $primaryFailure = $null
    $cleanupFailure = $null
    try {
        Assert-ProvisioningCachePath -Path $lockPath
        $lock = [IO.File]::Open($lockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        if (Test-Path -LiteralPath $entryDirectory) {
            Assert-ProvisioningCachePath -Path $entryDirectory
        }
        $cacheHit = Copy-ProvisioningCachedPackage -Directory $entryDirectory -Metadata $metadata `
            -Destination $guestPayload
        if ($cacheHit) {
            Write-Output "$Role package cache hit: $($metadata.Version)"
        } else {
            Write-Output "$Role package cache miss: $($metadata.Version)"
            if ($null -ne $global:HerdrSandboxPreparedInputs) { throw "$Role materialized payload is missing or failed its cache identity check; no network recovery was attempted." }
            if ($DownloadSource -eq 'WinGet') {
                $downloadDirectory = Join-Path $guestStage 'download'
                New-Item -ItemType Directory -Path $downloadDirectory | Out-Null
                Get-ProvisioningDownloadedPackage -Role $Role -Metadata $metadata `
                    -DownloadDirectory $downloadDirectory -GuestPayloadPath $guestPayload
            } else {
                if ([string]::IsNullOrWhiteSpace($ResolvedDirectPayloadPath)) {
                    Get-ProvisioningDirectPackage -Role $Role -Metadata $metadata -GuestPayloadPath $guestPayload
                } else {
                    Copy-ProvisioningPackageToGuest -Source $ResolvedDirectPayloadPath -Destination $guestPayload `
                        -ExpectedSHA256 $metadata.Sha256
                }
            }
        }
        if ($null -ne $VerifiedMsixIdentity) {
            $VerifiedMsixIdentity.Value = Get-ProvisioningSignedMSIXIdentity -PayloadPath $guestPayload `
                -Publisher 'CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US'
            if (-not (Test-ProvisioningPreparation) -and (Test-ProvisioningPackageInstalled -Metadata $metadata -Adapter $Adapter -ExecutableName $ExecutableName)) {
                Write-Host "$Role is already installed; selected payload identity verified: $($VerifiedMsixIdentity.Value.Name)"
                return
            }
        }
        if ($RequireAuthenticodeSignature) {
            Assert-ProvisioningAuthenticodeSignature -Role $Role -Path $guestPayload
        }
        # Cache publication owns verified input bytes, not installation outcome.
        # Keep valid downloads even when a later installation fails or is cancelled.
        if (-not $cacheHit) {
            Publish-ProvisioningPackageCacheEntry -PackageRoot $packageRoot -EntryDirectory $entryDirectory `
                -GuestPayloadPath $guestPayload -Metadata $metadata
        }
        if (Test-ProvisioningPreparation) {
            $key = @($metadata.Id,$metadata.Architecture,$metadata.InstallerType,$metadata.Scope) -join '|'
            if ($script:PreparedPackageMetadata.ContainsKey($key)) {
                $previous = $script:PreparedPackageMetadata[$key].metadata
                if ($previous.Version -cne $metadata.Version -or $previous.Sha256 -ine $metadata.Sha256) {
                    throw "$Role resolution changed while preparing the same input set."
                }
            }
            $relativeEntry = 'packages\' + (Get-ProvisioningSafeCacheName -Value $metadata.Id) + '\' + $entryName
            $script:PreparedPackageMetadata[$key] = [ordered]@{metadata=$metadata;cachePath=$relativeEntry}
            $null = Get-ProvisioningToolVersion -Tool $metadata.Id -Requested $metadata.Version
            Write-Output "$Role materialized: $($metadata.Version)"
        } else {
        Write-ProvisioningProgress -Message "$Role cached installation"
        Install-ProvisioningPackagePayload -Role $Role -Metadata $metadata -PayloadPath $guestPayload `
            -Adapter $Adapter -ExecutableName $ExecutableName -InstallerArguments $InstallerArguments `
            -CommandAlias $CommandAlias -AsStandardUser:$AsStandardUser `
            -InstallerSuccessExitCodes $InstallerSuccessExitCodes `
            -CommandSourceExclusion $CommandSourceExclusion `
            -DeferCommandReadiness:$DeferCommandReadiness `
            -RequireAuthenticodeSignature:$false
        $installed = Test-ProvisioningPackageInstalled -Metadata $metadata -Adapter $Adapter `
            -ExecutableName $ExecutableName -PortableVersionArguments $PortableVersionArguments `
            -PortableVersionSource $PortableVersionSource
        if ($DownloadSource -eq 'WinGet') {
            Confirm-ProvisioningWinGetReadback -Role $Role -Metadata $metadata -Verified $installed
        } elseif (-not $installed) {
            Write-Warning "$Role installation command succeeded, but its version read-back did not match $($metadata.Version). Provisioning will continue with the installed payload."
        }
        }
        foreach ($directory in @(Get-ChildItem -LiteralPath $packageRoot -Directory -Force)) {
            if ($directory.Name -ine $entryName) {
                Assert-ProvisioningCacheTree -Path $directory.FullName
                Remove-Item -LiteralPath $directory.FullName -Recurse -Force
            }
        }
    } catch {
        $primaryFailure = $_
    } finally {
        if ($null -ne $lock) {
            try {
                $lock.Dispose()
            } catch {
                $cleanupFailure = $_
            }
        }
        try {
            if (Test-Path -LiteralPath $guestStage) {
                Remove-ProvisioningGuestPackageStage -Path $guestStage -Attempts 1 `
                    -DelayMilliseconds 0 -BestEffort | Out-Null
            }
        } catch {
            if ($null -eq $cleanupFailure) {
                $cleanupFailure = $_
            }
        }
        $packageStopwatch.Stop()
        Write-ProvisioningTiming -Role "$Role package total" -Seconds $packageStopwatch.Elapsed.TotalSeconds
    }
    if ($null -ne $primaryFailure) {
        if ($null -ne $cleanupFailure) {
            Write-Warning "$Role package cleanup also failed: $($cleanupFailure.Exception.Message)"
        }
        throw $primaryFailure
    }
    if ($null -ne $cleanupFailure) {
        throw $cleanupFailure
    }
}

function Install-ProvisioningWinGetPackage {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Role,
        [Parameter(Mandatory = $true)]
        [string]$Id,
        [string]$Version = '',
        [string]$VersionTool = '',
        [ValidateSet('x64', 'x86')]
        [string]$Architecture = 'x64',
        [Parameter(Mandatory = $true)]
        [string]$InstallerType,
        [string]$Scope = '',
        [Parameter(Mandatory = $true)]
        [ValidateSet('Exe', 'Inno', 'NSIS', 'MSI', 'Burn', 'MSIX', 'Portable', 'PortableExecutable', 'Rustup')]
        [string]$Adapter,
        [string]$ExecutableName = '',
        [string]$CommandAlias = '',
        [switch]$AsStandardUser,
        [string]$PayloadExtension = '',
        [ValidateSet('Command','File')][string]$PortableVersionSource = 'Command',
        [string[]]$InstallerArguments = @(),
        [string]$CommandSourceExclusion = '',
        [string[]]$PortableVersionArguments = @('--version'),
        [switch]$DeferCommandReadiness,
        [switch]$RequireAuthenticodeSignature
    )

    $metadata = Get-ProvisioningWinGetMetadata -Role $Role -Id $Id -Version $Version -VersionTool $VersionTool `
        -Architecture $Architecture -InstallerType $InstallerType -Scope $Scope -PayloadExtension $PayloadExtension
    Install-ProvisioningCachedPackage -Role $Role -Metadata $metadata -DownloadSource 'WinGet' `
        -Adapter $Adapter -ExecutableName $ExecutableName -InstallerArguments $InstallerArguments `
        -CommandAlias $CommandAlias -AsStandardUser:$AsStandardUser -PortableVersionSource $PortableVersionSource `
        -CommandSourceExclusion $CommandSourceExclusion `
        -PortableVersionArguments $PortableVersionArguments `
        -DeferCommandReadiness:$DeferCommandReadiness `
        -RequireAuthenticodeSignature:$RequireAuthenticodeSignature
}

function Get-ProvisioningSignedMSIXIdentity {
    param([string]$PayloadPath, [string]$Publisher)
    Assert-ProvisioningPathAncestors $PayloadPath
    $signature = Get-AuthenticodeSignature -LiteralPath $PayloadPath
    if ($signature.Status -ne [Management.Automation.SignatureStatus]::Valid -or $signature.SignerCertificate.Subject -cne $Publisher) {
        throw 'MSIX publisher verification failed.'
    }
    Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop
    $stream = [IO.File]::OpenRead($PayloadPath)
    $archive = $null
    $reader = $null
    try {
        $archive = [IO.Compression.ZipArchive]::new($stream,[IO.Compression.ZipArchiveMode]::Read,$false)
        $entries = @($archive.Entries | Where-Object {$_.FullName -ceq 'AppxManifest.xml' -or $_.FullName -ceq 'AppxMetadata/AppxBundleManifest.xml'})
        if ($entries.Count -ne 1 -or $entries[0].Length -le 0 -or $entries[0].Length -gt 1048576) { throw 'MSIX manifest is not bounded and unique.' }
        $reader = [IO.StreamReader]::new($entries[0].Open())
        [xml]$manifest = $reader.ReadToEnd()
    } finally {
        if ($null -ne $reader) { $reader.Dispose() }
        if ($null -ne $archive) { $archive.Dispose() }
        $stream.Dispose()
    }
    $identity = $manifest.DocumentElement.Identity
    if ($identity.Name -notmatch '^[A-Za-z0-9][A-Za-z0-9.-]+$' -or $identity.Publisher -cne $Publisher -or $identity.Version -notmatch '^\d+\.\d+\.\d+\.\d+$') {
        throw 'MSIX package identity is invalid.'
    }
    return $identity
}

function Get-ProvisioningSignedMSIXMetadata {
    param([string]$PayloadPath, [string]$Id, [string]$Url, [string]$PackageName, [string]$Publisher, [string]$Architecture)
    $identity = Get-ProvisioningSignedMSIXIdentity -PayloadPath $PayloadPath -Publisher $Publisher
    if ($identity.Name -cne $PackageName -or $identity.Publisher -cne $Publisher -or
        $identity.ProcessorArchitecture -cne $Architecture -or $identity.Version -notmatch '^\d+\.\d+\.\d+\.\d+$') {
        throw "$Id MSIX package identity is invalid."
    }
    return [pscustomobject]@{Id=$Id;Version=[string]$identity.Version;Architecture=$Architecture;InstallerType='msix';Scope='';Url=$Url;Sha256=(Get-FileHash -LiteralPath $PayloadPath -Algorithm SHA256).Hash;PayloadName='payload.msix'}
}

function Prepare-ProvisioningWinGet {
    param([ref]$Distribution)
    $preparing = Test-ProvisioningPreparation
    $previousMetadata = Get-Variable -Name PreparedPackageMetadata -Scope Script -ErrorAction SilentlyContinue
    if ($null -ne $previousMetadata) { $previousMetadata = $previousMetadata.Value }
    if (-not $preparing) {
        $script:ProvisioningPreparation = $true
        $script:PreparedPackageMetadata = @{}
    }
    try {
    $bundle = Get-ProvisioningGitHubAssetMetadata -Role 'WinGet' -Repository 'microsoft/winget-cli' `
        -AssetName 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe.msixbundle' -Id 'Microsoft.DesktopAppInstaller' `
        -Architecture 'neutral' -InstallerType 'msixbundle' -PayloadName 'payload.msixbundle'
    Install-ProvisioningCachedPackage -Role 'WinGet' -Metadata $bundle -DownloadSource Direct -Adapter MSIX
    $dependencies = Get-ProvisioningGitHubAssetMetadata -Role 'WinGet dependencies' -Repository 'microsoft/winget-cli' -Version $bundle.Version `
        -AssetName 'DesktopAppInstaller_Dependencies.zip' -Id 'Microsoft.DesktopAppInstaller.Dependencies' `
        -Architecture 'neutral' -InstallerType 'zip' -PayloadName 'payload.zip'
    Install-ProvisioningCachedPackage -Role 'WinGet dependencies' -Metadata $dependencies -DownloadSource Direct -Adapter Portable
    $source = Join-Path (Get-ProvisioningPath 'staging') ('winget-source-' + [Guid]::NewGuid().ToString('N') + '.msix')
    try {
        $uri = 'https://cdn.winget.microsoft.com/cache/source2.msix'
        Invoke-WebRequest -Uri $uri -OutFile $source -UseBasicParsing -TimeoutSec 180
        $metadata = Get-ProvisioningSignedMSIXMetadata -PayloadPath $source -Id 'Microsoft.Winget.Source' -Url $uri `
            -PackageName 'Microsoft.Winget.Source' -Publisher 'CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US' -Architecture 'neutral'
        Install-ProvisioningCachedPackage -Role 'WinGet catalog' -Metadata $metadata -DownloadSource Direct -Adapter MSIX -ResolvedDirectPayloadPath $source
    } finally { if (Test-Path -LiteralPath $source) { Remove-Item -LiteralPath $source -Force } }
    if ($null -ne $Distribution) { $Distribution.Value = [pscustomobject]@{packages=@($script:PreparedPackageMetadata.Values)} }
    } finally {
        if (-not $preparing) {
            $script:ProvisioningPreparation = $false
            $script:PreparedPackageMetadata = $previousMetadata
        }
    }
}

function Install-ProvisioningWinGet {
    $distribution = $null
    Prepare-ProvisioningWinGet -Distribution ([ref]$distribution)
    Install-ProvisioningMaterializedWinGet -Inputs $distribution
}

function Install-ProvisioningMaterializedWinGet {
    param([object]$Inputs = $global:HerdrSandboxPreparedInputs)
    $bundle = Get-ProvisioningPreparedMetadata -Inputs $Inputs -Id 'Microsoft.DesktopAppInstaller' -Architecture 'neutral' -InstallerType 'msixbundle'
    $dependencies = Get-ProvisioningPreparedMetadata -Inputs $Inputs -Id 'Microsoft.DesktopAppInstaller.Dependencies' -Architecture 'neutral' -InstallerType 'zip'
    $catalog = Get-ProvisioningPreparedMetadata -Inputs $Inputs -Id 'Microsoft.Winget.Source' -Architecture 'neutral' -InstallerType 'msix'
    if ($null -eq $bundle -or $null -eq $dependencies -or $null -eq $catalog) { throw 'WinGet requires its verified materialized distribution.' }
    $stage = Join-Path (Get-ProvisioningPath 'staging\packages') ('winget-' + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $stage | Out-Null
    try {
        foreach ($metadata in @($bundle,$dependencies,$catalog)) {
            $entry = (Get-ProvisioningSafeCacheName $metadata.Version) + '-' + $metadata.Sha256.Substring(0,16).ToLowerInvariant()
            $directory = Join-Path (Get-ProvisioningPath 'cache\packages') ((Get-ProvisioningSafeCacheName $metadata.Id) + '\' + $entry)
            $destination = Join-Path $stage ((Get-ProvisioningSafeCacheName $metadata.Id) + '-' + $metadata.PayloadName)
            if (-not (Copy-ProvisioningCachedPackage -Directory $directory -Metadata $metadata -Destination $destination)) { throw 'WinGet materialized distribution failed integrity validation.' }
        }
        $installed = Get-Command winget.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        $functional = $false
        if ($null -ne $installed) {
            $capabilities = Invoke-ProvisioningWinGet -Result -Role 'Existing WinGet capability' -FilePath $installed.Source -ArgumentList @('download','--help') -TimeoutSeconds 30
            $functional = $capabilities.Succeeded -and $capabilities.Output.Contains('--skip-dependencies')
        }
        if (-not $functional) {
            $dependencyRoot = Join-Path $stage 'dependencies'
            Expand-Archive -LiteralPath (Join-Path $stage ((Get-ProvisioningSafeCacheName $dependencies.Id) + '-' + $dependencies.PayloadName)) -DestinationPath $dependencyRoot
            $dependencyFiles = @(Get-ChildItem -LiteralPath (Join-Path $dependencyRoot 'x64') -Filter '*.appx' -File | ForEach-Object {$_.FullName})
            if ($dependencyFiles.Count -eq 0 -or $dependencyFiles.Count -gt 16) { throw 'WinGet materialized dependencies are invalid.' }
            Add-AppxPackage -Path (Join-Path $stage ((Get-ProvisioningSafeCacheName $bundle.Id) + '-' + $bundle.PayloadName)) -DependencyPath $dependencyFiles
        }
        $installedCatalog = @(Get-AppxPackage -Name 'Microsoft.Winget.Source' -ErrorAction SilentlyContinue | Where-Object {$_.Version -ge [Version]$catalog.Version})
        if ($installedCatalog.Count -eq 0) {
            Add-AppxPackage -Path (Join-Path $stage ((Get-ProvisioningSafeCacheName $catalog.Id) + '-' + $catalog.PayloadName))
        }
        Update-ProvisioningPath
        $manager = Get-Command winget.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1
        Invoke-ProvisioningWinGet -Role 'Materialized WinGet verification' -FilePath $manager.Source -ArgumentList @('--version') -TimeoutSeconds 30
        Invoke-ProvisioningWinGet -Role 'Materialized WinGet catalog verification' -FilePath $manager.Source -ArgumentList @('show','--id','Microsoft.VCRedist.2015+.x64','--exact','--source','winget','--accept-source-agreements','--disable-interactivity') -TimeoutSeconds 60 | Out-Null
    } finally { Remove-ProvisioningGuestPackageStage -Path $stage -Attempts 1 -DelayMilliseconds 0 | Out-Null }
}

function Install-ProvisioningGeistMonoNerdFont {
    $metadata = Get-ProvisioningGitHubAssetMetadata -Role 'GeistMono Nerd Font' `
        -Repository 'ryanoasis/nerd-fonts' -AssetName 'GeistMono.zip' -Id 'NerdFonts.GeistMono' `
        -Architecture 'neutral' -InstallerType 'zip' -PayloadName 'payload.zip'
    Install-ProvisioningCachedPackage -Role 'GeistMono Nerd Font' -Metadata $metadata `
        -DownloadSource 'Direct' -Adapter 'GeistMonoFont'
}

function Install-ProvisioningZed {
    param([string]$Version = '')
    Write-Output 'Installing Zed...'
    Install-ProvisioningWinGetPackage -Role 'Zed' -Id 'ZedIndustries.Zed' `
        -Version $Version `
        -InstallerType 'inno' -Scope 'user' -Adapter 'Inno' -ExecutableName 'zed.exe'
    if (Test-ProvisioningPreparation) { return }
    $zedVersion = Assert-ProvisioningCommand -Role 'Zed' -Name 'zed.exe' `
        -VersionArguments @('--version') -ExpectedPattern '^Zed \d+\.\d+\.\d+'
    Write-Output "Zed ready: $zedVersion"
}

function Install-ProvisioningOpenSrc {
    $metadata = Get-ProvisioningGitHubAssetMetadata -Role 'opensrc' `
        -Repository 'vercel-labs/opensrc' -AssetName 'opensrc-win32-x64.exe' -Id 'vercel-labs.opensrc' `
        -Architecture 'x64' -InstallerType 'portable-exe' -PayloadName 'payload.exe'

    Write-Output 'Installing opensrc...'
    Install-ProvisioningCachedPackage -Role 'opensrc' -Metadata $metadata `
        -DownloadSource 'Direct' -Adapter 'PortableExecutable' -ExecutableName 'opensrc.exe'
    if (Test-ProvisioningPreparation) { return }

    $openSrcHome = Get-ProvisioningUserPath 'cache\opensrc'
    New-Item -ItemType Directory -Path $openSrcHome -Force | Out-Null
    if (Test-ProvisioningWorkstation) { Assert-ProvisioningPathAncestors $openSrcHome }
    else { Assert-ProvisioningCachePath -Path $openSrcHome }
    $env:OPENSRC_HOME = $openSrcHome
    [Environment]::SetEnvironmentVariable('OPENSRC_HOME', $openSrcHome, (Get-ProvisioningEnvironmentTarget))
    if ([Environment]::GetEnvironmentVariable('OPENSRC_HOME', (Get-ProvisioningEnvironmentTarget)) -cne $openSrcHome) {
        throw 'opensrc cache environment verification failed.'
    }
    $openSrcVersion = Assert-ProvisioningCommand -Role 'opensrc' -Name 'opensrc.exe' `
        -VersionArguments @('--version') -ExpectedPattern ('^opensrc ' + [regex]::Escape([string]$metadata.Version) + '$')
    Write-Output "opensrc ready: $openSrcVersion"
}

function Get-ProvisioningPackagePrerequisites {
    param([string]$Id)
    switch ($Id) {
        'GitHub.Copilot' { 'Microsoft.PowerShell' }
        'OpenAI.Codex' { 'BurntSushi.ripgrep.MSVC'; 'Microsoft.VCRedist.2015+.x64' }
        'hdosys.herdr-win' { 'Microsoft.VCRedist.2015+.x64' }
        { $_ -in @('Microsoft.WindowsTerminal','Microsoft.WindowsTerminal.Preview') } { 'Microsoft.UI.Xaml.2.8' }
    }
}

function Get-ProvisioningPackageJobs {
    param([object[]]$Packages, [switch]$IncludeVCRuntime)
    if ($IncludeVCRuntime) { $Packages = @([pscustomobject]@{id='Microsoft.VCRedist.2015+.x64';version=''}) + $Packages }
    $versions = @{}
    foreach ($package in $Packages) { $versions[[string]$package.id] = [string]$package.version }
    $seen = @{}
    foreach ($package in $Packages) {
        foreach ($id in (@(Get-ProvisioningPackagePrerequisites -Id ([string]$package.id)) + @([string]$package.id))) {
            if ($seen.ContainsKey($id)) { continue }
            $seen[$id] = $true
            $requires = @(Get-ProvisioningPackagePrerequisites -Id $id | ForEach-Object { 'Package ' + $_ })
            if ($id -ine 'Anomaly.OpenCode') { $requires += 'WinGet' }
            [pscustomobject]@{ ID=$id; Version=[string]$versions[$id]; Requires=$requires }
        }
    }
}

function Install-ProvisioningPackage {
    param([Parameter(Mandatory=$true)][string]$Id, [string]$Version = '', [switch]$AsStandardUser)
    if ((Test-ProvisioningPreparation) -and (Test-ProvisioningDependencyReady -Name ('Package ' + $Id) -Version $Version)) { return }
    foreach ($dependency in @(Get-ProvisioningPackagePrerequisites -Id $Id)) {
        if (-not (Test-ProvisioningDependencyReady ('Package ' + $dependency))) {
            Install-ProvisioningPackage -Id $dependency -Version ([string]$provisioningPackagePlan.Versions[$dependency])
        }
    }
    switch ($Id) {
        'Microsoft.PowerShell' {
            $metadata = Get-ProvisioningWinGetMetadata -Role 'PowerShell 7' -Id $Id -Version $Version -InstallerType 'msix'
            $identity = $null
            Install-ProvisioningCachedPackage -Role 'PowerShell 7' -Metadata $metadata -DownloadSource 'WinGet' `
                -Adapter 'MSIX' -ExecutableName 'pwsh.exe' -VerifiedMsixIdentity ([ref]$identity)
            if (Test-ProvisioningPreparation) { return }
            $installation = Get-ProvisioningPowerShell7Installation -Identity $identity
            Write-Output ('PowerShell 7 ready: ' + $installation.DisplayVersion)
        }
        'Nushell.Nushell' { Install-ProvisioningNushell -Version $Version }
        'Starship.Starship' {
            Install-ProvisioningWinGetPackage -Role 'Starship' -Id $Id -Version $Version -InstallerType 'zip' -Adapter 'Portable' -ExecutableName 'starship.exe'
            if (Test-ProvisioningPreparation) { return }
            Assert-ProvisioningCommand -Role 'Starship' -Name 'starship.exe' -VersionArguments @('--version') -ExpectedPattern '^starship \d+\.\d+\.\d+'
        }
        'junegunn.fzf' {
            Install-ProvisioningWinGetPackage -Role 'fzf' -Id $Id -Version $Version -InstallerType 'zip' -Adapter 'Portable' -ExecutableName 'fzf.exe'
            if (Test-ProvisioningPreparation) { return }
            Assert-ProvisioningCommand -Role 'fzf' -Name 'fzf.exe' -VersionArguments @('--version') -ExpectedPattern '^\d+\.\d+\.\d+'
        }
        'BurntSushi.ripgrep.MSVC' {
            Install-ProvisioningWinGetPackage -Role 'ripgrep' -Id $Id -Version $Version -InstallerType 'zip' -Adapter 'Portable' -ExecutableName 'rg.exe'
            if (Test-ProvisioningPreparation) { return }
            Assert-ProvisioningCommand -Role 'ripgrep' -Name 'rg.exe' -VersionArguments @('--version') -ExpectedPattern '^ripgrep \d+\.\d+\.\d+'
        }
        'rhysd.actionlint' {
            Install-ProvisioningWinGetPackage -Role 'actionlint' -Id $Id -Version $Version -InstallerType 'zip' -Adapter 'Portable' -ExecutableName 'actionlint.exe'
            if (Test-ProvisioningPreparation) { return }
            Assert-ProvisioningCommand -Role 'actionlint' -Name 'actionlint.exe' -VersionArguments @('-version') -ExpectedPattern '^\d+\.\d+\.\d+'
        }
        'Git.Git' {
            Install-ProvisioningWinGetPackage -Role 'Git' -Id $Id -Version $Version -InstallerType 'inno' -Scope 'machine' -Adapter 'Inno' -ExecutableName 'git.exe' -DeferCommandReadiness -RequireAuthenticodeSignature
        }
        'GitHub.cli' {
            Install-ProvisioningWinGetPackage -Role 'GitHub CLI' -Id $Id -Version $Version -InstallerType 'wix' -Scope 'machine' -Adapter 'MSI' -ExecutableName 'gh.exe'
            if (Test-ProvisioningPreparation) { return }
            Assert-ProvisioningCommand -Role 'GitHub CLI' -Name 'gh.exe' -VersionArguments @('--version') -ExpectedPattern '^gh version (?<v>\d+\.\d+\.\d+(?:-[\w.]+)?) \(\d{4}-\d{2}-\d{2}\)\r?\nhttps://github\.com/cli/cli/releases/tag/v\k<v>$'
        }
        'Tailscale.Tailscale' {
            Install-ProvisioningWinGetPackage -Role 'Tailscale' -Id $Id -Version $Version -InstallerType 'wix' -Scope 'machine' -Adapter 'MSI' -ExecutableName 'tailscale.exe' -InstallerArguments @('TS_NOLAUNCH=1')
            if (Test-ProvisioningPreparation) { return }
            Assert-ProvisioningCommand -Role 'Tailscale' -Name 'tailscale.exe' -VersionArguments @('version') -ExpectedPattern '^\d+\.\d+\.\d+(?:-[\w.]+)?'
        }
        'Anomaly.OpenCode' { Install-ProvisioningOpenCode -Version $Version }
        'Voidstar.FilePilot' {
            Install-ProvisioningWinGetPackage -Role 'File Pilot' -Id $Id -Version $Version -InstallerType 'portable' -Adapter 'PortableExecutable' -ExecutableName 'FPilot.exe' -PayloadExtension '.exe' -PortableVersionSource 'File'
            if (-not (Test-ProvisioningPreparation)) { Ensure-ProvisioningFilePilotStartShortcut }
        }
        'Anthropic.ClaudeCode' {
            Install-ProvisioningWinGetPackage -Role 'Claude Code' -Id $Id -Version $Version -InstallerType 'portable' -Adapter 'PortableExecutable' -ExecutableName 'claude.exe'
        }
        'GitHub.Copilot' {
            Install-ProvisioningWinGetPackage -Role 'GitHub Copilot' -Id $Id -Version $Version -InstallerType 'zip' -Adapter 'Portable' -ExecutableName 'copilot.exe'
        }
        'OpenAI.Codex' {
            Install-ProvisioningWinGetPackage -Role 'Codex' -Id $Id -Version $Version -InstallerType 'zip' -Adapter 'Portable' -ExecutableName 'codex-x86_64-pc-windows-msvc.exe' -CommandAlias 'codex.exe'
        }
        'Microsoft.VCRedist.2015+.x64' {
            Install-ProvisioningWinGetPackage -Role 'Visual C++ runtime' -Id $Id -Version $Version -InstallerType 'burn' -Adapter 'Burn' -InstallerArguments @('/install','/quiet','/norestart') -DeferCommandReadiness
        }
        'hdosys.herdr-win' {
            $existing = Get-Command herdr.exe -CommandType Application -ErrorAction SilentlyContinue
            if ($null -ne $existing -and -not (Test-ProvisioningPreparation)) {
                $identity = (Invoke-ProvisioningNative -Role 'Existing Herdr identity' -FilePath $existing.Source -ArgumentList @('--version') -TimeoutSeconds 15) -join ' '
                if ($identity -notmatch '^herdr-ext ') { throw 'Existing Herdr is not Herdr Extended; it was preserved, not replaced.' }
                Write-Output 'Existing Herdr Extended retained without update, restart or server mutation.'
                return
            }
            Install-ProvisioningWinGetPackage -Role 'Herdr Extended' -Id $Id -Version $Version -InstallerType 'nullsoft' -Scope 'user' -Adapter 'NSIS' -ExecutableName 'herdr.exe' -InstallerArguments @('/WINGET') -AsStandardUser
            if (Test-ProvisioningPreparation) { return }
            Assert-ProvisioningCommand -Role 'Herdr Extended' -Name 'herdr.exe' -VersionArguments @('--version') -ExpectedPattern '^herdr-ext '
        }
        'ZedIndustries.Zed' { Install-ProvisioningZed -Version $Version }
        'WinDirStat.WinDirStat' {
            Install-ProvisioningWinGetPackage -Role 'WinDirStat' -Id $Id -Version $Version -InstallerType 'wix' -Scope 'machine' -Adapter 'MSI'
            if (Test-ProvisioningPreparation) { return }
            $command = Join-Path $env:ProgramFiles 'WinDirStat\WinDirStat.exe'
            if (-not (Test-Path -LiteralPath $command -PathType Leaf) -or ((Get-Item -LiteralPath $command -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw "WinDirStat executable is missing or unsafe: $command"
            }
        }
        'Microsoft.UI.Xaml.2.8' {
            Install-ProvisioningWinGetPackage -Role 'Windows UI Xaml 2.8' -Id $Id -Version $Version -InstallerType 'msix' -Adapter 'MSIX'
            if (Test-ProvisioningPreparation) { return }
            if (-not (Test-ProvisioningXamlFrameworkInstalled -MinimumVersion '8.2306.22001.0')) {
                throw 'Windows UI Xaml 2.8 framework registration is missing, unhealthy or too old.'
            }
        }
        { $_ -in @('Microsoft.WindowsTerminal','Microsoft.WindowsTerminal.Preview') } {
            $preview = $Id -eq 'Microsoft.WindowsTerminal.Preview'
            $family = if ($preview) { 'Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe' } else { 'Microsoft.WindowsTerminal_8wekyb3d8bbwe' }
            $scope = if ($preview) { '' } else { 'user' }
            Install-ProvisioningWinGetPackage -Role $Id -Id $Id -Version $Version -InstallerType 'msix' -Scope $scope -Adapter 'MSIX' -ExecutableName 'wt.exe'
            if (Test-ProvisioningPreparation) { return }
            $packageRoot = Join-Path $env:LOCALAPPDATA (Join-Path 'Packages' $family)
            if (-not (Test-Path -LiteralPath $packageRoot -PathType Container)) { throw "Windows Terminal package is not registered at $packageRoot" }
            if ($null -eq (Get-Command 'wt.exe' -CommandType Application -ErrorAction SilentlyContinue)) { throw 'Windows Terminal command is not available on PATH: wt.exe' }
        }
        default {
            if (Test-ProvisioningPreparation) { throw "Package $Id has no reviewed materialization adapter." }
            Install-ProvisioningOnlineWinGetPackage -Role $Id -Id $Id -Version $Version -AsStandardUser:$AsStandardUser
        }
    }
}

function Install-ProvisioningOnlineWinGetPackage {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Role,
        [Parameter(Mandatory = $true)]
        [string]$Id,
        [string]$Version = '',
        [string]$Override = '',
        [switch]$AsStandardUser
    )

    if ($Id -ieq 'Anomaly.OpenCode') { Install-ProvisioningOpenCode -Version $Version; return }
    if (Test-ProvisioningWorkstation) {
        # The package manager owns latest-version selection and verification.
        # No translated Version label is consumed on physical Windows.
        $arguments = @('install','--id',$Id,'--exact','--source','winget','--silent',
            '--accept-package-agreements','--accept-source-agreements','--disable-interactivity')
        if ($Version) { $arguments += @('--version',$Version) }
        if ($Override) { $arguments += @('--override',$Override) }
        # Official APPINSTALLER_CLI_ERROR_UPDATE_NOT_APPLICABLE, not a generic
        # error suppression. Presence is independently checked below.
        $installation = Invoke-ProvisioningWinGet -Result -Role "$Role installation" -ArgumentList $arguments -TimeoutSeconds 600 -ForwardOutput -AsStandardUser:$AsStandardUser
        if ($installation.Stopped) { throw [OperationCanceledException]::new("$Role installation was cancelled.") }
        if (-not $installation.Succeeded -and ($installation.TimedOut -or $installation.ExitCode -ne [int]0x8A15002B)) {
            $diagnostic = Get-ProvisioningBoundedDiagnosticText -Text ([string]$installation.Output) -MaximumBytes 3000
            throw "$Role installation failed (exit $($installation.ExitCode), timeout $($installation.TimedOut)). $diagnostic"
        }
        Invoke-ProvisioningWinGet -Role "$Role installed-package verification" -ArgumentList @(
            'list','--id',$Id,'--exact','--source','winget','--accept-source-agreements','--disable-interactivity') -TimeoutSeconds 120 | Out-Null
        Update-ProvisioningPath
        return
    }

    if ([string]::IsNullOrWhiteSpace($Version)) {
        $lines = @(Invoke-ProvisioningWinGet -Role "$Role metadata resolution" -ArgumentList @(
                'show', '--id', $Id, '--exact', '--source', 'winget',
                '--accept-source-agreements', '--disable-interactivity'
            ) -TimeoutSeconds 120 | ForEach-Object { [string]$_ })
        $Version = Get-ProvisioningMetadataValue -Lines $lines -Name 'PackageVersion' `
            -Pattern '^Version:\s*(\S(?:.*\S)?)\s*$'
    }
    $null = Get-ProvisioningToolVersion -Tool $Id -Requested $Version
    $metadata = [pscustomobject]@{ Id = $Id; Version = $Version }
    if (Test-ProvisioningWinGetPackageInstalled -Metadata $metadata) {
        Write-Host "$Role online package already matches resolved version: $Version"
        return
    }
    $arguments = @(
        'install', '--id', $Id, '--exact', '--source', 'winget', '--silent',
        '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity'
    )
    $arguments += @('--version', $Version)
    if (-not [string]::IsNullOrWhiteSpace($Override)) {
        $arguments += @('--override', $Override)
    }
    Invoke-ProvisioningWinGet -Role "$Role online installation" -ArgumentList $arguments | Out-Null
    Update-ProvisioningPath
    $installed = Test-ProvisioningWinGetPackageInstalled -Metadata $metadata
    Confirm-ProvisioningWinGetReadback -Role $Role -Metadata $metadata -Verified $installed
}

function Assert-ProvisioningCommand {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Role,
        [Parameter(Mandatory = $true)]
        [string]$Name,
        [Parameter(Mandatory = $true)]
        [string[]]$VersionArguments,
        [Parameter(Mandatory = $true)]
        [string]$ExpectedPattern
    )

    $command = Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $command) {
        throw "$Role command is not available on PATH: $Name"
    }
    $output = Invoke-ProvisioningNative -Role "$Role version check" -FilePath $command.Source -ArgumentList $VersionArguments
    $diagnostic = ($output -join [Environment]::NewLine).Trim()
    $matchText = $diagnostic -replace "`r`n?", "`n"
    $options = [Text.RegularExpressions.RegexOptions]::IgnoreCase -bor
        [Text.RegularExpressions.RegexOptions]::Multiline
    $match = [regex]::Match($matchText, $ExpectedPattern, $options)
    if (-not $match.Success) {
        $detail = Get-ProvisioningBoundedDiagnosticText -Text $diagnostic -MaximumBytes 1000
        Write-Warning "$Role command succeeded, but its version output was not recognized. Provisioning will continue: $detail"
        if ([string]::IsNullOrWhiteSpace($diagnostic)) {
            return 'version unverified'
        }
        return $diagnostic
    }
    return $match.Value.Trim()
}

function Assert-ProvisioningVulkanDevice {
    $command = Get-Command 'vulkaninfo.exe' -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($null -eq $command) {
        throw 'Vulkan Runtime did not install vulkaninfo.exe on PATH.'
    }
    $result = Invoke-ProvisioningNativeResult -Role 'Vulkan device inspection' `
        -FilePath $command.Source -ArgumentList @('--summary')
    $lines = @(ConvertFrom-ProvisioningNativeOutput -Text ([string]$result.Output))
    if ($result.ExitCode -ne 0) {
        throw "Vulkan device inspection failed with exit code $($result.ExitCode)."
    }
    $deviceNames = @($lines | ForEach-Object {
            if ([string]$_ -match '^\s*deviceName\s*=\s*(?<name>.+?)\s*$') {
                [string]$Matches['name']
            }
        } | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | Sort-Object -Unique)
    if ($deviceNames.Count -eq 0) {
        throw 'Vulkan Runtime did not expose a physical device.'
    }
    return $deviceNames
}

function Initialize-ProvisioningGitShell {
    Wait-ProvisioningCommandAvailable -Role 'Git' -Name 'git.exe' | Out-Null
    $gitVersion = Assert-ProvisioningCommand -Role 'Git' -Name 'git.exe' `
        -VersionArguments @('--version') -ExpectedPattern '^git version '
    $gitCommand = (Get-Command 'git.exe' -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    $gitCommandDirectory = Split-Path -Parent $gitCommand
    $gitCommandDirectoryName = Split-Path -Leaf $gitCommandDirectory
    if ($gitCommandDirectoryName -notin @('cmd', 'bin')) {
        throw "Git resolved from an unsupported command directory: $gitCommandDirectory"
    }
    $gitRoot = Split-Path -Parent $gitCommandDirectory
    $gitShellDirectory = Join-Path $gitRoot 'bin'
    $gitShell = Join-Path $gitShellDirectory 'sh.exe'
    if (-not (Test-Path -LiteralPath $gitShell -PathType Leaf) -or
        ((Get-Item -LiteralPath $gitShell -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Git for Windows shell is missing or unsafe: $gitShell"
    }
    Add-ProvisioningMachinePath -Directory $gitShellDirectory
    $resolvedGitShell = Wait-ProvisioningCommandAvailable -Role 'Git for Windows shell' -Name 'sh.exe'
    if ([IO.Path]::GetFullPath($resolvedGitShell) -ine [IO.Path]::GetFullPath($gitShell)) {
        throw "Git for Windows shell resolved from an unexpected path: $resolvedGitShell"
    }
    $gitShellVersion = Assert-ProvisioningCommand -Role 'Git for Windows shell' -Name 'sh.exe' `
        -VersionArguments @('--version') -ExpectedPattern '^GNU bash, version \d+\.\d+\.\d+\(\d+\)-release '
    Write-Output "Git for Windows shell ready: $gitShellVersion"
    Write-Output "Git ready: $gitVersion"
}

function Set-ProvisioningOpenSSHDefaultShell {
    param([Parameter(Mandatory = $true)][string]$Executable)
    if (-not [IO.Path]::IsPathRooted($Executable)) { throw 'OpenSSH default shell must use an absolute executable path.' }
    Assert-ProvisioningPathAncestors (Split-Path -Parent $Executable)
    if (-not (Test-Path -LiteralPath $Executable -PathType Leaf)) { throw 'OpenSSH default shell executable is missing.' }
    $item = Get-Item -LiteralPath $Executable -Force
    $powerShellAlias = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\pwsh.exe'
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -and
        -not [string]::Equals($Executable, $powerShellAlias, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'OpenSSH default shell is an unexpected reparse point.'
    }
    New-Item -Path 'HKLM:\SOFTWARE\OpenSSH' -Force | Out-Null
    New-ItemProperty -Path 'HKLM:\SOFTWARE\OpenSSH' -Name DefaultShell -Value $Executable -PropertyType String -Force | Out-Null
    $configured = [string](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\OpenSSH').DefaultShell
    if (-not [string]::Equals($configured, $Executable, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'OpenSSH default shell verification failed.'
    }
}

function Get-ProvisioningPowerShell7Installation {
    param([Parameter(Mandatory=$true)][object]$Identity)
    $packages = @(Get-AppxPackage -Name ([string]$Identity.Name) -ErrorAction Stop)
    if ($packages.Count -ne 1) {
        throw "Expected one registered stable PowerShell 7 package, found $($packages.Count)."
    }
    $package = $packages[0]
    $packageVersion = [string]$package.Version
    if ([string]$package.Name -cne [string]$Identity.Name -or
        [string]$package.Architecture -cne 'X64' -or
        [string]$package.Publisher -cne 'CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US') {
        throw "PowerShell 7 package identity is unexpected: name=$($package.Name) version=$packageVersion architecture=$($package.Architecture)"
    }
    $version = $null
    if ([Version]::TryParse($packageVersion, [ref]$version)) {
        $displayVersion = "$($version.Major).$($version.Minor).$($version.Build)"
    } else {
        $displayVersion = 'unverified'
        Write-Warning "PowerShell 7 package version is not recognized: $packageVersion. Provisioning will continue with the registered Microsoft package."
    }
    $executable = Join-Path ([string]$package.InstallLocation) 'pwsh.exe'
    if (-not (Test-Path -LiteralPath $executable -PathType Leaf)) {
        throw "PowerShell 7 package is missing pwsh.exe: $executable"
    }
    $file = Get-Item -LiteralPath $executable -Force
    if (($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "PowerShell 7 executable is a reparse point: $executable"
    }
    if ($null -ne $version -and
        (-not ([string]$file.VersionInfo.FileVersion).StartsWith($displayVersion + '.', [StringComparison]::Ordinal) -or
        -not ([string]$file.VersionInfo.ProductVersion).StartsWith($displayVersion + ' ', [StringComparison]::Ordinal))) {
        Write-Warning "PowerShell 7 executable metadata does not match package version $packageVersion. Provisioning will continue with the signed executable."
    }
    $signature = Get-AuthenticodeSignature -LiteralPath $executable
    if ($signature.Status -ne [System.Management.Automation.SignatureStatus]::Valid -or
        $null -eq $signature.SignerCertificate -or
        $signature.SignerCertificate.Subject -notmatch '(^|,\s*)O=Microsoft Corporation(,|$)') {
        throw "PowerShell 7 executable signature is invalid: $($signature.Status)"
    }
    # The registered alias activates MSIX correctly under sshd; starting its
    # physical image directly can fail before process creation.
    $alias = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\pwsh.exe'
    Assert-ProvisioningPathAncestors (Split-Path -Parent $alias)
    if (-not (Test-Path -LiteralPath $alias -PathType Leaf)) { throw 'Registered PowerShell application alias is missing.' }
    return [pscustomobject]@{
        PackageVersion = $packageVersion
        DisplayVersion = $displayVersion
        Executable = $alias
    }
}

function Ensure-ProvisioningRegistryKey {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Path)

    if (Test-Path -LiteralPath $Path) { return }
    $parent = Split-Path -Path $Path -Parent
    if ([string]::IsNullOrWhiteSpace($parent) -or $parent -eq $Path) {
        throw "Cannot resolve registry parent for: $Path"
    }
    if (-not (Test-Path -LiteralPath $parent)) {
        Ensure-ProvisioningRegistryKey -Path $parent
    }
    try {
        New-Item -Path $Path -ErrorAction Stop | Out-Null
    } catch {
        if (-not (Test-Path -LiteralPath $Path)) { throw }
    }
    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Registry key creation did not materialize: $Path"
    }
}

function Set-ProvisioningRegistryValue {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Name,
        [Parameter(Mandatory = $true)]
        [object]$Value,
        [Parameter(Mandatory = $true)]
        [ValidateSet('DWord', 'String')]
        [string]$PropertyType
    )

    Ensure-ProvisioningRegistryKey -Path $Path
    $displayName = $Name
    if ([string]::IsNullOrEmpty($displayName)) { $displayName = '(Default)' }
    if ($Path.StartsWith('HKCU:\', [StringComparison]::OrdinalIgnoreCase)) {
        $baseKey = [Microsoft.Win32.Registry]::CurrentUser
    } elseif ($Path.StartsWith('HKLM:\', [StringComparison]::OrdinalIgnoreCase)) {
        $baseKey = [Microsoft.Win32.Registry]::LocalMachine
    } else {
        throw "Unsupported registry hive for typed value: $Path"
    }
    $registryKey = $baseKey.OpenSubKey($Path.Substring(6), $true)
    if ($null -eq $registryKey) {
        throw "Registry key could not be opened for typed value: $Path"
    }
    $operation = 'inspection'
    try {
        $matches = $false
        if (@($registryKey.GetValueNames()) -contains $Name) {
            $currentKind = [string]$registryKey.GetValueKind($Name)
            $currentValue = $registryKey.GetValue(
                $Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            if ($currentKind -ceq $PropertyType) {
                if ($PropertyType -eq 'String') {
                    $matches = [string]$currentValue -ceq [string]$Value
                } else {
                    $matches = [int]$currentValue -eq [int]$Value
                }
            }
        }
        if ($matches) {
            return $false
        }
        $operation = 'write'
        if ($PropertyType -eq 'String') {
            $registryKey.SetValue($Name, [string]$Value, [Microsoft.Win32.RegistryValueKind]::String)
        } else {
            $registryKey.SetValue($Name, [int]$Value, [Microsoft.Win32.RegistryValueKind]::DWord)
        }
        $operation = 'read-back'
        $verifiedKind = [string]$registryKey.GetValueKind($Name)
        $verifiedValue = $registryKey.GetValue(
            $Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        if ($verifiedKind -cne $PropertyType -or
            ($PropertyType -eq 'String' -and [string]$verifiedValue -cne [string]$Value) -or
            ($PropertyType -eq 'DWord' -and [int]$verifiedValue -ne [int]$Value)) {
            throw "Registry value verification failed: $Path::$displayName"
        }
        return $true
    } catch {
        throw "Registry value $operation failed: $Path::$displayName`: $($_.Exception.Message)"
    } finally {
        $registryKey.Dispose()
    }
}

function Restart-ProvisioningExplorerShell {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Role
    )

    $initialExplorerProcesses = @(Get-Process -Name explorer -ErrorAction SilentlyContinue)
    if ($initialExplorerProcesses.Count -eq 0) {
        throw "Explorer shell was not running before the required $Role restart."
    }
    $explorerSessionIDs = @($initialExplorerProcesses | ForEach-Object { [int]$_.SessionId } | Sort-Object -Unique)
    if ($explorerSessionIDs.Count -ne 1) {
        throw "Explorer shell spans unexpected sessions before the required $Role restart: $($explorerSessionIDs -join ', ')"
    }
    $currentSessionID = [int](Get-Process -Id $PID).SessionId
    $explorerSessionID = [int]$explorerSessionIDs[0]
    if ($currentSessionID -ne $explorerSessionID) {
        $stoppedExplorerProcessIDs = @($initialExplorerProcesses | ForEach-Object { [int]$_.Id })
        $statusDirectory = [string]$env:HERDR_SANDBOX_STATUS_DIRECTORY
        if ([string]::IsNullOrWhiteSpace($statusDirectory) -or -not [IO.Path]::IsPathRooted($statusDirectory) -or
            -not (Test-Path -LiteralPath $statusDirectory -PathType Container) -or
            ((Get-Item -LiteralPath $statusDirectory -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Explorer restart status directory is unavailable or unsafe: $statusDirectory"
        }
        $restartID = [string]$env:HERDR_SANDBOX_EXPLORER_RESTART_ID
        $taskName = [string]$env:HERDR_SANDBOX_EXPLORER_RESTART_TASK_NAME
        if ($restartID -notmatch '^[0-9]{8}-[0-9]{6}-[0-9a-f]{8}$' -or
            $taskName -cne ('HerdrSandbox-ExplorerRestart-' + $restartID)) {
            throw 'Explorer restart identity is invalid.'
        }
        $restartStatusPath = Join-Path $statusDirectory ('explorer-restart-' + $restartID + '.json')
        $alreadyPrepared = [string]$env:HERDR_SANDBOX_EXPLORER_RESTART_PREPARED -ceq '1'
        if (Test-Path -LiteralPath $restartStatusPath) {
            $existingStatus = Get-Item -LiteralPath $restartStatusPath -Force
            if (($existingStatus.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or
                $existingStatus.PSIsContainer -or $existingStatus.Length -le 0 -or $existingStatus.Length -gt 65536) {
                throw "Prior Explorer restart status is unsafe: $restartStatusPath"
            }
            if ($alreadyPrepared) {
                $prepared = [IO.File]::ReadAllText($restartStatusPath) | ConvertFrom-Json
                if ([int]$prepared.schemaVersion -ne 1 -or [string]$prepared.restartId -cne $restartID -or
                    [string]$prepared.taskName -cne $taskName -or [string]$prepared.state -cne 'pending' -or
                    [int]$prepared.sessionId -ne $explorerSessionID) { throw 'Prepared Explorer restart identity changed.' }
                Write-Host "Explorer restart already prepared; it will include $Role."
                return
            }
            Remove-Item -LiteralPath $restartStatusPath -Force
        }
        if ($alreadyPrepared) { throw 'Prepared Explorer restart status is missing.' }
        $pendingStatusPath = $restartStatusPath + '.' + [Guid]::NewGuid().ToString('N') + '.tmp'
        $pendingStatus = [ordered]@{
            schemaVersion = 1
            restartId = $restartID
            taskName = $taskName
            state = 'pending'
            sessionId = $explorerSessionID
            stoppedPids = @($stoppedExplorerProcessIDs)
            startedPids = @()
            message = ''
        } | ConvertTo-Json -Compress
        [IO.File]::WriteAllText($pendingStatusPath, $pendingStatus, (New-Object Text.UTF8Encoding($false)))
        [IO.File]::Move($pendingStatusPath, $restartStatusPath)
        $taskService = New-Object -ComObject 'Schedule.Service'
        $taskService.Connect()
        $taskRoot = $taskService.GetFolder('\')
        $registeredTask = $null
        try {
            $restartScript = @'
$ErrorActionPreference = 'Stop'
function Publish-ExplorerRestartStatus {
    param(
        [Parameter(Mandatory = $true)][string]$State,
        [Parameter(Mandatory = $true)][int]$SessionID,
        [int[]]$StoppedPIDs = @(),
        [int[]]$StartedPIDs = @(),
        [string]$Message = ''
    )
    $record = [ordered]@{
        schemaVersion = 1
        restartId = '__RESTART_ID__'
        taskName = '__TASK_NAME__'
        state = $State
        sessionId = $SessionID
        stoppedPids = @($StoppedPIDs | Sort-Object -Unique)
        startedPids = @($StartedPIDs | Sort-Object -Unique)
        message = $Message
    } | ConvertTo-Json -Compress
    $temporaryPath = '__STATUS_PATH__.' + [Guid]::NewGuid().ToString('N') + '.tmp'
    $backupPath = '__STATUS_PATH__.' + [Guid]::NewGuid().ToString('N') + '.bak'
    try {
        [IO.File]::WriteAllText($temporaryPath, $record, (New-Object Text.UTF8Encoding($false)))
        if (Test-Path -LiteralPath '__STATUS_PATH__' -PathType Leaf) {
            [IO.File]::Replace($temporaryPath, '__STATUS_PATH__', $backupPath, $true)
        } else {
            [IO.File]::Move($temporaryPath, '__STATUS_PATH__')
        }
    } finally {
        foreach ($path in @($temporaryPath, $backupPath)) {
            if (Test-Path -LiteralPath $path) { [IO.File]::Delete($path) }
        }
    }
}

$sessionID = [int](Get-Process -Id $PID).SessionId
$expectedSessionID = __SESSION_ID__
$stoppedExplorerProcessIDs = @()
$newExplorerProcesses = @()
try {
    if ($sessionID -ne $expectedSessionID) {
        throw "Explorer restart task ran in session $sessionID instead of $expectedSessionID."
    }
    $configuredShell = [string](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' `
        -Name 'Shell' -ErrorAction Stop).Shell
    if ($configuredShell -ine 'explorer.exe') {
        throw "Winlogon shell is not explorer.exe: $configuredShell"
    }
    $explorerProcesses = @(Get-Process -Name explorer -ErrorAction SilentlyContinue |
        Where-Object { [int]$_.SessionId -eq $sessionID })
    $stoppedExplorerProcessIDs = @($explorerProcesses | ForEach-Object { [int]$_.Id })
    if ($stoppedExplorerProcessIDs.Count -eq 0) {
        throw "Interactive Explorer is not running in session $sessionID."
    }
    $explorerProcesses | Stop-Process -Force -ErrorAction Stop
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class HerdrSandboxShellWindow {
    [DllImport("user32.dll")]
    public static extern IntPtr GetShellWindow();
    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr window, out uint processID);
}
"@
    $expectedExplorerPath = Join-Path $env:WINDIR 'explorer.exe'
    $startDeadline = [DateTime]::UtcNow.AddSeconds(30)
    do {
        $newExplorerProcesses = @(Get-Process -Name explorer -ErrorAction SilentlyContinue |
            Where-Object { [int]$_.SessionId -eq $sessionID -and $stoppedExplorerProcessIDs -notcontains [int]$_.Id })
        $shellWindow = [HerdrSandboxShellWindow]::GetShellWindow()
        $shellProcessID = [uint32]0
        if ($shellWindow -ne [IntPtr]::Zero) {
            $null = [HerdrSandboxShellWindow]::GetWindowThreadProcessId($shellWindow, [ref]$shellProcessID)
        }
        $shellProcess = Get-Process -Id ([int]$shellProcessID) -ErrorAction SilentlyContinue
        $shellMatches = $null -ne $shellProcess -and $newExplorerProcesses.Id -contains [int]$shellProcess.Id -and
            [int]$shellProcess.SessionId -eq $sessionID -and [string]$shellProcess.Path -ieq $expectedExplorerPath
        if ($shellMatches) { break }
        if ([DateTime]::UtcNow -ge $startDeadline) {
            throw "Winlogon replacement did not become the registered interactive Explorer shell within 30 seconds: PID=$shellProcessID"
        }
        Start-Sleep -Milliseconds 250
    } while ($true)
    $cleanupService = New-Object -ComObject 'Schedule.Service'
    $cleanupService.Connect()
    $cleanupService.GetFolder('\').DeleteTask('__TASK_NAME__', 0)
    Publish-ExplorerRestartStatus -State 'succeeded' -SessionID $sessionID `
        -StoppedPIDs $stoppedExplorerProcessIDs -StartedPIDs @($newExplorerProcesses | ForEach-Object { [int]$_.Id })
} catch {
    $message = [string]$_.Exception.Message
    try {
        $cleanupService = New-Object -ComObject 'Schedule.Service'
        $cleanupService.Connect()
        $cleanupService.GetFolder('\').DeleteTask('__TASK_NAME__', 0)
    } catch {
        $message += '; task cleanup failed: ' + [string]$_.Exception.Message
    }
    if ($message.Length -gt 4096) { $message = $message.Substring(0, 4096) }
    try {
        Publish-ExplorerRestartStatus -State 'failed' -SessionID $expectedSessionID `
            -StoppedPIDs $stoppedExplorerProcessIDs -StartedPIDs @($newExplorerProcesses | ForEach-Object { [int]$_.Id }) -Message $message
    } catch { }
    exit 1
}
'@
            $restartScript = $restartScript.Replace('__RESTART_ID__', $restartID).
                Replace('__STATUS_PATH__', $restartStatusPath.Replace("'", "''")).
                Replace('__TASK_NAME__', $taskName.Replace("'", "''")).
                Replace('__SESSION_ID__', [string]$explorerSessionID)
            $restartCommand = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($restartScript))
            $definition = $taskService.NewTask(0)
            $definition.RegistrationInfo.Description = "One-shot Explorer restart after $Role"
            $definition.Settings.Enabled = $true
            $definition.Settings.Hidden = $true
            $definition.Settings.AllowDemandStart = $true
            $definition.Settings.ExecutionTimeLimit = 'PT2M'
            $definition.Principal.UserId = [Security.Principal.WindowsIdentity]::GetCurrent().Name
            $definition.Principal.LogonType = 3
            $definition.Principal.RunLevel = 1
            $action = $definition.Actions.Create(0)
            $action.Path = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
            $action.Arguments = "-NoLogo -NoProfile -NonInteractive -WindowStyle Hidden -EncodedCommand $restartCommand"
            $registeredTask = $taskRoot.RegisterTaskDefinition($taskName, $definition, 2, $null, $null, 3, $null)
            # The host starts the task only after the provisioning command returns.
            foreach ($comObject in @($registeredTask, $action, $definition, $taskRoot, $taskService)) {
                if ($null -ne $comObject) {
                    [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($comObject)
                }
            }
            $registeredTask = $null
            $taskRoot = $null
            $taskService = $null
            $env:HERDR_SANDBOX_EXPLORER_RESTART_PREPARED = '1'
            Write-Host "Explorer shell restart prepared in interactive session $explorerSessionID; activation follows completed provisioning."
            return
        } catch {
            $preparationError = $_.Exception
            $cleanupErrors = @()
            if ($null -ne $registeredTask) {
                try { $taskRoot.DeleteTask($taskName, 0) } catch { $cleanupErrors += [string]$_.Exception.Message }
            }
            if ($cleanupErrors.Count -eq 0) {
                if (Test-Path -LiteralPath $restartStatusPath) {
                    Remove-Item -LiteralPath $restartStatusPath -Force
                }
                throw $preparationError
            }
            throw "Explorer restart preparation failed: $($preparationError.Message); task cleanup also failed: $($cleanupErrors -join '; ')"
        }
    }

    $configuredShell = [string](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' `
        -Name 'Shell' -ErrorAction Stop).Shell
    if ($configuredShell -ine 'explorer.exe') { throw "Winlogon shell is not explorer.exe: $configuredShell" }
    if ($null -eq ('HerdrSandboxShellWindow' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class HerdrSandboxShellWindow {
    [DllImport("user32.dll")]
    public static extern IntPtr GetShellWindow();
    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr window, out uint processID);
}
'@
    }
    $expectedExplorerPath = Join-Path $env:WINDIR 'explorer.exe'
    $shellWindow = [HerdrSandboxShellWindow]::GetShellWindow()
    $shellProcessID = [uint32]0
    if ($shellWindow -ne [IntPtr]::Zero) {
        $null = [HerdrSandboxShellWindow]::GetWindowThreadProcessId($shellWindow, [ref]$shellProcessID)
    }
    $shellProcess = Get-Process -Id ([int]$shellProcessID) -ErrorAction SilentlyContinue
    if ($null -eq $shellProcess -or $initialExplorerProcesses.Id -notcontains [int]$shellProcess.Id -or
        [int]$shellProcess.SessionId -ne $explorerSessionID -or [string]$shellProcess.Path -ine $expectedExplorerPath) {
        throw 'The registered interactive Explorer shell does not match the observed process set.'
    }
    Write-Host "Restarting the registered Explorer shell after $Role..."
    $stoppedExplorerProcessIDs = @($initialExplorerProcesses.Id)
    # Winlogon owns the desktop lifetime. A directly launched replacement would
    # inherit the provisioning Job Object and be killed when provisioning exits.
    $initialExplorerProcesses | Stop-Process -Force -ErrorAction Stop
    $explorerStartDeadline = [DateTime]::UtcNow.AddSeconds(30)
    do {
        $shellWindow = [HerdrSandboxShellWindow]::GetShellWindow()
        $shellProcessID = [uint32]0
        if ($shellWindow -ne [IntPtr]::Zero) {
            $null = [HerdrSandboxShellWindow]::GetWindowThreadProcessId($shellWindow, [ref]$shellProcessID)
        }
        $shellProcess = Get-Process -Id ([int]$shellProcessID) -ErrorAction SilentlyContinue
        if ($null -ne $shellProcess -and $stoppedExplorerProcessIDs -notcontains [int]$shellProcess.Id -and
            [int]$shellProcess.SessionId -eq $explorerSessionID -and [string]$shellProcess.Path -ieq $expectedExplorerPath) { break }
        if ([DateTime]::UtcNow -ge $explorerStartDeadline) {
            throw 'Winlogon did not restore the registered interactive Explorer shell within 30 seconds.'
        }
        Start-Sleep -Milliseconds 250
    } while ($true)
    Write-Host "Explorer shell restarted: $($stoppedExplorerProcessIDs -join ', ') -> $($shellProcess.Id)"
}

function Ensure-ProvisioningStartShortcut {
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('AudioGridder Server', 'File Pilot', 'REAPER', 'TradingView', 'Playwright browser access', 'Apify access')]
        [string]$DisplayName,
        [Parameter(Mandatory = $true)]
        [string]$Executable,
        [string]$ShortcutArguments = '',
        [string]$IconLocation = ''
    )

    if (-not [IO.Path]::IsPathRooted($Executable) -or
        -not (Test-Path -LiteralPath $Executable -PathType Leaf)) {
        throw "$DisplayName executable is missing: $Executable"
    }
    $Executable = [IO.Path]::GetFullPath($Executable)
    $executableInfo = Get-Item -LiteralPath $Executable -Force
    if (($executableInfo.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "$DisplayName executable is a reparse point: $Executable"
    }
    $shortcutDirectory = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'
    New-Item -ItemType Directory -Path $shortcutDirectory -Force | Out-Null
    $shortcutDirectoryInfo = Get-Item -LiteralPath $shortcutDirectory -Force
    if (($shortcutDirectoryInfo.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "$DisplayName Start shortcut directory is a reparse point: $shortcutDirectory"
    }
    $shortcutPath = Join-Path $shortcutDirectory ($DisplayName + '.lnk')
    $workingDirectory = Split-Path -Parent $Executable
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($shortcutPath)
    $matches = (Test-Path -LiteralPath $shortcutPath -PathType Leaf) -and
        [string]$shortcut.TargetPath -ieq $Executable -and
        [string]$shortcut.WorkingDirectory -ieq $workingDirectory -and
        [string]$shortcut.Arguments -ceq $ShortcutArguments -and
        ([string]::IsNullOrWhiteSpace($IconLocation) -or [string]$shortcut.IconLocation -ieq $IconLocation)
    if (-not $matches) {
        $shortcut.TargetPath = $Executable
        $shortcut.WorkingDirectory = $workingDirectory
        $shortcut.Arguments = $ShortcutArguments
        $shortcut.Description = $DisplayName
        if (-not [string]::IsNullOrWhiteSpace($IconLocation)) { $shortcut.IconLocation = $IconLocation }
        $shortcut.Save()
    }
    $shortcutInfo = Get-Item -LiteralPath $shortcutPath -Force
    $verifiedShortcut = $shell.CreateShortcut($shortcutPath)
    if (($shortcutInfo.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or
        [string]$verifiedShortcut.TargetPath -ine $Executable -or
        [string]$verifiedShortcut.WorkingDirectory -ine $workingDirectory -or
        [string]$verifiedShortcut.Arguments -cne $ShortcutArguments -or
        (-not [string]::IsNullOrWhiteSpace($IconLocation) -and [string]$verifiedShortcut.IconLocation -ine $IconLocation)) {
        throw "$DisplayName Start shortcut read-back did not match the installed executable and arguments."
    }
    Write-Host "$DisplayName Start shortcut ready: $shortcutPath"
}

function Ensure-ProvisioningFilePilotStartShortcut {
    $filePilotExecutable = [string](Get-Command 'FPilot.exe' -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    Ensure-ProvisioningStartShortcut -DisplayName 'File Pilot' -Executable $filePilotExecutable
}

function Install-ProvisioningAccessShortcut {
    param(
        [ValidateSet('playwright-access', 'apify-access')][string]$Name,
        [ValidateSet('Playwright browser access', 'Apify access')][string]$DisplayName
    )
    $source = Join-Path $PSScriptRoot ($Name + '.ps1')
    $installationRoot = Get-ProvisioningPath
    $toolsRoot = Join-Path $installationRoot 'tools'
    $directory = Join-Path $toolsRoot $Name
    $destination = Join-Path $directory ($Name + '.ps1')
    if (-not (Test-Path -LiteralPath $source -PathType Leaf) -or
        ((Get-Item -LiteralPath $source -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "$DisplayName script is missing or unsafe."
    }
    foreach ($path in @($installationRoot, $toolsRoot, $directory, $destination)) {
        if ((Test-Path -LiteralPath $path) -and
            ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "$DisplayName path is unsafe: $path"
        }
    }
    if ((Test-Path -LiteralPath $destination) -and -not (Test-Path -LiteralPath $destination -PathType Leaf)) {
        throw "$DisplayName destination is not a regular file."
    }
    New-Item -ItemType Directory -Path $directory -Force | Out-Null
    $sourceBytes = [Convert]::ToBase64String([IO.File]::ReadAllBytes($source))
    if (-not (Test-Path -LiteralPath $destination -PathType Leaf) -or
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($destination)) -cne $sourceBytes) {
        Copy-Item -LiteralPath $source -Destination $destination -Force
    }
    if ([Convert]::ToBase64String([IO.File]::ReadAllBytes($destination)) -cne $sourceBytes) {
        throw "$DisplayName script verification failed."
    }
    $powerShell = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $accessArguments = '-NoLogo -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -STA -File "' + $destination + '" -ShowDialog'
    if ((Test-ProvisioningWorkstation) -and $Name -ceq 'playwright-access') { $accessArguments += ' -UserScope' }
    Ensure-ProvisioningStartShortcut -DisplayName $DisplayName -Executable $powerShell `
        -ShortcutArguments $accessArguments `
        -IconLocation ((Join-Path $env:WINDIR 'System32\shell32.dll') + ',44')
}

function Ensure-ProvisioningTaskbarPins {
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('stable', 'preview')]
        [string]$Edition,
        [string]$TerminalPackageFamily = ''
    )

    $pinElements = New-Object 'System.Collections.Generic.List[string]'
    $pinNames = New-Object 'System.Collections.Generic.List[string]'
    $edgeStartApps = @(Get-StartApps -ErrorAction Stop |
        Where-Object { [string]$_.AppID -ceq 'MSEdge' })
    if ($edgeStartApps.Count -ne 1) {
        throw "Microsoft Edge desktop application ID resolved to $($edgeStartApps.Count) Start applications: MSEdge"
    }
    $pinElements.Add('<taskbar:DesktopApp DesktopApplicationID="MSEdge" />') | Out-Null
    $pinNames.Add('Microsoft Edge') | Out-Null
    foreach ($accessName in @('Playwright browser access', 'Apify access')) {
        $accessShortcut = Join-Path $env:APPDATA ('Microsoft\Windows\Start Menu\Programs\' + $accessName + '.lnk')
        if (-not (Test-Path -LiteralPath $accessShortcut -PathType Leaf)) { continue }
        if (((Get-Item -LiteralPath $accessShortcut -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "$accessName taskbar shortcut is unsafe: $accessShortcut"
        }
        $pinElements.Add('<taskbar:DesktopApp DesktopApplicationLinkPath="%APPDATA%\Microsoft\Windows\Start Menu\Programs\' + $accessName + '.lnk" />') | Out-Null
        $pinNames.Add($accessName) | Out-Null
    }
    $explorerStartApps = @(Get-StartApps -ErrorAction Stop |
        Where-Object { [string]$_.AppID -ceq 'Microsoft.Windows.Explorer' })
    if ($explorerStartApps.Count -ne 1) {
        throw "File Explorer desktop application ID resolved to $($explorerStartApps.Count) Start applications: Microsoft.Windows.Explorer"
    }
    $pinElements.Add('<taskbar:DesktopApp DesktopApplicationID="Microsoft.Windows.Explorer" />') | Out-Null
    $pinNames.Add('File Explorer') | Out-Null
    if (Test-ProvisioningPackageEnabled -Id 'Voidstar.FilePilot') {
        $filePilotShortcut = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\File Pilot.lnk'
        if (-not (Test-Path -LiteralPath $filePilotShortcut -PathType Leaf) -or
            ((Get-Item -LiteralPath $filePilotShortcut -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "File Pilot taskbar shortcut is missing or unsafe: $filePilotShortcut"
        }
        $pinElements.Add('<taskbar:DesktopApp DesktopApplicationLinkPath="%APPDATA%\Microsoft\Windows\Start Menu\Programs\File Pilot.lnk" />') | Out-Null
        $pinNames.Add('File Pilot') | Out-Null
    }
    $tradingViewShortcut = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\TradingView.lnk'
    if (Test-Path -LiteralPath $tradingViewShortcut -PathType Leaf) {
        if (((Get-Item -LiteralPath $tradingViewShortcut -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "TradingView taskbar shortcut is unsafe: $tradingViewShortcut"
        }
        $pinElements.Add('<taskbar:DesktopApp DesktopApplicationLinkPath="%APPDATA%\Microsoft\Windows\Start Menu\Programs\TradingView.lnk" />') | Out-Null
        $pinNames.Add('TradingView') | Out-Null
    }
    $terminalPackageID = [string]$provisioningPackagePlan.TerminalID
    if (Test-ProvisioningPackageEnabled -Id $terminalPackageID) {
        if ([string]::IsNullOrWhiteSpace($TerminalPackageFamily)) {
            throw "Windows Terminal $Edition taskbar pin requires its package family."
        }
        $terminalAUMID = $TerminalPackageFamily + '!App'
        $terminalStartApps = @(Get-StartApps -ErrorAction Stop |
            Where-Object { [string]$_.AppID -ceq $terminalAUMID })
        if ($terminalStartApps.Count -ne 1) {
            throw "Windows Terminal $Edition AUMID resolved to $($terminalStartApps.Count) Start applications: $terminalAUMID"
        }
        $pinElements.Add('<taskbar:UWA AppUserModelID="' + $terminalAUMID + '" />') | Out-Null
        $pinNames.Add("Windows Terminal $Edition") | Out-Null
    }
    if (Test-ProvisioningPackageEnabled -Id 'WinDirStat.WinDirStat') {
        $winDirStatStartApps = @(Get-StartApps -ErrorAction Stop |
            Where-Object { [string]$_.AppID -ceq 'WinDirStat' })
        if ($winDirStatStartApps.Count -ne 1) {
            throw "WinDirStat desktop application ID resolved to $($winDirStatStartApps.Count) Start applications."
        }
        $pinElements.Add('<taskbar:DesktopApp DesktopApplicationID="WinDirStat" />') | Out-Null
        $pinNames.Add('WinDirStat') | Out-Null
    }
    if ($pinElements.Count -eq 0) {
        Write-Host 'No selected taskbar applications; taskbar policy skipped.'
        return
    }
    $layout = '<?xml version="1.0" encoding="utf-8"?>' +
        '<LayoutModificationTemplate xmlns="http://schemas.microsoft.com/Start/2014/LayoutModification" ' +
        'xmlns:defaultlayout="http://schemas.microsoft.com/Start/2014/FullDefaultLayout" ' +
        'xmlns:start="http://schemas.microsoft.com/Start/2014/StartLayout" ' +
        'xmlns:taskbar="http://schemas.microsoft.com/Start/2014/TaskbarLayout" Version="1">' +
        '<CustomTaskbarLayoutCollection PinListPlacement="Replace"><defaultlayout:TaskbarLayout><taskbar:TaskbarPinList>' +
        ($pinElements -join '') +
        '</taskbar:TaskbarPinList></defaultlayout:TaskbarLayout></CustomTaskbarLayoutCollection>' +
        '</LayoutModificationTemplate>'
    try {
        [xml]$layoutDocument = $layout
    } catch {
        throw "Taskbar layout XML is invalid: $($_.Exception.Message)"
    }
    if ($layoutDocument.DocumentElement.LocalName -cne 'LayoutModificationTemplate') {
        throw 'Taskbar layout root is invalid.'
    }

    $namespace = 'root\cimv2\mdm\dmmap'
    $className = 'MDM_Policy_User_Config01_Start02'
    $parentID = './Vendor/MSFT/Policy/Config'
    $instanceID = 'Start'
    $instances = @(Get-CimInstance -Namespace $namespace -ClassName $className -ErrorAction Stop |
        Where-Object { [string]$_.ParentID -ceq $parentID -and [string]$_.InstanceID -ceq $instanceID })
    if ($instances.Count -gt 1) {
        throw "Taskbar policy resolved to $($instances.Count) matching instances."
    }
    if ($instances.Count -eq 1 -and [string]$instances[0].StartLayout -ceq $layout) {
        Write-Host "Taskbar pins already match: $($pinNames -join ', ')"
        return
    }

    $encodedLayout = [Net.WebUtility]::HtmlEncode($layout)
    if ($instances.Count -eq 0) {
        New-CimInstance -Namespace $namespace -ClassName $className -Property @{
            ParentID = $parentID
            InstanceID = $instanceID
            StartLayout = $encodedLayout
        } -ErrorAction Stop | Out-Null
    } else {
        Set-CimInstance -CimInstance $instances[0] -Property @{ StartLayout = $encodedLayout } `
            -ErrorAction Stop | Out-Null
    }
    $verifiedInstances = @(Get-CimInstance -Namespace $namespace -ClassName $className -ErrorAction Stop |
        Where-Object { [string]$_.ParentID -ceq $parentID -and [string]$_.InstanceID -ceq $instanceID })
    if ($verifiedInstances.Count -ne 1 -or [string]$verifiedInstances[0].StartLayout -cne $layout) {
        throw 'Taskbar policy read-back did not match the canonical decoded layout.'
    }
    Restart-ProvisioningExplorerShell -Role 'taskbar policy change'
    Write-Host "Taskbar pins applied: $($pinNames -join ', ')"
}

function Set-ProvisioningDesktopUsability {
    param([switch]$PreserveWindowsProtections)

    # Shared desktop-only allowlist. Never include audio, security, updates,
    # services or blanket capability-consent policies in this workstation path.
    $groups = @(
        [ordered]@{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Values = [ordered]@{
            RotatingLockScreenEnabled = 0; RotatingLockScreenOverlayEnabled = 0; SilentInstalledAppsEnabled = 0
            SoftLandingEnabled = 0; 'SubscribedContent-338387Enabled' = 0; 'SubscribedContent-338388Enabled' = 0
            'SubscribedContent-338389Enabled' = 0; 'SubscribedContent-338393Enabled' = 0
            'SubscribedContent-353694Enabled' = 0; 'SubscribedContent-353696Enabled' = 0
            'SubscribedContent-353698Enabled' = 0; SystemPaneSuggestionsEnabled = 0
        } },
        [ordered]@{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Privacy'; Values = [ordered]@{
            TailoredExperiencesWithDiagnosticDataEnabled = 0
        } },
        [ordered]@{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement'; Values = [ordered]@{
            ScoobeSystemSettingEnabled = 0
        } },
        [ordered]@{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer'; Values = [ordered]@{
            ShowFrequent = 0
        } },
        [ordered]@{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Values = [ordered]@{
            Hidden = 1; HideFileExt = 0; HideMergeConflicts = 0; LaunchTo = 1
            NavPaneExpandToCurrentFolder = 1; NavPaneShowAllFolders = 1; ShowEncryptCompressedColor = 1
            ShowSuperHidden = 1; ShowSyncProviderNotifications = 0; ShowTaskViewButton = 0
            Start_TrackDocs = 0; Start_TrackProgs = 0
        } },
        [ordered]@{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced\People'; Values = [ordered]@{
            PeopleBand = 0
        } },
        [ordered]@{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\CabinetState'; Values = [ordered]@{
            FullPath = 1
        } },
        [ordered]@{ Path = 'HKCU:\Software\Policies\Microsoft\Windows\Explorer'; Values = [ordered]@{
            DisableSearchBoxSuggestions = 1
        } },
        [ordered]@{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search'; Values = [ordered]@{
            SearchboxTaskbarMode = 0; TraySearchBoxVisible = 0; TraySearchBoxVisibleOnAnyMonitor = 0
        } },
        [ordered]@{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SearchSettings'; Values = [ordered]@{
            IsAADCloudSearchEnabled = 0; IsMSACloudSearchEnabled = 0
        } },
        [ordered]@{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Windows Search'; Values = [ordered]@{
            CortanaConsent = 0
        } }
    )
    if ($PreserveWindowsProtections) {
        Write-Host 'Widgets and Windows Feeds policies left unchanged by Workstation setup.'
    } else {
        $groups += @(
            [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh'; Values = [ordered]@{
                AllowNewsAndInterests = 0
            } },
            [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Feeds'; Values = [ordered]@{
                EnableFeeds = 0
            } }
        )
    }
    $changed = $false
    foreach ($group in $groups) {
        foreach ($entry in $group.Values.GetEnumerator()) {
            if (Set-ProvisioningRegistryValue -Path $group.Path -Name $entry.Key -Value $entry.Value -PropertyType 'DWord') {
                $changed = $true
            }
        }
    }
    return $changed
}

function Initialize-ProvisioningAudioEndpointType {
    if ($null -ne ('HerdrSandbox.AudioPolicy' -as [type])) { return }

    $source = @'
using System;
using System.Runtime.InteropServices;

namespace HerdrSandbox
{
    [ComImport]
    [Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    internal class MMDeviceEnumeratorComObject
    {
    }

    [ComImport]
    [Guid("A95664D2-9614-4F35-A746-DE8DB63617E6")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IMMDeviceEnumerator
    {
        [PreserveSig] int EnumAudioEndpoints(int dataFlow, uint stateMask, out IntPtr devices);
        [PreserveSig] int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice endpoint);
        [PreserveSig] int GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id, out IMMDevice device);
        [PreserveSig] int RegisterEndpointNotificationCallback(IntPtr client);
        [PreserveSig] int UnregisterEndpointNotificationCallback(IntPtr client);
    }

    [ComImport]
    [Guid("D666063F-1587-4E43-81F1-B948E807363F")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IMMDevice
    {
        [PreserveSig] int Activate(ref Guid interfaceId, uint classContext, IntPtr activationParameters,
            [MarshalAs(UnmanagedType.IUnknown)] out object instance);
        [PreserveSig] int OpenPropertyStore(uint storageAccess, out IntPtr properties);
        [PreserveSig] int GetId(out IntPtr id);
        [PreserveSig] int GetState(out uint state);
    }

    [ComImport]
    [Guid("5CDF2C82-841E-4546-9722-0CF74078229A")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioEndpointVolume
    {
        [PreserveSig] int RegisterControlChangeNotify(IntPtr notify);
        [PreserveSig] int UnregisterControlChangeNotify(IntPtr notify);
        [PreserveSig] int GetChannelCount(out uint channelCount);
        [PreserveSig] int SetMasterVolumeLevel(float levelDB, IntPtr eventContext);
        [PreserveSig] int SetMasterVolumeLevelScalar(float level, IntPtr eventContext);
        [PreserveSig] int GetMasterVolumeLevel(out float levelDB);
        [PreserveSig] int GetMasterVolumeLevelScalar(out float level);
        [PreserveSig] int SetChannelVolumeLevel(uint channel, float levelDB, IntPtr eventContext);
        [PreserveSig] int SetChannelVolumeLevelScalar(uint channel, float level, IntPtr eventContext);
        [PreserveSig] int GetChannelVolumeLevel(uint channel, out float levelDB);
        [PreserveSig] int GetChannelVolumeLevelScalar(uint channel, out float level);
        [PreserveSig] int SetMute([MarshalAs(UnmanagedType.Bool)] bool muted, IntPtr eventContext);
        [PreserveSig] int GetMute([MarshalAs(UnmanagedType.Bool)] out bool muted);
        [PreserveSig] int GetVolumeStepInfo(out uint step, out uint stepCount);
        [PreserveSig] int VolumeStepUp(IntPtr eventContext);
        [PreserveSig] int VolumeStepDown(IntPtr eventContext);
        [PreserveSig] int QueryHardwareSupport(out uint hardwareSupportMask);
        [PreserveSig] int GetVolumeRange(out float minimumDB, out float maximumDB, out float incrementDB);
    }

    public static class AudioPolicy
    {
        private const int ENotFound = unchecked((int)0x80070490);
        private const uint ClassContextAll = 0x17;

        public static bool SilenceDefaultRenderEndpoint()
        {
            IMMDeviceEnumerator enumerator = null;
            IMMDevice device = null;
            IAudioEndpointVolume endpointVolume = null;
            try
            {
                enumerator = (IMMDeviceEnumerator)(object)new MMDeviceEnumeratorComObject();
                int result = enumerator.GetDefaultAudioEndpoint(0, 1, out device);
                if (result == ENotFound)
                {
                    return false;
                }
                Marshal.ThrowExceptionForHR(result);
                if (device == null)
                {
                    throw new InvalidOperationException("Default render endpoint resolved to null.");
                }

                Guid endpointVolumeId = new Guid("5CDF2C82-841E-4546-9722-0CF74078229A");
                object instance;
                result = device.Activate(ref endpointVolumeId, ClassContextAll, IntPtr.Zero, out instance);
                Marshal.ThrowExceptionForHR(result);
                endpointVolume = instance as IAudioEndpointVolume;
                if (endpointVolume == null)
                {
                    throw new InvalidOperationException("Default render endpoint volume interface is unavailable.");
                }

                Marshal.ThrowExceptionForHR(endpointVolume.SetMute(true, IntPtr.Zero));
                Marshal.ThrowExceptionForHR(endpointVolume.SetMasterVolumeLevelScalar(0.0f, IntPtr.Zero));
                bool muted;
                float scalarVolume;
                Marshal.ThrowExceptionForHR(endpointVolume.GetMute(out muted));
                Marshal.ThrowExceptionForHR(endpointVolume.GetMasterVolumeLevelScalar(out scalarVolume));
                if (!muted || scalarVolume != 0.0f)
                {
                    throw new InvalidOperationException("Default render endpoint mute/volume read-back did not match.");
                }
                return true;
            }
            finally
            {
                Release(endpointVolume);
                Release(device);
                Release(enumerator);
            }
        }

        private static void Release(object value)
        {
            if (value != null && Marshal.IsComObject(value))
            {
                Marshal.FinalReleaseComObject(value);
            }
        }
    }
}
'@
    Add-Type -TypeDefinition $source -Language CSharp -ErrorAction Stop
    if ($null -eq ('HerdrSandbox.AudioPolicy' -as [type])) {
        throw 'Core Audio endpoint type did not load.'
    }
}

function Disable-ProvisioningAudioPlayback {
    param([switch]$KeepAudioServices)

    $failures = New-Object 'Collections.Generic.List[string]'
    $schemeChanged = $false
    try {
        $schemeChanged = Set-ProvisioningRegistryValue -Path 'HKCU:\AppEvents\Schemes' `
            -Name '' -Value '.None' -PropertyType 'String'
    } catch {
        [void]$failures.Add('No Sounds scheme: ' +
            (Get-ProvisioningBoundedDiagnosticText -Text $_.Exception.Message -MaximumBytes 1024))
    }

    $endpointFound = $false
    if ($KeepAudioServices) {
    try {
        Initialize-ProvisioningAudioEndpointType
        $endpointFound = [bool][HerdrSandbox.AudioPolicy]::SilenceDefaultRenderEndpoint()
    } catch {
        [void]$failures.Add('default render endpoint: ' +
            (Get-ProvisioningBoundedDiagnosticText -Text $_.Exception.Message -MaximumBytes 1024))
    }
    }

    if (-not $KeepAudioServices) {
        $serviceNames = @('Audiosrv', 'AudioEndpointBuilder')
        foreach ($serviceName in $serviceNames) {
            try {
                if ([string](Get-Service -Name $serviceName -ErrorAction Stop).StartType -cne 'Disabled') {
                    Set-Service -Name $serviceName -StartupType Disabled -ErrorAction Stop
                }
            } catch {
                [void]$failures.Add("disable $serviceName startup: " +
                    (Get-ProvisioningBoundedDiagnosticText -Text $_.Exception.Message -MaximumBytes 1024))
            }
        }
        foreach ($serviceName in $serviceNames) {
            $controller = $null
            try {
                $controller = New-Object System.ServiceProcess.ServiceController -ArgumentList @($serviceName)
                $controller.Refresh()
                if ($controller.Status -ne [System.ServiceProcess.ServiceControllerStatus]::Stopped) {
                    if (-not $controller.CanStop) {
                        throw "$serviceName cannot be stopped."
                    }
                    $controller.Stop()
                    $controller.WaitForStatus(
                        [System.ServiceProcess.ServiceControllerStatus]::Stopped,
                        [TimeSpan]::FromSeconds(15))
                    $controller.Refresh()
                }
                if ($controller.Status -ne [System.ServiceProcess.ServiceControllerStatus]::Stopped) {
                    throw "$serviceName status is $($controller.Status), expected Stopped."
                }
            } catch {
                [void]$failures.Add("stop ${serviceName}: " +
                    (Get-ProvisioningBoundedDiagnosticText -Text $_.Exception.Message -MaximumBytes 1024))
            } finally {
                if ($null -ne $controller) { $controller.Dispose() }
            }
        }
        foreach ($serviceName in $serviceNames) {
            try {
                $service = Get-Service -Name $serviceName -ErrorAction Stop
                if ([string]$service.Status -cne 'Stopped' -or [string]$service.StartType -cne 'Disabled') {
                    throw "$serviceName service read-back did not match Disabled/Stopped."
                }
            } catch {
                [void]$failures.Add("verify ${serviceName}: " +
                    (Get-ProvisioningBoundedDiagnosticText -Text $_.Exception.Message -MaximumBytes 1024))
            }
        }
    }

    if ($failures.Count -ne 0) {
        throw ('Audio disable policy failed: ' + ($failures -join '; '))
    }
    if ($KeepAudioServices -and $endpointFound) {
        Write-Host 'Audio playback muted at volume 0; shared audio services retained for microphone input.'
    } elseif ($KeepAudioServices) {
        Write-Host 'No default render endpoint was present; shared audio services retained for microphone input.'
    } else {
        Write-Host 'Audio playback disabled: services stopped.'
    }
    return [bool]$schemeChanged
}

if ($PreparedInputsPath -ne '') {
    Assert-ProvisioningPathAncestors $PreparedInputsPath
    $preparedFile = Get-Item -LiteralPath $PreparedInputsPath -Force
    if ($preparedFile.PSIsContainer -or $preparedFile.Length -gt 16777216) { throw 'Materialized input metadata is unsafe.' }
    $global:HerdrSandboxPreparedInputs = [IO.File]::ReadAllText($PreparedInputsPath) | ConvertFrom-Json
    if ($global:HerdrSandboxPreparedInputs.schemaVersion -ne 1 -or @($global:HerdrSandboxPreparedInputs.packages).Count -gt 128) { throw 'Materialized input metadata has an unsupported contract.' }
    $env:npm_config_offline = 'true'
}
if ($Phase -in @('Library','Prepare')) { return }
$provisioningStopwatch = [Diagnostics.Stopwatch]::StartNew()
if ($Phase -eq 'Registry') {
$registryStateChanged = $false
if ($PreserveWindowsProtections) {
    Write-Output 'Preserving Windows audio, protection, and firewall settings.'
} elseif (-not $AudioOutputEnabled) {
    Write-Output 'Disabling Sandbox audio playback...'
    if (Disable-ProvisioningAudioPlayback -KeepAudioServices:$AudioInputEnabled) {
        $registryStateChanged = $true
    }
} elseif ($AudioInputEnabled) {
    Write-Output 'Sandbox audio output and microphone input enabled by config.'
} else {
    Write-Output 'Sandbox audio output enabled by config; microphone input disabled.'
}
Write-Output 'Applying machine and selected per-user policies for Microsoft Edge...'
# Policy values derived from Just the Browser, MIT License, copyright 2026 Corbin Davenport.
# Source: https://github.com/corbindavenport/just-the-browser/tree/d80167f949947eed45b9b19b13e233f875ae9a6a/edge
$edgeMachinePolicyPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'
$edgeUserPolicyPath = 'HKCU:\SOFTWARE\Policies\Microsoft\Edge'
$edgeMachineStringPolicies = @{
    NewTabPageSearchBox = 'redirect'
}
$edgeMachineDwordPolicies = @{
    HideFirstRunExperience                       = 1
    GenAILocalFoundationalModelSettings          = 1
    NewTabPageHideDefaultTopSites                = 1
    AutoImportAtFirstRun                         = 4
    ShowPDFDefaultRecommendationsEnabled         = 0
    SpotlightExperiencesAndRecommendationsEnabled = 0
    WebToBrowserSignInEnabled                    = 0
    StartupBoostEnabled                          = 0
    NewTabPageBingChatEnabled                    = 0
    NewTabPageContentEnabled                     = 0
    AIGenThemesEnabled                           = 0
    ImportOnEachLaunch                           = 0
    BuiltInAIAPIsEnabled                         = 0
    BuiltInDnsClientEnabled                      = 0
    ComposeInlineEnabled                         = 0
    CopilotPageContext                           = 0
    DefaultBrowserSettingEnabled                 = 0
    DefaultBrowserSettingsCampaignEnabled        = 0
    DiagnosticData                               = 0
    Microsoft365CopilotChatIconEnabled           = 0
    ShowAcrobatSubscriptionButton                = 0
    ShowMicrosoftRewards                         = 0
    ShowRecommendationsEnabled                   = 0
    TabServicesEnabled                           = 0
    TextPredictionEnabled                        = 0
    VisualSearchEnabled                          = 0
    EdgeHistoryAISearchEnabled                   = 0
    CopilotAddressBarSuggestionsEnabled          = 0
    AllowBrowsingWithCopilot                     = 0
    SearchbarAllowed                             = 0
    PinningWizardAllowed                         = 0
}
$edgeUserDwordPolicies = [ordered]@{
    AddressBarMicrosoftSearchInBingProviderEnabled = 0
    AlternateErrorPagesEnabled                     = 0
    AutofillAddressEnabled                          = 0
    AutofillCreditCardEnabled                       = 0
    BrowserSignin                                   = 0
    ConfigureDoNotTrack                             = 1
    EdgeShoppingAssistantEnabled                    = 0
    HubsSidebarEnabled                              = 0
    LocalProvidersEnabled                           = 0
    MetricsReportingEnabled                         = 0
    MicrosoftEditorProofingEnabled                  = 0
    NetworkPredictionOptions                        = 2
    PasswordManagerEnabled                          = 0
    PaymentMethodQueryEnabled                       = 0
    PersonalizationReportingEnabled                 = 0
    ResolveNavigationErrorsUseWebService            = 0
    SearchSuggestEnabled                            = 0
    SendSiteInfoToImproveServices                   = 0
    SiteSafetyServicesEnabled                       = 0
    SmartScreenEnabled                              = 0
    TyposquattingCheckerEnabled                     = 0
    UserFeedbackAllowed                             = 0
    WebWidgetAllowed                                = 0
}
foreach ($entry in $edgeMachineStringPolicies.GetEnumerator()) {
    if (Set-ProvisioningRegistryValue -Path $edgeMachinePolicyPath -Name $entry.Key -Value $entry.Value `
            -PropertyType 'String') {
        $registryStateChanged = $true
    }
}
foreach ($entry in $edgeMachineDwordPolicies.GetEnumerator()) {
    if (Set-ProvisioningRegistryValue -Path $edgeMachinePolicyPath -Name $entry.Key -Value $entry.Value `
            -PropertyType 'DWord') {
        $registryStateChanged = $true
    }
}
foreach ($path in @($edgeMachinePolicyPath, $edgeUserPolicyPath)) {
    foreach ($entry in $edgeUserDwordPolicies.GetEnumerator()) {
        if ($PreserveWindowsProtections -and $entry.Key -in @('SiteSafetyServicesEnabled','SmartScreenEnabled','TyposquattingCheckerEnabled')) { continue }
        if (Set-ProvisioningRegistryValue -Path $path -Name $entry.Key -Value $entry.Value `
                -PropertyType 'DWord') {
            $registryStateChanged = $true
        }
    }
}

Write-Output 'Applying reviewed Windows UI and privacy settings...'
if (Set-ProvisioningDesktopUsability -PreserveWindowsProtections:$PreserveWindowsProtections) { $registryStateChanged = $true }
$privacyRegistryGroups = @(
    [ordered]@{ Path = 'HKCU:\Control Panel\International\User Profile'; Values = [ordered]@{
        HttpAcceptLanguageOptOut = 1
    } },
    [ordered]@{ Path = 'HKCU:\Software\Microsoft\Clipboard'; Values = [ordered]@{
        EnableClipboardHistory = 0
    } },
    [ordered]@{ Path = 'HKCU:\Software\Microsoft\Input\TIPC'; Values = [ordered]@{ Enabled = 0 } },
    [ordered]@{ Path = 'HKCU:\Software\Microsoft\InputPersonalization'; Values = [ordered]@{
        RestrictImplicitInkCollection = 1; RestrictImplicitTextCollection = 1
    } },
    [ordered]@{ Path = 'HKCU:\Software\Microsoft\InputPersonalization\TrainedDataStore'; Values = [ordered]@{
        HarvestContacts = 0
    } },
    [ordered]@{ Path = 'HKCU:\Software\Microsoft\MediaPlayer\Preferences'; Values = [ordered]@{ UsageTracking = 0 } },
    [ordered]@{ Path = 'HKCU:\Software\Microsoft\Personalization\Settings'; Values = [ordered]@{
        AcceptedPrivacyPolicy = 0
    } },
    [ordered]@{ Path = 'HKCU:\Software\Microsoft\Siuf\Rules'; Values = [ordered]@{
        NumberOfSIUFInPeriod = 0; PeriodInNanoSeconds = 0
    } },
    [ordered]@{ Path = 'HKCU:\Software\Microsoft\Speech_OneCore\Settings\VoiceActivation\UserPreferenceForAllApps'; Values = [ordered]@{
        AgentActivationEnabled = 0; AgentActivationOnLockScreenEnabled = 0
    } },
    [ordered]@{ Path = 'HKCU:\Software\Microsoft\TabletTip\1.7'; Values = [ordered]@{ EnableTextPrediction = 0 } },
    [ordered]@{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo'; Values = [ordered]@{ Enabled = 0 } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AdvertisingInfo'; Values = [ordered]@{ Enabled = 0 } },
    [ordered]@{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\AppHost'; Values = [ordered]@{
        EnableWebContentEvaluation = 0
    } },
    [ordered]@{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\DeliveryOptimization'; Values = [ordered]@{
        SystemSettingsDownloadMode = 0
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\DeliveryOptimization\Config'; Values = [ordered]@{
        DODownloadMode = 0
    } },
    [ordered]@{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings'; Values = [ordered]@{
        NOC_GLOBAL_SETTING_ALLOW_TOASTS_ABOVE_LOCK = 0
    } },
    [ordered]@{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SettingSync'; Values = [ordered]@{
        SyncPolicy = 5
    } },
    [ordered]@{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SettingSync\Groups\Accessibility'; Values = [ordered]@{ Enabled = 0 } },
    [ordered]@{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SettingSync\Groups\BrowserSettings'; Values = [ordered]@{ Enabled = 0 } },
    [ordered]@{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SettingSync\Groups\Credentials'; Values = [ordered]@{ Enabled = 0 } },
    [ordered]@{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SettingSync\Groups\Language'; Values = [ordered]@{ Enabled = 0 } },
    [ordered]@{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SettingSync\Groups\Personalization'; Values = [ordered]@{ Enabled = 0 } },
    [ordered]@{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SettingSync\Groups\Windows'; Values = [ordered]@{ Enabled = 0 } },
    [ordered]@{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\StorageSense\Parameters\StoragePolicy'; Values = [ordered]@{
        '01' = 0
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Microsoft\OneDrive'; Values = [ordered]@{
        PreventNetworkTrafficPreUserSignIn = 1
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Microsoft\PCHC'; Values = [ordered]@{
        PreviousUninstall = 1
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Bluetooth'; Values = [ordered]@{
        AllowAdvertising = 0
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Browser'; Values = [ordered]@{
        AllowAddressBarDropdown = 0
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\System'; Values = [ordered]@{
        AllowExperimentation = 0
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Microsoft\Speech_OneCore\Preferences'; Values = [ordered]@{
        ModelDownloadAllowed = 0
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Device Metadata'; Values = [ordered]@{
        PreventDeviceMetadataFromNetwork = 1
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection'; Values = [ordered]@{
        AllowTelemetry = 0
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Ext\CLSID'; Values = [ordered]@{
        '{1FD49718-1D00-4B19-AF5F-070AF6D5D54C}' = 0
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsStore\WindowsUpdate'; Values = [ordered]@{
        AutoDownload = 2
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Services\7971f918-a847-4430-9279-4a52d1efe18d'; Values = [ordered]@{
        RegisteredWithAU = 0
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\Windows Error Reporting'; Values = [ordered]@{
        Disabled = 1
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Biometrics'; Values = [ordered]@{ Enabled = 0 } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\MicrosoftEdge\Main'; Values = [ordered]@{
        AllowPrelaunch = 0
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\MicrosoftEdge\TabPreloader'; Values = [ordered]@{
        AllowTabPreloading = 0
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\MRT'; Values = [ordered]@{
        DontReportInfectionInformation = 1
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy'; Values = [ordered]@{
        LetAppsAccessLocation = 2
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender'; Values = [ordered]@{
        DisableAntiSpyware = 1
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Spynet'; Values = [ordered]@{
        SpyNetReporting = 0; SubmitSamplesConsent = 2
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\CurrentVersion\Software Protection Platform'; Values = [ordered]@{
        NoGenTicket = 1
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\WMDRM'; Values = [ordered]@{
        DisableOnline = 1
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\LocationAndSensors'; Values = [ordered]@{
        DisableLocation = 1; DisableLocationScripting = 1; DisableSensors = 1; DisableWindowsLocationProvider = 1
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'; Values = [ordered]@{
        PublishUserActivities = 0; EnableActivityFeed = 0; UploadUserActivities = 0
        AllowClipboardHistory = 0; AllowCrossDeviceClipboard = 0; EnableMmx = 0
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search'; Values = [ordered]@{
        AllowSearchToUseLocation = 0; AllowCloudSearch = 0; AllowCortanaAboveLock = 0
        ConnectedSearchUseWeb = 0; DisableWebSearch = 1; EnableDynamicContentInWSB = 0
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'; Values = [ordered]@{
        DODownloadMode = 0
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'; Values = [ordered]@{
        DeferUpdatePeriod = 0; DeferUpgrade = 1; DeferUpgradePeriod = 1
        ExcludeWUDriversInQualityUpdate = 1
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'; Values = [ordered]@{
        NoAutoUpdate = 1
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Values = [ordered]@{
        AllowTelemetry = 0; DisableOneSettingsDownloads = 1; DoNotShowFeedbackNotifications = 1
        LimitDiagnosticLogCollection = 1
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\InputPersonalization'; Values = [ordered]@{
        AllowInputPersonalization = 0
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Speech'; Values = [ordered]@{
        AllowSpeechModelUpdate = 0
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'; Values = [ordered]@{
        fAllowToGetHelp = 0
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppCompat'; Values = [ordered]@{
        AITEnable = 0; DisableInventory = 1; DisableUAR = 1
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CredUI'; Values = [ordered]@{
        DisablePasswordReveal = 1
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\HandwritingErrorReports'; Values = [ordered]@{
        PreventHandwritingErrorReports = 1
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\TabletPC'; Values = [ordered]@{
        PreventHandwritingDataSharing = 1
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Maps'; Values = [ordered]@{
        AllowUntriggeredNetworkTrafficOnSettingsPage = 0; AutoDownloadAndUpdateMapData = 0
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Messaging'; Values = [ordered]@{
        AllowMessageSync = 0
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive'; Values = [ordered]@{
        DisableFileSyncNGSC = 1
    } },
    [ordered]@{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Personalization'; Values = [ordered]@{
        NoLockScreenCamera = 1
    } },
    [ordered]@{ Path = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppContainer\Storage\microsoft.microsoftedge_8wekyb3d8bbwe\MicrosoftEdge\FlipAhead'; Values = [ordered]@{
        FPEnabled = 0
    } },
    [ordered]@{ Path = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppContainer\Storage\microsoft.microsoftedge_8wekyb3d8bbwe\MicrosoftEdge\Main'; Values = [ordered]@{
        DoNotTrack = 1; OptimizeWindowsSearchResultsForScreenReaders = 0; ShowSearchSuggestionsGlobal = 0
        'Use FormSuggest' = 'no'
    } },
    [ordered]@{ Path = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppContainer\Storage\microsoft.microsoftedge_8wekyb3d8bbwe\MicrosoftEdge\PhishingFilter'; Values = [ordered]@{
        EnabledV9 = 0
    } },
    [ordered]@{ Path = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppContainer\Storage\microsoft.microsoftedge_8wekyb3d8bbwe\MicrosoftEdge\Privacy'; Values = [ordered]@{
        EnableEncryptedMediaExtensions = 0
    } },
    [ordered]@{ Path = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppContainer\Storage\microsoft.microsoftedge_8wekyb3d8bbwe\MicrosoftEdge\ServiceUI'; Values = [ordered]@{
        EnableCortana = 0
    } },
    [ordered]@{ Path = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppContainer\Storage\microsoft.microsoftedge_8wekyb3d8bbwe\MicrosoftEdge\ServiceUI\ShowSearchHistory'; Values = [ordered]@{
        '' = 0
    } },
    [ordered]@{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Services\lfsvc\Service\Configuration'; Values = [ordered]@{
        Status = 0
    } },
    [ordered]@{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Services\NlaSvc\Parameters\Internet'; Values = [ordered]@{
        EnableActiveProbing = 0
    } }
)
$privacyConsentCapabilities = @(
    'activity', 'appDiagnostics', 'appointments', 'bluetoothSync', 'broadFileSystemAccess', 'cellularData',
    'chat', 'contacts', 'documentsLibrary', 'email', 'gazeInput', 'location', 'microphone', 'phoneCall',
    'phoneCallHistory', 'picturesLibrary', 'radios', 'userAccountInformation', 'userDataTasks',
    'userNotificationListener', 'videosLibrary', 'webcam'
)
foreach ($scope in @(
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore',
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore'
)) {
    foreach ($capability in $privacyConsentCapabilities) {
        $consentValue = 'Deny'
        if ($AudioInputEnabled -and $capability -ceq 'microphone') {
            $consentValue = 'Allow'
        }
        $privacyRegistryGroups += [ordered]@{
            Path = $scope + '\' + $capability
            Values = [ordered]@{ Value = $consentValue }
        }
    }
}
foreach ($group in $privacyRegistryGroups) {
    if ($PreserveWindowsProtections -and $group.Path -match '(?i)Windows Defender|PhishingFilter|AppHost|Biometrics|WindowsUpdate|WindowsStore$|\\MRT$|Speech|VoiceActivation|CapabilityAccessManager|\\AppPrivacy$') { continue }
    foreach ($entry in $group.Values.GetEnumerator()) {
        if ($entry.Value -is [string]) {
            $propertyType = 'String'
            $propertyValue = [string]$entry.Value
        } elseif ($entry.Value -is [int]) {
            $propertyType = 'DWord'
            $propertyValue = [int]$entry.Value
        } else {
            throw "Unsupported privacy registry value type: $($group.Path)::$($entry.Key) ($($entry.Value.GetType().FullName))"
        }
        try {
            if (Set-ProvisioningRegistryValue -Path $group.Path -Name ([string]$entry.Key) `
                    -Value $propertyValue -PropertyType $propertyType) {
                $registryStateChanged = $true
            }
        } catch {
            throw "Privacy registry write failed: $($group.Path)::$($entry.Key): $($_.Exception.Message)"
        }
    }
}

if ($registryStateChanged -and -not $PreserveWindowsProtections) {
    Restart-ProvisioningExplorerShell -Role 'registry changes'
} else {
    Write-Host 'Explorer restart skipped; changed shell preferences apply at the next sign-in.'
}
$provisioningStopwatch.Stop()
Write-ProvisioningTiming -Role 'early registry customization' -Seconds $provisioningStopwatch.Elapsed.TotalSeconds
return
}

Update-ProvisioningPath
$returnDevelopmentFailures = $null -ne $DevelopmentFailures
if (-not $returnDevelopmentFailures) { $DevelopmentFailures = New-Object 'Collections.Generic.List[string]' }
if ($null -eq $OptionalFailures) { $OptionalFailures = New-Object 'Collections.Generic.List[string]' }
Initialize-ProvisioningSteps -Path $StepStatePath -Resume $Resume.IsPresent `
    -ImplementationFiles @($PSCommandPath, $ProcessOwnerPath)
Invoke-ProvisioningIndependentStep -Name 'Windows desktop preferences' -Failures $DevelopmentFailures `
    -InputValues @([string]$AudioOutputEnabled.IsPresent, [string]$AudioInputEnabled.IsPresent) -Action {
        & $PSCommandPath -Phase Registry -ProcessOwnerPath $ProcessOwnerPath `
            -AudioOutputEnabled:$AudioOutputEnabled -AudioInputEnabled:$AudioInputEnabled
    }
Invoke-ProvisioningIndependentStep -Name 'WinGet' -Failures $DevelopmentFailures -Action {
    Install-ProvisioningWinGet
}

# Both targets use the same package dispatch and prerequisite declarations.
# The normal target no longer has a separate handwritten chain of fail-fast calls.
foreach ($package in @(Get-ProvisioningPackageJobs -Packages (@($provisioningPackagePlan.Data.defaults) + @($provisioningPackagePlan.Data.additions)) -IncludeVCRuntime)) {
    Invoke-ProvisioningIndependentStep -Name ('Package ' + $package.ID) -Failures $DevelopmentFailures -Requires $package.Requires `
        -InputValues @($package.Version) -Action { Install-ProvisioningPackage -Id $package.ID -Version $package.Version }
}

Invoke-ProvisioningIndependentStep -Name 'PowerShell SSH shell' -Failures $DevelopmentFailures -Requires @('Package Microsoft.PowerShell') -Action {
    Set-ProvisioningOpenSSHDefaultShell -Executable (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\pwsh.exe')
}

Invoke-ProvisioningIndependentStep -Name 'Shell configuration' -Failures $DevelopmentFailures -InputFiles @($PackagePlanPath) -Action {
$openCodeCopyOnSelectEnvironment = 'OPENCODE_EXPERIMENTAL_DISABLE_COPY_ON_SELECT'
[Environment]::SetEnvironmentVariable($openCodeCopyOnSelectEnvironment, 'false', 'Machine')
[Environment]::SetEnvironmentVariable($openCodeCopyOnSelectEnvironment, 'false', 'Process')
if ([Environment]::GetEnvironmentVariable($openCodeCopyOnSelectEnvironment, 'Machine') -cne 'false' -or
    [Environment]::GetEnvironmentVariable($openCodeCopyOnSelectEnvironment, 'Process') -cne 'false') {
    throw 'OpenCode copy-on-select environment verification failed.'
}

}

$shellInputs = @([string](Test-ProvisioningDependencyReady 'Package Starship.Starship'))
Invoke-ProvisioningIndependentStep -Name 'Nushell profile' -Failures $DevelopmentFailures -Requires @('Package Nushell.Nushell') -InputFiles @($PackagePlanPath) -InputValues $shellInputs -Action { Initialize-ProvisioningNushell }
Invoke-ProvisioningIndependentStep -Name 'PowerShell profile' -Failures $DevelopmentFailures -Requires @('Package Microsoft.PowerShell') -InputFiles @($PackagePlanPath) -InputValues $shellInputs -Action { Initialize-ProvisioningPowerShellProfile }

$terminalPackageID = [string]$provisioningPackagePlan.TerminalID
$terminalPackageFamily = ''
if (Test-ProvisioningPackageEnabled -Id $terminalPackageID) {
    $terminalPackageFamily = if ($WindowsTerminalEdition -eq 'preview') { 'Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe' } else { 'Microsoft.WindowsTerminal_8wekyb3d8bbwe' }
    Invoke-ProvisioningIndependentStep -Name 'GeistMono font' -Failures $DevelopmentFailures -Action { Install-ProvisioningGeistMonoNerdFont }
}

if (Test-ProvisioningPackageEnabled -Id 'KhronosGroup.VulkanRT') {
    Invoke-ProvisioningIndependentStep -Name 'Vulkan capability' -Failures $DevelopmentFailures -InputValues (Get-ProvisioningPackageVersion -Id 'KhronosGroup.VulkanRT') -Action {
    $vulkanDevices = @(Assert-ProvisioningVulkanDevice)
    Write-Output "Vulkan ready: $($vulkanDevices -join ', ')"
    }
}

$workspaceManifestPath = Join-Path (Split-Path -Parent $ProjectProvisioningDirectory) 'workspaces.json'
if (-not (Test-Path -LiteralPath $workspaceManifestPath -PathType Leaf)) {
    throw "Workspace manifest is missing: $workspaceManifestPath"
}
$workspaceManifest = [IO.File]::ReadAllText($workspaceManifestPath) | ConvertFrom-Json
$workspaceManifestProperties = @($workspaceManifest.PSObject.Properties.Name | Sort-Object)
$provisioningWorkspaces = @($workspaceManifest.workspaces)
if (($workspaceManifestProperties -join '|') -cne 'activeWorkspace|schemaVersion|workspaces' -or
    [int]$workspaceManifest.schemaVersion -ne 1 -or $provisioningWorkspaces.Count -eq 0 -or
    $provisioningWorkspaces.Count -gt 16) {
    throw 'Workspace manifest has an unsupported Base contract.'
}
$guestSafeDirectories = @()
$provisioningWorkspaceNames = @{}
$activeWorkspace = [string]$workspaceManifest.activeWorkspace
$activeWorkspaceMatches = 0
foreach ($workspace in $provisioningWorkspaces) {
    $entryProperties = @($workspace.PSObject.Properties.Name | Sort-Object)
    $workspaceName = [string]$workspace.name
    $projectDirectory = [string]$workspace.directory
    $expectedDirectory = Join-Path $WorkspacesDirectory $workspaceName
    $workspaceIdentity = $workspaceName.ToLowerInvariant()
    if (($entryProperties -join '|') -cne 'directory|name' -or
        $workspaceName -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$' -or
        $projectDirectory -cne $expectedDirectory -or
        -not (Test-Path -LiteralPath $projectDirectory -PathType Container) -or
        $provisioningWorkspaceNames.ContainsKey($workspaceIdentity)) {
        throw "Workspace manifest entry is invalid for Base provisioning: $workspaceName"
    }
    $provisioningWorkspaceNames[$workspaceIdentity] = $true
    if ($projectDirectory -ceq $activeWorkspace) { $activeWorkspaceMatches += 1 }
    $guestSafeDirectories += $projectDirectory.Replace('\', '/')
}
if ($activeWorkspaceMatches -ne 1) {
    throw 'Workspace manifest active workspace is invalid for Base provisioning.'
}
if (Test-ProvisioningPackageEnabled -Id 'Git.Git') {
    Invoke-ProvisioningIndependentStep -Name 'Git configuration' -Failures $DevelopmentFailures -Requires @('Package Git.Git') -InputFiles @($workspaceManifestPath) -InputValues (Get-ProvisioningPackageVersion -Id 'Git.Git') -Action {
    Initialize-ProvisioningGitShell
    $gitCommand = (Get-Command 'git.exe' -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    $safeDirectoryResult = Invoke-ProvisioningNativeResult -Role 'Git safe-directory inspection' `
        -FilePath $gitCommand -ArgumentList @('config', '--global', '--get-all', 'safe.directory') `
        -SuccessExitCodes @(0, 1)
    $existingSafeDirectories = @(ConvertFrom-ProvisioningNativeOutput -Text ([string]$safeDirectoryResult.Output))
    $safeDirectoryExitCode = $safeDirectoryResult.ExitCode
    if ($safeDirectoryExitCode -notin @(0, 1)) {
        throw "Git safe-directory inspection failed with exit code $safeDirectoryExitCode."
    }
    if ($safeDirectoryExitCode -eq 1) {
        $existingSafeDirectories = @()
    }
    if (($existingSafeDirectories -join '|') -cne ($guestSafeDirectories -join '|')) {
        Invoke-ProvisioningNative -Role 'Git safe-directory reset' -FilePath $gitCommand `
            -ArgumentList @('config', '--global', '--replace-all', 'safe.directory', $guestSafeDirectories[0]) | Out-Null
        foreach ($safeDirectory in @($guestSafeDirectories | Select-Object -Skip 1)) {
            Invoke-ProvisioningNative -Role 'Git safe-directory addition' -FilePath $gitCommand `
                -ArgumentList @('config', '--global', '--add', 'safe.directory', $safeDirectory) | Out-Null
        }
    }
    $verifiedSafeDirectories = @(Invoke-ProvisioningNative -Role 'Git safe-directory verification' -FilePath $gitCommand `
        -ArgumentList @('config', '--global', '--get-all', 'safe.directory'))
    if (($verifiedSafeDirectories -join '|') -cne ($guestSafeDirectories -join '|')) {
        throw "Git safe-directory verification failed: $($verifiedSafeDirectories -join ', ')"
    }
    }
}

Invoke-ProvisioningIndependentStep -Name 'opensrc' -Failures $DevelopmentFailures -Action { Install-ProvisioningOpenSrc }

if (-not (Test-Path -LiteralPath $ProjectProvisioningDirectory -PathType Container)) {
    throw "Project provisioning directory is missing: $ProjectProvisioningDirectory"
}
$stackProvisioning = Join-Path $PSScriptRoot 'stacks.ps1'
if (-not (Test-Path -LiteralPath $stackProvisioning -PathType Leaf)) {
    throw "App-owned stack provisioning library is missing: $stackProvisioning"
}
. $stackProvisioning
$global:HerdrSandboxStepState.StackImplementation = Get-ProvisioningStepFingerprint -Files @($stackProvisioning)
$profileInputs = @($stackProvisioning, $PackagePlanPath, (Join-Path $PSScriptRoot 'tool-versions.json'), $workspaceManifestPath)
$userProvisioning = Get-Item -LiteralPath $UserProvisioningPath -Force
if (-not $userProvisioning.PSIsContainer -and $userProvisioning.Length -gt 0 -and
    $userProvisioning.Length -le 1048576) {
    $userProvisioningText = [IO.File]::ReadAllText($userProvisioning.FullName)
    if (-not $userProvisioningText.Contains('# herdr-sandbox-user-contract: 1') -or
        $userProvisioningText.Contains('# herdr-sandbox-base-contract:')) {
        throw "User provisioning contract is invalid: $UserProvisioningPath"
    }
    Write-Output 'Running global user provisioning'
    Invoke-ProvisioningIndependentStep -Name 'Global user provisioning' -Failures $DevelopmentFailures -InputFiles ($profileInputs + @($userProvisioning.FullName)) -Action {
        Invoke-ProvisioningExtensionScript -Kind 'User' -Path $userProvisioning.FullName
    }
} else {
    throw "User provisioning script identity is invalid: $UserProvisioningPath"
}
foreach ($workspace in @($provisioningWorkspaces | Sort-Object name)) {
    $workspaceName = [string]$workspace.name
    $projectDirectory = [string]$workspace.directory
    $projectScriptPath = Join-Path $ProjectProvisioningDirectory ($workspaceName + '.ps1')
    if (-not (Test-Path -LiteralPath $projectScriptPath -PathType Leaf)) {
        continue
    }
    $projectScript = Get-Item -LiteralPath $projectScriptPath
    Write-Output "Running project provisioning for $workspaceName"
    Invoke-ProvisioningIndependentStep -Name "Project $workspaceName" -Failures $DevelopmentFailures -InputFiles ($profileInputs + @($projectScript.FullName, $userProvisioning.FullName)) -Action {
        Invoke-ProvisioningExtensionScript -Kind 'Project' -Path $projectScript.FullName `
            -WorkspaceName $workspaceName -ProjectDirectory $projectDirectory
    }
}

$packageStageRoot = Get-ProvisioningPath 'staging\packages'
if (Test-Path -LiteralPath $packageStageRoot -PathType Container) {
    foreach ($stageDirectory in @(Get-ChildItem -LiteralPath $packageStageRoot -Directory -Force)) {
        Remove-ProvisioningGuestPackageStage -Path $stageDirectory.FullName -Attempts 1 `
            -DelayMilliseconds 0 -BestEffort | Out-Null
    }
}
Invoke-ProvisioningIndependentStep -Name 'Apify access shortcut' -Failures $DevelopmentFailures -Action {
    Install-ProvisioningAccessShortcut -Name 'apify-access' -DisplayName 'Apify access'
}
$taskbarRequires = @()
foreach ($id in @('Voidstar.FilePilot', $terminalPackageID)) {
    if (Test-ProvisioningPackageEnabled -Id $id) { $taskbarRequires += 'Package ' + $id }
}
Invoke-ProvisioningIndependentStep -Name 'Taskbar layout' -Failures $DevelopmentFailures -Requires $taskbarRequires -InputFiles @($PackagePlanPath) -Action {
    Ensure-ProvisioningTaskbarPins -Edition $WindowsTerminalEdition `
        -TerminalPackageFamily $terminalPackageFamily
}
$provisioningStopwatch.Stop()
Write-ProvisioningTiming -Role 'complete development provisioning' -Seconds $provisioningStopwatch.Elapsed.TotalSeconds
if (-not $returnDevelopmentFailures -and $DevelopmentFailures.Count -gt 0) {
    throw ("Development provisioning incomplete:`n" + ($DevelopmentFailures -join "`n"))
}
