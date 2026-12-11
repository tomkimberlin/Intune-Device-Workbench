@echo off
if not "%~1"=="" (
    echo For options such as -DemoMode, run pwsh.exe -NoProfile -STA -File ".\IntuneDeviceWorkbench.ps1" with the desired options. 1>&2
    exit /b 2
)
rem Compatibility entry point for existing shortcuts and command lines.
call "%~dp0Launch-IntuneDeviceWorkbench.cmd"
exit /b %errorlevel%
