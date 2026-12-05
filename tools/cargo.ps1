# Cargo with the workstation's build environment, for a shell that does not have it.
#
# `.cargo/config.toml` routes every build through sccache. A shell without `%USERPROFILE%\.cargo\bin`
# on PATH fails before compiling anything ("could not execute process `sccache rustc -vV`"), and a
# package-manager rustc shim leaves sccache unable to find the compiler. This sets what
# launch-client.ps1 sets for its own build, for this one command, and passes every argument on:
#
#   tools\cargo.ps1 build -p benilla-formats --bin benilla-extract --bin mpqx
#
# It runs from the checkout it is in, whatever the current folder is.
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$cargoHome = if ($env:CARGO_HOME) { $env:CARGO_HOME } else { Join-Path $env:USERPROFILE '.cargo' }
$rustupHome = if ($env:RUSTUP_HOME) { $env:RUSTUP_HOME } else { Join-Path $env:USERPROFILE '.rustup' }

# rustup's cargo before a shim on PATH: it follows rust-toolchain.toml.
$cargo = Join-Path $cargoHome 'bin\cargo.exe'
if (!(Test-Path -LiteralPath $cargo -PathType Leaf)) {
    $found = Get-Command cargo -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (!$found) { throw "cargo was not found at $cargo or in PATH. Install Rust with rustup (https://rustup.rs)." }
    $cargo = $found.Source
}
$cache = Join-Path $cargoHome 'bin\sccache.exe'
if (!(Test-Path -LiteralPath $cache -PathType Leaf)) {
    $found = Get-Command sccache -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (!$found) {
        throw "sccache was not found at $cache or in PATH.`nInstall it by running:`n  `$env:RUSTC_WRAPPER=''; cargo install sccache --locked"
    }
    $cache = $found.Source
}
# sccache runs the compiler itself, so RUSTC is the pinned toolchain's real binary.
$rustc = $null
$channel = (Select-String -LiteralPath (Join-Path $repo 'rust-toolchain.toml') -Pattern 'channel\s*=\s*"([^"]+)"').Matches.Groups[1].Value
if ($channel) {
    $candidate = Join-Path $rustupHome "toolchains\$channel-x86_64-pc-windows-msvc\bin\rustc.exe"
    if (Test-Path -LiteralPath $candidate -PathType Leaf) { $rustc = $candidate }
}

$previous = @{ Wrapper = $env:RUSTC_WRAPPER; Incremental = $env:CARGO_INCREMENTAL; Rustc = $env:RUSTC }
Push-Location -LiteralPath $repo
try {
    $env:RUSTC_WRAPPER = $cache
    $env:CARGO_INCREMENTAL = '0'
    if ($rustc) { $env:RUSTC = $rustc }
    & $cargo @args
    exit $LASTEXITCODE
} finally {
    Pop-Location
    $env:RUSTC_WRAPPER = $previous.Wrapper
    $env:CARGO_INCREMENTAL = $previous.Incremental
    $env:RUSTC = $previous.Rustc
}
