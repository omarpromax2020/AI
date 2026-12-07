param(
  [switch]$TerminalOnly,
  [string]$InstallDir,
  [string]$SettingsDir,
  [switch]$NonInteractive,
  [switch]$SkipLaunch
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Net.Http
Add-Type -AssemblyName System.IO.Compression.FileSystem

$SourceAppDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$SourceDir = Split-Path -Parent $SourceAppDir

function Write-Utf8NoBom([string]$Path, [string]$Text) {
  $enc = New-Object System.Text.UTF8Encoding $false
  [System.IO.File]::WriteAllText($Path, $Text, $enc)
}

function Select-TargetInstallDir {
  if ($InstallDir) {
    return [System.IO.Path]::GetFullPath($InstallDir.Trim())
  }
  $hasLocalGguf = [bool](Get-ChildItem -LiteralPath $SourceDir -Filter '*.gguf' -File -ErrorAction SilentlyContinue | Where-Object { $_.Length -gt 300MB } | Select-Object -First 1)
  $sourceDrive = ([System.IO.Path]::GetPathRoot($SourceDir)).TrimEnd('\').TrimEnd(':').ToUpper()

  if ($NonInteractive) {
    if ($sourceDrive -eq 'C') {
      $nonC = Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | Where-Object { $_.DeviceID -ne 'C:' } | Sort-Object DeviceID | Select-Object -First 1
      if ($nonC) { return "$($nonC.DeviceID)\Nedjem" }
    }
    return $SourceDir
  }

  $drives = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | Sort-Object DeviceID)
  Write-Host ''
  Write-Host '=== Nedjem Auto-Setup - Partition & Workspace ===' -ForegroundColor Cyan
  foreach ($d in $drives) {
    $freeGB = [math]::Round($d.FreeSpace / 1GB, 2)
    $letter = $d.DeviceID.TrimEnd(':').ToUpper()
    $tag = if ($letter -ne 'C') { '[Recommended for App & Model]' } else { '[Recommended for Fast Tiny Settings]' }
    Write-Host ("  {0}:\  ({1} GB free) {2}" -f $letter, $freeGB, $tag)
  }

  if ($sourceDrive -ne 'C') {
    Write-Host ''
    $reuse = Read-Host "Install heavy app/model inside current folder '$SourceDir'? (Y/n)"
    if ([string]::IsNullOrWhiteSpace($reuse) -or $reuse -match '^[yY]') {
      return $SourceDir
    }
  } elseif ($hasLocalGguf) {
    Write-Host ''
    $reuse = Read-Host "Existing Nedjem installation found at '$SourceDir'. Keep this location? (Y/n)"
    if ([string]::IsNullOrWhiteSpace($reuse) -or $reuse -match '^[yY]') {
      return $SourceDir
    }
  }

  $nonC = $drives | Where-Object { $_.DeviceID -ne 'C:' } | Select-Object -First 1
  $defaultDrive = if ($sourceDrive -and $sourceDrive -ne 'C') { $sourceDrive } elseif ($nonC) { $nonC.DeviceID.TrimEnd(':').ToUpper() } else { 'D' }
  $validLetters = @($drives | ForEach-Object { $_.DeviceID.TrimEnd(':').ToUpper() })

  Write-Host ''
  $chosenDrive = (Read-Host "Which partition do you want for Nedjem App & Model (~1.5 GB)? [Default: $defaultDrive]").Trim().TrimEnd(':').TrimEnd('\').ToUpper()
  if ([string]::IsNullOrWhiteSpace($chosenDrive)) { $chosenDrive = $defaultDrive }
  if ($validLetters -notcontains $chosenDrive) {
    throw "Invalid or unavailable drive letter '$chosenDrive'."
  }

  $defaultFolder = 'Nedjem'
  $chosenFolder = (Read-Host "Folder name on ${chosenDrive}:\ (workspace will be at ${chosenDrive}:\<Folder>\workspace) [Default: $defaultFolder]").Trim().Trim('\')
  if ([string]::IsNullOrWhiteSpace($chosenFolder)) { $chosenFolder = $defaultFolder }
  $chosenFolder = $chosenFolder -replace '[:*?"<>|]', '_'

  return [System.IO.Path]::GetFullPath("${chosenDrive}:\$chosenFolder")
}

function Select-TargetSettingsDir([string]$TargetRootDir) {
  if ($SettingsDir) {
    return [System.IO.Path]::GetFullPath($SettingsDir.Trim())
  }
  $defaultFastC = Join-Path $env:LOCALAPPDATA 'Nedjem'
  if ($NonInteractive) {
    return $defaultFastC
  }
  $drives = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | Sort-Object DeviceID)
  $validLetters = @($drives | ForEach-Object { $_.DeviceID.TrimEnd(':').ToUpper() })

  Write-Host ''
  $sDrive = (Read-Host 'Which partition for tiny fast settings (< 20 KB) so startup is instant? [Default: C]').Trim().TrimEnd(':').TrimEnd('\').ToUpper()
  if ([string]::IsNullOrWhiteSpace($sDrive)) { $sDrive = 'C' }
  if ($validLetters -notcontains $sDrive) {
    return $defaultFastC
  }
  if ($sDrive -eq 'C') {
    return $defaultFastC
  }
  $targetDrive = ([System.IO.Path]::GetPathRoot($TargetRootDir)).TrimEnd('\').TrimEnd(':').ToUpper()
  if ($sDrive -eq $targetDrive) {
    return (Join-Path $TargetRootDir 'config')
  }
  return [System.IO.Path]::GetFullPath("${sDrive}:\NedjemConfig")
}

function Copy-NedjemFilesToTarget([string]$Src, [string]$Dst) {
  if ([System.IO.Path]::GetFullPath($Src).TrimEnd('\') -ieq [System.IO.Path]::GetFullPath($Dst).TrimEnd('\')) {
    return
  }
  Write-Host "[Nedjem] Copying Nedjem files to $Dst ..."
  foreach ($sub in @('', 'app', 'bridge', 'training')) {
    $targetSub = if ($sub) { Join-Path $Dst $sub } else { $Dst }
    if (-not (Test-Path -LiteralPath $targetSub)) { New-Item -ItemType Directory -Path $targetSub -Force | Out-Null }
  }

  foreach ($f in @('Nedjem.exe', 'Nedjem.exe.config', 'Nedjem_Terminal.bat', 'README.md', 'LICENSE', 'version.json', '.gitignore')) {
    $p = Join-Path $Src $f
    if (Test-Path -LiteralPath $p) { Copy-Item -LiteralPath $p -Destination (Join-Path $Dst $f) -Force }
  }
  foreach ($sub in @('app', 'training')) {
    $srcSub = Join-Path $Src $sub
    if (Test-Path -LiteralPath $srcSub) {
      Get-ChildItem -LiteralPath $srcSub -File | ForEach-Object {
        Copy-Item -LiteralPath $_.FullName -Destination (Join-Path (Join-Path $Dst $sub) $_.Name) -Force
      }
    }
  }
  $srcBridge = Join-Path $Src 'bridge'
  if (Test-Path -LiteralPath $srcBridge) {
    Get-ChildItem -LiteralPath $srcBridge -File | Where-Object { $_.Name -match '\.(mjs|html|json)$' } | ForEach-Object {
      Copy-Item -LiteralPath $_.FullName -Destination (Join-Path (Join-Path $Dst 'bridge') $_.Name) -Force
    }
  }
}

$RootDir = Select-TargetInstallDir
$ChosenSettingsDir = Select-TargetSettingsDir -TargetRootDir $RootDir
$movedToNewDir = ([System.IO.Path]::GetFullPath($RootDir).TrimEnd('\') -ine [System.IO.Path]::GetFullPath($SourceDir).TrimEnd('\'))
Copy-NedjemFilesToTarget -Src $SourceDir -Dst $RootDir

$AppDir = Join-Path $RootDir 'app'
$TmpDir = Join-Path $RootDir 'tmp'
$WorkspaceDir = Join-Path $RootDir 'workspace'
$ReposDir = Join-Path $WorkspaceDir 'repos'
$ChatsDir = Join-Path $WorkspaceDir 'chats'
$RuntimeDir = Join-Path $RootDir 'runtime'
$NodeDir = Join-Path $RuntimeDir 'node'
$BridgeDir = Join-Path $RootDir 'bridge'

foreach ($d in @($AppDir, $TmpDir, $WorkspaceDir, $ReposDir, $ChatsDir, $RuntimeDir, $ChosenSettingsDir)) {
  if (-not (Test-Path -LiteralPath $d)) {
    New-Item -ItemType Directory -Path $d -Force | Out-Null
  }
}

$settingsObj = [ordered]@{
  installDir = $RootDir
  settingsDir = $ChosenSettingsDir
  activeWorkspace = $WorkspaceDir
  autoUpdate = $true
  autoReclaimRam = $true
}
Write-Utf8NoBom (Join-Path $ChosenSettingsDir 'settings.json') ($settingsObj | ConvertTo-Json -Depth 4)
Write-Utf8NoBom (Join-Path $RootDir 'settings_pointer.json') (@{ settingsDir = $ChosenSettingsDir } | ConvertTo-Json -Depth 4)

Write-Host "[Nedjem] Workspace folder ready: $WorkspaceDir"
Write-Host "[Nedjem] Fast settings folder (<20 KB): $ChosenSettingsDir"

function Write-SetupStatus([string]$Stage, [int]$Percent, [string]$Detail) {
  try {
    $obj = [ordered]@{ stage = $Stage; percent = $Percent; detail = $Detail }
    Write-Utf8NoBom (Join-Path $TmpDir 'setup_status.json') ($obj | ConvertTo-Json -Compress)
  } catch {}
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

function Invoke-StreamDownload([string]$Url, [string]$DestPath, [long]$MinBytes, [string]$StageLabel, [int]$BasePct, [int]$SpanPct) {
  $tmpPart = "$DestPath.download"
  if (Test-Path -LiteralPath $tmpPart) { Remove-Item -LiteralPath $tmpPart -Force }
  $client = New-HttpClient 30
  try {
    Write-Host "[Nedjem] Downloading $Url ..."
    Write-SetupStatus $StageLabel $BasePct "Connecting to $([Uri]::new($Url).Host)..."
    $resp = $client.GetAsync($Url, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
    if (-not $resp.IsSuccessStatusCode) {
      throw "HTTP $([int]$resp.StatusCode) downloading $Url"
    }
    $totalBytes = $resp.Content.Headers.ContentLength
    $inStream = $resp.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
    $outStream = [System.IO.File]::Open($tmpPart, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
    try {
      $buffer = New-Object byte[] 1048576
      $written = 0L
      $nextReport = 10MB
      while (($read = $inStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
        $outStream.Write($buffer, 0, $read)
        $written += $read
        if ($written -ge $nextReport) {
          $outStream.Flush()
          $mbDone = [math]::Round($written / 1MB, 1)
          if ($totalBytes -and $totalBytes -gt 0) {
            $mbTotal = [math]::Round($totalBytes / 1MB, 1)
            $pct = [math]::Round(($written / $totalBytes) * 100, 0)
            $overall = [Math]::Min(99, $BasePct + [int][Math]::Round(($written / $totalBytes) * $SpanPct))
            Write-Host "[Nedjem] Progress: $mbDone / $mbTotal MB ($pct%)"
            Write-SetupStatus $StageLabel $overall "$mbDone / $mbTotal MB ($pct%)"
          } else {
            Write-Host "[Nedjem] Progress: $mbDone MB"
            Write-SetupStatus $StageLabel $BasePct "$mbDone MB downloaded"
          }
          $nextReport += 10MB
        }
      }
      $outStream.Flush()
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
  Invoke-StreamDownload $koboldUrl $koboldPath 50MB 'Downloading AI Engine (KoboldCpp)...' 5 35
} else {
  Write-Host '[Nedjem] koboldcpp-oldpc.exe already present.'
}

$existingGguf = Get-ChildItem -LiteralPath $RootDir -Filter '*.gguf' -File -ErrorAction SilentlyContinue | Where-Object { $_.Length -gt 300MB } | Select-Object -First 1
if (-not $existingGguf) {
  $ggufDest = Join-Path $RootDir 'Huihui-Qwen3.5-0.8B-abliterated.Q4_K_M.gguf'
  $ggufUrl = 'https://huggingface.co/mradermacher/Huihui-Qwen3.5-0.8B-abliterated-GGUF/resolve/main/Huihui-Qwen3.5-0.8B-abliterated.Q4_K_M.gguf'
  Invoke-StreamDownload $ggufUrl $ggufDest 300MB 'Downloading Qwen3.5-0.8B Model...' 40 40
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
  Invoke-StreamDownload $nodeZipUrl $nodeZip 15MB 'Downloading Portable Node.js LTS...' 80 10
  $extractDir = Join-Path $TmpDir 'node-extract'
  if (Test-Path -LiteralPath $extractDir) { Remove-Item -LiteralPath $extractDir -Recurse -Force }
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
  Write-SetupStatus 'Installing 3 MCP servers (filesystem, sequential-thinking, memory)...' 92 'Running portable npm install...'
  $oldPath = $env:PATH
  $env:PATH = "$NodeDir;$oldPath"
  try {
    & $npmCmd install --prefix $BridgeDir --no-audit --no-fund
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
$nedjemCmd = Join-Path $AppDir 'nedjem.cmd'
$aliasLine = "function nedjem { & `"$nedjemCmd`" @args }"
$profText = Get-Content -LiteralPath $PROFILE -Raw -ErrorAction SilentlyContinue
if ($profText -match 'function\s+nedjem\b[^\r\n]*') {
  $updatedProf = [regex]::Replace($profText, 'function\s+nedjem\b[^\r\n]*', $aliasLine)
  Set-Content -LiteralPath $PROFILE -Value $updatedProf -Encoding UTF8
} else {
  Add-Content -LiteralPath $PROFILE -Value "`n$aliasLine"
}

if (-not $TerminalOnly) {
  $desktop = [Environment]::GetFolderPath('Desktop')
  $lnkPath = Join-Path $desktop 'Nedjem.lnk'
  $exePath = Join-Path $RootDir 'Nedjem.exe'
  $ws = New-Object -ComObject WScript.Shell
  $sc = $ws.CreateShortcut($lnkPath)
  $sc.TargetPath = $exePath
  $sc.Arguments = ''
  $sc.WorkingDirectory = $RootDir
  $sc.Description = 'Nedjem Offline AI'
  $sc.IconLocation = "$env:SystemRoot\System32\shell32.dll,23"
  $sc.Save()
}

Write-SetupStatus 'Setup complete! Starting Nedjem engine...' 98 "Installed at $RootDir"
Write-Host "[Nedjem] Setup complete at $RootDir."
if ($movedToNewDir -and -not $NonInteractive) {
  if ($TerminalOnly) {
    & cmd.exe /c "`"$(Join-Path $RootDir 'Nedjem_Terminal.bat')`""
  } else {
    Start-Process -FilePath (Join-Path $RootDir 'Nedjem.exe') -WorkingDirectory $RootDir
  }
} elseif (-not $SkipLaunch) {
  if ($TerminalOnly) {
    & cmd.exe /c "`"$(Join-Path $RootDir 'Nedjem_Terminal.bat')`""
  } else {
    Start-Process -FilePath (Join-Path $RootDir 'Nedjem.exe') -WorkingDirectory $RootDir
  }
}
