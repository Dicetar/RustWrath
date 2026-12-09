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
- Spell slots, the Memory Stone and `.memorize` (below the spell power).

Channel RWCAST (addon whispers to oneself, TAB-separated):
  client -> server  HELLO                 -> SLOTS, then WALKCAST 1 when the server has SetWalkCast
                    SELECT <slot 1-10>    -> stores it, SLOTS
  server -> client  SLOTS <count> <selected> <catalyst 0|1> <id:kind,...>   kind h harmful unit,
                    f friendly unit or self, g ground, s no target, - empty (id 0)
                    WALKCAST <0|1>
The script also reads RWSOULS MODE (never answers it) to resend SLOTS when Souls mode flips.

Install: copy into the server's `run\lua_scripts` with the other rustwrath_* files.
]]

RUSTWRATH_CATALYSTS = RUSTWRATH_CATALYSTS or {}
local C = RUSTWRATH_CATALYSTS

C.K = {
    SHARE = 0.15,              -- the bonus at the level's expected stat
    CAP = 0.40,                -- the most a catalyst adds
    KNOWN_REFRESH_MS = 30000,  -- the caster's known spells are re-read this often at most
    MEMORIZE_ANYWHERE = false, -- testing: .memorize away from an innkeeper
    STONE = 861010,            -- "Memory Stone"
    STONE_DISPLAY = 6851,      -- a rough grey gem
    STONE_SPELL = 18282,       -- stock "Dummy Spell": gives the item a use; the script stops it
    START_SLOTS = 2,
    MAX_SLOTS = 10,
    STONE_DROP_PROMOTED = 0.25,
    INN_RANGE = 10,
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
    for _, index in ipairs({ STAT_STR, STAT_AGI, STAT_STA, STAT_INT, STAT_SPI }) do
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
    st = { at = now, known = {} }
    for _, id in ipairs(player:GetSpells() or {}) do
        local info = GetSpellInfo(id)
        if info then
            st.known[tostring(info)] = true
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
    if not st.bonus or not st.known[address] then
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

-- Event 70: (player = the caster, target, damage, spellInfo).
RegisterPlayerEvent(EV.PLAYER_SPELL_DAMAGE, guarded("spell damage", function(_, player, _, damage, info)
    if magic(info) then
        return scaled(player, info, damage, "damage")
    end
end))

-- Event 68: (player = the caster, target, damage, spellInfo).
RegisterPlayerEvent(EV.PLAYER_PERIODIC_TICK, guarded("periodic", function(_, player, _, damage, info)
    if magic(info) then
        return scaled(player, info, damage, "tick")
    end
end))

-- Event 71: (receiver, healer, heal, spellInfo); the healer may be a creature.
RegisterPlayerEvent(EV.PLAYER_HEAL_RECEIVED, guarded("heal", function(_, _, healer, heal, info)
    local player = healer and type(healer.ToPlayer) == "function" and healer:ToPlayer() or nil
    if player then
        return scaled(player, info, heal, "heal")
    end
end))

return C
