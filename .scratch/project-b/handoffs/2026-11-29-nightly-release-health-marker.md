# Nightly: release-set startup health marker

Status: in progress
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: fix/release-health-marker
Issue: none
Next: add a tested startup-log marker check and make process-alive-only health explicit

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

## Boundaries

No Cargo, client, server or game data. The focused PowerShell test writes under
`F:\AI\tmp\opencode`; CI compiles the workspace but does not execute PowerShell tests.
The selector-change guard and this slice touch different parts of the same launcher/library and
are intended to merge together.
