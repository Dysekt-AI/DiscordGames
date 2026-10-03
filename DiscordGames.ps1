<#
.SYNOPSIS
  Discord Games — interactive activity + offline quest helper.

.DESCRIPTION
  Single PowerShell script. All paths are relative to this script's folder so the
  project is portable across Windows machines.

  Double-click:  Start Discord Games.cmd  (shipped; works without .ps1 file association)
  Terminal:      pwsh -ExecutionPolicy Bypass -File .\DiscordGames.ps1

  Menu (default with no args):
    - [1] Start PLAY quest game (primary)
    - browse quests, stop activity
    - free/misc any-game activity (optional)
    - [6] how to update Your_Quests.json (console snippet + Network tab)
    - [7] import quests from clipboard (after running snippet in Discord)

  Optional CLI:
    -Game / -Duration / -Stop / -ListQuests / -PlayQuests / ...

.EXAMPLE
  .\DiscordGames.ps1
  Interactive menu.

.EXAMPLE
  .\DiscordGames.ps1 -Game "Delta Force" -Duration 15m

.EXAMPLE
  .\DiscordGames.ps1 -Stop

.EXAMPLE
  .\DiscordGames.ps1 -ListQuests -PlayQuests

.NOTES
  Activity Privacy must be on in Discord.
  Quests: export GET quests/@me from Discord (console snippet or DevTools Network) into Your_Quests.json (no token).

  Credits:
    Built by DysektAI  — https://github.com/DysektAI  · https://DysektAI.com/
    Thanks to Err0rCZE — https://github.com/ErrorCZE · https://tarkovbot.eu/
    for sharing the details that made this approach possible.
#>

[CmdletBinding()]
param(
  [string]$Game,
  [string]$ExeName,
  [string]$Duration,
  [string]$GamesRoot,
  [string]$QuestsFile,
  [switch]$ListOnly,
  [switch]$ListQuests,
  [switch]$PlayQuests,
  [switch]$IncludeCompleted,
  [switch]$IncludeExpired,
  [switch]$IncludeNotStarted,
  [switch]$Stop,
  [switch]$NoLaunch,
  [switch]$NoDurationPrompt,
  [switch]$Menu,
  [int]$MaxResults = 25
)

$ErrorActionPreference = 'Stop'
$Host.UI.RawUI.WindowTitle = 'Discord Games'

# Always resolve from the script's own location (portable — never hardcode a user path).
$scriptBase = if (-not [string]::IsNullOrWhiteSpace($PSScriptRoot)) {
  $PSScriptRoot
} elseif ($MyInvocation.MyCommand.Path) {
  Split-Path -Parent $MyInvocation.MyCommand.Path
} elseif ($PSCommandPath) {
  Split-Path -Parent $PSCommandPath
} else {
  (Get-Location).Path
}

# Tool-generated state lives under data\ so the root stays clean for sharing.
$DataRoot = Join-Path $scriptBase 'data'

if ([string]::IsNullOrWhiteSpace($GamesRoot)) {
  $GamesRoot = Join-Path $scriptBase 'Games'
}

# Prefer Your_Quests.json; accept legacy quests.json if that is what the user has.
if ([string]::IsNullOrWhiteSpace($QuestsFile)) {
  $preferredQuests = Join-Path $scriptBase 'Your_Quests.json'
  $legacyQuests = Join-Path $scriptBase 'quests.json'
  if (Test-Path -LiteralPath $preferredQuests) {
    $QuestsFile = $preferredQuests
  } elseif (Test-Path -LiteralPath $legacyQuests) {
    $QuestsFile = $legacyQuests
  } else {
    $QuestsFile = $preferredQuests
  }
}

# Slim auto-built index of desktop-relevant quests (mobile-only stripped).
# Regenerated whenever Your_Quests.json changes. Full export is never modified.
$QuestsDesktopCache = Join-Path $DataRoot 'quests.desktop.json'

# Locally finished PLAY quests (export can stay stale until you re-export from Discord).
# Used so completed runs disappear from [1] without waiting for a new quests/@me dump.
$QuestsCompletedFile = Join-Path $DataRoot 'quests.completed.json'

function Initialize-Workspace {
  <#
    First-run scaffold for a clean clone:
      - data\              runtime state
      - Games\             temporary activity stubs
      - Your_Quests.json   placeholder (user imports Discord export via menu [7] or pastes here)
    Entry point is Start Discord Games.cmd (shipped). None of the above are committed (see .gitignore).
  #>
  if (-not (Test-Path -LiteralPath $DataRoot)) {
    New-Item -ItemType Directory -Force -Path $DataRoot | Out-Null
  }
  if (-not (Test-Path -LiteralPath $GamesRoot)) {
    New-Item -ItemType Directory -Force -Path $GamesRoot | Out-Null
  }

  # Placeholder only — never overwrite a real export (any non-empty file the user owns).
  $needQuestsStub = $false
  if (-not (Test-Path -LiteralPath $QuestsFile)) {
    $needQuestsStub = $true
  } else {
    try {
      $fi = Get-Item -LiteralPath $QuestsFile
      if ($fi.Length -eq 0) {
        $needQuestsStub = $true
      } else {
        $raw = Get-Content -LiteralPath $QuestsFile -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
        if ([string]::IsNullOrWhiteSpace($raw)) { $needQuestsStub = $true }
      }
    } catch {
      $needQuestsStub = $true
    }
  }

  if ($needQuestsStub) {
    $stub = @'
{
  "quests": []
}
'@
    # UTF8 no BOM so paste-over from Discord editors stays simple
    [IO.File]::WriteAllText($QuestsFile, $stub.TrimStart() + [Environment]::NewLine)
  }

  # Drop obsolete local shortcuts from older installs (Start Discord Games.cmd is the only launcher now).
  foreach ($legacy in @('Launch.lnk', 'PowerShell7.lnk', 'Discord Game.lnk')) {
    $p = Join-Path $scriptBase $legacy
    if (Test-Path -LiteralPath $p) {
      Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
    }
  }
}

Initialize-Workspace

function Get-PowerShell7ExeCandidates {
  # All places pwsh may live on this machine (machine-local, never hardcode a user path).
  $list = @(
    (Join-Path ${env:ProgramFiles} 'PowerShell\7\pwsh.exe'),
    (Join-Path ${env:ProgramFiles} 'PowerShell\7-preview\pwsh.exe'),
    (Join-Path ${env:ProgramFiles(x86)} 'PowerShell\7\pwsh.exe')
  )
  # Local/user-scoped installs (e.g. scoop, winget user, portable)
  if ($env:LOCALAPPDATA) {
    $list += @(
      (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages\Microsoft.PowerShell_Microsoft.Winget.Source_8wekyb3d8bbwe\pwsh.exe'),
      (Join-Path $env:LOCALAPPDATA 'Programs\PowerShell\7\pwsh.exe'),
      (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\pwsh.exe')
    )
  }
  if ($env:USERPROFILE) {
    $list += @(
      (Join-Path $env:USERPROFILE 'scoop\apps\pwsh\current\pwsh.exe'),
      (Join-Path $env:USERPROFILE 'scoop\shims\pwsh.exe')
    )
  }
  return $list
}

function Get-PowerShell7Exe {
  # Returns pwsh.exe only (never Windows PowerShell 5.1). $null if not installed.
  foreach ($c in (Get-PowerShell7ExeCandidates)) {
    if ($c -and (Test-Path -LiteralPath $c)) { return $c }
  }

  $cmd = Get-Command pwsh -ErrorAction SilentlyContinue
  if ($cmd -and $cmd.Source -and (Test-Path -LiteralPath $cmd.Source)) {
    $src = [string]$cmd.Source
    # WindowsApps shim may exist as a 0-byte alias — only accept a real file
    try {
      $item = Get-Item -LiteralPath $src -ErrorAction SilentlyContinue
      if ($item -and $item.Length -gt 0) { return $src }
      if ($item -and $item.LinkType) { return $src }
    } catch {}
    if (Test-Path -LiteralPath $src) { return $src }
  }
  return $null
}

function Get-PreferredPowerShellExe {
  # Prefer PowerShell 7+ (pwsh) when installed; fall back to Windows PowerShell 5.1.
  $pwsh = Get-PowerShell7Exe
  if ($pwsh) { return $pwsh }
  return (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe')
}

function Write-Info([string]$msg)  { Write-Host $msg -ForegroundColor Cyan }
function Write-Ok([string]$msg)    { Write-Host $msg -ForegroundColor Green }
function Write-Warn2([string]$msg) { Write-Host $msg -ForegroundColor Yellow }
function Write-Err2([string]$msg)  { Write-Host $msg -ForegroundColor Red }

function Get-MarkerPath {
  Join-Path $DataRoot '.active.json'
}

function Get-TimerMarkerPath {
  Join-Path $DataRoot '.timers.json'
}

function Get-QueueSignalDir {
  Join-Path $DataRoot '.queue'
}

function Set-QueueSignal {
  <#
    Write a signal flag file that the queue loop polls.
    Used by HTA buttons (Skip quest / Exit queue) and keyboard handlers.
  #>
  param([Parameter(Mandatory)][ValidateSet('skip','stop')][string]$Type)
  $dir = Get-QueueSignalDir
  if (-not (Test-Path -LiteralPath $dir)) {
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
  }
  $path = Join-Path $dir "$Type.flag"
  Set-Content -LiteralPath $path -Value (Get-Date).ToString('o') -Encoding UTF8
}

function Get-QueueSignal {
  <#
    Returns 'skip', 'stop', or $null if no signal pending.
  #>
  $dir = Get-QueueSignalDir
  if (-not (Test-Path -LiteralPath $dir)) { return $null }
  $skipFile = Join-Path $dir 'skip.flag'
  $stopFile = Join-Path $dir 'stop.flag'
  if (Test-Path -LiteralPath $stopFile) { return 'stop' }
  if (Test-Path -LiteralPath $skipFile) { return 'skip' }
  return $null
}

function Clear-QueueSignals {
  $dir = Get-QueueSignalDir
  if (-not (Test-Path -LiteralPath $dir)) { return }
  Remove-Item -LiteralPath (Join-Path $dir 'skip.flag') -Force -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath (Join-Path $dir 'stop.flag') -Force -ErrorAction SilentlyContinue
}

function ConvertTo-DurationSeconds {
  param([string]$InputText)

  if ([string]::IsNullOrWhiteSpace($InputText)) { return 0 }

  $t = $InputText.Trim().ToLowerInvariant()
  if ($t -in @('0', 'none', 'off', 'forever', 'infinite', 'inf', '-')) { return 0 }

  # Plain number => minutes (e.g. "15" = 15 minutes)
  if ($t -match '^\d+$') {
    return [int]$t * 60
  }

  # MM:SS or HH:MM:SS
  if ($t -match '^\d{1,3}:\d{1,2}(:\d{1,2})?$') {
    $parts = $t.Split(':') | ForEach-Object { [int]$_ }
    if ($parts.Count -eq 2) {
      return ($parts[0] * 60) + $parts[1]
    }
    if ($parts.Count -eq 3) {
      return ($parts[0] * 3600) + ($parts[1] * 60) + $parts[2]
    }
  }

  # Composite: 1h30m15s / 15m / 90s / 1.5h
  if ($t -match '^(?:(\d+(?:\.\d+)?)h)?(?:(\d+(?:\.\d+)?)m)?(?:(\d+(?:\.\d+)?)s)?$' -and $t -match '[hms]') {
    $structured = [regex]::Match($t, '^(?:(\d+(?:\.\d+)?)h)?(?:(\d+(?:\.\d+)?)m)?(?:(\d+(?:\.\d+)?)s)?$')
    if ($structured.Success) {
      $hours = if ($structured.Groups[1].Success) { [double]$structured.Groups[1].Value } else { 0 }
      $mins  = if ($structured.Groups[2].Success) { [double]$structured.Groups[2].Value } else { 0 }
      $secs  = if ($structured.Groups[3].Success) { [double]$structured.Groups[3].Value } else { 0 }
      $total = [int][Math]::Round(($hours * 3600) + ($mins * 60) + $secs)
      if ($total -gt 0) { return $total }
    }
  }

  throw "Invalid duration '$InputText'. Try: 15, 15m, 15:30, 1:30:00, 90s, 1h30m, or 0/none."
}

function Format-DurationNice {
  param([int]$Seconds)
  if ($Seconds -le 0) { return 'until closed manually' }
  $ts = [TimeSpan]::FromSeconds($Seconds)
  if ($ts.TotalHours -ge 1) {
    return ('{0}h {1:D2}m {2:D2}s' -f [int]$ts.TotalHours, $ts.Minutes, $ts.Seconds)
  }
  if ($ts.TotalMinutes -ge 1) {
    return ('{0}m {1:D2}s' -f [int]$ts.TotalMinutes, $ts.Seconds)
  }
  return ('{0}s' -f $ts.Seconds)
}

function Read-DurationInteractive {
  param(
    [string]$Existing,
    [string]$DefaultHint,
    [switch]$AllowBack
  )

  if (-not [string]::IsNullOrWhiteSpace($Existing)) {
    return (ConvertTo-DurationSeconds $Existing)
  }

  if ($NoDurationPrompt) { return 0 }

  $back = Get-BackHint -Short
  $prompt = if ($DefaultHint) {
    if ($AllowBack) { "Duration [Enter = $DefaultHint, $back = back]" } else { "Duration [Enter = $DefaultHint]" }
  } else {
    if ($AllowBack) { "Duration [Enter = none, $back = back]" } else { 'Duration [Enter = none]' }
  }

  while ($true) {
    $raw = Read-UserText -Prompt $prompt -AllowBack:$AllowBack
    if ($AllowBack -and (Test-UserBackedOut $raw)) { return $null }
    $rawText = if ($null -eq $raw) { '' } else { [string]$raw }
    if ([string]::IsNullOrWhiteSpace($rawText)) {
      if ($DefaultHint) {
        try { return (ConvertTo-DurationSeconds $DefaultHint) } catch { return 0 }
      }
      return 0
    }
    try {
      return (ConvertTo-DurationSeconds $rawText)
    } catch {
      Write-Warn2 "Try 15m, 15:30, 1h30m, or 0 for no limit. $($back) returns."
    }
  }
}

function Stop-ActivityTimers {
  $timerMarker = Get-TimerMarkerPath
  if (-not (Test-Path $timerMarker)) { return }

  try {
    $timers = Get-Content -Raw $timerMarker | ConvertFrom-Json
    foreach ($t in @($timers)) {
      if ($t.TimerPid -and (Get-Process -Id $t.TimerPid -ErrorAction SilentlyContinue)) {
        Stop-Process -Id $t.TimerPid -Force -ErrorAction SilentlyContinue
        Write-Ok "Cancelled timer PID $($t.TimerPid)"
      }
    }
  } catch {
    Write-Warn2 "Could not read timer marker: $_"
  }

  Remove-Item $timerMarker -Force -ErrorAction SilentlyContinue
}

function Start-ActivityAutoClose {
  param(
    [Parameter(Mandatory)][int]$TargetPid,
    [Parameter(Mandatory)][int]$Seconds,
    [Parameter(Mandatory)][string]$GameName,
    [string]$QuestId = '',
    [string]$QuestName = '',
    [string]$QuestApp = '',
    [string]$FullPath = '',
    [string]$GameRoot = ''
  )

  if ($Seconds -le 0) { return $null }

  $completedPathEsc = $QuestsCompletedFile -replace "'", "''"
  $questIdEsc = $QuestId -replace "'", "''"
  $questNameEsc = $QuestName -replace "'", "''"
  $questAppEsc = $QuestApp -replace "'", "''"
  $gamesRootEsc = $GamesRoot -replace "'", "''"
  $fullPathEsc = $FullPath -replace "'", "''"
  $gameRootEsc = $GameRoot -replace "'", "''"
  $gameNameEsc = $GameName -replace "'", "''"

  # Hidden helper: wait N seconds, stop activity, mark complete (quest), clean Games stub.
  $helper = @"
`$ErrorActionPreference = 'SilentlyContinue'
`$targetPid = $TargetPid
`$seconds = $Seconds
`$completedPath = '$completedPathEsc'
`$questId = '$questIdEsc'
`$questName = '$questNameEsc'
`$questApp = '$questAppEsc'
`$gamesRoot = '$gamesRootEsc'
`$fullPath = '$fullPathEsc'
`$gameRoot = '$gameRootEsc'
`$gameName = '$gameNameEsc'
Start-Sleep -Seconds `$seconds
`$p = Get-Process -Id `$targetPid -ErrorAction SilentlyContinue
`$wasRunning = `$false
if (`$p) {
  `$wasRunning = `$true
  Stop-Process -Id `$targetPid -Force -ErrorAction SilentlyContinue
  Get-CimInstance Win32_Process -Filter "ParentProcessId = `$targetPid" | ForEach-Object {
    Stop-Process -Id `$_.ProcessId -Force -ErrorAction SilentlyContinue
  }
}
# Only mark complete if the process was still running when the timer fired
# (meaning it ran the full scheduled duration). If it was already dead, the
# user stopped early or Wait-ActivityProcessExit already handled it — don't
# mark complete here.
if (`$wasRunning -and `$questId -and `$completedPath) {
  try {
    `$store = @{ quests = @() }
    if (Test-Path -LiteralPath `$completedPath) {
      `$raw = Get-Content -LiteralPath `$completedPath -Raw -Encoding UTF8 | ConvertFrom-Json
      if (`$raw.quests) { `$store.quests = @(`$raw.quests) }
    }
    `$exists = `$false
    foreach (`$q in `$store.quests) {
      `$id = if (`$q.id) { [string]`$q.id } else { [string]`$q.Id }
      if (`$id -eq `$questId) { `$exists = `$true; break }
    }
    if (-not `$exists) {
      `$store.quests += [pscustomobject]@{
        id = `$questId
        name = `$questName
        app = `$questApp
        completed_at = (Get-Date).ToString('o')
        source = 'timer-complete'
      }
      [pscustomobject]@{
        updated_at = (Get-Date).ToString('o')
        quests = @(`$store.quests)
      } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath `$completedPath -Encoding UTF8
    }
  } catch {}
}
# Drop Games\<Game>\ stubs so finished quests don't leave permanent debris.
try {
  `$root = `$null
  if (`$gameRoot -and (Test-Path -LiteralPath `$gameRoot)) {
    `$root = (Resolve-Path -LiteralPath `$gameRoot).Path
  } elseif (`$fullPath) {
    `$probe = if (Test-Path -LiteralPath `$fullPath) {
      `$rp = (Resolve-Path -LiteralPath `$fullPath).Path
      if (Test-Path -LiteralPath `$rp -PathType Leaf) { Split-Path -Parent `$rp } else { `$rp }
    } else {
      Split-Path -Parent `$fullPath
    }
    `$gamesNorm = [IO.Path]::GetFullPath(`$gamesRoot).TrimEnd('\')
    while (`$probe -and `$probe.Length -gt `$gamesNorm.Length) {
      `$parent = Split-Path -Parent `$probe
      if (`$parent -and ([IO.Path]::GetFullPath(`$parent).TrimEnd('\') -ieq `$gamesNorm)) {
        `$root = `$probe
        break
      }
      `$probe = `$parent
    }
  }
  if (-not `$root -and `$gameName -and `$gamesRoot) {
    `$safe = (`$gameName -replace '[\\/:*?"<>|]', '_').Trim()
    if (`$safe) {
      `$candidate = Join-Path `$gamesRoot `$safe
      if (Test-Path -LiteralPath `$candidate) {
        `$root = (Resolve-Path -LiteralPath `$candidate).Path
      }
    }
  }
  if (`$root -and `$gamesRoot) {
    `$gamesNorm = [IO.Path]::GetFullPath(`$gamesRoot).TrimEnd('\')
    `$resNorm = [IO.Path]::GetFullPath(`$root).TrimEnd('\')
    if (`$resNorm.StartsWith(`$gamesNorm + '\', [StringComparison]::OrdinalIgnoreCase) -and (`$resNorm -ine `$gamesNorm)) {
      Start-Sleep -Milliseconds 400
      `$busy = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
        `$_.ExecutablePath -and (
          `$_.ExecutablePath.StartsWith(`$resNorm + '\', [StringComparison]::OrdinalIgnoreCase) -or
          `$_.ExecutablePath.Equals(`$resNorm, [StringComparison]::OrdinalIgnoreCase)
        )
      }
      if (-not `$busy) {
        Remove-Item -LiteralPath `$root -Recurse -Force -ErrorAction SilentlyContinue
      }
    }
  }
} catch {}
"@

  $psExe = Get-PreferredPowerShellExe
  $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($helper))
  $timerProc = Start-Process -FilePath $psExe -WindowStyle Hidden -PassThru -ArgumentList @(
    '-NoProfile',
    '-ExecutionPolicy', 'Bypass',
    '-WindowStyle', 'Hidden',
    '-EncodedCommand', $encoded
  )

  $record = [pscustomobject]@{
    TimerPid  = $timerProc.Id
    TargetPid = $TargetPid
    Seconds   = $Seconds
    Game      = $GameName
    QuestId   = $QuestId
    EndsAt    = (Get-Date).AddSeconds($Seconds).ToString('o')
    StartedAt = (Get-Date).ToString('o')
  }

  $timerMarker = Get-TimerMarkerPath
  $markerDir = Split-Path -Parent $timerMarker
  if (-not (Test-Path $markerDir)) {
    New-Item -ItemType Directory -Force -Path $markerDir | Out-Null
  }
  @($record) | ConvertTo-Json -Depth 5 | Set-Content -Path $timerMarker -Encoding UTF8

  return $record
}

function Stop-ActivityProcesses {
  param([switch]$Quiet)

  $marker = Get-MarkerPath
  $stopped = 0

  Stop-ActivityTimers

  if (Test-Path $marker) {
    try {
      $active = Get-Content -Raw $marker | ConvertFrom-Json
      foreach ($item in @($active)) {
        if ($item.Pid -and (Get-Process -Id $item.Pid -ErrorAction SilentlyContinue)) {
          # Nested live-UI PowerShell (child of renamed cmd host) must die with the activity
          try {
            Get-CimInstance Win32_Process -Filter "ParentProcessId = $($item.Pid)" -ErrorAction SilentlyContinue |
              ForEach-Object {
                Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
              }
          } catch {}
          Stop-Process -Id $item.Pid -Force -ErrorAction SilentlyContinue
          if (-not $Quiet) {
            Write-Ok "Stopped PID $($item.Pid) ($($item.ProcessName)) [$($item.Game)]"
          }
          $stopped++
        }
      }
    } catch {
      if (-not $Quiet) {
        Write-Warn2 "Could not read active marker: $_"
      }
    }
  }

  # Fallback: anything under GamesRoot still running
  $procs = Get-CimInstance Win32_Process | Where-Object {
    $_.ExecutablePath -and $_.ExecutablePath.StartsWith($GamesRoot, [StringComparison]::OrdinalIgnoreCase)
  }
  foreach ($p in $procs) {
    Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
    if (-not $Quiet) {
      Write-Ok "Stopped PID $($p.ProcessId) ($($p.Name))"
    }
    $stopped++
  }

  if (Test-Path $marker) {
    Remove-Item $marker -Force -ErrorAction SilentlyContinue
  }

  if (-not $Quiet) {
    if ($stopped -eq 0) {
      Write-Warn2 'No activity processes were running.'
    } else {
      Write-Ok "Stopped $stopped process(es)."
    }
  }

  return $stopped
}

function Clear-UiScreen {
  try {
    Clear-Host
    [Console]::SetCursorPosition(0, 0)
    [Console]::CursorVisible = $true
    [Console]::ResetColor()
  } catch {
    try { Clear-Host } catch {}
  }
}

function Ensure-ConsoleLayout {
  <#
    Prefer a wider console so menu headers (paths/status) aren't hard-truncated.
    Best-effort only — Windows Terminal / some hosts ignore resize.
  #>
  try {
    $minW = 110
    $minH = 34
    $ui = $Host.UI.RawUI
    $buf = $ui.BufferSize
    $win = $ui.WindowSize

    $bufW = [Math]::Max([int]$buf.Width, $minW)
    $bufH = [Math]::Max([int]$buf.Height, 300)
    $winW = [Math]::Max([int]$win.Width, [Math]::Min($minW, $bufW))
    $winH = [Math]::Max([int]$win.Height, [Math]::Min($minH, $bufH))

    # Buffer must be >= window on each dimension
    if ($bufW -lt $winW) { $bufW = $winW }
    if ($bufH -lt $winH) { $bufH = $winH }

    if ($bufW -ne $buf.Width -or $bufH -ne $buf.Height) {
      $ui.BufferSize = New-Object System.Management.Automation.Host.Size $bufW, $bufH
    }
    if ($winW -ne $win.Width -or $winH -ne $win.Height) {
      $ui.WindowSize = New-Object System.Management.Automation.Host.Size $winW, $winH
    }

    try { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false) } catch {}
  } catch {
    # Non-fatal (e.g. redirected host)
  }
}

function Format-MenuTextLines {
  <#
    Soft-wrap long header lines so Write-PadLine truncation doesn't chop mid-status.
    Keeps a 2-space indent on continuation rows to match the menu header style.
    Skips wrapping for OSC-8 hyperlink marker lines (handled by Write-PadLine).
  #>
  param(
    [string[]]$Lines,
    [int]$Width = 0
  )

  if ($Width -le 0) {
    try { $Width = [Math]::Max(40, [Console]::WindowWidth - 1) } catch { $Width = 80 }
  }

  $out = New-Object System.Collections.Generic.List[string]
  foreach ($line in @($Lines)) {
    if ($null -eq $line) { continue }
    $text = [string]$line
    # Credit/hyperlink rows: paint as-is (visible width calculated separately)
    if ($text.StartsWith('@@CREDIT1@@') -or $text.StartsWith('@@CREDIT2@@')) {
      [void]$out.Add($text)
      continue
    }
    if ($text.Length -le $Width) {
      [void]$out.Add($text)
      continue
    }

    $indent = ''
    if ($text -match '^( +)') { $indent = $Matches[1] }
    $hang = $indent + '  '
    $maxFirst = $Width
    $maxCont = [Math]::Max(20, $Width - $hang.Length)

    $remaining = $text
    $first = $true
    while ($remaining.Length -gt 0) {
      $limit = if ($first) { $maxFirst } else { $maxCont }
      if ($remaining.Length -le $limit) {
        [void]$out.Add($(if ($first) { $remaining } else { $hang + $remaining }))
        break
      }

      $chunk = $remaining.Substring(0, $limit)
      $breakAt = $chunk.LastIndexOf(' ')
      if ($breakAt -lt [Math]::Floor($limit * 0.55)) { $breakAt = $limit }
      $piece = $remaining.Substring(0, $breakAt).TrimEnd()
      [void]$out.Add($(if ($first) { $piece } else { $hang + $piece }))
      $remaining = $remaining.Substring($breakAt).TrimStart()
      $first = $false
    }
  }
  return @($out)
}

function Test-ConsoleHyperlinksSupported {
  # Windows Terminal / VS Code / ConEmu — OSC 8 or auto URL detection
  if ($env:WT_SESSION) { return $true }
  if ($env:TERM_PROGRAM -match 'vscode|iTerm') { return $true }
  if ($env:ConEmuANSI -eq 'ON') { return $true }
  # PowerShell 7 hosts often still support plain URL auto-detect; OSC 8 may no-op harmlessly in some
  try {
    if ($PSVersionTable.PSVersion.Major -ge 7) { return $true }
  } catch {}
  return $false
}

function Format-ConsoleHyperlink {
  <#
    OSC 8 hyperlink: Ctrl+click in Windows Terminal / many modern hosts.
    Falls back to a plain URL (still auto-linked in many consoles).
  #>
  param(
    [Parameter(Mandatory)][string]$Url,
    [Parameter(Mandatory)][string]$Label,
    [switch]$PreferUrlWhenPlain
  )
  if (Test-ConsoleHyperlinksSupported) {
    $esc = [char]27
    # ESC ] 8 ; ; URL ESC \ label ESC ] 8 ; ; ESC \
    return ('{0}]8;;{1}{0}\{2}{0}]8;;{0}\' -f $esc, $Url, $Label)
  }
  if ($PreferUrlWhenPlain) { return $Url }
  return $Label
}

function Get-VisibleConsoleTextLength {
  param([string]$Text)
  if ([string]::IsNullOrEmpty($Text)) { return 0 }
  $esc = [char]27
  # Strip OSC 8 sequences for pad/width math
  $plain = [regex]::Replace($Text, [regex]::Escape([string]$esc) + '\]8;;.*?' + [regex]::Escape([string]$esc) + '\\', '')
  return $plain.Length
}

function Get-ConsoleContentWidth {
  try { return [Math]::Max(40, [Console]::WindowWidth - 1) } catch { return 80 }
}

function Get-MenuBannerInnerWidth {
  # Fixed brand column — title + credits center inside this, not the full console.
  return 40
}

function Format-CenteredPlainText {
  param(
    [Parameter(Mandatory)][string]$Text,
    [int]$Width = 0
  )
  if ($Width -le 0) { $Width = Get-MenuBannerInnerWidth }
  $t = [string]$Text
  if ($t.Length -ge $Width) {
    if ($t.Length -gt $Width) { return $t.Substring(0, $Width) }
    return $t
  }
  $padLeft = [int][Math]::Floor(($Width - $t.Length) / 2)
  return ((' ' * $padLeft) + $t)
}

function Get-MenuTitleBannerLines {
  <#
    Brand block: bars stay full-width of the 40-col frame; only "Discord Games"
    and the credit lines are centered inside that frame (not the whole console).
  #>
  $inner = Get-MenuBannerInnerWidth
  $bar = '=' * $inner
  return @(
    $bar,
    (Format-CenteredPlainText -Text 'Discord Games' -Width $inner),
    '@@CREDIT1@@',
    '@@CREDIT2@@',
    $bar
  )
}

function Get-MenuCreditLines {
  <#
    Two header rows under "Discord Games": authors + clickable links.
    Markers @@CREDIT1@@ / @@CREDIT2@@ tell the menu painter to render hyperlinks.
  #>
  return @(
    '@@CREDIT1@@',
    '@@CREDIT2@@'
  )
}

function Write-MenuCreditLine {
  param(
    [Parameter(Mandatory)][int]$Y,
    [Parameter(Mandatory)][ValidateSet('1', '2')][string]$Which
  )

  $consoleW = Get-ConsoleContentWidth
  $inner = Get-MenuBannerInnerWidth
  # Fixed-width fields on each side of "  ·  " so the mid-dot is always banner-center
  # even when "By DysektAI" and "Thanks Err0rCZE" have different lengths.
  $sep = '  ·  '
  $sepLen = $sep.Length
  $leftField = [int][Math]::Floor(($inner - $sepLen) / 2)
  $rightField = $inner - $sepLen - $leftField

  if ($Which -eq '1') {
    # Names → GitHub profiles (Ctrl+click in Windows Terminal)
    $leftRich = 'By ' + (Format-ConsoleHyperlink -Url 'https://github.com/DysektAI' -Label 'DysektAI')
    $rightRich = 'Thanks ' + (Format-ConsoleHyperlink -Url 'https://github.com/ErrorCZE' -Label 'Err0rCZE')
    $leftPlain = 'By DysektAI'
    $rightPlain = 'Thanks Err0rCZE'
  } else {
    # Sites under the names only (no repeated github.com URLs)
    $leftRich = Format-ConsoleHyperlink -Url 'https://DysektAI.com/' -Label 'DysektAI.com' -PreferUrlWhenPlain
    $rightRich = Format-ConsoleHyperlink -Url 'https://tarkovbot.eu/' -Label 'TarkovBot.eu' -PreferUrlWhenPlain
    $leftPlain = 'DysektAI.com'
    $rightPlain = 'TarkovBot.eu'
  }

  $leftVis = Get-VisibleConsoleTextLength $leftRich
  $rightVis = Get-VisibleConsoleTextLength $rightRich

  # Right-align left half, left-align right half inside equal-ish fields → · is centered
  $padL = [Math]::Max(0, $leftField - $leftVis)
  $padR = [Math]::Max(0, $rightField - $rightVis)
  # If a half is wider than its field, drop outer pad (content may overflow slightly)
  if ($leftVis -gt $leftField) { $padL = 0 }
  if ($rightVis -gt $rightField) { $padR = 0 }

  $trail = [Math]::Max(0, $consoleW - $inner)

  try {
    [Console]::SetCursorPosition(0, $Y)
    [Console]::ForegroundColor = [ConsoleColor]::DarkCyan
    [Console]::BackgroundColor = [ConsoleColor]::Black
    [Console]::Write(
      (' ' * $padL) + $leftRich + $sep + $rightRich + (' ' * $padR) + (' ' * $trail)
    )
    [Console]::ResetColor()
  } catch {
    $plain = ((' ' * $padL) + $leftPlain + $sep + $rightPlain + (' ' * $padR))
    Write-Host $plain -ForegroundColor DarkCyan
  }
}

function Get-DetectableApps {
  param([switch]$Quiet)

  if (-not $Quiet) {
    Write-Info 'Fetching Discord detectable applications...'
  }

  # Project-local cache under data\ (gitignored) — keeps everything portable in this folder.
  if (-not (Test-Path -LiteralPath $DataRoot)) {
    New-Item -ItemType Directory -Force -Path $DataRoot | Out-Null
  }
  $cacheFile = Join-Path $DataRoot 'detectable.json'
  $cacheTtlMinutes = 60

  # One-time cleanup: older builds wrote under %LOCALAPPDATA%\DiscordGames\
  try {
    if ($env:LOCALAPPDATA) {
      $legacyDir = Join-Path $env:LOCALAPPDATA 'DiscordGames'
      $legacyFile = Join-Path $legacyDir 'detectable.json'
      if ((Test-Path -LiteralPath $legacyFile) -and -not (Test-Path -LiteralPath $cacheFile)) {
        Copy-Item -LiteralPath $legacyFile -Destination $cacheFile -Force -ErrorAction SilentlyContinue
      }
      if (Test-Path -LiteralPath $legacyDir) {
        Remove-Item -LiteralPath $legacyDir -Recurse -Force -ErrorAction SilentlyContinue
      }
    }
  } catch {}

  $useCache = $false
  if (Test-Path -LiteralPath $cacheFile) {
    $age = (Get-Date) - (Get-Item -LiteralPath $cacheFile).LastWriteTime
    if ($age.TotalMinutes -lt $cacheTtlMinutes) {
      $useCache = $true
    }
  }

  if ($useCache) {
    if (-not $Quiet) {
      Write-Info "Using cached list (data\detectable.json)"
    }
    $raw = Get-Content -Raw -LiteralPath $cacheFile
    return ($raw | ConvertFrom-Json)
  }

  try {
    $resp = Invoke-WebRequest -Uri 'https://discord.com/api/applications/detectable' -UseBasicParsing -TimeoutSec 60
    $raw = $resp.Content
    Set-Content -LiteralPath $cacheFile -Value $raw -Encoding UTF8
    return ($raw | ConvertFrom-Json)
  } catch {
    if (Test-Path -LiteralPath $cacheFile) {
      if (-not $Quiet) {
        Write-Warn2 "Network fetch failed; falling back to cache. $_"
      }
      $raw = Get-Content -Raw -LiteralPath $cacheFile
      return ($raw | ConvertFrom-Json)
    }
    throw
  }
}

function Get-Win32Executables($app) {
  @($app.executables) | Where-Object {
    $_ -and $_.os -eq 'win32' -and -not [string]::IsNullOrWhiteSpace($_.name)
  }
}

function Test-GameMatch($app, [string]$query) {
  if ([string]::IsNullOrWhiteSpace($query)) { return $true }
  $q = $query.Trim()
  if ($app.name -like "*$q*") { return $true }
  if ($app.id -eq $q) { return $true }
  foreach ($a in @($app.aliases)) {
    if ($a -and ($a -like "*$q*")) { return $true }
  }
  foreach ($e in (Get-Win32Executables $app)) {
    if ($e.name -like "*$q*") { return $true }
  }
  return $false
}

function Test-ConsoleKeyNavAvailable {
  try {
    return [Console]::KeyAvailable -or $true -and $Host.Name -ne 'ServerRemoteHost'
  } catch {
    return $false
  }
}

function Read-MenuKey {
  # Returns a simple action string for keyboard navigation.
  # $TimeoutMs > 0: wait up to that long for a key; return 'timeout' if none pressed.
  param([int]$TimeoutMs = 0)

  try {
    if ($TimeoutMs -gt 0) {
      $waited = 0
      $step = 50
      while ($waited -lt $TimeoutMs) {
        if ([Console]::KeyAvailable) { break }
        Start-Sleep -Milliseconds $step
        $waited += $step
      }
      if (-not [Console]::KeyAvailable) { return 'timeout' }
    }
    $key = [Console]::ReadKey($true)
  } catch {
    return 'fallback'
  }

  switch ($key.Key) {
    'UpArrow'    { return 'up' }
    'DownArrow'  { return 'down' }
    'LeftArrow'  { return 'back' }
    'RightArrow' { return 'down' }
    'Enter'      { return 'enter' }
    'Escape'     { return 'back' }
    'Backspace'  { return 'back' }
    default {
      $ch = $key.KeyChar
      if ($ch -eq 'w' -or $ch -eq 'W') { return 'up' }
      if ($ch -eq 's' -or $ch -eq 'S') { return 'down' }
      if ($ch -eq 'b' -or $ch -eq 'B' -or $ch -eq 'q' -or $ch -eq 'Q' -or $ch -eq '0') { return 'back' }
      if ($ch -match '^\d$') { return "num:$ch" }
      return 'none'
    }
  }
}

function Select-FromMenuOptions {
  <#
    Arrow-key (and W/S) menu.
    $Options: static option rows
    $OptionsScript: optional scriptblock that returns a FRESH options array each frame
                    (used so Stop label countdown stays in sync with status)
    $TitleScript: optional scriptblock returning multi-line title each frame
    Live updates use cursor rewrites (no Clear-Host) to avoid flicker.
  #>
  param(
    [Parameter(Mandatory)][object[]]$Options,
    [scriptblock]$OptionsScript = $null,
    [string]$Title = '',
    [scriptblock]$TitleScript = $null,
    [string]$Footer = 'Up/Down or W/S  |  Enter select  |  Left / B / Esc back',
    [int]$SelectedIndex = 0,
    [switch]$AllowBack,
    [int]$RefreshMs = 0
  )

  function Get-CurrentOptions {
    if ($OptionsScript) {
      try { return @(& $OptionsScript) } catch { return @($Options) }
    }
    return @($Options)
  }

  $opts = Get-CurrentOptions
  if ($opts.Count -eq 0) {
    if ($AllowBack) { return $null }
    throw 'No menu options.'
  }

  $idx = [Math]::Max(0, [Math]::Min($SelectedIndex, $opts.Count - 1))
  if ($opts[$idx].Enabled -eq $false -and $opts.Count -gt 1) {
    for ($i = 0; $i -lt $opts.Count; $i++) {
      if ($opts[$i].Enabled -ne $false) { $idx = $i; break }
    }
  }

  $useKeys = $true
  try { [void][Console]::CursorVisible } catch { $useKeys = $false }

  if (-not $useKeys) {
    Write-Host ''
    if ($Title) { Write-Host $Title -ForegroundColor Cyan }
    for ($i = 0; $i -lt $opts.Count; $i++) {
      $o = $opts[$i]
      $prefix = if ($o.Key) { "[{0}]" -f $o.Key } else { "[{0}]" -f ($i + 1) }
      $color = if ($o.Color) { $o.Color } else { 'White' }
      if ($o.Enabled -eq $false) { $color = 'DarkGray' }
      Write-Host ("  {0} {1}" -f $prefix, $o.Label) -ForegroundColor $color
    }
    if ($AllowBack) { Write-Host ('  [{0}] Back' -f (Get-BackHint)) -ForegroundColor DarkGray }
    Write-Host ''
    while ($true) {
      $choice = Read-UserText -Prompt 'Choose' -AllowBack:$AllowBack
      if ($AllowBack -and (Test-UserBackedOut $choice)) { return $null }
      if ($AllowBack -and -not (Test-UserBackedOut $choice) -and (Test-IsBackInput ([string]$choice) -or [string]$choice -eq '0')) { return $null }
      foreach ($o in $opts) {
        if ($o.Enabled -eq $false) { continue }
        if ($o.Key -and $choice -eq [string]$o.Key) { return $o.Value }
      }
      if ($choice -match '^\d+$') {
        $n = [int]$choice
        if ($n -ge 1 -and $n -le $opts.Count -and $opts[$n - 1].Enabled -ne $false) {
          return $opts[$n - 1].Value
        }
      }
      Write-Warn2 'Invalid choice.'
    }
  }

  function Move-Selection {
    param([object[]]$List, [int]$From, [int]$Delta)
    $next = $From
    for ($step = 0; $step -lt $List.Count; $step++) {
      $next = ($next + $Delta + $List.Count) % $List.Count
      if ($List[$next].Enabled -ne $false) { return $next }
    }
    return $From
  }

  function Write-PadLine {
    param(
      [int]$X,
      [int]$Y,
      [string]$Text,
      [ConsoleColor]$Foreground = [ConsoleColor]::Gray,
      [ConsoleColor]$Background = [ConsoleColor]::Black
    )
    # Special credit rows under the title (OSC-8 hyperlinks / plain URLs)
    if ($Text -eq '@@CREDIT1@@') {
      Write-MenuCreditLine -Y $Y -Which '1'
      return
    }
    if ($Text -eq '@@CREDIT2@@') {
      Write-MenuCreditLine -Y $Y -Which '2'
      return
    }
    try {
      $width = [Math]::Max(20, [Console]::WindowWidth - 1)
      if ($Text.Length -gt $width) { $Text = $Text.Substring(0, $width) }
      $pad = $Text.PadRight($width)
      [Console]::SetCursorPosition($X, $Y)
      [Console]::ForegroundColor = $Foreground
      [Console]::BackgroundColor = $Background
      [Console]::Write($pad)
      [Console]::ResetColor()
    } catch {
      # Fallback if console APIs fail
      Write-Host $Text -ForegroundColor $Foreground
    }
  }

  $prevCursor = $true
  try { $prevCursor = [Console]::CursorVisible; [Console]::CursorVisible = $false } catch {}

  $statusLineY = -1
  $questLineYs = @()
  $optionStartY = -1
  $lastOptCount = 0
  $fullPaint = $true
  $lastWindowWidth = -1

  try {
    while ($true) {
      $opts = Get-CurrentOptions
      if ($idx -ge $opts.Count) { $idx = 0 }
      if ($opts.Count -gt 0 -and $opts[$idx].Enabled -eq $false) {
        $idx = Move-Selection -List $opts -From $idx -Delta 1
      }

      # If the user resized the console, reflow long headers instead of keeping truncated paint.
      try {
        $curW = [Console]::WindowWidth
        if ($lastWindowWidth -gt 0 -and $curW -ne $lastWindowWidth) { $fullPaint = $true }
        $lastWindowWidth = $curW
      } catch {}

      $drawTitle = $Title
      if ($TitleScript) {
        try { $drawTitle = & $TitleScript } catch { $drawTitle = $Title }
      }
      $titleLines = @()
      if ($drawTitle) {
        $rawTitle = @($drawTitle -split "`r?`n")
        try {
          $titleLines = @(Format-MenuTextLines -Lines $rawTitle -Width ([Math]::Max(40, [Console]::WindowWidth - 1)))
        } catch {
          $titleLines = $rawTitle
        }
      }

      if ($fullPaint) {
        # Full clear so leftovers from search/browse don't show under the menu
        try {
          Clear-Host
          [Console]::SetCursorPosition(0, 0)
          $bufH = 0
          try { $bufH = [Console]::WindowHeight } catch { $bufH = 40 }
          try {
            $bh = [Console]::BufferHeight
            if ($bh -gt $bufH) { $bufH = [Math]::Min($bh, 200) }
          } catch {}
          for ($cr = 0; $cr -lt $bufH; $cr++) {
            Write-PadLine -X 0 -Y $cr -Text '' -Foreground DarkGray
          }
          [Console]::SetCursorPosition(0, 0)
        } catch {
          Clear-Host
        }

        $y = 0
        $statusLineY = -1
        $questLineYs = @()
        for ($ti = 0; $ti -lt $titleLines.Count; $ti++) {
          $lineText = $titleLines[$ti]
          if ($lineText -eq '@@CREDIT1@@' -or $lineText -eq '@@CREDIT2@@') {
            Write-PadLine -X 0 -Y $y -Text $lineText -Foreground DarkCyan
          } elseif ($ti -eq 0 -or $lineText -match '^=+$' -or $lineText -match 'Discord Games') {
            Write-PadLine -X 0 -Y $y -Text $lineText -Foreground Magenta
          } elseif ($lineText -like '  Status:*') {
            $statusLineY = $y
            Write-PadLine -X 0 -Y $y -Text $lineText -Foreground Green
          } elseif ($lineText -like '  Quests:*' -or $lineText -like '  Path:*' -or $lineText -like '    *') {
            # Quests header (+ soft-wrap continuation rows)
            $questLineYs += $y
            Write-PadLine -X 0 -Y $y -Text $lineText -Foreground Gray
          } else {
            Write-PadLine -X 0 -Y $y -Text $lineText -Foreground Gray
          }
          $y++
        }

        $optionStartY = $y
        for ($i = 0; $i -lt $opts.Count; $i++) {
          $o = $opts[$i]
          $enabled = ($o.Enabled -ne $false)
          $marker = if ($i -eq $idx) { '>' } else { ' ' }
          $keyPart = if ($o.Key) { "[{0}] " -f $o.Key } else { '' }
          $line = (" {0} {1}{2}" -f $marker, $keyPart, $o.Label)
          if (-not $enabled) {
            Write-PadLine -X 0 -Y $y -Text $line -Foreground DarkGray
          } elseif ($i -eq $idx) {
            Write-PadLine -X 0 -Y $y -Text $line -Foreground Black -Background Cyan
          } else {
            $color = if ($o.Color) { [Enum]::Parse([ConsoleColor], [string]$o.Color) } else { [ConsoleColor]::Gray }
            try {
              Write-PadLine -X 0 -Y $y -Text $line -Foreground $color
            } catch {
              Write-PadLine -X 0 -Y $y -Text $line -Foreground Gray
            }
          }
          $y++
        }
        # blank + footer
        Write-PadLine -X 0 -Y $y -Text ''
        $y++
        Write-PadLine -X 0 -Y $y -Text $Footer -Foreground DarkGray
        $lastOptCount = $opts.Count
        $fullPaint = $false
      } else {
        # Soft live refresh: status line + option rows only (no full clear → no flicker)
        if ($statusLineY -ge 0) {
          $statusText = ''
          foreach ($tl in $titleLines) {
            if ($tl -like '  Status:*') { $statusText = $tl; break }
          }
          if ($statusText) {
            Write-PadLine -X 0 -Y $statusLineY -Text $statusText -Foreground Green
          }
        }

        if ($optionStartY -ge 0) {
          for ($i = 0; $i -lt $opts.Count; $i++) {
            $o = $opts[$i]
            $enabled = ($o.Enabled -ne $false)
            $marker = if ($i -eq $idx) { '>' } else { ' ' }
            $keyPart = if ($o.Key) { "[{0}] " -f $o.Key } else { '' }
            $line = (" {0} {1}{2}" -f $marker, $keyPart, $o.Label)
            $y = $optionStartY + $i
            if (-not $enabled) {
              Write-PadLine -X 0 -Y $y -Text $line -Foreground DarkGray
            } elseif ($i -eq $idx) {
              Write-PadLine -X 0 -Y $y -Text $line -Foreground Black -Background Cyan
            } else {
              $colorName = if ($o.Color) { [string]$o.Color } else { 'Gray' }
              try {
                $color = [Enum]::Parse([ConsoleColor], $colorName)
                Write-PadLine -X 0 -Y $y -Text $line -Foreground $color
              } catch {
                Write-PadLine -X 0 -Y $y -Text $line -Foreground Gray
              }
            }
          }
          # Clear leftover option rows if count shrank
          for ($i = $opts.Count; $i -lt $lastOptCount; $i++) {
            Write-PadLine -X 0 -Y ($optionStartY + $i) -Text ''
          }
          $lastOptCount = $opts.Count
        }
      }

      $action = if ($RefreshMs -gt 0) {
        Read-MenuKey -TimeoutMs $RefreshMs
      } else {
        Read-MenuKey
      }

      switch -Regex ($action) {
        '^timeout$' {
          # Soft refresh only (status + labels), already handled by looping without fullPaint
          continue
        }
        '^up$' {
          $idx = Move-Selection -List $opts -From $idx -Delta -1
          # selection change: rewrite option rows (soft)
          continue
        }
        '^down$' {
          $idx = Move-Selection -List $opts -From $idx -Delta 1
          continue
        }
        '^enter$' {
          if ($opts[$idx].Enabled -eq $false) { continue }
          return $opts[$idx].Value
        }
        '^back$' {
          if ($AllowBack) { return $null }
        }
        '^num:(.+)$' {
          $digit = $Matches[1]
          foreach ($o in $opts) {
            if ($o.Enabled -eq $false) { continue }
            if ([string]$o.Key -eq $digit) { return $o.Value }
          }
          if ($digit -match '^\d$') {
            $n = [int]$digit
            if ($n -ge 1 -and $n -le $opts.Count -and $opts[$n - 1].Enabled -ne $false) {
              return $opts[$n - 1].Value
            }
          }
        }
        default { }
      }
    }
  } finally {
    try { [Console]::CursorVisible = $prevCursor } catch {}
    try { [Console]::ResetColor() } catch {}
    # Swallow leftover keys so B/Esc/Enter don't re-fire on the next screen
    try {
      while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) }
    } catch {}
  }
}

function Select-FromList {
  param(
    [Parameter(Mandatory)][object[]]$Items,
    [Parameter(Mandatory)][scriptblock]$Label,
    [string]$Prompt = 'Select',
    [int]$Max = 25,
    [switch]$AllowBack
  )

  if ($Items.Count -eq 0) {
    if ($AllowBack) { return $null }
    throw 'No items to select from.'
  }

  # Exactly one option: take it immediately (no pointless "press 1")
  if ($Items.Count -eq 1) {
    Write-Info ("Auto-selected only match: " + (& $Label $Items[0]))
    return $Items[0]
  }

  $slice = @($Items | Select-Object -First $Max)
  if ($Items.Count -gt $Max) {
    Write-Warn2 "Showing first $Max of $($Items.Count). Refine your search for more specific results."
  }

  $options = @()
  for ($i = 0; $i -lt $slice.Count; $i++) {
    $options += [pscustomobject]@{
      Key     = [string]($i + 1)
      Label   = (& $Label $slice[$i])
      Color   = 'Gray'
      Enabled = $true
      Value   = $slice[$i]
    }
  }

  $footer = if ($AllowBack) {
    'Up/Down or W/S  |  Enter select  |  Left / B / Esc back  |  number still works'
  } else {
    'Up/Down or W/S  |  Enter select  |  number still works'
  }

  return Select-FromMenuOptions -Options $options -Title $Prompt -Footer $footer -AllowBack:$AllowBack
}

# Sentinel for "user pressed Esc / B to leave" — safer than bare $null (PS assignment quirks).
$script:UserBackToken = [pscustomobject]@{ __DiscordGamesBack = $true }

function Test-IsBackInput {
  <#
    Canonical "go back" for typed text. Used by free-text prompts after Read-UserText.
    Esc is handled as a key (see Read-UserText); here we match B / back / cancel aliases.
  #>
  param([string]$Text)
  if ([string]::IsNullOrWhiteSpace($Text)) { return $false }
  $t = $Text.Trim()
  return ($t -match '^[bBqQ]$' -or $t -match '^(?i)(back|cancel|menu|esc|escape)$')
}

function Test-UserBackedOut {
  <#
    True when Read-UserText / free-text helpers returned a cancel (Esc or B/back).
  #>
  param($Value)
  if ($null -eq $Value) { return $true }
  # Same instance as Read-UserText cancel sentinel
  if ($null -ne $script:UserBackToken -and [object]::ReferenceEquals($Value, $script:UserBackToken)) {
    return $true
  }
  try {
    if ($Value -is [pscustomobject] -or $Value -is [System.Management.Automation.PSObject]) {
      if ($null -ne $Value.PSObject.Properties['__DiscordGamesBack']) { return $true }
      if (@($Value.PSObject.Properties.Name) -contains '__DiscordGamesBack') { return $true }
    }
  } catch {}
  # Last resort: never treat the token's string form as a search query
  try {
    $s = [string]$Value
    if ($s -match '__DiscordGamesBack') { return $true }
  } catch {}
  return $false
}

function Get-BackHint {
  param([switch]$Short)
  if ($Short) { return 'Left/B/Esc' }
  return 'Left / B / Esc'
}

function Wait-ForUserContinue {
  <#
    Hold multi-line notices on screen until the user presses any key
    (Enter, Space, Esc, letters, etc.). Avoids flash-past messages that
    return to the live menu too quickly.
  #>
  param(
    [string]$Prompt = 'Press any key to return to menu...'
  )

  Write-Host ''
  try {
    while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) }
  } catch {}

  Write-Host -NoNewline $Prompt
  try {
    [void][Console]::ReadKey($true)
    Write-Host ''
  } catch {
    # Fallback when console APIs unavailable
    Read-Host 'Press Enter to continue' | Out-Null
  }
}

function Read-UserText {
  <#
    Free-text input with consistent back keys:
      Esc (immediate), B alone + Enter, "back"/"cancel"/"menu"/"esc"
    Returns:
      $script:UserBackToken  - user backed out (when -AllowBack) — test with Test-UserBackedOut
      [string]               - line (may be empty if user pressed Enter with no text)
  #>
  param(
    [Parameter(Mandatory)][string]$Prompt,
    [switch]$AllowBack
  )

  $backHint = Get-BackHint
  $displayPrompt = if ($AllowBack -and $Prompt -notmatch '(?i)(B\s*/\s*Esc|B/Esc|\bEsc\b)') {
    if ($Prompt -match '(?i),\s*B\s*=\s*back') {
      $Prompt -replace '(?i),\s*B\s*=\s*back', ", $backHint = back"
    } elseif ($Prompt -match '(?i)or B to go back') {
      $Prompt -replace '(?i)or B to go back', "or $backHint to go back"
    } elseif ($Prompt -match '(?i)B to go back') {
      $Prompt -replace '(?i)B to go back', "$backHint to go back"
    } else {
      $Prompt
    }
  } else {
    $Prompt
  }

  Write-Host -NoNewline "$displayPrompt : "

  $buffer = New-Object System.Text.StringBuilder
  try {
    while ($true) {
      $key = [Console]::ReadKey($true)

      # Escape: cancel immediately (Key enum, VK 27, or control char 27)
      $isEsc = (
        $key.Key -eq [ConsoleKey]::Escape -or
        [int]$key.Key -eq 27 -or
        ($null -ne $key.KeyChar -and [int][char]$key.KeyChar -eq 27)
      )
      if ($isEsc) {
        if ($AllowBack) {
          Write-Host ''
          return $script:UserBackToken
        }
        continue
      }

      if ($key.Key -eq [ConsoleKey]::Enter) {
        Write-Host ''
        $text = $buffer.ToString()
        if ($AllowBack -and (Test-IsBackInput $text)) {
          return $script:UserBackToken
        }
        return $text
      }

      if ($key.Key -eq [ConsoleKey]::Backspace) {
        if ($buffer.Length -gt 0) {
          [void]$buffer.Remove($buffer.Length - 1, 1)
          Write-Host -NoNewline "`b `b"
        }
        continue
      }

      $ch = $key.KeyChar
      if ($null -eq $ch -or [int][char]$ch -eq 0) { continue }
      if ([char]::IsControl($ch)) { continue }

      [void]$buffer.Append($ch)
      Write-Host -NoNewline $ch
    }
  } catch {
    $raw = Read-Host $displayPrompt
    if ($AllowBack -and (Test-IsBackInput $raw)) {
      return $script:UserBackToken
    }
    if ($null -eq $raw) { return '' }
    return [string]$raw
  }
}

function Get-LocalCompletedStore {
  if (-not (Test-Path -LiteralPath $QuestsCompletedFile)) {
    return [pscustomobject]@{ quests = @() }
  }
  try {
    $data = Get-Content -LiteralPath $QuestsCompletedFile -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not $data.quests) {
      return [pscustomobject]@{ quests = @() }
    }
    return $data
  } catch {
    return [pscustomobject]@{ quests = @() }
  }
}

function Get-LocalCompletedQuestIds {
  $store = Get-LocalCompletedStore
  @($store.quests | ForEach-Object {
    if ($_.id) { [string]$_.id }
    elseif ($_.Id) { [string]$_.Id }
    else { $null }
  } | Where-Object { $_ })
}

function Test-IsLocallyCompletedQuest {
  param([string]$QuestId)
  if ([string]::IsNullOrWhiteSpace($QuestId)) { return $false }
  return (Get-LocalCompletedQuestIds) -contains $QuestId
}

function Save-LocalCompletedStore {
  param($Store)
  $payload = [pscustomobject]@{
    updated_at = (Get-Date).ToString('o')
    quests     = @($Store.quests)
  }
  $payload | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $QuestsCompletedFile -Encoding UTF8
}

function Add-LocalCompletedQuest {
  param(
    [Parameter(Mandatory)][string]$QuestId,
    [string]$Name = '',
    [string]$App = '',
    [string]$Source = 'local-run'
  )

  if ([string]::IsNullOrWhiteSpace($QuestId)) { return $false }
  if (Test-IsLocallyCompletedQuest -QuestId $QuestId) { return $false }

  $store = Get-LocalCompletedStore
  $list = @($store.quests)
  $list += [pscustomobject]@{
    id           = $QuestId
    name         = $Name
    app          = $App
    completed_at = (Get-Date).ToString('o')
    source       = $Source
  }
  $store = [pscustomobject]@{ quests = $list }
  Save-LocalCompletedStore -Store $store
  return $true
}

function Remove-LocalCompletedQuest {
  param([string]$QuestId)
  if ([string]::IsNullOrWhiteSpace($QuestId)) { return $false }
  $store = Get-LocalCompletedStore
  $before = @($store.quests).Count
  $list = @($store.quests | Where-Object {
    $id = if ($_.id) { [string]$_.id } else { [string]$_.Id }
    $id -ne $QuestId
  })
  if ($list.Count -eq $before) { return $false }
  Save-LocalCompletedStore -Store ([pscustomobject]@{ quests = $list })
  return $true
}

function Get-PlayableQuestRows {
  param([string]$Path)

  if ([string]::IsNullOrWhiteSpace($Path)) {
    $Path = $QuestsFile
  }

  # Uses desktop index cache so mobile-only quests are not re-parsed every time.
  # Only ENROLLED quests are startable: Discord only counts playtime after you accept.
  # AVAILABLE (not yet accepted in Discord) stays out of [1] — accept first, then re-export.
  $rows = @(Get-DesktopQuestRows -SourcePath $Path)
  $localDone = @(Get-LocalCompletedQuestIds)

  @($rows) | Where-Object {
    $_ -and
    $_.IsPlayDesktop -and
    $_.Status -eq 'enrolled' -and
    -not $_.Completed -and
    $_.Window -eq 'active' -and
    $_.App -and
    $_.App -ne 'Discord' -and
    ($localDone -notcontains [string]$_.Id)
  } | Sort-Object `
    @{ Expression = { if ($_.ExpiresAt) { $_.ExpiresAt } else { [datetime]::MaxValue } } }, `
    Name
}

function Get-PreferredExecutable($executables) {
  # Prefer real game client binaries over launchers / demos / anti-cheat wrappers.
  $ranked = foreach ($e in $executables) {
    $name = $e.name.ToLowerInvariant()
    $score = 100
    if ($e.is_launcher) { $score -= 50 }
    if ($name -match 'launcher|bootstrap|crash|report|anticheat|easyanticheat|be\.exe|eac') { $score -= 40 }
    # Demos / showcases / trials are secondary to the main game binary
    if ($name -match 'showcase|demo|trial|prologue|benchmark') { $score -= 35 }
    if ($name -match 'shipping') { $score += 30 }
    if ($name -match 'win64/') { $score += 15 }
    if ($name -match 'client') { $score += 10 }
    # Bare main names like fc26.exe / game.exe slightly preferred over longer variants
    $leaf = [IO.Path]::GetFileNameWithoutExtension(($name -replace '/', '\'))
    if ($leaf -and $leaf -notmatch '_' -and $leaf -notmatch '-') { $score += 8 }
    if ($name -notmatch '/') { $score += 5 }
    [pscustomobject]@{ Exe = $e; Score = $score }
  }
  $ranked | Sort-Object Score -Descending | Select-Object -First 1 -ExpandProperty Exe
}

function Resolve-SourceBinary {
  # Prefer mshta.exe as the renamed detectable host. It creates a real GUI
  # window owned by the renamed process itself, so Discord's foreground-window
  # detection matches the game binary even when Windows Terminal is the default
  # console host (WT steals foreground from console-based hosts like powershell.exe).
  # Falls back to Windows PowerShell (own console via Start-Process) then cmd.exe.
  # Modern notepad.exe / calc.exe are App Execution Alias stubs that exit immediately.
  $candidates = @(
    "$env:SystemRoot\System32\mshta.exe",
    "$env:SystemRoot\SysWOW64\mshta.exe",
    "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe",
    "$env:SystemRoot\SysWOW64\WindowsPowerShell\v1.0\powershell.exe",
    "$env:SystemRoot\System32\cmd.exe"
  )
  foreach ($c in $candidates) {
    if ($c -and (Test-Path -LiteralPath $c)) { return $c }
  }
  throw 'Could not find a suitable source executable (mshta.exe / powershell.exe / cmd.exe).'
}

function Get-SafeGameFolderName {
  param(
    [string]$GameName,
    [string]$Fallback = 'game'
  )
  $safe = ($GameName -replace '[\\/:*?"<>|]', '_').Trim()
  if ([string]::IsNullOrWhiteSpace($safe)) { $safe = $Fallback }
  return $safe
}

function Resolve-GameActivityRoot {
  <#
    Resolve Games\<GameName>\ for a finished activity. Prefer explicit FullPath /
    GameRoot; otherwise map GameName under $GamesRoot. Never returns a path outside GamesRoot.
  #>
  param(
    [string]$GameName = '',
    [string]$FullPath = '',
    [string]$GameRoot = ''
  )

  $resolved = $null
  if (-not [string]::IsNullOrWhiteSpace($GameRoot) -and (Test-Path -LiteralPath $GameRoot)) {
    $resolved = (Resolve-Path -LiteralPath $GameRoot).Path
  } elseif (-not [string]::IsNullOrWhiteSpace($FullPath)) {
    try {
      $candidate = if (Test-Path -LiteralPath $FullPath) {
        (Resolve-Path -LiteralPath $FullPath).Path
      } else {
        $FullPath
      }
      # Walk up until we hit a direct child of GamesRoot
      $probe = if (Test-Path -LiteralPath $candidate -PathType Leaf) {
        Split-Path -Parent $candidate
      } else {
        $candidate
      }
      $gamesNorm = [IO.Path]::GetFullPath($GamesRoot).TrimEnd('\')
      while ($probe -and $probe.Length -gt $gamesNorm.Length) {
        $parent = Split-Path -Parent $probe
        if ($parent -and ([IO.Path]::GetFullPath($parent).TrimEnd('\') -ieq $gamesNorm)) {
          $resolved = $probe
          break
        }
        $probe = $parent
      }
    } catch {}
  }

  if (-not $resolved -and -not [string]::IsNullOrWhiteSpace($GameName)) {
    $safe = Get-SafeGameFolderName -GameName $GameName
    $candidate = Join-Path $GamesRoot $safe
    if (Test-Path -LiteralPath $candidate) {
      $resolved = (Resolve-Path -LiteralPath $candidate).Path
    }
  }

  if (-not $resolved) { return $null }

  # Safety: only allow deleting under GamesRoot
  $gamesNorm = [IO.Path]::GetFullPath($GamesRoot).TrimEnd('\')
  $resNorm = [IO.Path]::GetFullPath($resolved).TrimEnd('\')
  if (-not $resNorm.StartsWith($gamesNorm + '\', [StringComparison]::OrdinalIgnoreCase)) {
    return $null
  }
  if ($resNorm -ieq $gamesNorm) { return $null }
  return $resolved
}

function Test-GameActivityRootInUse {
  param([Parameter(Mandatory)][string]$GameRootPath)

  $rootNorm = [IO.Path]::GetFullPath($GameRootPath).TrimEnd('\')
  $procs = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
    $_.ExecutablePath -and (
      $_.ExecutablePath.StartsWith($rootNorm + '\', [StringComparison]::OrdinalIgnoreCase) -or
      $_.ExecutablePath.Equals($rootNorm, [StringComparison]::OrdinalIgnoreCase)
    )
  }
  return [bool]$procs
}

function Remove-GameActivityFiles {
  <#
    Delete Games\<Game>\ stubs after a successful finished run.
    Skips if any process is still running from that folder (early stop / detach).
    Binary is cheap to recreate on next launch (Copy-Item of powershell.exe).
  #>
  param(
    [string]$GameName = '',
    [string]$FullPath = '',
    [string]$GameRoot = '',
    [switch]$Quiet
  )

  try {
    $root = Resolve-GameActivityRoot -GameName $GameName -FullPath $FullPath -GameRoot $GameRoot
    if (-not $root) { return $false }

    # Brief settle so the just-exited host releases file handles
    Start-Sleep -Milliseconds 250

    if (Test-GameActivityRootInUse -GameRootPath $root) {
      if (-not $Quiet) {
        Write-Warn2 "Kept game stub (still in use): $(Split-Path -Leaf $root)"
      }
      return $false
    }

    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction Stop
    if (-not $Quiet) {
      Write-Info ("Cleaned game stub: {0}" -f (Split-Path -Leaf $root))
    }
    return $true
  } catch {
    if (-not $Quiet) {
      Write-Warn2 "Could not clean game stub: $_"
    }
    return $false
  }
}

function New-ActivityExecutable {
  param(
    [Parameter(Mandatory)][string]$DetectablePath,
    [Parameter(Mandatory)][string]$GameName,
    [Parameter(Mandatory)][string]$AppId
  )

  # Detectable names are relative path suffixes, case-insensitive match by Discord.
  # Example: "win64/deltaforceclient-win64-shipping.exe"
  $rel = $DetectablePath -replace '/', '\'
  $rel = $rel.TrimStart('\')

  $safeGame = Get-SafeGameFolderName -GameName $GameName -Fallback $AppId

  $gameRoot = Join-Path $GamesRoot $safeGame
  $fullExe = Join-Path $gameRoot $rel
  $fullDir = Split-Path -Parent $fullExe

  New-Item -ItemType Directory -Force -Path $fullDir | Out-Null

  $src = Resolve-SourceBinary
  # Always refresh host binary so older cmd.exe/powershell.exe stubs get upgraded to mshta.exe
  Copy-Item -Force -Path $src -Destination $fullExe
  Unblock-File -Path $fullExe -ErrorAction SilentlyContinue

  [pscustomobject]@{
    Source         = $src
    FullPath       = $fullExe
    WorkingDir     = $fullDir
    DetectablePath = $DetectablePath
    GameRoot       = $gameRoot
  }
}

function Write-ActivityHostScript {
  <#
    Live activity host UI (countdown / elapsed) run inside the detectable process window.
    Written next to the game binary so the host can -File it without long escaped args.
  #>
  param(
    [Parameter(Mandatory)][string]$ScriptPath,
    [Parameter(Mandatory)][string]$GameName,
    [Parameter(Mandatory)][string]$DetectablePath,
    [int]$DurationSeconds = 0,
    [string]$EndsAtIso = '',
    [string]$QuestName = ''
  )

  $gameLit = $GameName.Replace("'", "''")
  $exeLit = $DetectablePath.Replace("'", "''")
  $questLit = $QuestName.Replace("'", "''")
  $endsLit = $EndsAtIso.Replace("'", "''")

  $content = @"
# Auto-generated Discord Games activity host — do not edit.
`$ErrorActionPreference = 'SilentlyContinue'
`$gameName = '$gameLit'
`$exePath = '$exeLit'
`$questName = '$questLit'
`$durationSeconds = $DurationSeconds
`$endsAtIso = '$endsLit'
`$startedAt = Get-Date

try {
  `$Host.UI.RawUI.WindowTitle = "Playing: `$gameName"
  [Console]::Title = "Playing: `$gameName"
} catch {}
try {
  `$Host.UI.RawUI.ForegroundColor = 'Green'
  `$Host.UI.RawUI.BackgroundColor = 'Black'
} catch {}
try {
  # Comfortable dedicated activity window (ignore failures on odd consoles)
  `$sizeType = [type]'System.Management.Automation.Host.Size'
  `$Host.UI.RawUI.BufferSize = New-Object `$sizeType 80, 300
  `$Host.UI.RawUI.WindowSize = New-Object `$sizeType 80, 18
} catch {}

function Format-LeftNice([int]`$Seconds) {
  if (`$Seconds -lt 0) { `$Seconds = 0 }
  `$ts = [TimeSpan]::FromSeconds(`$Seconds)
  if (`$ts.TotalHours -ge 1) {
    return ('{0}h {1:D2}m {2:D2}s' -f [int][Math]::Floor(`$ts.TotalHours), `$ts.Minutes, `$ts.Seconds)
  }
  if (`$ts.TotalMinutes -ge 1) {
    return ('{0}m {1:D2}s' -f [int][Math]::Floor(`$ts.TotalMinutes), `$ts.Seconds)
  }
  return ('{0}s' -f `$ts.Seconds)
}

`$endsAt = `$null
if (`$durationSeconds -gt 0 -and `$endsAtIso) {
  try { `$endsAt = [DateTime]::Parse(`$endsAtIso) } catch { `$endsAt = `$startedAt.AddSeconds(`$durationSeconds) }
} elseif (`$durationSeconds -gt 0) {
  `$endsAt = `$startedAt.AddSeconds(`$durationSeconds)
}

try { [Console]::CursorVisible = `$false } catch {}
try { Clear-Host } catch {}

while (`$true) {
  `$now = Get-Date
  `$elapsed = [int][Math]::Floor((`$now - `$startedAt).TotalSeconds)
  if (`$elapsed -lt 0) { `$elapsed = 0 }

  `$left = `$null
  `$pct = `$null
  `$endsLabel = `$null
  if (`$endsAt) {
    `$left = [int][Math]::Ceiling((`$endsAt - `$now).TotalSeconds)
    if (`$left -lt 0) { `$left = 0 }
    `$endsLabel = `$endsAt.ToString('HH:mm:ss')
    if (`$durationSeconds -gt 0) {
      `$pct = [int][Math]::Min(100, [Math]::Max(0, [Math]::Round(((`$durationSeconds - `$left) / [double]`$durationSeconds) * 100)))
    }
    try {
      `$t = ("Playing: {0} | {1} left" -f `$gameName, (Format-LeftNice `$left))
      `$Host.UI.RawUI.WindowTitle = `$t
      [Console]::Title = `$t
    } catch {}
  } else {
    try {
      `$t = ("Playing: {0} | {1} elapsed" -f `$gameName, (Format-LeftNice `$elapsed))
      `$Host.UI.RawUI.WindowTitle = `$t
      [Console]::Title = `$t
    } catch {}
  }

  # Static header + single live countdown line (overwrite) — no flood of frames
  `$header = @(
    ''
    '  Discord activity active'
    ("  Game : {0}" -f `$gameName)
  )
  if (`$questName) { `$header += ("  Quest: {0}" -f `$questName) }
  `$header += ("  Exe  : {0}" -f `$exePath)
  `$header += ''
  if (`$null -ne `$left) {
    `$header += ("  Left : {0}   ends {1}   {2,3}%" -f (Format-LeftNice `$left), `$endsLabel, `$pct)
    `$header += '  Time : auto-closes after full duration'
  } else {
    `$header += ("  Ran  : {0}" -f (Format-LeftNice `$elapsed))
    `$header += '  Time : open until you close this window (or -Stop)'
  }
  `$header += ''
  `$header += '  Keep this window open.'
  `$header += '  Close it (or run -Stop) to end activity early.'
  if (`$null -ne `$left -and `$left -le 0) {
    `$header += ''
    `$header += '  Time up — waiting for auto-close...'
  }

  try {
    [Console]::SetCursorPosition(0, 0)
    `$w = 78
    try { `$w = [Math]::Max(40, [Console]::WindowWidth - 1) } catch {}
    foreach (`$line in `$header) {
      `$pad = if (`$line.Length -ge `$w) { `$line.Substring(0, `$w) } else { `$line.PadRight(`$w) }
      [Console]::WriteLine(`$pad)
    }
    for (`$i = 0; `$i -lt 4; `$i++) { [Console]::WriteLine((' ' * `$w)) }
  } catch {
    # Last-resort: full clear once per second (own window only)
    try { Clear-Host } catch {}
    Write-Host ''
    Write-Host '  Discord activity active' -ForegroundColor Green
    Write-Host ("  Game : {0}" -f `$gameName)
    if (`$questName) { Write-Host ("  Quest: {0}" -f `$questName) }
    Write-Host ("  Exe  : {0}" -f `$exePath)
    if (`$null -ne `$left) {
      Write-Host ("  Left : {0}   ends {1}   {2}%" -f (Format-LeftNice `$left), `$endsLabel, `$pct) -ForegroundColor Yellow
    } else {
      Write-Host ("  Ran  : {0}" -f (Format-LeftNice `$elapsed)) -ForegroundColor Yellow
    }
    Write-Host ''
    Write-Host '  Keep this window open. Close it (or -Stop) to end early.'
  }

  if (`$null -ne `$left -and `$left -le 0) {
    Start-Sleep -Seconds 2
    continue
  }

  Start-Sleep -Seconds 1
}
"@

  $dir = Split-Path -Parent $ScriptPath
  if (-not (Test-Path -LiteralPath $dir)) {
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
  }
  Set-Content -LiteralPath $ScriptPath -Value $content -Encoding UTF8
  return $ScriptPath
}

function ConvertTo-HtmlSafe {
  param([string]$Text)
  if ($null -eq $Text) { return '' }
  return $Text.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;').Replace('"', '&quot;').Replace("'", '&#39;')
}

function Write-ActivityHostHta {
  <#
    GUI activity host for mshta.exe-based stubs. Renders an HTML Application
    window owned by the renamed detectable process so Discord's foreground-window
    detection matches the game binary even under Windows Terminal as default console.
  #>
  param(
    [Parameter(Mandatory)][string]$ScriptPath,
    [Parameter(Mandatory)][string]$GameName,
    [Parameter(Mandatory)][string]$DetectablePath,
    [int]$DurationSeconds = 0,
    [string]$EndsAtIso = '',
    [string]$QuestName = '',
    [switch]$IsQueue
  )

  $gameHtml = ConvertTo-HtmlSafe $GameName
  $exeHtml = ConvertTo-HtmlSafe $DetectablePath
  $questHtml = ConvertTo-HtmlSafe $QuestName

  # HTA runs in IE's JScript engine (IE8 compat by default) which cannot parse
  # ISO 8601 date strings. Pass the end time as a Unix epoch (ms) instead.
  $endsEpoch = 0
  if ($DurationSeconds -gt 0 -and $EndsAtIso) {
    try {
      $dt = [DateTime]::Parse($EndsAtIso)
      $endsEpoch = [long](($dt.ToUniversalTime() - [DateTime]'1970-01-01').TotalMilliseconds)
    } catch {
      $endsEpoch = 0
    }
  }

  $content = @"
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<title>Playing: $gameHtml</title>
<HTA:APPLICATION
  ID="DiscordGamesActivity"
  APPLICATIONNAME="DiscordGamesActivity"
  BORDER="dialog"
  CAPTION="yes"
  CONTEXTMENU="no"
  INNERBORDER="no"
  MAXIMIZEBUTTON="no"
  MINIMIZEBUTTON="yes"
  SCROLL="no"
  SELECTION="no"
  SHOWINTASKBAR="yes"
  SINGLEINSTANCE="no"
  SYSMENU="yes"
  WINDOWSTATE="minimize"
/>
<style>
  body { font-family: 'Segoe UI', Consolas, monospace; background: #0b0f14; color: #e6edf3; margin: 0; padding: 16px 20px; }
  .title { font-size: 14px; color: #58a6ff; margin-bottom: 12px; font-weight: 600; }
  .row { font-size: 13px; line-height: 1.75; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .label { color: #7d8590; display: inline-block; width: 64px; }
  .val { color: #e6edf3; }
  .big { font-size: 24px; font-weight: 700; color: #3fb950; margin: 12px 0 4px; }
  .pct { font-size: 12px; color: #7d8590; }
  .bar { height: 6px; background: #21262d; margin: 6px 0 14px; overflow: hidden; }
  .bar > div { height: 100%; background: #3fb950; }
  .note { font-size: 12px; color: #7d8590; margin-top: 10px; }
  .btn { margin-top: 14px; }
  .btn button { margin-right: 8px; }
  button { font-size: 12px; padding: 6px 16px; background: #21262d; color: #e6edf3; border: 1px solid #30363d; cursor: pointer; }
  button:hover { background: #30363d; }
  button.skip { border-color: #d29922; color: #d29922; }
  button.skip:hover { background: #2d2200; }
  button.exit { border-color: #f85149; color: #f85149; }
  button.exit:hover { background: #2d0a0a; }
</style>
</head>
<body>
<div class="title">Discord activity active</div>
<div class="row"><span class="label">Game</span><span class="val">$gameHtml</span></div>
<div class="row" id="questRow" style="display:none"><span class="label">Quest</span><span class="val">$questHtml</span></div>
<div class="row"><span class="label">Exe</span><span class="val">$exeHtml</span></div>
<div class="big" id="big">--</div>
<div class="pct" id="pct"></div>
<div class="bar"><div id="bar" style="width:0%"></div></div>
<div class="note" id="note">Minimize to keep running. Close to stop early.</div>
<div class="btn">
  <button onclick="window.close()">End activity</button>$(if ($IsQueue) { @"
  <button class="skip" onclick="writeSignal('skip')">Skip quest</button>
  <button class="exit" onclick="writeSignal('stop')">Exit queue</button>
"@ })
</div>
<script>
var gameName = "$gameHtml";
var durationSeconds = $DurationSeconds;
var endsEpoch = $endsEpoch;
var startedAt = new Date().getTime();
var endsAt = null;
if (durationSeconds > 0 && endsEpoch > 0) { endsAt = new Date(endsEpoch); }
else if (durationSeconds > 0) { endsAt = new Date(startedAt + durationSeconds * 1000); }
if ("$questHtml") { document.getElementById("questRow").style.display = ""; }

function fmt(sec) {
  if (sec < 0) sec = 0;
  sec = Math.floor(sec);
  var h = Math.floor(sec / 3600), m = Math.floor((sec % 3600) / 60), s = sec % 60;
  if (h > 0) return h + "h " + (m<10?"0":"") + m + "m " + (s<10?"0":"") + s + "s";
  if (m > 0) return m + "m " + (s<10?"0":"") + s + "s";
  return s + "s";
}

function setText(el, txt) {
  if (el.textContent !== undefined) { el.textContent = txt; }
  else { el.innerText = txt; }
}

function tick() {
  var now = new Date();
  var elapsed = Math.floor((now.getTime() - startedAt) / 1000);
  if (elapsed < 0) elapsed = 0;
  var big = document.getElementById("big");
  var pct = document.getElementById("pct");
  var bar = document.getElementById("bar");
  var note = document.getElementById("note");
  if (endsAt) {
    var left = Math.ceil((endsAt.getTime() - now.getTime()) / 1000);
    if (left < 0) left = 0;
    var p = durationSeconds > 0 ? Math.min(100, Math.max(0, Math.round(((durationSeconds - left) / durationSeconds) * 100))) : 0;
    if (isNaN(p)) p = 0;
    document.title = "Playing: " + gameName + " | " + fmt(left) + " left";
    setText(big, fmt(left) + " left");
    setText(pct, "ends " + endsAt.toLocaleTimeString() + "  -  " + p + "%");
    bar.style.width = p + "%";
    if (left <= 0) {
      setText(big, "Time up");
      setText(note, "Time up - closing...");
      window.close();
      return;
    }
  } else {
    document.title = "Playing: " + gameName + " | " + fmt(elapsed) + " elapsed";
    setText(big, fmt(elapsed) + " elapsed");
    setText(pct, "open-ended");
    bar.style.width = "100%";
  }
}

try { window.resizeTo(460, 320); } catch(e) {}
tick();
setInterval(tick, 1000);
$(if ($IsQueue) {
  $signalDir = (Get-QueueSignalDir)
  $signalDirAbs = [IO.Path]::GetFullPath($signalDir)
  $signalDirJs = $signalDirAbs.Replace('\', '\\')
  @"
function writeSignal(type) {
  try {
    var fso = new ActiveXObject("Scripting.FileSystemObject");
    var dir = "$signalDirJs";
    if (!fso.FolderExists(dir)) { fso.CreateFolder(dir); }
    var f = fso.CreateTextFile(dir + "\\" + type + ".flag", true);
    f.Write(new Date().toString());
    f.Close();
  } catch(e) {}
  window.close();
}
"@
})
</script>
</body>
</html>
"@

  $dir = Split-Path -Parent $ScriptPath
  if (-not (Test-Path -LiteralPath $dir)) {
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
  }
  Set-Content -LiteralPath $ScriptPath -Value $content -Encoding UTF8
  return $ScriptPath
}

function Set-ActivityWindowCompact {
  param([Parameter(Mandatory)][System.Diagnostics.Process]$Process)
  # HTA dialog windows can ignore JavaScript resizing. Set native bounds too.
  try {
    if (-not ('DiscordGames.NativeWindow' -as [type])) {
      Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace DiscordGames {
  public static class NativeWindow {
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int command);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr after, int x, int y, int width, int height, uint flags);
  }
}
'@
    }
    $Process.Refresh()
    $handle = $Process.MainWindowHandle
    if ($handle -eq [IntPtr]::Zero) { return }
    [void][DiscordGames.NativeWindow]::ShowWindow($handle, 4)
    [void][DiscordGames.NativeWindow]::SetWindowPos($handle, [IntPtr]::Zero, 0, 0, 460, 320, 0x0016)
    # Minimize without activating or taking focus from the user's application.
    [void][DiscordGames.NativeWindow]::ShowWindow($handle, 7)
  } catch {
    Write-Warn2 'Could not resize the activity window. You can minimize it manually.'
  }
}

function Start-ActivityProcess {
  param(
    [Parameter(Mandatory)]$Activity,
    [Parameter(Mandatory)][string]$GameName,
    [Parameter(Mandatory)][string]$AppId,
    [int]$DurationSeconds = 0,
    [string]$QuestId = '',
    [string]$QuestName = '',
    [string]$QuestApp = '',
    [switch]$IsQueue
  )

  # Hard gate: never launch a second activity while one is already running.
  if (Write-ActivityBusyMessage) {
    throw 'Blocked: an activity is already running. Stop it first, or wait until it finishes.'
  }

  $srcName = [IO.Path]::GetFileName($Activity.Source).ToLowerInvariant()
  $startedAt = Get-Date
  $endsAtIso = if ($DurationSeconds -gt 0) { $startedAt.AddSeconds($DurationSeconds).ToString('o') } else { '' }

  # Live countdown UI under data\.hosts\<AppId>\ (no spaces — reliable -File arg).
  # mshta.exe host renders a GUI HTA window; powershell/cmd hosts use the PS1 UI.
  $hostsRoot = Join-Path $DataRoot '.hosts'
  $hostDir = Join-Path $hostsRoot $AppId
  if (-not (Test-Path -LiteralPath $hostDir)) {
    New-Item -ItemType Directory -Force -Path $hostDir | Out-Null
  }
  $hostScript = Join-Path $hostDir 'activity-host.ps1'
  $hostHta = Join-Path $hostDir 'activity-host.hta'
  $hostFile = $hostScript
  if ($srcName -eq 'mshta.exe') {
    [void](Write-ActivityHostHta -ScriptPath $hostHta -GameName $GameName `
        -DetectablePath $Activity.DetectablePath -DurationSeconds $DurationSeconds `
        -EndsAtIso $endsAtIso -QuestName $QuestName -IsQueue:$IsQueue)
    $hostFile = $hostHta
  } else {
    [void](Write-ActivityHostScript -ScriptPath $hostScript -GameName $GameName `
        -DetectablePath $Activity.DetectablePath -DurationSeconds $DurationSeconds `
        -EndsAtIso $endsAtIso -QuestName $QuestName)
  }

  # Launch the renamed host as a top-level process with its OWN window.
  # UseShellExecute=true is required so we never attach to the Discord Games menu console.
  $p = $null
  try {
    if ($srcName -eq 'mshta.exe') {
      # mshta takes the HTA path as its single argument; the renamed mshta.exe
      # owns the GUI window, so Discord's foreground-window detection matches it.
      $p = Start-Process -FilePath $Activity.FullPath `
        -WorkingDirectory $Activity.WorkingDir `
        -ArgumentList "`"$hostHta`"" `
        -WindowStyle Minimized `
        -PassThru
    } elseif ($srcName -eq 'powershell.exe' -or $srcName -eq 'pwsh.exe') {
      # Single-argument string (UseShellExecute) — quote the -File path ourselves
      $argLine = "-NoLogo -NoProfile -ExecutionPolicy Bypass -File `"$hostScript`""
      $p = Start-Process -FilePath $Activity.FullPath `
        -WorkingDirectory $Activity.WorkingDir `
        -ArgumentList $argLine `
        -WindowStyle Normal `
        -PassThru
    } elseif ($srcName -eq 'cmd.exe') {
      $uiPs = Get-PreferredPowerShellExe
      $argLine = "/k title Playing: $GameName && color 0A && `"$uiPs`" -NoLogo -NoProfile -ExecutionPolicy Bypass -File `"$hostScript`""
      $p = Start-Process -FilePath $Activity.FullPath `
        -WorkingDirectory $Activity.WorkingDir `
        -ArgumentList $argLine `
        -WindowStyle Normal `
        -PassThru
    } else {
      $p = Start-Process -FilePath $Activity.FullPath `
        -WorkingDirectory $Activity.WorkingDir `
        -WindowStyle Normal `
        -PassThru
    }
  } catch {
    throw "Failed to start activity process: $_. Host file: $hostFile"
  }

  Start-Sleep -Milliseconds 1500
  try { if ($p) { $null = $p.Refresh() } } catch {}

  if ($null -eq $p -or $p.HasExited) {
    throw "Activity process exited immediately. Host file: $hostFile"
  }

  Set-ActivityWindowCompact -Process $p

  $record = [pscustomobject]@{
    Pid             = $p.Id
    ProcessName     = $p.ProcessName
    Game            = $GameName
    AppId           = $AppId
    DetectablePath  = $Activity.DetectablePath
    FullPath        = $Activity.FullPath
    GameRoot        = $Activity.GameRoot
    StartedAt       = $startedAt.ToString('o')
    DurationSeconds = $DurationSeconds
    EndsAt          = if ($DurationSeconds -gt 0) { $endsAtIso } else { $null }
    TimerPid        = $null
    QuestId         = $QuestId
    QuestName       = $QuestName
  }

  if ($DurationSeconds -gt 0) {
    $timer = Start-ActivityAutoClose -TargetPid $p.Id -Seconds $DurationSeconds -GameName $GameName `
      -QuestId $QuestId -QuestName $QuestName -QuestApp $QuestApp `
      -FullPath $Activity.FullPath -GameRoot $Activity.GameRoot
    if ($timer) {
      $record.TimerPid = $timer.TimerPid
      $record.EndsAt = $timer.EndsAt
    }
  }

  $marker = Get-MarkerPath
  $markerDir = Split-Path -Parent $marker
  if (-not (Test-Path $markerDir)) {
    New-Item -ItemType Directory -Force -Path $markerDir | Out-Null
  }
  @($record) | ConvertTo-Json -Depth 5 | Set-Content -Path $marker -Encoding UTF8

  return $record
}

function Get-QuestTasks {
  param($quest)
  $cfg = $quest.config.task_config_v2
  if (-not $cfg) { $cfg = $quest.config.taskConfigV2 }
  if (-not $cfg) { $cfg = $quest.config.task_config }
  if (-not $cfg) { $cfg = $quest.config.taskConfig }
  if (-not $cfg -or -not $cfg.tasks) { return @() }

  $tasks = $cfg.tasks
  $list = @()
  if ($tasks -is [System.Collections.IDictionary]) {
    foreach ($key in $tasks.Keys) {
      $t = $tasks[$key]
      $list += [pscustomobject]@{
        Name   = if ($t.type) { [string]$t.type } else { [string]$key }
        Target = if ($null -ne $t.target) { [int]$t.target } else { 0 }
      }
    }
  } else {
    foreach ($prop in $tasks.PSObject.Properties) {
      $t = $prop.Value
      $list += [pscustomobject]@{
        Name   = if ($t.type) { [string]$t.type } else { [string]$prop.Name }
        Target = if ($null -ne $t.target) { [int]$t.target } else { 0 }
      }
    }
  }
  return $list
}

function Get-QuestProgressValue {
  param($quest, [string]$taskName)
  $progress = $quest.user_status.progress
  if (-not $progress) { $progress = $quest.userStatus.progress }
  if (-not $progress) { return 0 }
  if ($progress -is [System.Collections.IDictionary]) {
    if ($progress.Contains($taskName) -and $null -ne $progress[$taskName].value) {
      return [int]$progress[$taskName].value
    }
    return 0
  }
  $prop = $progress.PSObject.Properties[$taskName]
  if ($prop -and $null -ne $prop.Value.value) {
    return [int]$prop.Value.value
  }
  return 0
}

function Format-SecondsShort {
  param([int]$Seconds)
  if ($Seconds -le 0) { return '0s' }
  # No spaces so values can be passed to -Duration (e.g. 1h30m, 15m, 90s)
  if ($Seconds -ge 3600) {
    $h = [int][Math]::Floor($Seconds / 3600)
    $m = [int][Math]::Floor(($Seconds % 3600) / 60)
    $s = $Seconds % 60
    if ($m -gt 0 -and $s -gt 0) { return ('{0}h{1}m{2}s' -f $h, $m, $s) }
    if ($m -gt 0) { return ('{0}h{1}m' -f $h, $m) }
    if ($s -gt 0) { return ('{0}h{1}s' -f $h, $s) }
    return ('{0}h' -f $h)
  }
  if ($Seconds -ge 60) {
    $m = [int][Math]::Floor($Seconds / 60)
    $s = $Seconds % 60
    if ($s -gt 0) { return ('{0}m{1}s' -f $m, $s) }
    return ('{0}m' -f $m)
  }
  return ('{0}s' -f $Seconds)
}

function Get-QuestDurationWithJitter {
  <#
    Builds a suggested run length for a quest:
      remaining target seconds + a 30-second safety buffer by default.
    Buffer is re-rolled every call so successive runs don't share the same duration.
  #>
  param(
    [int]$TargetSeconds,
    [int]$ProgressSeconds = 0,
    [int]$MinBufferSeconds = 30,
    [int]$MaxBufferSeconds = 30
  )

  if ($MinBufferSeconds -lt 0) { $MinBufferSeconds = 0 }
  if ($MaxBufferSeconds -lt $MinBufferSeconds) { $MaxBufferSeconds = $MinBufferSeconds }

  $need = $TargetSeconds - $ProgressSeconds
  if ($need -le 0) {
    $need = if ($TargetSeconds -gt 0) { $TargetSeconds } else { 900 }
  }

  $buffer = Get-Random -Minimum $MinBufferSeconds -Maximum ($MaxBufferSeconds + 1)
  $total = $need + $buffer

  [pscustomobject]@{
    NeedSeconds   = $need
    BufferSeconds = $buffer
    TotalSeconds  = $total
    DurationText  = (Format-SecondsShort $total)
    BufferText    = (Format-SecondsShort $buffer)
  }
}

function Get-QuestState {
  param(
    $quest,
    [datetime]$Now = (Get-Date).ToUniversalTime()
  )

  $startsAt  = if ($quest.config.starts_at)  { [datetime]$quest.config.starts_at  } elseif ($quest.config.startsAt)  { [datetime]$quest.config.startsAt  } else { $null }
  $expiresAt = if ($quest.config.expires_at) { [datetime]$quest.config.expires_at } elseif ($quest.config.expiresAt) { [datetime]$quest.config.expiresAt } else { $null }

  $enrolledAt  = $quest.user_status.enrolled_at
  if (-not $enrolledAt) { $enrolledAt = $quest.user_status.enrolledAt }
  if (-not $enrolledAt) { $enrolledAt = $quest.userStatus.enrolled_at }
  if (-not $enrolledAt) { $enrolledAt = $quest.userStatus.enrolledAt }
  $completedAt = $quest.user_status.completed_at
  if (-not $completedAt) { $completedAt = $quest.user_status.completedAt }
  if (-not $completedAt) { $completedAt = $quest.userStatus.completed_at }
  if (-not $completedAt) { $completedAt = $quest.userStatus.completedAt }
  $claimedAt   = $quest.user_status.claimed_at
  if (-not $claimedAt) { $claimedAt = $quest.user_status.claimedAt }
  if (-not $claimedAt) { $claimedAt = $quest.userStatus.claimed_at }
  if (-not $claimedAt) { $claimedAt = $quest.userStatus.claimedAt }

  $tasks = @(Get-QuestTasks $quest)
  $taskNames = @($tasks | ForEach-Object { $_.Name })
  $isPlayDesktop = $taskNames -contains 'PLAY_ON_DESKTOP'
  $isWatchDesktop = $taskNames -contains 'WATCH_VIDEO'
  $isWatchMobile = $taskNames -contains 'WATCH_VIDEO_ON_MOBILE'
  $isWatch = $isWatchDesktop -or $isWatchMobile
  $isStreamDesktop = $taskNames -contains 'STREAM_ON_DESKTOP'
  $isActivity = $taskNames -contains 'ACHIEVEMENT_IN_ACTIVITY' -or $taskNames -contains 'PLAY_ACTIVITY'
  # Desktop-usable by this tool / normal desktop Discord client
  $isDesktopRelevant = $isPlayDesktop -or $isWatchDesktop -or $isStreamDesktop -or $isActivity
  # Pure mobile quests (mobile watch only, no desktop path)
  $isMobileOnly = (-not $isDesktopRelevant) -and $isWatchMobile

  $primary = $tasks | Where-Object { $_.Name -eq 'PLAY_ON_DESKTOP' } | Select-Object -First 1
  if (-not $primary) { $primary = $tasks | Where-Object { $_.Name -eq 'WATCH_VIDEO' } | Select-Object -First 1 }
  if (-not $primary) { $primary = $tasks | Select-Object -First 1 }
  $progressVal = if ($primary) { Get-QuestProgressValue $quest $primary.Name } else { 0 }
  $targetVal = if ($primary) { $primary.Target } else { 0 }

  $rewardBits = @()
  $rewards = @()
  if ($quest.config.rewards_config -and $quest.config.rewards_config.rewards) {
    $rewards = @($quest.config.rewards_config.rewards)
  } elseif ($quest.config.rewardsConfig -and $quest.config.rewardsConfig.rewards) {
    $rewards = @($quest.config.rewardsConfig.rewards)
  }
  foreach ($r in $rewards) {
    if ($null -ne $r.orb_quantity) {
      $rewardBits += "$($r.orb_quantity) Orbs"
    } elseif ($r.messages -and $r.messages.name) {
      $rewardBits += [string]$r.messages.name
    }
  }

  $status = 'available'
  if ($completedAt -or $claimedAt) {
    $status = 'done'
  } elseif ($enrolledAt) {
    $status = 'enrolled'
  }

  $window = 'active'
  if ($expiresAt -and $expiresAt.ToUniversalTime() -le $Now) {
    $window = 'expired'
  } elseif ($startsAt -and $startsAt.ToUniversalTime() -gt $Now) {
    $window = 'not_started'
  }

  $questName = $quest.config.messages.quest_name
  if (-not $questName) { $questName = $quest.config.messages.questName }
  if (-not $questName) { $questName = $quest.config.messages.game_title }
  if (-not $questName) { $questName = $quest.id }

  $appName = $quest.config.application.name
  if (-not $appName) { $appName = '' }

  [pscustomobject]@{
    Id           = [string]$quest.id
    Name         = [string]$questName
    App          = [string]$appName
    AppId        = if ($quest.config.application.id) { [string]$quest.config.application.id } else { '' }
    Tasks        = ($taskNames -join ', ')
    PrimaryTask  = if ($primary) { $primary.Name } else { '' }
    Progress     = $progressVal
    Target       = $targetVal
    ProgressText = if ($targetVal -gt 0) { '{0}/{1}' -f $progressVal, $targetVal } else { '-' }
    Reward       = if ($rewardBits.Count) { ($rewardBits -join ', ') } else { '-' }
    Status       = $status
    Window       = $window
    StartsAt     = $startsAt
    ExpiresAt    = $expiresAt
    Enrolled         = [bool]$enrolledAt
    Completed        = [bool]($completedAt -or $claimedAt)
    IsPlayDesktop    = [bool]$isPlayDesktop
    IsWatch          = [bool]$isWatch
    IsWatchDesktop   = [bool]$isWatchDesktop
    IsWatchMobile    = [bool]$isWatchMobile
    IsStreamDesktop  = [bool]$isStreamDesktop
    IsActivity       = [bool]$isActivity
    IsDesktopRelevant= [bool]$isDesktopRelevant
    IsMobileOnly     = [bool]$isMobileOnly
    Platform         = if ($isMobileOnly) { 'mobile' } elseif ($isDesktopRelevant -and $isWatchMobile -and -not $isWatchDesktop -and -not $isPlayDesktop) { 'desktop' } elseif ($isDesktopRelevant) { 'desktop' } else { 'other' }
    CTA              = if ($quest.config.cta_config.link) { [string]$quest.config.cta_config.link } else { '' }
  }
}

function Get-QuestsSourceStamp {
  param([string]$Path)
  if (-not (Test-Path -LiteralPath $Path)) { return $null }
  $fi = Get-Item -LiteralPath $Path
  return ('{0}|{1}' -f $fi.Length, $fi.LastWriteTimeUtc.Ticks)
}

function Test-QuestsExportReady {
  <#
    True when Your_Quests.json looks like a real Discord export (not the empty placeholder).
  #>
  param([string]$Path = $QuestsFile)

  if (-not (Test-Path -LiteralPath $Path)) { return $false }
  try {
    $fi = Get-Item -LiteralPath $Path
    if ($fi.Length -lt 20) { return $false }
    $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
    if ([string]::IsNullOrWhiteSpace($raw)) { return $false }
    return (Test-QuestsExportJson -Raw $raw)
  } catch {
    return $false
  }
}

function Test-QuestsExportJson {
  <#
    Validates a raw JSON string looks like a Discord quests/@me response.
    Accepts either { "quests": [...] } or a bare [ ... ] array.
    Returns $true if it parses and contains at least one quest.
  #>
  param([Parameter(Mandatory)][string]$Raw)

  if ([string]::IsNullOrWhiteSpace($Raw)) { return $false }
  if ($Raw.Length -lt 20) { return $false }
  try {
    $data = $Raw | ConvertFrom-Json
  } catch {
    return $false
  }
  if ($null -eq $data) { return $false }
  if ($data -is [System.Array]) { return $data.Count -gt 0 }
  if ($data.PSObject.Properties.Name -contains 'quests') {
    return @($data.quests).Count -gt 0
  }
  return $false
}

function Import-QuestsFromClipboard {
  <#
    Read JSON from the clipboard, validate it as a quests/@me export,
    back up the existing Your_Quests.json, and save the new content.
    Returns $true on success, $false on failure (with user-facing messages).
  #>
  param([string]$Path = $QuestsFile)

  $raw = $null
  try {
    $raw = Get-Clipboard -Raw -ErrorAction Stop
  } catch {
    Write-Err2 "Could not read clipboard: $_"
    Write-Info 'Copy the quests JSON to your clipboard first, then retry.'
    return $false
  }

  if ([string]::IsNullOrWhiteSpace($raw)) {
    Write-Warn2 'Clipboard is empty.'
    Write-Info 'Copy the quests response from Discord Network tab, then retry.'
    return $false
  }

  if (-not (Test-QuestsExportJson -Raw $raw)) {
    Write-Warn2 'Clipboard does not contain a valid quests/@me export.'
    Write-Info 'Expected JSON with a "quests" array (or a bare array of quest objects).'
    Write-Info 'Copy the quests response from Discord Network tab, then retry.'
    return $false
  }

  # Back up existing file before overwriting
  if (Test-Path -LiteralPath $Path) {
    $bak = [IO.Path]::ChangeExtension($Path, '.json.bak')
    try {
      Copy-Item -LiteralPath $Path -Destination $bak -Force -ErrorAction Stop
    } catch {
      # Non-fatal — best-effort backup
    }
  }

  try {
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) {
      New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }
    Set-Content -LiteralPath $Path -Value $raw -Encoding UTF8 -NoNewline -ErrorAction Stop
  } catch {
    Write-Err2 "Failed to write $Path : $_"
    return $false
  }

  # Count quests for confirmation
  $count = 0
  try {
    $data = $raw | ConvertFrom-Json
    if ($data -is [System.Array]) { $count = $data.Count }
    elseif ($data.PSObject.Properties.Name -contains 'quests') { $count = @($data.quests).Count }
  } catch {}

  Write-Ok ("Imported {0} quest(s) from clipboard -> {1}" -f $count, (Split-Path -Leaf $Path))
  return $true
}

function Get-AllQuestStatesFromExport {
  param([string]$Path)

  if (-not (Test-Path -LiteralPath $Path)) { return @() }

  try {
    $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
    if ([string]::IsNullOrWhiteSpace($raw)) { return @() }
    $data = $raw | ConvertFrom-Json
  } catch {
    Write-Warn2 "Could not parse quests file (need full Discord export JSON): $_"
    return @()
  }

  $quests = @()
  if ($null -eq $data) {
    return @()
  } elseif ($data.PSObject.Properties.Name -contains 'quests') {
    $quests = @($data.quests)
  } elseif ($data -is [System.Array]) {
    $quests = @($data)
  } else {
    return @()
  }

  $now = (Get-Date).ToUniversalTime()
  $rows = foreach ($q in $quests) {
    try { Get-QuestState $q $now } catch { }
  }
  return @($rows | Where-Object { $_ })
}

function Update-DesktopQuestsCache {
  param(
    [string]$SourcePath = $QuestsFile,
    [string]$CachePath = $QuestsDesktopCache
  )

  if (-not (Test-Path -LiteralPath $SourcePath)) {
    return $null
  }

  $stamp = Get-QuestsSourceStamp -Path $SourcePath
  $all = @(Get-AllQuestStatesFromExport -Path $SourcePath)
  $desktop = @($all | Where-Object { $_.IsDesktopRelevant })
  $mobileOnly = @($all | Where-Object { $_.IsMobileOnly }).Count
  $expired = @($all | Where-Object { $_.Window -eq 'expired' }).Count
  $done = @($all | Where-Object { $_.Completed }).Count

  # Store relative path when source is under the tool folder (portable if data\ is shared).
  $sourcePathStored = $SourcePath
  try {
    $fullSource = [IO.Path]::GetFullPath($SourcePath)
    $fullBase = [IO.Path]::GetFullPath($scriptBase)
    if ($fullSource.StartsWith($fullBase, [StringComparison]::OrdinalIgnoreCase)) {
      $rel = $fullSource.Substring($fullBase.Length).TrimStart('\', '/')
      if (-not [string]::IsNullOrWhiteSpace($rel)) { $sourcePathStored = $rel }
    }
  } catch {}

  $payload = [pscustomobject]@{
    generated_at     = (Get-Date).ToString('o')
    source_path      = $sourcePathStored
    source_stamp     = $stamp
    total_in_export  = $all.Count
    desktop_count    = $desktop.Count
    mobile_only_dropped = $mobileOnly
    expired_in_export   = $expired
    completed_in_export = $done
    quests           = $desktop
  }

  $payload | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $CachePath -Encoding UTF8
  return $payload
}

function Get-DesktopQuestRows {
  param(
    [string]$SourcePath = $QuestsFile,
    [string]$CachePath = $QuestsDesktopCache,
    [switch]$ForceRebuild
  )

  if (-not (Test-Path -LiteralPath $SourcePath)) {
    return @()
  }

  $stamp = Get-QuestsSourceStamp -Path $SourcePath
  $cacheOk = $false
  $cache = $null

  if (-not $ForceRebuild -and (Test-Path -LiteralPath $CachePath)) {
    try {
      $cache = Get-Content -LiteralPath $CachePath -Raw -Encoding UTF8 | ConvertFrom-Json
      if ($cache.source_stamp -eq $stamp) {
        $cacheOk = $true
      }
    } catch {
      $cacheOk = $false
    }
  }

  if (-not $cacheOk) {
    Write-Info 'Updating desktop quest index (mobile-only entries stripped)...'
    $cache = Update-DesktopQuestsCache -SourcePath $SourcePath -CachePath $CachePath
    if ($cache) {
      Write-Ok ("Index: {0} desktop / {1} total  (dropped {2} mobile-only)" -f `
        $cache.desktop_count, $cache.total_in_export, $cache.mobile_only_dropped)
    }
  }

  if (-not $cache -or -not $cache.quests) { return @() }

  # Recompute window vs "now" so stale cache rows don't stay "active" forever
  $now = (Get-Date).ToUniversalTime()
  foreach ($q in @($cache.quests)) {
    try {
      $starts = if ($q.StartsAt) { [datetime]$q.StartsAt } else { $null }
      $expires = if ($q.ExpiresAt) { [datetime]$q.ExpiresAt } else { $null }
      if ($expires -and $expires.ToUniversalTime() -le $now) {
        $q.Window = 'expired'
      } elseif ($starts -and $starts.ToUniversalTime() -gt $now) {
        $q.Window = 'not_started'
      } else {
        $q.Window = 'active'
      }
    } catch {}
  }

  return @($cache.quests)
}

function Show-QuestList {
  param(
    [string]$Path,
    [switch]$IncludeMobile
  )

  if (-not (Test-Path -LiteralPath $Path)) {
    Write-Err2 "Quests file not found: $Path"
    Write-Host ''
    Write-Info 'How to get quest data (no token needed):'
    Write-Host '  1. In Discord, press Ctrl+Shift+I -> Network tab' -ForegroundColor DarkGray
    Write-Host '  2. Filter: quests/@me' -ForegroundColor DarkGray
    Write-Host '  3. Click the Quests tab / refresh until the request appears' -ForegroundColor DarkGray
    Write-Host '  4. Click the request -> Response tab -> copy all JSON' -ForegroundColor DarkGray
    Write-Host "  5. Save as: $Path" -ForegroundColor DarkGray
    Write-Host '     (or copy the JSON and use menu [7] Import from clipboard)' -ForegroundColor DarkGray
    return
  }

  # Prefer slim desktop cache unless caller wants mobile-only rows too
  if ($IncludeMobile) {
    Write-Info "Reading full export: $Path"
    $rows = @(Get-AllQuestStatesFromExport -Path $Path)
    $sourceLabel = 'full export (includes mobile-only)'
  } else {
    Write-Info "Reading desktop quest index (mobile-only stripped)"
    $rows = @(Get-DesktopQuestRows -SourcePath $Path)
    $sourceLabel = 'desktop index'
  }

  if ($rows.Count -eq 0) {
    if (-not (Test-QuestsExportReady -Path $Path)) {
      Write-Warn2 'Your_Quests.json is empty (placeholder). Import quests/@me from Discord (menu [6] or [7]).'
    } else {
      Write-Warn2 'No quests found. Re-import quests/@me into Your_Quests.json (menu [7]).'
    }
    return
  }

  # Default: active window + not completed
  $filtered = $rows
  if (-not $IncludeExpired) {
    $filtered = @($filtered | Where-Object { $_.Window -ne 'expired' })
  }
  if (-not $IncludeNotStarted) {
    $filtered = @($filtered | Where-Object { $_.Window -ne 'not_started' })
  }
  if (-not $IncludeCompleted) {
    $filtered = @($filtered | Where-Object { -not $_.Completed })
  }
  if ($PlayQuests) {
    $localDone = @(Get-LocalCompletedQuestIds)
    $filtered = @($filtered | Where-Object {
      $_.IsPlayDesktop -and ($localDone -notcontains [string]$_.Id)
    })
  } else {
    # Also hide locally-completed PLAY quests from the general browser list
    $localDone = @(Get-LocalCompletedQuestIds)
    if ($localDone.Count -gt 0) {
      $filtered = @($filtered | Where-Object {
        -not ($_.IsPlayDesktop -and ($localDone -contains [string]$_.Id))
      })
    }
  }

  # Sort: enrolled first, then soonest expiry, then name
  $filtered = @(
    $filtered | Sort-Object `
      @{ Expression = { if ($_.Status -eq 'enrolled') { 0 } elseif ($_.Status -eq 'available') { 1 } else { 2 } } }, `
      @{ Expression = { if ($_.ExpiresAt) { $_.ExpiresAt } else { [datetime]::MaxValue } } }, `
      Name
  )

  $total = $rows.Count
  $doneCount = @($rows | Where-Object { $_.Completed }).Count
  $expiredCount = @($rows | Where-Object { $_.Window -eq 'expired' }).Count
  $mobileOnlyCount = @($rows | Where-Object { $_.IsMobileOnly }).Count
  $activeOpen = $filtered.Count

  Write-Ok "Loaded $total quest(s) from $sourceLabel."
  Write-Host ("  Completed : {0}" -f $doneCount) -ForegroundColor DarkGray
  Write-Host ("  Expired   : {0}" -f $expiredCount) -ForegroundColor DarkGray
  if ($IncludeMobile) {
    Write-Host ("  Mobile-only: {0}" -f $mobileOnlyCount) -ForegroundColor DarkGray
  } else {
    Write-Host '  Mobile-only: stripped from index' -ForegroundColor DarkGray
  }
  Write-Host ("  Showing   : {0}" -f $activeOpen) -ForegroundColor DarkGray
  if ($PlayQuests) {
    Write-Info 'Filter: PLAY_ON_DESKTOP only (works with this activity tool).'
  }
  Write-Host ''

  if ($activeOpen -eq 0) {
    Write-Warn2 'No quests matched the current filters.'
    Write-Host 'Try: -IncludeCompleted / -IncludeExpired / remove -PlayQuests' -ForegroundColor DarkGray
    return @()
  }

  $i = 1
  foreach ($q in $filtered) {
    $badge = switch ($q.Status) {
      'enrolled'  { 'ENROLLED' }
      'available' { 'AVAILABLE' }
      'done'      { 'DONE' }
      default     { $q.Status.ToUpperInvariant() }
    }
    $color = switch ($q.Status) {
      'enrolled'  { 'Green' }
      'available' { 'Cyan' }
      'done'      { 'DarkGray' }
      default     { 'White' }
    }

    $expiresLocal = if ($q.ExpiresAt) {
      try { ([datetime]$q.ExpiresAt).ToLocalTime().ToString('yyyy-MM-dd HH:mm') } catch { [string]$q.ExpiresAt }
    } else { '?' }
    $taskHint = if ($q.PrimaryTask) {
      if ($q.Target -gt 0 -and $q.PrimaryTask -match 'PLAY_|WATCH_|STREAM_') {
        '{0} {1} ({2})' -f $q.PrimaryTask, (Format-SecondsShort ([int]$q.Target)), $q.ProgressText
      } else {
        '{0} ({1})' -f $q.PrimaryTask, $q.ProgressText
      }
    } else { $q.Tasks }

    $platform = if ($q.IsMobileOnly) { 'MOBILE' } elseif ($q.IsPlayDesktop) { 'PLAY' } elseif ($q.IsWatchDesktop) { 'WATCH' } elseif ($q.IsActivity) { 'ACTIVITY' } else { 'DESKTOP' }

    Write-Host ("  [{0,2}] {1}" -f $i, $q.Name) -ForegroundColor $color
    Write-Host ("       status : {0} | {1} | window: {2}" -f $badge, $platform, $q.Window) -ForegroundColor DarkGray
    Write-Host ("       app    : {0}" -f $(if ($q.App) { $q.App } else { '-' })) -ForegroundColor DarkGray
    Write-Host ("       task   : {0}" -f $taskHint) -ForegroundColor DarkGray
    Write-Host ("       reward : {0}" -f $q.Reward) -ForegroundColor DarkGray
    Write-Host ("       expires: {0}" -f $expiresLocal) -ForegroundColor DarkGray
    if ($q.IsPlayDesktop -and $q.App -and $q.App -ne 'Discord') {
      $dur = Format-SecondsShort ([int]$q.Target)
      if ($q.Status -eq 'enrolled' -and -not $q.Completed -and $q.Window -eq 'active') {
        Write-Host ("       launch : menu [1] Start quest game  (~{0})" -f $dur) -ForegroundColor DarkYellow
      } elseif ($q.Status -eq 'available') {
        Write-Host '       note   : AVAILABLE — accept this quest in Discord first, then re-export.' -ForegroundColor DarkYellow
      } elseif ($q.Status -eq 'done') {
        Write-Host '       note   : already completed/claimed in Discord.' -ForegroundColor DarkGray
      } else {
        Write-Host ("       note   : not startable from [1] (status: {0}, window: {1})" -f $q.Status, $q.Window) -ForegroundColor DarkGray
      }
    } elseif ($q.IsWatchDesktop) {
      Write-Host '       note   : WATCH on desktop Discord (must keep video visible).' -ForegroundColor DarkYellow
    } elseif ($q.IsMobileOnly -or ($q.IsWatchMobile -and -not $q.IsWatchDesktop)) {
      Write-Host '       note   : MOBILE-only — use Discord phone app (or emulator).' -ForegroundColor DarkYellow
    } elseif ($q.IsActivity) {
      Write-Host '       note   : in-app activity/achievement — complete inside Discord.' -ForegroundColor DarkYellow
    }
    Write-Host ''
    $i++
  }

  $playable = @($filtered | Where-Object {
    $_.IsPlayDesktop -and $_.App -and $_.App -ne 'Discord' -and
    $_.Status -eq 'enrolled' -and -not $_.Completed -and $_.Window -eq 'active'
  })
  if ($playable.Count -gt 0) {
    Write-Info 'Enrolled PLAY quests you can start with menu [1]:'
    foreach ($p in $playable) {
      $dur = if ($p.Target -gt 0) { Format-SecondsShort $p.Target } else { '15m' }
      Write-Host ("  {0}  [{1}]  ~{2}" -f $p.Name, $p.App, $dur)
    }
    Write-Host ''
  }

  Write-Info 'Refresh tip: re-import quests/@me via menu [7] (or [6] for help) anytime.'
  Write-Info "Desktop index file: $QuestsDesktopCache"
  return $filtered
}

function Get-ActiveActivityInfo {
  # Also detect orphans under GamesRoot even if marker is stale/missing
  $fromMarker = $null
  $marker = Get-MarkerPath
  if (Test-Path $marker) {
    try {
      $active = Get-Content -Raw $marker | ConvertFrom-Json
      $item = @($active) | Select-Object -First 1
      if ($item -and $item.Pid -and (Get-Process -Id $item.Pid -ErrorAction SilentlyContinue)) {
        $fromMarker = $item
      }
    } catch {}
  }

  if ($fromMarker) {
    $ends = $null
    $remaining = $null
    if ($fromMarker.EndsAt) {
      try {
        $endsUtc = [DateTime]::Parse($fromMarker.EndsAt)
        if ($endsUtc.Kind -eq [DateTimeKind]::Unspecified) {
          # Stored as local-ish ISO from Get-Date; treat as local then convert for math
          $ends = $endsUtc
        } else {
          $ends = $endsUtc.ToLocalTime()
        }
        $remaining = [int][Math]::Ceiling(($ends - (Get-Date)).TotalSeconds)
        if ($remaining -lt 0) { $remaining = 0 }
      } catch {
        $ends = $null
        $remaining = $null
      }
    }

    $status = "Playing: $($fromMarker.Game) (PID $($fromMarker.Pid))"
    if ($null -ne $remaining) {
      $status += ' | left ' + (Format-SecondsShort $remaining)
      if ($ends) { $status += ' (ends ' + $ends.ToString('HH:mm:ss') + ')' }
    } elseif ($ends) {
      $status += ' | ends ' + $ends.ToString('HH:mm:ss')
    }

    return [pscustomobject]@{
      Running     = $true
      Pid         = [int]$fromMarker.Pid
      Game        = [string]$fromMarker.Game
      ProcessName = [string]$fromMarker.ProcessName
      EndsAt      = $ends
      Remaining   = $remaining
      StatusLine  = $status
    }
  }

  $orphan = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
    $_.ExecutablePath -and $_.ExecutablePath.StartsWith($GamesRoot, [StringComparison]::OrdinalIgnoreCase)
  } | Select-Object -First 1

  if ($orphan) {
    return [pscustomobject]@{
      Running     = $true
      Pid         = [int]$orphan.ProcessId
      Game        = [IO.Path]::GetFileNameWithoutExtension($orphan.Name)
      ProcessName = [string]$orphan.Name
      EndsAt      = $null
      Remaining   = $null
      StatusLine  = "Playing: $($orphan.Name) (PID $($orphan.ProcessId))"
    }
  }

  return [pscustomobject]@{
    Running     = $false
    Pid         = $null
    Game        = $null
    ProcessName = $null
    EndsAt      = $null
    Remaining   = $null
    StatusLine  = 'No activity running'
  }
}

function Get-ActiveStatusLine {
  (Get-ActiveActivityInfo).StatusLine
}

function Test-ActivityRunning {
  [bool](Get-ActiveActivityInfo).Running
}

function Write-ActivityBusyMessage {
  <#
    Tell the user they cannot start another activity while one is running.
    Returns $true if blocked (activity running), $false if free to start.
  #>
  param([switch]$Quiet)

  $a = Get-ActiveActivityInfo
  if (-not $a.Running) { return $false }

  if (-not $Quiet) {
    Write-Host ''
    Write-Warn2 'An activity is already running — only one at a time.'
    Write-Host ("  Current : {0}" -f $a.StatusLine) -ForegroundColor Yellow
    Write-Host '  Wait for it to finish, or stop it first:' -ForegroundColor DarkGray
    Write-Host '    menu [3] Stop current activity' -ForegroundColor DarkGray
    Write-Host '    .\DiscordGames.ps1 -Stop' -ForegroundColor DarkGray
    Write-Host ''
  }
  return $true
}

function Start-GameActivitySilent {
  <#
    Non-interactive start for queue mode: resolve game, pick preferred exe,
    launch for DurationSeconds, return process record (or $null on failure).
    Refuses to start if an activity is already running (does not kill it).
  #>
  param(
    [Parameter(Mandatory)][string]$GameQuery,
    [Parameter(Mandatory)][int]$DurationSeconds,
    [string]$QuestId = '',
    [string]$QuestName = '',
    [string]$QuestApp = '',
    [switch]$IsQueue
  )

  if (Write-ActivityBusyMessage) {
    return $null
  }

  if (-not (Test-Path $GamesRoot)) {
    New-Item -ItemType Directory -Force -Path $GamesRoot | Out-Null
  }

  $apps = Get-DetectableApps -Quiet
  $winApps = @($apps | Where-Object { (Get-Win32Executables $_).Count -gt 0 })
  $matches = @($winApps | Where-Object { Test-GameMatch $_ $GameQuery } | Sort-Object name)
  if ($matches.Count -eq 0) {
    Write-Err2 "No detectable Windows game matched '$GameQuery'."
    return $null
  }

  # Prefer exact name match when possible
  $selectedApp = $matches | Where-Object { $_.name -eq $GameQuery } | Select-Object -First 1
  if (-not $selectedApp) {
    $selectedApp = $matches | Select-Object -First 1
  }

  $executables = @(Get-Win32Executables $selectedApp)
  if ($executables.Count -eq 0) {
    Write-Err2 "No win32 executables for $($selectedApp.name)"
    return $null
  }

  $selectedExe = Get-PreferredExecutable $executables
  $activity = New-ActivityExecutable -DetectablePath $selectedExe.name -GameName $selectedApp.name -AppId $selectedApp.id
  if ([string]::IsNullOrWhiteSpace($QuestApp) -and $QuestId) {
    $QuestApp = $selectedApp.name
  }

  $record = Start-ActivityProcess -Activity $activity -GameName $selectedApp.name -AppId $selectedApp.id `
    -DurationSeconds $DurationSeconds -QuestId $QuestId -QuestName $QuestName -QuestApp $QuestApp -IsQueue:$IsQueue

  return $record
}

function Wait-ActivityProcessExit {
  <#
    Wait for the activity host process to exit.
    Returns:
      $true  - process ran to (near) scheduled end / success
      $false - stopped early (window closed / forced stop)
      'detach' - user asked to return to menu; activity KEPT RUNNING
      'skip'  - (queue mode) skip current quest; activity stopped, NOT marked complete
      'stop'  - (queue mode) exit entire queue; activity stopped, NOT marked complete
  #>
  param(
    [Parameter(Mandatory)][int]$ProcessId,
    [int]$TimeoutSeconds = 0,
    [datetime]$EndsAt = [datetime]::MinValue,
    [switch]$ShowCountdown,
    [switch]$AllowDetach,
    [switch]$AllowQueueControl
  )

  $hardDeadline = if ($TimeoutSeconds -gt 0) {
    (Get-Date).AddSeconds($TimeoutSeconds + 180)
  } else {
    [datetime]::MaxValue
  }

  $endLocal = $null
  if ($EndsAt -ne [datetime]::MinValue) {
    try { $endLocal = $EndsAt.ToLocalTime() } catch { $endLocal = $EndsAt }
  } elseif ($TimeoutSeconds -gt 0) {
    $endLocal = (Get-Date).AddSeconds($TimeoutSeconds)
  }

  # Treat Ctrl+C as a normal key so it does not kill this script / the activity.
  $prevTreatCtrlC = $false
  $ctrlCArmed = $false
  if ($AllowDetach -or $AllowQueueControl) {
    try {
      $prevTreatCtrlC = [Console]::TreatControlCAsInput
      [Console]::TreatControlCAsInput = $true
      $ctrlCArmed = $true
    } catch {
      $ctrlCArmed = $false
    }
  }

  try {
    while ((Get-Date) -lt $hardDeadline) {
      if (-not (Get-Process -Id $ProcessId -ErrorAction SilentlyContinue)) {
        if ($ShowCountdown) { Write-Host '' }
        # Timed runs: only treat exit as success if we reached (or nearly reached) EndsAt.
        # Closing the window early should not count as a completed quest.
        if ($endLocal) {
          $earlyCutoff = $endLocal.AddSeconds(-15)
          if ((Get-Date) -lt $earlyCutoff) {
            return $false
          }
        }
        return $true
      }

      # Queue control: poll signal files from HTA buttons (Skip quest / Exit queue)
      if ($AllowQueueControl) {
        $sig = Get-QueueSignal
        if ($sig) {
          if ($ShowCountdown) { Write-Host '' }
          try { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) } } catch {}
          return $sig  # 'skip' or 'stop'
        }
      }

      # Detach: Enter / B / Esc / Ctrl+C returns to menu WITHOUT stopping the activity.
      if ($AllowDetach) {
        try {
          while ([Console]::KeyAvailable) {
            $key = [Console]::ReadKey($true)
            $isDetach =
              ($key.Key -eq 'Enter') -or
              ($key.Key -eq 'Escape') -or
              ($key.Key -eq 'Backspace') -or
              ($key.Key -eq 'LeftArrow') -or
              ($key.KeyChar -eq 'b') -or ($key.KeyChar -eq 'B') -or
              ($key.KeyChar -eq 'q') -or ($key.KeyChar -eq 'Q') -or
              # Ctrl+C as input: either Control+C key chord or char 3
              (($key.Modifiers -band [ConsoleModifiers]::Control) -and ($key.Key -eq 'C')) -or
              ($key.KeyChar -eq [char]3)
            if ($isDetach) {
              if ($ShowCountdown) { Write-Host '' }
              # Drain any extra buffered Enter/B so the next menu doesn't re-trigger
              try {
                while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) }
              } catch {}
              return 'detach'
            }
          }
        } catch {}
      }

      # Queue keyboard controls: S = skip, Q/Esc/B = exit queue
      if ($AllowQueueControl) {
        try {
          while ([Console]::KeyAvailable) {
            $key = [Console]::ReadKey($true)
            $ch = $key.KeyChar
            if ($ch -eq 's' -or $ch -eq 'S') {
              if ($ShowCountdown) { Write-Host '' }
              try { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) } } catch {}
              return 'skip'
            }
            if ($ch -eq 'q' -or $ch -eq 'Q' -or $key.Key -eq 'Escape' -or $key.Key -eq 'Backspace' -or
                $key.Key -eq 'LeftArrow' -or
                $ch -eq 'b' -or $ch -eq 'B' -or
                (($key.Modifiers -band [ConsoleModifiers]::Control) -and ($key.Key -eq 'C')) -or
                $ch -eq [char]3) {
              if ($ShowCountdown) { Write-Host '' }
              try { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) } } catch {}
              return 'stop'
            }
          }
        } catch {}
      }

      if ($ShowCountdown -and $endLocal) {
        $left = [int][Math]::Ceiling(($endLocal - (Get-Date)).TotalSeconds)
        if ($left -lt 0) { $left = 0 }
        $eta = $endLocal.ToString('HH:mm:ss')
        $pct = 0
        if ($TimeoutSeconds -gt 0) {
          $pct = [int][Math]::Min(100, [Math]::Max(0, [Math]::Round((($TimeoutSeconds - $left) / [double]$TimeoutSeconds) * 100)))
        }
        $hint = if ($AllowQueueControl) { '  S skip  Q/Left exit' } elseif ($AllowDetach) { '  Enter/B/Left menu' } else { '' }
        # Live single-line countdown (overwrite same line)
        Write-Host ("  {0,-10} left   ends {1}   {2,3}%  {3}   " -f (Format-SecondsShort $left), $eta, $pct, $hint) -NoNewline
        Write-Host "`r" -NoNewline
      }

      Start-Sleep -Milliseconds 250
    }
  } finally {
    if ($ctrlCArmed) {
      try { [Console]::TreatControlCAsInput = $prevTreatCtrlC } catch {}
    }
  }

  if ($ShowCountdown) { Write-Host '' }
  Write-Warn2 "Activity PID $ProcessId did not exit in time — forcing stop."
  Stop-ActivityProcesses | Out-Null
  return $false
}

function Invoke-GameActivityFlow {
  <#
    Returns a status string for menu orchestration:
      'cancelled' — user backed out with B/Esc (no second "press any key")
      'done'      — normal completion / results already shown
  #>
  param(
    [string]$GameQuery,
    [string]$PreferredExe,
    [string]$DurationText,
    [switch]$SearchOnly,
    [switch]$FromMenu,
    [string]$QuestId = '',
    [string]$QuestName = '',
    [string]$QuestApp = ''
  )

  # Search-only never launches — allow while an activity is running.
  # Launch paths must not start a second activity on top of a live one.
  if (-not $SearchOnly -and (Write-ActivityBusyMessage)) {
    if ($FromMenu) { Wait-ForUserContinue }
    return 'done'
  }

  if (-not (Test-Path $GamesRoot)) {
    New-Item -ItemType Directory -Force -Path $GamesRoot | Out-Null
  }

  $suggestedDuration = $null
  $allowBack = [bool]$FromMenu

  # Free activity / search: just ask for a game name (quest starts live under menu [1])
  if ($SearchOnly -or [string]::IsNullOrWhiteSpace($GameQuery)) {
    Write-Host ''
    if ($FromMenu -and -not $SearchOnly) {
      Write-Info 'Free game activity (any detectable game — not tied to a quest).'
      Write-Host '  Tip: for PLAY quests use menu [1] instead.' -ForegroundColor DarkGray
      Write-Host ''
    } elseif ($FromMenu -and $SearchOnly) {
      Write-Info 'Search detectable games (no launch).'
      Write-Host ''
    }
    $hint = if ($allowBack) {
      'Search for a game (name/exe), or B / Esc to go back'
    } else {
      'Search for a game (name or exe fragment)'
    }
    while ($true) {
      $GameQuery = Read-UserText -Prompt $hint -AllowBack:$allowBack
      # Always honor cancel token (do not search for its string form)
      if (Test-UserBackedOut $GameQuery) {
        return 'cancelled'
      }
      $GameQuery = [string]$GameQuery
      if (-not [string]::IsNullOrWhiteSpace($GameQuery)) { break }
      Write-Warn2 'Enter a search term, or press B / Esc to go back.'
    }
  }

  # Guard: never resolve a cancel/back token as a game name
  if (Test-UserBackedOut $GameQuery) {
    return 'cancelled'
  }
  $GameQuery = [string]$GameQuery

  if (-not $SearchOnly) {
    Write-Host '  Resolving game...' -ForegroundColor DarkGray
  }
  $apps = Get-DetectableApps -Quiet
  $winApps = @($apps | Where-Object { (Get-Win32Executables $_).Count -gt 0 })

  $matches = @($winApps | Where-Object { Test-GameMatch $_ $GameQuery } | Sort-Object name)
  if ($matches.Count -eq 0) {
    Write-Err2 "No Windows-detectable games matched '$GameQuery'."
    Write-Info 'Tip: try a shorter fragment, e.g. "delta", "valorant", "overwatch".'
    if ($FromMenu) { Wait-ForUserContinue }
    return 'done'
  }

  if ($SearchOnly) {
    Clear-UiScreen
    Write-Host 'Search results' -ForegroundColor Magenta
    Write-Host ("Query: {0}  ({1} match(es))" -f $GameQuery, $matches.Count) -ForegroundColor Gray
    Write-Host ''
    $i = 1
    foreach ($m in ($matches | Select-Object -First $MaxResults)) {
      $exes = (Get-Win32Executables $m | ForEach-Object { $_.name }) -join ', '
      Write-Host ("  [{0,2}] {1}" -f $i, $m.name)
      Write-Host ("       {0}" -f $exes) -ForegroundColor DarkGray
      $i++
    }
    if ($matches.Count -gt $MaxResults) {
      Write-Host ("  ... and {0} more" -f ($matches.Count - $MaxResults)) -ForegroundColor DarkGray
    }
    return 'done'
  }

  # Exact name match wins; sole match auto-picks
  $selectedApp = $matches | Where-Object { $_.name -eq $GameQuery } | Select-Object -First 1
  if (-not $selectedApp -and $matches.Count -eq 1) {
    $selectedApp = $matches[0]
  }
  if (-not $selectedApp) {
    $selectedApp = Select-FromList -Items $matches -Max $MaxResults -AllowBack:$allowBack -Prompt 'Select game' -Label {
      param($a)
      $exeCount = (Get-Win32Executables $a).Count
      "{0}  ({1} exe)" -f $a.name, $exeCount
    }
    if ($null -eq $selectedApp) {
      return 'cancelled'
    }
  }

  $executables = @(Get-Win32Executables $selectedApp)
  if ($executables.Count -eq 0) {
    Write-Err2 "Selected game has no win32 executables: $($selectedApp.name)"
    if ($FromMenu) { Wait-ForUserContinue }
    return 'done'
  }

  $selectedExe = $null
  if ($PreferredExe) {
    $selectedExe = $executables | Where-Object { $_.name -like "*$PreferredExe*" } | Select-Object -First 1
  }

  if (-not $selectedExe) {
    # Auto-pick preferred client/shipping binary (no Y/n prompt).
    # Override with -ExeName on CLI, or type "list" if we ever re-enable interactive pick.
    $selectedExe = if ($executables.Count -eq 1) {
      $executables[0]
    } else {
      Get-PreferredExecutable $executables
    }
    if ($executables.Count -gt 1 -and -not $QuestId) {
      Write-Host ("  Using preferred exe: {0}" -f $selectedExe.name) -ForegroundColor DarkGray
    }
  }

  $durationInput = $DurationText
  if ([string]::IsNullOrWhiteSpace($durationInput) -and $suggestedDuration) {
    $durationInput = $null
  }
  $durationSeconds = Read-DurationInteractive -Existing $durationInput -DefaultHint $suggestedDuration -AllowBack:$allowBack
  if ($null -eq $durationSeconds) {
    return 'cancelled'
  }

  # Re-check right before launch (user may have been in menus for a while).
  if (Write-ActivityBusyMessage) {
    if ($FromMenu) { Wait-ForUserContinue }
    return 'done'
  }

  Clear-UiScreen
  Write-Host 'Starting activity' -ForegroundColor Magenta
  Write-Host ''
  if ($QuestName) {
    Write-Host ("  Quest    : {0}" -f $QuestName)
  }
  Write-Host ("  Game     : {0}" -f $selectedApp.name)
  Write-Host ("  Exe      : {0}" -f $selectedExe.name)
  Write-Host ("  Duration : {0}" -f (Format-DurationNice $durationSeconds))
  Write-Host '  Opening activity window...' -ForegroundColor DarkGray

  $activity = New-ActivityExecutable -DetectablePath $selectedExe.name -GameName $selectedApp.name -AppId $selectedApp.id

  if ($NoLaunch) {
    Write-Warn2 'Created only (-NoLaunch).'
    Write-Host "  $($activity.FullPath)"
    return 'done'
  }

  if ([string]::IsNullOrWhiteSpace($QuestApp) -and $QuestId) {
    $QuestApp = $selectedApp.name
  }

  $record = Start-ActivityProcess -Activity $activity -GameName $selectedApp.name -AppId $selectedApp.id `
    -DurationSeconds $durationSeconds -QuestId $QuestId -QuestName $QuestName -QuestApp $QuestApp

  Clear-UiScreen
  Write-Host 'Activity running' -ForegroundColor Magenta
  Write-Host ''
  Write-Host '  Activity runs minimized. Restore its taskbar window to see the countdown.' -ForegroundColor DarkGray
  Write-Host ''
  if ($QuestName) { Write-Host ("  Quest : {0}" -f $QuestName) -ForegroundColor Gray }
  Write-Host ("  Game  : {0}" -f $record.Game)
  Write-Host ("  PID   : {0}" -f $record.Pid)
  if ($durationSeconds -gt 0 -and $record.EndsAt) {
    $endAt = [DateTime]::Parse($record.EndsAt)
    Write-Host ("  Ends  : {0}" -f $endAt.ToLocalTime().ToString('HH:mm:ss'))
    if ($QuestId) {
      Write-Host '  Note  : hidden from [1] only after the timed run finishes' -ForegroundColor DarkGray
    }
    Write-Host ''
    Write-Host '  Enter / B / Esc  = return to menu  (activity keeps running)' -ForegroundColor Yellow
    Write-Host '  [3] Stop         = kill activity early' -ForegroundColor DarkGray
    Write-Host '  Wait here        = auto-returns when the timer finishes' -ForegroundColor DarkGray
    Write-Host ''
    try {
      $ok = Wait-ActivityProcessExit -ProcessId ([int]$record.Pid) -TimeoutSeconds $durationSeconds `
        -EndsAt $endAt -ShowCountdown -AllowDetach
      Write-Host ''
      if ($ok -eq 'detach') {
        Write-Ok 'Back to menu — activity keeps running (live countdown window + timer).'
        Write-Host '  Status shows on the menu. [3] Stop ends it early.' -ForegroundColor DarkGray
        Start-Sleep -Milliseconds 600
      } elseif ($ok -eq $true) {
        # Mark complete only after a full timed run (matches queue + timer-helper behavior).
        if ($QuestId) {
          [void](Add-LocalCompletedQuest -QuestId $QuestId -Name $QuestName -App $QuestApp -Source 'run-complete')
          Write-Ok 'Run finished. Check progress and claim in Discord; this quest is hidden locally.'
        } else {
          Write-Ok 'Done.'
        }
        # Drop Games\<Game>\ after a full successful run (timer helper also does this; safe no-op if gone).
        [void](Remove-GameActivityFiles -GameName $record.Game -FullPath $record.FullPath -GameRoot $record.GameRoot)
        Start-Sleep -Milliseconds 800
      } else {
        # Stopped early (window closed / forced) — kill the background timer so it
        # doesn't wake up later and mark this quest complete.
        Stop-ActivityTimers
        Write-Warn2 'Stopped early — quest was NOT marked complete locally.'
        Start-Sleep -Milliseconds 800
      }
    } catch {
      Write-Host ''
      # If something unexpected interrupted waiting, do NOT kill the activity.
      Write-Warn2 'Returned early (activity still running). Use [3] Stop if you want to end it.'
      Start-Sleep -Milliseconds 600
    }
  } else {
    if ($QuestId) {
      Write-Host '  Note  : open-ended run — mark complete manually from [1] when finished' -ForegroundColor DarkGray
    }
    Write-Host ''
    Write-Host '  Enter / B  = return to menu  (activity keeps running)' -ForegroundColor Yellow
    Write-Host '  [3] Stop   = end activity' -ForegroundColor DarkGray
    Write-Host ''
    try {
      $ok = Wait-ActivityProcessExit -ProcessId ([int]$record.Pid) -ShowCountdown -AllowDetach
      if ($ok -eq 'detach') {
        Write-Ok 'Back to menu — activity keeps running.'
      }
    } catch {}
    Start-Sleep -Milliseconds 500
  }
  Write-Host ''
  return 'done'
}

function Show-PlayableQuestSummary {
  param([object[]]$Quests)
  Format-PlayableQuestSummary -Quests $Quests | ForEach-Object { Write-Host $_ }
}

function Format-PlayableQuestSummary {
  <#
    Same layout as Show-PlayableQuestSummary but returns an array of strings
    (for embedding in a menu Title via Select-FromMenuOptions).
  #>
  param([object[]]$Quests)
  $lines = @()
  $i = 1
  foreach ($q in $Quests) {
    $left = if ($q.Target -gt 0) {
      Format-SecondsShort ([Math]::Max(0, [int]$q.Target - [int]$q.Progress))
    } else { '?' }
    $badge = if ($q.Status -eq 'enrolled') { 'ENROLLED' } else { ([string]$q.Status).ToUpperInvariant() }
    $lines += ("  [{0,2}] {1}  [{2}]  need ~{3}  ({4})" -f $i, $q.Name, $q.App, $left, $badge)
    $i++
  }
  return $lines
}

function Show-QueueActivityStatus {
  param(
    [Parameter(Mandatory)][object]$Quest,
    [Parameter(Mandatory)][int]$Index,
    [Parameter(Mandatory)][int]$Total,
    [Parameter(Mandatory)][object]$Record,
    [Parameter(Mandatory)][datetime]$EndsAt
  )

  Clear-UiScreen
  Write-Host 'Quest queue' -ForegroundColor Magenta
  Write-Host ("  [{0}/{1}] {2}" -f $Index, $Total, $Quest.Name) -ForegroundColor Green
  Write-Host ("  Game  : {0}" -f $Record.Game)
  Write-Host ("  Ends  : {0}" -f $EndsAt.ToLocalTime().ToString('HH:mm:ss'))
  Write-Host ''
  Write-Host '  S skip  |  Q / Esc / Left / B exit queue  |  activity window buttons' -ForegroundColor DarkGray
  Write-Host ''
}

function Confirm-MenuAction {
  <#
    Consistent confirm/cancel picker used in place of Y/n typed prompts.
    Renders an optional summary (string array) above the title, then a
    two-option menu: Confirm / Cancel. Returns $true for confirm, $false
    for cancel (including Left/B/Esc). Matches the app-wide arrow-key navigation
    pattern (Up/Down or W/S, Enter, Left/B/Esc back).
  #>
  param(
    [string]$Title,
    [string[]]$Summary = @(),
    [string]$ConfirmLabel = 'Confirm',
    [string]$CancelLabel = 'Cancel',
    [ConsoleColor]$ConfirmColor = 'Green',
    [ConsoleColor]$CancelColor = 'DarkGray'
  )

  # Build a multi-line title: summary lines first, blank line, then the title.
  $titleLines = @()
  foreach ($s in $Summary) { $titleLines += $s }
  if ($titleLines.Count -gt 0) { $titleLines += '' }
  $titleLines += $Title
  $title = $titleLines -join "`n"

  $options = @(
    [pscustomobject]@{ Key = '1'; Label = $ConfirmLabel; Color = $ConfirmColor; Enabled = $true; Value = 'confirm' }
    [pscustomobject]@{ Key = '0'; Label = $CancelLabel; Color = $CancelColor; Enabled = $true; Value = 'cancel' }
  )

  $choice = Select-FromMenuOptions -Options $options -Title $title `
    -Footer 'Up/Down or W/S  |  Enter select  |  Left / B / Esc cancel' -AllowBack

  return ($null -ne $choice -and $choice -eq 'confirm')
}

function Select-QuestQueueSubset {
  param([object[]]$Playable)

  Write-Host ''
  Write-Info 'Enter quest numbers to queue (comma-separated), e.g. 1,3 or 1-3'
  Write-Host '  all / *     = every remaining play quest' -ForegroundColor DarkGray
  Write-Host ('  {0}      = back' -f (Get-BackHint)) -ForegroundColor DarkGray
  $raw = Read-UserText -Prompt 'Queue' -AllowBack
  if ((Test-UserBackedOut $raw) -or [string]$raw -eq '0') { return $null }
  if ([string]::IsNullOrWhiteSpace([string]$raw)) { return $null }

  $raw = [string]$raw
  if ($raw -match '^(all|\*)$') {
    return @($Playable)
  }

  $indexes = [System.Collections.Generic.List[int]]::new()
  foreach ($part in ($raw -split '[, ]+' | Where-Object { $_ })) {
    if ($part -match '^\d+-\d+$') {
      $a, $b = $part.Split('-') | ForEach-Object { [int]$_ }
      if ($a -gt $b) { $tmp = $a; $a = $b; $b = $tmp }
      for ($n = $a; $n -le $b; $n++) {
        if ($n -ge 1 -and $n -le $Playable.Count -and -not $indexes.Contains($n)) {
          $indexes.Add($n)
        }
      }
    } elseif ($part -match '^\d+$') {
      $n = [int]$part
      if ($n -ge 1 -and $n -le $Playable.Count -and -not $indexes.Contains($n)) {
        $indexes.Add($n)
      }
    }
  }

  if ($indexes.Count -eq 0) {
    Write-Warn2 'No valid quest numbers selected.'
    return $null
  }

  return @($indexes | Sort-Object | ForEach-Object { $Playable[$_ - 1] })
}

function Invoke-QuestPlayQueue {
  param(
    [Parameter(Mandatory)][object[]]$Queue,
    [int]$MinGapSeconds = 30,
    [int]$MaxGapSeconds = 60,
    [int]$MinGapFloorSeconds = 15
  )

  if ($Queue.Count -eq 0) {
    Write-Warn2 'Queue is empty.'
    return
  }

  # Queue starts a sequence of activities; refuse if something is already live.
  if (Write-ActivityBusyMessage) {
    Write-Info 'Finish or stop the current activity before starting a quest queue.'
    Wait-ForUserContinue
    return
  }

  if ($MinGapSeconds -lt 0) { $MinGapSeconds = 0 }
  if ($MaxGapSeconds -lt $MinGapSeconds) { $MaxGapSeconds = $MinGapSeconds }

  # Clear any stale queue signals from a previous run
  Clear-QueueSignals

  Write-Host ''
  Write-Ok ("Queue: {0} PLAY quest(s)" -f $Queue.Count)
  Write-Info ("Between quests: random gap {0} - {1}" -f (Format-SecondsShort $MinGapSeconds), (Format-SecondsShort $MaxGapSeconds))
  Write-Info 'Each quest runs for its remaining time plus 30 seconds. The next starts automatically.'
  Write-Info 'You can minimize this console; keep it open until the queue finishes.'
  Write-Host '  Controls during a quest: S = skip quest  |  Q / Esc / Left / B = exit queue' -ForegroundColor DarkGray
  Write-Host '  Or use the Skip / Exit buttons in the activity window.' -ForegroundColor DarkGray
  Write-Host ''

  $queueStopped = $false
  $i = 0
  foreach ($q in $Queue) {
    if ($queueStopped) { break }
    $i++
    # Skip if already completed locally since queue was built
    if (Test-IsLocallyCompletedQuest -QuestId ([string]$q.Id)) {
      Write-Info ("[{0}/{1}] Skip (already complete): {2}" -f $i, $Queue.Count, $q.Name)
      continue
    }

    # Clear per-quest signals before starting
    Clear-QueueSignals

    try {
    $plan = Get-QuestDurationWithJitter -TargetSeconds ([int]$q.Target) -ProgressSeconds ([int]$q.Progress)

    Clear-UiScreen
    Write-Host 'Quest queue' -ForegroundColor Magenta
    Write-Host ("  [{0}/{1}] {2}" -f $i, $Queue.Count, $q.Name) -ForegroundColor Green
    Write-Host ("  Game  : {0}" -f $q.App)
    Write-Host ("  Run   : {0}" -f $plan.DurationText)
    Write-Host '  Starting...' -ForegroundColor DarkGray

    $record = $null
    try {
      $record = Start-GameActivitySilent -GameQuery $q.App -DurationSeconds $plan.TotalSeconds `
        -QuestId ([string]$q.Id) -QuestName ([string]$q.Name) -QuestApp ([string]$q.App) -IsQueue
    } catch {
      Write-Err2 "Failed to start: $_"
      continue
    }

    if (-not $record) {
      Write-Warn2 'Start failed — next quest in 10s.'
      Start-Sleep -Seconds 10
      continue
    }

    $endAt = $null
    try { $endAt = [DateTime]::Parse($record.EndsAt) } catch {}
    if (-not $endAt) { $endAt = (Get-Date).AddSeconds($plan.TotalSeconds) }
    Show-QueueActivityStatus -Quest $q -Index $i -Total $Queue.Count -Record $record -EndsAt $endAt

    $result = $null
    try {
      $result = Wait-ActivityProcessExit -ProcessId ([int]$record.Pid) `
        -TimeoutSeconds ([int]$plan.TotalSeconds) -EndsAt $endAt -ShowCountdown -AllowQueueControl
    } catch {
      Write-Err2 "Wait failed: $_"
      $result = $false
    }

    if ($result -is [string] -and $result -eq 'stop') {
      # Exit queue: stop activity, do NOT mark complete, exit entirely
      Stop-ActivityProcesses -Quiet
      Clear-QueueSignals
      Write-Host ''
      Write-Warn2 "Queue stopped: $($q.Name) (not marked complete)"
      $queueStopped = $true
      break
    }

    if ($result -is [string] -and $result -eq 'skip') {
      # Skip quest: stop activity, do NOT mark complete, advance to next
      Stop-ActivityProcesses -Quiet
      Clear-QueueSignals
      # Give the HTA/process a moment to fully die so it can't write a stale
      # skip.flag after our clear (race that zeroed the gap). Then re-clear.
      Start-Sleep -Milliseconds 600
      Clear-QueueSignals
      Write-Host ''
      Write-Warn2 "Skipped: $($q.Name) (not marked complete)"
      # Continue to gap + next quest
    } elseif ($result -eq $true) {
      # CRITICAL: kill the background timer helper BEFORE touching quests.completed.json.
      # The timer fires at ~the same moment the HTA closes, and both the timer helper
      # and Add-LocalCompletedQuest write to the same file. The timer helper has its own
      # try/catch but Add-LocalCompletedQuest does not — a file-lock collision here
      # throws an unhandled exception that kills the entire queue.
      Stop-ActivityTimers
      Write-Host ''
      Write-Ok "Finished: $($q.Name)"
      try {
        [void](Add-LocalCompletedQuest -QuestId ([string]$q.Id) -Name ([string]$q.Name) -App ([string]$q.App) -Source 'queue-complete')
      } catch {
        Write-Warn2 "Could not mark complete (will retry on next import): $_"
      }
      [void](Remove-GameActivityFiles -GameName $record.Game -FullPath $record.FullPath -GameRoot $record.GameRoot)
    } else {
      # $false — stopped early (window closed / forced), not a queue skip/stop
      # Kill the background timer so it doesn't wake up later and mark this quest complete.
      Stop-ActivityTimers
      Write-Host ''
      Write-Warn2 "Stopped early: $($q.Name) (not marked complete)"
    }

    # Clean up stale activity marker so it doesn't confuse the next quest's start.
    # In the 'stop'/'skip' branches Stop-ActivityProcesses already removed it, but
    # the $true/$false branches leave it behind with a dead PID.
    $marker = Get-MarkerPath
    if (Test-Path $marker) { Remove-Item $marker -Force -ErrorAction SilentlyContinue }
    # Brief settle so the just-exited host process fully releases file handles
    # before the next quest tries to copy a binary into the same Games\<Game>\ dir.
    Start-Sleep -Milliseconds 500
    Clear-QueueSignals

    # Gap between quests (skip if this was the last quest or queue was stopped)
    if (-not $queueStopped -and $i -lt $Queue.Count) {
      $gap = Get-Random -Minimum $MinGapSeconds -Maximum ($MaxGapSeconds + 1)
      $resumeAt = (Get-Date).AddSeconds($gap)
      Write-Host ''
      Write-Host ("  Next in {0} (at {1})" -f (Format-SecondsShort $gap), $resumeAt.ToString('HH:mm:ss')) -ForegroundColor DarkGray
      Write-Host '  S = skip gap  |  Q / Esc / Left / B = exit queue' -ForegroundColor DarkGray

      # Poll for skip/stop signals during the gap too.
      # A minimum floor (MinGapFloorSeconds) is enforced: during the floor,
      # stale 'skip' signals from the just-killed HTA are ignored so the gap
      # can't be zeroed by a race. 'stop' still exits immediately. Keyboard
      # 'S' is also ignored during the floor (the user must wait the floor out
      # or stop the queue entirely).
      $gapEnd = (Get-Date).AddSeconds($gap)
      $floorEnd = (Get-Date).AddSeconds([Math]::Min($MinGapFloorSeconds, $gap))
      $gapStopped = $false
      while ((Get-Date) -lt $gapEnd) {
        $inFloor = (Get-Date) -lt $floorEnd
        # Check signal files (from HTA buttons — though activity window is gone, stale signals)
        $sig = Get-QueueSignal
        if ($sig -eq 'stop') { $gapStopped = $true; break }
        if ($sig -eq 'skip') {
          Clear-QueueSignals
          if (-not $inFloor) { break }  # honor skip only after the floor
        }

        # Keyboard controls
        try {
          if ([Console]::KeyAvailable) {
            $key = [Console]::ReadKey($true)
            $ch = $key.KeyChar
            if ($ch -eq 's' -or $ch -eq 'S') {
              try { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) } } catch {}
              if (-not $inFloor) { break }  # skip gap, proceed to next quest
            }
            if ($ch -eq 'q' -or $ch -eq 'Q' -or $key.Key -eq 'Escape' -or $key.Key -eq 'Backspace' -or
                $key.Key -eq 'LeftArrow' -or
                $ch -eq 'b' -or $ch -eq 'B') {
              try { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) } } catch {}
              $gapStopped = $true
              break
            }
          }
        } catch {}

        $left = [int][Math]::Ceiling(($gapEnd - (Get-Date)).TotalSeconds)
        if ($left -lt 0) { break }
        Write-Host ("  Gap: {0,-10}   " -f (Format-SecondsShort $left)) -NoNewline
        Write-Host "`r" -NoNewline
        Start-Sleep -Seconds ([Math]::Min(5, [Math]::Max(1, $left)))
      }
      Write-Host ''
      Clear-QueueSignals
      if ($gapStopped) {
        Write-Host ''
        Write-Warn2 'Queue stopped during gap.'
        $queueStopped = $true
        break
      }
    }
    } catch {
      # Catch any unexpected exception so the queue continues to the next quest
      # instead of silently dying and dropping back to the main menu.
      Write-Err2 "Quest error (continuing to next): $_"
      try { Stop-ActivityTimers } catch {}
      try { Stop-ActivityProcesses -Quiet } catch {}
      try { Clear-QueueSignals } catch {}
      Start-Sleep -Seconds 3
    }
  }

  Clear-QueueSignals
  Clear-UiScreen
  Write-Host 'Queue finished' -ForegroundColor Magenta
  Write-Host ''
  if ($queueStopped) {
    Write-Warn2 'Queue was stopped early. Skipped quests were NOT marked complete.'
  } else {
    Write-Ok 'All selected quests processed.'
  }
  Write-Host '  Claim rewards in Discord if ready.' -ForegroundColor Gray
  Write-Host '  Re-import Your_Quests.json (menu [7]) when you want Discord truth again.' -ForegroundColor Gray
  Write-Host ''
}

function Select-PlayableQuestsMulti {
  <#
    Multi-select quest list.
    Space = toggle, A = all, N = none, Enter = continue with selection, B / Esc = cancel.
    Returns selected quest objects, or $null if cancelled. Empty array means no selection + cancel.
  #>
  param(
    [Parameter(Mandatory)][object[]]$Playable,
    [string]$Header = 'Select quests'
  )

  if ($Playable.Count -eq 0) { return $null }

  $checked = New-Object bool[] $Playable.Count
  $idx = 0
  $prevCursor = $true
  try { $prevCursor = [Console]::CursorVisible; [Console]::CursorVisible = $false } catch {}

  function Write-MultiLine {
    param([int]$Y, [string]$Text, [ConsoleColor]$Fg = [ConsoleColor]::Gray, [ConsoleColor]$Bg = [ConsoleColor]::Black)
    $width = 80
    try { $width = [Math]::Max(40, [Console]::WindowWidth - 1) } catch {}
    if ($Text.Length -gt $width) { $Text = $Text.Substring(0, $width) }
    $pad = $Text.PadRight($width)
    try {
      [Console]::SetCursorPosition(0, $Y)
      [Console]::ForegroundColor = $Fg
      [Console]::BackgroundColor = $Bg
      [Console]::Write($pad)
      [Console]::ResetColor()
    } catch {
      Write-Host $Text -ForegroundColor $Fg
    }
  }

  try {
    while ($true) {
      $selectedCount = 0
      for ($i = 0; $i -lt $checked.Count; $i++) { if ($checked[$i]) { $selectedCount++ } }

      Clear-Host
      $y = 0
      Write-MultiLine -Y $y -Text 'Start quest game' -Fg Magenta; $y++
      Write-MultiLine -Y $y -Text '' ; $y++
      Write-MultiLine -Y $y -Text $Header -Fg Cyan; $y++
      Write-MultiLine -Y $y -Text ('Selected: {0} of {1}' -f $selectedCount, $Playable.Count) -Fg Gray; $y++
      Write-MultiLine -Y $y -Text '' ; $y++

      for ($i = 0; $i -lt $Playable.Count; $i++) {
        $q = $Playable[$i]
        $left = if ($q.Target -gt 0) {
          Format-SecondsShort ([Math]::Max(0, [int]$q.Target - [int]$q.Progress))
        } else { '?' }
        $badge = if ($q.Status -eq 'enrolled') { 'ENROLLED' } else { ([string]$q.Status).ToUpperInvariant() }
        $box = if ($checked[$i]) { '[x]' } else { '[ ]' }
        $cursor = if ($i -eq $idx) { '>' } else { ' ' }
        $line = (" {0} {1} {2}  [{3}]  need ~{4}  ({5})" -f $cursor, $box, $q.Name, $q.App, $left, $badge)
        if ($i -eq $idx) {
          Write-MultiLine -Y $y -Text $line -Fg Black -Bg Cyan
        } else {
          Write-MultiLine -Y $y -Text $line -Fg Gray
        }
        $y++
      }

      Write-MultiLine -Y $y -Text '' ; $y++
      Write-MultiLine -Y $y -Text 'Space toggle  |  A all  |  N none  |  Enter continue  |  Left / B / Esc back' -Fg DarkGray

      $key = [Console]::ReadKey($true)
      switch ($key.Key) {
        'UpArrow'   { $idx = ($idx - 1 + $Playable.Count) % $Playable.Count }
        'DownArrow' { $idx = ($idx + 1) % $Playable.Count }
        'LeftArrow' { return $null }
        'RightArrow'{ $idx = ($idx + 1) % $Playable.Count }
        'Spacebar'  { $checked[$idx] = -not $checked[$idx] }
        'Enter' {
          $picked = @()
          for ($i = 0; $i -lt $Playable.Count; $i++) {
            if ($checked[$i]) { $picked += $Playable[$i] }
          }
          if ($picked.Count -eq 0) {
            # Enter on empty selection: select current row and continue (one-quest convenience)
            $picked = @($Playable[$idx])
          }
          return $picked
        }
        'Escape' { return $null }
        'Backspace' { return $null }
        default {
          $ch = $key.KeyChar
          if ($ch -eq 'w' -or $ch -eq 'W') { $idx = ($idx - 1 + $Playable.Count) % $Playable.Count }
          elseif ($ch -eq 's' -or $ch -eq 'S') { $idx = ($idx + 1) % $Playable.Count }
          elseif ($ch -eq 'a' -or $ch -eq 'A') {
            for ($i = 0; $i -lt $checked.Count; $i++) { $checked[$i] = $true }
          }
          elseif ($ch -eq 'n' -or $ch -eq 'N') {
            for ($i = 0; $i -lt $checked.Count; $i++) { $checked[$i] = $false }
          }
          elseif ($ch -eq 'b' -or $ch -eq 'B' -or $ch -eq 'q' -or $ch -eq 'Q' -or $ch -eq '0') {
            return $null
          }
          elseif ($ch -eq ' ') {
            $checked[$idx] = -not $checked[$idx]
          }
        }
      }
    }
  } finally {
    try { [Console]::CursorVisible = $prevCursor } catch {}
    try { [Console]::ResetColor() } catch {}
    try {
      while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) }
    } catch {}
  }
}

function Invoke-QuestPlayPicker {
  param([string]$Path)

  $playable = @(Get-PlayableQuestRows -Path $Path)
  if ($playable.Count -eq 0) {
    Write-Host ''
    Write-Warn2 'No enrolled PLAY_ON_DESKTOP quests ready to start.'
    Write-Info 'Only quests you have accepted in Discord (ENROLLED) can be started here.'
    Write-Info 'Available but not accepted → accept in Discord Quests, then re-export (menu [6]).'
    Write-Info 'Use menu [2] to browse all desktop quests, or [4] for free activity.'
    Wait-ForUserContinue
    return
  }

  $localCount = @(Get-LocalCompletedQuestIds).Count
  $header = 'Select one or more quests'
  if ($localCount -gt 0) {
    $header += ("  (hiding {0} locally marked complete)" -f $localCount)
  }
  if (Test-ActivityRunning) {
    $busy = Get-ActiveActivityInfo
    $header += ("  | BUSY: {0}" -f $busy.Game)
  }

  # Step 1: pick which quests (always shows the list, even if only one remains)
  $selected = Select-PlayableQuestsMulti -Playable $playable -Header $header
  if ($null -eq $selected -or $selected.Count -eq 0) {
    # B/Esc from checklist — straight back to main menu
    return
  }

  # Step 2: choose what to do with the selection
  $selSummary = New-Object System.Collections.Generic.List[string]
  $selSummary.Add('Selected quests') | Out-Null
  $selSummary.Add('') | Out-Null
  $si = 1
  foreach ($q in $selected) {
    $left = if ($q.Target -gt 0) {
      Format-SecondsShort ([Math]::Max(0, [int]$q.Target - [int]$q.Progress))
    } else { '?' }
    $selSummary.Add(('  {0}. {1}  [{2}]  ~{3}' -f $si, $q.Name, $q.App, $left)) | Out-Null
    $si++
  }
  $selSummary.Add('') | Out-Null
  if (Test-ActivityRunning) {
    $busy = Get-ActiveActivityInfo
    $selSummary.Add(('Activity running: {0} — start is blocked until it ends or you stop it.' -f $busy.StatusLine)) | Out-Null
    $selSummary.Add('') | Out-Null
  }
  $selSummary.Add('What do you want to do?') | Out-Null
  $actionTitle = $selSummary -join [Environment]::NewLine

  $activityBusy = Test-ActivityRunning
  $startLabel = if ($selected.Count -eq 1) {
    if ($activityBusy) { 'Start this quest  (blocked — activity already running)' } else { 'Start this quest' }
  } else {
    if ($activityBusy) {
      "Start selected ({0}) as queue  (blocked — activity already running)" -f $selected.Count
    } else {
      "Start selected ({0}) automatically — 30-60 sec gaps" -f $selected.Count
    }
  }
  $markLabel = if ($selected.Count -eq 1) {
    'Hide this quest from list'
  } else {
    "Hide selected ({0}) from list" -f $selected.Count
  }

  $actionOptions = @(
    [pscustomobject]@{ Key = '1'; Label = $startLabel; Color = $(if ($activityBusy) { 'DarkGray' } else { 'Green' }); Enabled = (-not $activityBusy); Value = 'start' }
    [pscustomobject]@{ Key = '2'; Label = $markLabel; Color = 'Yellow'; Enabled = $true; Value = 'mark' }
    [pscustomobject]@{ Key = '0'; Label = 'Back to selection'; Color = 'DarkGray'; Enabled = $true; Value = 'back' }
  )

  $action = Select-FromMenuOptions -Options $actionOptions -Title $actionTitle `
    -Footer 'Up/Down or W/S  |  Enter select  |  Left / B / Esc back' -AllowBack

  if ($null -eq $action -or $action -eq 'back') {
    # Return to selection rather than main menu — re-enter picker
    Invoke-QuestPlayPicker -Path $Path
    return
  }

  if ($action -eq 'mark') {
    $summary = @('Hide from [1] locally (does not claim on Discord):', '') + (Format-PlayableQuestSummary -Quests $selected)
    $confirm = Confirm-MenuAction -Title 'Mark completed' -Summary $summary `
      -ConfirmLabel 'Mark completed' -CancelLabel 'Cancel' -ConfirmColor 'Yellow'
    if (-not $confirm) {
      Write-Info 'Cancelled — nothing was hidden.'
      return
    }
    $n = 0
    foreach ($q in $selected) {
      if (Add-LocalCompletedQuest -QuestId ([string]$q.Id) -Name ([string]$q.Name) -App ([string]$q.App) -Source 'manual-mark') {
        $n++
      }
    }
    Write-Ok ("Hidden {0} quest(s)." -f $n)
    return
  }

  # action == start
  if (Write-ActivityBusyMessage) {
    Write-Info 'Finish or stop the current activity before starting a quest.'
    Wait-ForUserContinue
    return
  }

  if ($selected.Count -eq 1) {
    $chosen = $selected[0]
    $plan = Get-QuestDurationWithJitter -TargetSeconds ([int]$chosen.Target) -ProgressSeconds ([int]$chosen.Progress)
    $durText = $plan.DurationText

    Clear-UiScreen
    Write-Host 'Start quest' -ForegroundColor Magenta
    Write-Host ''
    Write-Host ("  Quest : {0}" -f $chosen.Name)
    Write-Host ("  Game  : {0}" -f $chosen.App)
    Write-Host ("  Time  : {0}  (+random buffer already applied)" -f $durText)
    Write-Host ''
    # Quest duration is automatic; custom durations remain available in free activity / CLI.

    Invoke-GameActivityFlow -GameQuery $chosen.App -DurationText $durText -FromMenu `
      -QuestId ([string]$chosen.Id) -QuestName ([string]$chosen.Name) -QuestApp ([string]$chosen.App)
    return
  }

  $summary = @(("  {0} quests, automatic starts with 30-60 second gaps" -f $selected.Count), '') + (Format-PlayableQuestSummary -Quests $selected)
  $confirm = Confirm-MenuAction -Title 'Start queue' -Summary $summary `
    -ConfirmLabel 'Start queue' -CancelLabel 'Cancel' -ConfirmColor 'Green'
  if (-not $confirm) {
    Write-Info 'Cancelled.'
    return
  }
  Invoke-QuestPlayQueue -Queue $selected -MinGapSeconds 30 -MaxGapSeconds 60
}

function Show-QuestsHelp {
  Write-Host ''
  Write-Info 'Update Your_Quests.json — copy the response from Discord DevTools:'
  Write-Host ''
  Write-Host '  1. Open Discord desktop, press Ctrl+Shift+I -> Network tab' -ForegroundColor DarkGray
  Write-Host '  2. In the filter box, type:  quests/@me' -ForegroundColor DarkGray
  Write-Host '  3. Click the Quests tab in Discord (or refresh) until the request appears' -ForegroundColor DarkGray
  Write-Host '  4. Click the request -> Response tab -> copy all the JSON' -ForegroundColor DarkGray
  Write-Host '     (the JSON starts with {"quests":[...})' -ForegroundColor DarkGray
  Write-Host "  5. Either paste into: $QuestsFile" -ForegroundColor DarkGray
  Write-Host '     or use menu [7] Import from clipboard (recommended)' -ForegroundColor DarkGray
  Write-Host ''
  Write-Host '  This is passive — you are reading a request Discord already made.' -ForegroundColor DarkGray
  Write-Host '  No token handling, no API calls from your side.' -ForegroundColor DarkGray
  Write-Host ''
  Write-Host "Quests file: $QuestsFile" -ForegroundColor Cyan
  if (Test-QuestsExportReady -Path $QuestsFile) {
    $fi = Get-Item $QuestsFile
    Write-Ok ("Ready ({0:N0} KB, updated {1})" -f ($fi.Length / 1KB), $fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm'))
  } elseif (Test-Path -LiteralPath $QuestsFile) {
    Write-Warn2 'No quests imported yet — follow the steps above, then choose Import.'
  } else {
    Write-Warn2 'Your_Quests.json not found yet (will be created on import).'
  }
  Write-Host ''

  $actionOptions = @(
    [pscustomobject]@{ Key = '1'; Label = 'Import from clipboard now'; Color = 'Green'; Enabled = $true; Value = 'import' }
    [pscustomobject]@{ Key = '2'; Label = 'Open folder in Explorer'; Color = 'Cyan'; Enabled = $true; Value = 'open' }
    [pscustomobject]@{ Key = '0'; Label = 'Back'; Color = 'DarkGray'; Enabled = $true; Value = 'back' }
  )
  $action = Select-FromMenuOptions -Options $actionOptions -Title 'What do you want to do?' `
    -Footer 'Up/Down or W/S  |  Enter select  |  Left / B / Esc back' -AllowBack

  if ($null -eq $action -or $action -eq 'back') { return }
  if ($action -eq 'import') {
    Write-Host ''
    $ok = Import-QuestsFromClipboard
    if ($ok) {
      Write-Host ''
      Write-Info 'Quest list refreshed. Use menu [1] to start quest games, or [2] to browse.'
    }
    Wait-ForUserContinue
  } elseif ($action -eq 'open') {
    Start-Process explorer.exe $scriptBase
  }
}

function Show-Credits {
  <#
    Clean credits sub-menu: brand banner + short note + arrow-key link picker.
    Same navigation pattern as the main menu (↑/↓, Enter, B / Esc).
  #>
  $links = @(
    [pscustomobject]@{
      Key   = '1'
      Label = 'DysektAI  —  GitHub'
      Color = 'Green'
      Url   = 'https://github.com/DysektAI'
    }
    [pscustomobject]@{
      Key   = '2'
      Label = 'DysektAI  —  Website'
      Color = 'Cyan'
      Url   = 'https://DysektAI.com/'
    }
    [pscustomobject]@{
      Key   = '3'
      Label = 'Err0rCZE  —  GitHub'
      Color = 'Yellow'
      Url   = 'https://github.com/ErrorCZE'
    }
    [pscustomobject]@{
      Key   = '4'
      Label = 'Err0rCZE  —  TarkovBot.eu'
      Color = 'Yellow'
      Url   = 'https://tarkovbot.eu/'
    }
  )

  $selected = 0
  while ($true) {
    $titleScript = {
      $banner = @(Get-MenuTitleBannerLines)
      @(
        $banner[0]
        $banner[1]
        $banner[2]
        $banner[3]
        $banner[4]
        ''
        '  Credits'
        ''
        '  Built by DysektAI'
        '  Special thanks to Err0rCZE for sharing the details that made this possible.'
        '  Offline PLAY-quest helper — no Discord token stored.'
        ''
        '  Open a link'
        ''
      ) -join [Environment]::NewLine
    }

    $options = @(
      foreach ($i in 0..($links.Count - 1)) {
        $L = $links[$i]
        [pscustomobject]@{
          Key     = $L.Key
          Label   = $L.Label
          Color   = $L.Color
          Enabled = $true
          Value   = [string]$i
        }
      }
      [pscustomobject]@{
        Key     = '0'
        Label   = 'Back to main menu'
        Color   = 'DarkGray'
        Enabled = $true
        Value   = 'back'
      }
    )

    $choice = Select-FromMenuOptions -Options $options -TitleScript $titleScript `
      -Footer 'Up/Down or W/S  |  Enter open  |  Left / B / Esc back' `
      -SelectedIndex $selected -AllowBack

    if ($null -eq $choice -or $choice -eq 'back') {
      return
    }

    $idx = 0
    if (-not [int]::TryParse([string]$choice, [ref]$idx)) { continue }
    if ($idx -lt 0 -or $idx -ge $links.Count) { continue }
    $selected = $idx

    $url = [string]$links[$idx].Url
    try {
      Start-Process $url
      Write-Host ''
      Write-Ok ("Opened  {0}" -f $url)
    } catch {
      Write-Err2 "Could not open link: $_"
    }
    Start-Sleep -Milliseconds 700
  }
}

function Invoke-InteractiveMenu {
  $selected = 0

  if (-not (Test-QuestsExportReady -Path $QuestsFile)) {
    Clear-UiScreen
    Write-Info 'Welcome! Import your quests to get started.'
    Show-QuestsHelp
  }

  while ($true) {
    $titleScript = {
      $a = Get-ActiveActivityInfo
      $statusLine = if ($a.Running) { $a.StatusLine } else { 'No activity running' }

      # Prefer a short leaf name so default console widths (~80-120) don't clip status.
      $questLeaf = try { [IO.Path]::GetFileName($QuestsFile) } catch { 'Your_Quests.json' }
      if ([string]::IsNullOrWhiteSpace($questLeaf)) { $questLeaf = 'Your_Quests.json' }

      $questNote = ''
      if (Test-QuestsExportReady -Path $QuestsFile) {
        $age = (Get-Date) - (Get-Item $QuestsFile).LastWriteTime
        $questNote = ("updated {0:N0} min ago" -f $age.TotalMinutes)
      } elseif (Test-Path -LiteralPath $QuestsFile) {
        $questNote = 'empty placeholder — import Discord export (menu [6] or [7])'
      } else {
        $questNote = 'missing — import from Discord Network export'
      }

      # Keep the full path available, but on its own line so long paths wrap cleanly.
      $questMain = "  Quests: $questLeaf  ($questNote)"
      $questPath = "  Path:   $QuestsFile"

      # Centered brand block; credit markers paint as Ctrl+click hyperlinks.
      $banner = @(Get-MenuTitleBannerLines)
      @(
        $banner[0],
        $banner[1],
        $banner[2],
        $banner[3],
        $banner[4],
        '',
        "  Status: $statusLine",
        $questMain,
        ''
      ) -join [Environment]::NewLine
    }

    # Rebuild options every frame so [3] remaining time matches Status
    $optionsScript = {
      $a = Get-ActiveActivityInfo
      $stopLabel = if ($a.Running) {
        if ($null -ne $a.Remaining) {
          "Stop current activity  (left $(Format-SecondsShort $a.Remaining))"
        } else {
          'Stop current activity'
        }
      } else {
        'Stop current activity  (No active activity running)'
      }
      $freeLabel = if ($a.Running) {
        'Free game activity (blocked — activity already running)'
      } else {
        'Free game activity (misc / any game)'
      }
      @(
        [pscustomobject]@{ Key = '1'; Label = 'Choose quests and start'; Color = 'Green'; Enabled = $true; Value = '1' }
        [pscustomobject]@{ Key = '3'; Label = $stopLabel; Color = 'Yellow'; Enabled = [bool]$a.Running; Value = '3' }
        [pscustomobject]@{ Key = '6'; Label = 'Import / refresh quests'; Color = 'Green'; Enabled = $true; Value = '6' }
        [pscustomobject]@{ Key = '9'; Label = 'More options'; Color = 'White'; Enabled = $true; Value = 'more' }
        [pscustomobject]@{ Key = '0'; Label = 'Exit'; Color = 'DarkGray'; Enabled = $true; Value = '0' }
      )
    }

    $options = & $optionsScript
    if ($selected -ge $options.Count) { $selected = 0 }
    if ($options[$selected].Enabled -eq $false) {
      for ($i = 0; $i -lt $options.Count; $i++) {
        if ($options[$i].Enabled -ne $false) { $selected = $i; break }
      }
    }

    # Soft refresh every 1s: status + [3] countdown, no full-screen clear/flicker
    $choice = Select-FromMenuOptions -Options $options -OptionsScript $optionsScript -TitleScript $titleScript `
      -Footer 'Up/Down or W/S move  |  Enter select  |  number keys still work' `
      -SelectedIndex $selected -AllowBack:$false -RefreshMs 1000

    if ($null -eq $choice) { continue }
    if ($choice -eq 'more') {
      $moreOptions = @(
        [pscustomobject]@{ Key = '2'; Label = 'Browse all quests'; Value = '2' }
        [pscustomobject]@{ Key = '4'; Label = 'Custom game activity'; Value = '4'; Enabled = (-not (Test-ActivityRunning)) }
        [pscustomobject]@{ Key = '5'; Label = 'Search games'; Value = '5' }
        [pscustomobject]@{ Key = '7'; Label = 'Quick import copied quests'; Value = '7' }
        [pscustomobject]@{ Key = '8'; Label = 'Open tool folder'; Value = '8' }
        [pscustomobject]@{ Key = '9'; Label = 'Credits'; Value = '9' }
        [pscustomobject]@{ Key = '0'; Label = 'Back'; Value = 'back' }
      )
      $choice = Select-FromMenuOptions -Options $moreOptions -Title 'More options' -AllowBack
      if ($null -eq $choice -or $choice -eq 'back') { continue }
    }

    # Remember index for next draw when possible
    for ($i = 0; $i -lt $options.Count; $i++) {
      if ([string]$options[$i].Value -eq [string]$choice) { $selected = $i; break }
    }

    # Leaving the live menu: restore cursor, clear screen before sub-flows print
    try {
      [Console]::CursorVisible = $true
      [Console]::ResetColor()
      Clear-Host
    } catch {
      Clear-Host
    }

    Write-Host ''
    switch -Regex ([string]$choice) {
      '^1$' {
        # Interactive flow — always returns to the live menu with no second Enter
        try { Invoke-QuestPlayPicker -Path $QuestsFile } catch {
          if ("$_" -notmatch 'Cancelled by user') {
            Write-Err2 $_
            Wait-ForUserContinue
          }
        }
      }
      '^2$' {
        try {
          $script:PlayQuests = $false
          Show-QuestList -Path $QuestsFile | Out-Null
        } catch { Write-Err2 $_ }
        Wait-ForUserContinue
      }
      '^3$' {
        if (-not (Test-ActivityRunning)) {
          Write-Warn2 'No active activity running — nothing to stop.'
          Wait-ForUserContinue
        } else {
          try { Stop-ActivityProcesses } catch { Write-Err2 $_ }
          Wait-ForUserContinue
        }
      }
      '^4$' {
        # Interactive flow — always returns to the live menu with no second Enter
        try {
          $flowResult = Invoke-GameActivityFlow -FromMenu
          # 'cancelled' already exited cleanly; other paths manage their own pauses
          if ($flowResult -eq 'cancelled') { }
        } catch {
          if ("$_" -notmatch 'Cancelled by user') {
            Write-Err2 $_
            Wait-ForUserContinue
          }
        }
      }
      '^5$' {
        try {
          $flowResult = Invoke-GameActivityFlow -SearchOnly -FromMenu
          # Only pause after real search results / notices — not when user hit Esc/B
          if ($flowResult -ne 'cancelled') {
            Wait-ForUserContinue
          }
        } catch {
          if ("$_" -notmatch 'Cancelled by user') {
            Write-Err2 $_
            Wait-ForUserContinue
          }
        }
      }
      '^6$' {
        # Help screen has its own menu (Import/Open folder/Back) — no second "press any key"
        Show-QuestsHelp
      }
      '^7$' {
        # Import quests from clipboard — quick path, no help screen needed
        Write-Host ''
        Write-Info 'Import quests from clipboard:'
        Write-Host '  In Discord: Ctrl+Shift+I -> Network tab -> filter: quests/@me' -ForegroundColor DarkGray
        Write-Host '  Click the request -> Response tab -> copy all JSON' -ForegroundColor DarkGray
        Write-Host '  (the JSON starts with {"quests":[...})' -ForegroundColor DarkGray
        Write-Host '  Reading the quests already copied to your clipboard...' -ForegroundColor DarkGray
        Write-Host ''
        $ok = Import-QuestsFromClipboard
        if ($ok) {
          Write-Host ''
          Write-Info 'Quest list refreshed. Use menu [1] to start quest games, or [2] to browse.'
        }
        Wait-ForUserContinue
      }
      '^8$' {
        Start-Process explorer.exe $scriptBase
      }
      '^9$' {
        # Sub-menu returns itself when user chooses Back / Esc
        Show-Credits
      }
      '^0$' {
        Write-Ok 'Bye.'
        return
      }
    }

    # Always hard-clear leftovers (search results, browse lists) before main menu redraws
    try {
      Clear-Host
      [Console]::SetCursorPosition(0, 0)
      $h = 40
      try { $h = [Math]::Max([Console]::WindowHeight, 30) } catch {}
      for ($cr = 0; $cr -lt $h; $cr++) {
        try {
          [Console]::SetCursorPosition(0, $cr)
          [Console]::Write((' ' * ([Math]::Max(1, [Console]::WindowWidth - 1))))
        } catch {}
      }
      [Console]::SetCursorPosition(0, 0)
    } catch {
      Clear-Host
    }
  }
}

# -------------------- Main --------------------

# Widen the console when possible so menu headers aren't hard-truncated.
Ensure-ConsoleLayout

# Direct CLI modes (skip menu when flags/args were provided)
$useMenu = $Menu -or (
  -not $Stop -and
  -not $ListQuests -and
  -not $ListOnly -and
  -not $NoLaunch -and
  [string]::IsNullOrWhiteSpace($Game) -and
  [string]::IsNullOrWhiteSpace($Duration) -and
  [string]::IsNullOrWhiteSpace($ExeName)
)

if ($useMenu) {
  # Menu draws its own single banner each loop.
  # Start Discord Games.cmd pauses on failure, but closes normally when the user exits.
  Invoke-InteractiveMenu
  return
}

# One banner for CLI / direct commands
Write-Host ''
Write-Host '========================================' -ForegroundColor Magenta
Write-Host '         Discord Games' -ForegroundColor Magenta
Write-Host '========================================' -ForegroundColor Magenta
Write-Host ''

if ($Stop) {
  Stop-ActivityProcesses
  return
}

if ($ListQuests) {
  Show-QuestList -Path $QuestsFile | Out-Null
  return
}

Invoke-GameActivityFlow -GameQuery $Game -PreferredExe $ExeName -DurationText $Duration -SearchOnly:$ListOnly

