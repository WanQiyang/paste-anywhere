function Get-PackageChecksum([string]$Path) {
    $hash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
    "$hash  $([IO.Path]::GetFileName($Path))"
}

function Write-PackageChecksum([string]$Path) {
    Get-PackageChecksum $Path | Set-Content -LiteralPath "$Path.sha256" -Encoding utf8NoBOM
}

function Test-PackageChecksum([string]$Path) {
    $expected = Get-Content -LiteralPath "$Path.sha256" -Raw
    if ($expected.TrimEnd() -cne (Get-PackageChecksum $Path)) {
        throw "Checksum mismatch: $Path"
    }
}
