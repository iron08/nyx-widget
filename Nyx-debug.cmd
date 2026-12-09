@echo off
rem Lance Nyx avec une fenetre visible pour voir les erreurs
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Nyx.ps1"
pause
