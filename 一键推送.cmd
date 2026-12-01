@echo off
setlocal

where pwsh >nul 2>nul
if errorlevel 1 (
  echo [x] PowerShell 7 ^(pwsh^) was not found on PATH.
  echo     Download: https://github.com/PowerShell/PowerShell/releases
  pause
  exit /b 1
)

pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0push.ps1" %*
set "RC=%ERRORLEVEL%"
echo.
pause
exit /b %RC%
