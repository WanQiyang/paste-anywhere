param(
    [Parameter(Mandatory)][string]$Parts,
    [Parameter(Mandatory)][string]$Destination
)
$ErrorActionPreference = 'Stop'
$expected = 'CDA5009011903BB692E6B84EF8822217F23947FB13FA656489B7E3FA2AB31889'
$files = Get-ChildItem -LiteralPath $Parts -Filter 'deveco.tar.gz.???' -File | Sort-Object Name
if (!$files) { throw 'No DevEco archive parts found' }
$archive = Join-Path (Resolve-Path $Parts) 'deveco.tar.gz'
$stream = [IO.File]::Create($archive)
try {
    foreach ($file in $files) {
        $part = $file.OpenRead()
        try { $part.CopyTo($stream) } finally { $part.Dispose() }
    }
} finally { $stream.Dispose() }
if ((Get-FileHash $archive).Hash -ne $expected) { throw 'DevEco SHA-256 mismatch' }
New-Item -ItemType Directory -Path $Destination | Out-Null
tar -xf $archive -C $Destination
if ($LASTEXITCODE -ne 0) { throw 'DevEco extraction failed' }
Remove-Item -LiteralPath $archive
