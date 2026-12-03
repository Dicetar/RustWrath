--[[
RustWrath: experimental alchemy, phase 1. ALE (Eluna) Lua, live: no core rebuild, no restart.

Design: `docs/architecture/alchemy-experimental-brewing.md`; catalog:
`docs/architecture/alchemy-catalog.md`, as data in `rustwrath_alchemy_data.lua`.

Phase 1 is the engine and the window, without items:
- every eligible reagent's hidden qualities, from the catalog's themes and the server seed;
- distillation at an alchemy lab or a cooking fire: it reveals a reagent's qualities and signs
  in the notebook and works out the extract. Extract items need live item types (H01), so the
  extracts are written to `rw_alchemy_owed` and handed out as items in phase 2;
- the compiler, which turns a pot into effects, synergies, tiers, chances and yield. In phase 1
  it only runs as a dry run (TEST), for GM accounts, to tune the numbers: no items are used up;
- the notebook (qualities found, notes), the primer, and skill-ups for first distillations.

Install: copy this file and `rustwrath_alchemy_data.lua` into the server's `run\lua_scripts`
folder (ALE auto-reloads them; `.reload ALE` does the same). Tables are created on load.

The RustWrath window (`crates/benilla-app/assets/ui/Alchemy.xml`) talks to this script over
addon whispers to oneself under the prefix RWALCH, TAB-separated:
Client to server:
  HELLO                         this client has the window: STATE
  OPEN                          the window opened or wants a refresh: STATE
  DISTIL <entry> <units> <metal entry> <bars>
                                distil `units` of a reagent with `bars` of a metal: RESULT, STATE
  TEST <base> <entry> <units> [<entry> <units> ...]
                                GM only: dry-run a pot (no items used): RESULT lines
  BOOK                          the notebook: KNOWN and NOTE lines, then BOOK_END
  NOTE <entry> <text>           save a note on a reagent
  PRIMER <page>                 a primer page: PAGE, then PLINE lines
Server to client:
  SHOW                          open the window (`.alch`)
  STATE <station 0/1> <skill> <slots> <effect cap> <gm 0/1> <primer pages>
  RESULT <ok 0/1> <text>        one result line (several may follow one request)
  KNOWN <entry> <quality>:<+|->[:<strength>],...
  NOTE <entry> <text>
  BOOK_END <reagents>
  PAGE <page> <title> <lines>
  PLINE <page> <index> <text>
The server is authoritative: everything the client sends is checked again here.
]]

local PREFIX = "RWALCH"
local TAG = "|cffb07cff[Alchemy]|r "
local ADDON_EVENT_ON_MESSAGE = 30
local CHAT_MSG_WHISPER = 7
local PLAYER_EVENT_ON_LOGIN = 3
local PLAYER_EVENT_ON_COMMAND = 42
local PLAYER_EVENT_ON_SPELL_CAST = 5

local STATION_RANGE = 6 -- yards from a cooking fire or an alchemy lab
local FOCUS_COOKING_FIRE, FOCUS_ALCHEMY_LAB = 4, 663 -- SpellFocusObject.dbc
local GAMEOBJECT_TYPE_SPELL_FOCUS = 8
local ELIGIBLE_CLASS = { [0] = true, [3] = true, [5] = true, [7] = true, [15] = true }
local TRACE = 0.5 -- concentrations below this vanish
local MAX_UNITS = 10 -- per pot slot
local DISTIL_MIN, DISTIL_MAX = 5, 20 -- units per distillation

-- Skill breakpoints (est.): effect cap and reagent slots.
local CAP_BY_SKILL = { { 375, 15 }, { 300, 12 }, { 225, 9 }, { 150, 7 }, { 75, 5 }, { 1, 3 } }
local SLOTS_BY_SKILL = { { 150, 5 }, { 75, 4 }, { 1, 3 } }

-- Distillation: bars of metal per 10 units, by item quality (grey/white, green, blue and up).
local BARS_PER_10 = { [0] = { 1, 2 }, [1] = { 1, 2 }, [2] = { 2, 4 }, [3] = { 4, 8 } }

-- Mishaps by the families of a reacting pair (design doc, "Mishaps").
local MISHAP_BY_FAMILIES = {
    ["cold|heat"] = "Steam burst: fire damage to you and everyone within 5 yd",
    ["decay|life"] = "Size flux: giant or tiny for 2 min",
    ["light|shadow"] = "Flicker: you glow for 2 min",
    ["earth|motion"] = "Lurch: a random 10 yd blink, then rooted 3 s",
    ["mind|mind"] = "Sheep: polymorphed 10 s",
    ["earth|storm"] = "Grounded: struck by lightning and stunned 2 s",
}
local MISHAP_LIST = {
    MISHAP_BY_FAMILIES["cold|heat"], MISHAP_BY_FAMILIES["decay|life"], MISHAP_BY_FAMILIES["light|shadow"],
    MISHAP_BY_FAMILIES["earth|motion"], MISHAP_BY_FAMILIES["mind|mind"], MISHAP_BY_FAMILIES["earth|storm"],
}

local function log(text)
    PrintInfo("[rustwrath_alchemy] " .. text)
end

-- Storage ----------------------------------------------------------------------------------

WorldDBQuery("CREATE TABLE IF NOT EXISTS `rw_alchemy_world` ("
    .. "`name` VARCHAR(32) NOT NULL PRIMARY KEY,"
    .. " `value` VARCHAR(255) NOT NULL"
    .. ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='RustWrath experimental alchemy: seed'")
CharDBQuery("CREATE TABLE IF NOT EXISTS `rw_alchemy_known` ("
    .. "`guid` INT UNSIGNED NOT NULL, `entry` INT UNSIGNED NOT NULL, `quality` VARCHAR(16) NOT NULL,"
    .. " `sign` TINYINT NOT NULL, `strength` TINYINT NULL,"
    .. " PRIMARY KEY (`guid`, `entry`, `quality`)"
    .. ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='RustWrath alchemy: qualities a character found'")
CharDBQuery("CREATE TABLE IF NOT EXISTS `rw_alchemy_note` ("
    .. "`guid` INT UNSIGNED NOT NULL, `entry` INT UNSIGNED NOT NULL, `note` VARCHAR(200) NOT NULL,"
    .. " PRIMARY KEY (`guid`, `entry`)"
    .. ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='RustWrath alchemy: notebook notes'")
CharDBQuery("CREATE TABLE IF NOT EXISTS `rw_alchemy_first` ("
    .. "`guid` INT UNSIGNED NOT NULL, `kind` VARCHAR(8) NOT NULL, `id` VARCHAR(32) NOT NULL,"
    .. " PRIMARY KEY (`guid`, `kind`, `id`)"
    .. ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='RustWrath alchemy: firsts that gave a skill point'")
CharDBQuery("CREATE TABLE IF NOT EXISTS `rw_alchemy_owed` ("
    .. "`guid` INT UNSIGNED NOT NULL, `quality` VARCHAR(16) NOT NULL, `strength` TINYINT NOT NULL,"
    .. " `count` INT UNSIGNED NOT NULL DEFAULT 0,"
    .. " PRIMARY KEY (`guid`, `quality`, `strength`)"
    .. ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='RustWrath alchemy: extracts owed until phase 2'")

local function load_seed()
    local query = WorldDBQuery("SELECT `value` FROM `rw_alchemy_world` WHERE `name` = 'seed'")
    if query then
        return query:GetString(0)
    end
    local seed = string.format("%08x%08x", os.time() % 4294967296, math.random(0, 2147483646))
    WorldDBQuery("INSERT IGNORE INTO `rw_alchemy_world` (`name`, `value`) VALUES ('seed', '" .. seed .. "')")
    query = WorldDBQuery("SELECT `value` FROM `rw_alchemy_world` WHERE `name` = 'seed'")
    log("new server seed")
    return query and query:GetString(0) or seed
end

local SEED = load_seed()

-- Deterministic numbers from the seed: FNV-1a over the key, 32 bits, kept exact in doubles
-- (16777619 = 2^24 + 403, so the product is split to stay under 2^53).
local function hash(...)
    local parts = { SEED, ... }
    for i = 1, #parts do
        parts[i] = tostring(parts[i])
    end
    local text = table.concat(parts, "|")
    local h = 2166136261
    for i = 1, #text do
        h = bit32.bxor(h, text:byte(i))
        h = ((h % 256) * 16777216 + h * 403) % 4294967296
    end
    return h
end

local function rand(...)
    return hash(...) / 4294967296
end

local function randint(lo, hi, ...)
    return lo + math.floor(rand(...) * (hi - lo + 1))
end

-- The catalog, indexed on first use -------------------------------------------------------

local C -- built by catalog()

local function pair_key(a, b)
    if a < b then
        return a .. "|" .. b
    end
    return b .. "|" .. a
end

local function catalog()
    if C then
        return C
    end
    local data = RUSTWRATH_ALCHEMY_DATA
    if type(data) ~= "table" then
        return nil
    end
    C = { data = data, quality = {}, family = {}, metal = {}, ordinary = {}, pairs = {}, pair_list = {},
        base = {}, base_item = {}, synergy = {} }
    for _, family in ipairs(data.families) do
        C.family[family.id] = family
        C.metal[family.metal] = family
        for _, q in ipairs(family.qualities) do
            local info = data.qualities[q]
            if not info then
                log("catalog: quality " .. q .. " has no entry; skipped")
            else
                C.quality[q] = { id = q, name = info.name, effect = info.effect, ward = info.ward,
                    harmful = info.harmful and true or false, family = family.id,
                    modifier = family.modifiers and true or false }
                if not family.modifiers then
                    table.insert(C.ordinary, q)
                end
            end
        end
    end
    for _, base in ipairs(data.bases) do
        C.base[base.id] = base
        C.base_item[base.item] = base
    end
    -- Reactive pairs: the themed ones, then the seed's hidden ones (never two members of one
    -- synergy's core, never a pair already taken).
    local function add_pair(a, b, themed)
        local key = pair_key(a, b)
        if C.pairs[key] or a == b or not C.quality[a] or not C.quality[b] then
            return false
        end
        local fa, fb = C.quality[a].family, C.quality[b].family
        local families = fa < fb and (fa .. "|" .. fb) or (fb .. "|" .. fa)
        local pair = { a = a, b = b, themed = themed, threshold = randint(1, 3, "pair", key),
            mishap = MISHAP_BY_FAMILIES[families] or MISHAP_LIST[randint(1, #MISHAP_LIST, "mishap", key)] }
        C.pairs[key] = pair
        table.insert(C.pair_list, pair)
        return true
    end
    for _, p in ipairs(data.pairs) do
        add_pair(p[1], p[2], true)
    end
    local same_core = {}
    for _, s in ipairs(data.synergies) do
        for i = 1, #s.members do
            for j = i + 1, #s.members do
                same_core[pair_key(s.members[i], s.members[j])] = true
            end
        end
    end
    local wanted, tries = data.hidden_pairs or 0, 0
    while wanted > 0 and tries < 1000 do
        tries = tries + 1
        local a = C.ordinary[randint(1, #C.ordinary, "hidden", tries, "a")]
        local b = C.ordinary[randint(1, #C.ordinary, "hidden", tries, "b")]
        if C.quality[a].family ~= C.quality[b].family and not same_core[pair_key(a, b)]
            and add_pair(a, b, false) then
            wanted = wanted - 1
        end
    end
    local function reacts(a, b)
        return C.pairs[pair_key(a, b)] ~= nil
    end
    -- Synergies: core members, one surprise member (never one reacting with a core member), the
    -- target weights and the window.
    for _, s in ipairs(data.synergies) do
        local ok = true
        for _, m in ipairs(s.members) do
            if not C.quality[m] or C.quality[m].modifier then
                log("catalog: synergy " .. s.id .. " names unknown or modifier quality " .. tostring(m))
                ok = false
            end
        end
        for i = 1, #s.members do
            for j = i + 1, #s.members do
                if reacts(s.members[i], s.members[j]) then
                    log("catalog: synergy " .. s.id .. " holds a reactive pair; skipped")
                    ok = false
                end
            end
        end
        if ok then
            local members = {}
            for _, m in ipairs(s.members) do
                table.insert(members, m)
            end
            if #members < 5 then
                for t = 1, 50 do
                    local q = C.ordinary[randint(1, #C.ordinary, "surprise", s.id, t)]
                    local fits = true
                    for _, m in ipairs(members) do
                        if m == q or reacts(m, q) then
                            fits = false
                        end
                    end
                    if fits then
                        table.insert(members, q)
                        break
                    end
                end
            end
            local weights, total = {}, 0
            for _, m in ipairs(members) do
                weights[m] = randint(1, 6, "weight", s.id, m)
                total = total + weights[m]
            end
            local target = {}
            for _, m in ipairs(members) do
                target[m] = weights[m] / total
            end
            table.insert(C.synergy, { id = s.id, name = s.name, effect = s.effect, members = members,
                target = target, window = 0.05 + 0.10 * rand("window", s.id) })
        end
    end
    log(string.format("catalog v%d: %d qualities, %d pairs, %d synergies", data.version or 0,
        #C.ordinary, #C.pair_list, #C.synergy))
    return C
end

-- Reagents ---------------------------------------------------------------------------------

local PROFILE = {} -- entry -> profile, or false when the item is not a reagent

local function derive_themes(name, class, sub)
    local lower = (" " .. name:lower() .. " "):gsub("[^%a]", " ")
    for _, group in ipairs(C.data.keywords) do
        for _, word in ipairs(group.words) do
            if lower:find(" " .. word .. " ", 1, true) or lower:find(" " .. word .. "s ", 1, true) then
                return group.themes
            end
        end
    end
    return C.data.classes[class .. ":" .. sub] or C.data.classes[tostring(class)] or { "vitality", "calm" }
end

-- A reagent's hidden qualities: { entry, name, quality (item quality), list = {q, ...},
-- strength = {q = n} }. The main theme is 4..10, the others -8..8 (one in five negative), a
-- modifier 2..6, and one surprise quality -4..4 that no theme names.
local extract_hook -- phase 2: an extract item's profile (set below, where the items are)
local give_extract -- phase 2: (player, quality, strength, count) -> entry or nil, reason

local function profile(entry)
    entry = tonumber(entry)
    if not entry then
        return nil
    end
    if extract_hook then
        local ex = extract_hook(entry)
        if ex then
            return ex
        end
    end
    if PROFILE[entry] ~= nil then
        return PROFILE[entry] or nil
    end
    PROFILE[entry] = false
    if not catalog() or C.base_item[entry] or C.metal[entry] then
        return nil
    end
    local template = GetItemTemplate(entry)
    if not template then
        return nil
    end
    local class, sub, iq = template:GetClass(), template:GetSubClass(), template:GetQuality()
    if not ELIGIBLE_CLASS[class] or iq >= 5 then
        return nil
    end
    local name = template:GetName()
    local authored = C.data.reagents[entry]
    local themes = {}
    for _, q in ipairs(authored or derive_themes(name, class, sub)) do
        if C.quality[q] then
            table.insert(themes, q)
        end
    end
    if #themes == 0 then
        return nil
    end
    local p = { entry = entry, name = name, quality = iq, list = {}, strength = {},
        primer = authored and authored.primer or false }
    for i, q in ipairs(themes) do
        local s
        if C.quality[q].modifier then
            s = randint(2, 6, "mod", entry, q)
        elseif i == 1 then
            s = randint(4, 10, "main", entry, q)
        else
            s = randint(1, 8, "theme", entry, q)
            if rand("neg", entry, q) < 0.2 then
                s = -s
            end
        end
        table.insert(p.list, q)
        p.strength[q] = s
    end
    for t = 1, 50 do
        local q = C.ordinary[randint(1, #C.ordinary, "quirk", entry, t)]
        if not p.strength[q] then
            local s = randint(1, 4, "quirk-s", entry)
            if rand("quirk-neg", entry) < 0.35 then
                s = -s
            end
            table.insert(p.list, q)
            p.strength[q] = s
            break
        end
    end
    PROFILE[entry] = p
    return p
end

-- Players ----------------------------------------------------------------------------------

local WINDOW = {} -- characters whose client said HELLO this session

local function skill_of(player)
    local skill = catalog() and C.data.skill or 171
    if not player:HasSkill(skill) then
        return 0
    end
    return player:GetSkillValue(skill)
end

local function by_skill(table_, skill)
    for _, row in ipairs(table_) do
        if skill >= row[1] then
            return row[2]
        end
    end
    return 0
end

-- Cooking fires and alchemy labs: every spell-focus object with one of the two focus ids.
local STATION = {}
do
    local query = WorldDBQuery(string.format(
        "SELECT `entry` FROM `gameobject_template` WHERE `type` = %d AND `Data0` IN (%d, %d)",
        GAMEOBJECT_TYPE_SPELL_FOCUS, FOCUS_COOKING_FIRE, FOCUS_ALCHEMY_LAB))
    local n = 0
    if query then
        repeat
            STATION[query:GetUInt32(0)] = true
            n = n + 1
        until not query:NextRow()
    end
    log(n .. " cooking fire and alchemy lab objects")
end

local function at_station(player)
    for _, go in ipairs(player:GetGameObjectsInRange(STATION_RANGE) or {}) do
        if STATION[go:GetEntry()] then
            return true
        end
    end
    return false
end

local function panel(player, line)
    player:SendAddonMessage(PREFIX, line, CHAT_MSG_WHISPER, player)
end

local function item_name(entry)
    local template = GetItemTemplate(entry)
    return template and template:GetName() or ("item " .. entry)
end

local function say(player, text)
    player:SendBroadcastMessage(TAG .. text)
end

-- Plain text under the 255-byte chat cap, without TABs or UI escapes.
local function plain(text, limit)
    return (tostring(text):gsub("|", "/"):gsub("[\t\r\n]", " ")):sub(1, limit or 220)
end

local function result(player, ok, text)
    panel(player, "RESULT\t" .. (ok and 1 or 0) .. "\t" .. plain(text))
end

local function primer_pages()
    if not catalog() then
        return 0
    end
    return #C.data.families + 1
end

local function send_state(player)
    local skill = skill_of(player)
    panel(player, table.concat({ "STATE", at_station(player) and 1 or 0, skill, by_skill(SLOTS_BY_SKILL, skill),
        by_skill(CAP_BY_SKILL, skill), player:GetGMRank() > 0 and 1 or 0, primer_pages() }, "\t"))
end

local function first(player, kind, id)
    local guid = player:GetGUIDLow()
    local query = CharDBQuery(string.format(
        "SELECT 1 FROM `rw_alchemy_first` WHERE `guid` = %d AND `kind` = '%s' AND `id` = '%s'", guid, kind, id))
    if query then
        return false
    end
    CharDBExecute(string.format("INSERT IGNORE INTO `rw_alchemy_first` (`guid`, `kind`, `id`) VALUES (%d, '%s', '%s')",
        guid, kind, id))
    return true
end

local function skill_point(player)
    local skill = C.data.skill
    if player:HasSkill(skill) and player:GetSkillValue(skill) < player:GetMaxSkillValue(skill) then
        player:AdvanceSkill(skill, 1)
        return true
    end
    return false
end

-- Distillation -----------------------------------------------------------------------------

-- Bars of metal a perfect distillation of `units` of this reagent takes for this family.
local function ideal_bars(p, family, units)
    local band = BARS_PER_10[math.min(p.quality, 3)]
    local per10 = band[1] + (band[2] - band[1]) * rand("bars", p.entry, family)
    return math.max(1, math.floor(units * per10 / 10 + 0.5))
end

local function reveal(player, p, perfect_quality)
    local guid = player:GetGUIDLow()
    for _, q in ipairs(p.list) do
        local s = p.strength[q]
        local strength = q == perfect_quality and tostring(s) or "NULL"
        CharDBExecute(string.format("INSERT INTO `rw_alchemy_known` (`guid`, `entry`, `quality`, `sign`, `strength`)"
            .. " VALUES (%d, %d, '%s', %d, %s) ON DUPLICATE KEY UPDATE `strength` = IFNULL(%s, `strength`)",
            guid, p.entry, q, s < 0 and -1 or 1, strength, strength))
    end
end

local function distil(player, entry, units, metal, bars)
    if not catalog() then
        return false, "Alchemy data is not loaded (rustwrath_alchemy_data.lua)."
    end
    if skill_of(player) < 1 then
        return false, "Distilling needs the Alchemy profession."
    end
    if not at_station(player) then
        return false, "Distil at an alchemy lab or a cooking fire."
    end
    local p = profile(entry)
    if not p then
        return false, "That isn't something you can distil."
    end
    local family = C.metal[metal]
    if not family then
        return false, "That isn't a distilling metal. Each family has its own; see the primer."
    end
    if units < DISTIL_MIN or units > DISTIL_MAX then
        return false, string.format("Distil %d to %d units at a time.", DISTIL_MIN, DISTIL_MAX)
    end
    if bars < 1 or bars > 40 then
        return false, "Use 1 to 40 bars."
    end
    if player:GetItemCount(entry) < units then
        return false, "You don't have " .. units .. " " .. p.name .. "."
    end
    if player:GetItemCount(metal) < bars then
        return false, "You don't have " .. bars .. " bars of that metal."
    end
    -- The strongest quality of the metal's family in this reagent, by size.
    local target, size = nil, 0
    for _, q in ipairs(p.list) do
        if C.quality[q].family == family.id and math.abs(p.strength[q]) > size then
            target, size = q, math.abs(p.strength[q])
        end
    end
    if not target then
        player:RemoveItem(entry, 1)
        return true, string.format("The %s won't bind with %s. One unit is lost; the metal is not.",
            item_name(metal), p.name)
    end
    player:RemoveItem(entry, units)
    player:RemoveItem(metal, bars)
    local ideal = ideal_bars(p, family.id, units)
    local closeness = math.max(0, 1 - math.abs(bars - ideal) / ideal)
    local s = p.strength[target]
    local strength = (s < 0 and -1 or 1) * math.max(1, math.floor(math.abs(s) * (0.4 + 0.6 * closeness) + 0.5))
    local count = math.max(1, math.floor(units / 5 * (0.5 + 0.5 * closeness) + 0.5))
    local perfect = bars == ideal
    reveal(player, p, perfect and target or nil)
    local given = give_extract and give_extract(player, target, strength, count)
    if not given then
        -- No live item loader: keep the extract owed, as phase 1 did.
        CharDBExecute(string.format("INSERT INTO `rw_alchemy_owed` (`guid`, `quality`, `strength`, `count`)"
            .. " VALUES (%d, '%s', %d, %d) ON DUPLICATE KEY UPDATE `count` = `count` + %d",
            player:GetGUIDLow(), target, strength, count, count))
    end
    local lines = {}
    local names = {}
    for _, q in ipairs(p.list) do
        table.insert(names, (p.strength[q] < 0 and "-" or "+") .. C.quality[q].name)
    end
    table.insert(lines, p.name .. " holds: " .. table.concat(names, ", ") .. ".")
    local clarity
    if perfect then
        clarity = "The distillate runs clear."
    elseif closeness >= 0.75 then
        clarity = "The distillate is faintly cloudy."
    elseif closeness >= 0.4 then
        clarity = "The distillate is cloudy."
    else
        clarity = "The distillate is murky."
    end
    table.insert(lines, string.format("%s You draw %d Extract of %s (%+d)%s.", clarity, count,
        C.quality[target].name, strength, given and "" or ", kept for you until extracts can be items"))
    if first(player, "reagent", tostring(p.entry)) and skill_point(player) then
        table.insert(lines, "First distillation of " .. p.name .. ": your Alchemy skill rises.")
    end
    return true, table.concat(lines, "\n")
end

-- The compiler -----------------------------------------------------------------------------

local function tier_of(strength)
    if strength >= 8 then
        return 1
    elseif strength >= 6 then
        return 2
    elseif strength >= 4 then
        return 3
    elseif strength >= 2 then
        return 4
    end
    return 5
end

-- Vague words for a quality, for hints: its family's sense, not its name.
local SENSE = {
    heat = "smoke", cold = "frost", motion = "a breeze", life = "green sap", decay = "rot",
    earth = "wet stone", light = "sunlight", mind = "a dream", storm = "ozone", shadow = "dusk",
    arcane = "old paper",
}

-- Turns a pot into its result. `pot` = { base = id, slots = { {entry, units}, ... } };
-- `skill` the brewer's Alchemy. Returns a result table, or nil and a reason.
local function compile(pot, skill)
    if not catalog() then
        return nil, "Alchemy data is not loaded (rustwrath_alchemy_data.lua)."
    end
    if not C.base[pot.base] then
        return nil, "Choose a base."
    end
    local slots = by_skill(SLOTS_BY_SKILL, skill)
    if #pot.slots == 0 then
        return nil, "Put at least one reagent in the pot."
    end
    if #pot.slots > slots then
        return nil, string.format("Your Alchemy allows %d reagent slots.", slots)
    end
    local seen, total = {}, 0
    local conc = {}
    for _, slot in ipairs(pot.slots) do
        local p = profile(slot.entry)
        if not p then
            return nil, "Something in the pot isn't a reagent."
        end
        if seen[p.entry] then
            return nil, "Each reagent goes in one slot."
        end
        seen[p.entry] = true
        if slot.units < 1 or slot.units > MAX_UNITS then
            return nil, string.format("Each slot takes 1 to %d units.", MAX_UNITS)
        end
        total = total + slot.units
        for _, q in ipairs(p.list) do
            conc[q] = (conc[q] or 0) + slot.units * p.strength[q]
        end
    end
    for q, v in pairs(conc) do
        conc[q] = v / total
    end
    -- Reactive pairs cancel; a big cancellation is unstable.
    local instability, reactions = 0, {}
    for _, pair in ipairs(C.pair_list) do
        local a, b = conc[pair.a] or 0, conc[pair.b] or 0
        if a > 0 and b > 0 then
            local small, big = math.min(a, b), math.max(a, b)
            conc[pair.a], conc[pair.b] = a - small, b - small
            if big > 3 and small >= pair.threshold then
                instability = instability + small
                table.insert(reactions, pair)
            end
        end
    end
    local present = {}
    for q, v in pairs(conc) do
        if v >= TRACE then
            present[q] = v
        end
    end
    -- Synergies: members in a hidden ratio merge; the closest match takes contested members.
    local candidates, near = {}, {}
    for _, s in ipairs(C.synergy) do
        local missing, sum = 0, 0
        for _, m in ipairs(s.members) do
            if present[m] and not C.quality[m].modifier then
                sum = sum + present[m]
            else
                missing = missing + 1
            end
        end
        if missing == 0 then
            local err, worst, over = 0, nil, false
            for _, m in ipairs(s.members) do
                local e = present[m] / sum / s.target[m] - 1
                if math.abs(e) > err then
                    err, worst, over = math.abs(e), m, e > 0
                end
            end
            if err <= s.window then
                table.insert(candidates, { s = s, closeness = 1 - err / s.window, sum = sum })
            elseif err <= 3 * s.window then
                table.insert(near, { s = s, worst = worst, over = over, members = true })
            end
        elseif missing == 1 and #s.members >= 3 then
            table.insert(near, { s = s })
        end
    end
    table.sort(candidates, function(x, y)
        if x.closeness ~= y.closeness then
            return x.closeness > y.closeness
        end
        return x.s.id < y.s.id
    end)
    local effects, used = {}, {}
    for _, c in ipairs(candidates) do
        local free = true
        for _, m in ipairs(c.s.members) do
            if used[m] then
                free = false
            end
        end
        if free then
            for _, m in ipairs(c.s.members) do
                used[m] = true
            end
            local strength = c.sum * (1.25 + 0.5 * c.closeness)
            table.insert(effects, { kind = "synergy", id = c.s.id, name = c.s.name, effect = c.s.effect,
                strength = strength, closeness = c.closeness })
        end
    end
    local modifiers = {}
    for q, v in pairs(present) do
        if not used[q] then
            if C.quality[q].modifier then
                table.insert(modifiers, { q = q, v = v })
            else
                table.insert(effects, { kind = "quality", id = q, name = C.quality[q].name,
                    effect = C.quality[q].effect, strength = v })
            end
        end
    end
    local power = 0
    for _, e in ipairs(effects) do
        power = power + e.strength
    end
    for _, m in ipairs(modifiers) do
        if m.v >= power / 5 then
            table.insert(effects, { kind = "modifier", id = m.q, name = C.quality[m.q].name,
                effect = C.quality[m.q].effect, strength = m.v })
        end
    end
    table.sort(effects, function(x, y)
        if x.strength ~= y.strength then
            return x.strength > y.strength
        end
        return x.id < y.id
    end)
    for _, e in ipairs(effects) do
        e.tier = tier_of(e.strength)
    end
    local cap = by_skill(CAP_BY_SKILL, skill)
    local over = math.max(0, #effects - cap)
    local sludge = #effects == 0 and 1 or math.min(0.95, 0.2 * over)
    local mishap = math.min(0.75, 0.1 * instability)
    local yield = math.floor(math.max(1, math.floor(total / 5)) * (1 + 0.1 * math.floor(skill / 75)))
    local risk = math.min(1, (sludge + mishap) / 0.75)
    return {
        base = C.base[pot.base], effects = effects, cap = cap, over = over, units = total,
        sludge = sludge, mishap = mishap, reactions = reactions, instability = instability,
        volatile = (sludge > 0 and sludge < 1) or mishap > 0, misfire = 0.05 + 0.10 * risk,
        yield = yield, near = near, conc = conc,
    }
end

-- Hints for a sludge or a near miss, sharper with skill.
local function hints(r, skill)
    local lines, said = {}, {}
    for _, n in ipairs(r.near) do
        if #lines >= 2 then
            break
        end
        if not said[n.s.id] then
            said[n.s.id] = true
            if n.members and skill >= 150 and n.worst then
                table.insert(lines, string.format("%s %s.", n.over and "Too much" or "Not enough",
                    C.quality[n.worst].name:lower()))
            elseif n.members then
                local a, b = n.s.members[1], n.s.members[2]
                table.insert(lines, string.format("%s and %s almost bind.", C.quality[a].name, C.quality[b].name))
            else
                local m = n.s.members[randint(1, #n.s.members, "hint", n.s.id, skill)]
                table.insert(lines, "It smells faintly of " .. SENSE[C.quality[m].family] .. ".")
            end
        end
    end
    return lines
end

local function pct(x)
    return string.format("%d%%", math.floor(x * 100 + 0.5))
end

-- The dry run's report, line by line. GM accounts see the numbers too, for tuning.
local function report(r, skill, numbers)
    local lines = {}
    if r.sludge >= 1 then
        table.insert(lines, "Nothing is left after cancelling: this pot makes sludge.")
    end
    for _, e in ipairs(r.effects) do
        local label = e.kind == "synergy" and ("Synergy: " .. e.name) or
            (e.kind == "modifier" and ("Modifier: " .. e.name) or e.name)
        local text = string.format("T%d %s", e.tier, label)
        if numbers then
            text = text .. string.format(" (%.2f%s)", e.strength,
                e.closeness and string.format(", closeness %s", pct(e.closeness)) or "")
        end
        table.insert(lines, text)
    end
    table.insert(lines, string.format("%s, %d effects of your cap %d; %d units make %d.",
        r.base.name, #r.effects, r.cap, r.units, r.yield))
    if r.sludge > 0 and r.sludge < 1 then
        table.insert(lines, "Sludge chance " .. pct(r.sludge) .. " (over your cap by " .. r.over .. ").")
    end
    for _, pair in ipairs(r.reactions) do
        table.insert(lines, string.format("%s reacts with %s%s: %s.", C.quality[pair.a].name,
            C.quality[pair.b].name, pair.themed and "" or " (a hidden pair)", pair.mishap))
    end
    if r.mishap > 0 then
        table.insert(lines, "Mishap chance " .. pct(r.mishap) .. ".")
    end
    if r.volatile and r.sludge < 1 then
        table.insert(lines, "If it holds, it comes out volatile: x1.25 strength, misfires "
            .. pct(r.misfire) .. " of uses.")
    end
    for _, h in ipairs(hints(r, skill)) do
        table.insert(lines, h)
    end
    if numbers then
        local parts = {}
        for q, v in pairs(r.conc) do
            if math.abs(v) >= 0.05 then
                table.insert(parts, string.format("%s %.2f", q, v))
            end
        end
        table.sort(parts)
        table.insert(lines, "Concentrations: " .. table.concat(parts, ", "))
    end
    return lines
end

-- Notebook and primer ----------------------------------------------------------------------

local function send_book(player)
    local guid = player:GetGUIDLow()
    local known = {}
    local order = {}
    local query = CharDBQuery(string.format(
        "SELECT `entry`, `quality`, `sign`, `strength` FROM `rw_alchemy_known` WHERE `guid` = %d"
        .. " ORDER BY `entry`, `quality`", guid))
    if query then
        repeat
            local entry = query:GetUInt32(0)
            if not known[entry] then
                known[entry] = {}
                table.insert(order, entry)
            end
            local field = query:GetString(1) .. ":" .. (query:GetInt32(2) < 0 and "-" or "+")
            if not query:IsNull(3) then
                field = field .. ":" .. query:GetInt32(3)
            end
            table.insert(known[entry], field)
        until not query:NextRow()
    end
    for _, entry in ipairs(order) do
        panel(player, "KNOWN\t" .. entry .. "\t" .. table.concat(known[entry], ","):sub(1, 220))
    end
    local notes = CharDBQuery(string.format("SELECT `entry`, `note` FROM `rw_alchemy_note` WHERE `guid` = %d", guid))
    if notes then
        repeat
            panel(player, "NOTE\t" .. notes:GetUInt32(0) .. "\t" .. plain(notes:GetString(1), 200))
        until not notes:NextRow()
    end
    panel(player, "BOOK_END\t" .. #order)
end

local function save_note(player, entry, text)
    entry = tonumber(entry)
    if not entry or entry < 1 then
        return
    end
    text = plain(text or "", 200):gsub("\\", "/"):gsub("'", "''")
    if text == "" then
        CharDBExecute(string.format("DELETE FROM `rw_alchemy_note` WHERE `guid` = %d AND `entry` = %d",
            player:GetGUIDLow(), entry))
    else
        CharDBExecute(string.format("REPLACE INTO `rw_alchemy_note` (`guid`, `entry`, `note`) VALUES (%d, %d, '%s')",
            player:GetGUIDLow(), entry, text))
    end
end

-- Page 1: how alchemy works; pages 2..: one family each (the modifiers last).
local function primer(page)
    if not catalog() then
        return nil
    end
    local lines = {}
    if page == 1 then
        table.insert(lines, "Every reagent hides qualities, each from -10 to +10. In the pot they add up and are"
            .. " divided by the units: every quality left becomes an effect, and the more you add, the"
            .. " weaker each one gets.")
        table.insert(lines, "Some qualities cancel each other. Cancelling a lot of both at once is unstable."
            .. " Known reactive pairs:")
        local pairs_text = {}
        for _, pair in ipairs(C.pair_list) do
            if pair.themed then
                table.insert(pairs_text, C.quality[pair.a].name .. "/" .. C.quality[pair.b].name)
            end
        end
        table.insert(lines, table.concat(pairs_text, ", ") .. ". There are others.")
        table.insert(lines, "Distil a reagent with its family's metal to learn what it holds. The right"
            .. " amount of metal is a secret; get it right and the extract runs clear.")
        table.insert(lines, "Bases decide the form:")
        for _, base in ipairs(C.data.bases) do
            table.insert(lines, base.name .. " (" .. item_name(base.item) .. "): " .. base.use .. ".")
        end
        return "How alchemy works", lines
    end
    local family = C.data.families[page - 1]
    if not family then
        return nil
    end
    table.insert(lines, "Distilling metal: " .. item_name(family.metal) .. ".")
    for _, q in ipairs(family.qualities) do
        local info = C.quality[q]
        if info then
            local text = info.name .. ": " .. info.effect .. "."
            if info.ward then
                text = text .. " With Ward: " .. info.ward .. "."
            end
            table.insert(lines, text)
        end
    end
    if not family.modifiers then
        -- 2-3 authored Northshire/Elwynn reagents whose main theme is in this family.
        local examples = {}
        local entries = {}
        for entry, themes in pairs(C.data.reagents) do
            if themes.primer and C.quality[themes[1]] and C.quality[themes[1]].family == family.id then
                table.insert(entries, entry)
            end
        end
        table.sort(entries, function(a, b)
            return hash("primer", a) < hash("primer", b)
        end)
        for i = 1, math.min(3, #entries) do
            local themes = C.data.reagents[entries[i]]
            local names = {}
            for _, q in ipairs(themes) do
                if C.quality[q] then
                    table.insert(names, C.quality[q].name)
                end
            end
            table.insert(examples, item_name(entries[i]) .. " (" .. table.concat(names, ", ") .. ")")
        end
        if #examples > 0 then
            table.insert(lines, "Found in: " .. table.concat(examples, "; ") .. ".")
        end
    else
        table.insert(lines, "Modifiers act on the whole brew once they reach a fifth of its strength.")
    end
    return family.name, lines
end

local function send_primer(player, page)
    local title, lines = primer(page)
    if not title then
        return
    end
    panel(player, "PAGE\t" .. page .. "\t" .. plain(title, 60) .. "\t" .. #lines)
    for i, line in ipairs(lines) do
        panel(player, "PLINE\t" .. page .. "\t" .. i .. "\t" .. plain(line, 230))
    end
end

-- The window link --------------------------------------------------------------------------

local function split(text)
    local fields = {}
    for field in (text .. "\t"):gmatch("([^\t]*)\t") do
        fields[#fields + 1] = field
    end
    return fields
end

local function send_lines(player, ok, text)
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        if line ~= "" then
            result(player, ok, line)
        end
    end
end

-- Phase 2: items ------------------------------------------------------------------------------
-- Brews, extracts and sludge are real item types, made on first need through RustWrath's
-- rw_native item_template insert (H01-03) and remembered in `rw_alchemy_item` by identity, so the
-- same pot always makes the same item and identical brews stack. Item creation and every other
-- step that changes the world runs from a CreateLuaEvent (the rw_native world-update slot).

WorldDBQuery("CREATE TABLE IF NOT EXISTS `rw_alchemy_item` ("
    .. "`hash` CHAR(16) NOT NULL PRIMARY KEY, `entry` INT UNSIGNED NOT NULL UNIQUE,"
    .. " `kind` VARCHAR(8) NOT NULL, `base` VARCHAR(8) NOT NULL, `data` VARCHAR(500) NOT NULL,"
    .. " `name` VARCHAR(100) NOT NULL"
    .. ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='RustWrath alchemy: brew, extract and sludge item types'")

local ITEM_EVENT_ON_USE = 2
-- RustWrath's spare item band (rw_native CONTRACT.md): brews 811000-811899, extracts
-- 811900-811989, sludge 811990-811999.
local ITEM_RANGE = { brew = { 811000, 811899 }, extract = { 811900, 811989 }, sludge = { 811990, 811999 } }
-- The stock item each kind is cloned from: class, icon and model.
local ITEM_TEMPLATE = {
    potion = 118, elixir = 2454, salve = 1251, flask = 8956, oil = 3829, trap = 4395, smoke = 4390,
    extract = 3371,
}
local BASE_COOLDOWN = { potion = 60000, flask = 10000, salve = 30000, trap = 20000, smoke = 30000,
    elixir = 1000, oil = 1000 }
local TIER_STRENGTH = { 9, 7, 5, 3, 1.5 }

local ITEMS = {} -- entry -> { kind, base, effects, volatile, misfire, name }
local THROWN = {} -- entry -> true: a flask or smoke item whose use spell is the aimed throw
local PENDING = {} -- player guid low -> { brew, base }: a throw waiting for its cast's point

-- Two independent 32-bit FNV-style hashes (Lua 5.2: bit32, and products kept below 2^53).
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

local function synergy_members(id)
    for _, s in ipairs(C.synergy or {}) do
        if s.id == id then
            return s.members
        end
    end
    return nil
end

local on_item_use -- defined with the use rules below; item creation registers it

-- `data` is "effects|volatile|misfire": effects as kind:id:tier, comma-separated.
local function encode(item)
    local parts = {}
    for _, e in ipairs(item.effects) do
        table.insert(parts, e.kind .. ":" .. e.id .. ":" .. e.tier)
    end
    return table.concat(parts, ",") .. "|" .. (item.volatile and 1 or 0) .. "|" .. string.format("%.2f", item.misfire or 0)
end

local function decode(kind, base, data, name)
    local effects_text, volatile, misfire = data:match("^([^|]*)|(%d)|([%d%.]+)$")
    local item = { kind = kind, base = base, effects = {}, volatile = volatile == "1",
        misfire = tonumber(misfire) or 0, name = name }
    for k, id, tier in (effects_text or ""):gmatch("(%a+):([%w_]+):(%d)") do
        local t = tonumber(tier)
        local e = { kind = k, id = id, tier = t, strength = TIER_STRENGTH[t] or 1 }
        if k == "synergy" and C then
            e.members = synergy_members(id)
        end
        table.insert(item.effects, e)
    end
    return item
end

local function load_items()
    local q = WorldDBQuery("SELECT `entry`, `kind`, `base`, `data`, `name` FROM `rw_alchemy_item`")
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
    local range = ITEM_RANGE[kind]
    local q = WorldDBQuery(string.format("SELECT MAX(`entry`) FROM `item_template` WHERE `entry` BETWEEN %d AND %d",
        range[1], range[2]))
    local last = q and q:GetUInt32(0) or 0
    local entry = math.max(range[1], last + 1)
    return entry <= range[2] and entry or nil
end

-- Two-word names for brews with three or more effects, from the identity hash.
local RARE_A = { "Grim", "Ash", "Moon", "Thorn", "Ember", "Mire", "Pale", "Storm", "Hollow", "Bright", "Dusk", "Iron",
    "Wyrm", "Frost", "Gloam", "Rune" }
local RARE_B = { "hollow", "brew", "draught", "veil", "fall", "mark", "tide", "root", "gleam", "shade", "wake", "spire",
    "heart", "bloom", "fen", "crest" }

local function brew_name(base_name, effects, hash)
    local named = {}
    for _, e in ipairs(effects) do
        if e.kind ~= "modifier" then
            table.insert(named, e)
        end
    end
    if #named == 0 then
        return base_name .. " of Nothing Much"
    elseif #named == 1 then
        return base_name .. " of " .. named[1].name
    elseif #named == 2 then
        return named[1].name .. " " .. base_name .. " of " .. named[2].name
    end
    local a = tonumber(hash:sub(1, 4), 16) % #RARE_A + 1
    local b = tonumber(hash:sub(5, 8), 16) % #RARE_B + 1
    return RARE_A[a] .. RARE_B[b] .. " Tincture (" .. base_name .. ")"
end

local function brew_description(effects, volatile)
    local parts = {}
    for _, e in ipairs(effects) do
        table.insert(parts, e.name .. " T" .. e.tier)
    end
    local text = table.concat(parts, ", ")
    if volatile then
        text = text .. ". Volatile"
    end
    return text
end

-- Creates and loads the item type (world-update slot only). Returns its entry or nil, reason.
local function make_item(kind, base, hash, name, description, quality, spell, cooldown, item)
    local entry = next_entry(kind)
    if not entry then
        return nil, "No free item ids left for " .. kind .. "."
    end
    local template = ITEM_TEMPLATE[kind == "extract" and "extract" or base]
    local changes = {
        entry = tostring(entry), name = sql_text(name), description = sql_text(description),
        -- 40: the server's stack sizes were doubled (2026-12-03), brews with them.
        Quality = tostring(quality), Flags = "0", stackable = "40", maxcount = "0", bonding = "0",
        BuyPrice = "0", SellPrice = "25", RequiredLevel = "0",
        -- The templates' own requirements (Engineering for grenades and mines, First Aid for
        -- bandages) must not carry over: anyone may use a brew.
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
        table.concat(list, ", "), template))
    local ok, info = rw_native_apply("item_template", entry)
    if not ok then
        WorldDBQuery("DELETE FROM `item_template` WHERE `entry` = " .. entry)
        return nil, "The item could not be made live: " .. tostring(info)
    end
    WorldDBQuery(string.format("INSERT INTO `rw_alchemy_item` (`hash`, `entry`, `kind`, `base`, `data`, `name`)"
        .. " VALUES ('%s', %d, '%s', '%s', %s, %s)", hash, entry, kind, base, sql_text(encode(item)), sql_text(name)))
    item.name = name
    ITEMS[entry] = item
    local E = RUSTWRATH_ALCHEMY_EFFECTS
    if E and spell == E.throw_spell(base) then
        THROWN[entry] = true
    end
    if spell > 0 then
        RegisterItemEvent(entry, ITEM_EVENT_ON_USE, on_item_use)
    end
    return entry
end

local function find_item(hash)
    local q = WorldDBQuery("SELECT `entry` FROM `rw_alchemy_item` WHERE `hash` = '" .. hash .. "'")
    return q and q:GetUInt32(0) or nil
end

-- The brew item for a compiled pot: same identity, same item.
local function brew_item(r, volatile)
    local effects = {}
    for _, e in ipairs(r.effects) do
        table.insert(effects, { kind = e.kind, id = e.id, name = e.name, tier = e.tier,
            strength = TIER_STRENGTH[e.tier] or 1,
            members = e.kind == "synergy" and synergy_members(e.id) or nil })
    end
    local item = { kind = "brew", base = r.base.id, effects = effects, volatile = volatile,
        misfire = volatile and r.misfire or 0 }
    local hash = fnv16("brew|" .. r.base.id .. "|" .. encode(item):gsub("|[%d%.]+$", ""))
    local entry = find_item(hash)
    if entry then
        return entry
    end
    local strongest = 5
    local synergy = false
    for _, e in ipairs(effects) do
        strongest = math.min(strongest, e.tier)
        synergy = synergy or e.kind == "synergy"
    end
    local quality = synergy and 4 or (#effects >= 3 and 3 or 2)
    local cooldown = math.floor((BASE_COOLDOWN[r.base.id] or 30000) * (1 + 0.1 * (5 - strongest)))
    -- Flask and smoke are aimed (the throw spell's ground cursor); the rest use the self dummy.
    local E = RUSTWRATH_ALCHEMY_EFFECTS
    local spell = E and E.throw_spell(r.base.id) or 18282
    return make_item("brew", r.base.id, hash, brew_name(r.base.name, effects, hash),
        brew_description(effects, volatile), quality, spell, cooldown, item)
end

local function sludge_item(base)
    local hash = fnv16("sludge|" .. base.id)
    local entry = find_item(hash)
    if entry then
        return entry
    end
    local item = { kind = "sludge", base = base.id, effects = {}, volatile = false, misfire = 0 }
    local E = RUSTWRATH_ALCHEMY_EFFECTS
    return make_item("sludge", base.id, hash, "Sludge (" .. base.name .. ")",
        "Something went wrong in the pot. It still does a little something.", 0,
        E and E.throw_spell(base.id) or 18282, 10000, item)
end

local function extract_item(quality_id, strength)
    local hash = fnv16("extract|" .. quality_id .. "|" .. strength)
    local entry = find_item(hash)
    if entry then
        return entry
    end
    local qname = C.quality[quality_id].name
    local item = { kind = "extract", base = "extract", effects = { { kind = "quality", id = quality_id,
        tier = 1, name = qname } }, volatile = false, misfire = 0, strength = strength }
    return make_item("extract", "extract", hash, string.format("Extract of %s (%+d)", qname, strength),
        string.format("A distilled %s. Strength %+d in a pot.", qname, strength), 1, 0, 0, item)
end

-- An extract in a pot: one quality at its distilled strength.
local function extract_profile(entry)
    local item = ITEMS[entry]
    if not item or item.kind ~= "extract" then
        return nil
    end
    local q = item.effects[1].id
    local strength = tonumber((item.name or ""):match("%(([%+%-]%d+)%)")) or 1
    return { entry = entry, name = item.name, quality = 1, list = { q }, strength = { [q] = strength }, primer = false }
end

extract_hook = extract_profile

give_extract = function(player, quality, strength, count)
    if type(rw_native_apply) ~= "function" then
        return nil
    end
    local entry = extract_item(quality, strength)
    if entry and player:AddItem(entry, count) then
        return entry
    end
    return nil
end

-- Gives the extracts phase 1 owed (rw_alchemy_owed), now that they can be items.
local function pay_owed(player)
    local q = CharDBQuery("SELECT `quality`, `strength`, `count` FROM `rw_alchemy_owed` WHERE `guid` = "
        .. player:GetGUIDLow())
    if not q then
        return
    end
    local paid = 0
    repeat
        local quality, strength, count = q:GetString(0), q:GetInt32(1), q:GetUInt32(2)
        if C.quality[quality] then
            local entry = extract_item(quality, strength)
            if entry and player:AddItem(entry, count) then
                paid = paid + count
            end
        end
    until not q:NextRow()
    CharDBExecute("DELETE FROM `rw_alchemy_owed` WHERE `guid` = " .. player:GetGUIDLow())
    if paid > 0 then
        say(player, "The extracts you distilled earlier are ready: " .. paid .. " put in your bags.")
    end
end

-- Using -------------------------------------------------------------------------------------------

local EFFECTS -- RUSTWRATH_ALCHEMY_EFFECTS, read at first use (load order)
local function effects_api()
    EFFECTS = EFFECTS or RUSTWRATH_ALCHEMY_EFFECTS
    return EFFECTS
end

local function random_quality()
    return C.ordinary[math.random(1, #C.ordinary)]
end

-- Says which of a use's effects are not live yet, so they did nothing.
local function report_not_live(player, notes)
    if not notes or #notes == 0 then
        return
    end
    local names = {}
    for _, n in ipairs(notes) do
        table.insert(names, C.quality[n] and C.quality[n].name or n)
    end
    say(player, "Not live yet, so they did nothing: " .. table.concat(names, ", ") .. ".")
end

on_item_use = function(_, player, item_obj, target)
    local entry = item_obj:GetEntry()
    local item = ITEMS[entry]
    local E = effects_api()
    if not item or not E then
        return
    end
    PENDING[player:GetGUIDLow()] = nil
    local who = player
    if item.base == "salve" then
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
    -- A copy: a misfire's extra effect belongs to this use, not to the cached item type.
    local effects = {}
    for _, e in ipairs(item.effects) do
        table.insert(effects, e)
    end
    local function harmful(id)
        return C.quality[id] and C.quality[id].harmful or false
    end
    local brew = { base = item.base, effects = effects, is_harmful = harmful }
    local px, py, pz = player:GetX(), player:GetY(), player:GetZ()
    local notes
    if item.kind == "sludge" then
        brew.effects = { { kind = "quality", id = random_quality(), strength = 1.5 } }
    elseif item.volatile and math.random() < item.misfire then
        -- Design, "Mishaps": an extra effect, or it goes off at your feet as a splash or a cloud.
        local roll = math.random(1, 3)
        if roll == 1 then
            local extra = random_quality()
            table.insert(brew.effects, { kind = "quality", id = extra, strength = 3 })
            say(player, "The brew misfires: something extra comes with it (" .. C.quality[extra].name .. ").")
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
            -- Aimed: the throw spell's cast carries the point the player picked with the ground
            -- cursor; on_throw_cast sets the brew off there. The cast consumes the item, so a
            -- trap over the limit is refused here, before it.
            local full = item.base == "trap" and E.trap_full(player)
            if full then
                say(player, full)
                return false
            end
            PENDING[player:GetGUIDLow()] = { brew = brew, base = item.base, entry = entry }
            return
        elseif item.base == "flask" or item.base == "smoke" then
            -- An item made before aiming: thrown at the selected unit in range, else 8 yd ahead.
            local reach = item.base == "flask" and 25 or 20
            local x, y, z
            local sel = player:GetSelection()
            if sel and player:GetDistance(sel) <= reach then
                x, y, z = sel:GetX(), sel:GetY(), sel:GetZ()
            else
                local o = player:GetO()
                x, y, z = px + 8 * math.cos(o), py + 8 * math.sin(o), pz
            end
            notes = item.base == "flask" and E.flask(player, brew, x, y, z) or E.smoke(player, brew, x, y, z)
        elseif item.base == "trap" then
            local why
            notes, why = E.trap(player, brew)
            if not notes then
                say(player, why)
                return false -- not set: the item is kept
            end
            say(player, "Trap set. It arms in 2 seconds.")
        elseif item.base == "oil" then
            notes = E.oil(player, brew)
            say(player, "Your weapon is coated.")
        else
            notes = E.apply(who, brew)
        end
    end
    report_not_live(player, notes)
end

-- PLAYER_EVENT_ON_SPELL_CAST for the throw spells: read the cast's point and set the parked
-- brew off there once the flask has flown (the spell's speed). Without a point (a client that
-- sent none) it lands 8 yd ahead. The player object is only valid in this hook, so the landing
-- looks the player up again by GUID.
local function on_throw_cast(_, player, spell)
    local E = effects_api()
    local base = E and E.throw_base(spell:GetEntry())
    if not base then
        return
    end
    local parked = PENDING[player:GetGUIDLow()]
    PENDING[player:GetGUIDLow()] = nil
    if not parked or parked.base ~= base then
        return -- a misfire already went off at the player's feet
    end
    local px, py, pz = player:GetX(), player:GetY(), player:GetZ()
    local x, y, z = spell:GetTargetDest()
    if not x then
        local o = player:GetO()
        x, y, z = px + 8 * math.cos(o), py + 8 * math.sin(o), pz
    end
    local flight = math.sqrt((x - px) ^ 2 + (y - py) ^ 2 + (z - pz) ^ 2) / E.THROW_SPEED
    local guid = player:GetGUID()
    CreateLuaEvent(function()
        local user = GetPlayerByGUID(guid)
        if not user then
            return
        end
        local notes
        if base == "trap" then
            local why
            notes, why = E.trap(user, parked.brew, x, y, z)
            if not notes then
                -- The cast already used the item up: give it back.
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
    end, math.max(1, math.floor(flight * 1000)), 1)
end

-- Brewing ---------------------------------------------------------------------------------------

local function family_of(q)
    return C.quality[q] and C.quality[q].family
end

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
    local E = effects_api()
    if not E or type(rw_native_apply) ~= "function" then
        return false, "Brewing is not available on this server right now (the live item loader is missing)."
    end
    local r, why = compile(pot, skill)
    if not r then
        return false, why
    end
    for _, slot in ipairs(pot.slots) do
        if player:GetItemCount(slot.entry) < slot.units then
            return false, "You don't have " .. slot.units .. " " .. item_name(slot.entry) .. "."
        end
    end
    local base_count = player:GetItemCount(r.base.item)
    if base_count < 1 then
        return false, "You need a " .. item_name(r.base.item) .. " as the base."
    end
    local made = math.min(r.yield, base_count)
    for _, slot in ipairs(pot.slots) do
        player:RemoveItem(slot.entry, slot.units)
    end
    player:RemoveItem(r.base.item, made)
    local lines = {}
    if r.mishap > 0 and math.random() < r.mishap then
        local pair = r.reactions[1]
        local kind = pair and E.mishap_for(family_of(pair.a) or "", family_of(pair.b) or "",
            ({ "steam", "flux", "flicker", "lurch", "sheep", "grounded" })[randint(1, 6, "mishap", pair.a, pair.b)])
            or "steam"
        table.insert(lines, "The pot goes off! " .. E.MISHAPS[kind](player, player:GetLevel()))
        if pair then
            table.insert(lines, C.quality[pair.a].name .. " and " .. C.quality[pair.b].name .. " reacted.")
        end
        return true, table.concat(lines, "\n")
    end
    if r.sludge >= 1 or math.random() < r.sludge then
        local entry, err = sludge_item(r.base)
        if not entry then
            return false, err
        end
        player:AddItem(entry, made)
        table.insert(lines, "The pot turns to sludge: " .. made .. " " .. item_name(entry) .. ".")
        for _, h in ipairs(hints(r, skill)) do
            table.insert(lines, h)
        end
        return true, table.concat(lines, "\n")
    end
    local volatile = r.volatile
    local entry, err = brew_item(r, volatile)
    if not entry then
        return false, err
    end
    player:AddItem(entry, made)
    local effects = {}
    for _, e in ipairs(r.effects) do
        table.insert(effects, e.name .. " (tier " .. e.tier .. ")")
        if e.kind == "synergy" and first(player, "synergy", e.id) then
            table.insert(lines, "A synergy, found for the first time: " .. e.name .. ".")
            if skill_point(player) then
                table.insert(lines, "Your Alchemy skill rises.")
            end
        end
    end
    table.insert(lines, 1, string.format("You brew %d %s: %s%s.", made, item_name(entry),
        table.concat(effects, ", "), volatile and ". It's volatile" or ""))
    if first(player, "brew", tostring(entry)) and skill_point(player) then
        table.insert(lines, "A new brew: your Alchemy skill rises.")
    end
    return true, table.concat(lines, "\n")
end

-- The world-update slot for anything that changes items, auras or the world (rw_native contract).
local function later(player, fn)
    local guid = player:GetGUID()
    CreateLuaEvent(function()
        local p = GetPlayerByGUID(guid)
        if p then
            fn(p)
        end
    end, 1, 1)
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
    local verb = f[1]
    if verb == "HELLO" or verb == "OPEN" then
        if verb == "HELLO" and effects_api() then
            -- A RustWrath client: name and draw the effect auras in its aura bar.
            effects_api().send_displays(sender)
        end
        send_state(sender)
    elseif verb == "DISTIL" then
        local entry, units, metal, bars = tonumber(f[2]), tonumber(f[3]), tonumber(f[4]), tonumber(f[5])
        if entry and units and metal and bars then
            -- Extract items may be created: the world-update slot, not this chat hook.
            later(sender, function(p)
                local ok, text = distil(p, entry, math.floor(units), metal, math.floor(bars))
                send_lines(p, ok, text)
                if ok then
                    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
                        if line ~= "" then
                            say(p, line)
                        end
                    end
                end
                send_state(p)
            end)
        end
    elseif verb == "BREW" then
        local pot = { base = f[2], slots = {} }
        local i = 3
        while f[i] and f[i + 1] and f[i] ~= "" do
            table.insert(pot.slots, { entry = tonumber(f[i]) or 0, units = math.floor(tonumber(f[i + 1]) or 0) })
            i = i + 2
        end
        later(sender, function(p)
            local ok, text = brew(p, pot)
            send_lines(p, ok, text)
            for line in (text .. "\n"):gmatch("([^\n]*)\n") do
                if line ~= "" then
                    say(p, line)
                end
            end
            send_state(p)
        end)
    elseif verb == "TEST" then
        if sender:GetGMRank() <= 0 then
            result(sender, false, "Brewing opens in phase 2. The dry run is for GM accounts, for tuning.")
        else
            local pot = { base = f[2], slots = {} }
            local i = 3
            while f[i] and f[i + 1] and f[i] ~= "" do
                table.insert(pot.slots, { entry = tonumber(f[i]) or 0, units = math.floor(tonumber(f[i + 1]) or 0) })
                i = i + 2
            end
            local skill = skill_of(sender)
            local r, why = compile(pot, skill)
            if not r then
                result(sender, false, why)
            else
                for _, line in ipairs(report(r, skill, true)) do
                    result(sender, true, line)
                end
            end
        end
    elseif verb == "BOOK" then
        send_book(sender)
    elseif verb == "NOTE" then
        save_note(sender, f[2], f[3])
    elseif verb == "PRIMER" then
        send_primer(sender, tonumber(f[2]) or 1)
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
    local pguid = player:GetGUID()
    CreateLuaEvent(function()
        local p = GetPlayerByGUID(pguid)
        if p and not WINDOW[guid] then
            say(p, "Experimental alchemy needs the RustWrath client's alchemy window.")
        end
    end, 2000, 1)
    return false
end

local function on_login(_, player)
    WINDOW[player:GetGUIDLow()] = nil
    PENDING[player:GetGUIDLow()] = nil
    if catalog() and type(rw_native_apply) == "function" then
        later(player, pay_owed)
    end
    -- The shapes' auras and the throws' targeting, before the first use (not only when the
    -- alchemy window opens): a throw needs its row for the client to raise the ground cursor.
    local E = effects_api()
    if E then
        E.send_displays(player)
    end
end

RegisterServerEvent(ADDON_EVENT_ON_MESSAGE, on_addon)
RegisterPlayerEvent(PLAYER_EVENT_ON_COMMAND, on_command)
RegisterPlayerEvent(PLAYER_EVENT_ON_LOGIN, on_login)
RegisterPlayerEvent(PLAYER_EVENT_ON_SPELL_CAST, on_throw_cast)

-- Loads item_template entries again live, in contiguous runs (one table re-read per run).
-- Returns how many were loaded.
local function reload_items(entries)
    local done, i = 0, 1
    while i <= #entries do
        local first, last = entries[i], entries[i]
        while entries[i + 1] == last + 1 do
            i = i + 1
            last = entries[i]
        end
        if rw_native_apply_range("item_template", first, last) then
            done = done + (last - first + 1)
        end
        i = i + 1
    end
    return done
end

-- Flask and smoke items made before aiming (2026-12-03) still use the self dummy: point them at
-- their throw spell in the DB, load them again live, and mark every aimed item type.
local function aim_items(E)
    local stale, ids = {}, {}
    for _, base in ipairs(E.THROW_BASES) do
        local spell = E.throw_spell(base)
        if spell then
            ids[base] = spell
            local q = WorldDBQuery(string.format("SELECT t.`entry` FROM `item_template` t JOIN `rw_alchemy_item` a"
                .. " ON a.`entry` = t.`entry` WHERE a.`base` = '%s' AND a.`kind` <> 'extract'"
                .. " AND t.`spellid_1` <> %d ORDER BY t.`entry`", base, spell))
            if q then
                local entries = {}
                repeat
                    table.insert(entries, q:GetUInt32(0))
                until not q:NextRow()
                WorldDBQuery(string.format("UPDATE `item_template` SET `spellid_1` = %d WHERE `entry` IN (%s)",
                    spell, table.concat(entries, ",")))
                for _, entry in ipairs(entries) do
                    table.insert(stale, entry)
                end
            end
        end
    end
    if #stale > 0 and type(rw_native_apply_range) == "function" then
        table.sort(stale)
        log("aimed " .. reload_items(stale) .. " of " .. #stale .. " flask, smoke and trap items")
    end
    for _, base in ipairs(E.THROW_BASES) do
        if ids[base] then
            local q = WorldDBQuery(string.format("SELECT t.`entry` FROM `item_template` t JOIN `rw_alchemy_item` a"
                .. " ON a.`entry` = t.`entry` WHERE a.`base` = '%s' AND t.`spellid_1` = %d", base, ids[base]))
            if q then
                repeat
                    THROWN[q:GetUInt32(0)] = true
                until not q:NextRow()
            end
        end
    end
end

-- Phase 2 setup, once every script has loaded (the effects file loads after this one): the
-- known item types, their use handlers, and the effect shapes (world-update slot).
CreateLuaEvent(function()
    if not catalog() then
        return
    end
    load_items()
    -- Items made before the requirement fix (2026-12-03) still need Engineering or First Aid:
    -- clear it in the DB and load each again live.
    local stale = WorldDBQuery("SELECT `entry` FROM `item_template` WHERE `entry` BETWEEN 811000 AND 811999"
        .. " AND (`RequiredSkill` <> 0 OR `requiredspell` <> 0 OR `RequiredReputationFaction` <> 0) ORDER BY `entry`")
    if stale and type(rw_native_apply_range) == "function" then
        local entries = {}
        repeat
            table.insert(entries, stale:GetUInt32(0))
        until not stale:NextRow()
        WorldDBQuery("UPDATE `item_template` SET `RequiredSkill` = 0, `RequiredSkillRank` = 0, `requiredspell` = 0,"
            .. " `RequiredReputationFaction` = 0, `RequiredReputationRank` = 0"
            .. " WHERE `entry` IN (" .. table.concat(entries, ",") .. ")")
        log("cleared inherited requirements on " .. reload_items(entries) .. " of " .. #entries
            .. " alchemy items")
    end
    local count = 0
    for entry, item in pairs(ITEMS) do
        if item.kind ~= "extract" then
            RegisterItemEvent(entry, ITEM_EVENT_ON_USE, on_item_use)
            count = count + 1
        end
    end
    local E = effects_api()
    if E then
        E.ensure_shapes()
        aim_items(E)
        local players = GetPlayersInWorld() or {}
        for _, player in ipairs(players) do
            E.send_throws(player)
        end
        log("throw targeting sent to " .. #players .. " players in world")
    else
        log("phase 2 effects file (rustwrath_alchemy_effects.lua) is not loaded")
    end
    log("phase 2 ready: " .. count .. " usable alchemy item types")
end, 1000, 1)

-- Exposed for the tuning console and later phases.
RustWrathAlchemy = { compile = compile, profile = profile, catalog = catalog, report = report, brew = brew,
    items = ITEMS }

log("loaded; seed " .. SEED:sub(1, 4) .. "...")
