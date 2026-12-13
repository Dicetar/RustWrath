-- Mock-world test for the weapon skill verbs (Task 3 of the weapon skills plan): SKILL_START checks
-- the hand's skill, the cooldown and the mana and spends it; SKILL_HIT lands one skill hit through
-- rustwrath_souls.lua's land_attack; buff skills apply at once.
-- Run:  python run_lua_test.py weapon_skills_play_test.lua ../rustwrath_souls.lua </dev/null
-- The mock world is souls_attune_test.lua's, with positions. This test loads
-- rustwrath_weapon_skills.lua itself, after the souls script.
local EVENTS = {}
local NOW = 100000
local LOG = {}
setmetatable(_G, { __index = function(_, name)
    if name == "RWSouls" or name == "RustWrathCharms" then return nil end
    if name:match("^[A-Z]") then return function() end end
end })
function PrintInfo(s) LOG[#LOG + 1] = s end
function GetCurrTime() return NOW end
function RegisterServerEvent(ev, fn) EVENTS["s" .. ev] = fn end
function RegisterPlayerEvent(ev, fn) EVENTS["p" .. ev] = fn end
function RegisterPacketEvent() end
local LUA_EVENTS = {}
function CreateLuaEvent(fn, ms, times)
    if times == 1 and ms == 1000 and not EVENTS.loaded then
        EVENTS.once = EVENTS.once or {}
        table.insert(EVENTS.once, fn)
    elseif times and times >= 1 then
        LUA_EVENTS[#LUA_EVENTS + 1] = { fn = fn, ms = ms, times = times }
    end
    return #LUA_EVENTS
end
function GetPlayerByGUID() return _G.__player end
function WorldDBQuery(sql)
    if sql:find("COLUMN_NAME") then
        local cols, i = { "ID", "Name_Lang_enUS", "Effect_1", "AttributesEx3" }, 1
        return { GetString = function() return cols[i] end,
            NextRow = function() i = i + 1; return cols[i] ~= nil end }
    end
    return nil
end
local LOADED = {}
function GetSpellInfo(id) return LOADED[id] end
function rw_native_apply(table_name, id) LOADED[id] = { id = id }; return true, {} end

local ROWS = {}
function rw_weapon_traits(guid) return ROWS[guid] end

local function object(methods)
    return setmetatable(methods, { __index = function(_, name)
        return function() return nil end
    end })
end

local function weapon(sub, guid)
    return object({ GetClass = function() return 2 end, GetSubClass = function() return sub end,
        GetInventoryType = function() return 13 end, GetEnchantmentId = function() return 0 end,
        GetGUIDLow = function() return guid end })
end

-- Units by guid, at (x, y); the player stands at (0, 0) facing +x (orientation 0).
local REMOVED = {}
local function unit(guid, x, y, extra)
    local u = {
        GetGUID = function() return guid end, IsAlive = function() return true end,
        GetFloatValue = function() return 1.5 end, GetX = function() return x end, GetY = function() return y end,
        GetLevel = function() return 1 end, GetEntry = function() return 1 end,
        GetUInt32Value = function() return 0 end,
        GetHealth = function() return 100000 end, GetMaxHealth = function() return 100000 end,
        ToPlayer = function() return nil end, GetTypeId = function() return 3 end,
        IsInWorld = function() return true end, GetMapId = function() return 0 end,
        GetInstanceId = function() return 0 end,
        RemoveAura = function(self, id) REMOVED[#REMOVED + 1] = { guid = guid, id = id } end,
        GetDistance = function(self, o)
            local dx, dy = x - o:GetX(), y - o:GetY()
            return math.sqrt(dx * dx + dy * dy) - 3
        end,
    }
    for name, v in pairs(extra or {}) do u[name] = v end
    return object(u)
end
local FRONT = unit(777, 1, 0)      -- in reach, in front
local FAR = unit(778, 30, 0)       -- 30 yd away
local BEHIND = unit(779, -3, 0)    -- 3 yd behind
local UNITS = { FRONT, FAR, BEHIND }
local BY_GUID = { [777] = FRONT, [778] = FAR, [779] = BEHIND }
local function dist(a, b)
    local dx, dy = a:GetX() - b:GetX(), a:GetY() - b:GetY()
    return math.sqrt(dx * dx + dy * dy)
end
local MAP = object({ GetWorldObject = function(_, guid) return BY_GUID[guid] end })
function GetMapById() return MAP end

local FIELDS = { [6 + 0x40] = 100, [6 + 0x41] = 100, [6 + 0x42] = 40, [6 + 0x43] = 40,
    [6 + 0x8E + 0x372] = 0, [6 + 0x8E + 0x371] = 0, [6 + 0x8E + 0x373] = 0,
    [6 + 0x7B] = 200, [6 + 0x7C] = 200, [6 + 0x38] = 2000, [6 + 0x39] = 2000, [6 + 0x3A] = 2000 }
local SLOTS = { [15] = weapon(7, 501), [16] = weapon(15, 502) }
local CASTS, DEALT, REPLIES, NOTES, AURAS = {}, {}, {}, {}, {}
POWER0, MAXPOWER0, HEALTH = 900, 900, 5000
local player
player = object({
    GetGUID = function() return 42 end, GetGUIDLow = function() return 42 end,
    GetEquippedItemBySlot = function(_, slot) return SLOTS[slot] end,
    GetFloatValue = function(_, f) return FIELDS[f] or 1.5 end,
    GetUInt32Value = function() return 2000 end,
    -- A unit is hostile unless built with hostile = false (a neutral creature). ALE has no
    -- IsHostileTo method: hostility is the range search's (GetCreaturesInRange(r, 0, 1, 1)).
    GetCreaturesInRange = function(_, range, entry, hostile, dead)
        assert(entry == 0 and hostile == 1 and dead == 1, "a hostile, living search")
        local out = {}
        for _, u in ipairs(UNITS) do
            if u.hostile ~= false and dist(player, u) <= range then out[#out + 1] = u end
        end
        return out
    end,
    GetUnfriendlyUnitsInRange = function(_, range)
        local out = {}
        for _, u in ipairs(UNITS) do
            if dist(player, u) <= range then out[#out + 1] = u end
        end
        return out
    end,
    GetDistance = function(self, u) return dist(self, u) end,
    GetX = function() return 0 end, GetY = function() return 0 end, GetZ = function() return 0 end,
    GetO = function() return 0 end,
    GetAngle = function(_, u) return math.atan(u:GetY(), u:GetX()) % (2 * math.pi) end,
    GetLevel = function() return 80 end, GetPowerType = function() return 1 end,
    GetPower = function(_, t) assert(t == 0, "mana"); return POWER0 end,
    GetMaxPower = function(_, t) assert(t == 0, "mana"); return MAXPOWER0 end,
    SetPower = function(_, amount, t) assert(t == 0, "SetPower(amount, 0)"); POWER0 = amount end,
    GetHealth = function() return HEALTH end, GetMaxHealth = function() return 10000 end,
    SetHealth = function(_, v) HEALTH = v end,
    GetStat = function() return 0 end,
    IsCasting = function() return false end, ToPlayer = function(self) return self end,
    IsAlive = function() return true end, IsInWorld = function() return true end,
    IsInCombat = function() return false end, IsMounted = function() return false end,
    GetSpeed = function() return 7 end, GetClass = function() return 1 end,
    IsMoving = function() return false end, IsWithinLoS = function() return true end,
    GetTypeId = function() return 4 end, GetMapId = function() return 0 end,
    GetInstanceId = function() return 0 end,
    SendAddonMessage = function(_, _, text) REPLIES[#REPLIES + 1] = text end,
    SendNotification = function(_, text) NOTES[#NOTES + 1] = text end,
    AddAura = function(_, id, target) AURAS[#AURAS + 1] = { id = id, guid = target:GetGUID() } end,
    GetMap = function() return MAP end,
    GetPlayersInRange = function() return {} end, GetCurrentSpell = function() return nil end,
    CastCustomSpell = function(_, target, spell, _, damage)
        CASTS[#CASTS + 1] = { spell = spell, damage = damage, guid = target:GetGUID() }
        EVENTS.p66(66, _G.__player, target, damage)
    end,
    DealDamage = function(_, target, damage, durability, school)
        EVENTS.p66(66, _G.__player, target, damage)
        DEALT[#DEALT + 1] = { damage = damage, durability = durability, school = school, guid = target:GetGUID() }
    end,
})
_G.__player = player
player.SoulsMeleeHit = false
for _, name in ipairs({ "SetRWSoulsTuning", "GetRWSoulsStamina", "StartRWSoulsRoll",
        "InRWSoulsIFrames", "ValidateRWSoulsHit", "TakeRWSoulsHit" }) do
    player[name] = false
end

local SOULS = arg and arg[1] or "../rustwrath_souls.lua"
dofile(SOULS)
dofile((SOULS:gsub("rustwrath_souls%.lua$", "rustwrath_weapon_skills.lua")))
for _, fn in ipairs(EVENTS.once or {}) do fn() end
EVENTS.loaded = true
LUA_EVENTS = {}
local W = RUSTWRATH_WEAPON_SKILLS
assert(type(W) == "table", "weapon skills loaded")
assert(W.COOLDOWNS == false, "no skill cooldowns by default (owner 2026-12-10)")
W.COOLDOWNS = true   -- the cooldown path stays tested; the no-cooldown default is checked below

local on_addon = EVENTS["s" .. 30]
local src = io.open(SOULS):read("*a")
local PREFIX = src:match('K%.PREFIX%s*=%s*"([^"]+)"')
local K_WHISPER = tonumber(src:match("K%.CHAT_MSG_WHISPER%s*=%s*(%d+)"))
local function send(text) return on_addon(30, player, K_WHISPER, PREFIX, text, player) end
send("MODE\t1")

local souls
for i = 1, 200 do
    local name, value = debug.getupvalue(on_addon, i)
    if not name then break end
    if name == "souls" then souls = value end
end
assert(type(souls) == "table", "on_addon's souls table found")
local state = souls["42"]
assert(state, "the player is in Souls mode")

local function last_reply()
    for i = #REPLIES, 1, -1 do
        if REPLIES[i]:match("^SKILL\t") then return REPLIES[i] end
    end
end
local function reset()
    CASTS, DEALT, REPLIES, NOTES, AURAS = {}, {}, {}, {}, {}
end
local function count(list, pred)
    local n = 0
    for _, v in ipairs(list) do if pred(v) then n = n + 1 end end
    return n
end
local function find(list, pred)
    for _, v in ipairs(list) do if pred(v) then return v end end
end
local function fresh()
    NOW = NOW + 60000
    W.cooldowns, W.buffs = {}, {}
    state.skill = nil
    POWER0, MAXPOWER0 = 900, 900
    reset()
end

-- What a press costs at 900 mana and level 80 (89 for a plain Ash), and its motion value.
local function cost(id) return math.floor(W.skill_cost(900, 80) * (W.SKILLS[id].cost_scale or 1)) end
local function mv(id) return W.SKILLS[id].mv end
local COST1, MV1 = cost(1), mv(1)
assert(W.skill_cost(900, 80) == 89 and COST1 == math.floor(89 * 20 / 14), "Leaping Strike costs its 20 FP")
for id, s in ipairs(W.SKILLS) do
    assert((s.cost_scale or 1) >= W.FP_LEAST or s.parry, "only a parry is near free: " .. id)
end
-- Run every timer now pending, and those they start.
local function run_events()
    local i = 1
    while LUA_EVENTS[i] do
        LUA_EVENTS[i].fn()
        i = i + 1
    end
end
local function landed(guid)
    return count(CASTS, function(c) return c.guid == guid end)
        + count(DEALT, function(d) return d.guid == guid and not d.school end)
end

-- Exported for W.
assert(type(RUSTWRATH_SOULS.skill_api) == "table", "skill_api exported")
for _, name in ipairs({ "send", "weapon_roll", "shares", "cleave_of", "melee_reach",
        "two_handing_one_hander", "managed" }) do
    assert(RUSTWRATH_SOULS.skill_api[name], "skill_api." .. name)
end

-- Free when max mana is 0.
ROWS[501] = { skill = 1, attunement = 0 }
fresh()
MAXPOWER0, POWER0 = 0, 0
send("SKILL_START\t1\tmain")
assert(last_reply() == "SKILL\t1\tOK\t8000", "free start: " .. tostring(last_reply()))
assert(POWER0 == 0 and state.skill and state.skill.spent == 0, "nothing spent")

-- Costs its share of mana at max 900, level 80.
fresh()
send("SKILL_START\t1\tmain")
assert(last_reply() == "SKILL\t1\tOK\t8000", "start: " .. tostring(last_reply()))
assert(POWER0 == 900 - COST1, "spent: " .. POWER0)
assert(state.skill.id == 1 and state.skill.guid == 501 and state.skill.hand == "main"
    and state.skill.spent == COST1 and state.skill.at == NOW and state.skill.hit == false, "state.skill")

-- A second start inside the cooldown: NO cooldown, no spend.
state.skill.hit = true
NOW = NOW + 4000
send("SKILL_START\t1\tmain")
assert(last_reply() == "SKILL\t1\tNO\tcooldown", "cooldown: " .. tostring(last_reply()))
assert(POWER0 == 900 - COST1, "no spend on cooldown")
assert(NOTES[#NOTES] == "Not ready yet", "cooldown notification: " .. tostring(NOTES[#NOTES]))

-- The cooldown survives a weapon swap: another weapon with skill 1 is still cooling down.
SLOTS[15] = weapon(7, 601)
ROWS[601] = { skill = 1 }
send("SKILL_START\t1\tmain")
assert(last_reply() == "SKILL\t1\tNO\tcooldown", "cooldown survives the swap")
SLOTS[15] = weapon(7, 501)

-- Not enough mana (power 10): NO mana, no spend, no state.skill.
fresh()
POWER0 = 10
send("SKILL_START\t1\tmain")
assert(last_reply() == "SKILL\t1\tNO\tmana", "mana: " .. tostring(last_reply()))
assert(POWER0 == 10 and state.skill == nil, "no spend, no state")
assert(NOTES[#NOTES] == "Not enough mana", "mana notification")
assert(W.cooldowns[42] == nil or W.cooldowns[42][1] == nil, "no cooldown started")

-- The weapon's skill is 2: START 1 is refused.
fresh()
ROWS[501] = { skill = 2 }
send("SKILL_START\t1\tmain")
assert(last_reply() == "SKILL\t1\tNO\tweapon", "weapon: " .. tostring(last_reply()))
assert(POWER0 == 900, "no spend")
-- An unknown skill id, and an empty hand.
send("SKILL_START\t99\tmain")
assert(last_reply() == "SKILL\t99\tNO\tweapon", "unknown skill")
SLOTS[16] = nil
send("SKILL_START\t2\toff")
assert(last_reply() == "SKILL\t2\tNO\tweapon", "empty off hand")
SLOTS[16] = weapon(15, 502)

-- Leaping Strike: roll 100 x its mv x the mana bonus; one SKILL_HIT per start.
fresh()
ROWS[501] = { skill = 1 }
send("SKILL_START\t1\tmain")
NOW = NOW + 800
send("SKILL_HIT\t1\t777\t1")
assert(#CASTS == 1 and CASTS[1].guid == 777, "one hit lands: " .. #CASTS)
local want = math.floor(100 * MV1 * W.mana_bonus(COST1) + 0.5)
assert(CASTS[1].damage == want, "leaping strike " .. want .. ": " .. CASTS[1].damage)
reset()
send("SKILL_HIT\t1\t777\t1")
assert(#CASTS == 0 and #DEALT == 0, "a second SKILL_HIT lands nothing")

-- A SKILL_HIT for another id, or past the window, lands nothing.
fresh()
send("SKILL_START\t1\tmain")
send("SKILL_HIT\t2\t777\t1")
assert(#CASTS == 0, "wrong id")
NOW = NOW + 3500
send("SKILL_HIT\t1\t777\t1")
assert(#CASTS == 0, "past the 3000 ms window")

-- A multi-hit start: 3 windows announced, each lands mv / 3, a 4th lands nothing; the window
-- grows 1 s per extra window (5000 ms for 3).
fresh()
send("SKILL_START\t1\tmain\t3")
assert(state.skill.hits == 3 and state.skill.window_ms == 5000, "three windows announced")
local third = math.floor(100 * MV1 / 3 * W.mana_bonus(COST1) + 0.5)
for n = 1, 3 do
    reset()
    NOW = NOW + 1200
    send("SKILL_HIT\t1\t777\t1")
    assert(#CASTS == 1 and CASTS[1].damage == third,
        "window " .. n .. " lands a third: " .. third .. " vs " .. tostring(CASTS[1] and CASTS[1].damage))
end
reset()
send("SKILL_HIT\t1\t777\t1")
assert(#CASTS == 0 and #DEALT == 0, "a fourth window lands nothing")
send("SKILL_START\t1\tmain")
assert(last_reply() == "SKILL\t1\tNO\tcooldown", "all hits used: not busy, on cooldown")
-- An absurd window count is clamped; a missing one is 1.
assert(W.skill_hits("99") == W.MAX_SKILL_HITS and W.skill_hits(nil) == 1 and W.skill_hits("0") == 1,
    "window count clamped")

-- Busy: only a press doubled inside W.PRESS_GUARD_MS is refused; one that missed holds nothing up.
fresh()
ROWS[502] = { skill = 5 }
send("SKILL_START\t1\tmain")
NOW = NOW + W.PRESS_GUARD_MS
send("SKILL_START\t5\toff")
assert(last_reply():match("^SKILL\t5\tOK"), "after a miss the next Ash goes: " .. tostring(last_reply()))
fresh()
ROWS[502] = { skill = 5 }
send("SKILL_START\t1\tmain")
send("SKILL_START\t5\toff")
assert(last_reply() == "SKILL\t5\tNO\tbusy", "busy: " .. tostring(last_reply()))

-- A two-handed one-hander gets the grip bonus.
send("SKILL_HIT\t1\t777\t2")
local want2 = math.floor(100 * MV1 * W.mana_bonus(COST1) * 1.15 + 0.5)
assert(CASTS[1].damage == want2, "grip: " .. want2 .. " vs " .. CASTS[1].damage)

-- SKILL_HIT after swapping the main-hand item (guid changed): lands nothing.
fresh()
send("SKILL_START\t1\tmain")
SLOTS[15] = weapon(7, 601)
send("SKILL_HIT\t1\t777\t1")
assert(#CASTS == 0 and #DEALT == 0, "swapped weapon lands nothing")
SLOTS[15] = weapon(7, 501)

-- A reported guid 30 yd away is dropped; Whirlwind (5 yd, 360) adds the unreported unit 3 yd behind.
fresh()
ROWS[501] = { skill = 2 }
send("SKILL_START\t2\tmain")
assert(last_reply() == "SKILL\t2\tOK\t10000", "whirlwind starts")
send("SKILL_HIT\t2\t777,778\t1")
assert(#CASTS == 2, "two hits: " .. #CASTS .. " " .. tostring(LOG[#LOG]))
assert(count(CASTS, function(c) return c.guid == 778 end) == 0, "the far unit is dropped")
assert(count(CASTS, function(c) return c.guid == 779 end) == 1, "the unit behind is added")

-- Ruling K: Whirlwind adds no critter, no totem, no neutral creature out of combat and no dead
-- unit; a neutral creature already in combat is added.
local CRITTER = unit(780, 0, 2, { GetCreatureType = function() return 8 end })
local TOTEM = unit(781, 0, -2, { GetCreatureType = function() return 11 end })
local NEUTRAL = unit(782, 2, 2, { hostile = false, IsInCombat = function() return false end })
local FIGHTING = unit(783, 2, -2, { hostile = false, IsInCombat = function() return true end })
local DEAD = unit(784, -2, 2, { IsAlive = function() return false end })
local base_units = UNITS
UNITS = { FRONT, FAR, BEHIND, CRITTER, TOTEM, NEUTRAL, FIGHTING, DEAD }
fresh()
ROWS[501] = { skill = 2 }
send("SKILL_START\t2\tmain")
send("SKILL_HIT\t2\t777\t1")
local hit_guids = {}
for _, c in ipairs(CASTS) do hit_guids[#hit_guids + 1] = c.guid end
table.sort(hit_guids)
assert(table.concat(hit_guids, ",") == "777,779,783",
    "area: front, behind and the fighting neutral only: " .. table.concat(hit_guids, ","))
UNITS = base_units

-- Sacred Blade heals once per swing: a Whirlwind cleaving 3 units heals 2 %, not 6 %.
fresh()
local SIDE = unit(785, 0, 2)
UNITS = { FRONT, FAR, BEHIND, SIDE }
ROWS[501] = { skill = 2 }
HEALTH = 5000
W.buffs[42] = { [10] = { ends = NOW + 15000, holy_share = 0.20, heal_pct = 2 } }
send("SKILL_START\t2\tmain")
send("SKILL_HIT\t2\t777\t1")
assert(#CASTS == 3, "the swing cleaves 3: " .. #CASTS)
assert(HEALTH == 5200, "healed once per swing (2 % of 10000): " .. HEALTH)
-- A plain HIT cleaving the same units heals once too.
NOW = NOW + 1000
HEALTH = 5000
reset()
send("HIT\t100\t777,779,785\t1")
assert(HEALTH == 5200, "a plain swing heals once: " .. HEALTH)
UNITS = base_units

-- SKILL_START shares the HIT budget (12 a second): the 13th in one second gets no reply.
fresh()
for _ = 1, 20 do send("SKILL_START\t99\tmain") end
assert(count(REPLIES, function(r) return r:match("^SKILL\t") ~= nil end) == 12,
    "12 replies a second: " .. count(REPLIES, function(r) return r:match("^SKILL\t") ~= nil end))
NOW = NOW + 1000
send("SKILL_START\t99\tmain")
assert(count(REPLIES, function(r) return r:match("^SKILL\t") ~= nil end) == 13, "the next second answers")

-- The per-hit attunement lookup: an item of no weapon group is never looked up, and a grouped
-- weapon with no row is not asked again while its miss is cached.
fresh()
local asks, real_traits = 0, rw_weapon_traits
rw_weapon_traits = function(guid) asks = asks + 1 return ROWS[guid] end
rw_weapon_group = function() return nil end
send("HIT\t100\t777\t1")
assert(#CASTS == 1 and asks == 0, "no group, no lookup: " .. asks)
rw_weapon_group = function() return "blades-1h" end
ROWS[501] = nil
W.traits_miss = {}
NOW = NOW + 1000
send("HIT\t100\t777\t1")
NOW = NOW + 1000
send("HIT\t100\t777\t1")
assert(asks == 1, "a miss is asked once: " .. asks)
W.write_row({ item_guid = 501, moveset = "a", moves = "", origin = 0, skill = 1, attunement = 0 })
asks = 0
NOW = NOW + 1000
send("HIT\t100\t777\t1")
assert(asks == 1, "write_row clears the miss: " .. asks)
rw_weapon_traits, rw_weapon_group = real_traits, nil
ROWS[501] = { skill = 1 }

-- Leaping Strike (no area) ignores the far unit too, and adds no one.
fresh()
ROWS[501] = { skill = 1 }
send("SKILL_START\t1\tmain")
send("SKILL_HIT\t1\t778,779\t1")
assert(#CASTS == 1 and CASTS[1].guid == 779, "only the reported unit in reach")

-- Flame Slash: a 4 yd 90 degree cone (the unit behind is outside it), +100 % of the attack as
-- fire, then a 6 s burn at 10 % of that per second.
fresh()
ROWS[501] = { skill = 6 }
LUA_EVENTS = {}
send("SKILL_START\t6\tmain")
LUA_EVENTS[1].fn()
LUA_EVENTS[2].fn()
assert(#CASTS == 1 and CASTS[1].guid == 777, "the cone hits the front only: " .. #CASTS .. " " .. tostring(CASTS[1] and CASTS[1].guid) .. " " .. tostring(LOG[#LOG]))
local attack6 = 100 * mv(6) * W.mana_bonus(cost(6))
local fire = find(DEALT, function(d) return d.school == 2 end)
assert(fire and fire.damage == math.floor(attack6), "fire part: " .. tostring(fire and fire.damage))
local burn = LUA_EVENTS[#LUA_EVENTS]
assert(burn and burn.ms == 1000 and burn.times == 6, "a 6 tick burn")
DEALT = {}
burn.fn()
assert(#DEALT == 1 and DEALT[1].school == 2 and DEALT[1].damage == math.floor(math.floor(attack6) * 0.10),
    "a burn tick: " .. tostring(DEALT[1] and DEALT[1].damage))
assert(RUSTWRATH_SOULS.status_dealing == nil, "the burn clears the status flag")
-- Every application is its own stack: two hits on a burning target, two burns of their own.
local fire_e = W.SKILLS[6].element
LUA_EVENTS = {}
W.start_burn(player, BY_GUID[777], 10, fire_e)
W.start_burn(player, BY_GUID[777], 15, fire_e)
assert(#LUA_EVENTS == 2 and LUA_EVENTS[1].times == 6 and LUA_EVENTS[2].times == 6, "two burns")
DEALT = {}
LUA_EVENTS[1].fn(); LUA_EVENTS[2].fn()
assert(#DEALT == 2 and DEALT[1].damage == 10 and DEALT[2].damage == 15, "each ticks its own damage")

-- Frost Lunge: +80 % frost, slow aura 31589 on the target, removed after 4 s.
fresh()
ROWS[501] = { skill = 7 }
LUA_EVENTS = {}
send("SKILL_START\t7\tmain")
send("SKILL_HIT\t7\t777\t1")
assert(find(DEALT, function(d) return d.school == 4 end), "a frost part")
assert(#AURAS == 1 and AURAS[1].id == 31589 and AURAS[1].guid == 777, "slowed")
local unslow = find(LUA_EVENTS, function(e) return e.ms == 4000 and e.times == 1 end)
assert(unslow, "a timed removal")
NOW = NOW + 4000
unslow.fn()
assert(#REMOVED == 1 and REMOVED[1].id == 31589 and REMOVED[1].guid == 777, "the slow is removed")
-- Reapplied, the slow lasts from the last hit: the first hit's removal leaves it on.
REMOVED, LUA_EVENTS = {}, {}
W.start_slow(player, BY_GUID[777], 4000)
local first_off = LUA_EVENTS[#LUA_EVENTS]
NOW = NOW + 2000
W.start_slow(player, BY_GUID[777], 4000)
local second_off = LUA_EVENTS[#LUA_EVENTS]
NOW = NOW + 2000
first_off.fn()
assert(#REMOVED == 0, "the refreshed slow stays on at the first hit's end")
NOW = NOW + 2000
second_off.fn()
assert(#REMOVED == 1, "and ends at the second's")

-- Lunge counts as a counter hit.
fresh()
ROWS[501] = { skill = 5 }
send("SKILL_START\t5\tmain")
send("SKILL_HIT\t5\t777\t1")
local want5 = math.floor(100 * mv(5) * W.mana_bonus(cost(5)) * 1.15 + 0.5)
assert(CASTS[1].damage == want5, "lunge counter: " .. want5 .. " vs " .. CASTS[1].damage)

-- Bloodletting adds 3 blood per target.
fresh()
ROWS[501] = { skill = 9 }
W.status = {}
send("SKILL_START\t9\tmain")
send("SKILL_HIT\t9\t777\t1")
assert(W.status["777"] and W.status["777"].blood == 3, "3 blood")
-- A three-window Bloodletting builds its 3 blood once on a unit, not once per window.
fresh()
ROWS[501] = { skill = 9 }
W.status = {}
send("SKILL_START\t9\tmain\t3")
for _ = 1, 3 do send("SKILL_HIT\t9\t777\t1") end
assert(W.status["777"] and W.status["777"].blood == 3,
    "3 blood over three windows: " .. tostring(W.status["777"] and W.status["777"].blood))

-- Bulwark: guard 50 %, poise 150 % for 6 s, and the client is told.
fresh()
ROWS[501] = { skill = 3 }
send("SKILL_START\t3\tmain")
assert(last_reply() == "SKILL\t3\tOK\t20000", "bulwark starts")
assert(RUSTWRATH_SOULS.mod("42", "guard") == 50 and RUSTWRATH_SOULS.mod("42", "poise") == 150, "bulwark mods")
assert(find(REPLIES, function(r) return r == "AURA\tguard\t50\t6000" end), "guard aura sent")
assert(find(REPLIES, function(r) return r == "AURA\tpoise\t150\t6000" end), "poise aura sent")
assert(state.skill == nil, "a buff has no hit window")

-- A stance Ash: a buff and a hit. The poise buff applies at once and the hit window opens.
local STAMP
for id, sk in ipairs(W.SKILLS) do if sk.key == "stamp-upward-cut" then STAMP = id end end
assert(STAMP and W.SKILLS[STAMP].buff and W.SKILLS[STAMP].mv > 0, "stamp has a buff and a hit")
fresh()
ROWS[501] = { skill = STAMP }
send("SKILL_START	" .. STAMP .. "	main")
assert(last_reply():match("^SKILL	" .. STAMP .. "	OK	"), "stamp starts: " .. tostring(last_reply()))
assert(RUSTWRATH_SOULS.mod("42", "poise") == 100 + W.SKILLS[STAMP].buff.poise_pct, "stamp poise")
assert(state.skill and state.skill.id == STAMP and state.skill.hit == false, "stamp opens its hit")

-- War Cry: a following plain HIT lands x1.15; it ends after 10 s.
fresh()
ROWS[501] = { skill = 4 }
send("SKILL_START\t4\tmain")
assert(last_reply() == "SKILL\t4\tOK\t25000", "war cry starts")
NOW = NOW + 1000
reset()
send("HIT\t100\t777\t1")
assert(#CASTS == 1 and CASTS[1].damage == 115, "war cry x1.15: " .. tostring(CASTS[1] and CASTS[1].damage))
NOW = NOW + 10000
reset()
send("HIT\t100\t777\t1")
assert(CASTS[1].damage == 100, "war cry over: " .. CASTS[1].damage)

-- Sacred Blade: +20 % of each hit as holy, and 2 % max health healed per hit.
fresh()
ROWS[501] = { skill = 10 }
HEALTH = 5000
send("SKILL_START\t10\tmain")
NOW = NOW + 1000
reset()
send("HIT\t100\t777\t1")
local holy = find(DEALT, function(d) return d.school == 1 end)
assert(holy and holy.damage == 20, "holy 20: " .. tostring(holy and holy.damage))
assert(HEALTH == 5200, "healed 2 % of 10000: " .. HEALTH)

-- Charms: skill_cost and skill_cooldown points cut the cost and cooldown; attune_<id> no longer
-- touches the share (it is the charms script's spell haste effect now).
fresh()
ROWS[501] = { skill = 1 }
local SPECIAL = { skill_cost = 50, skill_cooldown = 25, attune_6 = 10, attune_1 = 10 }
RustWrathCharms = { special = function(_, k) return SPECIAL[k] or 0 end }
send("SKILL_START\t1\tmain")
assert(last_reply() == "SKILL\t1\tOK\t6000", "charmed cooldown: " .. tostring(last_reply()))
assert(POWER0 == 900 - math.floor(W.skill_cost(900, 80) * W.SKILLS[1].cost_scale * 0.5), "charmed cost: " .. POWER0)
local _, share6 = W.attune_split(player, 6)
assert(math.abs(share6 - 0.30) < 1e-9, "fire share ignores attune charms: " .. share6)
local mult1, share1 = W.attune_split(player, 1)
assert(mult1 == 1 and share1 == 0, "a schoolless attunement gets nothing")
-- A charm whose special raises is ignored.
RustWrathCharms = { special = function() error("charm boom") end }
local _, share6b = W.attune_split(player, 6)
assert(math.abs(share6b - 0.30) < 1e-9, "raising charm ignored")
RustWrathCharms = nil

-- Missiles: Ice Spear (37, pierce, a 13 yard line) flies Ice Lance's missile after the press at
-- every unit in its line and lands on arrival; its SKILL_HIT is ignored. Glintstone Pebble (38,
-- no pierce) flies at the player's target when that is in its line, else the nearest.
local MISSILES_CAST = {}
player.CastSpell = function(_, target, spell, triggered)
    MISSILES_CAST[#MISSILES_CAST + 1] = { guid = target:GetGUID(), spell = spell, triggered = triggered }
end
local MID = unit(780, 7, 0)          -- 7 yd ahead, in the line
UNITS[#UNITS + 1] = MID
BY_GUID[780] = MID
fresh()
LUA_EVENTS = {}
ROWS[501] = { skill = 37 }
send("SKILL_START\t37\tmain")
assert(last_reply():match("^SKILL\t37\tOK"), tostring(last_reply()))
send("SKILL_HIT\t37\t777\t1")
assert(#DEALT == 0 and #CASTS == 0, "a missile skill takes no SKILL_HIT")
local launch = find(LUA_EVENTS, function(e) return e.ms == W.MISSILES[37].delay_ms end)
assert(launch, "the missile is scheduled after the press")
assert(find(LUA_EVENTS, function(e) return e.ms == 500 end), "and the thrust before it")
LUA_EVENTS = {}
launch.fn()
assert(#MISSILES_CAST == 2 and MISSILES_CAST[1].spell == W.MISSILES[37].spell and MISSILES_CAST[1].triggered,
    "Ice Lance's missile at both units in the line: " .. #MISSILES_CAST)
assert(MISSILES_CAST[1].guid == 777 and MISSILES_CAST[2].guid == 780, "nearest first")
assert(#DEALT == 0 and #CASTS == 0, "nothing lands before the missile arrives")
assert(#LUA_EVENTS == 2 and LUA_EVENTS[2].ms > LUA_EVENTS[1].ms, "the farther unit is struck later")
for _, e in ipairs(LUA_EVENTS) do e.fn() end
assert(count(CASTS, function(c) return c.guid == 777 end) + count(DEALT, function(d) return d.guid == 777 end) > 0,
    "the near unit is struck")
assert(count(CASTS, function(c) return c.guid == 780 end) + count(DEALT, function(d) return d.guid == 780 end) > 0,
    "the far unit is struck")
assert(find(DEALT, function(d) return d.school == 4 end), "Ice Spear's frost part lands")
-- Glintstone Pebble: the selected unit (the far one) when it is in the line.
fresh()
LUA_EVENTS, MISSILES_CAST = {}, {}
ROWS[501] = { skill = 38 }
player.GetSelection = function() return MID end
send("SKILL_START\t38\tmain")
find(LUA_EVENTS, function(e) return e.ms == (W.MISSILES[38].delay_ms or W.MISSILE_DELAY_MS) end).fn()
assert(#MISSILES_CAST == 1 and MISSILES_CAST[1].guid == 780 and MISSILES_CAST[1].spell == W.MISSILES[38].spell,
    "the pebble flies at the target")
player.GetSelection = function() return nil end
fresh()
LUA_EVENTS, MISSILES_CAST = {}, {}
send("SKILL_START\t38\tmain")
find(LUA_EVENTS, function(e) return e.ms == (W.MISSILES[38].delay_ms or W.MISSILE_DELAY_MS) end).fn()
assert(#MISSILES_CAST == 1 and MISSILES_CAST[1].guid == 777, "no target: the nearest")
-- A weapon swapped before the missile leaves drops it.
fresh()
LUA_EVENTS, MISSILES_CAST = {}, {}
send("SKILL_START\t38\tmain")
ROWS[501] = { skill = 1 }
find(LUA_EVENTS, function(e) return e.ms == (W.MISSILES[38].delay_ms or W.MISSILE_DELAY_MS) end).fn()
assert(#MISSILES_CAST == 0, "the weapon changed: no missile")
-- A burst (Ground Slam, 65, a 5 yard ring): no spell, every unit in the ring struck at the delay.
fresh()
LUA_EVENTS, MISSILES_CAST = {}, {}
ROWS[501] = { skill = 65 }
send("SKILL_START\t65\tmain")
send("SKILL_HIT\t65\t777\t1")
assert(#DEALT == 0 and #CASTS == 0, "a burst takes no SKILL_HIT")
find(LUA_EVENTS, function(e) return e.ms == (W.MISSILES[65].delay_ms or W.MISSILE_DELAY_MS) end).fn()
assert(#MISSILES_CAST == 1 and MISSILES_CAST[1].spell == W.VFX[65].cast and MISSILES_CAST[1].guid == 42,
    "a burst flies nothing; it shows its effect on the player")
for _, e in ipairs(LUA_EVENTS) do if e.ms == 1 then e.fn() end end
local hit777 = count(CASTS, function(c) return c.guid == 777 end) + count(DEALT, function(d) return d.guid == 777 end)
local hit779 = count(CASTS, function(c) return c.guid == 779 end) + count(DEALT, function(d) return d.guid == 779 end)
assert(hit777 > 0 and hit779 > 0, "the ring strikes in front and behind")
assert(count(DEALT, function(d) return d.guid == 778 end) == 0, "not the unit 30 yards off")
-- Kick (62) has no area: a single blow on the nearest unit in front, not the whole cone.
local NEAR2 = unit(781, 2.5, 0)      -- a second unit inside Kick's 4 yard reach
UNITS[#UNITS + 1] = NEAR2
BY_GUID[781] = NEAR2
fresh()
LUA_EVENTS, MISSILES_CAST = {}, {}
ROWS[501] = { skill = 62 }
send("SKILL_START\t62\tmain")
find(LUA_EVENTS, function(e) return e.ms == (W.MISSILES[62].delay_ms or W.MISSILE_DELAY_MS) end).fn()
local kicked = {}
for _, e in ipairs(LUA_EVENTS) do if e.ms == 1 then e.fn() end end
for _, c in ipairs(CASTS) do kicked[c.guid] = true end
for _, d in ipairs(DEALT) do kicked[d.guid] = true end
local nk = 0
for _ in pairs(kicked) do nk = nk + 1 end
assert(nk == 1 and kicked[777], "Kick strikes the nearest unit only, struck " .. nk)
table.remove(UNITS)
BY_GUID[781] = nil
-- Blinkbolt (96): a bolt down a 10 yard, 30 degree line.
fresh()
LUA_EVENTS, MISSILES_CAST = {}, {}
ROWS[501] = { skill = 96 }
send("SKILL_START\t96\tmain")
find(LUA_EVENTS, function(e) return e.ms == (W.MISSILES[96].delay_ms or W.MISSILE_DELAY_MS) end).fn()
assert(#MISSILES_CAST == 2 and MISSILES_CAST[1].spell == W.MISSILES[96].spell, "Blinkbolt's bolt through the line")
-- Cragblade (76): its glow lasts the buff and is removed on time; login clears leftovers.
player.RemoveAura = function(_, id) REMOVED[#REMOVED + 1] = { guid = 42, id = id } end
fresh()
LUA_EVENTS, MISSILES_CAST, REMOVED = {}, {}, {}
ROWS[501] = { skill = 76 }
send("SKILL_START\t76\tmain\t1")
assert(last_reply():match("^SKILL\t76\tOK"), "Cragblade starts: " .. tostring(last_reply()))
assert(find(AURAS, function(a) return a.id == 36113 and a.guid == 42 end), "the Earthen Soul glow")
local off = find(LUA_EVENTS, function(e) return e.ms == W.SKILLS[76].buff.ms end)
assert(off, "the glow ends with the buff")
off.fn()
assert(find(REMOVED, function(r) return r.id == 36113 end), "the glow is removed")
REMOVED = {}
W.clear_vfx(player)
assert(find(REMOVED, function(r) return r.id == 22518 end), "login clears every glow")
-- Every effect is a buff skill's or a burst's, and a glow only goes on a buff.
for id, v in pairs(W.VFX) do
    local s = W.SKILLS[id]
    assert(s and (s.buff or (W.MISSILES[id] and W.MISSILES[id].burst)), "effect of " .. id)
    assert(not v.aura or s.buff, "a glow on a buff: " .. id)
end
-- The Parry Ash (59) is the Souls parry: the kit's Parry row as a pose, no mana, its cooldown,
-- no hit to wait for; a parry inside W.PARRY_ASH_MS of the press takes its stance multiplier.
fresh()
ROWS[501] = { skill = 59 }
assert(W.skill_clips(59) == "Parry", "the Parry Ash plays the kit's Parry row")
send("SKILL_START\t59\tmain\t1")
assert(last_reply() == "SKILL\t59\tOK\t6000", "parry start: " .. tostring(last_reply()))
assert(POWER0 == 900, "the Parry Ash costs no mana")
assert(state.skill == nil, "the Parry Ash opens no hit")
assert(W.ash_parry_stance(player, NOW) == 1.5, "a parry now is the Ash's")
assert(W.ash_parry_stance(player, NOW + W.PARRY_ASH_MS + 1) == 1, "a late parry is the plain one")
send("SKILL_START\t59\tmain\t1")
assert(last_reply():match("^SKILL\t59\tNO\tcooldown"), "the parry has its cooldown")
-- The riposte's stance damage takes the recorded multiplier once.
local function riposte_stance(mult)
    local managed = RUSTWRATH_SOULS.skill_api.managed()
    local m = { stance = 100000, stance_max = 100000, parried_until = NOW + 1000, parry_stance = mult }
    managed[tostring(FRONT:GetGUID())] = m
    RUSTWRATH_SOULS.land_attack(player, state, FRONT, 100, { riposte = true, stance_mv = 1, share = 1 })
    managed[tostring(FRONT:GetGUID())] = nil
    assert(m.parry_stance == nil, "the riposte takes the parry's multiplier")
    return 100000 - m.stance
end
local plain, ash = riposte_stance(nil), riposte_stance(1.5)
assert(plain > 0 and math.abs(ash / plain - 1.5) < 0.01,
    string.format("an Ash parry's riposte deals 1.5x stance: %s vs %s", tostring(ash), tostring(plain)))
-- Vacuum Slice (51) with nothing in its line: the missile still flies, at a marker at full range,
-- and lands on nothing.
local SPAWNED = {}
player.SpawnCreature = function(_, entry, x, y, z, o, kind, ms)
    local m = unit(990, x, y)
    SPAWNED[#SPAWNED + 1] = { entry = entry, x = x, y = y, kind = kind, ms = ms, unit = m }
    return m
end
local saved_units = {}
for i, u in ipairs(UNITS) do saved_units[i] = u end
for i = #UNITS, 1, -1 do UNITS[i] = nil end
fresh()
LUA_EVENTS, MISSILES_CAST = {}, {}
ROWS[501] = { skill = 51 }
send("SKILL_START\t51\tmain")
find(LUA_EVENTS, function(e) return e.ms == (W.MISSILES[51].delay_ms or W.MISSILE_DELAY_MS) end).fn()
assert(#SPAWNED == 1 and SPAWNED[1].entry == W.MARKER_ENTRY and SPAWNED[1].kind == 3,
    "a marker for the empty line")
assert(math.abs(SPAWNED[1].x - W.SKILLS[51].area[1]) < 0.01, "at the line's full range")
assert(#MISSILES_CAST == 1 and MISSILES_CAST[1].guid == 990 and MISSILES_CAST[1].spell == W.MISSILES[51].spell,
    "the missile flies at the marker")
assert(#DEALT == 0 and #CASTS == 0, "and strikes nothing")
for i, u in ipairs(saved_units) do UNITS[i] = u end
-- A frost skill's hit flashes frost on the unit struck (it casts the visual on itself).
local FLASHES = {}
FRONT.CastSpell = function(self, target, spell, triggered)
    FLASHES[#FLASHES + 1] = { by = self:GetGUID(), on = target:GetGUID(), spell = spell, triggered = triggered }
end
fresh()
LUA_EVENTS, MISSILES_CAST = {}, {}
ROWS[501] = { skill = 60 }
send("SKILL_START\t60\tmain")
find(LUA_EVENTS, function(e) return e.ms == (W.MISSILES[60].delay_ms or W.MISSILE_DELAY_MS) end).fn()
for _, e in ipairs(LUA_EVENTS) do if e.ms == 1 then e.fn() end end
assert(#FLASHES == 1 and FLASHES[1].by == 777 and FLASHES[1].on == 777
    and FLASHES[1].spell == W.HIT_VFX[4] and FLASHES[1].triggered, "a frost flash on the unit struck")
FRONT.CastSpell = nil
-- No cooldowns (the default): a buff again at once is OK with cooldown 0, pays its mana again and
-- keeps the glow to the second press's end.
W.COOLDOWNS = false
fresh()
LUA_EVENTS, REMOVED = {}, {}
ROWS[501] = { skill = 76 }
send("SKILL_START\t76\tmain\t1")
assert(last_reply() == "SKILL\t76\tOK\t0", "no cooldown: " .. tostring(last_reply()))
local after_one = POWER0
NOW = NOW + 5000
send("SKILL_START\t76\tmain\t1")
assert(last_reply() == "SKILL\t76\tOK\t0", "again at once: " .. tostring(last_reply()))
assert(POWER0 < after_one, "the second press pays its mana")
for _, e in ipairs(LUA_EVENTS) do if e.ms == W.SKILLS[76].buff.ms then e.fn() end end
assert(#REMOVED == 1, "only the second press's timer takes the glow off, " .. #REMOVED)
-- A class with no mana pays nothing, so it keeps the cooldown.
local had_max = MAXPOWER0
fresh()
MAXPOWER0 = 0
ROWS[501] = { skill = 76 }
send("SKILL_START\t76\tmain\t1")
assert(last_reply() == "SKILL\t76\tOK\t" .. W.SKILLS[76].cd_ms, "manaless cooldown: " .. tostring(last_reply()))
NOW = NOW + 500
send("SKILL_START\t76\tmain\t1")
assert(last_reply() == "SKILL\t76\tNO\tcooldown", "manaless again at once: " .. tostring(last_reply()))
MAXPOWER0 = had_max
W.COOLDOWNS = true
-- Vacuum Slice strikes a neutral creature minding its own business (a Young Thistle Boar), one at
-- its full 11 yards and one 1.3 yd off the line up close; not a neutral vendor, a critter or a unit
-- past its reach. An all-round burst (Beast's Roar, 78, or any 360) still leaves neutrals alone.
do
    local calm = function() return false end
    local function neutral(guid, x, y, flags, ctype)
        return unit(guid, x, y, { hostile = false, IsInCombat = calm,
            GetNPCFlags = function() return flags or 0 end,
            GetCreatureType = function() return ctype or 1 end })
    end
    local kept = UNITS
    UNITS = { neutral(901, 5, 0), neutral(902, 10.9, 0), neutral(903, 2, 1.3), neutral(904, 6, 0, 128),
        neutral(905, 6, 0, 0, 8), neutral(906, 11.5, 0), neutral(907, -3, 0) }
    LUA_EVENTS = {}
    fresh()
    ROWS[501] = { skill = 51 }
    for _, u in ipairs(UNITS) do BY_GUID[u:GetGUID()] = u end
    CASTS, DEALT = {}, {}
    send("SKILL_START\t51\tmain")
    local i = 1
    while LUA_EVENTS[i] do
        local e = LUA_EVENTS[i]
        ;(type(e) == "table" and (e.fn or e[1]) or e)()
        i = i + 1
    end
    local hit = {}
    for _, c in ipairs(CASTS) do   -- the cut strikes the near ones too
        if not hit[c.guid] then hit[c.guid], hit[#hit + 1] = true, c.guid end
    end
    table.sort(hit)
    assert(table.concat(hit, ",") == "901,902,903", "Vacuum Slice on neutrals: " .. table.concat(hit, ","))
    assert(not W.aimed_target(player, UNITS[1], {}, math.pi, nil), "an all-round burst spares a neutral")
    assert(W.aimed_target(player, UNITS[1], {}, math.pi, "901"), "unless it is the target")
    UNITS = kept
end

-- Carian Grandeur lands when its clip brings the sword down (3.43 s), not at the default.
assert(W.MISSILES[49].delay_ms == 3433, "Carian Grandeur's blow waits for its swing")

-- A client drawing ER effects gets no stand-in missile (owner: none, Storm Blade included), unless
-- a row is marked always.
W.on_er_fx(player, true)
assert(W.draws_er_fx(player), "ERFX 1 taken")
for id, m in pairs(W.MISSILES) do
    assert(not W.casts_missile(player, m), "no stand-in for an ER client: skill " .. id)
end
assert(W.casts_missile(player, { spell = 1, always = true }), "a row marked always keeps it")
W.on_er_fx(player, false)
assert(W.casts_missile(player, W.MISSILES[37]), "without ERFX every stand-in flies")
-- Every missile names a skill.
for id in pairs(W.MISSILES) do assert(W.SKILLS[id] and (W.SKILLS[id].mv or 0) > 0, "missile " .. id) end
table.remove(UNITS)
BY_GUID[780] = nil
player.CastSpell = nil
LUA_EVENTS = {}

-- SKILL_FOLLOW: the follow-up strike pays the mana again, keeps the cooldown, opens a new segment
-- of windows at the skill's mv / windows each, and only once.
fresh()
ROWS[501] = { skill = 1 }
send("SKILL_START\t1\tmain\t1")
local after_start = POWER0
send("SKILL_HIT\t1\t777\t1")
local first = #CASTS + #DEALT
assert(first > 0, "the press lands")
NOW = NOW + 1000
send("SKILL_FOLLOW\t1\t2")
assert(last_reply():match("^SKILL\t1\tOK\t%d+$"), tostring(last_reply()))
assert(POWER0 < after_start, "the follow-up costs mana again")
assert(state.skill.hits_left == 2 and math.abs(state.skill.mv_hit - MV1 / 2) < 1e-9,
    "two windows at half the mv each")
reset()
send("SKILL_HIT\t1\t777\t1")
send("SKILL_HIT\t1\t777\t1")
send("SKILL_HIT\t1\t777\t1")
assert(count(CASTS, function(c) return c.guid == 777 end) + count(DEALT, function(d) return d.guid == 777 and not d.school end) == 2,
    "the follow-up's two windows land, a third does not")
send("SKILL_FOLLOW\t1\t1")
assert(last_reply() == "SKILL\t1\tNO\tbusy", "one follow-up only: " .. tostring(last_reply()))
-- No follow-up after the window, nor for another skill, nor for a missile skill.
fresh()
send("SKILL_START\t1\tmain\t1")
NOW = NOW + 5000
send("SKILL_FOLLOW\t1\t1")
assert(last_reply() == "SKILL\t1\tNO\tbusy", "the window is over")
fresh()
send("SKILL_FOLLOW\t1\t1")
assert(last_reply() == "SKILL\t1\tNO\tbusy", "no skill running")
-- The follow-up plays when the press's clip ends: its hit still lands W.FOLLOW_WAIT_MS later
-- than the plain window would allow. Its blood builds again (a new strike, paid again).
fresh()
ROWS[501] = { skill = 9 }
W.status = {}
send("SKILL_START\t9\tmain\t1")
send("SKILL_HIT\t9\t777\t1")
NOW = NOW + 500
send("SKILL_FOLLOW\t9\t1")
NOW = NOW + RUSTWRATH_SOULS.skill_api.K.SKILL_HIT_WINDOW_MS + W.FOLLOW_WAIT_MS - 100
reset()
send("SKILL_HIT\t9\t777\t1")
assert(#CASTS + #DEALT > 0, "the late follow-up hit lands")
-- 3, less 1 decayed over the 5.4 s wait (W.STATUS_DECAY_MS), plus 3 again.
assert(W.status["777"].blood == 5, "the follow-up builds blood again: " .. W.status["777"].blood)
ROWS[501] = { skill = 1 }
-- Short of mana for the follow-up: refused, nothing spent.
fresh()
send("SKILL_START\t1\tmain\t1")
POWER0 = 1
send("SKILL_FOLLOW\t1\t1")
assert(last_reply() == "SKILL\t1\tNO\tmana" and POWER0 == 1, "no mana for the follow-up")

-- Dead or mounted, a press is refused and costs nothing.
for f, why in pairs({ IsAlive = "dead", IsMounted = "mounted" }) do
    fresh()
    ROWS[501] = { skill = 1 }
    local real = player[f]
    player[f] = function() return f == "IsMounted" end
    send("SKILL_START\t1\tmain")
    assert(last_reply() == "SKILL\t1\tNO\t" .. why and POWER0 == 900, f .. ": " .. tostring(last_reply()))
    assert(W.NO_TEXT[why], "a text for " .. why)
    player[f] = real
end

-- A looping Ash (Wild Strikes, 23): each loop and the finisher is a SKILL_FOLLOW, up to ten,
-- costing 35 % of a press's mana and dealing 60 % of its motion value; an eleventh is refused.
fresh()
ROWS[501] = { skill = 23 }
assert(W.SKILLS[23].follows == 10 and W.SKILLS[11].follows == 10, "the looping Ashes loop")
send("SKILL_START\t23\tmain\t1")
for n = 1, 10 do
    local before = POWER0
    NOW = NOW + 1200
    send("SKILL_FOLLOW\t23\t2")
    assert(last_reply():match("^SKILL\t23\tOK\t"), "loop " .. n .. ": " .. tostring(last_reply()))
    assert(before - POWER0 == math.floor(W.skill_cost(900, 80) * 0.35), "a loop costs 35 %: " .. (before - POWER0))
    assert(math.abs(state.skill.mv_hit - W.SKILLS[23].mv * 0.6 / 2) < 1e-9, "60 % of the mv over 2 windows")
end
NOW = NOW + 1200
send("SKILL_FOLLOW\t23\t2")
assert(last_reply() == "SKILL\t23\tNO\tbusy", "an eleventh loop is refused")
assert(W.SKILLS[1].follows == nil, "a plain Ash follows once")

-- Every play names real pieces: a skill, blows that do something, follow-ups that cost mana.
for id, p in pairs(W.PLAYS) do
    local s = W.SKILLS[id]
    assert(s, "play of " .. id)
    local function check(part, what)
        assert(part.mv or part.blows, what .. " of " .. id .. " does nothing")
        assert(not (W.MISSILES[id] and part.mv), what .. " of " .. id .. ": a pose reports no hit")
        for _, b in ipairs(part.blows or {}) do
            assert(b.at > 0 and (b.mv or s.mv) > 0, what .. " of " .. id)
            assert(not b.fly or W.MISSILES[id], what .. " of " .. id .. " flies nothing")
        end
    end
    if p.press then check({ blows = p.press }, "the press") end
    if p.tap then check(p.tap, "the tap") end
    if p.tap2 then check(p.tap2, "the second tap") end
    for _, f in ipairs(p.follow or {}) do check(f, "a follow-up") end
    assert(not p.follow or s.follow_cost >= W.FP_LEAST, "a follow-up of " .. id .. " costs mana")
end

-- Carian Grandeur (49): let go early, the full blow is dropped and the quick one lands, once, free.
fresh()
LUA_EVENTS = {}
ROWS[501] = { skill = 49 }
send("SKILL_START\t49\tmain\t1")
local paid49, full = POWER0, find(LUA_EVENTS, function(e) return e.ms == 3433 end)
NOW = NOW + 1500
send("SKILL_FOLLOW\t49\t1\ttap\t100")
assert(POWER0 == paid49, "a tap is free")
full.fn()
assert(#LUA_EVENTS == 2 and LUA_EVENTS[2].ms == 633, "the quick blow waits for its clip")
assert(landed(777) == 0, "the full blow is gone")
run_events()
assert(landed(777) == 1, "the quick blow lands: " .. landed(777))
local quick = CASTS[1].damage
local n49 = #LUA_EVENTS
send("SKILL_FOLLOW\t49\t1\ttap2\t0")
assert(#LUA_EVENTS == n49, "one tap a press")
send("SKILL_FOLLOW\t49\t1")
assert(last_reply() == "SKILL\t49\tNO\tbusy", "Carian Grandeur has no follow-up")
assert(quick == math.floor(100 * 1.05 * W.mana_bonus(cost(49)) + 0.5), "the quick blow's mv: " .. quick)
-- Another press drops the blows the last one had still to land.
fresh()
LUA_EVENTS = {}
send("SKILL_START\t49\tmain\t1")
W.cooldowns = {}
NOW = NOW + 2000
send("SKILL_START\t49\tmain\t1")
run_events()
assert(landed(777) == 1, "one blow, not two: " .. landed(777))

-- Storm Blade (44): the cut and its wind, then each follow-up the same, paid again.
fresh()
LUA_EVENTS = {}
ROWS[501] = { skill = 44 }
send("SKILL_START\t44\tmain\t1")
run_events()
assert(landed(777) == 2 and landed(780) == 0, "the cut and the wind: " .. landed(777))
assert(count(DEALT, function(d) return d.school end) > 0 or W.SKILLS[44].element == nil, "the wind's element")
for n = 1, W.SKILLS[44].follows do
    reset()
    LUA_EVENTS = {}
    local before = POWER0
    NOW = NOW + 1200
    send("SKILL_FOLLOW\t44\t1\tfollow\t50")
    assert(last_reply():match("^SKILL\t44\tOK"), "follow-up " .. n .. ": " .. tostring(last_reply()))
    assert(POWER0 < before, "paid again")
    assert(LUA_EVENTS[1].ms == (n % 2 == 1 and 733 or 767), "the chain alternates: " .. LUA_EVENTS[1].ms)
    run_events()
    assert(landed(777) == 2, "a cut and a wind again")
end
send("SKILL_FOLLOW\t44\t1\tfollow\t50")
assert(last_reply() == "SKILL\t44\tNO\tbusy", "the chain ends")

-- A charge's own ending (Charging Rush, 13) is free once; a plain Ash has none.
fresh()
ROWS[501] = { skill = 13 }
send("SKILL_START\t13\tmain\t1")
local paid13 = POWER0
send("SKILL_FOLLOW\t13\t1\tend\t0")
assert(POWER0 == paid13 and math.abs(state.skill.mv_hit - mv(13) * 0.6) < 1e-9, "the ending is free")
state.skill.mv_hit = 0
send("SKILL_FOLLOW\t13\t1\tend\t0")
assert(state.skill.mv_hit == 0, "and comes once")

-- Seppuku costs a tenth of the player's health, never the last point; Lifesteal Fist gives it back.
fresh()
ROWS[501] = { skill = 75 }
HEALTH = 5000
send("SKILL_START\t75\tmain\t1")
assert(HEALTH == 4000, "Seppuku's price: " .. HEALTH)
fresh()
HEALTH = 300
send("SKILL_START\t75\tmain\t1")
assert(HEALTH == 1, "never the last point: " .. HEALTH)
fresh()
ROWS[501] = { skill = 40 }
HEALTH = 5000
send("SKILL_START\t40\tmain\t1")
send("SKILL_HIT\t40\t777\t1")
assert(HEALTH == 5800, "Lifesteal Fist: " .. HEALTH)

-- A melee cone in front strikes a neutral beast as a swing does; a ring does not.
do
    local kept = UNITS
    local boar = unit(910, 2, 0, { hostile = false, IsInCombat = function() return false end,
        GetNPCFlags = function() return 0 end, GetCreatureType = function() return 1 end })
    UNITS, BY_GUID[910] = { boar }, boar
    fresh()
    ROWS[501] = { skill = 41 }
    send("SKILL_START\t41\tmain\t1")
    send("SKILL_HIT\t41\t\t1")
    assert(landed(910) == 1, "the cone takes the boar")
    fresh()
    ROWS[501] = { skill = 2 }
    send("SKILL_START\t2\tmain\t1")
    send("SKILL_HIT\t2\t\t1")
    assert(landed(910) == 0, "the ring leaves it be")
    UNITS = kept
end

-- Gravitas (43) drags what its second blow strikes to the player, but no boss.
do
    local jumps = {}
    local function heavy(guid, boss)
        return unit(guid, 6, 0, { IsWorldBoss = function() return boss end,
            IsDungeonBoss = function() return false end, IsRooted = function() return false end,
            MoveJump = function(_, x, y) jumps[#jumps + 1] = { guid = guid, x = x, y = y } end })
    end
    local kept = UNITS
    UNITS = { heavy(920, false), heavy(921, true) }
    BY_GUID[920], BY_GUID[921] = UNITS[1], UNITS[2]
    fresh()
    LUA_EVENTS = {}
    ROWS[501] = { skill = 43 }
    send("SKILL_START\t43\tmain\t1")
    run_events()
    assert(#jumps == 1 and jumps[1].guid == 920 and math.abs(jumps[1].x - W.PULL_STOP) < 1e-6, "pulled: " .. #jumps)
    UNITS = kept
end

-- A stance Ash (Square Off, 28) strikes light by default and heavy with the 5th field.
fresh()
ROWS[501] = { skill = 28 }
assert(W.SKILLS[28].stance_art and W.SKILLS[28].heavy_mv, "Square Off is a stance Ash")
send("SKILL_START\t28\tmain\t1")
assert(math.abs(state.skill.mv_hit - W.SKILLS[28].mv) < 1e-9, "light by default")
fresh()
send("SKILL_START\t28\tmain\t1\theavy")
assert(math.abs(state.skill.mv_hit - W.SKILLS[28].heavy_mv) < 1e-9, "the heavy strike")
fresh()
ROWS[501] = { skill = 1 }
send("SKILL_START\t1\tmain\t1\theavy")
assert(math.abs(state.skill.mv_hit - W.SKILLS[1].mv) < 1e-9, "heavy means nothing off a stance Ash")

-- A failing W handler is traced, and Souls keeps going.
local on_start = W.on_start
W.on_start = function() error("start boom") end
send("SKILL_START\t1\tmain")
assert(find(LOG, function(l) return l:find("start boom", 1, true) end), "the failure is traced")
W.on_start = on_start

-- Logout drops the buffs, parry press and glow timers login cannot show again; cooldowns stay.
W.buffs[42], W.parries[42], W.glow_end[42] = { [10] = { ends = NOW + 15000 } }, { at = NOW, id = 9 }, { [1] = NOW }
W.cooldowns[42] = { [10] = NOW + 5000 }
W.on_logout(player)
assert(W.buffs[42] == nil and W.parries[42] == nil and W.glow_end[42] == nil, "logout clears them")
assert(W.cooldowns[42] and W.cooldowns[42][10], "cooldowns survive a relog")

print("weapon skills play: all ok")
