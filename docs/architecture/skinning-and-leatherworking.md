# Skinning and Leatherworking: the third profession pair (plan, 2026-12-10)

Status: plan; the owner's goal on 2026-12-10: "plan and do next two profs and polish ready ones".
After Fishing + Cooking (`fishing-and-cooking.md`) comes the same shape again: **Skinning
gathers, Leatherworking crafts**, and Fine leather is a Fine material that comes from play.

Rules carried over:
- Graded stackables get their own entries (`fishing-and-cooking.md`, "Rule for graded
  stackables"); equipment keeps its grade in the slot-7 quality enchant (as the girdle and vest).
- Block **863000-863999** (free in the world DB, checked 2026-12-10): 863000-863499 Fine leather
  and hides, 863500+ reserved for Leatherworking's own graded stackables if any.
- Gathering minigames only arm a client with the RustWrath channel (`Player:HasRWChannel()`): stock
  clients and the ~1500 playerbots skin exactly as before.

## Skinning: the Cut (ticket SK01)

Stock skinning stays: right-click a skinnable corpse, the Skinning cast, the loot. We add **the
Cut**, a press during the cast that decides how clean the hide comes off.

1. **During the cast:** the client starts a Cut bar when the player's own Skinning cast starts (the
   Skinning spell ranks; the client sees its own cast start, the server's
   `PLAYER_EVENT_ON_SPELL_CAST` only fires at `Spell::cast`, `Spell.cpp:3776`, i.e. at the end). A
   marker sweeps a bar with a small sweet spot; one press. The client sends
   `RWSKIN CUT <press 0-100>`; the server keeps it for the next few seconds. The server takes a
   press only while the player casts a Skinning rank (any of the six, `GetCurrentSpell`) or within
   1.5 s of that cast ending, so a client cannot send a perfect Cut without skinning.
2. **At the loot:** `Spell::EffectSkinning` sends the skinning loot (`SpellEffects.cpp:4869`); each
   looted item fires `PLAYER_EVENT_ON_LOOT_ITEM` (32) with the corpse's guid. A leather or hide with
   a fresh Cut press rolls a **Fine chance** (skill margin over the corpse's required skill + the
   press); a Fine roll swaps the item for its Fine entry (bags full: keep the plain one, as fishing).
3. **No punishment:** a missed or poor Cut is just a plain skin. A perfect Cut (press >= 90) also
   gives one extra Ruined Leather Scraps 25% of the time (a small reward for timing).
4. **Fine entries:** Light Leather 2318 -> 863000, Light Hide 783 -> 863001, Medium Leather 2319 ->
   863002, Medium Hide 4232 -> 863003, Heavy Leather 4234 -> 863004 (`Fine <name>`, Uncommon,
   price x1.5, every other column copied, like the Fine fish).
5. **Client:** `Skinning.xml` (prefix `RWSKIN`, added to the RW channel prefix list in `wrath.rs`
   and to `WRATH_LAYER` in `ui_script/manifest.rs`, as Fishing did): the Cut bar near the cast bar,
   one key and a click.

Later: Herbalism and Mining get the same pattern (a press during the gather cast; Fine herbs and
ores), which gives the Anvil and Alchemy Fine materials too.

## Leatherworking: the Tanning Rack (ticket LW01)

The **fourth craft on the Work Panel**: `CRAFTS.leather`, command `leather` (`.leather`, client
`/leather`), skill 165, no station (stock Leatherworking needs none, like Sewing). Its own words
for the 16 core actions (same effects): Stitch, Heavy Stitch (risky progress), Saddle Stitch,
Burnish, Fine Burnish, Quick Tool (risky quality), Careful Tooling, Master's Mark (Rhythm
finisher), Work the Hide, Eye for Grain, Firm Grip, Cut to Pattern (set shape), Oil the Leather
(restore), Spare the Hide, Catch Your Breath, Let It Rest (watch).

Recipes (stock counts, short crafts at low skill):
- **Light Leather** (2318) from Ruined Leather Scraps (2934) x3, skill 1: a stackable; Plain gives
  stock Light Leather, Fine and Masterwork give **Fine Light Leather** (863000, SK01's row;
  Masterwork gives two). Missing row: plain.
- **Handstitched Leather Boots** (2302) from Light Leather x2 and Coarse Thread (2320) x1, skill 1:
  equipment, graded by the slot-7 quality enchant like the vest.
- **Embossed Leather Gloves** (4239), stock counts, learned at Leatherworking 55 (the trainers'
  `trainer_spell` rank for 3756),
  equipment.
Fine Light Leather (863000) counts as the Fine material for the two pieces of gear.

## Polish of the ready crafts (in LW01, since it shares the files)

- **Icons per craft:** today every craft shows the Anvil's action icons (Cooking's Sear shows a
  hammer). Each craft gets its own stock icon per action, sent by the server with the action names
  (one more field), so the client keeps no per-craft table.
- **Plain / Fine split on the recipe page** (the C01 to-do): each material shows "held: N plain,
  M Fine"; START still lets the server count Fine from the bags.

Fishing polish (coordinator): the press-window clock is wrap-safe; more early fish get Fine rows
(appended to the fish table in `fishing-and-cooking.md`).

## Polish passes (2026-12-10, all four professions)

- **Keys:** the Bite panel's H / J and the Cut bar's K are override bindings
  (`SetOverrideBindingClick`, as Gossip's number keys), held only while the panel waits for the
  press. The panels never take the keyboard, so moving, Escape and abilities keep working; Escape
  no longer closes them (they close on the press, the cast's end or the catch).
- **Sounds** (SoundEntries 12340, checked in the archives): "Fishing Reel in" on a bite press,
  "FoleySoundLeather" on a Cut; on a finished piece "igQuestListComplete" (Fine, Masterwork),
  "igMainMenuOptionCheckBoxOn" (Plain) or "igQuestFailed" (ruined). A Fine fish or leather plays
  the quest chime (878) for the finder from the server and a short green `RWSFX` burst.
- **Text:** "A fine catch: <item>." / "A fine cut: <item>." Every Fine fish and leather row has
  the tooltip line "A finer catch/cut of the usual: worth more, and a better start for any recipe
  that uses it." (rows made before it are updated and loaded again at script load).
- **Guards:** a Cut press counts only during a Skinning cast or 1.5 s after it; the Work Panel
  refuses a piece or practice while dead; a graded dish's boost needs its eating aura within 1 s
  of the use (`EAT_MS`), because the item-use hook runs before the cast's checks and a failed eat
  must not boost a later plain meal of the same food.
- **Numbers:** Embossed Leather Gloves are learned at Leatherworking 55 (`trainer_spell` 3756).

## Tickets

| Ticket | What | Files | Agent |
| --- | --- | --- | --- |
| SK01 | The Cut, Fine leather rows | new `rustwrath_skinning.lua`, new `Skinning.xml`, `layer.toc`, `manifest.rs` (WRATH_LAYER and its test), the prefix list in `wrath.rs` | DeepSeek |
| LW01 | Leatherworking craft, its recipes; icons per craft; Plain/Fine split | `rustwrath_forge.lua`, `Forge.xml`, forge tests | DeepSeek |

Both are live Lua plus client UI: no server rebuild; the scripts deploy by copying into
`lua_scripts` once the owner says so, the UI with the owner's next client build.

## Open for the owner

- Should a botched Cut ever cost anything (today: never)?
- Next pair: Mining + (a smelting step on the Anvil), or Herbalism + Alchemy's Fine herbs.
