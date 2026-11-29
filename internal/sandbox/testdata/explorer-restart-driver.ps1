param([string]$ProducerPath, [string]$ProducerTaskName, [string]$RestartTaskName,
      [string]$ReadyMarker, [string]$ReleaseMarker, [string]$StatusPath,
      [string]$ActivationPath, [int]$ExpectedSessionID, [string]$Case)
$ErrorActionPreference = 'Stop'
$service = New-Object -ComObject 'Schedule.Service'
$service.Connect()
$root = $service.GetFolder('\')
$definition = $service.NewTask(0)
$definition.Settings.Enabled = $true
$definition.Settings.Hidden = $true
$definition.Settings.AllowDemandStart = $true
$definition.Settings.ExecutionTimeLimit = 'PT1M'
$definition.Principal.UserId = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$definition.Principal.LogonType = 2 # S4U: same user, no password, session zero.
$definition.Principal.RunLevel = 1
$action = $definition.Actions.Create(0)
$action.Path = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$action.Arguments = '-NoLogo -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $ProducerPath + '"'
$producer = $root.RegisterTaskDefinition($ProducerTaskName, $definition, 2, $null, $null, 2, $null)
$instance = $producer.Run($null)
$deadline = [DateTime]::UtcNow.AddSeconds(45)
while (-not (Test-Path -LiteralPath $ReadyMarker)) {
    if ([DateTime]::UtcNow -ge $deadline) { throw "Producer did not prepare a restart: task result $($producer.LastTaskResult)." }
    Start-Sleep -Milliseconds 50
}
$producerState = [IO.File]::ReadAllText($ReadyMarker) | ConvertFrom-Json
if ([int]$producerState.sessionId -ne 0) { throw 'Native producer did not run in session zero.' }
$pending = [IO.File]::ReadAllText($StatusPath) | ConvertFrom-Json
if ($pending.state -cne 'pending' -or [int]$pending.sessionId -ne $ExpectedSessionID) { throw 'Prepared restart does not target the interactive session.' }
$restart = $root.GetTask($RestartTaskName)
if ([int]$restart.State -ne 3 -or [int]$restart.GetInstances(0).Count -ne 0 -or [int]$restart.Definition.Triggers.Count -ne 0) {
    throw 'Explorer restart began while the provisioning producer was still running.'
}
if ([int]$producer.GetInstances(0).Count -ne 1) { throw 'Producer exited before the controlled handoff.' }
[IO.File]::WriteAllText($ReleaseMarker, 'release')
while ([int]$producer.GetInstances(0).Count -ne 0) {
    if ([DateTime]::UtcNow -ge $deadline) { throw 'Producer did not finish after release.' }
    Start-Sleep -Milliseconds 50
}
if ([int]$producer.LastTaskResult -ne 0) { throw "Producer failed: $($producer.LastTaskResult)." }
if ($Case -ceq 'success') {
    & $ActivationPath
}
Write-Output ('verified-handoff:' + $Case)
