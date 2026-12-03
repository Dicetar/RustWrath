# Nightly: candidate identity in the interaction snapshot

Status: landed on main (bb7b32fcf, merge be95f44c1)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: fix/diagnostics-candidate-identity
Issue: none
Next: the integrator can land; no Cargo, client, server or game data was run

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

## Changed

- `tools/launch-client.ps1` exports the already-computed package version, package-manifest
  SHA-256, asset-manifest SHA-256, addon mode and addons path to the client. The values are set
  after the release-set identity is known and before `Start-Process`; no credentials or
  endpoints are exported.
- `crates/benilla-app/src/quest_trace.rs` adds a bounded, validated `CandidateIdentity` to the
  recorder source and writes `package_version`, `package_manifest_sha256`,
  `asset_manifest_sha256`, `addon_mode` and `addons_path` into the snapshot header.
  Malformed, empty or oversized values become null.
- `tools/collect-diagnostics.ps1` prints those fields in the flight-recorder summary.
- `docs/launching.md` and the resident-diagnostics RFC name the new header fields.

## Verification

- `rustfmt --edition 2021 --check crates/benilla-app/src/quest_trace.rs`: clean.
- Static parser: `launch-client.ps1` and `collect-diagnostics.ps1` parse with 0 errors.
- Focused Rust tests added: `the_snapshot_names_the_launched_candidate` and
  `candidate_identity_rejects_malformed_values`. They were not run locally; CI compiles and
  runs the `benilla-app` tests because this push changes that crate.
- No Cargo, client, server or game data locally. CI is the build/test authority.
- CI 46190800098 (push `bb7b32fcf`): **success**, `gates` 25m18s and `windows` 27m0s.
  `changed` selected `benilla-app` on both jobs, so the new focused tests actually ran.

## Boundaries

No gameplay path changes. The launcher file is shared with the separate release-recovery guard
branch; this change is confined to the environment block before `Start-Process`.
