--[[
RustWrath: the combat hub. ALE (Eluna) Lua, live: no core rebuild, no restart.

Design: `docs/architecture/souls-strike-delivery-and-damage-hub.md` part 2. ALE hands each
handler's returned damage to the next one in registration order, so scripts that rewrite the same
damage depend on load order. The hub runs its modifiers in fixed stages instead, and tells scripts
which hits actually landed and with which weapon.

What this first version owns (2026-12-05, built for the T6/T7 weapon enchants):
- Damage as it is calculated, for player attackers: event 69 (a white melee swing, before
  armour) and event 70 (a spell hit, after class mitigation; Souls swings are spell 857600).
  Each becomes one context and runs through the stages.
- Landed hits: event 72 (Unit::DealDamage, the final amount) confirms the context of the same
  attacker and victim from the same call stack, and the hub calls `on_hit` listeners with it.
Not yet: heals, creature attackers, damage taken. Souls and alchemy keep their own registrations
until each moves here (the design's migration rule); the hub's handlers are one link of ALE's
chain for those events, in load order like any other.

API (global `RW_COMBAT`):
  RW_COMBAT.modify({ owner = "enchants", stage = "percent_bonus", priority = 20,
      gate = function(player) return ... end,   -- optional, cheap: skip players it cannot affect
      fn = function(ctx) return ctx.amount * 1.10 end })   -- a new amount, or nil for no change
  RW_COMBAT.on_hit({ owner = "enchants", gate = ..., fn = function(ctx) ... end })
Stages run in this order: base, flat, percent_bonus, percent_penalty, caps. Within a stage,
modifiers run by priority, then owner, never by load order. `on_hit` runs after the damage is
final and before health drops: it must not deal damage or heal itself. `RW_COMBAT.defer(ctx, fn)`
runs fn(attacker, victim) in the attacker's next update, where that is safe.

The context:
  attacker (Player), victim (Unit), victim_guid, amount (number), event (69 or 70),
  spell (id, 0 for a white swing), school (mask), class ("melee", "ranged" or "magic"),
  souls_swing (spell 857600 or 857601), hand ("main", "off" or nil when it cannot be known),
  victim_health_pct (before this hit), final (on_hit only: the damage dealt).
`hand` for a white swing: the main hand unless the player wields an off-hand weapon; while dual
wielding ALE does not say which hand swung, so it is nil. A physical, non-ranged spell counts as
a melee weapon hit with the main hand, or the off hand when the spell requires the off-hand weapon.
]]

local H = {}
RW_COMBAT = H

local STAGES = { "base", "flat", "percent_bonus", "percent_penalty", "caps" }
local STAGE_RANK = {}
for i, name in ipairs(STAGES) do
    STAGE_RANK[name] = i
end

local PLAYER_EVENT_ON_MODIFY_MELEE_DAMAGE = 69
local PLAYER_EVENT_ON_MODIFY_SPELL_DAMAGE_TAKEN = 70
local PLAYER_EVENT_ON_DEAL_DAMAGE = 72
local DIRECT_DAMAGE, SPELL_DIRECT_DAMAGE = 0, 1
local SOULS_MAIN, SOULS_OFF = 857600, 857601
local SLOT_OFFHAND = 16
local ITEM_CLASS_WEAPON = 2
local SCHOOL_MASK_NORMAL = 1
local ATTR3_REQUIRES_OFFHAND = 0x01000000
local CONFIRM_MS = 5 -- the calculation and DealDamage share one call stack

local MODIFIERS, LISTENERS = {}, {}
local FAILED = {}

local function log(text)
    PrintInfo("[rustwrath_combat_hub] " .. text)
end

local function by_order(a, b)
    if a.rank ~= b.rank then
        return a.rank < b.rank
    end
    if a.priority ~= b.priority then
        return a.priority < b.priority
    end
    return a.owner < b.owner
end

-- Registers a damage modifier. A script that reloads replaces its own modifiers by owner + name.
function H.modify(spec)
    assert(type(spec.fn) == "function", "RW_COMBAT.modify: fn is required")
    local stage = spec.stage or "flat"
    assert(STAGE_RANK[stage], "RW_COMBAT.modify: unknown stage " .. tostring(stage))
    local entry = { owner = tostring(spec.owner or "?"), name = tostring(spec.name or ""), rank = STAGE_RANK[stage],
        priority = spec.priority or 50, gate = spec.gate, fn = spec.fn }
    for i = #MODIFIERS, 1, -1 do
        if MODIFIERS[i].owner == entry.owner and MODIFIERS[i].name == entry.name then
            table.remove(MODIFIERS, i)
        end
    end
    table.insert(MODIFIERS, entry)
    table.sort(MODIFIERS, by_order)
end

-- Registers a landed-hit listener (the design's "after" stage).
function H.on_hit(spec)
    assert(type(spec.fn) == "function", "RW_COMBAT.on_hit: fn is required")
    local entry = { owner = tostring(spec.owner or "?"), name = tostring(spec.name or ""), rank = 0,
        priority = spec.priority or 50, gate = spec.gate, fn = spec.fn }
    for i = #LISTENERS, 1, -1 do
        if LISTENERS[i].owner == entry.owner and LISTENERS[i].name == entry.name then
            table.remove(LISTENERS, i)
        end
    end
    table.insert(LISTENERS, entry)
    table.sort(LISTENERS, by_order)
end

-- Runs fn(attacker, victim) in the attacker's next update (out of DealDamage and the damage
-- calculation). The victim is found again by GUID; fn is skipped if either is gone.
function H.defer(ctx, fn)
    local guid = ctx.victim_guid
    ctx.attacker:RegisterEvent(function(_, _, _, attacker)
        if not attacker or not attacker:IsInWorld() then
            return
        end
        local map = attacker:GetMap()
        local victim = map and map:GetWorldObject(guid)
        local ok, err = pcall(fn, attacker, victim)
        if not ok then
            log("deferred action failed: " .. tostring(err))
        end
    end, 1, 1)
end

local function call(entry, ctx)
    local ok, result = pcall(entry.fn, ctx)
    if ok then
        return result
    end
    if not FAILED[entry] then
        FAILED[entry] = true
        log(string.format("%s %s failed: %s", entry.owner, entry.name, tostring(result)))
    end
end

local function gated(list, player)
    for _, entry in ipairs(list) do
        if not entry.gate or entry.gate(player) then
            return true
        end
    end
    return false
end

local function offhand_weapon(player)
    local item = player:GetEquippedItemBySlot(SLOT_OFFHAND)
    return item and item:GetClass() == ITEM_CLASS_WEAPON
end

-- Pending contexts by attacker GUID, confirmed by event 72.
local PENDING = {}

local function run(ctx)
    local amount = ctx.amount
    for _, entry in ipairs(MODIFIERS) do
        if not entry.gate or entry.gate(ctx.attacker) then
            local result = call(entry, ctx)
            if type(result) == "number" and result == result then
                ctx.amount = math.max(0, result)
            end
        end
    end
    if #LISTENERS > 0 then
        ctx.at = GetCurrTime()
        PENDING[ctx.attacker:GetGUIDLow()] = ctx
    end
    if ctx.amount ~= amount then
        return math.floor(ctx.amount + 0.5)
    end
end

local function context(player, victim, amount, event, spell_info)
    local ctx = { attacker = player, victim = victim, victim_guid = victim:GetGUID(), amount = amount,
        event = event, victim_health_pct = victim:GetHealthPct() }
    if not spell_info then
        ctx.spell, ctx.school, ctx.class = 0, SCHOOL_MASK_NORMAL, "melee"
        ctx.hand = (not offhand_weapon(player)) and "main" or nil
        return ctx
    end
    local id = spell_info:GetId()
    ctx.spell, ctx.school = id, spell_info:GetSchoolMask()
    if id == SOULS_MAIN or id == SOULS_OFF then
        ctx.class, ctx.souls_swing = "melee", true
        ctx.hand = id == SOULS_OFF and "off" or "main"
    elseif spell_info:IsRangedWeaponSpell() then
        ctx.class = "ranged"
    elseif ctx.school == SCHOOL_MASK_NORMAL then
        ctx.class = "melee"
        ctx.hand = spell_info:HasAttribute(3, ATTR3_REQUIRES_OFFHAND) and "off" or "main"
    else
        ctx.class = "magic"
    end
    return ctx
end

RegisterPlayerEvent(PLAYER_EVENT_ON_MODIFY_MELEE_DAMAGE, function(_, player, victim, damage)
    if not player or not victim or damage <= 0 or not (gated(MODIFIERS, player) or gated(LISTENERS, player)) then
        return
    end
    return run(context(player, victim, damage, 69))
end)

RegisterPlayerEvent(PLAYER_EVENT_ON_MODIFY_SPELL_DAMAGE_TAKEN, function(_, player, victim, damage, spell_info)
    if not player or not victim or not spell_info or damage <= 0
        or not (gated(MODIFIERS, player) or gated(LISTENERS, player)) then
        return
    end
    return run(context(player, victim, damage, 70, spell_info))
end)

RegisterPlayerEvent(PLAYER_EVENT_ON_DEAL_DAMAGE, function(_, player, victim, damage, damagetype)
    if not player then
        return
    end
    local low = player:GetGUIDLow()
    local ctx = PENDING[low]
    if not ctx then
        return
    end
    if damagetype ~= DIRECT_DAMAGE and damagetype ~= SPELL_DIRECT_DAMAGE then
        return
    end
    PENDING[low] = nil
    if damage <= 0 or not victim or GetCurrTime() - ctx.at > CONFIRM_MS
        or tostring(victim:GetGUID()) ~= tostring(ctx.victim_guid) then
        return
    end
    ctx.final = damage
    for _, entry in ipairs(LISTENERS) do
        if not entry.gate or entry.gate(player) then
            call(entry, ctx)
        end
    end
end)

log("loaded")
