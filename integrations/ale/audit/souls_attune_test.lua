-- Mock-world test for the attunement split in rustwrath_souls.lua's hit path (Task 2 of the
-- weapon skills plan): a weapon's attunement splits each hit before armour, the physical part
-- through armour and the strike spell, the elemental part through DealDamage with its school;
-- blood and poison counters build per target.
-- Run:  python run_lua_test.py souls_attune_test.lua ../rustwrath_souls.lua </dev/null
-- The mock world is souls_dummy_test.lua's. This test loads rustwrath_weapon_skills.lua itself,
-- after the souls script.
local ADDON, EVENTS = nil, {}
local NOW = 100000
local LOG = {}
setmetatable(_G, { __index = function(_, name)
    if name == "RWSouls" then return nil end
    if name:match("^[A-Z]") then return function() end end
end })
function PrintInfo(s) LOG[#LOG + 1] = s end
function GetCurrTime() return NOW end
function RegisterServerEvent(ev, fn) EVENTS["s" .. ev] = fn end
function RegisterPlayerEvent(ev, fn) EVENTS["p" .. ev] = fn end
function RegisterPacketEvent() end
local LUA_EVENTS = {}
function CreateLuaEvent(fn, ms, times)
    if times == 1 then
        EVENTS.once = EVENTS.once or {}
        table.insert(EVENTS.once, fn)
    elseif times and times > 1 then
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

-- The movesets script's row lookup, by item guid low.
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
local function shield(guid)
    return object({ GetClass = function() return 4 end, GetSubClass = function() return 6 end,
        GetInventoryType = function() return 14 end, GetGUIDLow = function() return guid end })
end

local CASTS, DEALT, NATIVE = {}, {}, {}
_G.__armor = 0
_G.__maxhp = 1000
local creature = object({
    GetGUID = function() return 777 end, IsAlive = function() return true end,
    GetFloatValue = function() return 1.5 end, GetX = function() return 1 end, GetY = function() return 0 end,
    GetLevel = function() return 1 end, GetEntry = function() return 1 end,
    GetUInt32Value = function() return _G.__armor end,
    GetHealth = function() return 1000 end, GetMaxHealth = function() return _G.__maxhp end,
    ToPlayer = function() return nil end, GetTypeId = function() return 3 end,
    IsInWorld = function() return true end,
})
-- Main hand: 100 to 100; off hand: 40 to 40; crit percentages from __crit.
local FIELDS = { [6 + 0x40] = 100, [6 + 0x41] = 100, [6 + 0x42] = 40, [6 + 0x43] = 40,
    [6 + 0x8E + 0x372] = 0,
    [6 + 0x7B] = 200, [6 + 0x7C] = 200, [6 + 0x38] = 2000, [6 + 0x39] = 2000, [6 + 0x3A] = 2000 }
_G.__crit = 0
local SLOTS = { [15] = weapon(7, 501), [16] = weapon(15, 502) }
local player = object({
    GetGUID = function() return 42 end, GetGUIDLow = function() return 42 end,
    GetEquippedItemBySlot = function(_, slot) return SLOTS[slot] end,
    GetFloatValue = function(_, f)
        if f == 6 + 0x8E + 0x371 or f == 6 + 0x8E + 0x373 then return _G.__crit end
        return FIELDS[f] or 1.5
    end,
    GetUInt32Value = function() return 2000 end,
    GetUnfriendlyUnitsInRange = function() return { creature } end,
    GetDistance = function() return 2 end, GetX = function() return 0 end, GetY = function() return 0 end,
    GetLevel = function() return 80 end, GetPowerType = function() return 0 end,
    GetStat = function() return 0 end,
    IsCasting = function() return false end, ToPlayer = function(self) return self end,
    IsAlive = function() return true end, IsInWorld = function() return true end,
    IsInCombat = function() return false end, IsMounted = function() return false end,
    GetSpeed = function() return 7 end, GetClass = function() return 1 end,
    GetZ = function() return 0 end, IsMoving = function() return false end,
    IsWithinLoS = function() return true end,
    SendAddonMessage = function() end,
    GetMap = function() return object({ GetWorldObject = function(_, guid)
        return guid == 777 and creature or nil end }) end,
    GetPlayersInRange = function() return {} end, GetCurrentSpell = function() return nil end,
    CastCustomSpell = function(_, target, spell, _, damage)
        CASTS[#CASTS + 1] = { spell = spell, damage = damage }
        EVENTS.p66(66, _G.__player, target, damage)
    end,
    DealDamage = function(_, target, damage, durability, school)
        -- The core runs the player's damage hook inside DealDamage: `hooked` is what it returned.
        local hooked = EVENTS.p66(66, _G.__player, target, damage)
        DEALT[#DEALT + 1] = { damage = damage, durability = durability, school = school, hooked = hooked }
        if school and _G.__resist then return 0 end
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
local W = RUSTWRATH_WEAPON_SKILLS
assert(type(W) == "table", "weapon skills loaded")
assert(type(RUSTWRATH_SOULS.land_attack) == "function", "land_attack is exported")

local on_addon = EVENTS["s" .. 30]
local src = io.open(SOULS):read("*a")
local PREFIX = src:match('K%.PREFIX%s*=%s*"([^"]+)"')
local K_WHISPER = tonumber(src:match("K%.CHAT_MSG_WHISPER%s*=%s*(%d+)"))
local function msg(text) return on_addon(30, player, K_WHISPER, PREFIX, text, player) end
msg("MODE\t1")

local function count(list, pred)
    local n = 0
    for _, v in ipairs(list) do if pred(v) then n = n + 1 end end
    return n
end
local function find(list, pred)
    for _, v in ipairs(list) do if pred(v) then return v end end
end
local function swing(off)
    NOW = NOW + 1000
    CASTS, DEALT, NATIVE = {}, {}, {}
    msg("HIT\t100\t777\t1" .. (off and "\toff" or ""))
end
local function school(n) return function(d) return d.school == n end end
local function physical(d) return d.durability == true end

ROWS[501] = { attunement = 6 }  -- fire
ROWS[502] = { attunement = 4 }  -- magic: arcane

-- Main hand fire, no armour: one physical delivery and one fire part of 30 % of the attack.
swing()
assert(#CASTS == 1, "one physical delivery: " .. #CASTS)
assert(count(DEALT, school(2)) == 1, "one fire part")
local fire = find(DEALT, school(2))
assert(fire.damage == 30 and fire.durability == false, "fire is 30 % of 100: " .. fire.damage)
assert(CASTS[1].damage == 70, "physical is the other 70 %: " .. CASTS[1].damage)
assert(find(LOG, function(l) return l:find("+ 30 school 2", 1, true) end), "the trace names the split")

-- Armour 5000 changes only the physical part.
_G.__armor = 5000
swing()
assert(find(DEALT, school(2)).damage == 30, "fire untouched by armour")
assert(CASTS[1].damage < 70, "physical goes through armour: " .. CASTS[1].damage)
_G.__armor = 0

-- A crit doubles both parts.
_G.__crit = 100
swing()
assert(CASTS[1].damage == 140 and find(DEALT, school(2)).damage == 60,
    "crit doubles both: " .. CASTS[1].damage .. " / " .. find(DEALT, school(2)).damage)
_G.__crit = 0

-- The off hand uses its own row: arcane, school 6, on the off roll (40 -> 12 arcane).
swing(true)
assert(count(DEALT, school(6)) == 1 and count(DEALT, school(2)) == 0, "off hand is arcane")
assert(find(DEALT, school(6)).damage == 12, "30 % of the off roll: " .. find(DEALT, school(6)).damage)

-- A fully resisting target still takes the physical part, and nothing is raised.
_G.__resist = true
swing()
assert(#CASTS == 1 and CASTS[1].damage == 70 and count(DEALT, school(2)) == 1, "resisted: physical lands")
_G.__resist = false

-- A shield bash never splits, whatever the shield's row says.
SLOTS[16] = shield(503)
ROWS[503] = { attunement = 6 }
swing(true)
assert(count(DEALT, function(d) return d.school ~= nil end) == 0, "a bash deals no school damage")
assert(#CASTS + count(DEALT, physical) == 1, "the bash lands")
SLOTS[16] = weapon(15, 502)

-- A failing W is traced and the hit lands as today.
local split = W.attune_split
W.attune_split = function() error("boom") end
swing()
assert(#CASTS == 1 and CASTS[1].damage == 100 and #DEALT == 0, "a failed split lands the stock hit")
assert(find(LOG, function(l) return l:find("boom", 1, true) end), "the failure is traced")
W.attune_split = split

-- Native S01 swing: physical through SoulsMeleeHit, the fire part beside it.
player.SoulsMeleeHit = function(_, _, damage) NATIVE[#NATIVE + 1] = damage; return true end
swing()
assert(#NATIVE == 1 and NATIVE[1] == 70 and #CASTS == 0, "native physical 70: " .. tostring(NATIVE[1]))
assert(count(DEALT, school(2)) == 1 and find(DEALT, school(2)).damage == 30, "native keeps the fire part")
player.SoulsMeleeHit = false

-- Blood: the 6th hit on one unit bursts once, for 10 % of max health capped at 3 x weapon_mean.
ROWS[501] = { attunement = 9 }
_G.__maxhp = 100000
W.status = {}
local bursts = {}
for i = 1, 6 do
    swing()
    assert(#CASTS == 1 and CASTS[1].damage == 100, "blood hits land whole")
    assert(count(DEALT, function(d) return d.school ~= nil end) == 0, "blood has no school part")
    bursts[i] = count(DEALT, physical)
end
for i = 1, 5 do assert(bursts[i] == 0, "no burst before the 6th: hit " .. i) end
assert(bursts[6] == 1, "one burst on the 6th")
assert(find(DEALT, physical).damage == 300, "capped at 3 x 100: " .. find(DEALT, physical).damage)
swing()
assert(count(DEALT, physical) == 0, "the counter reset")

-- Counters decay by 1 every 4 s without a hit.
W.status = {}
for _ = 1, 5 do swing() end
NOW = NOW + 8000
swing()
assert(count(DEALT, physical) == 0, "decayed: 5 - 2 + 1 = 4, no burst")

-- Poison: the 5th hit starts a 10 tick nature DoT (1 s apart) totalling the same amount.
ROWS[501] = { attunement = 10 }
W.status = {}
LUA_EVENTS = {}
for _ = 1, 5 do swing() end
assert(#LUA_EVENTS == 1 and LUA_EVENTS[1].ms == 1000 and LUA_EVENTS[1].times == 10, "one DoT event")
DEALT = {}
for _ = 1, 10 do LUA_EVENTS[1].fn() end
assert(count(DEALT, school(3)) == 10, "ten nature ticks")
assert(find(DEALT, school(3)).damage == 30, "300 over 10 ticks: " .. find(DEALT, school(3)).damage)

-- A poison tick inside a riposte window is no riposte: the window stays open for the swing, and
-- the tick is not multiplied. The swing that takes it closes it (land_attack, opts.riposte).
local managed
for i = 1, 200 do
    local name, value = debug.getupvalue(RUSTWRATH_SOULS.land_attack, i)
    if not name then break end
    if name == "managed" then managed = value end
end
assert(type(managed) == "table", "land_attack's managed table found")
-- broken_until = 0: no stance bookkeeping in this mock (it is set, and long past).
local m = { parried_until = NOW + 60000, parried_by = "42", broken_until = 0 }
managed["777"] = m
DEALT = {}
LUA_EVENTS[1].fn()
assert(count(DEALT, school(3)) == 1, "the tick lands")
assert(DEALT[1].hooked == nil, "the tick is not multiplied: " .. tostring(DEALT[1].hooked))
assert(m.parried_until ~= nil and m.parried_by == "42", "the riposte window survives the tick")
assert(RUSTWRATH_SOULS.status_dealing == nil, "the flag is cleared")
-- A tick whose DealDamage raises still clears the flag.
local deal = player.DealDamage
player.DealDamage = function() error("tick boom") end
LUA_EVENTS[1].fn()
player.DealDamage = deal
assert(RUSTWRATH_SOULS.status_dealing == nil, "the flag is cleared after an error")
-- A blood burst inside the window leaves it open too.
ROWS[501] = { attunement = 9 }
W.status = { ["777"] = { blood = 5, poison = 0, at = NOW } }
m.parried_until = NOW + 60000
m.parried_by = "42"
-- The swing itself is the riposte here (the window is open): it takes it, so test the burst
-- straight through status_hit instead.
assert(RUSTWRATH_SOULS.status_hit(player, creature, 9) == "blood", "the burst fires")
assert(m.parried_until ~= nil, "the riposte window survives the burst")
local burst = find(DEALT, physical)
assert(burst and burst.hooked == nil, "the burst is not multiplied")
-- The riposte swing closes the window in land_attack.
W.status = {}
swing()
assert(m.parried_until == nil and m.parried_by == nil, "the riposte swing closes the window")
managed["777"] = nil

-- land_attack's defaults: no share, no stance_mv.
ROWS[501] = nil
CASTS, DEALT = {}, {}
local d = RUSTWRATH_SOULS.land_attack(player, nil, creature, 100, { procs = true })
assert(d == 100 and #CASTS == 1 and CASTS[1].damage == 100, "opts.share defaults to 1: " .. tostring(d))

-- A non-number split is coerced: the stock hit.
ROWS[501] = { attunement = 6 }
W.attune_split = function() return "x", "y", 2 end
swing()
assert(#CASTS == 1 and CASTS[1].damage == 100 and #DEALT == 0, "a bad split lands the stock hit")
W.attune_split = split

-- Poison too small to tick reports nothing and starts no DoT.
_G.__maxhp = 50
W.status = { ["777"] = { blood = 0, poison = 4, at = NOW } }
LUA_EVENTS = {}
assert(RUSTWRATH_SOULS.status_hit(player, creature, 10) == nil, "no DoT, nothing reported")
assert(#LUA_EVENTS == 0, "no event")
_G.__maxhp = 100000

-- No attunement (no row): the stock hit, nothing else.
ROWS[501] = nil
swing()
assert(#CASTS == 1 and CASTS[1].damage == 100 and #DEALT == 0, "no row: the stock hit")

print("souls attune: all ok")
