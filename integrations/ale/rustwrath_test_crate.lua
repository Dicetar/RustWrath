--[=[
RustWrath: test crates. ALE (Eluna) Lua, live: no core rebuild, no restart.

Owner idea, 2026-12-05: carry test items in a crate that takes one bag slot, opens like a bag,
and lets you test anything on any character without clogging its bags. Test-only by the owner's
choice: everything a crate gives is a test item that vanishes on a timer.

The crate: item 860000 "Test Crate" (created and loaded live through the rw_native bridge). Each
crate is its own store, kept in the characters DB under the crate's item GUID. The RustWrath
client opens its window (`crates/benilla-app/assets/ui/TestCrate.xml`) when a crate is used; the
window talks to this script over addon whispers to oneself under the prefix RWCRATE.
- Taking an item out makes a real item in your bags with the stored enchants.
- Dragging a test item onto the window puts it back (a real item of yours is refused).

Test items: every crate and every item taken out of one is soulbound and tracked
(`rustwrath_test_items`), and is destroyed when its time runs out, wherever it is: bags, worn,
bank, keyring. A crate's time is its kit's (30 minutes by default); an item put back keeps its own
time. A sweep runs every 15 s and at login. A stackable item is not taken out while you carry the
same item, so a test stack never merges into a real one.

The test dummy: every crate holds a Test Dummy item (860001) in its first slot. Using it places
a dummy (creature 820000, from the seeded pool) in front of you, at your level with 1,000,000
health; using it again moves it, and it vanishes with the item. It takes real damage (procs and
the combat hub see the hits) but cannot die, never fights back, and heals to full 5 s after the
last hit. One dummy per character.

Commands (GM rank 1 or more):
  .testkit                      lists the kits
  .testkit <kit> [minutes]      gives a crate holding that kit
  .testkit all [minutes]        one crate per kit
  .testkit clear                destroys every test item and crate of yours now
  .testcrate <item>[x<count>][:<enchant>[:<enchant>[:<enchant>]]] ... [<minutes>m]
                                a crate holding the items you name (enchants go in the PERM,
                                TEMP and BONUS slots, as the random enchants do)
Minutes: 1 to 1440, default 30.

Kits: stats, procs, armour (the T6/T7 enchants on base items) and alchemy. The alchemy kit holds
every vessel, two reagents of each essence and the catalysts, and while its crate lasts its
holder brews as a master with no lab or fire near (`rustwrath_test_alchemist`, asked by
rustwrath_alchemy.lua): `.testkit alchemy`, then `.alch`.
]=]

local CRATE = 860000
local CRATE_DISPLAY = 8928 -- "Sealed Crate"
local DEFAULT_MINUTES, MAX_MINUTES = 30, 1440
local MAX_ITEMS = 64
local SWEEP_MS = 15000
local PREFIX = "RWCRATE"
local ENCHANT_SLOTS = { 0, 1, 5 } -- PERM, TEMP, BONUS: the random enchants' slots
local KIND_ITEM, KIND_CRATE = 0, 1

local DUMMY_ITEM = 860001
local DUMMY_ITEM_DISPLAY = 7918 -- "Target Dummy"'s icon
local DUMMY_ITEM_SPELL = 18282 -- stock "Dummy Spell": gives the item a use; the script stops the cast
local DUMMY = 820000 -- the first seeded pool creature (integrations/sql/DUMMY_POOLS.md)
local DUMMY_DISPLAY = 3019 -- the Training Dummy model
local DUMMY_HEALTH = 1000000
local DUMMY_RESET_MS = 5000
local DUMMY_FACTION = 7 -- neutral: attackable, never aggressive
local TEMPSUMMON_TIMED_DESPAWN = 3

local PLAYER_EVENT_ON_LOGIN = 3
local PLAYER_EVENT_ON_COMMAND = 42
local ADDON_EVENT_ON_MESSAGE = 30
local CHAT_MSG_WHISPER = 7
local ITEM_EVENT_ON_USE = 2
local CREATURE_EVENT_ON_ENTER_COMBAT = 1
local CREATURE_EVENT_ON_AIUPDATE = 7
local CREATURE_EVENT_ON_DAMAGE_TAKEN = 9
local CREATURE_EVENT_ON_PRE_COMBAT = 10
local CREATURE_EVENT_ON_MOVE_IN_LOS = 27

local TAG = "|cff66ccff[Test crate]|r "

local function log(text)
    PrintInfo("[rustwrath_test_crate] " .. text)
end

local function say(player, text)
    player:SendBroadcastMessage(TAG .. text)
end

local function now()
    return os.time()
end

-- Kits ----------------------------------------------------------------------------------------

-- Base items: Thin Cloth Armor (chest, any class), Mood Ring, Shortsword (one-hand).
local CHEST, RING, SWORD = 2121, 7338, 2131

local function on(entry, perm)
    return { entry = entry, count = 1, ench = { perm or 0, 0, 0 } }
end

local KITS = {
    { key = "stats", label = "T6/T7 stat enchants", items = {
        on(CHEST, 100610), on(CHEST, 100611), on(CHEST, 100612), on(CHEST, 100613),
        on(CHEST, 100614), on(CHEST, 100615), on(CHEST, 100616), on(CHEST, 100617) } },
    { key = "procs", label = "T7 weapon procs", items = {
        on(SWORD, 100621), on(SWORD, 100623), on(SWORD, 100625), on(SWORD, 100627),
        on(SWORD, 100629), on(SWORD, 100631), on(SWORD, 100655) } },
    { key = "armour", label = "T7 armour enchants", items = {
        on(CHEST, 100633), on(CHEST, 100635), on(RING, 100637), on(CHEST, 100639),
        on(CHEST, 100641), on(CHEST, 100643), on(CHEST, 100645), on(CHEST, 100647),
        on(CHEST, 100649), on(CHEST, 100651), on(CHEST, 100653), on(CHEST, 100657) } },
}

-- The alchemy kit: everything a pot needs, read from the alchemy data when the kit is asked for
-- (rustwrath_alchemy_data.lua, which may load after this file): every vessel, two reagents of
-- each essence and the catalysts, a stack of each. While its crate lasts, the character also
-- brews as a master with no lab or fire near (`rustwrath_test_alchemist`, which the alchemy
-- script asks), so a character with no profession can try it anywhere. Window: `.alch`.
local ALCHEMY_LABEL = "Alchemy brewing"
local ALCHEMY_STACK = 20
local ALCHEMY_REAGENTS_PER_ESSENCE = 2

-- The most of `entry` one stack holds, at most `want` (a count past it would make loose stacks
-- the crate does not track).
local function stack_of(entry, want)
    local q = WorldDBQuery("SELECT `stackable` FROM `item_template` WHERE `entry` = " .. entry)
    if not q then
        return nil
    end
    local n = q:GetInt32(0)
    if n < 0 then
        return want
    end
    return math.max(1, math.min(want, n))
end

local function alchemy_items()
    local data = RUSTWRATH_ALCHEMY_DATA
    if type(data) ~= "table" then
        return nil
    end
    local items = {}
    local function add(entry)
        local count = stack_of(entry, ALCHEMY_STACK)
        -- An item the world does not have (a new catalyst not made yet) is left out.
        if count and #items + 1 < MAX_ITEMS then
            items[#items + 1] = { entry = entry, count = count, ench = { 0, 0, 0 } }
        end
    end
    for _, base in ipairs(data.bases or {}) do
        add(base.item)
    end
    -- Reagents in entry order, so the kit is the same every time.
    local entries = {}
    for entry in pairs(data.reagents or {}) do
        entries[#entries + 1] = entry
    end
    table.sort(entries)
    local taken = {}
    for _, entry in ipairs(entries) do
        local main = data.reagents[entry].main
        if main and (taken[main] or 0) < ALCHEMY_REAGENTS_PER_ESSENCE then
            taken[main] = (taken[main] or 0) + 1
            add(entry)
        end
    end
    for _, catalyst in ipairs(data.catalysts or {}) do
        add(catalyst.entry)
    end
    return items
end

KITS[#KITS + 1] = { key = "alchemy", label = ALCHEMY_LABEL, build = alchemy_items,
    note = "Type .alch to open the cauldron. While the crate lasts you brew as a master, with no lab or fire near." }

-- A kit's items: fixed, or built when asked for; nil when it cannot be built now.
local function kit_items(kit)
    if kit.build then
        return kit.build()
    end
    return kit.items
end

local KIT = {}
for _, kit in ipairs(KITS) do
    KIT[kit.key] = kit
end
KIT.armor = KIT.armour

-- Storage -------------------------------------------------------------------------------------

local function ensure_tables()
    CharDBQuery([[CREATE TABLE IF NOT EXISTS `rustwrath_test_items` (
        `item_guid` INT UNSIGNED NOT NULL, `owner` INT UNSIGNED NOT NULL,
        `expires` INT UNSIGNED NOT NULL, `kind` TINYINT UNSIGNED NOT NULL DEFAULT 0,
        `label` VARCHAR(64) NOT NULL DEFAULT '',
        PRIMARY KEY (`item_guid`), KEY `owner` (`owner`), KEY `expires` (`expires`))]])
    CharDBQuery([[CREATE TABLE IF NOT EXISTS `rustwrath_test_crate` (
        `crate_guid` INT UNSIGNED NOT NULL, `slot` SMALLINT UNSIGNED NOT NULL,
        `owner` INT UNSIGNED NOT NULL, `entry` INT UNSIGNED NOT NULL,
        `count` INT UNSIGNED NOT NULL DEFAULT 1, `ench_perm` INT UNSIGNED NOT NULL DEFAULT 0,
        `ench_temp` INT UNSIGNED NOT NULL DEFAULT 0, `ench_bonus` INT UNSIGNED NOT NULL DEFAULT 0,
        `expires` INT UNSIGNED NOT NULL, PRIMARY KEY (`crate_guid`, `slot`))]])
end

-- Characters that have (or had, this server run) test items: only they are swept at login.
local OWNERS = {}

local function track(player, item, expires, kind, label)
    OWNERS[player:GetGUIDLow()] = true
    CharDBQuery(string.format("REPLACE INTO `rustwrath_test_items` (`item_guid`, `owner`, `expires`, `kind`, `label`)"
        .. " VALUES (%d, %d, %d, %d, '%s')", item:GetGUIDLow(), player:GetGUIDLow(), expires, kind,
        (label or ""):sub(1, 64):gsub("'", "''")))
end

local function tracked(item_guid)
    local q = CharDBQuery("SELECT `owner`, `expires`, `kind`, `label` FROM `rustwrath_test_items` WHERE `item_guid` = "
        .. item_guid)
    if q then
        return { owner = q:GetUInt32(0), expires = q:GetUInt32(1), kind = q:GetUInt32(2), label = q:GetString(3) }
    end
end

local function untrack(item_guid)
    CharDBQuery("DELETE FROM `rustwrath_test_items` WHERE `item_guid` = " .. item_guid)
    CharDBQuery("DELETE FROM `rustwrath_test_crate` WHERE `crate_guid` = " .. item_guid)
end

local function contents(crate_guid)
    local list = {}
    local q = CharDBQuery(string.format("SELECT `slot`, `entry`, `count`, `ench_perm`, `ench_temp`, `ench_bonus`, `expires`"
        .. " FROM `rustwrath_test_crate` WHERE `crate_guid` = %d AND `expires` > %d ORDER BY `slot`", crate_guid, now()))
    if q then
        repeat
            list[#list + 1] = { slot = q:GetUInt32(0), entry = q:GetUInt32(1), count = q:GetUInt32(2),
                ench = { q:GetUInt32(3), q:GetUInt32(4), q:GetUInt32(5) }, expires = q:GetUInt32(6) }
        until not q:NextRow()
    end
    return list
end

local function store(crate_guid, owner, slot, entry, count, ench, expires)
    CharDBQuery(string.format("REPLACE INTO `rustwrath_test_crate` (`crate_guid`, `slot`, `owner`, `entry`, `count`,"
        .. " `ench_perm`, `ench_temp`, `ench_bonus`, `expires`) VALUES (%d, %d, %d, %d, %d, %d, %d, %d, %d)",
        crate_guid, slot, owner, entry, count, ench[1], ench[2], ench[3], expires))
end

local function free_slot(crate_guid)
    local used = {}
    for _, row in ipairs(contents(crate_guid)) do
        used[row.slot] = true
    end
    for slot = 1, MAX_ITEMS do
        if not used[slot] then
            return slot
        end
    end
end

-- Items ---------------------------------------------------------------------------------------

local function item_by_guid(player, low)
    return player:GetItemByGUID(GetItemGUID(low))
end

-- The player's crate with this item GUID, and its tracking row, or nil.
local function crate_of(player, crate_guid)
    local crate = item_by_guid(player, crate_guid)
    if not crate or crate:GetEntry() ~= CRATE then
        return nil
    end
    local row = tracked(crate_guid)
    if not row or row.kind ~= KIND_CRATE or row.owner ~= player:GetGUIDLow() then
        return nil
    end
    return crate, row
end

local function destroy(player, item)
    player:RemoveItem(item, item:GetCount())
end

-- Destroys every expired test item and crate of this player (or all of them with `all`).
local function sweep_player(player, all)
    local sql = "SELECT `item_guid`, `kind` FROM `rustwrath_test_items` WHERE `owner` = " .. player:GetGUIDLow()
    if not all then
        sql = sql .. " AND `expires` <= " .. now()
    end
    local q = CharDBQuery(sql)
    local gone = 0
    if q then
        local rows = {}
        repeat
            rows[#rows + 1] = q:GetUInt32(0)
        until not q:NextRow()
        for _, low in ipairs(rows) do
            local item = item_by_guid(player, low)
            if item then
                destroy(player, item)
                gone = gone + 1
            end
            untrack(low)
        end
    end
    return gone
end

-- One query per sweep, not one per player: BridgeLab keeps ~1500 playerbots online. An expired
-- item of someone offline keeps its row until their login sweep.
local function sweep()
    local t = now()
    CharDBQuery("DELETE FROM `rustwrath_test_crate` WHERE `expires` <= " .. t)
    local q = CharDBQuery("SELECT `item_guid`, `owner` FROM `rustwrath_test_items` WHERE `expires` <= " .. t)
    if not q then
        return
    end
    local rows = {}
    repeat
        rows[#rows + 1] = { q:GetUInt32(0), q:GetUInt32(1) }
    until not q:NextRow()
    local gone = {}
    for _, row in ipairs(rows) do
        local low, owner = row[1], row[2]
        local player = GetPlayerByGUID(GetPlayerGUID(owner))
        if player then
            local item = item_by_guid(player, low)
            if item then
                destroy(player, item)
                gone[player] = (gone[player] or 0) + 1
            end
            untrack(low)
        end
    end
    for player, n in pairs(gone) do
        say(player, n == 1 and "A test item vanished: its time ran out."
            or string.format("%d test items vanished: their time ran out.", n))
    end
end

-- The window ----------------------------------------------------------------------------------
-- Addon whispers to oneself under PREFIX, TAB-separated. Positions are the core's: bag 255 with
-- slots 0-18 (worn) or 23-38 (backpack), bags 19-22 with slots from 0.
-- Client to server:
--   HELLO                         this client has the window
--   LIST <crate>                  send the crate's contents
--   TAKE <crate> <slot>           take one stored item out into the bags
--   TAKEALL <crate>               take out everything that fits
--   PUT <crate> <bag> <slot>      put the test item at that position into the crate
-- Server to client:
--   CRATE <crate> <seconds left> <show 0/1> <label>   a listing starts (show 1: open the window)
--   ITEM <crate> <slot> <entry> <count> <seconds left> then, for the PERM, TEMP and BONUS slots,
--        <enchant id> <enchant name>
--   END <crate>                                        the listing is complete
--   RESULT <ok 0/1> <text>
-- The server stays authoritative: every field is checked again here.

local WINDOW = {}

local function panel(player, line)
    player:SendAddonMessage(PREFIX, line, CHAT_MSG_WHISPER, player)
end

local function enchant_name(id)
    if id == 0 then
        return ""
    end
    if type(RUSTWRATH_ENCHANT_NAME) == "function" then
        return tostring(RUSTWRATH_ENCHANT_NAME(id)):sub(1, 40)
    end
    return "enchant " .. id
end

local function send_listing(player, crate_guid, show)
    local row = tracked(crate_guid)
    if not row then
        return
    end
    panel(player, table.concat({ "CRATE", crate_guid, math.max(0, row.expires - now()), show and 1 or 0,
        (row.label or ""):sub(1, 60) }, "\t"))
    for _, item in ipairs(contents(crate_guid)) do
        local fields = { "ITEM", crate_guid, item.slot, item.entry, item.count, math.max(0, item.expires - now()) }
        for i = 1, 3 do
            fields[#fields + 1] = item.ench[i]
            fields[#fields + 1] = enchant_name(item.ench[i])
        end
        panel(player, table.concat(fields, "\t"))
    end
    panel(player, "END\t" .. crate_guid)
end

local function result(player, ok, text)
    panel(player, "RESULT\t" .. (ok and 1 or 0) .. "\t" .. text:sub(1, 200))
end

-- ALE's ItemTemplate has no stack size, so the world DB is asked (once per entry).
local STACKS = {}
local function stackable(entry)
    if STACKS[entry] == nil then
        local q = WorldDBQuery("SELECT `stackable` FROM `item_template` WHERE `entry` = " .. entry)
        local n = q and q:GetInt32(0) or 1
        STACKS[entry] = n > 1 or n < 0 -- -1: no limit; 0 loads as 1
    end
    return STACKS[entry]
end

-- Takes one stored item out. Returns ok, text.
local function take(player, crate_guid, slot)
    local _, row = crate_of(player, crate_guid)
    if not row then
        return false, "That crate is not yours, or its time ran out."
    end
    local stored
    for _, item in ipairs(contents(crate_guid)) do
        if item.slot == slot then
            stored = item
        end
    end
    if not stored then
        return false, "That item is no longer in the crate."
    end
    if stackable(stored.entry) and player:GetItemCount(stored.entry, true) > 0 then
        return false, "You already carry that item; a test stack would merge into it."
    end
    -- The store row goes first: if anything below fails, the item is lost, never doubled.
    CharDBQuery(string.format("DELETE FROM `rustwrath_test_crate` WHERE `crate_guid` = %d AND `slot` = %d",
        crate_guid, slot))
    local item = player:AddItem(stored.entry, stored.count)
    if not item then
        store(crate_guid, player:GetGUIDLow(), slot, stored.entry, stored.count, stored.ench, stored.expires)
        return false, "No room in your bags."
    end
    for i, eslot in ipairs(ENCHANT_SLOTS) do
        if stored.ench[i] ~= 0 then
            item:SetEnchantment(stored.ench[i], eslot)
        end
    end
    item:SetBinding(true)
    track(player, item, stored.expires, KIND_ITEM)
    return true, "Taken out: " .. (item:GetItemLink() or ("item " .. stored.entry)) .. "."
end

local function put(player, crate_guid, bag, slot)
    local _, row = crate_of(player, crate_guid)
    if not row then
        return false, "That crate is not yours, or its time ran out."
    end
    local item = player:GetItemByPos(bag, slot)
    if not item then
        return false, "That item is no longer there."
    end
    if item:GetEntry() == CRATE then
        return false, "A crate does not go into a crate."
    end
    local low = item:GetGUIDLow()
    local mine = tracked(low)
    if not mine or mine.kind ~= KIND_ITEM or mine.owner ~= player:GetGUIDLow() then
        return false, "Only test items go into a test crate; that one is yours to keep."
    end
    local at = free_slot(crate_guid)
    if not at then
        return false, "The crate is full."
    end
    local ench = {}
    for i, eslot in ipairs(ENCHANT_SLOTS) do
        ench[i] = item:GetEnchantmentId(eslot) or 0
    end
    local entry, count = item:GetEntry(), item:GetCount()
    -- The item goes first: if anything below fails, it is lost, never doubled.
    destroy(player, item)
    CharDBQuery("DELETE FROM `rustwrath_test_items` WHERE `item_guid` = " .. low)
    store(crate_guid, player:GetGUIDLow(), at, entry, count, ench, mine.expires)
    return true, "Put back."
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
    if msg_type ~= CHAT_MSG_WHISPER or not target or not sender
        or target:GetGUIDLow() ~= sender:GetGUIDLow() then
        return false
    end
    WINDOW[sender:GetGUIDLow()] = true
    local f = split(msg or "")
    local verb, crate_guid = f[1], tonumber(f[2])
    if verb == "LIST" and crate_guid then
        send_listing(sender, crate_guid, false)
    elseif verb == "TAKE" and crate_guid and tonumber(f[3]) then
        local ok, text = take(sender, crate_guid, tonumber(f[3]))
        result(sender, ok, text)
        send_listing(sender, crate_guid, false)
    elseif verb == "TAKEALL" and crate_guid then
        local taken, why = 0, nil
        for _, item in ipairs(contents(crate_guid)) do
            local ok, text = take(sender, crate_guid, item.slot)
            if ok then
                taken = taken + 1
            else
                why = why or text
            end
        end
        result(sender, why == nil, string.format("Took out %d item%s.%s", taken, taken == 1 and "" or "s",
            why and (" " .. why) or ""))
        send_listing(sender, crate_guid, false)
    elseif verb == "PUT" and crate_guid and tonumber(f[3]) and tonumber(f[4]) then
        local ok, text = put(sender, crate_guid, tonumber(f[3]), tonumber(f[4]))
        result(sender, ok, text)
        send_listing(sender, crate_guid, false)
    end
    return false
end

-- The test dummy ------------------------------------------------------------------------------

local DUMMY_OF = {} -- player low GUID -> the placed dummy's GUID
local IDLE = {} -- dummy low GUID -> ms since the last hit

local function placed_dummy(player)
    local guid = DUMMY_OF[player:GetGUIDLow()]
    if not guid then
        return nil
    end
    local map = player:GetMap()
    local dummy = map and map:GetWorldObject(guid)
    if dummy and dummy:GetEntry() == DUMMY then
        return dummy
    end
end

local function remove_dummy(player)
    local dummy = placed_dummy(player)
    if dummy then
        IDLE[dummy:GetGUIDLow()] = nil
        dummy:DespawnOrUnsummon(0)
    end
    DUMMY_OF[player:GetGUIDLow()] = nil
end

local function place_dummy(player, item)
    local row = tracked(item:GetGUIDLow())
    if not row or row.owner ~= player:GetGUIDLow() then
        say(player, "That dummy is not a test item of yours.")
        return
    end
    local left = row.expires - now()
    if left <= 0 then
        return
    end
    remove_dummy(player)
    local x, y, z = player:GetRelativePoint(3, 0)
    local dummy = player:SpawnCreature(DUMMY, x, y, z, player:GetO() + math.pi, TEMPSUMMON_TIMED_DESPAWN, left * 1000)
    if not dummy then
        say(player, "The dummy cannot be placed here.")
        return
    end
    dummy:SetDisplayId(DUMMY_DISPLAY)
    dummy:SetFaction(DUMMY_FACTION)
    dummy:SetNPCFlags(0)
    dummy:SetLevel(player:GetLevel())
    dummy:SetMaxHealth(DUMMY_HEALTH)
    dummy:SetHealth(DUMMY_HEALTH)
    dummy:SetRooted(true)
    DUMMY_OF[player:GetGUIDLow()] = dummy:GetGUID()
    IDLE[dummy:GetGUIDLow()] = 0
    say(player, string.format("Test dummy placed: level %d, %d health. It cannot die, never fights back,"
        .. " and heals to full %d s after the last hit.", player:GetLevel(), DUMMY_HEALTH, DUMMY_RESET_MS / 1000))
end

-- The dummy's AI: these replace ScriptedAI's for entry DUMMY, so it never chases or swings.
local function dummy_damage_taken(_, dummy, _, damage)
    IDLE[dummy:GetGUIDLow()] = 0
    local hp = dummy:GetHealth()
    if damage >= hp then
        return true, math.max(0, hp - 1)
    end
    return true
end

local function dummy_update(_, dummy, diff)
    local low = dummy:GetGUIDLow()
    local idle = (IDLE[low] or 0) + diff
    IDLE[low] = idle
    if idle >= DUMMY_RESET_MS and (dummy:IsInCombat() or dummy:GetHealth() < dummy:GetMaxHealth()) then
        dummy:ClearInCombat()
        dummy:SetHealth(dummy:GetMaxHealth())
        dummy:RemoveAllAuras()
        dummy:SetRooted(true)
    end
    return true
end

local function stop_normal_action()
    return true
end

-- Giving crates -------------------------------------------------------------------------------

local function give_crate(player, label, items, minutes)
    local crate = player:AddItem(CRATE, 1)
    if not crate then
        return nil, "No bag space for a crate (it takes one slot)."
    end
    crate:SetBinding(true)
    local expires = now() + minutes * 60
    track(player, crate, expires, KIND_CRATE, label)
    local guid = crate:GetGUIDLow()
    -- Slot 1 is always the test dummy.
    store(guid, player:GetGUIDLow(), 1, DUMMY_ITEM, 1, { 0, 0, 0 }, expires)
    for i, item in ipairs(items) do
        if i + 1 > MAX_ITEMS then
            break
        end
        store(guid, player:GetGUIDLow(), i + 1, item.entry, item.count or 1, item.ench, expires)
    end
    if WINDOW[player:GetGUIDLow()] then
        send_listing(player, guid, true)
    end
    return guid
end

local function minutes_from(text)
    local m = tonumber(text)
    if not m then
        return nil
    end
    return math.max(1, math.min(MAX_MINUTES, math.floor(m)))
end

-- `<item>[x<count>][:<enchant>[:<enchant>[:<enchant>]]]`
local function parse_item(token)
    local entry, rest = token:match("^(%d+)(.*)$")
    entry = tonumber(entry)
    if not entry or not GetItemTemplate(entry) then
        return nil
    end
    local count = tonumber(rest:match("^x(%d+)")) or 1
    local ench = { 0, 0, 0 }
    local i = 0
    for id in rest:gmatch(":(%d+)") do
        i = i + 1
        if i <= 3 then
            ench[i] = tonumber(id)
        end
    end
    return { entry = entry, count = math.max(1, math.min(count, 1000)), ench = ench }
end

local function kit_list()
    local names = {}
    for _, kit in ipairs(KITS) do
        local items = kit_items(kit)
        names[#names + 1] = items and string.format("%s (%d items)", kit.key, #items)
            or (kit.key .. " (not available now)")
    end
    return table.concat(names, ", ")
end

-- For the alchemy script: this character holds an alchemy kit's crate whose time has not run
-- out, so they brew as a master with no station near. Asked on every window action; the answer
-- is kept for a few seconds per character.
local ALCHEMIST = {}
local ALCHEMIST_KEEP_SECONDS = 5
function rustwrath_test_alchemist(player)
    local guid = player:GetGUIDLow()
    local kept = ALCHEMIST[guid]
    if kept and kept.at + ALCHEMIST_KEEP_SECONDS > now() then
        return kept.yes
    end
    local q = CharDBQuery(string.format("SELECT 1 FROM `rustwrath_test_items` WHERE `owner` = %d AND `kind` = %d"
        .. " AND `label` = '%s' AND `expires` > %d LIMIT 1", guid, KIND_CRATE, ALCHEMY_LABEL, now()))
    local yes = q ~= nil
    ALCHEMIST[guid] = { at = now(), yes = yes }
    return yes
end

local function on_command(_, player, command)
    if not player then
        return
    end
    local text = tostring(command)
    local word, args = text:match("^(%S+)%s*(.*)$")
    word = word and word:lower()
    if word ~= "testkit" and word ~= "testcrate" then
        return
    end
    if player:GetGMRank() < 1 then
        return
    end
    local tokens = {}
    for token in args:gmatch("%S+") do
        tokens[#tokens + 1] = token
    end
    if word == "testcrate" then
        local items, minutes = {}, DEFAULT_MINUTES
        for _, token in ipairs(tokens) do
            local m = token:match("^(%d+)m$")
            if m then
                minutes = minutes_from(m)
            else
                local item = parse_item(token)
                if not item then
                    say(player, "Unknown item: " .. token)
                    return false
                end
                items[#items + 1] = item
            end
        end
        if #items == 0 then
            say(player, "Usage: .testcrate <item>[x<count>][:<enchant>...] ... [<minutes>m]")
            return false
        end
        local guid, why = give_crate(player, "Test items", items, minutes)
        say(player, guid and string.format("A crate of %d item%s, for %d minutes.", #items,
            #items == 1 and "" or "s", minutes) or why)
        return false
    end
    local key = (tokens[1] or ""):lower()
    if key == "" or key == "list" then
        say(player, "Kits: " .. kit_list() .. ". Usage: .testkit <kit>|all [minutes], .testkit clear")
        return false
    end
    if key == "clear" then
        remove_dummy(player)
        local gone = sweep_player(player, true)
        say(player, string.format("Cleared %d test item%s and crates.", gone, gone == 1 and "" or "s"))
        return false
    end
    local minutes = minutes_from(tokens[2]) or DEFAULT_MINUTES
    local kits = key == "all" and KITS or { KIT[key] }
    if not kits[1] then
        say(player, "No kit called " .. key .. ". Kits: " .. kit_list() .. ".")
        return false
    end
    for _, kit in ipairs(kits) do
        local items = kit_items(kit)
        local guid, why
        if items then
            guid, why = give_crate(player, kit.label, items, minutes)
        else
            why = kit.label .. ": not available now (its script is not loaded)."
        end
        say(player, guid and string.format("%s: a crate for %d minutes.%s", kit.label, minutes,
            kit.note and (" " .. kit.note) or "") or why)
        -- A fresh alchemy crate counts at once, not after the kept answer runs out.
        if guid and kit.label == ALCHEMY_LABEL then
            ALCHEMIST[player:GetGUIDLow()] = nil
        end
        if not guid and items then
            break
        end
    end
    return false
end

-- The items and the dummy creature ------------------------------------------------------------

-- Inserts the item row if it is missing and loads it live through the rw_native bridge.
local function ensure_item(entry, insert)
    if not WorldDBQuery("SELECT 1 FROM `item_template` WHERE `entry` = " .. entry) then
        WorldDBQuery(insert)
    end
    if GetItemTemplate(entry) then
        return true
    end
    if type(rw_native_apply) ~= "function" then
        return nil, "the rw_native bridge is not loaded"
    end
    local ok, why = rw_native_apply("item_template", entry)
    if not ok then
        return nil, tostring(why)
    end
    return true
end

local function ensure_items()
    local ok, why = ensure_item(CRATE, string.format("INSERT INTO `item_template` (`entry`, `class`, `subclass`,"
        .. " `SoundOverrideSubclass`, `name`, `displayid`, `Quality`, `BuyCount`, `InventoryType`, `AllowableClass`,"
        .. " `AllowableRace`, `ItemLevel`, `maxcount`, `stackable`, `bonding`, `description`, `Material`)"
        .. " VALUES (%d, 15, 0, -1, 'Test Crate', %d, 7, 1, 0, -1, -1, 1, 0, 1, 1,"
        .. " 'Holds test items. Use it to open. It and its items vanish when their time runs out.', 4)",
        CRATE, CRATE_DISPLAY))
    if not ok then
        return nil, "the crate item " .. CRATE .. ": " .. tostring(why)
    end
    -- The usable pool items' shape (consumable "Other", stack 1, never used up).
    ok, why = ensure_item(DUMMY_ITEM, string.format("INSERT INTO `item_template` (`entry`, `class`, `subclass`,"
        .. " `SoundOverrideSubclass`, `name`, `displayid`, `Quality`, `BuyCount`, `InventoryType`, `AllowableClass`,"
        .. " `AllowableRace`, `ItemLevel`, `maxcount`, `stackable`, `bonding`, `description`, `Material`,"
        .. " `spellid_1`, `spelltrigger_1`, `spellcharges_1`, `spellcooldown_1`, `spellcategory_1`,"
        .. " `spellcategorycooldown_1`)"
        .. " VALUES (%d, 0, 8, -1, 'Test Dummy', %d, 7, 1, 0, -1, -1, 1, 0, 1, 1,"
        .. " 'Places a training dummy in front of you. Use it again to move it.', 3, %d, 0, 0, -1, 0, -1)",
        DUMMY_ITEM, DUMMY_ITEM_DISPLAY, DUMMY_ITEM_SPELL))
    if not ok then
        return nil, "the dummy item " .. DUMMY_ITEM .. ": " .. tostring(why)
    end
    return true
end

-- The pool creature's row becomes the dummy's; the row reloads live. What the row cannot carry
-- once loaded (the model) is set on each spawn, with faction, level and health.
local function ensure_dummy_creature()
    local q = WorldDBQuery("SELECT `name` FROM `creature_template` WHERE `entry` = " .. DUMMY)
    if not q then
        return nil, "no creature_template row " .. DUMMY
    end
    if q:GetString(0) ~= "Test Dummy" then
        WorldDBQuery(string.format("UPDATE `creature_template` SET `name` = 'Test Dummy', `subname` = 'RustWrath test',"
            .. " `faction` = %d, `npcflag` = 0, `minlevel` = 80, `maxlevel` = 80, `type` = 9, `unit_flags` = 0,"
            .. " `flags_extra` = %d, `RegenHealth` = 0, `AIName` = '', `ScriptName` = '' WHERE `entry` = %d",
            DUMMY_FACTION, 0x40 + 0x40000, DUMMY)) -- no XP, no weapon skill gains
        RunCommand("reload creature_template " .. DUMMY)
    end
    return true
end

local function ensure()
    ensure_tables()
    local ok, why = ensure_items()
    if not ok then
        log("not live: " .. tostring(why))
        return
    end
    local dummy_ok, dummy_why = ensure_dummy_creature()
    if dummy_ok then
        RegisterItemEvent(DUMMY_ITEM, ITEM_EVENT_ON_USE, function(_, player, item)
            local ok2, err = pcall(place_dummy, player, item)
            if not ok2 then
                log("placing a dummy failed: " .. tostring(err))
            end
            return false -- no cast: the item's spell only makes it usable
        end)
        RegisterCreatureEvent(DUMMY, CREATURE_EVENT_ON_DAMAGE_TAKEN, dummy_damage_taken)
        RegisterCreatureEvent(DUMMY, CREATURE_EVENT_ON_AIUPDATE, dummy_update)
        RegisterCreatureEvent(DUMMY, CREATURE_EVENT_ON_ENTER_COMBAT, stop_normal_action)
        RegisterCreatureEvent(DUMMY, CREATURE_EVENT_ON_PRE_COMBAT, stop_normal_action)
        RegisterCreatureEvent(DUMMY, CREATURE_EVENT_ON_MOVE_IN_LOS, stop_normal_action)
    else
        log("the test dummy is not live: " .. tostring(dummy_why))
    end
    RegisterPlayerEvent(PLAYER_EVENT_ON_COMMAND, on_command)
    RegisterServerEvent(ADDON_EVENT_ON_MESSAGE, on_addon)
    local q = CharDBQuery("SELECT DISTINCT `owner` FROM `rustwrath_test_items`")
    if q then
        repeat
            OWNERS[q:GetUInt32(0)] = true
        until not q:NextRow()
    end
    RegisterPlayerEvent(PLAYER_EVENT_ON_LOGIN, function(_, player)
        WINDOW[player:GetGUIDLow()] = nil
        if not OWNERS[player:GetGUIDLow()] then
            return
        end
        local ok2, gone = pcall(sweep_player, player)
        if ok2 and gone > 0 then
            say(player, string.format("%d test item%s vanished while you were away.", gone, gone == 1 and "" or "s"))
        end
    end)
    CreateLuaEvent(sweep, SWEEP_MS, 0)
    log(string.format("live: crate item %d, dummy item %d (creature %d%s), %d kits (%s)", CRATE, DUMMY_ITEM, DUMMY,
        dummy_ok and "" or ", not live", #KITS, kit_list()))
end

CreateLuaEvent(ensure, 1000, 1)
