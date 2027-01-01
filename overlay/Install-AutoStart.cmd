@echo off
rem One-time setup: start the Mayhem overlay with the League client (asks for admin).
if not exist "%~dp0Install-AutoStart.ps1" (
  echo Install-AutoStart.ps1 is not next to this file ^(%~dp0^).
  echo Extract the whole zip first ^(right-click it, Extract All^), then run this from the extracted folder.
  pause
  exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-AutoStart.ps1"
if not "%errorlevel%"=="0" pause
