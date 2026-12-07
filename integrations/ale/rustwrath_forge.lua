--[[
RustWrath: the Anvil, a turn-based forging minigame for Blacksmithing (owner request 2026-12-07).
ALE (Eluna) Lua 5.2, live: no core rebuild, no restart. Design and the in-game check:
`.scratch/project-b/handoffs/2026-12-07-craft-minigame.md`.

One recipe to start with: the Riveted Copper Girdle. The player starts a piece at an anvil (the
ingredients are used up once, from the bags and the Junk Bag), then works it turn by turn:

- Shape    (progress)  reach the recipe's target to finish the piece.
- Finish   (quality)   decides the tier: Plain, Fine or Masterwork, each a different item.
- Integrity (durability) every hammer action wears it; at 0 before Shape is reached the piece
           cracks and the attempt fails.
- Grit     (the points pool) what the careful actions cost.
- Heat     3 (white-hot) to 0 (cold). Hammering cools the metal by one; white-hot metal gives a
           quarter more, cold metal half. Stoking puts it back to white-hot.

The server owns the session: it computes every action's preview (costs, gains, chance, whether the
action would finish or crack the piece) and sends it before the player commits. The window only
draws what it is sent.

Install: copy this file into the server's `run\lua_scripts` folder (ALE reloads it). It creates
the characters-DB table `rw_forge_session` itself. The Junk Bag (`rustwrath_junk_bag.lua`) is
optional: without it, ingredients count from the bags alone.

Window protocol: addon whispers to oneself, prefix RWFORGE, TAB-separated.
Client to server:
  HELLO | OPEN                     -> RECIPE..., then STATE + OPT... + OPT_END (open piece) or IDLE
  START <recipe>                   -> RESULT, then STATE + OPT... + OPT_END
  ACT <session> <turn> <action>    -> LOG, STATE + OPT... + OPT_END, and DONE when it ends it
  QUIT <session>                   -> DONE (failed)
Server to client:
  SHOW
  RECIPE <id> <name> <skill> <entry:n:have,...> <tier:from:entry,...> <can start 0/1> <reason>
  IDLE
  STATE <session> <turn> <recipe name> <shape> <target> <finish> <finish max> <integrity>
        <integrity max> <grit> <grit max> <heat> <heat max> <scrap used> <scrap max> <scrap held>
        <tier now> <next tier at or 0>
  OPT <action> <name> <usable 0/1> <reason> <grit> <integrity after> <heat after> <shape +>
      <finish +> <chance> <shape + on a miss> <finish + on a miss> <end on a hit> <end on a miss>
      <text>                       (end: "", "done" or "fail")
  OPT_END
  LOG <text>
  DONE <session> <ok 0/1> <tier or ""> <text>
  RESULT <ok 0/1> <text>

Settles once: a session is settled by `settle` only, which marks it settled in memory (kept for
the server's life, across logouts) and writes the end to the DB before any item is given. A
repeated or stale ACT carries a turn number that no longer matches and only gets the state again;
an ACT or QUIT for a settled session gets its DONE line again and changes nothing. Ingredients are
used up in the same call that creates the session, which is refused while one is open.
]]

local PREFIX = "RWFORGE"
local TAG = "|cffe08a3c[Anvil]|r "

local EV = {
    ADDON_ON_MESSAGE = 30, PLAYER_ON_LOGIN = 3, PLAYER_ON_LOGOUT = 4, PLAYER_ON_COMMAND = 42,
    CHAT_MSG_WHISPER = 7, GAMEOBJECT_TYPE_SPELL_FOCUS = 8, MAIL_STATIONERY_DEFAULT = 41,
}

-- Tunables ---------------------------------------------------------------------------------------

local K = {
    SKILL = 164, -- Blacksmithing
    FOCUS_ANVIL = 1, -- SpellFocusObject.dbc
    STATION_RANGE = 6,
    HEAT_MAX = 3,
    -- Gains are multiplied by the heat the blow lands on, then rounded down.
    HEAT_FACTOR = { [0] = 0.5, [1] = 1, [2] = 1, [3] = 1.25 },
    HEAT_NAME = { [0] = "cold", [1] = "dull red", [2] = "hot", [3] = "white-hot" },
    -- Grey scrap metal that "Fold in Scrap" takes (it sits in the Junk Bag, as every grey item does).
    SCRAP = { 813, 5370, 6457, 5379, 16747 }, -- Broken Cog, Bent Spoon, Rusted Engineering Parts,
    -- Broken Boot Knife, Broken Lock
    SCRAP_PER_PIECE = 2,
}

-- The recipes. `needs`: { entry, count }. `tiers`: from the lowest; `from` is the Finish needed,
-- `give` the items the tier makes.
local RECIPES = {
    girdle = {
        id = "girdle", name = "Riveted Copper Girdle", skill = 30,
        needs = { { 2840, 4 }, { 2835, 1 }, { 2589, 1 } }, -- Copper Bar, Rough Stone, Linen Cloth
        shape = 60, finish_max = 100, integrity = 60, grit = 100,
        tiers = {
            { name = "Plain", from = 0, give = { { 2851, 1 } } }, -- Copper Chain Belt
            { name = "Fine", from = 35, give = { { 2857, 1 } } }, -- Runed Copper Belt
            -- A masterwork wastes less metal: two Copper Bars come back.
            { name = "Masterwork", from = 70, give = { { 2857, 1 }, { 2840, 2 } } },
        },
    },
}
local RECIPE_ORDER = { "girdle" }

-- The actions. grit: cost. wear: Integrity lost. mend: Integrity gained. heat: change, heat_to:
-- set. shape/finish: gains before heat; chance: % to land, else the miss_ gains. scrap: items used.
local ACTIONS = {
    { id = "blow", name = "Drive Blow", grit = 0, wear = 10, heat = -1, shape = 12,
        text = "A plain, sure blow that moves the metal." },
    { id = "sledge", name = "Sledge Strike", grit = 10, wear = 20, heat = -1, shape = 24, chance = 80,
        text = "Twice the shaping, twice the wear. It can glance off." },
    { id = "taps", name = "Light Taps", grit = 10, wear = 10, heat = -1, finish = 10,
        text = "Small, careful taps that even out the surface." },
    { id = "planish", name = "Planish", grit = 22, wear = 10, heat = -1, finish = 20, chance = 75,
        miss_finish = 5, text = "A polished face for a fine finish. A miss still smooths a little." },
    { id = "draw", name = "Draw Out", grit = 16, wear = 10, heat = -1, shape = 7, finish = 7,
        text = "Lengthens and refines at once." },
    { id = "quench", name = "Quench and Mend", grit = 25, wear = 0, mend = 20, heat_to = 0,
        text = "Cools the piece in the trough and closes small cracks. The metal goes cold." },
    { id = "stoke", name = "Stoke the Forge", grit = 6, wear = 0, heat_to = 3,
        text = "Back in the coals: the metal is white-hot again." },
    { id = "scrap", name = "Fold in Scrap", grit = 0, wear = 0, mend = 10, heat = -1, scrap = 1,
        text = "Hammers a piece of grey scrap metal into a weak spot." },
}
local ACTION = {}
for _, a in ipairs(ACTIONS) do
    ACTION[a.id] = a
end

local function log(text)
    PrintInfo("[rustwrath_forge] " .. text)
end

-- The core: a piece's state and what an action does to it. No server calls here. ------------------

local function tier_of(recipe, finish)
    local index = 1
    for i, t in ipairs(recipe.tiers) do
        if finish >= t.from then
            index = i
        end
    end
    return index, recipe.tiers[index]
end

local function new_state(recipe)
    return { recipe = recipe.id, turn = 1, shape = 0, finish = 0, integrity = recipe.integrity,
        grit = recipe.grit, heat = K.HEAT_MAX, scrap_used = 0, status = "open" }
end

local function ending(recipe, shape, integrity)
    if shape >= recipe.shape then
        return "done"
    elseif integrity <= 0 then
        return "fail"
    end
    return ""
end

-- What `a` would do to `s` now. `scrap_held` is the scrap the player has (bags and Junk Bag).
local function option(s, a, scrap_held)
    local recipe = RECIPES[s.recipe]
    local o = { id = a.id, name = a.name, grit = a.grit, chance = a.chance or 100, text = a.text, reason = "" }
    local factor = K.HEAT_FACTOR[s.heat] or 1
    local room = recipe.finish_max - s.finish
    o.shape = math.floor((a.shape or 0) * factor)
    o.finish = math.min(room, math.floor((a.finish or 0) * factor))
    o.miss_shape = math.floor((a.miss_shape or 0) * factor)
    o.miss_finish = math.min(room, math.floor((a.miss_finish or 0) * factor))
    if o.chance >= 100 then
        o.miss_shape, o.miss_finish = o.shape, o.finish
    end
    o.integrity = math.min(recipe.integrity, s.integrity - (a.wear or 0) + (a.mend or 0))
    o.heat = a.heat_to or math.max(0, s.heat + (a.heat or 0))
    o.end_hit = ending(recipe, s.shape + o.shape, o.integrity)
    o.end_miss = ending(recipe, s.shape + o.miss_shape, o.integrity)
    if s.status ~= "open" then
        o.reason = "The piece is finished."
    elseif s.grit < a.grit then
        o.reason = "Not enough Grit."
    elseif a.scrap and s.scrap_used >= K.SCRAP_PER_PIECE then
        o.reason = "No more scrap fits this piece."
    elseif a.scrap and (scrap_held or 0) < a.scrap then
        o.reason = "You have no scrap metal."
    elseif (a.mend or 0) > 0 and s.integrity >= recipe.integrity then
        o.reason = "Integrity is already full."
    elseif a.heat_to and (a.mend or 0) == 0 and a.heat_to == s.heat then
        o.reason = "The metal is already white-hot."
    end
    o.usable = o.reason == ""
    return o
end

local function options(s, scrap_held)
    local list = {}
    for _, a in ipairs(ACTIONS) do
        list[#list + 1] = option(s, a, scrap_held)
    end
    return list
end

-- Applies `a` to `s`. `roll` is 1-100; the action lands when roll <= its chance. Returns the line
-- that says what happened, or nil and why it can't be done. The caller settles a piece that ends.
local function apply(s, action_id, roll, scrap_held)
    local a = ACTION[action_id]
    if not a then
        return nil, "Unknown action."
    end
    local o = option(s, a, scrap_held)
    if not o.usable then
        return nil, o.reason
    end
    local hit = roll <= o.chance
    local shape = hit and o.shape or o.miss_shape
    local finish = hit and o.finish or o.miss_finish
    s.grit = s.grit - a.grit
    s.shape = s.shape + shape
    s.finish = s.finish + finish
    s.integrity = math.max(0, o.integrity)
    s.heat = o.heat
    s.scrap_used = s.scrap_used + (a.scrap or 0)
    s.turn = s.turn + 1
    local parts = {}
    if shape > 0 then
        parts[#parts + 1] = "Shape +" .. shape
    end
    if finish > 0 then
        parts[#parts + 1] = "Finish +" .. finish
    end
    local line = a.name .. (o.chance < 100 and (hit and " lands" or " glances off") or "")
        .. (#parts > 0 and (": " .. table.concat(parts, ", ")) or "") .. "."
    local recipe = RECIPES[s.recipe]
    local e = ending(recipe, s.shape, s.integrity)
    if e == "done" then
        s.status = "done"
        local _, tier = tier_of(recipe, s.finish)
        s.tier = tier.name
    elseif e == "fail" then
        s.status = "failed"
    end
    return line
end

local function encode(s)
    return string.format("%d,%d,%d,%d,%d,%d", s.shape, s.finish, s.integrity, s.grit, s.heat, s.scrap_used)
end

local function decode(recipe_id, turn, text)
    local recipe = RECIPES[recipe_id]
    if not recipe then
        return nil
    end
    local v = {}
    for n in tostring(text):gmatch("(-?%d+)") do
        v[#v + 1] = tonumber(n)
    end
    if #v ~= 6 then
        return nil
    end
    return { recipe = recipe_id, turn = turn, shape = v[1], finish = v[2], integrity = v[3], grit = v[4],
        heat = v[5], scrap_used = v[6], status = "open" }
end

-- The server side --------------------------------------------------------------------------------

CharDBQuery("CREATE TABLE IF NOT EXISTS `rw_forge_session` ("
    .. "`id` VARCHAR(40) NOT NULL PRIMARY KEY, `guid` INT UNSIGNED NOT NULL, `recipe` VARCHAR(16) NOT NULL,"
    .. " `status` VARCHAR(8) NOT NULL, `turn` SMALLINT UNSIGNED NOT NULL, `state` VARCHAR(64) NOT NULL,"
    .. " `tier` VARCHAR(16) NOT NULL DEFAULT '', `updated` INT UNSIGNED NOT NULL, KEY `guid_status` (`guid`, `status`)"
    .. ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='RustWrath Anvil: forging pieces, one open per character'")

local SESSION = {} -- guid -> the open piece (state + sid), loaded from the DB at login
local SETTLED = {} -- sid -> { ok, tier, text }: every piece settled since the script loaded
local SERIAL = 0

local function sql_text(text)
    return (tostring(text):gsub("[^%w%-_,: ]", ""))
end

local function save(s, guid)
    CharDBQuery(string.format(
        "REPLACE INTO `rw_forge_session` (`id`, `guid`, `recipe`, `status`, `turn`, `state`, `tier`, `updated`)"
        .. " VALUES ('%s', %d, '%s', '%s', %d, '%s', '%s', %d)",
        sql_text(s.sid), guid, sql_text(s.recipe), sql_text(s.status), s.turn, encode(s), sql_text(s.tier or ""),
        os.time()))
end

local function load_open(guid)
    local q = CharDBQuery("SELECT `id`, `recipe`, `turn`, `state` FROM `rw_forge_session` WHERE `guid` = "
        .. guid .. " AND `status` = 'open' ORDER BY `updated` DESC LIMIT 1")
    if not q then
        return nil
    end
    local sid = q:GetString(0)
    if SETTLED[sid] then
        return nil
    end
    local s = decode(q:GetString(1), q:GetUInt32(2), q:GetString(3))
    if s then
        s.sid = sid
    end
    return s
end

local function panel(player, line)
    player:SendAddonMessage(PREFIX, line, EV.CHAT_MSG_WHISPER, player)
end

local function say(player, text)
    player:SendBroadcastMessage(TAG .. text)
end

local function plain(text, limit)
    return (tostring(text):gsub("|", "/"):gsub("[\t\r\n]", " ")):sub(1, limit or 200)
end

local function result(player, ok, text)
    panel(player, "RESULT\t" .. (ok and 1 or 0) .. "\t" .. plain(text))
end

local function item_name(entry)
    local t = GetItemTemplate(entry)
    return t and t:GetName() or ("item " .. entry)
end

-- Ingredients count from the bags and the Junk Bag and are used up from the Junk Bag first, the
-- same rule as alchemy's `have`/`use_up` (rustwrath_alchemy.lua). Without the Junk Bag, the bags.
local function have(player, entry)
    local n = player:GetItemCount(entry)
    local J = RustWrathJunkBag
    if type(J) == "table" and type(J.count) == "function" then
        n = n + J.count(player, entry)
    end
    return n
end

local function use_up(player, entry, n)
    local J = RustWrathJunkBag
    if type(J) == "table" and type(J.take) == "function" then
        n = n - J.take(player, entry, n)
    end
    if n > 0 then
        player:RemoveItem(entry, n)
    end
end

local function scrap_held(player)
    local n = 0
    for _, entry in ipairs(K.SCRAP) do
        n = n + have(player, entry)
    end
    return n
end

local function use_scrap(player, n)
    for _, entry in ipairs(K.SCRAP) do
        if n <= 0 then
            return
        end
        local got = math.min(n, have(player, entry))
        if got > 0 then
            use_up(player, entry, got)
            n = n - got
        end
    end
end

-- Gives `count` of an item; what doesn't fit comes by mail.
local function give(player, entry, count)
    local before = player:GetItemCount(entry, true)
    player:AddItem(entry, count)
    local got = player:GetItemCount(entry, true) - before
    if got < count then
        SendMail("The Anvil", "Your bags were full, so the rest came by mail.", player:GetGUIDLow(), 0,
            EV.MAIL_STATIONERY_DEFAULT, 0, 0, 0, entry, count - got)
    end
end

local function gm(player)
    return player.IsGM ~= nil and player:IsGM() == true
end

local ANVIL = {}
do
    local q = WorldDBQuery(string.format("SELECT `entry` FROM `gameobject_template` WHERE `type` = %d AND `Data0` = %d",
        EV.GAMEOBJECT_TYPE_SPELL_FOCUS, K.FOCUS_ANVIL))
    local n = 0
    if q then
        repeat
            ANVIL[q:GetUInt32(0)] = true
            n = n + 1
        until not q:NextRow()
    end
    log(n .. " anvil objects")
end

local function at_anvil(player)
    if gm(player) then
        return true
    end
    for _, go in ipairs(player:GetGameObjectsInRange(K.STATION_RANGE) or {}) do
        if ANVIL[go:GetEntry()] then
            return true
        end
    end
    return false
end

local function skill_of(player)
    return player:HasSkill(K.SKILL) and player:GetSkillValue(K.SKILL) or 0
end

-- Why `player` can't start `recipe` now, or nil.
local function start_problem(player, recipe)
    if not gm(player) and skill_of(player) < recipe.skill then
        return "Needs Blacksmithing " .. recipe.skill .. "."
    end
    for _, need in ipairs(recipe.needs) do
        if have(player, need[1]) < need[2] then
            return "You need " .. need[2] .. " " .. item_name(need[1]) .. "."
        end
    end
    if not at_anvil(player) then
        return "Stand at an anvil."
    end
    return nil
end

local function send_recipes(player)
    for _, id in ipairs(RECIPE_ORDER) do
        local r = RECIPES[id]
        local needs, tiers = {}, {}
        for _, need in ipairs(r.needs) do
            needs[#needs + 1] = need[1] .. ":" .. need[2] .. ":" .. have(player, need[1])
        end
        for _, t in ipairs(r.tiers) do
            tiers[#tiers + 1] = t.name .. ":" .. t.from .. ":" .. t.give[1][1]
        end
        local problem = start_problem(player, r)
        panel(player, table.concat({ "RECIPE", r.id, r.name, r.skill, table.concat(needs, ","),
            table.concat(tiers, ","), problem and 0 or 1, plain(problem or "") }, "\t"))
    end
end

local function send_state(player, s)
    local r = RECIPES[s.recipe]
    local index, tier = tier_of(r, s.finish)
    local next_tier = r.tiers[index + 1]
    local held = scrap_held(player)
    panel(player, table.concat({ "STATE", s.sid, s.turn, r.name, s.shape, r.shape, s.finish, r.finish_max,
        s.integrity, r.integrity, s.grit, r.grit, s.heat, K.HEAT_MAX, s.scrap_used, K.SCRAP_PER_PIECE, held,
        tier.name, next_tier and next_tier.from or 0 }, "\t"))
    for _, o in ipairs(options(s, held)) do
        panel(player, table.concat({ "OPT", o.id, o.name, o.usable and 1 or 0, plain(o.reason), o.grit, o.integrity,
            o.heat, o.shape, o.finish, o.chance, o.miss_shape, o.miss_finish, o.end_hit, o.end_miss,
            plain(o.text) }, "\t"))
    end
    panel(player, "OPT_END")
end

local function done_line(player, sid, d)
    panel(player, table.concat({ "DONE", sid, d.ok and 1 or 0, d.tier or "", plain(d.text) }, "\t"))
end

-- Ends a piece: once per session id, whatever calls it and however often.
local function settle(player, s)
    if s.settled or SETTLED[s.sid] then
        return false
    end
    s.settled = true
    local guid = player:GetGUIDLow()
    local r = RECIPES[s.recipe]
    local d
    if s.status == "done" then
        local _, tier = tier_of(r, s.finish)
        s.tier = tier.name
        local names = {}
        for _, g in ipairs(tier.give) do
            names[#names + 1] = (g[2] > 1 and (g[2] .. " ") or "") .. item_name(g[1])
        end
        d = { ok = true, tier = tier.name, text = tier.name .. " work: " .. table.concat(names, " and ") .. "." }
        SETTLED[s.sid] = d
        save(s, guid) -- the end is written before anything is given
        if SESSION[guid] == s then
            SESSION[guid] = nil
        end
        for _, g in ipairs(tier.give) do
            give(player, g[1], g[2])
        end
        if player:HasSkill(K.SKILL) and player:GetSkillValue(K.SKILL) < player:GetMaxSkillValue(K.SKILL) then
            player:AdvanceSkill(K.SKILL, 1)
        end
        player:SaveToDB()
    else
        s.status = "failed"
        d = { ok = false, text = s.integrity <= 0 and "The piece cracked. The metal is lost."
            or "You walked away from the piece. The metal is lost." }
        SETTLED[s.sid] = d
        save(s, guid)
        if SESSION[guid] == s then
            SESSION[guid] = nil
        end
    end
    say(player, r.name .. ": " .. d.text)
    done_line(player, s.sid, d)
    return true
end

local function start(player, recipe_id)
    local guid = player:GetGUIDLow()
    local open = SESSION[guid]
    if open then
        result(player, false, "Finish the piece on the anvil first.")
        send_state(player, open)
        return
    end
    local r = RECIPES[recipe_id]
    if not r then
        result(player, false, "Unknown recipe.")
        return
    end
    local problem = start_problem(player, r)
    if problem then
        result(player, false, problem)
        return
    end
    for _, need in ipairs(r.needs) do
        use_up(player, need[1], need[2])
    end
    SERIAL = SERIAL + 1
    local s = new_state(r)
    s.sid = string.format("%d-%d-%d-%d", guid, os.time(), SERIAL, math.random(1000, 9999))
    SESSION[guid] = s
    save(s, guid)
    player:SaveToDB()
    result(player, true, "The metal is on the anvil, " .. K.HEAT_NAME[s.heat] .. ".")
    send_state(player, s)
end

local function act(player, sid, turn, action_id)
    local guid = player:GetGUIDLow()
    local s = SESSION[guid]
    if not s or s.sid ~= sid then
        local d = SETTLED[sid]
        if d then
            done_line(player, sid, d) -- a repeat after the end: the same result, nothing more
        else
            result(player, false, "There is no piece on the anvil.")
            if s then
                send_state(player, s)
            end
        end
        return
    end
    if turn ~= s.turn then
        send_state(player, s) -- a repeated or out-of-date message: the current state, nothing done
        return
    end
    if not at_anvil(player) then
        result(player, false, "Stand at an anvil to work the piece.")
        return
    end
    local held = scrap_held(player)
    local roll = RustWrathForge.roll()
    local line, why = apply(s, action_id, roll, held)
    if not line then
        result(player, false, why)
        send_state(player, s)
        return
    end
    local a = ACTION[action_id]
    if a.scrap then
        use_scrap(player, a.scrap)
    end
    panel(player, "LOG\t" .. plain(line))
    if s.status == "open" then
        save(s, guid)
    end
    send_state(player, s)
    if s.status ~= "open" then
        settle(player, s)
    end
end

local function quit(player, sid)
    local s = SESSION[player:GetGUIDLow()]
    if s and s.sid == sid then
        s.status = "failed"
        settle(player, s)
    elseif SETTLED[sid] then
        done_line(player, sid, SETTLED[sid])
    end
end

local function hello(player)
    send_recipes(player)
    local s = SESSION[player:GetGUIDLow()]
    if s then
        send_state(player, s)
    else
        panel(player, "IDLE")
    end
end

-- The world-update slot for anything that changes items (rw_native contract).
local function later(player, fn)
    local guid = player:GetGUID()
    CreateLuaEvent(function()
        local p = GetPlayerByGUID(guid)
        if p then
            fn(p)
        end
    end, 1, 1)
end

local function split(text)
    local fields = {}
    for field in (text .. "\t"):gmatch("([^\t]*)\t") do
        fields[#fields + 1] = field
    end
    return fields
end

local function on_addon(_, sender, msg_type, prefix, msg, target)
    if prefix ~= PREFIX then
        return
    end
    if msg_type ~= EV.CHAT_MSG_WHISPER or not target or not sender
        or target:GetGUIDLow() ~= sender:GetGUIDLow() then
        return false
    end
    local f = split(msg or "")
    local verb = f[1]
    if verb == "HELLO" or verb == "OPEN" then
        hello(sender)
    elseif verb == "START" then
        local id = f[2]
        later(sender, function(p) start(p, id) end)
    elseif verb == "ACT" then
        local sid, turn, id = f[2] or "", math.floor(tonumber(f[3]) or -1), f[4]
        later(sender, function(p) act(p, sid, turn, id) end)
    elseif verb == "QUIT" then
        local sid = f[2] or ""
        later(sender, function(p) quit(p, sid) end)
    end
    return false
end

local function on_command(_, player, command)
    if not player or tostring(command):lower() ~= "forge" then
        return
    end
    panel(player, "SHOW")
    hello(player)
    return false
end

local function on_login(_, player)
    local guid = player:GetGUIDLow()
    SESSION[guid] = load_open(guid)
end

local function on_logout(_, player)
    SESSION[player:GetGUIDLow()] = nil
end

RegisterServerEvent(EV.ADDON_ON_MESSAGE, on_addon)
RegisterPlayerEvent(EV.PLAYER_ON_COMMAND, on_command)
RegisterPlayerEvent(EV.PLAYER_ON_LOGIN, on_login)
RegisterPlayerEvent(EV.PLAYER_ON_LOGOUT, on_logout)

-- A `.reload ALE` forgets the open pieces in memory: read them back for whoever is online.
for _, p in ipairs(GetPlayersInWorld() or {}) do
    SESSION[p:GetGUIDLow()] = load_open(p:GetGUIDLow())
end

-- For tuning from the console, and for the tests (`integrations/ale/audit/forge_test.py`).
RustWrathForge = {
    recipes = RECIPES, actions = ACTIONS, tunables = K,
    new_state = new_state, option = option, options = options, apply = apply, tier_of = tier_of,
    roll = function() return math.random(1, 100) end,
    sessions = SESSION, settled = SETTLED, settle = settle,
}

log("loaded")
