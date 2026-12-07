@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Update_Nedjem.ps1"
exit /b %ERRORLEVEL%
