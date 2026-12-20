#requires -Version 5.1
# Dependency-free smoke tests for DiscordGames.ps1 (pure logic + run-lifecycle reconcile).
# Usage: pwsh -NoProfile -File tests\Invoke-SmokeTests.ps1   (also: powershell -File ...)
# The script is copied to a temp folder and dot-sourced there, so the real data\ and
# Games\ folders are never touched. Fixtures are synthetic.
$ErrorActionPreference = 'Stop'

$repo = Split-Path -Parent $PSScriptRoot
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('dg-smoke-' + [guid]::NewGuid().ToString('N'))
$script:failures = 0
$script:checks = 0
$script:failedMessages = New-Object System.Collections.Generic.List[string]

function Assert-True($cond, [string]$msg) {
  $script:checks++
  if ($cond) { Write-Host "  ok   $msg" -ForegroundColor DarkGray }
  else { $script:failures++; $script:failedMessages.Add($msg); Write-Host "  FAIL $msg" -ForegroundColor Red }
}
function Assert-Equal($actual, $expected, [string]$msg) {
  $ok = ("$actual" -eq "$expected")
  Assert-True $ok "$msg (expected '$expected', got '$actual')"
}
function Assert-Throws([scriptblock]$block, [string]$msg) {
  $threw = $false
  try { & $block } catch { $threw = $true }
  Assert-True $threw $msg
}
function New-Key([ConsoleKey]$Key, [char]$Char = [char]0, [bool]$Ctrl = $false) {
  New-Object System.ConsoleKeyInfo $Char, $Key, $false, $false, $Ctrl
}

try {
  New-Item -ItemType Directory -Force -Path $tmp | Out-Null
  Copy-Item (Join-Path $repo 'DiscordGames.ps1') $tmp
  Copy-Item (Join-Path $PSScriptRoot 'fixtures\quests.sample.json') (Join-Path $tmp 'Your_Quests.json')
  . (Join-Path $tmp 'DiscordGames.ps1')

  Write-Host 'Durations'
  Assert-Equal (ConvertTo-DurationSeconds '15') 900 'plain number = minutes'
  Assert-Equal (ConvertTo-DurationSeconds '15m') 900 '15m'
  Assert-Equal (ConvertTo-DurationSeconds '1h30m') 5400 '1h30m'
  Assert-Equal (ConvertTo-DurationSeconds '90s') 90 '90s'
  Assert-Equal (ConvertTo-DurationSeconds '15:30') 930 'MM:SS'
  Assert-Equal (ConvertTo-DurationSeconds '1:30:00') 5400 'HH:MM:SS'
  Assert-Equal (ConvertTo-DurationSeconds 'none') 0 'none = no limit'
  Assert-Throws { ConvertTo-DurationSeconds 'abc' } 'invalid duration throws'
  foreach ($s in 59, 60, 3600, 3661, 5400) {
    Assert-Equal (ConvertTo-DurationSeconds (Format-SecondsShort $s)) $s "Format-SecondsShort round-trips $s"
  }

  Write-Host 'Games'
  $exes = @(
    [pscustomobject]@{ name = 'launcher.exe'; os = 'win32'; is_launcher = $true }
    [pscustomobject]@{ name = 'win64/gameclient-win64-shipping.exe'; os = 'win32'; is_launcher = $false }
  )
  Assert-Equal (Get-PreferredExecutable $exes).name 'win64/gameclient-win64-shipping.exe' 'shipping exe beats launcher'
  $app = [pscustomobject]@{ id = '42'; name = 'Delta Force'; aliases = @('DF'); executables = $exes }
  $script:DetectableApps = @($app)
  $script:DetectableAt = (Get-Date).AddMinutes(-1)
  Assert-True ([bool](Find-DetectableGames 'delta')) 'match by name'
  Assert-True ([bool](Find-DetectableGames 'DF')) 'match by alias'
  Assert-True ([bool](Find-DetectableGames 'shipping')) 'match by exe fragment'
  Assert-True (-not (Find-DetectableGames 'zzz')) 'no match'

  Write-Host 'Quests export'
  Assert-Equal @(Read-QuestsExport -Raw '{"quests":[]}').Count 0 'empty quests array is not usable'
  Assert-Equal @(Read-QuestsExport -Raw 'not json').Count 0 'garbage is not usable'
  Assert-Equal @(Read-QuestsExport -Raw '[{"id":"a","config":{}}]').Count 1 'bare array of one quest'
  Assert-Equal @(Read-QuestsExport -Raw '{"quests":[{"id":"a","config":{}}]}').Count 1 'quests wrapper'
  Assert-True (Test-QuestsExportReady) 'fixture export is ready'

  Write-Host 'Playable list'
  $playable = @(Get-PlayableQuests)
  Assert-Equal ($playable.Id -join ',') 'q-play-2098,q-play-2099' 'only enrolled, active PLAY quests, soonest expiry first'
  Assert-Equal (Get-QuestRunSeconds $playable[0]) 630 'run = remaining 600 + 30 buffer'
  Assert-Equal (Get-QuestRunSeconds $playable[1]) 630 'run = full target 600 + 30 buffer'
  Assert-Equal (Get-QuestRunSeconds ([pscustomobject]@{ Target = 0; Progress = 0 })) 930 'no target falls back to 900 + 30'
  Assert-True (Add-LocalCompletedQuest -QuestId 'q-play-2098' -Name 'Zulu Quest') 'first mark completes'
  Assert-True (-not (Add-LocalCompletedQuest -QuestId 'q-play-2098')) 'marking again is a no-op'
  Assert-Equal ((Get-PlayableQuests).Id -join ',') 'q-play-2099' 'locally completed quest is hidden'

  Write-Host 'Quest game lookup'
  # Stand-in detectable list (memoized, so no network call).
  $script:DetectableApps = @(
    [pscustomobject]@{ id = '2001'; name = 'Win Game'; aliases = @(); executables = @([pscustomobject]@{ name = 'win/win.exe'; os = 'win32'; is_launcher = $false }) }
    [pscustomobject]@{ id = '2002'; name = 'Future Game'; aliases = @(); executables = @() }
    [pscustomobject]@{ id = '2003'; name = 'Same Name'; aliases = @(); executables = @([pscustomobject]@{ name = 'same.exe'; os = 'win32'; is_launcher = $false }) }
  )
  $script:DetectableAt = Get-Date
  Assert-Equal (Find-DetectableGames 'win.exe').id '2001' 'indexed executable match'
  Assert-Equal @(Find-DetectableGames 'Future').Count 0 'exclude unsupported apps'
  Assert-Equal (Find-DetectableGames '2003').name 'Same Name' 'indexed id match'
  $script:DetectableApps[0].aliases = @('NewAlias')
  $script:DetectableAt = $script:DetectableAt.AddSeconds(1)
  Assert-Equal (Find-DetectableGames 'newalias').id '2001' 'refresh cached aliases'
  $row = ConvertTo-QuestRow -Quest ([pscustomobject]@{ id = 'qa'; config = [pscustomobject]@{
    application = [pscustomobject]@{ id = '9999'; name = 'X' }
    task_config_v2 = [pscustomobject]@{ tasks = [pscustomobject]@{ PLAY_ON_DESKTOP = [pscustomobject]@{ type = 'PLAY_ON_DESKTOP'; target = 60; applications = @([pscustomobject]@{ id = '2002' }, [pscustomobject]@{ id = '2001' }) } } } } })
  Assert-Equal ($row.AppIds -join ',') '2002,2001' 'task application ids are read in order'
  $row2 = ConvertTo-QuestRow -Quest ([pscustomobject]@{ id = 'qb'; config = [pscustomobject]@{
    application = [pscustomobject]@{ id = '9999'; name = 'X' }
    task_config_v2 = [pscustomobject]@{ tasks = [pscustomobject]@{ PLAY_ON_DESKTOP = [pscustomobject]@{ type = 'PLAY_ON_DESKTOP'; target = 60 } } } } })
  Assert-Equal ($row2.AppIds -join ',') '9999' 'quest application id is used when the task lists none'
  $r = Resolve-QuestLaunch -Quest $row
  Assert-True ($r.App.id -eq '2001' -and -not $r.Problem) 'first accepted app that has a Windows exe is used'
  $r = Resolve-QuestLaunch -Quest ([pscustomobject]@{ App = 'Future Game'; AppIds = @('2002') })
  Assert-Equal $r.Problem 'no-windows-exe' 'listed without a Windows exe is explained'
  $r = Resolve-QuestLaunch -Quest ([pscustomobject]@{ App = 'Same Name'; AppIds = @('7777') })
  Assert-Equal $r.Problem 'not-detectable' 'a same-named game with another id is not used'
  $r = Resolve-QuestLaunch -Quest ([pscustomobject]@{ App = 'Same Name'; AppIds = @() })
  Assert-True ($r.App.id -eq '2003') 'name fallback only without app ids'
  Assert-True ((Get-QuestLaunchHint 'no-windows-exe') -match 'no Windows exe') 'picker hint names the reason'
  $script:DetectableApps = $null

  Write-Host 'Keys'
  Assert-Equal (Get-MenuAction (New-Key ([ConsoleKey]::D0) '0')) 'num:0' '0 is a number shortcut, not back'
  Assert-Equal (Get-MenuAction (New-Key ([ConsoleKey]::Escape)) ) 'back' 'Esc = back'
  Assert-Equal (Get-MenuAction (New-Key ([ConsoleKey]::W) 'w')) 'up' 'W = up'
  Assert-Equal (Get-MenuAction (New-Key ([ConsoleKey]::Spacebar) ' ')) 'toggle' 'Space = toggle'
  Assert-Equal (Get-MenuAction (New-Key ([ConsoleKey]::N) 'n')) 'none' 'N = uncheck all'
  Assert-Equal (Get-MenuAction (New-Key ([ConsoleKey]::Tab) "`t")) 'noop' 'unmapped key does not uncheck all'
  Assert-Equal (Get-WaitAction (New-Key ([ConsoleKey]::S) 's') 'Queue') 'skip' 'S skips in queue'
  Assert-Equal (Get-WaitAction (New-Key ([ConsoleKey]::Q) 'q') 'Queue') 'stop' 'Q stops queue'
  Assert-Equal (Get-WaitAction (New-Key ([ConsoleKey]::C) ([char]3) $true) 'Queue') 'stop' 'Ctrl+C stops queue'
  Assert-Equal (Get-WaitAction (New-Key ([ConsoleKey]::Enter) "`r") 'Detach') 'detach' 'Enter detaches'
  Assert-True ($null -eq (Get-WaitAction (New-Key ([ConsoleKey]::S) 's') 'Detach')) 'S does nothing outside a queue'

  Write-Host 'Text prompts'
  # Feed keys to Read-UserText; running out of keys means the prompt never let go.
  $realReadKey = ${function:Read-ConsoleKey}
  $script:keyQueue = New-Object System.Collections.Generic.Queue[object]
  function Read-ConsoleKey { if ($script:keyQueue.Count -eq 0) { throw 'prompt kept reading keys' }; $script:keyQueue.Dequeue() }
  function Send-Keys([object[]]$Keys) { $script:keyQueue.Clear(); foreach ($k in $Keys) { $script:keyQueue.Enqueue($k) } }
  function Invoke-Prompt([scriptblock]$Block) { try { & $Block } catch { 'STUCK' } }
  $esc = New-Key ([ConsoleKey]::Escape) ([char]27)
  $left = New-Key ([ConsoleKey]::LeftArrow)
  $enter = New-Key ([ConsoleKey]::Enter) "`r"
  try {
    Send-Keys @($esc)
    Assert-True ($null -eq (Invoke-Prompt { Read-UserText -Prompt 'p' -AllowBack })) 'Esc backs out of a text prompt'
    Send-Keys @($left)
    Assert-True ($null -eq (Invoke-Prompt { Read-UserText -Prompt 'p' -AllowBack })) 'Left on an empty field backs out'
    Send-Keys @((New-Key ([ConsoleKey]::D) 'd'), $left, $enter)
    Assert-Equal (Invoke-Prompt { Read-UserText -Prompt 'p' -AllowBack }) 'd' 'Left with text typed does not back out'
    $k = { param($c) New-Key ([ConsoleKey]([string]$c).ToUpperInvariant()) $c }
    Send-Keys @((& $k 'a'), (& $k 'b'), (& $k 'c'), $left, $left, (& $k 'x'), $enter)
    Assert-Equal (Invoke-Prompt { Read-UserText -Prompt 'p' -AllowBack }) 'axbc' 'Left moves the cursor and typing inserts there'
    Send-Keys @((& $k 'a'), (& $k 'b'), (& $k 'c'), (New-Key ([ConsoleKey]::Home)), (New-Key ([ConsoleKey]::Delete)), (New-Key ([ConsoleKey]::End)), (& $k 'd'), $enter)
    Assert-Equal (Invoke-Prompt { Read-UserText -Prompt 'p' -AllowBack }) 'bcd' 'Home + Delete removes the first char, End appends'
    Send-Keys @((& $k 'a'), (& $k 'b'), (& $k 'c'), $left, (New-Key ([ConsoleKey]::Backspace)), (New-Key ([ConsoleKey]::RightArrow)), (& $k 'z'), $enter)
    Assert-Equal (Invoke-Prompt { Read-UserText -Prompt 'p' -AllowBack }) 'acz' 'Backspace deletes before the cursor; Right moves back'
    Send-Keys @((& $k 'a'), (New-Key ([ConsoleKey]::Home)), $left, $enter)
    Assert-Equal (Invoke-Prompt { Read-UserText -Prompt 'p' -AllowBack }) 'a' 'Left at the start of typed text stays in the field'
    $step = Edit-LineBuffer -Text 'ab' -Pos 0 -Key (New-Key ([ConsoleKey]::Backspace))
    Assert-True ($step.Text -eq 'ab' -and $step.Action -eq 'none') 'Backspace at the start changes nothing'
    $step = Edit-LineBuffer -Text 'ab' -Pos 2 -Key (New-Key ([ConsoleKey]::Delete))
    Assert-True ($step.Text -eq 'ab' -and $step.Action -eq 'none') 'Delete at the end changes nothing'
    Send-Keys @($esc)
    Assert-True ($null -eq (Invoke-Prompt { Read-DurationSeconds })) 'Esc backs out of the duration prompt'

    # Menu cursor follows the selected item when -OptionsScript rows come and go.
    $script:menuFrame = 0
    $shrinking = {
      $script:menuFrame++
      $rows = @('1', '2')
      if ($script:menuFrame -eq 1) { $rows += '3' }
      $rows += '4', '5'
      foreach ($v in $rows) { [pscustomobject]@{ Key = $v; Label = "Item $v"; Color = 'Gray'; Enabled = $true; Value = $v } }
    }
    Send-Keys @($enter)
    Assert-Equal (Invoke-Prompt { Select-FromMenuOptions -OptionsScript $shrinking -SelectedValue '4' }) '4' 'cursor stays on its item when a row above disappears'
    $twoRows = @(
      [pscustomobject]@{ Key = '1'; Label = 'One'; Color = 'Gray'; Enabled = $true; Value = '1' }
      [pscustomobject]@{ Key = '0'; Label = 'Exit'; Color = 'Gray'; Enabled = $true; Value = '0' }
    )
    # A refresh that throws after the first frame keeps the last rows (an empty list would turn
    # Enter into $null, which the main menu treats as Exit).
    $script:menuFrame = 0
    $flaky = {
      $script:menuFrame++
      if ($script:menuFrame -gt 1) { throw 'refresh failed' }
      [pscustomobject]@{ Key = '1'; Label = 'One'; Color = 'Gray'; Enabled = $true; Value = '1' }
    }
    Send-Keys @($enter)
    Assert-Equal (Invoke-Prompt { Select-FromMenuOptions -OptionsScript $flaky }) '1' 'a failed menu refresh keeps the last good rows'
    Send-Keys @($esc)
    Assert-True ($null -eq (Invoke-Prompt { Select-FromMenuOptions -Options $twoRows -AllowBack -EscapeOnlyBack })) 'Esc leaves the main menu'
    Send-Keys @($left, $enter)
    Assert-Equal (Invoke-Prompt { Select-FromMenuOptions -Options $twoRows -AllowBack -EscapeOnlyBack }) '1' 'Left does not exit the main menu'
    foreach ($backKey in $esc, $left) {
      Send-Keys @($backKey)
      $escaped = $true
      try { Invoke-FreeActivity -FromMenu } catch { $escaped = $false }
      Assert-True $escaped "$($backKey.Key) leaves the custom game search"
    }
  } finally {
    Set-Item -Path function:Read-ConsoleKey -Value $realReadKey
  }

  Write-Host 'Main menu'
  & {
    $Compact = $true
    $counts = @{ State = 0; Summary = 0; Writes = 0; First = 0 }
    function Test-QuestsExportReady { $true }
    function Test-StopAvailable { $false }
    function Get-ActivityState { $counts.State++; @{ Running = $false; StatusLine = 'Idle' } }
    function Get-QuestsSummary { $counts.Summary++; @{ ReadyText = 'Ready'; AgeText = 'Fresh' } }
    function Write-ConsoleRow { $counts.Writes++ }
    function Write-HintRow {}
    function Read-ConsoleKey {
      param($TimeoutMs)
      Assert-Equal $TimeoutMs 5000 'idle refresh interval'
      if (-not $counts.First) { $counts.First = $counts.Writes; return $null }
      return $esc
    }
    Invoke-InteractiveMenu
    Assert-Equal $counts.State 2 'one state read per frame'
    Assert-Equal $counts.Summary 2 'one summary per frame'
    Assert-Equal $counts.Writes $counts.First 'unchanged frame skips writes'
  }
  $idle = [pscustomobject]@{ Running = $false; Record = $null; Remaining = $null }
  $script:OrphanCheckAt = [datetime]::MinValue
  $idleRows = @(Get-MainMenuOptions -State $idle)
  Assert-Equal (($idleRows | ForEach-Object { $_.Key }) -join ',') '1,2,3,4,5,6,0' 'main menu keeps every key listed'
  $idleStop = $idleRows | Where-Object { $_.Key -eq '3' }
  Assert-True ($idleStop.Enabled -eq $false -and $idleStop.Label -match 'nothing running') '[3] Stop is dimmed when nothing runs'
  Assert-True (($idleRows | Where-Object { $_.Key -eq '0' }).Color -ne 'DarkGray') 'Exit does not look disabled'
  $running = [pscustomobject]@{ Running = $true; Record = $null; Remaining = 75 }
  $stopRows = @(Get-MainMenuOptions -State $running | Where-Object { $_.Key -eq '3' })
  Assert-True ($stopRows.Count -eq 1 -and $stopRows[0].Enabled -and $stopRows[0].Label -match 'left 1m15s') '[3] Stop with countdown while a run is active'
  Assert-True ((@(Get-MainMenuOptions -State $idle -RefreshDue) | Where-Object { $_.Key -eq '4' }).Label -match 'recommended') '[4] is flagged when a refresh is due'
  $script:OrphanBusy = $true; $script:OrphanCheckAt = Get-Date
  Assert-True (Test-StopAvailable $idle) 'an untracked stub process also enables [3] Stop'
  Assert-True ((@(Get-MainMenuOptions -State $idle) | Where-Object { $_.Key -eq '2' }).Label -match 'blocked') 'custom game shows blocked while a stub process runs'
  $script:OrphanBusy = $false; $script:OrphanCheckAt = [datetime]::MinValue

  Write-Host 'Quests status'
  Assert-Equal (Format-Age 0.5) 'just now' 'age under a minute'
  Assert-Equal (Format-Age 463) '7 h 43 min ago' 'age in hours and minutes'
  Assert-Equal (Format-Age 1440) '1 day ago' 'age of exactly one day'
  Assert-Equal (Format-Age (2 * 1440 + 300)) '2 days 5 h ago' 'age in days and hours'
  $fresh = Get-QuestsStatus -Imported $true -Ready 3 -AgeMinutes 10
  Assert-True ($fresh.ReadyColor -eq 'Green' -and $fresh.AgeColor -eq 'Green' -and -not $fresh.RefreshDue) 'fresh export with quests is green'
  $aging = Get-QuestsStatus -Imported $true -Ready 3 -AgeMinutes 120
  Assert-True ($aging.AgeColor -eq 'Yellow' -and -not $aging.RefreshDue) 'export over 1 h is yellow'
  $stale = Get-QuestsStatus -Imported $true -Ready 3 -AgeMinutes 463
  Assert-True ($stale.AgeColor -eq 'Red' -and $stale.AgeText -match 'outdated' -and $stale.RefreshDue) 'export over 6 h is red and recommends [4]'
  $empty = Get-QuestsStatus -Imported $true -Ready 0 -AgeMinutes 10
  Assert-True ($empty.ReadyColor -eq 'Red' -and $empty.RefreshDue) 'nothing left to play is red and recommends [4]'
  $none = Get-QuestsStatus -Imported $false -Ready 0 -AgeMinutes $null
  Assert-True ($none.ReadyColor -eq 'Red' -and $none.AgeText -eq '' -and $none.RefreshDue) 'no export is red'
  # The export vanishes after the ready check passed (cached parse, file replaced meanwhile).
  $realQuests = $QuestsFile
  $realReady = (Get-Item function:Test-QuestsExportReady).ScriptBlock
  try {
    Set-Item -Path function:Test-QuestsExportReady -Value { $true }
    $QuestsFile = Join-Path $tmp 'missing-quests.json'
    $gone = $null
    try { $gone = Get-QuestsSummary } catch {}
    Assert-True ($gone -and $gone.RefreshDue -and $gone.AgeText -eq '') 'a missing export reads as not imported (no throw)'
  } finally {
    $QuestsFile = $realQuests
    Set-Item -Path function:Test-QuestsExportReady -Value $realReady
  }

  Write-Host 'Key hints'
  $segs = @(Split-KeyHint '{Enter} select  |  {Esc} back')
  Assert-Equal (($segs | ForEach-Object { $_.Text }) -join '') 'Enter select  |  Esc back' 'hint markup is stripped'
  Assert-Equal (($segs | ForEach-Object { $_.Color }) -join ',') 'Cyan,Gray,DarkGray,Gray,Cyan,Gray' 'keys, words and separators get their own colors'

  Write-Host 'Countdown'
  Assert-Equal (Format-ProgressBar 0) '[--------------------]' 'empty progress bar'
  Assert-Equal (Format-ProgressBar 15) '[###-----------------]' 'partial progress bar'
  Assert-Equal (Format-ProgressBar 140) '[####################]' 'progress bar caps at 100%'
  $gapResult = Wait-WithControls -Until (Get-Date).AddMilliseconds(600) -Mode Queue -ShowCountdown -Footer '{S} skip  |  {Q} exit'
  Assert-Equal $gapResult 'elapsed' 'countdown with a footer still ends on time'

  Write-Host 'Import screen'
  $helpText = @(ConvertTo-TitleRows (Get-QuestsHelpRows -Intro 'Welcome!') | ForEach-Object { $_.Text }) -join "`n"
  Assert-True ($helpText -match 'Welcome!') 'first-run intro is part of the import screen'
  Assert-True ($helpText -match [regex]::Escape('quests/@me')) 'import steps are part of the menu title (not printed and then cleared)'
  Assert-True ($helpText -match [regex]::Escape($QuestsFile)) 'quests file path is shown'
  Assert-True ((Get-Command Show-QuestsHelp).Definition -notmatch 'explorer') 'import screen has no duplicate open-folder option (menu [5] does that)'

  Write-Host 'Console helpers'
  $link = Format-ConsoleHyperlink -Url 'https://example.com/' -Label 'Example'
  Assert-Equal (Get-VisibleConsoleTextLength $link) 7 'hyperlink escape codes are not counted'
  Assert-Equal (Get-VisibleConsoleTextLength 'plain') 5 'plain text length'

  Write-Host 'Activity host HTA'
  $hta = Join-Path $tmp 'host.hta'
  [void](Write-ActivityHostHta -Path $hta -GameName 'A<b>&"c' -DetectablePath 'win64/x.exe' -RunId 'run123' `
    -DurationSeconds 60 -EndsAtMs 1790000000000 -QuestName 'Q')
  $html = Get-Content -LiteralPath $hta -Raw
  Assert-True ($html -match 'var endsEpoch = 1790000000000;') 'end time is a numeric epoch'
  Assert-True ($html -notmatch '\d{4}-\d{2}-\d{2}T') 'no ISO date literal (IE8 cannot parse it)'
  Assert-True ($html -notmatch 'A<b>') 'game name is HTML-escaped'
  Assert-True ($html -match 'var runId = "run123"') 'run id embedded'
  Assert-True ($html -match 'finish\("done"\)') 'natural end writes the done flag'
  Assert-True ($html -notmatch 'Skip quest') 'no Skip button outside a queue'
  Assert-True ($html -match 'End activity') 'single run has End activity'
  Assert-True ($html -match 'var gameName = "A\\x3cb>&\\"c";') 'game name is JS-escaped in the script, not HTML-escaped'
  [void](Write-ActivityHostHta -Path $hta -GameName 'Back\slash "Q"' -DetectablePath 'x.exe' -RunId 'r')
  $html = Get-Content -LiteralPath $hta -Raw
  Assert-True ($html -match 'var gameName = "Back\\\\slash \\"Q\\"";') 'backslash and quotes cannot break the JS string'
  Assert-True ($html -match 'if \(false\)') 'no quest row without a quest name'
  Assert-Equal (ConvertTo-JsString ("a`r`nb" + [char]0x2028 + 'c')) 'a  b c' 'line breaks cannot end the JS string'
  [void](Write-ActivityHostHta -Path $hta -GameName 'G' -DetectablePath 'x.exe' -RunId 'r' -IsQueue)
  $html = Get-Content -LiteralPath $hta -Raw
  Assert-True ($html -match 'Skip quest' -and $html -match 'Exit queue') 'queue run has Skip and Exit buttons'
  Assert-True ($html -notmatch 'End activity') 'queue run has no End activity button'

  Write-Host 'Run reconcile'
  $dead = Start-Process cmd.exe -ArgumentList '/c', 'exit' -PassThru -WindowStyle Hidden
  $dead.WaitForExit()
  function New-FakeRun([string]$RunId, [string]$QuestId, [int]$ProcessId = $dead.Id, [string]$ExeName = 'x.exe', [long]$EndsAtMs = 0) {
    $stubDir = Join-Path $GamesRoot 'Test Game'
    New-Item -ItemType Directory -Force -Path (Join-Path $stubDir 'win64') | Out-Null
    Set-Content -LiteralPath (Join-Path $stubDir "win64\$ExeName") -Value 'x'
    Set-Content -LiteralPath (Join-Path $stubDir $StubMarker) -Value 'x'
    New-Item -ItemType Directory -Force -Path $RunDir | Out-Null
    Save-Json -Path (Get-RunPath 'active.json') -Object ([pscustomobject]@{
      RunId = $RunId; Pid = $ProcessId; Game = 'Test Game'; ExePath = (Join-Path $stubDir "win64\$ExeName")
      GameRoot = $stubDir; EndsAtMs = $EndsAtMs; QuestId = $QuestId; QuestName = 'Fake'; QuestApp = 'Test Game'
    })
    return $stubDir
  }

  $stub = New-FakeRun 'run-ok' 'q-fake-ok'
  Set-Content -LiteralPath (Get-RunPath 'done.flag') -Value 'run-ok'
  $state = Get-ActivityState
  Assert-True (-not $state.Running) 'dead pid is not running'
  Assert-True ((Get-LocalCompletedQuestIds) -contains 'q-fake-ok') 'matching done flag marks the quest complete'
  Assert-True (-not (Test-Path -LiteralPath $stub)) 'stub removed after the run'
  Assert-True (-not (Test-Path -LiteralPath (Get-RunPath 'active.json'))) 'marker removed'
  Assert-True (-not (Test-Path -LiteralPath (Get-RunPath 'done.flag'))) 'flags cleared'

  $stub = New-FakeRun 'run-bad' 'q-fake-bad'
  Set-Content -LiteralPath (Get-RunPath 'done.flag') -Value 'some-other-run'
  [void](Get-ActivityState)
  Assert-True (-not ((Get-LocalCompletedQuestIds) -contains 'q-fake-bad')) 'mismatched run id is not completion'
  Assert-True (-not (Test-Path -LiteralPath $stub)) 'stub still cleaned after an unfinished run'

  $stub = New-FakeRun 'run-closed' 'q-fake-closed'
  [void](Get-ActivityState)
  Assert-True (-not ((Get-LocalCompletedQuestIds) -contains 'q-fake-closed')) 'closed window (no done flag) is not completion'

  # A host still alive past its end ran the full duration: complete it and stop it.
  $live = Start-Process cmd.exe -ArgumentList '/k', 'rem smoke-test fixture' -PassThru -WindowStyle Hidden
  try {
    $nowMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    [void](New-FakeRun 'run-live-early' 'q-fake-early' -ProcessId $live.Id -ExeName 'cmd.exe' -EndsAtMs ($nowMs + 60000))
    $state = Get-ActivityState
    Assert-True $state.Running 'live host before its end is running'
    Assert-True (-not ((Get-LocalCompletedQuestIds) -contains 'q-fake-early')) 'live host before its end is not completion'

    $stub = New-FakeRun 'run-live' 'q-fake-live' -ProcessId $live.Id -ExeName 'cmd.exe' -EndsAtMs ($nowMs - 5000)
    $state = Get-ActivityState
    Assert-True (-not $state.Running) 'live host past its end is no longer running'
    Assert-True ((Get-LocalCompletedQuestIds) -contains 'q-fake-live') 'live host past its end marks the quest complete'
    Assert-True ($live.WaitForExit(5000)) 'live host past its end is stopped'
    Assert-True (-not (Test-Path -LiteralPath (Get-RunPath 'active.json'))) 'marker removed after elapsed run'
    Assert-True (-not (Test-Path -LiteralPath (Get-RunPath 'done.flag'))) 'done flag cleared after elapsed run'
    Assert-True (-not (Test-Path -LiteralPath $stub)) 'stub removed after elapsed run'
  } finally {
    if (-not $live.HasExited) { Stop-Process -Id $live.Id -Force -ErrorAction SilentlyContinue }
  }

  # Stop never kills a recorded PID that now belongs to a different program (PID reuse).
  $other = Start-Process cmd.exe -ArgumentList '/k', 'rem smoke-test fixture' -PassThru -WindowStyle Hidden
  try {
    [void](New-FakeRun 'run-reused' 'q-fake-reused' -ProcessId $other.Id -ExeName 'x.exe')
    [void](Stop-Activity -Quiet)
    Assert-True (-not $other.WaitForExit(1000)) 'Stop leaves a reused PID alone'
  } finally {
    if (-not $other.HasExited) { Stop-Process -Id $other.Id -Force -ErrorAction SilentlyContinue }
  }

  # A single quest that fails to start pauses on the error instead of clearing it after 3 s.
  $realResolve = (Get-Item function:Resolve-QuestLaunch).ScriptBlock
  $realPause = (Get-Item function:Wait-ForUserContinue).ScriptBlock
  try {
    Set-Item -Path function:Resolve-QuestLaunch -Value { throw 'detectable list unavailable' }
    $script:paused = $false
    Set-Item -Path function:Wait-ForUserContinue -Value { $script:paused = $true }
    $one = [pscustomobject]@{ Id = 'q-start-fail'; Name = 'Fail'; App = 'Test Game'; AppIds = @('1'); Target = 60; Progress = 0 }
    Invoke-QuestRun -Quests @($one) *> $null
    Assert-True $script:paused 'single-quest start error waits for a key'
  } finally {
    Set-Item -Path function:Resolve-QuestLaunch -Value $realResolve
    Set-Item -Path function:Wait-ForUserContinue -Value $realPause
  }

  # An open-ended run's countdown waits until the host exits instead of failing on MaxValue.
  $short = Start-Process ping.exe -ArgumentList '-n', '3', '127.0.0.1' -PassThru -WindowStyle Hidden
  try {
    [void](New-FakeRun 'run-open' 'q-fake-open' -ProcessId $short.Id -ExeName 'ping.exe')
    $rec = Get-Content -LiteralPath (Get-RunPath 'active.json') -Raw | ConvertFrom-Json
    $openResult = 'threw'
    try { $openResult = Wait-WithControls -Record $rec -Until ([datetime]::MaxValue) -ShowCountdown -Footer '{Enter} back' } catch {}
    Assert-True ($openResult -ne 'threw' -and $short.HasExited) 'open-ended countdown waits for the host to exit'
  } finally {
    if (-not $short.HasExited) { Stop-Process -Id $short.Id -Force -ErrorAction SilentlyContinue }
  }

  # Only folders this tool marked as stubs are cleaned up or scanned; real games are left alone.
  $made = New-ActivityExecutable -DetectablePath 'win64/marked.exe' -GameName 'Marked Game' -AppId '1'
  Assert-True (Test-StubFolder $made.GameRoot) 'new stub folder is marked'
  $realDir = Join-Path $GamesRoot 'Real Game'
  New-Item -ItemType Directory -Force -Path $realDir | Out-Null
  $realExe = Join-Path $realDir 'real.exe'
  Copy-Item "$env:SystemRoot\System32\cmd.exe" $realExe
  $real = Start-Process $realExe -ArgumentList '/k', 'rem smoke-test fixture' -PassThru -WindowStyle Hidden
  try {
    Assert-True (@(Get-GamesRootProcesses | Where-Object { $_.ProcessId -eq $real.Id }).Count -eq 0) 'process in an unmarked folder is not ours'
    Assert-True (-not (Test-ActivityBusy)) 'unmarked process does not block a start'
  } finally {
    Stop-Process -Id $real.Id -Force -ErrorAction SilentlyContinue
    [void]$real.WaitForExit(5000)
  }
  Remove-StaleStubs
  Assert-True (-not (Test-Path -LiteralPath $made.GameRoot)) 'startup cleanup removes marked stubs'
  Assert-True (Test-Path -LiteralPath $realExe) 'startup cleanup keeps unmarked folders'
  Assert-Throws { New-ActivityExecutable -DetectablePath 'real.exe' -GameName 'Real Game' -AppId '2' } 'a stub never reuses an unmarked folder'
  Assert-True ((Get-Item -LiteralPath $realExe).Length -eq (Get-Item "$env:SystemRoot\System32\cmd.exe").Length) 'unmarked exe is not overwritten'
  Remove-GameStub ([pscustomobject]@{ GameRoot = $realDir })
  Assert-True (Test-Path -LiteralPath $realExe) 'run cleanup keeps unmarked folders'
  Remove-Item -LiteralPath $realDir -Recurse -Force

  # Only folders holding nothing but renamed host binaries are adopted as pre-marker stubs.
  $legacy = Join-Path $GamesRoot 'Legacy Stub'
  New-Item -ItemType Directory -Force -Path (Join-Path $legacy 'win64') | Out-Null
  Copy-Item "$env:SystemRoot\System32\mshta.exe" (Join-Path $legacy 'win64\game.exe')
  $userDir = Join-Path $GamesRoot 'User Stuff'
  New-Item -ItemType Directory -Force -Path $userDir | Out-Null
  Copy-Item "$env:SystemRoot\System32\mshta.exe" (Join-Path $userDir 'game.exe')
  Set-Content -LiteralPath (Join-Path $userDir 'save.dat') -Value 'keep me'
  $emptyDir = Join-Path $GamesRoot 'Empty'
  New-Item -ItemType Directory -Force -Path $emptyDir | Out-Null
  Initialize-Workspace
  Assert-True (Test-StubFolder $legacy) 'default Games folder adopts stubs from older versions'
  Assert-True (-not (Test-StubFolder $userDir)) 'a folder with other files is never adopted'
  Assert-True (-not (Test-StubFolder $emptyDir)) 'an empty folder is never adopted'
  Remove-StaleStubs
  Assert-True (-not (Test-Path -LiteralPath $legacy)) 'adopted legacy stub is cleaned up'
  Assert-True (Test-Path -LiteralPath (Join-Path $userDir 'save.dat')) 'startup cleanup keeps folders it did not adopt'
  Remove-Item -LiteralPath $userDir, $emptyDir -Recurse -Force

  # A subfolder that can't be listed may hide user files, so the folder is never adopted.
  $lockedStub = Join-Path $GamesRoot 'Locked Stub'
  $lockedSub = Join-Path $lockedStub 'private'
  New-Item -ItemType Directory -Force -Path $lockedSub | Out-Null
  Copy-Item "$env:SystemRoot\System32\mshta.exe" (Join-Path $lockedStub 'game.exe')
  Set-Content -LiteralPath (Join-Path $lockedSub 'save.dat') -Value 'keep me'
  $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
  & icacls.exe $lockedSub /deny "*${sid}:(RD)" | Out-Null
  try {
    Assert-Equal $LASTEXITCODE 0 'deny ACL applied to the test subfolder'
    $probe = $null
    $null = Get-ChildItem -LiteralPath $lockedSub -Force -ErrorAction SilentlyContinue -ErrorVariable probe
    Assert-True ([bool]$probe) 'the test subfolder cannot be listed'
    Assert-True (-not (Test-LegacyStub $lockedStub)) 'a folder with an unreadable subfolder is never adopted'
  } finally {
    & icacls.exe $lockedSub /remove:d "*$sid" | Out-Null
    Assert-Equal $LASTEXITCODE 0 'deny ACL removed from the test subfolder'
  }
  Remove-Item -LiteralPath $lockedStub -Recurse -Force

  Set-Content -LiteralPath (Get-RunPath 'skip.flag') -Value 'x'
  Assert-Equal (Get-RunFlag) 'skip' 'skip flag detected'
  Set-Content -LiteralPath (Get-RunPath 'stop.flag') -Value 'x'
  Assert-Equal (Get-RunFlag) 'stop' 'stop wins over skip'
  Clear-RunFlags
  Assert-True ($null -eq (Get-RunFlag)) 'flags cleared'
} finally {
  Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
if ($script:failures -gt 0) {
  # Menu tests clear the screen, so repeat the failures where they can't be wiped.
  foreach ($m in $script:failedMessages) { Write-Host "  FAIL $m" -ForegroundColor Red }
  Write-Host "$($script:failures) of $($script:checks) checks FAILED" -ForegroundColor Red
  exit 1
}
Write-Host "All $($script:checks) checks passed" -ForegroundColor Green
exit 0
