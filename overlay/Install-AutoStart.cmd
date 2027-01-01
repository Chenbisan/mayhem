@echo off
rem One-time setup: start the Mayhem overlay with the League client (asks for admin).
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-AutoStart.ps1" %*
if errorlevel 1 pause
