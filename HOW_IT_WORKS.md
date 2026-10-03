# How Discord Games works

Deep reference for maintainers and curious users.  
Day-to-day usage stays in **[README.md](README.md)**.

## Credits

| | |
|--|--|
| **Author** | [DysektAI](https://github.com/DysektAI) · [DysektAI.com](https://DysektAI.com/) |
| **Thanks** | [Err0rCZE](https://github.com/ErrorCZE) · [TarkovBot.eu](https://tarkovbot.eu/) — shared the info and details that made this approach possible |

Also available in-app under **[9] More options → Credits**.

---

## Goals and non-goals

**Does**

- Offline-first helper for Discord **`PLAY_ON_DESKTOP`** quests
- Start a Windows process Discord’s detectable-apps pipeline will match
- Interactive menu with minimal typing
- Portable folder (paths relative to the script; no hardcoded user profile)

**Does not**

- Store or use a Discord user token
- Auto-complete **WATCH** / mobile / in-app achievement quests
- Replace general custom RPC tools (use CustomRPC for freeform status)

---

## Architecture (one script)

```
Start Discord Games.cmd
    → finds bundled pwsh, installed pwsh, or Windows PowerShell
    → DiscordGames.ps1  (all product logic)

Your_Quests.json     # user paste of GET quests/@me
data/                # tool state (gitignored)
Games/               # temporary renamed host binaries (gitignored)
```

| Path | Role |
|------|------|
| `Start Discord Games.cmd` | Portable double-click entry; bundled PowerShell 7 in release ZIPs; installed PowerShell fallback; `-ExecutionPolicy Bypass`; optional `mode con` widen |
| `DiscordGames.ps1` | Menu, quest index, activity process, timers, cleanup |
| `Your_Quests.json` | User-owned export snapshot |
| `data\detectable.json` | Cached public `applications/detectable` (~1h TTL) |
| `data\quests.desktop.json` | Slim desktop-relevant index rebuilt when export changes |
| `data\quests.completed.json` | Local “hide from [1]” after full run or manual mark |
| `data\.active.json` / `.timers.json` / `.hosts\` | Live process + countdown host scripts |
| `Games\<Game>\<detectable-path>` | Renamed `mshta.exe` (preferred) so Discord matches the exe path suffix and the renamed process owns the foreground GUI window |

First run (`Initialize-Workspace`) creates `data\`, `Games\`, and a `{ "quests": [] }` placeholder if missing. Never overwrites a real export.

---

## Activity detection

1. Discord publishes detectable apps:  
   `https://discord.com/api/applications/detectable`
2. Each Windows entry lists executable path **suffixes** (e.g. `win64/...shipping.exe`).
3. The tool:
   - Resolves a game (from quest app name or free-text search)
   - Prefers shipping/client binaries over launchers / anti-cheat stubs
   - Copies `mshta.exe` (preferred; falls back to `powershell.exe` / `cmd.exe`) to `Games\<GameName>\<suffix>`
   - Launches that process with a live countdown host (`data\.hosts\<AppId>\activity-host.hta` for mshta, `activity-host.ps1` for powershell/cmd)
4. Optional duration timer force-stops the process when time is up.
5. After a **full timed run**, `Games\<GameName>\` is deleted (recreated cheaply next time). Early stop leaves the stub.

**Discord requirement:** Activity Privacy → show current activity. Process-based detection only; no heartbeats spoofed.

**Concurrency:** only one activity at a time; start paths refuse if something is already running.

---

## Quest flow (offline)

1. User pastes `quests/@me` JSON into `Your_Quests.json` (DevTools Network — no token in this tool).
2. Tool builds `data\quests.desktop.json` when the export stamp changes:
   - Keeps desktop-relevant tasks (PLAY, desktop WATCH, stream/activity)
   - Drops pure mobile-only rows
3. **[1]** only lists quests that are:
   - `PLAY_ON_DESKTOP`
   - **ENROLLED** (`user_status.enrolled_at` set — accepted in Discord UI)
   - not completed/claimed in the export
   - active window (not expired / not future-only)
   - real game app (not generic “Discord” advertising shell)
   - not present in local `quests.completed.json`

**AVAILABLE vs ENROLLED:** Discord only tracks playtime after accept. AVAILABLE quests need accept → re-export → then **[1]**.

### Duration (quest runs)

```text
remaining_target + 30s safety buffer
```

Manual free activity accepts formats like `15`, `15m`, `15:30`, `1h30m`, `90s`, or `0` / empty for open-ended.

### Completion hiding

| Event | Local mark complete | Clean `Games\` stub |
|-------|---------------------|---------------------|
| Full timer / full wait | Yes (if quest-linked) | Yes |
| Queue item finishes | Yes | Yes |
| Manual “Mark completed” | Yes (after confirm) | No (may not have a stub) |
| Early **[3] Stop** | No | No |

Marking complete only affects **local** menu hiding until export is refreshed. Real progress remains Discord’s responsibility.

### Queue (2+ selected)

1. Run timed activity  
2. Wait for process exit  
3. Local complete + stub cleanup  
4. Idle random **30–60 seconds**
5. Next quest  

**Queue controls** (during a quest and during gaps):

| Action | Keyboard | Activity window button |
|--------|----------|------------------------|
| Skip current quest (advance to next) | `S` | Skip quest |
| Exit entire queue | `Q` / `Esc` / `Left` / `B` | Exit queue |
| End activity only | — | End activity |

Skipped and stopped quests are **never** marked complete locally. HTA buttons write signal files (`data\.queue\skip.flag` / `stop.flag`) that the queue loop polls.

Queue is driven by the open PowerShell session — close the window to cancel the queue (in-flight activity may continue until timer/stop).

Queue HTA windows start minimized, avoiding a new foreground window for every game. Restore the activity window if Discord does not detect minimized activity. Minimize (do not close) the main console to keep the automatic queue running.

Single-quest wait can **detach** (Enter / B / Esc): return to menu; activity + timer keep running.

---

## Menu surface

| Option | Behavior |
|--------|----------|
| **[1]** | Checklist of playable PLAY quests → Start (1 or queue) / Mark completed / Back |
| **[3]** | Stop activity process(es) + timer markers |
| **[6]** | Guided import / refresh |
| **[9]** | More options: browse [2], custom activity [4], search [5], quick import [7], folder [8], credits [9] |
| **[0]** | Exit |

Keyboard: arrow/WS, Enter, Space (checklist), A/N all/none, B/Esc back, 0–9 shortcuts.

Console: hard-padded rows (selection highlight); soft-wrap title lines; best-effort window widen (~110×34) so long paths don’t clip.

---

## CLI flags

```powershell
.\DiscordGames.ps1                          # menu
.\DiscordGames.ps1 -Stop                    # stop activity
.\DiscordGames.ps1 -ListQuests              # browse
.\DiscordGames.ps1 -ListQuests -PlayQuests  # PLAY-focused
.\DiscordGames.ps1 -ListQuests -IncludeCompleted -IncludeExpired
.\DiscordGames.ps1 -Game "Name" -Duration 15m
.\DiscordGames.ps1 -Game "Name" -ListOnly   # search only
```

Useful params: `-GamesRoot`, `-QuestsFile`, `-ExeName`, `-MaxResults`, `-Menu`, `-NoDurationPrompt`, `-NoLaunch`.

---

## PowerShell hosts

| Host | Use |
|------|-----|
| PowerShell 7 (`pwsh`) | Preferred when on PATH / Program Files |
| Windows PowerShell 5.1 | Fallback from `Start Discord Games.cmd` |

Activity **host binary** is `mshta.exe` (renamed under `Games\`) so the renamed process owns a real GUI window — Discord's foreground-window detection matches it even when Windows Terminal is the default console host. Falls back to `powershell.exe` (own console) or `cmd.exe` if `mshta.exe` is unavailable. UI timers always call `pwsh`/Windows PowerShell hidden.

---

## Privacy and sharing

- No Discord token in repo or runtime.
- `Your_Quests.json` can contain account-linked progress — don’t redistribute.
- Runtime is confined to project `data\` / `Games\` (gitignored).
- Public network calls: Discord `applications/detectable` only (for app matching).

Recommended share: a release ZIP built by `tools\Build-Release.ps1`, or a private git clone. Release ZIPs include a portable PowerShell 7 runtime and contain no filled export. Each user runs `Start Discord Games.cmd` once and pastes their own `quests/@me`.

---

Release root: `Start Discord Games.cmd`, a short `README.md`, and `app/`.
The application script, technical reference, and `runtime/pwsh/` are inside
`app/`; generated state and quest exports also stay there. The downloaded
PowerShell ZIP is build-only and is not included in the release ZIP.
Source checkouts keep the script at the root; the launcher supports both layouts.

## Git / release shape

**Tracked**

- `DiscordGames.ps1`
- `Start Discord Games.cmd`
- `README.md`
- `HOW_IT_WORKS.md`
- `tools\Build-Release.ps1`
- `.gitignore`

**Ignored**

- `Your_Quests.json`, `quests.json`
- `data/`, `Games/`
- `*.lnk`
- OS junk (`Thumbs.db`, etc.)

---

## Failure modes (technical)

| Symptom | Likely cause |
|---------|----------------|
| Empty [1] | Not enrolled; export stale; local completed store; no PLAY desktop tasks |
| Immediate host exit | Detectable path wrong; shell blocked; host file path issues |
| Status never appears | Activity Privacy off; Discord not restarted; non-matching exe suffix; Windows Terminal stealing foreground from console hosts (mshta host fixes this) |
| Queue stuck mid | User closed main window; activity still timed separately |
| Stale desktop index | Delete `data\quests.desktop.json` to force rebuild from export |

---

## Extension points (for contributors)

| Concern | Where to look |
|---------|----------------|
| Menu / keys | `Select-FromMenuOptions`, `Invoke-InteractiveMenu` |
| Detectable fetch/cache | `Get-DetectableApps` |
| Game binary layout | `New-ActivityExecutable`, `Remove-GameActivityFiles`, `Resolve-SourceBinary` |
| Launch + timer | `Start-ActivityProcess`, `Start-ActivityAutoClose`, `Write-ActivityHostHta`, `Write-ActivityHostScript` |
| Quest parse / filter | `Get-QuestState`, `Get-PlayableQuestRows`, `Get-DesktopQuestRows` |
| Local complete store | `Add-LocalCompletedQuest`, `quests.completed.json` |
| First-run scaffold | `Initialize-Workspace` |
| Console size / wrap | `Ensure-ConsoleLayout`, `Format-MenuTextLines` |
