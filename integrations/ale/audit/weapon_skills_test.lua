-- Mock-world test for rustwrath_weapon_skills.lua: data, formulas, rolls and the on-roll hook.
-- Run:  python run_lua_test.py weapon_skills_test.lua ../rustwrath_weapon_skills.lua
local LOG = {}
function PrintInfo(s) LOG[#LOG + 1] = s end
local HANDLERS = {}
function RegisterPlayerEvent(ev, fn) HANDLERS[ev] = HANDLERS[ev] or {}; table.insert(HANDLERS[ev], fn) end
function CreateLuaEvent(fn) fn() end
function CharDBQuery() return nil end
local WSQL, VENDOR_ADDS, VENDOR_REMOVES, APPLIED, ITEM_EVENTS, GOSSIP = {}, {}, {}, {}, {}, {}
-- Task 6: two innkeepers (map 0 facing +x at the origin, map 1 facing +y) and the stone-lore
-- spawns saved so far (what a reload's DB query finds).
local LORE_SPAWNS, CR_GOSSIP, CR_EVENTS = {}, {}, {}
local function rows_of(rows)
    local i = 1
    return { GetUInt32 = function(_, c) return rows[i][(c or 0) + 1] end,
        GetFloat = function(_, c) return rows[i][(c or 0) + 1] end,
        NextRow = function() i = i + 1 return rows[i] ~= nil end }
end
function WorldDBQuery(s)
    WSQL[#WSQL + 1] = s
    if s:find("creature_template", 1, true) then
        local rows, i = { 111, 222 }, 1
        return { GetUInt32 = function() return rows[i] end,
            NextRow = function() i = i + 1 return rows[i] ~= nil end }
    end
    if s:find("FROM `creature` WHERE `id1` IN", 1, true) then
        return rows_of({ { 0, 0, 0, 0, 0 }, { 1, 100, 100, 5, math.pi / 2 } })
    end
    local entry, map, x, y = s:match("FROM `creature` WHERE `id1` = (%d+) AND `map` = (%d+) AND ABS%(`position_x` %- ([%-%d%.]+)%) < %d+ AND ABS%(`position_y` %- ([%-%d%.]+)%)")
    if entry then
        for _, sp in ipairs(LORE_SPAWNS) do
            if sp.entry == tonumber(entry) and sp.map == tonumber(map) and math.abs(sp.x - tonumber(x)) < 6
                and math.abs(sp.y - tonumber(y)) < 6 then
                return rows_of({ { 1 } })
            end
        end
    end
    return nil
end
local NPCFLAGS = {}
function PerformIngameSpawn(kind, entry, map, inst, x, y, z, o, save)
    local sp = { kind = kind, entry = entry, map = map, x = x, y = y, z = z, o = o, save = save }
    LORE_SPAWNS[#LORE_SPAWNS + 1] = sp
    return { SetNPCFlags = function(_, f) NPCFLAGS[#NPCFLAGS + 1] = f end, GetEntry = function() return entry end }
end
function RegisterCreatureGossipEvent(entry, ev, fn) CR_GOSSIP[entry .. ":" .. ev] = fn end
function RegisterCreatureEvent(entry, ev, fn) CR_EVENTS[entry .. ":" .. ev] = fn end
function VendorRemoveItem(v, i) VENDOR_REMOVES[#VENDOR_REMOVES + 1] = { v, i } end
function AddVendorItem(v, i) VENDOR_ADDS[#VENDOR_ADDS + 1] = { v, i } end
function rw_native_apply(kind, id) APPLIED[#APPLIED + 1] = kind .. ":" .. id return true end
function RegisterItemEvent(entry, ev, fn) ITEM_EVENTS[entry] = fn end
function RegisterPlayerGossipEvent(menu, ev, fn) GOSSIP[menu] = fn end
-- the movesets script is not loaded: stand in for its group lookup
function rw_weapon_group(item) return item.group end

local function player(t)
    local p = { guid = t.guid or 1 }
    function p:GetLevel() return t.level or 1 end
    function p:GetStat(i) return (t.stats or {})[i] or 0 end
    function p:GetGUIDLow() return self.guid end
    return p
end
local function item(t) return t end

dofile(arg[1])
local W = RUSTWRATH_WEAPON_SKILLS
assert(W, "global missing")
assert(rw_weapon_traits_on_roll and rw_weapon_traits_on_roll.weapon_skills, "hook missing")

assert(W.expected_stat(80) == 740)
assert(W.skill_cost(900, 80) == 72 + 1 + 16)           -- 89
assert(W.skill_cost(0, 1) == 1)
assert(math.abs(W.mana_bonus(1617) - 1.1617) < 1e-9)
-- level 80, Int 0: flat 30 % arcane; Int 1110 (ratio 1.5): capped 45 %
local p = player{ level = 80, stats = { [3] = 0 } }
local m, share, school = W.attune_split(p, 4); assert(m == 1 and share == 0.30 and school == 6)
p = player{ level = 80, stats = { [3] = 1110 } }
m, share = W.attune_split(p, 4); assert(math.abs(share - 0.45) < 1e-9)
p = player{ level = 80, stats = { [0] = 740 } }
m, share, school = W.attune_split(p, 1); assert(math.abs(m - 1.10) < 1e-9 and share == 0 and school == nil)
m = W.attune_split(p, 0); assert(m == 1)
m, share, school = W.attune_split(p, 3); assert(math.abs(m - 1.05) < 1e-9 and share == 0)
m, share, school = W.attune_split(p, 9); assert(m == 1 and share == 0 and school == nil)
assert(W.fits(2, "blades-2h") and not W.fits(2, "dagger"))
assert(W.fits(13, "held-offhand") and not W.fits(13, "poles"))
for _ = 1, 200 do local id = W.roll_skill("dagger", false); assert(W.fits(id, "dagger")) end
for _ = 1, 50 do assert(W.SKILLS[W.roll_skill("poles", true)].kind == "named") end
for id, a in pairs(W.ATTUNEMENTS) do assert(type(a.stats) == "table") end
assert(W.ATTUNEMENTS[8].stats[1] == 1 and W.ATTUNEMENTS[3].stats[2] == 1)

-- every group has both kinds of skill; rolls stay in range
for g in pairs(W.SKILLS[1].groups) do
    assert(W.SKILLS[W.roll_skill(g, true)].kind == "named", g)
    assert(W.SKILLS[W.roll_skill(g, false)], g)
end
local counts = {}
for _ = 1, 20000 do local id = W.roll_attunement(); counts[id] = (counts[id] or 0) + 1 end
for id in pairs(counts) do assert(W.ATTUNEMENTS[id]) end
assert(counts[0] > 11000 and counts[0] < 13000, "standard ~60%")
assert(counts[1] > 1900 and counts[1] < 2800, "heavy ~11.67%")
for id = 4, 10 do assert(counts[id] and counts[id] > 0, "named " .. id) end
for id = 4, 10 do assert(W.STONE_POOLS["attunement:" .. id].types[1]) end
for id = 6, 13 do assert(W.STONE_POOLS["skill:" .. id].text) end

-- on-roll hook sets both columns on a grouped weapon
local row = { skill = 0, attunement = 0 }
rw_weapon_traits_on_roll.weapon_skills(p, item{ group = "poles" }, row, 0)
assert(row.skill > 0 and W.fits(row.skill, "poles"))
-- Ruling J: the roll itself is never forced named (a vendor purchase or a craft rolls here too);
-- the boss window is spent on the loot event, and the roll leaves it open.
W.recent_promoted_kill[p:GetGUIDLow()] = os.time()
local common = 0
for _ = 1, 100 do
    row = {}
    rw_weapon_traits_on_roll.weapon_skills(p, item{ group = "poles" }, row, 0)
    if W.SKILLS[row.skill].kind == "common" then common = common + 1 end
end
assert(common > 70, "a store roll is not forced named: " .. common)
assert(W.recent_promoted_kill[p:GetGUIDLow()], "the window stays open for a loot")
W.recent_promoted_kill[p:GetGUIDLow()] = nil

-- descs: Earthshaker promises no knockdown; Frost Lunge says the stock aura's 60 % slow
assert(W.SKILLS[12].knockdown == nil and not W.SKILLS[12].desc:lower():find("knock"), W.SKILLS[12].desc)
assert(W.SKILLS[7].desc:find("60%", 1, true) and W.SKILLS[7].element.slow_pct == 60, W.SKILLS[7].desc)
-- drop chances live in K
assert(W.K.DROP_ELITE == 0.04 and W.K.DROP_BOSS == 0.25)
assert(W.drop_chance("boss") == 0.25 and W.drop_chance("elite") == 0.04 and W.drop_chance("rare") == 0.04)
assert(W.drop_chance("minion") == 0 and W.drop_chance(nil) == 0)
-- no group: row untouched
row = { skill = 0, attunement = 0 }
rw_weapon_traits_on_roll.weapon_skills(p, item{}, row, 0)
assert(row.skill == 0 and row.attunement == 0)

-- Task 4: catalog rows, promoted kills, named stones, backfill ---------------------------------
local SENT, SQL = {}, {}
function rw_native_send_row(pl, kind, id, fields) SENT[#SENT + 1] = { kind = kind, id = id, fields = fields } end
function CharDBExecute(s) SQL[#SQL + 1] = s end
local ROWS, RESENT = {}, {}
function rw_weapon_traits(guid) return ROWS[guid] end
function rw_weapon_traits_send(pl, it) RESENT[#RESENT + 1] = it:GetGUIDLow() end
local function count(kind) local n = 0 for _, r in ipairs(SENT) do if r.kind == kind then n = n + 1 end end return n end

local NEXT_GUID, GIVEN, MSGS = 5000, {}, {}
local function full_player(held)
    local pl = player{ level = 80, guid = 7 }
    function pl:GetGUID() return 7 end
    function pl:GetItemByPos(bag, slot) if bag == 255 then return held[slot] end end
    function pl:AddItem(entry, n)
        NEXT_GUID = NEXT_GUID + 1
        GIVEN[#GIVEN + 1] = { entry = entry, guid = NEXT_GUID }
        return { GetGUIDLow = function() return NEXT_GUID end }
    end
    function pl:SendBroadcastMessage(t) MSGS[#MSGS + 1] = t end
    return pl
end

-- backfill: a grouped weapon with a moveset and no skill is rolled, saved and resent
local old_item = { group = "poles", guid = 900, GetGUIDLow = function() return 900 end }
local fresh_item = { group = "poles", guid = 901, GetGUIDLow = function() return 901 end }
local plain = { guid = 902, GetGUIDLow = function() return 902 end }
ROWS[900] = { item_guid = 900, moveset = "pole-a", moves = "", origin = 0, skill = 0, attunement = 0 }
ROWS[901] = { item_guid = 901, moveset = "pole-a", moves = "", origin = 0, skill = 3, attunement = 1 }
local pl = full_player{ [15] = old_item, [16] = fresh_item, [17] = plain }
for _, h in ipairs(HANDLERS[3]) do h(3, pl) end
assert(count("weapon_skill") == #W.SKILLS, #W.SKILLS .. " skill rows, got " .. count("weapon_skill"))
assert(count("weapon_attunement") == 11, "11 attunement rows")
for _, r in ipairs(SENT) do
    if r.kind == "weapon_skill" and r.id == 3 then
        local f = {} for _, kv in ipairs(r.fields) do f[kv[1]] = kv[2] end
        assert(f.name == "Bulwark" and f.clip == "GuardCounter" and f.cd == 0 and f.kind == "common" and f.pose == "1")
    end
    if r.kind == "weapon_skill" and r.id == 1 then
        local f = {} for _, kv in ipairs(r.fields) do f[kv[1]] = kv[2] end
        assert(f.pose == "0")
        -- the Ash of War first, the borrowed kit clip after it
        assert(f.clip == "Skill100,JumpHeavy", "Leaping Strike's clips: " .. tostring(f.clip))
    end
end
assert(ROWS[900].skill > 0 and W.fits(ROWS[900].skill, "poles"), "backfilled skill")
assert(#RESENT == 1 and RESENT[1] == 900, "only the unrolled weapon is resent")
assert(ROWS[901].skill == 3 and ROWS[902] == nil)
assert(SQL[1]:find("REPLACE INTO rw_weapon_traits", 1, true) and SQL[1]:find("900", 1, true))
-- level up resends the catalog
local before = count("weapon_skill")
for _, h in ipairs(HANDLERS[13]) do h(13, pl) end
assert(count("weapon_skill") == before + #W.SKILLS)
-- equip backfills that item
ROWS[903] = { item_guid = 903, moveset = "pole-a", moves = "", origin = 0, skill = 0, attunement = 0 }
local eq = { group = "poles", GetGUIDLow = function() return 903 end }
for _, h in ipairs(HANDLERS[29]) do h(29, pl, eq) end
assert(ROWS[903].skill > 0 and RESENT[#RESENT] == 903)

-- kill: a boss-tier creature drops a named stone (random stubbed to R) and opens the window
local real_random = math.random
local R = 0
math.random = function(a, b) if a then return a end return R end
RUSTWRATH_SOULS_BOSSES = { promoted = { ["guid-boss"] = { tier = "boss" },
    ["guid-elite"] = { tier = "elite" }, ["guid-rare"] = { tier = "rare" },
    ["guid-minion"] = { tier = "minion" } } }
local function creature(guid, ctype, elite)
    return { GetGUID = function() return guid end, GetCreatureType = function() return ctype end,
        IsElite = function() return elite end }
end
local function kill(c) for _, h in ipairs(HANDLERS[7]) do h(7, pl, c) end end
SQL = {}
kill(creature("guid-boss", 4, false))
assert(#GIVEN == 1 and (GIVEN[1].entry == 861022 or GIVEN[1].entry == 861023), "one named stone")
assert(W.recent_promoted_kill[7] and os.time() - W.recent_promoted_kill[7] <= 1)
assert(#SQL == 1 and SQL[1]:find("REPLACE INTO rw_weapon_traits", 1, true)
    and SQL[1]:find(tostring(GIVEN[1].guid), 1, true) and SQL[1]:find("''", 1, true), SQL[1])
assert(#MSGS == 1)
-- a promoted elite drops (4 %) but opens no named window
W.recent_promoted_kill[7] = nil
kill(creature("guid-elite", 6, true))
assert(#GIVEN == 2 and W.recent_promoted_kill[7] == nil, "an elite tier opens no window")
-- a promoted rare is the elite chance too; an escort drops nothing
kill(creature("guid-rare", 6, false))
assert(#GIVEN == 3)
kill(creature("guid-minion", 6, false))
assert(#GIVEN == 3, "an escort drops nothing")
-- a stock elite (not promoted) and a plain creature drop nothing
kill(creature("guid-x", 6, true))
kill(creature("guid-y", 6, false))
assert(#GIVEN == 3, "a stock elite drops nothing")
-- the rates: 0.05 is past the elite's 4 % but inside the boss's 25 %; 0.3 is past both
R = 0.05
kill(creature("guid-elite", 6, true))
assert(#GIVEN == 3)
kill(creature("guid-boss", 4, false))
assert(#GIVEN == 4)
R = 0.3
kill(creature("guid-boss", 4, false))
assert(#GIVEN == 4)
R = 0
-- a creature type in no pool drops nothing
kill(creature("guid-boss", 10, false))
assert(#GIVEN == 4)
-- the bosses script forgot the promotion first: its spoils still name the tier
W.recent_promoted_kill[7] = nil
RUSTWRATH_SOULS_BOSSES.killed = function(ck) if ck == "guid-dead" then return { promoted = "boss" } end end
kill(creature("guid-dead", 4, false))
assert(#GIVEN == 5 and W.recent_promoted_kill[7], "a forgotten boss still counts")
math.random = real_random

-- loot: the first grouped weapon looted inside the window rolls a named skill, then it closes
assert(HANDLERS[32], "loot handler")
local function loot(it) for _, h in ipairs(HANDLERS[32]) do h(32, pl, it, 1) end end
ROWS[950] = { item_guid = 950, moveset = "pole-a", moves = "", origin = 0, skill = 1, attunement = 2 }
ROWS[951] = { item_guid = 951, moveset = "pole-a", moves = "", origin = 0, skill = 1, attunement = 0 }
ROWS[952] = { item_guid = 952, moveset = "", moves = "", origin = 2, skill = 1, attunement = 0 }
local l950 = { group = "poles", GetGUIDLow = function() return 950 end }
local l951 = { group = "poles", GetGUIDLow = function() return 951 end }
local l952 = { group = "poles", GetGUIDLow = function() return 952 end }
local lnone = { GetGUIDLow = function() return 953 end }
loot(lnone)
assert(W.recent_promoted_kill[7], "an ungrouped loot leaves the window open")
loot(l952)
assert(ROWS[952].skill == 1 and W.recent_promoted_kill[7], "a stone is not rolled")
loot(l950)
assert(W.SKILLS[ROWS[950].skill].kind == "named" and W.fits(ROWS[950].skill, "poles") and ROWS[950].attunement == 2)
assert(RESENT[#RESENT] == 950 and W.recent_promoted_kill[7] == nil, "resent, the window closed")
loot(l951)
assert(ROWS[951].skill == 1, "only the first loot")
-- an expired window forces nothing
W.recent_promoted_kill[7] = os.time() - 500
loot(l951)
assert(ROWS[951].skill == 1 and W.recent_promoted_kill[7] == nil)

-- write_row strips quotes and backslashes from the moveset text
SQL = {}
W.write_row({ item_guid = 960, moveset = "po'le\\-a", moves = "L1:L2'); DROP TABLE x; --", origin = 0,
    skill = 1, attunement = 0 })
assert(SQL[1]:find("'pole-a'", 1, true) and not SQL[1]:find("\\", 1, true), SQL[1])
assert(select(2, SQL[1]:gsub("'", "")) == 4, "only the four quotes of the two strings: " .. SQL[1])

-- traits_of: an ungrouped item is never looked up; a grouped miss is cached until write_row
local asks, real_traits = 0, rw_weapon_traits
rw_weapon_traits = function(g) asks = asks + 1 return ROWS[g] end
assert(W.traits_of({ GetGUIDLow = function() return 970 end }) == nil and asks == 0, "no group, no query")
local g970 = { group = "poles", GetGUIDLow = function() return 970 end }
assert(W.traits_of(g970) == nil and asks == 1)
assert(W.traits_of(g970) == nil and asks == 1, "the miss is cached")
ROWS[970] = { item_guid = 970, moveset = "pole-a", moves = "", origin = 0, skill = 1, attunement = 3 }
W.write_row(ROWS[970])
asks = 0
assert(W.traits_of(g970) == ROWS[970] and asks == 1, "write_row clears the miss")
rw_weapon_traits = real_traits

-- give_named_stone writes the row readable through the cache when present
ROWS[NEXT_GUID + 1] = { item_guid = NEXT_GUID + 1, moveset = "x", moves = "", origin = 0, skill = 0, attunement = 0 }
local stone = W.give_named_stone(pl, "attunement", 6)
assert(stone and GIVEN[#GIVEN].entry == 861023)
assert(ROWS[stone:GetGUIDLow()].attunement == 6 and ROWS[stone:GetGUIDLow()].moveset == "")

-- Task 5: stone items, use menu, vendors ---------------------------------------------------------
-- load: four items inserted and applied live, used-event registered for all, two stones per vendor
for _, e in ipairs({ 861020, 861021, 861022, 861023 }) do
    assert(ITEM_EVENTS[e], "ITEM_ON_USE " .. e)
    local found = false
    for _, s in ipairs(WSQL) do
        if s:find("INSERT INTO `item_template`", 1, true) and s:find("VALUES (" .. e .. ",", 1, true) then
            found = true
        end
    end
    assert(found, "insert " .. e)
    -- no stone sells: SellPrice (the column after BuyPrice) is 0
    for _, s in ipairs(WSQL) do
        if s:find("INSERT INTO `item_template`", 1, true) and s:find("VALUES (" .. e .. ",", 1, true) then
            local sell = s:match("VALUES %(%d+, 0, 8, %-1, '[^']*', %d+, %d+, 1, %d+, (%d+),")
            assert(sell == "0", "sell price of " .. e .. ": " .. tostring(sell))
        end
    end
    local applied = false
    for _, a in ipairs(APPLIED) do if a == "item_template:" .. e then applied = true end end
    assert(applied, "applied " .. e)
end
-- rows an earlier load inserted are fixed: one UPDATE to SellPrice 0, then each applied live
local update_at, applied_after = nil, 0
for i, s in ipairs(WSQL) do
    if s == "UPDATE `item_template` SET `SellPrice` = 0 WHERE `entry` IN (861020, 861021, 861022, 861023)" then
        update_at = i
    end
end
assert(update_at, "the sell price UPDATE")
for _, a in ipairs(APPLIED) do if a:find("^item_template:8610") then applied_after = applied_after + 1 end end
assert(applied_after >= 4, "all four applied live")
assert(#VENDOR_ADDS == 4 and #VENDOR_REMOVES == 4, "two items on each of two vendors")
local vend = {}
for _, a in ipairs(VENDOR_ADDS) do vend[a[1] .. ":" .. a[2]] = true end
assert(vend["111:861020"] and vend["111:861021"] and vend["222:861020"] and vend["222:861021"])
assert(GOSSIP[920720], "gossip handler")

local BAGS, MENU, REMOVED, SENDS, DONE = {}, {}, {}, {}, {}
local SQL5
local function weapon(guid, group, name)
    return { group = group, GetGUIDLow = function() return guid end, GetName = function() return name end,
        GetEntry = function() return 1 end }
end
local function stone_item(entry, guid)
    return { GetGUIDLow = function() return guid end, GetEntry = function() return entry end,
        GetGUID = function() return "g" .. guid end }
end
local function stone_player(hands, bags)
    local pl = { }
    function pl:GetGUIDLow() return 9 end
    function pl:GetItemByPos(bag, slot)
        if bag == 255 then return hands[slot] or bags[slot] end
    end
    function pl:GossipClearMenu() MENU = {} end
    function pl:GossipMenuAddItem(icon, text, sender, intid) MENU[#MENU + 1] = { text = text, sender = sender, intid = intid } end
    function pl:GossipSendMenu() end
    function pl:GossipComplete() DONE[#DONE + 1] = true end
    function pl:SendBroadcastMessage(t) MSGS[#MSGS + 1] = t end
    function pl:RemoveItem(it, n) REMOVED[#REMOVED + 1] = it:GetGUIDLow() end
    return pl
end
local function menu_texts() local t = {} for _, m in ipairs(MENU) do t[#t + 1] = m.text end return table.concat(t, "|") end
local function pick(pl, sender, intid) GOSSIP[920720](2, pl, 0, sender, intid) end

-- common skill stone, dagger in the main hand: lists exactly skills 1, 3, 4, 5
local dagger = weapon(300, "dagger", "Rusty Dirk")
ROWS[300] = { item_guid = 300, moveset = "dag-a", moves = "m1", origin = 0, skill = 0, attunement = 2 }
local cstone = stone_item(861020, 400)
local pl5 = stone_player({ [15] = dagger }, { [23] = cstone })
SQL = {}
assert(ITEM_EVENTS[861020](2, pl5, cstone) == false)
assert(#MENU == 2 and MENU[1].sender == 1 and MENU[1].intid == 15 and MENU[2].text == "Close", menu_texts())
pick(pl5, 1, 15)
-- the dagger's common skills, 30 a page (a "More" item, sender 5, when there are more)
local want = {}
for id = 1, #W.SKILLS do
    if W.SKILLS[id].kind == "common" and W.fits(id, "dagger") then want[#want + 1] = id end
end
local function option_ids()
    local ids, more = {}, nil
    for _, m in ipairs(MENU) do
        if m.sender == 2 then ids[#ids + 1] = m.intid end
        if m.sender == 5 then more = m.intid end
    end
    return ids, more
end
local ids, more = option_ids()
assert(#MENU <= 32, "a page fits AzerothCore's 32-item gossip limit")
assert(#ids == math.min(30, #want) and (more == 1) == (#want > 30), #want .. " commons, " .. #ids .. " shown")
for i = 1, #ids do assert(ids[i] == want[i], "page 1 order") end
assert(ids[1] == 1 and ids[2] == 3 and ids[3] == 4 and ids[4] == 5, "the old four first")
-- an option shows the skill's whole description (gossip rows wrap long labels)
for _, m in ipairs(MENU) do
    if m.sender == 2 then
        local s = W.SKILLS[m.intid]
        assert(m.text == s.name .. ": " .. s.desc, "the whole text: " .. m.text)
    end
end
pick(pl5, 5, 7)
assert(option_ids()[1] == want[1], "a page past the end shows the last page")
pick(pl5, 2, 4)
assert(#REMOVED == 0 and MENU[1].sender == 3, "no spend before confirm")
pick(pl5, 3, 0)
assert(ROWS[300].skill == 4 and ROWS[300].attunement == 2 and ROWS[300].moveset == "dag-a" and ROWS[300].moves == "m1")
assert(#REMOVED == 1 and REMOVED[1] == 400)
assert(RESENT[#RESENT] == 300)
assert(SQL[1]:find("REPLACE INTO rw_weapon_traits", 1, true) and SQL[1]:find("'dag-a'", 1, true))
assert(MSGS[#MSGS]:find("Rusty Dirk now carries War Cry.", 1, true), MSGS[#MSGS])

-- common attunement stone: ids 1-3, any grouped weapon (a staff)
local staff = weapon(301, "poles", "Oak Staff")
ROWS[301] = { item_guid = 301, moveset = "pole-a", moves = "", origin = 0, skill = 3, attunement = 0 }
local astone = stone_item(861021, 401)
local pl6 = stone_player({ [15] = staff }, { [23] = astone })
ITEM_EVENTS[861021](2, pl6, astone)
pick(pl6, 1, 15)
ids = {}
for _, m in ipairs(MENU) do if m.sender == 2 then ids[#ids + 1] = m.intid end end
assert(table.concat(ids, ",") == "1,2,3")
pick(pl6, 2, 3) pick(pl6, 3, 0)
assert(ROWS[301].attunement == 3 and ROWS[301].skill == 3 and #REMOVED == 2 and REMOVED[2] == 401)

-- named Frost Lunge stone (skill 7) on a blunt-2h weapon: refused, stone stays, row kept
local mace = weapon(302, "blunt-2h", "Big Hammer")
ROWS[302] = { item_guid = 302, moveset = "bl-a", moves = "", origin = 0, skill = 0, attunement = 0 }
local fstone = stone_item(861022, 402)
ROWS[402] = nil
-- the row is only in the cache, as right after a drop
W.stone_rows[402] = { item_guid = 402, moveset = "", moves = "", origin = 2, skill = 7, attunement = 0 }
local pl7 = stone_player({ [15] = mace }, { [23] = fstone })
ITEM_EVENTS[861022](2, pl7, fstone)
pick(pl7, 1, 15)
assert(#REMOVED == 2 and ROWS[302].skill == 0 and W.stone_rows[402], "refused, nothing spent")
assert(MSGS[#MSGS]:find("cannot carry Frost Lunge", 1, true), MSGS[#MSGS])

-- the same stone on a pole weapon works, deletes its row and cache entry
ROWS[303] = { item_guid = 303, moveset = "pole-b", moves = "", origin = 0, skill = 0, attunement = 5 }
local spear = weapon(303, "poles", "Ash Spear")
local pl8 = stone_player({ [16] = spear }, { [23] = fstone })
SQL = {}
ITEM_EVENTS[861022](2, pl8, fstone)
assert(#MENU == 2 and MENU[1].sender == 1 and MENU[1].intid == 16 and MENU[1].text:find("Off hand", 1, true))
pick(pl8, 1, 16)
assert(MENU[1].text:find("Frost Lunge (7)", 1, true), MENU[1].text)
pick(pl8, 3, 0)
assert(ROWS[303].skill == 7 and ROWS[303].attunement == 5 and REMOVED[3] == 402)
assert(W.stone_rows[402] == nil)
local deleted = false
for _, s in ipairs(SQL) do if s == "DELETE FROM rw_weapon_traits WHERE item_guid = 402" then deleted = true end end
assert(deleted, "stone row deleted")

-- named stone gone from the bags at confirm: nothing is spent or changed
local gone = stone_item(861023, 403)
W.stone_rows[403] = { item_guid = 403, moveset = "", moves = "", origin = 2, skill = 0, attunement = 6 }
local bags8 = { [23] = gone }
local pl9 = stone_player({ [15] = staff }, bags8)
ITEM_EVENTS[861023](2, pl9, gone)
pick(pl9, 1, 15)
bags8[23] = nil
pick(pl9, 3, 0)
assert(ROWS[301].attunement == 3 and #REMOVED == 3 and W.stone_rows[403])
-- the weapon swapped out at confirm: nothing is spent
bags8[23] = gone
local pl12 = stone_player({ [15] = staff }, bags8)
ITEM_EVENTS[861023](2, pl12, gone)
pick(pl12, 1, 15)
pl12.GetItemByPos = function(self, bag, slot) if bag == 255 then return slot == 15 and weapon(305, "poles", "New") or bags8[slot] end end
pick(pl12, 3, 0)
assert(ROWS[301].attunement == 3 and #REMOVED == 3 and W.stone_rows[403])

-- named attunement stone applies to any grouped weapon, here a dagger
ROWS[300].attunement = 0
local pl13 = stone_player({ [15] = dagger }, { [23] = gone })
ITEM_EVENTS[861023](2, pl13, gone)
pick(pl13, 1, 15) pick(pl13, 3, 0)
assert(ROWS[300].attunement == 6 and #REMOVED == 4 and REMOVED[4] == 403 and W.stone_rows[403] == nil)

-- empty hands: only Close, nothing spent
local before_removed = #REMOVED
local cs2 = stone_item(861020, 410)
local pl14 = stone_player({ [17] = weapon(1, nil, "x") }, { [23] = cs2 })
ITEM_EVENTS[861020](2, pl14, cs2)
assert(#MENU == 1 and MENU[1].text == "Close", menu_texts())
pick(pl14, 4, 0)
assert(#REMOVED == before_removed)

-- forged gossip: a confirm with no option picked (no id) on a common attunement stone does nothing
local forge = stone_item(861021, 420)
local plf = stone_player({ [15] = dagger }, { [23] = forge })
local att300 = ROWS[300].attunement
SQL = {}
ITEM_EVENTS[861021](2, plf, forge)
pick(plf, 1, 15)
pick(plf, 3, 0)
assert(#REMOVED == before_removed and ROWS[300].attunement == att300 and #SQL == 0,
    "a forged confirm with no id: " .. tostring(ROWS[300].attunement))
-- a confirm before any hand does nothing
ITEM_EVENTS[861021](2, plf, forge)
pick(plf, 3, 0)
assert(#REMOVED == before_removed and #SQL == 0, "a forged confirm with no hand")
-- an option before the hand is refused
ITEM_EVENTS[861021](2, plf, forge)
pick(plf, 2, 1)
pick(plf, 3, 0)
assert(#REMOVED == before_removed and ROWS[300].attunement == att300 and #SQL == 0, "an option before the hand")
-- a forged hand intid naming a bag slot (24) with a grouped weapon in it is refused
local bagged = weapon(306, "poles", "Bagged Staff")
ROWS[306] = { item_guid = 306, moveset = "pole-a", moves = "", origin = 0, skill = 0, attunement = 0 }
local plb = stone_player({}, { [23] = forge, [24] = bagged })
ITEM_EVENTS[861021](2, plb, forge)
pick(plb, 1, 24)
pick(plb, 2, 1)
pick(plb, 3, 0)
assert(#REMOVED == before_removed and ROWS[306].attunement == 0 and #SQL == 0, "a bag slot is no hand")
-- the stone goes first: when it cannot be taken, nothing is written
local plr = stone_player({ [15] = dagger }, { [23] = forge })
function plr:RemoveItem() error("no such item") end
ITEM_EVENTS[861021](2, plr, forge)
pick(plr, 1, 15)
pick(plr, 2, 1)
pick(plr, 3, 0)
assert(ROWS[300].attunement == att300 and #SQL == 0, "no write without the stone")

-- give_named_stone: caches the row and sends it to the client
SENT = {}
local st = W.give_named_stone(pl, "skill", 9)
local sent
for _, r in ipairs(SENT) do if r.kind == "weapon_traits" then sent = r end end
assert(sent and sent.id == st:GetGUIDLow(), "row sent")
local sf = {} for _, kv in ipairs(sent.fields) do sf[kv[1]] = kv[2] end
assert(sf.moveset == "" and sf.moves == "" and sf.skill == 9 and sf.attunement == nil)
assert(W.stone_row(st:GetGUIDLow()).skill == 9)

-- Task 6: the stone-lore NPC, extraction and leads ----------------------------------------------
local LORE = 20369
-- placed once beside each innkeeper, saved, with the gossip flag; its events registered
assert(#LORE_SPAWNS == 2, "one stone-lore per innkeeper, got " .. #LORE_SPAWNS)
for _, sp in ipairs(LORE_SPAWNS) do
    assert(sp.kind == 1 and sp.entry == LORE and sp.save == true, "creature spawn, saved")
end
assert(math.abs(LORE_SPAWNS[1].x) < 1e-6 and math.abs(LORE_SPAWNS[1].y + 4) < 1e-6, "4 yd beside the first")
assert(math.abs(LORE_SPAWNS[2].x - 104) < 1e-6 and math.abs(LORE_SPAWNS[2].y - 100) < 1e-6, "4 yd beside the second")
assert(#NPCFLAGS == 2 and NPCFLAGS[1] == 1, "gossip flag set after the spawn")
assert(CR_GOSSIP[LORE .. ":1"] and CR_GOSSIP[LORE .. ":2"], "gossip events")
assert(CR_EVENTS[LORE .. ":5"], "on-spawn event")
local flagged = {}
CR_EVENTS[LORE .. ":5"](5, { SetNPCFlags = function(_, f) flagged[#flagged + 1] = f end })
assert(flagged[1] == 1, "a respawn gets the gossip flag")

local LMENU, LMSGS, LREMOVED, LDONE = {}, {}, {}, 0
local lore_npc = { GetEntry = function() return LORE end }
local function lore_player(bags, money, level)
    local lp = { money = money, level = level or 20, bags = bags, given = {} }
    function lp:GetGUIDLow() return 11 end
    function lp:GetGUID() return 11 end
    function lp:GetLevel() return self.level end
    function lp:GetCoinage() return self.money end
    function lp:ModifyMoney(c) self.money = self.money + c end
    function lp:GetItemByPos(bag, slot) if bag == 255 then return self.bags[slot] end end
    function lp:AddItem(entry, n)
        NEXT_GUID = NEXT_GUID + 1
        local g = NEXT_GUID
        self.given[#self.given + 1] = { entry = entry, guid = g }
        return { GetGUIDLow = function() return g end, GetEntry = function() return entry end }
    end
    function lp:RemoveItem(it, n)
        LREMOVED[#LREMOVED + 1] = it:GetGUIDLow()
        for s, b in pairs(self.bags) do if b == it then self.bags[s] = nil end end
    end
    function lp:GossipClearMenu() LMENU = {} end
    function lp:GossipMenuAddItem(icon, text, sender, intid) LMENU[#LMENU + 1] = { text = text, sender = sender, intid = intid } end
    function lp:GossipSendMenu() end
    function lp:GossipComplete() LDONE = LDONE + 1 end
    function lp:SendBroadcastMessage(t) LMSGS[#LMSGS + 1] = t end
    return lp
end
local function lore_item(pattern)
    for _, m in ipairs(LMENU) do if m.text:find(pattern, 1, true) then return m end end
end
local function lore_hello(lp) CR_GOSSIP[LORE .. ":1"](1, lp, lore_npc) end
local function lore_pick(lp, m) CR_GOSSIP[LORE .. ":2"](2, lp, lore_npc, m.sender, m.intid) end

-- the menu
local blade = weapon(700, "blades-1h", "Old Sword")
ROWS[700] = { item_guid = 700, moveset = "bl-1", moves = "", origin = 0, skill = 9, attunement = 6 }
local bare = weapon(701, "poles", "Plain Staff")
ROWS[701] = { item_guid = 701, moveset = "pole-a", moves = "", origin = 0, skill = 0, attunement = 0 }
local held_stone = stone_item(861022, 702)
W.stone_rows[702] = { item_guid = 702, moveset = "", moves = "", origin = 2, skill = 7, attunement = 0 }
local lp = lore_player({ [23] = blade, [24] = bare, [25] = held_stone }, 100000, 20)
lore_hello(lp)
assert(lore_item("Stone-lore"), "the menu says Stone-lore")
assert(lore_item("Ask about a stone") and lore_item("Extract stones from a weapon")
    and lore_item("Buy a Common Skill Stone (5 g)") and lore_item("Buy a Common Attunement Stone (2 g)"))

-- extraction: only the weapon with a skill or attunement is offered (not the bare one, not the stone)
lore_pick(lp, lore_item("Extract stones from a weapon"))
assert(lore_item("Old Sword") and not lore_item("Plain Staff"), "only a weapon with a stone in it")
local offered = 0
for _, m in ipairs(LMENU) do if m.sender == LMENU[1].sender then offered = offered + 1 end end
assert(offered == 1, "one weapon offered")
lore_pick(lp, lore_item("Old Sword"))
assert(#LREMOVED == 0, "nothing destroyed before the confirm")
SQL = {}
lore_pick(lp, lore_item("Confirm"))
assert(#LREMOVED == 1 and LREMOVED[1] == 700 and lp.bags[23] == nil, "the weapon is destroyed")
assert(#lp.given == 2, "two stones")
local gs, ga
for _, g in ipairs(lp.given) do
    if g.entry == 861022 then gs = g elseif g.entry == 861023 then ga = g end
end
assert(gs and W.stone_row(gs.guid).skill == 9 and W.stone_row(gs.guid).attunement == 0, "skill stone 9")
assert(ga and W.stone_row(ga.guid).attunement == 6 and W.stone_row(ga.guid).skill == 0, "attunement stone 6")
local del = false
for _, s in ipairs(SQL) do if s == "DELETE FROM rw_weapon_traits WHERE item_guid = 700" then del = true end end
assert(del, "the weapon's row is deleted")
-- with both columns 0 nothing is offered
lore_hello(lp)
lore_pick(lp, lore_item("Extract stones from a weapon"))
assert(not lore_item("Plain Staff") and not lore_item("Old Sword"), "nothing to extract")

-- buying: money checked, taken, item added
lp.given = {}
lore_hello(lp)
lore_pick(lp, lore_item("Buy a Common Skill Stone (5 g)"))
assert(lp.money == 50000 and #lp.given == 1 and lp.given[1].entry == 861020, "bought a skill stone")
lore_hello(lp)
lore_pick(lp, lore_item("Buy a Common Skill Stone (5 g)"))
assert(lp.money == 0 and #lp.given == 2)
lore_hello(lp)
lore_pick(lp, lore_item("Buy a Common Attunement Stone (2 g)"))
assert(lp.money == 0 and #lp.given == 2, "refused without the money")
assert(LMSGS[#LMSGS]:find("Stone-lore", 1, true) and LMSGS[#LMSGS]:find("2g", 1, true), LMSGS[#LMSGS])

-- asking: the named skills and attunements by name; the pool text; a lead for level^2 x 20 copper
local LEADS, LEAD_OK = {}, true
RUSTWRATH_SOULS_BOUNTIES = { post_lead = function(pl, opts)
    LEADS[#LEADS + 1] = opts
    if LEAD_OK then return true end
    return false, "you already follow a lead."
end }
lp.money = 10000
lore_hello(lp)
lore_pick(lp, lore_item("Ask about a stone"))
-- the list is paged (30 a page, a "More stones" item); walk every page
local seen, pages = {}, 0
while true do
    pages = pages + 1
    assert(#LMENU <= 32, "a page fits a gossip menu: " .. #LMENU)
    for _, m in ipairs(LMENU) do seen[m.text] = m end
    local more = lore_item("More stones")
    if not more then break end
    lore_pick(lp, more)
end
local function seen_name(text) return seen[text] end
for id = 1, #W.SKILLS do
    local s = W.SKILLS[id]
    assert((seen_name(s.name .. " (skill)") ~= nil) == (s.kind == "named"), s.name)
end
for id = 4, 10 do
    local m = seen_name(W.ATTUNEMENTS[id].name .. " (attunement)")
    assert(m and m.intid == 1000 + id, W.ATTUNEMENTS[id].name)
end
assert(pages > 1 and not seen_name("Leaping Strike (skill)") and not seen_name("Heavy (attunement)"), "no common ones")
lore_hello(lp)
lore_pick(lp, lore_item("Ask about a stone"))
lore_pick(lp, lore_item("Bloodletting"))
assert(LMSGS[#LMSGS]:find("carried by beasts and humanoids", 1, true), LMSGS[#LMSGS])
local lead = lore_item("Post a lead (fee: 80s)")
assert(lead, "fee 20^2 x 20 = 8000 copper = 80s")
lore_pick(lp, lead)
assert(#LEADS == 1 and LEADS[1].stone == "skill:9" and LEADS[1].types[1] == 1 and LEADS[1].types[2] == 7)
assert(lp.money == 2000, "the fee is taken")
-- refused by the board: no fee
LEAD_OK = false
lore_hello(lp)
lp.money = 10000
lore_pick(lp, lore_item("Ask about a stone"))
lore_pick(lp, lore_item("Bloodletting"))
lore_pick(lp, lore_item("Post a lead"))
assert(#LEADS == 2 and lp.money == 10000 and LMSGS[#LMSGS]:find("already follow a lead", 1, true))
-- too poor: refused before asking the board
LEAD_OK = true
lp.money = 100
lore_hello(lp)
lore_pick(lp, lore_item("Ask about a stone"))
lore_pick(lp, seen_name("Fire (attunement)"))   -- on a later page: its code is 1000 + 6
lore_pick(lp, lore_item("Post a lead"))
assert(#LEADS == 2 and lp.money == 100, "no lead without the fee")

-- extraction rollback: the second stone does not fit; the first is taken back, the weapon kept
local blade2 = weapon(710, "blades-1h", "Second Sword")
ROWS[710] = { item_guid = 710, moveset = "bl-1", moves = "", origin = 0, skill = 9, attunement = 6 }
local rp = lore_player({ [23] = blade2 }, 0, 20)
local real_add = rp.AddItem
local adds = 0
function rp:AddItem(entry, n)
    adds = adds + 1
    if adds == 2 then return nil end
    return real_add(self, entry, n)
end
local removed_before = #LREMOVED
lore_hello(rp)
lore_pick(rp, lore_item("Extract stones from a weapon"))
lore_pick(rp, lore_item("Second Sword"))
SQL = {}
lore_pick(rp, lore_item("Confirm"))
local first = rp.given[1].guid
assert(adds == 2 and rp.bags[23] == blade2 and ROWS[710].skill == 9, "the weapon is kept")
assert(#LREMOVED == removed_before + 1 and LREMOVED[#LREMOVED] == first, "the first stone is taken back")
local first_deleted, weapon_deleted = false, false
for _, s in ipairs(SQL) do
    if s == "DELETE FROM rw_weapon_traits WHERE item_guid = " .. first then first_deleted = true end
    if s:find("item_guid = 710", 1, true) and s:find("DELETE", 1, true) then weapon_deleted = true end
end
assert(first_deleted and not weapon_deleted and W.stone_rows[first] == nil, "its row deleted, the weapon's kept")
assert(LMSGS[#LMSGS]:find("too full", 1, true), LMSGS[#LMSGS])

-- lore_pick: the picked weapon is gone from the bags
local blade3 = weapon(711, "blades-1h", "Third Sword")
ROWS[711] = { item_guid = 711, moveset = "bl-1", moves = "", origin = 0, skill = 9, attunement = 0 }
local gp = lore_player({ [23] = blade3 }, 0, 20)
lore_hello(gp)
lore_pick(gp, lore_item("Extract stones from a weapon"))
local third = lore_item("Third Sword")
gp.bags[23] = nil
lore_pick(gp, third)
assert(LMSGS[#LMSGS]:find("no longer in your bags", 1, true) and not lore_item("Confirm"), LMSGS[#LMSGS])

-- deliver_named_stone: into the bags when there is room, else exactly one stone by mail with its row
local MAILS = {}
function SendMail(subject, text, to, from, stationery, delay, money, cod, entry, amount)
    MAILS[#MAILS + 1] = { to = to, entry = entry, amount = amount }
    return 9999
end
local dp = lore_player({}, 0, 20)
assert(W.deliver_named_stone(dp, "skill", 9) == "bags" and #MAILS == 0 and #dp.given == 1)
dp.AddItem = function() return nil end
SENT = {}
assert(W.deliver_named_stone(dp, "skill", 9, "Wanted board") == "mail", "mailed")
assert(#MAILS == 1 and MAILS[1].to == 11 and MAILS[1].entry == 861022 and MAILS[1].amount == 1, "one stone mailed")
assert(W.stone_row(9999).skill == 9 and W.stone_row(9999).moveset == "", "the mailed stone's row")
local mailed_row = false
for _, r in ipairs(SENT) do if r.kind == "weapon_traits" and r.id == 9999 then mailed_row = true end end
assert(mailed_row, "the mailed stone's row is sent")
SendMail = function() return nil end
assert(W.deliver_named_stone(dp, "attunement", 6) == nil, "no guid back: reported as not delivered")
-- A boss's stone drop with full bags comes by mail, and the player is told where it went.
SendMail = function() return 9998 end
MAILS = {}
RUSTWRATH_SOULS_BOSSES = { promoted = { ["5150"] = { tier = "boss" } } }
local real_random = math.random
math.random = function(n) if n then return 1 end return 0 end
LMSGS = {}
local boss = { GetGUID = function() return 5150 end, GetCreatureType = function() return 4 end }
for _, fn in ipairs(HANDLERS[7]) do fn(7, dp, boss) end
math.random = real_random
RUSTWRATH_SOULS_BOSSES = nil
W.recent_promoted_kill[dp:GetGUIDLow()] = nil
assert(W.stone_row(9998), "the boss's stone was mailed with its row")
assert(LMSGS[#LMSGS] and LMSGS[#LMSGS]:find("mailbox", 1, true), tostring(LMSGS[#LMSGS]))
SendMail = nil

-- a reload finds the saved spawns and places no second one; it reads the bounties' innkeepers
local copy_used = false
for _, s in ipairs(WSQL) do if s:find("`id1` IN (6740, 295,", 1, true) then copy_used = true end end
assert(copy_used, "the copy without the bounties script")
RUSTWRATH_SOULS_BOUNTIES.BOARD_INNKEEPERS = { 777, 778 }
local before_spawns = #LORE_SPAWNS
dofile(arg[1])
assert(#LORE_SPAWNS == before_spawns, "a reload spawns no second stone-lore")
local exported = false
for _, s in ipairs(WSQL) do if s:find("`id1` IN (777, 778)", 1, true) then exported = true end end
assert(exported, "the bounties' innkeepers when exported")

-- The catalogue's own consistency: each Ash pick is an attack skill's, names an Ash some skill
-- carries (the kit is built from those), and every named stone says where it drops.
local carried = {}
for id = 1, #W.SKILLS do
    local s = W.SKILLS[id]
    if s.er_art then carried[s.er_art] = true end
    assert(s.name and s.desc and s.clip and s.groups, "skill " .. id .. " has its fields")
    if s.kind == "named" then
        assert(W.STONE_POOLS["skill:" .. id], s.name .. " has a stone pool")
    end
end
for id, art in pairs(W.SKILL_ARTS) do
    local s = W.SKILLS[id]
    assert(s and (s.mv or 0) > 0, "SKILL_ARTS " .. id .. " is an attack skill")
    assert(carried[art], "SKILL_ARTS " .. id .. ": Ash " .. art .. " is some skill's er_art")
    local clips = W.skill_clips(id)
    assert(clips == "Skill" .. art .. "," .. s.clip, clips)
end
-- er-skill-arts.py writes these Ashes as hitless poses (or dodges): an attack skill playing one
-- first would never send its SKILL_HIT, so it must borrow a hitting Ash (W.SKILL_ARTS).
local POSE_ARTS = {}
for _, a in ipairs({ 600, 601, 602, 603, 604, 605, 606, 650, 651, 652, 654, 700, 802, 850, 204, 216,
    218, 219, 226, 302, 501, 502, 503, 504, 505, 506, 507, 509, 4010, 4160, 4180, 4190, 5050,
    800, 801, 4130 }) do POSE_ARTS[a] = true end  -- 2000 and 2001 hit since the DLC pack (1851f581c)
for id = 1, #W.SKILLS do
    local s = W.SKILLS[id]
    local first = tonumber((W.skill_clips(id) or ""):match("^Skill(%d+)"))
    assert(not ((s.mv or 0) > 0 and first and POSE_ARTS[first] and not W.MISSILES[id]),
        s.name .. " plays the hitless Ash " .. tostring(first) .. " first")
end
assert(W.skill_clips(3) == W.SKILLS[3].clip, "a pose skill with no Ash keeps its brace")
assert(W.skill_clips(4) == "Skill651," .. W.SKILLS[4].clip, "War Cry plays its roar, else the brace")

print("weapon_skills_test: OK")
