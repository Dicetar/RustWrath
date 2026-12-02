# Experimental alchemy: the catalog

The vocabulary and synergy list for [experimental alchemy](alchemy-experimental-brewing.md).
This file fixes **what exists and its themes**. The server seed fixes **the numbers**: reagent
strengths, surprise qualities, synergy ratios and windows, reaction thresholds and hidden
pairs. Implementation turns this file into the script's data file. Every effect amount here is
the effect primitive; each base applies it in its own way (design doc, "Bases").

## Qualities by family

Each quality's effect is written as what it does **to whoever it lands on**. "With Ward" is what
the Ward modifier turns it into. A blank means Ward has nothing to add for that quality, and the
brew's buffs then can't be dispelled instead.

### Heat: copper bar

| Quality | Effect | With Ward |
|---|---|---|
| Warmth | Fire damage over time | Fire resistance |
| Flame | Fire damage burst | Absorbs one fire hit |
| Ember | Hits on the target add fire damage | Immune to burning |
| Ash | Blinded: 25% miss chance | Immune to blinding |
| Kindling | Takes 15% more fire damage | Takes 15% less fire damage |

### Cold: tin bar

| Quality | Effect | With Ward |
|---|---|---|
| Chill | Movement and attack speed slowed | Frost resistance |
| Frost | Frost damage burst | Absorbs one frost hit |
| Rime | Rooted | Immune to roots |
| Brittle | Armor reduced | Armor increased |
| Numb | Deals less damage | Takes less damage (on yourself, Numb is already protective) |

### Motion: bronze bar

| Quality | Effect | With Ward |
|---|---|---|
| Swiftness | Run speed up | Immune to slows |
| Haste | Attack and cast speed up | — |
| Lightness | Slow fall, higher jumps | Immune to knockback |
| Skimming | Walk on water | — |
| Recoil | Knocked back from the source | Immune to knockback |

### Life: silver bar

| Quality | Effect | With Ward |
|---|---|---|
| Vitality | Heal over time | — |
| Mending | Instant heal | — |
| Growth | Bigger: more maximum health, slower | — |
| Vigor | Faster stamina regen (Souls stamina; health regen out of combat) | — |
| Breath | Water breathing | — |

### Decay: iron bar

| Quality | Effect | With Ward |
|---|---|---|
| Rot | Disease damage over time | Disease immunity |
| Venom | Poison damage over time | Poison immunity |
| Wither | Healing taken reduced | Healing taken increased |
| Shrinking | Smaller: less maximum health, faster | Immune to size changes |
| Nausea | Attack speed down; can't eat or drink | Immune to Nausea |

### Earth: steel bar

| Quality | Effect | With Ward |
|---|---|---|
| Stone | Armor up | — |
| Weight | Poise up, can't be knocked back, slower | — |
| Root | Rooted | Immune to roots |
| Quake | Stagger: interrupts a cast or strike windup (Souls stance damage) | Immune to stagger |
| Grit | Guard and block cost less (Souls guard stamina) | — |

### Light: gold bar

| Quality | Effect | With Ward |
|---|---|---|
| Radiance | Glow: reveals stealth nearby, and you can't hide | Immune to being revealed |
| Sanctity | Holy damage, ×2 against undead and demons | Shadow resistance |
| Glare | Disoriented 3 s | Immune to disorient |
| Purity | Removes one magic debuff | — |
| Halo | Absorb shield | — |

### Mind: mithril bar

| Quality | Effect | With Ward |
|---|---|---|
| Clarity | Mana regen | — |
| Focus | Spell power and spell crit up | — |
| Frenzy | Deals more damage, takes more damage | Immune to enrage effects |
| Confusion | Attacks random targets | Immune to confusion |
| Calm | Loses threat; creatures won't start a fight | — |
| Slumber | Sleep, broken by damage | Immune to sleep |

### Storm: truesilver bar

| Quality | Effect | With Ward |
|---|---|---|
| Spark | Nature damage that chains to 2 more | Nature resistance |
| Charge | Melee attackers take nature damage | — |
| Static | Silenced 2 s | Immune to silence |
| Gale | Pushed away from the source; swim faster | Immune to push |
| Thunder | Stunned 1.5 s | Immune to stun (short) |

### Shadow: thorium bar

| Quality | Effect | With Ward |
|---|---|---|
| Shade | Crouch-stealth suspicion grows more slowly | — |
| Gloom | Can't see far: creatures inside lose track of targets | Immune to Gloom |
| Dread | Feared 3 s | Immune to fear |
| Void | Shadow damage | Shadow resistance |
| Fade | Threat down; out of combat, brief invisibility | — |

## Modifiers: arcanite bar

Modifiers act on the whole brew once they reach at least a fifth of its total strength. They
count toward the effect cap.

| Modifier | Effect on the brew |
|---|---|
| Ward | Turns each harmful effect into its protective form (tables above) |
| Linger | ×2 duration, ×0.6 strength |
| Fierce | ×1.5 strength, ×0.5 duration |
| Spread | Splash, trap and cloud radius ×1.5; single-target uses also hit 2 nearby units |
| Hidden | No visible aura on the target (poisons). RustWrath still shows it to the brewer |
| Echo | Applies a second time 5 s later at half strength |
| Delay | Applies after 3 s instead of at once |
| Sticky | Oils last 40 hits, traps fire twice, clouds last ×1.5 |
| Contagion | When an effect ends, it jumps once to a unit within 5 yd |
| Mirror | Effects on you also hit whoever hits you in melee, at half strength |

## Reactive pairs

**Themed** (listed in the primer): Warmth–Chill, Flame–Frost, Growth–Shrinking, Vitality–Rot,
Mending–Wither, Radiance–Gloom, Sanctity–Void, Swiftness–Weight, Calm–Frenzy,
Clarity–Confusion, Spark–Stone.

**Hidden:** the seed picks 8 more pairs across families. It never picks two members of the same
synergy, so every synergy stays brewable.

## Synergies

The seed sets each synergy's target proportions, its window (±5–15%) and one surprise
member (up to the five-member limit, and never one that reacts with a core member). The members
listed here are the themed core.

### Heat and Cold

| Synergy | Core members | Effect |
|---|---|---|
| Searing | Warmth, Flame, Kindling | Heavy fire damage plus fire vulnerability |
| Wildfire | Flame, Gale, Ember | Fire that spreads to units nearby |
| Alchemist's Fire | Flame, Kindling, Ember | Sticky fire that burns until it's dispelled |
| Cinderveil | Ash, Gloom, Warmth | Smouldering blindness: 50% miss chance |
| Hearthglow | Warmth, Vigor, Calm | Triple regen out of combat, cold resistance |
| Kindred Heat | Warmth, Mending | A warming heal over time with frost resistance |
| Fireproof Mail | Warmth, Stone, Numb | Fire resistance and armor (protection without Ward) |
| Frostbind | Frost, Rime, Chill | Frozen solid 3 s; shatters for bonus damage |
| Shatter | Brittle, Frost, Quake | Frozen or rooted targets take double from the next hit |
| Glacial Skin | Numb, Stone, Chill | Damage taken −20%, movement −30% |
| Winter's Breath | Frost, Gale, Chill | A frontal cone of slowing frost |
| Hibernation | Chill, Slumber, Vitality | Sleep 10 s while healing quickly |
| Frostfire | Ember, Rime, Static | Fire and frost alternating every second |

### Motion and Earth

| Synergy | Core members | Effect |
|---|---|---|
| Quicksilver | Swiftness, Haste, Lightness | +40% speed, +15% haste, faster stamina |
| Wind Step | Swiftness, Gale | Speed and long jumps |
| Featherfall | Lightness, Gale, Calm | Slow fall plus a forward glide |
| Blinkstep | Swiftness, Fade, Static | Your next dodge, or the use itself, blinks 8 yd forward |
| Riptide | Skimming, Swiftness, Breath | Water mastery: walk on it, breathe in it, swim at double speed |
| Recoil Spring | Recoil, Weight, Quake | A shockwave that throws everyone 10 yd back |
| Thunderstep | Thunder, Swiftness, Recoil | Dodges release a stunning ring |
| Thunderbird | Spark, Lightness, Swiftness | A lightning leap forward that damages what you land near |
| Giant's Draught | Growth, Weight, Stone | ×1.6 size, +40% health, poise up, slower |
| Mouse Draught | Shrinking, Swiftness, Fade | ×0.4 size, very fast, half the suspicion |
| Earthshaker | Quake, Weight, Thunder | A big stagger and heavy stance damage |
| Stoneform | Stone, Root, Numb | Stone for 4 s: immune to damage, can't move or act |
| Ironroot | Root, Grit, Weight | Can't be moved or knocked down, guard costs no stamina, but rooted |
| Iron Skin | Stone, Grit | Better guard and block |
| Quicksand | Root, Chill, Quake | Ground that sinks enemies: rooted, then slowed |

### Life and Decay

| Synergy | Core members | Effect |
|---|---|---|
| Phoenix Draught | Flame, Mending, Vitality | Cheat death once within 30 s: revive at 20% health |
| Troll's Blood | Vitality, Vigor, Stone | Strong regen, in combat too |
| Second Wind | Mending, Vigor, Swiftness | Instant heal, full stamina, 3 s burst of speed |
| Lifebinding | Mending, Halo, Purity | Heal, shield and cleanse together (the salve flagship) |
| Lightwell | Radiance, Vitality, Mending | Healing pulses to everyone nearby |
| Bloodbloom | Growth, Venom, Mending | Your poisons heal you for part of their damage |
| Hydra Blood | Growth, Vitality, Venom, Frenzy | Fast regen; melee attackers are poisoned |
| Beast Friend | Calm, Growth, Vitality | A non-elite beast follows and fights for you for 2 min |
| Plague | Rot, Venom, Nausea | A disease that jumps to a nearby unit every 5 s |
| Withering Touch | Wither, Brittle, Nausea | Armor −50%, healing taken −50% |
| Corpsebloom | Rot, Growth, Void | When the target dies, its corpse bursts into a poison cloud |
| Necrotic Gale | Rot, Gale, Void | A shadow-disease cloud blowing outward |
| Toadstool | Venom, Nausea, Confusion | Hallucinogenic poison: confused, and damage over time |
| Paralytic | Venom, Rime, Static | Rooted at once, stunned when it ends |
| Swamp Gas | Venom, Flame, Gale | A poison cloud that explodes when fire touches it |
| Grave Dust | Ash, Rot, Gloom | A blinding disease cloud |
| Soulsiphon | Void, Vitality, Wither | Drains the target's life into you |

### Light and Shadow

| Synergy | Core members | Effect |
|---|---|---|
| Sunburst | Radiance, Sanctity, Flame | Holy fire nova, huge against undead |
| Blinding Flash | Glare, Radiance, Static | Everyone disoriented 4 s |
| Aegis | Halo, Stone, Purity | A big shield plus 2 s of magic immunity |
| Spellmirror | Halo, Purity, Static | Reflects the next harmful spell |
| Truesight | Radiance, Clarity, Focus | See stealth and invisibility; reveals traps and clouds |
| Midas Touch | Purity, Radiance, Growth | Creatures killed under it drop extra gold |
| Nightshroud | Shade, Gloom, Fade | Out of combat, 30 s invisibility at a slow walk |
| Ghost Walk | Fade, Lightness, Gloom | Walk through units, slow fall, untargetable 3 s |
| Wraithform | Fade, Void, Lightness, Shade | Untargetable 4 s, then a shadow burst where you reappear |
| Terror | Dread, Void, Confusion | Fear plus shadow damage over time; the feared spread fear |
| Voidrip | Void, Static, Quake | Silence plus a shadow burst |

### Mind and Storm

| Synergy | Core members | Effect |
|---|---|---|
| Berserker Brew | Frenzy, Haste, Vigor | +30% damage, +20% attack speed, no guard or block |
| Madness | Confusion, Frenzy, Dread | The target attacks the nearest unit at double damage |
| Mindfire | Focus, Flame, Clarity | Spell power, and fire spells return mana |
| Sage's Tea | Clarity, Calm, Focus | Triple mana regen out of combat; your next alchemy hint is sharper |
| Pacifier | Calm, Slumber, Halo | Can't attack for 10 s (damage breaks it), threat wiped |
| Dreamless Sleep | Slumber, Gloom, Calm | A 20 s sleep that damage can't break for its first 3 s |
| Philosopher's Draught | Clarity, Purity, Vitality, Sanctity, Focus | Every stat up, strongly (the capstone) |
| Stormcall | Spark, Thunder, Gale | A lightning storm over the area, chaining |
| Tempest Elixir | Spark, Gale, Thunder, Charge | A storm aura around you that zaps nearby enemies |
| Lightning Rod | Charge, Spark, Weight | The target zaps everything near it, its allies included |
| Static Shell | Charge, Stone, Grit | Melee attackers are stunned 1 s (once per attacker every 6 s) |
| Quickening Spark | Spark, Haste, Focus | Cast speed, and spells can chain lightning |

That's 68 synergies. More can be added at any time: a new row needs only themed members and an
effect, and the seed gives it numbers.
