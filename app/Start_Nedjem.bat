@echo off
setlocal
set "APP_DIR=%~dp0"
if /I "%~1"=="--headless" (
  powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%APP_DIR%Start_Nedjem_Silent.ps1" -Headless -AutoInstall
  exit /b %ERRORLEVEL%
)
for %%I in ("%APP_DIR%..") do set "ROOT_DIR=%%~fI\"
if exist "%ROOT_DIR%Nedjem.exe" (
  start "" "%ROOT_DIR%Nedjem.exe"
  exit /b 0
)
wscript.exe "%APP_DIR%Launch_Nedjem.vbs"
exit /b %ERRORLEVEL%
