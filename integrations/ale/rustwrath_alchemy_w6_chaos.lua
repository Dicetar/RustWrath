--[[
RustWrath alchemy, wave 6c: catalog section O, "Chaos and wild" (15 effects). ALE Lua, live: no core
rebuild, no restart.

Design: docs/architecture/alchemy-essence-mixing.md. Effects and verdicts:
.scratch/project-b/research/alchemy-effect-catalog.md and feasibility-L-Q-uniques-modifiers.md,
section O: every GO and SIMPLIFY row is built here (O5 as the review's buildable version).
Skipped: O13 Biting Fever (GO+C: needs the client's per-entity tint, wave 9).

What this file adds, through the effect engine's extension API (rustwrath_alchemy_effects.lua):
- one row per effect in RUSTWRATH_ALCHEMY_DATA.effects (ids are stable forever);
- each effect's behaviour (E.define) and its spell shapes (E.shape, fixed ids 859300-859399, this
  file's block: never reuse or renumber one);
- one damage rewrite (E.on_damage) and one heal rewrite (E.on_heal);
- its own hooks, each registered once at load and each leaving at once when nobody carries the
  effect it serves: the periodic tick hook, the melee swing hook (observe only), the spell damage
  taken hook (observe only), aura apply/remove, the player cast hook and the logout hook. None is
  a boolean hook; numeric hooks return nil to leave the amount alone.

Random effects ("a random other effect"): Delirium's Weather, Prototype and Magical Contamination
pick from an ALLOW list (C.PICKABLE): the engine's core qualities, which are plain timed casts that
end with the duration they are given, and this file's own vetted effects. Other wave files' effects
are never picked: many keep state that needs a matching end or acts after it (vessels, bombs, debts,
vows, swaps, zones, summons, splash onto allies), and a deny list cannot keep up with them. Only
effects whose side matches the unit are picked (helpful for the brewer's own side or a drinker,
harmful for the brewer's foes; Contamination's mutations are always harmful); Lucid on a foe means
no pick at all. Never picked: the three random effects themselves (and a picked effect carries
`rw_chaos`, which they refuse: no chains), Motion effects, knockbacks, and effects that are not live.
Each pick lands through E.apply at half strength with a positive duration of at most a minute.

Facts this file is built on (checked in the BridgeLab source):
- PLAYER_EVENT_ON_SPELL_CAST (5) fires from Spell::_cast; its skipCheck is true for EVERY instant
  (Spell::prepare calls cast(true) for spells without cast time), so it does not mean "triggered".
  Triggered spells still carry a power cost (prepare computes it; only TakePower is skipped), so a
  spell is touched only when it is the player's own current cast (Unit:GetCurrentSpell: triggered
  casts are never set as current). This file's own recasts are also marked by F.recast.
  Spell:Cancel there finishes the spell; Spell::_cast then sees SPELL_STATE_FINISHED after target
  selection and returns before TakePower, TakeReagents and SendSpellCooldown: nothing is taken and
  no cast stays stuck. A triggered recast (CastSpell(..., true)) ignores cooldowns, reagents, power
  and cast time AND starts no cooldown (SendSpellCooldown skips TRIGGERED_IGNORE_SPELL_AND_CATEGORY_CD),
  so: a swapped-in spell has no reagents and a cooldown of 30 s or less, and is instant when the
  cancelled one was; a redirected spell (the same one again) has no reagents and no cooldown at all,
  otherwise it flies into nothing.
- Spell:GetTarget pushes nothing when the spell has no object target (the caller then gets a stale
  stack value): the result is type-checked through pcall before it is used as a unit.
- Heal-over-time ticks pass the periodic hook AND Unit::DealHeal (OnHeal), so Upside-Down Logic
  turns heals around in the heal hub only and lets heal ticks through the periodic hook.
- ALE has no Unit:GetShapeshiftForm: the form is byte 3 of UNIT_FIELD_BYTES_2 (field 122).
- Lua DealDamage with no school deals raw damage through Unit::DealDamage (the damage hub fires
  again); DealHeal goes through HealBySpell (the heal hub fires again). Re-entry from this file's
  own hits and heals is marked by F.emit.

Safety rules (from earlier reviews):
- Hostile-only searches; raw damage from this file never kills: inverted heals, Upside-Down's
  burns and River Gamble's spark stop at 1 health. Same-side players never take raw damage from
  each other.
- No player is moved except by the engine's stock knockback shape (BOING, Spots as Tools' hop).
- The crow form (TRANSFORM to creature 7605 Raven, checked at load) is a timed aura: never while
  mounted, shapeshifted or already morphed, removed with its persona, on death and on logout.
- Stuns are a quarter second with a cooldown; disarms last at most 3 s with a 15 s cooldown; bosses
  are skipped. Every aura is cast with a positive duration.
- Nothing is taken from a player: a swapped or redirected spell costs what the cancelled one would
  have cost, never more. No money or items are created.

Install: copy into the server's lua_scripts with the other alchemy files. It loads after
rustwrath_alchemy_effects.lua and rustwrath_alchemy_data.lua (alphabetical), before the engine's
setup event makes the shapes live.
]]

local E = RUSTWRATH_ALCHEMY_EFFECTS
local DATA = RUSTWRATH_ALCHEMY_DATA

local function log(text)
    PrintInfo("[alchemy w6 chaos] " .. text)
end

if type(E) ~= "table" or type(E.define) ~= "function" or type(E.shape) ~= "function"
    or type(E.on_damage) ~= "function" or type(E.on_heal) ~= "function" or type(E.cast) ~= "function"
    or type(E.pct) ~= "function" or type(E.SHAPE_ID) ~= "table" or type(E.apply) ~= "function"
    or type(E.knock) ~= "function" then
    log("not loaded: the effect engine's extension API (rustwrath_alchemy_effects.lua) is missing")
    return
end
if type(DATA) ~= "table" or type(DATA.effects) ~= "table" then
    log("not loaded: RUSTWRATH_ALCHEMY_DATA.effects (rustwrath_alchemy_data.lua) is missing")
    return
end

local pct = E.pct

-- Everything this file keeps, in one table, so the file has few top-level locals.
local F = {
    S = {}, -- per-effect state: F.S[effect][guid key] = { gen, t0, ms, guid, ... }
    gen = 0, -- generation counter shared by every state and timed shape
    emit = 0, -- > 0 while this file deals its own damage or heal (re-entry guard)
    recast = 0, -- > 0 while this file casts a swapped or redirected spell (cast hook guard)
    swings = {}, -- attacker guid key -> { vk, t }: the melee swing waiting to land
    ledger = {}, -- guid key -> { n, [aura id] = time }: timed auras on an Upside-Down unit
    hist = {}, -- player guid key -> list of { id, t }: harmful spells it cast (Crossed Wires)
    cspells = {}, -- creature entry -> list of its creature_template_spell ids
    spell_ok = {}, -- spell id -> may be recast by a triggered swap (no reagents, cd <= 30 s)
    cd = {}, -- "what:guid key" -> { t, ms }: cooldowns
    gen3 = {}, -- "guid key:shape id" -> generation of a multi-amount shape's removal timer
    critters = { n = 0, t = 0 }, -- Delirium's frogs spawned this minute, server-wide
    failed = {}, -- hook name -> true once its failure was logged
    added = {}, -- effect ids this file added
}

local C = {
    BASE = 859300,
    TRIGGER = 12999, -- World Invisible Trigger: never a target
    ALL = 127,
    SHAPE_LOW = 858000, SHAPE_HIGH = 859999, -- every alchemy shape
    MINE_LOW = 859300, MINE_HIGH = 859399, -- this file's shapes
    REMOVE_CANCEL = 2, -- AURA_REMOVE_BY_CANCEL
    BYTES_2 = 122, -- UNIT_FIELD_BYTES_2 (OBJECT_END 0x06 + 0x74); byte 3 is the shapeshift form
    SUMMON_TIMED = 3, -- TEMPSUMMON_TIMED_DESPAWN
    -- spell_dbc Attributes: SPELL_ATTR0_AURA_IS_DEBUFF (0x04000000) | SPELL_ATTR0_NO_AURA_CANCEL
    -- (0x80000000), as the other waves: the shells compute positivity from base points 0.
    DEBUFF = "(`Attributes` | 67108864 | 2147483648)",
    NOCANCEL = "(`Attributes` | 2147483648)",
    RAVEN = 7605, -- creature_template "Raven": Many Selves' crow swarm (TRANSFORM), checked at load
    CRITTERS = { 13321, 1420 }, -- "Frog", "Toad": Delirium's rain, checked at load
    STRENGTH = 0.5, -- a randomly picked effect lands at half strength
    -- Effects that set off other effects: never picked at random, and they refuse a picked brew.
    RANDOM = { delirium_weather = true, prototype = true, magical_contamination = true },
    -- The only effects ever picked at random (an allow list; see the header). Core qualities whose
    -- behaviour is a timed cast with the given duration or an instant hit (no knockbacks: recoil,
    -- gale; no player spell casts: purity), and this file's effects that end cleanly with their
    -- state (not Upside-Down Logic, not Spots as Tools: charges and traps outlive a flicker).
    PICKABLE = {
        warmth = true, flame = true, ember = true, ash = true, kindling = true,
        chill = true, frost = true, rime = true, brittle = true, numb = true,
        swiftness = true, haste = true, lightness = true, skimming = true,
        vitality = true, mending = true, growth = true, breath = true, vigor = true,
        rot = true, venom = true, wither = true, shrinking = true, nausea = true,
        stone = true, weight = true, root = true, quake = true, grit = true,
        radiance = true, sanctity = true, glare = true, halo = true,
        clarity = true, focus = true, frenzy = true, confusion = true, calm = true, slumber = true,
        spark = true, charge = true, static = true, thunder = true,
        gloom = true, dread = true, void = true, fade = true, shade = true,
        living_sound_word = true, many_selves = true, arguing_serpents = true, uncertain_blood = true,
        river_gamble = true, one_small_gift = true, inverted_intent = true, crossed_wires = true,
        petty_mishaps = true, wrongway_aim = true,
    },
    -- Effects a creature's template spell must not have to be recast by Crossed Wires (as in
    -- w3_motion's echo check): dummy, script, trigger, summon, teleport, jump, knockback, pull,
    -- charge and the like, whose handlers often take the caster for a player.
    BAD_EFFECTS = { 3, 5, 28, 41, 42, 64, 77, 96, 98, 124, 140, 142, 144, 145, 149, 151 },
    SWAP_MAX_CD = 30000, -- a swapped-in spell's cooldown (ms) at most
    WORDS = { help = { "boing", "sizzle", "hush" }, harm = { "splat", "clank", "pfft" } },
    SELVES = { "strong", "quick", "fire", "coward", "crow" },
    GIFTS = { "dry", "cat", "nose", "steady", "warm", "sour" },
    TOOLS = { "trap", "hop", "shield" },
    STATS = { "Strength", "Agility", "Stamina", "Intellect", "Spirit" },
}

-- Effect rows ------------------------------------------------------------------------------------
-- Texts travel over the addon protocol: no ':' '|' ';' or TAB, and no commas.

local ROWS = {
    { id = "delirium_weather", anchor = "chaos", name = "Delirium's Weather",
        effect = "Frogs rain around you and every few seconds a different random brew effect flickers on - replacing the last",
        ward = "Lucid - random states on you resolve as the gentlest or best option", harmful = false },
    { id = "living_sound_word", anchor = "mind", name = "Living Sound-Word",
        effect = "A comic sound-word is stamped on you and comes true - BOING bounces melee attackers back - SIZZLE burns whoever strikes you - HUSH muffles your steps (foes get SPLAT or CLANK or PFFT)",
        harmful = false },
    { id = "many_selves", anchor = "mind", name = "Many Selves",
        effect = "Every 10 seconds you switch to another inner self - strong or quick or fire-handed or cowardly or a crow swarm - each with its own gift",
        ward = "Integrated - persona swaps on you freeze on the current one", harmful = false },
    { id = "arguing_serpents", anchor = "chaos", name = "Arguing Serpents",
        effect = "Two serpents take turns on you - every 3 seconds you flip between more damage and speed and less of both",
        harmful = false },
    { id = "upside_down_logic", anchor = "chaos", name = "Upside-Down Logic",
        effect = "Healing hurts you and damage over time heals you - and the buffs that land on you burn while the debuffs mend",
        harmful = false },
    { id = "inverted_intent", anchor = "mind", name = "Inverted Intent",
        effect = "Your intent is reversed - your damage heals your targets and your heals hurt (from a flask or trap only your next one)",
        ward = "Mirror Ward - the next inversion aimed at you flips back at its brewer", harmful = true },
    { id = "crossed_wires", anchor = "mind", name = "Crossed Wires",
        effect = "When you use an ability a different one of your own may fire instead",
        ward = "Plain Speech - your abilities cannot be swapped or redirected or inverted", harmful = true },
    { id = "uncertain_blood", anchor = "chaos", name = "Uncertain Blood",
        effect = "Your stats reroll every so often - a sizable bonus or a sizable penalty or one stat up as another falls",
        harmful = false },
    { id = "river_gamble", anchor = "storm", name = "River Gamble",
        effect = "If lightning touches you in the next five seconds you break through to great power - if not you fall sick",
        harmful = false },
    { id = "prototype", anchor = "chaos", name = "Prototype",
        effect = "An untested brew - its real result is rolled when it ends - mostly the promised effect and sometimes something absurd",
        harmful = false },
    { id = "one_small_gift", anchor = "chaos", name = "One Small Gift",
        effect = "You gain one tiny oddly specific talent - dry clothes or a cat's landing or a keen nose or steady hands or a warm blade or sour milk",
        harmful = false },
    { id = "spots_as_tools", anchor = "chaos", name = "Spots as Tools",
        effect = "Your spots peel off as charges of tiny tools - a small trap or a short hop or a little shield (cancel a spot to use it)",
        harmful = false },
    { id = "petty_mishaps", anchor = "chaos", name = "Petty Mishaps",
        effect = "You keep fumbling - a quick stumble or a slipping weapon or a slick puddle or a whiffed swing or a fizzled spell",
        ward = "Iron Grip - small mishaps pass you by and you cannot be disarmed", harmful = true },
    { id = "wrongway_aim", anchor = "chaos", name = "Wrongway Aim",
        effect = "Your aim goes astray - attacks miss more and your spells may fly off at another foe or into nothing",
        harmful = true },
    { id = "magical_contamination", anchor = "chaos", name = "Magical Contamination",
        effect = "Every magical effect that lands on you adds glow - past a threshold you gain a random bad mutation",
        ward = "Clean Channels - brew effects add no glow to you", harmful = true },
}

do
    local taken = {}
    for _, r in ipairs(DATA.effects) do
        taken[r.id] = true
    end
    for _, r in ipairs(ROWS) do
        if taken[r.id] then
            log("effect id already taken, row and behaviour skipped: " .. r.id)
        else
            table.insert(DATA.effects, r)
            F.added[r.id] = true
        end
    end
end

-- Runs a body under pcall; a failure is logged once per name and changes nothing.
function F.guard(name, fn, ...)
    local ok, r = pcall(fn, ...)
    if ok then
        return r
    end
    if not F.failed[name] then
        F.failed[name] = true
        log(name .. " failed: " .. tostring(r))
    end
end

-- Defines an effect whose apply and ward run guarded: a failure never breaks the rest of the brew.
-- A ward form is protective, so a warded splash never lands it on a foe (the engine's ward choice
-- reaches foes too); the brewer's own side and self-drinkers get it.
local function def(id, apply, ward)
    if not F.added[id] then
        return
    end
    local function wrap(fn, what, is_ward)
        if not fn then
            return nil
        end
        return function(u, s, amt, d, brew)
            if is_ward and F.side(u, brew) ~= "help" then
                return
            end
            return F.guard(id .. " " .. what, fn, u, s, amt, d, brew)
        end
    end
    E.define(id, wrap(apply, "apply", false), wrap(ward, "ward", true))
end

-- What exists in this world database: the raven for the crow swarm, the critters for the rain.
do
    local ok, err = pcall(function()
        local want = { C.RAVEN }
        for _, e in ipairs(C.CRITTERS) do
            table.insert(want, e)
        end
        local found = {}
        local q = WorldDBQuery("SELECT entry FROM creature_template WHERE entry IN (" .. table.concat(want, ",") .. ")")
        if q then
            repeat
                found[q:GetUInt32(0)] = true
            until not q:NextRow()
        end
        if not found[C.RAVEN] then
            log("creature " .. C.RAVEN .. " (Raven) is missing: the crow swarm keeps the unit's own look")
            C.RAVEN = nil
        end
        local critters = {}
        for _, e in ipairs(C.CRITTERS) do
            if found[e] then
                table.insert(critters, e)
            end
        end
        C.CRITTERS = critters
    end)
    if not ok then
        C.RAVEN, C.CRITTERS = nil, {}
        log("world database check failed: " .. tostring(err))
    end
end

-- Shapes: 859300-859399 ---------------------------------------------------------------------------
-- Every shape is cast by the unit on itself (E.cast through put, or F.put3 for several amounts).

local function shape(n, k, aura, misc, name, icon, harmful, set)
    local cols = { Attributes = harmful and C.DEBUFF or C.NOCANCEL }
    for col, v in pairs(set or {}) do
        cols[col] = v
    end
    E.shape({ id = C.BASE + n, key = k, aura = aura, misc = misc, set = cols, display = { name, icon } })
end

-- Effect `i` (2 or 3) of a shape as another aura with fixed base points (a cast may override).
local function more(set, i, aura, misc, bp)
    set["Effect_" .. i] = "6"
    set["EffectAura_" .. i] = tostring(aura)
    set["EffectMiscValue_" .. i] = tostring(misc or 0)
    set["ImplicitTargetA_" .. i] = "1"
    set["ImplicitTargetB_" .. i] = "0"
    set["EffectBasePoints_" .. i] = tostring(bp or 0)
    set["EffectDieSides_" .. i] = "0"
    set["EffectAuraPeriod_" .. i] = "0"
    set["EffectRadiusIndex_" .. i] = "0"
    set["EffectTriggerSpell_" .. i] = "0"
    return set
end

-- A dummy aura (4) that shows a state. `cancel` lets the player right-click it away.
local function marker(n, k, name, icon, harmful, cancel)
    local set = { EffectAuraPeriod_1 = "0" }
    if cancel then
        set.Attributes = "`Attributes`"
    end
    shape(n, k, 4, 0, name, icon, harmful, set)
end

marker(0, "w6c_mk_delirium", "Delirium's Weather", "Spell_Nature_StormReach", false)
marker(1, "w6c_mk_lucid", "Lucid", "Spell_Holy_MindVision", false)
marker(2, "w6c_word_boing", "BOING", "Spell_Nature_GuardianWard", false)
shape(3, "w6c_word_sizzle", 15, 0, "SIZZLE", "Spell_Fire_Fire", false, { SchoolMask = "4" }) -- fire thorns
shape(4, "w6c_word_hush", 152, 0, "HUSH", "Spell_Magic_LesserInvisibilty", false) -- MOD_DETECTED_RANGE
shape(5, "w6c_word_splat", 33, 0, "SPLAT", "Spell_Nature_Slow", true)
shape(6, "w6c_word_clank", 22, 1, "CLANK", "Ability_Warrior_Sunder", true) -- armor
shape(7, "w6c_word_pfft", 79, C.ALL, "PFFT", "Spell_Shadow_CurseOfTounges", true)
-- Personas. Strong: damage done (79) and all stats (29). Quick: run speed (31), melee haste (192),
-- cast speed (65). Fire-handed: fire thorns (15) and fire damage done (13). Cowardly: run speed,
-- damage done down, dodge (49). Crow: dodge and run speed, plus the raven form when allowed.
shape(8, "w6c_self_strong", 79, C.ALL, "Strong Self", "Spell_Holy_SealOfMight", false, more({}, 2, 29, -1, 0))
shape(9, "w6c_self_quick", 31, 0, "Quick Self", "Ability_Rogue_Sprint", false, more(more({}, 2, 192, 0, 0), 3, 65, 0, 0))
shape(10, "w6c_self_fire", 15, 0, "Fire-Handed Self", "Spell_Fire_Fire", false, more({ SchoolMask = "4" }, 2, 13, 4, 0))
shape(11, "w6c_self_coward", 31, 0, "Cowardly Self", "Ability_Rogue_Feint", false,
    more(more({}, 2, 79, C.ALL, 0), 3, 49, 0, 0))
shape(12, "w6c_self_crow", 49, 0, "Crow Swarm", "Spell_Nature_RavenForm", false, more({}, 2, 31, 0, 0))
if C.RAVEN then
    shape(13, "w6c_crow_form", 56, C.RAVEN, "Crow Swarm", "Spell_Nature_RavenForm", false)
end
marker(14, "w6c_mk_integrated", "Integrated", "Spell_Holy_Restoration", false)
shape(15, "w6c_serpent_gold", 79, C.ALL, "Golden Serpent", "Ability_Hunter_Pet_WindSerpent", false, more({}, 2, 31, 0, 0))
shape(16, "w6c_serpent_black", 79, C.ALL, "Black Serpent", "Ability_Creature_Poison_05", true, more({}, 2, 33, 0, 0))
marker(17, "w6c_mk_upside", "Upside-Down Logic", "Spell_Shadow_Charm", false)
marker(18, "w6c_mk_inverted", "Inverted Intent", "Spell_Arcane_MindMastery", true)
marker(19, "w6c_mk_mirror", "Mirror Ward", "Spell_Arcane_Arcane04", false)
marker(20, "w6c_mk_wires", "Crossed Wires", "Spell_Nature_CallStorm", true)
marker(21, "w6c_mk_plain", "Plain Speech", "Spell_Holy_Restoration", false)
shape(22, "w6c_blood_all", 29, -1, "Uncertain Blood", "Spell_Shadow_SoulLeech_3", false)
for i, stat in ipairs(C.STATS) do
    shape(22 + i, "w6c_blood_" .. (i - 1), 29, i - 1, "Uncertain " .. stat, "Spell_Shadow_SoulLeech_3", false)
end
marker(28, "w6c_mk_gamble", "River Gamble", "Spell_Nature_StormReach", false)
-- Damage done (79), healing done (136), run speed (31).
shape(29, "w6c_gamble_win", 79, C.ALL, "Broke Through", "Spell_Holy_SurgeOfLight", false,
    more(more({}, 2, 136, 0, 0), 3, 31, 0, 0))
shape(30, "w6c_gamble_sick", 79, C.ALL, "River Sickness", "Ability_Creature_Poison_05", true, more({}, 2, 33, 0, 0))
marker(31, "w6c_mk_prototype", "Prototype", "INV_Misc_Orb_01", false)
-- Gifts: swim speed (58) and water breathing (82); feather fall (105); stealth detection (17);
-- pushback reduction (149, Spell::Delayed); markers for the two that act through the hubs.
shape(32, "w6c_gift_dry", 58, 0, "Dry Clothes", "Spell_Frost_FrostWard", false, more({}, 2, 82, 0, 0))
shape(33, "w6c_gift_cat", 105, 0, "Cat's Landing", "Spell_Magic_FeatherFall", false)
shape(34, "w6c_gift_nose", 17, 0, "Keen Nose", "INV_Misc_Spyglass_01", false)
shape(35, "w6c_gift_steady", 149, 0, "Steady Hands", "Spell_Arcane_FocusedPower", false)
marker(36, "w6c_gift_warm", "Warm Blade", "Spell_Fire_Fire", false)
marker(37, "w6c_gift_sour", "Sour Milk", "Ability_Creature_Poison_05", false)
marker(38, "w6c_spot_trap", "Spot - Trap", "INV_Misc_Bomb_08", false, true)
marker(39, "w6c_spot_hop", "Spot - Hop", "Spell_Arcane_Blink", false, true)
marker(40, "w6c_spot_shield", "Spot - Shield", "Spell_Holy_PowerWordShield", false, true)
shape(41, "w6c_spot_absorb", 69, C.ALL, "Spot Shield", "Spell_Holy_PowerWordShield", false)
marker(42, "w6c_mk_mishaps", "Petty Mishaps", "Ability_Rogue_Trip", true)
shape(43, "w6c_stumble", 12, 0, "Stumbled", "Ability_Rogue_Trip", true, { Mechanic = "12" })
shape(44, "w6c_fumble", 67, 0, "Butterfingers", "Ability_Warrior_Disarm", true, { Mechanic = "3" })
shape(45, "w6c_slick", 33, 0, "Slick Puddle", "Spell_Nature_Slow", true)
shape(46, "w6c_iron_grip", 77, 3, "Iron Grip", "Ability_Warrior_Disarm", false) -- MECHANIC_DISARM immunity
-- Melee/ranged hit (54) and spell hit (55), both negative.
shape(47, "w6c_wrongway", 54, 0, "Wrongway Aim", "Ability_Hunter_SniperShot", true, more({}, 2, 55, 0, 0))
marker(48, "w6c_mk_contam", "Magical Contamination", "Spell_Shadow_AuraOfDarkness", true)
marker(49, "w6c_mk_clean", "Clean Channels", "Spell_Nature_AbolishMagic", false)
shape(50, "w6c_warped", 61, 0, "Warped", "Spell_Shadow_Metamorphosis", true) -- scale

C.WORD_SHAPES = { boing = "w6c_word_boing", sizzle = "w6c_word_sizzle", hush = "w6c_word_hush",
    splat = "w6c_word_splat", clank = "w6c_word_clank", pfft = "w6c_word_pfft" }
C.SELF_SHAPES = { "w6c_self_strong", "w6c_self_quick", "w6c_self_fire", "w6c_self_coward", "w6c_self_crow",
    "w6c_crow_form" }

-- Helpers -----------------------------------------------------------------------------------------

local function key(u)
    return tostring(u:GetGUID())
end

local function now()
    return GetCurrTime()
end

local function age(t)
    return GetTimeDiff(t)
end

local function is_player(u)
    return u:GetTypeId() == 4
end

local function is_creature(u)
    return u:GetTypeId() == 3
end

-- An active state of an effect on a unit (by guid key), or nil.
local function state(eff, k)
    local t = F.S[eff]
    local s = t and t[k]
    if s and age(s.t0) < s.ms then
        return s
    end
end

local function left(s)
    return math.max(0, s.ms - age(s.t0))
end

-- A duration capped at `cap` ms (randomness and nuisances stay bounded).
local function span(d, cap)
    return math.max(1000, math.min(math.floor(d or 0), cap))
end

-- Ends a state now. `u` is the unit when it is at hand (then its marker goes and on_end runs).
local function finish(eff, k, u, why)
    local t = F.S[eff]
    local s = t and t[k]
    if not s then
        return
    end
    t[k] = nil
    if not u then
        return
    end
    if s.marker and E.SHAPE_ID[s.marker] then
        u:RemoveAura(E.SHAPE_ID[s.marker])
    end
    if s.on_end then
        local ok, err = pcall(s.on_end, u, s, why or "end")
        if not ok then
            log(eff .. ": ending failed: " .. tostring(err))
        end
    end
end

-- A shape for `ms` (always positive: an aura cast with no duration would never end).
local function put(u, k, amount, ms)
    if not u or not ms or ms < 1 or not E.SHAPE_ID[k] then
        return false
    end
    return E.cast(u, k, amount or 0, math.floor(ms))
end

local function unput(u, k)
    local id = E.SHAPE_ID[k]
    if u and id then
        u:RemoveAura(id)
    end
end

-- A shape with up to three amounts (one per effect; nil keeps the row's base points).
function F.put3(u, k, a0, a1, a2, ms)
    local id = E.SHAPE_ID[k]
    if not u or not id or not ms or ms < 1 or u:IsDead() or not GetSpellInfo(id) then
        return false
    end
    ms = math.floor(ms)
    local function r(v)
        if v == nil then
            return nil
        end
        return math.floor(v + 0.5)
    end
    u:RemoveAura(id)
    u:CastCustomSpell(u, id, true, r(a0), r(a1), r(a2))
    if E.look then
        E.look(u, k, ms) -- the engine's automatic looks (this cast does not pass E.cast)
    end
    local aura = u:GetAura(id)
    if aura then
        aura:SetMaxDuration(ms)
        aura:SetDuration(ms)
    end
    local gk = key(u) .. ":" .. id
    F.gen = (F.gen or 0) + 1 -- one counter: an older removal timer never matches a newer cast
    F.gen3[gk] = F.gen
    local gen = F.gen
    u:RegisterEvent(function(_, _, _, x)
        if F.gen3[gk] == gen then
            F.gen3[gk] = nil
            x:RemoveAura(id)
        end
    end, ms, 1)
    return true
end

-- Starts (or refreshes) a state for `ms`; the marker aura shows it. Returns the state and whether
-- it was already running (a refresh keeps its fields).
local function begin(eff, u, ms, mark, amount)
    F.S[eff] = F.S[eff] or {}
    local k = key(u)
    local old = F.S[eff][k]
    local running = old and age(old.t0) < old.ms
    local s = running and old or {}
    -- One counter for every state: a state ended early (logout, death) and started again must
    -- never be ended by the old state's pending end timer.
    F.gen = (F.gen or 0) + 1
    s.gen = F.gen
    s.t0, s.ms, s.guid = now(), math.max(1, math.floor(ms)), u:GetGUID()
    if mark then
        s.marker = mark
        put(u, mark, amount or 0, s.ms)
    end
    F.S[eff][k] = s
    local gen = s.gen
    u:RegisterEvent(function(_, _, _, obj)
        local cur = F.S[eff] and F.S[eff][k]
        if cur and cur.gen == gen then
            finish(eff, k, obj, "end")
        end
    end, s.ms, 1)
    return s, running
end

-- Runs fn(unit, state) every `period` ms while the state lasts; fn returning false stops it. A
-- dead unit ends the state.
local function every(u, eff, period, fn)
    local k = key(u)
    local s = F.S[eff] and F.S[eff][k]
    if not s then
        return
    end
    local gen = s.gen
    u:RegisterEvent(function(id, _, _, obj)
        local cur = F.S[eff] and F.S[eff][k]
        if not cur or cur.gen ~= gen or age(cur.t0) >= cur.ms then
            obj:RemoveEventById(id)
            return
        end
        if obj:IsDead() then
            obj:RemoveEventById(id)
            finish(eff, k, obj, "death")
            return
        end
        local ok, r = pcall(fn, obj, cur)
        if not ok then
            log(eff .. ": tick failed: " .. tostring(r))
            obj:RemoveEventById(id)
        elseif r == false then
            obj:RemoveEventById(id)
        end
    end, period, math.floor(s.ms / period) + 2)
end

-- Runs fn(unit) once, `ms` later, from the unit's own update (outside any hook).
local function later(u, ms, fn)
    u:RegisterEvent(function(_, _, _, obj)
        local ok, err = pcall(fn, obj)
        if not ok then
            log("deferred step failed: " .. tostring(err))
        end
    end, math.max(1, math.floor(ms)), 1)
end

-- A unit again from its GUID: players anywhere, others on `near`'s map.
local function find(guid, near)
    if not guid then
        return nil
    end
    local p = GetPlayerByGUID(guid)
    if p then
        return p
    end
    local map = near and near:GetMap()
    return map and map:GetWorldObject(guid) or nil
end

local function tell(u, text)
    if u and is_player(u) then
        u:SendBroadcastMessage("|cffb07cff[Alchemy]|r " .. text)
    end
end

function F.boss(u)
    return is_creature(u) and (u:IsWorldBoss() or u:IsDungeonBoss())
end

-- A cooldown: true while it runs; otherwise it starts now and the answer is false.
function F.cooling(u, what, ms)
    local ck = what .. ":" .. key(u)
    local c = F.cd[ck]
    if c and age(c.t) < c.ms then
        return true
    end
    F.cd[ck] = { t = now(), ms = ms }
    return false
end

function F.show(u, k, n)
    local id = E.SHAPE_ID[k]
    local a = id and u:GetAura(id)
    if a then
        a:SetStackAmount(math.max(1, math.min(255, math.floor(n))))
    end
end

function F.any(list)
    for _, eff in ipairs(list) do
        if F.S[eff] and next(F.S[eff]) then
            return true
        end
    end
    return false
end

function F.where(u)
    return { x = u:GetX(), y = u:GetY(), z = u:GetZ() }
end

-- Ground height at x, y near the unit's own height, or nil when there is no ground close by.
function F.ground(u, x, y)
    local map = u:GetMap()
    local z = map and map:GetHeight(x, y, u:GetPhaseMask())
    if type(z) == "number" and math.abs(z - u:GetZ()) < 5 then
        return z + 0.1
    end
end

-- Who used the brew (rustwrath_alchemy.lua stamps the user).
function F.by(brew)
    return brew and (brew.by or brew.brewer) or nil
end

-- The applier, unless it is the unit itself.
function F.applier(u, brew)
    local by = F.by(brew)
    if by and tostring(by) ~= key(u) then
        return by
    end
end

-- A brew that is itself a random pick: the random effects refuse it (no chains).
function F.chaos(brew)
    return brew ~= nil and brew.rw_chaos == true
end

-- Whether `a` sees `b` as hostile (its own hostile search, so the core's rules decide).
function F.hostile_to(a, b)
    if not a or not b or a:GetMapId() ~= b:GetMapId() then
        return false
    end
    local d = a:GetDistance(b)
    if d > 80 then
        return false
    end
    local list
    if is_player(b) then
        list = a:GetPlayersInRange(d + 2, 1, 0)
    else
        list = a:GetCreaturesInRange(d + 2, b:GetEntry(), 1, 0)
    end
    local bk = key(b)
    for _, v in ipairs(list or {}) do
        if key(v) == bk then
            return true
        end
    end
    return false
end

-- Whether `a` sees `b` as friendly (its own friendly search, so the core's rules decide).
function F.friendly_to(a, b)
    if not a or not b or a:GetMapId() ~= b:GetMapId() then
        return false
    end
    local d = a:GetDistance(b)
    if d > 80 then
        return false
    end
    local bk = key(b)
    for _, v in ipairs(a:GetFriendlyUnitsInRange(d + 2) or {}) do
        if key(v) == bk then
            return true
        end
    end
    return false
end

-- Units `u` sees as hostile within `r` of the point x, y (searched from `u`, alive, no helpers).
function F.foes_near(u, x, y, r)
    local out = {}
    local reach = u:GetDistance(x, y, u:GetZ()) + r
    for _, v in ipairs(u:GetCreaturesInRange(reach, 0, 1, 1) or {}) do
        if v:GetEntry() ~= C.TRIGGER and not v:IsTrigger() and (v:GetX() - x) ^ 2 + (v:GetY() - y) ^ 2 <= r * r then
            table.insert(out, v)
        end
    end
    for _, v in ipairs(u:GetPlayersInRange(reach, 1, 1) or {}) do
        if (v:GetX() - x) ^ 2 + (v:GetY() - y) ^ 2 <= r * r then
            table.insert(out, v)
        end
    end
    return out
end

-- Which pool a random pick for `u` comes from: "help" for a drinker, the brewer and the brewer's
-- own side, "harm" for everyone else. With the brewer out of reach: players help, creatures harm.
function F.side(u, brew)
    local by = F.applier(u, brew)
    if not by then
        return "help"
    end
    local b = find(by, u)
    if not b then
        return is_player(u) and "help" or "harm"
    end
    return F.friendly_to(b, u) and "help" or "harm"
end

-- Ward states read by every random roll in this file.
function F.lucid(u)
    return state("lucid", key(u)) ~= nil
end

function F.plain(u)
    return state("plain", key(u)) ~= nil
end

function F.grip(u)
    return state("grip", key(u)) ~= nil
end

-- A never-lethal price: lower health directly, clamped to at least 1. It does not pass the shared
-- damage hub, so another wave's "takes more damage" rewrite cannot turn it into a killing blow.
function F.hurt(u, amount)
    amount = math.floor((amount or 0) + 0.5)
    if not u or amount < 1 or u:IsDead() then
        return 0
    end
    local hp = u:GetHealth()
    if hp <= 1 then
        return 0
    end
    amount = math.min(amount, hp - 1)
    u:SetHealth(hp - amount)
    return amount
end

-- A heal through HealBySpell, marked as this file's own.
function F.heal(u, amount)
    amount = math.floor((amount or 0) + 0.5)
    if not u or amount < 1 or u:IsDead() then
        return
    end
    local id = E.SHAPE_ID.heal
    if not id or not GetSpellInfo(id) then
        id = 2050 -- Lesser Heal: only names the heal in the combat log
    end
    F.emit = F.emit + 1
    local ok, err = pcall(u.DealHeal, u, u, id, amount)
    F.emit = F.emit - 1
    if not ok then
        log("heal failed: " .. tostring(err))
    end
end

-- The unit a spell is aimed at, or nil (GetTarget may hand back a stale stack value).
function F.unit_target(spell)
    local t = spell:GetTarget()
    if type(t) ~= "userdata" and type(t) ~= "table" then
        return nil
    end
    local ok, ty = pcall(function()
        return t:GetTypeId()
    end)
    if ok and (ty == 3 or ty == 4) then
        return t
    end
end

-- A melee swing by `ak` on `vk` that just landed (the swing hook marked it).
function F.melee(ak, vk)
    local sw = F.swings[ak]
    if sw and sw.vk == vk and age(sw.t) < 1000 then
        F.swings[ak] = nil
        return true
    end
    return false
end

-- Random picks ------------------------------------------------------------------------------------

-- The two pools, rebuilt when the effect list grows (later wave files add rows after this one).
function F.pools()
    local n = #DATA.effects
    if F.pool and F.pool_n == n then
        return F.pool
    end
    local not_live = type(E.NOT_LIVE) == "table" and E.NOT_LIVE or {}
    local pool = { help = {}, harm = {}, harmful = {}, name = {} }
    for _, r in ipairs(DATA.effects) do
        if type(r) == "table" and type(r.id) == "string" then
            pool.harmful[r.id] = r.harmful == true
            pool.name[r.id] = r.name or r.id
            if C.PICKABLE[r.id] and not C.RANDOM[r.id] and r.anchor ~= "motion" and not not_live[r.id] then
                table.insert(r.harmful == true and pool.harm or pool.help, r.id)
            end
        end
    end
    F.pool, F.pool_n = pool, n
    return pool
end

function F.is_harmful(id)
    return F.pools().harmful[id] == true
end

function F.name(id)
    return F.pools().name[id] or id
end

-- A random effect id from a pool, other than `avoid` when possible.
function F.pick(side, avoid)
    local list = F.pools()[side]
    if not list or #list == 0 then
        return nil
    end
    for _ = 1, 4 do
        local id = list[math.random(1, #list)]
        if id ~= avoid then
            return id
        end
    end
    return list[1]
end

-- Lands one effect on `u` through the engine, as a picked (chain-proof) brew for `ms`.
function F.fire(u, id, strength, ms, by)
    if not id or u:IsDead() then
        return false
    end
    local brew = {
        base = "potion", effects = { { kind = "quality", id = id, strength = strength } },
        ms = math.max(1000, math.floor(ms)), by = by, brewer = by, is_harmful = F.is_harmful,
        source = F.where(u), rw_chaos = true,
    }
    local ok, err = pcall(E.apply, u, brew)
    if not ok then
        log("random effect " .. tostring(id) .. " failed: " .. tostring(err))
    end
    return ok
end

-- O1 Delirium's Weather ---------------------------------------------------------------------------
-- Every 6 s a random effect of the unit's side flickers on for 6 s (so it replaces the last one),
-- and a frog or toad may drop nearby (5 s, at most 30 a minute server-wide).

function F.frogs(x)
    if #C.CRITTERS == 0 or math.random() < 0.5 then
        return
    end
    -- Never in instances (boss scripts count and target creatures), battlegrounds, arenas, or where
    -- the bearer or a player near it is resting (cities and inns).
    local map = x:GetMap()
    if not map or map:IsDungeon() or map:IsBattleground() or map:IsArena() then
        return
    end
    if is_player(x) then
        if x:IsRested() then
            return
        end
    else
        for _, p in ipairs(x:GetPlayersInRange(30, 0, 1) or {}) do
            if p:IsRested() then
                return
            end
        end
    end
    local g = F.critters
    if age(g.t) >= 60000 then
        g.t, g.n = now(), 0
    end
    if g.n >= 30 then
        return
    end
    local a, r = math.random() * 2 * math.pi, 1.5 + math.random() * 2.5
    local px, py = x:GetX() + r * math.cos(a), x:GetY() + r * math.sin(a)
    local pz = F.ground(x, px, py)
    if not pz then
        return
    end
    g.n = g.n + 1
    x:SpawnCreature(C.CRITTERS[math.random(1, #C.CRITTERS)], px, py, pz, a, C.SUMMON_TIMED, 5000)
end

function F.delirium_tick(x, st)
    local ms = math.min(6000, left(st))
    if ms < 1000 then
        return false
    end
    -- Lucid: the gentlest outcome. For a friend that is the helpful pool; for a foe it is no pick
    -- at all (a foe never gets a helpful pick).
    local side = st.side
    if F.lucid(x) and side == "harm" then
        F.frogs(x)
        return
    end
    local id = F.pick(side, st.last)
    if id then
        st.last = id
        F.fire(x, id, st.s * C.STRENGTH, ms, st.by)
        tell(x, "Delirium flickers: " .. F.name(id) .. ".")
    end
    F.frogs(x)
end

def("delirium_weather", function(u, s, amt, d, brew)
    if F.chaos(brew) then
        return
    end
    local st = begin("delirium", u, span(d, 120000), "w6c_mk_delirium")
    st.s, st.side, st.by = s, F.side(u, brew), F.by(brew)
    F.delirium_tick(u, st)
    every(u, "delirium", 6000, F.delirium_tick)
end, function(u, s, amt, d)
    begin("lucid", u, span(d, 1800000), "w6c_mk_lucid")
    tell(u, "Lucid: whatever chance does to you resolves gently.")
end)

-- O2 Living Sound-Word ----------------------------------------------------------------------------
-- One word at a time. BOING knocks melee attackers back (the damage hub, once per attacker every
-- 3 s); SIZZLE is fire thorns; HUSH shrinks how far creatures notice the unit. The brewer's foes get
-- a harmful word. Lucid takes the first word of the list (the best, or the gentlest).

def("living_sound_word", function(u, s, amt, d, brew)
    local words = C.WORDS[F.side(u, brew)]
    local w = F.lucid(u) and words[1] or words[math.random(1, #words)]
    for _, k in pairs(C.WORD_SHAPES) do
        unput(u, k)
    end
    local ms = span(d, 1800000)
    local amount = 0
    if w == "sizzle" then
        amount = math.max(1, amt * 0.5)
    elseif w == "hush" then
        amount = -math.min(20, s * 2)
    elseif w == "splat" then
        amount = -pct(s, 4, 40)
    elseif w == "clank" then
        amount = -s * u:GetLevel() * 4
    elseif w == "pfft" then
        amount = -pct(s, 3, 30)
    end
    local st = begin("word", u, ms, C.WORD_SHAPES[w], amount)
    st.word, st.s = w, s
    tell(u, "A word is stamped on you: " .. string.upper(w) .. "!")
end)

-- O3 Many Selves ----------------------------------------------------------------------------------

-- Whether the raven form may land: never mounted, shapeshifted, already morphed, or on a boss.
function F.can_morph(x)
    if not C.RAVEN or not E.SHAPE_ID.w6c_crow_form or F.boss(x) then
        return false
    end
    if x:IsMounted() or x:GetByteValue(C.BYTES_2, 3) ~= 0 then
        return false
    end
    return x:HasAura(E.SHAPE_ID.w6c_crow_form) or x:GetDisplayId() == x:GetNativeDisplayId()
end

function F.self_clear(x)
    for _, k in ipairs(C.SELF_SHAPES) do
        unput(x, k)
    end
end

function F.persona(x, st, which)
    local ms = math.min(10500, left(st))
    if ms < 500 then
        return
    end
    local keep_form = which == "crow" and F.can_morph(x)
    for _, k in ipairs(C.SELF_SHAPES) do
        if not (keep_form and k == "w6c_crow_form") then
            unput(x, k)
        end
    end
    local s, lvl = st.s, x:GetLevel()
    if which == "strong" then
        F.put3(x, "w6c_self_strong", pct(s, 3, 30), s * (2 + lvl * 0.2), nil, ms)
    elseif which == "quick" then
        F.put3(x, "w6c_self_quick", pct(s, 4, 40), pct(s, 3, 30), pct(s, 3, 30), ms)
    elseif which == "fire" then
        F.put3(x, "w6c_self_fire", math.max(1, st.amt * 0.4), s * 3 + lvl, nil, ms)
    elseif which == "coward" then
        F.put3(x, "w6c_self_coward", pct(s, 5, 50), -pct(s, 3, 30), pct(s, 2, 20), ms)
    else
        F.put3(x, "w6c_self_crow", pct(s, 2, 20), pct(s, 3, 30), nil, ms)
        if keep_form then
            put(x, "w6c_crow_form", 0, ms)
        end
    end
    if st.self ~= which then
        tell(x, "Another self takes over: " .. ({ strong = "the strong one", quick = "the quick one",
            fire = "the fire-handed one", coward = "the coward", crow = "a swarm of crows" })[which] .. ".")
    end
    st.self = which
end

function F.selves_tick(x, st)
    local which = st.self
    if not which or not state("integrated", key(x)) then
        if F.lucid(x) then
            which = "strong"
        else
            repeat
                which = C.SELVES[math.random(1, #C.SELVES)]
            until which ~= st.self
        end
    end
    F.persona(x, st, which)
end

def("many_selves", function(u, s, amt, d)
    local st = begin("selves", u, span(d, 1800000))
    st.s, st.amt = s, amt
    st.on_end = F.self_clear
    F.selves_tick(u, st)
    every(u, "selves", 10000, F.selves_tick)
end, function(u, s, amt, d)
    begin("integrated", u, span(d, 1800000), "w6c_mk_integrated")
    tell(u, "Integrated: your selves hold still.")
end)

-- O4 Arguing Serpents -----------------------------------------------------------------------------

function F.serpent(x, st)
    local ms = math.min(3500, left(st))
    if ms < 200 then
        return
    end
    local gold = F.lucid(x) or st.gentle or not st.gold
    st.gold = gold
    if gold then
        unput(x, "w6c_serpent_black")
        F.put3(x, "w6c_serpent_gold", pct(st.s, 3, 30), pct(st.s, 3, 30), nil, ms)
    else
        unput(x, "w6c_serpent_gold")
        -- Aura 33 counts its most negative amount: the slow is cast negative.
        F.put3(x, "w6c_serpent_black", -pct(st.s, 3, 30), -pct(st.s, 3, 30), nil, ms)
    end
end

-- `gentle` (the ward form): only the golden serpent, so a warded splash never slows an ally.
function F.serpents(u, s, d, gentle)
    local st = begin("serpents", u, span(d, 1800000))
    st.s, st.gold, st.gentle = s, false, gentle
    st.on_end = function(x)
        unput(x, "w6c_serpent_gold")
        unput(x, "w6c_serpent_black")
    end
    F.serpent(u, st)
    every(u, "serpents", 3000, F.serpent)
end

def("arguing_serpents", function(u, s, amt, d)
    F.serpents(u, s, d, false)
end, function(u, s, amt, d)
    F.serpents(u, s, d, true)
end)

-- O5 Upside-Down Logic (simplified) ---------------------------------------------------------------
-- Foreign buff and debuff amounts cannot be inverted (no AuraEffect access). Instead: heals that
-- land on the unit hurt it (the heal hub), damage-over-time ticks heal it (the periodic hook), and
-- every 2 s the buffs that landed on it burn it while the debuffs mend it (net of the two, at most
-- six each). Nothing here kills: the burns stop at 1 health.

function F.ledger_add(u, aura)
    local md = aura:GetMaxDuration()
    if not md or md <= 0 then
        return -- passive and permanent auras are left out
    end
    local k = key(u)
    local l = F.ledger[k]
    if not l then
        l = { n = 0 }
        F.ledger[k] = l
    end
    local id = aura:GetAuraId()
    if not l[id] then
        if l.n >= 32 then
            return
        end
        l.n = l.n + 1
    end
    l[id] = now()
end

function F.ledger_remove(u, aura)
    local k = key(u)
    local l = F.ledger[k]
    local id = aura:GetAuraId()
    if l and l[id] then
        l[id] = nil
        l.n = l.n - 1
        if l.n <= 0 then
            F.ledger[k] = nil
        end
    end
end

function F.upside_tick(x, st)
    local l = F.ledger[key(x)]
    if not l then
        return
    end
    local good, bad = 0, 0
    for id in pairs(l) do
        if id ~= "n" and x:HasAura(id) then
            local info = GetSpellInfo(id)
            if info then
                if info:IsPositive() then
                    good = good + 1
                else
                    bad = bad + 1
                end
            end
        end
    end
    good, bad = math.min(6, good), math.min(6, bad)
    local per = math.max(1, math.floor(st.amt * 0.15))
    if good > bad then
        F.hurt(x, (good - bad) * per)
    elseif bad > good then
        F.heal(x, (bad - good) * per)
    end
end

-- Bosses are never turned: their DoTs-heal / heals-hurt would let one player grief a fight. The ward
-- form does nothing (heals that hurt are never protective; a warded splash must not land it).
def("upside_down_logic", function(u, s, amt, d)
    if F.boss(u) then
        return
    end
    local st = begin("upside", u, span(d, 300000), "w6c_mk_upside")
    st.amt = amt
    st.on_end = function(x)
        F.ledger[key(x)] = nil
    end
    every(u, "upside", 2000, F.upside_tick)
    tell(u, "Everything turns upside down: healing hurts and harm mends.")
end, function() end)

-- O6 Inverted Intent ------------------------------------------------------------------------------
-- Damage the unit deals heals its target instead; heals it gives hurt instead (never lethal). From
-- a flask, trap or oil (15 s or less) only the next one is inverted. Mirror Ward flips the next
-- inversion aimed at the warded unit back onto the brewer (only a brewer hostile to it).

function F.invert(u, d)
    local st = begin("inverted", u, span(d, 60000), "w6c_mk_inverted")
    -- A boss only ever loses its next action: a whole minute of its hits healing the raid (a random
    -- mutation or a lingering flask can reach 30 s or more) would make it harmless.
    st.charges = ((d or 0) <= 15000 or F.boss(u)) and 1 or nil
    tell(u, st.charges and "Your next action will do the opposite of what you mean."
        or "Your intent turns inside out: your harm heals and your healing harms.")
end

function F.use_charge(u, st)
    if st.charges then
        st.charges = st.charges - 1
        if st.charges <= 0 then
            local k = key(u)
            later(u, 1, function(x)
                local cur = state("inverted", k)
                if cur and cur.charges and cur.charges <= 0 then
                    finish("inverted", k, x, "used")
                end
            end)
        end
    end
end

def("inverted_intent", function(u, s, amt, d, brew)
    if F.plain(u) then
        return
    end
    local k = key(u)
    if state("mirror", k) then
        finish("mirror", k, u, "used")
        tell(u, "Your mirror ward flips the inversion back.")
        local by = F.applier(u, brew)
        local b = by and find(by, u)
        if b and not b:IsDead() and b:GetMapId() == u:GetMapId() and b:GetDistance(u) <= 40
            and F.hostile_to(u, b) and not F.plain(b) and not state("mirror", key(b)) then
            F.invert(b, d)
        end
        return
    end
    F.invert(u, d)
end, function(u, s, amt, d)
    begin("mirror", u, span(d, 1800000), "w6c_mk_mirror")
end)

-- O7 Crossed Wires --------------------------------------------------------------------------------
-- Players (the cast hook): a harmful, aimed spell with a power cost may be cancelled and another
-- harmful spell the player cast recently fires at the same target instead (triggered; the
-- cancelled spell's cost is taken). Never a spell on cooldown, each spell swapped in at most once
-- per 30 s, one swap per 4 s. Creatures: a watcher cancels a cast-time spell and casts another of
-- its own creature_template_spell spells at its victim.

-- May a creature recast this template spell outside its own AI? No dummy/script/trigger-like
-- effects and no row in spell_script_names for the spell or its first rank (a player-only script
-- would take the creature for a player: a crash, not a fizzle).
function F.plain_spell(id, info)
    for _, e in ipairs(C.BAD_EFFECTS) do
        if info:HasEffect(e) then
            return false
        end
    end
    local first = id
    local r = WorldDBQuery("SELECT first_spell_id FROM spell_ranks WHERE spell_id = " .. id)
    if r then
        first = r:GetUInt32(0)
    end
    return WorldDBQuery("SELECT 1 FROM spell_script_names WHERE spell_id IN (" .. id .. ", -" .. first .. ")") == nil
end

-- A creature's own harmful creature_template_spell spells (CreatureID, Spell: data/sql/base/db_world),
-- cached per entry. Bosses (encounter scripts own their casts) and vehicles (their spells are
-- made for a player driver) have none.
function F.creature_spells(c)
    if F.boss(c) or c:GetVehicleKit() then
        return {}
    end
    local entry = c:GetEntry()
    local list = F.cspells[entry]
    if list then
        return list
    end
    list = {}
    local ok, err = pcall(function()
        local ids = {}
        local q = WorldDBQuery("SELECT Spell FROM creature_template_spell WHERE CreatureID = " .. entry
            .. " AND Spell > 0")
        if q then
            repeat
                table.insert(ids, q:GetUInt32(0))
            until not q:NextRow()
        end
        for _, id in ipairs(ids) do
            local info = GetSpellInfo(id)
            if info and not info:IsPassive() and not info:IsPositive() and F.plain_spell(id, info) then
                table.insert(list, id)
            end
        end
    end)
    if not ok then
        log("creature spells of " .. entry .. " unreadable: " .. tostring(err))
    end
    F.cspells[entry] = list
    return list
end

function F.wires_watch(x, st)
    if not x:IsInCombat() then
        st.seen = nil
        return
    end
    local sp = x:GetCurrentSpell(1) -- CURRENT_GENERIC_SPELL: cast-time spells
    if not sp then
        st.seen = nil
        return
    end
    local id = sp:GetEntry()
    if st.seen == id then
        return
    end
    st.seen = id
    if F.plain(x) or math.random() >= st.chance then
        return
    end
    local others = {}
    for _, o in ipairs(st.spells or {}) do
        if o ~= id then
            table.insert(others, o)
        end
    end
    if #others == 0 then
        return
    end
    local other = others[math.random(1, #others)]
    sp:Cancel()
    later(x, 1, function(y)
        if not state("wires", key(y)) or y:IsDead() then
            return
        end
        local t = y:GetVictim()
        if t and not t:IsDead() then
            y:CastSpell(t, other, false)
        end
    end)
end

function F.history(p, id)
    local k = key(p)
    local h = F.hist[k] or {}
    F.hist[k] = h
    for i, e in ipairs(h) do
        if e.id == id then
            table.remove(h, i)
            break
        end
    end
    table.insert(h, { id = id, t = now() })
    while #h > 8 do
        table.remove(h, 1)
    end
end

-- May this spell be fired as a triggered recast? A triggered cast takes no reagents and starts no
-- cooldown (Spell::_cast skips TakeReagents and SendSpellCooldown), so a spell with reagents or a base
-- cooldown over C.SWAP_MAX_CD must never be swapped in: the swap would be a free cast of it.
function F.swappable(id)
    local v = F.spell_ok[id]
    if v ~= nil then
        return v
    end
    local ok = true
    if type(LookupEntry) == "function" then
        local entry = LookupEntry("Spell", id)
        if entry then
            local cd = math.max(entry:GetRecoveryTime() or 0, entry:GetCategoryRecoveryTime() or 0)
            if cd > C.SWAP_MAX_CD then
                ok = false
            end
            local reag = entry:GetReagent()
            if type(reag) == "table" then
                for _, r in ipairs(reag) do
                    if type(r) == "number" and r > 0 then
                        ok = false
                        break
                    end
                end
            end
        end
    end
    F.spell_ok[id] = ok
    return ok
end

function F.swap_pick(p, id)
    local options = {}
    for _, e in ipairs(F.hist[key(p)] or {}) do
        if e.id ~= id and age(e.t) < 120000 and not p:HasSpellCooldown(e.id) and F.swappable(e.id) then
            local ck = F.cd["swapped:" .. e.id .. ":" .. key(p)]
            if not ck or age(ck.t) >= ck.ms then
                table.insert(options, e.id)
            end
        end
    end
    if #options == 0 then
        return nil
    end
    return options[math.random(1, #options)]
end

function F.swap_cast(x, other, tg, cost)
    if not state("wires", key(x)) or x:IsDead() then
        return
    end
    local t = find(tg, x)
    if not t or t:IsDead() or t:GetMapId() ~= x:GetMapId() or x:GetDistance(t) > 40 then
        return
    end
    F.cooling(x, "swapped:" .. other, 30000)
    F.recast = F.recast + 1
    local ok, err = pcall(x.CastSpell, x, t, other, true)
    F.recast = F.recast - 1
    if not ok then
        log("swapped cast failed: " .. tostring(err))
        return
    end
    if cost > 0 then
        x:ModifyPower(-cost)
    end
    local info = GetSpellInfo(other)
    tell(x, "Your wires cross: " .. (info and info:GetName() or "another ability") .. " fires instead.")
end

def("crossed_wires", function(u, s, amt, d)
    if F.plain(u) then
        return
    end
    local st = begin("wires", u, span(d, 300000), "w6c_mk_wires")
    st.chance = pct(s, 4, 35) / 100
    if is_creature(u) then
        st.spells = F.creature_spells(u)
        every(u, "wires", 500, F.wires_watch)
    end
end, function(u, s, amt, d)
    begin("plain", u, span(d, 1800000), "w6c_mk_plain")
end)

-- O8 Uncertain Blood ------------------------------------------------------------------------------
-- Rerolls every third of its duration (10 s to 1 min): all stats up, all stats down, or one stat
-- up while another falls. Lucid always rolls the bonus.

function F.blood_clear(x)
    unput(x, "w6c_blood_all")
    for i = 0, 4 do
        unput(x, "w6c_blood_" .. i)
    end
end

function F.blood_roll(x, st)
    local ms = math.min(st.period + 500, left(st))
    if ms < 500 then
        return
    end
    F.blood_clear(x)
    local a = math.floor(st.s * (3 + x:GetLevel() * 0.15))
    local roll = (F.lucid(x) or st.gentle) and 1 or math.random(1, 3)
    if roll == 1 then
        put(x, "w6c_blood_all", a, ms)
        tell(x, "Your blood runs hot: every stat rises.")
    elseif roll == 2 then
        put(x, "w6c_blood_all", -a, ms)
        tell(x, "Your blood runs thin: every stat falls.")
    else
        local up = math.random(0, 4)
        local down = (up + math.random(1, 4)) % 5
        put(x, "w6c_blood_" .. up, a * 2, ms)
        put(x, "w6c_blood_" .. down, -a * 2, ms)
        tell(x, string.format("Your blood lurches: %s rises as %s falls.", C.STATS[up + 1], C.STATS[down + 1]))
    end
end

-- `gentle` (the ward form): always the bonus.
function F.blood(u, s, d, gentle)
    local ms = span(d, 1800000)
    local st = begin("blood", u, ms)
    st.s, st.gentle = s, gentle
    st.period = math.max(10000, math.min(60000, math.floor(ms / 3)))
    st.on_end = F.blood_clear
    F.blood_roll(u, st)
    every(u, "blood", st.period, F.blood_roll)
end

def("uncertain_blood", function(u, s, amt, d)
    F.blood(u, s, d, false)
end, function(u, s, amt, d)
    F.blood(u, s, d, true)
end)

-- O9 River Gamble ---------------------------------------------------------------------------------
-- A 5 s window: nature damage from any caster (the spell damage hook) or the gamble's own spark
-- (12% a second; Lucid: at once) wins great power for up to a minute; otherwise a sickness (a
-- nature DoT and less damage dealt) for up to a minute.

function F.gamble_end(x, st, won)
    if st.result then
        return
    end
    st.result = won and "win" or "sick"
    unput(x, "w6c_mk_gamble")
    local ms = math.min(60000, left(st))
    if ms < 1000 then
        return
    end
    local s = st.s
    if won then
        F.put3(x, "w6c_gamble_win", pct(s, 6, 60), pct(s, 6, 60), pct(s, 3, 30), ms)
        tell(x, "Lightning! You break through to great power.")
    else
        if E.SHAPE_ID.dot_nature then
            put(x, "dot_nature", math.max(1, st.amt * 0.5), ms)
        end
        F.put3(x, "w6c_gamble_sick", -pct(s, 4, 40), -pct(s, 2, 20), nil, ms)
        tell(x, "No lightning came. You fall sick.")
    end
end

function F.gamble_tick(x, st)
    if st.result then
        return false
    end
    if F.lucid(x) or st.gentle or math.random() < 0.12 then
        -- The spark: a tiny nature jolt, never more than 5% health and never a killing blow (health
        -- is lowered directly, so no other wave's damage rewrite can amplify it past 1).
        local n = math.floor(math.min(st.amt * 0.2, x:GetHealth() * 0.05))
        if n >= 1 and not st.gentle then
            F.hurt(x, n)
        end
        F.gamble_end(x, st, true)
        return false
    end
    if age(st.t_win) >= 5000 then
        F.gamble_end(x, st, false)
        return false
    end
end

-- `gentle` (the ward form): the spark comes at once, so it always breaks through (as Lucid).
function F.gamble(u, s, amt, d, gentle)
    local st, running = begin("gamble", u, span(d, 1800000))
    if running and st.result then
        return -- already decided: a refresh only extends it
    end
    st.s, st.amt = s, amt
    st.gentle = st.gentle or gentle
    if not running then
        st.t_win, st.result = now(), nil
        put(u, "w6c_mk_gamble", 0, 6000)
        tell(u, "Lightning in the next five seconds decides your fate.")
    end
    every(u, "gamble", 1000, F.gamble_tick)
end

def("river_gamble", function(u, s, amt, d)
    F.gamble(u, s, amt, d, false)
end, function(u, s, amt, d)
    F.gamble(u, s, amt, d, true)
end)

-- O10 Prototype -----------------------------------------------------------------------------------
-- A promised effect is picked now (the unit's side) and named; when the state ends on its own it
-- lands at half strength (up to a minute), or one time in four something else of the same side
-- with a brief size warp. Lucid always gets the promised one. Death or logout cancels it.

function F.prototype_end(x, st, why)
    if why ~= "end" or x:IsDead() or not st.promised then
        return
    end
    local id = st.promised
    if not F.lucid(x) and math.random() < 0.25 then
        id = F.pick(st.side, st.promised) or id
        if E.SHAPE_ID.scale then
            E.cast(x, "scale", math.random() < 0.5 and 30 or -30, 20000)
        end
        tell(x, "The prototype does something absurd: " .. F.name(id) .. ".")
    else
        tell(x, "The prototype works as promised: " .. F.name(id) .. ".")
    end
    F.fire(x, id, st.s * C.STRENGTH, st.res_ms, st.by)
end

def("prototype", function(u, s, amt, d, brew)
    if F.chaos(brew) then
        return
    end
    local ms = span(d, 1800000)
    local st = begin("prototype", u, ms, "w6c_mk_prototype")
    st.s, st.side, st.by = s, F.side(u, brew), F.by(brew)
    st.promised = st.promised or F.pick(st.side)
    st.res_ms = math.min(ms, 60000)
    st.on_end = F.prototype_end
    if st.promised then
        tell(u, "The prototype promises " .. F.name(st.promised) .. " when it settles.")
    end
end)

-- O11 One Small Gift ------------------------------------------------------------------------------
-- One gift at a time: Dry Clothes (swim speed and water breathing), Cat's Landing (slow fall),
-- Keen Nose (stealth detection), Steady Hands (less casting pushback), Warm Blade (landed melee
-- hits add a little fire damage to a hostile target, once per 2 s), Sour Milk (a melee attacker's
-- swings slow for 5 s, once per attacker per 5 s).

def("one_small_gift", function(u, s, amt, d)
    local ms = span(d, 1800000)
    local old = state("gift", key(u))
    if old and old.marker then
        unput(u, old.marker)
    end
    local g = C.GIFTS[math.random(1, #C.GIFTS)]
    local st = begin("gift", u, ms)
    st.gift, st.s, st.amt, st.marker = g, s, amt, "w6c_gift_" .. g
    if g == "dry" then
        F.put3(u, "w6c_gift_dry", pct(s, 8, 80), 0, nil, ms)
    elseif g == "nose" then
        put(u, "w6c_gift_nose", s * 5, ms)
    elseif g == "steady" then
        put(u, "w6c_gift_steady", pct(s, 10, 70), ms)
    else
        put(u, st.marker, 0, ms)
    end
    tell(u, "One small gift: " .. ({ dry = "your clothes stay dry", cat = "you land like a cat",
        nose = "your nose grows keen", steady = "your hands hold steady", warm = "your blade runs warm",
        sour = "your touch sours milk" })[g] .. ".")
end)

-- O12 Spots as Tools ------------------------------------------------------------------------------
-- 2 to 5 charges of a trap (E.trap with a short root), a hop (the engine's knockback shape, aimed
-- forward) and a shield (an absorb). A player cancels a spot's aura to use one; the stack shows how
-- many are left. A creature uses its hops and shields by itself in combat (no traps).

function F.spots_show(x, st)
    local ms = left(st)
    for _, t in ipairs(C.TOOLS) do
        local k = "w6c_spot_" .. t
        if st.n[t] > 0 and ms >= 1000 then
            put(x, k, 0, ms)
            F.show(x, k, st.n[t])
        else
            unput(x, k)
        end
    end
end

function F.spot_use(x, tool)
    local st = state("spots", key(x))
    if not st or (st.n[tool] or 0) <= 0 or x:IsDead() then
        return
    end
    st.n[tool] = st.n[tool] - 1
    if tool == "trap" then
        local brew = {
            base = "trap", effects = { { kind = "quality", id = "rime", strength = st.s } },
            is_harmful = function()
                return true
            end,
            by = x:GetGUID(), brewer = x:GetGUID(), rw_chaos = true,
        }
        local ok, why = E.trap(x, brew)
        if ok then
            tell(x, "A spot peels off and sets itself as a little trap.")
        else
            st.n[tool] = st.n[tool] + 1
            tell(x, why or "The trap won't set here.")
        end
    elseif tool == "hop" then
        E.knock(x, st.s, nil, 1, true)
    else
        put(x, "w6c_spot_absorb", math.max(1, st.amt * 2), math.min(10000, math.max(1000, left(st))))
    end
    F.spots_show(x, st)
end

function F.spots_auto(x, st)
    if not x:IsInCombat() then
        return
    end
    if st.n.shield > 0 and x:GetHealth() < x:GetMaxHealth() * 0.6 then
        F.spot_use(x, "shield")
    elseif st.n.hop > 0 and math.random() < 0.25 then
        local v = x:GetVictim()
        if v and x:GetDistance(v) <= 5 then
            F.spot_use(x, "hop")
        end
    end
end

def("spots_as_tools", function(u, s, amt, d)
    local st = begin("spots", u, span(d, 1800000))
    st.s, st.amt = s, amt
    st.n = st.n or { trap = 0, hop = 0, shield = 0 }
    local tools = is_player(u) and C.TOOLS or { "hop", "shield" }
    for _ = 1, 2 + math.floor(s / 3) do
        local t = tools[math.random(1, #tools)]
        st.n[t] = math.min(5, st.n[t] + 1)
    end
    st.on_end = function(x)
        for _, t in ipairs(C.TOOLS) do
            unput(x, "w6c_spot_" .. t)
        end
    end
    F.spots_show(u, st)
    if is_creature(u) then
        every(u, "spots", 2000, F.spots_auto)
    else
        tell(u, string.format("Your spots peel off as tools: %d trap, %d hop, %d shield. Cancel a spot to use it.",
            st.n.trap, st.n.hop, st.n.shield))
    end
end)

-- O14 Petty Mishaps -------------------------------------------------------------------------------
-- Every 3 s a chance of one mishap: a quarter-second stumble (4 s cooldown), a weapon slipping
-- (disarm up to 3 s, 15 s cooldown), a slick puddle at its feet (slowed while it stands within 3
-- yd, 6 s), a whiffed swing (its next landed melee hit within 3 s does nothing), a fizzled spell (a
-- player's next harmful spell within 3 s is cancelled at no cost; a creature's current cast breaks
-- off), or a creature dropping its target. Bosses never stumble or drop their weapons. Iron Grip:
-- none of it, and no disarms at all.

function F.mishap_tick(x, st)
    st.n = (st.n or 0) + 1
    local pd = st.puddle
    if pd then
        if age(pd.t) >= 6000 then
            st.puddle = nil
        elseif (x:GetX() - pd.x) ^ 2 + (x:GetY() - pd.y) ^ 2 <= 9 and not F.grip(x) then
            put(x, "w6c_slick", -pct(st.s, 4, 40), math.min(1200, left(st)))
        end
    end
    if st.n % 3 ~= 0 or F.grip(x) or (is_creature(x) and not x:IsInCombat()) then
        return
    end
    if math.random() >= st.chance then
        return
    end
    local roll = math.random(1, 6)
    if roll == 1 then
        if not F.boss(x) and not x:HasAura(E.SHAPE_ID.w6c_stumble or 0) and not F.cooling(x, "stumble", 4000) then
            put(x, "w6c_stumble", 0, math.min(250, left(st)))
            tell(x, "You stumble.")
        end
    elseif roll == 2 then
        if not F.boss(x) and not F.cooling(x, "fumble", 15000) then
            put(x, "w6c_fumble", 0, math.min(3000, 1500 + st.s * 150, left(st)))
            tell(x, "Your weapon slips from your hands.")
        end
    elseif roll == 3 then
        st.puddle = { x = x:GetX(), y = x:GetY(), t = now() }
        tell(x, "You retch up a slick puddle.")
    elseif roll == 4 or (roll == 6 and is_player(x)) then
        st.whiff = now()
    elseif roll == 5 then
        if is_player(x) then
            st.fizzle = now()
        elseif x:GetCurrentSpell(1) then
            x:InterruptSpell(1)
        end
    else
        x:AttackStop()
    end
end

def("petty_mishaps", function(u, s, amt, d)
    if F.grip(u) or F.boss(u) then
        return -- a boss never stumbles, drops its weapon or loses its cast to a mishap
    end
    local st = begin("mishaps", u, span(d, 300000), "w6c_mk_mishaps")
    st.s, st.chance = s, pct(s, 8, 70) / 100
    every(u, "mishaps", 1000, F.mishap_tick)
end, function(u, s, amt, d)
    local ms = span(d, 1800000)
    begin("grip", u, ms, "w6c_iron_grip")
    local k = key(u)
    local pm = state("mishaps", k)
    if pm then
        finish("mishaps", k, u, "grip")
    end
end)

-- O15 Wrongway Aim --------------------------------------------------------------------------------
-- Melee, ranged and spell hit chance down for everyone; a player's harmful aimed spell may also be
-- cancelled and fly off at another unit the player sees as hostile within 10 yd of the target
-- (triggered, the cancelled spell's cost taken, each spell redirected at most once per 30 s), or
-- into nothing (cost taken). Plain Speech keeps spells on course.

function F.astray(x, id, tg, cost)
    if not state("wrongway", key(x)) or x:IsDead() then
        return
    end
    if cost > 0 then
        x:ModifyPower(-cost)
    end
    local t = find(tg, x)
    local options = {}
    -- The redirected spell is cast again as a triggered spell: a spell with reagents or a base
    -- cooldown over 30 s must not be fired that way (it would be a free cast), so it flies off.
    if t and t:GetMapId() == x:GetMapId() and F.swappable(id) and not F.cooling(x, "astray:" .. id, 30000) then
        for _, o in ipairs(F.foes_near(x, t:GetX(), t:GetY(), 10)) do
            if key(o) ~= tostring(tg) and not o:IsDead() and x:GetDistance(o) <= 40 and x:IsWithinLoS(o) then
                table.insert(options, o)
            end
        end
    end
    if #options == 0 then
        tell(x, "Your spell flies off into nothing.")
        return
    end
    local o = options[math.random(1, #options)]
    F.recast = F.recast + 1
    local ok, err = pcall(x.CastSpell, x, o, id, true)
    F.recast = F.recast - 1
    if not ok then
        log("redirected cast failed: " .. tostring(err))
        return
    end
    tell(x, "Your spell veers off at " .. o:GetName() .. ".")
end

def("wrongway_aim", function(u, s, amt, d)
    local ms = span(d, 300000)
    local st = begin("wrongway", u, ms)
    st.chance = is_player(u) and pct(s, 3, 30) / 100 or 0
    local miss = is_player(u) and pct(s, 2, 20) or pct(s, 3, 30)
    st.marker = "w6c_wrongway"
    F.put3(u, "w6c_wrongway", -miss, -miss, nil, ms)
end, function() end)

-- O16 Magical Contamination -----------------------------------------------------------------------
-- Every timed magical aura landing on the unit (any school but physical; alchemy shapes count,
-- this file's own do not) adds a glow (the marker's stack). At 4 to 7 glows (fewer at higher
-- strength) it mutates: a random harmful effect at half strength (up to 30 s) and a size warp; the
-- glow resets, and auras landing in the next 2 s add none (no self-feeding). One mutation per 8 s.
-- Lucid: only the size warp. Clean Channels: alchemy shapes add no glow to you.

function F.mutate(x, st)
    if F.cooling(x, "mutate", 8000) then
        st.glow = st.max - 1
        return
    end
    st.glow, st.quiet = 0, now()
    local ms = math.min(30000, left(st))
    if ms < 1000 then
        return
    end
    put(x, "w6c_warped", math.random() < 0.5 and 15 or -15, ms)
    if F.lucid(x) then
        tell(x, "The glow warps you, gently.")
        return
    end
    local id = F.pick("harm")
    if id then
        F.fire(x, id, st.s * C.STRENGTH, ms, st.by)
        tell(x, "The glow boils over: " .. F.name(id) .. ".")
    end
    F.show(x, "w6c_mk_contam", 1)
end

function F.contam_aura(u, st, id, aura)
    if id >= C.MINE_LOW and id <= C.MINE_HIGH then
        return
    end
    if st.quiet and age(st.quiet) < 2000 then
        return
    end
    if id >= C.SHAPE_LOW and id <= C.SHAPE_HIGH then
        if state("clean", key(u)) then
            return
        end
    else
        local md = aura:GetMaxDuration()
        if not md or md <= 0 then
            return
        end
        local info = GetSpellInfo(id)
        if not info or info:GetSchoolMask() < 2 then
            return -- physical only (or none): not magical
        end
    end
    st.glow = st.glow + 1
    later(u, 1, function(x)
        local cur = state("contam", key(x))
        if not cur then
            return
        end
        if cur.glow >= cur.max then
            F.mutate(x, cur)
        else
            F.show(x, "w6c_mk_contam", math.max(1, cur.glow))
        end
    end)
end

def("magical_contamination", function(u, s, amt, d, brew)
    if F.chaos(brew) then
        return
    end
    local st = begin("contam", u, span(d, 600000), "w6c_mk_contam")
    st.s, st.by = s, F.by(brew)
    st.glow = st.glow or 0
    st.max = math.max(4, 7 - math.floor(s / 3))
end, function(u, s, amt, d)
    begin("clean", u, span(d, 1800000), "w6c_mk_clean")
end)

-- The damage rewrite (one hub entry for the whole section) ------------------------------------------

function F.on_damage(a, v, amount)
    if F.emit > 0 or not a or not v or not amount or amount <= 0 then
        return
    end
    local ak, vk = key(a), key(v)
    if ak == vk then
        return
    end
    local melee = F.melee(ak, vk)
    -- Inverted Intent: the attacker's damage heals its target instead.
    local inv = state("inverted", ak)
    if inv then
        F.use_charge(a, inv)
        local vg = v:GetGUID()
        local n = math.min(amount, math.floor(v:GetMaxHealth() * 0.5))
        later(a, 1, function(x)
            local t = find(vg, x)
            if t and not t:IsDead() then
                F.heal(t, n)
            end
        end)
        return 0
    end
    if not melee then
        return
    end
    local pm = state("mishaps", ak)
    if pm and pm.whiff and age(pm.whiff) < 3000 then
        pm.whiff = nil
        later(a, 1, function(x)
            tell(x, "Your swing whiffs.")
        end)
        return 0
    end
    local g = state("gift", ak)
    if g and g.gift == "warm" and not F.cooling(a, "warm", 2000) then
        local vg, n = v:GetGUID(), math.max(1, math.floor(g.amt * 0.25))
        later(a, 1, function(x)
            local t = find(vg, x)
            if t and not t:IsDead() and F.hostile_to(x, t) then
                F.emit = F.emit + 1
                local ok, err = pcall(x.DealDamage, x, t, n, false, 2) -- SPELL_SCHOOL_FIRE
                F.emit = F.emit - 1
                if not ok then
                    log("warm blade failed: " .. tostring(err))
                end
            end
        end)
    end
    -- The victim's side.
    local w = state("word", vk)
    if w and w.word == "boing" and not F.cooling(a, "boing", 3000) then
        local src, s = F.where(v), w.s
        later(a, 1, function(x)
            if not x:IsDead() then
                E.knock(x, s, { source = src })
            end
        end)
    end
    local vg = state("gift", vk)
    if vg and vg.gift == "sour" and not F.cooling(a, "sour", 5000) and E.SHAPE_ID.melee_haste then
        local s = vg.s
        later(a, 1, function(x)
            if not x:IsDead() then
                put(x, "melee_haste", -pct(s, 2, 15), 5000)
            end
        end)
    end
end

-- The heal rewrite: (healer, receiver, effective gain); the hub moves the health itself.
function F.on_heal(h, r, gain)
    if F.emit > 0 or not r or not gain or gain <= 0 then
        return
    end
    local n = math.min(gain, math.floor(r:GetMaxHealth() * 0.3))
    local inv = h and state("inverted", key(h))
    if inv or state("upside", key(r)) then
        if inv then
            F.use_charge(h, inv)
        end
        later(r, 1, function(x)
            F.hurt(x, n)
        end)
        return 0
    end
end

E.on_damage(function(a, v, amount)
    return F.guard("damage rewrite", F.on_damage, a, v, amount)
end)
E.on_heal(function(h, r, gain)
    return F.guard("heal rewrite", F.on_heal, h, r, gain)
end)

-- Hooks --------------------------------------------------------------------------------------------

-- Periodic ticks (caster, target): Upside-Down Logic turns damage ticks into heals. Heal ticks pass
-- (the heal hub turns them around when they land).
function F.periodic(caster, target, amount, info)
    if F.emit > 0 or not target or not info or not amount or amount <= 0 then
        return
    end
    if not state("upside", key(target)) or info:HasAura(8) or info:HasAura(20) then
        return
    end
    later(target, 1, function(x)
        F.heal(x, amount)
    end)
    return 0
end

local function on_periodic(_, caster, target, amount, info)
    if not (F.S.upside and next(F.S.upside)) then
        return
    end
    return F.guard("periodic hook", F.periodic, caster, target, amount, info)
end
RegisterPlayerEvent(68, on_periodic) -- PLAYER_EVENT_ON_MODIFY_PERIODIC_DAMAGE_AURAS_TICK
RegisterAllCreatureEvent(9, on_periodic) -- ALL_CREATURE_EVENT_ON_MODIFY_PERIODIC_DAMAGE_AURAS_TICK

-- Melee swings (attacker, target), before the roll: marked so the damage hub knows a melee hit.
F.SWING_EFFECTS = { "word", "gift", "mishaps" }
F.AURA_EFFECTS = { "upside", "contam" }
F.SPOT_EFFECTS = { "spots" }
F.CAST_EFFECTS = { "wires", "wrongway", "mishaps" }
local function on_swing(_, attacker, target)
    if not attacker or not target or not F.any(F.SWING_EFFECTS) then
        return
    end
    F.guard("swing hook", function()
        F.swings[key(attacker)] = { vk = key(target), t = now() }
    end)
end
RegisterPlayerEvent(69, on_swing) -- PLAYER_EVENT_ON_MODIFY_MELEE_DAMAGE
RegisterAllCreatureEvent(10, on_swing) -- ALL_CREATURE_EVENT_ON_MODIFY_MELEE_DAMAGE

-- Spell damage taken (attacker, target, damage, spell info): River Gamble's lightning. Observe only.
function F.spell_hit(target, info)
    local st = state("gamble", key(target))
    if not st or st.result or not st.t_win or age(st.t_win) >= 5000 then
        return
    end
    local mask = info:GetSchoolMask()
    if math.floor(mask / 8) % 2 ~= 1 then
        return -- not nature
    end
    later(target, 1, function(x)
        local cur = state("gamble", key(x))
        if cur and not cur.result then
            F.gamble_end(x, cur, true)
        end
    end)
end

local function on_spell_damage(_, attacker, target, damage, info)
    if not target or not info or not (F.S.gamble and next(F.S.gamble)) then
        return
    end
    F.guard("spell damage hook", F.spell_hit, target, info)
end
RegisterPlayerEvent(70, on_spell_damage) -- PLAYER_EVENT_ON_MODIFY_SPELL_DAMAGE_TAKEN
RegisterAllCreatureEvent(11, on_spell_damage) -- ALL_CREATURE_EVENT_ON_MODIFY_SPELL_DAMAGE_TAKEN

-- Aura apply: Upside-Down's ledger, Contamination's glow.
function F.aura_apply(u, aura)
    local k = key(u)
    local up, ct = state("upside", k), state("contam", k)
    if not up and not ct then
        return
    end
    local id = aura:GetAuraId()
    if up and (id < C.SHAPE_LOW or id > C.SHAPE_HIGH) then
        F.ledger_add(u, aura)
    end
    if ct then
        F.contam_aura(u, ct, id, aura)
    end
end

local function on_aura_apply(_, unit, aura)
    if not unit or not aura or not F.any(F.AURA_EFFECTS) then
        return
    end
    F.guard("aura apply hook", F.aura_apply, unit, aura)
end
RegisterPlayerEvent(64, on_aura_apply) -- PLAYER_EVENT_ON_AURA_APPLY
RegisterAllCreatureEvent(5, on_aura_apply) -- ALL_CREATURE_EVENT_ON_AURA_APPLY

-- Aura remove: the ledger; a cancelled spot uses its tool.
C.SPOT_OF = {}
for _, t in ipairs(C.TOOLS) do
    local id = E.SHAPE_ID["w6c_spot_" .. t]
    if id then
        C.SPOT_OF[id] = t
    end
end

function F.aura_remove(u, aura, mode)
    local id = aura:GetAuraId()
    if F.ledger[key(u)] then
        F.ledger_remove(u, aura)
    end
    local tool = C.SPOT_OF[id]
    if tool and mode == C.REMOVE_CANCEL and state("spots", key(u)) then
        later(u, 1, function(x)
            F.spot_use(x, tool)
        end)
    end
end

local function on_aura_remove(_, unit, aura, mode)
    if not unit or not aura or (next(F.ledger) == nil and not F.any(F.SPOT_EFFECTS)) then
        return
    end
    F.guard("aura remove hook", F.aura_remove, unit, aura, mode)
end
RegisterPlayerEvent(67, on_aura_remove) -- PLAYER_EVENT_ON_AURA_REMOVE
RegisterAllCreatureEvent(8, on_aura_remove) -- ALL_CREATURE_EVENT_ON_AURA_REMOVE

-- A player's cast: Petty Mishaps' fizzle, Crossed Wires' swap, Wrongway Aim's redirect. Only
-- harmful spells aimed at another unit and with a power cost; this file's own recasts are skipped.
function F.on_cast(p, spell)
    local k = key(p)
    local wr, ww, pm = state("wires", k), state("wrongway", k), state("mishaps", k)
    if not wr and not ww and not pm then
        return
    end
    local id = spell:GetEntry()
    if id >= C.SHAPE_LOW and id <= C.SHAPE_HIGH then
        return
    end
    local cost = spell:GetPowerCost() or 0
    local info = GetSpellInfo(id)
    if cost <= 0 or not info or info:IsPositive() then
        return
    end
    local t = F.unit_target(spell)
    if not t or key(t) == k then
        return
    end
    if pm and pm.fizzle and age(pm.fizzle) < 3000 and not F.grip(p) then
        pm.fizzle = nil
        spell:Cancel()
        later(p, 1, function(x)
            tell(x, "Your spell fizzles.")
        end)
        return
    end
    if F.plain(p) then
        return
    end
    if wr then
        F.history(p, id)
        if math.random() < wr.chance and not F.cooling(p, "wires", 4000) then
            local other = F.swap_pick(p, id)
            if other then
                spell:Cancel()
                local tg = t:GetGUID()
                later(p, 1, function(x)
                    F.swap_cast(x, other, tg, cost)
                end)
                return
            end
        end
    end
    if ww and ww.chance > 0 and math.random() < ww.chance and not F.cooling(p, "wrongway", 3000) then
        spell:Cancel()
        local tg = t:GetGUID()
        later(p, 1, function(x)
            F.astray(x, id, tg, cost)
        end)
    end
end

RegisterPlayerEvent(5, function(_, player, spell)
    if not player or not spell or F.recast > 0 or not F.any(F.CAST_EFFECTS) then
        return
    end
    F.guard("cast hook", F.on_cast, player, spell)
end) -- PLAYER_EVENT_ON_SPELL_CAST

-- Logout: every state of this player ends now (its undo runs while the player is at hand).
function F.logout(p)
    local k = key(p)
    local mine = {}
    for eff, t in pairs(F.S) do
        if t[k] then
            table.insert(mine, eff)
        end
    end
    for _, eff in ipairs(mine) do
        finish(eff, k, p, "logout")
    end
    F.self_clear(p)
    F.ledger[k], F.swings[k], F.hist[k] = nil, nil, nil
end

RegisterPlayerEvent(4, function(_, player) -- PLAYER_EVENT_ON_LOGOUT
    if player then
        F.guard("logout hook", F.logout, player)
    end
end)

-- A state table cannot survive a reload: at load and at ALE_EVENT_ON_LUA_STATE_CLOSE (16: reload or
-- shutdown) every player's copy of this block's shapes is stripped, so no persona, crow form or spot
-- marker outlives its state.
local STRIP = {}
for _, id in pairs(E.SHAPE_ID) do
    if id >= C.MINE_LOW and id <= C.MINE_HIGH then
        table.insert(STRIP, id)
    end
end

local function strip_all()
    for _, p in ipairs(GetPlayersInWorld() or {}) do
        if p then
            for _, id in ipairs(STRIP) do
                if p:HasAura(id) then
                    p:RemoveAura(id)
                end
            end
        end
    end
end

RegisterServerEvent(16, function()
    F.guard("state close", strip_all)
end)
F.guard("load sweep", strip_all)

-- Sweep: once a minute, drop what outlived its use (despawned creatures never end their states).
-- A player still online whose end timer was lost gets its undo now.
function F.sweep()
    for eff, t in pairs(F.S) do
        local stale = {}
        for k, s in pairs(t) do
            if age(s.t0) > s.ms + 60000 then
                table.insert(stale, k)
            end
        end
        for _, k in ipairs(stale) do
            local p = GetPlayerByGUID(t[k].guid)
            if p then
                finish(eff, k, p, "end")
            else
                t[k] = nil
            end
        end
    end
    local function drop(tbl, ok)
        local old = {}
        for k, e in pairs(tbl) do
            if not ok(k, e) then
                table.insert(old, k)
            end
        end
        for _, k in ipairs(old) do
            tbl[k] = nil
        end
    end
    drop(F.ledger, function(k)
        return state("upside", k) ~= nil
    end)
    drop(F.swings, function(_, e)
        return age(e.t) < 10000
    end)
    drop(F.hist, function(_, h)
        return #h > 0 and age(h[#h].t) < 300000
    end)
    drop(F.cd, function(_, c)
        return age(c.t) < c.ms
    end)
end

CreateLuaEvent(function()
    F.guard("sweep", F.sweep)
end, 60000, 0)

local count = 0
for _ in pairs(F.added) do
    count = count + 1
end
log(string.format("wave 6c (chaos and wild): %d effects, shapes 859300-859350", count))
