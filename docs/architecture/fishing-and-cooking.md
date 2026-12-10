# Fishing and Cooking: the next two professions (plan, 2026-12-10)

Status: plan, owner asked 2026-12-10 ("plan and prepare the next two professions, i think there
was fishing?"). Fishing was in the reference crafting guide as the gathering class that feeds
Cooking; it was not in our plans yet. The two come as a pair: **Fishing gathers, Cooking crafts**,
and Fine fish are the first Fine materials that come from play rather than a test crate.

It builds on what is live since 2026-12-09:
- the Work Panel and crafting core (`crafting-synthesis.md`, `rustwrath_forge.lua`,
  `rustwrath_craft_core.lua`, `Forge.xml`), with Fine materials already raising start quality;
- server batch 1: `AuraEffect:SetAmount` (S01-03), the item-received hook (S01-04), the RW channel
  (S02-01, no 255-byte limit);
- rw_native's live `item_template` upsert (H01-03) and client cache refresh (H01-07).

## Rule for graded stackables

Equipment keeps its grade in the slot-7 quality enchant. **Things that stack (fish, food) get one
item entry per grade instead**, so a Fine fish never merges into a stack of plain ones and the
bags show the grade by name and colour:

- Fine fish: `Fine <raw fish name>`, same icon, quality Uncommon (green).
- Fine food: `Fine <dish>` (green), Masterwork food: `Masterwork <dish>` (blue).
- Entries in **862000-862999** (free in the 860000-899999 spare band; checked in the world DB on
  2026-12-10): 862000-862499 fish, 862500-862999 food. Rows are written by the owning script
  and applied with `rw_native_apply("item_template", entry)`, like the alchemy and charm items.
- Same stack size, vendor price x1.5 (Fine) / x2 (Masterwork), same use spell as the base item.

## Fishing: the Bite (ticket F01)

Stock fishing stays: cast, bobber, splash, click. We add **the Bite**: a short read-and-press
moment at the splash that decides how well the fish is hooked.

1. **The splash** (server Lua watches the bobber, `gameobject_template` 35591, type 17): when the
   core sets it ready (`GameObject::Update`, FISHINGNODE: `GO_READY`, custom anim), the server
   rolls the bite and sends `RWFISH BITE <kind> <window ms>` to the client.
2. **Bite kinds:** **Nibble** (small fish, common), **Tug** (ordinary), **Heavy Pull** (bigger
   fish: better Fine chance, rare-fish and catalyst rolls). The odds depend on the zone, the
   player's Fishing skill over the zone's base (`skill_fishing_base_level`) and later on lures.
3. **The press:** the client shows a small Bite panel (the same timing-press look as the Work
   Panel's risky actions) and two keys: **Hook** (light, right for Nibble and Tug) and **Strike**
   (hard, right for Heavy Pull). Press quality 0-100 within the window.
4. **Outcome,** applied by the server when the catch is looted:
   - right key, good press: the catch, with a **Fine chance** = base by skill margin + press
     (Heavy Pull adds more); a Fine catch swaps the looted raw fish for its Fine entry;
   - right key, poor press, or wrong key on a Nibble/Tug: a plain catch;
   - wrong key on a Heavy Pull, or no press: **the fish gets away** (the click is refused, the
     stock "Your fish got away" message, `SMSG_FISH_ESCAPED`);
   - the stock skill-based junk roll stays as it is.
5. **Server hooks (all live Lua, no rebuild):** the bobber click is interceptable (`GameObject::Use`
   calls `sScriptMgr->OnGossipHello` first; ALE's gameobject gossip-hello / `GAMEOBJECT_EVENT_ON_USE`
   can return true to stop it); the loot swap rides `PLAYER_EVENT_ON_LOOT_ITEM` (32); the bite
   timer is a Lua event that reads the bobber's state. F01 confirms each against the source
   (`D:\WOW\WM_BridgeLab\src\azerothcore`, mod-ale `D:\Projects\wow\server\rw-dev\mod-ale`).
6. **Client:** `Fishing.xml` in `crates/benilla-app/assets/ui/` (prefix `RWFISH`, added to the RW
   channel prefix list in `wrath.rs`), bound to two keys and clickable; the bobber and line are
   already drawn by the client.

Later (not F01): lures and bait that move the bite odds; Patience (wait out small bites for a
bigger one); fishing-pool specials; Commissions (deliver Fine fish for rewards); the alchemy
plan's 1% rare catalyst on pool catches (`alchemy-essence-mixing.md`).

## Cooking: the Cooking Fire (ticket K01)

Cooking becomes the **third craft on the Work Panel**, beside the Anvil and the Sewing Table:

- `rustwrath_forge.lua` `CRAFTS.cook`: command `cook` (`.cook`, client `/cook`), skill 185
  (Cooking), station: a cooking fire (the spell focus object cooking recipes require; K01 looks up
  its `SpellFocusObject` id the way the Anvil's focus 1 is found).
- Its own words for the 16 core actions (same effects): Sear, Flash Fry (risky progress), Simmer,
  Season, Fine Seasoning, Flambé (risky quality), Baste (careful), Chef's Touch (Rhythm finisher),
  Stoke the Fire, Taste and Adjust, Steady Hand, Plate It (set shape), Cool the Pan (restore),
  Low Heat (spare), Catch Your Breath, Let It Rest (watch).
- **First recipes** (fish that early zones give, so Fishing feeds them from day one):
  Brilliant Smallfish (6290, from Raw Brilliant Smallfish 6291) and Longjaw Mud Snapper (4592,
  from Raw Longjaw Mud Snapper 6289), and Spiced Wolf Meat (2680, Cooking 10, from Stringy Wolf
  Meat 2672 and Mild Spices 2678) so non-fishers can cook. Fine fish count as Fine materials in
  the recipe's Plain/Fine split.
- **Grades for food:** Plain gives the stock dish; Fine and Masterwork give the graded entries.
  Eating a graded dish restores more and, if the dish leads to Well Fed, makes that stronger too:
  **x1.25 (Fine), x1.5 (Masterwork)**, applied with `AuraEffect:SetAmount` (S01-03) to the eating
  aura and then to the Well Fed aura when it lands. The two fish dishes only restore (use spells
  433 and 434, world DB checked 2026-12-10); Spiced Wolf Meat (5004) leads to Well Fed 19705, which
  is why it is the meat dish rather than Charred Wolf Meat (433). A Masterwork also
  gives one extra serving. Known limit: the 3.3.5 aura packet carries no amount, so the buff's
  tooltip still shows the stock number (the effect is real); the item tooltip says the bonus.
- Later: food that raises Craft Skill / Finesse / Focus (crafting phase 3, after S02-03 stats).
- The polish passes of 2026-12-10 (keys, sounds, tooltips, the eat guard) are listed in
  `skinning-and-leatherworking.md`, "Polish passes".

## Tickets and order

| Ticket | What | Files | Agent |
| --- | --- | --- | --- |
| K01 | Cooking on the Work Panel, graded food, Well Fed boost | `rustwrath_forge.lua`, `Forge.xml` (third craft), new food rows | DeepSeek |
| F01 | The Bite: bobber watch, bite roll, press, loot swap, Fine fish rows; `Fishing.xml`; `RWFISH` prefix | new `rustwrath_fishing.lua`, new `Fishing.xml`, one line in `wrath.rs` | DeepSeek |

They touch different files and run in parallel. K01 works with plain fish until F01's Fine fish
exist: its recipes list the Fine entry ids from the 862000 block (`Fine <name>` = base entry's
slot in a shared table at the top of each script, fish 862000 + n in the order below), so the two
agree without waiting:

| n | Raw fish | Fine entry |
| --- | --- | --- |
| 0 | 6291 Raw Brilliant Smallfish | 862000 |
| 1 | 6289 Raw Longjaw Mud Snapper | 862001 |
| 2 | 6308 Raw Bristle Whisker Catfish | 862002 |
| 3 | 6303 Raw Slitherskin Mackerel | 862003 |
| 4 | 6361 Raw Rainbow Fin Albacore | 862004 |
| 5 | 6362 Raw Rockscale Cod | 862005 |
| 6 | 8365 Raw Mithril Head Trout | 862006 |
| 7+ | more raw fish as recipes need them, appended in this table | 862007+ |

Rows 3-6 were added on 2026-12-10: every raw fish of item level 35 or less in the fishing loot
references (world DB).

F01 owns writing the fish rows; K01 owns the food rows (862500+). Both scripts are live Lua: they
deploy by copying into `lua_scripts` (auto-reload), with the client UI in the owner's next client
build. Tests: lupa (Lua 5.2) under `integrations/ale/audit/`, like the forge's.

## Open for the owner

- Bite feel: is two keys (Hook/Strike) right, or one key with the timing alone?
- Should a missed Heavy Pull cost the bait/lure once lures exist?
- Which profession pair after these: Skinning + Leatherworking (planned 2026-12-10,
  `skinning-and-leatherworking.md`).
