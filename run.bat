@echo off
rem Launches MeetBar using Windows PowerShell (built into Windows).
setlocal
set "POLICY="
for /f "usebackq delims=" %%p in (`powershell -NoProfile -Command "Get-ExecutionPolicy"`) do set "POLICY=%%p"

if /i "%POLICY%"=="Restricted" goto blocked
if /i "%POLICY%"=="AllSigned" goto blocked

start "" powershell -NoProfile -STA -WindowStyle Hidden -File "%~dp0MeetBar.ps1"
exit /b 0

:blocked
echo.
echo PowerShell scripts are not allowed to run on this PC
echo (execution policy: %POLICY%).
echo This is a company security setting - please ask IT whether local
echo scripts can be enabled for you. MeetBar cannot start until then.
echo.
pause
exit /b 1
