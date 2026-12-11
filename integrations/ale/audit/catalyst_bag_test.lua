-- Mock-world test for rustwrath_catalyst_bag.lua: new catalysts go in one tick later, grey and
-- other items stay, the stack rules, taking out, the window protocol, alchemy's count and take, a
-- full bag, and the crash journal at login. Run:
--   python run_lua_test.py catalyst_bag_test.lua ../rustwrath_catalyst_bag.lua
local EVENTS, SERVER_EVENTS, TIMERS = {}, {}, {}
function PrintInfo() end
function RegisterPlayerEvent(ev, fn) EVENTS[ev] = fn end
function RegisterServerEvent(ev, fn) SERVER_EVENTS[ev] = fn end
function CreateLuaEvent(fn, ms, times) TIMERS[#TIMERS + 1] = { fn = fn, ms = ms, times = times } end
local function run_timers()
    while #TIMERS > 0 do
        local t = table.remove(TIMERS, 1)
        t.fn()
    end
end
function GetItemLink(entry) return "[item " .. entry .. "]" end

-- Templates: quality per entry (2589 Linen Cloth white, 1234 a grey catalyst-listed item).
local QUALITY = { [1234] = 0 }
function GetItemTemplate(entry)
    return { GetQuality = function() return QUALITY[entry] or 1 end }
end
local function result(rows)
    if not rows or #rows == 0 then return nil end
    local i = 1
    return {
        GetUInt32 = function(_, c) return rows[i][c + 1] end,
        GetInt32 = function(_, c) return rows[i][c + 1] end,
        GetString = function(_, c) return tostring(rows[i][c + 1]) end,
        NextRow = function() i = i + 1; return i <= #rows end,
    }
end
function WorldDBQuery(sql)
    if sql:find("SELECT `stackable`") then return result({ { 20 } }) end
    return nil
end

-- The two tables, in memory.
local ROWS, JOURNAL = {}, {} -- [slot] = { entry, count }; list of journal rows
local function db(sql)
    local g, s, e, c = sql:match("REPLACE INTO `rw_catalyst_bag` .-VALUES %((%d+), (%d+), (%d+), (%d+)%)")
    if g then ROWS[tonumber(s)] = { tonumber(e), tonumber(c) }; return nil end
    local dg, ds = sql:match("DELETE FROM `rw_catalyst_bag` WHERE `guid` = (%d+) AND `slot` = (%d+)")
    if dg then ROWS[tonumber(ds)] = nil; return nil end
    if sql:find("SELECT `slot`, `entry`, `count` FROM `rw_catalyst_bag`") then
        local rows = {}
        for slot, r in pairs(ROWS) do rows[#rows + 1] = { slot, r[1], r[2] } end
        return result(rows)
    end
    local j = { sql:match("INSERT INTO `rw_catalyst_bag_journal`.-VALUES %((%d+), '(%a+)', (%d+), (%d+), (%d+), (%d+), (%d+), (%d+)%)") }
    if j[1] then
        JOURNAL[#JOURNAL + 1] = { 0, j[2], tonumber(j[3]), tonumber(j[4]), tonumber(j[5]), tonumber(j[6]), tonumber(j[7]), tonumber(j[8]) }
        return nil
    end
    if sql:find("DELETE FROM `rw_catalyst_bag_journal`") then JOURNAL = {}; return nil end
    if sql:find("FROM `rw_catalyst_bag_journal`") then
        local rows = {}
        for i = #JOURNAL, 1, -1 do rows[#rows + 1] = JOURNAL[i] end
        return result(rows)
    end
    return nil
end
CharDBQuery, CharDBExecute = db, db

local fails = 0
local function check(cond, what)
    if not cond then fails = fails + 1; print("FAIL: " .. what) end
end

RUSTWRATH_ALCHEMY_DATA = { catalysts = {
    { entry = 17033, rarity = "common" }, { entry = 814000, rarity = "rare", new = true }, { entry = 1234 },
} }

-- Items and a player (backpack slots 23-38 only).
local next_guid = 100
local POS = {}
local function new_item(entry, n)
    next_guid = next_guid + 1
    local it = { entry = entry, guid = next_guid, n = n or 1 }
    it.GetEntry = function() return entry end
    it.GetGUIDLow = function() return it.guid end
    it.GetGUID = function() return "I" .. it.guid end
    it.GetCount = function() return it.n end
    it.GetMaxStackCount = function() return 20 end
    return it
end
local function place(it)
    for s = 23, 38 do
        if not POS["255:" .. s] then POS["255:" .. s] = it; return it end
    end
end
local MSG, LINES, SAVED, FULL = {}, {}, 0, false
local player = {
    GetGUIDLow = function() return 7 end, GetGUID = function() return "P7" end,
    GetItemByPos = function(_, bag, slot) return POS[bag .. ":" .. slot] end,
    GetItemByGUID = function(_, g)
        for _, it in pairs(POS) do if "I" .. it.guid == g then return it end end
    end,
    SendBroadcastMessage = function(_, t) MSG[#MSG + 1] = t end,
    SendRW = function(_, prefix, line) if prefix == "RWCATBAG" then LINES[#LINES + 1] = line end end,
    SaveToDB = function() SAVED = SAVED + 1 end,
    RemoveItem = function(_, it, n)
        for k, v in pairs(POS) do
            if v == it then
                v.n = v.n - (n or 1)
                if v.n <= 0 then POS[k] = nil end
            end
        end
    end,
    GetItemCount = function(_, entry)
        local n = 0
        for _, it in pairs(POS) do if it.entry == entry then n = n + it.n end end
        return n
    end,
}
-- AddItem as the store does: fires the store hook for what it makes.
player.AddItem = function(_, entry, n)
    if FULL then return nil end
    local it = place(new_item(entry, n))
    if it then EVENTS[53](53, player, it, 0) end
    return it
end
function GetPlayerByGUID(g) return g == "P7" and player or nil end

dofile(arg[1])
local B = RustWrathCatalystBag
check(B and EVENTS[32] and EVENTS[53] and EVENTS[3] and SERVER_EVENTS[30], "loaded and hooked")

-- Loot: a catalyst goes in one tick later; Linen Cloth and the grey listed item stay.
local cat = place(new_item(814000, 3))
local linen = place(new_item(2589, 5))
local grey = place(new_item(1234, 1))
EVENTS[32](32, player, cat, 3)
EVENTS[32](32, player, linen, 5)
EVENTS[32](32, player, grey, 1)
check(POS["255:23"] == cat, "still in the bags until the next tick")
run_timers()
check(not POS["255:23"] and ROWS[1] and ROWS[1][1] == 814000 and ROWS[1][2] == 3, "the catalyst went in")
check(POS["255:24"] == linen and POS["255:25"] == grey, "other and grey items stay")
check(SAVED == 1 and #JOURNAL == 0, "saved, journal cleared")

-- Stack rules: 19 more merge to 20, the rest opens a slot.
EVENTS[53](53, player, place(new_item(814000, 19)), 0)
run_timers()
check(ROWS[1][2] == 20 and ROWS[2] and ROWS[2][2] == 2, "stacks to 20, then a new slot")

-- Alchemy: count and take (the last slots first).
check(B.count(player, 814000) == 22, "count across stacks")
check(B.take(player, 814000, 3) == 3 and B.count(player, 814000) == 19 and not ROWS[2] and ROWS[1][2] == 19,
    "take spends the last slot first")

-- Window: HELLO lists it; TAKE puts the stack in the bags without it coming straight back.
LINES = {}
SERVER_EVENTS[30](30, player, 7, "RWCATBAG", "HELLO", player)
check(LINES[1] == "BAG\t48\t1" and LINES[2] == "ITEMS\t1:814000:19" and LINES[3] == "END",
    "HELLO lists the bag: " .. table.concat(LINES, " | "))
check(SERVER_EVENTS[30](30, player, 7, "RWJUNK", "HELLO", player) == nil, "other prefixes pass")
SERVER_EVENTS[30](30, player, 7, "RWCATBAG", "TAKE\t1", player)
run_timers()
check(not ROWS[1] and player:GetItemCount(814000) == 19, "TAKE: out into the bags")
run_timers()
check(player:GetItemCount(814000) == 19 and not ROWS[1], "a taken stack is not collected again")

-- PUT by hand: a catalyst goes in, a non-catalyst is refused.
local slot_of
for k, v in pairs(POS) do if v.entry == 814000 then slot_of = tonumber(k:match(":(%d+)")) end end
LINES = {}
SERVER_EVENTS[30](30, player, 7, "RWCATBAG", "PUT\t0\t" .. (slot_of - 22), player)
run_timers()
check(ROWS[1] and ROWS[1][2] == 19 and player:GetItemCount(814000) == 0, "PUT: in by hand")
SERVER_EVENTS[30](30, player, 7, "RWCATBAG", "PUT\t0\t2", player)
run_timers()
check(LINES[#LINES - 3] == "ERR\tOnly alchemy catalysts go in the Catalyst Bag." or table.concat(LINES, "|"):find("Only alchemy catalysts"),
    "PUT refuses Linen Cloth")
-- MOVE into an empty slot.
SERVER_EVENTS[30](30, player, 7, "RWCATBAG", "MOVE\t1\t5", player)
run_timers()
check(ROWS[5] and ROWS[5][2] == 19 and not ROWS[1], "MOVE")

-- COLLECT sweeps a catalyst the player took out earlier.
POS["255:30"] = new_item(17033, 4)
SERVER_EVENTS[30](30, player, 7, "RWCATBAG", "COLLECT", player)
run_timers()
check(not POS["255:30"] and B.count(player, 17033) == 4, "COLLECT sweeps the bags")

-- Crash journal: an IN whose removal never reached the save is undone at login.
EVENTS[4](4, player)
local again = place(new_item(17033, 4))
JOURNAL = { { 0, "IN", again.guid, 9, 0, 0, 0, 4 } }
ROWS[9] = { 17033, 4 }
EVENTS[3](3, player)
check(not ROWS[9] and #JOURNAL == 0, "a half-done move is undone at login")

-- A full bag leaves the item in the bags.
for s = 1, 48 do ROWS[s] = { 17033, 20 } end
EVENTS[4](4, player)
EVENTS[3](3, player)
local extra = place(new_item(814000, 1))
EVENTS[32](32, player, extra, 1)
run_timers()
check(POS["255:" .. (function() for k, v in pairs(POS) do if v == extra then return k:match(":(%d+)") end end end)()] == extra,
    "a full bag: the catalyst stays in the bags")

if fails == 0 then
    print("catalyst_bag_test: all checks passed")
else
    print(string.format("catalyst_bag_test: %d checks failed", fails))
    os.exit(1)
end
