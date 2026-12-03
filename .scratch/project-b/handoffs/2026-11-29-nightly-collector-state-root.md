# Nightly: collector uses the package state root

Status: landed on main (37efec1e8, merge 49377c9d2)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: fix/collector-package-state-root
Issue: none
Next: merge with the next source push; the collector is a tools/docs change, not runtime proof

Base: `origin/main` `21267ab82942a6c23b298050b08ff2f485195e49` (integration of the P1
diagnostics branches and reply-queue health).

## Problem

`tools/launch-client.ps1` puts an assembled candidate's logs under
`%LOCALAPPDATA%\RustWrath\benilla-config` (or the launch's absolute `-StateHome`). The shipped
collector defaulted to `<candidate>/benilla-config`, so a tester who did not first set
`BENILLA_HOME` by hand got "No launcher logs directory found" from the immutable candidate
instead of the run they just played. The launcher's automatic exit watcher inherits
`BENILLA_HOME` and was unaffected; the documented **manual** fallback, run from a fresh shell,
was the path that failed. The launch guide carried that manual environment-variable workaround.

## Change

- `collect-diagnostics.ps1` resolves the state root in the same order as the launcher:
  explicit `-StateHome` (must be absolute) > `BENILLA_HOME` > the packaged default
  `%LOCALAPPDATA%\RustWrath\benilla-config` when `release-manifest.json` is present > the
  checkout's own `benilla-config`.
- The resolved state root is printed in the report and written as `stateRoot` in the
  machine-readable triage JSON, so the owner can see which root was read.
- A packaged candidate with no `LOCALAPPDATA` refuses with a message that names
  `-StateHome`; it does not silently scan the wrong directory.
- When the newest flight-recorder snapshot predates the selected run, the report says the
  fallback snapshot may describe an earlier launch, and the JSON sets
  `flightRecorderSnapshotPredatesRun`; the rows are not silently attributed to this run.
- The launch and diagnostics guides drop the manual environment-variable step and document
  `-StateHome`.

## Verification

- `tools/collect-diagnostics.tests.ps1`: **15 passed, 0 failed**, covering the packaged
  LocalAppData default, the launcher's `-RunDir`-only exit-watcher call, `-StateHome` over
  `BENILLA_HOME`, the checkout default, the absent `LOCALAPPDATA` refusal, the relative-path
  refusal, a fresh snapshot not marked stale and a stale fallback snapshot warned in both the
  report and JSON. The test writes only under `F:\AI\tmp\opencode` and removes its root.
- `collect-diagnostics.ps1` and its test parse with 0 errors.
- No Cargo, client, server or game data run. CI selection treats this as a root-only change,
  so it compiles the workspace but runs no package tests.
- CI 46260176394 (main e2aef9dc6, includes this change): **success**, `gates` and `windows`.

## Boundaries

No gameplay, protocol or packaging contents change. The candidate still ships the same six
files; only the collector's state-root resolution and documentation changed.
