# Builds the Zed installer and publishes it to the self-hosted update server.
#
# Usage:
#   script\local-release.ps1              # build current version and publish
#   script\local-release.ps1 -BumpPatch   # bump x.y.Z in crates/zed/Cargo.toml first
#   script\local-release.ps1 -SkipBuild   # publish an installer that is already built
#
# Installed Zed builds check <UpdateUrl>/releases/<channel>/latest/asset and
# install the newer version they find there.

[CmdletBinding()]
Param(
    [switch]$BumpPatch,
    [switch]$SkipBuild,
    [string]$UpdateUrl = "http://192.168.10.101:8000",
    [string]$ServerRoot = "D:\zed-updates\www"
)

$ErrorActionPreference = 'Stop'
$repo = Resolve-Path "$PSScriptRoot\.."
$cargoToml = Join-Path $repo "crates\zed\Cargo.toml"
$channel = (Get-Content (Join-Path $repo "crates\zed\RELEASE_CHANNEL") -Raw).Trim()

$versionPattern = '(?m)^version = "(\d+)\.(\d+)\.(\d+)"'
$toml = Get-Content $cargoToml -Raw
$match = [regex]::Match($toml, $versionPattern)
if (-not $match.Success) { throw "Could not find the version in $cargoToml" }

if ($BumpPatch) {
    $newVersion = "$($match.Groups[1].Value).$($match.Groups[2].Value).$([int]$match.Groups[3].Value + 1)"
    $toml = [regex]::Replace($toml, $versionPattern, "version = `"$newVersion`"", 1)
    [System.IO.File]::WriteAllText($cargoToml, $toml)
    Write-Host "Bumped version to $newVersion"
}
$version = [regex]::Match((Get-Content $cargoToml -Raw), $versionPattern).Value -replace '^version = "|"$', ''

if (-not $SkipBuild) {
    $env:RELEASE_VERSION = $version
    # Launch-VsDevShell.ps1 (called by bundle-windows.ps1) needs vswhere.exe on PATH.
    $vsInstaller = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer"
    if ((Test-Path $vsInstaller) -and ($env:Path -notlike "*$vsInstaller*")) {
        $env:Path = "$vsInstaller;$env:Path"
    }
    # Baked into the build as the default `auto_update_url`.
    $env:ZED_AUTO_UPDATE_URL = $UpdateUrl
    if (-not $env:GPUI_FXC_PATH) {
        $env:GPUI_FXC_PATH = 'C:\Program Files (x86)\Windows Kits\10\bin\10.0.26100.0\x64\fxc.exe'
    }
    # bundle-windows.ps1 and generate-licenses.ps1 need PowerShell 7.
    $pwsh = (Get-Command pwsh -ErrorAction SilentlyContinue).Source
    if (-not $pwsh) { throw "PowerShell 7 not found. Install it with: winget install Microsoft.PowerShell" }
    Push-Location $repo
    try {
        & $pwsh -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo "script\bundle-windows.ps1")
        if ($LASTEXITCODE -ne 0) { throw "bundle-windows.ps1 failed" }
    } finally {
        Pop-Location
    }
}

$installer = Join-Path $repo "target\Zed-x86_64.exe"
if (-not (Test-Path $installer)) { throw "Installer not found: $installer" }

$downloads = Join-Path $ServerRoot "downloads"
$assetDir = Join-Path $ServerRoot "releases\$channel\latest"
New-Item -ItemType Directory -Force -Path $downloads, $assetDir | Out-Null

$fileName = "Zed-$channel-$version-x86_64.exe"
Copy-Item $installer (Join-Path $downloads $fileName) -Force
# Stable name for first-time installs on other machines.
Copy-Item $installer (Join-Path $downloads "Zed-$channel-latest-x86_64.exe") -Force

$asset = @{ version = $version; url = "$UpdateUrl/downloads/$fileName" } | ConvertTo-Json -Compress
[System.IO.File]::WriteAllText((Join-Path $assetDir "asset"), $asset)

Write-Host "Published Zed $version ($channel): $UpdateUrl/downloads/$fileName"
Write-Host "Installer for new machines: $UpdateUrl/downloads/Zed-$channel-latest-x86_64.exe"
