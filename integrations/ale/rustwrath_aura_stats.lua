--[[
RustWrathAuraStats: aura-sourced RustWrath custom stats (S02-03).

A data-driven route from auras to the server's custom unit stats (Poise, Souls Stamina, Craft
Focus): for every aura id in a Lua table, the stats it grants while the aura is on the unit are
added as named modifiers on aura apply and removed on aura remove, through the ALE Unit methods
AddRWStatMod/RemoveRWStatMod.

    -- Content registers entries at load (or any time before the aura is applied):
    RustWrathAuraStats.add(12345, "craft_focus", 5)                -- +5 Craft Focus
    RustWrathAuraStats.add(23456, "poise", 2, { per_stack = true }) -- +2 Poise per stack

The modifier's source is 'aura:<aura id>:<key>' (the key defaults to the stat name), so a second
apply replaces the first instead of adding up, and the remove clears exactly what the apply
added. Two entries of one aura may share a stat when they pass different keys. The list starts
empty: no aura id is hard-coded here, content fills it.

Install: copy this file into the server's `run\lua_scripts` folder with the other rustwrath_*
files. It needs the S02-03 stat methods on the server build; on an older build the handlers do
nothing (checked at call time).

Limits: a stack change that fires no apply or remove event keeps the amount of the last apply.
An aura already on a unit when this script loads is not swept (no unit list): a re-apply
replaces its modifier, and a remove clears it while its entry is still listed. The file reuses
the global table on reload, so entries other scripts added survive.
]]

RustWrathAuraStats = RustWrathAuraStats or {}

local M = RustWrathAuraStats

-- [aura id] = { { stat = <name>, amount = <number>, per_stack = <bool>, key = <string> }, ... }
M.entries = M.entries or {}

-- The modifier source of one entry: per aura and key, never per script run.
function M.source(auraId, entry)
    return "aura:" .. auraId .. ":" .. (entry.key or entry.stat)
end

-- Registers (or replaces, by key) one aura's stat. Returns the entry, or nil for bad arguments.
function M.add(auraId, stat, amount, opts)
    if type(auraId) ~= "number" or auraId <= 0 or type(stat) ~= "string" or stat == ""
        or type(amount) ~= "number" then
        return nil
    end
    local entry = { stat = stat, amount = amount, per_stack = (opts and opts.per_stack) or false,
        key = (opts and opts.key) or stat }
    local list = M.entries[auraId] or {}
    M.entries[auraId] = list
    for i = 1, #list do
        if (list[i].key or list[i].stat) == entry.key then
            list[i] = entry
            return entry
        end
    end
    list[#list + 1] = entry
    return entry
end

-- The amount one entry applies now: its amount, times the stack count when it asks for it.
local function amount_now(entry, aura)
    if not entry.per_stack then
        return entry.amount
    end
    local stacks = 1
    if type(aura.GetStackAmount) == "function" then
        stacks = tonumber(aura:GetStackAmount()) or 1
    end
    return entry.amount * math.max(0, stacks)
end

local function aura_applied(unit, aura)
    if not unit or not aura then
        return
    end
    local id = aura:GetAuraId()
    local list = id and M.entries[id]
    if not list or #list == 0 or type(unit.AddRWStatMod) ~= "function" then
        return
    end
    for i = 1, #list do
        local entry = list[i]
        unit:AddRWStatMod(entry.stat, M.source(id, entry), amount_now(entry, aura))
    end
end

local function aura_removed(unit, aura)
    if not unit or not aura then
        return
    end
    local id = aura:GetAuraId()
    local list = id and M.entries[id]
    if not list or #list == 0 or type(unit.RemoveRWStatMod) ~= "function" then
        return
    end
    for i = 1, #list do
        local entry = list[i]
        unit:RemoveRWStatMod(entry.stat, M.source(id, entry))
    end
end

RegisterPlayerEvent(64, function(_, unit, aura) aura_applied(unit, aura) end) -- PLAYER_EVENT_ON_AURA_APPLY
RegisterAllCreatureEvent(5, function(_, unit, aura) aura_applied(unit, aura) end) -- ALL_CREATURE_EVENT_ON_AURA_APPLY
RegisterPlayerEvent(67, function(_, unit, aura) aura_removed(unit, aura) end) -- PLAYER_EVENT_ON_AURA_REMOVE
RegisterAllCreatureEvent(8, function(_, unit, aura) aura_removed(unit, aura) end) -- ALL_CREATURE_EVENT_ON_AURA_REMOVE
