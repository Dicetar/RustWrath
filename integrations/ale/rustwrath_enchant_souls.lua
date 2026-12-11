--[[
RustWrath: T6 and T7 random enchants, batch 5 (Souls combat). ALE (Eluna) Lua, live: no core
rebuild, no restart.

Why (owner, 2026-12-11): "99% of t6 and t7 is ass crap", and "8 is ass little, make at least 20%
of lower tier ones". The earlier batches were mostly about 1 % more damage. These families change
how Souls (ER) combat plays: stance breaking, parries and ripostes, guarding, dodging and the
stamina economy. Audit and sizing: `docs/architecture/t6-t7-enchant-redesign.md`.

| Family | Class | T6 / T7 |
|---|---|---|
| Breaker's Due | WEAPON | +25% / +40% stance damage |
| Executioner's Rite | WEAPON | ripostes deal +30% / +50% |
| Shatterpoint | WEAPON | breaking a stance: 100% / 160% of your last swing again, as physical |
| Riposte Embers | WEAPON | a riposte also burns for 20% / 35% of it as fire |
| Hunter's Patience | WEAPON | +35% / +60% damage to a foe whose stance is broken |
| Bloodtithe | ANY | a kill: stamina regenerates 250% / 350% as fast for 3 s |
| Perfect Read | ARMOR | a perfect parry (150 ms or less): 60% / 100% of your last swing as holy to the attacker, 3 s of 200% regen |
| Iron Stance | ARMOR | guarding costs 35% / 55% less stamina |
| Featherstep | ARMOR | stamina regenerates 25% / 40% faster |
| Unshaken | ARMOR | +40% / +80% poise |
| Counterweight | ARMOR | each guarded blow stores a charge (at most 3); your next Souls swing releases 40% / 70% of it per charge as physical |
| Last Dance | ARMOR | a blow leaving you below 35%: 5 s of 300% regen and guard at a quarter of its cost (once per 30 s) |
| Ghoststep | ARMOR | a dodged blow: your hits within 3 s deal +40% / +70% |

Damage is a share of the wearer's own last Souls swing (it grows with gear and level), so every
family is a "percent" family: handed out at full strength from level 10 (T6) and 20 (T7).

The Souls hooks (`RUSTWRATH_SOULS.on`, `add_bonus`, `is_broken`, `mod_of`) are in
`rustwrath_souls.lua`. Stamina regen, guard cost and poise are Souls' client-side modifiers
(`RUSTWRATH_SOULS.modify`); the newest of a name wins, so the always-on families only refresh their
own value and never replace a stronger one (an alchemy brew). Everything here acts only in Souls
mode, except Hunter's Patience and Ghoststep, which also count any melee hit.

Enchants 100800-100825 (T6 the even id, T7 the odd one) have no stat effect. Effect spells
860020-860023 are cloned from the seeded direct-damage shell 856500.
]]

local PHYSICAL, HOLY, FIRE = 1, 2, 4
local NUKE = 856500
local SPELL = { shatter = 860020, embers = 860021, read = 860022, weight = 860023 }
local SPELLS = {
    { id = SPELL.shatter, name = "Shatterpoint", shell = NUKE, school = PHYSICAL },
    { id = SPELL.embers, name = "Riposte Embers", shell = NUKE, school = FIRE },
    { id = SPELL.read, name = "Perfect Read", shell = NUKE, school = HOLY },
    { id = SPELL.weight, name = "Counterweight", shell = NUKE, school = PHYSICAL },
}
local SPELL_FIRST, SPELL_LAST = 860020, 860023

local function t(a, b)
    return { [6] = a, [7] = b }
end

-- Names are what the item shows: at most 40 characters.
local FAMILIES = {
    { key = "breaker", class = "WEAPON", ids = t(100800, 100801), stance = t(25, 40),
        names = t("Breaker's Due: +25% stance damage", "Breaker's Due: +40% stance damage") },
    { key = "rite", class = "WEAPON", ids = t(100802, 100803), riposte = t(30, 50),
        names = t("Executioner's Rite: ripostes +30%", "Executioner's Rite: ripostes +50%") },
    { key = "shatter", class = "WEAPON", ids = t(100804, 100805), share = t(1.00, 1.60),
        names = t("Shatterpoint: break repeats 100% swing", "Shatterpoint: break repeats 160% swing") },
    { key = "embers", class = "WEAPON", ids = t(100806, 100807), share = t(0.20, 0.35),
        names = t("Riposte Embers: ripostes burn 20%", "Riposte Embers: ripostes burn 35%") },
    { key = "hunter", class = "WEAPON", ids = t(100808, 100809), dealt = t(0.35, 0.60),
        names = t("Hunter's Patience: +35% on broken foes", "Hunter's Patience: +60% on broken foes") },
    { key = "tithe", class = "ANY", ids = t(100810, 100811), regen = t(250, 350), duration = 3000,
        names = t("Bloodtithe: kills surge stamina 250%", "Bloodtithe: kills surge stamina 350%") },
    { key = "read", class = "ARMOR", ids = t(100812, 100813), share = t(0.60, 1.00), window = 150,
        names = t("Perfect Read: perfect parry 60% swing", "Perfect Read: perfect parry 100% swing") },
    { key = "iron", class = "ARMOR", ids = t(100814, 100815), guard = t(65, 45),
        names = t("Iron Stance: guard costs 35% less", "Iron Stance: guard costs 55% less") },
    { key = "feather", class = "ARMOR", ids = t(100816, 100817), regen = t(125, 140),
        names = t("Featherstep: +25% stamina regen", "Featherstep: +40% stamina regen") },
    { key = "unshaken", class = "ARMOR", ids = t(100818, 100819), poise = t(140, 180),
        names = t("Unshaken: +40% poise", "Unshaken: +80% poise") },
    { key = "weight", class = "ARMOR", ids = t(100820, 100821), per_charge = t(0.40, 0.70), max_charges = 3,
        names = t("Counterweight: guards store 40% swing", "Counterweight: guards store 70% swing") },
    { key = "dance", class = "ARMOR", ids = t(100822, 100823), below = 0.35, cooldown = 30000, active = 5000,
        names = t("Last Dance: low health surge, 30 s", "Last Dance: low health surge, 30 s") },
    { key = "ghost", class = "ARMOR", ids = t(100824, 100825), dealt = t(0.40, 0.70), active = 3000,
        names = t("Ghoststep: dodge for +40% for 3 s", "Ghoststep: dodge for +70% for 3 s") },
}
local ENCHANT_FIRST, ENCHANT_LAST = 100800, 100825

local BY_ENCHANT, FAMILY = {}, {}
for _, f in ipairs(FAMILIES) do
    f.kind = "percent"
    FAMILY[f.key] = f
    for tier, id in pairs(f.ids) do
        BY_ENCHANT[id] = { key = f.key, tier = tier }
    end
end

local SLOT_FIRST, SLOT_LAST, SLOT_MAINHAND, SLOT_OFFHAND = 0, 18, 15, 16
local ENCHANT_SLOTS = { 0, 1, 5 }
local REFRESH_MS, UPKEEP_MS, AURA_MS = 3000, 2000, 3000
local PLAYER_EVENT_ON_LOGOUT = 4
local PLAYER_EVENT_ON_KILL_CREATURE = 7
local PLAYER_EVENT_ON_KILLED_BY_CREATURE = 8
local PLAYER_EVENT_ON_EQUIP = 29
local CREATURE_TYPE_CRITTER, CREATURE_TYPE_TOTEM = 8, 11

local function log(text)
    PrintInfo("[rustwrath_enchant_souls] " .. text)
end

-- Gear: { best = {key = tier}, any, sig, at } per player; timers and counters per family.
local GEAR, STATE = {}, {}

local function add_families(item, into)
    if not item then
        return
    end
    for _, slot in ipairs(ENCHANT_SLOTS) do
        local e = BY_ENCHANT[item:GetEnchantmentId(slot) or 0]
        if e and (into[e.key] or 0) < e.tier then
            into[e.key] = e.tier
        end
    end
end

local function gear(player)
    local low = player:GetGUIDLow()
    local g = GEAR[low]
    local now = GetCurrTime()
    if g and now - g.at < REFRESH_MS then
        return g
    end
    local best = {}
    for slot = SLOT_FIRST, SLOT_LAST do
        local item = player:GetEquippedItemBySlot(slot)
        if item then
            local found = {}
            add_families(item, found)
            for key, tier in pairs(found) do
                -- Weapon families count only on a weapon slot.
                if FAMILY[key].class ~= "WEAPON" or slot == SLOT_MAINHAND or slot == SLOT_OFFHAND then
                    best[key] = math.max(best[key] or 0, tier)
                end
            end
        end
    end
    local parts = {}
    for k, v in pairs(best) do
        parts[#parts + 1] = k .. v
    end
    table.sort(parts)
    local sig = table.concat(parts, ",")
    if g and g.sig ~= sig then
        STATE[low] = nil
    end
    g = { at = now, best = best, any = next(best) ~= nil, sig = sig }
    GEAR[low] = g
    return g
end

local function tier(player, key)
    return gear(player).best[key]
end

local function gate(player)
    return player ~= nil and gear(player).any
end

local function state(player, key)
    local low = player:GetGUIDLow()
    STATE[low] = STATE[low] or {}
    STATE[low][key] = STATE[low][key] or {}
    return STATE[low][key]
end

local function reset(player)
    if player then
        STATE[player:GetGUIDLow()] = nil
        GEAR[player:GetGUIDLow()] = nil
    end
end

local function souls_on(player)
    return RUSTWRATH_SOULS and RUSTWRATH_SOULS.is_on and RUSTWRATH_SOULS.is_on(player)
end

-- A share of the player's last landed Souls swing (0 before the first one).
local function of_swing(player, share)
    return (state(player, "swing").last or 0) * share
end

-- Deals `amount` of effect spell `id` to `target` in the player's next update (never inside a
-- damage hook).
local function strike_later(player, target, id, amount)
    if not target then
        return
    end
    local guid = target:GetGUID()
    player:RegisterEvent(function(_, _, _, p)
        if not p or not p:IsInWorld() then
            return
        end
        local unit = p:GetMap() and p:GetMap():GetWorldObject(guid)
        if unit and unit:IsAlive() then
            p:CastCustomSpell(unit, id, true, math.floor(amount + 0.5))
        end
    end, 1, 1)
end

-- Sets a Souls client modifier unless a stronger one of the same name is running. `better` says
-- which way is stronger ("high": regen, poise; "low": guard cost).
local function boost(player, name, value, ms, better)
    local cur = RUSTWRATH_SOULS.mod_of(player, name)
    if cur and cur ~= value and ((better == "high" and cur > value) or (better == "low" and cur < value)) then
        return
    end
    RUSTWRATH_SOULS.modify(player, name, value, ms)
end

-- Souls hooks ---------------------------------------------------------------------------------

local function bonus(player, name)
    if not gate(player) then
        return 0
    end
    if name == "stance_damage" then
        local tr = tier(player, "breaker")
        return tr and FAMILY.breaker.stance[tr] or 0
    elseif name == "riposte_damage" then
        local tr = tier(player, "rite")
        return tr and FAMILY.rite.riposte[tr] or 0
    end
    return 0
end

local function on_break(player, creature)
    local tr = gate(player) and tier(player, "shatter")
    if tr then
        strike_later(player, creature, SPELL.shatter, of_swing(player, FAMILY.shatter.share[tr]))
    end
end

local function on_riposte(player, creature, dealt)
    local tr = gate(player) and tier(player, "embers")
    if tr and dealt and dealt > 0 then
        strike_later(player, creature, SPELL.embers, dealt * FAMILY.embers.share[tr])
    end
end

local function on_defend(player, creature, outcome, parry_age)
    if not gate(player) then
        return
    end
    local now = GetCurrTime()
    if outcome == "parry" then
        local tr = tier(player, "read")
        if tr and parry_age and tonumber(parry_age) <= FAMILY.read.window then
            strike_later(player, creature, SPELL.read, of_swing(player, FAMILY.read.share[tr]))
            boost(player, "regen", 200, 3000, "high")
        end
    elseif outcome == "guard" then
        local tr = tier(player, "weight")
        if tr then
            local s = state(player, "weight")
            s.charges = math.min(FAMILY.weight.max_charges, (s.charges or 0) + 1)
        end
    elseif outcome == "dodge" then
        if tier(player, "ghost") then
            state(player, "ghost").until_ms = now + FAMILY.ghost.active
        end
    end
    if (outcome == "hit" or outcome == "guard") and tier(player, "dance") then
        -- The blow's damage is dealt before this runs; read health in the next update.
        player:RegisterEvent(function(_, _, _, p)
            if not p or not p:IsAlive() then
                return
            end
            local f = FAMILY.dance
            local s = state(p, "dance")
            local at = GetCurrTime()
            if p:GetHealth() < p:GetMaxHealth() * f.below and (not s.ready_at or at >= s.ready_at) then
                s.ready_at = at + f.cooldown
                RUSTWRATH_SOULS.modify(p, "regen", 300, f.active)
                RUSTWRATH_SOULS.modify(p, "guard", 25, f.active)
            end
        end, 1, 1)
    end
end

-- Combat hub ----------------------------------------------------------------------------------

local function melee(ctx)
    return ctx.class == "melee"
end

local function dealt_bonus(ctx)
    if not melee(ctx) then
        return nil
    end
    local player = ctx.attacker_player
    local pct = 0
    local tr = tier(player, "hunter")
    if tr and RUSTWRATH_SOULS.is_broken and RUSTWRATH_SOULS.is_broken(ctx.victim) then
        pct = pct + FAMILY.hunter.dealt[tr]
    end
    tr = tier(player, "ghost")
    if tr then
        local s = state(player, "ghost")
        if s.until_ms and GetCurrTime() < s.until_ms then
            pct = pct + FAMILY.ghost.dealt[tr]
        end
    end
    if pct == 0 then
        return nil
    end
    return ctx.amount * (1 + pct)
end

local function on_dealt(ctx)
    if not ctx.souls_swing or not ctx.final or ctx.final <= 0 then
        return
    end
    local player = ctx.attacker_player
    state(player, "swing").last = ctx.final
    local tr = tier(player, "weight")
    if not tr then
        return
    end
    local s = state(player, "weight")
    local charges = s.charges or 0
    if charges > 0 then
        s.charges = 0
        strike_later(player, ctx.victim, SPELL.weight, of_swing(player, FAMILY.weight.per_charge[tr] * charges))
    end
end

-- Always-on families: refresh the Souls modifiers while worn and in Souls mode.
local function upkeep()
    if not (RUSTWRATH_SOULS and RUSTWRATH_SOULS.players) then
        return
    end
    for _, player in ipairs(RUSTWRATH_SOULS.players()) do
        if player:IsAlive() and gate(player) then
            local ok, err = pcall(function()
                local tr = tier(player, "iron")
                if tr then
                    boost(player, "guard", FAMILY.iron.guard[tr], AURA_MS, "low")
                end
                tr = tier(player, "feather")
                if tr then
                    boost(player, "regen", FAMILY.feather.regen[tr], AURA_MS, "high")
                end
                tr = tier(player, "unshaken")
                if tr then
                    boost(player, "poise", FAMILY.unshaken.poise[tr], AURA_MS, "high")
                end
            end)
            if not ok then
                log("upkeep failed: " .. tostring(err))
            end
        end
    end
end

-- Rows and registration -----------------------------------------------------------------------

local function ensure()
    if type(RW_COMBAT) ~= "table" or type(RW_COMBAT.modify) ~= "function" then
        log("not live: the combat hub (rustwrath_combat_hub.lua) is not loaded")
        return
    end
    if type(RW_ENCHANT_ROWS) ~= "table" then
        log("not live: rustwrath_enchant_rows.lua is not loaded")
        return
    end
    if type(RUSTWRATH_SOULS) ~= "table" or type(RUSTWRATH_SOULS.on) ~= "function" then
        log("not live: rustwrath_souls.lua has no enchant hooks (RUSTWRATH_SOULS.on)")
        return
    end
    local spells_made, why = RW_ENCHANT_ROWS.ensure_spells(SPELLS, SPELL_FIRST, SPELL_LAST)
    if not spells_made then
        log("not live: " .. tostring(why) .. "; pool unchanged")
        return
    end
    -- Keep the stored names in step with FAMILIES (ensure_enchants only inserts missing rows). A
    -- row the server already holds keeps its loaded name until the next server start.
    for _, f in ipairs(FAMILIES) do
        for tr, id in pairs(f.ids) do
            WorldDBQuery(string.format("UPDATE `spellitemenchantment_dbc` SET `Name_Lang_enUS` = '%s' WHERE `ID` = %d",
                (f.names[tr]:gsub("'", "''")), id))
        end
    end
    local made, pooled = RW_ENCHANT_ROWS.ensure_enchants(FAMILIES, ENCHANT_FIRST, ENCHANT_LAST)
    if not made then
        log("not live: " .. tostring(pooled))
        return
    end
    if type(RW_ENCHANT_ROWS.display) == "function" then
        -- Stock SpellVisual ids: Hammer of Justice 322, Flash of Light 6623, Fireball impact 1.
        RW_ENCHANT_ROWS.display({
            { id = SPELL.shatter, name = "Shatterpoint", icon = "Ability_Warrior_Sunder", school = PHYSICAL, visual = 322 },
            { id = SPELL.embers, name = "Riposte Embers", icon = "Spell_Fire_Immolation", school = FIRE, visual = 1 },
            { id = SPELL.read, name = "Perfect Read", icon = "Spell_Holy_HolyBolt", school = HOLY, visual = 6623 },
            { id = SPELL.weight, name = "Counterweight", icon = "Ability_Warrior_ShieldBash", school = PHYSICAL,
                visual = 322 },
        })
    end
    RUSTWRATH_SOULS.on("defend", "enchants", on_defend)
    RUSTWRATH_SOULS.on("break", "enchants", on_break)
    RUSTWRATH_SOULS.on("riposte", "enchants", on_riposte)
    RUSTWRATH_SOULS.add_bonus("enchants", bonus)
    RW_COMBAT.modify({ owner = "enchants", name = "souls dealt", stage = "percent_bonus", priority = 31,
        gate = gate, fn = dealt_bonus })
    RW_COMBAT.on_hit({ owner = "enchants", name = "souls dealt", gate = gate, fn = on_dealt })
    CreateLuaEvent(upkeep, UPKEEP_MS, 0)
    log(string.format("T6/T7 Souls enchants live: spells %d-%d (%d created), enchants %d-%d (%d created),"
        .. " %d added to the pool", SPELL_FIRST, SPELL_LAST, spells_made, ENCHANT_FIRST, ENCHANT_LAST, made, pooled))
end

RegisterPlayerEvent(PLAYER_EVENT_ON_LOGOUT, function(_, player) reset(player) end)
RegisterPlayerEvent(PLAYER_EVENT_ON_KILLED_BY_CREATURE, function(_, _, player) reset(player) end)
RegisterPlayerEvent(PLAYER_EVENT_ON_KILL_CREATURE, function(_, killer, killed)
    if not killer or not killed or not gate(killer) or not souls_on(killer) then
        return
    end
    local kind = killed:GetCreatureType()
    if kind == CREATURE_TYPE_CRITTER or kind == CREATURE_TYPE_TOTEM then
        return
    end
    local tr = tier(killer, "tithe")
    if tr then
        boost(killer, "regen", FAMILY.tithe.regen[tr], FAMILY.tithe.duration, "high")
    end
end)
RegisterPlayerEvent(PLAYER_EVENT_ON_EQUIP, function(_, player)
    local g = player and GEAR[player:GetGUIDLow()]
    if g then
        g.at = -REFRESH_MS
    end
end)

CreateLuaEvent(ensure, 1500, 1)
