--[[
RustWrath dungeon rewards: a bigger end-of-dungeon payout for the Dungeon Finder. ALE (Eluna) Lua
5.2, live: no core rebuild, no restart, no client build.

AzerothCore pays a random (or seasonal) Dungeon Finder run by rewarding one of the quests in
`lfg_dungeon_rewards` (LFGMgr::FinishDungeon), which fires PLAYER_EVENT_ON_COMPLETE_QUEST. This
script answers that event with a bonus cache on top of the normal reward:

- the quest's own item reward again (the satchel or the emblems: the "bigger bag"),
- bonus gold, a share of the quest's money,
- bonus XP below the level cap, a share of the current level's XP,
- a chance at a rare (sometimes epic) piece of gear for the player's level and class,
- a chance at a charm (rustwrath_charms.lua), bigger in a heroic,
- and, for a player in Souls mode, everything above scaled up plus a chance at a catalyst
  (rustwrath_souls_bosses.lua).

A heroic run multiplies the chances and the gold. Every number is in K: tune it live (the file
reloads on save).

It also keeps Cromi, the free lock-reset NPC (mod-instance-reset), outside the inns of Stormwind,
Orgrimmar and Dalaran: see the Cromi section at the end.

Souls mode is read from rustwrath_souls.lua (RUSTWRATH_SOULS.is_on). Without it, the script falls
back to the addon messages that file answers ("MODE\t1" whispered to oneself on prefix RWSOULS);
after a reload the client's next MODE message restores that.

Install: copy into the server's `run\lua_scripts`. Optional neighbours: rustwrath_charms.lua,
rustwrath_souls_bosses.lua, rustwrath_random_enchants.lua.
]]

local K = {
    TAG = "|cff66ccff[Dungeon]|r ",
    PLAYER_EVENT_ON_COMPLETE_QUEST = 54,
    ADDON_EVENT_ON_MESSAGE = 30,
    CHAT_MSG_WHISPER = 7,
    SOULS_PREFIX = "RWSOULS",
    MAX_LEVEL = 80,
    MAIL_STATIONERY_DEFAULT = 41,

    -- The quest's item reward given again: this many extra copies (normal, heroic).
    EXTRA_ITEM_COPIES = { normal = 1, heroic = 1 },
    -- Bonus gold as a share of the quest's money.
    GOLD_SHARE = { normal = 0.75, heroic = 1.25 },
    -- Bonus XP as a share of the XP needed for the next level (below the cap only).
    XP_SHARE = { normal = 0.10, heroic = 0.15 },
    -- Gear: chance of a piece at all, and of it being epic rather than rare.
    GEAR_CHANCE = { normal = 0.35, heroic = 0.60 },
    EPIC_SHARE = { normal = 0.10, heroic = 0.25 },
    -- Highest item level the gear roll may give at the old level caps, where raid tier shares the
    -- required level with dungeon loot: dungeon level, a step up in a heroic. Levels outside
    -- these brackets roll levelling gear, which has no raid tier, uncapped.
    ITEM_LEVEL_CAP = {
        { min = 80, max = 80, normal = 200, heroic = 219 },
        { min = 70, max = 72, normal = 115, heroic = 141 },
        { min = 60, max = 62, normal = 63, heroic = 66 },
    },
    -- Extra enchants on the gear piece (rustwrath_random_enchants.lua), Souls mode adds one.
    GEAR_ENCHANTS = 1,
    -- Charm drops: { kind, chance } in order; at most one per run, then a unique roll.
    CHARMS = {
        normal = { { "grand", 0.03 }, { "large", 0.12 }, { "small", 0.35 } },
        heroic = { { "grand", 0.08 }, { "large", 0.25 }, { "small", 0.45 } },
    },
    UNIQUE_CHARM = { normal = 0.01, heroic = 0.03 },
    -- Souls mode: multiplies gold, XP and every chance (capped at 1), and rolls a catalyst.
    SOULS_MULT = 1.5,
    SOULS_CATALYST = { rare = 0.50, legendary = 0.05 },
}

local function log(fmt, ...)
    PrintInfo("[rw_dungeon] " .. string.format(fmt, ...))
end

-- quest id -> { dungeon, first } from `lfg_dungeon_rewards`.
local QUESTS = {}
-- player guid string -> true while that player is in Souls mode.
local SOULS = {}
-- level -> XP for the next level (`player_xp_for_level`).
local XP_FOR_LEVEL = {}

local function load_tables()
    local q = WorldDBQuery("SELECT `dungeonId`, `firstQuestId`, `otherQuestId` FROM `lfg_dungeon_rewards`")
    local n = 0
    if q then
        repeat
            local dungeon, first, other = q:GetUInt32(0), q:GetUInt32(1), q:GetUInt32(2)
            if first > 0 then
                QUESTS[first] = { dungeon = dungeon, first = true }
                n = n + 1
            end
            if other > 0 then
                QUESTS[other] = { dungeon = dungeon, first = false }
                n = n + 1
            end
        until not q:NextRow()
    end
    local x = WorldDBQuery("SELECT `Level`, `Experience` FROM `player_xp_for_level`")
    if x then
        repeat
            XP_FOR_LEVEL[x:GetUInt32(0)] = x:GetUInt32(1)
        until not x:NextRow()
    end
    log("%d reward quests watched", n)
end

local function chance(p)
    return math.random() < math.min(1, p)
end

local function coin_text(copper)
    copper = math.floor(copper)
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    local parts = {}
    if g > 0 then parts[#parts + 1] = g .. "g" end
    if s > 0 then parts[#parts + 1] = s .. "s" end
    if c > 0 or #parts == 0 then parts[#parts + 1] = c .. "c" end
    return table.concat(parts, " ")
end

-- Items into the bags, the rest by mail.
local function give(player, entry, count)
    local before = player:GetItemCount(entry, true)
    player:AddItem(entry, count)
    local got = player:GetItemCount(entry, true) - before
    if got < count then
        SendMail("Dungeon cache", "Your bags were full, so the rest came by mail.", player:GetGUIDLow(), 0,
            K.MAIL_STATIONERY_DEFAULT, 0, 0, 0, entry, count - got)
    end
end

-- What each class can wear and wield, so the gear roll never hands a mage plate or a priest an
-- axe. Armour subclasses (item class 4): 1 cloth, 2 leather, 3 mail, 4 plate, 6 shield; `early` is
-- the armour below level 40, before the mail/plate training. Weapon subclasses (item class 2):
-- 0/1 axe, 2 bow, 3 gun, 4/5 mace, 6 polearm, 7/8 sword, 10 staff, 13 fist, 15 dagger,
-- 16 thrown, 18 crossbow, 19 wand. `offhand` allows held-in-off-hand items.
local CLASS_GEAR = {
    [1] = { armor = 4, early = 3, shield = true, weapons = "0,1,2,3,4,5,6,7,8,10,13,15,16,18" },
    [2] = { armor = 4, early = 3, shield = true, offhand = true, weapons = "0,1,4,5,6,7,8" },
    [3] = { armor = 3, early = 2, weapons = "0,1,2,3,6,7,8,10,13,15,18" },
    [4] = { armor = 2, weapons = "2,3,4,7,13,15,16,18" },
    [5] = { armor = 1, offhand = true, weapons = "4,10,15,19" },
    [6] = { armor = 4, weapons = "0,1,4,5,6,7,8" },
    [7] = { armor = 3, early = 2, shield = true, offhand = true, weapons = "0,1,4,5,10,13,15" },
    [8] = { armor = 1, offhand = true, weapons = "7,10,15,19" },
    [9] = { armor = 1, offhand = true, weapons = "7,10,15,19" },
    [11] = { armor = 2, offhand = true, weapons = "4,5,6,10,13,15" },
}

-- The item_template filter for a class: its armour (not shirts or tabards), cloaks, necks, rings
-- and trinkets for everyone, shields and off-hands where usable, and its weapons.
local function gear_filter(class, level)
    local g = CLASS_GEAR[class]
    if not g then
        return "`class` = 4 AND `subclass` = 0 AND `InventoryType` IN (2, 11, 12)"
    end
    local armor = (level < 40 and g.early) or g.armor
    local misc = g.offhand and "2, 11, 12, 23" or "2, 11, 12"
    local parts = {
        string.format("(`class` = 4 AND `subclass` = %d AND `InventoryType` NOT IN (4, 19))", armor),
        "(`class` = 4 AND `InventoryType` = 16)",
        string.format("(`class` = 4 AND `subclass` = 0 AND `InventoryType` IN (%s))", misc),
        string.format("(`class` = 2 AND `subclass` IN (%s))", g.weapons),
    }
    if g.shield then
        parts[#parts + 1] = "(`class` = 4 AND `subclass` = 6)"
    end
    return "(" .. table.concat(parts, " OR ") .. ")"
end

-- The item level cap for a level and mode (K.ITEM_LEVEL_CAP), a large number for none.
local function item_level_cap(level, mode)
    for _, bracket in ipairs(K.ITEM_LEVEL_CAP) do
        if level >= bracket.min and level <= bracket.max then
            return bracket[mode]
        end
    end
    return 1000
end

-- The piece asks for no level, reputation or class (rustwrath_any_gear.lua).
local function free_gear(entry)
    local G = RUSTWRATH_ANY_GEAR
    if G and type(G.free) == "function" then
        local ok, why = pcall(G.free, entry)
        if not ok then
            log("item %d keeps its requirements: %s", entry, tostring(why))
        end
    end
end

-- The SQL test for a required level, freed items included.
local function level_filter(low, high)
    local G = RUSTWRATH_ANY_GEAR
    if G and type(G.level_filter) == "function" then
        return G.level_filter(low, high)
    end
    return string.format("`RequiredLevel` BETWEEN %d AND %d", low, high)
end

-- A rare or epic weapon or armour piece the player can use at their level, or nil.
local function gear_entry(player, quality, mode)
    local level = player:GetLevel()
    local class = player:GetClass()
    local class_mask = math.floor(2 ^ (class - 1))
    local q = WorldDBQuery(string.format(
        "SELECT `entry` FROM `item_template` WHERE %s AND `Quality` = %d"
            .. " AND %s AND `ItemLevel` BETWEEN 1 AND %d"
            .. " AND (`AllowableClass` = -1 OR (`AllowableClass` & %d) <> 0)"
            .. " AND `name` NOT LIKE '%%Test%%' AND `name` NOT LIKE '%%Deprecated%%'"
            .. " AND `name` NOT LIKE 'Monster%%' ORDER BY RAND() LIMIT 1",
        gear_filter(class, level), quality, level_filter(math.max(1, level - 4), math.max(1, level)),
        item_level_cap(level, mode), class_mask))
    return q and q:GetUInt32(0) or nil
end

-- Extra enchants, as rustwrath_souls_bosses.lua adds them: affixes when the build has them, else
-- an empty random-enchant slot.
local function enchant(item, count, level)
    local R = RUSTWRATH_RANDOM_ENCHANTS
    if not R or type(R.pick) ~= "function" then
        return 0
    end
    local added = 0
    for _ = 1, count do
        local id = R.pick(item, (item:GetQuality() or 1) + 1, level)
        if not id then
            break
        end
        local done = false
        if type(item.AddAffix) == "function" then
            done = item:AddAffix(id) ~= false
        else
            for _, slot in ipairs({ 0, 1, 5 }) do
                if (item:GetEnchantmentId(slot) or 0) == 0 then
                    done = item:SetEnchantment(id, slot) and true or false
                    break
                end
            end
        end
        if not done then
            break
        end
        added = added + 1
    end
    return added
end

-- Souls mode: rustwrath_souls.lua's own state when it is loaded (it survives this script's
-- reloads), else the MODE messages this script watched.
local function in_souls(player)
    local S = RUSTWRATH_SOULS
    if S and type(S.is_on) == "function" then
        return S.is_on(player) and true or false
    end
    return SOULS[tostring(player:GetGUID())] and true or false
end

local function pay(player, quest, info)
    local map = player:GetMap()
    local mode = (map and map:IsHeroic()) and "heroic" or "normal"
    local souls = in_souls(player)
    local mult = souls and K.SOULS_MULT or 1
    local lines = {}

    -- The bag again: the quest's first item reward.
    local q = WorldDBQuery(string.format(
        "SELECT `RewardItem1`, `RewardAmount1`, `RewardMoney` FROM `quest_template` WHERE `ID` = %d", quest))
    local item, amount, money = 0, 0, 0
    if q then
        item, amount, money = q:GetUInt32(0), q:GetUInt32(1), q:GetInt32(2)
    end
    if item > 0 and amount > 0 then
        local copies = amount * K.EXTRA_ITEM_COPIES[mode]
        if copies > 0 then
            give(player, item, copies)
            lines[#lines + 1] = string.format("%dx %s", copies, GetItemLink(item))
        end
    end

    local gold = math.floor(math.max(0, money) * K.GOLD_SHARE[mode] * mult)
    if gold > 0 then
        player:ModifyMoney(gold)
        lines[#lines + 1] = coin_text(gold)
    end

    local level = player:GetLevel()
    if level < K.MAX_LEVEL and XP_FOR_LEVEL[level] then
        local xp = math.floor(XP_FOR_LEVEL[level] * K.XP_SHARE[mode] * mult)
        if xp > 0 then
            player:GiveXP(xp)
            lines[#lines + 1] = xp .. " experience"
        end
    end

    if chance(K.GEAR_CHANCE[mode] * mult) then
        local quality = chance(K.EPIC_SHARE[mode] * mult) and 4 or 3
        local entry = gear_entry(player, quality, mode) or (quality == 4 and gear_entry(player, 3, mode))
        if entry then
            free_gear(entry)
            local piece = player:AddItem(entry, 1)
            if piece then
                local added = enchant(piece, K.GEAR_ENCHANTS + (souls and 1 or 0), level)
                lines[#lines + 1] = piece:GetItemLink() .. (added > 0 and string.format(" (+%d enchant%s)",
                    added, added == 1 and "" or "s") or "")
            else
                SendMail("Dungeon cache", "Your bags were full, so the gear came by mail.", player:GetGUIDLow(), 0,
                    K.MAIL_STATIONERY_DEFAULT, 0, 0, 0, entry, 1)
                lines[#lines + 1] = string.format("%s (bags full: sent by mail, without the extra enchant)",
                    GetItemLink(entry))
            end
        end
    end

    local C = RustWrathCharms
    if C and type(C.give_charm) == "function" then
        for _, pick in ipairs(K.CHARMS[mode]) do
            if chance(pick[2] * mult) then
                C.give_charm(player, pick[1], level)
                break
            end
        end
        if chance(K.UNIQUE_CHARM[mode] * mult) then
            C.give_charm(player, "unique", level)
        end
    end

    local H = RUSTWRATH_SOULS_BOSSES
    if souls and H and type(H.give_catalyst) == "function" then
        if chance(K.SOULS_CATALYST.rare) then
            H.give_catalyst(player, "rare")
        end
        if chance(K.SOULS_CATALYST.legendary) then
            H.give_catalyst(player, "legendary")
        end
    end

    local head = string.format("%s%s cache%s: ", K.TAG, mode == "heroic" and "Heroic" or "Dungeon",
        souls and " (Souls bonus)" or "")
    player:SendBroadcastMessage(head .. (#lines > 0 and table.concat(lines, ", ") or "nothing extra this time") .. ".")
    log("%s finished dungeon %d (%s, quest %d, souls %s)", player:GetName(), info.dungeon, mode, quest,
        tostring(souls))
end

local function on_complete_quest(_, player, quest)
    if not player or not quest then
        return
    end
    local id = quest:GetId()
    local info = QUESTS[id]
    if not info then
        return
    end
    -- One tick later, after the core has finished the quest reward and sent the LFG reward packet.
    local guid = player:GetGUID()
    CreateLuaEvent(function()
        local p = GetPlayerByGUID(guid)
        if p then
            pay(p, id, info)
        end
    end, 1, 1)
end

-- Watch the Souls client's mode messages (rustwrath_souls.lua owns and answers them).
local function on_addon(_, sender, msg_type, prefix, msg, target)
    if prefix ~= K.SOULS_PREFIX or msg_type ~= K.CHAT_MSG_WHISPER or not sender or not target then
        return
    end
    if tostring(target:GetGUID()) ~= tostring(sender:GetGUID()) then
        return
    end
    local verb, value = string.match(msg or "", "^(%w+)\t?(%d?)")
    if verb == "MODE" then
        SOULS[tostring(sender:GetGUID())] = (value == "1") or nil
    end
end

-- Cromi (mod-instance-reset's NPC, creature 300000, free per InstanceReset.conf) stands outside the
-- inns of Stormwind, Orgrimmar and Dalaran, so locks can be reset without a GM. In Stormwind and
-- Orgrimmar she stands near the wanted board (rustwrath_souls_bounties.lua BOARD_SPOTS) and the rift
-- crystal (rustwrath_nightfall.lua OBELISK_SPOTS); keep her clear of both. Measured 2026-12-13 on the
-- server's terrain and collision files: z is the real floor, no wall within 2 yd, no guard's round
-- within 2 yd, `o` faces the open street. Each spot is spawned once and saved; a map that is not
-- loaded yet is tried again on the next pass. A saved Cromi further than CROMI_SAME_YARDS from her
-- spot on any axis, or turned another way, is an old one: she leaves the world DB and, when her grid
-- is loaded, the world.
local CROMI = 300000
local CROMI_SAME_YARDS = 0.3
local CROMI_SAME_TURN = 0.1
local CROMI_GONE_S = 30 * 24 * 3600
local SPAWN_CREATURE = 1
local CREATURE_EVENT_ON_ADD = 36
local CREATURE_EVENT_ON_AIUPDATE = 7
local CROMI_SPOTS = {
    { map = 0, x = -8875.79, y = 648.96, z = 96.03, o = 5.300 },  -- Stormwind, Trade District street
    { map = 1, x = 1653.94, y = -4438.33, z = 18.36, o = 2.000 }, -- Orgrimmar, Valley of Strength
    { map = 571, x = 5811.50, y = 640.20, z = 647.53, o = 3.700 }, -- Dalaran, street west of the Lounge
}

local function cromi_spot(map, x, y, z, o)
    for _, spot in ipairs(CROMI_SPOTS) do
        if spot.map == map and math.abs(spot.x - x) < CROMI_SAME_YARDS
            and math.abs(spot.y - y) < CROMI_SAME_YARDS and math.abs(spot.z - z) < CROMI_SAME_YARDS
            and math.cos(spot.o - o) > math.cos(CROMI_SAME_TURN) then
            return spot
        end
    end
end

-- The spawn ids of the Cromis at their spots. A live one is judged by this, not by where she stands:
-- she turns to whoever talks to her. Nobody is judged before the first pass has filled it.
local cromi_kept, cromi_kept_ready = {}, false

-- A saved creature despawned with a month's respawn delay; its row is gone, so after a restart it
-- does not come back at all.
local function despawn_cromi(creature)
    if creature.SetRespawnDelay then
        pcall(creature.SetRespawnDelay, creature, CROMI_GONE_S)
    else
        log("no SetRespawnDelay: a stray Cromi comes back after its respawn time until a restart")
    end
    pcall(creature.DespawnOrUnsummon, creature, 0)
end

-- Cromi wears the module's own display, 24877 (Chromie's gnome form). While RustWrath drew baked
-- character displays without a body she wore 19315 (Nozari's young form); the client reads them
-- right since 799c67f55, so the template row is put back and live ones are dressed again here.
local CROMI_STANDIN_DISPLAY = 19315
local CROMI_DISPLAY = 24877

local function dress_cromi(creature)
    if creature:GetDisplayId() ~= CROMI_DISPLAY then
        creature:SetNativeDisplayId(CROMI_DISPLAY)
        creature:SetDisplayId(CROMI_DISPLAY)
        log("Cromi on map %d now wears display %d", creature:GetMapId(), CROMI_DISPLAY)
    end
end

WorldDBExecute(string.format("UPDATE `creature_template_model` SET `CreatureDisplayID` = %d"
    .. " WHERE `CreatureID` = %d AND `CreatureDisplayID` = %d", CROMI_DISPLAY, CROMI, CROMI_STANDIN_DISPLAY))

local function read_saved_cromis()
    local q = WorldDBQuery(string.format("SELECT `guid`, `map`, `position_x`, `position_y`, `position_z`,"
        .. " `orientation` FROM `creature` WHERE `id1` = %d", CROMI))
    if not q then
        return
    end
    repeat
        local low, map, x, y = q:GetUInt32(0), q:GetUInt32(1), q:GetFloat(2), q:GetFloat(3)
        local spot = cromi_spot(map, x, y, q:GetFloat(4), q:GetFloat(5))
        if spot and (not spot.placed or cromi_kept[low]) then
            spot.placed = true
            cromi_kept[low] = true
        elseif not cromi_kept[low] then
            WorldDBExecute(string.format("DELETE FROM `creature` WHERE `guid` = %d AND `id1` = %d", low, CROMI))
            log("old Cromi %d on map %d at %.1f %.1f removed", low, map, x, y)
        end
    until not q:NextRow()
end

-- Every live Cromi is judged on its first AI update, whatever its guid: one in the world before this
-- script loaded (the old inn spawns, which respawn from memory every 5 minutes until a restart) as
-- well as one whose grid loads later. A kept one is dressed; any other is despawned for a
-- month. A respawn is a new add and is judged again.
local cromi_judged = {}
local function judge_cromi(creature)
    local key = tostring(creature:GetGUID())
    if not cromi_kept_ready or cromi_judged[key] then
        return
    end
    cromi_judged[key] = true
    local low = creature:GetDBTableGUIDLow()
    if cromi_kept[low] then
        dress_cromi(creature)
    else
        log("stray Cromi (spawn %d) on map %d at %.1f %.1f despawned", low, creature:GetMapId(), creature:GetX(),
            creature:GetY())
        despawn_cromi(creature)
    end
end

-- Cromi's C++ gossip script (instance_reset) can keep the AI hook from firing, and an old spawn
-- whose row is gone cannot be found by guid, so every CROMI_SWEEP_MS the Cromis near each online
-- player are judged too. The judged set is cleared each sweep so a stray that survived is tried again.
local CROMI_SWEEP_MS = 15000
local CROMI_SWEEP_YARDS = 80
-- Only players this close to a Cromi spot or a first (inn) spot are swept around: the server's
-- playerbots elsewhere cost nothing.
local CROMI_TOWN_YARDS = 150
local CROMI_OLD_SPOTS = {
    { map = 0, x = -8866.4, y = 671.0 },
    { map = 1, x = 1631.2, y = -4438.3 },
    { map = 571, x = 5849.5, y = 638.0 },
}
local function near_cromi_town(player)
    local map, x, y = player:GetMapId(), player:GetX(), player:GetY()
    for _, list in ipairs({ CROMI_SPOTS, CROMI_OLD_SPOTS }) do
        for _, spot in ipairs(list) do
            if spot.map == map and math.abs(spot.x - x) < CROMI_TOWN_YARDS
                and math.abs(spot.y - y) < CROMI_TOWN_YARDS then
                return true
            end
        end
    end
    return false
end
CreateLuaEvent(function()
    local ok, err = pcall(function()
        cromi_judged = {}
        for _, player in ipairs(GetPlayersInWorld() or {}) do
            if near_cromi_town(player) then
                for _, creature in ipairs(player:GetCreaturesInRange(CROMI_SWEEP_YARDS, CROMI) or {}) do
                    judge_cromi(creature)
                end
            end
        end
    end)
    if not ok then
        log("Cromi sweep failed: %s", tostring(err))
    end
end, CROMI_SWEEP_MS, 0)

RegisterCreatureEvent(CROMI, CREATURE_EVENT_ON_ADD, function(_, creature)
    cromi_judged[tostring(creature:GetGUID())] = nil
end)
RegisterCreatureEvent(CROMI, CREATURE_EVENT_ON_AIUPDATE, function(_, creature)
    judge_cromi(creature)
end)

local function place_cromi()
    read_saved_cromis()
    local left = 0
    for _, spot in ipairs(CROMI_SPOTS) do
        if not spot.placed then
            local ok, creature = pcall(PerformIngameSpawn, SPAWN_CREATURE, CROMI, spot.map, 0,
                spot.x, spot.y, spot.z, spot.o, true)
            if ok and creature then
                spot.placed = true
                cromi_kept[creature:GetDBTableGUIDLow()] = true
                log("Cromi placed on map %d at %.1f %.1f %.1f", spot.map, spot.x, spot.y, spot.z)
            end
            if not spot.placed then left = left + 1 end
        end
    end
    cromi_kept_ready = true
    return left
end

local cromi_event
cromi_event = CreateLuaEvent(function()
    local ok, left = pcall(place_cromi)
    if not ok then
        log("Cromi placing failed: %s", tostring(left))
    elseif left == 0 and cromi_event then
        RemoveEventById(cromi_event)
    end
end, 10000, 0)

load_tables()
RegisterPlayerEvent(K.PLAYER_EVENT_ON_COMPLETE_QUEST, on_complete_quest)
RegisterServerEvent(K.ADDON_EVENT_ON_MESSAGE, on_addon)
