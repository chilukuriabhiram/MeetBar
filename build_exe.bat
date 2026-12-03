@echo off
rem One-time step: builds MeetBar.exe from MeetBar.cs using the C# compiler
rem that is part of Windows (.NET Framework). Nothing is downloaded.
setlocal
set "CSC=%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if not exist "%CSC%" set "CSC=%WINDIR%\Microsoft.NET\Framework\v4.0.30319\csc.exe"

if not exist "%CSC%" (
    echo The Windows C# compiler was not found on this PC, so MeetBar.exe
    echo cannot be built here. Use run.bat instead.
    echo.
    pause
    exit /b 1
)

set "ICON="
if exist "%~dp0meetbar.ico" set ICON=/win32icon:"%~dp0meetbar.ico"

if exist "%~dp0MeetBar.exe" del "%~dp0MeetBar.exe"
if exist "%~dp0MeetBar.exe" (
    echo MeetBar.exe is in use. Exit MeetBar first, then run this again.
    pause
    exit /b 1
)
"%CSC%" /nologo /target:winexe %ICON% /out:"%~dp0MeetBar.exe" /r:System.Windows.Forms.dll "%~dp0MeetBar.cs"

echo.
if exist "%~dp0MeetBar.exe" (
    echo Done. Double-click MeetBar.exe to start MeetBar.
) else (
    echo The build did not produce MeetBar.exe - see the messages above.
)
echo.
pause
