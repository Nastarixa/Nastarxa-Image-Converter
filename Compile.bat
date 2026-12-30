@echo off
setlocal
set "SCRIPT_DIR=%~dp0"
set "SCRIPT=%SCRIPT_DIR%Nastarxa Image Converter.ahk"
set "ICO=%SCRIPT_DIR%Image-Convert.ico"
set "OUT=%SCRIPT_DIR%Nastarxa Image Converter.exe"

set "AHK2EXE=%ProgramFiles%\AutoHotkey\Compiler\Ahk2Exe.exe"
if not exist "%AHK2EXE%" set "AHK2EXE=C:\Program Files\AutoHotkey\Compiler\Ahk2Exe.exe"
if not exist "%AHK2EXE%" (
    echo Ahk2Exe.exe was not found. Install AutoHotkey v2 and run this again.
    pause
    exit /b 1
)

set "BASE=%ProgramFiles%\AutoHotkey\v2\AutoHotkey64.exe"
if not exist "%BASE%" set "BASE=C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe"

echo Compiling with icon: "%ICO%"
if exist "%BASE%" (
    "%AHK2EXE%" /in "%SCRIPT%" /out "%OUT%" /icon "%ICO%" /base "%BASE%" /silent
) else (
    "%AHK2EXE%" /in "%SCRIPT%" /out "%OUT%" /icon "%ICO%" /silent
)

if errorlevel 1 (
    echo Build failed.
    pause
    exit /b 1
)
echo Build succeeded: "%OUT%"
endlocal
