param(
    [string]$DevEcoHome = $env:DEVECO_HOME,
    [ValidatePattern('^\d+\.\d+\.\d+$')][string]$Version = (Get-Content "$PSScriptRoot/../VERSION" -Raw).Trim()
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/checksums.ps1"
$root = Split-Path $PSScriptRoot -Parent
Push-Location $root
try {
    & "$PSScriptRoot/check-public.ps1"
    $windowsVersion = (Get-Content clients/windows/VERSION -Raw).Trim()
    $serverVersion = (Get-Content server/VERSION -Raw).Trim()
    $versions = @(
        (Get-Content VERSION -Raw).Trim()
        (Get-Content clients/harmony/AppScope/app.json5 -Raw | ConvertFrom-Json).app.versionName
        (Get-Content clients/harmony/oh-package.json5 -Raw | ConvertFrom-Json).version
        (Get-Content clients/harmony/entry/oh-package.json5 -Raw | ConvertFrom-Json).version
    )
    if (@($versions | Where-Object { $_ -ne $Version }).Count -gt 0) {
        throw 'VERSION and all HarmonyOS version names must match before release'
    }
    if (!(Test-Path 'clients/harmony/build-profile.local.json5' -PathType Leaf)) {
        throw 'Full release requires clients/harmony/build-profile.local.json5. For an unsigned HAP run build-harmony.ps1.'
    }
    & "$PSScriptRoot/clean-build.ps1" -IncludeOutputs
    & "$PSScriptRoot/check-server.ps1"
    & "$PSScriptRoot/check-windows.ps1"
    & "$PSScriptRoot/check-harmony.ps1" -DevEcoHome $DevEcoHome
    & "$PSScriptRoot/package-server.ps1" -Version $serverVersion
    & "$PSScriptRoot/package-windows.ps1" -Version $windowsVersion
    & "$PSScriptRoot/package-windows.ps1" -Version $windowsVersion -FrameworkDependent
    & "$PSScriptRoot/package-harmony.ps1" -DevEcoHome $DevEcoHome -BuildMode release
    foreach ($artifact in @(
        "paste-anywhere-$serverVersion-linux-amd64.tar.gz"
        "PasteAnywhere-$windowsVersion-win-x64-framework-dependent.zip"
        "PasteAnywhere-$windowsVersion-win-x64-standalone.zip"
        "PasteAnywhere-$Version-harmony-release-signed.hap"
        "PasteAnywhere-$Version-harmony-release-unsigned.hap"
    )) {
        Test-PackageChecksum (Join-Path $root "dist/$artifact")
    }
    Write-Host 'All builds and release packages completed. Checksums verified.'
} finally {
    & "$PSScriptRoot/clean-build.ps1"
    Pop-Location
}
