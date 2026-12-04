--[[
RustWrath alchemy, wave 2a: catalog section A, "Damage, decay and wounds". ALE (Eluna) Lua 5.2, live:
no core rebuild, no restart.

Design: docs/architecture/alchemy-essence-mixing.md. Effect list and verdicts:
.scratch/project-b/research/alchemy-effect-catalog.md and feasibility-A-E.md, section A. Every GO
and SIMPLIFY row is here; A7 (Kamaitachi Wind, GO+C) waits for wave 9.

How it plugs in (the engine's Extension API, end of rustwrath_alchemy_effects.lua):
- One data row per effect is appended to RUSTWRATH_ALCHEMY_DATA.effects; the engine's setup event
  (after every script loaded) rolls their recipes once and keeps them.
- E.define(id, apply, ward) gives each effect its behaviour: (unit, strength, amount, ms, brew).
- Spell shapes are this file's fixed ids 858200-858288 (block 858200-858299). Never reuse or
  renumber an id; append new shapes at the end of the block.
- Every damage and heal rewrite goes through E.on_damage / E.on_heal (one dispatcher each, below).
  Other hooks are registered once at load: spell cast (5), chat (18), aura apply/remove (64/67,
  creatures 5/8), periodic ticks (68/9) and melee swings (69/10).

Rules kept throughout: state lives in tables keyed by GUID string with an end time and is swept by
a janitor; hook objects are never kept (GUIDs are, refetched on the unit's own map); every side
effect of a hook (damage, heals, auras, spawns) runs from a timer, not inside the hook; damage this
file emits is labelled (CastCustomSpell on a school nuke shape) or, for banked damage that was
already mitigated once, raw (Unit:DealDamage with no school); our own emits do not re-enter our
handlers (EMIT guard).

Brewer: the brew does not carry who made it. F.brewer finds it: a drunk or rubbed brew is the
unit's own; a thrown one is the player whose throw spell (858100-858102) landed at the brew's
source point in the last minute; otherwise the player nearest the source.
]]

local E = RUSTWRATH_ALCHEMY_EFFECTS
local DATA = RUSTWRATH_ALCHEMY_DATA

local function log(text)
    PrintInfo("[alchemy w2 wounds] " .. tostring(text))
end

if type(E) ~= "table" or type(E.define) ~= "function" or type(E.shape) ~= "function"
    or type(E.on_damage) ~= "function" or type(E.on_heal) ~= "function" then
    log("effect engine (rustwrath_alchemy_effects.lua) with the Extension API is not loaded: wave 2a skipped")
    return
end
if type(DATA) ~= "table" or type(DATA.effects) ~= "table" then
    log("RUSTWRATH_ALCHEMY_DATA.effects (rustwrath_alchemy_data.lua) is missing: wave 2a skipped")
    return
end

-- Constants ---------------------------------------------------------------------------------------

local C = {
    BASE = 858200,
    FIRE = 4, NATURE = 8, SHADOW = 32, PHYSICAL = 1, FROST = 16, ARCANE = 64, ALL = 127,
    TRIGGER = 12999, -- World Invisible Trigger: centres, mines, molds, spore patches
    TIMED_DESPAWN = 3,
    -- spell_dbc Attributes: SPELL_ATTR0_AURA_IS_DEBUFF (0x04000000) | SPELL_ATTR0_NO_AURA_CANCEL
    -- (0x80000000). The shells compute positivity from base points 0, so a harmful aura with a
    -- negative custom amount would show as a buff the victim can right-click away.
    DEBUFF = "(`Attributes` | 67108864 | 2147483648)",
    NOCANCEL = "(`Attributes` | 2147483648)",
    STAND_SIT = 1,
    EMOTE_STATE_DEAD = 65,
    MANA = 0,
    POISON_MASK = 16, -- 1 << DISPEL_POISON
    BLEED_MASK = 32768, -- 1 << MECHANIC_BLEED
}

-- Small helpers -----------------------------------------------------------------------------------

local function now()
    return GetCurrTime()
end

local function key(u)
    return tostring(u:GetGUID())
end

local function pct(s, per, cap)
    return E.pct(s, per, cap)
end

-- A state's window: the base's duration, at least 2 s, at most `cap` (default 10 min).
local function span(d, cap)
    return math.max(2000, math.min(d or 30000, cap or 600000))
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

-- Runs fn(unit) `n` times, every `ms`.
local function trickle(u, n, ms, fn)
    u:RegisterEvent(function(_, _, _, x)
        local ok, err = pcall(fn, x)
        if not ok then
            log("trickle: " .. tostring(err))
        end
    end, math.max(1, math.floor(ms)), n)
end

-- A repeating poll per unit and tag. A new poll with the same tag replaces the old one. fn(unit, n)
-- returning false stops it; `done(unit)` runs when it stops (by false, error or running out).
-- Generations come from one counter that is never reset: a timer left from an ended poll can never
-- match a later one.
local GEN, GEN_SEQ = {}, 0
local function every(u, tag, ms, total, fn, done)
    local k = key(u) .. ":" .. tag
    GEN_SEQ = GEN_SEQ + 1
    local gen = GEN_SEQ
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

-- Movement poll: step(unit, flat yards moved, height change) every `ms`. Teleports, map changes
-- and summons (a jump far beyond running speed) are skipped.
local function motion(u, tag, ms, total, step, done)
    local lx, ly, lz, lm = u:GetX(), u:GetY(), u:GetZ(), u:GetMapId()
    every(u, tag, ms, total, function(x, n)
        local cx, cy, cz, cm = x:GetX(), x:GetY(), x:GetZ(), x:GetMapId()
        local flat = math.sqrt((cx - lx) ^ 2 + (cy - ly) ^ 2)
        local dz = cz - lz
        local jump = cm ~= lm or flat > ms * 0.04 + 10 or math.abs(dz) > ms * 0.06 + 15
        lx, ly, lz, lm = cx, cy, cz, cm
        if jump then
            return
        end
        return step(x, flat, dz, n)
    end, done)
end

-- Every living player and creature within `r` of `c`, without `c` and without triggers.
local function units_near(c, r)
    local out, me = {}, key(c)
    for _, p in ipairs(c:GetPlayersInRange(r) or {}) do
        if key(p) ~= me then
            table.insert(out, p)
        end
    end
    for _, m in ipairs(c:GetCreaturesInRange(r) or {}) do
        if key(m) ~= me and m:GetEntry() ~= C.TRIGGER and not m:IsTrigger() then
            table.insert(out, m)
        end
    end
    return out
end

-- Every living player and creature hostile to `c` (by its faction) within `r`, without triggers.
local function hostiles_near(c, r)
    local out = {}
    for _, p in ipairs(c:GetPlayersInRange(r, 1) or {}) do
        table.insert(out, p)
    end
    for _, m in ipairs(c:GetCreaturesInRange(r, 0, 1) or {}) do
        if m:GetEntry() ~= C.TRIGGER and not m:IsTrigger() then
            table.insert(out, m)
        end
    end
    return out
end

local function emote(u, text)
    if u and not u:IsDead() then
        u:SendUnitEmote(text)
    end
end

local function tell(p, text)
    if p and p:GetTypeId() == 4 then
        p:SendBroadcastMessage("|cffb07cff[Alchemy]|r " .. text)
    end
end

local function tell_near(c, r, text)
    for _, p in ipairs(c:GetPlayersInRange(r) or {}) do
        tell(p, text)
    end
end

local function is_boss(u)
    return u:GetTypeId() == 3 and (u:IsWorldBoss() or u:IsDungeonBoss())
end

-- Emitting damage and heals ------------------------------------------------------------------------

-- While > 0, damage and heals are our own: the dispatchers skip their handlers (the lethal check
-- still runs, so a kill by our damage still sets off on-death effects).
local EMIT = 0
-- Units our own emit must not kill (FLOOR[key] = true while a "never lethal" nuke lands): the
-- dispatcher clamps that damage to health - 1, since a self-cast nuke can still crit or meet a
-- damage-taken aura.
local FLOOR = {}

local function emitting(fn, ...)
    EMIT = EMIT + 1
    local ok, err = pcall(fn, ...)
    EMIT = EMIT - 1
    if not ok then
        log("emit: " .. tostring(err))
    end
end

-- Labelled damage: the unit casts the school's nuke shape on itself (fire, nature, shadow,
-- physical, storm).
local function nuke(u, school, amount, nonlethal)
    amount = math.floor((amount or 0) + 0.5)
    if not u or u:IsDead() or amount < 1 then
        return
    end
    if nonlethal then
        local k = key(u)
        FLOOR[k] = true
        emitting(E.cast, u, "wnd_nuke_" .. school, amount)
        FLOOR[k] = nil
        return
    end
    emitting(E.cast, u, "wnd_nuke_" .. school, amount)
end

local function heal(u, amount)
    amount = math.floor((amount or 0) + 0.5)
    if not u or u:IsDead() or amount < 1 then
        return
    end
    emitting(E.cast, u, "heal", amount)
end

-- Raw damage (no school: skips armor, resistances and absorbs) for damage that was already
-- mitigated when it was banked. Dealt by the unit that caused it when it is still around (credit
-- and threat), else by the unit itself.
local function pay(u, amount, from_guid)
    amount = math.floor((amount or 0) + 0.5)
    if not u or u:IsDead() or amount < 1 then
        return
    end
    local from = from_guid and fetch(u, from_guid)
    if not from or from:IsDead() then
        from = u
    end
    -- Two players of the same side only hurt each other in a duel (or a free-for-all area): banked
    -- duel damage must not come back as a raw kill by a friend once the duel is over. It lands as
    -- the unit's own damage and stops at 1 health, as a duel would.
    if from:GetTypeId() == 4 and u:GetTypeId() == 4 and key(from) ~= key(u) and from:IsAlliance() == u:IsAlliance() then
        from = u
        amount = math.min(amount, u:GetHealth() - 1)
        if amount < 1 then
            return
        end
    end
    emitting(function()
        from:DealDamage(u, amount, false)
    end)
end

-- Markers -----------------------------------------------------------------------------------------

local function mark(u, k, ms, stacks)
    E.cast(u, k, 0, ms)
    if stacks then
        local id = E.SHAPE_ID[k]
        local a = id and u:GetAura(id)
        if a then
            a:SetStackAmount(math.max(1, math.min(255, math.floor(stacks))))
        end
    end
end

local function stack(u, k, n)
    local id = E.SHAPE_ID[k]
    local a = id and u:GetAura(id)
    if a and n >= 1 then
        a:SetStackAmount(math.max(1, math.min(255, math.floor(n))))
    end
end

local function unmark(u, k)
    local id = E.SHAPE_ID[k]
    if id and u then
        u:RemoveAura(id)
    end
end

-- Shapes (fixed ids 858200 + n) ------------------------------------------------------------------

local function shape(n, k, from, aura, misc, school, name, icon, set)
    E.shape({ id = C.BASE + n, key = k, from = from, aura = aura, misc = misc, school = school, set = set,
        display = name and { name, icon } or nil })
end

local function marker(n, k, name, icon, harmful, extra)
    local set = { Attributes = harmful and C.DEBUFF or C.NOCANCEL, EffectAuraPeriod_1 = "0" }
    for col, v in pairs(extra or {}) do
        set[col] = v
    end
    shape(n, k, E.CLONE.self_aura, 4, 0, nil, name, icon, set)
end

local function dot(n, k, school, name, icon, extra)
    shape(n, k, E.CLONE.dot, 3, nil, school, name, icon, extra)
end

local function aura(n, k, aura_type, misc, name, icon, harmful, extra)
    local set = { Attributes = harmful and C.DEBUFF or C.NOCANCEL }
    for col, v in pairs(extra or {}) do
        set[col] = v
    end
    shape(n, k, E.CLONE.self_aura, aura_type, misc, nil, name, icon, set)
end

local NUKE = E.CLONE.nuke
shape(0, "wnd_nuke_fire", NUKE, nil, nil, C.FIRE, "Alchemical Fire", "Spell_Fire_Fireball02")
shape(1, "wnd_nuke_nature", NUKE, nil, nil, C.NATURE, "Alchemical Blight", "Spell_Nature_CorrosiveBreath")
shape(2, "wnd_nuke_shadow", NUKE, nil, nil, C.SHADOW, "Alchemical Shadow", "Spell_Shadow_ShadowBolt")
shape(3, "wnd_nuke_physical", NUKE, nil, nil, C.PHYSICAL, "Alchemical Wound", "Ability_Gouge")
shape(4, "wnd_nuke_storm", NUKE, nil, nil, C.NATURE, "Alchemical Lightning", "Spell_Nature_Lightning")
marker(5, "wnd_mk_fizzing", "Fizzing Blood", "Spell_Shadow_LifeDrain", true)
marker(6, "wnd_mk_tether", "Avern Tether", "Spell_Shadow_SoulLeech", true)
marker(7, "wnd_mk_shadow", "Double Shadow", "Spell_Shadow_GatherShadows", true)
marker(8, "wnd_mk_seed", "Sepulchre Seed", "INV_Misc_Herb_07", true)
marker(9, "wnd_mk_ghul", "Ghul's Second Blow", "Spell_Shadow_DeathScream", true)
marker(10, "wnd_mk_mandrake", "Mandrake Shriek", "Spell_Shadow_PsychicScream", true)
marker(11, "wnd_mk_doom", "Doom Mark", "Spell_Shadow_CurseOfMannoroth", true)
aura(12, "wnd_jaghut", 12, 0, "Jaghut Ice", "Spell_Frost_Glacier", true)
marker(13, "wnd_mk_debt", "Compound Interest", "INV_Misc_Coin_02", true)
marker(14, "wnd_mk_agony", "Deferred Agony", "INV_Misc_PocketWatch_01", false)
marker(15, "wnd_mk_itch", "Dismal Itch", "Spell_Nature_NullifyDisease", true)
-- Calm Skin: REDUCE_PUSHBACK (149, amount 100 = none) and, in effect 2, MECHANIC_IMMUNITY to
-- MECHANIC_INTERRUPT (26).
aura(16, "wnd_calm_skin", 149, 0, "Calm Skin", "Spell_Holy_Restoration", false, {
    Effect_2 = "6", EffectAura_2 = "77", EffectMiscValue_2 = "26", ImplicitTargetA_2 = "1",
    ImplicitTargetB_2 = "0", EffectBasePoints_2 = "0", EffectDieSides_2 = "0", EffectAuraPeriod_2 = "0",
    EffectRadiusIndex_2 = "0", EffectTriggerSpell_2 = "0" })
marker(17, "wnd_mk_story", "Unfinished Story", "INV_Misc_Note_01", true)
aura(18, "wnd_butterflies", 79, C.ALL, "Pinned Butterflies", "Spell_Nature_FaerieFire", false)
marker(19, "wnd_mk_tithe", "Rot Tithe", "Spell_Shadow_AbominationExplosion", true)
marker(20, "wnd_mk_lodger", "Lodger Within", "Spell_Shadow_UnholyFrenzy", true)
marker(21, "wnd_mk_frogs", "Frog Rain", "Spell_Shaman_Hex", true)
dot(22, "wnd_frog_sick", C.NATURE, "Frog Sickness", "Ability_Creature_Disease_02", { DispelType = "3" })
marker(23, "wnd_mk_vermin", "Vengeful Vermin", "INV_Misc_MonsterClaw_04", false)
marker(24, "wnd_mk_galvanic", "Galvanic Blood", "Spell_Nature_LightningShield", true)
marker(25, "wnd_mk_sweat", "Volatile Sweat", "Spell_Fire_SelfDestruct", false)
marker(26, "wnd_mk_downhill", "Downhill Rot", "Spell_Nature_CorrosiveBreath", true)
marker(27, "wnd_mk_ascent", "Curse of Ascent", "Spell_Shadow_CurseOfTounges", true)
aura(28, "wnd_slow", 33, 0, "Faltering", "Spell_Nature_Slow", true)
dot(29, "wnd_bleed", C.PHYSICAL, "Bleeding", "Ability_Rogue_Rupture", { Mechanic = "15" })
-- The bomb is a magic debuff: a cleanse removes it, and the countdown then finds it gone.
marker(30, "wnd_bomb", "Countdown Bomb", "INV_Misc_Bomb_04", true, { DispelType = "1" })
marker(31, "wnd_kind_clock", "Kind Clock", "INV_Misc_PocketWatch_02", false)
marker(32, "wnd_mk_nail", "Third Nail", "Ability_Warrior_Rampage", false)
aura(33, "wnd_nail_cost", 133, 0, "Nail's Price", "Spell_Shadow_LifeDrain", true)
aura(34, "wnd_guilt_power", 79, C.ALL, "Guilt Edge", "Spell_Shadow_UnholyFrenzy", false)
aura(35, "wnd_guilt_fragile", 87, C.ALL, "Guiltless", "Ability_Warrior_Sunder", true)
marker(36, "wnd_mk_imagined", "Imagined Cut", "Ability_Backstab", false)
aura(37, "wnd_imagined_cut", 123, C.PHYSICAL, "Clean Cut", "Ability_Warrior_Riposte", false)
marker(38, "wnd_mk_dose", "Lethal Dose", "Spell_Nature_NullifyPoison", true)
marker(39, "wnd_mk_touch", "Volatile Touch", "Spell_Fire_Incinerate", false)
marker(40, "wnd_mk_primed", "Primed", "Spell_Fire_FlameShock", true)
marker(41, "wnd_mk_mushroom", "Mushroom Bloom", "INV_Mushroom_02", true)
marker(42, "wnd_mk_nomend", "No Mending", "Spell_Shadow_DeathPact", false)
marker(43, "wnd_mk_bane", "Mundane Bane", "INV_Stone_04", true)
aura(44, "wnd_snow_immune", 39, C.FROST, "Inner Snow", "Spell_Frost_FrostArmor02", false)
aura(45, "wnd_snow_fire", 87, C.FIRE, "Inner Snow: Thawing", "Spell_Fire_SoulBurn", true)
aura(46, "wnd_rot_maxhp", 133, 0, "Rot Touch", "Spell_Shadow_AbominationExplosion", true)
aura(47, "wnd_rot_heal", 118, 0, "Rotting Flesh", "Ability_Creature_Disease_03", true)
marker(48, "wnd_mk_heresy", "Heresy Wound", "Spell_Shadow_Possession", true)
marker(49, "wnd_flaw_front", "Flaw: Front", "Ability_Hunter_SniperShot", true)
marker(50, "wnd_flaw_back", "Flaw: Back", "Ability_Hunter_SniperShot", true)
marker(51, "wnd_flaw_left", "Flaw: Left Side", "Ability_Hunter_SniperShot", true)
marker(52, "wnd_flaw_right", "Flaw: Right Side", "Ability_Hunter_SniperShot", true)
aura(53, "wnd_moon_blades", 79, C.ALL, "Blood Moon Blades", "Spell_Shadow_Twilight", false)
dot(54, "wnd_clinging_fire", C.FIRE, "Clinging Fire", "Spell_Fire_FlameTounge",
    { DispelType = "0", Attributes = C.DEBUFF })
marker(55, "wnd_mk_bloom", "Corpse Bloom", "Spell_Shadow_CorpseExplode", false)
marker(56, "wnd_mk_fever", "Fever Tally", "Spell_Shadow_CallofBone", true)
marker(57, "wnd_mk_afflict", "Building Affliction", "Spell_Frost_Frost", true)
aura(58, "wnd_frostbite", 87, C.ALL, "Frostbite", "Spell_Frost_FrostShock", true)
marker(59, "wnd_mk_blight", "Deathblight", "Spell_Shadow_RaiseDead", true, { DispelType = "1" })
aura(60, "wnd_beast_power", 79, C.ALL, "Beasthood", "Ability_Racial_BloodRage", false)
aura(61, "wnd_beast_frailty", 87, C.ALL, "Beasthood: Recklessness", "Ability_Druid_DemoralizingRoar", true)
dot(62, "wnd_metalburn", C.FIRE, "Metalburn", "Spell_Fire_SoulBurn")
aura(63, "wnd_plated", 22, C.PHYSICAL, "Plated Ward", "Spell_Holy_DevotionAura", false)
marker(64, "wnd_mk_family", "Whole Family", "Ability_Hunter_BeastCall", true)
marker(65, "wnd_mk_fixed", "Fixed Wound", "Ability_Warrior_Riposte", true)
marker(66, "wnd_mk_intangible", "Intangible", "Spell_Magic_LesserInvisibilty", false)
marker(67, "wnd_mk_quarters", "Close Quarters", "Ability_Warrior_Charge", false)
marker(68, "wnd_mk_longsight", "Long Sight", "Spell_Holy_MindVision", false)
marker(69, "wnd_mk_shove", "Storm Shove", "Spell_Nature_Cyclone", false)
for i = 0, 4 do
    aura(70 + i, "wnd_bribe_" .. i, 29, i, "Bribed Will", "Spell_Shadow_Charm", true)
end
aura(75, "wnd_bribe_slack", 192, 0, "Slackened", "Spell_Nature_Sleep", true)
marker(76, "wnd_mk_rider", "Back Rider", "Ability_Rogue_Ambush", true)
aura(77, "wnd_watched_back", 288, 0, "Watched Back", "Spell_Holy_SealOfProtection", false)
dot(78, "wnd_rainbow_poison", C.NATURE, "Rainbow Poison: Green", "Spell_Nature_NullifyPoison", { DispelType = "4" })
dot(79, "wnd_rainbow_disease", C.NATURE, "Rainbow Poison: Yellow", "Ability_Creature_Disease_02", { DispelType = "3" })
dot(80, "wnd_rainbow_curse", C.SHADOW, "Rainbow Poison: Violet", "Spell_Shadow_CurseOfTounges", { DispelType = "2" })
dot(81, "wnd_rainbow_magic", C.ARCANE, "Rainbow Poison: Blue", "Spell_Nature_AbolishMagic", { DispelType = "1" })
marker(82, "wnd_mk_ward", "Alchemical Ward", "Spell_Holy_Restoration", false)
aura(83, "wnd_bulwark", 69, C.ALL, "Shadow Bulwark", "Spell_Shadow_AntiShadow", false)
for i = 0, 4 do
    aura(84 + i, "wnd_bribe_gain_" .. i, 29, i, "Bribed Will", "Spell_Shadow_Charm", false)
end
-- Next free: 858289.

-- Data rows ---------------------------------------------------------------------------------------
-- id (stable forever, at most 16 characters: rw_alch2_effect.effect), anchor (the recipe idea's
-- main essence; Blood -> life, Fate -> chaos, Space -> motion, Void -> shadow, Sound -> mind).

local ROWS = {
    { id = "fizzing_blood", anchor = "storm", name = "Fizzing Blood", effect = "Moving tears at the wounds: damage for every yard moved", ward = "Sparkling Vigor: every yard you move heals a little", harmful = true },
    { id = "avern_tether", anchor = "decay", name = "Avern Tether", effect = "Poison stings while moving away from the poisoner", ward = "Leash of Mercy: moving toward your anchor heals you", harmful = true },
    { id = "double_shadow", anchor = "shadow", name = "Double Shadow", effect = "Each spell cast draws a shadow closer; the seventh swallows the caster", ward = "Shadow Bulwark: each cast adds an absorb layer, up to seven", harmful = true },
    { id = "sepulchre_seed", anchor = "life", name = "Sepulchre Seed", effect = "Heals received grow a seed that bursts and roots everyone nearby", ward = "Hollow Soil: heals you receive also mend a nearby ally", harmful = true },
    { id = "ghul_second_blow", anchor = "shadow", name = "Ghul's Second Blow", effect = "A blow below the threshold fells it; a second blow while it falls revives it", harmful = true },
    { id = "mandrake_shriek", anchor = "mind", name = "Mandrake Shriek", effect = "Dying or breaking free of a root, it shrieks and stuns everyone nearby", ward = "Wax Ears: immune to alchemical shrieks", harmful = true },
    { id = "doom_mark", anchor = "shadow", name = "Doom Mark", effect = "Damage taken is held and lands at once when the mark ends or the gaze breaks", ward = "Parry Doom: attackers whose swings fail on you are doom-marked", harmful = true },
    { id = "jaghut_ice", anchor = "cold", name = "Jaghut Ice", effect = "Frozen: damage is banked and lands all at once on thawing", ward = "Slow Thaw: damage on you is banked and released over 10 s", harmful = true },
    { id = "compound_debt", anchor = "chaos", name = "Compound Interest", effect = "Damage becomes a debt that grows every 10 s and comes due at once; kills pay some off", ward = "Payment Plan: damage taken is deferred and paid back slowly", harmful = true },
    { id = "deferred_agony", anchor = "time", name = "Deferred Agony", effect = "Damage taken is recorded and paid back in a slow trickle afterwards", harmful = false },
    { id = "dismal_itch", anchor = "decay", name = "Dismal Itch", effect = "Long casts may be cut off to scratch; water washes it off", ward = "Calm Skin: your casts can't be pushed back or interrupted", harmful = true },
    { id = "unfinished_story", anchor = "law", name = "Unfinished Story", effect = "Its next killing blow leaves the target at 1 health", ward = "Last Page: your killing blows can't be denied by cheat-death effects", harmful = true },
    { id = "pinned_butterfly", anchor = "decay", name = "Pinned Butterflies", effect = "More damage for every damage-over-time you keep on others", harmful = false },
    { id = "rot_tithe", anchor = "decay", name = "Rot Tithe", effect = "Part of every heal received feeds a creeping mold beside it", ward = "Green Favor: molds and rot ignore you", harmful = true },
    { id = "lodger_within", anchor = "shadow", name = "Lodger Within", effect = "Dropping low, tentacles burst out and lash everything nearby", harmful = true },
    { id = "frog_rain", anchor = "decay", name = "Frog Rain", effect = "Struck, it may spill a frog that sickens its nearest ally", ward = "Heron's Blessing: frogs and vermin leave you alone", harmful = true },
    { id = "vengeful_vermin", anchor = "decay", name = "Vengeful Vermin", effect = "Hits on you spawn rats that bite the attacker", harmful = false },
    { id = "galvanic_blood", anchor = "storm", name = "Galvanic Blood", effect = "While bleeding, every ability it uses shocks it", harmful = true },
    { id = "volatile_sweat", anchor = "heat", name = "Volatile Sweat", effect = "Running drops beads of sweat that burst like mines under foes", harmful = false },
    { id = "downhill_rot", anchor = "decay", name = "Downhill Rot", effect = "Losing height deals decay damage; climbing is safe", ward = "Downhill Bloom: descending heals you", harmful = true },
    { id = "curse_of_ascent", anchor = "earth", name = "Curse of Ascent", effect = "Gaining height hurts, then nauseates, then bleeds", ward = "Ascent Grace: climbing heals you", harmful = true },
    { id = "countdown_bomb", anchor = "heat", name = "Countdown Bomb", effect = "Explodes at zero unless cleansed, or defused by saying the word beside the brewer", ward = "Kind Clock: a big heal when the count hits zero", harmful = true },
    { id = "third_nail", anchor = "shadow", name = "Third Nail", effect = "Every third hit on a target crushes it, costing you some max health", harmful = false },
    { id = "guilt_edge", anchor = "shadow", name = "Guilt Edge", effect = "Stronger for every ally who died near you; fragile while none has", harmful = false },
    { id = "imagined_cut", anchor = "mind", name = "Imagined Cut", effect = "Your attacks ignore armor on creature types you've killed during it", harmful = false },
    { id = "lethal_dose", anchor = "decay", name = "Lethal Dose", effect = "Any single heal or hit above a set size turns into slow poison", ward = "Tolerance: the strongest single hit so far does nothing", harmful = true },
    { id = "volatile_touch", anchor = "heat", name = "Volatile Touch", effect = "Your first hit primes a target; the next detonates it", harmful = false },
    { id = "mushroom_bloom", anchor = "life", name = "Mushroom Bloom", effect = "Dying while it sprouts leaves a spore patch that sickens its allies", harmful = true },
    { id = "no_mending", anchor = "decay", name = "No Mending", effect = "Damage you deal can't be healed while this lasts", ward = "Mendable: your wounds can always be healed", harmful = false },
    { id = "mundane_bane", anchor = "earth", name = "Mundane Bane", effect = "Undead and elementals: salt and stone wound them, and every hit bites deeper", harmful = true },
    { id = "inner_snow", anchor = "cold", name = "Inner Snow", effect = "Immune to frost, but fire burns hotter and small heals burn", harmful = true },
    { id = "plague_carrier", anchor = "decay", name = "Plague Carrier", effect = "Everyone nearby sickens until a hidden carrier is struck down", harmful = true },
    { id = "rot_touch", anchor = "decay", name = "Rot Touch", effect = "Damage past absorbs and armor; max health and healing taken lowered", ward = "Preserved Flesh: your max health can't be lowered", harmful = true },
    { id = "heresy_wound", anchor = "mind", name = "Heresy Wound", effect = "Damage drains mana instead of health; with no mana left it faints", harmful = true },
    { id = "flaw_sight", anchor = "mind", name = "Flaw Sight", effect = "One side is a weak point: hits from that side deal heavy bonus damage", ward = "Flawless Form: your weak points can't be revealed", harmful = true },
    { id = "blood_moon_blade", anchor = "life", name = "Blood Moon Blades", effect = "More damage for all the blood spilled near you", harmful = false },
    { id = "halving_torment", anchor = "shadow", name = "Halving Torment", effect = "Loses up to half its health in one stroke and staggers; never lethal", ward = "Torment Ward: percentage damage can't touch you", harmful = true },
    { id = "clinging_fire", anchor = "heat", name = "Clinging Fire", effect = "Burning that can't be dispelled or cancelled; only water puts it out", ward = "Fireshed: fire on you goes out when you stand still", harmful = true },
    { id = "venom_kindling", anchor = "heat", name = "Venom Kindling", effect = "Every poison on it bursts into fire for all it had left", harmful = true },
    { id = "corpse_bloom", anchor = "heat", name = "Corpse Bloom", effect = "Creatures you kill explode, hurting their allies", ward = "Cold Heart: your death sets off no explosions or death effects", harmful = false },
    { id = "fever_tally", anchor = "decay", name = "Fever Tally", effect = "An infection climbs five stages and the last is lethal; sitting down suppresses it", ward = "Immune Bloom: staged infections can't take hold", harmful = true },
    { id = "build_affliction", anchor = "decay", name = "Building Affliction", effect = "Hits fill a meter; full, it bursts as frostbite, madness or haemorrhage", ward = "Steady Body: your meters fill at half speed", harmful = true },
    { id = "deathblight", anchor = "shadow", name = "Deathblight", effect = "Hits fill a meter that kills when full; only a dispel saves it", ward = "Deathless: blight meters never fill on you", harmful = true },
    { id = "beasthood", anchor = "life", name = "Beasthood", effect = "Every hit you land: more damage dealt and more damage taken", harmful = false },
    { id = "metalburn", anchor = "heat", name = "Metalburn", effect = "Fire that burns hotter the heavier the armor worn", ward = "Plated Ward: more armor, the heavier your armor the more", harmful = true },
    { id = "whole_family", anchor = "life", name = "Whole Family", effect = "Its death wounds every creature of its kind in the area", ward = "Orphan: you count as having no kin", harmful = true },
    { id = "fixed_wound", anchor = "chaos", name = "Fixed Wound", effect = "Every hit deals the same share of its max health", ward = "Intangible: every hit on you is a token sliver", harmful = true },
    { id = "close_quarters", anchor = "motion", name = "Close Quarters", effect = "Your damage is huge up close and feeble at range", ward = "Long Sight: your damage grows with distance", harmful = false },
    { id = "storm_shove", anchor = "storm", name = "Storm Shove", effect = "Your knockbacks call lightning where the victims land", harmful = false },
    { id = "bribed_will", anchor = "chaos", name = "Bribed Will", effect = "Its strongest stat is drained and paid to the brewer; it attacks slower", ward = "Incorruptible: your stats can't be drained", harmful = true },
    { id = "back_rider", anchor = "shadow", name = "Back Rider", effect = "A whispering parasite: hits from behind deal bonus damage", ward = "Watched Back: hits from behind count as frontal", harmful = true },
    { id = "rainbow_poison", anchor = "decay", name = "Rainbow Poison", effect = "A poison that changes kind every 4 s; only a matching cure works", harmful = true },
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

local NOOP = function() end

-- A harmful effect without a Ward form does nothing under Ward (as the engine's own effects).
local function define(id, apply, ward)
    if SKIP[id] then
        return
    end
    if not ward and HARMFUL[id] then
        ward = NOOP
    end
    E.define(id, apply, ward)
end

-- State -------------------------------------------------------------------------------------------
-- S[id][guid string] = { guid, until_, ... }. Ward flags live as S["f_<name>"].

local S = setmetatable({}, { __index = function(t, k)
    local v = {}
    rawset(t, k, v)
    return v
end })

-- keep: an effect already running on the unit is extended, not restarted (a smoke cloud reapplies
-- every 3 s). A state with `pending` (a bank or pool its poll still has to pay out) counts as
-- running until that poll closes it.
local function begin(id, u, ms, init, keep)
    local k = key(u)
    local old = S[id][k]
    if keep and old and not old.closed and (old.until_ >= now() or old.pending) then
        old.until_ = math.max(old.until_, now() + ms)
        return old, true
    end
    local st = init or {}
    st.guid = u:GetGUID()
    st.until_ = now() + ms
    S[id][k] = st
    return st, false
end

local function active(id, k)
    local st = S[id][k]
    if st and not st.closed and st.until_ >= now() then
        return st
    end
    return nil
end

local function finish(id, k, st)
    local cur = S[id][k]
    if cur and (st == nil or cur == st) then
        cur.closed = true
        S[id][k] = nil
    end
end

local function rem(st)
    return math.max(1000, st.until_ - now())
end

local function any(ids)
    for i = 1, #ids do
        if next(S[ids[i]]) ~= nil then
            return true
        end
    end
    return false
end

local function has_flag(k, name)
    return active("f_" .. name, k) ~= nil
end

local function ward_mark(u, ms)
    E.cast(u, "wnd_mk_ward", 0, ms)
end

local function flag(u, name, ms, data)
    local st = begin("f_" .. name, u, ms, data)
    ward_mark(u, ms)
    return st
end

-- Shared ledgers (pruned by the janitor).
local L = {
    throws = {}, -- recent throw casts: { guid, map, x, y, t }
    dots = {}, -- attacker key -> { victim key -> last tick time } (Pinned Butterflies)
    bleed = {}, -- unit key -> last bleed tick time (Galvanic Blood)
    poison = {}, -- unit key -> { spell id -> { name, t } } poison auras seen applied
    lasttick = {}, -- unit key -> { spell name -> { amt, t } } poison and nature periodic ticks
    primed = {}, -- unit key -> { by, t } (Volatile Touch)
    swing = {}, -- attacker key -> { v, tok } (Parry Doom)
    died = {}, -- unit key -> time its death was handled
    debt = {}, -- victim key -> { bearer key -> owed } (No Mending)
    casts = {}, -- creature key -> watch end time
    plagues = {}, -- centre key -> { map, x, y, until_ }
}

-- Effect helpers live in F; handler lists in H.
local F = {}
local H = { damage = {}, heal = {}, death = {}, ability = {} }

-- prio orders the damage handlers (sorted once, after every effect registered): 10 multipliers,
-- 20 replacers, 30 absorbers, 40 banks, 50 mana, 60 lethal checks, 70 observers (default).
local function on_damage(ids, fn, prio)
    table.insert(H.damage, { ids = ids, fn = fn, prio = prio or 70, n = #H.damage + 1 })
end

local function on_heal(ids, fn)
    table.insert(H.heal, { ids = ids, fn = fn, prio = 70, n = #H.heal + 1 })
end

local function on_death(ids, fn)
    table.insert(H.death, { ids = ids, fn = fn })
end

local function on_ability(ids, fn)
    table.insert(H.ability, { ids = ids, fn = fn })
end

-- Who made the brew (see the header).
function F.brewer(u, brew)
    local g = brew and brew.brewer
    if g then
        local b = fetch(u, g)
        if b then
            return b
        end
    end
    local src = brew and brew.source
    if not src then
        return u
    end
    local t, m = now(), u:GetMapId()
    local best, bt = nil, -1
    for _, r in ipairs(L.throws) do
        if r.map == m and t - r.t <= 60000 and r.t > bt and (r.x - src.x) ^ 2 + (r.y - src.y) ^ 2 <= 100 then
            local p = fetch(u, r.guid)
            if p then
                best, bt = p, r.t
            end
        end
    end
    if best then
        return best
    end
    local bd
    for _, p in ipairs(u:GetPlayersInRange(45) or {}) do
        local dd = (p:GetX() - src.x) ^ 2 + (p:GetY() - src.y) ^ 2
        if not bd or dd < bd then
            best, bd = p, dd
        end
    end
    return best
end

-- Abilities: players through the spell cast hook, creatures through a cast-start poll (one per
-- creature; creature instants that are not cast bars are missed).
function F.ability(u, spell_id)
    local k = key(u)
    for _, h in ipairs(H.ability) do
        if any(h.ids) then
            local ok, err = pcall(h.fn, u, spell_id, k)
            if not ok then
                log("ability: " .. tostring(err))
            end
        end
    end
end

function F.watch_casts(u, ms)
    if u:GetTypeId() ~= 3 then
        return
    end
    local k = key(u)
    local till = now() + ms
    if L.casts[k] and L.casts[k] >= till then
        return
    end
    L.casts[k] = till
    local was = u:IsCasting()
    every(u, "casts", 300, ms, function(x)
        local c = x:IsCasting()
        if c and not was then
            F.ability(x, 0)
        end
        was = c
    end, function()
        if L.casts[k] and L.casts[k] <= now() + 500 then
            L.casts[k] = nil
        end
    end)
end

-- Deaths: any lethal hit with an attacker (the damage dispatcher) is checked a moment later.
local DEATH_IDS = { "mandrake_shriek", "compound_debt", "guilt_edge", "imagined_cut", "mushroom_bloom",
    "no_mending", "corpse_bloom", "whole_family" }

function F.watch_death(a, v, blow)
    local vg, ag, vk, ak = v:GetGUID(), a:GetGUID(), key(v), key(a)
    local host = (ak ~= vk and not a:IsDead()) and a or v
    later(host, 1, function(h)
        local vic = fetch(h, vg)
        if not vic or not vic:IsDead() then
            return
        end
        if L.died[vk] and now() - L.died[vk] < 5000 then
            return
        end
        L.died[vk] = now()
        local killer = fetch(h, ag)
        for _, d in ipairs(H.death) do
            if any(d.ids) then
                local ok, err = pcall(d.fn, vic, killer, blow, vk, ak)
                if not ok then
                    log("death: " .. tostring(err))
                end
            end
        end
    end)
end

-- Dispatchers -------------------------------------------------------------------------------------
-- fn(attacker, victim, amount so far, attacker key, victim key, original amount) returns a new
-- amount or nil. Order matters: multipliers, replacers, absorbers, banks, then observers.

E.on_damage(function(a, v, amount)
    if not a or not v then
        return
    end
    local out = amount
    local ak, vk
    if EMIT == 0 then
        if next(L.swing) then
            ak, vk = key(a), key(v)
            local sw = L.swing[ak]
            if sw and sw.v == vk and amount > 0 then
                L.swing[ak] = nil
            end
        end
        for _, h in ipairs(H.damage) do
            if any(h.ids) then
                ak = ak or key(a)
                vk = vk or key(v)
                local ok, r = pcall(h.fn, a, v, out, ak, vk, amount)
                if not ok then
                    log("damage handler: " .. tostring(r))
                elseif type(r) == "number" then
                    out = math.max(0, math.floor(r + 0.5))
                end
            end
        end
    end
    if EMIT > 0 and out > 0 and next(FLOOR) then
        vk = vk or key(v)
        if FLOOR[vk] then
            out = math.max(0, math.min(out, v:GetHealth() - 1))
        end
    end
    if out > 0 and any(DEATH_IDS) and out >= v:GetHealth() then
        F.watch_death(a, v, out)
    end
    if out ~= amount then
        return out
    end
end)

-- Heals: fn(healer, receiver, heal so far, healer key, receiver key, effective gain) returns a new
-- heal amount or nil, like the damage handlers. The engine's hub moves the receiver's health by
-- (new - gain) itself (the hook fires after the heal landed), so handlers never SetHealth for a
-- heal rewrite.
E.on_heal(function(h, r, gain)
    if EMIT > 0 or not h or not r or not gain or gain <= 0 then
        return
    end
    local out = gain
    local hk, rk
    for _, x in ipairs(H.heal) do
        if out <= 0 then
            break
        end
        if any(x.ids) then
            hk = hk or key(h)
            rk = rk or key(r)
            local ok, res = pcall(x.fn, h, r, out, hk, rk, gain)
            if not ok then
                log("heal handler: " .. tostring(res))
            elseif type(res) == "number" then
                out = math.max(0, math.floor(res + 0.5))
            end
        end
    end
    if out ~= gain then
        return out
    end
end)

-- A1 Fizzing Blood --------------------------------------------------------------------------------

define("fizzing_blood", function(u, s, amt, d)
    local ms = span(d)
    mark(u, "wnd_mk_fizzing", ms)
    motion(u, "fizzing_blood", 1000, ms, function(x, flat, dz)
        local moved = flat + math.abs(dz)
        if moved >= 0.5 then
            nuke(x, "nature", math.min(amt * 1.5, amt * 0.08 * moved))
        end
    end)
end, function(u, s, amt, d)
    local ms = span(d)
    ward_mark(u, ms)
    motion(u, "sparkling_vigor", 1000, ms, function(x, flat, dz)
        local moved = flat + math.abs(dz)
        if moved >= 0.5 then
            heal(x, math.min(amt * 1.2, amt * 0.07 * moved))
        end
    end)
end)

-- A2 Avern Tether ---------------------------------------------------------------------------------

-- The tether's other end: the brewer (if someone else), else the brew's source point, else where
-- it landed.
function F.anchor(u, brew)
    local b = F.brewer(u, brew)
    if b and key(b) ~= key(u) then
        return { guid = b:GetGUID(), x = b:GetX(), y = b:GetY(), z = b:GetZ() }
    end
    local src = brew and brew.source
    if src then
        return { x = src.x, y = src.y, z = src.z }
    end
    return { x = u:GetX(), y = u:GetY(), z = u:GetZ() }
end

function F.anchor_dist(x, a)
    if a.guid then
        local o = fetch(x, a.guid)
        if o then
            a.x, a.y, a.z = o:GetX(), o:GetY(), o:GetZ()
        end
    end
    return math.sqrt((x:GetX() - a.x) ^ 2 + (x:GetY() - a.y) ^ 2 + (x:GetZ() - a.z) ^ 2)
end

define("avern_tether", function(u, s, amt, d, brew)
    local ms = span(d)
    local a = F.anchor(u, brew)
    mark(u, "wnd_mk_tether", ms)
    local last = F.anchor_dist(u, a)
    every(u, "avern_tether", 1000, ms, function(x)
        local dist = F.anchor_dist(x, a)
        if dist > last + 0.3 then
            nuke(x, "nature", math.min(amt * 1.2, amt * 0.12 * (dist - last)))
        end
        last = dist
    end)
end, function(u, s, amt, d, brew)
    local ms = span(d)
    local a = F.anchor(u, brew)
    if not a.guid then
        -- Drunk by yourself: the tether ties you to the nearest friendly player.
        local best, bd
        for _, p in ipairs(u:GetFriendlyUnitsInRange(40) or {}) do
            if p:GetTypeId() == 4 then
                local dd = u:GetDistance(p)
                if not bd or dd < bd then
                    best, bd = p, dd
                end
            end
        end
        if best then
            a = { guid = best:GetGUID(), x = best:GetX(), y = best:GetY(), z = best:GetZ() }
        end
    end
    ward_mark(u, ms)
    local last = F.anchor_dist(u, a)
    every(u, "leash_of_mercy", 1000, ms, function(x)
        local dist = F.anchor_dist(x, a)
        if dist < last - 0.3 then
            heal(x, math.min(amt, amt * 0.1 * (last - dist)))
        end
        last = dist
    end)
end)

-- A3 Double Shadow --------------------------------------------------------------------------------
-- The shadow is the marker's stack count (1-6); the catalog's following shadow creature is not
-- spawned.

define("double_shadow", function(u, s, amt, d)
    local ms = span(d, 120000)
    local st, again = begin("double_shadow", u, ms, { n = 0, amt = amt }, true)
    if not again then
        mark(u, "wnd_mk_shadow", ms)
    end
    F.watch_casts(u, ms)
end, function(u, s, amt, d)
    local ms = span(d, 120000)
    flag(u, "bulwark", ms, { layers = 0, amt = amt })
    F.watch_casts(u, ms)
end)

on_ability({ "double_shadow", "f_bulwark" }, function(u, sid, k)
    local st = active("double_shadow", k)
    if st then
        st.n = st.n + 1
        local n = st.n
        later(u, 1, function(x)
            if n >= 7 then
                finish("double_shadow", k, st)
                unmark(x, "wnd_mk_shadow")
                emote(x, "%s is swallowed by its own shadow.")
                nuke(x, "shadow", st.amt * 6)
            else
                stack(x, "wnd_mk_shadow", n)
            end
        end)
    end
    local w = active("f_bulwark", k)
    if w and w.layers < 7 then
        w.layers = w.layers + 1
        later(u, 1, function(x)
            E.cast(x, "wnd_bulwark", w.layers * w.amt * 0.6, rem(w))
        end)
    end
end)

-- A4 Sepulchre Seed -------------------------------------------------------------------------------

define("sepulchre_seed", function(u, s, amt, d)
    local ms = span(d, 120000)
    local _, again = begin("sepulchre_seed", u, ms, { sum = 0, need = math.max(10, amt * 8), s = s }, true)
    if not again then
        mark(u, "wnd_mk_seed", ms)
    end
end, function(u, s, amt, d)
    flag(u, "hollow_soil", span(d), { amt = amt, cd = 0 })
end)

on_heal({ "sepulchre_seed" }, function(h, r, gain, hk, rk)
    local st = active("sepulchre_seed", rk)
    if not st then
        return
    end
    st.sum = st.sum + gain
    local full = st.sum >= st.need
    local n = math.floor(10 * st.sum / st.need)
    if full then
        finish("sepulchre_seed", rk, st)
    end
    later(r, 1, function(x)
        if full then
            unmark(x, "wnd_mk_seed")
            emote(x, "%s bursts open, and roots erupt all around!")
            local ms = math.floor(2000 + st.s * 400)
            E.cast(x, "root", 0, ms)
            for _, o in ipairs(units_near(x, 8)) do
                E.cast(o, "root", 0, ms)
            end
        else
            stack(x, "wnd_mk_seed", n)
        end
    end)
end)

on_heal({ "f_hollow_soil" }, function(h, r, gain, hk, rk)
    local st = active("f_hollow_soil", rk)
    if not st or now() < st.cd then
        return
    end
    st.cd = now() + 3000
    later(r, 1, function(x)
        local best, bd
        for _, o in ipairs(x:GetFriendlyUnitsInRange(15) or {}) do
            if o:GetEntry() ~= C.TRIGGER then
                local dd = x:GetDistance(o)
                if not bd or dd < bd then
                    best, bd = o, dd
                end
            end
        end
        if best then
            local g = best:GetGUID()
            trickle(x, 3, 3000, function(y)
                heal(fetch(y, g), st.amt * 0.3)
            end)
        end
    end)
end)

-- A5 Ghul's Second Blow ---------------------------------------------------------------------------
-- A hit that leaves it under the threshold fells it: it drops to 1 health and lies "dead" (stun +
-- dead emote state) for 1.5 s. Struck again in that window, it rises at full health; otherwise the
-- felling blow's attacker kills it.

define("ghul_second_blow", function(u, s, amt, d)
    local ms = span(d, 120000)
    local _, again = begin("ghul_second_blow", u, ms, { pct = math.min(35, 8 + s * 3) }, true)
    if not again then
        mark(u, "wnd_mk_ghul", ms)
    end
end)

on_damage({ "ghul_second_blow" }, function(a, v, out, ak, vk)
    local st = active("ghul_second_blow", vk)
    if not st or out <= 0 then
        return
    end
    if st.falling then
        st.revive = true
        return 0
    end
    local h, max = v:GetHealth(), v:GetMaxHealth()
    if h <= 1 or max <= 0 or (h - out) * 100 / max > st.pct then
        return
    end
    st.falling, st.revive, st.killer = true, false, a:GetGUID()
    st.until_ = now() + 10000
    later(v, 1, function(x)
        E.cast(x, "stun", 0, 1500)
        x:EmoteState(C.EMOTE_STATE_DEAD)
        emote(x, "%s staggers and falls...")
    end)
    later(v, 1500, function(x)
        finish("ghul_second_blow", vk, st)
        unmark(x, "wnd_mk_ghul")
        x:EmoteState(0)
        if x:IsDead() then
            return
        end
        if st.revive then
            x:SetHealth(x:GetMaxHealth())
            emote(x, "%s rises again, whole.")
        else
            pay(x, x:GetHealth(), st.killer)
        end
    end)
    return h - 1
end)

-- A6 Mandrake Shriek ------------------------------------------------------------------------------

function F.shriek(x, s)
    if has_flag(key(x), "cold_heart") then
        return
    end
    emote(x, "%s lets out a piercing shriek!")
    local ms = math.floor(1500 + s * 250)
    for _, o in ipairs(units_near(x, 12)) do
        if not has_flag(key(o), "wax_ears") then
            E.cast(o, "stun", 0, ms)
        end
    end
end

define("mandrake_shriek", function(u, s, amt, d)
    local ms = span(d, 300000)
    local _, again = begin("mandrake_shriek", u, ms, { s = s }, true)
    if not again then
        mark(u, "wnd_mk_mandrake", ms)
    end
end, function(u, s, amt, d)
    flag(u, "wax_ears", span(d))
end)

on_death({ "mandrake_shriek" }, function(vic, killer, blow, vk)
    local st = active("mandrake_shriek", vk)
    if st then
        finish("mandrake_shriek", vk, st)
        F.shriek(vic, st.s)
    end
end)

-- Torn free of a root: an aura with MOD_ROOT (26) removed early (more than 0.5 s left, or a
-- permanent one), not by death. Called from the aura remove hooks below.
function F.root_torn(unit, aura, mode)
    if not next(S.mandrake_shriek) or mode == 5 then
        return
    end
    local k = key(unit)
    local st = active("mandrake_shriek", k)
    if not st then
        return
    end
    local si = GetSpellInfo(aura:GetAuraId())
    if not si or not si:HasAura(26) then
        return
    end
    local left = aura:GetDuration()
    if left ~= -1 and left <= 500 then
        return
    end
    finish("mandrake_shriek", k, st)
    later(unit, 1, function(x)
        unmark(x, "wnd_mk_mandrake")
        F.shriek(x, st.s)
    end)
end

-- A8 Doom Mark ------------------------------------------------------------------------------------
-- Hits on the marked unit are banked (to 0) and land at once when the mark ends or when none of the
-- units that hit it still watches it (within 40 yd, facing it, in line of sight).

function F.doom_release(x, k, st)
    if S.doom_mark[k] ~= st then
        return
    end
    finish("doom_mark", k, st)
    unmark(x, "wnd_mk_doom")
    if st.bank > 0 then
        emote(x, "%s's doom falls all at once.")
        pay(x, st.bank, st.from)
    end
end

function F.doom(u, s, amt, d)
    local ms = span(d, 20000)
    local k = key(u)
    local st, again = begin("doom_mark", u, ms, { bank = 0, watch = {}, nwatch = 0, pending = true }, true)
    if again then
        return
    end
    mark(u, "wnd_mk_doom", ms)
    every(u, "doom_mark", 1000, 600000, function(x)
        if S.doom_mark[k] ~= st then
            return false
        end
        if now() >= st.until_ then
            F.doom_release(x, k, st)
            return false
        end
        if st.bank <= 0 then
            return
        end
        for _, g in pairs(st.watch) do
            local w = fetch(x, g)
            if w and not w:IsDead() and w:GetDistance(x) <= 40 and w:IsInFront(x) and w:IsWithinLoS(x) then
                return
            end
        end
        F.doom_release(x, k, st)
        return false
    end)
end

define("doom_mark", F.doom, function(u, s, amt, d)
    flag(u, "parry_doom", span(d), { s = s, amt = amt })
end)

on_damage({ "doom_mark" }, function(a, v, out, ak, vk)
    local st = active("doom_mark", vk)
    if not st or ak == vk or out <= 0 then
        return
    end
    st.bank = st.bank + out
    st.from = a:GetGUID()
    if not st.watch[ak] and st.nwatch < 8 then
        st.watch[ak] = a:GetGUID()
        st.nwatch = st.nwatch + 1
    end
    return 0
end)

-- Parry Doom: a melee swing at a ward holder (the swing hooks below) that deals no damage within
-- 0.8 s (dodged, parried, missed, fully blocked or absorbed) doom-marks the attacker.
function F.swing(attacker, target)
    if not next(S.f_parry_doom) or not attacker or not target then
        return
    end
    local tk = key(target)
    local w = active("f_parry_doom", tk)
    if not w then
        return
    end
    local ak = key(attacker)
    local tok = {}
    L.swing[ak] = { v = tk, tok = tok, t = now() }
    later(attacker, 800, function(x)
        local sw = L.swing[ak]
        if not sw or sw.tok ~= tok then
            return
        end
        L.swing[ak] = nil
        if not active("doom_mark", ak) and not x:IsDead() then
            F.doom(x, w.s * 0.5, w.amt * 0.5, 10000)
        end
    end)
end

-- A9 Jaghut Ice -----------------------------------------------------------------------------------
-- Frozen (stun) and every hit banked; on thawing it lands at once. The catalog's "its timers stop"
-- is not done (no method freezes cooldowns, and our auras' timers keep running).

function F.bank_watch(u, id, st, due)
    local k = key(u)
    every(u, id, 500, 600000, function(x)
        if S[id][k] ~= st then
            return false
        end
        if st.due or now() >= st.until_ then
            finish(id, k, st)
            due(x, st)
            return false
        end
    end)
end

function F.jaghut(u, s, amt, d, stun)
    local ms = stun and math.min(span(d), math.floor(2500 + s * 500)) or span(d, 6000)
    local st, again = begin("jaghut_ice", u, ms, { bank = 0, stun = stun, pending = true }, true)
    if again then
        return
    end
    if stun then
        E.cast(u, "wnd_jaghut", 0, ms)
    else
        ward_mark(u, ms)
    end
    F.bank_watch(u, "jaghut_ice", st, function(x, b)
        if b.stun then
            x:RemoveAura(E.SHAPE_ID.wnd_jaghut)
        end
        if b.bank <= 0 then
            return
        end
        if b.stun then
            emote(x, "%s thaws, and every held wound lands at once.")
            pay(x, b.bank, b.from)
        else
            local slice = math.ceil(b.bank / 5)
            trickle(x, 5, 2000, function(y)
                pay(y, slice, b.from)
            end)
        end
    end)
end

define("jaghut_ice", function(u, s, amt, d)
    F.jaghut(u, s, amt, d, true)
end, function(u, s, amt, d)
    F.jaghut(u, s, amt, d, false)
end)

on_damage({ "jaghut_ice" }, function(a, v, out, ak, vk)
    local st = active("jaghut_ice", vk)
    if not st or out <= 0 then
        return
    end
    st.bank = st.bank + out
    st.from = a:GetGUID()
    return 0
end)

-- A10 Compound Interest / A11 Deferred Agony ------------------------------------------------------

function F.settle(x, st)
    unmark(x, "wnd_mk_debt")
    if st.debt > 0 then
        emote(x, "%s's debts come due.")
        pay(x, st.debt, st.from)
    end
end

define("compound_debt", function(u, s, amt, d)
    local ms = span(d, 60000)
    local st, again = begin("compound_debt", u, ms, { debt = 0, rate = math.min(0.5, 0.04 * s), next = now() + 10000, pending = true }, true)
    if again then
        return
    end
    mark(u, "wnd_mk_debt", ms)
    local k = key(u)
    every(u, "compound_debt", 500, 600000, function(x)
        if S.compound_debt[k] ~= st then
            return false
        end
        local t = now()
        if t >= st.next and st.debt > 0 then
            st.next = t + 10000
            st.debt = math.floor(st.debt * (1 + st.rate))
            if st.debt >= x:GetHealth() then
                st.due = true
            end
        end
        if st.due or t >= st.until_ then
            finish("compound_debt", k, st)
            F.settle(x, st)
            return false
        end
    end)
end, function(u, s, amt, d)
    F.agony(u, s, amt, d)
end)

on_damage({ "compound_debt" }, function(a, v, out, ak, vk)
    local st = active("compound_debt", vk)
    if not st or out <= 0 then
        return
    end
    st.debt = st.debt + out
    st.from = a:GetGUID()
    if st.debt >= v:GetHealth() then
        st.due = true
    end
    return 0
end)

on_death({ "compound_debt" }, function(vic, killer, blow, vk, ak)
    local st = active("compound_debt", ak)
    if st and ak ~= vk then
        st.debt = math.floor(st.debt * 0.75)
    end
end)

function F.agony(u, s, amt, d)
    local ms = span(d, 15000)
    local st, again = begin("deferred_agony", u, ms, { bank = 0, pending = true }, true)
    if again then
        return
    end
    mark(u, "wnd_mk_agony", ms)
    F.bank_watch(u, "deferred_agony", st, function(x, b)
        unmark(x, "wnd_mk_agony")
        if b.bank <= 0 then
            return
        end
        local slice = math.ceil(b.bank / 5)
        trickle(x, 5, 2000, function(y)
            pay(y, slice, b.from)
        end)
    end)
end

define("deferred_agony", F.agony)

on_damage({ "deferred_agony" }, function(a, v, out, ak, vk)
    local st = active("deferred_agony", vk)
    if not st or out <= 0 then
        return
    end
    st.bank = st.bank + out
    st.from = a:GetGUID()
    if st.bank >= v:GetMaxHealth() then
        st.due = true
    end
    return 0
end)

-- A12 Dismal Itch ---------------------------------------------------------------------------------

define("dismal_itch", function(u, s, amt, d)
    local ms = span(d, 120000)
    mark(u, "wnd_mk_itch", ms)
    local was, itches = u:IsCasting(), 0
    every(u, "dismal_itch", 300, ms, function(x)
        if x:IsInWater() then
            unmark(x, "wnd_mk_itch")
            emote(x, "%s washes off the itch.")
            return false
        end
        local c = x:IsCasting()
        if c and not was then
            local sp = x:GetCurrentSpell(1) -- CURRENT_GENERIC_SPELL
            if sp and sp:GetCastTime() > 1500 and math.random(100) <= math.min(75, 20 + s * 4 + itches * 5) then
                itches = itches + 1
                later(x, math.random(300, 900), function(y)
                    if y:IsCasting() then
                        y:InterruptSpell(1)
                        emote(y, "%s stops to scratch furiously.")
                    end
                end)
            end
        end
        was = c
    end)
end, function(u, s, amt, d)
    E.cast(u, "wnd_calm_skin", 100, span(d))
end)

-- A13 Unfinished Story ----------------------------------------------------------------------------

define("unfinished_story", function(u, s, amt, d)
    local ms = span(d, 120000)
    begin("unfinished_story", u, ms)
    mark(u, "wnd_mk_story", ms)
end, function(u, s, amt, d)
    flag(u, "last_page", span(d))
end)

on_damage({ "unfinished_story" }, function(a, v, out, ak, vk)
    if ak == vk or not active("unfinished_story", ak) or has_flag(ak, "last_page") then
        return
    end
    local h = v:GetHealth()
    if out < h or h <= 1 then
        return
    end
    finish("unfinished_story", ak)
    later(a, 1, function(x)
        unmark(x, "wnd_mk_story")
    end)
    return h - 1
end)

-- A14 Pinned Butterflies --------------------------------------------------------------------------
-- The butterflies are the aura's damage bonus; no moth creatures are spawned.

define("pinned_butterfly", function(u, s, amt, d)
    local ms = span(d)
    local k = key(u)
    local st = begin("pinned_butterfly", u, ms, { n = -1 })
    every(u, "pinned_butterfly", 2000, ms, function(x)
        if S.pinned_butterfly[k] ~= st then
            return false
        end
        local t, n, list = now(), 0, L.dots[k] or {}
        for vk2, at in pairs(list) do
            if t - at <= 4000 then
                n = n + 1
            else
                list[vk2] = nil
            end
        end
        n = math.min(n, 10)
        if n ~= st.n then
            st.n = n
            if n > 0 then
                E.cast(x, "wnd_butterflies", math.min(40, n * math.min(8, s * 1.2)), rem(st))
            else
                x:RemoveAura(E.SHAPE_ID.wnd_butterflies)
            end
        end
    end, function(x)
        finish("pinned_butterfly", k, st)
        L.dots[k] = nil
        x:RemoveAura(E.SHAPE_ID.wnd_butterflies)
    end)
end)

-- A15 Rot Tithe -----------------------------------------------------------------------------------
-- The mold is an invisible patch (trigger creature) that rots everyone within 4 yd for 12 s.

function F.mold(x, total)
    local m = x:SpawnCreature(C.TRIGGER, x:GetX(), x:GetY(), x:GetZ(), 0, C.TIMED_DESPAWN, 13000)
    if not m then
        return
    end
    local per = math.max(1, math.floor(total / 6))
    emote(x, "%s sheds a crawling green mold.")
    m:RegisterEvent(function(_, _, _, c)
        for _, o in ipairs(units_near(c, 4)) do
            if not has_flag(key(o), "green_favor") then
                nuke(o, "nature", per)
            end
        end
    end, 2000, 6)
end

define("rot_tithe", function(u, s, amt, d)
    local ms = span(d, 300000)
    local _, again = begin("rot_tithe", u, ms, { store = 0, share = pct(s, 4, 50) / 100, need = math.max(10, amt * 2) }, true)
    if not again then
        mark(u, "wnd_mk_tithe", ms)
    end
end, function(u, s, amt, d)
    flag(u, "green_favor", span(d))
end)

on_heal({ "rot_tithe" }, function(h, r, gain, hk, rk)
    local st = active("rot_tithe", rk)
    if not st then
        return
    end
    local cut = math.floor(gain * st.share)
    if cut <= 0 then
        return
    end
    st.store = st.store + cut
    if st.store >= st.need then
        local total = st.store
        st.store = 0
        later(r, 1, function(x)
            F.mold(x, total)
        end)
    end
    return gain - cut
end)

-- A16 Lodger Within -------------------------------------------------------------------------------

define("lodger_within", function(u, s, amt, d)
    local ms = span(d, 300000)
    local _, again = begin("lodger_within", u, ms, { cd = 0, pct = math.min(40, 20 + s * 2), amt = amt }, true)
    if not again then
        mark(u, "wnd_mk_lodger", ms)
    end
end)

on_damage({ "lodger_within" }, function(a, v, out, ak, vk)
    local st = active("lodger_within", vk)
    if not st or out <= 0 or now() < st.cd then
        return
    end
    local max = v:GetMaxHealth()
    if max <= 0 or (v:GetHealth() - out) * 100 / max >= st.pct then
        return
    end
    st.cd = now() + 6000
    later(v, 1, function(x)
        emote(x, "%s splits open: tentacles lash out!")
        for _, o in ipairs(units_near(x, 8)) do
            nuke(o, "shadow", st.amt * 1.5)
        end
    end)
end)

-- A17 Frog Rain / A18 Vengeful Vermin -------------------------------------------------------------
-- Frogs and rats are the world DB's "Frog" and "Rat" critters when those exist (looked up once);
-- without them the sickness and the bites still happen, with no creature.

function F.critter(name)
    local q = WorldDBQuery("SELECT `entry` FROM `creature_template` WHERE `name` = '" .. name .. "' ORDER BY `entry` LIMIT 1")
    return q and q:GetUInt32(0) or nil
end

local CRITTER = { frog = F.critter("Frog"), rat = F.critter("Rat") }

define("frog_rain", function(u, s, amt, d)
    local ms = span(d, 300000)
    local _, again = begin("frog_rain", u, ms, { cd = 0, chance = pct(s, 4, 40), amt = amt }, true)
    if not again then
        mark(u, "wnd_mk_frogs", ms)
    end
end, function(u, s, amt, d)
    flag(u, "heron", span(d))
end)

function F.frog(x, st)
    local best, bd
    for _, o in ipairs(x:GetFriendlyUnitsInRange(20) or {}) do
        if o:GetEntry() ~= C.TRIGGER and not has_flag(key(o), "heron") then
            local dd = x:GetDistance(o)
            if not bd or dd < bd then
                best, bd = o, dd
            end
        end
    end
    if not best then
        return
    end
    local g = best:GetGUID()
    if CRITTER.frog then
        local f = x:SpawnCreature(CRITTER.frog, x:GetX(), x:GetY(), x:GetZ(), x:GetO(), C.TIMED_DESPAWN, 5000)
        if f then
            f:SetReactState(0)
            f:MoveFollow(best, 0.5, 0)
        end
    end
    emote(x, "%s spills a sickly frog.")
    later(x, 2000, function(y)
        local ally = fetch(y, g)
        if ally and not ally:IsDead() and y:GetDistance(ally) <= 30 then
            E.cast(ally, "wnd_frog_sick", st.amt * 0.5, 9000)
        end
    end)
end

on_damage({ "frog_rain" }, function(a, v, out, ak, vk, orig)
    local st = active("frog_rain", vk)
    if not st or ak == vk or orig <= 0 or now() < st.cd or math.random(100) > st.chance then
        return
    end
    st.cd = now() + 3000
    later(v, 1, function(x)
        F.frog(x, st)
    end)
end)

define("vengeful_vermin", function(u, s, amt, d)
    local ms = span(d)
    local _, again = begin("vengeful_vermin", u, ms, { cd = 0, born = {}, s = s, amt = amt }, true)
    if not again then
        mark(u, "wnd_mk_vermin", ms)
    end
end)

function F.rats(x, st, ag)
    local att = fetch(x, ag)
    if not att or att:IsDead() or has_flag(key(att), "heron") then
        return
    end
    local t = now()
    for i = #st.born, 1, -1 do
        if t - st.born[i] > 10000 then
            table.remove(st.born, i)
        end
    end
    local n = math.min(st.s >= 5 and 2 or 1, 4 - #st.born)
    for i = 1, n do
        table.insert(st.born, t)
        local o = x:GetO() + math.pi + (i - 1.5)
        local r = CRITTER.rat and x:SpawnCreature(CRITTER.rat, x:GetX() + 1.5 * math.cos(o), x:GetY() + 1.5 * math.sin(o),
            x:GetZ(), o, C.TIMED_DESPAWN, 10000)
        local host = r or x
        if r then
            r:SetFaction(x:GetFaction())
            r:SetReactState(0)
            r:MoveChase(att)
        end
        host:RegisterEvent(function(_, _, _, b)
            local target = fetch(b, ag)
            if target and not target:IsDead() and b:GetDistance(target) <= (r and 5 or 40) then
                nuke(target, "physical", st.amt * 0.4)
            end
        end, 2000, 5)
    end
end

on_damage({ "vengeful_vermin" }, function(a, v, out, ak, vk, orig)
    local st = active("vengeful_vermin", vk)
    if not st or ak == vk or orig <= 0 or now() < st.cd then
        return
    end
    st.cd = now() + 4000
    local ag = a:GetGUID()
    later(v, 1, function(x)
        F.rats(x, st, ag)
    end)
end)

-- A19 Galvanic Blood ------------------------------------------------------------------------------
-- "Bleeding" = a bleed-mechanic or physical periodic tick on it in the last 4 s (tick hooks).

define("galvanic_blood", function(u, s, amt, d)
    local ms = span(d, 300000)
    local _, again = begin("galvanic_blood", u, ms, { amt = amt, cd = 0 }, true)
    if not again then
        mark(u, "wnd_mk_galvanic", ms)
    end
    F.watch_casts(u, ms)
end)

on_ability({ "galvanic_blood" }, function(u, sid, k)
    local st = active("galvanic_blood", k)
    local b = L.bleed[k]
    if not st or not b or now() - b > 4000 or now() < st.cd then
        return
    end
    st.cd = now() + 1000
    later(u, 1, function(x)
        nuke(x, "storm", st.amt * 1.2)
    end)
end)

-- A20 Volatile Sweat ------------------------------------------------------------------------------

function F.mine(x, amt)
    local m = x:SpawnCreature(C.TRIGGER, x:GetX(), x:GetY(), x:GetZ(), 0, C.TIMED_DESPAWN, 20000)
    if not m then
        return
    end
    m:SetFaction(x:GetFaction())
    local born = now()
    m:RegisterEvent(function(ev, _, _, c)
        if now() - born < 1000 then
            return
        end
        -- Hostile units only: "unfriendly" also takes in neutral town folk and critters, and the
        -- sweat falls wherever its bearer runs.
        if #hostiles_near(c, 2.5) == 0 then
            return
        end
        for _, o in ipairs(hostiles_near(c, 4)) do
            nuke(o, "fire", amt * 1.2)
        end
        c:RemoveEventById(ev)
        c:DespawnOrUnsummon(0)
    end, 500, 38)
end

define("volatile_sweat", function(u, s, amt, d)
    local ms = span(d)
    mark(u, "wnd_mk_sweat", ms)
    local mines, cd = {}, 0
    motion(u, "volatile_sweat", 1000, ms, function(x, flat)
        local t = now()
        if flat < 4 or t < cd then
            return
        end
        for i = #mines, 1, -1 do
            if t - mines[i] >= 20000 then
                table.remove(mines, i)
            end
        end
        if #mines >= 5 then
            return
        end
        cd = t + 2000
        table.insert(mines, t)
        F.mine(x, amt)
    end)
end)

-- A21 Downhill Rot / A22 Curse of Ascent ----------------------------------------------------------

define("downhill_rot", function(u, s, amt, d)
    local ms = span(d)
    mark(u, "wnd_mk_downhill", ms)
    motion(u, "downhill_rot", 500, ms, function(x, flat, dz)
        if dz < -0.3 then
            nuke(x, "nature", math.min(amt * 3, amt * 0.25 * -dz))
        end
    end)
end, function(u, s, amt, d)
    local ms = span(d)
    ward_mark(u, ms)
    motion(u, "downhill_bloom", 500, ms, function(x, flat, dz)
        if dz < -0.3 then
            heal(x, math.min(amt * 2, amt * 0.2 * -dz))
        end
    end)
end)

define("curse_of_ascent", function(u, s, amt, d)
    local ms = span(d)
    mark(u, "wnd_mk_ascent", ms)
    local climbed, stage, till = 0, 0, now() + ms
    motion(u, "curse_of_ascent", 500, ms, function(x, flat, dz)
        if dz <= 0.3 then
            return
        end
        climbed = climbed + dz
        nuke(x, "physical", math.min(amt * 2, amt * 0.2 * dz))
        local left = math.max(1000, till - now())
        if stage < 1 and climbed >= 6 then
            stage = 1
            emote(x, "%s turns green climbing.")
            E.cast(x, "wnd_slow", -pct(s, 4, 50), left)
        end
        if stage < 2 and climbed >= 15 then
            stage = 2
            E.cast(x, "wnd_bleed", amt * 0.5, left)
        end
    end)
end, function(u, s, amt, d)
    local ms = span(d)
    ward_mark(u, ms)
    motion(u, "ascent_grace", 500, ms, function(x, flat, dz)
        if dz > 0.3 then
            heal(x, math.min(amt * 2, amt * 0.2 * dz))
        end
    end)
end)

-- A23 Countdown Bomb ------------------------------------------------------------------------------
-- The stack count is the seconds left. The word is told to the bearer and the brewer (players);
-- either saying it within 5 yd of the other defuses it. A cleanse (magic) removes the debuff and
-- the countdown then stops.

local BOMB_WORDS = { "ember", "hush", "still", "douse", "quench", "ashen", "tallow", "wick" }

define("countdown_bomb", function(u, s, amt, d, brew)
    local count = math.max(4, math.min(10, math.floor(span(d) / 1000)))
    local st, again = begin("countdown_bomb", u, count * 1000 + 3000, { left = count, amt = amt }, true)
    if again then
        return
    end
    local k = key(u)
    st.word = BOMB_WORDS[math.random(#BOMB_WORDS)]
    local b = F.brewer(u, brew)
    if b then
        st.brewer = b:GetGUID()
        st.brewer_key = key(b)
        tell(b, "Your bomb's word on " .. u:GetName() .. " is '" .. st.word .. "'.")
    end
    tell(u, "A countdown bomb ticks on you! Say '" .. st.word .. "' beside the one who set it to defuse it.")
    mark(u, "wnd_bomb", count * 1000 + 1000, count)
    every(u, "countdown_bomb", 1000, count * 1000 + 1000, function(x)
        if S.countdown_bomb[k] ~= st then
            return false
        end
        if st.defused or not x:HasAura(E.SHAPE_ID.wnd_bomb) then
            finish("countdown_bomb", k, st)
            unmark(x, "wnd_bomb")
            emote(x, "%s's bomb fizzles out.")
            return false
        end
        st.left = st.left - 1
        if st.left > 0 then
            stack(x, "wnd_bomb", st.left)
            return
        end
        finish("countdown_bomb", k, st)
        unmark(x, "wnd_bomb")
        emote(x, "%s explodes!")
        nuke(x, "fire", st.amt * 4)
        for _, o in ipairs(units_near(x, 6)) do
            nuke(o, "fire", st.amt * 2)
        end
        return false
    end)
end, function(u, s, amt, d)
    local count = math.max(4, math.min(10, math.floor(span(d) / 1000)))
    local st, again = begin("kind_clock", u, count * 1000 + 3000, { left = count }, true)
    if again then
        return
    end
    local k = key(u)
    mark(u, "wnd_kind_clock", count * 1000 + 1000, count)
    every(u, "kind_clock", 1000, count * 1000, function(x)
        if S.kind_clock[k] ~= st then
            return false
        end
        st.left = st.left - 1
        if st.left > 0 then
            stack(x, "wnd_kind_clock", st.left)
            return
        end
        finish("kind_clock", k, st)
        unmark(x, "wnd_kind_clock")
        heal(x, amt * 4)
        return false
    end)
end)

-- PLAYER_EVENT_ON_CHAT: the word, said by the bearer within 5 yd of the brewer (or of any other
-- player when the brewer is unknown), or by the brewer within 5 yd of the bearer.
function F.bomb_word(player, msg)
    if not next(S.countdown_bomb) or type(msg) ~= "string" then
        return
    end
    local pk, low = key(player), msg:lower()
    for bk, st in pairs(S.countdown_bomb) do
        if st.word and not st.defused and low:find(st.word, 1, true) then
            local ok = false
            if bk == pk then
                if not st.brewer or st.brewer_key == pk then
                    for _, p in ipairs(player:GetPlayersInRange(5) or {}) do
                        if key(p) ~= pk then
                            ok = true
                            break
                        end
                    end
                    ok = ok or st.brewer_key == pk
                else
                    local b = fetch(player, st.brewer)
                    ok = b ~= nil and player:GetDistance(b) <= 5
                end
            elseif st.brewer_key == pk then
                local bearer = fetch(player, st.guid)
                ok = bearer ~= nil and player:GetDistance(bearer) <= 5
            end
            if ok then
                st.defused = true
            end
        end
    end
end

-- A24 Third Nail ----------------------------------------------------------------------------------

define("third_nail", function(u, s, amt, d)
    local ms = span(d)
    begin("third_nail", u, ms, { hits = {}, n = 0, cost = 0, amt = amt })
    mark(u, "wnd_mk_nail", ms)
end)

on_damage({ "third_nail" }, function(a, v, out, ak, vk, orig)
    local st = active("third_nail", ak)
    if not st or ak == vk or orig <= 0 then
        return
    end
    local rec = st.hits[vk]
    if not rec then
        if st.n >= 20 then
            st.hits, st.n = {}, 0
        end
        rec = { c = 0, t = 0 }
        st.hits[vk] = rec
        st.n = st.n + 1
    end
    local t = now()
    if t - rec.t < 900 then
        return
    end
    rec.t = t
    rec.c = rec.c + 1
    if rec.c < 3 then
        return
    end
    rec.c = 0
    local vg = v:GetGUID()
    later(a, 1, function(x)
        local vic = fetch(x, vg)
        if vic then
            nuke(vic, "physical", st.amt * 3)
        end
        if not has_flag(key(x), "preserved_flesh") then
            st.cost = st.cost + 1
            E.cast(x, "wnd_nail_cost", -math.min(30, st.cost * 3), rem(st))
        end
    end)
end)

-- A25 Guilt Edge ----------------------------------------------------------------------------------

define("guilt_edge", function(u, s, amt, d)
    local ms = span(d)
    begin("guilt_edge", u, ms, { n = 0, s = s })
    E.cast(u, "wnd_guilt_fragile", pct(s, 2, 25), ms)
end)

-- An ally, without an IsFriendlyTo method (ALE has none, and the range searchers skip the dead):
-- the same faction, or both players of the same side (alliance/horde), or the bearer's own pet.
function F.ally(vic, b)
    if vic:GetFaction() == b:GetFaction() then
        return true
    end
    if vic:GetTypeId() == 4 and b:GetTypeId() == 4 then
        return vic:IsAlliance() == b:IsAlliance()
    end
    local owner = vic:GetOwnerGUID()
    return owner ~= nil and owner == b:GetGUID()
end

on_death({ "guilt_edge" }, function(vic, killer, blow, vk)
    for bk, st in pairs(S.guilt_edge) do
        if bk ~= vk and active("guilt_edge", bk) then
            local b = fetch(vic, st.guid)
            if b and not b:IsDead() and b:GetDistance(vic) <= 30 and F.ally(vic, b) then
                st.n = st.n + 1
                later(b, 1, function(x)
                    x:RemoveAura(E.SHAPE_ID.wnd_guilt_fragile)
                    E.cast(x, "wnd_guilt_power", math.min(60, st.n * pct(st.s, 2, 15)), rem(st))
                end)
            end
        end
    end
end)

-- A26 Imagined Cut --------------------------------------------------------------------------------
-- MOD_TARGET_RESISTANCE (123, physical) on the bearer, hugely negative: the armor of whatever it
-- hits counts as zero (Unit::CalcArmorReducedDamage). On while its victim is a killed type.

define("imagined_cut", function(u, s, amt, d)
    local ms = span(d)
    local k = key(u)
    local st = begin("imagined_cut", u, ms, { types = {}, on = false })
    mark(u, "wnd_mk_imagined", ms)
    every(u, "imagined_cut", 1000, ms, function(x)
        if S.imagined_cut[k] ~= st then
            return false
        end
        local vic = x:GetVictim()
        local want = vic and vic:GetTypeId() == 3 and st.types[vic:GetCreatureType()] or false
        if want ~= st.on then
            st.on = want
            if want then
                E.cast(x, "wnd_imagined_cut", -1000000, rem(st))
            else
                x:RemoveAura(E.SHAPE_ID.wnd_imagined_cut)
            end
        end
    end, function(x)
        finish("imagined_cut", k, st)
        x:RemoveAura(E.SHAPE_ID.wnd_imagined_cut)
    end)
end)

on_death({ "imagined_cut" }, function(vic, killer, blow, vk, ak)
    local st = active("imagined_cut", ak)
    if st and ak ~= vk and vic:GetTypeId() == 3 then
        st.types[vic:GetCreatureType()] = true
    end
end)

-- A27 Lethal Dose (SIMPLIFY) ----------------------------------------------------------------------
-- Any single heal or hit above the cap (1.5 x amount or 8% of max health) is cancelled and comes
-- back as poison ticks every 3 s until paid. Buffs are not measured (Lua can't read aura amounts).

define("lethal_dose", function(u, s, amt, d)
    local ms = span(d, 60000)
    local k = key(u)
    local st, again = begin("lethal_dose", u, ms, { pool = 0, amt = amt, pending = true,
        cap = math.max(amt * 1.5, u:GetMaxHealth() * 0.08) }, true)
    if again then
        return
    end
    mark(u, "wnd_mk_dose", ms)
    every(u, "lethal_dose", 3000, 600000, function(x)
        if S.lethal_dose[k] ~= st then
            return false
        end
        if st.pool > 0 then
            local tick = st.pool <= st.amt and st.pool or math.max(st.amt, math.ceil(st.pool / 3))
            st.pool = st.pool - tick
            nuke(x, "nature", tick)
        elseif now() >= st.until_ then
            finish("lethal_dose", k, st)
            return false
        end
    end, function()
        finish("lethal_dose", k, st)
    end)
end, function(u, s, amt, d)
    flag(u, "tolerance", span(d, 60000), { max = 0 })
end)

on_damage({ "lethal_dose" }, function(a, v, out, ak, vk)
    local st = active("lethal_dose", vk)
    if not st or ak == vk or out <= st.cap then
        return
    end
    st.pool = st.pool + out
    return 0
end)

on_heal({ "lethal_dose" }, function(h, r, gain, hk, rk)
    local st = active("lethal_dose", rk)
    if not st or gain <= st.cap then
        return
    end
    st.pool = st.pool + gain
    return 0
end)

on_damage({ "f_tolerance" }, function(a, v, out, ak, vk)
    local st = active("f_tolerance", vk)
    if not st or out <= st.max then
        return
    end
    st.max = out
    return 0
end)

-- A28 Volatile Touch ------------------------------------------------------------------------------

define("volatile_touch", function(u, s, amt, d)
    local ms = span(d)
    begin("volatile_touch", u, ms, { amt = amt })
    mark(u, "wnd_mk_touch", ms)
end)

on_damage({ "volatile_touch" }, function(a, v, out, ak, vk, orig)
    local st = active("volatile_touch", ak)
    if not st or ak == vk or orig <= 0 then
        return
    end
    local t = now()
    local p = L.primed[vk]
    local vg = v:GetGUID()
    if p and p.by == ak and t - p.t <= 10000 then
        if t - p.t < 1000 then
            return
        end
        L.primed[vk] = nil
        later(a, 1, function(x)
            local vic = fetch(x, vg)
            if vic then
                unmark(vic, "wnd_mk_primed")
                emote(vic, "%s detonates!")
                nuke(vic, "fire", st.amt * 2.5)
            end
        end)
    elseif not p or t - p.t > 10000 then
        L.primed[vk] = { by = ak, t = t }
        later(a, 1, function(x)
            local vic = fetch(x, vg)
            if vic then
                mark(vic, "wnd_mk_primed", 10000)
            end
        end)
    end
end)

-- A29 Mushroom Bloom ------------------------------------------------------------------------------
-- The spore patch is a trigger with the dead unit's faction that sickens the dead unit's allies.

define("mushroom_bloom", function(u, s, amt, d)
    local ms = span(d, 300000)
    local _, again = begin("mushroom_bloom", u, ms, { amt = amt }, true)
    if not again then
        mark(u, "wnd_mk_mushroom", ms)
    end
end)

on_death({ "mushroom_bloom" }, function(vic, killer, blow, vk)
    local st = active("mushroom_bloom", vk)
    if not st then
        return
    end
    finish("mushroom_bloom", vk, st)
    if has_flag(vk, "cold_heart") then
        return
    end
    local t = vic:SpawnCreature(C.TRIGGER, vic:GetX(), vic:GetY(), vic:GetZ(), 0, C.TIMED_DESPAWN, 16000)
    if not t then
        return
    end
    t:SetFaction(vic:GetFaction())
    tell_near(t, 20, "Spores burst from the body of " .. vic:GetName() .. ".")
    t:RegisterEvent(function(_, _, _, c)
        for _, o in ipairs(c:GetFriendlyUnitsInRange(5) or {}) do
            if o:GetEntry() ~= C.TRIGGER then
                nuke(o, "nature", st.amt * 0.6)
            end
        end
    end, 2000, 7)
end)

-- A30 No Mending ----------------------------------------------------------------------------------
-- What the bearer dealt to each target is owed; a heal on that target can't lift it above
-- max health - owed. Ends with the effect or the bearer's death.

define("no_mending", function(u, s, amt, d)
    local ms = span(d)
    begin("no_mending", u, ms)
    mark(u, "wnd_mk_nomend", ms)
end, function(u, s, amt, d)
    flag(u, "mendable", span(d))
end)

on_damage({ "no_mending" }, function(a, v, out, ak, vk)
    if ak == vk or out <= 0 or not active("no_mending", ak) then
        return
    end
    local owed = L.debt[vk]
    if not owed then
        owed = {}
        L.debt[vk] = owed
    end
    owed[ak] = math.min(v:GetMaxHealth(), (owed[ak] or 0) + out)
end)

on_heal({ "no_mending" }, function(h, r, gain, hk, rk, orig)
    local owed = L.debt[rk]
    if not owed or has_flag(rk, "mendable") then
        return
    end
    local total = 0
    for bk, n in pairs(owed) do
        if active("no_mending", bk) then
            total = total + n
        else
            owed[bk] = nil
        end
    end
    if total <= 0 then
        L.debt[rk] = nil
        return
    end
    -- The heal already landed: health before it was GetHealth() - orig (the effective gain).
    local cap = math.max(1, r:GetMaxHealth() - total)
    local before = r:GetHealth() - orig
    local allowed = math.max(0, cap - before)
    if gain > allowed then
        return allowed
    end
end)

on_death({ "no_mending" }, function(vic, killer, blow, vk)
    L.debt[vk] = nil
    finish("no_mending", vk)
end)

-- A31 Mundane Bane --------------------------------------------------------------------------------
-- On undead (6) and elementals (4) only: the brew itself wounds them, and every hit on them bites
-- deeper while it lasts. Anything else shrugs it off.

define("mundane_bane", function(u, s, amt, d)
    local ct = u:GetCreatureType()
    if ct ~= 4 and ct ~= 6 then
        return
    end
    local ms = span(d, 300000)
    begin("mundane_bane", u, ms, { bonus = pct(s, 6, 60) })
    mark(u, "wnd_mk_bane", ms)
    nuke(u, "physical", amt * 2)
end)

on_damage({ "mundane_bane" }, function(a, v, out, ak, vk)
    local st = active("mundane_bane", vk)
    if st and ak ~= vk and out > 0 then
        return out * (1 + st.bonus / 100)
    end
end)

-- A32 Inner Snow ----------------------------------------------------------------------------------
-- Frost immunity (SCHOOL_IMMUNITY 39), more fire damage taken (87, fire), and every small heal (at
-- most 6% of max health: heal-over-time ticks) is undone and burns for the same amount.

define("inner_snow", function(u, s, amt, d)
    local ms = span(d, 120000)
    begin("inner_snow", u, ms)
    E.cast(u, "wnd_snow_immune", 0, ms)
    E.cast(u, "wnd_snow_fire", pct(s, 6, 60), ms)
end)

on_heal({ "inner_snow" }, function(h, r, gain, hk, rk)
    if not active("inner_snow", rk) or gain > r:GetMaxHealth() * 0.06 then
        return
    end
    later(r, 1, function(x)
        nuke(x, "fire", gain)
    end)
    return 0
end)

-- A33 Plague Carrier ------------------------------------------------------------------------------
-- A trigger centre owns a 30 yd zone; every 4 s everyone in it on the struck unit's side (its
-- friends) but the carrier sickens. The carrier is a random living creature of that side within
-- 30 yd (bosses excluded), else the unit itself; it coughs now and then. Its death (or the time running out) ends the plague. One
-- plague per place: a unit inside a live zone is not given another.

define("plague_carrier", function(u, s, amt, d)
    local ms = math.min(math.max(span(d), 30000), 120000)
    local t0, m = now(), u:GetMapId()
    for _, p in pairs(L.plagues) do
        if p.map == m and p.until_ > t0 and (p.x - u:GetX()) ^ 2 + (p.y - u:GetY()) ^ 2 <= 900 then
            return
        end
    end
    -- The carrier is one of the struck unit's own side (its friends: never a creature the brewer's
    -- side can't attack, such as a town NPC, a critter or a pet, which would leave the plague
    -- running to the end with no way to lift it).
    local pool = {}
    for _, c in ipairs(u:GetFriendlyUnitsInRange(30) or {}) do
        if c:GetTypeId() == 3 and c:GetEntry() ~= C.TRIGGER and not c:IsTrigger() and not is_boss(c) then
            table.insert(pool, c)
        end
    end
    if u:GetTypeId() == 3 and not is_boss(u) then
        table.insert(pool, u)
    end
    local carrier = #pool > 0 and pool[math.random(#pool)] or u
    local t = u:SpawnCreature(C.TRIGGER, u:GetX(), u:GetY(), u:GetZ(), 0, C.TIMED_DESPAWN, ms + 2000)
    if not t then
        return
    end
    -- The zone carries the struck unit's faction and sickens its friends: the plague is on the
    -- struck side, not on every NPC (vendors, guards, quest givers) and player in 30 yd.
    t:SetFaction(u:GetFaction())
    local tk = key(t)
    local p = { map = m, x = u:GetX(), y = u:GetY(), until_ = t0 + ms, carrier = carrier:GetGUID() }
    L.plagues[tk] = p
    tell_near(t, 30, "A sickness settles over this place. Somewhere among you walks its carrier.")
    t:RegisterEvent(function(ev, _, _, c)
        local car = fetch(c, p.carrier)
        if not car or car:IsDead() or now() >= p.until_ then
            L.plagues[tk] = nil
            if not car or car:IsDead() then
                tell_near(c, 40, "The carrier falls, and the sickness lifts.")
            end
            c:RemoveEventById(ev)
            c:DespawnOrUnsummon(0)
            return
        end
        if math.random(100) <= 25 then
            emote(car, "%s coughs.")
        end
        local ck = key(car)
        for _, o in ipairs(c:GetFriendlyUnitsInRange(30) or {}) do
            if o:GetEntry() ~= C.TRIGGER and key(o) ~= ck then
                nuke(o, "nature", amt * 0.3)
            end
        end
    end, 4000, math.floor(ms / 4000) + 1)
end)

-- A34 Rot Touch -----------------------------------------------------------------------------------

define("rot_touch", function(u, s, amt, d)
    local ms = span(d, 300000)
    pay(u, amt * 1.5) -- raw: past absorbs, resistances and armor
    if not has_flag(key(u), "preserved_flesh") then
        E.cast(u, "wnd_rot_maxhp", -pct(s, 3, 30), ms)
    end
    E.cast(u, "wnd_rot_heal", -pct(s, 4, 50), ms)
end, function(u, s, amt, d)
    flag(u, "preserved_flesh", span(d))
    u:RemoveAura(E.SHAPE_ID.wnd_rot_maxhp)
    u:RemoveAura(E.SHAPE_ID.wnd_nail_cost)
end)

-- A35 Heresy Wound --------------------------------------------------------------------------------

define("heresy_wound", function(u, s, amt, d)
    if u:GetMaxPower(C.MANA) <= 0 then
        return -- no mana, no soul to wound
    end
    local ms = span(d, 60000)
    local _, again = begin("heresy_wound", u, ms, { s = s }, true)
    if not again then
        mark(u, "wnd_mk_heresy", ms)
    end
end)

on_damage({ "heresy_wound" }, function(a, v, out, ak, vk)
    local st = active("heresy_wound", vk)
    if not st or out <= 0 then
        return
    end
    local mana = v:GetPower(C.MANA)
    if mana <= 0 then
        return
    end
    local take = math.min(out, mana)
    v:SetPower(mana - take, C.MANA)
    if mana - take <= 0 then
        finish("heresy_wound", vk, st)
        later(v, 1, function(x)
            unmark(x, "wnd_mk_heresy")
            emote(x, "%s's soul buckles, and it faints.")
            E.cast(x, "stun", 0, math.floor(2500 + st.s * 300))
        end)
    end
    return out - take
end)

-- A36 Flaw Sight ----------------------------------------------------------------------------------

local FLAW = { "wnd_flaw_front", "wnd_flaw_back", "wnd_flaw_left", "wnd_flaw_right" }

define("flaw_sight", function(u, s, amt, d)
    local k = key(u)
    if has_flag(k, "flawless") then
        return
    end
    local ms = span(d, 300000)
    local old = active("flaw_sight", k)
    if old then
        unmark(u, FLAW[old.side])
    end
    local st = begin("flaw_sight", u, ms, { side = math.random(4), bonus = pct(s, 10, 100) })
    mark(u, FLAW[st.side], ms)
end, function(u, s, amt, d)
    local k = key(u)
    flag(u, "flawless", span(d))
    local old = S.flaw_sight[k]
    if old then
        unmark(u, FLAW[old.side])
        finish("flaw_sight", k)
    end
end)

-- 1 front, 2 back, 3 left, 4 right: where `a` stands relative to `v`'s facing.
function F.side(v, a)
    local rel = v:GetAngle(a) - v:GetO()
    while rel > math.pi do
        rel = rel - 2 * math.pi
    end
    while rel < -math.pi do
        rel = rel + 2 * math.pi
    end
    local q = math.pi / 4
    if math.abs(rel) <= q then
        return 1
    elseif math.abs(rel) >= 3 * q then
        return 2
    elseif rel > 0 then
        return 3
    end
    return 4
end

on_damage({ "flaw_sight" }, function(a, v, out, ak, vk)
    local st = active("flaw_sight", vk)
    if st and ak ~= vk and out > 0 and F.side(v, a) == st.side then
        return out * (1 + st.bonus / 100)
    end
end)

-- A37 Blood Moon Blades ---------------------------------------------------------------------------

define("blood_moon_blade", function(u, s, amt, d)
    local ms = span(d)
    local k = key(u)
    local st = begin("blood_moon_blade", u, ms, { blood = 0, step = math.max(10, amt * 3), n = 0 })
    every(u, "blood_moon_blade", 1000, ms, function(x)
        if S.blood_moon_blade[k] ~= st then
            return false
        end
        local n = math.min(20, math.floor(st.blood / st.step))
        if n ~= st.n then
            st.n = n
            E.cast(x, "wnd_moon_blades", n * math.min(3, s * 0.4), rem(st))
        end
    end, function(x)
        finish("blood_moon_blade", k, st)
        x:RemoveAura(E.SHAPE_ID.wnd_moon_blades)
    end)
end)

on_damage({ "blood_moon_blade" }, function(a, v, out, ak, vk)
    if out <= 0 then
        return
    end
    for bk, st in pairs(S.blood_moon_blade) do
        if not st.closed then
            local b = bk == vk and v or fetch(v, st.guid)
            if b and b:GetDistance(v) <= 30 then
                st.blood = st.blood + out
            end
        end
    end
end)

-- A38 Halving Torment -----------------------------------------------------------------------------
-- A share of current health (up to half, by strength; at most 10 x amount) in one shadow stroke,
-- never lethal, then a 1 s stagger.

define("halving_torment", function(u, s, amt, d)
    if has_flag(key(u), "torment_ward") then
        return
    end
    local h = u:GetHealth()
    local dmg = math.min(math.floor(h * math.min(0.5, 0.15 + s * 0.04)), amt * 10, h - 1)
    nuke(u, "shadow", dmg, true)
    E.cast(u, "stun", 0, 1000)
end, function(u, s, amt, d)
    flag(u, "torment_ward", span(d))
end)

-- A39 Clinging Fire -------------------------------------------------------------------------------

local FIRE_SHAPES = { "dot_fire", "wnd_clinging_fire", "wnd_metalburn" }

define("clinging_fire", function(u, s, amt, d)
    local ms = span(d, 120000)
    E.cast(u, "wnd_clinging_fire", amt, ms)
    every(u, "clinging_fire", 1000, ms, function(x)
        if not x:HasAura(E.SHAPE_ID.wnd_clinging_fire) then
            return false
        end
        if x:IsInWater() then
            x:RemoveAura(E.SHAPE_ID.wnd_clinging_fire)
            emote(x, "%s's flames hiss out in the water.")
            return false
        end
    end)
end, function(u, s, amt, d)
    local ms = span(d)
    ward_mark(u, ms)
    motion(u, "fireshed", 1000, ms, function(x, flat, dz)
        if flat + math.abs(dz) < 0.2 then
            for _, k in ipairs(FIRE_SHAPES) do
                local id = E.SHAPE_ID[k]
                if id then
                    x:RemoveAura(id)
                end
            end
        end
    end)
end)

-- A40 Venom Kindling (SIMPLIFY) -------------------------------------------------------------------
-- Every poison on the unit (poison dispel type, seen applied by the aura hooks; plus the engine's
-- nature DoT shape) is removed and bursts for its last seen tick x the ticks it had left (3 s
-- ticks assumed).

define("venom_kindling", function(u, s, amt, d)
    local k = key(u)
    local t = now()
    local seen = L.poison[k] or {}
    local ticks = L.lasttick[k] or {}
    local burn, n = 0, 0
    local list = {}
    for id, rec in pairs(seen) do
        list[id] = rec.name
    end
    local dn = E.SHAPE_ID.dot_nature
    if dn then
        list[dn] = "Alchemy dot_nature"
    end
    for id, name in pairs(list) do
        if u:HasAura(id) then
            local a = u:GetAura(id)
            local left = a and a:GetDuration() or 3000
            local tk = ticks[name]
            local per = (tk and t - tk.t <= 15000) and tk.amt or amt * 0.5
            local rest = left == -1 and 3 or math.max(1, math.ceil(left / 3000))
            burn = burn + per * rest
            n = n + 1
            u:RemoveAura(id)
        end
        seen[id] = nil
    end
    if n > 0 then
        emote(u, "%s's poisons ignite!")
        nuke(u, "fire", burn)
    end
end)

-- A41 Corpse Bloom --------------------------------------------------------------------------------
-- Kills by the bearer, and a marked creature's own death, burst for a share of the corpse's max
-- health (at most 4 x amount) on the corpse's allies within 8 yd.

-- A player, or a unit a player owns (pet, guardian, totem).
function F.player_side(u)
    if not u then
        return false
    end
    if u:GetTypeId() == 4 then
        return true
    end
    local o = u:GetOwner()
    return o ~= nil and o:GetTypeId() == 4
end

define("corpse_bloom", function(u, s, amt, d)
    local ms = span(d)
    begin("corpse_bloom", u, ms, { s = s, amt = amt })
    mark(u, "wnd_mk_bloom", ms)
end, function(u, s, amt, d)
    flag(u, "cold_heart", span(d))
end)

on_death({ "corpse_bloom" }, function(vic, killer, blow, vk, ak)
    local st = ak ~= vk and active("corpse_bloom", ak) or nil
    -- A marked creature's own death bursts only when players (or their pets) killed it: a friendly
    -- pet or guard that caught the flask and fell to a monster must not blow up on its own side.
    local own = vic:GetTypeId() == 3 and active("corpse_bloom", vk) or nil
    if own and not F.player_side(killer) then
        finish("corpse_bloom", vk, own)
        own = nil
    end
    local use = st or own
    if not use or has_flag(vk, "cold_heart") then
        return
    end
    if own then
        finish("corpse_bloom", vk, own)
    end
    local dmg = math.min(vic:GetMaxHealth() * pct(use.s, 2, 20) / 100, use.amt * 4)
    emote(vic, "%s bursts in a bloom of flame!")
    for _, o in ipairs(vic:GetFriendlyUnitsInRange(8) or {}) do
        if key(o) ~= ak and o:GetEntry() ~= C.TRIGGER then
            nuke(o, "fire", dmg)
        end
    end
end)

-- A42 Fever Tally ---------------------------------------------------------------------------------
-- Stage every 12 s (faster when stronger: 4.8 s at the top); sitting down suppresses it a stage
-- (every 5 s at most) at the cost of a 10 s exhaustion slow. Stage 5 kills; a boss takes a heavy
-- hit instead. The marker's stacks are the stage.

define("fever_tally", function(u, s, amt, d)
    local k = key(u)
    if has_flag(k, "immune_bloom") then
        return
    end
    local stage_ms = math.max(4000, math.floor(12000 - s * 800))
    local ms = span(d, 120000)
    local st, again = begin("fever_tally", u, ms, { stage = 1, next = now() + stage_ms, amt = amt, sup = 0 }, true)
    if again then
        return
    end
    mark(u, "wnd_mk_fever", ms, 1)
    every(u, "fever_tally", 1000, ms, function(x, n)
        if S.fever_tally[k] ~= st then
            return false
        end
        local t = now()
        if x:GetStandState() == C.STAND_SIT and t >= st.sup and st.stage > 1 then
            st.sup = t + 5000
            st.stage = st.stage - 1
            st.next = t + stage_ms
            E.cast(x, "wnd_slow", -30, 10000)
            emote(x, "%s rests, and the fever ebbs.")
        elseif t >= st.next then
            st.stage = st.stage + 1
            st.next = t + stage_ms
        end
        if st.stage >= 5 then
            finish("fever_tally", k, st)
            unmark(x, "wnd_mk_fever")
            if is_boss(x) then
                nuke(x, "nature", st.amt * 6)
            else
                emote(x, "%s succumbs to the fever.")
                pay(x, x:GetHealth())
            end
            return false
        end
        stack(x, "wnd_mk_fever", st.stage)
        if n % 3 == 0 then
            nuke(x, "nature", st.amt * 0.25 * st.stage)
        end
    end, function(x)
        if S.fever_tally[k] == st then
            finish("fever_tally", k, st)
            unmark(x, "wnd_mk_fever")
        end
    end)
end, function(u, s, amt, d)
    local k = key(u)
    flag(u, "immune_bloom", span(d))
    if S.fever_tally[k] then
        finish("fever_tally", k)
        unmark(u, "wnd_mk_fever")
    end
end)

-- A43 Building Affliction / A44 Deathblight -------------------------------------------------------
-- Hits (at most one per 0.4 s) fill a meter shown as the marker's stacks.

function F.afflict_burst(x, st)
    if st.kind == 1 then
        emote(x, "%s is wracked by frostbite.")
        E.cast(x, "wnd_frostbite", pct(st.s, 4, 40), 10000)
    elseif st.kind == 2 then
        emote(x, "%s's mind gives way to madness.")
        nuke(x, "shadow", st.amt * 2)
        if x:GetMaxPower(C.MANA) > 0 then
            x:ModifyPower(-math.floor(st.amt * 2), C.MANA)
        end
    elseif not has_flag(key(x), "torment_ward") then
        emote(x, "%s haemorrhages.")
        nuke(x, "physical", math.min(x:GetMaxHealth() * pct(st.s, 2, 25) / 100, st.amt * 8))
    end
end

define("build_affliction", function(u, s, amt, d)
    local ms = span(d, 300000)
    local _, again = begin("build_affliction", u, ms, { n = 0, last = 0, need = math.max(5, 12 - math.floor(s)),
        kind = math.random(3), s = s, amt = amt }, true)
    if not again then
        mark(u, "wnd_mk_afflict", ms)
    end
end, function(u, s, amt, d)
    flag(u, "steady_body", span(d))
end)

on_damage({ "build_affliction" }, function(a, v, out, ak, vk, orig)
    local st = active("build_affliction", vk)
    if not st or ak == vk or orig <= 0 then
        return
    end
    local t = now()
    if t - st.last < 400 then
        return
    end
    st.last = t
    st.n = st.n + (has_flag(vk, "steady_body") and 0.5 or 1)
    local full = st.n >= st.need
    if full then
        st.n = 0
    end
    local n = st.n
    later(v, 1, function(x)
        if full then
            F.afflict_burst(x, st)
        end
        stack(x, "wnd_mk_afflict", n)
    end)
end)

define("deathblight", function(u, s, amt, d)
    local ms = span(d, 300000)
    local k = key(u)
    local st, again = begin("deathblight", u, ms, { n = 0, last = 0, need = math.max(8, 20 - math.floor(s)), amt = amt }, true)
    if again then
        return
    end
    mark(u, "wnd_mk_blight", ms)
    -- A dispel (magic) removes the marker: the blight is gone.
    every(u, "deathblight", 1000, ms, function(x)
        if S.deathblight[k] ~= st then
            return false
        end
        if not x:HasAura(E.SHAPE_ID.wnd_mk_blight) then
            finish("deathblight", k, st)
            return false
        end
    end, function()
        finish("deathblight", k, st)
    end)
end, function(u, s, amt, d)
    flag(u, "deathless", span(d))
end)

on_damage({ "deathblight" }, function(a, v, out, ak, vk, orig)
    local st = active("deathblight", vk)
    if not st or ak == vk or orig <= 0 or has_flag(vk, "deathless") then
        return
    end
    local t = now()
    if t - st.last < 400 then
        return
    end
    st.last = t
    st.n = st.n + 1
    st.from = a:GetGUID()
    local n = st.n
    if n < st.need then
        later(v, 1, function(x)
            stack(x, "wnd_mk_blight", n)
        end)
        return
    end
    finish("deathblight", vk, st)
    later(v, 1, function(x)
        unmark(x, "wnd_mk_blight")
        if x:IsDead() then
            return
        end
        if is_boss(x) then
            nuke(x, "shadow", st.amt * 6)
        else
            emote(x, "%s is consumed by the blight.")
            pay(x, x:GetHealth(), st.from)
        end
    end)
end)

-- A45 Beasthood -----------------------------------------------------------------------------------

define("beasthood", function(u, s, amt, d)
    local ms = span(d)
    begin("beasthood", u, ms, { n = 0, last = 0, s = s })
end)

on_damage({ "beasthood" }, function(a, v, out, ak, vk, orig)
    local st = active("beasthood", ak)
    if not st or ak == vk or orig <= 0 or st.n >= 10 then
        return
    end
    local t = now()
    if t - st.last < 500 then
        return
    end
    st.last = t
    st.n = st.n + 1
    local n = st.n
    later(a, 1, function(x)
        E.cast(x, "wnd_beast_power", n * math.min(4, st.s * 0.5), rem(st))
        E.cast(x, "wnd_beast_frailty", n * math.min(3, st.s * 0.35), rem(st))
    end)
end)

-- A46 Metalburn -----------------------------------------------------------------------------------
-- No armor getter in Lua: players count their armor pieces by subclass (plate 1, mail 0.6,
-- leather 0.25 of 8 slots); creatures go by mechanical type or class (warrior/paladin heavy, rogue
-- medium, casters light).

function F.heaviness(u)
    if u:GetTypeId() == 4 then
        local w = 0
        for _, slot in ipairs({ 0, 2, 4, 5, 6, 7, 8, 9 }) do
            local it = u:GetEquippedItemBySlot(slot)
            if it and it:GetClass() == 4 then
                local sub = it:GetSubClass()
                w = w + ((sub == 4 and 1) or (sub == 3 and 0.6) or (sub == 2 and 0.25) or 0)
            end
        end
        return w / 8
    end
    if u:GetCreatureType() == 9 then
        return 1
    end
    local c = u:GetClass()
    return ((c == 1 or c == 2) and 1) or (c == 4 and 0.4) or 0.1
end

define("metalburn", function(u, s, amt, d)
    E.cast(u, "wnd_metalburn", amt * (0.3 + 1.2 * F.heaviness(u)), span(d, 120000))
end, function(u, s, amt, d)
    local w = F.heaviness(u)
    if w > 0 then
        E.cast(u, "wnd_plated", s * u:GetLevel() * 8 * w, span(d))
    end
end)

-- A47 Whole Family --------------------------------------------------------------------------------

define("whole_family", function(u, s, amt, d)
    local ms = span(d, 300000)
    local _, again = begin("whole_family", u, ms, { s = s, amt = amt }, true)
    if not again then
        mark(u, "wnd_mk_family", ms)
    end
end, function(u, s, amt, d)
    flag(u, "orphan", span(d))
end)

on_death({ "whole_family" }, function(vic, killer, blow, vk)
    local st = active("whole_family", vk)
    if not st then
        return
    end
    finish("whole_family", vk, st)
    if vic:GetTypeId() ~= 3 or has_flag(vk, "cold_heart") then
        return
    end
    local entry, fam = vic:GetEntry(), vic:GetCreatureFamily()
    local share = math.floor(math.max(blow or 0, st.amt) * pct(st.s, 4, 40) / 100)
    if share < 1 then
        return
    end
    local hit = 0
    -- GetCreaturesByAreaId keys its table by spawn id (not a sequence: pairs, not ipairs). Kin are
    -- of its own faction: a friendly NPC or tame beast of the same family is not family.
    local faction = vic:GetFaction()
    for _, c in pairs(vic:GetMap():GetCreaturesByAreaId(vic:GetAreaId()) or {}) do
        if hit >= 25 then
            break
        end
        local ck = key(c)
        if ck ~= vk and not c:IsDead() and c:GetFaction() == faction
            and (c:GetEntry() == entry or (fam ~= 0 and c:GetCreatureFamily() == fam))
            and not has_flag(ck, "orphan") then
            hit = hit + 1
            nuke(c, "shadow", share)
        end
    end
    if hit > 0 then
        tell_near(vic, 40, "The whole family of " .. vic:GetName() .. " feels that blow.")
    end
end)

-- A48 Fixed Wound ---------------------------------------------------------------------------------
-- Every hit becomes 2-8% of max health (by strength; at most 4 x amount). Intangible (the ward):
-- every hit becomes 1% of max health, never more than it was.

define("fixed_wound", function(u, s, amt, d)
    local k = key(u)
    if has_flag(k, "torment_ward") then
        return
    end
    local ms = span(d, 60000)
    begin("fixed_wound", u, ms, { pct = math.min(8, 2 + s * 0.6), amt = amt })
    mark(u, "wnd_mk_fixed", ms)
end, function(u, s, amt, d)
    local ms = span(d, 8000)
    begin("intangible", u, ms)
    mark(u, "wnd_mk_intangible", ms)
end)

on_damage({ "fixed_wound" }, function(a, v, out, ak, vk)
    local st = active("fixed_wound", vk)
    if st and ak ~= vk and out > 0 then
        return math.max(1, math.min(v:GetMaxHealth() * st.pct / 100, st.amt * 4))
    end
end)

on_damage({ "intangible" }, function(a, v, out, ak, vk)
    if out > 0 and active("intangible", vk) then
        return math.min(out, math.max(1, math.floor(v:GetMaxHealth() * 0.01)))
    end
end)

-- A49 Close Quarters ------------------------------------------------------------------------------

define("close_quarters", function(u, s, amt, d)
    local ms = span(d)
    begin("close_quarters", u, ms, { near = pct(s, 8, 80), far = pct(s, 5, 60), long = false })
    mark(u, "wnd_mk_quarters", ms)
end, function(u, s, amt, d)
    local ms = span(d)
    begin("close_quarters", u, ms, { near = pct(s, 5, 60), far = pct(s, 8, 80), long = true })
    mark(u, "wnd_mk_longsight", ms)
end)

on_damage({ "close_quarters" }, function(a, v, out, ak, vk)
    local st = active("close_quarters", ak)
    if not st or ak == vk or out <= 0 then
        return
    end
    -- f goes from 0 (5 yd or closer) to 1 (25 yd or farther).
    local f = math.max(0, math.min(1, (a:GetDistance(v) - 5) / 20))
    local mult
    if st.long then
        mult = (1 - st.near / 100) * (1 - f) + (1 + st.far / 100) * f
    else
        mult = (1 + st.near / 100) * (1 - f) + (1 - st.far / 100) * f
    end
    return out * mult
end)

-- A50 Storm Shove ---------------------------------------------------------------------------------
-- Player bearers only: a spell with a knockback effect (98 or 144) watches up to 10 enemies within
-- 20 yd for 3 s; one that is flung (moves over 2 yd) and then comes to rest is struck by lightning.

define("storm_shove", function(u, s, amt, d)
    local ms = span(d)
    begin("storm_shove", u, ms, { amt = amt })
    mark(u, "wnd_mk_shove", ms)
end)

on_ability({ "storm_shove" }, function(u, sid, k)
    local st = active("storm_shove", k)
    if not st or sid == 0 then
        return
    end
    local si = GetSpellInfo(sid)
    if not si or not (si:HasEffect(98) or si:HasEffect(144)) then
        return
    end
    later(u, 100, function(x)
        local watch = {}
        for _, o in ipairs(x:GetUnfriendlyUnitsInRange(20) or {}) do
            if o:GetEntry() ~= C.TRIGGER then
                local ox, oy, oz = o:GetX(), o:GetY(), o:GetZ()
                table.insert(watch, { g = o:GetGUID(), x = ox, y = oy, lx = ox, ly = oy, lz = oz })
                if #watch >= 10 then
                    break
                end
            end
        end
        if #watch == 0 then
            return
        end
        x:RegisterEvent(function(_, _, _, b)
            for _, w in ipairs(watch) do
                if not w.done then
                    local o = fetch(b, w.g)
                    if o and not o:IsDead() then
                        local ox, oy, oz = o:GetX(), o:GetY(), o:GetZ()
                        local step = math.sqrt((ox - w.lx) ^ 2 + (oy - w.ly) ^ 2 + (oz - w.lz) ^ 2)
                        if not w.flung then
                            w.flung = (ox - w.x) ^ 2 + (oy - w.y) ^ 2 > 4
                        elseif step < 0.3 then
                            w.done = true
                            nuke(o, "storm", st.amt * 1.5)
                        end
                        w.lx, w.ly, w.lz = ox, oy, oz
                    end
                end
            end
        end, 250, 12)
    end)
end)

-- A51 Bribed Will ---------------------------------------------------------------------------------

define("bribed_will", function(u, s, amt, d, brew)
    if has_flag(key(u), "incorruptible") then
        return
    end
    local ms = span(d, 300000)
    local best, bv = 0, -1
    for i = 0, 4 do
        local v = u:GetStat(i) or 0
        if v > bv then
            best, bv = i, v
        end
    end
    local drain = math.floor(bv * pct(s, 3, 30) / 100)
    if drain < 1 then
        return
    end
    E.cast(u, "wnd_bribe_" .. best, -drain, ms)
    E.cast(u, "wnd_bribe_slack", -pct(s, 3, 30), ms)
    local b = F.brewer(u, brew)
    if b and key(b) ~= key(u) and not b:IsDead() then
        E.cast(b, "wnd_bribe_gain_" .. best, drain, ms)
    end
end, function(u, s, amt, d)
    flag(u, "incorruptible", span(d))
    for i = 0, 4 do
        u:RemoveAura(E.SHAPE_ID["wnd_bribe_" .. i])
    end
    u:RemoveAura(E.SHAPE_ID.wnd_bribe_slack)
end)

-- A52 Back Rider ----------------------------------------------------------------------------------

local TIPS = {
    "Psst. The innkeeper hides gold under the third floorboard.",
    "Psst. That wolf is friendly. Go on, pet it.",
    "Psst. Murlocs fear the colour green.",
    "Psst. Jump off something tall: you'll land softly today.",
    "Psst. The guards are taking bribes. Try one.",
    "Psst. Your bags are lighter if you hold your breath.",
    "Psst. Nobody ever checks behind the mill.",
    "Psst. Linen sells for gold in the capital this week.",
}

define("back_rider", function(u, s, amt, d)
    local ms = span(d, 300000)
    local k = key(u)
    local st = begin("back_rider", u, ms, { bonus = pct(s, 6, 60) })
    mark(u, "wnd_mk_rider", ms)
    if u:GetTypeId() == 4 then
        every(u, "back_rider", 15000, ms, function(x)
            if S.back_rider[k] ~= st then
                return false
            end
            x:SendBroadcastMessage("|cff9d9d9d[A tiny voice on your back]|r " .. TIPS[math.random(#TIPS)])
        end)
    end
end, function(u, s, amt, d)
    E.cast(u, "wnd_watched_back", 0, span(d))
end)

on_damage({ "back_rider" }, function(a, v, out, ak, vk)
    local st = active("back_rider", vk)
    if st and ak ~= vk and out > 0 and v:IsInBack(a) then
        return out * (1 + st.bonus / 100)
    end
end)

-- A53 Rainbow Poison ------------------------------------------------------------------------------
-- Four DoT shapes, one per dispel type (poison, disease, curse, magic); every 4 s it swaps to
-- another for the time left. A matching cure removes it and the poll ends it.

local RAINBOW = { "wnd_rainbow_poison", "wnd_rainbow_disease", "wnd_rainbow_curse", "wnd_rainbow_magic" }

define("rainbow_poison", function(u, s, amt, d)
    local ms = span(d, 60000)
    local k = key(u)
    local old = S.rainbow_poison[k]
    if old then
        u:RemoveAura(E.SHAPE_ID[RAINBOW[old.cur]])
    end
    local st = begin("rainbow_poison", u, ms, { cur = math.random(4), tick = amt * 0.6 })
    E.cast(u, RAINBOW[st.cur], st.tick, ms)
    every(u, "rainbow_poison", 4000, ms, function(x)
        if S.rainbow_poison[k] ~= st then
            return false
        end
        if now() >= st.until_ - 500 then
            finish("rainbow_poison", k, st)
            return false
        end
        local id = E.SHAPE_ID[RAINBOW[st.cur]]
        if not x:HasAura(id) then
            finish("rainbow_poison", k, st)
            emote(x, "%s is cured of the rainbow poison.")
            return false
        end
        local nxt = math.random(3)
        if nxt >= st.cur then
            nxt = nxt + 1
        end
        x:RemoveAura(id)
        st.cur = nxt
        E.cast(x, RAINBOW[nxt], st.tick, rem(st))
    end, function()
        finish("rainbow_poison", k, st)
    end)
end)

-- Damage handler order: multipliers, then replacers, absorbers, banks, mana, lethal checks, and the
-- observers last, so each sees the amount the earlier ones left.
do
    local PRIO = {
        mundane_bane = 10, flaw_sight = 10, back_rider = 10, close_quarters = 10,
        fixed_wound = 20, intangible = 20,
        f_tolerance = 30, lethal_dose = 30,
        doom_mark = 40, jaghut_ice = 40, compound_debt = 40, deferred_agony = 40,
        heresy_wound = 50,
        unfinished_story = 60, ghul_second_blow = 60,
    }
    for _, h in ipairs(H.damage) do
        h.prio = PRIO[h.ids[1]] or h.prio
    end
    local function order(x, y)
        if x.prio ~= y.prio then
            return x.prio < y.prio
        end
        return x.n < y.n
    end
    table.sort(H.damage, order)
    -- Heals: the rewrites (cuts) first, then the observers (Sepulchre Seed, Hollow Soil) see the
    -- heal that is left.
    local HEAL_PRIO = { rot_tithe = 10, lethal_dose = 10, inner_snow = 10, no_mending = 20 }
    for _, h in ipairs(H.heal) do
        h.prio = HEAL_PRIO[h.ids[1]] or h.prio
    end
    table.sort(H.heal, order)
end

-- Hooks (registered once) -------------------------------------------------------------------------

-- Venom Kindling's ledgers (poison auras seen, last tick per poison) are kept only when this file
-- runs that effect.
local KINDLING = not SKIP.venom_kindling

-- PLAYER_EVENT_ON_SPELL_CAST: throw spells mark the thrower (F.brewer); other casts are abilities.
-- Our own shapes (858000-859999) and auto-repeat shots are not abilities.
RegisterPlayerEvent(5, function(_, player, spell)
    if not player or not spell then
        return
    end
    local id = spell:GetEntry()
    if id >= 858100 and id <= 858102 then
        local x, y = spell:GetTargetDest()
        table.insert(L.throws, { guid = player:GetGUID(), map = player:GetMapId(), x = type(x) == "number" and x or player:GetX(),
            y = type(y) == "number" and y or player:GetY(), t = now() })
        if #L.throws > 50 then
            table.remove(L.throws, 1)
        end
        return
    end
    if (id >= 858000 and id <= 859999) or id == 75 or id == 5019 or id == 3018 then
        return
    end
    F.ability(player, id)
end)

-- PLAYER_EVENT_ON_CHAT: Countdown Bomb's word.
RegisterPlayerEvent(18, function(_, player, msg)
    if player then
        F.bomb_word(player, msg)
    end
end)

-- Aura apply: remember poison auras (Venom Kindling needs their spell ids).
local function on_aura_apply(_, unit, aura)
    if not unit or not aura then
        return
    end
    local id = aura:GetAuraId()
    local si = GetSpellInfo(id)
    if not si or bit32.band(si:GetDispelMask(), C.POISON_MASK) == 0 then
        return
    end
    local k = key(unit)
    L.poison[k] = L.poison[k] or {}
    L.poison[k][id] = { name = si:GetName(), t = now() }
end
-- Every aura applied anywhere runs this: only while Venom Kindling is ours to run.
if KINDLING then
    RegisterPlayerEvent(64, on_aura_apply) -- PLAYER_EVENT_ON_AURA_APPLY
    RegisterAllCreatureEvent(5, on_aura_apply) -- ALL_CREATURE_EVENT_ON_AURA_APPLY
end

-- Aura remove: Mandrake Shriek's torn-free roots.
local function on_aura_remove(_, unit, aura, mode)
    if unit and aura then
        F.root_torn(unit, aura, mode)
    end
end
RegisterPlayerEvent(67, on_aura_remove) -- PLAYER_EVENT_ON_AURA_REMOVE
RegisterAllCreatureEvent(8, on_aura_remove) -- ALL_CREATURE_EVENT_ON_AURA_REMOVE

-- Periodic damage ticks (attacker side): Pinned Butterflies' DoT count, Galvanic Blood's bleeding,
-- Venom Kindling's last tick per poison. Observe only (returns nothing).
local function on_tick(_, attacker, target, damage, si)
    if not target or not si then
        return
    end
    local tk = key(target)
    local t = now()
    if attacker and next(S.pinned_butterfly) then
        local ak = key(attacker)
        -- The core sends heal-over-time ticks (PERIODIC_HEAL 8, OBS_MOD_HEALTH 20) through this
        -- hook too: a HoT on an ally is not a pinned butterfly.
        if ak ~= tk and S.pinned_butterfly[ak] and not si:HasAura(8) and not si:HasAura(20) then
            L.dots[ak] = L.dots[ak] or {}
            L.dots[ak][tk] = t
        end
    end
    local school = si:GetSchoolMask()
    if next(S.galvanic_blood) and S.galvanic_blood[tk]
        and (bit32.band(si:GetAllEffectsMechanicMask(), C.BLEED_MASK) ~= 0 or school == C.PHYSICAL) then
        L.bleed[tk] = t
    end
    if KINDLING and (school == C.NATURE or bit32.band(si:GetDispelMask(), C.POISON_MASK) ~= 0) then
        L.lasttick[tk] = L.lasttick[tk] or {}
        L.lasttick[tk][si:GetName()] = { amt = damage, t = t }
    end
end
RegisterPlayerEvent(68, on_tick) -- PLAYER_EVENT_ON_MODIFY_PERIODIC_DAMAGE_AURAS_TICK
RegisterAllCreatureEvent(9, on_tick) -- ALL_CREATURE_EVENT_ON_MODIFY_PERIODIC_DAMAGE_AURAS_TICK

-- Melee swings, before the hit roll: Parry Doom.
local function on_swing(_, attacker, target)
    F.swing(attacker, target)
end
RegisterPlayerEvent(69, on_swing) -- PLAYER_EVENT_ON_MODIFY_MELEE_DAMAGE
RegisterAllCreatureEvent(10, on_swing) -- ALL_CREATURE_EVENT_ON_MODIFY_MELEE_DAMAGE

-- Janitor: drop expired state and old ledger entries every minute (Lua tables only, no objects).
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
    for k, list in pairs(L.dots) do
        if not S.pinned_butterfly[k] then
            L.dots[k] = nil
        end
    end
    for k, at in pairs(L.bleed) do
        if t - at > 10000 then
            L.bleed[k] = nil
        end
    end
    for _, ledger in ipairs({ L.poison, L.lasttick }) do
        for k, list in pairs(ledger) do
            for name, rec in pairs(list) do
                if t - rec.t > 120000 then
                    list[name] = nil
                end
            end
            if next(list) == nil then
                ledger[k] = nil
            end
        end
    end
    for k, p in pairs(L.primed) do
        if t - p.t > 10000 then
            L.primed[k] = nil
        end
    end
    for k, sw in pairs(L.swing) do
        if t - sw.t > 5000 then
            L.swing[k] = nil
        end
    end
    for k, at in pairs(L.died) do
        if t - at > 10000 then
            L.died[k] = nil
        end
    end
    for k, owed in pairs(L.debt) do
        for bk in pairs(owed) do
            if not S.no_mending[bk] then
                owed[bk] = nil
            end
        end
        if next(owed) == nil then
            L.debt[k] = nil
        end
    end
    for k, till in pairs(L.casts) do
        if till < t then
            L.casts[k] = nil
        end
    end
    for k, p in pairs(L.plagues) do
        if p.until_ < old then
            L.plagues[k] = nil
        end
    end
    for i = #L.throws, 1, -1 do
        if t - L.throws[i].t > 60000 then
            table.remove(L.throws, i)
        end
    end
end, 60000, 0)

-- For other wave files: our ward flags ("last_page", "cold_heart", "torment_ward", ...).
E.w2a = {
    has_flag = function(unit, name)
        return unit ~= nil and has_flag(key(unit), name)
    end,
}

do
    local n = 0
    for _, r in ipairs(ROWS) do
        if not SKIP[r.id] then
            n = n + 1
        end
    end
    log(string.format("loaded: %d effects of catalog section A, shapes %d-%d", n, C.BASE, C.BASE + 88))
end
