[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

$ExportVersion = '1.0.0'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$TreeDataPath = Join-Path $RepoRoot 'src\TreeData'
$DownloadRoot = Join-Path $env:TEMP "poe2-skilltree-export-$ExportVersion"
$ZipPath = Join-Path $DownloadRoot "poe2-skilltree-export-$ExportVersion.zip"
$ExtractPath = Join-Path $DownloadRoot 'extracted'

Write-Host "Preparing the official PoE2 passive-tree export $ExportVersion..."
New-Item -ItemType Directory -Force -Path $DownloadRoot | Out-Null
if (Test-Path $ExtractPath) { Remove-Item $ExtractPath -Recurse -Force }
New-Item -ItemType Directory -Force -Path $ExtractPath | Out-Null

$ArchiveUrl = "https://github.com/grindinggear/poe2-skilltree-export/archive/refs/tags/$ExportVersion.zip"
Invoke-WebRequest -Uri $ArchiveUrl -OutFile $ZipPath
Expand-Archive -Path $ZipPath -DestinationPath $ExtractPath -Force

$ExportRoot = Get-ChildItem -Path $ExtractPath -Directory | Select-Object -First 1
if (-not $ExportRoot) { throw 'The GGG export archive did not contain its expected root folder.' }

$DataPath = Join-Path $ExportRoot.FullName 'data.json'
$AssetsPath = Join-Path $ExportRoot.FullName 'assets'
if (-not (Test-Path $DataPath -PathType Leaf)) { throw 'The GGG export is missing data.json.' }
if (-not (Test-Path $AssetsPath -PathType Container)) { throw 'The GGG export is missing its assets folder.' }

$TreeData = Get-Content -LiteralPath $DataPath -Raw | ConvertFrom-Json
$NodeCount = @($TreeData.nodes.PSObject.Properties).Count
if ($TreeData.tree -ne 'Default' -or $NodeCount -lt 1000) {
    throw "Unexpected GGG tree data. Tree='$($TreeData.tree)', node count=$NodeCount."
}
$HasNewConnections = $false
foreach ($Property in $TreeData.nodes.PSObject.Properties) {
    if ($null -ne $Property.Value.connections) { $HasNewConnections = $true; break }
}
if (-not $HasNewConnections) {
    throw 'The export does not contain the connection metadata expected by the updated converter.'
}

$RequiredAssets = @(
    'frame.json',
    'background.json',
    'skills.json',
    'skills-disabled.json',
    'mastery-effect-active.json',
    'mastery-effect-disabled.json',
    'group-background.json',
    'jewel.json',
    'jewel-radius.json',
    'line.json'
)
foreach ($Class in $TreeData.classes) {
    if ($Class.ascendancies -and $Class.ascendancies.Count -gt 0) {
        $RequiredAssets += "background-$($Class.name.ToLowerInvariant()).json"
    }
}
foreach ($Asset in ($RequiredAssets | Select-Object -Unique)) {
    if (-not (Test-Path -LiteralPath (Join-Path $AssetsPath $Asset) -PathType Leaf)) {
        throw "The GGG export is missing required asset metadata: $Asset"
    }
}

# Stage the new inputs first. Preserve the previous local inputs until the
# replacements are ready, and restore them if either move fails.
New-Item -ItemType Directory -Force -Path $TreeDataPath | Out-Null
$StagedData = Join-Path $TreeDataPath 'data.json.new'
$StagedAssets = Join-Path $TreeDataPath 'assets.new'
$BackupData = Join-Path $TreeDataPath 'data.json.previous'
$BackupAssets = Join-Path $TreeDataPath 'assets.previous'

foreach ($Path in @($StagedData, $StagedAssets)) {
    if (Test-Path $Path) {
        if ((Get-Item $Path).PSIsContainer) { Remove-Item $Path -Recurse -Force }
        else { Remove-Item $Path -Force }
    }
}
if ((Test-Path $BackupData) -or (Test-Path $BackupAssets)) {
    throw "A previous update backup exists under $TreeDataPath. Inspect it before retrying; the script will not delete recovery files."
}
Copy-Item -LiteralPath $DataPath -Destination $StagedData
Copy-Item -LiteralPath $AssetsPath -Destination $StagedAssets -Recurse

$HadData = Test-Path (Join-Path $TreeDataPath 'data.json')
$HadAssets = Test-Path (Join-Path $TreeDataPath 'assets')
try {
    if ($HadData) { Move-Item (Join-Path $TreeDataPath 'data.json') $BackupData }
    if ($HadAssets) { Move-Item (Join-Path $TreeDataPath 'assets') $BackupAssets }
    Move-Item $StagedData (Join-Path $TreeDataPath 'data.json')
    Move-Item $StagedAssets (Join-Path $TreeDataPath 'assets')
}
catch {
    if (Test-Path (Join-Path $TreeDataPath 'data.json')) { Remove-Item (Join-Path $TreeDataPath 'data.json') -Force }
    if (Test-Path (Join-Path $TreeDataPath 'assets')) { Remove-Item (Join-Path $TreeDataPath 'assets') -Recurse -Force }
    if ($HadData -and (Test-Path $BackupData)) { Move-Item $BackupData (Join-Path $TreeDataPath 'data.json') }
    if ($HadAssets -and (Test-Path $BackupAssets)) { Move-Item $BackupAssets (Join-Path $TreeDataPath 'assets') }
    throw
}

# Cleanup is deliberately outside the rollback transaction: failure to delete
# an old backup must never remove the newly installed, validated export.
if (Test-Path $BackupData) { Remove-Item $BackupData -Force -ErrorAction SilentlyContinue }
if (Test-Path $BackupAssets) { Remove-Item $BackupAssets -Recurse -Force -ErrorAction SilentlyContinue }

Write-Host ''
Write-Host "GGG export $ExportVersion is staged successfully."
Write-Host "Tree data: $TreeDataPath\data.json ($NodeCount nodes)"
Write-Host "Assets:    $TreeDataPath\assets"
Write-Host ''
Write-Host 'Next: launch the Path of Building executable from this source checkout.'
Write-Host 'Open the Export/Data screen, click Scripts >>, then double-click passivetree_ggg.'
Write-Host 'The converter will generate src\TreeData\1_0\tree.lua, copy the WebP atlases,'
Write-Host 'and register version 1.0.0 in src\GameVersions.lua after successful generation.'
Write-Host 'Restart Path of Building after the converter reports Done.'
