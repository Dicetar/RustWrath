--[[
RustWrath Souls catalysts and spell slots. ALE (Eluna) Lua 5.2, live: no core rebuild, no restart.

Design: docs/superpowers/specs/2026-12-09-souls-catalysts-spellcasting-design.md (owner,
2026-12-09/10). A staff in the main hand or a wand in the ranged slot is a catalyst. In Souls mode
it scales every spell the player knows (damage, damage-over-time ticks, heals) by the stat it is
built for, and its heavy attack casts the selected spell slot (the client's `catalyst.rs`).

What this file owns:
- Spell power. `bonus = min(CAP, SHARE x stat / expected(level))`, `expected = 20 + level +
  level^2/10` (the wand-speed and attunement yardstick; 740 at 80). The stat is the catalyst's
  attunement (`rw_weapon_traits.attunement`, `RUSTWRATH_ATTUNEMENTS[id].stats`, ALE stat indexes,
  averaged), else the item's own top primary stat, Intellect on a tie or none.
  Hooks: event 70 (direct spell damage, after class mitigation), event 68 (damage-over-time
  ticks), event 71 (heals: ALE passes the receiver first and the healer second, the core calls
  the hook with them swapped). Registered here, not through RW_COMBAT: the hub gives no spell id
  for an ordinary spell, and the rule needs to know the spell is one the caster knows. ALE's
  SpellInfo has no id getter, so a spell is matched by its SpellInfo's address (as the hub does),
  against the addresses of the caster's own spells (`player:GetSpells()`, refreshed on login,
  equip, a learnt spell and every KNOWN_REFRESH_MS). Physical spells (school mask 1) are left alone,
  as are the Souls strikes, the shot and anything the caster does not know (item spells).
- Spell slots, the Memory Stone and `.memorize` (below the spell power): the client's slots
  window, filled by dragging spells from the spellbook.

Channel RWCAST (addon whispers to oneself, TAB-separated):
  client -> server  HELLO                 -> SLOTS, then WALKCAST 1 when the server has SetWalkCast
                    SELECT <slot 1-10>    -> stores it, SLOTS
                    SET <slot> <spell|0>  a spell dropped on a socket (0 clears it), at an
                                          innkeeper out of combat -> SLOTS
                    FREE <spell> <token> <cost> <power> <cooldown ms> [charged 0|1]
                                          a harmful slotted spell loosed as a bolt (along the aim,
                                          or at the locked enemy): its cost and cooldown are
                                          charged. Charged: the heavy was held through the cast
                                          time and the full charge, as in Elden Ring; its hits
                                          deal CHARGE_DAMAGE times as much.
                    HIT <token> <guid>    that bolt struck an enemy: the spell is cast on it
  server -> client  SLOTS <count> <selected> <catalyst 0|1> <id:kind,...>   kind h harmful unit,
                    f friendly unit or self, g ground, s no target, - empty (id 0)
                    WALKCAST <0|1>
                    MEMORIZE              .memorize: open the slots window
The script also reads RWSOULS MODE (never answers it) to resend SLOTS when Souls mode flips.

Install: copy into the server's `run\lua_scripts` with the other rustwrath_* files.
]]

RUSTWRATH_CATALYSTS = RUSTWRATH_CATALYSTS or {}
local C = RUSTWRATH_CATALYSTS

C.K = {
    SHARE = 0.15,              -- the bonus at the level's expected stat
    CAP = 0.40,                -- the most a catalyst adds
    KNOWN_REFRESH_MS = 10000,  -- the caster's known spells are re-read this often at most
    MEMORIZE_ANYWHERE = false, -- testing: .memorize away from an innkeeper
    STONE = 861010,            -- "Memory Stone"
    STONE_DISPLAY = 6851,      -- a rough grey gem
    STONE_SPELL = 18282,       -- stock "Dummy Spell": gives the item a use; the script stops it
    START_SLOTS = 2,
    MAX_SLOTS = 10,
    STONE_DROP_PROMOTED = 0.25,
    INN_RANGE = 10,
    BOLT_LIFE_MS = 8000,       -- a loosed bolt's HIT is taken this long after its FREE
    BOLT_MAX = 8,              -- the most bolts in the air a caster has
    BOLT_REACH = 50,           -- a bolt lands only on an enemy this near the caster, yards
    CHARGE_DAMAGE = 1.5,       -- a fully charged spell's damage, times its own
    CHARGE_WINDOW_MS = 4000,   -- a charged spell's hits count this long after it lands
    INNKEEPER_FLAG = 0x10000,
}
local K = C.K

local EV = {
    PLAYER_LOGIN = 3, PLAYER_LOGOUT = 4, PLAYER_LEARN_SPELL = 44, PLAYER_EQUIP = 29,
    PLAYER_KILL_CREATURE = 7, PLAYER_COMMAND = 42, PLAYER_PERIODIC_TICK = 68,
    PLAYER_SPELL_DAMAGE = 70, PLAYER_HEAL_RECEIVED = 71, SERVER_ADDON = 30, ITEM_ON_USE = 2,
}
local SLOT_MAIN, SLOT_RANGED = 15, 17
local ITEM_CLASS_WEAPON, STAFF, WAND = 2, 10, 19
local STAT_STR, STAT_AGI, STAT_STA, STAT_INT, STAT_SPI = 0, 1, 2, 3, 4
-- item_template stat_type (ITEM_MOD_*) -> ALE stat index.
local ITEM_MOD = { [3] = STAT_AGI, [4] = STAT_STR, [5] = STAT_INT, [6] = STAT_SPI, [7] = STAT_STA }
local SCHOOL_MASK_NORMAL = 1
local EXCLUDED = { 857602, 857603, 857606 } -- the Souls strikes and the shot

local function log(text)
    PrintInfo("[rustwrath_souls_catalysts] " .. text)
end

local function guarded(name, fn)
    return function(...)
        local ok, r = pcall(fn, ...)
        if not ok then
            log(name .. " failed: " .. tostring(r))
            return nil
        end
        return r
    end
end

-- Spell power --------------------------------------------------------------------------------

function C.expected(level)
    return 20 + level + level * level / 10
end

function C.bonus(stat, level)
    local ratio = (stat or 0) / C.expected(math.max(1, level or 1))
    return math.max(0, math.min(K.CAP, K.SHARE * ratio))
end

-- The primary stats of an item template, by ALE stat index. Cached per entry.
C.stat_cache = C.stat_cache or {}
function C.item_stats(entry)
    local cached = C.stat_cache[entry]
    if cached then
        return cached
    end
    local stats = {}
    local columns = {}
    for n = 1, 10 do
        columns[#columns + 1] = "`stat_type" .. n .. "`, `stat_value" .. n .. "`"
    end
    local q = WorldDBQuery("SELECT " .. table.concat(columns, ", ") .. " FROM `item_template` WHERE `entry` = " .. entry)
    if q then
        for n = 0, 9 do
            local index = ITEM_MOD[q:GetUInt32(n * 2)]
            local value = q:GetInt32(n * 2 + 1)
            if index and value > 0 then
                stats[index] = (stats[index] or 0) + value
            end
        end
    end
    C.stat_cache[entry] = stats
    return stats
end

-- The catalyst in hand: the main hand's staff, else the ranged slot's wand.
function C.catalyst(player)
    local main = player:GetEquippedItemBySlot(SLOT_MAIN)
    if main and main:GetClass() == ITEM_CLASS_WEAPON and main:GetSubClass() == STAFF then
        return main
    end
    local ranged = player:GetEquippedItemBySlot(SLOT_RANGED)
    if ranged and ranged:GetClass() == ITEM_CLASS_WEAPON and ranged:GetSubClass() == WAND then
        return ranged
    end
    return nil
end

-- The stats a catalyst scales with: its attunement's, else its own top primary stat.
function C.catalyst_stats(item)
    local row = type(rw_weapon_traits) == "function" and rw_weapon_traits(item:GetGUIDLow()) or nil
    local id = row and tonumber(row.attunement) or 0
    local tuned = id ~= 0 and type(RUSTWRATH_ATTUNEMENTS) == "table" and RUSTWRATH_ATTUNEMENTS[id]
    if tuned and type(tuned.stats) == "table" and #tuned.stats > 0 then
        return tuned.stats
    end
    local best, best_value, tie = STAT_INT, 0, false
    -- Not Stamina: a body stat, and so plentiful (~2000 at 80 against an expected 740) that a
    -- Stamina-topped staff would sit at the cap.
    for _, index in ipairs({ STAT_STR, STAT_AGI, STAT_INT, STAT_SPI }) do
        local value = C.item_stats(item:GetEntry())[index] or 0
        if value > best_value then
            best, best_value, tie = index, value, false
        elseif value == best_value and value > 0 then
            tie = true
        end
    end
    if best_value == 0 or tie then
        return { STAT_INT }
    end
    return { best }
end

-- Per player: { at, known = { [address] = true }, catalyst = bonus or false }.
C.players = C.players or {}

local function excluded_addresses()
    if not C.excluded then
        C.excluded = {}
        for _, id in ipairs(EXCLUDED) do
            local info = GetSpellInfo(id)
            if info then
                C.excluded[tostring(info)] = true
            end
        end
    end
    return C.excluded
end

local function state_of(player)
    local low = player:GetGUIDLow()
    local st = C.players[low]
    local now = GetCurrTime()
    if st and now >= st.at and now - st.at < K.KNOWN_REFRESH_MS then
        return st
    end
    -- Known by address, and by name: a channel's or an area's damage comes from a triggered
    -- spell outside the spellbook that carries its parent's name (Arcane Missiles, Blizzard,
    -- Rain of Fire, Hurricane, Mind Sear, Starfall).
    st = { at = now, known = {}, names = {} }
    for _, id in ipairs(player:GetSpells() or {}) do
        local info = GetSpellInfo(id)
        if info then
            st.known[tostring(info)] = true
            local name = info:GetName()
            if name and name ~= "" then
                st.names[name] = true
            end
        end
    end
    local item = C.catalyst(player)
    if item then
        local stats = C.catalyst_stats(item)
        local sum = 0
        for _, index in ipairs(stats) do
            sum = sum + (player:GetStat(index) or 0)
        end
        st.bonus = C.bonus(sum / #stats, player:GetLevel())
    end
    C.players[low] = st
    return st
end

function C.invalidate(player)
    if player then
        C.players[player:GetGUIDLow()] = nil
    end
end

-- The factor on a spell of `player` (its SpellInfo): 1 unless it is a known, non-excluded spell
-- cast in Souls mode with a catalyst in hand.
function C.multiplier(player, info)
    if not player or not info or type(player.GetSpells) ~= "function" then
        return 1
    end
    if not (RUSTWRATH_SOULS and RUSTWRATH_SOULS.is_on and RUSTWRATH_SOULS.is_on(player)) then
        return 1
    end
    local address = tostring(info)
    if excluded_addresses()[address] then
        return 1
    end
    local st = state_of(player)
    if not st.bonus or not (st.known[address] or st.names[info:GetName() or ""]) then
        return 1
    end
    return 1 + st.bonus
end

C.traced = C.traced or {}
local function scaled(player, info, amount, what)
    if not amount or amount <= 0 then
        return nil
    end
    local m = C.multiplier(player, info)
    if m == 1 then
        return nil
    end
    local key = player:GetGUIDLow() .. ":" .. tostring(info)
    if not C.traced[key] then
        C.traced[key] = true
        log(string.format("catalyst %d %s x%.3f", player:GetGUIDLow(), what, m))
    end
    return math.floor(amount * m)
end

local function magic(info)
    return info and info:GetSchoolMask() ~= SCHOOL_MASK_NORMAL
end

-- A charged spell landed (C.hit): guid low -> { address = its spell info, until_ = ms }.
C.charges = C.charges or {}

-- The charge's share on `player`'s hit of `info`: CHARGE_DAMAGE within its window, else 1.
function C.charge_of(player, info)
    local c = info and C.charges[player:GetGUIDLow()]
    if c and c.address == tostring(info) and GetCurrTime() <= c.until_ then
        return K.CHARGE_DAMAGE
    end
    return 1
end

-- Event 70: (player = the caster, target, damage, spellInfo).
RegisterPlayerEvent(EV.PLAYER_SPELL_DAMAGE, guarded("spell damage", function(_, player, _, damage, info)
    if magic(info) then
        local out = scaled(player, info, damage, "damage")
        local charge = C.charge_of(player, info)
        if charge ~= 1 and damage and damage > 0 then
            return math.floor((out or damage) * charge)
        end
        return out
    end
end))

-- The last periodic tick event 68 saw (spell address and time): a periodic heal runs event 68,
-- then event 71 for the same tick, with its arguments in the other order. Event 68 owns it.
local last_tick = nil

-- Event 68: (player = the caster, target, damage, spellInfo); damage and heal ticks.
RegisterPlayerEvent(EV.PLAYER_PERIODIC_TICK, guarded("periodic", function(_, player, _, damage, info)
    if magic(info) then
        last_tick = info and (tostring(info) .. "@" .. tostring(GetCurrTime())) or nil
        return scaled(player, info, damage, "tick")
    end
end))

-- Event 71: (receiver, healer, heal, spellInfo) for a direct heal; the healer may be a creature.
RegisterPlayerEvent(EV.PLAYER_HEAL_RECEIVED, guarded("heal", function(_, _, healer, heal, info)
    if info and last_tick == tostring(info) .. "@" .. tostring(GetCurrTime()) then
        return nil -- a periodic heal's tick: scaled at event 68
    end
    local player = healer and type(healer.ToPlayer) == "function" and healer:ToPlayer() or nil
    if player then
        return scaled(player, info, heal, "heal")
    end
end))

-- Spell slots ----------------------------------------------------------------------------------

local PREFIX = "RWCAST"
local CHAT_MSG_WHISPER = 7
-- TARGET_FLAG_* (SpellInfo.h).
local TF_RAID, TF_PARTY, TF_DEST = 0x4, 0x8, 0x40
local TF_ENEMY, TF_ALLY = 0x80, 0x100
local TF_UNIT_MASK = 0x11058E

local function has(mask, flag)
    return bit32.band(mask, flag) ~= 0
end

-- Where a spell goes: h a harmful unit, f a friendly unit or the caster, g the ground, s no
-- target, - none (0).
function C.kind(id)
    local info = id and id ~= 0 and GetSpellInfo(id) or nil
    if not info then
        return "-"
    end
    local mask = info:GetExplicitTargetMask() or 0
    if has(mask, TF_DEST) then
        return "g"
    elseif has(mask, TF_ENEMY) then
        return "h"
    elseif has(mask, TF_ALLY) or has(mask, TF_RAID) or has(mask, TF_PARTY) then
        return "f"
    elseif bit32.band(mask, TF_UNIT_MASK) ~= 0 then
        return info:IsPositive() and "f" or "h"
    end
    return "s"
end

C.slot_cache = C.slot_cache or {}

local function save(low, s)
    local ids = {}
    for i = 1, s.count do
        ids[i] = tostring(s.spells[i] or 0)
    end
    CharDBExecute(string.format("REPLACE INTO `rw_spell_slots` (`guid`, `slots`, `selected`, `spells`)"
        .. " VALUES (%d, %d, %d, '%s')", low, s.count, s.selected, table.concat(ids, ",")))
end

-- The player's slots: { count, selected, spells = { id or 0, ... } } (count entries).
function C.slots(player)
    local low = player:GetGUIDLow()
    local s = C.slot_cache[low]
    if s then
        return s
    end
    s = { count = K.START_SLOTS, selected = 1, spells = {} }
    local q = CharDBQuery("SELECT `slots`, `selected`, `spells` FROM `rw_spell_slots` WHERE `guid` = " .. low)
    if q then
        s.count = math.max(K.START_SLOTS, math.min(K.MAX_SLOTS, q:GetUInt32(0)))
        s.selected = q:GetUInt32(1)
        local i = 0
        for id in (q:GetString(2) .. ","):gmatch("(%d*),") do
            i = i + 1
            if i <= s.count then
                s.spells[i] = tonumber(id) or 0
            end
        end
    end
    for i = 1, s.count do
        s.spells[i] = s.spells[i] or 0
    end
    s.selected = math.max(1, math.min(s.count, s.selected))
    C.slot_cache[low] = s
    return s
end

function C.forget(player)
    C.slot_cache[player:GetGUIDLow()] = nil
end

-- Puts `id` (0 clears) in `slot`; a spell already slotted elsewhere moves.
function C.set_slot(player, slot, id)
    local s = C.slots(player)
    if slot < 1 or slot > s.count then
        return false
    end
    id = id or 0
    if id ~= 0 then
        for i = 1, s.count do
            if s.spells[i] == id then
                s.spells[i] = 0
            end
        end
    end
    s.spells[slot] = id
    save(player:GetGUIDLow(), s)
    return true
end

function C.select(player, slot)
    local s = C.slots(player)
    local n = tonumber(slot)
    if n then
        s.selected = math.max(1, math.min(s.count, math.floor(n)))
        save(player:GetGUIDLow(), s)
    end
end

local function send(player, line)
    player:SendAddonMessage(PREFIX, line, CHAT_MSG_WHISPER, player)
end

function C.send_slots(player)
    local s = C.slots(player)
    local on = RUSTWRATH_SOULS and RUSTWRATH_SOULS.is_on and RUSTWRATH_SOULS.is_on(player)
    local catalyst = (on and C.catalyst(player)) and 1 or 0
    local list = {}
    for i = 1, s.count do
        local id = s.spells[i] or 0
        list[i] = id .. ":" .. C.kind(id)
    end
    send(player, string.format("SLOTS\t%d\t%d\t%d\t%s", s.count, s.selected, catalyst, table.concat(list, ",")))
end

-- The Memory Stone: one more slot, up to MAX_SLOTS. Uses up one stone; refused (and kept) at max.
function C.use_stone(player)
    local s = C.slots(player)
    if s.count >= K.MAX_SLOTS then
        player:SendBroadcastMessage("|cffd0a060Memory Stone:|r you already have every spell slot.")
        return false
    end
    if (player:GetItemCount(K.STONE) or 0) < 1 then
        return false
    end
    player:RemoveItem(K.STONE, 1)
    s.count = s.count + 1
    s.spells[s.count] = 0
    save(player:GetGUIDLow(), s)
    player:SendBroadcastMessage(string.format("|cffd0a060Memory Stone:|r you now have %d spell slots.", s.count))
    C.send_slots(player)
    return true
end

function C.give_stone(player)
    if player and player:AddItem(K.STONE, 1) then
        player:SendBroadcastMessage("|cffd0a060You found a Memory Stone.|r")
    end
end

-- The player's spells a slot may hold: active, no profession, riding or auto-repeat spell, only
-- the highest rank the player knows of each chain (world `spell_ranks`). Sorted by id.
C.rank_cache = C.rank_cache or {}
local function rank_of(id)
    local r = C.rank_cache[id]
    if r == nil then
        local q = WorldDBQuery("SELECT `first_spell_id`, `rank` FROM `spell_ranks` WHERE `spell_id` = " .. id)
        r = q and { q:GetUInt32(0), q:GetUInt32(1) } or false
        C.rank_cache[id] = r
    end
    return r or nil
end

function C.learnable(player)
    local best = {} -- chain (first id, or the spell itself) -> { id, rank }
    for _, id in ipairs(player:GetSpells() or {}) do
        local info = GetSpellInfo(id)
        if info and not info:IsPassive() and not info:IsProfessionOrRiding()
            and not info:IsAutoRepeatRangedSpell() and not excluded_addresses()[tostring(info)] then
            local r = rank_of(id)
            local chain, rank = r and r[1] or id, r and r[2] or 1
            if not best[chain] or best[chain].rank < rank then
                best[chain] = { id = id, rank = rank }
            end
        end
    end
    local list = {}
    for _, b in pairs(best) do
        list[#list + 1] = b.id
    end
    table.sort(list)
    return list
end

-- A slotted spell follows its chain to the highest rank the player knows: a slot memorized at
-- Frostbolt rank 1 casts rank 4 once rank 4 is learnt. True when a slot changed (and is saved).
function C.upgrade_ranks(player)
    local s = C.slots(player)
    local top = {} -- chain (first id, or the spell itself) -> the learnable rank
    for _, id in ipairs(C.learnable(player)) do
        local r = rank_of(id)
        top[r and r[1] or id] = id
    end
    local changed = false
    for i = 1, s.count do
        local id = s.spells[i] or 0
        local r = id ~= 0 and rank_of(id) or nil
        local best = id ~= 0 and top[r and r[1] or id] or nil
        if best and best ~= id then
            s.spells[i] = best
            changed = true
        end
    end
    if changed then
        save(player:GetGUIDLow(), s)
    end
    return changed
end

-- .memorize: the slots window, at an innkeeper (Elden Ring's site of grace) and out of combat. The
-- client draws the slots as sockets (`SpellSlots.xml`); a spell dragged from the spellbook onto one
-- comes back as SET.
local function at_inn(player)
    for _, creature in ipairs(player:GetCreaturesInRange(K.INN_RANGE) or {}) do
        if has(creature:GetNPCFlags() or 0, K.INNKEEPER_FLAG) then
            return true
        end
    end
    return false
end

-- Why `player` may not change slots now, or nil.
local function memorize_refusal(player)
    if not player:IsAlive() then
        return "You cannot memorize spells while dead."
    elseif K.MEMORIZE_ANYWHERE then
        return nil
    elseif player:IsInCombat() then
        return "You cannot memorize spells in combat."
    elseif not at_inn(player) then
        return "Spells are memorized at an innkeeper."
    end
    return nil
end

-- A spell a slot may hold: known, active, no profession, riding or auto-repeat spell, no Souls
-- strike.
function C.slottable(player, id)
    local info = id and id ~= 0 and GetSpellInfo(id) or nil
    return info ~= nil and player:HasSpell(id) and not info:IsPassive()
        and not info:IsProfessionOrRiding() and not info:IsAutoRepeatRangedSpell()
        and not excluded_addresses()[tostring(info)]
end

-- SET <slot> <spell or 0>: a spell dropped on a socket, or a socket cleared.
function C.set_from_client(player, arg)
    local slot, id = tostring(arg):match("^(%d+)\t(%d+)$")
    slot, id = tonumber(slot), tonumber(id)
    local refusal = memorize_refusal(player)
    if not slot then
        refusal = "unreadable"
    elseif not refusal and id ~= 0 and not C.slottable(player, id) then
        refusal = "That spell cannot be memorized."
    end
    if refusal then
        if refusal ~= "unreadable" then
            player:SendBroadcastMessage(refusal)
        end
    else
        C.set_slot(player, slot, id)
    end
    C.send_slots(player)
end

function C.memorize(player)
    local refusal = memorize_refusal(player)
    if refusal then
        player:SendBroadcastMessage(refusal)
        return
    end
    C.upgrade_ranks(player)
    C.send_slots(player)
    send(player, "MEMORIZE")
end

-- The channel -----------------------------------------------------------------------------------

local function souls_on(player)
    return (RUSTWRATH_SOULS and RUSTWRATH_SOULS.is_on and RUSTWRATH_SOULS.is_on(player)) and true
        or false
end

-- Bolts: a harmful spell with nobody to take it is a projectile shot (owner, 2026-12-10). The
-- client flies the spell's missile along the aim and says what it costs (the server's Lua cannot
-- read a spell's cost or cooldown); a bolt the checks refuse is loosed for show and lands nothing.
C.bolts = C.bolts or {}

local function bolt_list(player, now)
    local low = player:GetGUIDLow()
    local list = C.bolts[low] or {}
    C.bolts[low] = list
    while list[1] and now - list[1].at > K.BOLT_LIFE_MS do
        table.remove(list, 1)
    end
    return list
end

local function slotted(player, spell)
    local s = C.slots(player)
    for i = 1, s.count do
        if s.spells[i] == spell then
            return true
        end
    end
    return false
end

-- FREE: checks the bolt and charges it; true when it may land.
function C.free(player, arg)
    local spell, token, cost, power, cooldown, charged =
        tostring(arg):match("^(%d+)\t(%d+)\t(%d+)\t(%d+)\t(%d+)\t?([01]?)$")
    spell, token, cost, power, cooldown = tonumber(spell), tonumber(token), tonumber(cost),
        tonumber(power), tonumber(cooldown)
    local why
    if not spell or power > 6 then
        why = "unreadable"
    elseif not souls_on(player) or not player:IsAlive() then
        why = "not a living Souls caster"
    elseif not C.catalyst(player) then
        why = "no catalyst worn"
    elseif not slotted(player, spell) or not player:HasSpell(spell) then
        why = "not a slotted spell"
    elseif C.kind(spell) ~= "h" then
        why = "not a harmful unit spell"
    elseif player:HasSpellCooldown(spell) then
        why = "on cooldown"
    elseif player:GetPower(power) < cost then
        why = "not enough power"
    end
    if why then
        log(string.format("bolt of %s refused: %s", tostring(spell), why))
        return false
    end
    if cost > 0 then
        player:ModifyPower(-cost, power)
    end
    if cooldown > 0 then
        player:AddSpellCooldown(spell, cooldown)
    end
    local list = bolt_list(player, GetCurrTime())
    list[#list + 1] = { token = token, spell = spell, at = GetCurrTime(), charged = charged == "1" }
    while #list > K.BOLT_MAX do
        table.remove(list, 1)
    end
    return true
end

-- HIT: the bolt `token` struck `guid`; the spell is cast on it, once.
function C.hit(player, arg)
    local token, guid = tostring(arg):match("^(%d+)\t([^\t]+)$")
    token = tonumber(token)
    local list = bolt_list(player, GetCurrTime())
    local bolt
    for i = 1, token and #list or 0 do
        if list[i].token == token then
            bolt = table.remove(list, i)
            break
        end
    end
    if not bolt or not player:IsAlive() then
        return false
    end
    for _, unit in ipairs(player:GetUnfriendlyUnitsInRange(K.BOLT_REACH) or {}) do
        if tostring(unit:GetGUID()) == guid and unit:IsAlive() then
            if bolt.charged then
                C.charges[player:GetGUIDLow()] = {
                    address = tostring(GetSpellInfo(bolt.spell)),
                    until_ = GetCurrTime() + K.CHARGE_WINDOW_MS,
                }
            end
            -- S03-02 lands it at once; an older server's cast flies again from the caster.
            if player.CastSpellLanded then
                player:CastSpellLanded(unit, bolt.spell)
            else
                player:CastSpell(unit, bolt.spell, true)
            end
            return true
        end
    end
    log(string.format("bolt of %d found nobody at %s", bolt.spell, tostring(guid)))
    return false
end

local function same_player(a, b)
    return a and b and tostring(a:GetGUID()) == tostring(b:GetGUID())
end

local function on_addon(_, sender, msg_type, prefix, msg, target)
    if prefix == "RWSOULS" then
        -- Read only: Souls mode flipped, so the catalyst flag and the walk-cast follow.
        -- The Souls script (loaded first) has handled the line: its own state is the truth, not
        -- the line's text, which any client can send.
        if sender and tostring(msg):match("^MODE\t") then
            C.invalidate(sender)
            C.on_mode(sender, souls_on(sender))
        end
        return
    end
    if prefix ~= PREFIX then
        return
    end
    if msg_type ~= CHAT_MSG_WHISPER or not same_player(sender, target) then
        return false
    end
    local verb, arg = tostring(msg):match("^(%u+)\t?(.*)$")
    if verb == "HELLO" then
        C.upgrade_ranks(sender)
        C.send_slots(sender)
        -- A server with S03-01 holds a walking cast: the client walks instead of standing still.
        if sender.SetWalkCast then
            local on = RUSTWRATH_SOULS and RUSTWRATH_SOULS.is_on and RUSTWRATH_SOULS.is_on(sender)
            sender:SetWalkCast(on and true or false)
            send(sender, "WALKCAST\t1")
        end
    elseif verb == "SET" then
        C.set_from_client(sender, arg)
    elseif verb == "SELECT" then
        C.select(sender, arg)
        C.send_slots(sender)
    elseif verb == "FREE" then
        C.free(sender, arg)
    elseif verb == "HIT" then
        C.hit(sender, arg)
    end
    return false
end

-- Souls mode on or off: the walk-cast flag (S03-01, a server with Player:SetWalkCast) and SLOTS.
function C.on_mode(player, on)
    if player.SetWalkCast then
        player:SetWalkCast(on)
    end
    C.send_slots(player)
end

-- The stone item --------------------------------------------------------------------------------

local function ensure_stone()
    if not WorldDBQuery("SELECT 1 FROM `item_template` WHERE `entry` = " .. K.STONE) then
        WorldDBQuery(string.format("INSERT INTO `item_template` (`entry`, `class`, `subclass`,"
            .. " `SoundOverrideSubclass`, `name`, `displayid`, `Quality`, `BuyCount`, `BuyPrice`, `SellPrice`,"
            .. " `InventoryType`, `AllowableClass`, `AllowableRace`, `ItemLevel`, `maxcount`, `stackable`,"
            .. " `bonding`, `description`, `Material`, `spellid_1`, `spelltrigger_1`, `spellcharges_1`,"
            .. " `spellcooldown_1`, `spellcategory_1`, `spellcategorycooldown_1`)"
            .. " VALUES (%d, 0, 8, -1, 'Memory Stone', %d, 3, 1, 0, 0, 0, -1, -1, 1, 0, 20, 0,"
            .. " 'Use: permanently unlocks one more spell slot (Souls mode, up to 10).', 4, %d, 0, 0, -1, 0, -1)",
            K.STONE, K.STONE_DISPLAY, K.STONE_SPELL))
    end
    if GetItemTemplate(K.STONE) then
        return true
    end
    if type(rw_native_apply) ~= "function" then
        return nil, "the rw_native bridge is not loaded"
    end
    local ok, why = rw_native_apply("item_template", K.STONE)
    if not ok then
        return nil, tostring(why)
    end
    return true
end

local function promoted(killed)
    local B = RUSTWRATH_SOULS_BOSSES
    if not B or not killed then
        return false
    end
    local ck = tostring(killed:GetGUID())
    return (B.promoted and B.promoted[ck]) or (type(B.killed) == "function" and B.killed(ck)) or false
end

local function on_kill(_, player, killed)
    if not promoted(killed) then
        return
    end
    local chance = K.STONE_DROP_PROMOTED
    local charms = RustWrathCharms
    if type(charms) == "table" and type(charms.special) == "function" then
        chance = chance * (1 + (tonumber(charms.special(player, "catalyst_find")) or 0) / 100)
    end
    if math.random() < chance then
        C.give_stone(player)
    end
end

local function start_stone()
    local ok, why = ensure_stone()
    if not ok then
        log("loaded without the Memory Stone: " .. tostring(why))
        return
    end
    RegisterItemEvent(K.STONE, EV.ITEM_ON_USE, guarded("stone", function(_, player)
        C.use_stone(player)
        return false -- no cast: the spell only makes the item usable
    end))
    log("Memory Stone ready")
end

-- Start -----------------------------------------------------------------------------------------

CharDBExecute("CREATE TABLE IF NOT EXISTS `rw_spell_slots` (`guid` INT UNSIGNED NOT NULL PRIMARY KEY,"
    .. " `slots` TINYINT UNSIGNED NOT NULL DEFAULT 2, `selected` TINYINT UNSIGNED NOT NULL DEFAULT 1,"
    .. " `spells` VARCHAR(128) NOT NULL DEFAULT '')")

RegisterServerEvent(EV.SERVER_ADDON, guarded("addon", on_addon))
RegisterPlayerEvent(EV.PLAYER_LOGIN, guarded("login", function(_, player)
    C.forget(player)
    C.invalidate(player)
end))
RegisterPlayerEvent(EV.PLAYER_LOGOUT, guarded("logout", function(_, player)
    if player.SetWalkCast then
        player:SetWalkCast(false)
    end
    C.forget(player)
    C.invalidate(player)
end))
RegisterPlayerEvent(EV.PLAYER_EQUIP, guarded("equip", function(_, player)
    C.invalidate(player)
    -- Only to a Souls player: a playerbot's gear change queries and sends nothing.
    if RUSTWRATH_SOULS and RUSTWRATH_SOULS.is_on and RUSTWRATH_SOULS.is_on(player) then
        C.send_slots(player)
    end
end))
RegisterPlayerEvent(EV.PLAYER_LEARN_SPELL, guarded("learn", function(_, player)
    C.invalidate(player)
    -- A new rank of a slotted spell takes its slot (a Souls player only: bots learn in bulk).
    if souls_on(player) and C.upgrade_ranks(player) then
        C.send_slots(player)
    end
end))
RegisterPlayerEvent(EV.PLAYER_KILL_CREATURE, guarded("kill", on_kill))
RegisterPlayerEvent(EV.PLAYER_COMMAND, function(_, player, command)
    if player and tostring(command):lower():match("^%s*memori[sz]e%s*$") then
        guarded("memorize", C.memorize)(player)
        return false
    end
end)
-- A second after load, so the rw_native bridge (loaded after this file) can load the item row.
CreateLuaEvent(guarded("stone", start_stone), 1000, 1)
log("loaded")

return C
