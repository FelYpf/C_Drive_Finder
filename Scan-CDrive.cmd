@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Scan-CDrive.ps1" -Open
if errorlevel 1 pause
