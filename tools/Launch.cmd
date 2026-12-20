@echo off
rem Compatibility launcher for folders upgraded from v1.2.0 or older, whose
rem shortcuts still point at Launch.cmd. Release packages ship it at the root.
if not exist "%~dp0Start Discord Games.cmd" (
  echo Start Discord Games.cmd is missing.
  echo Extract the entire release ZIP into this folder, then run Start Discord Games.cmd.
  pause
  exit /b 1
)
call "%~dp0Start Discord Games.cmd" %*
exit /b %ERRORLEVEL%
