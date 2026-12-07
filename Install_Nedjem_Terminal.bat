@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install_Nedjem.ps1" -TerminalOnly
exit /b %ERRORLEVEL%
