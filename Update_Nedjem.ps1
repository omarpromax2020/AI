$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Net.Http
Add-Type -AssemblyName System.IO.Compression.FileSystem

$RootDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$TmpDir = Join-Path $RootDir 'tmp'
$BridgeDir = Join-Path $RootDir 'bridge'
$VersionPath = Join-Path $RootDir 'version.json'

if (-not (Test-Path -LiteralPath $TmpDir)) { New-Item -ItemType Directory -Path $TmpDir -Force | Out-Null }
$env:TEMP = $TmpDir
$env:TMP = $TmpDir
$env:npm_config_cache = Join-Path $TmpDir 'npm-cache'

function Compare-Semver([string]$A, [string]$B) {
  $pa = ($A -replace '^[vV]', '').Split('.') | ForEach-Object { [int]$_ }
  $pb = ($B -replace '^[vV]', '').Split('.') | ForEach-Object { [int]$_ }
  $len = [Math]::Max($pa.Count, $pb.Count)
  for ($i = 0; $i -lt $len; $i++) {
    $va = if ($i -lt $pa.Count) { $pa[$i] } else { 0 }
    $vb = if ($i -lt $pb.Count) { $pb[$i] } else { 0 }
    if ($va -gt $vb) { return 1 }
    if ($va -lt $vb) { return -1 }
  }
  return 0
}

function Get-FileSha256([string]$Path) {
  if (-not (Test-Path -LiteralPath $Path)) { return '' }
  return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

$meta = if (Test-Path -LiteralPath $VersionPath) {
  Get-Content -LiteralPath $VersionPath -Raw | ConvertFrom-Json
} else {
  [PSCustomObject]@{ name = 'Nedjem'; version = '1.0.0'; repo = 'omarpromax2020/AI' }
}

$currentVer = [string]$meta.version
$repo = [string]$meta.repo

$handler = New-Object System.Net.Http.HttpClientHandler
$handler.AllowAutoRedirect = $true
$client = New-Object System.Net.Http.HttpClient($handler)
$client.Timeout = [TimeSpan]::FromMinutes(10)
$client.DefaultRequestHeaders.UserAgent.ParseAdd("Nedjem/$currentVer")

$zipPath = Join-Path $TmpDir 'update.zip'
$stagingDir = Join-Path $TmpDir 'update-staging'

try {
  $resp = $client.GetAsync("https://api.github.com/repos/$repo/releases/latest").GetAwaiter().GetResult()
  if ([int]$resp.StatusCode -eq 404) {
    Write-Host '[Nedjem] No GitHub releases published yet.'
    exit 0
  }
  if (-not $resp.IsSuccessStatusCode) {
    throw "GitHub API returned HTTP $([int]$resp.StatusCode)"
  }
  $rel = ($resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()) | ConvertFrom-Json
  $latestVer = ([string]$rel.tag_name) -replace '^[vV]', ''
  if ((Compare-Semver $latestVer $currentVer) -le 0) {
    Write-Host "[Nedjem] Already up to date (v$currentVer)."
    exit 0
  }

  $asset = $rel.assets | Where-Object { $_.name -match '^Nedjem-v[\d.]+\.zip$' } | Select-Object -First 1
  if (-not $asset -or -not $asset.browser_download_url) {
    throw "Release v$latestVer has no lightweight Nedjem-vX.Y.Z.zip asset."
  }

  Write-Host "[Nedjem] Downloading Nedjem v$latestVer..."
  if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
  $dlResp = $client.GetAsync($asset.browser_download_url, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
  if (-not $dlResp.IsSuccessStatusCode) { throw "Failed downloading update zip: HTTP $([int]$dlResp.StatusCode)" }
  $inStream = $dlResp.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
  $outStream = [System.IO.File]::Open($zipPath, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
  try {
    $buf = New-Object byte[] 524288
    while (($n = $inStream.Read($buf, 0, $buf.Length)) -gt 0) { $outStream.Write($buf, 0, $n) }
  } finally {
    $outStream.Dispose()
    $inStream.Dispose()
    $dlResp.Dispose()
  }
} finally {
  $client.Dispose()
}

$oldPkgHash = Get-FileSha256 (Join-Path $BridgeDir 'package.json')
$stopBat = Join-Path $RootDir 'Stop_Nedjem.bat'
if (Test-Path -LiteralPath $stopBat) {
  & cmd.exe /c "`"$stopBat`""
  Start-Sleep -Seconds 2
}

if (Test-Path -LiteralPath $stagingDir) { Remove-Item -LiteralPath $stagingDir -Recurse -Force }
[System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $stagingDir)

$sourceRoot = $stagingDir
$topItems = Get-ChildItem -LiteralPath $stagingDir
if ($topItems.Count -eq 1 -and $topItems[0].PSIsContainer -and -not (Test-Path (Join-Path $stagingDir 'version.json'))) {
  $sourceRoot = $topItems[0].FullName
}

$allowedRootPatterns = @('*.bat', '*.cmd', '*.ps1', '*.vbs', '*.ipynb', 'system_prompt.txt', 'version.json', 'README.md', '.gitignore', 'LICENSE')
foreach ($pat in $allowedRootPatterns) {
  Get-ChildItem -LiteralPath $sourceRoot -Filter $pat -File -ErrorAction SilentlyContinue | ForEach-Object {
    Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $RootDir $_.Name) -Force
  }
}

$stagedBridge = Join-Path $sourceRoot 'bridge'
if (Test-Path -LiteralPath $stagedBridge) {
  if (-not (Test-Path -LiteralPath $BridgeDir)) { New-Item -ItemType Directory -Path $BridgeDir -Force | Out-Null }
  Get-ChildItem -LiteralPath $stagedBridge -File | Where-Object {
    $_.Name -match '\.(mjs|html|json)$'
  } | ForEach-Object {
    Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $BridgeDir $_.Name) -Force
  }
}

$newPkgHash = Get-FileSha256 (Join-Path $BridgeDir 'package.json')
$npmCmd = Join-Path $RootDir 'runtime\node\npm.cmd'
if ($newPkgHash -and $newPkgHash -ne $oldPkgHash -and (Test-Path -LiteralPath $npmCmd)) {
  Write-Host '[Nedjem] Dependencies changed, running npm install...'
  $nodeDir = Join-Path $RootDir 'runtime\node'
  $oldPath = $env:PATH
  $env:PATH = "$nodeDir;$oldPath"
  try {
    & cmd.exe /c "`"$npmCmd`" install --prefix `"$BridgeDir`" --no-audit --no-fund"
  } finally {
    $env:PATH = $oldPath
  }
}

Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $stagingDir -Recurse -Force -ErrorAction SilentlyContinue

$vbsPath = Join-Path $RootDir 'Launch_Nedjem.vbs'
$startBat = Join-Path $RootDir 'Start_Nedjem.bat'
$launchTarget = if (Test-Path -LiteralPath $vbsPath) { "$env:SystemRoot\System32\wscript.exe `"$vbsPath`"" } else { "`"$startBat`"" }
$taskName = 'Nedjem_PostUpdate_Start'
& cmd.exe /c "schtasks /Create /TN $taskName /TR `"$launchTarget`" /SC ONCE /ST 00:00 /F" | Out-Null
if ($LASTEXITCODE -eq 0) {
  & cmd.exe /c "schtasks /Run /TN $taskName" | Out-Null
  Start-Sleep -Seconds 3
  & cmd.exe /c "schtasks /Delete /TN $taskName /F" | Out-Null
} elseif (Test-Path -LiteralPath $vbsPath) {
  & wscript.exe $vbsPath
} else {
  Start-Process -FilePath $startBat -WorkingDirectory $RootDir
}

Write-Host "[Nedjem] Updated cleanly to v$latestVer."
