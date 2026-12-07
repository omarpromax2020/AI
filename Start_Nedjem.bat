@echo off
setlocal EnableExtensions
set "ROOT_DIR=%~dp0"
if not exist "%ROOT_DIR%tmp" mkdir "%ROOT_DIR%tmp"
set "TEMP=%ROOT_DIR%tmp"
set "TMP=%ROOT_DIR%tmp"
set "http_proxy="
set "https_proxy="
set "HTTP_PROXY="
set "HTTPS_PROXY="
set "NO_PROXY=127.0.0.1,localhost"

set "HEADLESS=0"
if /I "%~1"=="--headless" set "HEADLESS=1"

set "GGUF_MODEL="
if exist "%ROOT_DIR%qwen3.5-0.8b-peakiq-Q4_K_M.gguf" set "GGUF_MODEL=%ROOT_DIR%qwen3.5-0.8b-peakiq-Q4_K_M.gguf"
if not defined GGUF_MODEL if exist "%ROOT_DIR%Huihui-Qwen3.5-0.8B-abliterated.Q4_K_M.gguf" set "GGUF_MODEL=%ROOT_DIR%Huihui-Qwen3.5-0.8B-abliterated.Q4_K_M.gguf"
if not defined GGUF_MODEL (
  for %%F in ("%ROOT_DIR%*.gguf") do (
    if not defined GGUF_MODEL set "GGUF_MODEL=%%~fF"
  )
)
if not defined GGUF_MODEL (
  echo [ERROR] No .gguf model found in %ROOT_DIR%. Run Install_Nedjem.bat first.
  exit /b 1
)
if not exist "%ROOT_DIR%koboldcpp-oldpc.exe" (
  echo [ERROR] koboldcpp-oldpc.exe not found in %ROOT_DIR%. Run Install_Nedjem.bat first.
  exit /b 1
)
if not exist "%ROOT_DIR%runtime\node\node.exe" (
  echo [ERROR] Portable Node.js not found in %ROOT_DIR%runtime\node. Run Install_Nedjem.bat first.
  exit /b 1
)

powershell -NoProfile -Command "if (Get-NetTCPConnection -LocalPort 5001 -State Listen -ErrorAction SilentlyContinue) { exit 0 } else { exit 1 }"
if errorlevel 1 (
  start "KoboldCpp-Nedjem" /min "%ROOT_DIR%koboldcpp-oldpc.exe" --model "%GGUF_MODEL%" --skiplauncher --noavx2 --usecpu --gpulayers 0 --threads 2 --blasthreads 4 --blasbatchsize 256 --contextsize 4096 --flashattention --quantkv 1 --port 5001
)

powershell -NoProfile -Command "Add-Type -AssemblyName System.Net.Http; $h=New-Object System.Net.Http.HttpClientHandler; $h.UseProxy=$false; $c=New-Object System.Net.Http.HttpClient($h); $c.Timeout=[TimeSpan]::FromSeconds(2); $d=(Get-Date).AddSeconds(120); while((Get-Date) -lt $d){ try{ $r=$c.GetAsync('http://127.0.0.1:5001/api/v1/model').GetAwaiter().GetResult(); if([int]$r.StatusCode -eq 200){ $c.Dispose(); exit 0 } }catch{}; Start-Sleep -Seconds 2 }; $c.Dispose(); exit 1"
if errorlevel 1 (
  echo [ERROR] KoboldCpp failed to respond on port 5001 within 120s.
  exit /b 1
)

powershell -NoProfile -Command "if (Get-NetTCPConnection -LocalPort 5050 -State Listen -ErrorAction SilentlyContinue) { exit 0 } else { exit 1 }"
if errorlevel 1 (
  start "Nedjem-Bridge" /min "%ROOT_DIR%runtime\node\node.exe" "%ROOT_DIR%bridge\server.mjs"
)

powershell -NoProfile -Command "Add-Type -AssemblyName System.Net.Http; $h=New-Object System.Net.Http.HttpClientHandler; $h.UseProxy=$false; $c=New-Object System.Net.Http.HttpClient($h); $c.Timeout=[TimeSpan]::FromSeconds(2); $d=(Get-Date).AddSeconds(30); while((Get-Date) -lt $d){ try{ $s=$c.GetStringAsync('http://127.0.0.1:5050/api/health').GetAwaiter().GetResult(); if($s -match '\"ok\"\s*:\s*true'){ $c.Dispose(); exit 0 } }catch{}; Start-Sleep -Seconds 1 }; $c.Dispose(); exit 1"
if errorlevel 1 (
  echo [ERROR] Nedjem Bridge failed to respond on port 5050 within 30s.
  exit /b 1
)

if "%HEADLESS%"=="1" exit /b 0

if not exist "%ROOT_DIR%tmp\app-profile" mkdir "%ROOT_DIR%tmp\app-profile"
set "APP_URL=http://127.0.0.1:5050"
set "APP_DATA=%ROOT_DIR%tmp\app-profile"

if exist "%ProgramFiles(x86)%\Microsoft\Edge\Application\msedge.exe" (
  start "" "%ProgramFiles(x86)%\Microsoft\Edge\Application\msedge.exe" --app=%APP_URL% --user-data-dir="%APP_DATA%"
  exit /b 0
)
if exist "%ProgramFiles%\Microsoft\Edge\Application\msedge.exe" (
  start "" "%ProgramFiles%\Microsoft\Edge\Application\msedge.exe" --app=%APP_URL% --user-data-dir="%APP_DATA%"
  exit /b 0
)
if exist "%LOCALAPPDATA%\BraveSoftware\Brave-Browser\Application\brave.exe" (
  start "" "%LOCALAPPDATA%\BraveSoftware\Brave-Browser\Application\brave.exe" --app=%APP_URL% --user-data-dir="%APP_DATA%"
  exit /b 0
)
if exist "%ProgramFiles%\BraveSoftware\Brave-Browser\Application\brave.exe" (
  start "" "%ProgramFiles%\BraveSoftware\Brave-Browser\Application\brave.exe" --app=%APP_URL% --user-data-dir="%APP_DATA%"
  exit /b 0
)
start "" "%APP_URL%"
exit /b 0
