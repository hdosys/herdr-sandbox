param(
    [Parameter(Mandatory = $true)][string]$SnapshotDirectory,
    [Parameter(Mandatory = $true)][string]$WorkspacesDirectory
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
if ($env:USERNAME -ine 'WDAGUtilityAccount' -or $PSVersionTable.PSVersion.Major -ne 5) {
    throw 'Run development verification inside Windows Sandbox with Windows PowerShell 5.1.'
}

# Call the production Development phase, with no retained completion markers.
# Production may permit optional degradation; complete acceptance must not.
$developmentFailures = New-Object 'Collections.Generic.List[string]'
$optionalFailures = New-Object 'Collections.Generic.List[string]'
& (Join-Path $SnapshotDirectory 'base.ps1') -Phase Development `
    -ProjectProvisioningDirectory (Join-Path $SnapshotDirectory 'projects') `
    -WorkspacesDirectory $WorkspacesDirectory `
    -PackagePlanPath (Join-Path $SnapshotDirectory 'winget-packages.json') `
    -UserProvisioningPath (Join-Path $SnapshotDirectory 'user.ps1') `
    -ProcessOwnerPath (Join-Path $SnapshotDirectory 'provisioning-process.cs') `
    -DevelopmentFailures $developmentFailures -OptionalFailures $optionalFailures
if ($developmentFailures.Count -gt 0 -or $optionalFailures.Count -gt 0) {
    throw ("Development verification incomplete:`n" + (@($developmentFailures) + @($optionalFailures) -join "`n"))
}
Write-Output 'Base, packages and selected project capabilities passed without optional failures.'
