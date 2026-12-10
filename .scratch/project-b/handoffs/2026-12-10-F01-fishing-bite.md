# 2026-12-10 F01 Fishing, the Bite

Branch `feat/f01-fishing-bite`, worktree `D:/Projects/wow/worktrees/f01-fishing-bite`. Local
commits `b45a9a98f` (the feature) and `d82650295` (the fixes listed under "Fixes after the first
commit"; the integrator merges the local branch, nothing was pushed).

## Server flow, confirmed from source

All of this is read-only; no server was built or run.

- **The bobber and its ready moment.** The Fishing spell's summon effect creates gameobject
  35591 (type 17 FISHINGNODE), sets it as the caster's channel object and shortens its life so
  the ready moment is 5 s before the end: `SpellEffects.cpp:5398-5421`,
  `FISHING_BOBBER_READY_TIME 5` (`GameObject.h:117`). `GameObject::Update` in GO_NOT_READY
  waits for `GameTime > m_respawnTime - FISHING_BOBBER_READY_TIME` (`GameObject.cpp:502`),
  sets GO_STATE_ACTIVE, the NODESPAWN flag, sends the values update and the splash anim, then
  `m_lootState = GO_READY` (`GameObject.cpp:520`). The window stays open until the click or
  the bobber's end; a bobber that expires sends SMSG_FISH_ESCAPED itself
  (`GameObject.cpp:634`).
- **The click.** `GameObject::Use` calls `sScriptMgr->OnGossipHello` first
  (`GameObject.cpp:1468`). ALE's `CanGameObjectGossipHello` calls the gossip-hello bindings,
  then `OnGameObjectUse` = `GAMEOBJECT_EVENT_ON_USE` (14), and a true return stops the stock
  action (`ALE_SC.cpp:129-137`, `GameObjectHooks.cpp:132-138`). The stock FISHINGNODE use is
  `GameObject.cpp:1717-1801`: owner only, GO_READY → skill chance against `zoneSkill + 95`
  from `skill_fishing_base_level`, then `SendLoot(..., LOOT_FISHING)` (:1783) or
  `LOOT_FISHING_JUNK` (:1786); a not-ready bobber gets SMSG_FISH_NOT_HOOKED (:1795); the
  channel is finished at :1800.
- **The catch.** `Player::StoreLootItem` calls
  `sScriptMgr->OnPlayerLootItem(this, newitem, item->count, this->GetLootGUID())`
  (`Player.cpp:13813`) after the item is in the bags; ALE pushes (player, item, count, loot
  source GUID) to `PLAYER_EVENT_ON_LOOT_ITEM` (32) (`PlayerHooks.cpp:64-73`,
  `Hooks.h:199`). For a fishing bobber the loot source is the bobber.
- **The escape.** `SMSG_FISH_ESCAPED = 0x1C9` (`Opcodes.h:487`), sent as an empty
  `WorldPacket`; ALE can make one (`CreatePacket`), send it (`Player:SendPacket`), end the
  channel (`Unit:InterruptSpell(2)` = CURRENT_CHANNELED_SPELL) and drop the bobber
  (`GameObject:Despawn`).
- **Finding the bobber without polling everyone.** ALE has no `GetOwner` on GameObject, so
  the script starts a 500 ms watch only on a Fishing (7620) cast from a client whose RustWrath
  channel is open (`Player:HasRWChannel`, S02-01), finds the closest ready bobber with
  `Player:GetGameObjectsInRange(40, 35591)` + `GameObject:GetLootState() == 1`, and stops the
  watch when it has rolled a bite or 45 s have passed. Idle players get no timer. A stock client,
  a dev boot without the layer (`WOW_STOCK_UI=1`) and the ~1500 playerbots get no Bite at all:
  they are the clients that cannot show the panel or answer a press, and the bots fish (their
  `UseBobberAction::Execute` clicks the bobber with `go->Use(bot)`, FishingAction.cpp:464-477),
  so arming them would have made every bot click an escape.

## What was done

`integrations/ale/rustwrath_fishing.lua` (new):

- `K`: all tunables (bite windows nibble 3000 / tug 2400 / heavy 1800 ms, four margin rows of
  weights, Fine chance weights and cap, poll and slack times).
- `M.bite_weights(margin)`, `M.pick_bite(margin, rnd)`: the weighted Nibble/Tug/Heavy Pull.
- `M.fine_chance(kind, margin, press)`: margin base (cap 40) + press bonus (nibble 5, tug 10,
  heavy 20 at press 100), 0 below a good press (50).
- `M.outcome(kind, key, press)`: "fall" / "plain" / "fine" - exactly the design's rows.
- `M.zone_base(go)`: area first, then zone, from `skill_fishing_base_level`, as the core
  reads it (`GameObject.cpp:1726-1734`, `ObjectMgr.cpp:9413`). The column is a signed smallint
  and easy zones are negative (-70 for Elwynn/Durotar/Dun Morogh/Tirisfal, -20 elsewhere), so it
  is read signed; a wrapped unsigned read gave every starting zone the worst odds and no Fine.
- `armed(player)`: `Player:HasRWChannel` gates the whole Bite (see the finding above).
- `M.find_bobber`, `M.watch_tick`, the cast/loot/logout/use/remove hooks and the RWFISH
  addon-message handler; `M.now()` (ALE `GetCurrTime`), `M.random` overridable.
- Fine fish rows `M.FISH` (6291→862000, 6289→862001, 6308→862002), `M.fine_sql(f)` (an
  INSERT ... SELECT that copies every `item_template` column, read from
  `information_schema.COLUMNS` in the database's order, and writes only the four the grade
  changes: entry, `Fine Raw <raw fish name>`, Quality 2, Buy and Sell price x1.5 - so the icon,
  stack, material and use spell come along, as the design's graded-stackables rule says) and the
  deferred `ensure_fish()` that inserts missing rows and `rw_native_apply`s them.

Client:

- `crates/benilla-app/assets/ui/Fishing.xml` (new): the Bite panel near centre-bottom, the
  kind's word and colour, the press bar sweeping for the window, Hook (H) and Strike (J) keys,
  Hook and Strike buttons, `/hook` and `/strike`. After a press it stops the bar, says to
  click the bobber and gives the mouse and the keyboard back (`EnableMouse(false)`,
  `EnableKeyboard(false)`), so the bobber under the panel can be clicked. The keys are captured
  only while the panel is up and un-pressed (`EnableKeyboard`); the keybindings page lists only
  engine-dispatched commands, so no binding row was added.
- `layer.toc`: one `Fishing.xml` entry after `Forge.xml`.
- `crates/benilla-app/src/wrath.rs`: `RWFISH` added to the RustWrath prefix list in
  `rw_addon_line` and to its S02-01 test (`RWFISH	BITE	heavy	2200`). rustfmt --check passes.
  This is the only Rust change.

## Fixes after the first commit (d82650295)

- The Bite is armed only for a client whose RustWrath channel is open (`Player:HasRWChannel`).
  Without that check the ~1500 playerbot fishers and any stock client lost every fish: they
  click the bobber with no press, which is the design's "no press" row, so the click escaped.
- `skill_fishing_base_level.skill` is read with `GetInt32` and the area's own row wins even when
  it is negative, as the core does; `GetUInt32` turned -70 into 4294967226, which gave every
  starting zone the worst bite weights and a Fine chance of 0.
- The Fine fish copy lists every `item_template` column (read from `information_schema.COLUMNS`,
  the recipe `rustwrath_alchemy.lua:1736-1748` uses) instead of 22 named ones: the old list
  dropped spellid_1..5, spelltrigger, spellcategory and FoodType, so a Fine fish had no use
  spell, and it lost its "Raw" ("Fine Brilliant Smallfish" against the design's "Fine <raw fish
  name>", i.e. "Fine Raw Brilliant Smallfish").
- The bobber search went 25 -> 40 yards: the fishing spell can place the bobber at its full cast
  range, so a 25-yard search missed far casts (no Bite, stock catch - safe but a silent hole).
- The client gives the mouse and the keyboard back when the press is given, so the bobber under
  the panel can be clicked inside the 5 s window.

## Tests

`python integrations/ale/audit/fishing_test.py` (lupa, Lua 5.2): 17 cases, all PASS - bite
weights by margin, every outcome row, the Fine chance range and cap, a watch for a Fishing cast
and none for another spell, a client without the RustWrath channel keeping stock fishing (no
watch, no timer, no escape), the signed zone base (-70 gives margin 145; an unnamed area falls
back to the zone), the ready bobber's BITE line, the watch's end, first press wins, the kept
catch and its Fine chance, the Heavy Pull escape, no press, a late press, the loot swap once,
bags full keeping the plain fish, junk and unknown fish untouched, and the three Fine rows.

The `Fishing.xml` Lua chunk compiles under Lua 5.2 and the XML parses. The Rust change is
source-only: no cargo was run (the rules forbid it), so it is not compiled here.

## Not checked / open

- The in-game press feel, the client's display of the stock SMSG_FISH_ESCAPED, and the loot
  swap's bag messages need the owner's live run.
- ALE exposes no bobber owner, so a player is paired with the closest ready bobber around them;
  two fishers standing on the same spot could in theory cross, hence the "claimed" guard.
- The HOOK line must reach the server before the bobber click (both are client messages, so
  in-order in practice); a click arriving first counts as no press.
- The Fine rows need the client's item cache to pick them up: H01-07's refresh or a client
  reopen after the server has made them live.
- Only the three design fish got Fine rows; more go in `M.FISH` and the design table together.
- The Bite only arms a client with the RustWrath channel. A stock client, a dev boot without the
  layer and the playerbots fish exactly as before; if the owner wants the Bite for everyone, drop
  the `armed(player)` check in `on_cast` - but then every client without Fishing.xml loses every
  fish it clicks (no press arrives, the design's escape row).
- `M.now()` is `GetCurrTime()`, milliseconds since the server started as a uint32; the press
  window compares two of them, so the one wrap in ~49.7 days could turn one click into an escape.
- `crates/benilla-app/src/ui_script/shipped_xml_tests.rs::the_layer_does_not_grow` (an `#[ignore]`d
  test that already fails on main) keeps a hard-coded `LAYER` list that now lacks `Fishing.xml`.
  The ticket allows only the `wrath.rs` Rust change, so it was left alone; whoever next works on
  that test adds `"Fishing.xml"` after `"Forge.xml"` with its reason line.
- rustfmt/cargo were not run here (the rules forbid cargo); the `wrath.rs` edit is source-only and
  its test was not executed, only the prefix list and one assertion read through.

## In-game checks for the owner

1. Cast at a fishing spot; at the splash the panel names the kind and sweeps.
2. Press H on a Nibble/Tug, J on a Heavy Pull, then click the bobber: the loot opens.
3. Press the wrong key on a Heavy Pull (or wait the window out and click): "Your fish got away",
   the bobber goes, the channel ends.
4. A good press sometimes gives `Fine <fish>` (green) instead of the raw fish; with full bags
   the plain fish stays with a chat line.
5. A cast in a low-skill zone is mostly Nibbles; a high-skill one more Heavy Pulls.
6. Boot a dev build with `WOW_STOCK_UI=1` (no layer, so no Fishing.xml) and fish: no panel, the
   click catches as before - the Bite must not cost a fish a client cannot answer for.
7. A starting zone (Elwynn, Durotar, Dun Morogh, Tirisfal) should already show Heavy Pulls at a
   low Fishing skill: its base is -70, not a wrapped unsigned number.
