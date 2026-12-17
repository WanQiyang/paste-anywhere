param(
    [string]$DevEcoHome = $env:DEVECO_HOME,
    [ValidateSet('debug', 'release')][string]$BuildMode = 'release',
    [switch]$UnsignedOnly
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
. "$PSScriptRoot/checksums.ps1"
& (Join-Path $PSScriptRoot 'build-harmony.ps1') -DevEcoHome $DevEcoHome -BuildMode $BuildMode -UseLocalSigning:(!$UnsignedOnly)
$output = Join-Path $root "build/harmony/$BuildMode"
$signed = Join-Path $output 'entry-default-signed.hap'
$unsigned = Join-Path $output 'entry-default-unsigned.hap'
if (!(Test-Path $unsigned)) { throw 'Missing unsigned HAP' }
$variants = @('unsigned')
if (!$UnsignedOnly) {
    if ((Get-Item $signed).LastWriteTimeUtc -lt (Get-Item $unsigned).LastWriteTimeUtc) {
        throw 'The signed HAP is older than the unsigned output. Check the signing configuration.'
    }
    $variants += 'signed'
}
$dist = Join-Path $root 'dist'
New-Item -ItemType Directory -Force -Path $dist | Out-Null
$version = (Get-Content (Join-Path $root 'clients/harmony/AppScope/app.json5') -Raw | ConvertFrom-Json).app.versionName
foreach ($variant in $variants) {
    $source = Join-Path $output "entry-default-$variant.hap"
    $destination = Join-Path $dist "PasteAnywhere-$version-harmony-$BuildMode-$variant.hap"
    Copy-Item $source $destination -Force
    Write-PackageChecksum $destination
    Write-Host "HarmonyOS package: $destination"
}
if (!$UnsignedOnly) { Write-Host 'Install eligibility depends on the certificate/profile and authorized devices used to sign this HAP.' }
