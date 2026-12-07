# Revalidate the landed source slices (22, 23, 28, 31, 32)

Status: ready to merge
Owner: OpenCode / DeepSeek
Branch: docs/revalidate-landed-slices
Issue: none
Next: Integrator lands it; the remaining work on each ticket is the owner-run half.

## What this is

Queue items 4 and 5 of the 2026-12-07 ticket run. The audit's 2026-12-05 update says the
agent-doable source slices for tickets 23, 28, 31 and 32, and ticket 22's generation-aware
cleanup, all landed on 2026-12-04/05. This pass re-read each claimed slice on current
`origin/main` (`93aceedce`) and records the current evidence in the ticket files instead of
redoing the work. Docs-only; no code, no Cargo, no client or server.

## Result per ticket

| Ticket | Landed commit(s) | Current evidence | Left |
|---|---|---|---|
| 22 | `a247485e9`, `b694cf355` | `retire_wrath_generation` (`crates/benilla-app/src/wrath.rs:14247`) clears aura anchors, target/nameplate bindings; tests at `wrath.rs:22914,22970` | Owner-visible connected lifecycle |
| 23 | `4722c2d02`, `53b27c659` | Pose adopted moving or at rest (`wrath.rs:16042`); `MovementTolerance` resource (`net/motion/remote.rs:239`, boot `net.rs:165`); forced-mode audit test (`wrath.rs:19554`); `a_moving_correction_snaps_pose_and_traces` (`:19480`), `tolerance_config_loads` (`player/wire_in.rs:745`) | Owner walk/stop/turn/jump + tolerance |
| 28 | `0f854e212` | Non-cast `Sent` (`wrath.rs:5130,5520`); `wm_action_sent_milestone_non_cast` (`:22726`) | One live action and one live refusal |
| 31 | `c7e0f448c` | Eviction tests (`world_assets/mod.rs:1848,1865`); rollback (`profile_source.rs:808`, tests `:1403`); revision/scope in the trace (`quest_trace.rs:133,143`); affected inputs (`lifecycle.rs:1315,1448`) | Live asset/Lua reload proof |
| 32 | `72354ab2c` | Identity/hash (`profile_source.rs:330,335`), `ContentOffer` (`wm-native/frame.rs:273,309`), status observation (`observation.rs:1225,1242`), rollback (`:1403`), mode gate (`:1459`) | WM sender half + live proof |

Every test name the tickets list exists on `main`; nothing needed writing again.

## Checks run

- Grep and source reads over `crates/` on `origin/main` `93aceedce` for each named symbol and
  test, plus the aura-flag path (see the run summary note).
- Not compiled, not run: no `cargo check/test`, no client, no server. Markdown-only push, so no
  CI run is expected.

## What is left

Only the owner-run halves named above; no agent-doable source work remains in these five tickets.
