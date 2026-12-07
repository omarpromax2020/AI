param(
  [switch]$Headless,
  [switch]$KeepAlive,
  [switch]$SkipAutoUpdate,
  [switch]$TerminalMode,
  [switch]$AutoInstall
)

$ErrorActionPreference = 'SilentlyContinue'
Add-Type -AssemblyName System.Net.Http

$AppDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RootDir = Split-Path -Parent $AppDir
$TmpDir = Join-Path $RootDir 'tmp'
$WorkspaceDir = Join-Path $RootDir 'workspace'
$ReposDir = Join-Path $WorkspaceDir 'repos'
$ChatsDir = Join-Path $WorkspaceDir 'chats'
$AppDataDir = Join-Path $TmpDir 'app-profile'

foreach ($d in @($TmpDir, $WorkspaceDir, $ReposDir, $ChatsDir, $AppDataDir)) {
  if (-not (Test-Path -LiteralPath $d)) {
    New-Item -ItemType Directory -Path $d -Force | Out-Null
  }
}

$env:TEMP = $TmpDir
$env:TMP = $TmpDir

function Set-BootStatus([string]$Stage, [int]$Percent, [string]$Detail) {
  try {
    $enc = New-Object System.Text.UTF8Encoding $false
    $json = (@{ stage = $Stage; percent = $Percent; detail = $Detail } | ConvertTo-Json -Compress)
    [System.IO.File]::WriteAllText((Join-Path $TmpDir 'setup_status.json'), $json, $enc)
  } catch {}
}

function Clear-BootStatus {
  $p = Join-Path $TmpDir 'setup_status.json'
  if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue }
}

function Get-FastSettings {
  $defaults = @{ autoUpdate = $true; autoReclaimRam = $true }
  try {
    $ptrPath = Join-Path $RootDir 'settings_pointer.json'
    $sDir = $null
    if (Test-Path -LiteralPath $ptrPath) {
      $ptr = Get-Content -LiteralPath $ptrPath -Raw | ConvertFrom-Json
      $sDir = [string]$ptr.settingsDir
    } elseif (Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA 'Nedjem\settings.json')) {
      $sDir = Join-Path $env:LOCALAPPDATA 'Nedjem'
    }
    if ($sDir) {
      $sPath = Join-Path $sDir 'settings.json'
      if (Test-Path -LiteralPath $sPath) {
        $sObj = Get-Content -LiteralPath $sPath -Raw | ConvertFrom-Json
        if ($null -ne $sObj.autoUpdate) { $defaults.autoUpdate = [bool]$sObj.autoUpdate }
        if ($null -ne $sObj.autoReclaimRam) { $defaults.autoReclaimRam = [bool]$sObj.autoReclaimRam }
      }
    }
  } catch {}
  return $defaults
}

$fastCfg = Get-FastSettings

function Resolve-GgufModel {
  $peakiq = Join-Path $RootDir 'qwen3.5-0.8b-peakiq-Q4_K_M.gguf'
  if (Test-Path -LiteralPath $peakiq) { return $peakiq }
  $base = Join-Path $RootDir 'Huihui-Qwen3.5-0.8B-abliterated.Q4_K_M.gguf'
  if (Test-Path -LiteralPath $base) { return $base }
  $first = Get-ChildItem -LiteralPath $RootDir -Filter '*.gguf' -File | Where-Object { $_.Length -gt 300MB } | Select-Object -First 1
  if ($first) { return $first.FullName }
  return $null
}

function Test-InstallationComplete {
  $koboldExe = Join-Path $RootDir 'koboldcpp-oldpc.exe'
  $nodeExe = Join-Path $RootDir 'runtime\node\node.exe'
  $nmDir = Join-Path $RootDir 'bridge\node_modules'
  $gguf = Resolve-GgufModel
  return (
    (Test-Path -LiteralPath $koboldExe) -and
    ((Get-Item -LiteralPath $koboldExe).Length -gt 50MB) -and
    [bool]$gguf -and
    (Test-Path -LiteralPath $nodeExe) -and
    (Test-Path -LiteralPath $nmDir)
  )
}

if (-not (Test-InstallationComplete)) {
  $installPs1 = Join-Path $AppDir 'Install_Nedjem.ps1'
  if (-not (Test-Path -LiteralPath $installPs1)) {
    [System.Console]::Error.WriteLine('[ERROR] Missing Nedjem binaries and Install_Nedjem.ps1.')
    exit 1
  }
  Set-BootStatus 'Downloading Nedjem components (first run)...' 5 'Preparing automatic installation...'
  if ($AutoInstall) {
    & $installPs1 -NonInteractive -SkipLaunch -TerminalOnly:$TerminalMode | Out-Null
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  } else {
    $argStr = "-NoProfile -ExecutionPolicy Bypass -File `"$installPs1`" -SkipLaunch"
    if ($TerminalMode) { $argStr += ' -TerminalOnly' }
    $instProc = Start-Process -FilePath 'powershell.exe' -ArgumentList $argStr -Wait -PassThru
    if ($instProc -and $instProc.ExitCode -ne 0) {
      exit $instProc.ExitCode
    }
  }
  if (-not (Test-InstallationComplete)) {
    exit 0
  }
}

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

if (-not $SkipAutoUpdate -and $fastCfg.autoUpdate) {
  $versionPath = Join-Path $RootDir 'version.json'
  $updatePs1 = Join-Path $AppDir 'Update_Nedjem.ps1'
  if ((Test-Path -LiteralPath $versionPath) -and (Test-Path -LiteralPath $updatePs1)) {
    try {
      $meta = Get-Content -LiteralPath $versionPath -Raw | ConvertFrom-Json
      $curVer = [string]$meta.version
      $repo = [string]$meta.repo
      $uh = New-Object System.Net.Http.HttpClientHandler
      $uh.AllowAutoRedirect = $true
      $uc = New-Object System.Net.Http.HttpClient($uh)
      $uc.Timeout = [TimeSpan]::FromSeconds(4)
      $uc.DefaultRequestHeaders.UserAgent.ParseAdd("Nedjem/$curVer")
      try {
        $resp = $uc.GetAsync("https://api.github.com/repos/$repo/releases/latest").GetAwaiter().GetResult()
        if ([int]$resp.StatusCode -eq 200) {
          $rel = ($resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()) | ConvertFrom-Json
          $latestVer = ([string]$rel.tag_name) -replace '^[vV]', ''
          $asset = $rel.assets | Where-Object { $_.name -match '^Nedjem-v[\d.]+\.zip$' } | Select-Object -First 1
          if ($asset -and (Compare-Semver $latestVer $curVer) -gt 0) {
            Set-BootStatus "Updating Nedjem to v$latestVer..." 30 'Applying automatic update from GitHub...'
            & $updatePs1 -Silent -NoRelaunch | Out-Null
            if ($LASTEXITCODE -eq 0) {
              $selfScript = Join-Path $AppDir 'Start_Nedjem_Silent.ps1'
              & $selfScript -Headless:$Headless -KeepAlive:$KeepAlive -SkipAutoUpdate -TerminalMode:$TerminalMode -AutoInstall:$AutoInstall
              exit $LASTEXITCODE
            }
          }
        }
      } finally {
        $uc.Dispose()
        $uh.Dispose()
      }
    } catch {}
  }
}

$env:http_proxy = ''
$env:https_proxy = ''
$env:HTTP_PROXY = ''
$env:HTTPS_PROXY = ''
$env:NO_PROXY = '127.0.0.1,localhost'

function Test-LocalPort([int]$Port) {
  return [bool](Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue)
}

function Wait-LocalHttp([string]$Url, [string]$RequiredMatch, [int]$TimeoutSeconds) {
  $handler = New-Object System.Net.Http.HttpClientHandler
  $handler.UseProxy = $false
  $client = New-Object System.Net.Http.HttpClient($handler)
  $client.Timeout = [TimeSpan]::FromSeconds(2)
  $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
  try {
    while ((Get-Date) -lt $deadline) {
      try {
        $resp = $client.GetAsync($Url).GetAwaiter().GetResult()
        if ([int]$resp.StatusCode -eq 200) {
          if (-not $RequiredMatch) { return $true }
          $body = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
          if ($body -match $RequiredMatch) { return $true }
        }
      } catch {}
      Start-Sleep -Seconds 1
    }
    return $false
  } finally {
    $client.Dispose()
    $handler.Dispose()
  }
}

function Get-HardwareKoboldFlags {
  $ramBytes = (Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory
  $ramGB = if ($ramBytes) { [math]::Round($ramBytes / 1GB, 2) } else { 8 }
  $cores = [Environment]::ProcessorCount
  if ($ramGB -le 9 -or $cores -le 4) {
    return @{ Threads = 2; BlasThreads = 4; Batch = 256 }
  }
  $threads = [Math]::Min(6, [Math]::Max(2, [int][Math]::Floor($cores / 2)))
  $blas = [Math]::Min(8, $cores)
  return @{ Threads = $threads; BlasThreads = $blas; Batch = 256 }
}

$ggufPath = Resolve-GgufModel
$koboldExe = Join-Path $RootDir 'koboldcpp-oldpc.exe'
$nodeExe = Join-Path $RootDir 'runtime\node\node.exe'
$serverMjs = Join-Path $RootDir 'bridge\server.mjs'
$stopBat = Join-Path $AppDir 'Stop_Nedjem.bat'

if (-not (Test-LocalPort 5001)) {
  Set-BootStatus 'Loading Qwen3.5-0.8B offline engine...' 45 'Running quietly with low-RAM protection...'
  $hw = Get-HardwareKoboldFlags
  $koboldArgs = @(
    '--model', "`"$ggufPath`"",
    '--skiplauncher',
    '--noavx2',
    '--usecpu',
    '--gpulayers', '0',
    '--threads', $hw.Threads,
    '--blasthreads', $hw.BlasThreads,
    '--blasbatchsize', $hw.Batch,
    '--contextsize', '4096',
    '--flashattention',
    '--quantkv', '1',
    '--port', '5001'
  ) -join ' '
  $kp = Start-Process -FilePath $koboldExe -ArgumentList $koboldArgs -WorkingDirectory $RootDir -WindowStyle Hidden `
    -RedirectStandardOutput (Join-Path $TmpDir 'kobold.log') `
    -RedirectStandardError (Join-Path $TmpDir 'kobold.err.log') -PassThru
  if ($kp -and -not $kp.HasExited) {
    try { $kp.PriorityClass = 'BelowNormal' } catch {}
  }
}

if (-not (Wait-LocalHttp 'http://127.0.0.1:5001/api/v1/model' '' 150)) {
  [System.Console]::Error.WriteLine('[ERROR] KoboldCpp failed to respond on port 5001 within 150s.')
  exit 1
}

if (-not (Test-LocalPort 5050)) {
  Set-BootStatus 'Connecting 3 MCP servers...' 82 'Starting Nedjem bridge & sandbox...'
  $np = Start-Process -FilePath $nodeExe -ArgumentList "`"$serverMjs`"" -WorkingDirectory $RootDir -WindowStyle Hidden `
    -RedirectStandardOutput (Join-Path $TmpDir 'bridge.log') `
    -RedirectStandardError (Join-Path $TmpDir 'bridge.err.log') -PassThru
  if ($np -and -not $np.HasExited) {
    try { $np.PriorityClass = 'BelowNormal' } catch {}
  }
}

if (-not (Wait-LocalHttp 'http://127.0.0.1:5050/api/health' '"ok"\s*:\s*true' 30)) {
  [System.Console]::Error.WriteLine('[ERROR] Nedjem Bridge failed to respond on port 5050 within 30s.')
  exit 1
}

Clear-BootStatus

if ($Headless) {
  exit 0
}

$browserCandidates = @(
  "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
  "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe",
  "$env:LOCALAPPDATA\BraveSoftware\Brave-Browser\Application\brave.exe",
  "$env:ProgramFiles\BraveSoftware\Brave-Browser\Application\brave.exe"
)
$browserExe = $browserCandidates | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1

$appUrl = 'http://127.0.0.1:5050'
if ($browserExe) {
  Start-Process -FilePath $browserExe -ArgumentList "--app=$appUrl --user-data-dir=`"$AppDataDir`"" | Out-Null
} else {
  Start-Process -FilePath $appUrl | Out-Null
}

if ($KeepAlive -or -not $browserExe -or -not $fastCfg.autoReclaimRam) {
  exit 0
}

function Test-NedjemWindowAlive {
  $escapedProfile = [regex]::Escape($AppDataDir)
  $procs = Get-CimInstance Win32_Process -Filter "Name='msedge.exe' OR Name='brave.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -match $escapedProfile }
  return [bool]$procs
}

$seenWindow = $false
$waitDeadline = (Get-Date).AddSeconds(20)
while ((Get-Date) -lt $waitDeadline) {
  if (Test-NedjemWindowAlive) { $seenWindow = $true; break }
  Start-Sleep -Seconds 1
}

if ($seenWindow) {
  while ($true) {
    Start-Sleep -Seconds 4
    if (-not (Test-NedjemWindowAlive)) {
      Start-Sleep -Seconds 5
      if (-not (Test-NedjemWindowAlive) -and -not (Test-Path -LiteralPath (Join-Path $TmpDir 'update.zip'))) {
        if (Test-Path -LiteralPath $stopBat) {
          Start-Process -FilePath 'cmd.exe' -ArgumentList "/c `"$stopBat`"" -WindowStyle Hidden -Wait | Out-Null
        }
        break
      }
    }
  }
}

exit 0
