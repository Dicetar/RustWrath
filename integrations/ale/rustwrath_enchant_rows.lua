--[[
RustWrath: the rows behind the scripted T6/T7 enchants. ALE (Eluna) Lua, live.

Shared by `rustwrath_enchant_procs.lua` (batch 2) and `rustwrath_enchant_armor.lua` (batches 3
and 4), which call it from their deferred `ensure()`, after every script has loaded.

Global `RW_ENCHANT_ROWS`:
  ensure_spells(spells, first, last) -> made | nil, why
      spells: { { id, name, shell, school = mask?, set = { Column = "sql value" }? }, ... }
      Each missing spell is cloned from its seeded shell (a row of spell_dbc), named, given the
      enchant defaults below (and `set` on top), then the range is loaded live through the
      rw_native bridge.
  ensure_enchants(families, first, last) -> made, pooled | nil, why
      families: { { ids = { [6] = id, [7] = id }, names = { [6] = "...", [7] = "..." },
                    class = "WEAPON" | "ARMOR" | "ANY" }, ... }
      Inserts the missing enchant rows (no effects: the scripts do the work), loads them live,
      adds them to the random-enchant pool and reloads the Enchant Bottle.
  drop_levels(ids, roll) -> changed | nil, why
      Owner, 2026-12-05: no required level on RustWrath's T6/T7 enchants; any character can use
      one. The loot roller and the bottle still hand out T6 from level 60 and T7 from 70: they read
      `RUSTWRATH_ENCHANT_ROLL_LEVEL[id]` (filled here from `roll`, id -> level) before the row's
      MinLevel. Rows made before that change are set to level 0 live (rw_native 7).
The defaults make the effect spells flat and certain: no reflection, no crit, no line of sight,
always hit, and they ignore the caster's damage and healing modifiers.
]]

local R = {}
RW_ENCHANT_ROWS = R

-- The level from which loot and the bottle hand out a tier; the enchants themselves need none.
local LEVEL = { [6] = 60, [7] = 70 }
RUSTWRATH_ENCHANT_ROLL_LEVEL = RUSTWRATH_ENCHANT_ROLL_LEVEL or {}

-- Records each id's hand-out level and takes the required level off its row, live.
function R.drop_levels(roll)
    local zero = {}
    for id, level in pairs(roll) do
        RUSTWRATH_ENCHANT_ROLL_LEVEL[id] = level
        zero[id] = 0
    end
    if type(rw_native_set_enchant_levels) ~= "function" then
        return nil, "the rw_native bridge is not loaded"
    end
    return rw_native_set_enchant_levels(zero)
end

local DEFAULTS = {
    Description_Lang_enUS = "''",
    RangeIndex = "13", -- anywhere: the script already chose the target
    AttributesEx = tostring(0x00000080), -- NO_REFLECTION
    AttributesEx2 = tostring(0x20000000 + 0x00000004), -- CANT_CRIT, IGNORE_LINE_OF_SIGHT
    AttributesEx3 = tostring(0x00040000), -- ALWAYS_HIT
    AttributesEx6 = tostring(0x20000000), -- IGNORE_CASTER_DAMAGE_MODIFIERS: flat numbers
}

local function spell_columns()
    local q = WorldDBQuery("SELECT COLUMN_NAME FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() "
        .. "AND TABLE_NAME = 'spell_dbc' ORDER BY ORDINAL_POSITION")
    local list = {}
    if q then
        repeat
            list[#list + 1] = q:GetString(0)
        until not q:NextRow()
    end
    return list
end

local function insert_spells(spells)
    local columns, made = nil, 0
    for _, s in ipairs(spells) do
        if not WorldDBQuery("SELECT 1 FROM spell_dbc WHERE ID = " .. s.id) then
            columns = columns or spell_columns()
            if #columns == 0 then
                return nil, "spell_dbc columns could not be read"
            end
            local set = {}
            for k, v in pairs(DEFAULTS) do
                set[k] = v
            end
            set.ID = tostring(s.id)
            set.Name_Lang_enUS = "'" .. s.name:gsub("'", "''") .. "'"
            if s.school then
                set.SchoolMask = tostring(s.school)
            end
            for k, v in pairs(s.set or {}) do
                set[k] = v
            end
            local list = {}
            for _, name in ipairs(columns) do
                list[#list + 1] = set[name] or ("`" .. name .. "`")
            end
            WorldDBQuery(string.format("INSERT INTO spell_dbc SELECT %s FROM spell_dbc WHERE ID = %d",
                table.concat(list, ", "), s.shell))
            made = made + 1
        end
    end
    return made
end

local function load_spells(first, last)
    local missing = false
    for id = first, last do
        if not GetSpellInfo(id) then
            missing = true
        end
    end
    if not missing then
        return true
    end
    local ok, info = rw_native_apply_range("spell_dbc", first, last)
    if ok then
        return true
    end
    for id = first, last do
        if not GetSpellInfo(id) then
            local one, why = rw_native_apply("spell_dbc", id)
            if not one then
                return nil, string.format("spell %d: %s (range: %s)", id, tostring(why), tostring(info))
            end
        end
    end
    return true
end

function R.ensure_spells(spells, first, last)
    if type(rw_native_apply) ~= "function" or type(rw_native_apply_range) ~= "function" then
        return nil, "the rw_native bridge is not loaded"
    end
    local made, why = insert_spells(spells)
    if not made then
        return nil, why
    end
    local ok, load_why = load_spells(first, last)
    if not ok then
        return nil, "effect spells not loaded (" .. tostring(load_why) .. ")"
    end
    return made
end

local function insert_enchants(families)
    local made = 0
    for _, f in ipairs(families) do
        for tier, id in pairs(f.ids) do
            if not WorldDBQuery("SELECT 1 FROM `spellitemenchantment_dbc` WHERE `ID` = " .. id) then
                WorldDBQuery(string.format(
                    "INSERT INTO `spellitemenchantment_dbc` (`ID`, `Name_Lang_enUS`, `Name_Lang_Mask`, `MinLevel`)"
                        .. " VALUES (%d, '%s', 16712190, 0)", id, (f.names[tier]:gsub("'", "''"))))
                made = made + 1
            end
        end
    end
    return made
end

local function load_enchants(first, last)
    local ok = rw_native_apply_range("spellitemenchantment_dbc", first, last)
    if ok then
        return true
    end
    for id = first, last do
        local one, why = rw_native_apply("spellitemenchantment_dbc", id)
        if not one and not tostring(why):find("already loaded", 1, true) then
            return nil, string.format("enchant %d: %s", id, tostring(why))
        end
    end
    return true
end

local function add_pool_rows(families)
    local added = 0
    for _, f in ipairs(families) do
        for tier, id in pairs(f.ids) do
            if not WorldDBQuery("SELECT 1 FROM `item_enchantment_random_tiers` WHERE `enchantID` = " .. id) then
                WorldDBQuery(string.format(
                    "INSERT INTO `item_enchantment_random_tiers` (`enchantID`, `tier`, `class`, `exclusiveSubClass`)"
                        .. " VALUES (%d, %d, '%s', NULL)", id, tier, f.class or "WEAPON"))
                added = added + 1
            end
        end
    end
    return added
end

function R.ensure_enchants(families, first, last)
    if type(rw_native_apply) ~= "function" or type(rw_native_apply_range) ~= "function" then
        return nil, "the rw_native bridge is not loaded"
    end
    local made = insert_enchants(families)
    local ok, why = load_enchants(first, last)
    if not ok then
        return nil, "enchants not loaded (" .. tostring(why) .. "); pool unchanged"
    end
    local roll = {}
    for _, f in ipairs(families) do
        for tier, id in pairs(f.ids) do
            roll[id] = LEVEL[tier]
        end
    end
    local dropped, drop_why = R.drop_levels(roll)
    if not dropped then
        PrintInfo("[rustwrath_enchant_rows] required levels kept: " .. tostring(drop_why))
    elseif dropped > 0 then
        PrintInfo(string.format("[rustwrath_enchant_rows] required level removed from %d enchants", dropped))
    end
    local pooled = add_pool_rows(families)
    if type(RUSTWRATH_ENCHANT_BOTTLE_RELOAD) == "function" then
        RUSTWRATH_ENCHANT_BOTTLE_RELOAD()
    end
    return made, pooled
end
