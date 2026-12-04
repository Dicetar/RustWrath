-- Mock harness for rustwrath_alchemy.lua (Lua 5.3; ALE is 5.2).
local DIR = "D:/Projects/wow/worktrees/h01-finish/integrations/ale/"
bit32 = { bxor = function(a, b) return math.tointeger(a) ~ math.tointeger(b) end }
io.stdout:setvbuf("no")
function PrintInfo(t) print("LOG " .. t) end
local function Q(rows)
    local i = 1
    return {
        GetString = function(self, c) return tostring(rows[i][c + 1]) end,
        GetUInt32 = function(self, c) return tonumber(rows[i][c + 1]) end,
        GetInt32 = function(self, c) return tonumber(rows[i][c + 1]) end,
        IsNull = function(self, c) return rows[i][c + 1] == nil end,
        NextRow = function(self) i = i + 1; return rows[i] ~= nil end,
    }
end
SQL = {}
function WorldDBQuery(sql)
    table.insert(SQL, "W " .. sql)
    if sql:find("`name` = 'seed'") then return Q({ { "0123456789abcdef" } }) end
    if sql:find("gameobject_template") then return Q({ { 1 } }) end
    if sql:find("^INSERT INTO `item_template`") or sql:find("rw_alch2_item`") and sql:find("^INSERT") then
        print("  SQL " .. sql:sub(1, 160))
    end
    return nil
end
function CharDBQuery(sql) table.insert(SQL, "C " .. sql) return nil end
function CharDBExecute(sql) print("  CHAR " .. sql) end
HANDLERS = {}
function RegisterServerEvent(ev, fn) HANDLERS["s" .. ev] = fn end
function RegisterPlayerEvent(ev, fn) HANDLERS["p" .. ev] = fn end
function RegisterItemEvent(entry, ev, fn) ITEMFN = fn end
EVENTS = {}
function CreateLuaEvent(fn, ms) table.insert(EVENTS, fn) end
function GetPlayersInWorld() return {} end
TEMPLATES = {
    [2447] = { "Peacebloom", 7, 9, 1, 5 }, [765] = { "Silverleaf", 7, 9, 1, 5 }, [2449] = { "Earthroot", 7, 9, 1, 10 },
    [785] = { "Mageroyal", 7, 9, 1, 10 }, [2450] = { "Briarthorn", 7, 9, 1, 12 }, [2452] = { "Swiftthistle", 7, 9, 1, 15 },
    [7068] = { "Elemental Fire", 7, 10, 1, 45 }, [13468] = { "Black Lotus", 7, 9, 2, 60 },
    [4306] = { "Silk Cloth", 7, 5, 1, 30 }, [8846] = { "Gromsblood", 7, 9, 1, 50 },
    [3669] = { "Gelatinous Goo", 15, 0, 0, 1 }, [17033] = { "Symbol of Divinity", 15, 1, 1, 1 },
    [3371] = { "Empty Vial", 7, 11, 1, 1 }, [1468] = { "Murloc Fin", 7, 8, 1, 5 },
    [9999] = { "Strange Ghostly Mushroom Cap", 7, 9, 1, 20 },
}
for e = 1, 400 do
    if not TEMPLATES[e] then TEMPLATES[e] = { "Thing " .. e, 15, 0, e % 4, e % 60 } end
end
function GetItemTemplate(entry)
    local t = TEMPLATES[entry]
    if not t then return nil end
    return { GetClass = function() return t[2] end, GetSubClass = function() return t[3] end,
        GetQuality = function() return t[4] end, GetName = function() return t[1] end,
        GetItemLevel = function() return t[5] end }
end
OUT = {}
local function player(skill)
    return {
        GetGUIDLow = function() return 7 end, GetGUID = function() return 7 end,
        HasSkill = function() return true end, GetSkillValue = function(_, s) return s == 171 and skill or 100 end,
        GetMaxSkillValue = function() return 450 end, AdvanceSkill = function() end,
        GetItemCount = function() return 100 end, GetGMRank = function() return 0 end,
        GetGameObjectsInRange = function() return {} end, GetName = function() return "Tester" end,
        SendAddonMessage = function(_, prefix, line) print("  >> " .. line) end,
        SendBroadcastMessage = function(_, t) print("  chat " .. t) end,
    }
end
dofile(DIR .. "rustwrath_alchemy_data.lua")
dofile(DIR .. "rustwrath_alchemy.lua")
local A = RustWrathAlchemy
local C = A.catalog()
print("recipes:")
local keys = {}
for _, r in ipairs(C.recipes) do
    local parts = {}
    for _, e in ipairs(r.essences) do table.insert(parts, e .. "x" .. r.ratio[e]) end
    print(string.format("  %-10s size %d  %s", r.id, r.size, table.concat(parts, " ")))
    local s = {}
    for _, e in ipairs(r.essences) do table.insert(s, e) end
    table.sort(s)
    local k = table.concat(s, "+")
    assert(not keys[k], "duplicate recipe set " .. k)
    keys[k] = true
end
print("profiles:")
for _, e in ipairs({ 2447, 765, 2449, 785, 2450, 2452, 7068, 13468, 4306, 8846, 1468, 9999 }) do
    local p = A.profile(e)
    local parts = {}
    for _, x in ipairs(p.list) do table.insert(parts, x.id .. " " .. x.amount) end
    print(string.format("  %-30s %-8s %s%s", p.name, p.category, table.concat(parts, ", "),
        p.hidden and (" HIDDEN " .. p.hidden.modifier .. "/" .. p.hidden.rarity) or ""))
end
assert(A.profile(3669) == nil, "catalyst is not a reagent")
assert(A.profile(3371) == nil, "vessel is not a reagent")
local hidden = 0
for e = 1, 400 do
    local p = A.profile(e)
    if p and p.hidden then hidden = hidden + 1 end
    if p then
        for _, x in ipairs(p.list) do assert(x.amount >= -5 and x.amount <= 10 and x.amount ~= 0, "amount range " .. e) end
    end
end
print("hidden among 400 fake kinds: " .. hidden)
-- Pots through the addon handler (preview) and form_pot.
local on_addon = HANDLERS.s30
local function req(skill, line)
    print("REQ (skill " .. skill .. "): " .. line:gsub("\t", " "))
    local p = player(skill)
    on_addon(nil, p, 7, "RWALCH", line, p)
end
req(50, "HELLO")
req(50, "PREVIEW\tpotion\t2\tR\t2447\t5\t765\t5\t2449\t5")
req(50, "PREVIEW\t3371\t2\tR\t2447\t5\tR\t785\t5\t2450\t5\t2452\t5\t7068\t5\t13468\t5\tC\t17033\t3669")
req(320, "PREVIEW\tpotion\t5\tR\t2447\t5\t785\t5\t2450\t5\t2452\t5\t7068\t5\t13468\t5\tC\t17033\t17033\t814000")
req(320, "PREVIEW\tflask\t6\tR\t2447\t5")
req(50, "PREVIEW\tpotion\t1\tR\t3669\t5")
req(50, "PREVIEW\tpotion\t1\tR\t2447\t6")
req(50, "PREVIEW\tpotion\t1\tR\t2447\t1")
-- Brute: random pots, check invariants.
math.randomseed(3)
local pool = { 2447, 765, 2449, 785, 2450, 2452, 7068, 13468, 4306, 8846, 1468, 9999 }
for e = 100, 160 do table.insert(pool, e) end
local vols, sludge, stable = {}, 0, 0
local by = { [50] = { n = 0, v = 0, s = 0 }, [200] = { n = 0, v = 0, s = 0 }, [350] = { n = 0, v = 0, s = 0 } }
for n = 1, 3000 do
    local pot = { form = "potion", vessels = 1, reagents = {}, catalysts = {} }
    local used = {}
    for i = 1, math.random(1, 6) do
        local e = pool[math.random(1, #pool)]
        if not used[e] then used[e] = true; table.insert(pot.reagents, { entry = e, units = math.random(1, 5) }) end
    end
    local skill = ({ 50, 200, 350 })[math.random(1, 3)]
    local p = player(skill)
    assert(A.check_pot(p, pot))
    local r = A.form_pot(pot, skill)
    local cap = skill >= 300 and 5 or (skill >= 150 and 4 or 3)
    assert(#r.active <= cap + r.parts.overload, "active over cap")
    for _, f in ipairs(r.active) do assert(f.tier >= 1 and f.tier <= cap, "tier") end
    if r.vol >= 25 then sludge = sludge + 1 elseif r.vol < 10 then stable = stable + 1 end
    local b = by[skill]
    b.n = b.n + 1
    if r.vol >= 25 then b.s = b.s + 1 elseif r.vol >= 10 then b.v = b.v + 1 end
    table.insert(vols, r.vol)
end
table.sort(vols)
print(string.format("3000 random pots: stable %d, 25+ %d, median vol %.1f, p90 %.1f", stable, sludge,
    vols[1500], vols[2700]))
for _, s in ipairs({ 50, 200, 350 }) do
    print(string.format("  skill %d: volatile %.0f%%, 25+ %.0f%%", s, 100 * by[s].v / by[s].n, 100 * by[s].s / by[s].n))
end
-- Brewing, distilling and using, through the handlers and the deferred events.
STATION_ENTRY = 1
local P = player(350)
P.GetGameObjectsInRange = function() return { { GetEntry = function() return 1 end } } end
P.RemoveItem = function(_, e, n) print("  remove " .. e .. " x" .. n) end
P.AddItem = function(_, e, n) print("  add " .. e .. " x" .. n) end
P.GetGMRank = function() return 1 end
function GetPlayerByGUID() return P end
function rw_native_apply(t, e) print("  rw_native_apply " .. t .. " " .. e) return true end
function SendMail() end
RUSTWRATH_ALCHEMY_EFFECTS = {
    throw_spell = function(b) return (b == "flask" or b == "smoke" or b == "trap") and 858100 or nil end,
    throw_base = function(s) return s == 858100 and "flask" or nil end,
    send_displays = function() end,
    ensure_shapes = function() end, send_throws = function() end,
    flask = function(_, brew) print("  E.flask") return {} end,
    smoke = function(_, brew) print("  E.smoke") return {} end,
    apply = function(u, brew)
        local parts = {}
        for _, e in ipairs(brew.effects) do table.insert(parts, e.kind .. ":" .. e.id .. ":" .. tostring(e.strength)) end
        print("  E.apply " .. brew.base .. " " .. table.concat(parts, " "))
        return {}
    end,
}
local function run_events()
    local list = EVENTS
    EVENTS = {}
    for _, fn in ipairs(list) do fn() end
end
-- The STATION table was filled at load from the gameobject query: fake it through the profile.
local function preq(line)
    print("REQ: " .. line:gsub("\t", " "))
    on_addon(nil, P, 7, "RWALCH", line, P)
    run_events()
end
preq("BREW\tpotion\t3\tR\t2447\t5\t785\t5\t2450\t5\tC\t17033\t814000")
preq("DISTIL\t2447")
preq("DISTIL\t2447")
preq("BOOK")
preq("OPEN")
-- Use the brew item made above.
local brew_entry
for e, it in pairs(A.items) do if it.kind == "brew" then brew_entry = e end end
print("use brew " .. tostring(brew_entry))
P.GetX = function() return 0 end
P.GetY = function() return 0 end
P.GetZ = function() return 0 end
for i = 1, 3 do
    ITEMFN(nil, P, { GetEntry = function() return brew_entry end })
end
for e, it in pairs(A.items) do print("item", e, it.kind, it.name) end
-- Hidden property: distil until it shows.
local hid
for e = 1, 400 do local p = A.profile(e); if p and p.hidden then hid = e break end end
print("hidden reagent " .. tostring(hid))
for i = 1, 40 do
    preq("DISTIL\t" .. hid)
    local found = false
    for e, it in pairs(A.items) do if it.kind == "catx" then found = e end end
    if found then
        print("catx made " .. found)
        preq("PREVIEW\tpotion\t1\tR\t" .. hid .. "\t5\tC\t" .. found .. "\t" .. found)
        break
    end
end
print("DONE")
req(50, "PRIMER\t1")
req(50, "PRIMER\t3")
req(50, "PRIMER\t6")
req(50, "PRIMER\t8")
req(50, "PRIMER\t9")
req(50, "BOOK")
print("OK")
