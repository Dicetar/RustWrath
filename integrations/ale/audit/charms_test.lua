-- Mock-world test for rustwrath_charms.lua: live rows, enchant layout, rolls, the Charms tab (sum,
-- storage, moving a pouch over, the client protocol), the auras, specials, wanderer drops, the
-- claim queue and the command. Run:
--   python run_lua_test.py charms_test.lua ../rustwrath_charms.lua
local LOG, EVENTS, TIMERS, WQ, APPLIED, SPELLS = {}, {}, {}, {}, {}, nil
function PrintInfo(s) LOG[#LOG + 1] = s end
function RegisterPlayerEvent(ev, fn) EVENTS[ev] = fn end
SERVER_EVENTS = {}
function RegisterServerEvent(ev, fn) SERVER_EVENTS[ev] = fn end
function CreateLuaEvent(fn, ms, times) TIMERS[#TIMERS + 1] = { fn = fn, ms = ms, times = times } end
local LIVE_ITEMS = {}
function GetItemTemplate(entry) return LIVE_ITEMS[entry] end
function rw_native_apply(t, id)
    APPLIED[#APPLIED + 1] = t .. " " .. id
    if t == "item_template" then LIVE_ITEMS[id] = true end
    return true
end
function rw_native_apply_range(t, a, b) APPLIED[#APPLIED + 1] = t .. " " .. a .. "-" .. b; return true end
SPELL_CALLS = {}
RW_ENCHANT_ROWS = { ensure_spells = function(list, first, last)
    SPELL_CALLS[#SPELL_CALLS + 1] = { list = list, first = first, last = last }
    SPELLS = SPELLS or { list = {} }
    for _, sp in ipairs(list) do SPELLS.list[#SPELLS.list + 1] = sp end
    return #list
end }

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
    if sql:find("SELECT `ID`, `Name_Lang_enUS`") then
        -- One row made under the old attunement text, one already right.
        return result({ { RustWrathCharms.BY_KEY.attune_6.base, "+1% Fire attunement" }, { 101000, "+1 Strength" } })
    end
    return nil
end
-- The claim queue table (rw_charm_pending) and the Charms tab tables, in memory.
CHAR_PENDING = {}
CHAR_TAB, CHAR_TAB_SIZE = {}, {} -- [guid] = { [slot] = { entry, rolls } }, [guid] = size
CHAR_TAB[9] = { [2] = { 861030, "str=1" }, [13] = { 861031, "agi=2" }, [48] = { 861032, "sta=3" } }
OLD_MOVES = 0
function CharDBQuery(sql)
    local by, lo, hi = sql:match("UPDATE `rw_charm_tab` SET `slot` = `slot` %+ (%d+) WHERE `slot` BETWEEN (%d+) AND (%d+)")
    if by then
        OLD_MOVES = OLD_MOVES + 1
        for g, rows in pairs(CHAR_TAB) do
            local moved = {}
            for slot, row in pairs(rows) do
                moved[(slot >= tonumber(lo) and slot <= tonumber(hi)) and slot + tonumber(by) or slot] = row
            end
            CHAR_TAB[g] = moved
        end
        return nil
    end
    local tg, ts, te, tr = sql:match("REPLACE INTO `rw_charm_tab` .-VALUES %((%d+), (%d+), (%d+), '(.-)'%)")
    if tg then
        CHAR_TAB[tonumber(tg)] = CHAR_TAB[tonumber(tg)] or {}
        CHAR_TAB[tonumber(tg)][tonumber(ts)] = { tonumber(te), tr }
        return nil
    end
    local dtg, dts = sql:match("DELETE FROM `rw_charm_tab` WHERE `guid` = (%d+) AND `slot` = (%d+)")
    if dtg then
        if CHAR_TAB[tonumber(dtg)] then CHAR_TAB[tonumber(dtg)][tonumber(dts)] = nil end
        return nil
    end
    local stg = sql:match("SELECT `slot`, `entry`, `rolls` FROM `rw_charm_tab` WHERE `guid` = (%d+)")
    if stg then
        local rows = {}
        for slot, row in pairs(CHAR_TAB[tonumber(stg)] or {}) do rows[#rows + 1] = { slot, row[1], row[2] } end
        return result(rows)
    end
    local zg, zs = sql:match("REPLACE INTO `rw_charm_tab_size` .-VALUES %((%d+), (%d+)%)")
    if zg then CHAR_TAB_SIZE[tonumber(zg)] = tonumber(zs); return nil end
    local sz = sql:match("SELECT `size` FROM `rw_charm_tab_size` WHERE `guid` = (%d+)")
    if sz then
        local v = CHAR_TAB_SIZE[tonumber(sz)]
        return v and result({ { v } }) or nil
    end
    local g, e, r = sql:match("INSERT INTO `rw_charm_pending`.-VALUES %((%d+), (%d+), '(.-)'%)")
    if g then CHAR_PENDING[#CHAR_PENDING + 1] = { tonumber(g), tonumber(e), r }; return nil end
    local sg = sql:match("SELECT `entry`, `rolls` FROM `rw_charm_pending` WHERE `guid` = (%d+)")
    if sg then
        local rows = {}
        for _, row in ipairs(CHAR_PENDING) do if row[1] == tonumber(sg) then rows[#rows + 1] = { row[2], row[3] } end end
        return #rows > 0 and result(rows) or nil
    end
    local cg = sql:match("SELECT COUNT%(%*%) FROM `rw_charm_pending` WHERE `guid` = (%d+)")
    if cg then
        local n = 0
        for _, row in ipairs(CHAR_PENDING) do if row[1] == tonumber(cg) then n = n + 1 end end
        return result({ { n } })
    end
    local dg = sql:match("DELETE FROM `rw_charm_pending` WHERE `guid` = (%d+)")
    if dg then
        local keep = {}
        for _, row in ipairs(CHAR_PENDING) do if row[1] ~= tonumber(dg) then keep[#keep + 1] = row end end
        CHAR_PENDING = keep
    end
    return nil
end
local SENT_ROWS = {}
function rw_native_send_rows(_, t, a, b) SENT_ROWS[#SENT_ROWS + 1] = t .. " " .. a .. "-" .. b; return 1 end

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
    it.GetCount = function() return 1 end
    it.GetUInt32Value = function(_, f) return fields[f] or 0 end
    it.SetUInt32Value = function(_, f, v) fields[f] = v end
    return it
end

local POS, AURAS, MSG = {}, {}, {}
local MONEY, FULL, GM = 0, false, true
local HEALTH, MANA = 500, 100
CLASS, CASTMOD = 8, 1 -- a mage with no haste
RW_LINES, SAVED = {}, 0
local BANK = {}
local POUCH_ENTRIES = { [861040] = 6, [861041] = 9, [861042] = 12 }
local player = {
    GetGUIDLow = function() return 7 end, GetGUID = function() return "P7" end,
    GetName = function() return "Firna" end, GetLevel = function() return 80 end,
    IsGM = function() return GM end,
    GetClass = function() return CLASS end,
    -- UNIT_MOD_CAST_SPEED (field 80): 1 / (1 + haste), less this script's own aura part.
    GetFloatValue = function(_, f)
        if f ~= 80 then return 0 end
        local a = AURAS and AURAS[861081]
        return CASTMOD / (1 + (a and a.stacks or 0) / 100)
    end,
    IsAlive = function() return true end,
    GetMaxHealth = function() return 1000 end, GetHealth = function() return HEALTH end,
    SetHealth = function(_, h) HEALTH = h end,
    GetMaxPower = function(_, t) return t == 0 and 2000 or 0 end,
    ModifyPower = function(_, n, t) if t == 0 then MANA = MANA + n end end,
    GetItemByPos = function(_, bag, slot) return POS[bag .. ":" .. slot] end,
    SendBroadcastMessage = function(_, t) MSG[#MSG + 1] = t end,
    SendRW = function(_, prefix, line) if prefix == "RWCHARM" then RW_LINES[#RW_LINES + 1] = line end end,
    SaveToDB = function() SAVED = SAVED + 1 end,
    -- RemoveItem(item, n) or (entry, n): out of the bags.
    RemoveItem = function(_, what, n)
        n = n or 1
        for k, it in pairs(POS) do
            if n > 0 and (it == what or it.entry == what) then POS[k] = nil; n = n - 1 end
        end
    end,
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
dofile((arg[1]:gsub("rustwrath_charms%.lua$", "rustwrath_charms_uniques.lua")))
check(M ~= nil, "global RustWrathCharms")
check(EVENTS[3] and EVENTS[4] and EVENTS[7] and EVENTS[42] and EVENTS[12] and EVENTS[15], "login, logout, kill, command, xp and rep hooked")
check(OLD_MOVES == 1 and CHAR_TAB[9][2] and CHAR_TAB[9][101] and CHAR_TAB[9][136] and not CHAR_TAB[9][13]
    and CHAR_TAB_SIZE[0] == 2, "the old layout's storage moves up once, its active slots stay")
check(EVENTS[58] == EVENTS[7], "pet and totem kills count as the owner's")
check(SERVER_EVENTS[30] ~= nil, "addon messages hooked at load")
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
check(inserts == 9 + 110, "119 item rows inserted, got " .. inserts)
check(pouch_sql and pouch_sql:find("VALUES %(861040, 1, 1, %-1, 'Charm Pouch', 4242, 1, 1, 400, 100, 18, %-1, %-1, 1, 0, 1, 6, 0, 0"),
    "pouch: soul bag, bag slot, 6 slots")
check(charm_sql and charm_sql:find("VALUES %(861030, 15, 4, %-1, 'Small Charm', 4242, 2,") and charm_sql:find(", 0, 1, 0, 4, 0, 'Counts only"),
    "small charm: misc, soul-shard family, stack 1")
check(unique_sql and unique_sql:find("'Tyrant''s Heart'") and unique_sql:find(", 1, 1, 0, 4, 0, 'One of a kind"), "unique: maxcount 1, quote escaped")
local rows = 0
for _ in (enchant_sql or ""):gmatch("%((%d+), '") do rows = rows + 1 end
check(rows == M.ENCHANT_LAST - 101000 + 1 and rows == 623, "623 enchant rows, got " .. rows)
check(enchant_sql and enchant_sql:find("%(101000, '%+1 Strength', 16712190, 0%)"), "first row +1 Strength")
check(enchant_sql and enchant_sql:find("'%+140 Armor'") and enchant_sql:find("'%+28 Attack Power'"), "unit-scaled names")
check(enchant_sql and enchant_sql:find("'40%% more gold from wanderers'"), "special names")
local live = table.concat(APPLIED, ";")
check(live:find("item_template 861030") and live:find("item_template 861042"), "items made live")
check(live:find("spellitemenchantment_dbc 101000%-101622"), "enchant range made live")
check(SPELLS and #SPELLS.list == 46, "46 aura spells, got " .. #SPELLS.list)
check(#SPELL_CALLS == 3 and SPELL_CALLS[1].first == 861030 and SPELL_CALLS[1].last == 861043 and #SPELL_CALLS[1].list == 14
    and SPELL_CALLS[2].first == 861050 and SPELL_CALLS[2].last == 861069 and #SPELL_CALLS[2].list == 20
    and SPELL_CALLS[3].first == 861070 and SPELL_CALLS[3].last == 861081 and #SPELL_CALLS[3].list == 12,
    "three spell ranges, all ids inside")
local by_id = {}
for _, sp in ipairs(SPELLS.list) do by_id[sp.id] = sp end
check(by_id[861070].set.EffectAura_1 == "72" and by_id[861070].set.EffectMiscValue_1 == "127"
    and by_id[861070].set.EffectBasePoints_1 == "-2", "ability cost: power cost -1 % a stack, all schools")
local cd = by_id[861078]
check(cd and cd.set.EffectAura_1 == "108" and cd.set.EffectMiscValue_1 == "11" and cd.set.SpellClassSet == "3"
    and cd.set.EffectSpellClassMaskA_1 == "4294967295" and cd.set.EffectSpellClassMaskC_1 == "4294967295"
    and cd.set.EffectBasePoints_1 == "-2", "mage cooldown: -1 % SPELLMOD_COOLDOWN on every mage spell")
local families = {}
for class, c in pairs(M.COOLDOWN_SPELL) do families[c[1]] = (families[c[1]] or 0) + 1; check(by_id[c[2]], "cooldown row " .. class) end
check(families[15] == 1 and families[7] == 1 and families[4] == 1, "ten class families, death knight 15")
check(by_id[861081].set.EffectAura_1 == "216" and by_id[861081].set.EffectBasePoints_1 == "0", "haste: +1 % a stack")
check(M.text(M.BY_KEY.attune_6, 5) == "Fire attunement: +15% haste effect on spellcasting", "attunement text")
check(M.text(M.BY_KEY.skill_cost, 12) == "Abilities cost 12% less" and M.text(M.BY_KEY.skill_cooldown, 10) == "Ability cooldowns 10% shorter",
    "cost and cooldown texts")
local renames = {}
for _, q in ipairs(WQ) do if q:find("^UPDATE `spellitemenchantment_dbc`") then renames[#renames + 1] = q end end
check(#renames == 1 and renames[1]:find("'Fire attunement: %+3%% haste effect on spellcasting' WHERE `ID` = " .. M.BY_KEY.attune_6.base),
    "only the changed row is renamed")
check(SENT_ROWS[1] == "spellitemenchantment_dbc " .. M.BY_KEY.attune_6.base .. "-" .. M.BY_KEY.attune_6.base, "renamed row sent to online players")
check(LOG[#LOG]:find("%(1 renamed%)"), "load line counts the rename")
local dt = SPELL_CALLS[2].list[14]
check(dt.id == 861063 and dt.set.EffectAura_1 == "87" and dt.set.EffectBasePoints_1 == "-2", "damage taken: -1 % a stack")
check(M.text(M.BY_KEY.dmg_taken, 3) == "3% less damage taken", "damage taken text")
local ap = SPELLS.list[9]
check(ap.id == 861038 and ap.shell == 851500 and ap.set.EffectAura_1 == "99" and ap.set.EffectAura_2 == "124"
    and ap.set.EffectBasePoints_1 == "1" and ap.set.EffectDieSides_1 == "1" and ap.set.CumulativeAura == "255",
    "AP aura: two effects, 2 per stack, stacks to 255")
check(SPELLS.list[1].set.Attributes:find("64") and SPELLS.list[1].set.DurationIndex == "21", "passive, until removed")
check(SPELLS.list[6].set.EffectAura_1 == "189" and SPELLS.list[6].set.EffectMiscValue_1 == "1792", "crit rating mask")
check(LOG[#LOG]:find("loaded: 119 items made"), "load line: " .. tostring(LOG[#LOG]))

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
local function no_slots(x, y) -- the slots roll misses
    if x then return math.random(x, y) end
    return 0.9
end
local heart = M.roll(861033, 80, no_slots)
check(#heart == 4 and heart[1].key == "all" and heart[1].value == 14 and heart[2].value == 14, "Tyrant's Heart at top")
check(heart[3].value >= 6 and heart[3].value <= 8, "unique special in top half")
local sigil = M.roll(861035, 30, no_slots)
local a = tonumber(sigil[1].key:match("^attune_(%d)$"))
check(a and a >= 4 and a <= 8 and #sigil == 5, "Stormbound: one attunement, five lines")

-- The unique list ---------------------------------------------------------------------------
check(#M.UNIQUES == 113, "113 uniques, got " .. #M.UNIQUES)
local names, entries, list_ok = {}, {}, true
for _, u in ipairs(M.UNIQUES) do
    if names[u.name] or entries[u.entry] or #u.stats > 5 then list_ok = false; print("bad unique " .. u.name) end
    names[u.name], entries[u.entry] = true, true
    local seen_k = {}
    for _, k in ipairs(u.stats) do
        if k ~= "attune" and (seen_k[k] or not M.BY_KEY[k]) then list_ok = false; print("bad key " .. u.name .. " " .. k) end
        seen_k[k] = true
    end
    for _, level in ipairs({ 1, 37, 80 }) do
        local r, keys = M.roll(u.entry, level), {}
        local more = r[#r].key == "charm_slots" and 1 or 0
        if #r ~= #u.stats + more then list_ok = false end
        for _, x in ipairs(r) do
            local st = M.BY_KEY[x.key]
            if keys[x.key] or not st or x.value < 1 or x.value > st.max or not M.enchant_id(x.key, x.value) then
                list_ok = false; print("bad roll " .. u.name .. " " .. tostring(x.key))
            end
            keys[x.key] = true
        end
    end
end
check(list_ok, "every unique: distinct name, entry and stats; rolls valid at levels 1, 37, 80")
check(M.is_charm(861209) and M.is_charm(861100) and not M.is_charm(861210), "added uniques are charms")
check(M.add_uniques({ { entry = 861300, name = "x", stats = { "str" } }, { entry = 861250, name = "y", stats = { "nope" } } }) == 0,
    "bad uniques skipped")
local unique_only_ok = true
for i = 1, 300 do
    for _, kind in ipairs({ "small", "large", "grand" }) do
        for _, x in ipairs(M.roll(kind, 80)) do
            if M.BY_KEY[x.key].unique then unique_only_ok = false end
        end
    end
end
check(unique_only_ok, "unique-only effects never roll on ordinary charms")

-- Charms tab sum and auras --------------------------------------------------------------------
local function charm(entry, rolls)
    local it = new_item(entry)
    M.write(it, rolls)
    return it
end
-- Sets the tab: `list` is { [slot] = { entry, rolls } }; `size` the tab's size (default 6).
local function set_tab(list, size)
    local t = M.tab(player)
    t.slots, t.base = {}, size or 6
    CHAR_TAB[7], CHAR_TAB_SIZE[7] = {}, t.base
    for slot, c in pairs(list) do
        t.slots[slot] = { entry = c[1], rolls = c[2] }
        CHAR_TAB[7][slot] = { c[1], M.rolls_text(c[2]) }
    end
    M.settle(player)
end
local function tab_count()
    local n = 0
    for _ in pairs(M.tab(player).slots) do n = n + 1 end
    return n
end
POS = {}
set_tab({
    [1] = { 861030, { { key = "str", value = 3 } } },
    [3] = { 861032, { { key = "str", value = 2 }, { key = "health", value = 4 }, { key = "stance_damage", value = 5 } } },
})
POS["255:23"] = charm(861031, { { key = "agi", value = 9 }, { key = "sta", value = 9 } }) -- backpack: nothing
local t = M.refresh(player)
check(t.str == 5 and t.health == 4 and t.stance_damage == 5 and t.agi == nil, "tab sum; backpack charm ignored")
check(AURAS[861030] and AURAS[861030].stacks == 5 and AURAS[861041].stacks == 4 and not AURAS[861031], "stacks per point")
check(M.special(player, "stance_damage") == 5 and M.special(player, "skill_cost") == 0, "special API")
check(M.special(nil, "x") == 0, "special nil-safe")

-- Every unique in an active slot counts (owner, 2026-12-13); "all" spreads.
set_tab({
    [2] = { 861033, { { key = "all", value = 2 }, { key = "crit", value = 6 } } },
    [5] = { 861034, { { key = "sta", value = 5 }, { key = "wanderer_gold", value = 30 } } },
    [6] = { 861031, { { key = "agi", value = 1 }, { key = "hit", value = 3 } } },
}, 12)
t = M.refresh(player)
check(t.str == 2 and t.spi == 2 and t.agi == 3 and t.crit == 6 and t.hit == 3 and t.sta == 7, "all stats spread, both uniques")
check(t.wanderer_gold == 30, "the second unique counts")
check(AURAS[861030].stacks == 2, "auras follow the tab")

-- Charm slots -------------------------------------------------------------------------------------
local function slots_charm(n, extra)
    local r = { { key = "charm_slots", value = n } }
    if extra then r[2] = extra end
    return { 861033, r }
end
local function tab_is(size, store, what)
    local x = M.tab(player)
    check(x.size == size and x.store == store, what .. ": " .. x.size .. "/" .. x.store)
end
local one = { 861030, { { key = "str", value = 1 } } }
set_tab({ [1] = slots_charm(3) })
tab_is(9, 39, "+3 slots: three active, three storage")
set_tab({ [101] = slots_charm(3) })
tab_is(6, 36, "in storage it adds nothing")
set_tab({ [1] = slots_charm(2), [8] = slots_charm(4), [12] = one })
tab_is(12, 42, "a charm in an added slot adds its own")
check(M.sum(player).str == 1, "and the charms in those count")
MSG = {}
set_tab({ [1] = slots_charm(2), [2] = one, [3] = one, [4] = one, [5] = one, [6] = one, [7] = one, [8] = one })
check(M.sum(player).str == 7, "seven charms beside it")
M.move(player, 1, 101)
tab_is(6, 36, "taken to storage: back to six")
check(M.sum(player).str == 6 and M.tab(player).slots[1] and M.tab(player).slots[102] and MSG[1]:find("1 charm went to storage"),
    "one fills the freed slot, the other goes to storage")
check(CHAR_TAB[7][102] and not CHAR_TAB[7][7] and not CHAR_TAB[7][8], "and the database says the same")
-- A full tab with full storage closes by five slots: nothing is lost, storage stays open over it.
local crowded = { [1] = slots_charm(5) }
for i = 2, 11 do crowded[i] = one end
for i = 101, 141 do crowded[i] = one end
set_tab(crowded)
local held_before = tab_count()
tab_is(11, 41, "crowded")
FULL = false
POS = {}
check(M.take_out(player, 1), "the slots charm is taken out")
check(tab_count() == held_before - 1 and M.tab(player).size == 6 and M.tab(player).store == 45, "every other charm is still there")
check(M.tab_free(player) == nil, "and storage takes no more")
local worn = POS["255:23"]
check(worn and M.rolls_of(worn)[1].stat.key == "charm_slots", "the item kept its slots roll")
-- Two charms cannot hold each other up from added slots.
set_tab({ [7] = slots_charm(5), [8] = slots_charm(5) })
tab_is(16, 46, "stranded charms move to free slots and count from there")
-- The most uniques can do.
local many_slots = {}
for i = 1, 12 do many_slots[i] = slots_charm(5) end
set_tab(many_slots, 12)
tab_is(48, 72, "forty-eight active slots at most")
-- A five-stat unique with slots keeps all six rolls as an item.
local six = M.roll(861035, 80, function(x, y) if not x then return 0 end return y end)
check(#six == 6 and six[6].key == "charm_slots" and six[6].value == 5, "a sixth roll")
check(#M.rolls_of(charm(861035, six)) == 6 and M.rolls_of(charm(861035, six))[6].value == 5, "six rolls survive as an item")
local dist, with = {}, 0
for _ = 1, 4000 do
    local n = M.roll_slots(math.random)
    dist[n] = (dist[n] or 0) + 1
    if n > 0 then with = with + 1 end
end
check(with > 1800 and with < 2200 and dist[1] > dist[3] and dist[3] > dist[5] and dist[5] > 0 and not dist[6],
    "half add slots, low numbers more often")
check(M.text(M.BY_KEY.charm_slots, 1) == "+1 Charm Slot" and M.text(M.BY_KEY.charm_slots, 4) == "+4 Charm Slots", "slots text")
check(M.BY_KEY.gold_find.base + 15 == M.BY_KEY.charm_slots.base, "appended: older enchant ids keep their meaning")

-- Wanderer drops ------------------------------------------------------------------------------
POS = {}
AURAS = {}
MSG = {}
RW_LINES = {}
set_tab({})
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
local s1 = M.tab(player).slots[101]
check(s1 and s1.entry == 861032 and #s1.rolls == 3 and not M.tab(player).slots[1],
    "a grand charm drops into the tab's storage, not an active slot, three rolls")
check(next((M.sum(player))) == nil, "a stored charm counts for nothing")
check(next(POS) == nil, "no pouch item, nothing in the bags")
check(MSG[1] and MSG[1]:find("It is in your Charms tab's storage"), "told where it went")
check(RW_LINES[1] == "TAB\t6\t101\t36" and RW_LINES[2]:find("^ITEM\t101\t861032\t7910\t4\tGrand Charm\t")
    and RW_LINES[2]:find("In storage: counts once you move it to an active slot") and RW_LINES[3] == "END",
    "the tab is sent to the client: " .. table.concat(RW_LINES, " | "))
check(#CATALYSTS == 0 and MONEY == 0, "no specials yet: no bonus")
-- A pouch drop grows the tab, once.
MSG = {}
M.on_wanderer_kill(player, "boss", 80, 1234, seq({ 0.9, 0.9, 0.01, 0.9 }))
check(M.tab(player).size == 9 and MSG[1]:find("grows to 9 active slots"), "a Large Charm Pouch grows the active slots to 9")
M.on_wanderer_kill(player, "boss", 80, 1234, seq({ 0.9, 0.9, 0.01, 0.9 }))
check(M.tab(player).size == 9 and MSG[2]:find("already has 9 active slots"), "a second one does nothing")

-- Gold and catalyst bonus from the tab.
set_tab({
    [1] = { 861032, { { key = "str", value = 1 }, { key = "agi", value = 1 }, { key = "wanderer_gold", value = 20 } } },
    [2] = { 861032, { { key = "str", value = 1 }, { key = "agi", value = 1 }, { key = "catalyst_find", value = 25 } } },
})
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

-- Unique kill effects, XP and reputation.
set_tab({
    [1] = { 861196, { { key = "kill_heal", value = 3 }, { key = "kill_mana", value = 4 } } },
    [2] = { 861032, { { key = "str", value = 1 }, { key = "agi", value = 1 }, { key = "stance_damage", value = 3 } } },
})
M.refresh(player, true)
HEALTH, MANA, MONEY = 500, 100, 0
M.on_any_kill(player, killed)
check(HEALTH == 530 and MANA == 180 and MONEY == 0, "kill: +3 % health, +4 % mana, no gold_find")
check(M.on_xp(12, player, 100) == nil and M.on_rep(15, player, 1, 50, true) == nil, "no xp/rep charm: hooks pass through")
M.tab(player).slots[1] = { entry = 861209, rolls = { { key = "gold_find", value = 10 }, { key = "xp_bonus", value = 8 }, { key = "rep_bonus", value = 5 } } }
M.refresh(player, true)
M.on_any_kill(player, killed)
check(MONEY == 20, "gold_find: 10 % of 200, got " .. MONEY)
check(M.on_xp(12, player, 100, killed) == 108, "xp +8 % on a kill")
check(M.on_xp(12, player, 100, nil) == nil, "no bonus on quest or exploration xp")
check(M.on_rep(15, player, 1, 100, true) == 105 and M.on_rep(15, player, 1, -50, true) == nil
    and M.on_rep(15, player, 1, 3000, false) == nil, "rep +5 % on gains only")

-- Ability cost, class cooldown and haste effect auras.
AURAS = {}
set_tab({
    [1] = { 861032, { { key = "str", value = 1 }, { key = "agi", value = 1 }, { key = "skill_cooldown", value = 8 } } },
    [2] = { 861032, { { key = "str", value = 1 }, { key = "agi", value = 1 }, { key = "skill_cost", value = 10 } } },
    [3] = { 861032, { { key = "str", value = 1 }, { key = "agi", value = 1 }, { key = "attune_6", value = 5 } } },
})
CASTMOD = 1 / 1.2 -- 20 % spell haste
M.refresh(player, true)
check(AURAS[861070] and AURAS[861070].stacks == 10, "ability cost aura: 10 stacks")
check(AURAS[861078] and AURAS[861078].stacks == 8 and not AURAS[861071], "cooldown aura of the mage's family only")
check(M.haste_effect(M.sum(player)) == 15, "5 attunement points = +15 % haste effect")
check(AURAS[861081] and AURAS[861081].stacks == 3, "20 % haste x 15 % = +3 % cast speed")
MSG = {}
M.report(player)
check(table.concat(MSG, " | "):find("Attunements together: %+15%% haste effect on spellcasting$"), "report sums the attunements")
M.refresh(player)
check(AURAS[861081].stacks == 3, "own aura left out of the base: no creep")
CASTMOD = 1 / 1.5 -- a 50 % haste buff
M.refresh(player)
check(AURAS[861081].stacks == 8, "haste effect follows buffs on the poll (50 % x 15 % = 7.5 -> 8)")
CLASS = 1
M.refresh(player, true)
check(AURAS[861071] and AURAS[861071].stacks == 8 and not AURAS[861078], "class change moves the cooldown aura")
CLASS = 8
M.tab(player).slots[3] = nil
M.refresh(player)
check(not AURAS[861081], "no attunement: haste aura removed")
local many = { attune_4 = 5, attune_5 = 5, attune_6 = 5, attune_7 = 5 }
check(M.haste_effect(many) == 45, "attunements share one cap: 15 points = 45 %")
CASTMOD = 1

-- Caps: a full tab of grand charms cannot push a special past its cap.
local full12 = {}
for i = 1, 12 do
    full12[i] = { 861032, { { key = "str", value = 1 }, { key = "agi", value = 1 }, { key = "skill_cost", value = 12 } } }
end
set_tab(full12, 12)
local tc = M.refresh(player, true)
check(tc.skill_cost == 40 and tc.str == 12, "skill cost capped at 40, plain stats not capped")
MSG = {}
M.report(player)
check(table.concat(MSG, " | "):find("Abilities cost 40%% less %(most the tab counts%)"), "report marks the cap")
check(MSG[1]:find("Charms tab: 12 of 12 active slots hold charms"), "report heads with the tab")
local caps_ok = true
for _, st in ipairs(M.STATS) do
    if st.special and not st.cap then caps_ok = false end
end
check(caps_ok, "every stackable special has a cap")

-- Storage full: the charm goes into the bags (and counts only in an active slot); bags full too:
-- the claim queue. Free active slots do not take drops.
local full6 = {}
for i = 101, 136 do full6[i] = { 861030, { { key = "str", value = 1 } } } end
set_tab(full6)
POS = {}
MSG = {}
check(M.give_charm(player, "small", 20) == true and POS["255:23"] and POS["255:23"].entry == 861030
    and not M.tab(player).slots[1], "storage full: into the bags, not an active slot")
check(MSG[1]:find("storage is full"), "told the storage is full")
FULL = true
MSG = {}
check(M.give_charm(player, "small", 20) == false, "tab and bags full: not given")
check(MSG[#MSG]:find("%.charms claim"), "told to claim")
check(#CHAR_PENDING == 1 and CHAR_PENDING[1][3]:find("^[%w_]+=%d+$"), "kept in the character DB: " .. tostring(CHAR_PENDING[1] and CHAR_PENDING[1][3]))
EVENTS[4](4, player) -- relog
MSG = {}
EVENTS[3](3, player)
check(table.concat(MSG, " | "):find("1 charm item waiting for you"), "reminded at login")
local back = M.rolls_parse("str=3;skill_cost=7;nope=2")
check(#back == 2 and back[2].key == "skill_cost" and back[2].value == 7, "rolls round-trip, unknown keys dropped")
FULL = false
M.tab(player).slots[136] = nil
check(EVENTS[42](42, player, "charms claim") == false, "claim consumes the command")
check(tab_count() == 36 and M.tab(player).slots[136] and M.tab(player).slots[136].entry == 861030,
    "claimed into the free storage slot (the tab re-read after the relog)")
check(#CHAR_PENDING == 0, "claim empties the queue")
MSG = {}
EVENTS[42](42, player, "charms claim")
check(MSG[1]:find("Nothing waiting"), "second claim: nothing waiting")

-- The tab is kept in the characters DB: a relog reads it back.
set_tab({})
CHAR_TAB, CHAR_TAB_SIZE = {}, {}
M.grow_tab(player, 9)
M.tab_put(player, 861031, { { key = "agi", value = 4 }, { key = "hit", value = 2 } })
EVENTS[4](4, player)
local rt = M.tab(player)
check(rt.size == 9 and rt.slots[101] and rt.slots[101].entry == 861031 and #rt.slots[101].rolls == 2
    and rt.slots[101].rolls[2].key == "hit", "the tab survives a relog")
M.grow_tab(player, 20)
check(M.tab(player).size == 12, "the active slots stop at 12")

-- Moving a pouch from before the tab over: an equipped Grand Charm Pouch with two charms and a
-- soul shard, and a Large Charm Pouch in the backpack.
CHAR_TAB, CHAR_TAB_SIZE, CHAR_PENDING = {}, {}, {}
EVENTS[4](4, player)
POS = {}
POS["255:19"] = new_item(861042, 12)
POS["19:0"] = charm(861030, { { key = "str", value = 3 } })
POS["19:4"] = charm(861034, { { key = "sta", value = 5 }, { key = "wanderer_gold", value = 30 } })
POS["19:5"] = new_item(6265)
POS["255:23"] = new_item(861041, 9)
SAVED = 0
MSG = {}
EVENTS[3](3, player)
local mt = M.tab(player)
check(mt.size == 12, "the tab grows to the biggest pouch's size")
check(mt.slots[1] and mt.slots[1].entry == 861030 and mt.slots[2] and mt.slots[2].entry == 861034
    and mt.slots[2].rolls[2].key == "wanderer_gold", "the pouch's charms are in the tab, rolls kept")
check(next(POS) == nil, "pouches, charms and the shard are gone from the bags")
check(#CHAR_PENDING == 1 and CHAR_PENDING[1][2] == 6265, "the shard waits for the claim")
check(SAVED >= 1 and table.concat(MSG, " | "):find("Charms have their own tab now"), "saved and told")
check(M.sum(player).wanderer_gold == 30, "the moved charms count")
SAVED = 0
EVENTS[3](3, player)
check(SAVED == 0, "nothing to move the second time")
CHAR_PENDING = {}

-- The client protocol (RWCHARM) -----------------------------------------------------------------
check(SERVER_EVENTS[30] == M.on_addon, "addon messages hooked")
local function client(text)
    local r = SERVER_EVENTS[30](30, player, 7, "RWCHARM", text, player)
    TIMERS[#TIMERS].fn()
    return r
end
set_tab({ [1] = { 861031, { { key = "agi", value = 4 }, { key = "hit", value = 2 } } } })
RW_LINES = {}
check(client("HELLO") == false, "the prefix is ours")
check(RW_LINES[1] == "TAB\t6\t101\t36" and RW_LINES[2] == "ITEM\t1\t861031\t1529\t3\tLarge Charm\t+4 Agility\t+2 Hit Rating"
    and RW_LINES[3] == "END", "HELLO lists the tab: " .. table.concat(RW_LINES, " | "))
check(SERVER_EVENTS[30](30, player, 7, "RWJUNK", "HELLO", player) == nil, "other prefixes pass")
-- TAKE: out into the bags with its rolls.
POS = {}
SAVED = 0
client("TAKE\t1")
local out = POS["255:23"]
check(out and out.entry == 861031 and #M.rolls_of(out) == 2 and M.rolls_of(out)[1].value == 4, "TAKE: the charm, rolls and all")
check(not M.tab(player).slots[1] and SAVED == 1, "TAKE: slot freed, character saved")
-- PUT: a bag charm back in (backpack slot 1 is client bag 0 slot 1): to storage, or a named slot.
client("PUT\t0\t1")
check(M.tab(player).slots[101] and M.tab(player).slots[101].rolls[2].key == "hit" and not POS["255:23"],
    "PUT: back in the tab's storage")
client("TAKE\t101")
client("PUT\t0\t1\t1")
check(M.tab(player).slots[1] and M.tab(player).slots[1].entry == 861031 and not M.tab(player).slots[101],
    "PUT onto a free active slot")
check(M.sum(player).agi == 4, "an active charm counts")
-- MOVE: slot 1 to 4, then a swap, then between storage and the active slots.
client("MOVE\t1\t4")
check(M.tab(player).slots[4].entry == 861031 and not M.tab(player).slots[1], "MOVE into an empty slot")
M.tab_put(player, 861030, { { key = "str", value = 2 } }, true)
client("MOVE\t1\t4")
check(M.tab(player).slots[4].entry == 861030 and M.tab(player).slots[1].entry == 861031, "MOVE onto a charm swaps")
client("MOVE\t1\t9")
check(M.tab(player).slots[1].entry == 861031, "MOVE past the active slots refused")
client("MOVE\t1\t108")
check(M.tab(player).slots[108].entry == 861031 and not M.tab(player).slots[1] and not M.sum(player).agi,
    "MOVE to storage: it stops counting")
client("MOVE\t108\t2")
check(M.tab(player).slots[2].entry == 861031 and M.sum(player).agi == 4, "MOVE from storage to an active slot: it counts")
client("MOVE\t2\t137")
check(M.tab(player).slots[2].entry == 861031, "MOVE past the storage refused")
-- Refusals.
POS["255:24"] = new_item(2589)
RW_LINES = {}
client("PUT\t0\t2")
check(RW_LINES[1] == "ERR\tOnly charms go in the Charms tab." and POS["255:24"], "PUT refuses a non-charm")
POS["255:24"] = charm(861030, { { key = "sta", value = 1 } })
local f6 = {}
for i = 1, 42 do f6[i <= 6 and i or i + 94] = { 861030, { { key = "str", value = 1 } } } end
set_tab(f6)
RW_LINES = {}
client("PUT\t0\t2")
check(RW_LINES[1] == "ERR\tYour Charms tab's storage is full." and POS["255:24"], "PUT refuses when the storage is full")
FULL = true
RW_LINES = {}
client("TAKE\t1")
check(RW_LINES[1] == "ERR\tYour bags are full." and M.tab(player).slots[1], "TAKE refuses with full bags")
FULL = false
-- A unique in the tab is owned: give "unique" skips it.
local owned_all = {}
for i, u in ipairs(M.UNIQUES) do owned_all[i] = { u.entry, {} } end
set_tab(owned_all, 12)
check(M.give_charm(player, "unique", 80) == false, "no unique left to give when the tab holds them all")
-- The listing marks only stored charms.
set_tab({
    [1] = { M.UNIQUES[1].entry, {} },
    [2] = { M.UNIQUES[2].entry, {} },
    [101] = { M.UNIQUES[3].entry, {} },
})
RW_LINES = {}
client("HELLO")
local listing = table.concat(RW_LINES, " | ")
check(not listing:find("does not count") and select(2, listing:gsub("In storage", "")) == 1, "only the stored one is marked")

-- Commands.
set_tab({})
POS = {}
MSG = {}
check(EVENTS[42](42, player, "charms") == false and MSG[1]:find("Charms tab: 0 of 6 active"), "report")
check(table.concat(MSG, "\n"):find("Total: "), "report total")
check(EVENTS[42](42, player, "help") == nil, "other commands pass through")
GM = false
EVENTS[42](42, player, "charms give grand")
check(tab_count() == 0, "give needs a GM")
GM = true
EVENTS[42](42, player, "charms give grand")
check(tab_count() == 1 and M.tab(player).slots[101], "GM gives a charm into the tab's storage")
EVENTS[42](42, player, "charms give pouch12")
check(M.tab(player).size == 12, "GM pouch grows the active slots")

if fails == 0 then
    print("charms_test: all checks passed")
else
    print(string.format("charms_test: %d checks failed", fails))
    os.exit(1)
end
