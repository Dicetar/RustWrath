--[[
RustWrath fishing: the Bite (ticket F01, design docs/architecture/fishing-and-cooking.md).
ALE (Eluna) Lua 5.2, live: no core rebuild, no restart, no client build.

Stock fishing stays: cast, bobber, splash, click. The Bite adds a short read-and-press moment at
the splash that decides how well the fish is hooked:

- When the bobber turns ready the server rolls the bite and sends it to its owner. Core:
  GameObject::Update (GameObject.cpp:499-524) sees m_respawnTime - FISHING_BOBBER_READY_TIME
  (5 s, GameObject.h:117) passed, sets GO_STATE_ACTIVE, replaces the flags, sends the values
  update and the splash anim, then m_lootState = GO_READY. The Lua side finds the bobber around
  the player (entry 35591, loot state GO_READY = 1) with a short timer that only runs for a
  player who just cast Fishing (7620): the ~1500 playerbots are never polled.
- The client (crates/benilla-app/assets/ui/Fishing.xml) shows the Bite panel with two keys,
  Hook (right for a Nibble and a Tug) and Strike (right for a Heavy Pull), and answers with the
  press quality (0-100, the middle of the bar is 100).
- The bobber click applies the outcome. GameObject::Use calls sScriptMgr->OnGossipHello first
  (GameObject.cpp:1468); ALE's CanGameObjectGossipHello reaches GAMEOBJECT_EVENT_ON_USE (14) and
  a true return stops the stock catch (ALE_SC.cpp:129-137). On a refused click this script sends
  SMSG_FISH_ESCAPED (0x1C9, Opcodes.h:487), interrupts the channel and despawns the bobber.
- On a kept catch the stock loot runs and PLAYER_EVENT_ON_LOOT_ITEM (32) fires with the loot
  source's GUID (Player.cpp:13813): a Fine roll swaps the looted raw fish for its Fine entry.

Bite odds depend on the zone (skill_fishing_base_level, the same table the core reads in
ObjectMgr.cpp:9413) and the player's Fishing skill over it. All numbers are in K.

Window protocol: addon whispers to oneself, prefix RWFISH, TAB-separated.
Client to server:
  HOOK <hook|strike> <press 0-100>
Server to client:
  BITE <nibble|tug|heavy> <window ms>

Fine fish (the design's graded-stackables rule: stackables get one entry per grade): 862000+ copy
the raw fish row, named "Fine <name>", quality Uncommon, price x1.5; they are made live through
the rw_native bridge at load, like rustwrath_charms.lua.

Needs rw_native_bridge.lua for the item rows (the Bite itself works without it).
Install: copy into the server's run\lua_scripts beside the other rustwrath_* files.
]]

RustWrathFishing = RustWrathFishing or {}
local M = RustWrathFishing

local PREFIX = "RWFISH"

local EV = {
    ADDON_ON_MESSAGE = 30,
    PLAYER_ON_LOGOUT = 4,
    PLAYER_ON_SPELL_CAST = 5,
    PLAYER_ON_LOOT_ITEM = 32,
    CHAT_MSG_WHISPER = 7,
    GAMEOBJECT_ON_REMOVE = 13,
    GAMEOBJECT_ON_USE = 14,
}

-- Tunables ---------------------------------------------------------------------------------------
-- One table, for live tuning. BITE_ODDS is read top to bottom: the first row whose margin the
-- player's (Fishing skill - zone base skill) reaches gives the weights.
local K = {
    BOBBER = 35591,          -- gameobject_template entry, type 17 FISHINGNODE
    FISHING_SPELL = 7620,    -- "Fishing", the channel that spawns the bobber
    SKILL_FISHING = 356,
    SEARCH_RANGE = 40,       -- yards around the player to look for the bobber (the cast's range)
    POLL_MS = 500,           -- the bobber watch's step
    WATCH_MS = 45000,        -- stop watching this long after the cast
    SLACK_MS = 500,          -- network slack after the window for a press
    KEEP_MS = 10000,         -- how long a bite stays in memory after its window
    GO_READY = 1,
    SMSG_FISH_ESCAPED = 457, -- 0x1C9, Opcodes.h
    CURRENT_CHANNELED_SPELL = 2,
    -- How long the press window is, per bite kind (ms).
    BITE_WINDOW = { nibble = 3000, tug = 2400, heavy = 1800 },
    -- Bite weights by skill margin.
    BITE_ODDS = {
        { margin = 160, nibble = 15, tug = 35, heavy = 50 },
        { margin = 80, nibble = 30, tug = 40, heavy = 30 },
        { margin = 20, nibble = 45, tug = 38, heavy = 17 },
        { margin = -32768, nibble = 65, tug = 30, heavy = 5 },
    },
    -- Fine chance: min(cap, floor(margin x per_margin)) + floor(press x weight / 100), only for a
    -- press at or above good_press. A Heavy Pull is worth more.
    FINE = {
        per_margin = 0.5, cap = 40, good_press = 50,
        weight = { nibble = 5, tug = 10, heavy = 20 },
    },
    -- The Fine fish rows' quality: Uncommon (the design's graded stackables).
    FINE_QUALITY = 2,
    -- The Fine rows' tooltip line: true of every one (a recipe that uses the raw fish takes the
    -- Fine one as its Fine material; one that does not, does not care).
    FINE_TEXT = "A finer catch of the usual: worth more, and a better start for any recipe"
        .. " that uses it.",
}
M.K = K

local TAG = "|cff4fc3f7[Fishing]|r "

local function log(fmt, ...)
    PrintInfo("[rustwrath_fishing] " .. string.format(fmt, ...))
end

local function split(text)
    local fields = {}
    for field in (tostring(text) .. "\t"):gmatch("([^\t]*)\t") do
        fields[#fields + 1] = field
    end
    return fields
end

-- The server clock in ms; the tests replace it. ALE has GetCurrTime (GlobalMethods.h:2539).
function M.now()
    if type(GetCurrTime) == "function" then
        return GetCurrTime()
    end
    return math.floor(os.time() * 1000)
end

-- Milliseconds since 'then', safe across GetCurrTime's uint32 wrap (~49.7 days of uptime).
function M.since(t)
    return (M.now() - t) % 4294967296
end

-- Overridable for the tests.
M.random = math.random

-- S02-01: the RustWrath channel when mod-ale has SendRW, the addon whisper otherwise. SendRW
-- itself falls back to the whisper before the client's HELLO, so this only picks the method.
local function panel(player, line)
    if player.SendRW then
        player:SendRW(PREFIX, line)
        return
    end
    player:SendAddonMessage(PREFIX, line, EV.CHAT_MSG_WHISPER, player)
end

-- The bite model ---------------------------------------------------------------------------------

-- The weights for a skill margin: the first BITE_ODDS row the margin reaches.
function M.bite_weights(margin)
    margin = tonumber(margin) or 0
    for _, row in ipairs(K.BITE_ODDS) do
        if margin >= row.margin then
            return { nibble = row.nibble, tug = row.tug, heavy = row.heavy }
        end
    end
    return { nibble = 65, tug = 30, heavy = 5 }
end

-- One bite kind, weighted. rnd(1, total) as math.random.
function M.pick_bite(margin, rnd)
    local w = M.bite_weights(margin)
    local total = w.nibble + w.tug + w.heavy
    local r = (rnd or M.random)(1, total)
    if r <= w.nibble then
        return "nibble"
    end
    if r <= w.nibble + w.tug then
        return "tug"
    end
    return "heavy"
end

-- The key that is right for a bite kind.
M.RIGHT_KEY = { nibble = "hook", tug = "hook", heavy = "strike" }

-- The Fine chance of a press, in whole percent.
function M.fine_chance(kind, margin, press)
    press = math.floor(tonumber(press) or 0)
    if press < K.FINE.good_press then
        return 0
    end
    local base = math.min(K.FINE.cap, math.max(0, math.floor((tonumber(margin) or 0) * K.FINE.per_margin)))
    local bonus = math.floor(press * (K.FINE.weight[kind] or 0) / 100)
    return math.min(100, base + bonus)
end

-- What a press means: "fall" (the fish gets away), "plain" (the catch, no Fine chance) or
-- "fine" (the catch, with its Fine chance). press is nil for no press in time.
function M.outcome(kind, key, press)
    if not press then
        return "fall"
    end
    if key ~= M.RIGHT_KEY[kind] then
        return kind == "heavy" and "fall" or "plain"
    end
    if press < K.FINE.good_press then
        return "plain"
    end
    return "fine"
end

-- The zone's base fishing skill, as the core reads it (GameObject.cpp:1726-1734, ObjectMgr.cpp:9413):
-- the area first, then the zone, 0 for a place the DB does not name. The column is a signed
-- smallint and easy zones are negative (-70, -20; skill_fishing_base_level.sql), so it is read
-- signed: a starting zone's margin is the player's skill over that number, not over a wrapped
-- unsigned one (which would make every starting zone the worst bite and never Fine).
local function base_skill(id)
    if not id or id == 0 then
        return nil
    end
    local q = WorldDBQuery("SELECT skill FROM skill_fishing_base_level WHERE entry = " .. math.floor(id))
    return q and q:GetInt32(0) or nil
end

function M.zone_base(go)
    local area = base_skill(go:GetAreaId())
    if area then
        return area
    end
    return base_skill(go:GetZoneId()) or 0
end

-- The Bite ---------------------------------------------------------------------------------------

local WATCH = {} -- player guid low -> { guid, started }
local BITE = {}  -- player guid low -> the bite state below
M.WATCH, M.BITE = WATCH, BITE

-- Whether another player's bite already claimed this bobber (two fishers side by side).
local function claimed(go)
    local g = go:GetGUID()
    for _, st in pairs(BITE) do
        if st.bobber == g then
            return true
        end
    end
    return false
end

-- The closest ready bobber around the player. (ALE exposes no bobber owner, so distance is the
-- best link between a player and their bobber; a stale ready bobber of a neighbour is skipped
-- once it is claimed.)
function M.find_bobber(player)
    local list = player:GetGameObjectsInRange(K.SEARCH_RANGE, K.BOBBER) or {}
    local best, best_d = nil, nil
    for _, go in ipairs(list) do
        if go:GetLootState() == K.GO_READY and not claimed(go) then
            local d = player:GetDistance(go)
            if not best_d or d < best_d then
                best, best_d = go, d
            end
        end
    end
    return best
end

-- Rolls the bite on a ready bobber and tells the client.
local function start_bite(player, go)
    local margin = player:GetSkillValue(K.SKILL_FISHING) - M.zone_base(go)
    local kind = M.pick_bite(margin)
    local window = K.BITE_WINDOW[kind] or 2000
    local now = M.now()
    BITE[player:GetGUIDLow()] = {
        bobber = go:GetGUID(), bobber_low = go:GetGUIDLow(),
        kind = kind, margin = margin, window = window, at = now,
        expires = now + window + K.KEEP_MS, fine = 0, swapped = false,
    }
    panel(player, string.format("BITE\t%s\t%d", kind, window))
end

-- One watch step: find this player's ready bobber, else look again until the cast's time is up.
function M.watch_tick(guid)
    local w = WATCH[guid]
    if not w then
        return
    end
    local player = GetPlayerByGUID(w.guid)
    if not player or M.since(w.started) > K.WATCH_MS then
        WATCH[guid] = nil
        return
    end
    local go = M.find_bobber(player)
    if go then
        WATCH[guid] = nil
        start_bite(player, go)
        return
    end
    CreateLuaEvent(function()
        M.watch_tick(guid)
    end, K.POLL_MS, 1)
end

-- A Fishing cast starts the watch; no other cast does, so idle players get no timer. Only a client
-- whose RustWrath channel is open (S02-01) can show the panel and answer the press: a stock client,
-- a dev boot without the layer (WOW_STOCK_UI=1) and a playerbot keep stock fishing, so their click
-- is still a catch and no fish is lost to a press they cannot give (~1500 playerbots fish).
local function armed(player)
    return type(player.HasRWChannel) == "function" and player:HasRWChannel() == true
end

local function on_cast(_, player, spell)
    if not player or not spell or spell:GetEntry() ~= K.FISHING_SPELL or not armed(player) then
        return
    end
    local guid = player:GetGUIDLow()
    BITE[guid] = nil
    WATCH[guid] = { guid = player:GetGUID(), started = M.now() }
    CreateLuaEvent(function()
        M.watch_tick(guid)
    end, K.POLL_MS, 1)
end

-- The press, from the client: the first one for this bite counts.
local function on_press(player, key, press)
    local st = BITE[player:GetGUIDLow()]
    if not st or st.press or (key ~= "hook" and key ~= "strike") then
        return
    end
    st.key = key
    st.press = math.max(0, math.min(100, math.floor(tonumber(press) or 0)))
    st.press_at = M.now()
end

-- The escaped fish: the stock packet, the channel's end and the bobber's removal.
local function escape(player, go)
    player:SendPacket(CreatePacket(K.SMSG_FISH_ESCAPED, 0))
    player:InterruptSpell(K.CURRENT_CHANNELED_SPELL, true)
    go:Despawn()
end

-- The bobber click (GAMEOBJECT_EVENT_ON_USE): true refuses the stock catch.
local function on_use(_, go, player)
    if not player or not go then
        return
    end
    local guid = player:GetGUIDLow()
    local st = BITE[guid]
    if not st or st.bobber ~= go:GetGUID() or go:GetLootState() ~= K.GO_READY then
        return
    end
    local press, key, press_at = st.press, st.key, st.press_at
    -- Wrap-safe: GetCurrTime is a uint32 of ms since start; a press before the bite reads as a huge gap.
    local in_time = press and press_at and (press_at - st.at) % 4294967296 <= st.window + K.SLACK_MS
    local res = M.outcome(st.kind, key, in_time and press or nil)
    if res == "fall" then
        BITE[guid] = nil
        escape(player, go)
        return true
    end
    st.outcome = res
    st.fine = res == "fine" and M.fine_chance(st.kind, st.margin, press) or 0
    st.expires = M.now() + K.KEEP_MS
    return false
end

-- Fine fish -------------------------------------------------------------------------------------

-- The design's table order: 862000 + n for the n-th raw fish, named "Fine <raw fish name>" (the
-- design's graded-stackables rule). K01 reads the same ids.
M.FISH = {
    { base = 6291, fine = 862000, name = "Raw Brilliant Smallfish" },
    { base = 6289, fine = 862001, name = "Raw Longjaw Mud Snapper" },
    { base = 6308, fine = 862002, name = "Raw Bristle Whisker Catfish" },
    -- Added 2026-12-10: the other raw fish of item level 35 or less in the fishing loot references.
    { base = 6303, fine = 862003, name = "Raw Slitherskin Mackerel" },
    { base = 6361, fine = 862004, name = "Raw Rainbow Fin Albacore" },
    { base = 6362, fine = 862005, name = "Raw Rockscale Cod" },
    { base = 8365, fine = 862006, name = "Raw Mithril Head Trout" },
}
local FINE_BY_BASE = {}
for _, f in ipairs(M.FISH) do
    FINE_BY_BASE[f.base] = f.fine
end

-- The Fine entry of a raw fish, or nil (junk, a fish not in the table, a non-fish).
function M.fine_for(entry)
    return FINE_BY_BASE[entry]
end

-- The item_template columns in the database's own order, so the copy lists all of them: the Fine
-- fish keeps the raw fish's icon, stack, material and use spell (raw fish carry one) and a schema
-- change keeps working. The alchemy rows use the same recipe (rustwrath_alchemy.lua:1736-1748).
local COLUMNS
local function item_columns()
    if not COLUMNS then
        COLUMNS = {}
        local q = WorldDBQuery("SELECT COLUMN_NAME FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE()"
            .. " AND TABLE_NAME = 'item_template' ORDER BY ORDINAL_POSITION")
        if q then
            repeat
                COLUMNS[#COLUMNS + 1] = q:GetString(0)
            until not q:NextRow()
        end
    end
    return COLUMNS
end

local function sql_text(text)
    return "'" .. tostring(text):gsub("\\", "\\\\"):gsub("'", "''") .. "'"
end

-- The INSERT for one Fine fish: every column copied from the raw row, with the four the grade
-- changes written out (entry, name, quality Uncommon, vendor price x1.5). Exposed for the test.
function M.fine_sql(f, columns)
    columns = columns or item_columns()
    local changes = {
        entry = tostring(f.fine),
        name = sql_text("Fine " .. f.name),
        Quality = tostring(K.FINE_QUALITY),
        BuyPrice = "FLOOR(BuyPrice * 1.5)",
        SellPrice = "FLOOR(SellPrice * 1.5)",
        description = sql_text(K.FINE_TEXT),
    }
    local list = {}
    for _, column in ipairs(columns) do
        list[#list + 1] = changes[column] or column
    end
    return string.format("INSERT INTO item_template SELECT %s FROM item_template WHERE entry = %d",
        table.concat(list, ", "), f.base)
end

local function ensure_fish()
    if type(rw_native_apply) ~= "function" then
        log("fine fish not live: the rw_native bridge is not loaded")
        return
    end
    local made, loaded = 0, 0
    for _, f in ipairs(M.FISH) do
        local row = WorldDBQuery("SELECT description FROM item_template WHERE entry = " .. f.fine)
        local reload = false
        if not row then
            WorldDBQuery(M.fine_sql(f))
            made = made + 1
        elseif (row:GetString(0) or "") == "" then
            -- A row made before the tooltip line (2026-12-10) gets it, and is loaded again.
            WorldDBQuery(string.format("UPDATE item_template SET description = %s WHERE entry = %d",
                sql_text(K.FINE_TEXT), f.fine))
            reload = true
        end
        if reload or not GetItemTemplate(f.fine) then
            local ok, why = rw_native_apply("item_template", f.fine)
            if ok then
                loaded = loaded + 1
            else
                log("item %d not live: %s", f.fine, tostring(why))
            end
        end
    end
    log("fine fish: %d rows made, %d loaded live", made, loaded)
end
M.ensure_fish = ensure_fish

-- A Fine result's flourish, for the finder alone: the quest chime (SoundEntries 878,
-- igQuestListComplete) and, on a RustWrath client, a short green burst (rustwrath_sfx.lua).
function M.flourish(player)
    if type(player.PlayDirectSound) == "function" then
        player:PlayDirectSound(878, player)
    end
    local sfx = RUSTWRATH_SFX
    if sfx and type(sfx.burst) == "function" then
        sfx.burst("rw_fine_" .. player:GetGUIDLow(), player, "1eff00", 0.8, 12, player)
    end
end

-- "A fine catch: Fine Raw Brilliant Smallfish." The item's name from its live row; the bare
-- line without one.
function M.got_text(what, entry)
    local t = type(GetItemTemplate) == "function" and GetItemTemplate(entry) or nil
    local name = t and type(t.GetName) == "function" and t:GetName() or nil
    if type(name) == "string" and name ~= "" then
        return what .. ": " .. name .. "."
    end
    return what .. "!"
end

-- The loot swap: the Fine roll of a kept catch.
local function swap(player, item, count, raw, fine)
    count = count or 1
    player:RemoveItem(item, count)
    local got = player:AddItem(fine, count)
    if got then
        player:SendBroadcastMessage(TAG .. M.got_text("A fine catch", fine))
        M.flourish(player)
    else
        player:AddItem(raw, count)
        player:SendBroadcastMessage(TAG .. "No room for the fine fish: you keep the plain one.")
    end
end

-- PLAYER_EVENT_ON_LOOT_ITEM (32): (event, player, item, count, loot source guid).
local function on_loot(_, player, item, count, guid)
    if not player or not item or not guid then
        return
    end
    local st = BITE[player:GetGUIDLow()]
    if not st or st.bobber ~= guid then
        return
    end
    local raw = item:GetEntry()
    local fine = M.fine_for(raw)
    if not fine or st.swapped or st.fine <= 0 then
        return
    end
    st.swapped = true
    if M.random(1, 100) <= st.fine then
        swap(player, item, count, raw, fine)
    end
end

-- Cleanup when the bobber goes, or the player does.
local function on_remove(_, go)
    local g = go:GetGUID()
    for guid, st in pairs(BITE) do
        if st.bobber == g then
            BITE[guid] = nil
        end
    end
end

local function on_logout(_, player)
    local guid = player:GetGUIDLow()
    BITE[guid] = nil
    WATCH[guid] = nil
end

-- Wiring -----------------------------------------------------------------------------------------

local function on_addon(_, sender, msg_type, prefix, msg, target)
    if prefix ~= PREFIX or not sender then
        return
    end
    if msg_type ~= EV.CHAT_MSG_WHISPER or not target
        or target:GetGUIDLow() ~= sender:GetGUIDLow() then
        return false
    end
    local f = split(msg or "")
    if f[1] == "HOOK" then
        on_press(sender, f[2], f[3])
    end
    return false
end

RegisterPlayerEvent(EV.PLAYER_ON_SPELL_CAST, on_cast)
RegisterPlayerEvent(EV.PLAYER_ON_LOOT_ITEM, on_loot)
RegisterPlayerEvent(EV.PLAYER_ON_LOGOUT, on_logout)
RegisterServerEvent(EV.ADDON_ON_MESSAGE, on_addon)
RegisterGameObjectEvent(K.BOBBER, EV.GAMEOBJECT_ON_USE, on_use)
RegisterGameObjectEvent(K.BOBBER, EV.GAMEOBJECT_ON_REMOVE, on_remove)

-- Deferred: the bridge loads after this file (alphabetical), and rw_native calls belong in a
-- world-update event.
CreateLuaEvent(ensure_fish, 1, 1)
PrintInfo("[rustwrath_fishing] loaded")
