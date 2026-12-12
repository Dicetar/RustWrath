-- Mock-world test for rustwrath_weapon_movesets.lua: the type rules, rolls, rows, the stone menu
-- and vendor listing. Run:
--   python run_lua_test.py weapon_movesets_test.lua ../rustwrath_weapon_movesets.lua
local LOG, EVENTS, ITEM_EVENTS, GOSSIP, SENT, VENDOR = {}, {}, {}, {}, {}, {}
function PrintInfo(s) LOG[#LOG + 1] = s end
function RegisterPlayerEvent(ev, fn) EVENTS[ev] = fn end
function RegisterItemEvent(entry, ev, fn) ITEM_EVENTS[entry .. ":" .. ev] = fn end
function RegisterPlayerGossipEvent(menu, ev, fn) GOSSIP[menu .. ":" .. ev] = fn end
function GetItemTemplate() return {} end
function CreateLuaEvent(fn) fn() end
function rw_native_send_row(player, table_name, id, fields)
    local f = {}
    for _, kv in ipairs(fields) do f[kv[1]] = tostring(kv[2]) end
    SENT[#SENT + 1] = { table = table_name, id = id, fields = f }
end
function VendorRemoveItem(entry, item) VENDOR[#VENDOR + 1] = "remove " .. entry .. " " .. item end
function AddVendorItem(entry, item) VENDOR[#VENDOR + 1] = "add " .. entry .. " " .. item end

local function result(rows)
    if not rows or #rows == 0 then return nil end
    local i = 1
    local q = {}
    q.GetUInt32 = function(_, c) return rows[i][c + 1] end
    q.GetString = function(_, c) return tostring(rows[i][c + 1]) end
    q.NextRow = function() i = i + 1; return i <= #rows end
    return q
end

local DELAY = { [100] = 1600, [101] = 2800, [102] = 3700, [103] = 2000 }
function WorldDBQuery(sql)
    local entry = sql:match("`delay` FROM `item_template` WHERE `entry` = (%d+)")
    if entry then return result({ { DELAY[tonumber(entry)] or 0 } }) end
    if sql:find("JOIN `creature`") then return result({ { 5001 }, { 5002 } }) end
    if sql:find("SELECT 1 FROM `item_template`") then return result({ { 1 } }) end
    if sql:find("SELECT `description`, `SellPrice` FROM `item_template`", 1, true) then return result({ { "Changes how a wielded weapon swings, and which moves it uses.", 12500 } }) end
    if sql:find("UPDATE `item_template` SET `description`") then STONE_UPDATED = sql end
    return nil
end
local APPLIED = {}
function rw_native_apply(t, entry) APPLIED[#APPLIED + 1] = t .. " " .. entry; return true end
local DB, CQ = {}, {}
function CharDBQuery(sql)
    CQ[#CQ + 1] = sql
    local guid = sql:match("WHERE t%.`item_guid` = (%d+)")
    if guid then
        local r = DB[tonumber(guid)]
        return r and result({ { r.item_guid, r.moveset, r.moves, r.origin, r.skill, r.attunement } })
    end
    if sql:find("`owner_guid` =") then
        local rows = {}
        for _, r in pairs(DB) do rows[#rows + 1] = { r.item_guid, r.moveset, r.moves, r.origin, r.skill, r.attunement } end
        return result(rows)
    end
    return nil
end
function CharDBExecute(sql)
    CQ[#CQ + 1] = sql
    local g, m, mv, o, s, a = sql:match("VALUES %((%d+), '([^']*)', '([^']*)', (%d+), (%d+), (%d+)%)")
    if g then
        DB[tonumber(g)] = { item_guid = tonumber(g), moveset = m, moves = mv, origin = tonumber(o),
            skill = tonumber(s), attunement = tonumber(a) }
    end
end

local fails = 0
local function check(cond, what)
    if not cond then fails = fails + 1; print("FAIL: " .. what) end
end

local function item(guid, entry, class, subclass, name, quality, invtype)
    return {
        GetGUIDLow = function() return guid end, GetEntry = function() return entry end,
        GetClass = function() return class end, GetSubClass = function() return subclass end,
        GetName = function() return name end, GetQuality = function() return quality end,
        GetInventoryType = function() return invtype or 13 end, IsBag = function() return false end,
    }
end

local BAG = {}
local STONES = 1
local MENU = {}
local player = {
    GetGUIDLow = function() return 7 end,
    GetItemByPos = function(_, bag, slot) return BAG[bag .. ":" .. slot] end,
    SendBroadcastMessage = function() end,
    GossipClearMenu = function() MENU = {} end,
    GossipMenuAddItem = function(_, icon, text, sender, intid) MENU[#MENU + 1] = { text = text, sender = sender, intid = intid } end,
    GossipSendMenu = function() end,
    GossipComplete = function() end,
    HasItem = function(_, entry, n) return STONES >= (n or 1) end,
    RemoveItem = function(_, entry, n) STONES = STONES - n end,
    AddItem = function() return true end,
}

dofile(arg[1])
local M = RUSTWRATH_WEAPON_MOVESETS

-- Load: the table, its columns, the orphan cleanup, the vendors.
local created, cleaned = false, false
for _, s in ipairs(CQ) do
    if s:find("CREATE TABLE IF NOT EXISTS `rw_weapon_traits`") and s:find("`skill`") and s:find("`attunement`") then created = true end
    if s:find("DELETE t FROM `rw_weapon_traits`") and s:find("IS NULL") then cleaned = true end
end
check(created, "table created with skill and attunement")
check(cleaned, "orphan rows deleted on load")
check(VENDOR[1] == "remove 5001 861000" and VENDOR[2] == "add 5001 861000" and #VENDOR == 4, "vendor removed before add")

-- Type rules.
local seq = function() return 1 end
check(M.pick_type("poles", "Glaive of Ruin", 3500, 1, 3, false) == "halberd", "glaive -> halberd")
check(M.pick_type("blades-1h", "Plain Sword", 1600, 1, 3, false) == "rapier", "fast blue 1h sword -> rapier")
check(M.pick_type("blades-1h", "Plain Sword", 2800, 1, 4, false) == "longsword", "slow 1h -> longsword")
check(M.pick_type("blunt-2h", "Big Thing", 3700, 1, 3, false) == "colossal-weapon", "slow 2h mace -> colossal")
check(M.pick_type("dagger", "Shiv", 1500, 1, 0, true) == "dagger", "dagger fixed")
check(M.pick_type("mace-1h", "Spiked Morning Star", 2000, 1, 1, false) == "flail", "morning star -> flail")
check(M.pick_type("mace-1h", "Cudgel", 2000, 1, 1, false) == "club", "mace -> club")
check(M.pick_type("blades-2h", "Iron Estoc", 3000, 1, 3, false) == "heavy-thrusting-sword", "2h estoc")
-- Keywords count at the start of a word only.
check(M.pick_type("poles", "Spiked Polearm", 3100, 1, 3, false) == "twinblade", "spiked is no pike (speed band)")
check(M.pick_type("poles", "Balanced Pole", 3100, 1, 3, false) == "twinblade", "balanced is no lance")
check(M.pick_type("poles", "Iron Pike", 3100, 1, 3, false) == "great-spear", "pike")
check(M.pick_type("poles", "Hunting Spears", 3700, 1, 3, false) == "short-spear", "plural spear")
check(M.pick_type("poles", "Double-bladed Staff", 3700, 1, 3, false) == "twinblade", "hyphenated keyword")
check(STONE_UPDATED and STONE_UPDATED:find("`SellPrice` = 0", 1, true), "a sellable stone from an earlier load is made unsellable")
check(APPLIED[1] == "item_template 861000", "updated stone reloaded live")
local key, origin = M.pick_type("poles", "Plain Pole", 0, 13, 3, false)
check(origin == 1 and key == M.pool("poles", "Plain Pole")[13 % 4 + 1], "stable entry pick")
local reaper_plain, reaper_scythe = false, false
for i = 1, 200 do
    local r = function(n) return (i % n) + 1 end
    if M.pick_type("poles", "Long Pole", 0, 1, 2, false, r) == "reaper" then reaper_plain = true end
    if M.pick_type("poles", "Harvest Scythe", 0, 1, 2, false, r) == "reaper" then reaper_scythe = true end
end
check(not reaper_plain, "no reaper for a plain green polearm")
check(reaper_scythe, "reaper in a scythe's pool")
local _, o2 = M.pick_type("blades-1h", "Rapier of X", 1600, 1, 4, true, seq)
check(o2 == 0, "crafted epic is random")
check(M.format_moves(M.parse_moves("Light2:Light4,Heavy1:Heavy2")) == "Light2:Light4,Heavy1:Heavy2", "moves round trip")

-- Login sweep: rolls once, sends rows (an empty-moveset row too), never rerolls.
rw_weapon_traits_on_roll.test = function(_, _, row) row.skill = 5 end
DB[900] = { item_guid = 900, moveset = "", moves = "", origin = 0, skill = 3, attunement = 0 }
BAG["255:15"] = item(501, 100, 2, 7, "Plain Sword", 3)
BAG["255:16"] = item(502, 103, 4, 0, "Glowing Orb", 3, 23)
BAG["255:23"] = item(900, 200, 12, 0, "Skill Stone", 2)
BAG["255:24"] = item(503, 300, 4, 1, "Cloth Robe", 2, 5)
EVENTS[3](3, player)
check(DB[501] and DB[501].moveset == "rapier" and DB[501].skill == 5, "main hand rolled with hook column")
check(DB[502] and DB[502].moveset == "torch", "orb is a torch")
check(DB[503] == nil, "armour not rolled")
check(DB[900].moveset == "", "empty-moveset row untouched")
local sent = {}
for _, s in ipairs(SENT) do sent[s.id] = s end
check(sent[501] and sent[501].fields.moveset == "rapier" and sent[501].fields.skill == "5", "row sent for the sword")
check(sent[900] and sent[900].fields.moveset == "" and sent[900].fields.skill == "3", "row sent for the skill stone")
local inserts = 0
for _, s in ipairs(CQ) do if s:find("REPLACE INTO") then inserts = inserts + 1 end end
EVENTS[3](3, player)
EVENTS[29](29, player, BAG["255:15"])
local inserts2 = 0
for _, s in ipairs(CQ) do if s:find("REPLACE INTO") then inserts2 = inserts2 + 1 end end
check(inserts == 2 and inserts2 == 2, "no reroll on second login or equip")

-- Crafted: random.
EVENTS[52](52, player, item(504, 100, 2, 7, "Rapier of Craft", 4))
check(DB[504] and DB[504].origin == 0, "crafted roll is random")
-- The core stores a craft before it says it was created: the store roll gives way.
local craft = item(508, 100, 2, 7, "Rapier of Order", 4)
EVENTS[53](53, player, craft)
check(DB[508] and DB[508].origin == 1, "stored blue rapier is fixed")
EVENTS[52](52, player, craft)
check(DB[508].origin == 0, "then crafted: rolled again at random")
-- A bought one (stored, never created) keeps its fixed roll.
local bought = item(509, 100, 2, 7, "Rapier of Order", 4)
EVENTS[53](53, player, bought)
check(DB[509].origin == 1, "bought blue keeps the fixed roll")
local purge_guarded = false
for _, s in ipairs(CQ) do
    if s:find("DELETE t FROM") and s:find("MAX%(`guid`%)") then purge_guarded = true end
end
check(purge_guarded, "purge spares guids above the highest saved one")

-- The stone: pick the main hand, change type, pick moves, confirm.
local function choose(sender, intid) GOSSIP[M.MENU_ID .. ":2"](2, player, player, sender, intid) end
local function find(pattern)
    for _, m in ipairs(MENU) do if m.text:find(pattern) then return m end end
end
ITEM_EVENTS["861000:2"](2, player)
check(find("Main hand: Plain Sword %(Rapier%)") ~= nil, "hand menu lists the main hand")
local h = find("Main hand")
choose(h.sender, h.intid)
local t = find("^Type: Rapier")
choose(t.sender, t.intid)
local u = find("Uchigatana")
choose(u.sender, u.intid)
local slot = find("^Light 2: Light 2")
choose(slot.sender, slot.intid)
local mv = find("Light 4")
choose(mv.sender, mv.intid)
local hv = find("^Heavy 1: Heavy 1")
choose(hv.sender, hv.intid)
local h2 = find("Heavy 2")
choose(h2.sender, h2.intid)
check(find("^Light 2: Light 4") and find("^Heavy 1: Heavy 2"), "slots show picks")
local before = #SENT
local c = find("^Confirm")
choose(c.sender, c.intid)
check(DB[501].moveset == "uchigatana" and DB[501].moves == "Light2:Light4,Heavy1:Heavy2" and DB[501].origin == 2,
    "stone saved type and picks")
check(STONES == 0, "one stone used")
check(#SENT == before + 1 and SENT[#SENT].fields.moves == "Light2:Light4,Heavy1:Heavy2", "row resent")

-- No stone, or the weapon moved: nothing changes.
ITEM_EVENTS["861000:2"](2, player)
choose(find("Main hand").sender, 15)
choose(find("^Confirm").sender, 0)
check(DB[501].moves == "Light2:Light4,Heavy1:Heavy2", "no stone: unchanged")
STONES = 1
ITEM_EVENTS["861000:2"](2, player)
choose(find("Main hand").sender, 15)
choose(find("^Confirm").sender, 0)
check(STONES == 1, "confirming no change keeps the stone")
ITEM_EVENTS["861000:2"](2, player)
choose(find("Main hand").sender, 15)
BAG["255:15"] = item(777, 100, 2, 7, "Other Sword", 3)
choose(find("^Confirm").sender, 0)
check(STONES == 1, "moved weapon: stone kept")

-- A staff: no heavy slots; a dagger: one type.
BAG["255:15"] = item(505, 101, 2, 10, "Oak Staff", 2)
ITEM_EVENTS["861000:2"](2, player)
choose(find("Main hand").sender, 15)
check(find("^Heavy 1") == nil and find("^Light 1") ~= nil, "staff has no heavy slots")
choose(find("^Cancel").sender, 0)
BAG["255:15"] = item(506, 102, 2, 15, "Shiv", 3)
ITEM_EVENTS["861000:2"](2, player)
choose(find("Main hand").sender, 15)
choose(find("^Type:").sender, 0)
local types = 0
for _, m in ipairs(MENU) do if m.sender == 2 then types = types + 1 end end
check(types == 1, "dagger offers one type")

-- An elite's stone with full bags says so instead of vanishing quietly.
local said, real_random = nil, math.random
player.AddItem = function() return nil end
player.SendBroadcastMessage = function(_, text) said = text end
math.random = function() return 0 end
EVENTS[7](7, player, { IsElite = function() return true end, GetGUID = function() return 1 end })
check(said and said:find("bags are full", 1, true), "full bags: the drop is announced")

-- A promoted creature drops one 10 % of the time, its escorts none (unless elite of their own).
local function drops(tier, roll)
    said = nil
    math.random = function() return roll end
    RUSTWRATH_SOULS_BOSSES = { promoted = {}, killed = function() return { tier = "rare", promoted = tier } end }
    EVENTS[7](7, player, { IsElite = function() return false end, GetGUID = function() return 1 end })
    RUSTWRATH_SOULS_BOSSES = nil
    return said ~= nil
end
check(drops("boss", 0.09) and drops("rare", 0.09), "a promoted creature's stone")
check(not drops("boss", 0.11), "never above 10 %")
check(not drops("minion", 0), "an escort drops no stone")
math.random = real_random

-- No weapon in either hand: the stone says what to do instead of an empty menu.
BAG["255:15"], BAG["255:16"], said = nil, nil, nil
M.open(player)
check(said and said:find("wield the weapon", 1, true), "no weapon: told to wield one")

if fails == 0 then
    print("weapon_movesets_test: all passed")
else
    error(fails .. " failed")
end
