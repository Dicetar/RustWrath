--[[
RustWrath experimental alchemy, phase 2: what an effect does to the unit it lands on. ALE Lua, live.

Every alchemy effect is one or more "shapes": an aura or spell with an exact amount, applied by
the affected unit to itself (`unit:CastCustomSpell(unit, shape, true, amount)`) and removed by a
timer. The shapes are spell_dbc rows this file creates on load in 858000-858199, cloned from the
seeded shells (integrations/sql/DUMMY_POOLS.md) with their aura type, misc value and school
changed, and made live through RustWrath's rw_native spell_dbc insert (H01-05). A shape that
already exists (from an earlier load or a restart) is kept.

Amounts follow the design: damage and healing `strength x (4 + 1.2 x level)` per hit or 3 s tick,
times the base's factor; percentages and ratings scale with strength alone.

Not yet live (slice 2/3, said in chat when a brew has them): knockback (Recoil, Gale's push),
Souls stamina/poise/guard/stealth hooks (Vigor, Weight's poise, Grit, Shade), Gloom, the area
modifiers (Spread, Sticky, Contagion) and Mirror. A synergy applies its members' effects at the
synergy's strength until its own effect is written.

Install with rustwrath_alchemy.lua; it calls RUSTWRATH_ALCHEMY_EFFECTS.
]]

local E = {}
RUSTWRATH_ALCHEMY_EFFECTS = E

local SHAPE_FIRST = 858000
local CLONE_SELF_AURA = 851500 -- Self All Stats: self, until removed
local CLONE_DOT = 854500 -- Enemy Damage Over Time: 3 s ticks
local CLONE_HOT = 856000 -- Ally Heal Over Time: 3 s ticks
local CLONE_NUKE = 856500 -- Enemy Direct Damage
local CLONE_HEAL = 857000 -- Ally Direct Heal

local FIRE, FROST, NATURE, SHADOW, HOLY, PHYSICAL, ALL = 4, 16, 8, 32, 2, 1, 127

-- The shapes, in a fixed order: the id is SHAPE_FIRST + index - 1, so never reorder or remove a
-- line; append new shapes at the end.
local SHAPES = {
    { key = "dot_fire", from = CLONE_DOT, aura = 3, school = FIRE },
    { key = "dot_frost", from = CLONE_DOT, aura = 3, school = FROST },
    { key = "dot_nature", from = CLONE_DOT, aura = 3, school = NATURE },
    { key = "dot_shadow", from = CLONE_DOT, aura = 3, school = SHADOW },
    { key = "dot_holy", from = CLONE_DOT, aura = 3, school = HOLY },
    { key = "hot", from = CLONE_HOT, aura = 8, school = HOLY },
    { key = "nuke_fire", from = CLONE_NUKE, school = FIRE },
    { key = "nuke_frost", from = CLONE_NUKE, school = FROST },
    { key = "nuke_nature", from = CLONE_NUKE, school = NATURE },
    { key = "nuke_shadow", from = CLONE_NUKE, school = SHADOW },
    { key = "nuke_holy", from = CLONE_NUKE, school = HOLY },
    { key = "heal", from = CLONE_HEAL, school = HOLY },
    { key = "speed", aura = 31 },
    { key = "slow", aura = 33 },
    { key = "melee_haste", aura = 192 },
    { key = "cast_haste", aura = 65 },
    { key = "stats", aura = 29, misc = -1 },
    { key = "armor", aura = 22, misc = PHYSICAL },
    { key = "resist_fire", aura = 22, misc = FIRE },
    { key = "resist_frost", aura = 22, misc = FROST },
    { key = "resist_nature", aura = 22, misc = NATURE },
    { key = "resist_shadow", aura = 22, misc = SHADOW },
    { key = "dmg_done_pct", aura = 79, misc = ALL },
    { key = "dmg_taken_pct", aura = 87, misc = ALL },
    { key = "dmg_taken_fire_pct", aura = 87, misc = FIRE },
    { key = "heal_taken_pct", aura = 118 },
    { key = "spell_power", aura = 13, misc = 126 },
    { key = "spell_crit", aura = 57 },
    { key = "mana_regen", aura = 85, misc = 0 },
    { key = "absorb", aura = 69, misc = ALL },
    { key = "absorb_fire", aura = 69, misc = FIRE },
    { key = "absorb_frost", aura = 69, misc = FROST },
    { key = "thorns_nature", aura = 15, school = NATURE },
    { key = "max_health", aura = 34 },
    { key = "scale", aura = 61 },
    { key = "root", aura = 26 },
    { key = "stun", aura = 12 },
    { key = "fear", aura = 7 },
    { key = "confuse", aura = 5 },
    { key = "silence", aura = 27 },
    { key = "water_breathing", aura = 82 },
    { key = "water_walk", aura = 104 },
    { key = "feather_fall", aura = 105 },
    { key = "hit_chance", aura = 54 },
    { key = "threat", aura = 10, misc = ALL },
    { key = "stealth_detect", aura = 17 },
    { key = "swim_speed", aura = 58 },
    { key = "immune_root", aura = 77, misc = 7 },
    { key = "immune_stun", aura = 77, misc = 12 },
    { key = "immune_fear", aura = 77, misc = 5 },
    { key = "immune_silence", aura = 77, misc = 9 },
    { key = "immune_sleep", aura = 77, misc = 10 },
    { key = "immune_snare", aura = 77, misc = 11 },
    { key = "immune_disorient", aura = 77, misc = 2 },
}

-- How the RustWrath client names and draws each shape's aura (sent as RWROW spell_dbc rows; the
-- client's Spell.dbc has none of these ids). Instant shapes (nukes, heals) leave no aura.
local ICON = "Interface\\Icons\\"
local DISPLAY = {
    dot_fire = { "Burning", "Spell_Fire_Immolation" }, dot_frost = { "Frostbitten", "Spell_Frost_FrostShock" },
    dot_nature = { "Poisoned", "Spell_Nature_CorrosiveBreath" }, dot_shadow = { "Withering", "Spell_Shadow_ShadowWordPain" },
    dot_holy = { "Searing Light", "Spell_Holy_SearingLight" }, hot = { "Mending", "Spell_Nature_Rejuvenation" },
    speed = { "Swift", "Ability_Rogue_Sprint" }, slow = { "Slowed", "Spell_Nature_Slow" },
    melee_haste = { "Hastened", "Spell_Nature_BloodLust" }, cast_haste = { "Quickened", "Spell_Nature_Lightning" },
    stats = { "Fortified", "Spell_Nature_Regeneration" }, armor = { "Stoneskin", "Spell_Nature_StoneSkinTotem" },
    resist_fire = { "Fire Ward", "Spell_Fire_FireArmor" }, resist_frost = { "Frost Ward", "Spell_Frost_FrostWard" },
    resist_nature = { "Nature Ward", "Spell_Nature_ResistNature" }, resist_shadow = { "Shadow Ward", "Spell_Shadow_AntiShadow" },
    dmg_done_pct = { "Frenzied", "Spell_Shadow_UnholyFrenzy" }, dmg_taken_pct = { "Exposed", "Ability_Warrior_Sunder" },
    dmg_taken_fire_pct = { "Kindled", "Spell_Fire_SoulBurn" }, heal_taken_pct = { "Withered", "Spell_Shadow_AbominationExplosion" },
    spell_power = { "Focused", "Spell_Holy_MagicalSentry" }, spell_crit = { "Keen", "Spell_Holy_MindVision" },
    mana_regen = { "Clarity", "Spell_Nature_ManaRegenTotem" }, absorb = { "Halo", "Spell_Holy_PowerWordShield" },
    absorb_fire = { "Fireproof", "Spell_Fire_FireArmor" }, absorb_frost = { "Frostproof", "Spell_Frost_FrostArmor02" },
    thorns_nature = { "Charged", "Spell_Nature_LightningShield" }, max_health = { "Resized", "Spell_Nature_Strength" },
    scale = { "Resized", "Spell_Nature_Strength" }, root = { "Rooted", "Spell_Nature_StrangleVines" },
    stun = { "Stunned", "Spell_Frost_Stun" }, fear = { "Dread", "Spell_Shadow_PsychicScream" },
    confuse = { "Disoriented", "Spell_Shadow_MindSteal" }, silence = { "Silenced", "Spell_Holy_Silence" },
    water_breathing = { "Water Breathing", "Spell_Shadow_DemonBreath" }, water_walk = { "Skimming", "Spell_Frost_WindWalkOn" },
    feather_fall = { "Lightness", "Spell_Magic_FeatherFall" }, hit_chance = { "Ash in the Eyes", "Spell_Shadow_Teleport" },
    threat = { "Calm", "Spell_Nature_Sleep" }, stealth_detect = { "Radiant", "Spell_Holy_Restoration" },
    swim_speed = { "Gale", "Spell_Nature_Cyclone" }, immune_root = { "Unbound", "Spell_Holy_Restoration" },
    immune_stun = { "Steadfast", "Spell_Holy_Restoration" }, immune_fear = { "Fearless", "Spell_Holy_Restoration" },
    immune_silence = { "Clear Voice", "Spell_Holy_Restoration" }, immune_sleep = { "Wakeful", "Spell_Holy_Restoration" },
    immune_snare = { "Unhindered", "Spell_Holy_Restoration" }, immune_disorient = { "Clear Mind", "Spell_Holy_Restoration" },
}

local SHAPE_ID = {}
for i, s in ipairs(SHAPES) do
    s.id = SHAPE_FIRST + i - 1
    SHAPE_ID[s.key] = s.id
end

local READY = {} -- shape id -> true once the server has it

local function log(text)
    PrintInfo("[alchemy] " .. text)
end

-- Shapes --------------------------------------------------------------------------------------

local COLUMNS -- spell_dbc's columns in order, read once

local function columns()
    if COLUMNS then
        return COLUMNS
    end
    COLUMNS = {}
    local q = WorldDBQuery("SELECT COLUMN_NAME FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() "
        .. "AND TABLE_NAME = 'spell_dbc' ORDER BY ORDINAL_POSITION")
    if q then
        repeat
            table.insert(COLUMNS, q:GetString(0))
        until not q:NextRow()
    end
    return COLUMNS
end

-- One INSERT ... SELECT that copies the shell row with this shape's changes.
local function shape_sql(s)
    local instant = s.from == CLONE_NUKE or s.from == CLONE_HEAL
    local changes = {
        ID = tostring(s.id),
        Name_Lang_enUS = "'Alchemy " .. s.key .. "'",
        ImplicitTargetA_1 = "1", -- the caster: every shape is cast by the affected unit on itself
    }
    if not instant then
        changes.DurationIndex = "21" -- until removed: the timer in cast() ends it
    end
    if s.aura then
        changes.EffectAura_1 = tostring(s.aura)
    end
    if s.misc then
        changes.EffectMiscValue_1 = tostring(s.misc)
    end
    if s.school then
        changes.SchoolMask = tostring(s.school)
    end
    local list = {}
    for _, name in ipairs(columns()) do
        table.insert(list, changes[name] or ("`" .. name .. "`"))
    end
    return string.format("INSERT INTO spell_dbc SELECT %s FROM spell_dbc WHERE ID = %d",
        table.concat(list, ", "), s.from or CLONE_SELF_AURA)
end

-- Creates missing shape rows and loads every shape that the server does not have yet. Runs from a
-- CreateLuaEvent (the rw_native contract's world-update slot).
function E.ensure_shapes()
    if type(rw_native_apply) ~= "function" then
        log("effects unavailable: the rw_native bridge is not loaded")
        return false
    end
    if #columns() == 0 then
        log("effects unavailable: spell_dbc columns could not be read")
        return false
    end
    -- Rows first; then every shape the server does not have yet, in contiguous runs, so the spell
    -- post-processing runs once per run instead of once per shape.
    local made, loaded, missing = 0, 0, {}
    for _, s in ipairs(SHAPES) do
        if not WorldDBQuery("SELECT 1 FROM spell_dbc WHERE ID = " .. s.id) then
            WorldDBQuery(shape_sql(s))
            made = made + 1
        end
        if GetSpellInfo(s.id) then
            READY[s.id] = true
        else
            table.insert(missing, s.id)
        end
    end
    local i = 1
    while i <= #missing do
        local first, last = missing[i], missing[i]
        while missing[i + 1] == last + 1 do
            i = i + 1
            last = missing[i]
        end
        local ok, info = rw_native_apply_range("spell_dbc", first, last)
        if ok then
            for id = first, last do
                READY[id] = true
            end
            loaded = loaded + (last - first + 1)
        else
            log(string.format("shapes %d-%d unavailable: %s", first, last, tostring(info)))
        end
        i = i + 1
    end
    local ready = 0
    for _ in pairs(READY) do
        ready = ready + 1
    end
    log(string.format("effect shapes: %d created, %d loaded live, %d of %d ready", made, loaded, ready, #SHAPES))
    return ready == #SHAPES
end

-- Sends every shape's name and icon to one RustWrath client (`RWROW spell_dbc`), so its aura bar
-- can draw them. Stock clients ignore the whisper.
function E.send_displays(player)
    if type(rw_native_send_row) ~= "function" then
        return
    end
    for _, s in ipairs(SHAPES) do
        local d = DISPLAY[s.key]
        if d then
            rw_native_send_row(player, "spell_dbc", s.id, {
                { "name", d[1] }, { "icon", ICON .. d[2] }, { "school_mask", s.school or 1 },
            })
        end
    end
end

-- Applying ------------------------------------------------------------------------------------

-- Timers per unit, so a reapplied shape's old removal does not cut the new one short.
local GEN = {}

local function cast(unit, key, amount, duration_ms)
    local id = SHAPE_ID[key]
    if not id or not READY[id] or not unit or unit:IsDead() then
        return false
    end
    amount = math.floor(amount + 0.5)
    unit:RemoveAura(id)
    unit:CastCustomSpell(unit, id, true, amount)
    if duration_ms and duration_ms > 0 then
        local guid, map = unit:GetGUID(), unit:GetMap()
        local gkey = tostring(guid) .. ":" .. id
        GEN[gkey] = (GEN[gkey] or 0) + 1
        local gen = GEN[gkey]
        unit:RegisterEvent(function(_, _, _, u)
            if GEN[gkey] == gen then
                u:RemoveAura(id)
            end
        end, duration_ms, 1)
    end
    return true
end

-- Per-quality behaviour. `amt` is the damage/heal amount for one hit or tick, `s` the strength,
-- `d` the duration in ms. Harmful qualities have a `ward` form used when the brew carries Ward.
local Q = {}
local function q(id, apply, ward)
    Q[id] = { apply = apply, ward = ward }
end

local function pct(s, per, cap)
    return math.min(cap or 80, s * per)
end

q("warmth", function(u, s, amt, d) cast(u, "dot_fire", amt, d) end,
    function(u, s, amt, d) cast(u, "resist_fire", s * 12, d) end)
q("flame", function(u, s, amt) cast(u, "nuke_fire", amt * 2) end,
    function(u, s, amt, d) cast(u, "absorb_fire", amt * 3, d) end)
q("ember", function(u, s, amt, d) cast(u, "dmg_taken_fire_pct", pct(s, 3, 40), d) end,
    function(u, s, amt, d) cast(u, "resist_fire", s * 12, d) end)
q("ash", function(u, s, amt, d) cast(u, "hit_chance", -pct(s, 3, 40), d) end,
    function(u, s, amt, d) cast(u, "hit_chance", pct(s, 1, 10), d) end)
q("kindling", function(u, s, amt, d) cast(u, "dmg_taken_fire_pct", pct(s, 2, 30), d) end,
    function(u, s, amt, d) cast(u, "dmg_taken_fire_pct", -pct(s, 2, 30), d) end)

q("chill", function(u, s, amt, d) cast(u, "slow", pct(s, 5, 60), d); cast(u, "melee_haste", -pct(s, 3, 40), d) end,
    function(u, s, amt, d) cast(u, "resist_frost", s * 12, d) end)
q("frost", function(u, s, amt) cast(u, "nuke_frost", amt * 2) end,
    function(u, s, amt, d) cast(u, "absorb_frost", amt * 3, d) end)
q("rime", function(u, s, amt, d) cast(u, "root", 0, math.min(d, 2000 + s * 500)) end,
    function(u, s, amt, d) cast(u, "immune_root", 0, d) end)
q("brittle", function(u, s, amt, d) cast(u, "armor", -s * u:GetLevel() * 6, d) end,
    function(u, s, amt, d) cast(u, "armor", s * u:GetLevel() * 6, d) end)
q("numb", function(u, s, amt, d) cast(u, "dmg_done_pct", -pct(s, 3, 40), d) end,
    function(u, s, amt, d) cast(u, "dmg_taken_pct", -pct(s, 3, 40), d) end)

q("swiftness", function(u, s, amt, d) cast(u, "speed", pct(s, 5, 60), d) end)
q("haste", function(u, s, amt, d) cast(u, "melee_haste", pct(s, 3, 40), d); cast(u, "cast_haste", pct(s, 3, 40), d) end)
q("lightness", function(u, s, amt, d) cast(u, "feather_fall", 0, d) end)
q("skimming", function(u, s, amt, d) cast(u, "water_walk", 0, d) end)

q("vitality", function(u, s, amt, d) cast(u, "hot", amt, d) end)
q("mending", function(u, s, amt) cast(u, "heal", amt * 3) end)
q("growth", function(u, s, amt, d)
    cast(u, "max_health", s * u:GetLevel() * 3, d); cast(u, "scale", pct(s, 5, 50), d); cast(u, "slow", pct(s, 2, 20), d)
end)
q("breath", function(u, s, amt, d) cast(u, "water_breathing", 0, d) end)

q("rot", function(u, s, amt, d) cast(u, "dot_nature", amt, d) end,
    function(u, s, amt, d) cast(u, "resist_nature", s * 12, d) end)
q("venom", function(u, s, amt, d) cast(u, "dot_nature", amt, d) end,
    function(u, s, amt, d) cast(u, "resist_nature", s * 12, d) end)
q("wither", function(u, s, amt, d) cast(u, "heal_taken_pct", -pct(s, 5, 60), d) end,
    function(u, s, amt, d) cast(u, "heal_taken_pct", pct(s, 5, 60), d) end)
q("shrinking", function(u, s, amt, d)
    cast(u, "max_health", -s * u:GetLevel() * 3, d); cast(u, "scale", -pct(s, 4, 40), d); cast(u, "speed", pct(s, 2, 20), d)
end, function() end)
q("nausea", function(u, s, amt, d) cast(u, "melee_haste", -pct(s, 3, 40), d) end, function() end)

q("stone", function(u, s, amt, d) cast(u, "armor", s * u:GetLevel() * 6, d) end)
q("weight", function(u, s, amt, d) cast(u, "slow", pct(s, 2, 20), d) end)
q("root", function(u, s, amt, d) cast(u, "root", 0, math.min(d, 2000 + s * 500)) end,
    function(u, s, amt, d) cast(u, "immune_root", 0, d) end)
q("quake", function(u, s, amt) u:InterruptSpell(1); cast(u, "stun", 0, 500) end,
    function(u, s, amt, d) cast(u, "immune_stun", 0, d) end)

q("radiance", function(u, s, amt, d) cast(u, "stealth_detect", s * 5, d) end, function() end)
q("sanctity", function(u, s, amt)
    local double = u:GetTypeId() == 3 and (u:GetCreatureType() == 6 or u:GetCreatureType() == 3)
    cast(u, "nuke_holy", amt * 2 * (double and 2 or 1))
end, function(u, s, amt, d) cast(u, "resist_shadow", s * 12, d) end)
q("glare", function(u, s, amt) cast(u, "confuse", 0, 3000) end,
    function(u, s, amt, d) cast(u, "immune_disorient", 0, d) end)
q("purity", function(u) u:CastSpell(u, 527, true) end)
q("halo", function(u, s, amt, d) cast(u, "absorb", amt * 3, d) end)

q("clarity", function(u, s, amt, d) cast(u, "mana_regen", math.floor(amt / 3), d) end)
q("focus", function(u, s, amt, d) cast(u, "spell_power", s * 4 + u:GetLevel(), d); cast(u, "spell_crit", pct(s, 1, 10), d) end)
q("frenzy", function(u, s, amt, d) cast(u, "dmg_done_pct", pct(s, 3, 40), d); cast(u, "dmg_taken_pct", pct(s, 2, 30), d) end,
    function() end)
q("confusion", function(u, s, amt) cast(u, "confuse", 0, 2000 + s * 300) end,
    function(u, s, amt, d) cast(u, "immune_disorient", 0, d) end)
q("calm", function(u, s, amt, d) cast(u, "threat", -pct(s, 8, 80), d) end)
q("slumber", function(u, s, amt) cast(u, "stun", 0, 2000 + s * 400) end,
    function(u, s, amt, d) cast(u, "immune_sleep", 0, d) end)

q("spark", function(u, s, amt) cast(u, "nuke_nature", amt * 2) end,
    function(u, s, amt, d) cast(u, "resist_nature", s * 12, d) end)
q("charge", function(u, s, amt, d) cast(u, "thorns_nature", amt, d) end)
q("static", function(u, s, amt) cast(u, "silence", 0, 2000) end,
    function(u, s, amt, d) cast(u, "immune_silence", 0, d) end)
q("gale", function(u, s, amt, d) cast(u, "swim_speed", pct(s, 8, 80), d) end, function() end)
q("thunder", function(u, s, amt) cast(u, "stun", 0, 1500) end,
    function(u, s, amt, d) cast(u, "immune_stun", 0, d) end)

q("dread", function(u, s, amt) cast(u, "fear", 0, 3000) end,
    function(u, s, amt, d) cast(u, "immune_fear", 0, d) end)
q("void", function(u, s, amt) cast(u, "nuke_shadow", amt * 2) end,
    function(u, s, amt, d) cast(u, "resist_shadow", s * 12, d) end)
q("fade", function(u, s, amt, d) cast(u, "threat", -pct(s, 8, 80), d) end)

-- Not live yet: said once per use.
local NOT_LIVE = { recoil = true, vigor = true, grit = true, shade = true, gloom = true }

-- The base's shape (design, "Bases"): duration in ms and strength factor.
E.BASES = {
    potion = { ms = 30000, factor = 1 },
    elixir = { ms = 30 * 60000, factor = 0.3 },
    salve = { ms = 60000, factor = 0.75 },
    flask = { ms = 15000, factor = 1 },
    smoke = { ms = 30000, factor = 0.3 },
    trap = { ms = 15000, factor = 1 },
    oil = { ms = 15000, factor = 1 },
}

-- Applies a brew's effects to one unit. `brew` = { base = id, effects = { {kind, id, strength,
-- members}... } } as stored with the item. Returns a list of chat notes (effects not live yet).
function E.apply(unit, brew)
    local base = E.BASES[brew.base] or E.BASES.potion
    local mods = {}
    for _, e in ipairs(brew.effects) do
        if e.kind == "modifier" then
            mods[e.id] = true
        end
    end
    local factor, ms = base.factor, base.ms
    if mods.linger then
        ms, factor = ms * 2, factor * 0.6
    end
    if mods.fierce then
        ms, factor = ms * 0.5, factor * 1.5
    end
    local notes = {}
    local level = unit:GetLevel()
    local function run(id, strength)
        local def = Q[id]
        if NOT_LIVE[id] then
            table.insert(notes, id)
            return
        end
        if not def then
            return
        end
        local s = strength * factor
        local amt = s * (4 + 1.2 * level)
        local fn = (mods.ward and def.ward) or def.apply
        fn(unit, s, amt, ms)
    end
    local function once(scale)
        for _, e in ipairs(brew.effects) do
            local strength = e.strength or 1
            if e.kind == "quality" then
                run(e.id, strength * scale)
            elseif e.kind == "synergy" then
                local members = e.members or {}
                for _, m in ipairs(members) do
                    run(m, strength * scale / math.max(1, #members))
                end
            end
        end
    end
    local delay = mods.delay and 3000 or 0
    if delay > 0 then
        unit:RegisterEvent(function(_, _, _, u) E.apply_now(u, once, 1) end, delay, 1)
    else
        once(1)
    end
    if mods.echo then
        unit:RegisterEvent(function() once(0.5) end, delay + 5000, 1)
    end
    for _, m in ipairs({ "spread", "sticky", "contagion", "mirror" }) do
        if mods[m] then
            table.insert(notes, m)
        end
    end
    return notes
end

function E.apply_now(unit, fn, scale)
    fn(scale)
end

-- Mishaps (design, "Mishaps"): self-damage stops at 30% of maximum health.
local function capped(unit, amount)
    return math.min(amount, math.floor(unit:GetMaxHealth() * 0.3))
end

E.MISHAPS = {
    steam = function(player, level)
        local amount = capped(player, 30 + level * 8)
        cast(player, "nuke_fire", amount)
        for _, u in ipairs(player:GetUnfriendlyUnitsInRange(5) or {}) do
            cast(u, "nuke_fire", amount)
        end
        for _, u in ipairs(player:GetFriendlyUnitsInRange(5) or {}) do
            if u:GetGUID() ~= player:GetGUID() then
                cast(u, "nuke_fire", capped(u, amount))
            end
        end
        return "A burst of steam scalds you and everyone close by."
    end,
    flux = function(player)
        local giant = math.random() < 0.5
        cast(player, "scale", giant and 50 or -40, 120000)
        cast(player, giant and "slow" or "speed", 20, 120000)
        return giant and "You swell to a lumbering giant." or "You shrink, quick and small."
    end,
    flicker = function(player)
        cast(player, "stealth_detect", 0, 120000)
        return "You flicker with light: nothing hides you, and you hide from nothing."
    end,
    lurch = function(player)
        local a = math.random() * 2 * math.pi
        player:NearTeleport(player:GetX() + 10 * math.cos(a), player:GetY() + 10 * math.sin(a), player:GetZ() + 1,
            player:GetO())
        cast(player, "root", 0, 3000)
        return "The pot lurches you sideways and pins you there."
    end,
    sheep = function(player)
        -- Polymorph only targets enemies, so the sheep is a display swap plus a 10 s daze.
        player:SetDisplayId(856)
        cast(player, "confuse", 0, 10000)
        player:RegisterEvent(function(_, _, _, p) p:DeMorph() end, 10000, 1)
        return "Baa."
    end,
    grounded = function(player, level)
        cast(player, "nuke_nature", capped(player, 25 + level * 7))
        cast(player, "stun", 0, 2000)
        return "Lightning finds the pot, and you."
    end,
}

-- Which mishap a reacting family pair sets off.
local MISHAP_BY_PAIR = {
    ["cold:heat"] = "steam", ["decay:life"] = "flux", ["light:shadow"] = "flicker",
    ["earth:motion"] = "lurch", ["mind:mind"] = "sheep", ["earth:storm"] = "grounded",
}

function E.mishap_for(family_a, family_b, seeded_pick)
    local a, b = family_a, family_b
    if a > b then
        a, b = b, a
    end
    return MISHAP_BY_PAIR[a .. ":" .. b] or seeded_pick
end

E.NOT_LIVE = NOT_LIVE
E.SHAPE_ID = SHAPE_ID
return E
