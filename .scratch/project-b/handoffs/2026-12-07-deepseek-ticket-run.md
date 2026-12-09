# DeepSeek ticket runs: branches and what is left

Status: ready to merge
Owner: OpenCode / SubQ Savant
Branch: docs/deepseek-ticket-run-2
Issue: none
Next: Integrator lands the five ready branches; the owner then has the two decisions below.

Every branch of queue 2 was cut from `origin/main` at `5788a3648`, the commit each item was
revalidated against on 2026-12-09. All work was done with SubQ Savant 1.4 Free (OpenCode Go).
Docs-only branches run no CI; every code branch has a green run.

## Queue 2, 2026-12-09 (`docs/2026-12-07-deepseek-queue-2.md`)

| Branch | Queue item | What it does | CI |
|---|---|---|---|
| `fix/ranged-bow-hand-origin` | 1 | The reticle's sight (`flight_strike`) and the lock/hip arrival mark start at the ranged weapon's hand attachment (a bow's left hand, the others' right), the chest as fallback. | **CI 48286542784 green**: compiles; `benilla-souls` 73 passed, 1 ignored, both new tests included. |
| `fix/early-enchant-tooltip` | 2 | Mirrors `R.scale` in Rust (`early_enchant_scale`) with a test that reads the Lua `SCALE` table and pins every breakpoint, every midpoint and both ends. The visible tooltip line still needs the family's full value and label on the client (see below). | **CI 48289554657 green**: compiles; `benilla-app` 6995 passed, 52 ignored, the new test included. |
| `fix/wand-timing-fallback` | 3 | A wand's dodge-cancel window and recovery deadline are rewritten from its cast clip's own length and release once `WAND_CAST_ANIM` is known, the one-second fallback until then. | **CI 48287301108 green**: compiles; `benilla-souls` 72 passed, 1 ignored, the new test included. |
| `fix/arrow-scenery-objects` | 4 | `bolts::Scenery` accepts every physics collider, so arrows strike doors and transports (and their WMO cargo). Finding: those already had colliders on the default layer the query sees; only the `PickOccluder` predicate excluded them. | **CI 48287809979 green**: compiles; `benilla-app` 6994 passed, 52 ignored. |
| `docs/aim-while-locked` | 5 | Decision note: keep manual aim off under a lock, or allow it and redefine what the lock does (it recommends keeping it off until the ranged lock has a job). | none (Markdown) |

## What the owner still has to decide

- **Item 2, the early-enchant tooltip value.** The curve is ready; the value and the label are
  not sent to the client (`RWENCH` carries ID, Flags, MinLevel and Name only, and the early rows
  have no effects). The note names the two routes: a machine-readable suffix in the server-side
  names (no client restart), or a new `RWENCH` field (a restart change under ADR-0002).
- **Item 5, manual aim while locked.** The note lays out both options and what the lock would
  still do; no code changed.

## Process notes

- All five items were revalidated against current `origin/main` before work; none had landed.
  Item 2's server half (`aaf2f23fe`) had, but not the client tooltip.
- No Cargo, client, server or database command was run. Formatting was checked with `rustfmt`,
  and the early-enchant curve was checked against the real Lua under lupa.
- No branch was pushed to `main`, nothing was force-pushed, and no CI run was dispatched.

---

## Queue 1, 2026-12-07 (landed): the previous summary, kept in place

# DeepSeek ticket run, 2026-12-07: branches and what is left

Status: ready to merge
Owner: OpenCode / DeepSeek
Branch: docs/deepseek-ticket-run
Issue: none
Next: Integrator lands the six ready branches after reading each diff and note; the owner then has the decision/run items listed below.

Base for every branch: `origin/main` at the time it was cut (19bfaddd4 for the first three,
93aceedce for the rest). Docs-only branches run no CI; the one code branch has a green run.

## Branches pushed

| Branch | Ticket / queue item | What it does | CI |
|---|---|---|---|
| `docs/ticket-reference-repair` | queue 1 | Repoints every reference the tickets still had to documents deleted by `da654b846`, the moved `preflight.rs`/`net/gameplay` paths and the never-existing `ui_quest_poi.rs`; records that 19/21 no longer cite a deleted document and 20 was already corrected; adds the 2026-12-07 audit update. | none (Markdown) |
| `audit/stock-ledger-2026-12-07` | queue 2 (ticket 18) | 32-row re-check against `origin/main`: **WORKING 0 · PARTIAL 31 · BROKEN 1 · UNKNOWN 0**, with file:line evidence and the exact missing piece per row; corrects renamed/removed symbols and tests; D03 (Spellwright) is BROKEN because the owner retired it. | none |
| `docs/m2-ledger-completion` | queue 3 (ticket 20) | Adds the route-actor/player-variant and diagnostics sections to `docs/architecture/m2-variant-ledger.md`; records that the v264 track-key and M2 error-test items are landed. | none |
| `docs/revalidate-landed-slices` | queue 4 + 5 | Re-read tickets 22, 23, 28, 31 and 32's claimed source slices on `main`; all named tests exist, so only dated status lines were added — no work redone. | none |
| `feat/pass2-opcode-probes` | queue 7 (ticket 04) | Pins the pass-2 wire ids in `opcode.rs` with `pass2_opcode_probes_match_the_azerothcore_table`, adds an `SMSG_INSTANCE_DIFFICULTY` decode fixture, updates the ledger §5, records addon-chat at source. | **CI 47735746323 green**: compiles; `benilla-protocol-wrath` 176 passed, 0 failed, 1 ignored, both new tests included. Two earlier runs failed (rustfmt; a u16/u32 compare) and were fixed on the branch. |
| `docs/live-change-item-subject` | queue 8 (tickets 10, 30) | Proposes an `item_template` replace on spare entry 861000 (A → B → A) as the live-change subject, with an owner run sheet and an explicit read-through limit. **Proposed, for owner decision.** | none |

## Queue items that needed no branch

- **Queue 6, the latent aura bug** — already closed on `main`: `push_aura_fields`
  (`crates/benilla-app/src/wrath.rs:14046`) maps Wrath effect bits 0..2 to donor bits 1..3
  (`effects << 1`), and `unit_aura()` tests `AURA_FLAG_EFF_INDEX_MASK = 0x0E`
  (`crates/benilla-protocol/src/messages/update_object/fields/mod.rs:153`). Nothing to fix.
- Tickets 13, 14, 29, the G06 series, H01-08 and the excluded areas were left alone as instructed.

## What each open ticket still needs from the owner

| Ticket | Left |
|---|---|
| 04 | The owner-run compile probe of `wow_world_messages` 0.3 for the five undecoded messages, and a live capture of the movement acks; the full AfterAddToMap list needs captures. |
| 10, 30 | Decide the subject (the note proposes the item replace and asks for the sanctioned WM selector), then run A→B→rollback and file the proof packet. |
| 16, 17 | Receiver handshake/store run and WM consumption with fallback. |
| 18 | The owner-run half of each PARTIAL row, and a decision on D03: retire it from the 32-row denominator or replace it with the new live-change subject. |
| 20 | The base-profile visual run. |
| 22–28, 31, 32 | The visible/receiver halves; 32 also needs WM's sender half in `D:/WOW/wm-project`. |
| 19, 21 | Visible base-profile render, water/collision, base-vs-owner comparison. |

## Found while working; candidate tickets

1. **Retire or replace D03** in ticket 18's fixed denominator. It is the one BROKEN row and cannot
   be fixed — Spellwright is gone. The live-change item note is a candidate replacement.
2. **`GetArenaTeam`** is still the one empty-shape stub in `wrath_natives.rs`
   (`crates/benilla-ui/src/script/wrath_natives.rs:928`): it needs arena-team roster packets and a
   state owner. Named in ticket 18; it could be its own protocol slice.
3. **Ticket 29's retired citations** (`docs/opencode/live-change-integration.md`) were left as
   historical because 29 is dropped; a later docs sweep could mark them.
4. **Stock-client cache** for live item upserts (delete `Cache\\WDB`) is described in
   `CONTRACT.md`; if the alpha ever ships a stock client this belongs in the launcher guide.

## Process notes

- No local Cargo, client, server or database command was run, with one recorded exception: on
  `docs/ticket-reference-repair` I ran `scripts/doc-links.py` once before noticing it shells out
  to `cargo doc`; it exited 0 and the slip is recorded in that task note. Everything else was
  source and history review.
- No branch was pushed to `main`, nothing force-pushed, and no CI run was dispatched.
