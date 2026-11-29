# RustWrath release campaign — active state

Status: active
Owner: OpenCode / DeepSeek V4.1 Flash
Last updated: 2026-11-29
Campaign skill: `release-campaign` (global) + `references/rustwrath-private-alpha.md`

## Contract

One identifiable Windows package on a second machine: launch with intended data/addons, log in,
choose realm/character, play Firna's Northshire route through combat, quest, loot, turn-in/reward,
reconnect with authoritative state, and produce a diagnostic record tied to the package identity.

## Current verdict

**Not release-ready. Not feature-complete.** P0 owner-run gates remain; the project estimate is
~60% for the private alpha. Source-ready branches do not change that.

## Gates still open

- Assemble one candidate with a deliberate build choice.
- First launch on a second Windows machine.
- Login/realm/roster/world entry on that package.
- Full Northshire route, combat, quest, loot to bag, turn-in/reward.
- Reconnect with persisted quest/reward/inventory.
- Addon set for the alpha; broad compatibility is P2.
- Achievements/WM/Souls/building/generated spaces remain P2 / insufficient evidence.

## Landed on main (2026-11-29 integration)

- `fix/release-recovery-selector-guard` — recovery refuses a selector changed since launch.
- `fix/release-health-marker` — opt-in `-WaitForStartupMarker` startup health check.
- `fix/diagnostics-candidate-identity` — package/manifest/addon identity in the recorder header.
- `fix/frame-stall-attribution` — frame stalls name the preceding action/UI input.
- New `session_reply_queue` health rows: depth/peak/capacity, coalesced, dropped, overflowed,
  closed pushes and delivered, coalesced to one row per second plus a 30-second heartbeat, and
  attributed to the queue's own adopted scope.
- Achievements lane/handler-kind guard repair — restores the guard baseline that the
  cancelled pre-integration main run never reported.
- `collect-diagnostics.ps1` now reads a packaged run from `%LOCALAPPDATA%\RustWrath\benilla-config`
  (or `-StateHome`), so the documented manual fallback writes `latest-diagnostics.md`/tickets
  beside the run instead of into the immutable candidate; the launcher's exit watcher already
  inherited `BENILLA_HOME`. It prints the resolved root and marks a snapshot that predates the
  run as stale instead of silently attributing it.

These make the owner run diagnosable. They do not prove it.

## Next agent-doable queue

1. **Reconnect continuity evidence** — trace the persisted-state re-read on relog: what is
   re-requested, what is retained, and which transition the recorder names when the world
   re-entry is incomplete. Fix only a source defect found there. The source review found no
   login/roster/session defect to change; this is now an evidence question.
2. **Candidate identity receipt/tester command** — generate the exact tester command and
   package identity receipt from the assembled package so the owner can distribute it without
   editing docs.
3. **First broken transition from the owner package run** — once the run exists, fix only that
   transition.
4. **Named-alpha-addon workflows** — once the owner fixes the set, exercise its main workflows;
   broad compatibility remains P2.

## Stop conditions

Release contract met with evidence; or every remaining gate is blocked on the owner's build
choice, second machine, credentials, live client/server, or a destructive action, with the exact
package/SHA/command and expected evidence recorded.
