--[[
RustWrath skinning: the Cut (ticket SK01, design docs/architecture/skinning-and-leatherworking.md).
ALE (Eluna) Lua 5.2, live: no core rebuild, no restart, no client build.

Stock skinning stays: right-click a skinnable corpse, the Skinning cast, the loot. The Cut adds a
press during the cast that decides how clean the hide comes off:

- The client (crates/benilla-app/assets/ui/Skinning.xml) shows the Cut bar when the player's own
  Skinning cast starts. The server's PLAYER_EVENT_ON_SPELL_CAST fires only at the end of a cast
  (Spell.cpp:3776, just before the effects run), so the bar is the client's: it is the client's
  own UNIT_SPELLCAST_START edge (crates/benilla-app/src/ui_script/wrath_cast.rs:111) that opens it.
  The client answers RWSKIN CUT <press 0-100>; the press is the marker's distance from the bar's
  middle, 100 in the sweet spot.
- Spell::EffectSkinning sends the skinning loot (SpellEffects.cpp:4869) and each looted item fires
  PLAYER_EVENT_ON_LOOT_ITEM (32) with the loot source's GUID (Player.cpp:13813), which for skinning
  is the corpse. A leather or hide with a fresh Cut press rolls a Fine chance: the skill margin over
  the corpse's required skill (SpellEffects.cpp:4871) plus the press. A Fine roll swaps the item for
  its Fine entry (bags full: keep the plain one, as fishing).
- The corpse is looked up from the loot GUID and its loot type must be LOOT_SKINNING (6,
  LootMgr.h:85): a normal corpse loot or a fishing catch never rolls, even with a fresh press.
- A perfect Cut (press >= 90) also gives one extra Ruined Leather Scraps on a 25% roll.
- No punishment: a missed or poor Cut is just a plain skin.

Armed only with Player:HasRWChannel() (S02-01): a stock client, a dev boot without the layer
(WOW_STOCK_UI=1) and the ~1500 playerbots send no press, so they skin exactly as before.

Protocol: addon whispers to oneself, prefix RWSKIN, TAB-separated.
Client to server:
  CUT <press 0-100>
Server to client: nothing (the bar is the client's own cast bar).

Fine leather (the design's graded-stackables rule: stackables get one entry per grade): 863000+
copy the base row, named "Fine <name>", quality Uncommon, price x1.5; they are made live through
the rw_native bridge at load, like rustwrath_fishing.lua.

Needs rw_native_bridge.lua for the item rows (the Cut itself works without it).
Install: copy into the server's run\lua_scripts beside the other rustwrath_* files.
]]

RustWrathSkinning = RustWrathSkinning or {}
local M = RustWrathSkinning

local PREFIX = "RWSKIN"

local EV = {
    ADDON_ON_MESSAGE = 30,
    PLAYER_ON_LOGOUT = 4,
    PLAYER_ON_SPELL_CAST = 5,
    PLAYER_ON_LOOT_ITEM = 32,
    CHAT_MSG_WHISPER = 7,
}

-- Tunables ---------------------------------------------------------------------------------------
-- One table, for live tuning.
local K = {
    -- A Cut press is fresh for this long (the cast is about 2 s and the loot window opens right
    -- after it; the player may take a few seconds to click the item).
    PRESS_TTL_MS = 10000,

    -- A press counts only during a Skinning cast, or this soon after one ends (a press in the
    -- cast's last moment arrives after it): the client's number is not trusted on its own.
    -- The six ranks are world DB spell_ranks first_spell_id 8613 (checked 2026-12-10).
    SKINNING_SPELLS = { [8613] = true, [8617] = true, [8618] = true, [10768] = true,
        [32678] = true, [50305] = true },
    CURRENT_GENERIC_SPELL = 1, -- SharedDefines CurrentSpellTypes
    CAST_GRACE_MS = 1500,

    SKILL_SKINNING = 393,    -- SharedDefines.h:3196

    -- The skinning loot type (LootMgr.h:85): only this loot rolls.
    LOOT_SKINNING = 6,

    -- Fine chance: min(cap, floor(margin x per_margin)) + floor(press x weight / 100), only for a
    -- press at or above good_press. margin = Skinning skill - the corpse's required skill.
    FINE = {
        per_margin = 0.5, cap = 40, good_press = 50, weight = 30,
    },

    -- A perfect Cut (press >= 90) gives one extra Ruined Leather Scraps on a 25% roll.
    PERFECT_PRESS = 90,
    SCRAP = 2934,
    SCRAP_COUNT = 1,
    SCRAP_CHANCE = 25,

    -- The Fine rows' quality: Uncommon (the design's graded stackables).
    FINE_QUALITY = 2,
    -- The Fine rows' tooltip line: true of every one (a recipe that uses the base item takes the
    -- Fine one as its Fine material; one that does not, does not care).
    FINE_TEXT = "A finer cut of the usual: worth more, and a better start for any recipe"
        .. " that uses it.",
}
M.K = K

local TAG = "|cff4fc3f7[Skinning]|r "

local function log(fmt, ...)
    PrintInfo("[rustwrath_skinning] " .. string.format(fmt, ...))
end

local function split(text)
    local fields = {}
    for field in (tostring(text) .. "	"):gmatch("([^	]*)	") do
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

-- Overridable for the tests.
M.random = math.random

-- S02-01: only a client with the RustWrath channel can show the Cut bar and send the press.
local function armed(player)
    return type(player.HasRWChannel) == "function" and player:HasRWChannel() == true
end

-- The Cut model ----------------------------------------------------------------------------------

-- The required skill of a corpse, exactly as Spell::EffectSkinning computes it
-- (SpellEffects.cpp:4871): level < 10 -> 0, < 20 -> (level - 10) x 10, else level x 5.
function M.required_skill(level)
    level = tonumber(level) or 0
    if level < 10 then
        return 0
    end
    if level < 20 then
        return (level - 10) * 10
    end
    return level * 5
end

-- The Fine chance of a press, in whole percent.
function M.fine_chance(margin, press)
    press = math.floor(tonumber(press) or 0)
    if press < K.FINE.good_press then
        return 0
    end
    local base = math.min(K.FINE.cap, math.max(0, math.floor((tonumber(margin) or 0) * K.FINE.per_margin)))
    local bonus = math.floor(press * K.FINE.weight / 100)
    return math.min(100, base + bonus)
end

-- The press store: player guid low -> { press, at, fine_used, bonus_used }. Keep the latest
-- press: a player who skins two corpses inside the window presses again for the second.
local CUT = {}
M.CUT = CUT

-- Whether a press is still fresh. GetTimeDiff (ALEUtility.cpp:19) is the core's wrap-safe
-- unsigned difference, so the one wrap of the server clock cannot turn a press stale.
function M.age(at)
    if type(GetTimeDiff) == "function" then
        return GetTimeDiff(at)
    end
    return math.max(0, M.now() - (at or 0))
end

local function fresh(st)
    return st ~= nil and M.age(st.at) <= K.PRESS_TTL_MS
end

-- The corpse of a skinning loot, from the loot source GUID. nil for a guid the map does not hold,
-- a world object that is no creature, or loot that is not skinning loot (LOOT_SKINNING = 6).
function M.corpse(player, guid)
    local map = player.GetMap and player:GetMap() or nil
    local obj = map and map.GetWorldObject and map:GetWorldObject(guid) or nil
    if not obj or type(obj.GetLoot) ~= "function" then
        return nil
    end
    local loot = obj:GetLoot()
    if not loot or type(loot.GetLootType) ~= "function" or loot:GetLootType() ~= K.LOOT_SKINNING then
        return nil
    end
    return obj
end

-- When each player's last Skinning cast finished (PLAYER_EVENT_ON_SPELL_CAST fires at the end of
-- the cast, Spell.cpp:3776): player guid low -> server ms.
local CAST_END = {}
M.CAST_END = CAST_END

local function on_spell_cast(_, player, spell)
    if player and spell and K.SKINNING_SPELLS[spell:GetEntry()] then
        CAST_END[player:GetGUIDLow()] = M.now()
    end
end

-- Whether the player is skinning right now, or finished a Skinning cast a moment ago.
function M.skinning(player)
    local spell = player:GetCurrentSpell(K.CURRENT_GENERIC_SPELL)
    if spell and K.SKINNING_SPELLS[spell:GetEntry()] then
        return true
    end
    local ended = CAST_END[player:GetGUIDLow()]
    return ended ~= nil and M.age(ended) <= K.CAST_GRACE_MS
end

-- The press, from the client: a press only for a client with the RustWrath channel, and only
-- while that player skins.
local function on_cut(player, value)
    if not armed(player) or not M.skinning(player) then
        return
    end
    CUT[player:GetGUIDLow()] = {
        press = math.max(0, math.min(100, math.floor(tonumber(value) or 0))),
        at = M.now(),
    }
end

-- Fine leather -----------------------------------------------------------------------------------

-- The design's table: base entry -> its Fine entry, in the order the design lists them.
M.LEATHER = {
    { base = 2318, fine = 863000, name = "Light Leather" },
    { base = 783, fine = 863001, name = "Light Hide" },
    { base = 2319, fine = 863002, name = "Medium Leather" },
    { base = 4232, fine = 863003, name = "Medium Hide" },
    { base = 4234, fine = 863004, name = "Heavy Leather" },
}
local FINE_BY_BASE = {}
for _, l in ipairs(M.LEATHER) do
    FINE_BY_BASE[l.base] = l
end

-- The Fine entry row of a leather or hide, or nil (scraps, a material not in the table).
function M.fine_for(entry)
    return FINE_BY_BASE[entry]
end

-- The item_template columns in the database's own order, so the copy lists all of them: the Fine
-- row keeps the base item's icon, stack, material and every other column, and a schema change
-- keeps working. The fishing rows use the same recipe (rustwrath_fishing.lua:fine_sql).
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

-- The INSERT for one Fine leather or hide: every column copied from the base row, with the four
-- the grade changes written out (entry, name, quality Uncommon, vendor price x1.5). Exposed for
-- the test.
function M.fine_sql(l, columns)
    columns = columns or item_columns()
    if not columns or #columns == 0 then
        return nil
    end
    local changes = {
        entry = tostring(l.fine),
        name = sql_text("Fine " .. l.name),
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
        table.concat(list, ", "), l.base)
end

local function ensure_leather()
    if type(rw_native_apply) ~= "function" then
        log("fine leather not live: the rw_native bridge is not loaded")
        return
    end
    local made, loaded = 0, 0
    for _, l in ipairs(M.LEATHER) do
        local row = WorldDBQuery("SELECT description FROM item_template WHERE entry = " .. l.fine)
        local reload = false
        if not row then
            local sql = M.fine_sql(l)
            if sql then
                WorldDBQuery(sql)
                made = made + 1
            else
                log("item %d not made: the item_template columns are unknown", l.fine)
            end
        elseif (row:GetString(0) or "") == "" then
            -- A row made before the tooltip line (2026-12-10) gets it, and is loaded again.
            WorldDBQuery(string.format("UPDATE item_template SET description = %s WHERE entry = %d",
                sql_text(K.FINE_TEXT), l.fine))
            reload = true
        end
        if reload or not GetItemTemplate(l.fine) then
            local ok, why = rw_native_apply("item_template", l.fine)
            if ok then
                loaded = loaded + 1
            else
                log("item %d not live: %s", l.fine, tostring(why))
            end
        end
    end
    log("fine leather: %d rows made, %d loaded live", made, loaded)
end
M.ensure_leather = ensure_leather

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

-- "A fine cut: Fine Light Leather." The item's name from its live row; the bare line without one.
function M.got_text(what, entry)
    local t = type(GetItemTemplate) == "function" and GetItemTemplate(entry) or nil
    local name = t and type(t.GetName) == "function" and t:GetName() or nil
    if type(name) == "string" and name ~= "" then
        return what .. ": " .. name .. "."
    end
    return what .. "!"
end

-- The swap: RemoveItem takes the Item the loot gave (as fishing does) and the plain item comes
-- back when the Fine one does not fit.
local function swap(player, item, count, plain, fine)
    count = count or 1
    player:RemoveItem(item, count)
    local got = player:AddItem(fine, count)
    if got then
        player:SendBroadcastMessage(TAG .. M.got_text("A fine cut", fine))
        M.flourish(player)
    else
        player:AddItem(plain, count)
        player:SendBroadcastMessage(TAG .. "No room for the fine leather: you keep the plain one.")
    end
end

-- PLAYER_EVENT_ON_LOOT_ITEM (32): (event, player, item, count, loot source guid).
local function on_loot(_, player, item, count, guid)
    if not player or not item or not guid or not armed(player) then
        return
    end
    local low = player:GetGUIDLow()
    local st = CUT[low]
    if not fresh(st) then
        return
    end
    local corpse = M.corpse(player, guid)
    if not corpse then
        return
    end

    -- The perfect Cut's scrap: once per press, on the first item of the skin.
    if not st.bonus_used then
        st.bonus_used = true
        if st.press >= K.PERFECT_PRESS and M.random(1, 100) <= K.SCRAP_CHANCE then
            if player:AddItem(K.SCRAP, K.SCRAP_COUNT) then
                player:SendBroadcastMessage(TAG .. "A perfect cut: extra ruined scraps.")
            else
                player:SendBroadcastMessage(TAG .. "No room for the extra scraps.")
            end
        end
    end

    -- The Fine roll: once per press, on the first leather or hide the skin gives.
    local entry = item:GetEntry()
    local fine = M.fine_for(entry)
    if not fine or st.fine_used then
        return
    end
    if type(corpse.GetLevel) ~= "function" then
        return
    end
    st.fine_used = true
    local margin = player:GetPureSkillValue(K.SKILL_SKINNING) - M.required_skill(corpse:GetLevel())
    local chance = M.fine_chance(margin, st.press)
    if chance > 0 and M.random(1, 100) <= chance then
        swap(player, item, count, entry, fine.fine)
    end
end

local function on_logout(_, player)
    CUT[player:GetGUIDLow()] = nil
    CAST_END[player:GetGUIDLow()] = nil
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
    if f[1] == "CUT" then
        on_cut(sender, f[2])
    end
    return false
end

RegisterPlayerEvent(EV.PLAYER_ON_LOOT_ITEM, on_loot)
RegisterPlayerEvent(EV.PLAYER_ON_LOGOUT, on_logout)
RegisterPlayerEvent(EV.PLAYER_ON_SPELL_CAST, on_spell_cast)
RegisterServerEvent(EV.ADDON_ON_MESSAGE, on_addon)

-- Deferred: the bridge loads after this file (alphabetical), and rw_native calls belong in a
-- world-update event.
CreateLuaEvent(ensure_leather, 1, 1)
PrintInfo("[rustwrath_skinning] loaded")
