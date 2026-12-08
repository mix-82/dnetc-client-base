@echo off
rem Runs suite-win.ps1 from this folder; the log is written next to it.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0suite-win.ps1"
pause
