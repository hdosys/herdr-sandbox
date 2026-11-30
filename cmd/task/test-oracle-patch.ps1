param(
    [Parameter(Mandatory = $true)][string]$PackageRoot
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
$assets = Join-Path $PSScriptRoot '..\..\internal\sandbox\assets'
$manifest = Get-Content -LiteralPath (Join-Path $assets 'oracle-patch.json') -Raw | ConvertFrom-Json
$stage = Join-Path ([IO.Path]::GetTempPath()) ('oracle-patch-check-' + [Guid]::NewGuid().ToString('N'))
try {
    foreach ($entry in $manifest.files.PSObject.Properties) {
        $source = Join-Path $PackageRoot $entry.Name
        if ((Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -cne $entry.Value.original) { throw "Unexpected Oracle input: $($entry.Name)" }
        $target = Join-Path $stage $entry.Name
        New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
        Copy-Item -LiteralPath $source -Destination $target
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
