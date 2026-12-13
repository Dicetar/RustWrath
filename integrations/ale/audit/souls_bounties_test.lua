-- Mock-world test for rustwrath_souls_bounties.lua: the board, postings, taking, arrival, pay,
-- a kill by another and expiry. Run:
--   python run_lua_test.py souls_bounties_test.lua ../rustwrath_souls_bounties.lua
local LOG, EVENTS, TICKS, ONCE, GO_GOSSIP, PL_GOSSIP = {}, {}, {}, {}, {}, {}
local NOW, CLOCK = 100000, 1000000
function PrintInfo(s) LOG[#LOG + 1] = s end
function GetCurrTime() return NOW end
os.time = function() return CLOCK end
function RegisterPlayerEvent(ev, fn) EVENTS["p" .. ev] = fn end
function RegisterServerEvent(ev, fn) EVENTS["s" .. ev] = fn end
function RegisterGameObjectGossipEvent(entry, ev, fn) GO_GOSSIP[entry .. ":" .. ev] = fn end
local GO_EVENTS = {}
function RegisterGameObjectEvent(entry, ev, fn) GO_EVENTS[entry .. ":" .. ev] = fn end
local WX = {}
function WorldDBExecute(sql) WX[#WX + 1] = sql end
function RegisterPlayerGossipEvent(menu, ev, fn) PL_GOSSIP[menu .. ":" .. ev] = fn end
function CreateLuaEvent(fn, ms, times)
    if times == 1 then ONCE[#ONCE + 1] = fn else TICKS[#TICKS + 1] = fn end
end

local function object(t)
    return setmetatable(t, { __index = function() return function() return nil end end })
end

-- A query result: rows of columns, read 0-based as ALE does.
local function result(rows)
    if #rows == 0 then return nil end
    local i = 1
    local q = {}
    local function col(c) return rows[i][c + 1] end
    q.GetUInt32 = function(_, c) return col(c) end
    q.GetInt32 = q.GetUInt32
    q.GetFloat = q.GetUInt32
    q.GetString = function(_, c) return tostring(col(c)) end
    q.NextRow = function() i = i + 1; return i <= #rows end
    q.GetRowCount = function() return #rows end
    return q
end
local WQ = {}
function WorldDBQuery(sql)
    WQ[#WQ + 1] = sql
    if sql:find("SELECT `guid`, `map`, `position_x`", 1, true) then
        -- Saved boards: the one sunk in Stormwind's planter, Ironforge's turned to the wall, and
        -- Kharanos's at its spot.
        return result({ { 5714552, 0, -8879.79, 650.96, 95.99, 5.070 }, { 5714555, 0, -4842.79, -879.07, 501.61, 1.649 },
            { 5714554, 0, -5603.59, -510.78, 401.57, 3.142 } })
    elseif sql:find("FROM `gameobject`") then
        return nil
    elseif sql:find("JOIN `creature_template`") and sql:find("BETWEEN 75 AND", 1, true) then
        return nil -- nothing of level 75+ on these maps
    elseif sql:find("JOIN `creature_template`") then
        return result({
            { 5001, 299, 500, 0, 0, 12, 87, "Kobold Tunneler", 20 },
            { 5002, 300, 600, 0, 0, 12, 0, "Gnoll Brute", 21 },
            { 5003, 301, -9400, 45, 0, 12, 0, "Too Close", 20 }, -- 53 yd from the Goldshire board
            { 5004, 302, 700, 0, 0, 12, 0, "Murloc Raider", 19 },
        })
    end
    return nil
end
local CQ = {}
function CharDBQuery(sql) CQ[#CQ + 1] = sql; return nil end
function CharDBExecute(sql) CQ[#CQ + 1] = sql end
local function charsql(pattern)
    for _, s in ipairs(CQ) do if s:find(pattern) then return s end end
end
local SPAWNS = {}
function PerformIngameSpawn(...) SPAWNS[#SPAWNS + 1] = { ... }; return object({}) end
local AREAS = { [12] = "Elwynn Forest", [87] = "Fargodeep Mine" }
function GetAreaName(id) return AREAS[id] end
function GetMapById() return object({ GetAreaId = function() return 0 end }) end

-- The player.
LEVEL, MENU_TEXT = 20, nil
local BROADCAST, MENU, POI, MONEY = {}, {}, {}, 0
local px = 0
local player = object({
    GetGUID = function() return 42 end, GetGUIDLow = function() return 42 end,
    GetLevel = function() return LEVEL end, GetMapId = function() return 0 end,
    IsAlive = function() return true end, IsInWorld = function() return true end,
    GetX = function() return px end, GetY = function() return 0 end, GetZ = function() return 0 end,
    SendBroadcastMessage = function(_, s) BROADCAST[#BROADCAST + 1] = s end,
    GossipClearMenu = function() MENU = {} end,
    GossipMenuAddItem = function(_, icon, text, sender, intid) MENU[#MENU + 1] = { text = text, intid = intid } end,
    GossipSendPOI = function(_, x, y, icon, flags, data, name) POI[#POI + 1] = { x = x, y = y, name = name } end,
    GossipSendMenu = function(_, text) MENU_TEXT = text end,
    ModifyMoney = function(_, c) MONEY = MONEY + c end,
})
player.GetDistance = function(_, u) return math.abs(px - u:GetX()) end
function GetPlayerGUID(low) return low end
function GetPlayerByGUID(g) if g == 42 then return player end end

local SOULS = false
RUSTWRATH_SOULS = { is_on = function(p) return p == player and SOULS end,
    players = function() return SOULS and { player } or {} end }
local PROMOTED, CATALYSTS = {}, {}
RUSTWRATH_SOULS_BOSSES = {
    promoted = {},
    promote = function(c, tier, opts)
        local p = { tier = tier, affixes = opts and opts.affixes }
        PROMOTED[#PROMOTED + 1] = { c = c, tier = tier, affixes = opts and opts.affixes }
        RUSTWRATH_SOULS_BOSSES.promoted[tostring(c:GetGUID())] = p
        return p
    end,
    roll_affixes = function() return { "burning" } end,
    give_catalyst = function(pl, rarity) CATALYSTS[#CATALYSTS + 1] = rarity end,
}

local function mob(guid, spawn, entry, x, name)
    local c = object({ alive = true, faction = 14 })
    c.GetGUID = function() return guid end
    c.GetDBTableGUIDLow = function() return spawn end
    c.GetEntry = function() return entry end
    c.GetName = function() return name end
    c.GetMapId = function() return 0 end
    c.GetX = function() return x end
    c.GetY = function() return 0 end
    c.GetZ = function() return 0 end
    c.IsAlive = function(self) return self.alive end
    c.IsInCombat = function() return false end
    c.GetFaction = function(self) return self.faction end
    return c
end
local NEAR = {}
player.GetCreaturesInRange = function() return NEAR end

dofile(arg and arg[1] or "rustwrath_souls_bounties.lua")
local B = RUSTWRATH_SOULS_BOUNTIES
local K = B.K
local board = object({ GetMapId = function() return 0 end, GetX = function() return 3 end,
    GetY = function() return 0 end, GetZ = function() return 0 end, GetEntry = function() return K.BOARD_ENTRY end })
local hello = GO_GOSSIP[K.BOARD_ENTRY .. ":1"]
local select = PL_GOSSIP[K.MENU .. ":2"]
local function choose(intid) select(2, player, player, 0, intid) end
local function item(pattern)
    for _, it in ipairs(MENU) do if it.text:find(pattern) then return it end end
end

-- 1. A board at each hand-picked spot outside the inns, saved so a reload adds no second one.
TICKS[1]()
assert(#SPAWNS == 12 and #K.BOARD_SPOTS == 12, "a board per town: " .. #SPAWNS)
local goldshire
for _, s in ipairs(SPAWNS) do if s[3] == 0 and math.abs(s[5] - -9453.03) < 0.01 then goldshire = s end end
assert(goldshire and goldshire[2] == K.BOARD_ENTRY and math.abs(goldshire[6] - 45.32) < 0.01 and goldshire[9] == true,
    "Goldshire's board at its spot, saved")
assert(goldshire[7] == 56.89, "on the measured floor")
assert(B.BOARD_SPOTS == K.BOARD_SPOTS, "spots exported")
-- Saved boards at no spot (moved, sunk or turned another way) are deleted from the world DB, one at
-- its spot stays; the template is fixed.
local deleted, fixed = {}, false
for _, s in ipairs(WX) do
    local low = s:match("DELETE FROM `gameobject` WHERE `guid` = (%d+) AND `id` = 254")
    if low then deleted[#deleted + 1] = low end
    if s:find("UPDATE `gameobject_template_addon`", 1, true) and s:find("`faction` = 0", 1, true) then fixed = true end
end
assert(table.concat(deleted, ",") == "5714552,5714555" and fixed, "old boards deleted, template fixed")
-- Live: a board at its spot loses the interact-condition flag (why it did nothing when clicked); one
-- anywhere else (still standing inside an inn) leaves the world and the DB. Each object once.
local update = GO_EVENTS[K.BOARD_ENTRY .. ":1"]
local function live_board(guid, x, y, z, o_)
    local o = object({ flags = 4, faction = 84, removed = false, checks = 0 })
    o.GetGUID = function() return guid end
    o.GetMapId = function() return 0 end
    o.GetX = function() return x end
    o.GetY = function() return y end
    o.GetZ = function() return z end
    o.GetO = function() return o_ end
    o.HasFlag = function(self, i, f) self.checks = self.checks + 1; return i == 9 and self.flags % (2 * f) >= f end
    o.RemoveFlag = function(self, i, f) if i == 9 then self.flags = self.flags - f end end
    o.GetUInt32Value = function(self, i) if i == 15 then return self.faction end end
    o.SetUInt32Value = function(self, i, v) if i == 15 then self.faction = v end end
    o.RemoveFromWorld = function(self, del) self.removed = del end
    return o
end
local good = live_board(9101, -9453.03, 45.32, 56.89, 1.405)
local stray = live_board(9102, -9462.7, 16.2 + 3, 56.89, 1.405)
local sunk = live_board(9103, -9453.03, 45.32, 56.44, 1.405)
local turned = live_board(9104, -4842.79, -879.07, 501.66, 1.649)
update(1, good, 50)
update(1, stray, 50)
update(1, sunk, 50)
update(1, turned, 50)
assert(good.flags == 0 and good.faction == 0 and good.removed == false, "the board outside is usable")
assert(stray.removed == true, "the board inside the inn is removed with its row")
assert(sunk.removed == true and turned.removed == true, "so are a sunk one and one facing the wall")
update(1, good, 50)
assert(good.checks == 1, "each object is looked at once")

-- 2. Out of Souls mode the board offers nothing.
hello(1, player, board)
assert(item("Souls path") and not item("Wanted") and MENU_TEXT == 7274, "no postings outside Souls; the board's own header")

-- 3. In Souls mode: three postings, none near the board, each with its place and reward.
SOULS = true
hello(1, player, board)
local wanted = 0
for _, it in ipairs(MENU) do if it.text:find("^Wanted") then wanted = wanted + 1 end end
assert(wanted == 3, "three postings: " .. wanted)
assert(not item("Too Close"), "nothing within 150 yd of a board")
local kobold = item("Kobold Tunneler")
assert(kobold and kobold.text:find("Elwynn Forest, near Fargodeep Mine") and kobold.text:find("Reward:"),
    "place and reward: " .. tostring(kobold and kobold.text))
assert(kobold.text:find("burning"), "the affix is posted")

-- 4. Taking: a saved row and a map marker; two at most.
choose(kobold.intid)
assert(charsql("INSERT INTO `rw_souls_bounty`"), "held bounty saved")
assert(POI[#POI] and POI[#POI].name == "Wanted: Kobold Tunneler" and POI[#POI].x == 500, "map marker")
hello(1, player, board)
assert(not item("Kobold Tunneler"), "a held bounty is not offered again")
choose(item("Gnoll Brute").intid)
hello(1, player, board)
choose(item("Murloc Raider").intid)
assert(BROADCAST[#BROADCAST]:find("two bounties"), "a third is refused")
local held = B.held[42]
assert(held[5001] and held[5002] and not held[5004], "two held")

-- 5. Arrival: only in Souls mode, promoted once with the posted tier and affixes.
local kob = mob(9001, 5001, 299, 500, "Kobold Tunneler")
NEAR = { kob }
px = 470
SOULS = false
TICKS[1]()
assert(#PROMOTED == 0, "no promotion outside Souls")
SOULS = true
-- A quarry whose faction turned friendly (not one of the hostile factions postings use) stays plain.
kob.faction = 35
TICKS[1]()
assert(#PROMOTED == 0, "a friendly quarry is not promoted")
kob.faction = 14
TICKS[1]()
assert(#PROMOTED == 1 and PROMOTED[1].tier == held[5001].tier and PROMOTED[1].affixes[1] == "burning",
    "promoted as posted")
assert(BROADCAST[#BROADCAST]:find("Your quarry is here"), "told")
TICKS[1]()
assert(#PROMOTED == 1, "promoted once")

-- 6. The kill with the holder near: paid level^2 x the tier's rate, a catalyst, the row deleted.
local tier = held[5001].tier
kob.alive = false
px = 450 -- 50 yd: a holder who lands the blow from long range is paid all the same
EVENTS.p7(7, player, kob)
px = 470
assert(MONEY == 20 * 20 * K.GOLD[tier], "paid " .. MONEY)
assert(CATALYSTS[1] == "rare", "a rare catalyst")
assert(charsql("DELETE FROM `rw_souls_bounty` WHERE `player` = 42 AND `spawn` = 5001"), "row deleted")
assert(not held[5001], "bounty cleared")
hello(1, player, board)
assert(not item("Kobold Tunneler"), "a paid posting is not offered again")

-- 6b. A kill before the quarry was promoted pays nothing; the bounty stands.
local early = mob(9003, 5002, 300, 600, "Gnoll Brute")
px = 590
MONEY = 0
early.alive = false
EVENTS.p7(7, player, early)
assert(MONEY == 0 and held[5002] and BROADCAST[#BROADCAST]:find("not your quarry yet"), "unpromoted kill unpaid")

-- 7. Slain by another with no holder near: told, cleared, unpaid.
local gnoll = mob(9002, 5002, 300, 600, "Gnoll Brute")
local stranger = object({ GetGUID = function() return 77 end })
RUSTWRATH_SOULS_BOSSES.promoted["9002"] = { tier = "elite", bounty = 5002 }
px = 5000
MONEY = 0
gnoll.alive = false
EVENTS.p7(7, stranger, gnoll)
assert(BROADCAST[#BROADCAST]:find("slain by another") and MONEY == 0 and not held[5002], "slain by another")

-- 8. A bounty held past 24 h is dropped at login.
px = 0
hello(1, player, board)
choose(item("Murloc Raider").intid)
assert(held[5004], "taken")
CLOCK = CLOCK + K.HOLD_S + 1
EVENTS.p3(3, player)
assert(not held[5004] and BROADCAST[#BROADCAST]:find("expired"), "expired at login")

-- 9. Leads (the stone-lore NPC): the stone column is added, a lead is an elite of the stone's
-- creature types on the player's map, held outside the two-bounty cap, one at a time, paid in the stone.
assert(charsql("ALTER TABLE `rw_souls_bounty` ADD COLUMN `stone` varchar%(16%) NOT NULL DEFAULT ''"),
    "guarded stone column")
assert(type(B.post_lead) == "function", "post_lead exported")
local GIVEN_STONES = {}
-- The bags are full: deliver_named_stone mails the stone (weapon_skills_test covers the mailing).
local MAILED = 0
RUSTWRATH_WEAPON_SKILLS = {
    give_named_stone = function() error("pay must use deliver_named_stone") end,
    deliver_named_stone = function(pl, kind, id)
        GIVEN_STONES[#GIVEN_STONES + 1] = { kind = kind, id = id }
        MAILED = MAILED + 1
        return "mail"
    end,
}
assert(B.BOARD_INNKEEPERS == K.BOARD_INNKEEPERS, "the innkeepers are exported")
for i = #WQ, 1, -1 do WQ[i] = nil end
local ok, why = B.post_lead(player, { types = { 1 }, stone = "skill:9" })
assert(ok, "lead posted: " .. tostring(why))
local typed
for _, s in ipairs(WQ) do
    if s:find("JOIN `creature_template`", 1, true) then typed = s end
end
assert(typed and typed:find("ct.`type` IN (1)", 1, true) and typed:find("c.`map` = 0", 1, true), tostring(typed))
-- the kobold was paid recently: the gnoll is the lead, an elite with its affixes
local lead = held[5002]
assert(lead and lead.stone == "skill:9" and lead.tier == "elite" and lead.affixes[1] == "burning", "lead held")
local saved
for _, s in ipairs(CQ) do if s:find("INSERT INTO `rw_souls_bounty`", 1, true) and s:find("'skill:9'", 1, true) then saved = s end end
assert(saved and saved:find("`stone`", 1, true), "the lead's stone is saved")
local ok2, why2 = B.post_lead(player, { types = { 7 }, stone = "attunement:6" })
assert(not ok2 and why2, "a second lead is refused")
-- leads sit outside the two-bounty cap
NOW = NOW + K.REFRESH_MS + 1
hello(1, player, board)
choose(item("Kobold Tunneler").intid)
hello(1, player, board)
choose(item("Murloc Raider").intid)
assert(held[5001] and held[5004] and held[5002], "two bounties and a lead")
-- paying the lead gives the stone, no gold and no catalyst
local gnoll2 = mob(9010, 5002, 300, 600, "Gnoll Brute")
RUSTWRATH_SOULS_BOSSES.promoted["9010"] = { tier = "elite", bounty = 5002 }
px = 600
MONEY = 0
local cats = #CATALYSTS
gnoll2.alive = false
EVENTS.p7(7, player, gnoll2)
assert(#GIVEN_STONES == 1 and GIVEN_STONES[1].kind == "skill" and GIVEN_STONES[1].id == 9, "the stone is given")
assert(MONEY == 0 and #CATALYSTS == cats and not held[5002], "no gold, no catalyst, cleared")
assert(MAILED == 1 and BROADCAST[#BROADCAST]:find("by mail", 1, true), "full bags: exactly one stone, by mail")
-- with the lead paid, a new one can be posted
NOW = NOW + K.REFRESH_MS + 1
local ok3 = B.post_lead(player, { types = { 1 }, stone = "attunement:9" })
assert(ok3, "a new lead after the first is paid")

-- 10. A promoted quarry that roamed out of sight is not "not returned yet"; a truly absent one is.
for k in pairs(RUSTWRATH_SOULS_BOSSES.promoted) do RUSTWRATH_SOULS_BOSSES.promoted[k] = nil end
RUSTWRATH_SOULS_BOSSES.promoted["9020"] = { tier = "elite", bounty = 5001 }
NEAR = {}
px = 500
local told = #BROADCAST
TICKS[1]()
for i = told + 1, #BROADCAST do assert(not BROADCAST[i]:find("not returned"), "roamed quarry: " .. BROADCAST[i]) end
RUSTWRATH_SOULS_BOSSES.promoted["9020"] = nil
TICKS[1]()
assert(BROADCAST[#BROADCAST]:find("not returned"), "an absent quarry is told")

-- 11. Expiry while playing: the next map-marker refresh drops a bounty past 24 h, no relog needed.
CLOCK = CLOCK + K.HOLD_S + 1
NOW = NOW + K.POI_EVERY_MS + 1
TICKS[1]()
assert(not held[5001] and not held[5004], "expired in play")
local expired = 0
for _, s in ipairs(BROADCAST) do if s:find("Kobold Tunneler has expired") then expired = expired + 1 end end
assert(expired == 1, "told once: " .. expired)

-- 12. A board with nothing for the player's level says so; an empty bounty page says so.
for low in pairs(B.held) do for spawn in pairs(B.held[low]) do B.held[low][spawn] = nil end end
LEVEL = 80
hello(1, player, board)
assert(item("No quarry here suits your strength") and not item("^Wanted"), "an empty board says so")
assert(MENU_TEXT == 7274, "the board's header")
choose(item("Your bounties").intid)
assert(item("You hold no bounties"), "an empty bounty page says so")
LEVEL = 20

-- 13. A pet or totem killing blow (PLAYER_EVENT_ON_PET_KILL 58) pays like the owner's own.
assert(EVENTS.p58 and EVENTS.p58 == EVENTS.p7, "pet and totem kills pay")

print("souls_bounties_test: ok")
