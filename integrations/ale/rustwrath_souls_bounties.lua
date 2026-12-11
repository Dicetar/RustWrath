--[[
RustWrath Souls: bounties from a wanted board in towns. ALE (Eluna) Lua 5.2, live: no core rebuild,
no client build. Design: docs/architecture/promoted-creatures-batch-2.md (section 4).

A wanted board stands outside the inn of the capitals and starter towns (K.BOARD_SPOTS). A player in Souls mode
reads up to three postings for their level: a creature spawn somewhere on the board's map, with the
tier (elite or boss) and affixes it will have. Taking one (two at most, 24 h each) puts a marker on
the map. When the holder comes near, the creature is promoted as posted (rustwrath_souls_bosses.lua
does the promoting); killing it with a holder near pays gold and catalysts.

The board is the stock gameobject 254 ("Wanted: Chok'Sul", the wanted-board model; no quests and no
spawns in the stock world), spawned once with save, so it needs no restart and a reload adds no
second one. Held bounties are kept in the character DB (`rw_souls_bounty`).

Leads: `RUSTWRATH_SOULS_BOUNTIES.post_lead(player, { types = {...}, stone = "skill:9" })` (called by
the stone-lore NPC in rustwrath_weapon_skills.lua) takes an elite posting of those creature types on
the player's map as a held bounty with `stone` set. One lead at a time, outside the two-bounty cap;
its kill pays the named stone instead of gold and catalysts.

Needs rustwrath_souls.lua and rustwrath_souls_bosses.lua in the same folder.
Install: copy into the server's `run\lua_scripts`.
]]

local K = {
    TRACE = true,
    BOARD_ENTRY = 254,
    -- The towns, by their innkeeper: Stormwind, Goldshire, Kharanos, Ironforge, Dolanaar, Darnassus,
    -- Orgrimmar, Razor Hill, Bloodhoof Village, Thunder Bluff, Brill, Undercity.
    BOARD_INNKEEPERS = { 6740, 295, 1247, 5111, 6735, 6736, 6929, 6928, 6747, 6746, 5688, 6741 },
    -- Each board stands outside its inn, hand-picked (2026-12-10): 3 yd to the right of the town's
    -- mailbox by the inn (Darnassus: Sentinel Kyra Starsong's post; Undercity: the guardian's post
    -- on the inn's level; Dolanaar: outside the inn's northwest door), facing the way the anchor
    -- faces. Cromi (Dungeon Finder) and Nightfall's rift crystal stand further along the same line;
    -- their spots ride along so those scripts can read them.
    BOARD_SPOTS = {
        { innkeeper = 6740, map = 0, x = -8879.79, y = 650.96, z = 95.99, o = 5.070,
            cromi = { x = -8883.07, y = 649.73 }, crystal = { x = -8887.28, y = 648.16 } },
        { innkeeper = 295, map = 0, x = -9453.03, y = 45.32, z = 56.44, o = 1.405,
            cromi = { x = -9449.58, y = 44.75 }, crystal = { x = -9445.14, y = 44.00 } },
        { innkeeper = 1247, map = 0, x = -5603.59, y = -510.78, z = 401.57, o = 3.142,
            cromi = { x = -5603.59, y = -507.28 }, crystal = { x = -5603.59, y = -502.78 } },
        { innkeeper = 5111, map = 0, x = -4842.79, y = -879.07, z = 501.61, o = 1.649,
            cromi = { x = -4839.30, y = -878.79 }, crystal = { x = -4834.81, y = -878.44 } },
        { innkeeper = 6735, map = 1, x = 10116.50, y = 2234.00, z = 1328.00, o = 5.604,
            cromi = { x = 10114.30, y = 2231.28 }, crystal = { x = 10111.48, y = 2227.77 } },
        { innkeeper = 6736, map = 1, x = 9809.47, y = 960.79, z = 1308.87, o = 5.690,
            cromi = { x = 9807.52, y = 957.89 }, crystal = { x = 9805.00, y = 954.16 } },
        { innkeeper = 6929, map = 1, x = 1655.94, y = -4435.33, z = 17.48, o = 5.585,
            cromi = { x = 1653.69, y = -4438.01 }, crystal = { x = 1650.80, y = -4441.46 } },
        { innkeeper = 6928, map = 1, x = 324.99, y = -4708.42, z = 14.68, o = 1.038,
            cromi = { x = 328.01, y = -4710.20 }, crystal = { x = 331.89, y = -4712.49 } },
        { innkeeper = 6747, map = 1, x = -2336.85, y = -364.47, z = -8.53, o = 2.670,
            cromi = { x = -2335.26, y = -361.35 }, crystal = { x = -2333.21, y = -357.34 } },
        { innkeeper = 6746, map = 1, x = -1266.31, y = 44.50, z = 127.54, o = 4.730,
            cromi = { x = -1269.81, y = 44.44 }, crystal = { x = -1274.31, y = 44.36 } },
        { innkeeper = 5688, map = 0, x = 2239.08, y = 257.45, z = 34.01, o = 2.967,
            cromi = { x = 2239.69, y = 260.90 }, crystal = { x = 2240.47, y = 265.33 } },
        { innkeeper = 6741, map = 0, x = 1617.95, y = 195.16, z = -43.02, o = 3.630,
            cromi = { x = 1616.31, y = 198.25 }, crystal = { x = 1614.20, y = 202.22 } },
    },
    BOARD_SAME_YARDS = 6,
    -- The first boards (saved spawns 3 yd in front of each innkeeper, inside the inns): taken out of
    -- the world and the world DB at load.
    OLD_BOARD_GUIDS = { 5714468, 5714469, 5714470, 5714471, 5714472, 5714473, 5714474, 5714475, 5714476,
        5714477, 5714478, 5714479 },
    -- Stock 254 is flagged GO_FLAG_INTERACT_COND (4: the client will not use it without a quest
    -- condition) under faction 84. Cleared on every live board and in its template (for the next start).
    GAMEOBJECT_FLAGS = 9,
    GAMEOBJECT_FACTION = 15,
    GO_FLAG_INTERACT_COND = 4,
    -- The player gossip menu the board's pages are sent as (alchemy's bargains use 858950).
    MENU = 858951,
    -- The gossip header: stock npc_text 7274, "Jobs/Lost & Found/Wanted:".
    NPC_TEXT = 7274,
    GOSSIP_EVENT_ON_HELLO = 1,
    GOSSIP_EVENT_ON_SELECT = 2,
    GAMEOBJECT_EVENT_ON_AIUPDATE = 1,
    -- Postings: per board and 5-level band, refreshed every REFRESH_MS. A target is a spawn of a
    -- plain hostile creature on the board's map, LEVEL_BELOW..LEVEL_ABOVE around the band, at
    -- least MIN_BOARD_YARDS from any board; a camp (CAMP_MIN of its kind within CAMP_YARDS) first.
    POSTINGS = 3,
    BAND = 5,
    LEVEL_BELOW = 1,
    LEVEL_ABOVE = 2,
    REFRESH_MS = 2 * 3600 * 1000,
    CANDIDATES = 60,
    MIN_BOARD_YARDS = 150,
    CAMP_YARDS = 15,
    CAMP_MIN = 3,
    -- Creature factions taken as hostile wildlife and monsters (faction templates).
    HOSTILE_FACTIONS = { 7, 14, 16, 18, 21, 22, 38, 44, 48, 49, 73, 90, 91, 310, 514 },
    TIER_ODDS = { elite = 0.7, boss = 0.3 },
    TIER_LABEL = { elite = "Dread", boss = "Tyrant" },
    -- Holding.
    HOLD_MAX = 2,
    HOLD_S = 24 * 3600,
    SCAN_MS = 2000,
    POI_EVERY_MS = 5 * 60 * 1000,
    ARRIVE_YARDS = 60,
    LOOK_YARDS = 80,
    DEAD_TELL_MS = 60000,
    -- Pay: level^2 x GOLD copper, a rare catalyst, and for a boss a BOSS_LEGENDARY legendary one.
    PAY_YARDS = 40,
    GOLD = { elite = 4, boss = 10 },
    BOSS_LEGENDARY = 0.5,
    -- Events.
    PLAYER_EVENT_ON_LOGIN = 3,
    PLAYER_EVENT_ON_KILL_CREATURE = 7,
    -- A pet's or totem's killing blow fires this one instead (owner, killed), not 7.
    PLAYER_EVENT_ON_PET_KILL = 58,
    PLAYER_EVENT_ON_MAP_CHANGE = 28,
    SPAWN_TYPE_GAMEOBJECT = 2,
    -- Gossip intids.
    PAGE_CLOSE = 0,
    PAGE_NOTHING = 1,
    PAGE_HELD = 2,
    TAKE = 100,
    ABANDON = 300,
}

local boards = {}   -- { map, x, y, z, o, spawned }
local postings = {} -- "<board>:<band>" -> { until_at, list }
local held = {}     -- player low guid -> spawn id -> bounty
local by_spawn = {} -- spawn id -> player low guid -> true
local open = {}     -- player low guid -> the postings last shown
local poi_at = {}   -- player low guid -> when its map marker is next sent
local done = {}     -- player low guid -> spawn id -> until when a paid posting is not offered again

local function done_recently(low, spawn)
    local until_at = done[low] and done[low][spawn]
    return until_at ~= nil and GetCurrTime() < until_at
end

local function trace(...)
    if K.TRACE then
        PrintInfo("[souls bounties] " .. string.format(...))
    end
end

local function now_ms()
    return GetCurrTime()
end

local function bosses()
    return RUSTWRATH_SOULS_BOSSES
end

local function souls_on(player)
    local S = RUSTWRATH_SOULS
    return S and type(S.is_on) == "function" and S.is_on(player)
end

local function souls_players()
    local S = RUSTWRATH_SOULS
    if S and type(S.players) == "function" then
        return S.players()
    end
    local out = {}
    for _, player in ipairs(GetPlayersInWorld() or {}) do
        if souls_on(player) then
            out[#out + 1] = player
        end
    end
    return out
end

local function dist2(ax, ay, bx, by)
    local dx, dy = ax - bx, ay - by
    return math.sqrt(dx * dx + dy * dy)
end

local function money_text(copper)
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    local parts = {}
    if g > 0 then parts[#parts + 1] = g .. "g" end
    if s > 0 then parts[#parts + 1] = s .. "s" end
    if c > 0 or #parts == 0 then parts[#parts + 1] = c .. "c" end
    return table.concat(parts, " ")
end

local function pay_of(b)
    return b.level * b.level * (K.GOLD[b.tier] or 0)
end

local function sql_text(s)
    return "'" .. tostring(s):gsub("\\", "\\\\"):gsub("'", "\\'") .. "'"
end

-- "Elwynn Forest, near Fargodeep Mine" from the spawn row's zone and area.
local function place_of(map, x, y, z, zone, area)
    local zone_name = zone > 0 and GetAreaName(zone) or nil
    if area == 0 then
        local m = GetMapById(map)
        area = m and m:GetAreaId(x, y, z) or 0
    end
    local area_name = area > 0 and area ~= zone and GetAreaName(area) or nil
    if zone_name and area_name then
        return zone_name .. ", near " .. area_name
    end
    return zone_name or area_name or "the wilds"
end

local function title(b)
    local affixes = #b.affixes > 0 and (" (" .. table.concat(b.affixes, ", ") .. ")") or ""
    return string.format("%s %s%s", K.TIER_LABEL[b.tier] or "", b.name, affixes)
end

local function reward_text(b)
    local extra = b.tier == "boss" and ", a rare catalyst, perhaps a legendary one" or ", a rare catalyst"
    return money_text(pay_of(b)) .. extra
end

-- Boards --------------------------------------------------------------------------------------------

local function find_boards()
    for _, spot in ipairs(K.BOARD_SPOTS) do
        boards[#boards + 1] = { map = spot.map, x = spot.x, y = spot.y, z = spot.z, o = spot.o }
    end
end

-- Usable: without the interact-condition flag and the stock faction (see K).
local function make_usable(object)
    if object:HasFlag(K.GAMEOBJECT_FLAGS, K.GO_FLAG_INTERACT_COND) then
        object:RemoveFlag(K.GAMEOBJECT_FLAGS, K.GO_FLAG_INTERACT_COND)
    end
    if (object:GetUInt32Value(K.GAMEOBJECT_FACTION) or 0) ~= 0 then
        object:SetUInt32Value(K.GAMEOBJECT_FACTION, 0)
    end
end

local function at_a_spot(object)
    for _, board in ipairs(boards) do
        if board.map == object:GetMapId()
            and dist2(board.x, board.y, object:GetX(), object:GetY()) <= K.BOARD_SAME_YARDS then
            return true
        end
    end
    return false
end

-- Every live gameobject 254, once (a grid that loads again makes a new one): a board at its spot is
-- made usable; any other (the first boards, inside the inns) leaves the world and the world DB.
local seen_objects = {}

local function on_board_update(_, object)
    local gk = tostring(object:GetGUID())
    if seen_objects[gk] then
        return
    end
    seen_objects[gk] = true
    if at_a_spot(object) then
        make_usable(object)
    else
        trace("stray wanted board on map %d at %.1f %.1f removed", object:GetMapId(), object:GetX(), object:GetY())
        pcall(object.RemoveFromWorld, object, true)
    end
end

-- The first boards, inside the inns, out of the world DB guid by guid (live ones go in
-- on_board_update), and the template's flags fixed for objects made after the next start.
local function remove_old_boards()
    for _, low in ipairs(K.OLD_BOARD_GUIDS) do
        if WorldDBQuery(string.format("SELECT `guid` FROM `gameobject` WHERE `guid` = %d AND `id` = %d",
            low, K.BOARD_ENTRY)) then
            WorldDBExecute(string.format("DELETE FROM `gameobject` WHERE `guid` = %d AND `id` = %d", low, K.BOARD_ENTRY))
            trace("old wanted board %d deleted", low)
        end
    end
    WorldDBExecute(string.format(
        "UPDATE `gameobject_template_addon` SET `flags` = `flags` & ~%d, `faction` = 0 WHERE `entry` = %d",
        K.GO_FLAG_INTERACT_COND, K.BOARD_ENTRY))
end

-- Spawn each board once, saved; a board already in the world DB at its place is left alone. Maps not
-- loaded yet are tried again on the next scan.
local function spawn_boards()
    for _, board in ipairs(boards) do
        if not board.spawned then
            local q = WorldDBQuery(string.format(
                "SELECT `guid` FROM `gameobject` WHERE `id` = %d AND `map` = %d AND ABS(`position_x` - %f) < %d"
                    .. " AND ABS(`position_y` - %f) < %d LIMIT 1",
                K.BOARD_ENTRY, board.map, board.x, K.BOARD_SAME_YARDS, board.y, K.BOARD_SAME_YARDS))
            if q then
                board.spawned = true
            else
                local ok, object = pcall(PerformIngameSpawn, K.SPAWN_TYPE_GAMEOBJECT, K.BOARD_ENTRY, board.map, 0,
                    board.x, board.y, board.z, board.o, true)
                if ok and object then
                    board.spawned = true
                    make_usable(object)
                    trace("wanted board placed on map %d at %.1f %.1f %.1f", board.map, board.x, board.y, board.z)
                end
            end
        end
    end
end

local function board_index(object)
    local best, best_d
    for i, board in ipairs(boards) do
        if board.map == object:GetMapId() then
            local d = dist2(board.x, board.y, object:GetX(), object:GetY())
            if not best_d or d < best_d then
                best, best_d = i, d
            end
        end
    end
    return best
end

-- Postings ------------------------------------------------------------------------------------------

local function far_from_boards(map, x, y)
    for _, board in ipairs(boards) do
        if board.map == map and dist2(board.x, board.y, x, y) < K.MIN_BOARD_YARDS then
            return false
        end
    end
    return true
end

-- How many spawns of each candidate's entry stand within CAMP_YARDS of it.
local function camp_sizes(map, list)
    local entries, seen = {}, {}
    for _, c in ipairs(list) do
        if not seen[c.entry] then
            seen[c.entry] = true
            entries[#entries + 1] = c.entry
        end
    end
    if #entries == 0 then
        return
    end
    local q = WorldDBQuery(string.format(
        "SELECT `id1`, `position_x`, `position_y` FROM `creature` WHERE `map` = %d AND `id1` IN (%s)",
        map, table.concat(entries, ", ")))
    if not q then
        return
    end
    repeat
        local entry, x, y = q:GetUInt32(0), q:GetFloat(1), q:GetFloat(2)
        for _, c in ipairs(list) do
            if c.entry == entry and dist2(c.x, c.y, x, y) <= K.CAMP_YARDS then
                c.camp = c.camp + 1
            end
        end
    until not q:NextRow()
end

-- `types` (optional): only creatures of these creature types (a stone-lore lead).
local function make_postings(board, band, types)
    local lo = band * K.BAND + 1 - K.LEVEL_BELOW
    local hi = band * K.BAND + K.BAND + K.LEVEL_ABOVE
    local typed = ""
    if types and #types > 0 then
        local ids = {}
        for i, t in ipairs(types) do
            ids[i] = string.format("%d", t)
        end
        typed = " AND ct.`type` IN (" .. table.concat(ids, ", ") .. ")"
    end
    local q = WorldDBQuery(string.format(
        "SELECT c.`guid`, c.`id1`, c.`position_x`, c.`position_y`, c.`position_z`, c.`zoneId`, c.`areaId`,"
            .. " ct.`name`, ct.`maxlevel` FROM `creature` c JOIN `creature_template` ct ON ct.`entry` = c.`id1`"
            .. " WHERE c.`map` = %d AND c.`phaseMask` = 1 AND c.`npcflag` = 0 AND ct.`npcflag` = 0"
            .. " AND ct.`rank` = 0 AND ct.`type` NOT IN (8, 11, 12) AND (ct.`unit_flags` & 33554690) = 0"
            .. " AND (c.`unit_flags` & 33554690) = 0 AND ct.`maxlevel` BETWEEN %d AND %d"
            .. " AND ct.`faction` IN (%s)%s ORDER BY RAND() LIMIT %d",
        board.map, math.max(1, lo), hi, table.concat(K.HOSTILE_FACTIONS, ", "), typed, K.CANDIDATES))
    local list = {}
    if q then
        repeat
            local c = { spawn = q:GetUInt32(0), entry = q:GetUInt32(1), x = q:GetFloat(2), y = q:GetFloat(3),
                z = q:GetFloat(4), zone = q:GetUInt32(5), area = q:GetUInt32(6), name = q:GetString(7),
                level = q:GetUInt32(8), camp = 0, order = #list }
            if far_from_boards(board.map, c.x, c.y) then
                list[#list + 1] = c
            end
        until not q:NextRow()
    end
    camp_sizes(board.map, list)
    table.sort(list, function(a, b)
        local ac, bc = a.camp >= K.CAMP_MIN, b.camp >= K.CAMP_MIN
        if ac ~= bc then
            return ac
        end
        return a.order < b.order
    end)
    local out, entries = {}, {}
    local B = bosses()
    for _, c in ipairs(list) do
        if #out >= K.POSTINGS then
            break
        end
        if not entries[c.entry] then
            entries[c.entry] = true
            local tier = math.random() < K.TIER_ODDS.elite and "elite" or "boss"
            out[#out + 1] = { spawn = c.spawn, entry = c.entry, name = c.name, level = c.level, map = board.map,
                x = c.x, y = c.y, z = c.z, tier = tier, affixes = B and B.roll_affixes(tier) or {},
                place = place_of(board.map, c.x, c.y, c.z, c.zone, c.area) }
        end
    end
    trace("%d postings for map %d, levels %d-%d", #out, board.map, lo, hi)
    return out
end

local function postings_for(i, player)
    local band = math.floor((player:GetLevel() - 1) / K.BAND)
    local key = i .. ":" .. band
    local cached = postings[key]
    local now = now_ms()
    if not cached or now >= cached.until_at then
        cached = { until_at = now + K.REFRESH_MS, list = make_postings(boards[i], band) }
        postings[key] = cached
    end
    return cached.list
end

-- Held bounties -------------------------------------------------------------------------------------

local function held_of(low)
    held[low] = held[low] or {}
    return held[low]
end

local function remember(low, b)
    held_of(low)[b.spawn] = b
    by_spawn[b.spawn] = by_spawn[b.spawn] or {}
    by_spawn[b.spawn][low] = true
end

local function clear(low, spawn)
    if held[low] then
        held[low][spawn] = nil
    end
    if by_spawn[spawn] then
        by_spawn[spawn][low] = nil
        if next(by_spawn[spawn]) == nil then
            by_spawn[spawn] = nil
        end
    end
    CharDBExecute(string.format("DELETE FROM `rw_souls_bounty` WHERE `player` = %d AND `spawn` = %d", low, spawn))
end

local function save(low, b)
    CharDBExecute(string.format(
        "INSERT INTO `rw_souls_bounty` (`player`, `spawn`, `entry`, `name`, `place`, `map`, `x`, `y`, `z`, `tier`,"
            .. " `affixes`, `level`, `taken_at`, `stone`) VALUES (%d, %d, %d, %s, %s, %d, %f, %f, %f, %s, %s, %d, %d, %s)",
        low, b.spawn, b.entry, sql_text(b.name), sql_text(b.place), b.map, b.x, b.y, b.z, sql_text(b.tier),
        sql_text(table.concat(b.affixes, ",")), b.level, b.taken_at, sql_text(b.stone or "")))
end

local function load_held()
    CharDBQuery("CREATE TABLE IF NOT EXISTS `rw_souls_bounty` ("
        .. "`player` INT UNSIGNED NOT NULL, `spawn` INT UNSIGNED NOT NULL, `entry` INT UNSIGNED NOT NULL,"
        .. " `name` VARCHAR(100) NOT NULL, `place` VARCHAR(160) NOT NULL, `map` SMALLINT UNSIGNED NOT NULL,"
        .. " `x` FLOAT NOT NULL, `y` FLOAT NOT NULL, `z` FLOAT NOT NULL, `tier` VARCHAR(8) NOT NULL,"
        .. " `affixes` VARCHAR(64) NOT NULL, `level` TINYINT UNSIGNED NOT NULL, `taken_at` INT UNSIGNED NOT NULL,"
        .. " `stone` VARCHAR(16) NOT NULL DEFAULT '',"
        .. " PRIMARY KEY (`player`, `spawn`))")
    -- A table made before leads existed gets the stone column ("skill:<id>" / "attunement:<id>").
    if not CharDBQuery("SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE()"
        .. " AND TABLE_NAME = 'rw_souls_bounty' AND COLUMN_NAME = 'stone'") then
        CharDBQuery("ALTER TABLE `rw_souls_bounty` ADD COLUMN `stone` varchar(16) NOT NULL DEFAULT ''")
    end
    local q = CharDBQuery("SELECT `player`, `spawn`, `entry`, `name`, `place`, `map`, `x`, `y`, `z`, `tier`,"
        .. " `affixes`, `level`, `taken_at`, `stone` FROM `rw_souls_bounty`")
    if not q then
        return
    end
    repeat
        local affixes = {}
        for name in q:GetString(10):gmatch("[^,]+") do
            affixes[#affixes + 1] = name
        end
        remember(q:GetUInt32(0), { spawn = q:GetUInt32(1), entry = q:GetUInt32(2), name = q:GetString(3),
            place = q:GetString(4), map = q:GetUInt32(5), x = q:GetFloat(6), y = q:GetFloat(7), z = q:GetFloat(8),
            tier = q:GetString(9), affixes = affixes, level = q:GetUInt32(11), taken_at = q:GetUInt32(12),
            stone = q:GetString(13) or "" })
    until not q:NextRow()
end

-- The newest held bounty on the player's map, for the map marker.
local function newest_here(player)
    local best
    for _, b in pairs(held[player:GetGUIDLow()] or {}) do
        if b.map == player:GetMapId() and (not best or b.taken_at > best.taken_at) then
            best = b
        end
    end
    return best
end

local function send_poi(player)
    local b = newest_here(player)
    if b then
        player:GossipSendPOI(b.x, b.y, 7, 99, 0, "Wanted: " .. b.name)
    end
    poi_at[player:GetGUIDLow()] = now_ms() + K.POI_EVERY_MS
end

local function drop_expired(player)
    local low = player:GetGUIDLow()
    for spawn, b in pairs(held[low] or {}) do
        if os.time() - b.taken_at > K.HOLD_S then
            clear(low, spawn)
            player:SendBroadcastMessage(string.format("|cffff8040Your bounty on the %s has expired.|r", b.name))
        end
    end
end

-- The board -----------------------------------------------------------------------------------------

local function show_board(player, object)
    local low = player:GetGUIDLow()
    player:GossipClearMenu()
    local i = object and board_index(object)
    if not souls_on(player) or not i then
        player:GossipMenuAddItem(0, "These bounties are for those who walk the Souls path.", 0, K.PAGE_NOTHING)
    else
        local shown = {}
        for _, b in ipairs(postings_for(i, player)) do
            if not held_of(low)[b.spawn] and not done_recently(low, b.spawn) then
                shown[#shown + 1] = b
                player:GossipMenuAddItem(0, string.format("Wanted: %s, %s. Reward: %s.", title(b), b.place,
                    reward_text(b)), 0, K.TAKE + #shown)
            end
        end
        if #shown == 0 then
            -- Every posting taken or paid, or nothing on this map for the level (61+ in the old world).
            player:GossipMenuAddItem(0, "No quarry here suits your strength. Check again later.", 0, K.PAGE_NOTHING)
        end
        open[low] = shown
        local n = 0
        for _ in pairs(held_of(low)) do
            n = n + 1
        end
        player:GossipMenuAddItem(0, string.format("Your bounties (%d)", n), 0, K.PAGE_HELD)
    end
    player:GossipMenuAddItem(0, "Close", 0, K.PAGE_CLOSE)
    player:GossipSendMenu(K.NPC_TEXT, player, K.MENU)
end

local function show_held(player)
    local low = player:GetGUIDLow()
    player:GossipClearMenu()
    local list = {}
    for _, b in pairs(held_of(low)) do
        list[#list + 1] = b
    end
    table.sort(list, function(a, b) return a.taken_at < b.taken_at end)
    open[low] = { held = list }
    for n, b in ipairs(list) do
        local hours = math.max(0, math.floor((K.HOLD_S - (os.time() - b.taken_at)) / 3600))
        player:GossipMenuAddItem(0, string.format("Abandon: %s, %s (%d h left)", title(b), b.place, hours), 0,
            K.ABANDON + n)
    end
    if #list == 0 then
        player:GossipMenuAddItem(0, "You hold no bounties.", 0, K.PAGE_NOTHING)
    end
    player:GossipMenuAddItem(0, "Close", 0, K.PAGE_CLOSE)
    player:GossipSendMenu(K.NPC_TEXT, player, K.MENU)
end

local function is_lead(b)
    return (b.stone or "") ~= ""
end

-- Takes a posting. A lead (b.stone set) is held outside the HOLD_MAX count, one at a time.
-- Returns true, or false and why.
local function take(player, b)
    local low = player:GetGUIDLow()
    local n, lead = 0, false
    for _, h in pairs(held_of(low)) do
        if is_lead(h) then
            lead = true
        else
            n = n + 1
        end
    end
    if held_of(low)[b.spawn] or done_recently(low, b.spawn) then
        return false, "you already hunt that one"
    end
    if is_lead(b) then
        if lead then
            return false, "you already follow a lead"
        end
    elseif n >= K.HOLD_MAX then
        player:SendBroadcastMessage("|cffff8040You already carry two bounties.|r")
        return false, "you already carry two bounties"
    end
    local mine = {}
    for k, v in pairs(b) do
        mine[k] = v
    end
    mine.taken_at = os.time()
    remember(low, mine)
    save(low, mine)
    player:SendBroadcastMessage(string.format("|cffffd000You take the bounty: %s, %s.|r", title(mine), mine.place))
    send_poi(player)
    trace("%d takes the bounty on spawn %d (%s%s)", low, mine.spawn, mine.tier,
        is_lead(mine) and (", lead for " .. mine.stone) or "")
    return true
end

-- A stone-lore lead: an elite of one of `opts.types` (creature types) on the player's map, in the
-- player's level band, held as a bounty that pays `opts.stone` ("skill:<id>" / "attunement:<id>").
-- Returns true, or false and why (player-facing).
local function post_lead(player, opts)
    if not souls_on(player) then
        return false, "leads are for those who walk the Souls path"
    end
    local stone = opts and opts.stone or ""
    local kind, id = string.match(stone, "^(%a+):(%d+)$")
    if (kind ~= "skill" and kind ~= "attunement") or #stone > 16 then
        return false, "no such stone"
    end
    local low = player:GetGUIDLow()
    for _, h in pairs(held_of(low)) do
        if is_lead(h) then
            return false, "you already follow a lead"
        end
    end
    local band = math.floor((player:GetLevel() - 1) / K.BAND)
    local B = bosses()
    for _, c in ipairs(make_postings({ map = player:GetMapId() }, band, opts.types)) do
        if not held_of(low)[c.spawn] and not done_recently(low, c.spawn) then
            c.tier = "elite"
            c.affixes = B and B.roll_affixes("elite") or {}
            c.stone = stone
            return take(player, c)
        end
    end
    return false, "no such quarry walks these lands for one of your strength"
end

local function on_hello(_, player, object)
    show_board(player, object)
    return true
end

local function on_select(_, player, _, _, intid)
    local low = player:GetGUIDLow()
    local shown = open[low] or {}
    if intid == K.PAGE_HELD then
        show_held(player)
        return
    end
    player:GossipComplete()
    if intid > K.ABANDON and shown.held then
        local b = shown.held[intid - K.ABANDON]
        if b and held_of(low)[b.spawn] then
            clear(low, b.spawn)
            player:SendBroadcastMessage(string.format("|cffff8040You abandon the bounty on the %s.|r", b.name))
        end
    elseif intid > K.TAKE and intid < K.ABANDON then
        local b = shown[intid - K.TAKE]
        if b and souls_on(player) then
            take(player, b)
        end
    end
end

-- Arrival and the kill ------------------------------------------------------------------------------

local function find_target(player, b)
    for _, creature in ipairs(player:GetCreaturesInRange(K.LOOK_YARDS, b.entry) or {}) do
        if creature:GetDBTableGUIDLow() == b.spawn then
            return creature
        end
    end
end

local function arrive(player, b, now)
    local B = bosses()
    if not B then
        return
    end
    local target = find_target(player, b)
    if not target or not target:IsAlive() then
        -- Promoted already and alive, only roaming out of sight: nothing to tell.
        for _, p in pairs(B.promoted or {}) do
            if p.bounty == b.spawn then
                return
            end
        end
        if now >= (b.dead_told or 0) then
            b.dead_told = now + K.DEAD_TELL_MS
            player:SendBroadcastMessage(string.format("|cffff8040Your quarry, the %s, has not returned yet.|r", b.name))
        end
        return
    end
    local ck = tostring(target:GetGUID())
    local p = B.promoted[ck]
    if (p and p.bounty == b.spawn) or target:IsInCombat() then
        return
    end
    -- ALE has no IsFriendlyTo: the quarry must still wear one of the hostile factions postings
    -- are drawn from (a script or event may have made it friendly since).
    local faction, hostile = target:GetFaction(), false
    for _, f in ipairs(K.HOSTILE_FACTIONS) do
        if f == faction then
            hostile = true
            break
        end
    end
    if not hostile then
        return
    end
    p = B.promote(target, b.tier, { affixes = b.affixes })
    if p then
        p.bounty = b.spawn
        player:SendBroadcastMessage(string.format("|cffff8040Your quarry is here: the %s.|r", title(b)))
        trace("bounty %d promoted as %s for %d", b.spawn, b.tier, player:GetGUIDLow())
    end
end

local function pay(player, b)
    if is_lead(b) then
        -- A lead pays its stone only: no gold, no catalyst.
        local kind, id = string.match(b.stone, "^(%a+):(%d+)$")
        -- deliver_named_stone mails it when the bags are full.
        local W = RUSTWRATH_WEAPON_SKILLS
        local how
        if kind and W and type(W.deliver_named_stone) == "function" then
            how = W.deliver_named_stone(player, kind, tonumber(id), "Wanted board")
        elseif kind and W and type(W.give_named_stone) == "function" then
            how = W.give_named_stone(player, kind, tonumber(id)) and "bags" or nil
        end
        if how == "mail" then
            player:SendBroadcastMessage(string.format(
                "|cffffd000Lead fulfilled: the %s carried the stone you sought. Your bags were full: it comes by mail.|r",
                b.name))
        elseif how then
            player:SendBroadcastMessage(string.format("|cffffd000Lead fulfilled: the %s carried the stone you sought.|r",
                b.name))
        else
            player:SendBroadcastMessage(string.format(
                "|cffff8040Lead fulfilled on the %s, but the stone could not be given.|r", b.name))
            trace("lead %s for %d: the stone was not given", b.stone, player:GetGUIDLow())
        end
        return
    end
    local copper = pay_of(b)
    player:ModifyMoney(copper)
    player:SendBroadcastMessage(string.format("|cffffd000Bounty collected on the %s: %s.|r", b.name, money_text(copper)))
    local B = bosses()
    if B and type(B.give_catalyst) == "function" then
        B.give_catalyst(player, "rare")
        if b.tier == "boss" and math.random() < K.BOSS_LEGENDARY then
            B.give_catalyst(player, "legendary")
        end
    end
    -- A Memory Stone with every paid bounty (rustwrath_souls_catalysts.lua).
    local catalysts = RUSTWRATH_CATALYSTS
    if catalysts and type(catalysts.give_stone) == "function" then
        catalysts.give_stone(player)
    end
    -- A Nightfall Sigil with every paid bounty (rustwrath_nightfall.lua).
    local nightfall = RUSTWRATH_NIGHTFALL
    if nightfall and type(nightfall.on_bounty_paid) == "function" then
        local ok, err = pcall(nightfall.on_bounty_paid, player)
        if not ok then
            trace("nightfall bounty hook failed: %s", tostring(err))
        end
    end
end

local function in_group(killer, player)
    local ok, yes = pcall(function()
        local group = killer:GetGroup()
        return group and group:IsMember(player:GetGUID())
    end)
    return ok and yes
end

local function on_kill(_, killer, killed)
    if not killed then
        return
    end
    local spawn = killed:GetDBTableGUIDLow()
    local holders = spawn and by_spawn[spawn]
    if not holders then
        return
    end
    -- Only the quarry counts: the creature promoted for this bounty (rustwrath_souls_bosses.lua's
    -- record, or what it remembers of the kill when its handler ran first), paid at the tier it had.
    local B = bosses()
    local ck = tostring(killed:GetGUID())
    local rec = B and (B.promoted[ck] or (type(B.killed) == "function" and B.killed(ck)))
    local tier = rec and rec.bounty == spawn and (rec.promoted or rec.tier)
    local near, far = {}, {}
    for low in pairs(holders) do
        local player = GetPlayerByGUID(GetPlayerGUID(low))
        if player and player:IsInWorld() and player:GetMapId() == killed:GetMapId()
            and ((killer and killer:GetGUIDLow() == low) or player:GetDistance(killed) <= K.PAY_YARDS
                or (killer and in_group(killer, player))) then
            near[#near + 1] = { low = low, player = player }
        else
            far[#far + 1] = { low = low, player = player }
        end
    end
    if not K.GOLD[tier or ""] then
        -- Killed before it was promoted (pulled from afar, or slain by a stranger): it comes back.
        for _, h in ipairs(near) do
            h.player:SendBroadcastMessage(string.format(
                "|cffff8040That was not your quarry yet: the %s returns, and the bounty stands.|r", held[h.low][spawn].name))
        end
        return
    end
    for _, h in ipairs(near) do
        local b = held[h.low][spawn]
        clear(h.low, spawn)
        done[h.low] = done[h.low] or {}
        done[h.low][spawn] = now_ms() + K.REFRESH_MS
        local paid = {}
        for k, v in pairs(b) do
            paid[k] = v
        end
        paid.tier = tier
        pay(h.player, paid)
        trace("bounty %d paid to %d as %s", spawn, h.low, tier)
    end
    -- With no holder near, someone else took the quarry: every holder loses it. (With one near, the
    -- far ones keep theirs: it comes back.)
    if #near == 0 then
        for _, h in ipairs(far) do
            local b = held[h.low][spawn]
            clear(h.low, spawn)
            if h.player then
                h.player:SendBroadcastMessage(string.format("|cffff8040Your quarry, the %s, was slain by another.|r",
                    b.name))
            end
        end
    end
end

local function on_login(_, player)
    drop_expired(player)
    poi_at[player:GetGUIDLow()] = 0
end

local function on_map_change(_, player)
    poi_at[player:GetGUIDLow()] = 0
end

local function scan()
    spawn_boards()
    local now = now_ms()
    for _, player in ipairs(souls_players()) do
        local low = player:GetGUIDLow()
        local mine = held[low]
        if mine and next(mine) and player:IsAlive() then
            if now >= (poi_at[low] or 0) then
                -- Expiry rides on the marker's refresh, so a bounty does not outlive its day until a relog.
                drop_expired(player)
                send_poi(player)
            end
            for _, b in pairs(mine) do
                if b.map == player:GetMapId() and dist2(player:GetX(), player:GetY(), b.x, b.y) <= K.ARRIVE_YARDS then
                    arrive(player, b, now)
                end
            end
        end
    end
end

find_boards()
remove_old_boards()
load_held()

RUSTWRATH_SOULS_BOUNTIES = { K = K, held = held, boards = boards, post_lead = post_lead,
    BOARD_INNKEEPERS = K.BOARD_INNKEEPERS, BOARD_SPOTS = K.BOARD_SPOTS }

RegisterGameObjectGossipEvent(K.BOARD_ENTRY, K.GOSSIP_EVENT_ON_HELLO, on_hello)
RegisterGameObjectEvent(K.BOARD_ENTRY, K.GAMEOBJECT_EVENT_ON_AIUPDATE, on_board_update)
RegisterPlayerGossipEvent(K.MENU, K.GOSSIP_EVENT_ON_SELECT, on_select)
RegisterPlayerEvent(K.PLAYER_EVENT_ON_LOGIN, on_login)
RegisterPlayerEvent(K.PLAYER_EVENT_ON_KILL_CREATURE, on_kill)
RegisterPlayerEvent(K.PLAYER_EVENT_ON_PET_KILL, on_kill)
RegisterPlayerEvent(K.PLAYER_EVENT_ON_MAP_CHANGE, on_map_change)
CreateLuaEvent(scan, K.SCAN_MS, 0)
PrintInfo("[souls bounties] loaded: " .. #boards .. " boards")
