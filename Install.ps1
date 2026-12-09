# Install.ps1 - registers and starts the "val-pause" scheduled task.
# Does NOT copy files: val-pause.ps1 must already be in $AppDir.
# Usage:  .\Install.ps1                               (defaults: 120 min / 24 h)
#         .\Install.ps1 -LimitMinutes 2 -LockHours 1  (test settings)
param(
    [int]$LimitMinutes = 120,
    [double]$LockHours = 24,
    # Captured BEFORE elevation so the task runs as you, even if UAC uses another admin account.
    [string]$TargetUser = "$env:USERDOMAIN\$env:USERNAME"
)

$AppDir = 'C:\ProgramData\val-pause'

$TaskName   = 'val-pause'
$MainScript = Join-Path $AppDir 'val-pause.ps1'
$lockText   = $LockHours.ToString([Globalization.CultureInfo]::InvariantCulture)

# ---------- self-elevate ----------
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$isAdmin  = ([Security.Principal.WindowsPrincipal]$identity).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host 'Requesting administrator rights...'
    $relaunchArgs = @(
        '-NoProfile', '-NoExit', '-ExecutionPolicy', 'Bypass',
        '-File', "`"$PSCommandPath`"",
        '-LimitMinutes', $LimitMinutes,
        '-LockHours', $lockText,
        '-TargetUser', "`"$TargetUser`""
    )
    Start-Process powershell.exe -Verb RunAs -ArgumentList $relaunchArgs
    exit
}

if (-not (Test-Path $MainScript)) {
    Write-Error "Cannot find $MainScript - put val-pause.ps1 there first."
    exit 1
}

# ---------- remove old task + running copy (so new settings take effect) ----------
if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
    Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
    Write-Host 'Removed existing task.'
}
Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" |
    Where-Object { $_.CommandLine -like '*\val-pause.ps1*' } |
    ForEach-Object {
        Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
        Write-Host "Stopped running val-pause (PID $($_.ProcessId))."
    }

# ---------- register task ----------
$argument = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$MainScript`" " +
            "-LimitMinutes $LimitMinutes -LockHours $lockText"

$action    = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $argument -WorkingDirectory $AppDir
$trigger   = New-ScheduledTaskTrigger -AtLogOn -User $TargetUser
$principal = New-ScheduledTaskPrincipal -UserId $TargetUser -LogonType Interactive -RunLevel Highest
$settings  = New-ScheduledTaskSettingsSet `
    -ExecutionTimeLimit ([TimeSpan]::Zero) `
    -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) `
    -MultipleInstances IgnoreNew -StartWhenAvailable

Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
    -Principal $principal -Settings $settings `
    -Description 'Limits daily Valorant playtime (val-pause).' -Force | Out-Null

Start-ScheduledTask -TaskName $TaskName
Start-Sleep -Seconds 2

$info = Get-ScheduledTask -TaskName $TaskName
Write-Host ''
Write-Host "Installed '$TaskName' for $TargetUser - limit $LimitMinutes min, lock $lockText h."
Write-Host "Task state: $($info.State)"
Write-Host "Log: $(Join-Path $AppDir 'val-pause.log')"
