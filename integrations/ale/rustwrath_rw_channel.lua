--[[
RustWrath channel handshake (S02-01). ALE (Eluna) Lua 5.2.

The RustWrath client opens the channel with an addon whisper to itself, prefix RWCHAN:
`RWCHAN TAB HELLO TAB <client feature bits>`. A server built with the channel (S01 batch) has
`Player:OpenRWChannel`, which marks the session and sends the server's SMSG_RW_MESSAGE HELLO; from
then on the client sends its RustWrath addon lines as CMSG_RW_MESSAGE. On a server without the
channel this script only swallows the line, and the client keeps whispering.

The client never sends CMSG_RW_MESSAGE first: a server without the opcode closes the socket on
any opcode past its table (WorldSocket.h IsValidOpcode).
]]

local PREFIX = "RWCHAN"
local ADDON_EVENT_ON_MESSAGE = 30

local function on_addon(_, sender, _, prefix, msg)
    if prefix ~= PREFIX or not sender then
        return
    end
    local word, features = tostring(msg):match("^(%u+)\t?(%d*)")
    if word == "HELLO" and sender.OpenRWChannel then
        sender:OpenRWChannel(tonumber(features) or 0)
    end
    return false -- the handshake is ours; no addon sees it
end

RegisterServerEvent(ADDON_EVENT_ON_MESSAGE, on_addon)
