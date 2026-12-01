# Wrath system decoders: threat, arena team, guild bank, calendar events, instances, LFR

Status: landed
Owner: Claude Code / Claude Opus 5.5
Branch: feat/wrath-system-decoders
Issue: none
Next: give each event family an app owner (threat meter, guild bank, calendar, boss frames first)

Base: `origin/main` `a3de32258`.

## Problem

A Gemini session had wired about 45 server messages into `gameplay.rs` (threat, calendar
events, arena teams, guild bank, instance binds and boss frames, the raid browser, item
refunds, Wintergrasp and the barber shop, plus three LFG messages). A sync then dropped its seven
module files and opcode constants, and its pasted `gameplay.rs` was built on an older `main`
without `BattlefieldList`. Its file could not compile and would have reverted landed work, so it
was discarded. This branch rebuilds the decoders from the AzerothCore writers instead of from
the paste, which showed only function names.

## Change

- `benilla-protocol-wrath`:
  - opcode constants with their `Opcodes.h` lines;
  - new modules `threat`, `arena_team`, `guild_bank`, `calendar`, `instance`, `raid_browser`,
    `item_refund`, `battlefield_mgr` and `barber`;
  - LFG role check, boot vote and teleport error in `wrath_systems`, and the realm-first
    broadcast in `achievements`;
  - `Reader::finish` and `bounded_count` shared helpers, the new `ServerEvent` variants, `parse`
    arms and `decoder_family` entries.
- Every reader follows the pinned writer
  (`D:/Projects/wow/server/WM_BridgeLab/src/azerothcore` at `5e741c37…`, cited per module) and
  rejects truncation, oversized counts and trailing bytes.
- `benilla-app`: `translate_gameplay` lists the new events as decoded with no consumer yet
  (empty translation), keeping the match exhaustive.

Where this differs from Gemini's version:

- `MSG_QUERY_GUILD_BANK_TEXT` is `0x40A`, not `0x40B`.
- `MSG_GUILD_PERMISSIONS` always carries six tab rows; the writer iterates the fixed array,
  not the tab count.
- The calendar invite-removed message and its alert have different layouts and get separate
  readers.
- `SMSG_RAID_INSTANCE_MESSAGE` (`0x2FA`) is left to the shared 1.12 decoder that already
  handles it.
- `SMSG_BATTLEFIELD_MGR_EJECT_PENDING`, `SMSG_BATTLEFIELD_MGR_STATE_CHANGE` and
  `SMSG_CALENDAR_EVENT_INVITE_STATUS_ALERT` have no AzerothCore writer, so they have no
  decoder.
- The battlefield-manager `ENTERED` and `EJECTED` bodies follow the writer (three bytes after
  the id), not the `Opcodes.h` comments.

## Verification

- `rustfmt --edition 2021` on the touched files: clean, no other file changed.
- Not compiled, not run: no Cargo, client or server run locally (owner rule).
- Focused unit tests, compiled and run by CI only:
  - `threat::tests::the_highest_form_carries_the_new_top_before_the_list`
  - `arena_team::tests::an_event_guid_is_present_only_as_a_trailing_eight_bytes`
  - `guild_bank::tests::permissions_always_carry_six_tab_rows`
  - `guild_bank::tests::the_tab_list_rides_only_on_a_full_update_of_tab_zero`
  - `instance::tests::the_encounter_kind_selects_the_tail`
  - `raid_browser::tests::a_solo_searcher_row_reads_its_flagged_fields_in_bit_order`
- CI 46547588793 (main b55396c8e): **success**, `gates` and `windows`; tested packages `benilla-app`
  and `benilla-protocol-wrath`; all six focused tests above passed on both.

## Boundaries

- Nothing reaches the UI yet: each family (threat meter, arena UI, guild bank frame, calendar
  detail and alerts, boss frames and instance lock dialogs, raid browser, LFG role-check and boot
  popups, realm-first chat line, barber frame, refund dialog, Wintergrasp invites) needs its own
  app owner and Lua events.
- Before this change these opcodes were ignored silently. Now a body that disagrees with the
  writer is logged at debug level as a malformed gameplay reply.
- The 12340 client decomp was not consulted for these layouts; the server writers are the
  authority for what is received.
