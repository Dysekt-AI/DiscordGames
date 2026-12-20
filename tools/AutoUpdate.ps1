<#
.SYNOPSIS
  Checks GitHub Releases and updates a portable Discord Games install before launch.

.DESCRIPTION
  Run by Start Discord Games.cmd with Windows PowerShell before the bundled pwsh app
  starts, so no application runtime files are locked. Updates are applied only inside
  the extracted release folder; user quests, state, games and the bundled runtime stay
  untouched. A network/update failure exits 0 so the currently installed version still
  launches normally.
#>
[CmdletBinding()]
param(
  [string]$AppRoot = '',
  [string]$Repository = 'Dysekt-AI/DiscordGames',
  [string]$Architecture = '',
  [string]$ReleaseApiUri = '',
  [switch]$Quiet
)

$ErrorActionPreference = 'Stop'

function ConvertTo-AppVersion {
  param([string]$Text)
  if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
  $match = [regex]::Match($Text.Trim(), '^[vV]?(\d+)\.(\d+)(?:\.(\d+))?(?:[-+].*)?$')
  if (-not $match.Success) { return $null }
  try {
    $major = [int]$match.Groups[1].Value
    $minor = [int]$match.Groups[2].Value
    $build = 0
    if ($match.Groups[3].Success) { $build = [int]$match.Groups[3].Value }
    return [version]::Parse(('{0}.{1}.{2}' -f $major, $minor, $build))
  } catch {
    return $null
  }
}

function Get-InstalledAppVersion {
  param([Parameter(Mandatory)][string]$AppRoot)
  $versionFile = Join-Path $AppRoot 'VERSION'
  if (-not (Test-Path -LiteralPath $versionFile -PathType Leaf)) { return $null }
  try { return (ConvertTo-AppVersion -Text ([IO.File]::ReadAllText($versionFile))) } catch { return $null }
}

function Resolve-UpdateArchitecture {
  param([string]$Architecture = '')
  if (-not [string]::IsNullOrWhiteSpace($Architecture)) {
    $value = $Architecture.Trim().ToLowerInvariant()
    if ($value -eq 'x64' -or $value -eq 'amd64') { return 'x64' }
    if ($value -eq 'arm64') { return 'arm64' }
    throw "Unsupported architecture: $Architecture"
  }
  if (([string]$env:PROCESSOR_ARCHITECTURE) -match 'ARM64') { return 'arm64' }
  return 'x64'
}

function Test-GitHubReleaseAssetUrl {
  param(
    [string]$Url,
    [string]$Repository = 'Dysekt-AI/DiscordGames'
  )
  if ([string]::IsNullOrWhiteSpace($Url)) { return $false }
  $uri = $null
  if (-not [Uri]::TryCreate($Url, [UriKind]::Absolute, [ref]$uri)) { return $false }
  if ($uri.Scheme -ne 'https' -or $uri.Host -ne 'github.com') { return $false }
  $prefix = '/' + $Repository.Trim('/') + '/releases/download/'
  return $uri.AbsolutePath.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)
}

function Get-LatestReleaseInfo {
  param(
    [string]$Repository = 'Dysekt-AI/DiscordGames',
    [string]$ReleaseApiUri = ''
  )
  if ([string]::IsNullOrWhiteSpace($ReleaseApiUri)) {
    $ReleaseApiUri = 'https://api.github.com/repos/{0}/releases/latest' -f $Repository
  }
  $uri = $null
  if (-not [Uri]::TryCreate($ReleaseApiUri, [UriKind]::Absolute, [ref]$uri) -or $uri.Scheme -ne 'https') {
    throw 'Release API URL must be HTTPS.'
  }
  try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  } catch {}
  return (Invoke-RestMethod -Uri $ReleaseApiUri -Headers @{
    'User-Agent' = 'DiscordGames-AutoUpdate'
    'Accept' = 'application/vnd.github+json'
  } -TimeoutSec 5)
}

function Select-ReleaseUpdateAsset {
  param(
    [Parameter(Mandatory)]$Release,
    [string]$Architecture = 'x64',
    [string]$Repository = 'Dysekt-AI/DiscordGames'
  )
  $arch = Resolve-UpdateArchitecture -Architecture $Architecture
  $assets = @($Release.assets | Where-Object { $null -ne $_ -and -not [string]::IsNullOrWhiteSpace([string]$_.name) })
  $usable = @($assets | Where-Object { Test-GitHubReleaseAssetUrl -Url ([string]$_.browser_download_url) -Repository $Repository })
  $updatePattern = '^DiscordGames-.+-update-win-' + [regex]::Escape($arch) + '\.zip$'
  $fullPattern = '^DiscordGames-.+-win-' + [regex]::Escape($arch) + '\.zip$'
  $update = @($usable | Where-Object { [string]$_.name -match $updatePattern } | Select-Object -First 1)
  if ($update.Count -gt 0) { return $update[0] }
  $full = @($usable | Where-Object {
    [string]$_.name -notmatch '-update-' -and [string]$_.name -match $fullPattern
  } | Select-Object -First 1)
  if ($full.Count -gt 0) { return $full[0] }
  return $null
}

function Test-ArchiveHasSafePaths {
  param([Parameter(Mandatory)][string]$ArchivePath)
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $zip = [IO.Compression.ZipFile]::OpenRead($ArchivePath)
  try {
    foreach ($entry in $zip.Entries) {
      $name = ([string]$entry.FullName) -replace '\\', '/'
      if ([string]::IsNullOrEmpty($name)) { continue }
      if ($name.StartsWith('/') -or $name -match '^[A-Za-z]:' -or $name -match '(^|/)\.\.(/|$)' -or $name -match '[:\x00-\x1F]') {
        return $false
      }
    }
    return $true
  } finally {
    $zip.Dispose()
  }
}

function Test-FileSha256 {
  param(
    [Parameter(Mandatory)][string]$Path,
    [string]$Digest = ''
  )
  if ([string]::IsNullOrWhiteSpace($Digest)) { return $true }
  $match = [regex]::Match($Digest.Trim(), '^sha256:([0-9a-fA-F]{64})$')
  if (-not $match.Success) { throw "Unsupported release asset digest: $Digest" }
  $sha = [System.Security.Cryptography.SHA256]::Create()
  $stream = [System.IO.File]::OpenRead($Path)
  try {
    $hashBytes = $sha.ComputeHash($stream)
    $actual = ([BitConverter]::ToString($hashBytes) -replace '-', '').ToLowerInvariant()
  } finally {
    $stream.Dispose()
    $sha.Dispose()
  }
  return ($actual -eq $match.Groups[1].Value.ToLowerInvariant())
}

function Test-PowerShellFileParses {
  param([Parameter(Mandatory)][string]$Path)
  $tokens = $null
  $errors = $null
  $null = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
  return (@($errors).Count -eq 0)
}

function Copy-ReleaseUpdate {
  param(
    [Parameter(Mandatory)][string]$StageRoot,
    [Parameter(Mandatory)][string]$PackageRoot,
    [Parameter(Mandatory)][version]$ExpectedVersion
  )
  $stageApp = Join-Path $StageRoot 'app'
  $destApp = Join-Path $PackageRoot 'app'
  foreach ($requiredName in @('DiscordGames.ps1', 'AutoUpdate.ps1')) {
    if (-not (Test-Path -LiteralPath (Join-Path $stageApp $requiredName) -PathType Leaf)) {
      throw "Update archive is missing app\$requiredName."
    }
  }
  if (-not (Test-Path -LiteralPath $destApp -PathType Container)) {
    throw "App folder not found: $destApp"
  }
  $stageVersion = Get-InstalledAppVersion -AppRoot $stageApp
  if ($null -eq $stageVersion) { throw 'Update archive is missing a valid app\VERSION.' }
  if ($stageVersion -ne $ExpectedVersion) {
    throw ("Update archive version {0} does not match release {1}." -f $stageVersion, $ExpectedVersion)
  }
  foreach ($scriptName in @('DiscordGames.ps1', 'AutoUpdate.ps1')) {
    $scriptPath = Join-Path $stageApp $scriptName
    if (-not (Test-PowerShellFileParses -Path $scriptPath)) {
      throw "Update archive contains invalid PowerShell: app\$scriptName."
    }
  }

  $readme = Join-Path $StageRoot 'README.md'
  if (Test-Path -LiteralPath $readme -PathType Leaf) {
    Copy-Item -LiteralPath $readme -Destination (Join-Path $PackageRoot 'README.md') -Force
  }

  $prefix = $stageApp.TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
  $files = @(Get-ChildItem -LiteralPath $stageApp -Recurse -Force | Where-Object { -not $_.PSIsContainer })
  # Copy VERSION last so a partial failure leaves the old version marker and retries next launch.
  $versionPath = Join-Path $stageApp 'VERSION'
  $ordered = @($files | Sort-Object @{ Expression = {
    if ($_.FullName -ieq $versionPath) { 1 } else { 0 }
  } })
  foreach ($file in $ordered) {
    $full = $file.FullName
    if (-not $full.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { continue }
    $relative = $full.Substring($prefix.Length)
    $parts = @($relative -split '[\\/]')
    if ($parts.Count -eq 0) { continue }
    # Never replace user data or the installed portable runtime.
    if (@('data', 'Games', 'runtime') -contains $parts[0]) { continue }
    if ($relative -match '(^|\\)Your_Quests\.json(\..*)?$' -or
        $relative -match '(^|\\)quests\.json$' -or
        $relative -match '\.json\.bak$') { continue }
    $destination = Join-Path $destApp $relative
    $destinationDir = Split-Path -Parent $destination
    if (-not (Test-Path -LiteralPath $destinationDir -PathType Container)) {
      New-Item -ItemType Directory -Force -Path $destinationDir | Out-Null
    }
    Copy-Item -LiteralPath $full -Destination $destination -Force
  }

  $written = Get-InstalledAppVersion -AppRoot $destApp
  if ($null -eq $written -or $written -ne $ExpectedVersion) {
    throw 'Update did not install the expected version.'
  }
  return $written
}

function Invoke-DiscordGamesUpdate {
  param(
    [Parameter(Mandatory)][string]$AppRoot,
    [string]$Repository = 'Dysekt-AI/DiscordGames',
    [string]$Architecture = '',
    [string]$ReleaseApiUri = '',
    [object]$Release = $null,
    [scriptblock]$DownloadAction = $null,
    [switch]$Quiet
  )
  $current = Get-InstalledAppVersion -AppRoot $AppRoot
  if ($null -eq $current) {
    return [pscustomobject]@{ Status = 'skipped'; Reason = 'Installed VERSION not found'; From = ''; To = '' }
  }
  $arch = Resolve-UpdateArchitecture -Architecture $Architecture
  if ($null -eq $Release) {
    try {
      $Release = Get-LatestReleaseInfo -Repository $Repository -ReleaseApiUri $ReleaseApiUri
    } catch {
      return [pscustomobject]@{ Status = 'offline'; Reason = "$($_.Exception.Message)"; From = $current.ToString(); To = '' }
    }
  }
  $latest = ConvertTo-AppVersion -Text ([string]$Release.tag_name)
  if ($null -eq $latest) {
    return [pscustomobject]@{ Status = 'failed'; Error = 'Latest release has no valid version tag.'; From = $current.ToString(); To = '' }
  }
  if ($latest -le $current) {
    return [pscustomobject]@{ Status = 'current'; From = $current.ToString(); To = $latest.ToString() }
  }
  $asset = Select-ReleaseUpdateAsset -Release $Release -Architecture $arch -Repository $Repository
  if ($null -eq $asset) {
    return [pscustomobject]@{
      Status = 'failed'
      Error = ("Release {0} has no compatible win-{1} ZIP asset." -f $latest, $arch)
      From = $current.ToString()
      To = $latest.ToString()
    }
  }

  $temp = Join-Path ([IO.Path]::GetTempPath()) ('DiscordGames-update-' + [guid]::NewGuid().ToString('N'))
  try {
    New-Item -ItemType Directory -Force -Path $temp | Out-Null
    $zipPath = Join-Path $temp 'update.zip'
    if (-not $Quiet) {
      Write-Host ("  Updating Discord Games {0} -> {1}..." -f $current, $latest) -ForegroundColor Cyan
    }
    # Unique query avoids Windows PowerShell/WinINet serving a stale cached asset.
    $downloadUrl = [string]$asset.browser_download_url
    $separator = if ($downloadUrl.Contains('?')) { '&' } else { '?' }
    $downloadUrl = $downloadUrl + $separator + 'dgcb=' + [guid]::NewGuid().ToString('N')
    if ($null -ne $DownloadAction) {
      & $DownloadAction $downloadUrl $zipPath
    } else {
      $oldProgress = $ProgressPreference
      try {
        $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest -Uri $downloadUrl -OutFile $zipPath -UseBasicParsing -TimeoutSec 300
      } finally {
        $ProgressPreference = $oldProgress
      }
    }
    if (-not (Test-Path -LiteralPath $zipPath -PathType Leaf) -or (Get-Item -LiteralPath $zipPath).Length -le 0) {
      throw 'Downloaded release archive is missing or empty.'
    }
    if (-not (Test-FileSha256 -Path $zipPath -Digest ([string]$asset.digest))) {
      throw 'Downloaded release archive failed SHA-256 verification.'
    }
    if (-not (Test-ArchiveHasSafePaths -ArchivePath $zipPath)) {
      throw 'Release archive contains an unsafe path.'
    }
    $stage = Join-Path $temp 'stage'
    Expand-Archive -LiteralPath $zipPath -DestinationPath $stage -Force
    $installed = Copy-ReleaseUpdate -StageRoot $stage -PackageRoot (Split-Path -Parent $AppRoot) -ExpectedVersion $latest
    return [pscustomobject]@{
      Status = 'updated'
      From = $current.ToString()
      To = $installed.ToString()
      Asset = [string]$asset.name
    }
  } catch {
    return [pscustomobject]@{
      Status = 'failed'
      Error = "$($_.Exception.Message)"
      From = $current.ToString()
      To = $latest.ToString()
    }
  } finally {
    if (Test-Path -LiteralPath $temp) {
      Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
    }
  }
}

if ($MyInvocation.InvocationName -eq '.') { return }

try {
  $root = $AppRoot
  if ([string]::IsNullOrWhiteSpace($root)) {
    if (-not [string]::IsNullOrWhiteSpace($PSScriptRoot)) { $root = $PSScriptRoot }
    elseif ($MyInvocation.MyCommand.Path) { $root = Split-Path -Parent $MyInvocation.MyCommand.Path }
  }
  if (-not [string]::IsNullOrWhiteSpace($root)) {
    $root = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($root)
    $result = Invoke-DiscordGamesUpdate -AppRoot $root -Repository $Repository -Architecture $Architecture -ReleaseApiUri $ReleaseApiUri -Quiet:$Quiet
    if (-not $Quiet) {
      if ($result.Status -eq 'updated') {
        Write-Host ("  Updated Discord Games to v{0}." -f $result.To) -ForegroundColor Green
      } elseif ($result.Status -eq 'failed') {
        if ($result.To) {
          Write-Host ("  Update to v{0} skipped: {1}" -f $result.To, $result.Error) -ForegroundColor Yellow
        } else {
          Write-Host ("  Update check skipped: {0}" -f $result.Error) -ForegroundColor DarkGray
        }
      }
    }
  }
} catch {
  if (-not $Quiet) {
    Write-Host ("  Update check skipped: {0}" -f $_.Exception.Message) -ForegroundColor DarkGray
  }
}
exit 0
