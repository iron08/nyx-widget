@echo off
chcp 65001 >nul
title Desinstallation de Nyx
echo.
choice /C ON /M "  Desinstaller Nyx (tes rappels et notes seront supprimes)"
if errorlevel 2 exit /b
powershell -NoProfile -ExecutionPolicy Bypass -Command "Get-CimInstance Win32_Process -Filter \"Name='powershell.exe'\" | Where-Object { $_.CommandLine -like '*Nyx.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }"
del /Q "%APPDATA%\Microsoft\Windows\Start Menu\Programs\Nyx.lnk" 2>nul
del /Q "%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\Nyx.lnk" 2>nul
cd /d "%TEMP%"
rmdir /S /Q "%LOCALAPPDATA%\Nyx"
rmdir /S /Q "%APPDATA%\Nyx" 2>nul
echo.
echo   Nyx a ete desinstalle. A bientot !
pause
