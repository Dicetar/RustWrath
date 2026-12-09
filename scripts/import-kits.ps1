# Owner-run only. Reads generated reference tables; never writes to the reference.
[CmdletBinding()]
param(
    [string]$Extracted = 'D:\Projects\elden-ring-combat-rewrite-reference\src\sim\extracted.rs',
    [string]$Importer = '',
    [string]$Output = ''
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
if (!$Importer) { $Importer = Join-Path $root 'target\debug\import_kit.exe' }
if (!$Output) { $Output = Join-Path $root 'benilla-config\combat\kits' }
if (!(Test-Path -LiteralPath $Importer -PathType Leaf)) { throw "Build import_kit first: $Importer" }
if (!(Test-Path -LiteralPath $Extracted -PathType Leaf)) { throw "Missing generated table: $Extracted" }
$rows = @(Import-Csv -LiteralPath (Join-Path $PSScriptRoot 'combat-kits.csv'))
foreach ($row in $rows) {
    if ($row.name -notmatch '^[a-z-]+$' -or $row.grip -notin @('one', 'two')) {
        throw "Invalid kit table row: $($row.name)"
    }
}
New-Item -ItemType Directory -Force -Path $Output | Out-Null
# Every row is tried: one moveset the reference lacks does not stop the kits after it.
$failed = @()
foreach ($row in $rows) {
    $kits = @(@{ Name = $row.name; Grip = $row.grip; Own = $true })
    # The Souls grip holds any weapon in one hand or both: the other grip's moveset is its own
    # kit, a one-handed weapon's two-handed one and a two-handed weapon's one-handed one.
    if ($row.grip -eq 'one') {
        $kits += @{ Name = "$($row.name)-twohand"; Grip = 'two'; Own = $false }
    } else {
        $kits += @{ Name = "$($row.name)-onehand"; Grip = 'one'; Own = $false }
    }
    foreach ($kit in $kits) {
        $offHand = @()
        if ($kit.Grip -eq 'one') { $offHand += '--off-hand' }
        & $Importer --extracted $Extracted --weapon $row.weapon --grip $kit.Grip @offHand --out (Join-Path $Output "$($kit.Name).kit")
        if ($LASTEXITCODE -ne 0) {
            # Without the other grip's kit the client keeps the weapon's own for both grips.
            Write-Warning "import_kit failed for $($kit.Name): $LASTEXITCODE"
            if ($kit.Own) { $failed += $kit.Name }
        }
    }
}
# Per-item movesets (rustwrath_weapon_movesets.lua): every type in both grips, the one-handed one
# with its left-hand chain. A type the reference lacks only warns: its weapons fall back to their
# subclass kit above.
$movesets = @(Import-Csv -LiteralPath (Join-Path $PSScriptRoot 'combat-movesets.csv'))
foreach ($row in $movesets) {
    if ($row.key -notmatch '^[a-z-]+$') { throw "Invalid moveset row: $($row.key)" }
    foreach ($grip in @('one', 'two')) {
        $offHand = @()
        if ($grip -eq 'one') { $offHand += '--off-hand' }
        $out = Join-Path $Output "moveset-$($row.key)-$grip.kit"
        & $Importer --extracted $Extracted --weapon $row.weapon --grip $grip @offHand --out $out
        if ($LASTEXITCODE -ne 0) { Write-Warning "import_kit failed for moveset $($row.key) ($grip): $LASTEXITCODE" }
    }
}
if ($failed) { throw "import_kit failed for: $($failed -join ', ')" }
