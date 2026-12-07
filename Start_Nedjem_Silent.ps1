param(
  [switch]$Headless,
  [switch]$KeepAlive
)

$ErrorActionPreference = 'SilentlyContinue'
Add-Type -AssemblyName System.Net.Http

$RootDir = Split-Path -Parent $MyInvocation.MyCommand.Path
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
$env:http_proxy = ''
$env:https_proxy = ''
$env:HTTP_PROXY = ''
$env:HTTPS_PROXY = ''
$env:NO_PROXY = '127.0.0.1,localhost'

function Resolve-GgufModel {
  $peakiq = Join-Path $RootDir 'qwen3.5-0.8b-peakiq-Q4_K_M.gguf'
  if (Test-Path -LiteralPath $peakiq) { return $peakiq }
  $base = Join-Path $RootDir 'Huihui-Qwen3.5-0.8B-abliterated.Q4_K_M.gguf'
  if (Test-Path -LiteralPath $base) { return $base }
  $first = Get-ChildItem -LiteralPath $RootDir -Filter '*.gguf' -File | Select-Object -First 1
  if ($first) { return $first.FullName }
  return $null
}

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
$stopBat = Join-Path $RootDir 'Stop_Nedjem.bat'

if (-not $ggufPath -or -not (Test-Path -LiteralPath $koboldExe) -or -not (Test-Path -LiteralPath $nodeExe) -or -not (Test-Path -LiteralPath $serverMjs)) {
  [System.Console]::Error.WriteLine('[ERROR] Missing Nedjem binaries or GGUF model. Run Install_Nedjem.bat first.')
  exit 1
}

if (-not (Test-LocalPort 5001)) {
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

if (-not (Wait-LocalHttp 'http://127.0.0.1:5001/api/v1/model' '' 120)) {
  [System.Console]::Error.WriteLine('[ERROR] KoboldCpp failed to respond on port 5001 within 120s.')
  exit 1
}

if (-not (Test-LocalPort 5050)) {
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

if ($Headless) {
  exit 0
}

$browserCandidates = @(
  "$env:ProgramFiles(x86)\Microsoft\Edge\Application\msedge.exe",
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

if ($KeepAlive -or -not $browserExe) {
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
