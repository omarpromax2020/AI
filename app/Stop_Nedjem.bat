@echo off
setlocal EnableExtensions EnableDelayedExpansion
for %%I in ("%~dp0..") do set "ROOT_DIR=%%~fI\"
taskkill /IM koboldcpp-oldpc.exe /F >nul 2>&1
ping -n 3 127.0.0.1 >nul
for /d %%D in ("%ROOT_DIR%tmp\_MEI*") do rd /s /q "%%D" >nul 2>&1
if exist "%ROOT_DIR%tmp\bridge.pid" (
  set /p BPID=<"%ROOT_DIR%tmp\bridge.pid"
  if defined BPID (
    taskkill /PID !BPID! /T /F >nul 2>&1
  )
  del /F /Q "%ROOT_DIR%tmp\bridge.pid" >nul 2>&1
)
powershell -NoProfile -Command "Get-CimInstance Win32_Process -Filter \"Name='node.exe'\" | Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -like '*bridge\server.mjs*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }" >nul 2>&1
exit /b 0
