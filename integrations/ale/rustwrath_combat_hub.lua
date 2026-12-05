--[[
RustWrath: the combat hub. ALE (Eluna) Lua, live: no core rebuild, no restart.

Design: `docs/architecture/souls-strike-delivery-and-damage-hub.md` part 2. ALE hands each
handler's returned damage to the next one in registration order, so scripts that rewrite the same
damage depend on load order. The hub runs its modifiers in fixed stages instead, and tells scripts
which hits and heals actually landed, with which weapon.

What the hub owns (2026-12-05, built for the T6/T7 enchants):
- Direct damage as it is calculated, from a player or a creature attacker:
  player attacker: event 69 (a white melee swing, before armour) and event 70 (a spell hit, after
  class mitigation; Souls swings are spell 857600);
  creature attacker hitting a player: ALL_CREATURE events 10 (melee) and 11 (spell).
  Each becomes one context and runs through the stages.
- Landed hits: event 72 (Unit::DealDamage, the final amount) confirms a player attacker's context;
  ALL_CREATURE event 7 (OnDamage, also inside DealDamage) confirms a creature's, because ALE never
  dispatches ALL_CREATURE event 13 (its DealDamage hook only calls the per-entry creature event).
  The hub then calls the `on_hit` listeners.
- Heals: event 71 (the heal as calculated: ALE passes the RECEIVER as its player argument, because
  the core calls the hook with healer and target swapped) runs the heal modifiers; event 65 (the
  effective heal, after health rose) confirms it and calls the `on_heal` listeners.
Damage over time is not covered (no direct hit). Souls and alchemy keep their own registrations
until each moves here (the design's migration rule); the hub's handlers are one link of ALE's
chain for those events, in load order like any other.

API (global `RW_COMBAT`):
  RW_COMBAT.modify({ owner = "enchants", name = "...", stage = "percent_bonus", priority = 20,
      side = "dealt",                           -- "dealt" (default): the attacker is the player;
                                                -- "taken": the victim is the player
      gate = function(player) return ... end,   -- optional, cheap: skip players it cannot affect
      fn = function(ctx) return ctx.amount * 1.10 end })   -- a new amount, or nil for no change
  RW_COMBAT.on_hit({ owner, name, side, gate, fn = function(ctx) ... end })
  RW_COMBAT.modify_heal({ owner, name, priority, gate, fn = function(h) return h.amount * 0.9 end })
      -- the gate and the player are the heal's receiver
  RW_COMBAT.on_heal({ owner, name, gate, fn = function(h) ... end })   -- the gate is the healer
Stages run in this order: base, flat, percent_bonus, percent_penalty, caps. Within a stage,
modifiers run by priority, then owner, never by load order. `on_hit` and `on_heal` run before
health changes: they must not deal damage or heal themselves. `RW_COMBAT.defer(ctx, fn, on)` runs
fn(self, other) in the next update of the attacker (on = "attacker", the default) or of the victim
(on = "victim"), where that is safe; `other` is found again by GUID and may be nil.

The damage context:
  attacker (Unit), victim (Unit), attacker_player / victim_player (Player or nil), victim_guid,
  attacker_guid, amount (number), event (69, 70, 10 or 11), spell (the id of a Souls strike or an
  enchant effect spell; 0 for a white swing or any other spell, as ALE gives no spell id),
  school (mask), class ("melee", "ranged", "magic" or "enchant"), souls_swing (spell 857600 or
  857601), hand ("main", "off" or nil when it cannot be known; player attackers only),
  victim_health_pct (before this hit), final (on_hit only: the damage dealt).
`hand` for a white swing: the main hand unless the player wields an off-hand weapon; while dual
wielding ALE does not say which hand swung, so it is nil. A physical, non-ranged spell counts as
a melee weapon hit with the main hand, or the off hand when the spell requires the off-hand weapon.
Class "enchant": the enchants' own effect spells (860000-860099). Enchant scripts ignore them, so
an enchant never triggers or boosts another (no recursion between two players' enchants).

The heal context: healer (Unit), receiver (Unit), receiver_guid, amount (modifiers) or gain
(on_heal: the health actually restored), spell (id or nil), direct (true for a spell that heals
directly and has no heal-over-time aura; false for those; nil when not known, which is when the
receiver is not a player).
]]

local H = {}
RW_COMBAT = H

local STAGES = { "base", "flat", "percent_bonus", "percent_penalty", "caps" }
local STAGE_RANK = {}
for i, name in ipairs(STAGES) do
    STAGE_RANK[name] = i
end

local PLAYER_EVENT_ON_HEAL = 65
local PLAYER_EVENT_ON_MODIFY_MELEE_DAMAGE = 69
local PLAYER_EVENT_ON_MODIFY_SPELL_DAMAGE_TAKEN = 70
local PLAYER_EVENT_ON_MODIFY_HEAL_RECEIVED = 71
local PLAYER_EVENT_ON_DEAL_DAMAGE = 72
local ALL_CREATURE_EVENT_ON_DAMAGE = 7
local ALL_CREATURE_EVENT_ON_MODIFY_MELEE_DAMAGE = 10
local ALL_CREATURE_EVENT_ON_MODIFY_SPELL_DAMAGE_TAKEN = 11
local DIRECT_DAMAGE, SPELL_DIRECT_DAMAGE = 0, 1
local SOULS_MAIN, SOULS_OFF = 857600, 857601
local ENCHANT_SPELL_FIRST, ENCHANT_SPELL_LAST = 860000, 860099
local SLOT_OFFHAND = 16
local ITEM_CLASS_WEAPON = 2
local SCHOOL_MASK_NORMAL = 1
local ATTR3_REQUIRES_OFFHAND = 0x01000000
local SPELL_EFFECT_HEAL, SPELL_EFFECT_HEAL_PCT = 10, 136
local SPELL_AURA_PERIODIC_HEAL = 8
local CONFIRM_MS = 5 -- the calculation and DealDamage share one call stack

local MODIFIERS, LISTENERS, HEAL_MODIFIERS, HEAL_LISTENERS = {}, {}, {}, {}
local FAILED = {}

local function log(text)
    PrintInfo("[rustwrath_combat_hub] " .. text)
end

-- ALE's SpellInfo has no id getter, but its tostring is "SpellInfo: <address>" and a spell's
-- SpellInfo lives as long as the server (rw_native only adds spells, never replaces one). So the
-- hub knows the ids it acts on (the Souls strikes, the enchants' effect spells) by address; any
-- other spell is 0. A spell rw_native loads later is learnt on a miss, at most every
-- KNOWN_REFRESH_MS.
local KNOWN_REFRESH_MS = 5000
local KNOWN, known_at = {}, nil

local function learn_spell_ids()
    local known = {}
    local function add(id)
        local info = GetSpellInfo(id)
        if info then
            known[tostring(info)] = id
        end
    end
    add(SOULS_MAIN)
    add(SOULS_OFF)
    for id = ENCHANT_SPELL_FIRST, ENCHANT_SPELL_LAST do
        add(id)
    end
    KNOWN, known_at = known, GetCurrTime()
end

local function spell_id(spell_info)
    local address = tostring(spell_info)
    local id = KNOWN[address]
    if id == nil then
        local now = GetCurrTime()
        if not known_at or now < known_at or now - known_at >= KNOWN_REFRESH_MS then
            learn_spell_ids()
            id = KNOWN[address]
        end
    end
    return id or 0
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

-- Adds an entry, replacing the same owner + name (a script that reloads replaces its own).
local function register(list, spec, rank, what)
    assert(type(spec.fn) == "function", "RW_COMBAT." .. what .. ": fn is required")
    local side = spec.side or "dealt"
    assert(side == "dealt" or side == "taken", "RW_COMBAT." .. what .. ": unknown side " .. tostring(side))
    local entry = { owner = tostring(spec.owner or "?"), name = tostring(spec.name or ""), rank = rank,
        priority = spec.priority or 50, side = side, gate = spec.gate, fn = spec.fn }
    for i = #list, 1, -1 do
        if list[i].owner == entry.owner and list[i].name == entry.name then
            table.remove(list, i)
        end
    end
    table.insert(list, entry)
    table.sort(list, by_order)
end

function H.modify(spec)
    local stage = spec.stage or "flat"
    assert(STAGE_RANK[stage], "RW_COMBAT.modify: unknown stage " .. tostring(stage))
    register(MODIFIERS, spec, STAGE_RANK[stage], "modify")
end

-- A landed-hit listener (the design's "after" stage).
function H.on_hit(spec)
    register(LISTENERS, spec, 0, "on_hit")
end

function H.modify_heal(spec)
    register(HEAL_MODIFIERS, { owner = spec.owner, name = spec.name, priority = spec.priority,
        gate = spec.gate, fn = spec.fn }, 0, "modify_heal")
end

function H.on_heal(spec)
    register(HEAL_LISTENERS, { owner = spec.owner, name = spec.name, priority = spec.priority,
        gate = spec.gate, fn = spec.fn }, 0, "on_heal")
end

-- Runs fn(self, other) in the next update of the attacker (default) or the victim, out of
-- DealDamage and the damage calculation. The other side is found again by GUID (nil if gone).
function H.defer(ctx, fn, on)
    local unit, other_guid
    if on == "victim" then
        unit, other_guid = ctx.victim, ctx.attacker_guid
    else
        unit, other_guid = ctx.attacker, ctx.victim_guid
    end
    unit:RegisterEvent(function(_, _, _, self)
        if not self or not self:IsInWorld() then
            return
        end
        local map = self:GetMap()
        local other = map and other_guid and map:GetWorldObject(other_guid)
        local ok, err = pcall(fn, self, other)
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

-- The player an entry is about for this context (nil: the entry does not apply).
local function subject(entry, ctx)
    if entry.side == "taken" then
        return ctx.victim_player
    end
    return ctx.attacker_player
end

local function admits(entry, player)
    return player ~= nil and (not entry.gate or entry.gate(player))
end

-- Whether any entry of the list could apply to these players.
local function wanted(list, attacker_player, victim_player)
    for _, entry in ipairs(list) do
        if admits(entry, entry.side == "taken" and victim_player or attacker_player) then
            return true
        end
    end
    return false
end

local function offhand_weapon(player)
    local item = player:GetEquippedItemBySlot(SLOT_OFFHAND)
    return item and item:GetClass() == ITEM_CLASS_WEAPON
end

-- Pending contexts: player attackers by attacker GUID (event 72), creature attackers by the victim
-- player's GUID (ALL_CREATURE event 7).
local PENDING, PENDING_TAKEN = {}, {}

local function run(ctx)
    local amount = ctx.amount
    for _, entry in ipairs(MODIFIERS) do
        if admits(entry, subject(entry, ctx)) then
            local result = call(entry, ctx)
            if type(result) == "number" and result == result then
                ctx.amount = math.max(0, result)
            end
        end
    end
    if wanted(LISTENERS, ctx.attacker_player, ctx.victim_player) then
        ctx.at = GetCurrTime()
        if ctx.attacker_player then
            PENDING[ctx.attacker_player:GetGUIDLow()] = ctx
        else
            PENDING_TAKEN[ctx.victim_player:GetGUIDLow()] = ctx
        end
    end
    if ctx.amount ~= amount then
        return math.floor(ctx.amount + 0.5)
    end
end

local function classify(ctx, spell_info, player)
    if not spell_info then
        ctx.spell, ctx.school, ctx.class = 0, SCHOOL_MASK_NORMAL, "melee"
        if player then
            ctx.hand = (not offhand_weapon(player)) and "main" or nil
        end
        return
    end
    local id = spell_id(spell_info)
    ctx.spell, ctx.school = id, spell_info:GetSchoolMask()
    if id >= ENCHANT_SPELL_FIRST and id <= ENCHANT_SPELL_LAST then
        ctx.class = "enchant"
    elseif id == SOULS_MAIN or id == SOULS_OFF then
        ctx.class, ctx.souls_swing = "melee", true
        ctx.hand = id == SOULS_OFF and "off" or "main"
    elseif spell_info:IsRangedWeaponSpell() then
        ctx.class = "ranged"
    elseif ctx.school == SCHOOL_MASK_NORMAL then
        ctx.class = "melee"
        if player then
            ctx.hand = spell_info:HasAttribute(3, ATTR3_REQUIRES_OFFHAND) and "off" or "main"
        end
    else
        ctx.class = "magic"
    end
end

local function context(attacker, attacker_player, victim, victim_player, amount, event, spell_info)
    local ctx = { attacker = attacker, attacker_player = attacker_player, victim = victim,
        victim_player = victim_player, victim_guid = victim:GetGUID(), attacker_guid = attacker:GetGUID(),
        amount = amount, event = event, victim_health_pct = victim:GetHealthPct() }
    classify(ctx, spell_info, attacker_player)
    return ctx
end

local function listen(ctx, damage)
    ctx.final = damage
    for _, entry in ipairs(LISTENERS) do
        if admits(entry, subject(entry, ctx)) then
            call(entry, ctx)
        end
    end
end

-- Player attackers ----------------------------------------------------------------------------

local function player_hit(player, victim, damage, event, spell_info)
    if not player or not victim or damage <= 0 then
        return
    end
    local victim_player = victim:ToPlayer()
    if not (wanted(MODIFIERS, player, victim_player) or wanted(LISTENERS, player, victim_player)) then
        return
    end
    return run(context(player, player, victim, victim_player, damage, event, spell_info))
end

RegisterPlayerEvent(PLAYER_EVENT_ON_MODIFY_MELEE_DAMAGE, function(_, player, victim, damage)
    return player_hit(player, victim, damage, PLAYER_EVENT_ON_MODIFY_MELEE_DAMAGE)
end)

RegisterPlayerEvent(PLAYER_EVENT_ON_MODIFY_SPELL_DAMAGE_TAKEN, function(_, player, victim, damage, spell_info)
    if not spell_info then
        return
    end
    return player_hit(player, victim, damage, PLAYER_EVENT_ON_MODIFY_SPELL_DAMAGE_TAKEN, spell_info)
end)

RegisterPlayerEvent(PLAYER_EVENT_ON_DEAL_DAMAGE, function(_, player, victim, damage, damagetype)
    if not player then
        return
    end
    local low = player:GetGUIDLow()
    local ctx = PENDING[low]
    if not ctx or (damagetype ~= DIRECT_DAMAGE and damagetype ~= SPELL_DIRECT_DAMAGE) then
        return
    end
    PENDING[low] = nil
    if damage <= 0 or not victim or GetCurrTime() - ctx.at > CONFIRM_MS
        or tostring(victim:GetGUID()) ~= tostring(ctx.victim_guid) then
        return
    end
    -- ALE invalidates an event's objects when it returns: the context's are from the calculation
    -- event, so the listeners get this event's own.
    ctx.attacker, ctx.attacker_player = player, player
    ctx.victim, ctx.victim_player = victim, victim:ToPlayer()
    listen(ctx, damage)
end)

-- Creature attackers hitting players ----------------------------------------------------------

local function creature_hit(creature, victim, damage, event, spell_info)
    if not creature or not victim or damage <= 0 then
        return
    end
    local victim_player = victim:ToPlayer()
    if not victim_player
        or not (wanted(MODIFIERS, nil, victim_player) or wanted(LISTENERS, nil, victim_player)) then
        return
    end
    return run(context(creature, nil, victim, victim_player, damage, event, spell_info))
end

RegisterAllCreatureEvent(ALL_CREATURE_EVENT_ON_MODIFY_MELEE_DAMAGE, function(_, creature, victim, damage)
    return creature_hit(creature, victim, damage, ALL_CREATURE_EVENT_ON_MODIFY_MELEE_DAMAGE)
end)

RegisterAllCreatureEvent(ALL_CREATURE_EVENT_ON_MODIFY_SPELL_DAMAGE_TAKEN, function(_, creature, victim, damage, spell_info)
    if not spell_info then
        return
    end
    return creature_hit(creature, victim, damage, ALL_CREATURE_EVENT_ON_MODIFY_SPELL_DAMAGE_TAKEN, spell_info)
end)

RegisterAllCreatureEvent(ALL_CREATURE_EVENT_ON_DAMAGE, function(_, creature, victim, damage)
    local victim_player = victim and victim:ToPlayer()
    if not victim_player then
        return
    end
    local low = victim_player:GetGUIDLow()
    local ctx = PENDING_TAKEN[low]
    if not ctx then
        return
    end
    PENDING_TAKEN[low] = nil
    if damage <= 0 or not creature or GetCurrTime() - ctx.at > CONFIRM_MS
        or tostring(creature:GetGUID()) ~= tostring(ctx.attacker_guid) then
        return
    end
    ctx.attacker, ctx.victim, ctx.victim_player = creature, victim, victim_player
    listen(ctx, damage)
end)

-- Heals ---------------------------------------------------------------------------------------

local PENDING_HEAL = {}

local function heal_entries_for(list, player)
    for _, entry in ipairs(list) do
        if not entry.gate or entry.gate(player) then
            return true
        end
    end
    return false
end

local function is_direct(spell_info)
    return (spell_info:HasEffect(SPELL_EFFECT_HEAL) or spell_info:HasEffect(SPELL_EFFECT_HEAL_PCT))
        and not spell_info:HasAura(SPELL_AURA_PERIODIC_HEAL)
end

-- Event 71: player = the receiver, healer = the caster (see the header).
RegisterPlayerEvent(PLAYER_EVENT_ON_MODIFY_HEAL_RECEIVED, function(_, receiver, healer, heal, spell_info)
    if not receiver or not healer or heal <= 0 then
        return
    end
    local healer_player = healer:ToPlayer()
    if #HEAL_LISTENERS > 0 and healer_player and spell_info and heal_entries_for(HEAL_LISTENERS, healer_player) then
        PENDING_HEAL[receiver:GetGUIDLow()] = { healer_guid = tostring(healer:GetGUID()), at = GetCurrTime(),
            spell = spell_id(spell_info), direct = is_direct(spell_info) }
    end
    if #HEAL_MODIFIERS == 0 or not heal_entries_for(HEAL_MODIFIERS, receiver) then
        return
    end
    local h = { healer = healer, receiver = receiver, receiver_guid = receiver:GetGUID(), amount = heal }
    if spell_info then
        h.spell, h.direct = spell_id(spell_info), is_direct(spell_info)
    end
    for _, entry in ipairs(HEAL_MODIFIERS) do
        if not entry.gate or entry.gate(receiver) then
            local result = call(entry, h)
            if type(result) == "number" and result == result then
                h.amount = math.max(0, result)
            end
        end
    end
    if h.amount ~= heal then
        return math.floor(h.amount + 0.5)
    end
end)

-- Event 65: player = the healer, gain = the health actually restored.
RegisterPlayerEvent(PLAYER_EVENT_ON_HEAL, function(_, healer, receiver, gain)
    if not healer or not receiver or #HEAL_LISTENERS == 0 then
        return
    end
    local receiver_player = receiver:ToPlayer()
    local pending = receiver_player and PENDING_HEAL[receiver_player:GetGUIDLow()]
    if pending then
        PENDING_HEAL[receiver_player:GetGUIDLow()] = nil
        if GetCurrTime() - pending.at > CONFIRM_MS or pending.healer_guid ~= tostring(healer:GetGUID()) then
            pending = nil
        end
    end
    if not gain or gain <= 0 then
        return
    end
    local h = { healer = healer, receiver = receiver, receiver_guid = receiver:GetGUID(), gain = gain }
    if pending then
        h.spell, h.direct = pending.spell, pending.direct
    end
    if h.spell and h.spell >= ENCHANT_SPELL_FIRST and h.spell <= ENCHANT_SPELL_LAST then
        h.enchant = true
    end
    for _, entry in ipairs(HEAL_LISTENERS) do
        if not entry.gate or entry.gate(healer) then
            call(entry, h)
        end
    end
end)

log("loaded")
