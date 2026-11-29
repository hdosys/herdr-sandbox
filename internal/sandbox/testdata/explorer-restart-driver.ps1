param([string]$ProducerPath, [string]$ProducerTaskName, [string]$RestartTaskName,
      [string]$ReadyMarker, [string]$ReleaseMarker, [string]$StatusPath,
      [string]$ActivationPath, [string]$CleanupPath, [int]$ExpectedSessionID, [string]$Case)
$ErrorActionPreference = 'Stop'
$service = New-Object -ComObject 'Schedule.Service'
$service.Connect()
function Get-ExactRunningTaskCount([string]$Path) {
    $running = $service.GetRunningTasks(1)
    $count = 0
    for ($index = 1; $index -le [int]$running.Count; $index++) {
        if ([string]$running.Item($index).Path -ceq $Path) { $count++ }
    }
    return $count
}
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
$producerTaskPath = [string]$producer.Path
$instance = $producer.Run($null)
$deadline = [DateTime]::UtcNow.AddSeconds(45)
while (-not (Test-Path -LiteralPath $ReadyMarker)) {
    if (Test-Path -LiteralPath ($ReadyMarker + '.error')) { throw ([IO.File]::ReadAllText($ReadyMarker + '.error')) }
    if ([DateTime]::UtcNow -ge $deadline) { throw "Producer did not prepare a restart: task result $($producer.LastTaskResult)." }
    Start-Sleep -Milliseconds 50
}
$producerState = [IO.File]::ReadAllText($ReadyMarker) | ConvertFrom-Json
if ([int]$producerState.sessionId -ne 0) { throw 'Native producer did not run in session zero.' }
$pending = [IO.File]::ReadAllText($StatusPath) | ConvertFrom-Json
if ($pending.state -cne 'pending' -or [int]$pending.sessionId -ne $ExpectedSessionID) { throw 'Prepared restart does not target the interactive session.' }
$restart = $root.GetTask($RestartTaskName)
$restartTaskPath = [string]$restart.Path
if ([int]$restart.State -ne 3 -or (Get-ExactRunningTaskCount $restartTaskPath) -ne 0 -or [int]$restart.Definition.Triggers.Count -ne 0) {
    throw 'Explorer restart began while the provisioning producer was still running.'
}
if ((Get-ExactRunningTaskCount $producerTaskPath) -ne 1) { throw 'Producer exited before the controlled handoff.' }
if ($Case -ceq 'cancelled') {
    # Cancellation must actually stop the hidden producer and remove the still
    # idle restart, using the production cleanup owner rather than a test bypass.
    & $CleanupPath
    if ((Get-ExactRunningTaskCount $producerTaskPath) -ne 0 -or (Get-ExactRunningTaskCount $restartTaskPath) -ne 0) {
        throw 'Cancellation left an owned hidden task running.'
    }
    Write-Output 'verified-handoff:cancelled'
    exit 0
}
[IO.File]::WriteAllText($ReleaseMarker, 'release')
while ((Get-ExactRunningTaskCount $producerTaskPath) -ne 0) {
    if ([DateTime]::UtcNow -ge $deadline) { throw 'Producer did not finish after release.' }
    Start-Sleep -Milliseconds 50
}
if ([int]$producer.LastTaskResult -ne 0) {
    if (Test-Path -LiteralPath ($ReadyMarker + '.error')) { throw ([IO.File]::ReadAllText($ReadyMarker + '.error')) }
    throw "Producer failed: $($producer.LastTaskResult)."
}
if ($Case -ceq 'success') {
    & $ActivationPath
}
Write-Output ('verified-handoff:' + $Case)
