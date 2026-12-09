--[[
RustWrath: turn-based crafting minigames (owner requests 2026-12-07 and 2026-12-08). ALE (Eluna)
Lua 5.2, live: no core rebuild, no restart. Design and the in-game checks:
`.scratch/project-b/handoffs/2026-12-07-craft-minigame.md` (the Anvil, Blacksmithing) and
`.scratch/project-b/handoffs/2026-12-08-sewing-minigame.md` (the Sewing Table, Tailoring).

Each craft (a profession) has its own words, actions, station and grey "rags" item list; the
engine is shared. One recipe each to start with. A piece is started (the ingredients are used up
once, from the bags and the Junk Bag), then worked turn by turn on five tracks. The Anvil's names
are first, the Sewing Table's second:

- progress   (Shape / Seam)       reach the recipe's target to finish the piece.
- quality    (Finish / Fit)       decides the tier: Plain, Fine or Masterwork. The recipe makes one
                                  item; a Fine or Masterwork piece carries a quality enchant that
                                  multiplies its stats and raises its grade ("Crafted quality").
- durability (Integrity / Cloth)  every working action wears it; at 0 before the target the piece
                                  is ruined and the attempt fails.
- points     (Grit / Patience)    what the careful actions cost.
- track      (Heat / Tension)     3 down to 0. Working lowers it by one; at 3 gains are a quarter
                                  more, at 0 half. One action puts it back to 3.

The server owns the session: it computes every action's preview (costs, gains, chance, whether the
action would finish or ruin the piece) and sends it before the player commits. The window only
draws what it is sent. A character has at most one open piece, whatever the craft.

Install: copy this file into the server's `run\lua_scripts` folder (ALE reloads it). It creates
the characters-DB table `rw_forge_session` itself. The Junk Bag (`rustwrath_junk_bag.lua`) is
optional: without it, ingredients count from the bags alone.

Window protocol: addon whispers to oneself, prefix RWFORGE, TAB-separated.
Client to server:
  HELLO | OPEN [<craft>]           -> RECIPE... (that craft's, or all), then STATE + OPT... +
                                      OPT_END (the open piece, whose RECIPE is sent too) or IDLE
  START <recipe>                   -> RESULT, then STATE + OPT... + OPT_END
  ACT <session> <turn> <action>    -> LOG, STATE + OPT... + OPT_END, and DONE when it ends it
  QUIT <session>                   -> DONE (failed)
Server to client:
  SHOW <craft>
  RECIPE <id> <name> <skill> <entry:n:have,...> <tier:from:entry,...> <can start 0/1> <reason>
         <craft> <window title> <progress,quality,durability,points,track,rags words>
         <track names 0,1,2,3> <hint> <skill name>
  IDLE
  STATE <session> <turn> <recipe name> <shape> <target> <finish> <finish max> <integrity>
        <integrity max> <grit> <grit max> <heat> <heat max> <scrap used> <scrap max> <scrap held>
        <tier now> <next tier at or 0> <recipe id>
  OPT <action> <name> <usable 0/1> <reason> <grit> <integrity after> <heat after> <shape +>
      <finish +> <chance> <shape + on a miss> <finish + on a miss> <end on a hit> <end on a miss>
      <text>                       (end: "", "done" or "fail")
  OPT_END
  LOG <text>
  DONE <session> <ok 0/1> <tier or ""> <text>
  RESULT <ok 0/1> <text>
(The state keeps the Anvil's field names, shape/finish/integrity/grit/heat, for every craft.)

Settles once: a session is settled by `settle` only, which marks it settled in memory (kept for
the server's life, across logouts) and writes the end to the DB before any item is given. A
repeated or stale ACT carries a turn number that no longer matches and only gets the state again;
an ACT or QUIT for a settled session gets its DONE line again and changes nothing. Ingredients are
used up in the same call that creates the session, which is refused while one is open.
]]

local PREFIX = "RWFORGE"

local EV = {
    ADDON_ON_MESSAGE = 30, PLAYER_ON_LOGIN = 3, PLAYER_ON_LOGOUT = 4, PLAYER_ON_COMMAND = 42,
    CHAT_MSG_WHISPER = 7, GAMEOBJECT_TYPE_SPELL_FOCUS = 8, MAIL_STATIONERY_DEFAULT = 41,
}

-- Tunables ---------------------------------------------------------------------------------------

local K = {
    STATION_RANGE = 6,
    TRACK_MAX = 3,
    -- Gains are multiplied by the track the action lands on, then rounded down.
    TRACK_FACTOR = { [0] = 0.5, [1] = 1, [2] = 1, [3] = 1.25 },
    SCRAP_PER_PIECE = 2,
}

-- The crafts. `actions`: grit: cost. wear: durability lost. mend: durability gained. heat:
-- change, heat_to: set. shape/finish: gains before the track factor; chance: % to land, else the
-- miss_ gains. scrap: rags used. Both crafts share the numbers (tuned by the test's search); the
-- words and the feel are each craft's own.
local CRAFTS = {
    smith = {
        id = "smith", title = "The Anvil", tag = "|cffe08a3c[Anvil]|r ", mail_from = "The Anvil",
        command = "forge", skill_id = 164, skill_name = "Blacksmithing",
        focus = 1, -- an anvil (SpellFocusObject.dbc)
        station_text = "Stand at an anvil.", act_station_text = "Stand at an anvil to work the piece.",
        words = { "Shape", "Finish", "Integrity", "Grit", "Heat", "Scrap" },
        track_names = { [0] = "cold", [1] = "dull red", [2] = "hot", [3] = "white-hot" },
        track_full = "The metal is already white-hot.",
        -- Grey scrap metal (the Junk Bag keeps it): Broken Cog, Bent Spoon, Rusted Engineering
        -- Parts, Broken Boot Knife, Broken Lock.
        scrap = { 813, 5370, 6457, 5379, 16747 },
        scrap_none = "You have no scrap metal.", scrap_full = "No more scrap fits this piece.",
        start_text = "The metal is on the anvil, %s.", busy_text = "Finish the piece on the anvil first.",
        none_text = "There is no piece on the anvil.",
        fail_text = "The piece cracked. The metal is lost.",
        quit_text = "You walked away from the piece. The metal is lost.",
        hint = "Reach full Shape before Integrity runs out, or the piece cracks and the metal is lost."
            .. " Hammering cools the metal; white-hot metal moves more, cold metal less.",
        actions = {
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
        },
    },
    tailor = {
        id = "tailor", title = "The Sewing Table", tag = "|cffc8a2e8[Sewing]|r ", mail_from = "The Sewing Table",
        command = "sew", skill_id = 197, skill_name = "Tailoring",
        focus = nil, -- sewing needs no station
        words = { "Seam", "Fit", "Cloth", "Patience", "Tension", "Rags" },
        track_names = { [0] = "slack", [1] = "loose", [2] = "even", [3] = "taut" },
        track_full = "The thread is already taut.",
        -- Grey rags (the Junk Bag keeps them): Dirty Trogg Cloth, Rag Doll, A Frayed Knot, Tattered
        -- Handkerchief, Torn Robes, Dirt Stained Rags, Shredded Cloth.
        scrap = { 2591, 5433, 6150, 23920, 35790, 39201, 40361 },
        scrap_none = "You have no rags.", scrap_full = "No more rags fit this piece.",
        start_text = "The linen is pinned out, the thread %s.", busy_text = "Finish the piece you are sewing first.",
        none_text = "You are not sewing anything.",
        fail_text = "The cloth tore. The linen is lost.",
        quit_text = "You set the work aside. The linen is lost.",
        hint = "Close the whole Seam before the Cloth wears through, or it tears and the linen is lost."
            .. " Every stitch loosens the thread; taut thread sews more, slack thread less.",
        actions = {
            { id = "stitch", name = "Running Stitch", grit = 0, wear = 10, heat = -1, shape = 12,
                text = "Quick, even stitches along the seam." },
            { id = "longstitch", name = "Long Stitch", grit = 10, wear = 20, heat = -1, shape = 24, chance = 80,
                text = "Covers twice the seam and strains the cloth twice as hard. It can pucker." },
            { id = "press", name = "Press the Seams", grit = 10, wear = 10, heat = -1, finish = 10,
                text = "A warm iron flattens the work and squares the edges." },
            { id = "needlework", name = "Fine Needlework", grit = 22, wear = 10, heat = -1, finish = 20, chance = 75,
                miss_finish = 5, text = "Tiny hidden stitches for a tailored fit. A slip still helps a little." },
            { id = "tack", name = "Tack and Pin", grit = 16, wear = 10, heat = -1, shape = 7, finish = 7,
                text = "Pins the work in place and shapes it as you go." },
            { id = "patch", name = "Unpick and Patch", grit = 25, wear = 0, mend = 20, heat_to = 0,
                text = "Unpicks a bad run and patches the weak spot. The thread goes slack." },
            { id = "rethread", name = "Rethread", grit = 6, wear = 0, heat_to = 3,
                text = "A fresh length of thread, pulled taut." },
            { id = "rags", name = "Darn with Rags", grit = 0, wear = 0, mend = 10, heat = -1, scrap = 1,
                text = "Darns a worn spot with a grey rag." },
        },
    },
}
local CRAFT_ORDER = { "smith", "tailor" }
for _, c in pairs(CRAFTS) do
    c.action = {}
    for _, a in ipairs(c.actions) do
        c.action[a.id] = a
    end
end

-- The recipes. `needs`: { entry, count }. `makes`: the one item every finished piece is. `tiers`:
-- from the lowest; `from` is the quality needed, `mult` what the tier multiplies the item's stats
-- and armor by (its quality enchants, see "Crafted quality" below; a tier's name picks its id
-- band), `extra` items given beside the piece.
local RECIPES = {
    girdle = {
        id = "girdle", craft = "smith", name = "Riveted Copper Girdle", skill = 30,
        needs = { { 2840, 4 }, { 2835, 1 }, { 2589, 1 } }, -- Copper Bar, Rough Stone, Linen Cloth
        makes = 2851, -- Copper Chain Belt
        shape = 60, finish_max = 100, integrity = 60, grit = 100,
        tiers = {
            { name = "Plain", from = 0 },
            { name = "Fine", from = 35, mult = 1.25 },
            -- A masterwork wastes less metal: two Copper Bars come back.
            { name = "Masterwork", from = 70, mult = 1.5, extra = { { 2840, 2 } } },
        },
    },
    vest = {
        id = "vest", craft = "tailor", name = "Hemmed Linen Vest", skill = 30,
        needs = { { 2996, 3 }, { 2320, 1 } }, -- Bolt of Linen Cloth, Coarse Thread
        makes = 2568, -- Brown Linen Vest
        shape = 60, finish_max = 100, integrity = 60, grit = 100,
        tiers = {
            { name = "Plain", from = 0 },
            { name = "Fine", from = 35, mult = 1.25 },
            { name = "Masterwork", from = 70, mult = 1.5 },
        },
    },
}
local RECIPE_ORDER = { "girdle", "vest" }

local function log(text)
    PrintInfo("[rustwrath_forge] " .. text)
end

local function craft_of(recipe)
    return CRAFTS[recipe.craft]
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
        grit = recipe.grit, heat = K.TRACK_MAX, scrap_used = 0, status = "open" }
end

local function ending(recipe, shape, integrity)
    if shape >= recipe.shape then
        return "done"
    elseif integrity <= 0 then
        return "fail"
    end
    return ""
end

-- What `a` would do to `s` now. `scrap_held` is the rags the player has (bags and Junk Bag).
local function option(s, a, scrap_held)
    local recipe = RECIPES[s.recipe]
    local c = craft_of(recipe)
    local o = { id = a.id, name = a.name, grit = a.grit, chance = a.chance or 100, text = a.text, reason = "" }
    local factor = K.TRACK_FACTOR[s.heat] or 1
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
        o.reason = "Not enough " .. c.words[4] .. "."
    elseif a.scrap and s.scrap_used >= K.SCRAP_PER_PIECE then
        o.reason = c.scrap_full
    elseif a.scrap and (scrap_held or 0) < a.scrap then
        o.reason = c.scrap_none
    elseif (a.mend or 0) > 0 and s.integrity >= recipe.integrity then
        o.reason = c.words[3] .. " is already full."
    elseif a.heat_to and (a.mend or 0) == 0 and a.heat_to == s.heat then
        o.reason = c.track_full
    end
    o.usable = o.reason == ""
    return o
end

local function options(s, scrap_held)
    local list = {}
    for _, a in ipairs(craft_of(RECIPES[s.recipe]).actions) do
        list[#list + 1] = option(s, a, scrap_held)
    end
    return list
end

-- Applies an action to `s`. `roll` is 1-100; the action lands when roll <= its chance. Returns the
-- line that says what happened, or nil and why it can't be done. The caller settles a piece that
-- ends.
local function apply(s, action_id, roll, scrap_held)
    local recipe = RECIPES[s.recipe]
    local c = craft_of(recipe)
    local a = c.action[action_id]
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
        parts[#parts + 1] = c.words[1] .. " +" .. shape
    end
    if finish > 0 then
        parts[#parts + 1] = c.words[2] .. " +" .. finish
    end
    local line = a.name .. (o.chance < 100 and (hit and " lands" or " misses") or "")
        .. (#parts > 0 and (": " .. table.concat(parts, ", ")) or "") .. "."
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
    .. ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='RustWrath crafting minigames: pieces, one open per character'")

local OWED_TEXT = "Your bags are full: the piece waits for you. Make room and open the window again."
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

-- S02-01: the RustWrath channel when mod-ale has SendRW, the addon whisper otherwise. SendRW
-- itself falls back to the whisper before the client's HELLO, so this only picks the method.
local function panel(player, line)
    if player.SendRW then
        player:SendRW(PREFIX, line)
        return
    end
    player:SendAddonMessage(PREFIX, line, EV.CHAT_MSG_WHISPER, player)
end

local function say(player, c, text)
    player:SendBroadcastMessage(c.tag .. text)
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

local function scrap_held(player, c)
    local n = 0
    for _, entry in ipairs(c.scrap) do
        n = n + have(player, entry)
    end
    return n
end

local function use_scrap(player, c, n)
    for _, entry in ipairs(c.scrap) do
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
local function give(player, c, entry, count)
    local before = player:GetItemCount(entry, true)
    player:AddItem(entry, count)
    local got = player:GetItemCount(entry, true) - before
    if got < count then
        SendMail(c.mail_from, "Your bags were full, so the rest came by mail.", player:GetGUIDLow(), 0,
            EV.MAIL_STATIONERY_DEFAULT, 0, 0, 0, entry, count - got)
    end
end

-- Crafted quality (owner, 2026-12-08) --------------------------------------------------------------
-- A recipe makes one item. A Fine or Masterwork piece carries quality enchants in the item's
-- PROP_ENCHANTMENT slots 7-11, which crafted items never use for a random property. Their effects
-- are the item's own stats and armor times the tier's `mult`, less the item's own (every line at
-- least +1), three lines per enchant, the largest first: slot 7 holds the first three, slot 8 the
-- next three, and so on. The RustWrath client raises the piece's grade from the slot-7 id
-- (crates/benilla-app/src/items.rs `craft_quality_bump`): the tier's band, 100700-100749 Fine (one
-- grade) and 100750-100799 Masterwork (two). Stock clients and the server keep the template's.
--
-- Rows are content-addressed: each wanted enchant (name and effects) reuses the band's row with
-- the same content, or takes the band's next free id. A changed item or multiplier therefore gets
-- new rows live, with no restart, while pieces made before keep their old rows (a loaded enchant
-- is never replaced; the rw_native contract refuses it).
--
-- ALE's Item:SetEnchantment refuses slots past 6, and slot 6 (PRISMATIC) would give the piece a
-- free gem socket, so the ids are written straight into the item's fields while the new item is in
-- the bags: Player::_ApplyItemMods applies every slot's enchant when it is equipped, and the item's
-- first save (the player save in `settle`) stores them with the rest of its enchantments.
--
-- Mail and auction lists carry only enchant slots 0-6 (MAX_INSPECTED_ENCHANTMENT_SLOT), so when a
-- player asks for either list this script sends the grade of each crafted piece in it first
-- (`RWROW craft_grade_mail` by item guid, `craft_grade_auction` by auction id).
local QUALITY = {
    FIRST_SLOT = 7, LAST_SLOT = 11,
    FIELD_SLOT_0 = 6 + 0x10, -- ITEM_FIELD_ENCHANTMENT_1_1 (OBJECT_END + 0x10); slot s at + s * 3
    EFFECT_STAT = 5, -- ITEM_ENCHANTMENT_TYPE_STAT, arg ItemModType
    EFFECT_ARMOR = 4, -- ITEM_ENCHANTMENT_TYPE_RESISTANCE, arg 0 (UNIT_MOD_ARMOR)
    LINES_PER_ENCHANT = 3,
    BANDS = { Fine = { 100700, 100749, bump = 1 }, Masterwork = { 100750, 100799, bump = 2 } },
    CMSG_GET_MAIL_LIST = 0x23A, CMSG_AUCTION_LIST_ITEMS = 0x258, CMSG_AUCTION_LIST_OWNER_ITEMS = 0x259,
    CMSG_AUCTION_LIST_BIDDER_ITEMS = 0x264, PACKET_RECEIVE = 5,
}
local QUALITY_IDS = {} -- recipe id -> tier name -> { enchant id per slot from 7 }, once all are live
local STAT_NAMES = { [0] = "Mana", [1] = "Health", [3] = "Agility", [4] = "Strength", [5] = "Intellect",
    [6] = "Spirit", [7] = "Stamina", [12] = "Defense Rating", [13] = "Dodge Rating", [14] = "Parry Rating",
    [15] = "Block Rating", [31] = "Hit Rating", [32] = "Critical Strike Rating", [35] = "Resilience Rating",
    [36] = "Haste Rating", [37] = "Expertise Rating", [38] = "Attack Power", [43] = "Mana per 5 sec.",
    [45] = "Spell Power", [47] = "Spell Penetration", [48] = "Block Value" }

-- The quality enchants for an item `base` ({ armor = n, stats = { { type, value }, ... } }) at
-- `tier`: a list of { name, lines = { { effect, arg, amount }, ... } }, at most three lines each and
-- one enchant per free slot. No server calls: the tests call it directly.
local function quality_effects(base, tier)
    local lines = {}
    local function add(effect, arg, value, label)
        if value and value > 0 then
            local bonus = math.max(1, math.floor(value * (tier.mult - 1) + 0.5))
            lines[#lines + 1] = { effect = effect, arg = arg, amount = bonus, label = label, order = #lines }
        end
    end
    for _, st in ipairs(base.stats or {}) do
        add(QUALITY.EFFECT_STAT, st[1], st[2], STAT_NAMES[st[1]] or ("stat " .. st[1]))
    end
    add(QUALITY.EFFECT_ARMOR, 0, base.armor, "Armor")
    table.sort(lines, function(a, b)
        if a.amount ~= b.amount then
            return a.amount > b.amount
        end
        return a.order < b.order
    end)
    local enchants = {}
    local slots = QUALITY.LAST_SLOT - QUALITY.FIRST_SLOT + 1
    for at = 1, math.max(#lines, 1), QUALITY.LINES_PER_ENCHANT do
        if #enchants == slots then
            break
        end
        local part, words = {}, {}
        for i = at, math.min(at + QUALITY.LINES_PER_ENCHANT - 1, #lines) do
            part[#part + 1] = lines[i]
            words[#words + 1] = "+" .. lines[i].amount .. " " .. lines[i].label
        end
        local head = #enchants == 0 and tier.name or (tier.name .. ", more")
        enchants[#enchants + 1] = { lines = part,
            name = head .. ": " .. (#words > 0 and table.concat(words, ", ") or "well made") }
    end
    return enchants
end

-- An enchant's identity: its name and effects, as stored.
local function enchant_key(name, lines)
    local parts = { name }
    for i = 1, QUALITY.LINES_PER_ENCHANT do
        local l = lines[i]
        parts[#parts + 1] = l and string.format("%d:%d:%d", l.effect, l.amount, l.arg) or "0:0:0"
    end
    return table.concat(parts, "|")
end

-- The band's rows: key -> id, and the highest id used.
local function band_rows(band)
    local rows, top = {}, band[1] - 1
    local q = WorldDBQuery(string.format("SELECT `ID`, `Name_Lang_enUS`, `Effect_1`, `EffectPointsMin_1`,"
        .. " `EffectArg_1`, `Effect_2`, `EffectPointsMin_2`, `EffectArg_2`, `Effect_3`, `EffectPointsMin_3`,"
        .. " `EffectArg_3` FROM `spellitemenchantment_dbc` WHERE `ID` BETWEEN %d AND %d", band[1], band[2]))
    if q then
        repeat
            local id = q:GetUInt32(0)
            local lines = {}
            for i = 1, QUALITY.LINES_PER_ENCHANT do
                local effect = q:GetUInt32(3 * i - 1)
                if effect ~= 0 then
                    lines[i] = { effect = effect, amount = q:GetUInt32(3 * i), arg = q:GetUInt32(3 * i + 1) }
                end
            end
            rows[enchant_key(q:GetString(1), lines)] = rows[enchant_key(q:GetString(1), lines)] or id
            top = math.max(top, id)
        until not q:NextRow()
    end
    return rows, top
end

local function item_base(entry)
    local cols = { "`armor`" }
    for i = 1, 10 do
        cols[#cols + 1] = "`stat_type" .. i .. "`, `stat_value" .. i .. "`"
    end
    local q = WorldDBQuery("SELECT " .. table.concat(cols, ", ") .. " FROM `item_template` WHERE `entry` = " .. entry)
    if not q then
        return nil
    end
    local base = { armor = q:GetInt32(0), stats = {} }
    for i = 1, 10 do
        local value = q:GetInt32(2 * i)
        if value > 0 then
            base.stats[#base.stats + 1] = { q:GetUInt32(2 * i - 1), value }
        end
    end
    return base
end

-- The id holding enchant `e` in `band`: the row with the same content, else a new row.
local function enchant_id(band, e)
    local rows, top = band_rows(band)
    local key = enchant_key(e.name, e.lines)
    if rows[key] then
        return rows[key], false
    end
    local id = top + 1
    if id > band[2] then
        return nil, string.format("band %d-%d is full", band[1], band[2])
    end
    local columns, values = { "`ID`" }, { tostring(id) }
    for i, l in ipairs(e.lines) do
        columns[#columns + 1] = string.format("`Effect_%d`, `EffectPointsMin_%d`, `EffectPointsMax_%d`, `EffectArg_%d`",
            i, i, i, i)
        values[#values + 1] = string.format("%d, %d, %d, %d", l.effect, l.amount, l.amount, l.arg)
    end
    columns[#columns + 1] = "`Name_Lang_enUS`, `Name_Lang_Mask`, `MinLevel`"
    values[#values + 1] = string.format("'%s', 16712190, 0", (e.name:gsub("'", "''")))
    WorldDBQuery(string.format("INSERT INTO `spellitemenchantment_dbc` (%s) VALUES (%s)",
        table.concat(columns, ", "), table.concat(values, ", ")))
    return id, true
end

-- Finds or makes every tier's enchant rows and loads them into the running server through the
-- rw_native bridge (one already loaded counts as live).
local function ensure_quality()
    local made, live, failed = 0, 0, {}
    for _, recipe_id in ipairs(RECIPE_ORDER) do
        local r = RECIPES[recipe_id]
        QUALITY_IDS[recipe_id] = {}
        local base = item_base(r.makes)
        for _, tier in ipairs(r.tiers) do
            local band = QUALITY.BANDS[tier.name]
            if tier.mult and band then
                local ids, ok = {}, base ~= nil
                if not base then
                    failed[#failed + 1] = recipe_id .. " " .. tier.name .. ": no item_template row " .. r.makes
                end
                for _, e in ipairs(base and quality_effects(base, tier) or {}) do
                    local id, new = enchant_id(band, e)
                    if not id then
                        failed[#failed + 1] = recipe_id .. " " .. tier.name .. ": " .. tostring(new)
                        ok = false
                        break
                    end
                    made = made + (new and 1 or 0)
                    local applied, info = nil, "the rw_native bridge is not loaded"
                    if type(rw_native_apply) == "function" then
                        applied, info = rw_native_apply("spellitemenchantment_dbc", id)
                    end
                    if applied or tostring(info):find("already loaded", 1, true) then
                        live = live + 1
                        ids[#ids + 1] = id
                    else
                        failed[#failed + 1] = id .. ": " .. tostring(info)
                        ok = false
                    end
                end
                if ok then
                    QUALITY_IDS[recipe_id][tier.name] = ids
                end
            end
        end
    end
    PrintInfo(string.format("[rustwrath_forge] quality enchants: %d rows made, %d live%s", made, live,
        #failed > 0 and ("; not live: " .. table.concat(failed, "; ")) or ""))
end

-- Puts the finished piece in the bags with its tier's quality enchants. False when the bags are
-- full (nothing given; the caller keeps the piece owed).
local function give_piece(player, r, tier)
    local item = player:AddItem(r.makes, 1)
    if not item then
        return false
    end
    local ids = tier.mult and (QUALITY_IDS[r.id] or {})[tier.name]
    if ids then
        for i, id in ipairs(ids) do
            item:SetUInt32Value(QUALITY.FIELD_SLOT_0 + (QUALITY.FIRST_SLOT + i - 1) * 3, id)
        end
    elseif tier.mult then
        PrintInfo(string.format("[rustwrath_forge] %s %s given without its quality enchants (not live)",
            tier.name, r.id))
    end
    return true
end

-- The grade raise a stored item carries: its slot-7 id's band, from item_instance.enchantments
-- ("id duration charges" per slot).
local function stored_bump(enchantments)
    local n, slot7 = 0, nil
    for word in tostring(enchantments):gmatch("%S+") do
        n = n + 1
        if n == QUALITY.FIRST_SLOT * 3 + 1 then
            slot7 = tonumber(word)
            break
        end
    end
    for _, band in pairs(QUALITY.BANDS) do
        if slot7 and slot7 >= band[1] and slot7 <= band[2] then
            return band.bump
        end
    end
    return 0
end

local SLOT7_SQL = "CAST(SUBSTRING_INDEX(SUBSTRING_INDEX(ii.`enchantments`, ' ', 22), ' ', -1) AS UNSIGNED)"
local SENT_AUCTIONS = {} -- player guid -> auction id -> true: each grade goes once a session

local function send_grades(player, table_name, sql, seen)
    if type(rw_native_send_row) ~= "function" then
        return
    end
    local q = CharDBQuery(sql)
    if not q then
        return
    end
    repeat
        local id, bump = q:GetUInt32(0), stored_bump(q:GetString(1))
        if bump > 0 and not (seen and seen[id]) then
            rw_native_send_row(player, table_name, id, { { "bump", bump } })
            if seen then
                seen[id] = true
            end
        end
    until not q:NextRow()
end

local function on_mail_list(_, _, player)
    if player then
        send_grades(player, "craft_grade_mail", string.format("SELECT mi.`item_guid`, ii.`enchantments`"
            .. " FROM `mail_items` mi JOIN `item_instance` ii ON ii.`guid` = mi.`item_guid`"
            .. " WHERE mi.`receiver` = %d AND %s BETWEEN 100700 AND 100799", player:GetGUIDLow(), SLOT7_SQL))
    end
    return true
end

local function on_auction_list(_, _, player)
    if player then
        local guid = player:GetGUIDLow()
        SENT_AUCTIONS[guid] = SENT_AUCTIONS[guid] or {}
        send_grades(player, "craft_grade_auction", "SELECT a.`id`, ii.`enchantments` FROM `auctionhouse` a"
            .. " JOIN `item_instance` ii ON ii.`guid` = a.`itemguid` WHERE " .. SLOT7_SQL
            .. " BETWEEN 100700 AND 100799", SENT_AUCTIONS[guid])
    end
    return true
end

if type(RegisterPacketEvent) == "function" then
    RegisterPacketEvent(QUALITY.CMSG_GET_MAIL_LIST, QUALITY.PACKET_RECEIVE, on_mail_list)
    for _, op in ipairs({ QUALITY.CMSG_AUCTION_LIST_ITEMS, QUALITY.CMSG_AUCTION_LIST_OWNER_ITEMS,
        QUALITY.CMSG_AUCTION_LIST_BIDDER_ITEMS }) do
        RegisterPacketEvent(op, QUALITY.PACKET_RECEIVE, on_auction_list)
    end
end


local function gm(player)
    return player.IsGM ~= nil and player:IsGM() == true
end

-- The station objects of each focus a craft needs, read once.
local STATION = {}
for _, id in ipairs(CRAFT_ORDER) do
    local focus = CRAFTS[id].focus
    if focus and not STATION[focus] then
        STATION[focus] = {}
        local q = WorldDBQuery(string.format(
            "SELECT `entry` FROM `gameobject_template` WHERE `type` = %d AND `Data0` = %d",
            EV.GAMEOBJECT_TYPE_SPELL_FOCUS, focus))
        local n = 0
        if q then
            repeat
                STATION[focus][q:GetUInt32(0)] = true
                n = n + 1
            until not q:NextRow()
        end
        log(n .. " station objects for focus " .. focus)
    end
end

local function at_station(player, c)
    if not c.focus or gm(player) then
        return true
    end
    local set = STATION[c.focus] or {}
    for _, go in ipairs(player:GetGameObjectsInRange(K.STATION_RANGE) or {}) do
        if set[go:GetEntry()] then
            return true
        end
    end
    return false
end

local function skill_of(player, c)
    return player:HasSkill(c.skill_id) and player:GetSkillValue(c.skill_id) or 0
end

-- Why `player` can't start `recipe` now, or nil.
local function start_problem(player, recipe)
    local c = craft_of(recipe)
    if not gm(player) and skill_of(player, c) < recipe.skill then
        return "Needs " .. c.skill_name .. " " .. recipe.skill .. "."
    end
    for _, need in ipairs(recipe.needs) do
        if have(player, need[1]) < need[2] then
            return "You need " .. need[2] .. " " .. item_name(need[1]) .. "."
        end
    end
    if not at_station(player, c) then
        return c.station_text
    end
    return nil
end

local function send_recipe(player, r)
    local c = craft_of(r)
    local needs, tiers = {}, {}
    for _, need in ipairs(r.needs) do
        needs[#needs + 1] = need[1] .. ":" .. need[2] .. ":" .. have(player, need[1])
    end
    for _, t in ipairs(r.tiers) do
        tiers[#tiers + 1] = t.name .. ":" .. t.from .. ":" .. r.makes
    end
    local problem = start_problem(player, r)
    local names = {}
    for i = 0, K.TRACK_MAX do
        names[#names + 1] = c.track_names[i]
    end
    panel(player, table.concat({ "RECIPE", r.id, r.name, r.skill, table.concat(needs, ","),
        table.concat(tiers, ","), problem and 0 or 1, plain(problem or ""), c.id, c.title,
        table.concat(c.words, ","), table.concat(names, ","), plain(c.hint), c.skill_name }, "\t"))
end

local function send_state(player, s)
    local r = RECIPES[s.recipe]
    local index, tier = tier_of(r, s.finish)
    local next_tier = r.tiers[index + 1]
    local held = scrap_held(player, craft_of(r))
    panel(player, table.concat({ "STATE", s.sid, s.turn, r.name, s.shape, r.shape, s.finish, r.finish_max,
        s.integrity, r.integrity, s.grit, r.grit, s.heat, K.TRACK_MAX, s.scrap_used, K.SCRAP_PER_PIECE, held,
        tier.name, next_tier and next_tier.from or 0, r.id }, "\t"))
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
    local c = craft_of(r)
    local d
    if s.status == "done" then
        local _, tier = tier_of(r, s.finish)
        s.tier = tier.name
        local names = { item_name(r.makes) }
        for _, g in ipairs(tier.extra or {}) do
            names[#names + 1] = (g[2] > 1 and (g[2] .. " ") or "") .. item_name(g[1])
        end
        local text = tier.name .. " work: " .. table.concat(names, " and ") .. "."
        d = { ok = true, tier = tier.name, text = text }
        SETTLED[s.sid] = d
        save(s, guid) -- the end is written before anything is given
        if SESSION[guid] == s then
            SESSION[guid] = nil
        end
        if not give_piece(player, r, tier) then
            -- Full bags: the piece waits, owed, until there is room (`deliver_owed`).
            s.status = "owed"
            save(s, guid)
            d.text = text .. " " .. OWED_TEXT
        end
        for _, g in ipairs(tier.extra or {}) do
            give(player, c, g[1], g[2])
        end
        if player:HasSkill(c.skill_id) and player:GetSkillValue(c.skill_id) < player:GetMaxSkillValue(c.skill_id) then
            player:AdvanceSkill(c.skill_id, 1)
        end
        player:SaveToDB()
    else
        s.status = "failed"
        d = { ok = false, text = s.integrity <= 0 and c.fail_text or c.quit_text }
        SETTLED[s.sid] = d
        save(s, guid)
        if SESSION[guid] == s then
            SESSION[guid] = nil
        end
    end
    say(player, c, r.name .. ": " .. d.text)
    done_line(player, s.sid, d)
    return true
end

-- Gives the pieces a full bag held back (status 'owed'), oldest first, while there is room. The
-- row turns 'done' before the player is saved with the piece, as `settle` writes the end first.
local function deliver_owed(player)
    local guid = player:GetGUIDLow()
    local q = CharDBQuery("SELECT `id`, `recipe`, `tier` FROM `rw_forge_session` WHERE `guid` = " .. guid
        .. " AND `status` = 'owed' ORDER BY `updated`")
    if not q then
        return
    end
    local owed = {}
    repeat
        owed[#owed + 1] = { q:GetString(0), q:GetString(1), q:GetString(2) }
    until not q:NextRow()
    for _, o in ipairs(owed) do
        local r = RECIPES[o[2]]
        local tier
        for _, t in ipairs(r and r.tiers or {}) do
            if t.name == o[3] then
                tier = t
            end
        end
        if tier then
            if not give_piece(player, r, tier) then
                result(player, false, OWED_TEXT)
                return
            end
            CharDBQuery(string.format("UPDATE `rw_forge_session` SET `status` = 'done', `updated` = %d"
                .. " WHERE `id` = '%s' AND `status` = 'owed'", os.time(), sql_text(o[1])))
            player:SaveToDB()
            say(player, craft_of(r), r.name .. ": the waiting " .. tier.name .. " piece is in your bags.")
        end
    end
end

local function start(player, recipe_id)
    local guid = player:GetGUIDLow()
    local open = SESSION[guid]
    if open then
        result(player, false, craft_of(RECIPES[open.recipe]).busy_text)
        send_recipe(player, RECIPES[open.recipe])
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
    local c = craft_of(r)
    result(player, true, string.format(c.start_text, c.track_names[s.heat]))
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
            result(player, false, "There is no piece to work on.")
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
    local c = craft_of(RECIPES[s.recipe])
    if not at_station(player, c) then
        result(player, false, c.act_station_text)
        return
    end
    local held = scrap_held(player, c)
    local roll = RustWrathForge.roll()
    local line, why = apply(s, action_id, roll, held)
    if not line then
        result(player, false, why)
        send_state(player, s)
        return
    end
    local a = c.action[action_id]
    if a.scrap then
        use_scrap(player, c, a.scrap)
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

-- The recipes of `craft` (all when nil), and the open piece with its recipe.
local function hello(player, craft)
    local s = SESSION[player:GetGUIDLow()]
    local sent = {}
    for _, id in ipairs(RECIPE_ORDER) do
        local r = RECIPES[id]
        if not craft or not CRAFTS[craft] or r.craft == craft then
            send_recipe(player, r)
            sent[id] = true
        end
    end
    if s then
        if not sent[s.recipe] then
            send_recipe(player, RECIPES[s.recipe])
        end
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
        hello(sender, f[2] ~= "" and f[2] or nil)
        later(sender, deliver_owed)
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

local COMMAND = {}
for id, c in pairs(CRAFTS) do
    COMMAND[c.command] = id
end

local function on_command(_, player, command)
    local craft = player and COMMAND[tostring(command):lower()]
    if not craft then
        return
    end
    panel(player, "SHOW\t" .. craft)
    hello(player, craft)
    later(player, deliver_owed)
    return false
end

local function on_login(_, player)
    local guid = player:GetGUIDLow()
    SESSION[guid] = load_open(guid)
    later(player, deliver_owed)
end

local function on_logout(_, player)
    SESSION[player:GetGUIDLow()] = nil
    SENT_AUCTIONS[player:GetGUIDLow()] = nil -- a new login starts a new client session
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
    crafts = CRAFTS, recipes = RECIPES, tunables = K,
    new_state = new_state, option = option, options = options, apply = apply, tier_of = tier_of,
    roll = function() return math.random(1, 100) end,
    sessions = SESSION, settled = SETTLED, settle = settle,
    quality = QUALITY, quality_effects = quality_effects, quality_ids = QUALITY_IDS, stored_bump = stored_bump,
    ensure_quality = ensure_quality,
}

-- The quality enchants, from a deferred world-update event (the rw_native contract's safe slot).
CreateLuaEvent(ensure_quality, 1000, 1)

log("loaded")
