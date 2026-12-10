-- Mock world for rustwrath_forge.lua (no server): sessions, settlement and the Junk Bag, for the
-- Anvil and the Sewing Table on the Work Panel protocol. Run forge_test.py.
-- RustWrathCraftCore is loaded first, as ALE loads rustwrath_craft_core.lua before this file.
local NAMES = { [2840] = "Copper Bar", [2835] = "Rough Stone", [2589] = "Linen Cloth", [2851] = "Copper Chain Belt",
    [2857] = "Runed Copper Belt", [813] = "Broken Cog", [5370] = "Bent Spoon", [2996] = "Bolt of Linen Cloth",
    [2320] = "Coarse Thread", [2568] = "Brown Linen Vest",
    -- Cooking (K01): the stock dishes, the Fine fish, and the graded food rows.
    [6291] = "Raw Brilliant Smallfish", [6290] = "Brilliant Smallfish",
    [6289] = "Raw Longjaw Mud Snapper", [4592] = "Longjaw Mud Snapper",
    [2672] = "Stringy Wolf Meat", [2678] = "Mild Spices", [2680] = "Spiced Wolf Meat",
    [862000] = "Fine Raw Brilliant Smallfish", [862001] = "Fine Raw Longjaw Mud Snapper",
    [862500] = "Fine Brilliant Smallfish", [862520] = "Masterwork Brilliant Smallfish",
    [862501] = "Fine Longjaw Mud Snapper", [862521] = "Masterwork Longjaw Mud Snapper",
    [862502] = "Fine Spiced Wolf Meat", [862522] = "Masterwork Spiced Wolf Meat",
    -- Leatherworking (LW01): the stock items and SK01's Fine Light Leather row.
    [2934] = "Ruined Leather Scraps", [2318] = "Light Leather", [2302] = "Handstitched Leather Boots",
    [4239] = "Embossed Leather Gloves", [863000] = "Fine Light Leather" }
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
-- A result of several rows (a list of column lists), nil when empty, as ALE gives.
function rows_query(list)
    if #list == 0 then return nil end
    local at = 1
    local q = {}
    q.GetUInt32 = function(_, i) return list[at][i + 1] or 0 end
    q.GetInt32 = q.GetUInt32
    q.GetString = function(_, i) return tostring(list[at][i + 1]) end
    q.NextRow = function() at = at + 1; return at <= #list end
    return q
end
local SENT_ROWS = {} -- rw_native_send_row calls: { table, id, bump }
function rw_native_send_row(_, table_name, id, fields) SENT_ROWS[#SENT_ROWS + 1] = { table_name, id, fields[1][2] } end
local PACKETS = {}
function RegisterPacketEvent(op, kind, fn) assert(kind == 5); PACKETS[op] = fn end
local GRADE_ROWS = { mail = {}, auction = {}, affix = {} } -- what the mail/AH queries answer
-- Whether the build has Item:AddAffix (S01-05) and Item:SetData (S02-02), as give_piece detects them.
AFFIX_API = true
DATA_API = true

-- Graded food (K01): the stock dish rows the script copies (spellid_1 is the food's use spell),
-- the rows it inserts, and the spell chain its Well Fed lookup walks. Spell.dbc 12340: Food 5004
-- applies a 10 s periodic trigger (aura 23) that casts Well Fed 19705; Food 433 only heals.
-- The spells are the world DB's item_template.spellid_1 (checked 2026-12-10): the two fish dishes
-- only restore (433, 434); Spiced Wolf Meat (5004) leads to Well Fed.
local FOODROW = { [6290] = { spell = 433 }, [4592] = { spell = 434 }, [2680] = { spell = 5004 } }
FOOD_SQL, FOOD_EXISTS, FOOD_LIVE = {}, {}, {}
local ITEM_COLUMNS = { "entry", "class", "subclass", "name", "displayid", "Quality", "BuyPrice",
    "SellPrice", "stackable", "spellid_1", "spelltrigger_1", "description" }
local SPELL_EFFECTS = {
    [5004] = { aura = { 84, 23, 0 }, trigger = { 0, 19705, 0 } }, -- Food: heal + Well Fed trigger
    [433] = { aura = { 84, 0, 0 }, trigger = { 0, 0, 0 } }, -- Food: heal only
    [434] = { aura = { 84, 0, 0 }, trigger = { 0, 0, 0 } }, -- Food: heal only
}
function LookupEntry(_, id)
    local s = SPELL_EFFECTS[id]
    if not s then return nil end
    -- ALE's SpellEntry effect getters return a 1-based table of all three effects.
    return { GetEffectApplyAuraName = function() return s.aura end,
        GetEffectTriggerSpell = function() return s.trigger end }
end
local ITEM_HOOKS = {}
function RegisterItemEvent(entry, event, fn)
    assert(event == 2, "ITEM_EVENT_ON_USE")
    ITEM_HOOKS[entry] = fn
    return function() end
end
function WorldDBQuery(sql)
    if sql:find("information_schema", 1, true) then -- item_template's columns, for the row copy
        local list = {}
        for _, c in ipairs(ITEM_COLUMNS) do list[#list + 1] = { c } end
        return rows_query(list)
    end
    if sql:find("INSERT INTO `item_template`", 1, true) then
        local entry = tonumber(sql:match("^INSERT INTO `item_template` SELECT (%d+),"))
        FOOD_SQL[entry] = sql
        FOOD_EXISTS[entry] = true
        return nil
    end
    local exists = sql:match("^SELECT 1 FROM `item_template` WHERE `entry` = (%d+)$")
    if exists then
        exists = tonumber(exists)
        if FOODROW[exists] or FOOD_EXISTS[exists] or TEMPLATES[exists] then
            return query({ 1 })
        end
        return nil
    end
    local spi = sql:match("^SELECT `spellid_1`, .- FROM `item_template` WHERE `entry` = (%d+)$")
    if spi then
        local row = FOODROW[tonumber(spi)]
        return row and query({ row.spell, 0, 0, 0, 0 }) or nil
    end
    if sql:find("gameobject_template", 1, true) then -- the stations: focus 1 anvil, focus 4 fire
        local focus = tonumber(sql:match("`Data0` = (%d+)"))
        return query({ focus == 4 and 2 or 1 })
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
    local lo, hi = sql:match("FROM `spellitemenchantment_dbc` WHERE `ID` BETWEEN (%d+) AND (%d+)")
    if lo then -- ID, name, then (effect, amount, arg) x3
        local list = {}
        for id, e in pairs(ENCHANTS) do
            if id >= tonumber(lo) and id <= tonumber(hi) then
                local cols = { id, e.name }
                for i = 1, 3 do
                    local l = e.lines[i]
                    cols[#cols + 1] = l and l[1] or 0
                    cols[#cols + 1] = l and l[2] or 0
                    cols[#cols + 1] = l and l[3] or 0
                end
                list[#list + 1] = cols
            end
        end
        return rows_query(list)
    end
    local vals = sql:match("INSERT INTO `spellitemenchantment_dbc` .- VALUES %((.*)%)$")
    if vals then
        local pre, name = vals:match("^(.-)'(.*)'")
        local nums = {}
        for n in pre:gmatch("%d+") do nums[#nums + 1] = tonumber(n) end
        local e = { name = name:gsub("''", "'"), lines = {}, sql = sql }
        for i = 2, #nums, 4 do -- effect, min, max, arg
            e.lines[#e.lines + 1] = { nums[i], nums[i + 1], nums[i + 3] }
        end
        ENCHANTS[nums[1]] = e
    end
    return nil
end
function rw_native_apply(table_name, id)
    if table_name == "item_template" then
        if not (FOODROW[id] or FOOD_EXISTS[id]) then return nil, "no row" end
        FOOD_LIVE[id] = true
        return true
    end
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
    if sql:find("item_instance_affix", 1, true) then -- the mail affix rows (S01-05)
        return rows_query(GRADE_ROWS.affix)
    end
    if sql:find("FROM `mail_items`", 1, true) then
        assert(sql:find("`receiver` = 7", 1, true), "the player's own mail")
        return rows_query(GRADE_ROWS.mail)
    end
    if sql:find("FROM `auctionhouse`", 1, true) then
        return rows_query(GRADE_ROWS.auction)
    end
    local done_id = sql:match("SET `status` = 'done'.-WHERE `id` = '([^']*)' AND `status` = 'owed'")
    if done_id then
        if ROWS[done_id] and ROWS[done_id].status == "owed" then ROWS[done_id].status = "done" end
        return nil
    end
    local closed_id = sql:match("SET `status` = 'failed'.-WHERE `id` = '([^']*)'")
    if closed_id then
        if ROWS[closed_id] then ROWS[closed_id].status = "failed" end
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
function GetItemTemplate(e)
    if e >= 862500 and not FOOD_LIVE[e] then return nil end
    return { GetName = function() return NAMES[e] or ("item " .. e) end }
end
function CreateLuaEvent(fn) table.insert(EVENTS, fn) end
function RegisterPlayerEvent(id, fn) HOOKS[id] = fn end
function RegisterServerEvent(id, fn) SERVER[id] = fn end
function SendMail(_, _, _, _, _, _, _, _, e, n) table.insert(MAIL, { e, n }) end
function GetPlayersInWorld() return {} end

local P
local function make_player()
    local p = { bags = {}, junk = {}, addon = {}, msgs = {}, skill = 30, saves = 0, gm = false, items = {},
        full = false }
    return setmetatable(p, { __index = {
        GetGUIDLow = function() return 7 end, GetGUID = function() return 7 end,
        IsGM = function(s) return s.gm end,
        IsDead = function(s) return s.dead == true end,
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
            local item = { entry = e, fields = {}, affixes = {} }
            item.SetUInt32Value = function(it, index, value) it.fields[index] = value end
            -- The S01-05 affix method, present only on a build that has it (AFFIX_API).
            if AFFIX_API then
                item.AddAffix = function(it, id)
                    it.affixes[#it.affixes + 1] = id
                    return #it.affixes - 1
                end
            end
            -- The S02-02 instance data methods.
            if DATA_API then
                item.SetData = function(it, key, value)
                    it.data = it.data or {}
                    it.data[key] = value
                    return true
                end
            end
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

dofile(CORE) -- the rules, as ALE loads rustwrath_craft_core.lua first
local Core = RustWrathCraftCore
dofile(SCRIPT)
tick() -- the deferred quality-enchant load
local F = RustWrathForge

-- The dice: every action lands, conditions stay steady and the grade is the best the quality allows,
-- unless a case says otherwise.
local HIT, COND, GRADE = 1, 100, 1
F.roll = function(kind)
    if kind == "condition" then return COND end
    if kind == "grade" then return GRADE end
    return HIT
end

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
    return { sid = f[2], turn = tonumber(f[3]), recipe = f[4], practice = f[5] == "1",
        step = tonumber(f[6]), progress = tonumber(f[7]), difficulty = tonumber(f[8]), quality = tonumber(f[9]),
        maxq = tonumber(f[10]), dur = tonumber(f[11]), maxdur = tonumber(f[12]), focus = tonumber(f[13]),
        maxfocus = tonumber(f[14]), condition = f[15], rhythm = tonumber(f[16]), buffs = f[17],
        fine = tonumber(f[18]), master = tonumber(f[19]), basep = tonumber(f[20]), baseq = tonumber(f[21]) }
end
local function opt(id)
    for i = #P.addon, 1, -1 do
        local line = P.addon[i]
        if line:sub(1, 4) == "OPT\t" and line:sub(5, 4 + #id) == id then
            return fields(line)
        end
    end
end
local function act(id, press)
    local s = state()
    send("ACT\t" .. s.sid .. "\t" .. s.turn .. "\t" .. id .. "\t" .. (press or 0))
end
-- A new character (same guid): an earlier case's open piece is forgotten, settled ones stay settled.
local function fresh(bags, junk)
    for id, row in pairs(ROWS) do
        if row.status == "open" then ROWS[id] = nil end
    end
    P = make_player()
    P.bags, P.junk = bags or { [2840] = 4, [2835] = 1, [2589] = 1 }, junk or {}
    -- The Well Fed queue and the boosted-aura memory are keyed by guid, which every case shares.
    for k in pairs(F.pending) do F.pending[k] = nil end
    for k in pairs(F.boosted) do F.boosted[k] = nil end
    HOOKS[3](3, P)
end
local function line_for(verb, id)
    for i = #P.addon, 1, -1 do
        local line = P.addon[i]
        if line:sub(1, #verb + 1) == verb .. "\t" then
            local f = fields(line)
            if f[2] == id then return f end
        end
    end
end
local fire = function() return { { GetEntry = function() return 2 end } } end
local function aura_effect(amount)
    local e = { amount = amount }
    function e.GetAmount(self) return self.amount end
    function e.SetAmount(self, value) self.amount = value end
    return e
end
local function aura(spell, amounts)
    local list = {}
    for i, amount in ipairs(amounts) do list[i - 1] = aura_effect(amount) end
    local a = {}
    function a.GetAuraId() return spell end
    function a.GetEffect(_, i) return list[i] end
    return a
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
    for token in text:gmatch("%S+") do
        local id, press = token:match("^([^@]+)@?(%d*)$")
        act(id, tonumber(press) or 0)
    end
end
local function done_count()
    local n = 0
    for _, line in ipairs(P.addon) do
        if line:sub(1, 5) == "DONE\t" then n = n + 1 end
    end
    return n
end

-- Routes from a beam search over the core at this recipe (all hits land, the condition stays steady
-- with a roll of 100): no chance action except the fail route. They are the old search's tuning
-- report, pinned so every case is deterministic.
local MASTER = "momentum measured measured careful_polish inspiration careful_polish careful_polish" ..
    " fine_polish polish masterstroke careful_polish hammer" -- quality 240, done with 0 durability left
local FINE = "measured measured inspiration fine_polish polish masterstroke measured hammer" -- quality 125
local PLAIN = "hammer hammer hammer hammer hammer" -- quality 0
local FAIL = "polish polish polish polish polish polish polish polish" -- durability 0, progress 0

case("preview: sixteen actions, this craft's names, the core's numbers", function()
    local st = F.new_piece(F.recipes.girdle, Core.stats_from_rank(30), 0, false)
    local list = F.options_of(st)
    eq(#list, 16, "sixteen actions")
    local seen = {}
    for _, o in ipairs(list) do
        assert(F.crafts.smith.action[o.id], "named action " .. o.id)
        seen[o.id] = true
        eq(o.focus, Core.preview(st, o.id, 0).focus, "focus " .. o.id)
    end
    for _, a in ipairs(Core.ACTIONS) do assert(seen[a.id], "core action " .. a.id) end
    eq(list[1].name, "Hammer Blow", "first action")
    eq(list[1].progress, st.base_progress, "hammer moves the base progress")
    eq(list[2].name, "Heavy Blow", "heavy")
    eq(list[2].chance, 50, "heavy is a 50% action")
    eq(list[2].risky, true, "and risky")
    eq(list[5].name, "Fine Polish", "fine polish")
    eq(list[4].eff_q, 100, "polish efficiency")
    eq(list[5].eff_q, 125, "fine polish efficiency")
    eq(F.crafts.tailor.action.polish.name, "Press", "tailoring's own word")
end)

case("open: the girdle's recipe line, its meta, title and hint", function()
    fresh({ [2840] = 2, [2835] = 1, [2589] = 1 }, { [2840] = 3 })
    P.addon = {}
    send("OPEN\tsmith")
    assert(last("IDLE"), "no piece yet")
    local r = fields(last("RECIPE"))
    eq(r[2], "girdle", "recipe id")
    eq(r[3], "smith", "craft")
    eq(r[4], "Riveted Copper Girdle", "name")
    eq(tonumber(r[5]), 30, "skill")
    eq(tonumber(r[6]), 30, "level")
    eq(tonumber(r[7]), 120, "difficulty")
    eq(tonumber(r[8]), 240, "max quality")
    eq(tonumber(r[9]), 80, "durability")
    eq(tonumber(r[10]), 2851, "makes")
    eq(r[11], "2840:4:5,2835:1:1,2589:1:1", "needs with what is held")
    eq(r[12], "Plain:1,Fine:1.25,Masterwork:1.5", "grades")
    local m = fields(last("META"))
    eq(m[2], "girdle")
    eq(m[3], "1", "can start")
    eq(m[5], "1", "can practice")
    eq(m[7], "Blacksmithing", "skill name")
    eq(fields(last("TIP"))[3], "The Anvil", "title")
    eq(fields(last("TIP"))[4], "2840:2", "masterwork extra")
    assert(fields(last("HINT"))[3]:find("durability", 1, true), "hint")
end)

case("success: Masterwork, ingredients from both bags used once, the items given once", function()
    fresh({ [2840] = 2, [2835] = 1, [2589] = 1 }, { [2840] = 3 }) -- 5 bars: 2 in the bags, 3 in the Junk Bag
    -- The Fine-material field is accepted: a claimed count cannot raise the start quality yet.
    send("START\tgirdle\t2840:4,2835:1,2589:1")
    eq(P.junk[2840], 0, "Junk Bag bars used first")
    eq(P.bags[2840], 1, "one bar left in the bags")
    eq(P.bags[2835], 0, "stone used")
    eq(P.saves, 1, "saved after the start")
    local st = state()
    eq(st.recipe, "girdle", "state names the recipe")
    eq(st.practice, false)
    eq(st.step, 1)
    eq(st.progress, 0)
    eq(st.difficulty, 120)
    eq(st.quality, 0, "no Fine items yet: the claimed Fine counts start at zero")
    eq(st.maxq, 240)
    eq(st.dur, 80)
    eq(st.focus, 250, "focus from the rank")
    eq(st.condition, "steady")
    eq(st.rhythm, 0)
    eq(st.buffs, "0,0,0,0,0")
    eq(st.basep, 26, "base progress at rank 30")
    eq(st.baseq, 21, "base quality at rank 30")
    HIT, COND, GRADE = 1, 100, 1
    route(MASTER)
    local d = fields(last("DONE"))
    eq(d[3], "1", "done")
    eq(d[4], "Masterwork", "grade")
    eq(P.bags[2851], 1, "one Copper Chain Belt")
    eq(P.items[1].fields[43], 100750, "with the Masterwork enchant in slot 7")
    eq(P.bags[2840], 3, "two bars back")
    eq(#P.items, 2, "the belt and the bars, nothing else")
    eq(P.skill, 31, "a skill point")
    eq(ROWS[d[2]].status, "done", "the DB row says done")
end)

case("double settle: a repeated ACT, a QUIT and a second settle call give nothing more", function()
    local sid = fields(last("DONE"))[2]
    local turn = state().turn - 1
    local before = done_count()
    send("ACT\t" .. sid .. "\t" .. turn .. "\theavy") -- the last message again
    send("ACT\t" .. sid .. "\t" .. (turn + 1) .. "\thammer")
    send("QUIT\t" .. sid)
    eq(done_count(), before + 3, "each gets the same DONE line back")
    eq(fields(last("DONE"))[4], "Masterwork", "the same result")
    eq(P.bags[2851], 1, "still one belt")
    eq(P.bags[2840], 3, "still three bars")
    eq(F.settle(P, { sid = sid, status = "done", recipe = "girdle", quality = 240, max_quality = 240 }), false,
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
    HIT, COND, GRADE = 100, 100, 10 -- steady conditions; the route takes no chance action
    route(FINE)
    local d = fields(last("DONE"))
    eq(d[3], "1", "done")
    eq(d[4], "Fine", "grade")
    eq(P.bags[2851], 1, "Copper Chain Belt")
    eq(P.items[1].fields[43], 100700, "with the Fine enchant")
end)

case("a ghost cannot start a piece, not even practice", function()
    fresh({ [2934] = 3 })
    P.dead = true
    P.addon = {}
    send("START\tlight")
    local r = fields(last("RESULT"))
    eq(r[2], "0", "refused")
    assert(r[3]:find("while dead", 1, true), "told why")
    eq(P.bags[2934], 3, "nothing used")
    send("PRACTICE\tlight")
    eq(fields(last("RESULT"))[2], "0", "practice refused too")
    P.dead = false
end)

case("practice: the same panel, nothing used, given, learned or written", function()
    fresh({}) -- no ingredients at all
    P.addon = {}
    send("START\tgirdle")
    assert(fields(last("RESULT"))[3]:find("You need 4 Copper Bar", 1, true), "a real piece needs the bars")
    send("PRACTICE\tgirdle")
    local f = fields(last("RESULT"))
    eq(f[2], "1", "practice accepted without ingredients")
    local st = state()
    eq(st.practice, true, "flagged practice")
    eq(ROWS[st.sid], nil, "no DB row")
    eq(#P.items, 0, "nothing given")
    HIT, COND, GRADE = 1, 100, 1
    route(FINE)
    local d = fields(last("DONE"))
    eq(d[3], "1", "the trial finished")
    eq(d[4], "Masterwork", "its grade")
    eq(d[5], "Practice: would have been Masterwork.", "the end says what it would have been")
    eq(#P.items, 0, "nothing given")
    eq(P.bags[2851], nil, "no belt")
    eq(P.skill, 30, "no skill gained")
    eq(ROWS[st.sid], nil, "no DB row")
    send("OPEN\ttailor")
    assert(last("IDLE"), "no open piece")
end)

case("practice: a ruined trial loses nothing", function()
    fresh({})
    send("PRACTICE\tgirdle")
    HIT, COND = 1, 100
    route(FAIL)
    local d = fields(last("DONE"))
    eq(d[3], "0", "failed")
    assert(d[5]:find("Nothing was used", 1, true), "nothing was used")
    eq(P.skill, 30, "no skill")
end)

case("timing press: a risky action lands only with a good press", function()
    fresh()
    send("START\tgirdle")
    local o = opt("heavy")
    eq(o[4], "1", "heavy usable")
    eq(o[10], "50", "50% base chance")
    eq(o[13], "1", "risky")
    HIT, COND = 80, 100
    act("heavy", 0)
    assert(fields(last("LOG"))[2]:find("misses", 1, true), "80 misses a 50% Heavy Blow")
    eq(state().progress, 0, "a miss moves nothing")
    eq(state().dur, 70, "a miss still wears")
    fresh()
    send("START\tgirdle")
    act("heavy", 100)
    assert(fields(last("LOG"))[2]:find("lands", 1, true), "80 lands an 80% Heavy Blow after a perfect press")
    eq(state().progress, 65, "full heavy progress")
end)

case("conditions: brilliant quadruples quality, then dim, then steady", function()
    fresh()
    send("START\tgirdle")
    HIT, COND = 1, 100
    act("measured") -- spends focus, so Second Wind has room for it
    HIT, COND = 1, 1
    act("hammer") -- the condition roll comes after the blow: brilliant
    eq(state().condition, "brilliant", "brilliant")
    eq(opt("second_wind")[4], "1", "second wind is usable while brilliant")
    HIT, COND = 1, 100
    act("polish")
    eq(state().quality, 84, "base 21 x4")
    eq(state().condition, "dim", "brilliant is followed by dim")
    act("watch")
    eq(state().condition, "steady", "dim goes back to steady")
end)

case("protocol: every line stays under 255 bytes", function()
    fresh({ [2840] = 4, [2835] = 1, [2589] = 1, [2996] = 3, [2320] = 1 })
    P.addon = {}
    send("OPEN")
    send("START\tgirdle\t2840:0,2835:0,2589:0")
    local longest = 0
    for _, line in ipairs(P.addon) do
        longest = math.max(longest, #line)
        assert(#line < 255, "line of " .. #line .. " bytes: " .. line:sub(1, 48))
    end
    assert(longest > 0, "lines were sent")
    send("QUIT\t" .. state().sid)
end)

case("refusals: no ingredients, low skill, no anvil; QUIT fails the piece", function()
    fresh({ [2840] = 3, [2835] = 1, [2589] = 1 })
    send("START\tgirdle")
    local r = fields(last("RESULT"))
    assert(r[3]:find("You need 4 Copper Bar", 1, true), "short a bar")
    eq(P.bags[2840], 3, "nothing used")
    fresh()
    P.skill = 10
    send("START\tgirdle")
    assert(fields(last("RESULT"))[3]:find("Blacksmithing 30", 1, true), "skill")
    send("PRACTICE\tgirdle")
    assert(fields(last("RESULT"))[3]:find("Blacksmithing 30", 1, true), "practice needs the skill too")
    fresh()
    P.GetGameObjectsInRange = function() return {} end
    send("PRACTICE\tgirdle")
    assert(fields(last("RESULT"))[3]:find("anvil", 1, true), "practice still needs the anvil")
    P.GetGameObjectsInRange = nil
    send("START\tgirdle")
    send("QUIT\t" .. state().sid)
    eq(fields(last("DONE"))[3], "0", "walked away")
    eq(P.bags[2851], nil, "nothing made")
end)

case("stale turn, a second START, and reconnect mid-piece with its buffs", function()
    fresh({ [2840] = 8, [2835] = 2, [2589] = 2 })
    send("START\tgirdle")
    act("hammer")
    act("inspiration")
    local s = state()
    eq(s.progress, 26, "one hammer")
    eq(s.buffs, "0,4,0,0,0", "inspiration running")
    eq(s.rhythm, 0, "no rhythm yet")
    send("ACT\t" .. s.sid .. "\t" .. (s.turn - 1) .. "\thammer") -- the first ACT again
    eq(state().progress, 26, "nothing done twice")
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
    eq(r.progress, 26, "same progress")
    eq(r.buffs, "0,4,0,0,0", "same buffs")
    eq(r.condition, "steady", "same condition")
end)

-- The Sewing Table: the same engine with Tailoring's words, recipe and no station.
case("sewing: OPEN tailor lists only the vest, with its own action names", function()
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
    eq(r[3], "tailor", "craft")
    eq(fields(last("META"))[3], "1", "can start anywhere (no station)")
    send("START\tvest")
    eq(opt("hammer")[3], "Running Stitch", "running stitch")
    eq(opt("heavy")[3], "Long Stitch", "long stitch")
    eq(opt("polish")[3], "Press", "press")
    eq(opt("fine_polish")[3], "Fine Needlework", "fine needlework")
    eq(opt("risky_polish")[3], "Hasty Hem", "hasty hem")
    eq(opt("masterstroke")[3], "Finishing Touch", "finishing touch")
    eq(opt("temper")[3], "Mend and Patch", "mend and patch")
    eq(state().recipe, "vest", "the state names its recipe")
end)

case("sewing: Masterwork vest, settled once", function()
    fresh({ [2996] = 3, [2320] = 1 })
    P.GetGameObjectsInRange = function() return {} end -- nowhere near a station
    send("START\tvest")
    eq(P.bags[2996], 0, "bolts used")
    eq(P.bags[2320], 0, "thread used")
    HIT, COND, GRADE = 1, 100, 1
    route(MASTER)
    local d = fields(last("DONE"))
    eq(d[3], "1", "done")
    eq(d[4], "Masterwork", "grade")
    eq(P.bags[2568], 1, "Brown Linen Vest")
    eq(P.items[1].fields[43], 100751, "with the vest's Masterwork enchant")
    send("ACT\t" .. d[2] .. "\t11\thammer")
    eq(P.bags[2568], 1, "still one vest")
end)

case("fail: durability runs out first; nothing made, the metal stays used, settled once", function()
    fresh()
    send("START\tgirdle")
    HIT, COND = 1, 100
    route(FAIL) -- 8 polishes: progress 0, durability 0
    local d = fields(last("DONE"))
    eq(d[3], "0", "failed")
    eq(P.bags[2851], nil, "no belt")
    eq(#P.items, 0, "nothing given")
    eq(P.bags[2840], 0, "bars used")
    eq(ROWS[d[2]].status, "failed", "the DB row says failed")
    send("ACT\t" .. d[2] .. "\t7\tpolish")
    eq(fields(last("DONE"))[3], "0", "a repeat gets the same failure")
    eq(F.sessions[7], nil, "no open piece")
end)

case("quality enchants: four rows made from the items' stats and loaded live", function()
    for _, id in ipairs({ 100700, 100750, 100701, 100751 }) do
        assert(ENCHANTS[id], "row " .. id)
        assert(APPLIED[id], "live " .. id)
    end
    -- Belt: 14 armor, +1 Stamina. Fine x1.25: +4 Armor (3.5 rounds up), +1 Stamina (at least one).
    eq(ENCHANTS[100700].name, "Fine: +4 Armor, +1 Stamina", "fine name")
    eq(table.concat(ENCHANTS[100700].lines[1], ","), "4,4,0", "armor line: resistance, 4, school 0")
    eq(table.concat(ENCHANTS[100700].lines[2], ","), "5,1,7", "stamina line: stat, 1, stamina")
    eq(ENCHANTS[100750].name, "Masterwork: +7 Armor, +1 Stamina", "masterwork name")
    eq(ENCHANTS[100751].name, "Masterwork: +4 Armor", "vest masterwork")
    -- Running it again (a reload) finds the same rows: nothing new.
    local before = 0
    for _ in pairs(ENCHANTS) do before = before + 1 end
    F.ensure_quality()
    local after = 0
    for _ in pairs(ENCHANTS) do after = after + 1 end
    eq(after, before, "the same rows reused")
end)

case("quality enchants: three lines per enchant, the largest first", function()
    local parts = F.quality_effects({ armor = 100, stats = { { 4, 10 }, { 7, 20 }, { 5, 2 }, { 6, 1 } } },
        { name = "Fine", mult = 1.25 })
    eq(#parts, 2, "two enchants for five lines")
    eq(#parts[1].lines, 3, "three in the first")
    eq(parts[1].lines[1].amount, 25, "armor first, the largest")
    eq(parts[1].lines[2].arg, 7, "then stamina")
    eq(parts[1].lines[3].arg, 4, "then strength")
    eq(parts[1].name, "Fine: +25 Armor, +5 Stamina, +3 Strength", "first name")
    eq(parts[2].name, "Fine, more: +1 Intellect, +1 Spirit", "second name")
end)

case("plain: the item with no quality enchant", function()
    fresh()
    send("START\tgirdle")
    HIT, COND, GRADE = 1, 100, 100
    route(PLAIN)
    local d = fields(last("DONE"))
    eq(d[3], "1", "done")
    eq(d[4], "Plain", "grade")
    eq(P.bags[2851], 1, "the belt")
    eq(P.items[1].fields[43], nil, "no enchant")
end)

case("full bags: the piece is owed, then given once when there is room", function()
    fresh({ [2996] = 3, [2320] = 1 })
    send("START\tvest")
    HIT, COND, GRADE = 1, 100, 1
    P.full = true
    route(MASTER)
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

case("grades for mail and auction lists: sent before the list, auctions once a session", function()
    eq(F.stored_bump("0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 100751 0 0 "), 2, "slot 7 Masterwork")
    eq(F.stored_bump("0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 100700 0 0 "), 1, "slot 7 Fine")
    eq(F.stored_bump("100751 0 0"), 0, "slot 0 is not the quality slot")
    fresh()
    local slot7 = string.rep("0 ", 21) .. "100750 0 0 "
    -- S02-02: mail now sends the item data row: item guid, grade, item level bonus, maker.
    GRADE_ROWS.mail = { { 5001, 2, 5, "Maker" } }
    GRADE_ROWS.auction = { { 61, slot7 }, { 62, string.rep("0 ", 21) .. "100701 0 0 " } }
    SENT_ROWS = {}
    eq(PACKETS[0x23A](5, {}, P), true, "the mail list goes on")
    eq(SENT_ROWS[1][1] .. " " .. SENT_ROWS[1][2] .. " " .. SENT_ROWS[1][3], "item_data 5001 2", "mail data row")
    PACKETS[0x258](5, {}, P)
    eq(#SENT_ROWS, 3, "two auction rows")
    eq(SENT_ROWS[3][1] .. " " .. SENT_ROWS[3][2] .. " " .. SENT_ROWS[3][3], "craft_grade_auction 62 1", "fine row")
    PACKETS[0x259](5, {}, P)
    eq(#SENT_ROWS, 3, "auctions already sent this session")
    HOOKS[4](4, P) -- logout: a new client session needs them again
    PACKETS[0x264](5, {}, P)
    eq(#SENT_ROWS, 5, "sent again after a new login")
end)

case("an item changed: new rows live, no restart; old pieces keep theirs; overflow into slot 8", function()
    TEMPLATES[2568] = { 20, { 7, 4 }, { 4, 4 }, { 3, 4 }, { 5, 2 } } -- the vest gains stats
    F.ensure_quality()
    local ids = F.quality_ids.vest.Masterwork
    eq(#ids, 2, "two enchants")
    eq(ids[1], 100752, "a new Masterwork row; 100751 stays for the vests made before")
    eq(ids[2], 100753, "and its second part")
    eq(ENCHANTS[100751].name, "Masterwork: +4 Armor", "the old row untouched")
    eq(ENCHANTS[100752].name, "Masterwork: +10 Armor, +2 Stamina, +2 Strength", "new first part")
    eq(ENCHANTS[100753].name, "Masterwork, more: +2 Agility, +1 Intellect", "new second part")
    assert(APPLIED[100752] and APPLIED[100753], "loaded live")
    eq(F.quality_ids.girdle.Masterwork[1], 100750, "the belt keeps its row")
    fresh({ [2996] = 3, [2320] = 1 })
    send("START\tvest")
    HIT, COND, GRADE = 1, 100, 1
    route(MASTER)
    eq(P.items[1].fields[43], 100752, "slot 7")
    eq(P.items[1].fields[46], 100753, "slot 8")
    TEMPLATES[2568] = { 8 }
end)

case("item data (S02-02): a crafted piece carries its grade and maker", function()
    fresh()
    F.quality_ids.test = { Masterwork = { 100750 } }
    eq(F.give_piece(P, { id = "test", makes = 2851 }, { name = "Masterwork", mult = 1.5 }), true,
        "given")
    eq(P.items[1].data.grade, 2, "the Masterwork grade")
    eq(P.items[1].data.maker, 7, "the maker's guid")
    DATA_API = false
    fresh()
    eq(F.give_piece(P, { id = "test", makes = 2851 }, { name = "Masterwork", mult = 1.5 }), true,
        "given without the data store")
    eq(P.items[1].data, nil, "nothing written")
    DATA_API = true
    F.quality_ids.test = nil
end)

case("affixes (S01-05): quality enchants beyond the five slots become item affixes", function()
    fresh()
    local ids = {}   -- eight enchants: five slots, three affixes
    for i = 1, 8 do ids[i] = 100749 + i end
    F.quality_ids.test = { Masterwork = ids }
    eq(F.give_piece(P, { id = "test", makes = 2851 }, { name = "Masterwork", mult = 1.5 }), true,
        "given")
    local item = P.items[1]
    eq(item.fields[43], 100750, "slot 7: the first")
    eq(item.fields[46], 100751, "slot 8: the second")
    eq(item.fields[55], 100754, "slot 11: the fifth")
    eq(#item.affixes, 3, "three affixes")
    eq(item.affixes[1], 100755, "the sixth enchant is the first affix")
    eq(item.affixes[3], 100757, "and the eighth the last")
    -- A build without the affix method keeps the five-slot cap and says so.
    AFFIX_API = false
    fresh()
    eq(F.give_piece(P, { id = "test", makes = 2851 }, { name = "Masterwork", mult = 1.5 }), true,
        "given without affixes")
    eq(P.items[1].fields[55], 100754, "five slots as before")
    assert(LOG[#LOG]:find("no affix store", 1, true), "the loss is logged")
    AFFIX_API = true
    F.quality_ids.test = nil
end)

case("affixes (S01-05): a mail list sends each affixed item's ids by item guid", function()
    GRADE_ROWS.mail = {}
    GRADE_ROWS.affix = { { 5001, 100750 }, { 5001, 100751 }, { 5002, 100752 } }
    SENT_ROWS = {}
    eq(PACKETS[0x23A](5, {}, P), true, "the mail list goes on")
    eq(#SENT_ROWS, 2, "one row per item")
    eq(table.concat({ SENT_ROWS[1][1], SENT_ROWS[1][2], SENT_ROWS[1][3] }, " "),
        "item_affix 5001 100750,100751", "the first mail item's affixes")
    eq(table.concat({ SENT_ROWS[2][1], SENT_ROWS[2][2], SENT_ROWS[2][3] }, " "),
        "item_affix 5002 100752", "the second item's")
    GRADE_ROWS.affix = {}
end)


-- Cooking (K01): the third craft, graded dishes and the Well Fed boost.
case("cooking: the third craft, its station, its own sixteen words", function()
    fresh({ [6291] = 1 })
    P.GetGameObjectsInRange = function() return {} end -- nowhere near a fire
    P.addon = {}
    send("OPEN\tcook")
    local recipes = {}
    for _, line in ipairs(P.addon) do
        if line:sub(1, 7) == "RECIPE\t" then recipes[#recipes + 1] = fields(line) end
    end
    eq(#recipes, 3, "three dishes")
    eq(recipes[1][2], "brilliant", "first")
    eq(recipes[1][3], "cook", "craft")
    eq(tonumber(recipes[1][5]), 1, "Brilliant Smallfish is Cooking 1")
    eq(tonumber(recipes[1][7]), 40, "a short craft: difficulty 40")
    eq(tonumber(recipes[1][8]), 80, "quality 80")
    eq(tonumber(recipes[1][9]), 50, "durability 50")
    eq(tonumber(recipes[1][10]), 6290, "makes the stock dish")
    eq(recipes[1][11], "6291:1:1", "one raw fish, held")
    eq(recipes[2][2], "longjaw", "then Longjaw")
    eq(tonumber(recipes[2][5]), 50, "Longjaw Mud Snapper is Cooking 50")
    eq(recipes[3][2], "wolfmeat", "then the meat dish")
    eq(tonumber(recipes[3][5]), 10, "Spiced Wolf Meat is Cooking 10")
    eq(recipes[3][11], "2672:1:0,2678:1:0", "from Stringy Wolf Meat and Mild Spices")
    eq(fields(last("TIP"))[3], "The Cooking Fire", "title")
    local meta = line_for("META", "brilliant")
    eq(meta[3], "0", "no fire, no cooking")
    assert(meta[4]:find("cooking fire", 1, true), "the refusal names the fire")
    eq(meta[7], "Cooking", "skill name")
    send("START\tbrilliant")
    assert(fields(last("RESULT"))[3]:find("cooking fire", 1, true), "START is refused too")
    P.addon = {}
    eq(HOOKS[42](42, P, "cook"), false, "the .cook command is handled")
    eq(P.addon[1], "SHOW\tcook", "and opens the Cooking Fire")
    P.GetGameObjectsInRange = fire
    send("START\tbrilliant")
    eq(fields(last("RESULT"))[2], "1", "a fire is station enough")
    local names = {
        hammer = "Sear", heavy = "Flash Fry", measured = "Simmer", polish = "Season",
        fine_polish = "Fine Seasoning", risky_polish = "Flambé", careful_polish = "Baste",
        masterstroke = "Chef's Touch", momentum = "Stoke the Fire", inspiration = "Taste and Adjust",
        steady_hands = "Steady Hand", set_shape = "Plate It", temper = "Cool the Pan",
        spare = "Low Heat", second_wind = "Catch Your Breath", watch = "Let It Rest",
    }
    for id, name in pairs(names) do
        local o = opt(id)
        eq(o[3], name, id)
        assert(o[16] ~= "", "a line of text for " .. id)
    end
    eq(F.crafts.cook.action.heavy.chance, nil, "the chance is the core's")
    eq(opt("heavy")[10], "50", "Flash Fry is a 50% action")
    eq(opt("heavy")[13], "1", "and risky")
    send("QUIT\t" .. state().sid)
end)

case("cooking: plain fish finishes a short craft and gives the stock dish", function()
    fresh({ [6291] = 1 })
    P.skill = 1 -- a fresh cook
    P.GetGameObjectsInRange = fire
    send("START\tbrilliant")
    eq(P.bags[6291], 0, "the raw fish is used")
    local st = state()
    eq(st.recipe, "brilliant", "the dish")
    eq(st.quality, 0, "plain fish start at zero")
    eq(st.difficulty, 40, "two Searches")
    eq(st.maxq, 80, "quality 80")
    eq(st.dur, 50, "five actions at most")
    eq(st.basep, 20, "base progress at Cooking 1")
    eq(st.baseq, 16, "base quality at Cooking 1")
    HIT, COND, GRADE = 1, 100, 100 -- every action lands, the grade rolls Plain
    route("hammer polish polish polish hammer")
    local d = fields(last("DONE"))
    eq(d[3], "1", "done")
    eq(d[4], "Plain", "plain")
    eq(d[5], "Plain work: Brilliant Smallfish.", "the stock dish is named")
    eq(P.bags[6290], 1, "one Brilliant Smallfish")
    eq(P.bags[862500], nil, "no graded dish")
    eq(P.bags[862520], nil, "no extra serving")
    eq(P.skill, 2, "a Cooking point")
end)

case("cooking: Fine fish raise the start quality and are used before plain fish", function()
    fresh({ [6291] = 1, [862000] = 1 })
    P.skill = 1
    P.GetGameObjectsInRange = fire
    send("OPEN\tcook")
    eq(line_for("RECIPE", "brilliant")[11], "6291:1:2", "plain and Fine both count as held")
    send("START\tbrilliant")
    eq(P.bags[862000], 0, "the Fine fish goes")
    eq(P.bags[6291], 1, "the plain fish stays")
    eq(state().quality, 40, "all Fine: half the maximum quality")
    send("QUIT\t" .. state().sid)
    fresh({ [862000] = 1 }) -- a Fine fish and no plain one still starts the dish
    P.skill = 1
    P.GetGameObjectsInRange = fire
    send("START\tbrilliant")
    eq(fields(last("RESULT"))[2], "1", "a Fine material alone is enough")
    eq(P.bags[862000], 0, "and is the one used")
    eq(state().quality, 40, "still half the maximum quality")
    send("QUIT\t" .. state().sid)
end)

case("cooking: Fine and Masterwork give the graded dish entries", function()
    fresh({ [6291] = 1 })
    P.skill = 1
    P.GetGameObjectsInRange = fire
    send("START\tbrilliant")
    HIT, COND, GRADE = 1, 100, 10 -- quality 52/80: Fine 26%, Masterwork 9%
    route("hammer polish polish polish hammer")
    local st = state()
    eq(st.quality, 52, "three Seasonings")
    eq(st.fine, 26, "Fine chance")
    eq(st.master, 9, "Masterwork chance")
    local d = fields(last("DONE"))
    eq(d[4], "Fine", "fine")
    eq(d[5], "Fine work: Fine Brilliant Smallfish.", "the graded dish is named")
    eq(P.bags[862500], 1, "one Fine Brilliant Smallfish")
    eq(P.bags[6290], nil, "not the stock dish")
    eq(P.items[1].data and P.items[1].data.grade, nil, "no quality raise on food")
    fresh({ [6291] = 1 })
    P.skill = 1
    P.GetGameObjectsInRange = fire
    send("START\tbrilliant")
    HIT, COND, GRADE = 1, 100, 1
    route("hammer polish polish polish hammer")
    d = fields(last("DONE"))
    eq(d[4], "Masterwork", "masterwork")
    eq(d[5], "Masterwork work: Masterwork Brilliant Smallfish and 1 Masterwork Brilliant Smallfish.",
        "the extra serving is named")
    eq(P.bags[862520], 2, "two servings: the dish and one more")
    eq(P.bags[862500], nil, "not the Fine dish")
end)

case("cooking: the graded rows copy the stock dish, and every graded dish is bound", function()
    assert(F.dishes[862500], "the Fine row is known")
    eq(F.dishes[862500].well_fed, nil, "Brilliant Smallfish's Food 433 leads to no Well Fed")
    eq(F.dishes[862500].food_spell, 433, "its eating aura is 433")
    eq(F.dishes[862502].well_fed, 19705, "Spiced Wolf Meat's Food 5004 leads to Well Fed 19705")
    eq(F.dishes[862502].food_spell, 5004, "its eating aura is 5004")
    local fine = FOOD_SQL[862500]
    assert(fine, "the Fine row was inserted")
    assert(fine:find("INSERT INTO `item_template` SELECT 862500, `class`, `subclass`, 'Fine Brilliant Smallfish', `displayid`, 2,"
        .. " FLOOR(`BuyPrice` * 3 / 2), FLOOR(`SellPrice` * 3 / 2)", 1, true),
        "entry, name, Uncommon and the x1.5 prices: " .. fine)
    assert(fine:find("`stackable`, `spellid_1`, `spelltrigger_1`", 1, true), "stack size and use spell copied")
    assert(fine:find("WHERE `entry` = 6290", 1, true), "copied from the stock dish")
    assert(fine:find("'Fine cooking: restores 25% more.'", 1, true), "the tooltip line: " .. fine)
    assert(not fine:find("Well Fed", 1, true), "no Well Fed promise without the aura")
    local master = FOOD_SQL[862520]
    assert(master:find("SELECT 862520, `class`, `subclass`, 'Masterwork Brilliant Smallfish', `displayid`, 3,"
        .. " FLOOR(`BuyPrice` * 2), FLOOR(`SellPrice` * 2)", 1, true), "Rare and the x2 prices: " .. master)
    assert(master:find("restores 50% more.", 1, true), "Masterwork's tooltip line")
    local meat = FOOD_SQL[862502]
    assert(meat:find("restores 25% more, and its Well Fed is 25% stronger.", 1, true), "the Well Fed dish: " .. meat)
    assert(FOOD_LIVE[862500] and FOOD_LIVE[862520] and FOOD_LIVE[862502], "rows made live")
    assert(ITEM_HOOKS[862500] and ITEM_HOOKS[862520] and ITEM_HOOKS[862502], "every graded dish bound")
    eq(ITEM_HOOKS[6290], nil, "the stock dish is never bound")
    local before = 0
    for _ in pairs(FOOD_SQL) do before = before + 1 end
    F.ensure_food()
    local after = 0
    for _ in pairs(FOOD_SQL) do after = after + 1 end
    eq(after, before, "a reload finds the rows and inserts nothing")
end)

case("cooking: a graded dish's eating aura and Well Fed are boosted once, only its own auras", function()
    fresh()
    -- A fish dish: only its eating aura (433), and the pending boost ends there.
    ITEM_HOOKS[862500](2, P, {})
    local unrelated = aura(5004, { 8 })
    HOOKS[64](64, P, unrelated)
    eq(unrelated:GetEffect(0).amount, 8, "another dish's aura is left alone")
    local fish = aura(433, { 8 })
    HOOKS[64](64, P, fish)
    eq(fish:GetEffect(0).amount, 10, "the fish dish restores x1.25")
    eq(F.pending[7], nil, "no Well Fed to wait for")
    -- The Well Fed dish: its eating aura, then its Well Fed.
    ITEM_HOOKS[862502](2, P, {})
    local eating = aura(5004, { 8 })
    HOOKS[64](64, P, eating)
    eq(eating:GetEffect(0).amount, 10, "the eating aura restores x1.25")
    local fine = aura(19705, { 2, 2 })
    HOOKS[64](64, P, fine)
    eq(fine:GetEffect(0).amount, 3, "2 x1.25 rounds to 3")
    eq(fine:GetEffect(1).amount, 3, "every effect")
    ITEM_HOOKS[862502](2, P, {})
    HOOKS[64](64, P, aura(5004, { 8 }))
    local again = aura(19705, { 2, 2 })
    HOOKS[64](64, P, again)
    eq(again:GetEffect(0).amount, 2, "a boosted aura does not stack")
    eq(F.pending[7], nil, "the pending boost is spent")
    HOOKS[67](67, P, aura(19705, {})) -- it fades
    ITEM_HOOKS[862522](2, P, {})
    HOOKS[64](64, P, aura(5004, { 8 }))
    local master = aura(19705, { 8, 8 })
    HOOKS[64](64, P, master)
    eq(master:GetEffect(0).amount, 12, "8 x1.5")
    eq(master:GetEffect(1).amount, 12, "every effect")
    eq(F.boosted_amount(2, 1.25), 3, "rounding up")
    eq(F.boosted_amount(8, 1.25), 10, "8 x1.25")
    eq(F.boosted_amount(8, 1.5), 12, "8 x1.5")
    HOOKS[67](67, P, aura(19705, {}))
    ITEM_HOOKS[862502](2, P, {})
    F.pending[7].at = os.time() - 61
    local stale = aura(19705, { 8, 8 })
    HOOKS[64](64, P, stale)
    eq(stale:GetEffect(0).amount, 8, "a meal broken by moving never boosts")
end)

case("cooking: a Fine dish whose eat failed never boosts a later plain meal", function()
    fresh()
    local clock = 5000
    GetCurrTime = function() return clock end
    GetTimeDiff = function(old) return (clock - old) % 4294967296 end
    ITEM_HOOKS[862500](2, P, {}) -- the Fine fish used, but its cast fails: no eating aura follows
    clock = clock + 1001
    local plain = aura(433, { 8 }) -- a plain Brilliant Smallfish eaten later: the same food spell
    HOOKS[64](64, P, plain)
    eq(plain:GetEffect(0).amount, 8, "the plain meal is not boosted")
    eq(F.pending[7], nil, "the stale boost is dropped")
    ITEM_HOOKS[862500](2, P, {})
    clock = clock + 1000
    local fine = aura(433, { 8 })
    HOOKS[64](64, P, fine)
    eq(fine:GetEffect(0).amount, 10, "a real meal in the same tick (or a second later) is")
    GetCurrTime, GetTimeDiff = nil, nil
end)

case("cooking: Longjaw asks Cooking 50, and practice still needs the fire", function()
    fresh({ [6289] = 1 })
    P.GetGameObjectsInRange = fire
    P.skill = 30
    send("START\tlongjaw")
    assert(fields(last("RESULT"))[3]:find("Cooking 50", 1, true), "skill")
    P.skill = 50
    send("PRACTICE\tlongjaw")
    eq(fields(last("RESULT"))[2], "1", "practice at 50")
    send("QUIT\t" .. state().sid)
    P.GetGameObjectsInRange = function() return {} end
    send("PRACTICE\tlongjaw")
    assert(fields(last("RESULT"))[3]:find("cooking fire", 1, true), "practice needs the fire too")
end)

-- Leatherworking (LW01): the fourth craft, its recipes, the graded Light Leather and the icons and
-- split the polish added. SK01 writes the Fine leather rows (863000+); the forge only names them.
case("leather: the fourth craft, no station, its own sixteen words", function()
    fresh({ [2934] = 3, [2318] = 4, [2320] = 3 })
    P.GetGameObjectsInRange = function() return {} end -- nowhere near anything: leather needs no station
    P.addon = {}
    send("OPEN\tleather")
    local recipes = {}
    for _, line in ipairs(P.addon) do
        if line:sub(1, 7) == "RECIPE\t" then recipes[#recipes + 1] = fields(line) end
    end
    eq(#recipes, 3, "three recipes")
    eq(recipes[1][2], "light", "Light Leather first")
    eq(recipes[1][3], "leather", "craft")
    eq(tonumber(recipes[1][5]), 1, "Light Leather is Leatherworking 1")
    eq(tonumber(recipes[1][7]), 40, "a short craft: difficulty 40")
    eq(tonumber(recipes[1][8]), 80, "quality 80")
    eq(tonumber(recipes[1][9]), 50, "durability 50")
    eq(tonumber(recipes[1][10]), 2318, "makes Light Leather")
    eq(recipes[1][11], "2934:3:3", "three Ruined Leather Scraps")
    eq(recipes[1][12], "Plain:1,Fine:1,Masterwork:1",
        "a stackable: its grades are entries, not stat multipliers")
    eq(recipes[2][2], "boots", "then the boots")
    eq(tonumber(recipes[2][5]), 1, "Handstitched Leather Boots is Leatherworking 1")
    eq(tonumber(recipes[2][10]), 2302, "Handstitched Leather Boots")
    eq(recipes[2][11], "2318:2:4,2320:1:3", "two Light Leather and a Coarse Thread")
    eq(recipes[3][2], "gloves", "then the gloves")
    eq(tonumber(recipes[3][10]), 4239, "Embossed Leather Gloves")
    eq(tonumber(recipes[3][5]), 55, "Embossed Leather Gloves is Leatherworking 55 (trainer_spell 3756)")
    eq(recipes[3][11], "2318:3:4,2320:2:3", "stock reagents: three Light Leather, two Coarse Thread")
    eq(fields(last("TIP"))[3], "The Tanning Rack", "title")
    local meta = line_for("META", "boots")
    eq(meta[3], "1", "no station, so it can start")
    eq(meta[5], "1", "and practice")
    eq(meta[7], "Leatherworking", "skill name")
    P.addon = {}
    eq(HOOKS[42](42, P, "leather"), false, "the .leather command is handled")
    eq(P.addon[1], "SHOW\tleather", "and opens the Tanning Rack")
    send("START\tlight")
    eq(fields(last("RESULT"))[2], "1", "a piece starts with no station")
    local names = {
        hammer = "Stitch", heavy = "Heavy Stitch", measured = "Saddle Stitch", polish = "Burnish",
        fine_polish = "Fine Burnish", risky_polish = "Quick Tool", careful_polish = "Careful Tooling",
        masterstroke = "Master's Mark", momentum = "Work the Hide", inspiration = "Eye for Grain",
        steady_hands = "Firm Grip", set_shape = "Cut to Pattern", temper = "Oil the Leather",
        spare = "Spare the Hide", second_wind = "Catch Your Breath", watch = "Let It Rest",
    }
    for id, name in pairs(names) do
        eq(opt(id)[3], name, id)
        assert(opt(id)[16] ~= "", "a line of text for " .. id)
    end
    eq(opt("heavy")[10], "50", "Heavy Stitch is a 50% action")
    eq(opt("heavy")[13], "1", "and risky")
    send("QUIT\t" .. state().sid)
end)

case("leather: Light Leather's grades are Fine Light Leather 863000, two at Masterwork", function()
    eq(FOOD_SQL[863000], nil, "the forge never writes SK01's Fine leather row")
    fresh({ [2934] = 3 })
    P.skill = 1 -- a fresh leatherworker
    send("START\tlight")
    eq(P.bags[2934], 0, "the scraps are used")
    local st = state()
    eq(st.difficulty, 40, "two Stitches")
    eq(st.maxq, 80, "quality 80")
    eq(st.dur, 50, "five actions at most")
    eq(st.basep, 20, "base progress at Leatherworking 1")
    eq(st.baseq, 16, "base quality at Leatherworking 1")
    HIT, COND, GRADE = 1, 100, 100 -- every action lands, the grade rolls Plain
    route("hammer polish polish polish hammer")
    local d = fields(last("DONE"))
    eq(d[3], "1", "done")
    eq(d[4], "Plain", "plain")
    eq(d[5], "Plain work: Light Leather.", "the stock leather is named")
    eq(P.bags[2318], 1, "one Light Leather")
    eq(P.bags[863000], nil, "no graded leather")
    eq(P.items[1].data and P.items[1].data.grade, nil, "no quality raise on a graded stackable")
    eq(P.skill, 2, "a Leatherworking point")
    FOOD_LIVE[863000] = true -- SK01's row is written and live
    fresh({ [2934] = 3 })
    P.skill = 1
    send("START\tlight")
    HIT, COND, GRADE = 1, 100, 10 -- quality 52/80: Fine 26%, Masterwork 9%
    route("hammer polish polish polish hammer")
    d = fields(last("DONE"))
    eq(d[4], "Fine", "fine")
    eq(d[5], "Fine work: Fine Light Leather.", "the Fine entry is named")
    eq(P.bags[863000], 1, "one Fine Light Leather")
    eq(P.bags[2318], nil, "not the plain leather")
    fresh({ [2934] = 3 })
    P.skill = 1
    send("START\tlight")
    HIT, COND, GRADE = 1, 100, 1
    route("hammer polish polish polish hammer")
    d = fields(last("DONE"))
    eq(d[4], "Masterwork", "masterwork")
    eq(d[5], "Masterwork work: Fine Light Leather and 1 Fine Light Leather.", "the second one is named")
    eq(P.bags[863000], 2, "a Masterwork gives two Fine Light Leather")
    FOOD_LIVE[863000] = nil -- SK01 has not written the row yet
    fresh({ [2934] = 3 })
    P.skill = 1
    send("START\tlight")
    HIT, COND, GRADE = 1, 100, 1
    route("hammer polish polish polish hammer")
    d = fields(last("DONE"))
    eq(d[4], "Masterwork", "the roll still names the grade")
    eq(d[5], "Masterwork work: Light Leather and 1 Light Leather.", "named as the plain item")
    eq(P.bags[2318], 2, "two plain Light Leather")
    eq(P.bags[863000], nil, "no entry the bags cannot hold")
    eq(FOOD_SQL[863000], nil, "and the forge still wrote no row")
end)

case("leather: a Fine Light Leather starts the boots higher, and the grade rides slot 7", function()
    TEMPLATES[2302] = { 20, { 7, 3 } } -- the boots' armor and Stamina, as item_template has them
    F.ensure_quality()
    local ids = F.quality_ids.boots
    assert(ids and ids.Fine and ids.Masterwork, "the boots have their two grades")
    fresh({ [2318] = 2, [863000] = 1, [2320] = 1 })
    P.skill = 1
    send("START\tboots")
    eq(P.bags[863000], 0, "the Fine leather is used first")
    eq(P.bags[2318], 1, "the plain leather stays")
    eq(P.bags[2320], 0, "the thread goes")
    eq(state().quality, 16, "one of three pieces Fine: half the quality, a third of it")
    HIT, COND, GRADE = 1, 100, 1
    route("hammer polish polish polish hammer hammer")
    local d = fields(last("DONE"))
    eq(d[4], "Masterwork", "masterwork")
    eq(P.bags[2302], 1, "one pair of Handstitched Leather Boots")
    eq(P.items[1].fields[43], ids.Masterwork[1], "slot 7 carries the grade")
    -- Gloves: two of the three Light Leather Fine, of five pieces of material in all.
    fresh({ [2318] = 2, [863000] = 2, [2320] = 2 })
    P.skill = 55
    send("START\tgloves")
    eq(state().quality, 40, "two of five pieces Fine: half of 200, two fifths")
    eq(P.bags[863000], 0, "both Fine leathers go")
    eq(P.bags[2318], 1, "the plain one stays")
    eq(P.bags[2320], 0, "both Coarse Thread go (the thread has no Fine entry)")
    send("QUIT\t" .. state().sid)
end)

case("split: the recipe line carries what is held plain and what is Fine", function()
    fresh({ [2318] = 1, [863000] = 2, [2320] = 1 })
    P.addon = {}
    send("OPEN\tleather")
    local r = line_for("RECIPE", "boots")
    eq(r[11], "2318:2:3,2320:1:1", "plain and Fine both count as held")
    eq(r[13], "2318:1:2,2320:1:0", "one plain and two Fine; the thread has no Fine entry")
    eq(line_for("RECIPE", "gloves")[13], "2318:1:2,2320:1:0", "the same materials for the gloves")
    eq(line_for("RECIPE", "light")[13], "2934:0:0", "Ruined Leather Scraps have no Fine entry")
    fresh({ [2934] = 2 })
    send("OPEN\tleather")
    local meta = line_for("META", "light")
    eq(meta[3], "0", "two scraps are not three")
    assert(meta[4]:find("You need 3 Ruined Leather Scraps", 1, true), "the refusal names them")
end)

case("icons: every action of every craft is sent with that craft's own icon", function()
    assert(F.crafts.cook.action.hammer.icon ~= F.crafts.smith.action.hammer.icon, "cooking has its own icons")
    assert(F.crafts.tailor.action.polish.icon ~= F.crafts.smith.action.polish.icon, "sewing has its own")
    assert(F.crafts.leather.action.risky_polish.icon ~= F.crafts.smith.action.risky_polish.icon,
        "leatherworking has its own")
    for _, id in ipairs({ "girdle", "vest", "brilliant", "longjaw", "wolfmeat", "light", "boots", "gloves" }) do
        local r = F.recipes[id]
        fresh({})
        P.skill = 100
        P.GetGameObjectsInRange = (r.craft == "cook") and fire or nil
        P.addon = {}
        send("PRACTICE\t" .. id)
        eq(fields(last("RESULT"))[2], "1", id .. ": practice started")
        local count = 0
        for _, line in ipairs(P.addon) do
            if line:sub(1, 4) == "OPT\t" then
                count = count + 1
                local f = fields(line)
                assert(#line < 255, id .. " " .. f[2] .. ": a line of " .. #line .. " bytes")
                assert(f[17] and f[17]:find("^Interface\\Icons\\"), id .. " " .. f[2] .. ": a stock icon path")
                eq(f[17], F.crafts[r.craft].action[f[2]].icon, id .. " " .. f[2] .. ": its craft's icon")
            end
        end
        eq(count, 16, id .. ": sixteen action lines, each with an icon")
        send("QUIT\t" .. state().sid)
    end
end)
return table.concat(results, "\n") .. "\n"
