# AGENTS.md — project rules for agents working on DiscordGames

Living reference. Update when conventions change. Day-to-day user docs stay in
[README.md](README.md) and internals in [HOW_IT_WORKS.md](HOW_IT_WORKS.md).

## Project shape

- Single-script PowerShell tool (`DiscordGames.ps1`) + portable `Start Discord Games.cmd` launcher. Release packages place application files and runtime under `app/`; source checkouts keep the script at the root.
- Windows only. Targets PowerShell 7 (`pwsh`) when present, falls back to Windows PowerShell 5.1.
- No external PowerShell modules, no NuGet, no npm. Stdlib + .NET only.
- Runtime state lives under `data\` and `Games\` (both gitignored). Never commit user data.
- `Your_Quests.json` is a user-owned Discord export — account-linked. Never commit, never log its contents.

## Running / verifying

```powershell
# Launch (what users do)
& '.\Start Discord Games.cmd'

# Direct run
pwsh -NoProfile -ExecutionPolicy Bypass -File .\DiscordGames.ps1
pwsh -File .\DiscordGames.ps1 -Stop
pwsh -File .\DiscordGames.ps1 -Game "Name" -Duration 15m
pwsh -File .\DiscordGames.ps1 -BadgeFarm
pwsh -File .\DiscordGames.ps1 -BadgeFarm -BadgeCount 25 -Duration 20m

# Parse-check the script (BOM is UTF-8; required for non-ASCII chars to parse)
$tokens=$null; $errs=$null
$null = [System.Management.Automation.Language.Parser]::ParseFile(
  (Resolve-Path .\DiscordGames.ps1), [ref]$tokens, [ref]$errs)
"errs=$(@($errs).Count)"
```

```powershell
# Smoke tests (no Pester): copies the script to a temp dir and dot-sources it
pwsh -NoProfile -File .\tests\Invoke-SmokeTests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Invoke-SmokeTests.ps1   # 5.1 too
```

The tests cover pure logic, subprocess CLI exit codes, and run reconciliation. Verify UI changes
by launching the menu and walking the affected path (conhost and Windows Terminal).
Dot-sourcing the script loads functions without starting the menu (guard at the top of Main) —
keep side effects out of the function/param section. The script must stay PowerShell 5.1
compatible (no `??`, `?.`, ternary, `&&`). Prefer `ConvertFrom-JsonText` when loading a JSON
array: PowerShell 5.1 emits `[ ... ]` as one nested array object when piped, while 7 emits its
items. `Save-Json` writes atomically (temp file + `File.Replace`, move/copy fallback).

## File encoding (important)

`DiscordGames.ps1` must be saved as **UTF-8 with BOM**. The file contains em-dashes
(`—`) and middle dots (`·`) in comments and UI strings. Without a BOM,
`[Parser]::ParseFile` and some IDEs read it as the system codepage (Windows-1252)
and report spurious parse errors. The BOM (`EF BB BF`) is the canonical signal that
the file is UTF-8. Re-add it if a tool strips it.

## UI conventions (must follow)

This is a console menu app. **All** prompts that ask the user to choose between
options must use the arrow-key menu pattern — never typed Y/n, yes/no, or any
free-text confirmation. This is a hard consistency rule.

### Navigation pattern (app-wide)

- **Up/Down or W/S** — move selection
- **Enter** — select
- **Left / B / Esc** — back / cancel (main menu: only **Esc** exits, so a stray Left/B can't close the app)
- **0–9** — direct option shortcuts
- **Space** — toggle in checklists

Footer text: `{Up/Down} or {W/S} move  |  {Enter} select  |  {Left} / {B} / {Esc} back`
(or `... cancel` for confirm dialogs). `{...}` marks a key: `Write-HintRow` draws keys Cyan,
words Gray and `|` DarkGray.

Colors carry meaning: Green = good / main action, Yellow = needs attention, Red = act now
(e.g. outdated quests export), DarkGray = unavailable (disabled rows the cursor skips) or
secondary (Back / Cancel rows, quests that can't be started). On the main menu, DarkGray means
unavailable only, so Exit stays Gray. Keep menu numbers stable: show an unavailable option
disabled (`Enabled = $false`) rather than hiding it.

### How to render a choice

Use `Select-FromMenuOptions` (arrow-key menu). For confirm/cancel dialogs, use
the `Confirm-MenuAction` helper which wraps `Select-FromMenuOptions` with a
two-option Confirm/Cancel layout and an optional summary block above the title.

```powershell
# Confirm/cancel dialog (replaces any Y/n prompt)
$ok = Confirm-MenuAction -Title 'Start queue?' -Summary $summaryLines `
  -ConfirmLabel 'Start queue' -CancelLabel 'Cancel' -ConfirmColor 'Green'
if (-not $ok) { return }

# Multi-option menu
$action = Select-FromMenuOptions -Options $options -Title $title `
  -Footer '{Up/Down} or {W/S} move  |  {Enter} select  |  {Left} / {B} / {Esc} back' -AllowBack
```

### When typed text IS allowed

Only for genuine free-text input: game search queries, duration entry
(`15m`, `1h30m`, `90s`), and the quest-queue subset field (`1,3` or `1-3`).
These use `Read-UserText` (which still honors Esc/B/back for cancel) — but the
prompt itself must not be a Y/n-style confirmation.

### Never introduce

- `Read-Host` for confirmations
- `[Y/n]`, `[y/N]`, `yes/no` prompts
- "Press Y to continue" style gates
- Modal message boxes (`MessageBox.Show`) — the app is console-based

## Activity host (the renamed game process)

The tool copies a built-in Windows binary to `Games\<Game>\<detectable-suffix>`
and launches it so Discord matches the running process's exe path suffix and
shows the activity. See [HOW_IT_WORKS.md](HOW_IT_WORKS.md) for the detection flow.

### Host binary (Resolve-SourceBinary)

`mshta.exe` only (System32, then SysWOW64); the tool throws a clear error if it is missing.
It gives the renamed process a real GUI window, so Discord's foreground-window detection
matches it even when Windows Terminal is the default console host. A renamed
`powershell.exe` / `cmd.exe` console loses foreground to Windows Terminal, which is why
there is no console fallback. `New-ActivityExecutable` re-copies the binary on every launch.

### HTA host UI (mshta.exe path)

`Write-ActivityHostHta` generates `data\.run\activity-host.hta`.
HTA runs in **IE's JScript engine (IE8 compat by default)** — keep these
constraints in mind when editing:

- **No ISO 8601 date strings** — `new Date("2026-07-20T...")` returns `NaN` in
  IE8. Pass the end time as a Unix epoch (ms) from PowerShell and use
  `new Date(epochMs)`.
- **No `textContent`** — IE8 lacks it. Use the `setText(el, txt)` helper that
  falls back to `innerText`.
- **Wrap `window.resizeTo` / `window.moveTo` in try/catch** — they can throw
  with `BORDER="dialog"`.
- **No `\uXXXX` escapes in JS strings** — use plain ASCII (`-` instead of `—`)
  to avoid encoding edge cases.
- **HTML-escape all user-supplied strings** (game name, quest name, exe path)
  via `ConvertTo-HtmlSafe` before injecting into the HTA.

### Testing activity host in isolation

Dot-source the script (loads functions only) and call the function under test:

```powershell
. .\DiscordGames.ps1
$hta = Join-Path $env:TEMP 'dg-test.hta'
$stubExe = Join-Path $env:TEMP 'dg-test-x.exe'
Write-ActivityHostHta -Path $hta -GameName 'Stalzone' -DetectablePath 'win64/x.exe' `
  -RunId 'abc' -DurationSeconds 60 -EndsAtMs ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() + 60000)
Copy-Item "$env:SystemRoot\System32\mshta.exe" $stubExe
Start-Process $stubExe -ArgumentList "`"$hta`"" -WindowStyle Minimized -PassThru
```

⚠️ Never call `ShowWindow` / `SetWindowPos` on `Process.MainWindowHandle` for the host: it is
a hidden helper window and touching it freezes the page's timers. `Hide-ActivityWindow`
finds the real "HTML Application Host Window Class" window instead, applies
`WS_EX_TOOLWINDOW`, clears `WS_EX_APPWINDOW`, and calls `ShowWindow(h, 7)`
(`SW_SHOWMINNOACTIVE`); it retries ten 200 ms polls and warns if the window never appears.
The HTA sets `SHOWINTASKBAR="no"` so the host stays off the taskbar
and Alt+Tab. The console is the only visible/controllable window; the page sizes itself with
`window.resizeTo` (do not add `WINDOWSTATE="minimize"` — it makes the restored size huge).

## Concurrency / lifecycle

- One activity at a time: `Test-ActivityBusy` gates every start.
- No background timer process. Per-run state lives in `data\.run\` (`active.json`,
  `activity-host.hta`, `done/skip/stop.flag`). The HTA writes `done.flag` (run id) when its
  countdown ends. `Complete-ActivityRun` is the only writer of local completion and is
  idempotent; `Get-ActivityState` reconciles dead runs and completes runs still alive 3 s
  past their end (`Complete-ElapsedRun`). For a completed run with `DeferSpoofHistory`,
  `Complete-ActivityRun` also reconciles `Add-SpoofHistory` + `Remove-BadgeRetry` (idempotent,
  independently best-effort); a stopped deferred run leaves both untouched.
- `Start-Activity` cleanup: a stub-creation failure removes the partial marked folder in
  `New-ActivityExecutable`; any later failure in `Start-Activity` stops the partially started
  process and waits (up to 3 s), clears flags, removes `active.json` and the HTA, removes the
  stub folder, then rethrows. `active.json` persists `DeferSpoofHistory`.
- Badge session lock and external stop: `Open-BadgeSession` holds `data\.run\badge.lock`
  exclusively and assigns a per-run `badge-stop-<id>.flag`; `Get-BadgeSessionId` treats an
  unlocked lock file as stale, and `Request-BadgeStop` writes the per-run flag. Menu `[3]` and
  CLI `-Stop` call `Request-BadgeStop` before `Stop-Activity`; Main skips `Remove-StaleStubs`
  while a badge session is active, and `Start-Activity` rejects non-deferred starts while one is
  active. `Invoke-BadgeRunGames` checks the stop flag before each game and `Wait-WithControls`
  checks it during games and gaps; `finally` removes the flag and disposes the lock. An
  unexpected host exit (`'stopped'`) is recorded as a failed game and must not call global
  `Stop-Activity`.
- `Stop-Activity` kills the marker PID, its children, and anything running from a marked stub folder (`$StubMarker`) under `GamesRoot`. Cleanup only deletes marked folders.
- Queue (`Invoke-QuestRun`): random 30–60 s gaps, `S` skip, `Q`/`Esc`/`Left`/`B` exit; the HTA
  Skip/Exit buttons write flag files polled by `Wait-WithControls` (flags are checked before
  the process-exit check). Skipped / stopped runs are never marked complete. See
  [HOW_IT_WORKS.md](HOW_IT_WORKS.md) for the full lifecycle.
- Badge farmer (`Invoke-BadgeFarm`, menu `[7]`): `[1]` Start-BadgeRun (blank count defaults
  to 3, accepts `all`/`*`/`0` = every unused game via `ConvertTo-BadgeGameCount -DefaultCount 3`,
  15m–2h per game via `ConvertTo-BadgeDurationSeconds`), `[2]` Set-BadgeCount,
  `[3]` Show-BadgeDetectionLog, `[4]` Start-BadgeFarmAll (unattended all unused games),
  `[0]` Back. Keep menu numbers stable.
  `Get-BadgeRunPicks -WantCount` (0 = all) uses single-scan `Get-EligibleDetectableGames` and
  excludes spoof history, quests export, completed quests and Discord detection-log names,
  except `data\badge-retry.json` entries (skipped/stopped/failed/interrupted games). Retry
  entries are selected first in queue order, then remaining slots are filled with random fresh
  eligible games; a queued app id also protects its current name from a stale retry display name.
  `Invoke-BadgeRunGames -Picks -Seconds` is the shared unattended loop: `Add-BadgeRetry`
  before each launch, `Start-Activity ... -IsQueue -DeferSpoofHistory`, `S` skip,
  `Q`/Esc/Left/B stop, 30–60 s gaps (S skip-wait after 15 s), continues past per-game
  failures and stops after 5 consecutive failures, `Test-DiscordDetectedGame` 1.5 s after
  completion, `Add-BadgeRun` + `Add-SpoofHistory` + `Remove-BadgeRetry` only on completion,
  `Set-BadgeKeepAwake -On $true` with reset `-On $false` in `finally`, final summary printing.
  Each post-completion step (log check, run history, spoof history, retry clear) has its own
  try/catch warning so a bookkeeping failure never blocks counting the completed game.
  `Set-BadgeKeepAwake` exposes the native `SetThreadExecutionState` result + `LastError`
  (`Invoke-BadgeKeepAwakeNative`), warns with the Win32 error and returns `$false` on failure
  or exception; the run warns, continues, and only resets when enabling succeeded.
  `Invoke-BadgeFarmCli` (`-BadgeFarm`, optional `-BadgeCount`, `-Duration` per game) is
  prompt-free and must not call `Wait-ForUserContinue`. In the CLI blank `-BadgeCount` means
  all unused (`-DefaultCount 0`), unlike menu `[1]`. `Get-CliValidationError` runs in Main
  before `Initialize-Workspace`, `Remove-StaleStubs`, UI setup or any detectable-app fetch:
  invalid/conflicting flags exit `2` without creating `data\` / `Games\`. Main routes the CLI
  summary through `Get-BadgeFarmExitCode`: `0` only when every planned game completed
  (`Total > 0`, no skip/fail/stop/error), `1` otherwise / pre-flight / unexpected exception,
  `2` invalid flags.
- `Start-Activity -DeferSpoofHistory` skips `Add-SpoofHistory` at launch; normal quest/free
  runs keep writing it at launch. Badge runs write it only when a game completes (or on later
  reconciliation of a completed deferred run).

## Privacy / safety

- Release packages from v1.3.1 onward include `app\AutoUpdate.ps1` + `app\VERSION`; `Start Discord Games.cmd` runs Windows PowerShell on the updater in a nested `setlocal` with `PSModulePath` cleared (a parent PowerShell 7 module path breaks 5.1 autoloading), before bundled pwsh starts. Updates check GitHub `releases/latest`, verify SHA-256 when supplied, reject unsafe ZIP paths, confirm staged scripts parse and match the release version, preserve `Your_Quests.json*`, `data\`, `Games\`, `runtime\` and `*.json.bak`, and write `app\VERSION` last. Update failures fall through to the installed app. Source checkouts do not auto-update; installs older than v1.3.1 need one manual update, extracted over the old folder: the package ships a root `Launch.cmd` forwarder (`tools\Launch.cmd`), and `Move-LegacyUserData` (Main, before `Initialize-Workspace`, release layout only) moves the root `Your_Quests.json`/`quests.json`, `.bak` and `data\` (not `.run\`) into `app\` without overwriting anything except the empty placeholder.
- No Discord token in repo or runtime. Public network calls are Discord
  `applications/detectable` for app matching and GitHub Releases for update checks/downloads;
  no user data is sent.
- `Your_Quests.json` contains account-linked progress — never log, never commit,
  never include in zips for sharing.
- Never modify `.gitignore` security-related entries to work around CI/build
  failures. Escalate to the user instead.
- **Never implement disk-level token extraction** from Discord's LevelDB files
  or DPAPI-encrypted stores. That is the technique used by token-stealer malware
  (scan LevelDB → DPAPI decrypt → AES-GCM decrypt → persist/transmit token) and
  would violate the "no token in runtime" rule.
- **Never read the Discord token from `localStorage` in a console snippet.**
  Earlier versions of this tool tried that — it works on discord.com in a
  browser but returns an encrypted string in the desktop app (Electron
  safeStorage), and reading the token at all is unnecessary for the import
  flow. The current import method is passive Network tab observation only.
- **Game Variety badge data is local-only.** `data\badge-state.json` (last profile
  count entered by the user), `data\badge-runs.json` (badge-run history), and
  `data\badge-retry.json` (unfinished game ids/names queued for retry) are user data.
  Detection verification only parses `handleRunningGamesChange` lines
  from `%APPDATA%\discord*\logs\renderer_js.log` (read-only, last 8 MB per
  channel); it never reads tokens, LevelDB, DPAPI stores or calls Discord APIs.

## Quests import flow

`Your_Quests.json` is a Discord `quests/@me` API response. One import method,
documented in `Show-QuestsHelp` (menu [4]):

### Network tab (passive observation, no token handling)

1. `Ctrl+Shift+I` → Network tab, filter `quests/@me`
2. Open Quests tab / refresh until request appears
3. Click request → Response → Copy all JSON
4. Either paste into `Your_Quests.json` manually, or use menu [4] → Import

The user is a passive observer reading a request Discord's own client already
made. No token is read, no API call is initiated from the user's side.

### Key functions

| Concern | Functions |
|---------|-----------|
| Clipboard import | `Import-QuestsFromClipboard` (validates with one parse, backs up, saves) |
| Export parsing | `Read-QuestsExport` (raw text or path; memoized), `Test-QuestsExportReady` |
| Help screen | `Show-QuestsHelp` (menu [4]; instructions live in `$script:ImportSteps`) |

`Import-QuestsFromClipboard` creates a `.json.bak` backup of the existing `Your_Quests.json`
before overwriting. Content that doesn't parse or has no quests never clobbers a good file.

## Git / commits

- Tracked: `DiscordGames.ps1`, `Start Discord Games.cmd`, `VERSION`, `README.md`,
  `HOW_IT_WORKS.md`, `AGENTS.md`, `.gitignore`, `tests/`, `tools/`.
- Ignored: `Your_Quests.json`, `data/`, `Games/`, `*.lnk`, `*.zip`, OS junk.
- Commit message style: short imperative summary, focus on why.
- Do not push unless explicitly asked. Do not commit if there are no changes.

## Extension points (where to look in DiscordGames.ps1)

| Concern | Functions |
|---------|-----------|
| Menu / keys | `Select-FromMenuOptions` (`-MultiSelect`, `-EscapeOnlyBack`), `Write-HintRow` / `Split-KeyHint` (footer key colors), `Get-MenuAction`, `Get-WaitAction`, `Invoke-InteractiveMenu`, `Confirm-MenuAction` |
| Detectable fetch/cache | `Get-DetectableApps`, `Find-DetectableGames`, `ConvertFrom-JsonText` (5.1/7 JSON array normalization) |
| State writes | `Save-Json` (atomic temp + replace/fallback) |
| Game binary layout | `New-ActivityExecutable` (removes partial folder on copy failure), `Remove-GameStub`, `Remove-StaleStubs`, `Test-StubFolder`, `Resolve-SourceBinary` |
| Launch + wait | `Start-Activity` (incl. `-DeferSpoofHistory`, failure cleanup), `Wait-WithControls`, `Wait-SingleRun`, `Write-ActivityHostHta` (`SHOWINTASKBAR="no"`), `Hide-ActivityWindow` (tool window + minimize, warns after retry budget) |
| Run state | `Get-ActivityState`, `Complete-ActivityRun` (deferred spoof/retry reconcile), `Complete-ElapsedRun`, `Stop-Activity`, `Test-ActivityBusy` |
| CLI validation | `Get-CliValidationError` (before workspace/network), `Get-BadgeFarmExitCode` |
| Flows | `Invoke-QuestPicker`, `Invoke-QuestRun`, `Invoke-FreeActivity`, `Invoke-BadgeFarm`, `Start-BadgeRun`, `Start-BadgeFarmAll`, `Invoke-BadgeRunGames`, `Invoke-BadgeFarmCli` |
| Quest parse / filter | `Read-QuestsExport`, `ConvertTo-QuestRow`, `Get-PlayableQuests`, `Get-QuestRunSeconds`, `Get-QuestsSummary` / `Get-QuestsStatus` (main-menu ready count + export age) |
| Quest → game | `Resolve-QuestLaunch` (by the task's app ids; name only without ids), `Get-DetectableIndex`, `Get-QuestLaunchHint`, `Write-QuestLaunchProblem` |
| Game Variety badge | `Get-BadgeTier`, `Test-BadgeDuration`, `ConvertTo-BadgeGameCount`, `ConvertTo-BadgeDurationSeconds`, `Get-BadgeStatusLine`, `Get-BadgeRequirementRows`, `Get-EligibleDetectableGames`, `Get-RandomDetectableGames`, `Get-BadgeRunPicks`, `Get-BadgePickNameRows`, `Read-BadgeRetry`, `Add-BadgeRetry`, `Remove-BadgeRetry`, `Set-BadgeKeepAwake`, `Invoke-BadgeKeepAwakeNative`, `Read-BadgeMinutesPerGame`, `Get-DiscordLogPaths`, `ConvertFrom-DiscordGameLog`, `Read-DiscordGameLog`, `Get-DiscordDetectedGames`, `Test-DiscordDetectedGame`, `Read-BadgeState`, `Save-BadgeState`, `Read-BadgeRuns`, `Add-BadgeRun`, `Invoke-BadgeFarm`, `Start-BadgeRun`, `Start-BadgeFarmAll`, `Invoke-BadgeRunGames`, `Invoke-BadgeFarmCli`, `Get-CliValidationError`, `Get-BadgeFarmExitCode`, `Set-BadgeCount`, `Show-BadgeDetectionLog` |
| Local complete store | `Add-LocalCompletedQuest`, `quests.completed.json` |
| First-run scaffold | `Initialize-Workspace`, `Move-LegacyUserData` / `Get-QuestsFileCount` (v1.2.0-and-older folder migration) |
| Header banner | `New-BannerRows`, `Write-ConsoleRow`, `Format-ConsoleHyperlink` |
| Auto-update | `tools\AutoUpdate.ps1`: `ConvertTo-AppVersion`, `Get-InstalledAppVersion`, `Select-ReleaseUpdateAsset`, `Test-ArchiveHasSafePaths`, `Test-FileSha256`, `Test-PowerShellFileParses`, `Copy-ReleaseUpdate`, `Invoke-DiscordGamesUpdate`; `Start Discord Games.cmd` calls it before bundled pwsh |
