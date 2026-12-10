# 2026-12-10 SK01 Skinning, the Cut

Branch `feat/sk01-skinning-cut`, worktree `D:/Projects/wow/worktrees/sk01-skinning-cut`.
Local commits only; nothing was pushed. Server-side source is read-only (`D:/WOW/WM_BridgeLab`
and `D:/Projects/wow/server/rw-dev/mod-ale`); no cargo, build, worldserver or DB write ran here.

## Server flow, confirmed from source

**The Skinning ranks.** The client's spell catalog (the installed DBCs) pins the chain in
`crates/benilla-formats/src/spells/catalog_tests.rs:293-303`: for `id in [8613, 8617, 8618,
10768]` every rank carries `SPELL_EFFECT_SKINNING` as `Effect[0]`; `crates/benilla-app/src/
ui_action/mod.rs:339` names the same chain in id order, and `catalog_tests.rs:245-249` pins the
Skinning Knife tool (7005) on 8613. The client matches the cast event by the shared name ("Skinning"
for every rank), not by id.

**The cast and the check.** The cast-time check is `Spell.cpp:6237-6257`: the target must carry
`UNIT_FLAG_SKINNABLE` (:6242), a non-critter corpse must be looted (:6246), and the level formula
is `ReqValue = skillValue < 100 ? (TargetLevel - 10) * 10 : TargetLevel * 5` (:6253), read from
`Player::GetSkillValue` (:6251).

**The effect and the loot.** `Spell::EffectSkinning` is `SpellEffects.cpp:4852`; it reads the
creature's level (:4863) and its required loot skill (:4865), removes the skinnable flag (:4867),
sends `LOOT_SKINNING` for the corpse GUID (:4869), and computes the skill requirement as
`targetLevel < 10 ? 0 : targetLevel < 20 ? (targetLevel - 10) * 10 : targetLevel * 5` (:4871) over
`GetPureSkillValue` (:4873). **That :4871 formula is the one this script uses for the Fine
margin** (it is the gathering-skill requirement); the :6253 cast check gives the same answer for
every target a player can actually skin (for skill < 100 the two agree at levels 10-19 and both
allow < 10; at 20+ the cast check's `TargetLevel * 5` is the same as the effect's), so a skin that
happened has a non-negative margin by construction.

**The loot event.** `Player::StoreLootItem` calls
`sScriptMgr->OnPlayerLootItem(this, newitem, item->count, this->GetLootGUID())`
(`Player.cpp:13813`). `Player::SendLoot` filled the skinning loot from
`SkinLootId` (`Player.cpp:8265`), set `loot->loot_type = loot_type` (:8328) to `LOOT_SKINNING`,
and `SetLootGUID(guid)` (:8338) with the creature GUID EffectSkinning passed. So the event's loot
GUID is the corpse, and its loot type is still `LOOT_SKINNING = 6` (`LootMgr.h:85`) when the item
is taken. mod-ale reaches `PLAYER_EVENT_ON_LOOT_ITEM` (`Hooks.h:199`, id 32) through
`ALE_SC.cpp:699` and pushes `(player, item, count, guid)` at `LuaEngine/hooks/PlayerHooks.cpp:66-71`
— note `Hooks.h:199`'s comment still lists four arguments; the push has the guid fifth.

The script looks the corpse up with `Player:GetMap` (`WorldObjectMethods.h:33`) +
`Map:GetWorldObject` (`MapMethods.h:189`), checks `Creature:GetLoot`
(`CreatureMethods.h:1370`) / `Loot:GetLootType` (`LootMethods.h:397`) = 6, and reads the level
with `Unit:GetLevel`. `Player:GetPureSkillValue` is `PlayerMethods.h:1142`. The press age uses
`GetTimeDiff` (`ALEUtility.cpp:19`, `getMSTime` difference, wrap-safe); `HasRWChannel` is
`PlayerMethods.h:3506`.

**The client's own cast start.** The server's `PLAYER_EVENT_ON_SPELL_CAST` fires at
`Spell.cpp:3776`, in `Spell::cast` before the effects, i.e. only when the cast has already
ended, so it cannot open a bar during the cast. The client's UI edge is
`crates/benilla-app/src/ui_script/wrath_cast.rs:111`: `Kind::Started` posts `UNIT_SPELLCAST_START`
with `(unit token, name, rank, cast serial)` (:135-146); the event is admitted for the Wrath
in-game VM in `crates/benilla-ui/src/script/target.rs` (`WRATH_INGAME_EVENTS`). The player's
tokens include `"player"` (`benilla-ui/src/script/unit/resolve.rs:342-...`). The timeline comes
from `UnitCastingInfo`, whose 12340 tuple is `name, nameSubtext, text, texture, startTime, endTime,
isTradeSkill, castID, notInterruptible` (`wrath_spell.rs:113-155`; the app fills it at
`wrath_queries.rs:179-228`), the same 5th/6th values the stock 3.3.5 `CastingBarFrame.lua` reads.
`Kind::Launched` posts `UNIT_SPELLCAST_SUCCEEDED` + `UNIT_SPELLCAST_STOP`, `Failed`/`Interrupted`
post their own events (:112-117), which is what hides the bar.

## What was done

**`integrations/ale/rustwrath_skinning.lua` (new).**

- `K`: the one tunables table — `PRESS_TTL_MS = 10000`, `SKILL_SKINNING = 393`
  (`SharedDefines.h:3196`), `LOOT_SKINNING = 6`, the Fine chance (`per_margin 0.5, cap 40,
  good_press 50, weight 30`), the perfect Cut (`>= 90`, 25%, one Ruined Leather Scraps 2934).
- `M.required_skill(level)`: the core's :4871 bands.
- `M.fine_chance(margin, press)`: `min(40, floor(margin x 0.5)) + floor(press x 30 / 100)`, 0
  below press 50, capped at 100.
- `M.corpse(player, guid)`: the loot GUID → map object → `GetLoot():GetLootType() == 6`, so a
  normal corpse loot, a fishing catch or a vanished guid never rolls.
- The press store `M.CUT` (player guid low → `{ press, at, fine_used, bonus_used }`), the latest
  press for the current skin; `M.age` uses `GetTimeDiff`.
- `on_cut` (`RWSKIN CUT <0-100>`, clamped, only `armed(player)` = `Player:HasRWChannel()`),
  `on_loot` (scrap bonus on the first item of the skin; then the Fine roll on the first leather or
  hide, once per press), `on_logout`, and the addon handler (whisper-to-self shape, as fishing).
- `M.LEATHER` (2318→863000, 783→863001, 2319→863002, 4232→863003, 4234→863004), `M.fine_sql`
  (an `INSERT ... SELECT` copying every `item_template` column from
  `information_schema.COLUMNS`, changing only entry, `Fine <name>`, Quality 2, Buy/Sell ×1.5) and
  the deferred `ensure_leather()` that inserts the missing rows and `rw_native_apply`s them.

**Client: `crates/benilla-app/assets/ui/Skinning.xml` (new).** A small Cut bar anchored above
`CastingBarFrame`, opened on `UNIT_SPELLCAST_START` with the `player` token and the Skinning name
(read from `GetSpellInfo(8613)` at load, fallback "Skinning"), swept from
`UnitCastingInfo("player")`'s start/end; a green sweet spot of the middle 10% (the server's
`press >= 90`), one key **K**, a click on the bar, and `/cut`. The press is the marker's distance
from the middle (100 in the green), sent as `RWSKIN CUT <0-100>`; the frame then gives the mouse
and keyboard back. It slides out on `UNIT_SPELLCAST_DELAYED` and hides on STOP / FAILED /
INTERRUPTED (or at the end of the sweep). Written in the closures-read-neither-`this`-nor-`self`
form so the layer loads it on either target.

**Rust (source only):** `layer.toc` entry + comment; `WRATH_LAYER` and its test list in
`ui_script/manifest.rs`; the `LAYER` list in `shipped_xml_tests.rs::the_layer_does_not_grow`;
`RWSKIN` in `rw_addon_line` plus one assertion in
`only_rustwrath_addon_prefixes_take_the_channel` (`wrath.rs`).

## Decisions worth the coordinator's eye

- **One Fine roll per press**, on the first leather or hide the skin gives (`fine_used`), like
  fishing's one swap per catch: a corpse that gives leather + hide cannot produce two Fine items
  from one Cut. The scrap bonus is independent and fires once on the first item of the skin
  (`bonus_used`). Both are one-line changes if the owner wants per-item rolls.
- **The press is fresh for 10 s** (the cast is ~2 s; the player may take a few seconds to click the
  item). Age is the core's wrap-safe `GetTimeDiff`.
- **The server needs no cast event:** the client owns the bar, and a press is timestamped. A press
  for a client without the RustWrath channel is ignored at both the press and the loot, so stock
  clients, `WOW_STOCK_UI=1` dev boots and the ~1500 playerbots skin exactly as before.
- A poor Cut consumes the press (plain skin, no Fine); nothing is refused or lost.

## Tests

`python integrations/ale/audit/skinning_test.py` (lupa, Lua 5.2): **14 server cases PASS** — the
required-skill bands, the Fine chance range and cap, a fresh press making the first leather Fine
once, an expired press, a press surviving the uint32 clock wrap, an unarmed client, a normal corpse
loot (type 1) and an unknown guid left alone, bags full keeping the plain leather, the perfect Cut
scrap (once per press, and a miss), a poor press, hides vs non-leather loot, CUT parsing/clamping
and other words/prefixes/recipients, logout clearing, and the five Fine rows (copied columns, names,
Quality 2, prices, base entries, `rw_native_apply`). The same run parses `Skinning.xml` with
ElementTree and `load`s its Lua chunk under Lua 5.2: PASS.

An ad-hoc lupa stub of the frame API (not committed) also ran the client chunk: hidden at load,
opens on the player's own Skinning start, K at the middle sends `RWSKIN CUT 100`, STOP hides, another
spell's start opens nothing, and a delayed cast keeps the bar and reads lower.

## Not checked / open

- **No cargo, rustfmt or build** (ticket rules): the Rust edits are source-only; Windows CI on the
  final push checks them. The `wrath.rs` assertion was written to rustfmt's one-line form.
- **No server, DB or client run.** The Fine rows are inserted by `ensure_leather()` at script load
  (the first live run does the DB insert, then `rw_native_apply` makes them live); their ids are
  free per the design's 2026-12-10 check (`skinning-and-leatherworking.md:12-13`), and LW01 owns
  their use (863000). Item ids 2318 and 2934 were also read in
  `integrations/ale/rustwrath_alchemy_data.lua:207-208`; 783, 2319, 4232, 4234 are the design's
  table (`skinning-and-leatherworking.md:31-32`) and the ticket's own list — no live DB was opened.
- The Fine rows need the client item cache to pick them up (H01-07's refresh, or a client reopen
  after the server made them live).
- `the_layer_does_not_grow` stays `#[ignore]`d and already lacked ServerPanel/ManaBars/SpellSlots
  before this ticket; Skinning.xml was added at its layer.toc position as the ticket asked.
- The press is sent by the client at press time and the loot click later; both are client messages
  on one connection, so the press arrives first. A patched client could of course press perfectly.
- The bar's timeline is the client's observed cast interval, not the server's original start
  (latency shows up as a shorter sweep, as the stock cast bar does).

## In-game checks for the owner

1. Skin any low-level beast (e.g. a wolf): the Cut bar appears above the cast bar and sweeps; press
   **K** (or click) when the marker is in the green. A plain skin is the miss.
2. At the loot: a good Cut sometimes gives `Fine Light Leather` / `Fine Light Hide` (green)
   instead of the plain item; a perfect Cut sometimes adds one Ruined Leather Scraps with its chat
   line.
3. Cancel a skinning cast (move) or let a mob hit you into a delay: the bar hides on the cancel and
   slides out on pushback.
4. With full bags a Fine roll leaves the plain leather with "No room for the fine leather".
5. A normal corpse's loot, a fishing catch, and another player's skin are untouched even right
   after a Cut.
6. Boot a dev client with `WOW_STOCK_UI=1` (no layer, so no Skinning.xml) and skin: no bar, plain
   loot as before — the Cut must not cost a client that cannot answer.
