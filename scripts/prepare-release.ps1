$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/checksums.ps1"
$version = (Get-Content VERSION -Raw).Trim()
$windows = (Get-Content clients/windows/VERSION -Raw).Trim()
$server = (Get-Content server/VERSION -Raw).Trim()
$nightly = $env:GITHUB_REF -eq 'refs/heads/master'
if (!$nightly -and $env:GITHUB_REF -notlike 'refs/tags/v*') { throw 'Unexpected release ref' }
$packages = @(
    "paste-anywhere-$server-linux-amd64.tar.gz"
    "paste-anywhere-$server-linux-arm64.tar.gz"
    "PasteAnywhere-$windows-win-x64-standalone.zip"
    "PasteAnywhere-$windows-win-x64-framework-dependent.zip"
    "PasteAnywhere-$version-harmony-release-unsigned.hap"
    "PasteAnywhere-$version-ios-release-unsigned.ipa"
)
$output = New-Item -ItemType Directory release
foreach ($name in $packages) {
    $source = Join-Path 'dist' $name
    Test-PackageChecksum $source
    # Stable download URLs for nightly; checksum contents must use the published name.
    $publicName = $nightly ? ($name -replace '-\d+\.\d+\.\d+-', '-nightly-') : $name
    $target = Join-Path $output $publicName
    Copy-Item -LiteralPath $source -Destination $target
    Write-PackageChecksum $target
}
$subject = git log -1 --format=%s
if ($LASTEXITCODE -ne 0) { throw 'Cannot read commit subject' }
@"
- 服务端：$server；Windows：$windows；HarmonyOS / iOS：$version
- 提交：$env:GITHUB_SHA — $subject
- 构建时间：$(Get-Date -AsUTC -Format 'yyyy-MM-dd HH:mm:ss') UTC

Windows x64 便携版二选一：
- **standalone**：自带运行时，解压即可运行。
- **framework-dependent**：体积更小，需安装 .NET 10 Windows Desktop Runtime x64。

HarmonyOS HAP 和 iOS / iPadOS IPA 未签名，安装前需自行签名。
"@ | Set-Content notes.md -Encoding utf8NoBOM
