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

function Assert-True($cond, [string]$msg) {
  $script:checks++
  if ($cond) { Write-Host "  ok   $msg" -ForegroundColor DarkGray }
  else { $script:failures++; Write-Host "  FAIL $msg" -ForegroundColor Red }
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
  Assert-True (Test-GameMatch $app 'delta') 'match by name'
  Assert-True (Test-GameMatch $app 'DF') 'match by alias'
  Assert-True (Test-GameMatch $app 'shipping') 'match by exe fragment'
  Assert-True (-not (Test-GameMatch $app 'zzz')) 'no match'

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

  Write-Host 'Keys'
  Assert-Equal (Get-MenuAction (New-Key ([ConsoleKey]::D0) '0')) 'num:0' '0 is a number shortcut, not back'
  Assert-Equal (Get-MenuAction (New-Key ([ConsoleKey]::Escape)) ) 'back' 'Esc = back'
  Assert-Equal (Get-MenuAction (New-Key ([ConsoleKey]::W) 'w')) 'up' 'W = up'
  Assert-Equal (Get-MenuAction (New-Key ([ConsoleKey]::Spacebar) ' ')) 'toggle' 'Space = toggle'
  Assert-Equal (Get-WaitAction (New-Key ([ConsoleKey]::S) 's') 'Queue') 'skip' 'S skips in queue'
  Assert-Equal (Get-WaitAction (New-Key ([ConsoleKey]::Q) 'q') 'Queue') 'stop' 'Q stops queue'
  Assert-Equal (Get-WaitAction (New-Key ([ConsoleKey]::C) ([char]3) $true) 'Queue') 'stop' 'Ctrl+C stops queue'
  Assert-Equal (Get-WaitAction (New-Key ([ConsoleKey]::Enter) "`r") 'Detach') 'detach' 'Enter detaches'
  Assert-True ($null -eq (Get-WaitAction (New-Key ([ConsoleKey]::S) 's') 'Detach')) 'S does nothing outside a queue'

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
  [void](Write-ActivityHostHta -Path $hta -GameName 'G' -DetectablePath 'x.exe' -RunId 'r' -IsQueue)
  $html = Get-Content -LiteralPath $hta -Raw
  Assert-True ($html -match 'Skip quest' -and $html -match 'Exit queue') 'queue run has Skip and Exit buttons'
  Assert-True ($html -notmatch 'End activity') 'queue run has no End activity button'

  Write-Host 'Run reconcile'
  $dead = Start-Process cmd.exe -ArgumentList '/c', 'exit' -PassThru -WindowStyle Hidden
  $dead.WaitForExit()
  function New-FakeRun([string]$RunId, [string]$QuestId) {
    $stubDir = Join-Path $GamesRoot 'Test Game'
    New-Item -ItemType Directory -Force -Path (Join-Path $stubDir 'win64') | Out-Null
    Set-Content -LiteralPath (Join-Path $stubDir 'win64\x.exe') -Value 'x'
    New-Item -ItemType Directory -Force -Path $RunDir | Out-Null
    Save-Json -Path (Get-RunPath 'active.json') -Object ([pscustomobject]@{
      RunId = $RunId; Pid = $dead.Id; Game = 'Test Game'; ExePath = (Join-Path $stubDir 'win64\x.exe')
      GameRoot = $stubDir; EndsAtMs = 0; QuestId = $QuestId; QuestName = 'Fake'; QuestApp = 'Test Game'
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
  Write-Host "$($script:failures) of $($script:checks) checks FAILED" -ForegroundColor Red
  exit 1
}
Write-Host "All $($script:checks) checks passed" -ForegroundColor Green
exit 0
