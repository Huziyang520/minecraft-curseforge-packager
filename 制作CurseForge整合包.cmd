@echo off
setlocal enabledelayedexpansion
rem ===================================================================
rem  Double-click launcher for the CurseForge modpack builder.
rem  It finds the single .ps1 next to this file and runs it with pwsh 7.
rem ===================================================================

set "SCRIPT="
for %%F in ("%~dp0*.ps1") do (
  if /i not "%%~nxF"=="push.ps1" if not defined SCRIPT set "SCRIPT=%%~fF"
)

if not defined SCRIPT (
  echo [x] No .ps1 script found next to this .cmd file.
  echo     Keep this .cmd in the same folder as the .ps1 file.
  pause
  exit /b 1
)

where pwsh >nul 2>nul
if errorlevel 1 (
  echo [x] PowerShell 7 ^(pwsh^) was not found on PATH.
  echo     This script requires PowerShell 7.
  echo     Download: https://github.com/PowerShell/PowerShell/releases
  pause
  exit /b 1
)

pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%" %*
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" pause
exit /b %RC%
