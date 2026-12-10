--[[
RustWrath Junk Bag: which grey items are sold on loot, and where the rest go. ALE (Eluna) Lua 5.2,
live: no core rebuild, no restart. Task note: `.scratch/project-b/handoffs/2026-12-07-junk-bag.md`.

The rule (owner, 2026-12-07). A grey (quality 0) item is sold on loot only when all three hold:
  - it is a weapon (class 2) or armor (class 4),
  - a vendor buys it (SellPrice > 0),
  - alchemy has no use for it (not a reagent, catalyst, vessel or alchemy-made item; see
    `alchemy_use`). While alchemy's tables are not loaded nothing counts as sellable.
A grey quest item (`QUEST_ITEMS`) is never sold and never goes into the Junk Bag: the quest counts
it in the regular bags.
Every other new grey item, from loot or anywhere else (quest reward, vendor, mail, AddItem), goes
into the character's Junk Bag. The Junk Bag has as many slots as the regular bags (the backpack
plus the four equipped bags) and keeps the item's stack size. When it is full the item stays in
the regular bags, and when those are full too the stock "inventory is full" behaviour applies
(loot stays on the corpse). A full bag never makes an item sellable.

The server's C++ module mod-junk-to-gold still sells every grey item on loot, and the server is
not rebuilt (owner rule, 2026-11-20). ALE's loot hook runs before that module's (mod-ale registers
its PlayerScript first), so every item is looked at again one world tick later, by its GUID:
  - item gone, and it was not sellable: the module sold it. The sale is reversed (the same money
    is taken back) and the stack it destroyed goes into the Junk Bag.
  - item still there, and it is sellable: the module is gone. This script sells it.
  - item still there otherwise: it goes into the Junk Bag.
The script so needs no change when the module is removed (`.scratch/project-b/server-rebuild-batch.md`).

Storage: characters DB table `rw_junk_bag` (one row per used slot), created here at load and kept
in memory per character while it is online. Items in the Junk Bag are kept as entry and count:
durability, enchantments and random properties are not kept (grey items have none worth keeping).

A move between the bags and the Junk Bag changes two stores that are saved at different times:
the Junk Bag row at once, the character's inventory at its next save. `rw_junk_bag_journal` (one
row per Junk slot, written before the slot changes) bridges a crash in between: at login
`reconcile` reads the saved inventory and finishes or undoes every half-done move.

Window protocol: addon whispers to oneself, prefix RWJUNK, TAB-separated.
Client to server:
  HELLO                 -> BAG, ITEMS..., END
  TAKE <slot>           the slot's stack into the regular bags (as much as fits)
  COLLECT               every grey item in the regular bags that is neither sellable nor a quest
                        item, into the Junk Bag
  PUT <bag> <slot>      one grey stack from the regular bags (client numbering: bag 0-4, slot
                        from 1) into the Junk Bag, as much as fits
  MOVE <from> <to>      Junk Bag slot to slot: a move, a swap, or a merge by the stack rules
  SELL <slot>           the slot's stack to the vendor the player has selected (within reach)
Server to client:
  BAG <slots> <used slots>   slots: the capacity, or the last used slot if that is higher (bags
                             swapped for smaller ones)
  ITEMS <slot>:<entry>:<count>,...   (several lines if long)
  END
  SOLD <text>           a real sale, worded as mod-junk-to-gold words it (the UI layer hides the
                        module's own line and prints this one, so a reversed sale shows nothing)
  ERR <text>            a red error line, as the stock bags give one
  MSG <text>            an answer to `/junk collect`
Nothing else goes to chat: a kept grey item lands in the Junk Bag silently, as loot lands in a bag.
Chat commands: `.junk` (what is in it), `.junk take <slot|all>`, `.junk collect`.

Alchemy and the forge read the Junk Bag through the global `RustWrathJunkBag` (count, take): their
ingredients count from both bags and are used up from the Junk Bag first.
]]

local PREFIX = "RWJUNK"
local TAG = "|cff9d9d9d[Junk Bag]|r "

local EV = {
    ADDON_ON_MESSAGE = 30, PLAYER_ON_LOGIN = 3, PLAYER_ON_LOGOUT = 4, PLAYER_ON_LOOT_ITEM = 32,
    PLAYER_ON_COMMAND = 42, PLAYER_ON_STORE_NEW_ITEM = 53, CHAT_MSG_WHISPER = 7,
    MAIL_STATIONERY_DEFAULT = 41,
}

local K = {
    QUALITY_POOR = 0, CLASS_WEAPON = 2, CLASS_ARMOR = 4,
    BACKPACK_SLOTS = 16, INVENTORY_SLOT_BAG_0 = 255, BAG_SLOT_FIRST = 19, BAG_SLOT_LAST = 22,
    ITEMS_PER_LINE = 12, -- slot:entry:count triples per ITEMS line, under the 255-byte message cap
    NPC_FLAG_VENDOR = 128, -- UNIT_NPC_FLAG_VENDOR
    VENDOR_REACH = 15, -- yards from the selected vendor for SELL
}

local function log(text)
    PrintInfo("[rustwrath_junk_bag] " .. text)
end

CharDBQuery("CREATE TABLE IF NOT EXISTS `rw_junk_bag` ("
    .. "`guid` INT UNSIGNED NOT NULL, `slot` SMALLINT UNSIGNED NOT NULL, `entry` INT UNSIGNED NOT NULL,"
    .. " `count` INT UNSIGNED NOT NULL, PRIMARY KEY (`guid`, `slot`)"
    .. ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='RustWrath Junk Bag: grey items kept apart from the bags'")

CharDBQuery("CREATE TABLE IF NOT EXISTS `rw_junk_bag_journal` ("
    .. "`id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT, `guid` INT UNSIGNED NOT NULL,"
    .. " `op` VARCHAR(3) NOT NULL, `item_guid` INT UNSIGNED NOT NULL DEFAULT 0,"
    .. " `slot` SMALLINT UNSIGNED NOT NULL, `before_entry` INT UNSIGNED NOT NULL DEFAULT 0,"
    .. " `before_count` INT UNSIGNED NOT NULL DEFAULT 0, `moved` INT UNSIGNED NOT NULL DEFAULT 0,"
    .. " `have` INT UNSIGNED NOT NULL DEFAULT 0, PRIMARY KEY (`id`), KEY (`guid`)"
    .. ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='RustWrath Junk Bag: write-ahead journal for crash recovery'")

local BAG = {} -- player guid low -> { [slot] = { entry, count } } (slots from 1)
local WINDOW = {} -- player guid low -> true: the client said HELLO this session
local PENDING = {} -- player guid low -> { [item guid low] = { guid, entry, stack, loot } }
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

-- S02-01: the RustWrath channel when mod-ale has SendRW, the addon whisper otherwise. SendRW
-- itself falls back to the whisper before the client's HELLO, so this only picks the method.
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

local ALCH_SETS = { data = nil, set = nil }

-- Whether alchemy uses `entry`: true, false, or nil when alchemy is not loaded (then nothing is
-- sellable). The same tests alchemy's own pot and distiller apply (rustwrath_alchemy.lua
-- `profile`, `C.base_item`, `C.cat`, its own items), read from what that script exports.
local function alchemy_use(entry)
    local A, D = RustWrathAlchemy, RUSTWRATH_ALCHEMY_DATA
    if type(A) ~= "table" or type(A.profile) ~= "function" or type(A.catalog) ~= "function"
        or type(D) ~= "table" or not A.catalog() then
        return nil
    end
    if ALCH_SETS.data ~= D then
        local set = {}
        for _, b in ipairs(D.bases or {}) do
            set[b.item] = true
        end
        for _, c in ipairs(D.catalysts or {}) do
            set[c.entry] = true
        end
        ALCH_SETS.data, ALCH_SETS.set = D, set
    end
    if ALCH_SETS.set[entry] or (type(A.items) == "table" and A.items[entry] ~= nil) then
        return true
    end
    return A.profile(entry) ~= nil
end

local function is_grey(entry)
    local t = GetItemTemplate(entry)
    return t ~= nil and t:GetQuality() == K.QUALITY_POOR
end

-- Grey quest items: class Quest, an item that starts a quest, or one a quest asks for or drops
-- (about 40 objectives in the world DB, a few of them grey weapons a vendor buys). They stay in
-- the regular bags, where the quest counts them, and are never sold. Read once at load.
local QUEST_ITEMS = {}
do
    -- A derived table joined once (an IN subquery runs per item row and stalls the world thread).
    local q = WorldDBQuery("SELECT `it`.`entry` FROM `item_template` `it` JOIN ("
        .. "SELECT `RequiredItemId1` `e` FROM `quest_template` UNION SELECT `RequiredItemId2` FROM `quest_template`"
        .. " UNION SELECT `RequiredItemId3` FROM `quest_template` UNION SELECT `RequiredItemId4` FROM `quest_template`"
        .. " UNION SELECT `RequiredItemId5` FROM `quest_template` UNION SELECT `RequiredItemId6` FROM `quest_template`"
        .. " UNION SELECT `ItemDrop1` FROM `quest_template` UNION SELECT `ItemDrop2` FROM `quest_template`"
        .. " UNION SELECT `ItemDrop3` FROM `quest_template` UNION SELECT `ItemDrop4` FROM `quest_template`"
        .. " UNION SELECT `StartItem` FROM `quest_template`) `q` ON `q`.`e` = `it`.`entry` WHERE `it`.`Quality` = 0"
        .. " UNION SELECT `entry` FROM `item_template` WHERE `Quality` = 0 AND (`class` = 12 OR `startquest` > 0)")
    if q then
        repeat
            QUEST_ITEMS[q:GetUInt32(0)] = true
        until not q:NextRow()
    end
end

local function quest_item(entry)
    return QUEST_ITEMS[entry] == true
end

-- Sold on loot: grey, weapon or armor, a sell price, and no alchemy use.
local function sellable(entry)
    local t = GetItemTemplate(entry)
    if not t or t:GetQuality() ~= K.QUALITY_POOR or quest_item(entry) then
        return false
    end
    local class = t:GetClass()
    if class ~= K.CLASS_WEAPON and class ~= K.CLASS_ARMOR then
        return false
    end
    if (t:GetSellPrice() or 0) <= 0 then
        return false
    end
    return alchemy_use(entry) == false
end

local function sell_price(entry)
    local t = GetItemTemplate(entry)
    return t and (t:GetSellPrice() or 0) or 0
end

-- The bag ---------------------------------------------------------------------------------------

local function bag_of(player)
    local guid = player:GetGUIDLow()
    local bag = BAG[guid]
    if bag then
        return bag
    end
    bag = {}
    local q = CharDBQuery(string.format("SELECT `slot`, `entry`, `count` FROM `rw_junk_bag` WHERE `guid` = %d", guid))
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

-- As many slots as the regular bags: the backpack and every equipped bag.
local function capacity(player)
    local n = K.BACKPACK_SLOTS
    for slot = K.BAG_SLOT_FIRST, K.BAG_SLOT_LAST do
        local item = player:GetItemByPos(K.INVENTORY_SLOT_BAG_0, slot)
        if item then
            n = n + (item:GetBagSize() or 0)
        end
    end
    return n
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
        CharDBExecute(string.format("REPLACE INTO `rw_junk_bag` (`guid`, `slot`, `entry`, `count`) VALUES (%d, %d, %d, %d)",
            guid, slot, s.entry, s.count))
    else
        bag[slot] = nil
        CharDBExecute(string.format("DELETE FROM `rw_junk_bag` WHERE `guid` = %d AND `slot` = %d", guid, slot))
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

-- The journal: one row per Junk slot a move touches, written before it changes.
-- IN  a stack went into the Junk Bag: `item_guid` is the source stack's GUID low (the part a Lua
--     number holds exactly; the full ObjectGuid is a userdata and does not survive the DB),
--     before_* the slot's state and `have` the stack's count. At login, if the saved stack still
--     has at least that count, the removal never reached the character save and the slot is put
--     back (a shorter stack means a partial collect was saved: the stored part stays).
-- OUT a stack was taken out: before_* the slot, `moved` what AddItem put into the bags and
--     `have` the player's count of the entry before. At login, if the saved bags hold
--     have + moved, the save went through and the take is finished; otherwise the slot stays.
local function journal_write(player, op, item_guid, slot, before_entry, before_count, moved, have)
    CharDBExecute(string.format("INSERT INTO `rw_junk_bag_journal` (`guid`, `op`, `item_guid`,"
        .. " `slot`, `before_entry`, `before_count`, `moved`, `have`)"
        .. " VALUES (%d, '%s', %d, %d, %d, %d, %d, %d)",
        player:GetGUIDLow(), op, item_guid or 0, slot, before_entry or 0, before_count or 0,
        moved or 0, have or 0))
    JOURNAL[player:GetGUIDLow()] = true
end

local function journal_done(player)
    CharDBExecute(string.format("DELETE FROM `rw_junk_bag_journal` WHERE `guid` = %d", player:GetGUIDLow()))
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

-- An item in the carried bags by GUID low. Scans the backpack and the four equipped bags, where a
-- collected stack can come from.
local function find_item(player, guid_low)
    local function look(bag, slot)
        local item = player:GetItemByPos(bag, slot)
        if item and item:GetGUIDLow() == guid_low then
            return item
        end
    end
    for slot = 23, 38 do -- INVENTORY_SLOT_ITEM_START .. END - 1: the backpack
        local item = look(K.INVENTORY_SLOT_BAG_0, slot)
        if item then
            return item
        end
    end
    for bag_slot = K.BAG_SLOT_FIRST, K.BAG_SLOT_LAST do
        local bag = player:GetItemByPos(K.INVENTORY_SLOT_BAG_0, bag_slot)
        local size = bag and bag:GetBagSize() or 0
        for slot = 0, size - 1 do
            local item = look(bag_slot, slot)
            if item then
                return item
            end
        end
    end
end

-- Finishes or undoes the moves a crash left half-done, at login. Descending id, so several moves
-- on one slot end at the earliest before-state; each action is a set, so a crash here and a
-- second run end the same way.
local function reconcile(player)
    local guid = player:GetGUIDLow()
    local q = CharDBQuery(string.format("SELECT `id`, `op`, `item_guid`, `slot`, `before_entry`,"
        .. " `before_count`, `moved`, `have` FROM `rw_junk_bag_journal` WHERE `guid` = %d ORDER BY `id` DESC",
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
            local item = r.item_guid > 0 and find_item(player, r.item_guid) or nil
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
    CharDBExecute(string.format("DELETE FROM `rw_junk_bag_journal` WHERE `guid` = %d", guid))
    JOURNAL[guid], DIRTY[guid] = nil, nil
end

-- Puts up to `n` of `entry` in the Junk Bag by the stack rules: existing stacks first, then empty
-- slots within capacity. Returns how many went in. With `item_guid` every slot change is
-- journalled first (the caller saves and commits after the stack leaves the bags).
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
    local cap = capacity(player)
    for slot = 1, cap do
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

-- Takes up to `n` of `entry` out of the Junk Bag (the last slots first). Returns how many.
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
    -- After a swap to smaller bags the capacity can fall below a used slot: the window still shows
    -- up to the last used slot, so nothing stored is hidden (new items only go within capacity).
    local shown = math.max(capacity(player), slots[#slots] or 0)
    panel(player, "BAG\t" .. shown .. "\t" .. used(bag))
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

-- A red error line, as the stock bags give ("That bag is full."), through the UI layer.
local function err(player, text)
    panel(player, "ERR	" .. text)
end

-- The "sold for" line, worded as mod-junk-to-gold words it. The UI layer hides that module's own
-- line (it cannot tell a sale this script reverses from a real one) and shows this one instead, so
-- only real sales are reported and a kept item just lands in the Junk Bag, as loot lands in a bag.
local function sold_line(player, entry, n, price)
    local g, s, c = math.floor(price / 10000), math.floor(price / 100) % 100, price % 100
    local parts = {}
    if g > 0 then parts[#parts + 1] = g .. " gold" end
    if s > 0 then parts[#parts + 1] = s .. " silver" end
    if c > 0 or #parts == 0 then parts[#parts + 1] = c .. " copper" end
    local money = parts[1]
    if #parts == 2 then
        money = parts[1] .. " and " .. parts[2]
    elseif #parts == 3 then
        money = parts[1] .. ", " .. parts[2] .. " and " .. parts[3]
    end
    panel(player, string.format("SOLD	%s%s sold for %s.", link(entry), n > 1 and ("x" .. n) or "", money))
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
        -- The items are only in memory until the save, and the Junk Bag row is dropped after
        -- it: the journal finishes the take if a crash lands in between.
        journal_write(player, "OUT", 0, slot, entry, before, got, have)
        player:SaveToDB()
        s.count = s.count - got
        write_slot(player, bag, slot)
        journal_done(player)
        mark_dirty(player)
    end
    if got == 0 then
        err(player, "Inventory is full.") -- the game's own ERR_INV_FULL
    end
    return got
end

-- Moves a stack in the regular bags into the Junk Bag, as much as fits. The move is journalled;
-- the caller commits (saves the character, then drops the journal) once its batch is done.
local function collect_item(player, item)
    local entry, n = item:GetEntry(), item:GetCount()
    local stored = put(player, entry, n, item:GetGUIDLow())
    if stored > 0 then
        player:RemoveItem(item, stored)
    end
    return stored
end

-- Every grey item in the backpack and equipped bags that is not sellable, into the Junk Bag.
local function sweep(player)
    local moved = 0
    local function look(bag, slot)
        local item = player:GetItemByPos(bag, slot)
        local entry = item and item:GetEntry()
        if item and is_grey(entry) and not sellable(entry) and not quest_item(entry) then
            moved = moved + collect_item(player, item)
        end
    end
    for slot = 23, 38 do -- INVENTORY_SLOT_ITEM_START .. END - 1: the backpack
        look(K.INVENTORY_SLOT_BAG_0, slot)
    end
    for bag_slot = K.BAG_SLOT_FIRST, K.BAG_SLOT_LAST do
        local bag = player:GetItemByPos(K.INVENTORY_SLOT_BAG_0, bag_slot)
        local size = bag and bag:GetBagSize() or 0
        for slot = 0, size - 1 do
            look(bag_slot, slot)
        end
    end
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

-- A grey stack the player put in by hand (dragged onto the Junk Bag view).
local function put_by_hand(player, bag, slot)
    local b, s = server_pos(bag, slot)
    local item = b and player:GetItemByPos(b, s)
    if not item then
        return 0
    end
    if not is_grey(item:GetEntry()) then
        err(player, "Only grey items go in the Junk Bag.")
        return 0
    end
    if quest_item(item:GetEntry()) then
        err(player, "Quest items stay in your bags.")
        return 0
    end
    local stored = collect_item(player, item)
    if stored == 0 then
        err(player, "Your Junk Bag is full.")
    end
    journal_commit(player)
    return stored
end

-- Junk Bag slot to slot, as the regular bags do: into an empty slot, a merge of the same item by
-- the stack rules (what does not fit stays), or a swap.
local function move(player, from, to)
    local bag = bag_of(player)
    local a = bag[from]
    if not a or from == to or to < 1 or to > capacity(player) then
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

-- Sells a slot's stack to the selected vendor, as a right-click on a bag item at a vendor does.
-- No buyback: the stack is gone.
local function sell_slot(player, slot)
    local bag = bag_of(player)
    local s = bag[slot]
    if not s then
        return 0
    end
    local unit = player:GetSelection()
    local vendor = unit and unit.ToCreature and unit:ToCreature()
    if not vendor or (vendor:GetNPCFlags() % (2 * K.NPC_FLAG_VENDOR)) < K.NPC_FLAG_VENDOR
        or player:GetDistance(vendor) > K.VENDOR_REACH then
        err(player, "Talk to a vendor to sell from your Junk Bag.")
        return 0
    end
    local price = sell_price(s.entry) * s.count
    if price <= 0 then
        err(player, "The merchant doesn't want that item.")
        return 0
    end
    local entry, n = s.entry, s.count
    s.count = 0
    write_slot(player, bag, slot)
    player:ModifyMoney(price)
    return price
end

-- New items -------------------------------------------------------------------------------------

-- mod-junk-to-gold sold a stack that is not sellable: take the money back, keep the stack.
local function reverse(player, rec)
    local price = sell_price(rec.entry) * rec.loot
    if price > 0 then
        player:ModifyMoney(-price)
    end
    local stored = quest_item(rec.entry) and 0 or put(player, rec.entry, rec.stack, rec.guid_low)
    local rest = rec.stack - stored
    if rest > 0 then
        rest = rest - add_regular(player, rec.entry, rest)
    end
    if rest > 0 then
        -- The character holds the Junk Bag and bag copies now; save before the mail, or a crash
        -- would leave the mailed stack next to the restored one.
        journal_commit(player)
        -- The stack's own slot was just freed, so this is a safety net that should never run.
        SendMail("Junk Bag", "Your bags were full, so this came by mail.", player:GetGUIDLow(), 0,
            EV.MAIL_STATIONERY_DEFAULT, 0, 0, 0, rec.entry, rest)
    end
end

local function sell_self(player, item, rec)
    local n = math.min(rec.loot, item:GetCount())
    local price = sell_price(rec.entry) * n
    player:RemoveItem(item, n)
    if price > 0 then
        player:ModifyMoney(price)
    end
    sold_line(player, rec.entry, n, price)
end

local function settle(player)
    local guid = player:GetGUIDLow()
    local list = PENDING[guid]
    PENDING[guid] = nil
    if not list then
        return
    end
    for _, rec in pairs(list) do
        local sell = rec.loot > 0 and sellable(rec.entry)
        local item = player:GetItemByGUID(rec.guid)
        if item then
            if sell then
                sell_self(player, item, rec)
            elseif not quest_item(rec.entry) then
                collect_item(player, item)
            end
        elseif rec.loot > 0 and not sell then
            reverse(player, rec)
        elseif rec.loot > 0 then
            -- The module sold it, as it should; its own line is hidden, so report it here.
            sold_line(player, rec.entry, rec.loot, sell_price(rec.entry) * rec.loot)
        end
    end
    journal_commit(player)
end

local function note(player, item)
    local guid = player:GetGUIDLow()
    local list = PENDING[guid]
    if not list then
        list = {}
        PENDING[guid] = list
        later(player, settle)
    end
    local key = item:GetGUIDLow()
    local rec = list[key]
    if not rec then
        rec = { guid = item:GetGUID(), guid_low = item:GetGUIDLow(), entry = item:GetEntry(), stack = 0, loot = 0 }
        list[key] = rec
    end
    rec.stack = item:GetCount()
    local max = item:GetMaxStackCount()
    if max and max > 0 then
        STACK[rec.entry] = max
    end
    return rec
end

local function wanted(player, item)
    return player and item and not is_bot(player) and not SUPPRESS[player:GetGUIDLow()]
        and is_grey(item:GetEntry())
end

local function on_store_new_item(_, player, item, _)
    if wanted(player, item) then
        note(player, item)
    end
end

local function on_loot_item(_, player, item, n)
    if wanted(player, item) then
        local rec = note(player, item)
        rec.loot = rec.loot + (n or 0)
    end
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
    if verb == "HELLO" then
        send_bag(sender)
    elseif verb == "TAKE" then
        local slot = math.floor(tonumber(f[2]) or 0)
        later(sender, function(p)
            withdraw(p, slot)
            send_bag(p)
        end)
    elseif verb == "COLLECT" then
        later(sender, function(p)
            local n = sweep(p)
            panel(p, "MSG\t" .. (n > 0 and (n .. " items went into your Junk Bag.") or "Nothing to collect."))
            send_bag(p)
        end)
    elseif verb == "PUT" then
        local bag, slot = math.floor(tonumber(f[2]) or -1), math.floor(tonumber(f[3]) or 0)
        later(sender, function(p)
            put_by_hand(p, bag, slot)
            send_bag(p)
        end)
    elseif verb == "MOVE" then
        local from, to = math.floor(tonumber(f[2]) or 0), math.floor(tonumber(f[3]) or 0)
        later(sender, function(p)
            move(p, from, to)
            send_bag(p)
        end)
    elseif verb == "SELL" then
        local slot = math.floor(tonumber(f[2]) or 0)
        later(sender, function(p)
            sell_slot(p, slot)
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
    if words[1] ~= "junk" then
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
            say(p, got .. " items taken out of your Junk Bag.")
        end)
    elseif words[2] == "collect" then
        later(player, function(p)
            say(p, sweep(p) .. " items went into your Junk Bag.")
        end)
    else
        local bag = bag_of(player)
        say(player, string.format("%d of %d slots used. `.junk take <slot|all>`, `.junk collect`.",
            used(bag), capacity(player)))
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

-- Alchemy and the console read the Junk Bag through this.
RustWrathJunkBag = {
    count = count, -- (player, entry) -> how many of entry the Junk Bag holds
    take = function(player, entry, n) -- (player, entry, n) -> how many it took out (<= n)
        return take(player, entry, n)
    end,
    sellable = sellable, alchemy_use = alchemy_use, capacity = capacity, tunables = K,
}

log("loaded")
