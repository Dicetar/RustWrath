# SK01: Skinning, the Cut

Design: `docs/architecture/skinning-and-leatherworking.md` (Skinning section). Model to follow:
F01, the Fishing Bite (`integrations/ale/rustwrath_fishing.lua`, `crates/benilla-app/assets/ui/Fishing.xml`,
its tests `integrations/ale/audit/fishing_test.*`, its note `.scratch/project-b/handoffs/2026-12-10-F01-fishing-bite.md`).

## To do

1. **Confirm the flow from source** and cite file:line in the note: the Skinning spell ranks (ids),
   `Spell::EffectSkinning` and the loot (`SpellEffects.cpp` ~4869), the required skill of a corpse
   (how the core computes it from the creature's level), `PLAYER_EVENT_ON_LOOT_ITEM` (32) args for a
   skinning loot (loot source guid = the corpse), and that the client UI sees its own cast start
   (which event the RustWrath UI layer fires for the player's cast start; read the client code,
   `crates/benilla-ui` and `crates/benilla-app/src/ui_script`). Sources: core
   `D:\WOW\WM_BridgeLab\src\azerothcore`, mod-ale `D:\Projects\wow\server\rw-dev\mod-ale`. Read only.
2. **`integrations/ale/rustwrath_skinning.lua`** (new): the CUT press store (per player, a few
   seconds), the Fine roll on a looted leather/hide with a fresh press, the swap, the perfect-Cut
   scrap bonus, armed only with `Player:HasRWChannel()`; numbers in one table at the top.
3. **Fine leather rows** 863000-863004 per the design (copy every column like
   `rustwrath_fishing.lua`'s `fine_sql`; insert if missing; `rw_native_apply("item_template", e)`).
4. **Client:** `crates/benilla-app/assets/ui/Skinning.xml` + `layer.toc` entry + `WRATH_LAYER` in
   `crates/benilla-app/src/ui_script/manifest.rs` (and its test's list there, and the `LAYER` list
   in `shipped_xml_tests.rs::the_layer_does_not_grow`), `RWSKIN` in the prefix list in
   `crates/benilla-app/src/wrath.rs` plus one test line, as F01 did. The Cut bar: shown on the
   player's own Skinning cast start, a sweeping marker and a sweet spot, one key (pick a free one,
   say which) and a click; hidden when the cast ends or is interrupted.
5. **Tests:** `integrations/ale/audit/skinning_test.lua` + `.py` (lupa, Lua 5.2), mock world: press
   store and expiry, Fine chance range, the swap, bags full, scrap bonus, unarmed client untouched,
   non-leather loot untouched, the row SQL.

## Rules

Read `.scratch/project-b/issues/S01-00-how-server-tickets-work.md` (build-free parts apply). No
cargo, CMake, MSBuild, worldserver or DB writes; no edits under `D:\WOW\WM_BridgeLab`; no push;
never edit `rustwrath_alchemy*.lua`, `rustwrath_forge.lua`, `Forge.xml` (LW01 owns them) or
`rustwrath_fishing.lua`; no Cheat Engine folders or DLLs (lupa only).
Note: `.scratch/project-b/handoffs/2026-12-10-SK01-skinning-cut.md`.
