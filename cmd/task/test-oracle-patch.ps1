param(
    [Parameter(Mandatory = $true)][string]$PackageRoot,
    [ValidatePattern('^$|^[a-f0-9]{40}$')][string]$InstalledRevision = ''
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
[Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
$OutputEncoding = [Console]::OutputEncoding
$assets = Join-Path $PSScriptRoot '..\..\internal\sandbox\assets'
$manifest = Get-Content -LiteralPath (Join-Path $assets 'oracle-patch.json') -Raw | ConvertFrom-Json
$installedManifest = $manifest
if ($InstalledRevision) {
    $installedManifest = (& git show "${InstalledRevision}:internal/sandbox/assets/oracle-patch.json") -join "`n" | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0) { throw 'Cannot read installed patch manifest.' }
}
$stage = Join-Path ([IO.Path]::GetTempPath()) ('oracle-patch-check-' + [Guid]::NewGuid().ToString('N'))
try {
    foreach ($entry in $manifest.files.PSObject.Properties) {
        $source = Join-Path $PackageRoot $entry.Name
        $expected = $entry.Value.original
        if ($InstalledRevision) {
            $installedEntry = $installedManifest.files.PSObject.Properties[$entry.Name]
            if ($installedEntry) { $expected = $installedEntry.Value.patched }
        }
        if ((Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -cne $expected) { throw "Unexpected Oracle input: $($entry.Name)" }
        $target = Join-Path $stage $entry.Name
        New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
        Copy-Item -LiteralPath $source -Destination $target
    }
    if ($InstalledRevision) {
        $oldPatch = (& git show "${InstalledRevision}:internal/sandbox/assets/oracle-deep-research.patch") -join "`n"
        if ($LASTEXITCODE -ne 0) { throw 'Cannot read installed patch.' }
        $oldPatchPath = Join-Path $stage 'installed.patch'
        [IO.File]::WriteAllText($oldPatchPath, ($oldPatch + "`n"), (New-Object Text.UTF8Encoding($false)))
        & git -C $stage apply --reverse --recount --unidiff-zero $oldPatchPath
        if ($LASTEXITCODE -ne 0) { throw 'Cannot reconstruct original fixture.' }
        foreach ($entry in $manifest.files.PSObject.Properties) {
            if ((Get-FileHash -LiteralPath (Join-Path $stage $entry.Name) -Algorithm SHA256).Hash -cne $entry.Value.original) { throw 'Reconstructed fixture is not original.' }
        }
    }
    & git -C $stage apply --recount --unidiff-zero (Join-Path $assets 'oracle-deep-research.patch')
    if ($LASTEXITCODE -ne 0) { throw 'Oracle patch did not apply to exact original inputs.' }
    $mismatch = $false
    foreach ($entry in $manifest.files.PSObject.Properties) {
        $target = Join-Path $stage $entry.Name
        & node --check $target
        if ($LASTEXITCODE -ne 0) { throw "Oracle patched syntax failed: $($entry.Name)" }
        $hash = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash
        Write-Output "$($entry.Name) $hash"
        if ($hash -cne $entry.Value.patched) { $mismatch = $true }
    }
    if ($mismatch) { throw 'Oracle patch output hash mismatch.' }
} finally {
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
}
