-- Mock-world test for Cromi in rustwrath_dungeon_rewards.lua: old saved spawns leave, one stands at
-- each spot, a map that is not loaded is tried again, and a kept one is never despawned. Run:
--   python run_lua_test.py cromi_test.lua ../rustwrath_dungeon_rewards.lua
local LOG, TICKS, AI = {}, {}, nil
local function object(t)
    return setmetatable(t, { __index = function() return function() return nil end end })
end
function PrintInfo(s) LOG[#LOG + 1] = s end
PrintError = PrintInfo
for _, name in ipairs({ "RegisterPlayerEvent", "RegisterServerEvent", "CharDBExecute", "CharDBQuery" }) do
    _G[name] = function() end
end
function RegisterCreatureEvent(entry, event, fn) if entry == 300000 and event == 7 then AI = fn end end
function CreateLuaEvent(fn, ms) TICKS[ms] = fn; return ms end
local stopped = false
function RemoveEventById(id) if id == 10000 then stopped = true end end

-- The world DB's Cromis as they were on 2026-12-13, and Orgrimmar's not loaded at first.
local ROWS = {
    { 9201423, 0, -8883.07, 649.73, 95.99, 5.07 },
    { 9201424, 1, 1653.69, -4438.01, 17.48, 5.585 },
    { 9201425, 571, 5812.5, 638.2, 647.8, 0 },
}
local LOADED, NEXT = { [0] = true, [571] = true }, 1
function WorldDBQuery(sql)
    if not sql:find("FROM `creature` WHERE `id1` = 300000", 1, true) or #ROWS == 0 then return nil end
    local rows, i = { (table.unpack or unpack)(ROWS) }, 1
    local function col(_, c) return rows[i][c + 1] end
    return { GetUInt32 = col, GetFloat = col, NextRow = function() i = i + 1; return i <= #rows end }
end
function WorldDBExecute(sql)
    local low = tonumber(sql:match("DELETE FROM `creature` WHERE `guid` = (%d+)"))
    for i = #ROWS, 1, -1 do if ROWS[i][1] == low then table.remove(ROWS, i) end end
end
local function live(low, map, x, y, z)
    local c = object({ gone = false, GetGUID = function() return "guid" .. low end,
        GetDBTableGUIDLow = function() return low end, GetMapId = function() return map end,
        GetX = function() return x end, GetY = function() return y end, GetZ = function() return z end,
        GetDisplayId = function() return 24877 end })
    c.DespawnOrUnsummon = function(self) self.gone = true end
    return c
end
function PerformIngameSpawn(_, entry, map, _, x, y, z, o, save)
    assert(entry == 300000 and save == true)
    if not LOADED[map] then return nil end
    local low = 9300000 + NEXT
    NEXT = NEXT + 1
    ROWS[#ROWS + 1] = { low, map, x, y, z, o }
    return live(low, map, x, y, z)
end

dofile(arg[1])

local old = live(9201424, 1, 1653.69, -4438.01, 17.48)
AI(nil, old)
assert(not old.gone, "nobody is judged before the first pass")
TICKS[10000]()
assert(#ROWS == 2 and not stopped, "two placed, Orgrimmar still to do")
AI(nil, old)
assert(old.gone, "Orgrimmar's sunk one goes though the new spot is half a yard away")
LOADED[1] = true
TICKS[10000]()
assert(#ROWS == 3 and stopped, "one Cromi a spot, and the placing stops")
local seen = {}
for _, r in ipairs(ROWS) do
    assert(r[1] > 9300000 and not seen[r[2]], "only new ones, one a map")
    seen[r[2]] = true
    local moved = live(r[1], r[2], r[3] + 5, r[4], r[5])
    AI(nil, moved)
    assert(not moved.gone, "a kept one is never despawned, wherever she stands")
end

-- The script loads again: nothing is removed or placed twice.
local before = NEXT
stopped = false
dofile(arg[1])
TICKS[10000]()
assert(#ROWS == 3 and NEXT == before and stopped, "a reload changes nothing")
for _, line in ipairs(LOG) do assert(not line:find("failed"), line) end
print("cromi_test: ok")
