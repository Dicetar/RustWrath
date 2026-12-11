# T6/T7 enchant redesign

**Status:** 2026-12-11. Batch 5 (the Souls enchants) is live. Rebalancing the older batches is
still open.

## Owner's words

- "99% of t6 and t7 is ass crap"
- After a proposal of about 8 build-defining enchants: "8 is ass little, make at least 20% of lower
  tier ones"

## Audit (2026-12-11)

- **Loading:** all three scripts loaded live (Server.log). None of them logs a proc, so the log
  cannot show whether a proc fired. Eight player items carry a T6/T7 enchant.
- **Flat procs are noise.** Seam Breaker T6 (8% for 450) averages 36 damage a swing, about 1% of a
  level-80 Souls swing. Cinder Debt and Red Ledger are no better, and they cost health as well.
- **Stat rows are T5 plus a little.** T5 already gives about +25 Strength; +48 and +72 are worth
  about 1% at level 80 and change nothing about how you play.
- **Five armour families are one enchant.** Giant's Last Breath, Crownbreaker, Oath of Ash, Heavy
  Crown and Unbound Form are each "+8-20% damage", with a different condition or drawback.
- **The defensive procs are too small to notice.** Scabbard's Promise, Winter's Reprieve, Mirror of
  the Storm and Oathbound Mantle.

## Size

The pool for T1-T5 has 750 rows (`item_enchantment_random_tiers`): 62, 168, 197, 200 and 123, an
average of 150 per tier. "At least 20% of lower tier ones" is read per tier: at least 30 enchants
in each of T6 and T7.

After this change, each of T6 and T7 offers 33 families:

- 13 new Souls families (batch 5);
- 18 scripted families from batches 2-4;
- Keen Covenant and Keeper's Balance.

Titan's Measure and Quickening, which are single-stat bumps, are retired from the pool. Items that
already carry them keep them. The T6/T7 pool now holds 88 rows, counting the early rows.

## Batch 5: Souls combat

The families are in `integrations/ale/rustwrath_enchant_souls.lua`:

- enchants 100800-100825;
- effect spells 860020-860023.

They work through hooks added to `rustwrath_souls.lua`:

| Hook | What it does |
|---|---|
| `RUSTWRATH_SOULS.on("defend" \| "break" \| "riposte", owner, fn)` | an enchant listens for these Souls events |
| `add_bonus` / `bonus` | stance damage and riposte damage in percent |
| `is_broken` | whether a creature's stance is broken now |
| `mod_of` | a unit's live modifier of a name |

Damage is never a flat number. Live Souls swings land for 40,000-80,000, so a flat 1,600 is noise
again. Shatterpoint, Perfect Read and Counterweight each deal a share of the wearer's own last
Souls swing instead.

The always-on families refresh Souls' client modifiers (regen, guard, poise) every 2 s while worn.
They never replace a stronger modifier, such as an alchemy brew.

## Open

- Batches 2-4: the flat proc numbers should rise about 3x, and the five "+% damage" armour families
  should be merged or reshaped. Changing a name means updating the stored enchant row as well
  (`ensure_enchants` only inserts missing rows).
- Owner check in game:
  - Breaker's Due breaks stances sooner.
  - A perfect parry with Perfect Read hits back.
  - Featherstep shows on the stamina regen.
