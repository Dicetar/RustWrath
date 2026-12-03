# Alchemy effect ideas from video games

Brew-state ideas for the experimental alchemy system, harvested from systemic and obscure games.
Each row is a STATE on a unit or a small area; delivery (drink, splash, cloud, trap, oil, salve) is
separate. Names are our own; mechanics are paraphrased, not copied.

Feasibility tags (3.3.5a AzerothCore + ALE Lua + custom client):

- `aura` - a stock aura or spell effect covers it (transform, possess, split damage, proc trigger, pacify, track resources, phase, etc.).
- `lua` - needs server scripting: timers, damage/heal/kill/move/cast hooks, helper creatures or gameobjects, teleports, phase tricks.
- `client` - needs the custom client: screen, HUD, camera, input or text effects.

Several rows carry two tags (the core works with the first, the polish needs the second).
New element themes beyond the given ten: **Chaos**, **Time**, **Sound**, **Fate**, **Water**, **Knock** (opening/unlocking), **Tech**.

## Effect table

| Effect (our own name) | What it does (one sentence, the state) | Inspired by (game, item/status) | Helpful / Harmful / Both | Ward form (or —) | Feasible as | Element hints |
|---|---|---|---|---|---|---|
| Woolgather | The target becomes a harmless critter for the duration, and any damage taken snaps it back early. | Noita, Polymorphine | Harmful | Shape Anchor: immune to transforms, and the next one cast at you rebounds on the caster | aura | Mind, Life |
| Shapeslip | Every few seconds the unit becomes a random creature model and gains that creature's basic attack and speed. | Noita, Chaotic Polymorphine | Both | Shape Anchor (same as above) | lua | Chaos, Life |
| Hiccup Blink | At random intervals the unit teleports a short random distance (higher tier = longer hops, shorter gaps). | Noita, Unstable Teleportatium; Kingdom of Loathing, Teleportitis | Both | Lodestone: cannot be teleported, pulled or knocked back | lua | Motion, Storm |
| Startle Step | Whenever the unit is struck, it blinks a few yards in the direction it is facing. | Noita, Teleportatium; Caves of Qud, teleport cooking triggers | Helpful | Lodestone | lua | Motion, Mind |
| Ambrosial Stain | The unit takes no damage while stained, but the stain washes off the moment it enters water or deals damage. | Noita, Ambrosia stain | Helpful | — | aura, lua | Light, Water |
| Red Mist | The unit deals double damage but its area attacks and cleaves also hit allies, because it can no longer tell friend from foe. | Noita, Berserkium; Darkest Dungeon, Abusive | Both | Clear Eye: area attacks can never hit friends | lua | Heat, Mind |
| Flummoxed | Every few seconds a different random brew effect from a pool flickers onto the unit, replacing the last one. | Noita, Flummoxium | Both | Steady Humours: random-effect brews always pick the best roll for you | lua | Chaos, Mind |
| Herd Musk | Beasts and critters that come near the unit turn friendly and follow it for a while. | Noita, Pheromone; Binding of Isaac, Pheromones pill | Helpful | Repellent Musk: beasts refuse to come within a set radius | aura, lua | Life, Mind |
| Burrower's Lure | Burrowing creatures (worms, scarabs, nerubians) are drawn from the ground to hunt the unit. | Noita, Worm Pheromone | Both (bait) | Earthquiet: burrowers flee and cannot surface near you | lua | Earth, Decay |
| Midas Corpse | Creatures that die while marked turn to gold: they drop extra coin but no other loot. | Noita, Draught of Midas | Both | — | lua | Earth, Light |
| Swamp-Gas Blood | Each wound the unit takes releases a puff of flammable gas that lingers and explodes if fire touches it. | Noita, Gas Blood perk | Both | — | lua | Heat, Decay |
| Oil Blood | The unit bleeds slick oil when hurt, leaving puddles that slow walkers and ignite into burning ground. | Noita, Oil Blood perk; Divinity: Original Sin, oil surface | Both | — | lua | Heat, Earth |
| Corpse Bloom | Every creature the unit kills bursts in a small explosion that hurts its neighbours. | Noita, Exploding Corpses; Risk of Rain, Will-o'-the-wisp | Helpful | — | lua | Heat, Decay |
| Inner Kindling | When the marked creature dies, it detonates with force based on its own max health. | Dungeon Crawl Stone Soup, Inner Flame | Harmful (on target) | Cold Heart: your own death never triggers explosions or on-death effects | lua | Heat |
| Rime Halo | Every few seconds a frost pulse freezes water surfaces into walkable ice and briefly locks adjacent enemies. | Noita, Freeze Field perk | Helpful | — | lua | Cold, Water |
| Conductor | Lightning arcs from the unit to the nearest enemy each few seconds, but also jumps to allies wearing plate or mail. | Noita, Personal Tesla Coil | Both | Grounded: lightning cannot chain into or through you | lua | Storm |
| Vengeful Vermin | Each time the unit is hit, a rat or two spawns to bite the attacker. | Noita, Revenge Rats perk; Dishonored, Devouring Swarm | Helpful | — | lua | Decay, Life |
| Fungal Shift | Inside the brewed area, one damage school is converted into another (fire becomes frost, holy becomes shadow) for everyone. | Noita, fungal shift | Both | Locked Humours: your damage keeps its school whatever the area does | lua | Chaos, Mind |
| Missile Magnet | Enemy and allied projectiles curve toward the unit. | Noita, Projectile Repulsion Field (inverted) | Harmful | Deflection Field: projectiles bend away and often miss | aura, client | Motion, Storm |
| Unstained | While the unit has no other brew effect on it, it takes much less damage; any second effect breaks the bonus. | Noita, Stainless Armour perk | Helpful | — | lua | Earth, Light |
| Missile Eater | A small spectral companion orbits the unit and swallows enemy projectiles that pass close. | Noita, Hungry Ghost; Binding of Isaac, Pretty Fly | Helpful | — | lua | Shadow |
| Homunculus | A tiny copy of the unit follows it and repeats its spells at a fraction of the power. | Noita, Homunculus perk | Helpful | — | lua | Shadow, Mind |
| Rubber Bones | Falls deal no damage and bounce the unit back up, but knockbacks against it travel twice as far. | Caves of Qud, Rubbergum tonic | Both | — | lua | Motion, Earth |
| Shade-Phase | The unit slips out of phase: physical attacks pass through it, and its own physical attacks pass through everything else. | Caves of Qud, Shade Oil / Phasing | Both | Corporeal: you cannot be phased, and phased things near you become hittable | aura, lua | Shadow |
| Skulker's Eyes | The unit sees clearly in darkness and is stealthier there, but bright light (daytime outdoors, fires) blinds it. | Caves of Qud, Skulk tonic | Both | Sunsight: bright light never blinds you | aura, client | Shadow, Light |
| Honeyed Rage | The unit's strength surges but it cannot cast or use items; if the brew curdles it lashes out at the nearest creature of any side. | Caves of Qud, Hulk Honey (and its overdose) | Both | — | aura, lua | Life, Heat |
| Restless Blaze | Fire resistance and fire damage stack up while the unit keeps moving, and every stack is lost the moment it stands still. | Caves of Qud, Blaze tonic | Helpful | — | lua | Heat, Motion |
| Second Sight | When a hit would kill the unit, time rewinds it to where it stood five seconds earlier, with the health it had then (once). | Caves of Qud, Precognition | Helpful | — | lua | Time, Mind |
| Fugue Selves | Echoes of the unit from other moments appear for a few seconds and fight alongside it, then fade. | Caves of Qud, Temporal Fugue | Helpful | — | lua | Time, Mind |
| Sunbathing Skin | The unit regenerates and moves faster only while it stands outdoors in daylight. | Caves of Qud, Photosynthetic Skin | Helpful | Moonbloom: the same, but only at night or indoors in darkness | lua | Light, Life |
| Normality Haze | Inside the cloud, all magical effects on everyone are paused (not removed) and nobody can cast spells. | Caves of Qud, normality gas | Both | Wild Core: magic keeps working for you inside normality zones | lua | Earth, Mind |
| Slime Spittle | The unit coughs slime puddles where it walks; anyone crossing them skids and may fall. | Caves of Qud, slime-spitting cooking effect | Both | Sure-Footed: you never slip on any surface | lua | Water, Decay |
| Neutron Heft | The unit becomes impossibly dense: it cannot be moved, sinks in water, and crushes whatever it lands on, but it can barely jump. | Caves of Qud, volatile density (neutron flux) | Both | Featherweight: you float lightly, fall slowly and are thrown far | aura, lua | Earth |
| Uncertain Blood | Every minute the unit's stats reroll anywhere between a sizable bonus and a sizable penalty. | Caves of Qud, nectar / uncertain attributes | Both | — | aura, lua | Chaos |
| Gravity Vortex | A swirling rift opens on the spot, drags nearby creatures in, and spits them out at random points nearby. | Caves of Qud, Space-Time Vortex | Both | Lodestone | lua | Motion, Storm |
| Body Hop | The drinker's mind leaves its body (which lies helpless) and takes control of a nearby creature until the effect ends or the host dies. | Caves of Qud, Domination; Dishonored, Possession | Both | Mind Fortress: you cannot be possessed or charmed | aura, lua | Mind |
| Machine Hush | Mechanical creatures and engineered devices in the area shut down for the duration. | Caves of Qud, EMP; Prey, Electrostatic Burst | Helpful | Shielded Circuits: your trinkets and mechanical pets keep working | lua | Storm, Tech |
| Glimmer | The unit's magical potency rises, but it periodically draws hostile hunters who spawn and track it. | Caves of Qud, psionic glimmer and seekers | Both | Dim Mind: hunters lose your trail | lua | Mind, Shadow |
| Slowtime Shell | Creatures are slowed more the closer they come to the unit. | Caves of Qud, Time Dilation | Helpful | Unhurried: you ignore distance-based slows | lua | Time, Motion |
| Forcewall | A short line of invisible barriers rises where the brew lands, blocking movement but not sight. | Caves of Qud, Force Wall | Helpful | — | lua | Earth, Storm |
| Lovestruck | The unit falls for the first creature it sees: it will not attack it and drifts after it. | Caves of Qud, Love tonic; Terraria, Lovestruck | Harmful | Heartless: you cannot be charmed or made to love | aura, lua | Mind, Life |
| Hoarlight | The unit glows, revealing stealthed creatures around it, but it can never stealth itself. | Caves of Qud, Luminous Hoarshroom; Dungeon Crawl, Corona | Both | Shroud: you emit no light and cannot be outlined | aura, client | Light, Cold |
| Thornbloom | Grasping plants sprout around enemies near the unit and fight on its side until they wither. | Caves of Qud, Burgeoning | Helpful | — | lua | Life, Earth |
| Sudden Sleep | At random moments the unit drops asleep for a couple of seconds; any hit wakes it. | Caves of Qud, Narcolepsy | Harmful | Wakeful: immune to sleep | aura, lua | Mind |
| Ember Skin | At random moments the unit bursts into flame, burning itself and anyone adjacent. | Caves of Qud, Spontaneous Combustion | Harmful | Fireblood: random ignitions heal you instead | lua | Heat |
| Off-Putting | Vendors charge the unit more and some quest givers refuse to speak to it. | Caves of Qud, Socially Repugnant | Harmful | Silver Tongue: vendor prices drop and grudges are forgiven | lua | Mind, Decay |
| Dry Gills | On dry land the unit's breath bar drains and it starts to drown; being in water refills it. | Caves of Qud, Amphibious; NetHack, strangulation | Harmful | Endless Breath: you never need air anywhere | lua, client | Water |
| Necromist | Corpses lying inside the fog rise as shambling dead hostile to everyone. | Dwarf Fortress, evil weather reanimation | Both | Restful Dead: corpses you touch can never rise | lua | Shadow, Decay |
| Moonturn | When night falls on the server clock, the unit turns into a beast form, and back at dawn. | Dwarf Fortress, werebeast curse | Both | Silver Pulse: forced transformations fail on you | lua | Shadow, Life |
| Queasy | Every so often the unit doubles over and stops for a second, leaving a slick puddle. | Dwarf Fortress, nausea and vomiting syndromes | Harmful | Iron Gut: immune to ingested poisons and disease | lua | Decay |
| Gangrene | Healing on the unit is halved and its maximum health creeps down until the effect is cured. | Dwarf Fortress, necrosis syndromes | Harmful | — | aura | Decay |
| Numbness | The unit's own health bar and floating damage numbers vanish from its screen, and it does not flinch from hits. | Dwarf Fortress, pain removal / numbness; Binding of Isaac, Curse of the Unknown | Both | — | client, aura | Mind |
| Deferred Agony | Damage taken is not applied at once but recorded and paid back in a slow trickle after the effect ends. | Dwarf Fortress, painkilling syndromes | Both | — | lua | Mind, Time |
| Bloodthirst | The unit cannot be healed by any normal means and only regains health by damaging living creatures. | Dwarf Fortress, vampire curse; Bloodborne, Rally | Both | — | aura, lua | Shadow, Life |
| Fey Mood | The unit fixates on one gatherable material; collecting it grants huge crafting bonuses, but if none is gathered in time it goes berserk. | Dwarf Fortress, strange mood | Both | — | lua | Mind, Earth |
| Ghostwalk | The unit turns spectral: it passes through creatures and some barriers, but cannot loot or open containers. | Dwarf Fortress, ghosts; Divinity, Spirit Vision | Both | — | aura, lua | Shadow |
| Wild Mutation | The unit gains one random temporary mutation from a table of good and bad ones (extra limb attack, gills, slow skin, frail bones). | Dungeon Crawl, potion of mutation | Both | Stable Form: mutations cannot take hold | lua | Life, Chaos |
| Magical Contamination | Each magical effect the unit receives adds to a glow meter; past the threshold it suffers a random bad mutation. | Dungeon Crawl, contamination | Harmful | Clean Channels: brew effects add no glow | lua, client | Chaos, Mind |
| Slow Stone | The unit grows steadily slower until it becomes a statue for a while; damage from acid or decay reverses the progress. | Dungeon Crawl, petrification; NetHack, stoning | Harmful | Fleshform: immune to petrifying and slowing | aura, lua | Earth |
| Clinging Fire | The fire on the unit cannot be outrun or shaken off and only goes out in water. | Dungeon Crawl, Sticky Flame | Harmful | Fireshed: burning on you ends when you stop moving | lua | Heat, Water |
| Halving Torment | The unit loses half of its current health in one stroke, but it can never be killed by this. | Dungeon Crawl, Agony / Torment | Harmful | Torment Ward: percentage-based damage cannot touch you | lua | Shadow |
| Venom Kindling | Every poison on creatures in the area converts instantly into fire damage of equal size. | Dungeon Crawl, Ignite Poison | Helpful | — | lua | Heat, Decay |
| Ambrosial Daze | The unit is confused but regenerates health and mana very rapidly. | Dungeon Crawl, potion of ambrosia | Both | — | aura | Mind, Life |
| Treeform | The unit becomes a rooted tree with huge armour and health that can still strike adjacent foes. | Dungeon Crawl, Lignification | Both | — | aura | Life, Earth |
| Attraction | Every few seconds nearby enemies are dragged a step toward the unit. | Dungeon Crawl, potion of attraction | Both | Lodestone | lua | Motion |
| Hound Howl | At intervals spectral hounds appear out of nowhere and hunt the unit. | Dungeon Crawl, Doom Howl | Harmful | Pack Scent: summoned hunters treat you as packmate | lua | Shadow, Sound |
| Barbed | Moving tears the unit's wounds open for damage; standing still lets the barbs slowly work out. | Dungeon Crawl, manticore barbs; Terraria, Electrified | Harmful | — | lua | Earth |
| Spellsap | Each spell the unit casts adds to a growing silence that eventually locks it out of magic. | Dungeon Crawl, Sap Magic | Harmful | — | lua | Mind |
| Sanctuary Ground | Inside the circle nobody can deal damage; whoever attacks from inside is thrown out and the circle shrinks. | Dungeon Crawl, Zin's Sanctuary | Both | — | lua | Light |
| Liquefaction | The ground around the unit turns to mud: everyone else in it is slowed while the unit's footsteps are hushed. | Dungeon Crawl, Liquefaction | Helpful | Sure-Footed | lua | Earth, Water |
| Brood Host | Corpses near the unit split open into small allied spiders that fight for a while. | Binding of Isaac, Infested!; Dungeon Crawl, Infestation | Helpful | — | lua | Decay, Life |
| Slime Doom | A countdown runs on the unit; at zero it turns into a slime creature unless fire damage burns the taint out first. | NetHack, sliming | Harmful | — | lua | Decay, Heat |
| Hallucination | Every creature's name and appearance is shuffled on the unit's screen, so friend and foe look alike. | NetHack, hallucination; Brogue, hallucination | Both | Clarity: you always see true names and forms | client | Mind, Chaos |
| Helpless Float | The unit levitates and cannot come down by choice, so it cannot loot, gather or open things on the ground. | NetHack, uncontrolled levitation | Both | — | aura, lua | Motion |
| Butterfingers | Now and then the unit fumbles and its weapon slips out of its hands for a moment. | NetHack, fumbling | Harmful | Iron Grip: you cannot be disarmed | aura | Motion |
| Coinflip Fate | Every chance-based roll for the unit (crit, dodge, proc) is rolled twice and the worse result taken; the ward takes the better. | NetHack, Luck | Harmful | Lucky Star: roll twice, keep the best | lua | Fate |
| Blindmind | While the unit's own vision is blacked out, it sees every living mind through walls. | NetHack, telepathy while blind | Both | — | client, aura | Mind, Shadow |
| Conflict | Everyone near the unit, friend or foe, attacks whoever is nearest to them. | NetHack, ring of Conflict; Dungeon Crawl, Discord | Both | Calm Centre: you are never targeted by conflict-driven attacks | lua | Mind |
| Lightless Pall | Light sources in the area go out and everyone inside sees only a few yards, but stealth is much easier. | Brogue, potion of darkness; Thief, water arrows on torches | Both | Lantern-Eye: darkness does not shorten your sight | client, lua | Shadow |
| Sinking | The unit sinks through the floor and lands on the level below. | Brogue, potion of descent | Helpful | — | lua | Earth, Motion |
| Creeping Lichen | Lichen patches spread slowly across the ground, poisoning anyone who brushes them, and keep growing. | Brogue, lichen | Harmful | — | lua | Decay, Life |
| Puppet String | The target repeats every movement the unit makes, mirrored step for step. | Brogue, Entrancement | Harmful (on target) | Free Will: your movement can never be dictated | lua | Mind |
| Unmaking | Summoned and magical creatures in the area are dispelled outright, and spell-borne effects on others are stripped. | Brogue, Negation | Helpful | Rooted Spell: your summons survive negation | lua | Light |
| Mitosis | The target splits into two copies of itself, each with half its remaining health. | Brogue, wand of plenty | Harmful (for the thrower if it lands on foes) | — | lua | Life, Chaos |
| Glasswall | Walls around the unit turn transparent on its screen, showing creatures behind them. | Brogue, Shattering | Helpful | — | client | Light, Earth |
| Corrupted Signal | The unit's HUD shows false readings, its keybinds occasionally fire the wrong ability, and allies can appear hostile. | Cogmind, corruption | Harmful | Clean Signal: immune to HUD and input tampering | client, lua | Storm, Tech |
| Heat Sink | Each spell the unit casts adds heat; past a threshold it scorches itself, while cold damage vents the heat away. | Cogmind, heat management | Both | — | lua, client | Heat, Cold |
| Borrowed Time | Damage taken is cancelled now but comes due with interest after a delay; each kill meanwhile pays some of it off. | Tales of Maj'Eyal, temporal paradox mechanics | Both | — | lua | Time |
| Crossed Wires | Some of the unit's abilities fire a different ability than the one pressed. | Tales of Maj'Eyal, insanity effects | Harmful | — | lua, client | Mind, Chaos |
| Timeless | Every other effect on the unit, good or bad, stops counting down for the duration. | Tales of Maj'Eyal, Timeless | Both | — | lua | Time |
| Gloomcloak | Each second, creatures near the unit may become briefly afraid, slowed or confused. | Tales of Maj'Eyal, Gloom | Helpful | — | lua | Shadow, Mind |
| Clamour | Every action the unit takes emits a noise ring, and creatures inside it wake and investigate. | Sil, noise and stealth system | Harmful | Hush: your actions make no sound | lua | Sound |
| Parasite Brood | When the effect ends, hostile larvae burst from the unit, unless it was cured in time. | Elona, pregnancy by aliens | Harmful | — | lua | Life, Decay |
| Choking | The unit is silenced and losing health until an ally walks up and interacts with it to clear the blockage. | Elona, choking on mochi | Harmful | — | lua | Life |
| Black Blood | Creatures that drain, bite or leech the unit are poisoned by its blood. | The Witcher, Black Blood potion | Helpful | — | lua | Shadow, Decay |
| Toxic Wellspring | While the unit's brew toxicity is above half, each ability it uses heals it. | The Witcher 3, Ekhidna decoction | Both | — | lua | Decay, Life |
| Fog Double | When the unit falls to low health, a decoy of it appears and the unit fades from sight for a few seconds. | The Witcher 3, Foglet decoction | Helpful | — | lua | Shadow, Mind |
| Full-Health Edge | The unit deals bonus damage only while its health is full. | The Witcher 3, Water Hag decoction | Helpful | — | aura, lua | Light |
| Fever Tally | An infection stage rises over time; suppressing it is possible but exhausts the unit, and reaching the last stage is lethal. | Pathologic, Sand Pest | Harmful | Immune Bloom: infections progress backward | lua, client | Decay |
| Heavy Lids | The unit's screen blinks shut more and more often as if it has not slept. | Pathologic, exhaustion | Harmful | — | client | Mind |
| Moss Hush | A patch of moss spreads on the ground where footsteps make no sound and stealth cannot be broken by movement. | Thief, moss arrow | Helpful | — | lua | Life, Sound |
| Decoy Racket | A noise source at the splash point draws nearby creatures to come and investigate it. | Thief, noisemaker arrow | Helpful | — | lua | Sound |
| Stopped Clock | Everything within range freezes in place (creatures and their projectiles), except the unit itself. | Dishonored, Bend Time | Helpful | — | aura, lua | Time |
| Ashen Kill | Creatures the unit kills crumble to ash instantly, leaving no body to alert others. | Dishonored, Shadow Kill | Helpful | — | lua | Shadow |
| Domino Link | Up to four creatures are linked: damage, crowd control or death on one is applied to all of them. | Dishonored 2, Domino | Helpful | Severed: links cannot bind you | lua | Mind |
| Mesmer Vision | Creatures in the area stare at a floating apparition and stay passive until disturbed. | Dishonored 2, Mesmerize | Helpful | — | aura | Mind, Light |
| Shadowcrawl | The unit becomes a fast, low shadow that cannot be noticed but cannot use abilities. | Dishonored 2, Shadow Walk | Helpful | — | aura | Shadow |
| Viewcones | The unit sees each enemy's vision cone and the sound rings they react to. | Dishonored, Dark Vision | Helpful | — | client | Mind |
| Mimic Matter | The unit turns into a small prop (crate, barrel, vase) that enemies ignore while it stays still. | Prey, Mimic Matter; Dark Souls, Chameleon | Helpful | Seer's Squint: you can tell mimics from real props | aura, client | Shadow, Mind |
| Lift Column | A column of anti-gravity holds everything inside floating in the air, helpless. | Prey, Lift Field | Both | — | lua | Motion |
| Far Hand | The unit can open, loot and pull levers on objects from a long distance. | Prey, Remote Manipulation; Arx Fatalis, Telekinesis | Helpful | — | lua | Mind, Motion |
| Gloo Foam | Hardening foam blobs root anything they hit, smother fire, and set into temporary platforms that can be climbed. | Prey, GLOO Cannon | Both | — | lua | Earth, Water |
| Bursting Ward | The unit's absorb shield explodes outward when it breaks, hurting whatever surrounds it. | Prey, Backlash | Helpful | — | aura, lua | Storm |
| Undead Repulse | Undead cannot come within a set radius of the unit. | Arx Fatalis, Repel Undead | Helpful | — | lua | Light |
| Corporealize | Invisible, phased and ghostly units in the area become solid and visible. | Magicka, Corporealize | Helpful | Unfixed: your stealth and phasing ignore reveals | lua | Light |
| Drenched | The unit is soaked: burning is put out and fire hurts less, but lightning hurts double and chains, and frost freezes it solid at once. | Magicka, Wet; Divinity, wet status | Both | Waterproof: you cannot be soaked | lua | Water, Storm |
| Charged Puddle | Water or blood on the ground is electrified, briefly stunning anyone who steps in. | Divinity: Original Sin, electrified surfaces | Both | Grounded | lua | Storm, Water |
| Cursed Flame | Fire on this ground or unit cannot be put out by water, only by a holy effect. | Divinity: Original Sin 2, cursed / necrofire surfaces | Harmful | Blessed Ground: fire here heals rather than burns allies | lua | Heat, Shadow |
| Decaying | Healing spells and potions damage the unit instead of healing it. | Divinity: Original Sin 2, Decaying | Harmful | Undead Physiology: poison and decay heal you while normal healing hurts | lua | Decay |
| Pain Tether | A share of all damage the unit takes is also dealt to a chosen enemy. | Divinity: Original Sin 2, Shackles of Pain | Helpful | — | aura, lua | Shadow, Mind |
| Spirit Sight | The unit sees and can talk to ghosts and hidden spirits placed in a separate phase. | Divinity: Original Sin, Spirit Vision | Helpful | — | aura, lua | Shadow, Mind |
| Steam Veil | A steam cloud blocks sight in both directions: no one inside can be targeted from outside or see out. | Magicka, steam; Divinity, steam clouds | Both | — | lua, client | Water, Heat |
| Signature Charge | Damage the unit deals fills a gauge; a full gauge empowers its next ability. | Wizard of Legend, signature arcana | Helpful | — | lua, client | Storm |
| Blood Cup | Each kill fills a cup of blood; when full it heals the unit and empties. | Spelunky, Kapala | Helpful | — | lua | Life, Shadow |
| Lingering Watcher | If the unit stays in one small area too long, a slow, unkillable ghost appears to hunt it. | Spelunky, the ghost timer | Harmful | — | lua | Shadow, Time |
| Outlaw Mark | Vendors and guards treat the unit as hostile. | Spelunky, angry shopkeepers | Harmful | — | lua | Mind |
| Creeping Dread | A dread state that cancels contentment-type buffs and turns into despair if no joyful effect counters it in time. | Cultist Simulator, Dread vs Contentment | Harmful | Contentment: dread cannot take hold | lua | Mind |
| Moth Restless | The unit cannot stand still: after a few seconds of idleness it drifts off in a random direction. | Book of Hours / Cultist Simulator, Moth aspect | Harmful | Settled: idle drift cannot move you | lua | Mind, Motion |
| Unlocked Self | The unit can open locks without keys, but it is opened too: it takes extra damage. | Cultist Simulator, Knock aspect | Both | Sealed: locks stay shut, your defences rise | lua | Knock |
| Winter Hush | Things the unit kills can never be raised or resurrected, and its strikes hit harder on targets near death. | Cultist Simulator, Winter aspect | Helpful | — | lua | Cold, Shadow |
| Heartbeat Drum | The unit regenerates only while it keeps acting on a steady rhythm (an ability every couple of seconds). | Cultist Simulator, Heart aspect | Helpful | — | lua | Life, Sound |
| Inner Voice | A voice whispers HUD hints about hidden things and enemy plans, but some of the hints are lies. | Disco Elysium, Inland Empire | Both | — | client, lua | Mind |
| Jamais Vu | The map and minimap go blank and place names vanish, as if the unit had never been here. | Disco Elysium thoughts; Binding of Isaac, Amnesia pill | Harmful | — | client | Mind |
| Solitary Vigil | The unit grows stronger the farther it is from any ally. | Disco Elysium, Lonesome Long Way Home | Helpful | Kinship: you grow stronger per nearby ally | lua | Mind |
| Paranoia | Beneficial spells from other players fail on the unit. | Darkest Dungeon, Paranoid | Harmful | Trusting: help from allies lands stronger | lua | Mind |
| Barbed Tongue | Now and then the unit shouts an insult in chat that lowers nearby allies' damage for a moment. | Darkest Dungeon, Abusive | Harmful (to the group) | — | lua | Mind, Sound |
| Death's Door | At zero health the unit does not die; each further hit has a chance to finish it, and any healing pulls it back. | Darkest Dungeon, Death's Door | Helpful | — | lua | Shadow, Fate |
| Dread Gauge | Hits and enemy crits fill a horror meter; when it fills, the unit tests its resolve and gains either an affliction or a virtue. | Darkest Dungeon, stress and resolve | Both | — | lua, client | Mind, Fate |
| Dimmed Torch | The darker the brew, the more often enemies crit the unit, and the more loot it finds. | Darkest Dungeon, torchlight | Both | Bright Torch: fewer crits taken, plainer loot | lua | Light, Shadow |
| Self-Jolt | The next attack the unit makes zaps the unit itself. | Hades, Jolted | Harmful | — | lua | Storm |
| Doom Mark | Damage piles up silently on the target and lands all at once a few seconds later. | Hades, Doom | Harmful | — | lua | Shadow, Time |
| Storm Shove | Every knockback the unit causes calls down a lightning strike where the victim lands. | Hades, Sea Storm duo boon | Helpful | — | lua | Storm, Motion |
| Parry Doom | Every parry, dodge or block the unit makes plants a Doom Mark on the attacker. | Hades, Merciful End duo boon | Helpful | — | lua | Shadow |
| Pile-On | Damage against a target rises sharply once it carries two or more harmful effects. | Hades, Privileged Status; Risk of Rain, Death Mark | Helpful | — | lua | Mind |
| Lightning Rod | Lightning in the area is drawn to the unit: storms and chain spells strike it, and it amplifies whatever passes. | Hades, Lightning Rod; Zelda: Breath of the Wild, metal in thunderstorms | Both | Stormproof: lightning never targets you | lua | Storm |
| Intangible | Every hit, however big, deals only a sliver of damage to the unit. | Slay the Spire, Intangible | Helpful | — | aura, lua | Shadow |
| Echo Form | The first spell the unit casts in each few-second window is cast twice. | Slay the Spire, Echo Form | Helpful | — | lua | Mind, Sound |
| Choking Cord | Each spell the unit casts costs it a little health. | Slay the Spire, Choked | Harmful | — | lua | Life |
| Curiosity Feed | Each time the unit uses a buff, nearby enemies grow stronger. | Slay the Spire, Awakened One's Curiosity | Harmful | — | lua | Mind |
| Malleable Hide | Each hit the unit takes grants a larger shield than the last, resetting when it goes a while unhit. | Slay the Spire, Malleable | Helpful | — | lua | Earth |
| Spending Spree | The unit's abilities cost nothing, but each one used goes on a long lockout. | Slay the Spire, Corruption | Both | — | lua | Chaos |
| Bulwark Strike | Whenever the unit gains a shield, a random nearby enemy takes damage. | Slay the Spire, Juggernaut | Helpful | — | lua | Earth |
| Clockwork Limit | After every twelfth ability anyone nearby casts, combat freezes for a moment and enemies grow stronger. | Slay the Spire, Time Eater | Harmful | — | lua | Time |
| Gilded Bruise | The unit gains coin on every hit it lands but loses coin on every hit it takes. | Risk of Rain, Brittle Crown | Both | — | lua | Earth, Fate |
| Fungal Rest | Standing still for a moment grows a healing ring around the unit that also heals allies inside. | Risk of Rain, Bustling Fungus | Helpful | — | lua | Life, Earth |
| Overflow Skulls | Healing beyond full health is stored and then fired at nearby enemies as damage. | Risk of Rain, N'kuhana's Opinion | Helpful | — | lua | Life, Shadow |
| Afterglow Toll | The brew grants a large boost, with a chance on expiry to leave a lingering weakness that lasts long after. | Risk of Rain, Spinel Tonic | Both | — | lua | Chaos |
| Hollow Vessel | Most of the unit's health is converted into a regenerating shield. | Risk of Rain, Transcendence | Both | — | aura, lua | Light |
| Twitch Trigger | The unit's equipped on-use trinket fires by itself whenever it comes off cooldown, wanted or not. | Risk of Rain, Gesture of the Drowned | Both | — | lua | Chaos |
| Rain Shield | The next few harmful effects that would land on the unit are blocked. | Risk of Rain, Ben's Raincoat | Helpful | — | aura | Water |
| Close Quarters | The unit's damage falls off with distance: huge up close, feeble at range. | Risk of Rain, Focus Crystal; Binding of Isaac, Proptosis | Both | Long Sight: damage grows with distance | lua | Motion |
| Wound Mending | Each hit the unit takes heals it back a fixed small amount. | Risk of Rain, Planula | Helpful | — | lua | Life |
| Vein Swap | The unit's health and mana percentages swap places. | Binding of Isaac, Bombs Are Key | Both | — | lua | Chaos |
| Blood Purge | The unit's health drops to one, and healing orbs scatter around it to be picked up. | Binding of Isaac, Hematemesis | Both | — | lua | Life |
| Fixed Wound | Every hit on the unit deals the same flat share of its max health, no matter how big or small the attack. | Binding of Isaac, Percs! / Addicted! | Both | — | lua | Fate |
| Tempo Rush | Everything in the area, enemies and the unit alike, speeds up in escalating waves. | Binding of Isaac, I'm Excited!!! | Both | I'm Drowsy: everything around, the unit too, slows down | lua | Time |
| Vurp Echo | The unit is struck again by the last brew effect it had. | Binding of Isaac, Vurp! | Both | — | lua | Chaos |
| Lopsided | One random stat rises sharply and another falls by the same amount. | Binding of Isaac, Experimental Pill | Both | — | aura, lua | Chaos |
| Retro Sight | The unit's screen pixelates and its colours wash out. | Binding of Isaac, Retro Vision | Harmful | — | client | Mind |
| Wrongway Aim | The unit's projectiles fly out sideways instead of at the target. | Binding of Isaac, R U a Wizard? | Harmful | — | lua | Chaos, Motion |
| Hummingbird Hands | The unit attacks extremely fast, but each hit is feeble. | Binding of Isaac, Soy Milk | Both | — | aura | Motion |
| Creep Trail | The unit leaves a corrosive trail that hurts enemies who walk on it. | Binding of Isaac, Mysterious Liquid / Lemon Party | Helpful | — | lua | Decay |
| Swallowed Trinket | The unit's trinket is consumed, granting its effect as a buff that stays until the brew ends. | Binding of Isaac, Gulp! | Both | — | lua | Earth |
| Spelunker Eyes | Ore veins, herbs and treasure glow through walls on the unit's screen. | Terraria, Spelunker potion | Helpful | — | aura, client | Earth, Light |
| Danger Sense | Traps and hidden hazards glow for the unit. | Terraria, Dangersense potion | Helpful | — | client | Mind |
| Inferno Ring | A ring of fire circles the unit and ignites every enemy that comes close. | Terraria, Inferno potion | Helpful | — | aura, lua | Heat |
| Long Reach | Loot, orbs and pickups fly to the unit from far away. | Terraria, Heartreach potion | Helpful | — | lua | Motion, Life |
| Swarming Hour | Creatures spawn far more often around the unit. | Terraria, Battle potion | Both | Calm: creatures spawn more rarely | lua | Sound |
| Gale Push | A steady wind shoves the unit in one direction the whole time. | Terraria, Mighty Wind | Harmful | Anchored Boots: wind cannot move you | lua | Storm, Motion |
| Blackout | The unit's screen goes black, broken only by brief flashes and enemy silhouettes. | Terraria, Obstructed | Harmful | — | client | Shadow |
| Feral Bite | The unit hits harder but random harmful effects keep popping up on it. | Terraria, Feral Bite | Both | — | lua | Life, Chaos |
| Moon Bite | The unit cannot steal or drain health by any means. | Terraria, Moon Bite | Harmful | — | lua | Shadow |
| Fumbled Pack | The unit cannot use any items. | Terraria, Cursed debuff | Harmful | — | aura, lua | Shadow |
| Gravity Flip | The unit's camera turns upside down and its movement keys invert. | Terraria, Gravitation potion | Harmful | — | client | Motion |
| Frostbite Buildup | Cold hits fill a meter; when it fills, the unit takes more damage and its stamina recovers slowly. | Elden Ring, Frostbite | Harmful | — | lua, client | Cold |
| Deathblight | A meter fills with each hit; when it fills the unit dies outright, so only immunity or a fast dispel saves it. | Elden Ring, Death Blight | Harmful | Deathless: blight meters never fill | lua, client | Shadow |
| Madness | A meter fills; when it fills the unit takes a burst of damage and loses mana. Mindless creatures are immune. | Elden Ring, Madness | Harmful | — | lua, client | Mind |
| Hemorrhage | A meter fills; when it fills the unit loses a large share of its max health at once. | Elden Ring / Bloodborne, Hemorrhage | Harmful | — | lua, client | Life |
| Rally | Health lost to hits can be clawed back by striking an enemy within a few seconds. | Bloodborne, Rally | Helpful | — | lua | Life |
| Beasthood | Each hit the unit lands raises its damage further, while its defence falls further. | Bloodborne, Beast Blood Pellet | Both | — | lua | Life, Heat |
| Insight | The unit sees hidden creatures and secret paths, but frenzy-type attacks hurt it far more. | Bloodborne, Insight and Frenzy | Both | — | client, lua | Mind |
| Shabriri Howl | Every enemy in range turns on the unit, and the unit slowly goes mad. | Elden Ring, Howl of Shabriri | Both | — | lua | Mind, Sound |
| Sigil Ground | A glyph on the floor boosts the spells of anyone standing inside it. | Elden Ring, Terra Magica | Helpful | — | aura, lua | Earth, Mind |
| Karmic Burst | After the unit takes a set number of hits, it explodes outward. | Dark Souls, Karmic Justice | Helpful | — | lua | Light |
| Tranquil Walk | Everyone in the area, the unit included, moves at a crawl. | Dark Souls, Tranquil Walk of Peace | Both | — | aura | Time |
| Hollowing | Each death under the effect lowers the unit's max health until the effect is cured. | Dark Souls 2, Hollowing | Harmful | — | aura, lua | Shadow |
| Black Flame | Fire that burns a share of the target's max health rather than a fixed amount. | Elden Ring, Black Flame | Harmful | — | lua | Heat, Shadow |
| Fowl Fortune | The unit gains more experience and coin from kills. | Elden Ring, Pickled Fowl Foot | Helpful | — | aura | Fate |
| Recall Mark | When the effect ends, the unit snaps back to wherever it stood when the brew took hold. | Ultima, Mark and Recall | Helpful | — | lua | Motion, Time |
| Fated Strike | The unit's next attack is guaranteed to hit and crit. | Arcanum, Fate points | Helpful | — | aura | Fate |
| Aptitude Clash | The unit resists magic strongly, but its own magic often fails near mechanical things. | Arcanum, magick vs technology aptitude | Both | — | lua | Tech, Mind |
| Kin Disguise | The unit wears a beast's shape, and that beast's family treats it as one of their own. | Gothic, transformation scrolls | Helpful | — | aura, lua | Life, Mind |
| Gloom-Touched | Part of the unit's max health is darkened and cannot be healed until it rests in sunlight. | Zelda: Tears of the Kingdom, Gloom | Harmful | Sunny: gloomed health recovers | lua, client | Shadow, Light |
| Sure Grip | The unit climbs and walks on wet or icy ground without slipping. | Zelda: Tears of the Kingdom, slip resistance | Helpful | — | lua | Earth, Water |
| Verdant Surge | Herb nodes near the unit regrow right after they are picked. | Potion Craft, Growth | Helpful | — | lua | Life |
| Verse Tongue | The unit's chat messages come out as rhyming couplets or haiku. | Kingdom of Loathing, Just the Best Anapests / Haiku State of Mind | Both | — | client | Mind, Sound |
| Slurred Speech | The unit's chat messages are garbled, with dropped letters and extra hiccups. | Kingdom of Loathing, drunkenness | Harmful | — | client | Mind |
| Dawdle | Each of the unit's actions has a chance to go off a second or two late. | Kingdom of Loathing, Cunctatitis | Harmful | — | lua | Time |
| Hunter's Scent | Creatures of the type the unit marked show up more often near it. | Kingdom of Loathing, On the Trail | Helpful | — | lua | Life |
| Colour Lockout | After the unit uses a chosen class of ability once, it cannot use that class again until the brew ends. | Kingdom of Loathing, Everything Looks Red/Yellow | Both | — | lua | Mind |
| Mole Shape | The unit burrows: it moves under the ground, unseen, and can surface beneath enemies. | Kingdom of Loathing, Shape of... Mole! | Helpful | — | aura, lua | Earth |

## Ten favourites

1. **Domino Link** (Dishonored 2). One link turns every CC, nuke or execute into a group play, and it rewards setting things up before a pull. Throwing the brew at a mixed pack (an elite tied to three weaklings) gives players a puzzle to solve right away.
2. **Second Sight** (Caves of Qud, Precognition). A five-second rewind on lethal damage feels like magic, not just another bigger heal. It is easy to read, ties into the server's position history, and makes a T5 brew feel legendary.
3. **Drenched + Charged Puddle + Clinging Fire** (Magicka / Divinity). Surface and state interactions where water ends fire, turns lightning into a weapon and makes frost fatal give alchemists room to combo: a splash of water first, then a storm flask.
4. **Normality Haze** (Caves of Qud). A cloud that pauses magic rather than removing it plays well against casters and against brew-stacked players, and it is a strong counter-brew for the mixing system itself.
5. **Restless Blaze / Barbed** (Caves of Qud / Dungeon Crawl). One brew rewards moving, the other punishes it. Together they turn positioning into a choice, and the pair fits the Motion element neatly.
6. **Borrowed Time** (Tales of Maj'Eyal). You survive now and pay later, unless you get kills. The tension lasts the whole fight and suits the Souls-style combat already in the game.
7. **Body Hop** (Caves of Qud, Domination). Using a creature's body to open a door, scout or turn on its friends makes a strong late-game utility brew. WoW's possess aura does most of the work.
8. **Death's Door** (Darkest Dungeon). Nothing makes the group shout like a player at zero health surviving hit after hit on rolls. It reads clearly and costs little to build.
9. **Verse Tongue / Slurred Speech** (Kingdom of Loathing). Effects on chat are pure comedy, cost nothing to balance, and make a good harmful-but-harmless splash for social play in towns.
10. **Unstained** (Noita, Stainless Armour). It rewards a player for drinking only one brew. That counters stacking everything and makes clean, focused builds a real strategy.

## Ideas for the mixing system itself

- **Overdose roll per extra brew (Caves of Qud tonics).** A unit holds one active brew by default (a perk or rare ingredient raises it to two). Drinking past the limit rolls a save against a difficulty that grows with each extra brew, and failure cancels the new brew and applies its *overdose* form instead. Every brew needs an authored overdose (Blaze sets you on fire, Skulk blinds, Shade Oil spawns hostile clones). A natural minimum fail chance keeps it risky. Mutants (in our case, some races or classes) could get weaker effects but a different reaction table.
- **Toxicity budget (The Witcher).** Each brew adds toxicity to a bar. Some effects only switch on while toxicity is high (Toxic Wellspring), and a purging brew (White Honey) resets everything. This turns "how many can I drink" into a resource instead of a hard cap.
- **Materials react on contact (Noita).** Liquids are reagents first and effects second: mixing A+B in the flask (or on the ground) produces C. Examples: polymorph + sludge gives *chaotic* polymorph, and a drop of slime stabilises unstable teleport into the controlled kind. A small catalyst can convert a whole flask. On the ground, the same table drives surfaces: water + lightning gives a charged puddle, oil + fire gives burning ground.
- **Global material shift (Noita fungal shift).** A rare brew permanently (for the session) swaps one reagent's identity for another. It is a high-stakes way to rewrite the recipe book mid-session.
- **Element wheel with cancellations (Magicka, Kingdom of Loathing).** Elements combine additively, and opposite pairs cancel (Heat vs Cold, Life vs Decay, Light vs Shadow). Some pairs fuse into a third state: Water + Heat gives Steam (sight block), Water + Cold gives Ice (freeze or slip), Storm + Water gives charged. Kingdom of Loathing's five-element loop, where each element is weak to two others, could shape how ingredient elements resist one another in the cauldron.
- **Recipe map navigation (Potion Craft).** Each ingredient is a vector that moves the brew's marker across a 2D map of effects. Grinding an ingredient lengthens its path, water pulls the marker back toward the centre, and stirring moves it along the path. Landing exactly on an effect's icon gives the higher tiers. Danger zones (bones) on the map ruin the brew. This makes discovery a matter of player skill, not a recipe list.
- **Ratio-based identity (Potionomics).** The brew type comes from the *proportions* of base essences (magimins), not from specific ingredients. Purity of ratio sets quality, and side traits (taste, smell, sensation) ride along as minor modifiers. This suits our tiers: a perfect ratio gives T5, a sloppy one T1.
- **Unidentified-by-colour runs (Binding of Isaac pills).** Each server week or character, unknown brews map their colour or appearance to a random effect. The first sip identifies it for everyone in your guild. A "lucky" perk flips harmful results into their Ward form, the way the PHD item turns bad pills into good ones.
- **Echo and repeat (Isaac's Vurp!).** One reagent duplicates the *last* brew effect taken, at one tier higher. This lets players chain a known good brew without the ingredients.
- **Procedural trigger + outcome (Caves of Qud cooking).** Random ingredients roll from weighted tables to build brews of the form "whenever X, chance of Y". X comes from triggers (on hit taken, on low health, on kill, on cast) and Y from outcomes (blink, gas burst, heal, spawn an ally). Rare, high-weight rows (the neutron flux kind) carry a small catastrophic chance.
- **Duo combinations (Hades duo boons).** When two specific effect families are both active on a unit, a third named duo effect switches on, such as knockback + lightning giving Storm Shove, or parry + doom giving Parry Doom. The cauldron does not have to produce these; they come from wearing the right pair.
- **Buildup meters (Elden Ring / Bloodborne).** Harmful splash brews fill a meter, not a timer, and the effect fires at 100%. Ward brews raise the cap or drain the meter. This fits our poise and stamina combat and makes repeat splashes matter.
- **Aftermath for every buff (Dungeon Crawl berserk, Risk of Rain Spinel Tonic).** A strong brew leaves its inverse when it ends: a haste brew leaves sluggishness, rage leaves exhaustion. Better ingredients shorten the aftermath rather than adding power.
- **Surface persistence (Divinity: Original Sin).** Splash brews leave a surface with its own state, which later elements transform: water freezes to ice, ignites to steam, or charges to a shock pool. A "cursed" or "blessed" modifier changes how that surface can be cleared.
- **Potion sickness cooldown (Terraria).** Healing-class brews share one lockout timer, so mixing a heal into a combo brew uses up the player's emergency heal. This is a simple lever against brewing one bottle that does everything.
