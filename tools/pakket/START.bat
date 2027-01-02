@echo off
chcp 65001 >nul
title Batch input GUI
cd /d "%~dp0"
set "NODE=node"
if exist "runtime\node.exe" set "NODE=runtime\node.exe"
if not "%NODE%"=="node" goto start
where node >nul 2>nul
if not errorlevel 1 goto start
echo.
echo Het pakket is niet volledig uitgepakt: het programma Node.js ontbreekt.
echo Pak de zip opnieuw uit naar een lege, korte map, bijvoorbeeld C:\MES, en start daar START.bat.
echo.
pause
exit /b 1
:start
"%NODE%" opstarten.mjs %*
echo.
pause
