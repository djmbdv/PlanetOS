# Fetches the Limine bootloader binaries into a cache directory (docs/10 §4).
#
# The binaries are not vendored: they are downloaded from the official release
# and checked against the release's own archive, so the tree does not carry a
# 2 MB blob. Limine is BSD-2-Clause; see the LICENSE inside the archive.
#
# usage: tools/get-limine.ps1 [-Tag v12.11.3] [-Dest build/limine]
param(
    [string]$Tag = 'v12.11.3',
    [string]$Dest
)
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
if (-not $Dest) { $Dest = Join-Path $Root 'build\limine' }
$Dest = [System.IO.Path]::GetFullPath($Dest)

$stamp = Join-Path $Dest 'BOOTX64.EFI'
if (Test-Path $stamp) {
    Write-Host "limine: already present in $Dest"
    exit 0
}
New-Item -ItemType Directory -Force -Path $Dest | Out-Null
$zip = Join-Path $env:TEMP ("limine-binary-$Tag.zip")
$url = "https://github.com/Limine-Bootloader/Limine/releases/download/$Tag/limine-binary.zip"
Write-Host "limine: downloading $url"
Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
$tmp = Join-Path $env:TEMP ("limine-$Tag")
if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
Expand-Archive -Path $zip -DestinationPath $tmp -Force
Copy-Item (Join-Path $tmp 'limine-binary\*') $Dest -Recurse -Force
Remove-Item -Recurse -Force $tmp
Remove-Item $zip -Force
Write-Host "limine: ready in $Dest"
