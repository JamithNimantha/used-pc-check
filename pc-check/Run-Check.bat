@echo off
rem Double-click this file to check a used Windows PC. Guide: HOW-TO-RUN-WINDOWS.md
title Used PC check - do not click inside this window
cd /d "%~dp0"
if not exist "%~dp0Check-UsedPC.ps1" (
  echo Check-UsedPC.ps1 is missing. Extract the whole ZIP first, then run this again from the pc-check folder.
  pause
  exit /b 1
)
findstr /c:"NoOpen" "%~dp0Check-UsedPC.ps1" >nul
if errorlevel 1 (
  echo This Check-UsedPC.ps1 is an old version. Download the ZIP again from
  echo https://github.com/JamithNimantha/used-pc-check and use the files from the same pc-check folder.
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
rem Everything shown in this window is also saved to PC-Log-<name>-<date>.txt, written as it goes,
rem so even a run that stalls or is closed early leaves a log to send to someone.
powershell -NoProfile -ExecutionPolicy Bypass -Command "$d='%~dp0'; $log=Join-Path $d ('PC-Log-'+$env:COMPUTERNAME+'-'+(Get-Date -Format yyyyMMdd-HHmm)+'.txt'); Start-Transcript -LiteralPath $log | Out-Null; try { & (Join-Path $d 'Check-UsedPC.ps1') -OutDir $d -NoOpen -NoLog } catch { Write-Host ('THE CHECK STOPPED WITH AN ERROR: '+($_ | Out-String)) -ForegroundColor Red } finally { Stop-Transcript | Out-Null; Write-Host ('Log saved: '+$log) }"
echo.
echo FINISHED. The report and the log (PC-Log-...txt) are in this folder: %~dp0
powershell -NoProfile -Command "Get-ChildItem -LiteralPath '%~dp0' -Filter 'PC-Report-*.html' | Sort-Object LastWriteTime | Select-Object -Last 1 | Invoke-Item"
echo The report should now be open in your web browser.
pause
