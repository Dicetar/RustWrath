# 2026-12-10 F01 Fishing, the Bite

Branch `feat/f01-fishing-bite`, worktree `D:/Projects/wow/worktrees/f01-fishing-bite`. Local
commit `b45a9a98f` (the one F01 commit; the integrator merges the local branch, nothing was
pushed).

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
  the script starts a 500 ms watch only on a Fishing (7620) cast, finds the closest ready
  bobber with `Player:GetGameObjectsInRange(25, 35591)` + `GameObject:GetLootState() == 1`,
  and stops the watch when it has rolled a bite or 45 s have passed. Idle players and the
  ~1500 playerbots get no timer.

## What was done

`integrations/ale/rustwrath_fishing.lua` (new):

- `K`: all tunables (bite windows nibble 3000 / tug 2400 / heavy 1800 ms, four margin rows of
  weights, Fine chance weights and cap, poll and slack times).
- `M.bite_weights(margin)`, `M.pick_bite(margin, rnd)`: the weighted Nibble/Tug/Heavy Pull.
- `M.fine_chance(kind, margin, press)`: margin base (cap 40) + press bonus (nibble 5, tug 10,
  heavy 20 at press 100), 0 below a good press (50).
- `M.outcome(kind, key, press)`: "fall" / "plain" / "fine" - exactly the design's rows.
- `M.zone_base(go)`: area first, then zone, from `skill_fishing_base_level`, as
  `ObjectMgr.cpp:9413` reads it.
- `M.find_bobber`, `M.watch_tick`, the cast/loot/logout/use/remove hooks and the RWFISH
  addon-message handler; `M.now()` (ALE `GetCurrTime`), `M.random` overridable.
- Fine fish rows `M.FISH` (6291→862000, 6289→862001, 6308→862002), `M.fine_sql(f)` (the raw
  row copied by INSERT ... SELECT; name `Fine <name>`, Quality 2, Buy and Sell price x1.5)
  and the deferred `ensure_fish()` that inserts missing rows and `rw_native_apply`s them.

Client:

- `crates/benilla-app/assets/ui/Fishing.xml` (new): the Bite panel near centre-bottom, the
  kind's word and colour, the press bar sweeping for the window, Hook (H) and Strike (J) keys,
  Hook and Strike buttons, `/hook` and `/strike`. After a press it stops the bar and says to
  click the bobber. The keys are captured only while the panel is up (`EnableKeyboard`); the
  keybindings page lists only engine-dispatched commands, so no binding row was added.
- `layer.toc`: one `Fishing.xml` entry after `Forge.xml`.
- `crates/benilla-app/src/wrath.rs`: `RWFISH` added to the RustWrath prefix list in
  `rw_addon_line` and to its S02-01 test (`RWFISH	BITE	heavy	2200`). rustfmt --check passes.
  This is the only Rust change.

## Tests

`python integrations/ale/audit/fishing_test.py` (lupa, Lua 5.2): 15 cases, all PASS - bite
weights by margin, every outcome row, the Fine chance range and cap, a watch for a Fishing cast
and none for another spell, the ready bobber's BITE line, the watch's end, first press wins,
the kept catch and its Fine chance, the Heavy Pull escape, no press, a late press, the loot swap
once, bags full keeping the plain fish, junk and unknown fish untouched, and the three Fine rows.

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

## In-game checks for the owner

1. Cast at a fishing spot; at the splash the panel names the kind and sweeps.
2. Press H on a Nibble/Tug, J on a Heavy Pull, then click the bobber: the loot opens.
3. Press the wrong key on a Heavy Pull (or wait the window out and click): "Your fish got away",
   the bobber goes, the channel ends.
4. A good press sometimes gives `Fine <fish>` (green) instead of the raw fish; with full bags
   the plain fish stays with a chat line.
5. A cast in a low-skill zone is mostly Nibbles; a high-skill one more Heavy Pulls.
