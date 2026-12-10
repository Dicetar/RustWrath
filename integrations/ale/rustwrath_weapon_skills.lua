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
    W.K                                   tuning: drop chances, the named window, the traits miss cache
    W.recent_promoted_kill[player guid low] = os.time() of a boss-tier kill; the first weapon
                                          looted within K.NAMED_WINDOW_S rolls a named skill
    W.traits_of(item)                     a weapon's traits row for every hit: group first, misses cached
    W.area_target(player, unit)           whether an area skill may add the unit itself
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
        element = { school = SCHOOL_FROST, share = 0.8, slow_pct = 60, slow_ms = 4000 },
        desc = "A freezing thrust: +80% frost and the target is slowed 60% for 4 seconds." },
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
        desc = "For 15 seconds, +20% of each hit as holy and heal 2% max health per swing." },
    [11] = { key = "venom-sweep", name = "Venom Sweep", kind = "named",
        groups = set({ "poles", "fists" }), clip = "Heavy2Charge", cd_ms = 12000, mv = 1,
        stance = 1, area = { 4, 360 }, poison = 3,
        desc = "Sweep within 4 yards, +3 poison counter on each target." },
    [12] = { key = "earthshaker", name = "Earthshaker", kind = "named",
        groups = set({ "blunt-2h", "mace-1h", "axe-2h" }), clip = "JumpHeavy", cd_ms = 16000,
        mv = 1.3, stance = 2.0, area = { 8, 360 },
        desc = "Slam an 8 yard ring: stance damage doubled, so it breaks stance hard." },
    [13] = { key = "charging-rush", name = "Charging Rush", kind = "named",
        groups = set({ "blades-1h", "axe-1h", "mace-1h", "dagger", "held-offhand" }),
        clip = "RunHeavy", cd_ms = 10000, mv = 1.5, stance = 1.75,
        desc = "Charge into the target with a heavy blow and +75% stance damage." },
}

-- The Elden Ring Ash of War each skill plays (SwordArtsParam id; design
-- docs/superpowers/specs/2026-12-10-ash-of-war-animations-design.md). A kit built by
-- scripts/import-kits.ps1 after scripts/er-skill-arts.py carries it as the action `Skill<art>`;
-- the client plays that when its kit has it and the skill's `clip` otherwise. The pose skills
-- (Bulwark, War Cry, Sacred Blade) keep their brace. Picks are by look, tune freely (live).
W.SKILL_ARTS = {
    [1] = 100,  -- Leaping Strike: Lion's Claw, the forward flip and slam
    [2] = 103,  -- Whirlwind: Spinning Slash
    [5] = 101,  -- Lunge: Impaling Thrust
    [6] = 117,  -- Flame Slash: the torch's flame sweep
    [7] = 101,  -- Frost Lunge: Impaling Thrust
    [8] = 100,  -- Thunder Leap: Lion's Claw
    [9] = 110,  -- Bloodletting: Wild Strikes
    [11] = 103, -- Venom Sweep: Spinning Slash
    [12] = 113, -- Earthshaker: the colossal weapon's skill
    [13] = 172, -- Charging Rush: a running charge (estimate: Charge Forth)
}

-- The clips the client tries for a skill, first found in its kit wins: the Ash of War, then the
-- borrowed kit clip.
function W.skill_clips(id)
    local s, art = W.SKILLS[id], W.SKILL_ARTS[id]
    if not s then return nil end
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
    DROP_BOSS = 0.25,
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
-- An elemental attunement's share gains the `attune_<id>` charm's points.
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
        local share = 0.30 + 0.15 * r + charm(player, "attune_" .. id) / 100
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
W.POWER_MANA = 0
W.SKILL_REACH_SLACK = 1.5     -- a reported unit may stand this far past the reach
W.BURN_SHARE = 0.10           -- a burn deals this share of the skill's element each tick...
W.BURN_TICK_MS = 1000         -- ...this often, for the element's dot_ms
W.SLOW_AURA = 31589           -- stock Slow (60 %, 15 s); removed after the skill's slow_ms
W.NO_TEXT = { mana = "Not enough mana", cooldown = "Not ready yet",
    weapon = "That weapon has no such skill", busy = "Not ready yet" }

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
    local now = now_ms()
    local pending = state.skill
    if pending and not pending.hit and now - pending.at <= K.SKILL_HIT_WINDOW_MS then
        return refuse(player, A, id, "busy")
    end
    local low = player:GetGUIDLow()
    local cds = W.cooldowns[low]
    if cds and (cds[id] or 0) > now then return refuse(player, A, id, "cooldown") end
    local cost = 0
    local max = player:GetMaxPower(W.POWER_MANA) or 0
    if max > 0 then
        cost = math.floor(W.skill_cost(max, player:GetLevel())
            * math.max(0, 1 - charm(player, "skill_cost") / 100))
        local have = player:GetPower(W.POWER_MANA) or 0
        if have < cost then return refuse(player, A, id, "mana") end
        player:SetPower(have - cost, W.POWER_MANA)
    end
    local cd = math.floor(skill.cd_ms * math.max(0, 1 - charm(player, "skill_cooldown") / 100))
    cds = cds or {}
    W.cooldowns[low] = cds
    cds[id] = now + cd
    if skill.buff then
        apply_buff(player, S, id, skill.buff, now)
    else
        state.skill = { id = id, guid = item:GetGUIDLow(), hand = hand, spent = cost, at = now,
            hit = false }
    end
    A.send(player, string.format("SKILL\t%d\tOK\t%d", id, cd))
    trace("%s (%d) started by %d: %d mana, %d ms cooldown", skill.name, id, low, cost, cd)
end

-- A burn: `per` of the element's school each tick for the element's dot_ms. The player and the
-- target are found again by guid each tick; status damage, so it takes no riposte window.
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

-- A slow: the stock Slow aura on the target, removed after `ms` (a reload leaves it to its own
-- 15 s).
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
    local uguid, map_id, instance = unit:GetGUID(), unit:GetMapId(), unit:GetInstanceId()
    CreateLuaEvent(function()
        local map = GetMapById(map_id, instance)
        local u = map and map:GetWorldObject(uguid)
        if u then u:RemoveAura(W.SLOW_AURA) end
    end, ms, 1)
end

-- Whether an area skill may add `u` itself (Ruling K): alive, no critter or totem, and hostile to
-- the player or already in combat (a neutral creature minding its own business is left alone).
local CREATURE_CRITTER, CREATURE_TOTEM = 8, 11
function W.area_target(player, u)
    if not u:IsAlive() then return false end
    local ctype = u.GetCreatureType and u:GetCreatureType() or nil
    if ctype == CREATURE_CRITTER or ctype == CREATURE_TOTEM then return false end
    if not player:IsHostileTo(u) and not u:IsInCombat() then return false end
    return true
end

-- SKILL_HIT <id> <guid,...> <hands>: one hit per started skill, inside the window, with the same
-- weapon still in that hand. Reported units count within the reach (the skill's radius if
-- larger) plus slack and inside its arc; an area skill adds the unfriendly units in its area
-- itself (W.area_target) and has no target cap. A heal buff (Sacred Blade) heals once per swing.
function W.on_hit(player, state, fields)
    local A, S = souls_api()
    if not A then return end
    local K = A.K
    local id = tonumber(fields[2])
    local s = state.skill
    local now = now_ms()
    if not s or s.id ~= id or s.hit or now - s.at > K.SKILL_HIT_WINDOW_MS then return end
    s.hit = true
    local skill = W.SKILLS[id]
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
    local around = player:GetUnfriendlyUnitsInRange(math.max(K.HIT_REACH_YARDS, radius + 2)) or {}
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
        for _, u in ipairs(around) do
            local k = tostring(u:GetGUID())
            if not seen[k] and W.area_target(player, u) and A.centre_distance(player, u) <= radius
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
    local roll = A.weapon_roll(player, off)
    local bonus = W.mana_bonus(s.spent or 0)
    local managed = A.managed()
    local as_skill = { stance = skill.stance, element = skill.element, blood = skill.blood,
        poison = skill.poison }
    local e = skill.element
    local heal = 0
    for i, u in ipairs(units) do
        local k = tostring(u:GetGUID())
        local m = managed[k]
        local riposte = m and m.parried_until and now < m.parried_until or false
        local counter = (skill.counter or (m and m.strike)) and K.COUNTER_BONUS or 1
        local attack = roll * skill.mv * grip * bonus * counter
            * (riposte and K.RIPOSTE_MULTIPLIER or 1)
        if m and m.broken_until and now < m.broken_until then
            attack = attack * K.BROKEN_MULTIPLIER
        end
        local note = K.TRACE and string.format("skill %s on %s: roll %.1f x mv %.2f x grip %.2f x mana %.4f x counter %.2f%s = %.1f",
            skill.key, k, roll, skill.mv, grip, bonus, counter, riposte and " x riposte" or "", attack) or nil
        local _, _, _, healed = S.land_attack(player, state, u, attack, { off = off, procs = true,
            share = share[i], stance_mv = skill.mv, riposte = riposte, note = note, skill = as_skill })
        heal = math.max(heal, tonumber(healed) or 0)
        if e and u:IsAlive() then
            if e.dot_ms then
                start_burn(player, u, math.floor(math.floor(attack * (e.share or 0) * share[i])
                    * W.BURN_SHARE), e)
            end
            if e.slow_ms then start_slow(player, u, e.slow_ms) end
        end
    end
    if heal > 0 and A.heal_swing then A.heal_swing(player, heal) end
    A.unhide(player, state, true)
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
        local pose = (s.buff and s.mv == 0) and "1" or "0"
        rw_native_send_row(player, "weapon_skill", id, { { "name", s.name }, { "clip", W.skill_clips(id) },
            { "cd", s.cd_ms }, { "desc", s.desc }, { "kind", s.kind }, { "pose", pose } })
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
    if W.give_named_stone(player, kind, id) then
        local name = kind == "skill" and W.SKILLS[id].name or W.ATTUNEMENTS[id].name
        player:SendBroadcastMessage("You found a " .. name .. " "
            .. (kind == "skill" and "Skill" or "Attunement") .. " Stone.")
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
local S_HAND, S_OPTION, S_CONFIRM, S_CANCEL = 1, 2, 3, 4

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

local function show_hands(player)
    player:GossipClearMenu()
    for _, hand in ipairs({ { SLOT_MAIN, "Main hand" }, { SLOT_OFF, "Off hand" } }) do
        local item = hand_weapon(player, hand[1])
        if item then
            player:GossipMenuAddItem(3, string.format("%s: %s", hand[2], item:GetName()), S_HAND, hand[1])
        end
    end
    player:GossipMenuAddItem(0, "Close", S_CANCEL, 0)
    player:GossipSendMenu(NPC_TEXT, player, MENU_ID)
end

local function show_options(player, p)
    player:GossipClearMenu()
    if p.kind == "skill" then
        for id = 1, #W.SKILLS do
            local s = W.SKILLS[id]
            if s.kind == "common" and W.fits(id, p.group) then
                player:GossipMenuAddItem(3, s.name .. ": " .. s.desc, S_OPTION, id)
            end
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
    show_hands(player)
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
    if sender == S_HAND then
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

-- "skill:9" <-> gossip intid: a skill id as is, an attunement id + 100.
local function pool_code(kind, id) return kind == "skill" and id or 100 + id end
local function pool_key(code)
    if code > 100 then return "attunement:" .. (code - 100), "attunement", code - 100 end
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

local function lore_ask(player, npc)
    player:GossipClearMenu()
    for id = 1, #W.SKILLS do
        if W.SKILLS[id].kind == "named" then
            player:GossipMenuAddItem(0, W.SKILLS[id].name .. " (skill)", L_POOL, pool_code("skill", id))
        end
    end
    for id = 1, 10 do
        if W.ATTUNEMENTS[id].kind == "named" then
            player:GossipMenuAddItem(0, W.ATTUNEMENTS[id].name .. " (attunement)", L_POOL, pool_code("attunement", id))
        end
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
    if sender == L_ASK then return lore_ask(player, npc) end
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

RegisterPlayerEvent(EV_LOGOUT, function(_, player)
    PENDING[player:GetGUIDLow()] = nil
    LORE[player:GetGUIDLow()] = nil
end)
if type(RegisterItemEvent) == "function" then
    -- A second after load, so the rw_native bridge is there to load the item rows live.
    CreateLuaEvent(guarded("stones", start_stones), 1000, 1)
end

RUSTWRATH_WEAPON_SKILLS = W
