@echo off
rem Puts the files saved in this backup folder back into the MeetBar folder one level up.
setlocal
echo.
echo This restores the older MeetBar saved in this folder.
echo First close MeetBar (right-click its tray icon, Exit).
pause
powershell -NoProfile -Command "Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*MeetBar.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }"
taskkill /F /IM MeetBar.exe >nul 2>&1
timeout /t 2 /nobreak >nul
for %%f in ("%~dp0*.*") do if /i not "%%~nxf"=="restore.bat" copy /Y "%%f" "%~dp0..\" >nul
if exist "%~dp0icons" xcopy /E /I /Y "%~dp0icons" "%~dp0..\icons" >nul
echo.
echo Restored. Start MeetBar again.
pause
