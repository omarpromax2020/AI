@echo off
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0app\Start_Nedjem_Silent.ps1" -Headless -TerminalMode
if errorlevel 1 (
  echo.
  echo [Nedjem] Failed to start terminal engine.
  pause
  exit /b 1
)
call "%~dp0app\nedjem.cmd" %*
exit /b %ERRORLEVEL%
