# Nightly: release-set startup health marker

Status: landed on main (3daae22ea, merge f3bace042)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: fix/release-health-marker
Issue: none
Next: the integrator can land; no Cargo, client, server or game data was run

Base: `origin/main` `2f66b9717` (latest main at admission).
Basis: the owner's 2026-11-28 private-alpha assessment names the default release-set health
check as a gap: without a predicate it accepts a process that stayed alive, which is not proof
that the client reached its interface. The selector-change guard is a separate ready branch
(`fix/release-recovery-selector-guard`); this slice supplies the missing startup check.

## Problem

`launch-client.ps1` records `health_check=running` when no predicate is supplied. A client that
starts and then fails before its glue interface is built is treated the same as a healthy one,
so the manual recovery path cannot distinguish "started" from "reached the login screen".

## Change

- `release-set.ps1` gains `Test-ReleaseStartupMarker`, which reads the run's `stdout.log` and
  `stderr.log` with shared read access and looks for the client's own
  `ui_script: stock glue up` or `ui_script: in-game UI up` marker.
- `launch-client.ps1` gains `-WaitForStartupMarker`. It is valid only for a release set, cannot
  be combined with `-HealthPredicate` or `-SkipHealthCheck`, and installs the marker predicate.
- The launch record gains `health_check_mode=predicate|process-alive|skipped|disabled`.
- A release-set launch without a predicate warns that `health_check=running` means only that the
  process stayed alive. The default behavior is otherwise unchanged.
- `release-set.tests.ps1` covers a marker in stdout, a marker in stderr, a missing marker and a
  missing log directory.

## Changed

- `release-set.ps1`: `Test-ReleaseStartupMarker` reads `stdout.log` and `stderr.log` with
  shared read access and looks for `ui_script: stock glue up` or `ui_script: in-game UI up`.
- `launch-client.ps1`: `-WaitForStartupMarker` is release-set only, conflicts with
  `-HealthPredicate` and `-SkipHealthCheck`, and installs the marker predicate. The launch
  record gains `health_check_mode`. A process-alive-only launch warns that it is not a login or
  world check.
- `release-set.tests.ps1`: stdout, stderr, unrelated text and missing-directory cases.
- The assembly guide documents the opt-in marker and the meaning of `health_check=running`.

## Verification

- Static parser: `release-set.ps1`, `launch-client.ps1` and `release-set.tests.ps1` parse
  with 0 errors.
- `tools/release-set.tests.ps1`: **64 passed, 0 failed**, including the four startup-marker
  cases. The default health check remains process-alive; this slice does not change it.
- No Cargo, client, server or game data. The test harness writes only under
  `F:\AI\tmp\opencode`. CI compiles the workspace but does not execute PowerShell tests.
- CI 46203347000 (push `3daae22ea`): **success**, `gates` 8m47s and `windows` 4m34s.
  The push changed only PowerShell and docs, so `changed` selected no Rust crates.

## Boundaries

The selector-change guard and this slice touch different parts of the same launcher/library and
are intended to merge together. Automatic updates, crash recovery redesign and package assembly
remain out of scope.
