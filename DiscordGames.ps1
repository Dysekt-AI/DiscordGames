<#
.SYNOPSIS
  Discord Games — interactive activity + offline quest helper.

.DESCRIPTION
  Single PowerShell script. All paths are relative to this script's folder so the
  project is portable across Windows machines.

  Double-click:  Start Discord Games.cmd  (shipped; works without .ps1 file association)
  Terminal:      pwsh -ExecutionPolicy Bypass -File .\DiscordGames.ps1

  Menu (default with no args):
    [1] Choose PLAY quests and start (single run or automatic queue)
    [2] Custom game activity (any detectable game)
    [3] Stop current activity (listed only while something is running)
    [4] Import / refresh Your_Quests.json from the clipboard
    [5] Open tool folder   [6] Credits   [0] Exit

  CLI:
    -Game / -Duration  start a free activity (prompts for whatever is missing)
    -Stop              stop the running activity

.EXAMPLE
  .\DiscordGames.ps1
  Interactive menu.

.EXAMPLE
  .\DiscordGames.ps1 -Game "Delta Force" -Duration 15m

.EXAMPLE
  .\DiscordGames.ps1 -Stop

.NOTES
  Activity Privacy must be on in Discord.
  Quests: copy the GET quests/@me response from DevTools (Network tab) and import it
  from the menu. No Discord token is read or stored.

  Credits:
    Built by DysektAI  — https://github.com/DysektAI  · https://DysektAI.com/
    Thanks to Err0rCZE — https://github.com/ErrorCZE · https://tarkovbot.eu/
    for sharing the details that made this approach possible.
#>

[CmdletBinding()]
param(
  [string]$Game,
  [string]$Duration,
  [string]$GamesRoot,
  [string]$QuestsFile,
  [switch]$Stop,
  [switch]$Compact
)

$ErrorActionPreference = 'Stop'

#region Paths and state

# Always resolve from the script's own location (portable — never hardcode a user path).
$scriptBase = if (-not [string]::IsNullOrWhiteSpace($PSScriptRoot)) { $PSScriptRoot } else { (Get-Location).Path }
$DataRoot = Join-Path $scriptBase 'data'
$DefaultGamesRoot = [string]::IsNullOrWhiteSpace($GamesRoot)
if ($DefaultGamesRoot) { $GamesRoot = Join-Path $scriptBase 'Games' }
if ([string]::IsNullOrWhiteSpace($QuestsFile)) { $QuestsFile = Join-Path $scriptBase 'Your_Quests.json' }
# Absolute once, so .NET calls and paths saved in active.json agree with the cmdlets.
$GamesRoot = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($GamesRoot)
$QuestsFile = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($QuestsFile)

# Locally finished PLAY quests (the export stays stale until re-imported from Discord).
$QuestsCompletedFile = Join-Path $DataRoot 'quests.completed.json'
# Per-run state: active.json marker, the HTA host, and skip/stop/done flag files.
$RunDir = Join-Path $DataRoot '.run'
# Marks a Games\<Game>\ folder as a stub this tool created. Cleanup and the process scan only
# touch marked folders, so a custom -GamesRoot holding real games is never deleted or killed.
$StubMarker = '.discordgames-stub'

$script:QuestsCache = $null
$script:DetectableApps = $null
$script:DetectableAt = [datetime]::MinValue
$script:DetectableIndex = $null
$script:OrphanCheckAt = [datetime]::MinValue
$script:OrphanBusy = $false
$script:DetectableIndexAt = [datetime]::MinValue
$script:ReadyCache = @{ Stamp = ''; Ready = 0 }
$script:BannerRows = @()

$script:ImportSteps = @(
  '1. Open Discord desktop, press Ctrl+Shift+I -> Network tab'
  '2. In the filter box, type:  quests/@me'
  '3. Click the Quests tab in Discord (or refresh) until the request appears'
  '4. Click the request -> Response tab -> copy all the JSON'
  '   (the JSON starts with {"quests":[...})'
  '5. Back here, choose "Import from clipboard now"'
  ''
  'This is passive: you are reading a request Discord already made.'
  'No token handling, no API calls from your side.'
)

#endregion

#region Console UI

function Write-Info([string]$msg)  { Write-Host $msg -ForegroundColor Cyan }
function Write-Ok([string]$msg)    { Write-Host $msg -ForegroundColor Green }
function Write-Warn2([string]$msg) { Write-Host $msg -ForegroundColor Yellow }
function Write-Err2([string]$msg)  { Write-Host $msg -ForegroundColor Red }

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
  # Prefer a wider console so menu rows aren't truncated. Best-effort only.
  try {
    $minW = 110; $minH = 34
    $ui = $Host.UI.RawUI
    $buf = $ui.BufferSize
    $win = $ui.WindowSize
    $bufW = [Math]::Max([int]$buf.Width, $minW)
    $bufH = [Math]::Max([int]$buf.Height, 300)
    $winW = [Math]::Max([int]$win.Width, [Math]::Min($minW, $bufW))
    $winH = [Math]::Max([int]$win.Height, [Math]::Min($minH, $bufH))
    if ($bufW -ne $buf.Width -or $bufH -ne $buf.Height) {
      $ui.BufferSize = New-Object System.Management.Automation.Host.Size $bufW, $bufH
    }
    if ($winW -ne $win.Width -or $winH -ne $win.Height) {
      $ui.WindowSize = New-Object System.Management.Automation.Host.Size $winW, $winH
    }
  } catch {}
  # Separate so a failed resize (small display, some hosts) can't skip UTF-8 output.
  try { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false) }
  catch { Write-Warn2 "Could not switch the console to UTF-8; some symbols may look wrong. $_" }
}

function Format-ConsoleHyperlink {
  # OSC 8 link (Ctrl+click in Windows Terminal / PowerShell 7 hosts); plain label elsewhere.
  param([Parameter(Mandatory)][string]$Url, [Parameter(Mandatory)][string]$Label)
  if ($env:WT_SESSION -or $PSVersionTable.PSVersion.Major -ge 7) {
    $esc = [char]27
    return ('{0}]8;;{1}{0}\{2}{0}]8;;{0}\' -f $esc, $Url, $Label)
  }
  return $Label
}

function Get-VisibleConsoleTextLength {
  param([string]$Text)
  if ([string]::IsNullOrEmpty($Text)) { return 0 }
  $esc = [regex]::Escape([string][char]27)
  return ([regex]::Replace($Text, $esc + '\]8;;.*?' + $esc + '\\', '')).Length
}

function Write-ConsoleRow {
  # Paint one full-width row at a fixed Y (no Clear-Host, so live refresh doesn't flicker).
  param(
    [int]$Y,
    [string]$Text = '',
    [ConsoleColor]$Fg = [ConsoleColor]::Gray,
    [ConsoleColor]$Bg = [ConsoleColor]::Black
  )
  try {
    $width = [Math]::Max(20, [Console]::WindowWidth - 1)
    $vis = Get-VisibleConsoleTextLength $Text
    # Never cut a row that carries escape sequences (hyperlinks) in half.
    if ($vis -gt $width -and $Text.IndexOf([char]27) -lt 0) { $Text = $Text.Substring(0, $width); $vis = $width }
    [Console]::SetCursorPosition(0, $Y)
    [Console]::ForegroundColor = $Fg
    [Console]::BackgroundColor = $Bg
    [Console]::Write($Text + (' ' * [Math]::Max(0, $width - $vis)))
    [Console]::ResetColor()
  } catch {
    Write-Host $Text -ForegroundColor $Fg
  }
}

function Split-KeyHint {
  # '{Enter} select  |  {Esc} back' -> {Text, Color} segments: keys Cyan, words Gray, '|' DarkGray.
  param([string]$Text)
  foreach ($part in [regex]::Split($Text, '(\{[^}]*\}|\|)')) {
    if ($part -eq '') { continue }
    if ($part -eq '|') { [pscustomobject]@{ Text = $part; Color = 'DarkGray' } }
    elseif ($part.StartsWith('{') -and $part.EndsWith('}')) { [pscustomobject]@{ Text = $part.Substring(1, $part.Length - 2); Color = 'Cyan' } }
    else { [pscustomobject]@{ Text = $part; Color = 'Gray' } }
  }
}

function Write-HintRow {
  # Key-hint footer (see Split-KeyHint) painted in place like Write-ConsoleRow.
  param([int]$Y, [string]$Text)
  $segs = @(Split-KeyHint $Text)
  $plain = -join ($segs | ForEach-Object { $_.Text })
  try {
    $width = [Math]::Max(20, [Console]::WindowWidth - 1)
    [Console]::SetCursorPosition(0, $Y)
    $left = $width
    foreach ($s in $segs) {
      if ($left -le 0) { break }
      $t = if ($s.Text.Length -gt $left) { $s.Text.Substring(0, $left) } else { $s.Text }
      [Console]::ForegroundColor = $s.Color
      [Console]::Write($t)
      $left -= $t.Length
    }
    [Console]::ResetColor()
    [Console]::Write(' ' * [Math]::Max(0, $left))
  } catch {
    Write-Host $plain -ForegroundColor Gray
  }
}

function Format-CreditRow {
  # Right-align the left half so the mid-dot sits on the banner's center column.
  param([string]$LeftPlain, [string]$LeftRich, [string]$RightRich, [int]$Width = 40)
  $sep = '  ·  '
  $leftField = [int][Math]::Floor(($Width - $sep.Length) / 2)
  return (' ' * [Math]::Max(0, $leftField - $LeftPlain.Length)) + $LeftRich + $sep + $RightRich
}

function New-BannerRows {
  # Fixed 40-col brand block. Built once at startup; hyperlinks never need re-measuring.
  $inner = 40
  $bar = '=' * $inner
  $title = (' ' * [int][Math]::Floor(($inner - 13) / 2)) + 'Discord Games'
  $row1 = Format-CreditRow -LeftPlain 'By DysektAI' `
    -LeftRich ('By ' + (Format-ConsoleHyperlink -Url 'https://github.com/DysektAI' -Label 'DysektAI')) `
    -RightRich ('Thanks ' + (Format-ConsoleHyperlink -Url 'https://github.com/ErrorCZE' -Label 'Err0rCZE'))
  $row2 = Format-CreditRow -LeftPlain 'DysektAI.com' `
    -LeftRich (Format-ConsoleHyperlink -Url 'https://DysektAI.com/' -Label 'DysektAI.com') `
    -RightRich (Format-ConsoleHyperlink -Url 'https://tarkovbot.eu/' -Label 'TarkovBot.eu')
  return @(
    [pscustomobject]@{ Text = $bar;   Color = 'Magenta' }
    [pscustomobject]@{ Text = $title; Color = 'Magenta' }
    [pscustomobject]@{ Text = $row1;  Color = 'DarkCyan' }
    [pscustomobject]@{ Text = $row2;  Color = 'DarkCyan' }
    [pscustomobject]@{ Text = $bar;   Color = 'Magenta' }
  )
}

function Read-ConsoleKey {
  # Returns a ConsoleKeyInfo, or $null when -TimeoutMs elapses with no key.
  param([int]$TimeoutMs = 0)
  if ($TimeoutMs -gt 0) {
    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
    while (-not [Console]::KeyAvailable) {
      if ([DateTime]::UtcNow -ge $deadline) { return $null }
      Start-Sleep -Milliseconds 100
    }
  }
  return [Console]::ReadKey($true)
}

function Clear-KeyBuffer {
  try { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) } } catch {}
}

function Get-MenuAction {
  # Pure key -> action mapping for menus. Digits (including 0) become num:N.
  param([System.ConsoleKeyInfo]$Key)
  switch ([string]$Key.Key) {
    'UpArrow'    { return 'up' }
    'DownArrow'  { return 'down' }
    'RightArrow' { return 'down' }
    'LeftArrow'  { return 'back' }
    'Enter'      { return 'enter' }
    'Escape'     { return 'back' }
    'Backspace'  { return 'back' }
    'Spacebar'   { return 'toggle' }
  }
  $c = [string]$Key.KeyChar
  if ($c -match '^[wW]$') { return 'up' }
  if ($c -match '^[sS]$') { return 'down' }
  if ($c -match '^[bBqQ]$') { return 'back' }
  if ($c -match '^[aA]$') { return 'all' }
  if ($c -match '^[nN]$') { return 'none' }
  if ($c -match '^\d$') { return "num:$c" }
  return 'noop'   # unmapped key; never 'none', which unchecks every checklist row
}

function Get-WaitAction {
  # Pure key -> action mapping while an activity runs.
  #   Detach: Enter/B/Q/Esc/Left/Ctrl+C -> 'detach'
  #   Queue : S -> 'skip'; Q/B/Esc/Left/Ctrl+C -> 'stop'
  param([System.ConsoleKeyInfo]$Key, [ValidateSet('Detach', 'Queue')][string]$Mode)
  $c = [string]$Key.KeyChar
  $ctrlC = ((($Key.Modifiers -band [ConsoleModifiers]::Control) -ne 0) -and [string]$Key.Key -eq 'C') -or [int][char]$Key.KeyChar -eq 3
  $leave = $ctrlC -or (@('Escape', 'Backspace', 'LeftArrow') -contains [string]$Key.Key) -or ($c -match '^[bBqQ]$')
  if ($Mode -eq 'Queue') {
    if ($c -match '^[sS]$') { return 'skip' }
    if ($leave) { return 'stop' }
    return $null
  }
  if ($leave -or [string]$Key.Key -eq 'Enter') { return 'detach' }
  return $null
}

function ConvertTo-TitleRows {
  # Title may be a string (split on newlines) or an array of strings / {Text,Color} rows.
  param($Title)
  if ($null -eq $Title -or ($Title -is [string] -and $Title -eq '')) { return @() }
  $rows = New-Object System.Collections.Generic.List[object]
  foreach ($t in @($Title)) {
    if ($null -eq $t) { continue }
    if ($t -is [string]) {
      foreach ($line in ($t -split "`r?`n")) { $rows.Add([pscustomobject]@{ Text = $line; Color = 'Gray' }) }
    } else {
      $rows.Add($t)
    }
  }
  return $rows.ToArray()
}

function Move-MenuIndex {
  param([object[]]$List, [int]$From, [int]$Delta)
  $next = $From
  for ($s = 0; $s -lt $List.Count; $s++) {
    $next = ($next + $Delta + $List.Count) % $List.Count
    if ($List[$next].Enabled -ne $false) { return $next }
  }
  return $From
}

function Select-FromMenuOptions {
  <#
    Arrow-key (and W/S) menu. Options are {Key, Label, Color, Enabled, Value}.
    Returns the chosen Value, $null on back, or (-MultiSelect) the checked Values
    (the current row when nothing is checked). -OptionsScript / -TitleScript rebuild
    rows every frame; -RefreshMs repaints on a timer. Rows repaint in place.
  #>
  param(
    [object[]]$Options = @(),
    [scriptblock]$OptionsScript = $null,
    $Title = '',
    [scriptblock]$TitleScript = $null,
    [string]$Footer = '{Up/Down} or {W/S} move  |  {Enter} select  |  {Left} / {B} / {Esc} back',
    [int]$SelectedIndex = 0,
    $SelectedValue = $null,
    [switch]$AllowBack,
    [switch]$EscapeOnlyBack,   # back only on Esc (main menu: a stray Left/B must not exit)
    [switch]$MultiSelect,
    [int]$RefreshMs = 0,
    [scriptblock]$RefreshInterval
  )

  $getOptions = { if ($OptionsScript) { try { @(& $OptionsScript) } catch { @($Options) } } else { @($Options) } }
  # Index of the row whose Value matches, or -1 (rows rebuilt by -OptionsScript can come and go).
  $findValue = { param($list, $value) for ($n = 0; $n -lt $list.Count; $n++) { if ([string]$list[$n].Value -eq [string]$value) { return $n } }; return -1 }
  $opts = @(& $getOptions)
  if ($opts.Count -eq 0) { return $null }

  if ($null -ne $SelectedValue) {
    $hit = & $findValue $opts $SelectedValue
    if ($hit -ge 0) { $SelectedIndex = $hit }
  }
  $idx = [Math]::Max(0, [Math]::Min($SelectedIndex, $opts.Count - 1))
  if ($opts[$idx].Enabled -eq $false) { $idx = Move-MenuIndex -List $opts -From $idx -Delta 1 }
  $checked = @{}
  $lastLayout = ''

  $prevCursor = $true
  try { $prevCursor = [Console]::CursorVisible } catch {}

  try {
    while ($true) {
      if ($OptionsScript -and $lastLayout) {
        # Keep the cursor on the same item when rows appear or disappear.
        $current = $opts[$idx].Value
        $fresh = @(& $getOptions)
        if ($fresh.Count -gt 0) { $opts = $fresh }   # a failed refresh keeps the last good rows
        $hit = & $findValue $opts $current
        if ($hit -ge 0) { $idx = $hit } elseif ($idx -ge $opts.Count) { $idx = $opts.Count - 1 }
      }
      if ($idx -ge $opts.Count) { $idx = 0 }
      if ($opts[$idx].Enabled -eq $false) { $idx = Move-MenuIndex -List $opts -From $idx -Delta 1 }

      $titleSrc = $Title
      if ($TitleScript) { try { $titleSrc = & $TitleScript } catch {} }
      $titleRows = @(ConvertTo-TitleRows $titleSrc)

      # Full clear only when the layout changes; otherwise rows are overwritten in place.
      $width = 0
      $height = 0
      try { $width = [Console]::WindowWidth; $height = [Console]::WindowHeight } catch {}
      $layout = '{0}|{1}|{2}|{3}' -f $width, $height, $titleRows.Count, $opts.Count
      $redraw = $layout -ne $lastLayout
      if ($redraw) {
        $painted = @{}
        Clear-UiScreen
        try { [Console]::CursorVisible = $false } catch {}
        $lastLayout = $layout
      }

      $y = 0
      foreach ($r in $titleRows) {
        $fg = if ($r.Color) { $r.Color } else { 'Gray' }
        $signature = "$fg|$($r.Text)"
        if ($painted[$y] -cne $signature) {
          Write-ConsoleRow -Y $y -Text ([string]$r.Text) -Fg $fg
          $painted[$y] = $signature
        }
        $y++
      }
      for ($i = 0; $i -lt $opts.Count; $i++) {
        $o = $opts[$i]
        $marker = if ($i -eq $idx) { '>' } else { ' ' }
        $box = if ($MultiSelect) { if ($checked[$i]) { '[x] ' } else { '[ ] ' } } else { '' }
        $keyPart = if ($o.Key) { '[{0}] ' -f $o.Key } else { '' }
        $line = ' {0} {1}{2}{3}' -f $marker, $box, $keyPart, $o.Label
        $bg = 'Black'
        if ($o.Enabled -eq $false) { $fg = 'DarkGray' }
        elseif ($i -eq $idx) { $fg = 'Black'; $bg = 'Cyan' }
        elseif ($o.Color) { $fg = $o.Color }
        else { $fg = 'Gray' }
        $signature = "$fg|$bg|$line"
        if ($painted[$y] -cne $signature) {
          Write-ConsoleRow -Y $y -Text $line -Fg $fg -Bg $bg
          $painted[$y] = $signature
        }
        $y++
      }
      if ($redraw) {
        Write-ConsoleRow -Y $y -Text ''
        Write-HintRow -Y ($y + 1) -Text $Footer
      }
      if ($RefreshInterval) { $RefreshMs = & $RefreshInterval }
      $key = Read-ConsoleKey -TimeoutMs $RefreshMs
      if ($null -eq $key) { continue }
      $action = Get-MenuAction $key

      if ($action -eq 'up') {
        $idx = Move-MenuIndex -List $opts -From $idx -Delta -1
      } elseif ($action -eq 'down') {
        $idx = Move-MenuIndex -List $opts -From $idx -Delta 1
      } elseif ($action -eq 'toggle') {
        if ($MultiSelect) { $checked[$idx] = -not $checked[$idx] }
      } elseif ($action -eq 'all' -or $action -eq 'none') {
        if ($MultiSelect) { for ($i = 0; $i -lt $opts.Count; $i++) { $checked[$i] = ($action -eq 'all') } }
      } elseif ($action -eq 'enter') {
        if ($opts[$idx].Enabled -ne $false) {
          if ($MultiSelect) {
            $picked = @(for ($i = 0; $i -lt $opts.Count; $i++) { if ($checked[$i]) { $opts[$i].Value } })
            if ($picked.Count -eq 0) { $picked = @($opts[$idx].Value) }
            return $picked
          }
          return $opts[$idx].Value
        }
      } elseif ($action -eq 'back') {
        if ($AllowBack -and (-not $EscapeOnlyBack -or [string]$key.Key -eq 'Escape')) { return $null }
      } elseif ($action -like 'num:*') {
        $digit = $action.Substring(4)
        if (-not $MultiSelect) {
          $hit = $opts | Where-Object { $_.Enabled -ne $false -and [string]$_.Key -eq $digit } | Select-Object -First 1
          if ($hit) { return $hit.Value }
        }
        if ($digit -eq '0' -and $AllowBack) { return $null }
      }
    }
  } finally {
    try { [Console]::CursorVisible = $prevCursor } catch {}
    try { [Console]::ResetColor() } catch {}
    Clear-KeyBuffer
  }
}

function Confirm-MenuAction {
  # Confirm/cancel picker (replaces any Y/n prompt). $true only on explicit confirm.
  param(
    [string]$Title,
    [string[]]$Summary = @(),
    [string]$ConfirmLabel = 'Confirm',
    [string]$CancelLabel = 'Cancel',
    [ConsoleColor]$ConfirmColor = 'Green',
    [ConsoleColor]$CancelColor = 'DarkGray'
  )
  $rows = New-Object System.Collections.Generic.List[object]
  foreach ($s in $Summary) { $rows.Add([string]$s) }
  if ($rows.Count -gt 0) { $rows.Add('') }
  $rows.Add($Title)
  $options = @(
    [pscustomobject]@{ Key = '1'; Label = $ConfirmLabel; Color = $ConfirmColor; Enabled = $true; Value = 'confirm' }
    [pscustomobject]@{ Key = '0'; Label = $CancelLabel;  Color = $CancelColor;  Enabled = $true; Value = 'cancel' }
  )
  $choice = Select-FromMenuOptions -Options $options -Title $rows.ToArray() `
    -Footer '{Up/Down} or {W/S} move  |  {Enter} select  |  {Left} / {B} / {Esc} cancel' -AllowBack
  return ($choice -eq 'confirm')
}

function Wait-ForUserContinue {
  param([string]$Prompt = 'Press any key to return to menu...')
  Write-Host ''
  Clear-KeyBuffer
  Write-Host -NoNewline $Prompt
  try { [void][Console]::ReadKey($true); Write-Host '' } catch {}
}

function Read-UserText {
  <#
    Free-text prompt with cursor editing (Left/Right, Home/End, Backspace/Delete). Returns
    $null when the user backs out (Esc, Left on an empty field, or b/back/cancel alone when
    -AllowBack), otherwise the typed line (possibly empty).
    Callers must store the result in an untyped variable: a [string] one turns $null into ''.
  #>
  param([Parameter(Mandatory)][string]$Prompt, [switch]$AllowBack)
  Write-Host -NoNewline ($Prompt + ' : ')
  $state = [pscustomobject]@{ Text = ''; Pos = 0; Action = 'none' }
  $startLeft = 0; $startTop = 0; $shown = 0
  try { $startLeft = [Console]::CursorLeft; $startTop = [Console]::CursorTop } catch {}
  while ($true) {
    $state = Edit-LineBuffer -Text $state.Text -Pos $state.Pos -Key (Read-ConsoleKey)
    if ($state.Action -eq 'back') {
      if ($AllowBack) { Write-Host ''; return $null }
      continue
    }
    if ($state.Action -eq 'enter') {
      Write-Host ''
      if ($AllowBack -and $state.Text.Trim() -match '^(?i)(b|q|back|cancel|menu|esc|escape)$') { return $null }
      return $state.Text
    }
    if ($state.Action -ne 'edit') { continue }
    # Repaint the field (blanking leftovers of a longer earlier text) and place the cursor.
    try {
      $width = [Console]::BufferWidth
      [Console]::SetCursorPosition($startLeft, $startTop)
      $out = $state.Text + (' ' * [Math]::Max(0, $shown - $state.Text.Length))
      [Console]::Write($out)
      $shown = $state.Text.Length
      # Writing past the last buffer row scrolls it; shift the field's origin with it. Use the
      # last written cell, not CursorTop: a write that exactly fills a row leaves the cursor there.
      $lastRow = [Console]::BufferHeight - 1
      if ($out.Length -gt 0) {
        $overflow = $startTop + [int][Math]::Floor(($startLeft + $out.Length - 1) / $width) - $lastRow
        if ($overflow -gt 0) { $startTop -= $overflow }
      }
      $abs = $startLeft + $state.Pos
      $row = $startTop + [int][Math]::Floor($abs / $width)
      if ($row -gt $lastRow) { [Console]::SetCursorPosition($width - 1, $lastRow) }
      else { [Console]::SetCursorPosition($abs % $width, $row) }
    } catch {}
  }
}

function Edit-LineBuffer {
  <#
    Pure line-editor step for Read-UserText. Returns the new Text and cursor Pos, and an Action:
    'edit' (repaint), 'enter', 'back' (Esc, or Left on an empty field) or 'none'.
  #>
  param([string]$Text, [int]$Pos, [System.ConsoleKeyInfo]$Key)
  $action = 'edit'
  switch ([string]$Key.Key) {
    'Escape'     { $action = 'back' }
    'Enter'      { $action = 'enter' }
    'LeftArrow'  { if ($Text.Length -eq 0) { $action = 'back' } elseif ($Pos -gt 0) { $Pos-- } else { $action = 'none' } }
    'RightArrow' { if ($Pos -lt $Text.Length) { $Pos++ } else { $action = 'none' } }
    'Home'       { $Pos = 0 }
    'End'        { $Pos = $Text.Length }
    'Backspace'  { if ($Pos -gt 0) { $Text = $Text.Remove($Pos - 1, 1); $Pos-- } else { $action = 'none' } }
    'Delete'     { if ($Pos -lt $Text.Length) { $Text = $Text.Remove($Pos, 1) } else { $action = 'none' } }
    default {
      if ([char]::IsControl($Key.KeyChar)) { $action = 'none' }
      else { $Text = $Text.Insert($Pos, [string]$Key.KeyChar); $Pos++ }
    }
  }
  return [pscustomobject]@{ Text = $Text; Pos = $Pos; Action = $action }
}

#endregion

#region Durations

function ConvertTo-DurationSeconds {
  param([string]$InputText)
  if ([string]::IsNullOrWhiteSpace($InputText)) { return 0 }
  $t = $InputText.Trim().ToLowerInvariant()
  if ($t -in @('0', 'none', 'off', 'forever', 'infinite', 'inf', '-')) { return 0 }

  # Plain number => minutes
  if ($t -match '^\d+$') { return [int]$t * 60 }

  # MM:SS or HH:MM:SS
  if ($t -match '^\d{1,3}:\d{1,2}(:\d{1,2})?$') {
    $parts = @($t.Split(':') | ForEach-Object { [int]$_ })
    if ($parts.Count -eq 2) { return ($parts[0] * 60) + $parts[1] }
    return ($parts[0] * 3600) + ($parts[1] * 60) + $parts[2]
  }

  # Composite: 1h30m15s / 15m / 90s / 1.5h
  $m = [regex]::Match($t, '^(?:(\d+(?:\.\d+)?)h)?(?:(\d+(?:\.\d+)?)m)?(?:(\d+(?:\.\d+)?)s)?$')
  if ($m.Success -and $t -match '[hms]') {
    $hours = if ($m.Groups[1].Success) { [double]$m.Groups[1].Value } else { 0 }
    $mins  = if ($m.Groups[2].Success) { [double]$m.Groups[2].Value } else { 0 }
    $secs  = if ($m.Groups[3].Success) { [double]$m.Groups[3].Value } else { 0 }
    $total = [int][Math]::Round(($hours * 3600) + ($mins * 60) + $secs)
    if ($total -gt 0) { return $total }
  }

  throw "Invalid duration '$InputText'. Try: 15, 15m, 15:30, 1:30:00, 90s, 1h30m, or 0/none."
}

function Format-SecondsShort {
  # No spaces so the value can be passed back to -Duration (1h30m, 15m, 90s).
  param([int]$Seconds)
  if ($Seconds -le 0) { return '0s' }
  $h = [int][Math]::Floor($Seconds / 3600)
  $m = [int][Math]::Floor(($Seconds % 3600) / 60)
  $s = $Seconds % 60
  $out = ''
  if ($h -gt 0) { $out += "${h}h" }
  if ($m -gt 0) { $out += "${m}m" }
  if ($s -gt 0 -or $out -eq '') { $out += "${s}s" }
  return $out
}

function Read-DurationSeconds {
  # Returns seconds (0 = no limit) or $null when the user backs out.
  param([string]$Existing)
  if (-not [string]::IsNullOrWhiteSpace($Existing)) { return (ConvertTo-DurationSeconds $Existing) }
  while ($true) {
    $raw = Read-UserText -Prompt 'Duration (Enter = no limit, Esc / Left = back)' -AllowBack
    if ($null -eq $raw) { return $null }
    if ([string]::IsNullOrWhiteSpace($raw)) { return 0 }
    try { return (ConvertTo-DurationSeconds $raw) } catch { Write-Warn2 'Try 15m, 15:30, 1h30m, or 0 for no limit.' }
  }
}

#endregion

#region Quest data

function Save-Json {
  param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$Object)
  $dir = Split-Path -Parent $Path
  if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  $Object | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $Path -Encoding UTF8
}

function Read-QuestsExport {
  <#
    Parse a quests/@me export (-Raw text or -Path). Accepts { "quests": [...] } or a bare
    array. Returns the quest objects, or $null when nothing usable. File reads are
    memoized by size + mtime so the 1 s menu refresh never re-parses an unchanged file.
  #>
  param([string]$Raw, [string]$Path)
  $stamp = $null
  if ($Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $fi = Get-Item -LiteralPath $Path
    $stamp = '{0}|{1}' -f $fi.Length, $fi.LastWriteTimeUtc.Ticks
    if ($script:QuestsCache -and $script:QuestsCache.Path -eq $Path -and $script:QuestsCache.Stamp -eq $stamp) {
      if ($null -ne $script:QuestsCache.Quests) { return $script:QuestsCache.Quests }
      return
    }
    try { $Raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 } catch { return }
  }

  $quests = $null
  if (-not [string]::IsNullOrWhiteSpace($Raw)) {
    $parsed = $null
    try { $parsed = $Raw | ConvertFrom-Json } catch {}
    if ($null -ne $parsed) {
      $items = @($parsed)
      if ($items.Count -eq 1 -and $null -ne $items[0].PSObject.Properties['quests']) {
        $quests = @($items[0].quests | Where-Object { $_ })
      } elseif ($items.Count -gt 0 -and $null -ne $items[0] -and $null -ne $items[0].PSObject.Properties['config']) {
        $quests = $items
      }
    }
  }
  if ($Path) { $script:QuestsCache = @{ Path = $Path; Stamp = $stamp; Quests = $quests } }
  # Emit nothing (not $null) when unusable so callers' @(...).Count is 0.
  if ($null -ne $quests) { return $quests }
}

function Test-QuestsExportReady {
  return (@(Read-QuestsExport -Path $QuestsFile).Count -gt 0)
}

function ConvertTo-QuestRow {
  # Reduce a raw quest to what this tool needs. Discord's snake_case schema only.
  param($Quest, [datetime]$NowUtc = (Get-Date).ToUniversalTime())
  $cfg = $Quest.config
  if (-not $cfg) { return $null }
  $us = $Quest.user_status

  $tc = $cfg.task_config_v2
  if (-not $tc) { $tc = $cfg.task_config }
  $play = $null
  if ($tc -and $tc.tasks) {
    foreach ($p in $tc.tasks.PSObject.Properties) {
      $type = if ($p.Value.type) { [string]$p.Value.type } else { [string]$p.Name }
      if ($type -eq 'PLAY_ON_DESKTOP') { $play = $p; break }
    }
  }
  $target = 0
  $progress = 0
  if ($play) {
    if ($null -ne $play.Value.target) { $target = [int]$play.Value.target }
    if ($us -and $us.progress) {
      $pp = $us.progress.PSObject.Properties[$play.Name]
      if ($pp -and $null -ne $pp.Value.value) { $progress = [int]$pp.Value.value }
    }
  }

  $starts  = if ($cfg.starts_at)  { ([datetime]$cfg.starts_at).ToUniversalTime() }  else { $null }
  $expires = if ($cfg.expires_at) { ([datetime]$cfg.expires_at).ToUniversalTime() } else { $null }
  $active = -not (($expires -and $expires -le $NowUtc) -or ($starts -and $starts -gt $NowUtc))

  $enrolled = [bool]($us -and $us.enrolled_at)
  $finished = [bool]($us -and ($us.completed_at -or $us.claimed_at))
  $app = [string]$cfg.application.name
  $name = @($cfg.messages.quest_name, $cfg.messages.game_title, $Quest.id) |
    Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | Select-Object -First 1
  # The app ids Discord counts for this task (some quests accept several); the quest's own
  # application id when the task lists none.
  $appIds = @()
  if ($play -and $play.Value.applications) { $appIds = @($play.Value.applications | ForEach-Object { [string]$_.id } | Where-Object { $_ }) }
  if ($appIds.Count -eq 0 -and $cfg.application.id) { $appIds = @([string]$cfg.application.id) }

  # Only ENROLLED quests count: Discord tracks playtime only after the user accepts.
  [pscustomobject]@{
    Id         = [string]$Quest.id
    Name       = [string]$name
    App        = $app
    AppIds     = $appIds
    Target     = $target
    Progress   = $progress
    ExpiresAt  = $expires
    IsPlayable = [bool]($play -and $enrolled -and -not $finished -and $active -and $app -and $app -ne 'Discord')
  }
}

function Read-CompletedQuests {
  if (-not (Test-Path -LiteralPath $QuestsCompletedFile)) { return @() }
  try {
    $d = Get-Content -LiteralPath $QuestsCompletedFile -Raw -Encoding UTF8 | ConvertFrom-Json
    return @($d.quests | Where-Object { $_ })
  } catch { return @() }
}

function Get-LocalCompletedQuestIds {
  return @(Read-CompletedQuests | Where-Object { $_.id } | ForEach-Object { [string]$_.id })
}

function Add-LocalCompletedQuest {
  param(
    [Parameter(Mandatory)][string]$QuestId,
    [string]$Name = '',
    [string]$App = '',
    [string]$Source = 'local-run'
  )
  if ((Get-LocalCompletedQuestIds) -contains $QuestId) { return $false }
  $list = @(Read-CompletedQuests) + [pscustomobject]@{
    id = $QuestId; name = $Name; app = $App; completed_at = (Get-Date).ToString('o'); source = $Source
  }
  $store = [pscustomobject]@{ updated_at = (Get-Date).ToString('o'); quests = $list }
  for ($try = 0; $try -lt 2; $try++) {
    try { Save-Json -Path $QuestsCompletedFile -Object $store; return $true } catch { Start-Sleep -Milliseconds 200 }
  }
  return $false
}

function Get-PlayableQuests {
  $done = @(Get-LocalCompletedQuestIds)
  $now = (Get-Date).ToUniversalTime()
  $rows = foreach ($q in @(Read-QuestsExport -Path $QuestsFile)) {
    try { ConvertTo-QuestRow -Quest $q -NowUtc $now } catch {}
  }
  return @($rows | Where-Object { $_ -and $_.IsPlayable -and ($done -notcontains $_.Id) } |
    Sort-Object @{ Expression = { if ($_.ExpiresAt) { $_.ExpiresAt } else { [datetime]::MaxValue } } }, Name)
}

function Format-Age {
  # 'just now', '12 min ago', '7 h 43 min ago', '2 days 5 h ago'.
  param([double]$Minutes)
  $m = [int][Math]::Floor([Math]::Max(0, $Minutes))
  if ($m -lt 1) { return 'just now' }
  if ($m -lt 60) { return "$m min ago" }
  $h = [int][Math]::Floor($m / 60)
  if ($h -lt 24) { return "$h h $($m % 60) min ago" }
  $d = [int][Math]::Floor($h / 24)
  $unit = if ($d -eq 1) { 'day' } else { 'days' }
  if ($h % 24 -eq 0) { return "$d $unit ago" }
  return "$d $unit $($h % 24) h ago"
}

function Get-QuestsStatus {
  <#
    Main-menu quests lines, coloured by what the user should do: Green = good, Yellow = getting
    old, Red = re-import now. RefreshDue highlights [4]. The export is a snapshot, so progress
    made since is missing from it; after 6 h it is treated as outdated.
  #>
  param([bool]$Imported, [int]$Ready, $AgeMinutes)
  if (-not $Imported) {
    return [pscustomobject]@{
      ReadyText = 'none imported yet — use [4] Import / refresh quests'; ReadyColor = 'Red'
      AgeText = ''; AgeColor = 'Gray'; RefreshDue = $true
    }
  }
  $readyText = if ($Ready -gt 0) { "$Ready ready to play" } else { 'none left to play — accept new quests in Discord, then re-import with [4]' }
  $readyColor = if ($Ready -gt 0) { 'Green' } else { 'Red' }
  $age = Format-Age $AgeMinutes
  if ($AgeMinutes -ge 360) { $ageText = "updated $age — likely outdated, re-import with [4]"; $ageColor = 'Red' }
  elseif ($AgeMinutes -ge 60) { $ageText = "updated $age — re-import with [4] if quests look wrong"; $ageColor = 'Yellow' }
  else { $ageText = "updated $age"; $ageColor = 'Green' }
  return [pscustomobject]@{
    ReadyText = $readyText; ReadyColor = $readyColor; AgeText = $ageText; AgeColor = $ageColor
    RefreshDue = ($Ready -eq 0 -or $AgeMinutes -ge 360)
  }
}

function Get-QuestsSummary {
  # Live inputs for Get-QuestsStatus. The ready count is cached until the export, the local
  # completed list, or the minute changes, so the 1 s menu refresh stays cheap.
  $fi = Get-Item -LiteralPath $QuestsFile -ErrorAction SilentlyContinue   # may vanish mid-refresh
  if (-not $fi -or -not (Test-QuestsExportReady)) { return Get-QuestsStatus -Imported $false -Ready 0 -AgeMinutes $null }
  $doneAt = 0
  if (Test-Path -LiteralPath $QuestsCompletedFile) { $doneAt = (Get-Item -LiteralPath $QuestsCompletedFile).LastWriteTimeUtc.Ticks }
  $stamp = '{0}|{1}|{2}|{3}' -f $fi.Length, $fi.LastWriteTimeUtc.Ticks, $doneAt, (Get-Date).ToString('yyyyMMddHHmm')
  if ($script:ReadyCache.Stamp -ne $stamp) {
    $script:ReadyCache = @{ Stamp = $stamp; Ready = @(Get-PlayableQuests).Count }
  }
  return Get-QuestsStatus -Imported $true -Ready $script:ReadyCache.Ready -AgeMinutes ((Get-Date) - $fi.LastWriteTime).TotalMinutes
}

function Get-QuestRunSeconds {
  # Remaining target + a fixed 30 s safety buffer.
  param($Row)
  $need = [int]$Row.Target - [int]$Row.Progress
  if ($need -le 0) { $need = if ([int]$Row.Target -gt 0) { [int]$Row.Target } else { 900 } }
  return $need + 30
}

function Format-QuestLine {
  param($Quest)
  $left = if ($Quest.Target -gt 0) { Format-SecondsShort ([Math]::Max(0, [int]$Quest.Target - [int]$Quest.Progress)) } else { '?' }
  return '{0}  [{1}]  need ~{2}' -f $Quest.Name, $Quest.App, $left
}

function Import-QuestsFromClipboard {
  # Validate the clipboard as a quests export before touching Your_Quests.json.
  param([string]$Path = $QuestsFile)
  $raw = $null
  try { $raw = Get-Clipboard -Raw -ErrorAction Stop } catch {
    Write-Err2 "Could not read clipboard: $_"
    return $false
  }
  if ([string]::IsNullOrWhiteSpace($raw)) {
    Write-Warn2 'Clipboard is empty. Copy the quests response from the Discord Network tab, then retry.'
    return $false
  }
  $quests = @(Read-QuestsExport -Raw $raw)
  if ($quests.Count -eq 0) {
    Write-Warn2 'Clipboard does not contain a valid quests/@me export.'
    Write-Info 'Expected JSON with a "quests" array (or a bare array of quest objects).'
    return $false
  }
  try {
    if (Test-Path -LiteralPath $Path) { Copy-Item -LiteralPath $Path -Destination "$Path.bak" -Force -ErrorAction SilentlyContinue }
    Set-Content -LiteralPath $Path -Value $raw -Encoding UTF8 -NoNewline -ErrorAction Stop
  } catch {
    Write-Err2 "Failed to write ${Path}: $_"
    return $false
  }
  Write-Ok ('Imported {0} quest(s) from clipboard -> {1}' -f $quests.Count, (Split-Path -Leaf $Path))
  return $true
}

#endregion

#region Detectable apps

function Get-Win32Executables($app) {
  @($app.executables) | Where-Object { $_ -and $_.os -eq 'win32' -and -not [string]::IsNullOrWhiteSpace($_.name) }
}

function Get-DetectableApps {
  <#
    Discord's public detectable-apps list, memoized for the session and cached on disk
    for an hour. The on-disk copy is slimmed (the full list is ~12 MB): Windows entries keep
    their executables; the rest keep only id + name, so a quest's game can be told apart
    as "listed without a Windows exe" rather than "unknown".
  #>
  if ($script:DetectableApps -and ((Get-Date) - $script:DetectableAt).TotalMinutes -lt 60) { return $script:DetectableApps }

  # v2: also keeps apps without Windows executables (v1 dropped them).
  $cacheFile = Join-Path $DataRoot 'detectable.v2.json'
  $apps = $null
  $fresh = (Test-Path -LiteralPath $cacheFile) -and (((Get-Date) - (Get-Item -LiteralPath $cacheFile).LastWriteTime).TotalMinutes -lt 60)
  if (-not $fresh) {
    try {
      $resp = Invoke-WebRequest -Uri 'https://discord.com/api/applications/detectable' -UseBasicParsing -TimeoutSec 60
      $slim = foreach ($a in @($resp.Content | ConvertFrom-Json)) {
        $exes = @(Get-Win32Executables $a)
        if ($exes.Count -gt 0) {
          [pscustomobject]@{
            id = $a.id; name = $a.name; aliases = @($a.aliases)
            executables = @($exes | ForEach-Object { [pscustomobject]@{ name = $_.name; os = 'win32'; is_launcher = [bool]$_.is_launcher } })
          }
        } else {
          [pscustomobject]@{ id = $a.id; name = $a.name; aliases = @(); executables = @() }
        }
      }
      $apps = @($slim)
      if (-not (Test-Path -LiteralPath $DataRoot)) { New-Item -ItemType Directory -Force -Path $DataRoot | Out-Null }
      Set-Content -LiteralPath $cacheFile -Value ($apps | ConvertTo-Json -Depth 5 -Compress) -Encoding UTF8
    } catch {
      if (-not (Test-Path -LiteralPath $cacheFile)) { throw }
      Write-Warn2 "Network fetch failed; using cached list. $_"
    }
  }
  if (-not $apps) { $apps = @(Get-Content -LiteralPath $cacheFile -Raw -Encoding UTF8 | ConvertFrom-Json) }
  $script:SearchRows = $null
  $script:SearchAt = $null
  $script:DetectableApps = $apps
  $script:DetectableAt = Get-Date
  return $apps
}

function Get-DetectableIndex {
  # id -> app for the current detectable list, rebuilt only when the list is refetched.
  $apps = Get-DetectableApps
  if (-not $script:DetectableIndex -or $script:DetectableIndexAt -ne $script:DetectableAt) {
    $index = @{}
    foreach ($a in @($apps)) { $index[[string]$a.id] = $a }
    $script:DetectableIndex = $index
    $script:DetectableIndexAt = $script:DetectableAt
  }
  return $script:DetectableIndex
}

function Find-DetectableGames {
  # Windows-detectable games matching the query: exact name first, then by name.
  param([Parameter(Mandatory)][string]$Query)
  $apps = Get-DetectableApps
  if ($script:SearchAt -ne $script:DetectableAt) {
    $script:SearchRows = foreach ($app in $apps) {
      $paths = foreach ($exe in $app.executables) {
        if ($exe.os -eq 'win32' -and -not [string]::IsNullOrWhiteSpace($exe.name)) { $exe.name }
      }
      if ($paths) {
        @{ App = $app; Terms = @($app.name) + @($app.aliases) + @($paths) }
      }
    }
    $script:SearchAt = $script:DetectableAt
  }
  $q = $Query.Trim()
  $found = foreach ($entry in $script:SearchRows) {
    if ($entry.App.id -eq $q -or $entry.Terms -like "*$q*") { $entry.App }
  }
  return @($found | Sort-Object @{ Expression = { if ($_.name -eq $Query) { 0 } else { 1 } } }, name)
}

function Get-PreferredExecutable($executables) {
  # Prefer real game client binaries over launchers / demos / anti-cheat wrappers.
  $ranked = foreach ($e in $executables) {
    $name = $e.name.ToLowerInvariant()
    $score = 100
    if ($e.is_launcher) { $score -= 50 }
    if ($name -match 'launcher|bootstrap|crash|report|anticheat|easyanticheat|be\.exe|eac') { $score -= 40 }
    if ($name -match 'showcase|demo|trial|prologue|benchmark') { $score -= 35 }
    if ($name -match 'shipping') { $score += 30 }
    if ($name -match 'win64/') { $score += 15 }
    if ($name -match 'client') { $score += 10 }
    $leaf = [IO.Path]::GetFileNameWithoutExtension(($name -replace '/', '\'))
    if ($leaf -and $leaf -notmatch '_' -and $leaf -notmatch '-') { $score += 8 }
    if ($name -notmatch '/') { $score += 5 }
    [pscustomobject]@{ Exe = $e; Score = $score }
  }
  $ranked | Sort-Object Score -Descending | Select-Object -First 1 -ExpandProperty Exe
}

#endregion

#region Activity host

function ConvertTo-HtmlSafe {
  param([string]$Text)
  if ($null -eq $Text) { return '' }
  return $Text.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;').Replace('"', '&quot;').Replace("'", '&#39;')
}

function ConvertTo-JsString {
  # Body of a double-quoted JS string inside an HTA <script>. Escapes backslash and quotes,
  # flattens line breaks, and writes '<' as \x3c so a name can never close the script tag.
  param([string]$Text)
  if ($null -eq $Text) { return '' }
  return ($Text.Replace('\', '\\').Replace('"', '\"').Replace("'", "\'").Replace('<', '\x3c') -replace '[\r\n]|\p{Zl}|\p{Zp}', ' ')
}

function Get-RunPath([string]$Name) { Join-Path $RunDir $Name }

function Get-RunFlag {
  # 'stop' wins over 'skip'; $null when neither flag exists.
  if ([IO.File]::Exists((Get-RunPath 'stop.flag'))) { return 'stop' }
  if ([IO.File]::Exists((Get-RunPath 'skip.flag'))) { return 'skip' }
  return $null
}

function Clear-RunFlags {
  foreach ($n in 'skip.flag', 'stop.flag', 'done.flag') {
    Remove-Item -LiteralPath (Get-RunPath $n) -Force -ErrorAction SilentlyContinue
  }
}

function Resolve-SourceBinary {
  # mshta.exe gives the renamed process its own GUI window, so Discord's foreground-window
  # detection matches it even when Windows Terminal is the default console host.
  foreach ($c in @("$env:SystemRoot\System32\mshta.exe", "$env:SystemRoot\SysWOW64\mshta.exe")) {
    if (Test-Path -LiteralPath $c) { return $c }
  }
  throw 'mshta.exe was not found. Discord Games needs it to host the activity window.'
}

function New-ActivityExecutable {
  param(
    [Parameter(Mandatory)][string]$DetectablePath,
    [Parameter(Mandatory)][string]$GameName,
    [Parameter(Mandatory)][string]$AppId
  )
  # Detectable names are relative path suffixes, e.g. "win64/deltaforceclient-win64-shipping.exe".
  $rel = ($DetectablePath -replace '/', '\').TrimStart('\')
  $safe = ($GameName -replace '[\\/:*?"<>|]', '_').Trim()
  if ([string]::IsNullOrWhiteSpace($safe)) { $safe = $AppId }

  $gameRoot = Join-Path $GamesRoot $safe
  $fullExe = Join-Path $gameRoot $rel
  if (-not [IO.Path]::GetFullPath($fullExe).StartsWith([IO.Path]::GetFullPath($gameRoot).TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) {
    throw "Refusing detectable path outside the game folder: $DetectablePath"
  }
  if ((Test-Path -LiteralPath $gameRoot) -and -not (Test-StubFolder $gameRoot)) {
    throw "Refusing to use '$gameRoot': it exists and was not created by Discord Games."
  }
  $fullDir = Split-Path -Parent $fullExe
  New-Item -ItemType Directory -Force -Path $fullDir | Out-Null
  Set-Content -LiteralPath (Join-Path $gameRoot $StubMarker) -Value 'Created by Discord Games; safe to delete.'
  Copy-Item -Force -Path (Resolve-SourceBinary) -Destination $fullExe
  Unblock-File -Path $fullExe -ErrorAction SilentlyContinue

  [pscustomobject]@{ FullPath = $fullExe; WorkingDir = $fullDir; GameRoot = $gameRoot }
}

function Write-ActivityHostHta {
  <#
    HTA shown by the renamed mshta.exe. Runs in IE's JScript engine (IE8 compat): epoch-ms
    dates only, setText() instead of textContent, ASCII-only JS, try/catch around resizeTo.
    Buttons write flag files (done/skip/stop) the PowerShell side polls. 'done' is written
    only when the countdown reaches zero, which is how a natural finish is told apart from
    a closed window.
  #>
  param(
    [Parameter(Mandatory)][string]$Path,
    [Parameter(Mandatory)][string]$GameName,
    [Parameter(Mandatory)][string]$DetectablePath,
    [Parameter(Mandatory)][string]$RunId,
    [int]$DurationSeconds = 0,
    [long]$EndsAtMs = 0,
    [string]$QuestName = '',
    [switch]$IsQueue
  )

  $gameHtml = ConvertTo-HtmlSafe $GameName
  $exeHtml = ConvertTo-HtmlSafe $DetectablePath
  $questHtml = ConvertTo-HtmlSafe $QuestName
  $gameJs = ConvertTo-JsString $GameName
  $hasQuestJs = if ([string]::IsNullOrEmpty($QuestName)) { 'false' } else { 'true' }
  if (-not (Test-Path -LiteralPath $RunDir)) { New-Item -ItemType Directory -Force -Path $RunDir | Out-Null }
  $flagDirJs = ([IO.Path]::GetFullPath($RunDir)).Replace('\', '\\')

  $buttons = '  <button onclick="window.close()">End activity</button>'
  if ($IsQueue) {
    $buttons = @'
  <button class="skip" onclick="finish('skip')">Skip quest</button>
  <button class="exit" onclick="finish('stop')">Exit queue</button>
'@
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
/>
<style>
  body { font-family: 'Segoe UI', Consolas, monospace; background: #0b0f14; color: #e6edf3; margin: 0; padding: 8px 12px; }
  .row { font-size: 12px; line-height: 1.5; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .label { color: #7d8590; display: inline-block; width: 44px; }
  .val { color: #e6edf3; }
  .big { font-size: 20px; font-weight: 700; color: #3fb950; margin: 6px 0 0; }
  .pct { font-size: 11px; color: #7d8590; }
  .bar { height: 5px; background: #21262d; margin: 4px 0 8px; overflow: hidden; }
  .bar > div { height: 100%; background: #3fb950; }
  .btn button { margin-right: 6px; }
  button { font-size: 11px; padding: 3px 10px; background: #21262d; color: #e6edf3; border: 1px solid #30363d; cursor: pointer; }
  button:hover { background: #30363d; }
  button.skip { border-color: #d29922; color: #d29922; }
  button.skip:hover { background: #2d2200; }
  button.exit { border-color: #f85149; color: #f85149; }
  button.exit:hover { background: #2d0a0a; }
</style>
</head>
<body>
<div class="row" title="$exeHtml"><span class="label">Game</span><span class="val">$gameHtml</span></div>
<div class="row" id="questRow" style="display:none"><span class="label">Quest</span><span class="val">$questHtml</span></div>
<div class="big" id="big">--</div>
<div class="pct" id="pct"></div>
<div class="bar"><div id="bar" style="width:0%"></div></div>
<div class="btn">
$buttons
</div>
<script>
var gameName = "$gameJs";
var runId = "$RunId";
var durationSeconds = $DurationSeconds;
var endsEpoch = $EndsAtMs;
var startedAt = new Date().getTime();
var endsAt = null;
var finished = false;
if (durationSeconds > 0 && endsEpoch > 0) { endsAt = new Date(endsEpoch); }
else if (durationSeconds > 0) { endsAt = new Date(startedAt + durationSeconds * 1000); }
if ($hasQuestJs) { document.getElementById("questRow").style.display = ""; }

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

function writeFlag(name, text) {
  try {
    var fso = new ActiveXObject("Scripting.FileSystemObject");
    var dir = "$flagDirJs";
    if (!fso.FolderExists(dir)) { fso.CreateFolder(dir); }
    var f = fso.CreateTextFile(dir + "\\" + name + ".flag", true);
    f.Write(text);
    f.Close();
  } catch(e) {}
}

function finish(name) {
  if (finished) return;
  finished = true;
  writeFlag(name, runId);
  window.close();
}

function tick() {
  var now = new Date();
  var elapsed = Math.floor((now.getTime() - startedAt) / 1000);
  if (elapsed < 0) elapsed = 0;
  var big = document.getElementById("big");
  var pct = document.getElementById("pct");
  var bar = document.getElementById("bar");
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
      finish("done");
      return;
    }
  } else {
    document.title = "Playing: " + gameName + " | " + fmt(elapsed) + " elapsed";
    setText(big, fmt(elapsed) + " elapsed");
    setText(pct, "open-ended");
    bar.style.width = "100%";
  }
}

try { window.resizeTo(330, 175); } catch(e) {}
tick();
setInterval(tick, 1000);
</script>
</body>
</html>
"@

  $dir = Split-Path -Parent $Path
  if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  Set-Content -LiteralPath $Path -Value $content -Encoding UTF8
  return $Path
}

#endregion

#region Activity run lifecycle

function ConvertFrom-UnixMs([long]$Ms) {
  [DateTimeOffset]::FromUnixTimeMilliseconds($Ms).LocalDateTime
}

function Read-ActivityMarker {
  $f = Get-RunPath 'active.json'
  if (-not (Test-Path -LiteralPath $f)) { return $null }
  try { return (Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}

function Test-StubFolder([string]$Path) {
  return (Test-Path -LiteralPath (Join-Path $Path $StubMarker))
}

function Test-LegacyStub([string]$Path) {
  # A stub from before the marker: it holds only renamed copies of the Windows host binaries
  # older versions used (mshta / powershell / cmd). Anything else in it means it is not ours.
  $listErrors = $null
  $files = @(Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue -ErrorVariable listErrors)
  # A subfolder that can't be listed may hold user files, so only a fully listed folder counts.
  if ($listErrors) { return $false }
  if ($files.Count -eq 0) { return $false }
  $known = @{}
  foreach ($dir in "$env:SystemRoot\System32", "$env:SystemRoot\SysWOW64", "$env:SystemRoot\System32\WindowsPowerShell\v1.0", "$env:SystemRoot\SysWOW64\WindowsPowerShell\v1.0") {
    foreach ($n in 'mshta.exe', 'powershell.exe', 'cmd.exe') {
      $f = Join-Path $dir $n
      if (Test-Path -LiteralPath $f) { $known[(Get-Sha256 $f)] = $true }
    }
  }
  foreach ($f in $files) {
    try { if (-not $known.ContainsKey((Get-Sha256 $f.FullName))) { return $false } } catch { return $false }
  }
  return $true
}

function Get-Sha256([string]$Path) {
  # .NET directly: Get-FileHash can be missing when Windows PowerShell inherits pwsh 7's module path.
  $sha = [Security.Cryptography.SHA256]::Create()
  $stream = [IO.File]::OpenRead($Path)
  try { return [BitConverter]::ToString($sha.ComputeHash($stream)) } finally { $stream.Dispose(); $sha.Dispose() }
}

function Get-GamesRootProcesses {
  # Full process scan: only used by the start gate, Stop-Activity and stub cleanup.
  # Only processes running from a marked stub folder count; anything else under GamesRoot is
  # not ours.
  $prefix = [IO.Path]::GetFullPath($GamesRoot).TrimEnd('\') + '\'
  # Avoid querying every Windows process when no managed directories exist.
  try {
    $marked = $false
    foreach ($dir in [IO.Directory]::EnumerateDirectories($GamesRoot)) {
      if (Test-StubFolder $dir) { $marked = $true; break }
    }
    if (-not $marked) { return }
  } catch { } # Fall through to the normal ownership checks on enumeration errors.
  $owned = @{}
  return @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
    if (-not ($_.ExecutablePath -and $_.ExecutablePath.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase))) { return $false }
    $top = $_.ExecutablePath.Substring($prefix.Length).Split('\')[0]
    if (-not $owned.ContainsKey($top)) { $owned[$top] = Test-StubFolder (Join-Path $prefix $top) }
    return $owned[$top]
  })
}

function Remove-StaleStubs {
  # Startup cleanup: delete marked stub folders left by earlier runs when nothing is running.
  if ((Get-ActivityState).Running -or @(Get-GamesRootProcesses).Count -gt 0) { return }
  Get-ChildItem -LiteralPath $GamesRoot -Directory -ErrorAction SilentlyContinue |
    Where-Object { Test-StubFolder $_.FullName } |
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
}

function Remove-GameStub {
  # Delete Games\<Game>\ unless something still runs from it. Never leaves GamesRoot and
  # never touches a folder without the stub marker.
  param($Record)
  $root = [string]$Record.GameRoot
  if ([string]::IsNullOrWhiteSpace($root)) { return }
  try {
    $gamesNorm = [IO.Path]::GetFullPath($GamesRoot).TrimEnd('\')
    $rootNorm = [IO.Path]::GetFullPath($root).TrimEnd('\')
    if (-not $rootNorm.StartsWith($gamesNorm + '\', [StringComparison]::OrdinalIgnoreCase)) { return }
    if (-not (Test-StubFolder $rootNorm)) { return }
    Start-Sleep -Milliseconds 250   # let the just-exited host release its file handles
    $busy = @(Get-GamesRootProcesses | Where-Object { $_.ExecutablePath.StartsWith($rootNorm + '\', [StringComparison]::OrdinalIgnoreCase) })
    if ($busy.Count -gt 0) { return }
    Remove-Item -LiteralPath $rootNorm -Recurse -Force -ErrorAction SilentlyContinue
  } catch {}
}

function Complete-ActivityRun {
  <#
    The single place a run is finished and the only writer of local completion.
    A run counts as completed only when the HTA wrote done.flag with this run's id
    (its countdown reached zero). Idempotent. Returns 'completed' or 'stopped'.
  #>
  param([Parameter(Mandatory)]$Record)
  $completed = $false
  $doneFile = Get-RunPath 'done.flag'
  if (Test-Path -LiteralPath $doneFile) {
    try { $completed = ((Get-Content -LiteralPath $doneFile -Raw).Trim() -eq [string]$Record.RunId) } catch {}
  }
  if ($completed -and $Record.QuestId) {
    try { [void](Add-LocalCompletedQuest -QuestId ([string]$Record.QuestId) -Name ([string]$Record.QuestName) -App ([string]$Record.QuestApp) -Source 'run-complete') } catch {}
  }
  Remove-GameStub $Record
  Remove-Item -LiteralPath (Get-RunPath 'active.json') -Force -ErrorAction SilentlyContinue
  Clear-RunFlags
  if ($completed) { return 'completed' }
  return 'stopped'
}

function Complete-ElapsedRun {
  # The run was still alive at its end time, so it ran the full duration. Record that and
  # stop it, even if the HTA's own countdown didn't get to close the window.
  param([Parameter(Mandatory)]$Record)
  Set-Content -LiteralPath (Get-RunPath 'done.flag') -Value ([string]$Record.RunId)
  [void](Stop-Activity -Quiet)
}

function Stop-Activity {
  param([switch]$Quiet)
  $rec = Read-ActivityMarker
  $targets = New-Object System.Collections.Generic.List[object]
  if ($rec -and $rec.Pid) {
    $proc = Get-Process -Id ([int]$rec.Pid) -ErrorAction SilentlyContinue
    # Same check as Get-ActivityState: a reused PID belongs to someone else, so never kill it.
    $expectedName = [IO.Path]::GetFileNameWithoutExtension([string]$rec.ExePath)
    if ($proc -and $proc.ProcessName -eq $expectedName) {
      foreach ($c in @(Get-CimInstance Win32_Process -Filter "ParentProcessId = $([int]$rec.Pid)" -ErrorAction SilentlyContinue)) {
        $targets.Add(@{ Id = [int]$c.ProcessId; Name = $c.Name })
      }
      $targets.Add(@{ Id = [int]$rec.Pid; Name = $proc.ProcessName })
    }
  }
  foreach ($p in @(Get-GamesRootProcesses)) { $targets.Add(@{ Id = [int]$p.ProcessId; Name = $p.Name }) }

  $seen = @{}
  $stopped = 0
  foreach ($t in $targets) {
    if ($seen.ContainsKey($t.Id)) { continue }
    $seen[$t.Id] = $true
    Stop-Process -Id $t.Id -Force -ErrorAction SilentlyContinue
    $stopped++
    if (-not $Quiet) { Write-Ok "Stopped PID $($t.Id) ($($t.Name))" }
  }
  if ($stopped -gt 0) { Start-Sleep -Milliseconds 300 }
  if ($rec) { [void](Complete-ActivityRun $rec) }
  if (-not $Quiet) {
    if ($stopped -eq 0) { Write-Warn2 'No activity processes were running.' } else { Write-Ok "Stopped $stopped process(es)." }
  }
  return $stopped
}

function Get-ActivityState {
  <#
    Cheap per-tick state: marker + Get-Process only (no process scan). Reconciles runs that
    ended while nobody was watching, and completes a run still alive 3 s past its end (the page's own close didn't fire).
  #>
  $rec = Read-ActivityMarker
  if ($rec) {
    $proc = Get-Process -Id ([int]$rec.Pid) -ErrorAction SilentlyContinue
    $expectedName = [IO.Path]::GetFileNameWithoutExtension([string]$rec.ExePath)
    if (-not $proc -or $proc.ProcessName -ne $expectedName) {
      [void](Complete-ActivityRun $rec)
      $rec = $null
    } elseif ([long]$rec.EndsAtMs -gt 0 -and [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() -gt ([long]$rec.EndsAtMs + 3000)) {
      Complete-ElapsedRun $rec
      $rec = $null
    }
  }
  if (-not $rec) {
    return [pscustomobject]@{ Running = $false; Record = $null; Remaining = $null; StatusLine = 'No activity running' }
  }
  $status = "Playing: $($rec.Game) (PID $($rec.Pid))"
  $remaining = $null
  if ([long]$rec.EndsAtMs -gt 0) {
    $remaining = [int][Math]::Max(0, [Math]::Ceiling(([long]$rec.EndsAtMs - [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()) / 1000))
    $status += ' | left ' + (Format-SecondsShort $remaining) + ' (ends ' + (ConvertFrom-UnixMs ([long]$rec.EndsAtMs)).ToString('HH:mm:ss') + ')'
  }
  return [pscustomobject]@{ Running = $true; Record = $rec; Remaining = $remaining; StatusLine = $status }
}

function Test-ActivityBusy {
  # Start gate: true when a tracked or orphaned activity is running. -Warn explains why.
  param([switch]$Warn)
  $state = Get-ActivityState
  $line = $state.StatusLine
  $busy = $state.Running
  if (-not $busy) {
    $orphan = @(Get-GamesRootProcesses)
    if ($orphan.Count -gt 0) { $busy = $true; $line = "Playing: $($orphan[0].Name) (PID $($orphan[0].ProcessId))" }
  }
  if ($busy -and $Warn) {
    Write-Host ''
    Write-Warn2 'An activity is already running — only one at a time.'
    Write-Host ("  Current : {0}" -f $line) -ForegroundColor Yellow
    Write-Host '  Wait for it to finish, or stop it first (menu [3] or .\DiscordGames.ps1 -Stop).' -ForegroundColor DarkGray
    Write-Host ''
  }
  return $busy
}

function Hide-ActivityWindow {
  <#
    Minimize the host's real window without activating it. Process.MainWindowHandle points at
    a hidden helper window of mshta, and touching that one freezes the page's timers, so find
    the "HTML Application Host Window Class" window by process id instead. The page sizes
    itself (resizeTo) before this runs, so restoring it later gives a compact window.
  #>
  param([Parameter(Mandatory)][int]$ProcessId)
  try {
    if (-not ('DiscordGames.HostWindow' -as [type])) {
      Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
namespace DiscordGames {
  public static class HostWindow {
    delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc proc, IntPtr lParam);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Auto)] static extern int GetClassName(IntPtr hWnd, StringBuilder text, int max);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr hWnd, int command);
    public static bool Minimize(uint processId) {
      bool done = false;
      EnumWindows((h, l) => {
        uint pid; GetWindowThreadProcessId(h, out pid);
        if (pid != processId || !IsWindowVisible(h)) return true;
        StringBuilder cls = new StringBuilder(64); GetClassName(h, cls, 64);
        if (cls.ToString().StartsWith("HTML Application Host")) { ShowWindow(h, 7); done = true; }
        return true;
      }, IntPtr.Zero);
      return done;
    }
  }
}
'@
    }
    for ($i = 0; $i -lt 10; $i++) {
      if ([DiscordGames.HostWindow]::Minimize([uint32]$ProcessId)) { return }
      Start-Sleep -Milliseconds 200
    }
  } catch {
    Write-Warn2 'Could not minimize the activity window. You can minimize it manually.'
  }
}

function Start-Activity {
  # Launch the renamed mshta host for one run and write the active marker.
  param(
    [Parameter(Mandatory)]$App,
    [Parameter(Mandatory)]$Exe,
    [int]$DurationSeconds = 0,
    $Quest = $null,
    [switch]$IsQueue
  )
  if (Test-ActivityBusy) { throw 'Blocked: an activity is already running. Stop it first, or wait until it finishes.' }

  $stub = New-ActivityExecutable -DetectablePath $Exe.name -GameName $App.name -AppId $App.id
  if (-not (Test-Path -LiteralPath $RunDir)) { New-Item -ItemType Directory -Force -Path $RunDir | Out-Null }
  Clear-RunFlags

  $runId = [guid]::NewGuid().ToString('N')
  $startedMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
  $endsMs = if ($DurationSeconds -gt 0) { $startedMs + (1000L * $DurationSeconds) } else { 0L }
  $questName = if ($Quest) { [string]$Quest.Name } else { '' }

  $hta = Get-RunPath 'activity-host.hta'
  [void](Write-ActivityHostHta -Path $hta -GameName $App.name -DetectablePath $Exe.name -RunId $runId `
    -DurationSeconds $DurationSeconds -EndsAtMs $endsMs -QuestName $questName -IsQueue:$IsQueue)

  # The renamed mshta.exe owns the GUI window, so Discord matches it by exe path suffix.
  try {
    $p = Start-Process -FilePath $stub.FullPath -WorkingDirectory $stub.WorkingDir `
      -ArgumentList "`"$hta`"" -WindowStyle Minimized -PassThru
  } catch {
    throw "Failed to start activity process: $_. Host file: $hta"
  }
  Start-Sleep -Milliseconds 1500
  try { $p.Refresh() } catch {}
  if ($null -eq $p -or $p.HasExited) { throw "Activity process exited immediately. Host file: $hta" }
  Hide-ActivityWindow -ProcessId $p.Id

  $record = [pscustomobject]@{
    RunId           = $runId
    Pid             = $p.Id
    Game            = [string]$App.name
    AppId           = [string]$App.id
    ExePath         = $stub.FullPath
    GameRoot        = $stub.GameRoot
    StartedAtMs     = $startedMs
    EndsAtMs        = $endsMs
    DurationSeconds = $DurationSeconds
    QuestId         = if ($Quest) { [string]$Quest.Id } else { '' }
    QuestName       = $questName
    QuestApp        = if ($Quest) { [string]$Quest.App } else { '' }
  }
  Save-Json -Path (Get-RunPath 'active.json') -Object $record
  return $record
}

function Wait-WithControls {
  <#
    Poll once per 250 ms until a run ends (-Record) or a gap elapses (no -Record).
    Returns 'completed' | 'stopped' | 'detach' | 'skip' | 'stop' | 'elapsed'.
    Queue-mode flags are checked BEFORE the process-exit check, so an HTA Skip / Exit
    button (which closes the window) is never mistaken for an early stop. Skip is ignored
    until -SkipFloorUntil so a stale flag can't zero a gap; stop always works.
  #>
  param(
    $Record = $null,
    [Parameter(Mandatory)][datetime]$Until,
    [ValidateSet('Detach', 'Queue')][string]$Mode = 'Detach',
    [datetime]$SkipFloorUntil = [datetime]::MinValue,
    [int]$TotalSeconds = 0,
    [switch]$ShowCountdown,
    [string[]]$Footer = @()   # key-hint rows (Write-HintRow markup) drawn below the countdown
  )
  $unbounded = ($Until -eq [datetime]::MaxValue)
  # Reserve a blank line, the countdown row, a blank line and the footer rows, so the key
  # hints sit at the bottom. $row is the countdown row.
  $row = -1
  $reserved = 3 + $Footer.Count
  if ($ShowCountdown) {
    for ($n = 0; $n -lt $reserved; $n++) { Write-Host '' }
    try { $row = [Console]::CursorTop - $reserved + 1 } catch {}
    if ($row -ge 1) { for ($f = 0; $f -lt $Footer.Count; $f++) { Write-HintRow -Y ($row + 2 + $f) -Text $Footer[$f] } }
    else { $row = -1 }
  }
  $watched = $null
  $lastLeft = $null
  $prevCtrlC = $false
  $ctrlCArmed = $false
  try { $prevCtrlC = [Console]::TreatControlCAsInput; [Console]::TreatControlCAsInput = $true; $ctrlCArmed = $true } catch {}

  try {
    while ($true) {
      $now = Get-Date

      if ($Mode -eq 'Queue') {
        $sig = Get-RunFlag
        if ($sig -eq 'stop') { return 'stop' }
        if ($sig -eq 'skip') {
          if ($now -ge $SkipFloorUntil) { return 'skip' }
          Clear-RunFlags
        }
      }

      if ($Record) {
        if (-not $watched) { $watched = Get-Process -Id ([int]$Record.Pid) -ErrorAction SilentlyContinue }
        if (-not $watched -or $watched.HasExited) { return (Complete-ActivityRun $Record) }
        if (-not $unbounded -and $now -gt $Until.AddSeconds(3)) {
          Complete-ElapsedRun $Record
          return 'completed'
        }
      } elseif ($now -ge $Until) {
        return 'elapsed'
      }

      try {
        while ([Console]::KeyAvailable) {
          $action = Get-WaitAction -Key ([Console]::ReadKey($true)) -Mode $Mode
          if ($action -eq 'skip' -and -not $Record -and $now -lt $SkipFloorUntil) { $action = $null }
          if ($action) { return $action }
        }
      } catch {}

      if ($ShowCountdown) {
        # MaxValue (open-ended) is centuries away and overflows [int], so only timed waits count down.
        $left = 0
        if (-not $unbounded) { $left = [int][Math]::Max(0, [Math]::Ceiling(($Until - $now).TotalSeconds)) }
        if ($left -eq $lastLeft) { Start-Sleep -Milliseconds 250; continue }
        $lastLeft = $left
        if ($unbounded) {
          $line = '  Running  ·  no time limit'
        } elseif ($Record) {
          $pct = if ($TotalSeconds -gt 0) { [int][Math]::Min(100, [Math]::Max(0, [Math]::Round((($TotalSeconds - $left) / [double]$TotalSeconds) * 100))) } else { 0 }
          $line = '  {0} left  ·  ends {1}  {2} {3}%' -f (Format-SecondsShort $left), $Until.ToString('HH:mm:ss'), (Format-ProgressBar $pct), $pct
        } else {
          $line = '  Next quest in {0}  ·  at {1}' -f (Format-SecondsShort $left), $Until.ToString('HH:mm:ss')
        }
        if ($row -ge 0) { Write-ConsoleRow -Y $row -Text $line -Fg White }
        else { Write-Host ($line + '   ') -NoNewline; Write-Host "`r" -NoNewline }
      }
      Start-Sleep -Milliseconds 250
    }
  } finally {
    if ($watched) { $watched.Dispose() }
    if ($ctrlCArmed) { try { [Console]::TreatControlCAsInput = $prevCtrlC } catch {} }
    if ($ShowCountdown) {
      # The hints are stale once the wait ends: clear them and continue under the countdown.
      # Without cursor control, just end the \r countdown line.
      $moved = $false
      if ($row -ge 0) {
        try {
          for ($f = 0; $f -lt $Footer.Count; $f++) { Write-ConsoleRow -Y ($row + 2 + $f) -Text '' }
          [Console]::SetCursorPosition(0, $row + 1); $moved = $true
        } catch {}
      }
      if (-not $moved) { Write-Host '' }
    }
    Clear-KeyBuffer
  }
}

function Format-ProgressBar {
  # '[####----------------]' for 0-100 %, ASCII so every console font renders it.
  param([int]$Percent, [int]$Width = 20)
  $fill = [int][Math]::Round([Math]::Min(100, [Math]::Max(0, $Percent)) * $Width / 100)
  return '[' + ('#' * $fill) + ('-' * ($Width - $fill)) + ']'
}

function Wait-SingleRun {
  # Shared by quest and free single runs: show status, wait (detachable), report the outcome.
  param([Parameter(Mandatory)]$Record)
  Clear-UiScreen
  Write-Host 'Activity running' -ForegroundColor Magenta
  Write-Host ''
  Write-Host '  Activity runs minimized. Restore its taskbar window to see the countdown.' -ForegroundColor DarkGray
  Write-Host ''
  if ($Record.QuestName) { Write-Host ("  Quest : {0}" -f $Record.QuestName) -ForegroundColor Gray }
  Write-Host ("  Game  : {0}" -f $Record.Game)
  Write-Host ("  PID   : {0}" -f $Record.Pid)
  $until = [datetime]::MaxValue
  if ([long]$Record.EndsAtMs -gt 0) {
    $until = ConvertFrom-UnixMs ([long]$Record.EndsAtMs)
    Write-Host ("  Ends  : {0}" -f $until.ToString('HH:mm:ss'))
    if ($Record.QuestId) { Write-Host '  Note  : hidden from [1] only after the timed run finishes' -ForegroundColor DarkGray }
  } else {
    Write-Host '  Note  : open-ended run — it stays up until you stop it' -ForegroundColor DarkGray
  }
  $footer = @(
    '{Enter} / {Esc} / {Left} / {B} back to menu  |  the activity keeps running'
    'To stop early: back to menu, then {3} Stop'
  )
  $result = Wait-WithControls -Record $Record -Until $until -Mode Detach -ShowCountdown -TotalSeconds ([int]$Record.DurationSeconds) -Footer $footer
  Write-Host ''
  if ($result -eq 'detach') {
    Write-Ok 'Back to menu — activity keeps running.'
    if (-not $Compact) { Start-Sleep -Milliseconds 600 }
  } elseif ($result -eq 'completed') {
    if ($Record.QuestId) { Write-Ok 'Run finished. Check progress and claim in Discord; this quest is hidden locally.' } else { Write-Ok 'Done.' }
    Start-Sleep -Milliseconds 800
  } else {
    Write-Warn2 'Stopped early — quest was NOT marked complete locally.'
    Start-Sleep -Milliseconds 800
  }
  return $result
}

function Resolve-QuestLaunch {
  <#
    Find the detectable game for a quest. Discord only counts the task's own app ids, so match
    by id; the name is a fallback only for exports without ids. Returns App + Exe, or App/Exe
    $null with Problem 'no-windows-exe' (listed, but Discord has no Windows exe to detect) or
    'not-detectable' (not in Discord's detectable list).
  #>
  param([Parameter(Mandatory)]$Quest)
  $ids = @($Quest.AppIds | Where-Object { $_ } | ForEach-Object { [string]$_ })
  $listed = $null
  if ($ids.Count -gt 0) {
    $byId = Get-DetectableIndex
    foreach ($id in $ids) {
      $a = $byId[$id]
      if (-not $a) { continue }
      $exes = @(Get-Win32Executables $a)
      if ($exes.Count -gt 0) { return [pscustomobject]@{ App = $a; Exe = (Get-PreferredExecutable $exes); Problem = $null } }
      if (-not $listed) { $listed = $a }
    }
  } else {
    $a = @(Find-DetectableGames -Query $Quest.App) | Select-Object -First 1
    if ($a) { return [pscustomobject]@{ App = $a; Exe = (Get-PreferredExecutable @(Get-Win32Executables $a)); Problem = $null } }
  }
  $problem = if ($listed) { 'no-windows-exe' } else { 'not-detectable' }
  return [pscustomobject]@{ App = $listed; Exe = $null; Problem = $problem }
}

function Get-QuestLaunchHint {
  # One-line reason a quest can't start, for the picker and the start screen.
  param([Parameter(Mandatory)][string]$Problem)
  switch ($Problem) {
    'no-windows-exe' { return "can't start: no Windows exe in Discord yet" }
    'not-detectable' { return "can't start: not detectable by Discord" }
  }
  return ''
}

function Write-QuestLaunchProblem {
  param([Parameter(Mandatory)]$Quest, [Parameter(Mandatory)][string]$Problem)
  if ($Problem -eq 'no-windows-exe') {
    Write-Err2 "Can't start '$($Quest.App)': Discord lists it, but with no Windows exe to detect."
    Write-Info '  Discord recognizes a game by its exe path, and none is published for this one yet,'
    Write-Info '  so there is nothing to imitate. This usually changes near the game''s release;'
    Write-Info '  the list refreshes hourly, so try again later.'
  } else {
    Write-Err2 "Can't start '$($Quest.App)': it isn't in Discord's detectable games list."
    Write-Info '  Discord only counts playtime for games it can detect. Try again after the game'
    Write-Info '  appears in Discord''s list (it refreshes hourly).'
  }
}

function Invoke-QuestRun {
  <#
    Run one quest (detachable) or an automatic queue of several with random 30-60 s gaps.
    Skipped / stopped / closed runs are never marked complete.
  #>
  param([Parameter(Mandatory)][object[]]$Quests)

  if (Test-ActivityBusy -Warn) { Wait-ForUserContinue; return }
  $multi = $Quests.Count -gt 1
  if ($multi) {
    Write-Host ''
    Write-Ok ("Queue: {0} PLAY quest(s)" -f $Quests.Count)
    Write-Info 'Each quest runs for its remaining time plus 30 seconds; the next starts automatically.'
    Write-Info 'You can minimize this console; keep it open until the queue finishes.'
    Start-Sleep -Milliseconds 800
  }
  Clear-RunFlags

  $queueStopped = $false
  $i = 0
  foreach ($q in $Quests) {
    $i++
    if ((Get-LocalCompletedQuestIds) -contains $q.Id) {
      Write-Info ("[{0}/{1}] Skip (already complete): {2}" -f $i, $Quests.Count, $q.Name)
      continue
    }
    try {
      $secs = Get-QuestRunSeconds $q
      Clear-UiScreen
      Write-Host $(if ($multi) { 'Quest queue' } else { 'Start quest' }) -ForegroundColor Magenta
      if ($multi) { Write-Host ("  [{0}/{1}] {2}" -f $i, $Quests.Count, $q.Name) -ForegroundColor Green } else { Write-Host ("  Quest : {0}" -f $q.Name) }
      Write-Host ("  Game  : {0}" -f $q.App)
      Write-Host ("  Run   : {0}" -f (Format-SecondsShort $secs))
      Write-Host '  Starting...' -ForegroundColor DarkGray

      $launch = Resolve-QuestLaunch -Quest $q
      if ($launch.Problem) {
        Write-Host ''
        Write-QuestLaunchProblem -Quest $q -Problem $launch.Problem
        if (-not $multi) { Wait-ForUserContinue; return }
        Write-Info '  Skipping to the next quest...'
        Start-Sleep -Seconds 5
        continue
      }
      $rec = Start-Activity -App $launch.App -Exe $launch.Exe -DurationSeconds $secs -Quest $q -IsQueue:$multi

      if (-not $multi) { [void](Wait-SingleRun -Record $rec); return }

      $until = ConvertFrom-UnixMs ([long]$rec.EndsAtMs)
      Clear-UiScreen
      Write-Host 'Quest queue' -ForegroundColor Magenta
      Write-Host ("  [{0}/{1}] {2}" -f $i, $Quests.Count, $q.Name) -ForegroundColor Green
      Write-Host ("  Game  : {0}" -f $rec.Game)
      Write-Host ("  Ends  : {0}" -f $until.ToString('HH:mm:ss'))

      $result = Wait-WithControls -Record $rec -Until $until -Mode Queue -ShowCountdown -TotalSeconds $secs `
        -Footer '{S} skip quest  |  {Q} / {Esc} / {Left} / {B} exit queue  |  or use the activity window buttons'
      Write-Host ''
      if ($result -eq 'stop') {
        [void](Stop-Activity -Quiet)
        Write-Warn2 "Queue stopped: $($q.Name) (not marked complete)"
        $queueStopped = $true
      } elseif ($result -eq 'skip') {
        [void](Stop-Activity -Quiet)
        # Let the dying HTA settle so it can't write a stale flag after we clear.
        Start-Sleep -Milliseconds 600
        Clear-RunFlags
        Write-Warn2 "Skipped: $($q.Name) (not marked complete)"
      } elseif ($result -eq 'completed') {
        Write-Ok "Finished: $($q.Name)"
      } else {
        Write-Warn2 "Stopped early: $($q.Name) (not marked complete)"
      }
    } catch {
      if ($multi) { Write-Err2 "Quest error (continuing to next): $_" } else { Write-Err2 "Quest error: $_" }
      try { [void](Stop-Activity -Quiet) } catch {}
      if (-not $multi) { Wait-ForUserContinue; return }   # let the user read why it failed
      Start-Sleep -Seconds 3
    }

    if ($queueStopped) { break }
    if ($i -lt $Quests.Count) {
      $gap = Get-Random -Minimum 30 -Maximum 61
      $gapEnd = (Get-Date).AddSeconds($gap)
      $floor = (Get-Date).AddSeconds([Math]::Min(15, $gap))
      $gapResult = Wait-WithControls -Until $gapEnd -Mode Queue -SkipFloorUntil $floor -ShowCountdown `
        -Footer '{S} skip the wait (after 15 s)  |  {Q} / {Esc} / {Left} / {B} exit queue'
      Clear-RunFlags
      if ($gapResult -eq 'stop') {
        Write-Warn2 'Queue stopped during gap.'
        $queueStopped = $true
        break
      }
    }
  }

  if ($multi) {
    Clear-UiScreen
    Write-Host 'Queue finished' -ForegroundColor Magenta
    Write-Host ''
    if ($queueStopped) { Write-Warn2 'Queue was stopped early. Skipped quests were NOT marked complete.' } else { Write-Ok 'All selected quests processed.' }
    Write-Host '  Claim rewards in Discord if ready.' -ForegroundColor Gray
    Write-Host '  Re-import Your_Quests.json (menu [4]) when you want Discord truth again.' -ForegroundColor Gray
    Wait-ForUserContinue
  }
}

#endregion

#region Flows and menus

function Invoke-FreeActivity {
  # Any detectable game, not tied to a quest. Used by menu [2] and the -Game / -Duration CLI.
  param([string]$GameQuery, [string]$DurationText, [switch]$FromMenu)

  if (Test-ActivityBusy -Warn) { if ($FromMenu) { Wait-ForUserContinue }; return }

  if ([string]::IsNullOrWhiteSpace($GameQuery)) {
    Write-Host ''
    Write-Info 'Free game activity (any detectable game — not tied to a quest).'
    Write-Host '  Tip: for PLAY quests use menu [1] instead.' -ForegroundColor DarkGray
    Write-Host ''
    while ($true) {
      # $GameQuery is [string], so read into an untyped variable to keep $null (= back).
      $typed = Read-UserText -Prompt 'Search for a game (name or exe fragment, Esc / Left = back)' -AllowBack:$FromMenu
      if ($null -eq $typed) { return }
      $GameQuery = $typed
      if (-not [string]::IsNullOrWhiteSpace($GameQuery)) { break }
      Write-Warn2 'Enter a search term.'
    }
  }

  $found = @(Find-DetectableGames -Query $GameQuery)
  if ($found.Count -eq 0) {
    Write-Err2 "No Windows-detectable games matched '$GameQuery'."
    Write-Info 'Tip: try a shorter fragment, e.g. "delta", "valorant", "overwatch".'
    if ($FromMenu) { Wait-ForUserContinue }
    return
  }

  $app = $found | Where-Object { $_.name -eq $GameQuery } | Select-Object -First 1
  if (-not $app -and $found.Count -eq 1) { $app = $found[0] }
  if (-not $app) {
    $shown = @($found | Select-Object -First 25)
    $options = @(for ($n = 0; $n -lt $shown.Count; $n++) {
      [pscustomobject]@{ Key = [string]($n + 1); Label = ('{0}  ({1} exe)' -f $shown[$n].name, @(Get-Win32Executables $shown[$n]).Count); Color = 'Gray'; Enabled = $true; Value = $shown[$n] }
    })
    $title = 'Select game'
    if ($found.Count -gt 25) { $title += " (first 25 of $($found.Count) — refine your search for more)" }
    $app = Select-FromMenuOptions -Options $options -Title $title -AllowBack
    if ($null -eq $app) { return }
  }

  $exe = Get-PreferredExecutable @(Get-Win32Executables $app)
  $secs = Read-DurationSeconds -Existing $DurationText
  if ($null -eq $secs) { return }
  if (Test-ActivityBusy -Warn) { if ($FromMenu) { Wait-ForUserContinue }; return }

  Clear-UiScreen
  Write-Host 'Starting activity' -ForegroundColor Magenta
  Write-Host ''
  Write-Host ("  Game     : {0}" -f $app.name)
  Write-Host ("  Exe      : {0}" -f $exe.name)
  Write-Host ("  Duration : {0}" -f $(if ($secs -gt 0) { Format-SecondsShort $secs } else { 'until closed manually' }))
  Write-Host '  Opening activity window...' -ForegroundColor DarkGray

  $rec = Start-Activity -App $app -Exe $exe -DurationSeconds $secs
  [void](Wait-SingleRun -Record $rec)
}

function Invoke-QuestPicker {
  # Checklist -> action (start / hide / back). Loops instead of recursing on "back".
  $hints = $null
  while ($true) {
    $playable = @(Get-PlayableQuests)
    if ($playable.Count -eq 0) {
      Write-Host ''
      Write-Warn2 'No enrolled PLAY_ON_DESKTOP quests ready to start.'
      Write-Info 'Only quests you have accepted in Discord (ENROLLED) can be started here.'
      Write-Info 'Accept the quest in Discord Quests, then re-import (menu [4]).'
      Wait-ForUserContinue
      return
    }

    $header = 'Select one or more quests'
    $hidden = @(Get-LocalCompletedQuestIds).Count
    if ($hidden -gt 0) { $header += "  (hiding $hidden locally marked complete)" }
    $state = Get-ActivityState
    if ($state.Running) { $header += "  | BUSY: $($state.Record.Game)" }

    # Flag quests whose game Discord can't detect, so the reason shows before starting.
    # Once per visit (it may fetch the list); best effort: with no network and no cached
    # list, quests just show without a hint.
    if ($null -eq $hints) {
      $hints = @{}
      Write-Host ''
      if (-not $Compact) { Write-Info "Checking Discord's detectable games list..." }
      try {
        foreach ($q in $playable) {
          $problem = (Resolve-QuestLaunch -Quest $q).Problem
          if ($problem) { $hints[$q.Id] = Get-QuestLaunchHint $problem }
        }
      } catch { $hints = @{} }
    }

    $options = @(foreach ($q in $playable) {
      if ($hints.ContainsKey($q.Id)) {
        [pscustomobject]@{ Key = $null; Label = ('{0}  ({1})' -f (Format-QuestLine $q), $hints[$q.Id]); Color = 'DarkGray'; Enabled = $true; Value = $q }
      } else {
        [pscustomobject]@{ Key = $null; Label = (Format-QuestLine $q); Color = 'Gray'; Enabled = $true; Value = $q }
      }
    })
    $picked = Select-FromMenuOptions -Options $options -Title $header -MultiSelect -AllowBack `
      -Footer '{Space} toggle  |  {A} all  |  {N} none  |  {Enter} continue  |  {Left} / {B} / {Esc} back'
    if ($null -eq $picked) { return }
    $selected = @($picked)
    $n = $selected.Count

    $lines = New-Object System.Collections.Generic.List[object]
    $lines.Add('Selected quests'); $lines.Add('')
    foreach ($q in $selected) { $lines.Add('  ' + (Format-QuestLine $q)) }
    $lines.Add('')
    if ($state.Running) { $lines.Add("Activity running: $($state.StatusLine) — start is blocked until it ends or you stop it."); $lines.Add('') }
    $lines.Add('What do you want to do?')

    $startLabel = if ($n -eq 1) { 'Start this quest' } else { "Start selected ($n) automatically — 30-60 sec gaps" }
    if ($state.Running) { $startLabel += '  (blocked — activity already running)' }
    $markLabel = if ($n -eq 1) { 'Hide this quest from list' } else { "Hide selected ($n) from list" }
    $actions = @(
      [pscustomobject]@{ Key = '1'; Label = $startLabel; Color = $(if ($state.Running) { 'DarkGray' } else { 'Green' }); Enabled = (-not $state.Running); Value = 'start' }
      [pscustomobject]@{ Key = '2'; Label = $markLabel; Color = 'Yellow'; Enabled = $true; Value = 'mark' }
      [pscustomobject]@{ Key = '0'; Label = 'Back to selection'; Color = 'DarkGray'; Enabled = $true; Value = 'back' }
    )
    $action = Select-FromMenuOptions -Options $actions -Title $lines.ToArray() -AllowBack
    if ($null -eq $action -or $action -eq 'back') { continue }

    if ($action -eq 'mark') {
      $summary = @('Hide from [1] locally (does not claim on Discord):', '') + @($selected | ForEach-Object { '  ' + (Format-QuestLine $_) })
      if (-not (Confirm-MenuAction -Title 'Mark completed' -Summary $summary -ConfirmLabel 'Mark completed' -ConfirmColor 'Yellow')) {
        Write-Info 'Cancelled — nothing was hidden.'
        return
      }
      $count = 0
      foreach ($q in $selected) { if (Add-LocalCompletedQuest -QuestId $q.Id -Name $q.Name -App $q.App -Source 'manual-mark') { $count++ } }
      Write-Ok ("Hidden {0} quest(s)." -f $count)
      return
    }

    if ($n -gt 1) {
      $summary = @(("  {0} quests, automatic starts with 30-60 second gaps" -f $n), '') + @($selected | ForEach-Object { '  ' + (Format-QuestLine $_) })
      if (-not (Confirm-MenuAction -Title 'Start queue' -Summary $summary -ConfirmLabel 'Start queue')) {
        Write-Info 'Cancelled.'
        return
      }
    }
    Invoke-QuestRun -Quests $selected
    return
  }
}

function Get-QuestsHelpRows {
  # The import screen's text. It is the menu title, because the menu clears the screen
  # before drawing, so anything printed above it would vanish.
  param([string]$Intro = '')
  $rows = @()
  if ($Intro) { $rows += [pscustomobject]@{ Text = $Intro; Color = 'Green' } }
  $rows += @(
    ''
    [pscustomobject]@{ Text = 'Update Your_Quests.json — copy the response from Discord DevTools:'; Color = 'Cyan' }
    ''
  )
  $rows += @($script:ImportSteps | ForEach-Object { [pscustomobject]@{ Text = "  $_"; Color = 'DarkGray' } })
  $rows += ''
  $rows += [pscustomobject]@{ Text = "Quests file: $QuestsFile"; Color = 'Cyan' }
  if (Test-QuestsExportReady) {
    $fi = Get-Item -LiteralPath $QuestsFile
    $rows += [pscustomobject]@{ Text = ('Ready ({0:N0} KB, updated {1})' -f ($fi.Length / 1KB), $fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm')); Color = 'Green' }
  } else {
    $rows += [pscustomobject]@{ Text = 'No quests imported yet — follow the steps above, then choose Import.'; Color = 'Yellow' }
  }
  return $rows + @('', 'What do you want to do?')
}

function Show-QuestsHelp {
  param([string]$Intro = '')
  $options = @(
    [pscustomobject]@{ Key = '1'; Label = 'Import from clipboard now'; Color = 'Green'; Enabled = $true; Value = 'import' }
    [pscustomobject]@{ Key = '0'; Label = 'Back'; Color = 'DarkGray'; Enabled = $true; Value = 'back' }
  )
  $action = Select-FromMenuOptions -Options $options -Title (Get-QuestsHelpRows -Intro $Intro) -AllowBack
  if ($action -eq 'import') {
    Write-Host ''
    if (Import-QuestsFromClipboard) {
      Write-Host ''
      Write-Info 'Quest list refreshed. Use menu [1] to start quest games.'
    }
    Wait-ForUserContinue
  }
}

function Show-Credits {
  $links = @(
    @{ Label = 'DysektAI  —  GitHub';       Color = 'Green';  Url = 'https://github.com/DysektAI' }
    @{ Label = 'DysektAI  —  Website';      Color = 'Cyan';   Url = 'https://DysektAI.com/' }
    @{ Label = 'Err0rCZE  —  GitHub';       Color = 'Yellow'; Url = 'https://github.com/ErrorCZE' }
    @{ Label = 'Err0rCZE  —  TarkovBot.eu'; Color = 'Yellow'; Url = 'https://tarkovbot.eu/' }
  )
  $title = @($script:BannerRows) + @(
    '', '  Credits', '',
    '  Built by DysektAI',
    '  Special thanks to Err0rCZE for sharing the details that made this possible.',
    '  Offline PLAY-quest helper — no Discord token stored.',
    '', '  Open a link', ''
  )
  $selected = 0
  while ($true) {
    $options = @(for ($i = 0; $i -lt $links.Count; $i++) {
      [pscustomobject]@{ Key = [string]($i + 1); Label = $links[$i].Label; Color = $links[$i].Color; Enabled = $true; Value = [string]$i }
    }) + [pscustomobject]@{ Key = '0'; Label = 'Back to main menu'; Color = 'DarkGray'; Enabled = $true; Value = 'back' }
    $choice = Select-FromMenuOptions -Options $options -Title $title -SelectedIndex $selected -AllowBack `
      -Footer '{Up/Down} or {W/S} move  |  {Enter} open  |  {Left} / {B} / {Esc} back'
    if ($null -eq $choice -or $choice -eq 'back') { return }
    $selected = [int]$choice
    try {
      Start-Process $links[$selected].Url
      Write-Ok ("Opened  {0}" -f $links[$selected].Url)
    } catch {
      Write-Err2 "Could not open link: $_"
    }
    if (-not $Compact) { Start-Sleep -Milliseconds 700 }
  }
}

function Test-StopAvailable {
  <#
    Whether menu [3] Stop has anything to stop: the tracked run, or an untracked process still
    running from a stub folder. The latter is a full process scan, so it is cached for 10 s.
  #>
  param($State)
  if ($State -and $State.Running) { return $true }
  if (((Get-Date) - $script:OrphanCheckAt).TotalSeconds -ge 10) {
    $script:OrphanBusy = (@(Get-GamesRootProcesses).Count -gt 0)
    $script:OrphanCheckAt = Get-Date
  }
  return $script:OrphanBusy
}

function Get-MainMenuOptions {
  # Main menu rows. [3] Stop is always listed, dimmed and skipped by the cursor when there is
  # nothing to stop. DarkGray means unavailable here, so Exit stays Gray.
  param($State, [switch]$RefreshDue)
  $stoppable = Test-StopAvailable $State
  if ($State.Running -and $null -ne $State.Remaining) { $stopLabel = "Stop current activity  (left $(Format-SecondsShort $State.Remaining))" }
  elseif ($stoppable) { $stopLabel = 'Stop current activity' }
  else { $stopLabel = 'Stop current activity  (nothing running)' }
  $customLabel = if ($stoppable) { 'Custom game activity (blocked — activity already running)' } else { 'Custom game activity (any game)' }
  $importLabel = if ($RefreshDue) { 'Import / refresh quests  (recommended)' } else { 'Import / refresh quests' }
  $importColor = if ($RefreshDue) { 'Yellow' } else { 'White' }
  @(
    [pscustomobject]@{ Key = '1'; Label = 'Choose quests and start'; Color = 'Green';      Enabled = $true;       Value = '1' }
    [pscustomobject]@{ Key = '2'; Label = $customLabel;              Color = 'White';      Enabled = $true;       Value = '2' }
    [pscustomobject]@{ Key = '3'; Label = $stopLabel;                Color = 'Yellow';     Enabled = $stoppable;  Value = '3' }
    [pscustomobject]@{ Key = '4'; Label = $importLabel;              Color = $importColor; Enabled = $true;       Value = '4' }
    [pscustomobject]@{ Key = '5'; Label = 'Open tool folder';        Color = 'White';      Enabled = $true;       Value = '5' }
    [pscustomobject]@{ Key = '6'; Label = 'Credits';                 Color = 'White';      Enabled = $true;       Value = '6' }
    [pscustomobject]@{ Key = '0'; Label = 'Exit';                    Color = 'Gray';       Enabled = $true;       Value = '0' }
  )
}

function Invoke-InteractiveMenu {
  $selected = '1'
  if (-not (Test-QuestsExportReady)) {
    Show-QuestsHelp -Intro 'Welcome! Import your quests to get started.'
  }

  # Options run first. Share their snapshot with the title and refresh timer.
  $frame = @{ State = $null; Summary = $null }
  $titleScript = {
    $a = $frame.State
    $q = $frame.Summary
    if ($Compact) {
      return @("  $($a.StatusLine)  |  $($q.ReadyText)", [pscustomobject]@{ Text = $q.AgeText; Color = $q.AgeColor })
    }
    $rows = @($script:BannerRows) + @(
      ''
      [pscustomobject]@{ Text = "  Status: $($a.StatusLine)"; Color = 'Green' }
      [pscustomobject]@{ Text = "  Quests: $($q.ReadyText)"; Color = $q.ReadyColor }
    )
    if ($q.AgeText) { $rows += [pscustomobject]@{ Text = "  Export: $($q.AgeText)"; Color = $q.AgeColor } }
    $rows + ''
  }
  # Rebuilt every frame so [3] turns on while something runs and its countdown matches the
  # status line.
  # A failed refresh must never empty the list: an empty menu returns $null, which means Exit.
  $optionsScript = {
    $due = $false
    try { $frame.Summary = Get-QuestsSummary; $due = [bool]$frame.Summary.RefreshDue } catch {}
    $state = $null
    try { $state = Get-ActivityState } catch {}
    $frame.State = $state
    Get-MainMenuOptions -State $state -RefreshDue:$due
  }

  while ($true) {
    $script:OrphanCheckAt = [datetime]::MinValue   # recheck right away after any action
    $choice = Select-FromMenuOptions -OptionsScript $optionsScript -TitleScript $titleScript -AllowBack -EscapeOnlyBack `
      -Footer '{Up/Down} or {W/S} move  |  {Enter} select  |  {0}-{6} shortcut  |  {Esc} exit' -SelectedValue $selected -RefreshInterval { if ($frame.State.Running) { 1000 } else { 5000 } }
    if ($null -eq $choice) { $choice = '0' }   # Esc = Exit
    $selected = [string]$choice

    Clear-UiScreen
    Write-Host ''
    try {
      switch ([string]$choice) {
        '1' { Invoke-QuestPicker }
        '2' { Invoke-FreeActivity -FromMenu }
        '3' { [void](Stop-Activity); Wait-ForUserContinue }
        '4' { Show-QuestsHelp }
        '5' { Start-Process explorer.exe $scriptBase }
        '6' { Show-Credits }
        '0' { Write-Ok 'Bye.'; return }
      }
    } catch {
      Write-Err2 $_
      Wait-ForUserContinue
    }
  }
}

function Initialize-Workspace {
  # First run: create data\ and Games\, and an empty Your_Quests.json placeholder if missing.
  foreach ($d in $DataRoot, $GamesRoot) {
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
  }
  # The v1 detectable cache (Windows-only) was replaced by detectable.v2.json.
  Remove-Item -LiteralPath (Join-Path $DataRoot 'detectable.json') -Force -ErrorAction SilentlyContinue
  # Adopt stubs made before the marker existed, in the default Games\ folder only.
  if ($DefaultGamesRoot) {
    Get-ChildItem -LiteralPath $GamesRoot -Directory -ErrorAction SilentlyContinue |
      Where-Object { -not (Test-StubFolder $_.FullName) -and (Test-LegacyStub $_.FullName) } |
      ForEach-Object { Set-Content -LiteralPath (Join-Path $_.FullName $StubMarker) -Value 'Created by Discord Games; safe to delete.' -ErrorAction SilentlyContinue }
  }
  if (-not (Test-Path -LiteralPath $QuestsFile)) {
    [IO.File]::WriteAllText($QuestsFile, "{`n  `"quests`": []`n}`n")
  }
}

#endregion

#region Main

# Dot-sourcing (the smoke tests do this) loads the functions without running anything.
if ($MyInvocation.InvocationName -eq '.') { return }

try { $Host.UI.RawUI.WindowTitle = 'Discord Games' } catch {}
Initialize-Workspace
Ensure-ConsoleLayout
if (-not $Compact) { $script:BannerRows = New-BannerRows }

# Finish any run that ended while this tool was closed, then clear leftover stubs.
Remove-StaleStubs

if ($Stop) {
  [void](Stop-Activity)
  return
}

if (-not [string]::IsNullOrWhiteSpace($Game) -or -not [string]::IsNullOrWhiteSpace($Duration)) {
  Invoke-FreeActivity -GameQuery $Game -DurationText $Duration
  return
}

Invoke-InteractiveMenu

#endregion
