param(
  [Parameter(Mandatory = $true)]
  [string]$Version,
  [string]$Notes = 'Nedjem release',
  [switch]$PackageOnly,
  [switch]$IncludeFullOffline
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Net.Http
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$Version = $Version -replace '^[vV]', ''
if ($Version -notmatch '^\d+\.\d+\.\d+([-.][a-zA-Z0-9]+)?$') {
  throw "Invalid semantic version: '$Version' (expected X.Y.Z)"
}

$AppDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RootDir = Split-Path -Parent $AppDir
$TmpDir = Join-Path $RootDir 'tmp'
if (-not (Test-Path -LiteralPath $TmpDir)) { New-Item -ItemType Directory -Path $TmpDir -Force | Out-Null }

$versionPath = Join-Path $RootDir 'version.json'
$meta = if (Test-Path -LiteralPath $versionPath) {
  Get-Content -LiteralPath $versionPath -Raw | ConvertFrom-Json
} else {
  [PSCustomObject]@{ name = 'Nedjem'; version = $Version; repo = 'omarpromax2020/AI' }
}
$meta.version = $Version
$repo = [string]$meta.repo
Set-Content -LiteralPath $versionPath -Value ($meta | ConvertTo-Json -Depth 4) -Encoding UTF8

$desktopRelFiles = @(
  '.gitignore', 'LICENSE', 'README.md', 'version.json',
  'Nedjem.exe', 'Nedjem.exe.config', 'Nedjem_Terminal.bat',
  'app\NedjemHost.cs', 'app\Build_Nedjem_Exe.ps1',
  'app\Microsoft.Web.WebView2.Core.dll', 'app\Microsoft.Web.WebView2.WinForms.dll', 'app\WebView2Loader.dll',
  'app\Launch_Nedjem.vbs', 'app\Start_Nedjem_Silent.ps1', 'app\Start_Nedjem.bat', 'app\Stop_Nedjem.bat',
  'app\nedjem.cmd', 'app\system_prompt.txt',
  'app\Install_Nedjem.ps1', 'app\Update_Nedjem.ps1', 'app\Publish_Update.ps1',
  'app\Auto_Swap_Trained_Model.ps1', 'app\Watch_Trained_Model.bat',
  'training\Colab_Train_PeakIQ_Qwen3.5_0.8B.ipynb',
  'bridge\server.mjs', 'bridge\index.html', 'bridge\qwen-cli.mjs', 'bridge\package.json', 'bridge\package-lock.json'
)

$terminalRelFiles = @(
  '.gitignore', 'LICENSE', 'README.md', 'version.json',
  'Nedjem_Terminal.bat',
  'app\Start_Nedjem_Silent.ps1', 'app\Start_Nedjem.bat', 'app\Stop_Nedjem.bat',
  'app\nedjem.cmd', 'app\system_prompt.txt',
  'app\Install_Nedjem.ps1', 'app\Update_Nedjem.ps1',
  'app\Auto_Swap_Trained_Model.ps1', 'app\Watch_Trained_Model.bat',
  'training\Colab_Train_PeakIQ_Qwen3.5_0.8B.ipynb',
  'bridge\server.mjs', 'bridge\qwen-cli.mjs', 'bridge\package.json', 'bridge\package-lock.json'
)

function Test-RepoSecretLeak([string[]]$RelPaths) {
  $secretPatterns = @('ghp_[A-Za-z0-9]{20,}', 'github_pat_[A-Za-z0-9_]{20,}', 'AIza[0-9A-Za-z_-]{25,}', 'sk-[A-Za-z0-9]{20,}')
  foreach ($rel in $RelPaths) {
    if ($rel -match '\.(exe|dll|png|zip)$') { continue }
    $full = Join-Path $RootDir $rel
    if (-not (Test-Path -LiteralPath $full)) { continue }
    $raw = Get-Content -LiteralPath $full -Raw -ErrorAction SilentlyContinue
    if (-not $raw) { continue }
    foreach ($pat in $secretPatterns) {
      if ($raw -match $pat) {
        throw "SECRET LEAK GUARD BLOCKED: pattern '$pat' matched inside $rel"
      }
    }
  }
  $gitExe = 'D:\Git\cmd\git.exe'
  if ((Test-Path -LiteralPath (Join-Path $RootDir '.git')) -and (Test-Path -LiteralPath $gitExe)) {
    $remotes = & $gitExe -C $RootDir remote -v 2>$null
    foreach ($line in $remotes) {
      if ($line -match 'https?://[^/\s]+@') {
        throw "SECRET LEAK GUARD BLOCKED: credentials found in git remote: $line"
      }
    }
  }
}

function Add-ZipFileEntry($Archive, [string]$FullPath, [string]$EntryName, $Level) {
  $norm = $EntryName.Replace('\', '/')
  [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($Archive, $FullPath, $norm, $Level) | Out-Null
}

function New-NedjemZip([string]$ZipPath, [string[]]$RelFiles, [switch]$FullOffline) {
  if (Test-Path -LiteralPath $ZipPath) { Remove-Item -LiteralPath $ZipPath -Force }
  $level = if ($FullOffline) { [System.IO.Compression.CompressionLevel]::Fastest } else { [System.IO.Compression.CompressionLevel]::Optimal }
  $archive = [System.IO.Compression.ZipFile]::Open($ZipPath, [System.IO.Compression.ZipArchiveMode]::Create)
  try {
    foreach ($rel in $RelFiles) {
      $full = Join-Path $RootDir $rel
      if (Test-Path -LiteralPath $full -PathType Leaf) {
        Add-ZipFileEntry $archive $full $rel $level
      }
    }
    if ($FullOffline) {
      $kobold = Join-Path $RootDir 'koboldcpp-oldpc.exe'
      if (Test-Path -LiteralPath $kobold) { Add-ZipFileEntry $archive $kobold 'koboldcpp-oldpc.exe' $level }
      Get-ChildItem -LiteralPath $RootDir -Filter '*.gguf' -File | ForEach-Object {
        Add-ZipFileEntry $archive $_.FullName $_.Name $level
      }
      foreach ($dirRel in @('runtime', 'bridge\node_modules')) {
        $dirFull = Join-Path $RootDir $dirRel
        if (-not (Test-Path -LiteralPath $dirFull)) { continue }
        Get-ChildItem -LiteralPath $dirFull -Recurse -File | ForEach-Object {
          $entryRel = $_.FullName.Substring($RootDir.TrimEnd('\').Length + 1)
          Add-ZipFileEntry $archive $_.FullName $entryRel $level
        }
      }
    }
  } finally {
    $archive.Dispose()
  }
}

Test-RepoSecretLeak ($desktopRelFiles | Select-Object -Unique)

$desktopZip = Join-Path $TmpDir "Nedjem-v$Version.zip"
$terminalZip = Join-Path $TmpDir "Nedjem-Terminal-v$Version.zip"
New-NedjemZip -ZipPath $desktopZip -RelFiles $desktopRelFiles
New-NedjemZip -ZipPath $terminalZip -RelFiles $terminalRelFiles

$builtAssets = @($desktopZip, $terminalZip)
if ($IncludeFullOffline) {
  $offlineZip = Join-Path $TmpDir "Nedjem-v$Version-Full-Offline.zip"
  New-NedjemZip -ZipPath $offlineZip -RelFiles $desktopRelFiles -FullOffline
  $builtAssets += $offlineZip
}

foreach ($a in $builtAssets) {
  $sz = (Get-Item -LiteralPath $a).Length / 1MB
  Write-Host ("[Nedjem] Packaged {0} ({1:N2} MB)" -f $a, $sz)
}

if ($PackageOnly) {
  exit 0
}

$token = $env:GH_TOKEN
$basicHeader = $null

try {
  if ([string]::IsNullOrWhiteSpace($token)) {
    $sec = Read-Host 'Enter GitHub Personal Access Token (input hidden)' -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
    try {
      $token = [Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr)
    } finally {
      [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    }
  }
  if ([string]::IsNullOrWhiteSpace($token)) { throw 'GitHub token is required to publish.' }

  $basicToken = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("x-access-token:$token"))
  $basicHeader = "Authorization: Basic $basicToken"

  $gitExe = 'D:\Git\cmd\git.exe'
  if (-not (Test-Path -LiteralPath $gitExe)) { throw "git.exe not found at $gitExe" }

  & $gitExe -C $RootDir add -A
  $pending = & $gitExe -C $RootDir status --porcelain
  if ($pending) {
    & $gitExe -C $RootDir commit -m "release: Nedjem v$Version"
    if ($LASTEXITCODE -ne 0) { throw 'git commit failed.' }
  }
  & $gitExe -C $RootDir tag -f "v$Version"
  if ($LASTEXITCODE -ne 0) { throw 'git tag failed.' }

  & $gitExe -C $RootDir -c credential.helper= -c "http.extraHeader=$basicHeader" push origin main
  if ($LASTEXITCODE -ne 0) { throw 'git push origin main failed.' }
  & $gitExe -C $RootDir -c credential.helper= -c "http.extraHeader=$basicHeader" push origin "v$Version" --force
  if ($LASTEXITCODE -ne 0) { throw "git push tag v$Version failed." }

  $apiClient = New-Object System.Net.Http.HttpClient
  $apiClient.Timeout = [TimeSpan]::FromMinutes(20)
  $apiClient.DefaultRequestHeaders.UserAgent.ParseAdd("Nedjem-Publisher/$Version")
  $apiClient.DefaultRequestHeaders.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue('Bearer', $token)
  $apiClient.DefaultRequestHeaders.Accept.ParseAdd('application/vnd.github+json')

  try {
    $relResp = $apiClient.GetAsync("https://api.github.com/repos/$repo/releases/tags/v$Version").GetAwaiter().GetResult()
    if ([int]$relResp.StatusCode -eq 200) {
      $releaseObj = ($relResp.Content.ReadAsStringAsync().GetAwaiter().GetResult()) | ConvertFrom-Json
    } else {
      $relBody = @{
        tag_name = "v$Version"
        target_commitish = 'main'
        name = "Nedjem v$Version"
        body = $Notes
        draft = $false
        prerelease = $false
      } | ConvertTo-Json
      $createContent = New-Object System.Net.Http.StringContent($relBody, [Text.Encoding]::UTF8, 'application/json')
      $createResp = $apiClient.PostAsync("https://api.github.com/repos/$repo/releases", $createContent).GetAwaiter().GetResult()
      if (-not $createResp.IsSuccessStatusCode) {
        $errTxt = $createResp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        throw "Failed to create GitHub Release: HTTP $([int]$createResp.StatusCode) $errTxt"
      }
      $releaseObj = ($createResp.Content.ReadAsStringAsync().GetAwaiter().GetResult()) | ConvertFrom-Json
    }

    $uploadBase = ([string]$releaseObj.upload_url) -replace '\{\?.*\}$', ''
    $existingAssets = @($releaseObj.assets)

    foreach ($assetPath in $builtAssets) {
      $assetName = Split-Path -Leaf $assetPath
      $dup = $existingAssets | Where-Object { $_.name -eq $assetName } | Select-Object -First 1
      if ($dup) {
        $apiClient.DeleteAsync("https://api.github.com/repos/$repo/releases/assets/$($dup.id)").GetAwaiter().GetResult() | Out-Null
      }
      $fs = [System.IO.File]::OpenRead($assetPath)
      try {
        $sc = New-Object System.Net.Http.StreamContent($fs)
        $sc.Headers.ContentType = New-Object System.Net.Http.Headers.MediaTypeHeaderValue('application/zip')
        $upUrl = "${uploadBase}?name=$([Uri]::EscapeDataString($assetName))"
        $upResp = $apiClient.PostAsync($upUrl, $sc).GetAwaiter().GetResult()
        if (-not $upResp.IsSuccessStatusCode) {
          $upErr = $upResp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
          throw "Asset upload failed for ${assetName}: HTTP $([int]$upResp.StatusCode) $upErr"
        }
        Write-Host "[Nedjem] Uploaded asset: $assetName"
      } finally {
        $fs.Dispose()
      }
    }
    Write-Host "[Nedjem] Published release v${Version}: $($releaseObj.html_url)"
  } finally {
    $apiClient.Dispose()
  }

  foreach ($a in $builtAssets) {
    Remove-Item -LiteralPath $a -Force -ErrorAction SilentlyContinue
  }
} finally {
  $token = $null
  $basicHeader = $null
  $basicToken = $null
}
