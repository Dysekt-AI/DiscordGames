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
| `Start Discord Games.cmd` | Portable double-click entry; runs the pre-launch updater, then bundled PowerShell 7 in release ZIPs; installed PowerShell fallback; `-ExecutionPolicy Bypass` |
| `DiscordGames.ps1` | Menu, quest parsing, activity run, cleanup. Grouped in `#region` blocks: paths, console UI, durations, quest data, detectable apps, activity host, run lifecycle, flows/menus, main |
| `VERSION` | App version (`1.3.1`); copied to `app\VERSION` in release ZIPs, shown in the window title/banner and compared with the latest GitHub release |
| `tools\AutoUpdate.ps1` | Release-only pre-launch updater (`app\AutoUpdate.ps1`); checks GitHub Releases, verifies and applies the small update ZIP before bundled pwsh starts |
| `Your_Quests.json` | User-owned export snapshot |
| `data\detectable.v2.json` | Slimmed copy of Discord's `applications/detectable`, ~1 h TTL. Windows entries keep their executables; others keep only id + name. Read through `ConvertFrom-JsonText`, which normalizes the nested array PowerShell 5.1 emits so cached lists load identically on 5.1 and 7 |
| `data\quests.completed.json` | Local "hide from [1]" list (after a full run or manual mark) |
| `data\spoofed-games.json` | Games spoofed at least once; written at launch, or on full completion for deferred badge runs (including later reconciliation); random/badge picks skip these (delete to reset) |
| `data\badge-state.json` | Last Game Variety game count entered by the user (menu [7] > Set current badge count) |
| `data\badge-runs.json` | Badge-run history: app id, name, start/end times, seconds, whether Discord's renderer log confirmed detection |
| `data\badge-retry.json` | Games started by the badge farmer but not finished yet (skipped, stopped, failed, or interrupted); retried first in queue order on the next run |
| `data\.run\` | The one live run: `active.json` marker, `activity-host.hta`, `done/skip/stop.flag` |
| `Games\<Game>\<detectable-path>` | Renamed `mshta.exe` so Discord matches the exe path suffix and the renamed process owns a real GUI window (minimized, off taskbar/Alt+Tab) |

First run (`Initialize-Workspace`) creates `data\`, `Games\`, and a `{ "quests": [] }` placeholder if missing. It never overwrites a real export. All JSON state files are written atomically by `Save-Json` (temp file in the same folder, `File.Replace` on existing files with a move/copy fallback, temp file always cleaned up), so a crash can't leave a half-written state file.

---

## Auto-updates

Starting with v1.3.1, release packages include `app\AutoUpdate.ps1` and `app\VERSION`; source checkouts do not. `Start Discord Games.cmd` runs the updater with Windows PowerShell (`%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe`) in a scope with a clean `PSModulePath` **before** starting the bundled `pwsh`, so no application executable or runtime DLL is locked while files are replaced and PowerShell 7 modules from a parent terminal cannot break Windows PowerShell 5.1 autoloading. Installs from v1.2.0 or older have no pre-launch updater and need one manual download, extracted over the old folder. Release packages ship a root `Launch.cmd` that forwards to `Start Discord Games.cmd`, so the old launcher and its shortcuts keep working. Before `Initialize-Workspace`, `Move-LegacyUserData` (release layout only: the script runs from `app\` beside `Start Discord Games.cmd`) moves the old root `Your_Quests.json` (or legacy `quests.json`), `Your_Quests.json.bak` and `data\` files into `app\`. It never overwrites: an existing `app\` file wins, except the empty `{ "quests": [] }` placeholder. `data\.run\` and a non-empty `Games\` stay at the root; emptied old folders are removed. A custom `-QuestsFile` skips the export move. The old root program files (`DiscordGames.ps1`, `runtime\`) are left in place and are no longer used.

1. `AutoUpdate.ps1` reads the installed `app\VERSION`, queries `https://api.github.com/repos/Dysekt-AI/DiscordGames/releases/latest` with a `DiscordGames-AutoUpdate` User-Agent and compares semver. Offline, rate-limited or malformed API responses exit 0 silently so the current version starts normally.
2. If the release tag is newer, it selects `DiscordGames-<version>-update-win-<arch>.zip` (small app/docs updater asset), falling back to the full `DiscordGames-<version>-win-<arch>.zip` when no update asset exists. Only HTTPS `github.com` asset URLs under `Dysekt-AI/DiscordGames/releases/download/` are accepted.
3. The archive is downloaded to a unique temp folder with a cache-busting query (so Windows PowerShell cannot reuse a stale asset), the GitHub asset `sha256:` digest is verified when present, ZIP entries with absolute, `..`, alternate-stream (`:`), or control-character paths are rejected, and the staged `app\VERSION` must match the release tag while the staged `DiscordGames.ps1` / `AutoUpdate.ps1` must parse before any installed file is replaced.
4. `Copy-ReleaseUpdate` copies `README.md` and all regular files under staged `app\`, **skipping** `data\`, `Games\`, `runtime\`, `Your_Quests.json*`, `quests.json` and `*.json.bak`. `VERSION` is written last, so an interrupted copy leaves the old version marker and retries next launch. On success the new app/updater is started immediately in the same launch.
5. Auto-updates intentionally do not replace the bundled PowerShell runtime or the running launcher; fresh installs get the latest runtime from the full ZIP. Failures print a brief warning and continue with the installed version.

Release packaging (`tools\Build-Release.ps1`) reads `VERSION` and writes both the full release ZIP and the lightweight update ZIP; attach both to the matching GitHub Release.

---

## Activity detection

1. Discord publishes detectable apps: `https://discord.com/api/applications/detectable`.
2. Each Windows entry lists executable path **suffixes** (e.g. `win64/...shipping.exe`).
3. The tool resolves a game (quest app name or free-text search), prefers shipping/client binaries over launchers / anti-cheat stubs (`Get-PreferredExecutable`), copies `mshta.exe` to `Games\<GameName>\<suffix>`, and launches it on `data\.run\activity-host.hta`.
4. Each stub folder gets a `.discordgames-stub` marker. After any run ends, `Games\<GameName>\` is deleted (cheap to recreate) unless a process still uses it; marked leftovers are also cleared at startup when nothing is running. If stub creation fails (missing `mshta.exe`, copy error), `New-ActivityExecutable` removes the partial folder it created and rethrows. Folders without the marker are never deleted, reused, or scanned, so a custom `-GamesRoot` that holds real games is safe. One exception, in the default `Games\` folder only: a markerless folder from an older version is adopted (marked, then cleaned up) when the whole folder can be read and every file in it is a copy of `mshta.exe`, `powershell.exe` or `cmd.exe` (SHA-256 match). Empty folders and folders with any other file are left alone.
5. The host is minimized off-screen and marked as a tool window (`SHOWINTASKBAR="no"` in the HTA plus `WS_EX_TOOLWINDOW`, clearing `WS_EX_APPWINDOW`, then `ShowWindow(h, 7)`); it stays out of the taskbar and Alt+Tab. `Hide-ActivityWindow` polls ten times at 200 ms for the real host window and warns if it never appears instead of failing silently. The PowerShell console is the single visible window users watch, move to another monitor, or minimize. Discord still detects the renamed `mshta.exe` GUI process; the HTA's flag-file buttons remain only as a fallback/test surface.

`mshta.exe` is the only host: a renamed `powershell.exe`/`cmd.exe` console loses foreground to Windows Terminal, so Discord never sees it. If `mshta.exe` is missing the tool stops with a clear error.

**Discord requirement:** Activity Privacy → show current activity. Process-based detection only; no heartbeats spoofed.

**Concurrency:** only one activity at a time. The start gate (`Test-ActivityBusy`) checks the marker and scans for anything running from a marked stub folder under `Games\`.

### Random unplayed game (`-Random` / `@random`)

For the **Game Variety** profile badge, every distinct detectable game Discord observes counts once. `\DiscordGames.ps1 -Random -Duration 5m` — or typing `@random` in menu **[2]** — picks one random Windows-detectable game: numeric app id, safe relative exe path (`Test-SafeDetectablePath`), preferred exe is not a launcher, and not a common non-game entry. Picks skip:

- every id/name in `data\spoofed-games.json` (written by `Start-Activity` after each launch; badge runs pass `-DeferSpoofHistory` and write it from the runner only when a game's full duration completes, or on later reconcile if the console closed before completion)
- every app id/name in the quests export (`Your_Quests.json`), since those games are already associated with the account
- app names of locally completed quests (`data\quests.completed.json`)

Discord's own `/science` telemetry treats a detected game session shorter than 60 s as not played (`duration_tracked_ms >= 60000`), but **Game Variety badge credit** is only granted after roughly **10-15 minutes** of detected play per unique game (15 minutes is the safe target; shorter runs still detect and show *Playing*, yet often do not count). Profile badge numbers are synced server-side and can lag behind (commonly hours, sometimes 24-48 h). Discord also requires **User Settings > Data & Privacy > Use data to personalize my Discord experience** ON for Game Variety progress; when running a free activity shorter than 15 minutes, menu [2] offers to extend to 15m and the CLI prints a warning (`Test-BadgeDuration`, `$BadgeMinSeconds = 900`).

Selection is pure (`Get-EligibleDetectableGames`, `Select-RandomDetectableGame -Apps -ExcludeIds -ExcludeNames`) so the smoke tests cover it without touching the real list. `Get-EligibleDetectableGames` scans the app list once; `Get-RandomDetectableGames -Count N` shuffles/sub-selects that eligible pool in one pass, so 100+ game batches are not O(N×K) rescans.

### Game Variety badge farmer (menu [7])

Discord counts unique games for the **Game Variety** profile badge (`Sampler 2`, `Dabbler 5`, `Enthusiast 10`, `Ranger 15`, `Explorer 20`, `Adventurer 30`, `Voyager 40`, `Maverick 60`, `Polymath 80`, `Universalist 100`). Menu **[7]** (`Invoke-BadgeFarm`) is a submenu:

- **[1] Start badge run** (`Start-BadgeRun`): prompts game count (default 3, any count 1–100000 or `all` / `*` / `0` = every unused game via `ConvertTo-BadgeGameCount -DefaultCount 3`) and minutes per game (`Read-BadgeMinutesPerGame` / `ConvertTo-BadgeDurationSeconds`: default 15, allowed 15m–2h; open-ended `0` is rejected). `Get-BadgeRunPicks -Apps -WantCount` chooses retry-queued games first in queue order, then fills remaining slots with random fresh unused games; `WantCount 0` means all unused. Shows a `Confirm-MenuAction` summary (up to 15 game names plus “… and N more”, time estimate) then calls the shared runner `Invoke-BadgeRunGames`.
- **[4] Farm all unused games (unattended overnight)** (`Start-BadgeFarmAll`): asks minutes per game only, confirms once with the full unused-game count and total-time estimate, then runs every unused game through `Invoke-BadgeRunGames`. At 15m per game plus 30–60 s gaps, 100 games take roughly 26.5 hours; rerunning resumes.
- **Set current badge game count** (`Set-BadgeCount`): saves the number shown on the Discord profile to `data\badge-state.json` with `Save-BadgeState`; `Get-BadgeStatusLine` uses `Get-BadgeTier` to show current tier, next tier and how many games remain. The count is user-entered only (no Discord API/token access).
- **Check Discord detection log** (`Show-BadgeDetectionLog`): read-only view of the last 30 days of games Discord detected (newest first, max 20) plus the last 5 saved badge runs and whether each was confirmed in the log.
- **Detection log parsing**: `Get-DiscordLogPaths` checks `%APPDATA%\discord`, `discordcanary` and `discordptb` `logs\renderer_js.log`; `Read-DiscordGameLog` reads at most the last 8 MB per file with shared read access. `ConvertFrom-DiscordGameLog` is pure and parses only `[Clips] decider: handleRunningGamesChange` lines (`visibleGame=<name> newPrimaryKey=<exe key>` and `handleRunningGamesChange - starting session for <key> (id=...)`); `visibleGame=null` lines are skipped. Timestamps are Discord's local-time log stamps. No token, LevelDB, DPAPI or account store is touched.

**Picker and resume semantics (`Get-BadgeRunPicks`, `data\badge-retry.json`):** eligibility is computed once per pick call, excluding spoof history, the quests export, locally completed quests (`Get-SpoofExclusions`) and names already in Discord's detection log (`Get-DiscordDetectedGames -Days 3650`), except retry entries. A retry entry also protects its app id's current name, so a renamed game is not dropped because the queue still holds a stale display name. Retry entries are chosen first in queue order; any remaining slots up to `WantCount` (0 = all) are filled with random fresh eligible games from that same single scan. Before starting a picked game the runner records it with `Add-BadgeRetry`; on a full-duration completion it calls `Add-BadgeRun`, `Add-SpoofHistory`, and `Remove-BadgeRetry`. Skipped, stopped, failed or abruptly interrupted games stay in `data\badge-retry.json`; retry entries exempt that game's id/name from the exclusion list so the next run retries them even though Discord logged a partial session. Only completed games are written to spoof history, so stopped/skipped games are not marked used. A deferred run that completes while the tool was closed is reconciled by `Complete-ActivityRun` on the next state check (`Add-SpoofHistory` + `Remove-BadgeRetry`, both idempotent and independently best-effort); stopped deferred runs leave both untouched.

**Unattended runner (`Invoke-BadgeRunGames -Picks -Seconds`):** holds an exclusive `data\.run\badge.lock` via `Open-BadgeSession`, rejects starting when an activity is already busy, then enables `Set-BadgeKeepAwake -On $true` (`SetThreadExecutionState` with `ES_CONTINUOUS | ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED`) and resets it in `finally` only when enabling succeeded. `Set-BadgeKeepAwake` checks the native return value and `GetLastWin32Error`, reports a warning with the Win32 error (or any native exception), and returns `$false`; a refused or failed enable warns and the run continues. Each game runs with `Start-Activity -DurationSeconds <secs> -IsQueue -DeferSpoofHistory` (the HTA buttons become **Skip game** / **Exit run** when `-QuestName` is empty) and `Wait-WithControls -Record -Mode Queue -ShowCountdown -BadgeStopPath`. The session lock blocks overlapping badge runners, non-deferred `Start-Activity` calls, and generic stale-stub cleanup; menu **[3]** and `.\DiscordGames.ps1 -Stop` call `Request-BadgeStop` to write the per-run `badge-stop-<id>.flag`, which interrupts a game or gap without killing unrelated processes; `finally` removes the flag and releases the lock.
- `completed`: waits 1.5 s, calls `Test-DiscordDetectedGame` against Discord's log using the active marker's exe path/game/start time, records `Add-BadgeRun`, adds spoof history, removes the retry entry. Each post-completion step (log check, run history, spoof history, retry clear) catches and warns on its own, so a bookkeeping error never prevents the game from being counted as completed or aborts the remaining queue. `Test-DiscordDetectedGame` defaults `-StartedAt` to `[datetime]::MinValue` and skips the 5 s look-back offset there instead of underflowing `AddSeconds(-5)`.
- `skip` (`S`): stops the host, clears flags, counts skipped, leaves the game queued for retry.
- `stop` (`Q` / `Esc` / `Left` / `B`, or external stop flag): stops the host and ends the run; remaining games stay queued/eligible.
- Per-game start/runtime errors (including an unexpected host exit before the done flag): recorded as failed, the game stays queued, and the runner continues with the next game; it stops after 5 consecutive failures to avoid burning through the list. An already exited host is not passed to global `Stop-Activity`.
- Gaps are random 30–60 s with `S` ignored for the first 15 s so a stale flag can't zero the gap; `Q`/Esc/Left/B always stops. Final summary reports completed/skipped/failed counts, elapsed time, log-confirmed count, early-stop/resume notes, and an estimated new count/tier from the saved badge state. The console is the only visible control surface: keep it open (minimize or move it), sleep stays blocked while running (or warns and continues if Windows rejects it), locking the PC is fine, and closing the console leaves only the current timed host finishing on its own.

**CLI:** `Get-CliValidationError` validates flags before `Initialize-Workspace`, `Remove-StaleStubs`, UI setup or any detectable-app fetch/network access: bad/conflicting flags print an error and exit `2` without creating `data\` or `Games\`. `-BadgeFarm` runs `Invoke-BadgeFarmCli` prompt-free and returns without `Wait-ForUserContinue`; blank `-BadgeCount` (or `all`/`*`/`0`) means all unused games (`ConvertTo-BadgeGameCount -DefaultCount 0`), `1–100000` runs that many, and `-Duration` accepts 15m–2h per game (default 15m). `-BadgeCount` without `-BadgeFarm`, `-BadgeFarm` with `-Random` or `-Game`, and `-Stop` combined with start flags are rejected. Main exits through `Get-BadgeFarmExitCode`: `0` only when the summary has `Total > 0`, every planned game completed, no skip/fail/stop/error; `1` for incomplete/stopped/skipped/failed runs, an empty detectable list (no picks), pre-flight failures, or an unexpected exception; `2` for invalid flags.

Discord-side requirements: **User Settings > Data & Privacy > Use data to personalize my Discord experience** ON, Activity Privacy game detection / sharing ON, and the Discord desktop app running while the stub runs. The renderer log proves detection only; badge credit still syncs server-side (hours to 1-2 days). Games already in the log are skipped by **[7]**; replay a borderline short run (e.g. a previous 5-minute session) by searching for its name in menu **[2]**.

---

## Run lifecycle

There is no background timer process. State lives in `data\.run\` and is reconciled by whoever looks next.

1. `Start-Activity` writes the HTA (end time as Unix epoch ms — IE8 can't parse ISO dates), launches the stub minimized, and minimizes the **real** host window without activating it (`Hide-ActivityWindow`: adds `WS_EX_TOOLWINDOW`, removes `WS_EX_APPWINDOW`, `ShowWindow(h, 7)`), then writes `active.json` (run id, PID, end time, quest, `DeferSpoofHistory`). The hidden host has `SHOWINTASKBAR="no"`, so the console is the only visible window. `Start-Activity` records spoof history unless `-DeferSpoofHistory` is passed (badge runs add it only when a game completes). If anything fails after the stub is created (HTA write, launch, immediate exit, hide, marker write), the catch block stops the partially started process and waits up to 3 s, clears run flags, deletes `active.json` and the HTA, removes the stub folder, then rethrows so the caller can report the stage/error.
2. The HTA counts down. At zero it writes `done.flag` (containing the run id) and closes itself. Closing the window, **End activity**, Skip, Exit and Stop never write `done`.
3. `Complete-ActivityRun` is the only writer of local completion. A run counts as completed when `done.flag` matches the run id. For a completed run with `DeferSpoofHistory`, it also reconciles badge bookkeeping (`Add-SpoofHistory` and `Remove-BadgeRetry`, both idempotent and independently best-effort); a stopped deferred run leaves both untouched. It then removes the stub, marker and flags.
4. `Get-ActivityState` (cheap: marker + `Get-Process`, no process scan) runs on every menu tick and at startup. If the PID is dead it reconciles; if the process is still alive 3 s past its end time it records `done.flag` itself and stops it (`Complete-ElapsedRun`), so completion never depends on the page's JavaScript.

| Event | Marked complete | Stub removed |
|-------|-----------------|--------------|
| Ran to its end time (attached, detached, or console closed meanwhile) | Yes (quest runs; deferred badge runs also reconcile spoof/retry) | Yes |
| Window closed / **[3] Stop** / Skip / Exit queue | No | Yes |
| Manual "Hide from list" | Yes (after confirm) | n/a |

Marking complete only affects **local** menu hiding until the export is refreshed. Real progress remains Discord's responsibility.

⚠️ Do not call `ShowWindow`/`SetWindowPos` on `Process.MainWindowHandle` for the host: it is a hidden helper window, and touching it freezes the page's timers. The page sizes itself with `resizeTo` (330×175) and `Hide-ActivityWindow` finds the real window by class name, makes it a tool window and minimizes it without activating it. Never restore the host to taskbar/Alt+Tab; all controls remain in the console (`S` skip, `Q`/Esc/Left/B stop) and the host's internal buttons only write flag files.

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

| Action | Keyboard (console) | Hidden host fallback |
|--------|-------------------|----------------------|
| Skip current quest | `S` | Skip quest |
| Exit the queue | `Q` / `Esc` / `Left` / `B` | Exit queue |

The window buttons write `skip.flag` / `stop.flag`; the queue loop polls them every 250 ms and checks them **before** the process-exit check (the buttons also close the window). During a gap, skip is ignored for the first 15 s so a stale flag can't zero the gap; stop always works. Closing the window in a queue counts as a skip. The host stays minimized, off the taskbar and out of Alt+Tab, so the console is the single visible window: minimize or move it to another monitor and keep it open.

The queue is driven by the open PowerShell session. Closing/detaching detaches from it; closing the console stops scheduling later quests and lets the current timed host finish on its own (the next launch reconciles it). A single quest can **detach** (Enter / B / Esc): the activity keeps running in the background and the menu shows its status and countdown; menu [3] stops it.

---

## Menu surface

| Key | Behavior |
|-----|----------|
| **[1]** | Checklist of playable quests → Start (1 or queue) / Hide / Back |
| **[2]** | Custom game activity (`@random` picks an unplayed game) |
| **[3]** | Stop activity; dimmed and skipped by the cursor unless a run or an orphan from a marked stub folder is running (the orphan scan is rechecked every 10 s) |
| **[4]** | Guided import / refresh from clipboard |
| **[5]** | Open tool folder |
| **[6]** | Credits |
| **[7]** | Game Variety badge farmer: [1] unused games (default 3, or `all`; retry-queued games first in queue order, then random fresh), [2] set profile badge count / tiers, [3] check Discord detection log, [4] farm all unused games unattended overnight |
| **[0]** | Exit |

Keyboard: arrows/WS, Enter, Space (checklist), A/N all/none, B/Esc/Left back, digits as shortcuts (`0` selects the option keyed 0, e.g. Exit). On the main menu only Esc exits.

The main menu's quests lines show how many quests are ready and how old the export is (`Get-QuestsSummary`): green under 1 h, yellow from 1 h, red from 6 h or when nothing is left to play. Red also marks **[4]** as recommended.

## CLI

```powershell
.\DiscordGames.ps1                          # menu
.\DiscordGames.ps1 -Stop                    # stop activity
.\DiscordGames.ps1 -Game "Name" -Duration 15m
.\DiscordGames.ps1 -Random -Duration 15m     # random unplayed detectable game (badge-safe 15m)
.\DiscordGames.ps1 -BadgeFarm                # unattended: all unused games, 15m each, no prompts
.\DiscordGames.ps1 -BadgeFarm -BadgeCount 25 -Duration 20m
.\DiscordGames.ps1 -BadgeFarm -BadgeCount all -Duration 2h
```

`-BadgeFarm` accepts `-BadgeCount` (`all`/`*`/`0`, or blank/omitted = all unused in the CLI; menu [1] still defaults blank to 3; or 1–100000) and `-Duration` (15m–2h per game; default 15m). `-BadgeCount` without `-BadgeFarm`, `-BadgeFarm` with `-Random` or `-Game`, and `-Stop` with start flags are rejected. `Get-CliValidationError` runs first in Main, before `Initialize-Workspace`, `Remove-StaleStubs`, UI setup or any detectable-app network fetch: invalid/conflicting flags print an error and exit `2` without creating `data\` or `Games\`. Also: `-GamesRoot`, `-QuestsFile`, `-Compact`.

`-BadgeFarm` is prompt-free: it prints the plan, runs `Invoke-BadgeRunGames`, prints the same final summary, and exits with no key pause. Exit codes follow `Get-BadgeFarmExitCode`: `0` when the summary has every planned game completed (`Total > 0`, no skip/fail/stop/error); `1` when incomplete, stopped, skipped, failed, no picks / empty detectable list, pre-flight failure, or an unexpected error; `2` for invalid flags. From a second terminal, `.\DiscordGames.ps1 -Stop` signals the active badge session (via its per-run stop flag) before falling back to stopping a normal activity; it cannot be combined with start flags. Leave the console open; `Set-BadgeKeepAwake` blocks idle sleep for the run's duration (if Windows refuses the call, a warning prints with the Win32 error and the run continues; reset is skipped since enabling failed). Progress persists in `data\badge-retry.json` / `data\spoofed-games.json`, so a stopped run resumes on the next call; retry-queued games are picked first and fresh random games fill the rest.

---

## Privacy and sharing

- No Discord token in repo or runtime.
- `Your_Quests.json` can contain account-linked progress — don't redistribute.
- Runtime state is confined to `data\` / `Games\` (gitignored). `data\badge-retry.json` stores only game ids/names queued for retry (local, no account data).
- Public network calls: Discord `applications/detectable` for game matching, and GitHub Releases (`api.github.com` / `github.com`) for update checks and public release downloads. No user data is sent with either call.

Recommended share: a release ZIP built by `tools\Build-Release.ps1` (root: `Start Discord Games.cmd`, a short `README.md`, and `app\` with the script, updater, version, technical docs and the portable PowerShell 7 runtime; update asset omits runtime), or a private git clone. Source checkouts keep the script at the root; the launcher supports both layouts.

---

## Failure modes

| Symptom | Likely cause |
|---------|--------------|
| Empty [1] | Not enrolled; export stale; local completed store; no PLAY desktop tasks |
| Immediate host exit | Detectable path wrong; `mshta.exe` blocked; host file path issues |
| Status never appears | Activity Privacy off; Discord not restarted; non-matching exe suffix |
| Badge count doesn't move | Data & Privacy personalization off; runs shorter than ~15m; game already counted; server sync lag (hours to 1-2 days) |
| [7] says no unused games left | Every eligible game is in spoof history/quests/log; delete `data\spoofed-games.json` to reset the picker or search a game in [2]; `data\badge-retry.json` entries are retried first in queue order |
| Badge run stopped after failures | 5 consecutive starts failed (missing `mshta.exe`, bad cache, blocked host); games remain in `data\badge-retry.json` and retry next run. A failed start cleans up its partial stub, active marker, host file and flags before reporting the error |
| Overnight run ended early / PC slept | Console was closed or sleep wasn't blocked; keep this console open (minimize/move is fine) — keep-awake blocks idle sleep during a badge run and warns (continuing) if Windows rejects the request; rerun [7] → [4] or `-BadgeFarm` to resume from retry/history. Completed deferred runs reconcile spoof/retry state on the next start |
| Badge farmer exits 2 / 1 | `2` means invalid or conflicting flags (nothing created or fetched); `1` means incomplete/stopped/skipped/failed run, empty detectable cache, or runtime error — see the printed message and the final summary |
| No activity window on taskbar/Alt+Tab | Intended single-window design: the hidden host stays minimized and off-taskbar; watch this console for countdown/status and use its keys |
| Badge log says not seen in log | Discord desktop wasn't running during the run, or its `renderer_js.log` is in another channel; check **[7] > Check Discord detection log** |
| Queue stuck mid | User closed the console; the current activity finishes on its own |
| Leftover `Games\` folder | Marked stubs are cleared automatically at next start; failed starts remove their own partial stub, marker and HTA. By hand, delete only folders with `.discordgames-stub` |

## Testing

`pwsh -NoProfile -File tests\Invoke-SmokeTests.ps1` (PowerShell 7), or `powershell -NoProfile -ExecutionPolicy Bypass -File tests\Invoke-SmokeTests.ps1` (Windows PowerShell 5.1). It copies the script to a temp folder and dot-sources it (dot-sourcing loads functions without running the menu), then checks parsing, JSON array flattening / cached detectable apps on both 5.1 and 7, the playable-quest filter, key mappings, HTA generation (including `SHOWINTASKBAR="no"`), badge tier/duration/bulk-parser/batch-picker/retry-first ordering/log-parser/state round-trips, atomic `Save-Json` replacement, a mocked prompt-free `-BadgeFarm` run (skip/failure continuation, post-completion bookkeeping isolation, deferred spoof history, retry cleanup, keep-awake on/off and failure warning/reset rules, final summary), start/stub failure cleanup, host-window warning, deferred completed/stopped reconciliation, badge session lock/external stop and unexpected-host-exit failure, subprocess CLI exit codes (`2` without creating `data\`/`Games\`, `1` on an empty detectable cache), and run reconciliation against a synthetic fixture, legacy-folder migration into `app\` (placeholder replace, no overwrite, `.run\` skipped, idempotent, source checkouts untouched), auto-update version/asset/path/digest checks and a mocked archive apply that preserves user data/runtime, plus launch/update failure fallback. UI feel and real Discord detection are checked by hand.
