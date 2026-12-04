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

Knockback (Recoil, Gale's push) is a self-cast KNOCK_BACK_DEST shape aimed at the effect's
source; Gloom shrinks a creature's aggro radius and drops the targets it can no longer see;
Contagion and Mirror are brew modifiers handled in E.apply.

Every quality is live. A synergy applies its members' effects at the synergy's strength until
its own effect is written.

Souls mode hooks (Vigor, Grit, Shade, Weight's poise, Quake's stance damage, Fade and Radiance in
crouch stealth) call rustwrath_souls.lua's RUSTWRATH_SOULS at call time; they act only in Souls
combat, and do nothing without that script.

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

-- A knockback tier: horizontal and vertical speed in yd/s.
local function knock_shape(tier, xy, z)
    return { key = "knock_" .. tier, from = CLONE_NUKE, misc = xy * 10, school = PHYSICAL, set = {
        Effect_1 = "144", EffectBasePoints_1 = tostring(z * 10), EffectDieSides_1 = "0", Targets = "64",
        ImplicitTargetB_1 = "0",
    } }
end

-- The shapes, in a fixed order: the id is SHAPE_FIRST + index - 1, so never reorder or remove a
-- line; append new shapes at the end. `set` holds extra spell_dbc column changes.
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
    -- Knockback tiers: SPELL_EFFECT_KNOCK_BACK_DEST (144) on the caster, pushed away from the
    -- cast's dest point (Targets 0x40 keeps the dest; cast with unit:CastSpellAoF). Horizontal
    -- speed is the misc value / 10, vertical the base points / 10 (Spell::EffectKnockBack).
    knock_shape(1, 7, 5), -- about 3.5 yd
    knock_shape(2, 10, 6), -- about 6 yd
    knock_shape(3, 14, 7), -- about 10 yd
    knock_shape(4, 18, 8), -- about 15 yd
    -- SPELL_AURA_EFFECT_IMMUNITY to both knockback effects: KNOCK_BACK (98) in effect 1,
    -- KNOCK_BACK_DEST (144) in effect 2. Blocks stock knockbacks too.
    { key = "immune_knockback", aura = 37, misc = 98, set = { Effect_2 = "6", EffectAura_2 = "37",
        EffectMiscValue_2 = "144", ImplicitTargetA_2 = "1", ImplicitTargetB_2 = "0", EffectBasePoints_2 = "0",
        EffectDieSides_2 = "0", EffectAuraPeriod_2 = "0", EffectRadiusIndex_2 = "0", EffectTriggerSpell_2 = "0" } },
    { key = "gloom", aura = 91 }, -- SPELL_AURA_MOD_DETECT_RANGE: a creature's aggro radius
    { key = "gloom_ward", aura = 4 }, -- dummy marker: Gloom checks for it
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
    immune_knockback = { "Anchored", "Spell_Nature_EarthBindTotem" }, gloom = { "Gloom", "Spell_Shadow_GatherShadows" },
    gloom_ward = { "Clear Sight", "Spell_Holy_MindVision" },
}

local SHAPE_ID = {}
for i, s in ipairs(SHAPES) do
    s.id = SHAPE_FIRST + i - 1
    SHAPE_ID[s.key] = s.id
end

-- Throw spells (phase 3, aiming): the use spell of flask and smoke brews. A ground-targeted
-- dummy (Targets 0x40, implicit target 87 TARGET_DEST_DEST) with the Iron Grenade's throw visual,
-- so the client raises its ground cursor with the area's circle and sends the point; the
-- spell itself does nothing, and rustwrath_alchemy.lua's cast hook reads the point with
-- spell:GetTargetDest() and sets the brew off there when the flask lands. Range and radius are
-- SpellRange/SpellRadius ids: flask 25 yd (34) and 6 yd (29), smoke 20 yd (3) and 8 yd (14).
local THROW_VISUAL, THROW_SPEED = 3819, 25
local THROWS = {
    flask = { id = 858100, name = "Throw Flask", range = 34, radius = 29, icon = "INV_Misc_Bomb_08",
        text = "Throw the flask at a point: it shatters in a 6 yard splash." },
    smoke = { id = 858101, name = "Throw Smoke", range = 3, radius = 14, icon = "INV_Misc_Bomb_05",
        text = "Throw the smoke at a point: an 8 yard cloud that lingers." },
    -- Range 12 is 5 yd, radius 26 the 4 yd burst.
    trap = { id = 858102, name = "Set Trap", range = 12, radius = 26, icon = "Spell_Fire_SelfDestruct",
        text = "Set the trap at a point up to 5 yards away: it arms in 2 seconds." },
}
local THROW_BASES = { "flask", "smoke", "trap" }
E.THROW_BASES = THROW_BASES
E.THROW_SPEED = THROW_SPEED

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

-- One INSERT ... SELECT that copies a shell row with the given column changes.
local function clone_sql(changes, from)
    local list = {}
    for _, name in ipairs(columns()) do
        table.insert(list, changes[name] or ("`" .. name .. "`"))
    end
    return string.format("INSERT INTO spell_dbc SELECT %s FROM spell_dbc WHERE ID = %d",
        table.concat(list, ", "), from)
end

local function sql_text(text)
    return "'" .. text:gsub("\\", "\\\\"):gsub("'", "''") .. "'"
end

local function throw_sql(t)
    return clone_sql({
        ID = tostring(t.id),
        Name_Lang_enUS = sql_text(t.name),
        Description_Lang_enUS = sql_text(t.text),
        Targets = "64",
        ImplicitTargetA_1 = "87",
        ImplicitTargetB_1 = "0",
        Effect_1 = "3", -- dummy: the cast hook does the work
        EffectAura_1 = "0",
        EffectRadiusIndex_1 = tostring(t.radius),
        RangeIndex = tostring(t.range),
        CastingTimeIndex = "1",
        DurationIndex = "0",
        SpellVisualID_1 = tostring(THROW_VISUAL),
        Speed = tostring(THROW_SPEED),
        SchoolMask = "1",
    }, CLONE_NUKE)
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
    for column, value in pairs(s.set or {}) do
        changes[column] = value
    end
    return clone_sql(changes, s.from or CLONE_SELF_AURA)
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
    local rows = {}
    for _, s in ipairs(SHAPES) do
        table.insert(rows, { id = s.id, sql = shape_sql, row = s })
    end
    for _, base in ipairs(THROW_BASES) do
        table.insert(rows, { id = THROWS[base].id, sql = throw_sql, row = THROWS[base] })
    end
    local made, loaded, missing = 0, 0, {}
    for _, r in ipairs(rows) do
        if not WorldDBQuery("SELECT 1 FROM spell_dbc WHERE ID = " .. r.id) then
            WorldDBQuery(r.sql(r.row or SHAPES[r.id - SHAPE_FIRST + 1]))
            made = made + 1
        end
        if GetSpellInfo(r.id) then
            READY[r.id] = true
        else
            table.insert(missing, r.id)
        end
    end
    local i = 1
    while i <= #missing do
        local first, last = missing[i], missing[i]
        while missing[i + 1] == last + 1 do
            i = i + 1
            last = missing[i]
        end
        -- Straight through the module, not rw_native_apply_range: the bridge broadcasts spell rows
        -- to every online player and replays them at every login (rw_native_live_spell, 2026-12-04),
        -- which for ~550 shapes and ~1500 playerbots is a whisper storm, and its rows carry no
        -- icon. Alchemy sends its own named, iconed rows on the window's HELLO (send_displays).
        local sub = type(rw_native) == "table" and rw_native.spell_dbc
        local ok, info
        if sub and type(sub.upsert_range) == "function" then
            ok, info = sub.upsert_range(first, last)
        else
            ok, info = rw_native_apply_range("spell_dbc", first, last)
        end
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
    log(string.format("effect shapes and throws: %d created, %d loaded live, %d of %d ready", made, loaded,
        ready, #rows))
    return ready == #rows
end

-- The use spell for a brew base: the throw spell for flask and smoke once it is live, else nil
-- (the item falls back to the self-cast dummy and the old aim: selection or 8 yd ahead).
function E.throw_spell(base)
    local t = THROWS[base]
    return t and READY[t.id] and t.id or nil
end

-- Which base a throw spell belongs to, for the cast hook.
function E.throw_base(spell_id)
    for base, t in pairs(THROWS) do
        if t.id == spell_id then
            return base
        end
    end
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
    E.send_throws(player)
end

-- The throws' targeting, so the client raises the ground cursor with the right circle. Three
-- rows: cheap enough to send to everyone in world when the script loads, so a client already in
-- world when the throws went live gets them too (found live: no circle until a relog).
function E.send_throws(player)
    if type(rw_native_send_row) ~= "function" then
        return
    end
    for _, t in pairs(THROWS) do
        rw_native_send_row(player, "spell_dbc", t.id, {
            { "name", t.name }, { "icon", ICON .. t.icon }, { "school_mask", 1 },
            { "targets", 64 }, { "implicit_target", 87 }, { "range_index", t.range },
            { "radius_index", t.radius }, { "description", t.text },
        })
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
    if key == "slow" then
        -- Aura 33 only counts its most NEGATIVE amount (GetMaxNegativeAuraModifier): a positive
        -- slow did nothing (found 2026-12-04). Callers pass the slow as a positive percent.
        amount = -math.abs(amount)
    end
    unit:RemoveAura(id)
    unit:CastCustomSpell(unit, id, true, amount)
    if duration_ms and duration_ms > 0 then
        -- The shape's own duration is "until removed"; giving the aura its real duration lets the
        -- client draw a countdown. The timer below stays as the backstop.
        local aura = unit:GetAura(id)
        if aura then
            aura:SetMaxDuration(duration_ms)
            aura:SetDuration(duration_ms)
        end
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

-- Knockback away from the effect's source (`brew.source`, a point: an area's centre, the oil
-- wielder, the unit a Contagion jumped from, the holder a Mirror hit came off). Without one (a
-- drunk potion, a salve) Recoil throws the unit backwards and Gale carries it forwards, which
-- suits Gale's synergies (Wind Step's long jumps, Featherfall's glide). The unit casts the knock
-- shape on itself with the push origin as the dest, so no other caster enters combat. Rooted
-- units, bosses and giants are not moved (Spell::EffectKnockBack); Anchored makes it miss.
local function knock(u, s, brew, shift, forward)
    if u:HasAura(SHAPE_ID.immune_knockback) then
        return
    end
    -- Souls' Weight makes a unit steady: it is not knocked back. Looked up at call time, since
    -- rustwrath_souls.lua may load later or not at all.
    local souls = RUSTWRATH_SOULS
    if type(souls) == "table" and type(souls.steady) == "function" and souls.steady(u) then
        return
    end
    local tier = (s < 2 and 1) or (s < 4 and 2) or (s < 7 and 3) or 4
    tier = math.max(1, tier - (shift or 0))
    local id = SHAPE_ID["knock_" .. tier]
    if not READY[id] or u:IsDead() then
        return
    end
    local x, y, z = u:GetX(), u:GetY(), u:GetZ()
    local src = brew and brew.source
    local sx, sy
    if src and (src.x - x) ^ 2 + (src.y - y) ^ 2 > 0.25 then
        sx, sy = src.x, src.y
    else
        local o, sign = u:GetO(), forward and -1 or 1
        sx, sy = x + sign * math.cos(o), y + sign * math.sin(o)
    end
    u:CastSpellAoF(sx, sy, z, id, true)
end

local function knock_ward(u, s, amt, d)
    cast(u, "immune_knockback", 0, d)
end

-- Gloom: the unit can't see far. A creature's aggro radius shrinks (SPELL_AURA_MOD_DETECT_RANGE;
-- the core keeps it at least 5 yd), and if it is fighting it loses track of every target on its
-- threat list beyond its sight; with nobody left in sight it evades. With rustwrath_souls.lua
-- loaded, a creature also sees crouch-hidden players from less far (RUSTWRATH_SOULS.modify
-- "sight"). Players get the aura only.
local function gloom(u, s, amt, d)
    if u:HasAura(SHAPE_ID.gloom_ward) then
        return
    end
    cast(u, "gloom", -math.min(30, s * 5), d)
    if u:GetTypeId() ~= 3 then
        return
    end
    local souls = RUSTWRATH_SOULS
    if type(souls) == "table" and type(souls.modify) == "function" then
        souls.modify(u, "sight", math.max(0.25, 1 - s * 0.1), d)
    end
    if not u:IsInCombat() then
        return
    end
    local sight = math.max(5, 20 - s * 3)
    for _, v in ipairs(u:GetThreatList() or {}) do
        if u:GetDistance(v) > sight then
            u:ClearThreat(v)
        end
    end
end

local function gloom_ward(u, s, amt, d)
    u:RemoveAura(SHAPE_ID.gloom)
    cast(u, "gloom_ward", 0, d)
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
q("recoil", function(u, s, amt, d, brew) knock(u, s, brew) end, knock_ward)

q("vitality", function(u, s, amt, d) cast(u, "hot", amt, d) end)
q("mending", function(u, s, amt) cast(u, "heal", amt * 3) end)
q("growth", function(u, s, amt, d)
    cast(u, "max_health", s * u:GetLevel() * 3, d); cast(u, "scale", pct(s, 5, 50), d); cast(u, "slow", pct(s, 2, 20), d)
end)
q("breath", function(u, s, amt, d) cast(u, "water_breathing", 0, d) end)

-- Souls mode hooks: rustwrath_souls.lua loads after this file, so its RUSTWRATH_SOULS is looked up
-- at call time. Its modifiers do something only in Souls combat; without the script, nothing.
local function souls_hook(fn, ...)
    local S = RUSTWRATH_SOULS
    if type(S) == "table" and type(S[fn]) == "function" then
        return S[fn](...)
    end
end

-- Stamina regen, guard cost and poise are client-side percentages (AURA messages).
q("vigor", function(u, s, amt, d) souls_hook("modify", u, "regen", 100 + pct(s, 15, 150), d) end)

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
q("weight", function(u, s, amt, d)
    cast(u, "slow", pct(s, 2, 20), d)
    -- Poise up (a creature's stance), and steady: RUSTWRATH_SOULS.steady(u) refuses a knockback.
    souls_hook("modify", u, "poise", 100 + pct(s, 10, 100), d)
    souls_hook("modify", u, "steady", 1, d)
end)
q("root", function(u, s, amt, d) cast(u, "root", 0, math.min(d, 2000 + s * 500)) end,
    function(u, s, amt, d) cast(u, "immune_root", 0, d) end)
q("quake", function(u, s, amt)
    u:InterruptSpell(1)
    -- A creature fighting a Souls player: its strike windup breaks off and it takes stance damage
    -- (a full-motion hit is 10).
    souls_hook("stagger", u, math.min(60, s * 8))
    cast(u, "stun", 0, 500)
end, function(u, s, amt, d) cast(u, "immune_stun", 0, d) end)
q("grit", function(u, s, amt, d) souls_hook("modify", u, "guard", 100 - pct(s, 6, 60), d) end)

-- Radiance's glow: a glowing player can't crouch-hide; a glowing creature sees hidden players
-- farther. Its ward keeps a glow from revealing you.
q("radiance", function(u, s, amt, d)
    cast(u, "stealth_detect", s * 5, d)
    souls_hook("modify", u, "glow", 1 + pct(s, 10, 100) / 100, d)
end, function(u, s, amt, d) souls_hook("modify", u, "unrevealed", 1, d) end)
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
-- Gale's push is one knockback tier lighter than Recoil's at the same strength.
q("gale", function(u, s, amt, d, brew) cast(u, "swim_speed", pct(s, 8, 80), d); knock(u, s, brew, 1, true) end,
    knock_ward)
q("thunder", function(u, s, amt) cast(u, "stun", 0, 1500) end,
    function(u, s, amt, d) cast(u, "immune_stun", 0, d) end)

q("gloom", gloom, gloom_ward)
q("dread", function(u, s, amt) cast(u, "fear", 0, 3000) end,
    function(u, s, amt, d) cast(u, "immune_fear", 0, d) end)
q("void", function(u, s, amt) cast(u, "nuke_shadow", amt * 2) end,
    function(u, s, amt, d) cast(u, "resist_shadow", s * 12, d) end)
q("fade", function(u, s, amt, d)
    cast(u, "threat", -pct(s, 8, 80), d)
    -- Out of combat, a brief invisibility: crouch stealth builds no suspicion for 2-6 s.
    if not u:IsInCombat() then
        souls_hook("modify", u, "unseen", 1, math.min(d, 2000 + s * 500, 6000))
    end
end)
q("shade", function(u, s, amt, d) souls_hook("modify", u, "suspicion", 1 - pct(s, 6, 60) / 100, d) end)

-- Not live yet: said once per use.
local NOT_LIVE = {}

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

-- Modifiers that act through E.apply ------------------------------------------------------------

local WORLD_TRIGGER = 12999 -- the areas' invisible centre (below): never a Contagion target

local function where(u)
    return { x = u:GetX(), y = u:GetY(), z = u:GetZ() }
end

-- A copy of the brew without the given modifiers: what a jump or a reflection carries.
local function without(brew, drop, extra)
    local effects = {}
    for _, e in ipairs(brew.effects) do
        if not (e.kind == "modifier" and drop[e.id]) then
            table.insert(effects, e)
        end
    end
    extra = extra or {}
    extra.effects = effects
    return setmetatable(extra, { __index = brew })
end

-- Contagion: when the effects end on a unit (the brew's duration after they land), they jump
-- once, at full strength, to a random unit within 5 yd that is friendly to it, so a plague
-- spreads among foes and a blessing among friends. Reapplying the same brew (a smoke cloud's
-- pulses) restarts the wait, so it jumps when the unit is really clear. The jumped copy carries
-- no Contagion or Delay, and its source (for Recoil) is the unit it came from.
local JUMPS = {}

local function contagion(unit, brew, after_ms)
    local key = tostring(unit:GetGUID()) .. ":" .. tostring(brew.effects)
    JUMPS[key] = (JUMPS[key] or 0) + 1
    local gen = JUMPS[key]
    unit:RegisterEvent(function(_, _, _, u)
        if JUMPS[key] ~= gen then
            return
        end
        JUMPS[key] = nil
        local me, near = tostring(u:GetGUID()), {}
        for _, v in ipairs(u:GetFriendlyUnitsInRange(5) or {}) do
            if tostring(v:GetGUID()) ~= me and v:GetEntry() ~= WORLD_TRIGGER and not v:IsDead() then
                table.insert(near, v)
            end
        end
        if #near == 0 then
            return
        end
        local to = near[math.random(1, #near)]
        E.apply(to, without(brew, { contagion = true, delay = true }, { source = where(u) }))
        log(string.format("contagion: %s -> %s", u:GetName(), to:GetName()))
    end, after_ms, 1)
end

-- Mirror: while the effects last on a unit, whoever lands a melee hit on it gets the same
-- effects at half strength (`scale`), at most once per attacker every 2 s, pushed away from the
-- holder if they include Recoil. A reflection carries no Mirror, Contagion, Echo or Delay.
local MIRRORS = {} -- holder GUID string -> { brew, gen, from (ms), hit = { attacker -> ms } }
local MIRROR_EVERY = 2000

local function mirror(unit, brew, delay, ms)
    local key = tostring(unit:GetGUID())
    local gen = ((MIRRORS[key] and MIRRORS[key].gen) or 0) + 1
    MIRRORS[key] = {
        brew = without(brew, { mirror = true, contagion = true, echo = true, delay = true }, { scale = 0.5 }),
        gen = gen, from = GetCurrTime() + delay, hit = {},
    }
    unit:RegisterEvent(function()
        if MIRRORS[key] and MIRRORS[key].gen == gen then
            MIRRORS[key] = nil
        end
    end, delay + ms, 1)
end

-- Called from the melee hooks below, inside the damage calculation: only GUIDs and points are
-- kept, and the effects land on the attacker's next update.
local function mirror_hit(attacker, holder)
    local m = MIRRORS[tostring(holder:GetGUID())]
    local now = GetCurrTime()
    if not m or now < m.from then
        return
    end
    local akey = tostring(attacker:GetGUID())
    if m.hit[akey] and now - m.hit[akey] < MIRROR_EVERY then
        return
    end
    m.hit[akey] = now
    local reflected = setmetatable({ source = where(holder) }, { __index = m.brew })
    attacker:RegisterEvent(function(_, _, _, a)
        if not a:IsDead() then
            E.apply(a, reflected)
        end
    end, 1, 1)
end

-- Melee hooks. A player's hit: PLAYER_EVENT_ON_DEAL_DAMAGE with DIRECT_DAMAGE (white melee,
-- after the hit roll). A creature's hit: mod-ale's ALL_CREATURE_EVENT_ON_DEAL_DAMAGE is never
-- called (ALE_SC.cpp's DealDamage only calls the per-entry creature hook), so the swing hook
-- (ALL_CREATURE_EVENT_ON_MODIFY_MELEE_DAMAGE, before the roll) marks the swing and the damage
-- hook (ALL_CREATURE_EVENT_ON_DAMAGE, real damage dealt) confirms it landed.
local PLAYER_EVENT_ON_DEAL_DAMAGE_MIRROR = 72
local ALL_CREATURE_EVENT_ON_DAMAGE = 7
local ALL_CREATURE_EVENT_ON_MODIFY_MELEE_DAMAGE = 10
local SWINGS = {} -- creature GUID string -> target GUID string

RegisterPlayerEvent(PLAYER_EVENT_ON_DEAL_DAMAGE_MIRROR, function(_, player, target, damage, damage_type)
    if next(MIRRORS) == nil or damage_type ~= 0 or not target or damage == 0 then
        return
    end
    mirror_hit(player, target)
end)

RegisterAllCreatureEvent(ALL_CREATURE_EVENT_ON_MODIFY_MELEE_DAMAGE, function(_, creature, target)
    if next(MIRRORS) == nil or not target then
        return
    end
    local tkey = tostring(target:GetGUID())
    SWINGS[tostring(creature:GetGUID())] = MIRRORS[tkey] and tkey or nil
end)

RegisterAllCreatureEvent(ALL_CREATURE_EVENT_ON_DAMAGE, function(_, creature, target, damage)
    if next(SWINGS) == nil or not target then
        return
    end
    local ckey = tostring(creature:GetGUID())
    local marked = SWINGS[ckey]
    if not marked then
        return
    end
    SWINGS[ckey] = nil
    if damage > 0 and marked == tostring(target:GetGUID()) then
        mirror_hit(creature, target)
    end
end)

-- Applies a brew's effects to one unit. `brew` = { base = id, effects = { {kind, id, strength,
-- members}... } } as stored with the item. Returns a list of chat notes (effects not live yet).
-- Optional fields set by the callers: `only` ("helpful"), `ms` (duration override), `source`
-- (the point Recoil and Gale push away from) and `scale` (a strength multiplier, Mirror's 0.5).
-- Wave files that must stop a brew from landing on a unit (a haze that holds brews, a bearer
-- that smoke misses) register a filter with E.before_apply(fn(unit, brew) -> false to block)
-- instead of replacing E.apply. Filters run in registration order; an error allows the brew.
local APPLY_FILTERS = {}
function E.before_apply(fn)
    table.insert(APPLY_FILTERS, fn)
end

-- Brew modifiers added by wave files (their catalysts carry `brew = true` in the data's
-- `modifiers`). E.define_modifier(id, def), def fields, all optional, all pcalled:
--   scale(ctx)                      before effects run; may change ctx.factor and ctx.ms
--                                   (ctx = { unit, brew, mods, factor, ms })
--   each(u, effect_id, s, ctx)      per effect; return a new strength, or false to skip it
--   after(unit, brew, ctx)          once, after the effects were applied (or scheduled)
-- The built-in modifiers (ward, linger, fierce, delay, echo, contagion, mirror) stay in E.apply.
local MODIFIERS = {}
function E.define_modifier(id, def)
    MODIFIERS[id] = def
end

function E.apply(unit, brew)
    for _, f in ipairs(APPLY_FILTERS) do
        local ok, verdict = pcall(f, unit, brew)
        if ok and verdict == false then
            return {}
        end
    end
    local base = E.BASES[brew.base] or E.BASES.potion
    local mods = {}
    for _, e in ipairs(brew.effects) do
        if e.kind == "modifier" then
            mods[e.id] = true
        end
    end
    local factor, ms = base.factor * (brew.scale or 1), brew.ms or base.ms
    if mods.linger then
        ms, factor = ms * 2, factor * 0.6
    end
    if mods.fierce then
        ms, factor = ms * 0.5, factor * 1.5
    end
    local ctx = { unit = unit, brew = brew, mods = mods, factor = factor, ms = ms }
    local extra = {}
    for id in pairs(mods) do
        local d = MODIFIERS[id]
        if d then
            table.insert(extra, d)
            if d.scale then
                pcall(d.scale, ctx)
            end
        end
    end
    if type(ctx.factor) == "number" and ctx.factor > 0 then
        factor = ctx.factor
    end
    if type(ctx.ms) == "number" and ctx.ms > 0 then
        ms = ctx.ms
    end
    ctx.factor, ctx.ms = factor, ms
    local notes = {}
    local level = unit:GetLevel()
    -- Area uses (flask, smoke, trap, oil) send helpful effects to friends and everything to foes:
    -- `brew.only` = "helpful" skips harmful qualities. Ward makes every effect protective.
    local function wanted(id)
        if brew.only ~= "helpful" or mods.ward or not brew.is_harmful then
            return true
        end
        return not brew.is_harmful(id)
    end
    -- `u` is passed in rather than captured: Delay and Echo run later, from the unit's own event,
    -- when the object E.apply was given may no longer be valid.
    local function run(u, id, strength)
        local def = Q[id]
        if not wanted(id) then
            return
        end
        if NOT_LIVE[id] then
            table.insert(notes, id)
            return
        end
        if not def then
            return
        end
        local s = strength * factor
        for _, d in ipairs(extra) do
            if d.each then
                local ok, v = pcall(d.each, u, id, s, ctx)
                if ok and v == false then
                    return
                elseif ok and type(v) == "number" and v > 0 then
                    s = v
                end
            end
        end
        local amt = s * (4 + 1.2 * level)
        -- Ward picks the protective form. A HARMFUL effect without one does nothing under Ward:
        -- falling back to its harmful form would land it on allies (Ward splashes reach friends;
        -- found 2026-12-04). Helpful effects keep their own form under Ward.
        local fn
        if mods.ward then
            fn = def.ward
            if not fn and not (brew.is_harmful and brew.is_harmful(id)) then
                fn = def.apply
            end
        else
            fn = def.apply
        end
        if not fn then
            return
        end
        fn(u, s, amt, ms, brew)
    end
    local function once(u, scale)
        for _, e in ipairs(brew.effects) do
            local strength = e.strength or 1
            if e.kind == "quality" then
                run(u, e.id, strength * scale)
            elseif e.kind == "synergy" then
                local members = e.members or {}
                for _, m in ipairs(members) do
                    run(u, m, strength * scale / math.max(1, #members))
                end
            end
        end
    end
    local delay = mods.delay and 3000 or 0
    if delay > 0 then
        unit:RegisterEvent(function(_, _, _, u) once(u, 1) end, delay, 1)
    else
        once(unit, 1)
    end
    if mods.echo then
        unit:RegisterEvent(function(_, _, _, u) once(u, 0.5) end, delay + 5000, 1)
    end
    if mods.contagion then
        contagion(unit, brew, delay + ms)
    end
    for _, d in ipairs(extra) do
        if d.after then
            pcall(d.after, unit, brew, ctx)
        end
    end
    if mods.mirror then
        mirror(unit, brew, delay, ms)
    end
    return notes
end

-- Area uses -----------------------------------------------------------------------------------
-- A splash, cloud or trap is centred on an invisible trigger creature (World Invisible Trigger,
-- 12999) that takes the user's faction, so "friendly" and "unfriendly" are the user's own view.
-- Helpful effects reach friends; foes get every effect (design, "Who's hit").

local TRIGGER = 12999
local TEMPSUMMON_TIMED_DESPAWN = 3

local function mods_of(brew)
    local mods = {}
    for _, e in ipairs(brew.effects) do
        if e.kind == "modifier" then
            mods[e.id] = true
        end
    end
    return mods
end

local function merge(into, list)
    for _, n in ipairs(list) do
        into[n] = true
    end
end

local function centre(user, x, y, z, ms)
    local t = user:SpawnCreature(TRIGGER, x, y, z, 0, TEMPSUMMON_TIMED_DESPAWN, ms)
    if t then
        t:SetFaction(user:GetFaction())
    end
    return t
end

-- Chat feedback, until phase 3 draws splashes, clouds and traps.
local function tell(player, text)
    if player then
        player:SendBroadcastMessage("|cffb07cff[Alchemy]|r " .. text)
    end
end

-- One pulse at `t`: helpful effects on friends, every effect on foes. Returns a set of notes and
-- how many friends and foes it reached.
local function pulse(t, brew, radius)
    local notes, friends, foes = {}, 0, 0
    -- The centre is what Recoil and Gale push away from.
    local source = { x = t:GetX(), y = t:GetY(), z = t:GetZ() }
    local helpful = setmetatable({ only = "helpful", source = source }, { __index = brew })
    local all = setmetatable({ source = source }, { __index = brew })
    for _, u in ipairs(t:GetFriendlyUnitsInRange(radius) or {}) do
        if u:GetEntry() ~= TRIGGER then
            merge(notes, E.apply(u, helpful))
            friends = friends + 1
        end
    end
    for _, u in ipairs(t:GetUnfriendlyUnitsInRange(radius) or {}) do
        if u:GetEntry() ~= TRIGGER then
            merge(notes, E.apply(u, all))
            foes = foes + 1
        end
    end
    return notes, friends, foes
end

local function note_list(set)
    local list = {}
    for n in pairs(set) do
        table.insert(list, n)
    end
    return list
end

-- Flask: a 6 yd splash at the point (15 s effects). Spread widens it by half.
function E.flask(user, brew, x, y, z)
    local radius = mods_of(brew).spread and 9 or 6
    local t = centre(user, x, y, z, 2000)
    if not t then
        tell(user, "The flask finds nowhere to land.")
        return {}
    end
    local set, friends, foes = pulse(t, brew, radius)
    t:DespawnOrUnsummon(0)
    tell(user, string.format("The flask bursts: %d friendly and %d hostile caught in the splash.", friends, foes))
    return note_list(set)
end

-- Smoke: an 8 yd cloud for 30 s (x1.5 with Sticky) that pulses every 3 s at the base's x0.3.
function E.smoke(user, brew, x, y, z)
    local mods = mods_of(brew)
    local radius = mods.spread and 12 or 8
    local ms = mods.sticky and 45000 or 30000
    local t = centre(user, x, y, z, ms + 1000)
    if not t then
        return {}
    end
    local timed = setmetatable({ ms = 3500 }, { __index = brew })
    local set, friends, foes = pulse(t, timed, radius)
    t:RegisterEvent(function(_, _, _, cloud) pulse(cloud, timed, radius) end, 3000, math.floor(ms / 3000))
    tell(user, string.format("A cloud spreads for %d s: %d friendly and %d hostile inside now.",
        math.floor(ms / 1000), friends, foes))
    return note_list(set)
end

-- Trap: placed at the user's feet; arms after 2 s, lasts 2 min; the first foe within 3 yd sets it
-- off, hitting everything within 4 yd (6 with Spread). Sticky fires it twice. At most 3 per user.
local TRAPS = {}

-- Why this player can't set another trap, or nil. Checked at item use too, before the aimed
-- trap's cast uses the item up.
function E.trap_full(user)
    local live = 0
    for _ in pairs(TRAPS[user:GetGUIDLow()] or {}) do
        live = live + 1
    end
    if live >= 3 then
        return "You already have three traps set."
    end
end

-- Sets a trap at x, y, z (the aimed point), or at the user's feet.
function E.trap(user, brew, x, y, z)
    local owner = user:GetGUIDLow()
    TRAPS[owner] = TRAPS[owner] or {}
    local full = E.trap_full(user)
    if full then
        return nil, full
    end
    local mods = mods_of(brew)
    local radius = mods.spread and 6 or 4
    local shots = mods.sticky and 2 or 1
    if not x then
        x, y, z = user:GetX(), user:GetY(), user:GetZ()
    end
    local t = centre(user, x, y, z, 120000)
    if not t then
        return nil, "The trap won't sit here."
    end
    local key = tostring(t:GetGUID())
    local owner_guid = user:GetGUID()
    TRAPS[owner][key] = true
    local armed_at = os.time() + 2
    t:RegisterEvent(function(_, _, _, trap)
        if os.time() < armed_at or shots <= 0 then
            return
        end
        local near = trap:GetUnfriendlyUnitsInRange(3) or {}
        if #near > 0 then
            local _, friends, foes = pulse(trap, brew, radius)
            tell(GetPlayerByGUID(owner_guid), string.format("Your trap goes off on %s: %d hostile and %d friendly caught.",
                near[1]:GetName(), foes, friends))
            shots = shots - 1
            if shots <= 0 then
                TRAPS[owner][key] = nil
                trap:DespawnOrUnsummon(0)
            end
        end
    end, 500, 240)
    t:RegisterEvent(function() TRAPS[owner][key] = nil end, 119000, 1)
    return {}
end

-- Oil: coats the weapon for 60 s or 20 melee hits (40 with Sticky). Each hit applies the helpful
-- effects to the wearer and fills a buildup meter on the target; five hits fill it and the
-- harmful effects land on the target.
local OILS = {}
local BUILD = {}
local PLAYER_EVENT_ON_DEAL_DAMAGE = 72
local DIRECT_DAMAGE = 0

function E.oil(user, brew)
    local mods = mods_of(brew)
    OILS[user:GetGUIDLow()] = { brew = brew, hits = mods.sticky and 40 or 20, until_ = os.time() + 60 }
    return {}
end

local function on_deal_damage(_, player, target, damage, damage_type)
    if damage_type ~= DIRECT_DAMAGE or not target then
        return
    end
    local coat = OILS[player:GetGUIDLow()]
    if not coat then
        return
    end
    if coat.hits <= 0 or os.time() > coat.until_ then
        OILS[player:GetGUIDLow()] = nil
        player:SendBroadcastMessage("Your weapon's alchemical coat wears off.")
        return
    end
    coat.hits = coat.hits - 1
    -- Hook arguments are only valid during the hook: keep the target's GUID, not the object.
    local target_guid = target:GetGUID()
    local tguid = tostring(target_guid)
    local brew = coat.brew
    -- Out of the damage calculation: the next object update applies the effects.
    player:RegisterEvent(function(_, _, _, p)
        E.apply(p, setmetatable({ only = "helpful", ms = 15000 }, { __index = brew }))
        BUILD[tguid] = (BUILD[tguid] or 0) + 20
        local t = p:GetMap():GetWorldObject(target_guid)
        if BUILD[tguid] >= 100 then
            BUILD[tguid] = 0
            if t and not t:IsDead() then
                -- Recoil and Gale push the target away from the wielder.
                E.apply(t, setmetatable({ source = where(p) }, { __index = brew }))
                tell(p, "The oil's buildup bursts on " .. t:GetName() .. ".")
            end
        elseif BUILD[tguid] == 20 and t then
            tell(p, "The oil starts to build up on " .. t:GetName() .. " (5 hits).")
        end
    end, 1, 1)
end

RegisterPlayerEvent(PLAYER_EVENT_ON_DEAL_DAMAGE, on_deal_damage)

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

-- Extension API for the wave files (rustwrath_alchemy_w<N>_*.lua): they load after this file
-- (alphabetical) and before the engine's setup event, so what they register is in place when the
-- shapes are made live and the recipes are built.
--   E.define(id, apply, ward)  an effect's behaviour; apply/ward get (unit, strength, amount, ms,
--                              brew) like the built-in ones. The effect's data row (name, texts,
--                              anchor, harmful) goes into RUSTWRATH_ALCHEMY_DATA.effects.
--   E.shape(s)                 a spell_dbc shape with a FIXED id (each wave file owns a block of
--                              858200-859999; never positional, so load order can't move ids):
--                              { id, key, from = E.CLONE.<kind>, aura, misc, school, set = {column =
--                              value}, display = { name, icon } }. Cast it with E.cast(unit, key,
--                              amount, ms).
--   E.pct(s, per, cap), E.cast, E.knock(unit, s, brew, shift, forward), E.CLONE: shared helpers.
E.define = q
E.pct = pct
E.cast = cast
E.knock = knock
E.CLONE = { self_aura = CLONE_SELF_AURA, dot = CLONE_DOT, hot = CLONE_HOT, nuke = CLONE_NUKE,
    heal = CLONE_HEAL }

-- Damage and heal hubs: every wave file adds its rewrite here instead of registering its own
-- hook, so two effects on one hit chain cleanly (each sees the amount the previous one left).
-- fn(attacker_or_healer, victim_or_receiver, amount) returns a new amount or nil. The hooks fire
-- for every damage or heal that has a source (Unit::DealDamage / HealBySpell), before health
-- changes; a failing fn is skipped and logged once.
local DAMAGE_FNS, HEAL_FNS, FAILED = {}, {}, {}
local function chain(list, a, b, amount)
    local v = amount
    for i, fn in ipairs(list) do
        local ok, r = pcall(fn, a, b, v)
        if ok then
            if type(r) == "number" then
                v = math.max(0, math.floor(r + 0.5))
            end
        elseif not FAILED[fn] then
            FAILED[fn] = true
            log("damage/heal hub: handler " .. i .. " failed: " .. tostring(r))
        end
    end
    if v ~= amount then
        return v
    end
end
function E.on_damage(fn)
    table.insert(DAMAGE_FNS, fn)
end
function E.on_heal(fn)
    table.insert(HEAL_FNS, fn)
end
RegisterPlayerEvent(66, function(_, attacker, victim, damage) -- PLAYER_EVENT_ON_DAMAGE
    if #DAMAGE_FNS > 0 then
        return chain(DAMAGE_FNS, attacker, victim, damage)
    end
end)
RegisterAllCreatureEvent(7, function(_, attacker, victim, damage) -- ALL_CREATURE_EVENT_ON_DAMAGE
    if #DAMAGE_FNS > 0 then
        return chain(DAMAGE_FNS, attacker, victim, damage)
    end
end)
-- The heal hooks fire from Unit::DealHeal AFTER ModifyHealth (Unit.cpp: gain = ModifyHealth, then
-- OnHeal), so a returned amount only changes the reported gain. The hub therefore moves the
-- receiver's health by the difference itself. `gain` is the effective heal (overheal clipped).
local function heal_hub(healer, receiver, gain)
    if #HEAL_FNS == 0 then
        return
    end
    local v = chain(HEAL_FNS, healer, receiver, gain)
    if v and receiver and receiver:IsAlive() then
        local h = receiver:GetHealth() - gain + v
        receiver:SetHealth(math.floor(math.max(1, math.min(receiver:GetMaxHealth(), h))))
    end
    return v
end
RegisterPlayerEvent(65, function(_, healer, receiver, gain) -- PLAYER_EVENT_ON_HEAL
    return heal_hub(healer, receiver, gain)
end)
RegisterAllCreatureEvent(6, function(_, healer, receiver, gain) -- ALL_CREATURE_EVENT_ON_HEAL
    return heal_hub(healer, receiver, gain)
end)

function E.shape(s)
    if not s.id or not s.key or s.id < 858200 or s.id > 859999 then
        log("shape refused (needs a key and a fixed id in 858200-859999): " .. tostring(s.key))
        return
    end
    if SHAPE_ID[s.key] then
        return -- already registered this load
    end
    table.insert(SHAPES, s)
    SHAPE_ID[s.key] = s.id
    if s.display then
        DISPLAY[s.key] = s.display
    end
end

return E
