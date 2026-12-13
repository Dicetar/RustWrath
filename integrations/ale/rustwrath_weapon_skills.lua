--[=[
RustWrath: weapon skills and attunements, core. ALE (Eluna) Lua, live: no core rebuild.

Design: docs/superpowers/specs/2026-12-09-weapon-skills-attunements-design.md.

This file is the data, the formulas and the rolls. The Souls hit path, skill messages, stones, the
stone-lore NPC and the client build on it. No database: the tables are plain Lua data.

Globals:
  RUSTWRATH_WEAPON_SKILLS = W
    W.ATTUNEMENTS[id] = { key, name, school, stats, kind, desc }   school: SpellSchool or nil
    W.SKILLS[id]      = { key, name, kind, groups, clip, cd_ms, desc, mv, stance, area, element,
                          buff, er_art, ... }
                          stance_art: an Elden Ring stance Ash (held, then a light or heavy
                          strike, heavy_mv); follows / follow_mv: SKILL_FOLLOWs taken (1) and
                          their motion value (mv); heal_pct: health a full hit gives back;
                          self_pct: health each press and follow-up costs (never the last point)
    W.PLAYS[id]                           an Ash's further blows, taps and follow-ups
    W.expected_stat(level), W.attune_split(player, id), W.skill_cost(max_mana, level),
    W.mana_bonus(spent), W.fits(skill_id, group), W.roll_skill(group, named), W.roll_attunement()
    W.STONE_POOLS["skill:<id>" | "attunement:<id>"] = { types = {creature types}, text }
    W.K                                   tuning: drop chances, the named window, the traits miss cache
    W.recent_promoted_kill[player guid low] = os.time() of a boss-tier kill; the first weapon
                                          looted within K.NAMED_WINDOW_S rolls a named skill
    W.traits_of(item)                     a weapon's traits row for every hit: group first, misses cached
    W.area_target(player, unit, foes)     whether an area skill may add the unit itself
    W.aimed_target(player, unit, foes, half_arc, selected)  whether an aimed Ash strikes the unit
    W.status[target guid key] = { blood, poison, at }   blood and poison counters
    W.status_hit(player, unit, attunement_id, cap, add) after each landed hit: counts, bursts
                                                        blood, starts the poison DoT
    W.give_named_stone(player, kind, id)   kind "skill" | "attunement" (bounty leads pay with it)
    W.lore_spots, W.lore_select            the stone-lore NPC (entry 20369, gossip menu 920721)
  RUSTWRATH_ATTUNEMENTS = W.ATTUNEMENTS      (read by the catalysts session)
  rw_weapon_traits_on_roll.weapon_skills     sets row.skill and row.attunement on a new roll
]=]

local W = {}

local SCHOOL_HOLY, SCHOOL_FIRE, SCHOOL_NATURE, SCHOOL_FROST, SCHOOL_ARCANE = 1, 2, 3, 4, 6
local STAT_STR, STAT_AGI, STAT_STA, STAT_INT, STAT_SPI = 0, 1, 2, 3, 4

-- Attunements. Ids are shared with the catalysts session.
W.ATTUNEMENTS = {
    [0] = { key = "standard", name = "Standard", school = nil, stats = {}, kind = "none",
        desc = "The stock hit." },
    [1] = { key = "heavy", name = "Heavy", school = nil, stats = { STAT_STR }, kind = "common",
        desc = "Physical damage up to 10% higher, scaling with Strength." },
    [2] = { key = "keen", name = "Keen", school = nil, stats = { STAT_AGI }, kind = "common",
        desc = "Physical damage up to 10% higher, scaling with Agility." },
    [3] = { key = "quality", name = "Quality", school = nil, stats = { STAT_STR, STAT_AGI },
        kind = "common", desc = "Physical damage up to 5% higher each from Strength and Agility." },
    [4] = { key = "magic", name = "Magic", school = SCHOOL_ARCANE, stats = { STAT_INT },
        kind = "named", desc = "30% of the damage becomes arcane, up to 45% with Intellect." },
    [5] = { key = "cold", name = "Cold", school = SCHOOL_FROST, stats = { STAT_INT },
        kind = "named", desc = "30% of the damage becomes frost, up to 45% with Intellect." },
    [6] = { key = "fire", name = "Fire", school = SCHOOL_FIRE, stats = { STAT_SPI },
        kind = "named", desc = "30% of the damage becomes fire, up to 45% with Spirit." },
    [7] = { key = "sacred", name = "Sacred", school = SCHOOL_HOLY, stats = { STAT_SPI },
        kind = "named", desc = "30% of the damage becomes holy, up to 45% with Spirit." },
    [8] = { key = "lightning", name = "Lightning", school = SCHOOL_NATURE, stats = { STAT_AGI },
        kind = "named", desc = "30% of the damage becomes nature, up to 45% with Agility." },
    [9] = { key = "blood", name = "Blood", school = nil, stats = { STAT_SPI }, kind = "named",
        desc = "Physical hits build a blood counter that bursts at 6." },
    [10] = { key = "poison", name = "Poison", school = nil, stats = { STAT_INT }, kind = "named",
        desc = "Physical hits build a poison counter that envenoms at 5." },
}
RUSTWRATH_ATTUNEMENTS = W.ATTUNEMENTS

-- Group keys are the movesets script's.
local ALL_MELEE = { "blades-1h", "blades-2h", "poles", "blunt-2h", "fists", "dagger", "axe-1h",
    "axe-2h", "mace-1h", "held-offhand" }
local BLADES = { "blades-1h", "blades-2h" }
local AXES = { "axe-1h", "axe-2h" }

local function set(...)
    local s = {}
    for _, list in ipairs({ ... }) do
        for _, g in ipairs(list) do s[g] = true end
    end
    return s
end

-- Skills. mv: motion value of the hit (1 = the weapon's roll). stance: multiplier on the stance
-- damage. area: { radius yards, arc degrees }. element: the skill's own damage on top of the hit:
-- share of the roll as `school`, optional burn (dot_ms) and slow (slow_pct is the stock aura's
-- own 60 %, W.SLOW_AURA; slow_ms how long it stays). buff (no hit window): duration, damage_pct,
-- stance_pct (extra stance damage on heavy hits), guard_pct (change to the guard's stamina cost,
-- -50 = half), poise_pct, holy_share of each hit, heal_pct of max health per swing.
-- Other keys: counter (counts as a counter hit), blood / poison (counter added per target hit).
-- er_art: the Elden Ring Ash of War the skill is, as its SwordArtsParam id (the Ash ids 14 and up
-- are one Ash each, from EquipParamGem; groups follow the Ash's Elden Ring weapon types). The
-- art's animations are TAE a<100 + swordArtsTypeNew>: docs/superpowers/specs/
-- 2026-12-10-ash-of-war-catalogue.md.
W.SKILLS = {
    [1] = { key = "leaping-strike", name = "Leaping Strike", kind = "common", er_art = 100,
        groups = set(ALL_MELEE), clip = "JumpHeavy", cd_ms = 8000, mv = 2.4, stance = 1.5,
        desc = "Leap onto the target with a heavy blow and break its stance." },
    [2] = { key = "whirlwind", name = "Whirlwind", kind = "common", er_art = 103,
        groups = set(BLADES, { "poles", "axe-2h", "blunt-2h" }), clip = "Heavy2Charge",
        cd_ms = 10000, mv = 1.2, stance = 1, area = { 5, 360 },
        desc = "Spin and strike everything within 5 yards. Press again for two more turns." },
    [3] = { key = "bulwark", name = "Bulwark", kind = "common", groups = set(ALL_MELEE),
        clip = "GuardCounter", cd_ms = 20000, mv = 0, stance = 1,
        buff = { ms = 6000, guard_pct = -50, poise_pct = 50 },
        desc = "Brace for 6 seconds: guarding costs half the stamina and poise is up 50%." },
    [4] = { key = "war-cry", name = "War Cry", kind = "common", er_art = 651,
        groups = set(ALL_MELEE),
        clip = "GuardCounter", cd_ms = 25000, mv = 0, stance = 1,
        buff = { ms = 10000, damage_pct = 15, stance_pct = 25 },
        desc = "For 10 seconds, deal 15% more damage; heavy hits break stance 25% harder." },
    [5] = { key = "lunge", name = "Lunge", kind = "common", er_art = 101,
        groups = set({ "blades-1h", "poles", "dagger" }), clip = "RollAttack", cd_ms = 8000,
        mv = 1.9, stance = 1, counter = true,
        desc = "A quick thrust that counts as a counter hit." },
    [6] = { key = "flame-slash", name = "Flame Slash", kind = "named", er_art = 117,
        groups = set(BLADES, AXES), clip = "Heavy1Charge", cd_ms = 12000, mv = 1, stance = 1,
        area = { 4, 90 },
        element = { school = SCHOOL_FIRE, share = 1.0, dot_ms = 6000 },
        desc = "Spray flame from the weapon: +100% of the roll as fire to a 4 yard cone and a 6 second burn. Press again to lunge through it with a cut." },
    [7] = { key = "frost-lunge", name = "Frost Lunge", kind = "named", er_art = 101,
        groups = set({ "poles", "blades-1h" }), clip = "RollAttack", cd_ms = 12000, mv = 1.1,
        stance = 1,
        element = { school = SCHOOL_FROST, share = 0.8, slow_pct = 60, slow_ms = 4000 },
        desc = "A freezing thrust: +80% frost and the target is slowed 60% for 4 seconds." },
    [8] = { key = "thunder-leap", name = "Thunder Leap", kind = "named", er_art = 100,
        groups = set(ALL_MELEE),
        clip = "JumpHeavy", cd_ms = 14000, mv = 1.3, stance = 1, area = { 6, 360 },
        element = { school = SCHOOL_NATURE, share = 0.9 },
        desc = "Land in a 6 yard ring of lightning: +90% nature." },
    [9] = { key = "bloodletting", name = "Bloodletting", kind = "named", er_art = 110,
        groups = set(BLADES, { "dagger", "fists" }, AXES), clip = "BackstepAttack",
        cd_ms = 10000, mv = 1.7, stance = 1, blood = 3,
        self_pct = 2,
        desc = "Cut yourself and slash with your blood: +3 blood counter on each target hit. Press again to keep cutting." },
    [10] = { key = "sacred-blade", name = "Sacred Blade", kind = "named", er_art = 201,
        groups = set(ALL_MELEE),
        clip = "GuardCounter", cd_ms = 30000, mv = 0.65, stance = 1,
        area = { 5, 120 }, element = { school = SCHOOL_HOLY, share = 1 },
        buff = { ms = 15000, holy_share = 0.20, heal_pct = 2 },
        desc = "A holy cut that sends a wave of light 11 yards ahead. For 15 seconds, +20% of each hit as holy and heal 2% max health per swing." },
    [11] = { key = "venom-sweep", name = "Venom Sweep", kind = "named", er_art = 103,
        groups = set({ "poles", "fists" }), clip = "Heavy2Charge", cd_ms = 12000, mv = 2,
        stance = 1, area = { 4, 360 }, poison = 3,
        desc = "Sweep within 4 yards, +3 poison counter on each target. Hold to keep sweeping, release to finish." },
    [12] = { key = "earthshaker", name = "Earthshaker", kind = "named", er_art = 212,
        groups = set({ "blunt-2h", "mace-1h", "axe-2h" }), clip = "JumpHeavy", cd_ms = 16000,
        mv = 2.2, stance = 2.0, area = { 8, 360 },
        desc = "Slam an 8 yard ring: stance damage doubled, so it breaks stance hard." },
    [13] = { key = "charging-rush", name = "Charging Rush", kind = "named", er_art = 113,
        groups = set({ "blades-1h", "axe-1h", "mace-1h", "dagger", "held-offhand" }),
        clip = "RunHeavy", cd_ms = 10000, mv = 1.5, stance = 1.75,
        desc = "Charge into the target with a heavy blow and +75% stance damage. Hold to keep charging, release to finish with a second blow." },
    -- Elden Ring Ashes of War, one each (er_art), from EquipParamGem.
    [14] = { key = "lions-claw", name = "Lion's Claw", kind = "common", er_art = 100,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "mace-1h" }), clip = "JumpHeavy",
        cd_ms = 10000, mv = 2.4, stance = 2.2,
        desc = "Flip forward and slam the target with a heavy blow that breaks stance." },
    [15] = { key = "impaling-thrust", name = "Impaling Thrust", kind = "common", er_art = 101,
        groups = set(BLADES, { "poles", "fists", "dagger" }), clip = "RollAttack", cd_ms = 7000,
        mv = 1.9, stance = 1.3, counter = true,
        desc = "A quick impaling thrust that counts as a counter hit." },
    [16] = { key = "piercing-fang", name = "Piercing Fang", kind = "common", er_art = 102,
        groups = set(BLADES, { "poles" }), clip = "RollAttack", cd_ms = 9000, mv = 2.1,
        stance = 1.4, counter = true,
        desc = "A charged, piercing thrust that counts as a counter hit." },
    [17] = { key = "spinning-slash", name = "Spinning Slash", kind = "common", er_art = 103,
        groups = set(BLADES, AXES, { "poles", "dagger" }), clip = "Heavy2Charge", cd_ms = 9000,
        mv = 1.1, stance = 1.2, area = { 4, 360 },
        desc = "Spin and slash everything within 4 yards. Press again for two more turns." },
    [18] = { key = "charge-forth", name = "Charge Forth", kind = "common", er_art = 105,
        groups = set({ "blades-2h", "poles" }), clip = "RunHeavy", cd_ms = 10000, mv = 2.85,
        stance = 1.8,
        desc = "Charge forward with the point leading and +80% stance damage. Tap for a short rush, hold for the full charge." },
    [19] = { key = "stamp-upward-cut", name = "Stamp (Upward Cut)", kind = "common", er_art = 106,
        groups = set(AXES, { "blades-2h", "blunt-2h", "mace-1h" }), clip = "Heavy1Charge",
        cd_ms = 10000, mv = 2.15, stance = 1.8, buff = { ms = 6000, poise_pct = 60 },
        desc = "Stamp into a stance and cut upward: +80% stance damage, poise up 60% for 6 seconds." },
    [20] = { key = "stamp-sweep", name = "Stamp (Sweep)", kind = "common", er_art = 107,
        groups = set(AXES, { "blades-2h", "blunt-2h", "mace-1h" }), clip = "Heavy2Charge",
        cd_ms = 11000, mv = 2.05, stance = 1.6, area = { 4, 180 },
        buff = { ms = 6000, poise_pct = 60 },
        desc = "Stamp into a stance and sweep everything in a 4 yard half circle, poise up 60% for 6 seconds." },
    [21] = { key = "blood-tax", name = "Blood Tax", kind = "named", er_art = 108,
        groups = set(BLADES, { "poles", "dagger" }), clip = "BackstepAttack", cd_ms = 10000,
        mv = 2.85, stance = 1.1, blood = 3,
        heal_pct = 8,
        desc = "A string of thrusts that tax the target's blood: +3 blood counter and up to 8% of your health back." },
    [22] = { key = "repeating-thrust", name = "Repeating Thrust", kind = "common", er_art = 109,
        groups = set(BLADES, { "poles", "dagger" }), clip = "BackstepAttack", cd_ms = 8000,
        mv = 3.3, stance = 1.1,
        desc = "A rapid string of thrusts." },
    [23] = { key = "wild-strikes", name = "Wild Strikes", kind = "common", er_art = 110,
        groups = set(BLADES, AXES, { "blunt-2h", "mace-1h" }), clip = "BackstepAttack",
        cd_ms = 9000, mv = 2, stance = 1.4, area = { 3, 120 },
        desc = "Wild swings that strike everything in a 3 yard arc in front. Hold to keep swinging, release to finish." },
    [24] = { key = "spinning-strikes", name = "Spinning Strikes", kind = "common", er_art = 111,
        groups = set({ "poles" }), clip = "Heavy2Charge", cd_ms = 10000, mv = 2, stance = 1.2,
        area = { 4, 360 },
        desc = "Spin the polearm and strike everything within 4 yards. Hold to keep spinning, release to finish." },
    [25] = { key = "double-slash", name = "Double Slash", kind = "common", er_art = 112,
        groups = set(BLADES, { "poles", "dagger" }), clip = "BackstepAttack", cd_ms = 7000,
        mv = 1.95, stance = 1.1, area = { 3, 120 },
        desc = "Two quick slashes across a 3 yard arc in front. Press again for three more, and again for a finisher." },
    [26] = { key = "prelates-charge", name = "Prelate's Charge", kind = "named", er_art = 113,
        groups = set({ "blunt-2h", "axe-2h" }), clip = "RunHeavy", cd_ms = 16000, mv = 1.4,
        stance = 2.2, area = { 4, 90 },
        element = { school = SCHOOL_FIRE, dot_ms = 5000, share = 0.7 },
        desc = "Charge with the weapon scraping flame: +70% fire to a 4 yard cone, a 5 second burn and heavy stance damage. Hold to keep charging, release to slam." },
    [27] = { key = "unsheathe", name = "Unsheathe", kind = "common", er_art = 114,
        groups = set({ "blades-1h" }), clip = "BackstepAttack", cd_ms = 8000, mv = 1.9,
        stance = 1.5, stance_art = true, heavy_mv = 2.45,
        desc = "Draw and cut in one quick, heavy slash with +50% stance damage." },
    [28] = { key = "square-off", name = "Square Off", kind = "common", er_art = 115,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "mace-1h" }), clip = "Heavy1Charge", cd_ms = 9000, mv = 2, stance = 1.8,
        stance_art = true, heavy_mv = 2.4, buff = { ms = 6000, poise_pct = 40 },
        desc = "Square off and cut upward: +80% stance damage, poise up 40% for 6 seconds." },
    [29] = { key = "giant-hunt", name = "Giant Hunt", kind = "common", er_art = 116,
        groups = set({ "blades-2h", "poles" }), clip = "RollAttack", cd_ms = 12000, mv = 2.2,
        stance = 2,
        desc = "Skewer the target and heave it up with double stance damage." },
    [30] = { key = "lorettas-slash", name = "Loretta's Slash", kind = "named", er_art = 118,
        groups = set({ "poles" }), clip = "JumpHeavy", cd_ms = 14000, mv = 1.2, stance = 1.5,
        area = { 5, 120 }, element = { school = SCHOOL_ARCANE, share = 0.9 },
        desc = "Leap and cut a glintstone arc: +90% arcane to a 5 yard arc in front." },
    [31] = { key = "poison-moth-flight", name = "Poison Moth Flight", kind = "named", er_art = 119,
        groups = set({ "blades-1h", "dagger" }), clip = "BackstepAttack", cd_ms = 10000, mv = 1.2,
        stance = 1.1, area = { 3, 90 }, poison = 4,
        desc = "Spring up and slash through a poison mist: +4 poison counter in a 3 yard cone." },
    [32] = { key = "spinning-weapon", name = "Spinning Weapon", kind = "common", er_art = 120,
        groups = set(BLADES, { "poles", "dagger", "axe-1h", "mace-1h" }), clip = "Heavy2Charge",
        cd_ms = 10000, mv = 4, stance = 1.2, area = { 3, 90 },
        desc = "Whirl the weapon in front for a string of hits in a 3 yard cone." },
    [33] = { key = "storm-assault", name = "Storm Assault", kind = "common", er_art = 122,
        groups = set({ "blades-2h", "poles" }), clip = "JumpHeavy", cd_ms = 12000, mv = 2.9,
        stance = 1.6, area = { 5, 360 },
        desc = "Leap up on a gust and crash down in a 5 yard ring." },
    [34] = { key = "stormcaller", name = "Stormcaller", kind = "common", er_art = 123,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "mace-1h" }), clip = "Heavy2Charge",
        cd_ms = 12000, mv = 2.85, stance = 1.4, area = { 5, 360 },
        desc = "Spin up a whirlwind that strikes everything within 5 yards three times. Press again to go on." },
    [35] = { key = "sword-dance", name = "Sword Dance", kind = "common", er_art = 124,
        groups = set(BLADES, AXES, { "poles", "dagger" }), clip = "RunHeavy", cd_ms = 9000,
        mv = 2.4, stance = 1.2,
        desc = "Dash in with a flurry of slashes. Press again for a last one." },
    [36] = { key = "glintblade-phalanx", name = "Glintblade Phalanx", kind = "named", er_art = 200,
        groups = set(BLADES, { "poles", "dagger" }), clip = "Heavy1Charge", cd_ms = 14000, mv = 1.1,
        stance = 1, area = { 25, 60 }, element = { school = SCHOOL_ARCANE, share = 0.8 },
        desc = "Raise glintblades that fly at foes up to 25 yards ahead: +80% arcane. Press again to cut." },
    [37] = { key = "ice-spear", name = "Ice Spear", kind = "named", er_art = 202,
        groups = set({ "poles" }), clip = "RollAttack", cd_ms = 14000, mv = 1.3, stance = 1.2,
        area = { 13, 30 },
        element = { school = SCHOOL_FROST, share = 0.8, slow_ms = 4000, slow_pct = 60 },
        desc = "Thrust, then loose a spear of ice: +80% frost in a 13 yard line, targets slowed 60% for 4 seconds." },
    [38] = { key = "glintstone-pebble", name = "Glintstone Pebble", kind = "named", er_art = 203,
        groups = set(BLADES, { "poles", "dagger" }), clip = "Heavy1Charge", cd_ms = 8000, mv = 0.9,
        stance = 1, area = { 15, 15 }, element = { school = SCHOOL_ARCANE, share = 1 },
        desc = "Loose a glintstone pebble: +100% arcane down a 15 yard line. Press again to lunge after it." },
    [39] = { key = "bloody-slash", name = "Bloody Slash", kind = "named", er_art = 204,
        groups = set(BLADES, { "poles", "dagger" }), clip = "Heavy1Charge", cd_ms = 14000, mv = 3.2,
        stance = 1.3, area = { 5, 90 }, blood = 4,
        self_pct = 5,
        desc = "Cut yourself for a wide slash of blood: +4 blood counter in a 5 yard cone." },
    [40] = { key = "lifesteal-fist", name = "Lifesteal Fist", kind = "named", er_art = 205,
        groups = set({ "fists" }), clip = "Heavy1Charge", cd_ms = 16000, mv = 1.6, stance = 1.8,
        heal_pct = 8,
        desc = "A heavy straight punch that takes 8% of your health back from the target." },
    [41] = { key = "eruption", name = "Eruption", kind = "named", er_art = 207,
        groups = set({ "blades-2h", "blunt-2h", "axe-2h" }), clip = "JumpHeavy", cd_ms = 16000,
        mv = 1.95, stance = 1.8, area = { 6, 90 },
        element = { school = SCHOOL_FIRE, dot_ms = 6000, share = 1 },
        desc = "Slam the ground twice; lava erupts in a 6 yard cone: +100% fire and a 6 second burn." },
    [42] = { key = "prayerful-strike", name = "Prayerful Strike", kind = "named", er_art = 208,
        groups = set(AXES, { "blunt-2h", "mace-1h" }), clip = "Heavy1Charge", cd_ms = 14000,
        mv = 1.5, stance = 1.8, element = { school = SCHOOL_HOLY, share = 0.6 },
        heal_pct = 10,
        desc = "A two-handed prayerful smash with +60% holy that heals you for 10% of your health." },
    [43] = { key = "gravitas", name = "Gravitas", kind = "named", er_art = 209,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "dagger", "mace-1h" }),
        clip = "JumpHeavy", cd_ms = 16000, mv = 1, stance = 1.4, area = { 6, 360 },
        element = { school = SCHOOL_ARCANE, share = 0.8 },
        desc = "Plunge the weapon into the ground: +80% arcane gravity drags everything within 7 yards towards you." },
    [44] = { key = "storm-blade", name = "Storm Blade", kind = "common", er_art = 210,
        groups = set(BLADES, { "dagger" }), clip = "BackstepAttack", cd_ms = 9000, mv = 1.5,
        stance = 1.3, area = { 17, 30 },
        desc = "Cut and send a blade of wind down a 17 yard line. Press again to send another." },
    [45] = { key = "golden-land", name = "Golden Land", kind = "named", er_art = 213,
        groups = set({ "blades-2h", "poles", "blunt-2h", "axe-2h" }), clip = "Heavy1Charge",
        cd_ms = 16000, mv = 0.9, stance = 1.6, area = { 8, 45 },
        element = { school = SCHOOL_HOLY, share = 0.9 },
        desc = "Slam twice and drive a golden wave along the ground: +90% holy in an 8 yard line. Press again to follow with a sweep." },
    [46] = { key = "flaming-strike", name = "Flaming Strike", kind = "named", er_art = 214,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "Heavy2Charge", cd_ms = 12000, mv = 1, stance = 1.2, area = { 4, 120 },
        element = { school = SCHOOL_FIRE, dot_ms = 6000, share = 0.9 },
        desc = "Spray flame from the weapon: +90% fire to a 4 yard arc and a 6 second burn. Press again to lunge through it with a cut." },
    [47] = { key = "thunderbolt", name = "Thunderbolt", kind = "named", er_art = 216,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "Heavy1Charge", cd_ms = 12000, mv = 0.8, stance = 1,
        element = { school = SCHOOL_NATURE, share = 1.2 },
        desc = "Call a lightning bolt down on the target: +120% nature. Press again to call another." },
    [48] = { key = "lightning-slash", name = "Lightning Slash", kind = "named", er_art = 217,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "dagger", "mace-1h" }),
        clip = "JumpHeavy", cd_ms = 14000, mv = 1.7, stance = 1.4, area = { 4, 90 },
        element = { school = SCHOOL_NATURE, share = 0.9 },
        desc = "Leap and slash down; lightning follows the blade: +90% nature to a 4 yard cone." },
    [49] = { key = "carian-grandeur", name = "Carian Grandeur", kind = "named", er_art = 218,
        groups = set(BLADES, { "poles", "dagger" }), clip = "Heavy1Charge", cd_ms = 18000, mv = 1.9,
        stance = 2, area = { 8, 60 }, element = { school = SCHOOL_ARCANE, share = 1.1 },
        desc = "Raise a colossal glintstone blade: +110% arcane to an 8 yard cone and double stance damage. Tap for a quick swing, hold through two stages for the greatest." },
    [50] = { key = "carian-greatsword", name = "Carian Greatsword", kind = "named", er_art = 219,
        groups = set(BLADES, { "poles", "dagger" }), clip = "Heavy2Charge", cd_ms = 14000, mv = 1.8,
        stance = 1.4, area = { 5, 180 }, element = { school = SCHOOL_ARCANE, share = 0.9 },
        desc = "Sweep a glintstone greatblade: +90% arcane to a 5 yard half-circle. Tap for a quick sweep, hold for the full one." },
    [51] = { key = "vacuum-slice", name = "Vacuum Slice", kind = "common", er_art = 220,
        groups = set(BLADES, AXES, { "poles", "dagger" }), clip = "Heavy1Charge", cd_ms = 10000,
        mv = 2, stance = 1.3, area = { 11, 30 },
        desc = "Cut the air itself: a slash that reaches down an 11 yard line, on top of the swing." },
    [52] = { key = "black-flame-tornado", name = "Black Flame Tornado", kind = "named", er_art = 221,
        groups = set({ "poles" }), clip = "Heavy2Charge", cd_ms = 18000, mv = 0.5, stance = 1.3,
        area = { 5, 360 }, element = { school = SCHOOL_FIRE, dot_ms = 8000, share = 0.9 },
        desc = "Whirl up a black flame tornado that bursts within 5 yards: +90% fire and an 8 second burn. Tap to burst it early, hold for the full one." },
    [53] = { key = "sacred-ring-of-light", name = "Sacred Ring of Light", kind = "named", er_art = 222,
        groups = set({ "poles" }), clip = "BackstepAttack", cd_ms = 12000, mv = 0.65, stance = 1,
        area = { 15, 30 }, element = { school = SCHOOL_HOLY, share = 1 },
        desc = "Cut and hurl a sacred ring of light: +100% holy down a 15 yard line. Press again to hurl another." },
    [54] = { key = "blood-blade", name = "Blood Blade", kind = "named", er_art = 224,
        groups = set({ "blades-1h", "poles", "dagger" }), clip = "BackstepAttack", cd_ms = 10000,
        mv = 1.15, stance = 1, area = { 11, 30 }, blood = 3,
        self_pct = 2,
        desc = "Cut yourself and fling a blade of blood: an 11 yard line, +3 blood counter on each target. Press again to fling another." },
    [55] = { key = "phantom-slash", name = "Phantom Slash", kind = "named", er_art = 225,
        groups = set({ "poles" }), clip = "Heavy2Charge", cd_ms = 14000, mv = 2.6, stance = 1.6,
        area = { 6, 120 },
        desc = "A phantom warrior sweeps beside you in a 6 yard arc. Press again to sweep together once more." },
    [56] = { key = "spectral-lance", name = "Spectral Lance", kind = "named", er_art = 226,
        groups = set({ "poles" }), clip = "RollAttack", cd_ms = 14000, mv = 0.9, stance = 1.2,
        area = { 30, 20 }, element = { school = SCHOOL_HOLY, share = 1 },
        desc = "Hurl a spectral lance: +100% holy down a 30 yard line." },
    [57] = { key = "chilling-mist", name = "Chilling Mist", kind = "named", er_art = 227,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "dagger", "mace-1h" }),
        clip = "Heavy1Charge", cd_ms = 12000, mv = 0.95, stance = 1, area = { 5, 60 },
        element = { school = SCHOOL_FROST, share = 0.8, slow_ms = 4000, slow_pct = 60 },
        desc = "Slash through a chilling mist: +80% frost to a 5 yard cone, targets slowed 60% for 4 seconds." },
    [58] = { key = "poisonous-mist", name = "Poisonous Mist", kind = "named", er_art = 228,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "dagger", "mace-1h" }),
        clip = "Heavy1Charge", cd_ms = 12000, mv = 1.7, stance = 1, area = { 5, 60 }, poison = 4,
        desc = "Slash through a poisonous mist: +4 poison counter in a 5 yard cone." },
    [59] = { key = "parry", name = "Parry", kind = "common", er_art = 302,
        groups = set({ "blades-1h", "fists", "dagger" }), clip = "Parry", cd_ms = 6000,
        mv = 0, stance = 1.5, parry = true, cost_scale = 0,
        desc = "Parry the next blow at no mana cost; the riposte after it deals +50% stance damage." },
    [60] = { key = "hoarfrost-stomp", name = "Hoarfrost Stomp", kind = "named", er_art = 501,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "JumpHeavy", cd_ms = 14000, mv = 0.8, stance = 1.4, area = { 10, 60 },
        element = { school = SCHOOL_FROST, share = 1, slow_ms = 4000, slow_pct = 60 },
        desc = "Stomp out a wave of frost: +100% frost to a 10 yard cone, targets slowed 60% for 4 seconds." },
    [61] = { key = "storm-stomp", name = "Storm Stomp", kind = "common", er_art = 502,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "JumpHeavy", cd_ms = 10000, mv = 0.9, stance = 1.8, area = { 4, 360 },
        desc = "Stomp up a storm that staggers everything within 4 yards." },
    [62] = { key = "kick", name = "Kick", kind = "common", er_art = 503,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "RollAttack", cd_ms = 6000, mv = 1, stance = 2, counter = true,
        desc = "A quick kick that breaks stance at double rate and counts as a counter hit." },
    [63] = { key = "lightning-ram", name = "Lightning Ram", kind = "named", er_art = 504,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "RunHeavy", cd_ms = 14000, mv = 1.1, stance = 1.8, area = { 3, 90 },
        element = { school = SCHOOL_NATURE, share = 0.8 },
        desc = "Ram forward wreathed in lightning: +80% nature to a 3 yard cone. Press again to roll on." },
    [64] = { key = "flame-of-the-redmanes", name = "Flame of the Redmanes", kind = "named", er_art = 505,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "Heavy1Charge", cd_ms = 14000, mv = 0.8, stance = 1, area = { 6, 60 },
        element = { school = SCHOOL_FIRE, dot_ms = 6000, share = 1 },
        desc = "Breathe a gout of flame: +100% fire to a 6 yard cone and a 6 second burn." },
    [65] = { key = "ground-slam", name = "Ground Slam", kind = "common", er_art = 506,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "JumpHeavy", cd_ms = 14000, mv = 2.6, stance = 2.2, area = { 5, 360 },
        desc = "Leap and crash down, crushing everything within 5 yards." },
    [66] = { key = "golden-slam", name = "Golden Slam", kind = "named", er_art = 507,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "JumpHeavy", cd_ms = 15000, mv = 2, stance = 1.8, area = { 6, 60 },
        element = { school = SCHOOL_HOLY, share = 0.8 },
        desc = "Leap and crash down in a burst of golden light: +80% holy to a 6 yard cone." },
    [67] = { key = "waves-of-darkness", name = "Waves of Darkness", kind = "named", er_art = 508,
        groups = set({ "blades-2h", "poles", "blunt-2h", "axe-2h" }), clip = "JumpHeavy",
        cd_ms = 16000, mv = 1.6, stance = 1.4, area = { 6, 360 },
        element = { school = SCHOOL_ARCANE, share = 1 },
        desc = "Slam out waves of darkness: +100% arcane in a 6 yard ring." },
    [68] = { key = "hoarah-louxs-earthshaker", name = "Hoarah Loux's Earthshaker", kind = "named", er_art = 509,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "JumpHeavy", cd_ms = 18000, mv = 2.2, stance = 2.5, area = { 7, 360 },
        desc = "Hoarah Loux's ground-shaking slam: a 7 yard ring at the highest stance damage. Press again to shake it once more." },
    [69] = { key = "determination", name = "Determination", kind = "common", er_art = 600,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "GuardCounter", cd_ms = 20000, mv = 0, stance = 1,
        buff = { damage_pct = 20, ms = 6000, stance_pct = 20 },
        desc = "Steel yourself: for 6 seconds deal 20% more damage and heavy hits break stance 20% harder." },
    [70] = { key = "royal-knights-resolve", name = "Royal Knight's Resolve", kind = "named", er_art = 601,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "GuardCounter", cd_ms = 25000, mv = 0, stance = 1,
        buff = { damage_pct = 20, ms = 6000, stance_pct = 40 },
        desc = "A knight's resolve: for 6 seconds deal 20% more damage and heavy hits break stance 40% harder." },
    [71] = { key = "assassins-gambit", name = "Assassin's Gambit", kind = "named", er_art = 602,
        groups = set({ "blades-1h", "poles", "dagger" }), clip = "GuardCounter", cd_ms = 25000,
        mv = 0, stance = 1, buff = { damage_pct = 20, ms = 8000, stance_pct = 25 },
        desc = "Prepare an ambush: for 8 seconds deal 20% more damage and break stance 25% harder." },
    [72] = { key = "golden-vow", name = "Golden Vow", kind = "named", er_art = 603,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "GuardCounter", cd_ms = 30000, mv = 0, stance = 1,
        buff = { damage_pct = 15, holy_share = 0.1, ms = 20000, poise_pct = 30 },
        desc = "Swear the golden vow: for 20 seconds deal 15% more damage, +10% of each hit as holy, poise up 30%." },
    [73] = { key = "sacred-order", name = "Sacred Order", kind = "named", er_art = 604,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "GuardCounter", cd_ms = 30000, mv = 0, stance = 1,
        buff = { damage_pct = 10, holy_share = 0.25, ms = 15000 },
        desc = "Bless the weapon: for 15 seconds deal 10% more damage and +25% of each hit as holy." },
    [74] = { key = "shared-order", name = "Shared Order", kind = "named", er_art = 605,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "GuardCounter", cd_ms = 30000, mv = 0, stance = 1,
        buff = { holy_share = 0.2, ms = 15000 },
        desc = "Bless the weapon: for 15 seconds +20% of each hit as holy." },
    [75] = { key = "seppuku", name = "Seppuku", kind = "named", er_art = 606,
        groups = set(BLADES, { "poles" }), clip = "GuardCounter", cd_ms = 30000, mv = 0, stance = 1,
        buff = { damage_pct = 20, ms = 20000, stance_pct = 20 },
        self_pct = 10,
        desc = "Cut yourself for 10% of your health to coat the blade: for 20 seconds deal 20% more damage and break stance 20% harder." },
    [76] = { key = "cragblade", name = "Cragblade", kind = "common", er_art = 607,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "GuardCounter", cd_ms = 30000, mv = 1.8, stance = 1,
        buff = { damage_pct = 10, ms = 20000, stance_pct = 40 },
        desc = "Strike the ground twice and coat the weapon in rock: for 20 seconds deal 10% more damage and heavy hits break stance 40% harder." },
    [77] = { key = "barbaric-roar", name = "Barbaric Roar", kind = "common", er_art = 650,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "mace-1h" }),
        clip = "GuardCounter", cd_ms = 25000, mv = 0, stance = 1,
        buff = { damage_pct = 15, ms = 15000, stance_pct = 20 },
        desc = "Roar: for 15 seconds deal 15% more damage and heavy hits break stance 20% harder." },
    [78] = { key = "beasts-roar", name = "Beast's Roar", kind = "common", er_art = 652,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "Heavy1Charge", cd_ms = 12000, mv = 1.9, stance = 1.5, area = { 16, 30 },
        desc = "Roar out a beastly shockwave that flies 16 yards ahead." },
    [79] = { key = "trolls-roar", name = "Troll's Roar", kind = "common", er_art = 653,
        groups = set({ "blades-2h", "blunt-2h", "axe-2h" }), clip = "Heavy2Charge", cd_ms = 12000,
        mv = 1.95, stance = 1.6, area = { 5, 360 },
        desc = "A troll's roar that batters everything within 5 yards. Press again to bring the weapon down." },
    [80] = { key = "braggarts-roar", name = "Braggart's Roar", kind = "common", er_art = 654,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "mace-1h" }),
        clip = "GuardCounter", cd_ms = 30000, mv = 0, stance = 1,
        buff = { damage_pct = 20, ms = 15000, stance_pct = 30 },
        desc = "Bellow: for 15 seconds deal 20% more damage and heavy hits break stance 30% harder." },
    [81] = { key = "endure", name = "Endure", kind = "common", er_art = 700,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "GuardCounter", cd_ms = 20000, mv = 0, stance = 1,
        buff = { guard_pct = -30, ms = 8000, poise_pct = 100 },
        desc = "Brace for 8 seconds: poise doubled and guarding costs 30% less stamina." },
    [82] = { key = "quickstep", name = "Quickstep", kind = "common", er_art = 800,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "GuardCounter", cd_ms = 10000, mv = 0, stance = 1,
        buff = { guard_pct = -30, ms = 6000, poise_pct = 40 },
        desc = "A quick step that slips through blows, in the way you move. For 6 seconds after it poise is up 40% and guarding costs 30% less stamina." },
    [83] = { key = "bloodhounds-step", name = "Bloodhound's Step", kind = "named", er_art = 801,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "GuardCounter", cd_ms = 10000, mv = 0, stance = 1,
        buff = { guard_pct = -40, ms = 6000, poise_pct = 50 },
        desc = "The hound's long step that slips through blows, in the way you move. For 6 seconds after it poise is up 50% and guarding costs 40% less stamina." },
    [84] = { key = "raptor-of-the-mists", name = "Raptor of the Mists", kind = "named", er_art = 802,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "JumpHeavy", cd_ms = 10000, mv = 2, stance = 1.5, counter = true,
        desc = "Rise like a raptor and strike down: a counter hit with +50% stance damage." },
    [85] = { key = "white-shadows-lure", name = "White Shadow's Lure", kind = "named", er_art = 850,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "GuardCounter", cd_ms = 20000, mv = 0, stance = 1,
        buff = { guard_pct = -40, ms = 8000, poise_pct = 40 },
        desc = "Whistle to draw foes in: for 8 seconds poise up 40% and guarding costs 40% less stamina." },
    [86] = { key = "dryleaf-whirlwind", name = "Dryleaf Whirlwind", kind = "named", er_art = 2000,
        groups = set({ "fists" }), clip = "Heavy2Charge", cd_ms = 10000, mv = 3.5, stance = 1.4,
        area = { 4, 360 },
        desc = "Spinning dryleaf kicks that strike everything within 4 yards." },
    [87] = { key = "aspects-of-the-crucible-wings", name = "Aspects of the Crucible: Wings", kind = "named", er_art = 2001,
        groups = set(BLADES, { "poles", "dagger" }), clip = "JumpHeavy", cd_ms = 12000, mv = 2.3,
        stance = 1.6, area = { 3, 360 },
        desc = "Sprout crucible wings, leap and dive onto the target and anything within 3 yards." },
    [88] = { key = "spinning-gravity-thrust", name = "Spinning Gravity Thrust", kind = "named", er_art = 4000,
        groups = set({ "blades-2h" }), clip = "RunHeavy", cd_ms = 14000, mv = 1.45, stance = 1.6,
        area = { 6, 30 }, element = { school = SCHOOL_ARCANE, share = 0.7 },
        desc = "A spinning gravity-charged thrust: +70% arcane down a 6 yard line. Press again to go on." },
    [89] = { key = "palm-blast", name = "Palm Blast", kind = "named", er_art = 4010,
        groups = set({ "fists" }), clip = "Heavy1Charge", cd_ms = 10000, mv = 4.2, stance = 2,
        counter = true,
        desc = "A palm strike with double stance damage that counts as a counter hit. Tap for a quick strike, hold for a crushing one." },
    [90] = { key = "raging-beast", name = "Raging Beast", kind = "named", er_art = 4060,
        groups = set({ "fists" }), clip = "BackstepAttack", cd_ms = 12000, mv = 1.5, stance = 1.3,
        blood = 2,
        desc = "A beastly lunge in the way you move: +2 blood counter. Press again to keep clawing." },
    [91] = { key = "savage-claws", name = "Savage Claws", kind = "named", er_art = 4070,
        groups = set({ "fists" }), clip = "Heavy2Charge", cd_ms = 12000, mv = 4.4, stance = 1.2,
        area = { 4, 360 }, blood = 2,
        desc = "Spinning claw swipes within 4 yards, +2 blood counter on each target." },
    [92] = { key = "blind-spot", name = "Blind Spot", kind = "named", er_art = 4090,
        groups = set({ "dagger" }), clip = "RollAttack", cd_ms = 7000, mv = 1.5, stance = 1.2,
        counter = true,
        desc = "Slip to the target's blind spot and stab: a counter hit." },
    [93] = { key = "swift-slash", name = "Swift Slash", kind = "named", er_art = 4100,
        groups = set({ "dagger" }), clip = "BackstepAttack", cd_ms = 6000, mv = 2.6, stance = 1,
        counter = true,
        desc = "A dashing slash that counts as a counter hit. Tap for a short dash, hold for the long one." },
    [94] = { key = "overhead-stance", name = "Overhead Stance", kind = "named", er_art = 4110,
        groups = set({ "blades-2h" }), clip = "Heavy1Charge", cd_ms = 14000, mv = 1.8, stance = 2.2,
        stance_art = true, heavy_mv = 2.9, buff = { ms = 6000, poise_pct = 80 },
        desc = "Raise the blade overhead and bring it down: +120% stance damage, poise up 80% for 6 seconds." },
    [95] = { key = "wing-stance", name = "Wing Stance", kind = "named", er_art = 4120,
        groups = set({ "blades-1h" }), clip = "JumpHeavy", cd_ms = 12000, mv = 2.55, stance = 1.6,
        stance_art = true, heavy_mv = 2.5, area = { 4, 120 }, buff = { ms = 6000, poise_pct = 40 },
        desc = "Spread the blade like a wing and leap in, cutting a 4 yard arc: +60% stance damage, poise up 40% for 6 seconds." },
    [96] = { key = "blinkbolt", name = "Blinkbolt", kind = "named", er_art = 4130,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "RunHeavy", cd_ms = 12000, mv = 1.1, stance = 1.3,
        element = { school = SCHOOL_NATURE, share = 0.7 },
        desc = "Flash forward as a bolt of lightning and strike: +70% nature." },
    [97] = { key = "flame-skewer", name = "Flame Skewer", kind = "named", er_art = 4140,
        groups = set(BLADES, { "poles" }), clip = "RollAttack", cd_ms = 12000, mv = 1.1,
        stance = 1.2, element = { school = SCHOOL_FIRE, dot_ms = 5000, share = 0.8 },
        desc = "Skewer the target on a burning blade: +80% fire and a 5 second burn. Press again to burst it." },
    [98] = { key = "savage-lions-claw", name = "Savage Lion's Claw", kind = "named", er_art = 4150,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "mace-1h" }), clip = "JumpHeavy",
        cd_ms = 14000, mv = 2, stance = 2.4,
        desc = "A savage flipping slam that shatters stance. Press again for two more." },
    [99] = { key = "divine-beast-frost-stomp", name = "Divine Beast Frost Stomp", kind = "named", er_art = 4160,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "JumpHeavy", cd_ms = 16000, mv = 0.9, stance = 1.6, area = { 15, 70 },
        element = { school = SCHOOL_FROST, share = 1, slow_ms = 5000, slow_pct = 60 },
        desc = "Stomp divine frost out in a 15 yard fan: +100% frost, targets slowed 60% for 5 seconds. Tap for a quick stomp, hold for the full one." },
    [100] = { key = "flame-spear", name = "Flame Spear", kind = "named", er_art = 4170,
        groups = set(BLADES, { "poles", "dagger" }), clip = "RollAttack", cd_ms = 14000, mv = 0.7,
        stance = 1.2, area = { 24, 20 },
        element = { school = SCHOOL_FIRE, dot_ms = 5000, share = 1 },
        desc = "Thrust, then hurl a spear of flame: +100% fire down a 24 yard line and a 5 second burn. Tap for a quick one, hold for the full one." },
    [101] = { key = "carian-sovereignty", name = "Carian Sovereignty", kind = "named", er_art = 4180,
        groups = set(BLADES, { "poles", "dagger" }), clip = "Heavy1Charge", cd_ms = 18000, mv = 2.2,
        stance = 2, area = { 13, 60 }, element = { school = SCHOOL_ARCANE, share = 1 },
        desc = "A sovereign glintstone slash: +100% arcane to a 13 yard cone and double stance damage. Tap for a quick slash, hold for the full one. Press again to follow it." },
    [102] = { key = "shriek-of-sorrow", name = "Shriek of Sorrow", kind = "named", er_art = 4190,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "Heavy1Charge", cd_ms = 14000, mv = 0.9, stance = 1.3, area = { 6, 90 },
        element = { school = SCHOOL_ARCANE, share = 0.9 },
        desc = "Let out a shriek of sorrow: +90% arcane to a 6 yard cone." },
    [103] = { key = "ghostflame-call", name = "Ghostflame Call", kind = "named", er_art = 4220,
        groups = set(BLADES, { "poles" }), clip = "Heavy2Charge", cd_ms = 16000, mv = 0.9,
        stance = 1.2, area = { 5, 360 },
        element = { school = SCHOOL_FROST, share = 0.8, slow_ms = 4000, slow_pct = 60 },
        desc = "Call up ghostflame: +80% frost within 5 yards, targets slowed 60% for 4 seconds." },
    [104] = { key = "the-poison-flower-blooms-twice", name = "The Poison Flower Blooms Twice", kind = "named", er_art = 5050,
        groups = set(BLADES, AXES, { "poles", "blunt-2h", "fists", "dagger", "mace-1h" }),
        clip = "RollAttack", cd_ms = 10000, mv = 1.3, stance = 1.2, counter = true, poison = 4,
        desc = "Two darting stabs that bloom with poison: +4 poison counter, a counter hit." },
}

-- Looping Ashes (Wild Strikes, Spinning Strikes, and the skills that play them): held, the press
-- runs into its hold loop (Skill<art>Hold, which strikes), again and again while the key is down,
-- and a release ends in the finisher (Skill<art>Follow). The client sends each loop and the
-- finisher as a SKILL_FOLLOW: up to `follows` of them (mana runs out first for most), each costing `cost` of a press's mana and
-- dealing `mv` of the skill's motion value.
W.LOOPS = {
    [11] = { follows = 10, cost = 0.35, mv = 0.6 },   -- Venom Sweep
    [23] = { follows = 10, cost = 0.35, mv = 0.6 },   -- Wild Strikes
    [24] = { follows = 10, cost = 0.35, mv = 0.6 },   -- Spinning Strikes
    [13] = { follows = 8, cost = 0.25, mv = 0.6 },    -- Charging Rush
    [26] = { follows = 8, cost = 0.25, mv = 0.6 },    -- Prelate's Charge
}
for id, l in pairs(W.LOOPS) do
    local s = W.SKILLS[id]
    s.follows, s.follow_cost, s.follow_mv = l.follows, l.cost, (s.mv or 0) * l.mv
end

-- The Elden Ring Ash of War each skill plays (SwordArtsParam id; design
-- docs/superpowers/specs/2026-12-10-ash-of-war-animations-design.md). A kit built by
-- scripts/import-kits.ps1 after scripts/er-skill-arts.py carries it as the action `Skill<art>`;
-- the client plays that when its kit has it and the skill's `clip` otherwise. The pose skills
-- (Bulwark, War Cry, Sacred Blade) keep their brace. Picks are by look, tune freely (live).
W.SKILL_ARTS = {
    [1] = 100,  -- Leaping Strike: Lion's Claw, the forward flip and slam
    [2] = 103,  -- Whirlwind: Spinning Slash
    [5] = 101,  -- Lunge: Impaling Thrust
    [6] = 214,  -- Flame Slash: Flaming Strike
    [7] = 101,  -- Frost Lunge: Impaling Thrust
    [8] = 100,  -- Thunder Leap: Lion's Claw (Lightning Slash, 217, is a slash, not a leap)
    [9] = 224,  -- Bloodletting: Blood Blade
    [11] = 111, -- Venom Sweep: Spinning Strikes
    [12] = 212, -- Earthshaker: its own Ash (Ground Slam, 506, hits through bullets only)
    [13] = 113, -- Charging Rush: Prelate's Charge
    -- Ashes whose own clip has no hit and whose damage the server cannot land itself (a parry, a
    -- step, Ashes with no clip in the game's packs): the closest Ash that has one. The bullet Ashes
    -- play their own clip; W.MISSILES lands them.
    [84] = 122, -- Raptor of the Mists: Storm Assault, the leap and plunge
}

-- What each Ash's press costs in Elden Ring (FP). The usual 14 is one W.skill_cost; a free one
-- (Kick) still costs W.FP_LEAST of it: with no cooldowns only mana keeps it from being free damage.
W.FP_USUAL, W.FP_LEAST = 14, 0.3
W.FP = {
    [1] = 20, [2] = 6, [4] = 16, [5] = 9, [6] = 4, [7] = 12, [8] = 20, [9] = 3, [10] = 19, [11] = 10,
    [12] = 10, [13] = 7, [14] = 20, [15] = 9, [16] = 16, [17] = 6, [18] = 16, [19] = 13, [20] = 13, [21] = 14,
    [22] = 7, [23] = 10, [24] = 10, [25] = 6, [26] = 7, [27] = 10, [28] = 6, [29] = 16, [30] = 14, [31] = 7,
    [32] = 12, [33] = 22, [34] = 9, [35] = 6, [36] = 10, [37] = 15, [38] = 8, [39] = 6, [40] = 14, [41] = 14,
    [42] = 20, [43] = 13, [44] = 10, [45] = 16, [46] = 4, [47] = 10, [48] = 10, [49] = 26, [50] = 16, [51] = 14,
    [52] = 30, [53] = 9, [54] = 3, [55] = 8, [56] = 9, [57] = 14, [58] = 14, [60] = 10, [61] = 6, [62] = 0,
    [63] = 5, [64] = 14, [65] = 14, [66] = 22, [67] = 16, [68] = 16, [69] = 10, [70] = 15, [71] = 5, [72] = 40,
    [73] = 18, [74] = 20, [75] = 4, [76] = 16, [77] = 16, [78] = 10, [79] = 22, [80] = 16, [81] = 9, [82] = 3,
    [83] = 5, [84] = 12, [85] = 15, [86] = 9, [87] = 22, [88] = 26, [89] = 14, [90] = 7, [91] = 13, [92] = 9,
    [93] = 16, [94] = 8, [95] = 8, [96] = 8, [97] = 18, [98] = 20, [99] = 18, [100] = 19, [101] = 30, [102] = 19,
    [103] = 15, [104] = 14,
}
for id, fp in pairs(W.FP) do
    W.SKILLS[id].cost_scale = math.max(W.FP_LEAST, fp / W.FP_USUAL)
end

-- The pieces of an Ash beyond its press's own windows (docs/souls/ash-recheck.md). The client says
-- when one starts (SKILL_FOLLOW, its 3rd field naming a tap):
--   tap, tap2   the key let go inside the press's release window: the quick version, free, in place
--               of whatever the press had still to land;
--   follow      the skill key again: each the next of the chain and round again, `follows` in all
--               (1 unless given), for `fp` of mana.
-- Each has what the client's hit windows land (`mv`; `plain`: the weapon alone, no element and no
-- status) and what the server lands itself (`blows`). A blow: `at` ms after the piece starts, `mv`
-- and `area` (the skill's when absent), `plain`, `fly` (the skill's own W.MISSILES missile, else a
-- burst), `pull` (drags what it strikes to the player). `press` is the press's blows: in place of a
-- W.MISSILES row's one at its delay_ms, or on top of a melee Ash's windows (`plain` then).
local function strike(at, mv, r, arc)
    return { at = at, mv = mv, area = { r or 5, arc or 120 }, plain = true }
end
W.PLAYS = {
    [2] = { follow = { { mv = 1.8 } }, fp = 12 },
    [6] = { follow = { { blows = { strike(617, 1.8) } } }, fp = 10 },
    [9] = { follows = 6, follow = { { mv = 1.7 } }, fp = 3 },
    [10] = { plain = true, press = { { at = 1767, mv = 0.9, area = { 11, 30 } } } },
    [12] = { follow = { { mv = 1.4 } }, fp = 5 },
    [17] = { follow = { { mv = 1.8 } }, fp = 12 },
    [18] = { tap = { mv = 1.8 } },
    [25] = { follows = 2, follow = { { mv = 2.85 }, { mv = 1.45 } }, fp = 3 },
    [34] = { follows = 2, follow = { { mv = 2 }, { mv = 2.2 } }, fp = 11 },
    [35] = { follow = { { mv = 1.5 } }, fp = 6 },
    [36] = { follow = { { blows = { strike(700, 1.6) } } }, fp = 4 },
    [37] = { press = { strike(500, 0.8), { at = 1233, fly = true } } },
    [38] = { follow = { { blows = { strike(717, 2) } } }, fp = 4 },
    [41] = { plain = true, press = { { at = 2133, mv = 0.5 } } },
    [43] = { plain = true, press = { { at = 1667, mv = 1, area = { 7, 360 }, pull = true } } },
    [44] = { follows = 6, press = { strike(917, 0.65), { at = 967, fly = true } },
        follow = { { blows = { strike(683, 0.65), { at = 733, fly = true } } },
            { blows = { strike(717, 0.65), { at = 767, fly = true } } } }, fp = 6 },
    [45] = { press = { strike(1250, 1), { at = 1333, fly = true }, strike(1850, 0.6) },
        follow = { { blows = { strike(833, 1.4) } } }, fp = 5 },
    [46] = { follow = { { blows = { strike(617, 1.8) } } }, fp = 10 },
    [47] = { follows = 4, follow = { { blows = { { at = 700, fly = true } } } }, fp = 10 },
    [48] = { plain = true, press = { { at = 2033, mv = 0.75 } } },
    [49] = { tap = { blows = { { at = 533, mv = 1.05 } } }, tap2 = { blows = { { at = 533, mv = 1.5 } } } },
    [50] = { tap = { blows = { { at = 533, mv = 1.15 } } } },
    [51] = { press = { strike(1483, 0.75), { at = 1500, fly = true } } },
    [52] = { plain = true, press = { { at = 1333, mv = 0.35 }, { at = 4333, mv = 1 } },
        tap = { mv = 0.5, plain = true, blows = { { at = 1067, mv = 0.9 } } } },
    [53] = { follows = 6, press = { strike(1317, 0.65), { at = 1433, fly = true } },
        follow = { { blows = { strike(683, 0.65), { at = 800, fly = true } } },
            { blows = { strike(883, 0.65), { at = 1000, fly = true } } } }, fp = 9 },
    [54] = { follows = 6, press = { strike(1117, 0.55), { at = 1133, fly = true } },
        follow = { { blows = { strike(517, 0.55), { at = 567, fly = true } } },
            { blows = { strike(617, 0.55), { at = 633, fly = true } } } }, fp = 3 },
    [55] = { follow = { { mv = 2.6 } }, fp = 8 },
    [63] = { follow = { { blows = { { at = 167 } } } }, fp = 5 },
    [67] = { plain = true, press = { { at = 1900, mv = 0.7 } }, follow = { { mv = 1.4, plain = true } }, fp = 5 },
    [68] = { follow = { { blows = { { at = 1267, mv = 2.5 } } } }, fp = 16 },
    [79] = { follow = { { blows = { strike(2217, 2.6) } } }, fp = 6 },
    [88] = { follow = { { mv = 1.3 } }, fp = 12 },
    [89] = { tap = { blows = { { at = 533, mv = 2.2 } } } },
    [90] = { follow = { { mv = 2.35 } }, fp = 7 },
    [93] = { tap = { mv = 2.1 } },
    [97] = { follow = { { blows = { { at = 633, mv = 0.8, area = { 4, 90 } } } } }, fp = 8 },
    [98] = { follow = { { mv = 2.25 } }, fp = 10 },
    [99] = { tap = { blows = { { at = 133, mv = 0.65 } } } },
    [100] = { press = { strike(1700, 1.2), { at = 1800, fly = true } },
        tap = { blows = { strike(267, 0.8), { at = 367, mv = 0.55, fly = true } } } },
    [101] = { follow = { { blows = { { at = 1233, mv = 2 } } } }, fp = 12,
        tap = { blows = { { at = 600, mv = 1.6, area = { 6, 60 } } } } },
}
for id, p in pairs(W.PLAYS) do
    if p.fp then W.SKILLS[id].follow_cost = math.max(W.FP_LEAST, p.fp / W.FP_USUAL) end
    W.SKILLS[id].follows = p.follows or W.SKILLS[id].follows
end

-- The clips the client tries for a skill, first found in its kit wins: the Ash of War, then the
-- borrowed kit clip. The art is W.SKILL_ARTS's pick, else the skill's own Ash (er_art). A pose or
-- buff skill plays its Ash too (War Cry's roar, Quickstep's step) once the kit carries the press
-- (er-skill-arts.py writes hitless presses for them); the client reports no hit for a pose, and
-- a kit without it keeps the brace.
function W.skill_clips(id)
    local s = W.SKILLS[id]
    if not s then return nil end
    -- The Parry Ash is the Souls parry itself: the kit's Parry row, its window and deflect.
    if s.parry then return s.clip end
    local art = W.SKILL_ARTS[id] or s.er_art
    if art then return "Skill" .. art .. "," .. s.clip end
    return s.clip
end

-- Named stone drops, by creature type only (creature.zoneId is unset in this DB).
-- CREATURE_TYPE: 1 beast, 2 dragonkin, 3 demon, 4 elemental, 5 giant, 6 undead, 7 humanoid,
-- 9 mechanical.
W.STONE_POOLS = {
    ["skill:6"] = { types = { 4, 3, 2 }, text = "carried by elementals, demons and dragonkin" },
    ["skill:7"] = { types = { 6, 5 }, text = "carried by the undead and giants" },
    ["skill:8"] = { types = { 4, 9 }, text = "carried by elementals and mechanical creatures" },
    ["skill:9"] = { types = { 1, 7 }, text = "carried by beasts and humanoids" },
    ["skill:10"] = { types = { 6, 3 }, text = "carried by the undead and demons" },
    ["skill:11"] = { types = { 1, 7 }, text = "carried by spiders and other beasts, and humanoids" },
    ["skill:12"] = { types = { 5, 4 }, text = "carried by giants and elementals" },
    ["skill:13"] = { types = { 7, 1 }, text = "carried by humanoids and beasts" },
    ["attunement:4"] = { types = { 7, 3, 4 }, text = "carried by humanoids, demons and elementals" },
    ["attunement:5"] = { types = { 6, 5 }, text = "carried by the undead and giants" },
    ["attunement:6"] = { types = { 4, 3, 2 }, text = "carried by elementals, demons and dragonkin" },
    ["attunement:7"] = { types = { 6, 2 }, text = "carried by the undead and dragonkin" },
    ["attunement:8"] = { types = { 4, 9 }, text = "carried by elementals and mechanical creatures" },
    ["attunement:9"] = { types = { 1, 7 }, text = "carried by beasts and humanoids" },
    ["attunement:10"] = { types = { 1, 7 }, text = "carried by spiders and other beasts, and humanoids" },
    ["skill:21"] = { types = { 7, 1, 6 }, text = "carried by blood-drinking humanoids, beasts and the restless dead" },
    ["skill:26"] = { types = { 3, 5, 7 }, text = "carried by fire giants, demons and fire-worshipping humanoids" },
    ["skill:30"] = { types = { 7, 6, 4 }, text = "carried by knightly humanoids, spectral undead and arcane elementals" },
    ["skill:31"] = { types = { 1, 7, 3 }, text = "carried by venomous beasts, assassins and demons" },
    ["skill:36"] = { types = { 7, 4, 6 }, text = "carried by sorcerers, arcane elementals and spectral undead" },
    ["skill:37"] = { types = { 4, 2, 5 }, text = "carried by frost elementals, ice dragons and frost giants" },
    ["skill:38"] = { types = { 7, 4 }, text = "carried by sorcerers and arcane elementals" },
    ["skill:39"] = { types = { 7, 1, 3 }, text = "carried by bloodthirsty humanoids, beasts and demons" },
    ["skill:40"] = { types = { 7, 1, 6 }, text = "carried by brawlers, beasts and vampiric undead" },
    ["skill:41"] = { types = { 4, 3, 5 }, text = "carried by fire elementals, demons and fire giants" },
    ["skill:42"] = { types = { 7, 6 }, text = "carried by clerics and holy humanoids, and feared by the undead" },
    ["skill:43"] = { types = { 4, 3, 7 }, text = "carried by gravity-touched elementals, demons and alabaster lords" },
    ["skill:45"] = { types = { 7, 5, 6 }, text = "carried by golden knights, giants and the zealous undead-hunters" },
    ["skill:46"] = { types = { 4, 3, 7 }, text = "carried by fire elementals, demons and fire-worshipping humanoids" },
    ["skill:47"] = { types = { 2, 4, 9 }, text = "carried by storm dragons, lightning elementals and mechanical creatures" },
    ["skill:48"] = { types = { 2, 4, 9 }, text = "carried by storm dragons, lightning elementals and mechanical creatures" },
    ["skill:49"] = { types = { 7, 4, 5 }, text = "carried by sorcerer-knights, arcane elementals and giants" },
    ["skill:50"] = { types = { 7, 4 }, text = "carried by sorcerer-knights and arcane elementals" },
    ["skill:52"] = { types = { 3, 6, 7 }, text = "carried by demons, death-touched undead and godskin apostles" },
    ["skill:53"] = { types = { 7, 6 }, text = "carried by holy humanoids, and feared by the undead" },
    ["skill:54"] = { types = { 7, 1, 3 }, text = "carried by bloodthirsty humanoids, beasts and demons" },
    ["skill:55"] = { types = { 6, 7 }, text = "carried by spectral undead and knightly humanoids" },
    ["skill:56"] = { types = { 6, 7 }, text = "carried by spectral undead and knightly humanoids" },
    ["skill:57"] = { types = { 4, 2, 6 }, text = "carried by frost elementals, ice dragons and frozen undead" },
    ["skill:58"] = { types = { 1, 3, 7 }, text = "carried by venomous beasts, demons and poisoners" },
    ["skill:60"] = { types = { 4, 2, 5 }, text = "carried by frost elementals, ice dragons and frost giants" },
    ["skill:63"] = { types = { 2, 4, 1 }, text = "carried by storm dragons, lightning elementals and great beasts" },
    ["skill:64"] = { types = { 7, 5, 3 }, text = "carried by Redmane soldiers, fire giants and demons" },
    ["skill:66"] = { types = { 7, 5 }, text = "carried by golden knights and giants" },
    ["skill:67"] = { types = { 6, 3, 4 }, text = "carried by night-touched undead, demons and dark elementals" },
    ["skill:68"] = { types = { 5, 7, 1 }, text = "carried by giants, warlords and great beasts" },
    ["skill:70"] = { types = { 7, 6 }, text = "carried by knights and their risen dead" },
    ["skill:71"] = { types = { 7, 3 }, text = "carried by assassins and demons that strike from the dark" },
    ["skill:72"] = { types = { 7, 6, 5 }, text = "carried by sworn knights, their dead and giants of old oaths" },
    ["skill:73"] = { types = { 7, 6 }, text = "carried by holy orders and the dead they hunt" },
    ["skill:74"] = { types = { 7, 6 }, text = "carried by holy orders and the dead they hunt" },
    ["skill:75"] = { types = { 7, 3 }, text = "carried by blood-sworn warriors and demons" },
    ["skill:83"] = { types = { 1, 7 }, text = "carried by hounds and the knights who run with them" },
    ["skill:84"] = { types = { 1, 7, 4 }, text = "carried by birds of prey, mist-walkers and elementals" },
    ["skill:85"] = { types = { 7, 6 }, text = "carried by shadows of the night and the restless dead" },
    ["skill:86"] = { types = { 7, 1 }, text = "carried by monk-like humanoids and beasts" },
    ["skill:87"] = { types = { 2, 1, 7 }, text = "carried by dragonkin, crucible beasts and ancient knights" },
    ["skill:88"] = { types = { 3, 4, 7 }, text = "carried by gravity-touched demons, elementals and alabaster lords" },
    ["skill:89"] = { types = { 7, 1 }, text = "carried by monk-like humanoids and beasts" },
    ["skill:90"] = { types = { 1, 7 }, text = "carried by feral beasts and beastmen" },
    ["skill:91"] = { types = { 1, 7 }, text = "carried by feral beasts and beastmen" },
    ["skill:92"] = { types = { 7, 3 }, text = "carried by assassins and demons" },
    ["skill:93"] = { types = { 7, 1 }, text = "carried by assassins and nimble beasts" },
    ["skill:94"] = { types = { 7, 5 }, text = "carried by great swordsmen and giants" },
    ["skill:95"] = { types = { 7, 2 }, text = "carried by winged knights and dragonkin" },
    ["skill:96"] = { types = { 2, 4, 9 }, text = "carried by storm dragons, lightning elementals and mechanical creatures" },
    ["skill:97"] = { types = { 3, 4, 7 }, text = "carried by demons, fire elementals and fire-worshipping humanoids" },
    ["skill:98"] = { types = { 1, 5, 7 }, text = "carried by great beasts, giants and warlords" },
    ["skill:99"] = { types = { 1, 4, 2 }, text = "carried by divine beasts, frost elementals and ice dragons" },
    ["skill:100"] = { types = { 3, 4, 7 }, text = "carried by demons, fire elementals and fire-worshipping humanoids" },
    ["skill:101"] = { types = { 7, 4, 6 }, text = "carried by sorcerer-royalty, arcane elementals and spectral undead" },
    ["skill:102"] = { types = { 6, 3, 7 }, text = "carried by grieving undead, demons and cursed humanoids" },
    ["skill:103"] = { types = { 6, 2, 4 }, text = "carried by death-touched undead, ghostflame dragons and frost elementals" },
    ["skill:104"] = { types = { 7, 1, 3 }, text = "carried by poisoners, venomous beasts and demons" },
}

-- Tuning.
--   DROP_ELITE, DROP_BOSS  a named stone's drop chance from a promoted creature
--                          (rustwrath_souls_bosses.lua) of a non-boss tier (not an escort), and
--                          of the boss tier; stock elites and escorts drop none
--   NAMED_WINDOW_S         after a boss-tier kill, the first weapon looted within this long rolls
--                          a named skill
--   TRAITS_MISS_MS         a weapon with no traits row is not asked for one again for this long
local K = {
    DROP_ELITE = 0.04,
    DROP_BOSS = 0.10,
    NAMED_WINDOW_S = 120,
    TRAITS_MISS_MS = 10000,
    TRAITS_MISS_MAX = 2000,
}
W.K = K

-- Boss-tier kill times (os.time seconds) by player guid low (on_kill fills it; the first looted
-- weapon's roll clears it).
W.recent_promoted_kill = {}

-- Formulas ---------------------------------------------------------------------------------

-- The wand curve from crates/benilla-souls/src/ranged.rs: 740 at level 80.
function W.expected_stat(level)
    return 20 + level + level * level / 10
end

local function stat_ratio(player, stat)
    local v = player:GetStat(stat) or 0
    return v / W.expected_stat(player:GetLevel())
end

local function min1(x)
    return x < 1 and x or 1
end

-- A charm's special, in whole percent points (the charms script's RustWrathCharms.special); 0
-- without the charms script, without the charm, or when it raises.
local function charm(player, name)
    local ok, v = pcall(function()
        local C = RustWrathCharms
        if type(C) ~= "table" or type(C.special) ~= "function" then return 0 end
        return C.special(player, name)
    end)
    return ok and tonumber(v) or 0
end
W.charm = charm

-- Returns the physical multiplier, the elemental share of the hit and its school (nil: physical).
-- (The `attune_<id>` charm lines no longer add to the share: since 2026-12-10 they raise the
-- haste effect on spellcasting, in rustwrath_charms.lua.)
function W.attune_split(player, id)
    local a = W.ATTUNEMENTS[id]
    if not a then return 1, 0, nil end
    if id == 1 or id == 2 then
        return 1 + 0.10 * min1(stat_ratio(player, a.stats[1])), 0, nil
    elseif id == 3 then
        return 1 + 0.05 * min1(stat_ratio(player, STAT_STR)) + 0.05 * min1(stat_ratio(player, STAT_AGI)), 0, nil
    elseif a.school then
        local r = stat_ratio(player, a.stats[1]) - 0.5
        if r < 0 then r = 0 elseif r > 1 then r = 1 end
        local share = 0.30 + 0.15 * r
        if share < 0 then share = 0 elseif share > 1 then share = 1 end
        return 1, share, a.school
    end
    return 1, 0, nil
end

-- Blood and poison counters ----------------------------------------------------------------

-- By target guid key (tostring of its GUID): { blood, poison, at = ms of the last hit }.
W.status = {}
W.BLOOD_AT, W.POISON_AT = 6, 5
W.STATUS_DECAY_MS = 4000          -- a counter loses 1 per this long without a hit
W.STATUS_SHARE = 0.10             -- of the target's max health, before the cap
W.STATUS_STAT_BONUS = 0.25        -- up to +25 % with the attunement's stat
W.POISON_TICKS, W.POISON_TICK_MS = 10, 1000
local SCHOOL_NATURE_DOT = SCHOOL_NATURE
local STATUS_PRUNE_MS = 30000
local status_pruned_at = 0

local function now_ms()
    if type(GetCurrTime) == "function" then
        local t = GetCurrTime()
        if type(t) == "number" then return t end
    end
    return os.time() * 1000
end

-- What a burst or a DoT deals: a share of the target's max health within `cap`, scaled with the
-- attunement's stat.
local function status_amount(player, unit, id, cap)
    local share = W.STATUS_SHARE * ((unit:GetMaxHealth() or 0))
    local amount = math.min(share, cap or share)
    local a = W.ATTUNEMENTS[id]
    local stat = a and a.stats[1]
    local scale = stat and (1 + W.STATUS_STAT_BONUS * min1(stat_ratio(player, stat))) or 1
    return math.floor(amount * scale)
end

local function prune_status(now)
    if now < status_pruned_at + STATUS_PRUNE_MS then return end
    status_pruned_at = now
    for k, s in pairs(W.status) do
        if now - s.at > STATUS_PRUNE_MS then W.status[k] = nil end
    end
end

-- Damage that is no blow (a blood burst, a poison tick). The Souls script's damage hook would
-- take it as the riposte on a creature whose riposte window is open; `status_dealing` tells it
-- not to. The flag is cleared even when DealDamage raises. Returns pcall's ok and error.
local function deal_status(player, unit, n, durability, school)
    local S = type(RUSTWRATH_SOULS) == "table" and RUSTWRATH_SOULS or nil
    if S then S.status_dealing = true end
    local ok, err = pcall(function()
        if school then
            player:DealDamage(unit, n, durability, school)
        else
            player:DealDamage(unit, n, durability)
        end
    end)
    if S then S.status_dealing = nil end
    return ok, err
end

-- Poison: `total` nature damage in W.POISON_TICKS ticks. The player and the target are found
-- again by guid each tick; a tick that finds either gone or dead does nothing. Returns whether a
-- DoT started (false: too little to tick). A second poison proc while one runs starts a second
-- DoT that stacks with the first: intended, as each proc took five hits to build.
local function start_poison(player, unit, total)
    local per = math.floor(total / W.POISON_TICKS)
    if per <= 0 then return false end
    local pguid, uguid = player:GetGUID(), unit:GetGUID()
    CreateLuaEvent(function()
        local p = GetPlayerByGUID(pguid)
        local map = p and p:GetMap()
        local u = map and map:GetWorldObject(uguid)
        if u and u.IsAlive and u:IsAlive() then
            local ok, err = deal_status(p, u, per, false, SCHOOL_NATURE_DOT)
            if not ok and type(PrintInfo) == "function" then
                PrintInfo("[weapon skills] poison tick failed: " .. tostring(err))
            end
        end
    end, W.POISON_TICK_MS, W.POISON_TICKS)
    return true
end

-- Called after each landed hit. `id` is the hand's attunement: 9 adds 1 blood, 10 adds 1 poison.
-- `add` = { blood = n, poison = n } adds more (a skill's own counters). `cap` limits a burst and a
-- DoT's total (the Souls script passes 3 x the player's weapon mean). Returns "blood", "poison" or
-- nil: what went off.
function W.status_hit(player, unit, id, cap, add)
    local blood = (id == 9 and 1 or 0) + (add and add.blood or 0)
    local poison = (id == 10 and 1 or 0) + (add and add.poison or 0)
    if blood == 0 and poison == 0 then return nil end
    if not unit:IsAlive() then return nil end
    local now = now_ms()
    prune_status(now)
    local k = tostring(unit:GetGUID())
    local s = W.status[k]
    if not s then
        s = { blood = 0, poison = 0, at = now }
        W.status[k] = s
    end
    local decay = math.floor((now - s.at) / W.STATUS_DECAY_MS)
    if decay > 0 then
        s.blood = math.max(0, s.blood - decay)
        s.poison = math.max(0, s.poison - decay)
    end
    s.at = now
    s.blood = s.blood + blood
    s.poison = s.poison + poison
    local fired = nil
    if s.blood >= W.BLOOD_AT then
        s.blood = 0
        local n = status_amount(player, unit, 9, cap)
        if n > 0 then
            local ok, err = deal_status(player, unit, n, true)
            if not ok then error(err, 0) end
            fired = "blood"
        end
    end
    if s.poison >= W.POISON_AT then
        s.poison = 0
        if start_poison(player, unit, status_amount(player, unit, 10, cap)) then
            fired = fired or "poison"
        end
    end
    return fired
end

function W.skill_cost(max_mana, level)
    return math.floor(0.08 * max_mana) + 1 + math.floor(level / 5)
end

-- Each skill hit deals mana spent / 100 percent more.
function W.mana_bonus(spent)
    return 1 + spent / 10000
end

-- Skill verbs: the Souls script routes SKILL_START and SKILL_HIT here ---------------------------
-- (rustwrath_souls.lua on_addon, guarded) and lends its helpers as RUSTWRATH_SOULS.skill_api.

W.cooldowns = {}   -- [player guid low][skill id] = ms the skill is ready again (survives swaps)
W.buffs = {}       -- [player guid low][skill id] = { ends, damage_pct, stance_pct, holy_share, heal_pct }
W.parries = {}     -- [player guid low] = { at = ms, id = skill } of the last Parry Ash press
-- Owner 2026-12-10: no skill cooldowns, as in Elden Ring; mana is the only gate (and the hit window
-- a hit keeps). cd_ms stays in each row for a later switch back.
W.COOLDOWNS = false
W.PARRY_ASH_MS = 2000   -- a parry this soon after the Ash's press is the Ash's (the row runs ~1.3 s)

-- The stance multiplier the riposte after this player's parry takes: the Parry Ash's own when
-- it was pressed in the last W.PARRY_ASH_MS, else 1. rustwrath_souls.lua asks on every parry.
function W.ash_parry_stance(player, now)
    local p = W.parries[player:GetGUIDLow()]
    if not p or now - p.at > W.PARRY_ASH_MS then return 1 end
    local s = W.SKILLS[p.id]
    return s and s.stance or 1
end
W.POWER_MANA = 0
W.SKILL_REACH_SLACK = 1.5     -- a reported unit may stand this far past the reach
-- A skill lands one hit per striking window of the clip playing it (SKILL_START's 4th field,
-- the clip's window count; 1 when absent), each with mv / windows: the skill's whole motion value
-- is spread over its swings, so a client claiming more windows gains nothing.
W.MAX_SKILL_HITS = 8
W.SKILL_EXTRA_HIT_MS = 1000   -- the hit window grows this much for each window past the first
W.PRESS_GUARD_MS = 300        -- two presses closer than this are one
W.TAP_MS = 4200               -- a tap's release comes at most this long after the press
W.MAX_WAIT_MS = 4000          -- the longest wait for a follow-up's clip a client may name
W.FOLLOW_WAIT_MS = 2000       -- a follow-up's windows also wait out the rest of the press's clip

-- How many hits a SKILL_START announces: its 4th field, clamped to 1..W.MAX_SKILL_HITS.
function W.skill_hits(field)
    local n = math.floor(tonumber(field) or 1)
    return math.max(1, math.min(W.MAX_SKILL_HITS, n))
end
W.BURN_SHARE = 0.10           -- a burn deals this share of the skill's element each tick...
W.BURN_TICK_MS = 1000         -- ...this often, for the element's dot_ms
W.SLOW_AURA = 31589           -- stock Slow (60 %, 15 s); removed after the skill's slow_ms
W.NO_TEXT = { mana = "Not enough mana", cooldown = "Not ready yet",
    weapon = "That weapon has no such skill", busy = "Not ready yet",
    dead = "You are dead", mounted = "You can't do that while mounted" }

local function trace(fmt, ...)
    if type(PrintInfo) == "function" then
        PrintInfo("[weapon skills] " .. string.format(fmt, ...))
    end
end

local function souls_api()
    local S = type(RUSTWRATH_SOULS) == "table" and RUSTWRATH_SOULS or nil
    local A = S and type(S.skill_api) == "table" and S.skill_api or nil
    return A, S
end

-- A weapon's traits row, or nil, cheap enough for every hit: an item of no weapon group is never
-- looked up, and a grouped one with no row (the movesets script queries the database on a miss)
-- is not looked up again for K.TRAITS_MISS_MS. write_row and a new roll clear its miss.
W.traits_miss = {}   -- [item guid low] = ms the miss expires
local traits_misses = 0

function W.forget_miss(guid)
    if guid and W.traits_miss[guid] then
        W.traits_miss[guid] = nil
        traits_misses = traits_misses - 1
    end
end

function W.traits_of(item)
    if not item or type(rw_weapon_traits) ~= "function" then return nil end
    if type(rw_weapon_group) == "function" and not rw_weapon_group(item) then return nil end
    local guid = item:GetGUIDLow()
    local now = now_ms()
    local miss = W.traits_miss[guid]
    if miss and now < miss then return nil end
    local row = rw_weapon_traits(guid)
    if row then
        W.forget_miss(guid)
    else
        if not miss then
            if traits_misses >= K.TRAITS_MISS_MAX then
                W.traits_miss, traits_misses = {}, 0
            end
            traits_misses = traits_misses + 1
        end
        W.traits_miss[guid] = now + K.TRAITS_MISS_MS
    end
    return row
end

-- The hand's item and its traits row (nil when either is missing).
local function hand_item(player, hand, SK)
    local item = player:GetEquippedItemBySlot(hand == "off" and SK.SLOT_OFFHAND or SK.SLOT_MAINHAND)
    if not item then return nil end
    return item, W.traits_of(item)
end

-- What a press of a skill costs `player` now (charm-cut), 0 with no mana pool, and whether they
-- have it. Spent at once when they do.
local function spend_mana(player, scale)
    local max = player:GetMaxPower(W.POWER_MANA) or 0
    if max <= 0 then return 0, true end
    local cost = math.floor(W.skill_cost(max, player:GetLevel()) * (scale or 1)
        * math.max(0, 1 - charm(player, "skill_cost") / 100))
    local have = player:GetPower(W.POWER_MANA) or 0
    if have < cost then return cost, false end
    player:SetPower(have - cost, W.POWER_MANA)
    return cost, true
end
W.spend_mana = spend_mana -- a bow's Arts and the catalysts' sigil are paid for alike

-- An Ash paid in blood takes `pct` of the player's max health, never the last point of it.
local function spend_health(player, pct)
    if not pct then return end
    local ok, err = pcall(function()
        local hp = player:GetHealth() or 0
        local cost = math.floor((player:GetMaxHealth() or 0) * pct / 100)
        if hp > 1 then player:SetHealth(math.max(1, hp - cost)) end
    end)
    if not ok then trace("skill health cost failed: %s", tostring(err)) end
end

local function refuse(player, A, id, why)
    A.send(player, string.format("SKILL\t%d\tNO\t%s", id, why))
    pcall(function() player:SendNotification(W.NO_TEXT[why]) end)
    trace("skill %d refused: %s", id, why)
end

-- The live hit buffs of a player, summed, or nil. Ended ones are dropped.
function W.hit_buff(player)
    local low = player:GetGUIDLow()
    local mine = W.buffs[low]
    if not mine then return nil end
    local now, out = now_ms(), nil
    for id, b in pairs(mine) do
        if now >= b.ends then
            mine[id] = nil
        else
            out = out or { damage_pct = 0, stance_pct = 0, holy_share = 0, heal_pct = 0 }
            out.damage_pct = out.damage_pct + (b.damage_pct or 0)
            out.stance_pct = out.stance_pct + (b.stance_pct or 0)
            out.holy_share = out.holy_share + (b.holy_share or 0)
            out.heal_pct = out.heal_pct + (b.heal_pct or 0)
        end
    end
    if next(mine) == nil then W.buffs[low] = nil end
    return out
end

-- A buff skill applies on start. Guard and poise are the Souls modifiers (sent to the client as
-- AURA by RUSTWRATH_SOULS.modify); the rest are hit buffs land_attack reads.
local function apply_buff(player, S, id, buff, now)
    if buff.guard_pct then S.modify(player, "guard", 100 + buff.guard_pct, buff.ms) end
    if buff.poise_pct then S.modify(player, "poise", 100 + buff.poise_pct, buff.ms) end
    if buff.damage_pct or buff.stance_pct or buff.holy_share or buff.heal_pct then
        local low = player:GetGUIDLow()
        W.buffs[low] = W.buffs[low] or {}
        W.buffs[low][id] = { ends = now + buff.ms, damage_pct = buff.damage_pct,
            stance_pct = buff.stance_pct, holy_share = buff.holy_share, heal_pct = buff.heal_pct }
    end
end

-- SKILL_START <id> <main|off>: the hand's weapon must carry the skill, the cooldown be over and the
-- mana be there (free with no mana pool). Charms cut the cost (skill_cost) and the cooldown
-- (skill_cooldown).
function W.on_start(player, state, fields)
    local A, S = souls_api()
    if not A then return end
    local K = A.K
    local id = tonumber(fields[2]) or 0
    local hand = fields[3] == "off" and "off" or "main"
    local skill = W.SKILLS[id]
    if not skill then return refuse(player, A, id, "weapon") end
    local item, row = hand_item(player, hand, K)
    if not item or not row or tonumber(row.skill) ~= id then return refuse(player, A, id, "weapon") end
    -- The client sends no skill dead or mounted; the server holds to that too.
    local ok, alive = pcall(function() return player:IsAlive() end)
    if ok and not alive then return refuse(player, A, id, "dead") end
    local mok, mounted = pcall(function() return player:IsMounted() end)
    if mok and mounted then return refuse(player, A, id, "mounted") end
    local now = now_ms()
    local pending = state.skill
    -- A press that missed holds nothing up: the next one takes its place (mana is the gate). Only a
    -- doubled message is refused.
    if pending and not pending.hit and now - pending.at < W.PRESS_GUARD_MS then
        return refuse(player, A, id, "busy")
    end
    local low = player:GetGUIDLow()
    local cds = W.cooldowns[low]
    if cds and (cds[id] or 0) > now then return refuse(player, A, id, "cooldown") end
    local cost, paid = spend_mana(player, skill.cost_scale)
    if not paid then return refuse(player, A, id, "mana") end
    -- Every class has a mana pool (mod-rustwrath's RustWrath.Mana, power 0), so every class pays.
    -- Only with that module off is a warrior's or rogue's max 0: then it pays nothing, so it
    -- keeps the cooldowns (else nothing gates its Ashes).
    local manaless = (player:GetMaxPower(W.POWER_MANA) or 0) <= 0
    local cd = (W.COOLDOWNS or manaless)
        and math.floor(skill.cd_ms * math.max(0, 1 - charm(player, "skill_cooldown") / 100)) or 0
    cds = cds or {}
    W.cooldowns[low] = cds
    cds[id] = now + cd
    if skill.parry then
        -- The client plays the Souls parry; its VERDICT parry is the Souls script's. Nothing to
        -- land here: the press only marks the riposte for W.ash_parry_stance.
        W.parries[low] = { at = now, id = id }
        A.send(player, string.format("SKILL\t%d\tOK\t%d", id, cd))
        trace("%s (%d) started by %d: a parry, %d ms cooldown", skill.name, id, low, cd)
        return
    end
    spend_health(player, skill.self_pct)
    -- A buff applies at once; a skill with a hit (mv > 0, a stance Ash's strike) also opens its
    -- hit, so a skill can have both.
    if skill.buff then
        apply_buff(player, S, id, skill.buff, now)
        W.play_vfx(player, id, skill.buff.ms)
    end
    if not skill.buff or (skill.mv or 0) > 0 then
        local hits = W.skill_hits(fields[4])
        -- A stance Ash's strike: SKILL_START's 5th field, light when absent.
        local heavy = skill.stance_art and fields[5] == "heavy"
        local mv = heavy and (skill.heavy_mv or skill.mv) or (skill.mv or 0)
        state.skill = { id = id, guid = item:GetGUIDLow(), hand = hand, spent = cost, at = now,
            hit = false, hits = hits, hits_left = hits, mv_hit = mv / hits, follows = 0,
            window_ms = K.SKILL_HIT_WINDOW_MS + (hits - 1) * W.SKILL_EXTRA_HIT_MS }
        local s, play = state.skill, W.PLAYS[id]
        s.plain = play and play.plain
        -- Nothing to wait for from the client: the missile flies on its own.
        if W.MISSILES[id] then s.hit = true end
        W.schedule_blows(player, state, id, s, W.press_blows(id), 0)
    end
    A.send(player, string.format("SKILL\t%d\tOK\t%d", id, cd))
    trace("%s (%d) started by %d: %d mana, %d ms cooldown", skill.name, id, low, cost, cd)
end

-- SKILL_FOLLOW <id> <windows> [piece] [wait]: the running skill goes on to another piece, which
-- starts `wait` ms from now (the client sends a follow-up when it is pressed and plays it where the
-- running clip can be cut). It opens a new segment of `windows` hits; hits of the piece before not
-- yet reported are dropped. Taken while the skill's window is open and the same weapon is in that
-- hand. The piece:
--   follow (or none)  the skill key again (W.PLAYS[id].follow, the next of the chain), or a loop
--                     and finisher of a looping Ash (W.LOOPS): skill.follows of them (1), with the
--                     mana paid again (charm-cut, follow_cost of it; no new cooldown: a free
--                     follow would be free damage for any client);
--   tap, tap2         the key let go early: the quick version takes the place of what the press
--                     had still to land. Once a press, free;
--   end               the ending a press runs into by itself (a charge let go). Once a press, free.
function W.on_follow(player, state, fields)
    local A = souls_api()
    if not A then return end
    local K = A.K
    local id = tonumber(fields[2]) or 0
    local skill, play = W.SKILLS[id], W.PLAYS[id]
    local s = state.skill
    local now = now_ms()
    local piece = (fields[4] == nil or fields[4] == "") and "follow" or fields[4]
    if not skill or not s or s.id ~= id or now - s.at > (s.window_ms or K.SKILL_HIT_WINDOW_MS) then
        return refuse(player, A, id, "busy")
    end
    local free, part = piece ~= "follow", nil
    if piece == "tap" or piece == "tap2" then
        part = play and play[piece]
        if not part or s.tapped or s.follows > 0 or now - s.at > W.TAP_MS then return end
    elseif piece == "end" then
        if not W.LOOPS[id] or s.ended or s.follows > 0 then return end
    elseif piece ~= "follow" then
        return
    else
        local chain = play and play.follow
        part = chain and chain[s.follows % #chain + 1]
        if (W.MISSILES[id] and not part) or s.follows >= (skill.follows or 1) then
            return refuse(player, A, id, "busy")
        end
    end
    local item, row = hand_item(player, s.hand, K)
    if not item or item:GetGUIDLow() ~= s.guid or not row or tonumber(row.skill) ~= id then
        return refuse(player, A, id, "weapon")
    end
    local cost = s.spent
    if not free then
        local paid
        cost, paid = spend_mana(player, skill.follow_cost)
        if not paid then return refuse(player, A, id, "mana") end
        s.follows = s.follows + 1
        spend_health(player, skill.self_pct)
    elseif piece == "end" then
        s.ended = true
    else
        s.tapped = true
        s.token = (s.token or 0) + 1   -- what the press had still to land is gone
    end
    local windows = W.skill_hits(fields[3])
    local wait = math.max(0, math.min(W.MAX_WAIT_MS, tonumber(fields[5]) or 0))
    local mv
    if part then
        mv = part.mv
        s.plain = part.plain
    else
        mv = skill.follow_mv or skill.mv or 0
        s.plain = nil
    end
    s.spent, s.hits, s.hits_left = cost, windows, windows
    s.hit = W.MISSILES[id] ~= nil or mv == nil
    s.mv_hit = (mv or 0) / windows
    s.status_on = {}
    -- The follow-up is sent when pressed but plays when the press's clip ends: its windows get
    -- W.FOLLOW_WAIT_MS more for that wait.
    local blows = part and part.blows
    s.window_ms = (now - s.at) + W.FOLLOW_WAIT_MS + K.SKILL_HIT_WINDOW_MS
        + (windows - 1) * W.SKILL_EXTRA_HIT_MS + W.last_blow(blows)
    W.schedule_blows(player, state, id, s, blows, wait)
    local cds = W.cooldowns[player:GetGUIDLow()]
    local left = math.max(0, ((cds and cds[id]) or now) - now)
    A.send(player, string.format("SKILL\t%d\tOK\t%d", id, left))
    trace("%s (%d) %s by %d: %d mana, %d window(s), %d blow(s)", skill.name, id, piece,
        player:GetGUIDLow(), free and 0 or cost, windows, blows and #blows or 0)
end

-- A burn: `per` of the element's school each tick for the element's dot_ms. Every application is
-- its own stack with its own ticks and duration (owner, 2026-12-10): each hit of a multi-hit skill
-- puts down a burn of its share, and a burning target hit again burns once more on top. The player
-- and the target are found again by guid each tick; status damage, so it takes no riposte window.
local function start_burn(player, unit, per, e)
    local ticks = math.floor((e.dot_ms or 0) / W.BURN_TICK_MS)
    if per <= 0 or ticks <= 0 then return end
    local pguid, uguid = player:GetGUID(), unit:GetGUID()
    CreateLuaEvent(function()
        local p = GetPlayerByGUID(pguid)
        local map = p and p:GetMap()
        local u = map and map:GetWorldObject(uguid)
        if u and u.IsAlive and u:IsAlive() then
            local ok, err = deal_status(p, u, per, false, e.school)
            if not ok then trace("burn tick failed: %s", tostring(err)) end
        end
    end, W.BURN_TICK_MS, ticks)
end
W.start_burn = start_burn

-- Slows by unit (tostring of its GUID): the ms the slow ends.
W.slows = {}

-- A slow: the stock Slow aura on the target for `ms`. Reapplied, it lasts `ms` from the new hit:
-- an earlier hit's removal finds the later end and leaves the aura on. A reload leaves the aura to
-- its own 15 s.
local function start_slow(player, unit, ms)
    if not player.AddAura then
        trace("no AddAura: the slow is skipped")
        return
    end
    local ok, err = pcall(function() player:AddAura(W.SLOW_AURA, unit) end)
    if not ok then
        trace("slow failed: %s", tostring(err))
        return
    end
    local key = tostring(unit:GetGUID())
    local ends = now_ms() + ms
    W.slows[key] = math.max(W.slows[key] or 0, ends)
    local uguid, map_id, instance = unit:GetGUID(), unit:GetMapId(), unit:GetInstanceId()
    CreateLuaEvent(function()
        if (W.slows[key] or 0) > now_ms() then return end   -- a later hit refreshed it
        W.slows[key] = nil
        local map = GetMapById(map_id, instance)
        local u = map and map:GetWorldObject(uguid)
        if u then u:RemoveAura(W.SLOW_AURA) end
    end, ms, 1)
end
W.start_slow = start_slow

-- Whether an area skill may add `u` itself (Ruling K): alive, no critter or totem, and hostile to
-- the player or already in combat (a neutral creature minding its own business is left alone).
local CREATURE_CRITTER, CREATURE_TOTEM = 8, 11

-- The guids (as text) of the units hostile to `player` within `range`. ALE has no IsHostileTo
-- method; its range searches take a hostility argument that uses Unit::IsHostileTo:
-- GetCreaturesInRange(r, 0, 1, 1) (any entry, hostile, alive) and GetPlayersInRange(r, 1, 1).
function W.hostile_keys(player, range)
    local keys = {}
    local ok, creatures = pcall(function() return player:GetCreaturesInRange(range, 0, 1, 1) end)
    for _, u in ipairs(ok and creatures or {}) do keys[tostring(u:GetGUID())] = true end
    local pok, players = pcall(function() return player:GetPlayersInRange(range, 1, 1) end)
    for _, u in ipairs(pok and players or {}) do keys[tostring(u:GetGUID())] = true end
    return keys
end

-- `hostile`: W.hostile_keys over a range that covers `u`.
function W.area_target(player, u, hostile)
    if not u:IsAlive() then return false end
    local ctype = u.GetCreatureType and u:GetCreatureType() or nil
    if ctype == CREATURE_CRITTER or ctype == CREATURE_TOTEM then return false end
    if not hostile[tostring(u:GetGUID())] and not u:IsInCombat() then return false end
    return true
end

-- Whether an aimed Ash (a missile, or a burst in front of the player) strikes `u`: whatever
-- W.area_target takes, the player's target, and, like a normal swing, a neutral creature that is
-- minding its own business (most starting-zone beasts are neutral). One that offers a service (a
-- vendor, a guard with gossip) is struck only as the target. An all-round burst keeps Ruling K.
function W.aimed_target(player, u, hostile, half_arc, selected)
    if W.area_target(player, u, hostile) then return true end
    if not u:IsAlive() then return false end
    local ctype = u.GetCreatureType and u:GetCreatureType() or nil
    if ctype == CREATURE_CRITTER or ctype == CREATURE_TOTEM then return false end
    if selected == tostring(u:GetGUID()) then return true end
    if half_arc > math.pi / 2 + 0.01 or not ctype then return false end
    return u.GetNPCFlags ~= nil and (u:GetNPCFlags() or 0) == 0
end

-- Land the skill on `units` (nearest first), each with its cleave share: one hit's worth (`mv`)
-- at `grip`. SKILL_HIT and the missiles (W.launch_missile) both land here.
-- `plain`: the weapon alone strikes: no element, no status of the skill's own.
local function land_units(player, state, A, S, skill, s, units, share, mv, grip, now, plain)
    local K = A.K
    local off = s.hand == "off"
    local roll = A.weapon_roll(player, off)
    local bonus = W.mana_bonus(s.spent or 0)
    local managed = A.managed()
    -- A skill's own blood and poison build up once on each unit per strike (the press, a
    -- follow-up), however many windows it has: s.status_on holds the units that took it.
    s.status_on = s.status_on or {}
    local e = not plain and skill.element or nil
    local heal = 0
    for i, u in ipairs(units) do
        local k = tostring(u:GetGUID())
        local fresh = not plain and not s.status_on[k]
        if fresh then s.status_on[k] = true end
        local as_skill = { stance = skill.stance, element = e,
            blood = fresh and skill.blood or nil, poison = fresh and skill.poison or nil }
        local m = managed[k]
        local riposte = m and m.parried_until and now < m.parried_until or false
        local counter = (skill.counter or (m and m.strike)) and K.COUNTER_BONUS or 1
        local attack = roll * mv * grip * bonus * counter
            * (riposte and K.RIPOSTE_MULTIPLIER or 1)
        if m and m.broken_until and now < m.broken_until then
            attack = attack * K.BROKEN_MULTIPLIER
        end
        local note = K.TRACE and string.format("skill %s on %s: roll %.1f x mv %.2f x grip %.2f x mana %.4f x counter %.2f%s = %.1f",
            skill.key, k, roll, mv, grip, bonus, counter, riposte and " x riposte" or "", attack) or nil
        -- Before the blow: the unit casts its own flash, and a unit the blow kills cannot cast.
        if not plain then W.hit_flash(u, skill, fresh) end
        local _, _, _, healed = S.land_attack(player, state, u, attack, { off = off, procs = true,
            share = share[i], stance_mv = mv, riposte = riposte, note = note, skill = as_skill })
        heal = math.max(heal, tonumber(healed) or 0)
        if e and u:IsAlive() then
            if e.dot_ms then
                start_burn(player, u, math.floor(math.floor(attack * (e.share or 0) * share[i])
                    * W.BURN_SHARE), e)
            end
            if e.slow_ms then start_slow(player, u, e.slow_ms) end
        end
    end
    -- An Ash that drains (Lifesteal Fist) gives its heal_pct back over the press's motion value.
    if skill.heal_pct and #units > 0 then
        heal = heal + skill.heal_pct * math.min(1, mv / math.max(0.01, skill.mv or 0))
    end
    if heal > 0 and A.heal_swing then A.heal_swing(player, heal) end
    A.unhide(player, state, true)
end

-- SKILL_HIT <id> <guid,...> <hands>: one hit per striking window the start announced (mv split
-- evenly over them), inside the window, with the same
-- weapon still in that hand. Reported units count within the reach (the skill's radius if
-- larger) plus slack and inside its arc; an area skill adds the unfriendly units in its area
-- itself (W.aimed_target: in front it takes neutral beasts as a swing does) and has no target cap. A heal buff (Sacred Blade) heals once per swing.
function W.on_hit(player, state, fields)
    local A, S = souls_api()
    if not A then return end
    local K = A.K
    local id = tonumber(fields[2])
    local s = state.skill
    local now = now_ms()
    if not s or s.id ~= id or s.hit or now - s.at > (s.window_ms or K.SKILL_HIT_WINDOW_MS) then
        return
    end
    if W.MISSILES[id] then return end
    s.hits_left = (s.hits_left or 1) - 1
    s.hit = s.hits_left <= 0
    local skill = W.SKILLS[id]
    -- This window's share of the skill's motion value.
    local mv = s.mv_hit or (skill.mv or 0) / (s.hits or 1)
    local item, row = hand_item(player, s.hand, K)
    if not item or item:GetGUIDLow() ~= s.guid or not row or tonumber(row.skill) ~= id then
        trace("skill %d hit dropped: the weapon changed", id)
        return
    end
    local off = s.hand == "off"
    local area = skill.area
    local radius = area and area[1] or 0
    local half_arc = math.rad(area and area[2] or 360) / 2
    local facing = player:GetO()
    local function in_arc(u)
        return half_arc >= math.pi or A.angle_diff(facing, player:GetAngle(u)) <= half_arc
    end
    local around_r = math.max(K.HIT_REACH_YARDS, radius + 2)
    local around = player:GetUnfriendlyUnitsInRange(around_r) or {}
    local foes = area and W.hostile_keys(player, around_r) or nil
    local hostile = {}
    for _, u in ipairs(around) do hostile[tostring(u:GetGUID())] = u end
    local units, seen = {}, {}
    for text in string.gmatch(fields[3] or "", "[^,]+") do
        local u = hostile[text]
        if u and not seen[text] and u:IsAlive() and #units < K.MAX_TARGETS_REPORTED then
            local reach = math.max(A.melee_reach(player, u), radius) + W.SKILL_REACH_SLACK
            if A.centre_distance(player, u) <= reach and in_arc(u) then
                seen[text] = true
                units[#units + 1] = u
            end
        end
    end
    if area then
        local sok, sel = pcall(function() return player:GetSelection() end)
        local want = sok and sel and tostring(sel:GetGUID()) or nil
        for _, u in ipairs(around) do
            local k = tostring(u:GetGUID())
            if not seen[k] and W.aimed_target(player, u, foes, half_arc, want) and A.centre_distance(player, u) <= radius
                and in_arc(u) then
                seen[k] = true
                units[#units + 1] = u
            end
        end
    end
    if #units == 0 then return end
    table.sort(units, function(a, b) return player:GetDistance(a) < player:GetDistance(b) end)
    local c, cap = A.cleave_of(player, off)
    if not area then
        while #units > cap do table.remove(units) end
    end
    local share = A.shares(units, c)
    local grip = (fields[4] == "2" and A.two_handing_one_hander(player, off)) and K.TWO_HAND_BONUS or 1
    land_units(player, state, A, S, skill, s, units, share, mv, grip, now, s.plain)
end


-- Missiles -----------------------------------------------------------------------------------
-- A ranged Ash flies a missile at what it is aimed at and lands the skill on arrival, through the
-- same path as a SKILL_HIT (attunement, element, stance, crit, status). These skills (and the
-- bursts below) are poses to the client (the catalog row's pose=1): it plays the Ash's own clip,
-- hitless or not, and reports no hit. The missile is a stock
-- 3.3.5 spell whose only effect is a dummy: it deals nothing, and the client draws it from the
-- SMSG_SPELL_GO (no core script or condition uses these ids). `pierce` flies through every unit
-- in the skill's area (its line or cone), nearest first; otherwise it flies at the player's
-- target when that is in the area, else the nearest. `range` is for a skill with no area.
-- `delay_ms`: the press to the clip's own strike, as its TimeAct cues it (the bullet, or the blast
-- effect of one with no bullet; `er_fx/cues.txt`), so the blow lands when the blade is seen to.
W.MISSILES = {
    [36] = { spell = 36507, speed = 20, pierce = true, delay_ms = 1100 },  -- Glintblade Phalanx: a glaive
    [37] = { spell = 43613, speed = 40, pierce = true, delay_ms = 1233 },  -- Ice Spear: a frostbolt missile (Cold Stare)
    [38] = { spell = 2400, speed = 30, delay_ms = 800 },                  -- Glintstone Pebble: a blue spirit (Transfer Power)
    [44] = { spell = 45931, speed = 45, pierce = true, delay_ms = 967 },  -- Storm Blade: a sonic boom
    [45] = { spell = 61129, speed = 35, pierce = true, delay_ms = 1333 },  -- Golden Land: a holy hammer
    [47] = { spell = 26639, speed = 30, range = 25, delay_ms = 1233 },     -- Thunderbolt: a lightning streak
    [51] = { spell = 45931, speed = 45, pierce = true, delay_ms = 1500 },  -- Vacuum Slice: a sonic boom
    [53] = { spell = 61129, speed = 35, pierce = true, delay_ms = 1433 },  -- Sacred Ring of Light: a holy hammer
    [54] = { spell = 66425, speed = 10, pierce = true, delay_ms = 1133 },  -- Blood Blade: a red banish orb
    [56] = { spell = 36507, speed = 20, delay_ms = 1167 },                 -- Spectral Lance: a glaive
    [100] = { spell = 42142, speed = 20, delay_ms = 1800 },                -- Flame Spear: a fire trail (Headless Horseman)
    [96] = { spell = 26639, speed = 30, pierce = true, range = 10, arc = 30, delay_ms = 600 }, -- Blinkbolt: a lightning streak
    -- Bursts (no spell): the Ash's own clip does its damage through bullets (a stomp, a roar, a
    -- glintstone blade), so the server lands it on every unit in the skill's area, `delay_ms`
    -- after the press.
    -- A skill with no area strikes one unit W.BURST_REACH yards ahead (the selection, else the
    -- nearest).
    [6] = { burst = true, delay_ms = 633 },      -- Flame Slash
    [46] = { burst = true, delay_ms = 633 },     -- Flaming Strike
    [79] = { burst = true, delay_ms = 1417 },    -- Troll's Roar
    [39] = { burst = true, delay_ms = 1000 },    -- Bloody Slash
    [49] = { burst = true, delay_ms = 3433 },    -- Carian Grandeur
    [50] = { burst = true, delay_ms = 3567 },    -- Carian Greatsword
    [60] = { burst = true, delay_ms = 700 },    -- Hoarfrost Stomp
    [61] = { burst = true, delay_ms = 733 },    -- Storm Stomp
    [62] = { burst = true, delay_ms = 800 },    -- Kick
    [63] = { burst = true, delay_ms = 1333 },    -- Lightning Ram
    [64] = { burst = true, delay_ms = 1000 },    -- Flame of the Redmanes
    [65] = { burst = true, delay_ms = 1767 },    -- Ground Slam: the landing the client cuts to
    [66] = { burst = true, delay_ms = 2100 },    -- Golden Slam
    [68] = { burst = true, delay_ms = 3733 }, -- Hoarah Loux's Earthshaker
    [78] = { burst = true, speed = 30, delay_ms = 700 },    -- Beast's Roar: a wave at 30 yards a second
    [89] = { burst = true, delay_ms = 2333 },    -- Palm Blast
    [99] = { burst = true, delay_ms = 1433 },    -- Divine Beast Frost Stomp
    [101] = { burst = true, delay_ms = 2933 },   -- Carian Sovereignty
    [102] = { burst = true, delay_ms = 467 },   -- Shriek of Sorrow
    [104] = { burst = true },   -- The Poison Flower Blooms Twice
}
W.BURST_REACH = { 4, 90 }   -- a burst's area when the skill has none: yards, arc degrees

-- Skill effects (owner 2026-12-10: "where is skill effects?"): stock 3.3.5 spells that only show a
-- visual, cast on the player. `cast` flashes once: at a burst's landing, at a buff's press. `aura`
-- glows for the buff's duration (set on the aura and removed on a timer; login clears leftovers).
-- Every one is a DUMMY effect (or a dummy aura) on the caster, with no animation in its kits (it
-- would fight the Ash's clip) and no script, condition or spell fix in AzerothCore.
-- Missiles show their own spell. Unchecked in game: tune here.
-- These are stand-ins: a client that draws the Ashes' own Elden Ring effects says ERFX 1, and
-- for it neither these nor the missile spells are cast (W.on_er_fx).
W.VFX = {
    [49] = { cast = 35426 },  [50] = { cast = 35426 }, [101] = { cast = 35426 }, -- Arcane Explosion Visual
    [60] = { cast = 46925 },  [99] = { cast = 46925 },  -- Chilled Breath
    [61] = { cast = 56495 },  [63] = { cast = 56495 },  -- Lightning Nova
    [64] = { cast = 33002 },                            -- Flame Strike Impact Visual
    [65] = { cast = 54740 },  [68] = { cast = 54740 },  -- Dust Cloud Impact (Bigger)
    [66] = { cast = 57771 },                            -- Holy Nova
    [3] = { aura = 40158 },   [81] = { aura = 40158 },  -- Bulwark, Endure: Visual Shell Shield
    [4] = { aura = 22518 },   [77] = { aura = 22518 }, [80] = { aura = 22518 }, -- the roars: Glowy (Red)
    [10] = { cast = 57771 },  [73] = { cast = 57771 }, [74] = { cast = 57771 }, -- holy blades: Holy Nova
    [72] = { cast = 57771, aura = 51619 },              -- Golden Vow: and a golden shield
    [69] = { aura = 45775 },  [70] = { aura = 45775 },  -- Determination, Resolve: Divine Shield Blue
    [71] = { aura = 56572 },  [85] = { aura = 56572 },  -- Assassin's Gambit, White Shadow's Lure: Dark Aura
    [75] = { aura = 31309 },                            -- Seppuku: Spirit Particles (red, big)
    [76] = { aura = 36113 },                            -- Cragblade: Earthen Soul
}

W.glow_end = {}   -- [player guid low][aura spell] = ms the latest press's glow ends

-- A skill hit's flash on the unit struck, by the skill's element, else its blood or poison (on the
-- strike that builds it up). The unit casts a caster-only visual spell on itself (triggered:
-- nothing else happens). Same rules as W.VFX: dummy effects, no animation, no script in
-- AzerothCore. A physical skill flashes nothing: its hit is the swing.
W.HIT_VFX = {
    [1] = 57771,   -- holy: Holy Nova
    [2] = 33002,   -- fire: Flame Strike Impact Visual
    [3] = 34396,   -- nature (lightning): Zap
    [4] = 32995,   -- frost: Water Elemental Impact Visual
    [6] = 70509,   -- arcane: Blue Explosion
    blood = 36599,  -- Bloody Explosion
    poison = 51929, -- Bloody Explosion (Green)
}

function W.hit_flash(unit, skill, fresh)
    local e = skill.element
    local spell = e and W.HIT_VFX[e.school]
        or (fresh and skill.blood and W.HIT_VFX.blood)
        or (fresh and skill.poison and W.HIT_VFX.poison)
    if not spell then return end
    pcall(function() unit:CastSpell(unit, spell, true) end)
end

-- Players whose client draws the Ashes' own Elden Ring effects, bullets and sounds (the souls
-- script's ERFX verb, from the client's crates/benilla-souls/src/er_fx). For them the stand-ins
-- step aside: no W.VFX cast or glow, no missile spell. Damage, timing and targets are unchanged
-- (the missile spells are dummies; land_units deals the hit on a timer either way).
-- W.HIT_VFX stays: the client has no per-element hit flash on the struck unit yet.
-- Only a client that says ERFX 1 is trusted, and only while it keeps saying so (every 10 s with
-- its MODE announcement): a client built before er_fx never says it, and a relog with one after a
-- disconnect gets the stand-ins back once the last ERFX 1 is W.ER_FX_TTL_S old.
W.er_fx = W.er_fx or {}
W.ER_FX_TTL_S = 25

local function er_fx_live(at)
    return type(at) == "number" and os.time() - at <= W.ER_FX_TTL_S
end

function W.on_er_fx(player, on)
    local low = player:GetGUIDLow()
    local was = er_fx_live(W.er_fx[low])
    W.er_fx[low] = on and os.time() or nil
    if on and not was then
        -- A glow a stand-in left running would sit on top of the client's own effect.
        W.clear_vfx(player)
        trace("player %d draws ER effects: stand-ins off", low)
    elseif was and not on then
        trace("player %d stopped drawing ER effects: stand-ins on", low)
    end
end

-- Whether `player`'s client draws the Ashes' effects itself (and said so lately).
function W.draws_er_fx(player)
    return er_fx_live(W.er_fx[player:GetGUIDLow()])
end

-- Whether the server casts missile `m`'s stand-in spell for `player`: when the client draws no ER
-- effects, or always for a missile marked `always`. No row is: the owner tried the Sonic Boom
-- stand-in on Storm Blade and Vacuum Slice for ER clients and had it removed (2026-12-11).
function W.casts_missile(player, m)
    return m.spell ~= nil and (m.always or not W.draws_er_fx(player))
end

-- Show skill `id`'s effect on `player`; a buff's glow lasts `ms`.
function W.play_vfx(player, id, ms)
    local v = W.VFX[id]
    if not v or W.draws_er_fx(player) then return end
    if v.cast then
        local ok, err = pcall(function() player:CastSpell(player, v.cast, true) end)
        if not ok then trace("effect %d of skill %d failed: %s", v.cast, id, tostring(err)) end
    end
    if v.aura and ms and ms > 0 then
        local ok, aura = pcall(function() return player:AddAura(v.aura, player) end)
        if not ok then
            trace("glow %d of skill %d failed: %s", v.aura, id, tostring(aura))
            return
        end
        if type(aura) == "userdata" or type(aura) == "table" then
            pcall(function() aura:SetMaxDuration(ms); aura:SetDuration(ms) end)
        end
        -- A press again refreshes the glow: only the latest press's timer takes it off.
        local pguid, spell, low = player:GetGUID(), v.aura, player:GetGUIDLow()
        W.glow_end[low] = W.glow_end[low] or {}
        local ends = now_ms() + ms
        W.glow_end[low][spell] = ends
        CreateLuaEvent(function()
            local mine = W.glow_end[low]
            if not mine or mine[spell] ~= ends then return end
            mine[spell] = nil
            local p = GetPlayerByGUID(pguid)
            if p then pcall(function() p:RemoveAura(spell) end) end
        end, ms, 1)
    end
end

-- Login: drop any glow a logout kept past its timer.
function W.clear_vfx(player)
    for _, v in pairs(W.VFX) do
        if v.aura then pcall(function() player:RemoveAura(v.aura) end) end
    end
end

-- A script reload drops every pending timer, so a glow would stay forever: clear them on load.
if type(GetPlayersInWorld) == "function" then
    for _, p in ipairs(GetPlayersInWorld() or {}) do W.clear_vfx(p) end
end
W.MISSILE_DELAY_MS = 700     -- how long after the press a missile with no delay_ms leaves
W.MISSILE_ARC = 90           -- a skill with no area aims inside this arc (degrees)
W.MISSILE_HALF_WIDTH = 1.5   -- a piercing missile also strikes this far (yards) off its line

-- The units a missile skill flies at, nearest first: unfriendly ones the skill may strike
-- (W.aimed_target), inside its area (or `range` and W.MISSILE_ARC), in line of sight.
function W.missile_targets(player, A, skill, m)
    local area = skill.area or (m.burst and W.BURST_REACH) or nil
    local range = m.range or (area and area[1]) or 20
    local half_arc = math.rad(m.arc or (area and area[2]) or W.MISSILE_ARC) / 2
    local facing = player:GetO()
    local list = {}
    local foes = W.hostile_keys(player, range)
    local ok, sel = pcall(function() return player:GetSelection() end)
    local want = ok and sel and tostring(sel:GetGUID()) or nil
    -- A line is as wide as the blade from the start, where its cone is still a sliver.
    local function in_line(u, far)
        local off = A.angle_diff(facing, player:GetAngle(u))
        return off <= half_arc
            or (m.pierce and off < math.pi / 2 and far * math.sin(off) <= W.MISSILE_HALF_WIDTH)
    end
    for _, u in ipairs(player:GetUnfriendlyUnitsInRange(range) or {}) do
        local far = A.centre_distance(player, u)
        if far <= range and in_line(u, far) and W.aimed_target(player, u, foes, half_arc, want) then
            local ok, seen = pcall(function() return player:IsWithinLoS(u) end)
            if not ok or seen ~= false then list[#list + 1] = u end
        end
    end
    table.sort(list, function(a, b) return player:GetDistance(a) < player:GetDistance(b) end)
    -- A burst with an area strikes all of it; one with none (Kick, Palm Blast) is a single blow.
    if m.pierce or (m.burst and skill.area) or #list <= 1 then return list end
    for _, u in ipairs(list) do
        if tostring(u:GetGUID()) == want then return { u } end
    end
    return { list[1] }
end

W.MARKER_ENTRY = 12999   -- World Invisible Trigger: no AI, no script, unselectable, invisible
W.MARKER_MS = 3000       -- the marker despawns this long after it is placed

-- A missile with nothing in its line flies at an invisible marker placed at its full range ahead,
-- so the player sees it leave (it strikes nothing). The range is the missile's or the area's.
function W.fly_empty(player, skill, m)
    local range = m.range or (skill.area and skill.area[1]) or 20
    local o = player:GetO()
    local x, y, z = player:GetX() + math.cos(o) * range, player:GetY() + math.sin(o) * range,
        player:GetZ() + 1
    local ok, marker = pcall(function()
        return player:SpawnCreature(W.MARKER_ENTRY, x, y, z, o, 3, W.MARKER_MS)
    end)
    if not ok or not marker then
        trace("no marker for the empty %s missile: %s", skill.key, tostring(marker))
        return
    end
    pcall(function() player:CastSpell(marker, m.spell, true) end)
end

-- The blows a press of skill `id` lands on the server: its W.PLAYS press, else the one blow of its
-- W.MISSILES row, else none.
function W.press_blows(id)
    local play, m = W.PLAYS[id], W.MISSILES[id]
    if play and play.press then return play.press end
    return m and { { at = m.delay_ms or W.MISSILE_DELAY_MS, fly = true } } or nil
end

-- When the last of `blows` lands, 0 with none.
function W.last_blow(blows)
    local last = 0
    for _, b in ipairs(blows or {}) do last = math.max(last, b.at) end
    return last
end

-- Drag `u` to the player (Gravitas): a creature only, never a boss or a rooted one.
W.PULL_SPEED, W.PULL_LIFT, W.PULL_STOP = 16, 4, 3
function W.pull(player, u)
    local ok, err = pcall(function()
        if u:GetTypeId() ~= 3 or not u:IsAlive() then return end
        if u:IsWorldBoss() or u:IsDungeonBoss() or u:IsRooted() then return end
        local x, y = player:GetX(), player:GetY()
        local dx, dy = u:GetX() - x, u:GetY() - y
        local far = math.sqrt(dx * dx + dy * dy)
        if far <= W.PULL_STOP + 0.5 then return end
        u:MoveJump(x + dx / far * W.PULL_STOP, y + dy / far * W.PULL_STOP, player:GetZ(),
            W.PULL_SPEED, W.PULL_LIFT)
    end)
    if not ok then trace("pull failed: %s", tostring(err)) end
end

-- Land one blow of skill `id` now (`blow`, W.PLAYS; the skill's own W.MISSILES shot when nil): the
-- same weapon must still be in that hand. Each unit is struck when the missile reaches it
-- (distance / speed).
function W.launch_missile(player, state, id, s, blow)
    local A, S = souls_api()
    if not A then return end
    blow = blow or { fly = true }
    local skill = W.SKILLS[id]
    local m = blow.fly and W.MISSILES[id] or { burst = true }
    if blow.area then skill = setmetatable({ area = blow.area }, { __index = skill }) end
    local mv = blow.mv or skill.mv or 0
    local item, row = hand_item(player, s.hand, A.K)
    if not item or item:GetGUIDLow() ~= s.guid or not row or tonumber(row.skill) ~= id then
        trace("skill %d missile dropped: the weapon changed", id)
        return
    end
    -- A burst shows its effect whether or not anything stands in it.
    if m.burst and not blow.plain then W.play_vfx(player, id) end
    local units = W.missile_targets(player, A, skill, m)
    if #units == 0 then
        -- As in Elden Ring, the projectile flies anyway: at a marker at its full range.
        if W.casts_missile(player, m) then W.fly_empty(player, skill, m) end
        trace("%s (%d): the missile found nothing to fly at", skill.name, id)
        return
    end
    local c = A.cleave_of(player, s.hand == "off")
    local share = A.shares(units, c)
    local pguid = player:GetGUID()
    -- The client flies the Ash's own Elden Ring bullet when it draws ER effects.
    local stand_in = W.casts_missile(player, m)
    for i, u in ipairs(units) do
        if stand_in then
            local ok, err = pcall(function() player:CastSpell(u, m.spell, true) end)
            if not ok then trace("missile %d at %s failed: %s", m.spell, tostring(u:GetGUID()), tostring(err)) end
        end
        local uguid, part = u:GetGUID(), share[i]
        local flight = m.speed and math.max(1, math.floor(A.centre_distance(player, u) / m.speed * 1000)) or 1
        CreateLuaEvent(function()
            local p = GetPlayerByGUID(pguid)
            local map = p and p:GetMap()
            local target = map and map:GetWorldObject(uguid)
            if target and target:IsAlive() then
                local done, why = pcall(land_units, p, state, A, S, skill, s, { target }, { part },
                    mv, 1, now_ms(), blow.plain)
                if not done then trace("missile of %s landed badly: %s", skill.key, tostring(why)) end
                if blow.pull then W.pull(p, target) end
            end
        end, flight, 1)
    end
    trace("%s (%d): %s at %d unit(s)", skill.name, id, m.spell and ("missile " .. m.spell) or "burst", #units)
end

-- Land `blows` (nil: none) of the running skill `s`, each its `at` after `wait` ms from now, the
-- player found again by guid. A tap (s.token) or another press drops what has not landed yet.
function W.schedule_blows(player, state, id, s, blows, wait)
    if not blows then return end
    local pguid, token = player:GetGUID(), s.token
    s.window_ms = math.max(s.window_ms or 0, W.last_blow(blows) + W.FOLLOW_WAIT_MS + 1000)
    for _, blow in ipairs(blows) do
        CreateLuaEvent(function()
            if state.skill ~= s or s.token ~= token then return end
            local p = GetPlayerByGUID(pguid)
            if p and p:IsInWorld() and p:IsAlive() then
                local ok, err = pcall(W.launch_missile, p, state, id, s, blow)
                if not ok then trace("blow of skill %d failed: %s", id, tostring(err)) end
            end
        end, math.max(1, wait + blow.at), 1)
    end
end

-- Rolls ------------------------------------------------------------------------------------

function W.fits(skill_id, group)
    local s = W.SKILLS[skill_id]
    return s ~= nil and group ~= nil and s.groups[group] == true
end

local function candidates(group, kind)
    local list = {}
    for id = 1, #W.SKILLS do
        local s = W.SKILLS[id]
        if s.kind == kind and s.groups[group] then list[#list + 1] = id end
    end
    return list
end

-- named true forces a named skill; otherwise common 95 % and named 5 %. 0 if nothing fits.
function W.roll_skill(group, named)
    local kind = (named or math.random() < 0.05) and "named" or "common"
    local list = candidates(group, kind)
    if #list == 0 then
        list = candidates(group, kind == "named" and "common" or "named")
    end
    if #list == 0 then return 0 end
    return list[math.random(#list)]
end

-- Standard 60 %, Heavy, Keen and Quality 11.67 % each, the seven named ones 5 % in all.
function W.roll_attunement()
    local r = math.random() * 100
    local each = 11.67
    if r < each then return 1 end
    if r < each * 2 then return 2 end
    if r < each * 3 then return 3 end
    r = r - each * 3
    if r < 5 then return 4 + math.min(6, math.floor(r / (5 / 7))) end
    return 0
end

-- Hook: the movesets script calls it before inserting a new row. -----------------------------
-- Every new weapon rolls here the same way, looted, bought or crafted (the store event rolls it
-- before anything says where it came from); a boss's forced named skill comes on the loot event.

rw_weapon_traits_on_roll = rw_weapon_traits_on_roll or {}
rw_weapon_traits_on_roll.weapon_skills = function(player, item, row, origin)
    local group = rw_weapon_group and rw_weapon_group(item)
    if not group then return end
    if item.GetGUIDLow then W.forget_miss(item:GetGUIDLow()) end
    row.skill = W.roll_skill(group, false)
    row.attunement = W.roll_attunement()
end

-- Catalog rows ------------------------------------------------------------------------------

-- Every skill and attunement to the client (login and level up).
function W.send_catalog(player)
    if type(rw_native_send_row) ~= "function" then return end
    for id = 1, #W.SKILLS do
        local s = W.SKILLS[id]
        local pose = ((s.buff and s.mv == 0) or W.MISSILES[id] or s.parry) and "1" or "0"
        rw_native_send_row(player, "weapon_skill", id, { { "name", s.name }, { "clip", W.skill_clips(id) },
            { "cd", W.COOLDOWNS and s.cd_ms or 0 }, { "desc", s.desc }, { "kind", s.kind }, { "pose", pose },
            { "stance", s.stance_art and "1" or "0" } })
    end
    for id = 0, 10 do
        local a = W.ATTUNEMENTS[id]
        rw_native_send_row(player, "weapon_attunement", id, { { "name", a.name }, { "desc", a.desc } })
    end
end

-- Rows ----------------------------------------------------------------------------------------

local EV_LOGIN, EV_KILL, EV_LEVEL, EV_EQUIP, EV_LOOT = 3, 7, 13, 29, 32
local STONE_SKILL, STONE_ATTUNEMENT = 861022, 861023
local ORIGIN_STONE = 2

-- A quoted SQL string of moveset text: the movesets script's own rule (letters, digits, - : ,).
local function sql_text(text)
    return "'" .. string.gsub(tostring(text or ""), "[^%w%-:,]", "") .. "'"
end

-- Writes the row and keeps the movesets script's cached row in step.
local function write_row(row)
    CharDBExecute(string.format("REPLACE INTO rw_weapon_traits (item_guid, moveset, moves, origin, skill,"
        .. " attunement) VALUES (%d, %s, %s, %d, %d, %d)", row.item_guid, sql_text(row.moveset),
        sql_text(row.moves), row.origin or 0, row.skill or 0, row.attunement or 0))
    W.forget_miss(row.item_guid)
    local cached = type(rw_weapon_traits) == "function" and rw_weapon_traits(row.item_guid) or nil
    if cached and cached ~= row then
        cached.moveset, cached.moves, cached.origin = row.moveset, row.moves, row.origin
        cached.skill, cached.attunement = row.skill, row.attunement
    end
end
W.write_row = write_row

-- A named stone: kind "skill" or "attunement". Returns the item, nil when it was not added.
function W.give_named_stone(player, kind, id)
    local entry = kind == "skill" and STONE_SKILL or STONE_ATTUNEMENT
    local item = player:AddItem(entry, 1)
    if not item then return nil end
    local row = { item_guid = item:GetGUIDLow(), moveset = "", moves = "", origin = ORIGIN_STONE,
        skill = kind == "skill" and id or 0, attunement = kind == "attunement" and id or 0 }
    write_row(row)
    -- The REPLACE is async: keep the row here until the stone is used or the script reloads.
    W.stone_rows[row.item_guid] = row
    if type(rw_native_send_row) == "function" then
        local fields = { { "moveset", "" }, { "moves", "" } }
        if row.skill ~= 0 then fields[#fields + 1] = { "skill", row.skill } end
        if row.attunement ~= 0 then fields[#fields + 1] = { "attunement", row.attunement } end
        rw_native_send_row(player, "weapon_traits", row.item_guid, fields)
    end
    return item
end

W.stone_rows = {}

local MAIL_STATIONERY_DEFAULT = 41

-- A named stone that must arrive (a paid lead): into the bags, or by mail when they are full.
-- ALE's SendMail returns the mailed item's guid low, so its row is written like a bag stone's.
-- Returns "bags", "mail", or nil when neither worked.
function W.deliver_named_stone(player, kind, id, from)
    if W.give_named_stone(player, kind, id) then return "bags" end
    if type(SendMail) ~= "function" then return nil end
    local entry = kind == "skill" and STONE_SKILL or STONE_ATTUNEMENT
    local ok, guid = pcall(SendMail, from or "Stone-lore", "Your bags were full, so the stone came by mail.",
        player:GetGUIDLow(), 0, MAIL_STATIONERY_DEFAULT, 0, 0, 0, entry, 1)
    guid = ok and tonumber(guid) or nil
    if not guid or guid == 0 then
        trace("mailing a %s:%d stone to %d failed: %s", kind, id, player:GetGUIDLow(), tostring(ok and "no item guid" or guid))
        return nil
    end
    local row = { item_guid = guid, moveset = "", moves = "", origin = ORIGIN_STONE,
        skill = kind == "skill" and id or 0, attunement = kind == "attunement" and id or 0 }
    write_row(row)
    W.stone_rows[guid] = row
    if type(rw_native_send_row) == "function" then
        local fields = { { "moveset", "" }, { "moves", "" } }
        if row.skill ~= 0 then fields[#fields + 1] = { "skill", row.skill } end
        if row.attunement ~= 0 then fields[#fields + 1] = { "attunement", row.attunement } end
        rw_native_send_row(player, "weapon_traits", guid, fields)
    end
    return "mail"
end

-- A stone's row: the cache first (the REPLACE may not have landed), then the movesets script's.
function W.stone_row(guid)
    return W.stone_rows[guid] or (type(rw_weapon_traits) == "function" and rw_weapon_traits(guid)) or nil
end

-- A grouped weapon with a moveset and no skill yet is rolled, saved and resent.
local function backfill(player, item)
    if type(rw_weapon_group) ~= "function" or type(rw_weapon_traits) ~= "function" then return end
    local group = rw_weapon_group(item)
    if not group then return end
    local row = rw_weapon_traits(item:GetGUIDLow())
    if not row or (row.moveset or "") == "" or (tonumber(row.skill) or 0) ~= 0 then return end
    row.skill = W.roll_skill(group, false)
    row.attunement = W.roll_attunement()
    write_row(row)
    rw_weapon_traits_send(player, item)
end

-- Everything the player holds: worn, backpack, bags, bank, bank bags.
local function each_item(player, fn)
    local function at(bag, slot)
        local item = player:GetItemByPos(bag, slot)
        if item then fn(item) end
    end
    for slot = 0, 66 do at(255, slot) end
    for _, range in ipairs({ { 19, 22 }, { 67, 73 } }) do
        for bag = range[1], range[2] do
            local b = player:GetItemByPos(255, bag)
            if b and b:IsBag() then
                for slot = 0, b:GetBagSize() - 1 do at(bag, slot) end
            end
        end
    end
end

local function on_login(_, player)
    W.clear_vfx(player)
    local pguid = player:GetGUID()
    -- Half a second later: the movesets login handler has loaded and rolled the rows by then.
    CreateLuaEvent(function()
        local p = type(GetPlayerByGUID) == "function" and GetPlayerByGUID(pguid) or player
        if not p then return end
        W.send_catalog(p)
        each_item(p, function(item) backfill(p, item) end)
    end, 500, 1)
end

-- Stone pool keys whose types contain the creature type, sorted for a stable pick.
local function pools_for(ctype)
    local keys = {}
    for key, pool in pairs(W.STONE_POOLS) do
        for _, t in ipairs(pool.types) do
            if t == ctype then keys[#keys + 1] = key break end
        end
    end
    table.sort(keys)
    return keys
end

-- The promoted tier of a killed creature ("rare", "elite", "boss", "minion"), or nil. The bosses
-- script forgets a promotion in its own kill handler and keeps it as the spoils' `promoted`, so
-- either order of the two handlers finds it.
local function promoted_tier(killed)
    local B = RUSTWRATH_SOULS_BOSSES
    if type(B) ~= "table" then return nil end
    local ck = tostring(killed:GetGUID())
    local p = type(B.promoted) == "table" and B.promoted[ck] or nil
    if type(p) == "table" and p.tier then return p.tier end
    if type(B.killed) == "function" then
        local s = B.killed(ck)
        if type(s) == "table" and s.promoted then return s.promoted end
    end
    return nil
end

-- A named stone's chance from a creature of `tier`: none unpromoted or an escort.
function W.drop_chance(tier)
    if tier == "boss" then return K.DROP_BOSS end
    if tier and tier ~= "minion" then return K.DROP_ELITE end
    return 0
end

local function on_kill(_, player, killed)
    if not killed then return end
    local tier = promoted_tier(killed)
    if tier == "boss" then W.recent_promoted_kill[player:GetGUIDLow()] = os.time() end
    local chance = W.drop_chance(tier)
    if chance <= 0 or math.random() >= chance then return end
    local keys = pools_for(killed:GetCreatureType())
    if #keys == 0 then return end
    local kind, id = string.match(keys[math.random(#keys)], "^(%a+):(%d+)$")
    id = tonumber(id)
    if not kind or not id then return end
    -- Into the bags, or by mail when they are full: a boss's stone is never lost.
    local where = W.deliver_named_stone(player, kind, id, "Stone-lore")
    if where then
        local name = kind == "skill" and W.SKILLS[id].name or W.ATTUNEMENTS[id].name
        player:SendBroadcastMessage("You found a " .. name .. " "
            .. (kind == "skill" and "Skill" or "Attunement") .. " Stone"
            .. (where == "mail" and "; your bags were full, so it was sent to your mailbox." or "."))
    end
end

-- Ruling J: the first weapon looted within K.NAMED_WINDOW_S of a boss-tier kill rolls a named
-- skill (its attunement stays). Only the loot event does this, so a vendor purchase or a craft in
-- that window rolls as usual. The window closes on that roll.
local function on_loot(_, player, item)
    if not item or not player then return end
    local low = player:GetGUIDLow()
    local t = W.recent_promoted_kill[low]
    if not t then return end
    if os.time() - t > K.NAMED_WINDOW_S then
        W.recent_promoted_kill[low] = nil
        return
    end
    local group = type(rw_weapon_group) == "function" and rw_weapon_group(item)
    if not group or type(rw_weapon_traits) ~= "function" then return end
    local row = rw_weapon_traits(item:GetGUIDLow())
    if not row or tonumber(row.origin) == ORIGIN_STONE or (row.moveset or "") == "" then return end
    local skill = W.roll_skill(group, true)
    if skill == 0 then return end
    W.recent_promoted_kill[low] = nil
    row.skill = skill
    write_row(row)
    if type(rw_weapon_traits_send) == "function" then rw_weapon_traits_send(player, item) end
    trace("boss loot %d rolled named skill %d for %d", item:GetGUIDLow(), skill, low)
end

local function guarded(name, fn)
    return function(...)
        local ok, err = pcall(fn, ...)
        if not ok then trace("%s failed: %s", name, tostring(err)) end
        return nil
    end
end

RegisterPlayerEvent(EV_LOGIN, guarded("login", on_login))
RegisterPlayerEvent(EV_LOOT, guarded("loot", on_loot))
RegisterPlayerEvent(EV_LEVEL, guarded("level", function(_, player) W.send_catalog(player) end))
RegisterPlayerEvent(EV_EQUIP, guarded("equip", function(_, player, item)
    if item then backfill(player, item) end
end))
RegisterPlayerEvent(EV_KILL, guarded("kill", on_kill))

-- Stone items, their use menu and vendors -------------------------------------------------------

local COMMON_SKILL, COMMON_ATTUNE = 861020, 861021
local STONE_SPELL = 18282               -- stock "Dummy Spell": makes the item usable; the use returns false
local STONE_SELL_PRICE = 0              -- no stone sells (extraction is free: a price would mint gold)
local MENU_ID, NPC_TEXT = 920720, 1
local EV_LOGOUT, EV_ITEM_ON_USE, EV_GOSSIP_SELECT = 4, 2, 2
local SLOT_MAIN, SLOT_OFF = 15, 16
local S_HAND, S_OPTION, S_CONFIRM, S_CANCEL, S_PAGE, S_COMBINE = 1, 2, 3, 4, 5, 6
-- AzerothCore asserts on more than 32 gossip items (GOSSIP_MAX_MENU_ITEMS); the client scrolls any
-- number. A page leaves room for its "More" and "Cancel" items.
local OPTION_PAGE = 30

local STONES = {
    [COMMON_SKILL] = { name = "Common Skill Stone", display = 6851, quality = 2, stack = 20,
        buy = 50000, kind = "skill", named = false,
        desc = "Use: choose a common skill for a wielded weapon." },
    [COMMON_ATTUNE] = { name = "Common Attunement Stone", display = 6851, quality = 2, stack = 20,
        buy = 20000, kind = "attunement", named = false,
        desc = "Use: choose a common attunement for a wielded weapon." },
    [STONE_SKILL] = { name = "Skill Stone", display = 7393, quality = 3, stack = 1, buy = 0,
        kind = "skill", named = true, desc = "Use: teach a wielded weapon the skill this stone holds." },
    [STONE_ATTUNEMENT] = { name = "Attunement Stone", display = 6496, quality = 3, stack = 1, buy = 0,
        kind = "attunement", named = true,
        desc = "Use: give a wielded weapon the attunement this stone holds." },
}

local PENDING = {}   -- [player guid low] = { entry, stone (guid low), kind, named, hand, weapon, group, id }

local function say(player, text)
    player:SendBroadcastMessage("|cffd0a060Stone:|r " .. text)
end

local function hand_weapon(player, slot)
    local item = player:GetItemByPos(255, slot)
    local group = item and type(rw_weapon_group) == "function" and rw_weapon_group(item)
    if group then return item, group end
    return nil
end

local function entry_name(kind, id)
    local t = kind == "skill" and W.SKILLS[id] or W.ATTUNEMENTS[id]
    return t and t.name or tostring(id)
end

-- The stone item by guid in the bags, or nil.
local function find_stone(player, p)
    if player.GetItemByGUID and p.guid then
        local ok, item = pcall(player.GetItemByGUID, player, p.guid)
        if ok and item and item:GetGUIDLow() == p.stone then return item end
    end
    local found
    each_item(player, function(item)
        if not found and item:GetGUIDLow() == p.stone then found = item end
    end)
    return found
end

local function show_hands(player, p)
    player:GossipClearMenu()
    for _, hand in ipairs({ { SLOT_MAIN, "Main hand" }, { SLOT_OFF, "Off hand" } }) do
        local item = hand_weapon(player, hand[1])
        if item then
            player:GossipMenuAddItem(3, string.format("%s: %s", hand[2], item:GetName()), S_HAND, hand[1])
        end
    end
    -- Spare common skill stones combine into a named one (rustwrath_stone_combine.lua).
    if p.entry == COMMON_SKILL and type(RUSTWRATH_STONE_COMBINE) == "table" then
        player:GossipMenuAddItem(3, RUSTWRATH_STONE_COMBINE.label(player, COMMON_SKILL), S_COMBINE, 0)
    end
    player:GossipMenuAddItem(0, "Close", S_CANCEL, 0)
    player:GossipSendMenu(NPC_TEXT, player, MENU_ID)
end

local function show_options(player, p, page)
    player:GossipClearMenu()
    if p.kind == "skill" then
        local ids = {}
        for id = 1, #W.SKILLS do
            local s = W.SKILLS[id]
            if s.kind == "common" and W.fits(id, p.group) then ids[#ids + 1] = id end
        end
        local pages = math.max(1, math.ceil(#ids / OPTION_PAGE))
        page = math.max(0, math.min(math.floor(tonumber(page) or 0), pages - 1))
        for i = page * OPTION_PAGE + 1, math.min(#ids, (page + 1) * OPTION_PAGE) do
            local s = W.SKILLS[ids[i]]
            local text = s.name .. ": " .. s.desc   -- whole: gossip rows wrap long labels
            player:GossipMenuAddItem(3, text, S_OPTION, ids[i])
        end
        if page + 1 < pages then
            player:GossipMenuAddItem(0, string.format("More skills (%d/%d)", page + 2, pages), S_PAGE, page + 1)
        elseif pages > 1 then
            player:GossipMenuAddItem(0, string.format("First skills (1/%d)", pages), S_PAGE, 0)
        end
    else
        for id = 1, 3 do
            player:GossipMenuAddItem(3, W.ATTUNEMENTS[id].name .. ": " .. W.ATTUNEMENTS[id].desc,
                S_OPTION, id)
        end
    end
    player:GossipMenuAddItem(0, "Cancel", S_CANCEL, 0)
    player:GossipSendMenu(NPC_TEXT, player, MENU_ID)
end

local function show_confirm(player, p)
    player:GossipClearMenu()
    player:GossipMenuAddItem(6, string.format("Confirm: %s (%d) (uses one stone)",
        entry_name(p.kind, p.id), p.id), S_CONFIRM, 0)
    player:GossipMenuAddItem(0, "Cancel", S_CANCEL, 0)
    player:GossipSendMenu(NPC_TEXT, player, MENU_ID)
end

-- Why the stone cannot go on the weapon, or nil.
local function misfit(p)
    if p.kind == "skill" and not W.fits(p.id, p.group) then
        return "that weapon cannot carry " .. entry_name("skill", p.id) .. "."
    end
    return nil
end

function W.open_stone(player, stone)
    local def = STONES[stone:GetEntry()]
    if not def then return end
    local p = { entry = stone:GetEntry(), stone = stone:GetGUIDLow(), kind = def.kind, named = def.named }
    if stone.GetGUID then p.guid = stone:GetGUID() end
    if def.named then
        local row = W.stone_row(p.stone)
        p.id = row and tonumber(def.kind == "skill" and row.skill or row.attunement) or 0
        if p.id == 0 then
            say(player, "this stone holds nothing.")
            return
        end
    end
    PENDING[player:GetGUIDLow()] = p
    show_hands(player, p)
end

local function confirm(player, p)
    local stone = find_stone(player, p)
    if not stone then
        say(player, "the stone is no longer in your bags; nothing changed.")
        return
    end
    local weapon, group = hand_weapon(player, p.hand)
    if not weapon or weapon:GetGUIDLow() ~= p.weapon then
        say(player, "the weapon is no longer in that hand; nothing changed.")
        return
    end
    p.group = group
    local why = misfit(p)
    if why then say(player, why) return end
    local row = type(rw_weapon_traits) == "function" and rw_weapon_traits(p.weapon) or nil
    if not row then
        say(player, "that weapon has no traits yet; nothing changed.")
        return
    end
    -- The stone goes first: if it cannot be taken, nothing is written.
    local removed, err = pcall(player.RemoveItem, player, stone, 1)
    if not removed then
        trace("stone %d not taken: %s", p.stone, tostring(err))
        say(player, "the stone could not be used; nothing changed.")
        return
    end
    if p.kind == "skill" then row.skill = p.id else row.attunement = p.id end
    write_row(row)
    if p.named then
        CharDBExecute("DELETE FROM rw_weapon_traits WHERE item_guid = " .. p.stone)
        W.stone_rows[p.stone] = nil
    end
    if type(rw_weapon_traits_send) == "function" then rw_weapon_traits_send(player, weapon) end
    say(player, string.format("%s now carries %s.", weapon:GetName(), entry_name(p.kind, p.id)))
end

function W.stone_select(player, sender, intid)
    local low = player:GetGUIDLow()
    local p = PENDING[low]
    if sender == S_CANCEL or not p then
        PENDING[low] = nil
        player:GossipComplete()
        return
    end
    if sender == S_COMBINE then
        PENDING[low] = nil
        if p.entry == COMMON_SKILL and type(RUSTWRATH_STONE_COMBINE) == "table" then
            RUSTWRATH_STONE_COMBINE.open(player, COMMON_SKILL)
        else
            player:GossipComplete()
        end
    elseif sender == S_HAND then
        -- Only the two hands: a forged intid could name any bag slot.
        local weapon, group
        if intid == SLOT_MAIN or intid == SLOT_OFF then weapon, group = hand_weapon(player, intid) end
        if not weapon then
            say(player, "there is no suitable weapon in that hand.")
            PENDING[low] = nil
            player:GossipComplete()
            return
        end
        p.hand, p.weapon, p.group = intid, weapon:GetGUIDLow(), group
        if p.named then
            local why = misfit(p)
            if why then
                say(player, why)
                PENDING[low] = nil
                player:GossipComplete()
                return
            end
            show_confirm(player, p)
        else
            show_options(player, p)
        end
    elseif sender == S_OPTION then
        local ok
        if p.named or not p.hand then
            ok = false   -- a named stone holds its own id; an option comes after the hand
        elseif p.kind == "skill" then
            ok = W.SKILLS[intid] and W.SKILLS[intid].kind == "common" and W.fits(intid, p.group)
        else
            ok = intid >= 1 and intid <= 3
        end
        if not ok then
            PENDING[low] = nil
            player:GossipComplete()
            return
        end
        p.id = intid
        show_confirm(player, p)
    elseif sender == S_PAGE then
        -- Paging is only for a common stone's options, after the hand.
        if p.named or not p.hand then
            PENDING[low] = nil
            player:GossipComplete()
            return
        end
        show_options(player, p, intid)
    elseif sender == S_CONFIRM then
        PENDING[low] = nil
        player:GossipComplete()
        -- A forged confirm before the hand (or, for a common stone, the option) does nothing.
        if not p.hand or not p.weapon or (tonumber(p.id) or 0) == 0 then return end
        confirm(player, p)
    end
end

local function ensure_items()
    if type(WorldDBQuery) ~= "function" then return nil, "no world database" end
    for entry, d in pairs(STONES) do
        if not WorldDBQuery("SELECT 1 FROM `item_template` WHERE `entry` = " .. entry) then
            WorldDBQuery(string.format("INSERT INTO `item_template` (`entry`, `class`, `subclass`,"
                .. " `SoundOverrideSubclass`, `name`, `displayid`, `Quality`, `BuyCount`, `BuyPrice`,"
                .. " `SellPrice`, `InventoryType`, `AllowableClass`, `AllowableRace`, `ItemLevel`,"
                .. " `maxcount`, `stackable`, `bonding`, `description`, `Material`, `spellid_1`,"
                .. " `spelltrigger_1`, `spellcharges_1`, `spellcooldown_1`, `spellcategory_1`,"
                .. " `spellcategorycooldown_1`) VALUES (%d, 0, 8, -1, '%s', %d, %d, 1, %d, %d, 0, -1, -1,"
                .. " 1, 0, %d, 0, '%s', 4, %d, 0, 0, -1, 0, -1)", entry, d.name, d.display, d.quality,
                d.buy, STONE_SELL_PRICE, d.stack, d.desc, STONE_SPELL))
        end
    end
    -- No stone sells to a vendor: extraction is free, so a sell price would mint gold. The rows an
    -- earlier load inserted (1 g for a named stone) are fixed here and reloaded live.
    local ids = {}
    for entry in pairs(STONES) do ids[#ids + 1] = entry end
    table.sort(ids)
    WorldDBQuery(string.format("UPDATE `item_template` SET `SellPrice` = %d WHERE `entry` IN (%s)",
        STONE_SELL_PRICE, table.concat(ids, ", ")))
    if type(rw_native_apply) ~= "function" then return nil, "the rw_native bridge is not loaded" end
    for _, entry in ipairs(ids) do
        local ok, why = rw_native_apply("item_template", entry)
        if not ok then return nil, tostring(why) end
    end
    return true
end

-- The same weapon merchants as the movesets script's stone.
local function stock_vendors()
    local q = WorldDBQuery("SELECT DISTINCT ct.`entry` FROM `creature_template` ct JOIN `creature` c"
        .. " ON c.`id1` = ct.`entry` WHERE ct.`subname` LIKE '%Weapon%' AND (ct.`npcflag` & 128) <> 0")
    local n = 0
    if q then
        repeat
            local entry = q:GetUInt32(0)
            for _, item in ipairs({ COMMON_SKILL, COMMON_ATTUNE }) do
                VendorRemoveItem(entry, item)
                AddVendorItem(entry, item, 0, 0, 0)
            end
            n = n + 1
        until not q:NextRow()
    end
    return n
end

local function start_stones()
    local ok, why = ensure_items()
    if not ok then
        trace("loaded without the stones: %s", tostring(why))
        return
    end
    for entry in pairs(STONES) do
        RegisterItemEvent(entry, EV_ITEM_ON_USE, function(_, player, item)
            local pok, err = pcall(W.open_stone, player, item)
            if not pok then trace("stone menu failed: %s", tostring(err)) end
            return false -- no cast: the spell only makes the item usable
        end)
    end
    trace("stones loaded; sold by %d weapon merchants", stock_vendors())
end

if type(RegisterPlayerGossipEvent) == "function" then
    RegisterPlayerGossipEvent(MENU_ID, EV_GOSSIP_SELECT, guarded("stone menu", function(_, player, _, sender, intid)
        W.stone_select(player, sender, intid)
    end))
end
-- Stone-lore NPC ------------------------------------------------------------------------------
-- A stock humanoid ("Loreseeker Dibbs", 20369: faction 35, npcflag 0, no AI, no script, no quests,
-- no stock spawns) stands LORE_STEP_YARDS to the right of each wanted-board innkeeper, spawned once
-- with save. The gossip flag is set at runtime after each spawn and on its ON_SPAWN event. Menu
-- 920721: ask about a named stone (and post a lead with the bounties script), extract the stones
-- from a bag weapon, buy the common stones.

local LORE_ENTRY, LORE_MENU = 20369, 920721
local LORE_STEP_YARDS, LORE_SAME_YARDS = 4, 6
-- The bounties script's K.BOARD_INNKEEPERS when it is loaded (RUSTWRATH_SOULS_BOUNTIES
-- .BOARD_INNKEEPERS); this copy when it is not (either script may load first).
local LORE_INNKEEPERS_COPY = { 6740, 295, 1247, 5111, 6735, 6736, 6929, 6928, 6747, 6746, 5688, 6741 }
local function lore_innkeepers()
    local B = RUSTWRATH_SOULS_BOUNTIES
    local list = type(B) == "table" and B.BOARD_INNKEEPERS
    if type(list) == "table" and #list > 0 then return list end
    return LORE_INNKEEPERS_COPY
end
local LORE_FEE = 20                     -- a lead costs level^2 x this, in copper
local NPC_FLAG_GOSSIP, SPAWN_CREATURE, EV_CREATURE_SPAWN = 1, 1, 5
local L_MAIN, L_ASK, L_POOL, L_LEAD, L_EXTRACT, L_PICK, L_CONFIRM, L_BUY, L_CLOSE = 1, 2, 3, 4, 5, 6, 7, 8, 9
local LORE_LIST_MAX = 25

W.lore_spots = {}   -- { map, x, y, z, o, spawned }
local LORE = {}     -- [player guid low] = { key, extract = { guid... }, pick }

local function lore_say(player, text)
    player:SendBroadcastMessage("|cffd0a060Stone-lore:|r " .. text)
end

local function money_text(copper)
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    local parts = {}
    if g > 0 then parts[#parts + 1] = g .. "g" end
    if s > 0 then parts[#parts + 1] = s .. "s" end
    if c > 0 or #parts == 0 then parts[#parts + 1] = c .. "c" end
    return table.concat(parts, " ")
end

local function gossip_flag(creature)
    if creature and creature.SetNPCFlags then creature:SetNPCFlags(NPC_FLAG_GOSSIP) end
end

local function find_lore_spots()
    local q = WorldDBQuery(string.format("SELECT `map`, `position_x`, `position_y`, `position_z`, `orientation`"
        .. " FROM `creature` WHERE `id1` IN (%s)", table.concat(lore_innkeepers(), ", ")))
    if not q then return end
    repeat
        local map, x, y, z, o = q:GetUInt32(0), q:GetFloat(1), q:GetFloat(2), q:GetFloat(3), q:GetFloat(4)
        local side = o - math.pi / 2
        W.lore_spots[#W.lore_spots + 1] = { map = map, x = x + math.cos(side) * LORE_STEP_YARDS,
            y = y + math.sin(side) * LORE_STEP_YARDS, z = z, o = o }
    until not q:NextRow()
end

-- Each spot once, saved; a stone-lore already in the world DB within LORE_SAME_YARDS is left alone.
-- A map not loaded yet is tried again on the next pass.
local function place_lore()
    if #W.lore_spots == 0 then find_lore_spots() end
    for _, spot in ipairs(W.lore_spots) do
        if not spot.spawned then
            local q = WorldDBQuery(string.format("SELECT `guid` FROM `creature` WHERE `id1` = %d AND `map` = %d"
                .. " AND ABS(`position_x` - %f) < %d AND ABS(`position_y` - %f) < %d LIMIT 1", LORE_ENTRY,
                spot.map, spot.x, LORE_SAME_YARDS, spot.y, LORE_SAME_YARDS))
            if q then
                spot.spawned = true
            else
                local ok, creature = pcall(PerformIngameSpawn, SPAWN_CREATURE, LORE_ENTRY, spot.map, 0,
                    spot.x, spot.y, spot.z, spot.o, true)
                if ok and creature then
                    spot.spawned = true
                    gossip_flag(creature)
                    trace("stone-lore placed on map %d at %.1f %.1f %.1f", spot.map, spot.x, spot.y, spot.z)
                end
            end
        end
    end
end

-- "skill:9" <-> gossip intid: a skill id as is, an attunement id + 1000 (skill ids pass 100).
local ATTUNE_CODE = 1000
local function pool_code(kind, id) return kind == "skill" and id or ATTUNE_CODE + id end
local function pool_key(code)
    if code > ATTUNE_CODE then return "attunement:" .. (code - ATTUNE_CODE), "attunement", code - ATTUNE_CODE end
    return "skill:" .. code, "skill", code
end
local function stone_title(kind, id)
    return entry_name(kind, id) .. (kind == "skill" and " Skill Stone" or " Attunement Stone")
end

local function lore_send(player, npc)
    player:GossipSendMenu(NPC_TEXT, npc, LORE_MENU)
end

local function lore_main(player, npc)
    LORE[player:GetGUIDLow()] = {}
    player:GossipClearMenu()
    player:GossipMenuAddItem(0, "Stone-lore: the old stones and where they are found", L_MAIN, 0)
    player:GossipMenuAddItem(0, "Ask about a stone", L_ASK, 0)
    player:GossipMenuAddItem(0, "Extract stones from a weapon", L_EXTRACT, 0)
    player:GossipMenuAddItem(1, "Buy a Common Skill Stone (5 g)", L_BUY, COMMON_SKILL)
    player:GossipMenuAddItem(1, "Buy a Common Attunement Stone (2 g)", L_BUY, COMMON_ATTUNE)
    player:GossipMenuAddItem(0, "Close", L_CLOSE, 0)
    lore_send(player, npc)
end

-- The named stones, a page at a time: a 3.3.5 gossip menu holds about 32 items.
local LORE_PAGE = 30   -- under the 32-item gossip limit, with "More" and "Back"
local function lore_ask(player, npc, page)
    local items = {}
    for id = 1, #W.SKILLS do
        if W.SKILLS[id].kind == "named" then
            items[#items + 1] = { W.SKILLS[id].name .. " (skill)", pool_code("skill", id) }
        end
    end
    for id = 1, 10 do
        if W.ATTUNEMENTS[id].kind == "named" then
            items[#items + 1] = { W.ATTUNEMENTS[id].name .. " (attunement)", pool_code("attunement", id) }
        end
    end
    local pages = math.max(1, math.ceil(#items / LORE_PAGE))
    page = math.max(0, math.min(math.floor(tonumber(page) or 0), pages - 1))
    player:GossipClearMenu()
    for i = page * LORE_PAGE + 1, math.min(#items, (page + 1) * LORE_PAGE) do
        player:GossipMenuAddItem(0, items[i][1], L_POOL, items[i][2])
    end
    if page + 1 < pages then
        player:GossipMenuAddItem(0, string.format("More stones (%d/%d)", page + 2, pages), L_ASK, page + 1)
    elseif pages > 1 then
        player:GossipMenuAddItem(0, string.format("First stones (1/%d)", pages), L_ASK, 0)
    end
    player:GossipMenuAddItem(0, "Back", L_MAIN, 0)
    lore_send(player, npc)
end

local function lead_fee(player)
    local level = player:GetLevel()
    return level * level * LORE_FEE
end

local function lore_pool(player, npc, code)
    local key, kind, id = pool_key(code)
    local pool = W.STONE_POOLS[key]
    if not pool then return player:GossipComplete() end
    LORE[player:GetGUIDLow()].key = key
    lore_say(player, string.format("the %s is %s.", stone_title(kind, id), pool.text))
    player:GossipClearMenu()
    player:GossipMenuAddItem(0, string.format("Post a lead (fee: %s)", money_text(lead_fee(player))), L_LEAD, code)
    player:GossipMenuAddItem(0, "Back", L_ASK, 0)
    lore_send(player, npc)
end

local function lore_lead(player, code)
    local key = pool_key(code)
    local pool = W.STONE_POOLS[key]
    if not pool then return end
    local fee = lead_fee(player)
    if (player:GetCoinage() or 0) < fee then
        lore_say(player, "a lead costs " .. money_text(fee) .. ", and you cannot pay it.")
        return
    end
    local B = RUSTWRATH_SOULS_BOUNTIES
    if type(B) ~= "table" or type(B.post_lead) ~= "function" then
        lore_say(player, "no wanted board takes leads now.")
        return
    end
    local ok, why = B.post_lead(player, { types = pool.types, stone = key })
    if not ok then
        lore_say(player, "no lead: " .. tostring(why or "nothing found") .. ".")
        return
    end
    player:ModifyMoney(-fee)
    lore_say(player, "the lead is posted on your map; the fee was " .. money_text(fee) .. ".")
end

-- Items in the backpack and the bags (not worn, not the bank).
local function each_bag_item(player, fn)
    for slot = 23, 38 do
        local item = player:GetItemByPos(255, slot)
        if item then fn(item) end
    end
    for bag = 19, 22 do
        local b = player:GetItemByPos(255, bag)
        if b and b.IsBag and b:IsBag() then
            for slot = 0, b:GetBagSize() - 1 do
                local item = player:GetItemByPos(bag, slot)
                if item then fn(item) end
            end
        end
    end
end

-- A weapon's row when it holds something to extract, or nil.
local function extractable(guid)
    local row = W.stone_row(guid)
    if not row or (row.moveset or "") == "" then return nil end
    if (tonumber(row.skill) or 0) == 0 and (tonumber(row.attunement) or 0) == 0 then return nil end
    return row
end

local function find_bag_item(player, guid)
    local found
    each_bag_item(player, function(item)
        if not found and item:GetGUIDLow() == guid then found = item end
    end)
    return found
end

local function row_text(row)
    local s, a = tonumber(row.skill) or 0, tonumber(row.attunement) or 0
    local parts = {}
    if s ~= 0 then parts[#parts + 1] = entry_name("skill", s) end
    if a ~= 0 then parts[#parts + 1] = entry_name("attunement", a) end
    return table.concat(parts, " + ")
end

local function lore_extract(player, npc)
    local list = {}
    player:GossipClearMenu()
    each_bag_item(player, function(item)
        local row = #list < LORE_LIST_MAX and extractable(item:GetGUIDLow())
        if row then
            list[#list + 1] = item:GetGUIDLow()
            player:GossipMenuAddItem(3, string.format("%s: %s", item:GetName(), row_text(row)), L_PICK, #list)
        end
    end)
    LORE[player:GetGUIDLow()].extract = list
    if #list == 0 then lore_say(player, "no weapon in your bags holds a stone.") end
    player:GossipMenuAddItem(0, "Back", L_MAIN, 0)
    lore_send(player, npc)
end

local function lore_pick(player, npc, n)
    local state = LORE[player:GetGUIDLow()]
    local guid = state.extract and state.extract[n]
    local item = guid and find_bag_item(player, guid)
    local row = item and extractable(guid)
    if not row then
        lore_say(player, "that weapon is no longer in your bags; nothing changed.")
        return player:GossipComplete()
    end
    state.pick = guid
    player:GossipClearMenu()
    player:GossipMenuAddItem(6, string.format("Confirm: destroy %s for its stones (%s)", item:GetName(),
        row_text(row)), L_CONFIRM, 0)
    player:GossipMenuAddItem(0, "Cancel", L_CLOSE, 0)
    lore_send(player, npc)
end

-- The stones are given first: if one cannot be (full bags), those given are taken back and the
-- weapon is kept.
local function lore_confirm(player, guid)
    local item = guid and find_bag_item(player, guid)
    local row = item and extractable(guid)
    if not row then
        lore_say(player, "that weapon is no longer in your bags; nothing changed.")
        return
    end
    local wants = {}
    if (tonumber(row.skill) or 0) ~= 0 then wants[#wants + 1] = { "skill", tonumber(row.skill) } end
    if (tonumber(row.attunement) or 0) ~= 0 then wants[#wants + 1] = { "attunement", tonumber(row.attunement) } end
    local given = {}
    for _, w in ipairs(wants) do
        local stone = W.give_named_stone(player, w[1], w[2])
        if not stone then
            for _, g in ipairs(given) do
                local back = g:GetGUIDLow()
                player:RemoveItem(g, 1)
                CharDBExecute("DELETE FROM rw_weapon_traits WHERE item_guid = " .. back)
                W.stone_rows[back] = nil
            end
            lore_say(player, "your bags are too full for the stones; nothing changed.")
            return
        end
        given[#given + 1] = stone
    end
    local name = item:GetName()
    player:RemoveItem(item, 1)
    CharDBExecute("DELETE FROM rw_weapon_traits WHERE item_guid = " .. guid)
    W.stone_rows[guid] = nil
    row.skill, row.attunement = 0, 0
    local names = {}
    for _, w in ipairs(wants) do names[#names + 1] = stone_title(w[1], w[2]) end
    lore_say(player, string.format("%s crumbles; you keep the %s.", name, table.concat(names, " and the ")))
end

local function lore_buy(player, entry)
    local def = STONES[entry]
    if not def or def.named then return end
    if (player:GetCoinage() or 0) < def.buy then
        lore_say(player, string.format("a %s costs %s.", def.name, money_text(def.buy)))
        return
    end
    if not player:AddItem(entry, 1) then
        lore_say(player, "your bags are full.")
        return
    end
    player:ModifyMoney(-def.buy)
    lore_say(player, string.format("you buy a %s for %s.", def.name, money_text(def.buy)))
end

function W.lore_select(player, npc, sender, intid)
    local low = player:GetGUIDLow()
    LORE[low] = LORE[low] or {}
    local state = LORE[low]
    if sender == L_MAIN then return lore_main(player, npc) end
    if sender == L_ASK then return lore_ask(player, npc, intid) end
    if sender == L_POOL then return lore_pool(player, npc, intid) end
    if sender == L_EXTRACT then return lore_extract(player, npc) end
    if sender == L_PICK then return lore_pick(player, npc, intid) end
    player:GossipComplete()
    if sender == L_LEAD then
        lore_lead(player, intid)
    elseif sender == L_CONFIRM then
        local guid = state.pick
        LORE[low] = nil
        lore_confirm(player, guid)
    elseif sender == L_BUY then
        lore_buy(player, intid)
    else
        LORE[low] = nil
    end
end

if type(RegisterCreatureGossipEvent) == "function" then
    RegisterCreatureGossipEvent(LORE_ENTRY, 1, guarded("stone-lore hello", function(_, player, npc)
        lore_main(player, npc)
    end))
    RegisterCreatureGossipEvent(LORE_ENTRY, 2, guarded("stone-lore menu", function(_, player, npc, sender, intid)
        W.lore_select(player, npc, sender, intid)
    end))
end
if type(RegisterCreatureEvent) == "function" then
    RegisterCreatureEvent(LORE_ENTRY, EV_CREATURE_SPAWN, guarded("stone-lore spawn", function(_, creature)
        gossip_flag(creature)
    end))
end
if type(PerformIngameSpawn) == "function" and type(WorldDBQuery) == "function" then
    -- Every 10 s until each spot has its stone-lore (a pass with all placed costs nothing).
    CreateLuaEvent(guarded("stone-lore placing", place_lore), 10000, 0)
end

-- Logout ends what login cannot show again: a buff whose glow login strips, a parry press, glow
-- timers. Cooldowns stay (a relog is no reset).
function W.on_logout(player)
    local low = player:GetGUIDLow()
    PENDING[low], LORE[low] = nil, nil
    W.buffs[low], W.parries[low], W.glow_end[low] = nil, nil, nil
end
RegisterPlayerEvent(EV_LOGOUT, function(_, player) W.on_logout(player) end)
if type(RegisterItemEvent) == "function" then
    -- A second after load, so the rw_native bridge is there to load the item rows live.
    CreateLuaEvent(guarded("stones", start_stones), 1000, 1)
end

RUSTWRATH_WEAPON_SKILLS = W
