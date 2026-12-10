-- Mock world for rustwrath_junk_bag.lua (no server): loot, mod-junk-to-gold, the Junk Bag, TAKE,
-- and the crash journal (a simulated crash reloads the script over the character's last save).
-- Run junk_bag_test.py.
local T = {
    [1411] = { q = 0, c = 2, sell = 68, stack = 1, name = "Withered Staff" },
    [1418] = { q = 0, c = 4, sell = 9, stack = 1, name = "Worn Leather Belt" },
    [2081] = { q = 0, c = 4, sell = 0, stack = 1, name = "Monster - Torch" },
    [878] = { q = 0, c = 7, sell = 56, stack = 20, name = "Fist-sized Spinneret" },
    [555] = { q = 0, c = 15, sell = 8, stack = 20, name = "Rough Vulture Feathers" },
    [2928] = { q = 0, c = 15, sell = 5, stack = 20, name = "Dust of Decay" },
    [1412] = { q = 0, c = 2, sell = 49, stack = 1, name = "Crude Bastard Sword" }, -- made a catalyst below
    [25] = { q = 1, c = 2, sell = 7, stack = 1, name = "Worn Shortsword" },
    [192] = { q = 0, c = 2, sell = 500, stack = 1, name = "Martin's Broken Staff", quest = true },
}
local EVENTS, HOOKS, SERVER, MAIL, EXEC = {}, {}, {}, {}, {}
local DB = { junk = {}, journal = {}, next_id = 1 } -- the characters DB, in memory
local SAVED, CRASH -- the character's last save, and where the next simulated crash stops
function PrintInfo(s) end

local function query_result(rows, cols)
    local cur = 1
    local function row() return rows[cur] end
    return {
        GetUInt32 = function(_, i) return row()[cols[i + 1]] end,
        GetString = function(_, i) return row()[cols[i + 1]] end,
        NextRow = function() cur = cur + 1; return rows[cur] ~= nil end,
    }
end

local function junk_key(guid, slot) return guid .. ":" .. slot end

-- Applies the exact SQL the script sends (the mock is not a database). CRASH stops at a chosen
-- statement, as the server dying there would.
function CharDBExecute(s)
    table.insert(EXEC, s)
    local stop = (CRASH == "journal_delete" and "DELETE FROM `rw_junk_bag_journal`")
        or (CRASH == "junk_delete" and "DELETE FROM `rw_junk_bag` WHERE")
    if stop and s:find(stop, 1, true) then
        CRASH = nil
        error("simulated crash at " .. stop)
    end
    local g, slot, e, c = s:match("REPLACE INTO `rw_junk_bag`.*VALUES %((%d+), (%d+), (%d+), (%d+)%)")
    if g then
        DB.junk[junk_key(tonumber(g), tonumber(slot))] = { entry = tonumber(e), count = tonumber(c) }
        return
    end
    g, slot = s:match("DELETE FROM `rw_junk_bag` WHERE `guid` = (%d+) AND `slot` = (%d+)")
    if g then
        DB.junk[junk_key(tonumber(g), tonumber(slot))] = nil
        return
    end
    local g2, op, ig, sl, be, bc, mv, hv = s:match("INSERT INTO `rw_junk_bag_journal`.*VALUES %((%d+), '(%a+)', (%d+), (%d+), (%d+), (%d+), (%d+), (%d+)%)")
    if g2 then
        DB.journal[#DB.journal + 1] = {
            id = DB.next_id, guid = tonumber(g2), op = op, item_guid = tonumber(ig), slot = tonumber(sl),
            before_entry = tonumber(be), before_count = tonumber(bc), moved = tonumber(mv), have = tonumber(hv),
        }
        DB.next_id = DB.next_id + 1
        return
    end
    g = s:match("DELETE FROM `rw_junk_bag_journal` WHERE `guid` = (%d+)")
    if g then
        local keep = {}
        for _, r in ipairs(DB.journal) do
            if r.guid ~= tonumber(g) then keep[#keep + 1] = r end
        end
        DB.journal = keep
    end
end

function CharDBQuery(s)
    local g = s:match("FROM `rw_junk_bag_journal` WHERE `guid` = (%d+)")
    if g then
        local rows = {}
        for _, r in ipairs(DB.journal) do
            if r.guid == tonumber(g) then rows[#rows + 1] = r end
        end
        table.sort(rows, function(a, b) return a.id > b.id end) -- ORDER BY id DESC
        if #rows == 0 then return nil end
        return query_result(rows, { "id", "op", "item_guid", "slot", "before_entry", "before_count", "moved", "have" })
    end
    g = s:match("FROM `rw_junk_bag` WHERE `guid` = (%d+)")
    if g then
        local rows = {}
        for key, v in pairs(DB.junk) do
            local jg, slot = key:match("^(%d+):(%d+)$")
            if tonumber(jg) == tonumber(g) then
                rows[#rows + 1] = { slot = tonumber(slot), entry = v.entry, count = v.count }
            end
        end
        table.sort(rows, function(a, b) return a.slot < b.slot end)
        if #rows == 0 then return nil end
        return query_result(rows, { "slot", "entry", "count" })
    end
end
function WorldDBQuery(s)
    if s:find("quest_template", 1, true) then
        local rows = {}
        for e, t in pairs(T) do
            if t.quest then rows[#rows + 1] = { entry = e } end
        end
        if #rows == 0 then return nil end
        return query_result(rows, { "entry" })
    end
    local e = tonumber(s:match("= (%d+)"))
    return { GetInt32 = function() return T[e].stack end }
end
function GetItemTemplate(e)
    local t = T[e]
    if not t then return nil end
    return { GetQuality = function() return t.q end, GetClass = function() return t.c end,
        GetSellPrice = function() return t.sell end }
end
function GetItemLink(e) return "[" .. T[e].name .. "]" end
function CreateLuaEvent(fn) table.insert(EVENTS, fn) end
function RegisterPlayerEvent(id, fn) HOOKS[id] = fn end
function RegisterServerEvent(id, fn) SERVER[id] = fn end
function SendMail(_, _, _, _, _, _, _, _, e, n) table.insert(MAIL, { e, n }) end

local P
local next_guid = 100
local function new_item(e, n, bag, slot, guid)
    next_guid = next_guid + 1
    local it = { guid = guid or next_guid, entry = e, count = n, bag = bag, slot = slot }
    return setmetatable(it, { __index = {
        GetEntry = function(s) return s.entry end, GetCount = function(s) return s.count end,
        GetGUIDLow = function(s) return s.guid end, GetGUID = function(s) return s.guid end,
        GetMaxStackCount = function(s) return T[s.entry].stack end, GetBagSize = function() return 0 end,
    } })
end

-- What the character's last save holds, and putting the player back to it after a crash.
local function snapshot(p)
    local inv = {}
    for _, it in pairs(p.inv) do
        inv[it.guid] = { guid = it.guid, entry = it.entry, count = it.count, bag = it.bag, slot = it.slot }
    end
    return { inv = inv, money = p.money }
end

local function restore(p, saved)
    p.inv = {}
    for _, it in pairs(saved.inv) do
        p.inv[it.guid] = new_item(it.entry, it.count, it.bag, it.slot, it.guid)
    end
    p.money = saved.money
end

local function make_player(bot)
    local p = { inv = {}, money = 0, msgs = {}, addon = {}, bot = bot, slots = 16 }
    local function find_slot()
        local used = {}
        for _, it in pairs(p.inv) do used[it.slot] = true end
        for s = 23, 23 + p.slots - 1 do if not used[s] then return s end end
    end
    p.store = function(e, n) -- StoreNewItem: merge, else a free slot; fires the store hook
        for _, it in pairs(p.inv) do
            if it.entry == e and it.count + n <= T[e].stack then
                it.count = it.count + n
                HOOKS[53](53, P, it, n)
                return it
            end
        end
        local s = find_slot()
        if not s then return nil end
        local it = new_item(e, n, 255, s)
        p.inv[it.guid] = it
        HOOKS[53](53, P, it, n)
        return it
    end
    return setmetatable(p, { __index = {
        GetGUIDLow = function() return 1 end, GetGUID = function() return 1 end,
        IsBot = function(s) return s.bot end,
        SendBroadcastMessage = function(s, t) table.insert(s.msgs, t) end,
        SendAddonMessage = function(s, _, t) table.insert(s.addon, t) end,
        GetItemByPos = function(s, bag, slot)
            for _, it in pairs(s.inv) do if it.bag == bag and it.slot == slot then return it end end
        end,
        GetItemByGUID = function(s, g) return s.inv[g] end,
        GetItemCount = function(s, e)
            local n = 0
            for _, it in pairs(s.inv) do if it.entry == e then n = n + it.count end end
            return n
        end,
        RemoveItem = function(s, it, n)
            if type(it) == "number" then error("by entry not mocked") end
            it.count = it.count - n
            if it.count <= 0 then s.inv[it.guid] = nil end
        end,
        AddItem = function(s, e, n) for _ = 1, n do if not s.store(e, 1) then break end end end,
        ModifyMoney = function(s, m) s.money = math.max(0, s.money + m) end,
        SaveToDB = function(s)
            if CRASH == "save" then
                CRASH = nil
                error("simulated crash before the save")
            end
            SAVED = snapshot(s)
        end,
        GetSelection = function(s) return s.sel end,
        GetDistance = function(_, u) return u.dist end,
    } })
end
function GetPlayerByGUID() return P end

local function tick()
    while #EVENTS > 0 do
        local list = EVENTS
        EVENTS = {}
        for _, fn in ipairs(list) do fn() end
    end
end

local MODULE = true
local function loot(e, n)
    local it = P.store(e, n)
    assert(it, "no room")
    HOOKS[32](32, P, it, n, 0)
    if MODULE and T[e].q == 0 then -- mod-junk-to-gold, after ALE
        P.money = P.money + T[e].sell * n
        P.inv[it.guid] = nil
    end
    tick()
end

local function alchemy(on)
    if not on then
        RustWrathAlchemy, RUSTWRATH_ALCHEMY_DATA = nil, nil
        return
    end
    RUSTWRATH_ALCHEMY_DATA = { bases = { { item = 3371 } }, catalysts = { { entry = 2928 }, { entry = 1412 } } }
    RustWrathAlchemy = { catalog = function() return true end, items = {},
        profile = function(e)
            local c = T[e] and T[e].c
            if c == 0 or c == 3 or c == 5 or c == 7 or c == 15 then return {} end
        end }
end

local results = {}
local function check(name, ok)
    table.insert(results, (ok and "PASS " or "FAIL ") .. name)
end

local function fresh(bot)
    DB = { junk = {}, journal = {}, next_id = 1 }
    P = make_player(bot)
    HOOKS[3](3, P)
    SAVED = snapshot(P)
end

-- The server died at CRASH: memory is gone, the character is back at its last save, the DB stays.
local function crash()
    restore(P, SAVED)
    dofile(SCRIPT) -- a fresh script state, as after a restart
    HOOKS[3](3, P) -- login: the journal is reconciled
end

dofile(SCRIPT)
alchemy(true)
local J = RustWrathJunkBag

fresh()
loot(1411, 1)
check("sellable weapon sold by module", P.money == 68 and J.count(P, 1411) == 0 and P:GetItemCount(1411) == 0)

fresh()
loot(878, 3)
check("reagent kept: sale reversed", P.money == 0 and J.count(P, 878) == 3 and P:GetItemCount(878) == 0)

fresh()
loot(2081, 1)
check("no sell price: kept", P.money == 0 and J.count(P, 2081) == 1)

fresh()
loot(1412, 1)
check("grey weapon that is a catalyst: kept", P.money == 0 and J.count(P, 1412) == 1)

fresh()
loot(25, 1)
check("white item: untouched", P:GetItemCount(25) == 1 and J.count(P, 25) == 0)

fresh()
P.store(1411, 1)
tick()
check("bought sellable grey: collected, not sold", P.money == 0 and J.count(P, 1411) == 1)

MODULE = false
fresh()
loot(1411, 1)
check("module gone: script sells", P.money == 68 and P:GetItemCount(1411) == 0 and J.count(P, 1411) == 0)
fresh()
loot(555, 5)
check("module gone: reagent collected", P.money == 0 and J.count(P, 555) == 5 and P:GetItemCount(555) == 0)
MODULE = true

fresh()
for _ = 1, 16 do loot(2081, 1) end
check("16 slots filled", J.count(P, 2081) == 16 and P:GetItemCount(2081) == 0)
loot(878, 2)
check("junk full: kept in bags, not sold", P.money == 0 and P:GetItemCount(878) == 2 and J.count(P, 878) == 0)
loot(878, 3)
check("junk full: merged stack restored whole", P.money == 0 and P:GetItemCount(878) == 5 and #MAIL == 0)

fresh()
loot(555, 15)
loot(555, 10)
check("stack rules: 20 + 5 in two slots", J.count(P, 555) == 25)
SERVER[30](30, P, 7, "RWJUNK", "TAKE\t1", P)
tick()
check("TAKE: slot 1 to bags, not collected again", P:GetItemCount(555) == 20 and J.count(P, 555) == 5)
check("take api", J.take(P, 555, 3) == 3 and J.count(P, 555) == 2)

alchemy(false)
fresh()
loot(1411, 1)
check("alchemy not loaded: nothing sellable", P.money == 0 and J.count(P, 1411) == 1)
alchemy(true)

fresh(true)
loot(878, 1)
check("bot: untouched (module sells)", P.money == 56 and J.count(P, 878) == 0)

fresh()
SERVER[30](30, P, 7, "RWJUNK", "HELLO", P)
loot(878, 1)
tick()
local sent = table.concat(P.addon, "|")
check("window updates: " .. sent, sent:find("BAG\t16\t1") ~= nil and sent:find("ITEMS\t1:878:1") ~= nil)

-- The window's hand verbs: PUT (drag a bag item onto the Junk view), MOVE, SELL.
local function say_(text)
    SERVER[30](30, P, 7, "RWJUNK", text, P)
    tick()
end

fresh()
local it = new_item(1411, 1, 255, 24) -- backpack slot 2 (client numbering)
P.inv[it.guid] = it
local white = new_item(25, 1, 255, 25)
P.inv[white.guid] = white
say_("PUT\t0\t2")
say_("PUT\t0\t3")
check("PUT: grey in, white refused", P:GetItemCount(1411) == 0 and J.count(P, 1411) == 1
    and P:GetItemCount(25) == 1 and J.count(P, 25) == 0)

-- A grey quest item a vendor buys: the module's sale is reversed and it stays in the bags, where
-- the quest counts it; with the module gone it is not sold either; PUT and COLLECT leave it.
fresh()
loot(192, 1)
check("quest grey: sale reversed, kept in bags", P.money == 0 and P:GetItemCount(192) == 1 and J.count(P, 192) == 0)
MODULE = false
fresh()
loot(192, 1)
check("quest grey, module gone: not sold", P.money == 0 and P:GetItemCount(192) == 1 and J.count(P, 192) == 0)
MODULE = true
fresh()
local qi = new_item(192, 1, 255, 24)
P.inv[qi.guid] = qi
say_("PUT\t0\t2")
say_("COLLECT")
check("quest grey: PUT and COLLECT leave it", P:GetItemCount(192) == 1 and J.count(P, 192) == 0)

fresh()
loot(555, 15)
loot(555, 10) -- slots 1 (20) and 2 (5)
say_("MOVE\t2\t1") -- slot 1 is full: a swap
say_("MOVE\t1\t5") -- into an empty slot
say_("MOVE\t2\t5") -- 20 onto 5: 15 merge, 5 stay
local sent2 = table.concat(P.addon, "|")
check("MOVE: swap, move, merge", J.count(P, 555) == 25 and sent2:find("ITEMS\t2:555:5,5:555:20") ~= nil)

-- Smaller bags after a fill: slot 20 is past the 16-slot capacity, and the window still shows it.
fresh()
DB.junk[junk_key(1, 20)] = { entry = 555, count = 3 }
HOOKS[3](3, P)
P.addon = {}
say_("HELLO")
local sent3 = table.concat(P.addon, "|")
check("shrunk bags: window shows the last used slot", sent3:find("BAG\t20\t1") ~= nil
    and sent3:find("ITEMS\t20:555:3") ~= nil)

fresh()
loot(878, 3)
say_("SELL\t1")
local refused = P.money == 0 and J.count(P, 878) == 3
P.sel = { dist = 4, ToCreature = function(s) return s end, GetNPCFlags = function() return 128 + 1 end }
say_("SELL\t1")
check("SELL: only at a vendor", refused and P.money == 168 and J.count(P, 878) == 0)

-- Quiet: a kept item says nothing; a real sale is reported once, worded as the module words it.
fresh()
loot(878, 2)
loot(1411, 1)
loot(1418, 1)
local all = table.concat(P.addon, "|")
check("quiet: no chat, SOLD only for real sales: " .. all, #P.msgs == 0
    and all:find("SOLD\t%[Withered Staff%] sold for 68 copper%.") ~= nil
    and all:find("SOLD\t%[Worn Leather Belt%]") ~= nil
    and all:find("Spinneret") == nil)

-- S02-01: with mod-ale's SendRW the window goes over the RustWrath channel; without it (an older
-- server) every line stays an addon whisper to oneself.
fresh()
local rw = {}
P.SendRW = function(_, prefix, text) rw[#rw + 1] = prefix .. "\t" .. text end
SERVER[30](30, P, 7, "RWJUNK", "HELLO", P)
tick()
check("SendRW present: the window uses the channel", #rw > 0 and #P.addon == 0
    and rw[1]:find("^RWJUNK\tBAG\t16\t", 1) ~= nil)

fresh()
SERVER[30](30, P, 7, "RWJUNK", "HELLO", P)
tick()
check("SendRW absent: the window falls back to whispers", #P.addon > 0
    and P.addon[1]:find("^BAG\t16\t", 1) ~= nil)

-- The journal: a crash between a Junk Bag write and the character save reconciles at login.

fresh()
loot(878, 2)
check("journal: empty after a committed move", #DB.journal == 0)

-- A collect that crashes before the save: the stack is still in the saved bags, so the Junk Bag
-- copy is undone at login.
fresh()
local it = new_item(878, 3, 255, 23) -- backpack slot 1
P.inv[it.guid] = it
SAVED = snapshot(P)
CRASH = "save"
pcall(function() say_("PUT\t0\t1") end)
check("crash setup: Junk Bag row written, save not reached", #DB.journal == 1 and DB.junk["1:1"] ~= nil)
crash()
check("IN crash before the save: Junk Bag undone, stack back in the bags",
    RustWrathJunkBag.count(P, 878) == 0 and P:GetItemCount(878) == 3 and #DB.journal == 0)

-- A collect that crashes after the save, before the journal row is dropped: the saved bags no
-- longer hold the stack, so the Junk Bag row stays.
fresh()
it = new_item(878, 3, 255, 23)
P.inv[it.guid] = it
SAVED = snapshot(P)
CRASH = "journal_delete"
pcall(function() say_("PUT\t0\t1") end)
crash()
check("IN crash after the save: the Junk Bag keeps the stack",
    RustWrathJunkBag.count(P, 878) == 3 and P:GetItemCount(878) == 0 and #DB.journal == 0)

-- A merge rolled back: the slot goes back to its count before the crashed collect, not to zero.
fresh()
loot(878, 5) -- Junk Bag slot 1 = 5
it = new_item(878, 3, 255, 23)
P.inv[it.guid] = it
SAVED = snapshot(P)
CRASH = "save"
pcall(function() say_("PUT\t0\t1") end)
crash()
check("IN crash on a merge: slot restored to its earlier count",
    RustWrathJunkBag.count(P, 878) == 5 and P:GetItemCount(878) == 3)

-- A partial collect that crashes after the save: the source stack is shorter in the saved bags,
-- so the removal was saved and the stored part must stay (the GUID alone still exists).
fresh()
for _ = 1, 15 do loot(2081, 1) end -- Junk Bag slots 1-15 (stack size 1)
loot(878, 18) -- slot 16: 18 of 20
it = new_item(878, 3, 255, 23)
P.inv[it.guid] = it
SAVED = snapshot(P)
CRASH = "journal_delete"
pcall(function() say_("PUT\t0\t1") end)
crash()
check("IN partial crash after the save: the stored part stays",
    RustWrathJunkBag.count(P, 878) == 20 and P:GetItemCount(878) == 1)

-- A take that crashes after the save, before the Junk Bag row is dropped: the saved bags hold
-- the stack, so the row is removed at login (no dupe).
fresh()
loot(878, 3)
SAVED = snapshot(P)
CRASH = "junk_delete"
pcall(function() say_("TAKE\t1") end)
crash()
check("OUT crash after the save: take finished, no dupe",
    RustWrathJunkBag.count(P, 878) == 0 and P:GetItemCount(878) == 3 and #DB.journal == 0)

-- A take that crashes before the save: the saved bags do not hold the stack, so the Junk Bag
-- row stays and nothing is lost.
fresh()
loot(878, 3)
SAVED = snapshot(P)
CRASH = "save"
pcall(function() say_("TAKE\t1") end)
crash()
check("OUT crash before the save: Junk Bag keeps the stack, bags unchanged",
    RustWrathJunkBag.count(P, 878) == 3 and P:GetItemCount(878) == 0 and #DB.journal == 0)

return table.concat(results, "\n")
