--[[
RustWrath alchemy: essence mixing, wave 1. ALE (Eluna) Lua 5.2, live: no core rebuild, no restart.

Design and the wave 1 build spec (ids, tables, protocol): `docs/architecture/alchemy-essence-mixing.md`.
The authored data (essences, reagent categories, effects, catalysts) is `rustwrath_alchemy_data.lua`;
what an effect does when it lands is `rustwrath_alchemy_effects.lua` (unchanged: brews reach it as
{ base, effects = { {kind="quality", id, strength}, ..., {kind="modifier", id} } }).

- Reagents carry 1-3 essences with seeded amounts per unit (-5..+10); the main one is authored.
- Seeded recipes of essences form effects; sets decide tiers; skill decides how many activate.
- Catalysts change every active effect (modifiers), the active count (Potent, Impotent) or the
  volatility (Stabiliser, Wild).
- Brewing makes one brew item per vessel; distilling 5 units gives an extract of one essence.
- Knowledge is per character: essences found on reagents, effects discovered, catalyst properties.
- The old alchemy (811000-811999, rw_alchemy_* tables) is reset once, guarded by `rw_alch2_world`.

Install: copy this file and `rustwrath_alchemy_data.lua` into the server's `run\lua_scripts` folder
beside `rustwrath_alchemy_effects.lua` and `rw_native_bridge.lua` (ALE auto-reloads them).

Window protocol: addon whispers to oneself, prefix RWALCH, TAB-separated.
Client to server:
  HELLO | OPEN                                  -> STATE, CATS..., KNOWN..., KNOWN_END
  PREVIEW <form> <vessels> R <entry> <units> ... C <entry> ...
                                                -> PREVIEW_LINE..., PREVIEW_END
  BREW    <form> <vessels> R <entry> <units> ... C <entry> ...
                                                -> RESULT..., STATE, KNOWN (changed entries)
  DISTIL <entry>                                -> RESULT..., STATE, KNOWN (changed entries), CATS (new catalyst extract)
  BOOK                                          -> EFFECT..., NOTE..., BOOK_END
  NOTE <entry> <text>
  PRIMER <page>                                 -> PAGE, PLINE...
  <form> is a form id (potion, flask, ...) or the vessel's item entry. "R" and "C" switch the
  reading of the entries that follow (a reagent is entry and units, a catalyst one entry); either
  may be repeated.
Server to client:
  SHOW
  STATE <station 0/1> <skill> <active cap> <tier cap> <vessel cap> <combined skill> <gm 0/1> <primer pages>
  CATS <entry>:<modifier>:<rarity>:<text>|...   (several lines if long)
  KNOWN <entry> <essence>:<amount or ?>,...[;cat=<rarity>:<text>]
  KNOWN_END
  PREVIEW_LINE <name or ???> <tier> <sets> <active 0/1> <effect id> <anchor essence>
                                                (id and anchor empty for an undiscovered effect)
  PREVIEW_END <volatility> <outcome text>
  RESULT <ok 0/1> <text>
  EFFECT <id> <name> <text> <anchor essence> <recipe essences, comma-separated>
  NOTE <entry> <text>                           (the notebook's saved notes, before BOOK_END)
  BOOK_END <count> <effects in the world>
  PAGE <page> <title> <lines>
  PLINE <page> <index> <text>
The server is authoritative: everything the client sends is checked again here.
]]

local PREFIX = "RWALCH"
local TAG = "|cffb07cff[Alchemy]|r "

-- Hooks and enums (ALE defines no CHAT_MSG_* globals).
local EV = {
    ADDON_ON_MESSAGE = 30, PLAYER_ON_LOGIN = 3, PLAYER_ON_LOGOUT = 4, PLAYER_ON_SPELL_CAST = 5,
    PLAYER_ON_KILL_CREATURE = 7, PLAYER_ON_LOOT_ITEM = 32, PLAYER_ON_COMMAND = 42, ITEM_ON_USE = 2,
    CHAT_MSG_WHISPER = 7, GAMEOBJECT_TYPE_SPELL_FOCUS = 8, MAIL_STATIONERY_DEFAULT = 41,
    TYPE_GAMEOBJECT = 5, -- Object:GetTypeId for a gameobject
}

-- Tunables ---------------------------------------------------------------------------------------

local K = {
    STATION_RANGE = 6, -- yards from a cooking fire or an alchemy lab
    FOCUS_COOKING_FIRE = 4, FOCUS_ALCHEMY_LAB = 663, -- SpellFocusObject.dbc
    ELIGIBLE_CLASS = { [0] = true, [3] = true, [5] = true, [7] = true, [15] = true },

    REAGENT_SLOTS = 6, MAX_UNITS = 5, CATALYST_SLOTS = 5,
    DISTIL_UNITS = 5, EXTRACT_FACTOR = 5,
    -- Hidden uniques are written with four or five essences and form before the ordinary 3/2/1
    -- recipes. No pot ever wakes more than MAX_ACTIVE effects, whatever the cap catalysts say.
    UNIQUE_MIN = 4, UNIQUE_MAX = 5, MAX_RECIPE_SIZE = 5, MAX_ACTIVE = 8,

    -- Skill rows: { from Alchemy, active effects, highest tier, vessels per pot }.
    SKILL_ROWS = { { 300, 5, 5, 5 }, { 150, 4, 4, 3 }, { 0, 3, 3, 2 } },
    OVERLOAD_AT = 300, -- ties at the cut overload from here; below, one is picked at random
    COMBINED_HIDDEN = 400, -- Herbalism + Mining + Enchanting + Alchemy to find hidden properties

    -- Tier bands: the least sets for T1..T5; a one-essence recipe needs about twice as many.
    TIER_MIN = { 1, 4, 8, 14, 22 },
    TIER_MIN_SINGLE = { 1, 8, 16, 28, 44 },
    -- What the effect engine gets per tier. Until 2026-12-06 it was { 1.5, 3, 5, 7, 9 }: a tier 1
    -- brew was a sixth of a tier 5 one and too weak to notice (an 8% run speed, a 4% slow). The low
    -- tiers are lifted so the weakest brew is a third of the strongest; tier 5 is unchanged.
    TIER_STRENGTH = { 3, 4.5, 6, 7.5, 9 },
    -- Using a brew says what each of its effects does (there are 677; nobody knows them by name).
    ANNOUNCE_USE = true,

    -- Reagent amounts per unit.
    AMOUNT_MIN = -5, AMOUNT_MAX = 10,
    MAIN_BY_QUALITY = { [0] = { 2, 3 }, [1] = { 2, 5 }, [2] = { 4, 7 }, [3] = { 6, 9 }, [4] = { 8, 10 } },
    MAIN_LEVEL_BONUS = { { 55, 2 }, { 30, 1 } }, -- { item level from, bonus }
    MOTE_MAIN_BONUS = 2,
    SECONDARY_COUNT = { 25, 70 }, -- roll 0-99: below 25 none, below 70 one, else two
    SECONDARY_LEAN = 0.7, -- chance a secondary comes from the category's leanings
    SECONDARY_NEGATIVE = 0.3,
    SECONDARY_MAX = 6,
    HIDDEN_CHANCE = 0.01, HIDDEN_LEGENDARY = 0.15, HIDDEN_WEIGHT = 2,

    -- Recipes.
    SINGLE_CHANCE = 0.15, -- per effect, while its anchor has no single-essence recipe yet
    SIZE2_CHANCE = 0.55, -- else 2 essences, else 3
    RATIO_MAX = 3,

    -- Volatility.
    VOL_NEGATIVE = 0.4, -- per point of essence below zero
    VOL_LEFTOVER = 0.2, -- per point left over (half the above)
    VOL_CLAMP = 1, -- per set above the tier cap
    VOL_OVERLOAD = 5, -- per effect over the active cap by an overload
    VOL_SKILLED_AT = 300, VOL_SKILLED = 0.75,
    VOL_STABILISER = 0.5, VOL_WILD = 10,
    VOLATILE_AT = 10, SLUDGE_AT = 25,
    SLUDGE_BASE = 0.15, SLUDGE_PER_POINT = 0.03, SLUDGE_MAX = 0.95,
    MISFIRE = { 0.10, 0.20 }, -- volatile, volatile that survived a sludge roll
    MISFIRE_EXTRA_STRENGTH = 3,
    SLUDGE_STRENGTH = 1.5,

    -- New rare and legendary catalysts drop from rare and elite kills. The rare roll is a whole
    -- 2% shared by every rare catalyst (so each one stays scarce); the legendary roll is a tenth
    -- of that and only rare elites and dungeon or raid bosses qualify.
    DROP_CHANCE = 0.02, DROP_LEGENDARY_CHANCE = 0.002, DROP_LEVEL_GAP = 10,
    DROP_LEGENDARY_RANKS = { [2] = true, [3] = true }, -- rare elite and world boss (not plain rare, rank 4)
    DROP_GO_CHANCE = 0.01, -- per item looted from a chest or a fishing pool; rare catalysts only

    -- Item bands (spec "Ids").
    ITEM_RANGE = { brew = { 812000, 812899 }, sludge = { 812990, 812999 }, extract = { 813000, 813999 },
        catx = { 814010, 814199 } },
    -- The stock item each new kind is cloned from (class, icon, model).
    ITEM_TEMPLATE = { potion = 118, elixir = 2454, salve = 1251, flask = 8956, oil = 3829, trap = 4395,
        smoke = 4390 },
    EXTRACT_TEMPLATE = { heat = 7068, cold = 7070, storm = 7069, earth = 7067, life = 12803, decay = 7972 },
    EXTRACT_TEMPLATE_DEFAULT = 3371,
    CATX_TEMPLATE = { rare = 10978, legendary = 14344 },
    BASE_COOLDOWN = { potion = 60000, flask = 10000, salve = 30000, trap = 20000, smoke = 30000,
        elixir = 1000, oil = 1000 },
    STACK = 40,

    -- The old alchemy's band, retired by the reset.
    OLD_FIRST = 811000, OLD_LAST = 811999,
    OWN_FIRST = 811000, OWN_LAST = 814999, -- never reagents
    RESET_FLAG = "reset_v1",
}

local function log(text)
    PrintInfo("[rustwrath_alchemy] " .. text)
end

-- Storage ---------------------------------------------------------------------------------------

WorldDBQuery("CREATE TABLE IF NOT EXISTS `rw_alch2_world` ("
    .. "`name` VARCHAR(32) NOT NULL PRIMARY KEY, `value` VARCHAR(255) NOT NULL"
    .. ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='RustWrath alchemy (essences): seed and flags'")
WorldDBQuery("CREATE TABLE IF NOT EXISTS `rw_alch2_item` ("
    .. "`hash` CHAR(16) NOT NULL PRIMARY KEY, `entry` INT UNSIGNED NOT NULL UNIQUE,"
    .. " `kind` VARCHAR(8) NOT NULL, `form` VARCHAR(8) NOT NULL, `data` VARCHAR(500) NOT NULL,"
    .. " `name` VARCHAR(100) NOT NULL"
    .. ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='RustWrath alchemy (essences): brew, sludge and extract item types'")
-- Recipes are rolled once and kept: a later wave adding effects must never change a recipe
-- someone already discovered.
WorldDBQuery("CREATE TABLE IF NOT EXISTS `rw_alch2_recipe` ("
    .. "`effect` VARCHAR(32) NOT NULL PRIMARY KEY, `essences` VARCHAR(100) NOT NULL"
    .. ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='RustWrath alchemy (essences): each effect''s recipe, essence:ratio,...'")
CharDBQuery("CREATE TABLE IF NOT EXISTS `rw_alch2_reagent` ("
    .. "`guid` INT UNSIGNED NOT NULL, `entry` INT UNSIGNED NOT NULL, `essence` VARCHAR(8) NOT NULL,"
    .. " `amount_known` SMALLINT NULL, PRIMARY KEY (`guid`, `entry`, `essence`)"
    .. ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='RustWrath alchemy: essences a character found on reagents'")
CharDBQuery("CREATE TABLE IF NOT EXISTS `rw_alch2_effect` ("
    .. "`guid` INT UNSIGNED NOT NULL, `effect` VARCHAR(32) NOT NULL, PRIMARY KEY (`guid`, `effect`)"
    .. ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='RustWrath alchemy: effects a character discovered'")
CharDBQuery("CREATE TABLE IF NOT EXISTS `rw_alch2_catalyst` ("
    .. "`guid` INT UNSIGNED NOT NULL, `entry` INT UNSIGNED NOT NULL, PRIMARY KEY (`guid`, `entry`)"
    .. ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='RustWrath alchemy: hidden catalyst properties a character found'")
CharDBQuery("CREATE TABLE IF NOT EXISTS `rw_alch2_note` ("
    .. "`guid` INT UNSIGNED NOT NULL, `entry` INT UNSIGNED NOT NULL, `text` VARCHAR(200) NOT NULL,"
    .. " PRIMARY KEY (`guid`, `entry`)"
    .. ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='RustWrath alchemy: notebook notes'")
CharDBQuery("CREATE TABLE IF NOT EXISTS `rw_alch2_flag` ("
    .. "`guid` INT UNSIGNED NOT NULL, `flag` VARCHAR(16) NOT NULL, PRIMARY KEY (`guid`, `flag`)"
    .. ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='RustWrath alchemy: one-time notices a character has seen'")

local function world_value(name)
    local q = WorldDBQuery("SELECT `value` FROM `rw_alch2_world` WHERE `name` = '" .. name .. "'")
    return q and q:GetString(0) or nil
end

local function load_seed()
    local seed = world_value("seed")
    if seed then
        return seed
    end
    seed = string.format("%08x%08x", os.time() % 4294967296, math.random(0, 2147483646))
    WorldDBQuery("INSERT IGNORE INTO `rw_alch2_world` (`name`, `value`) VALUES ('seed', '" .. seed .. "')")
    log("new server seed")
    return world_value("seed") or seed
end

local SEED = load_seed()

-- Deterministic numbers from the seed: FNV-1a over the key, 32 bits, kept exact in doubles
-- (16777619 = 2^24 + 403, so the product is split to stay under 2^53).
local function fnv(text)
    local h = 2166136261
    for i = 1, #text do
        h = bit32.bxor(h, text:byte(i))
        h = ((h % 256) * 16777216 + h * 403) % 4294967296
    end
    return h
end

local function hash(...)
    local parts = { SEED, ... }
    for i = 1, #parts do
        parts[i] = tostring(parts[i])
    end
    return fnv(table.concat(parts, "|"))
end

local function rand(...)
    return hash(...) / 4294967296
end

local function randint(lo, hi, ...)
    return lo + math.floor(rand(...) * (hi - lo + 1))
end

-- Two independent 32-bit hashes as 16 hex digits: item identities.
local function fnv16(text)
    local h1, h2 = 2166136261, 16777619
    for i = 1, #text do
        local c = text:byte(i)
        h1 = bit32.bxor(h1, c)
        h1 = ((h1 % 65536) * 16777619 + math.floor(h1 / 65536) * ((16777619 * 65536) % 4294967296)) % 4294967296
        h2 = bit32.bxor(h2, (c + i) % 256)
        h2 = ((h2 % 65536) * 403 + math.floor(h2 / 65536) * ((403 * 65536) % 4294967296) + i) % 4294967296
    end
    return string.format("%08x%08x", h1, h2)
end

-- The data, indexed on first use, and the seeded recipes -----------------------------------------

local C -- built by catalog()

local function word_set(name)
    local set = {}
    for w in tostring(name):lower():gsub("[^%a]", " "):gmatch("%a+") do
        set[w] = true
    end
    return set
end

local function has_word(set, word)
    return set[word] or set[word .. "s"] or set[word .. "es"]
end

-- Recipes: every effect has its anchor; the seed rolls its size (one single-essence recipe per
-- anchor at most), partners and ratios. No two recipes share an essence set.
-- The essence set of a recipe ("decay+heat") and its exact shape ("decay+heat=1:2", ratios in
-- lowest terms). Two recipes may share a set but never a shape: the pot's proportions pick the
-- closest shape (see form_pot).
local function gcd(a, b)
    while b > 0 do
        a, b = b, a % b
    end
    return a
end

local function recipe_keys(essences, ratio)
    local sorted = {}
    for _, e in ipairs(essences) do
        table.insert(sorted, e)
    end
    table.sort(sorted)
    local g = 0
    for _, e in ipairs(sorted) do
        g = gcd(ratio[e], g)
    end
    local parts = {}
    for _, e in ipairs(sorted) do
        table.insert(parts, tostring(math.floor(ratio[e] / math.max(1, g)))) -- Lua 5.2: no //
    end
    local set = table.concat(sorted, "+")
    return set, set .. "=" .. table.concat(parts, ":")
end

local function encode_recipe(essences, ratio)
    local parts = {}
    for _, e in ipairs(essences) do
        table.insert(parts, e .. ":" .. ratio[e])
    end
    return table.concat(parts, ",")
end

-- A unique row writes its own recipe essences: four or five distinct, known ones (wave 10a).
-- Anything else keeps the ordinary seeded 1-3 essence roll.
local function unique_essences(eff, valid)
    if eff.unique ~= true or type(eff.essences) ~= "table" then
        return nil
    end
    local list, seen = {}, {}
    for _, e in ipairs(eff.essences) do
        if valid[e] and not seen[e] then
            seen[e] = true
            table.insert(list, e)
        end
    end
    if #list < K.UNIQUE_MIN or #list > K.UNIQUE_MAX then
        log("data: unique " .. eff.id .. " needs " .. K.UNIQUE_MIN .. "-" .. K.UNIQUE_MAX
            .. " essences; it gets an ordinary recipe")
        return nil
    end
    return list
end

-- A unique's ratios roll from its own id, like every other recipe. Eight unique rows share their
-- essence set with another unique, so a shape already used by an equal set is skipped: the seeded
-- roll first, then a bounded walk over every small ratio for the improbable all-collide case.
local function roll_unique_ratio(eff, essences, used_shape)
    local last
    for try = 1, 200 do
        local ratio = {}
        for _, e in ipairs(essences) do
            ratio[e] = randint(1, K.RATIO_MAX, "uratio", eff.id, e, try)
        end
        local _, shape = recipe_keys(essences, ratio)
        if not used_shape[shape] then
            return ratio
        end
        last = ratio
    end
    local ratio = {}
    local function walk(i)
        if i > #essences then
            local _, shape = recipe_keys(essences, ratio)
            return not used_shape[shape]
        end
        for n = 1, K.RATIO_MAX do
            ratio[essences[i]] = n
            if walk(i + 1) then
                return true
            end
        end
        return false
    end
    if walk(1) then
        return ratio
    end
    return last
end

-- A stored recipe row: "essence:ratio,..." with exact, distinct essences.
local function parse_recipe(text, valid)
    local essences, ratio, ok = {}, {}, text ~= nil and text ~= ""
    for pair in (text or ""):gmatch("[^,]+") do
        local e, n = pair:match("^(%a+):(%d+)$")
        if e and valid[e] and not ratio[e] then
            table.insert(essences, e)
            ratio[e] = tonumber(n)
        else
            ok = false
        end
    end
    return ok, essences, ratio
end

local function same_essences(list, essences)
    if #list ~= #essences then
        return false
    end
    local want = {}
    for _, e in ipairs(list) do
        want[e] = true
    end
    for _, e in ipairs(essences) do
        if not want[e] then
            return false
        end
    end
    return true
end

-- Stored recipes are used as they are; an effect without one rolls it from its own id (never from
-- its place in the list, so adding effects can't change another's roll) and stores it. Free
-- essence sets are tried first; when the anchor's sets run out, a used set with a new shape.
-- Unique rows are the exception: their essences are authored, and a stored unique row that does
-- not match them (or has fewer than four essences) is replaced. Uniques were never live, so no
-- player ever saw the old row.
local function build_recipes()
    local valid = {}
    for _, e in ipairs(C.essence_list) do
        valid[e.id] = true
    end
    local stored = {}
    local q = WorldDBQuery("SELECT `effect`, `essences` FROM `rw_alch2_recipe`")
    if q then
        repeat
            stored[q:GetString(0)] = q:GetString(1)
        until not q:NextRow()
    end
    local used_set, used_shape, single_of = {}, {}, {}
    local function add(eff, essences, ratio)
        local set, shape = recipe_keys(essences, ratio)
        used_set[set], used_shape[shape] = true, true
        if #essences == 1 then
            single_of[essences[1]] = true
        end
        local recipe = { id = eff.id, effect = eff, essences = essences, ratio = ratio, size = #essences,
            set = set, shape = shape, order = #C.recipes + 1 }
        table.insert(C.recipes, recipe)
        table.insert(C.by_size[recipe.size], recipe)
        C.recipe[eff.id] = recipe
    end
    local function store(eff, essences, ratio, replace)
        local sql = replace
            and "REPLACE INTO `rw_alch2_recipe` (`effect`, `essences`) VALUES ('%s', '%s')"
            or "INSERT IGNORE INTO `rw_alch2_recipe` (`effect`, `essences`) VALUES ('%s', '%s')"
        WorldDBQuery(string.format(sql, eff.id, encode_recipe(essences, ratio)))
    end
    -- Stored first, so the rolls below avoid them.
    local missing = {}
    for _, eff in ipairs(C.effect_list) do
        local uniques = unique_essences(eff, valid)
        local ok, essences, ratio = parse_recipe(stored[eff.id], valid)
        if uniques then
            if ok and same_essences(uniques, essences) then
                add(eff, essences, ratio)
            else
                ratio = roll_unique_ratio(eff, uniques, used_shape)
                add(eff, uniques, ratio)
                store(eff, uniques, ratio, true)
            end
        elseif ok and #essences > 0 then
            add(eff, essences, ratio)
        else
            table.insert(missing, eff)
        end
    end
    for _, eff in ipairs(missing) do
        local anchor = eff.anchor
        local size
        if not single_of[anchor] and rand("single", eff.id) < K.SINGLE_CHANCE then
            size = 1
        else
            size = rand("size", eff.id) < K.SIZE2_CHANCE and 2 or 3
        end
        local essences, ratio
        for try = 1, 600 do
            local want = (size == 1 and try > 1) and 2 or size
            essences, ratio = { anchor }, {}
            local picked = { [anchor] = true }
            for n = 1, 60 do
                if #essences >= want then
                    break
                end
                local e = C.essence_list[randint(1, #C.essence_list, "partner", eff.id, try, n)].id
                if not picked[e] then
                    picked[e] = true
                    table.insert(essences, e)
                end
            end
            for _, e in ipairs(essences) do
                ratio[e] = randint(1, K.RATIO_MAX, "ratio", eff.id, e, try)
            end
            local set, shape = recipe_keys(essences, ratio)
            -- A free set first; after 200 tries a used set with a shape of its own will do.
            if not used_shape[shape] and (not used_set[set] or try > 200) then
                break
            end
        end
        add(eff, essences, ratio)
        store(eff, essences, ratio, false)
    end
end

local function catalog()
    if C then
        return C
    end
    local data = RUSTWRATH_ALCHEMY_DATA
    if type(data) ~= "table" or data.version ~= 2 then
        return nil
    end
    C = { data = data, essence = {}, essence_list = {}, category = {}, effect = {}, effect_list = {},
        base = {}, base_item = {}, cat = {}, modifier = data.modifiers, recipes = {}, recipe = {},
        by_size = { {}, {}, {}, {}, {} } } -- sizes 1-5: 5 and 4 are the hidden uniques
    for _, cat in ipairs(data.categories) do
        C.category[cat.id] = cat
    end
    for i, e in ipairs(data.essences) do
        e.index = i
        C.essence[e.id] = e
        table.insert(C.essence_list, e)
    end
    for _, eff in ipairs(data.effects) do
        if C.essence[eff.anchor] then
            C.effect[eff.id] = eff
            table.insert(C.effect_list, eff)
        else
            log("data: effect " .. eff.id .. " has an unknown anchor; skipped")
        end
    end
    for _, base in ipairs(data.bases) do
        C.base[base.id] = base
        C.base_item[base.item] = base
    end
    for _, c in ipairs(data.catalysts) do
        local m = data.modifiers[c.modifier]
        if m then
            C.cat[c.entry] = { entry = c.entry, modifier = c.modifier, rarity = c.rarity, text = m.text,
                brew = m.brew and true or false, legendary = c.rarity == "legendary",
                new = c.new, clone = c.clone, name = c.name, description = c.description }
        end
    end
    build_recipes()
    local sizes = {}
    for size = 1, #C.by_size do
        sizes[size] = #C.by_size[size]
    end
    log(string.format("data v%d: %d essences, %d effects, %d recipes (%s by size)", data.version,
        #C.essence_list, #C.effect_list, #C.recipes, table.concat(sizes, "/")))
    return C
end

-- Items made by this script (filled by load_items and make_item) ---------------------------------

local ITEMS = {} -- entry -> { kind, form, effects, mods, vol, essence, amount, modifier, rarity, name }
local THROWN = {} -- entry -> true: a flask, smoke or trap whose use spell is the aimed throw
local PENDING = {} -- player guid low -> { brew, base, entry }: a throw waiting for its cast's point
local COOL = {} -- player guid low -> { [item entry] = when it may be used again (now_ms) }
local WINDOW = {} -- player guid low -> true: the client said HELLO this session
local KNOW = {} -- player guid low -> knowledge cache (know())
local STATE = { cats_ready = false, old_entries = {}, reset_max_guid = 0 }

-- Reagents --------------------------------------------------------------------------------------

local PROFILE = {} -- entry -> profile, or false when the item is not a reagent

local function category_of(words, class, sub)
    local d = C.data
    local first = d.category_by_class_first[class .. ":" .. sub] or d.category_by_class_first[tostring(class)]
    if first then
        return first
    end
    for _, group in ipairs(d.category_keywords) do
        for _, w in ipairs(group.words) do
            if has_word(words, w) then
                return group.cat
            end
        end
    end
    return d.category_by_class[class .. ":" .. sub] or d.category_by_class[tostring(class)] or "other"
end

local function main_from_name(words)
    for _, group in ipairs(C.data.main_keywords) do
        for _, w in ipairs(group.words) do
            if has_word(words, w) then
                return group.essence
            end
        end
    end
    return nil
end

local function is_catalyst(entry)
    return C.cat[entry] ~= nil or (ITEMS[entry] ~= nil and ITEMS[entry].kind == "catx")
end

-- A reagent's profile: { entry, name, category, list = { {id, amount}, ... } (main first),
-- hidden = { modifier, rarity } or nil, extract = true for an extract }.
local function profile(entry)
    entry = tonumber(entry)
    if not entry or not catalog() then
        return nil
    end
    local item = ITEMS[entry]
    if item then
        if item.kind == "extract" then
            return { entry = entry, name = item.name, category = "extract", extract = true,
                list = { { id = item.essence, amount = item.amount } } }
        end
        return nil
    end
    -- This script's own items are never cached: an extract may be loaded or made later.
    if entry >= K.OWN_FIRST and entry <= K.OWN_LAST then
        return nil
    end
    if PROFILE[entry] ~= nil then
        return PROFILE[entry] or nil
    end
    PROFILE[entry] = false
    if C.base_item[entry] or C.cat[entry] then
        return nil
    end
    local template = GetItemTemplate(entry)
    if not template then
        return nil
    end
    local class, sub, iq = template:GetClass(), template:GetSubClass(), template:GetQuality()
    if not K.ELIGIBLE_CLASS[class] or iq >= 5 then
        return nil
    end
    local name = template:GetName()
    local words = word_set(name)
    local cat_id = category_of(words, class, sub)
    local cat = C.data.reagent_categories[cat_id] or C.data.reagent_categories.other
    local authored = C.data.reagents[entry]
    local main = (authored and C.essence[authored.main] and authored.main) or main_from_name(words) or cat.main
    local band = K.MAIN_BY_QUALITY[math.min(iq, 4)]
    local amount = randint(band[1], band[2], "main", entry)
    local level = template:GetItemLevel()
    for _, row in ipairs(K.MAIN_LEVEL_BONUS) do
        if level >= row[1] then
            amount = amount + row[2]
            break
        end
    end
    if cat.own then
        amount = amount + K.MOTE_MAIN_BONUS
    end
    amount = math.min(K.AMOUNT_MAX, amount)
    local p = { entry = entry, name = name, category = cat_id, list = { { id = main, amount = amount } } }
    local have = { [main] = true }
    local roll = randint(0, 99, "secondaries", entry)
    local count = roll < K.SECONDARY_COUNT[1] and 0 or (roll < K.SECONDARY_COUNT[2] and 1 or 2)
    for i = 1, count do
        local pick
        for t = 1, 40 do
            local e
            if #cat.lean > 0 and rand("lean", entry, i, t) < K.SECONDARY_LEAN then
                e = cat.lean[randint(1, #cat.lean, "lean-pick", entry, i, t)]
            else
                e = C.essence_list[randint(1, #C.essence_list, "any-pick", entry, i, t)].id
            end
            if C.essence[e] and not have[e] then
                pick = e
                break
            end
        end
        if pick then
            have[pick] = true
            -- Bigger magnitudes are rarer.
            local m = 1 + math.floor(rand("magnitude", entry, i) ^ 2 * K.SECONDARY_MAX)
            local a
            if rand("negative", entry, i) < K.SECONDARY_NEGATIVE then
                a = -math.min(m, -K.AMOUNT_MIN)
            else
                a = math.min(m, math.max(1, amount - 1))
            end
            table.insert(p.list, { id = pick, amount = a })
        end
    end
    if rand("hidden", entry) < K.HIDDEN_CHANCE then
        local mods = C.data.hidden_modifiers
        p.hidden = { modifier = mods[randint(1, #mods, "hidden-modifier", entry)],
            rarity = rand("hidden-rarity", entry) < K.HIDDEN_LEGENDARY and "legendary" or "rare" }
    end
    PROFILE[entry] = p
    return p
end

local function amount_of(p, essence)
    for _, e in ipairs(p.list) do
        if e.id == essence then
            return e.amount
        end
    end
    return 0
end

-- Players ---------------------------------------------------------------------------------------

-- A character holding an alchemy test kit's crate (rustwrath_test_crate.lua, `.testkit alchemy`)
-- brews as a master with no station near, for as long as the crate lasts: testing the pot needs
-- neither the profession nor a lab. Nothing is taught: the skill is only read as this.
K.TEST_SKILL = 300
local function testing(player)
    return type(rustwrath_test_alchemist) == "function" and rustwrath_test_alchemist(player) == true
end

local function skill_of(player)
    local skill = C and C.data.skill or 171
    local known = player:HasSkill(skill) and player:GetSkillValue(skill) or 0
    if testing(player) then
        return math.max(known, K.TEST_SKILL)
    end
    return known
end

local function combined_skill(player)
    local total = 0
    for _, s in ipairs(C and C.data.combined_skills or {}) do
        if player:HasSkill(s) then
            total = total + player:GetSkillValue(s)
        end
    end
    return total
end

-- { active cap, tier cap, vessel cap } for an Alchemy skill.
local function skill_row(skill)
    for _, row in ipairs(K.SKILL_ROWS) do
        if skill >= row[1] then
            return row[2], row[3], row[4]
        end
    end
    local last = K.SKILL_ROWS[#K.SKILL_ROWS]
    return last[2], last[3], last[4]
end

-- Cooking fires and alchemy labs: every spell-focus object with one of the two focus ids.
local STATION = {}
do
    local query = WorldDBQuery(string.format(
        "SELECT `entry` FROM `gameobject_template` WHERE `type` = %d AND `Data0` IN (%d, %d)",
        EV.GAMEOBJECT_TYPE_SPELL_FOCUS, K.FOCUS_COOKING_FIRE, K.FOCUS_ALCHEMY_LAB))
    local n = 0
    if query then
        repeat
            STATION[query:GetUInt32(0)] = true
            n = n + 1
        until not query:NextRow()
    end
    log(n .. " cooking fire and alchemy lab objects")
end

-- Chests and fishing pools: a small extra chance for a rare catalyst when one of their items is
-- looted (type 3 is a chest, 25 a fishing hole).
local LOOT_GO = {}
do
    local query = WorldDBQuery("SELECT `entry` FROM `gameobject_template` WHERE `type` = 3 OR `type` = 25")
    local n = 0
    if query then
        repeat
            LOOT_GO[query:GetUInt32(0)] = true
            n = n + 1
        until not query:NextRow()
    end
    log(n .. " chest and fishing-pool objects")
end

local function at_station(player)
    if testing(player) then
        return true
    end
    for _, go in ipairs(player:GetGameObjectsInRange(K.STATION_RANGE) or {}) do
        if STATION[go:GetEntry()] then
            return true
        end
    end
    return false
end

local function panel(player, line)
    player:SendAddonMessage(PREFIX, line, EV.CHAT_MSG_WHISPER, player)
end

local function say(player, text)
    player:SendBroadcastMessage(TAG .. text)
end

-- Plain text under the chat cap, without TABs or UI escapes.
local function plain(text, limit)
    return (tostring(text):gsub("|", "/"):gsub("[\t\r\n]", " ")):sub(1, limit or 220)
end

-- A protocol field inside a list: none of the separators : | ; , TAB.
local function field_text(text, limit)
    return (tostring(text):gsub("[:|;,\t\r\n]", " ")):sub(1, limit or 120)
end

local function item_name(entry)
    local template = GetItemTemplate(entry)
    return template and template:GetName() or ("item " .. entry)
end

local function result(player, ok, text)
    panel(player, "RESULT\t" .. (ok and 1 or 0) .. "\t" .. plain(text))
end

local function send_lines(player, ok, text, chat)
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        if line ~= "" then
            result(player, ok, line)
            if chat then
                say(player, line)
            end
        end
    end
end

local function skill_point(player)
    local skill = C.data.skill
    if player:HasSkill(skill) and player:GetSkillValue(skill) < player:GetMaxSkillValue(skill) then
        player:AdvanceSkill(skill, 1)
        return true
    end
    return false
end

-- Gives `count` of an item; what doesn't fit comes by mail. Returns how many reached the bags.
local function give(player, entry, count)
    local before = player:GetItemCount(entry, true)
    player:AddItem(entry, count)
    local got = player:GetItemCount(entry, true) - before
    if got < count then
        SendMail("Alchemy", "Your bags were full, so the rest came by mail.", player:GetGUIDLow(), 0,
            EV.MAIL_STATIONERY_DEFAULT, 0, 0, 0, entry, count - got)
    end
    return got
end

-- Reagents, catalysts and vessels count from the bags, the Junk Bag (rustwrath_junk_bag.lua) and
-- the Catalyst Bag (rustwrath_catalyst_bag.lua), and are used up from those two first. Without
-- those scripts, the bags alone.
local function side_bags()
    return { RustWrathCatalystBag or false, RustWrathJunkBag or false }
end

local function have(player, entry)
    local n = player:GetItemCount(entry)
    for _, J in ipairs(side_bags()) do
        if type(J) == "table" and type(J.count) == "function" then
            n = n + J.count(player, entry)
        end
    end
    return n
end

local function use_up(player, entry, n)
    for _, J in ipairs(side_bags()) do
        if n > 0 and type(J) == "table" and type(J.take) == "function" then
            n = n - J.take(player, entry, n)
        end
    end
    if n > 0 then
        player:RemoveItem(entry, n)
    end
end

-- The world-update slot for anything that changes items, auras or the world (rw_native contract).
local function later(player, fn, ms)
    local guid = player:GetGUID()
    CreateLuaEvent(function()
        local p = GetPlayerByGUID(guid)
        if p then
            fn(p)
        end
    end, ms or 1, 1)
end

-- Knowledge -------------------------------------------------------------------------------------
-- Cached per character (loaded once, synchronously); writes go to the DB and the cache together,
-- so a reply never reads a write that hasn't landed yet.

local function know(player)
    local guid = player:GetGUIDLow()
    local k = KNOW[guid]
    if k then
        return k
    end
    k = { reagents = {}, effects = {}, cats = {} }
    local q = CharDBQuery("SELECT `entry`, `essence`, `amount_known` FROM `rw_alch2_reagent` WHERE `guid` = " .. guid)
    if q then
        repeat
            local entry = q:GetUInt32(0)
            k.reagents[entry] = k.reagents[entry] or {}
            k.reagents[entry][q:GetString(1)] = q:IsNull(2) and true or q:GetInt32(2)
        until not q:NextRow()
    end
    q = CharDBQuery("SELECT `effect` FROM `rw_alch2_effect` WHERE `guid` = " .. guid)
    if q then
        repeat
            k.effects[q:GetString(0)] = true
        until not q:NextRow()
    end
    q = CharDBQuery("SELECT `entry` FROM `rw_alch2_catalyst` WHERE `guid` = " .. guid)
    if q then
        repeat
            k.cats[q:GetUInt32(0)] = true
        until not q:NextRow()
    end
    KNOW[guid] = k
    return k
end

-- Learns an essence on a reagent; `amount` nil = without its amount. Returns true when it is new.
local function learn_essence(player, entry, essence, amount)
    local k = know(player)
    local r = k.reagents[entry]
    if not r then
        r = {}
        k.reagents[entry] = r
    end
    local old = r[essence]
    local guid = player:GetGUIDLow()
    if amount == nil then
        if old ~= nil then
            return false
        end
        r[essence] = true
        CharDBExecute(string.format("INSERT IGNORE INTO `rw_alch2_reagent` (`guid`, `entry`, `essence`, `amount_known`)"
            .. " VALUES (%d, %d, '%s', NULL)", guid, entry, essence))
        return true
    end
    if old == amount then
        return false
    end
    r[essence] = amount
    CharDBExecute(string.format("INSERT INTO `rw_alch2_reagent` (`guid`, `entry`, `essence`, `amount_known`)"
        .. " VALUES (%d, %d, '%s', %d) ON DUPLICATE KEY UPDATE `amount_known` = %d", guid, entry, essence, amount, amount))
    return true
end

local function learn_effect(player, id)
    local k = know(player)
    if k.effects[id] then
        return false
    end
    k.effects[id] = true
    CharDBExecute(string.format("INSERT IGNORE INTO `rw_alch2_effect` (`guid`, `effect`) VALUES (%d, '%s')",
        player:GetGUIDLow(), id))
    return true
end

local function learn_catalyst(player, entry)
    local k = know(player)
    if k.cats[entry] then
        return false
    end
    k.cats[entry] = true
    CharDBExecute(string.format("INSERT IGNORE INTO `rw_alch2_catalyst` (`guid`, `entry`) VALUES (%d, %d)",
        player:GetGUIDLow(), entry))
    return true
end

local function hidden_text(h)
    local m = C.modifier[h.modifier]
    local text = (m and m.name or h.modifier) .. " - " .. (m and m.text or "")
    if h.rarity == "legendary" then
        text = text .. " - and one more effect activates"
    end
    return text
end

-- The KNOWN line for one reagent, or nil when nothing about it is known.
local function known_line(player, entry)
    local k = know(player)
    local r = k.reagents[entry]
    local parts = {}
    if r then
        for _, e in ipairs(C.essence_list) do
            local v = r[e.id]
            if v ~= nil then
                table.insert(parts, e.id .. ":" .. (v == true and "?" or tostring(v)))
            end
        end
    end
    local text = table.concat(parts, ",")
    if k.cats[entry] then
        local p = profile(entry)
        if p and p.hidden then
            text = text .. ";cat=" .. p.hidden.rarity .. ":" .. field_text(hidden_text(p.hidden))
        end
    end
    if text == "" then
        return nil
    end
    return "KNOWN\t" .. entry .. "\t" .. text
end

local function send_known(player, entries)
    for _, entry in ipairs(entries) do
        local line = known_line(player, entry)
        if line then
            panel(player, line)
        end
    end
end

local function send_all_known(player)
    local k = know(player)
    local entries, seen = {}, {}
    for entry in pairs(k.reagents) do
        seen[entry] = true
        table.insert(entries, entry)
    end
    for entry in pairs(k.cats) do
        if not seen[entry] then
            table.insert(entries, entry)
        end
    end
    table.sort(entries)
    send_known(player, entries)
    panel(player, "KNOWN_END")
end

-- Every catalyst: the common and uncommon existing items, Potent and Impotent, and the catalyst
-- extracts made so far. Sent in lines under the chat cap.
local function send_cats(player)
    local fields = {}
    local entries = {}
    for entry in pairs(C.cat) do
        table.insert(entries, entry)
    end
    for entry, item in pairs(ITEMS) do
        if item.kind == "catx" then
            table.insert(entries, entry)
        end
    end
    table.sort(entries)
    for _, entry in ipairs(entries) do
        local c = C.cat[entry]
        local modifier, rarity, text
        if c then
            modifier, rarity, text = c.modifier, c.rarity, c.text
        else
            local item = ITEMS[entry]
            modifier, rarity = item.modifier, item.rarity
            text = hidden_text(item)
        end
        table.insert(fields, entry .. ":" .. modifier .. ":" .. rarity .. ":" .. field_text(text))
    end
    local line = ""
    for _, f in ipairs(fields) do
        if line ~= "" and #line + #f + 1 > 200 then
            panel(player, "CATS\t" .. line)
            line = ""
        end
        line = (line == "" and f) or (line .. "|" .. f)
    end
    if line ~= "" then
        panel(player, "CATS\t" .. line)
    end
end

local PAGES -- the primer, built on first use

local function primer_count()
    return PAGES and #PAGES or 0
end

local build_primer -- defined with the primer below

local function send_state(player)
    if not catalog() then
        return
    end
    if not PAGES then
        build_primer()
    end
    local skill = skill_of(player)
    local active, tier, vessels = skill_row(skill)
    panel(player, table.concat({ "STATE", at_station(player) and 1 or 0, skill, active, tier, vessels,
        combined_skill(player), player:GetGMRank() > 0 and 1 or 0, primer_count() }, "\t"))
end

-- The pot ---------------------------------------------------------------------------------------

-- An item entry from the client: a whole number in uint32 range, else 0 (no such item). ALE's
-- uint32 checks raise a Lua error on a negative or huge number.
local function entry_of(text)
    local n = tonumber(text)
    if n and n >= 1 and n < 4294967296 then
        return math.floor(n)
    end
    return 0
end

-- Reads a PREVIEW or BREW request: fields after the verb.
local function parse_pot(f)
    local pot = { form = f[2] or "", vessels = math.floor(tonumber(f[3]) or 0), reagents = {}, catalysts = {} }
    local mode, i = nil, 4
    while i <= #f and i < 64 do
        local t = f[i]
        if t == "R" or t == "C" then
            mode = t
            i = i + 1
        elseif t == "" then
            i = i + 1
        elseif mode == "R" then
            table.insert(pot.reagents, { entry = entry_of(t), units = math.floor(tonumber(f[i + 1]) or 0) })
            i = i + 2
        elseif mode == "C" then
            table.insert(pot.catalysts, entry_of(t))
            i = i + 1
        else
            i = i + 1
        end
    end
    return pot
end

local function catalyst_def(entry)
    local c = C.cat[entry]
    if c then
        return c
    end
    local item = ITEMS[entry]
    if item and item.kind == "catx" then
        local m = C.modifier[item.modifier]
        return { entry = entry, modifier = item.modifier, rarity = item.rarity, brew = m and m.brew or false,
            legendary = item.rarity == "legendary" }
    end
    return nil
end

-- Checks a pot against the rules and the player's bags. Fills pot.base, the reagents' profiles
-- and pot.cats. Returns true or nil, reason.
local function check_pot(player, pot)
    local skill = skill_of(player)
    local _, _, vessel_cap = skill_row(skill)
    local form = tonumber(pot.form) and C.base_item[tonumber(pot.form)] or C.base[pot.form]
    if not form then
        return nil, "Put a stack of vessels in the form slot: it decides what you make."
    end
    pot.base = form
    if pot.vessels < 1 or pot.vessels > vessel_cap then
        return nil, string.format("Your Alchemy allows 1 to %d vessels per pot.", vessel_cap)
    end
    if #pot.reagents == 0 then
        return nil, "Put at least one reagent in the pot."
    end
    if #pot.reagents > K.REAGENT_SLOTS then
        return nil, "The pot has " .. K.REAGENT_SLOTS .. " reagent slots."
    end
    if #pot.catalysts > K.CATALYST_SLOTS then
        return nil, "The pot has " .. K.CATALYST_SLOTS .. " catalyst slots."
    end
    local seen = {}
    for _, slot in ipairs(pot.reagents) do
        if seen[slot.entry] then
            return nil, "Each reagent goes in one slot."
        end
        seen[slot.entry] = true
        if slot.units < 1 or slot.units > K.MAX_UNITS then
            return nil, "Each reagent slot takes 1 to " .. K.MAX_UNITS .. " units."
        end
        local p = profile(slot.entry)
        if not p then
            if is_catalyst(slot.entry) then
                return nil, item_name(slot.entry) .. " is a catalyst: it goes in a catalyst slot."
            end
            return nil, item_name(slot.entry) .. " isn't a reagent."
        end
        slot.p = p
        if have(player, slot.entry) < slot.units then
            return nil, "You don't have " .. slot.units .. " " .. p.name .. "."
        end
    end
    pot.cats = {}
    local need = {}
    for _, entry in ipairs(pot.catalysts) do
        local c = catalyst_def(entry)
        if not c then
            return nil, item_name(entry) .. " isn't a catalyst."
        end
        need[entry] = (need[entry] or 0) + 1
        if have(player, entry) < need[entry] then
            return nil, "You don't have " .. need[entry] .. " " .. item_name(entry) .. "."
        end
        -- A copy per slot: forming marks redundant copies on it.
        table.insert(pot.cats, { entry = c.entry, modifier = c.modifier, rarity = c.rarity, brew = c.brew,
            legendary = c.legendary })
    end
    return true
end

local function tier_of(sets, single)
    local bands = single and K.TIER_MIN_SINGLE or K.TIER_MIN
    local tier = 0
    for t, min in ipairs(bands) do
        if sets >= min then
            tier = t
        end
    end
    return tier
end

-- The most sets a tier holds (for the clamp).
local function tier_top(tier, single)
    local bands = single and K.TIER_MIN_SINGLE or K.TIER_MIN
    return bands[tier + 1] and (bands[tier + 1] - 1) or math.huge
end

-- Forms a checked pot. Returns { formed = ranked { recipe, sets, tier, active }, active = {...},
-- mods = { id = true } (brew modifiers), pot_mods = { id = true } (cap and mixing catalysts),
-- vol, parts, leftover, negative }.
local function form_pot(pot, skill)
    local r = { formed = {}, active = {}, mods = {}, mod_list = {}, redundant = {}, pot_mods = {},
        cap_notes = {}, parts = { negative = 0, clamp = 0, overload = 0, leftover = 0, dropped = 0 } }
    -- Catalysts: Potent and Impotent move the active cap; a legendary catalyst counts as Potent;
    -- brew modifiers travel with the brew; the rest (cap and mixing catalysts) act here.
    local potent, seen = 0, {}
    for _, c in ipairs(pot.cats) do
        if c.modifier == "potent" then
            potent = potent + 1
        elseif c.modifier == "impotent" then
            potent = potent - 1
        else
            if seen[c.modifier] then
                c.redundant = not c.legendary
                table.insert(r.redundant, c)
            else
                seen[c.modifier] = true
                if c.brew then
                    r.mods[c.modifier] = true
                    table.insert(r.mod_list, c.modifier)
                else
                    r.pot_mods[c.modifier] = true
                end
            end
            if c.legendary then
                potent = potent + 1
            end
        end
    end
    table.sort(r.mod_list)
    r.stabiliser, r.wild = seen.stabiliser or false, seen.wild or false
    local function has(id)
        return r.pot_mods[id] == true
    end

    -- Mixing catalysts work on the essences before any recipe forms. Copper Mirror copies the
    -- heaviest reagent and eats the lightest as its fee (only when there are two or more slots;
    -- one slot has no other reagent to take).
    local copy_slot, eat_slot
    if has("copper_mirror") and #pot.reagents >= 2 then
        local lo, hi = nil, nil
        for i, slot in ipairs(pot.reagents) do
            local weight = 0
            for _, e in ipairs(slot.p.list) do
                weight = weight + slot.units * math.max(0, e.amount)
            end
            if not lo or weight < lo.w then lo = { slot = i, w = weight } end
            if not hi or weight > hi.w then hi = { slot = i, w = weight } end
        end
        copy_slot, eat_slot = hi.slot, lo.slot
        if copy_slot == eat_slot then -- two equal weights: copy one and eat the other
            eat_slot = (copy_slot == 1) and 2 or 1
        end
    end
    -- Totals.
    local totals, keys = {}, {}
    for i, slot in ipairs(pot.reagents) do
        table.insert(keys, slot.entry .. "x" .. slot.units)
        if i ~= eat_slot then
            for _, e in ipairs(slot.p.list) do
                totals[e.id] = (totals[e.id] or 0) + slot.units * e.amount
            end
            if i == copy_slot then -- a second helping of the same reagent
                for _, e in ipairs(slot.p.list) do
                    totals[e.id] = (totals[e.id] or 0) + slot.units * e.amount
                end
            end
        end
    end
    table.sort(keys)
    for _, c in ipairs(pot.cats) do
        table.insert(keys, "c" .. c.entry)
    end
    local potkey = table.concat(keys, ",")

    -- Double Essence doubles the largest total; Hinge Stone swaps the two largest. Both look at
    -- magnitude, so a big negative (a canceller) is still the largest thing in the pot.
    local function biggest(skip)
        local best, magnitude = nil, -1
        for _, e in ipairs(C.essence_list) do
            local v = totals[e.id] or 0
            if not (skip and skip[e.id]) and math.abs(v) > magnitude then
                best, magnitude = e.id, math.abs(v)
            end
        end
        return best
    end
    if has("double_essence") then
        local e = biggest()
        if e then
            totals[e] = (totals[e] or 0) * 2
        end
    end
    if has("hinge_stone") then
        local a = biggest()
        local b = a and biggest({ [a] = true })
        if a and b then
            totals[a], totals[b] = totals[b], totals[a]
        end
    end

    r.negative = {}
    for e, v in pairs(totals) do
        if v < 0 then
            r.parts.negative = r.parts.negative - v
            r.negative[e] = -v
            totals[e] = 0
        end
    end
    -- Recipes use essences up: hidden uniques (five, then four essences), then three, two, one;
    -- within a size the one that forms the most sets goes first. Recipes sharing an essence set
    -- compete on proportions: only the shape closest to the pot's own mix of those essences may
    -- form.
    local done = {}
    local function misfit(recipe)
        local have, want = 0, 0
        for _, e in ipairs(recipe.essences) do
            have = have + (totals[e] or 0)
            want = want + recipe.ratio[e]
        end
        local d = 0
        for _, e in ipairs(recipe.essences) do
            d = d + math.abs((totals[e] or 0) / math.max(1, have) - recipe.ratio[e] / want)
        end
        return d
    end
    for size = #C.by_size, 1, -1 do
        while true do
            local fit = {} -- essence set -> the closest-shaped recipe that can form
            for _, recipe in ipairs(C.by_size[size]) do
                if not done[recipe.id] then
                    local sets = math.huge
                    for _, e in ipairs(recipe.essences) do
                        sets = math.min(sets, math.floor((totals[e] or 0) / recipe.ratio[e]))
                    end
                    if sets > 0 then
                        local d = misfit(recipe)
                        local cur = fit[recipe.set]
                        if not cur or d < cur.d or (d == cur.d and recipe.order < cur.recipe.order) then
                            fit[recipe.set] = { recipe = recipe, sets = sets, d = d }
                        end
                    end
                end
            end
            local best, best_sets = nil, 0
            for _, recipe in ipairs(C.by_size[size]) do
                local f = fit[recipe.set]
                if f and f.recipe == recipe and f.sets > best_sets then
                    best, best_sets = recipe, f.sets
                end
            end
            if not best then
                break
            end
            done[best.id] = true
            for _, e in ipairs(best.essences) do
                totals[e] = totals[e] - best_sets * best.ratio[e]
            end
            table.insert(r.formed, { recipe = best, sets = best_sets, tier = tier_of(best_sets, best.size == 1),
                single = best.size == 1 })
        end
    end
    r.leftover = {}
    for e, v in pairs(totals) do
        if v > 0 then
            r.parts.leftover = r.parts.leftover + v
            r.leftover[e] = v
        end
    end
    -- Rank by sets; the top N activate.
    local function ranked(a, b)
        if a.sets ~= b.sets then
            return a.sets > b.sets
        end
        if a.recipe.size ~= b.recipe.size then
            return a.recipe.size > b.recipe.size
        end
        return a.recipe.order < b.recipe.order
    end
    table.sort(r.formed, ranked)

    -- Cap catalysts change which formed effects the skill wakes. Every drop and merge happens
    -- before activation, so the ranking, ties and the cap all see the final list.
    local function note(text)
        table.insert(r.cap_notes, text)
    end
    local function drop(f, why)
        f.dropped = why
        r.parts.dropped = r.parts.dropped + 1
    end
    if has("net_sieve") and #r.formed > 1 then
        -- One random formed effect is sieved out; seeded by the pot, so the preview holds.
        local pick, key = nil, nil
        for _, f in ipairs(r.formed) do
            local k = fnv(potkey .. "|sieve|" .. f.recipe.id)
            if not key or k < key then
                pick, key = f, k
            end
        end
        if pick then
            drop(pick, "net_sieve")
            note("A Net Sieve drops one effect.")
        end
    end
    if has("prune_ash") and #r.formed > 1 then
        drop(r.formed[#r.formed], "prune_ash") -- the weakest by the ranking
        note("Prune Ash drops the weakest effect and raises the rest.")
    end
    if has("fusing_salt") and #r.formed > 1 then
        local keep, eat = nil, nil
        for i = #r.formed, 1, -1 do
            local f = r.formed[i]
            if not f.dropped then
                if not eat then
                    eat = f
                elseif not keep then
                    keep = f
                    break
                end
            end
        end
        if keep and eat then
            eat.fused = true
            keep.merged = (keep.merged or 1) + (eat.merged or 1)
            keep.sets = keep.sets + eat.sets
            keep.tier = tier_of(keep.sets, keep.single)
            table.sort(r.formed, ranked)
            note("Fusing Salt merges the two weakest effects into one.")
        end
    end

    local active_cap, tier_cap = skill_row(skill)
    active_cap = active_cap + potent
    if has("throne_crown") then
        active_cap = active_cap - 1 -- the strongest takes a second slot
        note("The Throne Room Crown gives the strongest effect a second slot.")
    end
    if has("kings_signet") then
        active_cap = 1
        note("The King's Court wakes only the strongest effect.")
    end
    if has("exhaust_crack") then
        active_cap = active_cap + 2
        note("Exhaust Crack wakes two more effects.")
    end
    if has("unravel_thread") then
        active_cap = active_cap + 1 -- the lesser cousin takes an extra slot
        note("Unravel Thread splits off a lesser cousin.")
    end
    active_cap = math.min(K.MAX_ACTIVE, math.max(1, active_cap))
    if r.wild then
        tier_cap = math.min(5, tier_cap + 1)
    end
    r.active_cap, r.tier_cap = active_cap, tier_cap

    local selectable = {}
    for _, f in ipairs(r.formed) do
        if not f.dropped and not f.fused then
            table.insert(selectable, f)
        end
    end
    if #selectable <= active_cap then
        for _, f in ipairs(selectable) do
            f.active = true
        end
    else
        local cut = selectable[active_cap].sets
        local above, tied = 0, {}
        for _, f in ipairs(selectable) do
            if f.sets > cut then
                f.active = true
                above = above + 1
            elseif f.sets == cut then
                table.insert(tied, f)
            end
        end
        local room = active_cap - above
        if #tied <= room then
            for _, f in ipairs(tied) do
                f.active = true
            end
        elseif skill >= K.OVERLOAD_AT then
            -- Ties overload, but never past the hard ceiling: a pot wakes at most MAX_ACTIVE.
            local activated = above
            for _, f in ipairs(tied) do
                if activated >= K.MAX_ACTIVE then
                    break
                end
                f.active = true
                activated = activated + 1
            end
            r.parts.overload = math.max(0, activated - active_cap)
        else
            -- One picked at random, the same pick for the same pot (so the preview holds).
            table.sort(tied, function(a, b)
                return fnv(potkey .. "|" .. a.recipe.id) < fnv(potkey .. "|" .. b.recipe.id)
            end)
            for i = 1, room do
                tied[i].active = true
            end
            r.tie_picked = true
        end
    end
    local strongest = nil
    for _, f in ipairs(selectable) do
        if f.active then
            strongest = strongest or f
            if f.tier > tier_cap then
                r.parts.clamp = r.parts.clamp + (f.sets - tier_top(tier_cap, f.single))
                f.clamped = true
                f.tier = tier_cap
            end
            local bonus = 0
            if has("prune_ash") then
                bonus = bonus + 1
            end
            if f == strongest then
                if has("throne_crown") then
                    bonus = bonus + 1
                end
                if has("kings_signet") then
                    bonus = bonus + 2
                end
            end
            if bonus > 0 then
                f.tier = math.min(tier_cap, f.tier + bonus)
                f.boosted = bonus
            end
            table.insert(r.active, f)
        end
    end

    -- King's Court Signet is absolute: ties do not overload it, only the strongest wakes.
    if has("kings_signet") then
        for i = #r.active, 2, -1 do
            r.active[i].active = false
            r.active[i] = nil
        end
        r.parts.overload = 0
    end

    -- Unravel Thread: the strongest effect also wakes a lesser, unformed cousin that shares one
    -- of its essences (never a hidden unique) in the extra slot.
    if has("unravel_thread") and #r.active > 0 and #r.active < K.MAX_ACTIVE then
        local top = r.active[1]
        local want, formed_ids, cands = {}, {}, {}
        for _, e in ipairs(top.recipe.essences) do
            want[e] = true
        end
        for _, f in ipairs(r.formed) do
            formed_ids[f.recipe.id] = true
        end
        for _, recipe in ipairs(C.recipes) do
            if not formed_ids[recipe.id] and not recipe.effect.unique then
                for _, e in ipairs(recipe.essences) do
                    if want[e] then
                        table.insert(cands, recipe)
                        break
                    end
                end
            end
        end
        if #cands > 0 then
            local pick = cands[randint(1, #cands, "unravel", potkey)]
            local f = { recipe = pick, sets = math.max(1, top.sets - 1), tier = math.max(1, top.tier - 2),
                active = true, split = true }
            table.insert(r.formed, f)
            table.insert(r.active, f)
        end
    end

    -- Dregs Salt: the biggest leftover essence wakes one extra minor effect at T1 (never a unique),
    -- in a free slot.
    if has("dregs_salt") and #r.active < K.MAX_ACTIVE then
        local e, size = nil, 0
        for id, v in pairs(r.leftover) do
            if v > size then
                e, size = id, v
            end
        end
        if e then
            local formed_ids, cands = {}, {}
            for _, f in ipairs(r.formed) do
                formed_ids[f.recipe.id] = true
            end
            for _, recipe in ipairs(C.recipes) do
                if not formed_ids[recipe.id] and not recipe.effect.unique and recipe.ratio[e] then
                    table.insert(cands, recipe)
                end
            end
            if #cands > 0 then
                local pick = cands[randint(1, #cands, "dregs", potkey, e)]
                local f = { recipe = pick, sets = 1, tier = 1, active = true, dregs = true }
                table.insert(r.formed, f)
                table.insert(r.active, f)
            end
        end
    end

    -- Volatility.
    local vol = r.parts.negative * K.VOL_NEGATIVE + r.parts.leftover * K.VOL_LEFTOVER
        + r.parts.clamp * K.VOL_CLAMP + r.parts.overload * K.VOL_OVERLOAD
    if skill >= K.VOL_SKILLED_AT then
        vol = vol * K.VOL_SKILLED
    end
    if r.stabiliser then
        vol = vol * K.VOL_STABILISER
    end
    if r.wild then
        vol = vol + K.VOL_WILD
    end
    if has("exhaust_crack") then
        vol = math.min(vol, K.SLUDGE_AT - 1) -- it may still be volatile, but never turns to sludge
        r.no_sludge = true
    end
    r.vol = vol
    r.vol_shown = math.floor(vol + 0.5)
    return r
end

local function sludge_chance(vol)
    if vol < K.SLUDGE_AT then
        return 0
    end
    return math.min(K.SLUDGE_MAX, K.SLUDGE_BASE + (vol - K.SLUDGE_AT) * K.SLUDGE_PER_POINT)
end

local function pct(x)
    return string.format("%d%%", math.floor(x * 100 + 0.5))
end

local function essence_name(id)
    return C.essence[id] and C.essence[id].name or id
end

-- What made the pot volatile, in a sentence: its biggest source.
local function hint(r)
    local best, size = nil, 0
    local weighted = { negative = r.parts.negative * K.VOL_NEGATIVE, leftover = r.parts.leftover * K.VOL_LEFTOVER,
        clamp = r.parts.clamp * K.VOL_CLAMP, overload = r.parts.overload * K.VOL_OVERLOAD }
    for k, v in pairs(weighted) do
        if v > size then
            best, size = k, v
        end
    end
    local function biggest(set)
        local id, n = nil, 0
        for e, v in pairs(set) do
            if v > n then
                id, n = e, v
            end
        end
        return id
    end
    if best == "negative" then
        return "Something cancelled hard: " .. essence_name(biggest(r.negative)) .. " fell below nothing."
    elseif best == "leftover" then
        return "Too much went unused: " .. essence_name(biggest(r.leftover)) .. " was left over."
    elseif best == "clamp" then
        return "More power formed than your skill can hold."
    elseif best == "overload" then
        return "Too many effects fought for the top."
    end
    return "It felt wrong from the start."
end

local function outcome_text(r)
    local parts = {}
    if #r.formed == 0 then
        table.insert(parts, "Nothing forms: the pot would turn to sludge.")
    elseif r.vol < K.VOLATILE_AT then
        table.insert(parts, "Stable.")
    elseif r.vol < K.SLUDGE_AT then
        table.insert(parts, "Volatile: the brew misfires " .. pct(K.MISFIRE[1]) .. " of uses.")
    else
        table.insert(parts, "Unstable: " .. pct(sludge_chance(r.vol)) .. " chance the pot turns to sludge; if it holds, it misfires "
            .. pct(K.MISFIRE[2]) .. " of uses.")
    end
    if r.vol >= K.VOLATILE_AT and #r.formed > 0 then
        table.insert(parts, hint(r))
    end
    if r.parts.overload > 0 then
        table.insert(parts, "Overload: " .. r.parts.overload .. " more effect(s) than your cap.")
    end
    for _, line in ipairs(r.cap_notes or {}) do
        table.insert(parts, line)
    end
    for _, c in ipairs(r.redundant) do
        table.insert(parts, "A second " .. (C.modifier[c.modifier] and C.modifier[c.modifier].name or c.modifier)
            .. " catalyst does nothing.")
    end
    return table.concat(parts, " ")
end

-- Items -----------------------------------------------------------------------------------------
-- Brews, sludge, extracts and catalyst extracts are real item types, made on first need through
-- RustWrath's rw_native item_template insert and remembered in `rw_alch2_item` by identity, so the
-- same brew always makes the same item and identical brews stack. Item creation and every other
-- step that changes the world runs from a CreateLuaEvent (the rw_native world-update slot).

local on_item_use -- defined with the use rules below; item creation registers it

-- Registers the use handler once per entry and load: a brew made in the second before the setup
-- event runs is also in the DB the setup reads, and a second binding would apply it twice.
local USE_HOOKED = {}
local function hook_use(entry)
    if not USE_HOOKED[entry] then
        USE_HOOKED[entry] = true
        RegisterItemEvent(entry, EV.ITEM_ON_USE, on_item_use)
    end
end

-- Brew data: "effect:tier,...|modifier,...|volatile level". Extract: "essence:amount".
-- Catalyst extract: "modifier:rarity".
local function encode_brew(item)
    local parts = {}
    for _, e in ipairs(item.effects) do
        table.insert(parts, e.id .. ":" .. e.tier)
    end
    return table.concat(parts, ",") .. "|" .. table.concat(item.mods, ",") .. "|" .. item.vol
end

local function decode(kind, form, data, name)
    local item = { kind = kind, form = form, name = name, effects = {}, mods = {}, vol = 0 }
    if kind == "brew" then
        local effects_text, mods_text, vol = data:match("^([^|]*)|([^|]*)|(%d)$")
        for id, tier in (effects_text or ""):gmatch("([%w_]+):(%d)") do
            table.insert(item.effects, { id = id, tier = tonumber(tier) })
        end
        for m in (mods_text or ""):gmatch("[%w_]+") do
            table.insert(item.mods, m)
        end
        item.vol = tonumber(vol) or 0
    elseif kind == "extract" then
        local essence, amount = data:match("^([%w_]+):(%-?%d+)$")
        item.essence, item.amount = essence, tonumber(amount)
    elseif kind == "catx" then
        local modifier, rarity = data:match("^([%w_]+):(%a+)$")
        item.modifier, item.rarity = modifier, rarity
    end
    return item
end

local function load_items()
    local q = WorldDBQuery("SELECT `entry`, `kind`, `form`, `data`, `name` FROM `rw_alch2_item`")
    if q then
        repeat
            ITEMS[q:GetUInt32(0)] = decode(q:GetString(1), q:GetString(2), q:GetString(3), q:GetString(4))
        until not q:NextRow()
    end
end

local ITEM_COLUMNS
local function item_columns()
    if not ITEM_COLUMNS then
        ITEM_COLUMNS = {}
        local q = WorldDBQuery("SELECT COLUMN_NAME FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE()"
            .. " AND TABLE_NAME = 'item_template' ORDER BY ORDINAL_POSITION")
        if q then
            repeat
                table.insert(ITEM_COLUMNS, q:GetString(0))
            until not q:NextRow()
        end
    end
    return ITEM_COLUMNS
end

local function sql_text(text)
    return "'" .. tostring(text):gsub("\\", "\\\\"):gsub("'", "''") .. "'"
end

local function next_entry(kind)
    local range = K.ITEM_RANGE[kind]
    local q = WorldDBQuery(string.format("SELECT MAX(`entry`) FROM `item_template` WHERE `entry` BETWEEN %d AND %d",
        range[1], range[2]))
    local last = (q and not q:IsNull(0)) and q:GetUInt32(0) or 0
    local entry = math.max(range[1], last + 1)
    return entry <= range[2] and entry or nil
end

-- Inserts an item_template row cloned from `clone` and makes it live (world-update slot only).
-- Returns true or nil, reason.
local function insert_template(entry, clone, name, description, quality, spell, cooldown)
    local changes = {
        entry = tostring(entry), name = sql_text(name), description = sql_text(description),
        Quality = tostring(quality), Flags = "0", stackable = tostring(K.STACK), maxcount = "0", bonding = "0",
        BuyPrice = "0", SellPrice = "25", RequiredLevel = "0", ScriptName = "''", startquest = "0",
        -- The templates' own requirements must not carry over: anyone may use a brew.
        RequiredSkill = "0", RequiredSkillRank = "0", requiredspell = "0", requiredhonorrank = "0",
        RequiredCityRank = "0", RequiredReputationFaction = "0", RequiredReputationRank = "0",
        AllowableClass = "-1", AllowableRace = "-1",
        spellid_1 = tostring(spell), spelltrigger_1 = "0", spellcharges_1 = spell > 0 and "-1" or "0",
        spellcooldown_1 = tostring(cooldown), spellcategory_1 = "0", spellcategorycooldown_1 = "-1",
        spellid_2 = "0", spellid_3 = "0", spellid_4 = "0", spellid_5 = "0",
    }
    local list = {}
    for _, column in ipairs(item_columns()) do
        table.insert(list, changes[column] or ("`" .. column .. "`"))
    end
    WorldDBQuery(string.format("INSERT INTO `item_template` SELECT %s FROM `item_template` WHERE `entry` = %d",
        table.concat(list, ", "), clone))
    local ok, info = rw_native_apply("item_template", entry)
    if not ok then
        WorldDBQuery("DELETE FROM `item_template` WHERE `entry` = " .. entry)
        return nil, "The item could not be made live: " .. tostring(info)
    end
    return true
end

-- Creates and loads a new item type of `kind` and remembers it. Returns its entry or nil, reason.
local function make_item(kind, form, hash_text, name, description, quality, spell, cooldown, clone, item, data)
    local entry = next_entry(kind)
    if not entry then
        return nil, "No free item ids left for " .. kind .. "."
    end
    local ok, why = insert_template(entry, clone, name, description, quality, spell, cooldown)
    if not ok then
        return nil, why
    end
    WorldDBQuery(string.format("INSERT INTO `rw_alch2_item` (`hash`, `entry`, `kind`, `form`, `data`, `name`)"
        .. " VALUES ('%s', %d, '%s', '%s', %s, %s)", hash_text, entry, kind, form, sql_text(data), sql_text(name)))
    item.name = name
    ITEMS[entry] = item
    local E = RUSTWRATH_ALCHEMY_EFFECTS
    if spell > 0 then
        if E and E.throw_base(spell) then
            THROWN[entry] = true
        end
        hook_use(entry)
    end
    return entry
end

local function find_item(hash_text)
    local q = WorldDBQuery("SELECT `entry` FROM `rw_alch2_item` WHERE `hash` = '" .. hash_text .. "'")
    return q and q:GetUInt32(0) or nil
end

-- Two-word names for brews with three or more effects, from the identity hash.
local RARE_NAME = {
    a = { "Grim", "Ash", "Moon", "Thorn", "Ember", "Mire", "Pale", "Storm", "Hollow", "Bright", "Dusk", "Iron",
        "Wyrm", "Frost", "Gloam", "Rune" },
    b = { "hollow", "brew", "draught", "veil", "fall", "mark", "tide", "root", "gleam", "shade", "wake", "spire",
        "heart", "bloom", "fen", "crest" },
}

local function brew_name(base_name, effects, hash_text)
    if #effects == 1 then
        return base_name .. " of " .. effects[1].name
    elseif #effects == 2 then
        return effects[1].name .. " " .. base_name .. " of " .. effects[2].name
    end
    local a = tonumber(hash_text:sub(1, 4), 16) % #RARE_NAME.a + 1
    local b = tonumber(hash_text:sub(5, 8), 16) % #RARE_NAME.b + 1
    return RARE_NAME.a[a] .. RARE_NAME.b[b] .. " Tincture (" .. base_name .. ")"
end

-- The brew item for a formed pot: same identity, same item. `vol` 0 stable, 1 volatile, 2
-- volatile after a sludge roll it survived.
local function brew_item(base, r, vol)
    local effects = {}
    for _, f in ipairs(r.active) do
        table.insert(effects, { id = f.recipe.id, tier = f.tier, name = f.recipe.effect.name })
    end
    local item = { kind = "brew", form = base.id, effects = effects, mods = r.mod_list, vol = vol }
    local data = encode_brew(item)
    local hash_text = fnv16("brew|" .. base.id .. "|" .. data)
    local entry = find_item(hash_text)
    if entry then
        return entry
    end
    local top, parts = 1, {}
    for _, e in ipairs(effects) do
        top = math.max(top, e.tier)
        table.insert(parts, e.name .. " T" .. e.tier)
    end
    local description = table.concat(parts, ", ")
    if #r.mod_list > 0 then
        local names = {}
        for _, m in ipairs(r.mod_list) do
            table.insert(names, C.modifier[m] and C.modifier[m].name or m)
        end
        description = description .. ". " .. table.concat(names, ", ")
    end
    if vol > 0 then
        description = description .. ". Volatile"
    end
    local quality = 2
    if #effects >= 3 or top >= 3 then
        quality = 3
    end
    if #effects >= 5 or top >= 5 then
        quality = 4
    end
    local cooldown = math.floor((K.BASE_COOLDOWN[base.id] or 30000) * (1 + 0.1 * (top - 1)))
    -- Flask, smoke and trap are aimed (the throw spell's ground cursor); the rest use the self dummy.
    local E = RUSTWRATH_ALCHEMY_EFFECTS
    local spell = E and E.throw_spell(base.id) or 18282
    return make_item("brew", base.id, hash_text, brew_name(base.name, effects, hash_text), description, quality,
        spell, cooldown, K.ITEM_TEMPLATE[base.id] or 118, item, data)
end

local function sludge_item(base)
    local hash_text = fnv16("sludge|" .. base.id)
    local entry = find_item(hash_text)
    if entry then
        return entry
    end
    local item = { kind = "sludge", form = base.id, effects = {}, mods = {}, vol = 0 }
    local E = RUSTWRATH_ALCHEMY_EFFECTS
    return make_item("sludge", base.id, hash_text, "Sludge (" .. base.name .. ")",
        "Something went wrong in the pot. It still does a little something.", 0,
        E and E.throw_spell(base.id) or 18282, 10000, K.ITEM_TEMPLATE[base.id] or 118, item, "||0")
end

local function extract_item(essence, amount)
    local data = essence .. ":" .. amount
    local hash_text = fnv16("extract|" .. data)
    local entry = find_item(hash_text)
    if entry then
        return entry
    end
    local name = essence_name(essence)
    local item = { kind = "extract", form = "extract", essence = essence, amount = amount, effects = {}, mods = {}, vol = 0 }
    return make_item("extract", "extract", hash_text, string.format("Extract of %s (%+d)", name, amount),
        string.format("Pure %s: %+d per unit in a pot.", name, amount), 1, 0, 0,
        K.EXTRACT_TEMPLATE[essence] or K.EXTRACT_TEMPLATE_DEFAULT, item, data)
end

local function catx_item(hidden)
    local data = hidden.modifier .. ":" .. hidden.rarity
    local hash_text = fnv16("catx|" .. data)
    local entry = find_item(hash_text)
    if entry then
        return entry
    end
    local m = C.modifier[hidden.modifier]
    local mname = m and m.name or hidden.modifier
    local legendary = hidden.rarity == "legendary"
    local item = { kind = "catx", form = "catx", modifier = hidden.modifier, rarity = hidden.rarity, effects = {},
        mods = {}, vol = 0 }
    return make_item("catx", "catx", hash_text, (legendary and "Pure " or "") .. "Quintessence of " .. mname,
        "A catalyst: " .. hidden_text(hidden) .. ".", legendary and 5 or 3, 0, 0,
        K.CATX_TEMPLATE[hidden.rarity] or K.CATX_TEMPLATE.rare, item, data)
end

-- Every fixed new catalyst item (Potent, Impotent, the wave 10b modifiers and the cap and
-- mixing catalysts): made once, in the world-update slot. Rare items are blue, legendary orange.
local function ensure_catalyst_items()
    if type(rw_native_apply) ~= "function" then
        log("rw_native bridge missing: the new catalyst items are not live")
        return
    end
    local quality = { common = 2, uncommon = 2, rare = 3, legendary = 5 }
    local ready = true
    for entry, c in pairs(C.cat) do
        if c.new and not GetItemTemplate(entry) then
            local q = WorldDBQuery("SELECT 1 FROM `item_template` WHERE `entry` = " .. entry)
            local ok, why
            if q then
                ok, why = rw_native_apply("item_template", entry)
            else
                ok, why = insert_template(entry, c.clone, c.name, c.description, quality[c.rarity] or 3, 0, 0)
            end
            if ok then
                log("catalyst item " .. entry .. " (" .. c.name .. ") is live")
            else
                ready = false
                log("catalyst item " .. entry .. " failed: " .. tostring(why))
            end
        end
    end
    STATE.cats_ready = ready
end

-- Using -----------------------------------------------------------------------------------------

local function effects_api()
    return RUSTWRATH_ALCHEMY_EFFECTS
end

local function random_effect()
    return C.effect_list[math.random(1, #C.effect_list)].id
end

local function is_harmful(id)
    return C.effect[id] and C.effect[id].harmful or false
end

-- What the effect engine gets: the qualities at their tier's strength, then the modifiers.
local function brew_for_engine(item)
    local effects = {}
    for _, e in ipairs(item.effects) do
        table.insert(effects, { kind = "quality", id = e.id, strength = K.TIER_STRENGTH[e.tier] or 1 })
    end
    for _, m in ipairs(item.mods) do
        table.insert(effects, { kind = "modifier", id = m })
    end
    return { base = item.form, effects = effects, is_harmful = is_harmful }
end

-- Says which of a use's effects are not live yet, so they did nothing.
local function report_not_live(player, notes)
    if not notes or #notes == 0 then
        return
    end
    local names = {}
    for _, n in ipairs(notes) do
        table.insert(names, C.effect[n] and C.effect[n].name or n)
    end
    say(player, "Not live yet, so they did nothing: " .. table.concat(names, ", ") .. ".")
end

-- One chat line per effect of a brew that was just used: its name, tier and what it does (the
-- ward text under the Ward modifier), then one per catalyst.
local function describe_use(player, item)
    if not K.ANNOUNCE_USE or item.kind ~= "brew" then
        return
    end
    local warded = false
    for _, m in ipairs(item.mods or {}) do
        warded = warded or m == "ward"
    end
    for _, e in ipairs(item.effects or {}) do
        local def = C.effect[e.id]
        if def then
            local text = warded and def.ward or def.effect
            say(player, string.format("%s T%d%s", def.name or e.id, e.tier or 1, text and (": " .. text) or ""))
        end
    end
    -- The catalysts too: one that holds the effects back (Delay 3 s, Suspension Salt 6 s) reads
    -- as a brew that did nothing unless it is said (owner, 2026-12-06).
    for _, m in ipairs(item.mods or {}) do
        local def = C.modifier[m]
        if def and def.text then
            say(player, string.format("%s: %s", def.name or m, def.text))
        end
    end
end

-- Cooldowns. Every brew shares one use spell (the self dummy, or its form's throw) and the core
-- keeps a cooldown per spell, so one brew drunk put every brew on cooldown (owner, 2026-12-06).
-- The cooldown is kept here instead, per brew, and the spell's own is cleared after each cast.
local function now_ms()
    return GetCurrTime and GetCurrTime() or os.time() * 1000
end

local function brew_cooldown(item)
    if item.kind == "sludge" then
        return 10000
    end
    local top = 1
    for _, e in ipairs(item.effects or {}) do
        top = math.max(top, e.tier or 1)
    end
    return math.floor((K.BASE_COOLDOWN[item.form] or 30000) * (1 + 0.1 * (top - 1)))
end

-- Seconds until this brew may be used again, or nil when it is ready.
local function cooling(player, entry)
    local mine = COOL[player:GetGUIDLow()]
    local left = mine and mine[entry] and mine[entry] - now_ms() or 0
    if left > 0 then
        return math.ceil(left / 1000)
    end
end

local function start_cooldown(player, entry)
    local item = ITEMS[entry]
    if not item then
        return
    end
    local guid = player:GetGUIDLow()
    COOL[guid] = COOL[guid] or {}
    COOL[guid][entry] = now_ms() + brew_cooldown(item)
end

-- The core starts the use spell's cooldown during the cast, which comes after both hooks.
local function clear_use_spell(player, spell_id)
    later(player, function(p)
        p:ResetSpellCooldown(spell_id, true)
    end, 1)
end

on_item_use = function(_, player, item_obj)
    local entry = item_obj:GetEntry()
    local item = ITEMS[entry]
    local E = effects_api()
    if not item or not E or not catalog() or (item.kind ~= "brew" and item.kind ~= "sludge") then
        return
    end
    local wait = cooling(player, entry)
    if wait then
        say(player, string.format("%s is not ready: %d s.", item.name or "That brew", wait))
        return false -- no cast: the item is kept
    end
    PENDING[player:GetGUIDLow()] = nil
    local who = player
    if item.form == "salve" then
        local sel = player:GetSelection()
        if sel then
            for _, u in ipairs(player:GetFriendlyUnitsInRange(5) or {}) do
                if u:GetGUID() == sel:GetGUID() then
                    who = u
                    break
                end
            end
        end
    end
    local brew = brew_for_engine(item)
    -- Who used it, for effects that tie to the brewer (tethers, debts, drains); wave files read
    -- either name.
    brew.by = player:GetGUID()
    brew.brewer = brew.by
    local px, py, pz = player:GetX(), player:GetY(), player:GetZ()
    local notes
    if item.kind == "sludge" then
        brew.effects = { { kind = "quality", id = random_effect(), strength = K.SLUDGE_STRENGTH } }
    elseif item.vol > 0 and math.random() < (K.MISFIRE[item.vol] or K.MISFIRE[1]) then
        -- A misfire: an extra effect, or it goes off at your feet as a splash or a cloud.
        local roll = math.random(1, 3)
        if roll == 1 then
            local extra = random_effect()
            table.insert(brew.effects, 1, { kind = "quality", id = extra, strength = K.MISFIRE_EXTRA_STRENGTH })
            say(player, "The brew misfires: something extra comes with it (" .. C.effect[extra].name .. ").")
        elseif roll == 2 then
            say(player, "The brew misfires and bursts at your feet!")
            notes = E.flask(player, brew, px, py, pz)
        else
            say(player, "The brew misfires and smokes up at your feet!")
            notes = E.smoke(player, brew, px, py, pz)
        end
    end
    if not notes then
        if THROWN[entry] then
            -- Aimed: the throw spell's cast carries the point; on_throw_cast sets it off there.
            -- The cast consumes the item, so a trap over the limit is refused here, before it.
            local full = item.form == "trap" and E.trap_full(player)
            if full then
                say(player, full)
                return false
            end
            PENDING[player:GetGUIDLow()] = { brew = brew, base = item.form, entry = entry }
            describe_use(player, item)
            return
        elseif item.form == "flask" or item.form == "smoke" then
            local reach = item.form == "flask" and 25 or 20
            local x, y, z
            local sel = player:GetSelection()
            if sel and player:GetDistance(sel) <= reach then
                x, y, z = sel:GetX(), sel:GetY(), sel:GetZ()
            else
                local o = player:GetO()
                x, y, z = px + 8 * math.cos(o), py + 8 * math.sin(o), pz
            end
            notes = item.form == "flask" and E.flask(player, brew, x, y, z) or E.smoke(player, brew, x, y, z)
        elseif item.form == "trap" then
            local why
            notes, why = E.trap(player, brew)
            if not notes then
                say(player, why)
                return false -- not set: the item is kept
            end
            say(player, "Trap set. It arms in 2 seconds.")
        elseif item.form == "oil" then
            notes = E.oil(player, brew)
            say(player, "Your weapon is coated.")
        else
            notes = E.apply(who, brew)
        end
    end
    describe_use(player, item)
    start_cooldown(player, entry)
    if not THROWN[entry] then
        clear_use_spell(player, 18282)
    end
    report_not_live(player, notes)
end

-- PLAYER_EVENT_ON_SPELL_CAST for the throw spells: set the parked brew off at the cast's point
-- once the flask has flown. The player object is only valid in this hook: the landing looks the
-- player up again by GUID.
local function on_throw_cast(_, player, spell)
    local E = effects_api()
    local base = E and E.throw_base(spell:GetEntry())
    if not base then
        return
    end
    clear_use_spell(player, spell:GetEntry())
    local parked = PENDING[player:GetGUIDLow()]
    PENDING[player:GetGUIDLow()] = nil
    if not parked or parked.base ~= base then
        return -- a misfire already went off at the player's feet
    end
    start_cooldown(player, parked.entry)
    local px, py, pz = player:GetX(), player:GetY(), player:GetZ()
    local x, y, z = spell:GetTargetDest()
    -- ALE returns 3 leftover stack values (not nils) when the cast has no dest: check the type.
    if type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then
        local o = player:GetO()
        x, y, z = px + 8 * math.cos(o), py + 8 * math.sin(o), pz
    end
    local flight = math.sqrt((x - px) ^ 2 + (y - py) ^ 2 + (z - pz) ^ 2) / E.THROW_SPEED
    later(player, function(user)
        local notes
        if base == "trap" then
            local why
            notes, why = E.trap(user, parked.brew, x, y, z)
            if not notes then
                say(user, why .. " The trap is back in your bags.")
                user:AddItem(parked.entry, 1)
                return
            end
            say(user, "Trap set. It arms in 2 seconds.")
        elseif base == "flask" then
            notes = E.flask(user, parked.brew, x, y, z)
        else
            notes = E.smoke(user, parked.brew, x, y, z)
        end
        report_not_live(user, notes)
    end, math.max(1, math.floor(flight * 1000)))
end

-- Brewing ---------------------------------------------------------------------------------------

-- Brews a pot (world-update slot). Returns ok, text, the entries whose knowledge changed.
local function brew(player, pot)
    if not catalog() then
        return false, "Alchemy data is not loaded (rustwrath_alchemy_data.lua)."
    end
    local skill = skill_of(player)
    if skill < 1 then
        return false, "Brewing needs the Alchemy profession."
    end
    if not at_station(player) then
        return false, "Brew at an alchemy lab or a cooking fire."
    end
    if not effects_api() or type(rw_native_apply) ~= "function" then
        return false, "Brewing is not available on this server right now (the live item loader is missing)."
    end
    local ok, why = check_pot(player, pot)
    if not ok then
        return false, why
    end
    local base = pot.base
    if have(player, base.item) < pot.vessels then
        return false, "You need " .. pot.vessels .. " " .. item_name(base.item) .. "."
    end
    local r = form_pot(pot, skill)
    -- The outcome first, and its item type: nothing is used up if the item can't be made.
    local sludge, vol_level, reason = false, 0, nil
    if #r.active == 0 then
        sludge, reason = true, "Nothing formed in the pot."
    elseif r.vol >= K.SLUDGE_AT then
        if math.random() < sludge_chance(r.vol) then
            sludge, reason = true, hint(r)
        else
            vol_level = 2
        end
    elseif r.vol >= K.VOLATILE_AT then
        vol_level = 1
    end
    local entry, err
    if sludge then
        entry, err = sludge_item(base)
    else
        entry, err = brew_item(base, r, vol_level)
    end
    if not entry then
        return false, err
    end
    -- Use it all up.
    for _, slot in ipairs(pot.reagents) do
        use_up(player, slot.entry, slot.units)
    end
    for _, c in ipairs(pot.cats) do
        if not c.redundant then
            use_up(player, c.entry, 1)
        end
    end
    use_up(player, base.item, pot.vessels)
    -- Knowledge: every formed effect tells which reagents gave which of its essences.
    local lines, changed, changed_set = {}, {}, {}
    for _, f in ipairs(r.formed) do
        for _, e in ipairs(f.recipe.essences) do
            for _, slot in ipairs(pot.reagents) do
                local a = amount_of(slot.p, e)
                if a > 0 then
                    local new
                    if slot.p.extract then
                        new = learn_essence(player, slot.entry, e, a)
                    else
                        new = learn_essence(player, slot.entry, e, nil)
                    end
                    if new and not changed_set[slot.entry] then
                        changed_set[slot.entry] = true
                        table.insert(changed, slot.entry)
                    end
                end
            end
        end
    end
    local discoveries = {}
    for _, f in ipairs(r.formed) do
        if learn_effect(player, f.recipe.id) then
            table.insert(discoveries, f.recipe.effect.name)
            if skill_point(player) then
                table.insert(discoveries, "(skill up)")
            end
        end
    end
    local got = give(player, entry, pot.vessels)
    if sludge then
        table.insert(lines, "The pot turns to sludge: " .. pot.vessels .. " " .. item_name(entry) .. ".")
        table.insert(lines, reason)
    else
        local names = {}
        for _, f in ipairs(r.active) do
            table.insert(names, f.recipe.effect.name .. " T" .. f.tier)
        end
        table.insert(lines, string.format("You brew %d %s: %s.", pot.vessels, item_name(entry), table.concat(names, ", ")))
        if vol_level > 0 then
            table.insert(lines, "It's volatile: it misfires " .. pct(K.MISFIRE[vol_level]) .. " of uses.")
        end
        for _, line in ipairs(r.cap_notes or {}) do
            table.insert(lines, line)
        end
        local inactive = 0
        for _, f in ipairs(r.formed) do
            if not f.active and not f.fused then
                inactive = inactive + 1
            end
        end
        if inactive > 0 then
            table.insert(lines, inactive .. " more effect(s) formed but your skill couldn't wake them.")
        end
    end
    if got < pot.vessels then
        table.insert(lines, "Your bags were full: " .. (pot.vessels - got) .. " came by mail.")
    end
    if #discoveries > 0 then
        local text = table.concat(discoveries, ", "):gsub(", %(skill up%)", " (skill up)")
        table.insert(lines, "Discovered: " .. text .. ".")
    end
    if #changed > 0 then
        table.insert(lines, "Your notebook marks which reagents gave which essences.")
    end
    return true, table.concat(lines, "\n"), changed
end

-- Distillation ----------------------------------------------------------------------------------

-- Distils 5 units of a reagent (world-update slot). Returns ok, text, changed entries.
local function distil(player, entry)
    if not catalog() then
        return false, "Alchemy data is not loaded (rustwrath_alchemy_data.lua)."
    end
    if skill_of(player) < 1 then
        return false, "Distilling needs the Alchemy profession."
    end
    if not at_station(player) then
        return false, "Distil at an alchemy lab or a cooking fire."
    end
    if type(rw_native_apply) ~= "function" then
        return false, "Distilling is not available on this server right now (the live item loader is missing)."
    end
    local p = profile(entry)
    if not p then
        return false, item_name(entry) .. " isn't something you can distil."
    end
    if p.extract then
        return false, "An extract is already pure."
    end
    if have(player, entry) < K.DISTIL_UNITS then
        return false, "Distilling takes " .. K.DISTIL_UNITS .. " " .. p.name .. "."
    end
    -- One essence, weighted by the size of its amount; at 400+ combined skill a hidden catalyst
    -- property joins the roll.
    local choices, total = {}, 0
    for _, e in ipairs(p.list) do
        local w = math.abs(e.amount)
        table.insert(choices, { essence = e, w = w })
        total = total + w
    end
    if p.hidden and combined_skill(player) >= K.COMBINED_HIDDEN then
        table.insert(choices, { hidden = true, w = K.HIDDEN_WEIGHT })
        total = total + K.HIDDEN_WEIGHT
    end
    local roll, pick = math.random() * total, choices[#choices]
    for _, c in ipairs(choices) do
        roll = roll - c.w
        if roll < 0 then
            pick = c
            break
        end
    end
    local k = know(player)
    local first = true
    for _, v in pairs(k.reagents[entry] or {}) do
        if v ~= true then
            first = false
        end
    end
    if k.cats[entry] then
        first = false
    end
    local lines, changed = {}, { entry }
    if pick.hidden then
        local out, err = catx_item(p.hidden)
        if not out then
            return false, err
        end
        use_up(player, entry, K.DISTIL_UNITS)
        give(player, out, 1)
        learn_catalyst(player, entry)
        table.insert(lines, string.format("Something else separates from the %s: a %s catalyst property (%s).",
            p.name, p.hidden.rarity, C.modifier[p.hidden.modifier] and C.modifier[p.hidden.modifier].name or p.hidden.modifier))
        table.insert(lines, "You draw 1 " .. item_name(out) .. ".")
    else
        local e = pick.essence
        local amount = e.amount * K.EXTRACT_FACTOR
        local out, err = extract_item(e.id, amount)
        if not out then
            return false, err
        end
        use_up(player, entry, K.DISTIL_UNITS)
        give(player, out, 1)
        learn_essence(player, entry, e.id, e.amount)
        learn_essence(player, out, e.id, amount)
        table.insert(changed, out)
        table.insert(lines, string.format("%s holds %s: %+d per unit.", p.name, essence_name(e.id), e.amount))
        table.insert(lines, "You draw 1 " .. item_name(out) .. ".")
    end
    if first and skill_point(player) then
        table.insert(lines, "First distillation of " .. p.name .. ": your Alchemy skill rises.")
    end
    return true, table.concat(lines, "\n"), changed, pick.hidden == true
end

-- Preview ---------------------------------------------------------------------------------------

local function preview(player, pot)
    if not catalog() then
        panel(player, "PREVIEW_END\t0\tAlchemy data is not loaded.")
        return
    end
    local ok, why = check_pot(player, pot)
    if not ok then
        panel(player, "PREVIEW_END\t0\t" .. plain(why))
        return
    end
    local r = form_pot(pot, skill_of(player))
    local k = know(player)
    for _, f in ipairs(r.formed) do
        -- A discovered effect also names its id and anchor essence (the window's icon and
        -- tooltip); an undiscovered one gives neither, so ??? reveals nothing new.
        local found = k.effects[f.recipe.id] and true or false
        local eff = f.recipe.effect
        panel(player, table.concat({ "PREVIEW_LINE", found and eff.name or "???", f.tier, f.sets,
            f.active and 1 or 0, found and eff.id or "", found and (eff.anchor or "") or "" }, "\t"))
    end
    panel(player, "PREVIEW_END\t" .. r.vol_shown .. "\t" .. plain(outcome_text(r)))
end

-- Notebook and primer ---------------------------------------------------------------------------

local function effect_text(eff)
    local text = eff.effect .. "."
    if eff.ward then
        text = text .. " With Ward: " .. eff.ward .. "."
    end
    local recipe = C.recipe[eff.id]
    if recipe then
        local names = {}
        for _, e in ipairs(recipe.essences) do
            table.insert(names, essence_name(e))
        end
        text = text .. " From " .. table.concat(names, " + ") .. "."
    end
    return text
end

local function send_book(player)
    local k = know(player)
    local count = 0
    for _, eff in ipairs(C.effect_list) do
        if k.effects[eff.id] then
            count = count + 1
            local recipe = C.recipe[eff.id]
            panel(player, table.concat({ "EFFECT", eff.id, eff.name, plain(effect_text(eff), 200),
                eff.anchor or "", recipe and table.concat(recipe.essences, ",") or "" }, "\t"))
        end
    end
    local notes = CharDBQuery("SELECT `entry`, `text` FROM `rw_alch2_note` WHERE `guid` = " .. player:GetGUIDLow())
    if notes then
        repeat
            panel(player, "NOTE\t" .. notes:GetUInt32(0) .. "\t" .. plain(notes:GetString(1), 200))
        until not notes:NextRow()
    end
    panel(player, "BOOK_END\t" .. count .. "\t" .. #C.effect_list)
end

local function save_note(player, entry, text)
    entry = entry_of(entry)
    if entry < 1 then
        return
    end
    text = plain(text or "", 200):gsub("\\", "/"):gsub("'", "''")
    if text == "" then
        CharDBExecute(string.format("DELETE FROM `rw_alch2_note` WHERE `guid` = %d AND `entry` = %d",
            player:GetGUIDLow(), entry))
    else
        CharDBExecute(string.format("REPLACE INTO `rw_alch2_note` (`guid`, `entry`, `text`) VALUES (%d, %d, '%s')",
            player:GetGUIDLow(), entry, text))
    end
end

build_primer = function()
    local d = C.data
    PAGES = {}
    local function page(title, lines)
        table.insert(PAGES, { title = title, lines = lines })
    end
    local forms = {}
    for _, base in ipairs(d.bases) do
        table.insert(forms, base.name .. " (" .. item_name(base.item) .. "): " .. base.use .. ".")
    end
    local lines = {
        "Every reagent carries one to three essences, each with an amount per unit. Only what you have found"
            .. " shows: brew and distil to learn.",
        "The cauldron: a form slot (a stack of vessels; the vessel decides what you make), six reagent slots of"
            .. " 1 to 5 units each, and five catalyst slots.",
        "In the pot every essence adds up. Designed recipes of essences form effects; how much forms decides each"
            .. " effect's tier, and your skill decides how many activate.",
        "One brew per vessel, all the same brew. Preview a pot anywhere; brew at an alchemy lab or a cooking fire.",
        "The forms:",
    }
    for _, f in ipairs(forms) do
        table.insert(lines, f)
    end
    page("How alchemy works", lines)

    lines = {}
    for _, cat in ipairs(d.categories) do
        local names = {}
        for _, e in ipairs(C.essence_list) do
            if e.category == cat.id then
                table.insert(names, e.name)
            end
        end
        table.insert(lines, cat.name .. ": " .. table.concat(names, ", ") .. ".")
    end
    for _, e in ipairs(C.essence_list) do
        table.insert(lines, e.name .. ": " .. e.covers .. ".")
    end
    page("The thirteen essences", lines)

    page("Forming effects", {
        "Totals: units x amount for every essence in the pot, extracts included. A total below zero counts as"
            .. " zero, and the overshoot makes the pot volatile.",
        "Recipes use essences up. The biggest recipes form first: a hidden unique of four or five essences,"
            .. " then three essences, then two, then one. Within a size, the one that can form the most sets goes"
            .. " first.",
        "A few effects are hidden uniques. Their essences and exact proportions are fixed by the world, they"
            .. " form before everything else, and they show as ??? until you discover one.",
        "A recipe forms as many whole sets as its ratio allows and takes them from the totals. What no recipe"
            .. " takes is left over, and leftovers make the pot volatile too (at half weight).",
        "Every effect has one essence its recipe always includes (Warmth always involves Heat). Its partners and"
            .. " ratio are this world's secret.",
        string.format("Tier from sets: T1 %d-%d, T2 %d-%d, T3 %d-%d, T4 %d-%d, T5 %d or more. A one-essence recipe"
            .. " needs about twice as many.", K.TIER_MIN[1], K.TIER_MIN[2] - 1, K.TIER_MIN[2], K.TIER_MIN[3] - 1,
            K.TIER_MIN[3], K.TIER_MIN[4] - 1, K.TIER_MIN[4], K.TIER_MIN[5] - 1, K.TIER_MIN[5]),
        "Formed effects are ranked by sets: only the top few activate. Every effect forms whether you know it or"
            .. " not; the first time one forms is a discovery (and a skill point).",
    })

    lines = {}
    local from = { "300+", "150-299", "1-149" }
    for i, row in ipairs(K.SKILL_ROWS) do
        table.insert(lines, string.format("Alchemy %s: %d active effects, up to T%d, %d vessels per pot.",
            from[i] or tostring(row[1]), row[2], row[3], row[4]))
    end
    table.insert(lines, "An effect that forms above your tier cap is held down to it; the excess makes the pot"
        .. " volatile.")
    table.insert(lines, "Ties at the cut: below 300 one is picked at random; at 300 and up they all activate"
        .. " (an overload) and the brew turns volatile.")
    table.insert(lines, "Potent catalysts add one active effect each, Impotent ones take one away (at least one"
        .. " stays). The rare cap catalysts can drop a named effect, merge two into one or split one into a"
        .. " lesser cousin; no brew ever wakes more than " .. K.MAX_ACTIVE .. " effects.")
    table.insert(lines, string.format("Herbalism, Mining, Enchanting and Alchemy together at %d or more let"
        .. " distilling find hidden catalyst properties.", K.COMBINED_HIDDEN))
    page("Skill", lines)

    page("Volatility", {
        "One score from essence below zero, power held down by your tier cap, overloads, and leftovers (at half"
            .. " weight). From Alchemy 300 it is cut by a quarter.",
        string.format("0-%d: stable. %d-%d: the brew is Volatile and misfires %s of uses (an extra effect, a splash"
            .. " at your feet, or a cloud at your feet).", K.VOLATILE_AT - 1, K.VOLATILE_AT, K.SLUDGE_AT - 1,
            pct(K.MISFIRE[1])),
        string.format("%d and up: a roll, likelier the higher it is, turns the pot to sludge, with a hint of what"
            .. " went wrong.", K.SLUDGE_AT),
        "A Stabiliser catalyst halves the score; a Wild one adds to it but lets effects form a tier above your cap.",
    })

    lines = { "A catalyst's modifier changes every active effect of the brew. A second copy of the same modifier does"
        .. " nothing; Potent and Impotent add up.",
        "Mixing catalysts change the pot before its recipes form (Double Essence, Hinge Stone, Copper Mirror)."
            .. " Cap catalysts change which formed effects wake (Net Sieve, Prune Ash, the crown and signet,"
            .. " Exhaust Crack, Fusing Salt, Unravel Thread, Dregs Salt)." }
    local entries = {}
    for entry in pairs(C.cat) do
        table.insert(entries, entry)
    end
    table.sort(entries)
    for _, entry in ipairs(entries) do
        local c = C.cat[entry]
        local m = C.modifier[c.modifier]
        table.insert(lines, string.format("%s (%s): %s - %s.", c.name or item_name(entry), c.rarity,
            m and m.name or c.modifier, c.text))
    end
    table.insert(lines, "Rare and legendary catalysts drop from rare and elite creatures. Legendary ones"
        .. " come only from rare elites and dungeon or raid bosses.")
    page("Catalysts", lines)

    page("Distilling and knowledge", {
        string.format("Distil %d units of a reagent at an alchemy lab or a cooking fire. One of its essences is"
            .. " picked at random (bigger amounts likelier, negative ones too) and revealed with its amount.",
            K.DISTIL_UNITS),
        string.format("You draw an extract of exactly that essence, %d times the amount: a pure, precise"
            .. " ingredient. A negative extract is a clean canceller.", K.EXTRACT_FACTOR),
        "Brewing teaches by results: each effect that forms marks which reagents in the pot gave its essences,"
            .. " without the amounts.",
        "About one reagent kind in a hundred hides a rare catalyst property. Only a distiller whose four crafts"
            .. " add up high enough can draw it out.",
    })

    lines = {}
    local known = {}
    for entry, a in pairs(d.reagents) do
        if a.primer and C.essence[a.main] then
            table.insert(known, entry)
        end
    end
    table.sort(known, function(a, b)
        local ea, eb = C.essence[d.reagents[a].main].index, C.essence[d.reagents[b].main].index
        if ea ~= eb then
            return ea < eb
        end
        return a < b
    end)
    local by = {}
    local order = {}
    for _, entry in ipairs(known) do
        local main = d.reagents[entry].main
        if not by[main] then
            by[main] = {}
            table.insert(order, main)
        end
        table.insert(by[main], item_name(entry))
    end
    table.insert(lines, "What the reagents around Northshire and Elwynn are mostly made of (their main"
        .. " essence; the rest is for you to find):")
    for _, main in ipairs(order) do
        table.insert(lines, essence_name(main) .. ": " .. table.concat(by[main], ", ") .. ".")
    end
    page("Northshire and Elwynn", lines)

    local anchors, seen = {}, {}
    for _, eff in ipairs(C.effect_list) do
        if not seen[eff.anchor] then
            seen[eff.anchor] = true
            table.insert(anchors, eff.anchor)
        end
    end
    for _, anchor in ipairs(anchors) do
        lines = { "Every recipe here includes " .. essence_name(anchor) .. "." }
        for _, eff in ipairs(C.effect_list) do
            if eff.anchor == anchor and not eff.unique then -- hidden uniques stay hidden
                local text = eff.name .. ": " .. eff.effect .. "."
                if eff.ward then
                    text = text .. " With Ward: " .. eff.ward .. "."
                end
                table.insert(lines, text)
            end
        end
        page(essence_name(anchor) .. " effects", lines)
    end
end

local function send_primer(player, page)
    if not catalog() then
        return
    end
    if not PAGES then
        build_primer()
    end
    local p = PAGES[page]
    if not p then
        return
    end
    panel(player, "PAGE\t" .. page .. "\t" .. plain(p.title, 60) .. "\t" .. #p.lines)
    for i, line in ipairs(p.lines) do
        panel(player, "PLINE\t" .. page .. "\t" .. i .. "\t" .. plain(line, 230))
    end
end

-- The reset of the old alchemy -------------------------------------------------------------------

local RESET_NOTICE = "Alchemy was rebuilt: reagents now carry essences, and designed recipes of essences form"
    .. " effects. Your old brews, extracts and notebook are gone. Type .alch and read the primer."

-- Removes the old items from an online player's bags and bank (in memory, world-update slot).
-- RemoveItem by entry (DestroyItemCount) never reaches the bank, so the bank is walked by slot:
-- bag 255 slots 39-66, then the bank bags in slots 67-73.
local function sweep_old(player)
    local removed, old = 0, {}
    for _, entry in ipairs(STATE.old_entries) do
        old[entry] = true
        local n = player:GetItemCount(entry)
        if n > 0 then
            player:RemoveItem(entry, n)
            removed = removed + n
        end
    end
    local function take(item)
        if item and old[item:GetEntry()] then
            local n = item:GetCount()
            player:RemoveItem(item, n)
            removed = removed + n
        end
    end
    for slot = 39, 66 do
        take(player:GetItemByPos(255, slot))
    end
    for bag = 67, 73 do
        local b = player:GetItemByPos(255, bag)
        if b and b:IsBag() then
            for slot = 0, b:GetBagSize() - 1 do
                take(player:GetItemByPos(bag, slot))
            end
        end
    end
    return removed
end

local function notice_once(player)
    local guid = player:GetGUIDLow()
    if guid > STATE.reset_max_guid then
        return
    end
    local q = CharDBQuery(string.format("SELECT 1 FROM `rw_alch2_flag` WHERE `guid` = %d AND `flag` = 'reset_notice'", guid))
    if q then
        return
    end
    CharDBExecute(string.format("INSERT IGNORE INTO `rw_alch2_flag` (`guid`, `flag`) VALUES (%d, 'reset_notice')", guid))
    say(player, RESET_NOTICE)
end

local function table_exists(db_query, name)
    local q = db_query("SELECT 1 FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = '"
        .. name .. "'")
    return q ~= nil
end

local function delete_in_chunks(sql_prefix, ids)
    local i = 1
    while i <= #ids do
        local chunk = {}
        for j = i, math.min(#ids, i + 199) do
            table.insert(chunk, ids[j])
        end
        CharDBQuery(sql_prefix .. " (" .. table.concat(chunk, ",") .. ")")
        i = i + 200
    end
end

-- One time (flag in rw_alch2_world): the old items leave offline characters (DB) and online ones
-- (memory), the old tables are cleared, and players are told. The old item_template rows stay.
local function reset_old()
    local q = WorldDBQuery(string.format("SELECT `entry` FROM `item_template` WHERE `entry` BETWEEN %d AND %d"
        .. " ORDER BY `entry`", K.OLD_FIRST, K.OLD_LAST))
    STATE.old_entries = {}
    if q then
        repeat
            table.insert(STATE.old_entries, q:GetUInt32(0))
        until not q:NextRow()
    end
    STATE.reset_max_guid = tonumber(world_value("reset_max_guid") or "0") or 0
    if world_value(K.RESET_FLAG) then
        return
    end
    log("resetting the old alchemy")
    -- Offline characters: bags, bank and mail, straight from the character DB.
    local items = {}
    local function collect(sql)
        local r = CharDBQuery(sql)
        if r then
            repeat
                table.insert(items, r:GetUInt32(0))
            until not r:NextRow()
        end
    end
    collect(string.format("SELECT ii.`guid` FROM `item_instance` ii JOIN `character_inventory` ci ON ci.`item` = ii.`guid`"
        .. " JOIN `characters` c ON c.`guid` = ci.`guid` WHERE ii.`itemEntry` BETWEEN %d AND %d AND c.`online` = 0",
        K.OLD_FIRST, K.OLD_LAST))
    local in_bags = #items
    collect(string.format("SELECT ii.`guid` FROM `item_instance` ii JOIN `mail_items` mi ON mi.`item_guid` = ii.`guid`"
        .. " JOIN `characters` c ON c.`guid` = mi.`receiver` WHERE ii.`itemEntry` BETWEEN %d AND %d AND c.`online` = 0",
        K.OLD_FIRST, K.OLD_LAST))
    if #items > 0 then
        delete_in_chunks("DELETE FROM `character_inventory` WHERE `item` IN", items)
        delete_in_chunks("DELETE FROM `mail_items` WHERE `item_guid` IN", items)
        delete_in_chunks("DELETE FROM `item_instance` WHERE `guid` IN", items)
        CharDBQuery("UPDATE `mail` m JOIN `characters` c ON c.`guid` = m.`receiver` SET m.`has_items` = 0"
            .. " WHERE m.`has_items` = 1 AND c.`online` = 0"
            .. " AND NOT EXISTS (SELECT 1 FROM `mail_items` mi WHERE mi.`mail_id` = m.`id`)")
    end
    log(string.format("reset: %d old items deleted for offline characters (%d in bags or bank, %d in mail)",
        #items, in_bags, #items - in_bags))
    -- The old knowledge and item rows.
    for _, name in ipairs({ "rw_alchemy_known", "rw_alchemy_note", "rw_alchemy_first", "rw_alchemy_owed" }) do
        if table_exists(CharDBQuery, name) then
            CharDBQuery("DELETE FROM `" .. name .. "`")
        end
    end
    if table_exists(WorldDBQuery, "rw_alchemy_item") then
        WorldDBQuery("DELETE FROM `rw_alchemy_item`")
    end
    local m = CharDBQuery("SELECT MAX(`guid`) FROM `characters`")
    STATE.reset_max_guid = (m and not m:IsNull(0)) and m:GetUInt32(0) or 0
    WorldDBQuery("REPLACE INTO `rw_alch2_world` (`name`, `value`) VALUES ('reset_max_guid', '" .. STATE.reset_max_guid .. "')")
    WorldDBQuery("REPLACE INTO `rw_alch2_world` (`name`, `value`) VALUES ('" .. K.RESET_FLAG .. "', '" .. os.time() .. "')")
    -- Online characters: in memory (they save it themselves), and told now.
    local removed = 0
    for _, player in ipairs(GetPlayersInWorld() or {}) do
        removed = removed + sweep_old(player)
        notice_once(player)
    end
    log("reset done: " .. removed .. " old items removed from online characters")
end

-- Catalyst drops --------------------------------------------------------------------------------
-- Every new catalyst item can drop: Potent and Impotent, the wave 10b modifiers and the cap and
-- mixing catalysts. Rare ones share a small chance on every rare or elite kill; legendary ones
-- only drop from rare elites and dungeon or raid bosses, at a tenth of the chance.
local function drop_lists()
    local rare, legendary = {}, {}
    for entry, c in pairs(C.cat) do
        if c.new then
            if c.rarity == "legendary" then
                table.insert(legendary, entry)
            elseif c.rarity == "rare" then
                table.insert(rare, entry)
            end
        end
    end
    table.sort(rare) -- deterministic pick order across reloads
    table.sort(legendary)
    STATE.drop_rare, STATE.drop_legendary = rare, legendary
end

local function on_kill_creature(_, killer, killed)
    if not STATE.cats_ready or not killer or not killed then
        return
    end
    local rank = killed.GetRank and killed:GetRank() or 0
    if rank < 1 or killed:GetLevel() + K.DROP_LEVEL_GAP < killer:GetLevel() then
        return
    end
    local boss = (killed.IsDungeonBoss and killed:IsDungeonBoss())
        or (killed.IsWorldBoss and killed:IsWorldBoss())
    if not STATE.drop_rare then
        drop_lists()
    end
    local roll = math.random()
    local list, rarity
    if (boss or K.DROP_LEGENDARY_RANKS[rank]) and roll < K.DROP_LEGENDARY_CHANCE then
        list, rarity = STATE.drop_legendary, "legendary"
    elseif roll < K.DROP_CHANCE then
        list, rarity = STATE.drop_rare, "rare"
    end
    if not list or #list == 0 then
        return
    end
    local entry = list[math.random(1, #list)]
    later(killer, function(p)
        give(p, entry, 1)
        say(p, "Among the remains you find a " .. rarity .. " catalyst: " .. item_name(entry) .. ".")
    end)
end

-- PLAYER_EVENT_ON_LOOT_ITEM fires for gameobject loot too and carries the loot source's GUID, so
-- a chest or a fishing pool gives a small extra chance at a rare catalyst. Legendary ones stay a
-- kill-only reward (rare elites and bosses). The hook exits on the first cheap check for every
-- ordinary loot.
local function on_loot_item(_, player, _, _, guid)
    if not STATE.cats_ready or not player or not guid then
        return
    end
    local go = player:GetMap():GetWorldObject(guid)
    if not go or go:GetTypeId() ~= EV.TYPE_GAMEOBJECT or not LOOT_GO[go:GetEntry()] then
        return
    end
    if math.random() >= K.DROP_GO_CHANCE then
        return
    end
    if not STATE.drop_rare then
        drop_lists()
    end
    local list = STATE.drop_rare
    if not list or #list == 0 then
        return
    end
    local entry = list[math.random(1, #list)]
    later(player, function(p)
        give(p, entry, 1)
        say(p, "Inside you find a rare catalyst: " .. item_name(entry) .. ".")
    end)
end

-- The window link -------------------------------------------------------------------------------

local function split(text)
    local fields = {}
    for field in (text .. "\t"):gmatch("([^\t]*)\t") do
        fields[#fields + 1] = field
    end
    return fields
end

local function hello(player)
    send_state(player)
    if catalog() then
        send_cats(player)
        send_all_known(player)
    end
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
    if verb == "HELLO" or verb == "OPEN" then
        local E = effects_api()
        if verb == "HELLO" and E then
            -- A RustWrath client: name and draw the effect auras in its aura bar.
            E.send_displays(sender)
        end
        hello(sender)
    elseif not catalog() then
        if verb == "PREVIEW" then
            -- The window waits for PREVIEW_END, not RESULT, after a preview.
            panel(sender, "PREVIEW_END\t0\tAlchemy data is not loaded (rustwrath_alchemy_data.lua).")
        else
            result(sender, false, "Alchemy data is not loaded (rustwrath_alchemy_data.lua).")
        end
    elseif verb == "PREVIEW" then
        preview(sender, parse_pot(f))
    elseif verb == "BREW" then
        local pot = parse_pot(f)
        -- Item types may be created: the world-update slot, not this chat hook.
        later(sender, function(p)
            local ok, text, changed = brew(p, pot)
            send_lines(p, ok, text, true)
            send_state(p)
            if changed then
                send_known(p, changed)
            end
        end)
    elseif verb == "DISTIL" then
        local entry = entry_of(f[2])
        later(sender, function(p)
            local ok, text, changed, new_cat = distil(p, entry)
            send_lines(p, ok, text, ok)
            send_state(p)
            if changed then
                send_known(p, changed)
            end
            if new_cat then
                -- The catalyst extract's tooltip and catalyst-slot modifier come from CATS.
                send_cats(p)
            end
        end)
    elseif verb == "BOOK" then
        send_book(sender)
    elseif verb == "NOTE" then
        save_note(sender, f[2], f[3])
    elseif verb == "PRIMER" then
        send_primer(sender, math.floor(tonumber(f[2]) or 1))
    end
    return false
end

local function on_command(_, player, command)
    if not player or tostring(command):lower() ~= "alch" then
        return
    end
    -- Always ask the window to open: a `.reload ALE` forgets which clients said HELLO, and the
    -- window answers SHOW with OPEN. Only a client that stays silent is told it needs the window.
    local guid = player:GetGUIDLow()
    panel(player, "SHOW")
    send_state(player)
    later(player, function(p)
        if not WINDOW[guid] then
            say(p, "Alchemy needs the RustWrath client's alchemy window.")
        end
    end, 2000)
    return false
end

local function on_login(_, player)
    local guid = player:GetGUIDLow()
    WINDOW[guid] = nil
    PENDING[guid] = nil
    COOL[guid] = nil
    KNOW[guid] = nil
    -- The old items, in memory (a character that was online during the reset, or one restored
    -- from a backup), and the one-time notice.
    later(player, function(p)
        if #STATE.old_entries > 0 then
            local n = sweep_old(p)
            if n > 0 then
                log(string.format("removed %d old alchemy items from %s", n, p:GetName()))
            end
        end
        notice_once(p)
    end, 2000)
    -- The shapes' auras and the throws' targeting go out on the window's HELLO, which a
    -- RustWrath client sends on entering the world. Not here: with every wave that is ~540 rows,
    -- and ~1500 playerbots log in at server start (they never send HELLO).
end

local function on_logout(_, player)
    local guid = player:GetGUIDLow()
    KNOW[guid] = nil
    WINDOW[guid] = nil
    PENDING[guid] = nil
    COOL[guid] = nil
end

RegisterServerEvent(EV.ADDON_ON_MESSAGE, on_addon)
RegisterPlayerEvent(EV.PLAYER_ON_COMMAND, on_command)
RegisterPlayerEvent(EV.PLAYER_ON_LOGIN, on_login)
RegisterPlayerEvent(EV.PLAYER_ON_LOGOUT, on_logout)
RegisterPlayerEvent(EV.PLAYER_ON_SPELL_CAST, on_throw_cast)
RegisterPlayerEvent(EV.PLAYER_ON_KILL_CREATURE, on_kill_creature)
RegisterPlayerEvent(EV.PLAYER_ON_LOOT_ITEM, on_loot_item)

-- Setup, once every script has loaded (the effects file loads after this one): the reset, the
-- known item types and their use handlers, Potent and Impotent, and the effect shapes
-- (world-update slot).
CreateLuaEvent(function()
    reset_old()
    if not catalog() then
        log("data file (rustwrath_alchemy_data.lua, version 2) is not loaded")
        return
    end
    load_items()
    local count = 0
    for entry, item in pairs(ITEMS) do
        if item.kind == "brew" or item.kind == "sludge" then
            hook_use(entry)
            count = count + 1
        end
    end
    ensure_catalyst_items()
    local E = effects_api()
    if E then
        E.ensure_shapes()
        local q = WorldDBQuery(string.format("SELECT `entry`, `spellid_1` FROM `item_template` WHERE `entry` BETWEEN %d AND %d",
            K.ITEM_RANGE.brew[1], K.ITEM_RANGE.sludge[2]))
        if q then
            repeat
                if E.throw_base(q:GetUInt32(1)) then
                    THROWN[q:GetUInt32(0)] = true
                end
            until not q:NextRow()
        end
        local players = GetPlayersInWorld() or {}
        for _, player in ipairs(players) do
            E.send_throws(player)
        end
    else
        log("effects file (rustwrath_alchemy_effects.lua) is not loaded")
    end
    log("ready: " .. count .. " usable alchemy item types")
end, 1000, 1)

-- Exposed for tuning from the console and for later waves.
RustWrathAlchemy = { catalog = catalog, profile = profile, form_pot = form_pot, check_pot = check_pot,
    items = ITEMS, tunables = K }

log("loaded; seed " .. SEED:sub(1, 4) .. "...")
