# val-pause

val-pause limits how long you play Valorant each day. It runs in the background on Windows, counts the time the game is open, and shows an alert when you reach your daily limit. It never closes a game you are playing. After you quit, it starts a lock (24 hours by default), and if you open Valorant during the lock, it closes the game within about 5 seconds.

## Evidence

**Note:** Before val-pause, I usually played 2 to 3 hours a day (my own estimate, from before I started tracking). My goal is about 1 hour a day, and I lowered my limit from 2 hours after day 1. On 10 of these 16 days, I played 90 minutes or less, including 3 days with no play at all.

This is my own playtime from December 9 to December 24, 2026, analysed in [`val-analysis.ipynb`](val-analysis.ipynb).

![Scatter plot with a trend line of minutes of Valorant played per day, December 9 to 24, 2026](newplot.png)

The horizontal axis counts days from December 9 (day 0). The trend line holds steady at about 1 hour 20 minutes.

| Statistic | Value |
|---|---|
| Days | 16 |
| Mean | 78.7 minutes |
| Standard deviation | 48.5 minutes |
| Minimum | 0 minutes |
| 25th percentile | 63.3 minutes |
| Median | 85.2 minutes |
| 75th percentile | 103.6 minutes |
| Maximum | 173.6 minutes |

December 10, 17 and 23 had no recorded playtime, so I added them to the data as 0 minutes. They are included in the statistics above. A day can go over the limit because val-pause never closes a game in progress.

## Requirements

- Windows 10 or 11
- Windows PowerShell 5.1, which ships with Windows
- Administrator rights, needed to install the scheduled task

## How it works

The script checks every 5 seconds for the process `VALORANT-Win64-Shipping`, which exists only while the game itself is open. Time spent in the Riot Client does not count.

1. While the game runs, the script adds the time since the last check to the day's total. Each check adds at most 15 seconds, so time the PC spends asleep is not counted.
2. When the total reaches the limit (120 minutes by default), it shows one alert. The game keeps running no matter how far past the limit you go.
3. When you close the game after reaching the limit, it waits 2 minutes. If you reopen the game in that window, for example after a crash, the session continues and the wait starts over the next time you quit.
4. Once the game has been closed for 2 minutes, the lock starts. During the lock the script closes `VALORANT-Win64-Shipping` and `VALORANT` whenever they appear and shows the unlock time.
5. When the lock ends, the counter starts again from zero.

The counter resets at midnight. If you have reached the limit but the lock has not started yet, the midnight reset waits, so playing past midnight does not cancel the lock.

Only one copy of the script runs at a time. A second copy exits immediately.

## Install

The scripts must be in `C:\ProgramData\val-pause`. The installer does not copy files. It registers a scheduled task that runs the script from that folder.

```powershell
git clone https://github.com/munkar766/val-pause.git C:\ProgramData\val-pause
cd C:\ProgramData\val-pause
.\Install.ps1
```

`Install.ps1` asks for administrator rights if it does not have them. It creates a task named `val-pause` that starts when you log on, runs in a hidden window with no time limit, keeps running on battery, and restarts within a minute if it crashes. The task starts right away, so you do not need to log off.

If PowerShell refuses to run scripts on your system, run the installer this way:

```powershell
powershell -ExecutionPolicy Bypass -File .\Install.ps1
```

## Change the limit or lock length

Run the installer again with the values you want. The limit is in minutes and the lock is in hours. Any option you leave out goes back to its default.

```powershell
.\Install.ps1 -LimitMinutes 60                # 60 minute limit, 24 hour lock
.\Install.ps1 -LockHours 12                   # 120 minute limit, 12 hour lock
.\Install.ps1 -LimitMinutes 90 -LockHours 8
```

Reinstalling restarts the script with the new settings. A lock that is already active keeps its original end time.

To see the current settings:

```powershell
(Get-ScheduledTask val-pause).Actions.Arguments
```

## Uninstall

```powershell
.\Uninstall.ps1
```

This stops and removes the task and closes the running script. It leaves the folder and `state.json` in place, so reinstalling picks up any active lock.

## Files

| File | Purpose |
|---|---|
| `val-pause.ps1` | The background script |
| `Install.ps1` | Registers and starts the scheduled task |
| `Uninstall.ps1` | Stops and removes the task |
| `state.json` | Created at runtime. The counter for the current limit and the lock end time |
| `playtime-history.csv` | Created at runtime. Minutes played on each calendar day. Never reset |
| `val-pause.log` | Created at runtime. One line per event, such as the limit being reached or the game being closed. Moves to `val-pause.log.old` at 1 MB |

`.gitignore` excludes the runtime files, so your playtime data stays off GitHub.

`state.json` looks like this:

```json
{
    "day":  "2026-12-09",
    "playedSeconds":  0,
    "limitReached":  false,
    "lockedUntil":  "2026-12-10T20:44:12.3747690+06:00"
}
```

`playedSeconds` is the counter the limit uses, and it resets to 0 when a lock starts. For the time you actually played, read `playtime-history.csv`. `lockedUntil` is `null` when there is no lock.

The task writes these files with administrator rights, so you need an editor running as administrator to change them by hand.

## Testing

Install with a short limit and lock:

```powershell
.\Install.ps1 -LimitMinutes 2 -LockHours 1
```

1. Play for more than 2 minutes. An alert appears and the game keeps running.
2. Close the game and wait 2 minutes. A lock notice appears, and `state.json` shows a `lockedUntil` time one hour ahead.
3. Open Valorant. It closes within about 5 seconds and a warning shows the unlock time.
4. Restart the PC and open Valorant again. The lock still applies.

`val-pause.log` records each of these steps. When you finish, run `.\Install.ps1` to return to the defaults.


