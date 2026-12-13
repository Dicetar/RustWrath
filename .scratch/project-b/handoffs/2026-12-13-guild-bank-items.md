# Guild bank items, tab settings and rank rights

Status: done, landed on main as f2b2df07d; nothing checked in game
Verification: CI 49160228851: compiles; tests pass; clippy not run
Owner: Claude (guild bank session), 2026-12-13
Branch: feat/guild-bank-items, landed on main
Issue: none (follows 2026-12-13-missing-stock-natives.md)
Next: play the paths under "Try in game"
Reference: wowdecomp-reference, pin e67b6ffef23655dc7da061cb2d36b7963f6ef71a

## What works now

- Vault items: pick up, split, move within and between tabs, drop on a bag slot, drop a bag item on
  a seat, right-click a bag item into the shown tab. A held seat is greyed. Refused deposits (bound,
  quest, conjured, wrapped, worn) and missing rights show the client's own line.
- Vault coins can be picked up off the money frame and dropped in a bag.
- A tab's name and icon can be changed.
- The guild control window reads and saves all seventeen rank flags, the daily gold limit, and each
  tab's view, deposit, edit-text and daily stack rights.

## A data loss this removes

The rank save sent zeros for the gold limit and every tab, so saving any rank, even for a chat
checkbox, wiped its bank rights on the server. The save now sends the whole record, and sends
nothing until a roster has brought it. Ranks saved earlier from this client may need their bank
rights set again.

## Where

- `benilla-ui/src/script/wrath_guild_bank.rs`: the item, coin, tab and rank natives.
- `benilla-ui/src/script/cursor.rs`: `VaultHold`. A vault item is the merchant payload, 12340's
  virtual item, with a row number no vendor reaches, so a held payload keeps its layout.
- `benilla-ui/src/script/guild.rs`: the 3.3.5a rank flags and save.
- `benilla-app/src/wrath_guild_bank.rs`: the rosters' bank rights, in the live store.
- `benilla-app/src/ui_script/wrath_guild_bank_feed.rs`: pushes them, and clears the cursor when the
  held seat changes or the vault shuts.

## Narrower than the reference

- Dropping a vault item on a bag's button or on the character page leaves it held.
- Dropping a vault item on its own seat puts it back without a message.
- The limit set in the window stays copper until saved; 12340 keeps gold in the record until the
  next roster.

## Try in game

After patching, `/reload`.

- deposit by drag and by right click; withdraw by drag; shift-click split both ways
- move a stack onto a part stack, and across two tabs
- the money frame's coins into a bag
- rename a tab and change its icon
- guild control: change a chat flag, a gold limit and a tab right, accept, reopen the window
