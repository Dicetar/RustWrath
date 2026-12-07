# Re-check the stock-replacement ledger (ticket 18)

Status: ready to merge
Owner: OpenCode / DeepSeek
Branch: audit/stock-ledger-2026-12-07
Issue: none
Next: Integrator lands it; the remaining work is the owner-visible half the ledger names.

## What this is

Queue item 2 of the 2026-12-07 ticket run: re-check every row of ticket 18's fixed 32-row
denominator (F01–F17, D01–D15) against current `origin/main` (`19bfaddd4`), correct the state with
file:line evidence, and name the exact missing piece. Docs-only; no crate, launcher or server file
changed. No Cargo, client, server or database command was run.

## Result

A new section, "2026-12-07 ledger re-check", in
`.scratch/project-b/issues/18-stock-replacement-inventory.md`, plus a dated status line at the top.

**Counts: WORKING 0 · PARTIAL 31 · BROKEN 1 · UNKNOWN 0 of 32.** The 2026-11-05 headline
(PARTIAL 25 · BROKEN 3 · UNKNOWN 4) is superseded by the same 32 rows' 2026-11-10 reconciliation
(PARTIAL 32) and by this pass; the only non-PARTIAL row is D03, Spellwright, which the owner
retired on 2026-12-05 and which therefore cannot be PARTIAL or WORKING.

No row becomes WORKING. Every PARTIAL row has an integrated source path and a named owner-run or
two-client check as its exact missing piece; a row becomes WORKING only on recorded visible or
receiver evidence.

## Corrections the re-check makes

- F03 `read_profile_sync` no longer exists; `open_profile_chain` is the entry point.
- F06 possession is state-backed now (`GetPossessInfo`), and `build_wrath_talent_views` is
  `build_pet_talent_views`.
- F16/D03 Spellwright is retired; `WM_FORGE3` and its round-trip test are gone from the tree.
- D11/D12 named tests were renamed and moved into `benilla-protocol-wrath`
  (`mail_list_reads_rows_bodies_and_attachments`,
  `party_member_stats_full_reads_every_defined_bit`); coverage still exists.
- D15: tracked achievements are real; `GetArenaTeam` is the one remaining named stub.

## Checks run

- Source review with ripgrep over `crates/`: every cited symbol and every named test was looked
  up on `origin/main` and its current line recorded; missing symbols were searched for a rename
  before being called missing.
- `docs/baseline/owner-decisions.md:101-116` read for the Spellwright retirement.
- Not compiled, not run: no `cargo check/test`, no client, no server. Markdown-only push, so no
  CI run is expected.

## What is left

The ledger is current at source level; closing rows needs the owner runs each row names (login,
combat, quests/loot, bank/mail/trade, party, LFG, calendar/runes/vehicles, reload, package).
D03 needs an owner/integrator decision to retire the row from the 32-row denominator, or a
replacement live-change subject shared with tickets 10 and 30.
