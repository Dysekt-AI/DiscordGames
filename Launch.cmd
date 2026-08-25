@echo off
setlocal EnableExtensions
cd /d "%~dp0"

rem Portable launcher: works on double-click without .ps1 file associations.
rem Prefer the bundled PowerShell 7 runtime, then installed PowerShell 7,
rem and finally Windows PowerShell 5.1 for source checkouts.

set "PS_EXE="
if exist "%~dp0runtime\pwsh\pwsh.exe" set "PS_EXE=%~dp0runtime\pwsh\pwsh.exe"
if not defined PS_EXE if exist "%ProgramFiles%\PowerShell\7\pwsh.exe" set "PS_EXE=%ProgramFiles%\PowerShell\7\pwsh.exe"
if not defined PS_EXE if exist "%ProgramFiles%\PowerShell\7-preview\pwsh.exe" set "PS_EXE=%ProgramFiles%\PowerShell\7-preview\pwsh.exe"
if not defined PS_EXE if exist "%ProgramFiles(x86)%\PowerShell\7\pwsh.exe" set "PS_EXE=%ProgramFiles(x86)%\PowerShell\7\pwsh.exe"
if not defined PS_EXE where pwsh >nul 2>&1 && for /f "delims=" %%I in ('where pwsh 2^>nul') do (
  set "PS_EXE=%%I"
  goto :found
)

:found
if not defined PS_EXE set "PS_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"

if not exist "%~dp0DiscordGames.ps1" (
  echo DiscordGames.ps1 not found next to Launch.cmd.
  echo Put Launch.cmd in the same folder as DiscordGames.ps1.
  pause
  exit /b 1
)

if not exist "%PS_EXE%" (
  echo Could not find PowerShell to run Discord Games.
  echo Download the release ZIP, which includes a portable PowerShell runtime,
  echo or install PowerShell 7 with: winget install --id Microsoft.PowerShell
  pause
  exit /b 1
)

rem Prefer a wider default console when the host honors `mode` (classic conhost).
rem Windows Terminal / some hosts ignore this; the script also requests a larger size.
mode con cols=110 lines=35 >nul 2>&1

"%PS_EXE%" -NoProfile -ExecutionPolicy Bypass -NoExit -File "%~dp0DiscordGames.ps1" %*
set "ERR=%ERRORLEVEL%"
if not "%ERR%"=="0" (
  echo.
  echo PowerShell exited with code %ERR%.
  pause
)
exit /b %ERR%
