@echo off
rem Shows whether auto-start is set up and working (asks for admin to read the Security log).
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-AutoStart.ps1" -Check
if errorlevel 1 pause
