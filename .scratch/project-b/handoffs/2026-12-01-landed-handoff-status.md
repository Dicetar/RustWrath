# Mark landed Wrath handoffs as landed

Status: in progress
Owner: Pi / Claude Opus 5.5
Branch: docs/landed-handoff-status
Issue: 2
Next: update the stale landed handoff headers, verify the Markdown-only diff, and push the task branch

## Scope

Tracker hygiene only. The affected Wrath implementations are already present on `origin/main`; this task updates their handoff status so `scripts/agent-tasks.sh` does not advertise completed work as active. No Rust, Cargo, game-client, server, or database work is included.

## Evidence before the edit

- `origin/main` is `2dccfba0622d76f9baeffc35d218a4cef7b08755`.
- `crates/benilla-app/src/wrath_threat_presentation.rs` is present on `origin/main` through commit `5aa91a887`; the existing handoff still says `Status: in progress`.
- The boss-frame implementation is present through synchronization merge `deec7a815`; its handoff still says `implementation complete; pending final merge, push, and CI`.
- Instance lockouts and the server-first chat path are present in the landed encounter feed and instance owner; the older combined handoff still says source-observed only.
- The integration checkout remains untouched; it has an unrelated untracked owner diagnostic directory.

## Verification

- Markdown-only change; no Cargo, client, server, or database run is authorized or needed.
- CI for the current `origin/main` SHA is already running naturally as GitHub Actions run `46716009710`; this documentation branch does not trigger a code CI run.
