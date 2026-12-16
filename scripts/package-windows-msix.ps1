param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$PackageName,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Publisher,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$PublisherDisplayName,
    [ValidateNotNullOrEmpty()][string]$DisplayName = 'Paste Anywhere',
    [ValidateSet('win-x64', 'win-arm64')][string]$Runtime = 'win-x64',
    [ValidatePattern('^\d+\.\d+\.\d+$')][string]$Version = (Get-Content "$PSScriptRoot/../VERSION" -Raw).Trim(),
    [string]$MakeAppx,
    [string]$OutputDirectory = "$PSScriptRoot/../dist"
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
if (!$MakeAppx) {
    $MakeAppx = (Get-Command makeappx.exe -CommandType Application -ErrorAction SilentlyContinue).Source
}
if (!$MakeAppx) {
    $sdkBin = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits/10/bin'
    $hostArch = [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString().ToLowerInvariant()
    $MakeAppx = Get-ChildItem -LiteralPath $sdkBin -Directory -ErrorAction SilentlyContinue |
        Where-Object Name -Match '^\d+\.\d+\.\d+\.\d+$' | Sort-Object { [version]$_.Name } -Descending |
        ForEach-Object { Join-Path $_.FullName "$hostArch/makeappx.exe" } |
        Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
}
if (!$MakeAppx -or !(Test-Path -LiteralPath $MakeAppx -PathType Leaf)) {
    throw 'MakeAppx.exe is required. Set -MakeAppx to the executable from the Windows SDK.'
}
$MakeAppx = (Resolve-Path -LiteralPath $MakeAppx).Path
$OutputDirectory = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
$project = Join-Path $root 'clients/windows/PasteAnywhere'
$work = Join-Path $root "build/windows/msix/$([guid]::NewGuid().ToString('N'))"
$payload = Join-Path $work 'payload'
$arch = $Runtime.Substring(4)
$name = "PasteAnywhere-$Version-$Runtime-store.msix"
New-Item -ItemType Directory -Path $payload -Force | Out-Null
try {
    dotnet publish (Join-Path $project 'PasteAnywhere.csproj') -c Release -r $Runtime --self-contained true -p:Version=$Version -p:PublishTrimmed=false -p:DebugType=None -p:DebugSymbols=false -o $payload
    if ($LASTEXITCODE -ne 0) { throw 'Windows publish failed' }

    [xml]$manifest = Get-Content (Join-Path $root 'clients/windows/msix/AppxManifest.xml') -Raw
    $manifest.Package.Identity.SetAttribute('Name', $PackageName)
    $manifest.Package.Identity.SetAttribute('Publisher', $Publisher)
    $manifest.Package.Identity.SetAttribute('Version', "$Version.0")
    $manifest.Package.Identity.SetAttribute('ProcessorArchitecture', $arch)
    $manifest.Package.Properties.DisplayName = $DisplayName
    $manifest.Package.Properties.PublisherDisplayName = $PublisherDisplayName
    $application = $manifest.Package.Applications.Application
    $application.VisualElements.SetAttribute('DisplayName', $DisplayName)
    $application.Extensions.Extension.StartupTask.SetAttribute('DisplayName', $DisplayName)
    $manifest.Save((Join-Path $payload 'AppxManifest.xml'))

    Add-Type -AssemblyName PresentationCore, WindowsBase
    $icon = [Windows.Media.Imaging.BitmapFrame]::Create([uri](Join-Path $project 'Assets/app-icon.png'))
    $assets = Join-Path $payload 'StoreAssets'
    New-Item -ItemType Directory -Path $assets | Out-Null
    foreach ($logo in @{ StoreLogo = 50; Square44x44Logo = 44; Square150x150Logo = 150 }.GetEnumerator()) {
        $scale = [Windows.Media.ScaleTransform]::new($logo.Value / $icon.PixelWidth, $logo.Value / $icon.PixelHeight)
        $bitmap = [Windows.Media.Imaging.TransformedBitmap]::new($icon, $scale)
        $encoder = [Windows.Media.Imaging.PngBitmapEncoder]::new()
        $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
        $file = [IO.File]::Create((Join-Path $assets "$($logo.Key).png"))
        try { $encoder.Save($file) } finally { $file.Dispose() }
    }

    $package = Join-Path $work $name
    & $MakeAppx pack /d $payload /p $package
    if ($LASTEXITCODE -ne 0) { throw 'MakeAppx failed' }
    New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
    $archive = Join-Path $OutputDirectory $name
    Move-Item -LiteralPath $package -Destination $archive -Force
    $hash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
    "$hash  $name" | Set-Content -LiteralPath "$archive.sha256" -Encoding utf8NoBOM
    Write-Host "Microsoft Store package: $archive"
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force
}
