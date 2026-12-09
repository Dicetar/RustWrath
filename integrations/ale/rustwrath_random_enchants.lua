--[[
RustWrath: random enchants that respect the item's tier and the enchant's level. ALE (Eluna) Lua,
live: no core rebuild, no restart.

Install: copy this file into the server's `run\lua_scripts` folder (ALE auto-reloads it), then
turn the C++ roller off: `RandomEnchants.Enable = 0` in `configs\modules\random_enchants.conf`
and `.reload config`. The module reads that switch on every roll, so the change is live. While
the module is still on, this script does nothing, so an item is never rolled twice.

Why the C++ roller is replaced: `mod-random-enchants` `getRandEnchantment` queries
  WHERE tier=? AND exclusiveSubClass=NULL AND exclusiveSubClass=? OR class=? OR class='ANY'
`= NULL` is never true and AND binds before OR, so the tier is ignored and every item draws from
the whole table, level-60 enchants included (owner report 2026-11-20: a crafted Brown Linen Shirt
rolled Fortitude of the Scourge 2716, which applies nothing below level 60). Nothing checked the
enchant's level either.

This roller keeps the module's behaviour (events, chances, slots PERM 0, TEMP 1, BONUS 5, the
chat line). The tier comes from the owner's window rule (`roll_tier`) instead of the module's
quality roll, and the query is fixed:
  WHERE tier=? AND (exclusiveSubClass IS NULL OR exclusiveSubClass=?)
    AND (class=? OR class='ANY') ORDER BY RAND()
and takes the first enchant whose `SpellItemEnchantment.RequiredLevel` is at most the higher of
the player's level and the item's required level. ALE's DBC registry has no SpellItemEnchantment,
so the levels are read once from the server's own `<DataDir>\dbc\SpellItemEnchantment.dbc`, plus
the custom rows of world table `spellitemenchantment_dbc` (the T6/T7 enchants of
`rustwrath_enchant_tiers.lua`); a custom row added after this file loaded is looked up when it
is first drawn. Items rolled before keep their enchants.
]]

local PLAYER_EVENT_ON_LOOT_ITEM = 32
local PLAYER_EVENT_ON_QUEST_REWARD_ITEM = 51
local PLAYER_EVENT_ON_CREATE_ITEM = 52
local PLAYER_EVENT_ON_GROUP_ROLL_REWARD_ITEM = 56

local ITEM_CLASS_WEAPON = 2
local ITEM_CLASS_ARMOR = 4
local QUALITY_NORMAL, QUALITY_LEGENDARY = 1, 5
local SLOTS = { 0, 1, 5 } -- PERM_ENCHANTMENT_SLOT, TEMP_ENCHANTMENT_SLOT, BONUS_ENCHANTMENT_SLOT

-- SpellItemEnchantment.dbc (3.3.5a): 38 uint32 columns; column 0 is the id, 37 RequiredLevel.
local function u32(data, at)
    local a, b, c, d = data:byte(at + 1, at + 4)
    return a + b * 0x100 + c * 0x10000 + d * 0x1000000
end

local function load_enchant_levels()
    local dir = tostring(GetConfigValue("DataDir") or ""):gsub("[\\/]+$", "")
    local path = dir .. "/dbc/SpellItemEnchantment.dbc"
    local file = io.open(path, "rb")
    if not file then
        print("[rustwrath_random_enchants] cannot open " .. path .. "; roller disabled")
        return nil
    end
    local data = file:read("*a")
    file:close()
    if data:sub(1, 4) ~= "WDBC" then
        print("[rustwrath_random_enchants] " .. path .. " is not a WDBC file; roller disabled")
        return nil
    end
    local records, fields, size = u32(data, 4), u32(data, 8), u32(data, 12)
    if fields ~= 38 or size ~= 152 then
        print(string.format("[rustwrath_random_enchants] unexpected layout %d x %d; roller disabled",
            fields, size))
        return nil
    end
    local levels = {}
    for i = 0, records - 1 do
        local at = 20 + i * size
        levels[u32(data, at)] = u32(data, at + 37 * 4)
    end
    -- The core loads world `spellitemenchantment_dbc` rows on top of the DBC file.
    local query = WorldDBQuery("SELECT `ID`, `MinLevel` FROM `spellitemenchantment_dbc`")
    if query then
        repeat
            levels[query:GetUInt32(0)] = query:GetUInt32(1)
        until not query:NextRow()
    end
    return levels
end

local ENCHANT_LEVEL = load_enchant_levels()

-- An enchant's required level; a custom row added since load is read from the world DB once.
-- RustWrath's T6/T7 enchants need no level to use, but are handed out from their tier's level
-- (`RUSTWRATH_ENCHANT_ROLL_LEVEL`, rustwrath_enchant_rows.lua).
local function enchant_level(id)
    local roll = RUSTWRATH_ENCHANT_ROLL_LEVEL and RUSTWRATH_ENCHANT_ROLL_LEVEL[id]
    if roll then
        return roll
    end
    local level = ENCHANT_LEVEL[id]
    if level == nil then
        local query = WorldDBQuery("SELECT `MinLevel` FROM `spellitemenchantment_dbc` WHERE `ID` = " .. id)
        if query then
            level = query:GetUInt32(0)
            ENCHANT_LEVEL[id] = level
        end
    end
    return level
end

local function config_on(name, default)
    local value = GetConfigValue(name)
    if value == nil or value == "" then
        return default
    end
    return value ~= false and value ~= 0 and value ~= "0"
end

local function chance(name, default)
    return tonumber(GetConfigValue(name)) or default
end

-- Owner rule 2026-11-21: an item rolls a three-tier window starting at its quality (white 1-3,
-- green 2-4, blue 3-5, epic 4-5, legendary 5), with a rare jackpot one tier above the window.
-- Steps past the highest tier fold into it. Tiers 6 and 7 are the custom enchants of
-- `rustwrath_enchant_tiers.lua` (2026-12-05): blues reach T6 on the jackpot, epics roll
-- T4/T5/T6/T7 at 50/30/15/5 % and legendaries T5/T6/T7 at 50/30/20 %.
local MAX_TIER = 7
local TIER_STEPS = { -- {tiers above the item's base tier, percent}
    { 0, 50 },
    { 1, 30 },
    { 2, 15 },
    { 3, 5 }, -- the jackpot
}

local function roll_tier(quality)
    local r = math.random() * 100
    for _, step in ipairs(TIER_STEPS) do
        r = r - step[2]
        if r < 0 then
            return math.min(quality + step[1], MAX_TIER)
        end
    end
    return math.min(quality, MAX_TIER)
end

-- Early access (owner, 2026-12-07): below epic, an item's window stops short of T6 and T7, so a
-- levelling character would never see them. Each enchant slot of a white, green or blue item
-- first gets a "spark" roll: on a hit the slot rolls T7 or T6 instead of its window (percent per
-- slot below). T6 sparks from level 10 and T7 from 20, the levels their early rows are handed
-- out (`rustwrath_enchant_rows.lua`, "Early access"); a spark with no enchant that fits falls back
-- to the window. Epic and legendary items keep their window, which already reaches T6 and T7.
local SPARK = { -- quality -> { T7 percent, T6 percent }
    [1] = { 0.1, 0.5 },
    [2] = { 0.25, 1.0 },
    [3] = { 0.5, 2.0 },
}
local SPARK_LEVEL = { [6] = 10, [7] = 20 }

local function spark_tier(quality, level)
    local odds = SPARK[quality]
    if not odds then
        return nil
    end
    local r = math.random() * 100
    if level >= SPARK_LEVEL[7] and r < odds[1] then
        return 7
    end
    if level >= SPARK_LEVEL[6] and r < odds[1] + odds[2] then
        return 6
    end
    return nil
end

local function fits_level(id, level)
    local first = enchant_level(id)
    local last = RUSTWRATH_ENCHANT_ROLL_MAX_LEVEL and RUSTWRATH_ENCHANT_ROLL_MAX_LEVEL[id]
    return first and first <= level and (not last or level <= last)
end

local function pick_at(item, class_name, tier, level)
    local query = WorldDBQuery(string.format(
        "SELECT `enchantID` FROM `item_enchantment_random_tiers` WHERE `tier` = %d"
            .. " AND (`exclusiveSubClass` IS NULL OR `exclusiveSubClass` = %d)"
            .. " AND (`class` = '%s' OR `class` = 'ANY') ORDER BY RAND()",
        tier, item:GetSubClass(), class_name))
    if not query then
        return nil
    end
    repeat
        local id = query:GetUInt32(0)
        if fits_level(id, level) then
            return id
        end
    until not query:NextRow()
    return nil
end

-- An enchant for one slot and whether it came from a spark. `level` is the higher of the player's
-- and the item's required level, as the module did.
local function pick_enchant(item, class_name, level)
    local quality = item:GetQuality()
    local spark = spark_tier(quality, level)
    if spark then
        local id = pick_at(item, class_name, spark, level)
        if id then
            return id, spark
        end
    end
    local tier = roll_tier(quality)
    return tier and pick_at(item, class_name, tier, level), nil
end

local function roll(player, item)
    if not ENCHANT_LEVEL or config_on("RandomEnchants.Enable", true) then
        return
    end
    local quality, class = item:GetQuality(), item:GetClass()
    if quality < QUALITY_NORMAL or quality > QUALITY_LEGENDARY then
        return
    end
    local class_name = (class == ITEM_CLASS_WEAPON and "WEAPON") or (class == ITEM_CLASS_ARMOR and "ARMOR")
    if not class_name then
        return
    end
    local max_level = math.max(player:GetLevel(), item:GetRequiredLevel())
    local chances = {
        chance("RandomEnchants.EnchantChance1", 70),
        chance("RandomEnchants.EnchantChance2", 65),
        chance("RandomEnchants.EnchantChance3", 60),
    }
    local applied, sparked = 0, nil
    for i, slot in ipairs(SLOTS) do
        if math.random() * 100 >= chances[i] then
            break
        end
        local id, spark = pick_enchant(item, class_name, max_level)
        if not id or not item:SetEnchantment(id, slot) then
            break
        end
        applied = applied + 1
        sparked = math.max(sparked or 0, spark or 0)
    end
    if applied > 0 then
        player:SendBroadcastMessage(string.format(
            "Newly Acquired |cffFF0000 %s |rhas received|cffFF0000 %d |rrandom enchantment%s!",
            item:GetName(), applied, applied > 1 and "s" or ""))
    end
    if sparked and sparked > 0 then
        player:SendBroadcastMessage(string.format("|cffff8000A spark: %s rolled a T%d enchant.|r",
            item:GetName(), sparked))
    end
end

local function on_event(setting)
    return function(_, player, item)
        if player and item and config_on(setting, true) then
            roll(player, item)
        end
    end
end

-- For other scripts (rustwrath_souls_bosses.lua's loot): a level-safe enchant of `tier` (capped
-- at the highest tier) for a weapon or armour item, or nil. `level` is the highest required level
-- the enchant may have. Works whether or not this file is the one rolling.
RUSTWRATH_RANDOM_ENCHANTS = {
    MAX_TIER = MAX_TIER,
    pick = function(item, tier, level)
        local class = item and item:GetClass()
        local class_name = (class == ITEM_CLASS_WEAPON and "WEAPON") or (class == ITEM_CLASS_ARMOR and "ARMOR")
        if not class_name or not ENCHANT_LEVEL then
            return nil
        end
        return pick_at(item, class_name, math.max(1, math.min(MAX_TIER, tier)), level)
    end,
}

RegisterPlayerEvent(PLAYER_EVENT_ON_LOOT_ITEM, on_event("RandomEnchants.OnLoot"))
RegisterPlayerEvent(PLAYER_EVENT_ON_CREATE_ITEM, on_event("RandomEnchants.OnCreate"))
RegisterPlayerEvent(PLAYER_EVENT_ON_QUEST_REWARD_ITEM, on_event("RandomEnchants.OnQuestReward"))
RegisterPlayerEvent(PLAYER_EVENT_ON_GROUP_ROLL_REWARD_ITEM, on_event("RandomEnchants.OnGroupRoll"))

print(string.format("[rustwrath_random_enchants] loaded; %s",
    not ENCHANT_LEVEL and "disabled (no enchant levels)"
        or config_on("RandomEnchants.Enable", true)
            and "idle until RandomEnchants.Enable = 0 and .reload config"
        or "rolling"))
