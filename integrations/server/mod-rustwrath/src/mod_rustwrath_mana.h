#ifndef MOD_RUSTWRATH_MANA_H
#define MOD_RUSTWRATH_MANA_H

// Mana for every class (docs/superpowers/specs/2026-12-09-mana-for-all-classes-design.md).
// A character whose class has no base mana (warrior, rogue, death knight; a multiclass character
// who owns a caster class has base mana and is left alone) gets:
// - a pool: RustWrath.Mana.BasePct % of a mage's base mana at its level, plus Intellect at the
//   caster rate (Player::GetManaBonusFromIntellect), on top of +mana gear, which the core already
//   applies to every class (OnPlayerAfterUpdateMaxPower);
// - mana as an active power type, so drinks, mana potions, mana drain and the level-up refill
//   treat it like a caster's (OnPlayerHasActivePowerType);
// - regeneration: Spirit at the mage rate (the class's own gtRegenMPPerSpt row is all zero) times
//   RustWrath.Mana.CombatSpiritPct %, always, plus RustWrath.Mana.OutOfCombatPctPerSec % of max
//   mana per second out of combat (OnPlayerUpdate, once a second). mp5 gear regenerates through
//   the core as before.
// `.reload config` re-reads the tuning and recomputes every online player's pool.
// Lua spends it as power type 0: GetPower(0), GetMaxPower(0), ModifyPower(-cost, 0).
void AddRustWrathManaScripts();

#endif
