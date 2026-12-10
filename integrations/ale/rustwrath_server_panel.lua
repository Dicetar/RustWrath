--[[
RustWrath server-driven panels (S02-07). ALE (Eluna) Lua 5.2, live: no client release for a new
simple window.

One generic window in the client (`crates/benilla-app/assets/ui/ServerPanel.xml`) draws whatever
this file sends, so a new vendor list, quest board or crafting menu is a Lua definition here, not
a new XML. Records travel as addon lines under the prefix RWPANEL: over the RustWrath channel
when the server has it (`Player:SendRW`, S02-01), as an addon whisper to the player otherwise.

Record schema (TAB-separated fields, one record per line; every value is text with TAB, CR and LF
replaced by spaces, so a field never splits):
  server -> client
  OPEN   <panel_id> <title>
  ROW    <panel_id> <row_id> <kind> [fields]   one row; between OPEN and END it is the listing
  UPDATE <panel_id> <row_id> <kind> [fields]   replace one row after END
  END    <panel_id>                           the listing is complete: rows not sent are dropped
  CLOSE  <panel_id>
  client -> server
  CLICK  <panel_id> <row_id> <button_id>       row_id 0 is the window itself (button "close")
  HELLO                                       at world entry: resend the panels still open

Row kinds and their fields (the display text is last, so a cut line keeps its ids):
  text    <text>
  icon    <texture> <text>
  item    <entry> <button_id|empty> <text>     an item link row; clickable when it has a button id
  button  <button_id> <texture|empty> <text>

Size and chunking: one record is one message. A row's text is capped at MAX_TEXT bytes here, so a
record stays far under the channel's 8 KiB text limit (`RWChannel::MaxMessageSize`, S02-01). A
long list is many ROW messages, reassembled by the client on (panel_id, row_id) until END; nothing
ever splits one record. On the whisper lane the whole line is cut to the stock 255-byte addon cap
(the record's ids come first, so only display text can be lost).

The panel definition:
  RustWrathPanel.Define(id, { title, rows, on_click, on_close })
    rows is a list of row tables, or a function(player) returning one (a vendor's stock changes);
    on_click(player, row_id, button_id) runs for a click; on_close(player) after the window closes.
  RustWrathPanel.Show(player, id)          send it to one player
  RustWrathPanel.Update(player, id, row)   send one changed row
  RustWrathPanel.Close(player, id)         close it on one player

Clicks are accepted only for a panel this file has open on that player, so a stale window cannot
act after a close or a relog (the open set is forgotten at login and logout).
]]

local PREFIX = "RWPANEL"
local EV = {
    ADDON_ON_MESSAGE = 30, PLAYER_ON_LOGIN = 3, PLAYER_ON_LOGOUT = 4, CHAT_MSG_WHISPER = 7,
    PLAYER_ON_COMMAND = 42,
}
local MAX_TEXT = 1024 -- bytes of one row's text; the channel carries 8192
local MAX_ID = 40 -- bytes of an id, icon path or button id
local MAX_ROWS = 500 -- rows one Show sends; a longer list is cut
local WHISPER_LIMIT = 255 -- the stock addon whisper cap, prefix included

local DEFS = {} -- panel id -> definition
local OPEN = {} -- player guid low -> { [panel id] = true }

local function log(text)
    PrintInfo("[rustwrath_server_panel] " .. text)
end

-- One field: no TAB/CR/LF (they split or end the record), at most `limit` bytes.
local function clean(value, limit)
    local text = tostring(value == nil and "" or value):gsub("[\t\r\n]", " ")
    if limit and #text > limit then
        text = text:sub(1, limit)
    end
    return text
end

-- Cuts at a UTF-8 boundary so a truncated line does not end in half a character.
local function cut_utf8(text, limit)
    if #text <= limit then
        return text
    end
    local cut = limit
    while cut > 0 do
        local byte = text:byte(cut + 1)
        if not byte or byte < 0x80 or byte >= 0xC0 then
            break
        end
        cut = cut - 1
    end
    return text:sub(1, cut)
end

-- S02-01: the RustWrath channel when mod-ale has SendRW, the addon whisper to oneself otherwise.
-- SendRW falls back to the whisper itself before the client's HELLO; this only picks the method.
local function send(player, line)
    if player.SendRW then
        return player:SendRW(PREFIX, line) ~= false
    end
    if player.SendAddonMessage then
        player:SendAddonMessage(PREFIX, cut_utf8(line, WHISPER_LIMIT - #PREFIX - 1),
            EV.CHAT_MSG_WHISPER, player)
        return true
    end
    return false
end

local function split(text)
    local fields = {}
    for field in (text .. "\t"):gmatch("([^\t]*)\t") do
        fields[#fields + 1] = field
    end
    return fields
end

local function key(player)
    return player:GetGUIDLow()
end

local function opened(player)
    local k = key(player)
    OPEN[k] = OPEN[k] or {}
    return OPEN[k]
end

local function row_record(verb, id, row)
    local kind = row.kind
    local f = { verb, id, tostring(math.floor(tonumber(row.id) or 0)), kind }
    if kind == "text" then
        f[#f + 1] = clean(row.text, MAX_TEXT)
    elseif kind == "icon" then
        f[#f + 1] = clean(row.icon or row.texture, MAX_ID)
        f[#f + 1] = clean(row.text, MAX_TEXT)
    elseif kind == "item" then
        f[#f + 1] = tostring(math.floor(tonumber(row.entry) or 0))
        f[#f + 1] = clean(row.button, MAX_ID)
        f[#f + 1] = clean(row.text, MAX_TEXT)
    elseif kind == "button" then
        f[#f + 1] = clean(row.button, MAX_ID)
        f[#f + 1] = clean(row.icon or row.texture, MAX_ID)
        f[#f + 1] = clean(row.text, MAX_TEXT)
    else
        return nil
    end
    return table.concat(f, "\t")
end

-- The rows a definition currently has: a list, or a function(player) returning one.
local function rows_of(def, player)
    local rows = def.rows
    if type(rows) == "function" then
        local ok, list = pcall(rows, player)
        if not ok then
            log("rows() failed for " .. tostring(def.id) .. ": " .. tostring(list))
            return {}
        end
        rows = list
    end
    return type(rows) == "table" and rows or {}
end

RustWrathPanel = {}

-- Defines (or redefines) a panel. Returns its id.
function RustWrathPanel.Define(id, def)
    id = clean(id, MAX_ID)
    if id == "" or type(def) ~= "table" then
        return nil
    end
    def.id = id
    DEFS[id] = def
    return id
end

-- Opens the panel on one player: OPEN, every row, END.
function RustWrathPanel.Show(player, id)
    local def = player and DEFS[id]
    if not def then
        return false
    end
    local sent = send(player, "OPEN\t" .. id .. "\t" .. clean(def.title or id, MAX_TEXT))
    local n = 0
    for _, row in ipairs(rows_of(def, player)) do
        if n >= MAX_ROWS then
            log("panel " .. id .. " has more than " .. MAX_ROWS .. " rows; the rest is cut")
            break
        end
        local line = type(row) == "table" and row_record("ROW", id, row)
        if line then
            sent = send(player, line) and sent
            n = n + 1
        end
    end
    sent = send(player, "END\t" .. id) and sent
    if sent then
        opened(player)[id] = true
    end
    return sent
end

-- Replaces one row of an open panel (after its END).
function RustWrathPanel.Update(player, id, row)
    if not player or not DEFS[id] or type(row) ~= "table" then
        return false
    end
    local line = row_record("UPDATE", id, row)
    return line ~= nil and send(player, line)
end

-- Closes the panel on one player and forgets it.
function RustWrathPanel.Close(player, id)
    if not player then
        return false
    end
    local open = OPEN[key(player)]
    if open then
        open[id] = nil
    end
    return send(player, "CLOSE\t" .. id)
end

-- Whether this file still has the panel open on the player.
function RustWrathPanel.IsOpen(player, id)
    local open = player and OPEN[key(player)]
    return (open and open[id]) == true
end

local function on_click(player, id, row_id, button)
    local def = DEFS[id]
    if not def then
        return
    end
    if button == "close" then
        OPEN[key(player)][id] = nil
        if def.on_close then
            local ok, err = pcall(def.on_close, player)
            if not ok then
                log("on_close " .. id .. " failed: " .. tostring(err))
            end
        end
        send(player, "CLOSE\t" .. id)
        return
    end
    if def.on_click then
        local ok, err = pcall(def.on_click, player, row_id, button)
        if not ok then
            log("on_click " .. id .. " failed: " .. tostring(err))
        end
    end
end

local function on_addon(_, sender, msg_type, prefix, msg, target)
    if prefix ~= PREFIX or not sender then
        return
    end
    if msg_type ~= EV.CHAT_MSG_WHISPER or not target
        or target:GetGUIDLow() ~= sender:GetGUIDLow() then
        return false
    end
    local f = split(msg or "")
    local verb, id = f[1], f[2]
    if verb == "HELLO" then
        for open_id in pairs(OPEN[key(sender)] or {}) do
            RustWrathPanel.Show(sender, open_id)
        end
        return false
    end
    if verb ~= "CLICK" or not id then
        return false
    end
    if not RustWrathPanel.IsOpen(sender, id) then
        return false
    end
    on_click(sender, id, math.floor(tonumber(f[3]) or 0), f[4] or "")
    return false
end

-- `.rwpanel`: a panel with every row kind, to check the window in game. The Click lines are
-- only this demo's; a real panel defines its own on_click.
local demo_count = 0
RustWrathPanel.Define("demo", {
    title = "Server-driven panel",
    rows = function()
        return {
            { id = 1, kind = "text", text = "A text row." },
            { id = 2, kind = "icon", icon = "Interface\\Icons\\INV_Misc_Bag", text = "An icon row." },
            { id = 3, kind = "item", entry = 2589, button = "buy", text = "Click me (item + button)." },
            { id = 4, kind = "button", button = "update", text = "Update row 1" },
            { id = 5, kind = "button", button = "close", text = "Done" },
        }
    end,
    on_click = function(player, row_id, button_id)
        demo_count = demo_count + 1
        player:SendBroadcastMessage(string.format("[rwpanel] row %d, button %s", row_id, button_id))
        if button_id == "update" then
            RustWrathPanel.Update(player, "demo",
                { id = 1, kind = "text", text = "Updated " .. demo_count .. " time(s)." })
        end
    end,
})

RegisterPlayerEvent(EV.PLAYER_ON_COMMAND, function(_, player, command)
    -- False swallows the command: only for its own, so every other command still runs.
    if player and tostring(command):lower():match("^%s*rwpanel") then
        RustWrathPanel.Show(player, "demo")
        return false
    end
end)

RegisterServerEvent(EV.ADDON_ON_MESSAGE, on_addon)
RegisterPlayerEvent(EV.PLAYER_ON_LOGIN, function(_, player)
    OPEN[key(player)] = nil
end)
RegisterPlayerEvent(EV.PLAYER_ON_LOGOUT, function(_, player)
    OPEN[key(player)] = nil
end)

log("loaded")
