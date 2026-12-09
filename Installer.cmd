@echo off
chcp 65001 >nul
title Installation de Nyx
echo.
echo   ======================================
echo     Installation de Nyx
echo   ======================================
echo.
set "DEST=%LOCALAPPDATA%\Nyx"
if not exist "%DEST%" mkdir "%DEST%"

rem Copie les fichiers de Nyx (sans ecraser tes donnees ni ton theme s'ils existent deja)
for %%F in (Nyx.ps1 Nyx.vbs Nyx-debug.cmd intents.txt Desinstaller.cmd) do copy /Y "%~dp0%%F" "%DEST%\" >nul
if not exist "%DEST%\theme.txt" copy /Y "%~dp0theme.txt" "%DEST%\" >nul

rem Debloque les fichiers telecharges depuis Internet
powershell -NoProfile -ExecutionPolicy Bypass -Command "Get-ChildItem -LiteralPath '%DEST%' | Unblock-File"

rem Raccourci dans le menu Demarrer
powershell -NoProfile -ExecutionPolicy Bypass -Command "$s=(New-Object -ComObject WScript.Shell).CreateShortcut([Environment]::GetFolderPath('Programs')+'\Nyx.lnk'); $s.TargetPath='wscript.exe'; $s.Arguments='\"%DEST%\Nyx.vbs\"'; $s.WorkingDirectory='%DEST%'; $s.Description='Nyx - petit compagnon'; $s.Save()"

echo   Nyx est installe dans : %DEST%
echo.
choice /C ON /M "  Lancer Nyx au demarrage de Windows"
if errorlevel 2 goto launch
powershell -NoProfile -ExecutionPolicy Bypass -Command "$s=(New-Object -ComObject WScript.Shell).CreateShortcut([Environment]::GetFolderPath('Startup')+'\Nyx.lnk'); $s.TargetPath='wscript.exe'; $s.Arguments='\"%DEST%\Nyx.vbs\"'; $s.WorkingDirectory='%DEST%'; $s.Save()"

:launch
echo.
echo   Lancement de Nyx... il apparait en haut de l'ecran.
echo   Clique dessus (ou Ctrl+Alt+N) et tape "aide".
start "" wscript.exe "%DEST%\Nyx.vbs"
echo.
pause
