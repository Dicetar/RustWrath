-- S01-04 hook examples against a mock ALE (no server): the call sites and return rules the note
-- documents, with the event ids from Hooks.h. Run hooks_test.py. The C++ is not exercised here
-- (no build in this ticket): the mock models what the note promises a script sees.
local PLAYER_ON_EMOTE = 23
local PLAYER_ON_LETHAL_DAMAGE = 74
local PLAYER_ON_ITEM_RECEIVED = 75
local ALL_CREATURE_ON_DEAL_DAMAGE = 13
local ALL_CREATURE_ON_SPELL_CAST = 14
local ALL_CREATURE_ON_LETHAL_DAMAGE = 15

local HANDLERS = { player = {}, creature = {} }
local function add(bag, event, fn)
    bag[event] = bag[event] or {}
    table.insert(bag[event], fn)
end
function RegisterPlayerEvent(event, fn) add(HANDLERS.player, event, fn) end
function RegisterAllCreatureEvent(event, fn) add(HANDLERS.creature, event, fn) end

local NOW = 1700000000
os.time = function() return NOW end
local function advance(seconds) NOW = NOW + seconds end

local GUID = 0
local function unit(kind, entry, health, maxHealth)
    GUID = GUID + 1
    local u = { kind = kind, entry = entry, health = health, maxHealth = maxHealth or health,
        guid = GUID, rows = {}, said = {} }
    function u:GetHealth() return self.health end
    function u:GetMaxHealth() return self.maxHealth end
    function u:GetEntry() return self.entry end
    function u:GetGUIDLow() return self.guid end
    function u:GetObjectType() return self.kind == "player" and "Player" or "Creature" end
    function u:SendUnitSay(text) table.insert(self.said, text) end
    function u:SendAddonMessage(prefix, message) table.insert(self.rows, prefix .. "\t" .. message) end
    return u
end

local function new_spell(entry)
    return { entry = entry, cancelled = false,
        GetEntry = function(self) return self.entry end }
end

-- Unit::DealDamage: the attacker-side hook first (chaining the damage), then the lethal intercept
-- just before the death branch, then health. Returns the damage applied.
local function deal_damage(victim, attacker, damage, damagetype, spellInfo)
    if victim.health == 0 then return 0 end
    if attacker and attacker.kind == "creature" then
        for _, fn in ipairs(HANDLERS.creature[ALL_CREATURE_ON_DEAL_DAMAGE] or {}) do
            local new = fn(attacker, victim, damage, damagetype)
            if type(new) == "number" then damage = new end
        end
    end
    if victim.health <= damage then
        local bag = victim.kind == "player" and HANDLERS.player[PLAYER_ON_LETHAL_DAMAGE]
            or HANDLERS.creature[ALL_CREATURE_ON_LETHAL_DAMAGE]
        for _, fn in ipairs(bag or {}) do
            local new = fn(victim, attacker, damage, damagetype, spellInfo)
            if type(new) == "number" then damage = new end
        end
    end
    if victim.health <= damage then
        victim.health = 0
    else
        victim.health = victim.health - damage
    end
    return damage
end

-- Spell::_cast: every handler sees the cast before any effect; false cancels it.
local function cast_spell(creature, s)
    for _, fn in ipairs(HANDLERS.creature[ALL_CREATURE_ON_SPELL_CAST] or {}) do
        if fn(creature, s) == false then
            s.cancelled = true
            return false
        end
    end
    return true
end

local function receive_item(player, item, count)
    for _, fn in ipairs(HANDLERS.player[PLAYER_ON_ITEM_RECEIVED] or {}) do fn(player, item, count) end
end

local function emote(player, emoteId)
    for _, fn in ipairs(HANDLERS.player[PLAYER_ON_EMOTE] or {}) do fn(player, emoteId) end
end

-- ==== the note's examples, as written there ====

-- Last Horizon (enchant family 20): the pre-health lethal hit leaves 1 health, 5 min ICD.
local LAST_HORIZON_COOLDOWN = 300
local lastHorizonReady = {}
local function lastHorizon(player, attacker, damage, damagetype, spellInfo)
    local guid = player:GetGUIDLow()
    if (lastHorizonReady[guid] or 0) > os.time() then
        return damage
    end
    lastHorizonReady[guid] = os.time() + LAST_HORIZON_COOLDOWN
    player:SendUnitSay("Last Horizon", 0)     -- the 20 %/35 % speed aura is cast here
    return player:GetHealth() - 1             -- keep the wearer at 1 health
end
RegisterPlayerEvent(PLAYER_ON_LETHAL_DAMAGE, lastHorizon)

-- A creature spell that must not land: return false before it executes.
local function refuseShout(creature, s)
    if creature:GetEntry() == 12345 and s:GetEntry() == 47476 then
        return false
    end
end
RegisterAllCreatureEvent(ALL_CREATURE_ON_SPELL_CAST, refuseShout)

-- An item arrived by trade/mail/guild bank (the client rows are mod-rustwrath's job).
local received = {}
local function onItemReceived(player, item, count)
    received[#received + 1] = item:GetGUIDLow() .. ":" .. count
    player:SendAddonMessage("RW", "item_received\t" .. item:GetGUIDLow() .. "\tcount=" .. count)
end
RegisterPlayerEvent(PLAYER_ON_ITEM_RECEIVED, onItemReceived)

-- Emotes: PLAYER_EVENT_ON_EMOTE now carries the animation for every text emote.
local cheers = 0
local function countCheers(player, emoteId)
    if emoteId == 21 then                     -- EMOTE_ONESHOT_CHEER
        cheers = cheers + 1
    end
end
RegisterPlayerEvent(PLAYER_ON_EMOTE, countCheers)

-- A creature hit can now be rewritten by the all-creature deal-damage hook.
local function halveGolemSwing(creature, target, damage, damagetype)
    if creature:GetEntry() == 700 then
        return math.floor(damage / 2)
    end
end
RegisterAllCreatureEvent(ALL_CREATURE_ON_DEAL_DAMAGE, halveGolemSwing)

-- ==== cases ====

local results = {}
local function case(name, fn)
    local ok, err = pcall(fn)
    table.insert(results, (ok and "PASS " or "FAIL ") .. name .. (ok and "" or (": " .. tostring(err))))
end
local function eq(a, b, what)
    if a ~= b then error((what or "value") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end

case("all-creature deal-damage (13) fires for a creature attacker and can lower the damage", function()
    local attacker = unit("creature", 700, 500)
    local victim = unit("player", 1, 100, 100)
    eq(deal_damage(victim, attacker, 40, 0, nil), 20, "the handler's half damage")
    eq(victim.health, 80, "health lost the returned damage")
end)

case("a lethal player hit runs the intercept and keeps the player at 1 health", function()
    local attacker = unit("creature", 1, 500)
    local player = unit("player", 1, 100, 100)
    lastHorizonReady = {}
    eq(deal_damage(player, attacker, 500, 1, nil), 99, "health - 1 was applied")
    eq(player.health, 1, "one health left")
    eq(player.said[1], "Last Horizon", "the effect ran")
end)

case("the intercept's 5 min ICD lets a later lethal hit kill", function()
    local attacker = unit("creature", 1, 500)
    local player = unit("player", 1, 100, 100)
    lastHorizonReady = {}
    deal_damage(player, attacker, 500, 1, nil)     -- intercepted, ready + 300
    eq(player.health, 1, "saved once")
    deal_damage(player, attacker, 500, 1, nil)     -- still inside the cooldown: no second save
    eq(player.health, 0, "dead inside the cooldown")
    advance(LAST_HORIZON_COOLDOWN)
    local player2 = unit("player", 1, 100, 100)
    deal_damage(player2, attacker, 500, 1, nil)
    eq(player2.health, 1, "a fresh wearer is saved again")
end)

case("the lethal hook receives attacker, damagetype and spellInfo", function()
    local seen
    RegisterPlayerEvent(PLAYER_ON_LETHAL_DAMAGE, function(player, attacker, damage, damagetype, spellInfo)
        seen = { attacker = attacker, damage = damage, damagetype = damagetype, spell = spellInfo }
        return damage
    end)
    local attacker = unit("creature", 5, 500)
    local player = unit("player", 1, 100, 100)
    lastHorizonReady[player:GetGUIDLow()] = NOW + LAST_HORIZON_COOLDOWN  -- skip the example save
    local s = new_spell(1337)
    deal_damage(player, attacker, 300, 2, s)
    eq(seen.attacker, attacker, "attacker")
    eq(seen.damage, 300, "damage")
    eq(seen.damagetype, 2, "damagetype")
    eq(seen.spell, s, "spellInfo")
end)

case("a creature dies unless its all-creature lethal hook lowers the damage", function()
    local attacker = unit("creature", 5, 500)
    local mob = unit("creature", 700, 40, 40)
    deal_damage(mob, attacker, 100, 0, nil)
    eq(mob.health, 0, "no creature intercept: dies")
    RegisterAllCreatureEvent(ALL_CREATURE_ON_LETHAL_DAMAGE, function(creature, attacker2, damage)
        return creature:GetHealth() - 1
    end)
    local mob2 = unit("creature", 701, 40, 40)
    deal_damage(mob2, attacker, 100, 0, nil)
    eq(mob2.health, 1, "intercepted to 1")
end)

case("an instant creature cast can be cancelled from the pre-cast hook", function()
    local caster = unit("creature", 12345, 500)
    local refused = new_spell(47476)
    eq(cast_spell(caster, refused), false, "the cast returns false")
    eq(refused.cancelled, true, "and is cancelled")
    local allowed = new_spell(47476)
    eq(cast_spell(unit("creature", 999, 500), allowed), true, "another creature is not refused")
    eq(allowed.cancelled, false, "and its cast stays")
end)

case("item received reports the item and the received amount", function()
    received = {}
    local player = unit("player", 1, 100)
    local item = { guid = 4242, GetGUIDLow = function(self) return self.guid end }
    receive_item(player, item, 3)
    eq(received[1], "4242:3", "guid and count")
    eq(player.rows[1], "RW\titem_received\t4242\tcount=3", "the row was sent")
end)

case("the emote hook carries the animation id", function()
    cheers = 0
    local player = unit("player", 1, 100)
    emote(player, 21)
    emote(player, 4)
    eq(cheers, 1, "only the cheer counted")
end)

return table.concat(results, "\n") .. "\n"
