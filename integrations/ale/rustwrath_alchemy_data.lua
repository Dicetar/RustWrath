--[[
RustWrath experimental alchemy: the catalog as data. ALE (Eluna) Lua, live: no core rebuild, no
restart. The rules are in `rustwrath_alchemy.lua`; the design is
`docs/architecture/alchemy-experimental-brewing.md` and this file follows
`docs/architecture/alchemy-catalog.md`.

This file fixes what exists and its themes. The server seed (`rw_alchemy_world`) fixes every
number: reagent strengths, surprise qualities, synergy ratios and windows, reaction thresholds
and the hidden pairs. Changing a theme here changes the reagents and synergies that use it the
next time the engine loads.

Install: copy this file and `rustwrath_alchemy.lua` into the server's `run\lua_scripts` folder.
The engine reads this table when it is first used, so the load order of the two files does not
matter.
]]

RUSTWRATH_ALCHEMY_DATA = {
    version = 1,

    -- Profession: stock Alchemy.
    skill = 171,

    -- Families, in primer order. `metal`: the bar a distillation of this family takes.
    families = {
        { id = "heat", name = "Heat", metal = 2840, qualities = { "warmth", "flame", "ember", "ash", "kindling" } },
        { id = "cold", name = "Cold", metal = 3576, qualities = { "chill", "frost", "rime", "brittle", "numb" } },
        { id = "motion", name = "Motion", metal = 2841, qualities = { "swiftness", "haste", "lightness", "skimming", "recoil" } },
        { id = "life", name = "Life", metal = 2842, qualities = { "vitality", "mending", "growth", "vigor", "breath" } },
        { id = "decay", name = "Decay", metal = 3575, qualities = { "rot", "venom", "wither", "shrinking", "nausea" } },
        { id = "earth", name = "Earth", metal = 3859, qualities = { "stone", "weight", "root", "quake", "grit" } },
        { id = "light", name = "Light", metal = 3577, qualities = { "radiance", "sanctity", "glare", "purity", "halo" } },
        { id = "mind", name = "Mind", metal = 3860, qualities = { "clarity", "focus", "frenzy", "confusion", "calm", "slumber" } },
        { id = "storm", name = "Storm", metal = 6037, qualities = { "spark", "charge", "static", "gale", "thunder" } },
        { id = "shadow", name = "Shadow", metal = 12359, qualities = { "shade", "gloom", "dread", "void", "fade" } },
        { id = "arcane", name = "Modifiers", metal = 12360, modifiers = true,
            qualities = { "ward", "linger", "fierce", "spread", "hidden", "echo", "delay", "sticky", "contagion", "mirror" } },
    },

    -- Every quality: its effect on whoever it lands on, its Ward form, and whether it harms.
    qualities = {
        warmth = { name = "Warmth", effect = "Fire damage over time", ward = "Fire resistance", harmful = true },
        flame = { name = "Flame", effect = "Fire damage burst", ward = "Absorbs one fire hit", harmful = true },
        ember = { name = "Ember", effect = "Hits on the target add fire damage", ward = "Immune to burning", harmful = true },
        ash = { name = "Ash", effect = "Blinded: 25% miss chance", ward = "Immune to blinding", harmful = true },
        kindling = { name = "Kindling", effect = "Takes 15% more fire damage", ward = "Takes 15% less fire damage", harmful = true },

        chill = { name = "Chill", effect = "Movement and attack speed slowed", ward = "Frost resistance", harmful = true },
        frost = { name = "Frost", effect = "Frost damage burst", ward = "Absorbs one frost hit", harmful = true },
        rime = { name = "Rime", effect = "Rooted", ward = "Immune to roots", harmful = true },
        brittle = { name = "Brittle", effect = "Armor reduced", ward = "Armor increased", harmful = true },
        numb = { name = "Numb", effect = "Deals less damage", ward = "Takes less damage", harmful = true },

        swiftness = { name = "Swiftness", effect = "Run speed up", ward = "Immune to slows" },
        haste = { name = "Haste", effect = "Attack and cast speed up" },
        lightness = { name = "Lightness", effect = "Slow fall, higher jumps", ward = "Immune to knockback" },
        skimming = { name = "Skimming", effect = "Walk on water" },
        recoil = { name = "Recoil", effect = "Knocked back from the source", ward = "Immune to knockback", harmful = true },

        vitality = { name = "Vitality", effect = "Heal over time" },
        mending = { name = "Mending", effect = "Instant heal" },
        growth = { name = "Growth", effect = "Bigger: more maximum health, slower" },
        vigor = { name = "Vigor", effect = "Faster stamina regen" },
        breath = { name = "Breath", effect = "Water breathing" },

        rot = { name = "Rot", effect = "Disease damage over time", ward = "Disease immunity", harmful = true },
        venom = { name = "Venom", effect = "Poison damage over time", ward = "Poison immunity", harmful = true },
        wither = { name = "Wither", effect = "Healing taken reduced", ward = "Healing taken increased", harmful = true },
        shrinking = { name = "Shrinking", effect = "Smaller: less maximum health, faster", ward = "Immune to size changes", harmful = true },
        nausea = { name = "Nausea", effect = "Attack speed down; can't eat or drink", ward = "Immune to Nausea", harmful = true },

        stone = { name = "Stone", effect = "Armor up" },
        weight = { name = "Weight", effect = "Poise up, can't be knocked back, slower" },
        root = { name = "Root", effect = "Rooted", ward = "Immune to roots", harmful = true },
        quake = { name = "Quake", effect = "Stagger: interrupts a cast or strike windup", ward = "Immune to stagger", harmful = true },
        grit = { name = "Grit", effect = "Guard and block cost less" },

        radiance = { name = "Radiance", effect = "Glow: reveals stealth nearby, and you can't hide", ward = "Immune to being revealed", harmful = true },
        sanctity = { name = "Sanctity", effect = "Holy damage, double against undead and demons", ward = "Shadow resistance", harmful = true },
        glare = { name = "Glare", effect = "Disoriented 3 s", ward = "Immune to disorient", harmful = true },
        purity = { name = "Purity", effect = "Removes one magic debuff" },
        halo = { name = "Halo", effect = "Absorb shield" },

        clarity = { name = "Clarity", effect = "Mana regen" },
        focus = { name = "Focus", effect = "Spell power and spell crit up" },
        frenzy = { name = "Frenzy", effect = "Deals more damage, takes more damage", ward = "Immune to enrage effects", harmful = true },
        confusion = { name = "Confusion", effect = "Attacks random targets", ward = "Immune to confusion", harmful = true },
        calm = { name = "Calm", effect = "Loses threat; creatures won't start a fight" },
        slumber = { name = "Slumber", effect = "Sleep, broken by damage", ward = "Immune to sleep", harmful = true },

        spark = { name = "Spark", effect = "Nature damage that chains to 2 more", ward = "Nature resistance", harmful = true },
        charge = { name = "Charge", effect = "Melee attackers take nature damage" },
        static = { name = "Static", effect = "Silenced 2 s", ward = "Immune to silence", harmful = true },
        gale = { name = "Gale", effect = "Pushed away from the source; swim faster", ward = "Immune to push", harmful = true },
        thunder = { name = "Thunder", effect = "Stunned 1.5 s", ward = "Immune to stun (short)", harmful = true },

        shade = { name = "Shade", effect = "Crouch-stealth suspicion grows more slowly" },
        gloom = { name = "Gloom", effect = "Can't see far: creatures inside lose track of targets", ward = "Immune to Gloom", harmful = true },
        dread = { name = "Dread", effect = "Feared 3 s", ward = "Immune to fear", harmful = true },
        void = { name = "Void", effect = "Shadow damage", ward = "Shadow resistance", harmful = true },
        fade = { name = "Fade", effect = "Threat down; out of combat, brief invisibility" },

        ward = { name = "Ward", effect = "Turns each harmful effect into its protective form" },
        linger = { name = "Linger", effect = "x2 duration, x0.6 strength" },
        fierce = { name = "Fierce", effect = "x1.5 strength, x0.5 duration" },
        spread = { name = "Spread", effect = "Wider splash, trap and cloud; single-target uses also hit 2 nearby" },
        hidden = { name = "Hidden", effect = "No visible aura on the target" },
        echo = { name = "Echo", effect = "Applies again 5 s later at half strength" },
        delay = { name = "Delay", effect = "Applies after 3 s" },
        sticky = { name = "Sticky", effect = "Oils last 40 hits, traps fire twice, clouds last x1.5" },
        contagion = { name = "Contagion", effect = "When an effect ends, it jumps once to a unit within 5 yd" },
        mirror = { name = "Mirror", effect = "Effects on you also hit whoever hits you in melee, at half strength" },
    },

    -- Themed reactive pairs (the primer lists these; the seed adds `hidden_pairs` more).
    pairs = {
        { "warmth", "chill" }, { "flame", "frost" }, { "growth", "shrinking" }, { "vitality", "rot" },
        { "mending", "wither" }, { "radiance", "gloom" }, { "sanctity", "void" }, { "swiftness", "weight" },
        { "calm", "frenzy" }, { "clarity", "confusion" }, { "spark", "stone" },
    },
    hidden_pairs = 8,

    -- The seven bases, each taken by one item in the pot's base slot.
    bases = {
        { id = "potion", name = "Potion", item = 3371, use = "Drink: every effect on you" },
        { id = "flask", name = "Flask", item = 3372, use = "Throw up to 25 yd: a 6 yd splash that hits everyone" },
        { id = "oil", name = "Oil", item = 814, use = "Coat your weapon: harmful effects build up on what you hit" },
        { id = "salve", name = "Salve", item = 4289, use = "Touch yourself or a friend: twice as long, a bit weaker" },
        { id = "elixir", name = "Elixir", item = 8925, use = "Drink: 30 minutes, much weaker" },
        { id = "trap", name = "Trap", item = 4359, use = "Place it: the first unit that steps in sets it off" },
        { id = "smoke", name = "Smoke", item = 4357, use = "Place or throw: a cloud that pulses on everyone inside" },
    },

    -- Synergies: themed core members; the seed adds one surprise member, the ratio and the window.
    synergies = {
        { id = "searing", name = "Searing", members = { "warmth", "flame", "kindling" }, effect = "Heavy fire damage plus fire vulnerability" },
        { id = "wildfire", name = "Wildfire", members = { "flame", "gale", "ember" }, effect = "Fire that spreads to units nearby" },
        { id = "alchemists_fire", name = "Alchemist's Fire", members = { "flame", "kindling", "ember" }, effect = "Sticky fire that burns until it's dispelled" },
        { id = "cinderveil", name = "Cinderveil", members = { "ash", "gloom", "warmth" }, effect = "Smouldering blindness: 50% miss chance" },
        { id = "hearthglow", name = "Hearthglow", members = { "warmth", "vigor", "calm" }, effect = "Triple regen out of combat, cold resistance" },
        { id = "kindred_heat", name = "Kindred Heat", members = { "warmth", "mending" }, effect = "A warming heal over time with frost resistance" },
        { id = "fireproof_mail", name = "Fireproof Mail", members = { "warmth", "stone", "numb" }, effect = "Fire resistance and armor" },
        { id = "frostbind", name = "Frostbind", members = { "frost", "rime", "chill" }, effect = "Frozen solid 3 s; shatters for bonus damage" },
        { id = "shatter", name = "Shatter", members = { "brittle", "frost", "quake" }, effect = "Frozen or rooted targets take double from the next hit" },
        { id = "glacial_skin", name = "Glacial Skin", members = { "numb", "stone", "chill" }, effect = "Damage taken -20%, movement -30%" },
        { id = "winters_breath", name = "Winter's Breath", members = { "frost", "gale", "chill" }, effect = "A frontal cone of slowing frost" },
        { id = "hibernation", name = "Hibernation", members = { "chill", "slumber", "vitality" }, effect = "Sleep 10 s while healing quickly" },
        { id = "frostfire", name = "Frostfire", members = { "ember", "rime", "static" }, effect = "Fire and frost alternating every second" },

        { id = "quicksilver", name = "Quicksilver", members = { "swiftness", "haste", "lightness" }, effect = "+40% speed, +15% haste, faster stamina" },
        { id = "wind_step", name = "Wind Step", members = { "swiftness", "gale" }, effect = "Speed and long jumps" },
        { id = "featherfall", name = "Featherfall", members = { "lightness", "gale", "calm" }, effect = "Slow fall plus a forward glide" },
        { id = "blinkstep", name = "Blinkstep", members = { "swiftness", "fade", "static" }, effect = "Your next dodge, or the use itself, blinks 8 yd forward" },
        { id = "riptide", name = "Riptide", members = { "skimming", "swiftness", "breath" }, effect = "Water mastery: walk on it, breathe in it, swim at double speed" },
        { id = "recoil_spring", name = "Recoil Spring", members = { "recoil", "weight", "quake" }, effect = "A shockwave that throws everyone 10 yd back" },
        { id = "thunderstep", name = "Thunderstep", members = { "thunder", "swiftness", "recoil" }, effect = "Dodges release a stunning ring" },
        { id = "thunderbird", name = "Thunderbird", members = { "spark", "lightness", "swiftness" }, effect = "A lightning leap forward that damages what you land near" },
        { id = "giants_draught", name = "Giant's Draught", members = { "growth", "weight", "stone" }, effect = "x1.6 size, +40% health, poise up, slower" },
        { id = "mouse_draught", name = "Mouse Draught", members = { "shrinking", "swiftness", "fade" }, effect = "x0.4 size, very fast, half the suspicion" },
        { id = "earthshaker", name = "Earthshaker", members = { "quake", "weight", "thunder" }, effect = "A big stagger and heavy stance damage" },
        { id = "stoneform", name = "Stoneform", members = { "stone", "root", "numb" }, effect = "Stone for 4 s: immune to damage, can't move or act" },
        { id = "ironroot", name = "Ironroot", members = { "root", "grit", "weight" }, effect = "Can't be moved or knocked down, guard costs no stamina, but rooted" },
        { id = "iron_skin", name = "Iron Skin", members = { "stone", "grit" }, effect = "Better guard and block" },
        { id = "quicksand", name = "Quicksand", members = { "root", "chill", "quake" }, effect = "Ground that sinks enemies: rooted, then slowed" },

        { id = "phoenix_draught", name = "Phoenix Draught", members = { "flame", "mending", "vitality" }, effect = "Cheat death once within 30 s: revive at 20% health" },
        { id = "trolls_blood", name = "Troll's Blood", members = { "vitality", "vigor", "stone" }, effect = "Strong regen, in combat too" },
        { id = "second_wind", name = "Second Wind", members = { "mending", "vigor", "swiftness" }, effect = "Instant heal, full stamina, 3 s burst of speed" },
        { id = "lifebinding", name = "Lifebinding", members = { "mending", "halo", "purity" }, effect = "Heal, shield and cleanse together" },
        { id = "lightwell", name = "Lightwell", members = { "radiance", "vitality", "mending" }, effect = "Healing pulses to everyone nearby" },
        { id = "bloodbloom", name = "Bloodbloom", members = { "growth", "venom", "mending" }, effect = "Your poisons heal you for part of their damage" },
        { id = "hydra_blood", name = "Hydra Blood", members = { "growth", "vitality", "venom", "frenzy" }, effect = "Fast regen; melee attackers are poisoned" },
        { id = "beast_friend", name = "Beast Friend", members = { "calm", "growth", "vitality" }, effect = "A non-elite beast follows and fights for you for 2 min" },
        { id = "plague", name = "Plague", members = { "rot", "venom", "nausea" }, effect = "A disease that jumps to a nearby unit every 5 s" },
        { id = "withering_touch", name = "Withering Touch", members = { "wither", "brittle", "nausea" }, effect = "Armor -50%, healing taken -50%" },
        { id = "corpsebloom", name = "Corpsebloom", members = { "rot", "growth", "void" }, effect = "When the target dies, its corpse bursts into a poison cloud" },
        { id = "necrotic_gale", name = "Necrotic Gale", members = { "rot", "gale", "void" }, effect = "A shadow-disease cloud blowing outward" },
        { id = "toadstool", name = "Toadstool", members = { "venom", "nausea", "confusion" }, effect = "Hallucinogenic poison: confused, and damage over time" },
        { id = "paralytic", name = "Paralytic", members = { "venom", "rime", "static" }, effect = "Rooted at once, stunned when it ends" },
        { id = "swamp_gas", name = "Swamp Gas", members = { "venom", "flame", "gale" }, effect = "A poison cloud that explodes when fire touches it" },
        { id = "grave_dust", name = "Grave Dust", members = { "ash", "rot", "gloom" }, effect = "A blinding disease cloud" },
        { id = "soulsiphon", name = "Soulsiphon", members = { "void", "vitality", "wither" }, effect = "Drains the target's life into you" },

        { id = "sunburst", name = "Sunburst", members = { "radiance", "sanctity", "flame" }, effect = "Holy fire nova, huge against undead" },
        { id = "blinding_flash", name = "Blinding Flash", members = { "glare", "radiance", "static" }, effect = "Everyone disoriented 4 s" },
        { id = "aegis", name = "Aegis", members = { "halo", "stone", "purity" }, effect = "A big shield plus 2 s of magic immunity" },
        { id = "spellmirror", name = "Spellmirror", members = { "halo", "purity", "static" }, effect = "Reflects the next harmful spell" },
        { id = "truesight", name = "Truesight", members = { "radiance", "clarity", "focus" }, effect = "See stealth and invisibility; reveals traps and clouds" },
        { id = "midas_touch", name = "Midas Touch", members = { "purity", "radiance", "growth" }, effect = "Creatures killed under it drop extra gold" },
        { id = "nightshroud", name = "Nightshroud", members = { "shade", "gloom", "fade" }, effect = "Out of combat, 30 s invisibility at a slow walk" },
        { id = "ghost_walk", name = "Ghost Walk", members = { "fade", "lightness", "gloom" }, effect = "Walk through units, slow fall, untargetable 3 s" },
        { id = "wraithform", name = "Wraithform", members = { "fade", "void", "lightness", "shade" }, effect = "Untargetable 4 s, then a shadow burst where you reappear" },
        { id = "terror", name = "Terror", members = { "dread", "void", "confusion" }, effect = "Fear plus shadow damage over time; the feared spread fear" },
        { id = "voidrip", name = "Voidrip", members = { "void", "static", "quake" }, effect = "Silence plus a shadow burst" },

        { id = "berserker_brew", name = "Berserker Brew", members = { "frenzy", "haste", "vigor" }, effect = "+30% damage, +20% attack speed, no guard or block" },
        { id = "madness", name = "Madness", members = { "confusion", "frenzy", "dread" }, effect = "The target attacks the nearest unit at double damage" },
        { id = "mindfire", name = "Mindfire", members = { "focus", "flame", "clarity" }, effect = "Spell power, and fire spells return mana" },
        { id = "sages_tea", name = "Sage's Tea", members = { "clarity", "calm", "focus" }, effect = "Triple mana regen out of combat; your next alchemy hint is sharper" },
        { id = "pacifier", name = "Pacifier", members = { "calm", "slumber", "halo" }, effect = "Can't attack for 10 s (damage breaks it), threat wiped" },
        { id = "dreamless_sleep", name = "Dreamless Sleep", members = { "slumber", "gloom", "calm" }, effect = "A 20 s sleep that damage can't break for its first 3 s" },
        { id = "philosophers_draught", name = "Philosopher's Draught", members = { "clarity", "purity", "vitality", "sanctity", "focus" }, effect = "Every stat up, strongly" },
        { id = "stormcall", name = "Stormcall", members = { "spark", "thunder", "gale" }, effect = "A lightning storm over the area, chaining" },
        { id = "tempest_elixir", name = "Tempest Elixir", members = { "spark", "gale", "thunder", "charge" }, effect = "A storm aura around you that zaps nearby enemies" },
        { id = "lightning_rod", name = "Lightning Rod", members = { "charge", "spark", "weight" }, effect = "The target zaps everything near it, its allies included" },
        { id = "static_shell", name = "Static Shell", members = { "charge", "stone", "grit" }, effect = "Melee attackers are stunned 1 s (once per attacker every 6 s)" },
        { id = "quickening_spark", name = "Quickening Spark", members = { "spark", "haste", "focus" }, effect = "Cast speed, and spells can chain lightning" },
    },

    -- Authored reagents: item entry -> themed qualities, main first. The seed sets every strength
    -- and adds one surprise quality. `primer` marks the Northshire/Elwynn reagents the primer may
    -- name as examples.
    reagents = {
        -- Herbs
        [2447] = { primer = true, "vitality", "calm", "purity" }, -- Peacebloom
        [765] = { primer = true, "mending", "radiance", "lightness" }, -- Silverleaf
        [2449] = { primer = true, "stone", "root", "weight" }, -- Earthroot
        [785] = { primer = true, "clarity", "focus", "halo" }, -- Mageroyal
        [2450] = { primer = true, "venom", "ember", "fierce" }, -- Briarthorn
        [2453] = { primer = true, "numb", "quake", "grit" }, -- Bruiseweed
        [2452] = { primer = true, "swiftness", "haste", "gale" }, -- Swiftthistle
        [3820] = { primer = true, "breath", "skimming", "chill" }, -- Stranglekelp
        [3355] = { "stone", "grit", "growth" }, -- Wild Steelbloom
        [3356] = { "vitality", "frenzy", "warmth" }, -- Kingsblood
        [3357] = { "growth", "vitality", "vigor" }, -- Liferoot
        [3369] = { "rot", "void", "gloom" }, -- Grave Moss
        [3818] = { "fade", "shade", "lightness" }, -- Fadeleaf
        [3821] = { "sanctity", "radiance", "focus" }, -- Goldthorn
        [3358] = { "clarity", "static", "focus" }, -- Khadgar's Whisker
        [3819] = { "frost", "rime", "chill" }, -- Wintersbite
        [4625] = { "flame", "warmth", "kindling" }, -- Firebloom
        [8831] = { "confusion", "slumber", "clarity" }, -- Purple Lotus
        [8838] = { "radiance", "vigor", "warmth" }, -- Sungrass
        [8839] = { "glare", "ash", "confusion" }, -- Blindweed
        [8845] = { "fade", "void", "slumber" }, -- Ghost Mushroom
        [8846] = { "frenzy", "dread", "rot" }, -- Gromsblood
        [13463] = { "slumber", "calm", "linger" }, -- Dreamfoil
        [13465] = { "purity", "halo", "chill" }, -- Mountain Silversage
        [13466] = { "rot", "wither", "contagion" }, -- Plaguebloom
        [13467] = { "frost", "numb", "brittle" }, -- Icecap
        [13468] = { "void", "growth", "echo" }, -- Black Lotus

        -- Meat, organs and other animal parts
        [769] = { primer = true, "vigor", "growth", "weight" }, -- Chunk of Boar Meat
        [723] = { primer = true, "vitality", "wither", "frenzy" }, -- Goretusk Liver
        [731] = { primer = true, "recoil", "frenzy", "ash" }, -- Goretusk Snout
        [2672] = { primer = true, "swiftness", "frenzy", "vigor" }, -- Stringy Wolf Meat
        [1015] = { "haste", "swiftness", "fierce" }, -- Lean Wolf Flank
        [2886] = { "stone", "weight", "vigor" }, -- Crag Boar Rib
        [3173] = { "growth", "weight", "numb" }, -- Bear Meat
        [3172] = { "nausea", "rot", "growth" }, -- Boar Intestines
        [5465] = { primer = true, "venom", "haste", "sticky" }, -- Small Spider Leg
        [2251] = { "venom", "sticky", "root" }, -- Gooey Spider Leg
        [1081] = { "venom", "nausea", "vigor" }, -- Crisp Spider Meat
        [3174] = { "venom", "numb", "hidden" }, -- Spider Ichor
        [1475] = { primer = true, "venom", "wither", "fierce" }, -- Small Venom Sac
        [5466] = { "venom", "static", "recoil" }, -- Scorpid Stinger
        [1468] = { primer = true, "skimming", "breath", "swiftness" }, -- Murloc Fin
        [730] = { primer = true, "glare", "breath", "confusion" }, -- Murloc Eye
        [6889] = { primer = true, "growth", "vitality", "purity" }, -- Small Egg
        [3685] = { "growth", "frenzy", "warmth" }, -- Raptor Egg
        [12184] = { "fierce", "haste", "frenzy", "growth" }, -- Raptor Flesh
        [2673] = { "swiftness", "dread", "vigor" }, -- Coyote Meat
        [5467] = { "weight", "stone", "calm" }, -- Kodo Meat
        [3712] = { "stone", "numb", "linger" }, -- Turtle Meat
        [7974] = { "breath", "purity", "clarity" }, -- Zesty Clam Meat
        [12203] = { "frenzy", "warmth", "swiftness" }, -- Red Wolf Meat

        -- Junk
        [4865] = { primer = true, "rot", "numb", "ash" }, -- Ruined Pelt
        [4814] = { primer = true, "venom", "dread", "rot" }, -- Discolored Fang
        [4813] = { primer = true, "calm", "grit", "root" }, -- Small Leather Collar
        [11395] = { "static", "shade", "lightness" }, -- Bat Ear
        [17056] = { "lightness", "gale", "swiftness" }, -- Light Feather

        -- Cloth and leather
        [2589] = { primer = true, "lightness", "calm", "purity" }, -- Linen Cloth
        [2592] = { "warmth", "numb", "calm" }, -- Wool Cloth
        [4337] = { "root", "sticky", "lightness" }, -- Thick Spider's Silk
        [2318] = { primer = true, "grit", "stone", "numb" }, -- Light Leather
        [2934] = { primer = true, "grit", "rot", "ash" }, -- Ruined Leather Scraps

        -- Stone and ore
        [2835] = { primer = true, "stone", "weight", "quake" }, -- Rough Stone
        [2836] = { "stone", "quake", "grit" }, -- Coarse Stone
        [2770] = { primer = true, "charge", "warmth", "weight" }, -- Copper Ore
        [2771] = { "chill", "stone", "static" }, -- Tin Ore
        [2772] = { "weight", "grit", "stone" }, -- Iron Ore
        [2775] = { "sanctity", "purity", "radiance" }, -- Silver Ore
        [2776] = { "radiance", "focus", "halo" }, -- Gold Ore

        -- Gems
        [774] = { primer = true, "growth", "calm", "purity" }, -- Malachite
        [818] = { primer = true, "haste", "focus", "glare" }, -- Tigerseye
        [1210] = { primer = true, "shade", "void", "gloom" }, -- Shadowgem
        [1206] = { "vitality", "stone", "calm" }, -- Moss Agate
        [1705] = { "radiance", "clarity", "slumber" }, -- Lesser Moonstone
        [12363] = { "focus", "echo", "static" }, -- Arcane Crystal

        -- Elemental
        [7068] = { "flame", "ember", "warmth" }, -- Elemental Fire
        [7067] = { "stone", "quake", "root" }, -- Elemental Earth
        [7070] = { "breath", "chill", "mending" }, -- Elemental Water
        [7069] = { "gale", "lightness", "spark" }, -- Elemental Air
        [7078] = { "flame", "kindling", "fierce" }, -- Essence of Fire
        [7077] = { "flame", "warmth", "ember" }, -- Heart of Fire
        [7972] = { "rot", "void", "wither" }, -- Ichor of Undeath
        [4402] = { "flame", "ember", "ash" }, -- Small Flame Sac

        -- Food, drink and oils
        [159] = { primer = true, "purity", "breath", "clarity" }, -- Refreshing Spring Water
        [1179] = { primer = true, "chill", "calm", "vitality" }, -- Ice Cold Milk
        [117] = { primer = true, "vigor", "grit", "nausea" }, -- Tough Jerky
        [4536] = { primer = true, "vitality", "swiftness", "purity" }, -- Shiny Red Apple
        [4537] = { "vigor", "growth", "calm" }, -- Tel'Abim Banana
        [1707] = { "growth", "rot", "calm" }, -- Stormwind Brie
        [5527] = { "confusion", "breath", "nausea" }, -- Goblin Deviled Clams
        [6890] = { "warmth", "growth", "weight" }, -- Smoked Bear Meat
        [3829] = { "frost", "rime", "sticky" }, -- Frost Oil
        [6371] = { "flame", "kindling", "sticky" }, -- Fire Oil
    },

    -- Derived themes, for any eligible item the table above doesn't name. The first keyword group
    -- that matches the item's name gives its main themes.
    keywords = {
        { words = { "fire", "flame", "ember", "burn", "scorch", "blaze", "cinder", "magma", "lava" }, themes = { "flame", "warmth" } },
        { words = { "frost", "ice", "cold", "snow", "winter", "glacial", "frozen" }, themes = { "frost", "chill" } },
        { words = { "venom", "poison", "spider", "scorpid", "toxic", "stinger" }, themes = { "venom", "nausea" } },
        { words = { "shadow", "dark", "night", "grave", "bone", "skull", "cursed", "death" }, themes = { "void", "shade" } },
        { words = { "holy", "light", "sun", "silver", "golden", "blessed", "sacred" }, themes = { "radiance", "sanctity" } },
        { words = { "blood", "heart" }, themes = { "vitality", "frenzy" } },
        { words = { "feather", "wing", "plume" }, themes = { "lightness", "gale" } },
        { words = { "storm", "thunder", "lightning", "spark", "charged" }, themes = { "spark", "charge" } },
        { words = { "stone", "rock", "ore", "iron", "granite", "pebble" }, themes = { "stone", "weight" } },
        { words = { "egg", "seed", "leaf", "bloom", "root", "moss", "lotus", "petal", "sprout" }, themes = { "growth", "vitality" } },
        { words = { "fish", "fin", "scale", "clam", "murloc", "eel", "crab", "shell" }, themes = { "breath", "skimming" } },
        { words = { "rotten", "rotting", "ruined", "torn", "tattered", "broken", "cracked", "moldy" }, themes = { "rot", "ash" } },
        { words = { "wolf", "boar", "bear", "cat", "raptor", "meat", "flank", "rib", "steak" }, themes = { "vigor", "frenzy" } },
        { words = { "silk", "cloth", "thread", "wool", "linen", "rag" }, themes = { "lightness", "calm" } },
        { words = { "eye", "ear", "tongue", "brain" }, themes = { "clarity", "confusion" } },
        { words = { "fang", "claw", "tooth", "horn", "tusk", "talon" }, themes = { "fierce", "recoil" } },
        { words = { "dust", "ash", "powder", "sand" }, themes = { "ash", "glare" } },
        { words = { "crystal", "gem", "pearl", "jewel", "shard" }, themes = { "radiance", "clarity" } },
        { words = { "mushroom", "spore", "toadstool", "fungus" }, themes = { "confusion", "slumber" } },
        { words = { "oil", "grease", "tar", "wax" }, themes = { "sticky", "ember" } },
        { words = { "milk", "cheese", "bread", "water", "juice" }, themes = { "vigor", "calm" } },
        { words = { "wine", "ale", "beer", "rum", "brew", "grog" }, themes = { "frenzy", "confusion" } },
    },

    -- When no keyword matches: themes by item class and subclass ("class:subclass", then "class").
    classes = {
        ["0:5"] = { "vigor", "vitality" }, -- food and drink
        ["0:8"] = { "purity", "linger" }, -- other consumables
        ["0"] = { "vitality", "calm" },
        ["3"] = { "radiance", "clarity" }, -- gems
        ["5"] = { "focus", "static" }, -- reagents
        ["7:5"] = { "lightness", "calm" }, -- cloth
        ["7:6"] = { "grit", "stone" }, -- leather
        ["7:7"] = { "stone", "weight" }, -- metal and stone
        ["7:8"] = { "vigor", "growth" }, -- meat
        ["7:9"] = { "vitality", "growth" }, -- herbs
        ["7:10"] = { "charge", "focus" }, -- elemental
        ["7:12"] = { "radiance", "echo" }, -- enchanting
        ["7"] = { "grit", "purity" },
        ["15"] = { "rot", "ash" }, -- junk and miscellaneous
    },
}
