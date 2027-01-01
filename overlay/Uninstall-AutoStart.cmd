@echo off
rem Undo Install-AutoStart (asks for admin).
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-AutoStart.ps1" -Uninstall
if errorlevel 1 pause
