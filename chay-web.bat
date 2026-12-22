@echo off
chcp 65001 >nul
title UIT Mini Backend Server
echo Dang khoi dong UIT Mini Backend tai http://localhost:8080 ...
start "" "http://localhost:8080"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0server.ps1"
pause
