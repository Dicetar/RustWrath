--[[
RustWrath Souls combat: dodging and guarding enemy projectiles, the server half, as ALE Lua.
Design: docs/architecture/souls-projectile-defence.md. Needs rustwrath_souls.lua (its
RUSTWRATH_SOULS.is_on says who plays in Souls mode); install both into `lua_scripts`.

A creature's single-target spell, arrow or throw that lands on a Souls player is held: its damage
is zeroed as it lands and kept, and the player's client, which flew the bolt and judged it at the
same moment, answers on the Souls channel (addon prefix RWSOULS, a whisper to oneself):

Client -> server
  BOLT <caster guid> <spell id> <hit|guard|dodge|miss>
Server -> client
  BOLTS <steer yd/s> <homing spell ids, comma-separated>   on every MODE 1

A hit deals the kept damage, a guard a cut of it, a dodge or a miss nothing, and also strips the
auras the spell left from that caster (its slow, stun or damage over time). With no answer
within BOLT_GRACE_MS the hit lands, so a lost message never makes anyone immune. Holds match by
caster and spell name, oldest first: ALE's SpellInfo has no id getter.

ESTIMATE values are marked; tune them in play.
]]

local PREFIX = "RWSOULS"
local CHAT_MSG_WHISPER = 7
local ADDON_EVENT_ON_MESSAGE = 30
local ALE_EVENT_ON_LUA_STATE_CLOSE = 16
local PLAYER_EVENT_ON_LOGOUT = 4
local ALL_CREATURE_EVENT_ON_MODIFY_SPELL_DAMAGE_TAKEN = 11
local UNIT_FIELD_RESISTANCES = 6 + 0x5D  -- the first is armour
local SLOT_OFFHAND = 16
local ITEM_CLASS_ARMOR = 4
local ARMOR_SUBCLASS_SHIELD = 6

local TICK_MS = 100
local BOLT_GRACE_MS = 600            -- ESTIMATE: wait this long for the client's verdict
-- ESTIMATE: a straight bolt's aim drifts toward its target this fast. 1.5 until 2026-12-06: the
-- owner found the seeking a bit much, so it is halved and the client leads the target instead.
local BOLT_STEER_YARDS = 0.75
local BOLT_GUARD_SHIELD = 0.30       -- ESTIMATE: a spell bolt on a raised shield lets this share through...
local BOLT_GUARD_WEAPON = 0.60       -- ...and on a weapon guard this share
local BOLT_MAX_HELD = 24             -- per player; past this the oldest hold lands at once
local BOLT_DAMAGE = 1.5              -- owner 2026-12-09: a creature's projectile on a Souls player hits this much harder
local BOLT_LATE_MS = 3000            -- a verdict this late after its hold's timeout is ignored
local TRACE = true

-- Spells that home whatever their school, `[id] = true` (arcane spells and spells with no
-- projectile home anyway). Edit and save: clients get the list on their next MODE keepalive.
local BOLT_HOMING = {
}

-- Per player guid string, the hits held for a verdict:
-- { caster, caster_guid, victim_guid, name, damage, school, at }.
local holds = {}
local names = {}

local function key(guid)
    return tostring(guid)
end

local function send(player, text)
    player:SendAddonMessage(PREFIX, text, CHAT_MSG_WHISPER, player)
end

local function split(text)
    local out = {}
    for part in string.gmatch(text or "", "[^\t]+") do
        out[#out + 1] = part
    end
    return out
end

local function trace(...)
    if TRACE then
        PrintInfo("[souls bolts] " .. string.format(...))
    end
end

local function souls_on(player)
    return RUSTWRATH_SOULS ~= nil and RUSTWRATH_SOULS.is_on(player)
end

local function bolts_text()
    local ids = {}
    for id in pairs(BOLT_HOMING) do
        ids[#ids + 1] = tostring(id)
    end
    table.sort(ids)
    return string.format("BOLTS\t%.2f\t%s", BOLT_STEER_YARDS, table.concat(ids, ","))
end

local function spell_name(id)
    local name = names[id]
    if name == nil then
        local info = GetSpellInfo(id)
        name = info and info:GetName() or false
        names[id] = name
    end
    return name or nil
end

-- The lowest school in a mask, as the index DealDamage takes (1 physical -> 0 ... 64 arcane -> 6).
local function school_index(mask)
    for i = 0, 6 do
        if mask % (2 ^ (i + 1)) >= 2 ^ i then
            return i
        end
    end
    return 0
end

local function has_shield(player)
    local item = player:GetEquippedItemBySlot(SLOT_OFFHAND)
    return item ~= nil and item:GetClass() == ITEM_CLASS_ARMOR and item:GetSubClass() == ARMOR_SUBCLASS_SHIELD
end

-- What a guard lets through: a physical bolt (an arrow, a throw) is guarded like a melee blow
-- (rustwrath_souls.lua's resolve_strike), a spell bolt by the shares above, its riders landing.
local function guarded(player, damage, school)
    if school == 0 then
        local stamina = player:GetStat(2) or 0
        local armour = player:GetUInt32Value(UNIT_FIELD_RESISTANCES) or 0
        local taken
        if has_shield(player) then
            taken = 0.55 * 120 / (120 + stamina) + 0.20 * 3000 / (3000 + armour)
            taken = math.max(0.10, math.min(0.60, taken))
        else
            taken = math.max(0.35, math.min(0.80, 0.80 * 120 / (120 + stamina)))
        end
        return damage * taken
    end
    return damage * (has_shield(player) and BOLT_GUARD_SHIELD or BOLT_GUARD_WEAPON)
end

-- Deal a held hit: all of it on a hit, a cut on a guard; the auras it put on stay as they landed.
-- The school form of DealDamage runs armour (physical) and absorb/resist once (the hold took the
-- damage before AzerothCore's own); its spell form would ignore the amount. The critical roll,
-- which comes after the hook, is lost.
local function land(player, hold, outcome)
    local damage = hold.damage
    if outcome == "guard" then
        damage = guarded(player, damage, hold.school)
    end
    damage = math.floor(damage + 0.5)
    local creature = player:GetMap():GetWorldObject(hold.caster_guid)
    if not creature or not player:IsAlive() then
        return
    end
    -- Sent even at zero on a guard, so the client's guard pays its stamina for the bolt.
    if damage > 0 or outcome == "guard" then
        creature:DealDamage(player, damage, false, hold.school)
    end
end

-- A dodged or missed spell leaves nothing: its aura from that caster goes. (ALE's GetAura takes
-- no caster: with two casters of one spell on the player, the other's may be the one found.)
local function strip(player, caster_key, id)
    local aura = id and player:GetAura(id)
    if aura and key(aura:GetCasterGUID()) == caster_key then
        aura:Remove()
    end
end

-- The same, a moment later: never from inside the spell's own hit.
local function strip_soon(player, caster_key, id)
    local guid = player:GetGUID()
    CreateLuaEvent(function()
        local p = GetPlayerByGUID(guid)
        if p then
            strip(p, caster_key, id)
        end
    end, 1, 1)
end

-- Verdicts that came before their hold (the server lands a near bolt up to a few hundred ms after
-- the client's moment: AzerothCore floors the flight at 5 yards), and holds that landed on the
-- timeout, whose late verdicts must not strip a hit already dealt. Both per player key:
-- { caster, name, outcome, id, at }.
local early = {}
local timed_out = {}

local function take(list, caster, name)
    for i, entry in ipairs(list or {}) do
        if entry.caster == caster and entry.name == name then
            return table.remove(list, i)
        end
    end
end

-- Drop entries older than `age` ms.
local function expire(lists, now, age)
    for k, list in pairs(lists) do
        local i = 1
        while i <= #list do
            if now - list[i].at >= age then
                table.remove(list, i)
            else
                i = i + 1
            end
        end
        if #list == 0 then
            lists[k] = nil
        end
    end
end

local function on_spell_damage(event, creature, target, damage, spell_info)
    if not creature or not target or not spell_info or not damage or damage <= 0 then
        return
    end
    if not target:IsPlayer() or not souls_on(target) then
        return
    end
    if spell_info:IsAffectingArea() or spell_info:IsPositive() then
        return
    end
    damage = damage * BOLT_DAMAGE
    local k = key(target:GetGUID())
    local caster = key(creature:GetGUID())
    -- The verdict came first: apply it now, inside the stock hit (which keeps its critical roll).
    local verdict = take(early[k], caster, spell_info:GetName())
    if verdict then
        trace("%s from %s on %s: %s (verdict first)", verdict.name, caster, k, verdict.outcome)
        if verdict.outcome == "hit" then
            return math.floor(damage + 0.5)
        elseif verdict.outcome == "guard" then
            return math.floor(guarded(target, damage, school_index(spell_info:GetSchoolMask() or 1)) + 0.5)
        end
        strip_soon(target, caster, verdict.id)
        return 0
    end
    local list = holds[k]
    if not list then
        list = {}
        holds[k] = list
    end
    if #list >= BOLT_MAX_HELD then
        land(target, table.remove(list, 1), "hit")
    end
    local hold = {
        caster = key(creature:GetGUID()),
        caster_guid = creature:GetGUID(),
        victim_guid = target:GetGUID(),
        name = spell_info:GetName(),
        damage = damage,
        school = school_index(spell_info:GetSchoolMask() or 1),
        at = GetCurrTime(),
    }
    list[#list + 1] = hold
    trace("%s from %s on %s held: %d", hold.name, hold.caster, k, damage)
    return 0
end

local function on_verdict(player, fields)
    local k = key(player:GetGUID())
    local caster, id, outcome = fields[2], tonumber(fields[3]), fields[4]
    if outcome ~= "hit" and outcome ~= "guard" and outcome ~= "dodge" and outcome ~= "miss" then
        return
    end
    local name = id and spell_name(id)
    for i, hold in ipairs(holds[k] or {}) do
        if hold.caster == caster and hold.name == name then
            table.remove(holds[k], i)
            trace("%s from %s on %s: %s", name, caster, k, outcome)
            if outcome == "hit" or outcome == "guard" then
                land(player, hold, outcome)
            else
                strip(player, caster, id)
            end
            return
        end
    end
    -- A hold that already landed on the timeout: too late, the hit stands.
    if take(timed_out[k], caster, name) then
        trace("%s from %s on %s: %s came after the timeout", tostring(name), caster, k, outcome)
        return
    end
    -- No hold yet: the bolt lands here a little later (kept for it), or it is a spell with no
    -- direct damage (a pure slow, a damage over time), whose aura a dodge takes away now. An area
    -- spell is never the client's to judge.
    local info = id and GetSpellInfo(id)
    if not name or not info or info:IsAffectingArea() or info:IsPositive() then
        return
    end
    early[k] = early[k] or {}
    table.insert(early[k], { caster = caster, name = name, outcome = outcome, id = id, at = GetCurrTime() })
    if outcome == "dodge" or outcome == "miss" then
        strip(player, caster, id)
    end
end

-- Every hold of a player lands as a hit: on leaving Souls mode, logout or a reload.
local function land_all(player, k)
    local list = holds[k]
    holds[k] = nil
    early[k] = nil
    timed_out[k] = nil
    if player and list then
        for _, hold in ipairs(list) do
            land(player, hold, "hit")
        end
    end
end

local function on_addon(event, sender, msg_type, prefix, msg, target)
    if prefix ~= PREFIX or msg_type ~= CHAT_MSG_WHISPER or not target
        or key(target:GetGUID()) ~= key(sender:GetGUID()) then
        return
    end
    local fields = split(msg)
    local verb = fields[1]
    if verb == "BOLT" then
        if souls_on(sender) then
            on_verdict(sender, fields)
        end
    elseif verb == "MODE" then
        if fields[2] == "1" then
            send(sender, bolts_text())
        else
            land_all(sender, key(sender:GetGUID()))
        end
    end
end

local function tick()
    local now = GetCurrTime()
    for k, list in pairs(holds) do
        local i = 1
        while i <= #list do
            local hold = list[i]
            if now - hold.at >= BOLT_GRACE_MS then
                table.remove(list, i)
                local player = GetPlayerByGUID(hold.victim_guid)
                if player then
                    trace("%s from %s on %s: no verdict, a hit", hold.name, hold.caster, k)
                    land(player, hold, "hit")
                end
                timed_out[k] = timed_out[k] or {}
                table.insert(timed_out[k], { caster = hold.caster, name = hold.name, at = now })
            else
                i = i + 1
            end
        end
        if #list == 0 then
            holds[k] = nil
        end
    end
    expire(early, now, BOLT_GRACE_MS)
    expire(timed_out, now, BOLT_LATE_MS)
end

local function on_logout(event, player)
    land_all(player, key(player:GetGUID()))
end

local function on_close()
    for k, list in pairs(holds) do
        local player = list[1] and GetPlayerByGUID(list[1].victim_guid)
        land_all(player, k)
    end
end

RegisterAllCreatureEvent(ALL_CREATURE_EVENT_ON_MODIFY_SPELL_DAMAGE_TAKEN, on_spell_damage)
RegisterServerEvent(ADDON_EVENT_ON_MESSAGE, on_addon)
RegisterServerEvent(ALE_EVENT_ON_LUA_STATE_CLOSE, on_close)
RegisterPlayerEvent(PLAYER_EVENT_ON_LOGOUT, on_logout)
CreateLuaEvent(tick, TICK_MS, 0)
