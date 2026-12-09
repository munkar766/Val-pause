# Uninstall.ps1 - stops and removes the "val-pause" task and any running copy.
# Deliberately does NOT delete the folder or state.json, so reinstalling
# cannot reset your counter or an active lock.

$AppDir = 'C:\ProgramData\val-pause'

$TaskName = 'val-pause'

# ---------- self-elevate ----------
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$isAdmin  = ([Security.Principal.WindowsPrincipal]$identity).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host 'Requesting administrator rights...'
    Start-Process powershell.exe -Verb RunAs `
        -ArgumentList '-NoProfile', '-NoExit', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`""
    exit
}

# ---------- remove task ----------
if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
    Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
    Write-Host "Removed scheduled task '$TaskName'."
} else {
    Write-Host "Scheduled task '$TaskName' not found."
}

# ---------- stop running copies ----------
$procs = Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" |
    Where-Object { $_.CommandLine -like '*\val-pause.ps1*' }
foreach ($p in $procs) {
    Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
    Write-Host "Stopped val-pause process (PID $($p.ProcessId))."
}
if (-not $procs) { Write-Host 'No running val-pause process found.' }

Write-Host ''
Write-Host "Kept: $AppDir (including state.json)."
