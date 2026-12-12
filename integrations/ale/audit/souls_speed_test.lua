-- A slow must end with its aura whatever Souls stance (roll, sprint, crouch) was worked over it.
-- The mock recomputes the speeds whenever a speed aura comes or goes, as the core does.
-- Run:  python run_lua_test.py souls_speed_test.lua ../rustwrath_souls.lua </dev/null
local EVENTS, TICKS = {}, {}
local NOW = 100000
setmetatable(_G, { __index = function(_, name)
    if name == "RWSouls" then return nil end
    if name:match("^[A-Z]") then return function() end end
end })
function GetCurrTime() return NOW end
function RegisterServerEvent(ev, fn) EVENTS[ev] = fn end
function CreateLuaEvent(fn, _, times) if times == 0 then TICKS[#TICKS + 1] = fn end end

local RUN, BACK = 1, 2
local BASE = { [0] = 2.5, [1] = 7, [2] = 4.5, [7] = 7 }
local SLOWS = { [6136] = 0.7, [5116] = 0.5, [99] = 0.5 }
local rate, auras, boost, mounted = {}, {}, 1, false
local function core_update()
    local slow = 1
    for id in pairs(auras) do slow = math.min(slow, SLOWS[id] or 1) end
    rate[RUN], rate[BACK] = (mounted and 2 or boost) * slow, slow
    rate[0], rate[7] = slow, slow
end
core_update()
local player = setmetatable({
    GetGUID = function() return 42 end, GetGUIDLow = function() return 42 end,
    IsAlive = function() return true end, IsInWorld = function() return true end,
    IsInCombat = function() return true end, IsMounted = function() return mounted end,
    GetSpeed = function(_, t) return (rate[t] or 1) * (BASE[t] or 7) end,
    SetSpeed = function(_, t, r) rate[t] = r end,
    HasAura = function(_, id) return auras[id] == true end,
    AddAura = function(_, id) auras[id] = true; core_update(); return {} end,
    RemoveAura = function(_, id) if auras[id] then auras[id] = nil; core_update() end end,
    GetLevel = function() return 10 end, GetClass = function() return 9 end,
}, { __index = function() return function() return nil end end })
function GetPlayerByGUID() return player end
for _, name in ipairs({ "SoulsMeleeHit", "SetRWSoulsTuning", "GetRWSoulsStamina", "StartRWSoulsRoll",
        "InRWSoulsIFrames", "ValidateRWSoulsHit", "TakeRWSoulsHit" }) do
    player[name] = false
end

local path = arg and arg[1] or "../rustwrath_souls.lua"
dofile(path)
local f = io.open(path); local src = f:read("*a"); f:close()
local PREFIX = src:match('K%.PREFIX%s*=%s*"([^"]+)"')
local function msg(text) EVENTS[30](30, player, 7, PREFIX, text, player) end
local function tick() NOW = NOW + 200; TICKS[1]() end
local function near(a, b) return math.abs(a - b) < 0.005 end
local function expect(run, what)
    assert(near(rate[RUN], run), what .. ": run rate " .. rate[RUN] .. ", want " .. run)
    assert(near(rate[BACK], math.min(1, run)), what .. ": back rate " .. rate[BACK])
end

-- 1. Turning Souls on frees a player already stuck on a rate no aura explains.
rate[RUN], rate[BACK] = 0.7, 0.7
msg("MODE\t1")
expect(1, "stuck before Souls came on")

-- 2. Rolled while chilled, the chill ends mid-roll (no tick between).
player:AddAura(6136)
msg("ROLL\t1.5")
player:RemoveAura(6136)
msg("ROLL\t0")
expect(1, "chill ended in a roll")

-- 3. Sprinted while chilled: the sprint carries on at full speed once the chill ends, then stops.
player:AddAura(6136)
msg("SPRINT\t1")
assert(near(rate[RUN], 0.7 * 1.4), "a chilled sprint is slow")
player:RemoveAura(6136)
tick()
assert(near(rate[RUN], 1.4), "the sprint is back to full: " .. rate[RUN])
msg("SPRINT\t0")
expect(1, "chill ended in a sprint")

-- 4. The roll's rate over the slow equals the full rate: nothing to tell them apart by.
player:AddAura(99)
msg("ROLL\t2")
player:RemoveAura(99)
tick()
msg("ROLL\t0")
expect(1, "coincidence")

-- 5. A slow that outlasts the roll stays, and ends with its aura.
player:AddAura(6136)
msg("ROLL\t1.5")
msg("ROLL\t0")
expect(0.7, "still chilled")
player:RemoveAura(6136)
expect(1, "chill over")

-- 6. Slowed inside a crouch; the slow ends after standing up, and while crouched.
msg("CROUCH\t1")
player:AddAura(6136)
tick()
msg("CROUCH\t0")
expect(0.7, "stood up chilled")
player:RemoveAura(6136)
msg("CROUCH\t1")
assert(near(rate[RUN], 0.5), "a plain crouch: " .. rate[RUN])
msg("CROUCH\t0")
expect(1, "stood up")

-- 7. A run buff ending in a sprint is not kept; a mount taken in one keeps its speed.
boost = 1.3; core_update()
msg("SPRINT\t1")
boost = 1; core_update()
msg("SPRINT\t0")
expect(1, "buff over")
msg("SPRINT\t1")
mounted = true; core_update()
msg("SPRINT\t0")
assert(near(rate[RUN], 2), "mount speed kept: " .. rate[RUN])

print("souls_speed_test: ok")
