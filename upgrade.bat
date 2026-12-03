@echo off
rem Upgrades an existing MeetBar folder to the version in THIS folder, keeping your settings.
rem The old files are backed up first, inside the old folder, so you can go back:
rem run restore.bat from the backup folder.
setlocal EnableDelayedExpansion
set "NEW=%~dp0"
set "NEWNS=%NEW:~0,-1%"
echo.
echo MeetBar upgrade
echo ---------------
echo Type the full path of the MeetBar folder you want to upgrade
echo (the one that holds your meetbar_settings.json), then press Enter.
set "OLD="
set /p "OLD=Folder: "
if "!OLD!"=="" ( echo No folder given. & pause & exit /b 1 )
if "!OLD:~-1!"=="\" set "OLD=!OLD:~0,-1!"
if not exist "!OLD!\MeetBar.ps1" ( echo That folder has no MeetBar.ps1. & pause & exit /b 1 )

echo.
echo Stopping MeetBar if it is running...
powershell -NoProfile -Command "Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*MeetBar.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }"
taskkill /F /IM MeetBar.exe >nul 2>&1
timeout /t 2 /nobreak >nul

if /i "!OLD!"=="!NEWNS!" (
    echo This is the same folder, so there is nothing to copy. Rebuilding the exe only.
    call "!OLD!\build_exe.bat"
    exit /b 0
)

set "OLDVER=unknown"
for /f "tokens=2 delims='" %%v in ('findstr /b /c:"$AppVersion" "!OLD!\MeetBar.ps1"') do set "OLDVER=%%v"
set "BK=!OLD!\backup-!OLDVER!"
if exist "!BK!" set "BK=!BK!-%RANDOM%"
mkdir "!BK!"
echo Backing up version !OLDVER! to !BK!
for %%f in (MeetBar.ps1 MeetBar.cs MeetBar.exe build_exe.bat choose_icon.bat run.bat reset_position.bat diagnose.bat diagnose.ps1 upgrade.bat restore_backup.bat meetbar.ico texts.ini README.md DEVELOPER.md CHANGELOG.md ROADMAP.md LICENSE meetbar_settings.json) do (
    if exist "!OLD!\%%f" copy /Y "!OLD!\%%f" "!BK!\" >nul
)
if exist "!OLD!\icons" xcopy /E /I /Y "!OLD!\icons" "!BK!\icons" >nul
if exist "!NEW!restore_backup.bat" copy /Y "!NEW!restore_backup.bat" "!BK!\restore.bat" >nul

echo Copying the new version...
for %%f in (MeetBar.ps1 MeetBar.cs build_exe.bat run.bat reset_position.bat diagnose.bat diagnose.ps1 upgrade.bat restore_backup.bat README.md DEVELOPER.md CHANGELOG.md ROADMAP.md LICENSE .gitignore) do (
    if exist "!NEW!%%f" copy /Y "!NEW!%%f" "!OLD!\" >nul
)
if not exist "!OLD!\meetbar.ico" copy /Y "!NEW!meetbar.ico" "!OLD!\" >nul
rem texts.ini is yours to edit: only copied when the old folder has none.
if not exist "!OLD!\texts.ini" copy /Y "!NEW!texts.ini" "!OLD!\" >nul

echo.
echo Your settings (meetbar_settings.json) and your chosen icon and texts.ini were kept.
echo Rebuilding MeetBar.exe...
call "!OLD!\build_exe.bat"
echo.
echo Done. To go back to the old version, run restore.bat inside:
echo   !BK!
pause
