# val-pause.ps1 - limits daily Valorant playtime.
# Runs hidden from the "val-pause" scheduled task (see Install.ps1).
param(
    [int]$LimitMinutes = 120,   # daily limit before the alert
    [double]$LockHours = 24     # lock length, starts after the game exits
)

$AppDir = 'C:\ProgramData\val-pause'

$StateFile           = Join-Path $AppDir 'state.json'
$LogFile             = Join-Path $AppDir 'val-pause.log'
$HistoryFile         = Join-Path $AppDir 'playtime-history.csv'   # your playtime record, never reset
$GameProcess         = 'VALORANT-Win64-Shipping'              # counts as "playing"
$BlockedProcesses    = @('VALORANT-Win64-Shipping', 'VALORANT') # closed during a lock
$PollSeconds         = 5
$MaxTickSeconds      = 15     # cap per tick, so sleep/hibernate gaps are not counted
$GraceSeconds        = 120    # wait after exit before locking (crash + relaunch)
$WarnThrottleSeconds = 60     # at most one "locked" popup per minute

# ---------- helpers ----------

function Write-Log([string]$Message) {
    try {
        if ((Test-Path $LogFile) -and (Get-Item $LogFile).Length -gt 1MB) {
            Move-Item $LogFile "$LogFile.old" -Force
        }
        $line = '{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
        Add-Content -Path $LogFile -Value $line -Encoding UTF8
    } catch { }
}

# Shows a message box in a SEPARATE hidden process, so the main loop never
# waits for someone to click OK.
function Show-Popup([string]$Text, [string]$Icon = 'Information') {
    $safeText = $Text -replace "'", "''"
    $code = @"
Add-Type -AssemblyName System.Windows.Forms
[System.Windows.Forms.MessageBox]::Show('$safeText', 'val-pause', 'OK', '$Icon', 'Button1', 'DefaultDesktopOnly') | Out-Null
"@
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code))
    try {
        Start-Process powershell.exe -WindowStyle Hidden `
            -ArgumentList '-NoProfile', '-WindowStyle', 'Hidden', '-EncodedCommand', $encoded
    } catch {
        Write-Log "Popup failed: $_"
    }
}

function New-State {
    [pscustomobject]@{
        day           = (Get-Date).ToString('yyyy-MM-dd')
        playedSeconds = 0
        limitReached  = $false
        lockedUntil   = $null
    }
}

function Read-State {
    if (Test-Path $StateFile) {
        try {
            $s = Get-Content $StateFile -Raw | ConvertFrom-Json
            $locked = $null
            if ($s.lockedUntil) { $locked = $s.lockedUntil }
            return [pscustomobject]@{
                day           = [string]$s.day
                playedSeconds = [double]$s.playedSeconds
                limitReached  = [bool]$s.limitReached
                lockedUntil   = $locked
            }
        } catch {
            Write-Log "state.json unreadable ($_) - starting fresh."
        }
    }
    return New-State
}

# Write to a temp file, then swap it in, so a crash mid-write can't corrupt state.json.
function Save-State($State) {
    $json = $State | ConvertTo-Json
    $tmp = "$StateFile.tmp"
    Set-Content -Path $tmp -Value $json -Encoding UTF8
    Move-Item -Path $tmp -Destination $StateFile -Force
    return $json
}

# History: hashtable of 'yyyy-MM-dd' -> seconds played that calendar day.
function Read-History {
    $h = @{}
    if (Test-Path $HistoryFile) {
        try {
            foreach ($row in Import-Csv $HistoryFile) {
                if ($row.Date) { $h[[string]$row.Date] = [double]$row.Minutes * 60 }
            }
        } catch {
            # Keep the damaged file instead of silently overwriting it.
            Copy-Item $HistoryFile "$HistoryFile.bad" -Force -ErrorAction SilentlyContinue
            Write-Log "playtime-history.csv unreadable ($_) - saved as .bad, starting a new one."
            $h = @{}
        }
    }
    return $h
}

# Adds a 0 row for every finished day with no playtime, from the first recorded
# day up to yesterday. Returns $true if it added anything.
function Add-MissingDays($History, [datetime]$Today) {
    if ($History.Count -eq 0) { return $false }
    $inv   = [Globalization.CultureInfo]::InvariantCulture
    $first = $History.Keys | Sort-Object | Select-Object -First 1
    $day   = [datetime]::ParseExact($first, 'yyyy-MM-dd', $inv)
    $added = $false
    while ($day -lt $Today.Date) {
        $key = $day.ToString('yyyy-MM-dd')
        if (-not $History.ContainsKey($key)) {
            $History[$key] = 0
            $added = $true
        }
        $day = $day.AddDays(1)
    }
    return $added
}

# Same safe write as Save-State: temp file first, then swap it in.
function Save-History($History) {
    $inv   = [Globalization.CultureInfo]::InvariantCulture
    $lines = @('Date,Minutes')
    foreach ($d in ($History.Keys | Sort-Object)) {
        $lines += '{0},{1}' -f $d, ([math]::Round($History[$d] / 60, 1)).ToString($inv)
    }
    $tmp = "$HistoryFile.tmp"
    Set-Content -Path $tmp -Value $lines -Encoding UTF8
    Move-Item -Path $tmp -Destination $HistoryFile -Force
}

# lockedUntil is stored as text like 2026-12-10T21:30:00.0000000+05:00
function ConvertTo-LockTime($Value) {
    if (-not $Value) { return $null }
    if ($Value -is [datetime]) { return $Value }
    try {
        return [datetime]::Parse([string]$Value,
            [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::RoundtripKind)
    } catch {
        Write-Log "Unreadable lockedUntil '$Value' - ignoring it."
        return $null
    }
}

# ---------- single instance ----------

$createdNew = $false
try {
    $mutex = New-Object System.Threading.Mutex($true, 'Global\val-pause', [ref]$createdNew)
} catch {
    # Access denied usually means another (elevated) copy already owns it.
    $createdNew = $false
}
if (-not $createdNew) {
    Write-Log 'Another val-pause instance is already running - exiting.'
    exit 0
}

# ---------- main loop ----------

$limitSeconds = $LimitMinutes * 60
$state        = Read-State
$lastSaved    = ''
$history      = Read-History
$historyDirty = $false     # true when there is unsaved playtime
$lastHistMin  = $null      # last whole minute written to the CSV
$filledDay    = ''         # last date on which missing days were filled in
$lastTick     = Get-Date
$graceStart   = $null
$lastWarn     = [datetime]::MinValue

Write-Log ("Started (limit {0} min, lock {1} h). day={2} played={3}s limitReached={4} lockedUntil={5}" -f `
    $LimitMinutes, $LockHours, $state.day, [int]$state.playedSeconds, $state.limitReached, $state.lockedUntil)

try {
    while ($true) {
        Start-Sleep -Seconds $PollSeconds
        try {
            $now   = Get-Date
            $delta = ($now - $lastTick).TotalSeconds
            if ($delta -gt $MaxTickSeconds) { $delta = $MaxTickSeconds }  # slept/hibernated
            if ($delta -lt 0) { $delta = 0 }                               # clock moved back
            $lastTick = $now
            $today    = $now.ToString('yyyy-MM-dd')

            $running     = $false
            $lockedUntil = ConvertTo-LockTime $state.lockedUntil
            $pending     = $state.limitReached -and -not $lockedUntil

            # 1. Midnight reset (skipped while a limit is waiting for its lock).
            if ($state.day -ne $today -and -not $pending) {
                Write-Log "New day ($today) - counter reset (was $([int]$state.playedSeconds)s)."
                $state.day           = $today
                $state.playedSeconds = 0
                $state.limitReached  = $false
            }

            # 2. Lock expiry.
            if ($lockedUntil -and $now -ge $lockedUntil) {
                Write-Log 'Lock expired - Valorant allowed again.'
                $state.lockedUntil = $null
                $lockedUntil       = $null
            }

            if ($lockedUntil) {
                # 3. LOCKED: close the game if it starts.
                $procs = Get-Process -Name $BlockedProcesses -ErrorAction SilentlyContinue
                if ($procs) {
                    $names = ($procs | ForEach-Object { $_.ProcessName }) -join ', '
                    $procs | Stop-Process -Force -ErrorAction SilentlyContinue
                    Write-Log "Locked - closed: $names"
                    if (($now - $lastWarn).TotalSeconds -ge $WarnThrottleSeconds) {
                        $lastWarn = $now
                        Show-Popup ("Valorant is locked until {0}.`n`nIt was closed automatically." -f `
                            $lockedUntil.ToString('dddd HH:mm')) 'Warning'
                    }
                }
            } else {
                $running = [bool](Get-Process -Name $GameProcess -ErrorAction SilentlyContinue)

                if ($running) {
                    # 4. PLAYING: count time. Never close the game here.
                    if ($graceStart) {
                        Write-Log 'Game relaunched during grace period - no lock yet.'
                        $graceStart = $null
                    }
                    $state.playedSeconds = [math]::Round($state.playedSeconds + $delta, 1)

                    # Playtime record: real calendar date, never reset by locks.
                    if (-not $history.ContainsKey($today)) { $history[$today] = 0 }
                    $history[$today] += $delta
                    $historyDirty = $true

                    if (-not $state.limitReached -and $state.playedSeconds -ge $limitSeconds) {
                        $state.limitReached = $true
                        Write-Log "Limit reached ($LimitMinutes min)."
                        $msg = ("You've reached your {0}-minute Valorant limit for today.`n`n" +
                            "Finish your game. When you close Valorant, a {1}-hour lock starts.") -f $LimitMinutes, $LockHours
                        Show-Popup $msg
                    }
                } elseif ($state.limitReached) {
                    # 5. EXITED after limit: grace period, then lock.
                    if (-not $graceStart) {
                        $graceStart = $now
                        Write-Log "Game closed after limit - lock starts in $GraceSeconds s unless relaunched."
                    } elseif (($now - $graceStart).TotalSeconds -ge $GraceSeconds) {
                        $until = $now.AddHours($LockHours)
                        $sessionMin = [math]::Round($state.playedSeconds / 60, 1)   # capture before reset
                        $state.lockedUntil   = $until.ToString('o')
                        $state.playedSeconds = 0
                        $state.limitReached  = $false
                        $state.day           = $today
                        $graceStart          = $null
                        Write-Log "Lock started until $($state.lockedUntil) (played $sessionMin min before this lock)."
                        Show-Popup ("Valorant is now locked until {0}." -f $until.ToString('dddd HH:mm'))
                    }
                }
            }

            # 6. Save only when something changed (avoids a disk write every 5 s when idle).
            $json = $state | ConvertTo-Json
            if ($json -ne $lastSaved) { $lastSaved = Save-State $state }

            # Once per date (and at startup): record 0 for days without play.
            if ($filledDay -ne $today) {
                if (Add-MissingDays $history $now) { $historyDirty = $true }
                $filledDay = $today
            }

            # 7. Save history once per new whole minute, and when the game stops.
            if ($historyDirty) {
                $wholeMin = [math]::Floor($history[$today] / 60)
                if ($wholeMin -ne $lastHistMin -or -not $running) {
                    try {
                        Save-History $history
                        $historyDirty = $false
                        $lastHistMin  = $wholeMin
                    } catch {
                        Write-Log "Could not save playtime history (open in Excel?): $_ - will retry."
                    }
                }
            }
        } catch {
            Write-Log "Tick error: $_"
        }
    }
} catch {
    Write-Log "Fatal error: $_"
    exit 1   # non-zero so the scheduled task treats it as a failure and restarts it
} finally {
    if ($mutex) { try { $mutex.ReleaseMutex() } catch { } }
}
