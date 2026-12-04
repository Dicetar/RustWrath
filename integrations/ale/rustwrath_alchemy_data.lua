--[[
RustWrath alchemy, essence mixing (wave 1): the authored data. ALE (Eluna) Lua, live: no core
rebuild, no restart. The rules are in `rustwrath_alchemy.lua`; the design and the wave 1 build
spec are `docs/architecture/alchemy-essence-mixing.md`.

This file fixes what exists and what it is about: the 13 essences, reagent categories and what
they lean toward, authored main essences, the effect menu (wave 1: the 51 old qualities, each
with an anchor essence) and the catalysts. The server seed (`rw_alch2_world`) fixes every number:
reagent amounts and secondary essences, the hidden catalyst properties, and every recipe's
partners and ratios.

Install: copy this file and `rustwrath_alchemy.lua` into the server's `run\lua_scripts` folder.
The engine reads this table when it is first used, so the load order does not matter.

Text fields that travel over the addon protocol (catalyst texts) contain no `:` `|` `;` `,` or
TAB: those are the protocol's separators.
]]

RUSTWRATH_ALCHEMY_DATA = {
    version = 2,

    -- Professions: stock Alchemy, and the three that join it for the combined skill.
    skill = 171,
    combined_skills = { 171, 182, 186, 333 }, -- Alchemy, Herbalism, Mining, Enchanting

    -- Essence categories, in primer order. `color`: RRGGBB.
    categories = {
        { id = "elemental", name = "Elemental", color = "ff8c40" },
        { id = "body", name = "Body", color = "5fd35f" },
        { id = "spirit", name = "Spirit", color = "b48cff" },
        { id = "principle", name = "Principle", color = "e6cc80" },
    },

    -- The 13 essences. `icon`: a stock 3.3.5 texture that reads well at ~14 px (the client
    -- tooltip draws it in the essence line). `covers`: what the essence is about (primer).
    essences = {
        { id = "heat", name = "Heat", category = "elemental", color = "ff6a2a",
            icon = "Interface\\Icons\\Spell_Fire_Fire", covers = "fire, burning, embers, smoke, explosions" },
        { id = "cold", name = "Cold", category = "elemental", color = "6ac8ff",
            icon = "Interface\\Icons\\Spell_Frost_FrostBolt02", covers = "ice, frost, chill, water, mist" },
        { id = "storm", name = "Storm", category = "elemental", color = "9fb4ff",
            icon = "Interface\\Icons\\Spell_Nature_Lightning", covers = "lightning, wind, air, thunder" },
        { id = "earth", name = "Earth", category = "elemental", color = "c09050",
            icon = "Interface\\Icons\\Spell_Nature_EarthQuake", covers = "stone, weight, roots, metal, ground and surfaces" },
        { id = "life", name = "Life", category = "body", color = "4cd94c",
            icon = "Interface\\Icons\\Spell_Nature_Rejuvenation", covers = "healing, growth, vigor, blood, bonds, hunger, soul" },
        { id = "decay", name = "Decay", category = "body", color = "a0c030",
            icon = "Interface\\Icons\\Spell_Nature_CorrosiveBreath", covers = "poison, rot, disease, withering, corrosion" },
        { id = "motion", name = "Motion", category = "body", color = "e8e0a0",
            icon = "Interface\\Icons\\Ability_Rogue_Sprint", covers = "speed, pushes, space, teleports, swaps, distance" },
        { id = "light", name = "Light", category = "spirit", color = "ffe066",
            icon = "Interface\\Icons\\Spell_Holy_HolyBolt", covers = "holy, radiance, revealing, purity, stars" },
        { id = "shadow", name = "Shadow", category = "spirit", color = "a070d0",
            icon = "Interface\\Icons\\Spell_Shadow_ShadowBolt", covers = "darkness, fear, stealth, void, absence, moon" },
        { id = "mind", name = "Mind", category = "spirit", color = "ff88cc",
            icon = "Interface\\Icons\\Spell_Shadow_Brainwash", covers = "thought, charm, confusion, sound, voice, silence, words" },
        { id = "time", name = "Time", category = "principle", color = "d8c090",
            icon = "Interface\\Icons\\Spell_Holy_BorrowedTime", covers = "delay, rewind, pause, aging, ripening, stasis" },
        { id = "law", name = "Law", category = "principle", color = "c8d0d8",
            icon = "Interface\\Icons\\Spell_Holy_FistOfJustice", covers = "rules, oaths, conditions, order, balance, prices" },
        { id = "chaos", name = "Chaos", category = "principle", color = "ff4f9a",
            icon = "Interface\\Icons\\Ability_Warlock_ChaosBolt", covers = "randomness, fate, luck, debt, wealth, the fey" },
    },

    -- Reagent categories: what their secondary essences lean toward, and the main essence when
    -- nothing more specific names one. The design's 13, plus cloth, food and "other".
    reagent_categories = {
        herb = { name = "Herbs", lean = { "life", "decay", "mind", "light" }, main = "life" },
        mushroom = { name = "Mushrooms", lean = { "decay", "shadow", "mind" }, main = "decay" },
        ore = { name = "Ore, bars and stone", lean = { "earth", "heat", "cold" }, main = "earth" },
        gem = { name = "Gems", lean = { "light", "law", "time" }, main = "light" },
        meat = { name = "Meat", lean = { "life", "heat" }, main = "life" },
        fish = { name = "Fish", lean = { "cold", "motion" }, main = "cold" },
        beast = { name = "Beast parts", lean = { "motion", "life", "earth" }, main = "motion" },
        feather = { name = "Feathers", lean = { "motion", "storm" }, main = "motion" },
        bone = { name = "Bones and undead parts", lean = { "decay", "shadow", "time" }, main = "decay" },
        insect = { name = "Insect parts", lean = { "decay", "chaos", "motion" }, main = "decay" },
        -- Motes lean to their own element: the engine doubles the main essence's pull.
        mote = { name = "Elemental motes", lean = {}, main = "earth", own = true },
        dust = { name = "Dusts and enchanting materials", lean = { "law", "chaos", "mind" }, main = "law" },
        blood = { name = "Blood and ichor", lean = { "life", "chaos" }, main = "life" },
        cloth = { name = "Cloth", lean = { "motion", "mind", "life" }, main = "motion" },
        food = { name = "Food and drink", lean = { "life", "heat", "cold" }, main = "life" },
        other = { name = "Odds and ends", lean = { "chaos", "law", "earth", "time" }, main = "chaos" },
    },

    -- Item class:subclass (then class) that decides the category outright, before any keyword.
    category_by_class_first = {
        ["7:10"] = "mote", -- elemental
        ["7:12"] = "dust", -- enchanting
        ["3"] = "gem",
    },

    -- Name keywords (whole words, a plural "s" allowed), first match wins.
    category_keywords = {
        { cat = "mote", words = { "mote", "elemental", "primal", "crystallized" } },
        { cat = "mushroom", words = { "mushroom", "spore", "toadstool", "fungus", "morel", "shroom", "truffle" } },
        { cat = "feather", words = { "feather", "plume", "wing", "quill" } },
        { cat = "fish", words = { "fish", "fin", "clam", "eel", "crab", "mackerel", "snapper", "salmon", "trout",
            "catfish", "murloc", "lobster", "squid", "minnow", "grouper", "smallfish", "mussel", "oyster" } },
        { cat = "insect", words = { "spider", "scorpid", "insect", "carapace", "beetle", "wasp", "silithid", "chitin",
            "mandible", "stinger", "larva", "bug", "moth", "venom" } },
        { cat = "bone", words = { "bone", "skull", "skeleton", "undead", "undeath", "grave", "tomb", "corpse", "ghoul",
            "zombie", "ectoplasm", "ghostly" } },
        { cat = "blood", words = { "blood", "ichor", "heart", "sac", "gland", "bile", "plasma" } },
        { cat = "gem", words = { "gem", "crystal", "pearl", "jewel", "agate", "malachite", "tigerseye", "shadowgem",
            "moonstone", "citrine", "jade", "ruby", "sapphire", "emerald", "opal", "diamond", "topaz", "garnet",
            "amethyst", "aquamarine", "bloodstone", "onyx" } },
        { cat = "ore", words = { "ore", "bar", "stone", "rock", "pebble", "granite", "flux", "iron", "copper", "tin",
            "mithril", "thorium", "metal", "ingot", "coal", "nugget", "salt" } },
        { cat = "beast", words = { "fang", "claw", "tooth", "horn", "tusk", "talon", "hide", "pelt", "scale", "leather",
            "hoof", "mane", "tail", "snout", "paw", "antler", "shell", "fur", "skin", "collar", "ear", "eye" } },
        { cat = "meat", words = { "meat", "flank", "rib", "steak", "liver", "loin", "haunch", "bacon", "venison", "ham",
            "sausage", "egg", "chop", "leg", "jerky", "tongue" } },
        { cat = "herb", words = { "leaf", "bloom", "root", "moss", "lotus", "petal", "sprout", "weed", "thistle",
            "flower", "herb", "vine", "thorn", "kelp", "blossom", "seed", "bark", "berry", "lichen", "cap" } },
        { cat = "cloth", words = { "cloth", "wool", "linen", "thread", "rag", "runecloth", "mageweave", "bolt" } },
        { cat = "food", words = { "bread", "milk", "water", "cheese", "juice", "wine", "ale", "beer", "rum", "brew",
            "apple", "banana", "melon", "pie", "cake", "stew", "soup" } },
    },

    -- When no keyword matches: class:subclass, then class.
    category_by_class = {
        ["7:9"] = "herb", ["7:7"] = "ore", ["7:8"] = "meat", ["7:5"] = "cloth", ["7:6"] = "beast",
        ["7:10"] = "mote", ["7:12"] = "dust", ["3"] = "gem", ["0:5"] = "food", ["5"] = "dust",
        ["0"] = "other", ["7"] = "other", ["15"] = "other",
    },

    -- Main essence from the name (whole words, a plural "s" allowed), first match wins; checked
    -- after the hand table below and before the category's default.
    main_keywords = {
        { essence = "heat", words = { "fire", "flame", "ember", "burning", "scorched", "blaze", "cinder", "magma", "lava",
            "molten", "firebloom", "smoke", "pepper", "infernal", "searing", "hot" } },
        { essence = "cold", words = { "frost", "ice", "icy", "cold", "snow", "winter", "glacial", "frozen", "water", "mist",
            "kelp", "chill", "frostweave", "tide" } },
        { essence = "storm", words = { "storm", "thunder", "lightning", "spark", "charged", "air", "wind", "static",
            "zephyr", "breeze", "copper" } },
        { essence = "shadow", words = { "shadow", "dark", "night", "void", "moon", "moonstone", "shadowgem", "fade",
            "ghost", "black", "umbral", "gloom", "dusk", "nightmare" } },
        { essence = "light", words = { "holy", "light", "sun", "sunlight", "silver", "golden", "blessed", "sacred",
            "radiant", "divine", "star", "pure", "purified", "bright", "glowing" } },
        { essence = "mind", words = { "mind", "dream", "mana", "arcane", "whisker", "brain", "song", "sage", "wisdom",
            "rune", "thought", "mystic", "magic", "astral" } },
        { essence = "time", words = { "time", "ancient", "aged", "age", "hourglass", "fossil", "timeless", "eternal",
            "infinite", "amber", "bronze", "old" } },
        { essence = "law", words = { "law", "oath", "seal", "order", "writ", "crown", "noble", "royal", "king", "justice",
            "balance", "coin", "collar", "chain", "lock" } },
        { essence = "chaos", words = { "chaos", "wild", "chaotic", "fel", "demon", "imp", "luck", "lucky", "dice", "fey",
            "faerie", "sprite", "strange", "gold", "felweed", "nether" } },
        { essence = "decay", words = { "rot", "rotting", "rotten", "poison", "venom", "toxic", "plague", "disease",
            "rancid", "decay", "putrid", "moldy", "ruined", "corrupted", "ichor", "slime", "acid", "gooey", "bile",
            "deathweed" } },
        { essence = "earth", words = { "stone", "rock", "earth", "iron", "granite", "pebble", "root", "clay", "sand", "mud",
            "metal", "steel", "thorium", "mithril" } },
        { essence = "motion", words = { "swift", "quick", "fleet", "leg", "hoof", "fin", "feather", "wing", "flank",
            "wolf", "cat", "hawk", "running" } },
        { essence = "life", words = { "life", "living", "heal", "healing", "egg", "blood", "heart", "apple", "berry",
            "fruit", "seed", "bloom", "meat", "bread", "milk", "green" } },
    },

    -- Authored reagents: item entry -> main essence. `primer` marks the Northshire and Elwynn
    -- reagents the primer names as examples.
    reagents = {
        -- Herbs
        [2447] = { main = "life", primer = true }, -- Peacebloom
        [765] = { main = "light", primer = true }, -- Silverleaf
        [2449] = { main = "earth", primer = true }, -- Earthroot
        [785] = { main = "mind", primer = true }, -- Mageroyal
        [2450] = { main = "decay", primer = true }, -- Briarthorn
        [2453] = { main = "earth", primer = true }, -- Bruiseweed
        [2452] = { main = "motion", primer = true }, -- Swiftthistle
        [3820] = { main = "cold", primer = true }, -- Stranglekelp
        [3355] = { main = "earth" }, -- Wild Steelbloom
        [3356] = { main = "life" }, -- Kingsblood
        [3357] = { main = "life" }, -- Liferoot
        [3369] = { main = "decay" }, -- Grave Moss
        [3818] = { main = "shadow" }, -- Fadeleaf
        [3821] = { main = "light" }, -- Goldthorn
        [3358] = { main = "mind" }, -- Khadgar's Whisker
        [3819] = { main = "cold" }, -- Wintersbite
        [4625] = { main = "heat" }, -- Firebloom
        [8831] = { main = "mind" }, -- Purple Lotus
        [8838] = { main = "light" }, -- Sungrass
        [8839] = { main = "shadow" }, -- Blindweed
        [8845] = { main = "shadow" }, -- Ghost Mushroom
        [8846] = { main = "chaos" }, -- Gromsblood
        [13463] = { main = "mind" }, -- Dreamfoil
        [13465] = { main = "light" }, -- Mountain Silversage
        [13466] = { main = "decay" }, -- Plaguebloom
        [13467] = { main = "cold" }, -- Icecap
        [13468] = { main = "chaos" }, -- Black Lotus

        -- Northshire and Elwynn animal parts and junk
        [769] = { main = "life", primer = true }, -- Chunk of Boar Meat
        [723] = { main = "life", primer = true }, -- Goretusk Liver
        [731] = { main = "earth", primer = true }, -- Goretusk Snout
        [2672] = { main = "motion", primer = true }, -- Stringy Wolf Meat
        [5465] = { main = "decay", primer = true }, -- Small Spider Leg
        [1475] = { main = "decay", primer = true }, -- Small Venom Sac
        [1468] = { main = "cold", primer = true }, -- Murloc Fin
        [730] = { main = "mind", primer = true }, -- Murloc Eye
        [6889] = { main = "life", primer = true }, -- Small Egg
        [4865] = { main = "decay", primer = true }, -- Ruined Pelt
        [4814] = { main = "shadow", primer = true }, -- Discolored Fang
        [4813] = { main = "law", primer = true }, -- Small Leather Collar
        [2589] = { main = "motion", primer = true }, -- Linen Cloth
        [2318] = { main = "earth", primer = true }, -- Light Leather
        [2934] = { main = "decay", primer = true }, -- Ruined Leather Scraps
        [2835] = { main = "earth", primer = true }, -- Rough Stone
        [2770] = { main = "storm", primer = true }, -- Copper Ore
        [774] = { main = "life", primer = true }, -- Malachite
        [818] = { main = "motion", primer = true }, -- Tigerseye
        [1210] = { main = "shadow", primer = true }, -- Shadowgem
        [159] = { main = "cold", primer = true }, -- Refreshing Spring Water
        [1179] = { main = "cold", primer = true }, -- Ice Cold Milk
        [117] = { main = "time", primer = true }, -- Tough Jerky
        [4536] = { main = "life", primer = true }, -- Shiny Red Apple

        -- Others with an obvious main essence
        [2771] = { main = "cold" }, -- Tin Ore
        [2772] = { main = "earth" }, -- Iron Ore
        [2775] = { main = "light" }, -- Silver Ore
        [2776] = { main = "chaos" }, -- Gold Ore
        [1705] = { main = "shadow" }, -- Lesser Moonstone
        [1206] = { main = "life" }, -- Moss Agate
        [12363] = { main = "law" }, -- Arcane Crystal
        [7068] = { main = "heat" }, -- Elemental Fire
        [7067] = { main = "earth" }, -- Elemental Earth
        [7070] = { main = "cold" }, -- Elemental Water
        [7069] = { main = "storm" }, -- Elemental Air
        [7078] = { main = "heat" }, -- Essence of Fire
        [7076] = { main = "earth" }, -- Essence of Earth
        [7080] = { main = "cold" }, -- Essence of Water
        [7082] = { main = "storm" }, -- Essence of Air
        [7077] = { main = "heat" }, -- Heart of Fire
        [7972] = { main = "decay" }, -- Ichor of Undeath
        [12808] = { main = "decay" }, -- Essence of Undeath
        [12803] = { main = "life" }, -- Living Essence
        [4402] = { main = "heat" }, -- Small Flame Sac
        [3829] = { main = "cold" }, -- Frost Oil
        [6371] = { main = "heat" }, -- Fire Oil
        [11395] = { main = "mind" }, -- Bat Ear
        [17056] = { main = "motion" }, -- Light Feather
        [5466] = { main = "decay" }, -- Scorpid Stinger
        [2251] = { main = "decay" }, -- Gooey Spider Leg
        [3174] = { main = "decay" }, -- Spider Ichor
        [3685] = { main = "life" }, -- Raptor Egg
        [12184] = { main = "motion" }, -- Raptor Flesh
        [3712] = { main = "time" }, -- Turtle Meat
        [5467] = { main = "earth" }, -- Kodo Meat
        [1015] = { main = "motion" }, -- Lean Wolf Flank
    },

    -- The effect menu, wave 1: the 51 old qualities, with their old ids, names and texts, the
    -- Ward form, whether they harm, and the anchor essence every recipe for them includes (their
    -- old family). In primer order.
    effects = {
        { id = "warmth", anchor = "heat", name = "Warmth", effect = "Fire damage over time", ward = "Fire resistance", harmful = true },
        { id = "flame", anchor = "heat", name = "Flame", effect = "Fire damage burst", ward = "Absorbs one fire hit", harmful = true },
        { id = "ember", anchor = "heat", name = "Ember", effect = "Hits on the target add fire damage", ward = "Immune to burning", harmful = true },
        { id = "ash", anchor = "heat", name = "Ash", effect = "Blinded: 25% miss chance", ward = "Immune to blinding", harmful = true },
        { id = "kindling", anchor = "heat", name = "Kindling", effect = "Takes 15% more fire damage", ward = "Takes 15% less fire damage", harmful = true },

        { id = "chill", anchor = "cold", name = "Chill", effect = "Movement and attack speed slowed", ward = "Frost resistance", harmful = true },
        { id = "frost", anchor = "cold", name = "Frost", effect = "Frost damage burst", ward = "Absorbs one frost hit", harmful = true },
        { id = "rime", anchor = "cold", name = "Rime", effect = "Rooted", ward = "Immune to roots", harmful = true },
        { id = "brittle", anchor = "cold", name = "Brittle", effect = "Armor reduced", ward = "Armor increased", harmful = true },
        { id = "numb", anchor = "cold", name = "Numb", effect = "Deals less damage", ward = "Takes less damage", harmful = true },

        { id = "swiftness", anchor = "motion", name = "Swiftness", effect = "Run speed up", ward = "Immune to slows" },
        { id = "haste", anchor = "motion", name = "Haste", effect = "Attack and cast speed up" },
        { id = "lightness", anchor = "motion", name = "Lightness", effect = "Slow fall, higher jumps", ward = "Immune to knockback" },
        { id = "skimming", anchor = "motion", name = "Skimming", effect = "Walk on water" },
        { id = "recoil", anchor = "motion", name = "Recoil", effect = "Knocked back from the source", ward = "Immune to knockback", harmful = true },

        { id = "vitality", anchor = "life", name = "Vitality", effect = "Heal over time" },
        { id = "mending", anchor = "life", name = "Mending", effect = "Instant heal" },
        { id = "growth", anchor = "life", name = "Growth", effect = "Bigger: more maximum health, slower" },
        { id = "vigor", anchor = "life", name = "Vigor", effect = "Faster stamina regen" },
        { id = "breath", anchor = "life", name = "Breath", effect = "Water breathing" },

        { id = "rot", anchor = "decay", name = "Rot", effect = "Disease damage over time", ward = "Disease immunity", harmful = true },
        { id = "venom", anchor = "decay", name = "Venom", effect = "Poison damage over time", ward = "Poison immunity", harmful = true },
        { id = "wither", anchor = "decay", name = "Wither", effect = "Healing taken reduced", ward = "Healing taken increased", harmful = true },
        { id = "shrinking", anchor = "decay", name = "Shrinking", effect = "Smaller: less maximum health, faster", ward = "Immune to size changes", harmful = true },
        { id = "nausea", anchor = "decay", name = "Nausea", effect = "Attack speed down; can't eat or drink", ward = "Immune to Nausea", harmful = true },

        { id = "stone", anchor = "earth", name = "Stone", effect = "Armor up" },
        { id = "weight", anchor = "earth", name = "Weight", effect = "Poise up, can't be knocked back, slower" },
        { id = "root", anchor = "earth", name = "Root", effect = "Rooted", ward = "Immune to roots", harmful = true },
        { id = "quake", anchor = "earth", name = "Quake", effect = "Stagger: interrupts a cast or strike windup", ward = "Immune to stagger", harmful = true },
        { id = "grit", anchor = "earth", name = "Grit", effect = "Guard and block cost less" },

        { id = "radiance", anchor = "light", name = "Radiance", effect = "Glow: reveals stealth nearby, and you can't hide", ward = "Immune to being revealed", harmful = true },
        { id = "sanctity", anchor = "light", name = "Sanctity", effect = "Holy damage, double against undead and demons", ward = "Shadow resistance", harmful = true },
        { id = "glare", anchor = "light", name = "Glare", effect = "Disoriented 3 s", ward = "Immune to disorient", harmful = true },
        { id = "purity", anchor = "light", name = "Purity", effect = "Removes one magic debuff" },
        { id = "halo", anchor = "light", name = "Halo", effect = "Absorb shield" },

        { id = "clarity", anchor = "mind", name = "Clarity", effect = "Mana regen" },
        { id = "focus", anchor = "mind", name = "Focus", effect = "Spell power and spell crit up" },
        { id = "frenzy", anchor = "mind", name = "Frenzy", effect = "Deals more damage, takes more damage", ward = "Immune to enrage effects", harmful = true },
        { id = "confusion", anchor = "mind", name = "Confusion", effect = "Attacks random targets", ward = "Immune to confusion", harmful = true },
        { id = "calm", anchor = "mind", name = "Calm", effect = "Loses threat; creatures won't start a fight" },
        { id = "slumber", anchor = "mind", name = "Slumber", effect = "Sleep, broken by damage", ward = "Immune to sleep", harmful = true },

        { id = "spark", anchor = "storm", name = "Spark", effect = "Nature damage that chains to 2 more", ward = "Nature resistance", harmful = true },
        { id = "charge", anchor = "storm", name = "Charge", effect = "Melee attackers take nature damage" },
        { id = "static", anchor = "storm", name = "Static", effect = "Silenced 2 s", ward = "Immune to silence", harmful = true },
        { id = "gale", anchor = "storm", name = "Gale", effect = "Pushed away from the source; swim faster", ward = "Immune to push", harmful = true },
        { id = "thunder", anchor = "storm", name = "Thunder", effect = "Stunned 1.5 s", ward = "Immune to stun (short)", harmful = true },

        { id = "shade", anchor = "shadow", name = "Shade", effect = "Crouch-stealth suspicion grows more slowly" },
        { id = "gloom", anchor = "shadow", name = "Gloom", effect = "Can't see far: creatures inside lose track of targets", ward = "Immune to Gloom", harmful = true },
        { id = "dread", anchor = "shadow", name = "Dread", effect = "Feared 3 s", ward = "Immune to fear", harmful = true },
        { id = "void", anchor = "shadow", name = "Void", effect = "Shadow damage", ward = "Shadow resistance", harmful = true },
        { id = "fade", anchor = "shadow", name = "Fade", effect = "Threat down; out of combat, brief invisibility" },
    },

    -- The seven forms, each made in a stack of its vessel item (the cauldron's form slot).
    bases = {
        { id = "potion", name = "Potion", item = 3371, use = "Drink: every effect on you" },
        { id = "flask", name = "Flask", item = 3372, use = "Throw up to 25 yd: a 6 yd splash that hits everyone" },
        { id = "oil", name = "Oil", item = 814, use = "Coat your weapon: harmful effects build up on what you hit" },
        { id = "salve", name = "Salve", item = 4289, use = "Touch yourself or a friend: twice as long, a bit weaker" },
        { id = "elixir", name = "Elixir", item = 8925, use = "Drink: 30 minutes, much weaker" },
        { id = "trap", name = "Trap", item = 4359, use = "Place it: the first unit that steps in sets it off" },
        { id = "smoke", name = "Smoke", item = 4357, use = "Place or throw: a cloud that pulses on everyone inside" },
    },

    -- Modifiers a catalyst can carry. `brew`: it travels with the brew to the effect engine
    -- (rustwrath_alchemy_effects.lua) as a modifier entry; the others act in the pot. Texts carry
    -- no protocol separators (see the header).
    modifiers = {
        ward = { name = "Ward", brew = true, text = "Turns each harmful effect into its protective form" },
        linger = { name = "Linger", brew = true, text = "Effects last twice as long at 0.6 strength" },
        fierce = { name = "Fierce", brew = true, text = "Effects hit 1.5 times as hard for half as long" },
        spread = { name = "Spread", brew = true, text = "Wider splash and trap and cloud - single uses also touch 2 nearby" },
        hidden = { name = "Hidden", brew = true, text = "No visible aura on the target" },
        echo = { name = "Echo", brew = true, text = "Effects apply again 5 s later at half strength" },
        delay = { name = "Delay", brew = true, text = "Effects apply after 3 s" },
        sticky = { name = "Sticky", brew = true, text = "Oils last 40 hits - traps fire twice - clouds last 1.5 times as long" },
        contagion = { name = "Contagion", brew = true, text = "When an effect ends it jumps once to a unit within 5 yd" },
        mirror = { name = "Mirror", brew = true, text = "Effects on you also hit whoever strikes you in melee at half strength" },
        stabiliser = { name = "Stabiliser", text = "Halves the pot's volatility" },
        wild = { name = "Wild", text = "Adds 10 volatility - effects may form one tier above your skill's cap" },
        potent = { name = "Potent", text = "One more effect activates" },
        impotent = { name = "Impotent", text = "One fewer effect activates (at least one)" },

        -- Cap catalysts: they change which formed effects the skill wakes (no `brew`: they act in
        -- the pot, never on the brew). Rarity and drops follow the same rules as every catalyst.
        net_sieve = { name = "Net Sieve", text = "Drops one random active effect" },
        prune_ash = { name = "Prune Ash", text = "Drops the weakest active effect - the rest gain a tier" },
        throne_crown = { name = "Throne Room Crown",
            text = "The strongest effect takes a second slot and gains a tier" },
        kings_signet = { name = "King's Court Signet",
            text = "Only the strongest effect activates - two tiers stronger" },
        exhaust_crack = { name = "Exhaust Crack",
            text = "Two more effects activate past your cap - the pot never turns to sludge" },
        fusing_salt = { name = "Fusing Salt", text = "The two weakest effects merge into one - freeing a slot" },
        unravel_thread = { name = "Unravel Thread",
            text = "The strongest effect also wakes a lesser cousin in an extra slot" },
        dregs_salt = { name = "Dregs Salt", text = "Leftover essences form one extra minor effect at T1" },

        -- Mixing catalysts: they change the essences before any recipe forms.
        double_essence = { name = "Double Essence", text = "The largest essence counts twice in the mix" },
        hinge_stone = { name = "Hinge Stone", text = "The two largest essences swap places in the mix" },
        copper_mirror = { name = "Copper Mirror",
            text = "The largest reagent counts twice - the smallest is eaten as the fee" },
    },

    -- Catalysts. Common and uncommon ones are existing items with a new use. Rare and legendary
    -- ones are new items, made live by the engine and dropped by rare and elite creatures
    -- (Potent, Impotent, the wave 10b rows and the cap and mixing rows below).
    -- `clone`: for a new item, the stock item it is cloned from (class, icon, model).
    catalysts = {
        { entry = 17033, modifier = "ward", rarity = "common" }, -- Symbol of Divinity (reagent vendors)
        { entry = 17034, modifier = "linger", rarity = "common" }, -- Maple Seed (reagent vendors)
        { entry = 2930, modifier = "fierce", rarity = "common" }, -- Essence of Pain (poison vendors)
        { entry = 10940, modifier = "spread", rarity = "common" }, -- Strange Dust (enchanting)
        { entry = 5140, modifier = "hidden", rarity = "common" }, -- Flash Powder (reagent vendors)
        { entry = 2880, modifier = "delay", rarity = "common" }, -- Weak Flux (trade vendors)
        { entry = 3669, modifier = "sticky", rarity = "common" }, -- Gelatinous Goo (oozes)
        { entry = 2928, modifier = "contagion", rarity = "common" }, -- Dust of Decay (poison vendors)
        { entry = 17020, modifier = "echo", rarity = "uncommon" }, -- Arcane Powder (reagent vendors)
        { entry = 6529, modifier = "mirror", rarity = "uncommon" }, -- Shiny Bauble (fishing vendors)
        { entry = 8150, modifier = "stabiliser", rarity = "uncommon" }, -- Deeprock Salt (mining)
        { entry = 17031, modifier = "wild", rarity = "uncommon" }, -- Rune of Teleportation (reagent vendors)
        { entry = 814000, modifier = "potent", rarity = "rare", new = true, clone = 11135,
            name = "Potent Catalyst", description = "One more effect activates in the pot." },
        { entry = 814001, modifier = "impotent", rarity = "rare", new = true, clone = 11083,
            name = "Impotent Catalyst", description = "One fewer effect activates in the pot." },

        -- Cap and mixing catalysts. Common and uncommon ones are existing trade goods; rare and
        -- legendary ones are new items in 814300-814399, cloned from stock items and made live by
        -- the engine.
        { entry = 2592, modifier = "net_sieve", rarity = "common" }, -- Wool Cloth
        { entry = 5500, modifier = "double_essence", rarity = "uncommon" }, -- Iridescent Pearl
        { entry = 11137, modifier = "hinge_stone", rarity = "uncommon" }, -- Vision Dust
        { entry = 4604, modifier = "dregs_salt", rarity = "uncommon" }, -- Forest Mushroom Cap
        { entry = 814300, modifier = "prune_ash", rarity = "rare", new = true, clone = 11135,
            name = "Prune Ash", description = "Drops the weakest effect and raises the rest." },
        { entry = 814301, modifier = "throne_crown", rarity = "rare", new = true, clone = 11135,
            name = "Throne Room Crown", description = "The strongest effect takes a second slot." },
        { entry = 814302, modifier = "kings_signet", rarity = "legendary", new = true, clone = 14344,
            name = "King's Court Signet", description = "Only the strongest effect activates, two tiers stronger." },
        { entry = 814303, modifier = "exhaust_crack", rarity = "rare", new = true, clone = 11083,
            name = "Exhaust Crack", description = "Two more effects activate and the pot never turns to sludge." },
        { entry = 814304, modifier = "fusing_salt", rarity = "rare", new = true, clone = 11135,
            name = "Fusing Salt", description = "Merges the two weakest effects into one." },
        { entry = 814305, modifier = "unravel_thread", rarity = "rare", new = true, clone = 11135,
            name = "Unravel Thread", description = "Splits a lesser cousin from the strongest effect." },
        { entry = 814306, modifier = "copper_mirror", rarity = "rare", new = true, clone = 10978,
            name = "Copper Mirror", description = "Copies the largest reagent and eats the smallest." },
    },

    -- Hidden catalyst properties (about 1% of reagent kinds): the modifiers they may carry.
    -- A legendary one also counts as Potent.
    hidden_modifiers = { "ward", "linger", "fierce", "spread", "hidden", "echo", "delay", "sticky", "contagion",
        "mirror", "stabiliser", "wild" },
}
