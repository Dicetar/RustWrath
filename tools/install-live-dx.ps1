[CmdletBinding()]
param(
    # Where the dx source is unpacked and patched. Outside the repo: it is a build tree, not source.
    [string]$WorkRoot = (Join-Path $env:LOCALAPPDATA 'RustWrath\dx-src')
)
# Installs the dioxus CLI (dx) that `launch-client.ps1 -LiveCode` drives, with the RustWrath patch
# in tools/live-code. Stock dx 0.7.10 watches only the tip crate's direct dependencies and fails a
# patch that reaches a workspace binary outside the client build, so it can patch `benilla` and
# `benilla-app` and nothing below them. ADR-0002, "Live code", has the details.
#
# Safe while dx runs: the running dx.exe is renamed aside and keeps serving its client; the new
# one takes effect at the next launch.
$ErrorActionPreference = 'Stop'

# dx must match the subsecond the client links (Cargo.lock). The hash pins the crates.io archive
# the patch was written against.
$version = '0.7.10'
$crateSha256 = '1FCB6578719380A2094F115BBBDE340C59B65D2BF1987B8DDBBB9834DB6716E6'
$patch = Join-Path $PSScriptRoot "live-code\dx-${version}-workspace-crates.patch"
if (!(Test-Path -LiteralPath $patch -PathType Leaf)) {
    throw "The dx patch is missing: $patch"
}
foreach ($tool in 'cargo', 'git') {
    if (!(Get-Command $tool -ErrorAction SilentlyContinue)) { throw "$tool is required and was not found in PATH." }
}

New-Item -ItemType Directory -Force -Path $WorkRoot | Out-Null
$archive = Join-Path $WorkRoot "dioxus-cli-$version.crate"

# Cargo's own download is reused when present; otherwise the archive comes from crates.io.
$cargoHome = if ($env:CARGO_HOME) { $env:CARGO_HOME } else { Join-Path $env:USERPROFILE '.cargo' }
$cached = Get-ChildItem -Path (Join-Path $cargoHome 'registry\cache') -Filter "dioxus-cli-$version.crate" -Recurse -ErrorAction SilentlyContinue |
    Select-Object -First 1
if ($cached) {
    Copy-Item -LiteralPath $cached.FullName -Destination $archive -Force
} else {
    Invoke-WebRequest -Uri "https://static.crates.io/crates/dioxus-cli/dioxus-cli-$version.crate" -OutFile $archive
}
$actual = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash
if ($actual -ne $crateSha256) {
    throw "dioxus-cli-$version.crate has SHA-256 $actual, expected $crateSha256. Not building it."
}

# A fresh tree every time, so a half-applied earlier run cannot leak in. The build output lives
# beside it, so a reinstall recompiles dx itself and not its ~800 dependencies.
$source = Join-Path $WorkRoot "dioxus-cli-$version"
$targetDir = Join-Path $WorkRoot "target-$version"
$resolvedRoot = [IO.Path]::GetFullPath($WorkRoot).TrimEnd('\') + '\'
# Earlier installs built inside the source tree; keep that output instead of deleting it.
$oldTarget = Join-Path $source 'target'
if ((Test-Path -LiteralPath $oldTarget -PathType Container) -and !(Test-Path -LiteralPath $targetDir)) {
    Move-Item -LiteralPath $oldTarget -Destination $targetDir
}
if (Test-Path -LiteralPath $source) {
    $resolved = [IO.Path]::GetFullPath($source)
    if (!$resolved.StartsWith($resolvedRoot, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to remove ${resolved}: it is outside $resolvedRoot"
    }
    Remove-Item -LiteralPath $resolved -Recurse -Force
}
# Windows' own tar: Git's GNU tar reads `C:` in a path as a remote host.
$tar = Join-Path $env:SystemRoot 'System32\tar.exe'
& $tar -xzf $archive -C $WorkRoot
if ($LASTEXITCODE -ne 0) { throw "tar could not unpack $archive" }

Push-Location -LiteralPath $source
try {
    & git apply --whitespace=nowarn $patch
    if ($LASTEXITCODE -ne 0) { throw "The patch did not apply to dioxus-cli $version." }
} finally {
    Pop-Location
}

# The published lockfile keeps dx's own dependencies as released. sccache is bypassed, as for any
# tool install (AGENTS.md).
Write-Host "Building patched dx $version. The first build takes several minutes; later ones reuse $targetDir."
$dx = Join-Path $cargoHome 'bin\dx.exe'
# Windows cannot overwrite a running exe, but it can rename one. A dx that is serving the owner's
# client keeps running from the renamed file, and the new dx.exe takes effect at the next launch.
# Renamed copies no dx runs any more are removed on a later install.
foreach ($old in Get-ChildItem -Path (Join-Path $cargoHome 'bin') -Filter 'dx.replaced-*.exe' -ErrorAction SilentlyContinue) {
    Remove-Item -LiteralPath $old.FullName -Force -ErrorAction SilentlyContinue
}
$movedAside = $null
if (Get-Process -Name dx -ErrorAction SilentlyContinue) {
    $movedAside = Join-Path $cargoHome ("bin\dx.replaced-{0}.exe" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    Move-Item -LiteralPath $dx -Destination $movedAside
    Write-Host "dx is running: it keeps running from $movedAside; the new dx takes effect at the next launch."
}
$wrapper = $env:RUSTC_WRAPPER
try {
    $env:RUSTC_WRAPPER = ''
    # The toolchain the build tree was made with: a different one fails on the cached
    # dependencies ("only metadata stub found for `rlib` dependency `core`").
    # rustup's cargo, which takes `+stable`; a package-manager cargo first on PATH does not.
    $rustupCargo = Join-Path $cargoHome 'bin\cargo.exe'
    if (!(Test-Path -LiteralPath $rustupCargo -PathType Leaf)) { $rustupCargo = 'cargo' }
    & $rustupCargo +stable install --path $source --locked --force --target-dir $targetDir
    if ($LASTEXITCODE -ne 0) { throw "cargo install failed for the patched dx (exit $LASTEXITCODE)." }
} catch {
    # Put the running dx's file back, so the launcher still finds a dx.
    if ($movedAside -and !(Test-Path -LiteralPath $dx)) { Copy-Item -LiteralPath $movedAside -Destination $dx }
    throw
} finally {
    $env:RUSTC_WRAPPER = $wrapper
}

# The launcher reads this marker to tell the patched dx from a stock one of the same version.
if (!(Test-Path -LiteralPath $dx -PathType Leaf)) { throw "cargo install finished but $dx is missing." }
$patchSha256 = (Get-FileHash -LiteralPath $patch -Algorithm SHA256).Hash
Set-Content -LiteralPath (Join-Path $cargoHome 'bin\dx.rustwrath-patch') -Value $patchSha256
Write-Host "Patched dx $version installed at $dx."
