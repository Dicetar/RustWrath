-- Mock-world test for rustwrath_nightfall.lua: the rules, opening, arrival, the meter, the Nightlord,
-- the cache, deaths, abandoning, a reload and the Sigil hooks. Run:
--   python run_lua_test.py nightfall_test.lua ../rustwrath_nightfall.lua
local LOG, EVENTS, TICKS, ONCE, GO_GOSSIP, PL_GOSSIP = {}, {}, {}, {}, {}, {}
local NOW = 100000
function PrintInfo(s) LOG[#LOG + 1] = s end
function GetCurrTime() return NOW end
function RegisterPlayerEvent(ev, fn) EVENTS["p" .. ev] = fn end
function RegisterServerEvent(ev, fn) EVENTS["s" .. ev] = fn end
function RegisterGameObjectGossipEvent(entry, ev, fn) GO_GOSSIP[entry .. ":" .. ev] = fn end
function RegisterPlayerGossipEvent(menu, ev, fn) PL_GOSSIP[menu .. ":" .. ev] = fn end
function CreateLuaEvent(fn, ms, times)
    if times == 1 then ONCE[#ONCE + 1] = fn else TICKS[#TICKS + 1] = fn end
end
local function run_once()
    local list = ONCE
    ONCE = {}
    for _, fn in ipairs(list) do fn() end
end

local function result(rows)
    if not rows or #rows == 0 then return nil end
    local i = 1
    local q = {}
    local function col(c) return rows[i][c + 1] end
    q.GetUInt32 = function(_, c) return col(c) end
    q.GetFloat = q.GetUInt32
    q.GetString = function(_, c) return tostring(col(c)) end
    q.NextRow = function() i = i + 1; return i <= #rows end
    return q
end
local BEST, RUNROWS, CX = {}, {}, {}
function CharDBQuery(sql)
    if sql:find("FROM `rw_nightfall_run`") then
        return result(RUNROWS)
    end
    local g = sql:match("`guid` = (%d+)")
    if g and BEST[tonumber(g)] then
        return result({ { BEST[tonumber(g)] } })
    end
    return nil
end
function CharDBExecute(sql) CX[#CX + 1] = sql end
local function cx(pattern)
    for _, s in ipairs(CX) do if s:find(pattern) then return s end end
end
local ITEM_ROWS = {} -- entry -> { quality, required level, gear, conditional }
local TEMPLATE_LEVEL = 15
function WorldDBQuery(sql)
    local item = sql:match("FROM `item_template` WHERE `entry` = (%d+)")
    if item then
        return ITEM_ROWS[tonumber(item)] and result({ ITEM_ROWS[tonumber(item)] }) or nil
    elseif sql:find("SELECT `maxlevel`") then
        return result({ { TEMPLATE_LEVEL } })
    elseif sql:find("creature_classlevelstats") then
        return result({ { sql:find("`level` = 15") and 100 or 1000 } })
    end
    if sql:find("FROM `gameobject` WHERE `id`") then
        -- Goldshire's crystal is saved at its spot; every other spot is empty
        return sql:find("%-9452") and result({ { 78 } }) or nil
    elseif sql:find("areatrigger_teleport") then
        return result({ { 500, 600, 10, 1 } })
    end
    return nil
end
function GetItemTemplate() return true end
local MAILS = {}
function SendMail(...) MAILS[#MAILS + 1] = { ... } end
local SPAWNED_GO = {}
local WDX = {}
function WorldDBExecute(sql) WDX[#WDX + 1] = sql end
local REMOVED = {}
local function make_go(guid, map, x, y, z)
    return { guid = guid, map = map, x = x, y = y, z = z,
        GetGUIDLow = function(s) return s.guid end, GetMapId = function(s) return s.map end,
        GetX = function(s) return s.x end, GetY = function(s) return s.y end, GetZ = function(s) return s.z end,
        SetScale = function(s, v) s.scale = v end,
        GetGameObjectsInRange = function(s) return s.around or {} end,
        RemoveFromWorld = function(s, db) REMOVED[#REMOVED + 1] = { s.guid, db } end }
end
local SPAWN_FAILS, NEIGHBOUR = {}, nil
function PerformIngameSpawn(kind, entry, map, instance, x, y, z, o, save)
    if SPAWN_FAILS[x] then return nil end
    SPAWNED_GO[#SPAWNED_GO + 1] = { kind, entry, map, instance, x, y, z, o, save }
    local go = make_go(500 + #SPAWNED_GO, map, x, y, z)
    if #SPAWNED_GO == 1 and NEIGHBOUR then go.around = { go, NEIGHBOUR } end
    return go
end

-- Creatures: the world's alive and dead lists, as GetCreaturesInRange sees them.
local ALIVE, DEAD, WORLD = {}, {}, {}
local function make_creature(guid, entry, level, opts)
    opts = opts or {}
    local c = { guid = guid, entry = entry, level = level, max = 1000, health = 1000, alive = true,
        boss = opts.boss, rank = opts.rank or 1, combat = false }
    setmetatable(c, { __index = {
        GetGUID = function(s) return s.guid end, GetEntry = function(s) return s.entry end,
        GetLevel = function(s) return s.level end, GetName = function(s) return "Mob" .. s.entry end,
        IsAlive = function(s) return s.alive end, IsInCombat = function(s) return s.combat end,
        GetMaxHealth = function(s) return s.max end, SetMaxHealth = function(s, v) s.max = v end,
        GetHealth = function(s) return s.health end, SetHealth = function(s, v) s.health = v end,
        IsDungeonBoss = function(s) return s.boss == true end, IsWorldBoss = function() return false end,
        GetRank = function(s) return s.rank end, GetCreatureType = function() return 7 end,
        GetNPCFlags = function() return 0 end,
        DespawnOrUnsummon = function(s) s.despawned = true end,
        SetLevel = function(s, v) s.level = v; s.leveled = (s.leveled or 0) + 1 end,
        GetMapId = function(s) return s.map end, GetInstanceId = function(s) return s.inst end,
        GetLoot = function(s) return s.loot end,
    } })
    WORLD[guid] = c
    return c
end
local function kill(c)
    c.alive = false
    for i, a in ipairs(ALIVE) do if a == c then table.remove(ALIVE, i) break end end
    DEAD[#DEAD + 1] = c
end
function GetMapById() return { GetWorldObject = function(_, g) return WORLD[g] end } end

-- Players.
local PLAYERS = {}
local SPAWNS = {}
local NEXT_GUID = 9000
local function make_player(low, opts)
    opts = opts or {}
    local p = { low = low, guid = 1000 + low, map = 0, inst = 0, x = opts.x or 0, y = 0, z = 0,
        alive = true, money = 1000000, items = {}, msgs = {}, tele = {}, unbinds = {}, level = opts.level or 30,
        bot = opts.bot, health = 500, maxh = 1000, gm = opts.gm, instance_for = opts.instance or 7 }
    setmetatable(p, { __index = {
        GetGUID = function(s) return s.guid end, GetGUIDLow = function(s) return s.low end,
        GetName = function(s) return "P" .. s.low end, GetLevel = function(s) return s.level end,
        GetMapId = function(s) return s.map end, GetInstanceId = function(s) return s.inst end,
        GetX = function(s) return s.x end, GetY = function(s) return s.y end, GetZ = function(s) return s.z end,
        GetO = function() return 0 end, IsInWorld = function() return true end,
        IsAlive = function(s) return s.alive end, IsBot = function(s) return s.bot == true end,
        IsGM = function(s) return s.gm == true end, IsInCombat = function(s) return s.combat == true end,
        GetGameObjectsInRange = function(s) return s.near_go or {} end,
        GetDistance = function(s, o) return math.abs(s.x - o.x) end,
        SendBroadcastMessage = function(s, t) s.msgs[#s.msgs + 1] = t end,
        SendAreaTriggerMessage = function() end,
        GetCoinage = function(s) return s.money end, ModifyMoney = function(s, c) s.money = s.money + c end,
        HasItem = function(s, e, n) return (s.items[e] or 0) >= (n or 1) end,
        RemoveItem = function(s, e, n) s.items[e] = (s.items[e] or 0) - n end,
        GetItemCount = function(s, e) return s.items[e] or 0 end,
        AddItem = function(s, e, n)
            if s.full then return nil end
            s.items[e] = (s.items[e] or 0) + n
            return {}
        end,
        UnbindInstance = function(s, map) s.unbinds[#s.unbinds + 1] = map end,
        SetGameMaster = function(s, on) s.gm = on; s.gm_flips = (s.gm_flips or 0) + 1 end,
        GetDifficulty = function(s, raid) assert(raid == false, "dungeon difficulty"); return s.heroic and 1 or 0 end,
        Teleport = function(s, map, x, y, z)
            if s.tele_error then error("teleport broke") end
            -- the server's access check: only a game master passes a shut dungeon
            if map ~= 0 and (s.shut or (s.needs_key and not s.gm)) then return false end
            s.tele[#s.tele + 1] = { map, x, y, z }
            s.map, s.x, s.y, s.z = map, x, y, z
            s.inst = map == 0 and 0 or s.instance_for
            return true
        end,
        ResurrectPlayer = function(s, pct) s.alive = true; s.rezzed = pct end,
        GetMaxHealth = function(s) return s.maxh end, GetHealth = function(s) return s.health end,
        SetHealth = function(s, v) s.health = v end,
        GetGroup = function(s) return s.group end,
        GetRelativePoint = function(s, d) return s.x + d, s.y, s.z end,
        GetCreaturesInRange = function(_, _, _, _, dead)
            local src = dead == 2 and DEAD or ALIVE
            local out = {}
            for i, c in ipairs(src) do out[i] = c end
            return out
        end,
        SpawnCreature = function(s, entry, x, y, z, o, kind)
            NEXT_GUID = NEXT_GUID + 1
            local c = make_creature(NEXT_GUID, entry, 30, { rank = 0 })
            ALIVE[#ALIVE + 1] = c
            SPAWNS[#SPAWNS + 1] = { entry = entry, kind = kind, c = c }
            return c
        end,
        GossipClearMenu = function(s) s.menu = {} end,
        GossipMenuAddItem = function(s, _, text, _, intid) s.menu[#s.menu + 1] = { text = text, intid = intid } end,
        GossipSendMenu = function() end, GossipComplete = function() end,
    } })
    PLAYERS[p.guid] = p
    return p
end
function GetPlayerByGUID(g) return PLAYERS[g] end
function GetPlayersInWorld()
    local out = {}
    for _, p in pairs(PLAYERS) do out[#out + 1] = p end
    return out
end

-- The other scripts.
local MODS, PROMOTES = {}, {}
RUSTWRATH_SOULS = {
    is_on = function(p) return true end,
    modify = function(u, name, v) MODS[#MODS + 1] = { u = u, name = name, v = v } ; return true end,
    mod = function() return nil end,
}
local KILLED = {}
RUSTWRATH_SOULS_BOSSES = {
    K = { AFFIX_ORDER = { "burning", "frozen", "storm", "vampiric", "warded" } },
    promoted = {},
    killed = function(ck) return KILLED[ck] end,
    promote = function(c, t, o) PROMOTES[#PROMOTES + 1] = { c = c, t = t, o = o } end,
    give_catalyst = function(p, r) p.cats = (p.cats or 0) + 1 end,
    give_gear = function(p, k, r, n, _, level) p.gear, p.gear_level = n, level end,
    random_gear = function(level, quality) return quality < 4 and 9000 + quality or nil end,
}
RustWrathCharms = { give_charm = function(p, kind) p.charm = kind; return true end }

-- A scripted random.
local RANDOM = {}
local real_random = math.random
math.random = function(a, b)
    if #RANDOM > 0 then
        local v = table.remove(RANDOM, 1)
        if a == nil then return v end
        return a + math.floor(v * ((b or a) - a + 0.999))
    end
    if a == nil then return real_random() end
    return real_random(a, b)
end

-- A run cut short before this load: its Sigil comes back by mail.
RUNROWS = { { 77, 4, "sigil", 0 } }
dofile(arg and arg[1] or "rustwrath_nightfall.lua")
RUNROWS = {}
local N = RUSTWRATH_NIGHTFALL
local K = N.K
assert(#MAILS == 1 and MAILS[1][3] == 77 and MAILS[1][9] == K.SIGIL, "a cut-short run's Sigil is mailed back")
assert(cx("DELETE FROM `rw_nightfall_run`$"), "the cut-short rows are cleared")
assert(LOG[#LOG]:find("1 cut%-short runs refunded"), LOG[#LOG])

-- 1. The rules.
local c, b = N.counts(1); assert(c == 1 and b == 1, "counts(1)")
c, b = N.counts(3); assert(c == 2 and b == 1, "counts(3)")
c, b = N.counts(12); assert(c == 4 and b == 3, "counts(12)")
c, b = N.counts(20); assert(c == 4 and b == 3, "counts(20)")
for tier = 1, 15 do
    local m = N.roll_modifiers(tier)
    local seen = {}
    for _, k in ipairs(m.curses) do assert(not seen[k], "a curse twice"); seen[k] = true end
    for _, k in ipairs(m.blessings) do assert(not seen[k], "a blessing twice"); seen[k] = true end
    local cc, bb = N.counts(tier)
    assert(#m.curses == cc and #m.blessings == bb, "rolled counts at tier " .. tier)
end
assert(math.abs(N.multiplier(10, 4, true) - 2.6) < 1e-9, "multiplier beaten")
assert(math.abs(N.multiplier(10, 4, false) - 1.56) < 1e-9, "multiplier missed")
local nb, beat = N.climb(3, 3, 400000, 900000); assert(nb == 5 and beat, "fast clear climbs 2")
nb, beat = N.climb(3, 3, 600000, 900000); assert(nb == 4 and beat, "clear climbs 1")
nb, beat = N.climb(5, 2, 1000000, 900000); assert(nb == 5 and not beat, "missed: no climb")
nb = N.climb(9, 2, 100000, 900000); assert(nb == 9, "never falls")
-- The draw: half of the player's level, half any other, never the last one, always one on Heroic.
for _, level in ipairs({ 11, 20, 45, 80 }) do
    local near, last = 0, nil
    for i = 1, 400 do
        local heroic = i % 2 == 0
        local d = N.pick_dungeon(level, nil, heroic, last)
        assert(d.map ~= last, "never twice in a row")
        assert(not heroic or d.map < K.FIRST_HEROIC_MAP, "Heroic: one without a Heroic mode")
        if not heroic and N.in_band(d, level) then near = near + 1 end
        last = d.map
    end
    -- At 11 one dungeon fits, and it never comes twice in a row: fewer than half.
    assert(near > (level == 11 and 30 or 65) and near < 135, "about half at level " .. level .. ": " .. near)
end
for _ = 1, 50 do assert(not N.in_band(N.pick_dungeon(80, nil, true), 80), "Heroic at 80: a far-off one") end
assert(N.gear_affixes(20) == 5 and N.nightlord_affixes(1) == 1, "caps")
local f = N.mod_factors({ curses = { "heavy_night" }, blessings = { "ember_heart", "steady_feet" } })
assert(math.abs(f.regen - 0.875) < 1e-9 and math.abs(f.poise - 1.3) < 1e-9, "modifier factors")

-- 2. The crystals: at the twelve measured spots exactly (their z is the real floor, not grounded
-- again), every other crystal removed, and a spawn that fails or is missing says so in the log.
local LOG = {}
local quiet = PrintInfo
PrintInfo = function(t) LOG[#LOG + 1] = t end
local function logged(text)
    local n = 0
    for _, t in ipairs(LOG) do if t:find(text, 1, true) then n = n + 1 end end
    return n
end
assert(WDX[1]:find("UPDATE `gameobject_template` SET `size` = 0.6 WHERE `entry` = 180601"), "template size")
assert(#K.OBELISK_SPOTS == 12, "twelve spots")
local undercity = K.OBELISK_SPOTS[12]
SPAWN_FAILS[undercity.x] = true
NEIGHBOUR = make_go(77, 0, -8887.28, 648.16, 95.99) -- the one buried in Stormwind's planter
run_once()
TICKS[1]()
assert(#SPAWNED_GO == 10, "one is saved and one fails: " .. #SPAWNED_GO)
local first, spot = SPAWNED_GO[1], K.OBELISK_SPOTS[1]
assert(first[2] == K.OBELISK and first[5] == spot.x and first[6] == spot.y and first[7] == spot.z and first[9],
    "Stormwind's at its exact spot, saved")
assert(#REMOVED == 1 and REMOVED[1][1] == 77 and REMOVED[1][2] == true, "the buried one goes with its row")
assert(logged("RIFT CRYSTAL NOT PLACED at the Undercity") == 1, "a failed spawn is logged")
NOW = NOW + K.OBELISK_RETRY_MS
TICKS[1]()
assert(logged("RIFT CRYSTAL NOT PLACED") == 1, "logged once")
SPAWN_FAILS = {}
NOW = NOW + K.OBELISK_RETRY_MS
TICKS[1]()
assert(#SPAWNED_GO == 11, "tried again and placed")

local looker = make_player(90)
local gold = K.OBELISK_SPOTS[2]
looker.map, looker.x, looker.y = 0, gold.x + 10, gold.y
NOW = NOW + K.OBELISK_RETRY_MS
TICKS[1]()
assert(logged("RIFT CRYSTAL MISSING at Goldshire") == 1, "a saved crystal the world lacks is logged")
local placed = make_go(600, 0, gold.x, gold.y, gold.z)
local sunk = make_go(79, 0, gold.x, gold.y, gold.z - 2)
looker.near_go = { sunk, placed }
NOW = NOW + K.OBELISK_RETRY_MS
TICKS[1]()
assert(placed.scale == 0.6, "the placed crystal is at its size")
assert(#REMOVED == 2 and REMOVED[2][1] == 79, "one at the right place but sunk is removed")
looker.near_go = nil

-- .nightfall marks the nearest crystal on the map; on a continent with none it only says where.
local POI
looker.GossipSendPOI = function(_, ...) POI = { ... } end
EVENTS.p42(42, looker, "nightfall")
assert(POI and POI[1] == gold.x and POI[2] == gold.y and POI[3] == 6 and POI[4] == 99, "the way is marked")
assert(looker.msgs[#looker.msgs]:find("Goldshire, 10 yards away", 1, true), looker.msgs[#looker.msgs])
POI = nil
looker.map = 571
EVENTS.p42(42, looker, "nightfall")
assert(POI == nil and looker.msgs[#looker.msgs]:find("outside the inns", 1, true), "no crystal on this map")
PrintInfo = quiet

-- 3. Refusals.
local opener = make_player(1, { level = 20 })
assert(N.min_level() == 11, "the level floor: " .. N.min_level())
local young = make_player(31, { level = 8 })
local _, why_young = N.open(young, { tier = 1, curses = {}, blessings = {} })
assert(why_young and why_young:find("level 11"), "too young: " .. tostring(why_young))
opener.combat = true
local _, why_fight = N.open(opener, { tier = 1, curses = {}, blessings = {} })
assert(why_fight == "not while you fight", "in combat: " .. tostring(why_fight))
opener.combat = nil
BEST[1] = 3
local offer = { tier = 4, curses = { "heavy_night" }, blessings = { "long_night" } }
local run, why = N.open(opener, offer)
assert(not run and why:find("beyond you"), "above the best tier")
offer.tier = 2
run, why = N.open(opener, offer)
assert(not run and why:find("Sigil"), "a Sigil is needed")
opener.map = 36
run, why = N.open(opener, { tier = 1, curses = {}, blessings = {} })
assert(not run and why:find("inside a dungeon"), "not from inside a dungeon")
opener.map = 0

-- 4. Opening with a party: a bot in reach comes, a friend far away does not.
local bot = make_player(2, { level = 20, bot = true, x = 10 })
local far = make_player(3, { level = 20, x = 200 })
local group = { GetMembers = function() return { opener, bot, far } end,
    GetLeaderGUID = function() return opener:GetGUID() end }
opener.group, bot.group, far.group = group, group, group
group.IsLFGGroup = function() return true end
local _, why = N.open(opener, { tier = 1, curses = {}, blessings = {} })
assert(why and why:find("Dungeon Finder"), "a Dungeon Finder group is refused: " .. tostring(why))
group.IsLFGGroup = function() return false end
opener.items[K.SIGIL] = 1
run = assert(N.open(opener, offer))
assert(opener.items[K.SIGIL] == 0, "the Sigil is spent")
assert(run.members[2] and run.members[2].bot and not run.members[3], "the bot in reach comes, the far one not")
assert(opener.unbinds[1] == run.map and bot.unbinds[1] == run.map, "saves cleared")
assert(#opener.tele == 1 and opener.map == run.map, "the opener goes first")
assert(#bot.tele == 0, "the rest wait for the opener")
assert(cx("REPLACE INTO `rw_nightfall_run`.*'sigil'"), "the run row")
run2, why = N.open(opener, offer)
assert(not run2 and why:find("already"), "one run at a time")

-- 5. Arrival keys the run by the opener's copy; the rest follow; the rules are set.
TICKS[1]()
local rk = run.map .. ":7"
assert(N.runs[rk] == run and run.state == "running", "keyed by the opener's copy")
assert(#bot.tele == 1 and bot.map == run.map, "the bot follows")
assert(N.rules[rk] and math.abs(N.rules[rk].health_mult - 1.12) < 1e-9, "health rule for tier 2")
assert(math.abs(N.damage[rk] - 1.08) < 1e-9, "damage rule for tier 2")
assert(opener.msgs[#opener.msgs]:find("Night falls"), "told")

-- 6. Creatures are scaled; the curse and blessing set the player's modifiers.
local mob = make_creature(501, 300, 22)
ALIVE[#ALIVE + 1] = mob
NOW = NOW + 2000
TICKS[1]()
assert(mob.max == 1120 and N.base_health[tostring(mob.guid)] == 1000, "scaled once, base kept")
TICKS[1]()
assert(mob.max == 1120, "not twice")
local regen
for _, m in ipairs(MODS) do if m.u == opener and m.name == "regen" then regen = m.v end end
assert(regen == 70, "Heavy Night: regen 70 % (" .. tostring(regen) .. ")")
-- AutoBalance gives the creature a new pool when the party changes: the tier applies to it again.
mob.max, mob.health = 2000, 2000
TICKS[1]()
assert(mob.max == 2240 and N.base_health[tostring(mob.guid)] == 2000, "rescaled from AutoBalance's pool: " .. mob.max)
mob.combat = true
mob.max = 3000
TICKS[1]()
assert(mob.max == 3000, "not mid-fight")
mob.combat = false
mob.max, mob.health = 1000, 1000
TICKS[1]()
assert(mob.max == 1120, "back to the first pool")

-- 7. The meter: an elite corpse is worth 10; a dungeon boss 15; at 100 the Nightlord rises.
for i = 1, 8 do
    local m = make_creature(600 + i, 310, 23)
    KILLED[tostring(m.guid)] = { promoted = "elite" }
    kill(m)
end
NOW = NOW + 2000
TICKS[1]()
assert(run.meter == 80, "eight Dread: " .. run.meter)
assert(not run.nightlord, "not yet")
local boss = make_creature(700, 320, 25, { boss = true, rank = 3 })
kill(boss)
kill(mob)
NOW = NOW + 2000
TICKS[1]()
assert(run.meter == 96, "a dungeon boss and a common one: " .. run.meter)
local m2 = make_creature(701, 330, 24)
kill(m2)
local m3 = make_creature(702, 330, 24)
kill(m3)
local m4 = make_creature(703, 330, 24)
kill(m4)
local m5 = make_creature(704, 330, 24)
kill(m5)
NOW = NOW + 2000
TICKS[1]()
assert(run.meter == 100 and run.nightlord, "the Nightlord rises at 100")
assert(SPAWNS[1].entry == 330, "the highest-level slain entry that was no dungeon boss: " .. SPAWNS[1].entry)
local pr = PROMOTES[#PROMOTES]
assert(pr.t == "boss" and pr.o.no_roam and #pr.o.affixes == 1, "a staying Tyrant with tier 2's affixes")
assert(math.abs(pr.o.health_mult - 0.6 * 1.12) < 1e-9, "the Nightlord's health: " .. pr.o.health_mult)
TICKS[1]()
assert(#SPAWNS == 1, "only one Nightlord")

local lord_dummy = make_creature(999, 1, 1)
-- 8. A death: 30 s on the timer, back at the entrance after 10 s at half health.
opener.alive = false
NOW = NOW + 2000
TICKS[1]()
assert(run.penalty == 30000, "the death penalty")
NOW = NOW + 10000
TICKS[1]()
assert(opener.alive and opener.rezzed == 0.5, "raised at half health (a fraction)")
assert(opener.tele[#opener.tele][2] == 500, "at the entrance")

-- 8b. A ghost released at once is still brought back; a bot's death costs no time.
EVENTS.p8(8, lord_dummy, opener)
opener.alive = false
opener.map = 0 -- released: the graveyard is outside
NOW = NOW + 2000
TICKS[1]()
assert(run.penalty == 60000, "the kill event counts the death: " .. run.penalty)
NOW = NOW + 10000
TICKS[1]()
assert(opener.alive and opener.map == run.map, "the ghost is raised and brought back in")
bot.alive = false
NOW = NOW + 2000
TICKS[1]()
assert(run.penalty == 60000, "a bot's death costs no time")
NOW = NOW + 10000
TICKS[1]()
assert(bot.alive and bot.map == run.map, "the bot is raised too")

-- 9. The Nightlord falls while the opener lies dead in the dungeon: still paid and climbs; the bot
-- gets nothing.
opener.alive = false
NOW = NOW + 2000
TICKS[1]()
local lord = SPAWNS[1].c
kill(lord)
NOW = NOW + 2000
TICKS[1]()
assert(run.state == "done", "done")
assert(opener.items[K.SIGIL] == 1, "a Sigil in the cache")
assert(opener.gear == N.gear_affixes(2) and opener.charm and (opener.cats or 0) >= 2, "the cache")
assert((bot.items[K.SIGIL] or 0) == 0 and not bot.gear, "the bot gets nothing")
assert(cx("INSERT INTO `rw_nightfall` .*VALUES %(1, 4,"), "a fast clear: best tier 2 -> 4")
local cache_line
for _, m in ipairs(opener.msgs) do if m:find("The Nightfall Cache: ") then cache_line = m end end
assert(cache_line and cache_line:find(" and a Nightfall Sigil%.") and not cache_line:find(", and"),
    "the cache names what it gave: " .. tostring(cache_line))
NOW = NOW + 10000
TICKS[1]()
assert(opener.alive, "raised after the clear")
assert(cx("DELETE FROM `rw_nightfall_run` WHERE `opener` = 1"), "the run row is cleared")

-- 10. A minute later everyone is home and the world is as it was.
NOW = NOW + 60000
TICKS[1]()
assert(run.state == "over" and opener.map == 0 and bot.map == 0, "back at the crystal")
assert(not N.runs[rk] and not N.rules[rk] and not N.damage[rk], "the rules are gone")
assert(not N.member_of[1] and not N.member_of[2], "free to go again")

-- 10b. A member who left and died elsewhere is not dragged into a dungeon.
local wanderer = make_player(40, { level = 30 })
local rw_ = assert(N.open(wanderer, { tier = 1, curses = {}, blessings = {} }))
TICKS[1]()
wanderer.map = 0
wanderer.alive = false
local tele = #wanderer.tele
NOW = NOW + 2000
TICKS[1]()
NOW = NOW + 12000
TICKS[1]()
assert(not wanderer.alive and #wanderer.tele == tele, "not raised into the dungeon")
N.end_run(rw_)
assert(not wanderer.alive and #wanderer.tele == tele, "nor raised when that run ends")

-- 10c. A ghost of the run released outside when the run ends is raised and taken back.
local late = make_player(41, { level = 30 })
local rl = assert(N.open(late, { tier = 1, curses = {}, blessings = {} }))
TICKS[1]()
late.alive = false
NOW = NOW + 2000
TICKS[1]()
assert(rl.dead[41], "the death is seen in the dungeon")
late.map = 0
local tl = #late.tele
N.end_run(rl)
assert(late.alive and #late.tele == tl + 1, "raised and sent back")

-- 11. Two runs at once stay apart; one empty for two minutes is abandoned.
ALIVE, DEAD = {}, {}
local a = make_player(11, { level = 70, instance = 21 })
local b2 = make_player(12, { level = 70, instance = 22 })
local ra = assert(N.open(a, { tier = 1, curses = {}, blessings = {} }))
local rb = assert(N.open(b2, { tier = 1, curses = {}, blessings = {} }))
assert(a.money < 1000000, "tier 1 costs gold")
TICKS[1]()
assert(ra.instance == 21 and rb.instance == 22 and ra ~= rb, "two copies")
local corpse = make_creature(801, 400, 70)
kill(corpse)
b2.map = 0 -- b2 leaves; only a sees the corpse
NOW = NOW + 2000
TICKS[1]()
assert(ra.meter == 1 and rb.meter == 0, "kills count for their own run")
NOW = NOW + K.ABANDON_MS + 2000
TICKS[1]()
assert(rb.state == "over" and ra.state == "running", "the empty run is abandoned")

-- 12. A reload: everyone goes back, the run's row stays for the next load to refund.
local before = #CX
EVENTS.s16(16)
assert(ra.state == "over" and a.map == 0, "a reload sends them back")
for i = before + 1, #CX do
    assert(not CX[i]:find("DELETE FROM `rw_nightfall_run` WHERE `opener` = 11"), "the row is kept for the refund")
end

-- 13. Sigil drops and the bounty's Sigil; never to a bot.
local killer = make_player(20)
-- A bot's kill: its group's leader, a real player on the same map, keeps the Sigil.
local leaderp = make_player(21)
local helper = make_player(22, { bot = true })
local g2 = { GetMembers = function() return { leaderp, helper } end, GetLeaderGUID = function() return leaderp:GetGUID() end }
leaderp.group, helper.group = g2, g2
RANDOM = { 0.01 }
N.on_promoted_kill(helper, "elite")
assert(leaderp.items[K.SIGIL] == 1 and (helper.items[K.SIGIL] or 0) == 0, "a bot's Sigil goes to its leader")
RANDOM = { 0.02 }
N.on_promoted_kill(killer, "elite")
assert(killer.items[K.SIGIL] == 1, "Dread at 0.02 drops")
RANDOM = { 0.04 }
N.on_promoted_kill(killer, "elite")
assert(killer.items[K.SIGIL] == 1, "Dread at 0.04 does not")
RANDOM = { 0.1 }
N.on_promoted_kill(killer, "boss")
assert(killer.items[K.SIGIL] == 2, "Tyrant at 0.1 drops")
bot.group = nil
N.on_promoted_kill(bot, "boss")
N.on_bounty_paid(bot)
assert((bot.items[K.SIGIL] or 0) == 0, "no Sigil for a bot")
N.on_bounty_paid(killer)
assert(killer.items[K.SIGIL] == 3, "a Sigil per bounty")
killer.full = true
N.on_bounty_paid(killer)
assert(MAILS[#MAILS][9] == K.SIGIL, "full bags: by mail")

-- 14. The menu: tier 1 and the unlocked tiers; the confirm page shows the roll.
local shopper = make_player(30, { level = 40 })
BEST[30] = 3
GO_GOSSIP[K.OBELISK .. ":1"](1, shopper, {})
local opens = 0
for _, it in ipairs(shopper.menu) do if it.intid > K.OPEN then opens = opens + 1 end end
assert(opens == 3, "tiers 1, 3 and 2 offered: " .. opens)
PL_GOSSIP[K.MENU .. ":2"](2, shopper, nil, nil, K.OPEN + 3)
local function page(p)
    local out = {}
    for _, it in ipairs(p.menu) do out[#out + 1] = it.text end
    return table.concat(out, "|")
end
local function pick(p, intid) PL_GOSSIP[K.MENU .. ":2"](2, p, nil, nil, intid) end
local function place(p) return page(p):match("The rift leads to: ([^.]+)%.") end
local confirm = false
for _, it in ipairs(shopper.menu) do if it.intid == K.PAGE_CONFIRM then confirm = true end end
assert(confirm, "a confirm page")
local first_page, first_place = page(shopper), place(shopper)
assert(first_place, "the place is named before confirming: " .. first_page)
for _ = 1, 10 do
    pick(shopper, K.PAGE_BACK)
    GO_GOSSIP[K.OBELISK .. ":1"](1, shopper, {})
    pick(shopper, K.OPEN + 3)
    assert(page(shopper) == first_page, "asking again rolls nothing new")
end
pick(shopper, K.OPEN + 2)
assert(place(shopper) == first_place, "the same place at another tier")
-- No Sigil: refused, and the offer stands.
pick(shopper, K.PAGE_CONFIRM)
assert(shopper.map == 0, "not in")
pick(shopper, K.OPEN + 3)
assert(page(shopper) == first_page, "a refusal rolls nothing new")
-- Heroic while the page is open: the other place is shown before anything is paid.
shopper.items[K.SIGIL] = 1
shopper.heroic = true
local heroic_place
for _ = 1, 3 do
    shopper.heroic = true
    pick(shopper, K.PAGE_CONFIRM)
    heroic_place = heroic_place or place(shopper)
    assert(shopper.map == 0 and shopper.items[K.SIGIL] == 1 and place(shopper) == heroic_place, "shown, not paid")
    shopper.heroic = nil
    pick(shopper, K.PAGE_CONFIRM)
    assert(shopper.map == 0 and page(shopper) == first_page, "and back again")
end
pick(shopper, K.PAGE_CONFIRM)
assert(shopper.map ~= 0 and shopper.items[K.SIGIL] == 0, "in")
assert(N.offer(shopper, 3).dungeon.name ~= first_place, "a used offer is gone, and the next place is another")
local kept = N.offer(shopper, 3)
assert(N.offer(shopper, 3) == kept, "kept")
EVENTS.p4(4, shopper)
assert(N.offer(shopper, 3) ~= kept, "a logout forgets it")
EVENTS.p42(42, shopper, "nightfall leave")
shopper.map = 0

-- 15. The way in. Requirements never stop a run, and the game-master flag never stays on.
local T1 = { tier = 1, curses = {}, blessings = {} }
local LOG2 = {}
local quiet2 = PrintInfo
PrintInfo = function(t) LOG2[#LOG2 + 1] = t end
local function said(list, text)
    for _, t in ipairs(list) do if t:find(text, 1, true) then return true end end
    return false
end
local k1, k2, k3 = make_player(40, { level = 70, instance = 40 }), make_player(41, { level = 70, instance = 40, bot = true }),
    make_player(42, { level = 70, instance = 40, bot = true })
k1.needs_key, k2.needs_key, k3.shut = true, true, true
local kg = { GetMembers = function() return { k1, k2, k3 } end, GetLeaderGUID = function() return k1:GetGUID() end }
k1.group, k2.group, k3.group = kg, kg, kg
local rk1 = assert(N.open(k1, T1))
assert(k1.map == rk1.map and k1.gm == false and k1.gm_flips == 2, "in without the key, the flag off again")
assert(said(k1.msgs, "The rift takes you to " .. rk1.dungeon), "told at once")
TICKS[1]()
assert(k2.map == rk1.map and k2.gm == false, "a bot without the key follows, the flag off again")
assert(k3.map == 0 and k3.gm == false and not rk1.members[42], "one the server refuses stays out of the run")
assert(said(k1.msgs, "P42 could not follow") and said(LOG2, "TELEPORT REFUSED: P42"), "told and logged")
-- Raised at the door from outside: the same bypass.
k2.map, k2.alive = 0, true
EVENTS.p42(42, k1, "nightfall leave")
assert(k1.map == 0 and N.runs[rk1.map .. ":40"] == nil, "abandoned")

-- Refused for any other reason: the price back at once, nobody moved, no row left behind.
for _, how in ipairs({ "shut", "tele_error" }) do
    local s = make_player(how == "shut" and 43 or 44, { level = 70 })
    s[how] = true
    local money, rows = s.money, #CX
    local got, reason = N.open(s, T1)
    assert(got == nil and reason == nil and s.money == money, how .. ": the gold is back at once")
    assert(#s.tele == 0 and s.gm == false, how .. ": not moved, the flag off")
    assert(said(s.msgs, "Its price comes back"), how .. ": told")
    for i = rows + 1, #CX do assert(not CX[i]:find("REPLACE"), "no row to refund twice") end
    s[how] = nil
    assert(N.open(s, T1), how .. ": free to try again")
    s.map = 0
    EVENTS.p42(42, s, "nightfall leave")
    assert(s.money == money, "turned back: refunded")
end
assert(said(LOG2, "run of 43 refunded") and said(LOG2, "teleport broke"), "each refund and refusal is logged")
local sg = make_player(45, { level = 70 })
sg.shut, sg.items[K.SIGIL] = true, 1
BEST[45] = 2
N.open(sg, { tier = 2, curses = {}, blessings = {} })
assert(sg.items[K.SIGIL] == 1, "the Sigil is back at once")

-- A game master keeps the flag.
local boss = make_player(46, { level = 70, gm = true, instance = 46 })
assert(N.open(boss, T1))
assert(boss.gm == true and not boss.gm_flips, "a game master's own flag is left alone")
EVENTS.p42(42, boss, "nightfall leave")

-- The loading screen: out of the world is not "left".
local slow = make_player(47, { level = 70, instance = 47 })
local rs = assert(N.open(slow, T1))
local find_player = GetPlayerByGUID
GetPlayerByGUID = function(g) if g == slow.guid then return nil end return find_player(g) end
NOW = NOW + K.ARRIVE_GIVE_UP_MS + 5000
TICKS[1]()
assert(rs.state == "pending", "still loading")
GetPlayerByGUID = find_player
TICKS[1]()
assert(rs.state == "running", "in")
EVENTS.p42(42, slow, "nightfall leave")

-- Heroic: only a dungeon without a Heroic mode gives a Normal copy, and there is always one.
local h70 = make_player(48, { level = 70, instance = 48 })
h70.heroic = true
GO_GOSSIP[K.OBELISK .. ":1"](1, h70, {})
assert(page(h70):find("Open tier 1", 1, true), "tiers are offered on Heroic at 70")
local rh = assert(N.open(h70, { tier = 1, curses = {}, blessings = {}, dungeon = K.DUNGEONS[#K.DUNGEONS] }))
assert(rh.map < K.FIRST_HEROIC_MAP, "a place with a Heroic mode is drawn again")
PrintInfo = quiet2

-- 16. A far-off dungeon: the creatures scaling skips, and the loot.
local function gm_open(low, level, map, opts)
    local p = make_player(low, { level = level, gm = true, instance = low })
    EVENTS.p42(42, p, "nightfall open 1 " .. map)
    TICKS[1]()
    local r = assert(N.runs[map .. ":" .. low], "open at map " .. map)
    return p, r
end
-- The mock has one creature list for every map, so no earlier run may still be ticking.
for _, list in ipairs({ N.runs, N.pending }) do
    for _, r in pairs(list) do N.end_run(r) end
end
local away, keeper = make_creature(7001, 40446, 80), make_creature(7002, 4625, 15)
ALIVE[#ALIVE + 1] = away
local p62, r62 = gm_open(60, 62, 547)
assert(away.despawned, "the level 80 guest is sent away at 62")
assert(N.loot_level(r62) == nil, "62 in the Slave Pens: its own loot")
away.despawned = nil
EVENTS.p42(42, p62, "nightfall leave")
ALIVE[#ALIVE + 1] = keeper
local p80, r80 = gm_open(61, 80, 47)
assert(not away.despawned, "not at 80")
assert(keeper.level == 80 and keeper.leveled == 1 and keeper.max >= 10000, "raised with its health: " .. keeper.max)
local raised = keeper.max
TICKS[1]()
assert(keeper.leveled == 1 and keeper.max == raised, "once")
assert(N.loot_level(r80) == 80, "80 in Razorfen Kraul: loot for 80")
table.remove(ALIVE) table.remove(ALIVE)

-- { quality, required level, gear, conditional }
ITEM_ROWS = { [1] = { 2, 22, 1, 0 }, [2] = { 1, 0, 0, 0 }, [3] = { 3, 25, 1, 0 }, [4] = { 3, 78, 1, 0 },
    [5] = { 1, 0, 0, 1 }, [6] = { 4, 30, 1, 0 }, [7] = { 2, 20, 0, 0 } }
local CORPSE = 7100
local function corpse(run, list, quest, money)
    CORPSE = CORPSE + 1
    local c = make_creature(CORPSE, 500, 80)
    c.map, c.inst, c.alive = run.map, run.instance, false
    local l = { items = {}, money = money or 900, left = #list + 1 }
    for i, it in ipairs(list) do l.items[i] = { id = it[1], count = it[2] or 1 } end
    setmetatable(l, { __index = {
        GetItems = function(s)
            local out = {}
            for i, it in ipairs(s.items) do out[i] = { id = it.id, count = it.count, is_looted = false } end
            return out
        end,
        GetQuestItems = function() return quest or {} end,
        GetMoney = function(s) return s.money end, SetMoney = function(s, m) s.money = m end,
        GetUnlootedCount = function(s) return s.left end, SetUnlootedCount = function(s, n) s.left = n end,
        RemoveItem = function(s, id)
            for i = #s.items, 1, -1 do if s.items[i].id == id then table.remove(s.items, i) end end
        end,
        AddItem = function(s, id, n, _, _, _, _, stack)
            assert(stack == false, "never stacked")
            s.items[#s.items + 1] = { id = id, count = n }
            s.left = s.left + 1
        end,
    } })
    c.loot = l
    EVENTS.p7(7, p80, c)
    local out = {}
    for i, it in ipairs(l.items) do out[i] = it.id .. "x" .. it.count end
    return table.concat(out, " "), l, c
end
local text, l, dead = corpse(r80, { { 2, 3 }, { 1 }, { 7 }, { 3 }, { 2, 4 }, { 4 } })
assert(text == "2x3 1x1 7x1 3x1 2x4 4x1", "a cloth pile on both sides can't be moved: " .. text)
text, l, dead = corpse(r80, { { 7 }, { 1 }, { 2, 3 }, { 3 }, { 4 }, { 2, 4 } })
assert(text == "7x1 9002x1 2x3 9003x1 4x1 2x4", "swapped in place, all else as it was: " .. text)
assert(l.left == 7, "as many left to loot: " .. l.left)
assert(l.money == math.floor(900 * (80 / 15) ^ 2), "coins for 80: " .. l.money)
EVENTS.p58(58, p80, dead)
assert(l.money == math.floor(900 * (80 / 15) ^ 2) and N.fit_corpse(dead) == 80, "once per corpse")
assert(corpse(r80, { { 1 }, { 5 }, { 3 } }) == "1x1 5x1 9003x1", "gear before a conditional drop stays")
assert(corpse(r80, { { 1 }, { 1 } }) == "9002x1 9002x1", "two of a kind")
assert(corpse(r80, { { 1 }, { 3 } }, { { id = 1 } }) == "1x1 9003x1", "quest loot of the same kind is safe")
assert(corpse(r80, { { 6 }, { 1 } }) == "6x1 9002x1", "no fitting piece: the old one stays")
local _, poor = corpse(r80, {}, nil, 0)
assert(poor.money == 0, "no coins stay none")
EVENTS.p42(42, p80, "nightfall leave")
assert(corpse(r80, { { 1 } }) == "1x1", "no run, no change")
local _, rin = gm_open(62, 30, 47)
local same, sl = corpse(rin, { { 1 } })
assert(same == "1x1" and sl.money == 900, "in the band nothing changes")
-- The cache: gear for the player's level only far from it.
for _, case in ipairs({ { 63, 80, 47, 80 }, { 64, 30, 47, nil } }) do
    local p, r = gm_open(case[1], case[2], case[3])
    N.finish(r, make_creature(7300 + case[1], 500, 80), NOW)
    assert(p.gear and p.gear_level == case[4], "cache gear level at " .. case[2] .. ": " .. tostring(p.gear_level))
end

print("nightfall_test: ok")
