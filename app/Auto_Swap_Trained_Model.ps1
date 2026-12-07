$ErrorActionPreference = 'SilentlyContinue'
$AppDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RootDir = Split-Path -Parent $AppDir
$targetFileName = 'qwen3.5-0.8b-peakiq-Q4_K_M.gguf'
$destPath = Join-Path $RootDir $targetFileName
$tmpDir = Join-Path $RootDir 'tmp'
if (-not (Test-Path -LiteralPath $tmpDir)) { New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null }
$logPath = Join-Path $tmpDir 'autoswap.log'
$stopBat = Join-Path $AppDir 'Stop_Nedjem.bat'
$vbsPath = Join-Path $AppDir 'Launch_Nedjem.vbs'

function Get-BravePerson1DownloadDir {
  $localState = "$env:LOCALAPPDATA\BraveSoftware\Brave-Browser\User Data\Local State"
  if (-not (Test-Path -LiteralPath $localState)) { return $null }
  try {
    $ls = Get-Content -LiteralPath $localState -Raw | ConvertFrom-Json
    $profileFolder = $null
    foreach ($prop in $ls.profile.info_cache.PSObject.Properties) {
      if ($prop.Value.name -and $prop.Value.name.Trim() -ieq 'Person 1') {
        $profileFolder = $prop.Name
        break
      }
    }
    if (-not $profileFolder) { return $null }
    $prefsPath = "$env:LOCALAPPDATA\BraveSoftware\Brave-Browser\User Data\$profileFolder\Preferences"
    if (-not (Test-Path -LiteralPath $prefsPath)) { return $null }
    $prefs = Get-Content -LiteralPath $prefsPath -Raw | ConvertFrom-Json
    $dir = $prefs.download.default_directory
    if ($dir -and (Test-Path -LiteralPath $dir)) { return $dir }
  } catch {}
  return $null
}

function Write-SwapLog($msg) {
  $ts = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
  Add-Content -LiteralPath $logPath -Value "[$ts] $msg"
}

Write-SwapLog "Auto-swap watcher started (Root: $RootDir)."

while ($true) {
  $dirs = New-Object System.Collections.Generic.List[string]
  $braveDl = Get-BravePerson1DownloadDir
  if ($braveDl) { $dirs.Add($braveDl) }
  $userDl = "$env:USERPROFILE\Downloads"
  if (Test-Path -LiteralPath $userDl) { $dirs.Add($userDl) }
  if (Test-Path -LiteralPath $tmpDir) { $dirs.Add($tmpDir) }

  $foundFile = $null
  foreach ($d in ($dirs | Select-Object -Unique)) {
    $candidate = Join-Path $d $targetFileName
    $partialCr = "$candidate.crdownload"
    $partialTmp = "$candidate.tmp"
    if ((Test-Path -LiteralPath $candidate) -and -not (Test-Path -LiteralPath $partialCr) -and -not (Test-Path -LiteralPath $partialTmp)) {
      $item = Get-Item -LiteralPath $candidate
      if ($item.Length -gt 300MB) {
        $foundFile = $item
        break
      }
    }
  }

  if ($foundFile) {
    $len1 = $foundFile.Length
    Start-Sleep -Seconds 5
    $foundFile.Refresh()
    $len2 = $foundFile.Length
    if ($len2 -eq $len1 -and $len2 -gt 300MB) {
      Write-SwapLog "Detected completed download: $($foundFile.FullName) ($([math]::Round($len2/1MB,2)) MB)"
      Move-Item -LiteralPath $foundFile.FullName -Destination $destPath -Force
      Write-SwapLog "Moved model to $destPath"

      & cmd.exe /c "`"$stopBat`""
      Start-Sleep -Seconds 2

      & wscript.exe $vbsPath
      Write-SwapLog 'Launched Nedjem silently with newly trained PeakIQ model. Exiting watcher.'
      exit 0
    }
  }

  Start-Sleep -Seconds 10
}
