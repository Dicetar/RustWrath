# 27 — Recover from death and reject invalid actions

**Status (2026-12-10 audit):** Partly done. The dead-reconnect corpse re-query is in `origin/main` (`5cd462cc3`; tests `reconnect_while_dead_resends_corpse_query` and `no_duplicate_corpse_query_after_reconnect` in `death/mod.rs`), and ledger rows D07/D08 are recorded (`ede7c8d2f`). `SMSG_RESURRECT_FAILED` is not a source gap: the reference handler `0x006CE470` only calls `CGGameUI::UpdateActivePlayer()`, and AzerothCore registers the opcode `STATUS_NEVER`. The combat-core reconnect test is covered behaviourally in `crates/benilla-combat-core/tests/reconnect.rs` (branch `fix/27-combat-reconnect-tests`) without editing the ticket-owned `core.rs`. Open: the live death→release→resurrect, dead-reconnect and refusal/resource checks, plus the instance/transport corpse and pet edges recorded in the ledger.

**Status:** ready-for-agent

**Plan reference:** C12. Owner approved ticket sizes and blockers on 2026-10-25. See [the approved completion queue](../completion-index.md).

**Implementation state:** Acceptance open — existing code may cover part of this slice; inspect the current checkpoint before starting.

**What to build:** The player can die, release/recover/resurrect in the selected scenario, and sees correct refusal of actions that are unavailable.

**Blocked by:** [25 — Perform normal attacks and one real spell](25-ordinary-combat-slice.md)

**Related existing issues:** [09](09-b007-gameplay-loop-slice.md). These are traceability links, not additional blocking edges; existing issues and evidence are preserved.

**Suggested owner:** GLM.

## Acceptance

- [ ] Demonstrate death, corpse/ghost state and the selected valid resurrection/recovery path.
- [ ] Reconnect while dead and after recovery; restore the authoritative state without duplicate entities.
- [ ] Exercise one rejected action before and after a state transition and show resources/outcomes remain correct.
- [ ] Clear stale casts, targets, predicted movement and agent intents when their lifecycle expires.
- [ ] Record remaining death/instance/pet edge cases in the compatibility ledger.

## Boundaries and handoff

Use a disposable declared lab character under authorization. Do not extrapolate one recovery path to all class/instance mechanics.

Keep the slice within one fresh implementation context. If exploration reveals additional independent behavior, identify the smallest complete child slices before expanding scope. Read the current project context, relevant skill/rules and source checkpoint. Preserve unrelated edits and existing ownership.

Execution checks described above are acceptance requirements, not authorization. Follow explicit permissions applicable to the executing agent. Report source implementation, compilation and runtime evidence separately. An unexecuted required check remains UNKNOWN. Do not commit, deploy, start services or mutate live state merely because this published ticket exists.

Handoff: exact source identity and changed paths; externally visible behavior; evidence actually collected; unresolved acceptance; next dependent slice. Close only after acceptance is supported. See [the completion plan](D:/WOW/PROJECT_B_COMPLETION_PLAN.md) for the mandatory full stock-client replacement release gate.

## Source gap table (2026-11-22)

| Acceptance / behavior | Status | Source owner (file:function) | Gap or ticket |
|---|---|---|---|
| Death, corpse/ghost state, and the valid resurrection/recovery paths (acceptance 1) | Covered | crates/benilla-app/src/death/mod.rs (feed_death, signal_death, DeathSteps::apply); crates/benilla-app/src/death/net.rs (on_corpse_query, on_resurrect_request, on_spirit_healer_confirm, on_death_release_loc, note_corpse/recheck_corpse/forget_corpse); crates/benilla-app/src/target/died.rs (death legs: target clear, cast cancel, loot release, signal_death_state) | None in source; unit-tested in death/mod.rs, death/net.rs and target/died.rs. A live demonstration (death to release to resurrect or corpse reclaim) is owner-run against a live server. |
| Reconnect while dead and after recovery; restore authoritative state without duplicate entities (acceptance 2) | Source covered for the corpse ask; Blocked: needs owner run | crates/benilla-app/src/net/session.rs (disconnected keeps the self avatar, despawns other entities once, clears session-scoped caches); crates/benilla-app/src/death/net.rs (on_session_end resets DeathNet; end_session_death_feed clears DeathFeedState; corpse-guid latch note_corpse/recheck_corpse/forget_corpse); crates/benilla-app/src/death/mod.rs (feed_death) | Duplicate-entity protection (single retained self avatar; index.retain) is covered and tested in session.rs. feed_death now sends exactly one MSG_CORPSE_QUERY when a returning body is dead or a ghost with no mirror, latched by DeathFeedState::mirror (`5cd462cc3`, tests `reconnect_while_dead_resends_corpse_query` and `no_duplicate_corpse_query_after_reconnect`). Remaining: live corpse position/range after a dead reconnect, and a transport-bound corpse whose transport guid the parser drops (ledger D09). |
| Rejected actions refused before and after a state transition: swing (dead target, out of range, bad facing), cast while dead unless castable-while-dead, cast cancelled on own death (acceptance 3, refusal half) | Covered | crates/benilla-app/src/swing_refusal.rs (apply_swing_refusals, show_swing_refusal); crates/benilla-app/src/spell/usable.rs:385 (is_dead_or_ghost gate with ATTR_CASTABLE_WHILE_DEAD); crates/benilla-app/src/target/died.rs (unit_died/own_death_cast cancel_reaping); crates/benilla-app/src/death/mod.rs (DeathSteps::use_soulstone abort_cast) | None for the refusal itself; unit-tested (swing_refusal latch/error keys, target/died.rs cast-popped-on-death test). |
| Resources/outcomes remain correct before and after the transition (acceptance 3, outcome half) | Blocked: needs owner run | Refusal paths above | Source shows the refusal; proving health, durability, soulstone and cooldown outcomes remain correct across death-to-recovery requires exercising a rejected action pre- and post-transition on a live client+server. Not provable from source. |
| Clear stale casts, targets, predicted movement and agent intents when their lifecycle expires (acceptance 4) | Covered | crates/benilla-app/src/target/died.rs (unit_died deselects the selection; cancels an in-flight cast with REASON_TARGETS_DEAD; own_death_head cancels with REASON_ERROR); crates/benilla-app/src/death/net.rs (on_clear_target to DeselectGuid from SMSG_CLEAR_TARGET); crates/benilla-app/src/combat_playback.rs (advance_playback: die clears the engine's running action and held request on player death; revival rebuilds a fresh engine); crates/benilla-combat-core/src/core.rs (reconnect clears buffer, pending and gesture, emits Reconnected) | Casts/targets unit-tested in target/died.rs. Predicted-movement clearing covered via combat_playback; combat-core reconnect intent clearing is now covered by behavioural tests in crates/benilla-combat-core/tests/reconnect.rs (branch fix/27-combat-reconnect-tests), which do not edit core.rs. |
| Record remaining death/instance/pet edge cases in the compatibility ledger (acceptance 5) | Partial (recorded) | The ledger is .scratch/project-b/compatibility/first-loop-behaviors.md: D07 (instance-bound corpse) and D08 (pet death/revive) are recorded (`ede7c8d2f`), and the 2026-12-10 audit corrects D05 and adds D09 (transport-bound corpse) | D08's Revive Pet command has no server implementation (AzerothCore's HandleStableRevivePet only logs "Not implemented"), and D07/D08/D09's T/P cases remain live-only. No source function can promote them without a live client+server. |

Row totals: Covered 3, Partial 1, Blocked 2.

## Small tickets

- **Re-query the corpse on a reconnect while dead. Done (`5cd462cc3`).** Behavior: on the first frame the returning self body is dead or a ghost, send exactly one MSG_CORPSE_QUERY so corpse position and range are restored after a dead reconnect. Files: crates/benilla-app/src/death/mod.rs (feed_death), crates/benilla-app/src/net/session.rs (world/reconnect entry); well under 300 lines added. Acceptance: (1) exactly one CorpseQuery is sent on dead-or-ghost return after a reconnect; (2) no duplicate query while an answer is pending; (3) the post-release ghost-to-alive query is unchanged. Named tests: `reconnect_while_dead_resends_corpse_query` and `no_duplicate_corpse_query_after_reconnect` in death/mod.rs tests, driven by the headless client with a captured NetCommands channel.
- **Unit-test combat-intent clearing on reconnect. Covered by queue 9 in a new integration test file.** Behavior: core::reconnect clears the input buffer, pending inputs and gesture and emits Reconnected, so stale intents cannot replay in the new epoch. File: crates/benilla-combat-core/src/core.rs (reconnect) stayed untouched; the tests are crates/benilla-combat-core/tests/reconnect.rs on branch `fix/27-combat-reconnect-tests`, using only the crate's public surface. Acceptance: (1) reconnect with a newer epoch resets session/player/clock and clears buffer, pending and gesture; (2) an older or equal epoch is rejected with SessionNotAdvanced; (3) the Reconnected event carries the new epoch, session and player. Named tests: `reconnect_clears_buffer_pending_and_gesture`, `reconnect_rejects_stale_epoch` in tests/reconnect.rs.
- **Record instance and pet death edge cases in the compatibility ledger. Done for D07/D08 (`ede7c8d2f`); D05 corrected and D09 added in queue 9.** Behavior: add instance-bound corpse (corpse map differs from display map) and pet-death edge rows to the death section. File: .scratch/project-b/compatibility/first-loop-behaviors.md (doc only, roughly 30 lines); no source change. Acceptance: (1) new rows with N/R/T/P cases; (2) each row marked Partial/Missing/Blocked with a source owner; (3) no live claim — evidence is live-only. Named test: none (doc ticket); the live check is listed below instead.
- **Live-only checks (not source tickets).** Corpse restoration after a dead reconnect, health/durability/soulstone/cooldown outcomes before and after a rejected action across a transition, the instance-bound corpse marker/route, and a real dead-pet revive require a live client+server run and remain blocked in this audit.

## Evidence refresh (2026-11-24)

The death/recovery rows retain their source-only classifications. Landed evidence `4904db731` and
`ede7c8d2f` preserves the issue-27 audit and adds compatibility-ledger rows D07 (instance-bound
corpse) and D08 (pet death/revive). D07 remains Partial with live proof required; D08 remains Partial
for dead-pet refusal/gating and Missing for the Revive Pet command. No runtime behavior is promoted
to Covered.

## Evidence refresh (2026-12-10)

Rechecked against `origin/main` at `7bee21b69`:

- `5cd462cc3` (merged `a047d4119`) implements the dead-reconnect corpse ask and its two named
  tests; the 2026-12-04 line's "no re-query on reconnect yet" is stale.
- `SMSG_RESURRECT_FAILED` needs no app change: the reference's `Packet_SMSG_RESURRECT_FAILED`
  (`0x006CE470`) only calls `CGGameUI::UpdateActivePlayer()`, whose alive/dead state the
  descriptor-driven death feed already derives, and AzerothCore registers the opcode
  `STATUS_NEVER` (never dispatched).
- `CMSG_STABLE_REVIVE_PET` is not a usable gap: AzerothCore's `HandleStableRevivePet` only logs
  "Not implemented" (`NPCHandler.cpp:634-637`), so wiring the verb would have no server effect.
- The combat-core reconnect intent clearing is covered by `reconnect_clears_buffer_pending_and_gesture`
  and `reconnect_rejects_stale_epoch` in `crates/benilla-combat-core/tests/reconnect.rs`, a new
  file; the ticket-owned `core.rs` is not edited.
- A transport-bound corpse remains a source gap: the corpse-query parsers drop the packet's
  trailing transport guid. It is recorded as ledger D09.

No runtime behavior is promoted to Covered; every live-only case stays UNKNOWN.



