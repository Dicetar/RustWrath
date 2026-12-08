# Crafted quality: lifting the limits

Status: landed on main, server script deployed (see Verification)
Branch: feat/craft-quality-limits
Follows `2026-12-08-craft-quality-slot.md`. Owner (2026-12-08): "Lets work on these limits first."

## What changed

1. **No restart when numbers change.** Quality enchant rows are content-addressed. On load the
   forge script works out each tier's wanted enchants (name and effects). It reuses the band's
   row with the same content, or inserts the band's next free id and loads it live. Pieces made
   before keep their old rows; a loaded enchant is never replaced. The four rows already live
   (100700, 100701, 100750, 100751) match by content, so they are reused.
2. **No three-line cap.** Three lines per enchant, largest first, in slots 7, 8, 9... (up to 11).
   The name of the second and later parts reads "Masterwork, more: ...". The client grade still
   comes from the slot-7 id.
3. **Grade in mail and auction lists.** Those packets carry only enchant slots 0-6
   (`MAX_INSPECTED_ENCHANTMENT_SLOT`, `MailHandler.cpp:722`, `AuctionEntry::BuildAuctionInfo`).
   When the player asks for the mail list (`CMSG_GET_MAIL_LIST`) or any auction list (browse, own,
   bids), the server first sends `RWROW craft_grade_mail <item guid> bump=n` or
   `RWROW craft_grade_auction <auction id> bump=n`. It reads slot 7 from
   `item_instance.enchantments`. The packet hook runs on the world thread before the handler, so
   the grade lands first. Auction grades go once per login; mail grades every time.
   Client: `GradeKey` and `set_craft_grade`/`crafted_quality_by` (items.rs) are filled by two
   new `server_rows.rs` arms and read by the mail inbox rows and the auction rows. The grades are
   kept in a static, so this is live-code patchable with no restart.

## Still not covered (not possible without a core change)

- **Trade, partner's side:** `SMSG_TRADE_STATUS_EXTENDED` sends the permanent and socket
  enchants and no item guid, so nothing ties a partner's slot to a piece.
- **Inspecting another player:** their items reach us only as visible-item entries with the
  permanent and temporary enchants.
- **Mail and auction tooltips:** the item's "Masterwork: ..." line is missing there (the slot is not on
  the wire). The name colour is right.
- **Other players with stock clients** see the template grade everywhere.

## Checks

- lupa lua52 `python integrations/ale/audit/forge_test.py`: 19 PASS. New cases: rows reused on
  a reload; five lines split into two enchants; mail and auction grades (sent once per session,
  again after relog); an item whose stats change gets new rows 100752/100753 live while 100751
  stays, and a new vest carries them in slots 7 and 8.
- Client: new test `craft_grade_rows_raise_mail_and_auction_items` (server_rows.rs); rustfmt
  clean on touched files. Cargo not run locally (owner rule); CI below.
- In game: not seen.

## Owner steps

1. Pull main, build, relaunch the client.
2. Mail a Masterwork belt to an alt; on the alt, the inbox shows it blue.
3. Put a Fine vest on the auction house; browse: its row is green.

## Verification

- Landed on main at b9d2d0402.
- CI 48163365031: success, 6992 passed, 0 failed; both crafted-quality tests ok.
- Server: the live script matched main before it was replaced. Server.log: "quality enchants:
  0 rows made, 4 live" (the four existing rows were reused by content).
- Characters DB: the mail and auction grade queries run (0 crafted pieces exist yet).
- In game: not seen.
