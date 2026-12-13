# Server rebuild 1 (S01) and the server roadmap

Status: planning, 2026-12-09. The owner lifted the hotpatch-only rule "for a while" and asked to
prepare server work: the C++ backlog and server features the project can build on later.
Tickets: `.scratch/project-b/issues/S01-*.md`. How the code is kept and built:
`integrations/server/README.md`.

## Rules for this batch

- All C++ is written and reviewed first, in the dev tree (`D:\Projects\wow\server\rw-dev`), on one
  branch per ticket. The live source `D:\WOW\WM_BridgeLab\src` is not touched until deploy.
- The coordinator merges the ticket branches, compiles the batch in a separate build folder, and
  keeps `patches/` and `mod-rustwrath/` in this repo current.
- **One deploy:** apply the batch to the live source, build, replace `run\worldserver.exe`, restart.
  That happens once, at a time the owner picks. Back up the exe, the PDB and the world/characters
  DB first.
- The rw_native DLL resolves core symbols from the PDB and gates on struct layouts
  (`integrations/native/rw_native/CONTRACT.md`). Every core change can move a layout, so the DLL is
  checked against the new exe before deploy (S01-09). If it refuses, live table upserts stop until
  it is rebuilt.
- Lua stays the place for game rules. C++ adds what Lua cannot reach: hooks, methods, item data,
  packets. Each C++ feature gets a Lua face, so the rules on top stay live.

## Batch 1 contents

| Ticket | What | Unblocks | Where | Agent |
|---|---|---|---|---|
| S01-01 | Batch setup: dev tree, module skeleton, build folder, deploy script | every other ticket | repo + rw-dev | coordinator |
| S01-02 | `Unit:SoulsMeleeHit(target, damage, crit)` runs the real melee tail (procs, skill-ups, rage); `DealDamage` with a spell id deals its damage | Souls procs (Crusader, Windfury, seals, Flurry, Deep Wounds), weapon skill, training dummies, wand procs | mod-ale patch | DeepSeek |
| S01-03 | Aura and cooldown API: `Unit:GetAuras()`, `Aura:GetEffect(i)` with `GetAmount/SetAmount/GetMiscValue`, `Player:AddSpellCooldown(spell, ms)` | 6+ alchemy effects now simplified; an aura ledger that survives reloads | mod-ale patch | DeepSeek, after S01-02 |
| S01-04 | Hooks: all-creature spell cast (before cast, cancellable), all-creature deal-damage (fix the dead event 13), emote (fix 23), player death intercept (before a killing blow lands, can prevent it) | enchant Last Horizon, creature cast tricks, "cheat death" effects | mod-ale patch (+ a core hook if needed) | ClaudeJr when its package refills, else DeepSeek |
| S01-05 | Item affixes: any number of extra enchants per item, stored with the item, applied by the core like normal slots, sent to the RustWrath client | crafted quality without the 15-line cap, affix loot, the Enchant Bottle's future | core patch + mod-rustwrath + Lua API + client | DeepSeek, after S01-02 (Pi token package too low on 12-09) |
| S01-06 | Drop mod-junk-to-gold; turn mod-random-enchants' roller off at build (the Lua roller replaced it) | the Junk Bag's "sold for" line and stack bug | build config | coordinator |
| S01-07 | Re-enable `Unit:SetVisible`, `SummonGuardian`, `DisableMelee`, `SetCanFly`; `Creature:IsOutdoors` | alchemy rows marked SIMPLIFY | mod-ale patch | DeepSeek, after S01-03 |
| S01-08 | Grade and item guid on trade and inspect for the RustWrath client | crafted quality everywhere (owner: lowest priority) | mod-rustwrath | later |
| S01-09 | rw_native against the rebuilt exe: layout gates, rebuild the DLL if needed | live table upserts after deploy | rw_native | coordinator |

Also ready for the next build (2026-12-09): **mana for every class**, module only
(`mod-rustwrath/src/mod_rustwrath_mana.*`, `conf/mod_rustwrath.conf.dist`; design
`docs/superpowers/specs/2026-12-09-mana-for-all-classes-design.md`). No core patch, no layout
change. The dev tree's `modules/mod-rustwrath` links to the `server-batch1` worktree, which must
merge main first.

Order: S01-01 first (done with this plan). S01-02, S01-04 and S01-05 run in parallel (different
files). S01-03 and S01-07 follow S01-02 in mod-ale, because they edit the same method tables.

Re-check before adding: the mana ward / spell parry and combo-point items in
`handoffs/2026-11-25-er-guard-poise.md` may already be possible in Lua (the 12-07 feasibility note
lists `PLAYER_EVENT_ON_DAMAGE` and `MODIFY_SPELL_DAMAGE_TAKEN` as live). The spellmaking submit
shim (`server-rebuild-batch.md` item 3) is dropped with Spellwright (scrapped 2026-12-05).

## Roadmap: server features to build on later

Not tickets yet; each becomes an S02+ ticket when the owner picks it.

1. **RustWrath channel.** A custom opcode pair (client <-> server) carrying our messages as
   binary records, instead of addon whispers (255-byte text, throttled, visible to addons). Every
   window we add (Anvil, Junk Bag, alchemy, rows) moves onto it. The biggest platform win:
   cheaper, faster, typed.
2. **Item instance data.** S01-05's per-item store, opened up: affixes, per-item grade (seen by
   the server too, so loot rules and vendors can use it), maker notes, item level growth. Pairs
   with an item `upgrade` path for crafting.
3. **Custom stats.** New unit stat slots (Poise, Stamina for Souls, Craft Focus) the core tracks
   and the client shows, instead of auras standing in for them.
4. **Souls combat in C++.** Stamina, poise, i-frames and hit windows checked server-side at core
   tick rate, with Lua tuning tables. Today Lua timers carry it.
5. **More live tables.** Core commands to reload spell ranks, `spell_area`, stack rules, creature
   templates and loot, replacing the DLL's layout surgery.
6. **Real extra bag slots.** A sixth bag (the Junk Bag as a real container), if the client grid is
   kept.
7. **Server-side UI data push.** A generic "panel" record family on the channel (1) so new
   windows need no new protocol.
8. **Modules from the Rebuild tree** (`D:\WOW\Azerothcore_WoTLK_Rebuild\source\azerothcore\modules`),
   the ones BridgeLab lacks; the owner picks which to add:
   - `mod-dungeon-master`: procedural dungeon challenges.
   - `mod-mythic-plus`: Mythic+ style scaling dungeon runs.
   - `mod-flightmaster-whistle`: call a flight master to you.
   - `mod-quest-loot-party`: quest items drop for the whole party.
   - `mod-weekendbonus`: more XP, gold, reputation and skill-ups on weekends.
   - `mod-player-bot-reset`: resets bots past a set level.
   - `npc-subclass`, `mod-customserver`: README unclear; read the code before picking.

## Not possible or not wanted

- More than 12 real enchant slots: the 3.3.5 item field layout and stock clients fix it; S01-05
  gets the same result without breaking them.
- Patching mod-junk-to-gold instead of dropping it (owner, Junk Bag note).

## Next batch candidates

| Ticket | What | Unblocks | Where | Status |
|---|---|---|---|---|
| S03-01 | Souls walk-cast: `Player:SetWalkCast(bool)`; a marked player who walks (not falls) passes the cast and channel moving checks (`Spell::prepare`, `Spell::update`, the channel's `AURA_INTERRUPT_FLAG_MOVE` in `Unit::UpdatePosition`). A file-static set in `Spell.cpp`: no struct layout change, rw_native's gates untouched | casting while walking in Souls mode (`rustwrath_souls_catalysts.lua` turns it on with the mode and tells the client `WALKCAST 1`) | core + mod-ale patches `S03-01-walk-cast.patch`; dev branches `s03-walkcast` | built and deployed with batch 2 (2026-12-10) |
| S03-02 | Souls spell bolt lands at once: `Unit:CastSpellLanded(target, spell)` marks the player's caster and spell (a file-static map in `Spell.cpp`, 2 s life) and casts it triggered; that cast's unit targets get no missile delay (`Spell::AddUnitTarget`) and `Spell::_cast` handles it immediately, using the mark up. Only triggered casts read the mark | the catalyst's spell bolt: the client flew the missile and saw it strike, and without this the landing cast flew again from the caster, the damage a second late at 30 yd (`rustwrath_souls_catalysts.lua` uses it when the method exists) | core + mod-ale patches `S03-02-bolt-lands-at-once.patch`; dev branches `s03-landnow` (from `rw/batch2`) | written 2026-12-10, not built: the owner builds it with the next batch |
| S03-03 | A resisted or absorbed school hit shows what it dealt: ALE's `Unit:DealDamage(target, n, dur, school)` with no spell id hands `SendAttackStateUpdate` the whole hit, which takes the absorb and the resistance off itself; handed what was left, it took them twice (4294967231 on a hit more than half resisted). The health taken was always right | the numbers of a swing's elemental parts, poison and burst ticks, creature bolts, boss affixes and two alchemy effects. A wand's bolt no longer needs it (its own spells, 857611-857616) | mod-ale patch `S03-03-resisted-hit-number.patch`; dev branch `s03-hitnumber` (from `s03-landnow`) | written 2026-12-13 (owner: "Yes, add it"), not built: the owner builds it with the next batch |
