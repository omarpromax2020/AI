@echo off
setlocal
set "ROOT_DIR=%~dp0"
set "http_proxy="
set "https_proxy="
set "HTTP_PROXY="
set "HTTPS_PROXY="
set "NO_PROXY=127.0.0.1,localhost"
"%ROOT_DIR%runtime\node\node.exe" "%ROOT_DIR%bridge\qwen-cli.mjs" %*
