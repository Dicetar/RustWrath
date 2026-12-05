--[[
RustWrath alchemy, wave 6a: catalog section J, "Area and surface". ALE (Eluna) Lua 5.2, live: no core
rebuild, no restart.

Design: docs/architecture/alchemy-essence-mixing.md. Effect list and verdicts:
.scratch/project-b/research/alchemy-effect-catalog.md and feasibility-F-K.md, section J. Every GO and
SIMPLIFY row is here. Skipped (GO+C, they wait for wave 9's client pieces): J24 Dead Calm, J26 Steam
Veil, J27 Stolen Sun, J34 Gravity Domain. Section J has no HARD or NO row.

How it plugs in (the engine's Extension API, end of rustwrath_alchemy_effects.lua):
- One data row per effect is appended to RUSTWRATH_ALCHEMY_DATA.effects.
- E.define(id, apply, ward) gives each effect its behaviour: (unit, strength, amount, ms, brew).
- Spell shapes are this file's fixed ids 859100 + n (block 859100-859199). Never reuse or renumber an
  id; append new shapes at the end of the block.
- Damage goes through E.on_damage (one dispatcher, below); heals are only observed (hooks 71 / 12,
  for Cursed Flame's holy cleanse). Other hooks are registered once at load: spell cast (5), chat
  (18), aura apply (64), periodic and spell damage school marks (68, 70; creatures 9, 11), login (3),
  logout (4), weather change (server 25) and Lua state close (server 16). None of them blocks or
  changes anything (all return nil).

Zones. Every area here is a zone: a point (the brew's splash or cloud centre, else where the unit
stands), or a unit it follows, with an invisible anchor creature (World Invisible Trigger) that takes
the brewer's faction and is the origin of every search. Rules kept:
- One shared timer (CreateLuaEvent, 500 ms) runs every zone's tick; no per-zone or per-unit timers.
- A zone belongs to its brewer (an online player on the same map and instance). The brewer's logout,
  a map change, the anchor's grid unloading or a Lua reload closes it; closing despawns the anchor,
  its objects and anything it raised. Anchors also carry a despawn timer (the zone's longest life),
  so a crash or reload cannot leave them behind.
- Bounded: radius at most 12 yd, life at most 60 s per landing (a few kinds 90 s), refreshed by
  smoke pulses up to a hard cap; at most 8 zones per brewer (some kinds fewer) and 60 server-wide.
- Searches run from the anchor, so they only see units on its map and in its phase.
- Harm is hostile-only: creatures hostile to the brewer (a player's pet only if its owner may be
  hurt), and enemy players only when they are PvP-flagged, FFA, or in a battleground or arena, and
  not resting or in a sanctuary. Never neutral or friendly NPCs, vendors, guards or pets, never the
  brewer's side. A few zones say "the brewer included" (Otataral Dust, Sheathed Ground): then the
  brewer himself is judged too, never his allies.
- Help is for the brewer, players of his team and their pets; never NPCs, never foes, also under a
  Ward splash (a ward form that lands on a foe does nothing).
- Zones that harm do not form in a city, an inn or a sanctuary (rest flag, sanctuary flag, capital
  zone ids), or where the brewer stands in one.
- Control on players is short (root, stun, fear, confuse at most 2 s per application), and every
  aura shape is cast with a positive duration, only while its zone or state still runs.
- Damage this file deals is labelled: the victim casts one of the engine's nuke shapes on itself (no
  kill credit); on a player it is capped (15% of max health per hit unless the effect says more) and
  only the effects meant to kill foes may kill. Re-dealt damage (Fungal Shift, Disturbed Weave,
  Drenched's chain) keeps its original attacker and only lands where that attacker may hit.
- Nothing is persisted: states are Lua tables, auras carry their own durations, this block's auras
  are stripped from players at login, logout and when the script loads.

Changed meanings (simplified where the catalog sentence could not be built as written):
- J3 Charged Puddle: no blood puddles from wounds, the puddle is where the brew lands.
- J11 Witches' Jelly: gear "rots" as a timed armour loss, not durability (nothing lasting is taken).
- J12 Court of Rot: animals flee as a short fear on hostile beasts.
- J13 Chalk Line (SIMPLIFY): a low row of rubble (players' clients collide with it); hostile units
  that cross the line are knocked back to their side.
- J14 Intent Dome (SIMPLIFY): hostile units inside are knocked out; damage from outside on the
  brewer's side inside does nothing.
- J17 Night Parade: the procession is a moving point marked by wisps; "crouched" is sitting or
  kneeling.
- J18 Otataral Dust (SIMPLIFY): silence plus dispel immunity to magic that purges every magic aura on
  entry and keeps new ones from landing.
- J19 Normality Haze (SIMPLIFY): nobody inside can cast; brews that land on someone inside are held
  (paused) and take effect when they step out or the haze ends. Running states are not paused.
- J20 Dead Circle: never forms inside a dungeon or raid (an immunity there is an encounter exploit).
- J23 Thin Reality: the thing from outside is an unseen hunger that strikes the top caster for 10 s.
- J31 Patient Chill: stacks double every 10 s (a zone lives at most 90 s, so "each minute" is scaled).
- J33 Cubing Field (SIMPLIFY): hits from attackers outside the field, at least 6 yd away, on the
  brewer's side inside are stopped; a cube drops and gives mana (or a little health) to the ally
  who walks over it.
- J35 Sloth Field: slower regeneration and slower casting instead of cooldown spellmods.
- J36 Blessed Land Tribulation: boosts and calamities for the brewer's side only.
- J38 Mosquito Mange: a revealed spot is shown to everyone (rubble), not only the ward holder.
- J42 Necromist: the risen are copies of the corpse's creature for 20 s, no loot, no reputation, the
  corpse stays lootable; never in instances, never bosses or scripted creatures.
- J43 Machine Hush: mechanical creatures and mechanical pets of foes are stunned; engineering items
  are not blocked (no reliable entry list).
- J44 Incense Riddle: guessed by saying the scent's name inside the area.
- J45 Fae Feast: "until dawn" is until the feast fades; leaving pulls the eater back by knockback.
]]

local E = RUSTWRATH_ALCHEMY_EFFECTS
local DATA = RUSTWRATH_ALCHEMY_DATA

local function log(text)
    PrintInfo("[alchemy w6 area] " .. tostring(text))
end

if type(E) ~= "table" or type(E.define) ~= "function" or type(E.shape) ~= "function"
    or type(E.on_damage) ~= "function" or type(E.cast) ~= "function" or type(E.pct) ~= "function"
    or type(E.SHAPE_ID) ~= "table" or type(E.CLONE) ~= "table" then
    log("effect engine (rustwrath_alchemy_effects.lua) with the Extension API is not loaded: wave 6a skipped")
    return
end
if type(DATA) ~= "table" or type(DATA.effects) ~= "table" then
    log("RUSTWRATH_ALCHEMY_DATA.effects (rustwrath_alchemy_data.lua) is missing: wave 6a skipped")
    return
end

-- Constants ---------------------------------------------------------------------------------------

local C = {
    BASE = 859100,
    LAST = 859164, -- the last id this file uses (next free: 859165)
    ALCH_LOW = 858000, ALCH_HIGH = 859999,
    TRIGGER = 12999, -- World Invisible Trigger: zone anchors
    TIMED_DESPAWN = 3,
    DEBUFF = "(`Attributes` | 67108864 | 2147483648)", -- AURA_IS_DEBUFF | NO_AURA_CANCEL
    NOCANCEL = "(`Attributes` | 2147483648)",
    PURGE = "(`AttributesEx` | 32768)", -- SPELL_ATTR1_IMMUNITY_PURGES_EFFECT: immunity strips on apply
    OUTDOORS = "(`Attributes` | 32768)", -- SPELL_ATTR0_ONLY_OUTDOORS: a player caster indoors fails
    PHYSICAL = 1, HOLY = 2, FIRE = 4, NATURE = 8, FROST = 16, SHADOW = 32, ARCANE = 64, ALL = 127,
    BYTES_2 = 122, -- UNIT_FIELD_BYTES_2; byte 1 carries UNIT_BYTE2_FLAG_SANCTUARY (0x08)
    PLAYER_FLAGS = 150, RESTING = 32, -- PLAYER_FLAGS_RESTING: an inn or a city
    -- Capital zones (also refused when the rest flag is missing): Stormwind, Ironforge, Darnassus,
    -- Exodar, Orgrimmar, Thunder Bluff, Undercity, Silvermoon, Shattrath, Dalaran.
    CAPITAL = { [1519] = true, [1537] = true, [1657] = true, [3557] = true, [1637] = true, [1638] = true,
        [1497] = true, [3487] = true, [3703] = true, [4395] = true },
    IN_FLIGHT = 256, -- UNIT_STATE_IN_FLIGHT (taxi)
    RAIN = { [3] = true, [4] = true, [5] = true, [86] = true, [90] = true }, -- WeatherState
    FOOD = { [19] = true, [20] = true, [21] = true }, -- SPELL_SPECIFIC_FOOD, _DRINK, _FOOD_AND_DRINK
    CROUCH = { [1] = true, [2] = true, [3] = true, [4] = true, [5] = true, [6] = true, [8] = true }, -- sit, kneel
    BEAST = 1, MECHANICAL = 9,
    RMAX = 12, LIFE = 60000, MAXLIFE = 120000,
    OWNER_CAP = 8, SERVER_CAP = 60,
    -- School index (Unit:DealDamage) and nuke shape by school bit.
    INDEX = { [1] = 0, [2] = 1, [4] = 2, [8] = 3, [16] = 4, [32] = 5, [64] = 6 },
    NUKE = { [1] = "are_nuke_physical", [2] = "nuke_holy", [4] = "nuke_fire", [8] = "nuke_nature", [16] = "nuke_frost",
        [32] = "nuke_shadow", [64] = "nuke_shadow" },
    SCHOOL_NAME = { [1] = "physical", [2] = "holy", [4] = "fire", [8] = "nature", [16] = "frost", [32] = "shadow",
        [64] = "arcane" },
    MAGIC = { 2, 4, 8, 16, 32, 64 },
    -- Decorations (type 5 doodads), checked at load; a missing one only leaves its spot unmarked.
    GO = { rubble = 190386, greenery = 2109, flower = 181103, mushrooms = 173174, wisp = 19538 },
}

-- Longest hard control a player gets per application (ms).
local PCAP = { root = 2000, stun = 2000, freeze = 2000, fear = 2000, confuse = 2000 }

-- Small helpers -----------------------------------------------------------------------------------

local function now()
    return GetCurrTime()
end

local function key(u)
    return tostring(u:GetGUID())
end

-- A state's window: the base's duration, at least 2 s, at most `cap` (default 10 min).
local function span(d, cap)
    return math.max(2000, math.min(d or 30000, cap or 600000))
end

local function is_player(u)
    return u:GetTypeId() == 4
end

local function is_creature(u)
    return u:GetTypeId() == 3
end

local function is_boss(u)
    return is_creature(u) and (u:IsWorldBoss() or u:IsDungeonBoss())
end

local function is_trigger(u)
    return is_creature(u) and (u:GetEntry() == C.TRIGGER or u:IsTrigger())
end

local function has_bit(mask, b)
    return math.floor((mask or 0) / b) % 2 == 1
end

local function flat(ax, ay, bx, by)
    return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

local function sid(k)
    return E.SHAPE_ID[k] or 0
end

-- A unit on `from`'s map by GUID (players and creatures only), or nil.
local function fetch(from, guid)
    if not from or not guid then
        return nil
    end
    local map = from:GetMap()
    local o = map and map:GetWorldObject(guid)
    if o then
        local t = o:GetTypeId()
        if t == 3 or t == 4 then
            return o
        end
    end
    return nil
end

-- Runs fn(unit) on the unit's own update, `ms` from now.
local function later(u, ms, fn)
    u:RegisterEvent(function(_, _, _, x)
        local ok, err = pcall(fn, x)
        if not ok then
            log("timer: " .. tostring(err))
        end
    end, math.max(1, math.floor(ms)), 1)
end

-- A repeating poll per unit and tag (the wave 2-4 pattern). A new poll with the same tag replaces
-- the old one. fn(unit, n) returning false stops it; `done(unit)` runs when it stops.
local GEN = {}
local function every(u, tag, ms, total, fn, done)
    local k = key(u) .. ":" .. tag
    local gen = ((GEN[k] and GEN[k].gen) or 0) + 1
    GEN[k] = { gen = gen, until_ = now() + total + 10000 }
    local reps = math.max(1, math.floor(total / ms))
    local n = 0
    u:RegisterEvent(function(ev, _, _, x)
        local g = GEN[k]
        if not g or g.gen ~= gen then
            x:RemoveEventById(ev)
            return
        end
        n = n + 1
        local ok, r = pcall(fn, x, n)
        if not ok then
            log(tag .. ": " .. tostring(r))
        end
        if not ok or r == false or n >= reps then
            if not ok or r == false then
                x:RemoveEventById(ev)
            end
            GEN[k] = nil
            if done then
                local ok2, e2 = pcall(done, x)
                if not ok2 then
                    log(tag .. " end: " .. tostring(e2))
                end
            end
        end
    end, ms, reps)
end

local function tell(p, text)
    if p and is_player(p) then
        p:SendBroadcastMessage("|cffb07cff[Alchemy]|r " .. text)
    end
end

-- Every player within `r` of `c` (and `c` itself when it is a player).
local function tell_near(c, r, text)
    for _, p in ipairs(c:GetPlayersInRange(r, 0, 1) or {}) do
        tell(p, text)
    end
    tell(c, text)
end

-- Shapes (fixed ids 859100 + n) ------------------------------------------------------------------

local function shape(n, k, from, aura_type, misc, school, name, icon, set)
    E.shape({ id = C.BASE + n, key = k, from = from, aura = aura_type, misc = misc, school = school, set = set,
        display = name and { name, icon } or nil })
end

local function merged(...)
    local out = {}
    for _, t in ipairs({ ... }) do
        for col, v in pairs(t) do
            out[col] = v
        end
    end
    return out
end

local function aura(n, k, aura_type, misc, name, icon, harmful, extra)
    shape(n, k, E.CLONE.self_aura, aura_type, misc, nil, name, icon,
        merged({ Attributes = harmful and C.DEBUFF or C.NOCANCEL, EffectAuraPeriod_1 = "0" }, extra or {}))
end

local function marker(n, k, name, icon, harmful)
    aura(n, k, 4, 0, name, icon, harmful)
end

-- Spell effect `i` (2 or 3) as an aura on the caster with a fixed amount.
local function effect(i, aura_type, misc, base)
    local t = {}
    t["Effect_" .. i] = "6"
    t["EffectAura_" .. i] = tostring(aura_type)
    t["EffectMiscValue_" .. i] = tostring(misc or 0)
    t["ImplicitTargetA_" .. i] = "1"
    t["EffectBasePoints_" .. i] = tostring(base or 0)
    for _, col in ipairs({ "ImplicitTargetB_", "EffectDieSides_", "EffectAuraPeriod_", "EffectRadiusIndex_",
        "EffectTriggerSpell_", "EffectMiscValueB_" }) do
        t[col .. i] = "0"
    end
    return t
end

local NUKE, DOT = E.CLONE.nuke, E.CLONE.dot

-- Drenched: fire taken (amount, -50) in effect 1, nature taken +100% in effect 2.
aura(0, "are_wet", 87, C.FIRE, "Drenched", "Spell_Frost_SummonWaterElemental", false, effect(2, 87, C.NATURE, 100))
-- Doused: a fire school immunity that purges hostile fire auras when it lands; removed at once.
aura(1, "are_purge_fire", 39, C.FIRE, "Doused", "Spell_Frost_SummonWaterElemental", false,
    { AttributesEx = C.PURGE, DispelType = "0" })
aura(2, "are_root", 26, 0, "Held Fast", "Spell_Nature_StrangleVines", true, { Mechanic = "7" })
aura(3, "are_stun", 12, 0, "Knocked Down", "Spell_Frost_Stun", true, { Mechanic = "12" })
aura(4, "are_freeze", 12, 0, "Frozen Solid", "Spell_Frost_FrostNova", true, { Mechanic = "13" })
aura(5, "are_fear", 7, 0, "Panicked", "Spell_Shadow_PsychicScream", true, { Mechanic = "5" })
aura(6, "are_confuse", 5, 0, "Lost the Path", "Spell_Shadow_MindSteal", true, { Mechanic = "2" })
aura(7, "are_slow", 33, 0, "Mired", "Spell_Nature_Slow", true, { Mechanic = "11" })
aura(8, "are_pacify", 60, 0, "Sun Truce", "Spell_Holy_SealOfWrath", true, { DispelType = "0" })
aura(9, "are_silence", 27, 0, "Normality Haze", "Spell_Holy_Silence", true, { Mechanic = "9", DispelType = "0" })
-- Otataral Dust: dispel immunity to magic (purges every magic aura when it lands) and silence. Its own
-- dispel type is none, so the purge does not take it off itself.
aura(10, "are_otataral", 41, 1, "Otataral Dust", "Spell_Nature_EarthShock", true,
    merged({ AttributesEx = C.PURGE, DispelType = "0" }, effect(2, 27, 0, 0)))
-- Sheathed Ground: disarm main hand, off hand and ranged.
aura(11, "are_disarm", 67, 0, "Sheathed Ground", "Ability_Warrior_Disarm", true,
    merged({ DispelType = "0" }, effect(2, 254, 0, 0), effect(3, 278, 0, 0)))
for i, bit in ipairs(C.MAGIC) do
    local name = C.SCHOOL_NAME[bit]
    aura(11 + i, "are_dead_" .. name, 39, bit, "Dead Circle: " .. name:sub(1, 1):upper() .. name:sub(2),
        "Spell_Shadow_AntiMagicShell", false, { DispelType = "0" })
end
aura(18, "are_hot_stop", 259, 0, "Court of Rot", "Spell_Shadow_AbominationExplosion", true)
aura(19, "are_hush", 152, 0, "Hushed Steps", "Ability_Stealth", false)
aura(20, "are_moss", 154, 0, "Moss Hush", "Ability_Stealth", false, effect(2, 152, 0, -8))
aura(21, "are_street", 116, 0, "Friendly Street", "Spell_Nature_Regeneration", false)
aura(22, "are_waterwalk", 104, 0, "Rime Ice", "Spell_Frost_WindWalkOn", false)
shape(23, "are_jelly", DOT, 3, nil, C.NATURE, "Witches' Jelly", "Spell_Nature_CorrosiveBreath", { Attributes = C.DEBUFF })
aura(24, "are_gear_rot", 22, C.PHYSICAL, "Rotting Gear", "Ability_Warrior_Sunder", true)
shape(25, "are_lichen", DOT, 3, nil, C.NATURE, "Lichen Poison", "Spell_Nature_NullifyPoison", { Attributes = C.DEBUFF })
-- Cursed Flame: no dispel type, so water, dispels and purges cannot touch it (holy can: Lua).
shape(26, "are_cursed", DOT, 3, nil, C.FIRE, "Cursed Flame", "Spell_Fire_FlameShock", { Attributes = C.DEBUFF,
    DispelType = "0" })
aura(27, "are_chill", 33, 0, "Patient Chill", "Spell_Frost_FrostShock", true, { Mechanic = "11" })
aura(28, "are_anger", 79, C.ALL, "Red Mood", "Spell_Shadow_UnholyFrenzy", false, effect(2, 87, C.ALL, 10))
aura(29, "are_sloth", 88, 0, "Sloth Field", "Spell_Nature_Sleep", true,
    merged(effect(2, 110, 0, -50), effect(3, 65, 0, -15)))
aura(30, "are_blessed", 79, C.ALL, "Blessed Land", "Spell_Holy_PrayerOfSpirit", false)
-- Emission: a nature nuke a player caster cannot cast indoors (the roof saves you).
shape(31, "are_emission", NUKE, nil, nil, C.NATURE, nil, nil, { Attributes = C.OUTDOORS })
-- Rice Drawing: dispel immunity to poison, disease or curse that purges them when it lands; removed
-- at once, so only what is there is drawn out.
aura(32, "are_rice_poison", 41, 4, "Rice Drawing", "Spell_Nature_NullifyPoison", false,
    { AttributesEx = C.PURGE, DispelType = "0" })
aura(33, "are_rice_disease", 41, 3, "Rice Drawing", "Spell_Nature_NullifyDisease", false,
    { AttributesEx = C.PURGE, DispelType = "0" })
aura(34, "are_rice_curse", 41, 2, "Rice Drawing", "Spell_Holy_RemoveCurse", false,
    { AttributesEx = C.PURGE, DispelType = "0" })
shape(35, "are_nuke_physical", NUKE, nil, nil, C.PHYSICAL, nil, nil)
aura(36, "are_incense_rose", 118, 0, "Incense: Rose", "Spell_Nature_Rejuvenation", false)
aura(37, "are_incense_smoke", 79, C.ALL, "Incense: Smoke", "Spell_Fire_Fire", false)
aura(38, "are_incense_musk", 31, 0, "Incense: Musk", "Ability_Rogue_Sprint", false)
shape(39, "are_incense_bad", DOT, 3, nil, C.NATURE, "Choking Incense", "Spell_Nature_CorrosiveBreath",
    { Attributes = C.DEBUFF })
marker(40, "are_mk_gas", "Swamp-Gas Blood", "Spell_Nature_CorrosiveBreath", false)
marker(41, "are_mk_slime", "Slime Spittle", "Spell_Nature_Slow", true)
marker(42, "are_mk_green", "Grasping Green", "Spell_Nature_StrangleVines", true)
marker(43, "are_mk_bloom", "Wet Bloom", "Spell_Nature_Rejuvenation", false)
marker(44, "are_mk_guard", "Green Guard", "Spell_Nature_StrangleVines", false)
marker(45, "are_mk_feast", "Fae-Bound", "INV_Misc_Food_02", true)
marker(46, "are_mk_waterproof", "Waterproof", "Spell_Frost_SummonWaterElemental", false)
marker(47, "are_mk_grounded", "Grounded", "Spell_Nature_GroundingTotem", false)
marker(48, "are_mk_surefoot", "Sure-Footed", "Ability_Rogue_Sprint", false)
marker(49, "are_mk_linebreaker", "Line-Breaker", "Spell_Arcane_Blink", false)
marker(50, "are_mk_humours", "Locked Humours", "Spell_Holy_MagicalSentry", false)
marker(51, "are_mk_steady", "Steady Weave", "Spell_Holy_MagicalSentry", false)
marker(52, "are_mk_anchored", "Anchored", "Spell_Nature_EarthBindTotem", false)
marker(53, "are_mk_restful", "Restful Dead", "Spell_Holy_Restoration", false)
marker(54, "are_mk_shielded", "Shielded Circuits", "Spell_Nature_GroundingTotem", false)
marker(55, "are_mk_diligence", "Diligence", "INV_Misc_PocketWatch_01", false)
marker(56, "are_mk_shelter", "Shelter", "Spell_Holy_Restoration", false)
marker(57, "are_mk_wild", "Wild Core", "Spell_Nature_Lightning", false)
marker(58, "are_mk_bolt", "Bolt Sense", "INV_Misc_Eye_01", false)
marker(59, "are_mk_bowed", "Bowed Head", "Spell_Shadow_GatherShadows", false)
marker(60, "are_mk_rime", "Rime Halo", "Spell_Frost_FrostWard", false)
marker(61, "are_mk_mud", "Liquefaction", "Spell_Nature_Earthquake", false)
marker(62, "are_mk_court", "Court of Rot", "Spell_Shadow_AbominationExplosion", true)
marker(63, "are_mk_truce", "Sun Truce", "Spell_Holy_SealOfWrath", false)
marker(64, "are_mk_held", "Paused Brew", "INV_Misc_PocketWatch_01", false)
-- Next free: 859165.

-- Data rows ---------------------------------------------------------------------------------------
-- id (stable forever, at most 32 characters), anchor (the recipe idea's main essence; Blood -> life,
-- Fate -> chaos, Space -> motion, Void -> shadow, Sound -> mind). "Both" effects are not harmful:
-- they land from friendly splashes too, and their zones judge only foes.

local ROWS = {
    { id = "verdant_sprout", anchor = "life", name = "Verdant Sprout", effect = "Wet foes in the area sprout vines that bind them", ward = "Wet Bloom: getting wet heals you instead", harmful = true },
    { id = "drenched", anchor = "cold", name = "Drenched", effect = "Soaked: burning goes out and fire hurts less, but lightning hurts double and chains, and frost freezes it solid", ward = "Waterproof: you cannot be soaked", harmful = false },
    { id = "charged_puddle", anchor = "storm", name = "Charged Puddle", effect = "An electrified puddle stuns foes who step in", ward = "Grounded: lightning cannot chain into or through you", harmful = false },
    { id = "swamp_gas_blood", anchor = "heat", name = "Swamp-Gas Blood", effect = "Its wounds leak gas that slows foes and explodes at a touch of fire", harmful = false },
    { id = "cursed_flame", anchor = "heat", name = "Cursed Flame", effect = "A burning that water cannot put out; only holy magic ends it", ward = "Blessed Ground: fire here heals your side instead", harmful = true },
    { id = "rime_halo", anchor = "cold", name = "Rime Halo", effect = "Frost pulses freeze water into walkable ice for allies and lock adjacent foes", harmful = false },
    { id = "slime_spittle", anchor = "decay", name = "Slime Spittle", effect = "Leaves slime puddles where it walks; foes crossing them skid and fall", ward = "Sure-Footed: you never slip and mud can't slow you", harmful = false },
    { id = "liquefaction", anchor = "earth", name = "Liquefaction", effect = "The ground around it turns to mud that slows foes, and its steps are hushed", ward = "Sure-Footed: you never slip and mud can't slow you", harmful = false },
    { id = "gloo_foam", anchor = "earth", name = "Gloo Foam", effect = "Hardening foam roots foes, smothers fire and sets into a platform", harmful = false },
    { id = "creeping_lichen", anchor = "decay", name = "Creeping Lichen", effect = "Lichen patches spread across the ground and poison foes who brush them", harmful = true },
    { id = "witches_jelly", anchor = "decay", name = "Witches' Jelly", effect = "Foes' gear rots and a sticky poison copies itself onto anything touching them", harmful = true },
    { id = "court_of_rot", anchor = "decay", name = "Court of Rot", effect = "Around it healing over time stops working, food spoils and beasts flee", ward = "Selective Rot: only foes near you lose their healing over time", harmful = true },
    { id = "chalk_line", anchor = "earth", name = "Chalk Line", effect = "A low line foes cannot cross: those who do are thrown back", ward = "Line-Breaker: you step over drawn lines and domes", harmful = false },
    { id = "intent_dome", anchor = "light", name = "Intent Dome", effect = "A dome that throws foes out and stops attacks from outside on your side", harmful = false },
    { id = "sanctuary_ground", anchor = "light", name = "Sanctuary Ground", effect = "Nobody inside can deal or take damage; attackers are thrown out and the circle shrinks", harmful = false },
    { id = "sun_truce", anchor = "light", name = "Sun Truce", effect = "Nobody who can see it can attack, itself included", ward = "Hostile Truce: only foes who see you are pacified", harmful = false },
    { id = "night_parade", anchor = "shadow", name = "Night Parade", effect = "A spirit procession crosses the area and strikes down foes who are not crouched", ward = "Bowed Head: while you sit or kneel, damage on you is halved", harmful = true },
    { id = "otataral_dust", anchor = "shadow", name = "Otataral Dust", effect = "No magic in the area: nobody can cast and magic auras are stripped, the brewer's included", harmful = false },
    { id = "normality_haze", anchor = "shadow", name = "Normality Haze", effect = "Nobody inside can cast, and brews that land inside wait until you step out", ward = "Wild Core: magic keeps working for you inside normality zones", harmful = false },
    { id = "dead_circle", anchor = "shadow", name = "Dead Circle", effect = "One school of magic does nothing in the area", harmful = false },
    { id = "fungal_shift", anchor = "chaos", name = "Fungal Shift", effect = "Inside the area one damage school turns into another", ward = "Locked Humours: your damage keeps its school", harmful = false },
    { id = "disturbed_weave", anchor = "chaos", name = "Disturbed Weave", effect = "Inside the area every spell hit lands as a random school", ward = "Steady Weave: your spells keep their school", harmful = false },
    { id = "thin_reality", anchor = "shadow", name = "Thin Reality", effect = "Spells cast in the area tear wisps out of the void; enough of them and something hunts the top caster", ward = "Anchored: your spells do not thin reality", harmful = true },
    { id = "moss_hush", anchor = "life", name = "Moss Hush", effect = "Moss where your side moves unseen and unheard", harmful = false },
    { id = "friendly_street", anchor = "earth", name = "Friendly Street", effect = "The ground draws allies in and lets them rest in combat; foes lose their way", harmful = false },
    { id = "talking_house", anchor = "earth", name = "Talking House", effect = "The area jeers at intruders and trips them, warning allies first", harmful = false },
    { id = "mood_colours", anchor = "light", name = "Mood Colours", effect = "Coloured patches: red anger, blue sorrow, yellow cowardice", harmful = false },
    { id = "patient_chill", anchor = "cold", name = "Patient Chill", effect = "A slow cold whose frost doubles the longer a foe stays", harmful = false },
    { id = "flower_field", anchor = "light", name = "Flower Field", effect = "Allies inside can't be feared; a fallen ally leaves a healing glow", harmful = false },
    { id = "cubing_field", anchor = "earth", name = "Cubing Field", effect = "Shots from outside on allies inside turn into cubes that give mana", harmful = false },
    { id = "sloth_field", anchor = "decay", name = "Sloth Field", effect = "Foes inside regenerate and cast slower, and part of it flows to the brewer", ward = "Diligence: your recovery cannot be slowed or stolen", harmful = true },
    { id = "blessed_land_tribulation", anchor = "storm", name = "Blessed Land Tribulation", effect = "Your side grows stronger inside, but calamities strike the blessed", harmful = false },
    { id = "meat_grinder", anchor = "motion", name = "Meat Grinder", effect = "An unseen spot crushes the first foe to enter, then lies dormant", harmful = true },
    { id = "mosquito_mange", anchor = "earth", name = "Mosquito Mange", effect = "Hidden heavy spots pin and crush foes; a throw reveals them", ward = "Bolt Sense: hidden spots near you are revealed", harmful = true },
    { id = "comet_path", anchor = "heat", name = "Comet Path", effect = "A burning sphere loops through the area, scorching foes on its track", harmful = true },
    { id = "emission", anchor = "storm", name = "Emission", effect = "In ten seconds everyone outdoors in the area takes massive damage; a roof saves you", ward = "Shelter: emissions spare you", harmful = true },
    { id = "rice_drawing", anchor = "earth", name = "Rice Drawing", effect = "Poisons, diseases and curses are drawn out of allies standing on the rice", harmful = false },
    { id = "necromist", anchor = "shadow", name = "Necromist", effect = "Fallen foes inside the fog rise again for a while", ward = "Restful Dead: corpses near you never rise", harmful = false },
    { id = "machine_hush", anchor = "storm", name = "Machine Hush", effect = "Mechanical foes in the area shut down", ward = "Shielded Circuits: you and your mechanical pets keep working", harmful = false },
    { id = "incense_riddle", anchor = "mind", name = "Incense Riddle", effect = "Three scents hang in the area: name the right one for its gift, the wrong one poisons", harmful = false },
    { id = "fae_feast", anchor = "life", name = "Fae Feast", effect = "Eating here heals fully, but the feast holds you until it fades", harmful = false },
    { id = "sheathed_ground", anchor = "law", name = "Sheathed Ground", effect = "Nobody in the area can draw a weapon, the brewer included", harmful = false },
    { id = "grasping_green", anchor = "life", name = "Grasping Green", effect = "Every step may snag it in vines for a moment", ward = "Green Guard: vines snag foes who step next to you", harmful = true },
}

local SKIP, HARMFUL = {}, {}
do
    local have = {}
    for _, e in ipairs(DATA.effects) do
        have[e.id] = true
    end
    for _, r in ipairs(ROWS) do
        HARMFUL[r.id] = r.harmful
        if have[r.id] then
            SKIP[r.id] = true
            log("effect id '" .. r.id .. "' already exists: its row and behaviour are skipped")
        else
            table.insert(DATA.effects, r)
            have[r.id] = true
        end
    end
end

-- Decorations that exist in this world DB.
do
    local ids, found = {}, {}
    for _, e in pairs(C.GO) do
        table.insert(ids, e)
    end
    local q = WorldDBQuery("SELECT entry FROM gameobject_template WHERE entry IN (" .. table.concat(ids, ",") .. ")")
    if q then
        repeat
            found[q:GetUInt32(0)] = true
        until not q:NextRow()
    end
    for name, e in pairs(C.GO) do
        if not found[e] then
            C.GO[name] = nil
            log("gameobject " .. e .. " (" .. name .. ") is missing: that decoration is skipped")
        end
    end
end

-- State -------------------------------------------------------------------------------------------
-- S[id][guid string] = { guid, until_, ... }. Ward flags live as S["f_<name>"].

local S = setmetatable({}, { __index = function(t, k)
    local v = {}
    rawset(t, k, v)
    return v
end })

-- keep: a state already running on the unit is extended, not restarted (a smoke cloud reapplies every
-- 3 s). Returns the state and whether it was already running.
local function begin(id, u, ms, init, keep)
    local k = key(u)
    local old = S[id][k]
    if keep and old and not old.closed and old.until_ >= now() then
        old.until_ = math.max(old.until_, now() + ms)
        return old, true
    end
    if old then
        old.closed = true
    end
    local st = init or {}
    st.guid = u:GetGUID()
    st.until_ = now() + ms
    st.map = u:GetMapId()
    S[id][k] = st
    return st, false
end

local function active(id, k)
    local t = rawget(S, id)
    local st = t and t[k]
    if st and not st.closed and st.until_ >= now() then
        return st
    end
    return nil
end

local function finish(id, k, st)
    local t = rawget(S, id)
    local cur = t and t[k]
    if cur and (st == nil or cur == st) then
        cur.closed = true
        t[k] = nil
    end
end

local function any_state(id)
    local t = rawget(S, id)
    return t ~= nil and next(t) ~= nil
end

local function has_flag(k, name)
    return active("f_" .. name, k) ~= nil
end

local function flag(u, name, ms)
    local st = begin("f_" .. name, u, ms, nil, true)
    E.cast(u, "are_mk_" .. name, 0, math.floor(st.until_ - now()))
    return st
end

local function rem(st)
    return math.max(1000, st.until_ - now())
end

-- The state's poll: fn(unit, st, n) every `ms` while it runs (alive, same map); done(unit, st) once.
local function run(u, id, st, ms, fn, done)
    every(u, id, ms, 610000, function(x, n)
        if st.closed or now() > st.until_ or x:IsDead() or x:GetMapId() ~= st.map or S[id][key(x)] ~= st then
            return false
        end
        return fn(x, st, n)
    end, function(x)
        finish(id, key(x), st)
        if done then
            done(x, st)
        end
    end)
end

-- Ledgers (pruned by the janitor).
local L = {
    mark = {}, -- victim key -> { a = attacker key, mask, t }: the school of the hit on its way
    rain = {}, -- zone id -> true while it rains there (weather changes seen since load)
    every = {}, -- "tag:key" -> last time (rate limits)
    held = {}, -- unit key -> list of { brew, zone id, guid } (Normality Haze)
    risen = {}, -- creature key -> time a corpse rose (Necromist: once per corpse)
    restful = {}, -- creature key -> time a Restful Dead holder stood by it
    risen_ids = {}, -- creature key -> time a Necromist copy rose (no XP for it)
    elig = {}, -- creature entry -> may rise without quest kill credit or reputation (cached)
    pos = {}, -- unit key -> { x, y, t } (Grasping Green's guard: who moves near the bearer)
}

local F = {}

function F.every(tag, ms)
    local t = now()
    if L.every[tag] and t - L.every[tag] < ms then
        return false
    end
    L.every[tag] = t
    return true
end

-- A spell's dest point, or nil. Spell:GetTargetDest returns 3 leftover stack values when the spell
-- has no dest, so only numbers count.
function F.dest(spell)
    local x, y, z = spell:GetTargetDest()
    if type(x) == "number" and type(y) == "number" and type(z) == "number" then
        return x, y, z
    end
    return nil
end

function F.where(u, brew)
    local src = brew and brew.source
    if src and type(src.x) == "number" and type(src.y) == "number" then
        return src.x, src.y, type(src.z) == "number" and src.z or u:GetZ()
    end
    return u:GetX(), u:GetY(), u:GetZ()
end

-- Relations -------------------------------------------------------------------------------------------

-- A city, an inn or a sanctuary: harmful zones do not form there and players there are never harmed.
function F.calm(u)
    if not u then
        return false
    end
    if math.floor((u:GetByteValue(C.BYTES_2, 1) or 0) / 8) % 2 == 1 then
        return true
    end
    if is_player(u) and u:HasFlag(C.PLAYER_FLAGS, C.RESTING) then
        return true
    end
    return C.CAPITAL[u:GetZoneId()] == true
end

-- May the brew of `owner` (a player) harm player `p`? Enemy team and open to PvP.
function F.pvp_ok(owner, p)
    if not owner or not p or p:IsDead() or key(owner) == key(p) then
        return false
    end
    if p:GetTeam() == owner:GetTeam() or F.calm(p) then
        return false
    end
    return p:IsPvPFlagged() or p:IsFFAPvP() or p:InBattleground() or p:InArena()
end

-- The player whose brew this is (brew.by / brew.brewer), on u's map, or nil.
function F.brewer(u, brew)
    local g = brew and (brew.by or brew.brewer)
    if not g then
        return nil
    end
    if tostring(g) == key(u) then
        return is_player(u) and u or nil
    end
    local b = fetch(u, g)
    if b and is_player(b) then
        return b
    end
    return nil
end

-- Who a zone belongs to: the brewer, or the unit itself when it drank its own brew.
function F.owner(u, brew)
    local b = F.brewer(u, brew)
    if b then
        return b
    end
    if not (brew and (brew.by or brew.brewer)) and is_player(u) then
        return u
    end
    return nil
end

-- The brewer's side: himself, players of his team and their pets or guardians. Never NPCs.
function F.ally_of(owner, v)
    if not owner or not v then
        return false
    end
    if key(owner) == key(v) then
        return true
    end
    if is_player(v) then
        return v:GetTeam() == owner:GetTeam()
    end
    local o = v:GetOwner()
    return o ~= nil and is_player(o) and o:GetTeam() == owner:GetTeam()
end

-- May the brewer's brew harm v? Hostile creatures (pets: by their owner), PvP-open enemy players.
function F.foe_of(owner, v)
    if not owner or not v or v:IsDead() or key(owner) == key(v) then
        return false
    end
    if is_player(v) then
        return F.pvp_ok(owner, v)
    end
    if is_trigger(v) then
        return false
    end
    local o = v:GetOwner()
    if o and is_player(o) then
        return F.pvp_ok(owner, o)
    end
    local d = owner:GetDistance(v)
    if d > 100 then
        return false
    end
    local vk = key(v)
    for _, m in ipairs(owner:GetCreaturesInRange(d + 2, v:GetEntry(), 1, 1) or {}) do
        if key(m) == vk then
            return true
        end
    end
    return false
end

-- How the brew stands to u: "self", "ally", "foe", or nil (a neutral NPC, an enemy player who is
-- not open to PvP, no brewer at hand).
function F.relation(u, brew)
    local g = brew and (brew.by or brew.brewer)
    if not g then
        return is_player(u) and "self" or nil
    end
    if tostring(g) == key(u) then
        return "self"
    end
    local b = F.brewer(u, brew)
    if not b then
        return nil
    end
    if F.ally_of(b, u) then
        return "ally"
    end
    if F.foe_of(b, u) then
        return "foe"
    end
    return nil
end

-- May a hit from `a` land on `o` (re-dealt damage)? Players: as their brew would; creatures: always
-- (o came from a's own hostile search).
function F.can_hit(a, o)
    if is_player(o) and is_player(a) then
        return F.pvp_ok(a, o)
    end
    if is_player(a) and is_creature(o) then
        local w = o:GetOwner()
        if w and is_player(w) then
            return F.pvp_ok(a, w)
        end
    end
    return true
end

-- Emitting damage, heals and control ---------------------------------------------------------------

-- While > 0, damage or healing is our own: the dispatcher skips the rules.
local EMIT = 0
-- The cap of the labelled damage being dealt to a player: the dispatcher holds the landed hit to it,
-- so a crit or a damage-taken aura cannot push it past the cap.
local EMIT_CAP

function F.emit(fn, ...)
    EMIT = EMIT + 1
    local ok, err = pcall(fn, ...)
    EMIT = EMIT - 1
    if not ok then
        log("emit: " .. tostring(err))
    end
end

-- Labelled damage of a school (bit): the unit casts the nuke shape on itself. Players take at most
-- `cap` of max health (default 15%), and never a killing blow unless `lethal`.
function F.hurt(u, school, amount, cap, lethal, shape_key)
    if not u or u:IsDead() then
        return
    end
    amount = math.floor(amount or 0)
    if is_player(u) then
        amount = math.min(amount, math.floor(u:GetMaxHealth() * (cap or 0.15)))
        if not lethal then
            amount = math.min(amount, u:GetHealth() - 1)
        end
    end
    if amount < 1 then
        return
    end
    local prev = EMIT_CAP
    EMIT_CAP = is_player(u) and { amount = amount, lethal = lethal } or nil
    F.emit(E.cast, u, shape_key or C.NUKE[school] or "nuke_nature", amount)
    EMIT_CAP = prev
end

function F.heal(u, amount)
    amount = math.floor(amount or 0)
    if not u or u:IsDead() or amount < 1 or u:GetHealth() >= u:GetMaxHealth() then
        return
    end
    F.emit(E.cast, u, "heal", amount)
end

-- Short hard control: kind is root, stun, freeze, fear or confuse. Players get at most PCAP; bosses
-- none.
function F.cc(u, kind, ms)
    if not u or u:IsDead() or is_boss(u) then
        return false
    end
    if is_player(u) then
        ms = math.min(ms, PCAP[kind] or 2000)
    end
    ms = math.floor(ms)
    if ms < 250 then
        return false
    end
    return E.cast(u, "are_" .. kind, 0, ms)
end

-- An aura shape for `ms` (never permanent).
function F.aura(u, k, amount, ms)
    if not u or u:IsDead() or not ms or ms < 250 then
        return false
    end
    return E.cast(u, k, math.floor(amount or 0), math.floor(ms))
end

-- A slow (aura 33 counts only its most negative amount).
function F.slow(u, p, ms, k)
    return F.aura(u, k or "are_slow", -math.abs(p), ms)
end

-- Knock the unit away from (ax, ay) with the engine's knock_<tier> (about 3.5 / 6 / 10 / 15 yd).
function F.push(u, ax, ay, tier)
    if not u or u:IsDead() or is_boss(u) or u:IsOnVehicle() or u:GetTransport() or u:HasUnitState(C.IN_FLIGHT) then
        return false
    end
    local id = sid("knock_" .. math.max(1, math.min(4, tier)))
    if id == 0 or not GetSpellInfo(id) then
        return false
    end
    if (ax - u:GetX()) ^ 2 + (ay - u:GetY()) ^ 2 < 0.04 then
        ax = ax + 0.5
    end
    u:CastSpellAoF(ax, ay, u:GetZ(), id, true)
    return true
end

-- Knock the unit toward (tx, ty), sized to the distance.
function F.toward(u, tx, ty, max_tier)
    local ux, uy = u:GetX(), u:GetY()
    local d = flat(ux, uy, tx, ty)
    if d < 2.5 then
        return false
    end
    local tier = (d < 5 and 1) or (d < 8 and 2) or (d < 13 and 3) or 4
    return F.push(u, 2 * ux - tx, 2 * uy - ty, math.min(tier, max_tier or 4))
end

-- Puts out hostile burning on u: the purge shape lands (stripping hostile fire auras) and comes off
-- at once; the engine's own Warmth burn goes too. Cursed Flame stays (no dispel type, self-cast).
function F.douse(u)
    if E.cast(u, "are_purge_fire", 0, 500) then
        u:RemoveAura(sid("are_purge_fire"))
    end
    local id = E.SHAPE_ID.dot_fire
    if id then
        u:RemoveAura(id)
    end
end

-- Wet: in water, soaked (Drenched) or out in the rain.
function F.wet(v)
    if v:IsInWater() or v:IsUnderWater() or active("drenched", key(v)) then
        return true
    end
    return L.rain[v:GetZoneId()] == true
end

function F.crouched(v)
    return C.CROUCH[v:GetStandState()] == true
end

-- Movement since the last call (flat yards), kept in `st`; a jump far beyond running is ignored.
function F.moved(x, st, ms)
    local cx, cy = x:GetX(), x:GetY()
    local lx, ly = st.lx or cx, st.ly or cy
    st.lx, st.ly = cx, cy
    local d = flat(cx, cy, lx, ly)
    if d > (ms or 1000) * 0.04 + 8 then
        return 0
    end
    return d
end

-- Zones ---------------------------------------------------------------------------------------------
-- Z.def[kind] = { name, r, life, maxlife, fixed, period, follow, harm, noinst, hub, cap, start(zn, c,
-- owner, u, brew), tick(zn, c, owner, map, t), done(zn, c, map) }. `c` is the anchor.

local Z = { list = {}, def = {}, live = {}, seq = 0, hub = 0 }

function Z.kind(kind, def)
    def.r = math.min(C.RMAX, def.r or 8)
    def.period = def.period or 1000
    def.life = def.life or C.LIFE
    def.maxlife = math.min(C.MAXLIFE, def.maxlife or def.life * 2)
    Z.def[kind] = def
end

function Z.open()
    local n = 0
    for _, zn in ipairs(Z.list) do
        if not zn.closed then
            n = n + 1
        end
    end
    return n
end

-- Seconds a decoration should stand: the zone's longest possible life, plus a second.
function F.left(zn)
    return math.max(1, math.ceil((zn.maxend - now()) / 1000) + 1)
end

-- A decoration owned by the zone (despawned with it).
function F.go(zn, c, name, x, y, z, secs)
    local e = C.GO[name]
    if not e or not c or #zn.gos >= 40 then
        return nil
    end
    local go = c:SummonGameObject(e, x, y, z, 0, math.max(1, math.floor(secs or F.left(zn))))
    if go then
        table.insert(zn.gos, go:GetGUID())
    end
    return go
end

-- A zone's edge, drawn by the client (rustwrath_sfx.lua): a ring of the kind's colour (`look`, else
-- red-orange for a harmful zone and green for a kind one), about the unit a following zone
-- follows or at the zone's own spot. A kind marked `unseen` shows only to its owner, faintly: its
-- point is that foes do not see it. Sent again every 5 s for whoever came near since; a line with
-- the same id replaces the ring. Until now a zone was only its effect on whoever stepped in.
Z.RING_EVERY_MS = 5000
function F.zone_ring(zn, def, c, owner, follow)
    local sfx = RUSTWRATH_SFX
    if not sfx or def.ring == false then
        return
    end
    local colour = def.look or (def.harm and "cc5533" or "55cc88")
    local seconds = math.max(1, (zn.until_ - now()) / 1000)
    local only = def.unseen and owner or nil
    local id = "zone:" .. zn.id
    if follow then
        sfx.ring_on(id, follow, zn.r, colour, seconds, 0, only)
    else
        sfx.ring(id, c, zn.x, zn.y, zn.z, zn.r, colour, seconds, 0, only)
    end
end

function Z.close(zn, c, map)
    if not zn or zn.closed then
        return
    end
    zn.closed = true
    if RUSTWRATH_SFX and c then
        RUSTWRATH_SFX.off("zone:" .. zn.id, c)
    end
    Z.live[zn.kind] = math.max(0, (Z.live[zn.kind] or 1) - 1)
    local def = Z.def[zn.kind]
    if def.hub then
        Z.hub = math.max(0, Z.hub - 1)
    end
    if not map and type(GetMapById) == "function" then
        map = GetMapById(zn.map, zn.inst)
    end
    if map and not c then
        c = map:GetWorldObject(zn.anchor)
    end
    if def.done then
        local ok, err = pcall(def.done, zn, c, map)
        if not ok then
            log(zn.kind .. " end: " .. tostring(err))
        end
    end
    if map then
        for _, g in ipairs(zn.gos) do
            local go = map:GetWorldObject(g)
            if go and go:GetTypeId() == 5 then
                go:Despawn()
            end
        end
        for _, g in ipairs(zn.spawns) do
            local m = map:GetWorldObject(g)
            if m and m:GetTypeId() == 3 then
                m:DespawnOrUnsummon(0)
            end
        end
    end
    if c and c:GetTypeId() == 3 then
        c:DespawnOrUnsummon(0)
    end
end

-- The zone of `kind` for this brew: a live one (same brewer, same spot, or the same followed unit) is
-- refreshed, else a new one is made. `at` overrides the spot. Returns the zone and whether it is new.
function F.zone(kind, u, brew, s, amt, d, at)
    local def = Z.def[kind]
    local owner = def and F.owner(u, brew)
    if not owner then
        return nil
    end
    local map, inst = u:GetMapId(), u:GetInstanceId()
    if owner:GetMapId() ~= map or owner:GetInstanceId() ~= inst then
        return nil
    end
    local m = u:GetMap()
    if def.noinst and m and (m:IsDungeon() or m:IsRaid()) then
        if F.every("noinst:" .. key(owner), 10000) then
            tell(owner, def.name .. " won't form inside a dungeon or raid.")
        end
        return nil
    end
    if def.harm and (F.calm(u) or F.calm(owner)) then
        if F.every("calm:" .. key(owner), 10000) then
            tell(owner, def.name .. " won't take hold in a city, an inn or a sanctuary.")
        end
        return nil
    end
    local x, y, z
    if at then
        x, y, z = at.x, at.y, at.z
    elseif def.follow then
        x, y, z = u:GetX(), u:GetY(), u:GetZ()
    else
        x, y, z = F.where(u, brew)
    end
    local t = now()
    local ms = def.fixed or math.max(3000, math.min(def.life, d or def.life))
    local okey = key(owner)
    local fk = def.follow and key(u) or nil
    for _, zn in ipairs(Z.list) do
        if zn.kind == kind and not zn.closed and zn.ok == okey and zn.map == map and zn.inst == inst
            and ((fk and zn.fk == fk) or (not fk and (zn.x - x) ^ 2 + (zn.y - y) ^ 2 <= (def.r * 0.5) ^ 2)) then
            if not def.fixed then
                zn.until_ = math.min(zn.maxend, math.max(zn.until_, t + ms))
            end
            return zn, false
        end
    end
    -- Caps: per kind and per brewer the oldest gives way; server-wide the new one is refused.
    local mine, of_kind, oldest, oldest_kind = 0, 0, nil, nil
    for _, zn in ipairs(Z.list) do
        if not zn.closed and zn.ok == okey then
            mine = mine + 1
            if not oldest or zn.born < oldest.born then
                oldest = zn
            end
            if zn.kind == kind then
                of_kind = of_kind + 1
                if not oldest_kind or zn.born < oldest_kind.born then
                    oldest_kind = zn
                end
            end
        end
    end
    if def.cap and of_kind >= def.cap then
        Z.close(oldest_kind)
    elseif mine >= C.OWNER_CAP then
        Z.close(oldest)
    end
    if Z.open() >= C.SERVER_CAP then
        if F.every("full:" .. okey, 10000) then
            tell(owner, "Too much alchemy hangs in the air already: " .. def.name .. " fizzles.")
        end
        return nil
    end
    local life = def.fixed or def.maxlife
    local c = u:SpawnCreature(C.TRIGGER, x, y, z, 0, C.TIMED_DESPAWN, life + 3000)
    if not c then
        return nil
    end
    c:SetFaction(owner:GetFaction())
    Z.seq = Z.seq + 1
    local zn = { id = Z.seq, kind = kind, ok = okey, owner = owner:GetGUID(), map = map, inst = inst, x = x, y = y,
        z = z, r = def.r, born = t, until_ = t + ms, maxend = t + life, next_ = t, n = 0, anchor = c:GetGUID(),
        s = s or 1, amt = amt or 10, fk = fk, follow = fk and u:GetGUID() or nil, phase = c:GetPhaseMask(),
        gos = {}, spawns = {}, cd = {}, d = {} }
    table.insert(Z.list, zn)
    Z.live[kind] = (Z.live[kind] or 0) + 1
    if def.hub then
        Z.hub = Z.hub + 1
    end
    if def.start then
        local ok, err = pcall(def.start, zn, c, owner, u, brew)
        if not ok then
            log(kind .. " start: " .. tostring(err))
        end
    end
    return zn, true
end

-- One zone's step on the shared timer.
function Z.step(zn, t)
    if zn.closed then
        return
    end
    local owner = GetPlayerByGUID(zn.owner)
    if not owner or not owner:IsInWorld() or owner:GetMapId() ~= zn.map or owner:GetInstanceId() ~= zn.inst then
        return Z.close(zn)
    end
    local map = owner:GetMap()
    local c = map and map:GetWorldObject(zn.anchor)
    if not c then
        return Z.close(zn, nil, map)
    end
    if t >= zn.until_ then
        return Z.close(zn, c, map)
    end
    local followed
    if zn.follow then
        local f = map:GetWorldObject(zn.follow)
        if not f or f:IsDead() or f:GetPhaseMask() ~= zn.phase then
            return Z.close(zn, c, map)
        end
        if (f:GetX() - zn.x) ^ 2 + (f:GetY() - zn.y) ^ 2 > 2.25 or math.abs(f:GetZ() - zn.z) > 3 then
            zn.x, zn.y, zn.z = f:GetX(), f:GetY(), f:GetZ()
            c:NearTeleport(zn.x, zn.y, zn.z, 0)
        end
        followed = f
    end
    -- The zone's edge, first now and then every few seconds.
    if t >= (zn.ring_at or 0) then
        zn.ring_at = t + Z.RING_EVERY_MS
        pcall(F.zone_ring, zn, Z.def[zn.kind], c, owner, followed)
    end
    if t < zn.next_ then
        return
    end
    local def = Z.def[zn.kind]
    zn.next_ = t + def.period
    zn.n = zn.n + 1
    def.tick(zn, c, owner, map, t)
end

function Z.tick()
    local t = now()
    for i = #Z.list, 1, -1 do
        local zn = Z.list[i]
        local ok, err = pcall(Z.step, zn, t)
        if not ok then
            log(zn.kind .. ": " .. tostring(err))
            pcall(Z.close, zn)
        end
        if zn.closed then
            table.remove(Z.list, i)
        end
    end
end

-- Every live zone of `kind` (or of any kind in the set) holding u.
function F.zones_at(u, kinds)
    local out
    local m, inst = u:GetMapId(), u:GetInstanceId()
    local x, y = u:GetX(), u:GetY()
    for _, zn in ipairs(Z.list) do
        if not zn.closed and kinds[zn.kind] and zn.map == m and zn.inst == inst
            and (zn.x - x) ^ 2 + (zn.y - y) ^ 2 <= zn.r * zn.r then
            out = out or {}
            table.insert(out, zn)
        end
    end
    return out
end

function F.zone_at(u, kind)
    local list = F.zones_at(u, { [kind] = true })
    return list and list[1] or nil
end

-- Units the zone may harm: living hostile creatures (no triggers; pets only if their owner may be
-- hurt) and PvP-open enemy players, within r of the anchor.
function F.zfoes(zn, c, owner, r)
    r = r or zn.r
    local out = {}
    for _, v in ipairs(c:GetCreaturesInRange(r, 0, 1, 1) or {}) do
        if not is_trigger(v) then
            local o = v:GetOwner()
            if not (o and is_player(o)) or F.pvp_ok(owner, o) then
                table.insert(out, v)
            end
        end
    end
    for _, p in ipairs(c:GetPlayersInRange(r, 1, 1) or {}) do
        if F.pvp_ok(owner, p) then
            table.insert(out, p)
        end
    end
    return out
end

-- The brewer's side within r of the anchor (the brewer included).
function F.zallies(zn, c, owner, r)
    r = r or zn.r
    local out, seen = {}, {}
    for _, v in ipairs(c:GetFriendlyUnitsInRange(r) or {}) do
        local k = key(v)
        if not seen[k] and not v:IsDead() and not is_trigger(v) and F.ally_of(owner, v) then
            seen[k] = true
            table.insert(out, v)
        end
    end
    if not seen[key(owner)] and not owner:IsDead() and c:IsWithinDistInMap(owner, r) then
        table.insert(out, owner)
    end
    return out
end

-- Adds the brewer to a list when he stands inside ("the brewer included").
function F.with_owner(list, c, owner, r)
    if not owner:IsDead() and c:IsWithinDistInMap(owner, r) then
        table.insert(list, owner)
    end
    return list
end

function F.zone_tell(zn, c, text, extra)
    tell_near(c, zn.r + (extra or 15), text)
end

-- Effects -------------------------------------------------------------------------------------------

local NOOP = function() end

-- gate: "harm" (self or foe), "help" (self or ally), "both" (any of them). Ward forms are "help". A
-- harmful effect without a Ward form does nothing under Ward. Every apply runs protected.
local function define(id, gate, apply, ward)
    if SKIP[id] then
        return
    end
    local function wrap(fn, g)
        if not fn then
            return nil
        end
        if fn == NOOP then
            return NOOP
        end
        return function(u, s, amt, d, brew)
            if not u or u:IsDead() or is_trigger(u) then
                return
            end
            brew = brew or {}
            local ok, err = pcall(function()
                local rel = F.relation(u, brew)
                if not rel or (g == "harm" and rel == "ally") or (g == "help" and rel == "foe") then
                    return
                end
                fn(u, s or 1, amt or 10, d or 30000, brew, rel)
            end)
            if not ok then
                log(id .. ": " .. tostring(err))
            end
        end
    end
    if not ward and HARMFUL[id] then
        ward = NOOP
    end
    E.define(id, wrap(apply, gate), wrap(ward, "help"))
end

-- A ward flag for the effect's time (at most 10 min).
local function ward_flag(name)
    return function(u, s, amt, d)
        flag(u, name, span(d))
    end
end

-- J1 Verdant Sprout ------------------------------------------------------------------------------------

Z.kind("verdant", { name = "Verdant Sprout", harm = true, r = 8,
    start = function(zn, c)
        F.go(zn, c, "greenery", zn.x, zn.y, zn.z)
    end,
    tick = function(zn, c, owner, map, t)
        for _, v in ipairs(F.zfoes(zn, c, owner)) do
            local k = key(v)
            if (zn.cd[k] or 0) <= t and F.wet(v) then
                zn.cd[k] = t + 4000
                if F.cc(v, "root", 1500 + zn.s * 150) then
                    tell(v, "Vines sprout from your wet skin and bind you.")
                end
            end
        end
    end })

define("verdant_sprout", "harm", function(u, s, amt, d, brew)
    F.zone("verdant", u, brew, s, amt, d)
end, function(u, s, amt, d)
    local ms = span(d, 600000)
    local st, kept = begin("bloom", u, ms, { amt = amt }, true)
    st.amt = math.max(st.amt or 0, amt)
    E.cast(u, "are_mk_bloom", 0, rem(st))
    if kept then
        return
    end
    run(u, "bloom", st, 2000, function(x, s2)
        if F.wet(x) then
            F.heal(x, s2.amt * 0.4)
        end
    end, function(x)
        x:RemoveAura(sid("are_mk_bloom"))
    end)
end)

-- J2 Drenched ------------------------------------------------------------------------------------------
-- The fire and nature parts are the aura; the chain and the freeze come from the damage dispatcher.

define("drenched", "both", function(u, s, amt, d)
    local k = key(u)
    if has_flag(k, "waterproof") then
        return
    end
    local ms = span(d, 120000)
    local st = begin("drenched", u, ms, nil, true)
    F.douse(u)
    E.cast(u, "are_wet", -50, math.floor(rem(st)))
end, function(u, s, amt, d)
    flag(u, "waterproof", span(d))
    finish("drenched", key(u))
    u:RemoveAura(sid("are_wet"))
end)

-- Ends the soak (a freeze, a ward).
function F.dry(x)
    finish("drenched", key(x))
    x:RemoveAura(sid("are_wet"))
end

-- A lightning hit on a wet unit leaps to up to 4 other wet units within 8 yd that its attacker may
-- hit (Grounded units neither pass nor take it), at half the damage, dealt by the same attacker.
function F.chain(x, ag, amount)
    local a = fetch(x, ag)
    if not a or a:IsDead() or x:IsDead() or amount < 1 or has_flag(key(x), "grounded") then
        return
    end
    local r = math.min(60, a:GetDistance(x) + 8)
    local xk, n = key(x), 0
    local cands = {}
    for _, o in ipairs(a:GetCreaturesInRange(r, 0, 1, 1) or {}) do
        table.insert(cands, o)
    end
    for _, o in ipairs(a:GetPlayersInRange(r, 1, 1) or {}) do
        table.insert(cands, o)
    end
    for _, o in ipairs(cands) do
        if n >= 4 then
            break
        end
        local ok_ = key(o)
        if ok_ ~= xk and not is_trigger(o) and x:GetDistance(o) <= 8 and F.wet(o) and not has_flag(ok_, "grounded")
            and F.can_hit(a, o) then
            n = n + 1
            F.emit(function()
                a:DealDamage(o, amount, false, C.INDEX[C.NATURE])
            end)
        end
    end
end

-- J3 Charged Puddle ------------------------------------------------------------------------------------

Z.kind("puddle", { name = "Charged Puddle", harm = true, r = 4, period = 500, life = 45000,
    tick = function(zn, c, owner, map, t)
        local inside = {}
        for _, v in ipairs(F.zfoes(zn, c, owner)) do
            local k = key(v)
            inside[k] = true
            if not zn.d[k] and (zn.cd[k] or 0) <= t and not has_flag(k, "grounded") then
                zn.cd[k] = t + 5000
                F.cc(v, "stun", 1000)
                if F.wet(v) then
                    F.hurt(v, C.NATURE, zn.amt * 0.6)
                end
                tell(v, "The puddle crackles: a shock locks your legs.")
            end
        end
        zn.d = inside
    end })

define("charged_puddle", "both", function(u, s, amt, d, brew)
    F.zone("puddle", u, brew, s, amt, d)
end, ward_flag("grounded"))

-- J4 Swamp-Gas Blood -----------------------------------------------------------------------------------
-- The bearer's wounds (at most one every 3 s) leave a gas patch where it stands: foes inside are
-- slowed; fire touching a patch (a fire hit within 4 yd of it, or a fire spell aimed at it) blows it.

Z.kind("gaspatch", { name = "Swamp gas", harm = true, r = 3, life = 12000, maxlife = 12000, cap = 4,
    tick = function(zn, c, owner, map, t)
        if zn.d.boom then
            local hit = 0
            for _, v in ipairs(F.zfoes(zn, c, owner, 5)) do
                F.hurt(v, C.FIRE, zn.amt * 1.5, 0.25, true)
                hit = hit + 1
            end
            F.zone_tell(zn, c, "The swamp gas explodes" .. (hit > 0 and (" (" .. hit .. " caught)") or "") .. ".")
            zn.until_ = t
            return
        end
        for _, v in ipairs(F.zfoes(zn, c, owner)) do
            if not has_flag(key(v), "surefoot") then
                F.slow(v, 40, 1500)
            end
        end
    end })

define("swamp_gas_blood", "both", function(u, s, amt, d, brew)
    local ms = span(d, 300000)
    local st = begin("gas", u, ms, { amt = amt, s = s, cd = 0 }, true)
    st.brew = { by = brew.by or brew.brewer, brewer = brew.by or brew.brewer }
    st.amt = math.max(st.amt or 0, amt)
    E.cast(u, "are_mk_gas", 0, math.floor(rem(st)))
end)

function F.gas_patch(x, st, px, py, pz)
    if st.closed or x:IsDead() or not active("gas", key(x)) then
        return
    end
    F.zone("gaspatch", x, st.brew, st.s, st.amt, 12000, { x = px, y = py, z = pz })
end

-- Fire near a patch: it is marked to blow on its next tick.
function F.gas_fire(m, inst, x, y, r)
    for _, zn in ipairs(Z.list) do
        if zn.kind == "gaspatch" and not zn.closed and zn.map == m and zn.inst == inst
            and (zn.x - x) ^ 2 + (zn.y - y) ^ 2 <= r * r then
            zn.d.boom = true
            zn.next_ = 0
        end
    end
end

-- J5 Cursed Flame --------------------------------------------------------------------------------------

define("cursed_flame", "harm", function(u, s, amt, d)
    local ms = span(d, 60000)
    local st = begin("cursed", u, ms, nil, true)
    E.cast(u, "are_cursed", math.max(1, amt * 0.5), math.floor(rem(st)))
end, function(u, s, amt, d, brew)
    F.zone("blessed", u, brew, s, amt, d)
end)

function F.cleanse_curse(x)
    if active("cursed", key(x)) then
        finish("cursed", key(x))
        x:RemoveAura(sid("are_cursed"))
        tell(x, "Holy light breaks the cursed flame.")
    end
end

-- Blessed Ground: fire on the brewer's side inside heals instead (the dispatcher).
Z.kind("blessed", { name = "Blessed Ground", r = 8, hub = true,
    start = function(zn, c)
        F.go(zn, c, "flower", zn.x, zn.y, zn.z)
    end,
    tick = NOOP })

-- J6 Rime Halo -----------------------------------------------------------------------------------------

Z.kind("rime", { name = "Rime Halo", r = 8, period = 3000, follow = true, life = 120000, maxlife = 120000,
    tick = function(zn, c, owner, map, t)
        for _, v in ipairs(F.zallies(zn, c, owner)) do
            if v:IsInWater() then
                F.aura(v, "are_waterwalk", 0, 5000)
            end
        end
        for _, v in ipairs(F.zfoes(zn, c, owner, 3)) do
            local k = key(v)
            if (zn.cd[k] or 0) <= t then
                zn.cd[k] = t + 6000
                F.cc(v, "root", 1000)
            end
        end
    end })

define("rime_halo", "help", function(u, s, amt, d, brew)
    local zn = F.zone("rime", u, brew, s, amt, span(d, 120000))
    if zn then
        E.cast(u, "are_mk_rime", 0, math.floor(math.max(1000, zn.until_ - now())))
    end
end)

-- J7 Slime Spittle -------------------------------------------------------------------------------------

Z.kind("slime", { name = "Slime", harm = true, r = 2.5, period = 500, life = 10000, maxlife = 10000, cap = 5,
    tick = function(zn, c, owner, map, t)
        for _, v in ipairs(F.zfoes(zn, c, owner)) do
            local k = key(v)
            if (zn.cd[k] or 0) <= t and not has_flag(k, "surefoot") then
                zn.cd[k] = t + 3000
                if math.random() < 0.3 then
                    F.cc(v, "stun", 1000)
                    tell(v, "You slip on the slime and fall.")
                else
                    F.push(v, zn.x, zn.y, 1)
                end
            end
        end
    end })

define("slime_spittle", "both", function(u, s, amt, d, brew)
    local ms = span(d, 120000)
    local st, kept = begin("slime", u, ms, { s = s, amt = amt }, true)
    st.brew = { by = brew.by or brew.brewer, brewer = brew.by or brew.brewer }
    E.cast(u, "are_mk_slime", 0, math.floor(rem(st)))
    if kept then
        return
    end
    run(u, "slime", st, 2000, function(x, s2)
        local px, py, pz = s2.lx, s2.ly, s2.lz
        if F.moved(x, s2, 2000) >= 1.5 and px then
            F.zone("slime", x, s2.brew, s2.s, s2.amt, 10000, { x = px, y = py, z = pz })
        end
        s2.lz = x:GetZ()
    end, function(x)
        x:RemoveAura(sid("are_mk_slime"))
    end)
end, ward_flag("surefoot"))

-- J8 Liquefaction --------------------------------------------------------------------------------------

Z.kind("mud", { name = "Liquefaction", r = 8, follow = true, life = 120000, maxlife = 120000,
    tick = function(zn, c, owner, map, t)
        local bearer = map:GetWorldObject(zn.follow)
        local bk = bearer and key(bearer)
        for _, v in ipairs(F.zfoes(zn, c, owner)) do
            if key(v) ~= bk and not has_flag(key(v), "surefoot") then
                F.slow(v, 40, 1500)
            end
        end
        if bearer and zn.n % 2 == 1 then
            F.aura(bearer, "are_hush", -math.min(20, 4 + zn.s * 2), 2500)
        end
    end })

define("liquefaction", "help", function(u, s, amt, d, brew)
    local zn = F.zone("mud", u, brew, s, amt, span(d, 120000))
    if zn then
        E.cast(u, "are_mk_mud", 0, math.floor(math.max(1000, zn.until_ - now())))
    end
end, ward_flag("surefoot"))

-- J9 Gloo Foam -----------------------------------------------------------------------------------------
-- Roots foes (and the drinker), smothers burning on anyone, and sets into a rubble platform (at most
-- one per unit every 5 s, 20 s each, at most 6 standing per brewer).

L.platforms = {} -- brewer key -> list of { g, until_ }

define("gloo_foam", "both", function(u, s, amt, d, brew, rel)
    F.douse(u)
    if rel ~= "ally" then
        F.cc(u, "root", 2000 + s * 200)
    end
    local k = key(u)
    local bk = tostring(brew.by or brew.brewer or k)
    if not C.GO.rubble or not F.every("foam:" .. k, 5000) then
        return
    end
    local list = L.platforms[bk] or {}
    L.platforms[bk] = list
    local t = now()
    for i = #list, 1, -1 do
        if list[i].until_ < t then
            table.remove(list, i)
        end
    end
    if #list >= 6 then
        return
    end
    local go = u:SummonGameObject(C.GO.rubble, u:GetX(), u:GetY(), u:GetZ(), u:GetO(), 20)
    if go then
        table.insert(list, { g = go:GetGUID(), until_ = t + 20000 })
    end
end)

-- J10 Creeping Lichen ----------------------------------------------------------------------------------

Z.kind("lichen", { name = "Creeping Lichen", harm = true, r = 10,
    start = function(zn, c)
        zn.d.patches = { { x = zn.x, y = zn.y } }
        F.go(zn, c, "mushrooms", zn.x, zn.y, zn.z)
    end,
    tick = function(zn, c, owner, map, t)
        local patches = zn.d.patches
        if zn.n % 4 == 0 and #patches < 6 then
            local p = patches[math.random(#patches)]
            local a = math.random() * 2 * math.pi
            local nx, ny = p.x + 2.5 * math.cos(a), p.y + 2.5 * math.sin(a)
            if flat(nx, ny, zn.x, zn.y) <= zn.r - 2 then
                table.insert(patches, { x = nx, y = ny })
                F.go(zn, c, "mushrooms", nx, ny, zn.z)
            end
        end
        for _, v in ipairs(F.zfoes(zn, c, owner)) do
            local k = key(v)
            if (zn.cd[k] or 0) <= t then
                for _, p in ipairs(patches) do
                    if flat(v:GetX(), v:GetY(), p.x, p.y) <= 2.5 then
                        zn.cd[k] = t + 3000
                        F.aura(v, "are_lichen", math.max(1, zn.amt * 0.4), 6000)
                        break
                    end
                end
            end
        end
    end })

define("creeping_lichen", "harm", function(u, s, amt, d, brew)
    F.zone("lichen", u, brew, s, amt, d)
end)

-- J11 Witches' Jelly -----------------------------------------------------------------------------------
-- Foes inside are jellied (a poison and a timed armour loss); every tick the jelly copies itself onto
-- foes touching a jellied unit (at most 12 per zone, only while the zone lasts).

Z.kind("jelly", { name = "Witches' Jelly", harm = true, r = 8, period = 2000, life = 45000,
    start = function(zn)
        zn.d.jellied, zn.d.count = {}, 0
    end,
    tick = function(zn, c, owner, map, t)
        local foes = F.zfoes(zn, c, owner, zn.r + 10)
        local function jelly(v)
            local k = key(v)
            if not zn.d.jellied[k] then
                if zn.d.count >= 12 then
                    return
                end
                zn.d.count = zn.d.count + 1
                zn.d.jellied[k] = true
            end
            F.aura(v, "are_jelly", math.max(1, zn.amt * 0.3), 6000)
            F.aura(v, "are_gear_rot", -math.floor(v:GetLevel() * zn.s * 3), 6000)
        end
        local stuck = {}
        for _, v in ipairs(foes) do
            if zn.d.jellied[key(v)] then
                table.insert(stuck, v)
            end
            if flat(v:GetX(), v:GetY(), zn.x, zn.y) <= zn.r then
                jelly(v)
            end
        end
        for _, j in ipairs(stuck) do
            for _, v in ipairs(foes) do
                if not zn.d.jellied[key(v)] and j:GetDistance(v) <= 1.5 then
                    jelly(v)
                end
            end
        end
    end })

define("witches_jelly", "harm", function(u, s, amt, d, brew)
    F.zone("jelly", u, brew, s, amt, d)
end)

-- J12 Court of Rot -------------------------------------------------------------------------------------
-- Around the bearer: foes lose healing over time (MOD_HOT_PCT -100), hostile beasts flee (a short
-- fear, at most every 8 s) and a foe's food or drink spoils (the aura hook). Selective Rot (the ward)
-- keeps the first part only.

Z.kind("court", { name = "Court of Rot", r = 8, period = 2000, follow = true, life = 120000, maxlife = 120000,
    tick = function(zn, c, owner, map, t)
        for _, v in ipairs(F.zfoes(zn, c, owner)) do
            F.aura(v, "are_hot_stop", -100, 2500)
            if not zn.d.ward and is_creature(v) and v:GetCreatureType() == C.BEAST then
                local k = key(v)
                if (zn.cd[k] or 0) <= t then
                    zn.cd[k] = t + 8000
                    F.cc(v, "fear", 2000)
                end
            end
        end
    end })

define("court_of_rot", "harm", function(u, s, amt, d, brew)
    local zn = F.zone("court", u, brew, s, amt, span(d, 120000))
    if zn then
        E.cast(u, "are_mk_court", 0, math.floor(math.max(1000, zn.until_ - now())))
    end
end, function(u, s, amt, d, brew)
    local zn = F.zone("court", u, brew, s, amt, span(d, 120000))
    if zn then
        zn.d.ward = true
    end
end)

-- A foe's food or drink near a (non-ward) court spoils.
function F.spoil(p, a)
    local id = a:GetAuraId()
    local info = GetSpellInfo(id)
    if not info or not C.FOOD[info:GetSpellSpecific()] then
        return
    end
    for _, zn in ipairs(Z.list) do
        if zn.kind == "court" and not zn.closed and not zn.d.ward and zn.map == p:GetMapId()
            and zn.inst == p:GetInstanceId() and flat(p:GetX(), p:GetY(), zn.x, zn.y) <= zn.r then
            local owner = GetPlayerByGUID(zn.owner)
            if owner and F.pvp_ok(owner, p) then
                later(p, 1, function(x)
                    x:RemoveAura(id)
                    tell(x, "Your meal spoils in the Court of Rot.")
                end)
                return
            end
        end
    end
end

-- J13 Chalk Line (simplified) --------------------------------------------------------------------------
-- A 10 yd row of rubble across the splash (facing the brewer), or 4 yd ahead of the drinker. Foes that
-- cross it are knocked back to their side.

Z.kind("chalk", { name = "Chalk Line", r = 6, period = 500,
    start = function(zn, c, owner, u, brew)
        local nx, ny
        local src = brew and brew.source
        if src and type(src.x) == "number" and flat(owner:GetX(), owner:GetY(), zn.x, zn.y) > 1 then
            local d = flat(owner:GetX(), owner:GetY(), zn.x, zn.y)
            nx, ny = (zn.x - owner:GetX()) / d, (zn.y - owner:GetY()) / d
        else
            local o = u:GetO()
            nx, ny = math.cos(o), math.sin(o)
            local px, py = zn.x + 4 * nx, zn.y + 4 * ny
            zn.x, zn.y = px, py
            c:NearTeleport(px, py, zn.z, 0)
        end
        zn.d.nx, zn.d.ny = nx, ny -- the line's normal (away from the brewer)
        zn.d.dx, zn.d.dy = -ny, nx -- along the line
        zn.d.side = {}
        for i = -2, 2 do
            F.go(zn, c, "rubble", zn.x + zn.d.dx * i * 2.2, zn.y + zn.d.dy * i * 2.2, zn.z)
        end
    end,
    tick = function(zn, c, owner, map, t)
        local dd = zn.d
        for _, v in ipairs(F.zfoes(zn, c, owner, zn.r + 2)) do
            local k = key(v)
            if not has_flag(k, "linebreaker") then
                local rx, ry = v:GetX() - zn.x, v:GetY() - zn.y
                local side = (rx * dd.nx + ry * dd.ny) >= 0 and 1 or -1
                local along = rx * dd.dx + ry * dd.dy
                local prev = dd.side[k]
                if prev and prev ~= side and math.abs(along) <= 5.5 then
                    -- Back toward the side it came from.
                    F.push(v, v:GetX() - prev * dd.nx * 2, v:GetY() - prev * dd.ny * 2, 2)
                else
                    dd.side[k] = side
                end
            end
        end
    end })

define("chalk_line", "both", function(u, s, amt, d, brew)
    F.zone("chalk", u, brew, s, amt, d)
end, ward_flag("linebreaker"))

-- J14 Intent Dome (simplified) -------------------------------------------------------------------------

Z.kind("dome", { name = "Intent Dome", r = 6, period = 500, life = 30000, hub = true,
    tick = function(zn, c, owner, map, t)
        for _, v in ipairs(F.zfoes(zn, c, owner)) do
            local k = key(v)
            if (zn.cd[k] or 0) <= t and not has_flag(k, "linebreaker") then
                zn.cd[k] = t + 1000
                local d = flat(v:GetX(), v:GetY(), zn.x, zn.y)
                F.push(v, zn.x, zn.y, d > zn.r - 3 and 1 or 2)
            end
        end
    end })

define("intent_dome", "both", function(u, s, amt, d, brew)
    F.zone("dome", u, brew, s, amt, d)
end)

-- J15 Sanctuary Ground ---------------------------------------------------------------------------------
-- The dispatcher zeroes every hit where attacker or victim is inside (bosses' hits pass); an attacker
-- inside is thrown out on the next tick and the circle shrinks by 1.5 yd (gone below 3 yd).

Z.kind("sanct", { name = "Sanctuary Ground", r = 8, period = 500, life = 30000, hub = true,
    start = function(zn, c)
        zn.d.out = {}
        F.zone_tell(zn, c, "A circle of sanctuary forms: no blow lands inside it.")
    end,
    tick = function(zn, c, owner, map, t)
        for k, g in pairs(zn.d.out) do
            zn.d.out[k] = nil
            local v = map:GetWorldObject(g)
            if v and not v:IsDead() and flat(v:GetX(), v:GetY(), zn.x, zn.y) <= zn.r + 1 then
                F.push(v, zn.x, zn.y, 3)
                tell(v, "The sanctuary throws you out.")
            end
        end
        if zn.r < 3 then
            F.zone_tell(zn, c, "The sanctuary circle closes.")
            zn.until_ = t
        end
    end })

define("sanctuary_ground", "both", function(u, s, amt, d, brew)
    F.zone("sanct", u, brew, s, amt, d)
end)

-- J16 Sun Truce ----------------------------------------------------------------------------------------
-- Everyone hostile to the brewer who can see the bearer (20 yd, line of sight) is pacified, and so is
-- the bearer and the brewer when he sees it. Hostile Truce (the ward): only those foes.

Z.kind("truce", { name = "Sun Truce", r = 20, follow = true, life = 20000, maxlife = 30000,
    tick = function(zn, c, owner, map, t)
        local bearer = map:GetWorldObject(zn.follow)
        if not bearer then
            return
        end
        local bk = key(bearer)
        for _, v in ipairs(F.zfoes(zn, c, owner)) do
            if not is_boss(v) and (key(v) == bk or bearer:IsWithinLoS(v)) then
                F.aura(v, "are_pacify", 0, 1500)
            end
        end
        if not zn.d.ward then
            if not is_boss(bearer) then
                F.aura(bearer, "are_pacify", 0, 1500)
            end
            if key(owner) ~= bk and owner:GetDistance(bearer) <= zn.r and bearer:IsWithinLoS(owner) then
                F.aura(owner, "are_pacify", 0, 1500)
            end
        end
    end })

define("sun_truce", "both", function(u, s, amt, d, brew, rel)
    local zn = F.zone("truce", u, brew, s, amt, span(d, 20000))
    if zn then
        -- On one of the brewer's allies it holds only foes (no control on the brewer's side).
        zn.d.ward = zn.d.ward or rel == "ally"
        E.cast(u, "are_mk_truce", 0, math.floor(math.max(1000, zn.until_ - now())))
    end
end, function(u, s, amt, d, brew)
    local zn = F.zone("truce", u, brew, s, amt, span(d, 20000))
    if zn then
        zn.d.ward = true
        E.cast(u, "are_mk_truce", 0, math.floor(math.max(1000, zn.until_ - now())))
    end
end)

-- J17 Night Parade -------------------------------------------------------------------------------------
-- A 30 yd line through the spot (away from the brewer, else the bearer's facing). The procession takes
-- 8 s to cross, rests 2 s and crosses again; foes within 3 yd of it who are not sitting or kneeling
-- are struck down (shadow damage and a 1 s knockdown, at most every 3 s).

Z.kind("parade", { name = "Night Parade", harm = true, r = 12, period = 500, life = 30000,
    start = function(zn, c, owner, u)
        local dx, dy
        local d = flat(owner:GetX(), owner:GetY(), zn.x, zn.y)
        if d > 1 then
            dx, dy = (zn.x - owner:GetX()) / d, (zn.y - owner:GetY()) / d
        else
            local o = u:GetO()
            dx, dy = math.cos(o), math.sin(o)
        end
        -- Across the brewer's view: the line runs perpendicular to it.
        zn.d.ax, zn.d.ay = zn.x + dy * 12, zn.y - dx * 12
        zn.d.bx, zn.d.by = zn.x - dy * 12, zn.y + dx * 12
        F.zone_tell(zn, c, "A spectral procession sets out across the ground. Sit or kneel to let it pass.")
    end,
    tick = function(zn, c, owner, map, t)
        local cycle = (t - zn.born) % 10000
        if cycle > 8000 then
            return
        end
        local f = cycle / 8000
        local qx, qy = zn.d.ax + (zn.d.bx - zn.d.ax) * f, zn.d.ay + (zn.d.by - zn.d.ay) * f
        if zn.n % 2 == 0 then
            F.go(zn, c, "wisp", qx, qy, zn.z, 2)
        end
        for _, v in ipairs(F.zfoes(zn, c, owner, zn.r + 3)) do
            local k = key(v)
            if (zn.cd[k] or 0) <= t and flat(v:GetX(), v:GetY(), qx, qy) <= 3 and not F.crouched(v) then
                zn.cd[k] = t + 3000
                F.hurt(v, C.SHADOW, zn.amt * 1.5)
                F.cc(v, "stun", 1000)
                tell(v, "The night parade strikes you down.")
            end
        end
    end })

define("night_parade", "harm", function(u, s, amt, d, brew)
    F.zone("parade", u, brew, s, amt, d)
end, ward_flag("bowed"))

-- J18 Otataral Dust (simplified) -----------------------------------------------------------------------

Z.kind("otataral", { name = "Otataral Dust", harm = true, r = 8, life = 30000,
    start = function(zn, c)
        F.zone_tell(zn, c, "Otataral dust settles: magic dies here.")
    end,
    tick = function(zn, c, owner, map, t)
        for _, v in ipairs(F.with_owner(F.zfoes(zn, c, owner), c, owner, zn.r)) do
            if not is_boss(v) then
                F.aura(v, "are_otataral", 0, 1500)
            end
        end
    end })

define("otataral_dust", "both", function(u, s, amt, d, brew)
    F.zone("otataral", u, brew, s, amt, d)
end)

-- J19 Normality Haze (simplified) ----------------------------------------------------------------------
-- Silence inside; a brew that lands on someone inside (the haze at least 1 s old, no Wild Core) is
-- held, at most 3 per unit, and goes off when it steps out or the haze ends (the before_apply filter
-- below, so it does not replace the engine's E.apply).

Z.kind("haze", { name = "Normality Haze", harm = true, r = 8, life = 30000,
    tick = function(zn, c, owner, map, t)
        for _, v in ipairs(F.with_owner(F.zfoes(zn, c, owner), c, owner, zn.r)) do
            if not is_boss(v) and not has_flag(key(v), "wild") then
                F.aura(v, "are_silence", 0, 1500)
            end
        end
        F.release(zn, map, false)
    end,
    done = function(zn, c, map)
        F.release(zn, map, true)
    end })

define("normality_haze", "both", function(u, s, amt, d, brew)
    F.zone("haze", u, brew, s, amt, d)
end, ward_flag("wild"))

-- Holds a brew landing inside a haze; true when held.
function F.hold(u, brew)
    if not u or not brew or type(brew.effects) ~= "table" or (Z.live.haze or 0) == 0 then
        return false
    end
    local k = key(u)
    if has_flag(k, "wild") then
        return false
    end
    for _, e in ipairs(brew.effects) do
        if e.id == "normality_haze" then
            return false
        end
    end
    local zn = F.zone_at(u, "haze")
    if not zn or now() - zn.born < 1000 then
        return false
    end
    local list = L.held[k] or {}
    local tag = tostring(brew.effects)
    for _, h in ipairs(list) do
        if h.tag == tag then
            return true -- the same brew again (a smoke pulse): already waiting
        end
    end
    if #list >= 3 then
        return true -- full: the haze swallows it
    end
    table.insert(list, { brew = brew, zone = zn.id, guid = u:GetGUID(), tag = tag })
    L.held[k] = list
    E.cast(u, "are_mk_held", 0, math.floor(math.max(1000, zn.until_ - now())))
    tell(u, "The haze holds the brew: it waits until you step out.")
    return true
end

-- Lets held brews go: those of units no longer inside (or all, when the haze ends).
function F.release(zn, map, all)
    for k, list in pairs(L.held) do
        for i = #list, 1, -1 do
            local h = list[i]
            if h.zone == zn.id then
                local u = map and map:GetWorldObject(h.guid)
                local out = all or not u or u:IsDead()
                    or flat(u:GetX(), u:GetY(), zn.x, zn.y) > zn.r
                if out then
                    table.remove(list, i)
                    if u and not u:IsDead() and (u:GetTypeId() == 3 or u:GetTypeId() == 4) then
                        u:RemoveAura(sid("are_mk_held"))
                        local brew = h.brew
                        later(u, 1, function(x)
                            if not x:IsDead() and type(E.apply) == "function" then
                                E.apply(x, brew)
                            end
                        end)
                    end
                end
            end
        end
        if #list == 0 then
            L.held[k] = nil
        end
    end
end

-- The engine's hook, not a wrap of E.apply: filters from every wave file share the one list, and a
-- reload replaces it with this load's closure. Runs only while a haze lives.
if type(E.before_apply) == "function" and not E.w6a_haze_filter then
    E.w6a_haze_filter = true
    E.before_apply(function(unit, brew)
        if (Z.live.haze or 0) == 0 then
            return
        end
        local ok, held = pcall(F.hold, unit, brew)
        if not ok then
            log("haze hold: " .. tostring(held))
            return
        end
        if held then
            return false
        end
    end)
end

-- J20 Dead Circle --------------------------------------------------------------------------------------
-- One school (picked when it forms) does nothing to anyone inside: the brewer's side and foes alike
-- (never neutral NPCs or bosses). Environmental damage (lava, falls) is not a school and stays.

Z.kind("deadc", { name = "Dead Circle", r = 8, life = 30000, noinst = true,
    start = function(zn, c)
        zn.d.school = C.MAGIC[math.random(#C.MAGIC)]
        F.zone_tell(zn, c, "A dead circle forms: " .. C.SCHOOL_NAME[zn.d.school] .. " magic does nothing inside.")
    end,
    tick = function(zn, c, owner, map, t)
        local k = "are_dead_" .. C.SCHOOL_NAME[zn.d.school]
        local list = F.zfoes(zn, c, owner)
        for _, v in ipairs(F.zallies(zn, c, owner)) do
            table.insert(list, v)
        end
        for _, v in ipairs(list) do
            if not is_boss(v) then
                F.aura(v, k, 0, 1500)
            end
        end
    end })

define("dead_circle", "both", function(u, s, amt, d, brew)
    F.zone("deadc", u, brew, s, amt, d)
end)

-- J21 Fungal Shift / J22 Disturbed Weave ----------------------------------------------------------------
-- The dispatcher: a hit of the zone's school A on a unit inside does nothing and lands again a moment
-- later as school B, from the same attacker (Locked Humours / Steady Weave attackers keep theirs).

local SHIFTS = { { 4, 16 }, { 16, 4 }, { 2, 32 }, { 32, 2 }, { 8, 64 }, { 64, 8 } }

Z.kind("fungal", { name = "Fungal Shift", r = 8, life = 30000, hub = true,
    start = function(zn, c)
        local p = SHIFTS[math.random(#SHIFTS)]
        zn.d.from, zn.d.to = p[1], p[2]
        F.zone_tell(zn, c, "Fungal spores drift: " .. C.SCHOOL_NAME[p[1]] .. " turns to " .. C.SCHOOL_NAME[p[2]] .. " here.")
    end,
    tick = NOOP })

Z.kind("weave", { name = "Disturbed Weave", r = 8, life = 30000, hub = true,
    start = function(zn, c)
        F.zone_tell(zn, c, "The weave of magic twists: spells land as any school here.")
    end,
    tick = NOOP })

define("fungal_shift", "both", function(u, s, amt, d, brew)
    F.zone("fungal", u, brew, s, amt, d)
end, ward_flag("humours"))

define("disturbed_weave", "both", function(u, s, amt, d, brew)
    F.zone("weave", u, brew, s, amt, d)
end, ward_flag("steady"))

-- Re-deals `amount` from the attacker (by GUID) to x as school bit `to`.
function F.redeal(x, ag, amount, to)
    local a = fetch(x, ag)
    if not a or a:IsDead() or x:IsDead() or amount < 1 then
        return
    end
    F.emit(function()
        a:DealDamage(x, amount, false, C.INDEX[to])
    end)
end

-- J23 Thin Reality -------------------------------------------------------------------------------------
-- Abilities cast inside by the brewer or a PvP-open foe thin it: every third cast of a caster tears a
-- wisp loose on them (shadow damage, 10%); at 12 casts something comes through and strikes the top
-- caster every 2 s for 10 s. Creatures' casts are not counted.

Z.kind("thin", { name = "Thin Reality", harm = true, r = 12, life = 60000,
    start = function(zn)
        zn.d.count, zn.d.total = {}, 0
    end,
    tick = function(zn, c, owner, map, t)
        local h = zn.d.hunt
        if h and t <= h.until_ and zn.n % 2 == 0 then
            local v = map:GetWorldObject(h.guid)
            if v and not v:IsDead() and flat(v:GetX(), v:GetY(), zn.x, zn.y) <= zn.r + 20 then
                F.hurt(v, C.SHADOW, zn.amt * 1.2)
                tell(v, "Something from outside the world tears at you.")
            end
        end
    end })

define("thin_reality", "harm", function(u, s, amt, d, brew)
    F.zone("thin", u, brew, s, amt, d)
end, ward_flag("anchored"))

-- From the cast hook: p cast ability `id` (not triggered, known).
function F.thin_cast(p)
    local k = key(p)
    if has_flag(k, "anchored") then
        return
    end
    for _, zn in ipairs(F.zones_at(p, { thin = true }) or {}) do
        local owner = GetPlayerByGUID(zn.owner)
        if owner and (key(owner) == k or F.pvp_ok(owner, p)) then
            zn.d.guids = zn.d.guids or {}
            zn.d.guids[k] = p:GetGUID()
            zn.d.count[k] = (zn.d.count[k] or 0) + 1
            zn.d.total = zn.d.total + 1
            if zn.d.count[k] % 3 == 0 then
                local amt = zn.amt
                later(p, 1, function(x)
                    F.hurt(x, C.SHADOW, amt * 0.6, 0.1)
                    tell(x, "Your spell thins reality: a void wisp tears loose on you.")
                end)
            end
            if zn.d.total >= 12 and not zn.d.hunt then
                local top, best
                for ck, n in pairs(zn.d.count) do
                    if not best or n > best then
                        best, top = n, ck
                    end
                end
                zn.d.hunt = { guid = zn.d.guids[top], until_ = now() + 10000 }
                tell(owner, "Reality tears open in the thinned area: something comes through.")
            end
        end
    end
end

-- J25 Moss Hush ----------------------------------------------------------------------------------------

Z.kind("moss", { name = "Moss Hush", r = 8,
    start = function(zn, c)
        F.go(zn, c, "mushrooms", zn.x, zn.y, zn.z)
    end,
    tick = function(zn, c, owner, map, t)
        for _, v in ipairs(F.zallies(zn, c, owner)) do
            F.aura(v, "are_moss", math.floor(5 + zn.s * 3), 1500)
        end
    end })

define("moss_hush", "both", function(u, s, amt, d, brew)
    F.zone("moss", u, brew, s, amt, d)
end)

-- J28 Friendly Street ----------------------------------------------------------------------------------
-- Allies inside regenerate in combat; every 4 s an ally farther than 4 yd from the centre, not
-- casting, is carried a step toward it (a stock knockback). Foes lose their way (a short confusion,
-- players at most every 6 s).

Z.kind("street", { name = "Friendly Street", r = 10,
    tick = function(zn, c, owner, map, t)
        for _, v in ipairs(F.zallies(zn, c, owner)) do
            F.aura(v, "are_street", math.floor(math.min(80, 30 + zn.s * 5)), 1500)
            if zn.n % 4 == 0 and not v:IsCasting() and flat(v:GetX(), v:GetY(), zn.x, zn.y) > 4 then
                F.toward(v, zn.x, zn.y, 2)
            end
        end
        for _, v in ipairs(F.zfoes(zn, c, owner)) do
            local k = key(v)
            if (zn.cd[k] or 0) <= t then
                zn.cd[k] = t + (is_player(v) and 6000 or 2000)
                F.cc(v, "confuse", is_player(v) and 1500 or 2000)
            end
        end
    end })

define("friendly_street", "both", function(u, s, amt, d, brew)
    F.zone("street", u, brew, s, amt, d)
end)

-- J29 Talking House ------------------------------------------------------------------------------------

local INSULTS = {
    "Wipe your feet, %s, you were raised in a barn.",
    "Oh look, %s came to visit. Nobody invited %s.",
    "Mind the step, %s. No, the other one.",
    "%s, your boots are louder than your brain.",
    "Out, %s! This house has standards.",
}

Z.kind("house", { name = "Talking House", r = 12,
    tick = function(zn, c, owner, map, t)
        local p = zn.d.pending
        if p and t >= p.at then
            zn.d.pending = nil
            local v = map:GetWorldObject(p.guid)
            if v and not v:IsDead() and flat(v:GetX(), v:GetY(), zn.x, zn.y) <= zn.r + 2 then
                local roll = math.random(3)
                if roll == 1 then
                    F.cc(v, "stun", 1000)
                elseif roll == 2 then
                    F.hurt(v, C.PHYSICAL, zn.amt * 0.8)
                else
                    F.push(v, zn.x, zn.y, 1)
                end
            end
        end
        if zn.n % 4 ~= 0 or zn.d.pending then
            return
        end
        local foes = F.zfoes(zn, c, owner)
        if #foes == 0 then
            return
        end
        local v = foes[math.random(#foes)]
        local name = v:GetName()
        F.zone_tell(zn, c, "The house jeers: \"" .. string.format(INSULTS[math.random(#INSULTS)], name, name) .. "\"")
        for _, a in ipairs(F.zallies(zn, c, owner, zn.r + 10)) do
            if is_player(a) then
                a:SendAreaTriggerMessage("The house creaks a warning: " .. name .. " is about to get it.")
            end
        end
        zn.d.pending = { guid = v:GetGUID(), at = t + 1500 }
    end })

define("talking_house", "both", function(u, s, amt, d, brew)
    F.zone("house", u, brew, s, amt, d)
end)

-- J30 Mood Colours -------------------------------------------------------------------------------------
-- Three 3.5 yd patches 5 yd around the spot: red (anger: more damage done and taken, on anyone of
-- the brewer's side or a foe), blue (sorrow: foes slowed), yellow (cowardice: foes panic, at most
-- every 6 s).

Z.kind("mood", { name = "Mood Colours", r = 10, life = 45000,
    start = function(zn, c)
        local a0 = math.random() * 2 * math.pi
        zn.d.patches = {}
        for i, colour in ipairs({ "red", "blue", "yellow" }) do
            local a = a0 + (i - 1) * 2 * math.pi / 3
            table.insert(zn.d.patches, { colour = colour, x = zn.x + 5 * math.cos(a), y = zn.y + 5 * math.sin(a) })
        end
        F.zone_tell(zn, c, "The ground breaks into colour: red for anger, blue for sorrow, yellow for fear.")
    end,
    tick = function(zn, c, owner, map, t)
        local function patch_of(v)
            for _, p in ipairs(zn.d.patches) do
                if flat(v:GetX(), v:GetY(), p.x, p.y) <= 3.5 then
                    return p.colour
                end
            end
        end
        for _, v in ipairs(F.zfoes(zn, c, owner)) do
            local col = patch_of(v)
            if col == "red" then
                F.aura(v, "are_anger", 15, 1500)
            elseif col == "blue" then
                F.slow(v, 30, 1500)
            elseif col == "yellow" then
                local k = key(v)
                if (zn.cd[k] or 0) <= t then
                    zn.cd[k] = t + 6000
                    F.cc(v, "fear", 1500)
                end
            end
        end
        for _, v in ipairs(F.zallies(zn, c, owner)) do
            if patch_of(v) == "red" then
                F.aura(v, "are_anger", 15, 1500)
            end
        end
    end })

define("mood_colours", "both", function(u, s, amt, d, brew)
    F.zone("mood", u, brew, s, amt, d)
end)

-- J31 Patient Chill ------------------------------------------------------------------------------------

Z.kind("chill", { name = "Patient Chill", harm = true, r = 10, life = 90000, maxlife = 120000,
    start = function(zn)
        zn.d.since, zn.d.seen = {}, {}
    end,
    tick = function(zn, c, owner, map, t)
        for _, v in ipairs(F.zfoes(zn, c, owner)) do
            local k = key(v)
            if not zn.d.since[k] or t - (zn.d.seen[k] or 0) > 3000 then
                zn.d.since[k] = t
            end
            zn.d.seen[k] = t
            local stacks = math.min(16, 2 ^ math.floor((t - zn.d.since[k]) / 10000))
            if F.slow(v, math.min(60, stacks * 3), 1500, "are_chill") then
                local a = v:GetAura(sid("are_chill"))
                if a then
                    a:SetStackAmount(stacks)
                end
            end
            if stacks >= 4 and zn.n % 3 == 0 then
                F.hurt(v, C.FROST, zn.amt * 0.05 * stacks)
            end
        end
    end })

define("patient_chill", "both", function(u, s, amt, d, brew)
    F.zone("chill", u, brew, s, amt, d)
end)

-- J32 Flower Field -------------------------------------------------------------------------------------

Z.kind("flowers", { name = "Flower Field", r = 10,
    start = function(zn, c)
        zn.d.alive = {}
        for i = 0, 2 do
            local a = i * 2 * math.pi / 3
            F.go(zn, c, "flower", zn.x + 3 * math.cos(a), zn.y + 3 * math.sin(a), zn.z)
        end
    end,
    tick = function(zn, c, owner, map, t)
        local alive = {}
        for _, v in ipairs(F.zallies(zn, c, owner)) do
            alive[key(v)] = v:GetGUID()
            F.aura(v, "immune_fear", 0, 1500)
        end
        for k, g in pairs(zn.d.alive) do
            if not alive[k] then
                local v = map:GetWorldObject(g)
                if v and v:IsDead() and flat(v:GetX(), v:GetY(), zn.x, zn.y) <= zn.r then
                    F.zone("glow", c, { by = zn.owner, brewer = zn.owner }, zn.s, zn.amt, 10000,
                        { x = v:GetX(), y = v:GetY(), z = v:GetZ() })
                end
            end
        end
        zn.d.alive = alive
    end })

Z.kind("glow", { name = "Lingering glow", r = 4, period = 2000, life = 10000, maxlife = 10000, cap = 3,
    tick = function(zn, c, owner, map, t)
        for _, v in ipairs(F.zallies(zn, c, owner)) do
            F.heal(v, zn.amt * 0.5)
        end
    end })

define("flower_field", "both", function(u, s, amt, d, brew)
    F.zone("flowers", u, brew, s, amt, d)
end)

-- J33 Cubing Field (simplified) ------------------------------------------------------------------------

Z.kind("cube", { name = "Cubing Field", r = 8, period = 500, life = 45000, hub = true,
    start = function(zn)
        zn.d.cubes, zn.d.queue = {}, {}
    end,
    tick = function(zn, c, owner, map, t)
        for _, q in ipairs(zn.d.queue) do
            if #zn.d.cubes < 8 then
                local go = F.go(zn, c, "rubble", q.x, q.y, q.z, 20)
                table.insert(zn.d.cubes, { x = q.x, y = q.y, g = go and go:GetGUID() or nil, until_ = t + 20000 })
            end
        end
        zn.d.queue = {}
        if #zn.d.cubes == 0 then
            return
        end
        local allies = F.zallies(zn, c, owner, zn.r + 2)
        for i = #zn.d.cubes, 1, -1 do
            local cube = zn.d.cubes[i]
            local taken = cube.until_ < t
            for _, v in ipairs(allies) do
                if not taken and flat(v:GetX(), v:GetY(), cube.x, cube.y) <= 2 then
                    taken = true
                    if v:GetPowerType() == 0 and v:GetMaxPower(0) > 0 then
                        v:ModifyPower(math.floor(zn.amt * 0.5), 0)
                    else
                        F.heal(v, zn.amt * 0.3)
                    end
                    tell(v, "You pick up an inert cube: it melts into you.")
                end
            end
            if taken then
                table.remove(zn.d.cubes, i)
                local go = cube.g and map:GetWorldObject(cube.g)
                if go and go:GetTypeId() == 5 then
                    go:Despawn()
                end
            end
        end
    end })

define("cubing_field", "both", function(u, s, amt, d, brew)
    F.zone("cube", u, brew, s, amt, d)
end)

-- J35 Sloth Field --------------------------------------------------------------------------------------

Z.kind("sloth", { name = "Sloth Field", harm = true, r = 8, period = 2000,
    tick = function(zn, c, owner, map, t)
        local n = 0
        for _, v in ipairs(F.zfoes(zn, c, owner)) do
            if not has_flag(key(v), "diligence") then
                F.aura(v, "are_sloth", -50, 2500)
                n = n + 1
            end
        end
        if n > 0 and not owner:IsDead() and flat(owner:GetX(), owner:GetY(), zn.x, zn.y) <= 40 then
            local gain = math.min(zn.amt, zn.amt * 0.15 * n)
            F.heal(owner, gain)
            if owner:GetPowerType() == 0 and owner:GetMaxPower(0) > 0 then
                owner:ModifyPower(math.floor(gain * 0.5), 0)
            end
        end
    end })

define("sloth_field", "harm", function(u, s, amt, d, brew)
    F.zone("sloth", u, brew, s, amt, d)
end, ward_flag("diligence"))

-- J36 Blessed Land Tribulation -------------------------------------------------------------------------
-- The brewer's side inside gains a stack every 5 s (3% damage done each, at most 10); every 8 s, a
-- 35% chance that lightning strikes one blessed unit (2+ stacks), scaled to its stacks (non-lethal).

Z.kind("blessedland", { name = "Blessed Land", r = 10,
    start = function(zn)
        zn.d.st = {}
    end,
    tick = function(zn, c, owner, map, t)
        local blessed = {}
        for _, v in ipairs(F.zallies(zn, c, owner)) do
            local k = key(v)
            local st = zn.d.st[k] or { n = 0 }
            zn.d.st[k] = st
            if zn.n % 5 == 0 then
                st.n = math.min(10, st.n + 1)
            end
            if st.n > 0 and F.aura(v, "are_blessed", st.n * 3, 1500) then
                local a = v:GetAura(sid("are_blessed"))
                if a then
                    a:SetStackAmount(st.n)
                end
            end
            if st.n >= 2 then
                table.insert(blessed, { v = v, n = st.n })
            end
        end
        if zn.n % 8 == 0 and #blessed > 0 and math.random() < 0.35 then
            local b = blessed[math.random(#blessed)]
            F.hurt(b.v, C.NATURE, zn.amt * 0.25 * b.n)
            F.zone_tell(zn, c, "A calamity strikes the blessed " .. b.v:GetName() .. ".")
        end
    end })

define("blessed_land_tribulation", "both", function(u, s, amt, d, brew)
    F.zone("blessedland", u, brew, s, amt, d)
end)

-- J37 Meat Grinder -------------------------------------------------------------------------------------

Z.kind("grinder", { name = "Meat Grinder", harm = true, r = 2.5, period = 500,
    -- Unseen: only its owner sees where it lies, as a faint dark ring.
    unseen = true, look = "661111",
    start = function(zn)
        zn.d.armed = now() + 1000
    end,
    tick = function(zn, c, owner, map, t)
        if t < zn.d.armed then
            return
        end
        local v = F.zfoes(zn, c, owner)[1]
        if not v then
            return
        end
        zn.d.armed = t + 20000
        F.hurt(v, C.PHYSICAL, zn.amt * 5, 0.4)
        F.cc(v, "stun", 1000)
        -- The catch, for everyone near: a spray off the victim and a stain where the jaws closed.
        local sfx = RUSTWRATH_SFX
        if sfx then
            sfx.burst("grind:" .. zn.id, v, "aa1111", 0.9, 30)
            sfx.ring("grindstain:" .. zn.id, c, zn.x, zn.y, zn.z, zn.r, "880000", 3, 0)
        end
        tell(v, "Something unseen grinds you between its jaws.")
        tell(owner, "Your meat grinder catches " .. v:GetName() .. " and goes dormant.")
    end })

define("meat_grinder", "harm", function(u, s, amt, d, brew)
    F.zone("grinder", u, brew, s, amt, d)
end)

-- J38 Mosquito Mange -----------------------------------------------------------------------------------

Z.kind("mange", { name = "Mosquito Mange", harm = true, r = 10,
    start = function(zn)
        zn.d.spots = {}
        for _ = 1, 3 do
            local a, d = math.random() * 2 * math.pi, 2 + math.random() * (zn.r - 4)
            table.insert(zn.d.spots, { x = zn.x + d * math.cos(a), y = zn.y + d * math.sin(a) })
        end
    end,
    tick = function(zn, c, owner, map, t)
        local foes = F.zfoes(zn, c, owner)
        for _, sp in ipairs(zn.d.spots) do
            for _, v in ipairs(foes) do
                local k = key(v)
                if (zn.cd[k] or 0) <= t and flat(v:GetX(), v:GetY(), sp.x, sp.y) <= 2 then
                    zn.cd[k] = t + 3000
                    F.cc(v, "root", 1500)
                    F.hurt(v, C.PHYSICAL, zn.amt * 0.5)
                end
            end
            if not sp.shown then
                for _, p in ipairs(c:GetPlayersInRange(zn.r + 15, 0, 1) or {}) do
                    if has_flag(key(p), "bolt") and flat(p:GetX(), p:GetY(), sp.x, sp.y) <= 15 then
                        F.reveal(zn, c, sp)
                        break
                    end
                end
            end
        end
    end })

function F.reveal(zn, c, sp)
    if sp.shown then
        return
    end
    sp.shown = true
    if c then
        F.go(zn, c, "rubble", sp.x, sp.y, zn.z)
    end
end

-- From the cast hook: a ground-aimed spell lands near a spot.
function F.mange_dest(m, inst, x, y)
    for _, zn in ipairs(Z.list) do
        if zn.kind == "mange" and not zn.closed and zn.map == m and zn.inst == inst
            and (zn.x - x) ^ 2 + (zn.y - y) ^ 2 <= (zn.r + 3) ^ 2 then
            for _, sp in ipairs(zn.d.spots) do
                if not sp.shown and flat(sp.x, sp.y, x, y) <= 3 then
                    sp.reveal = true
                    zn.next_ = 0
                end
            end
        end
    end
end

define("mosquito_mange", "harm", function(u, s, amt, d, brew)
    F.zone("mange", u, brew, s, amt, d)
end, ward_flag("bolt"))

-- Revealed by a throw: shown on the zone's next tick (the hook cannot spawn).
do
    local tick = Z.def.mange.tick
    Z.def.mange.tick = function(zn, c, owner, map, t)
        for _, sp in ipairs(zn.d.spots) do
            if sp.reveal and not sp.shown then
                F.reveal(zn, c, sp)
            end
        end
        return tick(zn, c, owner, map, t)
    end
end

-- J39 Comet Path ---------------------------------------------------------------------------------------

Z.kind("comet", { name = "Comet Path", harm = true, r = 8, period = 500, life = 30000,
    tick = function(zn, c, owner, map, t)
        local a = (t - zn.born) / 1000
        local qx, qy = zn.x + 6 * math.cos(a), zn.y + 6 * math.sin(a)
        if zn.n % 2 == 0 then
            F.go(zn, c, "wisp", qx, qy, zn.z + 1, 1)
        end
        for _, v in ipairs(F.zfoes(zn, c, owner, zn.r + 2)) do
            local k = key(v)
            if (zn.cd[k] or 0) <= t and flat(v:GetX(), v:GetY(), qx, qy) <= 3 then
                zn.cd[k] = t + 2000
                F.hurt(v, C.FIRE, zn.amt * 0.8)
            end
        end
    end })

define("comet_path", "harm", function(u, s, amt, d, brew)
    F.zone("comet", u, brew, s, amt, d)
end)

-- J40 Emission -----------------------------------------------------------------------------------------
-- Ten seconds of warning, then foes (and the brewer, without Shelter) outdoors in 20 yd take a big
-- nature hit: the shape is outdoors-only, so a player under a roof is spared. Players: at most 50%
-- of their health; it never kills the brewer.

Z.kind("emission", { name = "Emission", harm = true, r = 20, fixed = 12000,
    start = function(zn, c)
        F.zone_tell(zn, c, "The sky turns red: an emission comes in 10 seconds. Get under a roof!", 10)
    end,
    tick = function(zn, c, owner, map, t)
        local left = math.ceil((zn.born + 10000 - t) / 1000)
        if left == 5 or left == 3 then
            F.zone_tell(zn, c, "Emission in " .. left .. " seconds!", 10)
        end
        if left > 0 or zn.d.done then
            return
        end
        zn.d.done = true
        for _, v in ipairs(F.zfoes(zn, c, owner)) do
            if not has_flag(key(v), "shelter") then
                F.hurt(v, C.NATURE, zn.amt * 6, 0.5, true, "are_emission")
            end
        end
        if c:IsWithinDistInMap(owner, zn.r) and not has_flag(key(owner), "shelter") then
            F.hurt(owner, C.NATURE, zn.amt * 6, 0.5, false, "are_emission")
        end
        F.zone_tell(zn, c, "The emission sweeps the area.", 10)
        zn.until_ = t
    end })

define("emission", "harm", function(u, s, amt, d, brew)
    F.zone("emission", u, brew, s, amt, d)
end, ward_flag("shelter"))

-- J41 Rice Drawing -------------------------------------------------------------------------------------
-- Every 3 s one kind (poison, disease, curse, in turn) is drawn out of each ally inside.

local RICE = { "are_rice_poison", "are_rice_disease", "are_rice_curse" }

Z.kind("rice", { name = "Rice Drawing", r = 8, period = 3000,
    tick = function(zn, c, owner, map, t)
        local k = RICE[(zn.n - 1) % 3 + 1]
        for _, v in ipairs(F.zallies(zn, c, owner)) do
            if E.cast(v, k, 0, 500) then
                v:RemoveAura(sid(k))
            end
        end
    end })

define("rice_drawing", "both", function(u, s, amt, d, brew)
    F.zone("rice", u, brew, s, amt, d)
end)

-- J42 Necromist ----------------------------------------------------------------------------------------
-- Every 3 s, corpses of creatures hostile to the brewer inside rise as copies of themselves (their
-- own faction, so they fight the brewer's side; no loot, no XP, no quest kill credit, no reputation)
-- for 20 s, at most 4 per fog. The corpse stays (lootable). Never bosses, scripted creatures, pets or
-- critters; never in instances.

-- A risen copy must not pay quest credit through its template either: no KillCredit, no quest kill
-- objective and no on-kill reputation (cached per entry). Loot and reputation are also shut off on
-- the copy itself, and the XP hook below returns 0.
function F.risen_ok(entry)
    local v = L.elig[entry]
    if v ~= nil then
        return v
    end
    local ok = WorldDBQuery(string.format("SELECT 1 FROM creature_template WHERE entry = %d AND KillCredit1 = 0 "
        .. "AND KillCredit2 = 0 AND ScriptName = '' AND AIName = ''", entry)) ~= nil
    if ok and WorldDBQuery(string.format("SELECT 1 FROM quest_template WHERE RequiredNpcOrGo1 = %d OR "
        .. "RequiredNpcOrGo2 = %d OR RequiredNpcOrGo3 = %d OR RequiredNpcOrGo4 = %d LIMIT 1", entry, entry, entry,
        entry)) then
        ok = false
    end
    if ok and WorldDBQuery("SELECT 1 FROM creature_onkill_reputation WHERE creature_id = " .. entry .. " LIMIT 1") then
        ok = false
    end
    L.elig[entry] = ok
    return ok
end

Z.kind("necro", { name = "Necromist", harm = true, r = 10, period = 3000, life = 45000, noinst = true,
    start = function(zn, c)
        zn.d.n = 0
        F.zone_tell(zn, c, "A grave fog rolls in.")
    end,
    tick = function(zn, c, owner, map, t)
        if zn.d.n >= 4 then
            return
        end
        for _, v in ipairs(c:GetCreaturesInRange(zn.r, 0, 1, 2) or {}) do
            local k = key(v)
            if zn.d.n < 4 and not L.risen[k] and not L.restful[k] and not is_trigger(v) and not is_boss(v)
                and v:GetOwner() == nil and v:GetCreatureType() ~= 8 and (v:GetScriptName() or "") == ""
                and F.risen_ok(v:GetEntry()) then
                local rest = false
                for _, p in ipairs(v:GetPlayersInRange(8, 0, 1) or {}) do
                    if has_flag(key(p), "restful") then
                        rest = true
                    end
                end
                L.risen[k] = t
                if rest then
                    L.restful[k] = t
                else
                    local m = c:SpawnCreature(v:GetEntry(), v:GetX(), v:GetY(), v:GetZ(), v:GetO(), C.TIMED_DESPAWN, 20000)
                    if m then
                        m:SetLootMode(0)
                        m:SetDisableReputationGain(true)
                        table.insert(zn.spawns, m:GetGUID())
                        L.risen_ids[key(m)] = t
                        zn.d.n = zn.d.n + 1
                        F.zone_tell(zn, c, v:GetName() .. " rises from the fog.")
                    end
                end
            end
        end
    end })

define("necromist", "both", function(u, s, amt, d, brew)
    F.zone("necro", u, brew, s, amt, d)
end, ward_flag("restful"))

-- J43 Machine Hush -------------------------------------------------------------------------------------

Z.kind("hush", { name = "Machine Hush", r = 10,
    tick = function(zn, c, owner, map, t)
        for _, v in ipairs(F.zfoes(zn, c, owner)) do
            if is_creature(v) and v:GetCreatureType() == C.MECHANICAL and not has_flag(key(v), "shielded") then
                local o = v:GetOwner()
                if not (o and has_flag(key(o), "shielded")) then
                    F.cc(v, "stun", 1500)
                end
            end
        end
    end })

define("machine_hush", "both", function(u, s, amt, d, brew)
    F.zone("hush", u, brew, s, amt, d)
end, ward_flag("shielded"))

-- J44 Incense Riddle -----------------------------------------------------------------------------------
-- Players inside are told the three scents; saying one (any chat line inside) is their one guess. The
-- right one gives its gift (the brewer's side only); a wrong one poisons.

local SCENTS = {
    { name = "rose", shape = "are_incense_rose", amount = 20, gift = "healing you receive is stronger" },
    { name = "smoke", shape = "are_incense_smoke", amount = 10, gift = "your blows land harder" },
    { name = "musk", shape = "are_incense_musk", amount = 25, gift = "your step is quicker" },
}

Z.kind("incense", { name = "Incense Riddle", r = 8, period = 2000,
    start = function(zn)
        zn.d.answer, zn.d.told, zn.d.guessed = math.random(#SCENTS), {}, {}
    end,
    tick = function(zn, c, owner, map, t)
        for _, p in ipairs(c:GetPlayersInRange(zn.r, 0, 1) or {}) do
            local k = key(p)
            if not zn.d.told[k] then
                zn.d.told[k] = true
                tell(p, "Three scents hang here: rose, smoke and musk. Say the one you breathe in.")
            end
        end
    end })

function F.incense_chat(p, msg)
    local zn = F.zone_at(p, "incense")
    if not zn then
        return
    end
    local k = key(p)
    if zn.d.guessed[k] then
        return
    end
    local m = msg:lower()
    for i, sc in ipairs(SCENTS) do
        if m:find(sc.name, 1, true) then
            zn.d.guessed[k] = true
            local owner = GetPlayerByGUID(zn.owner)
            local amt = zn.amt
            later(p, 1, function(x)
                if i == zn.d.answer then
                    if owner and F.ally_of(owner, x) then
                        F.aura(x, sc.shape, sc.amount, 30000)
                        tell(x, "The " .. sc.name .. " smoke was the right one: " .. sc.gift .. ".")
                    else
                        tell(x, "The " .. sc.name .. " smoke was the right one, but its gift is not for you.")
                    end
                else
                    F.aura(x, "are_incense_bad", math.max(1, amt * 0.5), 10000)
                    tell(x, "The " .. sc.name .. " smoke chokes you: the wrong scent.")
                end
            end)
            return
        end
    end
end

define("incense_riddle", "both", function(u, s, amt, d, brew)
    F.zone("incense", u, brew, s, amt, d)
end)

-- J45 Fae Feast ----------------------------------------------------------------------------------------
-- A player who starts eating or drinking inside is healed fully and bound: wandering past the edge
-- knocks it back toward the middle. The bond ends with the feast.

Z.kind("feast", { name = "Fae Feast", r = 10,
    start = function(zn, c)
        zn.d.bound = {}
        F.go(zn, c, "greenery", zn.x, zn.y, zn.z)
        F.zone_tell(zn, c, "A fae feast is laid out. Whoever eats here may not leave before it fades.")
    end,
    tick = function(zn, c, owner, map, t)
        for k, g in pairs(zn.d.bound) do
            local v = map:GetWorldObject(g)
            if not v or v:IsDead() then
                zn.d.bound[k] = nil
            else
                local d = flat(v:GetX(), v:GetY(), zn.x, zn.y)
                if d > zn.r + 40 then
                    zn.d.bound[k] = nil -- far gone (a hearth): the feast lets go
                    v:RemoveAura(sid("are_mk_feast"))
                elseif d > zn.r + 1 and (zn.cd[k] or 0) <= t then
                    zn.cd[k] = t + 1500
                    F.toward(v, zn.x, zn.y, 3)
                    tell(v, "The feast is not over: the fae pull you back.")
                end
            end
        end
    end,
    done = function(zn, c, map)
        for _, g in pairs(zn.d.bound or {}) do
            local v = map and map:GetWorldObject(g)
            if v then
                v:RemoveAura(sid("are_mk_feast"))
                tell(v, "The fae feast fades: you are free to go.")
            end
        end
    end })

-- From the aura hook: a food or drink aura on a player inside a feast.
function F.feast_food(p, a)
    local info = GetSpellInfo(a:GetAuraId())
    if not info or not C.FOOD[info:GetSpellSpecific()] then
        return
    end
    local zn = F.zone_at(p, "feast")
    if not zn or zn.d.bound[key(p)] then
        return
    end
    zn.d.bound[key(p)] = p:GetGUID()
    later(p, 1, function(x)
        if x:IsDead() or zn.closed then
            return
        end
        x:SetHealth(x:GetMaxHealth())
        F.aura(x, "are_mk_feast", 0, math.max(1000, zn.until_ - now()))
        tell(x, "Fae food: you are whole again, but the feast holds you until it fades.")
    end)
end

define("fae_feast", "both", function(u, s, amt, d, brew)
    F.zone("feast", u, brew, s, amt, d)
end)

-- J46 Sheathed Ground ----------------------------------------------------------------------------------

Z.kind("sheath", { name = "Sheathed Ground", harm = true, r = 8, life = 30000,
    tick = function(zn, c, owner, map, t)
        for _, v in ipairs(F.with_owner(F.zfoes(zn, c, owner), c, owner, zn.r)) do
            if not is_boss(v) then
                F.aura(v, "are_disarm", 0, 1500)
            end
        end
    end })

define("sheathed_ground", "both", function(u, s, amt, d, brew)
    F.zone("sheath", u, brew, s, amt, d)
end)

-- J47 Grasping Green -----------------------------------------------------------------------------------

define("grasping_green", "harm", function(u, s, amt, d)
    local ms = span(d, 120000)
    local st, kept = begin("green", u, ms, { chance = math.min(0.35, 0.1 + s * 0.025), cd = 0 }, true)
    E.cast(u, "are_mk_green", 0, math.floor(rem(st)))
    if kept then
        return
    end
    run(u, "green", st, 1000, function(x, s2)
        local t = now()
        if F.moved(x, s2, 1000) >= 0.8 and t >= s2.cd and math.random() < s2.chance then
            s2.cd = t + 3000
            F.cc(x, "root", 1000)
        end
    end, function(x)
        x:RemoveAura(sid("are_mk_green"))
    end)
end, function(u, s, amt, d)
    local ms = span(d, 120000)
    local st, kept = begin("green_guard", u, ms, { seen = {} }, true)
    E.cast(u, "are_mk_guard", 0, math.floor(rem(st)))
    if kept then
        return
    end
    run(u, "green_guard", st, 1000, function(x, s2)
        local t = now()
        local foes = {}
        for _, v in ipairs(x:GetCreaturesInRange(3, 0, 1, 1) or {}) do
            if not is_trigger(v) and F.can_hit(x, v) then
                table.insert(foes, v)
            end
        end
        if is_player(x) then
            for _, p in ipairs(x:GetPlayersInRange(3, 1, 1) or {}) do
                if F.pvp_ok(x, p) then
                    table.insert(foes, p)
                end
            end
        end
        local seen = {}
        for _, v in ipairs(foes) do
            local k = key(v)
            local last = s2.seen[k]
            seen[k] = { x = v:GetX(), y = v:GetY() }
            if last and flat(last.x, last.y, v:GetX(), v:GetY()) >= 0.8 and (L.every["gg:" .. k] or 0) + 3000 <= t
                and math.random() < 0.25 then
                L.every["gg:" .. k] = t
                F.cc(v, "root", 1000)
            end
        end
        s2.seen = seen
    end, function(x)
        x:RemoveAura(sid("are_mk_guard"))
    end)
end)

-- Damage dispatcher ---------------------------------------------------------------------------------
-- One handler on the engine's hub. Our own damage (EMIT) only gets its player cap enforced. The rules
-- run only while a zone or state that needs them is live.

local HUB_STATES = { "drenched", "gas", "cursed", "f_bowed" }

function F.hub_live()
    if Z.hub > 0 or (Z.live.gaspatch or 0) > 0 then
        return true
    end
    for _, id in ipairs(HUB_STATES) do
        if any_state(id) then
            return true
        end
    end
    return false
end

-- The school of the hit from a on v: its mark (spell and periodic hooks), else physical.
function F.school(a, v)
    local m = L.mark[key(v)]
    if m and m.a == key(a) and now() - m.t <= 250 then
        return m.mask, true
    end
    return C.PHYSICAL, false
end

local HUB_KINDS = { sanct = true, dome = true, cube = true, blessed = true, fungal = true, weave = true }

function F.on_damage(a, v, amount)
    local ak, vk = key(a), key(v)
    local t = now()
    -- Zones that stop the hit.
    if Z.hub > 0 then
        local here = F.zones_at(v, HUB_KINDS) or {}
        local there = (ak ~= vk) and F.zones_at(a, { sanct = true }) or nil
        if there and not is_boss(a) then
            for _, zn in ipairs(there) do
                zn.d.out[ak] = a:GetGUID()
                zn.r = math.max(2, zn.r - 1.5)
                return 0
            end
        end
        for _, zn in ipairs(here) do
            if zn.kind == "sanct" and ak ~= vk and not is_boss(a) then
                return 0
            end
        end
        for _, zn in ipairs(here) do
            if zn.kind == "dome" or zn.kind == "cube" then
                local owner = GetPlayerByGUID(zn.owner)
                local outside = flat(a:GetX(), a:GetY(), zn.x, zn.y) > zn.r
                if owner and outside and F.ally_of(owner, v) and ak ~= vk then
                    if zn.kind == "dome" then
                        return 0
                    elseif a:GetDistance(v) >= 6 then
                        if (zn.d.cube_t or 0) + 1500 <= t then
                            zn.d.cube_t = t
                            table.insert(zn.d.queue, { x = v:GetX(), y = v:GetY(), z = v:GetZ() })
                        end
                        return 0
                    end
                end
            end
        end
        local mask, spell = F.school(a, v)
        for _, zn in ipairs(here) do
            if zn.kind == "blessed" and has_bit(mask, C.FIRE) then
                local owner = GetPlayerByGUID(zn.owner)
                if owner and F.ally_of(owner, v) then
                    later(v, 1, function(x)
                        F.heal(x, amount)
                    end)
                    return 0
                end
            elseif zn.kind == "fungal" and has_bit(mask, zn.d.from) and not has_flag(ak, "humours") then
                local ag, to = a:GetGUID(), zn.d.to
                later(v, 1, function(x)
                    F.redeal(x, ag, amount, to)
                end)
                return 0
            elseif zn.kind == "weave" and spell and mask ~= C.PHYSICAL and not has_flag(ak, "steady") then
                local pick = {}
                for _, b in ipairs(C.MAGIC) do
                    if not has_bit(mask, b) then
                        table.insert(pick, b)
                    end
                end
                local ag, to = a:GetGUID(), pick[math.random(#pick)]
                later(v, 1, function(x)
                    F.redeal(x, ag, amount, to)
                end)
                return 0
            end
        end
    end
    local out = amount
    local mask = F.school(a, v)
    -- Bowed Head: crouched, the hit is halved.
    if has_flag(vk, "bowed") and F.crouched(v) then
        out = math.floor(out * 0.5)
    end
    -- Drenched: lightning chains, frost freezes.
    if active("drenched", vk) then
        if has_bit(mask, C.NATURE) and ak ~= vk and F.every("chain:" .. vk, 1000) then
            local ag, half = a:GetGUID(), math.floor(out * 0.5)
            later(v, 1, function(x)
                F.chain(x, ag, half)
            end)
        elseif has_bit(mask, C.FROST) then
            later(v, 1, function(x)
                if active("drenched", key(x)) then
                    F.dry(x)
                    F.cc(x, "freeze", 2500)
                    tell(x, "The frost freezes you solid in your soaked clothes.")
                end
            end)
        end
    end
    -- Swamp-Gas Blood: the wound leaks a patch.
    local gas = active("gas", vk)
    if gas and ak ~= vk and t >= (gas.cd or 0) then
        gas.cd = t + 3000
        local px, py, pz = v:GetX(), v:GetY(), v:GetZ()
        later(v, 1, function(x)
            F.gas_patch(x, gas, px, py, pz)
        end)
    end
    if has_bit(mask, C.FIRE) and (Z.live.gaspatch or 0) > 0 then
        F.gas_fire(v:GetMapId(), v:GetInstanceId(), v:GetX(), v:GetY(), 4)
    end
    -- Cursed Flame: holy ends it.
    if has_bit(mask, C.HOLY) and active("cursed", vk) then
        later(v, 1, F.cleanse_curse)
    end
    if out ~= amount then
        return out
    end
end

E.on_damage(function(a, v, amount)
    if not a or not v or not amount then
        return
    end
    if EMIT > 0 then
        -- Our labelled damage never lands above its cap, nor kills a player it must not.
        local cap = EMIT_CAP
        if cap and amount > 0 and is_player(v) then
            local most = cap.amount
            if not cap.lethal then
                most = math.min(most, v:GetHealth() - 1)
            end
            if amount > most then
                return math.max(0, most)
            end
        end
        return
    end
    if amount <= 0 or not F.hub_live() then
        return
    end
    local ok, r = pcall(F.on_damage, a, v, amount)
    if not ok then
        log("damage: " .. tostring(r))
        return
    end
    return r
end)

-- Hooks ---------------------------------------------------------------------------------------------

-- School marks: spell and periodic damage carry their spell (attacker-keyed hooks). Observe only.
local function mark_school(_, a, v, _, info)
    if not a or not v or not info or EMIT > 0 or not F.hub_live() then
        return
    end
    local ok, err = pcall(function()
        L.mark[key(v)] = { a = key(a), mask = info:GetSchoolMask(), t = now() }
    end)
    if not ok then
        log("school mark: " .. tostring(err))
    end
end
RegisterPlayerEvent(68, mark_school) -- PLAYER_EVENT_ON_MODIFY_PERIODIC_DAMAGE_AURAS_TICK
RegisterPlayerEvent(70, mark_school) -- PLAYER_EVENT_ON_MODIFY_SPELL_DAMAGE_TAKEN
RegisterAllCreatureEvent(9, mark_school) -- ALL_CREATURE_EVENT_ON_MODIFY_PERIODIC_DAMAGE_AURAS_TICK
RegisterAllCreatureEvent(11, mark_school) -- ALL_CREATURE_EVENT_ON_MODIFY_SPELL_DAMAGE_TAKEN

-- Holy healing ends Cursed Flame. Observe only.
local function on_heal_spell(_, h, r, _, info)
    if not r or not info or not any_state("cursed") then
        return
    end
    local ok, err = pcall(function()
        if active("cursed", key(r)) and has_bit(info:GetSchoolMask(), C.HOLY) then
            later(r, 1, F.cleanse_curse)
        end
    end)
    if not ok then
        log("heal: " .. tostring(err))
    end
end
RegisterPlayerEvent(71, on_heal_spell) -- PLAYER_EVENT_ON_MODIFY_HEAL_RECEIVED
RegisterAllCreatureEvent(12, on_heal_spell) -- ALL_CREATURE_EVENT_ON_MODIFY_HEAL_RECEIVED

-- A player's cast (hook 5): Thin Reality counts abilities; a holy spell at a cursed unit cleanses it;
-- a ground-aimed spell reveals mange spots, and a fire one blows swamp gas. Observe only.
function F.on_cast(p, spell)
    local id = spell:GetEntry()
    if id >= C.ALCH_LOW and id <= C.ALCH_HIGH then
        -- Our throws still aim: a flask landing on a mange spot reveals it.
        if (Z.live.mange or 0) > 0 then
            local x, y = F.dest(spell)
            if x then
                F.mange_dest(p:GetMapId(), p:GetInstanceId(), x, y)
            end
        end
        return
    end
    local info = GetSpellInfo(id)
    local mask = info and info:GetSchoolMask() or C.PHYSICAL
    if (Z.live.thin or 0) > 0 and p:HasSpell(id) then
        F.thin_cast(p)
    end
    if any_state("cursed") and has_bit(mask, C.HOLY) then
        local target = spell:GetTarget()
        if target and (target:GetTypeId() == 3 or target:GetTypeId() == 4) and active("cursed", key(target)) then
            later(target, 1, F.cleanse_curse)
        end
    end
    if (Z.live.mange or 0) > 0 or (Z.live.gaspatch or 0) > 0 then
        local x, y = F.dest(spell)
        if x then
            if (Z.live.mange or 0) > 0 then
                F.mange_dest(p:GetMapId(), p:GetInstanceId(), x, y)
            end
            if has_bit(mask, C.FIRE) and (Z.live.gaspatch or 0) > 0 then
                F.gas_fire(p:GetMapId(), p:GetInstanceId(), x, y, 4)
            end
        end
    end
end

RegisterPlayerEvent(5, function(_, player, spell)
    if not player or not spell then
        return
    end
    if (Z.live.thin or 0) == 0 and (Z.live.mange or 0) == 0 and (Z.live.gaspatch or 0) == 0
        and not any_state("cursed") then
        return
    end
    local ok, err = pcall(F.on_cast, player, spell)
    if not ok then
        log("cast: " .. tostring(err))
    end
end)

-- Chat (18): an Incense Riddle guess. Never blocks or changes the line (returns nothing).
RegisterPlayerEvent(18, function(_, player, msg)
    if (Z.live.incense or 0) == 0 or not player or type(msg) ~= "string" then
        return
    end
    local ok, err = pcall(F.incense_chat, player, msg)
    if not ok then
        log("chat: " .. tostring(err))
    end
end)

-- PLAYER_EVENT_ON_GIVE_XP (12): a Necromist copy gives no experience (its template gives no loot,
-- credit or reputation either). Always returns the amount for anything else.
RegisterPlayerEvent(12, function(_, _, amount, victim)
    if not victim or next(L.risen_ids) == nil then
        return amount
    end
    local ok, risen = pcall(function()
        return L.risen_ids[key(victim)] ~= nil
    end)
    if ok and risen then
        return 0
    end
    return amount
end)

-- Aura apply (64): food and drink near a Court of Rot or in a Fae Feast. Observe only.
RegisterPlayerEvent(64, function(_, player, a)
    if not player or not a or ((Z.live.court or 0) == 0 and (Z.live.feast or 0) == 0) then
        return
    end
    local ok, err = pcall(function()
        if (Z.live.court or 0) > 0 then
            F.spoil(player, a)
        end
        if (Z.live.feast or 0) > 0 then
            F.feast_food(player, a)
        end
    end)
    if not ok then
        log("aura: " .. tostring(err))
    end
end)

-- Weather (server 25): which zones are wet with rain.
RegisterServerEvent(25, function(_, zone, state)
    if type(zone) == "number" then
        L.rain[zone] = C.RAIN[state] or nil
    end
end)

-- This block's auras off a player (login, logout, script load): they are only ever ours.
function F.strip(p)
    for id = C.BASE, C.LAST do
        if p:HasAura(id) then
            p:RemoveAura(id)
        end
    end
end

-- Closes every zone of an owner (logout).
function F.close_owned(p)
    local pk = key(p)
    local map = p:GetMap()
    for _, zn in ipairs(Z.list) do
        if zn.ok == pk and not zn.closed then
            Z.close(zn, nil, zn.map == p:GetMapId() and zn.inst == p:GetInstanceId() and map or nil)
        end
    end
end

RegisterPlayerEvent(3, function(_, player) -- PLAYER_EVENT_ON_LOGIN
    local ok, err = pcall(F.strip, player)
    if not ok then
        log("login: " .. tostring(err))
    end
end)

RegisterPlayerEvent(4, function(_, player) -- PLAYER_EVENT_ON_LOGOUT
    local ok, err = pcall(function()
        local k = key(player)
        F.close_owned(player)
        L.held[k] = nil
        for _, id in ipairs({ "drenched", "gas", "cursed", "slime", "green", "green_guard", "bloom" }) do
            finish(id, k)
        end
        F.strip(player)
    end)
    if not ok then
        log("logout: " .. tostring(err))
    end
end)

-- ALE_EVENT_ON_LUA_STATE_CLOSE (16): a reload or shutdown drops these tables. Close every zone first:
-- anchors, decorations and the risen despawn, held brews are let go.
RegisterServerEvent(16, function()
    for _, zn in ipairs(Z.list) do
        local ok, err = pcall(Z.close, zn)
        if not ok then
            log("state close: " .. tostring(err))
        end
    end
    Z.list = {}
end)

-- The shared zone timer.
CreateLuaEvent(function()
    local ok, err = pcall(Z.tick)
    if not ok then
        log("zone tick: " .. tostring(err))
    end
end, 500, 0)

-- Janitor: drop expired state and old ledger entries every minute (Lua tables only).
CreateLuaEvent(function()
    local t = now()
    local old = t - 60000
    for _, tbl in pairs(S) do
        for k, st in pairs(tbl) do
            if st.closed or st.until_ < old then
                tbl[k] = nil
            end
        end
    end
    for k, g in pairs(GEN) do
        if g.until_ < t then
            GEN[k] = nil
        end
    end
    for k, m in pairs(L.mark) do
        if t - m.t > 5000 then
            L.mark[k] = nil
        end
    end
    for k, at in pairs(L.every) do
        if t - at > 60000 then
            L.every[k] = nil
        end
    end
    for _, ledger in ipairs({ L.risen, L.restful, L.risen_ids }) do
        for k, at in pairs(ledger) do
            if t - at > 600000 then
                ledger[k] = nil
            end
        end
    end
    local live = {}
    for _, zn in ipairs(Z.list) do
        live[zn.id] = not zn.closed
    end
    for k, list in pairs(L.held) do
        for i = #list, 1, -1 do
            if not live[list[i].zone] then
                table.remove(list, i)
            end
        end
        if #list == 0 then
            L.held[k] = nil
        end
    end
    for k, list in pairs(L.platforms) do
        for i = #list, 1, -1 do
            if list[i].until_ < t then
                table.remove(list, i)
            end
        end
        if #list == 0 then
            L.platforms[k] = nil
        end
    end
end, 60000, 0)

-- Players online when the script loads (a reload): nothing of ours is running for them any more.
for _, p in ipairs(GetPlayersInWorld() or {}) do
    local ok, err = pcall(F.strip, p)
    if not ok then
        log("load sweep: " .. tostring(err))
    end
end

log(string.format("wave 6a (area and surface): %d effects, %d zone kinds", #ROWS, (function()
    local n = 0
    for _ in pairs(Z.def) do
        n = n + 1
    end
    return n
end)()))
