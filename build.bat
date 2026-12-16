@echo off
rem Usage: build.bat [debug|release|profile|bench] [extra odin flags...]
rem   debug (default), release (-o:speed), profile (+ Spall trace -> build\gitgud.spall),
rem   bench (builds and runs build\bench.exe, the headless frame benchmark)
setlocal

if "%ODIN%"=="" set ODIN=odin
set ROOT=%~dp0
set OUT_DIR=%ROOT%build
set PKG=%ROOT%src
set NAME=gitgud

set MODE=debug
if /i "%~1"=="debug"   set MODE=debug& shift
if /i "%~1"=="release" set MODE=release& shift
if /i "%~1"=="profile" set MODE=profile& shift
if /i "%~1"=="bench"   set MODE=bench& shift

if "%MODE%"=="debug"   set FLAGS=-debug
if "%MODE%"=="release" set FLAGS=-o:speed
if "%MODE%"=="profile" set FLAGS=-o:speed -debug -define:PROFILE=true -define:PROFILE_FILE="%OUT_DIR%\gitgud.spall"
if "%MODE%"=="bench" (
    set FLAGS=-o:speed -debug -define:PROFILE_FILE="%OUT_DIR%\bench.spall"
    set PKG=%ROOT%src\bench
    set NAME=bench
)
rem GITGUD_VERSION (e.g. a release tag) is shown in the status bar; unset = development version.
if not "%GITGUD_VERSION%"=="" set FLAGS=%FLAGS% -define:GITGUD_VERSION=%GITGUD_VERSION%
set OUT=%OUT_DIR%\%NAME%.exe

rem Collect the remaining arguments (%* ignores shift).
set ARGS=
:collect
if "%~1"=="" goto build
set ARGS=%ARGS% %1
shift
goto collect

:build
if not exist "%OUT_DIR%" mkdir "%OUT_DIR%"

"%ODIN%" build "%PKG%" -out:"%OUT%" -vet %FLAGS% %ARGS%
if errorlevel 1 exit /b %errorlevel%

echo Built (%MODE%) -^> %OUT%

if "%MODE%"=="bench" "%OUT%"
