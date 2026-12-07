# Souls strike delivery, the damage hub and the T6/T7 enchant batches

**Status** — 2026-12-05. Part 1 is live. Part 2 (the combat hub) is live: it owns direct damage
dealt and taken (player and creature attackers), landed hits, heal modifiers and effective heals;
see "The hub as built". Part 3 is live in all four batches: see "Batch 1 as built", "Batch 2 as
built" and "Batches 3 and 4 as built". #20 Last Horizon stays parked. Owner decisions in this document are quoted from the 2026-12-05 review
of the T6/T7 enchant draft
([`rustwrath-enchant-catalog.md`](rustwrath-enchant-catalog.md), Codex, 2026-12-04).

## Why

The owner's review of the T6/T7 draft raised four points:

1. "we need to fix it, its ruining ER combat also, so its p0 issue" — Souls (ER mode) swings
   never triggered an on-hit effect.
2. "fix it somehow. Come up with a solution" — several scripts rewrite the same damage, so the
   result depends on load order.
3. The T6/T7 power jump is accepted: "its ok".
4. "split in manageble batches, like 3 or 4".

The owner also widened every RustWrath id band at least five times ("for all types"); see
[the rw_native contract](../../integrations/native/rw_native/CONTRACT.md#id-ranges).

## 1. Strike delivery (P0, live)

### The defect

`rustwrath_souls.lua` landed every swing with `player:DealDamage(unit, damage, true)`. In ALE that
call with no school is `Unit::DealDamage` plus a white-hit packet (mod-ale `UnitMethods.h`
`DealDamage`). It skips everything the core does around a hit, so in ER mode:

- weapon enchants and poisons never fired (Crusader, Berserking, Mongoose, Executioner): the core
  calls `Player::CastItemCombatSpell` only from a real melee hit (`Unit.cpp`, `DealMeleeDamage`)
  or a melee/ranged-class spell hit (`Spell.cpp`, after `ProcSkillsAndAuras`);
- talent and aura procs never fired (Deep Wounds, Flurry, Windfury, seals, Omen of Clarity);
- alchemy's melee effects never fired: seven wave files hook `PLAYER_EVENT_ON_MODIFY_MELEE_DAMAGE`
  (69), which the core raises only inside `Unit::CalculateMeleeDamage`, the auto-attack.

### The fix

A swing now lands as **Souls Strike, spell 857602**: a melee-class (`DefenseType` 2) physical
`SCHOOL_DAMAGE` spell carrying the damage `on_hit` computed (`CastCustomSpell` base points). Its
hit runs the core's spell-hit path, which fires aura procs and item enchant procs the way Heroic
Strike does.

The row keeps the number as `on_hit` computed it, but for a critical strike: since 2026-12-06
(owner) the row no longer carries CANT_CRIT.

Who rolls the crit depends on how the spell came to be loaded. The core computes a spell's
"can crit" mark once, at startup (`ObjectMgr::InitializeSpellInfoPrecomputedData`), and a spell
`rw_native` loads into a running server never gets it, so `SpellDoneCritChance` answers 0 for
it: the new rows did not crit at all the day they were made. So:

- **Until the next server start**, the script rolls the crit itself
  (`strike_spell.roll_crit`: the hand's own crit chance, `PLAYER_CRIT_PERCENTAGE` or
  `PLAYER_OFFHAND_CRIT_PERCENTAGE`) and doubles the damage it casts. Such a crit is not marked
  on the wire: its number floats as a plain hit and on-crit procs do not fire. The swing's rage
  counts it as a crit.
- **After a server start**, the rows are loaded from `spell_dbc` with every other spell, the
  mark is set, and the core rolls the wielder's melee crit, doubles the number and marks it.
  The script sees that and rolls nothing (`strike_spell.core_crits`: ALE cannot read the crit
  mark, but it can read `IsStackableWithRanks`, which the same startup pass sets and which is
  true for these rows). `on_hit`'s trace and the swing's rage then use the number before the
  crit.

| Need | How |
|---|---|
| ER already decided the hit | `AttributesEx3` ALWAYS_HIT, `Attributes` NO_ACTIVE_DEFENSE (no miss, dodge, parry, block) |
| ER already applied armour (`defended`) | `spell_custom_attr` ATTR0_CU_IGNORE_ARMOR (0x8000) |
| No % bonus applied twice | `AttributesEx6` IGNORE_CASTER_DAMAGE_MODIFIERS |
| The client judged reach and facing | `RangeIndex` 13, `AttributesEx2` IGNORE_LINE_OF_SIGHT, `FacingCasterFlags` 0 |
| Talent procs, not only enchants | cast **non-triggered**: a triggered cast marks its procs `PROC_EX_INTERNAL_TRIGGERED`, which most talent procs refuse |
| A swing never loses its damage | if the player is casting, the spell is not loaded, or the cast does not land, `DealDamage` as before |
| No double procs | a swing a queued strike (Heroic Strike, Cleave) rode keeps the raw path: the strike's own cast already procced |

Victim-side effects now apply to swings as they do to any melee hit: absorbs, damage-taken
modifiers (Shield Wall, Blessing of Sanctuary) and `PLAYER_EVENT_ON_MODIFY_SPELL_DAMAGE_TAKEN` (70)
handlers.

The client's sounds (owner, 2026-12-07: "ER strikes produce no hit sound effects", "And no swing
sound also"). A white hit played the weapon's impact sound, the wound vocal and the blood
through its melee impact; a strike spell plays none of them. The combat log notes each
857602/857603 damage line (`souls::server::strike_landing`), and the Souls combat pass fires
the same melee impact for it (`strike_impacts`): the weapon's hit sound on the victim's
material, a crit's heavier one, the wound vocal, blood and the melee flinch. The swing whoosh
(`$CSS`) needed the swing packet's record, which a Souls swing never has: a Souls body
(`SwingMute`, copied to the live store as `souls.swing_bodies`) now whooshes every swing as a
connecting one, by its main-hand weapon's weight. Not yet heard in game: the whoosh needs the
kit clip to carry the `$CSS` key, as the stock attack clips do.

The row is cloned from the seeded shell 856500 on the first load, the custom-attribute row is
added, and `rw_native_apply("spell_dbc", 857602)` loads it live; the server log says
`[souls] strike spell 857602: loaded live; swings proc`. 857603 is the off-hand strike, the same
row with `AttributesEx3` REQUIRES_OFF_HAND_WEAPON (the core's attack type becomes the off hand):
a dual wielder's `HIT ... off` (the left-hand chain, every other paired hit) lands through it with
the off hand's roll, cleave and rage, and the hub gives it hand "off". Souls owns 857600-857609.

857606 is **Souls Shot**, the ranged stance's shot (`SHOT <target> <draw> <head> [aimed]`,
`on_shot`): the same row as a ranged-class hit (`DefenseType` 3), instant. The script does not
cast it at the release: it checks line of sight then, holds the hit for the arrow's flight (the
distance at 90 yd/s plus 120 ms for the release) and casts it when the arrow would arrive
(`land_shot`), so the draw, the release and the flight neither break hiding nor start the fight;
the hit that lands does both, and takes the sneak multiplier only if the player is still hidden
then. A target that died or left meanwhile, or scenery in the way, is a miss that changes
nothing. A shot not aimed reaches 40 yd, an aimed one 200. The client flies the arrow itself and
names its speed in `SHOT`'s fifth field (an arrow, a bolt, a bullet and a thrown weapon each have
their own; 90 yd/s when it names none, held inside 20 to 600) and, in the sixth, how long after
the release its fire clip lets the arrow go (the clip's release key at the weapon's attack speed;
120 ms when it names none, no more than 1500), so the hit lands as the arrow shown arrives.
A manually aimed shot is unguided and has no target at the release: `LOOSE <draw> <id>` counts it
against the weapon's pace and keeps it (`on_loose`), and `ARROW <target> <head> <id>` lands that
shot on the unit the client's flight struck (`on_arrow`, the same `land_shot`). The id is the
client's token for the flight: before 2026-12-07 an arrow took the oldest shot kept, which after
a miss was the missed arrow's, at that one's draw. An arrow whose `LOOSE` was refused lands
nothing. A message with no id falls back to the oldest. The dead loose and land nothing.
A loosed shot lands once at most, within nine seconds, on a living unit within 200 yd; the
client resolved the scenery, as it judges a swing's hit.
A wand (weapon subclass 19) is shot through the same three messages since 2026-12-06. Its hit is
not the shot spell: `land_shot` rolls the wand's own damage (the ranged damage fields, no draw
scaling; the headshot, the sneak attack and the script's ranged crit as for an arrow) and deals
it in the wand's school with `DealDamage(unit, damage, false, school)`, which takes the
target's resistance and absorbs from it and shows as a hit of that school. The school is
`item_template.dmg_type1` (`wand_school`, read once an entry; arcane when it cannot be read).
`DealDamage`'s sixth argument, a spell id, is left out: mod-ale's branch for it never fills the
damage in and deals 0.
857604 (50 yd/s) and 857605 (90 yd/s, cast at the release) were its earlier rows and are retired.
Its damage is the ranged roll (`UNIT_FIELD_MINRANGEDDAMAGE`/`MAX`, with ammunition and attack
power in), scaled by the draw's progress through `draw_multiplier` (0.7 at no draw, exactly 1 at
0.8 of a draw, 1.7 at a full draw, each stretch along its own power; no fuller than the time
since the last shot allows), by 1.5 for a headshot the client reports and by the sneak
multiplier from hiding, through the target's armour. A new shot is taken 0.35 of the weapon's
attack time after the last. The attack time fields are floats on the server
(`Unit::SetAttackTime`); only the wire carries integers. It exists because the stock Shoot and Auto Shot stop when the shooter moves. The
bridge does not style its row as a ranged spell for the client (857605's was): that would play
the bow's cast clips on the shooter when the arrow lands. The server's row does not carry the
ranged attribute, which would ask for ammunition. The combat hub does not know it as a Souls swing: enchant procs keyed on the
swing do not fire from a shot.

A loaded spell cannot be loaded again with a changed row (`rw_native_apply` answers "spell
replays are not supported"), so a change to the strike rows takes the next pair of ids.
857600/857601 were the first pair (they could not crit) and are retired; their rows stay in
`spell_dbc` unused.

ALE's SpellInfo has no id getter: the hub knows the ids it acts on (857602/857603 and the enchant
effect spells 860000-860099) by the SpellInfo's address (`tostring`), and every other spell is 0.
Its `on_hit` listeners run in the confirming event (72, creature 7) with that event's own unit
objects, because ALE invalidates an event's objects when the event returns.

### Still open after part 1

- Alchemy's event-69 swing effects still do not see ER swings: the strike is a spell, so the core
  raises 70, not 69. Part 2 fixes this.
- Alchemy's event-70 handlers now see ER swings. Any that are meant for magic only must check the
  spell's damage class; part 2 gives them that check in one place.
- Owner check in game: with Crusader on the weapon in ER mode, Crusader procs; as a warrior, Deep
  Wounds and Flurry proc; the combat log shows "Souls Strike" hits with the same numbers the
  `[souls] hit` trace prints.

## 2. The damage hub (live)

### The problem

ALE passes each handler's returned damage to the next one, in registration order
(mod-ale `PlayerHooks.cpp`, `ReplaceArgument`). Souls, about fifteen alchemy files and, next, the
enchants all register the same damage and heal events, so the final number depends on which file
loaded first, and a reload can reorder it.

### The design

A new `integrations/ale/rustwrath_combat_hub.lua` is the only file that registers the damage and
heal events (player 65, 66, 69, 70, 71, 72; all-creature 6, 7, 10, 11, 12). Other scripts register
modifiers with it:

```lua
RW_COMBAT.modify("damage", { stage = "percent_bonus", priority = 20, owner = "enchants",
    fn = function(ctx) return ctx.amount * 1.10 end })
```

Each event becomes one context (`attacker`, `victim`, `amount`, `school`, `class` melee/ranged/
magic/periodic, `spell`, `souls_swing`, `hand`) that runs through fixed stages:

1. `base` — set the starting number (Souls)
2. `flat` — add or subtract a fixed amount
3. `percent_bonus` — multiply up
4. `percent_penalty` — multiply down
5. `caps` — clamp, floors, absorbs owned by scripts
6. `after` — no change to the number: procs, marks, counters, reactions

Within a stage, modifiers run by `priority`, then `owner`, never by load order. Percent stages
multiply, so their order inside the stage does not change the result.

`souls_swing` is true when the spell is 857602/857603. For those, the hub also runs the
handlers registered for the "melee swing" event (69), which brings alchemy's swing effects back in
ER mode. Handlers that only want magic test `ctx.class == "magic"`.

A file reloading replaces its own modifiers by `owner`; the hub keeps no other script's state.

### Migration

The hub lands with a compatibility shim: until a file moves to `RW_COMBAT.modify`, its own
`RegisterPlayerEvent` calls keep working, and the hub runs last (`caps`, `after`). Files move one
at a time: Souls first (part 1's riposte multiplier in `on_damage_dealt`), then the alchemy wave
files that hook 69 and 70, then the enchants. Alchemy and the enchant files belong to other
sessions; each move is that owner's change.

### The hub as built (2026-12-05, live)

`integrations/ale/rustwrath_combat_hub.lua`, global `RW_COMBAT`. It differs from the design above
in what it owns so far, not in shape:

- **Owned:** direct damage calculation through `RW_COMBAT.modify` stages `base`, `flat`,
  `percent_bonus`, `percent_penalty`, `caps`, and landed hits through `RW_COMBAT.on_hit` (the
  `after` stage). Each entry has a side: `dealt` (the attacker is the player) or `taken` (the
  victim is the player). Player attackers: 69 and 70, confirmed by 72 (`Unit::DealDamage`, same
  call stack, within 5 ms, same victim, damage above 0). Creature attackers hitting players:
  ALL_CREATURE 10 and 11, confirmed by ALL_CREATURE 7 (`OnDamage`, also inside `DealDamage`),
  because ALE never dispatches ALL_CREATURE 13: its `DealDamage` hook calls only the per-entry
  creature event. A player hitting a player runs both sides on one context.
- **Heals:** `RW_COMBAT.modify_heal` on 71 and `RW_COMBAT.on_heal` on 65. The core calls the
  heal-received hook with healer and target swapped (`HealBySpell` passes `this`, the caster, as
  the target), so ALE's 71 gives the receiver as its player and the caster as its target. 71
  records the spell for the receiver; 65 (effective gain, healer first) confirms it. `direct` is
  true for a spell with a heal effect and no heal-over-time aura, so a hybrid like Regrowth counts
  as neither.
- **Class `enchant`:** the enchants' own spells (860000-860099). Enchant scripts ignore them on
  both sides, so an enchant never triggers or boosts another (no loop between two players'
  Mirrors).
- **Not yet:** damage over time, and the event-69 replay for Souls swings. Souls and alchemy keep
  their own handlers; alchemy also keeps its own damage and heal chain on 66/65 (`E.on_damage`,
  `E.on_heal` in `rustwrath_alchemy_effects.lua`). The hub's handlers are one link of ALE's chain,
  in load order, until those move.
- **Hand:** a Souls swing is 857602 main / 857603 off; a physical, non-ranged spell is a melee
  weapon hit with the main hand, or the off hand when it has `REQUIRES_OFFHAND_WEAPON`; a white
  swing is the main hand unless an off-hand weapon is worn. ALE's event 69 does not say which
  hand swung, so a dual wielder's white swings have no hand.
- **Cost:** a modifier or listener can give a `gate(player)`; the hub skips building a context
  for a player no gate admits (every playerbot hit passes through these events).
- `RW_COMBAT.defer(ctx, fn, on)` runs actions in the next update of the attacker or (`on =
  "victim"`) the victim, out of `DealDamage`.

## 3. T6/T7 enchants in four batches (live)

The tier caps rise from 5 to 7 in the loot roller (`rustwrath_random_enchants.lua`) and the
Enchant Bottle (`rustwrath_enchant_bottle.lua`), and both read the custom enchant rows
(`spellitemenchantment_dbc` 100600-102999) as well as the stock DBC. Catalog numbers are the
draft's.

| Batch | Families | Needs |
|---|---|---|
| 1 — Stat tiers | #21 Titan's Measure, #22 Quickening, #23 Keen Covenant, #24 Keeper's Balance; the tier caps; the family map | nothing: stock stat effects, no hooks |
| 2 — Weapon procs | #1 Seam Breaker, #2 Cinder Debt, #3 First Light, #9 Red Ledger, #10 Spirit Thread, #14 Predator's Shift | part 1 (live) and the hub; the hand comes from the strike spell |
| 3 — Conditional armour | #4 Giant's Last Breath, #5 Crownbreaker, #6 Widow's Pursuit, #7 Oath of Ash, #8 Heavy Crown, #11 Iron Memory, #13 Unbound Form | the hub |
| 4 — Defensive and paired | #12 Kindled Mercy, #15 Scabbard's Promise, #16 Mirror of the Storm, #17 Winter's Reprieve, #18 Blade of the Paired Oath, #19 Oathbound Mantle | the hub |

#20 Last Horizon stays parked: no hook is known to catch every lethal hit before health changes.

Values are the draft's, accepted by the owner. Enchant ids come from 100600-102999 and effect
spells from 860000-899999, allocated per batch after checking the DB and the live stores.

### Batch 1 as built (2026-12-05, live)

`integrations/ale/rustwrath_enchant_tiers.lua` inserts enchants 100610-100617, loads them with
`rw_native_apply_range` and adds them to the pool (T6: 100610, 100612, 100614, 100616; T7: the odd
ids). Server log on the first load: `T6/T7 stat enchants 100610-100617: 8 rows inserted, 8 loaded
live, 8 added to the pool`.

- The loot roller and the bottle cap at T7. Both read `spellitemenchantment_dbc` on top of the DBC
  file; the roller looks up a custom row added after it loaded, and the bottle exposes
  `RUSTWRATH_ENCHANT_BOTTLE_RELOAD()` for scripts that add rows. Bottle values: T6 32, T7 64.
- Empower is offered only when the pool holds the same stat one tier up. The stock T5 strength
  and haste rows climb into #21 and #22; the pool has no crit+haste or defense+stamina enchant
  below T6, so #23 and #24 start at T6.
- Required levels (agent's call, not in the draft): T6 60, T7 70.
- Names fit the bottle window's 40-character cut: "Keen Covenant: +32 Crit and Haste",
  "Keeper's Balance: +32 Defense, Stamina".
- Client (`EnchantBottle.xml`, needs a client rebuild): T6 and T7 colours, Gamble up to T7.
- Owner check in game: a T6/T7 roll on an epic, the tooltip text from the bridge's login rows, and
  Empower from a stock +34 Haste enchant.

### Batch 2 as built (2026-12-05, live)

`integrations/ale/rustwrath_enchant_procs.lua`: enchants 100620-100631 (T6 even, T7 odd; WEAPON
pool; levels 60/70) and effect spells 860000-860004 (Seam Breaker, Cinder Debt, First Light, Red
Ledger: cloned from 856500 enemy direct damage; Predator's Shift: from 857000 ally direct heal).
Server log on the first load: `T6/T7 weapon procs live: spells 860000-860004 (5 created),
enchants 100620-100631 (12 created), 12 added to the pool`.

- Values and rules are the catalog's (#1, #2, #3, #9, #10, #14). A hit is a landed melee weapon
  hit from the hand whose weapon carries the enchant; two copies count once at the highest tier;
  state resets on death, logout and a weapon or enchant change (checked every 3 s and on equip).
- The effect spells are magic-class, `ALWAYS_HIT`, `CANT_CRIT` and
  `IGNORE_CASTER_DAMAGE_MODIFIERS`, so the numbers stay flat and they never count as weapon hits.
  They are cast from the attacker's next update, never inside `DealDamage`.
- The enchant rows carry no effect (the core applies nothing); the bottle knows a script enchant
  by its name up to the colon, so Empower stays within one family. None has a T5 precursor:
  Empower goes T6 to T7.
- Not attributed, so not triggering: a dual wielder's white swings (see the hub's hand rule).
  Souls (ER) swings, single-weapon white swings and weapon spells trigger.
- First Light reads the target's health before the hit; "first hit" is approximated by the 95%
  test and the 20 s wearer cooldown.
- Verified: a lupa mock run of each family's rule (chance and cooldown, hand attribution, health
  costs, the 95% test, the fifth-hit count and its gap reset, Spirit Thread's 1000/1030/.../1150
  sequence and expiry, Predator's Shift's count, leech and cap, the highest-tier rule). Owner check
  in game: each proc on a target dummy in ER mode, the names in the combat log, and that a
  dual-wield white swing does not proc.

### Batches 3 and 4 as built (2026-12-05, live)

`integrations/ale/rustwrath_enchant_armor.lua`: enchants 100632-100657 (T6 even, T7 odd; levels
60/70; ARMOR pool, Widow's Pursuit ANY, the Paired Oath Blade WEAPON) and effect spells
860005-860019. The spell and enchant row code both scripts use is now
`integrations/ale/rustwrath_enchant_rows.lua` (global `RW_ENCHANT_ROWS`). Server log on the first
load: `T6/T7 armour and paired enchants live: spells 860005-860019 (15 created), enchants
100632-100657 (26 created), 26 added to the pool`.

| Spell | Shape (cloned from) |
|---|---|
| 860005 Iron Memory | physical direct damage (856500) |
| 860006 Kindled Mercy, 860007 Scabbard's Promise, 860010 Paired Oath | direct heal (857000) |
| 860008 Mirror of the Storm, 860009 Paired Oath | holy direct damage (856500) |
| 860011 Widow's Pursuit | self speed, aura 31 (853000) |
| 860012 Heavy Crown | self slow, aura 33, can't be cancelled (853000) |
| 860013 Winter's Reprieve | enemy slow, aura 33 (855000) |
| 860014 Oathbound Mantle | self armor, aura 22 (854000) |
| 860015 Paired Oath Mark | enemy dummy aura (855000) |
| 860016 Iron Memory (5 stacks), 860017 Unbound Form, 860018 Unbound Recoil, 860019 Crownbreaker | self dummy auras that show the state (853000) |

- Values and rules are the catalog's (#4-#8, #11-#13, #15-#19). Armour families count on any
  equipped item (all 19 slots, scanned every 3 s and on equip); two copies count once, at the
  highest tier; state resets on death, logout and an enchant change.
- The percent bonuses to damage dealt (Giant's Last Breath, Crownbreaker, Oath of Ash, Heavy
  Crown, Unbound Form) add into one bonus; Oath of Ash and the Unbound recoil add into one
  damage-taken penalty. Spirit Thread (batch 2) multiplies on top.
- "Below N%" for the defensive families is health after the hit: the hit must leave the wearer
  alive and under the line (Unbound Form, Scabbard's Promise, Winter's Reprieve). Giant's Last
  Breath reads health at the moment of each hit or heal.
- Timed auras take their duration from the script (shells are "until removed"), with a removal
  timer as the backstop, the alchemy way. Slows are negative amounts (aura 33 counts only its most
  negative amount). An attacker immune to the slow gets nothing.
- A once-a-second world timer keeps Heavy Crown's slow on the wearer (off when the item comes off)
  and counts Crownbreaker's foes: unfriendly living units within 10 yd in combat, creatures with
  the wearer on their threat list, players while both are in combat.
- Widow's Pursuit: a creature kill counts when the creature is above the killer's grey level and
  is not a critter or totem (the level rule; `CREATURE_FLAG_EXTRA_NO_XP` is not checked); any
  player kill counts.
- Paired Oath: a mark from a hit of the weapon that carries the blade (the hub's hand rule); any
  later direct hit of the wearer on that target spends it, never the hit that marked.
- Verified: a lupa mock run of each family (bonuses and penalties, the heal cut, Crownbreaker's
  count and its threat test, Widow's kill rules, Heavy Crown on and off, Iron Memory's stacks, spend,
  cap and expiry, Kindled Mercy's fifth heal and its 12 s window without HoTs or self heals, Unbound
  Form's form, recoil and cooldown, Scabbard's heal and the killing-hit case, Mirror's return,
  cap, chance and the enchant-spell exclusion, Winter's slow and immunity, the Paired Oath mark,
  spend, expiry and the mantle heal, the Mantle's armor and cooldown, the reset on death) and
  batch 2's run again through the extended hub. Owner check in game: a few of them on a target
  dummy and against mobs: the aura icons, Iron Memory's stack count, Winter's slow on a mob, and
  Kindled Mercy in a group.

## Ownership

- Souls (`rustwrath_souls.lua`): part 1. Another session is adding projectile defence in the same
  file and in `rustwrath_souls_bolts.lua`; coordinate before editing.
- Alchemy files: the alchemy session.
- Enchant files (`rustwrath_enchant_bottle.lua`, `rustwrath_rating_enchants.lua`,
  `rustwrath_random_enchants.lua`): the enchant session.
