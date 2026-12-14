# DeepSeek ticket run, 2026-12-14: queue revalidation and ticket 04 pass-2 decoders

Status: ready to merge
Owner: OpenCode / DeepSeek
Branch: docs/deepseek-ticket-run
Issue: none
Next: Integrator lands `feat/pass2-opcode-decoders` and this note; the owner then has the decisions and run items listed below.

Revalidated against `origin/main` `d65264c2c` on 2026-12-14. This is the queue from the
2026-12-07 OpenCode / DeepSeek prompt. Items 1, 2, 3, 4 and 6 were already complete and landed
on current `origin/main`; item 5 had one remaining source slice, finished on
`feat/pass2-opcode-decoders`. No work was redone and no visible/owner-run item was claimed.

## Branches pushed

| Branch | Queue item | What it does | Status / CI |
|---|---|---|---|
| `feat/pass2-opcode-decoders` | 5 (ticket 04) | Finishes the five remaining pass-2 decoders/fixtures: SMSG_FEATURE_SYSTEM_STATUS, SMSG_SEND_UNLEARN_SPELLS, SMSG_LEARNED_DANCE_MOVES (decoded, wired through `parse`/`decoder_family`, no app consumer yet), CMSG_MOVE_FALL_RESET and CMSG_MOVE_CHNG_TRANSPORT encoders; ledger §5 and ticket 04 updated. Note: `.scratch/project-b/handoffs/2026-12-14-pass2-opcode-decoders.md`. | Ready to merge. **CI 49406664909 green**: compiles; `benilla-app` 7094 passed, 52 ignored; `benilla-protocol-wrath` 191 passed, 1 ignored; all three new fixtures passed. |
| `docs/deepseek-ticket-run` | — | This summary. | Ready to merge; Markdown only, no CI. |

No code was pushed to `main`, nothing was force-pushed, and no CI run was dispatched. The code
branch was pushed once; the follow-up note commit (Markdown only) started no second run.

## Queue revalidation (not redone)

| Queue item | Evidence on `origin/main` `d65264c2c` | Result |
|---|---|---|
| 1. Dead references in tickets | `docs/ticket-reference-repair` landed (`6824c68f1`, `4c30bfa52`); audit `2026-12-07` update records the repair. Re-grepped tickets 16, 18, 19, 20, 21, 22, 23, 30, 31, 32: remaining mentions are retirement/last-commit notes (`da654b846`, `838b03f89`) or historical audit annotations; 19/21 cite none; 22 points at `crates/benilla-dev/src/preflight.rs`; 23 at `crates/benilla-protocol-wrath/src/gameplay{,/mover_control}.rs`; 18 at `ui_quest_log.rs` + protocol `quest_poi.rs`. | Already done; no change. |
| 2. Ticket 18 stock ledger | `audit/stock-ledger-2026-12-07` landed (`8a89ff07d`, merge `9f5e7cdd0`). Top status line: **WORKING 0 · PARTIAL 31 · BROKEN 1 (D03 Spellwright, retired) · UNKNOWN 0** of 32, with per-row evidence and the exact missing piece in "2026-12-07 ledger re-check"; later 2026-12-09/10 source slices appended. | Already done; D03 needs an owner decision. |
| 3. Ticket 20 variant ledger | `docs/m2-ledger-completion` landed (`9ccd2444e`, merge `01b15617a`). `docs/architecture/m2-variant-ledger.md` has the route actor/player-variant and diagnostics sections; v264 track tests at `crates/benilla-m2/src/track.rs:436,493` and M2 error test at `error.rs:41` are on main. | Already done; only the owner visual run remains. |
| 4. Latent aura bug | Closed on main by `fcacd9f81` and `81c2f93c0`: `push_aura_fields` (`crates/benilla-app/src/wrath.rs:14698`) maps Wrath effect bits 0..2 into donor liveness bits (`effects << 1`) and `unit_aura()` tests `AURA_FLAG_EFF_INDEX_MASK = 0x0E` (`crates/benilla-protocol/src/messages/update_object/fields/mod.rs:153`, `fields/unit.rs:180`). Tests `push_aura_fields_projects_spell_flags_levels_and_applications_into_object_fields` and `wrath_aura_projection_honors_spell_cancel_restrictions` cover it. | Already fixed; no change. |
| 5. Ticket 04 pass-2 probes | Prior pass (`feat/pass2-opcode-probes`, CI 47735746323) pinned the ids and added the `SMSG_INSTANCE_DIFFICULTY` fixture but left ledger §5's five-message decoders/fixtures box unchecked. Finished on `feat/pass2-opcode-decoders` (above). | Done at source; compile probe/captures owner-run. |
| 6. Tickets 10 and 30 live-change subject | `docs/architecture/live-change-item-subject.md` is on main; tickets 10 and 30 carry the 2026-12-07 proposed status line for owner decision. | Already proposed; awaits owner decision and run. |

## What each open ticket still needs from the owner

| Ticket | Still needed |
|---|---|
| 04 | Owner-run compile probe of `wow_world_messages` 0.3 for messages with no local decoder, live captures of the movement acks (`CMSG_MOVE_TIME_SKIPPED`, `CMSG_MOVE_NOT_ACTIVE_MOVER`, the collision-height pair), and the full AfterAddToMap conditional send list from captures. |
| 10, 30 | Decide the live-change subject (proposal: `item_template` replace on 861000, A→B→A, read-through) and the sanctioned WM selector; then run the proof and file the packet. |
| 16, 17 | Receiver handshake/store run and WM consumption with fallback evidence. |
| 18 | Owner decision whether to retire D03 from the fixed 32-row denominator or replace it with the new live-change subject; owner-recorded visible/receiver evidence for each PARTIAL row (no row reaches WORKING from source alone). |
| 19, 21 | Visible base-profile render, water extent/height/transitions and no-fall-through, base-vs-owner profile comparison. |
| 20 | Base-profile visual run for the route actors and player model. |
| 22–28, 31, 32 | The visible/receiver halves of the lifecycle, movement, travel/reconnect, combat, quest/loot/reward, death/recovery, reload and WM publication tickets; 32 also needs WM's sender half in `D:/WOW/wm-project`. |

Tickets 12, 13, 14, 15, 17, the G06/H01 series, the owner run sheet and the server-not-live list
were left to the parallel ClaudeJr session as instructed.

## Found while working; candidate tickets

1. **D03 denominator decision (ticket 18).** Spellwright is retired (owner decision 2026-12-05), so the one BROKEN row is a decision item: either remove it from the 32-row denominator or replace it with the item upsert subject proposed for tickets 10/30. Owner decision, not a code branch.
2. **Ticket 19 header stale (small docs hygiene).** Its top status line is still only the 2026-12-04 audit, though the audit's 2026-12-05 update and the 2026-12-10 liquid/material ledger record its later landed slices; candidate docs sweep only.
3. **Ticket 04 new decoders have no app consumer yet.** SMSG_FEATURE_SYSTEM_STATUS, SMSG_LEARNED_DANCE_MOVES and SMSG_SEND_UNLEARN_SPELLS are decoded and classified, with `translate_gameplay` ignoring them (AzerothCore currently sends unlearn count 0 and no route behavior reads dance/voice/complaint state). Only ticketed if a future route needs that behavior; not needed for the queue.
4. **Prior candidate `GetArenaTeam` is resolved on main** (`c4d5e7907`, `19875c6f2`, `bf5410097`, `f63cb5098`), so it should not become a ticket.

## Process notes

- No Cargo, rustc, client, launcher, server or database command was run. The only verification was source/reference reading and `rustfmt --edition 2021 --check` on changed Rust files (passed); CI did the compile and tests.
- Work was done in worktrees `D:/Projects/wow/worktrees/pass2-opcode-decoders` and `deepseek-ticket-run` from `origin/main`; `D:/Projects/wow/client` was not edited.
- The previous queue 1/2 summary (`2026-12-07-deepseek-ticket-run.md`) remains on main and was not rewritten.
