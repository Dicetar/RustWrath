--[[
RustWrath Catalyst Bag: a bag of its own for alchemy catalysts, beside the Junk Bag and the Charms
tab. ALE (Eluna) Lua 5.2, live: no core rebuild, no restart.

The rule (owner, 2026-12-11: "catalysts drop as sand from wandering elites and clog main bags").
Every catalyst in alchemy's list (`RUSTWRATH_ALCHEMY_DATA.catalysts`: the common and uncommon
existing items and every new rare and legendary one) that reaches the regular bags, from loot or
anywhere else (a wanderer's spoils, a bounty, a vendor, mail, AddItem), goes into the character's
Catalyst Bag one world tick later. Grey items are left to the Junk Bag. When the Catalyst Bag is
full the item stays in the regular bags. Taking a stack out puts it in the regular bags and it
stays there (only new items are collected); `/catalysts collect` sweeps them in again.

Alchemy counts and spends catalysts from the Catalyst Bag directly, as it does from the Junk Bag
(`rustwrath_alchemy.lua` `have` and `use_up`, through the global `RustWrathCatalystBag`), so a
catalyst never needs to come out to be brewed with.

Storage: characters DB table `rw_catalyst_bag` (one row per used slot, entry and count), created
here at load and kept in memory per character while it is online. A move between the bags and the
Catalyst Bag changes two stores that are saved at different times; `rw_catalyst_bag_journal`
bridges a crash in between, as the Junk Bag's journal does (see `reconcile`).

Window protocol: addon whispers to oneself, prefix RWCATBAG, TAB-separated; the client side is
`CatalystBag.xml`, shown by the Catalysts button of the bag window.
Client to server:
  HELLO                 -> BAG, ITEMS..., END
  TAKE <slot>           the slot's stack into the regular bags (as much as fits)
  COLLECT               every catalyst in the regular bags into the Catalyst Bag
  PUT <bag> <slot>      one catalyst stack from the regular bags (client numbering: bag 0-4, slot
                        from 1) into the Catalyst Bag, as much as fits
  MOVE <from> <to>      Catalyst Bag slot to slot: a move, a swap, or a merge by the stack rules
Server to client:
  BAG <slots> <used slots>
  ITEMS <slot>:<entry>:<count>,...   (several lines if long)
  END
  ERR <text>            a red error line, as the stock bags give one
  MSG <text>            an answer to `/catalysts collect`
Chat commands: `.catalysts` (what is in it), `.catalysts take <slot|all>`, `.catalysts collect`.
]]

local PREFIX = "RWCATBAG"
local TAG = "|cffa335ee[Catalysts]|r "

local EV = {
    ADDON_ON_MESSAGE = 30, PLAYER_ON_LOGIN = 3, PLAYER_ON_LOGOUT = 4, PLAYER_ON_LOOT_ITEM = 32,
    PLAYER_ON_COMMAND = 42, PLAYER_ON_STORE_NEW_ITEM = 53, CHAT_MSG_WHISPER = 7,
}

local K = {
    SIZE = 48, -- slots
    QUALITY_POOR = 0,
    BACKPACK_SLOTS = 16, INVENTORY_SLOT_BAG_0 = 255, BAG_SLOT_FIRST = 19, BAG_SLOT_LAST = 22,
    ITEMS_PER_LINE = 12, -- slot:entry:count triples per ITEMS line, under the 255-byte message cap
}

local function log(text)
    PrintInfo("[rustwrath_catalyst_bag] " .. text)
end

CharDBQuery("CREATE TABLE IF NOT EXISTS `rw_catalyst_bag` ("
    .. "`guid` INT UNSIGNED NOT NULL, `slot` SMALLINT UNSIGNED NOT NULL, `entry` INT UNSIGNED NOT NULL,"
    .. " `count` INT UNSIGNED NOT NULL, PRIMARY KEY (`guid`, `slot`)"
    .. ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='RustWrath Catalyst Bag: alchemy catalysts kept apart from the bags'")

CharDBQuery("CREATE TABLE IF NOT EXISTS `rw_catalyst_bag_journal` ("
    .. "`id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT, `guid` INT UNSIGNED NOT NULL,"
    .. " `op` VARCHAR(3) NOT NULL, `item_guid` INT UNSIGNED NOT NULL DEFAULT 0,"
    .. " `slot` SMALLINT UNSIGNED NOT NULL, `before_entry` INT UNSIGNED NOT NULL DEFAULT 0,"
    .. " `before_count` INT UNSIGNED NOT NULL DEFAULT 0, `moved` INT UNSIGNED NOT NULL DEFAULT 0,"
    .. " `have` INT UNSIGNED NOT NULL DEFAULT 0, PRIMARY KEY (`id`), KEY (`guid`)"
    .. ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='RustWrath Catalyst Bag: write-ahead journal for crash recovery'")

local BAG = {} -- player guid low -> { [slot] = { entry, count } } (slots from 1)
local WINDOW = {} -- player guid low -> true: the client said HELLO this session
local PENDING = {} -- player guid low -> { [item guid low] = item guid }
local SUPPRESS = {} -- player guid low -> true while this script adds items itself
local DIRTY = {} -- player guid low -> true: an update is due to the window
local STACK = {} -- entry -> max stack size
local JOURNAL = {} -- player guid low -> true: journal rows written this session, not cleared yet

-- Helpers ---------------------------------------------------------------------------------------

local function is_bot(p)
    local ok, bot = pcall(function()
        return p.IsBot ~= nil and p:IsBot()
    end)
    return ok and bot == true
end

local function say(player, text)
    player:SendBroadcastMessage(TAG .. text)
end

local function panel(player, line)
    if player.SendRW then
        player:SendRW(PREFIX, line)
        return
    end
    player:SendAddonMessage(PREFIX, line, EV.CHAT_MSG_WHISPER, player)
end

local function link(entry)
    local ok, text = pcall(GetItemLink, entry)
    return ok and text or ("item " .. entry)
end

-- The world-update slot, for anything that changes items (rw_native contract, as alchemy does).
local function later(player, fn, ms)
    local guid = player:GetGUID()
    CreateLuaEvent(function()
        local p = GetPlayerByGUID(guid)
        if p then
            fn(p)
        end
    end, ms or 1, 1)
end

local function max_stack(entry)
    local n = STACK[entry]
    if n then
        return n
    end
    n = 1
    local q = WorldDBQuery(string.format("SELECT `stackable` FROM `item_template` WHERE `entry` = %d", entry))
    if q then
        n = math.max(1, math.min(q:GetInt32(0), 1000000))
    end
    STACK[entry] = n
    return n
end

-- The rule --------------------------------------------------------------------------------------

local CATS = { data = nil, set = {} }

-- Whether `entry` is one of alchemy's catalysts (and not grey: those are the Junk Bag's).
local function is_catalyst(entry)
    local D = RUSTWRATH_ALCHEMY_DATA
    if type(D) ~= "table" then
        return false
    end
    if CATS.data ~= D then
        local set = {}
        for _, c in ipairs(D.catalysts or {}) do
            if c.entry then
                set[c.entry] = true
            end
        end
        CATS.data, CATS.set = D, set
    end
    if not CATS.set[entry] then
        return false
    end
    local t = GetItemTemplate(entry)
    return t == nil or t:GetQuality() ~= K.QUALITY_POOR
end

-- The bag ---------------------------------------------------------------------------------------

local function bag_of(player)
    local guid = player:GetGUIDLow()
    local bag = BAG[guid]
    if bag then
        return bag
    end
    bag = {}
    local q = CharDBQuery(string.format("SELECT `slot`, `entry`, `count` FROM `rw_catalyst_bag` WHERE `guid` = %d", guid))
    if q then
        repeat
            local slot, entry, count = q:GetUInt32(0), q:GetUInt32(1), q:GetUInt32(2)
            if count > 0 then
                bag[slot] = { entry = entry, count = count }
            end
        until not q:NextRow()
    end
    BAG[guid] = bag
    return bag
end

local function used(bag)
    local n = 0
    for _ in pairs(bag) do
        n = n + 1
    end
    return n
end

local function write_slot(player, bag, slot)
    local guid = player:GetGUIDLow()
    local s = bag[slot]
    if s and s.count > 0 then
        CharDBExecute(string.format("REPLACE INTO `rw_catalyst_bag` (`guid`, `slot`, `entry`, `count`) VALUES (%d, %d, %d, %d)",
            guid, slot, s.entry, s.count))
    else
        bag[slot] = nil
        CharDBExecute(string.format("DELETE FROM `rw_catalyst_bag` WHERE `guid` = %d AND `slot` = %d", guid, slot))
    end
    DIRTY[guid] = true
end

local send_bag -- defined below

local function mark_dirty(player)
    local guid = player:GetGUIDLow()
    if not WINDOW[guid] then
        return
    end
    later(player, function(p)
        if DIRTY[guid] then
            send_bag(p)
        end
    end, 50)
end

-- The journal, as the Junk Bag's: one row per slot a move touches, written before it changes.
-- IN  a stack went in: `item_guid` the source stack's GUID low, before_* the slot's state, `have`
--     the stack's count. At login, a saved stack still holding that count means the removal never
--     reached the character save: the slot is put back.
-- OUT a stack was taken out: before_* the slot, `moved` what went into the bags, `have` the
--     player's count before. At login, saved bags holding have + moved mean the take went through.
local function journal_write(player, op, item_guid, slot, before_entry, before_count, moved, have)
    CharDBExecute(string.format("INSERT INTO `rw_catalyst_bag_journal` (`guid`, `op`, `item_guid`,"
        .. " `slot`, `before_entry`, `before_count`, `moved`, `have`)"
        .. " VALUES (%d, '%s', %d, %d, %d, %d, %d, %d)",
        player:GetGUIDLow(), op, item_guid or 0, slot, before_entry or 0, before_count or 0,
        moved or 0, have or 0))
    JOURNAL[player:GetGUIDLow()] = true
end

local function journal_done(player)
    CharDBExecute(string.format("DELETE FROM `rw_catalyst_bag_journal` WHERE `guid` = %d", player:GetGUIDLow()))
    JOURNAL[player:GetGUIDLow()] = nil
end

-- Saves the character (the inventory side of every pending move), then drops the journal rows.
local function journal_commit(player)
    if not JOURNAL[player:GetGUIDLow()] then
        return
    end
    player:SaveToDB()
    journal_done(player)
end

-- Every stack in the backpack and the four equipped bags, as fn(item).
local function each_carried(player, fn)
    for slot = 23, 38 do -- INVENTORY_SLOT_ITEM_START .. END - 1: the backpack
        local item = player:GetItemByPos(K.INVENTORY_SLOT_BAG_0, slot)
        if item and fn(item) then
            return item
        end
    end
    for bag_slot = K.BAG_SLOT_FIRST, K.BAG_SLOT_LAST do
        local bag = player:GetItemByPos(K.INVENTORY_SLOT_BAG_0, bag_slot)
        local size = bag and bag:GetBagSize() or 0
        for slot = 0, size - 1 do
            local item = player:GetItemByPos(bag_slot, slot)
            if item and fn(item) then
                return item
            end
        end
    end
end

-- Finishes or undoes the moves a crash left half-done, at login (as the Junk Bag's `reconcile`).
local function reconcile(player)
    local guid = player:GetGUIDLow()
    local q = CharDBQuery(string.format("SELECT `id`, `op`, `item_guid`, `slot`, `before_entry`,"
        .. " `before_count`, `moved`, `have` FROM `rw_catalyst_bag_journal` WHERE `guid` = %d ORDER BY `id` DESC",
        guid))
    if not q then
        return
    end
    local rows = {}
    repeat
        rows[#rows + 1] = {
            op = q:GetString(1), item_guid = q:GetUInt32(2), slot = q:GetUInt32(3),
            before_entry = q:GetUInt32(4), before_count = q:GetUInt32(5),
            moved = q:GetUInt32(6), have = q:GetUInt32(7),
        }
    until not q:NextRow()
    local bag = bag_of(player)
    for _, r in ipairs(rows) do
        if r.op == "IN" then
            local item = r.item_guid > 0 and each_carried(player, function(it)
                return it:GetGUIDLow() == r.item_guid
            end) or nil
            if item and item:GetCount() >= r.have then
                bag[r.slot] = r.before_count > 0 and { entry = r.before_entry, count = r.before_count } or nil
                write_slot(player, bag, r.slot)
            end
        elseif player:GetItemCount(r.before_entry, true) >= r.have + r.moved then
            local s = bag[r.slot]
            if s and s.entry == r.before_entry and s.count == r.before_count then
                s.count = s.count - r.moved
                if s.count <= 0 then
                    bag[r.slot] = nil
                end
                write_slot(player, bag, r.slot)
            end
        end
    end
    CharDBExecute(string.format("DELETE FROM `rw_catalyst_bag_journal` WHERE `guid` = %d", guid))
    JOURNAL[guid], DIRTY[guid] = nil, nil
end

-- Puts up to `n` of `entry` in the bag by the stack rules: existing stacks first, then empty slots.
-- Returns how many went in. With `item_guid` every slot change is journalled first.
local function put(player, entry, n, item_guid)
    if n <= 0 then
        return 0
    end
    local bag, max = bag_of(player), max_stack(entry)
    local left = n
    local slots = {}
    for slot in pairs(bag) do
        table.insert(slots, slot)
    end
    table.sort(slots)
    for _, slot in ipairs(slots) do
        local s = bag[slot]
        if left > 0 and s.entry == entry and s.count < max then
            local add = math.min(max - s.count, left)
            if item_guid then
                journal_write(player, "IN", item_guid, slot, s.entry, s.count, 0, n)
            end
            s.count = s.count + add
            left = left - add
            write_slot(player, bag, slot)
        end
    end
    for slot = 1, K.SIZE do
        if left <= 0 then
            break
        end
        if not bag[slot] then
            local add = math.min(max, left)
            if item_guid then
                journal_write(player, "IN", item_guid, slot, 0, 0, 0, n)
            end
            bag[slot] = { entry = entry, count = add }
            left = left - add
            write_slot(player, bag, slot)
        end
    end
    if left < n then
        mark_dirty(player)
    end
    return n - left
end

local function count(player, entry)
    local total = 0
    for _, s in pairs(bag_of(player)) do
        if s.entry == entry then
            total = total + s.count
        end
    end
    return total
end

-- Takes up to `n` of `entry` out of the bag (the last slots first): alchemy using them up.
-- Returns how many.
local function take(player, entry, n)
    local bag = bag_of(player)
    local slots = {}
    for slot, s in pairs(bag) do
        if s.entry == entry then
            table.insert(slots, slot)
        end
    end
    table.sort(slots, function(a, b) return a > b end)
    local left = n
    for _, slot in ipairs(slots) do
        if left <= 0 then
            break
        end
        local s = bag[slot]
        local sub = math.min(s.count, left)
        s.count = s.count - sub
        left = left - sub
        write_slot(player, bag, slot)
    end
    if left < n then
        mark_dirty(player)
    end
    return n - left
end

-- Adds to the regular bags without the store hook collecting it again. Returns how many fit.
local function add_regular(player, entry, n)
    local guid = player:GetGUIDLow()
    local before = player:GetItemCount(entry, true)
    SUPPRESS[guid] = true
    local ok, err = pcall(player.AddItem, player, entry, n)
    SUPPRESS[guid] = nil
    if not ok then
        log("AddItem " .. entry .. " x" .. n .. " failed: " .. tostring(err))
    end
    return math.max(0, player:GetItemCount(entry, true) - before)
end

-- The window ------------------------------------------------------------------------------------

send_bag = function(player)
    DIRTY[player:GetGUIDLow()] = nil
    local bag = bag_of(player)
    local slots = {}
    for slot in pairs(bag) do
        table.insert(slots, slot)
    end
    table.sort(slots)
    panel(player, "BAG\t" .. math.max(K.SIZE, slots[#slots] or 0) .. "\t" .. used(bag))
    local line = {}
    for _, slot in ipairs(slots) do
        local s = bag[slot]
        table.insert(line, slot .. ":" .. s.entry .. ":" .. s.count)
        if #line >= K.ITEMS_PER_LINE then
            panel(player, "ITEMS\t" .. table.concat(line, ","))
            line = {}
        end
    end
    if #line > 0 then
        panel(player, "ITEMS\t" .. table.concat(line, ","))
    end
    panel(player, "END")
end

local function err(player, text)
    panel(player, "ERR\t" .. text)
end

-- Withdraws a slot's stack into the regular bags, as much as fits.
local function withdraw(player, slot)
    local bag = bag_of(player)
    local s = bag[slot]
    if not s then
        return 0
    end
    local entry, before = s.entry, s.count
    local have = player:GetItemCount(entry, true)
    local got = add_regular(player, entry, before)
    if got > 0 then
        journal_write(player, "OUT", 0, slot, entry, before, got, have)
        player:SaveToDB()
        s.count = s.count - got
        write_slot(player, bag, slot)
        journal_done(player)
        mark_dirty(player)
    else
        err(player, "Inventory is full.") -- the game's own ERR_INV_FULL
    end
    return got
end

-- Moves a stack in the regular bags into the bag, as much as fits. Journalled; the caller commits.
local function collect_item(player, item)
    local entry, n = item:GetEntry(), item:GetCount()
    local stored = put(player, entry, n, item:GetGUIDLow())
    if stored > 0 then
        player:RemoveItem(item, stored)
    end
    return stored
end

-- Every catalyst in the backpack and the equipped bags, into the bag.
local function sweep(player)
    local moved = 0
    each_carried(player, function(item)
        if is_catalyst(item:GetEntry()) then
            moved = moved + collect_item(player, item)
        end
    end)
    journal_commit(player)
    return moved
end

-- The client's bag numbering (bag 0 = backpack, 1-4 = equipped bags; slots from 1) to the server's.
local function server_pos(bag, slot)
    if bag == 0 and slot >= 1 and slot <= K.BACKPACK_SLOTS then
        return K.INVENTORY_SLOT_BAG_0, 22 + slot -- the backpack's slots are 23-38
    elseif bag >= 1 and bag <= 4 and slot >= 1 then
        return K.BAG_SLOT_FIRST + bag - 1, slot - 1
    end
    return nil
end

-- A stack the player put in by hand (dropped on the Catalysts view).
local function put_by_hand(player, bag, slot)
    local b, s = server_pos(bag, slot)
    local item = b and player:GetItemByPos(b, s)
    if not item then
        return 0
    end
    if not is_catalyst(item:GetEntry()) then
        err(player, "Only alchemy catalysts go in the Catalyst Bag.")
        return 0
    end
    local stored = collect_item(player, item)
    if stored == 0 then
        err(player, "Your Catalyst Bag is full.")
    end
    journal_commit(player)
    return stored
end

-- Slot to slot, as the regular bags do: into an empty slot, a merge, or a swap.
local function move(player, from, to)
    local bag = bag_of(player)
    local a = bag[from]
    if not a or from == to or to < 1 or to > K.SIZE then
        return false
    end
    local b = bag[to]
    if not b then
        bag[to], bag[from] = a, nil
    elseif b.entry == a.entry then
        local room = max_stack(a.entry) - b.count
        if room <= 0 then
            bag[to], bag[from] = a, b
        else
            local n = math.min(room, a.count)
            b.count = b.count + n
            a.count = a.count - n
        end
    else
        bag[to], bag[from] = a, b
    end
    write_slot(player, bag, from)
    write_slot(player, bag, to)
    return true
end

-- New items -------------------------------------------------------------------------------------

-- One tick after a catalyst reached the bags: if it is still there, it goes in.
local function settle(player)
    local guid = player:GetGUIDLow()
    local list = PENDING[guid]
    PENDING[guid] = nil
    if not list then
        return
    end
    for _, item_guid in pairs(list) do
        local item = player:GetItemByGUID(item_guid)
        if item and is_catalyst(item:GetEntry()) then
            collect_item(player, item)
        end
    end
    journal_commit(player)
end

local function note(player, item)
    if not player or not item or is_bot(player) or SUPPRESS[player:GetGUIDLow()]
        or not is_catalyst(item:GetEntry()) then
        return
    end
    local guid = player:GetGUIDLow()
    local list = PENDING[guid]
    if not list then
        list = {}
        PENDING[guid] = list
        later(player, settle)
    end
    list[item:GetGUIDLow()] = item:GetGUID()
    local max = item:GetMaxStackCount()
    if max and max > 0 then
        STACK[item:GetEntry()] = max
    end
end

local function on_store_new_item(_, player, item, _)
    note(player, item)
end

local function on_loot_item(_, player, item, _)
    note(player, item)
end

-- Links -----------------------------------------------------------------------------------------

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
    WINDOW[sender:GetGUIDLow()] = true
    local f = split(msg or "")
    local verb = f[1]
    local n = function(i, default)
        return math.floor(tonumber(f[i]) or default)
    end
    if verb == "HELLO" then
        send_bag(sender)
    elseif verb == "TAKE" then
        local slot = n(2, 0)
        later(sender, function(p)
            withdraw(p, slot)
            send_bag(p)
        end)
    elseif verb == "COLLECT" then
        later(sender, function(p)
            local moved = sweep(p)
            panel(p, "MSG\t" .. (moved > 0 and (moved .. " catalysts went into your Catalyst Bag.") or "Nothing to collect."))
            send_bag(p)
        end)
    elseif verb == "PUT" then
        local bag, slot = n(2, -1), n(3, 0)
        later(sender, function(p)
            put_by_hand(p, bag, slot)
            send_bag(p)
        end)
    elseif verb == "MOVE" then
        local from, to = n(2, 0), n(3, 0)
        later(sender, function(p)
            move(p, from, to)
            send_bag(p)
        end)
    end
    return false
end

local function on_command(_, player, command)
    if not player then
        return
    end
    local words = {}
    for w in tostring(command):lower():gmatch("%S+") do
        table.insert(words, w)
    end
    if words[1] ~= "catalysts" then
        return
    end
    if words[2] == "take" then
        later(player, function(p)
            local bag = bag_of(p)
            local slots = {}
            if words[3] == "all" then
                for slot in pairs(bag) do
                    table.insert(slots, slot)
                end
                table.sort(slots)
            else
                table.insert(slots, math.floor(tonumber(words[3]) or 0))
            end
            local got = 0
            for _, slot in ipairs(slots) do
                got = got + withdraw(p, slot)
            end
            say(p, got .. " catalysts taken out of your Catalyst Bag.")
        end)
    elseif words[2] == "collect" then
        later(player, function(p)
            say(p, sweep(p) .. " catalysts went into your Catalyst Bag.")
        end)
    else
        local bag = bag_of(player)
        say(player, string.format("%d of %d slots used. `.catalysts take <slot|all>`, `.catalysts collect`.",
            used(bag), K.SIZE))
        local slots = {}
        for slot in pairs(bag) do
            table.insert(slots, slot)
        end
        table.sort(slots)
        for i, slot in ipairs(slots) do
            if i > 20 then
                say(player, "... and " .. (#slots - 20) .. " more.")
                break
            end
            say(player, string.format("%d: %sx%d", slot, link(bag[slot].entry), bag[slot].count))
        end
    end
    return false
end

local function forget(guid)
    BAG[guid], WINDOW[guid], PENDING[guid], SUPPRESS[guid], DIRTY[guid] = nil, nil, nil, nil, nil
end

local function on_login(_, player)
    forget(player:GetGUIDLow())
    reconcile(player)
end

local function on_logout(_, player)
    forget(player:GetGUIDLow())
end

RegisterServerEvent(EV.ADDON_ON_MESSAGE, on_addon)
RegisterPlayerEvent(EV.PLAYER_ON_COMMAND, on_command)
RegisterPlayerEvent(EV.PLAYER_ON_LOGIN, on_login)
RegisterPlayerEvent(EV.PLAYER_ON_LOGOUT, on_logout)
RegisterPlayerEvent(EV.PLAYER_ON_STORE_NEW_ITEM, on_store_new_item)
RegisterPlayerEvent(EV.PLAYER_ON_LOOT_ITEM, on_loot_item)

-- Alchemy reads the Catalyst Bag through this, as it reads the Junk Bag.
RustWrathCatalystBag = {
    count = count, -- (player, entry) -> how many of entry the bag holds
    take = function(player, entry, n) -- (player, entry, n) -> how many it took out (<= n)
        return take(player, entry, n)
    end,
    is_catalyst = is_catalyst, sweep = sweep, tunables = K,
    -- For the audit test.
    put = put, withdraw = withdraw, move = move, bag_of = bag_of, reconcile = reconcile,
    on_addon = on_addon, settle = settle,
}

log("loaded")
