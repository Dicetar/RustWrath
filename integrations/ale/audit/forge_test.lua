-- Mock world for rustwrath_forge.lua (no server): sessions, settlement and the Junk Bag, for the Anvil and the Sewing Table.
-- Run forge_test.py.
local NAMES = { [2840] = "Copper Bar", [2835] = "Rough Stone", [2589] = "Linen Cloth", [2851] = "Copper Chain Belt",
    [2857] = "Runed Copper Belt", [813] = "Broken Cog", [5370] = "Bent Spoon" }
local EVENTS, HOOKS, SERVER, MAIL = {}, {}, {}, {}
local ROWS = {} -- rw_forge_session by id
local ENCHANTS = {} -- spellitemenchantment_dbc rows inserted, by id: the INSERT text
local APPLIED = {} -- ids loaded live through the rw_native bridge
-- item_template: armor, then (stat type, value) pairs.
local TEMPLATES = { [2851] = { 14, { 7, 1 } }, [2568] = { 8 } }
local LOG = {}
function PrintInfo(t) LOG[#LOG + 1] = t end
local function query(cols)
    return { GetUInt32 = function(_, i) return cols[i + 1] or 0 end, GetInt32 = function(_, i) return cols[i + 1] or 0 end,
        GetString = function(_, i) return tostring(cols[i + 1]) end, NextRow = function() return false end }
end
function WorldDBQuery(sql)
    if sql:find("gameobject_template", 1, true) then -- the anvil list: one anvil, entry 1
        return query({ 1 })
    end
    local entry = sql:match("FROM `item_template` WHERE `entry` = (%d+)")
    if entry then
        local t = TEMPLATES[tonumber(entry)]
        if not t then return nil end
        local cols = { t[1] }
        for i = 1, 10 do
            local st = t[i + 1]
            cols[#cols + 1] = st and st[1] or 0
            cols[#cols + 1] = st and st[2] or 0
        end
        return query(cols)
    end
    local id = sql:match("FROM `spellitemenchantment_dbc` WHERE `ID` = (%d+)")
    if id then
        return ENCHANTS[tonumber(id)] and query({ 1 }) or nil
    end
    id = sql:match("INSERT INTO `spellitemenchantment_dbc` .- VALUES %((%d+),")
    if id then
        ENCHANTS[tonumber(id)] = sql
    end
    return nil
end
function rw_native_apply(table_name, id)
    assert(table_name == "spellitemenchantment_dbc")
    if not ENCHANTS[id] then return nil, "no row" end
    APPLIED[id] = true
    return true
end
function CharDBQuery(sql)
    local id, guid, recipe, status, turn, state, tier = sql:match(
        "VALUES %('([^']*)', (%d+), '([^']*)', '([^']*)', (%d+), '([^']*)', '([^']*)'")
    if id then
        ROWS[id] = { id = id, guid = tonumber(guid), recipe = recipe, status = status, turn = tonumber(turn),
            state = state, tier = tier }
        return nil
    end
    local owed_guid = sql:match("WHERE `guid` = (%d+) AND `status` = 'owed'")
    if owed_guid then
        local list = {}
        for _, r in pairs(ROWS) do
            if r.guid == tonumber(owed_guid) and r.status == "owed" then list[#list + 1] = r end
        end
        if #list == 0 then return nil end
        local at = 1
        return { GetString = function(_, i) local r = list[at]; return ({ r.id, r.recipe, r.tier })[i + 1] end,
            NextRow = function() at = at + 1; return at <= #list end }
    end
    local done_id = sql:match("SET `status` = 'done'.-WHERE `id` = '([^']*)' AND `status` = 'owed'")
    if done_id then
        if ROWS[done_id] and ROWS[done_id].status == "owed" then ROWS[done_id].status = "done" end
        return nil
    end
    local g = sql:match("WHERE `guid` = (%d+) AND `status` = 'open'")
    if g then
        for _, r in pairs(ROWS) do
            if r.guid == tonumber(g) and r.status == "open" then
                local cols = { r.id, r.recipe, r.turn, r.state }
                return { GetString = function(_, i) return tostring(cols[i + 1]) end,
                    GetUInt32 = function(_, i) return tonumber(cols[i + 1]) end }
            end
        end
    end
    return nil
end
function GetItemTemplate(e) return { GetName = function() return NAMES[e] or ("item " .. e) end } end
function CreateLuaEvent(fn) table.insert(EVENTS, fn) end
function RegisterPlayerEvent(id, fn) HOOKS[id] = fn end
function RegisterServerEvent(id, fn) SERVER[id] = fn end
function SendMail(_, _, _, _, _, _, _, _, e, n) table.insert(MAIL, { e, n }) end
function GetPlayersInWorld() return {} end

local P
local function make_player()
    local p = { bags = {}, junk = {}, addon = {}, msgs = {}, skill = 50, saves = 0, gm = false, items = {},
        full = false }
    return setmetatable(p, { __index = {
        GetGUIDLow = function() return 7 end, GetGUID = function() return 7 end,
        IsGM = function(s) return s.gm end,
        HasSkill = function() return true end,
        GetSkillValue = function(s) return s.skill end, GetMaxSkillValue = function() return 75 end,
        AdvanceSkill = function(s, _, n) s.skill = s.skill + n end,
        SendBroadcastMessage = function(s, t) table.insert(s.msgs, t) end,
        SendAddonMessage = function(s, _, t) table.insert(s.addon, t) end,
        GetItemCount = function(s, e) return s.bags[e] or 0 end,
        RemoveItem = function(s, e, n)
            assert((s.bags[e] or 0) >= n, "removing more than held")
            s.bags[e] = s.bags[e] - n
        end,
        -- Returns the new item, as ALE does; nil when the bags are full.
        AddItem = function(s, e, n)
            if s.full then return nil end
            s.bags[e] = (s.bags[e] or 0) + n
            local item = { entry = e, fields = {} }
            item.SetUInt32Value = function(it, index, value) it.fields[index] = value end
            s.items[#s.items + 1] = item
            return item
        end,
        SaveToDB = function(s) s.saves = s.saves + 1 end,
        GetGameObjectsInRange = function() return { { GetEntry = function() return 1 end } } end,
    } })
end
function GetPlayerByGUID() return P end
RustWrathJunkBag = {
    count = function(_, e) return P.junk[e] or 0 end,
    take = function(_, e, n)
        local got = math.min(n, P.junk[e] or 0)
        P.junk[e] = (P.junk[e] or 0) - got
        return got
    end,
}

local function tick()
    while #EVENTS > 0 do
        local list = EVENTS
        EVENTS = {}
        for _, fn in ipairs(list) do fn() end
    end
end

dofile(SCRIPT)
tick() -- the deferred quality-enchant load
local F = RustWrathForge
local ROLL = 1
F.roll = function() return ROLL end

local function send(msg)
    SERVER[30](30, P, 7, "RWFORGE", msg, P)
    tick()
end
local function last(verb)
    for i = #P.addon, 1, -1 do
        if P.addon[i] == verb or P.addon[i]:sub(1, #verb + 1) == verb .. "\t" then
            return P.addon[i]
        end
    end
end
local function fields(line)
    local f = {}
    for x in (line .. "\t"):gmatch("([^\t]*)\t") do f[#f + 1] = x end
    return f
end
local function state()
    local f = fields(last("STATE"))
    return { sid = f[2], turn = tonumber(f[3]), shape = tonumber(f[5]), finish = tonumber(f[7]),
        integrity = tonumber(f[9]), grit = tonumber(f[11]), heat = tonumber(f[13]), tier = f[18] }
end
local function act(id)
    local s = state()
    send("ACT\t" .. s.sid .. "\t" .. s.turn .. "\t" .. id)
end
-- A new character (same guid): an earlier case's open piece is forgotten, settled ones stay settled.
local function fresh(bags, junk)
    for id, row in pairs(ROWS) do
        if row.status == "open" then ROWS[id] = nil end
    end
    P = make_player()
    P.bags, P.junk = bags or { [2840] = 4, [2835] = 1, [2589] = 1 }, junk or {}
    HOOKS[3](3, P)
end

local results = {}
local function case(name, fn)
    local ok, err = pcall(fn)
    table.insert(results, (ok and "PASS " or "FAIL ") .. name .. (ok and "" or (": " .. tostring(err))))
end
local function eq(a, b, what)
    if a ~= b then error((what or "value") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end
local function route(text)
    for id in text:gmatch("%S+") do
        act(id)
    end
end
local function done_count()
    local n = 0
    for _, line in ipairs(P.addon) do
        if line:sub(1, 5) == "DONE\t" then n = n + 1 end
    end
    return n
end

-- Routes found by the search case below (every chance landing, or none taken).
local LUCKY = "blow planish stoke blow stoke planish stoke planish stoke sledge" -- Finish 70
local SAFE = "blow taps taps quench stoke blow stoke blow stoke taps stoke taps stoke blow" -- Finish 44

case("preview: white-hot blow, refusals, and a hit that finishes but a miss that cracks", function()
    local s = F.new_state(F.recipes.girdle)
    local o = F.option(s, F.crafts.smith.actions[1], 0)
    eq(o.shape, 15, "blow shape at heat 3")
    eq(o.integrity, 50, "integrity after")
    eq(o.heat, 2, "heat after")
    eq(o.usable, true, "usable")
    eq(F.option(s, F.crafts.smith.actions[8], 0).reason, "You have no scrap metal.", "scrap without scrap")
    eq(F.option(s, F.crafts.smith.actions[6], 0).reason, "Integrity is already full.", "quench at full")
    eq(F.option(s, F.crafts.smith.actions[7], 0).reason, "The metal is already white-hot.", "stoke at full heat")
    s.shape, s.integrity = 50, 20
    local sledge = F.option(s, F.crafts.smith.actions[2], 0)
    eq(sledge.end_hit, "done", "sledge would finish on a hit")
    eq(sledge.end_miss, "fail", "and crack on a miss")
end)

case("success: Masterwork, ingredients from both bags used once, the items given once", function()
    fresh({ [2840] = 2, [2835] = 1, [2589] = 1 }, { [2840] = 3 }) -- 5 bars: 2 in the bags, 3 in the Junk Bag
    send("OPEN\tsmith")
    assert(last("IDLE"), "no piece yet")
    assert(fields(last("RECIPE"))[7] == "1", "can start")
    send("START\tgirdle")
    eq(P.junk[2840], 0, "Junk Bag bars used first")
    eq(P.bags[2840], 1, "one bar left in the bags")
    eq(P.bags[2835], 0, "stone used")
    eq(P.saves, 1, "saved after the start")
    ROLL = 1
    route(LUCKY)
    local d = fields(last("DONE"))
    eq(d[3], "1", "done")
    eq(d[4], "Masterwork", "tier")
    eq(P.bags[2851], 1, "one Copper Chain Belt")
    eq(P.items[1].fields[43], 100750, "with the Masterwork enchant in slot 7")
    eq(P.bags[2840], 3, "two bars back")
    eq(#P.items, 2, "the belt and the bars, nothing else")
    eq(P.skill, 51, "a skill point")
    eq(ROWS[d[2]].status, "done", "the DB row says done")
end)

case("double settle: a repeated ACT, a QUIT and a second settle call give nothing more", function()
    local sid = fields(last("DONE"))[2]
    local turn = state().turn - 1
    local before = done_count()
    send("ACT\t" .. sid .. "\t" .. turn .. "\tsledge") -- the last message again
    send("ACT\t" .. sid .. "\t" .. (turn + 1) .. "\tblow")
    send("QUIT\t" .. sid)
    eq(done_count(), before + 3, "each gets the same DONE line back")
    eq(fields(last("DONE"))[4], "Masterwork", "the same result")
    eq(P.bags[2851], 1, "still one belt")
    eq(P.bags[2840], 3, "still three bars")
    eq(F.settle(P, { sid = sid, status = "done", recipe = "girdle", finish = 100 }), false,
        "settle refuses a settled id")
    eq(P.bags[2851], 1, "still one belt")
end)

case("reconnect after the end: the settled piece is not loaded again, even from a stale row", function()
    local sid = fields(last("DONE"))[2]
    ROWS[sid].status = "open" -- as if the end had not reached the DB
    HOOKS[4](4, P)
    HOOKS[3](3, P)
    eq(F.sessions[7], nil, "no open piece")
    send("OPEN")
    assert(last("IDLE"), "idle")
    ROWS[sid].status = "done"
end)

case("safe route: Fine without any chance taken", function()
    fresh()
    send("START\tgirdle")
    ROLL = 100 -- every chance would miss; the route takes none
    route(SAFE)
    local d = fields(last("DONE"))
    eq(d[3], "1", "done")
    eq(d[4], "Fine", "tier")
    eq(P.bags[2851], 1, "Copper Chain Belt")
    eq(P.items[1].fields[43], 100700, "with the Fine enchant")
end)

case("fail: integrity runs out first; nothing made, the metal stays used, settled once", function()
    fresh()
    send("START\tgirdle")
    route("blow blow blow blow blow blow") -- shape 15+12+12+6+6+6 = 57 < 60, integrity 0
    local d = fields(last("DONE"))
    eq(d[3], "0", "failed")
    eq(P.bags[2851], nil, "no belt")
    eq(#P.items, 0, "nothing given")
    eq(P.bags[2840], 0, "bars used")
    eq(ROWS[d[2]].status, "failed", "the DB row says failed")
    send("ACT\t" .. d[2] .. "\t7\tblow")
    eq(fields(last("DONE"))[3], "0", "a repeat gets the same failure")
    eq(F.sessions[7], nil, "no open piece")
end)

case("stale turn, a second START, reconnect mid-piece", function()
    fresh({ [2840] = 8, [2835] = 2, [2589] = 2 })
    send("START\tgirdle")
    act("blow")
    local s = state()
    send("ACT\t" .. s.sid .. "\t" .. (s.turn - 1) .. "\tblow") -- the first ACT again
    eq(state().shape, 15, "nothing done twice")
    eq(state().turn, s.turn, "same turn")
    send("START\tgirdle")
    assert(fields(last("RESULT"))[3]:find("Finish the piece", 1, true), "second start refused")
    eq(P.bags[2840], 4, "ingredients used once")
    HOOKS[4](4, P)
    HOOKS[3](3, P)
    send("OPEN")
    local r = state()
    eq(r.sid, s.sid, "same piece")
    eq(r.turn, s.turn, "same turn")
    eq(r.shape, 15, "same shape")
    eq(r.heat, 2, "same heat")
end)

case("refusals: no ingredients, low skill, no anvil; QUIT fails the piece", function()
    fresh({ [2840] = 3, [2835] = 1, [2589] = 1 })
    send("START\tgirdle")
    assert(fields(last("RESULT"))[3]:find("You need 4 Copper Bar", 1, true), "short a bar")
    eq(P.bags[2840], 3, "nothing used")
    fresh()
    P.skill = 10
    send("START\tgirdle")
    assert(fields(last("RESULT"))[3]:find("Blacksmithing 30", 1, true), "skill")
    fresh()
    P.GetGameObjectsInRange = function() return {} end
    send("START\tgirdle")
    assert(fields(last("RESULT"))[3]:find("anvil", 1, true), "anvil")
    P.GetGameObjectsInRange = nil
    send("START\tgirdle")
    send("QUIT\t" .. state().sid)
    eq(fields(last("DONE"))[3], "0", "walked away")
    eq(P.bags[2851], nil, "nothing made")
end)

case("scrap: taken from the Junk Bag, two per piece", function()
    fresh(nil, { [813] = 3 })
    send("START\tgirdle")
    act("blow")
    act("scrap")
    eq(P.junk[813], 2, "one cog used")
    eq(state().integrity, 60, "integrity mended")
    act("blow") act("blow") act("scrap")
    act("scrap")
    assert(fields(last("RESULT"))[3]:find("No more scrap", 1, true), "third refused")
    eq(P.junk[813], 1, "two cogs used")
end)

-- The Sewing Table: the same engine with Tailoring's words, recipe, rags and no station.
local LUCKY_SEW = "stitch needlework rethread stitch rethread needlework rethread needlework rethread longstitch"

case("sewing: OPEN tailor lists only the vest, with its own words and track names", function()
    fresh({ [2996] = 3, [2320] = 1 })
    P.addon = {}
    send("OPEN\ttailor")
    local recipes = {}
    for _, line in ipairs(P.addon) do
        if line:sub(1, 7) == "RECIPE\t" then recipes[#recipes + 1] = fields(line) end
    end
    eq(#recipes, 1, "one recipe")
    local r = recipes[1]
    eq(r[2], "vest", "the vest")
    eq(r[7], "1", "can start anywhere (no station)")
    eq(r[9], "tailor", "craft")
    eq(r[10], "The Sewing Table", "title")
    eq(r[11], "Seam,Fit,Cloth,Patience,Tension,Rags", "words")
    eq(r[12], "slack,loose,even,taut", "track names")
    eq(r[14], "Tailoring", "skill name")
end)

case("sewing: Masterwork vest, rags from the Junk Bag, settled once", function()
    fresh({ [2996] = 3, [2320] = 1 }, { [6150] = 2 }) -- two Frayed Knots in the Junk Bag
    P.GetGameObjectsInRange = function() return {} end -- nowhere near a station
    send("START\tvest")
    eq(P.bags[2996], 0, "bolts used")
    eq(P.bags[2320], 0, "thread used")
    eq(fields(last("STATE"))[20], "vest", "the state names its recipe")
    act("stitch")
    act("rags")
    eq(P.junk[6150], 1, "one rag used")
    eq(state().integrity, 60, "cloth mended")
    fresh({ [2996] = 3, [2320] = 1 })
    send("START\tvest")
    ROLL = 1
    route(LUCKY_SEW)
    local d = fields(last("DONE"))
    eq(d[3], "1", "done")
    eq(d[4], "Masterwork", "tier")
    eq(P.bags[2568], 1, "Brown Linen Vest")
    eq(P.items[1].fields[43], 100751, "with the vest's Masterwork enchant")
    send("ACT\t" .. d[2] .. "\t11\tlongstitch")
    eq(P.bags[2568], 1, "still one vest")
end)

case("sewing: the cloth tears; one piece at a time across crafts", function()
    fresh({ [2996] = 3, [2320] = 1, [2840] = 4, [2835] = 1, [2589] = 1 })
    send("START\tvest")
    send("START\tgirdle")
    assert(fields(last("RESULT"))[3]:find("sewing first", 1, true), "second piece refused")
    eq(P.bags[2840], 4, "the bars stay")
    route("stitch stitch stitch stitch stitch stitch")
    local d = fields(last("DONE"))
    eq(d[3], "0", "failed")
    eq(d[5], "The cloth tore. The linen is lost.", "tailoring's words")
    eq(P.bags[2568], nil, "no vest")
end)

case("quality enchants: four rows made from the items' stats and loaded live", function()
    for _, id in ipairs({ 100700, 100750, 100701, 100751 }) do
        assert(ENCHANTS[id], "row " .. id)
        assert(APPLIED[id], "live " .. id)
    end
    -- Belt: 14 armor, +1 Stamina. Fine x1.25: +4 Armor (3.5 rounds up), +1 Stamina (at least one).
    assert(ENCHANTS[100700]:find("5, 1, 1, 7", 1, true) or ENCHANTS[100700]:find("4, 4, 4, 0", 1, true), "fine effects")
    assert(ENCHANTS[100700]:find("'Fine: +4 Armor, +1 Stamina'", 1, true), "fine name: " .. ENCHANTS[100700])
    assert(ENCHANTS[100750]:find("'Masterwork: +7 Armor, +1 Stamina'", 1, true), "masterwork name")
    assert(ENCHANTS[100751]:find("'Masterwork: +4 Armor'", 1, true), "vest masterwork: " .. ENCHANTS[100751])
    local lines = F.quality_effects({ armor = 100, stats = { { 4, 10 }, { 7, 20 }, { 5, 2 }, { 6, 1 } } },
        { name = "Fine", mult = 1.25 })
    eq(#lines, 3, "at most three lines")
    eq(lines[1].amount, 25, "armor first, the largest")
    eq(lines[2].arg, 7, "then stamina")
    eq(lines[3].arg, 4, "then strength; the +1s left out")
end)

case("plain: the item with no quality enchant", function()
    fresh()
    send("START\tgirdle")
    route("blow blow blow stoke blow blow") -- 15+12+12, stoke, 15+12 = 66: done, no Finish
    local d = fields(last("DONE"))
    eq(d[3], "1", "done")
    eq(d[4], "Plain", "tier")
    eq(P.bags[2851], 1, "the belt")
    eq(P.items[1].fields[43], nil, "no enchant")
end)

case("full bags: the piece is owed, then given once when there is room", function()
    fresh({ [2996] = 3, [2320] = 1 })
    send("START\tvest")
    ROLL = 1
    P.full = true
    route(LUCKY_SEW)
    local d = fields(last("DONE"))
    eq(d[3], "1", "done")
    assert(d[5]:find("bags are full", 1, true), "told it waits")
    eq(ROWS[d[2]].status, "owed", "the row says owed")
    eq(#P.items, 0, "nothing given yet")
    send("OPEN\ttailor")
    eq(#P.items, 0, "still full")
    P.full = false
    send("OPEN\ttailor")
    eq(P.bags[2568], 1, "given")
    eq(P.items[1].fields[43], 100751, "with its Masterwork enchant")
    eq(ROWS[d[2]].status, "done", "the row says done")
    send("OPEN\ttailor")
    HOOKS[3](3, P)
    tick()
    eq(P.bags[2568], 1, "given once")
end)

case("search: best Finish with every chance landing, and with none taken", function()
    local function best(safe)
        local seen, top, path, top_path = {}, -1, {}, nil
        local function dfs(s)
            local key = string.format("%d,%d,%d,%d,%d", s.shape, s.finish, s.integrity, s.grit, s.heat)
            if seen[key] then return end
            seen[key] = true
            for _, a in ipairs(F.crafts.smith.actions) do
                if not (safe and a.chance) and not a.scrap and F.option(s, a, 0).usable then
                    local c = {}
                    for k, v in pairs(s) do c[k] = v end
                    F.apply(c, a.id, 1, 0)
                    path[#path + 1] = a.id
                    if c.status == "done" and c.finish > top then
                        top, top_path = c.finish, table.concat(path, " ")
                    elseif c.status == "open" then
                        dfs(c)
                    end
                    path[#path] = nil
                end
            end
        end
        dfs(F.new_state(F.recipes.girdle))
        return top, top_path
    end
    local lucky, lucky_path = best(false)
    local safe, safe_path = best(true)
    SEARCH = string.format("search, no scrap: every chance landing %d (%s); none taken %d (%s)", lucky,
        tostring(lucky_path), safe, tostring(safe_path))
    assert(lucky >= 70, "a Masterwork can be made")
    assert(safe >= 35 and safe < 70, "Fine without a gamble, Masterwork only with one")
end)

return table.concat(results, "\n") .. "\n" .. tostring(SEARCH)

