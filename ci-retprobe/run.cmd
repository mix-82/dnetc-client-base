@echo off
rem Device Cloud (Windows): does a CRT-less program that returns from its entry point crash on exit?
rem Runs every retprobe-*.exe (arm64\ and x64\) 5 times; results and crash records go into one zip in C:\Temp\QDC_Logs.
cd /d "%~dp0"
set W=%~dp0work
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0run.ps1" -Out "%W%"
if not exist C:\Temp\QDC_Logs mkdir C:\Temp\QDC_Logs
tar -a -c -f C:\Temp\QDC_Logs\retprobe-results.zip -C "%W%" .
copy /y "%W%\results.txt" C:\Temp\QDC_Logs\retprobe-summary.txt >nul
