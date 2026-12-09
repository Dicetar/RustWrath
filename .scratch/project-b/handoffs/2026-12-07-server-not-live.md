# Server not-live route audit

Status: ready to merge
Owner: OpenCode / DeepSeek
Branch: audit/server-not-live-2
Issue: server-rebuild-batch
Next: Owner deploys the Souls dummy fix (copy `integrations/ale/rustwrath_souls.lua` to `run\lua_scripts`) and decides the three items that can only move with a server build (spellmaking shim, SoulsMeleeHit procs, DealDamage spell form).

## Scope and revalidation

Read-only source audit plus documentation of routes. Excluded Souls ranged files and all alchemy
files are untouched. No server checkout is modified, no native server module is built, no Lua is
deployed, and no database/client/live process is started.

Continued from `audit/server-not-live` (which held only its note) on a fresh branch from
`origin/main` `5788a3648`, 2026-12-09. Every item below was re-read against current
`origin/main` and the read-only server tree `D:\Projects\wow\server\WM_BridgeLab` (its
`src` is not a git checkout; the HEAD values quoted are the ones `server-rebuild-batch.md`
records). Route classes follow the owner's hotpatch rule (2026-11-20):

- **LIVE** - ALE Lua (auto-reload), a module config line + `.reload config`, or a world-DB row a
  running server re-reads. No restart.
- **NEEDS BUILD** - C++/native only. Written down here, not scheduled; the owner decides.
- **DONE / SUPERSEDED** - no action.

## `server-rebuild-batch.md` items

| # | Item | Route now | Left |
|---|---|---|---|
| 1 | Ranged aggro never enters melee state | DONE (deployed 2026-11-17) | Owner in-game check |
| 2 | Souls combat server slice | LIVE (ALE) | none |
| 3 | Spellmaking submit shim | NEEDS BUILD | Owner: still wanted? |
| 4 | ALE (Eluna) Lua, auto-reload | LIVE | none |
| 5 | Random enchants roll any tier | LIVE (ALE + config reload) | Owner switch-over |
| 6 | Crafting while moving | LIVE (ALE + client live code) | Deploy both together |
| 7 | Disenchant bottle | SUPERSEDED (Enchant Bottle) | none |
| 8 | Souls hits count as the auto-attack | HALF LIVE (rage, queued strike) | Procs/skill-ups need a build |
| 9 | Grey autosell | LIVE (ALE) | none |

### 1. Creatures that aggro from range never enter melee state - DONE

The shared melee fix is in the deployed source: `UnitAI::DoMeleeAttackIfReady` calls
`me->Attack(victim, true)` when `UNIT_STATE_MELEE_ATTACKING` is missing
(`src/azerothcore/src/server/game/AI/CoreAI/UnitAI.cpp:57`, Project B comment). It was deployed in
the 2026-11-17 build. An ALE substitute exists (`CREATURE_EVENT_ON_ENTER_COMBAT` could call
`creature:Attack(target, true)`) but is not needed while the C++ fix runs. Left: the owner's
in-game check (fight a bandit pulled from range; the ready stance should hold between swings).

### 2. Souls combat server slice - LIVE

`integrations/ale/rustwrath_souls.lua` in `run\lua_scripts`; ALE reloads it. Nothing to write.

### 3. Spellmaking submit shim - NEEDS BUILD

The shim is an exported `SpellmakingV3::SubmitCommand(Player*, std::string)` plus a
`mod-wm-bridge` verb (`docs/live-rules/B-001B-1-contract.md` section 5 (a)). The deployed
`mod-multiclass` has `SpellmakingV3::Open` and the graph code but no `SubmitCommand`
(`D:\Projects\wow\server\WM_BridgeLab\src\modules\mod-multiclass\src\SpellmakingV3.h`,
`SpellmakingV3.cpp`; searched for `Submit`, no match), and ALE exposes no Spellmaking method, so
there is no ALE/config/DB route. Owner: confirm it is still wanted before it goes in a build.

### 4. ALE (Eluna) Lua with auto-reload - LIVE

Infrastructure; `ALE.AutoReload = true` in `run\configs\modules\mod_ale.conf`, scripts in
`run\lua_scripts`. Nothing to write.

### 5. Random enchants roll any tier - LIVE, owner switch-over

`integrations/ale/rustwrath_random_enchants.lua` takes over the roll and is idle until the owner
sets `RandomEnchants.Enable = 0` in `run\configs\modules\random_enchants.conf` and runs
`.reload config` (the script's own header, lines 6, 261-262). Pure config + ALE route. The
script's level filter also fixes the level-60 enchant on a low-level item.

### 6. Crafting while moving - LIVE, deploy both halves

Server: `integrations/ale/rustwrath_crafting.lua` clears `SPELL_INTERRUPT_FLAG_MOVEMENT` on
every tradeskill row at load. Client: `spell::movement_interrupts` in
`crates/benilla-app/src/spell/` (live-code patchable). Deploy the Lua before or with the client
patch. No build needed.

### 7. Disenchant bottle - SUPERSEDED

The owner dropped one bottle per enchant for one chargeable Enchant Bottle
(`.scratch/project-b/prompts/brainstorm-enchant-bottle-2026-11-20.md`); the Enchant Bottle is
implemented in `integrations/ale/rustwrath_enchant_bottle.lua`. Nothing to do here.

### 8. Souls hits count as the auto-attack - HALF LIVE

Live in ALE: `reward_rage` and `queued_strike_replaces_swing` (the script's comments at
`rustwrath_souls.lua` "Strike delivery"). Not live: weapon procs, seals, Flurry, Deep Wounds,
skill-ups - they need `ProcSkillsAndAuras` with a melee `DamageInfo`, which no ALE method
reaches. The prepared C++ route is the S01 native swing:
`integrations/server/patches/mod-ale/S01-02-souls-melee-hit.patch` adds `Unit:SoulsMeleeHit`;
`SoulsMeleeHit` is not in the deployed mod-ale tree (searched, no match), so it waits for a
server build. The script already uses it when present (`souls_melee_hit`).

### 9. Grey autosell - LIVE

`integrations/ale/rustwrath_junk_bag.lua` implements the owner's 2026-12-07 rule. At a rebuild
the `mod-junk-to-gold` module can be removed; no restart is needed for the rule itself.

## The handoff's Server section

- **`rw_native` does not compute a live-loaded spell's crit mark** - NEEDS BUILD (native loader).
  `ObjectMgr::InitializeSpellInfoPrecomputedData` sets `SetStackableWithRanks`, `SetCritCapable`
  and `SetSpellValid` at startup only; a live-loaded spell keeps the constructor values and never
  crits (`integrations/native/rw_native/CONTRACT.md:306-309`). ALE workaround is LIVE and already
  in use: `rustwrath_souls.lua`'s `strike_spell.core_crits` reads `IsStackableWithRanks` and rolls
  the crit itself until the next server start. No ALE route to set the marks.
- **Training dummies refuse the Souls strike spell** - LIVE FIX on this branch, see below.
- **mod-ale's `DealDamage` with a spell id deals 0** - NEEDS BUILD (mod-ale). Confirmed:
  `UnitMethods.h:2498` builds `SpellNonMeleeDamage dmgInfo(unit, target, spellInfo, school)` and
  never copies the `damage` argument into it, so `DealSpellDamage` applies 0. ALE workaround is
  LIVE: pass the school and no spell id (the wand path does exactly that,
  `rustwrath_souls.lua` `land_shot`). A one-line mod-ale fix would restore the spell form.
- **The older "Rebuild" server tree keeps about eight modules BridgeLab lacks** - not a hotpatch
  item: it is a module set on a different server tree, so it needs a build/repack. Owner decides
  when.

## The dummy fix written on this branch (item 1 of the queue)

`integrations/ale/rustwrath_souls.lua`, two small changes:

1. `deliver` records the intended damage on its landing record (`delivering.damage`).
2. `on_damage_dealt` reads the landing record before its zero-damage guard. For a target whose
   entry is a stock training dummy it marks the strike landed and returns the strike's number (never
   the dummy's last point of health).

Why: `npc_training_dummy::DamageTaken` (`npcs_special.cpp:315,328`) sets every hit to 0 inside
`Unit::DealDamage` (`Unit.cpp:1191`), before ALE's `PLAYER_EVENT_ON_DAMAGE` hook. ALE sees 0,
so the script decided the strike had not landed and landed the raw fallback too - and the dummy
showed nothing. The core writes the hook's return value back into the hit
(`PlayerHooks.cpp` `OnPlayerDamage`), so returning the number restores the hit. The dummy
entries are read once from the world DB (`creature_template` where `ScriptName =
'npc_training_dummy'`), so no entry list is hard-coded.

What it does not do: it cannot make a stock dummy lose its last health point, and it only helps
when the strike spell reaches the target at all (a cast refused before the hit has no damage
event). The strike spell's procs run in the core's spell-hit path regardless of the dummy's
zeroing (`Spell.cpp` procs after `DealSpellDamage`), so the restored hit is the one the owner
sees; whether every enchant proc shows on a dummy is an owner check.

## Checks run

- `python integrations/ale/audit/run_lua_test.py integrations/ale/audit/souls_dummy_test.lua integrations/ale/rustwrath_souls.lua`
  -> `souls dummy: all ok` (lupa). The same test on `origin/main`'s script fails at
  "a dummy's zeroed strike is not landed twice", so it pins the change.
- `python integrations/ale/audit/run_lua_test.py integrations/ale/audit/souls_shot_test.lua integrations/ale/rustwrath_souls.lua`
  -> `souls shot: all ok` (the existing shot mock still passes).
- Not run: Cargo, the client, the server, or a database. Nothing deployed. Markdown + ALE pushes run
  no CI.

## Not done

- The owner has to copy `rustwrath_souls.lua` into the server's `lua_scripts` (ALE reloads it).
- In game: hit a training dummy with a Souls swing - its number should show, it should not lose its
  last point, and enchant procs should be observable.
