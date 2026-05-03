@echo off
setlocal

set "GAME_DIR=%~dp0"
if "%GAME_DIR:~-1%"=="\" set "GAME_DIR=%GAME_DIR:~0,-1%"
set "LOVE="

if exist "C:\Program Files\LOVE\love.exe"       set "LOVE=C:\Program Files\LOVE\love.exe"
if exist "C:\Program Files (x86)\LOVE\love.exe" set "LOVE=C:\Program Files (x86)\LOVE\love.exe"

if "%LOVE%"=="" (
    where love.exe >nul 2>&1 && set "LOVE=love.exe"
)

if "%LOVE%"=="" (
    echo [ERROR] LOVE2D not found.
    echo Please install it from: https://love2d.org
    pause
    exit /b 1
)

"%LOVE%" "%GAME_DIR%"
