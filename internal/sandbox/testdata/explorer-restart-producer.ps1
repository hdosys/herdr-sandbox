# Header and the production Restart-ProvisioningExplorerShell function are supplied
# by the native test. This producer really runs in Task Scheduler session zero.
$ErrorActionPreference = 'Stop'
trap {
    $detail = [string]$_.Exception.Message
    if ($detail.Length -gt 4096) { $detail = $detail.Substring(0,4096) }
    [IO.File]::WriteAllText(($readyMarker + '.error.tmp'), $detail)
    [IO.File]::Move(($readyMarker + '.error.tmp'), ($readyMarker + '.error'))
    exit 1
}
$tokens = $null
$parseErrors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($basePath, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count -ne 0) { throw $parseErrors[0].Message }
$restartFunction = $ast.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq 'Restart-ProvisioningExplorerShell' }, $true)
if ($null -eq $restartFunction) { throw 'Production Explorer restart function is missing.' }
Invoke-Expression $restartFunction.Extent.Text
if ([int](Get-Process -Id $PID).SessionId -ne 0) { throw 'Producer fixture must run in session zero before requesting a restart.' }
Restart-ProvisioningExplorerShell -Role 'first native desktop change'
Restart-ProvisioningExplorerShell -Role 'second native desktop change'
[IO.File]::WriteAllText(($readyMarker + '.tmp'), ([ordered]@{ sessionId = [int](Get-Process -Id $PID).SessionId } | ConvertTo-Json -Compress))
[IO.File]::Move(($readyMarker + '.tmp'), $readyMarker)
$deadline = [DateTime]::UtcNow.AddSeconds(30)
while (-not (Test-Path -LiteralPath $releaseMarker)) {
    if ([DateTime]::UtcNow -ge $deadline) { throw 'Native producer lease was not released.' }
    Start-Sleep -Milliseconds 50
}
if ($fixtureCase -ceq 'failure') {
    # Execute the actual generated action in the wrong session. Its early failure
    # must publish empty PID arrays without touching the real interactive shell.
    $service = New-Object -ComObject 'Schedule.Service'
    $service.Connect()
    $task = $service.GetFolder('\').GetTask($restartTaskName)
    $action = $task.Definition.Actions.Item(1)
    if ([string]$action.Arguments -notmatch '^-NoLogo -NoProfile -NonInteractive -WindowStyle Hidden -EncodedCommand ([A-Za-z0-9+/=]+)$') {
        throw 'Unexpected production Explorer action arguments.'
    }
    $encoded = $Matches[1]
    & $action.Path -NoLogo -NoProfile -NonInteractive -WindowStyle Hidden -EncodedCommand $encoded
    if ($LASTEXITCODE -ne 1) { throw 'Wrong-session production action did not fail as expected.' }
}
exit 0
