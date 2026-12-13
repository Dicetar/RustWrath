--[[
RustWrath charms: Diablo 2-style charms that give stats while they sit in a Charm Pouch. ALE
(Eluna) Lua 5.2, live: no core rebuild, no restart, no client build.
Design: docs/superpowers/specs/2026-12-10-charms-design.md.

- Items 861030-861042 (charms, unique charms, pouches) are created in the world DB on load and
  made live through the rw_native bridge. The pouches are soul bags; charms carry the soul-shard
  bag family, so the server's own bag rule keeps everything else out of a pouch.
- A charm's rolls are its own enchant ids, written into its property enchant slots 7-11 when it is
  made (as rustwrath_forge.lua writes its quality enchants: ALE's SetEnchantment stops at slot 6).
  The rows are name-only spellitemenchantment_dbc rows 101000+, so the tooltip shows each roll.
- Only the biggest equipped pouch counts. Its charms are summed per stat; each stat is one hidden,
  passive, stacking aura (spell_dbc 861030-861043, one stack per point), re-applied when the pouch
  changes (a 1.5 s signature poll: ALE has no bag-move event), at login and on `.charms`.
- Charm-only specials are read by other scripts: RustWrathCharms.special(player, key) returns whole
  percent points. This script applies catalyst_find and wanderer_gold itself on wanderer kills.
- Drops: wanderer kills (RUSTWRATH_SOULS_BOSSES.killed), read one tick after the kill.

Needs rw_native_bridge.lua and rustwrath_enchant_rows.lua (the aura spells are cloned through
RW_ENCHANT_ROWS.ensure_spells); rustwrath_souls_bosses.lua for drops.
Install: copy into the server's run\lua_scripts beside the other rustwrath_* files.
]]

RustWrathCharms = RustWrathCharms or {}
local M = RustWrathCharms

local K = {
    TRACE = false,
    POLL_MS = 1500,
    ITEM = { small = 861030, large = 861031, grand = 861032, pouch = 861040, pouch9 = 861041, pouch12 = 861042 },
    ENCHANT_FIRST = 101000,
    -- Whole-pouch bag-family rule: container subclass 1 (soul bag) takes BagFamily 4 items only.
    BAG_FAMILY = 4,
    -- Property enchant slots 7-11: ITEM_FIELD_ENCHANTMENT_1_1 (OBJECT_END 6 + 0x10), slot s at + s*3.
    -- A sixth roll (a five-stat unique's charm slots) goes into slot 0.
    FIELD_SLOT_0 = 6 + 0x10, FIRST_SLOT = 7, LAST_SLOT = 11, SIXTH_SLOT = 0,
    BAG_SLOT_FIRST = 19, BAG_SLOT_LAST = 22, INVENTORY_SLOT_BAG_0 = 255,
    -- Drops per wanderer tier: { charm kind, chance }, unique chance, pouch chances.
    DROPS = {
        rare = { charm = "small", chance = 0.25, unique = 0, pouch9 = 0, pouch12 = 0 },
        elite = { charm = "large", chance = 0.40, unique = 0.005, pouch9 = 0.02, pouch12 = 0 },
        boss = { charm = "grand", chance = 0.75, unique = 0.02, pouch9 = 0.05, pouch12 = 0.02 },
    },
    -- Stat counts per charm kind: { plain stats, specials }.
    SHAPE = { small = { 1, 0 }, large = { 2, 0 }, grand = { 2, 1 } },
    -- Wanderer gold: the bonus is pct of max(creature gold, GOLD_PER_LEVEL x level) x (1 + rank).
    GOLD_PER_LEVEL = 10,
    RANK = { rare = 1, elite = 2, boss = 3 },
    LEVEL_CURVE = 1.2,
    PLAYER_EVENT_ON_LOGIN = 3, PLAYER_EVENT_ON_LOGOUT = 4, PLAYER_EVENT_ON_KILL_CREATURE = 7,
    PLAYER_EVENT_ON_COMMAND = 42,
    TAG = "|cff1eff00[Charms]|r ",
    -- The Charms tab (owner, 2026-12-11): its active slots before any pouch grows them, and its
    -- message prefix. Owner, 2026-12-11 later: only charms in the active slots (1 to ACTIVE_MAX)
    -- count; drops go into the storage slots (STORE_FIRST on, STORE_SIZE of them), which count
    -- for nothing until a charm is moved into an active slot.
    -- Owner, 2026-12-13: every unique counts, and a unique may add 1-5 charm slots. ACTIVE_MAX is
    -- what pouches grow the tab to, ACTIVE_TOP what uniques can take it to; each added active slot
    -- also adds a storage slot. 48 + 72 cells is what the client's bag window shows at its largest.
    TAB_SIZE = 6, ACTIVE_MAX = 12, ACTIVE_TOP = 48, STORE_FIRST = 101, STORE_SIZE = 36, STORE_LAST = 255,
    -- Storage started at slot 13 until then: those rows move once (rw_charm_tab_size guid 0 marks it).
    OLD_STORE_FIRST = 13, LAYOUT = 2,
    -- How often a unique adds slots, and the weights of 1, 2, 3, 4 and 5.
    SLOT_CHANCE = 0.5, SLOT_WEIGHTS = { 35, 28, 20, 12, 5 },
    PREFIX = "RWCHARM",
    PLAYER_EVENT_ON_ADDON = 30, -- ALE server event ADDON_EVENT_ON_MESSAGE
}
M.K = K

local function log(fmt, ...)
    PrintInfo("[rustwrath_charms] " .. string.format(fmt, ...))
end

local function trace(fmt, ...)
    if K.TRACE then
        log(fmt, ...)
    end
end

-- Stats ------------------------------------------------------------------------------------------
-- Append only: an enchant id is the stat's base (laid out from this order) + value - 1, and an
-- aura spell id is fixed per stat. Reordering would change what existing charms mean.
-- `max`: top value at level 80 (plain stats) or the top of the range (specials, `lo` the bottom).
-- `unit`: what one point is worth. `aura`: { aura type, misc value }, `aura2` a second effect.
-- `unique`: only uniques roll it. `special`: a charm-only special (grand charms and uniques).
-- `cap`: the most a full pouch counts (grand charms stack; a skill must never cost nothing).
local MAGIC, ALL_SCHOOLS = 126, 127
M.STATS = {
    { key = "str", text = "+%d Strength", max = 14, spell = 861030, aura = { 29, 0 } },
    { key = "agi", text = "+%d Agility", max = 14, spell = 861031, aura = { 29, 1 } },
    { key = "sta", text = "+%d Stamina", max = 14, spell = 861032, aura = { 29, 2 } },
    { key = "int", text = "+%d Intellect", max = 14, spell = 861033, aura = { 29, 3 } },
    { key = "spi", text = "+%d Spirit", max = 14, spell = 861034, aura = { 29, 4 } },
    -- SPELL_AURA_MOD_RATING: a mask of combat ratings (melee, ranged, spell).
    { key = "crit", text = "+%d Critical Strike Rating", max = 14, spell = 861035, aura = { 189, 1792 } },
    { key = "haste", text = "+%d Haste Rating", max = 14, spell = 861036, aura = { 189, 917504 } },
    { key = "hit", text = "+%d Hit Rating", max = 12, spell = 861037, aura = { 189, 224 } },
    { key = "ap", text = "+%d Attack Power", max = 14, unit = 2, spell = 861038, aura = { 99, 0 }, aura2 = { 124, 0 } },
    { key = "sp", text = "+%d Spell Power", max = 16, spell = 861039, aura = { 13, MAGIC }, aura2 = { 135, ALL_SCHOOLS } },
    { key = "armor", text = "+%d Armor", max = 14, unit = 10, spell = 861040, aura = { 22, 1 } },
    { key = "health", text = "+%d Health", max = 14, unit = 10, spell = 861041, aura = { 34, 0 } },
    { key = "mp5", text = "+%d Mana per 5 sec.", max = 6, spell = 861042, aura = { 85, 0 } },
    { key = "resist", text = "+%d All Resistances", max = 10, spell = 861043, aura = { 22, MAGIC } },
    { key = "all", text = "+%d All Stats", max = 14, unique = true, adds = { "str", "agi", "sta", "int", "spi" } },
    { key = "attune_4", text = "Magic attunement: +%d%% haste effect on spellcasting", special = true, lo = 2, max = 5, unit = 3, cap = 15, haste = true },
    { key = "attune_5", text = "Cold attunement: +%d%% haste effect on spellcasting", special = true, lo = 2, max = 5, unit = 3, cap = 15, haste = true },
    { key = "attune_6", text = "Fire attunement: +%d%% haste effect on spellcasting", special = true, lo = 2, max = 5, unit = 3, cap = 15, haste = true },
    { key = "attune_7", text = "Sacred attunement: +%d%% haste effect on spellcasting", special = true, lo = 2, max = 5, unit = 3, cap = 15, haste = true },
    { key = "attune_8", text = "Lightning attunement: +%d%% haste effect on spellcasting", special = true, lo = 2, max = 5, unit = 3, cap = 15, haste = true },
    { key = "skill_cost", text = "Abilities cost %d%% less", special = true, lo = 5, max = 12, cap = 40, unit = -1,
        spell = 861070, aura = { 72, ALL_SCHOOLS } },
    { key = "skill_cooldown", text = "Ability cooldowns %d%% shorter", special = true, lo = 4, max = 10, cap = 30, unit = -1,
        by_class = true },
    { key = "catalyst_find", text = "%d%% more catalysts and Memory Stones from wanderers", special = true, lo = 10, max = 25, cap = 100 },
    { key = "stance_damage", text = "+%d%% stance damage", special = true, lo = 3, max = 8, cap = 25 },
    { key = "wanderer_gold", text = "%d%% more gold from wanderers", special = true, lo = 15, max = 40, cap = 150 },
    -- Unique-only effects (2026-12-10, owner: "more unique effects"). Ratings and resistances
    -- scale with level; `flat` ones are percentages that do not.
    { key = "dodge", text = "+%d Dodge Rating", max = 14, unique = true, spell = 861050, aura = { 189, 4 } },
    { key = "parry", text = "+%d Parry Rating", max = 14, unique = true, spell = 861051, aura = { 189, 8 } },
    { key = "block", text = "+%d Block Rating", max = 14, unique = true, spell = 861052, aura = { 189, 16 } },
    { key = "expertise", text = "+%d Expertise Rating", max = 12, unique = true, spell = 861053, aura = { 189, 8388608 } },
    { key = "armor_pen", text = "+%d Armor Penetration Rating", max = 12, unique = true, spell = 861054, aura = { 189, 16777216 } },
    { key = "resilience", text = "+%d Resilience Rating", max = 14, unique = true, spell = 861055, aura = { 189, 114688 } },
    { key = "res_fire", text = "+%d Fire Resistance", max = 20, unique = true, spell = 861056, aura = { 22, 4 } },
    { key = "res_frost", text = "+%d Frost Resistance", max = 20, unique = true, spell = 861057, aura = { 22, 16 } },
    { key = "res_nature", text = "+%d Nature Resistance", max = 20, unique = true, spell = 861058, aura = { 22, 8 } },
    { key = "res_shadow", text = "+%d Shadow Resistance", max = 20, unique = true, spell = 861059, aura = { 22, 32 } },
    { key = "res_arcane", text = "+%d Arcane Resistance", max = 20, unique = true, spell = 861060, aura = { 22, 64 } },
    { key = "move_speed", text = "+%d%% movement speed", flat = true, unique = true, lo = 2, max = 5, spell = 861061, aura = { 31, 0 } },
    { key = "dmg_done", text = "+%d%% damage done", flat = true, unique = true, lo = 1, max = 3, spell = 861062, aura = { 79, ALL_SCHOOLS } },
    { key = "dmg_taken", text = "%d%% less damage taken", flat = true, unique = true, lo = 1, max = 3, unit = -1, spell = 861063, aura = { 87, ALL_SCHOOLS } },
    { key = "heal_taken", text = "+%d%% healing received", flat = true, unique = true, lo = 2, max = 6, spell = 861064, aura = { 118, 0 } },
    { key = "health_pct", text = "+%d%% maximum health", flat = true, unique = true, lo = 1, max = 4, spell = 861065, aura = { 133, 0 } },
    { key = "crit_dmg", text = "+%d%% critical damage", flat = true, unique = true, lo = 2, max = 6, spell = 861066, aura = { 163, ALL_SCHOOLS } },
    { key = "mount_speed", text = "+%d%% mounted speed", flat = true, unique = true, lo = 4, max = 10, spell = 861067, aura = { 32, 0 } },
    { key = "swim_speed", text = "+%d%% swim speed", flat = true, unique = true, lo = 10, max = 30, spell = 861068, aura = { 58, 0 } },
    { key = "combat_regen", text = "%d%% of health regeneration continues in combat", flat = true, unique = true, lo = 5, max = 15, cap = 100, spell = 861069, aura = { 116, 0 } },
    -- Applied by this script's hooks, no aura.
    { key = "kill_heal", text = "Heals %d%% of your health on a kill", flat = true, unique = true, lo = 1, max = 3 },
    { key = "kill_mana", text = "Restores %d%% of your mana on a kill", flat = true, unique = true, lo = 1, max = 4 },
    { key = "xp_bonus", text = "+%d%% experience from kills", flat = true, unique = true, lo = 3, max = 8 },
    { key = "rep_bonus", text = "+%d%% reputation gains", flat = true, unique = true, lo = 3, max = 8 },
    { key = "gold_find", text = "+%d%% gold from every kill", flat = true, unique = true, lo = 5, max = 15 },
    -- Rolled by M.roll on top of a unique's own stats (owner, 2026-12-13).
    { key = "charm_slots", text = "+%d Charm Slots", one = "+1 Charm Slot", flat = true, unique = true, lo = 1, max = 5 },
}

M.BY_KEY = {}
do
    local base = K.ENCHANT_FIRST
    for i, s in ipairs(M.STATS) do
        s.index = i
        s.unit = s.unit or 1
        s.base = base
        base = base + s.max
        M.BY_KEY[s.key] = s
    end
    M.ENCHANT_LAST = base - 1
end

-- The enchant id of `value` points of stat `key`, or nil out of range.
function M.enchant_id(key, value)
    local s = M.BY_KEY[key]
    if not s or value < 1 or value > s.max then
        return nil
    end
    return s.base + value - 1
end

-- The stat and value an enchant id stands for, or nil for a foreign id.
function M.decode(id)
    if type(id) ~= "number" or id < K.ENCHANT_FIRST or id > M.ENCHANT_LAST then
        return nil
    end
    for _, s in ipairs(M.STATS) do
        if id < s.base + s.max then
            return s, id - s.base + 1
        end
    end
    return nil
end

-- The tooltip text of `value` points of a stat.
function M.text(s, value)
    if s.one and value == 1 then
        return s.one
    end
    return string.format(s.text, math.abs(value * s.unit))
end

-- Percentages and charm-only specials do not scale with level.
local function flat(s)
    return s.special or s.flat
end

-- Rolls -----------------------------------------------------------------------------------------

-- The top value of a plain stat at `level`: ceil(max x (level / 80)^curve), at least 1.
function M.top(s, level)
    if flat(s) then
        return s.max
    end
    local f =(math.max(1, math.min(80, tonumber(level) or 1)) / 80) ^ K.LEVEL_CURVE
    return math.max(1, math.min(s.max, math.ceil(s.max * f)))
end

-- One value of stat `s` at `level`: uniform from the bottom to the top; `high` rolls the top
-- (plain stats) or the top half (specials), as uniques do.
function M.value(s, level, high, rnd)
    rnd = rnd or math.random
    local top = M.top(s, level)
    local lo = flat(s) and s.lo or math.max(1, math.ceil(top / 2))
    if high then
        if not flat(s) then
            return top
        end
        lo = math.max(lo, math.ceil((lo + top) / 2))
    end
    return rnd(lo, top)
end

-- Draws `n` distinct stats from `pool` (a list of stat entries), skipping keys already in `used`.
local function draw(pool, n, used, rnd)
    local free = {}
    for _, s in ipairs(pool) do
        if not used[s.key] then
            free[#free + 1] = s
        end
    end
    local picked = {}
    for _ = 1, n do
        if #free == 0 then
            break
        end
        local i = rnd(1, #free)
        picked[#picked + 1] = free[i]
        used[free[i].key] = true
        table.remove(free, i)
    end
    return picked
end

local PLAIN, SPECIALS = {}, {}
for _, s in ipairs(M.STATS) do
    if not s.unique then
        if s.special then
            SPECIALS[#SPECIALS + 1] = s
        else
            PLAIN[#PLAIN + 1] = s
        end
    end
end

-- The unique charms: entry, name, and their stats (a list of keys, at most five; "attune" is one
-- random attunement). The first three are here; rustwrath_charms_uniques.lua adds the rest
-- (861100+) through M.add_uniques, in whichever order the two files load.
M.UNIQUES = {
    { entry = 861033, name = "Tyrant's Heart", look = 12363, stats = { "all", "crit", "stance_damage", "wanderer_gold" } },
    { entry = 861034, name = "Wanderer's Eye", look = 12361, stats = { "sta", "haste", "catalyst_find", "wanderer_gold" } },
    { entry = 861035, name = "Stormbound Sigil", look = 12800, stats = { "attune", "sp", "ap", "skill_cost", "skill_cooldown" } },
}
local UNIQUE_BY_ENTRY = {}
for _, u in ipairs(M.UNIQUES) do
    UNIQUE_BY_ENTRY[u.entry] = u
end

-- Stock gems and trinkets whose icons the added uniques cycle through (read at load; missing ones
-- fall back to the Soul Shard's).
local LOOKS = { 774, 818, 1210, 1206, 1705, 1529, 3864, 7909, 7910, 12361, 12364, 12799, 12800, 12363,
    23077, 21929, 23112, 23079, 23117, 23107, 36917, 36929, 36920, 36923, 36926, 36932 }

-- Adds or replaces unique charms. Returns how many were taken; an entry that is not a number in
-- 861100-861299, or a stat key that does not exist, is skipped with a log line.
function M.add_uniques(list)
    local n = 0
    for _, u in ipairs(list or {}) do
        local ok = type(u.entry) == "number" and u.entry >= 861100 and u.entry <= 861299
            and type(u.name) == "string" and type(u.stats) == "table" and #u.stats >= 1 and #u.stats <= 5
        for _, key in ipairs(ok and u.stats or {}) do
            if key ~= "attune" and not M.BY_KEY[key] then
                ok = false
            end
        end
        if ok then
            local old = UNIQUE_BY_ENTRY[u.entry]
            if old then
                for i, x in ipairs(M.UNIQUES) do
                    if x == old then
                        M.UNIQUES[i] = u
                    end
                end
            else
                M.UNIQUES[#M.UNIQUES + 1] = u
            end
            u.look = u.look or LOOKS[(u.entry % #LOOKS) + 1]
            UNIQUE_BY_ENTRY[u.entry] = u
            n = n + 1
        else
            PrintInfo("[rustwrath_charms] unique skipped: " .. tostring(u.entry) .. " " .. tostring(u.name))
        end
    end
    return n
end

-- The charm slots a unique adds: 0 (half of them), or 1-5, the low numbers more often.
function M.roll_slots(rnd)
    if rnd() >= K.SLOT_CHANCE then
        return 0
    end
    local total = 0
    for _, w in ipairs(K.SLOT_WEIGHTS) do
        total = total + w
    end
    local at = rnd(1, total)
    for n, w in ipairs(K.SLOT_WEIGHTS) do
        at = at - w
        if at <= 0 then
            return n
        end
    end
    return #K.SLOT_WEIGHTS
end

-- A charm's rolls: a list of { key, value } (at most five, and a unique's charm slots). `kind` is
-- small, large, grand, or a unique's entry.
function M.roll(kind, level, rnd)
    rnd = rnd or math.random
    local out = {}
    local u = UNIQUE_BY_ENTRY[kind]
    if u then
        local has = {}
        for _, key in ipairs(u.stats) do
            has[key] = true
        end
        for _, key in ipairs(u.stats) do
            if key == "attune" then
                -- One random attunement the charm does not already carry.
                local free = {}
                for id = 4, 8 do
                    if not has["attune_" .. id] then
                        free[#free + 1] = "attune_" .. id
                    end
                end
                key = free[rnd(1, #free)]
                has[key] = true
            end
            local s = M.BY_KEY[key]
            out[#out + 1] = { key = key, value = M.value(s, level, true, rnd) }
        end
        local more = M.roll_slots(rnd)
        if more > 0 then
            out[#out + 1] = { key = "charm_slots", value = more }
        end
        return out
    end
    local shape = K.SHAPE[kind]
    if not shape then
        return out
    end
    local used = {}
    for _, s in ipairs(draw(PLAIN, shape[1], used, rnd)) do
        out[#out + 1] = { key = s.key, value = M.value(s, level, false, rnd) }
    end
    for _, s in ipairs(draw(SPECIALS, shape[2], used, rnd)) do
        out[#out + 1] = { key = s.key, value = M.value(s, level, false, rnd) }
    end
    return out
end

-- Items ------------------------------------------------------------------------------------------

local function is_charm(entry)
    return entry == K.ITEM.small or entry == K.ITEM.large or entry == K.ITEM.grand
        or UNIQUE_BY_ENTRY[entry] ~= nil
end
M.is_charm = is_charm

local POUCH_SLOTS = { [K.ITEM.pouch] = 6, [K.ITEM.pouch9] = 9, [K.ITEM.pouch12] = 12 }
M.POUCH_SLOTS = POUCH_SLOTS

local CHARM_NOTE = "Counts only while it sits in your Charms tab (the Charms button of your bags)."
-- { entry, name, quality, display source item, sell price, kind }. Display ids are read from
-- stock items at load (fallback: the Soul Shard's).
local ITEMS = {
    { entry = K.ITEM.small, name = "Small Charm", quality = 2, look = 1705, sell = 500, charm = true },
    { entry = K.ITEM.large, name = "Large Charm", quality = 3, look = 1529, sell = 1500, charm = true },
    { entry = K.ITEM.grand, name = "Grand Charm", quality = 4, look = 7910, sell = 5000, charm = true },
    { entry = K.ITEM.pouch, name = "Charm Pouch", quality = 1, look = 22243, sell = 100, slots = 6 },
    { entry = K.ITEM.pouch9, name = "Large Charm Pouch", quality = 2, look = 21340, sell = 2500, slots = 9 },
    { entry = K.ITEM.pouch12, name = "Grand Charm Pouch", quality = 3, look = 21341, sell = 10000, slots = 12 },
}
M.ITEMS = ITEMS

-- Every item row this script owns: ITEMS and one row per unique charm.
function M.all_items()
    local list = {}
    for _, it in ipairs(ITEMS) do
        list[#list + 1] = it
    end
    for _, u in ipairs(M.UNIQUES) do
        list[#list + 1] = { entry = u.entry, name = u.name, quality = 5, look = u.look, sell = 10000,
            charm = true, unique = true }
    end
    return list
end

local function sql_text(s)
    return "'" .. tostring(s):gsub("'", "''") .. "'"
end

local function display_of(entry)
    local q = WorldDBQuery("SELECT `displayid` FROM `item_template` WHERE `entry` = " .. entry)
    return q and q:GetUInt32(0) or nil
end

-- The INSERT for one item row (exposed for the test).
function M.item_sql(it, display)
    local class, subclass, inv, family, slots, stack, maxcount, text
    if it.slots then
        class, subclass, inv, family, slots, stack, maxcount = 1, 1, 18, 0, it.slots, 1, 0
        text = "Holds charms. Only the charms in your biggest Charm Pouch count."
    else
        class, subclass, inv, family, slots, stack = 15, 4, 0, K.BAG_FAMILY, 0, 1
        maxcount = it.unique and 1 or 0
        text = it.unique and ("One of a kind: you can own one of each. " .. CHARM_NOTE) or CHARM_NOTE
    end
    return string.format("INSERT INTO `item_template` (`entry`, `class`, `subclass`, `SoundOverrideSubclass`,"
        .. " `name`, `displayid`, `Quality`, `BuyCount`, `BuyPrice`, `SellPrice`, `InventoryType`,"
        .. " `AllowableClass`, `AllowableRace`, `ItemLevel`, `maxcount`, `stackable`, `ContainerSlots`,"
        .. " `BagFamily`, `bonding`, `description`, `Material`)"
        .. " VALUES (%d, %d, %d, -1, %s, %d, %d, 1, %d, %d, %d, -1, -1, 1, %d, %d, %d, %d, 0, %s, %d)",
        it.entry, class, subclass, sql_text(it.name), display or 0, it.quality, it.sell * 4, it.sell, inv,
        maxcount, stack, slots, family, sql_text(text), it.slots and 8 or 4)
end

local function ensure_items()
    local made, loaded = 0, 0
    local fallback = display_of(6265) or 0
    for _, it in ipairs(M.all_items()) do
        if not WorldDBQuery("SELECT 1 FROM `item_template` WHERE `entry` = " .. it.entry) then
            WorldDBQuery(M.item_sql(it, display_of(it.look) or fallback))
            made = made + 1
        end
        if not GetItemTemplate(it.entry) then
            local ok, why = rw_native_apply("item_template", it.entry)
            if not ok then
                return nil, string.format("item %d: %s", it.entry, tostring(why))
            end
            loaded = loaded + 1
        end
    end
    return made, loaded
end

-- Enchant rows: name-only, one per stat and value.
-- The row name each enchant id should carry.
function M.enchant_names()
    local names = {}
    for _, s in ipairs(M.STATS) do
        for v = 1, s.max do
            names[s.base + v - 1] = M.text(s, v)
        end
    end
    return names
end

-- Renames rows whose text changed since they were made (2026-12-10: the attunement, ability cost
-- and cooldown lines got new meanings). Charms keep their ids; the client reads the names from the
-- world DB at login (the bridge's enchant rows), and online players get them now. The server's own
-- loaded copy keeps the old name, which nothing shows. Returns how many rows were renamed.
local function rename_enchants()
    local names = M.enchant_names()
    local q = WorldDBQuery(string.format("SELECT `ID`, `Name_Lang_enUS` FROM `spellitemenchantment_dbc`"
        .. " WHERE `ID` BETWEEN %d AND %d", K.ENCHANT_FIRST, M.ENCHANT_LAST))
    local renamed, first, last = 0, nil, nil
    if q then
        repeat
            local id, name = q:GetUInt32(0), q:GetString(1)
            if names[id] and names[id] ~= name then
                WorldDBQuery(string.format("UPDATE `spellitemenchantment_dbc` SET `Name_Lang_enUS` = %s WHERE `ID` = %d",
                    sql_text(names[id]), id))
                renamed = renamed + 1
                first, last = math.min(first or id, id), math.max(last or id, id)
            end
        until not q:NextRow()
    end
    if renamed > 0 and type(rw_native_send_rows) == "function" then
        for _, player in ipairs(GetPlayersInWorld() or {}) do
            rw_native_send_rows(player, "spellitemenchantment_dbc", first, last)
        end
    end
    return renamed
end
M.rename_enchants = rename_enchants

local function ensure_enchants()
    local want = M.ENCHANT_LAST - K.ENCHANT_FIRST + 1
    local q = WorldDBQuery(string.format("SELECT COUNT(*) FROM `spellitemenchantment_dbc` WHERE `ID` BETWEEN %d AND %d",
        K.ENCHANT_FIRST, M.ENCHANT_LAST))
    local have = q and q:GetUInt32(0) or 0
    if have >= want then
        return 0
    end
    local values = {}
    for _, s in ipairs(M.STATS) do
        for v = 1, s.max do
            values[#values + 1] = string.format("(%d, %s, 16712190, 0)", s.base + v - 1, sql_text(M.text(s, v)))
        end
    end
    WorldDBQuery("INSERT IGNORE INTO `spellitemenchantment_dbc` (`ID`, `Name_Lang_enUS`, `Name_Lang_Mask`, `MinLevel`)"
        .. " VALUES " .. table.concat(values, ", "))
    local ok, why = rw_native_apply_range("spellitemenchantment_dbc", K.ENCHANT_FIRST, M.ENCHANT_LAST)
    if not ok then
        -- One at a time; a row an earlier load made live is "already loaded".
        for id = K.ENCHANT_FIRST, M.ENCHANT_LAST do
            local one, w = rw_native_apply("spellitemenchantment_dbc", id)
            if not one and not tostring(w):find("already loaded", 1, true) then
                return nil, string.format("enchant %d: %s (range: %s)", id, tostring(w), tostring(why))
            end
        end
    end
    return want - have
end

-- Aura spells: cloned from the seeded "Self All Stats" shell, hidden, passive, stacking to 255.
local SHELL_SELF_AURA = 851500
-- Three id ranges: the first stats, the unique-only effects, and (2026-12-10) the ability cost,
-- cooldown and spell haste effects.
local SPELL_RANGES = { { 861030, 861043 }, { 861050, 861069 }, { 861070, 861081 } }

-- Ability cooldowns: WotLK has no general cooldown reduction, so each class gets a percent
-- SPELLMOD_COOLDOWN (ADD_PCT_MODIFIER, misc 11) row of its own spell family with every class mask
-- bit set: it shortens every spell of that class (SpellInfo::IsAffectedBySpellMod). Class id ->
-- { spell family, aura spell }.
M.COOLDOWN_SPELL = {
    [1] = { 4, 861071 }, [2] = { 10, 861072 }, [3] = { 9, 861073 }, [4] = { 8, 861074 },
    [5] = { 6, 861075 }, [6] = { 15, 861076 }, [7] = { 11, 861077 }, [8] = { 3, 861078 },
    [9] = { 5, 861079 }, [11] = { 7, 861080 },
}
-- The attunement lines' "haste effect on spellcasting": SPELL_AURA_HASTE_SPELLS (216), 1 % cast
-- speed a stack, recomputed from the player's own spell haste on every poll.
M.HASTE_SPELL = 861081
local ALL_BITS = "4294967295"

local function aura_row(id, name, aura, misc, unit, aura2, extra)
    local set = {
        Attributes = "(`Attributes` | 64 | 128)", -- PASSIVE, DO_NOT_DISPLAY
        AttributesEx3 = "(`AttributesEx3` | 1048576)", -- DEATH_PERSISTENT
        DurationIndex = "21", CumulativeAura = "255", Targets = "0",
        Effect_1 = "6", EffectAura_1 = tostring(aura), EffectMiscValue_1 = tostring(misc),
        EffectBasePoints_1 = tostring(unit - 1), EffectDieSides_1 = "1",
        EffectRealPointsPerLevel_1 = "0", ImplicitTargetA_1 = "1", ImplicitTargetB_1 = "0",
    }
    if aura2 then
        set.Effect_2 = "6"
        set.EffectAura_2 = tostring(aura2[1])
        set.EffectMiscValue_2 = tostring(aura2[2])
        set.EffectBasePoints_2 = tostring(unit - 1)
        set.EffectDieSides_2 = "1"
        set.EffectRealPointsPerLevel_2 = "0"
        set.ImplicitTargetA_2 = "1"
        set.ImplicitTargetB_2 = "0"
    end
    for k, v in pairs(extra or {}) do
        set[k] = v
    end
    return { id = id, name = name, shell = SHELL_SELF_AURA, set = set }
end

function M.spell_list()
    local list = {}
    for _, s in ipairs(M.STATS) do
        if s.spell then
            list[#list + 1] = aura_row(s.spell, "Charm " .. s.key, s.aura[1], s.aura[2], s.unit, s.aura2)
        end
    end
    for class = 1, 11 do
        local c = M.COOLDOWN_SPELL[class]
        if c then
            list[#list + 1] = aura_row(c[2], "Charm cooldown " .. class, 108, 11, -1, nil, {
                SpellClassSet = tostring(c[1]), EffectSpellClassMaskA_1 = ALL_BITS,
                EffectSpellClassMaskB_1 = ALL_BITS, EffectSpellClassMaskC_1 = ALL_BITS,
            })
        end
    end
    list[#list + 1] = aura_row(M.HASTE_SPELL, "Charm spell haste", 216, 0, 1)
    return list
end

local READY = false

local function ensure()
    if type(rw_native_apply) ~= "function" then
        log("not live: the rw_native bridge is not loaded")
        return
    end
    local made, loaded = ensure_items()
    if not made then
        log("items not live: %s", tostring(loaded))
        return
    end
    -- Charms made before the Charms tab (2026-12-11) still name the pouch. The DB row only: the
    -- server shows it from its next start (reloading 113 live item rows would stall it ~2 min).
    WorldDBQuery(string.format("UPDATE `item_template` SET `description` = REPLACE(`description`, "
        .. "'Counts only while it sits in a Charm Pouch.', %s) WHERE `entry` BETWEEN 861030 AND 861299",
        sql_text(CHARM_NOTE)))
    WorldDBQuery("UPDATE `item_template` SET `description` = REPLACE(`description`, "
        .. "'Unique. Only one unique charm counts.', 'One of a kind: you can own one of each.') "
        .. "WHERE `entry` BETWEEN 861030 AND 861299")
    local rows, why = ensure_enchants()
    if not rows then
        log("enchant rows not live: %s", tostring(why))
        return
    end
    local R = RW_ENCHANT_ROWS
    if not R or type(R.ensure_spells) ~= "function" then
        log("aura spells not live: rustwrath_enchant_rows.lua is not loaded")
        return
    end
    local spells = 0
    for _, range in ipairs(SPELL_RANGES) do
        local part = {}
        for _, sp in ipairs(M.spell_list()) do
            if sp.id >= range[1] and sp.id <= range[2] then
                part[#part + 1] = sp
            end
        end
        local made, swhy = R.ensure_spells(part, range[1], range[2])
        if not made then
            log("aura spells not live: %s", tostring(swhy))
            return
        end
        spells = spells + made
    end
    local renamed = rename_enchants()
    READY = true
    log("loaded: %d items made (%d made live), %d enchant rows (%d renamed), %d aura spells made", made, loaded,
        rows, renamed, spells)
end

-- The enchant slot of a charm's roll number `i`, or nil past the sixth.
local function roll_slot(i)
    local slot = K.FIRST_SLOT + i - 1
    if slot <= K.LAST_SLOT then
        return slot
    end
    return slot == K.LAST_SLOT + 1 and K.SIXTH_SLOT or nil
end

-- A charm item's rolls, from its slots 7-11 and 0: a list of { stat, value }.
function M.rolls_of(item)
    local out = {}
    for i = 1, 6 do
        local s, v = M.decode(item:GetUInt32Value(K.FIELD_SLOT_0 + roll_slot(i) * 3))
        if s then
            out[#out + 1] = { stat = s, value = v }
        end
    end
    return out
end

-- Writes rolls into a new charm's slots 7-11 and 0. The item's first save stores them.
function M.write(item, rolls)
    for i, r in ipairs(rolls) do
        local slot = roll_slot(i)
        if not slot then
            break
        end
        item:SetUInt32Value(K.FIELD_SLOT_0 + slot * 3, M.enchant_id(r.key, r.value))
    end
end

-- The Charms tab --------------------------------------------------------------------------------
-- Owner, 2026-12-11: charms count in a tab of their own in the bag window, beside the Junk Bag,
-- not in a bag that takes a bag slot. A charm in the tab is a characters DB row (entry and rolls),
-- not an item; taking it out makes the item again with the same rolls. The tab has two parts:
-- active slots 1 to size, where charms count (`base` of them: K.TAB_SIZE until a Large or Grand
-- Charm Pouch grows them to K.ACTIVE_MAX at most, never shrinking; plus what the active uniques
-- add), and the storage slots from K.STORE_FIRST (K.STORE_SIZE and one per added active slot),
-- where drops land and charms count for nothing. The client's CharmTab.xml draws
-- it from the RWCHARM lines below.

CharDBQuery("CREATE TABLE IF NOT EXISTS `rw_charm_tab` (`guid` INT UNSIGNED NOT NULL, "
    .. "`slot` TINYINT UNSIGNED NOT NULL, `entry` INT UNSIGNED NOT NULL, "
    .. "`rolls` VARCHAR(255) NOT NULL DEFAULT '', PRIMARY KEY (`guid`, `slot`)) ENGINE=InnoDB")
CharDBQuery("CREATE TABLE IF NOT EXISTS `rw_charm_tab_size` (`guid` INT UNSIGNED NOT NULL, "
    .. "`size` TINYINT UNSIGNED NOT NULL, PRIMARY KEY (`guid`)) ENGINE=InnoDB")

-- The storage rows of the old layout (slots 13-48) move up once. A cut between the two statements is
-- harmless: the moved rows are out of the first one's range.
do
    local q = CharDBQuery("SELECT `size` FROM `rw_charm_tab_size` WHERE `guid` = 0")
    if not q or q:GetUInt32(0) < K.LAYOUT then
        CharDBQuery(string.format("UPDATE `rw_charm_tab` SET `slot` = `slot` + %d WHERE `slot` BETWEEN %d AND %d",
            K.STORE_FIRST - K.OLD_STORE_FIRST, K.OLD_STORE_FIRST, K.OLD_STORE_FIRST + K.STORE_SIZE - 1))
        CharDBQuery(string.format("REPLACE INTO `rw_charm_tab_size` (`guid`, `size`) VALUES (0, %d)", K.LAYOUT))
    end
end

local TAB = {} -- player guid low -> { base, size, store, slots = { [slot] = { entry, rolls = { { key, value } } } } }

-- The tab's active slots from its base: each active charm's charm_slots add theirs, which can bring
-- further charms in. Counted up from the base, so no charm keeps itself active. Sets size and store.
function M.measure(t)
    local size, seen, more = t.base, 0, 0
    while seen < size do
        seen = seen + 1
        local s = t.slots[seen]
        for _, r in ipairs(s and s.rolls or {}) do
            if r.key == "charm_slots" then
                more = more + r.value
            end
        end
        size = math.min(K.ACTIVE_TOP, t.base + more)
    end
    t.size = size
    -- Storage never closes over a charm: it shrinks only as far as its last one.
    t.store = K.STORE_SIZE + size - t.base
    for slot in pairs(t.slots) do
        if slot >= K.STORE_FIRST then
            t.store = math.max(t.store, slot - K.STORE_FIRST + 1)
        end
    end
end

-- The player's tab, read from the DB on first use.
function M.tab(player)
    local g = player:GetGUIDLow()
    local t = TAB[g]
    if t then
        return t
    end
    t = { base = K.TAB_SIZE, slots = {} }
    local q = CharDBQuery("SELECT `size` FROM `rw_charm_tab_size` WHERE `guid` = " .. g)
    if q then
        t.base = math.max(t.base, q:GetUInt32(0))
    end
    q = CharDBQuery("SELECT `slot`, `entry`, `rolls` FROM `rw_charm_tab` WHERE `guid` = " .. g)
    if q then
        repeat
            t.slots[q:GetUInt32(0)] = { entry = q:GetUInt32(1), rolls = M.rolls_parse(q:GetString(2)) }
        until not q:NextRow()
    end
    TAB[g] = t
    M.settle(player)
    return t
end

local function tab_write(player, slot)
    local g, s = player:GetGUIDLow(), M.tab(player).slots[slot]
    if s then
        CharDBQuery(string.format("REPLACE INTO `rw_charm_tab` (`guid`, `slot`, `entry`, `rolls`) "
            .. "VALUES (%d, %d, %d, '%s')", g, slot, s.entry, M.rolls_text(s.rolls)))
    else
        CharDBQuery(string.format("DELETE FROM `rw_charm_tab` WHERE `guid` = %d AND `slot` = %d", g, slot))
    end
end

-- Re-measures the tab after a change. A charm in an active slot that closed moves to a free active
-- slot, else to storage, which always has room for it. Returns how many went to storage.
function M.settle(player)
    local t = TAB[player:GetGUIDLow()]
    M.measure(t)
    local stored = 0
    while true do
        local from, to
        for slot = t.size + 1, K.ACTIVE_TOP do
            if t.slots[slot] then
                from = slot
                break
            end
        end
        if not from then
            break
        end
        for slot = 1, t.size do
            if not t.slots[slot] then
                to = slot
                break
            end
        end
        if not to then
            stored = stored + 1
            for slot = K.STORE_FIRST, K.STORE_LAST do
                if not t.slots[slot] then
                    to = slot
                    break
                end
            end
        end
        t.slots[to], t.slots[from] = t.slots[from], nil
        tab_write(player, to)
        tab_write(player, from)
        M.measure(t)
    end
    if stored > 0 then
        player:SendBroadcastMessage(string.format("%sYou have %d active charm slots now: %d charm%s went to storage.",
            K.TAG, t.size, stored, stored == 1 and "" or "s"))
    end
    return stored
end

-- Whether `slot` is an active slot of tab `t`, or a storage slot.
function M.is_active(t, slot)
    return slot >= 1 and slot <= t.size
end

function M.is_store(t, slot)
    return slot >= K.STORE_FIRST and slot < K.STORE_FIRST + t.store
end

local function valid_slot(t, slot)
    return M.is_active(t, slot) or M.is_store(t, slot)
end

-- The first free slot: in storage, or with `active` in the active slots first. Nil when full.
function M.tab_free(player, active)
    local t = M.tab(player)
    if active then
        for slot = 1, t.size do
            if not t.slots[slot] then
                return slot
            end
        end
    end
    for slot = K.STORE_FIRST, K.STORE_FIRST + t.store - 1 do
        if not t.slots[slot] then
            return slot
        end
    end
    return nil
end

-- Puts a charm in the first free storage slot (with `active`, the first free active slot before
-- that). Returns the slot, or nil when the tab is full.
function M.tab_put(player, entry, rolls, active)
    local slot = M.tab_free(player, active)
    if not slot then
        return nil
    end
    M.tab(player).slots[slot] = { entry = entry, rolls = rolls or {} }
    tab_write(player, slot)
    M.settle(player)
    return slot
end

-- Grows the tab's own slots (its base) to `size`. Returns true when it grew.
function M.grow_tab(player, size)
    local t = M.tab(player)
    size = math.min(size, K.ACTIVE_MAX)
    if size <= t.base then
        return false
    end
    t.base = size
    CharDBQuery(string.format("REPLACE INTO `rw_charm_tab_size` (`guid`, `size`) VALUES (%d, %d)",
        player:GetGUIDLow(), size))
    M.settle(player)
    return true
end

-- An item's rolls as { key, value } (the tab's and the claim queue's form).
function M.item_rolls(item)
    local rolls = {}
    for _, r in ipairs(M.rolls_of(item)) do
        rolls[#rolls + 1] = { key = r.stat.key, value = r.value }
    end
    return rolls
end

-- The counting charms: the tab's, in slot order, as { entry, slot, text, rolls = { stat, value } }.
function M.charms(player)
    local t = M.tab(player)
    local list = {}
    for slot = 1, t.size do
        local s = t.slots[slot]
        if s and is_charm(s.entry) then
            local rolls = {}
            for _, r in ipairs(s.rolls) do
                if M.BY_KEY[r.key] then
                    rolls[#rolls + 1] = { stat = M.BY_KEY[r.key], value = r.value }
                end
            end
            list[#list + 1] = { entry = s.entry, slot = slot, text = M.rolls_text(s.rolls), rolls = rolls }
        end
    end
    return list
end

-- The client link: the RustWrath channel when mod-ale has SendRW, else the addon whisper to
-- oneself (CHAT_MSG_WHISPER 7), as the Junk Bag's.
local function tab_line(player, line)
    if player.SendRW then
        player:SendRW(K.PREFIX, line)
        return
    end
    player:SendAddonMessage(K.PREFIX, line, 7, player)
end

local function item_info(entry)
    for _, it in ipairs(M.all_items()) do
        if it.entry == entry then
            return it
        end
    end
    return nil
end

-- TAB <active slots> <first storage slot> <storage slots>, then ITEM <slot> <entry> <icon item>
-- <quality> <name> <line>... per charm, then END. A stored charm gets a grey line.
function M.send_tab(player)
    local t = M.tab(player)
    tab_line(player, "TAB\t" .. t.size .. "\t" .. K.STORE_FIRST .. "\t" .. t.store)
    local slots = {}
    for slot in pairs(t.slots) do
        if valid_slot(t, slot) then
            slots[#slots + 1] = slot
        end
    end
    table.sort(slots)
    for _, slot in ipairs(slots) do
        local s = t.slots[slot]
        if s then
            local it = item_info(s.entry) or {}
            local fields = { "ITEM", slot, s.entry, it.look or 0, it.quality or 1, it.name or tostring(s.entry) }
            for _, r in ipairs(s.rolls) do
                local stat = M.BY_KEY[r.key]
                if stat then
                    fields[#fields + 1] = M.text(stat, r.value)
                end
            end
            if not M.is_active(t, slot) then
                fields[#fields + 1] = "|cff9d9d9dIn storage: counts once you move it to an active slot.|r"
            end
            tab_line(player, table.concat(fields, "\t"))
        end
    end
    tab_line(player, "END")
end

-- Sums the Charms tab: { [stat key] = points } with "all" spread over the five primary stats, a
-- signature of what counted, the counting charms and the capped stats.
function M.sum(player)
    local charms = M.charms(player)
    local totals = {}
    local sig = { "tab" }
    for _, it in ipairs(charms) do
        sig[#sig + 1] = it.slot .. ":" .. it.entry .. ":" .. it.text
        for _, r in ipairs(it.rolls) do
            local keys = r.stat.adds or { r.stat.key }
            for _, k in ipairs(keys) do
                totals[k] = (totals[k] or 0) + r.value
            end
        end
    end
    local capped = {}
    for key, v in pairs(totals) do
        local cap = M.BY_KEY[key] and M.BY_KEY[key].cap
        if cap and v > cap then
            totals[key], capped[key] = cap, true
        end
    end
    return totals, table.concat(sig, ","), charms, capped
end

-- Applying ---------------------------------------------------------------------------------------

local STATE = {} -- player guid low -> { sig, totals }

-- Puts `want` stacks of an aura spell on the player (none removes it).
local function set_stacks(player, spell, want)
    want = math.max(0, math.min(255, math.floor(want or 0)))
    local aura = player:GetAura(spell)
    if want <= 0 then
        if aura then
            player:RemoveAura(spell)
        end
        return
    end
    aura = aura or player:AddAura(spell, player)
    if aura and aura:GetStackAmount() ~= want then
        aura:SetStackAmount(want)
    end
end

-- The haste effect percent of the attunement lines: their points times 3, at most the cap.
function M.haste_effect(totals)
    local points = 0
    for _, s in ipairs(M.STATS) do
        if s.haste then
            points = points + (totals[s.key] or 0)
        end
    end
    return math.min(M.BY_KEY.attune_4.cap, points) * M.BY_KEY.attune_4.unit
end

-- The extra cast speed, in whole percent, for `effect` percent more haste effect: the player's
-- spell haste without this aura's own part (UNIT_MOD_CAST_SPEED is 1 / (1 + haste)), times effect.
local UNIT_MOD_CAST_SPEED = 6 + 0x4A
function M.haste_stacks(player, effect)
    if effect <= 0 then
        return 0
    end
    local mod = player:GetFloatValue(UNIT_MOD_CAST_SPEED) or 1
    local aura = player:GetAura(M.HASTE_SPELL)
    local own = aura and aura:GetStackAmount() or 0
    local base = mod * (1 + own / 100)
    if base <= 0 then
        return 0
    end
    local haste = 1 / base - 1
    if haste <= 0 then
        return 0
    end
    return math.floor(haste * effect + 0.5)
end

local function apply_haste(player, totals)
    set_stacks(player, M.HASTE_SPELL, M.haste_stacks(player, M.haste_effect(totals)))
end

local function apply(player, totals)
    if not READY then
        return
    end
    for _, s in ipairs(M.STATS) do
        if s.spell then
            set_stacks(player, s.spell, totals[s.key])
        end
    end
    local mine = M.COOLDOWN_SPELL[player:GetClass()]
    for _, c in pairs(M.COOLDOWN_SPELL) do
        set_stacks(player, c[2], c == mine and totals.skill_cooldown or 0)
    end
    apply_haste(player, totals)
end

-- Re-sums one player and applies on a change (or always with `force`).
function M.refresh(player, force)
    local totals, sig = M.sum(player)
    local g = player:GetGUIDLow()
    local st = STATE[g]
    if force or not st or st.sig ~= sig or not st.applied then
        apply(player, totals)
        STATE[g] = { sig = sig, totals = totals, applied = READY }
        trace("%s: pouch %s", player:GetName(), sig)
    else
        st.totals = totals
        if READY then
            apply_haste(player, totals)
        end
    end
    return totals
end

-- A special's whole percent points for `player` (0 when none). Other scripts call this.
function M.special(player, key)
    if not player then
        return 0
    end
    local st = STATE[player:GetGUIDLow()]
    local totals = st and st.totals or M.refresh(player)
    return totals[key] or 0
end

-- Drops ------------------------------------------------------------------------------------------

-- Items that found no room wait for `.charms claim` in the character DB, so a relog, a crash or a
-- script reload (every live deploy) cannot lose them. Rolls are kept as "key=value;...".
CharDBQuery("CREATE TABLE IF NOT EXISTS `rw_charm_pending` ("
    .. "`id` INT UNSIGNED NOT NULL AUTO_INCREMENT, `guid` INT UNSIGNED NOT NULL, "
    .. "`entry` INT UNSIGNED NOT NULL, `rolls` VARCHAR(255) NOT NULL DEFAULT '', "
    .. "PRIMARY KEY (`id`), KEY `guid` (`guid`)) ENGINE=InnoDB")

function M.rolls_text(rolls)
    local parts = {}
    for _, r in ipairs(rolls or {}) do
        parts[#parts + 1] = r.key .. "=" .. r.value
    end
    return table.concat(parts, ";")
end

function M.rolls_parse(text)
    local rolls = {}
    for key, value in tostring(text or ""):gmatch("([%w_]+)=(%d+)") do
        if M.BY_KEY[key] then
            rolls[#rolls + 1] = { key = key, value = tonumber(value) }
        end
    end
    return rolls
end

local function pend(player, entry, rolls)
    CharDBQuery(string.format("INSERT INTO `rw_charm_pending` (`guid`, `entry`, `rolls`) VALUES (%d, %d, '%s')",
        player:GetGUIDLow(), entry, M.rolls_text(rolls)))
end

-- The waiting items of `player` as { entry, rolls (nil for a pouch or a non-charm) }, taken off
-- the list.
local function take_pending(player)
    local g = player:GetGUIDLow()
    local list = {}
    local q = CharDBQuery("SELECT `entry`, `rolls` FROM `rw_charm_pending` WHERE `guid` = " .. g .. " ORDER BY `id`")
    if q then
        repeat
            local entry, text = q:GetUInt32(0), q:GetString(1)
            list[#list + 1] = { entry = entry, rolls = is_charm(entry) and M.rolls_parse(text) or nil }
        until not q:NextRow()
        CharDBQuery("DELETE FROM `rw_charm_pending` WHERE `guid` = " .. g)
    end
    return list
end

function M.pending_count(player)
    local q = CharDBQuery("SELECT COUNT(*) FROM `rw_charm_pending` WHERE `guid` = " .. player:GetGUIDLow())
    return q and q:GetUInt32(0) or 0
end

local function link(entry, name)
    return string.format("|cffffffff|Hitem:%d:0:0:0:0:0:0:0|h[%s]|h|r", entry, name)
end

local function name_of(entry)
    for _, it in ipairs(M.all_items()) do
        if it.entry == entry then
            return it.name
        end
    end
    return tostring(entry)
end

local function describe(rolls)
    local parts = {}
    for _, r in ipairs(rolls) do
        parts[#parts + 1] = M.text(M.BY_KEY[r.key], r.value)
    end
    return table.concat(parts, ", ")
end

-- Gives one item (with rolls for a charm). A charm goes into the Charms tab's storage while it has
-- a free slot, else into the bags. Returns true when it went in; otherwise it waits in the character DB
-- for `.charms claim`.
function M.give(player, entry, rolls, quiet)
    if is_charm(entry) and M.tab_put(player, entry, rolls) then
        M.send_tab(player)
        if not quiet then
            local text = rolls and #rolls > 0 and (": " .. describe(rolls)) or ""
            player:SendBroadcastMessage(K.TAG .. "You found " .. link(entry, name_of(entry)) .. text
                .. ". It is in your Charms tab's storage: move it to an active slot to make it count.")
        end
        return true
    end
    local item = player:AddItem(entry, 1)
    if not item then
        pend(player, entry, rolls)
        player:SendBroadcastMessage(K.TAG .. "|cffff2020No room for " .. name_of(entry)
            .. ".|r Make room and type .charms claim: it waits for you, also after a relog.")
        return false
    end
    if rolls then
        M.write(item, rolls)
    end
    if not quiet then
        local text = rolls and #rolls > 0 and (": " .. describe(rolls)) or ""
        local where = is_charm(entry) and " Your Charms tab's storage is full, so it is in your bags: it counts only in an active slot of the tab." or ""
        player:SendBroadcastMessage(K.TAG .. "You found " .. link(entry, name_of(entry)) .. text .. "." .. where)
    end
    return true
end

-- A pouch drop: grows the Charms tab's active slots to `size`.
function M.give_pouch(player, size)
    if M.grow_tab(player, size) then
        player:SendBroadcastMessage(string.format("%sA Charm Pouch: your Charms tab grows to %d active slots.", K.TAG,
            M.tab(player).size))
        M.send_tab(player)
    else
        player:SendBroadcastMessage(string.format("%sA Charm Pouch, but your Charms tab already has %d active slots.",
            K.TAG, M.tab(player).size))
    end
end

-- Moves a Charm Pouch from before the tab over: the tab grows to the pouch's size, the charms in
-- an equipped pouch go into the tab (or the claim queue when it is full; anything else in it goes
-- to the queue too), and every pouch item is removed. The tab rows and the queue are written
-- before the items go, and the character is saved right after. Returns true when it moved one.
function M.migrate(player)
    local moved = false
    for bag = K.BAG_SLOT_FIRST, K.BAG_SLOT_LAST do
        local pouch = player:GetItemByPos(K.INVENTORY_SLOT_BAG_0, bag)
        local size = pouch and POUCH_SLOTS[pouch:GetEntry()]
        if size then
            M.grow_tab(player, size)
            for slot = 0, size - 1 do
                local it = player:GetItemByPos(bag, slot)
                if it then
                    local entry = it:GetEntry()
                    local rolls = is_charm(entry) and M.item_rolls(it) or nil
                    if not (rolls and M.tab_put(player, entry, rolls, true)) then
                        for _ = 1, math.max(1, it:GetCount()) do
                            pend(player, entry, rolls)
                        end
                    end
                    player:RemoveItem(it, it:GetCount())
                end
            end
            player:RemoveItem(pouch, 1)
            moved = true
        end
    end
    for entry, size in pairs(POUCH_SLOTS) do
        local n = player:GetItemCount(entry, false)
        if n > 0 then
            M.grow_tab(player, size)
            player:RemoveItem(entry, n)
            moved = true
        end
    end
    if moved then
        player:SaveToDB()
        player:SendBroadcastMessage(string.format("%sCharms have their own tab now: open your bags and click "
            .. "the Charms button. Your Charm Pouch became that tab (%d active slots), with its charms in them. "
            .. "A charm in your bags counts only once you drop it on an active slot.", K.TAG, M.tab(player).size))
        M.send_tab(player)
    end
    return moved
end

-- Rolls and gives a charm of `kind` (small, large, grand, unique) at `level`.
function M.give_charm(player, kind, level, rnd)
    rnd = rnd or math.random
    local entry
    if kind == "unique" then
        local in_tab = {}
        for _, s in pairs(M.tab(player).slots) do
            in_tab[s.entry] = true
        end
        local free = {}
        for _, u in ipairs(M.UNIQUES) do
            if player:GetItemCount(u.entry, true) == 0 and not in_tab[u.entry] then
                free[#free + 1] = u
            end
        end
        if #free == 0 then
            return false
        end
        entry = free[rnd(1, #free)].entry
    else
        entry = K.ITEM[kind]
    end
    if not entry then
        return false
    end
    return M.give(player, entry, M.roll(kind == "unique" and entry or kind, level, rnd))
end

-- Money as "1g 20s 5c".
local function coin_text(copper)
    copper = math.floor(copper)
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    local parts = {}
    if g > 0 then parts[#parts + 1] = g .. "g" end
    if s > 0 then parts[#parts + 1] = s .. "s" end
    if c > 0 or #parts == 0 then parts[#parts + 1] = c .. "c" end
    return table.concat(parts, " ")
end

-- The bonus roll for catalyst_find: one more catalyst at base odds x pct.
local function bonus_catalysts(player, H, tier, pct, rnd)
    local odds = H.K and H.K.CATALYST and H.K.CATALYST[tier]
    if not odds or pct <= 0 or type(H.give_catalyst) ~= "function" then
        return
    end
    if rnd() < odds[1] * pct / 100 then
        H.give_catalyst(player, "rare")
    end
    if rnd() < odds[2] * pct / 100 then
        H.give_catalyst(player, "legendary")
    end
end

local function creature_gold(entry)
    local q = WorldDBQuery("SELECT `mingold`, `maxgold` FROM `creature_template` WHERE `entry` = " .. entry)
    if not q then
        return 0
    end
    return math.floor((q:GetUInt32(0) + q:GetUInt32(1)) / 2)
end

-- What a wanderer kill gives: called one tick after the kill with what the bosses script recorded.
function M.on_wanderer_kill(player, tier, level, entry, rnd)
    rnd = rnd or function(a, b)
        if a then
            return math.random(a, b)
        end
        return math.random()
    end
    local d = K.DROPS[tier]
    if not d then
        return
    end
    -- The bonuses read the tab as it is now, not as of the last poll.
    M.refresh(player)
    if rnd() < d.chance then
        M.give_charm(player, d.charm, level, rnd)
    end
    if d.unique > 0 and rnd() < d.unique then
        M.give_charm(player, "unique", level, rnd)
    end
    if d.pouch9 > 0 and rnd() < d.pouch9 then
        M.give_pouch(player, POUCH_SLOTS[K.ITEM.pouch9])
    end
    if d.pouch12 > 0 and rnd() < d.pouch12 then
        M.give_pouch(player, POUCH_SLOTS[K.ITEM.pouch12])
    end
    local gold = M.special(player, "wanderer_gold")
    if gold > 0 then
        local base = math.max(creature_gold(entry), K.GOLD_PER_LEVEL * level) * (1 + (K.RANK[tier] or 0))
        local bonus = math.floor(base * gold / 100)
        if bonus > 0 then
            player:ModifyMoney(bonus)
            player:SendBroadcastMessage(string.format("%sYour charms find %s more.", K.TAG, coin_text(bonus)))
        end
    end
    local H = RUSTWRATH_SOULS_BOSSES
    if H then
        bonus_catalysts(player, H, tier, M.special(player, "catalyst_find"), rnd)
    end
end

-- Unique effects on every kill: health, mana, gold. Reads the last poll's totals.
local GOLD_CACHE = {}
function M.on_any_kill(player, killed)
    local heal = M.special(player, "kill_heal")
    if heal > 0 and player:IsAlive() then
        local max = player:GetMaxHealth()
        player:SetHealth(math.min(max, player:GetHealth() + math.floor(max * heal / 100)))
    end
    local mana = M.special(player, "kill_mana")
    local max_mana = mana > 0 and player:IsAlive() and player:GetMaxPower(0) or 0
    if max_mana > 0 then
        player:ModifyPower(math.floor(max_mana * mana / 100), 0)
    end
    local gold = M.special(player, "gold_find")
    if gold > 0 then
        local entry = killed:GetEntry()
        GOLD_CACHE[entry] = GOLD_CACHE[entry] or creature_gold(entry)
        local bonus = math.floor(GOLD_CACHE[entry] * gold / 100)
        if bonus > 0 then
            player:ModifyMoney(bonus)
        end
    end
end

-- PLAYER_EVENT_ON_GIVE_XP (12): xp_bonus, on kills only (a victim; quests and exploration have
-- none). Returns nothing when unchanged, so other hooks chain.
local function on_xp(_, player, amount, victim)
    local pct = player and victim and M.special(player, "xp_bonus") or 0
    if pct > 0 and amount and amount > 0 then
        return math.floor(amount * (1 + pct / 100))
    end
end

-- PLAYER_EVENT_ON_REPUTATION_CHANGE (15): rep_bonus, on gains only (an increment above 0).
local function on_rep(_, player, _, standing, incremental)
    local pct = player and M.special(player, "rep_bonus") or 0
    if pct > 0 and incremental and standing and standing > 0 then
        return math.floor(standing * (1 + pct / 100))
    end
end
M.on_xp, M.on_rep = on_xp, on_rep

local function on_kill(_, killer, killed)
    if not killer or not killed then
        return
    end
    M.on_any_kill(killer, killed)
    local ck = tostring(killed:GetGUID())
    local level, entry = killed:GetLevel(), killed:GetEntry()
    local guid = killer:GetGUID()
    -- One tick later: the bosses script's kill handler has recorded the spoils by then, whichever
    -- loaded first.
    CreateLuaEvent(function()
        local H = RUSTWRATH_SOULS_BOSSES
        local s = H and type(H.killed) == "function" and H.killed(ck)
        local player = GetPlayerByGUID(guid)
        if not s or not player or s.promoted == "minion" then
            return
        end
        M.on_wanderer_kill(player, s.promoted, level, entry)
    end, 1, 1)
end

-- Commands ---------------------------------------------------------------------------------------

local function say(player, text)
    player:SendBroadcastMessage(K.TAG .. text)
end

function M.report(player)
    local totals, _, charms, capped = M.sum(player)
    say(player, string.format("Charms tab: %d of %d active slots hold charms (open your bags, Charms button).",
        #charms, M.tab(player).size))
    for _, it in ipairs(charms) do
        local parts = {}
        for _, r in ipairs(it.rolls) do
            parts[#parts + 1] = M.text(r.stat, r.value)
        end
        say(player, string.format("  %s (slot %d): %s", name_of(it.entry), it.slot, table.concat(parts, ", ")))
    end
    local parts = {}
    for _, s in ipairs(M.STATS) do
        if totals[s.key] and not s.adds then
            parts[#parts + 1] = M.text(s, totals[s.key]) .. (capped[s.key] and " (most the tab counts)" or "")
        end
    end
    say(player, "Total: " .. (#parts > 0 and table.concat(parts, ", ") or "nothing"))
    -- The five attunement lines share one cap: say what they add up to.
    local points, cap = 0, M.BY_KEY.attune_4.cap
    for _, s in ipairs(M.STATS) do
        if s.haste then
            points = points + (totals[s.key] or 0)
        end
    end
    if points > 0 then
        say(player, string.format("Attunements together: +%d%% haste effect on spellcasting%s", M.haste_effect(totals),
            points > cap and " (most the tab counts)" or ""))
    end
    if not READY then
        say(player, "|cffff2020The charm auras are not live on this server yet.|r")
    end
end

local function claim(player)
    local list = take_pending(player)
    if #list == 0 then
        say(player, "Nothing waiting.")
        return
    end
    for _, p in ipairs(list) do
        if POUCH_SLOTS[p.entry] then
            M.give_pouch(player, POUCH_SLOTS[p.entry])
        else
            M.give(player, p.entry, p.rolls)
        end
    end
end

local GIVE_KINDS = { small = true, large = true, grand = true, unique = true }

local function on_command(_, player, command)
    if not player then
        return
    end
    local words = {}
    for w in tostring(command):gmatch("%S+") do
        words[#words + 1] = w:lower()
    end
    if words[1] ~= "charms" then
        return
    end
    if words[2] == "claim" then
        claim(player)
    elseif words[2] == "give" and player:IsGM() then
        local what, level = words[3], tonumber(words[4]) or player:GetLevel()
        if GIVE_KINDS[what] then
            M.give_charm(player, what, level)
        elseif K.ITEM[what or ""] and POUCH_SLOTS[K.ITEM[what]] then
            M.give_pouch(player, POUCH_SLOTS[K.ITEM[what]])
        else
            say(player, ".charms give <small|large|grand|unique|pouch|pouch9|pouch12> [level]")
        end
    else
        M.refresh(player, true)
        M.report(player)
    end
    return false
end

-- The Charms tab's client protocol (RWCHARM) -------------------------------------------------------
-- Client to server: HELLO, TAKE <slot>, PUT <bag> <slot> [<tab slot>] (client numbering: bag 0-4,
-- slot from 1; without a free tab slot named, the first free storage slot), MOVE <from> <to>. Server to client: the listing (M.send_tab) and ERR <text>.

local function tab_err(player, text)
    tab_line(player, "ERR\t" .. text)
end

-- Client bag numbering (0 the backpack, 1-4 the bags; slots from 1) to the server's.
local function server_pos(bag, slot)
    if bag == 0 and slot >= 1 and slot <= 16 then
        return K.INVENTORY_SLOT_BAG_0, 22 + slot -- the backpack's slots are 23-38
    elseif bag >= 1 and bag <= 4 and slot >= 1 then
        return K.BAG_SLOT_FIRST + bag - 1, slot - 1
    end
    return nil
end

-- A tab slot's charm out into the bags, rolls and all. The character is saved before the row goes.
function M.take_out(player, slot)
    local t = M.tab(player)
    local s = t.slots[slot]
    if not s then
        return false
    end
    local item = player:AddItem(s.entry, 1)
    if not item then
        tab_err(player, "Your bags are full.")
        return false
    end
    M.write(item, s.rolls)
    player:SaveToDB()
    t.slots[slot] = nil
    tab_write(player, slot)
    M.settle(player)
    return true
end

-- A bag charm into the tab: into `to` when that is a free tab slot, else the first free storage
-- slot. The row is written before the item goes.
function M.put_in(player, bag, slot, to)
    local b, s = server_pos(bag, slot)
    local item = b and player:GetItemByPos(b, s)
    if not item then
        return false
    end
    local entry = item:GetEntry()
    if not is_charm(entry) then
        tab_err(player, "Only charms go in the Charms tab.")
        return false
    end
    local t = M.tab(player)
    if to and valid_slot(t, to) and not t.slots[to] then
        t.slots[to] = { entry = entry, rolls = M.item_rolls(item) }
        tab_write(player, to)
        M.settle(player)
    elseif not M.tab_put(player, entry, M.item_rolls(item)) then
        tab_err(player, "Your Charms tab's storage is full.")
        return false
    end
    player:RemoveItem(item, 1)
    player:SaveToDB()
    return true
end

-- Tab slot to slot (active or storage): a move, or a swap.
function M.move(player, from, to)
    local t = M.tab(player)
    if from == to or not valid_slot(t, from) or not valid_slot(t, to) or not t.slots[from] then
        return false
    end
    t.slots[from], t.slots[to] = t.slots[to], t.slots[from]
    tab_write(player, from)
    tab_write(player, to)
    M.settle(player)
    return true
end

local function later(player, fn)
    local guid = player:GetGUID()
    CreateLuaEvent(function()
        local p = GetPlayerByGUID(guid)
        if p then
            fn(p)
            M.refresh(p)
            M.send_tab(p)
        end
    end, 1, 1)
end

local function split(text)
    local fields = {}
    for field in (text .. "\t"):gmatch("([^\t]*)\t") do
        fields[#fields + 1] = field
    end
    return fields
end

function M.on_addon(_, sender, msg_type, prefix, msg, target)
    if prefix ~= K.PREFIX then
        return
    end
    if msg_type ~= 7 or not target or not sender or target:GetGUIDLow() ~= sender:GetGUIDLow() then
        return false
    end
    local f = split(msg or "")
    local n = function(i)
        return math.floor(tonumber(f[i]) or -1)
    end
    if f[1] == "HELLO" then
        later(sender, function() end)
    elseif f[1] == "TAKE" then
        local slot = n(2)
        later(sender, function(p)
            M.take_out(p, slot)
        end)
    elseif f[1] == "PUT" then
        local bag, slot, to = n(2), n(3), n(4)
        later(sender, function(p)
            M.put_in(p, bag, slot, to > 0 and to or nil)
        end)
    elseif f[1] == "MOVE" then
        local from, to = n(2), n(3)
        later(sender, function(p)
            M.move(p, from, to)
        end)
    end
    return false
end

-- Wiring -----------------------------------------------------------------------------------------

local function poll()
    for _, player in ipairs(GetPlayersInWorld() or {}) do
        M.refresh(player)
    end
end

RegisterPlayerEvent(K.PLAYER_EVENT_ON_LOGIN, function(_, player)
    STATE[player:GetGUIDLow()] = nil
    TAB[player:GetGUIDLow()] = nil
    M.migrate(player)
    M.refresh(player, true)
    local waiting = M.pending_count(player)
    if waiting > 0 then
        say(player, string.format("%d charm item%s waiting for you: make room and type .charms claim.", waiting,
            waiting == 1 and "" or "s"))
    end
end)
RegisterPlayerEvent(K.PLAYER_EVENT_ON_LOGOUT, function(_, player)
    STATE[player:GetGUIDLow()] = nil
    TAB[player:GetGUIDLow()] = nil
end)
RegisterServerEvent(K.PLAYER_EVENT_ON_ADDON, M.on_addon)
RegisterPlayerEvent(K.PLAYER_EVENT_ON_KILL_CREATURE, on_kill)
-- A pet's or totem's killing blow comes as PLAYER_EVENT_ON_PET_KILL (owner, killed) instead.
RegisterPlayerEvent(58, on_kill)
RegisterPlayerEvent(K.PLAYER_EVENT_ON_COMMAND, on_command)
RegisterPlayerEvent(12, on_xp) -- PLAYER_EVENT_ON_GIVE_XP
RegisterPlayerEvent(15, on_rep) -- PLAYER_EVENT_ON_REPUTATION_CHANGE
-- The unique list from rustwrath_charms_uniques.lua, when that file loaded first.
if RUSTWRATH_CHARM_UNIQUES then
    M.add_uniques(RUSTWRATH_CHARM_UNIQUES)
end
-- Deferred: the bridge and rustwrath_enchant_rows.lua load after this file (alphabetical), and
-- rw_native calls belong in a world-update event. A reload re-applies everyone's auras.
CreateLuaEvent(function()
    ensure()
    STATE = {}
    for _, player in ipairs(GetPlayersInWorld() or {}) do
        M.migrate(player)
    end
    poll()
end, 1, 1)
CreateLuaEvent(poll, K.POLL_MS, 0)
PrintInfo("[rustwrath_charms] loaded")
