@echo off
rem Collects monitor and taskbar details into meetbar_diagnostics.txt
powershell -NoProfile -File "%~dp0diagnose.ps1"
echo.
echo Saved to meetbar_diagnostics.txt - please send that file.
pause
