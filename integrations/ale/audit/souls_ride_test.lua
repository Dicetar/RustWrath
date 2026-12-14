-- Fighting from the saddle (docs/superpowers/specs/2026-12-14-mounted-combat-design.md): the sprint's
-- bonus, shots and strikes cast from a mount, and the mount's own health.
--   python run_lua_test.py souls_ride_test.lua ../rustwrath_souls.lua
local LOG, EVENTS, TIMERS, TICKS, LOADED = {}, {}, {}, {}, {}
local NOW = 100000
setmetatable(_G, { __index = function(_, name)
    if name == "RWSouls" then return nil end
    if name:match("^[A-Z]") then return function() end end
end })
function PrintInfo(s) LOG[#LOG + 1] = s end
function GetCurrTime() return NOW end
function RegisterServerEvent(ev, fn) EVENTS["s" .. ev] = fn end
function RegisterPlayerEvent(ev, fn) EVENTS["p" .. ev] = fn end
function RegisterPacketEvent() end
function CreateLuaEvent(fn, ms, times)
    table.insert(times == 1 and TIMERS or TICKS, { fn = fn, ms = ms })
end
function GetPlayerByGUID() return _G.__player end
function WorldDBQuery(sql)
    if sql:find("COLUMN_NAME") then
        local cols, i = { "ID", "Name_Lang_enUS", "Effect_1", "AttributesEx3" }, 1
        return { GetString = function() return cols[i] end,
            NextRow = function() i = i + 1; return cols[i] ~= nil end }
    end
end
function GetSpellInfo(id) return LOADED[id] end
function rw_native_apply(_, id) LOADED[id] = { id = id }; return true, {} end

local function object(methods)
    return setmetatable(methods, { __index = function() return function() end end })
end
local function weapon(sub)
    return object({ GetClass = function() return 2 end, GetSubClass = function() return sub end,
        GetInventoryType = function() return 13 end, GetEnchantmentId = function() return 0 end })
end

local CASTS, RAW, AURAS, SENT = {}, {}, {}, {}
local W = { mounted = false, flying = false, taxi = false, alive = true, hp = 1000, max = 1000, dismounts = 0 }
local creature = object({
    GetGUID = function() return 777 end, IsAlive = function() return true end,
    IsInWorld = function() return true end, GetFloatValue = function() return 1.5 end,
    GetX = function() return 1 end, GetY = function() return 0 end, GetArmor = function() return 0 end,
    GetLevel = function() return 1 end, GetEntry = function() return 1 end,
    GetHealth = function() return 1000 end, GetMaxHealth = function() return 1000 end,
    GetTypeId = function() return 3 end, IsInCombat = function() return W.fight end,
    GetVictim = function() return W.fight and _G.__player or nil end,
    GetMapId = function() return 0 end, GetInstanceId = function() return 0 end,
})
local FIELDS = { [6 + 0x40] = 100, [6 + 0x41] = 100, [6 + 0x8E + 0x371] = 0, [6 + 0x8E + 0x373] = 0,
    [6 + 0x8E + 0x372] = 0, [6 + 0x7B] = 200, [6 + 0x7C] = 200 }
local SLOTS = { [15] = weapon(7), [17] = weapon(2) }
local player = object({
    GetGUID = function() return 42 end, GetGUIDLow = function() return 42 end,
    GetEquippedItemBySlot = function(_, slot) return SLOTS[slot] end,
    GetFloatValue = function(_, f) return FIELDS[f] or 1.5 end,
    GetUInt32Value = function() return 2000 end,
    GetUnfriendlyUnitsInRange = function() return { creature } end,
    GetDistance = function() return 2 end, GetX = function() return 0 end, GetY = function() return 0 end,
    GetZ = function() return 0 end, GetLevel = function() return 80 end,
    GetPowerType = function() return 1 end, IsCasting = function() return false end,
    ToPlayer = function(self) return self end, IsInWorld = function() return true end,
    IsInCombat = function() return W.fight end, GetSpeed = function() return 7 end,
    GetClass = function() return 1 end, IsMoving = function() return false end,
    IsWithinLoS = function() return true end,
    IsAlive = function() return W.alive end, IsMounted = function() return W.mounted end,
    IsFlying = function() return W.flying end, IsTaxi = function() return W.taxi end,
    GetHealth = function() return W.hp end, GetMaxHealth = function() return W.max end,
    Dismount = function() W.mounted, W.dismounts = false, W.dismounts + 1 end,
    SendAddonMessage = function(_, _, text) SENT[#SENT + 1] = text end,
    GetMap = function() return object({ GetWorldObject = function(_, guid)
        return guid == 777 and creature or nil end }) end,
    AddAura = function(_, id)
        AURAS[id] = { ms = 0, GetDuration = function(a) return a.ms end,
            SetDuration = function(a, ms) a.ms = ms end }
        return AURAS[id]
    end,
    GetAura = function(_, id) return AURAS[id] end, HasAura = function(_, id) return AURAS[id] ~= nil end,
    RemoveAura = function(_, id) AURAS[id] = nil end, GetPlayersInRange = function() return {} end,
    GetCreaturesInRange = function() return { creature } end,
    CastCustomSpell = function(_, target, spell, triggered, damage)
        CASTS[#CASTS + 1] = { spell = spell, damage = damage, triggered = triggered }
        -- The core refuses a rider's cast that is not triggered.
        if not W.mounted or triggered then EVENTS.p66(66, _G.__player, target, damage) end
    end,
    DealDamage = function(_, _, damage) RAW[#RAW + 1] = damage end,
})
_G.__player = player
for _, name in ipairs({ "SoulsMeleeHit", "SetRWSoulsTuning", "GetRWSoulsStamina", "StartRWSoulsRoll",
        "InRWSoulsIFrames", "ValidateRWSoulsHit", "TakeRWSoulsHit", "GetVictim" }) do
    player[name] = false
end
player.GetVictim = function() end

local path = arg and arg[1] or "rustwrath_souls.lua"
dofile(path)
for _, timer in ipairs(TIMERS) do timer.fn() end
TIMERS = {}
local src = io.open(path):read("*a")
local prefix = src:match('K%.PREFIX%s*=%s*"([^"]+)"')
local whisper = tonumber(src:match("K%.CHAT_MSG_WHISPER%s*=%s*(%d+)"))
local function msg(text)
    NOW = NOW + 1000
    EVENTS.s30(30, player, whisper, prefix, text, player)
end
local function tick(n)
    for _ = 1, n or 1 do
        NOW = NOW + 100
        for _, t in ipairs(TICKS) do t.fn() end
    end
end
-- The last MOUNT line sent: its two numbers.
local function mount_line()
    for i = #SENT, 1, -1 do
        local hp, max = SENT[i]:match("^MOUNT\t(%d+)\t(%d+)$")
        if hp then return tonumber(hp), tonumber(max) end
    end
end

msg("MODE\t1")
local spend, stance = RUSTWRATH_SOULS.spend_stance, {}
RUSTWRATH_SOULS.spend_stance = function(_, _, points) stance[#stance + 1] = points end

-- The creature fights: its stance is kept (land_attack spends it only on one it drives).
W.fight = true
GetMapById = function() return player:GetMap() end
for _, t in ipairs(TICKS) do t.fn() end

-- The sprint's bonus is the rider's: a sprint on foot and a mount at its own pace have none.
msg("HIT\t100\t777\t1")
msg("SPRINT\t1")
msg("HIT\t100\t777\t1")
msg("SPRINT\t0")
W.mounted = true
msg("HIT\t100\t777\t1")
msg("SPRINT\t1")
msg("HIT\t100\t777\t1")
assert(#CASTS == 4 and #RAW == 0, "each lands once, from the saddle too: " .. #CASTS .. ", raw " .. #RAW)
assert(not CASTS[1].triggered and CASTS[3].triggered, "a rider's strike is triggered, the core refuses it else")
assert(CASTS[2].damage == CASTS[1].damage and CASTS[3].damage == CASTS[1].damage, "no bonus without both")
local more = CASTS[4].damage / CASTS[1].damage
assert(more > 1.28 and more < 1.32, "a charge hits harder: " .. more)
assert(stance[3] == stance[1] and math.abs(stance[4] / stance[1] - 1.5) < 1e-6, "and staggers more")

-- A shot from the saddle goes and lands.
msg("SHOT\t777\t1000\t0\t1")
assert(#TIMERS == 1, "shot from the saddle: " .. tostring(LOG[#LOG]))
TIMERS[1].fn()
assert(#CASTS == 5 and CASTS[5].triggered and #RAW == 0, "it lands as the shot spell")
TIMERS = {}
-- Not from a flight master's taxi.
W.taxi = true
msg("SHOT\t777\t1000\t0\t1")
assert(#TIMERS == 0, "no shot from a taxi")
W.taxi = false
RUSTWRATH_SOULS.spend_stance = spend
W.fight = false

-- The mount's health: half the rider's, worn by what the rider loses, back when it is quiet.
tick()
local hp, max = mount_line()
assert(hp == 500 and max == 500, "a fresh mount: " .. tostring(hp))
W.hp = 800
tick()
assert(mount_line() == 300, "what the rider loses the mount loses: " .. tostring(mount_line()))
-- Souls mode off and on again in the fight mends nothing.
msg("MODE\t0")
msg("MODE\t1\t1")
tick()
assert(mount_line() == 300, "off and on: " .. tostring(mount_line()))
W.hp = 1000 -- healed: the mount is not
tick(5)
assert(mount_line() == 300, "a heal is the rider's")
tick(90)
assert(mount_line() > 300, "quiet, it comes back")
tick(100)
assert(mount_line() == 500, "all the way: " .. tostring(mount_line()))

-- In the air, and on a taxi, it takes nothing: nobody is thrown out of the sky.
W.flying, W.hp = true, 100
tick()
W.flying, W.hp = false, 1000
tick()
W.taxi, W.hp = true, 100
tick()
W.taxi = false
tick()
assert(W.mounted and mount_line() == 500, "safe in flight")

-- Worn out, it throws the rider: dismounted, down for a moment, the bar gone. Once.
W.hp = 1000
tick()
W.hp = 400
tick()
assert(W.dismounts == 1 and not W.mounted, "thrown")
local down
for _, aura in pairs(AURAS) do if aura.ms == 2000 then down = aura end end
assert(down, "and knocked down for two seconds")
hp, max = mount_line()
assert(hp == 0 and max == 0, "the bar is put away")
tick(3)
assert(W.dismounts == 1, "once")

-- A killing blow only dismounts, as the core does; a new mount starts whole.
W.hp, W.mounted = 1000, true
tick()
assert(mount_line() == 500, "a new mount is whole")
local auras = 0
for id in pairs(AURAS) do AURAS[id] = nil end
W.hp, W.alive = 0, false
tick()
for _ in pairs(AURAS) do auras = auras + 1 end
assert(W.dismounts == 1 and auras == 0, "the dead are not knocked down")
print("souls ride: all ok", more)
