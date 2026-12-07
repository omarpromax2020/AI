$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Net.Http
Add-Type -AssemblyName System.IO.Compression.FileSystem

$AppDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RootDir = Split-Path -Parent $AppDir
$TmpDir = Join-Path $RootDir 'tmp'
if (-not (Test-Path -LiteralPath $TmpDir)) { New-Item -ItemType Directory -Path $TmpDir -Force | Out-Null }

$coreDll = Join-Path $AppDir 'Microsoft.Web.WebView2.Core.dll'
$winFormsDll = Join-Path $AppDir 'Microsoft.Web.WebView2.WinForms.dll'
$loaderDll = Join-Path $AppDir 'WebView2Loader.dll'

if (-not (Test-Path -LiteralPath $coreDll) -or -not (Test-Path -LiteralPath $winFormsDll) -or -not (Test-Path -LiteralPath $loaderDll)) {
  $client = New-Object System.Net.Http.HttpClient
  $client.Timeout = [TimeSpan]::FromMinutes(5)
  $client.DefaultRequestHeaders.UserAgent.ParseAdd('NedjemBuild/1.0')
  $nupkg = Join-Path $TmpDir 'webview2.nupkg'
  $extractDir = Join-Path $TmpDir 'wv2-extract'
  try {
    $idx = $client.GetStringAsync('https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/index.json').GetAwaiter().GetResult() | ConvertFrom-Json
    $ver = $idx.versions | Where-Object { $_ -notmatch '-' } | Select-Object -Last 1
    if (-not $ver) { $ver = '1.0.4370.26' }
    Write-Host "[Nedjem] Downloading Microsoft.Web.WebView2 $ver ..."
    $url = "https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/$ver/microsoft.web.webview2.$ver.nupkg"
    $bytes = $client.GetByteArrayAsync($url).GetAwaiter().GetResult()
    [System.IO.File]::WriteAllBytes($nupkg, $bytes)
  } finally {
    $client.Dispose()
  }

  if (Test-Path -LiteralPath $extractDir) { Remove-Item -LiteralPath $extractDir -Recurse -Force }
  [System.IO.Compression.ZipFile]::ExtractToDirectory($nupkg, $extractDir)

  Copy-Item -LiteralPath (Join-Path $extractDir 'lib\net462\Microsoft.Web.WebView2.Core.dll') -Destination $coreDll -Force
  Copy-Item -LiteralPath (Join-Path $extractDir 'lib\net462\Microsoft.Web.WebView2.WinForms.dll') -Destination $winFormsDll -Force
  Copy-Item -LiteralPath (Join-Path $extractDir 'runtimes\win-x64\native\WebView2Loader.dll') -Destination $loaderDll -Force

  Remove-Item -LiteralPath $nupkg -Force -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath $extractDir -Recurse -Force -ErrorAction SilentlyContinue
  Write-Host '[Nedjem] Extracted WebView2 runtime DLLs into app\.'
}

$cscExe = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $cscExe)) { throw "csc.exe not found at $cscExe" }

$csFile = Join-Path $AppDir 'NedjemHost.cs'
$outExe = Join-Path $RootDir 'Nedjem.exe'

& $cscExe /nologo /target:winexe /platform:x64 /optimize+ `
  "/out:$outExe" `
  "/reference:$coreDll" `
  "/reference:$winFormsDll" `
  /reference:System.dll `
  /reference:System.Drawing.dll `
  /reference:System.Windows.Forms.dll `
  "$csFile"

if ($LASTEXITCODE -ne 0) { throw "csc.exe compilation failed with exit code $LASTEXITCODE" }
Write-Host ("[Nedjem] Built native app: {0} ({1:N2} KB)" -f $outExe, ((Get-Item -LiteralPath $outExe).Length / 1KB))
