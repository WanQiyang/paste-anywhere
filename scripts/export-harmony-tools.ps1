param([string]$DevEcoHome = $env:DEVECO_HOME)
$ErrorActionPreference = 'Stop'
if (!$DevEcoHome) { $DevEcoHome = Join-Path $env:ProgramFiles 'Huawei/DevEco Studio' }
$folder = New-Item -ItemType Directory -Force "$PSScriptRoot/../build/ci"
$archive = Join-Path $folder 'deveco-windows.tar.gz'
# Only take the installed build tools, never the project or user configuration.
tar -czf $archive -C $DevEcoHome --exclude '*.p12' --exclude '*.pfx' --exclude '*.p7b' --exclude '*.key' `
    product-info.json LICENSE.txt NOTICE.txt license jbr sdk tools/node tools/hvigor tools/ohpm
if ($LASTEXITCODE -ne 0) { throw 'Cannot export DevEco build tools' }
Write-Host $archive
Write-Host "DEVECO_SHA256=$((Get-FileHash $archive -Algorithm SHA256).Hash)"
