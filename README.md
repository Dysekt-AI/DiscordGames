# Discord Games

Helps Discord **PLAY on Desktop** quests count by running a short activity Discord can detect.  
Works offline after you paste your quests export — **no Discord token stored**.

Windows only. For the easiest setup, download a release ZIP, extract it, and
double-click **`Start Discord Games.cmd`**. Release ZIPs include a portable PowerShell 7
runtime, so users do not need to install PowerShell or Windows Terminal.

For a smaller menu, run `"Start Discord Games.cmd" -Compact` from Command Prompt.
It hides the banner, combines activity and quest status, and skips some routine notices
and pauses. Export warnings and stop controls remain available. The main menu checks
for changes every five seconds while idle and every second during an activity.

For design / internals, see **[HOW_IT_WORKS.md](HOW_IT_WORKS.md)**.

---

## Quick start (do this once)

### 1. Turn on Discord activity

**User Settings → Activity Privacy → Display current activity as a status message**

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
3. **Start** → leave the activity window open until it finishes
   *or* **Hide from list** for ones you already did
4. Claim the reward in Discord when it’s ready

That’s the whole loop: **import → [1] → wait → claim**.

---

## Menu (cheat sheet)

| Key | What |
|-----|------|
| **[1]** | **Main feature** — start or hide PLAY quests |
| **[2]** | Custom game activity (any detectable game) |
| **[3]** | Stop the current activity early (dimmed while nothing is running) |
| **[4]** | Guided import / refresh quests |
| **[5]** | Open the tool folder |
| **[6]** | Credits |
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
Keep the PowerShell window open; you can minimize it. Quests start automatically with 30–60 seconds between games and a 30-second run buffer. Activity windows start minimized (restoring one shows a small 330×175 window); if Discord stops counting, restore it.

**Share this folder?**  
Yes. Don’t share your filled-in `Your_Quests.json` (account-linked). Everyone exports their own.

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
| Messy `Games\` folder | Stubs are cleaned up after runs when no process is using them; to clear one by hand, delete only folders that contain `.discordgames-stub`, while nothing is running |

---

## What’s in the box

| Shipped (repo) | Created on first run (yours / local only) |
|----------------|-------------------------------------------|
| `DiscordGames.ps1` | `Your_Quests.json` |
| `Start Discord Games.cmd` | `data\` |
| `runtime\pwsh\` (release ZIP only) | `Games\` |
| `README.md` | |
| `HOW_IT_WORKS.md` | |
| `.gitignore` | |

Release ZIPs expose only `Start Discord Games.cmd`, a short `README.md`, and `app\`. The script, runtime, technical docs, and generated user data live under `app\`. Source checkouts retain the script at the repository root.

Runtime files stay in the application folder (nothing under AppData). They’re gitignored so personal data doesn’t get committed.

---

## Terminal (optional)

```powershell
cd path\to\DiscordGames
& '.\Start Discord Games.cmd'
# or:
pwsh -NoProfile -ExecutionPolicy Bypass -File .\DiscordGames.ps1
pwsh -File .\DiscordGames.ps1 -Stop
```

---

More detail (activity detection, queues, file layout, CLI flags): **[HOW_IT_WORKS.md](HOW_IT_WORKS.md)**

## Building a release ZIP

Maintainers can create a user-ready package with the pinned portable PowerShell
runtime:

```powershell
pwsh -NoProfile -File .\tools\Build-Release.ps1
```

The package is written to `release\` and is ignored by Git. It contains no
`Your_Quests.json`, user data, or runtime state.

---

## Credits

**Built by [DysektAI](https://github.com/DysektAI)** · [DysektAI.com](https://DysektAI.com/)

Special thanks to **[Err0rCZE](https://github.com/ErrorCZE)** ([TarkovBot.eu](https://tarkovbot.eu/)) for sharing the information and details that made this approach possible — and for helping DysektAI ship something this simple to use.
