--[=[
RustWrath: weapon movesets. ALE (Eluna) Lua, live: no core rebuild, no restart.

Design: docs/superpowers/specs/2026-12-09-weapon-movesets-design.md.

Every melee weapon carries a Souls moveset type (an Elden Ring moveset the client has a kit for)
and optional move picks per attack slot. Both live in the characters DB table `rw_weapon_traits`,
keyed by the item guid, so they follow the item through bags, bank, mail, trade and auctions.

Which type a weapon gets (`pick_type`):
- fixed groups (dagger, 1h axe, 2h axe, 1h mace, held off-hand items) always get their one type
  (a 1h mace named flail/morningstar is the Flail);
- crafted weapons, and white and green ones otherwise, roll at random from the group;
- blue and up are fixed per item entry: a name keyword, else the attack speed, else the entry id.
Crafted weapons roll when made, looted ones when looted, anything else the first time this script
sees it without a row (login, equip, store). A row is never rolled again.

The Moveset Stone (item 861000, made and loaded live through the rw_native bridge): using it, or
`.moveset`, opens a menu: the hand, the type from the weapon's group, then a move per slot. Confirm
uses up one stone. It drops from elite and promoted creatures and is sold by the weapon merchants
(every spawned weapon merchant: `creature.zoneId` is unset in this DB, so no city filter).

The Greater Moveset Stone (item 861001) comes only from combining five Moveset Stones
(rustwrath_stone_combine.lua). Its type list is every type, whatever the weapon's group; the
weapon keeps its group, so its skill stays valid. Weapons only, no held off-hand items.

The client gets `RWROW weapon_traits <guid> moveset=<key> moves=<slot>:<move>,...` (and any field
another script adds through `rw_weapon_traits_extra_fields`) at login for everything the player
holds, on a roll, an equip and a stone change.

`moveset = ''` is a row another system keeps on a non-weapon (the weapon-skills stones): it is
never rolled over and the client draws no moveset for it.

Globals for other scripts (the weapon-skills session uses the same table):
  rw_weapon_group(item)                    the item's group key, or nil
  rw_weapon_traits(guid)                   the item's row as a table, or nil
  rw_weapon_traits_send(player, item)      resend the item's row to the player
  rw_weapon_traits_extra_fields[name] = function(guid) return { {key, value}, ... } end
  rw_weapon_traits_on_roll[name] = function(player, item, row, origin) end  -- before the INSERT
]=]

local M = {}

local STONE = 861000 -- "Moveset Stone"
local STONE_DISPLAY = 6851 -- a rough grey gem
local STONE_SPELL = 18282 -- stock "Dummy Spell": gives the item a use; the script stops the cast
local STONE_PRICE = 500000 -- 50 gold at a vendor
-- Not sellable: elites drop it (all dungeon trash is elite), and a sell price would make it a gold farm.
local STONE_TEXT = "Changes how a wielded weapon swings, and which moves it uses. Five combine into a Greater Moveset Stone."
local GREATER = 861001 -- "Greater Moveset Stone"
local GREATER_DISPLAY = 37755 -- a Nexus Crystal
local GREATER_TEXT = "Gives a wielded weapon any moveset, even one of another kind of weapon."
local MENU_ID = 920710
local NPC_TEXT = 1

local DROP_ELITE = 0.03
local DROP_PROMOTED = 0.10 -- a promoted creature's; its escorts count as ordinary creatures

local EV = {
    LOGIN = 3, LOGOUT = 4, KILL_CREATURE = 7, EQUIP = 29, LOOT_ITEM = 32, COMMAND = 42,
    CREATE_ITEM = 52, STORE_NEW_ITEM = 53, ITEM_ON_USE = 2, GOSSIP_SELECT = 2,
}
local ITEM_CLASS_WEAPON, ITEM_CLASS_ARMOR = 2, 4
local INVTYPE_HOLDABLE = 23
local SLOT_MAIN, SLOT_OFF = 15, 16
local ORIGIN_RANDOM, ORIGIN_FIXED, ORIGIN_STONE = 0, 1, 2
local QUALITY_RARE = 3

local function log(text)
    PrintInfo("[weapon movesets] " .. text)
end

-- The types: key -> shown name. Keys are the client's kit names (`scripts/combat-movesets.csv`).
M.NAMES = {
    ["longsword"] = "Longsword", ["rapier"] = "Rapier", ["curved-sword"] = "Curved Sword",
    ["uchigatana"] = "Uchigatana", ["claymore"] = "Claymore", ["greatsword"] = "Greatsword",
    ["heavy-thrusting-sword"] = "Heavy Thrusting Sword", ["curved-greatsword"] = "Curved Greatsword",
    ["short-spear"] = "Short Spear", ["great-spear"] = "Great Spear", ["halberd"] = "Halberd",
    ["twinblade"] = "Twinblade", ["reaper"] = "Reaper", ["great-hammer"] = "Great Hammer",
    ["colossal-weapon"] = "Colossal Weapon", ["fist"] = "Fist", ["claw"] = "Claw",
    ["dagger"] = "Dagger", ["battle-axe"] = "Battle Axe", ["greataxe"] = "Greataxe",
    ["club"] = "Club", ["flail"] = "Flail", ["torch"] = "Torch",
    ["light-greatsword"] = "Light Greatsword",
}

-- The groups. `fixed`: one type, never random (a keyword may still pick another of its list).
M.GROUPS = {
    ["blades-1h"] = { "longsword", "rapier", "curved-sword", "uchigatana", "light-greatsword" },
    ["blades-2h"] = { "claymore", "greatsword", "heavy-thrusting-sword", "curved-greatsword", "light-greatsword" },
    ["poles"] = { "short-spear", "great-spear", "halberd", "twinblade", "reaper" },
    ["blunt-2h"] = { "great-hammer", "colossal-weapon" },
    ["fists"] = { "fist", "claw" },
    ["dagger"] = { "dagger", fixed = true },
    ["axe-1h"] = { "battle-axe", fixed = true },
    ["axe-2h"] = { "greataxe", fixed = true },
    ["mace-1h"] = { "club", "flail", fixed = true },
    ["held-offhand"] = { "torch", fixed = true },
}

-- Weapon subclass (Item.dbc) -> group.
local SUBCLASS_GROUP = {
    [7] = "blades-1h", [11] = "blades-1h",
    [8] = "blades-2h", [12] = "blades-2h",
    [6] = "poles", [17] = "poles", [10] = "poles",
    [5] = "blunt-2h", [13] = "fists",
    [15] = "dagger", [0] = "axe-1h", [1] = "axe-2h", [4] = "mace-1h",
}
local STAFF = 10

-- Name keywords, first match wins; each names the type it gives per group.
local KEYWORDS = {
    { { "scythe", "reaper", "sickle" }, { ["poles"] = "reaper" } },
    { { "twinblade", "double-bladed", "double bladed" }, { ["poles"] = "twinblade" } },
    { { "halberd", "glaive", "poleaxe", "bardiche", "voulge", "partisan" }, { ["poles"] = "halberd" } },
    { { "pike", "lance" }, { ["poles"] = "great-spear" } },
    { { "spear", "javelin" }, { ["poles"] = "short-spear" } },
    { { "rapier", "epee", "foil" }, { ["blades-1h"] = "rapier", ["blades-2h"] = "heavy-thrusting-sword" } },
    { { "estoc" }, { ["blades-1h"] = "rapier", ["blades-2h"] = "heavy-thrusting-sword" } },
    { { "katana", "uchigatana" }, { ["blades-1h"] = "uchigatana", ["blades-2h"] = "curved-greatsword" } },
    { { "scimitar", "sabre", "saber", "cutlass", "shamshir", "falchion", "tulwar" },
        { ["blades-1h"] = "curved-sword", ["blades-2h"] = "curved-greatsword" } },
    { { "claymore" }, { ["blades-2h"] = "claymore" } },
    { { "zweihander", "colossal" }, { ["blades-2h"] = "greatsword", ["blunt-2h"] = "colossal-weapon" } },
    { { "longsword", "broadsword" }, { ["blades-1h"] = "longsword", ["blades-2h"] = "claymore" } },
    { { "maul", "sledge", "warhammer" }, { ["blunt-2h"] = "great-hammer" } },
    { { "pillar", "totem", "giant" }, { ["blunt-2h"] = "colossal-weapon" } },
    { { "claw", "talon", "ripper" }, { ["fists"] = "claw" } },
    { { "flail", "morningstar", "morning star" }, { ["mace-1h"] = "flail" } },
}

-- Attack speed bands (ms, inclusive upper bounds), fast to slow; the last type takes the rest.
local SPEED = {
    ["blades-1h"] = { { 1700, "rapier" }, { 2100, "curved-sword" }, { 2500, "uchigatana" }, { nil, "longsword" } },
    ["blades-2h"] = { { 3000, "heavy-thrusting-sword" }, { 3300, "curved-greatsword" }, { 3600, "claymore" },
        { nil, "greatsword" } },
    ["poles"] = { { 3000, "short-spear" }, { 3300, "twinblade" }, { 3600, "halberd" }, { nil, "great-spear" } },
    ["blunt-2h"] = { { 3500, "great-hammer" }, { nil, "colossal-weapon" } },
    ["fists"] = { { 2000, "claw" }, { nil, "fist" } },
}

-- The stone's slots: {move name, shown name, pool}. Jump attacks, the guard counter and the
-- left-hand/paired chains are the type's own.
local LIGHT_POOL = { "Light1", "Light2", "Light3", "Light4", "Light5", "Light6", "RunLight", "RollAttack",
    "BackstepAttack", "CrouchAttack" }
local HEAVY_POOL = { "Heavy1", "Heavy2" }
local RUN_HEAVY_POOL = { "RunHeavy", "Heavy1", "Heavy2" }
M.SLOTS = {
    { "Light1", "Light 1", LIGHT_POOL }, { "Light2", "Light 2", LIGHT_POOL }, { "Light3", "Light 3", LIGHT_POOL },
    { "Light4", "Light 4", LIGHT_POOL }, { "Light5", "Light 5", LIGHT_POOL }, { "Light6", "Light 6", LIGHT_POOL },
    { "RunLight", "Running light", LIGHT_POOL }, { "RollAttack", "Roll attack", LIGHT_POOL },
    { "BackstepAttack", "Backstep attack", LIGHT_POOL }, { "CrouchAttack", "Crouch attack", LIGHT_POOL },
    { "Heavy1", "Heavy 1", HEAVY_POOL, heavy = true }, { "Heavy2", "Heavy 2", HEAVY_POOL, heavy = true },
    { "RunHeavy", "Running heavy", RUN_HEAVY_POOL, heavy = true },
}
local MOVE_NAMES = {
    Light1 = "Light 1", Light2 = "Light 2", Light3 = "Light 3", Light4 = "Light 4", Light5 = "Light 5",
    Light6 = "Light 6", RunLight = "Running light", RollAttack = "Roll attack", BackstepAttack = "Backstep attack",
    CrouchAttack = "Crouch attack", Heavy1 = "Heavy 1", Heavy2 = "Heavy 2", RunHeavy = "Running heavy",
}

-- Rules ----------------------------------------------------------------------------------------

local function has(list, value)
    for _, v in ipairs(list) do
        if v == value then
            return true
        end
    end
    return false
end

local function keyword_type(group, name)
    local lower = string.lower(name or "")
    for _, rule in ipairs(KEYWORDS) do
        local give = rule[2][group]
        if give then
            for _, word in ipairs(rule[1]) do
                -- At the start of a word: "Spiked" is no pike, "Balanced" no lance.
                if string.find(lower, "%f[%a]" .. string.gsub(word, "%-", "%%-")) then
                    return give
                end
            end
        end
    end
    return nil
end

-- The types a roll or the stone may give this item: the group, the Reaper only for a scythe name.
function M.pool(group, name)
    local types = M.GROUPS[group]
    if not types then
        return {}
    end
    local scythe = keyword_type(group, name) == "reaper"
    local out = {}
    for _, key in ipairs(types) do
        if key ~= "reaper" or scythe then
            out[#out + 1] = key
        end
    end
    return out
end

-- Every type, by shown name: what a Greater Moveset Stone offers.
M.ALL = {}
for key in pairs(M.NAMES) do
    M.ALL[#M.ALL + 1] = key
end
table.sort(M.ALL, function(a, b) return M.NAMES[a] < M.NAMES[b] end)

-- The type for an item, and whether it is random (ORIGIN_RANDOM) or fixed by the item.
function M.pick_type(group, name, delay, entry, quality, crafted, random)
    local types = M.GROUPS[group]
    if not types then
        return nil
    end
    random = random or math.random
    local word = keyword_type(group, name)
    if types.fixed then
        return word or types[1], ORIGIN_FIXED
    end
    local pool = M.pool(group, name)
    if crafted or (quality or 0) < QUALITY_RARE then
        return pool[random(#pool)], ORIGIN_RANDOM
    end
    if word then
        return word, ORIGIN_FIXED
    end
    local bands = SPEED[group]
    if bands and delay and delay > 0 then
        for _, band in ipairs(bands) do
            if band[1] == nil or delay <= band[1] then
                return band[2], ORIGIN_FIXED
            end
        end
    end
    return pool[(entry or 0) % #pool + 1], ORIGIN_FIXED
end

-- Picks string <-> table: "Light2:Light4,Heavy1:Heavy2".
function M.parse_moves(text)
    local out = {}
    for slot, move in string.gmatch(text or "", "(%w+):(%w+)") do
        out[slot] = move
    end
    return out
end

function M.format_moves(picks)
    local parts = {}
    for _, slot in ipairs(M.SLOTS) do
        local move = picks[slot[1]]
        if move and move ~= slot[1] then
            parts[#parts + 1] = slot[1] .. ":" .. move
        end
    end
    return table.concat(parts, ",")
end

-- The item's group key, or nil.
function M.group(item)
    if not item then
        return nil
    end
    local class, subclass = item:GetClass(), item:GetSubClass()
    if class == ITEM_CLASS_WEAPON then
        return SUBCLASS_GROUP[subclass]
    end
    if class == ITEM_CLASS_ARMOR and subclass == 0 and item:GetInventoryType() == INVTYPE_HOLDABLE then
        return "held-offhand"
    end
    return nil
end

-- Storage --------------------------------------------------------------------------------------

local CACHE = {} -- guid -> row
local DELAYS = {} -- entry -> delay ms

local function ensure_table()
    CharDBQuery("CREATE TABLE IF NOT EXISTS `rw_weapon_traits` ("
        .. "`item_guid` int unsigned NOT NULL,"
        .. "`moveset` varchar(32) NOT NULL DEFAULT '',"
        .. "`moves` varchar(255) NOT NULL DEFAULT '',"
        .. "`origin` tinyint unsigned NOT NULL DEFAULT 0,"
        .. "`skill` smallint unsigned NOT NULL DEFAULT 0,"
        .. "`attunement` tinyint unsigned NOT NULL DEFAULT 0,"
        .. "PRIMARY KEY (`item_guid`)"
        .. ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='RustWrath: per-item weapon traits'")
    -- A table made before these columns existed gets them.
    for _, col in ipairs({ { "skill", "smallint" }, { "attunement", "tinyint" } }) do
        local q = CharDBQuery("SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE()"
            .. " AND TABLE_NAME = 'rw_weapon_traits' AND COLUMN_NAME = '" .. col[1] .. "'")
        if not q then
            CharDBQuery("ALTER TABLE `rw_weapon_traits` ADD COLUMN `" .. col[1] .. "` " .. col[2]
                .. " unsigned NOT NULL DEFAULT 0")
        end
    end
    -- Rows of items that no longer exist. An item made since its owner was last saved has no
    -- `item_instance` row yet either; its guid is above every saved one, so only rows below the
    -- highest saved guid go (a live reload must not drop a new weapon's roll).
    CharDBExecute("DELETE t FROM `rw_weapon_traits` t LEFT JOIN `item_instance` i ON i.`guid` = t.`item_guid`"
        .. " WHERE i.`guid` IS NULL AND t.`item_guid` < (SELECT m FROM (SELECT MAX(`guid`) AS m FROM"
        .. " `item_instance`) AS saved)")
end

local function row_from(q)
    return {
        item_guid = q:GetUInt32(0), moveset = q:GetString(1), moves = q:GetString(2),
        origin = q:GetUInt32(3), skill = q:GetUInt32(4), attunement = q:GetUInt32(5),
    }
end

local COLUMNS = "t.`item_guid`, t.`moveset`, t.`moves`, t.`origin`, t.`skill`, t.`attunement`"

local function load_player(player)
    local q = CharDBQuery("SELECT " .. COLUMNS .. " FROM `rw_weapon_traits` t JOIN `item_instance` i"
        .. " ON i.`guid` = t.`item_guid` WHERE i.`owner_guid` = " .. player:GetGUIDLow())
    if q then
        repeat
            local row = row_from(q)
            CACHE[row.item_guid] = row
        until not q:NextRow()
    end
end

function M.row(guid)
    if not guid or guid == 0 then
        return nil
    end
    local row = CACHE[guid]
    if row then
        return row
    end
    local q = CharDBQuery("SELECT " .. COLUMNS .. " FROM `rw_weapon_traits` t WHERE t.`item_guid` = " .. guid)
    if q then
        row = row_from(q)
        CACHE[guid] = row
    end
    return row
end

local function delay_of(entry)
    if DELAYS[entry] == nil then
        local q = WorldDBQuery("SELECT `delay` FROM `item_template` WHERE `entry` = " .. entry)
        DELAYS[entry] = q and q:GetUInt32(0) or 0
    end
    return DELAYS[entry]
end

local function sql_text(text)
    return "'" .. string.gsub(text or "", "[^%w%-:,]", "") .. "'"
end

local function save(row)
    CharDBExecute(string.format("REPLACE INTO `rw_weapon_traits` (`item_guid`, `moveset`, `moves`, `origin`,"
        .. " `skill`, `attunement`) VALUES (%d, %s, %s, %d, %d, %d)", row.item_guid, sql_text(row.moveset),
        sql_text(row.moves), row.origin, row.skill or 0, row.attunement or 0))
    CACHE[row.item_guid] = row
end

-- Rows to the client ---------------------------------------------------------------------------

rw_weapon_traits_extra_fields = rw_weapon_traits_extra_fields or {}
rw_weapon_traits_on_roll = rw_weapon_traits_on_roll or {}

local function send_row(player, row)
    if type(rw_native_send_row) ~= "function" or not row then
        return
    end
    local fields = { { "moveset", row.moveset or "" }, { "moves", row.moves or "" } }
    if (row.skill or 0) ~= 0 then
        fields[#fields + 1] = { "skill", row.skill }
    end
    if (row.attunement or 0) ~= 0 then
        fields[#fields + 1] = { "attunement", row.attunement }
    end
    for name, extra in pairs(rw_weapon_traits_extra_fields) do
        local ok, more = pcall(extra, row.item_guid)
        if ok and type(more) == "table" then
            for _, field in ipairs(more) do
                fields[#fields + 1] = field
            end
        elseif not ok then
            log("extra fields " .. tostring(name) .. " failed: " .. tostring(more))
        end
    end
    rw_native_send_row(player, "weapon_traits", row.item_guid, fields)
end

-- Rolls ----------------------------------------------------------------------------------------

-- The item's row, rolled now when it has none and is a weapon of a group.
function M.ensure(player, item, crafted)
    if not item then
        return nil
    end
    local row = M.row(item:GetGUIDLow())
    if row then
        return row
    end
    return M.roll(player, item, crafted)
end

-- A new roll for a weapon of a group, saved over any row it had; nil for anything else.
function M.roll(player, item, crafted)
    local guid = item:GetGUIDLow()
    local group = M.group(item)
    if not group then
        return nil
    end
    local entry = item:GetEntry()
    local key, origin = M.pick_type(group, item:GetName(), delay_of(entry), entry, item:GetQuality(), crafted)
    if not key then
        return nil
    end
    row = { item_guid = guid, moveset = key, moves = "", origin = origin, skill = 0, attunement = 0 }
    for name, hook in pairs(rw_weapon_traits_on_roll) do
        local ok, err = pcall(hook, player, item, row, origin)
        if not ok then
            log("on-roll hook " .. tostring(name) .. " failed: " .. tostring(err))
        end
    end
    row.item_guid = guid
    save(row)
    return row
end

local function ensure_and_send(player, item, crafted)
    local row = M.ensure(player, item, crafted)
    if row then
        send_row(player, row)
    end
end

-- Guids rolled by the store-new-item event. The core stores a crafted item (and fires that
-- event) before it fires the create-item one, so a craft finds its store roll here and rolls
-- again as crafted.
local FRESH, FRESH_COUNT = {}, 0

local function on_store(player, item)
    local had = item and M.row(item:GetGUIDLow())
    ensure_and_send(player, item, false)
    if item and not had then
        if FRESH_COUNT > 1000 then
            FRESH, FRESH_COUNT = {}, 0
        end
        FRESH[item:GetGUIDLow()] = true
        FRESH_COUNT = FRESH_COUNT + 1
    end
end

local function on_create(player, item)
    if not item then
        return
    end
    local guid = item:GetGUIDLow()
    local row = CACHE[guid]
    local fresh = FRESH[guid] and row and row.origin ~= ORIGIN_STONE
    FRESH[guid] = nil
    if fresh then
        -- Rolled again from scratch (the on-roll hooks too); the save replaces the store roll.
        local again = M.roll(player, item, true)
        if again then
            send_row(player, again)
        end
        return
    end
    ensure_and_send(player, item, true)
end

-- Everything the player holds: worn, backpack, bags, bank, bank bags.
local function each_item(player, fn)
    local function at(bag, slot)
        local item = player:GetItemByPos(bag, slot)
        if item then
            fn(item)
        end
    end
    for slot = 0, 38 do
        at(255, slot)
    end
    for slot = 39, 66 do
        at(255, slot)
    end
    for _, range in ipairs({ { 19, 22 }, { 67, 73 } }) do
        for bag = range[1], range[2] do
            local b = player:GetItemByPos(255, bag)
            if b and b:IsBag() then
                for slot = 0, b:GetBagSize() - 1 do
                    at(bag, slot)
                end
            end
        end
    end
end

function M.login(player)
    load_player(player)
    each_item(player, function(item)
        local row = M.ensure(player, item, false)
        if row then
            send_row(player, row)
        end
    end)
end

-- The stone ------------------------------------------------------------------------------------

local PENDING = {} -- player guid -> { hand, item_guid, group, name, staff, moveset, picks, greater }
local GREATER_OPEN = {} -- player guid -> true while the open menu is a Greater Moveset Stone's

local S_HAND, S_TYPE, S_SLOTS, S_SLOT, S_MOVE, S_CONFIRM, S_CANCEL, S_COMBINE = 1, 2, 3, 4, 5, 6, 7, 8

local function hand_item(player, hand)
    return player:GetItemByPos(255, hand)
end

local function say(player, text)
    player:SendBroadcastMessage("|cffd0a060Moveset Stone:|r " .. text)
end

-- The types the open stone offers this weapon.
local function offered(p)
    return p.greater and M.ALL or M.pool(p.group, p.name)
end

-- Whether a stone may change this item: a Greater one takes weapons only.
local function takes(item, greater)
    local group = M.group(item)
    return group ~= nil and not (greater and group == "held-offhand")
end

local function show_hands(player, greater)
    player:GossipClearMenu()
    local any = false
    for _, hand in ipairs({ { SLOT_MAIN, "Main hand" }, { SLOT_OFF, "Off hand" } }) do
        local item = hand_item(player, hand[1])
        local row = item and takes(item, greater) and M.ensure(player, item, false)
        if row and row.moveset ~= "" then
            any = true
            player:GossipMenuAddItem(3, string.format("%s: %s (%s)", hand[2], item:GetName(),
                M.NAMES[row.moveset] or row.moveset), S_HAND, hand[1])
        end
    end
    if not any then
        say(player, "wield the weapon you want to change first.")
    end
    local combine = not greater and type(RUSTWRATH_STONE_COMBINE) == "table" and RUSTWRATH_STONE_COMBINE
    if not any and not combine then
        player:GossipComplete()
        return
    end
    if combine then
        player:GossipMenuAddItem(3, combine.label(player, STONE), S_COMBINE, 0)
    end
    player:GossipMenuAddItem(0, "Close", S_CANCEL, 0)
    player:GossipSendMenu(NPC_TEXT, player, MENU_ID)
end

local function show_types(player, p)
    player:GossipClearMenu()
    for i, key in ipairs(offered(p)) do
        player:GossipMenuAddItem(3, (key == p.moveset and "> " or "") .. M.NAMES[key], S_TYPE, i)
    end
    player:GossipMenuAddItem(0, "Cancel", S_CANCEL, 0)
    player:GossipSendMenu(NPC_TEXT, player, MENU_ID)
end

local function show_slots(player, p)
    player:GossipClearMenu()
    player:GossipMenuAddItem(3, "Type: " .. M.NAMES[p.moveset] .. " (change)", S_SLOTS, 0)
    for i, slot in ipairs(M.SLOTS) do
        if not (slot.heavy and p.staff) then
            local move = p.picks[slot[1]] or slot[1]
            player:GossipMenuAddItem(4, string.format("%s: %s", slot[2], MOVE_NAMES[move] or move), S_SLOT, i)
        end
    end
    player:GossipMenuAddItem(6, string.format("Confirm (uses one %sMoveset Stone)", p.greater and "Greater " or ""),
        S_CONFIRM, 0)
    player:GossipMenuAddItem(0, "Cancel", S_CANCEL, 0)
    player:GossipSendMenu(NPC_TEXT, player, MENU_ID)
end

local function show_moves(player, p, slot_index)
    local slot = M.SLOTS[slot_index]
    p.slot = slot_index
    player:GossipClearMenu()
    for i, move in ipairs(slot[3]) do
        local current = (p.picks[slot[1]] or slot[1]) == move
        player:GossipMenuAddItem(4, (current and "> " or "") .. (MOVE_NAMES[move] or move), S_MOVE, i)
    end
    player:GossipMenuAddItem(0, "Back", S_SLOTS, 1)
    player:GossipSendMenu(NPC_TEXT, player, MENU_ID)
end

-- `greater`: opened by a Greater Moveset Stone.
function M.open(player, greater)
    PENDING[player:GetGUIDLow()] = nil
    GREATER_OPEN[player:GetGUIDLow()] = greater and true or nil
    show_hands(player, greater)
end

local function confirm(player, p)
    local item = hand_item(player, p.hand)
    if not item or item:GetGUIDLow() ~= p.item_guid then
        say(player, "the weapon is no longer in that hand; nothing changed.")
        return
    end
    local stone = p.greater and GREATER or STONE
    if not player:HasItem(stone, 1) then
        say(player, string.format("you have no %sMoveset Stone.", p.greater and "Greater " or ""))
        return
    end
    local row = M.ensure(player, item, false)
    if not row then
        return
    end
    if row.moveset == p.moveset and row.moves == M.format_moves(p.picks) then
        say(player, "you changed nothing; the stone is kept.")
        return
    end
    player:RemoveItem(stone, 1)
    row.moveset = p.moveset
    row.moves = M.format_moves(p.picks)
    row.origin = ORIGIN_STONE
    save(row)
    send_row(player, row)
    local type_name = M.NAMES[row.moveset] or row.moveset
    say(player, string.format("%s now swings as %s %s%s.", item:GetName(),
        type_name:find("^[AEIOUaeiou]") and "an" or "a", type_name,
        row.moves ~= "" and " with your chosen moves" or ""))
end

function M.select(player, sender, intid)
    local pguid = player:GetGUIDLow()
    local p = PENDING[pguid]
    if sender == S_CANCEL then
        PENDING[pguid] = nil
        player:GossipComplete()
        return
    end
    if sender == S_COMBINE then
        PENDING[pguid] = nil
        if type(RUSTWRATH_STONE_COMBINE) == "table" then
            RUSTWRATH_STONE_COMBINE.open(player, STONE)
        else
            player:GossipComplete()
        end
        return
    end
    if sender == S_HAND then
        local greater = GREATER_OPEN[pguid]
        local item = (intid == SLOT_MAIN or intid == SLOT_OFF) and hand_item(player, intid) or nil
        local row = item and takes(item, greater) and M.ensure(player, item, false)
        if not row or row.moveset == "" then
            say(player, "there is no weapon in that hand.")
            player:GossipComplete()
            return
        end
        p = {
            hand = intid, item_guid = item:GetGUIDLow(), group = M.group(item), name = item:GetName(),
            staff = item:GetClass() == ITEM_CLASS_WEAPON and item:GetSubClass() == STAFF,
            moveset = row.moveset, picks = M.parse_moves(row.moves), greater = greater,
        }
        PENDING[pguid] = p
        show_slots(player, p)
        return
    end
    if not p then
        player:GossipComplete()
        return
    end
    if sender == S_SLOTS then
        if intid == 0 then
            show_types(player, p)
        else
            show_slots(player, p)
        end
    elseif sender == S_TYPE then
        local key = offered(p)[intid]
        if key and key ~= p.moveset then
            p.moveset = key
            p.picks = {}
        end
        show_slots(player, p)
    elseif sender == S_SLOT then
        show_moves(player, p, intid)
    elseif sender == S_MOVE then
        local slot = M.SLOTS[p.slot or 0]
        local move = slot and slot[3][intid]
        if move then
            p.picks[slot[1]] = move ~= slot[1] and move or nil
        end
        show_slots(player, p)
    elseif sender == S_CONFIRM then
        PENDING[pguid] = nil
        player:GossipComplete()
        confirm(player, p)
    end
end

-- The stone item, its drops and vendors --------------------------------------------------------

local function ensure_stone()
    if not WorldDBQuery("SELECT 1 FROM `item_template` WHERE `entry` = " .. STONE) then
        WorldDBQuery(string.format("INSERT INTO `item_template` (`entry`, `class`, `subclass`,"
            .. " `SoundOverrideSubclass`, `name`, `displayid`, `Quality`, `BuyCount`, `BuyPrice`, `SellPrice`,"
            .. " `InventoryType`, `AllowableClass`, `AllowableRace`, `ItemLevel`, `maxcount`, `stackable`,"
            .. " `bonding`, `description`, `Material`, `spellid_1`, `spelltrigger_1`, `spellcharges_1`,"
            .. " `spellcooldown_1`, `spellcategory_1`, `spellcategorycooldown_1`)"
            .. " VALUES (%d, 0, 8, -1, 'Moveset Stone', %d, 3, 1, %d, %d, 0, -1, -1, 1, 0, 20, 0,"
            .. " '%s', 4, %d, 0, 0, -1, 0, -1)",
            STONE, STONE_DISPLAY, STONE_PRICE, 0, STONE_TEXT, STONE_SPELL))
    else
        -- A row from an earlier version of this script gets the current text, loaded live below.
        local q = WorldDBQuery("SELECT `description`, `SellPrice` FROM `item_template` WHERE `entry` = " .. STONE)
        if q and (q:GetString(0) ~= STONE_TEXT or q:GetUInt32(1) ~= 0) then
            WorldDBQuery(string.format("UPDATE `item_template` SET `description` = '%s', `SellPrice` = 0 WHERE `entry` = %d",
                STONE_TEXT, STONE))
            if type(rw_native_apply) == "function" then
                local ok, why = rw_native_apply("item_template", STONE)
                if not ok then
                    return nil, tostring(why)
                end
            end
            return true
        end
    end
    if GetItemTemplate(STONE) then
        return true
    end
    if type(rw_native_apply) ~= "function" then
        return nil, "the rw_native bridge is not loaded"
    end
    local ok, why = rw_native_apply("item_template", STONE)
    if not ok then
        return nil, tostring(why)
    end
    return true
end

-- The Greater Moveset Stone: no vendor, no drop, no price.
local function ensure_greater()
    if not WorldDBQuery("SELECT 1 FROM `item_template` WHERE `entry` = " .. GREATER) then
        WorldDBQuery(string.format("INSERT INTO `item_template` (`entry`, `class`, `subclass`,"
            .. " `SoundOverrideSubclass`, `name`, `displayid`, `Quality`, `BuyCount`, `BuyPrice`, `SellPrice`,"
            .. " `InventoryType`, `AllowableClass`, `AllowableRace`, `ItemLevel`, `maxcount`, `stackable`,"
            .. " `bonding`, `description`, `Material`, `spellid_1`, `spelltrigger_1`, `spellcharges_1`,"
            .. " `spellcooldown_1`, `spellcategory_1`, `spellcategorycooldown_1`)"
            .. " VALUES (%d, 0, 8, -1, 'Greater Moveset Stone', %d, 4, 1, 0, 0, 0, -1, -1, 1, 0, 20, 0,"
            .. " '%s', 4, %d, 0, 0, -1, 0, -1)", GREATER, GREATER_DISPLAY, GREATER_TEXT, STONE_SPELL))
    end
    if GetItemTemplate(GREATER) then
        return true
    end
    if type(rw_native_apply) ~= "function" then
        return nil, "the rw_native bridge is not loaded"
    end
    local ok, why = rw_native_apply("item_template", GREATER)
    if not ok then
        return nil, tostring(why)
    end
    return true
end

local function stock_vendors()
    local q = WorldDBQuery("SELECT DISTINCT ct.`entry` FROM `creature_template` ct JOIN `creature` c"
        .. " ON c.`id1` = ct.`entry` WHERE ct.`subname` LIKE '%Weapon%' AND (ct.`npcflag` & 128) <> 0")
    local n = 0
    if q then
        repeat
            local entry = q:GetUInt32(0)
            -- Removed first, so a script reload does not list it twice (both write npc_vendor).
            VendorRemoveItem(entry, STONE)
            AddVendorItem(entry, STONE, 0, 0, 0)
            n = n + 1
        until not q:NextRow()
    end
    return n
end

local function on_kill(_, player, killed)
    if not killed then
        return
    end
    local chance = 0
    if killed.IsElite and killed:IsElite() then
        chance = DROP_ELITE
    end
    local B = RUSTWRATH_SOULS_BOSSES
    if B then
        local ck = tostring(killed:GetGUID())
        local p = B.promoted and B.promoted[ck]
        local s = not p and type(B.killed) == "function" and B.killed(ck)
        local tier = p and p.tier or s and s.promoted
        if tier and tier ~= "minion" then
            chance = DROP_PROMOTED
        end
    end
    if chance > 0 and math.random() < chance then
        if player:AddItem(STONE, 1) then
            say(player, "you found a Moveset Stone.")
        else
            say(player, "a Moveset Stone dropped, but your bags are full.")
        end
    end
end

-- Globals --------------------------------------------------------------------------------------

function rw_weapon_group(item)
    return M.group(item)
end

function rw_weapon_traits(guid)
    return M.row(guid)
end

function rw_weapon_traits_send(player, item)
    if item then
        send_row(player, M.row(item:GetGUIDLow()))
    end
end

M.STONE = STONE
M.GREATER = GREATER
M.MENU_ID = MENU_ID
RUSTWRATH_WEAPON_MOVESETS = M

-- Start ----------------------------------------------------------------------------------------

local function guarded(name, fn)
    return function(...)
        local ok, err = pcall(fn, ...)
        if not ok then
            log(name .. " failed: " .. tostring(err))
        end
        return nil
    end
end

ensure_table()
RegisterPlayerEvent(EV.LOGIN, guarded("login", function(_, player) M.login(player) end))
RegisterPlayerEvent(EV.LOGOUT, function(_, player)
    PENDING[player:GetGUIDLow()] = nil
    GREATER_OPEN[player:GetGUIDLow()] = nil
end)
RegisterPlayerEvent(EV.LOOT_ITEM, guarded("loot", function(_, player, item) ensure_and_send(player, item, false) end))
RegisterPlayerEvent(EV.CREATE_ITEM, guarded("create", function(_, player, item) on_create(player, item) end))
RegisterPlayerEvent(EV.STORE_NEW_ITEM, guarded("store", function(_, player, item) on_store(player, item) end))
RegisterPlayerEvent(EV.EQUIP, guarded("equip", function(_, player, item) ensure_and_send(player, item, false) end))
RegisterPlayerEvent(EV.KILL_CREATURE, guarded("kill", on_kill))
RegisterPlayerEvent(EV.COMMAND, function(_, player, command)
    if player and string.lower(command or "") == "moveset" then
        local ok, err = pcall(M.open, player)
        if not ok then
            log("menu failed: " .. tostring(err))
        end
        return false
    end
end)
RegisterPlayerGossipEvent(MENU_ID, EV.GOSSIP_SELECT, guarded("menu", function(_, player, _, sender, intid)
    M.select(player, sender, intid)
end))

-- A second after load, so the rw_native bridge (rw_native_bridge.lua, loaded after this file)
-- is there to load the stone's item row live.
local function start_stone()
    local stone_ok, stone_why = ensure_stone()
    if not stone_ok then
        log("loaded without the stone: " .. tostring(stone_why))
        return
    end
    local function on_use(entry, greater)
        RegisterItemEvent(entry, EV.ITEM_ON_USE, function(_, player)
            local ok, err = pcall(M.open, player, greater)
            if not ok then
                log("menu failed: " .. tostring(err))
            end
            return false -- no cast: the spell only makes the item usable
        end)
    end
    on_use(STONE, false)
    local greater_ok, greater_why = ensure_greater()
    if greater_ok then
        on_use(GREATER, true)
    else
        log("loaded without the greater stone: " .. tostring(greater_why))
    end
    log(string.format("loaded; the stone is sold by %d weapon merchants", stock_vendors()))
end

CreateLuaEvent(guarded("stone", start_stone), 1000, 1)
