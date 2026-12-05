--[[
RustWrath: rating enchants in the random enchant pool. ALE (Eluna) Lua, live: no core rebuild, no
restart.

The pool both the loot roller (`rustwrath_random_enchants.lua`) and the Enchant Bottle draw from is
world table `item_enchantment_random_tiers`. mod-random-enchants ships it with vanilla-era stats:
of 700 rows only Critical Strike (T2-T5), two Defense rows and three combos carry a rating, so
Haste, Hit, Expertise, Armor Penetration, Resilience, Dodge, Parry and Block never rolled (owner,
2026-12-04: "where is haste rating and similar rating stuff?").

This script adds one stock SpellItemEnchantment.dbc enchant per stat and tier (single-stat rows,
no meta-gem condition, no level requirement), so every stat has a T1-T5 ladder and the bottle's
Empower (same stat one tier up) works along it. Stock 3.3.5 has no single-rating enchant above +34
for these stats (Critical Strike goes to +56), so T5 here is +34; larger values need server-only
enchants (spellitemenchantment_dbc band 100600-100999). Block Rating stops at T4 (+20 is the stock
maximum). Rows are inserted only when missing, so loading again changes nothing. The bottle reads
the pool when it loads: after the first load of this file, reload ALE once more (or touch any
script) so the bottle sees the new rows; the loot roller queries per roll and sees them at once.
]]

-- { stat, class, { T1, T2, T3, T4, T5 } } enchant ids; 0 = no stock enchant for that tier.
local LADDERS = {
    { "Haste Rating", "ANY", { 3267, 3270, 3295, 3831, 3739 } },          -- +4 +8 +16 +23 +34
    { "Hit Rating", "ANY", { 2873, 2764, 2935, 3234, 3742 } },            -- +4 +8 +15 +20 +34
    { "Expertise Rating", "ANY", { 3094, 3778, 3231, 3524, 3746 } },      -- +4 +8 +15 +20 +34
    { "Armor Penetration", "ANY", { 3765, 3882, 3452, 3525, 3745 } },     -- +4 +8 +16 +20 +34
    { "Resilience Rating", "ANY", { 2856, 2788, 2789, 3245, 3744 } },     -- +4 +9 +15 +20 +34
    { "Dodge Rating", "ANY", { 2871, 2797, 2796, 3522, 3740 } },          -- +4 +9 +15 +20 +34
    { "Parry Rating", "ANY", { 3359, 2754, 3648, 3523, 3741 } },          -- +4 +8 +14 +20 +34
    { "Block Rating", "ARMOR", { 2972, 863, 1985, 1986, 0 } },            -- +4 +10 +15 +20
    { "Defense Rating", "ANY", { 112, 0, 1949, 1961, 1973 } },            -- +3 (T2 +6/+7 stock) +14 +24 +38
    { "Critical Strike Rating", "ANY", { 2838, 0, 0, 0, 0 } },            -- +7 (T2-T5 stock)
}

local added = 0
for _, ladder in ipairs(LADDERS) do
    for tier, id in ipairs(ladder[3]) do
        if id ~= 0 then
            local have = WorldDBQuery(string.format(
                "SELECT 1 FROM `item_enchantment_random_tiers` WHERE `enchantID` = %d", id))
            if not have then
                WorldDBQuery(string.format(
                    "INSERT INTO `item_enchantment_random_tiers` (`enchantID`, `tier`, `class`, `exclusiveSubClass`)"
                        .. " VALUES (%d, %d, '%s', NULL)", id, tier, ladder[2]))
                added = added + 1
            end
        end
    end
end

PrintInfo(string.format("[rustwrath_rating_enchants] %d rating enchant rows added to the pool", added))
