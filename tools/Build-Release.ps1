[CmdletBinding()]
param(
  [string]$AppVersion = '',
  [string]$PowerShellVersion = '7.6.3',
  [ValidateSet('x64', 'arm64')][string]$Architecture = 'x64',
  [string]$OutputDirectory = '',
  [switch]$Force
)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($OutputDirectory)) {
  $OutputDirectory = Join-Path $repoRoot 'release'
}
if ([string]::IsNullOrWhiteSpace($AppVersion)) {
  $versionFile = Join-Path $repoRoot 'VERSION'
  if (-not (Test-Path -LiteralPath $versionFile -PathType Leaf)) {
    throw "VERSION file not found: $versionFile"
  }
  $AppVersion = ([IO.File]::ReadAllText($versionFile)).Trim()
}
if ($AppVersion -notmatch '^\d+\.\d+\.\d+$') {
  throw "AppVersion must be MAJOR.MINOR.PATCH: $AppVersion"
}
if ($PowerShellVersion -notmatch '^\d+\.\d+\.\d+$') {
  throw "PowerShellVersion must be MAJOR.MINOR.PATCH: $PowerShellVersion"
}

$assetArchitecture = "win-$Architecture"
$assetName = "PowerShell-$PowerShellVersion-$assetArchitecture.zip"
$downloadUri = "https://github.com/PowerShell/PowerShell/releases/download/v$PowerShellVersion/$assetName"
$outputName = "DiscordGames-$AppVersion-$assetArchitecture.zip"
$updateOutputName = "DiscordGames-$AppVersion-update-$assetArchitecture.zip"
$outputPath = Join-Path $OutputDirectory $outputName
$updateOutputPath = Join-Path $OutputDirectory $updateOutputName
$stage = Join-Path ([IO.Path]::GetTempPath()) ("DiscordGames-release-{0}" -f ([guid]::NewGuid().ToString('N')))
$runtimeZip = Join-Path $stage $assetName
$packageRoot = Join-Path $stage 'package'
$appRoot = Join-Path $packageRoot 'app'
$updateRoot = Join-Path $stage 'update'
$updateAppRoot = Join-Path $updateRoot 'app'

try {
  if (-not (Test-Path -LiteralPath $OutputDirectory)) {
    New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
  }
  foreach ($path in @($outputPath, $updateOutputPath)) {
    if ((Test-Path -LiteralPath $path) -and -not $Force) {
      throw "Release already exists: $path. Use -Force to replace it."
    }
  }

  New-Item -ItemType Directory -Force -Path $stage | Out-Null
  Write-Host "Downloading $assetName..." -ForegroundColor Cyan
  Invoke-WebRequest -Uri $downloadUri -OutFile $runtimeZip -UseBasicParsing

  $runtimeRoot = Join-Path $appRoot 'runtime\pwsh'
  New-Item -ItemType Directory -Force -Path $runtimeRoot | Out-Null
  Expand-Archive -LiteralPath $runtimeZip -DestinationPath $runtimeRoot -Force
  if (-not (Test-Path -LiteralPath (Join-Path $runtimeRoot 'pwsh.exe'))) {
    throw "PowerShell archive did not contain pwsh.exe: $downloadUri"
  }

  $managedFiles = @('DiscordGames.ps1', 'HOW_IT_WORKS.md')
  foreach ($file in $managedFiles) {
    Copy-Item -LiteralPath (Join-Path $repoRoot $file) -Destination (Join-Path $appRoot $file)
  }
  Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'AutoUpdate.ps1') -Destination (Join-Path $appRoot 'AutoUpdate.ps1')
  Copy-Item -LiteralPath (Join-Path $repoRoot 'VERSION') -Destination (Join-Path $appRoot 'VERSION')
  Copy-Item -LiteralPath (Join-Path $repoRoot 'Start Discord Games.cmd') -Destination $packageRoot
  # Extracting over a v1.2.0-or-older folder replaces its Launch.cmd with this forwarder.
  Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Launch.cmd') -Destination (Join-Path $packageRoot 'Launch.cmd')
  Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Release-README.md') -Destination (Join-Path $packageRoot 'README.md')

  New-Item -ItemType Directory -Force -Path $updateAppRoot | Out-Null
  Copy-Item -LiteralPath (Join-Path $packageRoot 'README.md') -Destination (Join-Path $updateRoot 'README.md')
  foreach ($file in @('DiscordGames.ps1', 'HOW_IT_WORKS.md', 'AutoUpdate.ps1', 'VERSION')) {
    Copy-Item -LiteralPath (Join-Path $appRoot $file) -Destination (Join-Path $updateAppRoot $file)
  }

  foreach ($path in @($outputPath, $updateOutputPath)) {
    if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }
  }
  Compress-Archive -Path (Join-Path $packageRoot '*') -DestinationPath $outputPath -CompressionLevel Optimal
  Compress-Archive -Path (Join-Path $updateRoot '*') -DestinationPath $updateOutputPath -CompressionLevel Optimal
  Write-Host "Created: $outputPath" -ForegroundColor Green
  Write-Host "Created: $updateOutputPath" -ForegroundColor Green
}
finally {
  if (Test-Path -LiteralPath $stage) {
    Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
  }
}
