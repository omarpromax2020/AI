@echo off
setlocal
call "%~dp0Start_Nedjem.bat" --headless
if errorlevel 1 exit /b 1
call "%~dp0nedjem.cmd" %*
exit /b %ERRORLEVEL%
