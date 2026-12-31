# Run once as the user who owns the session. Edit paths before registering.
$ErrorActionPreference = 'Stop'
$program = Join-Path $env:LOCALAPPDATA 'backup\backup.exe'
$session = Join-Path $env:LOCALAPPDATA 'backup\session'
$state = Join-Path $env:LOCALAPPDATA 'backup\sync-state'
$source = [Environment]::GetFolderPath('MyDocuments')
$user = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
foreach ($path in @($program, $session, $state, $source)) {
    if (-not (Test-Path -LiteralPath $path)) { throw "Missing path $path" }
}
if (-not [Environment]::GetEnvironmentVariable('BACKUP_PROTON_KEYRING_ACCOUNT', 'User')) {
    foreach ($key in @('BACKUP_PROTON_SESSION_KEY_FILE', 'BACKUP_PROTON_MAILBOX_PASSWORD_FILE')) {
        $file = [Environment]::GetEnvironmentVariable($key, 'User')
        if (-not $file -or -not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "Configure $key first" }
    }
}
$options = '--sync-tree --native "{0}" --remote protondrive://my-files/Documents "{1}" "{2}" --two-way --watch 300' -f $session, $source, $state
$action = New-ScheduledTaskAction -Execute $program -Argument $options
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew
Register-ScheduledTask -TaskName 'Backup Proton Sync' -Action $action -Trigger $trigger -Principal $principal -Settings $settings
