param(
    [string]$Repository = 'WanQiyang/harmony-sdk',
    [string]$Tag = '26.0.0.865',
    [string]$Archive = "$PSScriptRoot/../build/ci/deveco-windows.tar.gz"
)
$ErrorActionPreference = 'Stop'
$visibility = gh repo view $Repository --json visibility --jq .visibility
if ($LASTEXITCODE -ne 0 -or $visibility -ne 'PRIVATE') { throw 'A private GitHub repository is required' }
$file = Get-Item -LiteralPath $Archive
$folder = New-Item -ItemType Directory -Force (Join-Path $file.DirectoryName "parts-$Tag")
$buffer = [byte[]]::new(4MB)
$source = $file.OpenRead()
try {
    $parts = for ($n = 1; $source.Position -lt $source.Length; $n++) {
        $path = Join-Path $folder ('deveco.tar.gz.{0:000}' -f $n)
        $part = [IO.File]::Create($path)
        try {
            while ($part.Length -lt 1GB) {
                $count = $source.Read($buffer, 0, [Math]::Min([long]$buffer.Length, 1GB - $part.Length))
                if (!$count) { break }
                $part.Write($buffer, 0, $count)
            }
        } finally { $part.Dispose() }
        $path
    }
} finally { $source.Dispose() }
$hash = (Get-FileHash $file.FullName).Hash
Write-Host "SHA-256: $hash"
$draft = gh release view $Tag -R $Repository --json isDraft --jq .isDraft 2>$null
if ($LASTEXITCODE -ne 0) {
    gh release create $Tag -R $Repository --draft --title "DevEco $Tag" --notes "SHA-256: $hash"
    if ($LASTEXITCODE -ne 0) { throw 'Cannot create tools release' }
} elseif ($draft -ne 'true') { throw 'Release already published; use a new tag' }
foreach ($path in $parts) {
    $name = Split-Path $path -Leaf
    $digest = 'sha256:' + (Get-FileHash $path).Hash
    $query = ".assets[] | select(.name == `"$name`") | .digest"
    $remote = gh release view $Tag -R $Repository --json assets --jq $query
    if ($LASTEXITCODE -ne 0) { throw 'Cannot inspect release assets' }
    if ($remote -eq $digest) { continue }
    Write-Host "Uploading $name"
    gh release upload $Tag $path -R $Repository --clobber
    if ($LASTEXITCODE -ne 0) { throw "Upload failed: $name" }
}
gh release edit $Tag -R $Repository --notes "SHA-256: $hash" --draft=false
if ($LASTEXITCODE -ne 0) { throw 'Cannot publish tools release' }
