@echo off
rem Shows whether auto-start is set up and working (asks for admin to read the Security log).
if not exist "%~dp0Install-AutoStart.ps1" (
  echo Install-AutoStart.ps1 is not next to this file ^(%~dp0^).
  echo Extract the whole zip first ^(right-click it, Extract All^), then run this from the extracted folder.
  pause
  exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-AutoStart.ps1" -Check
if not "%errorlevel%"=="0" pause
