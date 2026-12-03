@echo off
rem Windows blocks a downloaded .ps1 from running on a double-click, so this runs it with that block lifted for this run only.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0uninstall.ps1" -NoPause %*
pause
