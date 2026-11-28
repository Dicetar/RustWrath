# Nightly: candidate identity in the interaction snapshot

Status: in progress
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: fix/diagnostics-candidate-identity
Issue: none
Next: carry the launcher package/profile/addon identity into the flight-recorder header and collector report

Base: `origin/main` `229634af4` (latest main at admission).
Basis: the owner's 2026-11-28 private-alpha assessment asks for one identifiable package: executable
hash, asset manifest, addon profile and server revision. The launcher's `launch.txt` carries the
candidate identity, but the in-game interaction snapshot does not; a tester who sends only the
snapshot cannot tell which package, manifest or addon corpus produced it.

## Problem

The flight-recorder header currently carries `build_git_sha`, `cargo_profile`, and the requested
asset profile. It does not carry the package version, package manifest hash, asset manifest hash,
or the effective addon mode/path. Those are exactly the fields a gameplay report needs to be
comparable across candidates.

## Change

- `launch-client.ps1` exports the already-computed identity to the client as
  `RUSTWRATH_PACKAGE_VERSION`, `RUSTWRATH_PACKAGE_MANIFEST_SHA256`,
  `RUSTWRATH_ASSET_MANIFEST_SHA256`, `RUSTWRATH_ADDON_MODE`, and
  `RUSTWRATH_ADDONS_PATH`. No credentials or endpoints are exported.
- `quest_trace.rs` validates and bounds those values, then writes them into the snapshot header.
  Invalid, empty or overlong values become null; hashes are normalized to uppercase or null.
- `collect-diagnostics.ps1` prints the new identity fields in its report header.
- A focused Rust unit test covers valid values and rejection of oversized/invalid ones.

## Boundaries

No gameplay path changes. No Cargo, client, server or game data locally; CI is the build/test
authority. The launcher file is shared with the separate release-recovery guard branch; this
change is confined to the environment block before `Start-Process`.
