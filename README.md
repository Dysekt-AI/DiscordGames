# Discord Games

Helps Discord **PLAY on Desktop** quests count by running a short activity Discord can detect.  
Works offline after you paste your quests export — **no Discord token stored**.

Windows only. For the easiest setup, download a release ZIP, extract it, and
double-click **`Start Discord Games.cmd`**. Release ZIPs include a portable PowerShell 7
runtime, so users do not need to install PowerShell or Windows Terminal.

Starting with v1.3.1, release packages check GitHub Releases on launch and update the app
files automatically; your quests, `data\`, `Games\` and bundled runtime are kept. If
offline, the current version launches normally. See **[Updates](#updates)**.

For a smaller menu, run `"Start Discord Games.cmd" -Compact` from Command Prompt.
It hides the banner, combines activity and quest status, and skips some routine notices
and pauses. Export warnings and stop controls remain available. The main menu checks
for changes every five seconds while idle and every second during an activity.

For design / internals, see **[HOW_IT_WORKS.md](HOW_IT_WORKS.md)**.

---

## Quick start (do this once)

### 1. Turn on Discord activity

**User Settings → Activity Privacy → Display current activity as a status message**

For Discord's **Game Variety** (and Game Time / Streaming) badges, also turn on
**User Settings → Data & Privacy → Use data to personalize my Discord experience**.

If status never shows, fully quit Discord (tray icon) and reopen.

### 2. Launch the tool

Double-click **`Start Discord Games.cmd`** in the extracted folder. This is the only file users need to launch; leave the `app\` folder beside it.

For developers using a source checkout, `Start Discord Games.cmd` also detects an installed
PowerShell 7 and falls back to the Windows PowerShell included with Windows.

That opens the menu and creates (if missing):

| File / folder | Purpose |
|---------------|---------|
| `Your_Quests.json` | Your Discord quest list (import via menu [4] or paste) |
| `data\` | Tool state (safe to delete) |
| `Games\` | Temporary stubs (auto-cleaned) |

### 3. Import your quests

**Network tab (passive observation, no token handling):**

1. Open **Discord desktop**, press **`Ctrl+Shift+I`** → **Network** tab
2. Filter: **`quests/@me`**
3. Open Quests (or refresh) until that request appears
4. Click it → **Response** → copy all JSON
5. Choose **[4] Import / refresh quests → Import from clipboard now**.

You're just reading a request Discord's client already made — no action taken on your part.

First launch shows these steps automatically. Menu **[4]** opens them again anytime. Single-quest duration is calculated automatically; no duration entry is required.

### 4. Run a quest

1. Menu **[1] Start quest game**
2. Check the quests you want (Space / A = all)
3. **Start** → leave this console open until it finishes
   *or* **Hide from list** for ones you already did
4. Claim the reward in Discord when it’s ready

That’s the whole loop: **import → [1] → wait → claim**.

---

## Menu (cheat sheet)

| Key | What |
|-----|------|
| **[1]** | **Main feature** — start or hide PLAY quests |
| **[2]** | Custom game activity (any detectable game; type `@random` for a new one) |
| **[3]** | Stop the current activity early (dimmed while nothing is running) |
| **[4]** | Guided import / refresh quests |
| **[5]** | Open the tool folder |
| **[6]** | Credits |
| **[7]** | Game Variety badge farmer — random or all unused games, 15 min+ each, unattended overnight option |
| **[0]** | Exit |

**Keys:** ↑/↓ or W/S · Enter · Space (checklist) · **Left / B / Esc** go back (**Esc** exits from the main menu) · number shortcuts

**Quests line colors:** green = fresh, yellow = over 1 hour old, red = over 6 hours old or nothing left to play. When it's red, re-import with **[4]** (it's marked *recommended*).

---

## Common questions

**Nothing on [1]?**  
Accept the quest in Discord first (must be **ENROLLED**), then re-import `Your_Quests.json` (menu [4]).

**Quest marked “can’t start”?**  
The tool matches each quest to the game ids Discord counts for it. *No Windows exe in Discord yet* means Discord lists the game but hasn’t published an exe for it to detect (common before a release), so there’s nothing to imitate; try again later. *Not detectable by Discord* means the game isn’t in Discord’s detectable list at all.

**Discord doesn’t show Playing…?**  
Activity Privacy on; full Discord restart from tray; wait a bit after start.

**Double-clicking `.ps1` opens Notepad?**  
Normal. Always use **`Start Discord Games.cmd`**.

**Can I run more than one activity?**  
No — finish the current one or use **[3] Stop**.

**Queue (2+ quests)?**  
Keep this PowerShell window open; you can minimize or move it. Quests start automatically with 30–60 seconds between games and a 30-second run buffer. Each per-game activity host is kept minimized and off the taskbar / Alt+Tab, so this console is the only window you need to watch or control (use its countdown and keys).

**Game Variety badge?**
Discord credits one **unique desktop game** only after roughly **10–15 minutes** of detected play
(15 minutes is the safe target; shorter runs show *Playing* but often do not count). Turn on
**User Settings → Data & Privacy → Use data to personalize my Discord experience**, keep the
Discord desktop app running, and allow **hours to 1–2 days** for badge counts to sync server-side.

Menu **[7]** is the badge farmer. **[7] → [1] Start badge run** picks unused games (blank
game count defaults to 3; type `all` for every unused game); games queued in
`data\badge-retry.json` are taken first in queue order, then the remaining slots are filled
with random fresh unused games. **[7] → [4] Farm all unused games (unattended overnight)**
runs every unused Windows-detectable game with no per-game prompts (it asks only minutes per
game, default 15m, then confirms once). Each game runs 15m–2h (15m default) with 30–60 s
gaps and Discord's own `renderer_js.log` is checked to confirm the stub was detected. A
100-game overnight batch at 15m plus gaps takes about 26.5 hours; leave it running and stop
with **S** (skip game) or **Q / Esc / Left / B** (stop run) from the console. The console is
the single visible window — minimize or move it to another monitor and keep it open. During
gaps, **S** skips the wait after 15 s. Sleep is blocked while the farmer runs (if Windows
rejects the request, the run warns and continues); locking the PC is fine, and closing the
console leaves only the current 15m host finishing on its own.

The next run resumes automatically: finished games are recorded in `data\spoofed-games.json`
and skipped, names already in Discord's detection log are skipped too, while skipped, stopped,
failed or interrupted games stay in `data\badge-retry.json` and are retried first. A completed
run whose bookkeeping finished while the tool was closed is reconciled on the next start
(stopped runs never add spoof history or clear retry entries), and a failed start cleans up
its stub, active marker and host file before reporting the error.
Badge credit/user profile count still syncs server-side — the log check proves Discord saw
each stub, not the profile number. Use **[7] → Set current badge game count** to save your
profile count and see tier progress: **Sampler 2 · Dabbler 5 · Enthusiast 10 · Ranger 15 ·
Explorer 20 · Adventurer 30 · Voyager 40 · Maverick 60 · Polymath 80 · Universalist 100**.
Counts 24 → 25 do not change the tier; the next step from Explorer is Adventurer at 30.

For a single run use menu **[2]** → `@random` or `.\DiscordGames.ps1 -Random -Duration 15m`.
For prompt-free farming from a terminal use `.\DiscordGames.ps1 -BadgeFarm` (blank count
means all unused games, 15m each), `.\DiscordGames.ps1 -BadgeFarm -BadgeCount 25 -Duration 20m`
(or `-BadgeCount all` for every unused game). `-Duration` accepts 15m through 2h.
To stop the entire run from a second terminal, use `.\DiscordGames.ps1 -Stop`, including between games.
Exit codes: `0` all planned games completed; `1` incomplete, stopped, skipped, failed,
empty detectable list or runtime error; `2` invalid or conflicting flags (rejected before
any `data\` / `Games\` folder, cleanup or network fetch is touched).
Games already picked are tracked in `data\spoofed-games.json` — delete that file to reset the
picker. Games already in Discord's log are skipped by **[7]**; replay a borderline short run by
searching for that game in menu **[2]**.
Discord desktop must stay open with **Data & Privacy → Use data to personalize my Discord
experience** ON. Badge counts sync server-side (hours, sometimes 1–2 days).

**Share this folder?**  
Yes. Don’t share your filled-in `Your_Quests.json` (account-linked). Everyone exports their own.

**How do updates work?**

Starting with v1.3.1, extracted release packages check GitHub Releases each time **`Start Discord Games.cmd`** runs. If a newer version exists, the small update package is downloaded and installed before the app starts, and the version appears in the window title/banner. Quest exports, `data\`, `Games\` and the bundled PowerShell runtime are preserved. If GitHub is unreachable or an update fails, the current version starts normally. Installs from v1.2.0 or older need one manual download: extract the new release ZIP over the old folder. On first launch the old `Your_Quests.json` (or `quests.json`), its `.bak` and `data\` move into `app\` without overwriting anything there, and the old `Launch.cmd` is replaced by a forwarder to `Start Discord Games.cmd`, so existing shortcuts keep working. Later releases install automatically. Source checkouts do not auto-update — use `git pull`.

**Using a source checkout?** (optional)

```powershell
winget install Microsoft.PowerShell
```

Release downloads already include PowerShell 7 and do not need this step.

---

## If something’s wrong

| Problem | Fix |
|---------|-----|
| No PLAY quests | Re-import `Your_Quests.json` (menu [4]); accept the quest in Discord |
| Status not showing | Activity Privacy; restart Discord from tray |
| Scripts / policy errors | Use **`Start Discord Games.cmd`** (bypasses execution policy) |
| Stuck activity | **[3] Stop** |
| Badge count didn't move | Set **Data & Privacy → Use data to personalize my Discord experience** ON; play each game 15+ min; wait for server sync (hours to 1–2 days); check **[7] → Check Discord detection log** |
| Badge farmer says no unused games | Delete `data\spoofed-games.json` to reset the picker, or replay a game from **[2]** (games in `data\badge-retry.json` are retried first, in queue order) |
| Overnight farm stopped or PC slept | Keep the console open; sleep is blocked during a badge run (if Windows refuses the request, the run warns and continues). Rerun **[7] → [4]** to resume — completed games are skipped and unfinished ones in `data\badge-retry.json` are retried first. Completed deferred runs are reconciled automatically on the next start |
| Messy `Games\` folder | Stubs are cleaned up after runs when no process is using them; to clear one by hand, delete only folders that contain `.discordgames-stub`, while nothing is running |

---

## What’s in the box

| Shipped (repo) | Created on first run (yours / local only) |
|----------------|-------------------------------------------|
| `DiscordGames.ps1` | `Your_Quests.json` |
| `Start Discord Games.cmd` | `data\` |
| `VERSION` | `Games\` |
| `runtime\pwsh\` (release ZIP only) | |
| `README.md` | |
| `HOW_IT_WORKS.md` | |
| `.gitignore` | |

Release ZIPs expose only `Start Discord Games.cmd`, a short `README.md`, and `app\` (which includes `app\AutoUpdate.ps1` and `app\VERSION`). The script, runtime, technical docs, and generated user data live under `app\`. Source checkouts retain the script at the repository root.

Runtime files stay in the application folder (nothing under AppData). They’re gitignored so personal data doesn’t get committed.

---

## Terminal (optional)

```powershell
cd path\to\DiscordGames
& '.\Start Discord Games.cmd'
# or:
pwsh -NoProfile -ExecutionPolicy Bypass -File .\DiscordGames.ps1
pwsh -File .\DiscordGames.ps1 -Stop
pwsh -File .\DiscordGames.ps1 -Random -Duration 15m
pwsh -File .\DiscordGames.ps1 -BadgeFarm
pwsh -File .\DiscordGames.ps1 -BadgeFarm -BadgeCount 25 -Duration 20m
```

`-BadgeFarm` without `-BadgeCount` runs every unused game; `-BadgeCount N` runs `N` games
(retry-queued games first); `-Duration` accepts `15m`–`2h` and defaults to `15m`. Exit codes:
`0` all planned games completed, `1` incomplete/stopped/failed/empty list or runtime error,
`2` invalid or conflicting flags (rejected before creating `data\` / `Games\` or fetching
anything).

---

More detail (activity detection, queues, file layout, CLI flags): **[HOW_IT_WORKS.md](HOW_IT_WORKS.md)**

## Updates

Release packages check `https://api.github.com/repos/Dysekt-AI/DiscordGames/releases/latest`
on launch with Windows PowerShell before the bundled app starts. Newer versions download the
small `DiscordGames-<version>-update-win-<arch>.zip` asset (or the full release ZIP as a
fallback), replace app files and `README.md`, then open the new version immediately. Your
`Your_Quests.json`, `data\`, `Games\`, `*.json.bak` backups and bundled runtime are never
overwritten by an update. Offline launches and failed checks continue with the installed
version. Auto-updates begin with v1.3.1: users on v1.2.0 or older download the release once and
extract it over their old folder (their quests and data\ move into pp\ on first launch),
then later releases update automatically. Source checkouts are not auto-updated.

## Building a release ZIP

Maintainers bump `VERSION` and create the user-ready package with the pinned portable
PowerShell runtime:

```powershell
pwsh -NoProfile -File .\tools\Build-Release.ps1
```

This writes a full package and a lightweight auto-update package to `release\` (ignored by
Git):
- `DiscordGames-<version>-win-<arch>.zip` — complete first-install package with runtime
- `DiscordGames-<version>-update-win-<arch>.zip` — app/docs updater asset used on launch

It contains no `Your_Quests.json`, user data, or runtime state. Attach both ZIPs to the
matching GitHub Release (`v<version>`).

---

## Credits

**Built by [DysektAI](https://github.com/DysektAI)** · [DysektAI.com](https://DysektAI.com/)

Special thanks to **[Err0rCZE](https://github.com/ErrorCZE)** ([TarkovBot.eu](https://tarkovbot.eu/)) for sharing the information and details that made this approach possible — and for helping DysektAI ship something this simple to use.
