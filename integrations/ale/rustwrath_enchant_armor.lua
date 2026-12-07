--[[
RustWrath: T6 and T7 random enchants, batches 3 and 4 (conditional armour, defensive and paired).
ALE (Eluna) Lua, live: no core rebuild, no restart.

Design: `docs/architecture/rustwrath-enchant-catalog.md` (families #4-#8, #11-#13, #15-#19, values
as approved) and `docs/architecture/souls-strike-delivery-and-damage-hub.md`. Hits and heals come
from the combat hub (`rustwrath_combat_hub.lua`): damage dealt and taken (player and creature
attackers), landed hits, heal modifiers and effective heals.

| Family | T6 / T7 |
|---|---|
| #4 Giant's Last Breath | below 35% health: +8% / +14% direct damage dealt, -8% / -12% healing received |
| #5 Crownbreaker | 3+ hostile living units within 10 yd in combat with you (checked every 1 s): +7% / +12% direct damage |
| #6 Widow's Pursuit (any item) | a kill that grants XP, or of an enemy player: +12% / +20% movement speed for 6 / 8 s, refreshed |
| #7 Oath of Ash | +10% / +16% direct damage dealt, +8% / +12% direct damage taken |
| #8 Heavy Crown | +8% / +14% direct damage dealt, -10% / -15% movement speed while worn |
| #11 Iron Memory | each direct hit taken: a stack for 10 s (refreshed, at most 5); your next direct hit spends them for 100 / 180 physical damage each |
| #12 Kindled Mercy | every 5th effective direct heal on another player within 12 s: 450 / 800 more to that player; the count restarts |
| #13 Unbound Form | a direct hit leaving you below 40%: 10 s of +12% / +20% damage dealt, then 10 s of +8% damage taken; not started again while its form or recoil runs |
| #15 Scabbard's Promise | a direct hit leaving you alive below 30%: heal 8% / 14% of maximum health after it |
| #16 Mirror of the Storm | a direct hit taken: 20% chance to return 15% / 25% of it as Holy, at most 500 / 900 |
| #17 Winter's Reprieve | a direct hit leaving you alive below 40%: slow the attacker 30% / 45% for 4 s |
| #18 Paired Oath Blade (weapon) | a hit with its weapon: 15% to mark the target for 8 s; your next direct hit on it spends the mark for 350 / 600 Holy, and heals you as much with Oathbound Mantle worn. The blade's tier sets both. |
| #19 Oathbound Mantle | a direct hit taken: +300 / +500 armor for 8 s |

Rules from the catalog: timers, stacks and cooldowns belong to the wearer and the family and reset
on death, logout and an enchant change; two copies of a family count once, at the highest tier
worn. "Direct" means a hit or heal, never a tick over time. The enchants' own spells (class
"enchant" in the hub) never trigger or feed any enchant, so two players' enchants cannot loop.
Armour families count on any equipped item; the Paired Oath Blade marks only with hits of the
weapon that carries it (the hub's hand rules: a white swing while dual wielding is not attributed).
Kindled Mercy counts direct heal spells only: a spell that also has a heal-over-time aura
(Regrowth) counts in neither part. Widow's Pursuit uses the level rule for XP (the creature is above
the killer's grey level, and not a critter or totem).

Enchants 100632-100657 (T6 the even id, T7 the odd one; required level 60 / 70) have no stat
effect. Effect spells 860005-860019 are cloned from the seeded shells (direct damage 856500, direct
heal 857000, self speed 853000, enemy slow 855000, self armor 854000) and get their timers here.
]]

-- Effect spells -------------------------------------------------------------------------------

local PHYSICAL, HOLY = 1, 2
local NUKE, HEAL, SELF_AURA, ENEMY_AURA, ARMOR = 856500, 857000, 853000, 855000, 854000
local AURA_DUMMY, AURA_SLOW = "4", "33"
local CANT_CANCEL = tostring(0x80000000)
local FOREVER = "21" -- DurationIndex "until removed": the script sets each aura's real duration

local SPELL = {
    iron_hit = 860005, mercy = 860006, scabbard = 860007, mirror = 860008, oath_hit = 860009,
    oath_heal = 860010, widow = 860011, crown = 860012, winter = 860013, mantle = 860014,
    oath_mark = 860015, iron_stacks = 860016, unbound = 860017, recoil = 860018, crowd = 860019,
}
local SPELLS = {
    { id = SPELL.iron_hit, name = "Iron Memory", shell = NUKE, school = PHYSICAL },
    { id = SPELL.mercy, name = "Kindled Mercy", shell = HEAL, school = HOLY },
    { id = SPELL.scabbard, name = "Scabbard's Promise", shell = HEAL, school = HOLY },
    { id = SPELL.mirror, name = "Mirror of the Storm", shell = NUKE, school = HOLY },
    { id = SPELL.oath_hit, name = "Paired Oath", shell = NUKE, school = HOLY },
    { id = SPELL.oath_heal, name = "Paired Oath", shell = HEAL, school = HOLY },
    { id = SPELL.widow, name = "Widow's Pursuit", shell = SELF_AURA },
    { id = SPELL.crown, name = "Heavy Crown", shell = SELF_AURA,
        set = { EffectAura_1 = AURA_SLOW, Attributes = CANT_CANCEL } },
    { id = SPELL.winter, name = "Winter's Reprieve", shell = ENEMY_AURA, set = { DurationIndex = FOREVER } },
    { id = SPELL.mantle, name = "Oathbound Mantle", shell = ARMOR },
    { id = SPELL.oath_mark, name = "Paired Oath Mark", shell = ENEMY_AURA,
        set = { EffectAura_1 = AURA_DUMMY, DurationIndex = FOREVER } },
    { id = SPELL.iron_stacks, name = "Iron Memory", shell = SELF_AURA,
        set = { EffectAura_1 = AURA_DUMMY, CumulativeAura = "5" } },
    { id = SPELL.unbound, name = "Unbound Form", shell = SELF_AURA, set = { EffectAura_1 = AURA_DUMMY } },
    { id = SPELL.recoil, name = "Unbound Recoil", shell = SELF_AURA,
        set = { EffectAura_1 = AURA_DUMMY, Attributes = CANT_CANCEL } },
    { id = SPELL.crowd, name = "Crownbreaker", shell = SELF_AURA, set = { EffectAura_1 = AURA_DUMMY } },
}
local SPELL_FIRST, SPELL_LAST = 860005, 860019

-- Families ------------------------------------------------------------------------------------

local function t(a, b)
    return { [6] = a, [7] = b }
end

-- Names are what the item shows: at most 40 characters (the bottle window cuts there).
local FAMILIES = {
    { key = "giant", class = "ARMOR", ids = t(100632, 100633), below = 0.35, dealt = t(0.08, 0.14),
        healing = t(0.08, 0.12),
        names = t("Giant's Last Breath: +8% dmg under 35%", "Giant's Last Breath: +14% dmg under 35%") },
    { key = "crowd", class = "ARMOR", ids = t(100634, 100635), count = 3, range = 10, dealt = t(0.07, 0.12),
        names = t("Crownbreaker: +7% dmg near 3 foes", "Crownbreaker: +12% dmg near 3 foes") },
    { key = "widow", class = "ANY", ids = t(100636, 100637), speed = t(12, 20), duration = t(6000, 8000),
        names = t("Widow's Pursuit: +12% speed on kills", "Widow's Pursuit: +20% speed on kills") },
    { key = "ash", class = "ARMOR", ids = t(100638, 100639), dealt = t(0.10, 0.16), taken = t(0.08, 0.12),
        names = t("Oath of Ash: +10% dmg, +8% taken", "Oath of Ash: +16% dmg, +12% taken") },
    { key = "crown", class = "ARMOR", ids = t(100640, 100641), dealt = t(0.08, 0.14), slow = t(10, 15),
        names = t("Heavy Crown: +8% dmg, -10% speed", "Heavy Crown: +14% dmg, -15% speed") },
    { key = "iron", class = "ARMOR", ids = t(100642, 100643), max_stacks = 5, duration = 10000,
        per_stack = t(100, 180),
        names = t("Iron Memory: 100 per hit taken", "Iron Memory: 180 per hit taken") },
    { key = "mercy", class = "ARMOR", ids = t(100644, 100645), every = 5, window = 12000, heal = t(450, 800),
        names = t("Kindled Mercy: 5th heal +450", "Kindled Mercy: 5th heal +800") },
    { key = "unbound", class = "ARMOR", ids = t(100646, 100647), below = 0.40, active = 10000, recoil = 10000,
        cooldown = 0, dealt = t(0.12, 0.20), taken = t(0.08, 0.08),
        names = t("Unbound Form: +12% dmg under 40%", "Unbound Form: +20% dmg under 40%") },
    { key = "scabbard", class = "ARMOR", ids = t(100648, 100649), below = 0.30, cooldown = 0,
        heal_pct = t(0.08, 0.14),
        names = t("Scabbard's Promise: 8% heal under 30%", "Scabbard's Promise: 14% heal under 30%") },
    { key = "mirror", class = "ARMOR", ids = t(100650, 100651), chance = 20, cooldown = 0,
        share = t(0.15, 0.25), cap = t(500, 900),
        names = t("Mirror of the Storm: 20% return 15%", "Mirror of the Storm: 20% return 25%") },
    { key = "winter", class = "ARMOR", ids = t(100652, 100653), below = 0.40, cooldown = 0, duration = 4000,
        slow = t(30, 45),
        names = t("Winter's Reprieve: 30% slow under 40%", "Winter's Reprieve: 45% slow under 40%") },
    { key = "oath", class = "WEAPON", ids = t(100654, 100655), chance = 15, cooldown = 0, mark = 8000,
        damage = t(350, 600),
        names = t("Paired Oath Blade: mark for 350 Holy", "Paired Oath Blade: mark for 600 Holy") },
    { key = "mantle", class = "ARMOR", ids = t(100656, 100657), cooldown = 0, duration = 8000,
        armor = t(300, 500),
        names = t("Oathbound Mantle: +300 armor when hit", "Oathbound Mantle: +500 armor when hit") },
}
local ENCHANT_FIRST, ENCHANT_LAST = 100632, 100657

-- Early access (rustwrath_enchant_rows.lua, "Early access"). Iron Memory, Kindled Mercy, the
-- Paired Oath Blade and Oathbound Mantle have flat numbers: their full rows stay at level 60 / 70
-- and early rows, handed out from level 10 / 20, give the full numbers times the wearer's early
-- strength. Every other family here is in percent and is handed out at full strength from 10 / 20.
local FLAT = { iron = true, mercy = true, oath = true, mantle = true }
local EARLY = {
    { key = "iron", class = "ARMOR", ids = t(100666, 100667),
        names = t("Iron Memory: grows to 100 per hit taken", "Iron Memory: grows to 180 per hit taken") },
    { key = "mercy", class = "ARMOR", ids = t(100668, 100669),
        names = t("Kindled Mercy: 5th heal, grows to +450", "Kindled Mercy: 5th heal, grows to +800") },
    { key = "oath", class = "WEAPON", ids = t(100670, 100671),
        names = t("Paired Oath Blade: mark, to 350 Holy", "Paired Oath Blade: mark, to 600 Holy") },
    { key = "mantle", class = "ARMOR", ids = t(100672, 100673),
        names = t("Oathbound Mantle: armor when hit, to 300", "Oathbound Mantle: armor when hit, to 500") },
}
local EARLY_FIRST, EARLY_LAST = 100666, 100673

-- enchant id -> family key, rank: a full row's rank is its tier, an early row's its tier less a
-- half (a full copy of the same tier wins; an early T7 still beats a full T6).
local FAMILY, BY_ENCHANT = {}, {}
for _, f in ipairs(FAMILIES) do
    FAMILY[f.key] = f
    f.kind = FLAT[f.key] and "full" or "percent"
    for tier, id in pairs(f.ids) do
        BY_ENCHANT[id] = { key = f.key, tier = tier }
    end
end
for _, f in ipairs(EARLY) do
    f.kind = "early"
    for tier, id in pairs(f.ids) do
        BY_ENCHANT[id] = { key = f.key, tier = tier - 0.5 }
    end
end

local SLOT_FIRST, SLOT_LAST = 0, 18 -- every equipment slot
local SLOT_MAINHAND, SLOT_OFFHAND = 15, 16
local ENCHANT_SLOTS = { 0, 1, 5 } -- the random enchants' slots: PERM, TEMP, BONUS
local REFRESH_MS = 3000
local UPKEEP_MS = 1000
local CREATURE_TYPE_CRITTER, CREATURE_TYPE_TOTEM = 8, 11

local PLAYER_EVENT_ON_LOGOUT = 4
local PLAYER_EVENT_ON_KILL_PLAYER = 6
local PLAYER_EVENT_ON_KILL_CREATURE = 7
local PLAYER_EVENT_ON_KILLED_BY_CREATURE = 8
local PLAYER_EVENT_ON_EQUIP = 29

local function log(text)
    PrintInfo("[rustwrath_enchant_armor] " .. text)
end

-- Gear ----------------------------------------------------------------------------------------

-- Per player: { best = {key = tier}, main = {...}, off = {...}, any, sig, at }, and the families'
-- timers and counters.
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

local function signature(tbl)
    local parts = {}
    for k, v in pairs(tbl) do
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
    local best, main, off = {}, {}, {}
    for slot = SLOT_FIRST, SLOT_LAST do
        local item = player:GetEquippedItemBySlot(slot)
        if item then
            add_families(item, best)
            if slot == SLOT_MAINHAND then
                add_families(item, main)
            elseif slot == SLOT_OFFHAND then
                add_families(item, off)
            end
        end
    end
    local sig = signature(best) .. "|" .. signature(main) .. "|" .. signature(off)
    if g and g.sig ~= sig then
        STATE[low] = nil -- an enchant change resets the families' timers and counters
    end
    -- Ranks to tiers: an early row (rank = tier - 0.5) gives the full numbers times the wearer's
    -- early strength (`mult`), read at each refresh so it follows the wearer's level.
    local mult, scale = {}, nil
    for key, rank in pairs(best) do
        local whole = math.ceil(rank)
        if whole ~= rank then
            scale = scale or RW_ENCHANT_ROWS.scale(player:GetLevel())
            mult[key] = scale
        else
            mult[key] = 1
        end
        best[key] = whole
    end
    for _, side in ipairs({ main, off }) do
        for key, rank in pairs(side) do
            side[key] = math.ceil(rank)
        end
    end
    g = { at = now, best = best, main = main, off = off, mult = mult, any = next(best) ~= nil, sig = sig }
    GEAR[low] = g
    return g
end

local function tier(player, key)
    return gear(player).best[key]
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

local function gate(player)
    return gear(player).any
end

local function ready(s, now)
    return not s.cooldown_until or now >= s.cooldown_until
end

local function health_after(ctx)
    local victim = ctx.victim
    local max = victim:GetMaxHealth()
    if max <= 0 then
        return 0, 0
    end
    local left = victim:GetHealth() - ctx.final
    return left, left / max
end

-- Auras ---------------------------------------------------------------------------------------

-- Timers per unit and spell, so a reapplied aura's old removal does not cut the new one short.
local GEN = {}

-- caster applies spell id on target with amount (nil: the shell's own), for duration_ms (nil:
-- until removed). Returns the aura, or nil when it did not land (immunity, death).
local function apply(caster, target, id, amount, duration_ms)
    if not caster or not target or not target:IsAlive() then
        return nil
    end
    target:RemoveAura(id)
    if amount then
        caster:CastCustomSpell(target, id, true, math.floor(amount + 0.5))
    else
        caster:CastCustomSpell(target, id, true)
    end
    local aura = target:GetAura(id)
    if not aura then
        return nil
    end
    if duration_ms then
        aura:SetMaxDuration(duration_ms)
        aura:SetDuration(duration_ms)
        local key = tostring(target:GetGUID()) .. ":" .. id
        GEN[key] = (GEN[key] or 0) + 1
        local gen = GEN[key]
        target:RegisterEvent(function(_, _, _, unit)
            if GEN[key] == gen then
                unit:RemoveAura(id)
            end
        end, duration_ms, 1)
    end
    return aura
end

-- Runs fn(player) in the player's next update (out of the damage and heal hooks).
local function later(player, fn, delay)
    player:RegisterEvent(function(_, _, _, p)
        if p and p:IsInWorld() then
            local ok, err = pcall(fn, p)
            if not ok then
                log("deferred action failed: " .. tostring(err))
            end
        end
    end, delay or 1, 1)
end

-- Damage dealt --------------------------------------------------------------------------------

local function direct(ctx)
    return ctx.class ~= "enchant"
end

-- The percent bonuses to damage dealt, summed (they are one additive bonus from the enchants).
local function dealt_bonus(ctx)
    if not direct(ctx) then
        return nil
    end
    local player = ctx.attacker_player
    local g = gear(player)
    local now = GetCurrTime()
    local bonus = 0
    local tg = g.best.giant
    if tg and player:GetHealthPct() < FAMILY.giant.below * 100 then
        bonus = bonus + FAMILY.giant.dealt[tg]
    end
    local tc = g.best.crowd
    if tc and state(player, "crowd").active then
        bonus = bonus + FAMILY.crowd.dealt[tc]
    end
    if g.best.ash then
        bonus = bonus + FAMILY.ash.dealt[g.best.ash]
    end
    if g.best.crown then
        bonus = bonus + FAMILY.crown.dealt[g.best.crown]
    end
    local tu = g.best.unbound
    if tu then
        local s = state(player, "unbound")
        if s.form_until and now < s.form_until then
            bonus = bonus + FAMILY.unbound.dealt[tu]
        end
    end
    if bonus == 0 then
        return nil
    end
    return ctx.amount * (1 + bonus)
end

-- Damage taken: Oath of Ash and the Unbound recoil.
local function taken_penalty(ctx)
    if not direct(ctx) then
        return nil
    end
    local player = ctx.victim_player
    local g = gear(player)
    local penalty = 0
    if g.best.ash then
        penalty = penalty + FAMILY.ash.taken[g.best.ash]
    end
    local tu = g.best.unbound
    if tu then
        local s = state(player, "unbound")
        local now = GetCurrTime()
        if s.form_until and now >= s.form_until and now < s.recoil_until then
            penalty = penalty + FAMILY.unbound.taken[tu]
        end
    end
    if penalty == 0 then
        return nil
    end
    return ctx.amount * (1 + penalty)
end

-- Landed hits, dealt --------------------------------------------------------------------------

local function iron_spend(ctx, g, now)
    local tr = g.best.iron
    if not tr then
        return
    end
    local s = state(ctx.attacker_player, "iron")
    local stacks = (s.until_ms and now <= s.until_ms) and (s.stacks or 0) or 0
    if stacks == 0 then
        return
    end
    s.stacks, s.until_ms = 0, nil
    local damage = math.max(1, math.floor(stacks * FAMILY.iron.per_stack[tr] * g.mult.iron + 0.5))
    RW_COMBAT.defer(ctx, function(player, victim)
        player:RemoveAura(SPELL.iron_stacks)
        if player:IsAlive() and victim and victim:IsAlive() then
            player:CastCustomSpell(victim, SPELL.iron_hit, true, damage)
        end
    end)
end

local function oath_hit(ctx, g, now)
    local to = g.best.oath
    if not to then
        return
    end
    local f = FAMILY.oath
    local s = state(ctx.attacker_player, "oath")
    local victim_key = tostring(ctx.victim_guid)
    -- Spend a mark first, so the hit that marks never spends its own mark.
    if s.mark_guid == victim_key and now <= s.mark_until then
        s.mark_guid = nil
        local amount = math.max(1, math.floor(f.damage[to] * g.mult.oath + 0.5))
        local with_mantle = g.best.mantle ~= nil
        RW_COMBAT.defer(ctx, function(player, victim)
            if victim then
                victim:RemoveAura(SPELL.oath_mark)
            end
            if not player:IsAlive() or not victim or not victim:IsAlive() then
                return
            end
            player:CastCustomSpell(victim, SPELL.oath_hit, true, amount)
            if with_mantle then
                player:CastCustomSpell(player, SPELL.oath_heal, true, amount)
            end
        end)
        return
    end
    -- Mark: a melee hit by the weapon that carries the blade.
    if ctx.class ~= "melee" or not ctx.hand then
        return
    end
    local side = ctx.hand == "main" and g.main or g.off
    if not side.oath or not ready(s, now) or math.random(100) > f.chance then
        return
    end
    s.cooldown_until = now + f.cooldown
    s.mark_guid, s.mark_until = victim_key, now + f.mark
    RW_COMBAT.defer(ctx, function(player, victim)
        if victim and victim:IsAlive() then
            apply(player, victim, SPELL.oath_mark, nil, f.mark)
        end
    end)
end

local function on_dealt(ctx)
    if not direct(ctx) then
        return
    end
    local g = gear(ctx.attacker_player)
    local now = GetCurrTime()
    iron_spend(ctx, g, now)
    oath_hit(ctx, g, now)
end

-- Landed hits, taken --------------------------------------------------------------------------

local TAKEN = {}

function TAKEN.iron(ctx, f, tr, s, now)
    local stacks = (s.until_ms and now <= s.until_ms) and (s.stacks or 0) or 0
    s.stacks = math.min(f.max_stacks, stacks + 1)
    s.until_ms = now + f.duration
    local count = s.stacks
    later(ctx.victim_player, function(player)
        local aura = apply(player, player, SPELL.iron_stacks, nil, f.duration)
        if aura then
            aura:SetStackAmount(count)
        end
    end)
end

function TAKEN.unbound(ctx, f, tu, s, now)
    -- No cooldown (owner, 2026-12-05), but a form still running (its 10 s, then the recoil's) is
    -- not started again: a second start would stack a second recoil onto the first form.
    if not ready(s, now) or (s.recoil_until and now < s.recoil_until) then
        return
    end
    local left, fraction = health_after(ctx)
    if left <= 0 or fraction >= f.below then
        return
    end
    s.cooldown_until = now + f.cooldown
    s.form_until, s.recoil_until = now + f.active, now + f.active + f.recoil
    later(ctx.victim_player, function(player)
        apply(player, player, SPELL.unbound, nil, f.active)
    end)
    later(ctx.victim_player, function(player)
        if player:IsAlive() then
            apply(player, player, SPELL.recoil, nil, f.recoil)
        end
    end, f.active)
end

function TAKEN.scabbard(ctx, f, ts, s, now)
    if not ready(s, now) then
        return
    end
    local left, fraction = health_after(ctx)
    if left <= 0 or fraction >= f.below then
        return
    end
    s.cooldown_until = now + f.cooldown
    later(ctx.victim_player, function(player)
        if player:IsAlive() then
            player:CastCustomSpell(player, SPELL.scabbard, true,
                math.floor(player:GetMaxHealth() * f.heal_pct[ts]))
        end
    end)
end

function TAKEN.mirror(ctx, f, tm, s, now)
    if not ready(s, now) or math.random(100) > f.chance then
        return
    end
    s.cooldown_until = now + f.cooldown
    local amount = math.min(f.cap[tm], math.floor(ctx.final * f.share[tm]))
    if amount <= 0 then
        return
    end
    RW_COMBAT.defer(ctx, function(player, attacker)
        if player:IsAlive() and attacker and attacker:IsAlive() then
            player:CastCustomSpell(attacker, SPELL.mirror, true, amount)
        end
    end, "victim")
end

function TAKEN.winter(ctx, f, tw, s, now)
    if not ready(s, now) then
        return
    end
    local left, fraction = health_after(ctx)
    if left <= 0 or fraction >= f.below then
        return
    end
    s.cooldown_until = now + f.cooldown
    RW_COMBAT.defer(ctx, function(player, attacker)
        if player:IsAlive() and attacker and attacker:IsAlive() then
            -- Aura 33 counts only its most negative amount: the slow is negative.
            apply(player, attacker, SPELL.winter, -f.slow[tw], f.duration)
        end
    end, "victim")
end

function TAKEN.mantle(ctx, f, tm, s, now)
    if not ready(s, now) then
        return
    end
    s.cooldown_until = now + f.cooldown
    later(ctx.victim_player, function(player)
        apply(player, player, SPELL.mantle, math.max(1, f.armor[tm] * (gear(player).mult.mantle or 1)), f.duration)
    end)
end

local TAKEN_ORDER = { "iron", "unbound", "scabbard", "mirror", "winter", "mantle" }

local function on_taken(ctx)
    if not direct(ctx) then
        return
    end
    local player = ctx.victim_player
    local g = gear(player)
    local now = GetCurrTime()
    for _, key in ipairs(TAKEN_ORDER) do
        local tr = g.best[key]
        if tr then
            TAKEN[key](ctx, FAMILY[key], tr, state(player, key), now)
        end
    end
end

-- Heals ---------------------------------------------------------------------------------------

-- Giant's Last Breath: less healing received below 35%.
local function heal_received(h)
    local tg = tier(h.receiver, "giant")
    if not tg or h.receiver:GetHealthPct() >= FAMILY.giant.below * 100 then
        return nil
    end
    return h.amount * (1 - FAMILY.giant.healing[tg])
end

-- Kindled Mercy: every 5th effective direct heal on another player within a rolling 12 s.
local function on_heal(h)
    local healer = h.healer
    local tm = tier(healer, "mercy")
    if not tm or h.enchant or h.direct ~= true then
        return
    end
    local receiver = h.receiver:ToPlayer()
    if not receiver or receiver:GetGUIDLow() == healer:GetGUIDLow() then
        return
    end
    local f = FAMILY.mercy
    local s = state(healer, "mercy")
    local now = GetCurrTime()
    s.heals = s.heals or {}
    table.insert(s.heals, now)
    while s.heals[1] and now - s.heals[1] > f.window do
        table.remove(s.heals, 1)
    end
    if #s.heals < f.every then
        return
    end
    s.heals = {}
    local guid = h.receiver_guid
    local amount = math.max(1, math.floor(f.heal[tm] * (gear(healer).mult.mercy or 1) + 0.5))
    later(healer, function(player)
        local map = player:GetMap()
        local target = map and map:GetWorldObject(guid)
        if player:IsAlive() and target and target:IsAlive() then
            player:CastCustomSpell(target, SPELL.mercy, true, amount)
        end
    end)
end

-- Kills ---------------------------------------------------------------------------------------

local function grey_level(level)
    if level <= 5 then
        return 0
    elseif level <= 39 then
        return level - 5 - math.floor(level / 10)
    elseif level <= 59 then
        return level - 1 - math.floor(level / 5)
    end
    return level - 9
end

local function pursue(killer)
    local tw = killer and tier(killer, "widow")
    if not tw then
        return
    end
    local f = FAMILY.widow
    later(killer, function(player)
        if player:IsAlive() then
            apply(player, player, SPELL.widow, f.speed[tw], f.duration[tw])
        end
    end)
end

-- Upkeep: Heavy Crown's slow and Crownbreaker's count, every second -----------------------------

local function upkeep_player(player)
    local g = gear(player)
    local alive = player:IsAlive()
    -- Heavy Crown: the slow stays while it is worn, at the tier worn.
    local tc = g.best.crown
    local s = state(player, "crown")
    if tc and alive then
        if not player:HasAura(SPELL.crown) or s.applied ~= tc then
            if apply(player, player, SPELL.crown, -FAMILY.crown.slow[tc]) then
                s.applied = tc
            end
        end
    elseif player:HasAura(SPELL.crown) then
        player:RemoveAura(SPELL.crown)
        s.applied = nil
    end
    -- Crownbreaker: hostile living units within 10 yd that are in combat with the wearer.
    local f = FAMILY.crowd
    local c = state(player, "crowd")
    local active = false
    if g.best.crowd and alive and player:IsInCombat() then
        local count = 0
        for _, unit in ipairs(player:GetUnfriendlyUnitsInRange(f.range) or {}) do
            if unit:IsAlive() and unit:IsInCombat() then
                -- A hostile player in combat counts; a creature must have the wearer on its threat list.
                if unit:ToPlayer() or unit:GetThreat(player) > 0 then
                    count = count + 1
                    if count >= f.count then
                        break
                    end
                end
            end
        end
        active = count >= f.count
    end
    c.active = active
    if active and not player:HasAura(SPELL.crowd) then
        apply(player, player, SPELL.crowd)
    elseif not active and player:HasAura(SPELL.crowd) then
        player:RemoveAura(SPELL.crowd)
    end
end

local function upkeep()
    for _, player in ipairs(GetPlayersInWorld() or {}) do
        if gate(player) or player:HasAura(SPELL.crown) or player:HasAura(SPELL.crowd) then
            local ok, err = pcall(upkeep_player, player)
            if not ok then
                log("upkeep failed: " .. tostring(err))
            end
        end
    end
end

-- Rows and registration -----------------------------------------------------------------------

local function ensure()
    if type(RW_COMBAT) ~= "table" or type(RW_COMBAT.modify_heal) ~= "function" then
        log("not live: the combat hub (rustwrath_combat_hub.lua) is not loaded")
        return
    end
    if type(RW_ENCHANT_ROWS) ~= "table" then
        log("not live: rustwrath_enchant_rows.lua is not loaded")
        return
    end
    local spells_made, why = RW_ENCHANT_ROWS.ensure_spells(SPELLS, SPELL_FIRST, SPELL_LAST)
    if not spells_made then
        log("not live: " .. tostring(why) .. "; pool unchanged")
        return
    end
    local enchants_made, pooled = RW_ENCHANT_ROWS.ensure_enchants(FAMILIES, ENCHANT_FIRST, ENCHANT_LAST)
    if not enchants_made then
        log("not live: " .. tostring(pooled))
        return
    end
    local early_made, early_pooled = RW_ENCHANT_ROWS.ensure_enchants(EARLY, EARLY_FIRST, EARLY_LAST)
    if early_made then
        log(string.format("early rows %d-%d: %d created, %d added to the pool", EARLY_FIRST, EARLY_LAST,
            early_made, early_pooled))
    else
        log("early rows not live: " .. tostring(early_pooled))
    end
    if type(RW_ENCHANT_ROWS.display) == "function" then
        -- Stock SpellVisual ids: Hammer of Justice 322, Flash of Light 6623, Rejuvenation 32.
        RW_ENCHANT_ROWS.display({
            { id = SPELL.iron_hit, name = "Iron Memory", icon = "Ability_Warrior_Sunder", school = PHYSICAL, visual = 322 },
            { id = SPELL.mercy, name = "Kindled Mercy", icon = "Spell_Holy_FlashHeal", school = HOLY, visual = 6623 },
            { id = SPELL.scabbard, name = "Scabbard's Promise", icon = "Spell_Nature_Rejuvenation", school = HOLY,
                visual = 32 },
            { id = SPELL.mirror, name = "Mirror of the Storm", icon = "Spell_Holy_HolyBolt", school = HOLY, visual = 6623 },
            { id = SPELL.oath_hit, name = "Paired Oath", icon = "Spell_Holy_HolyBolt", school = HOLY, visual = 6623 },
            { id = SPELL.oath_heal, name = "Paired Oath", icon = "Spell_Holy_FlashHeal", school = HOLY, visual = 32 },
        })
    end
    RW_COMBAT.modify({ owner = "enchants", name = "armor dealt", stage = "percent_bonus", priority = 30,
        gate = gate, fn = dealt_bonus })
    RW_COMBAT.modify({ owner = "enchants", name = "armor taken", stage = "percent_penalty", priority = 30,
        side = "taken", gate = gate, fn = taken_penalty })
    RW_COMBAT.on_hit({ owner = "enchants", name = "armor dealt", gate = gate, fn = on_dealt })
    RW_COMBAT.on_hit({ owner = "enchants", name = "armor taken", side = "taken", gate = gate, fn = on_taken })
    RW_COMBAT.modify_heal({ owner = "enchants", name = "giant's last breath", gate = gate, fn = heal_received })
    RW_COMBAT.on_heal({ owner = "enchants", name = "kindled mercy", gate = gate, fn = on_heal })
    CreateLuaEvent(upkeep, UPKEEP_MS, 0)
    log(string.format("T6/T7 armour and paired enchants live: spells %d-%d (%d created), enchants %d-%d"
        .. " (%d created), %d added to the pool", SPELL_FIRST, SPELL_LAST, spells_made, ENCHANT_FIRST,
        ENCHANT_LAST, enchants_made, pooled))
end

RegisterPlayerEvent(PLAYER_EVENT_ON_LOGOUT, function(_, player) reset(player) end)
RegisterPlayerEvent(PLAYER_EVENT_ON_KILLED_BY_CREATURE, function(_, _, player) reset(player) end)
RegisterPlayerEvent(PLAYER_EVENT_ON_KILL_PLAYER, function(_, killer, killed)
    reset(killed)
    if killer and killed and killer:GetGUIDLow() ~= killed:GetGUIDLow() then
        pursue(killer)
    end
end)
RegisterPlayerEvent(PLAYER_EVENT_ON_KILL_CREATURE, function(_, killer, killed)
    if not killer or not killed then
        return
    end
    local kind = killed:GetCreatureType()
    if kind == CREATURE_TYPE_CRITTER or kind == CREATURE_TYPE_TOTEM then
        return
    end
    if killed:GetLevel() > grey_level(killer:GetLevel()) then
        pursue(killer)
    end
end)
-- Equipping forces the next read of the gear (and resets the families if the enchants changed).
RegisterPlayerEvent(PLAYER_EVENT_ON_EQUIP, function(_, player)
    local g = player and GEAR[player:GetGUIDLow()]
    if g then
        g.at = -REFRESH_MS
    end
end)

CreateLuaEvent(ensure, 1000, 1)
