@echo off
rem Double-click this file to check a used Windows PC. Guide: HOW-TO-RUN-WINDOWS.md
title Used PC check - do not click inside this window
cd /d "%~dp0"
if not exist "%~dp0Check-UsedPC.ps1" (
  echo Check-UsedPC.ps1 is missing. Extract the whole ZIP first, then run this again from the pc-check folder.
  pause
  exit /b 1
)
net session >nul 2>&1
if errorlevel 1 (
  echo Asking Windows for administrator permission. Click Yes.
  powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  exit /b
)
echo Checking this PC. It takes about 20-30 minutes.
echo Do not click inside this window and do not use the PC until it says FINISHED.
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Check-UsedPC.ps1" -OutDir "%~dp0."
echo.
echo FINISHED. The report is in this folder: %~dp0
powershell -NoProfile -Command "Get-ChildItem -LiteralPath '%~dp0' -Filter 'PC-Report-*.html' | Sort-Object LastWriteTime | Select-Object -Last 1 | Invoke-Item"
echo The report should now be open in your web browser.
pause
