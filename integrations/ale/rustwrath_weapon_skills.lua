--[=[
RustWrath: weapon skills and attunements, core. ALE (Eluna) Lua, live: no core rebuild.

Design: docs/superpowers/specs/2026-12-09-weapon-skills-attunements-design.md.

This file is the data, the formulas and the rolls. The Souls hit path, skill messages, stones, the
stone-lore NPC and the client build on it. No database: the tables are plain Lua data.

Globals:
  RUSTWRATH_WEAPON_SKILLS = W
    W.ATTUNEMENTS[id] = { key, name, school, stats, kind, desc }   school: SpellSchool or nil
    W.SKILLS[id]      = { key, name, kind, groups, clip, cd_ms, desc, mv, stance, area, element,
                          buff, ... }
    W.expected_stat(level), W.attune_split(player, id), W.skill_cost(max_mana, level),
    W.mana_bonus(spent), W.fits(skill_id, group), W.roll_skill(group, named), W.roll_attunement()
    W.STONE_POOLS["skill:<id>" | "attunement:<id>"] = { types = {creature types}, text }
    W.recent_promoted_kill[player guid low] = os.time() of a promoted kill (filled by the stones)
    W.status[target guid key] = { blood, poison, at }   blood and poison counters
    W.status_hit(player, unit, attunement_id, cap, add) after each landed hit: counts, bursts
                                                        blood, starts the poison DoT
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
-- share of the roll as `school`, optional burn (dot_ms) and slow. buff (no hit window): duration,
-- damage_pct, stance_pct (extra stance damage on heavy hits), guard_pct (change to the guard's
-- stamina cost, -50 = half), poise_pct, holy_share of each hit, heal_pct of max health per hit.
-- Other keys: counter (counts as a counter hit), blood / poison (counter added per target hit),
-- knockdown (on a broken stance).
W.SKILLS = {
    [1] = { key = "leaping-strike", name = "Leaping Strike", kind = "common",
        groups = set(ALL_MELEE), clip = "JumpHeavy", cd_ms = 8000, mv = 1.6, stance = 1.5,
        desc = "Leap onto the target with a heavy blow and break its stance." },
    [2] = { key = "whirlwind", name = "Whirlwind", kind = "common",
        groups = set(BLADES, { "poles", "axe-2h", "blunt-2h" }), clip = "Heavy2Charge",
        cd_ms = 10000, mv = 1.2, stance = 1, area = { 5, 360 },
        desc = "Spin and strike everything within 5 yards." },
    [3] = { key = "bulwark", name = "Bulwark", kind = "common", groups = set(ALL_MELEE),
        clip = "GuardCounter", cd_ms = 20000, mv = 0, stance = 1,
        buff = { ms = 6000, guard_pct = -50, poise_pct = 50 },
        desc = "Brace for 6 seconds: guarding costs half the stamina and poise is up 50%." },
    [4] = { key = "war-cry", name = "War Cry", kind = "common", groups = set(ALL_MELEE),
        clip = "GuardCounter", cd_ms = 25000, mv = 0, stance = 1,
        buff = { ms = 10000, damage_pct = 15, stance_pct = 25 },
        desc = "For 10 seconds, deal 15% more damage; heavy hits break stance 25% harder." },
    [5] = { key = "lunge", name = "Lunge", kind = "common",
        groups = set({ "blades-1h", "poles", "dagger" }), clip = "RollAttack", cd_ms = 8000,
        mv = 1.4, stance = 1, counter = true,
        desc = "A quick thrust that counts as a counter hit." },
    [6] = { key = "flame-slash", name = "Flame Slash", kind = "named",
        groups = set(BLADES, AXES), clip = "Heavy1Charge", cd_ms = 12000, mv = 1, stance = 1,
        area = { 4, 90 },
        element = { school = SCHOOL_FIRE, share = 1.0, dot_ms = 6000 },
        desc = "A fiery sweep: +100% of the roll as fire to a 4 yard cone, then a 6 second burn." },
    [7] = { key = "frost-lunge", name = "Frost Lunge", kind = "named",
        groups = set({ "poles", "blades-1h" }), clip = "RollAttack", cd_ms = 12000, mv = 1,
        stance = 1,
        element = { school = SCHOOL_FROST, share = 0.8, slow_pct = 40, slow_ms = 4000 },
        desc = "A freezing thrust: +80% frost and the target is slowed 40% for 4 seconds." },
    [8] = { key = "thunder-leap", name = "Thunder Leap", kind = "named", groups = set(ALL_MELEE),
        clip = "JumpHeavy", cd_ms = 14000, mv = 1, stance = 1, area = { 6, 360 },
        element = { school = SCHOOL_NATURE, share = 0.9 },
        desc = "Land in a 6 yard ring of lightning: +90% nature." },
    [9] = { key = "bloodletting", name = "Bloodletting", kind = "named",
        groups = set(BLADES, { "dagger", "fists" }, AXES), clip = "BackstepAttack",
        cd_ms = 10000, mv = 1, stance = 1, blood = 3,
        desc = "Open the wound: +3 blood counter on each target hit." },
    [10] = { key = "sacred-blade", name = "Sacred Blade", kind = "named", groups = set(ALL_MELEE),
        clip = "GuardCounter", cd_ms = 30000, mv = 0, stance = 1,
        buff = { ms = 15000, holy_share = 0.20, heal_pct = 2 },
        desc = "For 15 seconds, +20% of each hit as holy and heal 2% max health per hit." },
    [11] = { key = "venom-sweep", name = "Venom Sweep", kind = "named",
        groups = set({ "poles", "fists" }), clip = "Heavy2Charge", cd_ms = 12000, mv = 1,
        stance = 1, area = { 4, 360 }, poison = 3,
        desc = "Sweep within 4 yards, +3 poison counter on each target." },
    [12] = { key = "earthshaker", name = "Earthshaker", kind = "named",
        groups = set({ "blunt-2h", "mace-1h", "axe-2h" }), clip = "JumpHeavy", cd_ms = 16000,
        mv = 1.3, stance = 2.0, area = { 8, 360 }, knockdown = true,
        desc = "Slam an 8 yard ring: stance damage doubled, knockdown on a broken stance." },
    [13] = { key = "charging-rush", name = "Charging Rush", kind = "named",
        groups = set({ "blades-1h", "axe-1h", "mace-1h", "dagger", "held-offhand" }),
        clip = "RunHeavy", cd_ms = 10000, mv = 1.5, stance = 1.75,
        desc = "Charge into the target with a heavy blow and +75% stance damage." },
}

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
}

-- Promoted-kill times (os.time seconds) by player guid low; the stones script fills it.
W.recent_promoted_kill = {}
local NAMED_WINDOW_S = 120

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

-- Returns the physical multiplier, the elemental share of the hit and its school (nil: physical).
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
        return 1, 0.30 + 0.15 * r, a.school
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

rw_weapon_traits_on_roll = rw_weapon_traits_on_roll or {}
rw_weapon_traits_on_roll.weapon_skills = function(player, item, row, origin)
    local group = rw_weapon_group and rw_weapon_group(item)
    if not group then return end
    local named = false
    if player and player.GetGUIDLow then
        local t = W.recent_promoted_kill[player:GetGUIDLow()]
        named = t ~= nil and os.time() - t <= NAMED_WINDOW_S
    end
    row.skill = W.roll_skill(group, named)
    row.attunement = W.roll_attunement()
end

RUSTWRATH_WEAPON_SKILLS = W
