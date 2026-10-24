# How Discord Games works

Deep reference for maintainers and curious users.  
Day-to-day usage stays in **[README.md](README.md)**.

## Credits

| | |
|--|--|
| **Author** | [DysektAI](https://github.com/DysektAI) · [DysektAI.com](https://DysektAI.com/) |
| **Thanks** | [Err0rCZE](https://github.com/ErrorCZE) · [TarkovBot.eu](https://tarkovbot.eu/) — shared the info and details that made this approach possible |

Also available in-app under **[6] Credits**.

---

## Goals and non-goals

**Does**

- Offline-first helper for Discord **`PLAY_ON_DESKTOP`** quests
- Start a Windows process Discord's detectable-apps pipeline will match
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
tests/               # smoke tests (repo only)
```

| Path | Role |
|------|------|
| `Start Discord Games.cmd` | Portable double-click entry; bundled PowerShell 7 in release ZIPs; installed PowerShell fallback; `-ExecutionPolicy Bypass` |
| `DiscordGames.ps1` | Menu, quest parsing, activity run, cleanup. Grouped in `#region` blocks: paths, console UI, durations, quest data, detectable apps, activity host, run lifecycle, flows/menus, main |
| `Your_Quests.json` | User-owned export snapshot |
| `data\detectable.v2.json` | Slimmed copy of Discord's `applications/detectable`, ~1 h TTL. Windows entries keep their executables; others keep only id + name |
| `data\quests.completed.json` | Local "hide from [1]" list (after a full run or manual mark) |
| `data\.run\` | The one live run: `active.json` marker, `activity-host.hta`, `done/skip/stop.flag` |
| `Games\<Game>\<detectable-path>` | Renamed `mshta.exe` so Discord matches the exe path suffix and the renamed process owns a real GUI window |

First run (`Initialize-Workspace`) creates `data\`, `Games\`, and a `{ "quests": [] }` placeholder if missing. It never overwrites a real export.

---

## Activity detection

1. Discord publishes detectable apps: `https://discord.com/api/applications/detectable`.
2. Each Windows entry lists executable path **suffixes** (e.g. `win64/...shipping.exe`).
3. The tool resolves a game (quest app name or free-text search), prefers shipping/client binaries over launchers / anti-cheat stubs (`Get-PreferredExecutable`), copies `mshta.exe` to `Games\<GameName>\<suffix>`, and launches it on `data\.run\activity-host.hta`.
4. Each stub folder gets a `.discordgames-stub` marker. After any run ends, `Games\<GameName>\` is deleted (cheap to recreate) unless a process still uses it; marked leftovers are also cleared at startup when nothing is running. Folders without the marker are never deleted, reused, or scanned, so a custom `-GamesRoot` that holds real games is safe. One exception, in the default `Games\` folder only: a markerless folder from an older version is adopted (marked, then cleaned up) when the whole folder can be read and every file in it is a copy of `mshta.exe`, `powershell.exe` or `cmd.exe` (SHA-256 match). Empty folders and folders with any other file are left alone.

`mshta.exe` is the only host: a renamed `powershell.exe`/`cmd.exe` console loses foreground to Windows Terminal, so Discord never sees it. If `mshta.exe` is missing the tool stops with a clear error.

**Discord requirement:** Activity Privacy → show current activity. Process-based detection only; no heartbeats spoofed.

**Concurrency:** only one activity at a time. The start gate (`Test-ActivityBusy`) checks the marker and scans for anything running from a marked stub folder under `Games\`.

---

## Run lifecycle

There is no background timer process. State lives in `data\.run\` and is reconciled by whoever looks next.

1. `Start-Activity` writes the HTA (end time as Unix epoch ms — IE8 can't parse ISO dates), launches the stub minimized, minimizes the **real** host window (`Hide-ActivityWindow`), and writes `active.json` (run id, PID, end time, quest).
2. The HTA counts down. At zero it writes `done.flag` (containing the run id) and closes itself. Closing the window, **End activity**, Skip, Exit and Stop never write `done`.
3. `Complete-ActivityRun` is the only writer of local completion. A run counts as completed when `done.flag` matches the run id. It then removes the stub, marker and flags.
4. `Get-ActivityState` (cheap: marker + `Get-Process`, no process scan) runs on every menu tick and at startup. If the PID is dead it reconciles; if the process is still alive 3 s past its end time it records `done.flag` itself and stops it (`Complete-ElapsedRun`), so completion never depends on the page's JavaScript.

| Event | Marked complete | Stub removed |
|-------|-----------------|--------------|
| Ran to its end time (attached, detached, or console closed meanwhile) | Yes (quest runs) | Yes |
| Window closed / **[3] Stop** / Skip / Exit queue | No | Yes |
| Manual "Hide from list" | Yes (after confirm) | n/a |

Marking complete only affects **local** menu hiding until the export is refreshed. Real progress remains Discord's responsibility.

⚠️ Do not call `ShowWindow`/`SetWindowPos` on `Process.MainWindowHandle` for the host: it is a hidden helper window, and touching it freezes the page's timers. The page sizes itself with `resizeTo` (330×175) and `Hide-ActivityWindow` finds the real window by class name.

---

## Quest flow (offline)

1. User imports `quests/@me` JSON into `Your_Quests.json` (DevTools Network tab — no token in this tool).
2. `Read-QuestsExport` parses it (memoized by size + mtime); `ConvertTo-QuestRow` reduces each quest using Discord's snake_case schema. Exports saved by older versions in camelCase still load but yield no usable quest rows; copy a fresh `quests/@me` response from the Network tab and import it again with **[4]**.
3. **[1]** (`Get-PlayableQuests`) lists quests that are `PLAY_ON_DESKTOP`, **ENROLLED** (`user_status.enrolled_at`), not completed/claimed, inside their active window, for a real game app (not "Discord"), and not in `quests.completed.json`.

**AVAILABLE vs ENROLLED:** Discord only tracks playtime after accept. AVAILABLE quests need accept → re-import → then **[1]**.

### Duration

Quest runs: `remaining_target + 30 s` (`Get-QuestRunSeconds`). Free activity accepts `15`, `15m`, `15:30`, `1h30m`, `90s`, or `0`/empty for open-ended.

### Queue (2+ selected)

Run → wait → local complete + stub cleanup → random **30–60 s** gap → next. Controls (during a quest and during gaps):

| Action | Keyboard | Activity window |
|--------|----------|-----------------|
| Skip current quest | `S` | Skip quest |
| Exit the queue | `Q` / `Esc` / `Left` / `B` | Exit queue |

The window buttons write `skip.flag` / `stop.flag`; the queue loop polls them every 250 ms and checks them **before** the process-exit check (the buttons also close the window). During a gap, skip is ignored for the first 15 s so a stale flag can't zero the gap; stop always works. Closing the window in a queue counts as a skip.

The queue is driven by the open PowerShell session — close it to cancel the queue. A single quest can **detach** (Enter / B / Esc): the activity keeps running and the menu shows its status.

---

## Menu surface

| Key | Behavior |
|-----|----------|
| **[1]** | Checklist of playable quests → Start (1 or queue) / Hide / Back |
| **[2]** | Custom game activity |
| **[3]** | Stop activity; dimmed and skipped by the cursor unless a run or an orphan from a marked stub folder is running (the orphan scan is rechecked every 10 s) |
| **[4]** | Guided import / refresh from clipboard |
| **[5]** | Open tool folder |
| **[6]** | Credits |
| **[0]** | Exit |

Keyboard: arrows/WS, Enter, Space (checklist), A/N all/none, B/Esc/Left back, digits as shortcuts (`0` selects the option keyed 0, e.g. Exit). On the main menu only Esc exits.

The main menu's quests lines show how many quests are ready and how old the export is (`Get-QuestsSummary`): green under 1 h, yellow from 1 h, red from 6 h or when nothing is left to play. Red also marks **[4]** as recommended.

## CLI

```powershell
.\DiscordGames.ps1                          # menu
.\DiscordGames.ps1 -Stop                    # stop activity
.\DiscordGames.ps1 -Game "Name" -Duration 15m
```

Also: `-GamesRoot`, `-QuestsFile`.

---

## Privacy and sharing

- No Discord token in repo or runtime.
- `Your_Quests.json` can contain account-linked progress — don't redistribute.
- Runtime is confined to `data\` / `Games\` (gitignored).
- Public network calls: Discord `applications/detectable` only.

Recommended share: a release ZIP built by `tools\Build-Release.ps1` (root: `Start Discord Games.cmd`, a short `README.md`, and `app\` with the script, this file and the portable PowerShell 7 runtime), or a private git clone. Source checkouts keep the script at the root; the launcher supports both layouts.

---

## Failure modes

| Symptom | Likely cause |
|---------|--------------|
| Empty [1] | Not enrolled; export stale; local completed store; no PLAY desktop tasks |
| Immediate host exit | Detectable path wrong; `mshta.exe` blocked; host file path issues |
| Status never appears | Activity Privacy off; Discord not restarted; non-matching exe suffix |
| Queue stuck mid | User closed the main window; the activity ends on its own |
| Leftover `Games\` folder | Marked stubs are cleared automatically at next start; by hand, delete only folders with `.discordgames-stub` |

## Testing

`pwsh -NoProfile -File tests\Invoke-SmokeTests.ps1` (PowerShell 7), or `powershell -NoProfile -ExecutionPolicy Bypass -File tests\Invoke-SmokeTests.ps1` (Windows PowerShell 5.1). It copies the script to a temp folder and dot-sources it (dot-sourcing loads functions without running the menu), then checks parsing, the playable-quest filter, key mappings, HTA generation and run reconciliation against a synthetic fixture. UI feel and real Discord detection are checked by hand.
