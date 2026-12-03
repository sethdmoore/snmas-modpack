@echo off
title Swords 'n Magic and Stuff mods uninstaller
rem Windows blocks a downloaded .ps1 from running on a double-click, so this runs it with that block lifted for this run only.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0snmas-mods\uninstaller.ps1" -NoPause %*
echo.
echo Press any key to close this window.
pause >nul
