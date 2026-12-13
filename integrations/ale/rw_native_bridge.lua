--[[
RustWrath live-template bridge for ALE (H01). One small Lua file between the server's rw_native
DLL and the scripts/WM: it loads the module, applies one row or a range, and sends the client
notice the contract fixes (RWNATIVE <table> <entry>).

Install: build the module per integrations/native/rw_native/README.md, put rw_native.dll and
rw_native_<n>.dll in run/lua_cmodules, then copy this file into run/lua_scripts under this name
(rw_native_bridge.lua; see below). ALE's auto-reload or .reload ALE loads it; no config change.
Without the module this file only logs a line and does nothing.

Timing: call rw_native_apply/rw_native_apply_range from a deferred ALE event
(CreateLuaEvent(function() ... end, 1)), never from a player/creature/map handler directly; the
contract's thread rule explains why. A .reload ALE cancels a pending event, so re-issue after one.

The notice is sent by this file, not the DLL: the contract makes it the caller's step.
]]

local PREFIX = "RWNATIVE"
local KNOWN_TABLES = {
    "item_template",
    "gameobject_template",
    "creature_template_model",
    "spell_dbc",
    "spellitemenchantment_dbc",
    "spell_proc",
    "spell_linked_spell",
    "quest_template",
}

-- The DLLs live in run/lua_cmodules, relative to the worldserver's working directory (the same
-- base ALE.ScriptPath uses). ALE rebuilds package.cpath from its script folders and
-- ALE.RequireCPaths on every reload; adding the folder here means no config change is needed.
if not package.cpath:find("lua_cmodules", 1, true) then
    package.cpath = package.cpath .. ";lua_cmodules/?.dll"
end

-- This file must not be named rw_native.lua: ALE puts lua_scripts/?.lua on package.path, which
-- require searches before package.cpath, so require("rw_native") would load this script again
-- and return true instead of the DLL's module table (found live on BridgeLab, 2026-12-03).
local loaded, module = pcall(require, "rw_native")
if not loaded or type(module) ~= "table" then
    PrintInfo("[rw_native] module not loaded (" .. tostring(module) ..
        "); put rw_native.dll and rw_native_<n>.dll in run/lua_cmodules and .reload ALE")
    return
end

rw_native = module

-- ALE defines no CHAT_MSG_* globals; 7 is CHAT_MSG_WHISPER in 3.3.5's ChatMsg.
local CHAT_MSG_WHISPER_ID = 7

-- S02-01: the RustWrath channel when mod-ale has SendRW (no 255-byte cap, no chat), else the
-- addon whisper to oneself every script used before. The server's SendRW falls back by itself
-- when the client has not said HELLO yet, so this only picks the method that exists.
local function send(player, prefix, text)
    if player.SendRW then
        player:SendRW(prefix, text)
        return
    end
    player:SendAddonMessage(prefix, text, CHAT_MSG_WHISPER_ID, player)
end

-- The notice is best effort: a failure here must not hide an upsert that already succeeded.
local function notify(table_name, entry)
    for _, player in ipairs(GetPlayersInWorld()) do
        local sent, err = pcall(send, player, PREFIX, table_name .. " " .. entry)
        if not sent then
            PrintInfo("[rw_native] notice to " .. tostring(player:GetName()) .. " failed: " .. tostring(err))
            return
        end
    end
end

-- Server-fed rows (the client's crates/benilla-app/src/server_rows.rs): game data a stock client
-- DBC lacks, sent as "RWROW\t<table>\t<id>\t<key>=<value>..." over the RustWrath channel, or as an
-- addon whisper when the channel or SendRW is absent (S02-01). The client applies rows by table
-- in one handler, so a new kind of data is a client function-body change (live code, no restart)
-- and new rows need no client change at all.
local ROW_PREFIX = "RWROW"

-- One row's wire text. Tabs separate fields, so none may appear inside a value.
local function row_text(table_name, id, fields)
    local parts = { table_name, tostring(id) }
    for _, field in ipairs(fields) do
        parts[#parts + 1] = field[1] .. "=" .. tostring(field[2]):gsub("\t", " ")
    end
    return table.concat(parts, "\t")
end

local function send_rows(player, rows)
    for _, row in ipairs(rows) do
        if not pcall(send, player, ROW_PREFIX, row) then
            return
        end
    end
end

local function send_rows_to_all(rows)
    for _, player in ipairs(GetPlayersInWorld()) do
        send_rows(player, rows)
    end
end

-- spellitemenchantment_dbc (H01-06): live-added enchants, and the server-only bands
-- (WM 100500-100599, RustWrath 100600-102999) at login.
local SERVER_ENCHANTS_FIRST, SERVER_ENCHANTS_LAST = 100500, 102999

local function enchant_rows(first, last)
    local rows = {}
    local query = WorldDBQuery(string.format(
        "SELECT ID, Flags, MinLevel, Name_Lang_enUS FROM spellitemenchantment_dbc WHERE ID BETWEEN %d AND %d",
        first, last))
    if query then
        repeat
            local name = query:GetString(3)
            if name ~= "" then
                rows[#rows + 1] = row_text("spellitemenchantment_dbc", query:GetUInt32(0), {
                    { "name", name }, { "flags", query:GetUInt32(1) }, { "min_level", query:GetUInt32(2) },
                })
            end
        until not query:NextRow()
    end
    return rows
end

-- spell_dbc (H01-05): a live-added spell's name, description and the targeting fields the
-- client's catalog draws. SpellIconID is an index into SpellIcon.dbc, not the texture path the
-- client's row wants, so the icon is omitted and the UI keeps its fallback. The client's
-- `spell_dbc` arm reads these exact keys (crates/benilla-app/src/server_rows.rs).
--
-- `melee=1` is a client-only style, not a column: the spell's damage floats melee white instead
-- of spell gold. A script marks its spell with rw_native_style_melee before the row goes out
-- (the Souls strikes, which are weapon swings delivered as spells). Kept for this script load;
-- the marking script marks again when it loads.
local MELEE_STYLED = {}
-- Spells the client flies as a shot of the caster's ranged weapon: the arrow, bullet or thrown
-- model and the shooting clip (`ranged=1` sets the record's `Attributes & 0x2`, which the
-- client reads; the server's own row does not carry the bit, which would ask for ammunition).
local RANGED_STYLED = {}
function rw_native_style_ranged(id)
    RANGED_STYLED[id] = true
end
function rw_native_style_melee(id)
    MELEE_STYLED[id] = true
end

local function spell_rows(first, last)
    local rows = {}
    local query = WorldDBQuery(string.format(
        "SELECT ID, Name_Lang_enUS, SchoolMask, Description_Lang_enUS, Targets, " ..
        "ImplicitTargetA_1, RangeIndex, EffectRadiusIndex_1, Speed " ..
        "FROM spell_dbc WHERE ID BETWEEN %d AND %d",
        first, last))
    if query then
        repeat
            local name = query:GetString(1)
            if name and name ~= "" then
                local description = query:GetString(3)
                local id = query:GetUInt32(0)
                rows[#rows + 1] = row_text("spell_dbc", id, {
                    { "name", name },
                    { "melee", MELEE_STYLED[id] and 1 or 0 },
                    { "ranged", RANGED_STYLED[id] and 1 or 0 },
                    -- Yards a second, whole: a projectile's flight (0 lands at once).
                    { "speed", math.floor((query:GetFloat(8) or 0) + 0.5) },
                    { "school_mask", query:GetUInt32(2) },
                    { "description", description and description or "" },
                    { "targets", query:GetUInt32(4) },
                    { "implicit_target", query:GetUInt32(5) },
                    { "range_index", query:GetUInt32(6) },
                    { "radius_index", query:GetUInt32(7) },
                })
            end
        until not query:NextRow()
    end
    return rows
end

-- The rows a just-applied upsert should send, if its table has a client-side store.
local function rows_for(table_name, first, last)
    if table_name == "spellitemenchantment_dbc" then
        return enchant_rows(first, last)
    end
    if table_name == "spell_dbc" then
        return spell_rows(first, last)
    end
    return {}
end

-- Live spells actually inserted at runtime, so a later login is told their row even though the
-- client's Spell.dbc lacks them. The bridge writes only this registry and the cache epochs; a
-- template row itself is never written here.
WorldDBQuery("CREATE TABLE IF NOT EXISTS rw_native_live_spell (" ..
    "spell_id INT UNSIGNED NOT NULL PRIMARY KEY)")

local function remember_live_spell(id)
    pcall(WorldDBQuery, string.format(
        "INSERT IGNORE INTO rw_native_live_spell (spell_id) VALUES (%d)", id))
end

local function live_spell_rows()
    local rows = {}
    local query = WorldDBQuery("SELECT spell_id FROM rw_native_live_spell")
    if query then
        repeat
            local id = query:GetUInt32(0)
            for _, row in ipairs(spell_rows(id, id)) do
                rows[#rows + 1] = row
            end
        until not query:NextRow()
    end
    return rows
end

-- quest_template (DLL v8): a client keeps every quest text it was ever sent, some of them on
-- disk, so after an apply the server pushes the new quest query answer unasked. Both a RustWrath
-- and a stock client store it over the old one. The ids are remembered, because a player who was
-- offline for the change still has the old text saved and gets the new one at login.
local SMSG_QUEST_QUERY_RESPONSE = 0x5D

WorldDBQuery("CREATE TABLE IF NOT EXISTS rw_native_live_quest (" ..
    "quest_id INT UNSIGNED NOT NULL PRIMARY KEY)")

local function quest_packet(id)
    local found, quest = rw_native.quest_template.read(id)
    if not found or #quest.packet == 0 then
        return nil
    end
    local packet = CreatePacket(SMSG_QUEST_QUERY_RESPONSE, #quest.packet)
    for i = 1, #quest.packet do
        packet:WriteUByte(quest.packet:byte(i))
    end
    return packet
end

local function is_bot(player)
    return player.IsBot ~= nil and player:IsBot()
end

-- The server already holds the new quests: a failure here must not hide that.
local function send_quests(ids, players)
    local sent, err = pcall(function()
        local packets = {}
        for _, id in ipairs(ids) do
            packets[#packets + 1] = quest_packet(id)
        end
        for _, player in ipairs(players) do
            if not is_bot(player) then
                for _, packet in ipairs(packets) do
                    player:SendPacket(packet)
                end
            end
        end
    end)
    if not sent then
        PrintInfo("[rw_native] quest text not sent to clients: " .. tostring(err))
    end
end

-- `info.quests` is the DLL's list of the quests it applied, "101,102".
local function announce_quests(info)
    local ids = {}
    for id in info.quests:gmatch("%d+") do
        ids[#ids + 1] = tonumber(id)
        pcall(WorldDBQuery, "INSERT IGNORE INTO rw_native_live_quest (quest_id) VALUES (" .. id .. ")")
    end
    send_quests(ids, GetPlayersInWorld())
    PrintInfo("[rw_native] quest_template applied: " .. info.quests ..
        (info.warnings ~= "" and "; warnings: " .. info.warnings or ""))
end

local function send_live_quests(player)
    if is_bot(player) or type(rw_native.quest_template) ~= "table" then
        return 0
    end
    local ids = {}
    local query = WorldDBQuery("SELECT quest_id FROM rw_native_live_quest ORDER BY quest_id")
    if query then
        repeat
            ids[#ids + 1] = query:GetUInt32(0)
        until not query:NextRow()
    end
    send_quests(ids, { player })
    return #ids
end

-- Send one table's rows for an id range to a player (a resend, or a row the client asked about
-- again). Returns how many rows went out.
function rw_native_send_rows(player, table_name, first, last)
    local rows = rows_for(table_name, first, last)
    send_rows(player, rows)
    return #rows
end

-- Send one row built by the caller: `fields` is a list of { key, value } pairs. For data that
-- is not read from a DB table here (alchemy's effect auras name and draw themselves this way).
function rw_native_send_row(player, table_name, id, fields)
    send_rows(player, { row_text(table_name, id, fields) })
end

-- A live spell this registry does not know: one loaded before the registry existed, or by a
-- script that then found it already loaded and never applied it again. Remembers it for later
-- logins and tells everyone in world now. Without its row a client has no record of the spell
-- and floats no damage number for it (the Souls main-hand strike, 857600, was such a spell).
-- Idempotent. Returns how many rows went out.
function rw_native_announce_spell(id)
    remember_live_spell(id)
    local rows = spell_rows(id, id)
    send_rows_to_all(rows)
    return #rows
end

-- Cache epochs: after a table-wide reload (refresh_all) every client must drop what it saved for
-- that table, including clients that were offline then. The epoch is kept in the world DB and
-- repeated at login as "RWNATIVE <table> all <epoch>"; the client remembers the last epoch it
-- obeyed, so a repeat drops nothing. WorldDBQuery runs synchronously, DDL included.
WorldDBQuery("CREATE TABLE IF NOT EXISTS rw_native_cache_epoch (" ..
    "table_name VARCHAR(64) NOT NULL PRIMARY KEY, epoch INT UNSIGNED NOT NULL)")

local function cache_epochs()
    local epochs = {}
    local query = WorldDBQuery("SELECT table_name, epoch FROM rw_native_cache_epoch")
    if query then
        repeat
            epochs[query:GetString(0)] = query:GetUInt32(1)
        until not query:NextRow()
    end
    return epochs
end

-- PLAYER_EVENT_ON_LOGIN (3): the cache epochs and the server-only rows, before the player
-- hovers anything.
RegisterPlayerEvent(3, function(_, player)
    for table_name, epoch in pairs(cache_epochs()) do
        pcall(send, player, PREFIX, table_name .. " all " .. epoch)
    end
    local rows = enchant_rows(SERVER_ENCHANTS_FIRST, SERVER_ENCHANTS_LAST)
    send_rows(player, rows)
    local live = live_spell_rows()
    send_rows(player, live)
    local quests = send_live_quests(player)
    PrintInfo("[rw_native] login: sent " .. #rows .. " enchant and " .. #live ..
        " live spell rows and " .. quests .. " changed quests to " .. player:GetName())
end)

-- The tables this build actually registered.
function rw_native_tables()
    local names = {}
    for _, name in ipairs(KNOWN_TABLES) do
        if type(rw_native[name]) == "table" and type(rw_native[name].upsert) == "function" then
            names[#names + 1] = name
        end
    end
    return names
end

local function table_api(table_name)
    local sub = rw_native[table_name]
    if type(sub) ~= "table" or type(sub.upsert) ~= "function" then
        return nil, "unknown table: " .. tostring(table_name)
    end
    return sub
end

-- Apply one row and tell every client in world. Returns true, info | nil, reason.
function rw_native_apply(table_name, entry)
    local sub, reason = table_api(table_name)
    if not sub then
        return nil, reason
    end

    local applied, info = sub.upsert(entry)
    if not applied then
        return nil, info
    end

    if table_name == "quest_template" then
        announce_quests(info)
        return true, info
    end
    if table_name == "spell_dbc" then
        remember_live_spell(entry)
    end
    send_rows_to_all(rows_for(table_name, entry, entry))
    notify(table_name, entry)
    return true, info
end

-- Apply a contiguous range in one call and tell clients each entry. The DLL re-reads the table
-- once for the range. Returns true, info | nil, reason; on failure the entries before the failing
-- one stay loaded (the contract's partial-batch rule) but no notice is sent for them.
-- quest_template differs: ids without a row are skipped, and a refusal leaves every quest as it was.
function rw_native_apply_range(table_name, first, last)
    local sub, reason = table_api(table_name)
    if not sub then
        return nil, reason
    end
    if type(sub.upsert_range) ~= "function" then
        return nil, "table has no upsert_range: " .. tostring(table_name)
    end

    local applied, info = sub.upsert_range(first, last)
    if not applied then
        return nil, info
    end

    if table_name == "quest_template" then
        announce_quests(info)
        return true, info
    end
    if table_name == "spell_dbc" then
        for entry = first, last do
            remember_live_spell(entry)
        end
    end
    send_rows_to_all(rows_for(table_name, first, last))
    for entry = first, last do
        notify(table_name, entry)
    end
    return true, info
end

-- Reload every live row of a table from the DB in one pass (a server-wide change, such as the
-- doubled stack sizes), then make every client drop its saved copy: online clients now, the rest
-- at their next login (cache epochs above). Only item_template has refresh_all (DLL v6).
-- Returns true, info | nil, reason. Same timing rule as rw_native_apply.
function rw_native_refresh_all(table_name)
    local sub, reason = table_api(table_name)
    if not sub then
        return nil, reason
    end
    if type(sub.refresh_all) ~= "function" then
        return nil, "table has no refresh_all: " .. tostring(table_name)
    end

    local applied, info = sub.refresh_all()
    if not applied then
        return nil, info
    end

    local epoch = os.time()
    WorldDBQuery(string.format(
        "REPLACE INTO rw_native_cache_epoch (table_name, epoch) VALUES ('%s', %d)", table_name, epoch))
    notify(table_name, "all " .. epoch)
    return true, info
end

-- Change the required level of loaded RustWrath enchants (100600-100999) live, rw_native 7 and
-- later. `levels` maps enchant id -> new level. The core applies or removes an enchant only when
-- the wearer meets its level, so an equipped enchant whose gate flips for its wearer is cleared
-- before the change and set again after it: stats given are taken back, and stats never given
-- are not taken. ALE reaches enchant slots 0-6 (permanent, temporary, sockets, bonus,
-- prismatic), the ones RustWrath's scripts write. The world DB row follows each change, and every
-- client gets the new rows (their tooltips print an unmet level red).
-- Returns the number changed | nil, reason. Same timing rule as rw_native_apply.
function rw_native_set_enchant_levels(levels)
    local sub = rw_native.spellitemenchantment_dbc
    if type(sub) ~= "table" or type(sub.set_required_level) ~= "function" then
        return nil, "this rw_native build cannot change an enchant's level (version 7 can)"
    end
    local old, ids = {}, {}
    for id, level in pairs(levels) do
        local query = WorldDBQuery("SELECT MinLevel FROM spellitemenchantment_dbc WHERE ID = " .. id)
        if query and query:GetUInt32(0) ~= level then
            old[id] = query:GetUInt32(0)
            ids[#ids + 1] = id
        end
    end
    if #ids == 0 then
        return 0
    end
    table.sort(ids)

    local redo = {}
    for _, player in ipairs(GetPlayersInWorld()) do
        local level = player:GetLevel()
        for slot = 0, 18 do
            local item = player:GetItemByPos(255, slot)
            if item then
                for enchant_slot = 0, 6 do
                    local id = item:GetEnchantmentId(enchant_slot)
                    if old[id] and (old[id] > level) ~= (levels[id] > level) then
                        item:ClearEnchantment(enchant_slot)
                        redo[#redo + 1] = { item = item, id = id, slot = enchant_slot }
                    end
                end
            end
        end
    end

    local changed, failed = 0, nil
    for _, id in ipairs(ids) do
        local ok, info = sub.set_required_level(id, levels[id])
        if ok then
            WorldDBQuery(string.format("UPDATE spellitemenchantment_dbc SET MinLevel = %d WHERE ID = %d", levels[id], id))
            changed = changed + 1
        else
            failed = failed or (id .. ": " .. tostring(info))
        end
    end
    for _, r in ipairs(redo) do
        r.item:SetEnchantment(r.id, r.slot)
    end
    send_rows_to_all(rows_for("spellitemenchantment_dbc", ids[1], ids[#ids]))
    if failed then
        return nil, string.format("%d changed, then %s", changed, failed)
    end
    return changed
end

PrintInfo("[rw_native] bridge loaded; tables: " .. table.concat(rw_native_tables(), ", "))
