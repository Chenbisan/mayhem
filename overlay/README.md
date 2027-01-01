# Mayhem overlay (Windows)

While a game is running, the overlay watches for the augment pick screen. When offers appear (3 or 4), each card gets a glowing frame in its tier colour, a tier badge on its top edge (best pick starred) and its op.gg rank near the bottom. For the whole game, a slim bar at the top centre shows your champion's 8 most built finished items and 3 boot options, each with its Blitz tier (op.gg has no buy percentages for Mayhem). It's all the same data as the site. It updates after a reroll and hides once you've picked. If you level past an augment level and pick the offer later (back at base), it keeps looking until the offer shows. No key press needed; **F8** forces a scan if it missed one.

## Set up
1. Download the zip from the link at the bottom of the site: https://chenbisan.github.io/mayhem/overlay/MayhemOverlay.zip
2. Right-click the zip, choose Properties, tick **Unblock**, click OK, then choose Extract All. Unblocking the zip first means everything extracted from it is unblocked too; Windows blocks scripts downloaded from the web until you do.
3. Set League's Window Mode to **Borderless**. The panel can't draw over exclusive Fullscreen.

## Use
- Double-click `Start-MayhemOverlay.cmd`. A tray icon appears.
- In game, the panel appears by itself on the augment screen and hides after you pick.
- It reads the screen only around augment levels (3, 7, 11, 15, and 21 on some map themes; set by `$AugmentLevels`): once a second from reaching the level until you've picked, for at most 2 min if no offer shows up. Otherwise it checks your level every 2 s through the local game API (no screen reads), and outside a game whether one started every 5 s.
- Quit from the tray icon: right-click it, then **Exit**. It doesn't start with Windows; to have it start and stop with each game, see below.

## Start with each game (optional)
Download the separate auto-start zip (https://chenbisan.github.io/mayhem/overlay/MayhemOverlay-AutoStart.zip), extract it into the same folder as the overlay, then double-click `Install-AutoStart.cmd` once and approve the admin prompt. From then on the overlay starts when a game launches and closes when the game ends. Nothing runs between games, not even with the client open: Windows' Task Scheduler starts it.

How it works: the setup turns on Windows' "Audit Process Creation" policy, so Windows logs an event when a program starts. It then creates a scheduled task, "Mayhem overlay (with League game)", triggered by that event for the game (`Game\League of Legends.exe`) only.

- **Where it runs from:** setup copies the overlay to `%LOCALAPPDATA%\MayhemOverlay` and runs it from there, so the folder you extracted to can be anywhere, mapped drives included.
- **After downloading a new version, or reinstalling League somewhere else:** run `Install-AutoStart.cmd` again.
- **Not starting?** Run `Check-AutoStart.cmd` and send the output.
- **Undo:** run `Uninstall-AutoStart.cmd`. It removes the task and the local copy, and turns the audit policy back off if the setup had turned it on.
- **Finding League:** if League isn't installed in `C:\Riot Games\League of Legends`, have the client open when you run the setup so it can find it.

## How it works
- **Champion:** read from Riot's local Live Client Data API (`127.0.0.1:2999`), the official read-only endpoint League serves during a game.
- **Offers:** read with Windows' built-in text recognition from a screenshot of the middle of the screen. The overlay doesn't read or touch game memory.
- **Item icons:** from Riot Data Dragon.
- **Tiers and builds:** fetched from this site's data (`chenbisan.github.io/mayhem/data`), so the overlay always matches the site after an update.
- No installs: it uses only Windows PowerShell 5.1 and the .NET that ship with Windows 10 and 11.

## If it doesn't read the offers
Run these from a PowerShell window in the folder.

```powershell
# On the augment screen: saves what F8 captures to your Desktop and prints what it read
powershell -STA -ExecutionPolicy Bypass -File .\MayhemOverlay.ps1 -Calibrate
```

```powershell
# Outside a game: test against a full-screen screenshot (PNG); also saves shot-overlay.png with the frames drawn on
powershell -STA -ExecutionPolicy Bypass -File .\MayhemOverlay.ps1 -Image .\shot.png -Champion jinx
```

You can change these settings at the top of the script:

| Setting | What it does |
|---|---|
| `$HotkeyName` | The scan key |
| `$Region` | The capture area, as fractions of the screen |
| `$MinScore` | How strictly text must match an augment name |
| `$ShowSeconds` | How long status messages (e.g. "Not in a game") stay up |

If OCR fails, add **English** under Settings > Time & language > Language & region.
