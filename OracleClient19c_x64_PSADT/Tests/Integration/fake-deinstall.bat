@echo off
rem Stand-in for <ORACLE_HOME>\deinstall\deinstall.bat, used only by the integration tests.
rem   -silent -checkonly -o <dir>   writes <dir>\deinstall_OraClient19Home1.rsp
rem   -silent -paramfile <rsp>      removes the registry key and bin folder; like the real tool it
rem                                 leaves the home folder, PATH entry and Start menu folder behind,
rem                                 so the package's own cleanup is tested as well.
setlocal EnableExtensions
set "LOGDIR=C:\FakeOracleTest"
if not exist "%LOGDIR%" mkdir "%LOGDIR%"
echo %DATE% %TIME% %*>> "%LOGDIR%\deinstall-calls.log"

for %%I in ("%~dp0..") do set "HOME_DIR=%%~fI"
set "SILENT="
set "CHECKONLY="
set "OUTDIR="
set "PARAMFILE="

:parse
if "%~1"=="" goto parsed
if /I "%~1"=="-silent" set "SILENT=1"
if /I "%~1"=="-checkonly" set "CHECKONLY=1"
if /I "%~1"=="-o" (
    set "OUTDIR=%~2"
    shift
)
if /I "%~1"=="-paramfile" (
    set "PARAMFILE=%~2"
    shift
)
shift
goto parse
:parsed

if not defined SILENT (
    echo deinstall: interactive mode is not supported by the fake>> "%LOGDIR%\deinstall-calls.log"
    exit /b 99
)

if defined CHECKONLY (
    if not defined OUTDIR exit /b 98
    > "%OUTDIR%\deinstall_OraClient19Home1.rsp" echo ORACLE_HOME=%HOME_DIR%
    exit /b 0
)

if defined PARAMFILE (
    if not exist "%PARAMFILE%" exit /b 97
)

reg delete "HKLM\SOFTWARE\ORACLE\KEY_OraClient19Home1" /f /reg:64 >nul 2>&1
if exist "%HOME_DIR%\bin" rd /s /q "%HOME_DIR%\bin"
if not exist "%ProgramFiles%\Oracle\Inventory\logs" mkdir "%ProgramFiles%\Oracle\Inventory\logs"
echo Fake deinstall of %HOME_DIR%> "%ProgramFiles%\Oracle\Inventory\logs\deinstall_fake.log"
exit /b 0
