--[[
RustWrath: T6 and T7 random enchants, batch 2 (weapon procs). ALE (Eluna) Lua, live: no core
rebuild, no restart.

Design: `docs/architecture/rustwrath-enchant-catalog.md` (families #1, #2, #3, #9, #10, #14, values
as approved) and `docs/architecture/souls-strike-delivery-and-damage-hub.md` part 3. The hits come
from the combat hub (`rustwrath_combat_hub.lua`): a hit counts when the hub says it landed with
positive damage, is a melee weapon hit (a white swing, a Souls swing or a physical weapon spell)
and came from the hand whose weapon carries the enchant.

| Family | T6 / T7 |
|---|---|
| #1 Seam Breaker | 8% on hit, 8 s cooldown: 450 / 800 shadow damage |
| #2 Cinder Debt | 10% on hit, 10 s cooldown: 700 / 1200 fire damage, costs 3% of current health (never below 1) |
| #3 First Light | the first hit on a target at 95% health or more: 550 / 1000 holy damage; 20 s cooldown |
| #9 Red Ledger | every 5th hit, each within 8 s of the one before: 900 / 1600 shadow damage, costs 4% of current health; the count restarts |
| #10 Spirit Thread | each hit adds a stack for 6 s (refreshed on hit, at most 5); each stack adds 2% / 3% to weapon hits; the bonus uses the stacks from before the hit |
| #14 Predator's Shift | 8 hits within 12 s start an 8 s hunt: each hit heals 4% / 7% of its damage, at most 250 / 400 per hit; 60 s cooldown from the start |

Rules from the catalog: timers, stacks and cooldowns belong to the wearer and the family and reset
on death, logout and a weapon change; two copies of a family count once, at the highest tier
equipped; the enchants' own damage and heals are spells of the magic class, so they are never
weapon hits and never trigger these enchants. Players' pets do not trigger them.

Not attributed: a white swing while dual wielding (ALE does not say which hand swung), so those
swings trigger nothing. Souls (ER) swings, single-weapon white swings and weapon spells do.

Enchants 100620-100631 (T6 the even id, T7 the odd one; required level 60 / 70) have no stat
effect: the core applies nothing and this script does the work. Effect spells 860000-860004 are
cloned from the seeded shells (856500 enemy direct damage, 857000 ally direct heal), named after
their enchant, and ignore the caster's damage and healing bonuses so the numbers stay flat.
]]

local LEVEL = { [6] = 60, [7] = 70 }
local SHADOW, FIRE, HOLY = 32, 4, 2

-- Effect spells: id, name, shell, school.
local NUKE_SHELL, HEAL_SHELL = 856500, 857000
local SPELLS = {
    seam = { id = 860000, name = "Seam Breaker", shell = NUKE_SHELL, school = SHADOW },
    cinder = { id = 860001, name = "Cinder Debt", shell = NUKE_SHELL, school = FIRE },
    light = { id = 860002, name = "First Light", shell = NUKE_SHELL, school = HOLY },
    ledger = { id = 860003, name = "Red Ledger", shell = NUKE_SHELL, school = SHADOW },
    predator = { id = 860004, name = "Predator's Shift", shell = HEAL_SHELL, school = HOLY },
}
local SPELL_FIRST, SPELL_LAST = 860000, 860004

-- Families: enchant ids by tier, values by tier ([6], [7]), the name shown on the item (at most
-- 40 characters: the bottle window cuts there).
local FAMILIES = {
    { key = "seam", ids = { [6] = 100620, [7] = 100621 }, chance = 8, cooldown = 8000,
        damage = { [6] = 450, [7] = 800 },
        names = { [6] = "Seam Breaker: 8% for 450 Shadow", [7] = "Seam Breaker: 8% for 800 Shadow" } },
    { key = "cinder", ids = { [6] = 100622, [7] = 100623 }, chance = 10, cooldown = 10000,
        damage = { [6] = 700, [7] = 1200 }, cost_pct = 3,
        names = { [6] = "Cinder Debt: 10% for 700 Fire, 3% HP", [7] = "Cinder Debt: 10% for 1200 Fire, 3% HP" } },
    { key = "light", ids = { [6] = 100624, [7] = 100625 }, cooldown = 20000, health_pct = 95,
        damage = { [6] = 550, [7] = 1000 },
        names = { [6] = "First Light: 550 Holy on fresh foes", [7] = "First Light: 1000 Holy on fresh foes" } },
    { key = "ledger", ids = { [6] = 100626, [7] = 100627 }, every = 5, window = 8000,
        damage = { [6] = 900, [7] = 1600 }, cost_pct = 4,
        names = { [6] = "Red Ledger: 5th hit 900 Shadow, 4% HP", [7] = "Red Ledger: 5th hit 1600 Shadow, 4% HP" } },
    { key = "thread", ids = { [6] = 100628, [7] = 100629 }, max_stacks = 5, duration = 6000,
        per_stack = { [6] = 0.02, [7] = 0.03 },
        names = { [6] = "Spirit Thread: +2% per hit, 5 stacks", [7] = "Spirit Thread: +3% per hit, 5 stacks" } },
    { key = "predator", ids = { [6] = 100630, [7] = 100631 }, hits = 8, window = 12000, active = 8000,
        cooldown = 60000, heal_pct = { [6] = 0.04, [7] = 0.07 }, cap = { [6] = 250, [7] = 400 },
        names = { [6] = "Predator's Shift: 8 hits, 4% leech", [7] = "Predator's Shift: 8 hits, 7% leech" } },
}
local ENCHANT_FIRST, ENCHANT_LAST = 100620, 100631

-- enchant id -> family key, tier
local BY_ENCHANT = {}
local FAMILY = {}
for _, f in ipairs(FAMILIES) do
    FAMILY[f.key] = f
    for tier, id in pairs(f.ids) do
        BY_ENCHANT[id] = { key = f.key, tier = tier }
    end
end

local SLOT_MAINHAND, SLOT_OFFHAND = 15, 16
local ENCHANT_SLOTS = { 0, 1, 5 } -- the random enchants' slots: PERM, TEMP, BONUS
local REFRESH_MS = 3000

local PLAYER_EVENT_ON_LOGOUT = 4
local PLAYER_EVENT_ON_KILLED_BY_CREATURE = 8
local PLAYER_EVENT_ON_KILL_PLAYER = 6
local PLAYER_EVENT_ON_EQUIP = 29

local function log(text)
    PrintInfo("[rustwrath_enchant_procs] " .. text)
end

-- Per player: the weapons' families ({ main = {key = tier}, off = {...}, best = {...}, any }),
-- and the families' timers and counters.
local GEAR, STATE = {}, {}

local function families_of(item)
    local found = {}
    if not item then
        return found
    end
    for _, slot in ipairs(ENCHANT_SLOTS) do
        local e = BY_ENCHANT[item:GetEnchantmentId(slot) or 0]
        if e and (found[e.key] or 0) < e.tier then
            found[e.key] = e.tier
        end
    end
    return found
end

local function signature(t)
    local parts = {}
    for k, v in pairs(t) do
        parts[#parts + 1] = k .. v
    end
    table.sort(parts)
    return table.concat(parts, ",")
end

local function gear(player)
    local low = player:GetGUIDLow()
    local g = GEAR[low]
    local now = GetCurrTime()
    if g and now - g.at < REFRESH_MS then
        return g
    end
    local main = families_of(player:GetEquippedItemBySlot(SLOT_MAINHAND))
    local off = families_of(player:GetEquippedItemBySlot(SLOT_OFFHAND))
    local best, any = {}, false
    for _, side in ipairs({ main, off }) do
        for key, tier in pairs(side) do
            best[key] = math.max(best[key] or 0, tier)
            any = true
        end
    end
    local sig = signature(main) .. "|" .. signature(off)
    if g and g.sig ~= sig then
        STATE[low] = nil -- a weapon or enchant change resets the families' timers and counters
    end
    g = { at = now, main = main, off = off, best = best, any = any, sig = sig }
    GEAR[low] = g
    return g
end

local function reset(player)
    if player then
        STATE[player:GetGUIDLow()] = nil
        GEAR[player:GetGUIDLow()] = nil
    end
end

local function state(player, key)
    local low = player:GetGUIDLow()
    STATE[low] = STATE[low] or {}
    STATE[low][key] = STATE[low][key] or {}
    return STATE[low][key]
end

-- The tier a hit triggers for a family: the hitting weapon must carry it; the tier is the highest
-- equipped copy.
local function tier_for(ctx, g, key)
    local side = ctx.hand == "main" and g.main or ctx.hand == "off" and g.off or nil
    return side and side[key] and g.best[key] or nil
end

local function eligible(ctx)
    return ctx.class == "melee" and ctx.hand ~= nil
end

local function gate(player)
    return gear(player).any
end

local function cast(ctx, spell, amount, self_cost_pct)
    RW_COMBAT.defer(ctx, function(attacker, victim)
        if not attacker:IsAlive() then
            return
        end
        if spell.shell == HEAL_SHELL then
            attacker:CastCustomSpell(attacker, spell.id, true, amount)
        elseif victim and victim:IsAlive() then
            attacker:CastCustomSpell(victim, spell.id, true, amount)
        else
            return
        end
        if self_cost_pct then
            local health = attacker:GetHealth()
            attacker:SetHealth(math.max(1, health - math.floor(health * self_cost_pct / 100)))
        end
    end)
end

local function ready(s, now)
    return not s.cooldown_until or now >= s.cooldown_until
end

local HANDLERS = {}

function HANDLERS.seam(ctx, f, tier, s, now)
    if ready(s, now) and math.random(100) <= f.chance then
        s.cooldown_until = now + f.cooldown
        cast(ctx, SPELLS.seam, f.damage[tier])
    end
end

function HANDLERS.cinder(ctx, f, tier, s, now)
    if ready(s, now) and math.random(100) <= f.chance then
        s.cooldown_until = now + f.cooldown
        cast(ctx, SPELLS.cinder, f.damage[tier], f.cost_pct)
    end
end

function HANDLERS.light(ctx, f, tier, s, now)
    if ready(s, now) and ctx.victim_health_pct >= f.health_pct then
        s.cooldown_until = now + f.cooldown
        cast(ctx, SPELLS.light, f.damage[tier])
    end
end

function HANDLERS.ledger(ctx, f, tier, s, now)
    if s.last and now - s.last <= f.window then
        s.count = (s.count or 0) + 1
    else
        s.count = 1
    end
    s.last = now
    if s.count >= f.every then
        s.count = 0
        cast(ctx, SPELLS.ledger, f.damage[tier], f.cost_pct)
    end
end

function HANDLERS.thread(ctx, f, tier, s, now)
    local stacks = (s.until_ms and now <= s.until_ms) and (s.stacks or 0) or 0
    s.stacks = math.min(f.max_stacks, stacks + 1)
    s.until_ms = now + f.duration
end

function HANDLERS.predator(ctx, f, tier, s, now)
    if s.active_until and now <= s.active_until then
        local heal = math.min(f.cap[tier], math.floor(ctx.final * f.heal_pct[tier]))
        if heal > 0 then
            cast(ctx, SPELLS.predator, heal)
        end
        return
    end
    if not ready(s, now) then
        return
    end
    s.hits = s.hits or {}
    table.insert(s.hits, now)
    while s.hits[1] and now - s.hits[1] > f.window do
        table.remove(s.hits, 1)
    end
    if #s.hits >= f.hits then
        s.hits = {}
        s.active_until = now + f.active
        s.cooldown_until = now + f.cooldown
    end
end

local HIT_ORDER = { "seam", "cinder", "light", "ledger", "thread", "predator" }

local function on_hit(ctx)
    if not eligible(ctx) then
        return
    end
    local g = gear(ctx.attacker)
    local now = GetCurrTime()
    for _, key in ipairs(HIT_ORDER) do
        local tier = tier_for(ctx, g, key)
        if tier then
            HANDLERS[key](ctx, FAMILY[key], tier, state(ctx.attacker, key), now)
        end
    end
end

-- Spirit Thread: the stacks from before this hit raise its damage.
local function thread_bonus(ctx)
    if not eligible(ctx) then
        return nil
    end
    local tier = tier_for(ctx, gear(ctx.attacker), "thread")
    if not tier then
        return nil
    end
    local s = state(ctx.attacker, "thread")
    local stacks = (s.until_ms and GetCurrTime() <= s.until_ms) and (s.stacks or 0) or 0
    if stacks == 0 then
        return nil
    end
    return ctx.amount * (1 + stacks * FAMILY.thread.per_stack[tier])
end

-- Rows ------------------------------------------------------------------------------------

local function spell_columns()
    local q = WorldDBQuery("SELECT COLUMN_NAME FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() "
        .. "AND TABLE_NAME = 'spell_dbc' ORDER BY ORDINAL_POSITION")
    local list = {}
    if q then
        repeat
            list[#list + 1] = q:GetString(0)
        until not q:NextRow()
    end
    return list
end

local function insert_spells()
    local columns, made = nil, 0
    for _, s in pairs(SPELLS) do
        if not WorldDBQuery("SELECT 1 FROM spell_dbc WHERE ID = " .. s.id) then
            columns = columns or spell_columns()
            if #columns == 0 then
                return nil, "spell_dbc columns could not be read"
            end
            local set = {
                ID = tostring(s.id),
                Name_Lang_enUS = "'" .. s.name:gsub("'", "''") .. "'",
                Description_Lang_enUS = "''",
                SchoolMask = tostring(s.school),
                RangeIndex = "13", -- anywhere: the hit already decided the target
                AttributesEx = tostring(0x00000080), -- NO_REFLECTION
                AttributesEx2 = tostring(0x20000000 + 0x00000004), -- CANT_CRIT, IGNORE_LINE_OF_SIGHT
                AttributesEx3 = tostring(0x00040000), -- ALWAYS_HIT
                AttributesEx6 = tostring(0x20000000), -- IGNORE_CASTER_DAMAGE_MODIFIERS: flat numbers
            }
            local list = {}
            for _, name in ipairs(columns) do
                list[#list + 1] = set[name] or ("`" .. name .. "`")
            end
            WorldDBQuery(string.format("INSERT INTO spell_dbc SELECT %s FROM spell_dbc WHERE ID = %d",
                table.concat(list, ", "), s.shell))
            made = made + 1
        end
    end
    return made
end

local function load_spells()
    local missing = false
    for id = SPELL_FIRST, SPELL_LAST do
        if not GetSpellInfo(id) then
            missing = true
        end
    end
    if not missing then
        return true
    end
    local ok, info = rw_native_apply_range("spell_dbc", SPELL_FIRST, SPELL_LAST)
    if ok then
        return true
    end
    for id = SPELL_FIRST, SPELL_LAST do
        if not GetSpellInfo(id) then
            local one, why = rw_native_apply("spell_dbc", id)
            if not one then
                return nil, string.format("spell %d: %s (range: %s)", id, tostring(why), tostring(info))
            end
        end
    end
    return true
end

local function insert_enchants()
    local made = 0
    for _, f in ipairs(FAMILIES) do
        for tier, id in pairs(f.ids) do
            if not WorldDBQuery("SELECT 1 FROM `spellitemenchantment_dbc` WHERE `ID` = " .. id) then
                WorldDBQuery(string.format(
                    "INSERT INTO `spellitemenchantment_dbc` (`ID`, `Name_Lang_enUS`, `Name_Lang_Mask`, `MinLevel`)"
                        .. " VALUES (%d, '%s', 16712190, %d)", id, (f.names[tier]:gsub("'", "''")), LEVEL[tier]))
                made = made + 1
            end
        end
    end
    return made
end

local function load_enchants()
    local ok = rw_native_apply_range("spellitemenchantment_dbc", ENCHANT_FIRST, ENCHANT_LAST)
    if ok then
        return true
    end
    for id = ENCHANT_FIRST, ENCHANT_LAST do
        local one, why = rw_native_apply("spellitemenchantment_dbc", id)
        if not one and not tostring(why):find("already loaded", 1, true) then
            return nil, string.format("enchant %d: %s", id, tostring(why))
        end
    end
    return true
end

local function add_pool_rows()
    local added = 0
    for _, f in ipairs(FAMILIES) do
        for tier, id in pairs(f.ids) do
            if not WorldDBQuery("SELECT 1 FROM `item_enchantment_random_tiers` WHERE `enchantID` = " .. id) then
                WorldDBQuery(string.format(
                    "INSERT INTO `item_enchantment_random_tiers` (`enchantID`, `tier`, `class`, `exclusiveSubClass`)"
                        .. " VALUES (%d, %d, 'WEAPON', NULL)", id, tier))
                added = added + 1
            end
        end
    end
    return added
end


local function ensure()
    if type(RW_COMBAT) ~= "table" then
        log("not live: the combat hub (rustwrath_combat_hub.lua) is not loaded")
        return
    end
    if type(rw_native_apply) ~= "function" or type(rw_native_apply_range) ~= "function" then
        log("not live: the rw_native bridge is not loaded")
        return
    end
    local spells_made, why = insert_spells()
    if not spells_made then
        log("not live: " .. why)
        return
    end
    local spells_ok, spell_why = load_spells()
    if not spells_ok then
        log(string.format("not live: effect spells not loaded (%s); pool unchanged", spell_why))
        return
    end
    local enchants_made = insert_enchants()
    local enchants_ok, enchant_why = load_enchants()
    if not enchants_ok then
        log(string.format("not live: enchants not loaded (%s); pool unchanged", enchant_why))
        return
    end
    local pooled = add_pool_rows()
    if type(RUSTWRATH_ENCHANT_BOTTLE_RELOAD) == "function" then
        RUSTWRATH_ENCHANT_BOTTLE_RELOAD()
    end
    RW_COMBAT.on_hit({ owner = "enchants", name = "weapon procs", gate = gate, fn = on_hit })
    RW_COMBAT.modify({ owner = "enchants", name = "spirit thread", stage = "percent_bonus", priority = 20,
        gate = gate, fn = thread_bonus })
    log(string.format("T6/T7 weapon procs live: spells %d-%d (%d created), enchants %d-%d (%d created), %d added to the pool",
        SPELL_FIRST, SPELL_LAST, spells_made, ENCHANT_FIRST, ENCHANT_LAST, enchants_made, pooled))
end

RegisterPlayerEvent(PLAYER_EVENT_ON_LOGOUT, function(_, player) reset(player) end)
RegisterPlayerEvent(PLAYER_EVENT_ON_KILLED_BY_CREATURE, function(_, _, player) reset(player) end)
RegisterPlayerEvent(PLAYER_EVENT_ON_KILL_PLAYER, function(_, _, killed) reset(killed) end)
-- Equipping forces the next hit to reread the weapons (and reset the families if they changed).
RegisterPlayerEvent(PLAYER_EVENT_ON_EQUIP, function(_, player)
    local g = player and GEAR[player:GetGUIDLow()]
    if g then
        g.at = -REFRESH_MS
    end
end)

CreateLuaEvent(ensure, 1000, 1)
