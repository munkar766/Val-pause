Build a Windows tool (PowerShell) called val-pause that limits my daily Valorant playtime.

Behavior:
- Poll every 5 seconds for the process VALORANT-Win64-Shipping. While it runs, count seconds. Ignore sleep gaps (cap each tick at ~15s).
- At a configurable daily limit (default 120 minutes), show an alert only. NEVER close or interfere with the game while a session is in progress, no matter how far over the limit I am.
- Only after the game process exits, start a lock for a configurable number of hours (default 24). Wait a 2-minute grace period after the exit before starting the lock, so a crash and quick relaunch doesn't count as leaving.
- During the lock, if VALORANT-Win64-Shipping or VALORANT is launched, close it within ~5 seconds and show a warning with the unlock time.
- Persist state as JSON in state.json: day, playedSeconds, limitReached, lockedUntil. Reset the daily counter at midnight, unless a limit is pending (limitReached is true and the lock hasn't started yet). When the lock starts, reset playedSeconds to 0.
- Refuse to start a second instance of val-pause.

Files and setup:
- Build everything in C:\ProgramData\val-pause, including Install.ps1 and Uninstall.ps1. Keep the folder path in one variable at the top of each script. The main script is val-pause.ps1.
- Install.ps1 does NOT copy files. It only registers a scheduled task named "val-pause" that runs val-pause.ps1 from that folder: trigger at logon, hidden window, no execution time limit, allowed on battery, auto-restart if it crashes. Then it starts the task immediately. Self-elevate to admin if needed.
- Uninstall.ps1 stops the task, removes it, and closes any running val-pause process. It must NOT delete the folder or state.json, so reinstalling can't reset my limit or lock.

How to work with me:
- I'm still learning. Before each step, say what you're about to do and why. Afterwards, say what changed and what to check.
- Explain each design choice, including alternatives you rejected.
- Finish with a short test plan using a 2-minute limit and a 1-hour lock (alert appears, game keeps running, lock starts after exit, relaunch gets closed, state survives a restart).