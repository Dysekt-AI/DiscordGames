# Discord Games

Interactive helper for Discord **PLAY quests** and optional **Playing… activity**.

**Primary goal:** pick an unfinished `PLAY_ON_DESKTOP` quest from your local export and run a detectable process for that game long enough for Discord to count it.

Everything lives in one PowerShell script. Prefer **PowerShell 7** (`pwsh`) when installed; falls back to Windows PowerShell 5.1 if needed.

All paths are resolved from the script’s own folder, so you can move or share this project freely on Windows.

---

## Folder layout

```
DiscordGames/                 # Repo ships:
  DiscordGames.ps1            #   all logic
  Launch.cmd                  #   double-click entry (no .ps1 association needed)
  README.md                   #   this file
  .gitignore                  #   keeps user data out of git

# Created on first run (gitignored — not in the repo):
  Launch.lnk                  # Optional nicer shortcut (uses pwsh when available)
  Your_Quests.json            # Placeholder → you paste Discord quests/@me here
  data/                       # Tool runtime state (safe to delete; rebuilt)
  Games/                      # Temporary activity stubs (auto-cleaned after full runs)
```

---

## Quick start

### Open the menu

1. **Double-click `Launch.cmd`** (always works — does not need `.ps1` associated with PowerShell)
2. Or **double-click `Launch.lnk`** after the first run (nicer icon; rewritten for this PC)
3. Or terminal:

```powershell
cd path\to\DiscordGames
pwsh -NoProfile -ExecutionPolicy Bypass -File .\DiscordGames.ps1
```

`Launch.cmd` finds PowerShell 7 (`pwsh`) when installed, otherwise Windows PowerShell 5.1, and runs the script with `-ExecutionPolicy Bypass`. You never have to set a default app for `.ps1` to use Discord Games.

### Discord setting required for activity

**User Settings → Activity Privacy → Display current activity as a status message**

If presence doesn’t show, fully quit Discord (system tray) and reopen.

---

## Menu options

| Option | Role | What it does |
|--------|------|----------------|
| **[1] Start quest game** | **Primary** | Multi-select remaining PLAY quests → start one / queue many / mark complete |
| **[2] Browse active quests** | Primary | List desktop-relevant active/unfinished quests (PLAY / WATCH / ACTIVITY notes) |
| **[3] Stop current activity** | Primary | Stop running activity + timer (dimmed when nothing is running) |
| **[4] Free game activity (misc / any game)** | Misc | Search **any** detectable game and start status — not quest-driven (Custom RPC covers most of this use-case) |
| **[5] Search games only (no launch)** | Misc | Search detectable apps without launching |
| **[6] How to update Your_Quests.json** | Help | Export instructions |
| **[7] Open tool folder** | Help | Open this folder in Explorer |
| **[0] Exit** | | Quit |

### Keyboard navigation

Menus support:

| Key | Action |
|-----|--------|
| **↑ / ↓** or **W / S** | Move selection |
| **Enter** | Select |
| **B** / **Esc** | Back (where available) |
| **1–9 / 0** | Still work as shortcuts |

Highlighted row is inverted (cyan background).

At free-text prompts (duration, search): **`B` / `back`** returns without quitting.

### Typical path

1. Keep `Your_Quests.json` fresh (menu **6**)
2. **[1] Start quest game**
3. **Select quests** in the checklist (one, some, or all)
4. Choose **Start** or **Mark completed**
5. Leave the window open if running a queue
6. Claim in Discord

### Selecting quests (checklist)

Under **[1]** you always see the remaining PLAY quests first:

| Key | Action |
|-----|--------|
| **↑ / ↓** or **W / S** | Move cursor |
| **Space** | Toggle check on highlighted quest |
| **A** | Select **all** |
| **N** | Select **none** |
| **Enter** | Continue with selection (if none checked, uses the highlighted row) |
| **B / Esc** | Back to main menu |

Then pick an action:

| Action | Result |
|--------|--------|
| **Start this/these quest(s)** | One quest → single run; multiple → queue with random **3–7 min** gaps |
| **Mark completed (hide)** | Shows what will be hidden, asks **y/N** confirm — never auto-hides without confirmation |
| **Back to selection** | Return to the checklist |

**Queue behavior (when 2+ quests started):**

1. Run activity for `target remaining + random 30s–3m`
2. Wait until that process exits
3. Mark done locally
4. Idle **random 3–7 minutes**
5. Next quest…

**Leave this PowerShell window open** during a queue. Closing it cancels the queue (an already-started activity may keep running until its timer or **[3] Stop**).

While a single quest is running, **Enter / B / Esc** returns to the menu **without** stopping the activity. Use **[3] Stop** to end it early.

### Only one activity at a time

If an activity is already running, the tool **blocks** starting another (quest, free activity, queue, or CLI `-Game`). It does **not** kill the current one to make room. Wait for it to finish, or use **[3] Stop** / `.\DiscordGames.ps1 -Stop`.

---

## [1] Start quest game vs [4] Free game activity

### [1] Start quest game — **main feature**

**Purpose:** work on a real **PLAY_ON_DESKTOP** quest from your export.

**List includes only quests that are:**

- `PLAY_ON_DESKTOP`
- **ENROLLED** (you already accepted the quest in Discord)
- **not completed**
- **not expired**
- in the active time window
- a real game app (not the generic “Discord” advertising app)

**ENROLLED vs AVAILABLE:** Discord only tracks playtime after you accept a quest.  
`ENROLLED` = accepted (`user_status.enrolled_at` set). `AVAILABLE` = visible but not accepted yet — accept it in Discord’s Quests UI, re-export `Your_Quests.json`, then use **[1]**.

**Duration:** remaining target + **random buffer 30 seconds – 3 minutes** (re-rolled every run).

**Completion hiding:** after a **full timed run** finishes (or you manually mark done), the quest is stored in
`data\quests.completed.json` and removed from **[1]** without needing a fresh Discord export yet.
Stopping early does **not** hide the quest. Re-export `Your_Quests.json` whenever Discord’s real state changes so the offline snapshot stays honest.

**Use when:** you care about quest progress / orbs / rewards.

### [4] Free game activity — **misc**

**Purpose:** set “Playing &lt;any detectable game&gt;” with no quest requirement.

**List:** free-text search over Discord’s public detectable apps.

**Use when:** rare cases where you still want process-based detection without a quest.

**Note:** for plain custom status text / flexible RPC, tools like **CustomRPC** are usually a better fit. This option exists only as a lightweight extra; the product focus is quests.

### Side-by-side

| | **[1] Start quest game** | **[4] Free game activity** |
|--|--------------------------|----------------------------|
| Priority | Primary | Misc / optional |
| Source | `Your_Quests.json` PLAY quests only | Any searchable detectable game |
| Needs export | Yes | No |
| Duration jitter | Yes (30s–3m) | Manual (you choose) |
| Overlaps CustomRPC? | No (quest-oriented) | Somewhat (plain status) |

---

## How activity works

1. Discord publishes detectable apps:
   `https://discord.com/api/applications/detectable`
2. Each Windows app has executable path **suffixes** (e.g. `win64/...shipping.exe`).
3. This tool:
   - resolves the game (from a quest or a search)
   - prefers client/`shipping` binaries over launchers
   - copies a long-lived host process (`powershell.exe`) under
     `Games\<GameName>\<detectable-path>`
   - launches it so Discord sees the matching process
   - shows a **live countdown** in that window (time left, end clock, %, title bar)
4. Optional duration timer auto-closes the process.
5. After a **full timed run** finishes (quest, queue, free activity, or detached
   timer), the matching `Games\<GameName>\` folder is deleted so stubs don’t pile up.
   Early **[3] Stop** keeps the stub (you may restart soon); it is recreated cheaply on next start.
6. **[3] Stop** kills the process and timer (no forced stub cleanup).

### Duration formats (manual entry)

| Input | Meaning |
|-------|---------|
| `15` / `15m` | 15 minutes |
| `15:30` | 15 min 30 sec |
| `1:30:00` | 1 h 30 m |
| `90s` | 90 seconds |
| `1h` / `1h30m` | hours / combo |
| `0` / `none` / Enter | leave open until stop |

Quest-driven starts use:

```text
remaining_target + random(30s … 180s)
```

---

## How quests work (safe offline flow)

No Discord token is stored or required.

### Export / refresh `Your_Quests.json`

1. Open **Discord desktop**
2. `Ctrl+Shift+I` → **Network**
3. Filter: `quests/@me`
4. Open Quests / refresh until the request appears
5. Response → copy JSON
6. Save as `Your_Quests.json` next to the script
7. Use **[1]** or **[2]**

### Desktop index (`data\quests.desktop.json`)

Auto-built when `Your_Quests.json` changes:

- keeps desktop-relevant tasks only
  (`PLAY_ON_DESKTOP`, desktop `WATCH_VIDEO`, stream/activity)
- drops pure **mobile-only** (`WATCH_VIDEO_ON_MOBILE` with no desktop path)
- smaller/faster day-to-day
- never overwrites your full export
- re-checks expiry vs “now” on read

### Task tags in the browser

| Tag | Meaning | This tool |
|-----|---------|-----------|
| **PLAY** | `PLAY_ON_DESKTOP` | **[1]** starts activity |
| **WATCH** | desktop `WATCH_VIDEO` | In Discord; keep video visible |
| **MOBILE** | mobile-only | Phone Discord / emulator |
| **ACTIVITY** | in-app achievement | Inside Discord |

This tool does **not** auto-complete video/mobile quests or send fake heartbeats.

---

## CLI (optional)

```powershell
# Menu
.\DiscordGames.ps1

# Direct free activity (misc)
.\DiscordGames.ps1 -Game "Delta Force" -Duration 15m

# Stop
.\DiscordGames.ps1 -Stop

# Quests
.\DiscordGames.ps1 -ListQuests
.\DiscordGames.ps1 -ListQuests -PlayQuests
.\DiscordGames.ps1 -ListQuests -IncludeCompleted -IncludeExpired
```

---

## PowerShell version

| Engine | When used |
|--------|-----------|
| **PowerShell 7** (`pwsh`) | Preferred if installed |
| **Windows PowerShell 5.1** | Fallback |

| Launcher | Role |
|----------|------|
| **`Launch.cmd`** | **Primary / shipped.** Double-click on any Windows PC. No `.ps1` association required. |
| **`Launch.lnk`** | Created on first run; prefers `pwsh` on this PC. Optional convenience. |

You do **not** need `.ps1` double-click to work to use Discord Games.

### Optional: open all `.ps1` files with PowerShell 7

Only if you also want *any* `.ps1` (outside this tool) to run under `pwsh`:

1. Install PowerShell 7 if needed: `winget install Microsoft.PowerShell`
2. Right-click any `.ps1` → **Open with** → **Choose another app**
3. **More apps** → **Look for another app on this PC**
4. Go to `C:\Program Files\PowerShell\7` → select **`pwsh.exe`** → **Always**

Discord Games still prefers **`Launch.cmd`** (or `Launch.lnk`) and does not depend on this.

---

## Sharing / moving the folder

1. Clone or copy the repo.
2. **Double-click `Launch.cmd`** — first start scaffolds the workspace:
   - `Launch.lnk` — optional local shortcut for this PC
   - `Your_Quests.json` — empty `{ "quests": [] }` placeholder
   - `data\` / `Games\` — runtime folders
3. Menu **[6]**: export Discord `quests/@me` → paste into `Your_Quests.json`.
4. Keep using **`Launch.cmd`** (or `Launch.lnk` after it exists).

Git ignores user/runtime junk (`Your_Quests.json`, `data\`, `Games\`, `*.lnk`), so personal data from a run never gets re-committed by accident.

---

## Troubleshooting

| Problem | What to try |
|---------|-------------|
| No PLAY quests on **[1]** | Refresh `Your_Quests.json`; open **[2]** to inspect; delete `data\quests.desktop.json` to rebuild index |
| Status not showing | Activity Privacy on; full Discord restart from tray |
| Stop does nothing useful | Nothing running — status line should say so |
| Cancel mid-flow | Type **`B`** |
| Video pauses on alt-tab | Discord behavior; keep player visible |
| Mobile-only quest | Use mobile Discord |
| Shortcut opens old path | Use **`Launch.cmd`**, or run once so `Launch.lnk` rewrites for this folder |
| Double-clicking `.ps1` opens Notepad / wrong app | Use **`Launch.cmd`** (no association needed). Optional `.ps1` → `pwsh` setup is in PowerShell version |
| “Scripts disabled” / ExecutionPolicy error | Use **`Launch.cmd`** (passes `-ExecutionPolicy Bypass`) |
| Stale files under `Games\` | Full timed runs auto-delete them; safe to delete the folder manually anytime |

---

## What this is / isn’t

**Is**

- Offline-first **PLAY quest** helper
- Detectable-process activity starter for those quests
- Interactive menu (minimal typing)
- Portable Windows folder (no hardcoded user paths)

**Isn’t**

- A general custom-RPC replacement (use CustomRPC for that)
- A video/mobile quest auto-completer
- A multi-file toolkit — logic is `DiscordGames.ps1` (`Launch.cmd` is only a double-click entry)

---

## Privacy

- `Your_Quests.json` can include account-linked progress; don’t share casually.
- No Discord user token required for quest browsing.
- Detectable apps cache: `%LOCALAPPDATA%\DiscordGames\`.

---

## File ownership

| File | Owner |
|------|--------|
| `DiscordGames.ps1` / `Launch.cmd` / `README.md` / `.gitignore` | **Repo** (shipped) |
| `Your_Quests.json` | **You** (placeholder created on first run; paste export; gitignored) |
| `data\` | **Tool** (created on first run; gitignored; safe to delete) |
| `Games\` | **Tool** (created on first run; gitignored; auto-cleaned after full runs) |
| `Launch.lnk` | **Tool** (created/rewritten on first run; gitignored) |
