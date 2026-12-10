-- Mock world for rustwrath_fishing.lua (no server): the bite model, the bobber watch, the press,
-- the escape and the Fine swap. Run fishing_test.py.

local EVENTS, HOOKS, SERVER, GO_HOOKS = {}, {}, {}, {}
local CLOCK = 1000000
local BOBBERS = {}       -- what GetGameObjectsInRange answers
local ZONE_SKILL = { [12] = 75, [1519] = 1 } -- area/zone id -> skill_fishing_base_level
local INSERTS = {}       -- Fine fish INSERT texts
local APPLIED = {}       -- ids loaded live through the rw_native bridge
local PACKETS = {}       -- CreatePacket results
local LOG = {}
function PrintInfo(t) LOG[#LOG + 1] = t end
function GetCurrTime() return CLOCK end
function CreateLuaEvent(fn) table.insert(EVENTS, fn) end
function RegisterPlayerEvent(id, fn) HOOKS[id] = fn end
function RegisterServerEvent(id, fn) SERVER[id] = fn end
function RegisterGameObjectEvent(entry, id, fn)
    GO_HOOKS[entry] = GO_HOOKS[entry] or {}
    GO_HOOKS[entry][id] = fn
end
function CreatePacket(opcode, size) return { opcode = opcode, size = size } end
function GetPlayersInWorld() return {} end

local COLUMNS = { "entry", "class", "subclass", "name", "displayid", "Quality", "BuyPrice", "SellPrice",
    "stackable", "spellid_1", "spelltrigger_1", "Material", "description" }
local function query(cols)
    return { GetUInt32 = function(_, i) return cols[i + 1] or 0 end,
        GetInt32 = function(_, i) return cols[i + 1] or 0 end,
        GetString = function(_, i) return tostring(cols[i + 1]) end }
end
function WorldDBQuery(sql)
    if sql:find("information_schema.COLUMNS", 1, true) then -- the item_template column list
        local list = {}
        for _, name in ipairs(COLUMNS) do list[#list + 1] = { name } end
        local at = 1
        return { GetString = function(_, i) return list[at][i + 1] end,
            NextRow = function() at = at + 1; return at <= #list end }
    end
    local zone = sql:match("skill_fishing_base_level WHERE entry = (%d+)")
    if zone then
        local skill = ZONE_SKILL[tonumber(zone)]
        if not skill then return nil end
        return query({ skill })
    end
    local fine = sql:match("SELECT description FROM item_template WHERE entry = (%d+)")
    if fine then return nil end -- no Fine row yet: the load makes them
    if sql:find("INSERT INTO item_template", 1, true) then
        INSERTS[#INSERTS + 1] = sql
        return nil
    end
    return nil
end
function rw_native_apply(table_name, id)
    assert(table_name == "item_template")
    APPLIED[#APPLIED + 1] = id
    return true
end
function GetItemTemplate() return nil end

local P
local function make_player()
    local p = { addon = {}, rw = {}, msgs = {}, bags = {}, skill = 75, packets = {},
        interrupted = 0, full = false, items = {} }
    return setmetatable(p, { __index = {
        GetGUIDLow = function() return 7 end, GetGUID = function() return 700 end,
        -- S02-01: only our client can show the Bite panel and answer the press.
        HasRWChannel = function(s) return s.channel ~= false end,
        GetSkillValue = function(s) return s.skill end,
        GetGameObjectsInRange = function() return BOBBERS end,
        GetDistance = function(_, go) return go.d or 0 end,
        SendAddonMessage = function(s, _, text) table.insert(s.addon, text) end,
        SendRW = function(s, _, text) table.insert(s.rw, text) end,
        SendBroadcastMessage = function(s, t) table.insert(s.msgs, t) end,
        SendPacket = function(s, pkt) table.insert(s.packets, pkt) end,
        InterruptSpell = function(s) s.interrupted = s.interrupted + 1 end,
        GetItemCount = function(s, e) return s.bags[e] or 0 end,
        -- ALE's RemoveItem takes an Item or an entry.
        RemoveItem = function(s, what, n)
            local e = type(what) == "table" and what.entry or what
            assert((s.bags[e] or 0) >= n, "removing more than held")
            s.bags[e] = s.bags[e] - n
        end,
        AddItem = function(s, e, n)
            -- Full bags still take more of a stack the player already has (0 counts as held).
            if s.full and not s.bags[e] then return nil end
            s.bags[e] = (s.bags[e] or 0) + n
            local item = { entry = e }
            s.items[#s.items + 1] = item
            return item
        end,
    } })
end
function GetPlayerByGUID() return P end

local function tick()
    local guard = 0
    while #EVENTS > 0 do
        guard = guard + 1
        assert(guard < 1000, "event loop does not settle")
        local list = EVENTS
        EVENTS = {}
        for _, fn in ipairs(list) do fn() end
    end
end

dofile(SCRIPT)
tick() -- the deferred Fine fish load
local F = RustWrathFishing

-- A bobber that is ready (loot state GO_READY) and near the player.
local function bobber(low, d, area, zone)
    return { low = low or 500, d = d or 5, state = 1, despawned = false,
        GetGUID = function(self) return self.low end,
        GetGUIDLow = function(self) return self.low end,
        GetLootState = function(self) return self.state end,
        GetAreaId = function() return area or 12 end,
        GetZoneId = function() return zone or 1519 end,
        Despawn = function(self) self.despawned = true end }
end
local function spell(entry) return { GetEntry = function() return entry end } end
local function item(entry) return { entry = entry, GetEntry = function(self) return self.entry end } end
local function send(msg)
    SERVER[30](30, P, 7, "RWFISH", msg, P)
end
local function clear()
    for k in pairs(F.BITE) do F.BITE[k] = nil end
    for k in pairs(F.WATCH) do F.WATCH[k] = nil end
    EVENTS = {}
    P = make_player()
end
local function cast(entry)
    HOOKS[5](5, P, spell(entry or 7620))
end
local function use(go)
    return GO_HOOKS[35591][14](14, go, P)
end
local function loot(go, it, n)
    HOOKS[32](32, P, it, n or 1, go.GetGUID(go))
end

local results = {}
local function case(name, fn)
    local ok, err = pcall(fn)
    table.insert(results, (ok and "PASS " or "FAIL ") .. name .. (ok and "" or (": " .. tostring(err))))
end
local function eq(a, b, what)
    if a ~= b then error((what or "value") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end

case("bite odds by skill margin: a better margin turns a Nibble into a Heavy Pull", function()
    local low, mid, high = F.bite_weights(-10), F.bite_weights(100), F.bite_weights(200)
    eq(low.heavy, 5, "low heavy")
    eq(mid.heavy, 30, "mid heavy")
    eq(high.heavy, 50, "high heavy")
    assert(high.nibble < low.nibble, "nibble falls as the margin rises")
    -- The pick walks the weights in order: 1 is a Nibble, the last point a Heavy Pull.
    local w = F.bite_weights(0)
    eq(F.pick_bite(0, function() return 1 end), "nibble", "first point")
    eq(F.pick_bite(0, function() return w.nibble + w.tug + w.heavy end), "heavy", "last point")
    eq(F.pick_bite(0, function() return w.nibble + 1 end), "tug", "first tug point")
end)

case("each outcome row", function()
    eq(F.outcome("tug", "hook", 80), "fine", "right key, good press")
    eq(F.outcome("nibble", "hook", 50), "fine", "50 is a good press")
    eq(F.outcome("tug", "hook", 49), "plain", "right key, poor press")
    eq(F.outcome("nibble", "strike", 100), "plain", "wrong key on a Nibble")
    eq(F.outcome("tug", "strike", 100), "plain", "wrong key on a Tug")
    eq(F.outcome("heavy", "hook", 100), "fall", "wrong key on a Heavy Pull")
    eq(F.outcome("heavy", "strike", nil), "fall", "no press")
    eq(F.outcome("nibble", "hook", nil), "fall", "no press on a Nibble too")
end)

case("the Fine chance range", function()
    eq(F.fine_chance("tug", 0, 0), 0, "no press")
    eq(F.fine_chance("tug", 0, 49), 0, "below a good press")
    eq(F.fine_chance("tug", 0, 50), 5, "good press, no margin")
    eq(F.fine_chance("heavy", 0, 50), 10, "a Heavy Pull is worth more")
    eq(F.fine_chance("heavy", 100, 100), 60, "margin 40 (capped) + press 20")
    eq(F.fine_chance("nibble", -40, 50), 2, "a negative margin floors at zero base")
    local cap = F.K.FINE.cap
    F.K.FINE.cap = 0
    F.K.FINE.weight.heavy = 100
    eq(F.fine_chance("heavy", 1000, 100), 100, "capped at 100")
    F.K.FINE.cap, F.K.FINE.weight.heavy = cap, 20
end)

case("a Fishing cast starts the watch; another cast starts nothing", function()
    clear()
    cast(6672) -- something else
    eq(F.WATCH[7], nil, "no watch for another spell")
    eq(#EVENTS, 0, "no timer queued")
    cast()
    assert(F.WATCH[7], "a watch for Fishing")
    eq(#EVENTS, 1, "one timer")
end)

case("the ready bobber rolls the bite and sends BITE to its owner", function()
    clear()
    F.random = function() return 1 end
    BOBBERS = { bobber(500, 5) }
    cast()
    tick()
    eq(F.WATCH[7], nil, "watching stopped")
    eq(P.rw[1], "BITE\tnibble\t3000", "the client was told")
    eq(F.BITE[7].kind, "nibble", "state kind")
    eq(F.BITE[7].window, 3000, "state window")
    eq(F.BITE[7].margin, 0, "skill 75 over the area's 75")
    BOBBERS = {}
end)

case("a client that cannot answer keeps stock fishing: no watch, no bite, no escape", function()
    clear()
    P.channel = false -- a stock client, a dev boot without the layer, a playerbot
    BOBBERS = { bobber(500, 5) }
    cast()
    eq(F.WATCH[7], nil, "no watch")
    eq(#EVENTS, 0, "no timer")
    eq(use(BOBBERS[1]), nil, "the stock catch runs")
    eq(#P.packets, 0, "no escaped message")
    BOBBERS = {}
end)

case("the zone base skill is signed: an easy starting zone gives a real margin", function()
    clear()
    F.random = function() return 1 end
    ZONE_SKILL[14] = -70 -- a starting zone's row (skill_fishing_base_level.sql)
    BOBBERS = { bobber(500, 5, 14, 14) }
    cast()
    tick()
    eq(F.BITE[7].margin, 145, "skill 75 over -70")
    -- An area the table does not name falls back to the zone's row.
    clear()
    F.random = function() return 1 end
    BOBBERS = { bobber(500, 5, 777, 1519) }
    cast()
    tick()
    eq(F.BITE[7].margin, 74, "skill 75 over the zone's 1")
    ZONE_SKILL[14] = nil
    BOBBERS = {}
end)

case("a bobber that never turns ready is dropped at the watch's end", function()
    clear()
    BOBBERS = { bobber(500, 5) }
    BOBBERS[1].state = 0
    cast()
    CLOCK = F.WATCH[7].started + F.K.WATCH_MS + 1
    tick()
    eq(F.WATCH[7], nil, "the watch stopped at its end")
    eq(#P.rw, 0, "nothing sent")
    BOBBERS = {}
end)

case("the press: first one counts, the wrong words are ignored", function()
    clear()
    F.random = function() return 1 end
    BOBBERS = { bobber(500, 5) }
    cast()
    tick()
    send("HOOK\thook\t80")
    eq(F.BITE[7].press, 80, "press")
    eq(F.BITE[7].key, "hook", "key")
    send("HOOK\tstrike\t100")
    eq(F.BITE[7].press, 80, "the first press stands")
    send("HOOK\tswing\t100")
    eq(F.BITE[7].key, "hook", "an unknown key changes nothing")
    BOBBERS = {}
end)

case("a good press keeps the catch and leaves a Fine chance", function()
    clear()
    F.random = function() return 1 end
    BOBBERS = { bobber(500, 5) }
    cast()
    tick()
    send("HOOK\thook\t80")
    local go = BOBBERS[1]
    eq(use(go), false, "the stock catch goes on")
    eq(F.BITE[7].outcome, "fine", "fine outcome")
    eq(F.BITE[7].fine, 4, "margin 0 + press 80 x 5 / 100")
    BOBBERS = {}
end)

case("the escape: a wrong key on a Heavy Pull refuses the click", function()
    clear()
    F.random = function(_, n) return n end -- the last point: a Heavy Pull
    BOBBERS = { bobber(500, 5) }
    cast()
    tick()
    eq(F.BITE[7].kind, "heavy", "a Heavy Pull")
    send("HOOK\thook\t100")
    local go = BOBBERS[1]
    eq(use(go), true, "the click is refused")
    eq(P.packets[1].opcode, 457, "SMSG_FISH_ESCAPED")
    eq(P.interrupted, 1, "the channel ended")
    eq(go.despawned, true, "the bobber went")
    eq(F.BITE[7], nil, "the bite is over")
    BOBBERS = {}
end)

case("a click with no press is an escape", function()
    clear()
    F.random = function() return 1 end
    BOBBERS = { bobber(500, 5) }
    cast()
    tick()
    eq(use(BOBBERS[1]), true, "refused")
    eq(P.packets[1].opcode, 457, "SMSG_FISH_ESCAPED")
    BOBBERS = {}
end)

case("a late press is no press", function()
    clear()
    F.random = function() return 1 end
    BOBBERS = { bobber(500, 5) }
    cast()
    tick()
    send("HOOK\thook\t100")
    F.BITE[7].press_at = F.BITE[7].at + F.BITE[7].window + F.K.SLACK_MS + 1
    eq(use(BOBBERS[1]), true, "refused")
    BOBBERS = {}
end)

case("the press window survives the server clock's uint32 wrap", function()
    clear()
    F.random = function() return 1 end
    BOBBERS = { bobber(500, 5) }
    cast()
    tick()
    send("HOOK\thook\t100")
    F.BITE[7].at = 4294967296 - 200 -- the bite just before the wrap
    F.BITE[7].press_at = 300 -- the press 500 ms later, after it
    eq(use(BOBBERS[1]), false, "in time across the wrap: caught")
    BOBBERS = {}
    clear()
    BOBBERS = { bobber(500, 5) }
    cast()
    tick()
    send("HOOK\thook\t100")
    F.BITE[7].press_at = F.BITE[7].at - 10 -- before the bite: no press
    eq(use(BOBBERS[1]), true, "a press before the bite is refused")
    BOBBERS = {}
end)

case("the loot swap turns a raw fish into its Fine entry once", function()
    clear()
    F.random = function() return 1 end
    BOBBERS = { bobber(500, 5) }
    P.bags = { [6291] = 2 }
    cast()
    tick()
    send("HOOK\thook\t100")
    local go = BOBBERS[1]
    use(go)
    loot(go, item(6291), 1)
    eq(P.bags[6291], 1, "one raw fish removed")
    eq(P.bags[862000], 1, "one Fine fish given")
    assert(P.msgs[#P.msgs]:find("fine catch", 1, true), "told about it")
    loot(go, item(6291), 1)
    eq(P.bags[6291], 1, "the second loot is not swapped again")
    BOBBERS = {}
end)

case("the loot swap keeps the plain fish when the bags are full", function()
    clear()
    F.random = function() return 1 end
    BOBBERS = { bobber(500, 5) }
    P.bags = { [6291] = 1 }
    cast()
    tick()
    send("HOOK\thook\t100")
    local go = BOBBERS[1]
    use(go)
    P.full = true
    loot(go, item(6291), 1)
    eq(P.bags[6291], 1, "the raw fish came back")
    eq(P.bags[862000], nil, "no Fine fish")
    assert(P.msgs[#P.msgs]:find("No room", 1, true), "told why")
    BOBBERS = {}
end)

case("a junk loot or another fish is left alone", function()
    clear()
    F.random = function() return 1 end
    BOBBERS = { bobber(500, 5) }
    P.bags = { [4603] = 1 }
    cast()
    tick()
    send("HOOK\thook\t100")
    local go = BOBBERS[1]
    use(go)
    loot(go, item(4603), 1)
    eq(P.bags[4603], 1, "the other fish stays")
    loot(go, item(2589), 1)
    eq(P.bags[862002], nil, "no Fine row for cloth")
    BOBBERS = {}
end)

case("the Fine fish rows: the raw row copied whole, named, green and dearer", function()
    eq(#INSERTS, 7, "seven rows")
    local sql = "SELECT 862000, class, subclass, 'Fine Raw Brilliant Smallfish', displayid, 2,"
        .. " FLOOR(BuyPrice * 1.5), FLOOR(SellPrice * 1.5), stackable, spellid_1, spelltrigger_1,"
        .. " Material, '" .. F.K.FINE_TEXT .. "' FROM item_template WHERE entry = 6291"
    assert(INSERTS[1]:find(sql, 1, true), "every column copied, the grade's four changed: " .. INSERTS[1])
    assert(INSERTS[1]:find("spellid_1", 1, true), "the use spell comes along")
    assert(INSERTS[2]:find("'Fine Raw Longjaw Mud Snapper'", 1, true), "the second name")
    assert(INSERTS[2]:find("WHERE entry = 6289", 1, true), "from its raw fish")
    assert(INSERTS[3]:find("WHERE entry = 6308", 1, true), "the third")
    eq(APPLIED[1], 862000, "made live")
    eq(APPLIED[7], 862006, "the last one too")
    eq(F.fine_for(6291), 862000, "the swap table")
    eq(F.fine_for(6289), 862001, "the second")
    eq(F.fine_for(6308), 862002, "the third")
    eq(F.fine_for(8365), 862006, "Mithril Head Trout")
    eq(F.fine_for(2589), nil, "not a fish")
end)

return table.concat(results, "\n") .. "\n"
