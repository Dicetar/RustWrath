-- Mock world for rustwrath_skinning.lua (no server): the Cut press store, the Fine roll, the
-- swap, the scrap bonus and the Fine rows. Run skinning_test.py.

local EVENTS, HOOKS, SERVER, MAP = {}, {}, {}, { objects = {} }
function MAP:GetWorldObject(guid) return self.objects[guid] end
local CLOCK = 1000000
local INSERTS = {}   -- Fine leather INSERT texts
local APPLIED = {}   -- ids loaded live through the rw_native bridge
local LOG = {}

function PrintInfo(t) LOG[#LOG + 1] = t end
function GetCurrTime() return CLOCK end
-- The core's wrap-safe unsigned difference (ALEUtility.cpp:19).
function GetTimeDiff(old) return (CLOCK - old) % 4294967296 end
function CreateLuaEvent(fn) table.insert(EVENTS, fn) end
function RegisterPlayerEvent(id, fn) HOOKS[id] = fn end
function RegisterServerEvent(id, fn) SERVER[id] = fn end

local COLUMNS = { "entry", "class", "subclass", "name", "displayid", "Quality", "BuyPrice", "SellPrice",
    "stackable", "Material", "description" }
local function column_query()
    local list = {}
    for _, name in ipairs(COLUMNS) do list[#list + 1] = { name } end
    local at = 1
    return { GetString = function(_, i) return list[at][i + 1] end,
        NextRow = function() at = at + 1; return at <= #list end }
end

function WorldDBQuery(sql)
    if sql:find("information_schema.COLUMNS", 1, true) then -- the item_template column list
        return column_query()
    end
    if sql:find("SELECT 1 FROM item_template WHERE entry =", 1, true) then
        return nil -- no Fine row yet: the load makes them
    end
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
    local p = { bags = {}, skill = 200, msgs = {}, items = {}, addon = {}, rw = {}, full = false,
        casting = 8613 }
    return setmetatable(p, { __index = {
        GetGUIDLow = function() return 7 end, GetGUID = function() return 700 end,
        -- S02-01: only our client can show the Cut bar and answer the press.
        HasRWChannel = function(s) return s.channel ~= false end,
        GetPureSkillValue = function(s, skill)
            assert(skill == 393, "the Skinning skill line")
            return s.skill
        end,
        GetMap = function() return MAP end,
        -- Casting Skinning (rank 1) unless a case says otherwise.
        GetCurrentSpell = function(s, kind)
            assert(kind == 1, "the generic spell slot")
            if s.casting == nil then return nil end
            return { GetEntry = function() return s.casting end }
        end,
        SendAddonMessage = function(s, _, text) table.insert(s.addon, text) end,
        SendRW = function(s, _, text) table.insert(s.rw, text) end,
        SendBroadcastMessage = function(s, t) table.insert(s.msgs, t) end,
        PlayDirectSound = function(s, id, to) s.sound = id; assert(to == s, "to the finder") end,
        GetItemCount = function(s, e) return s.bags[e] or 0 end,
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

-- A corpse the map holds: its level and its loot type (6 = LOOT_SKINNING, LootMgr.h:85).
local function corpse(guid, level, loot_type)
    local c = { level = level, kind = loot_type or 6 }
    function c:GetLevel() return self.level end
    function c:GetLoot() return { GetLootType = function() return c.kind end } end
    MAP.objects[guid] = c
    return c
end

local function tick()
    local guard = 0
    while #EVENTS > 0 do
        guard = guard + 1
        assert(guard < 100, "event loop does not settle")
        local list = EVENTS
        EVENTS = {}
        for _, fn in ipairs(list) do fn() end
    end
end

dofile(SCRIPT)
tick() -- the deferred Fine leather load
local F = RustWrathSkinning

local function send(msg, target)
    SERVER[30](30, P, 7, "RWSKIN", msg, target or P)
end
local function press(value) send("CUT\t" .. tostring(value)) end
local function item(entry) return { entry = entry, GetEntry = function(self) return self.entry end } end
local function loot(guid, entry, n) HOOKS[32](32, P, item(entry), n or 1, guid) end
local function clear()
    for k in pairs(F.CUT) do F.CUT[k] = nil end
    for k in pairs(F.CAST_END) do F.CAST_END[k] = nil end
    EVENTS = {}
    MAP.objects = {}
    P = make_player()
    F.random = math.random
end

local results = {}
local function case(name, fn)
    local ok, err = pcall(fn)
    table.insert(results, (ok and "PASS " or "FAIL ") .. name .. (ok and "" or (": " .. tostring(err))))
end
local function eq(a, b, what)
    if a ~= b then error((what or "value") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end

case("the required skill bands are the core's (SpellEffects.cpp:4871)", function()
    eq(F.required_skill(1), 0, "level 1")
    eq(F.required_skill(10), 0, "level 10")
    eq(F.required_skill(15), 50, "level 15")
    eq(F.required_skill(20), 100, "level 20")
    eq(F.required_skill(60), 300, "level 60")
end)

case("the Fine chance range", function()
    eq(F.fine_chance(0, 0), 0, "no press")
    eq(F.fine_chance(0, 49), 0, "below a good press")
    eq(F.fine_chance(0, 50), 15, "good press, no margin")
    eq(F.fine_chance(0, 100), 30, "a full press")
    eq(F.fine_chance(100, 100), 70, "margin 40 (capped) + press 30")
    eq(F.fine_chance(-40, 100), 30, "a negative margin floors at zero base")
    local cap, weight = F.K.FINE.cap, F.K.FINE.weight
    F.K.FINE.cap, F.K.FINE.weight = 0, 100
    eq(F.fine_chance(1000, 100), 100, "capped at 100")
    F.K.FINE.cap, F.K.FINE.weight = cap, weight
end)

case("a fresh press makes the first leather Fine, once", function()
    clear()
    F.random = function() return 1 end
    corpse(900, 20) -- required 100, skill 200: margin 100
    P.bags = { [2318] = 2, [2319] = 1 }
    press(100)
    loot(900, 2318)
    eq(P.bags[2318], 1, "one plain leather removed")
    eq(P.bags[863000], 1, "one Fine leather given")
    assert(P.msgs[#P.msgs]:find("fine cut", 1, true), "told about it")
    eq(P.sound, 878, "the quest chime for the finder")
    loot(900, 2319)
    eq(P.bags[2319], 1, "the next leather is not swapped: one roll per press")
    eq(P.bags[863002], nil, "no second Fine")
    local real = GetItemTemplate
    GetItemTemplate = function(e)
        return e == 863000 and { GetName = function() return "Fine Light Leather" end } or nil
    end
    eq(F.got_text("A fine cut", 863000), "A fine cut: Fine Light Leather.", "named from the live row")
    eq(F.got_text("A fine cut", 1), "A fine cut!", "the bare line without a row")
    GetItemTemplate = real
end)

case("the press expires after its window", function()
    clear()
    F.random = function() return 1 end
    corpse(900, 20)
    P.bags = { [2318] = 1 }
    press(100)
    CLOCK = CLOCK + F.K.PRESS_TTL_MS + 1
    loot(900, 2318)
    eq(P.bags[2318], 1, "the plain leather stays")
    eq(P.bags[863000], nil, "no Fine leather")
end)

case("the server clock's wrap keeps a fresh press fresh", function()
    clear()
    F.random = function() return 1 end
    corpse(900, 20)
    P.bags = { [2318] = 1 }
    CLOCK = 4294967200
    press(100)
    CLOCK = 50 -- the uint32 clock wrapped
    loot(900, 2318)
    eq(P.bags[863000], 1, "the press is still fresh across the wrap")
end)

case("a press only counts for a client with the RustWrath channel", function()
    clear()
    F.random = function() return 1 end
    corpse(900, 20)
    P.bags = { [2318] = 1 }
    P.channel = false
    press(100)
    eq(F.CUT[7], nil, "no press stored")
    loot(900, 2318)
    eq(P.bags[2318], 1, "the plain leather stays")
    eq(P.bags[863000], nil, "no Fine leather")
end)

case("only a skinning loot of a corpse rolls", function()
    clear()
    F.random = function() return 1 end
    corpse(900, 20, 1) -- a normal corpse loot, not LOOT_SKINNING
    P.bags = { [2318] = 1 }
    press(100)
    loot(900, 2318)
    eq(P.bags[863000], nil, "a normal corpse loot is left alone")
    eq(P.bags[2318], 1, "the leather stays")
    -- A guid the map does not hold (a fishing bobber, a gone corpse): no creature, no roll.
    MAP.objects = {}
    loot(901, 2318)
    eq(P.bags[863000], nil, "no corpse, no roll")
end)

case("bags full keep the plain leather", function()
    clear()
    F.random = function() return 1 end
    corpse(900, 20)
    P.bags = { [2318] = 1 }
    press(100)
    P.full = true
    loot(900, 2318)
    eq(P.bags[2318], 1, "the plain leather came back")
    eq(P.bags[863000], nil, "no Fine leather")
    assert(P.msgs[#P.msgs]:find("No room", 1, true), "told why")
end)

case("a perfect Cut gives one extra Ruined Leather Scraps on the roll", function()
    clear()
    F.random = function() return 1 end
    corpse(900, 5) -- required 0
    press(95)
    loot(900, 2934)
    eq(P.bags[2934], 1, "the extra scraps")
    assert(P.msgs[#P.msgs]:find("perfect cut", 1, true), "told about it")
    -- Once per press: the second item of the same skin gives no second roll.
    loot(900, 2934)
    eq(P.bags[2934], 1, "one bonus per press")
end)

case("the scraps roll can miss, and a poor Cut gets none", function()
    clear()
    F.random = function() return 100 end
    corpse(900, 5)
    press(95)
    loot(900, 2934)
    eq(P.bags[2934], nil, "the perfect Cut rolled and missed")
    -- A press below 90 is no perfect Cut.
    clear()
    F.random = function() return 1 end
    corpse(900, 5)
    press(80)
    loot(900, 2934)
    eq(P.bags[2934], nil, "no scraps for a poor press")
end)

case("a hide gets its own Fine row; a non-leather item is left alone", function()
    clear()
    F.random = function() return 1 end
    corpse(900, 20)
    P.bags = { [783] = 1 }
    press(100)
    loot(900, 783)
    eq(P.bags[783], 0, "the hide removed")
    eq(P.bags[863001], 1, "Fine Light Hide")
    -- Ruined Leather Scraps are not in the table (they are the bonus, not a Fine material).
    clear()
    F.random = function() return 1 end
    corpse(900, 20)
    P.bags = { [2934] = 1 }
    press(60) -- no perfect Cut, so no scrap bonus: the Fine table alone is under test
    loot(900, 2934)
    eq(P.bags[2934], 1, "the scraps stay")
    eq(P.bags[863000], nil, "no Fine row for scraps")
end)

case("a poor press still skins plainly: margined chance 0 below the good press", function()
    clear()
    F.random = function() return 1 end
    corpse(900, 60) -- required 300, skill 200: margin -100
    P.bags = { [4234] = 1 }
    press(40)
    loot(900, 4234)
    eq(P.bags[4234], 1, "the heavy leather stays")
    eq(P.bags[863004], nil, "no Fine leather")
end)

case("the CUT words: presses are parsed and clamped, other words are ignored", function()
    clear()
    press(80.7)
    eq(F.CUT[7].press, 80, "floor")
    press(150)
    eq(F.CUT[7].press, 100, "clamped high")
    press(-5)
    eq(F.CUT[7].press, 0, "clamped low")
    press("abc")
    eq(F.CUT[7].press, 0, "not a number")
    press(70)
    send("HOOK\thook\t100")
    eq(F.CUT[7].press, 70, "another word changes nothing")
    local other = make_player()
    other.GetGUIDLow = function() return 8 end
    send("CUT\t100", other) -- a whisper to someone else is not ours
    eq(F.CUT[7].press, 70, "not a self whisper")
    SERVER[30](30, P, 7, "RWFISH", "CUT\t100", P)
    eq(F.CUT[7].press, 70, "another prefix is not ours")
end)

case("a press counts only while skinning, or just after the cast ends", function()
    clear()
    P.casting = nil
    press(100)
    eq(F.CUT[7], nil, "no cast: a bare CUT 100 is ignored")
    P.casting = 133 -- Fireball
    press(100)
    eq(F.CUT[7], nil, "another spell's cast does not count")
    P.casting = 50305 -- Grand Master
    press(60)
    eq(F.CUT[7].press, 60, "every rank counts")
    clear()
    P.casting = nil
    HOOKS[5](5, P, { GetEntry = function() return 8618 end })
    CLOCK = CLOCK + F.K.CAST_GRACE_MS
    press(90)
    eq(F.CUT[7].press, 90, "a press in the cast's last moment still lands")
    F.CUT[7] = nil
    CLOCK = CLOCK + 1
    press(90)
    eq(F.CUT[7], nil, "but not after the grace")
    HOOKS[4](4, P)
    eq(F.CAST_END[7], nil, "logout clears the cast time")
end)

case("logout clears the press", function()
    clear()
    press(100)
    assert(F.CUT[7], "stored")
    HOOKS[4](4, P)
    eq(F.CUT[7], nil, "cleared")
end)

case("the Fine leather rows: the base row copied whole, named, green and dearer", function()
    eq(#INSERTS, 5, "five rows")
    local sql = "SELECT 863000, class, subclass, 'Fine Light Leather', displayid, 2,"
        .. " FLOOR(BuyPrice * 1.5), FLOOR(SellPrice * 1.5), stackable, Material, '" .. F.K.FINE_TEXT .. "'"
        .. " FROM item_template WHERE entry = 2318"
    assert(INSERTS[1]:find(sql, 1, true), "every column copied, the grade's four changed: " .. INSERTS[1])
    assert(INSERTS[2]:find("'Fine Light Hide'", 1, true), "the hide's name")
    assert(INSERTS[2]:find("WHERE entry = 783", 1, true), "from its base hide")
    assert(INSERTS[3]:find("WHERE entry = 2319", 1, true), "medium leather")
    assert(INSERTS[4]:find("WHERE entry = 4232", 1, true), "medium hide")
    assert(INSERTS[5]:find("WHERE entry = 4234", 1, true), "heavy leather")
    eq(APPLIED[1], 863000, "made live")
    eq(APPLIED[5], 863004, "the last one too")
    eq(F.fine_for(2318).fine, 863000, "the swap table")
    eq(F.fine_for(783).fine, 863001, "the hide")
    eq(F.fine_for(4234).fine, 863004, "heavy leather")
    eq(F.fine_for(2934), nil, "scraps are not a Fine material")
    eq(F.fine_for(2589), nil, "not a leather item")
end)

case("a Fine row made before the tooltip line gets it and is loaded again", function()
    local real_query, real_template = WorldDBQuery, GetItemTemplate
    local updates, applied_before = {}, #APPLIED
    WorldDBQuery = function(sql)
        if sql:find("SELECT description FROM item_template WHERE entry =", 1, true) then
            local empty = sql:find("= 863000", 1, true) ~= nil -- only the first row is old
            return { GetString = function() return empty and "" or F.K.FINE_TEXT end }
        end
        if sql:find("UPDATE item_template", 1, true) then updates[#updates + 1] = sql end
        return nil
    end
    GetItemTemplate = function() return {} end -- every row already live
    F.ensure_leather()
    WorldDBQuery, GetItemTemplate = real_query, real_template
    eq(#updates, 1, "only the old row is written")
    assert(updates[1]:find("WHERE entry = 863000", 1, true), "Fine Light Leather")
    assert(updates[1]:find(F.K.FINE_TEXT, 1, true), "the tooltip line")
    eq(#APPLIED - applied_before, 1, "and only it is loaded again")
    eq(APPLIED[#APPLIED], 863000, "Fine Light Leather")
end)

return table.concat(results, "\n") .. "\n"
