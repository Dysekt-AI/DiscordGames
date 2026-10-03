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

# Parse-check the script (BOM is UTF-8; required for non-ASCII chars to parse)
$tokens=$null; $errs=$null
$null = [System.Management.Automation.Language.Parser]::ParseFile(
  (Resolve-Path .\DiscordGames.ps1), [ref]$tokens, [ref]$errs)
"errs=$(@($errs).Count)"
```

There is no Pester test suite. Verify changes by launching the menu and walking
the affected path. For activity-host changes, see "Testing activity host" below.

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
- **Left / B / Esc** — back / cancel
- **0–9** — direct option shortcuts
- **Space** — toggle in checklists

Footer text: `Up/Down or W/S  |  Enter select  |  Left / B / Esc back`
(or `... Left / B / Esc cancel` for confirm dialogs).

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
  -Footer 'Up/Down or W/S  |  Enter select  |  B / Esc back' -AllowBack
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

### Host binary order (Resolve-SourceBinary)

1. `mshta.exe` (preferred) — GUI window owned by the renamed process; works
   even when Windows Terminal is the default console host (WT steals foreground
   from console-based hosts like `powershell.exe`, breaking Discord detection).
2. `powershell.exe` — own console via `Start-Process`; fallback when mshta is
   unavailable.
3. `cmd.exe` — last resort; wraps the PowerShell UI host.

`New-ActivityExecutable` always re-copies the chosen binary over the stub on
each launch, so old `powershell.exe` stubs auto-upgrade to `mshta.exe`.

### HTA host UI (mshta.exe path)

`Write-ActivityHostHta` generates `data\.hosts\<AppId>\activity-host.hta`.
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

Don't dot-source the full script (it launches the interactive menu). Extract
the function under test into a standalone `.ps1` and call it directly:

```powershell
# 1. Generate the HTA with the exact failing values
Write-ActivityHostHta -ScriptPath $htaPath -GameName 'Stalzone' `
  -DetectablePath 'win64/stalzoneclient-win64-shipping.exe' `
  -DurationSeconds 965 -EndsAtIso '2026-07-20T23:51:48.7643199-04:00' `
  -QuestName 'STALZONE'

# 2. Copy mshta.exe to a renamed stub and launch it
Copy-Item "$env:SystemRoot\System32\mshta.exe" $stubExe
$p = Start-Process -FilePath $stubExe -ArgumentList "`"$htaPath`"" -PassThru
Start-Sleep -Milliseconds 3000
$p.Refresh()
# Process should be alive with ProcessName = the detectable exe leaf name
```

## Concurrency / lifecycle

- Only one activity at a time. `Write-ActivityBusyMessage` / `Test-ActivityRunning`
  gate new starts.
- Auto-close timer (`Start-ActivityAutoClose`) is a hidden PowerShell process
  that sleeps, then force-stops the activity PID and marks the quest complete
  locally. It operates on PID + `GamesRoot` path scanning — host-binary agnostic.
- `Stop-ActivityProcesses` kills the activity PID and any children, plus a
  fallback scan of anything running from under `GamesRoot`.
- `Remove-GameActivityFiles` deletes `Games\<Game>\` after a finished run, but
  only if no process is still running from that folder.

## Queue controls

Quest queues (`Invoke-QuestPlayQueue`) run a sequence of activities with random
3–7 minute gaps between them. The queue is driven by the PowerShell console
window — closing it cancels the queue (in-flight activity may continue until
its timer/stop).

### Controls (during a quest and during gaps)

| Action | Keyboard | HTA button |
|--------|----------|------------|
| Skip current quest (advance to next) | `S` | Skip quest |
| Exit entire queue | `Q` / `Esc` / `Left` / `B` | Exit queue |
| End activity only (no queue advance) | — | End activity |

Skipped and stopped quests are **never** marked complete locally — only quests
that run to their scheduled end (`Wait-ActivityProcessExit` returns `$true`)
get `Add-LocalCompletedQuest`.

### Signal files (HTA → queue loop)

The HTA runs in a separate process (`mshta.exe`) and cannot directly signal the
PowerShell queue loop. Instead, HTA buttons write flag files via
`ActiveXObject("Scripting.FileSystemObject")`:

| File | Meaning |
|------|---------|
| `data\.queue\skip.flag` | Skip current quest |
| `data\.queue\stop.flag` | Exit entire queue |

The queue loop polls these via `Get-QueueSignal` every 250ms during
`Wait-ActivityProcessExit -AllowQueueControl` and during gap waits.
`Clear-QueueSignals` is called at queue start, before each quest, and after
each quest/gap to prevent stale signals.

### Key functions

| Concern | Functions |
|---------|-----------|
| Signal files | `Get-QueueSignalDir`, `Set-QueueSignal`, `Get-QueueSignal`, `Clear-QueueSignals` |
| Queue loop | `Invoke-QuestPlayQueue` |
| Wait with controls | `Wait-ActivityProcessExit -AllowQueueControl` |
| HTA queue buttons | `Write-ActivityHostHta -IsQueue` (adds Skip/Exit buttons + `writeSignal` JS) |
| Thread IsQueue | `Start-GameActivitySilent -IsQueue` → `Start-ActivityProcess -IsQueue` → `Write-ActivityHostHta -IsQueue` |

## Privacy / safety

- No Discord token in repo or runtime. The only public network call is
  `applications/detectable` for app matching.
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

## Quests import flow

`Your_Quests.json` is a Discord `quests/@me` API response. One import method,
documented in `Show-QuestsHelp` (menu [6]):

### Network tab (passive observation, no token handling)

1. `Ctrl+Shift+I` → Network tab, filter `quests/@me`
2. Open Quests tab / refresh until request appears
3. Click request → Response → Copy all JSON
4. Either paste into `Your_Quests.json` manually, or use menu [7]

The user is a passive observer reading a request Discord's own client already
made. No token is read, no API call is initiated from the user's side.

### Key functions

| Concern | Functions |
|---------|-----------|
| Clipboard import | `Import-QuestsFromClipboard` (reads, validates, backs up, saves) |
| JSON validation | `Test-QuestsExportJson` (raw string → bool), `Test-QuestsExportReady` (file path → bool) |
| Help screen | `Show-QuestsHelp` (menu [6], shows the method + import action) |
| Quick import | Menu [7] → `Import-QuestsFromClipboard` directly |

`Import-QuestsFromClipboard` creates a `.json.bak` backup of the existing
`Your_Quests.json` before overwriting. Validation rejects clipboard content
that doesn't parse as JSON or doesn't contain a `quests` array (or bare array)
with at least one quest — so a stale clipboard won't clobber a good file.

## Git / commits

- Tracked: `DiscordGames.ps1`, `Start Discord Games.cmd`, `README.md`, `HOW_IT_WORKS.md`,
  `AGENTS.md`, `.gitignore`.
- Ignored: `Your_Quests.json`, `data/`, `Games/`, `*.lnk`, `*.zip`, OS junk.
- Commit message style: short imperative summary, focus on why.
- Do not push unless explicitly asked. Do not commit if there are no changes.

## Extension points (where to look in DiscordGames.ps1)

| Concern | Functions |
|---------|-----------|
| Menu / keys | `Select-FromMenuOptions`, `Invoke-InteractiveMenu`, `Read-MenuKey`, `Confirm-MenuAction` |
| Detectable fetch/cache | `Get-DetectableApps` |
| Game binary layout | `New-ActivityExecutable`, `Remove-GameActivityFiles`, `Resolve-SourceBinary` |
| Launch + timer | `Start-ActivityProcess`, `Start-ActivityAutoClose`, `Write-ActivityHostHta`, `Write-ActivityHostScript`, `Wait-ActivityProcessExit` |
| Quest parse / filter | `Get-QuestState`, `Get-PlayableQuestRows`, `Get-DesktopQuestRows`, `Test-QuestsExportJson`, `Import-QuestsFromClipboard` |
| Local complete store | `Add-LocalCompletedQuest`, `quests.completed.json` |
| First-run scaffold | `Initialize-Workspace` |
| Console size / wrap | `Ensure-ConsoleLayout`, `Format-MenuTextLines` |
| Quest summary display | `Show-PlayableQuestSummary` (writes), `Format-PlayableQuestSummary` (returns) |
