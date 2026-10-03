[CmdletBinding()]
param(
  [string]$Version = '7.6.3',
  [ValidateSet('x64', 'arm64')][string]$Architecture = 'x64',
  [string]$OutputDirectory = '',
  [switch]$Force
)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($OutputDirectory)) {
  $OutputDirectory = Join-Path $repoRoot 'release'
}

$assetArchitecture = "win-$Architecture"
$assetName = "PowerShell-$Version-$assetArchitecture.zip"
$downloadUri = "https://github.com/PowerShell/PowerShell/releases/download/v$Version/$assetName"
$outputName = "DiscordGames-$Version-$assetArchitecture.zip"
$outputPath = Join-Path $OutputDirectory $outputName
$stage = Join-Path ([IO.Path]::GetTempPath()) ("DiscordGames-release-{0}" -f ([guid]::NewGuid().ToString('N')))
$runtimeZip = Join-Path $stage $assetName
$packageRoot = Join-Path $stage 'package'
$appRoot = Join-Path $packageRoot 'app'

try {
  if (-not (Test-Path -LiteralPath $OutputDirectory)) {
    New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
  }
  if ((Test-Path -LiteralPath $outputPath) -and -not $Force) {
    throw "Release already exists: $outputPath. Use -Force to replace it."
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

  foreach ($file in @('DiscordGames.ps1', 'HOW_IT_WORKS.md')) {
    Copy-Item -LiteralPath (Join-Path $repoRoot $file) -Destination (Join-Path $appRoot $file)
  }
  Copy-Item -LiteralPath (Join-Path $repoRoot 'Start Discord Games.cmd') -Destination $packageRoot
  Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Release-README.md') -Destination (Join-Path $packageRoot 'README.md')

  if (Test-Path -LiteralPath $outputPath) {
    Remove-Item -LiteralPath $outputPath -Force
  }
  Compress-Archive -Path (Join-Path $packageRoot '*') -DestinationPath $outputPath -CompressionLevel Optimal
  Write-Host "Created: $outputPath" -ForegroundColor Green
}
finally {
  if (Test-Path -LiteralPath $stage) {
    Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
  }
}
