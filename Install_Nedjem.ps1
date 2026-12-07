param(
  [switch]$TerminalOnly
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Net.Http

$RootDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$TmpDir = Join-Path $RootDir 'tmp'
$WorkspaceDir = Join-Path $RootDir 'workspace'
$ReposDir = Join-Path $WorkspaceDir 'repos'
$ChatsDir = Join-Path $WorkspaceDir 'chats'
$RuntimeDir = Join-Path $RootDir 'runtime'
$NodeDir = Join-Path $RuntimeDir 'node'
$McpDir = Join-Path $RootDir 'mcp'
$BridgeDir = Join-Path $RootDir 'bridge'

foreach ($d in @($TmpDir, $WorkspaceDir, $ReposDir, $ChatsDir, $RuntimeDir, $McpDir)) {
  if (-not (Test-Path -LiteralPath $d)) {
    New-Item -ItemType Directory -Path $d -Force | Out-Null
  }
}

$env:TEMP = $TmpDir
$env:TMP = $TmpDir
$env:npm_config_cache = Join-Path $TmpDir 'npm-cache'

function New-HttpClient([int]$TimeoutMinutes = 30) {
  $handler = New-Object System.Net.Http.HttpClientHandler
  $handler.AllowAutoRedirect = $true
  $client = New-Object System.Net.Http.HttpClient($handler)
  $client.Timeout = [TimeSpan]::FromMinutes($TimeoutMinutes)
  $client.DefaultRequestHeaders.UserAgent.ParseAdd('Nedjem-Installer/1.0')
  return $client
}

function Invoke-StreamDownload([string]$Url, [string]$DestPath, [long]$MinBytes) {
  $tmpPart = "$DestPath.download"
  if (Test-Path -LiteralPath $tmpPart) { Remove-Item -LiteralPath $tmpPart -Force }
  $client = New-HttpClient 30
  try {
    Write-Host "[Nedjem] Downloading $Url ..."
    $resp = $client.GetAsync($Url, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
    if (-not $resp.IsSuccessStatusCode) {
      throw "HTTP $([int]$resp.StatusCode) downloading $Url"
    }
    $inStream = $resp.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
    $outStream = [System.IO.File]::Open($tmpPart, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
    try {
      $buffer = New-Object byte[] 1048576
      while (($read = $inStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
        $outStream.Write($buffer, 0, $read)
      }
    } finally {
      $outStream.Dispose()
      $inStream.Dispose()
      $resp.Dispose()
    }
    $len = (Get-Item -LiteralPath $tmpPart).Length
    if ($len -lt $MinBytes) {
      Remove-Item -LiteralPath $tmpPart -Force -ErrorAction SilentlyContinue
      throw "Downloaded file too small ($len bytes < $MinBytes): $Url"
    }
    Move-Item -LiteralPath $tmpPart -Destination $DestPath -Force
    Write-Host ("[Nedjem] Saved {0} ({1:N2} MB)" -f (Split-Path -Leaf $DestPath), ($len / 1MB))
  } finally {
    $client.Dispose()
  }
}

$koboldPath = Join-Path $RootDir 'koboldcpp-oldpc.exe'
if (-not (Test-Path -LiteralPath $koboldPath) -or (Get-Item -LiteralPath $koboldPath).Length -lt 50MB) {
  $client = New-HttpClient 2
  $koboldUrl = 'https://github.com/LostRuins/koboldcpp/releases/latest/download/koboldcpp-oldpc.exe'
  try {
    $relJson = $client.GetStringAsync('https://api.github.com/repos/LostRuins/koboldcpp/releases/latest').GetAwaiter().GetResult() | ConvertFrom-Json
    $asset = $relJson.assets | Where-Object { $_.name -eq 'koboldcpp-oldpc.exe' } | Select-Object -First 1
    if ($asset -and $asset.browser_download_url) { $koboldUrl = $asset.browser_download_url }
  } catch {
  } finally {
    $client.Dispose()
  }
  Invoke-StreamDownload $koboldUrl $koboldPath 50MB
} else {
  Write-Host '[Nedjem] koboldcpp-oldpc.exe already present.'
}

$existingGguf = Get-ChildItem -LiteralPath $RootDir -Filter '*.gguf' -File -ErrorAction SilentlyContinue | Where-Object { $_.Length -gt 300MB } | Select-Object -First 1
if (-not $existingGguf) {
  $ggufDest = Join-Path $RootDir 'Huihui-Qwen3.5-0.8B-abliterated.Q4_K_M.gguf'
  $ggufUrl = 'https://huggingface.co/mradermacher/Huihui-Qwen3.5-0.8B-abliterated-GGUF/resolve/main/Huihui-Qwen3.5-0.8B-abliterated.Q4_K_M.gguf'
  Invoke-StreamDownload $ggufUrl $ggufDest 300MB
} else {
  Write-Host "[Nedjem] GGUF model already present: $($existingGguf.Name)"
}

$nodeExe = Join-Path $NodeDir 'node.exe'
if (-not (Test-Path -LiteralPath $nodeExe)) {
  $client = New-HttpClient 2
  try {
    $idx = $client.GetStringAsync('https://nodejs.org/dist/index.json').GetAwaiter().GetResult() | ConvertFrom-Json
    $lts = $idx | Where-Object { $_.lts -and ($_.files -contains 'win-x64-zip') } | Select-Object -First 1
    if (-not $lts) { throw 'Unable to resolve portable Node.js LTS win-x64 release.' }
    $ver = $lts.version
    $nodeZipUrl = "https://nodejs.org/dist/$ver/node-$ver-win-x64.zip"
  } finally {
    $client.Dispose()
  }
  $nodeZip = Join-Path $TmpDir 'node-win-x64.zip'
  Invoke-StreamDownload $nodeZipUrl $nodeZip 15MB
  $extractDir = Join-Path $TmpDir 'node-extract'
  if (Test-Path -LiteralPath $extractDir) { Remove-Item -LiteralPath $extractDir -Recurse -Force }
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  [System.IO.Compression.ZipFile]::ExtractToDirectory($nodeZip, $extractDir)
  $innerDir = Get-ChildItem -LiteralPath $extractDir -Directory | Select-Object -First 1
  if (-not $innerDir) { throw 'Node.js zip extraction failed.' }
  if (Test-Path -LiteralPath $NodeDir) { Remove-Item -LiteralPath $NodeDir -Recurse -Force }
  Move-Item -LiteralPath $innerDir.FullName -Destination $NodeDir -Force
  Remove-Item -LiteralPath $nodeZip -Force -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath $extractDir -Recurse -Force -ErrorAction SilentlyContinue
  Write-Host '[Nedjem] Portable Node.js installed.'
} else {
  Write-Host '[Nedjem] Portable Node.js already present.'
}

$nmDir = Join-Path $BridgeDir 'node_modules'
if (-not (Test-Path -LiteralPath $nmDir)) {
  $npmCmd = Join-Path $NodeDir 'npm.cmd'
  if (-not (Test-Path -LiteralPath $npmCmd)) { throw "npm.cmd not found in $NodeDir" }
  Write-Host '[Nedjem] Installing bridge & MCP dependencies...'
  $oldPath = $env:PATH
  $env:PATH = "$NodeDir;$oldPath"
  try {
    & cmd.exe /c "`"$npmCmd`" install --prefix `"$BridgeDir`" --no-audit --no-fund"
    if ($LASTEXITCODE -ne 0) { throw "npm install failed with exit code $LASTEXITCODE" }
  } finally {
    $env:PATH = $oldPath
  }
} else {
  Write-Host '[Nedjem] Bridge & MCP node_modules already present.'
}

$profDir = Split-Path -Parent $PROFILE
if (-not (Test-Path -LiteralPath $profDir)) { New-Item -ItemType Directory -Path $profDir -Force | Out-Null }
if (-not (Test-Path -LiteralPath $PROFILE)) { New-Item -ItemType File -Path $PROFILE -Force | Out-Null }
$nedjemCmd = Join-Path $RootDir 'nedjem.cmd'
$aliasLine = "function nedjem { & `"$nedjemCmd`" @args }"
$profText = Get-Content -LiteralPath $PROFILE -Raw -ErrorAction SilentlyContinue
if ($profText -match 'function\s+nedjem\b[^\r\n]*') {
  $updatedProf = [regex]::Replace($profText, 'function\s+nedjem\b[^\r\n]*', $aliasLine)
  Set-Content -LiteralPath $PROFILE -Value $updatedProf -Encoding UTF8
} else {
  Add-Content -LiteralPath $PROFILE -Value "`n$aliasLine"
}

if ($TerminalOnly) {
  Write-Host '[Nedjem] Installation complete (Terminal Edition). Launching terminal CLI...'
  & cmd.exe /c "`"$(Join-Path $RootDir 'Start_Nedjem_Terminal.bat')`""
  exit $LASTEXITCODE
}

$desktop = [Environment]::GetFolderPath('Desktop')
$lnkPath = Join-Path $desktop 'Nedjem.lnk'
$ws = New-Object -ComObject WScript.Shell
$sc = $ws.CreateShortcut($lnkPath)
$sc.TargetPath = Join-Path $RootDir 'Start_Nedjem.bat'
$sc.WorkingDirectory = $RootDir
$sc.Description = 'Nedjem Offline AI'
$sc.Save()

Write-Host '[Nedjem] Installation complete. Launching Nedjem...'
Start-Process -FilePath (Join-Path $RootDir 'Start_Nedjem.bat') -WorkingDirectory $RootDir
