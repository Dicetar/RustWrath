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
  hand_out(tier, kind) -> first level, last level | nil
  scale(level) -> early strength, 0..1
The defaults make the effect spells flat and certain: no reflection, no crit, no line of sight,
always hit, and they ignore the caster's damage and healing modifiers.

Early access (owner, 2026-12-07: early-level characters get a real way to T6 and T7). Each family
is one of three kinds:
- "full" (the default): a flat-number family (450 Shadow, +48 Strength). Its rows keep the
  level-80 numbers and are handed out from level 60 (T6) and 70 (T7), as before.
- "percent": every number is a percent of something that already grows with level (damage,
  health, speed). Its rows are handed out at full strength from level 10 (T6) and 20 (T7).
- "early": the early version of a flat family, a row of its own with the family's name before the
  colon (so the bottle's Reroll, Gamble and Empower treat it as the same family). Handed out from
  10 (T6) and 20 (T7) until the full row takes over: up to level 59 (T6) and 69 (T7). A scripted
  early row's numbers are the full numbers times `scale(wearer level)`, so they grow with the
  wearer and reach the full numbers at 80; a stat early row has fixed lower stats.
`RUSTWRATH_ENCHANT_ROLL_MAX_LEVEL[id]` holds the last level an early row is handed out at.
]]

local R = {}
RW_ENCHANT_ROWS = R

-- The levels from which loot and the bottle hand out a tier; the enchants themselves need none.
local LEVEL = { [6] = 60, [7] = 70 }
local EARLY_LEVEL = { [6] = 10, [7] = 20 }
RUSTWRATH_ENCHANT_ROLL_LEVEL = RUSTWRATH_ENCHANT_ROLL_LEVEL or {}
RUSTWRATH_ENCHANT_ROLL_MAX_LEVEL = RUSTWRATH_ENCHANT_ROLL_MAX_LEVEL or {}

-- The first and last level a row of `kind` ("full", "percent", "early") and `tier` is handed out.
function R.hand_out(tier, kind)
    if kind == "percent" then
        return EARLY_LEVEL[tier], nil
    elseif kind == "early" then
        return EARLY_LEVEL[tier], LEVEL[tier] - 1
    end
    return LEVEL[tier], nil
end

-- Early strength: the share of the level-80 numbers an early row gives at `level`. It follows how
-- creature health grows with level (a level-10 creature has about 3 % of a level-80 one's), so an
-- early proc takes about the same bite out of a same-level enemy at any level.
local SCALE = { { 1, 0.02 }, { 10, 0.03 }, { 20, 0.07 }, { 30, 0.12 }, { 40, 0.18 }, { 50, 0.25 },
    { 60, 0.33 }, { 70, 0.55 }, { 80, 1.0 } }
function R.scale(level)
    level = tonumber(level) or 1
    if level <= SCALE[1][1] then
        return SCALE[1][2]
    end
    for i = 2, #SCALE do
        local a, b = SCALE[i - 1], SCALE[i]
        if level <= b[1] then
            return a[2] + (b[2] - a[2]) * (level - a[1]) / (b[1] - a[1])
        end
    end
    return 1.0
end

-- Records each id's hand-out levels and takes the required level off its row, live. `roll` maps
-- id -> first level, or id -> { first, last }.
function R.drop_levels(roll)
    local zero = {}
    for id, level in pairs(roll) do
        if type(level) == "table" then
            RUSTWRATH_ENCHANT_ROLL_LEVEL[id] = level[1]
            RUSTWRATH_ENCHANT_ROLL_MAX_LEVEL[id] = level[2]
        else
            RUSTWRATH_ENCHANT_ROLL_LEVEL[id] = level
            RUSTWRATH_ENCHANT_ROLL_MAX_LEVEL[id] = nil
        end
        zero[id] = 0
    end
    if type(rw_native_set_enchant_levels) ~= "function" then
        return nil, "the rw_native bridge is not loaded"
    end
    return rw_native_set_enchant_levels(zero)
end

-- How the RustWrath client draws the effect spells (owner, 2026-12-07: enchant procs had no
-- look, so a proc could not be told from a plain hit). Sent as `RWROW spell_dbc` rows with the
-- stock SpellVisual of a spell of the same school and kind; the client draws its impact when the
-- spell lands. Stock clients ignore the whisper. Each script registers its spells with
-- `R.display({ { id, name, icon, school, visual }, ... })`.
local DISPLAYS = {}
local ICONS = "Interface\\Icons\\"

local function send_displays(player)
    if type(rw_native_send_row) ~= "function" or not player then
        return
    end
    for _, d in ipairs(DISPLAYS) do
        rw_native_send_row(player, "spell_dbc", d.id, {
            { "name", d.name }, { "icon", ICONS .. d.icon }, { "school_mask", d.school },
            { "visual", d.visual },
        })
    end
end

function R.display(list)
    for _, d in ipairs(list) do
        DISPLAYS[#DISPLAYS + 1] = d
    end
    for _, player in ipairs(GetPlayersInWorld() or {}) do
        send_displays(player)
    end
end

-- At login, a little after the bridge's own rows (`rw_native_bridge.lua` sends the live spells
-- without a visual), so these are the ones the client keeps.
RegisterPlayerEvent(3, function(_, player)
    player:RegisterEvent(function(_, _, _, p)
        send_displays(p)
    end, 3000, 1)
end)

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
            local first, last = R.hand_out(tier, f.kind)
            roll[id] = last and { first, last } or first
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
