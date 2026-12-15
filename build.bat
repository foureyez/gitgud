@echo off
rem Usage: build.bat [release] [extra odin flags...]
setlocal

if "%ODIN%"=="" set ODIN=odin
set ROOT=%~dp0
set OUT_DIR=%ROOT%build
set OUT=%OUT_DIR%\gitgud.exe

set MODE=debug
set MODE_FLAGS=-debug
if /i "%~1"=="release" (
    set MODE=release
    set MODE_FLAGS=-o:speed
    shift
)

rem Collect the remaining arguments (%* ignores shift).
set ARGS=
:collect
if "%~1"=="" goto build
set ARGS=%ARGS% %1
shift
goto collect

:build
if not exist "%OUT_DIR%" mkdir "%OUT_DIR%"

"%ODIN%" build "%ROOT%src" -out:"%OUT%" -vet %MODE_FLAGS% %ARGS%
if errorlevel 1 exit /b %errorlevel%

echo Built (%MODE%) -^> %OUT%
