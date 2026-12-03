# Experimental alchemy: merged effect catalog

One curated list built from the six research files in `alchemy-effects/` (prose-folklore, comics, manga-anime, novels, games, tabletop-modifiers). It feeds the brew design: a FORM (potion, thrown flask, smoke, trap, weapon oil, salve, long elixir) plus REAGENTS carrying up to three essences each, plus CATALYSTS whose modifiers act on every active effect. Effects are states on a unit or small area with tiers T1..T5 and often a Ward form; alchemy skill caps active effects at 3/4/5, largest amounts first. Everything here is paraphrased in our own words; the "Sources" column only says which research row an entry came from.

## 1. Summary

**Before.** 943 effect rows (prose-folklore 146, comics 146, manga-anime 207, novels 152, games 211, tabletop 81), 70 modifier and catalyst rows (tabletop part 2), and 31 bullets of mixing-system ideas (novels 16, games 15).

**After.**

| What | Count |
|---|---|
| Effects kept (section 3) | **690** |
| Source rows merged into another entry | 212 (902 source rows are referenced in the Sources column) |
| Source rows dropped as stock or near-stock effects | 40 (plus 1 moved to section 5 as a catalyst) |
| ★ picks | 60 |
| Seed-hidden unique candidates (section 4) | 41 |
| Modifiers and catalysts (section 5) | 86 (all 70 tabletop rows + 16 modifier-like rows from other files) |
| Mixing-rule ideas (section 6) | 25 (from 31 bullets) |
| Final essences (section 2) | 18 (the 10 elements + 8 new) |

Every one of the 943 source rows is either named in a Sources cell or in the dropped list below; a script check confirmed no row was lost and no row is used twice.

**How rows were grouped.** Each effect sits in exactly one section, chosen by its play role, meaning what it does in a fight or in the world, not by its source or element. Rows were merged when the core rule was the same even if the flavour differed (for example the four "walk out one edge, come back at the other" zones became Wraparound Border, C3). Rows were kept apart when the trigger or the counterplay differs, even if the theme is close (Unavoidable Follower, Highway Hunter and Lingering Watcher are all pursuers, but you beat them by teleporting, by outrunning and by moving on respectively). When merging, the clearest name was kept and the best details of each row were folded into one sentence; the other rows' ward forms were reused where the kept row had none.

The brief's suggested sections were used, with two additions: **P. Magic, abilities and brews** (rules on the unit's own spells, cooldowns and carried brews) and **Q. Bargains and prices** (big power with a bill attached), because about 45 effects fitted nowhere else cleanly.

| Section | Kept |
|---|---|
| A. Damage, decay and wounds | 53 |
| B. Healing, life and death | 40 |
| C. Movement, space and position | 54 |
| D. Control and binding | 51 |
| E. Perception and senses (client) | 51 |
| F. Mind and social | 49 |
| G. Time and fate | 33 |
| H. Rules and conditions (if X then Y) | 46 |
| I. Transformation and body | 43 |
| J. Area and surface | 47 |
| K. Summons, doubles and companions | 53 |
| L. Economy, loot and crafting | 38 |
| M. Stealth, light and darkness | 31 |
| N. Defence, links and wards | 41 |
| O. Chaos and wild | 16 |
| P. Magic, abilities and brews | 28 |
| Q. Bargains and prices | 16 |
| **Total** | **690** |

**★ picks.** The 60 stars favour effects that are unique, fun to play against, and mostly doable with auras and ALE Lua. Effects that live or die on client work (Headology, Fuligin, Kamaitachi Wind, Moth-Wing Pattern, Screen Head) were left unstarred for that reason only; several of them appear as unique candidates in section 4.

**Dropped as stock or near-stock** (already in the game, or a plain stat/DoT/heal with no real twist): GA Woolgather, TT Fey Shape (plain polymorph); GA Ember Skin, GA Inferno Ring, GA Creep Trail, GA Black Flame (plain fire damage); GA Ambrosial Daze, GA Gloomcloak (plain confuse/fear mixes); GA Treeform; GA Unmaking (mass dispel); MA Washed and Hung (dispel plus root); MA Bubble Calm (drink-style regen); MA Gaze Blink (blink); MA Stance Strike, GA Fated Strike, TT Ghost Edge (guaranteed hit/crit, armor ignore); GA Full-Health Edge, TT Berserk Gland, GA Pile-On (plain conditional damage); GA Signature Charge; GA Blood Cup, GA Wound Mending, NO Bracelet Health (plain heals and max health); GA Moon Bite; GA Hummingbird Hands (attack speed); GA Rain Shield, GA Hollow Vessel, GA Bulwark Strike (plain shields); GA Self-Jolt; GA Fowl Fortune (xp/coin bonus); GA Sigil Ground (spell power zone); GA Tranquil Walk (area slow); GA Hollowing; GA Sure Grip; TT Death Mask (feign death); TT Mana Scar, TT Fragile Wards, TT Mind-Blade, TT Capillary Curse (plain stat or bleed changes); CO Burning Touch (thorns). GA Afterglow Toll was not dropped but moved to section 5 as the Aftermath Ash catalyst.

## 2. Essence themes

### What the files proposed

The six files proposed 24 new theme names on top of the ten elements. Counted over the "Element hints" column of all 943 rows (a row can name several), the raw tallies were: Time 43, Fate 24, Fortune 16, Luck 3, Sound 25, Water 24, Chaos 17, Whimsy 9, Fey 9, Space 16, Geometry 1, Knock 1, Void 15, Blood 14, Bond 4, Hunger 4, Soul 6, Law 13, Order 3, Balance 2, Paper 3, Metal 9, Tech 3, Moon 2, Stars 2, Mist 1, Smoke 1, Copy 1, Debt 1, Wealth 1, Stasis 1.

For comparison the ten elements: Mind 315, Shadow 182, Life 158, Earth 106, Light 87, Motion 85, Decay 80, Storm 62, Heat 56, Cold 26. Mind alone was named on a third of all rows, which shows the old list had no home for rules, luck, voice, position or linking, so all of it fell into "Mind". The new essences below take most of that load off.

### Synonyms merged

| Merged essence | Absorbs | Raw hint count after merging |
|---|---|---|
| Time | Time, Moon, Stars (as clock and calendar), Stasis, the echo half of Copy | 48 |
| Fate | Fate, Fortune, Luck, Debt, Wealth, Stars (as omen) | 45 |
| Chaos | Chaos, Whimsy, most of Fey (glamour, tricks, changelings), the random half of Copy | 26 (35 with Fey) |
| Blood | Blood, Bond, Hunger, Soul (as a tie between bodies) | 28 |
| Sound | Sound (voice, chat, emotes, song, bells, silence) | 25 |
| Law | Law, Order, Balance, Paper (as the written word) | 21 |
| Space | Space, Geometry, Knock (doors and locks), Paper (as paper-thin) | 18 |
| Void | Void (absence, negation, anti-magic, being unseen by the world) | 15 |

Not adopted as essences, and where they went: **Water** (24) splits into Cold (ice, drowning, wet), Life (flow, rain-kin) and Storm (rain); it is the strongest runner-up and could become a ninth new essence if surface combos (Drenched, Charged Puddle, Steam Veil) end up central. **Metal** (9) goes to Earth. **Tech** (3) goes to Storm (machines and signals). **Smoke** and **Mist** (2) go to Shadow plus Cold. **Soul** (6) splits between Shadow (spirits) and Blood (ties). **Fey** (9) splits between Chaos and Mind.

### Recommended final essence list: 18

The ten elements stay. Eight new ones are added, in order of how much they carry:

| Essence | Meaning (one line) | Raw source hints | Kept effects whose recipe uses it |
|---|---|---|---|
| Heat | Fire, fever, rage, burning ground and explosions. | 56 | 46 |
| Cold | Ice, stillness of the body, water, drowning and preserving. | 26 | 38 |
| Motion | Speed, momentum, facing, knockback and being moved. | 85 | 67 |
| Life | Growth, healing, bodies, beasts and plants. | 158 | 132 |
| Decay | Rot, poison, disease, rust and corpses. | 80 | 72 |
| Earth | Weight, stone, metal, ground, gravity and gear. | 106 | 98 |
| Light | Revealing, holy, glow, daylight and truth. | 87 | 85 |
| Mind | Thought, perception, memory, control and emotion. | 315 | 222 |
| Storm | Lightning, wind, weather, machines and sudden force. | 62 | 54 |
| Shadow | Darkness, spirits, the dead, fear and hiding. | 182 | 151 |
| **Time** | Delay, rewind, frozen timers, echoes, the day/night clock. | 48 | 109 |
| **Law** | Rules, vows, taboos, trials, contracts, seals and written words; "if X then Y". | 21 | 156 |
| **Chaos** | Randomness, mutation, inversion, fey whimsy and wild swaps. | 26 (+Fey) | 115 |
| **Blood** | Links between bodies: shared pools, sacrifice, hunger, feeding and kin. | 28 | 100 |
| **Fate** | Luck, rolls, omens, prophecy, wagers, debt and coin. | 45 | 90 |
| **Space** | Position, distance, portals, loops, swaps, doors and folds. | 18 | 78 |
| **Void** | Absence and negation: anti-magic, intangibility, erased names, things outside the world. | 15 | 74 |
| **Sound** | Voice, chat, emotes, song, rhythm, noise and silence. | 25 | 73 |

Notes for the recipe designer:

- **Law** is used far more in recipes (156) than the sources asked for (21). That is on purpose: a large share of the most interesting rows are rule effects that the source files tagged as "Mind". Law gives them their own identity and keeps Mind from swallowing everything.
- **Cold** and **Heat** are the thinnest essences in the catalog (38 and 46 recipes). The research favoured odd rules over elemental damage, which is fine, but if every essence should have a deep pool, lean water and surface effects onto Cold and add more Heat-flavoured rule effects.
- **Suggested opposite pairs** for a cancellation wheel (see mixing idea 2): Heat/Cold, Life/Decay, Light/Shadow, Law/Chaos, Time/Space, Motion/Earth. Mind, Storm, Blood, Fate, Void and Sound can stay unpaired, or pair as Mind/Blood, Storm/Void and Fate/Sound if every essence needs an opposite.

## 3. Effects (deduplicated)

How to read the tables:

- **#** is a stable id (section letter + number) so other notes can point at an entry.
- **★** marks the 60 strongest picks: unique, fun in play, and buildable mostly with auras and ALE Lua.
- **Feasible as** uses the source tags: `aura` (a stock or custom spell aura carries it), `lua` (ALE scripting: timers, hooks, helper creatures, teleports, phasing), `client` (the custom client must change screen, HUD, camera, input, chat or nameplates).
- **Essence recipe idea** uses only the final list from section 2. It names the 2-3 essences the designed recipe should lean on, largest first. It is a starting point, not a balance pass.
- **Sources** use file codes: PF = prose-folklore, CO = comics, MA = manga-anime, NO = novels, GA = games, TT = tabletop-modifiers, followed by the row name in that file.

### A. Damage, decay and wounds

Damage with a rule attached: where it lands, when it lands, what triggers it, or what it costs.

| # | Effect | State (one sentence) | Helpful/Harmful/Both | Ward form | Feasible as | Essence recipe idea | Sources |
|---|---|---|---|---|---|---|---|
| A1 | ★ Fizzing Blood | Moving, running, jumping or being knocked back tears at the unit; standing still lets the wounds settle. | Harmful | Sparkling Vigor: every yard you run heals a little | lua | Storm + Motion + Blood | PF Fizzing Blood; GA Barbed; NO Burning Fluff |
| A2 | Avern Tether | The poison stings only while the victim moves away from its poisoner; holding still or closing in stops it. | Harmful | Leash of Mercy: an ally you tether heals while moving toward you | lua | Decay + Space | PF Avern Tether |
| A3 | ★ Double Shadow | A second shadow creeps a step closer with every spell the unit casts and swallows it for heavy damage on the seventh. | Harmful | Shadow Bulwark: each cast adds an absorb layer, up to seven | lua, client | Shadow + Time | PF Double Shadow |
| A4 | Sepulchre Seed | A seed in the target grows with every heal it receives and, fully grown, bursts and roots everyone nearby. | Harmful | Hollow Soil: heals you receive also plant a small heal-over-time on a nearby ally | lua | Life + Decay + Earth | PF Sepulchre Seed |
| A5 | Ghul's Second Blow | One strike kills the target outright below a health threshold, but a second strike while it falls revives it at full health. | Both | — | lua | Shadow + Fate | PF Ghul's Second Blow |
| A6 | Mandrake Shriek | When the target dies or is torn free of a root, its scream stuns everyone in earshot, friend and foe. | Harmful | Wax Ears: immune to sound-based effects | lua | Sound + Life | PF Mandrake Shriek |
| A7 | Kamaitachi Wind | Damage to the target happens silently, with no numbers and no health-bar change, until the wind stops and it all shows at once. | Harmful | — | client, lua | Storm + Void | PF Kamaitachi Wind |
| A8 | Doom Mark | Damage on the target (or every hit the unit lands while it keeps watching it) piles up unseen and lands at once when the mark ends, the gaze breaks or a slow wears off. | Harmful | Parry Doom: every parry, dodge or block you make plants a doom mark on the attacker | lua | Shadow + Time | GA Doom Mark; GA Parry Doom; NO Grudge Gaze; MA Slow Beam |
| A9 | Jaghut Ice | The unit is frozen in preserving ice: its timers stop and incoming damage is banked until it thaws and takes it all at once. | Both | Slow Thaw: banked damage on you is released over 10 s | lua | Cold + Time | PF Jaghut Ice |
| A10 | ★ Compound Interest | Damage to the target is booked as a debt that grows every 10 s and is paid in one lump when the effect ends or the debt passes its health; each kill it makes pays some off. | Harmful | Payment Plan: see A11 | lua | Fate + Time + Blood | MA Compound Interest; GA Borrowed Time |
| A11 | Deferred Agony | Damage taken is not applied at once but recorded and paid back in a slow trickle after the effect ends, with no interest. | Both | — | lua | Time + Blood | GA Deferred Agony |
| A12 | Dismal Itch | Casts longer than about 1.5 s have a growing chance to be cut off as the unit stops to scratch, until it jumps into water. | Harmful | Calm Skin: your long casts cannot be interrupted | lua | Decay + Mind | PF Dismal Itch; TT Itch; CO Itching Powder |
| A13 | Unfinished Story | The next blow the unit lands that would kill something leaves it at 1 health instead. | Harmful | Last Page: your first killing blow cannot be denied by cheat-death effects | lua | Law + Fate | CO Unfinished Story |
| A14 | Pinned Butterflies | Each damage-over-time the brewer keeps on any unit in the area pins a butterfly that adds to the brewer's power. | Helpful | — | lua | Decay + Shadow | CO Pinned Butterflies |
| A15 | Rot Tithe | Part of every heal the unit receives is diverted into a slow crawling mold that spawns next to it. | Harmful | Green Favor: rot creatures and molds ignore you | lua | Decay + Life | CO Rot Tithe |
| A16 | Lodger Within | When the unit drops low, tentacles burst out of it and lash everything nearby, friend or foe. | Both | — | lua | Shadow + Blood | CO Lodger Within |
| A17 | Frog Rain | Whenever the unit is struck, a frog may hop out and leap at the nearest of its own allies to make it sick. | Harmful | Heron's Blessing: frogs and small vermin flee from you | lua | Decay + Chaos | CO Frog Rain |
| A18 | Vengeful Vermin | Each time the unit is hit, a rat or two spawns to bite the attacker. | Helpful | — | lua | Decay + Life | GA Vengeful Vermin |
| A19 | Galvanic Blood | A unit that is already bleeding is shocked each time it uses an ability. | Harmful | — | lua | Storm + Blood | CO Galvanic Blood |
| A20 | Volatile Sweat | While the unit sprints it drops beads of sweat that burst like small mines. | Helpful | — | lua | Heat + Motion | CO Volatile Sweat |
| A21 | ★ Downhill Rot | Mold spreads on the target whenever it moves to lower ground, dealing decay damage scaled to the height lost; climbing is safe. | Harmful | Downhill Bloom: descending heals you | lua | Decay + Earth + Motion | MA Downhill Rot |
| A22 | Curse of Ascent | Every bit of height the target gains hurts, from nausea up to bleeding; going down is free. | Harmful | Ascent Grace: climbing heals you | lua | Earth + Blood + Decay | MA Curse of Ascent |
| A23 | Countdown Bomb | A visible countdown ticks over the target and explodes at zero unless it is cleansed or defused by touching the brewer and saying the right word. | Harmful | Kind Clock: the countdown delivers a big heal at zero; or set off your own timed effects early | lua, client | Heat + Time | MA Countdown Bomb; TT Misery Clock |
| A24 | Third Nail | Three hits on the same target with the marked weapon call down a crushing blow, and each use costs the bearer some max health. | Both | — | lua | Shadow + Blood | MA Third Nail |
| A25 | Guilt Edge | The bearer's weapon grows stronger for every ally who died near it this fight, and turns fragile while none has. | Both | — | lua | Shadow + Blood | MA Guilt Edge |
| A26 | Imagined Cut | The bearer's attacks ignore armor against any creature type it has already killed during the effect. | Helpful | — | lua | Mind + Law | MA Imagined Cut |
| A27 | ★ Lethal Dose | Any single heal, buff or hit on the target above a set size is turned into poison. | Harmful | Tolerance: you are immune to the single strongest instance of anything you receive | lua | Decay + Law + Life | MA Lethal Dose |
| A28 | Volatile Touch | Anything the bearer touches is primed, and a second touch detonates it. | Helpful | — | lua | Heat + Storm | MA Volatile Touch |
| A29 | Mushroom Bloom | The target sprouts mushrooms, and if it dies while affected its body becomes a patch that spores nearby foes. | Harmful | — | lua | Life + Decay | MA Mushroom Bloom |
| A30 | No Mending | Damage the bearer deals cannot be healed until the bearer dies or the effect ends. | Helpful | Mendable: your wounds can always be healed, even through anti-heal | aura, lua | Decay + Law | MA No Mending |
| A31 | Mundane Bane | Spirits, ghosts and elementals take real damage from plain things: salt, water, thrown rocks. | Harmful | — | lua | Earth + Void | MA Mundane Bane |
| A32 | Inner Snow | The target is immune to cold, but warmth hurts it: fire and heal-over-time effects damage it. | Both | — | lua | Cold + Heat | MA Inner Snow |
| A33 | ★ Plague Carrier | Everyone in the zone slowly sickens until one hidden carrier among them is found and struck down. | Harmful | — | lua | Decay + Fate + Blood | MA Plague Carrier |
| A34 | Rot Touch | Damage that ignores absorbs and resistances also lowers the victim's max health for the duration and weakens healing on it. | Harmful | Preserved Flesh: your max health cannot be lowered | lua | Decay + Blood | NO Rot Touch; TT Witherbite; GA Gangrene |
| A35 | Heresy Wound | Damage comes off the unit's mana instead of its health, and when mana hits zero its soul buckles and it faints. | Both | — | lua | Mind + Shadow + Void | NO Heresy Wound |
| A36 | Flaw Sight | The target's weak point shows as a mark on one side of its body, and hits from that side deal heavy bonus damage. | Helpful | Flawless Form: your weak points cannot be revealed | lua, client | Mind + Space | NO Flaw Sight |
| A37 | Blood Moon Blades | The bearer's attacks grow stronger with every drop of blood anyone spills nearby. | Helpful | — | lua | Blood + Time | NO Blood Moon Blades |
| A38 | Halving Torment | The unit loses half its current health in one stroke and staggers, but this can never kill it. | Harmful | Torment Ward: percentage-based damage cannot touch you | lua | Shadow + Blood | GA Halving Torment; TT Bloodsplit |
| A39 | Clinging Fire | Fire on the unit cannot be outrun or shaken off and only goes out in water. | Harmful | Fireshed: burning on you ends when you stop moving | lua | Heat + Law | GA Clinging Fire |
| A40 | Venom Kindling | Every poison on creatures in the area converts at once into fire damage of the same size. | Helpful | — | lua | Heat + Decay | GA Venom Kindling |
| A41 | Corpse Bloom | Creatures the unit kills, or the marked creature when it dies, burst in an explosion sized by their max health. | Helpful | Cold Heart: your own death never triggers explosions or on-death effects | lua | Heat + Decay | GA Corpse Bloom; GA Inner Kindling |
| A42 | Fever Tally | An infection climbs through stages over time; suppressing it exhausts the unit, and the last stage is lethal. | Harmful | Immune Bloom: infections on you progress backward | lua, client | Decay + Time | GA Fever Tally |
| A43 | Building Affliction | Hits fill a meter instead of a timer, and at full the payload fires: frostbite (more damage taken), madness (a burst and mana loss) or haemorrhage (a large share of max health). | Harmful | Steady Body: your meters fill at half speed | lua, client | Decay + Cold + Blood | GA Frostbite Buildup; GA Madness; GA Hemorrhage |
| A44 | Deathblight | A meter fills with each hit and kills the unit outright when full, so only immunity or a fast dispel saves it. | Harmful | Deathless: blight meters never fill on you | lua, client | Shadow + Decay + Time | GA Deathblight |
| A45 | Beasthood | Each hit the unit lands raises its damage further and lowers its defence further. | Both | — | lua | Blood + Heat | GA Beasthood |
| A46 | Metalburn | Damage scales with how much armor the target wears, so plate suffers worst. | Harmful | Plated Ward: armored allies gain extra armor on the same scale | lua | Heat + Earth | TT Metalburn |
| A47 | Whole Family | When the unit dies, every creature of its kind in the zone takes a share of the killing blow. | Harmful | Orphan: you count as having no kin | lua | Blood + Shadow + Decay | CO Whole Family |
| A48 | Fixed Wound | Every hit on the unit deals the same flat share of its max health, however big or small; the Intangible version makes every hit a token sliver. | Both | — | lua | Fate + Law | GA Fixed Wound; GA Intangible; TT Intangible |
| A49 | Close Quarters | The unit's damage falls off with distance: huge up close, feeble at range. | Both | Long Sight: your damage grows with distance | lua | Space + Motion | GA Close Quarters |
| A50 | Storm Shove | Every knockback the unit causes calls lightning down where the victim lands. | Helpful | — | lua | Storm + Motion | GA Storm Shove |
| A51 | Bribed Will | The target's strongest stat is drained and paid to the brewer, and the target slackens its attacks. | Harmful | Incorruptible: you cannot be drained this way | lua | Fate + Mind | NO Bribed Will |
| A52 | Back Rider | A tiny whispering parasite rides the target's back: anyone standing behind it deals bonus damage, and it gets false "tips" in its chat. | Harmful | Watched Back: hits from behind you count as frontal and can be parried or blocked | lua, client | Shadow + Mind + Sound | MA Back Rider |
| A53 | Rainbow Poison | The poison on the target changes colour every few seconds, and a cure only works if it matches the current colour. | Harmful | — | lua, client | Decay + Chaos + Light | MA Rainbow Poison |

### B. Healing, life and death

Healing with strings attached, ways to cheat death, and what happens after it.

| # | Effect | State (one sentence) | Helpful/Harmful/Both | Ward form | Feasible as | Essence recipe idea | Sources |
|---|---|---|---|---|---|---|---|
| B1 | Untiring Nourishment | Health and mana regenerate in combat at the resting rate, and the unit never needs food or drink to recover. | Helpful | Restless Foes: enemies in the area regenerate as if in combat even when they are not | lua | Life + Time | PF Untiring Nourishment |
| B2 | ★ Fickle Relic | Every heal the unit casts lands on the most wounded unit nearby, friend or foe, with a bonus. | Both | — | lua | Light + Chaos + Life | PF Fickle Relic |
| B3 | Equilibrium | Every heal the unit casts also deals the same amount as damage to the nearest other unit, ally or enemy. | Both | Balanced Scales: damage you take is partly paid back as healing to the nearest ally | lua | Light + Shadow + Law | PF Equilibrium |
| B4 | Death's Door | At zero health the unit does not die but walks on as a grey shade: each further hit may finish it, and enough healing pulls it back. | Helpful | Stone Wall: the dead cannot rise or linger in the area | lua | Fate + Shadow + Life | GA Death's Door; PF Dry Land Walk |
| B5 | Not Today | At zero health the unit stays at 1, but each refused death shaves a tenth off its max health until it chooses to accept. | Helpful | Inevitable: cheat-death effects on you fail | lua | Life + Decay + Law | CO Not Today |
| B6 | Brink Mending | Strong healing that works only once the unit is nearly dead, then leaves it fainting when the effect ends. | Helpful | — | aura, lua | Life + Time | MA Brink Mending; NO Heart's Last Vitality |
| B7 | ★ Scheherazade's Night | The unit cannot die while it keeps acting at least every 2 s; the moment it stops, every postponed killing blow lands at once. | Both | — | lua | Time + Fate + Sound | PF Scheherazade's Night |
| B8 | ★ Three Claimants | While the unit carries hostile effects from three different schools, no single blow can kill it; the rivals cancel out at 1 health. | Helpful | Contested Ground: a unit carrying three schools takes extra from all of them | lua | Shadow + Law + Chaos | CO Three Claimants |
| B9 | ★ Koschei's Needle | The unit cannot die while its hidden death-token survives, an object spawned somewhere nearby or a carried sheaf, so enemies must find and break it. | Helpful | Needle Seeker: you see any hidden death-token | lua | Shadow + Fate + Earth | PF Koschei's Needle; NO Wheat Vessel |
| B10 | Phylactery | The unit binds its life to a placed vessel or a laid egg and comes back there on death while it stands; enemies can find and smash it. | Helpful | — | lua | Shadow + Life + Space | NO Phylactery; NO Spare Egg |
| B11 | Blood Seal | The unit's soul is tied to an equipped item: it ignores one death, but if disarmed it is stunned. | Both | — | lua | Blood + Earth | MA Blood Seal |
| B12 | Cauldron of Rebirth | If the unit dies it rises again moments later, but flawed: mute, smaller, weaker, or at a random nearby spot, and only once. | Both | Turned Rise: on an enemy, it rises fighting for the brewer | lua | Life + Heat + Chaos | PF Cauldron of Rebirth; PF Àbíkú Return; TT Persist |
| B13 | Second Breath | A unit that dies or drops very low rises as the brewer's hungry undead servant for a while, and resisting the sting hurts. | Harmful | Spark Blood: you cannot be enslaved or raised | lua | Shadow + Decay + Mind | MA Second Breath; CO Slaver Sting |
| B14 | Grown Again | If the unit dies near grass or trees, a new body grows out of the greenery 20 yd away after a few seconds. | Helpful | Withering Field: grown or summoned plant bodies near you die | lua | Life + Earth | CO Grown Again |
| B15 | Cartoon Martyr | The unit soaks a share of all damage dealt to nearby allies and, when it dies, gets up again a few seconds later at half health. | Helpful | — | lua | Life + Light + Chaos | CO Cartoon Martyr |
| B16 | Ninth Life | If the unit is killed, its killer is struck for the same amount and the unit gets back up with a sliver of health. | Helpful | — | lua | Life + Fate | MA Ninth Life |
| B17 | Tuonela Rake | On death the unit's pieces scatter as three pickups, and an ally who gathers all three revives it whole. | Helpful | — | lua | Life + Shadow + Space | PF Tuonela Rake |
| B18 | Xolo Guide | On death a spirit dog walks the unit's ghost back to its body by the fastest route and lets it rise sooner. | Helpful | — | lua | Shadow + Life | PF Xolo Guide |
| B19 | True Death | Units that die while marked, or that the bearer kills, cannot be raised, resurrected or soulstoned and must walk back as ghosts; the bearer's strikes hit harder on targets near death. | Harmful | Undying Anchor: you can always be raised | lua | Shadow + Cold + Law | NO True Death; GA Winter Hush |
| B20 | ★ Dead Water | The target's wounds seal: damage and bleeds over time on it pause, but it can receive no healing. | Both | — | lua | Cold + Time | PF Dead Water |
| B21 | Living Water | A heal multiplied by the number of paused effects on the target, weak alone and huge after Dead Water. | Helpful | — | lua | Life + Time | PF Living Water |
| B22 | Finger Tithe | The unit is healed hugely, pulled back from death or revived on the spot, but each time a random ability is taken as payment and stays locked. | Both | — | lua, client | Life + Law + Chaos | PF Finger Tithe; NO Revival Toll |
| B23 | Domovoi's Hearth | Within 30 yd of a fire the unit lit it regenerates strongly; farther away it is uneasy and weaker. | Both | — | lua | Heat + Life + Space | PF Domovoi's Hearth |
| B24 | Brightness | The unit becomes part of the place: its regeneration grows the longer it stays in one area, but leaving the area burns it. | Both | Foreign Body: area hazards ignore you, but areas never help you either | lua | Life + Light + Space | PF Brightness |
| B25 | Earth Spirit's Favor | Fast regeneration that works only while both feet are on natural ground (not water, air, a mount or a built floor). | Helpful | — | lua | Earth + Life | NO Earth Spirit's Favor |
| B26 | Sunbathing Skin | The unit regenerates and moves faster only while it stands outdoors in daylight. | Helpful | Moonbloom: the same, but only at night or in darkness | lua | Light + Life | GA Sunbathing Skin |
| B27 | Satiation Store | Overhealing on the unit is stored in a reserve that slowly feeds back later. | Helpful | — | lua | Life + Blood + Time | NO Satiation Store |
| B28 | Stored Mercy | Healing the unit gives or receives past full is saved, and when the store fills its next attack releases it as damage. | Helpful | — | lua | Life + Shadow | MA Stored Mercy; GA Overflow Skulls |
| B29 | Mana Dye | The unit is dyed to one partner: that partner's heals on it are amplified while heals from anyone else hurt a little. | Both | Undyed: all healing on you is treated normally | lua | Life + Blood + Mind | NO Mana Dye |
| B30 | Jureve Sleep | The unit sleeps deeply while every curse, poison and debuff on it slowly dissolves; waking early by damage brings them all back at once. | Helpful | — | lua, aura | Life + Cold + Time | NO Jureve Sleep |
| B31 | Bloodthirst | The unit cannot be healed by normal means and regains health only by damaging living creatures. | Both | — | aura, lua | Blood + Shadow | GA Bloodthirst |
| B32 | Rally | Health lost to hits can be clawed back by striking an enemy within a few seconds. | Helpful | — | lua | Blood + Time | GA Rally |
| B33 | Blood Purge | The unit's health drops to one and healing orbs scatter around it to be picked up. | Both | — | lua | Blood + Life + Chaos | GA Blood Purge |
| B34 | Gloom-Touched | Part of the unit's max health is darkened and cannot be healed until it rests in sunlight. | Harmful | Sunny: gloomed health recovers | lua, client | Shadow + Light | GA Gloom-Touched |
| B35 | Fungal Rest | Standing still for a moment grows a healing ring around the unit that also heals allies inside. | Helpful | — | lua | Life + Earth | GA Fungal Rest |
| B36 | Undead Inversion | Healing damages the unit while shadow, poison and decay heal it. | Both | Lifeward: your healing cannot be inverted | lua | Shadow + Life + Decay | NO Undead Inversion; GA Decaying |
| B37 | Torment Days | Scheduled pulses of pain strike the unit, and each one survived grants a lasting stack of power. | Both | — | lua | Shadow + Time + Blood | NO Torment Days |
| B38 | Hunger Tax | Half of every heal the target receives is eaten and fed to whoever applied the effect. | Harmful | — | lua | Blood + Decay | MA Hunger Tax |
| B39 | Peacock Vines | Vines on the target drain its mana and bloom flowers the brewer can eat to heal. | Harmful | — | aura, lua | Life + Decay | MA Peacock Vines |
| B40 | ★ Nigredo | The unit enters putrefaction: every buff on it is stripped and it is weak for a while, then it emerges with doubled versions of what it lost. | Both | — | lua | Decay + Light + Time | PF Nigredo |

### C. Movement, space and position

Teleports, loops, swaps, tethers, gravity and weight.

| # | Effect | State (one sentence) | Helpful/Harmful/Both | Ward form | Feasible as | Essence recipe idea | Sources |
|---|---|---|---|---|---|---|---|
| C1 | Borrowed Road | While the unit walks toward a marked point every step counts double; any other direction is normal speed. | Helpful | Lost Road: enemies walking toward a marked point are slowed | lua | Motion + Space | PF Borrowed Road |
| C2 | Receding Border | The marked unit slides away at the pursuer's own speed whenever it is approached. | Both | Near Border: one unit cannot outpace you while you chase it | lua | Space + Motion | PF Receding Border |
| C3 | ★ Wraparound Border | Walking out of the area's edge puts a unit back on the opposite edge, so nobody can leave. | Both | Pathfinder: you walk out normally; or enemies outside cannot get in | lua | Space + Void | PF Wraparound Border; MA Endless Floor; NO Space Bubble; TT Looping Maze |
| C4 | Red Gate | The area is sealed and leaving teleports units back inside, until one marked creature in it dies. | Both | Gatebreaker: you can leave freely | lua | Space + Law | NO Red Gate |
| C5 | Bamboo Loop | The target cannot leave the area, every exit bounces it back, unless it carries an item brought in from outside. | Harmful | — | lua | Space + Law + Life | MA Bamboo Loop |
| C6 | Leshy's Path | The target's map and sense of direction drift, and walking out of the forest area loops it back to where it entered. | Harmful | Inside-Out: you cannot be disoriented or looped | lua, client | Space + Mind + Life | PF Leshy's Path |
| C7 | Azath Ground | Anything that tries to blink, teleport or summon its way out of the area is dragged into the earth and held fast. | Harmful | — | lua | Earth + Law + Space | PF Azath Ground |
| C8 | Rooftop Climber | The unit can scale steep slopes and walls and takes no fall damage from heights it climbed. | Helpful | — | client | Motion + Earth | PF Rooftop Climber |
| C9 | Lost-Hope Ball | Every so often the unit vanishes for a few seconds (to a distant dance floor) and reappears where it stood, having missed everything in between. | Both | Unbidden: you cannot be teleported, pulled or displaced | lua | Time + Space + Chaos | PF Lost-hope Ball; TT Time Skip |
| C10 | Skipping Space | Each time the unit is struck it may blink a short way, behind its attacker or in the direction it faces. | Helpful | Pinned Space: you cannot be teleported or displaced | lua | Space + Motion | CO Skipping Space; GA Startle Step |
| C11 | Hiccup Blink | At random intervals the unit teleports a short random distance; higher tiers mean longer hops and shorter gaps. | Both | Lodestone: you cannot be teleported, pulled or knocked back | lua | Space + Chaos | GA Hiccup Blink |
| C12 | ★ Clap Swap | Two marked units trade places every time the bearer claps (emote), friend or foe. | Both | — | lua | Space + Sound + Motion | MA Clap Swap |
| C13 | Place Swap | When the effect ends the unit and the brewer trade places instantly. | Both | Rescue Swap: the swap fires when the ally drops below a third of health | lua | Space + Blood | TT Place Swap |
| C14 | Shadow Exchange | The unit can swap places with its summoned servant at will. | Helpful | — | lua | Shadow + Space | NO Shadow Exchange |
| C15 | Any Door | The unit marks a spot, and the next door or portal it walks through takes it there. | Helpful | — | lua | Space + Motion | CO Any Door |
| C16 | Drawn Doorway | Two inked circles are linked: stepping into one brings a unit out of the other. | Helpful | — | lua | Space + Law | MA Drawn Doorway |
| C17 | Pulse Markers | The bearer plants stakes, and spells cast at one stake can come out of another. | Helpful | — | lua | Space + Earth | MA Pulse Markers |
| C18 | Black Barn | A dark doorway keeps appearing near the unit, and if it stumbles in it is pulled to one fixed, distant spot. | Harmful | — | lua | Shadow + Space | CO Black Barn |
| C19 | Anchor Travel | The unit sets an anchor; reactivating it before expiry returns it there and drags along anyone touching it. | Helpful | Unmoored: you cannot be dragged along | lua | Space + Time | NO Anchor Travel |
| C20 | Rewind Tincture | When the effect ends the unit snaps back to the place, health and mana it had when it began; the lethal version fires on a killing blow instead and charges a long max-health drain. | Both | Unrewindable: you cannot be rewound, resurrected or soulstoned | lua | Time + Space | TT Rewind Tincture; GA Recall Mark; NO Cicada Snapshot |
| C21 | ★ Six-Second Snapback | Once during the effect the unit's position and health snap back to six seconds ago, on command or by itself when a hit would kill it. | Helpful | Snap the Hunters: the nearest enemy is snapped back instead | lua | Time + Space + Fate | MA Six-Second Snapback; GA Second Sight |
| C22 | Displacement Incident | A rift drags nearby units in, or the timer runs out, and everything in the area is flung to random safe spots within a wide radius. | Both | Rooted Fate: you are not displaced | lua | Space + Storm + Chaos | NO Displacement Incident; GA Gravity Vortex |
| C23 | Fairy Ring Hours | A ring teleports anyone who steps in to a destination that depends on the in-game hour. | Both | — | lua | Space + Time | NO Fairy Ring Hours |
| C24 | Lovers' Cord | Two marked units are drawn together and cannot get more than 10-15 yd apart; pulling apart yanks and hurts both, and healing one heals both. | Both | Severed: you cannot be chained or linked | lua | Blood + Space | PF Image of Love; CO Blood Tie |
| C25 | ★ Empty Pair | Two units are locked at a fixed gap, so when one moves the other is dragged along. | Both | — | lua | Space + Motion | NO Empty Pair; MA Leash |
| C26 | Bungee Tether | The target is tied to a point or a unit by elastic and snaps back when it moves past range. | Harmful | Slingshot: you are the anchor and can pull a tethered ally to you | lua | Motion + Space | MA Bungee Tether |
| C27 | Leash of Justice | The unit is bound to an area; leaving it (or striking a named unit) brings searing pain or detonates a collar. | Harmful | Unleashed: leashes and zone-binds on you snap | lua | Law + Heat | CO Leash of Justice; MA Boundary Collar |
| C28 | Speed Sink | Speed drains out of everyone in the area into the slowest creature in it. | Both | — | lua | Motion + Cold + Law | CO Speed Sink |
| C29 | Upward Fall | The target falls up into the sky for a moment, then hangs and drifts or drops back down. | Harmful | Featherfall Escape: an ally is launched upward and glides away | lua | Motion + Void + Earth | MA Upward Fall; TT Gravity Flip |
| C30 | Lift Column | Everything inside a column of anti-gravity floats helplessly, or a turbulence lifts and drops units at random. | Both | — | lua | Storm + Motion | GA Lift Column; NO Jolly Ghost |
| C31 | Sky Tether | The target becomes weightless and drifts upward, held down only while an ally stays next to it. | Harmful | — | lua | Storm + Motion + Blood | MA Sky Tether |
| C32 | Helpless Float | The unit floats a few yards up and drifts, unable to come down by choice, loot the ground or melee grounded targets (nor be meleed by them). | Both | Gentle Float: you float only out of combat and land softly when attacked | aura, lua | Storm + Motion | GA Helpless Float; TT Pixie Lift |
| C33 | Featherbone | The unit becomes weightless: very high jumps, drifting falls, and knockbacks that throw it three times as far. | Both | Anchored Feather: high jumps and drift with knockback immunity | aura, lua | Motion + Storm | TT Featherbone |
| C34 | Neutron Heft | The unit becomes immensely dense: it cannot be moved, sinks in water, cannot jump, crushes what it lands on and hits harder. | Both | Featherweight: you float lightly, fall slowly and are thrown far | aura, lua | Earth + Law | GA Neutron Heft; TT Leaden; NO Boar's Burden; MA Lead Blocks |
| C35 | Chosen Weight | On each jump the unit picks its weight: heavy to slam down and ignore knockback, light to float. | Helpful | — | aura, lua | Earth + Motion | MA Chosen Weight |
| C36 | Rubber Bones | Falls deal no damage and bounce the unit back up, but knockbacks on it travel twice as far; the area version turns the ground springy. | Both | — | lua | Motion + Earth + Chaos | GA Rubber Bones; MA Rubber Ground |
| C37 | Gravity Turned Out | Gravity around the bearer points away from it, so nearby units slide outward, and those it strikes bleed as if turned inside out. | Both | — | lua, client | Earth + Motion + Void | MA Gravity Turned Out |
| C38 | Rain Stair | While it rains the bearer climbs falling drops like steps, and drops around it hang in the air as cutting hazards for others. | Both | — | aura, lua | Storm + Cold + Motion | MA Rain Stair |
| C39 | Earth Swim | The unit sinks into the soil and swims through it unseen and untargetable, surfacing under enemies, but it suffocates if it stops moving. | Helpful | — | aura, client | Earth + Motion | MA Earth Swim; GA Mole Shape |
| C40 | Sinking | The unit sinks through the floor and lands on the level below. | Helpful | — | lua | Earth + Void | GA Sinking |
| C41 | Runaway | Once the target reaches full speed it cannot slow down; trying to stop speeds it up, and only a heavy hit ends it. | Both | — | aura, lua | Motion + Chaos | MA Runaway |
| C42 | Frame Rule | The target must keep its direction from each frame tick, and turning mid-frame freezes it in a pane for a second. | Harmful | Animator: you get a short dash at every frame tick | lua | Motion + Time + Law | MA Frame Rule |
| C43 | Gale Push | A steady wind shoves the unit in one direction for the whole duration. | Harmful | Anchored Boots: wind cannot move you | lua | Storm + Motion | GA Gale Push |
| C44 | Attraction | Every few seconds nearby enemies are dragged a step toward the unit. | Both | Lodestone: you cannot be pulled | lua | Motion + Earth | GA Attraction |
| C45 | Creeping Magnetism | The target grows steadily more magnetic: thrown weapons swerve into it and plate-wearing enemies are dragged toward it. | Harmful | Repulsion: ranged physical attacks bend away from you | aura, lua | Storm + Earth | MA Creeping Magnetism |
| C46 | Reality Spike | The unit is nailed to its exact point in space: nothing can move, pull, knock or teleport it, and it cannot walk, but it can still act. | Both | Slow Anchor: an ally becomes unmovable but can still walk slowly | aura | Space + Earth + Law | TT Reality Spike |
| C47 | Unwalled | The unit stops colliding with creatures and walks straight through crowds and enemy lines. | Helpful | — | lua, client | Motion + Void | TT Unwalled |
| C48 | Slick Footing | The unit skids, sliding on after it stops and turning slowly as if on ice. | Harmful | Kept Momentum: the slide becomes a burst of speed when you stop | client | Cold + Motion | TT Slick Footing |
| C49 | Momentum Bank | The unit stores charge while running and releases it as a burst of speed or damage when it stops. | Helpful | — | lua | Motion + Storm + Time | TT Momentum Bank |
| C50 | Restless Blaze | Fire damage and fire resistance stack up while the unit keeps moving, and every stack is lost when it stands still. | Helpful | — | lua | Heat + Motion | GA Restless Blaze |
| C51 | Far Hand | The unit can open, loot and pull levers on objects from a long distance. | Helpful | — | lua | Mind + Space | GA Far Hand |
| C52 | Nurikabe | An invisible wall rises in front of the target whenever it starts running; striking the ground at its feet breaks it. | Harmful | Wall-Walker: invisible barriers let you through | lua | Earth + Void | PF Nurikabe |
| C53 | Slowtime Shell | Creatures are slowed more the closer they come to the unit. | Helpful | Unhurried: you ignore distance-based slows | lua | Time + Motion + Space | GA Slowtime Shell |
| C54 | Tempo Rush | Everything in the area, enemies and the unit alike, speeds up in escalating waves. | Both | Drowsy Tempo: everything around, you included, slows down instead | lua | Time + Storm + Chaos | GA Tempo Rush |

### D. Control and binding

Forced movement, compulsions, puppets, gaze rules and staged binds.

| # | Effect | State (one sentence) | Helpful/Harmful/Both | Ward form | Feasible as | Essence recipe idea | Sources |
|---|---|---|---|---|---|---|---|
| D1 | Gyrator's Spin | The target's facing turns a random amount every second, so its frontal attacks and casts go wide. | Harmful | Fixed Facing: no effect can turn you, and you auto-face your target | lua, client | Motion + Storm + Chaos | PF Gyrator's Spin |
| D2 | ★ Puppet Hypnosis | The victim copies the brewer's movement step for step, even into hazards. | Harmful | Free Will: your movement cannot be dictated, or you copy an ally you choose | lua | Mind + Motion | PF Puppet Hypnosis; GA Puppet String |
| D3 | Handlinger Rider | A small parasite steers the target: the brewer controls where it walks, or claims an arm or leg with each mark, but not what it casts. | Harmful | Unridable: you cannot be charmed, possessed or move-controlled | lua | Mind + Blood | PF Handlinger Rider; MA Marked Limbs |
| D4 | Kibeth's Step | The target walks forward wherever it faces and can still cast; a bad brew makes the drinker walk instead. | Both | — | lua | Motion + Sound | PF Kibeth's Step |
| D5 | Owl Delusion | The creature believes it is a night bird: it walks to the nearest high point and refuses to come down unless struck. | Harmful | — | lua | Mind + Chaos | PF Owl Delusion |
| D6 | Rusalka Pull | The target drifts slowly toward the nearest water, and once in it cannot surface until the effect ends. | Harmful | Ashore: water cannot hold or drown you | lua | Cold + Motion + Life | PF Rusalka Pull |
| D7 | Kremlin Lure | The target is drawn step by step toward a fixed point and can only hold against the pull by acting. | Harmful | Iron Will: lures fail on you | lua | Mind + Space | NO Kremlin Lure |
| D8 | Sasabonsam's Grip | Under trees the target is now and then hoisted off the ground by unseen hooked feet and dangled helplessly. | Harmful | — | lua | Shadow + Life | PF Sasabonsam's Grip |
| D9 | Hand of Glory | While the candle burns, sleeping, stunned or charmed units in the area cannot wake even when hit, and the smoke freezes everyone but the brewer. | Harmful | Milk Douse: you snuff any candle you touch and wake those near you | lua | Heat + Shadow + Law | PF Hand of Glory; TT Glory-Hand Smoke |
| D10 | Sung Under | Each verse sinks the target deeper: slowed, then rooted, then buried to the chest and unable to act. | Harmful | Unsinkable: you cannot be rooted, buried or pulled down | lua, client | Earth + Sound | PF Sung Under |
| D11 | Hemlock Climb | Numbness climbs the body in stages: feet slowed, hands disarmed, tongue silenced, then the heart struck. | Harmful | Rising Warmth: buffs bloom on you in reverse order, heart to feet | lua | Cold + Decay + Time | PF Hemlock Climb |
| D12 | Fairy Ring | Units caught in the ring (or struck by the jig) can only dance, unable to dodge, parry or block, until someone outside reaches in and touches them. | Harmful | — | lua | Chaos + Sound + Law | PF Fairy Ring; TT Compelled Dance |
| D13 | Struggling Bands | The unit's arms are bound so it can walk but not attack or cast hand spells, and every jump tears a second off the duration. | Harmful | Slipknot: any root or bind on you loses time each time you jump | lua | Earth + Law + Heat | CO Struggling Bands |
| D14 | Rumor Has It | One short spoken command (kneel, drop weapon, walk away, sleep) is obeyed as fact by targets in range, and each command hurts the speaker's throat. | Harmful | Deaf to Gossip: spoken compulsions do not reach you | lua | Sound + Mind + Law | CO Rumor Has It; MA Spoken Command |
| D15 | Sleepwalker | The unit sleeps on its feet and auto-attacks nearby enemies at double strength, but the player cannot steer it until damage wakes it. | Both | Insomnia: you cannot fall asleep in any form | lua, client | Mind + Shadow | CO Sleepwalker |
| D16 | Compelling Tune | Units who hear the melody must act out its current verse: dance, sit or walk forward. | Harmful | Tone-Deaf: song and sound compulsions do not take | lua | Sound + Mind | CO Compelling Tune |
| D17 | Forehead Talisman | The target obeys the brewer, speaking only backwards, until its own side strikes it enough times to knock the talisman loose. | Harmful | Bare Brow: no talisman sticks, and control aimed at you bounces back | lua | Law + Shadow + Mind | NO Forehead Talisman; CO Backward Soldier |
| D18 | Margin Note | One line is written into the target: it cannot attack the unit that applied the effect. | Harmful | Locked Pages: you cannot be charmed, commanded or pacified | lua, aura | Law + Mind | MA Margin Note |
| D19 | Written Name | The target's name is written into the brewer's book, so the brewer can call it to its side once. | Harmful | — | lua | Law + Space | MA Written Name |
| D20 | ★ Scale of Obedience | Bearer and target are weighed, and whichever has more mana left takes control of the other for a few seconds. | Both | — | lua, aura | Mind + Law + Fate | MA Scale of Obedience |
| D21 | ★ Eggshell | The target is sealed in an egg that the brewer can pick up and carry. | Harmful | — | lua | Life + Void + Earth | MA Eggshell |
| D22 | Mutual Stillness | The target cannot move while the bearer looks at it and stays still itself. | Helpful | — | lua | Earth + Mind + Time | MA Mutual Stillness |
| D23 | Librarian's Stare | Creatures cannot advance on the unit while it faces them, but charge the moment it turns away. | Helpful | — | lua | Mind + Light | NO Librarian's Stare |
| D24 | Inertia Gaze | Whatever the unit keeps targeted slows more the longer it is watched; breaking line of sight resets it. | Helpful | Slippery Form: gaze effects on you reset every few seconds | lua | Cold + Motion + Mind | NO Inertia Gaze |
| D25 | Stone Admiration | Enemies who keep facing the bearer for more than two seconds slowly turn to stone. | Helpful | — | lua | Earth + Light + Mind | MA Stone Admiration |
| D26 | Moth-Wing Pattern | Anyone facing the bearer is entranced and drained of mana, so foes must turn their backs and fight through a mirrored camera. | Harmful | Mirror Sight: your view is mirrored and gaze effects cannot touch you | client, lua | Mind + Shadow + Chaos | PF Moth-Wing Pattern |
| D27 | Spirit Threads | Staying close to a target slowly gathers its spirit threads, and after enough time it becomes the unit's puppet for a short while. | Harmful | Cut Strings: threads cannot gather on you | lua, aura | Mind + Blood + Time | NO Spirit Threads |
| D28 | Lovestruck | The unit fixes on the first creature it sees after the effect lands: it will not attack it and drifts after it. | Harmful | Imprint: an ally fixes on the brewer and gains speed moving toward them | aura, lua | Mind + Life | GA Lovestruck; TT Imprint |
| D29 | ★ Mind Wipe | A creature forgets the fight entirely and walks back to idle, keeping the damage it already took. | Harmful | Clean Slate: an ally forgets its fears and all mind effects on it are cleansed | lua | Mind + Time + Void | TT Mind Wipe |
| D30 | Conflict | Everyone near the unit, friend or foe, attacks whoever is nearest; the single-target version makes the target turn on its own nearest friend. | Both | Calm Centre: you are never targeted by conflict-driven attacks | lua | Mind + Chaos | GA Conflict; MA Quarrel Puddle; TT Rude Spirits |
| D31 | Red Mist | The unit deals double damage, but its area attacks and cleaves also hit allies because it can no longer tell friend from foe. | Both | Clear Eye: your area attacks can never hit friends | lua | Heat + Blood + Mind | GA Red Mist |
| D32 | Grudge Eye | When the target's anger fills from the hits it takes, it is possessed and attacks everything near it, allies included. | Harmful | — | lua | Shadow + Mind | MA Grudge Eye |
| D33 | Madness Doll | Anyone who damages the bearer is marked, and when the doll tears every marked attacker turns on its own allies. | Helpful | — | lua | Mind + Chaos + Law | MA Madness Doll |
| D34 | Contagious Laughter | The unit collapses laughing and cannot act, and anyone watching nearby may catch the fit. | Harmful | — | aura, lua | Mind + Sound + Chaos | TT Contagious Laughter |
| D35 | Choking | The unit is silenced and losing health until an ally walks up and interacts with it to clear the blockage. | Harmful | — | lua | Life + Blood | GA Choking |
| D36 | Tightening Net | Every move the unit makes pulls the net tighter, stacking a slow that only decays while it stands still. | Harmful | — | lua | Light + Earth + Law | TT Tightening Net |
| D37 | Creeping Glue | The ground grips harder the longer the unit stands still, and only constant movement keeps it free. | Harmful | — | lua | Earth + Time | CO Creeping Glue |
| D38 | St. Vitus' Dance | The target cannot stop moving: each second it stands still hurts, and it can cast only on the move. | Harmful | — | lua | Mind + Heat + Sound | PF St. Vitus' Dance |
| D39 | Moth Restless | After a few idle seconds the unit drifts off in a random direction. | Harmful | Settled: idle drift cannot move you | lua | Mind + Motion + Chaos | GA Moth Restless |
| D40 | Sandfall | A drowsiness meter fills while units in the area stay idle and drains while they act or move; when full they fall asleep until hit. | Both | Waking Watch: you cannot sleep, and standing still restores mana instead | lua, client | Mind + Sound + Shadow | CO Sandfall; PF Ranna's Lull; MA False Spring |
| D41 | Sudden Sleep | At random moments the unit drops asleep for a couple of seconds, and any hit wakes it. | Harmful | Wakeful: immune to sleep | aura, lua | Mind + Chaos | GA Sudden Sleep |
| D42 | Stiff Flag | The target's body goes stiff as a pole: it can move but cannot turn. | Harmful | — | lua, client | Earth + Storm | MA Stiff Flag |
| D43 | Hut on Hen's Legs | The unit always turns to face its most recent attacker, so nobody gets its back, but it cannot steer its own facing. | Both | — | lua, client | Motion + Law | PF Hut on Hen's Legs |
| D44 | Fear Hand | Enemies near the bearer that are afraid (feared, fleeing or below 20%) are choked silent by an unseen hand. | Helpful | — | lua | Shadow + Mind | MA Fear Hand |
| D45 | Burrower's Lure | Burrowing creatures (worms, scarabs, nerubians) are drawn up from the ground to hunt the unit, which makes it useful bait. | Both | Earthquiet: burrowers flee and cannot surface near you | lua | Earth + Decay + Sound | GA Burrower's Lure |
| D46 | Dream Vortex | Any control effect that lands on one unit in the area also lands on every other unit in it. | Harmful | Own Dreams: control cannot spread to or from you | lua | Mind + Blood | CO Dream Vortex |
| D47 | Foxfire Lanterns | False lights appear around the area, and enemies who see one chase it for a few seconds. | Helpful | True Lantern: you ignore false lights and lures | lua | Light + Chaos | PF Foxfire Lanterns |
| D48 | Decoy Racket | A noise source or a thrown voice at a chosen spot draws nearby creatures to come and investigate it. | Helpful | Deaf Spot: thrown sounds do not fool you | lua | Sound + Mind | GA Decoy Racket; CO Thrown Voice |
| D49 | Negative Ghost | A ghost passes through the target and leaves it crushed by gloom: it kneels, mutters sad lines and cannot attack. | Harmful | Bright Mood: you cannot be pacified or made to kneel | aura, lua | Shadow + Mind + Sound | MA Negative Ghost |
| D50 | Mesmer Vision | Creatures in the area stare at a floating apparition and stay passive until disturbed. | Helpful | — | aura | Mind + Light | GA Mesmer Vision |
| D51 | Devotion Tree | A sapling sprouts, and hostile creatures near it fall into devotion to the brewer and stop attacking. | Helpful | — | aura, lua | Life + Mind + Law | MA Devotion Tree |

### E. Perception and senses (client)

What the unit sees, hears and knows. Most of these need the custom client; the server side is usually a flag plus a few hooks.

| # | Effect | State (one sentence) | Helpful/Harmful/Both | Ward form | Feasible as | Essence recipe idea | Sources |
|---|---|---|---|---|---|---|---|
| E1 | One Colour | Every nameplate shows the same colour or the world turns grey, so friend and foe look alike; the splendid version also makes the unit immune to fear and horror. | Both | — | client | Mind + Light | PF Overworld Cusp; CO Grey World |
| E2 | Hallucination | Every creature's name and model is shuffled on the unit's screen, so friend and foe look alike. | Both | Clarity: you always see true names and forms | client | Mind + Chaos | GA Hallucination |
| E3 | Doubt Seed | At random moments the unit sees its allies' nameplates turn red for a few seconds. | Harmful | Trust: your frames cannot be falsified | client | Mind + Shadow | NO Doubt Seed |
| E4 | Corrupted Signal | The unit's HUD shows false readings, its keybinds now and then fire the wrong ability, and allies can look hostile. | Harmful | Clean Signal: immune to HUD and input tampering | client, lua | Storm + Chaos + Mind | GA Corrupted Signal |
| E5 | Ghost Pings | The unit's minimap fills with fake enemy dots and it hears voices, and the strain lowers its regeneration. | Harmful | — | client, lua | Mind + Sound + Shadow | MA Ghost Pings; NO Tunnel Whispers |
| E6 | Latro's Wound | Every 20 s the unit's action bar shuffles as it forgets, but it can see and strike hidden spirits, phased creatures and ghosts. | Both | — | client, lua | Mind + Void + Fate | PF Latro's Wound |
| E7 | Eaten Memories | The unit forgets its skills: action-bar slots blank or shuffle, one more each minute, until it recalls each by casting it from the spellbook. | Harmful | Anchored Mind: your action bars cannot be scrambled | client | Mind + Void | NO Eaten Memories; MA Memory Eater |
| E8 | Headology | The unit cannot see its own debuffs, and every debuff it does not know about works at half strength. | Helpful | Nagging Doubt: enemies see a fake debuff on themselves and waste a dispel | client | Mind + Law | PF Headology |
| E9 | Numbness | The unit's own health bar and floating damage numbers vanish from its screen, and it does not flinch from hits. | Both | — | client, aura | Mind + Void | GA Numbness |
| E10 | Clarity of Madness | The unit sees stealthed, invisible, phased and secret things, but pays for it: allies' names scramble, the screen sways, frenzy hurts more and forbidden knowledge builds until it loses control. | Both | — | client, lua | Mind + Chaos + Light | PF Clarity of Madness; GA Insight; NO Taboo Insight |
| E11 | First Sight | The unit sees what is really there: disguises show their true model, decoys and feigned deaths are called out, buff glows vanish and a ghost trail shows where each enemy stood two seconds ago. | Helpful | Second Sight: enemies see you as what they expect, a harmless critter | client, lua | Mind + Light + Time | PF First Sight; NO Wolf's Ear; CO Liar's Familiar; CO Opened Eye |
| E12 | Pleroma Glimpse | For a moment the true world shows through: the screen turns gold, and every illusion, disguise, stealth and phasing nearby fails and turns solid. | Both | Veiled: you keep your disguise or stealth through one reveal | client, lua | Light + Void | PF Pleroma Glimpse; GA Corporealize |
| E13 | Truth Eye | The unit sees through illusions, stealth and walls as glowing outlines. | Helpful | Opaque: you cannot be seen through | client | Light + Mind + Earth | NO Truth Eye; GA Glasswall |
| E14 | Serc Sight | The unit sees heat and air currents: warm creatures glow through walls and the undead and constructs show as cold holes. | Helpful | Cold Blood: you vanish from heat and life sense | client | Heat + Storm + Cold | PF Serc Sight |
| E15 | Blindmind | The unit's own vision is blacked out, but it senses every living mind through walls, or everything in melee range including stealth. | Both | — | client, aura | Mind + Shadow | GA Blindmind; CO Ten-Eyed Touch |
| E16 | Bronze Pulse | Ripples show on screen wherever any unit within 40 yd is casting, even unseen ones. | Helpful | Copper Cloud: casting near you makes no ripples | client, lua | Mind + Sound + Earth | PF Bronze Pulse |
| E17 | Smoking Mirror | A smoky ghost shows what each enemy is about to do a moment before it does it, while the unit's own view is hazed or shrinks with each use. | Both | Obsidian Veil: your actions cannot be foreseen | client, lua | Time + Mind + Shadow | PF Smoking Mirror; NO Foresight Eye; MA Fortune Eye |
| E18 | Screen Head | A screen over the target shows everyone its current target and the icon of the ability it will use next. | Harmful | Blank Screen: your target and intentions are hidden from enemy displays | client | Mind + Light | CO Screen Head; PF Thumb of Knowledge |
| E19 | ★ Diner Truth | Nobody in the area can hide what they are about to do: every cast is announced over the caster's head a beat before it fires. | Harmful | Poker Face: your casts show no cast bar or animation tells to enemies | lua, client | Mind + Light + Law | CO Diner Truth |
| E20 | Branching Sight | The unit sees two ghost outlines of what each nearby enemy might do next, and one of them comes true. | Helpful | — | client, lua | Mind + Fate + Time | CO Branching Sight |
| E21 | Open Minds | In the area every unit's current target is drawn as a line, enemy cooldowns are visible and whispers are spoken aloud, but enemies see the unit through walls in return. | Both | Off-Panel: you drop out of target-of-target and tracking displays | client, lua | Mind + Sound | NO Open Minds; CO Reader's Eye |
| E22 | Viewcones | The unit sees each enemy's vision cone and the sound rings they react to. | Helpful | — | client | Mind + Sound + Light | GA Viewcones |
| E23 | Ignition Sense | Glowing lines show where fires, blasts, attacks and traps are about to land. | Helpful | — | client | Heat + Fate + Mind | MA Ignition Sense; GA Danger Sense |
| E24 | Tier Sight | Every caster nearby wears a coloured halo whose hue shows how strong its magic is. | Helpful | Veiled Power: your halo shows as the weakest tier | client | Mind + Light | NO Tier Sight |
| E25 | Spore Script | The bearer leaves a glowing fungal or scent trail that only the brewer's party can see, even through stealth, and that lingers after it leaves. | Harmful | Clean Step: you leave no trail, or a decoy trail leading away | client, lua | Decay + Life | PF Spore Script; MA Scent Trail |
| E26 | Retrace Ghost | A ghost of the target replays its path from ten seconds ago, leading hunters to where it fled or hid. | Harmful | Decoy Ghost: your ghost runs a false path | lua | Time + Shadow + Mind | MA Retrace Ghost |
| E27 | Memory Bulb | A creature that dies under the effect grows a bulb, and whoever eats it sees ghost trails of where enemies walked in the last 20 s and where their hidden allies wait. | Helpful | Fruitless Death: your corpse grows and reveals nothing | client, lua | Mind + Decay + Time | PF Memory Bulb; CO Eye-Eater |
| E28 | Dead Echo | The area replays its last minute as ghost images, showing who passed and what they did. | Helpful | — | client, lua | Time + Shadow | NO Dead Echo |
| E29 | Claw Brand | The target is branded: allies see it through walls and on the minimap, its position pings to all enemies, it cannot stealth, and finishers on it hit harder. | Harmful | Unbranded: marks and pings fall off you after a second | lua, client | Heat + Light + Fate | CO Claw Brand; CO Witch's Finger; TT Tracer Tag |
| E30 | Mokumokuren | The walls of the area grow eyes that share their sight with the brewer and reveal anyone hiding near them. | Helpful | Patched Screen: wall-eyes and scrying cannot see you | client, lua | Mind + Earth | PF Mokumokuren |
| E31 | Wizard Eye | A floating eye appears where the brew lands, and the brewer can look through it. | Helpful | — | lua, client | Light + Mind + Space | TT Wizard Eye |
| E32 | Borrowed Eye | The brewer can switch its camera to the affected unit's view; the harmful version forces a unit to see through someone else's eyes. | Both | Back-Sight: the target sees through the brewer's eyes instead, warning it of what is behind | client, aura | Mind + Space | TT Borrowed Eye; MA Eye Hijack; MA Lent Eye |
| E33 | Shared Tuber | Two units who share it each see the other's view in a small window and split each other's incoming damage. | Both | — | client, lua | Life + Mind + Blood | CO Shared Tuber |
| E34 | Sarāb | Distant units and terrain shimmer at false positions, so the target's ranged attacks fly at mirages. | Harmful | Clear Air: you see true positions in heat haze and mirages | client, lua | Heat + Light + Chaos | PF Sarāb |
| E35 | Upside-Down World | The target's left and right (and up and down) are swapped, its camera may flip, and attacks seem to come from the wrong side. | Harmful | Plumb Line: your controls cannot be inverted or remapped | client | Mind + Chaos + Motion | MA Upside-Down World; CO Backspoken; GA Gravity Flip |
| E36 | Sense Cutoff | The target loses sight, sound and nameplates, with only brief flashes of enemy silhouettes, though it can still act blind. | Harmful | Lantern Mind: sense blackouts cannot apply to you | client | Shadow + Void + Sound | MA Sense Cutoff; NO Shamak Shroud; GA Blackout |
| E37 | Nightmare Overlay | The world around the unit turns hellish for everyone except one chosen ally next to it, who calms it. | Harmful | — | client, lua | Mind + Shadow | CO Nightmare Overlay |
| E38 | Dark Call | The unit's controls drift and visions overlay its screen as a distant mind calls it. | Harmful | — | client | Mind + Shadow + Void | NO Dark Call |
| E39 | Drunken Grace | The unit's view sways and its movement drifts, but its spells hit much harder. | Both | — | client, aura | Mind + Heat + Chaos | TT Drunken Grace |
| E40 | Heavy Lids | The unit's screen blinks shut more and more often, as if it has not slept. | Harmful | — | client | Mind + Time | GA Heavy Lids |
| E41 | Jamais Vu | The map and minimap go blank and place names vanish, as if the unit had never been here. | Harmful | — | client | Mind + Void + Space | GA Jamais Vu |
| E42 | Retro Sight | The unit's screen pixelates and its colours wash out. | Harmful | — | client | Mind + Chaos | GA Retro Sight |
| E43 | Fern Bloom | Buried and hidden things (ore, herbs, treasure) glint through walls, beasts will not attack the unit and it can hear their intent. | Helpful | — | client, lua | Life + Earth + Light | PF Fern Bloom; GA Spelunker Eyes |
| E44 | Compass | An arrow on the HUD points to the nearest hidden thing, the nearest way down, or a thing the unit names, and the dead whisper the direction. | Helpful | Unseekable: you cannot be found by search or locate effects | client | Space + Fate | NO Compass; MA Down Needle; CO Seeker's Glass; CO Medium's Float |
| E45 | Junk Augury | Scattered rubbish near the unit glows, and gathering five pieces gives a revelation: a map reveal or a hidden enemy. | Helpful | — | lua, client | Mind + Fate + Decay | CO Junk Augury |
| E46 | Earth-Listening Ears | Every unit walking on the ground in a wide radius shows on the minimap, but flying and swimming ones are invisible to the unit. | Helpful | Light Step: you do not show to earth-listening | client, lua | Earth + Sound | NO Earth-Listening Ears |
| E47 | Land-Rule | Inside the area the unit feels every creature on its minimap, but area damage dealt anywhere in it also hurts the unit a little. | Both | — | client, lua | Earth + Blood | PF Land-Rule |
| E48 | Wrong Shadow | The unit's shadow points to where the nearest hidden enemy stands. | Helpful | — | client | Shadow + Fate | NO Wrong Shadow |
| E49 | Silent Horns | The target's world goes silent, but it can hear quiet things, so stealthed enemies are revealed to it. | Both | — | client, aura | Sound + Void | MA Silent Horns |
| E50 | Worm in the Ear | A tiny worm whispers the target's chat and next ability to the brewer. | Harmful | — | lua, client | Mind + Sound | CO Worm in the Ear |
| E51 | Spirit Sight | The unit sees and can talk to ghosts and hidden spirits kept in a separate phase, and an ally standing beside it shares the sight. | Helpful | — | aura, lua | Shadow + Mind + Light | GA Spirit Sight; MA Shared Sight |

### F. Mind and social (chat, emotes, factions, NPC attitudes)

Effects that run on chat lines, emotes, sides, moods and how creatures and NPCs treat the unit.

| # | Effect | State (one sentence) | Helpful/Harmful/Both | Ward form | Feasible as | Essence recipe idea | Sources |
|---|---|---|---|---|---|---|---|
| F1 | ★ Two-Coloured Hat | Enemies on one side of the unit see a red figure and those on the other see blue, and foes on opposite sides start fighting each other. | Helpful | Same Hat: confusion and infighting effects cannot touch you | lua | Mind + Chaos + Light | PF Two-Coloured Hat |
| F2 | Satire Blisters | The target blisters each time an enemy aims a mocking emote at it. | Harmful | Praise-Song: friendly emotes aimed at you heal a little | lua | Sound + Heat + Mind | PF Satire Blisters |
| F3 | Yuki-onna's Secret | The unit is untouchable by cold while it stays silent, and speaking in chat breaks it with a frost burst. | Both | — | lua | Cold + Sound + Law | PF Yuki-onna's Secret |
| F4 | ★ Susto | A sudden fright knocks the unit's spirit out: it drifts nearby as a wisp, and the unit is listless until it walks into it. | Harmful | Rooted Soul: fear cannot dislodge your spirit, and fear effects end early | lua | Mind + Shadow + Void | PF Susto |
| F5 | Lotus Forgetting | The unit loses the way home, so hearth and teleport abilities fail, but it is serene and immune to fear. | Both | — | aura, lua | Mind + Space | PF Lotus Forgetting |
| F6 | Borrowed Allegiance | The unit believes it belongs to the side of the last creature it hit and fights for that side. | Harmful | Known Self: faction swaps on you fail | lua | Mind + Chaos | CO Borrowed Allegiance |
| F7 | Forgotten Side | The unit forgets which side it is on: it cannot attack or be attacked by anyone. | Both | — | lua | Mind + Void | CO Forgotten Side |
| F8 | Forgotten Toy | The target becomes a toy that its own party forgets: it drops off party frames and must obey the brewer. | Harmful | Remembered: you cannot be removed from your group or charmed | aura, client | Mind + Void + Chaos | MA Forgotten Toy |
| F9 | Changeling Swap | The target is whisked away and a fey double with reversed loyalties fights for the brewer in its place, then they swap back. | Harmful | Cold Iron: you cannot be swapped, copied or replaced | lua | Chaos + Mind + Space | PF Changeling Swap; MA Changeling |
| F10 | Angel Fall | Everyone in the area swaps appearances at random, so no one can tell who is who. | Both | True Face: you keep your own look | aura, lua | Mind + Chaos | NO Angel Fall |
| F11 | Common Tongue | Everyone in the area understands every language, the other faction's included, and spoken lies are flagged. | Both | — | client | Mind + Sound + Light | CO Common Tongue |
| F12 | ★ Word-Spirit | Lines the unit says about itself come a little true: "I'm fine" heals, "I'm doomed" hurts. | Both | — | lua | Sound + Fate + Mind | MA Word-Spirit |
| F13 | ★ Forbidden Words | The unit is bound by a secret: typing certain words, or the brewer's name, in chat makes an unseen hand squeeze its heart. | Harmful | Loose Tongue: chat-triggered curses on you are ignored | lua | Sound + Law + Shadow | NO Forbidden Words |
| F14 | Deepest Fear | The target is held rooted and silent until it says in chat what it fears most. | Harmful | — | lua | Mind + Sound + Cold | MA Deepest Fear |
| F15 | Recited Verse | Chat lines containing certain words fire small spells: a word for light, one for wind, one for silence. | Helpful | Deaf Ear: verse effects cannot target you | lua | Sound + Mind + Light | NO Recited Verse |
| F16 | Summoned by Verse | Whatever line the unit types in /say summons a short-lived imaginary ally whose strength scales with the line's length. | Helpful | — | lua | Sound + Mind + Light | CO Summoned by Verse |
| F17 | Backward Name | The state lasts until the unit types its own name backwards in chat. | Harmful | — | lua, client | Law + Chaos + Sound | CO Backward Name |
| F18 | True-Name Seal | The target cannot die until someone types its true name, unscrambled from clues. | Both | — | lua | Law + Mind + Light | MA True-Name Seal |
| F19 | Garbled Tongue | The unit's chat comes out slurred and hiccuping, backwards, or as a cipher that everyone else sees scrambled. | Harmful | — | client | Sound + Chaos | GA Slurred Speech; CO Cipher Mouth |
| F20 | Verse Tongue | The unit's chat messages come out as rhyming couplets or haiku. | Both | — | client | Sound + Mind | GA Verse Tongue |
| F21 | Barbed Tongue | Now and then the unit shouts an insult in chat that lowers nearby allies' damage for a moment. | Harmful | — | lua | Sound + Mind + Decay | GA Barbed Tongue |
| F22 | Voice Thief | Creatures in the area repeat party members' recent words to lure the target away from its group. | Harmful | — | lua | Sound + Mind + Shadow | MA Voice Thief |
| F23 | Rust Voice | Anyone who speaks in the area spreads rust and slowness around them; only silence stops it. | Harmful | — | lua | Sound + Decay | MA Rust Voice |
| F24 | Wordless Shield | The unit cannot chat or emote, but attacks on nearby allies count as messages to it and are absorbed. | Helpful | — | lua | Sound + Void + Blood | MA Wordless Shield |
| F25 | Comic Relief | While the unit keeps doing joke emotes, damage it takes becomes harmless slapstick; stopping ends the effect. | Helpful | — | lua | Chaos + Sound | MA Comic Relief |
| F26 | Applause Power | The unit grows stronger for each cheer or prayer emote from nearby players and fades when ignored. | Helpful | — | lua | Light + Sound | MA Applause Power; MA Worship-Fed |
| F27 | Small God | The effect grows stronger for each nearby player who is targeting the unit or has it in view. | Helpful | Unbeliever: effects powered by attention weaken near you | lua | Mind + Light + Fate | PF Small God; NO Constellations' Gaze |
| F28 | Witnessed | The unit's spells are weaker for each other unit that can see it. | Harmful | Quiet Craft: your spells grow stronger the fewer witnesses there are | lua | Mind + Shadow + Law | TT Witnessed |
| F29 | Muscle Mystery | Each time the unit stands still and flexes (emote), a small piece of the world bends its way: a trap disarms, a door opens or the next hit bursts. | Helpful | — | lua | Motion + Mind + Chaos | CO Muscle Mystery |
| F30 | Sanity Leak | Units near the target slowly lose a sanity meter (or mana and reason), and at empty they pick targets at random or attack their own side. | Harmful | Ironmind: your meter cannot drop, or the drain stops at zero without turning you | lua, client | Mind + Shadow + Void | CO Sanity Leak; NO Brain Scorcher |
| F31 | Madness Field | Around the unit the world warps into a fever landscape, and harmless phantoms of each enemy's fears draw their attacks. | Both | Sane Ground: you see and fight normally inside any madness | client, lua | Mind + Chaos + Storm | CO Madness Field |
| F32 | Haunted Smoke | Smoke in the area carries the last feeling of those who died there, and walking through it gives that feeling (rage, fear, grief) as a state. | Both | — | lua, client | Mind + Shadow + Time | CO Haunted Smoke |
| F33 | Itcher | Each unit in the area rolls a random emotion: rage (attacks nearest), panic (flees), gloom (no regeneration) or nosebleed (bleeds). | Harmful | Stoic: emotion rolls skip you | lua | Mind + Chaos + Blood | NO Itcher |
| F34 | Creeping Dread | A dread state cancels contentment-type buffs and turns into despair unless a joyful effect counters it in time. | Harmful | Contentment: dread cannot take hold | lua | Mind + Shadow + Time | GA Creeping Dread |
| F35 | Dread Gauge | Hits and enemy crits fill a horror meter, and when it fills the unit tests its resolve and gains either an affliction or a virtue. | Both | — | lua, client | Mind + Fate | GA Dread Gauge |
| F36 | Rage Meter | A hidden meter fills with every miss, hit taken and slight, and at 100% the unit erupts into a huge power state. | Helpful | — | lua, client | Mind + Heat + Blood | MA Rage Meter |
| F37 | Orsted's Revulsion | Every creature dislikes the unit: vendors overcharge or refuse, guards and quest givers turn cold or hostile, neutral beasts attack, but hostile creatures sometimes flinch away in dread. | Both | Silver Tongue: vendor prices drop and grudges are forgiven | lua | Shadow + Mind + Law | NO Orsted's Revulsion; GA Off-Putting; GA Outlaw Mark |
| F38 | Witch's Scent | The unit reeks: beasts, spirits and every enemy in a wide radius prefer it as a target, while undead and cultists treat it as kin. | Both | Scent Mask: forced-preference targeting cannot land on you | lua | Shadow + Decay + Blood | NO Witch's Scent; MA Spirit Bait; GA Shabriri Howl |
| F39 | Beast Calling | Beasts nearby turn friendly, heel and come to the unit's aid; harming one breaks the call for all. | Helpful | Wild Heart: beasts in the area cannot be charmed or tamed, or they single you out | lua | Life + Mind + Sound | PF Beast Calling; GA Herd Musk; CO Wolf Kin |
| F40 | Haint-Speaker | Ghosts and restless dead nearby will not attack the unit and can be told to stand aside, and undead cannot come within a set radius. | Helpful | Unwelcome: spirits and undead treat you as their first enemy | aura, lua | Shadow + Light + Sound | CO Haint-Speaker; GA Undead Repulse |
| F41 | Spirit Bargain | Summoned spirits act only if the unit asks properly (the right emote or words), and their willingness follows a shifting mood. | Both | — | lua | Sound + Shadow + Fate | NO Spirit Bargain |
| F42 | Against Conscience | Anyone who targets the bearer is pushed to act against its role: healers lash out, tanks back off. | Helpful | — | lua | Mind + Chaos + Law | MA Against Conscience |
| F43 | Divine Punishment | Anyone who builds hostility toward the unit while it can see them collapses, harder the more threat they hold. | Helpful | Feigned Calm: you can bear hostility without collapsing | lua | Mind + Light + Law | NO Divine Punishment |
| F44 | Paranoia | Beneficial spells from other players fail on the unit. | Harmful | Trusting: help from allies lands stronger | lua | Mind + Shadow | GA Paranoia |
| F45 | Background Extra | Enemies treat the unit as a nameless bystander, lose interest unnaturally fast and ignore it until it deals damage or heals. | Helpful | Spotlight: you are always noticed first | lua | Mind + Shadow + Void | NO Background Extra; TT Forgettable |
| F46 | Hidden Mana | The unit's level and health look lower to others: weak monsters attack it eagerly and strong ones ignore it. | Both | — | client, lua | Mind + Shadow | MA Hidden Mana |
| F47 | Two-Mouth Herb | Two players who eat at the same moment both get a large buff; if one is late, both get sick. | Helpful | — | lua | Life + Blood + Time | MA Two-Mouth Herb |
| F48 | Ravenous Hunger | The unit loses health every few seconds unless it is eating or drinking, and creatures near it stop to eat corpses instead of fighting. | Harmful | Feast: eating or drinking restores double while it lasts | lua | Blood + Decay + Life | TT Ravenous Hunger |
| F49 | Guide's Lantern | Ghosts and undead the unit touches are laid to rest and leave the fight instead of dying. | Helpful | — | lua | Light + Shadow + Law | CO Guide's Lantern |

### G. Time and fate

Timers, stasis, inversion of time, luck, prophecy and wagers.

| # | Effect | State (one sentence) | Helpful/Harmful/Both | Ward form | Feasible as | Essence recipe idea | Sources |
|---|---|---|---|---|---|---|---|
| G1 | ★ Time Fault | Time runs backward in the area: damage over time heals and healing over time hurts. | Both | Straight Time: your periodic effects cannot be inverted | lua | Time + Chaos + Life | PF Time Fault |
| G2 | ★ Timeless | Every timer on the unit (or on everyone in the area) freezes: buffs, debuffs, cooldowns and damage over time; the sleep version keeps it asleep until a large hit wakes it. | Both | Kept Sleeper: a sleeping ally takes no damage and resumes later with everything intact | lua | Time + Cold | GA Timeless; PF Elfland Hour; TT Frozen Hourglass Sleep |
| G3 | ★ Ripening | Every effect on the target ages to its end at once: buffs expire and damage over time ticks out in one go. | Both | — | lua | Time + Decay + Life | MA Ripening |
| G4 | Encystment | The unit is sealed outside the world as a stone, a cyst or a heap of living pieces: it cannot act or be harmed, its timers pause, and it returns where it was. | Both | Unsealing: you are immune to banish, imprison and stasis | aura | Time + Earth + Void | PF Encystment; TT Stasis Shell; CO Granite Overdose; MA Living Dismantle |
| G5 | Unchanging | Nothing about the unit can change, no damage, no healing, no effects added or removed, though it can still act; it breaks if its bound keeper ally dies. | Both | — | lua | Time + Law + Cold | MA Frozen Numbers; NO Lion's Stilled Heart |
| G6 | ★ Stopped Clock | Everything within range freezes in place, creatures and their projectiles alike, except the unit itself. | Helpful | — | aura, lua | Time + Cold + Void | GA Stopped Clock |
| G7 | Digitalis Pulse | Every periodic effect on the unit, harmful or healing, ticks half as often for double the amount. | Both | — | lua | Time + Life | PF Digitalis Pulse |
| G8 | Dawdle | Each of the unit's actions, instant ones included, may go off a second or two late. | Harmful | — | lua | Time + Mind | GA Dawdle; TT Hesitation |
| G9 | Clockwork Limit | After every twelfth ability cast by anyone nearby, combat freezes for a moment and enemies grow stronger. | Harmful | — | lua | Time + Law | GA Clockwork Limit |
| G10 | Overtime | The effect is weak at first and surges to full strength after a minute of fighting or after server dusk. | Helpful | — | lua | Time + Heat | MA Overtime |
| G11 | Planetary Hour | The effect's strength rises and falls with the server clock, the planetary hour, the weekday or a holiday. | Both | — | lua | Time + Fate | PF Planetary Hour; CO Calendar Charm |
| G12 | Paradox Unmake | The target's last action is undone at even odds: either its last spell is refunded and put back on cooldown, or its last damage taken is reversed. | Both | Kind Undo: only the "undo last damage taken" branch | lua | Time + Fate + Chaos | TT Paradox Unmake |
| G13 | ★ Tarot Spread | Three cards (or one floating line) announce events that will happen to the unit in the next seconds, and the server makes them come true. | Both | — | lua, client | Fate + Time + Light | CO Tarot Spread; MA Written Fate |
| G14 | Riddle Prophecy | The unit receives a four-line riddle about its next minute; acting on its advice grants a buff, ignoring it does nothing. | Helpful | — | client, lua | Fate + Mind | MA Riddle Prophecy |
| G15 | Envious Eye | Each time fortune favours the unit (a crit, a killing blow, a new buff) it takes a sting of damage. | Harmful | Nazar: the next harmful effect aimed at you shatters the charm instead | lua | Fate + Mind + Shadow | PF Envious Eye |
| G16 | Coincidence Road | Every few seconds a small lucky accident happens near the unit: an enemy trips, a trap fires early, a door swings open, a coin drops. | Helpful | Coincidence-Proof: random procs against you roll twice and keep the worse | lua | Fate + Chaos | CO Coincidence Road |
| G17 | Pursuer's Calamity | Anyone who moves toward or touches the bearer with hostile intent suffers small calamities: trips, falling debris, spells veering off. | Helpful | Chaser's Curse: the target suffers those calamities whenever it chases anything | lua | Fate + Earth + Chaos | MA Pursuer's Calamity; MA Touch Misfortune |
| G18 | Invited Ruin | Enemies near the unit hurt themselves when they miss it. | Helpful | — | lua | Fate + Storm + Shadow | CO Invited Ruin |
| G19 | ★ Collateral Luck | When the unit would be hit or suffer bad luck (a crit taken, a failed roll), a random friend within 8 yd sometimes takes it instead. | Both | Bad Company Charm: you are never chosen as the friend who pays | lua | Fate + Shadow + Blood | CO Collateral Luck; MA Bad Luck Shunt |
| G20 | Luck Thief | The unit's crits, dodges and procs are stolen and happen for the brewer instead. | Harmful | Lucky Charm: your luck cannot be stolen or rerolled | lua | Fate + Light + Shadow | CO Luck Thief |
| G21 | Coinflip Fate | Every chance roll for the unit (crit, dodge, proc, gear wear) is rolled twice and the worse result kept. | Harmful | Lucky Star: roll twice and keep the best | lua | Fate + Law | GA Coinflip Fate; NO Misfortune Mark |
| G22 | Coin Fate | Every attack by or against the unit either crits or misses, nothing in between. | Both | Own Coin: only your own attacks are coinflips | lua | Fate + Chaos | TT Coin Fate |
| G23 | Probability Lean | Random outcomes around the unit lean its way, with better procs, but its enemies' crits rise too. | Both | — | lua | Fate + Chaos | TT Probability Lean |
| G24 | Fixed Outcome | All random variance in the unit's damage and healing is locked at maximum, but it can never crit. | Helpful | — | lua | Fate + Law | NO Fixed Outcome |
| G25 | Possible Blade | Each melee swing also lands its other possible outcomes (a hit, a crit, a glancing blow) at a fraction of their strength. | Helpful | Collapsed Odds: attacks against you cannot crit or glance; every hit rolls the average | lua | Fate + Mind + Storm | PF Possible Blade |
| G26 | Inevitable | Whatever last happened to the unit (crit, dodge, miss) happens again the next time. | Both | — | lua | Fate + Time | MA Inevitable |
| G27 | Banked Miracles | Small lucky moments (dodges, crits) are saved, and at low health they cash out into one guaranteed survival. | Helpful | — | lua | Fate + Life + Time | MA Banked Miracles |
| G28 | Slot Weapon | On entering combat, or on every hit, a slot machine rolls: one of nine bonuses sticks until used, and a jackpot grants minutes of near-undying regeneration. | Both | — | lua | Fate + Chaos | MA Slot Weapon; MA Jackpot Roll |
| G29 | The Collector | The target is bound to a wager announced on application ("you land the next 3 hits"), and if it loses, a collector spirit takes a buff, a consumable charge or coin. | Both | House Edge: you win every tie and draw on your wagers | lua | Fate + Law | MA The Collector |
| G30 | Probability Debt | The unit wields great power, but each use adds probability debt, and crossing the limit fires a random backlash (lightning, teleport, burst). | Both | — | lua | Fate + Chaos + Storm | NO Probability Debt |
| G31 | Visitation Curse | The longer the unit stays in one place, the more hazards appear around the other people there. | Harmful | — | lua | Fate + Decay + Time | NO Visitation Curse |
| G32 | Corpse Candle | A light travels from the target to a spot on the ground, and if the target reaches that spot before the effect ends it takes huge damage. | Harmful | Lit the Way: reaching your own candle's spot fully heals you | lua | Light + Fate + Shadow | PF Corpse Candle |
| G33 | True-Named | The target's true name is known: the unit's attacks on it cannot miss or be resisted, but if the target crits the unit the knowledge flips and it gets the same edge back. | Both | Use-Name: you cannot be named, and abilities that never miss can miss you | lua | Fate + Law + Mind | PF True-Named |

### H. Rules and conditions (if X then Y)

Vows, taboos, laws over ground, trials, rhythms and stillness rules. Many are cheap to script because they are a hook plus a check.

| # | Effect | State (one sentence) | Helpful/Harmful/Both | Ward form | Feasible as | Essence recipe idea | Sources |
|---|---|---|---|---|---|---|---|
| H1 | Geas | The unit is bound by a random taboo it is shown (never move backward, never repeat an ability, only hit your last attacker, do not cast fire), and each breach hurts or locks one of its spells. | Harmful | Sealed Book: your spells cannot be locked | lua, client | Law + Fate + Mind | PF Geas; TT Oathbound; MA Broken Rule, Lost Word; MA Chain Vow |
| H2 | ★ Sworn Motto | The unit declares its own vow (never retreat, never block, never heal) and grows stronger while it keeps it; breaking it stuns. | Helpful | — | lua | Law + Mind + Heat | CO Sworn Motto |
| H3 | Book of Ritual | Three of the unit's abilities are shown in order; using them in exactly that order builds a large stacking buff, and breaking the order dazes it. | Both | — | lua, client | Law + Mind + Time | PF Book of Ritual |
| H4 | ★ Arbiter's Law | A written prohibition rolled at random rules the area (no fire, no running, no healing), and anyone who breaks it is punished. | Both | Diplomatic Immunity: you ignore area laws | lua | Law + Fate | NO Arbiter's Law |
| H5 | ★ Courtroom | The target is tried for a recent "crime" (killed a neutral, looted a corpse); guilty means an ability is confiscated, and a repeat offence summons an executioner's blade. | Harmful | Acquittal: you are immune to confiscation and lock-out effects | lua | Law + Light + Mind | MA Courtroom |
| H6 | ★ Commandments | Statues in the area demand a gesture (kneel, cheer, bow) at set moments, and anyone who does not perform the right emote is punished. | Both | — | lua | Law + Sound + Earth | NO Commandments |
| H7 | ★ Scenario Clause | The area states a task and a timer (kill one creature in a minute, stay still for ten seconds), and failure punishes everyone inside. | Both | — | lua | Law + Time + Fate | NO Scenario Clause |
| H8 | Penalty Quest | The unit must finish a set goal in time: success pays a reward, failure throws it into a survival arena. | Both | — | lua | Law + Space + Fate | NO Penalty Quest |
| H9 | First Blow Law | Inside the area whoever attacks first is flagged as fair prey for everybody, while units that only retaliate are protected. | Both | — | lua | Law + Light | NO First Blow Law |
| H10 | Majority Rule | Every few seconds the side with more units inside the area is strengthened and the outnumbered side weakened. | Both | Dissenter: you are never counted | lua | Law + Mind | NO Majority Rule |
| H11 | Law Domain | Inside the area only the brewer's element works at normal cost; every other school costs double. | Both | — | lua | Law + Earth | NO Law Domain |
| H12 | ★ Three-Thought Limit | The target can hold only three active effects at once; each new one pushes out the oldest, good or bad. | Harmful | Unforgetting: your effects cannot be dispelled or pushed out | lua | Law + Mind + Void | MA Three-Thought Limit |
| H13 | Folded in Fear | The first time the target shows a "tell" (drops below 30%, turns to flee, pops a defensive) it is folded into a paper slip, banished and untouchable for a few seconds. | Harmful | Poker Face: your tells are hidden, so low-health and fear triggers ignore you | lua, aura | Law + Mind + Shadow | MA Folded in Fear |
| H14 | Answer Missile | The target answers a yes/no question about its intent (fight or flee?), and each action that contradicts the answer grows a missile that then strikes it. | Harmful | — | lua, client | Law + Mind | MA Answer Missile |
| H15 | Life or Death | The target faces a question, and if it shows fear (flees or pops a defensive) within a few seconds, part of its max health is taken and given to the bearer. | Harmful | — | lua | Law + Blood + Mind | MA Life or Death |
| H16 | Three Truths Lock | The curse can only be removed by someone who has learned three facts about its source. | Harmful | — | lua, client | Law + Mind + Light | MA Three Truths Lock |
| H17 | Bound Hex | The effect cannot be dispelled and ends early only if whoever applied it dies. | Harmful | Hex Mirror: trying to remove a curse on you kills its caster first | lua | Law + Shadow | MA Bound Hex |
| H18 | Quiz Rule | The unit gains one buff per damage school, and whenever an enemy near it uses a school, the matching buff vanishes. | Helpful | — | lua | Law + Mind | CO Quiz Rule |
| H19 | Sage Range | The unit's abilities only work within 20 yd of one chosen ally and fizzle beyond it. | Both | — | lua | Law + Blood + Space | CO Sage Range |
| H20 | ★ Acting Digestion | A role brew reaches full strength only as the unit acts its role (a Hunter brew through attacks, a Spectator brew by lurking unseen), and acting against the role fills a loss-of-control meter. | Both | — | lua | Law + Mind + Chaos | NO Acting Digestion |
| H21 | Storybook Roles | Everyone in the cloud is cast as a fairy-tale role (Wolf, Hunter, Grandmother) and gains power only while acting it out. | Both | — | lua, client | Law + Mind + Chaos | MA Storybook Roles |
| H22 | Self-Belief | The unit's power rises while it acts heroically (facing a stronger foe, standing in front of allies) and falls when it retreats. | Helpful | — | lua | Heat + Mind + Law | MA Self-Belief |
| H23 | Solitary Vigil | The unit grows stronger the farther it is from any ally. | Helpful | Kinship: you grow stronger per nearby ally | lua | Mind + Space | GA Solitary Vigil |
| H24 | Kappa's Dish | The unit is very strong while the water on its head stays full, and jumping, being knocked back or bowing spills it and leaves it weak. | Both | — | lua | Cold + Law + Life | PF Kappa's Dish |
| H25 | Vain Fox | The unit's next attack is a huge fox bite, but the fox only answers if the unit's face is showing (helmet hidden). | Helpful | — | lua | Life + Light + Law | MA Vain Fox |
| H26 | Food Honor | The unit's food and drink work only if consumed properly (bow or pray, then sit still); rushed eating spoils them. | Both | — | lua | Law + Life | MA Food Honor |
| H27 | ★ Unstained | While the unit carries no other brew effect it takes much less damage; any second effect breaks the bonus. | Helpful | — | lua | Law + Earth + Light | GA Unstained |
| H28 | Stillness Armor | While the unit neither moves nor acts it cannot be harmed, or gains a huge defence bonus, and the protection drops the moment it moves. | Helpful | Statue Fault: the target takes double damage whenever it stands still | aura, lua | Earth + Law + Time | MA Stillness Armor; TT Rooted Circle |
| H29 | ★ Fastest Thing Dies | An apparition in the area always chases whatever is moving fastest, the bearer included, so standing still is the only safe move. | Harmful | Leashed Hunter: the apparition only chases the fastest enemy of the bearer | lua | Motion + Shadow + Law | MA Fastest Thing Dies |
| H30 | ★ Framed | Anything standing still in the area for three seconds becomes part of a painting, frozen until struck. | Harmful | Unframed: you cannot be frozen into a scene | lua, client | Law + Time + Mind | CO Framed |
| H31 | The Silence | Units that stay idle in the area, neither moving nor acting, slowly fade out of the world, taking stacking damage and turning transparent. | Harmful | Noise of Living: each action you take briefly shields you | lua, client | Void + Shadow + Sound | PF The Silence |
| H32 | Heartbeat Drum | The unit regenerates only while it keeps acting on a steady rhythm, about one ability every couple of seconds. | Helpful | — | lua | Life + Sound + Time | GA Heartbeat Drum |
| H33 | On the Beat | The unit's attacks land only on the beat of a tune, which slows fast attackers and helps slow ones. | Both | — | lua, client | Sound + Time | CO On the Beat |
| H34 | Endless Rave | Allies in the area share one stamina pool and never tire, but they can only move in time with the beat. | Both | Wallflower: you cannot be pulled into shared pools or rhythms | lua, client | Sound + Blood + Motion | CO Endless Rave |
| H35 | Constellation Order | Marked units carry stars, and each can only approach or hit the next star in the sequence; trying the wrong one pushes it away. | Harmful | — | lua, client | Law + Light + Space | MA Constellation Order |
| H36 | Color Tag | A colour is named, and for a while only units wearing or marked with that colour take damage. | Both | — | lua, client | Law + Light | MA Color Tag |
| H37 | High Ground Tag | In the area whoever stands higher deals more damage and takes less. | Both | — | lua | Earth + Law | MA High Ground Tag |
| H38 | Thousand Dreamers | The effect grows a tier stronger for every two allies within 30 yd who carry the same state. | Helpful | — | lua | Mind + Blood | CO Thousand Dreamers |
| H39 | Many Gods' Prayer | Each different spell school the unit uses adds a stacking blessing; using a school twice in a row wipes them, and using every school in a row releases a burst followed by exhaustion. | Helpful | — | lua | Light + Law + Chaos | NO Many Gods' Prayer |
| H40 | First Attempt | The first use of each ability always hits and crits, while every repeat is weaker and may fizzle at the end of the cast. | Helpful | Certainty: repeats grow stronger and first tries fail | lua | Fate + Mind + Law | NO First Attempt; PF Mockra Doubt |
| H41 | Curiosity Feed | Each time the unit uses a buff, nearby enemies grow stronger. | Harmful | — | lua | Mind + Chaos | GA Curiosity Feed |
| H42 | Progress Seal | The target cannot gain any new stacks, buffs or ramp-ups while sealed. | Harmful | — | lua | Law + Void | NO Progress Seal |
| H43 | Ink Glyph | A strong buff glyph is inked on the unit, but it breaks if anything sharp strikes it. | Helpful | — | lua | Law + Light | MA Ink Glyph |
| H44 | Battle-Cry Key | The effect stays dormant until the unit shouts a chosen word in chat, then runs at full power for 60 s. | Helpful | — | lua | Sound + Storm | CO Battle-Cry Key |
| H45 | Underdog Banner | Allies near the bearer get bigger buffs the weaker they are compared with the enemy they face. | Helpful | — | lua | Light + Law + Blood | MA Underdog Banner |
| H46 | Author's Note | The brewer rewrites a creature type's lore for the duration, making all of that type in the area weak to one chosen school. | Harmful | Canon: your weaknesses cannot be rewritten | lua | Law + Mind | NO Author's Note |

### I. Transformation and body

Shapes, body parts, borrowed traits and growth.

| # | Effect | State (one sentence) | Helpful/Harmful/Both | Ward form | Feasible as | Essence recipe idea | Sources |
|---|---|---|---|---|---|---|---|
| I1 | Swollen Toe | One of the unit's feet balloons: it moves slower, but each footstep thumps the ground and staggers adjacent enemies. | Both | — | lua | Earth + Life + Chaos | PF Swollen Toe |
| I2 | Otter's Forgetting | The unit takes a beast form with strong bonuses, but every 10 s one of its own abilities greys out as it forgets it was human; leaving early restores them. | Both | Remembered Self: you cannot be forced into any shape | lua, client | Life + Mind + Void | PF Otter's Forgetting |
| I3 | Devolution | Each stack peels the target back to an earlier form: first its strongest ability, then its armor, and finally it becomes an ooze. | Harmful | Fixed Form: you cannot lose abilities or be transformed | lua, client | Life + Time + Decay | PF Devolution |
| I4 | Moly Root | The unit cannot be transformed, and anyone who tries to transform it is transformed instead. | Helpful | — | lua | Life + Law | PF Moly Root |
| I5 | Wolfsbane | The target cannot change form, and shapeshifters are forced back to their base shape. | Harmful | — | aura | Life + Law | PF Wolfsbane |
| I6 | Moonturn | When night falls on the server clock the unit turns into a beast, stronger by night and weaker by day, and turns back at dawn. | Both | Silver Pulse: forced transformations fail on you | lua | Time + Shadow + Life | GA Moonturn; NO Moonbound Beast |
| I7 | Solve et Coagula | The unit dissolves into a puddle or a body of water that physical attacks pass through and that cannot attack physically, then reforms with a burst. | Both | Coagula: you cannot be dissolved, liquefied or turned to mist | lua, client | Cold + Life + Void | PF Solve et Coagula; TT Liquid Body |
| I8 | Rokurokubi | The unit's neck stretches so its melee reach roughly doubles, but attacks aimed at its head land as crits. | Both | — | aura, lua | Life + Space | PF Rokurokubi |
| I9 | Adze Firefly | The unit becomes a tiny glowing firefly drifting through the air, and one hit turns it back and stuns it. | Both | — | aura, client | Light + Motion | PF Adze Firefly |
| I10 | Halved | The target is split down the middle: it can use only the left or right half of its action bar and moves in hops. | Harmful | — | lua, client | Space + Law + Void | PF Halved |
| I11 | Knowing Fog | The unit becomes a drifting cloud; enemies inside it take light damage and have their buffs and cooldowns revealed to its party. | Helpful | Clear Air: clouds and fogs cannot read you | lua, client | Storm + Mind | CO Knowing Fog |
| I12 | Night Head | The unit's head detaches and flies off to bite, and if the body is moved or salted the head cannot return. | Both | — | lua | Shadow + Space | CO Night Head |
| I13 | Doorway Beast | Every time the unit passes through a doorway or portal it becomes a different animal with that animal's abilities. | Both | — | lua | Life + Space + Chaos | CO Doorway Beast |
| I14 | Beard Bloom | Hair sprouts wildly from the unit, slowly curtaining its view and slowing its casts, and enemies can grab it by the beard. | Harmful | Close Shave: your vision and casting cannot be blocked by growths | client, lua | Life + Chaos | CO Beard Bloom |
| I15 | Throwable Arm | The unit can throw its arm as a club and fights one-handed until it picks it up again. | Both | — | lua | Earth + Life + Chaos | CO Throwable Arm |
| I16 | Shape Warp | The target's body is kneaded into a random creature shape (re-rolled every few seconds in the wild version) with shuffled stats and that creature's basic attack. | Harmful | Shape Anchor: you cannot be transformed, and the next attempt rebounds on its caster | aura, lua | Chaos + Life + Decay | MA Shape Warp; GA Shapeslip |
| I17 | Age Shift | The target's age shifts, or it grows younger while it stands in the brew's pool: young is small, quick and weak, old is slow, frail and full of mana. | Both | Rewound Wounds: your debuff durations tick backward twice as fast | aura | Time + Life | MA Age Shift; MA Shrinking Years |
| I18 | Unzipped | The target's body comes apart into zipped segments in a line: attacks pass through the gaps (a big dodge), but it cannot cast. | Both | — | aura | Space + Motion | MA Unzipped |
| I19 | ★ Gilded Curse | The target slowly turns to gold from the feet up, slowed, then rooted, then a statue, and if killed while gilded it drops coin. | Harmful | Gilded Skin: your skin hardens to gold, armor up, speed down | aura, lua | Earth + Light + Fate | MA Gilded Curse |
| I20 | Spreading Stone | Stone creeps from the point of contact until the unit is a statue; allies can scrape it off by interacting, and acid or decay damage reverses it. | Harmful | Fleshform: immune to petrifying and slowing | lua | Earth + Time | MA Spreading Stone; GA Slow Stone |
| I21 | Wish-Shape | The target's body slowly reshapes toward what it does most: casters grow mana, runners grow speed, fighters grow arms. | Both | — | lua | Life + Mind + Chaos | MA Wish-Shape |
| I22 | Skin Glyph | A glyph drawn on the body reshapes it (wings, claws); no dispel removes it, only washing it off with water. | Both | — | lua | Life + Law + Cold | MA Skin Glyph |
| I23 | Severed Nerve | The struck limb stops obeying but still hurts: a hit arm cannot attack, a hit leg cannot walk. | Harmful | — | aura | Decay + Mind | MA Severed Nerve |
| I24 | Restriction Trade | The unit cannot cast spells or use items but gets huge physical strength and senses, and if overdone it lashes out at the nearest creature of any side. | Both | Spirit Trade: the reverse, no weapon attacks but much stronger spells | aura | Life + Law + Heat | MA Restriction Trade; GA Honeyed Rage |
| I25 | Lost Control | The unit mutates into a monstrous form with greater stats but turns hostile to its own allies. | Harmful | Anchored Self: you cannot be driven out of control | aura, lua | Chaos + Mind + Decay | NO Lost Control |
| I26 | Dragon-Blood Awakening | Each time the unit takes fire damage it rolls a random draconic trait (scales, heat breath, wing glide) for a while. | Helpful | — | lua | Heat + Life + Chaos | NO Dragon-Blood Awakening |
| I27 | Wild Mutation | The unit gains one random temporary mutation from a table of good and bad ones (extra limb attack, gills, slow skin, frail bones). | Both | Stable Form: mutations cannot take hold | lua | Chaos + Life | GA Wild Mutation |
| I28 | Slime Doom | A countdown runs on the unit, and at zero it turns into a slime creature unless fire damage burns the taint out first. | Harmful | — | lua | Decay + Time + Heat | GA Slime Doom |
| I29 | Rain-Kin | The unit grows webbed hands and gills: fast swimming and water breathing, but on dry land its breath drains and it dries out and takes damage. | Both | Endless Breath: you never need air anywhere | lua, client | Cold + Life | MA Rain-Kin; GA Dry Gills |
| I30 | ★ Paper Body | The unit turns paper-thin: hits from the sides miss, but hits from the front or back deal triple. | Both | — | lua, client | Space + Law | TT Paper Body |
| I31 | Boneless | The unit's body goes rubbery: it slides free of roots and snares but cannot hold a weapon. | Both | Supple: immune to roots and snares only, weapons kept, shorter duration | aura | Life + Motion | TT Boneless |
| I32 | Unlocked Self | The unit can open locks without keys, but it is opened too and takes extra damage. | Both | Sealed: locks stay shut and your defences rise | lua | Space + Void | GA Unlocked Self |
| I33 | Unmaking Hand | The unit's hand can only take things apart: it breaks shields, traps and gear durability but cannot heal or build. | Both | — | lua | Decay + Earth + Void | MA Unmaking Hand |
| I34 | Kin Disguise | The unit wears the shape of a chosen creature or of its last kill, and that creature's kind treats it as one of their own until it attacks. | Helpful | — | aura, lua | Mind + Shadow + Life | GA Kin Disguise; NO Mimic Hide; TT Borrowed Face |
| I35 | Analeptic Feast | Eating a fresh corpse the unit helped kill grants one of that creature's abilities or auras for a short time, and grafting a part from it adds a bonus. | Helpful | Undigestible: allied corpses cannot be eaten or raised | lua | Blood + Decay + Mind | PF Analeptic Feast; NO Predator's Gut; MA Rot and Renew |
| I36 | Stitched Borrowing | The unit grafts on one ability of the last creature type it killed and loses one of its own until the state ends. | Both | — | lua | Decay + Life + Chaos | CO Stitched Borrowing |
| I37 | Borne's Absorption | Critters, totems and small summons the unit touches are absorbed, each granting one of their traits for a short time. | Helpful | — | lua | Life + Blood | PF Borne's Absorption |
| I38 | Field Borrower | The unit takes on a trait of the nearest beast (wolf speed, turtle shell, bat hearing), updating as it moves. | Helpful | Unborrowable: no one can copy traits from you | lua | Life + Space | CO Field Borrower |
| I39 | Evolving | The unit gains a stack of power every time a stronger creature comes near it. | Helpful | — | lua | Life + Chaos | TT Evolving |
| I40 | Pain Engine | The unit grows bigger and stronger the more damage it has taken, recently or in total, but hurts itself a little each second. | Helpful | — | aura, lua | Blood + Heat + Life | CO Pain Engine; MA Wounded Growth; TT Scar Ink |
| I41 | Crisis Engine | The unit's power rises with how precarious it is, counting each enemy targeting it and each harmful effect ticking on it. | Helpful | Steady State: enemies lose power for each harmful effect on them | lua | Storm + Chaos + Blood | PF Crisis Engine |
| I42 | Hungry Strength | The unit's strength rises with hunger (time since its last food buff) and drops once it eats. | Helpful | — | lua | Blood + Life | MA Hungry Strength |
| I43 | Rider on the Back | A corpse clings to the unit: no mounts and no jumping, but fear finds no grip, and it falls off only at a graveyard or when time runs out. | Both | — | lua | Decay + Earth + Law | CO Rider on the Back |

### J. Area and surface

Ground effects, clouds, zones with their own physics, and surfaces that react with each other (wet + storm, oil + fire, water + cold).

| # | Effect | State (one sentence) | Helpful/Harmful/Both | Ward form | Feasible as | Essence recipe idea | Sources |
|---|---|---|---|---|---|---|---|
| J1 | Verdant Sprout | Anyone wet in the area, from swimming, rain or a water splash, sprouts vines that root and bind. | Harmful | Wet Bloom: getting wet heals you instead | lua | Life + Cold + Earth | PF Verdant Sprout |
| J2 | ★ Drenched | The unit is soaked: burning goes out and fire hurts less, but lightning hurts double and chains, and frost freezes it solid at once. | Both | Waterproof: you cannot be soaked | lua | Cold + Storm + Life | GA Drenched |
| J3 | Charged Puddle | Water or blood on the ground is electrified and briefly stuns anyone who steps in. | Both | Grounded: lightning cannot chain into or through you | lua | Storm + Cold | GA Charged Puddle |
| J4 | Swamp-Gas Blood | Each wound the unit takes leaks flammable gas or slick oil that lingers, slows walkers, and explodes or burns when fire touches it. | Both | — | lua | Heat + Decay + Blood | GA Swamp-Gas Blood; GA Oil Blood |
| J5 | Cursed Flame | Fire on this ground or unit cannot be put out by water, only by a holy effect. | Harmful | Blessed Ground: fire here heals allies rather than burning them | lua | Heat + Shadow + Law | GA Cursed Flame |
| J6 | Rime Halo | Every few seconds a frost pulse freezes water surfaces into walkable ice and briefly locks adjacent enemies. | Helpful | — | lua | Cold + Earth | GA Rime Halo |
| J7 | Slime Spittle | The unit coughs slime puddles where it walks, and anyone crossing them skids and may fall. | Both | Sure-Footed: you never slip on any surface | lua | Decay + Motion + Cold | GA Slime Spittle |
| J8 | Liquefaction | The ground around the unit turns to mud: everyone else in it is slowed while the unit's footsteps are hushed. | Helpful | Sure-Footed | lua | Earth + Cold + Sound | GA Liquefaction |
| J9 | Gloo Foam | Hardening foam blobs root anything they hit, smother fire, and set into temporary platforms that can be climbed. | Both | — | lua | Earth + Cold + Law | GA Gloo Foam |
| J10 | Creeping Lichen | Lichen patches spread slowly across the ground, poisoning anyone who brushes them, and keep growing. | Harmful | — | lua | Decay + Life | GA Creeping Lichen |
| J11 | Witches' Jelly | Gear in the area rots away, and each tick a sticky debuff copies itself onto anything touching an affected unit. | Harmful | — | lua | Decay + Blood + Chaos | NO Witches' Jelly |
| J12 | Court of Rot | Around the unit food spoils, other units' healing over time stops working and animals flee. | Harmful | Selective Rot: only enemies near you lose their healing over time | aura, lua | Decay + Life | TT Court of Rot |
| J13 | Chalk Line | A drawn line, or a short row of invisible barriers, cannot be crossed by enemies, though spells and sight pass over it. | Helpful | Line-Breaker: you step over drawn lines and walls | lua | Earth + Law | PF Chalk Line; GA Forcewall |
| J14 | Intent Dome | A dome that hostile units and their projectiles cannot enter, while allies walk through freely. | Helpful | — | lua | Light + Mind + Law | NO Intent Dome |
| J15 | Sanctuary Ground | Inside the circle nobody can deal damage; whoever attacks from inside is thrown out and the circle shrinks. | Both | — | lua | Light + Law | GA Sanctuary Ground |
| J16 | Sun Truce | Nobody who can see the affected unit can attack anybody, the unit included, while it stays visible. | Both | Hostile Truce: only hostile units near the bearer are pacified | aura, lua | Light + Law | TT Sun Truce |
| J17 | Night Parade | A procession of spirits crosses the area along a line, and anyone in its path who is not crouched low is struck down. | Harmful | Bowed Head: while crouched, the parade protects you | lua | Shadow + Sound + Motion | PF Night Parade |
| J18 | Otataral Dust | All magic fails in the area: no spells can be cast and every aura is suppressed, the brewer's included, so only steel works. | Both | — | aura, lua | Void + Earth | PF Otataral Dust; NO Retribution Stone |
| J19 | Normality Haze | Inside the cloud every magical effect and exotic brew state is paused, not removed, and nobody can cast. | Both | Wild Core: magic keeps working for you inside normality zones | lua | Void + Law + Earth | GA Normality Haze; CO Enforced Normalcy |
| J20 | Dead Circle | In the area one chosen school of magic stops working entirely; fire spells fizzle, though plain heat still hurts. | Both | — | aura | Void + Law | MA Dead Circle; MA Fireless |
| J21 | Fungal Shift | Inside the area one damage school is converted into another for everyone (fire becomes frost, holy becomes shadow). | Both | Locked Humours: your damage keeps its school | lua | Chaos + Law | GA Fungal Shift |
| J22 | Disturbed Weave | Inside the area every spell is scrambled into a random school of the same cost when it finishes casting. | Both | Steady Weave: your spells keep their school | lua | Chaos + Storm + Mind | NO Disturbed Weave |
| J23 | Thin Reality | Each spell cast in the area thins the world and may tear open a small void wisp, and at a threshold something from outside comes through to attack whoever cast the most. | Harmful | Anchored: spells you cast do not thin reality, and wisps that appear serve you | lua | Void + Chaos | PF Thin Reality; TT Void Lure |
| J24 | Dead Calm | No sound carries in the area: no voiced spells, no footsteps heard, /say does not carry and creatures cannot call allies for help. | Both | — | aura, client | Sound + Void | MA Dead Calm; TT Hush Bubble |
| J25 | Moss Hush | Moss spreads on the ground where footsteps make no sound and movement never breaks stealth. | Helpful | — | lua | Life + Sound + Shadow | GA Moss Hush |
| J26 | Steam Veil | A steam or fog cloud blocks sight both ways: nobody inside can be targeted from outside or see out, and those who enter are blinded. | Both | Inner Sight: allies inside the cloud see normally | lua, client | Heat + Cold + Shadow | GA Steam Veil; TT Blinding Mist |
| J27 | Stolen Sun | The sun and every light source go out in the area: sight shrinks to a few yards, nameplates beyond fade, light abilities fail and stealth is easy. | Both | Hidden Lamp: you carry your own light and keep your light abilities | client, lua | Shadow + Void + Light | PF Stolen Sun; GA Lightless Pall; TT Lightless Halo |
| J28 | Friendly Street | The ground slowly carries allies toward its centre and lets them rest in combat, while enemies inside lose their path and wander. | Helpful | — | lua | Earth + Motion + Life | CO Friendly Street |
| J29 | Talking House | The area insults intruders and springs small hazards on enemies, warning allies before each one. | Helpful | — | lua | Earth + Mind + Sound | CO Talking House |
| J30 | Mood Colours | Coloured patches cover the ground, each giving a mood (red anger, blue sorrow, yellow cowardice). | Both | — | lua, client | Light + Mind + Chaos | CO Mood Colours |
| J31 | Patient Chill | The area cools so slowly it is harmless at first, but each minute a unit stays its frost stacks double. | Both | — | lua | Cold + Time | MA Patient Chill |
| J32 | Flower Field | A field of glowing flowers grows: allies inside cannot be feared, and fallen allies leave a lingering glow that heals. | Helpful | — | aura, lua | Light + Life | MA Flower Field |
| J33 | Cubing Field | Projectiles entering the area turn into inert cubes that drop and can be picked up for mana. | Helpful | — | lua | Earth + Space + Law | MA Cubing Field |
| J34 | Gravity Domain | Inside the area jumping is impossible, fall damage triples and projectiles drop short. | Both | Feather Bones: you ignore the heavy pull | lua, client | Earth + Law | NO Gravity Domain |
| J35 | Sloth Field | Inside the area regeneration and cooldown recovery slow down, and part of what is lost flows to the brewer. | Harmful | Diligence: your recovery cannot be stolen | lua | Decay + Time | NO Sloth Field |
| J36 | Blessed Land Tribulation | The area greatly boosts everything inside, but now and then calls down calamities scaled to the boost. | Both | — | lua | Storm + Fate + Life | NO Blessed Land Tribulation |
| J37 | ★ Meat Grinder | An invisible spot crushes the first unit to enter it, then lies dormant so the next ones pass safely. | Harmful | — | lua, client | Space + Fate + Blood | NO Meat Grinder |
| J38 | Mosquito Mange | Hidden heavy-gravity spots pin and crush units and can only be found by throwing something into them. | Harmful | Bolt Sense: you see the spots | lua, client | Earth + Void | NO Mosquito Mange |
| J39 | Comet Path | A burning sphere travels a fixed loop through the area, scorching anything on its track. | Harmful | — | lua | Heat + Motion | NO Comet Path |
| J40 | ★ Emission | When the timer ends everyone outdoors in the area takes massive damage, and only a roof saves you. | Harmful | Shelter: you survive outdoors | lua | Storm + Time + Void | NO Emission |
| J41 | Rice Drawing | Decay poisons and curses are slowly drawn out of anyone standing on the scattered rice and into the ground. | Helpful | — | lua | Earth + Life + Light | NO Rice Drawing |
| J42 | Necromist | Corpses lying inside the fog rise as shambling dead hostile to everyone. | Both | Restful Dead: corpses you touch can never rise | lua | Shadow + Decay | GA Necromist |
| J43 | Machine Hush | Mechanical creatures and engineered devices in the area shut down for the duration. | Helpful | Shielded Circuits: your trinkets and mechanical pets keep working | lua | Storm + Void | GA Machine Hush |
| J44 | Incense Riddle | The area holds layered scents, each tied to a buff: guess the right scent to get it, guess wrong and you are poisoned. | Both | — | lua, client | Mind + Fate | MA Incense Riddle |
| J45 | Fae Feast | Anyone who eats in the area is fully healed but cannot leave it until dawn. | Both | — | lua | Life + Chaos + Law | MA Fae Feast |
| J46 | Sheathed Ground | No one in the area can draw a weapon, the brewer included. | Both | — | aura | Law + Void | MA Sheathed Ground |
| J47 | Grasping Green | Every step the unit takes has a chance to snag it in vines for a moment. | Harmful | Green Guard: vines snag enemies who step next to you | lua | Life + Earth | TT Grasping Green |

### K. Summons, doubles and companions

Hunters that come for you, guardians with conditions, copies of yourself, spirits riding bodies, and raised dead.

| # | Effect | State (one sentence) | Helpful/Harmful/Both | Ward form | Feasible as | Essence recipe idea | Sources |
|---|---|---|---|---|---|---|---|
| K1 | ★ Unavoidable Follower | An unseen walker spawns far away and walks toward the target at a steady pace through every obstacle, striking hard if it arrives; teleporting only resets its distance. | Harmful | Shepherd: the walker escorts you instead and intercepts one blow when it reaches you | lua | Shadow + Fate + Time | PF Unavoidable Follower |
| K2 | Highway Hunter | A phantom chases the target at a fixed speed and drains it while touching, so the only escape is to keep outrunning it. | Harmful | Hound for Hire: the phantom chases whoever last hit you | lua | Motion + Shadow + Blood | MA Highway Hunter |
| K3 | Lingering Watcher | If the unit stays in one small area too long, a slow, unkillable ghost appears and hunts it. | Harmful | — | lua | Time + Shadow | GA Lingering Watcher |
| K4 | Hound Howl | At intervals spectral hounds or a paradox spirit appear out of nowhere and hunt the unit. | Harmful | Pack Scent: summoned hunters treat you as a packmate | lua | Shadow + Sound + Void | GA Hound Howl; TT Paradox Spirit |
| K5 | Glimmer | The unit's magic grows stronger, but it periodically draws hostile hunters who spawn and track it. | Both | Dim Mind: hunters lose your trail | lua | Mind + Shadow + Light | GA Glimmer |
| K6 | Kinslayer's Pursuit | If the unit kills a member of its own kind or faction, three spectral pursuers hound it with rising damage. | Harmful | Absolved: kin-killing marks nothing on you | lua | Shadow + Law + Blood | CO Kinslayer's Pursuit |
| K7 | Scream Made Flesh | A shade of the last creature type that killed the unit appears and hunts it for the duration. | Harmful | Faced It: you deal bonus damage to the creature type that last killed you | lua | Mind + Shadow | CO Scream Made Flesh |
| K8 | Haunting Guilt | Pale copies of the creatures the target killed in the last few minutes rise and hound it until the effect ends. | Harmful | Grave Wall: your recent kills rise as a screen that soaks hits meant for you | lua | Shadow + Mind + Time | MA Haunting Guilt |
| K9 | ★ Gebbeth Shadow | The unit's shadow peels off and hunts it: fleeing feeds it, while turning to fight and defeating it gives a large buff. | Harmful | Shadow Made Whole: your shadow fights beside you as a weak copy | lua | Shadow + Mind + Light | PF Gebbeth Shadow |
| K10 | Shadow Unstitched | The target's shadow stands up and fights as a dark copy loyal to the brewer, melting away in bright light. | Harmful | Shadow Soldier: your shadow fights for you instead | lua | Shadow + Light | TT Shadow Unstitched; CO Shadow Soldier |
| K11 | Lake Follower | A watery double trails the target, draining it, and can only be shaken off by crossing running water. | Harmful | — | lua | Cold + Life + Shadow | MA Lake Follower |
| K12 | ★ Okuri-inu | A spectral dog trails the unit and guards it, but if the unit stumbles (stunned, knocked down or falling) the dog turns on it. | Both | — | lua | Shadow + Fate + Law | PF Okuri-inu |
| K13 | Nahual Bond | A spirit animal walks with the unit and takes half its damage, but if it dies the unit takes its death pain at once. | Both | — | lua | Life + Blood | PF Nahual Bond |
| K14 | Tsukumogami | The unit's weapon wakes up and fights beside it, while the unit fights unarmed until the weapon tires. | Both | — | lua | Life + Earth + Chaos | PF Tsukumogami |
| K15 | Homunculus | A tiny copy of the unit follows it and repeats its spells at a tenth of their power, and must be fed a little of its health to stay alive. | Helpful | — | lua | Life + Blood + Mind | PF Homunculus; GA Homunculus |
| K16 | Gum Homunculus | A miniature copy of the target pops into existence wearing its face and fights for the brewer. | Helpful | Loyal Copy: the copy fights for the target and taunts its enemies | lua | Life + Mind + Chaos | TT Gum Homunculus |
| K17 | Crowd of Reflections | Flickering copies orbit the unit, and each hit aimed at it has a chance to strike and pop a copy instead. | Helpful | Unmasking: copies within 10 yd collapse and attacks always find the true body | lua | Light + Mind | CO Crowd of Reflections |
| K18 | Rain Fleet | The area fills with rain-copies of the brewer's allies; enemies attack them, and each bursts into a soaking splash that slows casting. | Helpful | Dry Sight: you can tell rain-copies and decoys from real units | lua | Cold + Storm + Mind | PF Rain Fleet |
| K19 | ★ Doomed Double | A copy of the unit appears that is fated to die in ten seconds, and until then it takes every lethal blow meant for the unit. | Helpful | — | lua | Fate + Time + Shadow | CO Doomed Double |
| K20 | Paper Substitute | The next heavy or lethal blow, or dropping to low health, swaps in a decoy while the unit appears a few steps away and fades briefly from sight; each trigger burns a reagent. | Helpful | — | lua | Space + Shadow + Law | NO Paper Substitute; GA Fog Double |
| K21 | Future Visitor | Echoes of the unit from other moments, such as a self from ten seconds ahead or a ghost that repeats its next actions, appear and fight beside it, then fade. | Helpful | One Timeline: no copies or echoes of you can be made | lua | Time + Mind | CO Future Visitor; GA Fugue Selves; TT Future Twin |
| K22 | Einherjar Double | A copy of the unit with the same gear fights beside it but cannot be healed, and part of the damage the copy takes bleeds through to the original. | Both | — | lua | Blood + Shadow | NO Einherjar Double |
| K23 | Radiant Double | A glowing double leaves the unit to fly and strike, while the body lies helpless and dies if the double is not back in time. | Both | — | lua | Light + Storm + Space | CO Radiant Double |
| K24 | D'ivers Split | The unit splits into four small copies that share one health pool; area damage hits each copy, but single-target damage is split. | Both | — | lua | Life + Chaos + Space | PF D'ivers Split |
| K25 | Mitosis | The target splits into two copies with half its remaining health each, and when the effect ends they slam back together for damage equal to the weaker copy's missing health. | Both | — | lua | Life + Chaos | GA Mitosis; MA Sticker Twin |
| K26 | Soul Splinter | When the unit dies it splits into two weaker copies of itself. | Both | Whole Heart: you cannot be duplicated or split | lua | Life + Mind + Chaos | CO Soul Splinter |
| K27 | ★ Fusion | Two targets merge into one body with pooled health and both kits, and control alternates between them. | Both | — | lua | Blood + Life + Chaos | MA Fusion |
| K28 | Light and Dark Halves | The unit splits into a light half that heals and a dark half that harms, and the two must stand together to rejoin. | Both | — | lua | Light + Shadow | CO Light and Dark Halves |
| K29 | Walking Skin | The unit's skin peels off and wanders as a talking decoy that draws attacks, while the raw unit is stealthy but fragile. | Both | — | lua | Life + Decay + Shadow | CO Walking Skin |
| K30 | ★ Gum Doll | A sticky decoy glues whoever strikes it, each strike trapping another limb: slowed, then rooted, then disarmed. | Harmful | Slick Skin: sticky and binding effects slide off you | lua | Earth + Law + Life | PF Gum Doll |
| K31 | ★ Dollhouse | A tiny model of the area (or a doll copy of one target) appears, and blows struck on a unit's miniature reach the real unit, ignoring its armor. | Harmful | Unscaled: you have no miniature | lua | Space + Earth + Mind | CO Dollhouse; MA Organ Doll |
| K32 | Mimic Shell | The unit looks like a treasure chest, and whoever tries to open it is bitten and held. | Helpful | — | aura, lua | Shadow + Fate | MA Mimic Shell |
| K33 | Tethered Ghost | A small friendly ghost follows the unit, scouts a short way ahead and swallows a spell or projectile every so often. | Helpful | — | lua | Shadow + Void | CO Tethered Ghost; GA Missile Eater |
| K34 | Phone Demon | A blade spirit guards the unit but obeys whoever holds the linked charm item, so stealing the charm steals the guard. | Both | — | lua | Cold + Law + Shadow | MA Phone Demon |
| K35 | Ritual Echo | Creatures slain in the area rise for a few seconds and repeat the last thing they did, aimed at whoever is nearest. | Both | Laid to Rest: corpses in the area cannot be raised or echoed | lua | Decay + Shadow + Time | PF Ritual Echo |
| K36 | Echo in the Well | A creature that dies in the area returns as an echo bound to it, fighting for the brewer but unable to leave. | Helpful | Quiet Grave: nothing you kill can be raised | lua | Shadow + Space + Life | CO Echo in the Well |
| K37 | Arise Chances | When the unit kills a creature it gets three tries to raise it as a shadow servant, each failure lowering the odds. | Helpful | Final Rest: your corpse cannot be raised | lua | Shadow + Fate | NO Arise Chances |
| K38 | Laborer's Mask | A corpse in the area dons a mask and becomes a slow laborer that carries things, opens doors or blocks a path. | Helpful | — | lua | Decay + Earth + Law | CO Laborer's Mask |
| K39 | Moulage Return | Corpses in the area rise as hollow copies that walk back toward where they spawned, blocking paths. | Both | — | lua | Shadow + Earth + Time | NO Moulage Return |
| K40 | Empty Suit | The unit's spirit steps out of its body to wear a nearby corpse and fight with it, leaving its own body guarded but inert. | Helpful | Occupied: no spirit can borrow your corpse | lua | Shadow + Life + Space | CO Empty Suit |
| K41 | Borrowing | The unit's body lies limp while its mind controls a nearby critter or creature; if the body is struck or the host dies, it snaps back dazed. | Both | Closed Door: your mind cannot be borrowed or possessed | aura, lua | Mind + Space | PF Borrowing; GA Body Hop |
| K42 | Astral Split | The unit's spirit leaves its motionless body to scout or fly freely, unable to touch anything, and snaps home the instant the body is struck. | Both | Anchored Soul: you cannot be forced out of your body; or your body is untargetable while you roam | lua, client | Mind + Shadow + Space | TT Astral Split; CO Astral Leash; PF Flying Ointment |
| K43 | Hostile Tenant | The unit's spirit rides inside an enemy and steers it, but leaving kills the host and strands the unit in a doll. | Both | Full House: no spirit can enter you | lua, client | Mind + Shadow + Blood | CO Hostile Tenant |
| K44 | Parasite Rider | The unit hides inside an ally: it is untargetable, moves with its host and can still heal from within. | Helpful | Purged Host: no one can ride inside you | lua | Shadow + Life + Blood | NO Parasite Rider |
| K45 | Brood Host | Corpses near the unit split open into small allied spiders that fight for a while. | Helpful | — | lua | Decay + Life | GA Brood Host |
| K46 | Parasite Brood | The unit gains thick hide and a spit attack, but when the effect ends hostile larvae burst out of it unless it was cured in time. | Both | Friendly Hatch: the larvae hatch loyal to their host | lua | Life + Decay + Time | GA Parasite Brood; TT Terror-Mite Host |
| K47 | Thornbloom | Grasping plants sprout around enemies near the unit and fight on its side until they wither. | Helpful | — | lua | Life + Earth | GA Thornbloom |
| K48 | Leaking Nightmare | Whenever the target sits or rests, its nightmares leak out as hostile phantoms around it. | Harmful | — | lua | Mind + Shadow | MA Leaking Nightmare |
| K49 | Naming Bond | The unit names a creature or pet: it grows larger and stronger, the namer is drained of mana and stats, and the namer is stunned if the named one dies. | Both | — | lua | Blood + Law + Life | NO Naming Bond |
| K50 | Sealed Flask | A summoned creature or pet is sealed in a flask and removed for the duration, and the brewer can uncork it to fight for them briefly. | Harmful | Unsealable: your summons cannot be bottled or banished | lua | Law + Space + Mind | PF Sealed Flask |
| K51 | Chattering Ancients | Ancient voices inside the unit each grant a passive, whisper warnings and sometimes cast a spell for it, but they also argue and interrupt its casts. | Both | — | lua, client | Sound + Mind + Time | NO Chattering Ancients; NO Ring Mentor |
| K52 | Inner Voice | A voice narrates hints about hazards, hidden things and which enemy is about to attack, but some of the hints are lies. | Both | Heckler: the voice lies to the target on purpose | client, lua | Mind + Sound + Fate | GA Inner Voice; MA Pocket Cheerleader |
| K53 | Mother's Hair | Strands of hair guard the unit and wrap up anyone who hurts it. | Helpful | — | lua | Life + Law | MA Mother's Hair |

### L. Economy, loot and crafting

Coin, loot, consumables, gear durability, food, gathering and knowledge for sale.

| # | Effect | State (one sentence) | Helpful/Harmful/Both | Ward form | Feasible as | Essence recipe idea | Sources |
|---|---|---|---|---|---|---|---|
| L1 | Sampo Churn | Every few seconds the unit grinds out a random small consumable at its feet. | Helpful | — | lua | Earth + Fate + Chaos | PF Sampo Churn |
| L2 | Midas Corpse | Creatures that die while marked turn to gold: they drop extra coin but no other loot. | Both | — | lua | Earth + Light + Fate | GA Midas Corpse |
| L3 | ★ Copying Gut | Any thrown flask that hits the unit drops a duplicate at its feet. | Both | — | lua | Chaos + Life + Time | CO Copying Gut |
| L4 | Firefly Cigar | The unit's charges, reagents and ammo look spent but are not used up. | Helpful | — | aura, lua | Light + Fate + Void | PF Firefly Cigar; MA Bottomless |
| L5 | Receipt Rerun | Each consumable the unit uses is kept as a receipt and can be conjured once more before the effect ends. | Helpful | — | lua | Time + Law | MA Receipt Rerun |
| L6 | Potion Echo | Every potion the unit drinks repeats at half strength a while later, or the unit is struck again by the last brew effect it had. | Both | — | lua | Time + Life + Chaos | NO Potion Echo; GA Vurp Echo |
| L7 | Mirror Fee | The next consumable the unit uses is duplicated, but the mirror takes a random buff as payment. | Both | — | lua | Space + Fate | NO Mirror Fee |
| L8 | Swallowed Trinket | The unit's trinket is consumed, and its effect becomes a buff that stays until the brew ends. | Both | — | lua | Earth + Blood | GA Swallowed Trinket |
| L9 | Counterfeit | Loot and items the target picks up during the effect are fakes that vanish after a minute. | Harmful | Appraiser's Eye: you see through disguises and fake objects | lua | Mind + Chaos | MA Counterfeit |
| L10 | ★ Debt Hex | The target owes the brewer: part of every coin, experience point or heal it gains goes to the brewer until the debt is paid. | Harmful | Settled Accounts: you cannot be indebted | lua | Fate + Law + Blood | NO Debt Hex |
| L11 | Gold Blood | Damage the unit takes is partly paid out of its gold instead of its health. | Both | — | lua | Fate + Earth + Blood | TT Gold Blood |
| L12 | Gilded Bruise | The unit gains coin on every hit it lands but loses coin on every hit it takes. | Both | — | lua | Fate + Earth | GA Gilded Bruise |
| L13 | Spent Power | The unit's stats rise with the coin it spends during the effect. | Helpful | — | lua | Fate + Heat | MA Spent Power |
| L14 | Dimmed Torch | The darker the brew, the more often enemies crit the unit and the richer the loot it finds. | Both | Bright Torch: fewer crits taken, plainer loot | lua | Shadow + Fate + Light | GA Dimmed Torch |
| L15 | Informant's Whisper | Every so often, for a coin, the unit is told where a rare creature or treasure lies nearby. | Helpful | — | lua, client | Fate + Sound + Mind | CO Informant's Whisper |
| L16 | Taste of History | Eating a creature's meat or an item reveals its past: stats, loot or last owner. | Helpful | — | lua, client | Mind + Life + Time | CO Taste of History |
| L17 | Talking Dead | Each corpse near the unit can be questioned once for a scrap of knowledge or a small buff. | Helpful | — | lua | Shadow + Sound + Mind | CO Talking Dead |
| L18 | Conserved Essence | When the unit dies it drops an essence that grants part of its power to whoever takes it, and nearby essences drift together. | Both | — | lua | Blood + Law + Shadow | NO Conserved Essence |
| L19 | Mana Crystallisation | The unit's max mana slowly shrinks as its mana hardens, and spent mana drops as crystal shards anyone can pick up. | Harmful | Fluid Veins: your max mana cannot be reduced | lua | Earth + Mind + Decay | NO Mana Crystallisation |
| L20 | Matter-Eater | The unit can eat ground objects and junk items for health. | Helpful | — | lua | Earth + Life + Blood | CO Matter-Eater |
| L21 | Hand-Cooked Flavor | Vendor-bought or mass-made food and drink give no buff while on the unit, but anything player-crafted gives double. | Both | True Palate: only the doubling half | lua | Life + Law | NO Hand-Cooked Flavor |
| L22 | Soured Tongue | All food and drink the target consumes turns vile: buffs from them flip to their opposite or make it sick. | Harmful | Sweetened: your food and drink buffs are stronger | lua | Decay + Chaos | MA Soured Tongue; CO Sour Stomach |
| L23 | Fey Mood | The unit fixates on one gatherable material: gathering it grants huge crafting bonuses, but if none is gathered in time it goes berserk. | Both | — | lua | Mind + Earth + Chaos | GA Fey Mood |
| L24 | Madness Place | The unit uses items and crafts instantly and at double effect, but it cannot flee and babbles in chat. | Both | — | lua, client | Mind + Storm + Chaos | CO Madness Place |
| L25 | Full Pain | Pain is set to full: the screen flinches on every hit and damage taken rises a little, but crafting yields, gathering and skill gains rise sharply. | Both | Numbness: pain stays muted | lua, client | Blood + Mind | NO Full Pain |
| L26 | Verdant Surge | Herb nodes near the unit regrow right after they are picked. | Helpful | — | lua | Life + Time + Earth | GA Verdant Surge |
| L27 | Swarming Hour | Creatures, or one marked creature type, spawn far more often around the unit. | Both | Calm: creatures spawn more rarely | lua | Sound + Life + Fate | GA Swarming Hour; GA Hunter's Scent |
| L28 | Long Reach | Loot, orbs and pickups fly to the unit from far away. | Helpful | — | lua | Motion + Space | GA Long Reach |
| L29 | Spoiling Hands | The target's hands lure animals from afar and spoil meat: food rots and beasts come running. | Harmful | — | lua | Decay + Life + Sound | MA Spoiling Hands |
| L30 | Lemon Grenade | Fruit and loot dropped near the unit explode on others, and the unit is immune to these blasts. | Helpful | — | lua | Heat + Chaos | MA Lemon Grenade |
| L31 | Stolen Treasure | A spirit steals one thing from the target, a bag item or an ability, and the target must chase it down to get it back. | Harmful | — | lua | Shadow + Motion + Fate | MA Stolen Treasure |
| L32 | Story-Thief | Each hit takes one buff from the target as a "story" that the unit must retell (use or pass on) within a few seconds, or it returns to its owner. | Helpful | Told Twice: buffs stolen from you leave a copy behind | lua | Mind + Sound + Fate | PF Story-Thief |
| L33 | Cut From the Page | One random equipped item is snipped out of existence for the duration and shows as a paper-cutout gap on the model. | Harmful | Glued: your gear cannot be disabled or removed | lua, client | Void + Law | CO Cut From the Page |
| L34 | Mending Cupboard | The unit's gear never loses durability and anything that breaks on it is made whole, but flesh is not. | Helpful | — | lua | Earth + Time + Law | CO Mending Cupboard |
| L35 | Unmaking Grip | Whatever the unit holds, and every piece of gear that is hit, rusts and falls apart with stacking durability loss. | Harmful | Oiled: your gear takes no durability loss | lua | Decay + Earth | CO Unmaking Grip; MA Rusting |
| L36 | Rupture Grass | Metal gives way around the target: plate softens and sags, weapons bend or slip from the hand and nearby locks spring open, though the target moves silently. | Harmful | Iron Keep: your gear cannot be disarmed, softened or sundered | aura, lua | Earth + Void + Decay | PF Rupture Grass; CO Soft Metal |
| L37 | Unshoeing | Mounts cannot be summoned or kept in the area, mounted units are thrown off, and locks fall open. | Harmful | Iron-Shod: you cannot be dismounted | aura, lua | Earth + Void + Space | PF Unshoeing |
| L38 | Cursed Strength | The unit's strength is monstrous, but consumables may shatter on use and gathering nodes break with no yield. | Both | — | lua | Earth + Chaos | NO Cursed Strength |

### M. Stealth, light and darkness

Being unseen, being unnamed, phase layers, light that hurts, dark that hides.

| # | Effect | State (one sentence) | Helpful/Harmful/Both | Ward form | Feasible as | Essence recipe idea | Sources |
|---|---|---|---|---|---|---|---|
| M1 | Fuligin | The unit becomes a patch darker than black: beyond 15 yd enemies lose its nameplate and target frame and can only target it by clicking its silhouette. | Helpful | Daylit Outline: your enemies glow faintly through stealth | client | Shadow + Void | PF Fuligin |
| M2 | Void Obscurity | The unit disappears from every interface (nameplates, frames, minimap, party lists, chat), even for allies, while standing in plain sight. | Both | Spotlit: your frame and nameplate cannot be hidden | client | Void + Shadow + Mind | CO Void Obscurity; MA Unperceived |
| M3 | Eaten Name | The world forgets the unit's name: nameplate and party frame go blank, chat shows "???", creatures drop all threat, and anyone who targets it directly flinches in fright. | Both | Inscribed Name: name-erasing and threat wipes fail on you | client, lua | Void + Mind + Shadow | NO Eaten Name; MA Faceless; PF Wiped Face |
| M4 | Crosshatched | The unit exists half in another city: only every other enemy can see or target it. | Helpful | Breach: you see and target units in any phase | lua | Space + Mind + Shadow | PF Crosshatched |
| M5 | Warren Step | The unit steps into an overlapping layer of the world: enemies outside cannot see it, but the layer's own denizens attack it. | Both | — | lua | Shadow + Void + Space | PF Warren Step |
| M6 | Mirror Keep | The unit slips into a mirror layer that only the people and items it chooses can enter, and enemies dragged in arrive unarmed. | Both | — | aura, lua | Light + Shadow + Space | MA Mirror Keep |
| M7 | Ghostwalk | The unit turns spectral or steps into a grey mist layer: it passes through creatures and some barriers and is partly or fully unhittable, but cannot loot, open or touch anything. | Both | Mist Hook: you can pull units out of mist layers | aura, lua | Shadow + Void | GA Ghostwalk; NO Mist Layer; TT Ghost Milk |
| M8 | Shade-Phase | The unit slips out of phase: physical attacks pass through it and its own physical attacks pass through everything, and staying thin too long strips its buffs. | Both | Corporeal: you cannot be phased, and phased things near you become hittable | aura, lua | Shadow + Void + Time | GA Shade-Phase; MA Thinned Existence |
| M9 | Pillar Drift | Every few seconds the unit slips into a slightly different version of the area with different enemies in it. | Both | Anchored Here: you cannot be phased away | lua | Space + Chaos + Storm | CO Pillar Drift |
| M10 | Mystery Book | The target is pulled into a pocket room and must find the hidden clue to get out. | Harmful | — | lua | Space + Mind + Law | MA Mystery Book |
| M11 | Sold Shadow | The target has no shadow: it cannot stealth or draw on shadow, and shadow damage passes through it at a bonus. | Harmful | Shadowless Grace: shadow damage passes through you harmlessly, but you cannot stealth | aura, client | Shadow + Void + Light | PF Sold Shadow |
| M12 | Shadow Toll | The target is safe in light but takes heavy shadow damage every second it stands in shade, indoors or out at night. | Harmful | Shade Cloak: a shield that only works while you are in shadow | lua | Shadow + Light + Time | MA Shadow Toll |
| M13 | Shadowless | Direct sunlight, torches and light spells burn the target, but darkness is safe and it sees perfectly there. | Both | — | lua, client | Light + Shadow + Decay | MA Shadowless; MA Light-Shy |
| M14 | Belladonna Eyes | The unit sees perfectly in darkness and is stealthier there, but bright light and flashes (fire, holy, lightning, daylight) blind it briefly. | Both | Sunsight: bright light never blinds you | client, lua | Shadow + Light | PF Belladonna Eyes; GA Skulker's Eyes |
| M15 | Hoarlight | The unit glows: stealthed creatures around it are revealed, it is seen from far away and ranged attacks rarely miss it, and it can never stealth. | Both | Shared Glow: the glow lights up allies instead, raising their hit chance | aura, client | Light + Cold | GA Hoarlight; TT Beacon Glow |
| M16 | Druid Mist | A mist hides everyone who walks slowly inside its ring, and anyone who runs or leaves the ring is revealed. | Helpful | Mist-Piercer: you see through mists and cloud effects | lua | Shadow + Cold + Motion | PF Druid Mist |
| M17 | Fern-Seed Veil | The unit is invisible while it walks on grass or soil and shows up on stone, wood or water. | Helpful | — | lua | Life + Earth + Shadow | PF Fern-Seed Veil |
| M18 | Pebble Under the Tongue | The unit is invisible while it holds a pebble in its mouth, but it cannot cast spells or speak in chat. | Helpful | — | aura, lua | Earth + Shadow + Sound | PF Pebble Under the Tongue |
| M19 | Backward Feet | The unit's footprints point the wrong way: anything chasing it that loses line of sight runs off in the opposite direction. | Helpful | Tracker's Eye: you cannot be misled by false trails | lua | Motion + Chaos + Shadow | PF Backward Feet |
| M20 | Blink Vanish | The unit turns invisible for a moment every time it "blinks", every few seconds. | Helpful | — | lua, client | Shadow + Time | MA Blink Vanish |
| M21 | Rank-Gated Stealth | The unit is invisible only to units of lower level or rank than itself. | Helpful | — | lua, aura | Shadow + Law | NO Rank-Gated Stealth |
| M22 | Unwritten Name | Demons and undead cannot perceive the unit unless they bump into it. | Helpful | Named Aloud: demons and undead within 40 yd turn toward you | aura, lua | Shadow + Law | CO Unwritten Name |
| M23 | Held Breath | While the unit does nothing, undead cannot perceive it; any action breaks the effect, and holding too long chokes it. | Helpful | — | lua, client | Cold + Shadow + Void | NO Held Breath |
| M24 | Kraken Lungs | The unit stops breathing: smoke and cloud brews cannot reach it, and its damage grows the longer it goes without casting. | Helpful | — | lua | Storm + Void | CO Held Breath |
| M25 | Instant Disguise | The unit looks like a lamp, barrel, crate or bush and is ignored while it stays still, and each move swaps the disguise. | Helpful | Seer's Squint: you see through prop disguises | aura, client | Mind + Chaos + Shadow | CO Instant Disguise; GA Mimic Matter |
| M26 | Shadowcrawl | The unit becomes a fast, low shadow that cannot be noticed but cannot use abilities. | Helpful | — | aura | Shadow + Motion | GA Shadowcrawl |
| M27 | Ashen Kill | Creatures the unit kills crumble to ash at once, leaving no body to alert others. | Helpful | — | lua | Shadow + Heat + Void | GA Ashen Kill |
| M28 | Clamour | Every action the unit takes sends out a noise ring, and creatures inside it wake and investigate. | Harmful | Hush: your actions make no sound | lua | Sound + Storm | GA Clamour |
| M29 | Silent Casting | The unit's spells show no cast bar, animation, sound or combat-log line until they land, and only units with the ward can see them coming. | Helpful | Loud Magic: your casts are always shown and heard | client, lua | Shadow + Sound + Void | CO Silent Casting; NO Silent Casting; NO Unseen Hands |
| M30 | Wordless Flight | The unit makes no sound and shows no chat or combat text, so sound-based alerts never trigger. | Helpful | — | client, lua | Motion + Sound + Void | CO Wordless Flight |
| M31 | Black Dog Blood | Any disguise, shapeshift, illusion or invisibility on the unit is torn off and cannot be put back on for a while. | Harmful | — | aura, lua | Blood + Light + Void | NO Black Dog Blood |

### N. Defence, links and wards

Shared pools, damage redirection, links between units, strange shields and reflections.

| # | Effect | State (one sentence) | Helpful/Harmful/Both | Ward form | Feasible as | Essence recipe idea | Sources |
|---|---|---|---|---|---|---|---|
| N1 | ★ Sorrowful Toll | Every unit in the area, the brewer included, is set to the same health percentage: the average of all of them. | Both | — | lua | Blood + Law + Sound | PF Sorrowful Toll |
| N2 | ★ Domino Link | Up to four creatures are linked: damage, control or death on one is applied to all of them. | Helpful | Severed: links cannot bind you | lua | Blood + Fate + Law | GA Domino Link |
| N3 | Wrath Resonance | All units carrying the state, or all units in the area friend and foe, split any damage one of them takes evenly among the group. | Both | Closed Heart: you are left out of shared-damage links; or only allies are linked | lua | Blood + Mind | NO Wrath Resonance; TT Proxy Chain |
| N4 | Living Simile | The unit becomes "like" a chosen ally: both share every buff either gets, and the unit takes a share of the damage the ally takes. | Both | Shared Sorrow: two enemies share every debuff | lua | Blood + Mind + Law | PF Living Simile; TT Soul Pair |
| N5 | Love-Parting Pair | Two units share regeneration while both live, and if one dies the other is struck down too. | Both | — | lua | Blood + Life + Fate | NO Love-Parting Pair |
| N6 | Tragic Play | Two units are linked in a tragedy in acts: first shared wounds, then shared sickness, then a shared final blow. | Both | — | lua | Blood + Fate + Time | MA Tragic Play |
| N7 | The Bill | Damage the unit takes is paid instead by a bound bearer (pet, ally or summoned helper), who pays half again as much. | Both | Paid in Full: you cannot be chosen as anyone's bearer | lua | Blood + Law + Shadow | CO The Bill |
| N8 | Citizen Proxy | Damage to the unit is redirected onto nearby neutral critters and bystanders, one at a time. | Helpful | — | lua | Blood + Mind + Shadow | MA Citizen Proxy |
| N9 | Proxy Vessel | A linked companion or small spirit eats every harmful effect placed on the unit and grows, until it is too full and either collapses or turns on the unit. | Both | — | lua | Shadow + Life + Void | MA Proxy Vessel; MA Curse Eater |
| N10 | Rose Transfer | The unit's wounds can be shifted onto a marked target, healing the unit by what the target takes, or a share of all damage it takes is copied onto a chosen enemy. | Both | Sealed Flesh: wounds cannot be pushed onto you | lua, aura | Blood + Shadow + Space | NO Rose Transfer; GA Pain Tether |
| N11 | ★ Baku's Appetite | Control effects landing on nearby allies are eaten: they move to the unit and turn into healing. | Helpful | — | lua | Mind + Life + Blood | PF Baku's Appetite |
| N12 | Origin Word | The first blow a foe deals the unit teaches it that foe's origin, and its later blows heal the unit for a share. | Helpful | — | lua | Mind + Earth + Law | PF Origin Word |
| N13 | Sage Adaptation | Each time the same spell hits the unit, it gains stacking resistance to that exact spell. | Helpful | — | lua | Mind + Law | NO Sage Adaptation |
| N14 | Abracadabra Triangle | Each harmful effect on the unit loses one step of strength every 2 s, shrinking away like the charm word. | Helpful | Reverse Triangle: harmful effects on the target grow a step every 2 s | lua | Law + Light + Sound | PF Abracadabra Triangle |
| N15 | Story Damage | Half the damage the unit takes is only "told", and it heals back once the unit leaves combat. | Helpful | Hard Facts: damage you deal cannot be undone by story or rewind effects | lua | Mind + Time + Law | CO Story Damage |
| N16 | Ambrosial Stain | The unit takes no damage while stained, but the stain washes off the moment it enters water or deals damage. | Helpful | — | aura, lua | Light + Life + Law | GA Ambrosial Stain |
| N17 | Threshold Barrier | A barrier ignores small hits completely but fully blocks the next single hit larger than a share of max health. | Helpful | — | lua | Light + Law + Earth | NO Threshold Barrier |
| N18 | Malleable Hide | Each hit the unit takes grants a larger shield than the last, resetting when it goes a while unhit. | Helpful | — | lua | Earth + Life + Time | GA Malleable Hide |
| N19 | Pain Sun | Damage the unit takes is softened and stored, or counted hit by hit, then released at once as a burning shockwave; a broken absorb shield bursts the same way. | Helpful | — | lua | Heat + Motion + Time | MA Pain Sun; MA Kinetic Bank; GA Karmic Burst; GA Bursting Ward |
| N20 | Simple Circle | A small circle around the unit automatically counters the first enemy that steps in every few seconds. | Helpful | — | lua | Motion + Mind + Law | MA Simple Circle; NO Swordsman's Domain |
| N21 | Free Wind | Anything that would root, tether or pull the unit becomes a burst of speed instead. | Helpful | — | lua | Storm + Motion | CO Free Wind |
| N22 | Loophole | Each control effect on the unit may be reinterpreted into a milder relative (a stun becomes a slow, a fear a disorient). | Helpful | — | lua | Law + Mind | NO Loophole |
| N23 | Vector Battery | Projectiles and knockbacks are reflected off the unit until a battery runs out, after which it is helpless and silenced. | Both | — | lua | Motion + Storm + Law | NO Vector Battery |
| N24 | Lodestone Lash | Projectiles and bolts fired anywhere near the target curve into it and cannot miss it. | Harmful | Reverse Lash: projectiles aimed at you curve away to the nearest other unit | aura, lua | Motion + Storm + Earth | PF Lodestone Lash; GA Missile Magnet; MA Homing Star |
| N25 | Lightning Rod | Lightning in the area is drawn to the unit: storms and chain spells strike it every few seconds, it amplifies them, and allies near it are hit too. | Both | Grounded: storm damage is sent into the ground | lua | Storm + Earth | MA Lightning Rod; GA Lightning Rod |
| N26 | Conductor | Lightning arcs from the unit to the nearest enemy every few seconds, but also jumps to allies wearing plate or mail. | Both | Grounded: lightning cannot chain into or through you | lua | Storm + Earth | GA Conductor |
| N27 | Black Blood | Creatures that drain, bite or leech the unit are poisoned by its blood. | Helpful | — | lua | Blood + Decay + Shadow | GA Black Blood |
| N28 | Scrying Mine | Anyone who casts a detection, tracking, mark or inspection spell on the unit sets off an explosion on themselves. | Helpful | — | lua | Mind + Heat + Law | NO Scrying Mine |
| N29 | Veiled | Nothing can target the unit with a single-target spell, hostile or friendly. | Both | Hexproof: only hostile spells are blocked, at shorter duration | aura | Void + Shadow | TT Veiled |
| N30 | Magic Drought | The unit cannot cast anything but also cannot be affected by spells, friend or foe. | Both | — | aura | Void + Law | TT Magic Drought |
| N31 | Fourth Wall | The unit is shut off from all mind effects, harmful and helpful alike, and loses party chat. | Both | — | lua, client | Mind + Void | NO Fourth Wall |
| N32 | Negating Hand | The unit's melee hits strip magical buffs and debuffs from targets, but it cannot receive magical healing or buffs itself, and bad luck follows it. | Both | — | lua | Void + Law + Fate | NO Negating Hand |
| N33 | Crystal Thorn | Every lingering harmful effect on the unit is removed, but each removal leaves a bleed. | Both | — | lua | Earth + Blood | NO Crystal Thorn |
| N34 | Devil Salts | Instantly wakes or frees a unit from sleep, fear, stun or a feigned-death state, but it thrashes in panic for a few seconds. | Both | Calm Salts: no panic phase, at a lower tier | lua | Heat + Mind + Chaos | TT Devil Salts |
| N35 | Statue Polish | Strips every rust, rot and disease effect off the unit and polishes its armor so the first attacker is dazzled. | Helpful | — | aura, lua | Light + Earth | MA Statue Polish |
| N36 | Level Upper | Every unit under the effect gains a share of the whole network's combined stats, and when it ends all of them collapse asleep for a while. | Both | — | lua | Mind + Blood + Storm | NO Level Upper |
| N37 | Mana Channel | All party members in range pool their mana, and it is evened out among them every few seconds. | Both | Sealed Well: your mana cannot be pooled or drawn | lua | Mind + Blood + Storm | NO Mana Channel |
| N38 | Breath Tithe | The unit can pass stacks of borrowed breath to allies; each stack boosts everything, but at zero stacks the unit goes grey and weak. | Both | — | lua, client | Life + Light + Blood | PF Breath Tithe |
| N39 | Antithesis | When the effect ends, the wounds the bearer and the target took since it began are swapped. | Both | — | lua | Light + Shadow + Time | MA Antithesis |
| N40 | Property Swap | Two units trade one property: health percentage, movement speed or a resistance. | Both | Fixed Nature: your properties cannot be traded | lua | Chaos + Space + Law | CO Property Swap |
| N41 | Vein Swap | The unit's health and mana percentages swap places. | Both | — | lua | Chaos + Blood | GA Vein Swap |

### O. Chaos and wild

Random rolls, flips, personas and things that make no sense on purpose.

| # | Effect | State (one sentence) | Helpful/Harmful/Both | Ward form | Feasible as | Essence recipe idea | Sources |
|---|---|---|---|---|---|---|---|
| O1 | Delirium's Weather | Small fish, frogs or sparks rain on the unit, and every few seconds a different random state or brew effect flickers on, replacing the last. | Both | Lucid: any random state on you resolves as the gentlest (or best) option | lua, client | Chaos + Mind + Storm | CO Delirium's Weather; GA Flummoxed; GA Feral Bite |
| O2 | ★ Living Sound-Word | A comic sound-word is stamped on the target and becomes literally true: "BOING" bounces melee attackers back, "SIZZLE" burns whoever touches it, "HUSH" muffles its footsteps. | Both | — | aura, client | Sound + Chaos + Motion | MA Living Sound-Word |
| O3 | Many Selves | Every 10 s the unit switches to a different inner persona or form (strong, quick, fire-handed, cowardly, a crow swarm), each with its own buff. | Both | Integrated: random persona swaps on you freeze on the current one | lua | Mind + Chaos | CO Many Selves; CO Triple Goddess |
| O4 | Arguing Serpents | Two snakes coil on the unit and take turns, flipping it every three seconds between a buff and its opposite. | Both | — | lua | Chaos + Life + Mind | CO Arguing Serpents |
| O5 | Upside-Down Logic | Buffs on the unit hurt it, debuffs help it and heals harm it. | Both | — | lua | Chaos + Law | CO Upside-Down Logic |
| O6 | Inverted Intent | The target's intent is reversed: its harmful spells heal enemies and its heals hurt allies; the short version flips only its next ability. | Harmful | Mirror Ward: the next inverted effect aimed at you flips back at its caster | lua | Mind + Chaos | MA Inverted Intent; CO Inverted Next Word |
| O7 | Crossed Wires | When the unit uses an ability, a random other ability of its own may fire instead. | Harmful | Plain Speech: your abilities cannot be swapped, redirected or reflected | lua, client | Mind + Chaos + Storm | GA Crossed Wires; PF Enchanted Tongue; CO Idea Flood |
| O8 | Uncertain Blood | Every minute the unit's stats reroll between a sizable bonus and a sizable penalty, or one stat rises sharply as another falls. | Both | — | aura, lua | Chaos + Blood | GA Uncertain Blood; GA Lopsided |
| O9 | River Gamble | The unit either breaks through to huge power or falls sick, decided by whether lightning touches it in the next five seconds. | Both | — | lua | Storm + Fate + Life | CO River Gamble |
| O10 | Prototype | The real result of the state is rolled when it ends: mostly the promised one, sometimes something absurd. | Both | — | lua | Chaos + Fate | CO Prototype |
| O11 | One Small Gift | The unit gains one tiny, oddly specific talent rolled from a list (dry clothes, sour milk, warm a blade, sense gold). | Helpful | — | lua | Chaos + Fate | CO One Small Gift |
| O12 | Spots as Tools | The unit's spots peel off as charges of tiny tools: a small trap, a short blink, a little shield. | Helpful | — | lua | Chaos + Space | CO Spots as Tools |
| O13 | Biting Fever | The unit turns a new colour, can only say one word, and wants to bite others to spread it. | Harmful | Blue Blood: you cannot catch biting fevers | lua, client | Decay + Storm + Chaos | CO Biting Fever |
| O14 | Petty Mishaps | The unit keeps fumbling: a quarter-second stumble, a dropped target, a weapon slipping from its hands, a retch that leaves a slick puddle, an attack that fizzles. | Harmful | Iron Grip: micro-interruptions on you are ignored and you cannot be disarmed | aura, lua | Chaos + Motion | CO Petty Nuisance; GA Butterfingers; GA Queasy; TT Butterfingers |
| O15 | Wrongway Aim | The unit's projectiles fly out sideways instead of at the target. | Harmful | — | lua | Chaos + Motion | GA Wrongway Aim |
| O16 | Magical Contamination | Each magical effect that lands on the unit adds glow, and past a threshold it gains a random quirk or bad mutation. | Harmful | Clean Channels: brew effects add no glow to you | lua, client | Chaos + Void + Mind | GA Magical Contamination; TT Warped |

### P. Magic, abilities and brews

Rules on the unit's own spells, cooldowns, costs and the brews it carries.

| # | Effect | State (one sentence) | Helpful/Harmful/Both | Ward form | Feasible as | Essence recipe idea | Sources |
|---|---|---|---|---|---|---|---|
| P1 | Spent Spells | Every distinct ability the unit uses hits much harder or costs nothing, but once used it stays locked until the effect ends. | Both | Free Echo: spells you already used this fight cost nothing but deal half | lua | Mind + Law + Void | PF Once-Spoken Mind; GA Spending Spree; GA Colour Lockout |
| P2 | Belgaer's Unremembering | The target's last three abilities are put on full cooldown, as if forgotten. | Harmful | Belgaer's Recall: the cooldown of your most recent ability resets | lua | Sound + Mind + Time | PF Belgaer's Unremembering |
| P3 | Sator Palindrome | After the unit uses five abilities, they replay by themselves in reverse order at reduced strength. | Helpful | — | lua | Time + Law + Sound | PF Sator Palindrome |
| P4 | Maestro Echo | Each damaging hit the unit lands, or the first spell in each few-second window, is echoed by a repeat a moment later. | Helpful | Dampening Hush: echoes on you fizzle | lua | Sound + Time | NO Maestro Echo; GA Echo Form |
| P5 | Copycat Eye | After watching an enemy use an ability three times, or once while it targets the unit, the unit can use a copy of it once. | Helpful | — | lua | Mind + Time | CO Copycat Eye; MA Fair Copy; NO Scribe's Page |
| P6 | Open Head | The brewer may pluck one learned spell out of the target's head for the duration, or slip one in. | Both | Locked Mind: your spellbook and memory cannot be edited | lua | Mind + Law + Space | CO Open Head |
| P7 | Bookmark | The unit borrows the stat profile or one ability of a chosen nearby ally. | Helpful | — | lua | Mind + Blood | NO Bookmark |
| P8 | Inherited Diary | If an ally dies under this effect, its last-used ability passes to the unit for a while. | Helpful | — | lua | Blood + Shadow + Mind | NO Inherited Diary |
| P9 | Past-Life Memory | The target remembers a past life and gains one random ability from another class. | Helpful | — | lua | Mind + Time + Chaos | MA Past-Life Memory |
| P10 | Spin Thinker | Each full turn the unit makes in place cuts its cooldowns a little or winds up extra damage for its next hit. | Helpful | — | lua, client | Motion + Mind + Storm | CO Spin Thinker; MA Wind-Up Punch |
| P11 | Spellsap | Each spell the unit casts adds to a growing silence that eventually locks it out of magic. | Harmful | — | lua | Mind + Void + Sound | GA Spellsap |
| P12 | Dud Cards | Each ability the unit uses may fire an empty dud instead. | Harmful | — | lua | Fate + Chaos | TT Dud Cards |
| P13 | Scrambled Costs | Every ability's resource cost is rerolled each time the unit uses it. | Harmful | Lucky Costs: costs reroll only downward | lua, client | Chaos + Fate + Mind | TT Scrambled Costs |
| P14 | Mounting Burden | Each ability the unit uses makes it take slightly more damage, stacking. | Harmful | Settling Load: each ability you use makes you take a bit less damage | lua | Time + Earth | TT Mounting Burden |
| P15 | Borrowed Rites | The unit's spells are amplified, but every cast tears its body and burns its mana in proportion to the cost. | Both | — | aura, lua | Blood + Shadow + Heat | NO Borrowed Rites; MA Black Powder; GA Choking Cord |
| P16 | Blood-Coughing Heir | Each power the unit uses costs health and makes it visibly cough blood, so enemies drop threat on it as a weakling. | Both | — | lua | Blood + Mind + Shadow | NO Blood-Coughing Heir |
| P17 | Overflowing Vessel | The unit's mana regenerates absurdly fast, and mana past the cap burns it, so it must keep casting. | Both | Vent Valve: overflow is wasted harmlessly | lua | Mind + Heat + Storm | MA Overflowing Vessel; NO Devouring Overflow |
| P18 | Heat Sink | Each spell the unit casts adds heat, past a threshold it scorches itself, and cold damage vents the heat away. | Both | — | lua, client | Heat + Cold | GA Heat Sink |
| P19 | Lifespan Forge | The unit burns the remaining duration of its own buffs to forge weapons, with damage scaled to the time spent. | Helpful | — | lua | Time + Light + Heat | MA Lifespan Forge |
| P20 | Notarised | One chosen effect on the unit is sealed: it cannot be dispelled and its timer freezes, but it can never be refreshed. | Both | — | lua | Law + Time + Light | NO Notarised |
| P21 | Toxic Wellspring | While the unit's brew toxicity is above half, each ability it uses heals it. | Both | — | lua | Decay + Life | GA Toxic Wellspring |
| P22 | Pill Toxin | Each brew taken leaves residue, and above a threshold new brews are weaker and the residue deals damage. | Harmful | Purged Meridians: no residue builds on you | lua | Decay + Blood | NO Pill Toxin |
| P23 | Fermentation | Every brew on the unit turns to wine: half strength, double duration and a blurry screen. | Both | — | lua, client | Decay + Time + Mind | NO Fermentation |
| P24 | Degenerate Fusion | Two of the unit's active brew effects merge into one stronger effect with their durations combined. | Helpful | Unravel: one merged effect splits into weaker parts | lua | Law + Chaos | NO Degenerate Fusion |
| P25 | Dao Mark | Each effect of an essence applied to the unit leaves a mark, so later effects of that essence grow stronger while opposing ones weaken. | Both | Neutral Vessel: marks do not build up on you | lua | Law + Chaos | NO Dao Mark |
| P26 | Twitch Trigger | The unit's equipped on-use trinket fires by itself whenever it comes off cooldown, wanted or not. | Both | — | lua | Chaos + Storm | GA Twitch Trigger |
| P27 | Fumbled Pack | The unit cannot use any items. | Harmful | — | aura, lua | Void + Shadow | GA Fumbled Pack |
| P28 | Aptitude Clash | The unit resists magic strongly, but its own magic often fails near mechanical things. | Both | — | lua | Storm + Void + Mind | GA Aptitude Clash |

### Q. Bargains and prices

Big power now, a bill later. These make the strongest long elixirs and the best stories.

| # | Effect | State (one sentence) | Helpful/Harmful/Both | Ward form | Feasible as | Essence recipe idea | Sources |
|---|---|---|---|---|---|---|---|
| Q1 | Two-Year Flame | All the unit's powers burn far brighter, but the state cannot be removed and ends in the unit's death. | Both | — | lua | Heat + Light + Fate | CO Two-Year Flame |
| Q2 | Wish Debt | The unit gains a huge surge of power now, and once it ends it bleeds experience (progress toward the next level) every tick. | Both | — | lua | Fate + Time | NO Wish Debt |
| Q3 | Fair Price | The unit gets a strong buff, but ending it early costs a random thing it values (its best consumable, its longest buff). | Both | — | lua | Law + Fate | MA Fair Price |
| Q4 | Secret Price | The state is strong, but while it lasts one of the drinker's secrets (location, health, a cooldown) is broadcast to enemies. | Both | — | lua, client | Mind + Law | CO Secret Price |
| Q5 | Muse's Kiss | The unit's spells and crafts turn brilliant, with more crits and better quality, but every success costs it some life. | Both | — | lua | Life + Mind + Light | MA Muse's Kiss |
| Q6 | Spend Before Sunset | The unit gets a big windfall of resource or charges that must be fully spent before the effect ends, or it is rooted and drained as payment. | Both | — | lua | Fate + Time + Life | MA Spend Before Sunset |
| Q7 | Value Exchange | The unit pays part of its max health as "value" to buy a chosen buff or reset a cooldown, and gets the health back when the effect ends. | Both | — | lua | Blood + Law + Time | MA Value Exchange; NO Lifespan Coin |
| Q8 | ★ Starving Worm | A strong boon is held by a living worm or appetite demon that must be fed a specific reagent every minute or few, or it bites its host. | Both | — | lua | Blood + Life + Decay | NO Starving Worm; MA Inner Glutton |
| Q9 | Creeping Hunger | The unit's weapon becomes very strong but must feed on a kill every so often, or on damage dealt every few seconds, or it eats the unit's health. | Both | — | lua | Blood + Shadow | NO Creeping Hunger; MA Redcap Thirst |
| Q10 | Hemalurgic Edge | Each killing blow steals the victim's best stat as a stack, but every stack whispers, making the screen pulse and hiding the unit's health bar. | Both | — | lua, client | Blood + Decay + Earth | PF Hemalurgic Edge |
| Q11 | Pride's Harvest | Each kill grants stacking stats, but when the effect ends the stacks invert into an equal weakness. | Both | — | lua | Blood + Mind + Law | NO Pride's Harvest |
| Q12 | Golden Sphere | The unit may claim a great boon of its choice, but only after another unit has died near it during the effect. | Both | — | lua | Fate + Blood + Shadow | NO Golden Sphere |
| Q13 | Real Stakes | Death while marked carries a lasting penalty, but every reward earned during the effect is doubled. | Both | — | lua | Fate + Law + Blood | NO Real Stakes |
| Q14 | Even Trade | Every gain costs an equal loss: each heal the unit receives drains the same amount of mana, and each hit it lands costs it a slice of health. | Both | — | lua | Law + Blood | MA Even Trade |
| Q15 | Rebound Toll | If the unit stacks power past a cap, the effect takes a toll and one limb stops working for a while. | Harmful | — | lua | Law + Blood | MA Rebound Toll |
| Q16 | Breakthrough Tribulation | The unit charges toward a huge empowerment but must survive lightning strikes during the charge that also hit anyone standing near. | Both | Lightning Rod: you draw others' tribulation strikes to yourself | lua | Storm + Fate + Time | NO Breakthrough Tribulation |

## 4. Unique (hidden) effect candidates

These 41 are the most spectacular entries from section 3. Each could become a seed-hidden unique that only appears when the reagents hit an exact proportion of 3-4 essences. The examples below are integer ratios; the brew's essence totals would be normalised and compared to them (for example "within half a unit of the ratio after scaling"). Rules of thumb used here:

- The dominant essence carries the identity of the effect; the minor ones are the "twist". A player who stumbles near the ratio should get a related ordinary effect, which is the clue.
- Where two uniques share an essence set (for example Shadow + Fate + Time), their ratios are kept at least two steps apart so they cannot be confused.
- If an effect is promoted to a hidden unique, drop it from the ordinary designed-recipe pool so it is only found by proportion.

| # | Unique candidate | Why it is a good secret | Proportion example |
|---|---|---|---|
| N1 | Sorrowful Toll | One bell that averages everyone's health: a comeback or a disaster, and very easy to read. | Blood 3 : Law 2 : Sound 1 |
| G1 | Time Fault | Flips every heal and damage over time in an area; every class has to rethink for a few seconds. | Time 3 : Chaos 2 : Life 1 |
| G6 | Stopped Clock | The classic "time stops for everyone but me" moment, and a stock aura gets close. | Time 4 : Cold 2 : Void 1 |
| N2 | Domino Link | Links four creatures so one kill becomes four; rewards setting up a pull. | Blood 3 : Fate 2 : Law 1 |
| D26 | Moth-Wing Pattern | Forces enemies to fight with their backs turned through a mirrored camera; nothing else plays like it. | Mind 3 : Shadow 2 : Chaos 1 |
| B9 | Koschei's Needle | Immortality as hide-and-seek; the hidden token is a perfect helper-object job. | Shadow 3 : Fate 2 : Earth 1 |
| B7 | Scheherazade's Night | Alive only while acting; the bill lands the moment you stop. | Time 3 : Fate 2 : Sound 2 |
| K1 | Unavoidable Follower | A slow walker through walls creates dread across a whole fight or zone. | Shadow 3 : Fate 2 : Time 1 |
| F1 | Two-Coloured Hat | Position decides who fights whom; a great story when it works. | Mind 3 : Chaos 2 : Light 1 |
| A10 | Compound Interest | A visible debt that grows; burst the target before the interest decides it. | Fate 3 : Time 2 : Blood 1 |
| C3 | Wraparound Border | A zone nobody can walk out of; perfect for a smoke-bomb trap in a corridor. | Space 4 : Void 2 : Law 1 |
| C12 | Clap Swap | An emote that swaps two units; huge comedy and skill expression. | Space 3 : Sound 2 : Motion 1 |
| K27 | Fusion | Two players in one body with both kits and alternating control. | Blood 3 : Life 2 : Chaos 2 |
| D21 | Eggshell | Seal a foe in an egg and carry it off; unforgettable the first time. | Life 2 : Void 2 : Earth 1 |
| C21 | Six-Second Snapback | A rewind on lethal damage feels like real magic rather than a bigger heal. | Time 3 : Space 2 : Fate 1 |
| K19 | Doomed Double | A copy fated to die takes your death for you; a dramatic panic button. | Fate 3 : Time 2 : Shadow 1 |
| B8 | Three Claimants | Death-proof only while cursed by three schools; players start asking for more curses. | Shadow 3 : Law 2 : Chaos 2 |
| H4 | Arbiter's Law | One splash rewrites the rules of a patch of ground. | Law 4 : Fate 2 : Earth 1 |
| H5 | Courtroom | The world remembers what you did; past looting and kills become evidence. | Law 3 : Light 2 : Mind 1 |
| H6 | Commandments | Statues that punish anyone who will not kneel; a clear "aha" moment. | Law 3 : Sound 2 : Earth 1 |
| H7 | Scenario Clause | The area hands everyone a task and a timer; failure punishes all. | Law 3 : Time 2 : Fate 1 |
| H12 | Three-Thought Limit | Only three effects fit on the target; the oldest is pushed out, good or bad. | Law 3 : Mind 2 : Void 2 |
| J37 | Meat Grinder | The first one in pays for everyone; a puzzle and a social choice. | Space 3 : Fate 2 : Blood 1 |
| J40 | Emission | Everyone outdoors runs for a roof before the timer ends. | Storm 4 : Time 2 : Void 1 |
| G3 | Ripening | Every effect on the target ends at once; a lifeline or a disaster depending on timing. | Time 4 : Decay 2 : Life 1 |
| O2 | Living Sound-Word | A comic word stamped on a unit becomes literally true. | Sound 3 : Chaos 2 : Motion 1 |
| I19 | Gilded Curse | A slow turn to gold that pays out coin if the target dies mid-way. | Earth 3 : Light 2 : Fate 1 |
| A7 | Kamaitachi Wind | Damage you cannot see until the wind stops; healers must trust their gut. | Storm 3 : Void 2 : Shadow 1 |
| E8 | Headology | What you do not know cannot fully hurt you; a client trick with real power. | Mind 3 : Law 2 : Void 1 |
| F12 | Word-Spirit | Chat becomes a mechanic; players will make a game of their own lines. | Sound 3 : Fate 2 : Mind 1 |
| K12 | Okuri-inu | A bodyguard that kills you if you trip; every stun in the fight matters. | Shadow 3 : Law 2 : Fate 1 |
| K9 | Gebbeth Shadow | Your own shadow hunts you, and turning to face it pays off. | Shadow 4 : Mind 2 : Light 1 |
| A27 | Lethal Dose | Big heals and big buffs become poison; burst healers must change style. | Decay 3 : Law 2 : Life 1 |
| A33 | Plague Carrier | A whole zone sickens until someone finds the hidden carrier. | Decay 3 : Fate 2 : Blood 1 |
| K31 | Dollhouse | Hit a toy model to hurt the real unit far away; opens puzzle uses too. | Space 3 : Earth 2 : Mind 1 |
| D29 | Mind Wipe | A creature forgets the whole fight and walks home with its wounds. | Mind 3 : Time 2 : Void 1 |
| A21 | Downhill Rot | One flask decides which way is dangerous on a hill. | Decay 3 : Earth 2 : Motion 1 |
| B4 | Death's Door | Surviving hit after hit at zero health on rolls makes the whole group shout. | Fate 3 : Shadow 2 : Life 1 |
| H29 | Fastest Thing Dies | Everyone freezes, and whoever panics first draws the hunter. | Motion 3 : Shadow 2 : Law 1 |
| B40 | Nigredo | Lose every buff, suffer, then come back with all of them doubled. | Decay 3 : Light 2 : Time 1 |
| M1 | Fuligin | A hole in the world that can only be clicked on by its outline. | Shadow 3 : Void 2 : Light 1 |

## 5. Modifiers and catalysts

All 70 rows from tabletop-modifiers.md are kept (none of them was a true duplicate of another), plus 16 modifier-like ideas pulled from the other files, giving **86** in total. Where a row from another file was really a modifier and not a state, it is listed here and, if it also works as a state, it keeps its entry in section 3 too. Rarity: common, uncommon, rare, legendary. "Cap catalysts" change how many effects activate or which ones; "mixing catalysts" act on the essences in the cauldron before effects are picked.

### Timing (when the effects fire)

| Modifier / catalyst | What it does to the brew | Rarity | Feasible as | Sources |
|---|---|---|---|---|
| Suspension Salt | Effects sit dormant on the target for a few pulses, then all fire at once one tier higher. | uncommon | lua | TT |
| Contingency Knot | The brew lies dormant on the drinker until a trigger (below a third of health, stunned, falling), then fires. | rare | lua | TT |
| Timer Fuse | A thrown or trap brew waits a chosen number of seconds; anyone touching it early sets it off. | common | lua | TT |
| Lingering Splash | Area brews splash again at the same spot one pulse later. | common | lua | TT |
| Hidden Payload | When the brew ends on the target, a concealed harmful splash goes off around it. | rare | lua | TT |
| Trojan Draught | Harmful effects are hidden from the tooltip and only start after the helpful ones expire. | rare | lua, client | TT |
| Subroutine Cog | Effects apply one by one, the next each time the target uses an ability. | rare | lua | TT |
| Heartbeat Pulse | Effects pulse at the drinker's "heart rate": faster in combat or while moving, slower at rest. | uncommon | lua | TT |
| Flicker Phase | Effects switch on and off every pulse, but the total duration doubles. | common | lua | TT |
| Shout Seal | Effects stay dormant until the drinker says a chosen word in chat, then run at full power for a fixed window. | uncommon | lua | CO Battle-Cry Key |

### Duration and shape over time

| Modifier / catalyst | What it does to the brew | Rarity | Feasible as | Sources |
|---|---|---|---|---|
| Dwindling Resin | Effects start at the top tier and drop one tier per pulse until they are gone. | common | lua | TT |
| Crescendo Ember | Effects start at T1 and gain a tier each pulse up to the cap, then cut off abruptly. | common | lua | TT |
| Rebound Seal | After every effect ends, the whole set returns once more at half duration. | uncommon | lua | TT |
| Retained Core | When the brew ends, its strongest effect stays on for another full duration. | uncommon | lua | TT |
| Overtime Coil | Effects run one tier low for the first minute of combat, then one tier high for the rest. | common | lua | MA Overtime |
| Fermenting Must | Every effect runs at half strength for double duration. | common | lua | NO Fermentation |
| Echo Drop | The whole brew repeats once at half strength a while after it ends. | uncommon | lua | NO Potion Echo; GA Vurp Echo |

### Targeting (who the effects land on)

| Modifier / catalyst | What it does to the brew | Rarity | Feasible as | Sources |
|---|---|---|---|---|
| Breathable Aroma | A self-only potion becomes a short-range aura that affects everyone nearby, friend and foe. | uncommon | aura, lua | TT |
| Careful Hand | Area brews skip the brewer's party members. | uncommon | lua | TT |
| Long Throw | After landing, every effect leaps to the farthest valid unit within long range. | uncommon | lua | TT |
| Backstabber's Lens | Effects only take hold on units facing away from the brewer. | common | lua | TT |
| Bonded Pair | The first two units hit share every effect: whatever lands on one copies to the other. | rare | lua | TT |
| Living Brew | Each pulse, the whole set of effects hops to the nearest other unit, friend or foe. | rare | lua | TT |
| Overload Flux | A single-target brew hits every valid unit in range, at one tier lower. | rare | lua | TT |
| Thief's Hook | Swaps the brew's weakest effect with the target's strongest buff or debuff. | rare | lua | TT |
| Contagion Spore | Effects copy themselves, one tier lower, onto any unit the target touches or melees. | rare | lua | NO Witches' Jelly; CO Biting Fever |

### Conditions (effects only work, or scale, when something is true)

| Modifier / catalyst | What it does to the brew | Rarity | Feasible as | Sources |
|---|---|---|---|---|
| Moon-and-Stars Dust | Effects only work under open night sky, and under a full moon they gain a tier. | uncommon | lua | TT |
| City Grime | Effects gain a tier indoors or in a city and lose one in the wild. | uncommon | lua | TT |
| Runner's Spur | Effects only apply while the affected unit is moving. | common | lua | TT |
| Still-Water Pearl | Effects only apply while the affected unit stands still. | common | lua | TT |
| Drunkard's Proof | Effect tiers scale with how drunk the drinker is, using the game's existing inebriation level. | uncommon | lua | TT |
| Miser's Coin | Effect tiers scale with the gold the drinker carries, and a slice of that gold is consumed. | rare | lua | TT |
| Last-Stand Thorn | Effects only apply while the affected unit is below half health. | common | lua | TT |
| Quiet Brew | Effects gain a tier when no other player can see the drinker and lose one with a crowd watching. | rare | lua | TT |
| Archetype Mask | Tiers rise the closer the drinker matches a chosen role (tank, healer, damage), judged by its spec. | rare | lua | TT |
| Threshold Shard | If the brewer carries seven or more empty flasks, every effect gains a tier. | common | lua | TT |
| Hellbent Coal | Effects are stronger the emptier the brewer's bags are. | uncommon | lua | TT |
| Planetary Hour Dust | Effect tiers follow the server clock: the hour, the weekday or a holiday each favour some essences. | uncommon | lua | PF Planetary Hour; CO Calendar Charm |
| Maker's Dye | The brew is one tier higher when drunk by the one who brewed it and one tier lower for anyone else. | uncommon | lua | NO Mana Dye |
| Digest Knot | Effects start at T1 and only climb while the drinker performs the brew's "role" action (attacking, lurking, healing). | rare | lua | NO Acting Digestion |

### Transformation (effects change into other effects)

| Modifier / catalyst | What it does to the brew | Rarity | Feasible as | Sources |
|---|---|---|---|---|
| Mutagen Drift | Each pulse one effect is rerolled into another effect of the same essence. | uncommon | lua | TT |
| Form-Wheel Pin | Each effect's essence moves one step around the essence wheel (Heat to Storm, Cold to Shadow and so on). | rare | lua | TT |
| Turncoat End | When the brew expires every effect turns into its opposite for half the original time. | uncommon | lua | TT |
| Mirror Pact | Each effect lands on the target, and its opposite lands on the brewer. | uncommon | lua | TT |
| Prototype Fizz | The real result is rolled when the brew ends: usually the designed effects, sometimes an absurd substitute from the same essences. | uncommon | lua | CO Prototype |

### Cost (pay something extra for more)

| Modifier / catalyst | What it does to the brew | Rarity | Feasible as | Sources |
|---|---|---|---|---|
| Kicker Pinch | At use time the brewer may spend an extra reagent for +1 tier on every effect. | common | lua, client | TT |
| Flashback Ash | After use, the empty flask can be used once more by paying health instead of reagents. | uncommon | lua | TT |
| Buyback Clasp | The brew returns to the bag after use if the brewer pays a large mana cost. | rare | lua | TT |
| Bloodprice Drop | A missing reagent essence can be paid for in health instead. | uncommon | lua | TT |
| Spellburn Ink | At brew time the brewer gives up a chunk of one stat for an hour to raise every tier. | rare | lua | TT |
| Echo Toll | Past half duration, the drinker must pay mana every pulse or the effects end. | common | lua | TT |
| Rising Upkeep | Effects never end on their own, but each pulse costs more than the last to keep them. | rare | lua, client | TT |
| Exploit Bone | Sacrifice a pet or summoned helper at use time to double every effect's duration. | rare | lua | TT |
| Delve Grit | Eats grey junk items from the bag, and each one eaten adds duration. | common | lua | TT |
| Convoke Bell | Every ally within a few yards at use time raises one random effect by a tier. | uncommon | lua | TT |

### Risk (gambles and side effects)

| Modifier / catalyst | What it does to the brew | Rarity | Feasible as | Sources |
|---|---|---|---|---|
| Miscast Grain | Any tier roll that lands on doubles triggers a miscast on the brewer from a minor or major table. | uncommon | lua | TT |
| Warping Vis | Doubles every tier, but every use adds warping to the drinker, which eventually gives a random quirk. | legendary | lua | TT |
| All-or-Nothing Die | Each effect independently rolls either max tier or T1. | uncommon | lua | TT |
| Cypher Strain | Carrying more than three brews with this catalyst makes a random one go off in the bag. | common | lua | TT |
| Madness Spark | If the brew is destroyed, sold or discarded, it goes off on the spot for free. | uncommon | lua | TT |
| Ethereal Mist | The brew evaporates if not used within a minute of brewing, but has one extra effect while fresh. | uncommon | lua | TT |
| Aftermath Ash | Every effect is one tier higher, but on expiry there is a chance of a weakness that lingers long after. | common | lua | GA Afterglow Toll |
| Toxic Residue | Every effect is one tier higher, but the drinker's toxicity rises, and above a threshold new brews weaken and the residue hurts. | common | lua | NO Pill Toxin; GA Toxic Wellspring |
| Wager Seal | On use the brew announces a wager ("land three hits", "take no crit"); winning adds a tier and duration, losing ends the brew. | uncommon | lua | MA The Collector |

### Stacking and protection

| Modifier / catalyst | What it does to the brew | Rarity | Feasible as | Sources |
|---|---|---|---|---|
| Unbreakable Seal | Effects cannot be dispelled or purged, but also cannot be refreshed or stacked. | uncommon | aura, lua | TT; NO Notarised |
| Artifact Shell | The first two harmful effects that would land on the drinker from other sources are blocked. | uncommon | aura, lua | TT |
| Viral Counter | Every time the target uses an ability the brew gains a counter, and at five counters all effects gain a tier. | uncommon | lua | TT |
| Storm Count | The brew is copied once for every other brew the brewer used in the last half minute. | legendary | lua | TT |
| Chorus Root | Every effect gains a tier for each two allies nearby who carry the same brew. | uncommon | lua | CO Thousand Dreamers |

### Cap catalysts (how many effects activate, and which)

| Modifier / catalyst | What it does to the brew | Rarity | Feasible as | Sources |
|---|---|---|---|---|
| Net Sieve | One random effect is dropped, and each remaining effect gains a pulse of duration. | common | lua | TT |
| Prune Ash | The weakest effect is dropped and every other effect gains a tier. | rare | lua | TT |
| Throne Room Crown | The strongest effect is applied twice and takes two effect slots. | rare | lua | TT |
| King's Court Signet | Only the strongest effect activates, but three times over. | legendary | lua | TT |
| Drafter's Quill | The brewer picks which effects activate from a list instead of taking the largest amounts. | rare | client, lua | TT |
| Exhaust Crack | The flask shatters in use (one shot, never stackable) but activates two extra effects past the skill cap. | rare | lua | TT |
| Cascade Dregs | On use, also fires one random cheaper effect drawn from the reagents' unused essences. | rare | lua | TT |
| Dregs Salt | Leftover essences that did not form an effect make one extra minor effect at T1. | uncommon | lua | TT |
| Fusing Salt | The two weakest active effects merge into one effect with their power and duration combined, freeing a slot. | rare | lua | NO Degenerate Fusion |
| Unravel Thread | The strongest effect splits into two weaker effects of the same essence, taking an extra slot past the cap. | rare | lua | NO Degenerate Fusion |

### Mixing catalysts (act on the essences in the cauldron)

| Modifier / catalyst | What it does to the brew | Rarity | Feasible as | Sources |
|---|---|---|---|---|
| Double Essence | One chosen essence counts twice in the mix. | uncommon | lua | TT |
| Hinge Stone | Two essences swap places during mixing (all Heat counts as Cold and the reverse). | uncommon | lua | TT |
| Name Roll | The brew gets a two-word generated name, and the words decide one bonus effect and one bonus modifier. | rare | lua, client | TT |
| Morph Wax | The brew shows as a nameless grey bottle to everyone, the drinker included, until it is used. | common | client | TT |
| Mercurial Quirk | Each recipe rolls one permanent quirk on its first brew (glows, summons sprites, sings) and keeps it forever. | legendary | lua | TT |
| Twin Bottle | Two finished brews of the same form are merged into one flask, keeping every effect of both. | legendary | lua | TT |
| Copper Mirror | Copies one reagent's essences in the mix, but eats a random other reagent as its fee. | rare | lua | NO Mirror Fee |

## 6. Mixing-rule ideas

The novels and games files had "Ideas for the mixing system itself" sections (16 + 15 bullets). Merged and deduplicated, they come to 25 ideas. Each line ends with how it could fit the FORM + REAGENTS + CATALYSTS design.

1. **Ratio decides identity, purity decides tier** (Potionomics magimins; xianxia pill grades). The kind of brew comes from the proportions of essences, and how close the mix sits to the target ratio sets the grade. *Fit:* each designed recipe is a target ratio; distance from it maps to T1..T5, and seed-hidden uniques simply have very tight targets.
2. **Essence wheel with opposites and fusions** (Magicka; Kingdom of Loathing; Reverend Insanity dao marks). Opposite essences cancel, repeated essences reinforce, and some pairs fuse into a third state (Heat + Cold gives Steam, Cold + Storm gives charged ice). *Fit:* cancel opposite pairs (Heat/Cold, Life/Decay, Light/Shadow, Law/Chaos, Time/Space) before the skill cap picks the largest amounts, and let named fusions add a bonus effect.
3. **Main reagent and stabilisers** (Lord of the Mysteries formulas). One main reagent sets the path, supporting ones stabilise it, and leaving a stabiliser out still works but adds a loss-of-control risk. *Fit:* the reagent with the largest single essence is the "main"; a brew without a second reagent of a neighbouring essence rolls a small mishap rider.
4. **Order and digestion** (Lord of the Mysteries sequences). A higher-tier brew requires the lower one to have been drunk and "digested" first, and a brew reaches full strength only through acting its role. *Fit:* store a digest condition on long elixirs (see Acting Digestion, H20, and the Digest Knot catalyst); T4-T5 of an effect unlock only after its T3 was digested.
5. **Living reagents with upkeep** (Reverend Insanity Gu). Two living reagents plus a catalyst refine into a higher rank, with a success chance and a real loss on failure; some need feeding and refuse a weak master. *Fit:* a small family of rare living reagents that decay unless fed, and that only obey brewers above an alchemy skill threshold.
6. **Duo and combo effects** (Hades duo boons; Gu killer moves). When two effect families are active on one unit at once, a third named effect switches on, beyond the sum of the parts. *Fit:* a table of pairs (Drenched + any Storm effect, Dead Water + Living Water, Doom Mark + parry) that trigger a bonus state, no cauldron needed.
7. **Heat control and furnace blow-ups** (xianxia furnaces; Lord of the Mysteries rituals). Brewing tracks heat, overheating ruins or explodes the batch, and a peak-grade result summons a small "tribulation" hazard the brewer must survive to keep it. *Fit:* an optional hand-mixing step with a heat bar; peak results spawn a brief hazard at the cauldron.
8. **Recipe map navigation** (Potion Craft). Each reagent is a vector that moves the brew's marker across a 2D map of effects; grinding lengthens the move, water pulls back toward the centre, danger zones ruin the brew, and landing exactly on an icon gives the top tier. *Fit:* lay the essence space out as a map so players discover recipes by steering rather than by reading a list.
9. **Materials react on contact and leave surfaces** (Noita; Divinity: Original Sin; S.T.A.L.K.E.R. anomalies). Liquids are reagents first: A + B in the flask or on the ground gives C, splashes leave surfaces that later essences transform (water freezes, ignites to steam, charges to a shock pool), and area brews leave a residue reagent flavoured by their effect. *Fit:* splash and smoke forms leave a surface object with its own state, and a few recipes only work brewed inside a matching hazard zone.
10. **Global essence shift** (Noita fungal shift). A rare brew swaps one essence's identity for another for the session. *Fit:* a legendary catalyst that rewrites the recipe book for a server day; high stakes and a talking point.
11. **Brew load instead of a hard cap** (Caves of Qud overdose; The Witcher toxicity; xianxia pill toxicity; Terraria potion sickness). Each brew adds to a toxicity bar; going over rolls a save that grows harder with each extra brew, failure applies the brew's authored overdose form, and healing brews share one lockout. *Fit:* sits beside the 3/4/5 effect cap as a second limit on how many brews a unit can carry; some effects (Toxic Wellspring, P21) only work at high toxicity.
12. **Every strong buff leaves an aftermath** (Dungeon Crawl berserk; Risk of Rain tonic). When a strong brew ends its inverse lingers, and better reagents shorten the aftermath rather than adding power. *Fit:* a default aftermath for high-tier helpful effects, with the Aftermath Ash catalyst as the opt-in gamble.
13. **Buildup meters for harmful splashes** (Elden Ring; Bloodborne). Harmful splashes fill a meter rather than a timer and fire at 100%; ward brews raise the cap or drain it. *Fit:* gives repeat splashes a purpose and suits the poise and stamina combat (see Building Affliction, A43).
14. **Unidentified by colour** (Binding of Isaac pills). Each server week or character, unknown brews map their appearance to a random effect; the first sip identifies it for the whole guild, and a luck perk flips harmful results into their Ward form. *Fit:* uses the Morph Wax idea at server scale; strong for seed-hidden uniques.
15. **Repeat the last brew** (Isaac's Vurp; Lord of the Mysteries potion echo). A reagent duplicates the last brew effect taken, one tier higher. *Fit:* the Echo Drop catalyst and Potion Echo effect (L6) cover it.
16. **Procedural trigger and outcome** (Caves of Qud cooking). Random reagents roll "whenever X, chance of Y" effects from weighted tables of triggers (hit taken, low health, kill, cast) and outcomes (blink, gas burst, heal, spawn an ally), with rare rows carrying a small catastrophic chance. *Fit:* a generator for the seed-hidden unique pool beyond the hand-designed 41.
17. **Hand-made beats bulk** (Log Horizon). Bulk-crafted brews come out at base tier, while a hand-mixing step unlocks hidden potency. *Fit:* fast "craft all" for T1-T2 supplies, and the manual mixing interaction (ideas 7 and 8) for higher tiers.
18. **Maker's dye and full balance** (Ascendance of a Bookworm). Reagents take on their user's mana, making a brew strongest for its maker, and an all-essence mix in perfect balance unlocks rare results. *Fit:* the Maker's Dye catalyst, plus a rule that a mix containing many essences in equal amounts unlocks a special family of effects.
19. **Merge and split as verbs** (That Time I Got Reincarnated as a Slime). Fusing two effects into one stronger effect, or splitting one into two weaker ones, is a mixing action of its own. *Fit:* the Fusing Salt and Unravel Thread cap catalysts.
20. **Duplication with a fee** (I Shall Seal the Heavens copper mirror). A rare reagent copies another ingredient but takes something random as payment. *Fit:* the Copper Mirror mixing catalyst.
21. **Conservation of essence** (Lord of the Mysteries). Power is never destroyed: rare essences come only from slain creatures, and failed brews drop a reclaimable essence instead of vanishing. *Fit:* failed or overheated brews return part of their essences as a "dregs" reagent.
22. **Probe reagents** (S.T.A.L.K.E.R. bolt throwing). Cheap reagents that reveal the dominant essence of an unknown mix or a hidden hazard. *Fit:* a common reagent that, dropped into a brew, shows its essence totals before committing.
23. **First discovery** (Realm of Arkon). The first player to brew a combination gets a one-off bonus or names it. *Fit:* the natural reward for finding a seed-hidden unique; the name could be shown on the server.
24. **Exclusive lines** (A Certain Magical Index; Re:Zero witch factors). Some top effects are exclusive, one per unit or one per server at a time, and mixing two exclusive lines always backfires. *Fit:* tag a handful of uniques as server-exclusive while held; a second brewer gets a misfire.
25. **Ritual conditions while brewing** (Lord of the Mysteries rituals). Higher tiers need a place, a time of day or a deed done while brewing. *Fit:* the condition catalysts (Moon-and-Stars Dust, City Grime, Planetary Hour Dust) applied at brew time instead of at drink time.
