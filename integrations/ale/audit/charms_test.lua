-- Mock-world test for rustwrath_charms.lua: live rows, enchant layout, rolls, the pouch sum, the
-- auras, specials, wanderer drops, the claim queue and the command. Run:
--   python run_lua_test.py charms_test.lua ../rustwrath_charms.lua
local LOG, EVENTS, TIMERS, WQ, APPLIED, SPELLS = {}, {}, {}, {}, {}, nil
function PrintInfo(s) LOG[#LOG + 1] = s end
function RegisterPlayerEvent(ev, fn) EVENTS[ev] = fn end
function CreateLuaEvent(fn, ms, times) TIMERS[#TIMERS + 1] = { fn = fn, ms = ms, times = times } end
local LIVE_ITEMS = {}
function GetItemTemplate(entry) return LIVE_ITEMS[entry] end
function rw_native_apply(t, id)
    APPLIED[#APPLIED + 1] = t .. " " .. id
    if t == "item_template" then LIVE_ITEMS[id] = true end
    return true
end
function rw_native_apply_range(t, a, b) APPLIED[#APPLIED + 1] = t .. " " .. a .. "-" .. b; return true end
RW_ENCHANT_ROWS = { ensure_spells = function(list, first, last) SPELLS = { list = list, first = first, last = last }; return #list end }

local function result(rows)
    if not rows or #rows == 0 then return nil end
    local i = 1
    return {
        GetUInt32 = function(_, c) return rows[i][c + 1] end,
        GetString = function(_, c) return tostring(rows[i][c + 1]) end,
        NextRow = function() i = i + 1; return i <= #rows end,
    }
end
function WorldDBQuery(sql)
    WQ[#WQ + 1] = sql
    if sql:find("SELECT `displayid`") then return result({ { 4242 } }) end
    if sql:find("SELECT `mingold`") then return result({ { 100, 300 } }) end
    if sql:find("SELECT COUNT%(%*%)") then return result({ { 0 } }) end
    return nil
end

local fails = 0
local function check(cond, what)
    if not cond then fails = fails + 1; print("FAIL: " .. what) end
end

-- Items and a player ---------------------------------------------------------------------------
local next_guid = 100
local function new_item(entry, size)
    next_guid = next_guid + 1
    local fields = {}
    local it = { entry = entry, guid = next_guid, size = size }
    it.GetEntry = function() return entry end
    it.GetGUIDLow = function() return it.guid end
    it.GetBagSize = function() return size or 0 end
    it.GetName = function() return "item" .. entry end
    it.GetUInt32Value = function(_, f) return fields[f] or 0 end
    it.SetUInt32Value = function(_, f, v) fields[f] = v end
    return it
end

local POS, AURAS, MSG = {}, {}, {}
local MONEY, FULL, GM = 0, false, true
local BANK = {}
local POUCH_ENTRIES = { [861040] = 6, [861041] = 9, [861042] = 12 }
local player = {
    GetGUIDLow = function() return 7 end, GetGUID = function() return "P7" end,
    GetName = function() return "Firna" end, GetLevel = function() return 80 end,
    IsGM = function() return GM end,
    GetItemByPos = function(_, bag, slot) return POS[bag .. ":" .. slot] end,
    SendBroadcastMessage = function(_, t) MSG[#MSG + 1] = t end,
    ModifyMoney = function(_, n) MONEY = MONEY + n end,
    GetItemCount = function(_, entry, bank)
        local n = 0
        for _, it in pairs(POS) do if it.entry == entry then n = n + 1 end end
        if bank then n = n + (BANK[entry] or 0) end
        return n
    end,
    GetAura = function(_, id) return AURAS[id] end,
    RemoveAura = function(_, id) AURAS[id] = nil end,
    AddAura = function(_, id)
        local a = { stacks = 1 }
        a.GetStackAmount = function() return a.stacks end
        a.SetStackAmount = function(_, n) a.stacks = n end
        AURAS[id] = a
        return a
    end,
}
-- AddItem: a charm goes into the first equipped pouch with room (the bag-family rule), anything
-- else (or a charm with no room) into the backpack, slots 23-38.
player.AddItem = function(_, entry)
    if FULL then return nil end
    local it = new_item(entry, POUCH_ENTRIES[entry])
    if entry >= 861030 and entry <= 861035 then
        for bag = 19, 22 do
            local b = POS["255:" .. bag]
            if b and POUCH_ENTRIES[b.entry] then
                for s = 0, b.size - 1 do
                    if not POS[bag .. ":" .. s] then POS[bag .. ":" .. s] = it; return it end
                end
            end
        end
    end
    for s = 23, 38 do
        if not POS["255:" .. s] then POS["255:" .. s] = it; return it end
    end
    return nil
end
function GetPlayersInWorld() return { player } end
function GetPlayerByGUID(g) return g == "P7" and player or nil end

local CATALYSTS = {}
RUSTWRATH_SOULS_BOSSES = {
    K = { CATALYST = { rare = { 0.25, 0 }, elite = { 1.0, 0 }, boss = { 1.0, 0.2 } } },
    give_catalyst = function(_, rarity) CATALYSTS[#CATALYSTS + 1] = rarity end,
    SPOILS = {},
}
RUSTWRATH_SOULS_BOSSES.killed = function(ck) return RUSTWRATH_SOULS_BOSSES.SPOILS[ck] end

dofile(arg[1])
local M = RustWrathCharms
check(M ~= nil, "global RustWrathCharms")
check(EVENTS[3] and EVENTS[4] and EVENTS[7] and EVENTS[42], "login, logout, kill and command hooked")
check(#TIMERS == 2 and TIMERS[2].ms == 1500 and TIMERS[2].times == 0, "deferred ensure + 1.5 s poll")

-- Load: items, enchant rows, aura spells ------------------------------------------------------
TIMERS[1].fn()
local inserts, pouch_sql, charm_sql, unique_sql, enchant_sql = 0, nil, nil, nil, nil
for _, s in ipairs(WQ) do
    if s:find("^INSERT INTO `item_template`") then
        inserts = inserts + 1
        if s:find("VALUES %(861040,") then pouch_sql = s end
        if s:find("VALUES %(861030,") then charm_sql = s end
        if s:find("VALUES %(861033,") then unique_sql = s end
    end
    if s:find("^INSERT IGNORE INTO `spellitemenchantment_dbc`") then enchant_sql = s end
end
check(inserts == 9, "nine item rows inserted, got " .. inserts)
check(pouch_sql and pouch_sql:find("VALUES %(861040, 1, 1, %-1, 'Charm Pouch', 4242, 1, 1, 400, 100, 18, %-1, %-1, 1, 0, 1, 6, 0, 0"),
    "pouch: soul bag, bag slot, 6 slots")
check(charm_sql and charm_sql:find("VALUES %(861030, 15, 4, %-1, 'Small Charm', 4242, 2,") and charm_sql:find(", 0, 1, 0, 4, 0, 'Counts only"),
    "small charm: misc, soul-shard family, stack 1")
check(unique_sql and unique_sql:find("'Tyrant''s Heart'") and unique_sql:find(", 1, 1, 0, 4, 0, 'Unique%."), "unique: maxcount 1, quote escaped")
local rows = 0
for _ in (enchant_sql or ""):gmatch("%((%d+), '") do rows = rows + 1 end
check(rows == M.ENCHANT_LAST - 101000 + 1 and rows == 318, "318 enchant rows, got " .. rows)
check(enchant_sql and enchant_sql:find("%(101000, '%+1 Strength', 16712190, 0%)"), "first row +1 Strength")
check(enchant_sql and enchant_sql:find("'%+140 Armor'") and enchant_sql:find("'%+28 Attack Power'"), "unit-scaled names")
check(enchant_sql and enchant_sql:find("'40%% more gold from wanderers'"), "special names")
local live = table.concat(APPLIED, ";")
check(live:find("item_template 861030") and live:find("item_template 861042"), "items made live")
check(live:find("spellitemenchantment_dbc 101000%-101317"), "enchant range made live")
check(SPELLS and #SPELLS.list == 14 and SPELLS.first == 861030 and SPELLS.last == 861043, "14 aura spells")
local ap = SPELLS.list[9]
check(ap.id == 861038 and ap.shell == 851500 and ap.set.EffectAura_1 == "99" and ap.set.EffectAura_2 == "124"
    and ap.set.EffectBasePoints_1 == "1" and ap.set.EffectDieSides_1 == "1" and ap.set.CumulativeAura == "255",
    "AP aura: two effects, 2 per stack, stacks to 255")
check(SPELLS.list[1].set.Attributes:find("64") and SPELLS.list[1].set.DurationIndex == "21", "passive, until removed")
check(SPELLS.list[6].set.EffectAura_1 == "189" and SPELLS.list[6].set.EffectMiscValue_1 == "1792", "crit rating mask")
check(LOG[#LOG]:find("loaded: 9 items made"), "load line: " .. tostring(LOG[#LOG]))

-- Enchant layout ------------------------------------------------------------------------------
local seen, ok_layout = {}, true
for _, s in ipairs(M.STATS) do
    for v = 1, s.max do
        local id = M.enchant_id(s.key, v)
        local d, dv = M.decode(id)
        if seen[id] or not d or d.key ~= s.key or dv ~= v or id < 101000 or id > 101999 then ok_layout = false end
        seen[id] = true
    end
end
check(ok_layout, "enchant ids unique and round-trip")
check(M.enchant_id("str", 15) == nil and M.decode(100999) == nil and M.decode(M.ENCHANT_LAST + 1) == nil, "out of range")
check(M.BY_KEY.str.base == 101000 and M.BY_KEY.agi.base == 101014, "append-only bases")

-- Rolls ---------------------------------------------------------------------------------------
check(M.top(M.BY_KEY.str, 80) == 14 and M.top(M.BY_KEY.str, 1) == 1 and M.top(M.BY_KEY.str, 40) == 7, "level curve")
check(M.top(M.BY_KEY.wanderer_gold, 1) == 40, "specials do not scale")
local shapes_ok, ranges_ok = true, true
for i = 1, 400 do
    for kind, want in pairs({ small = { 1, 0 }, large = { 2, 0 }, grand = { 2, 1 } }) do
        local level = (i % 80) + 1
        local r = M.roll(kind, level)
        local plain, special, keys = 0, 0, {}
        for _, x in ipairs(r) do
            local s = M.BY_KEY[x.key]
            if keys[x.key] or s.unique then shapes_ok = false end
            keys[x.key] = true
            if s.special then special = special + 1 else plain = plain + 1 end
            local top = M.top(s, level)
            local lo = s.special and s.lo or math.ceil(top / 2)
            if x.value < lo or x.value > top then ranges_ok = false end
        end
        if plain ~= want[1] or special ~= want[2] then shapes_ok = false end
    end
end
check(shapes_ok, "small 1, large 2, grand 2+1 special, no repeats, no unique-only stat")
check(ranges_ok, "values within half-top..top")
local heart = M.roll(861033, 80)
check(#heart == 4 and heart[1].key == "all" and heart[1].value == 14 and heart[2].value == 14, "Tyrant's Heart at top")
check(heart[3].value >= 6 and heart[3].value <= 8, "unique special in top half")
local sigil = M.roll(861035, 30)
local a = tonumber(sigil[1].key:match("^attune_(%d)$"))
check(a and a >= 4 and a <= 8 and #sigil == 5, "Stormbound: one attunement, five lines")

-- Pouch sum and auras -------------------------------------------------------------------------
local function charm(entry, rolls)
    local it = new_item(entry)
    M.write(it, rolls)
    return it
end
local pouch6 = new_item(861040, 6)
POS["255:19"] = pouch6
POS["19:0"] = charm(861030, { { key = "str", value = 3 } })
POS["19:2"] = charm(861032, { { key = "str", value = 2 }, { key = "health", value = 4 }, { key = "stance_damage", value = 5 } })
POS["255:23"] = charm(861031, { { key = "agi", value = 9 }, { key = "sta", value = 9 } }) -- backpack: nothing
local t = M.refresh(player)
check(t.str == 5 and t.health == 4 and t.stance_damage == 5 and t.agi == nil, "pouch sum; backpack charm ignored")
check(AURAS[861030] and AURAS[861030].stacks == 5 and AURAS[861041].stacks == 4 and not AURAS[861031], "stacks per point")
check(M.special(player, "stance_damage") == 5 and M.special(player, "skill_cost") == 0, "special API")
check(M.special(nil, "x") == 0, "special nil-safe")

-- A bigger pouch wins; two uniques: only the first counts; "all" spreads.
local pouch12 = new_item(861042, 12)
POS["255:20"] = pouch12
POS["20:1"] = charm(861033, { { key = "all", value = 2 }, { key = "crit", value = 6 } })
POS["20:4"] = charm(861034, { { key = "sta", value = 5 }, { key = "wanderer_gold", value = 30 } })
POS["20:5"] = charm(861031, { { key = "agi", value = 1 }, { key = "hit", value = 3 } })
t = M.refresh(player)
check(t.str == 2 and t.spi == 2 and t.agi == 3 and t.crit == 6 and t.hit == 3 and t.sta == 2, "biggest pouch; all stats spread")
check(t.wanderer_gold == nil, "second unique ignored")
check(not AURAS[861041] and AURAS[861030].stacks == 2, "auras follow the counting pouch")
local _, _, uniq, ignored = M.sum(player)
check(uniq == POS["20:1"] and #ignored == 1, "unique and ignored reported")
POS["20:1"] = nil
t = M.refresh(player)
check(t.wanderer_gold == 30 and t.sta == 5 and not AURAS[861030], "the other unique counts once alone")

-- Wanderer drops ------------------------------------------------------------------------------
POS = {}
AURAS = {}
MSG = {}
local function seq(list)
    local i = 0
    return function(a, b)
        if a then return a end
        i = i + 1
        return list[i] or 0.99
    end
end
-- boss: charm roll hits (0.1), unique misses (0.9), pouch9 misses, pouch12 misses; integer draws
-- fall back to their lower bound.
M.on_wanderer_kill(player, "boss", 80, 1234, seq({ 0.1, 0.9, 0.9, 0.9 }))
local got = {}
for k, it in pairs(POS) do got[it.entry] = k end
check(got[861040] and got[861032], "first charm comes with a pouch (grand + pouch in backpack)")
check(#M.rolls_of(POS[got[861032]]) == 3, "grand charm written with three rolls")
check(MSG[2] and MSG[2]:find("only charms inside it count"), "pouch hint")
check(#CATALYSTS == 0 and MONEY == 0, "no specials yet: no bonus")

-- Gold and catalyst bonus from the counting pouch.
POS = {}
POS["255:19"] = new_item(861040, 6)
POS["19:0"] = charm(861032, { { key = "str", value = 1 }, { key = "agi", value = 1 }, { key = "wanderer_gold", value = 20 } })
POS["19:1"] = charm(861032, { { key = "str", value = 1 }, { key = "agi", value = 1 }, { key = "catalyst_find", value = 25 } })
M.refresh(player, true)
MONEY = 0
-- elite: charm miss, unique miss, pouch9 miss; catalyst rolls: rare hit (0.1 < 1.0 x 0.25), legendary miss
M.on_wanderer_kill(player, "elite", 60, 1234, seq({ 0.9, 0.9, 0.9, 0.1, 0.5 }))
-- base max(200, 600) x 3 = 1800; 20 % = 360
check(MONEY == 360, "wanderer gold bonus 360, got " .. MONEY)
check(#CATALYSTS == 1 and CATALYSTS[1] == "rare", "catalyst_find extra roll")

-- Kill handler: one tick later, reads the bosses script; escorts give nothing.
local killed = { GetGUID = function() return "C1" end, GetLevel = function() return 50 end, GetEntry = function() return 99 end }
local before = #TIMERS
RUSTWRATH_SOULS_BOSSES.SPOILS.C1 = { promoted = "minion" }
EVENTS[7](7, player, killed)
check(#TIMERS == before + 1 and TIMERS[#TIMERS].ms == 1, "kill deferred one tick")
local called = 0
local real = M.on_wanderer_kill
M.on_wanderer_kill = function(_, tier, level, entry) called = called + 1; check(tier == "boss" and level == 50 and entry == 99, "kill args") end
TIMERS[#TIMERS].fn()
check(called == 0, "escort gives nothing")
RUSTWRATH_SOULS_BOSSES.SPOILS.C1 = { promoted = "boss" }
EVENTS[7](7, player, killed)
TIMERS[#TIMERS].fn()
check(called == 1, "boss kill reaches the drop roll")
RUSTWRATH_SOULS_BOSSES.SPOILS.C1 = nil
EVENTS[7](7, player, killed)
TIMERS[#TIMERS].fn()
check(called == 1, "ordinary kill gives nothing")
M.on_wanderer_kill = real

-- Full bags: waits for .charms claim.
FULL = true
MSG = {}
check(M.give_charm(player, "small", 20) == false, "full bags: not given")
check(MSG[#MSG]:find("%.charms claim"), "told to claim")
FULL = false
local n = 0
for _ in pairs(POS) do n = n + 1 end
check(EVENTS[42](42, player, "charms claim") == false, "claim consumes the command")
local m = 0
for _ in pairs(POS) do m = m + 1 end
check(m == n + 1, "claimed into the bags")

-- Commands.
MSG = {}
check(EVENTS[42](42, player, "charms") == false and MSG[1]:find("Charm Pouch") or MSG[1]:find("item861040"), "report")
check(table.concat(MSG, "\n"):find("Total: "), "report total")
check(EVENTS[42](42, player, "help") == nil, "other commands pass through")
GM = false
local count = 0
for _ in pairs(POS) do count = count + 1 end
EVENTS[42](42, player, "charms give grand")
local after = 0
for _ in pairs(POS) do after = after + 1 end
check(after == count, "give needs a GM")
GM = true
EVENTS[42](42, player, "charms give pouch12")
check(player:GetItemCount(861042) == 1, "GM gives a pouch")

if fails == 0 then
    print("charms_test: all checks passed")
else
    print(string.format("charms_test: %d checks failed", fails))
    os.exit(1)
end
