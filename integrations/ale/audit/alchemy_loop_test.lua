-- The alchemy loop, end to end in one mock server (lupa Lua 5.2 runner): an ingredient is
-- previewed (volatility), brewed (discovery), read in the notebook and saved, distilled (an
-- essence with its amount and an extract), and the brew is used. Run:
--   python integrations/ale/audit/alchemy_loop_test.py
-- The mock world is the alchemy harness's (test_all.lua), reduced to what the loop needs:
-- the world and character DB stand-ins, units, auras, timers and the ALE API surface.
io.stdout:setvbuf("no")
io.stdout:setvbuf("no")
-- Run from anywhere: python run_lua.py <this folder>/test_all.lua (paths follow this file).
local HERE = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./"
local DIR = HERE .. "../"
local SCR = HERE .. "alchemy_data/"
local FILES = {
    "rustwrath_alchemy.lua", "rustwrath_alchemy_data.lua", "rustwrath_alchemy_effects.lua",
    -- ALE sorts by path: "w10" sorts before "w2" (1 < 2), so the wave 10 files load first.
    "rustwrath_alchemy_w10_modifiers.lua", "rustwrath_alchemy_w10_uniques.lua",
    "rustwrath_alchemy_w2_life.lua", "rustwrath_alchemy_w2_wounds.lua", "rustwrath_alchemy_w3_control.lua",
    "rustwrath_alchemy_w3_motion.lua", "rustwrath_alchemy_w4_fate.lua", "rustwrath_alchemy_w4_rules.lua", "rustwrath_alchemy_w5_bargains.lua", "rustwrath_alchemy_w5_magic.lua", "rustwrath_alchemy_w5_wards.lua", "rustwrath_alchemy_w6_area.lua", "rustwrath_alchemy_w6_chaos.lua", "rustwrath_alchemy_w6_stealth.lua", "rustwrath_alchemy_w7_body.lua", "rustwrath_alchemy_w7_mind.lua", "rustwrath_alchemy_w8_economy.lua", "rustwrath_alchemy_w8_summons.lua",
    "rustwrath_crafting.lua", "rustwrath_enchant_bottle.lua", "rustwrath_junk_bag.lua", "rustwrath_random_enchants.lua",
    "rustwrath_souls.lua", "rw_native_bridge.lua",
}
do -- ALE sorts by path: check the list is in byte order.
    for i = 2, #FILES do assert(FILES[i - 1] < FILES[i], "order " .. FILES[i]) end
end
local WAVES = { "rustwrath_alchemy_w10_modifiers.lua", "rustwrath_alchemy_w10_uniques.lua",
    "rustwrath_alchemy_w2_life.lua", "rustwrath_alchemy_w2_wounds.lua", "rustwrath_alchemy_w3_control.lua",
    "rustwrath_alchemy_w3_motion.lua", "rustwrath_alchemy_w4_fate.lua", "rustwrath_alchemy_w4_rules.lua", "rustwrath_alchemy_w5_bargains.lua", "rustwrath_alchemy_w5_magic.lua", "rustwrath_alchemy_w5_wards.lua", "rustwrath_alchemy_w6_area.lua", "rustwrath_alchemy_w6_chaos.lua", "rustwrath_alchemy_w6_stealth.lua", "rustwrath_alchemy_w7_body.lua", "rustwrath_alchemy_w7_mind.lua", "rustwrath_alchemy_w8_economy.lua", "rustwrath_alchemy_w8_summons.lua" }

local function lines_of(p)
    local t = {}
    for l in io.lines(p) do if l ~= "" then t[#t + 1] = l end end
    return t
end
local SPELL_COLS = lines_of(SCR .. "spell_dbc_columns.txt")
local ITEM_COLS = lines_of(SCR .. "item_template_columns.txt")
local SPELL_COLSET = {}
for _, c in ipairs(SPELL_COLS) do SPELL_COLSET[c] = true end
local ALE, ALE_ANY = {}, {}
for l in io.lines(SCR .. "ale_by_class.txt") do
    local c, m = l:match("^(%S+) (%S+)")
    if c then ALE[c] = ALE[c] or {}; ALE[c][m] = true; ALE_ANY[m] = (ALE_ANY[m] and ALE_ANY[m] .. "," or "") .. c end
end
local PLAYER_CLASSES = { "Object", "WorldObject", "Unit", "Player" }
local CREATURE_CLASSES = { "Object", "WorldObject", "Unit", "Creature" }

-- Reporting -------------------------------------------------------------------------------------------
local ERRORS, ERR_N = {}, {}
local INFO = {} -- category -> { text -> count }
local function note(cat, text)
    INFO[cat] = INFO[cat] or {}
    INFO[cat][text] = (INFO[cat][text] or 0) + 1
end
local function short_tb(tb)
    local out = {}
    for l in tostring(tb):gmatch("[^\n]+") do
        local f = l:match("integrations/ale/([%w_]+%.lua:%d+)")
        if f and #out < 4 then out[#out + 1] = f end
    end
    return table.concat(out, " < ")
end
local function record_error(where, err)
    local msg = tostring(err):match("^[^\n]*") .. "  [" .. short_tb(err) .. "]"
    local key = where .. ": " .. msg
    if not ERR_N[key] then ERR_N[key] = 0; ERRORS[#ERRORS + 1] = key end
    ERR_N[key] = ERR_N[key] + 1
end
local function safe(where, fn, ...)
    local r = table.pack(xpcall(fn, debug.traceback, ...))
    if not r[1] then record_error(where, r[2]); return nil end
    return table.unpack(r, 2, r.n)
end
local function caller_file()
    for lvl = 2, 40 do
        local i = debug.getinfo(lvl, "Sl")
        if not i then break end
        local f = i.source:match("integrations/ale/([%w_]+%.lua)$")
        if f then return f, i.currentline end
    end
    return "harness", 0
end

-- Time ----------------------------------------------------------------------------------------------
local T = 100000
local EPOCH = 1764800000
local fake_os = setmetatable({ time = function(t) if t then return os.time(t) end return EPOCH + math.floor(T / 1000) end },
    { __index = os })
math.randomseed(7)

-- The database (persists across loads) -----------------------------------------------------------------
local DB = { world = {}, recipe = {}, recipe_order = {}, item = {}, item_order = {}, item_template = {}, spell = {},
    unknown = {} }
local function rows(list)
    if not list or #list == 0 then return nil end
    local i = 1
    local q = {}
    local function v(c) local r = list[i]; return r[c + 1] end
    function q:GetString(c) local x = v(c); return x == nil and "" or tostring(x) end
    function q:GetUInt32(c) return math.floor(tonumber(v(c)) or 0) end
    function q:GetInt32(c) return math.floor(tonumber(v(c)) or 0) end
    function q:GetUInt64(c) return math.floor(tonumber(v(c)) or 0) end
    function q:GetFloat(c) return tonumber(v(c)) or 0 end
    function q:GetBool(c) return (tonumber(v(c)) or 0) ~= 0 end
    function q:IsNull(c) return v(c) == nil end
    function q:NextRow() i = i + 1; return list[i] ~= nil end
    function q:GetRowCount() return #list end
    function q:GetColumnCount() return #list[1] end
    return q
end
-- Splits an SQL select list at top-level commas (quotes respected).
local function split_select(s)
    local out, cur, q, i = {}, {}, false, 1
    while i <= #s do
        local c = s:sub(i, i)
        if q then
            cur[#cur + 1] = c
            if c == "\\" then cur[#cur + 1] = s:sub(i + 1, i + 1); i = i + 1
            elseif c == "'" then
                if s:sub(i + 1, i + 1) == "'" then cur[#cur + 1] = "'"; i = i + 1 else q = false end
            end
        elseif c == "'" then q = true; cur[#cur + 1] = c
        elseif c == "," then out[#out + 1] = table.concat(cur):match("^%s*(.-)%s*$"); cur = {}
        else cur[#cur + 1] = c end
        i = i + 1
    end
    out[#out + 1] = table.concat(cur):match("^%s*(.-)%s*$")
    return out
end
local function unq(v) if v:sub(1, 1) == "'" then return (v:sub(2, -2):gsub("''", "'")) end return v end
local SHELL = { -- the seeded shells' effect columns (DUMMY_POOLS)
    [851500] = { Effect_1 = "6", EffectAura_1 = "29", DurationIndex = "21" },
    [854500] = { Effect_1 = "6", EffectAura_1 = "3", DurationIndex = "21" },
    [856000] = { Effect_1 = "6", EffectAura_1 = "8", DurationIndex = "21" },
    [856500] = { Effect_1 = "2", EffectAura_1 = "0", DurationIndex = "0" },
    [857000] = { Effect_1 = "10", EffectAura_1 = "0", DurationIndex = "0" },
}
local SPELL_LIVE = {}
local SQL_LOG = { world = 0, char = 0 }
local CREATURE_BY_NAME = {}
local function WorldDBQuery(sql)
    SQL_LOG.world = SQL_LOG.world + 1
    local s = sql
    if s:find("^%s*CREATE TABLE") then return nil end
    local name = s:match("^SELECT `value` FROM `rw_alch2_world` WHERE `name` = '(.-)'")
    if name then return DB.world[name] and rows({ { DB.world[name] } }) end
    local n, v = s:match("^INSERT IGNORE INTO `rw_alch2_world` .-VALUES %('(.-)', '(.-)'%)")
    if n then DB.world[n] = DB.world[n] or v; return nil end
    n, v = s:match("^REPLACE INTO `rw_alch2_world` .-VALUES %('(.-)', '(.-)'%)")
    if n then DB.world[n] = v; return nil end
    if s:find("^SELECT `effect`, `essences` FROM `rw_alch2_recipe`") then
        local out = {}
        for _, id in ipairs(DB.recipe_order) do out[#out + 1] = { id, DB.recipe[id] } end
        return rows(out)
    end
    n, v = s:match("^INSERT IGNORE INTO `rw_alch2_recipe` .-VALUES %('(.-)', '(.-)'%)")
    if n then
        if not DB.recipe[n] then DB.recipe[n] = v; DB.recipe_order[#DB.recipe_order + 1] = n end
        return nil
    end
    n, v = s:match("^REPLACE INTO `rw_alch2_recipe` .-VALUES %('(.-)', '(.-)'%)")
    if n then
        if not DB.recipe[n] then DB.recipe_order[#DB.recipe_order + 1] = n end
        DB.recipe[n] = v
        return nil
    end
    if s:find("^SELECT `entry`, `kind`, `form`, `data`, `name` FROM `rw_alch2_item`") then
        local out = {}
        for _, h in ipairs(DB.item_order) do local r = DB.item[h]; out[#out + 1] = { r.entry, r.kind, r.form, r.data, r.name } end
        return rows(out)
    end
    local h = s:match("^SELECT `entry` FROM `rw_alch2_item` WHERE `hash` = '(%x+)'")
    if h then return DB.item[h] and rows({ { DB.item[h].entry } }) end
    local hh, e, kind, form, data, nm = s:match("^INSERT INTO `rw_alch2_item` .- VALUES %('(%x+)', (%d+), '(.-)', '(.-)', '(.-)', (.*)%)$")
    if hh then
        assert(not DB.item[hh], "duplicate item hash")
        DB.item[hh] = { entry = tonumber(e), kind = kind, form = form, data = data, name = unq(nm) }
        DB.item_order[#DB.item_order + 1] = hh
        if #data > 500 then note("SQL", "rw_alch2_item.data over 500 chars") end
        return nil
    end
    local tname = s:match("information_schema%.COLUMNS .- TABLE_NAME = '([%w_]+)'")
    if tname then
        local list = tname == "spell_dbc" and SPELL_COLS or tname == "item_template" and ITEM_COLS or nil
        if not list then return nil end
        local out = {}
        for _, c in ipairs(list) do out[#out + 1] = { c } end
        return rows(out)
    end
    local sid = s:match("^SELECT 1 FROM spell_dbc WHERE ID = (%d+)$")
    if sid then return DB.spell[tonumber(sid)] and rows({ { 1 } }) end
    local list, from = s:match("^INSERT INTO spell_dbc SELECT (.*) FROM spell_dbc WHERE ID = (%d+)$")
    if list then
        local vals = split_select(list)
        if #vals ~= #SPELL_COLS then note("SQL", "spell_dbc insert with " .. #vals .. " values for " .. #SPELL_COLS .. " columns") end
        local row = { from = tonumber(from) }
        local shell = SHELL[tonumber(from)] or {}
        for i, c in ipairs(SPELL_COLS) do
            local x = vals[i] or ("`" .. c .. "`")
            if x == "`" .. c .. "`" then row[c] = shell[c] else row[c] = unq(x) end
        end
        local id = tonumber(row.ID)
        if DB.spell[id] then note("SQL", "spell_dbc row inserted twice: " .. id) end
        DB.spell[id] = row
        return nil
    end
    local lo, hi = s:match("^SELECT MAX%(`entry`%) FROM `item_template` WHERE `entry` BETWEEN (%d+) AND (%d+)")
    if lo then
        local m
        for e2 in pairs(DB.item_template) do if e2 >= tonumber(lo) and e2 <= tonumber(hi) and (not m or e2 > m) then m = e2 end end
        return rows({ { m } })
    end
    list, from = s:match("^INSERT INTO `item_template` SELECT (.*) FROM `item_template` WHERE `entry` = (%d+)$")
    if list then
        local vals = split_select(list)
        if #vals ~= #ITEM_COLS then note("SQL", "item_template insert value count " .. #vals) end
        local row = {}
        for i, c in ipairs(ITEM_COLS) do row[c] = vals[i] and unq(vals[i]) end
        local id = tonumber(row.entry)
        row.spellid_1 = tonumber(row.spellid_1) or 0
        DB.item_template[id] = row
        return nil
    end
    local one = s:match("^SELECT 1 FROM `item_template` WHERE `entry` = (%d+)")
    if one then return DB.item_template[tonumber(one)] and rows({ { 1 } }) end
    lo, hi = s:match("^SELECT `entry`, `spellid_1` FROM `item_template` WHERE `entry` BETWEEN (%d+) AND (%d+)")
    if lo then
        local out = {}
        for e2, r in pairs(DB.item_template) do if e2 >= tonumber(lo) and e2 <= tonumber(hi) then out[#out + 1] = { e2, r.spellid_1 } end end
        table.sort(out, function(a, b) return a[1] < b[1] end)
        return rows(out)
    end
    local del = s:match("^DELETE FROM `item_template` WHERE `entry` = (%d+)")
    if del then DB.item_template[tonumber(del)] = nil; return nil end
    if s:find("gameobject_template") then
        local inl = s:match("IN %(([%d, ]+)%)")
        if inl then
            local out = {}
            for x in inl:gmatch("%d+") do out[#out + 1] = { tonumber(x) } end
            return rows(out)
        end
        local eq = s:match("entry = (%d+)")
        if eq then return rows({ { tonumber(eq) } }) end
        return nil
    end
    if s:find("creature_template") then
        local nmq = s:match("`name` = '(.-)'")
        if nmq then
            CREATURE_BY_NAME[nmq] = CREATURE_BY_NAME[nmq] or (31000 + #s % 97)
            return rows({ { CREATURE_BY_NAME[nmq] } })
        end
        local eq = s:match("entry = (%d+)")
        if eq then return rows({ { tonumber(eq) } }) end
        if s:find("`rank` = 0") then return rows({ { 100, 10, 12 }, { 101, 20, 22 }, { 102, 70, 72 } }) end
        return nil
    end
    if s:find("rw_native_cache_epoch") then return nil end
    DB.unknown[s:sub(1, 90)] = true
    return nil
end
local CHAR_SQL = {}
-- The character DB, as far as the loop needs it: the notebook's notes persist, so a saved
-- note is read back. Every other query stays empty (the game's DB is the owner's check).
local NOTES = {} -- guid -> { entry = text }
local JUNK = {} -- guid -> { [slot] = { entry, count } }: the Junk Bag's rw_junk_bag rows
local function char_rows(list)
    if not list or #list == 0 then return nil end
    local i = 1
    local q = {}
    function q:GetString(c) local r = list[i]; return r[c + 1] == nil and "" or tostring(r[c + 1]) end
    function q:GetUInt32(c) return math.floor(tonumber(list[i][c + 1]) or 0) end
    function q:GetInt32(c) return math.floor(tonumber(list[i][c + 1]) or 0) end
    function q:NextRow() i = i + 1; return list[i] ~= nil end
    return q
end
local function CharDBQuery(sql)
    SQL_LOG.char = SQL_LOG.char + 1; CHAR_SQL[#CHAR_SQL + 1] = sql
    local guid = sql:match("FROM `rw_alch2_note` WHERE `guid` = (%d+)")
    if guid then
        local out = {}
        for entry, text in pairs(NOTES[tonumber(guid)] or {}) do out[#out + 1] = { entry, text } end
        return char_rows(out)
    end
    guid = sql:match("FROM `rw_junk_bag` WHERE `guid` = (%d+)")
    if guid then
        local out = {}
        for slot, s in pairs(JUNK[tonumber(guid)] or {}) do out[#out + 1] = { slot, s.entry, s.count } end
        return char_rows(out)
    end
    return nil
end
local function CharDBExecute(sql)
    SQL_LOG.char = SQL_LOG.char + 1; CHAR_SQL[#CHAR_SQL + 1] = sql
    local g, e, text = sql:match("REPLACE INTO `rw_alch2_note` %(`guid`, `entry`, `text`%) VALUES %((%d+), (%d+), '(.-)'%)")
    if g then
        NOTES[tonumber(g)] = NOTES[tonumber(g)] or {}
        NOTES[tonumber(g)][tonumber(e)] = text
    end
    g, e = sql:match("DELETE FROM `rw_alch2_note` WHERE `guid` = (%d+) AND `entry` = (%d+)")
    if g and NOTES[tonumber(g)] then NOTES[tonumber(g)][tonumber(e)] = nil end
    local g2, slot, entry, count = sql:match("REPLACE INTO `rw_junk_bag` %(`guid`, `slot`, `entry`, `count`%) VALUES %((%d+), (%d+), (%d+), (%d+)%)")
    if g2 then
        JUNK[tonumber(g2)] = JUNK[tonumber(g2)] or {}
        JUNK[tonumber(g2)][tonumber(slot)] = { entry = tonumber(entry), count = tonumber(count) }
    end
    g2, slot = sql:match("DELETE FROM `rw_junk_bag` WHERE `guid` = (%d+) AND `slot` = (%d+)")
    if g2 and JUNK[tonumber(g2)] then JUNK[tonumber(g2)][tonumber(slot)] = nil end
end

-- rw_native module stub -------------------------------------------------------------------------------
local ITEM_LIVE = {}
local NATIVE_CALLS = { spell_ranges = {}, items = 0 }
package.preload["rw_native"] = function()
    local mod = {}
    mod.spell_dbc = {
        upsert = function(id) if DB.spell[id] then SPELL_LIVE[id] = true; return true, "ok" end return nil, "no row" end,
        upsert_range = function(a, b)
            NATIVE_CALLS.spell_ranges[#NATIVE_CALLS.spell_ranges + 1] = a .. "-" .. b
            for id = a, b do
                if not DB.spell[id] then return nil, "no row " .. id end
                SPELL_LIVE[id] = true
            end
            return true, "ok"
        end,
    }
    mod.item_template = {
        upsert = function(e) if DB.item_template[e] then ITEM_LIVE[e] = true; NATIVE_CALLS.items = NATIVE_CALLS.items + 1; return true, "ok" end return nil, "no row" end,
        upsert_range = function(a, b) for e = a, b do ITEM_LIVE[e] = true end return true, "ok" end,
        refresh_all = function() return true, "ok" end,
    }
    mod.spellitemenchantment_dbc = { upsert = function() return true end }
    return mod
end

-- Spell infos -----------------------------------------------------------------------------------------
local STOCK = {
    [133] = { pos = false, school = 4 }, [116] = { pos = false, school = 16 }, [2050] = { pos = true, school = 2 },
    [555] = { pos = true, school = 2 }, [777] = { pos = false, school = 32, aura = { [3] = true } },
    [433] = { pos = true, school = 1, spec = 19 }, [99] = { pos = true, passive = true },
    [8921] = { pos = false, school = 64 }, [403] = { pos = false, school = 8 }, [78] = { pos = false, school = 1 },
    [6603] = { pos = false, school = 1 }, [527] = { pos = true, school = 2 }, [18282] = { pos = true },
}
local SIM_M = {}
local SIM = { __index = function(s, k)
    if not ALE.SpellInfo[k] then note("API", "SpellInfo:" .. k .. " is not an ALE method (" .. caller_file() .. ")"); return nil end
    local f = SIM_M[k]
    if not f then error("STUB MISSING SpellInfo:" .. k, 2) end
    return f
end }
function SIM_M.IsPositive(s) return s.d.pos ~= false end
function SIM_M.IsPassive(s) return s.d.passive == true end
function SIM_M.GetSchoolMask(s) return s.d.school or 1 end
function SIM_M.GetName(s) return "Spell" .. s.id end
function SIM_M.IsProfessionOrRiding() return false end
function SIM_M.IsProfession() return false end
function SIM_M.GetSpellSpecific(s) return s.d.spec or 0 end
function SIM_M.HasAura(s, a) assert(type(a) == "number", "HasAura arg"); return (s.d.aura or {})[a] == true end
function SIM_M.HasEffect(s, e) assert(type(e) == "number", "HasEffect arg"); return (s.d.effect or {})[e] == true end
function SIM_M.IsAbilityOfSkillType() return false end
function SIM_M.GetDispelMask(s) return s.d.dispel or 0 end
function SIM_M.GetAllEffectsMechanicMask(s) return s.d.mech or 0 end
function SIM_M.GetAttributes() return 0 end
function SIM_M.HasAttribute() return false end
function SIM_M.IsChanneled() return false end
function SIM_M.GetCategory() return 0 end
function SIM_M.IsPositiveEffect(s) return s.d.pos ~= false end
function SIM_M.HasAreaAuraEffect() return false end
local function GetSpellInfo(id)
    assert(type(id) == "number", "GetSpellInfo id")
    if id >= 858000 and id <= 859999 then
        if not SPELL_LIVE[id] then return nil end
        local r = DB.spell[id]
        local e1 = tonumber(r.Effect_1)
        return setmetatable({ id = id, d = { pos = true, aura = { [tonumber(r.EffectAura_1) or 0] = e1 == 6 },
            effect = { [e1 or 0] = true }, school = tonumber(r.SchoolMask) } }, SIM)
    end
    local d = STOCK[id] or (id > 0 and id < 100000 and { pos = true }) or nil
    if not d then return nil end
    return setmetatable({ id = id, d = d }, SIM)
end

-- World ------------------------------------------------------------------------------------------------
local S -- the current server (one per load)
local UNITS, NEXT_G = {}, 1000
local ONLINE = {}
local PENDING_GONE = {}
local GOS = {}
local MAP_M = {}
local MAP = setmetatable({}, { __index = function(_, k)
    if not ALE.Map[k] then note("API", "Map:" .. k .. " is not an ALE method"); return nil end
    local f = MAP_M[k]
    if not f then error("STUB MISSING Map:" .. k, 2) end
    return f
end })
function MAP_M.GetWorldObject(_, g)
    if g == nil then return nil end
    local u = UNITS[tonumber(tostring(g))] or GOS[tonumber(tostring(g))]
    if u and not rawget(u, "gone") then return u end
end
function MAP_M.GetHeight(_, x, y, ph) return 0 end
function MAP_M.IsDungeon() return false end
function MAP_M.IsRaid() return false end
function MAP_M.IsBattleground() return false end
function MAP_M.IsArena() return false end
function MAP_M.GetMapId() return 0 end
function MAP_M.GetInstanceId() return 0 end
function MAP_M.GetAreaId() return 12 end
function MAP_M.GetName() return "Eastern Kingdoms" end
function MAP_M.GetCreaturesByAreaId() local o = {} for _, u in pairs(UNITS) do if u.t == 3 and not rawget(u, "gone") then o[#o + 1] = u end end return o end
function MAP_M.GetPlayers() local o = {} for _, u in pairs(ONLINE) do o[#o + 1] = u end return o end

local function hooklist(kind, id) return (S[kind][id]) or {} end
-- ALE calls the bindings from the last pushed down; a number return replaces the amount.
local function chain(kind, id, label, a, b, n, extra)
    local list = hooklist(kind, id)
    for i = #list, 1, -1 do
        local h = list[i]
        local r = safe(label .. " (" .. h.file .. ")", h.fn, id, a, b, n, extra)
        if type(r) == "number" then
            if r < 0 or r ~= r then note("HOOK", label .. " returned a negative/NaN amount from " .. h.file) r = 0 end
            n = math.floor(r)
        end
    end
    return n
end
local function fire(kind, id, label, ...)
    local list = hooklist(kind, id)
    local rets = {}
    for i = #list, 1, -1 do
        local h = list[i]
        rets[#rets + 1] = { file = h.file, r = table.pack(safe(label .. " (" .. h.file .. ")", h.fn, id, ...)) }
    end
    return rets
end
local function fire_bool(kind, id, label, default, ...)
    local result = default
    for _, x in ipairs(fire(kind, id, label, ...)) do
        if type(x.r[1]) == "boolean" and x.r[1] ~= default then result = not default end
    end
    return result
end

local AURA_M = {}
local AURA_MT = { __index = function(a, k)
    if not ALE.Aura[k] then note("API", "Aura:" .. k .. " is not an ALE method (" .. caller_file() .. ")"); return nil end
    local f = AURA_M[k]
    if not f then error("STUB MISSING Aura:" .. k, 2) end
    return f
end }
local remove_aura
function AURA_M.GetAuraId(a) return a.id end
function AURA_M.GetDuration(a) return a.dur end
function AURA_M.GetMaxDuration(a) return a.max end
function AURA_M.SetDuration(a, d) assert(type(d) == "number" and d == math.floor(d), "SetDuration " .. tostring(d)); a.dur = d end
function AURA_M.SetMaxDuration(a, d) assert(type(d) == "number" and d == math.floor(d), "SetMaxDuration " .. tostring(d)); a.max = d end
function AURA_M.GetStackAmount(a) return a.stacks end
function AURA_M.SetStackAmount(a, n) assert(n >= 0 and n <= 255 and math.floor(n) == n, "stacks " .. tostring(n)); a.stacks = n end
function AURA_M.GetCaster(a) local c = a.caster; if c and not rawget(c, "gone") then return c end end
function AURA_M.GetCasterGUID(a) return a.caster and a.caster.g or 0 end
function AURA_M.GetCasterLevel(a) return a.caster and a.caster.level or 1 end
function AURA_M.GetOwner(a) return a.u end
function AURA_M.Remove(a) if a.u.auras[a.id] == a then remove_aura(a.u, a.id, 3) end end

local function is_shape(id) return id >= 858000 and id <= 859999 end
local function hk(u, pid, cid) return u.t == 4 and "PEV" or "CEV", u.t == 4 and pid or cid end
remove_aura = function(u, id, mode)
    local a = u.auras[id]
    if not a then return end
    u.auras[id] = nil
    local kind, ev = hk(u, 67, 8)
    fire(kind, ev, "aura remove", u, a, mode or 1)
end
local function add_aura(u, id, ms, caster, amount)
    if u.dead or rawget(u, "gone") then return nil end
    if u.auras[id] then remove_aura(u, id, 2) end
    local f, l = caller_file()
    local a = setmetatable({ id = id, dur = ms or -1, max = ms or -1, stacks = 1, u = u, caster = caster,
        amount = amount, origin = f .. ":" .. l, born = T }, AURA_MT)
    u.auras[id] = a
    local kind, ev = hk(u, 64, 5)
    fire(kind, ev, "aura apply", u, a)
    return a
end

local kill
local function deal(a, v, n, kind, spell_id)
    if not v or v.dead or rawget(v, "gone") then return 0 end
    n = math.max(0, math.floor(n + 0.5))
    if a and not rawget(a, "gone") then
        local si = GetSpellInfo(spell_id or 133)
        if kind == "spell" then local k, e = hk(a, 70, 11); n = chain(k, e, "spell damage taken", a, v, n, si)
        elseif kind == "periodic" then local k, e = hk(a, 68, 9); n = chain(k, e, "periodic tick", a, v, n, si)
        elseif kind == "melee" then local k, e = hk(a, 69, 10); n = chain(k, e, "melee damage", a, v, n) end
        local k, e = hk(a, 66, 7)
        n = chain(k, e, "on damage", a, v, n)
        if a.t == 4 then n = chain("PEV", 72, "deal damage", a, v, n, kind == "melee" and 0 or 2) end
    end
    v.hp = v.hp - n
    if v.hp <= 0 then v.hp = 0; kill(a, v) end
    return n
end
local function heal(h, r, n, spell_id)
    if not r or r.dead or rawget(r, "gone") then return 0 end
    n = math.max(0, math.floor(n + 0.5))
    if h then local k, e = hk(h, 71, 12); n = chain(k, e, "heal received", h, r, n, GetSpellInfo(spell_id or 2050)) end
    local before = r.hp
    r.hp = math.min(r.max, r.hp + n)
    local gain = r.hp - before
    if h and gain > 0 then local k, e = hk(h, 65, 6); chain(k, e, "on heal", h, r, gain) end
    return gain
end
kill = function(a, v)
    if v.dead then return end
    v.dead = true
    v.hp = 0
    for id in pairs(v.auras) do remove_aura(v, id, 6) end
    if v.t == 4 then
        if a and a.t == 3 then fire("PEV", 8, "killed by creature", a, v)
        elseif a and a.t == 4 and a ~= v then fire("PEV", 6, "kill player", a, v) end
    elseif a and a.t == 4 then
        fire("PEV", 7, "kill creature", a, v)
    end
end

local M = {}
local UM = { __index = function(u, k)
    if type(k) ~= "string" or not k:match("^%u") then return nil end
    local classes = u.t == 4 and PLAYER_CLASSES or CREATURE_CLASSES
    local ok = false
    for _, c in ipairs(classes) do if ALE[c][k] then ok = true break end end
    if not ok then
        local f, l = caller_file()
        note("API", string.format("%s:%s looked up on a %s (%s) at %s:%d", ALE_ANY[k] or "?", k,
            u.t == 4 and "player" or "creature", ALE_ANY[k] and "wrong class" or "not an ALE method", f, l))
        return nil
    end
    if rawget(u, "gone") then error("method " .. k .. " on a removed object", 2) end
    local f = M[k]
    if not f then error("STUB MISSING " .. k, 2) end
    return f
end }
local function new_unit(t, x, y, faction, opts)
    NEXT_G = NEXT_G + 1
    local u = setmetatable({ t = t, g = NEXT_G, hp = 2000, max = 2000, x = x or 0, y = y or 0, z = 0, o = 0,
        auras = {}, power = 500, entry = t == 4 and 0 or 100, dead = false, faction = faction or 1, level = 40,
        stand = 0, incombat = false, ctype = 7, items = {}, flags = {}, phase = 1, speed = {}, name = nil }, UM)
    for k, v in pairs(opts or {}) do rawset(u, k, v) end
    UNITS[u.g] = u
    return u
end
local NEUTRAL = { [35] = true, [7] = true }
local function hostile(a, b) return a.faction ~= b.faction and not NEUTRAL[a.faction] and not NEUTRAL[b.faction] end
local function friendly(a, b) return a.faction == b.faction or a.faction == 35 or b.faction == 35 end
local function dist(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end
local function inrange(u, r, pred)
    local o = {}
    for _, x in pairs(UNITS) do
        if x ~= u and not rawget(x, "gone") and (x.t ~= 4 or ONLINE[x.g]) and dist(u, x) <= (r or 533) and pred(x) then o[#o + 1] = x end
    end
    table.sort(o, function(a, b) return a.g < b.g end)
    return o
end
local function hflag(u, x, h) if h == 1 then return hostile(u, x) elseif h == 2 then return not hostile(u, x) end return true end
local function dflag(x, d) if d == 2 then return x.dead elseif d == 0 then return true end return not x.dead end

-- Event queue -----------------------------------------------------------------------------------------
local EVENTS, NEXT_EV = {}, 1
local function add_event(owner, fn, d, r, file)
    assert(type(fn) == "function", "event fn")
    assert(type(d) == "number" and d >= 0 and math.floor(d) == d, "bad delay " .. tostring(d))
    assert(type(r) == "number" and r >= 0 and math.floor(r) == r, "bad repeats " .. tostring(r))
    local id = NEXT_EV
    NEXT_EV = NEXT_EV + 1
    EVENTS[id] = { owner = owner, fn = fn, d = math.max(1, d), reps = r == 0 and math.huge or r, due = T + math.max(1, d),
        file = file, server = S }
    return id
end

-- Units' methods (the union every file needs) --------------------------------------------------------
function M.GetGUID(u) return u.g end
function M.GetGUIDLow(u) return u.g end
function M.GetEntry(u) return u.entry end
function M.GetTypeId(u) return u.t end
function M.GetName(u) return u.name or ((u.t == 4 and "Player" or "Mob") .. u.g) end
function M.GetX(u) return u.x end
function M.GetY(u) return u.y end
function M.GetZ(u) return u.z end
function M.GetO(u) return u.o end
function M.GetLocation(u) return u.x, u.y, u.z, u.o end
function M.GetMapId() return 0 end
function M.GetMap() return MAP end
function M.GetInstanceId() return 0 end
function M.GetAreaId(u) return u.area or 12 end
function M.GetZoneId() return 12 end
function M.GetPhaseMask(u) return u.phase end
function M.SetPhaseMask(u, p) assert(type(p) == "number"); u.phase = p end
function M.IsInWorld(u) return not rawget(u, "gone") end
function M.RegisterEvent(u, fn, d, r) return add_event(u, fn, d, r or 1, (caller_file())) end
function M.RemoveEventById(u, id) EVENTS[id] = nil end
function M.RemoveEvents(u) for id, e in pairs(EVENTS) do if e.owner == u then EVENTS[id] = nil end end end
function M.GetHealth(u) return u.hp end
function M.GetMaxHealth(u) return u.max end
function M.GetHealthPct(u) return 100 * u.hp / u.max end
function M.HealthBelowPct(u, p) return 100 * u.hp / u.max < p end
function M.HealthAbovePct(u, p) return 100 * u.hp / u.max > p end
function M.SetHealth(u, h) assert(type(h) == "number" and h >= 0, "SetHealth " .. tostring(h)); u.hp = math.min(u.max, math.floor(h)); if u.hp <= 0 then kill(nil, u) end end
function M.SetMaxHealth(u, h) assert(h > 0); u.max = math.floor(h) end
function M.IsDead(u) return u.dead end
function M.IsAlive(u) return not u.dead end
function M.GetAura(u, id) assert(type(id) == "number", "GetAura id"); return u.auras[id] end
function M.HasAura(u, id) assert(type(id) == "number", "HasAura id"); return u.auras[id] ~= nil end
function M.RemoveAura(u, id) assert(type(id) == "number", "RemoveAura id"); remove_aura(u, id, 1) end
function M.RemoveAllAuras(u) for id in pairs(u.auras) do remove_aura(u, id, 1) end end
function M.AddAura(u, id, target)
    assert(type(id) == "number" and target, "AddAura args")
    if is_shape(id) and not SPELL_LIVE[id] then note("CAST", "AddAura of a non-live shape " .. id .. " from " .. caller_file()) return nil end
    return add_aura(target, id, is_shape(id) and -1 or 10000, u)
end
local CAST_COUNT = { custom = 0, aof = 0, spell = 0, shape = {} }
local function shape_cast(caster, target, id, bp)
    local row = DB.spell[id]
    CAST_COUNT.shape[id] = (CAST_COUNT.shape[id] or 0) + 1
    if not SPELL_LIVE[id] then note("CAST", "cast of a shape that is not live: " .. id .. " from " .. caller_file()) return end
    local e1 = tonumber(row.Effect_1)
    if e1 == 6 or e1 == 35 or e1 == 65 then
        add_aura(target, id, -1, caster, bp)
    elseif e1 == 2 then
        deal(caster, target, bp or 0, "spell", id)
    elseif e1 == 10 then
        heal(caster, target, bp or 0, id)
    elseif e1 == 144 then
        note("CAST", "knock shape cast without a dest (CastCustomSpell) from " .. caller_file())
    elseif e1 == 3 then
        -- dummy
    else
        note("CAST", "shape " .. id .. " effect " .. tostring(e1) .. " not modelled")
    end
end
function M.CastCustomSpell(u, target, id, trig, bp0, bp1, bp2)
    assert(type(id) == "number" and target, "CastCustomSpell args")
    assert(bp0 == nil or (type(bp0) == "number" and bp0 == bp0 and math.abs(bp0) < 2 ^ 31), "bp0 " .. tostring(bp0))
    CAST_COUNT.custom = CAST_COUNT.custom + 1
    if u.dead then return end
    if is_shape(id) then shape_cast(u, target, id, bp0 and math.floor(bp0) or nil) end
end
function M.CastSpell(u, target, id, trig)
    assert(type(id) == "number", "CastSpell id")
    CAST_COUNT.spell = CAST_COUNT.spell + 1
    if is_shape(id) then
        local row = DB.spell[id]
        shape_cast(u, target or u, id, row and (tonumber(row.EffectBasePoints_1 or 0) or 0) + 1)
    end
end
function M.CastSpellAoF(u, x, y, z, id, trig)
    assert(type(x) == "number" and type(y) == "number" and type(z) == "number" and type(id) == "number", "CastSpellAoF args")
    CAST_COUNT.aof = CAST_COUNT.aof + 1
    if is_shape(id) and not SPELL_LIVE[id] then note("CAST", "AoF of a non-live shape " .. id) end
end
function M.InterruptSpell() end
function M.StopSpellCast() end
function M.IsCasting(u) return rawget(u, "casting") or false end
function M.GetCurrentSpell(u) return nil end
function M.GetLevel(u) return u.level end
function M.GetPower(u, p) return u.power end
function M.GetMaxPower(u, p) return 1000 end
function M.SetPower(u, n, p) assert(type(n) == "number" and n >= 0, "SetPower " .. tostring(n)); u.power = math.floor(n) end
function M.ModifyPower(u, n, p) u.power = math.max(0, math.min(1000, u.power + n)) end
function M.GetPowerType() return 0 end
function M.GetPowerPct(u) return u.power / 10 end
function M.GetFaction(u) return u.faction end
function M.SetFaction(u, f) assert(type(f) == "number"); u.faction = f end
function M.IsHostileTo(u, o) return hostile(u, o) end
function M.IsFriendlyTo(u, o) return friendly(u, o) end
function M.IsInCombat(u) return u.incombat end
function M.ClearInCombat(u) u.incombat = false end
function M.GetVictim(u) return rawget(u, "victim") end
function M.GetDistance(u, o, y, z)
    if type(o) == "number" then return math.sqrt((u.x - o) ^ 2 + (u.y - y) ^ 2) end
    return dist(u, o)
end
function M.GetDistance2d(u, o, y) if type(o) == "number" then return math.sqrt((u.x - o) ^ 2 + (u.y - y) ^ 2) end return math.sqrt((u.x - o.x) ^ 2 + (u.y - o.y) ^ 2) end
function M.GetExactDistance(u, o) return dist(u, o) end
function M.GetAngle(u, o) return math.atan(o.y - u.y, o.x - u.x) end
function M.GetRelativePoint(u, d, a) return u.x + d * math.cos(u.o + a), u.y + d * math.sin(u.o + a), u.z end
function M.IsInFront() return true end
function M.IsInBack() return false end
function M.IsWithinLoS() return true end
function M.IsWithinDistInMap(u, o, d) return dist(u, o) <= d end
function M.GetPlayersInRange(u, r, h, d) return inrange(u, r, function(x) return x.t == 4 and hflag(u, x, h or 0) and dflag(x, d or 1) end) end
function M.GetCreaturesInRange(u, r, e, h, d) return inrange(u, r, function(x) return x.t == 3 and (not e or e == 0 or x.entry == e) and hflag(u, x, h or 0) and dflag(x, d or 1) end) end
function M.GetFriendlyUnitsInRange(u, r) return inrange(u, r, function(x) return friendly(u, x) and not x.dead end) end
function M.GetUnfriendlyUnitsInRange(u, r) return inrange(u, r, function(x) return not friendly(u, x) and not x.dead end) end
function M.GetGameObjectsInRange(u, r) local o = {} for _, g in pairs(GOS) do if dist(u, g) <= (r or 533) then o[#o + 1] = g end end return o end
function M.GetNearestCreature(u, r, e) for _, x in ipairs(M.GetCreaturesInRange(u, r, e)) do return x end end
function M.GetNearestPlayer(u, r) for _, x in ipairs(M.GetPlayersInRange(u, r)) do return x end end
function M.SendBroadcastMessage(u, s)
    assert(type(s) == "string")
    if s:find("Not live yet") then note("USE", s:sub(1, 160)) end
end
function M.SendAreaTriggerMessage(u, s) end
function M.SendNotification(u, s) end
function M.SendUnitEmote(u, s) end
function M.SendUnitSay(u, s, l) end
function M.SendUnitYell(u, s, l) assert(type(l) == "number", "yell language") end
function M.SendUnitWhisper() end
function M.Emote() end
function M.EmoteState(u, s) assert(type(s) == "number") end
function M.PlayDirectSound(u, id) assert(type(id) == "number") end
function M.PlayDistanceSound() end
function M.SendAddonMessage(u, prefix, msg, kind, to)
    assert(type(prefix) == "string" and type(msg) == "string")
    u.addon = (u.addon or 0) + 1
    u.addon_text = u.addon_text or {}
    u.addon_text[#u.addon_text + 1] = msg
end
function M.IsWorldBoss() return false end
function M.IsDungeonBoss() return false end
function M.IsElite() return false end
function M.GetRank() return 1 end
function M.IsRare() return false end
function M.IsTrigger(u) return u.entry == 12999 end
function M.IsCivilian() return false end
function M.IsGuard() return false end
function M.IsInWater(u) return rawget(u, "water") or false end
function M.IsUnderWater() return false end
function M.IsFalling() return false end
function M.IsFlying() return false end
function M.IsMounted() return false end
function M.IsMoving(u) return rawget(u, "moving") or false end
function M.IsRooted() return false end
function M.IsStopped() return true end
function M.IsCharmed() return false end
function M.IsOnVehicle() return false end
function M.IsAlliance(u) return u.faction == 1 end
function M.IsHorde(u) return u.faction ~= 1 end
function M.IsGM() return false end
function M.GetGMRank() return 0 end
function M.IsInGroup() return false end
function M.IsInSameGroupWith() return false end
function M.IsInSameRaidWith() return false end
function M.GetGroup() return nil end
function M.GetCreatureType(u) return u.ctype end
function M.GetCreatureFamily() return 0 end
function M.GetOwner(u) return rawget(u, "owner") end
function M.GetOwnerGUID(u) local o = rawget(u, "owner"); return o and o.g or 0 end
function M.GetCharmerGUID() return 0 end
function M.GetPetGUID() return 0 end
function M.GetCreatorGUID() return 0 end
function M.GetSelection(u) return rawget(u, "victim") end
function M.GetTarget(u) return rawget(u, "victim") end
function M.SetTarget() end
function M.GetClass() return 1 end
function M.GetRace() return 1 end
function M.GetGender() return 0 end
function M.GetStat(u, i) return 50 + i end
function M.GetArmor() return 1000 end
function M.GetStandState(u) return u.stand end
function M.SetStandState(u, s) u.stand = s end
function M.HasFlag(u, i, f) return u.flags[i .. ":" .. f] or false end
function M.SetFlag(u, i, f) u.flags[i .. ":" .. f] = true end
function M.RemoveFlag(u, i, f) u.flags[i .. ":" .. f] = nil end
function M.GetUnitFlags(u) return rawget(u, "uflags") or 0 end
function M.SetUnitFlags(u, f) rawset(u, "uflags", f) end
function M.GetUInt32Value() return 0 end
function M.SetUInt32Value() end
function M.GetFloatValue() return 0 end
function M.HasUnitState(u, s) return false end
function M.GetSpeed(u, t) return 7 end
function M.GetSpeedRate(u, t) return 1 end
function M.SetSpeed() end
function M.SetSpeedRate() end
function M.GetMovementType() return 0 end
function M.GetTransport() return nil end
function M.GetDrunkValue() return 0 end
function M.SetDrunkValue() end
function M.GetDisplayId() return 100 end
function M.GetNativeDisplayId() return 100 end
function M.SetDisplayId(u, d) assert(type(d) == "number") end
function M.DeMorph() end
function M.SetScale(u, s) assert(type(s) == "number") end
function M.GetScale() return 1 end
function M.NearTeleport(u, x, y, z, o) assert(type(x) == "number" and type(y) == "number" and type(z) == "number" and type(o) == "number", "NearTeleport args"); u.x, u.y, u.z = x, y, z end
function M.Teleport(u, m, x, y, z, o) assert(type(m) == "number" and x and y and z and o, "Teleport args"); u.x, u.y, u.z = x, y, z end
function M.MoveTo(u, id, x, y, z) assert(type(x) == "number") end
function M.MoveJump() end
function M.MoveKnockbackFrom() end
function M.MoveFollow() end
function M.MoveChase() end
function M.MoveClear() end
function M.MoveExpire() end
function M.MoveIdle() end
function M.MoveHome() end
function M.MoveRandom() end
function M.MoveFleeing() end
function M.MoveConfused() end
function M.MoveStop() end
function M.SetFacing() end
function M.SetFacingToObject() end
function M.AttackStart(u, t) if t then rawset(u, "victim", t) end end
function M.AttackStop() end
function M.Attack() end
function M.ClearThreatList() end
function M.ClearThreat() end
function M.AddThreat() end
function M.GetThreatList(u) local o = {} for _, x in pairs(UNITS) do if x.t == 4 and ONLINE[x.g] and hostile(u, x) then o[#o + 1] = x end end return o end
function M.GetAITargets(u) return M.GetThreatList(u) end
function M.GetReactState(u) return rawget(u, "react") or 2 end
function M.SetReactState(u, s) rawset(u, "react", s) end
function M.GetHomePosition(u) return u.x, u.y, u.z, u.o end
function M.SetHomePosition() end
function M.IsRegeneratingHealth(u) return rawget(u, "regen") ~= false end
function M.SetRegeneratingHealth(u, b) assert(type(b) == "boolean", "SetRegeneratingHealth bool"); rawset(u, "regen", b) end
function M.DespawnOrUnsummon(u) PENDING_GONE[#PENDING_GONE + 1] = u end
function M.Respawn() end
function M.SpawnCreature(u, e, x, y, z, o, kind, ms)
    assert(type(e) == "number" and type(x) == "number" and type(y) == "number" and type(z) == "number", "SpawnCreature args")
    assert(kind == nil or type(kind) == "number", "spawn type")
    assert(ms == nil or (type(ms) == "number" and ms >= 0 and math.floor(ms) == ms), "spawn timer " .. tostring(ms))
    local c = new_unit(3, x, y, 35)
    c.z, c.entry = z, e
    c.hp, c.max = 100, 100
    if ms and ms > 0 then add_event(c, function(_, _, _, x2) M.DespawnOrUnsummon(x2) end, ms, 1, "spawn") end
    return c
end
function M.SummonGameObject(u, e, x, y, z, o, secs)
    assert(type(e) == "number" and type(x) == "number", "SummonGameObject args")
    assert(secs == nil or (math.floor(secs) == secs and secs >= 0), "go timer")
    NEXT_G = NEXT_G + 1
    local g = setmetatable({ g = NEXT_G, entry = e, x = x, y = y, z = z }, { __index = function(go, k)
        local f = ({ GetEntry = function(s) return s.entry end, GetGUID = function(s) return s.g end, GetGUIDLow = function(s) return s.g end,
            GetX = function(s) return s.x end, GetY = function(s) return s.y end, GetZ = function(s) return s.z end,
            Despawn = function(s) GOS[s.g] = nil end, RemoveFromWorld = function(s) GOS[s.g] = nil end, SetGoState = function() end,
            GetGoState = function() return 1 end, UseDoorOrButton = function() end, IsInWorld = function(s) return GOS[s.g] ~= nil end,
            SetPhaseMask = function() end, GetName = function() return "GO" end, GetDistance = function(s, o2) return dist(s, o2) end,
            RegisterEvent = function(s, fn, d, r) return add_event(s, fn, d, r or 1, (caller_file())) end,
            RemoveEventById = function(_, id) EVENTS[id] = nil end, IsSpawned = function() return true end,
            GetTypeId = function() return 5 end, GetMap = function() return MAP end, GetMapId = function() return 0 end })[k]
        if not f and type(k) == "string" and k:match("^%u") then error("STUB MISSING GameObject:" .. k, 2) end
        return f
    end })
    g.z = z
    GOS[g.g] = g
    return g
end
function M.GetItemCount(u, e) return u.items[e] or 100 end
function M.HasItem(u, e) return (u.items[e] or 100) > 0 end
function M.AddItem(u, e, n) assert(type(e) == "number" and (n or 1) >= 1); u.items[e] = (u.items[e] or 100) + (n or 1); return {} end
function M.RemoveItem(u, e, n) assert(type(e) == "number" and n >= 1); u.items[e] = (u.items[e] or 100) - n end
function M.GetEquippedItemBySlot(u, s) return { GetClass = function() return 2 end, GetSubClass = function() return 4 end,
    GetEntry = function() return 1234 end, GetItemLevel = function() return 50 end, GetName = function() return "Sword" end } end
function M.GetItemByPos() return nil end
function M.GetItemByEntry() return nil end
function M.HasSkill() return true end
function M.GetSkillValue(u, s) return s == 171 and (rawget(u, "alch") or 350) or 300 end
function M.GetMaxSkillValue() return 450 end
function M.AdvanceSkill() end
function M.GetSpells(u) return { 133, 116, 2050, 99, 6603, 403 } end
function M.HasSpell(u, id) return ({ [133] = 1, [116] = 1, [2050] = 1, [403] = 1 })[id] ~= nil end
function M.LearnSpell() end
function M.RemoveSpell() end
function M.SaveToDB() end
function M.GetSpellCooldownDelay() return 0 end
function M.ResetSpellCooldown() end
function M.ResetAllCooldowns() end
function M.ModifyMoney(u, n) assert(type(n) == "number") end
function M.GetCoinage() return 10000 end
function M.ResurrectPlayer(u, frac)
    local allowed = fire_bool("PEV", 59, "can resurrect", (#hooklist("PEV", 59) == 0), u)
    if not allowed then note("HOOK", "a resurrection was refused by PLAYER_EVENT_ON_CAN_RESURRECT"); return end
    u.dead = false
    u.hp = math.floor(u.max * (frac or 1))
    fire("PEV", 36, "resurrect", u)
end
function M.GetCorpse(u) return nil end
function M.KillPlayer(u) kill(nil, u) end
function M.Kill(u, t) kill(u, t) end
function M.DealDamage(u, t, n, durability, school, spell)
    assert(type(n) == "number" and n >= 0 and math.floor(n) == n, "DealDamage amount " .. tostring(n))
    deal(u, t, n, spell and "spell" or "direct", spell)
end
function M.DealHeal(u, t, spell, n) assert(type(spell) == "number" and type(n) == "number" and n >= 0, "DealHeal args"); heal(u, t, math.floor(n), spell) end
function M.GossipSendPOI() end
function M.GossipClearMenu() end
function M.SummonPlayer() end
function M.GetLootRecipient() return nil end
function M.GetLootRecipientGroup() return nil end
function M.GetAITarget() return nil end
function M.SetDefaultMovementType() end
function M.SetInCombatWith() end
function M.SetPvP() end
function M.IsPvPFlagged() return false end
function M.GetTeam(u) return u.faction == 1 and 0 or 1 end
function M.GetPlayerIP() return "127.0.0.1" end
function M.GetAccountId(u) return u.g end
function M.GetLevelPlayedTime() return 0 end
function M.GetTotalPlayedTime() return 0 end
function M.IsAFK() return false end
function M.GetComboPoints() return 0 end
function M.GetAuraCount() return 0 end
function M.ToPlayer(u) return u.t == 4 and u or nil end
function M.ToCreature(u) return u.t == 3 and u or nil end
function M.ToUnit(u) return u end
function M.SetSheath() end
function M.SetRooted() end
function M.SetConfused() end
function M.SetFeared() end
function M.SetPacified() end
function M.SetImmuneTo() end
function M.CanFly() return false end
function M.SetCanFly() end
function M.SetDisableGravity() end
function M.SetWaterWalk() end
function M.SetVisible() end
function M.IsVisible() return true end
function M.SetCreatorGUID() end
function M.SetOwnerGUID() end
function M.SetLevel(u, l) u.level = l end
function M.SetCorpseDelay() end
function M.SetRespawnDelay() end
function M.SetNPCFlags() end
function M.GetNPCFlags() return 0 end
function M.SetWalk() end
function M.IsInEvadeMode() return false end
function M.SetLootMode() end
-- ALE has these (LuaFunctions.cpp); without stubs F.spawn threw after spawning, leaving summons
-- the caps never counted.
function M.SetDisableReputationGain() end
function M.GetByteValue() return 0 end
function M.InBattleground() return false end
function M.InArena() return false end
function M.IsFFAPvP() return false end
function M.GetBattlegroundId() return 0 end
function M.GetAttackers(u)
    local o = {}
    for _, x in pairs(UNITS) do
        if x ~= u and rawget(x, "victim") == u and not rawget(x, "gone") and not x.dead then o[#o + 1] = x end
    end
    table.sort(o, function(a, b) return a.g < b.g end)
    return o
end
function M.SetDeathState() end
function M.SetUInt64Value() end

-- The ALE global API (per server) ----------------------------------------------------------------------
local REG = {} -- server key -> file -> "kind id" -> count
local function make_base(server)
    local B = {}
    local function reg(kind, id, fn, extra)
        assert(type(fn) == "function", kind .. " " .. tostring(id) .. " without a function")
        local file = caller_file()
        server[kind][id] = server[kind][id] or {}
        table.insert(server[kind][id], { fn = fn, file = file, extra = extra })
        server.regs[#server.regs + 1] = { kind = kind, id = id, file = file }
    end
    B.RegisterPlayerEvent = function(id, fn) reg("PEV", id, fn) end
    B.RegisterAllCreatureEvent = function(id, fn) reg("CEV", id, fn) end
    B.RegisterServerEvent = function(id, fn) reg("SEV", id, fn) end
    B.RegisterItemEvent = function(entry, ev, fn) reg("IEV", entry .. ":" .. ev, fn) end
    B.RegisterPacketEvent = function(op, ev, fn) reg("PKT", op .. ":" .. ev, fn) end
    B.RegisterItemGossipEvent = function(e, ev, fn) reg("GOS", e .. ":" .. ev, fn) end
    B.RegisterPlayerGossipEvent = function(e, ev, fn) reg("GOS", "p" .. e .. ":" .. ev, fn) end
    B.RegisterCreatureEvent = function(e, ev, fn) reg("CRE", e .. ":" .. ev, fn) end
    B.RegisterGameObjectEvent = function(e, ev, fn) reg("GOE", e .. ":" .. ev, fn) end
    B.RegisterCreatureGossipEvent = function(e, ev, fn) reg("GOS", "c" .. e .. ":" .. ev, fn) end
    B.CreateLuaEvent = function(fn, d, r) server.lua_events = server.lua_events + 1; return add_event(nil, fn, d, r or 1, (caller_file())) end
    B.RemoveEventById = function(id) EVENTS[id] = nil end
    B.WorldDBQuery = WorldDBQuery
    B.WorldDBExecute = function(sql) WorldDBQuery(sql) end
    B.CharDBQuery = CharDBQuery
    B.CharDBExecute = CharDBExecute
    B.AuthDBQuery = function() return nil end
    B.PrintInfo = function(s) server.log[#server.log + 1] = tostring(s) end
    B.PrintError = function(s) server.log[#server.log + 1] = "ERROR " .. tostring(s) end
    B.PrintDebug = function() end
    B.print = function(...) local t = {} for i = 1, select("#", ...) do t[i] = tostring(select(i, ...)) end server.log[#server.log + 1] = table.concat(t, " ") end
    B.GetCurrTime = function() return T end
    B.GetTimeDiff = function(t) return T - t end
    B.GetGameTime = function() return EPOCH + math.floor(T / 1000) end
    B.GetSpellInfo = GetSpellInfo
    B.GetPlayerByGUID = function(g) local u = UNITS[tonumber(tostring(g))]; if u and u.t == 4 and ONLINE[u.g] then return u end end
    B.GetPlayerByName = function() return nil end
    B.GetPlayersInWorld = function() local o = {} for _, u in pairs(ONLINE) do o[#o + 1] = u end table.sort(o, function(a, b) return a.g < b.g end) return o end
    B.GetMapById = function() return MAP end
    B.IsGameEventActive = function() return false end
    B.GetItemTemplate = function(e)
        local name
        if DB.item_template[e] then name = DB.item_template[e].name
        elseif e > 0 and e < 100000 then name = "Item" .. e end
        if not name then return nil end
        local q = e % 5
        return setmetatable({}, { __index = function(_, k)
            local f = ({ GetName = function() return name end, GetClass = function() return e < 400 and 7 or 15 end,
                GetSubClass = function() return 9 end, GetQuality = function() return q end, GetItemLevel = function() return e % 70 end,
                GetItemId = function() return e end, GetMaxStackSize = function() return 20 end, GetIcon = function() return "x" end,
                GetRequiredLevel = function() return 0 end, GetInventoryType = function() return 0 end })[k]
            if not f and type(k) == "string" and k:match("^%u") then error("STUB MISSING ItemTemplate:" .. k, 2) end
            return f
        end })
    end
    B.SendMail = function() end
    B.LookupEntry = function() return nil end
    B.GetConfigValue = function() return nil end
    B.GetLuaEngine = function() return "ALE" end
    B.GetCoreName = function() return "AzerothCore" end
    B.GetCoreExpansion = function() return 2 end
    B.GetStateMap = function() return nil end
    B.GetStateMapId = function() return -1 end
    -- Lua 5.2: the bit32 library (the harness was written for 5.3's operators).
    B.bit32 = {
        bxor = function(a, b) return bit32.bxor(math.floor(a), math.floor(b)) end,
        band = function(a, b, ...) local r = bit32.band(math.floor(a), math.floor(b)) for _, c in ipairs({ ... }) do r = bit32.band(r, math.floor(c)) end return r end,
        bor = function(a, b, ...) local r = bit32.bor(math.floor(a), math.floor(b)) for _, c in ipairs({ ... }) do r = bit32.bor(r, math.floor(c)) end return r end,
        lshift = function(a, n) return bit32.lshift(math.floor(a), n) end,
        rshift = function(a, n) return bit32.rshift(math.floor(a), n) end,
        bnot = function(a) return bit32.bnot(math.floor(a)) end,
        btest = function(a, b) return bit32.band(math.floor(a), math.floor(b)) ~= 0 end,
    }
    B.os = fake_os
    -- pcall that also records what it caught (scripts catch and log their own failures).
    B.pcall = function(f, ...)
        local tb
        local r = table.pack(xpcall(f, function(e) tb = debug.traceback(e, 2); return e end, ...))
        if not r[1] then
            local file = caller_file()
            record_error("caught by pcall in " .. file, tb or r[2])
        end
        return table.unpack(r, 1, r.n)
    end
    return B
end

local function new_server(label)
    local server = { label = label, PEV = {}, CEV = {}, SEV = {}, IEV = {}, PKT = {}, GOS = {}, CRE = {}, GOE = {},
        regs = {}, log = {}, lua_events = 0, globals = {}, global_by_file = {}, undefined_reads = {}, locals = {}, loaded = {} }
    server.base = make_base(server)
    local env = {}
    setmetatable(env, {
        __index = function(_, k)
            local v = server.base[k]
            if v ~= nil then return v end
            v = _G[k]
            if v ~= nil and k ~= "S" then return v end
            local f, l = caller_file()
            server.undefined_reads[k .. " (" .. f .. ")"] = true
            return nil
        end,
        __newindex = function(t, k, v)
            local f = caller_file()
            local prev = server.globals[k]
            if prev and prev ~= f then
                note("GLOBAL", string.format("%s set by %s, then overwritten by %s", k, prev, f))
            end
            if server.base[k] ~= nil or (_G[k] ~= nil and type(_G[k]) ~= "nil") then
                note("GLOBAL", string.format("%s (%s) shadows an ALE/stdlib global", k, f))
            end
            server.globals[k] = server.globals[k] or f
            server.global_by_file[f] = server.global_by_file[f] or {}
            server.global_by_file[f][k] = true
            rawset(t, k, v)
        end,
    })
    server.env = env
    return server
end

-- Runs one script file in the server's environment, counting its main chunk's live locals at return.
local function load_file(server, name)
    local chunk, err = loadfile(DIR .. name, "t", server.env)
    if not chunk then record_error("syntax " .. name, err); return false end
    local count = 0
    debug.sethook(function(ev)
        local i = debug.getinfo(2, "f")
        if i and i.func == chunk then
            local n = 0
            local i = 1
            while true do
                local nm = debug.getlocal(2, i)
                if not nm then break end
                if nm:sub(1, 1) ~= "(" then n = n + 1 end
                i = i + 1
            end
            count = math.max(count, n)
        end
    end, "r")
    local ok, e = xpcall(chunk, debug.traceback)
    debug.sethook()
    server.locals[name] = count
    if not ok then record_error("load " .. name, e) end
    server.loaded[name] = ok
    return ok
end

local function tick(n, step)
    step = step or 1000
    for _ = 1, n or 1 do
        T = T + step
        for _, g in ipairs(PENDING_GONE) do
            if not rawget(g, "gone") then
                rawset(g, "gone", true)
            end
        end
        PENDING_GONE = {}
        -- Aura expiry (the real duration once a script set one).
        for _, u in pairs(UNITS) do
            if not rawget(u, "gone") then
                for id, a in pairs(u.auras) do
                    if a.max and a.max > 0 then
                        a.dur = a.dur - step
                        if a.dur <= 0 then remove_aura(u, id, 5) end
                    end
                end
            end
        end
        local ids = {}
        for id, ev in pairs(EVENTS) do if ev.server == S then ids[#ids + 1] = id end end
        table.sort(ids)
        for _, id in ipairs(ids) do
            local ev = EVENTS[id]
            local guard = 0
            while ev and EVENTS[id] == ev and ev.due <= T and guard < 50 do
                guard = guard + 1
                if ev.owner and rawget(ev.owner, "gone") then EVENTS[id] = nil break end
                if ev.owner and ev.owner.t == 4 and not ONLINE[ev.owner.g] then EVENTS[id] = nil break end
                ev.reps = ev.reps - 1
                local calls = ev.reps == math.huge and 0 or ev.reps
                if ev.owner then
                    safe("timer (" .. ev.file .. ")", ev.fn, id, ev.d, calls, ev.owner)
                else
                    safe("lua event (" .. ev.file .. ")", ev.fn, id, ev.d, calls)
                end
                if EVENTS[id] == ev then
                    ev.due = ev.due + ev.d
                    if ev.reps <= 0 then EVENTS[id] = nil end
                end
            end
        end
    end
end

-- Aura-without-duration audit: alchemy shape auras whose max duration was never set.
local NODUR = {}
local function audit_auras(tag)
    for _, u in pairs(UNITS) do
        for id, a in pairs(u.auras) do
            if is_shape(id) and a.max == -1 and not a.flagged and T - a.born >= 1000 then
                a.flagged = true
                local key = id .. " from " .. a.origin
                NODUR[key] = NODUR[key] or { n = 0, still = 0, id = id }
                NODUR[key].n = NODUR[key].n + 1
            end
        end
    end
end
local function audit_leaks()
    for _, u in pairs(UNITS) do
        for id, a in pairs(u.auras) do
            if is_shape(id) and a.max == -1 then
                local key = id .. " from " .. a.origin
                NODUR[key] = NODUR[key] or { n = 0, still = 0, id = id }
                NODUR[key].still = NODUR[key].still + 1
            end
        end
    end
end

---------------------------------------------------------------------------------------------------------
-- LOAD 1
---------------------------------------------------------------------------------------------------------
-- Station, reagents' templates.
local station = { g = 1, entry = 4, x = 0, y = 0, z = 0 }
station = setmetatable(station, { __index = function(_, k) return ({ GetEntry = function(s) return s.entry end,
    GetGUID = function(s) return s.g end, GetX = function(s) return s.x end, GetY = function(s) return s.y end,
    GetZ = function(s) return s.z end })[k] end })
GOS[1] = station

local mem0 = collectgarbage("count")
S = new_server("load1")
local SHAPES_SEEN = {} -- key -> { id, file, s }
local SHAPE_IDS = {}
local DEFINES = {} -- id -> file
local DEFINE_DUP = {}
local BUILTIN_SHAPES
for _, name in ipairs(FILES) do
    local before = {}
    load_file(S, name)
    if name == "rustwrath_alchemy_effects.lua" and S.env.RUSTWRATH_ALCHEMY_EFFECTS then
        -- Instrument the extension API (records only; behaviour unchanged).
        local E = S.env.RUSTWRATH_ALCHEMY_EFFECTS
        BUILTIN_SHAPES = {}
        for k, id in pairs(E.SHAPE_ID) do BUILTIN_SHAPES[k] = id; SHAPE_IDS[id] = "builtin:" .. k end
        local define, shape = E.define, E.shape
        E.define = function(id, apply, ward)
            local f = caller_file()
            if DEFINES[id] then DEFINE_DUP[#DEFINE_DUP + 1] = id .. " by " .. DEFINES[id] .. " and " .. f end
            DEFINES[id] = f
            if type(apply) ~= "function" then note("DEFINE", id .. " defined without an apply function (" .. f .. ")") end
            return define(id, apply, ward)
        end
        E.shape = function(s)
            local f = caller_file()
            if type(s) ~= "table" or not s.key or not s.id then note("SHAPE", "malformed shape from " .. f)
            else
                if SHAPES_SEEN[s.key] and SHAPES_SEEN[s.key].id ~= s.id then
                    note("SHAPE", string.format("key %s: id %d (%s) and id %d (%s): the second is silently dropped",
                        s.key, SHAPES_SEEN[s.key].id, SHAPES_SEEN[s.key].file, s.id, f))
                elseif BUILTIN_SHAPES[s.key] then
                    note("SHAPE", "key " .. s.key .. " (" .. f .. ") collides with a built-in shape: dropped")
                end
                if SHAPE_IDS[s.id] and SHAPE_IDS[s.id] ~= (f .. ":" .. s.key) then
                    note("SHAPE", string.format("id %d used by %s and %s:%s", s.id, SHAPE_IDS[s.id], f, s.key))
                end
                SHAPE_IDS[s.id] = SHAPE_IDS[s.id] or (f .. ":" .. s.key)
                if s.id < 858200 or s.id > 859999 then note("SHAPE", "id out of range " .. s.id .. " " .. s.key .. " " .. f) end
                for col in pairs(s.set or {}) do
                    if not SPELL_COLSET[col] then note("SHAPE", "unknown spell_dbc column " .. col .. " in " .. s.key .. " (" .. f .. "): silently ignored") end
                end
                if s.from and not ({ [851500] = 1, [854500] = 1, [856000] = 1, [856500] = 1, [857000] = 1 })[s.from] then
                    note("SHAPE", "unknown clone " .. tostring(s.from) .. " for " .. s.key)
                end
                if not s.display and not (s.from == 856500 or s.from == 857000) then note("SHAPE-INFO", "aura shape without display: " .. s.key .. " (" .. f .. ")") end
                SHAPES_SEEN[s.key] = SHAPES_SEEN[s.key] or { id = s.id, file = f, s = s }
            end
            return shape(s)
        end
    end
end
local DATA = S.env.RUSTWRATH_ALCHEMY_DATA
local E = S.env.RUSTWRATH_ALCHEMY_EFFECTS
local A = S.env.RustWrathAlchemy
print("== load 1: files")
for _, f in ipairs(FILES) do
    print(string.format("  %-36s %s  top-level locals at return: %d", f, S.loaded[f] and "ok  " or "FAIL", S.locals[f] or -1))
end

-- Players and creatures in world before the setup event (the setup sends throws to them).
local P = new_unit(4, 0, 0, 1, { name = "Brewer" }) -- the brewer, at the station
local P2 = new_unit(4, 3, 0, 1, { name = "Friend" })
local FOE = new_unit(4, 30, 30, 2, { name = "Foe" })
ONLINE[P.g], ONLINE[P2.g], ONLINE[FOE.g] = P, P2, FOE
local MOB = new_unit(3, 10, 0, 14, { name = "Mob", entry = 300 })
local MOB2 = new_unit(3, 12, 1, 14, { name = "Mob2", entry = 301 })
local VENDOR = new_unit(3, -3, 0, 1, { name = "Vendor", entry = 302 })
rawset(P, "victim", MOB); rawset(MOB, "victim", P)
P.incombat, MOB.incombat = true, true
for _, u in ipairs({ P, P2, FOE }) do fire("PEV", 3, "login", u) end

-- Setup events run.
tick(2)
do -- addon whispers one login costs (every file's login work), and one HELLO
    local a0 = P2.addon or 0
    fire("PEV", 4, "logout", P2)
    fire("PEV", 3, "login", P2)
    tick(3)
    local a1 = P2.addon or 0
    fire_bool("SEV", 30, "addon message", true, P2, 7, "RWALCH", "HELLO", P2)
    print(string.format("== addon whispers to one player: login %d, HELLO %d", a1 - a0, (P2.addon or 0) - a1))
end
print("== setup event log (filtered)")
for _, l in ipairs(S.log) do
    if l:find("fail") or l:find("skip") or l:find("refused") or l:find("taken") or l:find("unavailable")
        or l:find("missing") or l:find("not loaded") or l:find("ready") or l:find("data v") or l:find("wave")
        or l:find("ERROR") or l:find("shapes") then
        print("  " .. l)
    end
end

local mem1 = collectgarbage("count")
collectgarbage("collect")
local mem1c = collectgarbage("count")
local mem_db
do -- the harness's own copy of the spell rows (not on the server)
    -- Estimate: a second copy of the rows (strings are shared, so tables only), plus the item rows.
    local copy = {}
    for id, r in pairs(DB.spell) do local c = {} for k, v in pairs(r) do c[k] = v end copy[id] = c end
    collectgarbage("collect")
    mem_db = collectgarbage("count") - mem1c
    copy = nil
    collectgarbage("collect")
end

---------------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------------
-- The loop: ingredient -> volatility -> discovery -> notebook -> brew
---------------------------------------------------------------------------------------------------------
-- One ingredient set end to end through the window protocol, the same lines the client sends.
-- Nothing here is seen in the game yet; it drives the mock server state the scripts already use.
local LOOP_FAILS = 0
local REMOVED = {} -- the bag removals the brews ask for: { entry, n }
do
    local base_remove = M.RemoveItem
    M.RemoveItem = function(u, e, n)
        REMOVED[#REMOVED + 1] = { e, n }
        return base_remove(u, e, n)
    end
end
local function removed_of(entry)
    local n = 0
    for _, r in ipairs(REMOVED) do if r[1] == entry then n = n + r[2] end end
    return n
end
local function check(name, ok, detail)
    print((ok and "  PASS " or "  FAIL ") .. name .. (detail ~= nil and (" (" .. tostring(detail) .. ")") or ""))
    if not ok then LOOP_FAILS = LOOP_FAILS + 1 end
end

local function send_line(player, line)
    fire_bool("SEV", 30, "addon message", true, player, 7, "RWALCH", line, player)
    tick(1, 50)
end

local function taken(player)
    local out = rawget(player, "addon_text") or {}
    rawset(player, "addon_text", {})
    return out
end

local function find(lines, prefix)
    for _, text in ipairs(lines) do
        if text:find(prefix, 1, true) == 1 then return text end
    end
end

local function count(lines, prefix)
    local n = 0
    for _, text in ipairs(lines) do
        if text:find(prefix, 1, true) == 1 then n = n + 1 end
    end
    return n
end

local function brews()
    local out = {}
    for entry, item in pairs(A.items) do
        if item.kind == "brew" then out[entry] = item end
    end
    return out
end

local function reset_units()
    for _, u in ipairs({ P, MOB }) do
        u.dead = false
        u.hp = u.max
        for id in pairs(u.auras) do remove_aura(u, id, 1) end
    end
end

local function shapes_on(u)
    local n = 0
    for id in pairs(u.auras) do if is_shape(id) then n = n + 1 end end
    return n
end

local function loop_test()
    local REAGENT = 2447 -- Peacebloom: a herb
    P.items[REAGENT] = (P.items[REAGENT] or 0) + 20
    P.items[3371] = (P.items[3371] or 0) + 20 -- the potion vessel

    -- 1. Open the window: STATE, the known entries.
    send_line(P, "OPEN")
    local lines = taken(P)
    check("OPEN answers STATE", find(lines, "STATE\t") ~= nil)
    check("OPEN answers KNOWN_END", find(lines, "KNOWN_END") ~= nil)

    -- 2. Preview the pot: its effects and its volatility.
    send_line(P, "PREVIEW\tpotion\t1\tR\t" .. REAGENT .. "\t5")
    lines = taken(P)
    local end1 = find(lines, "PREVIEW_END\t")
    check("PREVIEW answers PREVIEW_END", end1 ~= nil)
    local vol = tonumber((end1 or ""):match("^PREVIEW_END\t(%d+)"))
    check("PREVIEW names a volatility", vol ~= nil, end1)
    check("PREVIEW lists effects", count(lines, "PREVIEW_LINE\t") >= 1)
    send_line(P, "PREVIEW\tpotion\t1\tR\t" .. REAGENT .. "\t5")
    check("PREVIEW repeats for the same pot", find(taken(P), "PREVIEW_END\t") == end1)

    -- 3. Brew the same pot: a result, a brew item, the new state.
    local before = brews()
    send_line(P, "BREW\tpotion\t1\tR\t" .. REAGENT .. "\t5")
    lines = taken(P)
    local result = find(lines, "RESULT\t")
    check("BREW answers RESULT", result ~= nil)
    check("BREW succeeds", result ~= nil and result:find("^RESULT\t1") ~= nil, result)
    local brew_entry
    for entry in pairs(brews()) do
        if not before[entry] then brew_entry = entry end
    end
    check("BREW makes a brew item", brew_entry ~= nil)
    check("BREW sends the new state", find(lines, "STATE\t") ~= nil)

    -- 4. Discovery and the notebook.
    send_line(P, "BOOK")
    lines = taken(P)
    check("BOOK answers BOOK_END", find(lines, "BOOK_END\t") ~= nil)
    check("BOOK lists a discovered effect", count(lines, "EFFECT\t") >= 1)
    check("the character DB keeps the discovery", #CHAR_SQL > 0)
    send_line(P, "NOTE\t" .. REAGENT .. "\tsmells of the loop")
    send_line(P, "BOOK")
    check("NOTE is saved and read back",
        find(taken(P), "NOTE\t" .. REAGENT .. "\tsmells of the loop") ~= nil)

    -- 5. Distil the ingredient: an essence with its amount, and an extract.
    send_line(P, "DISTIL\t" .. REAGENT)
    lines = taken(P)
    check("DISTIL answers RESULT", find(lines, "RESULT\t") ~= nil)
    local known = find(lines, "KNOWN\t" .. REAGENT .. "\t")
    check("DISTIL reveals an essence with its amount", known ~= nil and known:find(":%d") ~= nil, known)

    -- 6. Volatility: the Wild catalyst makes the same pot volatile, and the brew says so.
    local WILD = 17031
    P.items[WILD] = (P.items[WILD] or 0) + 5
    send_line(P, "PREVIEW\tpotion\t1\tR\t" .. REAGENT .. "\t5\tC\t" .. WILD)
    local wild_end = find(taken(P), "PREVIEW_END\t")
    local wild_vol = tonumber((wild_end or ""):match("^PREVIEW_END\t(%d+)"))
    check("the Wild catalyst raises the volatility", wild_vol ~= nil and wild_vol >= 10, wild_end)
    check("a volatile preview says so", wild_end ~= nil and wild_end:find("Volatile") ~= nil, wild_end)
    send_line(P, "BREW\tpotion\t1\tR\t" .. REAGENT .. "\t5\tC\t" .. WILD)
    local wild_results = {}
    for _, text in ipairs(taken(P)) do
        if text:find("RESULT\t", 1, true) == 1 then wild_results[#wild_results + 1] = text end
    end
    local wild_all = table.concat(wild_results, "\n")
    check("a volatile brew succeeds", wild_results[1] ~= nil and wild_results[1]:find("^RESULT\t1") ~= nil, wild_results[1])
    check("the brew reports its misfire", wild_all:find("volatile") ~= nil, wild_all)

    -- 7. Use the brew: its effect lands on the player or the creature.
    if brew_entry then
        reset_units()
        rawset(P, "victim", MOB)
        local item = { GetEntry = function() return brew_entry end, GetGUID = function() return 1 end,
            GetCount = function() return 1 end }
        local handlers = S.IEV[brew_entry .. ":2"]
        check("the brew has a use handler", handlers ~= nil)
        if handlers then
            for i = #handlers, 1, -1 do safe("item use", handlers[i].fn, 2, P, item, MOB) end
            tick(2, 500)
            check("the brew applies an effect", shapes_on(P) + shapes_on(MOB) >= 1,
                shapes_on(P) .. " on the player, " .. shapes_on(MOB) .. " on the creature")
        end
    end
end

loop_test()

---------------------------------------------------------------------------------------------------------
-- Alchemy and the Junk Bag together
---------------------------------------------------------------------------------------------------------
-- Reagents split across the bags and the Junk Bag, a stack used exactly, and the bag disabled.
local function junk_test()
    local REAGENT = 2447
    local J = S.env.RustWrathJunkBag
    check("the Junk Bag script is loaded", type(J) == "table" and type(J.count) == "function")

    -- Write the bag's character-DB rows and reload it (logout/login forgets the cache).
    local function seed(rows)
        JUNK[P:GetGUIDLow()] = rows
        fire("PEV", 4, "logout", P)
        fire("PEV", 3, "login", P)
        tick(2)
    end

    -- Split across the bags and the Junk Bag: 3 in the bags, 5 in two Junk slots.
    P.items[REAGENT] = 3
    P.items[3371] = 10
    seed({ [1] = { entry = REAGENT, count = 4 }, [2] = { entry = REAGENT, count = 1 } })
    check("the Junk Bag holds the split stack", J.count(P, REAGENT) == 5)
    REMOVED = {}
    send_line(P, "BREW\tpotion\t1\tR\t" .. REAGENT .. "\t5")
    check("a brew counts both", find(taken(P), "RESULT\t1") ~= nil)
    check("it takes the Junk Bag first", J.count(P, REAGENT) == 0 and P.items[REAGENT] == 3,
        "junk " .. J.count(P, REAGENT) .. ", bags " .. tostring(P.items[REAGENT]))
    check("the bags are not touched while the Junk Bag covers it", removed_of(REAGENT) == 0, removed_of(REAGENT))

    -- A stack used exactly: all 5 units come from the Junk Bag.
    P.items[REAGENT] = 0
    seed({ [3] = { entry = REAGENT, count = 5 } })
    REMOVED = {}
    send_line(P, "BREW\tpotion\t1\tR\t" .. REAGENT .. "\t5")
    check("an exact stack brews", find(taken(P), "RESULT\t1") ~= nil)
    check("the exact stack is used up", J.count(P, REAGENT) == 0)
    check("no bag removal for an exact stack", removed_of(REAGENT) == 0, removed_of(REAGENT))

    -- The bag disabled: the ordinary bags alone, and the Junk Bag stays as it is.
    local saved = S.env.RustWrathJunkBag
    S.env.RustWrathJunkBag = nil
    P.items[REAGENT] = 5
    seed({ [4] = { entry = REAGENT, count = 2 } })
    REMOVED = {}
    send_line(P, "BREW\tpotion\t1\tR\t" .. REAGENT .. "\t5")
    check("a brew works with the Junk Bag off", find(taken(P), "RESULT\t1") ~= nil)
    check("the bags are used", P.items[REAGENT] == 0 and removed_of(REAGENT) == 5,
        "bags " .. tostring(P.items[REAGENT]) .. ", removed " .. removed_of(REAGENT))
    check("the Junk Bag is untouched", J.count(P, REAGENT) == 2)
    S.env.RustWrathJunkBag = saved
end
junk_test()
print(LOOP_FAILS == 0 and "alchemy loop: all ok" or ("alchemy loop: " .. LOOP_FAILS .. " failed"))
assert(LOOP_FAILS == 0)
