param([string]$DevEcoHome = $env:DEVECO_HOME)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/checksums.ps1"
$root = Split-Path $PSScriptRoot -Parent
& "$PSScriptRoot/build-harmony.ps1" -DevEcoHome $DevEcoHome -AssembleApp -BuildMode release -UseLocalSigning -SigningConfig release
$version = (Get-Content "$root/clients/harmony/AppScope/app.json5" -Raw | ConvertFrom-Json).app.versionName
New-Item -ItemType Directory -Path "$root/dist" -Force | Out-Null
$destination = "$root/dist/PasteAnywhere-$version-harmony-release-signed.app"
Copy-Item "$root/build/harmony/app/harmony-default-signed.app" $destination -Force
Write-PackageChecksum $destination
Write-Host "Signed APP: $destination"
