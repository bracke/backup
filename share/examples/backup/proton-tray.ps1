# Run in Windows PowerShell -STA as the user who owns the sync state.
[CmdletBinding()]
param(
    [string]$Program = (Join-Path $env:LOCALAPPDATA 'backup\backup.exe'),
    [string]$State = (Join-Path $env:LOCALAPPDATA 'backup\sync-state'),
    [switch]$Quiet
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
if (-not (Test-Path -LiteralPath $Program -PathType Leaf)) { throw "Missing program $Program" }
if (-not (Test-Path -LiteralPath $State -PathType Container)) { throw "Missing sync state $State" }
$Program = (Get-Item -LiteralPath $Program).FullName
$State = (Get-Item -LiteralPath $State).FullName
$script:lastStatus = ''
$script:initialized = $false
$context = New-Object System.Windows.Forms.ApplicationContext
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$tray = New-Object System.Windows.Forms.NotifyIcon
$timer = New-Object System.Windows.Forms.Timer

function Update-BackupTray {
    $status = & {
        $ErrorActionPreference = 'Continue'
        & $Program --sync-status $State 2>$null
    }
    if ($LASTEXITCODE -ne 0 -or -not $status) { $status = 'No recorded sync status' }
    $paused = Test-Path -LiteralPath (Join-Path $State 'sync.paused')
    $pauseItem.Enabled = -not $paused
    $resumeItem.Enabled = $paused
    $label = if ($paused) { 'Paused' } else { ($status -split ' UTC ')[-1] }
    $tooltip = 'Proton Drive - ' + $label
    $tray.Text = $tooltip.Substring(0, [Math]::Min(63, $tooltip.Length))
    $tray.Icon = if ($paused) { [Drawing.SystemIcons]::Information }
                 elseif ($status -match 'Failed|Conflict|Queued') { [Drawing.SystemIcons]::Warning }
                 else { [Drawing.SystemIcons]::Application }
    if ($script:initialized -and -not $Quiet -and $status -ne $script:lastStatus -and
        $status -match ' UTC (Failed|Conflict|Queued|Synced)' -and
        $status -notmatch 'Synced uploads 0 downloads 0 renames 0 removals 0 conflicts 0$') {
        $tray.ShowBalloonTip(5000, 'Proton Drive', $status, [Windows.Forms.ToolTipIcon]::Info)
    }
    $script:lastStatus = $status
    $script:initialized = $true
}

function Set-BackupPause ([bool]$Enabled) {
    $command = if ($Enabled) { '--sync-pause' } else { '--sync-resume' }
    & $Program $command $State | Out-Null
    if ($LASTEXITCODE -ne 0) {
        [void][Windows.Forms.MessageBox]::Show("Failed to change sync state in $State", 'Proton Drive')
    }
    Update-BackupTray
}

try {
    $statusItem = $menu.Items.Add('Show last sync')
    $statusItem.add_Click({
        Update-BackupTray
        [void][Windows.Forms.MessageBox]::Show($script:lastStatus, 'Proton Drive')
    })
    $tray.add_DoubleClick({ $statusItem.PerformClick() })
    $pauseItem = $menu.Items.Add('Pause sync')
    $pauseItem.add_Click({ Set-BackupPause $true })
    $resumeItem = $menu.Items.Add('Resume sync')
    $resumeItem.add_Click({ Set-BackupPause $false })
    $exitItem = $menu.Items.Add('Exit tray')
    $exitItem.add_Click({ $context.ExitThread() })
    $tray.ContextMenuStrip = $menu
    Update-BackupTray
    $tray.Visible = $true
    $timer.Interval = 15000
    $timer.add_Tick({ Update-BackupTray })
    $timer.Start()
    [Windows.Forms.Application]::Run($context)
} finally {
    $timer.Stop()
    $timer.Dispose()
    $tray.Visible = $false
    $tray.Dispose()
    $menu.Dispose()
    $context.Dispose()
}
