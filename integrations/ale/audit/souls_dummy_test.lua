-- Focused mock for rustwrath_souls.lua's strike landing: drives HIT messages at a target whose
-- AI swallows the hit (a stock training dummy zeroes it inside Unit::DealDamage) and checks
-- that the strike still counts, is given its number back, and is never landed twice.
local ADDON, EVENTS = nil, {}
local DB = {}
local NOW = 100000
-- RWSouls is no ALE function: a server without S02-04 has no such global, and the script
-- makes its own table; handed a function, it would fail at `RWSouls.TUNING`.
setmetatable(_G, { __index = function(_, name)
    if name == "RWSouls" then return nil end
    if name:match("^[A-Z]") then return function() end end
end })
function PrintInfo(s) end
function GetCurrTime() return NOW end
function RegisterServerEvent(ev, fn) EVENTS["s" .. ev] = fn end
function RegisterPlayerEvent(ev, fn) EVENTS["p" .. ev] = fn end
function RegisterPacketEvent() end
TIMERS = {}
function CreateLuaEvent(fn, ms, times)
    if times == 1 then
        EVENTS.once = EVENTS.once or {}
        table.insert(EVENTS.once, fn)
    end
end
function GetPlayerByGUID() return _G.__player end
function WorldDBQuery(sql)
    DB[#DB + 1] = sql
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

-- An object whose unknown methods return nil.
local function object(methods)
    return setmetatable(methods, { __index = function(_, name)
        return function() return nil end
    end })
end

local function weapon(sub, inv)
    return object({ GetClass = function() return 2 end, GetSubClass = function() return sub end,
        GetInventoryType = function() return inv or 13 end, GetEnchantmentId = function() return 0 end })
end

local CASTS, RAW, REPLACED = {}, {}, nil
local HEALTH = 1000
local creature = object({
    GetGUID = function() return 777 end, IsAlive = function() return true end,
    GetFloatValue = function() return 1.5 end, GetX = function() return 1 end, GetY = function() return 0 end,
    GetArmor = function() return 0 end, GetLevel = function() return 1 end, GetEntry = function() return 1 end,
    GetHealth = function() return _G.__health end, GetMaxHealth = function() return 1000 end,
    ToPlayer = function() return nil end, GetTypeId = function() return 3 end,
})
_G.__health = HEALTH
local FIELDS = { [6 + 0x40] = 100, [6 + 0x41] = 100, [6 + 0x42] = 40, [6 + 0x43] = 40,
    [6 + 0x8E + 0x371] = 0, [6 + 0x8E + 0x373] = 0, [6 + 0x8E + 0x372] = 0,
    [6 + 0x7B] = 200, [6 + 0x7C] = 200, [6 + 0x38] = 2000, [6 + 0x39] = 2000, [6 + 0x3A] = 2000 }
local AURAS, SENT = {}, {}
local SLOTS = { [15] = weapon(7), [16] = weapon(15) }
local player = object({
    GetGUID = function() return 42 end, GetGUIDLow = function() return 42 end,
    GetEquippedItemBySlot = function(_, slot) return SLOTS[slot] end,
    GetFloatValue = function(_, f) return FIELDS[f] or 1.5 end,
    GetUInt32Value = function() return 2000 end,
    GetUnfriendlyUnitsInRange = function() return { creature } end,
    GetDistance = function() return 2 end, GetX = function() return 0 end, GetY = function() return 0 end,
    GetLevel = function() return 80 end, GetPowerType = function() return 1 end,
    IsCasting = function() return _G.__casting or false end, ToPlayer = function(self) return self end,
    IsAlive = function() return true end, IsInWorld = function() return true end,
    IsInCombat = function() return false end, IsMounted = function() return false end,
    GetSpeed = function() return 7 end, GetClass = function() return 1 end,
    GetZ = function() return 0 end, IsMoving = function() return false end,
    IsWithinLoS = function() return true end,
    SendAddonMessage = function(_, _, text) SENT[#SENT + 1] = text end,
    GetMap = function() return object({ GetWorldObject = function(_, guid)
        return guid == 777 and _G.__creature or nil end }) end,
    AddAura = function(_, id) AURAS[id] = { GetDuration = function() return 4000 end,
        SetDuration = function() end }; return AURAS[id] end,
    GetAura = function(_, id) return AURAS[id] end,
    HasAura = function(_, id) return AURAS[id] ~= nil end,
    RemoveAura = function(_, id) AURAS[id] = nil end,
    GetPlayersInRange = function() return {} end, GetCurrentSpell = function() return nil end,
    CastCustomSpell = function(_, target, spell, _, damage)
        CASTS[#CASTS + 1] = { spell = spell, damage = damage }
        -- The target's AI runs before ALE's damage hook: a stock training dummy zeroes the hit.
        local seen = _G.__zero and 0 or damage
        REPLACED = EVENTS.p66(66, _G.__player, target, seen)
    end,
    DealDamage = function(_, _, damage) RAW[#RAW + 1] = damage end,
})
_G.__player = player
_G.__creature = creature
player.SoulsMeleeHit = false
-- The same for the S02-04 RWSouls methods: false is a server without them. The S02-04 section
-- at the bottom turns them on.
for _, name in ipairs({ "SetRWSoulsTuning", "GetRWSoulsStamina", "StartRWSoulsRoll",
        "InRWSoulsIFrames", "ValidateRWSoulsHit", "TakeRWSoulsHit" }) do
    player[name] = false
end
creature.IsInWorld = function() return true end

dofile(arg and arg[1] or "rustwrath_souls.lua")
for _, fn in ipairs(EVENTS.once or {}) do fn() end
assert(GetSpellInfo(857602), "the strike spell loaded")

local on_addon = EVENTS["s" .. 30]
assert(on_addon, "addon handler registered")
local src = io.open(arg and arg[1] or "rustwrath_souls.lua"):read("*a")
local PREFIX = src:match('K%.PREFIX%s*=%s*"([^"]+)"')
local K_WHISPER = tonumber(src:match("K%.CHAT_MSG_WHISPER%s*=%s*(%d+)"))
local function msg(text) return on_addon(30, player, K_WHISPER, PREFIX, text, player) end
msg("MODE\t1")

local function swing()
    NOW = NOW + 1000
    REPLACED = nil
    local cast, raw = #CASTS, #RAW
    msg("HIT\t100\t777\t1")
    return #CASTS - cast, #RAW - raw
end

-- A normal target: the spell carries the hit and nothing is landed raw.
_G.__zero = false
local casts, raws = swing()
assert(casts == 1 and raws == 0, "a normal hit is the strike spell alone")
assert(REPLACED == nil, "a normal hit needs no replacement")

-- A stock training dummy: its AI zeroed the hit. The strike still counts (no raw second hit)
-- and the hook hands its number back, so the dummy shows the hit.
RUSTWRATH_SOULS.dummy_entries = RUSTWRATH_SOULS.dummy_entries or {}
RUSTWRATH_SOULS.dummy_entries[1] = true
_G.__zero = true
_G.__health = 1000
casts, raws = swing()
assert(casts == 1 and raws == 0, "a dummy's zeroed strike is not landed twice")
assert(REPLACED == CASTS[#CASTS].damage,
    "the strike's number is given back: " .. tostring(REPLACED) .. " vs " .. tostring(CASTS[#CASTS].damage))
assert(REPLACED < 1000, "never past the dummy's health")

-- Never its last point of health: the dummy cannot die from a restored hit.
_G.__health = 1
casts, raws = swing()
assert(casts == 1 and raws == 0 and REPLACED == 0, "a dummy at 1 health is given nothing")
_G.__health = 1000

-- A zeroed hit on a creature that is not a dummy keeps today's fallback: the raw hit.
RUSTWRATH_SOULS.dummy_entries[1] = nil
casts, raws = swing()
assert(casts == 1 and raws == 1, "a non-dummy zeroed hit still falls back to raw damage")

-- A strike that cannot be cast (the player is casting) is landed raw, as before.
_G.__zero = false
_G.__casting = true
casts, raws = swing()
assert(casts == 0 and raws == 1, "a refused strike cast lands raw")
_G.__casting = false

-- S02-04: with the server's Souls methods the swing is checked first. Accepted, it lands as
-- before; refused, nothing is cast and the client is told.
player.ValidateRWSoulsHit = function(_, target, cost)
    assert(target == creature and cost == RWSouls.TUNING.hit_cost, "checked target and cost")
    return true
end
_G.__zero = false
casts, raws = swing()
assert(casts == 1 and raws == 0, "an accepted swing lands")
player.ValidateRWSoulsHit = function() return false end
casts, raws = swing()
assert(casts == 0 and raws == 0, "a refused swing lands nothing")
assert(SENT[#SENT] == "REFUSED\tstamina", "and the client is told: " .. tostring(SENT[#SENT]))

print("souls dummy: all ok")
