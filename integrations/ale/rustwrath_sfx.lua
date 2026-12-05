--[[
RustWrath: server-described effects. ALE (Eluna) Lua, live: no core rebuild, no restart.

Custom looks for alchemy and enchant effects that no stock spell visual shows: an area's edge,
the units an effect can act on, a strand between two units, a spray. A script describes the look
and the RustWrath client draws it (crates/benilla-souls/src/sfx.rs), so a new look is a change
here alone.

Wire: addon whispers to oneself, prefix RWSFX, TAB-separated. Positions are world x y z, units
their GUIDs, colours RRGGBB, times in seconds.
  RING   <id> <unit|0> <x> <y> <z> <radius> <colour> <seconds> <posts>
  MARK   <id> <unit> <colour> <seconds>
  STRAND <id> <from unit> <to unit|0> <colour> <seconds> <count>
  BURST  <id> <unit|0> <x> <y> <z> <colour> <seconds> <count>
  OFF    <id>
  CLEAR
A line with an id already shown replaces it, so a long effect may be sent again (to reach a
player who came near later) without doubling.

Who sees a look: every player within RANGE of the unit it is about (that unit too, when it is a
player), or the one player named by `only`. Playerbots are skipped: they draw nothing.

API (RUSTWRATH_SFX):
  ring(id, about, x, y, z, radius, colour, seconds, posts, only)   a ring at a world point
  ring_on(id, unit, radius, colour, seconds, posts, only)          a ring that follows a unit
  mark(id, unit, colour, seconds, only)                            a small turning ring under a unit
  strand(id, from, to, colour, seconds, count, only)               `to` nil: strands waving about `from`
  burst(id, unit, colour, seconds, count, only)                    streaks thrown out from a unit
  burst_at(id, about, x, y, z, colour, seconds, count, only)       the same from a world point
  off(id, about, only)
Every call is safe to make with a unit that has gone: it does nothing.
]]

RUSTWRATH_SFX = RUSTWRATH_SFX or {}
local S = RUSTWRATH_SFX

local PREFIX = "RWSFX"
local CHAT_MSG_WHISPER = 7
local RANGE = 80 -- yards: who is near enough to be shown a look

local function is_bot(player)
    local ok, bot = pcall(function()
        return player.IsBot ~= nil and player:IsBot()
    end)
    return ok and bot == true
end

-- The players a look about `about` is shown to.
local function viewers(about, only)
    if only then
        return { only }
    end
    local list = {}
    local ok, near = pcall(function()
        return about:GetPlayersInRange(RANGE)
    end)
    if ok and near then
        for _, player in ipairs(near) do
            list[#list + 1] = player
        end
    end
    local ok_self, self_player = pcall(function()
        return about:ToPlayer()
    end)
    if ok_self and self_player then
        list[#list + 1] = self_player
    end
    return list
end

local function send(about, only, line)
    if not about and not only then
        return 0
    end
    local sent = 0
    for _, player in ipairs(viewers(about, only)) do
        if not is_bot(player) then
            if pcall(player.SendAddonMessage, player, PREFIX, line, CHAT_MSG_WHISPER, player) then
                sent = sent + 1
            end
        end
    end
    return sent
end

-- A unit's GUID as the client reads it, or nil for a unit that has gone.
local function guid_of(unit)
    local ok, guid = pcall(function()
        return tostring(unit:GetGUID())
    end)
    return ok and guid or nil
end

local function num(value)
    return string.format("%.2f", tonumber(value) or 0)
end

-- Ids and colours travel inside a TAB-separated line.
local function word(text)
    return (tostring(text):gsub("[\t\r\n]", " "))
end

function S.ring(id, about, x, y, z, radius, colour, seconds, posts, only)
    return send(about, only, table.concat({ "RING", word(id), "0", num(x), num(y), num(z), num(radius),
        word(colour), num(seconds), tostring(math.floor(posts or 0)) }, "\t"))
end

function S.ring_on(id, unit, radius, colour, seconds, posts, only)
    local guid = guid_of(unit)
    if not guid then
        return 0
    end
    return send(unit, only, table.concat({ "RING", word(id), guid, "0", "0", "0", num(radius), word(colour),
        num(seconds), tostring(math.floor(posts or 0)) }, "\t"))
end

function S.mark(id, unit, colour, seconds, only)
    local guid = guid_of(unit)
    if not guid then
        return 0
    end
    return send(unit, only, table.concat({ "MARK", word(id), guid, word(colour), num(seconds) }, "\t"))
end

function S.strand(id, from, to, colour, seconds, count, only)
    local guid = guid_of(from)
    local other = to and guid_of(to) or "0"
    if not guid or not other then
        return 0
    end
    return send(from, only, table.concat({ "STRAND", word(id), guid, other, word(colour), num(seconds),
        tostring(math.floor(count or 3)) }, "\t"))
end

function S.burst(id, unit, colour, seconds, count, only)
    local guid = guid_of(unit)
    if not guid then
        return 0
    end
    return send(unit, only, table.concat({ "BURST", word(id), guid, "0", "0", "0", word(colour), num(seconds),
        tostring(math.floor(count or 12)) }, "\t"))
end

function S.burst_at(id, about, x, y, z, colour, seconds, count, only)
    return send(about, only, table.concat({ "BURST", word(id), "0", num(x), num(y), num(z), word(colour),
        num(seconds), tostring(math.floor(count or 12)) }, "\t"))
end

function S.off(id, about, only)
    return send(about, only, "OFF\t" .. word(id))
end

PrintInfo("[rustwrath_sfx] loaded: ring, mark, strand, burst")
