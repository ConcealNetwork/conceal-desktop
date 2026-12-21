param(
  [string]$OutDir = "C:\local\openssl-1.1.1w-x64",
  [string]$Version = "1.1.1w",
  [string]$ExpectedSha256 = "cf3098950cb4d853ad95c0841f1f9c6d3dc102dccfcacd521d93925208b76ac8",
  [string]$Url = "https://github.com/openssl/openssl/releases/download/OpenSSL_1_1_1w/openssl-1.1.1w.tar.gz",
  [string]$FallbackUrl = "https://www.openssl.org/source/old/1.1.1/openssl-1.1.1w.tar.gz",
  [string]$PerlPath = "C:\Strawberry\perl\bin\perl.exe"
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

if (!(Test-Path $PerlPath)) {
  throw "Strawberry Perl not found at '$PerlPath'. Install Strawberry Perl and retry."
}
$perlDir = Split-Path -Parent $PerlPath

$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
if (!(Test-Path $vswhere)) {
  throw "vswhere.exe not found at '$vswhere'."
}
$vsPath = (& $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath | Select-Object -First 1)
if ([string]::IsNullOrWhiteSpace($vsPath)) {
  throw "Visual Studio with MSVC x64 tools not found."
}
$vcvars = Join-Path $vsPath "VC\Auxiliary\Build\vcvars64.bat"
if (!(Test-Path $vcvars)) {
  throw "vcvars64.bat not found at '$vcvars'."
}

function Find-NasmDir {
  $cmd = Get-Command nasm.exe -ErrorAction SilentlyContinue
  if ($cmd) { return (Split-Path -Parent $cmd.Source) }
  foreach ($candidate in @("C:\Program Files\NASM", "${env:ProgramFiles(x86)}\NASM", "C:\ProgramData\chocolatey\bin")) {
    if (Test-Path (Join-Path $candidate "nasm.exe")) { return $candidate }
  }
  return $null
}

$nasmDir = Find-NasmDir
if (-not $nasmDir) {
  if (!(Get-Command choco.exe -ErrorAction SilentlyContinue)) {
    throw "NASM not found and Chocolatey (choco.exe) is unavailable. Install NASM and retry."
  }
  Write-Host "Installing NASM via Chocolatey..."
  & choco.exe install nasm --no-progress -y
  if ($LASTEXITCODE -ne 0) {
    throw "Failed to install NASM (exit code $LASTEXITCODE)."
  }
  $nasmDir = Find-NasmDir
  if (-not $nasmDir) {
    throw "NASM still not found after Chocolatey installation."
  }
}

# Keep Strawberry Perl and NASM ahead of Git/MSYS tools, and drop Strawberry's C toolchain from PATH.
$cleanPath = ($env:Path -split ';' | Where-Object {
  $_ -and ($_ -notmatch '^[A-Za-z]:\\Strawberry\\c\\bin\\?$')
}) -join ';'
$env:Path = "$perlDir;$nasmDir;$cleanPath"

$tempBase = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { $env:TEMP }
$work = Join-Path $tempBase "openssl-$Version-build"
$srcRoot = Join-Path $work "src"
$archive = Join-Path $work "openssl-$Version.tar.gz"

if (Test-Path $work) {
  Remove-Item -Path $work -Recurse -Force
}
New-Item -ItemType Directory -Force -Path $work, $srcRoot, $OutDir | Out-Null
$OutDir = (Resolve-Path $OutDir).Path

$urls = @($Url)
if (-not [string]::IsNullOrWhiteSpace($FallbackUrl)) {
  $urls += $FallbackUrl
}

$downloaded = $false
foreach ($u in $urls) {
  try {
    Write-Host "Downloading OpenSSL $Version from $u ..."
    Invoke-WebRequest -Uri $u -OutFile $archive -UseBasicParsing
    $downloaded = $true
    break
  } catch {
    Write-Warning "Download failed from ${u}: $_"
  }
}
if (-not $downloaded) {
  throw "Failed to download openssl-$Version.tar.gz from all configured URLs."
}

$expected = $ExpectedSha256.Trim().ToLowerInvariant()
$actual = (Get-FileHash -Path $archive -Algorithm SHA256).Hash.ToLowerInvariant()
Write-Host "Tarball SHA-256: $actual"
if ($actual -ne $expected) {
  Remove-Item -Path $archive -Force -ErrorAction SilentlyContinue
  throw "OpenSSL tarball SHA-256 mismatch! Expected: $expected, Actual: $actual"
}

$tar = Join-Path $env:SystemRoot "System32\tar.exe"
if (!(Test-Path $tar)) {
  throw "Windows tar.exe not found at '$tar'."
}

Write-Host "Extracting openssl-$Version.tar.gz..."
& $tar -xzf $archive -C $srcRoot
if ($LASTEXITCODE -ne 0) {
  throw "tar extraction failed (exit code $LASTEXITCODE)."
}

$src = Join-Path $srcRoot "openssl-$Version"
if (!(Test-Path (Join-Path $src "Configure"))) {
  throw "Expected OpenSSL source directory not found at '$src'."
}

$buildCmd = Join-Path $work "build.cmd"
$cmdLines = @(
  "@echo off",
  "call `"$vcvars`"",
  "if errorlevel 1 exit /b 1",
  "cd /d `"$src`"",
  "if errorlevel 1 exit /b 1",
  "where perl",
  "where nasm",
  "nasm -v",
  "`"$PerlPath`" Configure VC-WIN64A shared no-tests",
  "if errorlevel 1 exit /b 1",
  "nmake build_libs",
  "if errorlevel 1 exit /b 1",
  "dumpbin /dependents libssl-1_1-x64.dll",
  "if errorlevel 1 exit /b 1",
  "dumpbin /dependents libcrypto-1_1-x64.dll",
  "if errorlevel 1 exit /b 1"
)
Set-Content -Path $buildCmd -Value $cmdLines -Encoding Ascii

Write-Host "Building OpenSSL $Version (VC-WIN64A)..."
& cmd.exe /d /c $buildCmd
if ($LASTEXITCODE -ne 0) {
  throw "OpenSSL build failed (exit code $LASTEXITCODE)."
}

foreach ($dll in @("libssl-1_1-x64.dll", "libcrypto-1_1-x64.dll")) {
  $built = Join-Path $src $dll
  if (!(Test-Path $built)) {
    throw "Expected OpenSSL output missing: $built"
  }
  $dest = Join-Path $OutDir $dll
  Copy-Item -Path $built -Destination $dest -Force
  $info = (Get-Item $dest).VersionInfo
  $hash = (Get-FileHash -Path $dest -Algorithm SHA256).Hash.ToLowerInvariant()
  Write-Host "Built $dll | FileVersion=$($info.FileVersion) | ProductVersion=$($info.ProductVersion) | SHA256=$hash"
}

Remove-Item -Path $work -Recurse -Force -ErrorAction SilentlyContinue
