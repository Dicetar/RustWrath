# F01: Fishing, the Bite

Design: `docs/architecture/fishing-and-cooking.md` (Fishing section, graded stackables rule).

## To do

1. **Confirm the server flow from source** before writing code, and cite file:line in the note:
   - the bobber (gameobject 35591, type 17 FISHINGNODE): how `GameObject::Update` makes it ready
     (`GO_READY`, the custom anim) and how long the window stays open;
   - the click: `GameObject::Use` calls `sScriptMgr->OnGossipHello` first; which ALE event that
     reaches (gameobject gossip hello / `GAMEOBJECT_EVENT_ON_USE`), and that returning true stops
     the stock catch; how to show the stock "fish got away" (`SMSG_FISH_ESCAPED`) and end the
     channel when we refuse;
   - the catch: `PLAYER_EVENT_ON_LOOT_ITEM` (32) for the looted fish, and how to swap it for its
     Fine entry (remove one, add the Fine one; bags full: mail or keep plain, say which);
   - how Lua finds the player's bobber and reads its state (a timer per active cast is fine; only
     players who are fishing get one: ~1500 playerbots are online, never poll them all).
   Sources: core `D:\WOW\WM_BridgeLab\src\azerothcore`, mod-ale `D:\Projects\wow\server\rw-dev\mod-ale`
   (has server batch 1's methods). Read only.
2. **`integrations/ale/rustwrath_fishing.lua`** (new): bite roll (Nibble/Tug/Heavy Pull, odds by
   zone base skill and the player's Fishing margin), `RWFISH BITE <kind> <window ms>` to the client
   (`Player:SendRW` when `Player:HasRWChannel()`, else the addon whisper), the press message
   `RWFISH HOOK <hook|strike> <press 0-100>` from the client, the outcome table from the design,
   Fine chance, the escape, the loot swap. Numbers in one table at the top for live tuning.
3. **Fine fish rows** 862000+ in the design's table order (6291, 6289, 6308, then any raw fish the
   early fishing loot gives that you add, appended to the table in the design doc too): copy the
   raw fish row, name `Fine <name>`, quality Uncommon, price x1.5; insert if missing and
   `rw_native_apply("item_template", entry)` at load, like `rustwrath_charms.lua`.
4. **Client:** `crates/benilla-app/assets/ui/Fishing.xml` (+ its entry in `layer.toc`): a small Bite
   panel near the screen centre-bottom that appears on BITE: the kind (icon and word), a press bar
   with the window, two buttons Hook / Strike also bound to keys (pick two free default keys and
   say which; key binds go through the existing binding page if the UI layer supports it, else
   buttons plus a slash command). Follow `Forge.xml`'s structure and its press bar. Add `RWFISH` to
   the RW channel prefix list in `crates/benilla-app/src/wrath.rs` (the match that lists
   `"RWFORGE"`), the only Rust change; update its test list if one names the prefixes.
5. **Tests:** `integrations/ale/audit/fishing_test.lua` + `.py` (lupa, Lua 5.2) under a mock: bite
   odds by skill margin, each outcome row, the Fine chance range, the loot swap, the escape, no
   timer for a player who is not fishing.

## Rules

Read `.scratch/project-b/issues/S01-00-how-server-tickets-work.md` for how tickets work (the
build-free parts apply). No cargo, CMake, MSBuild, worldserver or DB writes; do not touch
`D:\WOW\WM_BridgeLab` (reading its src is fine); no push; never edit `rustwrath_alchemy*.lua` or
`rustwrath_forge.lua` (K01 owns it); no Cheat Engine folders or DLLs (lupa only).
Note: `.scratch/project-b/handoffs/2026-12-10-F01-fishing-bite.md`.
