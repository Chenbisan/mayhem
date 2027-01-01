@echo off
rem Starts the Mayhem augment overlay (tray icon). Press F8 on the augment screen.
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0MayhemOverlay.ps1" %*
