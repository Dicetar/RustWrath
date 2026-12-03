# Packaged launcher: startup-marker health check

Status: ready to merge
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: fix/packaged-startup-marker
Issue: 12
Next: land on main; the owner runs the packaged launch with -WaitForStartupMarker on the second machine.

## Why

The release campaign's "manual package recovery" gate named one agent-doable gap: the assembled
candidate does not ship `release-set.ps1`, so `-WaitForStartupMarker` refused every packaged
launch (its predicate called `Test-ReleaseStartupMarker`, which lives in that module). A package
health demo was therefore impossible without a release set.

## What changed

- `tools/launch-client.ps1`:
  - `-WaitForStartupMarker` now accepts an assembled release (a directory with
    `release-manifest.json`) as well as a release set. A developer checkout still refuses it.
  - `Test-ClientStartupMarker` is a self-contained copy of the marker read (stdout/stderr, the
    two glue-interface lines, or a caller marker), so the candidate needs no extra file.
  - `$isRelease` is computed before the gate; the later checks are unchanged.
- `tools/launch-client-startup-marker.tests.ps1`: extracts the function from the real script and
  tests stdout, stderr, no marker, missing directory and a caller marker.
- `docs/architecture/windows-release-assembly.md`: both launch paths can require the marker; the
  candidate carries the test itself.

## Evidence

- `launch-client-startup-marker.tests.ps1`: 6 passed, 0 failed.
- `release-set.tests.ps1`: 73 passed, 0 failed.
- `assemble-windows-release.tests.ps1`: 23 passed, 0 failed.
- Both scripts parse (the marker test parses `launch-client.ps1` through the PowerShell AST).
- No client, build or game install was touched.

## Not proven

- A real packaged launch with `-WaitForStartupMarker` and the marker in its run log. That needs
  the owner's second machine / game data / client run; the command is
  `& .\tools\launch-client.ps1 -DataPath '<Data>' -AssetProfile wm-hd -WithAddons $true -WaitForStartupMarker`.
- The configured timeout/health window still applies; the marker only proves the glue interface
  came up, not login or world entry.
