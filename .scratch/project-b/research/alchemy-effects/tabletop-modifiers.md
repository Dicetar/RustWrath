# Experimental alchemy: ideas from tabletop RPGs and card games

Research pass over obscure tabletop and card-game magic for the alchemy system (FORM + REAGENTS -> EFFECTS, CATALYSTS -> MODIFIERS).
Everything is paraphrased and renamed; "Inspired by" names the source idea, not a copied text.

Feasibility tags:
- `aura`: can be a spell aura (existing or custom DBC/spell_dbc row) applied by the server.
- `lua`: needs ALE/Eluna scripting (timers, hooks, helper creatures, teleports, phase masks, stat bookkeeping).
- `client`: needs the custom client (HUD, camera, screen effects, input, tooltip changes).

Element hints use the existing ten (Heat, Cold, Motion, Life, Decay, Earth, Light, Mind, Storm, Shadow). New themes proposed where nothing fits: **Time**, **Fortune**, **Space**, **Metal**, **Blood**, **Void**.

Already in the game and skipped unless the twist is new: plain DoTs/bursts of any school, heal/HoT, speed/slow/haste, stats, armor, resists, absorbs, damage done/taken %, healing taken, spell power, crit, mana regen, thorns, max health, size, root, stun, fear, disorient, silence, water breathing/walking, slow fall, blind, threat, stealth detection, swim speed, immunities, knockback, aggro radius.

---

## Part 1: Effects (81)

| Effect (our own name) | What it does (one sentence) | Inspired by | Helpful / Harmful / Both | Ward form (or —) | Feasible as | Element hints |
|---|---|---|---|---|---|---|
| Rewind Tincture | When the state ends the unit snaps back to the position, health and mana it had when the state began. | Electric Bastionland, Phase Tonic | Both | Triggers early on a killing blow, rewinding instead of dying (once) | lua | Time, Mind |
| Proxy Chain | All units carrying this state split any damage one of them takes evenly among the group. | Electric Bastionland, Proxy Chain | Both | Only allies are linked, and the link only shares incoming damage, never healing | lua | Blood, Earth |
| Borrowed Eye | The brewer can switch their camera to the affected unit's viewpoint while the state lasts. | Into the Odd style arcana (a detached eye) | Helpful (scouting) | The affected unit instead sees through the brewer's eyes, warning it of what's behind | client, lua | Mind, Light |
| Frozen Hourglass Sleep | The unit falls into a deep sleep in which its own cooldowns, buffs and debuffs stop ticking; only a large hit wakes it. | Agents of the Odd arcana (sleep where time stops) | Harmful | Sleeping ally takes no damage and resumes later with everything intact | aura, lua | Time, Cold |
| Featherbone | The unit becomes weightless: it jumps very high, drifts when falling, and any knockback throws it three times as far. | Agents of the Odd (weightless relic) | Both | Weightless but anchored: high jumps and drift with knockback immunity | aura, lua | Motion, Storm |
| Ghost Milk | The unit becomes half-intangible: half of melee swings pass through it, but it cannot loot, mine, open doors or pick up items. | Agents of the Odd (ghost milk) | Both | Only the miss chance, without the interaction lockout | aura, lua | Shadow, Void |
| Forgettable | Enemies lose interest unnaturally fast: threat on the unit decays every second and creatures stop chasing it sooner. | Agents of the Odd (disenchanted coat) | Helpful | — | lua | Mind, Shadow |
| Glory-Hand Smoke | A cloud in which every unit is paralysed except the one who made the brew. | Agents of the Odd (hand of glory) | Harmful | Allies inside the cloud are immune to stuns and roots | aura | Shadow, Decay |
| Sun Truce | Nobody who can see the affected unit can attack anybody, the unit included, while it stays visible. | Agents of the Odd (sun medallion) | Both | Only hostile units near the bearer are pacified | aura, lua | Light |
| Ravenous Hunger | The unit loses health every few seconds unless it is eating or drinking, and creatures stop to eat corpses instead of fighting. | Agents of the Odd (hungry grass), Bastionland (hunger clamp) | Harmful | Eating or drinking also restores double while the state lasts | lua | Decay, Life |
| Imprint | The first unit the target sees after the state lands becomes its fixation: it follows that unit around and will not attack it. | Electric Bastionland (imprint capsule) | Harmful (soft charm) | Ally imprints on the brewer, gaining speed whenever it moves toward them | lua | Mind |
| Rude Spirits | The target briefly turns on its own side, attacking its nearest friend. | Electric Bastionland (jerk sprite) | Harmful | — | lua | Mind, Shadow |
| Devil Salts | Instantly wakes or frees a unit from sleep, fear, stun or "dead-on-the-floor" feign states, but it spends a few seconds thrashing in panic. | Electric Bastionland (devil salts) | Both | No panic phase, at the cost of a lower tier | lua | Heat, Mind |
| Berserk Gland | Below a third of health the unit's melee hits much harder while its spells and ranged shots weaken. | Electric Bastionland (berserker gland) | Both | Below a third of health the unit takes less melee damage instead | aura, lua | Blood, Heat |
| Terror-Mite Host | The unit gains thick hide and a spit attack, then at the end coughs up a few hostile larvae. | Electric Bastionland (terrormite) | Both | Larvae hatch friendly to the host | lua | Decay, Earth |
| Boneless | The unit's body goes rubbery: it slides free of roots and snares but cannot hold a weapon. | Electric Bastionland (primordial slime) | Both | Immunity to roots/snares only, weapons kept, at -1 tier duration | aura | Life, Motion |
| Gum Homunculus | A miniature copy of the target pops into existence and fights for the brewer, wearing the target's face. | Electric Bastionland (homunculus gum) | Helpful (for brewer) | The copy fights for the target instead and taunts its enemies | lua | Life, Mind |
| Shadow Unstitched | The target's shadow peels off and fights on its own, as a dark copy loyal to the brewer. | DCC mercurial magic (shadowcaster) | Harmful | The shadow fights for its owner | lua | Shadow |
| Pixie Lift | The unit floats a few yards up and drifts, unable to strike grounded targets in melee or be struck by them. | DCC mercurial magic (pixie dust) | Both | Floats only while the unit is out of combat, landing gently when attacked | aura, lua | Storm, Motion |
| Blinding Mist | A dense fog surrounds the unit and blinds everyone inside it, the unit too. | DCC mercurial magic (mistbound) | Harmful | Fog blinds only those entering from outside; allies inside see normally | aura, client | Cold, Shadow |
| Beacon Glow | The unit glows brightly: stealth breaks, it can be seen from far away and ranged attacks against it rarely miss. | DCC mercurial magic (elven lights) | Harmful | Glow lights up allies around it, raising their hit chance | aura, client | Light |
| Paradox Unmake | The target's last action is undone with even odds: its last spell is refunded and put back on cooldown, or its last damage taken is reversed. | DCC mercurial magic (paradox), Troika (undo) | Both | Only the "undo the last damage taken" branch | lua | Time, Fortune |
| Fey Shape | The target becomes a small harmless fey critter that takes double damage from weapons. | DCC mercurial magic (fey mien) | Harmful | The ally becomes a fey critter that cannot be targeted by spells | aura | Life, Mind |
| Magic Drought | The unit cannot cast anything but also cannot be affected by spells, friend or foe. | DCC mercurial magic (elder magic) | Both | — (symmetrical) | aura | Void |
| Astral Split | The unit's spirit leaves its body to roam freely while the body stands helpless where it was, then snaps back. | DCC mercurial magic (astral body), Mage spirit magic | Both | Body is untargetable while the spirit roams | lua, client | Shadow, Mind |
| Future Twin | A ghostly copy of the unit from a few seconds ahead appears and repeats its next actions, then both vanish if the copy dies. | DCC mercurial magic (chronomancer) | Helpful | — | lua | Time |
| Oathbound | The unit is bound by one random taboo (do not move backward, do not use the same ability twice in a row, only hit your last attacker); breaking it hurts. | DCC mercurial magic (oathmagic), Mage Fate arcanum | Harmful | The taboo is chosen by the drinker and keeping it grants a stacking bonus | lua, client | Mind, Fortune |
| Grasping Green | Every step the unit takes has a chance to snag it in vines for a moment. | DCC mercurial magic (power of the green) | Harmful | Vines snag enemies that step next to the unit | lua | Life, Earth |
| Void Lure | Each spell cast near the unit has a chance to tear open a small hostile void wisp. | DCC mercurial magic (defiler) | Harmful | Wisps that appear are bound to the unit's side | lua | Void, Shadow |
| Court of Rot | Around the unit, food spoils, other units' healing-over-time stops working, and animals flee. | DCC mercurial magic (court of chaos) | Harmful | Only enemies near the unit lose their healing-over-time | aura, lua | Decay |
| Lightless Halo | All light near the unit fails: the screen darkens for anyone inside and nameplates beyond a few yards disappear. | DCC mercurial magic (dark magic) | Harmful | Allies inside see normally while enemies are blinded beyond a short range | client, aura | Shadow |
| Rooted Circle | The unit gains a huge defence bonus that vanishes the moment it moves. | DCC mercurial magic (arcane circle) | Helpful | — | aura, lua | Earth, Light |
| Gravity Flip | The unit falls upward for a moment, then hangs and slowly drifts down. | Numenera cyphers (gravity nullifier style) | Harmful | Ally is launched upward and glides, as an escape | lua | Motion, Storm |
| Stasis Shell | The unit is frozen in time: untouchable, unable to act, with all its timers paused. | Numenera cyphers (stasis), 1e temporal stasis | Both | — (same thing, used on allies to save them) | aura | Time, Cold |
| Reality Spike | The unit is nailed to its exact point in space: it cannot be moved, pulled, knocked or teleported, and cannot walk, but can still act. | Numenera (reality spike cypher) | Both | Brewer chooses: ally becomes an unmovable anchor that can still walk slowly | aura | Earth, Space |
| Unwalled | The unit stops colliding with creatures and can walk straight through crowds and enemy lines. | Numenera (phasing cyphers) | Helpful | — | lua, client | Motion, Void |
| Mind Wipe | A creature forgets the fight entirely and walks back to idle, keeping the damage it already took. | Numenera (memory cyphers), Agents of the Odd (dark river water) | Harmful | Ally forgets its fears: all mind effects are cleansed | lua | Mind |
| Slick Footing | The unit skids: it keeps sliding after it stops moving and turns slowly, as on ice. | Numenera (friction reducer) | Harmful | The slide is kept as extra momentum, a speed burst on stopping | client | Cold, Motion |
| Borrowed Face | The unit looks like a chosen creature, and creatures of that kind ignore it until it attacks. | Numenera (visage changer), Agents of the Odd (secret identity) | Helpful | — | aura, lua | Mind, Shadow |
| Leaden | The unit becomes very heavy: immune to knockback, sinks in water, cannot jump, and its blows hit harder. | Numenera (density cyphers), WFRP Lore of Metal | Both | Weight without the sinking and jump loss | aura, lua | Earth, Metal |
| Hush Bubble | A zone in which no sound carries: creatures inside cannot call nearby allies for help. | Numenera (sound dampener), GURPS silence | Both | — | lua | Mind, Shadow |
| Tracer Tag | The unit shows on the brewer's minimap through walls, and finisher-style attacks against it deal extra. | Netrunner (tags), Numenera (tracer) | Harmful | Ally is shown to the whole party on the minimap | client, lua | Light, Mind |
| Place Swap | When the state ends, the unit and the brewer trade places instantly. | 2e benign transposition | Both | Swap happens when the ally drops below a third of health | lua | Space |
| Death Mask | The unit looks dead to enemies, dropping out of combat until it acts. | 1e/2e feign death | Helpful | — | aura | Shadow, Decay |
| Contagious Laughter | The unit collapses laughing and cannot act, and anyone watching nearby may catch the fit. | D&D hideous laughter | Harmful | — | aura, lua | Mind |
| Compelled Dance | The unit can only dance: it moves in a jig and cannot dodge, parry or block. | D&D irresistible dance | Harmful | — | aura, lua | Mind, Motion |
| Hesitation | Every ability the unit starts has a short delay before it actually goes off, instant ones included. | Spell Compendium (hesitate) | Harmful | — | lua | Mind, Time |
| Bloodsplit | The unit instantly loses half its current health and staggers for a moment. | Spell Compendium (avasculate) | Harmful | — | lua | Blood, Shadow |
| Ghost Edge | The unit's weapon hits ignore armour entirely. | Spell Compendium (wraithstrike) | Helpful | — | aura | Shadow |
| Paper Body | The unit turns paper-thin: hits from the sides miss, but hits from front or back deal triple. | 1e/2e duo-dimension | Both | — | lua, client | Space |
| Butterfingers | The unit's attacks and casts sometimes fizzle, and it may drop its weapon. | 1e/2e fumble, GURPS spasm | Harmful | — | aura, lua | Mind, Motion |
| Looping Maze | Walking past the edge of a small zone puts the unit back on the opposite edge. | Planescape (Lady of Pain's mazes) | Harmful | Enemies cannot enter the zone from outside; they loop back out | lua | Space |
| Veiled | Nothing can target the unit with a single-target spell, hostile or friendly. | MTG shroud | Both | Only hostile spells are blocked (hexproof), at shorter duration | aura | Void, Shadow |
| Witherbite | Damage the unit deals also lowers the victim's maximum health until the fight ends. | MTG wither/infect | Helpful | — | lua | Decay |
| Persist | If the unit dies it rises at a third of its health, weaker, and can only do this once. | MTG persist/undying | Both | On an enemy: it rises fighting for the brewer | lua | Life, Shadow |
| Soul Pair | Two units share every buff that either of them gets. | MTG soulbond | Helpful | Two enemies share every debuff | lua | Mind, Life |
| Evolving | The unit gains a stack of power every time a stronger creature comes near it. | MTG evolve | Helpful | — | lua | Life |
| Mana Scar | The unit's maximum mana, rage or energy is cut while the state lasts. | Netrunner (brain damage), Dominion (militia) | Harmful | — | aura, lua | Mind, Void |
| Dud Cards | Each ability the unit uses has a chance to fire an empty dud instead. | Dominion (curse cards), Slay the Spire (dazed) | Harmful | — | lua | Mind, Fortune |
| Scrambled Costs | Every ability's resource cost is rerolled each time the unit uses it. | Slay the Spire (confusion) | Harmful | Costs reroll only downward | lua, client | Mind, Fortune |
| Mounting Burden | Each ability the unit uses makes it take slightly more damage, stacking. | Slay the Spire (slow on Giant Head) | Harmful | Each ability the ally uses makes it take a bit less damage | lua | Time, Earth |
| Intangible | All damage the unit takes is reduced to a token sliver. | Slay the Spire (intangible) | Helpful | — | aura | Void, Shadow |
| Fragile Wards | Shields and absorbs placed on the unit are only half as strong. | Slay the Spire (frail) | Harmful | Shields on the ally are stronger | aura | Decay, Void |
| Momentum Bank | The unit stores charge while running and releases it as a burst of speed or damage when it stops. | Unknown Armies (kinetomancy) | Helpful | — | lua | Motion |
| Coin Fate | Every attack by or against the unit either crits or misses, nothing in between. | Unknown Armies (entropomancy), Mage Entropy sphere | Both | Only the unit's own attacks are coinflips | lua | Fortune |
| Gold Blood | Damage the unit takes is partly paid out of its gold instead of its health. | Unknown Armies (plutomancy) | Both | — | lua | Fortune, Metal |
| Drunken Grace | The unit's view sways and its movement drifts, but its spells hit much harder. | Unknown Armies (dipsomancy) | Both | — | client, aura | Mind, Heat |
| Scar Ink | Each time the unit is hurt it gains a small stacking stat bonus. | Unknown Armies (epideromancy) | Helpful | — | lua | Blood |
| Wizard Eye | A floating eye appears where the brew landed and the brewer can look through it. | GURPS Magic (wizard eye) | Helpful | — | lua, client | Light, Mind |
| Itch | Every few seconds the unit stops for a moment to scratch. | GURPS Magic (itch) | Harmful | — | lua | Life, Decay |
| Liquid Body | The unit turns to water: physical damage passes through it but it cannot make physical attacks. | GURPS Magic (body of water) | Both | — | aura | Cold, Life |
| Metalburn | The unit takes damage that scales with how much armour it wears; plate suffers worst. | WFRP Lore of Metal (searing doom) | Harmful | Armour-wearing allies gain extra armour from the same scaling | lua | Metal, Heat |
| Tightening Net | Every move the unit makes pulls the net tighter, stacking a slow that only decays while it stands still. | WFRP Lore of Light (net of Amyntok) | Harmful | — | lua | Light, Earth |
| Mind-Blade | The unit's melee damage is driven by its intellect and spell power instead of strength. | WFRP Lore of Shadows (mindrazor) | Helpful | — | lua | Mind, Shadow |
| Capillary Curse | Every living creature near the unit bleeds lightly; the undead are untouched. | MÖRK BORG unclean scrolls | Harmful | Only hostile living creatures near the unit bleed | aura | Blood, Decay |
| Misery Clock | A visible countdown appears over the unit; if it reaches zero without being cleansed, something nasty fires. | MÖRK BORG (misery/doom clock) | Harmful | Countdown that delivers a big heal at zero | lua, client | Time, Shadow |
| Warped | Each magical effect that lands on the unit adds warping, and at enough warping it gains a random quirk. | Ars Magica (warping) | Harmful | — | lua | Void, Mind |
| Paradox Spirit | A hostile paradox spirit appears and hunts the unit until the state ends. | Mage: the Ascension (paradox spirits) | Harmful | — | lua | Void, Time |
| Witnessed | The unit's own spells are weaker for each other unit that can see it. | Mage (coincidental vs vulgar magic) | Harmful | The unit's spells grow stronger the fewer witnesses there are | lua | Mind, Shadow |
| Time Skip | The unit vanishes and reappears a few seconds later in the same spot, missing everything in between. | Mage Time sphere | Both | — | lua | Time |
| Probability Lean | Random outcomes around the unit lean its way: better procs, but its enemies' crits also rise. | Mage Entropy sphere | Both | — | lua | Fortune |

Count: **81** effects.

---

## Part 2: Modifiers and catalysts (70)

| Modifier / catalyst (our own name) | What it does to the brew | Inspired by | Rarity | Feasible as |
|---|---|---|---|---|
| Suspension Salt | Effects sit dormant on the target for a few pulses, then all fire at once one tier higher. | MTG suspend | uncommon | lua |
| Rebound Seal | After every effect ends, the whole set returns once more at half duration. | MTG rebound | uncommon | lua |
| Dwindling Resin | Effects start at the top tier and drop one tier per pulse until they're gone. | MTG vanishing/fading | common | lua |
| Crescendo Ember | Effects start at T1 and gain a tier each pulse up to the cap, then cut off abruptly. | Slay the Spire (demon form) | common | lua |
| Flicker Phase | Effects switch on and off every pulse, but the total duration doubles. | MTG phasing | common | lua |
| Heartbeat Pulse | Effects pulse at the drinker's "heart rate": faster in combat, faster while moving, slower at rest. | Unknown Armies body magick | uncommon | lua |
| Contingency Knot | The brew lies dormant on the drinker until a trigger (below a third of health, stunned, falling) and then fires. | D&D contingency | rare | lua |
| Timer Fuse | A thrown or trap brew waits a chosen number of seconds; anyone touching it early sets it off. | Pathfinder (delayed bomb) | common | lua |
| Lingering Splash | Area brews splash again at the same spot one pulse later. | Pathfinder (sticky bomb) | common | lua |
| Hidden Payload | When the brew ends on the target, a concealed harmful splash goes off around them. | Pathfinder (tainted infusion) | rare | lua |
| Trojan Draught | Harmful effects are hidden from the tooltip and only start after the helpful ones expire. | Pathfinder (nostrum) | rare | lua, client |
| Twin Bottle | Two finished brews of the same form are merged into one flask, keeping every effect of both. | Pathfinder (combine extracts) | legendary | lua |
| Breathable Aroma | A self-only potion becomes a short-range aura that affects everyone nearby, friend and foe. | Pathfinder (aromatic extract) | uncommon | aura, lua |
| Careful Hand | Area brews skip the brewer's party members. | Pathfinder (precise bomb) | uncommon | lua |
| Long Throw | After landing, every effect leaps to the farthest valid unit within long range. | DCC wild targeting | uncommon | lua |
| Backstabber's Lens | Effects only take hold on units facing away from the brewer. | D&D / rogue flanking | common | lua |
| Bonded Pair | The first two units hit share every effect; whatever lands on one copies to the other. | MTG soulbond | rare | lua |
| Living Brew | Each pulse, the whole set of effects hops to the nearest other unit, friend or foe. | DCC mercurial magic (living spell) | rare | lua |
| Unbreakable Seal | Effects cannot be dispelled or purged, but also cannot be refreshed or stacked. | MTG shroud / split second | uncommon | aura, lua |
| Cascade Dregs | On use, also fires one random cheaper effect drawn from the reagents' unused essences. | MTG cascade | rare | lua |
| Storm Count | The brew is copied once for every other brew the brewer used in the last half minute. | MTG storm | legendary | lua |
| Mirror Pact | Each effect lands on the target, and its opposite lands on the brewer. | Mage paradox backlash | uncommon | lua |
| Kicker Pinch | At use time the brewer may spend an extra reagent for +1 tier on every effect. | MTG kicker | common | lua, client |
| Overload Flux | A single-target brew hits every valid unit in range, at one tier lower. | MTG overload | rare | lua |
| Flashback Ash | After use, the empty flask can be used once more by paying health instead of reagents. | MTG flashback | uncommon | lua |
| Buyback Clasp | The brew returns to the bag after use if the brewer pays a large mana cost. | MTG buyback | rare | lua |
| Madness Spark | If the brew is destroyed, sold or discarded, it goes off on the spot, free. | MTG madness | uncommon | lua |
| Delve Grit | Consumes grey junk items from the bag; each one eaten adds duration. | MTG delve | common | lua |
| Convoke Bell | Every ally within a few yards at use time raises one random effect by a tier. | MTG convoke | uncommon | lua |
| Threshold Shard | If the brewer carries seven or more empty flasks, every effect gains a tier. | MTG threshold | common | lua |
| Hellbent Coal | Effects are stronger the emptier the brewer's bags are. | MTG hellbent | uncommon | lua |
| Exploit Bone | Sacrifice a pet or summoned helper at use time to double every effect's duration. | MTG exploit | rare | lua |
| Bloodprice Drop | A missing reagent essence can be paid for in health instead. | MTG Phyrexian mana | uncommon | lua |
| Morph Wax | The brew shows up as a nameless grey bottle to everyone, the drinker included, until it is used. | MTG morph | common | client |
| Moon-and-Stars Dust | Effects only work under open night sky; under a full moon they gain a tier. | DCC mercurial magic (moon and stars) | uncommon | lua |
| City Grime | Effects gain a tier indoors or inside a city and lose one in the wild. | Unknown Armies (urbanomancy) | uncommon | lua |
| Runner's Spur | Effects only apply while the affected unit is moving. | Unknown Armies (kinetomancy) | common | lua |
| Still-Water Pearl | Effects only apply while the affected unit stands still. | DCC mercurial magic (arcane circle) | common | lua |
| Drunkard's Proof | Effect tiers scale with how drunk the drinker is (uses the game's inebriation level). | Unknown Armies (dipsomancy) | uncommon | lua |
| Miser's Coin | Effect tiers scale with the gold the drinker carries, and a slice of that gold is consumed. | Unknown Armies (plutomancy) | rare | lua |
| Last-Stand Thorn | Effects only apply while the affected unit is below half health. | MTG bloodied / hellbent | common | lua |
| Turncoat End | When the brew expires every effect turns into its opposite for half the original time. | Mage paradox | uncommon | lua |
| Thief's Hook | Swaps the brew's weakest effect with the target's strongest buff or debuff. | Dominion (thief), Mage Correspondence | rare | lua |
| Mutagen Drift | Each pulse one effect is rerolled into another effect of the same element. | MTG mutate, Pathfinder mutagens | uncommon | lua |
| Form-Wheel Pin | Each effect's element moves one step around the element wheel (Heat to Storm, Cold to Shadow...). | Ars Magica (Forms) | rare | lua |
| Spellburn Ink | At brew time the brewer gives up a chunk of one stat for an hour to raise every tier. | DCC spellburn | rare | lua |
| Echo Toll | Past half duration, the drinker must pay mana every pulse or the effects end. | MTG echo | common | lua |
| Rising Upkeep | Effects never end on their own, but each pulse costs more than the last to keep them. | MTG cumulative upkeep | rare | lua, client |
| Mercurial Quirk | Each recipe rolls one permanent quirk on first brew (glows, summons sprites, sings) that it keeps forever. | DCC mercurial magic | legendary | lua |
| Miscast Grain | Any tier roll that lands on doubles triggers a miscast from a minor/major table on the brewer. | WFRP miscasts | uncommon | lua |
| Warping Vis | Doubles every tier, but every use adds warping to the drinker that eventually gives a random quirk. | Ars Magica (vis, warping) | legendary | lua |
| All-or-Nothing Die | Each effect independently rolls max tier or T1. | Unknown Armies (entropomancy) | uncommon | lua |
| Net Sieve | One random effect is dropped; the remaining effects gain a pulse of duration each. | Netrunner (net damage) | common | lua |
| Prune Ash | The weakest effect is dropped and every other effect gains a tier. | Dominion (chapel / trashing) | rare | lua |
| Dregs Salt | Leftover essences that did not form an effect make one extra minor effect at T1. | Owner brief, Maze Rats generators | uncommon | lua |
| Throne Room Crown | The strongest effect is applied twice (it takes two effect slots). | Dominion (throne room) | rare | lua |
| King's Court Signet | Only the strongest effect activates, but three times over. | Dominion (king's court) | legendary | lua |
| Drafter's Quill | The brewer picks which effects activate from a list instead of taking the strongest. | Dominion kingdom choice, deckbuilder drafts | rare | client, lua |
| Artifact Shell | The first two harmful effects that would land on the drinker from other sources are blocked. | Slay the Spire (artifact) | uncommon | aura, lua |
| Retained Core | When the brew ends, its strongest effect stays on for another full duration. | Slay the Spire (retain) | uncommon | lua |
| Exhaust Crack | The flask shatters in use (one shot, never stackable) but activates two extra effects. | Slay the Spire (exhaust) | rare | lua |
| Ethereal Mist | The brew evaporates if not used within a minute of brewing, but it has one extra effect while fresh. | Slay the Spire (ethereal) | uncommon | lua |
| Subroutine Cog | Effects apply one by one, the next each time the target uses an ability. | Netrunner (ice subroutines) | rare | lua |
| Viral Counter | Every time the target uses an ability the brew gains a counter; at five counters all effects gain a tier. | Netrunner (virus counters) | uncommon | lua |
| Cypher Strain | Carrying more than three brews with this catalyst makes a random one go off in the bag. | Numenera (cypher limit) | common (it's a drawback) | lua |
| Quiet Brew | Effects grow a tier when no other player can see the drinker and lose one with a crowd watching. | Mage (coincidental magic) | rare | lua |
| Archetype Mask | Tiers rise the closer the drinker matches a chosen role (tank, healer, damage), judged by their spec. | Unknown Armies (avatars) | rare | lua |
| Double Essence | One chosen element essence counts twice in the mix. | Ars Magica (vis of a Form) | uncommon | lua |
| Hinge Stone | Two elements swap places during mixing (all Heat counts as Cold and vice versa). | Ars Magica Techniques, owner brief | uncommon | lua |
| Name Roll | The brew gets a two-word generated name, and the words decide one bonus effect and one bonus modifier. | Maze Rats spell generator | rare | lua, client |

Count: **70** modifiers / catalysts.

---

## Ten favourites

1. **Proxy Chain** (effect): splitting damage across a group is simple to script and makes splash forms and contagion catalysts suddenly tactical.
2. **Rewind Tincture** (effect): a time-snapback is a big, readable moment; its ward form (rewind instead of dying) is a perfect rare save.
3. **Paper Body** (effect): facing-based hits that miss from the side and triple from front/back give melee a positional minigame.
4. **Looping Maze** (effect): Planescape-style wraparound zones are cheap with a Lua teleport and feel properly alchemical-weird.
5. **Misery Clock** (effect): a visible doom countdown on a unit uses the custom client well and creates urgency for cleansers.
6. **Living Brew** (modifier): effects that wander to the nearest unit every pulse turn any brew into a hot potato.
7. **Mercurial Quirk** (modifier): each recipe getting one permanent random personality makes every brewer's recipe book unique.
8. **Storm Count** (modifier): copying the brew for each recent brew rewards fast multi-brew turns, which is exactly an alchemist's fantasy.
9. **King's Court Signet** (cap catalyst): giving up all effects but one, tripled, is a clean high-risk choice in the cap system.
10. **Drunkard's Proof** (modifier): the game already tracks inebriation, so scaling tiers off how drunk you are is cheap and very funny.

---

## Sources consulted

- Archives of Nethys, Pathfinder 1e alchemist discoveries: https://aonprd.com/AlchemistDiscoveries.aspx
- Lonely GM blog, custom DCC mercurial magic table (May 2023): https://lonelygm.blogspot.com/2023/05
- Agents of the O.D.D. devlog, 100 arcana: https://jasontocci.itch.io/agents-of-the-odd/devlog/140849/100-arcana-for-the-revised-edition
- Bastionland blog, oddities posts (Jan 2016): https://www.bastionland.com/2016/01/
- The Alexandrian on Unknown Armies schools: https://thealexandrian.net/wordpress/tag/unknown-armies
- Monte Cook Games on cypher design: https://www.montecookgames.com/designing-for-the-cypher-system-cyphers/
- MTG keyword overview (Wikipedia list): https://wikiwand.com/en/List_of_Magic:_The_Gathering_keywords
- Schwalb Entertainment on Shadow of the Demon Lord traditions: https://schwalbentertainment.com/2015/03/24/kickstarter-traditions-spells
- Remaining sources (D&D 1e/2e and Spell Compendium spells, Planescape, Mage, Ars Magica, GURPS Magic, WFRP lores, MÖRK BORG, Dominion, Netrunner, Slay the Spire) are from general knowledge of the published games; no text was copied.
