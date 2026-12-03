@echo off
rem Emergency reset: use this if the bar is invisible, off-screen or in the wrong place.
rem Stops MeetBar, forgets its saved position, and starts it again docked above
rem the taskbar on the main monitor. Your other settings are kept.
setlocal
echo Stopping MeetBar...
powershell -NoProfile -Command "Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*MeetBar.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }"
taskkill /F /IM MeetBar.exe >nul 2>&1
timeout /t 2 /nobreak >nul

set "F=%~dp0meetbar_settings.json"
if exist "%F%" powershell -NoProfile -Command "$f='%F%'; $o=Get-Content $f -Raw | ConvertFrom-Json; $o.LeftPx=-1; $o.TopPx=-1; $o.Docked=$true; $o.DockEdge='bottom'; $o | ConvertTo-Json | Set-Content -Path $f -Encoding ASCII"
echo Position reset.

if exist "%~dp0MeetBar.exe" ( start "" "%~dp0MeetBar.exe" ) else ( call "%~dp0run.bat" )
