# S01-02 — `Unit:SoulsMeleeHit` and a spell-id `DealDamage`

Status: done, not built, not run. Owner/agent: DeepSeek (OpenCode). Rules: S01-00.
Ticket: `.scratch/project-b/issues/S01-02-souls-melee-hit.md`. Design: `server-rebuild-batch.md` item 8.

- mod-ale worktree `D:/Projects/wow/server/rw-dev/wt/S01-02`, branch `s01-02`, commit `e21fa4e`
  (from `rw/base` = `1ab53ba`). Patch:
  `integrations/server/patches/mod-ale/S01-02-souls-melee-hit.patch`.
- RustWrath worktree, branch `feat/s01-02-souls-melee-hit`: `integrations/ale/rustwrath_souls.lua`,
  `integrations/ale/audit/souls_shot_test.lua`, this note, the patch (all committed on that branch).
- Core read: `D:/Projects/wow/server/rw-dev/azerothcore`, branch `rw/base`, HEAD `92ed490`
  ("BridgeLab live local edits, snapshot 2026-12-09"). The batch note's line numbers are from
  `5e741c3`; `Unit.cpp` carries the local WM Overclock edits (+~200 lines before
  `CalculateMeleeDamage`), so its numbers were re-found below.

Nothing was compiled (no CMake, MSBuild, cargo, worldserver or database command). The only
check run is the lupa test (last section).

## Part A — `Unit:SoulsMeleeHit(target, damage[, critical])`

`src/LuaEngine/methods/UnitMethods.h`, after `DealDamage`; registered next to it in
`src/LuaEngine/LuaFunctions.cpp:469`.

One main-hand auto-attack swing whose damage and outcome the caller decided:

1. **Guards** (stock `Unit::AttackerStateUpdate`, Unit.cpp:2941-2954): attacker/target dead,
   `UNIT_FLAG_PACIFIED` (UnitDefines.h:274) or `UNIT_STATE_CANNOT_AUTOATTACK` (UnitDefines.h:221,
   the stun/cast states) → `false`. No line-of-sight test: the caller judged reach, and a refused
   swing already falls back to raw damage in the Lua. No `GetMeleeHitRedirectTarget`, no
   sitting-victim crit, no sparring `HITINFO_FAKE_DAMAGE`.
2. **`AtTargetAttacked(target, true)` and `RemoveAurasWithInterruptFlags(AURA_INTERRUPT_FLAG_MELEE_ATTACK)`**
   (Unit.cpp:2960-2961; the flag is SpellDefines.h:55). Stock calls them *before* the queued
   strike; the batch note lists them in the "tail" but they are at 2960-2961, so this follows the
   core, not the note's ordering.
3. **Queued melee spell** (Unit.cpp:2974-2998): `GetCurrentSpell(CURRENT_MELEE_SPELL)`
   (Unit.h:1576, enum Unit.h:555); `CheckCast(false)` (Spell.h:472) — on failure
   `SendCastResult` (Spell.cpp:4640), `SendInterrupted` (Spell.h:527), `finish(false)`
   (Spell.h:464), `SetExecutedCurrently(false)` (Spell.h:578); `SPELL_FAILED_NO_POWER`
   (SharedDefines.h:1022) falls through to a plain swing, any other failure returns `false`;
   on success `cast(true)` (Spell.h:462), return `true`. This is Heroic Strike, Cleave, Maul,
   Raptor Strike replacing the swing.
4. **`CalcDamageInfo`** (Unit.h:482-504) filled as `CalculateMeleeDamage` fills it
   (Unit.cpp:1858-1880) but from the caller: `damages[0].damage = damage`, school
   `GetMeleeDamageSchoolMask(BASE_ATTACK, i)` (Unit.h:890), `attackType` BASE_ATTACK,
   proc attacker `DONE_MELEE_AUTO_ATTACK | DONE_MAINHAND_ATTACK`, proc victim
   `TAKEN_MELEE_AUTO_ATTACK | TAKEN_DAMAGE` (SpellMgr.h:113-143),
   `hitOutCome` `MELEE_HIT_CRIT`/`MELEE_HIT_NORMAL` (Unit.h:289-292), `TargetState`
   `VICTIMSTATE_HIT` (Unit.h:85), `HitInfo` `HITINFO_AFFECTS_VICTIM` plus
   `HITINFO_CRITICALHIT` (Unit.h:99,107). No hit table, no armour, no crit doubling.
5. **`sScriptMgr->ModifyMeleeDamage(target, unit, damage)`** (ScriptMgr.h:580, called by the
   stock swing at Unit.cpp:1954). **Addition to the note's list**, see "Deviations".
6. **Absorb and resistance** with `DamageInfo(CalcDamageInfo const&, 0)` (Unit.h:357,
   Unit.cpp:318) + `Unit::CalcAbsorbResist` (Unit.h:1630), and the full/partial absorb and
   resist `HitInfo` bits, as Unit.cpp:2153-2181 does.
7. **Tail** (Unit.cpp:3006-3024): `DealDamageMods` (Unit.h:1231), `SendAttackStateUpdate`
   (Unit.h:2027), `DealMeleeDamage(&info, true)` (Unit.h:1228; its `Unit::DealDamage` call
   Unit.cpp:2266 is where melee rage comes from, via the `CleanDamage` block Unit.cpp:1301-1322
   and `RewardRage` Unit.cpp:16261; it also calls `CastItemCombatSpell`, Unit.cpp:2318,
   Player.h:2264), then `DamageInfo(CalcDamageInfo const&)` (Unit.cpp:307) and
   `Unit::ProcSkillsAndAuras` (Unit.h:1560), whose melee trigger path trains weapon skill
   (`Player::UpdateCombatSkills`, PlayerUpdates.cpp:1024, called Unit.cpp:12977).
8. Return `true` (ALE `bool`: `ALE::Push(L, bool)`, LuaEngine.h:291).

Other symbols used and their definitions: `HITINFO_FULL_ABSORB`/`PARTIAL_ABSORB`/
`FULL_RESIST`/`PARTIAL_RESIST` Unit.h:103-106, `MAX_ITEM_PROTO_DAMAGES` ItemTemplate.h:613,
`ITEM_CLASS_WEAPON` ItemTemplate.h:293, `HasUnitFlag` Unit.h:747, `HasUnitState` Unit.h:736,
`DamageInfo::GetHitMask` Unit.h:435, `SpellInfo::HasAttribute` SpellInfo.h:441-449,
`SPELL_CAST_OK` SharedDefines.h:1126, `AtTargetAttacked` Unit.h:948,
`RemoveAurasWithInterruptFlags` Unit.h:1408.

Effect for the ticket's goal: rage once per swing (core), weapon and talent procs, weapon
skill-ups, item durability (also Unit.cpp:1472-1480 for a player attacker), and a queued strike
replacing the swing. Off-hand hits do not use this: the method is main-hand only, as designed.

## Part B — `Unit:DealDamage` with a spell id

**Why it dealt 0.** `DealDamage` (UnitMethods.h, the `spell != 0` branch) built
`SpellNonMeleeDamage dmgInfo(...)` and never wrote the caller's damage into it.
`SpellNonMeleeDamage`'s constructor initialises `damage(0)` (Unit.h:507-512), then
`Unit::DealSpellDamage` (Unit.cpp:1832-1855) only calls `Unit::DealDamage`, which runs no
procs. So there were two defects: no damage, and no procs.

**Fix** (same file, same signature):

- Attack type as `Spell::_Spell` chooses it (Spell.cpp:588-616): MELEE by
  `SPELL_ATTR3_REQUIRES_OFF_HAND_WEAPON` (SharedDefines.h:505), RANGED by
  `SpellInfo::IsRangedWeaponSpell` (SpellInfo.h:492, SpellInfo.cpp:1308), otherwise
  `SPELL_ATTR2_AUTO_REPEAT` (SharedDefines.h:449) → RANGED (the wand case).
- School: the spell's own, except a player wand user's ranged spell takes the equipped wand's
  `ItemTemplate::Damage[0].DamageType` (ItemTemplate.h:651), exactly as Spell.cpp:610-616 does
  (`CLASSMASK_WAND_USERS` SharedDefines.h:151, `Player::GetWeaponForAttack` Player.h:1271,
  `Item::GetTemplate` Item.h:229). Without this a wand's Shoot would strike in the Shoot row's
  school, not the wand's.
- `CalculateSpellDamageTaken` (Unit.cpp:1686-1830): armour/block/resilience for the spell's
  class, then `CalcAbsorbResist` (Unit.cpp:1821-1829), and it raises the spell-damage-taken
  script hook (Unit.cpp:1699) so the combat hub sees the hit. Then the existing
  `DealDamageMods`, hit log (`SendSpellNonMeleeDamageLog`, Unit.h:2043) and `DealSpellDamage`.
- Procs, as `Spell::prepareDataForTriggerSystem` fills them (Spell.cpp:2200-2243): MELEE →
  `DONE_SPELL_MELEE_DMG_CLASS` + main/off hand; RANGED → `DONE_RANGED_AUTO_ATTACK` when
  `AUTO_REPEAT`, else `DONE_SPELL_RANGED_DMG_CLASS`; default → the wand check
  (`EquippedItemClass == ITEM_CLASS_WEAPON`, `EquippedItemSubClassMask` bit
  `ITEM_SUBCLASS_WEAPON_WAND` ItemTemplate.h:363, `AUTO_REPEAT`) gives
  `DONE_RANGED_AUTO_ATTACK` — what a stock Shoot raises — else MAGIC/NONE negative. Victim gets
  `TAKEN_DAMAGE` (SpellMgr.h:140). `Unit::ProcSkillsAndAuras` is called with a normal-hit mask
  (`PROC_HIT_NORMAL`, SpellMgr.h:257) and the `DamageInfo(SpellNonMeleeDamage const&, ...)`
  constructor (Unit.h:358). A MELEE/RANGED-class spell also runs `CastItemCombatSpell` guarded
  as Spell.cpp:2858-2860 does (attributes SpellDefines/SharedDefines 390 and 541).

The branch is still reached only when the caller also passes a school (the signature's default
`school` is `MAX_SPELL_SCHOOL`, which takes the flat-physical path first). That keeps every
existing form unchanged; the Lua passes both.

## Part C — the Lua (`integrations/ale/rustwrath_souls.lua`)

- `souls_melee_hit(player)`: `type(player.SoulsMeleeHit) == "function"` feature test.
- `strike_spell.deliver_native`: rolls the script's own weapon crit (`roll_weapon_crit`, shared
  with `roll_crit`), doubles the damage on a crit, calls `player:SoulsMeleeHit(unit, damage,
  crit)` in `pcall`, returns `nil` when the core refused the swing.
- `on_hit`: for a main-hand, non-bash hit on such a server, `queued_strike` is not run (the core
  runs it), the swing lands via `deliver_native`, and `reward_rage` is given only
  `dealt - native_dealt` (the core granted the native part). A refused native swing falls back to
  the existing `deliver(..., procs=false, ...)` raw path. Off hand and shield bash are unchanged
  (strike spell 857603 / raw + `reward_rage`). A server without the method keeps today's path
  byte for byte.
- Wand (`land_shot`): with `ALE_RUSTWRATH_S01 == 1` and a spell id from `Item:GetSpellId(0)`
  (item_template `spellid_1`, ItemMethods.h:393), the bolt calls
  `DealDamage(unit, damage, false, school, spell)`; otherwise, and when there is no spell id, it
  keeps `DealDamage(unit, damage, false, school)`. The wand's damage school is still the local
  `wand_school` (the fixed branch reads the same `dmg_type1` value from the wand itself).

## Deviations from the batch note, and why

1. **`sScriptMgr->ModifyMeleeDamage` on the swing (step 5).** The note's list does not have it,
   but the stock swing raises ALE event 69 right there (Unit.cpp:1954). Without it a native Souls
   swing would raise only event 66; alchemy's event-69 swing effects and the combat hub (which
   modify damage through 69/70, `integrations/ale/rustwrath_combat_hub.lua:324`) would stop
   seeing main-hand Souls damage, because the strike-spell route (event 70, spell 857602) is no
   longer used. With it the hub classifies the hit as melee from event 69 (`souls_swing` is
   false; event 70 does not fire for a native swing).
2. **`AtTargetAttacked` / aura interrupts before the queued strike**, matching Unit.cpp:2960-2961
   rather than the note's listing them in the tail.
3. **No LOS test** (note: the caller judged reach; a refused swing falls back to raw damage, which
   ignores LOS anyway). **No melee redirect, sitting-victim crit or sparring flag** — outside the
   ticket.
4. **`ALE_RUSTWRATH_S01`** is a number global (1) set in `RegisterFunctions` (LuaFunctions.cpp),
   i.e. when the Lua state is created and before scripts load.

## Not run

No compilation or server run. The lupa test passes under both the runner's default runtime
(Lua 5.5) and `lupa.lua52` (ALE's Lua 5.2):

    python integrations/ale/audit/run_lua_test.py integrations/ale/audit/souls_shot_test.lua integrations/ale/rustwrath_souls.lua
    souls off hand: all ok	100	40
    souls shot: all ok

It also needed one pre-existing fix to run on 5.2: the test read the script source with
`io.open(...):read("a")` (Lua 5.3+), now `read("*a")` (both).

It covers: the main-hand hit using `SoulsMeleeHit` (no strike-spell cast, no script queued
strike, no script rage), the off hand staying on 857603 with script rage, the script's crit being
doubled and told to the core, a refused native swing landing raw with script rage, and the wand
asking for spell 5019 on `ALE_RUSTWRATH_S01 == 1` / keeping the school-only form otherwise or
without a spell id.

## Open questions / risks for the coordinator

- **Queued strike + cleave.** `on_hit` calls `SoulsMeleeHit` once per cleave target. On the first
  call the core either casts the strike (replacing the swing) or falls back to a plain swing; the
  remaining cleave targets then take plain swings. A queued Heroic Strike therefore no longer
  rides the ER swing across its targets: its own damage is stock (through armour), not the
  script's ER number. That is the design's "strike replaces the swing", but it changes the old
  `queued_strike_replaces_swing` behaviour; confirm it is intended.
- **Event 70 → 69 for main-hand swings.** Listeners that keyed on spell 857602/857603 (event 70,
  `souls_swing`) no longer see main-hand swings; they see event 69 instead (class melee,
  `souls_swing` false). Some hub/enchant listeners may want a look.
- **Off hand is still the strike spell.** The method is main-hand only by design, so off-hand
  rage and procs still come from 857603 + `reward_rage`. A later `SoulsMeleeHit` with an off-hand
  mode would replace it.
- **Wand spell id.** `Item:GetSpellId(0)` is `item_template.spellid_1`; it must resolve in
  `sSpellMgr` (stock wands use Shoot 5019). If a custom wand's row is missing, the fixed
  `DealDamage` returns without damage and the Lua does not know; only a custom wand would hit
  this.
- `docs/architecture/souls-strike-delivery-and-damage-hub.md` says the wand's sixth argument "is
  left out" because the branch deals 0; that becomes stale for this build. Its owner may want the
  paragraph updated when the batch deploys.
- `SoulsMeleeHit` refuses a swing while the attacker is casting or stunned
  (`UNIT_STATE_CANNOT_AUTOATTACK`); the Lua then falls back to raw damage, so a Souls hit during a
  cast still lands as before, without procs or rage.

## How to check after deploy (owner present)

1. Warrior, Crusader on the main hand, Souls mode on, hit a training dummy: rage rises once per
   swing, Crusader procs, the weapon skill line rises, and the `[souls] hit` trace shows one
   number per swing.
2. Queue Heroic Strike and swing: the strike fires instead of the plain hit (core cast, its own
   damage), rage is spent; with too little rage the plain swing lands.
3. Off hand with a dual wield: its hits still land through 857603 and still earn the script's
   rage.
4. Wand Souls shot at a dummy: the bolt strikes in the wand's school and procs what a stock Shoot
   procs (server log line `wand bolt ... Shoot 5019`).
5. A stunned/casting player's hit: it still lands (raw fallback), with no rage gain from the core.
