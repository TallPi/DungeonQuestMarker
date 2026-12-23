<#
Builds a CurseForge-ready zip: dist\DungeonQuestMarker-<version>.zip
The zip contains a single DungeonQuestMarker\ folder, as WoW addon zips must.

  .\build.ps1            build the zip
  .\build.ps1 -Install   build, then copy the addon into the game's AddOns folder
#>
param(
    [switch]$Install,
    [string]$AddOnsPath = "F:\World of Warcraft\_forever_\Interface\AddOns"
)

$ErrorActionPreference = "Stop"
$root = $PSScriptRoot
$name = "DungeonQuestMarker"

# Files that ship in the addon (everything else stays out of the zip).
$files = @("DungeonQuestMarker.toc", "DungeonQuestMarker.lua", "DungeonQuestWindow.lua", "Media/Icon.png", "Media/Dungeon.png", "Media/DungeonChain.png", "Media/Raid.png", "Media/RaidChain.png", "Media/Pvp.png", "Media/PvpChain.png", "LICENSE", "README.md", "CHANGELOG.md")

$toc = Get-Content (Join-Path $root "$name.toc")
$version = ($toc | Where-Object { $_ -match '^## Version:\s*(.+)$' } | Select-Object -First 1) -replace '^## Version:\s*', ''
if (-not $version) { throw "No '## Version:' line in $name.toc" }

if ($toc -match '^## Author:\s*AUTHOR_NAME') {
    Write-Warning "The TOC author is still AUTHOR_NAME. Replace it (and the name in LICENSE) before uploading."
}

$dist = Join-Path $root "dist"
New-Item -ItemType Directory -Force $dist | Out-Null
$zipPath = Join-Path $dist "$name-$version.zip"
if (Test-Path $zipPath) { Remove-Item $zipPath -Force }

# Build the zip by hand so entry paths use forward slashes
# (Compress-Archive in Windows PowerShell 5.1 writes backslashes, which some tools reject).
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [System.IO.Compression.ZipFile]::Open($zipPath, [System.IO.Compression.ZipArchiveMode]::Create)
try {
    foreach ($f in $files) {
        $src = Join-Path $root $f
        if (-not (Test-Path $src)) { throw "Missing file: $f" }
        [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $src, "$name/$f") | Out-Null
    }
} finally {
    $zip.Dispose()
}
Write-Output "Built $zipPath"

if ($Install) {
    $target = Join-Path $AddOnsPath $name
    New-Item -ItemType Directory -Force $target | Out-Null
    foreach ($f in $files) {
        $dest = Join-Path $target $f
        New-Item -ItemType Directory -Force (Split-Path $dest -Parent) | Out-Null
        Copy-Item (Join-Path $root $f) $dest -Force
    }
    Write-Output "Installed to $target  (type /reload in game)"
}
