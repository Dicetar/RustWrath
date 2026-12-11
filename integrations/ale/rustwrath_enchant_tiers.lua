--[[
RustWrath: T6 and T7 random enchants, batch 1 (stat tiers). ALE (Eluna) Lua, live: no core
rebuild, no restart.

Design: `docs/architecture/rustwrath-enchant-catalog.md` (the owner-approved draft, families
#21-#24) and `docs/architecture/souls-strike-delivery-and-damage-hub.md` part 3 (the four
batches). Batch 1 is plain stat enchants (SpellItemEnchantment effect 5, ITEM_ENCHANTMENT_TYPE_STAT),
so it needs no hooks:

| Family | T6 | T7 | Class |
|---|---|---|---|
| #21 Titan's Measure | +48 Strength | +72 Strength | ANY |
| #22 Quickening | +48 Haste Rating | +72 Haste Rating | ANY |
| #23 Keen Covenant | +32 Critical Strike and +32 Haste Rating | +48 and +48 | ANY |
| #24 Keeper's Balance | +32 Defense Rating and +32 Stamina | +48 and +48 | ARMOR |

The single-stat families keep the stock effect signature (5:4 strength, 5:36 haste), so the
Enchant Bottle's Empower climbs to them from the stock T5 rows (+25-27 Strength, +34 Haste). The
random pool has no crit+haste or defense+stamina enchant below T6, so those two ladders start at
T6 and Empower only goes T6 to T7.

Levels: the enchants have no required level (owner, 2026-12-05: any character can use them).
The roller and the bottle hand the full rows out from level 60 (T6) and 70 (T7), and the early
rows (a third of the stats) from 10 and 20 until then, through `RUSTWRATH_ENCHANT_ROLL_LEVEL` and
`RUSTWRATH_ENCHANT_ROLL_MAX_LEVEL` (`rustwrath_enchant_rows.lua`, "Early access").

On load, from a deferred world-update event (the rw_native contract's one safe slot):
1. inserts each `spellitemenchantment_dbc` row that is missing (ids 100610-100617; band
   100600-100999 is RustWrath's),
2. loads them into the running server through the rw_native bridge (an enchant already loaded,
   for example after a server start, is refused and counts as loaded),
3. adds the pool rows to `item_enchantment_random_tiers` (tiers 6 and 7),
4. tells the Enchant Bottle to reread its enchants and pool.

The loot roller (`rustwrath_random_enchants.lua`) and the bottle (`rustwrath_enchant_bottle.lua`)
roll up to T7. Running this file again changes nothing.
]]

-- Stat arguments (ItemModType): 4 strength, 7 stamina, 12 defense rating, 32 crit rating,
-- 36 haste rating. Effects are listed in the same order on both tiers of a family, since the
-- bottle's family signature is ordered.
local STRENGTH, STAMINA, DEFENSE, CRIT, HASTE = 4, 7, 12, 32, 36
local ROWS = {
    { id = 100610, tier = 6, class = "ANY", name = "Titan's Measure: +48 Strength", stats = { { STRENGTH, 48 } } },
    { id = 100611, tier = 7, class = "ANY", name = "Titan's Measure: +72 Strength", stats = { { STRENGTH, 72 } } },
    { id = 100612, tier = 6, class = "ANY", name = "Quickening: +48 Haste Rating", stats = { { HASTE, 48 } } },
    { id = 100613, tier = 7, class = "ANY", name = "Quickening: +72 Haste Rating", stats = { { HASTE, 72 } } },
    { id = 100614, tier = 6, class = "ANY", name = "Keen Covenant: +32 Crit and Haste",
        stats = { { CRIT, 32 }, { HASTE, 32 } } },
    { id = 100615, tier = 7, class = "ANY", name = "Keen Covenant: +48 Crit and Haste",
        stats = { { CRIT, 48 }, { HASTE, 48 } } },
    { id = 100616, tier = 6, class = "ARMOR", name = "Keeper's Balance: +32 Defense, Stamina",
        stats = { { DEFENSE, 32 }, { STAMINA, 32 } } },
    { id = 100617, tier = 7, class = "ARMOR", name = "Keeper's Balance: +48 Defense, Stamina",
        stats = { { DEFENSE, 48 }, { STAMINA, 48 } } },
    -- Early rows (rustwrath_enchant_rows.lua, "Early access"): a stat cannot grow with the wearer,
    -- so these carry a third of the full stats and are handed out from level 10 (T6) and 20 (T7)
    -- until the full rows take over at 60 and 70. Same stats as the full rows, so the bottle's
    -- Reroll, Gamble and Empower treat them as the same family.
    { id = 100674, tier = 6, kind = "early", class = "ANY", name = "Titan's Measure: +16 Strength",
        stats = { { STRENGTH, 16 } } },
    { id = 100675, tier = 7, kind = "early", class = "ANY", name = "Titan's Measure: +24 Strength",
        stats = { { STRENGTH, 24 } } },
    { id = 100676, tier = 6, kind = "early", class = "ANY", name = "Quickening: +16 Haste Rating",
        stats = { { HASTE, 16 } } },
    { id = 100677, tier = 7, kind = "early", class = "ANY", name = "Quickening: +24 Haste Rating",
        stats = { { HASTE, 24 } } },
    { id = 100678, tier = 6, kind = "early", class = "ANY", name = "Keen Covenant: +11 Crit and Haste",
        stats = { { CRIT, 11 }, { HASTE, 11 } } },
    { id = 100679, tier = 7, kind = "early", class = "ANY", name = "Keen Covenant: +16 Crit and Haste",
        stats = { { CRIT, 16 }, { HASTE, 16 } } },
    { id = 100680, tier = 6, kind = "early", class = "ARMOR", name = "Keeper's Balance: +11 Defense, Stamina",
        stats = { { DEFENSE, 11 }, { STAMINA, 11 } } },
    { id = 100681, tier = 7, kind = "early", class = "ARMOR", name = "Keeper's Balance: +16 Defense, Stamina",
        stats = { { DEFENSE, 16 }, { STAMINA, 16 } } },
}
-- The id ranges loaded live: the full rows, then the early rows.
local RANGES = { { 100610, 100617 }, { 100674, 100681 } }

local STAT_EFFECT = 5 -- ITEM_ENCHANTMENT_TYPE_STAT

local function log(text)
    PrintInfo("[rustwrath_enchant_tiers] " .. text)
end

local function insert_missing_rows()
    local added = 0
    for _, row in ipairs(ROWS) do
        if not WorldDBQuery("SELECT 1 FROM `spellitemenchantment_dbc` WHERE `ID` = " .. row.id) then
            local columns, values = { "`ID`" }, { tostring(row.id) }
            for e, stat in ipairs(row.stats) do
                columns[#columns + 1] = string.format("`Effect_%d`, `EffectPointsMin_%d`, `EffectPointsMax_%d`, `EffectArg_%d`",
                    e, e, e, e)
                values[#values + 1] = string.format("%d, %d, %d, %d", STAT_EFFECT, stat[2], stat[2], stat[1])
            end
            columns[#columns + 1] = "`Name_Lang_enUS`, `Name_Lang_Mask`, `MinLevel`"
            values[#values + 1] = string.format("'%s', 16712190, 0", (row.name:gsub("'", "''")))
            WorldDBQuery(string.format("INSERT INTO `spellitemenchantment_dbc` (%s) VALUES (%s)",
                table.concat(columns, ", "), table.concat(values, ", ")))
            added = added + 1
        end
    end
    return added
end

-- Loads the rows into the running server. The range call re-reads the table once; if it is
-- refused (a row already loaded, or no range call in this DLL), each row is tried on its own.
local function load_live()
    if type(rw_native_apply) ~= "function" then
        return nil, "the rw_native bridge is not loaded"
    end
    if type(rw_native_apply_range) == "function" then
        local all = true
        for _, r in ipairs(RANGES) do
            if not rw_native_apply_range("spellitemenchantment_dbc", r[1], r[2]) then
                all = false
            end
        end
        if all then
            return #ROWS
        end
    end
    local loaded, failed = 0, {}
    for _, row in ipairs(ROWS) do
        local ok, info = rw_native_apply("spellitemenchantment_dbc", row.id)
        if ok or tostring(info):find("already loaded", 1, true) then
            loaded = loaded + 1
        else
            failed[#failed + 1] = row.id .. ": " .. tostring(info)
        end
    end
    if #failed > 0 then
        return nil, table.concat(failed, "; ")
    end
    return loaded
end

-- Retired from the pool (owner, 2026-12-11: T6/T7 must change how you play, not add a few points of
-- one stat): Titan's Measure and Quickening, full and early rows. The enchants stay loaded, so items
-- that already carry one keep it; loot and the bottle no longer hand them out.
local RETIRED = { [100610] = true, [100611] = true, [100612] = true, [100613] = true,
    [100674] = true, [100675] = true, [100676] = true, [100677] = true }

local function add_pool_rows()
    local added = 0
    for id in pairs(RETIRED) do
        WorldDBQuery("DELETE FROM `item_enchantment_random_tiers` WHERE `enchantID` = " .. id)
    end
    for _, row in ipairs(ROWS) do
        if RETIRED[row.id] then
            -- not pooled
        elseif not WorldDBQuery("SELECT 1 FROM `item_enchantment_random_tiers` WHERE `enchantID` = " .. row.id) then
            WorldDBQuery(string.format(
                "INSERT INTO `item_enchantment_random_tiers` (`enchantID`, `tier`, `class`, `exclusiveSubClass`)"
                    .. " VALUES (%d, %d, '%s', NULL)", row.id, row.tier, row.class))
            added = added + 1
        end
    end
    return added
end

local function ensure()
    local inserted = insert_missing_rows()
    local loaded, reason = load_live()
    if not loaded then
        -- The pool must never offer an enchant the server cannot apply.
        log(string.format("%d rows inserted; not loaded live (%s); pool unchanged", inserted, tostring(reason)))
        return
    end
    local dropped, drop_why = 0, "rustwrath_enchant_rows.lua is not loaded"
    if type(RW_ENCHANT_ROWS) == "table" then
        local roll = {}
        for _, row in ipairs(ROWS) do
            local first, last = RW_ENCHANT_ROWS.hand_out(row.tier, row.kind)
            roll[row.id] = last and { first, last } or first
        end
        dropped, drop_why = RW_ENCHANT_ROWS.drop_levels(roll)
    end
    if not dropped then
        log("required levels kept: " .. tostring(drop_why))
    end
    local pooled = add_pool_rows()
    if type(RUSTWRATH_ENCHANT_BOTTLE_RELOAD) == "function" then
        RUSTWRATH_ENCHANT_BOTTLE_RELOAD()
    end
    log(string.format("T6/T7 stat enchants %d-%d and early %d-%d: %d rows inserted, %d loaded live, %d added"
        .. " to the pool, required level removed from %d", RANGES[1][1], RANGES[1][2], RANGES[2][1], RANGES[2][2],
        inserted, loaded, pooled, dropped or 0))
end

CreateLuaEvent(ensure, 1000, 1)
