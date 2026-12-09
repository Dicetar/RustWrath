--[[
RustWrath live table reloads (S02-05): one Lua face for the worldserver's own `.reload`
commands, so a script can refresh game data without a restart and without the rw_native DLL
patching a table's in-memory layout (which breaks whenever a struct moves).

    RWReload("spell_ranks")              -- true, "reload spell_ranks"
    RWReload("creature_template", 1234)  -- true, "reload creature_template 1234"
    RWReload("nope")                    -- nil, "no live reload for nope"

The reload itself runs on the worldserver's command queue (ALE's global RunCommand queues it,
it does not run inside the calling hook); the return value only says the command was accepted.
The tables below are the ones RustWrath uses. Every command but `spell_ranks` already existed in
AzerothCore's cs_reload.cpp; spell_ranks is added by integrations/server/patches/core/
S02-05-live-table-reloads.patch.

Safety, per table:
  - spell_ranks: SpellMgr::LoadSpellRanks() first calls LoadSpellTalentRanks(), which clears
    mSpellChains and nulls every SpellInfo::ChainEntry (SpellMgr.cpp UnloadSpellInfoChains), then
    rebuilds from DBC talents and the DB table. Live auras keep their SpellInfo pointers; the
    reload is one world-thread call, so no aura sees a half-built chain.
  - spell_area / spell_group / spell_group_stack_rules: the existing core handlers clear and
    rebuild their stores; area auras are re-checked on the next update.
  - creature_template / loot templates: the existing core handlers, unchanged.
Nothing here reloads DBC-backed tables (spell_dbc, spellitemenchantment_dbc): those come from the
client's DBC files plus rw_native rows, not from a world DB reload.
]]

local RELOADS = {
    -- Spell data
    spell_ranks = "reload spell_ranks",
    spell_area = "reload spell_area",
    spell_group = "reload spell_group",
    spell_group_stack_rules = "reload spell_group_stack_rules",
    -- Creatures
    creature_template = "reload creature_template",
    -- Loot templates (the core has one command per source table)
    creature_loot_template = "reload creature_loot_template",
    disenchant_loot_template = "reload disenchant_loot_template",
    fishing_loot_template = "reload fishing_loot_template",
    gameobject_loot_template = "reload gameobject_loot_template",
    item_loot_template = "reload item_loot_template",
    mail_loot_template = "reload mail_loot_template",
    milling_loot_template = "reload milling_loot_template",
    pickpocketing_loot_template = "reload pickpocketing_loot_template",
    player_loot_template = "reload player_loot_template",
    prospecting_loot_template = "reload prospecting_loot_template",
    reference_loot_template = "reload reference_loot_template",
    skinning_loot_template = "reload skinning_loot_template",
    spell_loot_template = "reload spell_loot_template",
}

-- The tables RWReload can refresh, sorted.
function RWReloadTables()
    local names = {}
    for name in pairs(RELOADS) do
        names[#names + 1] = name
    end
    table.sort(names)
    return names
end

-- Reloads one table without a restart. `entry` is only used where the core command takes one
-- (creature_template). Returns true, command | nil, reason.
function RWReload(table_name, entry)
    if type(RunCommand) ~= "function" then
        return nil, "RunCommand is not available"
    end
    local command = RELOADS[tostring(table_name)]
    if not command then
        return nil, "no live reload for " .. tostring(table_name)
    end
    if entry ~= nil and command == "reload creature_template" then
        local id = math.floor(tonumber(entry) or 0)
        if id <= 0 then
            return nil, "creature_template needs a positive entry"
        end
        command = command .. " " .. id
    end
    RunCommand(command)
    return true, command
end
