param(
  [switch]$Silent,
  [switch]$NoRelaunch
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Net.Http
Add-Type -AssemblyName System.IO.Compression.FileSystem

$AppDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RootDir = Split-Path -Parent $AppDir
$TmpDir = Join-Path $RootDir 'tmp'
$BridgeDir = Join-Path $RootDir 'bridge'
$TrainingDir = Join-Path $RootDir 'training'
$VersionPath = Join-Path $RootDir 'version.json'

if (-not (Test-Path -LiteralPath $TmpDir)) { New-Item -ItemType Directory -Path $TmpDir -Force | Out-Null }
$env:TEMP = $TmpDir
$env:TMP = $TmpDir
$env:npm_config_cache = Join-Path $TmpDir 'npm-cache'

function Compare-Semver([string]$A, [string]$B) {
  $pa = ($A -replace '^[vV]', '').Split('.') | ForEach-Object { [int]($_ -replace '\D.*$', '') }
  $pb = ($B -replace '^[vV]', '').Split('.') | ForEach-Object { [int]($_ -replace '\D.*$', '') }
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
    if (-not $Silent) { Write-Host '[Nedjem] No GitHub releases published yet.' }
    exit 0
  }
  if (-not $resp.IsSuccessStatusCode) {
    throw "GitHub API returned HTTP $([int]$resp.StatusCode)"
  }
  $rel = ($resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()) | ConvertFrom-Json
  $latestVer = ([string]$rel.tag_name) -replace '^[vV]', ''
  if ((Compare-Semver $latestVer $currentVer) -le 0) {
    if (-not $Silent) { Write-Host "[Nedjem] Already up to date (v$currentVer)." }
    exit 0
  }

  $asset = $rel.assets | Where-Object { $_.name -match '^Nedjem-v[\d.]+\.zip$' } | Select-Object -First 1
  if (-not $asset -or -not $asset.browser_download_url) {
    throw "Release v$latestVer has no lightweight Nedjem-vX.Y.Z.zip asset."
  }

  if (-not $Silent) { Write-Host "[Nedjem] Downloading Nedjem v$latestVer..." }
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
$stopBat = Join-Path $AppDir 'Stop_Nedjem.bat'
if (Test-Path -LiteralPath $stopBat) {
  & cmd.exe /c "`"$stopBat`""
  Start-Sleep -Seconds 2
}
if (-not $NoRelaunch) {
  Stop-Process -Name 'Nedjem' -Force -ErrorAction SilentlyContinue
  Start-Sleep -Milliseconds 600
}

if (Test-Path -LiteralPath $stagingDir) { Remove-Item -LiteralPath $stagingDir -Recurse -Force }
[System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $stagingDir)

$sourceRoot = $stagingDir
$topItems = Get-ChildItem -LiteralPath $stagingDir
if ($topItems.Count -eq 1 -and $topItems[0].PSIsContainer -and -not (Test-Path (Join-Path $stagingDir 'version.json'))) {
  $sourceRoot = $topItems[0].FullName
}

$allowedRootFiles = @('Nedjem.exe', 'Nedjem.exe.config', 'Nedjem_Terminal.bat', 'version.json', 'README.md', '.gitignore', 'LICENSE')
foreach ($f in $allowedRootFiles) {
  $srcFile = Join-Path $sourceRoot $f
  if (Test-Path -LiteralPath $srcFile) {
    Copy-Item -LiteralPath $srcFile -Destination (Join-Path $RootDir $f) -Force
  }
}

foreach ($sub in @('app', 'training')) {
  $srcSub = Join-Path $sourceRoot $sub
  if (Test-Path -LiteralPath $srcSub) {
    $dstSub = Join-Path $RootDir $sub
    if (-not (Test-Path -LiteralPath $dstSub)) { New-Item -ItemType Directory -Path $dstSub -Force | Out-Null }
    Get-ChildItem -LiteralPath $srcSub -File | ForEach-Object {
      Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $dstSub $_.Name) -Force
    }
  }
}

$stagedBridge = Join-Path $sourceRoot 'bridge'
if (Test-Path -LiteralPath $stagedBridge) {
  if (-not (Test-Path -LiteralPath $BridgeDir)) { New-Item -ItemType Directory -Path $BridgeDir -Force | Out-Null }
  Get-ChildItem -LiteralPath $stagedBridge -File | Where-Object { $_.Name -match '\.(mjs|html|json)$' } | ForEach-Object {
    Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $BridgeDir $_.Name) -Force
  }
}

# Remove legacy v1.0.0 flat root scripts when upgrading to v1.0.1+
$legacyRoot = @(
  'Nedjem.bat','Start_Local_AI.bat','Stop_Local_AI.bat','Start_Nedjem.bat','Start_Nedjem_Silent.ps1','Start_Nedjem_Terminal.bat',
  'Stop_Nedjem.bat','Launch_Nedjem.vbs','Install_Nedjem.bat','Install_Nedjem.ps1','Install_Nedjem_Terminal.bat',
  'Update_Nedjem.bat','Update_Nedjem.ps1','Publish_Update.ps1','Auto_Swap_Trained_Model.ps1','Watch_Trained_Model.bat',
  'nedjem.cmd','qwen.cmd','system_prompt.txt','Colab_Train_PeakIQ_Qwen3.5_0.8B.ipynb'
)
foreach ($lf in $legacyRoot) {
  $lp = Join-Path $RootDir $lf
  if (Test-Path -LiteralPath $lp) { Remove-Item -LiteralPath $lp -Force -ErrorAction SilentlyContinue }
}

$newPkgHash = Get-FileSha256 (Join-Path $BridgeDir 'package.json')
$npmCmd = Join-Path $RootDir 'runtime\node\npm.cmd'
if ($newPkgHash -and $newPkgHash -ne $oldPkgHash -and (Test-Path -LiteralPath $npmCmd)) {
  if (-not $Silent) { Write-Host '[Nedjem] Dependencies changed, running npm install...' }
  $nodeDir = Join-Path $RootDir 'runtime\node'
  $oldPath = $env:PATH
  $env:PATH = "$nodeDir;$oldPath"
  try {
    & $npmCmd install --prefix $BridgeDir --no-audit --no-fund | Out-Null
  } finally {
    $env:PATH = $oldPath
  }
}

Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $stagingDir -Recurse -Force -ErrorAction SilentlyContinue

if (-not $NoRelaunch) {
  $exePath = Join-Path $RootDir 'Nedjem.exe'
  $vbsPath = Join-Path $AppDir 'Launch_Nedjem.vbs'
  $targetLaunch = if (Test-Path -LiteralPath $exePath) { "\`"$exePath\`"" } else { "wscript.exe \`"$vbsPath\`"" }
  $taskName = 'Nedjem_PostUpdate_Start'
  & cmd.exe /c "schtasks /Create /TN $taskName /TR `"$targetLaunch`" /SC ONCE /ST 00:00 /F" | Out-Null
  if ($LASTEXITCODE -eq 0) {
    & cmd.exe /c "schtasks /Run /TN $taskName" | Out-Null
    Start-Sleep -Seconds 3
    & cmd.exe /c "schtasks /Delete /TN $taskName /F" | Out-Null
  } elseif (Test-Path -LiteralPath $exePath) {
    Start-Process -FilePath $exePath -WorkingDirectory $RootDir
  } else {
    & wscript.exe $vbsPath
  }
}

if (-not $Silent) { Write-Host "[Nedjem] Updated cleanly to v$latestVer." }
