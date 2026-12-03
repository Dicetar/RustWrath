--[[
RustWrath live-template bridge for ALE (H01). One small Lua file between the server's rw_native
DLL and the scripts/WM: it loads the module, applies one row or a range, and sends the client
notice the contract fixes (RWNATIVE <table> <entry>).

Install: copy this file into the server's run/lua_scripts. Build the module per
integrations/native/rw_native/README.md, put rw_native.dll and rw_native_<n>.dll in
run/lua_cmodules, set ALE.RequireCPaths to "<...>/lua_cmodules/?.dll", then .reload config and
.reload ALE. Without the module this file only prints a line and does nothing.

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
}

local loaded, module = pcall(require, "rw_native")
if not loaded or type(module) ~= "table" then
    print("[rw_native] module not loaded (" .. tostring(module) ..
        "); set ALE.RequireCPaths to lua_cmodules/?.dll and .reload ALE")
    return
end

rw_native = module

local function notify(table_name, entry)
    for _, player in ipairs(GetPlayersInWorld()) do
        player:SendAddonMessage(PREFIX, table_name .. " " .. entry, CHAT_MSG_WHISPER, player)
    end
end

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

    notify(table_name, entry)
    return true, info
end

-- Apply a contiguous range in one call and tell clients each entry. The DLL re-reads the table
-- once for the range. Returns true, info | nil, reason; on failure the entries before the failing
-- one stay loaded (the contract's partial-batch rule) but no notice is sent for them.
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

    for entry = first, last do
        notify(table_name, entry)
    end
    return true, info
end

print("[rw_native] bridge loaded; tables: " .. table.concat(rw_native_tables(), ", "))
