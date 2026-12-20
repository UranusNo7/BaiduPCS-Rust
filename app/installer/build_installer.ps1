#Requires -Version 5.1
<#
.SYNOPSIS
  Builds the BaiduPCS Windows installer (Inno Setup 6) from a release build.

.DESCRIPTION
  Reads the application version from app/pubspec.yaml (e.g. "1.0.0+1" -> 1.0.0),
  optionally runs `flutter build windows --release`, checks the expected release
  artifacts, then compiles installer/baidupcs.iss with ISCC.exe into
  app/build/installer/BaiduPCS-Setup-<version>.exe.

  Inno Setup 6 must be installed (ISCC.exe is auto-detected from PATH,
  %LOCALAPPDATA%\Programs\Inno Setup 6, Program Files). Install it with:
    winget install --id JRSoftware.InnoSetup -e --silent --accept-package-agreements --accept-source-agreements
  or from the official site https://jrsoftware.org/isdl.php.

.PARAMETER SkipReleaseBuild
  Reuse the existing build\windows\x64\runner\Release output.

.PARAMETER IsccPath
  Explicit path to ISCC.exe when auto-detection is not desired.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File installer\build_installer.ps1
#>
[CmdletBinding()]
param(
  [switch]$SkipReleaseBuild,
  [string]$IsccPath
)

$ErrorActionPreference = 'Stop'
$appDir = Split-Path -Parent $PSScriptRoot
$installerDir = $PSScriptRoot

function Find-Iscc {
  param([string]$Explicit)
  if ($Explicit) {
    if (Test-Path -LiteralPath $Explicit) { return (Resolve-Path -LiteralPath $Explicit).Path }
    throw "ISCC.exe not found at -IsccPath '$Explicit'."
  }
  $candidates = @(
    (Join-Path $env:LOCALAPPDATA 'Programs\Inno Setup 6\ISCC.exe'),
    (Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6\ISCC.exe'),
    (Join-Path $env:ProgramFiles 'Inno Setup 6\ISCC.exe')
  ) | Where-Object { $_ -and (Test-Path -LiteralPath $_) }
  if ($candidates) { return ($candidates | Select-Object -First 1) }
  $cmd = Get-Command 'ISCC.exe' -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  throw 'ISCC.exe (Inno Setup 6) was not found. Install it from https://jrsoftware.org/isdl.php or winget (JRSoftware.InnoSetup).'
}

Push-Location -LiteralPath $appDir
try {
  $pubspec = Get-Content -LiteralPath (Join-Path $appDir 'pubspec.yaml') -Raw
  if ($pubspec -notmatch '(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)(?:\+[0-9A-Za-z.-]+)?\s*$') {
    throw 'Could not parse the application version from app/pubspec.yaml.'
  }
  $version = $Matches[1]

  $iscc = Find-Iscc -Explicit $IsccPath
  Write-Host "App version: $version"
  Write-Host "ISCC:        $iscc"

  if (-not $SkipReleaseBuild) {
    Write-Host 'Running flutter build windows --release ...'
    & flutter build windows --release
    if ($LASTEXITCODE -ne 0) { throw "flutter build windows --release failed with exit code $LASTEXITCODE." }
  }

  $releaseDir = Join-Path $appDir 'build\windows\x64\runner\Release'
  $required = @(
    'baidupcs_app.exe',
    'flutter_windows.dll',
    'pcs_bridge.dll',
    'desktop_drop_plugin.dll',
    'local_notifier_plugin.dll',
    'window_manager_plugin.dll',
    'tray_manager_plugin.dll',
    'windows_single_instance_plugin.dll',
    'data\flutter_assets\assets\tray.ico'
  )
  foreach ($relative in $required) {
    $full = Join-Path $releaseDir $relative
    if (-not (Test-Path -LiteralPath $full)) {
      throw "Missing release artifact: $full. Run 'flutter build windows --release' first."
    }
  }

  $outDir = Join-Path $appDir 'build\installer'
  New-Item -ItemType Directory -Force -Path $outDir | Out-Null
  $iss = Join-Path $installerDir 'baidupcs.iss'
  Write-Host "Compiling installer from $iss ..."
  & $iscc "/DMyAppVersion=$version" $iss
  if ($LASTEXITCODE -ne 0) { throw "ISCC failed with exit code $LASTEXITCODE." }

  $installer = Join-Path $outDir "BaiduPCS-Setup-$version.exe"
  if (-not (Test-Path -LiteralPath $installer)) {
    throw "ISCC reported success but $installer does not exist."
  }
  $file = Get-Item -LiteralPath $installer
  $hash = Get-FileHash -LiteralPath $installer -Algorithm SHA256
  $info = $file.VersionInfo
  Write-Host ''
  Write-Host 'Installer built:'
  Write-Host "  Path:            $($file.FullName)"
  Write-Host "  Size:            $([math]::Round($file.Length / 1MB, 2)) MB ($($file.Length) bytes)"
  Write-Host "  FileVersion:     $($info.FileVersionRaw)"
  Write-Host "  ProductVersion:  $($info.ProductVersionRaw)"
  Write-Host "  SHA256:          $($hash.Hash)"
  Write-Host ''
  Write-Host 'Optional silent verification (use a throwaway dir, then uninstall):'
  Write-Host "  Start-Process '$installer' -ArgumentList '/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/DIR=D:\Temp\BaiduPCSTest' -Wait"
  Write-Host "  & 'D:\Temp\BaiduPCSTest\unins000.exe' /VERYSILENT /SUPPRESSMSGBOXES /NORESTART"
} finally {
  Pop-Location
}
