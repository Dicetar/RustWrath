--[[
RustWrath Nightfall expeditions: timed, tiered dungeon runs. ALE (Eluna) Lua 5.2, live: no core
rebuild, no restart, no client build.
Design: docs/superpowers/specs/2026-12-10-nightfall-expeditions-design.md.

An Unstable Rift Crystal (stock gameobject 180601, no quests, no scripts) stands beside each Souls
wanted board. A Souls player opens an expedition there: tier 1 for gold, higher tiers for a
Nightfall Sigil (item 861300). The crystal rolls curses, blessings and a normal dungeon (half the
time one of the player's level, half the time any other) and shows them. Entering clears the party's
save for it and teleports them in. AutoBalance brings the creatures to their level, this script the
loot. Kills fill a Nightfall meter; at 100 a
Nightlord (a forced Tyrant) rises near the opener. Killing it pays every real player a cache and a
Sigil; beating the timer climbs their best tier. 60 s later everyone goes back to the crystal.

The fighting is rustwrath_souls.lua's and the promoting rustwrath_souls_bosses.lua's; this script
only sets, per instance, the rules they read from this table:
  RUSTWRATH_NIGHTFALL.rules[map:instance]   promotion chances, affix floor, health multiplier
  RUSTWRATH_NIGHTFALL.damage[map:instance]  multiplier on a creature's Souls strike weight
  RUSTWRATH_NIGHTFALL.base_health[ck]       a creature's own max health before the run scaled it
and answers their hooks: on_promoted_kill (the Sigil drop), on_bounty_paid (a Sigil per bounty),
fit_corpse (loot for the player's level).

A run lives in memory and in `rw_nightfall_run` (characters DB) until it ends. Whatever is left in
that table at load was cut short by a reload or a restart: its price is mailed back.

Needs rustwrath_souls.lua and rustwrath_souls_bosses.lua; rw_native_bridge.lua for the Sigil item.
Optional: rustwrath_charms.lua (the cache's charm), rustwrath_souls_bounties.lua (Sigil per bounty).
Install: copy into the server's run\lua_scripts beside the other rustwrath_* files.
]]

RUSTWRATH_NIGHTFALL = RUSTWRATH_NIGHTFALL or {}
local N = RUSTWRATH_NIGHTFALL
-- A reload ends every run (refunded at load), so the per-instance tables start empty.
N.rules, N.damage, N.base_health = {}, {}, {}

local K = {
    TRACE = true,
    TAG = "|cff9482c9[Nightfall]|r ",
    -- Ids: this feature owns 861300-861319 (items and spells).
    SIGIL = 861300,
    SIGIL_LOOK = 20725, -- Nexus Crystal's display
    SIGIL_FALLBACK_LOOK = 6265,
    OBELISK = 180601, -- Unstable Rift Crystal: questgiver type, unspawned, no quests or scripts
    -- The crystal stands outside each inn, within 10 yards of the wanted board (owner 2026-12-10: not
    -- in the taverns). Each spot was measured on the server's own terrain and collision files: z is
    -- the real floor, 2 yards are clear all round, nothing hangs above, and no other spawn is there.
    -- Do not ground these at runtime: Map:GetHeight finds the terrain under a city's floor.
    OBELISK_SPOTS = {
        { name = "Stormwind", map = 0, x = -8872.00, y = 647.00, z = 96.08, o = 5.070 },
        { name = "Goldshire", map = 0, x = -9452.03, y = 49.32, z = 56.85, o = 1.405 },
        { name = "Kharanos", map = 0, x = -5603.59, y = -503.78, z = 400.60, o = 3.142 },
        { name = "Ironforge", map = 0, x = -4845.79, y = -885.07, z = 501.66, o = 1.649 },
        { name = "Dolanaar", map = 1, x = 10120.50, y = 2234.00, z = 1327.68, o = 5.604 },
        { name = "Darnassus", map = 1, x = 9811.47, y = 955.79, z = 1308.79, o = 5.690 },
        { name = "Orgrimmar", map = 1, x = 1655.94, y = -4425.33, z = 17.12, o = 5.585 },
        { name = "Razor Hill", map = 1, x = 323.99, y = -4712.42, z = 13.63, o = 1.038 },
        { name = "Bloodhoof Village", map = 1, x = -2332.85, y = -364.47, z = -8.60, o = 2.670 },
        { name = "Thunder Bluff", map = 1, x = -1260.31, y = 49.50, z = 127.15, o = 4.730 },
        { name = "Brill", map = 0, x = 2234.08, y = 258.45, z = 34.11, o = 2.967 },
        { name = "the Undercity", map = 0, x = 1612.95, y = 201.16, z = -43.10, o = 3.630 },
    },
    -- A saved crystal further than this from its spot, on any axis, is an old one and is removed.
    OBELISK_SAME_YARDS = 0.5,
    -- The stock model stands 5.8 yards above its base: this makes it 3.5, over a player's head.
    OBELISK_SCALE = 0.6,
    OBELISK_NEAR_YARDS = 50, -- a player this near a spot and no crystal in the world: logged
    POI_ICON = 6, POI_FLAGS = 99, -- the red flag a guard's directions use
    OBELISK_SCAN_YARDS = 80,
    SPAWN_TYPE_GAMEOBJECT = 2,
    MENU = 858952,
    NPC_TEXT = 1,
    GOSSIP_EVENT_ON_HELLO = 1,
    GOSSIP_EVENT_ON_SELECT = 2,
    -- Gossip intids.
    PAGE_NOP = 1, PAGE_CLOSE = 2, PAGE_BACK = 3, PAGE_CONFIRM = 4, PAGE_ABANDON = 5, OPEN = 100,
    MENU_TIERS = 5, -- tier 1 and up to this many of your highest tiers
    -- Events.
    PLAYER_EVENT_ON_COMMAND = 42,
    ALE_EVENT_ON_LUA_STATE_CLOSE = 16,
    PLAYER_EVENT_ON_LOGOUT = 4,
    PLAYER_EVENT_ON_KILL_CREATURE = 7,
    PLAYER_EVENT_ON_PET_KILL = 58,
    MAIL_STATIONERY_DEFAULT = 41,
    -- The run.
    TICK_MS = 2000,
    ARRIVE_GIVE_UP_MS = 30000,
    LOADING_GIVE_UP_MS = 120000, -- the opener is not in the world while its client loads the dungeon
    FIRST_HEROIC_MAP = 540, -- every pool map from here up has a Heroic mode, none below does
    PARTY_YARDS = 40,
    SCAN_YARDS = 80,
    METER_NEED = 100,
    METER_TELL = { 25, 50, 75 },
    POINTS = { normal = 1, rare = 4, elite = 10, dungeon_boss = 15 },
    CHANCE = { rare = 0.25, elite = 0.08, boss = 0 },
    MIN_AFFIXES = 1,
    TIMER_MS = 20 * 60 * 1000, -- owner, 2026-12-13 (was 15)
    LONG_NIGHT_MS = 3 * 60 * 1000,
    DEATH_PENALTY_MS = 30 * 1000,
    RESURRECT_MS = 10 * 1000,
    RESURRECT_SHARE = 0.5, -- ResurrectPlayer takes a fraction of max health (0-1)
    -- The Nightlord's health on top of the Tyrant's 4x and the tier: dungeon trash is DB elite and
    -- AutoBalance counts at least 2 players (MinPlayers = 2), so a full 4x elite is a slog solo.
    NIGHTLORD_HEALTH = 0.6,
    PLAYER_EVENT_ON_KILLED_BY_CREATURE = 8,
    ABANDON_MS = 2 * 60 * 1000,
    EXIT_MS = 60 * 1000,
    WARN_AT = { 600000, 300000, 120000, 60000 },
    NIGHTLORD_YARDS = 8,
    NIGHTLORD_SUMMON = 8, -- TEMPSUMMON_MANUAL_DESPAWN: the run despawns it when it ends
    MISSED_SHARE = 0.6,
    -- Prices and drops.
    GOLD_PER_LEVEL2 = 20, -- tier 1 costs level * level * this copper, rounded up to silver (80: 12g 80s)
    OBELISK_RETRY_MS = 30000,
    LOOT_BELOW = 5, -- in a far-off dungeon, gear asks for at most this many levels below the player's
    SIGIL_DROP = { elite = 0.03, boss = 0.15 },
    MOD_REFRESH_MS = 5000,
    SKIP_TYPES = { [8] = true, [11] = true, [12] = true }, -- critter, totem, non-combat pet
}
N.K = K

-- Normal 5-man dungeons, with the band they are run at. Event and escort dungeons (Old Hillsbrad,
-- Black Morass, Culling of Stratholme, Violet Hold, Trial of the Champion, Halls of Reflection,
-- the Oculus) are left out: their creatures come in waves or on dragons, not along the halls.
K.DUNGEONS = {
    { map = 389, min = 13, max = 18, name = "Ragefire Chasm" },
    { map = 36, min = 17, max = 26, name = "the Deadmines" },
    { map = 43, min = 17, max = 24, name = "the Wailing Caverns" },
    { map = 33, min = 22, max = 30, name = "Shadowfang Keep" },
    { map = 34, min = 22, max = 30, name = "the Stockade" },
    { map = 48, min = 24, max = 32, name = "Blackfathom Deeps" },
    { map = 90, min = 29, max = 38, name = "Gnomeregan" },
    { map = 47, min = 29, max = 38, name = "Razorfen Kraul" },
    { map = 189, min = 28, max = 45, name = "the Scarlet Monastery" },
    { map = 129, min = 37, max = 46, name = "Razorfen Downs" },
    { map = 70, min = 41, max = 51, name = "Uldaman" },
    { map = 209, min = 44, max = 54, name = "Zul'Farrak" },
    { map = 349, min = 46, max = 55, name = "Maraudon" },
    { map = 109, min = 50, max = 56, name = "the Sunken Temple" },
    { map = 230, min = 52, max = 60, name = "Blackrock Depths" },
    { map = 229, min = 55, max = 60, name = "Blackrock Spire" },
    { map = 429, min = 55, max = 60, name = "Dire Maul" },
    { map = 289, min = 58, max = 60, name = "Scholomance" },
    { map = 329, min = 58, max = 60, name = "Stratholme" },
    { map = 543, min = 59, max = 62, name = "Hellfire Ramparts" },
    { map = 542, min = 61, max = 63, name = "the Blood Furnace" },
    { map = 547, min = 62, max = 64, name = "the Slave Pens" },
    { map = 546, min = 63, max = 65, name = "the Underbog" },
    { map = 557, min = 64, max = 66, name = "the Mana-Tombs" },
    { map = 558, min = 65, max = 67, name = "the Auchenai Crypts" },
    { map = 556, min = 67, max = 69, name = "the Sethekk Halls" },
    { map = 555, min = 69, max = 70, name = "the Shadow Labyrinth" },
    { map = 540, min = 69, max = 70, name = "the Shattered Halls" },
    { map = 545, min = 69, max = 70, name = "the Steamvault" },
    { map = 553, min = 69, max = 70, name = "the Botanica" },
    { map = 554, min = 69, max = 70, name = "the Mechanar" },
    { map = 552, min = 70, max = 70, name = "the Arcatraz" },
    { map = 585, min = 70, max = 70, name = "Magisters' Terrace" },
    { map = 574, min = 69, max = 72, name = "Utgarde Keep" },
    { map = 576, min = 71, max = 73, name = "the Nexus" },
    { map = 601, min = 72, max = 74, name = "Azjol-Nerub" },
    { map = 619, min = 73, max = 75, name = "Ahn'kahet" },
    { map = 600, min = 74, max = 76, name = "Drak'Tharon Keep" },
    { map = 604, min = 76, max = 78, name = "Gundrak" },
    { map = 599, min = 77, max = 79, name = "the Halls of Stone" },
    { map = 602, min = 79, max = 80, name = "the Halls of Lightning" },
    { map = 575, min = 79, max = 80, name = "Utgarde Pinnacle" },
    { map = 632, min = 80, max = 80, name = "the Forge of Souls" },
    { map = 658, min = 80, max = 80, name = "the Pit of Saron" },
}
K.BAND_BELOW, K.BAND_ABOVE = 2, 3
K.BAND_SHARE = 0.5 -- this share of draws is a dungeon of the player's level, the rest any other

-- The hostile spawns of these dungeons that AutoBalance never levels, their own level being outside
-- 85-115 % of the dungeon's. (Gundrak's level 1 pit vipers are the third kind, and meant so.) Not a
-- level test: until scaling has run, every creature of a far-off dungeon looks out of range.
K.UNSCALED = {
    [4625] = "raise", -- Death's Head Ward Keeper, level 15, Razorfen Kraul
    [40446] = "away", -- Skar'this the Summoner, a level 80 quest guest in the Slave Pens
}
K.AWAY_BELOW = 78
local IN_POOL = {}
for _, d in ipairs(K.DUNGEONS) do
    IN_POOL[d.map] = d
end

-- Curses and blessings. `mods` are the player's Souls modifiers (a factor on 100 %).
K.CURSES = {
    bloodmoon = { name = "Bloodmoon", text = "promoted creatures bear one more affix" },
    swarming = { name = "Swarming Dark", text = "creatures are promoted twice as often" },
    heavy_night = { name = "Heavy Night", text = "your stamina returns 30 % slower", mods = { regen = 0.7 } },
    brittle_guard = { name = "Brittle Guard", text = "your guard is 30 % weaker", mods = { guard = 0.7 } },
    watchful = { name = "Watchful Dark", text = "creatures see half again as far" },
    cruel_night = { name = "Cruel Night", text = "creatures strike 15 % harder" },
}
K.CURSE_ORDER = { "bloodmoon", "swarming", "heavy_night", "brittle_guard", "watchful", "cruel_night" }
K.BLESSINGS = {
    second_wind = { name = "Second Wind", text = "slaying a promoted creature heals you 20 %" },
    ember_heart = { name = "Ember Heart", text = "your stamina returns 25 % faster", mods = { regen = 1.25 } },
    steady_feet = { name = "Steady Feet", text = "your poise is 30 % greater", mods = { poise = 1.3 } },
    hunters_moon = { name = "Hunter's Moon", text = "the cache holds twice the catalysts" },
    long_night = { name = "Long Night", text = "three more minutes on the timer" },
    gilded = { name = "Gilded", text = "the cache holds twice the gold" },
}
K.BLESSING_ORDER = { "second_wind", "ember_heart", "steady_feet", "hunters_moon", "long_night", "gilded" }
K.MOD_NAMES = { "regen", "guard", "poise" }

local runs = {}     -- map:instance -> run
local pending = {}  -- opener low -> run on its way in
local member_of = {} -- member low -> run (pending or running)
local offers = {}   -- player low -> the offer shown on the confirm page
local rolled = {}   -- player low -> { [heroic] = { dungeon, tiers = { [tier] = offer } } }, until used
local last_map = {} -- player low -> the map of the last run opened
local best_cache = {} -- player low -> best tier
local ours = {}     -- player low .. name -> the modifier value this script last set
local obelisks = {}
N.runs, N.pending, N.member_of = runs, pending, member_of

local function now_ms()
    return GetCurrTime()
end

local function trace(...)
    if K.TRACE then
        PrintInfo("[nightfall] " .. string.format(...))
    end
end

local function key(guid)
    return tostring(guid)
end

local function say(player, text)
    player:SendBroadcastMessage(K.TAG .. text)
end

local function souls_on(player)
    local S = RUSTWRATH_SOULS
    return S and type(S.is_on) == "function" and S.is_on(player)
end

local function is_bot(player)
    return player.IsBot ~= nil and player:IsBot() == true
end

local function money_text(copper)
    copper = math.floor(copper)
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    local parts = {}
    if g > 0 then parts[#parts + 1] = g .. "g" end
    if s > 0 then parts[#parts + 1] = s .. "s" end
    if c > 0 or #parts == 0 then parts[#parts + 1] = c .. "c" end
    return table.concat(parts, " ")
end

-- Pure rules ------------------------------------------------------------------------------------

function N.counts(tier)
    return math.min(4, 1 + math.floor(tier / 3)), math.min(3, 1 + math.floor(tier / 5))
end

local function draw(order, n, rnd)
    local pool = {}
    for i, v in ipairs(order) do
        pool[i] = v
    end
    local out = {}
    for _ = 1, math.min(n, #pool) do
        out[#out + 1] = table.remove(pool, rnd(1, #pool))
    end
    return out
end

function N.roll_modifiers(tier, rnd)
    rnd = rnd or math.random
    local c, b = N.counts(tier)
    return { curses = draw(K.CURSE_ORDER, c, rnd), blessings = draw(K.BLESSING_ORDER, b, rnd) }
end

function N.meter_points(kind)
    return K.POINTS[kind] or K.POINTS.normal
end

function N.multiplier(tier, curses, beaten)
    return (1 + 0.1 * tier + 0.15 * curses) * (beaten and 1 or K.MISSED_SHARE)
end

-- A clear of `tier` in `elapsed` against `limit`: the new best tier and whether the timer was beaten.
function N.climb(best, tier, elapsed, limit)
    if elapsed > limit then
        return best, false
    end
    local reach = tier + ((elapsed <= limit / 2) and 2 or 1)
    return math.max(best, reach), true
end

function N.health_mult(tier)
    return 1 + 0.12 * (tier - 1)
end

function N.damage_mult(tier)
    return 1 + 0.08 * (tier - 1)
end

function N.nightlord_affixes(tier)
    return math.min(5, 1 + math.floor(tier / 4))
end

function N.gear_affixes(tier)
    return math.min(5, 2 + math.floor(tier / 4))
end

function N.gold_cost(level)
    return math.ceil(level * level * K.GOLD_PER_LEVEL2 / 100) * 100
end

local function has(list, k)
    for _, v in ipairs(list or {}) do
        if v == k then
            return true
        end
    end
    return false
end

-- The Souls modifier factors a run's curses and blessings give: { regen = f, ... }.
function N.mod_factors(mods)
    local f = {}
    local function apply(defs, keys)
        for _, k in ipairs(keys) do
            for name, v in pairs(defs[k].mods or {}) do
                f[name] = (f[name] or 1) * v
            end
        end
    end
    apply(K.CURSES, mods.curses)
    apply(K.BLESSINGS, mods.blessings)
    return f
end

-- The lowest level the night opens to: the first pool dungeon's band.
function N.min_level()
    local low
    for _, d in ipairs(K.DUNGEONS) do
        low = math.min(low or d.min, d.min)
    end
    return math.max(1, (low or 1) - K.BAND_BELOW)
end

function N.in_band(d, level)
    return level >= d.min - K.BAND_BELOW and level <= d.max + K.BAND_ABOVE
end

-- Half the draws are a dungeon of the player's level, half any other, never `last` again at once.
-- `heroic`: the party is set to Heroic, and no script can change a copy's difficulty, so only
-- dungeons without a Heroic mode; scaled, those fit every level.
function N.pick_dungeon(level, rnd, heroic, last)
    rnd = rnd or math.random
    local near, far = {}, {}
    for _, d in ipairs(K.DUNGEONS) do
        if d.map ~= last and not (heroic and d.map >= K.FIRST_HEROIC_MAP) then
            local list = N.in_band(d, level) and near or far
            list[#list + 1] = d
        end
    end
    local list = (#far == 0 or (#near > 0 and rnd() < K.BAND_SHARE)) and near or far
    return list[rnd(1, #list)]
end

local function is_heroic(player)
    return player:GetDifficulty(false) ~= 0
end

-- What the crystal offers `player` at `tier`: rolled once, the same until a run opens or they log out.
-- One place for all tiers; a second one for Heroic, so switching back and forth rolls nothing new.
function N.offer(player, tier)
    local low, heroic = player:GetGUIDLow(), is_heroic(player)
    rolled[low] = rolled[low] or {}
    local r = rolled[low][heroic]
    if not r then
        r = { dungeon = N.pick_dungeon(player:GetLevel(), nil, heroic, last_map[low]), tiers = {} }
        rolled[low][heroic] = r
    end
    if not r.tiers[tier] then
        local mods = N.roll_modifiers(tier)
        r.tiers[tier] = { tier = tier, curses = mods.curses, blessings = mods.blessings, dungeon = r.dungeon }
    end
    return r.tiers[tier]
end

local function forget_offers(low)
    offers[low], rolled[low] = nil, nil
end

local function mod_text(mods)
    local parts = {}
    for _, k in ipairs(mods.curses) do
        parts[#parts + 1] = "|cffff4040" .. K.CURSES[k].name .. "|r"
    end
    for _, k in ipairs(mods.blessings) do
        parts[#parts + 1] = "|cff40ff40" .. K.BLESSINGS[k].name .. "|r"
    end
    return table.concat(parts, ", ")
end

-- Items and records -----------------------------------------------------------------------------

local function give(player, entry, count, why)
    local before = player:GetItemCount(entry, true)
    player:AddItem(entry, count)
    local got = player:GetItemCount(entry, true) - before
    if got < count then
        SendMail(why or "Nightfall", "Your bags were full, so it came by mail.", player:GetGUIDLow(), 0,
            K.MAIL_STATIONERY_DEFAULT, 0, 0, 0, entry, count - got)
    end
end

local function give_sigil(player, n, why)
    give(player, K.SIGIL, n or 1, why)
end

local function ensure_tables()
    -- CharDBQuery, not Execute: the CREATE must be done before the SELECTs below run (a query on a
    -- missing table makes AzerothCore abort the worldserver).
    CharDBQuery("CREATE TABLE IF NOT EXISTS `rw_nightfall` (`guid` INT UNSIGNED NOT NULL PRIMARY KEY,"
        .. " `best_tier` INT UNSIGNED NOT NULL DEFAULT 1, `runs` INT UNSIGNED NOT NULL DEFAULT 0,"
        .. " `clears` INT UNSIGNED NOT NULL DEFAULT 0, `fastest_ms` INT UNSIGNED NOT NULL DEFAULT 0)")
    CharDBQuery("CREATE TABLE IF NOT EXISTS `rw_nightfall_run` (`opener` INT UNSIGNED NOT NULL PRIMARY KEY,"
        .. " `tier` INT UNSIGNED NOT NULL, `paid` VARCHAR(8) NOT NULL, `gold` INT UNSIGNED NOT NULL DEFAULT 0,"
        .. " `started` BIGINT UNSIGNED NOT NULL DEFAULT 0)")
end

function N.best(low)
    if best_cache[low] then
        return best_cache[low]
    end
    local q = CharDBQuery("SELECT `best_tier` FROM `rw_nightfall` WHERE `guid` = " .. low)
    best_cache[low] = q and math.max(1, q:GetUInt32(0)) or 1
    return best_cache[low]
end

local function record(low, best, cleared, elapsed)
    best_cache[low] = best
    CharDBExecute(string.format("INSERT INTO `rw_nightfall` (`guid`, `best_tier`, `runs`, `clears`, `fastest_ms`)"
        .. " VALUES (%d, %d, 1, %d, %d) ON DUPLICATE KEY UPDATE `best_tier` = GREATEST(`best_tier`, %d),"
        .. " `runs` = `runs` + 1, `clears` = `clears` + %d,"
        .. " `fastest_ms` = IF(%d > 0 AND (`fastest_ms` = 0 OR %d < `fastest_ms`), %d, `fastest_ms`)",
        low, best, cleared and 1 or 0, cleared and elapsed or 0, best, cleared and 1 or 0,
        cleared and elapsed or 0, elapsed, elapsed))
end

-- A run cut short by a reload or a restart: mail its price back.
local function refund_rows()
    local q = CharDBQuery("SELECT `opener`, `tier`, `paid`, `gold` FROM `rw_nightfall_run`")
    if not q then
        return 0
    end
    local n = 0
    repeat
        local low, tier, paid, gold = q:GetUInt32(0), q:GetUInt32(1), q:GetString(2), q:GetUInt32(3)
        local text = string.format("Your tier %d expedition was cut short when the world shifted. Its price comes back.", tier)
        if paid == "sigil" then
            SendMail("Nightfall", text, low, 0, K.MAIL_STATIONERY_DEFAULT, 0, 0, 0, K.SIGIL, 1)
        else
            SendMail("Nightfall", text, low, 0, K.MAIL_STATIONERY_DEFAULT, 0, gold, 0)
        end
        n = n + 1
    until not q:NextRow()
    CharDBExecute("DELETE FROM `rw_nightfall_run`")
    return n
end

local function sql_text(s)
    return "'" .. tostring(s):gsub("'", "''") .. "'"
end

-- The Sigil: one stackable item row, made live through the rw_native bridge.
local function ensure_item()
    if GetItemTemplate(K.SIGIL) then
        return true
    end
    if not WorldDBQuery("SELECT 1 FROM `item_template` WHERE `entry` = " .. K.SIGIL) then
        local function display(entry)
            local q = WorldDBQuery("SELECT `displayid` FROM `item_template` WHERE `entry` = " .. entry)
            return q and q:GetUInt32(0) or nil
        end
        WorldDBQuery(string.format("INSERT INTO `item_template` (`entry`, `class`, `subclass`,"
            .. " `SoundOverrideSubclass`, `name`, `displayid`, `Quality`, `BuyCount`, `BuyPrice`, `SellPrice`,"
            .. " `InventoryType`, `AllowableClass`, `AllowableRace`, `ItemLevel`, `maxcount`, `stackable`,"
            .. " `bonding`, `description`, `Material`)"
            .. " VALUES (%d, 15, 0, -1, %s, %d, 4, 1, 0, 2500, 0, -1, -1, 1, 0, 20, 0, %s, 4)",
            K.SIGIL, sql_text("Nightfall Sigil"), display(K.SIGIL_LOOK) or display(K.SIGIL_FALLBACK_LOOK) or 0,
            sql_text("Opens a Nightfall expedition of tier 2 or higher at an Unstable Rift Crystal.")))
    end
    if type(rw_native_apply) ~= "function" then
        trace("the Sigil is not live: the rw_native bridge is not loaded")
        return false
    end
    local ok, why = rw_native_apply("item_template", K.SIGIL)
    if not ok then
        trace("the Sigil is not live: %s", tostring(why))
    end
    return ok
end

-- The crystals ----------------------------------------------------------------------------------

-- The spot a crystal stands on, or nil for an old one.
local function spot_at(map, x, y, z)
    for _, ob in ipairs(obelisks) do
        if ob.map == map and math.abs(ob.x - x) < K.OBELISK_SAME_YARDS and math.abs(ob.y - y) < K.OBELISK_SAME_YARDS
            and math.abs(ob.z - z) < K.OBELISK_SAME_YARDS then
            return ob
        end
    end
    return nil
end

-- One crystal in the world: a placed one is put at its size, an old one deleted (world and DB). An
-- object's guid is made new at every load, so old ones are found by looking, not by spawn id.
local function tend_obelisk(object)
    local map, x, y, z = object:GetMapId(), object:GetX(), object:GetY(), object:GetZ()
    local ob = spot_at(map, x, y, z)
    if ob then
        object:SetScale(K.OBELISK_SCALE)
        if not ob.seen then
            ob.seen = true
            trace("rift crystal stands in the world at %s", ob.name)
        end
    else
        object:RemoveFromWorld(true)
        trace("old rift crystal removed on map %d at %.1f %.1f %.1f", map, x, y, z)
    end
end

local function saved(ob)
    return WorldDBQuery(string.format("SELECT `guid` FROM `gameobject` WHERE `id` = %d AND `map` = %d"
        .. " AND ABS(`position_x` - %f) < %f AND ABS(`position_y` - %f) < %f AND ABS(`position_z` - %f) < %f LIMIT 1",
        K.OBELISK, ob.map, ob.x, K.OBELISK_SAME_YARDS, ob.y, K.OBELISK_SAME_YARDS, ob.z,
        K.OBELISK_SAME_YARDS)) ~= nil
end

local function place_obelisk(ob)
    local ok, object = pcall(PerformIngameSpawn, K.SPAWN_TYPE_GAMEOBJECT, K.OBELISK, ob.map, 0,
        ob.x, ob.y, ob.z, ob.o, true)
    if not ok or not object then
        if not ob.failed then
            ob.failed = true
            trace("RIFT CRYSTAL NOT PLACED at %s (map %d, %.1f %.1f %.1f): %s; tried again every %d s", ob.name,
                ob.map, ob.x, ob.y, ob.z, ok and "the spawn returned nothing" or tostring(object),
                K.OBELISK_RETRY_MS / 1000)
        end
        return
    end
    ob.spawned = true
    trace("rift crystal placed at %s (map %d, %.1f %.1f %.1f)", ob.name, ob.map, ob.x, ob.y, ob.z)
    local around = object:GetGameObjectsInRange(K.OBELISK_SCAN_YARDS, K.OBELISK) or {}
    tend_obelisk(object)
    for _, other in ipairs(around) do
        tend_obelisk(other)
    end
end

local function spawn_obelisks()
    if #obelisks == 0 then
        local rows = 0
        for _, spot in ipairs(K.OBELISK_SPOTS) do
            local ob = { name = spot.name, map = spot.map, x = spot.x, y = spot.y, z = spot.z, o = spot.o }
            ob.spawned = saved(ob)
            rows = rows + (ob.spawned and 1 or 0)
            obelisks[#obelisks + 1] = ob
        end
        PrintInfo(string.format("[nightfall] rift crystals: %d spots, %d already saved", #obelisks, rows))
    end
    for _, ob in ipairs(obelisks) do
        if not ob.spawned then
            place_obelisk(ob)
        end
    end
    for _, player in ipairs(GetPlayersInWorld() or {}) do
        for _, object in ipairs(player:GetGameObjectsInRange(K.OBELISK_SCAN_YARDS, K.OBELISK) or {}) do
            tend_obelisk(object)
        end
        for _, ob in ipairs(obelisks) do
            if not ob.seen and not ob.missed and ob.map == player:GetMapId()
                and math.abs(ob.x - player:GetX()) < K.OBELISK_NEAR_YARDS
                and math.abs(ob.y - player:GetY()) < K.OBELISK_NEAR_YARDS then
                ob.missed = true
                trace("RIFT CRYSTAL MISSING at %s: %s stands near and the world has none", ob.name, player:GetName())
            end
        end
    end
end

-- Says where the nearest crystal on this continent is and marks it on the minimap and world map, as a
-- guard's directions do.
local function point_the_way(player)
    local best, gap
    for _, ob in ipairs(K.OBELISK_SPOTS) do
        if ob.map == player:GetMapId() then
            local d = math.sqrt((ob.x - player:GetX()) ^ 2 + (ob.y - player:GetY()) ^ 2)
            if not gap or d < gap then
                best, gap = ob, d
            end
        end
    end
    if not best then
        say(player, "Rift crystals stand outside the inns of the old capitals and the first towns.")
        return
    end
    player:GossipSendPOI(best.x, best.y, K.POI_ICON, K.POI_FLAGS, 0, "Rift crystal")
    say(player, string.format("The nearest rift crystal is outside the inn in %s, %d yards away. It is marked on your map.",
        best.name, math.floor(gap + 0.5)))
end

-- Runs ------------------------------------------------------------------------------------------

local function run_key(map, instance)
    return map .. ":" .. instance
end

local function player_of(guid)
    return GetPlayerByGUID(guid)
end

local function in_run(run, player)
    return player and run.instance ~= nil and player:GetMapId() == run.map and player:GetInstanceId() == run.instance
end

-- Every member online, as { low, player }.
local function online(run)
    local out = {}
    for low, m in pairs(run.members) do
        local p = player_of(m.guid)
        if p then
            out[#out + 1] = { low = low, player = p, m = m }
        end
    end
    return out
end

local function tell(run, text)
    for _, o in ipairs(online(run)) do
        say(o.player, text)
    end
end

local function warn(run, text)
    for _, o in ipairs(online(run)) do
        local p = o.player
        if p.SendAreaTriggerMessage then
            p:SendAreaTriggerMessage(text)
        end
        say(p, text)
    end
end

local function limit_of(run)
    return K.TIMER_MS + (has(run.blessings, "long_night") and K.LONG_NIGHT_MS or 0)
end

-- Time spent so far, with the death penalties.
local function spent(run, now)
    return (now - run.started) + run.penalty
end

local function set_rules(run)
    local k = run_key(run.map, run.instance)
    local chance = {}
    for t, v in pairs(K.CHANCE) do
        chance[t] = v * (has(run.curses, "swarming") and 2 or 1)
    end
    N.rules[k] = { chance = chance, min_affixes = K.MIN_AFFIXES,
        extra_affixes = has(run.curses, "bloodmoon") and 1 or 0, health_mult = N.health_mult(run.tier) }
    N.damage[k] = N.damage_mult(run.tier) * (has(run.curses, "cruel_night") and 1.15 or 1)
end

local function clear_rules(run)
    if run.instance then
        local k = run_key(run.map, run.instance)
        N.rules[k], N.damage[k] = nil, nil
    end
end

local function map_of(run)
    return run.instance and GetMapById(run.map, run.instance)
end

-- Put every creature the run scaled back to its own pool (a promoted one is the bosses script's).
local function restore_creatures(run)
    local map = map_of(run)
    local B = RUSTWRATH_SOULS_BOSSES
    for ck, s in pairs(run.scaled) do
        local c = map and map:GetWorldObject(s.guid)
        if c and c:IsAlive() and not (B and B.promoted[ck]) then
            local health = math.min(c:GetHealth(), s.max)
            c:SetMaxHealth(s.max)
            c:SetHealth(health)
        end
        N.base_health[ck] = nil
    end
    run.scaled = {}
end

local function despawn_nightlord(run)
    local map = map_of(run)
    local c = map and run.nightlord and map:GetWorldObject(run.nightlord.guid)
    if c and c:IsAlive() then
        c:DespawnOrUnsummon(0)
    end
end

-- Into the dungeon whatever it asks for (level, item level, key, quest, achievement, progression):
-- the server asks only inside this call, and never a game master. The flag is off again before this
-- returns, so it cannot outlive the call. Returns false (and logs) when the server still refuses.
local function enter(p, door, dungeon)
    local was_gm = p:IsGM()
    local ok, went = pcall(function()
        if not was_gm then
            p:SetGameMaster(true)
        end
        return p:Teleport(door.map, door.x, door.y, door.z, door.o)
    end)
    if not was_gm then
        local off, err = pcall(function() p:SetGameMaster(false) end)
        if not off or p:IsGM() then
            trace("GM FLAG NOT CLEARED on %d: %s", p:GetGUIDLow(), tostring(err))
        end
    end
    if not ok or went == false then
        trace("TELEPORT REFUSED: %s (%d, level %d) to %s (map %d): %s", p:GetName(), p:GetGUIDLow(), p:GetLevel(),
            tostring(dungeon), door.map, ok and "the server said no" or tostring(went))
        return false
    end
    return true
end

-- Everyone in the dungeon, and a ghost of the run released outside (its corpse lies in a copy about
-- to be let go), is raised and taken back to where the run was opened.
local function send_back(run)
    for _, o in ipairs(online(run)) do
        local b = o.m.back
        if b and (in_run(run, o.player) or (run.instance == nil and o.player:GetMapId() == run.map) or (run.dead[o.low] and not o.player:IsAlive())) then
            if not o.player:IsAlive() then
                o.player:ResurrectPlayer(K.RESURRECT_SHARE)
            end
            o.player:Teleport(b.map, b.x, b.y, b.z, b.o)
        end
    end
end

-- The run is over: everyone back, the world as it was, the records gone. `refund` keeps the run row
-- (a reload: the load mails the price back).
local function end_run(run, keep_row)
    send_back(run)
    restore_creatures(run)
    despawn_nightlord(run)
    clear_rules(run)
    if run.instance then
        runs[run_key(run.map, run.instance)] = nil
    end
    pending[run.opener] = nil
    for low in pairs(run.members) do
        if member_of[low] == run then
            member_of[low] = nil
        end
    end
    if not keep_row then
        CharDBExecute("DELETE FROM `rw_nightfall_run` WHERE `opener` = " .. run.opener)
    end
    run.state = "over"
    trace("run of %d (tier %d) over", run.opener, run.tier)
end

function N.abandon(run, why)
    tell(run, "|cffff4040The expedition is abandoned: " .. why .. ".|r")
    for low in pairs(run.members) do
        record(low, N.best(low), false, 0)
    end
    end_run(run)
end

-- The price back, for a run that never got in.
local function refund(run, why)
    local opener = player_of(run.members[run.opener].guid)
    if opener then
        if run.paid == "sigil" then
            give_sigil(opener, 1, "Nightfall")
        else
            opener:ModifyMoney(run.gold)
        end
        say(opener, "The rift would not take you (" .. why .. "). Its price comes back.")
    else
        if run.paid == "sigil" then
            SendMail("Nightfall", "The rift would not take you. Its price comes back.", run.opener, 0,
                K.MAIL_STATIONERY_DEFAULT, 0, 0, 0, K.SIGIL, 1)
        else
            SendMail("Nightfall", "The rift would not take you. Its price comes back.", run.opener, 0,
                K.MAIL_STATIONERY_DEFAULT, 0, run.gold, 0)
        end
    end
    trace("run of %d refunded: %s, %s (%s)", run.opener, run.paid == "gold" and money_text(run.gold) or run.paid,
        opener and "in hand" or "by mail", why)
    end_run(run)
end

-- Opening ---------------------------------------------------------------------------------------

local function party_of(opener)
    local out = { opener }
    local group = opener:GetGroup()
    if not group then
        return out
    end
    for _, p in ipairs(group:GetMembers() or {}) do
        if p ~= opener and p:GetGUIDLow() ~= opener:GetGUIDLow() and p:IsInWorld() and p:IsAlive()
            and p:GetMapId() == opener:GetMapId() and opener:GetDistance(p) <= K.PARTY_YARDS then
            out[#out + 1] = p
        end
    end
    return out
end

local function entrance(map)
    local q = WorldDBQuery(string.format("SELECT `target_position_x`, `target_position_y`, `target_position_z`,"
        .. " `target_orientation` FROM `areatrigger_teleport` WHERE `target_map` = %d ORDER BY RAND() LIMIT 1", map))
    if not q then
        return nil
    end
    return { map = map, x = q:GetFloat(0), y = q:GetFloat(1), z = q:GetFloat(2), o = q:GetFloat(3) }
end

-- Opens a run of `offer.tier` for `opener` and its party near. Returns the run, or nil and why.
-- `free` (the GM command) skips the price and the unlock. Nil without a why: refunded and told.
function N.open(opener, offer, free)
    local low = opener:GetGUIDLow()
    local tier = offer.tier
    if member_of[low] then
        return nil, "you are already on an expedition"
    end
    if not souls_on(opener) then
        return nil, "only those who fight in the Souls way may enter"
    end
    if opener:GetLevel() < N.min_level() then
        return nil, string.format("the night opens to those of level %d and above", N.min_level())
    end
    if opener:IsInCombat() then
        return nil, "not while you fight"
    end
    if not free and (tier < 1 or tier > N.best(low)) then
        return nil, string.format("tier %d is beyond you: your best is tier %d", tier, N.best(low))
    end
    -- A Dungeon Finder group would be paid the Finder's reward again for a run's last boss.
    local group = opener:GetGroup()
    if group and type(group.IsLFGGroup) == "function" and group:IsLFGGroup() then
        return nil, "leave your Dungeon Finder group first"
    end
    local party = party_of(opener)
    for _, p in ipairs(party) do
        if IN_POOL[p:GetMapId()] then
            return nil, p:GetName() .. " still stands inside a dungeon"
        end
        if member_of[p:GetGUIDLow()] then
            return nil, p:GetName() .. " is already on an expedition"
        end
    end
    local dungeon = offer.dungeon
    if not dungeon or (is_heroic(opener) and dungeon.map >= K.FIRST_HEROIC_MAP) then
        dungeon = N.pick_dungeon(opener:GetLevel(), nil, is_heroic(opener), last_map[low])
    end
    local door = entrance(dungeon.map)
    if not door then
        forget_offers(low)
        return nil, "no road leads to " .. dungeon.name
    end
    local paid, gold = "free", 0
    if not free then
        if tier == 1 then
            gold = N.gold_cost(opener:GetLevel())
            if opener:GetCoinage() < gold then
                return nil, "a tier 1 expedition costs " .. money_text(gold)
            end
            opener:ModifyMoney(-gold)
            paid = "gold"
        else
            if not opener:HasItem(K.SIGIL, 1) then
                return nil, "a tier " .. tier .. " expedition needs a Nightfall Sigil"
            end
            opener:RemoveItem(K.SIGIL, 1)
            paid = "sigil"
        end
    end
    local run = { opener = low, tier = tier, curses = offer.curses, blessings = offer.blessings,
        map = dungeon.map, dungeon = dungeon.name, door = door, members = {}, paid = paid, gold = gold,
        meter = 0, told = {}, warned = {}, counted = {}, scaled = {}, dead = {}, penalty = 0,
        asked_at = now_ms(), state = "pending", killed_entries = {},
        place = dungeon, level = opener:GetLevel(), fitted = {} }
    local leader = opener:GetGroup() and opener:GetGroup():GetLeaderGUID()
    for _, p in ipairs(party) do
        local plow = p:GetGUIDLow()
        run.members[plow] = { guid = p:GetGUID(), bot = is_bot(p), name = p:GetName(),
            back = { map = p:GetMapId(), x = p:GetX(), y = p:GetY(), z = p:GetZ(), o = p:GetO() } }
        member_of[plow] = run
        p:UnbindInstance(dungeon.map, 0)
    end
    -- A group enters its leader's copy: clear the leader's save too, wherever the leader is.
    local lp = leader and player_of(leader)
    if lp and not run.members[lp:GetGUIDLow()] then
        lp:UnbindInstance(dungeon.map, 0)
    end
    pending[low] = run
    last_map[low] = dungeon.map
    forget_offers(low)
    trace("run of %d opened: tier %d, %s (map %d), %d members, %s", low, tier, dungeon.name, dungeon.map,
        #party, mod_text(offer))
    local taken = string.format("The rift takes you to %s.", dungeon.name)
    say(opener, "|cff9482c9" .. taken .. "|r")
    if not enter(opener, door, dungeon.name) then
        refund(run, "the way into " .. dungeon.name .. " is shut")
        return nil
    end
    -- Written after the teleport, so a refusal never races its own refund row.
    if paid ~= "free" then
        CharDBExecute(string.format("REPLACE INTO `rw_nightfall_run` (`opener`, `tier`, `paid`, `gold`, `started`)"
            .. " VALUES (%d, %d, '%s', %d, %d)", low, tier, paid, gold, os.time()))
    end
    return run
end

-- The opener stands in the dungeon: the run is keyed by its copy, the rest follow.
local function arrive(run, opener, now)
    run.instance = opener:GetInstanceId()
    run.state = "running"
    run.started = now
    runs[run_key(run.map, run.instance)] = run
    pending[run.opener] = nil
    set_rules(run)
    for low, m in pairs(run.members) do
        if low ~= run.opener then
            local p = player_of(m.guid)
            if p and not enter(p, run.door, run.dungeon) then
                tell(run, m.name .. " could not follow.")
                run.members[low] = nil
                member_of[low] = nil
            end
        end
    end
    local minutes = math.floor(limit_of(run) / 60000)
    tell(run, string.format("|cff9482c9Night falls over %s. Tier %d, %d minutes. %s.|r", run.dungeon, run.tier,
        minutes, mod_text(run)))
end

local function poll_pending(now)
    for _, run in pairs(pending) do
        local opener = player_of(run.members[run.opener].guid)
        if opener and opener:GetMapId() == run.map then
            arrive(run, opener, now)
        elseif now - run.asked_at > (opener and K.ARRIVE_GIVE_UP_MS or K.LOADING_GIVE_UP_MS) then
            refund(run, opener and "the way stayed shut" or "you left")
        end
    end
end

-- The run's tick --------------------------------------------------------------------------------

-- A Souls modifier this script keeps on a player; another source's live value is left alone.
local function keep_mod(player, name, value)
    local S = RUSTWRATH_SOULS
    if not S or type(S.modify) ~= "function" then
        return
    end
    local k = key(player:GetGUID())
    local mine = ours[player:GetGUIDLow() .. name]
    local current = type(S.mod) == "function" and S.mod(k, name) or nil
    if current == nil or current == mine then
        S.modify(player, name, value, K.MOD_REFRESH_MS)
        ours[player:GetGUIDLow() .. name] = value
    end
end

local function keep_mods(run, player)
    local f = N.mod_factors(run)
    for _, name in ipairs(K.MOD_NAMES) do
        if f[name] then
            keep_mod(player, name, math.floor(100 * f[name] + 0.5))
        end
    end
end

-- Scales an unpromoted creature the run meets, once; a creature mid-fight waits.
-- AutoBalance sets a new pool when the party size changes (members arriving or leaving): a creature
-- whose pool is no longer the one this script set is scaled again from the new one.
local function scale(run, creature)
    local B = RUSTWRATH_SOULS_BOSSES
    local ck = key(creature:GetGUID())
    if (B and B.promoted[ck]) or creature:IsInCombat() then
        return
    end
    local s = run.scaled[ck]
    local max = creature:GetMaxHealth()
    if s and max == s.to then
        return
    end
    if not s and (K.SKIP_TYPES[creature:GetCreatureType() or 0] or (creature:GetNPCFlags() or 0) ~= 0) then
        return
    end
    local m = N.health_mult(run.tier)
    local new = math.floor(max * m)
    run.scaled[ck] = { guid = creature:GetGUID(), max = max, to = new }
    N.base_health[ck] = max
    if new ~= max then
        creature:SetMaxHealth(new)
        creature:SetHealth(new)
    end
end

local base_hp = {}
local function base_health(level)
    if not base_hp[level] then
        local q = WorldDBQuery(string.format("SELECT `%s` FROM `creature_classlevelstats` WHERE `class` = 1"
            .. " AND `level` = %d", level > 70 and "basehp2" or level > 60 and "basehp1" or "basehp0", level))
        base_hp[level] = q and q:GetUInt32(0) or 0
    end
    return base_hp[level]
end

-- A creature AutoBalance leaves at its own level. True when it was sent away.
local function fit_unscaled(run, creature)
    local how = K.UNSCALED[creature:GetEntry()]
    if not how or creature:IsInCombat() then
        return false
    end
    local level, own = N.run_level(run), creature:GetLevel()
    if how == "away" then
        if level < K.AWAY_BELOW then
            creature:DespawnOrUnsummon(0)
            return true
        end
    elseif own < level - K.LOOT_BELOW then
        local from, to = base_health(own), base_health(level)
        if from > 0 and to > 0 then
            local max = math.floor(creature:GetMaxHealth() * to / from)
            creature:SetLevel(level)
            creature:SetMaxHealth(max)
            creature:SetHealth(max)
        end
    end
    return false
end

local function heal(player, share)
    local max = player:GetMaxHealth()
    player:SetHealth(math.min(max, player:GetHealth() + math.floor(max * share)))
end

-- Raises the Nightlord near the opener (or any member in the dungeon).
local function raise_nightlord(run)
    local entry, best = nil, -1
    for e, level in pairs(run.killed_entries) do
        if level > best then
            entry, best = e, level
        end
    end
    local anchor
    for _, o in ipairs(online(run)) do
        if in_run(run, o.player) and o.player:IsAlive() and (not anchor or o.low == run.opener) then
            anchor = o.player
        end
    end
    if not anchor then
        return false
    end
    if not entry then
        -- Nothing slain yet (the GM's meter): the strongest creature still standing near.
        for _, c in ipairs(anchor:GetCreaturesInRange(K.SCAN_YARDS, 0, 1, 1) or {}) do
            if not c:IsDungeonBoss() and (c:GetRank() or 0) < 3 and c:GetLevel() > best then
                entry, best = c:GetEntry(), c:GetLevel()
            end
        end
    end
    if not entry then
        return false
    end
    local x, y, z = anchor:GetRelativePoint(K.NIGHTLORD_YARDS, 0)
    local c = anchor:SpawnCreature(entry, x or anchor:GetX(), y or anchor:GetY(), z or anchor:GetZ(),
        anchor:GetO() + math.pi, K.NIGHTLORD_SUMMON, 0)
    if not c then
        return false
    end
    local B = RUSTWRATH_SOULS_BOSSES
    local affixes = {}
    if B and B.K then
        local order = {}
        for i, a in ipairs(B.K.AFFIX_ORDER) do
            order[i] = a
        end
        affixes = draw(order, N.nightlord_affixes(run.tier), math.random)
    end
    if B and type(B.promote) == "function" then
        B.promote(c, "boss", { affixes = affixes, health_mult = K.NIGHTLORD_HEALTH * N.health_mult(run.tier),
            no_roam = true })
    end
    run.nightlord = { guid = c:GetGUID(), ck = key(c:GetGUID()), name = c:GetName() }
    warn(run, string.format("Nightlord %s rises!", c:GetName()))
    trace("run of %d: Nightlord %s (entry %d, affixes %s)", run.opener, c:GetName(), entry, table.concat(affixes, ","))
    return true
end

local function add_points(run, n)
    local before = run.meter
    run.meter = math.min(K.METER_NEED, run.meter + n)
    for _, at in ipairs(K.METER_TELL) do
        if before < at and run.meter >= at and not run.told[at] then
            run.told[at] = true
            tell(run, string.format("The night deepens: %d %%.", at))
        end
    end
end

-- Loot for the player's level --------------------------------------------------------------------

-- The party's highest real player; the opener's level when none is in the world.
function N.run_level(run)
    local level
    for _, o in ipairs(online(run)) do
        if not o.m.bot then
            level = math.max(level or 0, o.player:GetLevel())
        end
    end
    return level or run.level
end

-- The level loot is brought to, or nil where the dungeon's own fits.
function N.loot_level(run)
    local level = N.run_level(run)
    return not N.in_band(run.place, level) and level or nil
end

-- What the corpse needs to know of an item, kept: whether it is gear to swap, and whether its drop has
-- a condition (shown to some players only).
local item_info = {}
local function info_of(entry)
    local i = item_info[entry]
    if not i then
        local q = WorldDBQuery(string.format("SELECT `Quality`, `RequiredLevel`, (`class` IN (2, 4)"
            .. " AND `Quality` BETWEEN 2 AND 4 AND `InventoryType` NOT IN (0, 4, 19) AND `bonding` < 4"
            .. " AND `startquest` = 0), EXISTS (SELECT 1 FROM `conditions` c"
            .. " WHERE c.`SourceTypeOrReferenceId` IN (1, 10) AND c.`SourceEntry` = %d)"
            .. " FROM `item_template` WHERE `entry` = %d", entry, entry))
        i = q and { quality = q:GetUInt32(0), level = q:GetUInt32(1), gear = q:GetUInt32(2) == 1,
            conditional = q:GetUInt32(3) == 1 } or { conditional = true }
        item_info[entry] = i
    end
    return i
end

local own_level = {}
local function template_level(entry)
    if not own_level[entry] then
        local q = WorldDBQuery("SELECT `maxlevel` FROM `creature_template` WHERE `entry` = " .. entry)
        own_level[entry] = q and q:GetUInt32(0) or 0
    end
    return own_level[entry]
end

-- Gear on the corpse becomes gear of the same quality for `level`. The server finds group-only and
-- free-for-all loot by its place in the list, so from the first swapped item on everything is taken
-- out and put back in order. A drop with a condition would lose it that way: gear before one stays.
local function fit_items(loot, level, random_gear)
    local items = loot:GetItems() or {}
    local from
    for i = #items, 1, -1 do
        local it = items[i]
        local info = info_of(it.id)
        if info.conditional or it.is_looted then
            break
        end
        if info.gear and (info.level > level or info.level < level - K.LOOT_BELOW) then
            it.new = random_gear(level, info.quality)
            from = it.new and i or from
        end
    end
    if not from then
        return 0
    end
    -- Taking one out takes every one of its kind, quest loot included: start after the last such pair.
    local elsewhere = {}
    for _, it in ipairs(loot:GetQuestItems() or {}) do
        elsewhere[it.id] = true
    end
    for i = 1, from - 1 do
        elsewhere[items[i].id] = true
    end
    for i = from, #items do
        if elsewhere[items[i].id] then
            for k = from, i do
                elsewhere[items[k].id] = true
            end
            from = i + 1
        end
    end
    local left, swapped = loot:GetUnlootedCount(), 0
    for i = from, #items do
        loot:RemoveItem(items[i].id)
    end
    for i = from, #items do
        local it = items[i]
        if it.new then
            swapped = swapped + 1
            loot:AddItem(it.new, 1, 1, 100, 1, false, false)
        else
            loot:AddItem(it.id, it.count, it.count, 100, 1, false, false)
        end
    end
    loot:SetUnlootedCount(left)
    return swapped
end

-- The corpse of a creature slain in a far-off dungeon: its gear and coins for the party's level.
-- Returns that level, or nil when the corpse is as it should be. Once per corpse: the bosses script
-- asks before it adds a promoted creature's spoils, and this script's own kill event may come first.
function N.fit_corpse(creature)
    local run = runs[run_key(creature:GetMapId(), creature:GetInstanceId())]
    if not run then
        return nil
    end
    local ck = key(creature:GetGUID())
    if run.fitted[ck] ~= nil then
        return run.fitted[ck] or nil
    end
    local level = N.loot_level(run)
    run.fitted[ck] = level or false
    local B = RUSTWRATH_SOULS_BOSSES
    local loot = level and creature:GetLoot()
    if not loot then
        return level
    end
    local ok, done = pcall(function()
        local gold, own = loot:GetMoney(), template_level(creature:GetEntry())
        if gold > 0 and own > 0 then
            loot:SetMoney(math.max(1, math.floor(gold * (level / own) ^ 2)))
        end
        return B and type(B.random_gear) == "function" and fit_items(loot, level, B.random_gear) or 0
    end)
    if not ok then
        trace("loot of %s not fitted: %s", ck, tostring(done))
    elseif done > 0 then
        trace("loot of %s: %d pieces for level %d", ck, done, level)
    end
    return level
end

local function on_kill(_, _, killed)
    if killed then
        N.fit_corpse(killed)
    end
end

-- The cache --------------------------------------------------------------------------------------

local function pay_cache(run, player, nightlord, beaten)
    local mult = N.multiplier(run.tier, #run.curses, beaten)
    local level = player:GetLevel()
    local copper = math.floor(level * 50 * 100 * mult) * (has(run.blessings, "gilded") and 2 or 1)
    player:ModifyMoney(copper)
    local B = RUSTWRATH_SOULS_BOSSES
    local cats = math.floor(mult * 2) * (has(run.blessings, "hunters_moon") and 2 or 1)
    local parts = { money_text(copper) }
    if B and type(B.give_catalyst) == "function" then
        parts[#parts + 1] = string.format("%d catalyst%s", cats, cats == 1 and "" or "s")
        for _ = 1, cats do
            B.give_catalyst(player, "rare")
        end
        if math.random() < math.min(0.5, 0.05 * run.tier) then
            B.give_catalyst(player, "legendary")
        end
    end
    local C = RustWrathCharms
    if C and type(C.give_charm) == "function" then
        local r = math.random()
        local kind = (run.tier >= 8 and r < 0.03 and "unique") or (run.tier >= 5 and r < 0.23 and "grand")
            or (math.random() < 0.1 * run.tier and "large") or "small"
        local got = C.give_charm(player, kind, level)
        if not got and kind == "unique" then
            got = C.give_charm(player, "grand", level)
        end
        if got ~= false then
            parts[#parts + 1] = "a charm"
        end
    end
    if B and type(B.give_gear) == "function" and nightlord then
        B.give_gear(player, nightlord, 3, N.gear_affixes(run.tier), "The Nightfall Cache",
            N.loot_level(run) and level or nil)
    end
    give_sigil(player, 1, "Nightfall")
    parts[#parts + 1] = "a Nightfall Sigil"
    say(player, "|cffffd000The Nightfall Cache: " .. table.concat(parts, ", ", 1, #parts - 1) .. " and "
        .. parts[#parts] .. ".|r")
end

-- The Nightlord fell: pay, climb, and leave in EXIT_MS.
function N.finish(run, nightlord, now)
    local elapsed = spent(run, now)
    local limit = limit_of(run)
    run.state = "done"
    run.exit_at = now + K.EXIT_MS
    for _, o in ipairs(online(run)) do
        -- In the dungeon, or fallen in it (a ghost on its way back still earned the cache).
        if not o.m.bot and (in_run(run, o.player) or run.dead[o.low]) then
            local old = N.best(o.low)
            local best, beaten = N.climb(old, run.tier, elapsed, limit)
            pay_cache(run, o.player, nightlord, beaten)
            record(o.low, best, true, beaten and elapsed or 0)
            if beaten then
                say(o.player, string.format("|cff40ff40Cleared in %d:%02d. Your best tier is now %d.|r",
                    math.floor(elapsed / 60000), math.floor(elapsed / 1000) % 60, best))
            else
                say(o.player, string.format("|cffff8040Cleared, but the night outlasted you (%d:%02d). No climb this time.|r",
                    math.floor(elapsed / 60000), math.floor(elapsed / 1000) % 60))
            end
        end
    end
    CharDBExecute("DELETE FROM `rw_nightfall_run` WHERE `opener` = " .. run.opener)
    tell(run, "Dawn comes in a minute: the rift takes you back. (.nightfall leave goes now.)")
    trace("run of %d cleared in %d ms (limit %d)", run.opener, elapsed, limit)
end

-- Kills: every corpse in reach is counted once, by what it was.
local function count_kills(run, player, now)
    local B = RUSTWRATH_SOULS_BOSSES
    for _, c in ipairs(player:GetCreaturesInRange(K.SCAN_YARDS, 0, 0, 2) or {}) do
        local ck = key(c:GetGUID())
        if not run.counted[ck] then
            run.counted[ck] = true
            if run.nightlord and ck == run.nightlord.ck then
                if run.state == "running" then
                    N.finish(run, c, now)
                end
            elseif not K.SKIP_TYPES[c:GetCreatureType() or 0] then
                local was = B and type(B.killed) == "function" and B.killed(ck)
                local tier = was and was.promoted
                local kind = c:IsDungeonBoss() and "dungeon_boss" or (K.POINTS[tier or ""] and tier) or "normal"
                if run.state == "running" then
                    add_points(run, N.meter_points(kind))
                end
                if kind ~= "dungeon_boss" and (c:GetRank() or 0) < 3 and not c:IsWorldBoss() then
                    local e = c:GetEntry()
                    run.killed_entries[e] = math.max(run.killed_entries[e] or 0, c:GetLevel())
                end
                if tier and tier ~= "minion" and has(run.blessings, "second_wind") then
                    for _, o in ipairs(online(run)) do
                        if in_run(run, o.player) and o.player:IsAlive() then
                            heal(o.player, 0.2)
                        end
                    end
                end
            end
        end
    end
end

local function tend_creatures(run, player)
    local watchful = has(run.curses, "watchful")
    local S = RUSTWRATH_SOULS
    for _, c in ipairs(player:GetCreaturesInRange(K.SCAN_YARDS, 0, 1, 1) or {}) do
        local gone = fit_unscaled(run, c)
        if not gone then
            scale(run, c)
        end
        if watchful and not gone and S and type(S.modify) == "function" then
            S.modify(c, "sight", 1.5, K.MOD_REFRESH_MS)
        end
    end
end

-- A death in the run: seen in the dungeon by the tick, or reported there by the kill event (a ghost
-- released before the tick stands at a graveyard outside). A bot's death costs no time.
local function died_in_run(run, low, now, player)
    if run.dead[low] then
        return
    end
    run.dead[low] = now
    local m = run.members[low]
    if m and m.bot then
        return
    end
    if run.state == "running" then
        run.penalty = run.penalty + K.DEATH_PENALTY_MS
    end
    say(player, "You fall. The night takes 30 seconds; you rise again at the entrance.")
end

-- Only those who died in the run are raised and brought back: a member who left and died elsewhere
-- is not dragged into the dungeon.
local function tend_deaths(run, o, now)
    local p = o.player
    if p:IsAlive() then
        run.dead[o.low] = nil
        return
    end
    local at = run.dead[o.low]
    if not at then
        if in_run(run, p) then
            died_in_run(run, o.low, now, p)
        end
    elseif now - at >= K.RESURRECT_MS then
        run.dead[o.low] = nil
        p:ResurrectPlayer(K.RESURRECT_SHARE)
        enter(p, run.door, run.dungeon)
    end
end

local function tend_timer(run, now)
    if run.state ~= "running" then
        return
    end
    local left = limit_of(run) - spent(run, now)
    for _, at in ipairs(K.WARN_AT) do
        if left <= at and left > 0 and not run.warned[at] then
            run.warned[at] = true
            warn(run, string.format("%d minute%s left.", at / 60000, at == 60000 and "" or "s"))
        end
    end
    if left <= 0 and not run.warned.out then
        run.warned.out = true
        warn(run, "The night has outlasted you: no climb this time, and a lighter cache.")
    end
end

local function tick_run(run, now)
    local here = 0
    for _, o in ipairs(online(run)) do
        local p = o.player
        if in_run(run, p) then
            here = here + 1
            if p:IsAlive() then
                keep_mods(run, p)
                count_kills(run, p, now)
                tend_creatures(run, p)
            end
        end
        tend_deaths(run, o, now)
    end
    if here == 0 then
        run.away_since = run.away_since or now
        if now - run.away_since >= K.ABANDON_MS and run.state == "running" then
            N.abandon(run, "no one stayed in the dungeon")
            return
        end
    else
        run.away_since = nil
    end
    if run.state == "running" and run.meter >= K.METER_NEED and not run.nightlord then
        raise_nightlord(run)
    end
    tend_timer(run, now)
    if run.exit_at and now >= run.exit_at then
        end_run(run)
    end
end

local obelisks_at = 0

local function tick()
    local now = now_ms()
    if now >= obelisks_at then
        obelisks_at = now + K.OBELISK_RETRY_MS
        spawn_obelisks()
    end
    poll_pending(now)
    for _, run in pairs(runs) do
        if run.state ~= "over" then
            local ok, err = pcall(tick_run, run, now)
            if not ok then
                trace("run of %d tick failed: %s", run.opener, tostring(err))
            end
        end
    end
end

-- Hooks for the other scripts ------------------------------------------------------------------

-- Who keeps a Sigil a kill drops: the killer, or for a playerbot its group's leader when that is a
-- real player on the same map (the owner's bots kill most of the Dread and Tyrants).
local function sigil_keeper(killer)
    if not is_bot(killer) then
        return killer
    end
    local group = killer:GetGroup()
    local leader = group and player_of(group:GetLeaderGUID())
    if leader and not is_bot(leader) and leader:GetMapId() == killer:GetMapId() then
        return leader
    end
    return nil
end

function N.on_promoted_kill(killer, tier)
    if not killer or not killer.GetGUIDLow then
        return
    end
    local chance = K.SIGIL_DROP[tier]
    local keeper = chance and sigil_keeper(killer)
    if keeper and math.random() < chance then
        give_sigil(keeper, 1, "Nightfall")
        say(keeper, "|cff9482c9A Nightfall Sigil falls from the corpse.|r Type .nightfall for the way to a rift crystal.")
    end
end

-- A member killed in the run's dungeon (event 8): noted even if the ghost is released at once.
local function on_killed(_, _, killed)
    local run = killed and member_of[killed:GetGUIDLow()]
    if run and run.state ~= "over" and in_run(run, killed) then
        died_in_run(run, killed:GetGUIDLow(), now_ms(), killed)
    end
end

function N.on_bounty_paid(player)
    if player and not is_bot(player) then
        give_sigil(player, 1, "Wanted board")
        say(player, "|cff9482c9The board's keeper adds a Nightfall Sigil.|r Type .nightfall for the way to a rift crystal.")
    end
end

-- The crystal's menu ---------------------------------------------------------------------------

local function show_menu(player)
    local low = player:GetGUIDLow()
    player:GossipClearMenu()
    if not souls_on(player) then
        player:GossipMenuAddItem(0, "The crystal hums, but the night does not answer you.", 0, K.PAGE_NOP)
    else
        local best = N.best(low)
        local sigils = player:GetItemCount(K.SIGIL, true)
        player:GossipMenuAddItem(0, string.format("Best tier: %d. Nightfall Sigils: %d.", best, sigils), 0, K.PAGE_NOP)
        local run = member_of[low]
        if not run and player:GetLevel() < N.min_level() then
            player:GossipMenuAddItem(0, string.format("The night opens to those of level %d and above.", N.min_level()),
                0, K.PAGE_NOP)
        elseif run then
            player:GossipMenuAddItem(0, string.format("Abandon your expedition (tier %d, %s).", run.tier, run.dungeon),
                0, K.PAGE_ABANDON)
        else
            player:GossipMenuAddItem(0, string.format("Open tier 1 (%s).", money_text(N.gold_cost(player:GetLevel()))),
                0, K.OPEN + 1)
            for tier = best, math.max(2, best - K.MENU_TIERS + 1), -1 do
                player:GossipMenuAddItem(0, string.format("Open tier %d (a Nightfall Sigil).", tier), 0, K.OPEN + tier)
            end
        end
    end
    player:GossipMenuAddItem(0, "Close", 0, K.PAGE_CLOSE)
    player:GossipSendMenu(K.NPC_TEXT, player, K.MENU)
end

local function show_offer(player, offer)
    player:GossipClearMenu()
    player:GossipMenuAddItem(0, string.format("Tier %d: creatures %d %% tougher, %d %% harder blows.", offer.tier,
        math.floor((N.health_mult(offer.tier) - 1) * 100 + 0.5), math.floor((N.damage_mult(offer.tier) - 1) * 100 + 0.5)),
        0, K.PAGE_NOP)
    player:GossipMenuAddItem(0, "The rift leads to: " .. offer.dungeon.name .. "."
        .. (N.in_band(offer.dungeon, player:GetLevel()) and "" or " Its creatures and spoils will be of your level."),
        0, K.PAGE_NOP)
    for _, k in ipairs(offer.curses) do
        player:GossipMenuAddItem(0, "|cffa00000Curse:|r " .. K.CURSES[k].name .. ": " .. K.CURSES[k].text .. ".", 0, K.PAGE_NOP)
    end
    for _, k in ipairs(offer.blessings) do
        player:GossipMenuAddItem(0, "|cff006000Blessing:|r " .. K.BLESSINGS[k].name .. ": " .. K.BLESSINGS[k].text .. ".",
            0, K.PAGE_NOP)
    end
    player:GossipMenuAddItem(0, string.format("Enter the night (cache x%.2f).",
        N.multiplier(offer.tier, #offer.curses, true)), 0, K.PAGE_CONFIRM)
    player:GossipMenuAddItem(0, "Back", 0, K.PAGE_BACK)
    player:GossipSendMenu(K.NPC_TEXT, player, K.MENU)
end

local function on_hello(_, player)
    show_menu(player)
    return true
end

local function on_select(_, player, _, _, intid)
    local low = player:GetGUIDLow()
    if intid == K.PAGE_BACK then
        offers[low] = nil
        show_menu(player)
        return
    elseif intid == K.PAGE_NOP then
        if offers[low] then
            show_offer(player, offers[low])
        else
            show_menu(player)
        end
        return
    end
    player:GossipComplete()
    if intid == K.PAGE_ABANDON then
        local run = member_of[low]
        if run and run.state ~= "over" then
            if run.state == "pending" then
                refund(run, "you turned back")
            else
                N.abandon(run, player:GetName() .. " gave it up")
            end
        end
    elseif intid == K.PAGE_CONFIRM then
        local offer = offers[low]
        offers[low] = nil
        -- The difficulty changed while the page was open: another place, so it is shown first.
        if offer and N.offer(player, offer.tier) ~= offer then
            offers[low] = N.offer(player, offer.tier)
            show_offer(player, offers[low])
        elseif offer then
            local run, why = N.open(player, offer)
            if not run and why then
                say(player, "The rift will not open: " .. why .. ".")
            end
        end
    elseif intid > K.OPEN then
        local tier = intid - K.OPEN
        if tier <= N.best(low) then
            offers[low] = N.offer(player, tier)
            show_offer(player, offers[low])
        end
    end
end

-- Commands ---------------------------------------------------------------------------------------

local function status(player)
    local low = player:GetGUIDLow()
    local run = member_of[low]
    say(player, string.format("Best tier %d. Sigils %d.", N.best(low), player:GetItemCount(K.SIGIL, true)))
    if run and run.state == "running" or run and run.state == "done" then
        local left = math.max(0, limit_of(run) - spent(run, now_ms()))
        say(player, string.format("Tier %d in %s: night %d %%, %d:%02d left. %s.", run.tier, run.dungeon, run.meter,
            math.floor(left / 60000), math.floor(left / 1000) % 60, mod_text(run)))
    elseif not run then
        point_the_way(player)
    end
end

local function on_command(_, player, command)
    if not player then
        return
    end
    local words = {}
    for w in tostring(command):gmatch("%S+") do
        words[#words + 1] = w:lower()
    end
    if words[1] ~= "nightfall" then
        return
    end
    local low = player:GetGUIDLow()
    local run = member_of[low]
    if words[2] == "leave" then
        if run and run.state == "done" then
            local m = run.members[low]
            if m and m.back then
                player:Teleport(m.back.map, m.back.x, m.back.y, m.back.z, m.back.o)
            end
        elseif run and run.state ~= "over" then
            if run.state == "pending" then
                refund(run, "you turned back")
            else
                N.abandon(run, player:GetName() .. " left")
            end
        else
            say(player, "You are on no expedition.")
        end
    elseif words[2] == "open" and player:IsGM() then
        local tier = math.max(1, tonumber(words[3]) or 1)
        local mods = N.roll_modifiers(tier)
        local ok, why = N.open(player, { tier = tier, curses = mods.curses, blessings = mods.blessings,
            dungeon = IN_POOL[tonumber(words[4]) or 0] }, true)
        if not ok and why then
            say(player, "Not opened: " .. why .. ".")
        end
    elseif words[2] == "end" and player:IsGM() then
        if run and run.state ~= "over" then
            end_run(run)
        end
    elseif words[2] == "sigil" and player:IsGM() then
        give_sigil(player, math.max(1, tonumber(words[3]) or 1))
    elseif words[2] == "meter" and player:IsGM() then
        if run and run.state == "running" then
            add_points(run, K.METER_NEED)
        end
    else
        status(player)
    end
    return false
end

-- Reload ----------------------------------------------------------------------------------------

-- Everyone goes back and the world is put right; the run rows stay so the next load refunds them.
local function on_close()
    for _, run in pairs(runs) do
        pcall(end_run, run, true)
    end
    for _, run in pairs(pending) do
        pcall(end_run, run, true)
    end
end

N.end_run = end_run
N.tick = tick
N.on_close = on_close
ensure_tables()
-- Saved crystals load at the template's size after a restart: keep it at the crystal's scale.
WorldDBExecute(string.format("UPDATE `gameobject_template` SET `size` = %s WHERE `entry` = %d",
    tostring(K.OBELISK_SCALE), K.OBELISK))
local refunded = refund_rows()
CreateLuaEvent(function()
    local ok, why = pcall(ensure_item)
    if not ok then
        trace("the Sigil failed: %s", tostring(why))
    end
end, 1000, 1)
CreateLuaEvent(tick, K.TICK_MS, 0)
RegisterGameObjectGossipEvent(K.OBELISK, K.GOSSIP_EVENT_ON_HELLO, on_hello)
RegisterPlayerGossipEvent(K.MENU, K.GOSSIP_EVENT_ON_SELECT, on_select)
RegisterPlayerEvent(K.PLAYER_EVENT_ON_COMMAND, on_command)
RegisterPlayerEvent(K.PLAYER_EVENT_ON_KILLED_BY_CREATURE, on_killed)
RegisterPlayerEvent(K.PLAYER_EVENT_ON_KILL_CREATURE, on_kill)
RegisterPlayerEvent(K.PLAYER_EVENT_ON_PET_KILL, on_kill)
RegisterPlayerEvent(K.PLAYER_EVENT_ON_LOGOUT, function(_, player)
    forget_offers(player:GetGUIDLow())
end)
RegisterServerEvent(K.ALE_EVENT_ON_LUA_STATE_CLOSE, on_close)
PrintInfo(string.format("[nightfall] loaded: %d dungeons, %d cut-short runs refunded", #K.DUNGEONS, refunded))
