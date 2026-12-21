@echo off
rem phantom-docker.ps1 wrapper (docs\windows-docker-desktop-production.md)
rem   phantom-docker.cmd [up^|down^|update^|ps^|logs^|config]
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0phantom-docker.ps1" %*
set RC=%ERRORLEVEL%
rem Keep the window open when started by double-click
if "%~1"=="" pause
exit /b %RC%
