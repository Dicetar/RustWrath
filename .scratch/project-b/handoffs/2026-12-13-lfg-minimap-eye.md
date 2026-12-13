# Dungeon Finder: no minimap eye inside the dungeon, so no Teleport Out

Status: fixed in source; compile and tests by CI; unseen in game
Owner: Claude (interface rewrite session), 2026-12-13
Files: crates/benilla-app/src/wrath.rs, ui_script/wrath_rune_calendar_feed.rs,
crates/benilla-ui/src/script/lfd.rs

Owner report: "No dungeon finder icon on the side of minimap - cant leave random dungeon".

## Cause (read from source, not reproduced in the client)

For a lone player the eye shows while `IsPartyLFG() and IsInLFGDungeon()`. Both read the dungeon
slot from `SMSG_GROUP_LIST`'s LFG tail. AzerothCore sends that list once, at the end of
`LFGMgr::MakeNewGroup`, next to the teleport. The client dropped the slot with everything else
scoped to a world on a transfer, so it could be gone on arrival. The reference drops it only with
the group or the login.

Second, the eye asks on events only, and this client learns the map and the difficulty after
`PLAYER_ENTERING_WORLD`, with nothing raised afterwards.

## Change

- The slot and the queue state (the same reset lost a queue on a boat or a hearth) last until the
  session ends (`clear_lfg_session`).
- `LFG_UPDATE` fires when the slot or `IsInLFGDungeon`'s answer changes.
- A party queue that ended no longer hides a later solo queue.

## Owner checks

1. Queue a random dungeon: the eye shows inside, and its menu has Teleport Out of Dungeon.
2. Take a boat or hearth while queued: the eye stays.

A client already inside a dungeon has lost the slot: relog, as the server lists the group at login.
