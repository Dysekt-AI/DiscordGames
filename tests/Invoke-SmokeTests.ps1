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
  Copy-Item (Join-Path $repo 'VERSION') $tmp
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

  Write-Host 'JSON helpers'
  Assert-Equal (@(ConvertFrom-JsonText -Text '[]')).Count 0 'empty JSON array flattens to zero items'
  Assert-Equal (@(ConvertFrom-JsonText -Text '[{"id":"1"},{"id":"2"}]')).Count 2 'JSON array flattens to its items on 5.1 and 7'
  Assert-Equal (@(ConvertFrom-JsonText -Text '{"id":"1"}')).Count 1 'single JSON object stays one item'
  Assert-Equal (@(ConvertFrom-JsonText -Text '   ')).Count 0 'blank JSON text is zero items'
  $origDetectableApps = $script:DetectableApps
  $origDetectableAt = $script:DetectableAt
  $detectableCachePath = Join-Path $DataRoot 'detectable.v2.json'
  $hadDetectableCache = Test-Path -LiteralPath $detectableCachePath
  $origDetectableCache = if ($hadDetectableCache) { Get-Content -LiteralPath $detectableCachePath -Raw } else { $null }
  try {
    if (-not (Test-Path -LiteralPath $DataRoot)) { New-Item -ItemType Directory -Force -Path $DataRoot | Out-Null }
    $script:DetectableApps = $null
    $script:DetectableAt = $null
    Set-Content -LiteralPath $detectableCachePath -Value '[{"id":"8801","name":"Cache One","aliases":[],"executables":[{"name":"win64/one.exe","os":"win32","is_launcher":false}]},{"id":"8802","name":"Cache Two","aliases":[],"executables":[{"name":"win64/two.exe","os":"win32","is_launcher":false}]}]' -Encoding UTF8
    $loadedCache = @(Get-DetectableApps)
    Assert-Equal $loadedCache.Count 2 'fresh detectable cache loads each app as its own item'
    Assert-Equal $loadedCache[0].name 'Cache One' 'cached detectable app keeps its name'
  } finally {
    $script:DetectableApps = $origDetectableApps
    $script:DetectableAt = $origDetectableAt
    if ($hadDetectableCache) { Set-Content -LiteralPath $detectableCachePath -Value $origDetectableCache -Encoding UTF8 }
    else { Remove-Item -LiteralPath $detectableCachePath -Force -ErrorAction SilentlyContinue }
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

  Write-Host 'Random game'
  Assert-True (Test-SafeDetectablePath 'win64/game-win64-shipping.exe') 'safe relative exe path is accepted'
  Assert-True (-not (Test-SafeDetectablePath '>hl2.exe')) 'exe path with > is rejected'
  Assert-True (-not (Test-SafeDetectablePath '..\evil.exe')) 'parent traversal is rejected'
  Assert-True (-not (Test-SafeDetectablePath 'bin/')) 'non-exe path is rejected'
  $randApps = @(
    [pscustomobject]@{ id = '3001'; name = 'Good Game'; aliases = @(); executables = @([pscustomobject]@{ name = 'win64/good-win64-shipping.exe'; os = 'win32'; is_launcher = $false }) }
    [pscustomobject]@{ id = '3002'; name = 'Unsafe Game'; aliases = @(); executables = @([pscustomobject]@{ name = '>hl2.exe'; os = 'win32'; is_launcher = $false }) }
    [pscustomobject]@{ id = '3003'; name = 'Launcher Only'; aliases = @(); executables = @([pscustomobject]@{ name = 'launcher.exe'; os = 'win32'; is_launcher = $true }) }
    [pscustomobject]@{ id = '3004'; name = 'Discord'; aliases = @(); executables = @([pscustomobject]@{ name = 'discord.exe'; os = 'win32'; is_launcher = $false }) }
    [pscustomobject]@{ id = '3005'; name = 'Excluded Game'; aliases = @(); executables = @([pscustomobject]@{ name = 'excluded.exe'; os = 'win32'; is_launcher = $false }) }
  )
  $pick = Select-RandomDetectableGame -Apps $randApps -ExcludeIds @('3005')
  Assert-True ($pick -and $pick.App.id -eq '3001' -and $pick.Exe.name -eq 'win64/good-win64-shipping.exe') 'random pick skips unsafe, launcher-only, non-game and excluded apps'
  Assert-True ($null -eq (Select-RandomDetectableGame -Apps @($randApps[1], $randApps[2], $randApps[3]) -ExcludeIds @())) 'no valid candidate returns null'
  $historyBackup = if (Test-Path -LiteralPath $SpoofHistoryFile) { Get-Content -LiteralPath $SpoofHistoryFile -Raw } else { $null }
  try {
    $eligible = @($randApps[0], $randApps[1], $randApps[2], $randApps[3])
    $script:DetectableApps = $eligible
    $script:DetectableAt = Get-Date
    Assert-Equal (Get-RandomDetectableGame).App.id '3001' 'wrapper picks the only eligible detectable game'
    Assert-True (Add-SpoofHistory -AppId '3001' -Name 'Good Game' -Exe 'win64/good-win64-shipping.exe') 'history records a spoofed game'
    Assert-True (-not (Add-SpoofHistory -AppId '3001' -Name 'Good Game')) 'history is idempotent per app id'
    Assert-Equal (@(Read-SpoofHistory | Where-Object { $_.id -eq '3001' }).Count) 1 'history reads back the recorded game'
    $skipIds = @('3005') + @(Read-SpoofHistory | ForEach-Object { [string]$_.id })
    Assert-True ($null -eq (Select-RandomDetectableGame -Apps $randApps -ExcludeIds $skipIds)) 'random pick skips every game in history'
    Assert-True ((Get-SpoofExclusions).Ids -contains '3001') 'exclusions include spoof history ids'
    $script:DetectableApps = $eligible
    $script:DetectableAt = Get-Date
    Assert-True ($null -eq (Get-RandomDetectableGame)) 'wrapper skips a game once it is in history'
  } finally {
    $script:DetectableApps = $null
    if ($null -ne $historyBackup) { Set-Content -LiteralPath $SpoofHistoryFile -Value $historyBackup -Encoding UTF8 }
    else { Remove-Item -LiteralPath $SpoofHistoryFile -Force -ErrorAction SilentlyContinue }
  }

  Write-Host 'Badge farmer'
  $t0 = Get-BadgeTier -Count 0
  Assert-True ($t0.Name -eq 'Not started' -and $t0.NextName -eq 'Sampler' -and $t0.NextCount -eq 2 -and $t0.Remaining -eq 2) 'count 0 is not started, next Sampler at 2'
  $t2 = Get-BadgeTier -Count 2
  Assert-True ($t2.Name -eq 'Sampler' -and $t2.NextName -eq 'Dabbler' -and $t2.NextCount -eq 5 -and $t2.Remaining -eq 3) 'count 2 reaches Sampler, next Dabbler at 5'
  $t24 = Get-BadgeTier -Count 24
  Assert-True ($t24.Name -eq 'Explorer' -and $t24.NextName -eq 'Adventurer' -and $t24.NextCount -eq 30 -and $t24.Remaining -eq 6) 'count 24 is Explorer, 6 more to Adventurer at 30'
  $t100 = Get-BadgeTier -Count 100
  Assert-True ($t100.Name -eq 'Universalist' -and $t100.IsMax -and $null -eq $t100.NextName -and $t100.Remaining -eq 0) 'count 100 is Universalist max tier'
  Assert-True ((Get-BadgeTier -Count 250).Name -eq 'Universalist') 'counts above 100 stay at max tier'
  $tAuto = Test-BadgeDuration 900
  Assert-True ((Test-BadgeDuration 0) -and (Test-BadgeDuration 900) -and (Test-BadgeDuration 1800)) '15m, longer and open-ended runs satisfy the badge duration'
  Assert-True (-not (Test-BadgeDuration 899)) '14m59s is below the badge duration'

  $badgeApps = @(
    [pscustomobject]@{ id = '4001'; name = 'Alpha Game'; aliases = @(); executables = @([pscustomobject]@{ name = 'win64/alpha.exe'; os = 'win32'; is_launcher = $false }) }
    [pscustomobject]@{ id = '4002'; name = 'Beta Game'; aliases = @(); executables = @([pscustomobject]@{ name = 'win64/beta.exe'; os = 'win32'; is_launcher = $false }) }
    [pscustomobject]@{ id = '4003'; name = 'Gamma Game'; aliases = @(); executables = @([pscustomobject]@{ name = 'win64/gamma.exe'; os = 'win32'; is_launcher = $false }) }
    [pscustomobject]@{ id = '4004'; name = 'Delta Game'; aliases = @(); executables = @([pscustomobject]@{ name = 'win64/delta.exe'; os = 'win32'; is_launcher = $false }) }
  )
  $two = @(Get-RandomDetectableGames -Apps $badgeApps -Count 2 -ExcludeIds @('4002') -ExcludeNames @('beta game'))
  Assert-Equal $two.Count 2 'batch pick returns the requested count'
  Assert-Equal (@($two | ForEach-Object { $_.App.id } | Sort-Object -Unique).Count) 2 'batch pick returns distinct games'
  Assert-True (-not (@($two | ForEach-Object { $_.App.id }) -contains '4002')) 'batch pick skips excluded id and name'
  $left = @(Get-RandomDetectableGames -Apps $badgeApps -Count 10 -ExcludeIds @('4002') -ExcludeNames @('beta game'))
  Assert-Equal $left.Count 3 'batch pick stops when the pool is exhausted'
  Assert-Equal @(Get-RandomDetectableGames -Apps $badgeApps -Count 2 -ExcludeIds @('4001', '4002', '4003', '4004')).Count 0 'fully excluded pool returns nothing'

  $logLines = @(
    '[2026-12-19 22:59:40.123] [info]  [Clips] decider: handleRunningGamesChange visibleGame=Typing Incremental newPrimaryKey=c:/users/x/documents/github/discordgames/games/typing incremental/typer-incremental.exe:Typing Incremental currentSessionGameKey=old currentSessionId=abc'
    '[2026-12-19 23:00:00.000] [info]  [Clips] decider: handleRunningGamesChange visibleGame=null newPrimaryKey=null currentSessionGameKey=null currentSessionId=undefined pendingSessionGameKey=null'
    '[2026-12-19 23:08:17.500] [info]  [Clips] decider: handleRunningGamesChange - starting session for c:/games/golf/golf with your friends.exe:Golf With Your Friends (id=1234)'
  )
  $parsedLog = @(ConvertFrom-DiscordGameLog -Lines $logLines)
  Assert-Equal $parsedLog.Count 2 'log parser skips visibleGame=null lines'
  Assert-Equal $parsedLog[0].Game 'Typing Incremental' 'log parser reads the visible game name'
  Assert-Equal $parsedLog[1].Game 'Golf With Your Friends' 'log parser reads the game name from a session start line'
  Assert-Equal $parsedLog[1].Key 'c:/games/golf/golf with your friends.exe:Golf With Your Friends' 'log parser keeps the exe key'
  $hit = Test-DiscordDetectedGame -ExePath 'C:\Users\x\Documents\Github\DiscordGames\Games\Typing Incremental\typer-incremental.exe' -GameName 'Typing Incremental' -StartedAt ([datetime]'2026-12-19 22:59:00') -Lines $logLines
  Assert-True ($hit.Detected -and $hit.Evidence -eq 'renderer_js.log' -and $hit.At -eq [datetime]'2026-12-19 22:59:40') 'stub exe path matches log key regardless of slashes and case'
  $early = Test-DiscordDetectedGame -ExePath 'C:\Users\x\Documents\Github\DiscordGames\Games\Typing Incremental\typer-incremental.exe' -GameName 'Typing Incremental' -StartedAt ([datetime]'2026-12-19 23:01:00') -Lines $logLines
  Assert-True (-not $early.Detected) 'a detection before the run started does not count'
  $byName = Test-DiscordDetectedGame -GameName 'Golf With Your Friends' -StartedAt ([datetime]'2026-12-19 23:08:00') -Lines $logLines
  Assert-True $byName.Detected 'game name fallback matches a session start line'
  $byDefaultStart = Test-DiscordDetectedGame -GameName 'Golf With Your Friends' -Lines $logLines
  Assert-True $byDefaultStart.Detected 'omitted start time defaults to MinValue and still detects'
  $byMinStart = Test-DiscordDetectedGame -GameName 'Golf With Your Friends' -StartedAt ([datetime]::MinValue) -Lines $logLines
  Assert-True $byMinStart.Detected 'explicit MinValue start time does not underflow'

  Save-BadgeState -Count 24
  $bs = Read-BadgeState
  Assert-True ($bs.HasCount -and $bs.Count -eq 24) 'badge state round-trips the saved count'
  Assert-Equal (Get-BadgeStatusLine -State $bs) 'Badge: 24 game(s) - Explorer; next Adventurer at 30 (6 more)' 'status line shows tier and games remaining'
  Save-BadgeState -Count 100
  Assert-Equal (Get-BadgeStatusLine -State (Read-BadgeState)) 'Badge: 100 game(s) - Universalist (max tier)' 'status line shows max tier'
  Assert-Equal (Get-BadgeStatusLine -State ([pscustomobject]@{ Count = 0; HasCount = $false })) 'Badge: count not set - use "Set current badge game count"' 'unset badge count prompt'

  Write-Host 'State writes'
  $jsonDir = Join-Path $tmp 'json-atomic'
  $jsonPath = Join-Path $jsonDir 'state.json'
  Save-Json -Path $jsonPath -Object ([pscustomobject]@{ version = 1; items = @('a') })
  Save-Json -Path $jsonPath -Object ([pscustomobject]@{ version = 2; items = @('b') })
  $savedState = Get-Content -LiteralPath $jsonPath -Raw | ConvertFrom-Json
  Assert-True ($savedState.version -eq 2 -and $savedState.items[0] -eq 'b') 'Save-Json atomically replaces existing state'
  Assert-Equal @(Get-ChildItem -LiteralPath $jsonDir -Force -Filter '*.tmp').Count 0 'Save-Json leaves no temp files behind'
  $badgeText = @(ConvertTo-TitleRows (Get-BadgeRequirementRows -State $bs) | ForEach-Object { $_.Text }) -join "`n"
  Assert-True ($badgeText -match 'personalize my Discord experience') 'badge menu states the Discord personalization requirement'
  Assert-True ($badgeText -match '10-15 minutes') 'badge menu states the per-game duration requirement'
  Assert-True ($badgeText -match 'Explorer') 'badge menu shows the saved tier'

  Remove-Item -LiteralPath $BadgeRunsFile -Force -ErrorAction SilentlyContinue
  Assert-Equal @(Read-BadgeRuns).Count 0 'no badge runs reads empty'
  Add-BadgeRun -AppId '1335354058327986196' -Name 'Typing Incremental' -StartedAtMs 1797750000000 -EndsAtMs 1797750900000 -Seconds 900 -Detected $true -Evidence 'renderer_js.log'
  $runs = @(Read-BadgeRuns)
  Assert-Equal $runs.Count 1 'badge run is saved'
  Assert-True ($runs[0].app_id -eq '1335354058327986196' -and $runs[0].name -eq 'Typing Incremental' -and $runs[0].detected -eq $true -and $runs[0].seconds -eq 900) 'badge run fields round-trip'
  Add-BadgeRun -AppId '' -Name 'No App'
  Assert-Equal @(Read-BadgeRuns).Count 1 'badge run without an app id is ignored'

  Write-Host 'Badge bulk parser'
  Assert-Equal (ConvertTo-BadgeGameCount '') 3 'blank game count defaults to 3'
  Assert-Equal (ConvertTo-BadgeGameCount '' -DefaultCount 0) 0 'blank CLI game count defaults to every unused game'
  Assert-Equal (ConvertTo-BadgeGameCount 'all' -DefaultCount 0) 0 'explicit all still means every unused game'
  Assert-Equal (ConvertTo-BadgeGameCount 'all') 0 'all means every unused game'
  Assert-Equal (ConvertTo-BadgeGameCount '*') 0 'star means every unused game'
  Assert-Equal (ConvertTo-BadgeGameCount '0') 0 '0 means every unused game'
  Assert-Equal (ConvertTo-BadgeGameCount '100') 100 'counts above 20 are accepted'
  Assert-Throws { ConvertTo-BadgeGameCount '100001' } 'absurdly large count is rejected'
  Assert-Throws { ConvertTo-BadgeGameCount 'abc' } 'non-numeric count is rejected'
  Assert-Equal (ConvertTo-BadgeDurationSeconds '') 900 'blank badge minutes default to 15m'
  Assert-Equal (ConvertTo-BadgeDurationSeconds '15m') 900 '15m is accepted'
  Assert-Equal (ConvertTo-BadgeDurationSeconds '2h') 7200 '2h per game is accepted'
  Assert-Throws { ConvertTo-BadgeDurationSeconds '14m' } 'badge duration below 15m is rejected'
  Assert-Throws { ConvertTo-BadgeDurationSeconds '0' } 'open-ended badge duration is rejected'
  Assert-Throws { ConvertTo-BadgeDurationSeconds '121m' } 'badge duration over 2h is rejected'
  Assert-Throws { ConvertTo-BadgeDurationSeconds 'abc' } 'invalid badge duration is rejected'

  Write-Host 'Badge bulk picker'
  $manyApps = @(for ($n = 1; $n -le 125; $n++) {
    [pscustomobject]@{
      id = [string](5000 + $n); name = ('Farm Game {0:000}' -f $n); aliases = @()
      executables = @([pscustomobject]@{ name = ('win64/farm{0}.exe' -f $n); os = 'win32'; is_launcher = $false })
    }
  })
  $bulkPicks = @(Get-RandomDetectableGames -Apps $manyApps -Count 130)
  Assert-Equal $bulkPicks.Count 125 'batch picker covers every eligible game (100+ no cap)'
  Assert-Equal (@($bulkPicks | ForEach-Object { $_.App.id } | Sort-Object -Unique).Count) 125 'bulk picks are distinct'
  $bulkSubset = @(Get-RandomDetectableGames -Apps $manyApps -Count 105)
  Assert-Equal $bulkSubset.Count 105 'batch picker returns a requested 105-game subset'
  Assert-Equal (@(Get-EligibleDetectableGames -Apps $manyApps).Count) 125 'single-scan eligible list has all 125 games'

  Write-Host 'Badge retry queue + picks'
  Remove-Item -LiteralPath $BadgeRetryFile -Force -ErrorAction SilentlyContinue
  Assert-True (Add-BadgeRetry -AppId '7001' -Name 'Retry One') 'retry queue adds a game'
  Assert-True (-not (Add-BadgeRetry -AppId '7001' -Name 'Retry One')) 'retry queue add is idempotent'
  Assert-True (Add-BadgeRetry -AppId '7001' -Name 'Retry One Renamed') 'retry queue updates a changed name'
  Assert-True (Add-BadgeRetry -AppId '7002' -Name 'Retry Two') 'retry queue adds a second game'
  $retryRows = @(Read-BadgeRetry)
  Assert-True ($retryRows.Count -eq 2 -and $retryRows[0].name -eq 'Retry One Renamed') 'retry queue round-trips id and name'
  Assert-True (Remove-BadgeRetry -AppId '7001') 'retry queue removes a completed game'
  Assert-True (-not (Remove-BadgeRetry -AppId '7001')) 'removing a missing retry game is a no-op'
  Assert-True (@(Read-BadgeRetry).Count -eq 1 -and @(Read-BadgeRetry)[0].id -eq '7002') 'retry queue keeps the remaining game'

  $realSpoofEx = ${function:Get-SpoofExclusions}
  $realDetectedFn = ${function:Get-DiscordDetectedGames}
  try {
    function Get-SpoofExclusions {
      [pscustomobject]@{ Ids = @('6001', '6004'); Names = @('hist game', 'retry logged') }
    }
    function Get-DiscordDetectedGames {
      param([int]$Days = 30)
      @(
        [pscustomobject]@{ Game = 'Logged Game'; At = (Get-Date) }
        [pscustomobject]@{ Game = 'Retry Logged'; At = (Get-Date) }
        [pscustomobject]@{ Game = 'Retry Skipped'; At = (Get-Date) }
      )
    }
    $pickApps = @(
      [pscustomobject]@{ id = '6001'; name = 'Hist Id Game'; executables = @([pscustomobject]@{ name = 'win64/a.exe'; os = 'win32'; is_launcher = $false }) }
      [pscustomobject]@{ id = '6002'; name = 'Hist Game'; executables = @([pscustomobject]@{ name = 'win64/b.exe'; os = 'win32'; is_launcher = $false }) }
      [pscustomobject]@{ id = '6003'; name = 'Logged Game'; executables = @([pscustomobject]@{ name = 'win64/c.exe'; os = 'win32'; is_launcher = $false }) }
      [pscustomobject]@{ id = '6004'; name = 'Retry Logged'; executables = @([pscustomobject]@{ name = 'win64/d.exe'; os = 'win32'; is_launcher = $false }) }
      [pscustomobject]@{ id = '6005'; name = 'Retry Skipped'; executables = @([pscustomobject]@{ name = 'win64/e.exe'; os = 'win32'; is_launcher = $false }) }
      [pscustomobject]@{ id = '6006'; name = 'Free Game'; executables = @([pscustomobject]@{ name = 'win64/f.exe'; os = 'win32'; is_launcher = $false }) }
      [pscustomobject]@{ id = '6007'; name = 'Free Game 2'; executables = @([pscustomobject]@{ name = 'win64/g.exe'; os = 'win32'; is_launcher = $false }) }
    )
    [void](Add-BadgeRetry -AppId '6004' -Name 'Retry Logged')
    [void](Add-BadgeRetry -AppId '6005' -Name 'Retry Skipped')
    $allPicks = @(Get-BadgeRunPicks -Apps $pickApps -WantCount 0)
    $pickIds = @($allPicks | ForEach-Object { $_.App.id } | Sort-Object)
    Assert-Equal ($pickIds -join ',') '6004,6005,6006,6007' 'all-unused picks skip history/quests/log but keep retry-queued games'
    Assert-Equal (@($allPicks | Select-Object -First 2 | ForEach-Object { $_.App.id }) -join ',') '6004,6005' 'retry-queued games are chosen first in queue order'
    $limited2 = @(Get-BadgeRunPicks -Apps $pickApps -WantCount 2)
    Assert-Equal (@($limited2 | ForEach-Object { $_.App.id }) -join ',') '6004,6005' 'limited badge picks take retry-queued games first in queue order'
    $limited1 = @(Get-BadgeRunPicks -Apps $pickApps -WantCount 1)
    Assert-Equal (@($limited1 | ForEach-Object { $_.App.id }) -join ',') '6004' 'a single badge pick takes the first retry entry'
    $limited3 = @(Get-BadgeRunPicks -Apps $pickApps -WantCount 3)
    Assert-True ($limited3.Count -eq 3 -and (@($limited3[0].App.id, $limited3[1].App.id) -join ',') -eq '6004,6005' -and ($limited3[2].App.id -eq '6006' -or $limited3[2].App.id -eq '6007')) 'limited picks fill remaining slots with fresh eligible games'
    [void](Remove-BadgeRetry -AppId '6004')
    [void](Remove-BadgeRetry -AppId '6005')
    $afterIds = @(Get-BadgeRunPicks -Apps $pickApps -WantCount 0 | ForEach-Object { $_.App.id } | Sort-Object)
    Assert-Equal ($afterIds -join ',') '6006,6007' 'games no longer in the retry queue are excluded again after being logged'
    [void](Add-BadgeRetry -AppId '6004' -Name 'Stale Queue Name')
    $staleIds = @(Get-BadgeRunPicks -Apps $pickApps -WantCount 0 | ForEach-Object { $_.App.id } | Sort-Object)
    Assert-Equal ($staleIds -join ',') '6004,6006,6007' 'a queued app id stays eligible even when its retry name is stale'
  } finally {
    Set-Item -Path function:Get-SpoofExclusions -Value $realSpoofEx
    Set-Item -Path function:Get-DiscordDetectedGames -Value $realDetectedFn
    Remove-Item -LiteralPath $BadgeRetryFile -Force -ErrorAction SilentlyContinue
  }

  $nameRows = @(Get-BadgePickNameRows -Picks $manyApps -MaxNames 15)
  Assert-Equal $nameRows.Count 16 '100+ pick preview is truncated to 15 names plus a count row'
  Assert-True ($nameRows[15] -match 'and 110 more') 'truncated pick preview reports the remaining game count'
  $reqText = @(ConvertTo-TitleRows (Get-BadgeRequirementRows -State $bs) | ForEach-Object { $_.Text }) -join "`n"
  Assert-True ($reqText -match 'Farm all unused' -and $reqText -match 'Single console' -and $reqText -match 'Sleep is blocked') 'badge menu explains unattended single-window mode'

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
    Send-Keys @((New-Key ([ConsoleKey]::D2) '2'), (New-Key ([ConsoleKey]::D4) '4'), $enter)
    [void](Invoke-Prompt { Set-BadgeCount })
    Assert-Equal (Read-BadgeState).Count 24 'Set-BadgeCount saves a typed badge count'
    Send-Keys @((& $k 'x'), $enter, $esc)
    [void](Invoke-Prompt { Set-BadgeCount })
    Assert-Equal (Read-BadgeState).Count 24 'Set-BadgeCount re-prompts on invalid text and keeps the count'
    Send-Keys @($esc)
    Assert-True ((Invoke-Prompt { Invoke-BadgeFarm }) -ne 'STUCK') 'Esc backs out of the badge farmer menu'
    Send-Keys @($esc)
    Assert-True ((Invoke-Prompt { Start-BadgeRun }) -ne 'STUCK') 'Esc backs out of the badge run prompts'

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
  Assert-Equal (($idleRows | ForEach-Object { $_.Key }) -join ',') '1,2,3,4,5,6,7,0' 'main menu keeps every key listed'
  $badgeRow = $idleRows | Where-Object { $_.Key -eq '7' }
  Assert-True ($badgeRow -and $badgeRow.Color -eq 'Cyan' -and $badgeRow.Label -match 'Game Variety badge') '[7] lists the Game Variety badge farmer'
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
  Assert-True ($html -match 'SHOWINTASKBAR="no"') 'activity host stays off the taskbar'
  Assert-True ($html -match 'finish\("done"\)') 'natural end writes the done flag'
  Assert-True ($html -notmatch 'Skip quest') 'no Skip button outside a queue'
  Assert-True ($html -match 'End activity') 'single run has End activity'
  Assert-True ($html -match 'var gameName = "A\\x3cb>&\\"c";') 'game name is JS-escaped in the script, not HTML-escaped'
  [void](Write-ActivityHostHta -Path $hta -GameName 'Back\slash "Q"' -DetectablePath 'x.exe' -RunId 'r')
  $html = Get-Content -LiteralPath $hta -Raw
  Assert-True ($html -match 'var gameName = "Back\\\\slash \\"Q\\"";') 'backslash and quotes cannot break the JS string'
  Assert-True ($html -match 'if \(false\)') 'no quest row without a quest name'
  Assert-Equal (ConvertTo-JsString ("a`r`nb" + [char]0x2028 + 'c')) 'a  b c' 'line breaks cannot end the JS string'
  [void](Write-ActivityHostHta -Path $hta -GameName 'G' -DetectablePath 'x.exe' -RunId 'r' -QuestName 'Q' -IsQueue)
  $html = Get-Content -LiteralPath $hta -Raw
  Assert-True ($html -match 'Skip quest' -and $html -match 'Exit queue') 'quest queue run has Skip quest and Exit queue buttons'
  Assert-True ($html -notmatch 'End activity') 'queue run has no End activity button'
  [void](Write-ActivityHostHta -Path $hta -GameName 'G' -DetectablePath 'x.exe' -RunId 'r' -IsQueue)
  $html = Get-Content -LiteralPath $hta -Raw
  Assert-True ($html -match 'Skip game' -and $html -match 'Exit run') 'badge queue run has Skip game and Exit run buttons'

  Write-Host 'Badge stop and exclusive session'
  $lease = Open-BadgeSession
  try {
    Assert-Throws { Open-BadgeSession } 'second badge session cannot take the lock'
    Assert-True (Request-BadgeStop) 'external stop signals the active badge runner'
    Assert-Equal (Wait-WithControls -Until (Get-Date).AddMinutes(1) -Mode Queue -BadgeStopPath $lease.StopPath) 'stop' 'external stop interrupts a gap without a child process'
  } finally {
    $lease.Lock.Dispose()
  }
  Assert-True (-not (Request-BadgeStop)) 'an unlocked badge session is never signaled'
  $nextLease = Open-BadgeSession
  try {
    Assert-True (-not (Test-Path -LiteralPath $nextLease.StopPath)) 'stale stop does not cancel the next badge run'
  } finally {
    $nextLease.Lock.Dispose()
  }

  Write-Host 'Badge keep-awake'
  $realKeepAwakeNative = ${function:Invoke-BadgeKeepAwakeNative}
  try {
    function Invoke-BadgeKeepAwakeNative {
      param([bool]$On = $false)
      if ($script:awakeProbe.Throw) { throw 'native unavailable' }
      return [pscustomobject]@{ Ok = [bool]$script:awakeProbe.Ok; LastError = [int]$script:awakeProbe.LastError }
    }
    $script:awakeProbe = @{ Ok = $true; LastError = 0; Throw = $false }
    Assert-True (Set-BadgeKeepAwake -On $true) 'keep-awake succeeds when SetThreadExecutionState succeeds'
    $script:awakeProbe = @{ Ok = $false; LastError = 5; Throw = $false }
    $awakeFailOut = @(& { $script:awakeFailRet = Set-BadgeKeepAwake -On $true } 6>&1 | ForEach-Object { [string]$_ }) -join "`n"
    Assert-True (-not $script:awakeFailRet -and $awakeFailOut -match 'Win32 error 5' -and $awakeFailOut -match 'enable') 'keep-awake failure returns false and warns with the Win32 error'
    $script:awakeProbe = @{ Ok = $false; LastError = 0; Throw = $true }
    $awakeThrowOut = @(& { $script:awakeThrowRet = Set-BadgeKeepAwake -On $false } 6>&1 | ForEach-Object { [string]$_ }) -join "`n"
    Assert-True (-not $script:awakeThrowRet -and $awakeThrowOut -match 'native unavailable' -and $awakeThrowOut -match 'reset') 'keep-awake native exception is reported as a warning'
  } finally {
    Set-Item -Path function:Invoke-BadgeKeepAwakeNative -Value $realKeepAwakeNative
    Remove-Variable -Name awakeProbe, awakeFailRet, awakeThrowRet -Scope Script -ErrorAction SilentlyContinue
  }

  Write-Host 'Badge unattended flow'
  $flowFns = @('Test-ActivityBusy', 'Get-DetectableApps', 'Get-BadgeRunPicks', 'Start-Activity',
    'Wait-WithControls', 'Stop-Activity', 'Test-DiscordDetectedGame', 'Set-BadgeKeepAwake',
    'Wait-ForUserContinue', 'Clear-UiScreen', 'Add-BadgeRun', 'Add-SpoofHistory', 'Remove-BadgeRetry')
  $savedFns = @{}
  foreach ($fn in $flowFns) { $savedFns[$fn] = (Get-Item -Path "function:$fn").ScriptBlock }
  $hadSleepFn = [bool](Get-Item -Path 'function:Start-Sleep' -ErrorAction SilentlyContinue)
  $savedSleepFn = if ($hadSleepFn) { (Get-Item -Path 'function:Start-Sleep').ScriptBlock } else { $null }
  try {
    Remove-Item -LiteralPath $BadgeRetryFile, $BadgeRunsFile, $SpoofHistoryFile -Force -ErrorAction SilentlyContinue
    Save-BadgeState -Count 24
    function Clear-UiScreen {}
    function Start-Sleep { param([int]$Milliseconds = 0, [int]$Seconds = 0) }
    function Test-ActivityBusy { param([switch]$Warn) return $false }
    function Get-DetectableApps { @([pscustomobject]@{ id = '7000'; name = 'Placeholder'; executables = @() }) }
    function Wait-ForUserContinue { param([string]$Prompt = '') $script:flowPaused = $true }
    function Set-BadgeKeepAwake {
      param([bool]$On = $false)
      $script:flowAwake += $(if ($On) { 'on' } else { 'off' })
      if ($On -and $script:flowAwakeThrow) { throw 'keep-awake unavailable' }
      return [bool]$script:flowAwakeOk
    }
    function Get-BadgeRunPicks {
      param([object[]]$Apps = @(), [int]$WantCount = 3)
      $script:flowWant = $WantCount
      return @($script:flowPicks)
    }
    function Start-Activity {
      param($App, $Exe, [int]$DurationSeconds = 0, $Quest = $null, [switch]$IsQueue, [switch]$DeferSpoofHistory)
      $script:flowStarts += [string]$App.name
      $script:flowDefer += [bool]$DeferSpoofHistory
      if ([string]$App.name -eq 'Fail Game') { throw 'simulated launch failure' }
      $nowMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
      return [pscustomobject]@{
        RunId = ('run-' + $App.id); Pid = 4242; Game = [string]$App.name; AppId = [string]$App.id
        ExePath = ('C:\Games\' + $App.name + '\' + $Exe.name); GameRoot = ('C:\Games\' + $App.name)
        StartedAtMs = $nowMs; EndsAtMs = ($nowMs + 900000); DurationSeconds = $DurationSeconds
      }
    }
    function Wait-WithControls {
      param($Record = $null, [datetime]$Until = [datetime]::MinValue, [string]$Mode = 'Detach',
        [datetime]$SkipFloorUntil = [datetime]::MinValue, [int]$TotalSeconds = 0, [switch]$ShowCountdown,
        [string]$NextLabel = '', [string]$BadgeStopPath = '', [string[]]$Footer = @())
      if (-not $Record) { $script:flowGaps++; return 'elapsed' }
      $script:flowWaits += [string]$Record.Game
      if ($script:flowResultMap.ContainsKey([string]$Record.Game)) { return $script:flowResultMap[[string]$Record.Game] }
      return 'completed'
    }
    function Stop-Activity { param([switch]$Quiet) $script:flowStops++; return 1 }
    function Test-DiscordDetectedGame {
      param([string]$ExePath = '', [string]$GameName = '', [datetime]$StartedAt = [datetime]::MinValue, [string[]]$Lines = $null)
      $script:flowDetect += $GameName
      if ($GameName -eq 'Done One') {
        return [pscustomobject]@{ Detected = $true; Game = $GameName; At = (Get-Date); Evidence = 'renderer_js.log' }
      }
      return [pscustomobject]@{ Detected = $false; Game = $GameName; At = $null; Evidence = '' }
    }

    $initialFlowPicks = @(
      [pscustomobject]@{ App = [pscustomobject]@{ id = '7001'; name = 'Done One' }; Exe = [pscustomobject]@{ name = 'win64/done1.exe' } }
      [pscustomobject]@{ App = [pscustomobject]@{ id = '7002'; name = 'Skip Game' }; Exe = [pscustomobject]@{ name = 'win64/skip.exe' } }
      [pscustomobject]@{ App = [pscustomobject]@{ id = '7003'; name = 'Fail Game' }; Exe = [pscustomobject]@{ name = 'win64/fail.exe' } }
      [pscustomobject]@{ App = [pscustomobject]@{ id = '7004'; name = 'Done Two' }; Exe = [pscustomobject]@{ name = 'win64/done2.exe' } }
    )
    $script:flowAwake = @(); $script:flowStarts = @(); $script:flowDefer = @()
    $script:flowWaits = @(); $script:flowGaps = 0; $script:flowStops = 0
    $script:flowDetect = @(); $script:flowPaused = $false; $script:flowWant = -1
    $script:flowResultMap = @{ 'Skip Game' = 'skip' }
    $script:flowAwakeOk = $true; $script:flowAwakeThrow = $false
    $script:flowPicks = $initialFlowPicks
    $flowOut = @(& { Invoke-BadgeFarmCli -CountText 'all' -DurationText '15m' } 6>&1)
    $summary = @($flowOut | Where-Object { $null -ne $_.PSObject.Properties['Completed'] } | Select-Object -First 1)
    $captured = @($flowOut | ForEach-Object { [string]$_ }) -join "`n"
    Assert-True ($null -ne $summary) 'CLI badge farm returns a summary object'
    Assert-True ($summary.Total -eq 4 -and $summary.Completed -eq 2 -and $summary.Skipped -eq 1 -and $summary.Failed -eq 1 -and $summary.Detected -eq 1 -and -not $summary.Stopped) 'unattended farm continues past skip and launch failure'
    Assert-Equal ($script:flowAwake -join ',') 'on,off' 'keep-awake enabled during run and reset after'
    Assert-Equal ($script:flowWaits -join ',') 'Done One,Skip Game,Done Two' 'failed launch does not wait; continues to next game'
    Assert-Equal ($script:flowDetect -join ',') 'Done One,Done Two' 'only completed games get a detection-log check'
    Assert-True ($script:flowWant -eq 0) 'all count requests every unused game'
    Assert-True (@($script:flowDefer | Where-Object { -not $_ }).Count -eq 0) 'badge runs defer spoof history until completion'
    Assert-Equal (@(Read-SpoofHistory | ForEach-Object { [string]$_.id } | Sort-Object) -join ',') '7001,7004' 'only completed badge games enter spoof history'
    $flowRetry = @(Read-BadgeRetry)
    Assert-Equal (@($flowRetry | ForEach-Object { [string]$_.id } | Sort-Object) -join ',') '7002,7003' 'skipped and failed games stay queued for retry'
    $flowRuns = @(Read-BadgeRuns)
    Assert-Equal (@($flowRuns | ForEach-Object { [string]$_.name } | Sort-Object) -join ',') 'Done One,Done Two' 'completed games are recorded in badge run history'
    Assert-True (-not $script:flowPaused) 'CLI badge farm never pauses for a key'
    Assert-True ($captured -match 'Completed : 2 of 4' -and $captured -match 'Skipped\s+: 1' -and $captured -match 'Failed\s+: 1' -and $captured -match 'Log check : 1 of 2') 'CLI summary reports completed, skipped, failed and log check'
    Assert-True ($captured -match 'Game Variety badge farm: 4 game\(s\) x 15m') 'CLI prints the plan before running'
    Assert-True ($captured -match 'count could rise from 24 to 25') 'CLI summary estimates badge count rise from saved state'

    Remove-Item -LiteralPath $BadgeRetryFile, $BadgeRunsFile, $SpoofHistoryFile -Force -ErrorAction SilentlyContinue
    $script:flowAwake = @(); $script:flowStarts = @(); $script:flowDefer = @()
    $script:flowWaits = @(); $script:flowGaps = 0; $script:flowStops = 0
    $script:flowDetect = @(); $script:flowPaused = $false
    $script:flowPicks = @($initialFlowPicks[0], $initialFlowPicks[1])
    $script:flowResultMap = @{ 'Done One' = 'stop' }
    $script:stopSummary = $null
    $null = & { $script:stopSummary = Invoke-BadgeFarmCli -CountText '2' -DurationText '15m' } 6>$null
    Assert-True ($null -ne $script:stopSummary -and $script:stopSummary.Stopped -and $script:stopSummary.Completed -eq 0 -and $script:stopSummary.Skipped -eq 0) 'stop mid-run returns a stopped summary'
    Assert-Equal ($script:flowStarts -join ',') 'Done One' 'stop does not start later games'
    Assert-Equal (@(Read-SpoofHistory).Count) 0 'stopped game does not enter spoof history'
    Assert-Equal (@(Read-BadgeRetry | ForEach-Object { [string]$_.id } | Sort-Object) -join ',') '7001' 'stopped game stays queued for retry'
    Assert-Equal (@(Read-BadgeRuns).Count) 0 'stopped game is not logged as a badge run'
    Assert-Equal ($script:flowAwake -join ',') 'on,off' 'keep-awake is reset after a stopped run'
    Assert-True (-not $script:flowPaused) 'stopped CLI run does not pause'

    $script:flowStarts = @()
    $script:flowStops = 0
    $script:flowPicks = @($initialFlowPicks[0], $initialFlowPicks[3])
    $script:flowResultMap = @{ 'Done One' = 'stopped' }
    $result = Invoke-BadgeFarmCli -CountText '2' -DurationText '15m' 6>$null
    Assert-True ($result.Failed -eq 1 -and $result.Completed -eq 1 -and -not $result.Stopped) 'unexpected host exit counts as a failure, not a stop request'
    Assert-Equal $script:flowStops 0 'an already exited host does not trigger a global process stop'

    $script:flowStarts = @()
    $bad = Invoke-BadgeFarmCli -CountText 'abc' -DurationText '15m' 6>$null
    Assert-True ($null -eq $bad -and $script:flowStarts.Count -eq 0) 'invalid badge count returns an error without launching'
    $bad2 = Invoke-BadgeFarmCli -CountText 'all' -DurationText '0' 6>$null
    Assert-True ($null -eq $bad2 -and $script:flowStarts.Count -eq 0) 'open-ended badge duration is rejected by the CLI'
    $savedFlowPicks = $script:flowPicks
    $script:flowWant = -1
    $script:flowPicks = @()
    $blankSummary = Invoke-BadgeFarmCli -CountText '' -DurationText '15m' 6>$null
    Assert-True ($null -eq $blankSummary -and $script:flowWant -eq 0 -and $script:flowStarts.Count -eq 0) 'CLI blank badge count requests every unused game'
    $script:flowPicks = $savedFlowPicks

    # Keep-awake failures (false return or thrown) must not stop the run or reset state that was never set.
    foreach ($awakeMode in 'false', 'throw') {
      Remove-Item -LiteralPath $BadgeRetryFile, $BadgeRunsFile, $SpoofHistoryFile -Force -ErrorAction SilentlyContinue
      $script:flowAwake = @(); $script:flowStarts = @(); $script:flowDefer = @()
      $script:flowWaits = @(); $script:flowGaps = 0; $script:flowStops = 0
      $script:flowDetect = @(); $script:flowResultMap = @{}
      $script:flowPicks = @($initialFlowPicks[0])
      $script:flowAwakeOk = $false
      $script:flowAwakeThrow = ($awakeMode -eq 'throw')
      $script:flowAwakeSummary = $null
      $null = & { $script:flowAwakeSummary = Invoke-BadgeFarmCli -CountText '1' -DurationText '15m' } 6>$null
      Assert-True ($null -ne $script:flowAwakeSummary -and $script:flowAwakeSummary.Completed -eq 1) "run continues when keep-awake fails ($awakeMode)"
      Assert-Equal ($script:flowAwake -join ',') 'on' "keep-awake is not reset when enabling it failed ($awakeMode)"
    }
    $script:flowAwakeOk = $true; $script:flowAwakeThrow = $false

    # Failures after a game finishes (log check, history, spoof history, retry clear) are isolated:
    # the completed game is still counted and each failure warns instead of aborting the run.
    Remove-Item -LiteralPath $BadgeRetryFile, $BadgeRunsFile, $SpoofHistoryFile -Force -ErrorAction SilentlyContinue
    $script:flowAwake = @(); $script:flowStarts = @(); $script:flowDefer = @()
    $script:flowWaits = @(); $script:flowGaps = 0; $script:flowStops = 0
    $script:flowDetect = @(); $script:flowResultMap = @{}
    $script:flowPicks = @($initialFlowPicks[0])
    $isoFns = @('Test-DiscordDetectedGame', 'Add-BadgeRun', 'Add-SpoofHistory', 'Remove-BadgeRetry')
    $isoSaved = @{}
    foreach ($fn in $isoFns) { $isoSaved[$fn] = (Get-Item -Path "function:$fn").ScriptBlock }
    try {
      function Test-DiscordDetectedGame {
        param([string]$ExePath = '', [string]$GameName = '', [datetime]$StartedAt = [datetime]::MinValue, [string[]]$Lines = $null)
        throw 'log check exploded'
      }
      function Add-BadgeRun { param([string]$AppId, [string]$Name = '', [long]$StartedAtMs = 0, [long]$EndsAtMs = 0, [int]$Seconds = 0, [bool]$Detected = $false, [string]$Evidence = '') throw 'run save exploded' }
      function Add-SpoofHistory { param([string]$AppId, [string]$Name = '', [string]$Exe = '', [string]$RunId = '') throw 'spoof save exploded' }
      function Remove-BadgeRetry { param([string]$AppId) throw 'retry clear exploded' }
      $script:isoSummary = $null
      $isoOut = @(& { $script:isoSummary = Invoke-BadgeFarmCli -CountText '1' -DurationText '15m' } 6>&1 | ForEach-Object { [string]$_ }) -join "`n"
      Assert-True ($null -ne $script:isoSummary -and $script:isoSummary.Total -eq 1 -and $script:isoSummary.Completed -eq 1 -and $script:isoSummary.Detected -eq 0 -and -not $script:isoSummary.Stopped) 'post-completion log/bookkeeping errors do not block counting a completed game'
      Assert-True ($isoOut -match 'Discord log check failed' -and $isoOut -match 'save badge run history' -and $isoOut -match 'record spoof history' -and $isoOut -match 'clear retry entry') 'post-completion bookkeeping failures are each warned'
    } finally {
      foreach ($fn in $isoFns) { Set-Item -Path "function:$fn" -Value $isoSaved[$fn] }
    }
    $script:flowAwakeOk = $true; $script:flowAwakeThrow = $false

    Remove-Item -LiteralPath $BadgeRetryFile, $BadgeRunsFile, $SpoofHistoryFile -Force -ErrorAction SilentlyContinue
    $script:flowAwake = @(); $script:flowStarts = @(); $script:flowDefer = @()
    $script:flowWaits = @(); $script:flowGaps = 0; $script:flowStops = 0
    $script:flowDetect = @(); $script:flowPaused = $false
    $script:flowPicks = @(for ($n = 1; $n -le 6; $n++) {
      [pscustomobject]@{
        App = [pscustomobject]@{ id = ('71{0:00}' -f $n); name = 'Fail Game' }
        Exe = [pscustomobject]@{ name = ('win64/fail{0}.exe' -f $n) }
      }
    })
    $script:flowResultMap = @{}
    $script:capSummary = $null
    $null = & { $script:capSummary = Invoke-BadgeFarmCli -CountText 'all' -DurationText '15m' } 6>$null
    Assert-True ($null -ne $script:capSummary -and $script:capSummary.Stopped -and $script:capSummary.Failed -eq 5 -and $script:capSummary.Total -eq 6) 'badge run stops after five consecutive failures'
    Assert-Equal @($script:flowStarts).Count 5 'sixth game is not started after the failure cap'
    Assert-Equal @(Read-BadgeRetry).Count 5 'games attempted before the failure cap stay queued for retry'
    Assert-Equal ($script:flowAwake -join ',') 'on,off' 'keep-awake is reset when the failure cap stops the run'
    Assert-True (-not $script:flowPaused -and $script:flowGaps -eq 4 -and @($script:flowDetect).Count -eq 0) 'failure cap does not pause, check the log or wait after the fifth failure'
  } finally {
    foreach ($fn in $flowFns) { Set-Item -Path "function:$fn" -Value $savedFns[$fn] }
    if ($hadSleepFn) { Set-Item -Path function:Start-Sleep -Value $savedSleepFn }
    else { Remove-Item -Path function:Start-Sleep -Force -ErrorAction SilentlyContinue }
    Remove-Item -LiteralPath $BadgeRetryFile, $BadgeRunsFile, $SpoofHistoryFile -Force -ErrorAction SilentlyContinue
  }

  Write-Host 'CLI validation + exit codes'
  Assert-Equal (Get-CliValidationError) '' 'no CLI flags is valid (interactive menu)'
  Assert-Equal (Get-CliValidationError -Stop) '' '-Stop alone is valid'
  Assert-Equal (Get-CliValidationError -BadgeFarm) '' '-BadgeFarm alone is valid'
  Assert-Equal (Get-CliValidationError -BadgeFarm -BadgeCount 'all' -Duration '2h') '' '-BadgeFarm with all and 2h is valid'
  Assert-Equal (Get-CliValidationError -Random -Duration '15m') '' '-Random with duration is valid'
  Assert-Equal (Get-CliValidationError -Game 'X' -Duration '15m') '' '-Game with duration is valid'
  Assert-True ((Get-CliValidationError -BadgeFarm -Random) -match 'BadgeFarm') '-BadgeFarm rejects -Random'
  Assert-True ((Get-CliValidationError -BadgeFarm -Game 'X') -match 'BadgeFarm') '-BadgeFarm rejects -Game'
  Assert-True ((Get-CliValidationError -BadgeCount '3') -match 'BadgeCount') '-BadgeCount requires -BadgeFarm'
  Assert-True ((Get-CliValidationError -Random -Game 'X') -match 'either') '-Random rejects -Game'
  Assert-True ((Get-CliValidationError -BadgeFarm -BadgeCount 'abc') -match 'Invalid game count') '-BadgeFarm validates the count before launch'
  Assert-True ((Get-CliValidationError -BadgeFarm -Duration '14m') -match '15 minutes') '-BadgeFarm validates the duration before launch'
  Assert-True ((Get-CliValidationError -Stop -BadgeFarm) -match 'Stop') '-Stop rejects -BadgeFarm'
  Assert-True ((Get-CliValidationError -Stop -Random) -match 'Stop') '-Stop rejects -Random'
  Assert-True ((Get-CliValidationError -Stop -Game 'X') -match 'Stop') '-Stop rejects -Game'
  Assert-True ((Get-CliValidationError -Stop -Duration '15m') -match 'Stop') '-Stop rejects -Duration'
  Assert-True ((Get-CliValidationError -Stop -BadgeCount '3') -match 'Stop') '-Stop rejects -BadgeCount'

  $okExit = [pscustomobject]@{ Total = 2; Completed = 2; Skipped = 0; Failed = 0; Stopped = $false; Error = '' }
  Assert-Equal (Get-BadgeFarmExitCode -Summary $okExit) 0 'exit code 0 when every planned game completed'
  Assert-Equal (Get-BadgeFarmExitCode -Summary @('noise', $okExit)) 0 'exit code ignores non-summary output before the summary'
  Assert-Equal (Get-BadgeFarmExitCode -Summary $null) 1 'exit code 1 when the CLI returned no summary (preflight/runtime failure)'
  $exitCases = @(
    [pscustomobject]@{ Name = 'incomplete'; Total = 2; Completed = 1; Skipped = 0; Failed = 0; Stopped = $false; Error = '' }
    [pscustomobject]@{ Name = 'skipped'; Total = 2; Completed = 1; Skipped = 1; Failed = 0; Stopped = $false; Error = '' }
    [pscustomobject]@{ Name = 'failed'; Total = 2; Completed = 1; Skipped = 0; Failed = 1; Stopped = $false; Error = '' }
    [pscustomobject]@{ Name = 'stopped'; Total = 2; Completed = 0; Skipped = 0; Failed = 0; Stopped = $true; Error = '' }
    [pscustomobject]@{ Name = 'error'; Total = 1; Completed = 1; Skipped = 0; Failed = 0; Stopped = $false; Error = 'boom' }
    [pscustomobject]@{ Name = 'empty plan'; Total = 0; Completed = 0; Skipped = 0; Failed = 0; Stopped = $false; Error = '' }
  )
  foreach ($c in $exitCases) { Assert-Equal (Get-BadgeFarmExitCode -Summary $c) 1 "exit code 1 for $($c.Name)" }

  Write-Host 'Run reconcile'
  $dead = Start-Process cmd.exe -ArgumentList '/c', 'exit' -PassThru -WindowStyle Hidden
  $dead.WaitForExit()
  function New-FakeRun([string]$RunId, [string]$QuestId, [int]$ProcessId = $dead.Id, [string]$ExeName = 'x.exe', [long]$EndsAtMs = 0,
      [string]$AppId = '', [string]$GameName = 'Test Game', [switch]$DeferSpoofHistory) {
    $stubDir = Join-Path $GamesRoot 'Test Game'
    New-Item -ItemType Directory -Force -Path (Join-Path $stubDir 'win64') | Out-Null
    Set-Content -LiteralPath (Join-Path $stubDir "win64\$ExeName") -Value 'x'
    Set-Content -LiteralPath (Join-Path $stubDir $StubMarker) -Value 'x'
    New-Item -ItemType Directory -Force -Path $RunDir | Out-Null
    Save-Json -Path (Get-RunPath 'active.json') -Object ([pscustomobject]@{
      RunId = $RunId; Pid = $ProcessId; Game = $GameName; AppId = $AppId; ExePath = (Join-Path $stubDir "win64\$ExeName")
      GameRoot = $stubDir; EndsAtMs = $EndsAtMs; QuestId = $QuestId; QuestName = 'Fake'; QuestApp = 'Test Game'
      DeferSpoofHistory = [bool]$DeferSpoofHistory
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

  # Deferred badge runs reconcile spoof history and retry state when a later reconcile
  # discovers the run finished; stopped runs leave both alone.
  Remove-Item -LiteralPath $BadgeRetryFile, $SpoofHistoryFile -Force -ErrorAction SilentlyContinue
  try {
    [void](Add-BadgeRetry -AppId '9101' -Name 'Deferred Done')
    $stub = New-FakeRun 'run-defer-done' '' -GameName 'Deferred Done' -AppId '9101' -DeferSpoofHistory
    Set-Content -LiteralPath (Get-RunPath 'done.flag') -Value 'run-defer-done'
    [void](Get-ActivityState)
    Assert-True (@(Read-SpoofHistory | Where-Object { [string]$_.id -eq '9101' }).Count -eq 1) 'completed deferred run adds spoof history on reconcile'
    Assert-True (@(Read-BadgeRetry | Where-Object { [string]$_.id -eq '9101' }).Count -eq 0) 'completed deferred run clears its retry entry on reconcile'
    Assert-True (-not (Test-Path -LiteralPath $stub)) 'completed deferred run removes its stub'

    [void](Add-BadgeRetry -AppId '9102' -Name 'Deferred Stopped')
    $stub = New-FakeRun 'run-defer-stopped' '' -GameName 'Deferred Stopped' -AppId '9102' -DeferSpoofHistory
    [void](Get-ActivityState)
    Assert-True (@(Read-SpoofHistory | Where-Object { [string]$_.id -eq '9102' }).Count -eq 0) 'stopped deferred run does not add spoof history'
    Assert-True (@(Read-BadgeRetry | Where-Object { [string]$_.id -eq '9102' }).Count -eq 1) 'stopped deferred run stays queued for retry'
    Assert-True (-not (Test-Path -LiteralPath $stub)) 'stopped deferred run still removes its stub'
  } finally {
    Remove-Item -LiteralPath $BadgeRetryFile, $SpoofHistoryFile -Force -ErrorAction SilentlyContinue
  }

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

  # Failed stub creation and failed starts clean up partial stubs, markers, flags and the HTA.
  $realResolveSource = ${function:Resolve-SourceBinary}
  $realWriteHta = ${function:Write-ActivityHostHta}
  $realHideWindow = ${function:Hide-ActivityWindow}
  $hadSleepFn = [bool](Get-Item -Path 'function:Start-Sleep' -ErrorAction SilentlyContinue)
  $savedSleepFn = if ($hadSleepFn) { (Get-Item -Path 'function:Start-Sleep').ScriptBlock } else { $null }
  $hadStartProcessFn = [bool](Get-Item -Path 'function:Start-Process' -ErrorAction SilentlyContinue)
  $savedStartProcessFn = if ($hadStartProcessFn) { (Get-Item -Path 'function:Start-Process').ScriptBlock } else { $null }
  try {
    function Start-Sleep { param([int]$Milliseconds = 0, [int]$Seconds = 0) }
    function Resolve-SourceBinary { throw 'source binary missing' }
    Assert-Throws { New-ActivityExecutable -DetectablePath 'win64/fail.exe' -GameName 'Copy Fail' -AppId '9301' } 'stub copy failure propagates'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $GamesRoot 'Copy Fail'))) 'failed stub copy removes its partial folder'
    Set-Item -Path function:Resolve-SourceBinary -Value $realResolveSource

    $startExe = [pscustomobject]@{ name = 'win64/fail.exe' }
    function Write-ActivityHostHta { throw 'hta write failed' }
    Assert-Throws { Start-Activity -App ([pscustomobject]@{ id = '9302'; name = 'Start Fail Early' }) -Exe $startExe -DurationSeconds 900 -DeferSpoofHistory } 'failed start propagates'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $GamesRoot 'Start Fail Early'))) 'failed start removes its stub folder'
    Assert-True (-not (Test-Path -LiteralPath (Get-RunPath 'active.json'))) 'failed start leaves no active marker'
    Assert-True (-not (Test-Path -LiteralPath (Get-RunPath 'activity-host.hta'))) 'failed start leaves no HTA'
    Set-Item -Path function:Write-ActivityHostHta -Value $realWriteHta

    # Post-launch failure: the process is stopped and the same cleanup runs.
    function Start-Process {
      param([string]$FilePath, [string]$WorkingDirectory, $ArgumentList, [string]$WindowStyle, [switch]$PassThru)
      return [pscustomobject]@{ Id = 999991; HasExited = $false }
    }
    function Hide-ActivityWindow { param([int]$ProcessId) throw 'hide failed' }
    Assert-Throws { Start-Activity -App ([pscustomobject]@{ id = '9303'; name = 'Start Fail Late' }) -Exe $startExe -DurationSeconds 900 -DeferSpoofHistory } 'post-launch failure propagates'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $GamesRoot 'Start Fail Late'))) 'post-launch failure removes its stub folder'
    Assert-True (-not (Test-Path -LiteralPath (Get-RunPath 'active.json'))) 'post-launch failure leaves no active marker'
    Assert-True (-not (Test-Path -LiteralPath (Get-RunPath 'activity-host.hta'))) 'post-launch failure removes the HTA'

    # A successful deferred start persists the flag and leaves spoof history for completion.
    Remove-Item -LiteralPath $SpoofHistoryFile -Force -ErrorAction SilentlyContinue
    function Start-Process {
      param([string]$FilePath, [string]$WorkingDirectory, $ArgumentList, [string]$WindowStyle, [switch]$PassThru)
      return [pscustomobject]@{ Id = 999993; HasExited = $false }
    }
    function Hide-ActivityWindow { param([int]$ProcessId) }
    $deferRec = Start-Activity -App ([pscustomobject]@{ id = '9304'; name = 'Defer Start' }) -Exe $startExe -DurationSeconds 900 -DeferSpoofHistory
    Assert-True ($deferRec.DeferSpoofHistory -eq $true) 'Start-Activity returns DeferSpoofHistory'
    $deferMarker = Read-ActivityMarker
    Assert-True ($deferMarker -and [bool]$deferMarker.DeferSpoofHistory) 'active marker persists DeferSpoofHistory'
    Assert-True (@(Read-SpoofHistory | Where-Object { [string]$_.id -eq '9304' }).Count -eq 0) 'deferred start does not write spoof history at launch'
    [void](Complete-ActivityRun $deferRec)
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $GamesRoot 'Defer Start'))) 'cleanup removes the deferred start stub'
  } finally {
    Set-Item -Path function:Resolve-SourceBinary -Value $realResolveSource
    Set-Item -Path function:Write-ActivityHostHta -Value $realWriteHta
    Set-Item -Path function:Hide-ActivityWindow -Value $realHideWindow
    if ($hadStartProcessFn) { Set-Item -Path function:Start-Process -Value $savedStartProcessFn }
    else { Remove-Item -Path function:Start-Process -Force -ErrorAction SilentlyContinue }
    if ($hadSleepFn) { Set-Item -Path function:Start-Sleep -Value $savedSleepFn }
    else { Remove-Item -Path function:Start-Sleep -Force -ErrorAction SilentlyContinue }
  }

  # A host window that never appears warns after the retry budget instead of failing silently.
  $hadHideSleepFn = [bool](Get-Item -Path 'function:Start-Sleep' -ErrorAction SilentlyContinue)
  $savedHideSleepFn = if ($hadHideSleepFn) { (Get-Item -Path 'function:Start-Sleep').ScriptBlock } else { $null }
  try {
    function Start-Sleep { param([int]$Milliseconds = 0, [int]$Seconds = 0) }
    $hideOut = @(& { Hide-ActivityWindow -ProcessId 999994 } 6>&1 | ForEach-Object { [string]$_ }) -join "`n"
    Assert-True ($hideOut -match 'Could not find the activity host window') 'hiding a missing host window warns after retries'
  } finally {
    if ($hadHideSleepFn) { Set-Item -Path function:Start-Sleep -Value $savedHideSleepFn }
    else { Remove-Item -Path function:Start-Sleep -Force -ErrorAction SilentlyContinue }
  }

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

  Set-Content -LiteralPath (Get-RunPath 'stop.flag') -Value 'x'
  $gapStop = Wait-WithControls -Until (Get-Date).AddSeconds(10) -Mode Queue -SkipFloorUntil (Get-Date).AddSeconds(10)
  Assert-Equal $gapStop 'stop' 'stop flag ends a badge gap immediately'
  Clear-RunFlags

  Set-Content -LiteralPath (Get-RunPath 'skip.flag') -Value 'x'
  $gapEarly = Wait-WithControls -Until (Get-Date).AddMilliseconds(300) -Mode Queue -SkipFloorUntil (Get-Date).AddSeconds(10)
  Assert-Equal $gapEarly 'elapsed' 'skip during a gap is ignored before the 15s floor'
  Assert-True ($null -eq (Get-RunFlag)) 'early skip flag is cleared'

  Set-Content -LiteralPath (Get-RunPath 'skip.flag') -Value 'x'
  $gapSkip = Wait-WithControls -Until (Get-Date).AddSeconds(10) -Mode Queue -SkipFloorUntil (Get-Date).AddSeconds(-1)
  Assert-Equal $gapSkip 'skip' 'skip after the floor ends the gap wait early'
  Clear-RunFlags

  Write-Host 'Legacy folder migration'
  $legacyPkg = Join-Path $tmp 'legacy-pkg'
  $legacyApp = Join-Path $legacyPkg 'app'
  New-Item -ItemType Directory -Force -Path (Join-Path $legacyApp 'data'), (Join-Path $legacyPkg 'data\.run'), (Join-Path $legacyPkg 'data\sub'), (Join-Path $legacyPkg 'Games\Old') | Out-Null
  Set-Content -LiteralPath (Join-Path $legacyPkg 'Start Discord Games.cmd') -Value '@echo off'
  $legacyExport = '{"quests":[{"id":"1"}]}'
  [IO.File]::WriteAllText((Join-Path $legacyPkg 'Your_Quests.json'), $legacyExport)
  [IO.File]::WriteAllText((Join-Path $legacyPkg 'Your_Quests.json.bak'), 'old bak')
  [IO.File]::WriteAllText((Join-Path $legacyPkg 'data\spoofed-games.json'), 'legacy spoof')
  [IO.File]::WriteAllText((Join-Path $legacyPkg 'data\badge-state.json'), 'legacy badge')
  [IO.File]::WriteAllText((Join-Path $legacyPkg 'data\sub\nested.json'), 'nested')
  [IO.File]::WriteAllText((Join-Path $legacyPkg 'data\.run\active.json'), 'old run')
  [IO.File]::WriteAllText((Join-Path $legacyApp 'data\badge-state.json'), 'new badge')
  $appQuests = Join-Path $legacyApp 'Your_Quests.json'
  # Placeholder written by Initialize-Workspace on a first launch before migration.
  [IO.File]::WriteAllText($appQuests, "{`n  `"quests`": []`n}`n")
  $mig = Move-LegacyUserData -AppRoot $legacyApp -QuestsPath $appQuests
  Assert-Equal ([IO.File]::ReadAllText($appQuests)) $legacyExport 'legacy export replaces the empty placeholder'
  Assert-True (-not (Test-Path -LiteralPath (Join-Path $legacyPkg 'Your_Quests.json'))) 'legacy export is moved, not copied'
  Assert-Equal ([IO.File]::ReadAllText("$appQuests.bak")) 'old bak' 'legacy export backup is moved'
  Assert-Equal ([IO.File]::ReadAllText((Join-Path $legacyApp 'data\spoofed-games.json'))) 'legacy spoof' 'legacy state files move into app\data'
  Assert-Equal ([IO.File]::ReadAllText((Join-Path $legacyApp 'data\sub\nested.json'))) 'nested' 'nested legacy data keeps its relative path'
  Assert-Equal ([IO.File]::ReadAllText((Join-Path $legacyApp 'data\badge-state.json'))) 'new badge' 'existing app data is never overwritten'
  Assert-True (Test-Path -LiteralPath (Join-Path $legacyPkg 'data\badge-state.json')) 'a conflicting legacy file stays in place'
  Assert-True (-not (Test-Path -LiteralPath (Join-Path $legacyApp 'data\.run'))) 'old run state is not migrated'
  Assert-True (-not (Test-Path -LiteralPath (Join-Path $legacyPkg 'data\sub'))) 'emptied legacy folders are removed'
  Assert-True (Test-Path -LiteralPath (Join-Path $legacyPkg 'Games\Old')) 'legacy Games folder with content is left alone'
  Assert-Equal $mig.Moved.Count 4 'migration reports each moved item'
  $mig2 = Move-LegacyUserData -AppRoot $legacyApp -QuestsPath $appQuests
  Assert-Equal $mig2.Moved.Count 0 'migration is idempotent'
  Remove-Item -LiteralPath (Join-Path $legacyPkg 'Games\Old') -Force
  $null = Move-LegacyUserData -AppRoot $legacyApp -QuestsPath $appQuests
  Assert-True (-not (Test-Path -LiteralPath (Join-Path $legacyPkg 'Games'))) 'an empty legacy Games folder is removed'

  [IO.File]::WriteAllText((Join-Path $legacyPkg 'Your_Quests.json'), '{"quests":[{"id":"9"}]}')
  $null = Move-LegacyUserData -AppRoot $legacyApp -QuestsPath $appQuests
  Assert-Equal ([IO.File]::ReadAllText($appQuests)) $legacyExport 'a real app export is never replaced'
  Remove-Item -LiteralPath (Join-Path $legacyPkg 'Your_Quests.json') -Force

  Remove-Item -LiteralPath $appQuests -Force
  [IO.File]::WriteAllText((Join-Path $legacyPkg 'quests.json'), $legacyExport)
  $null = Move-LegacyUserData -AppRoot $legacyApp -QuestsPath $appQuests
  Assert-Equal ([IO.File]::ReadAllText($appQuests)) $legacyExport 'old quests.json name migrates to Your_Quests.json'

  [IO.File]::WriteAllText((Join-Path $legacyPkg 'quests.json'), $legacyExport)
  Remove-Item -LiteralPath $appQuests -Force
  $null = Move-LegacyUserData -AppRoot $legacyApp -QuestsPath ''
  Assert-True (-not (Test-Path -LiteralPath $appQuests)) 'a custom -QuestsFile skips export migration'

  # Source checkouts and folders without the release launcher are never touched.
  $srcRoot = Join-Path $tmp 'legacy-src'
  New-Item -ItemType Directory -Force -Path (Join-Path $srcRoot 'data') | Out-Null
  Set-Content -LiteralPath (Join-Path $srcRoot 'Start Discord Games.cmd') -Value '@echo off'
  [IO.File]::WriteAllText((Join-Path $srcRoot 'data\x.json'), 'x')
  Assert-Equal (Move-LegacyUserData -AppRoot $srcRoot -QuestsPath (Join-Path $srcRoot 'Your_Quests.json')).Moved.Count 0 'source checkout root is not migrated'
  $noLauncher = Join-Path $tmp 'legacy-nolauncher'
  New-Item -ItemType Directory -Force -Path (Join-Path $noLauncher 'app'), (Join-Path $noLauncher 'data') | Out-Null
  [IO.File]::WriteAllText((Join-Path $noLauncher 'data\x.json'), 'x')
  Assert-Equal (Move-LegacyUserData -AppRoot (Join-Path $noLauncher 'app')).Moved.Count 0 'an app folder without the release launcher is not migrated'

  Write-Host 'Auto-update'
  Assert-Equal $script:AppVersion ([IO.File]::ReadAllText((Join-Path $repo 'VERSION'))).Trim() 'app reads the release VERSION file'
  . (Join-Path $repo 'tools\AutoUpdate.ps1')
  Assert-Equal (ConvertTo-AppVersion 'v1.3.0').ToString() '1.3.0' 'update version parses a leading v'
  Assert-True ((ConvertTo-AppVersion '1.4.0') -gt (ConvertTo-AppVersion '1.3.0')) 'newer release versions compare greater'
  Assert-True ($null -eq (ConvertTo-AppVersion 'not-a-version')) 'invalid release tags are rejected'
  $updateUrl = 'https://github.com/Dysekt-AI/DiscordGames/releases/download/v1.4.0/DiscordGames-1.4.0-update-win-x64.zip'
  $fullUrl = 'https://github.com/Dysekt-AI/DiscordGames/releases/download/v1.4.0/DiscordGames-1.4.0-win-x64.zip'
  Assert-True (Test-GitHubReleaseAssetUrl -Url $updateUrl) 'GitHub release asset URL is accepted'
  Assert-True (-not (Test-GitHubReleaseAssetUrl -Url 'https://evil.example/DiscordGames-1.4.0-update-win-x64.zip')) 'non-GitHub asset host is rejected'
  Assert-True (-not (Test-GitHubReleaseAssetUrl -Url 'http://github.com/Dysekt-AI/DiscordGames/releases/download/v1.4.0/x.zip')) 'non-HTTPS asset URL is rejected'
  $releaseFree = [pscustomobject]@{
    tag_name = 'v1.4.0'
    assets = @(
      [pscustomobject]@{ name = 'DiscordGames-1.4.0-win-x64.zip'; browser_download_url = $fullUrl }
      [pscustomobject]@{ name = 'DiscordGames-1.4.0-update-win-x64.zip'; browser_download_url = $updateUrl }
    )
  }
  $chosenAsset = Select-ReleaseUpdateAsset -Release $releaseFree -Architecture 'x64'
  Assert-Equal $chosenAsset.name 'DiscordGames-1.4.0-update-win-x64.zip' 'lightweight update asset is preferred over the full ZIP'
  $releaseFullOnly = [pscustomobject]@{
    tag_name = 'v1.4.0'
    assets = @([pscustomobject]@{ name = 'DiscordGames-1.4.0-win-x64.zip'; browser_download_url = $fullUrl })
  }
  $fallbackAsset = Select-ReleaseUpdateAsset -Release $releaseFullOnly -Architecture 'x64'
  Assert-Equal $fallbackAsset.name 'DiscordGames-1.4.0-win-x64.zip' 'full ZIP is the fallback update asset'
  $releaseWrongArch = [pscustomobject]@{
    tag_name = 'v1.4.0'
    assets = @([pscustomobject]@{ name = 'DiscordGames-1.4.0-update-win-arm64.zip'; browser_download_url = 'https://github.com/Dysekt-AI/DiscordGames/releases/download/v1.4.0/DiscordGames-1.4.0-update-win-arm64.zip' })
  }
  Assert-True ($null -eq (Select-ReleaseUpdateAsset -Release $releaseWrongArch -Architecture 'x64')) 'update asset selection matches the OS architecture'

  $updPkg = Join-Path $tmp 'auto-update-package'
  $updApp = Join-Path $updPkg 'app'
  New-Item -ItemType Directory -Force -Path (Join-Path $updApp 'data'), (Join-Path $updApp 'Games\stub'), (Join-Path $updApp 'runtime\pwsh') | Out-Null
  [IO.File]::WriteAllText((Join-Path $updPkg 'README.md'), 'old readme')
  [IO.File]::WriteAllText((Join-Path $updApp 'DiscordGames.ps1'), 'old script')
  [IO.File]::WriteAllText((Join-Path $updApp 'AutoUpdate.ps1'), 'old updater')
  [IO.File]::WriteAllText((Join-Path $updApp 'HOW_IT_WORKS.md'), 'old docs')
  [IO.File]::WriteAllText((Join-Path $updApp 'VERSION'), '1.2.0')
  [IO.File]::WriteAllText((Join-Path $updApp 'Your_Quests.json'), '{"quests":[{"id":"keep"}]}')
  [IO.File]::WriteAllText((Join-Path $updApp 'Your_Quests.json.bak'), 'backup')
  [IO.File]::WriteAllText((Join-Path $updApp 'data\badge-state.json'), '{"Count":24}')
  [IO.File]::WriteAllText((Join-Path $updApp 'Games\stub\running.txt'), 'keep')
  [IO.File]::WriteAllText((Join-Path $updApp 'runtime\pwsh\pwsh.exe'), 'existing runtime')

  $updStage = Join-Path $tmp 'auto-update-stage'
  New-Item -ItemType Directory -Force -Path (Join-Path $updStage 'app\data'), (Join-Path $updStage 'app\runtime\pwsh') | Out-Null
  [IO.File]::WriteAllText((Join-Path $updStage 'README.md'), 'new readme')
  [IO.File]::WriteAllText((Join-Path $updStage 'app\DiscordGames.ps1'), 'new script')
  [IO.File]::WriteAllText((Join-Path $updStage 'app\AutoUpdate.ps1'), 'new updater')
  [IO.File]::WriteAllText((Join-Path $updStage 'app\HOW_IT_WORKS.md'), 'new docs')
  [IO.File]::WriteAllText((Join-Path $updStage 'app\VERSION'), '1.4.0')
  [IO.File]::WriteAllText((Join-Path $updStage 'app\Your_Quests.json'), '{"quests":[]}')
  [IO.File]::WriteAllText((Join-Path $updStage 'app\data\badge-state.json'), '{"Count":0}')
  [IO.File]::WriteAllText((Join-Path $updStage 'app\runtime\pwsh\pwsh.exe'), 'new runtime')
  $updZip = Join-Path $tmp 'auto-update-online.zip'
  Compress-Archive -Path (Join-Path $updStage '*') -DestinationPath $updZip
  Assert-True (Test-ArchiveHasSafePaths -ArchivePath $updZip) 'safe update archive paths pass validation'

  $badZip = Join-Path $tmp 'auto-update-unsafe.zip'
  Add-Type -AssemblyName System.IO.Compression
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $badArchive = [IO.Compression.ZipFile]::Open($badZip, [IO.Compression.ZipArchiveMode]::Create)
  try {
    $badEntry = $badArchive.CreateEntry('../escape.txt')
    $writer = New-Object IO.StreamWriter($badEntry.Open())
    $writer.Write('x')
    $writer.Dispose()
  } finally { $badArchive.Dispose() }
  Assert-True (-not (Test-ArchiveHasSafePaths -ArchivePath $badZip)) 'archive path traversal is rejected'

  $updDigest = 'sha256:' + (Get-FileHash -LiteralPath $updZip -Algorithm SHA256).Hash.ToLowerInvariant()
  $mockRelease = [pscustomobject]@{
    tag_name = 'v1.4.0'
    assets = @([pscustomobject]@{ name = 'DiscordGames-1.4.0-update-win-x64.zip'; browser_download_url = $updateUrl; digest = $updDigest })
  }
  $script:autoUpdateDownloads = 0
  $script:autoUpdateLastUrl = ''
  $autoCopy = { param([string]$Url, [string]$OutFile) $script:autoUpdateDownloads++; $script:autoUpdateLastUrl = $Url; Copy-Item -LiteralPath $updZip -Destination $OutFile -Force }
  $updResult = Invoke-DiscordGamesUpdate -AppRoot $updApp -Release $mockRelease -Architecture 'x64' -DownloadAction $autoCopy -Quiet
  Assert-Equal $updResult.Status 'updated' 'auto-update reports updated status'
  Assert-True ($script:autoUpdateLastUrl -match '\?dgcb=[0-9a-f]{32}$') 'update download uses a unique cache-busting query'
  Assert-Equal $updResult.From '1.2.0' 'auto-update reports the installed version'
  Assert-Equal $updResult.To '1.4.0' 'auto-update reports the new version'
  Assert-Equal (Get-InstalledAppVersion -AppRoot $updApp).ToString() '1.4.0' 'app VERSION is updated'
  Assert-Equal ([IO.File]::ReadAllText((Join-Path $updApp 'DiscordGames.ps1'))) 'new script' 'app script is replaced'
  Assert-Equal ([IO.File]::ReadAllText((Join-Path $updApp 'AutoUpdate.ps1'))) 'new updater' 'updater is replaced'
  Assert-Equal ([IO.File]::ReadAllText((Join-Path $updApp 'HOW_IT_WORKS.md'))) 'new docs' 'docs are replaced'
  Assert-Equal ([IO.File]::ReadAllText((Join-Path $updPkg 'README.md'))) 'new readme' 'release README is replaced'
  Assert-Equal ([IO.File]::ReadAllText((Join-Path $updApp 'Your_Quests.json'))) '{"quests":[{"id":"keep"}]}' 'update preserves Your_Quests.json'
  Assert-Equal ([IO.File]::ReadAllText((Join-Path $updApp 'Your_Quests.json.bak'))) 'backup' 'update preserves quest backups'
  Assert-Equal ([IO.File]::ReadAllText((Join-Path $updApp 'data\badge-state.json'))) '{"Count":24}' 'update preserves data folder state'
  Assert-True (Test-Path -LiteralPath (Join-Path $updApp 'Games\stub\running.txt')) 'update preserves Games folder files'
  Assert-Equal ([IO.File]::ReadAllText((Join-Path $updApp 'runtime\pwsh\pwsh.exe'))) 'existing runtime' 'update preserves bundled runtime'
  $updCurrent = Invoke-DiscordGamesUpdate -AppRoot $updApp -Release $mockRelease -Architecture 'x64' -DownloadAction $autoCopy -Quiet
  Assert-Equal $updCurrent.Status 'current' 'same-version release needs no update'
  Assert-Equal $script:autoUpdateDownloads 1 'up-to-date launch downloads nothing'
  $badDigestRelease = [pscustomobject]@{
    tag_name = 'v1.5.0'
    assets = @([pscustomobject]@{ name = 'DiscordGames-1.5.0-update-win-x64.zip'; browser_download_url = $updateUrl; digest = ('sha256:' + ('0' * 64)) })
  }
  $updBadDigest = Invoke-DiscordGamesUpdate -AppRoot $updApp -Release $badDigestRelease -Architecture 'x64' -DownloadAction $autoCopy -Quiet
  Assert-Equal $updBadDigest.Status 'failed' 'digest mismatch fails the update'
  Assert-True ($updBadDigest.Error -match 'SHA-256') 'digest mismatch explains verification failure'
  Assert-Equal (Get-InstalledAppVersion -AppRoot $updApp).ToString() '1.4.0' 'failed update leaves the old version installed'
  Assert-True (Test-PowerShellFileParses -Path (Join-Path $updApp 'DiscordGames.ps1')) 'installed app script parses'
  $badScript = Join-Path $tmp 'auto-update-invalid.ps1'
  [IO.File]::WriteAllText($badScript, 'if (')
  Assert-True (-not (Test-PowerShellFileParses -Path $badScript)) 'invalid PowerShell is rejected'
  $versionMismatch = ''
  try { $null = Copy-ReleaseUpdate -StageRoot $updStage -PackageRoot $updPkg -ExpectedVersion ([version]'1.5.0') } catch { $versionMismatch = $_.Exception.Message }
  Assert-True ($versionMismatch -match 'does not match release') 'staged VERSION must match the release tag'
  [IO.File]::WriteAllText((Join-Path $updStage 'app\DiscordGames.ps1'), 'if (')
  $invalidStage = ''
  try { $null = Copy-ReleaseUpdate -StageRoot $updStage -PackageRoot $updPkg -ExpectedVersion ([version]'1.4.0') } catch { $invalidStage = $_.Exception.Message }
  Assert-True ($invalidStage -match 'invalid PowerShell') 'invalid staged scripts are rejected before copying'
  Assert-Equal ([IO.File]::ReadAllText((Join-Path $updApp 'DiscordGames.ps1'))) 'new script' 'rejected staged script leaves the installed app untouched'

  Write-Host 'CLI subprocess'
  $hostExe = Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })
  function Invoke-CliProbe([string]$ScriptPath, [string[]]$CliArgs) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $hostExe
    $allArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ScriptPath) + $CliArgs
    $psi.Arguments = (($allArgs | ForEach-Object {
      if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ }
    }) -join ' ')
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $outTask = $p.StandardOutput.ReadToEndAsync()
    $errTask = $p.StandardError.ReadToEndAsync()
    $p.WaitForExit()
    return [pscustomobject]@{ ExitCode = $p.ExitCode; StdOut = $outTask.Result; StdErr = $errTask.Result }
  }

  $cliDir = Join-Path $tmp 'cli-probe'
  New-Item -ItemType Directory -Force -Path $cliDir | Out-Null
  $cliScript = Join-Path $cliDir 'DiscordGames.ps1'
  Copy-Item (Join-Path $repo 'DiscordGames.ps1') $cliScript

  $badCli = Invoke-CliProbe $cliScript @('-BadgeFarm', '-Random')
  $badCliOut = $badCli.StdOut + "`n" + $badCli.StdErr
  Assert-Equal $badCli.ExitCode 2 'conflicting CLI flags exit 2'
  Assert-True ($badCliOut -match 'BadgeFarm') 'conflicting CLI flags explain the conflict'
  Assert-True (-not (Test-Path -LiteralPath (Join-Path $cliDir 'data')) -and -not (Test-Path -LiteralPath (Join-Path $cliDir 'Games'))) 'invalid CLI flags create neither data nor Games'

  $badCount = Invoke-CliProbe $cliScript @('-BadgeCount', '3')
  $badCountOut = $badCount.StdOut + "`n" + $badCount.StdErr
  Assert-Equal $badCount.ExitCode 2 '-BadgeCount without -BadgeFarm exits 2'
  Assert-True ($badCountOut -match 'BadgeFarm') '-BadgeCount error names -BadgeFarm'

  $badDur = Invoke-CliProbe $cliScript @('-BadgeFarm', '-Duration', '14m')
  Assert-Equal $badDur.ExitCode 2 'badge duration below 15m exits 2'
  Assert-True (-not (Test-Path -LiteralPath (Join-Path $cliDir 'data'))) 'badge duration validation runs before the cache or workspace'

  $cliData = Join-Path $cliDir 'data'
  New-Item -ItemType Directory -Force -Path $cliData | Out-Null
  New-Item -ItemType File -Force -Path (Join-Path $cliData 'detectable.v2.json') | Out-Null
  [IO.File]::WriteAllText((Join-Path $cliData 'detectable.v2.json'), '[]')
  $emptyCli = Invoke-CliProbe $cliScript @('-BadgeFarm', '-Duration', '15m')
  $emptyOut = $emptyCli.StdOut + "`n" + $emptyCli.StdErr
  Assert-Equal $emptyCli.ExitCode 1 'empty detectable cache exits 1'
  Assert-True ($emptyOut -match 'empty') 'empty detectable cache explains why nothing ran'
  Assert-True (@(Get-ChildItem -LiteralPath (Join-Path $cliDir 'Games') -Force -ErrorAction SilentlyContinue).Count -eq 0) 'empty detectable cache launches no game stub'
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
