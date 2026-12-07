@echo off
setlocal
set "ROOT_DIR=%~dp0"
if /I "%~1"=="--headless" (
  powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%ROOT_DIR%Start_Nedjem_Silent.ps1" -Headless
  exit /b %ERRORLEVEL%
)
wscript.exe "%ROOT_DIR%Launch_Nedjem.vbs"
exit /b %ERRORLEVEL%
