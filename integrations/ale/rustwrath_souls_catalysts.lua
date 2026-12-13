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
                    FREE <spell> <token> <cost> <power> <cooldown ms> [share] [hold]
                                          a slotted spell left the hand: its cost and cooldown are
                                          charged. Share: per mille of its damage or healing that
                                          the cast earned (a tap less, a full charge 1500), held
                                          to 350-1500. Hold: 0 (a tap) to 1000 (the whole cast).
                                          An older client's share is 0 (whole) or 1 (charged).
                    HIT <token> <guid> [ms]  that spell reaches an enemy (a harmful one), or a
                                          friend or the caster (a helpful one), that long from now
                                          (its flight; none: now): it lands on them then
                    REACH <spell>         the next stock cast is this slotted spell: it is lent
                                          the catalyst's reach until it is over
                    LAND <token> <x> <y> <z>  a ground spell: it is cast on that spot
                    SIGIL                 Terra Magica under the caster (answered on RWSOULS:
                                          SKILL 9003 OK|NO)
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
    STONE_DROP_PROMOTED = 0.05,
    STONE_DROP_MAX = 0.10, -- with the charms' catalyst_find
    PLAIN_SHARE = 0.05,        -- a white catalyst's SHARE, with no attunement (owner, 2026-12-12)
    PLAIN_QUALITY = 1,         -- the best quality that is plain: common
    INN_RANGE = 10,
    BOLT_LIFE_MS = 12000,      -- a loosed bolt's HIT is taken this long after its FREE
    BOLT_MAX = 8,              -- the most bolts in the air a caster has
    BOLT_REACH = 150,          -- a spell lands only this near the caster, yards: past three times
                               -- the longest range (41); the client holds each spell to its own
    REACH_SPELL = 857610,      -- hidden aura: +200 % spell range (owner, 2026-12-12: "x3")
    REACH_TEMPLATE = 851500,   -- the row it is cloned from: a plain self aura, until removed
    REACH_PERCENT = 200,
    REACH_POLL_MS = 500,       -- a stock cast's reach is taken back: looked at this often,
    REACH_MIN_MS = 1000,       -- no sooner than this
    REACH_MAX_MS = 60000,      -- and at the latest
    FLIGHT_MAX_MS = 10000,     -- the longest flight a HIT may name
    FLIGHT_SLACK_MS = 400,     -- a hit this much before its bolt is due is still that bolt's
    SHARE_MIN = 350,           -- the least a cast's share can be, per mille
    CHARGE_SHARE = 1500,       -- the most: a fully charged spell's
    CHARGE_WINDOW_MS = 4000,   -- a cast's hits count this long after it lands...
    HIT_WINDOW_MS = 1000,      -- ...and on one target this long after the first
    DOT_LIFE_MS = 60000,       -- a partial cast's ticks are remembered this long
    STANCE_TAP = 5,            -- ESTIMATE: stance damage of a tap, an instant, a channel's tick
    STANCE_HELD = 15,          -- ESTIMATE: of a spell held for its whole cast
    STANCE_CHARGED = 25,       -- ESTIMATE: of a fully charged one
    STANCE_GAP_MS = 1000,      -- one spell wears down one target's stance at most this often
    STANCE_PERFECT = 20,       -- ESTIMATE: of one let go right as it was whole
    CHARGED_FROM = 1.4,        -- a share past 1 and below this is a perfect release's, not a charge's
    SIGIL_ID = 9003,           -- Terra Magica, named to the client as a weapon skill is
    SIGIL_OBJECT = 182590,     -- "G_RuneGroundBlue01", a stock rune on the ground
    SIGIL_MS = 20000,
    SIGIL_YARDS = 5,
    SIGIL_BONUS = 1.25,        -- ESTIMATE: spell damage of a caster standing on it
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

function C.bonus(stat, level, share)
    local ratio = (stat or 0) / C.expected(math.max(1, level or 1))
    return math.max(0, math.min(K.CAP, (share or K.SHARE) * ratio))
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

-- The stats of `item`'s attunement, or nil.
local function tuned_stats(item)
    local row = type(rw_weapon_traits) == "function" and rw_weapon_traits(item:GetGUIDLow()) or nil
    local id = row and tonumber(row.attunement) or 0
    local tuned = id ~= 0 and type(RUSTWRATH_ATTUNEMENTS) == "table" and RUSTWRATH_ATTUNEMENTS[id]
    return tuned and type(tuned.stats) == "table" and #tuned.stats > 0 and tuned.stats or nil
end

-- How strongly a catalyst scales. Every staff and wand is one; a plain white one scales a little.
-- The client's tooltip says the same (`weapon_traits::catalyst_line`).
function C.catalyst_share(item)
    local plain = (item:GetQuality() or 0) <= K.PLAIN_QUALITY and not tuned_stats(item)
    return plain and K.PLAIN_SHARE or K.SHARE
end

-- The stats a catalyst scales with: its attunement's, else its own top primary stat.
function C.catalyst_stats(item)
    local tuned = tuned_stats(item)
    if tuned then
        return tuned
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
        st.bonus = C.bonus(sum / #stats, player:GetLevel(), C.catalyst_share(item))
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
    return C.owns(player, info) and 1 + state_of(player).bonus or 1
end

-- Whether `info` is such a spell.
function C.owns(player, info)
    if not player or not info or type(player.GetSpells) ~= "function" then
        return false
    end
    if not (RUSTWRATH_SOULS and RUSTWRATH_SOULS.is_on and RUSTWRATH_SOULS.is_on(player)) then
        return false
    end
    local address = tostring(info)
    if excluded_addresses()[address] then
        return false
    end
    local st = state_of(player)
    return st.bonus ~= nil and (st.known[address] or st.names[info:GetName() or ""]) == true
end

C.traced = C.traced or {}
-- `amount` by the catalyst's factor and `share` (the cast's, a broken stance's); nil when that
-- changes nothing.
local function scaled(player, info, amount, what, share)
    if not amount or amount <= 0 then
        return nil
    end
    local m = C.multiplier(player, info)
    if m == 1 then
        return (share or 1) ~= 1 and math.max(1, math.floor(amount * share)) or nil
    end
    local key = player:GetGUIDLow() .. ":" .. tostring(info)
    if not C.traced[key] then
        C.traced[key] = true
        log(string.format("catalyst %d %s x%.3f", player:GetGUIDLow(), what, m))
    end
    return math.max(1, math.floor(amount * m * (share or 1)))
end

local function magic(info)
    return info and info:GetSchoolMask() ~= SCHOOL_MASK_NORMAL
end

local function guid_of(unit)
    return unit and unit.GetGUID and tostring(unit:GetGUID()) or ""
end

-- The slotted spells that lately landed or are about to (`landing`), oldest first: guid low ->
-- { { address = its spell info, share (1 is the whole spell), hold (0 to 1), from, until_ = ms,
-- hits = { [target] = ms of its first hit } } }.
C.casts = {}

-- The cast `player`'s hit of `info` on `target` belongs to, or nil: an action bar's cast of the
-- same spell a moment later is not it. Of several in the air, the last one due by now.
function C.cast_of(player, info, target)
    local now, address = GetCurrTime(), tostring(info)
    local list = info and C.casts[player:GetGUIDLow()] or {}
    for i = #list, 1, -1 do
        local c = list[i]
        if c.address == address and now >= c.from and now <= c.until_ then
            local guid = guid_of(target)
            c.hits[guid] = c.hits[guid] or now
            return now - c.hits[guid] <= K.HIT_WINDOW_MS and c or nil
        end
    end
    return nil
end

-- What a partial or charged cast left ticking: guid low -> { [target .. address] = { share,
-- until_ } }; a ground spell's under every target ("*"). A whole cast takes its entry away. A
-- spell with no direct hit, cast whole from the action bar over a tapped one, is not seen here
-- and ticks at the tap's share until the entry runs out.
C.dots = C.dots or {}

local function remember_ticks(player, address, guid, share)
    local low = player:GetGUIDLow()
    local dots = C.dots[low] or {}
    C.dots[low] = dots
    local now = GetCurrTime()
    for k, d in pairs(dots) do
        if now > d.until_ then
            dots[k] = nil
        end
    end
    dots[guid .. address] = share ~= 1 and { share = share, until_ = now + K.DOT_LIFE_MS } or nil
end

local function tick_share(player, info, target)
    local dots = info and C.dots[player:GetGUIDLow()]
    if not dots then
        return 1
    end
    local d = dots[guid_of(target) .. tostring(info)] or dots["*" .. tostring(info)]
    return d and GetCurrTime() <= d.until_ and d.share or 1
end

-- Stance damage of `player`'s spell on `target`, at most once a second for one spell. `cast` is
-- the slotted cast it belongs to, nil for an instant, a channel's tick or an action bar's.
C.stanced = C.stanced or {}
local function wear_down(player, info, target, cast)
    if not RUSTWRATH_SOULS.spend_stance then
        return
    end
    local low, now = player:GetGUIDLow(), GetCurrTime()
    local seen = C.stanced[low] or {}
    C.stanced[low] = seen
    for k, at in pairs(seen) do
        if now - at >= K.STANCE_GAP_MS then
            seen[k] = nil
        end
    end
    local k = guid_of(target) .. tostring(info)
    if seen[k] then
        return
    end
    seen[k] = now
    local points = K.STANCE_TAP
    if cast then
        points = cast.share >= K.CHARGED_FROM and K.STANCE_CHARGED
            or cast.share > 1 and K.STANCE_PERFECT
            or K.STANCE_TAP + (K.STANCE_HELD - K.STANCE_TAP) * cast.hold
    end
    -- Its failure must not cost the spell its damage.
    local ok, err = pcall(RUSTWRATH_SOULS.spend_stance, player, target, points)
    if not ok then
        log("stance failed: " .. tostring(err))
    end
end

-- Terra Magica (owner, 2026-12-12: "bring new features"): the skill key of a catalyst with no skill
-- of its own lays a sigil under the caster. Their spells hit harder while they stand on it. One a
-- caster: laid again, it moves. Paid in mana as a weapon skill is.
C.sigils = C.sigils or {}

function C.lay_sigil(player)
    local S, W = RUSTWRATH_SOULS, RUSTWRATH_WEAPON_SKILLS
    local api = S and S.skill_api
    if not api then
        return
    end
    local why
    if not (S.is_on and S.is_on(player)) or not C.catalyst(player) then
        why = "weapon"
    elseif not player:IsAlive() then
        why = "dead"
    elseif W and type(W.spend_mana) == "function" then
        local _, paid = W.spend_mana(player)
        why = not paid and "mana" or nil
    end
    if why then
        api.send(player, string.format("SKILL\t%d\tNO\t%s", K.SIGIL_ID, why))
        return
    end
    C.lift_sigil(player)
    local x, y, z = player:GetX(), player:GetY(), player:GetZ()
    local object = player:SummonGameObject(K.SIGIL_OBJECT, x, y, z, 0, math.ceil(K.SIGIL_MS / 1000))
    C.sigils[player:GetGUIDLow()] = { x = x, y = y, z = z, map = player:GetMapId(),
        until_ = GetCurrTime() + K.SIGIL_MS, object = object and object.GetGUID and object:GetGUID() or object }
    api.send(player, string.format("SKILL\t%d\tOK\t0", K.SIGIL_ID))
end

-- Takes up the sigil `player` laid before; one out of sight fades by itself.
function C.lift_sigil(player)
    local low = player:GetGUIDLow()
    local old = C.sigils[low]
    C.sigils[low] = nil
    if not old or GetCurrTime() > old.until_ or not old.object then
        return
    end
    pcall(function()
        local object = old.object
        if type(object) ~= "table" then
            object = player:GetMap():GetWorldObject(object)
        end
        if object then
            object:RemoveFromWorld(false)
        end
    end)
end

-- What the sigil makes of `player`'s spell damage where they stand.
function C.sigil_bonus(player)
    local sigil = C.sigils[player:GetGUIDLow()]
    if not sigil then
        return 1
    end
    if GetCurrTime() > sigil.until_ then
        C.sigils[player:GetGUIDLow()] = nil
        return 1
    end
    local dx, dy, dz = player:GetX() - sigil.x, player:GetY() - sigil.y, player:GetZ() - sigil.z
    local on = player:GetMapId() == sigil.map and dx * dx + dy * dy <= K.SIGIL_YARDS ^ 2 and math.abs(dz) < 4
    return on and K.SIGIL_BONUS or 1
end

-- Event 70: (player = the caster, target, damage, spellInfo).
RegisterPlayerEvent(EV.PLAYER_SPELL_DAMAGE, guarded("spell damage", function(_, player, target, damage, info)
    if not magic(info) or not damage or damage <= 0 then
        return nil
    end
    local cast = C.cast_of(player, info, target)
    local share = cast and cast.share or 1
    if not cast and C.dots[player:GetGUIDLow()] then
        remember_ticks(player, tostring(info), guid_of(target), 1) -- cast whole, some other way
    end
    if C.owns(player, info) then
        if RUSTWRATH_SOULS.broken_bonus then
            share = share * RUSTWRATH_SOULS.broken_bonus(target)
        end
        share = share * C.sigil_bonus(player)
        wear_down(player, info, target, cast)
    end
    return scaled(player, info, damage, "damage", share)
end))

-- The last periodic tick event 68 saw (spell address and time): a periodic heal runs event 68,
-- then event 71 for the same tick, with its arguments in the other order. Event 68 owns it.
local last_tick = nil

-- Event 68: (player = the caster, target, damage, spellInfo); damage and heal ticks.
RegisterPlayerEvent(EV.PLAYER_PERIODIC_TICK, guarded("periodic", function(_, player, target, damage, info)
    if magic(info) then
        last_tick = info and (tostring(info) .. "@" .. tostring(GetCurrTime())) or nil
        return scaled(player, info, damage, "tick", tick_share(player, info, target))
    end
end))

-- Event 71: (receiver, healer, heal, spellInfo) for a direct heal; the healer may be a creature.
RegisterPlayerEvent(EV.PLAYER_HEAL_RECEIVED, guarded("heal", function(_, receiver, healer, heal, info)
    if info and last_tick == tostring(info) .. "@" .. tostring(GetCurrTime()) then
        return nil -- a periodic heal's tick: scaled at event 68
    end
    local player = healer and type(healer.ToPlayer) == "function" and healer:ToPlayer() or nil
    if player then
        local cast = C.cast_of(player, info, receiver)
        return scaled(player, info, heal, "heal", cast and cast.share)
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
C.out_cache = C.out_cache or {}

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
    C.out_cache[player:GetGUIDLow()] = nil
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

-- The attack spells `player` took out of their slots (the first rank's id of each): none of them
-- comes back by itself.
local function chain_of(id)
    local r = rank_of(id)
    return r and r[1] or id
end

local function taken_out(player)
    local low = player:GetGUIDLow()
    local out = C.out_cache[low]
    if not out then
        out = {}
        local q = CharDBQuery("SELECT `spell` FROM `rw_spell_slots_out` WHERE `guid` = " .. low)
        while q do
            out[q:GetUInt32(0)] = true
            if not q:NextRow() then
                break
            end
        end
        C.out_cache[low] = out
    end
    return out
end

-- Notes that the player took `id` out of their slots (`out`), or put it in one.
local function note_out(player, id, out)
    local list, chain = taken_out(player), chain_of(id)
    if (list[chain] or false) == out then
        return
    end
    list[chain] = out or nil
    CharDBExecute(string.format(out and "REPLACE INTO `rw_spell_slots_out` (`guid`, `spell`) VALUES (%d, %d)"
        or "DELETE FROM `rw_spell_slots_out` WHERE `guid` = %d AND `spell` = %d", player:GetGUIDLow(), chain))
end

-- With a catalyst in hand an empty slot takes an attack spell the player knows (a school spell at
-- an enemy), so a staff casts before the first innkeeper and a spell just learnt can be cast at
-- once (owner's warlock, 2026-12-12: nine slots, one spell in them). What the player slotted keeps
-- its place, and what they took out stays out. With no such spell at all they are told, once a
-- session.
C.told_empty = C.told_empty or {}
function C.fill_empty(player)
    if not C.catalyst(player) then
        return false
    end
    local s, has_it, any = C.slots(player), {}, false
    for i = 1, s.count do
        local id = s.spells[i] or 0
        if id ~= 0 then
            has_it[chain_of(id)], any = true, true
        end
    end
    local new, names, slot = {}, {}, 1
    for _, id in ipairs(C.learnable(player)) do
        while slot <= s.count and (s.spells[slot] or 0) ~= 0 do
            slot = slot + 1
        end
        if slot > s.count then
            break
        end
        local info = GetSpellInfo(id)
        if C.kind(id) == "h" and magic(info) and not has_it[chain_of(id)]
            and not taken_out(player)[chain_of(id)] then
            s.spells[slot] = id
            new[#new + 1], names[#names + 1] = slot, info:GetName() or tostring(id)
        end
    end
    local low = player:GetGUIDLow()
    if #new > 0 then
        if not any then
            s.selected = 1
        end
        save(low, s)
        player:SendBroadcastMessage("|cffd0a060Catalyst:|r now in your spell slots: " .. table.concat(names, ", ")
            .. ". Your heavy attack casts the selected one; change them with .memorize at an innkeeper.")
    elseif not any and not C.told_empty[low] then
        C.told_empty[low] = true
        player:SendBroadcastMessage("|cffd0a060Catalyst:|r you have no attack spell to cast with it yet."
            .. " Put a spell in a slot with .memorize at an innkeeper.")
    end
    return #new > 0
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
        local before = C.slots(player).spells[slot] or 0
        if C.set_slot(player, slot, id) then
            if before ~= 0 and before ~= id then
                note_out(player, before, true)
            end
            if id ~= 0 then
                note_out(player, id, false)
            end
        end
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

-- Bolts: a spell cast with the catalyst's heavy leaves the hand when its motion says (owner,
-- 2026-12-12: tap or hold), not when a cast bar ends. The client flies a harmful one's missile at
-- the target or along the aim, names who a helpful one or where a ground one goes, and says what it costs (the server's Lua cannot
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

-- FREE's share field as a factor: per mille, held to what a cast can earn. An older client says
-- nothing or 0 for a whole spell and 1 for a charged one.
function C.read_share(text)
    local n = tonumber(text) or 0
    if n == 0 then
        return 1
    elseif n == 1 then
        return K.CHARGE_SHARE / 1000
    end
    return math.max(K.SHARE_MIN, math.min(K.CHARGE_SHARE, n)) / 1000
end

-- FREE: checks the bolt and charges it; true when it may land.
function C.free(player, arg)
    local spell, token, cost, power, cooldown, share, hold =
        tostring(arg):match("^(%d+)\t(%d+)\t(%d+)\t(%d+)\t(%d+)\t?(%d*)\t?(%d*)$")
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
    elseif C.kind(spell) == "s" or C.kind(spell) == "-" then
        why = "a spell with no target"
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
    list[#list + 1] = { token = token, spell = spell, at = GetCurrTime(),
        share = C.read_share(share), hold = math.min(1000, tonumber(hold) or 1000) / 1000 }
    while #list > K.BOLT_MAX do
        table.remove(list, 1)
    end
    return true
end

-- Takes the loosed spell `token` off `player`'s list, or nil.
local function take_bolt(player, token)
    local list = bolt_list(player, GetCurrTime())
    for i = 1, token and #list or 0 do
        if list[i].token == token then
            return table.remove(list, i)
        end
    end
    return nil
end

-- `bolt` lands `flight` ms from now: what it deals, heals and leaves ticking on `guid` ("*":
-- anyone) is its share.
local function landing(player, bolt, guid, flight)
    local address, now = tostring(GetSpellInfo(bolt.spell)), GetCurrTime()
    local low, due = player:GetGUIDLow(), now + (flight or 0)
    local list = C.casts[low] or {}
    C.casts[low] = list
    for i = #list, 1, -1 do
        if now > list[i].until_ then
            table.remove(list, i)
        end
    end
    list[#list + 1] = { address = address, share = bolt.share, hold = bolt.hold,
        from = due - K.FLIGHT_SLACK_MS, until_ = due + K.CHARGE_WINDOW_MS, hits = {} }
    while #list > K.BOLT_MAX do
        table.remove(list, 1)
    end
    remember_ticks(player, address, guid, bolt.share)
end

-- Reach (owner, 2026-12-12: every spell cast from a catalyst reaches three times as far). The
-- client lets the spell fly that far, but the core range-checks every cast, a landing one too. So
-- the caster wears a hidden +200 % range aura round the cast, and at no other time: it would
-- lengthen melee strikes and the action bar's spells as well.
C.lent = C.lent or {} -- guid low -> when a stock cast was lent the reach, ms

local function with_reach(player, fn)
    local ready = player.AddAura and GetSpellInfo(K.REACH_SPELL)
    if ready then
        player:AddAura(K.REACH_SPELL, player)
    end
    local ok, err = pcall(fn)
    if ready and not C.lent[player:GetGUIDLow()] then
        player:RemoveAura(K.REACH_SPELL)
    end
    if not ok then
        error(err, 0)
    end
end

-- REACH: the client casts the slotted `arg` as a stock cast next (an instant at a unit, a
-- channel, which the core range-checks as it runs): the reach is lent until the cast is over.
function C.lend_reach(player, arg)
    local spell = tonumber(arg)
    if not spell or not player.AddAura or not GetSpellInfo(K.REACH_SPELL) or not souls_on(player)
        or not player:IsAlive() or not C.catalyst(player) or not slotted(player, spell) then
        return false
    end
    local low, guid, from = player:GetGUIDLow(), player:GetGUID(), GetCurrTime()
    player:AddAura(K.REACH_SPELL, player)
    C.lent[low] = from
    local function look()
        if C.lent[low] ~= from then
            return -- a later cast's now, or gone with its caster
        end
        local now, p = GetCurrTime(), GetPlayerByGUID(guid)
        if p and now - from < K.REACH_MAX_MS and (now - from < K.REACH_MIN_MS or p:IsCasting()) then
            CreateLuaEvent(look, K.REACH_POLL_MS, 1)
            return
        end
        C.lent[low] = nil
        if p then
            p:RemoveAura(K.REACH_SPELL)
        end
    end
    CreateLuaEvent(look, K.REACH_POLL_MS, 1)
    return true
end

-- Why a spell found nobody at `guid`: nil for a target that died on the way, which is no fault.
local function lost_why(player, guid)
    for _, unit in ipairs(player.GetCreaturesInRange and player:GetCreaturesInRange(200, 0, 0, 0) or {}) do
        if guid_of(unit) == guid then
            return unit:IsAlive() and string.format("out of range %d", math.floor(player:GetDistance(unit) or 0)) or nil
        end
    end
    return "not there"
end

-- Whether the core flies `spell` from the caster itself: it has a missile speed.
local function flies(spell)
    local ok, speed = pcall(function()
        return LookupEntry("Spell", spell):GetSpeed()
    end)
    return ok and (speed or 0) > 0
end

-- `bolt` is cast on `guid` now; true when they were there to take it. A harmful spell lands on
-- those the player may attack, a helpful one on friends and the player.
local function land_on_unit(player, bolt, guid, flight)
    local units
    if C.kind(bolt.spell) == "f" then
        units = player:GetFriendlyUnitsInRange(K.BOLT_REACH) or {}
        units[#units + 1] = player
    else
        units = player:GetUnfriendlyUnitsInRange(K.BOLT_REACH) or {}
        -- That list leaves critters out; the cast itself says who may be attacked.
        for _, unit in ipairs(player:GetCreaturesInRange(K.BOLT_REACH, 0, 0, 0) or {}) do
            units[#units + 1] = unit
        end
    end
    for _, unit in ipairs(units) do
        if guid_of(unit) == guid and unit:IsAlive() then
            landing(player, bolt, guid, flight)
            with_reach(player, function()
                -- S03-02 lands it at once; an older server's cast flies from the caster.
                if player.CastSpellLanded then
                    player:CastSpellLanded(unit, bolt.spell)
                else
                    player:CastSpell(unit, bolt.spell, true)
                end
            end)
            return true
        end
    end
    local why = lost_why(player, guid)
    if why then
        log(string.format("bolt of %d found nobody at %s: %s", bolt.spell, tostring(guid), why))
    end
    return false
end

-- HIT: the spell `token` reaches `guid`, `flight` ms from now (an unguided bolt's HIT names none:
-- it has struck already). The damage lands as the client's missile arrives (owner, 2026-12-12:
-- "damage lags"): where the core flies the spell itself the cast goes out at once and the core's
-- flight is the bolt's; else it waits the flight out here.
function C.hit(player, arg)
    local token, guid, flight = tostring(arg):match("^(%d+)\t([^\t]+)\t?(%d*)$")
    local bolt = take_bolt(player, tonumber(token))
    if not bolt or not player:IsAlive() then
        return false
    end
    flight = math.min(K.FLIGHT_MAX_MS, tonumber(flight) or 0)
    if flight == 0 or (flies(bolt.spell) and not player.CastSpellLanded) then
        return land_on_unit(player, bolt, guid, flight)
    end
    local caster = player:GetGUID()
    CreateLuaEvent(guarded("landing", function()
        local p = GetPlayerByGUID(caster)
        if p and p:IsAlive() then
            land_on_unit(p, bolt, guid, 0)
        end
    end), flight, 1)
    return true
end

-- LAND: the ground spell `token` is cast on a spot, once, no further than a bolt reaches.
function C.land_on_ground(player, arg)
    local token, x, y, z = tostring(arg):match("^(%d+)\t(%-?[%d.]+)\t(%-?[%d.]+)\t(%-?[%d.]+)$")
    x, y, z = tonumber(x), tonumber(y), tonumber(z)
    local bolt = take_bolt(player, tonumber(token))
    if not bolt or not (x and y and z) or not player:IsAlive() or C.kind(bolt.spell) ~= "g" then
        return false
    end
    local dx, dy, dz = x - player:GetX(), y - player:GetY(), z - player:GetZ()
    if dx * dx + dy * dy + dz * dz > K.BOLT_REACH * K.BOLT_REACH then
        log(string.format("ground spell %d refused: too far", bolt.spell))
        return false
    end
    landing(player, bolt, "*")
    with_reach(player, function()
        player:CastSpellAoF(x, y, z, bolt.spell, true)
    end)
    return true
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
        if souls_on(sender) then
            C.fill_empty(sender)
        end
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
    elseif verb == "REACH" then
        C.lend_reach(sender, arg)
    elseif verb == "LAND" then
        C.land_on_ground(sender, arg)
    elseif verb == "SIGIL" then
        C.lay_sigil(sender)
    end
    return false
end

-- Souls mode on or off: the walk-cast flag (S03-01, a server with Player:SetWalkCast) and SLOTS.
function C.on_mode(player, on)
    if player.SetWalkCast then
        player:SetWalkCast(on)
    end
    if on then
        C.fill_empty(player)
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
    local p = B.promoted and B.promoted[ck]
    local s = not p and type(B.killed) == "function" and B.killed(ck)
    local tier = p and p.tier or s and s.promoted
    return tier and tier ~= "minion" or false -- an escort counts as an ordinary creature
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
    if math.random() < math.min(chance, K.STONE_DROP_MAX) then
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
        -- The menu also offers to combine spare stones (rustwrath_stone_combine.lua).
        local combine = RUSTWRATH_STONE_COMBINE
        if type(combine) == "table" and type(combine.memory_menu) == "function" then
            combine.memory_menu(player)
        else
            C.use_stone(player)
        end
        return false -- no cast: the spell only makes the item usable
    end))
    log("Memory Stone ready")
end

-- The reach aura's row, made once and loaded into the running server (rw_native); a restart
-- reads it from spell_dbc. Spell family 0 with no class mask: it counts for every spell.
local REACH_ROW = {
    ID = tostring(K.REACH_SPELL), Name_Lang_enUS = "'Catalyst Reach'", Description_Lang_enUS = "''",
    Attributes = tostring(0x40 + 0x80 + 0x100), -- PASSIVE, DO_NOT_DISPLAY, DO_NOT_LOG
    Effect_1 = "6", EffectAura_1 = "108", -- APPLY_AURA, ADD_PCT_MODIFIER
    EffectMiscValue_1 = "5", -- SPELLMOD_RANGE
    EffectBasePoints_1 = tostring(K.REACH_PERCENT), EffectDieSides_1 = "0",
    ImplicitTargetA_1 = "1", DurationIndex = "21", RangeIndex = "1", SpellClassSet = "0",
}

local function ensure_reach()
    if GetSpellInfo(K.REACH_SPELL) then
        return true
    end
    if type(rw_native_apply) ~= "function" then
        return false, "the rw_native bridge is not loaded"
    end
    if not WorldDBQuery("SELECT 1 FROM spell_dbc WHERE ID = " .. K.REACH_SPELL) then
        local q = WorldDBQuery("SELECT COLUMN_NAME FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() "
            .. "AND TABLE_NAME = 'spell_dbc' ORDER BY ORDINAL_POSITION")
        local list = {}
        while q do
            local name = q:GetString(0)
            list[#list + 1] = REACH_ROW[name] or ("`" .. name .. "`")
            if not q:NextRow() then
                break
            end
        end
        if #list == 0 then
            return false, "spell_dbc columns could not be read"
        end
        WorldDBQuery(string.format("INSERT INTO spell_dbc SELECT %s FROM spell_dbc WHERE ID = %d",
            table.concat(list, ", "), K.REACH_TEMPLATE))
    end
    local ok, info = rw_native_apply("spell_dbc", K.REACH_SPELL)
    return ok and GetSpellInfo(K.REACH_SPELL) ~= nil, info
end

-- Start -----------------------------------------------------------------------------------------

CharDBExecute("CREATE TABLE IF NOT EXISTS `rw_spell_slots` (`guid` INT UNSIGNED NOT NULL PRIMARY KEY,"
    .. " `slots` TINYINT UNSIGNED NOT NULL DEFAULT 2, `selected` TINYINT UNSIGNED NOT NULL DEFAULT 1,"
    .. " `spells` VARCHAR(128) NOT NULL DEFAULT '')")
CharDBExecute("CREATE TABLE IF NOT EXISTS `rw_spell_slots_out` (`guid` INT UNSIGNED NOT NULL,"
    .. " `spell` INT UNSIGNED NOT NULL, PRIMARY KEY (`guid`, `spell`))")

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
    local low = player:GetGUIDLow()
    C.told_empty[low] = nil
    C.bolts[low], C.casts[low], C.dots[low], C.stanced[low], C.lent[low] = nil, nil, nil, nil, nil
end))
RegisterPlayerEvent(EV.PLAYER_EQUIP, guarded("equip", function(_, player)
    C.invalidate(player)
    -- Only to a Souls player: a playerbot's gear change queries and sends nothing.
    if souls_on(player) then
        C.fill_empty(player)
        C.send_slots(player)
    end
end))
RegisterPlayerEvent(EV.PLAYER_LEARN_SPELL, guarded("learn", function(_, player)
    C.invalidate(player)
    -- A new rank of a slotted spell takes its slot (a Souls player only: bots learn in bulk).
    if souls_on(player) then
        local ranked, filled = C.upgrade_ranks(player), C.fill_empty(player)
        if ranked or filled then
            C.send_slots(player)
        end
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
CreateLuaEvent(guarded("reach", function()
    local ok, why = ensure_reach()
    -- A reload forgets who was lent the reach: nobody keeps it.
    for _, player in ipairs(GetPlayersInWorld() or {}) do
        if player:HasAura(K.REACH_SPELL) then
            player:RemoveAura(K.REACH_SPELL)
        end
    end
    log(ok and "catalyst reach ready: spells reach x3"
        or "catalyst reach unavailable, spells keep their range: " .. tostring(why))
end), 1000, 1)
-- A reload sends no HELLO: a caster already in gets their first spells now.
CreateLuaEvent(guarded("fill", function()
    for _, player in ipairs(GetPlayersInWorld() or {}) do
        if souls_on(player) and C.fill_empty(player) then
            C.send_slots(player)
        end
    end
end), 1500, 1)
log("loaded")

return C
