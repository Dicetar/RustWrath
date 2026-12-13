-- Permissive mock for rustwrath_souls.lua: drives HIT messages and records the strike casts.
local LOG = {}
local ADDON, EVENTS = nil, {}
local DB = {}
local NOW = 100000
-- Any global the script needs and the mock does not define: a function returning nil.
-- RWSouls is no ALE function: a server without S02-04 has no such global, and the script
-- makes its own table; handed a function, it would fail at `RWSouls.TUNING`.
setmetatable(_G, { __index = function(_, name)
    if name == "RWSouls" then return nil end
    if name:match("^[A-Z]") then return function() end end
end })
function PrintInfo(s) LOG[#LOG + 1] = s end
function GetCurrTime() return NOW end
function RegisterServerEvent(ev, fn) EVENTS["s" .. ev] = fn end
function RegisterPlayerEvent(ev, fn) EVENTS["p" .. ev] = fn end
function RegisterPacketEvent() end
TIMERS, TICKS = {}, {}
function CreateLuaEvent(fn, ms, times)
    if times == 1 then
        EVENTS.once = EVENTS.once or {}
        table.insert(EVENTS.once, fn)
        table.insert(TIMERS, { fn = fn, ms = ms })
    else
        table.insert(TICKS, fn)
    end
end
function GetPlayerByGUID() return _G.__player end
function WorldDBQuery(sql)
    DB[#DB + 1] = sql
    if sql:find("COLUMN_NAME") then
        local cols, i = { "ID", "Name_Lang_enUS", "Effect_1", "AttributesEx3" }, 1
        return { GetString = function() return cols[i] end,
            NextRow = function() i = i + 1; return cols[i] ~= nil end }
    end
    return nil
end
local LOADED = {}
function GetSpellInfo(id) return LOADED[id] end
function rw_native_apply(table_name, id) LOADED[id] = { id = id }; return true, {} end

-- An object whose unknown methods return `default` (0 for numbers the script multiplies).
local function object(methods)
    return setmetatable(methods, { __index = function(_, name)
        return function() return nil end
    end })
end

local function weapon(sub, inv)
    return object({ GetClass = function() return 2 end, GetSubClass = function() return sub end,
        GetInventoryType = function() return inv or 13 end, GetEnchantmentId = function() return 0 end })
end

local CASTS, RAW = {}, {}
local creature = object({
    GetGUID = function() return 777 end, IsAlive = function() return true end,
    GetFloatValue = function() return 1.5 end, GetX = function() return 1 end, GetY = function() return 0 end,
    GetArmor = function() return 0 end, GetLevel = function() return 1 end, GetEntry = function() return 1 end,
    GetHealth = function() return 1000 end, GetMaxHealth = function() return 1000 end,
    ToPlayer = function() return nil end, GetTypeId = function() return 3 end,
})
local FIELDS = { [6 + 0x40] = 100, [6 + 0x41] = 100, [6 + 0x42] = 40, [6 + 0x43] = 40, [6 + 0x8E + 0x371] = 0, [6 + 0x8E + 0x373] = 0, [6 + 0x8E + 0x372] = 0, [6 + 0x7B] = 200, [6 + 0x7C] = 200, [6 + 0x38] = 2000, [6 + 0x39] = 2000, [6 + 0x3A] = 2000 }
local AURAS, SEEN, SENT = {}, true, {}
local SLOTS = { [15] = weapon(7), [16] = weapon(15) }
local player = object({
    GetGUID = function() return 42 end, GetGUIDLow = function() return 42 end,
    GetEquippedItemBySlot = function(_, slot) return SLOTS[slot] end,
    GetFloatValue = function(_, f) return FIELDS[f] or 1.5 end,
    GetUInt32Value = function() return 2000 end,
    GetUnfriendlyUnitsInRange = function() return { creature } end,
    GetDistance = function() return 2 end, GetX = function() return 0 end, GetY = function() return 0 end,
    GetLevel = function() return 80 end, GetPowerType = function() return 1 end,
    IsCasting = function() return false end, ToPlayer = function(self) return self end,
    IsAlive = function() return true end, IsInWorld = function() return true end,
    IsInCombat = function() return false end, IsMounted = function() return false end,
    GetSpeed = function() return 7 end, GetClass = function() return 1 end,
    GetZ = function() return 0 end, IsMoving = function() return false end,
    IsWithinLoS = function() return SEEN end,
    SendAddonMessage = function(_, _, text) SENT[#SENT + 1] = text end,
    GetMap = function() return object({ GetWorldObject = function(_, guid)
        return guid == 777 and _G.__creature or nil end }) end,
    AddAura = function(_, id) AURAS[id] = { GetDuration = function() return 4000 end,
        SetDuration = function() end }; return AURAS[id] end,
    GetAura = function(_, id) return AURAS[id] end,
    HasAura = function(_, id) return AURAS[id] ~= nil end,
    RemoveAura = function(_, id) AURAS[id] = nil end,
    GetPlayersInRange = function() return {} end, GetCurrentSpell = function() return nil end,
    CastCustomSpell = function(_, target, spell, triggered, damage)
        CASTS[#CASTS + 1] = { spell = spell, damage = damage, triggered = triggered }
        EVENTS.p66(66, _G.__player, target, damage) -- the core's damage event marks it landed
    end,
    DealDamage = function(_, _, damage) RAW[#RAW + 1] = damage end,
})
_G.__player = player
_G.__creature = creature
-- The mock's unknown methods are stubs, which would make the script's feature check see a
-- SoulsMeleeHit function on every server; the bottom of the file turns the S01 method on.
player.SoulsMeleeHit = false
-- The same for the S02-04 RWSouls methods: false is a server without them. The S02-04 section
-- at the bottom turns them on.
for _, name in ipairs({ "SetRWSoulsTuning", "GetRWSoulsStamina", "StartRWSoulsRoll",
        "InRWSoulsIFrames", "ValidateRWSoulsHit", "TakeRWSoulsHit" }) do
    player[name] = false
end
creature.IsInWorld = function() return true end

dofile(arg and arg[1] or "rustwrath_souls.lua")
for _, fn in ipairs(EVENTS.once or {}) do fn() end
assert(GetSpellInfo(857602) and GetSpellInfo(857603), "both strike spells loaded: " .. table.concat(LOG, " | "))
local inserts = 0
for _, sql in ipairs(DB) do
    if sql:find("INSERT INTO spell_dbc") and sql:find("857603") then
        inserts = inserts + 1
        assert(sql:find("'Souls Strike %(off hand%)'"), "off row name")
        assert(sql:find(tostring(0x00040000 + 0x01000000)), "off row REQUIRES_OFFHAND")
    end
end

local on_addon = EVENTS["s" .. 30]
assert(on_addon, "addon handler registered")
local PREFIX
for k, v in pairs(RUSTWRATH_SOULS or {}) do end
local function msg(text) return on_addon(30, player, 7, "RWSOULS", text, player) end
-- Find the prefix the script uses.
local src = io.open(arg and arg[1] or "rustwrath_souls.lua"):read("*a")
PREFIX = src:match('K%.PREFIX%s*=%s*"([^"]+)"')
msg = function(text) return on_addon(30, player, 7, PREFIX, text, player) end
local K_WHISPER = tonumber(src:match("K%.CHAT_MSG_WHISPER%s*=%s*(%d+)"))
msg = function(text) return on_addon(30, player, K_WHISPER, PREFIX, text, player) end

msg("MODE\t1")
msg("HIT\t100\t777\t1")
NOW = NOW + 1000
msg("HIT\t100\t777\t1\toff")
NOW = NOW + 1000
-- A shield held in both hands bashes: its own roll (block value 30 + 0.3 x Strength 50, a tenth
-- either way) with the two-hand bonus, landed raw (no weapon strike, so no weapon procs).
SLOTS[16] = object({ GetClass = function() return 4 end, GetSubClass = function() return 6 end })
player.GetShieldBlockValue = function() return 30 end
player.GetStat = function(_, stat) return stat == 0 and 50 or 0 end
msg("HIT\t100\t777\t2\toff")
assert(#CASTS == 2, "a bash casts no strike: " .. #CASTS .. " | " .. table.concat(LOG, " | "))
assert(CASTS[1].spell == 857602, "main hit")
assert(CASTS[2].spell == 857603, "off hit casts the off-hand strike")
assert(CASTS[2].damage < CASTS[1].damage, "the off roll is the off hand's: "
    .. CASTS[1].damage .. " vs " .. CASTS[2].damage)
local bash = RAW[#RAW]
assert(#RAW == 1 and bash >= 46 and bash <= 57, "the bash is the shield's: " .. tostring(bash))
CASTS[3] = { spell = 857602, damage = CASTS[1].damage } -- keeps the indices below
-- The left-hand weapon held in both hands: the off roll with the two-hand bonus, whatever the
-- main hand holds (a two-hander there gave the bonus to nothing before).
NOW = NOW + 1000
SLOTS[16] = weapon(15)
SLOTS[15] = weapon(8, 17)
msg("HIT\t100\t777\t2\toff")
assert(#CASTS == 4 and CASTS[4].spell == 857603, "the left-hand grip hits with the off hand")
local bonus = CASTS[4].damage / CASTS[2].damage
assert(bonus > 1.1 and bonus < 1.2, "the two-hand bonus is the off weapon's: " .. bonus)
-- A two-handed main weapon held as made: no bonus.
NOW = NOW + 1000
msg("HIT\t100\t777\t2")
assert(CASTS[5].spell == 857602 and CASTS[5].damage == CASTS[1].damage, "no bonus for a two-hander")
print("souls off hand: all ok", CASTS[1].damage, CASTS[2].damage)

-- The draw's curve: 0.7 of the roll at no draw, exactly the roll at 0.8, 1.7 at a full draw.
do
    local m = RUSTWRATH_SOULS.draw_multiplier
    local function near(a, b) return math.abs(a - b) < 1e-9 end
    assert(m(0) == 0.7 and m(0.8) == 1 and m(1) == 1.7, "the three fixed points")
    assert(near(m(0.4), 0.85) and near(m(0.9), 1.35), "straight lines between them")
    assert(m(-3) == 0.7 and m(7) == 1.7 and m(nil) == 0.7, "held inside 0 to 1")
end
-- The shot. With a bow in the ranged slot SHOT looses an arrow: nothing is cast until its flight
-- is over, then the shot spell lands with the ranged roll scaled by the draw.
assert(GetSpellInfo(857606), "the shot spell is loaded: " .. table.concat(LOG, " | "))
local shot_row
for _, sql in ipairs(DB) do
    if sql:find("INSERT INTO spell_dbc") and sql:find("857606") then shot_row = sql end
end
assert(shot_row and shot_row:find("'Souls Shot'"), "the shot row is made")
-- Every arrow in the air lands; returns how many there were.
local function land()
    local due = TIMERS
    TIMERS = {}
    for _, timer in ipairs(due) do timer.fn() end
    return #due
end
TIMERS = {}
local n = #CASTS
msg("SHOT\t777\t1000\t0\t1")
assert(#TIMERS == 0 and #CASTS == n, "no ranged weapon, no shot")
SLOTS[17] = weapon(2)
NOW = NOW + 5000
msg("SHOT\t777\t1000\t0\t1")
assert(#CASTS == n, "nothing is cast at the release")
assert(#TIMERS == 1 and TIMERS[1].ms >= 120 and TIMERS[1].ms < 200,
    "the arrow is in the air for its flight: " .. tostring(TIMERS[1] and TIMERS[1].ms))
msg("SHOT\t777\t1000\t0\t1")
assert(#TIMERS == 1, "a second shot at once is too soon")
assert(land() == 1 and #CASTS == n + 1 and CASTS[n + 1].spell == 857606, "the arrow lands as the shot spell")
assert(CASTS[n + 1].damage == 340, "a full draw is 1.7 of the ranged roll: " .. tostring(CASTS[n + 1].damage))
NOW = NOW + 800
msg("SHOT\t777\t1000\t0\t1")
land()
assert(#CASTS == n + 2, "after the pace (0.35 of a 2 s weapon) the next goes")
assert(CASTS[n + 2].damage == 340, "0.8 s after the last shot a hasted draw may be a full one: " .. tostring(CASTS[n + 2].damage))
NOW = NOW + 5000
msg("SHOT\t999\t1000\t0\t1")
assert(land() == 0 and #CASTS == n + 2, "a unit that is not there is not shot")
-- A snap shot, and one on the head.
NOW = NOW + 5000
msg("SHOT\t777\t0\t0\t1")
land()
assert(CASTS[n + 3].damage == 140, "a snap shot is 0.7: " .. tostring(CASTS[n + 3].damage))
NOW = NOW + 5000
msg("SHOT\t777\t0\t1\t1")
land()
assert(CASTS[n + 4].damage == 210, "a headshot is half as much again: " .. tostring(CASTS[n + 4].damage))
-- An older client names no aim: its shot is taken as aimed.
NOW = NOW + 5000
msg("SHOT\t777\t0\t0")
assert(land() == 1 and #CASTS == n + 5, "a shot with no aim field still lands")
-- Scenery in the way: the arrow is spent (the pace counts) and nothing lands.
SEEN = false
NOW = NOW + 5000
msg("SHOT\t777\t1000\t0\t0")
assert(land() == 0 and #CASTS == n + 5, "no line of sight, no hit")
SEEN = true
-- A target that dies while the arrow flies is not hit.
NOW = NOW + 5000
msg("SHOT\t777\t1000\t0\t0")
creature.IsAlive = function() return false end
assert(land() == 1 and #CASTS == n + 5, "an arrow that arrives on a corpse lands nothing")
creature.IsAlive = function() return true end
-- A sure crit doubles it while the core cannot.
FIELDS[6 + 0x8E + 0x372] = 100
NOW = NOW + 5000
msg("SHOT\t777\t1000\t0\t1")
land()
assert(CASTS[n + 6].damage == 680, "the script's crit: " .. tostring(CASTS[n + 6].damage))
FIELDS[6 + 0x8E + 0x372] = 0
-- A bow's Arts (ART): paid in mana, their shots hit by the Art's own numbers. Mighty Shot is one
-- shot; Barrage is several, faster than the weapon's pace; "end" gives up what is left.
do
    local MANA = 100
    RUSTWRATH_WEAPON_SKILLS = { skill_cost = function() return 40 end,
        spend_mana = function()
            if MANA < 40 then return 40, false end
            MANA = MANA - 40
            return 40, true
        end }
    local stance = {}
    local spend = RUSTWRATH_SOULS.spend_stance
    RUSTWRATH_SOULS.spend_stance = function(_, _, points) stance[#stance + 1] = points end
    local at = #CASTS
    NOW = NOW + 5000
    SENT = {}
    msg("ART\tmighty")
    assert(SENT[#SENT] == "SKILL\t9001\tOK\t0" and MANA == 60, "Mighty Shot is paid: " .. tostring(SENT[#SENT]))
    msg("SHOT\t777\t1000\t0\t1")
    land()
    local mighty = CASTS[at + 1].damage
    assert(mighty == math.floor(200 * 1.7 * RUSTWRATH_SOULS.ARTS.mighty.damage + 0.5), "its damage: " .. mighty)
    NOW = NOW + 5000
    msg("SHOT\t777\t1000\t0\t1")
    land()
    assert(CASTS[at + 2].damage == 340, "the next shot is an ordinary one")
    assert(stance[1] > 3 * stance[2], "it wears the stance down: " .. stance[1])
    NOW = NOW + 5000
    msg("ART\tbarrage")
    local volley = RUSTWRATH_SOULS.ARTS.barrage
    for _ = 1, volley.shots + 1 do
        NOW = NOW + 330
        msg("LOOSE\t800\t" .. NOW)
        msg("ARROW\t777\t0\t" .. NOW)
    end
    assert(#CASTS == at + 2 + volley.shots, "Barrage outruns the pace for its own shots alone: " .. #CASTS - at - 2)
    assert(CASTS[#CASTS].damage == math.floor(200 * volley.damage + 0.5), "each a share of the roll")
    SENT = {}
    msg("ART\tmighty")
    assert(SENT[#SENT] == "SKILL\t9001\tNO\tmana", "no mana, no Art: " .. tostring(SENT[#SENT]))
    MANA = 100
    msg("ART\tmighty")
    msg("ART\tend")
    NOW = NOW + 5000
    -- Loosed right at the full draw: a perfect release.
    msg("SHOT\t777\t1000\t0\t1\t90\t120\t1")
    land()
    assert(CASTS[#CASTS].damage == math.floor(340 * 1.15 + 0.5), "perfect, and the Art given up: " .. CASTS[#CASTS].damage)
    NOW = NOW + 5000
    msg("LOOSE\t900\t5\t1")
    msg("ARROW\t777\t0\t5")
    assert(CASTS[#CASTS].damage == 270, "no perfect release short of a full draw: " .. CASTS[#CASTS].damage)
    SLOTS[17] = weapon(19)
    SENT = {}
    msg("ART\tmighty")
    assert(SENT[#SENT] == "SKILL\t9001\tNO\tweapon", "a wand has no bow's Art")
    -- A thrown weapon has its own: a Flurry, and neither has the other's.
    MANA = 100
    msg("ART\tflurry")
    assert(SENT[#SENT] == "SKILL\t9004\tNO\tweapon" and MANA == 100, "no Flurry of a wand: " .. SENT[#SENT])
    SLOTS[17] = weapon(16)
    msg("ART\tmighty")
    assert(SENT[#SENT] == "SKILL\t9001\tNO\tweapon", "a thrown weapon has no bow's Art")
    msg("ART\tflurry")
    assert(SENT[#SENT] == "SKILL\t9004\tOK\t0" and MANA == 60, "a Flurry is paid: " .. SENT[#SENT])
    local flurry, thrown = RUSTWRATH_SOULS.ARTS.flurry, #CASTS
    for _ = 1, flurry.shots + 1 do
        NOW = NOW + flurry.pace_ms + 20
        msg("LOOSE\t800\t" .. NOW)
        msg("ARROW\t777\t0\t" .. NOW)
    end
    assert(#CASTS == thrown + flurry.shots, "a Flurry is its own throws alone: " .. #CASTS - thrown)
    SLOTS[17] = weapon(2)
    RUSTWRATH_SOULS.spend_stance = spend
    RUSTWRATH_WEAPON_SKILLS = nil
    while #CASTS > at do table.remove(CASTS) end -- keeps the indices below
end
-- A wand's bolt lands as the wand's own roll in the wand's own school: no shot spell, no draw. It is
-- cast as that school's spell, whose number the core reports right; DealDamage's takes the resisted
-- part off twice (owner, 2026-12-13: a resisted bolt showed 4294967231).
local SCHOOLS = {}
player.DealDamage = function(_, _, damage, _, school)
    RAW[#RAW + 1] = damage
    SCHOOLS[#SCHOOLS + 1] = school
end
local stock_query = WorldDBQuery
WorldDBQuery = function(sql)
    if sql:find("dmg_type1") then
        return { GetUInt32 = function() return 2 end }
    end
    return stock_query(sql)
end
SLOTS[17] = weapon(19)
NOW = NOW + 5000
local raw = #RAW
msg("SHOT\t777\t0\t0\t1")
assert(land() == 1 and #CASTS == n + 7 and #RAW == raw, "a wand's bolt is one cast, and no raw damage")
assert(CASTS[n + 7].spell == 857612 and CASTS[n + 7].damage == 300,
    "the wand's own roll (K.WAND_DAMAGE, no draw) in its school, fire: " .. CASTS[n + 7].damage .. " "
    .. CASTS[n + 7].spell)
assert(CASTS[n + 7].triggered == true, "triggered: the client takes it for no cast by hand")
NOW = NOW + 5000
msg("LOOSE\t0")
msg("ARROW\t777\t1")
assert(#CASTS == n + 8 and CASTS[n + 8].damage == 450, "an unguided bolt on the head: " .. CASTS[#CASTS].damage)
-- With that spell not loaded, or its cast an error, the bolt still lands, once, in its school.
local ready = RUSTWRATH_SOULS.strike_spell.wand_ready
RUSTWRATH_SOULS.strike_spell.wand_ready = {}
NOW = NOW + 5000
msg("SHOT\t777\t0\t0\t1")
assert(land() == 1 and #CASTS == n + 8 and #RAW == raw + 1 and RAW[raw + 1] == 300 and SCHOOLS[#SCHOOLS] == 2,
    "no spell: raw damage in its school")
RUSTWRATH_SOULS.strike_spell.wand_ready = ready
local cast_custom = player.CastCustomSpell
player.CastCustomSpell = function() error("refused") end
NOW = NOW + 5000
msg("SHOT\t777\t0\t0\t1")
assert(land() == 1 and #RAW == raw + 2 and RAW[raw + 2] == 300, "a failed cast: raw damage")
player.CastCustomSpell = cast_custom
-- Each school's row: its own mask, ranged like the shot's, and no spell power on top.
for school = 1, 6 do
    local row = RUSTWRATH_SOULS.strike_spell.wand_row(school)
    assert(row.SchoolMask == ({ "2", "4", "8", "16", "32", "64" })[school], "school " .. school .. ": " .. row.SchoolMask)
    assert(row.DefenseType == "3" and tonumber(row.AttributesEx3) == 0x20040000, "row " .. school)
end
while #CASTS > n + 6 do table.remove(CASTS) end -- keeps the indices below
WorldDBQuery = stock_query
SLOTS[17] = weapon(2)
NOW = NOW + 5000

-- shots_wear_down_stance: an arrow takes 3 stance times its draw's multiplier, a headshot half as
-- much again, a wand's bolt 3. Enough of them break the creature, and the next shot hits harder.
do
    RustWrathCharms = false -- not loaded (the mock makes any other name a function)
    local managed = RUSTWRATH_SOULS.skill_api.managed()
    local function near(a, b) return math.abs(a - b) < 1e-6 end
    local function stand(stance)
        managed["777"] = { guid = 777, stance = stance, stance_max = stance, next_at = NOW + 1e9 }
        return managed["777"]
    end
    local function shoot(text)
        NOW = NOW + 2500
        msg(text)
        land()
    end
    local m = stand(1000)
    shoot("SHOT\t777\t1000\t0\t1")
    assert(near(m.stance, 1000 - 5.1), "a full draw takes 5.1 stance: " .. 1000 - m.stance)
    m = stand(1000)
    shoot("SHOT\t777\t1000\t1\t1")
    assert(near(m.stance, 1000 - 7.65), "a headshot takes 7.65: " .. 1000 - m.stance)
    SLOTS[17] = weapon(19)
    m = stand(1000)
    shoot("SHOT\t777\t0\t0\t1")
    assert(near(m.stance, 997), "a wand's bolt takes 3: " .. 1000 - m.stance)
    m = stand(1000)
    shoot("SHOT\t777\t0\t1\t1")
    assert(near(m.stance, 995.5), "a wand's headshot takes 4.5: " .. 1000 - m.stance)
    SLOTS[17] = weapon(2)
    -- The swing is what it was: 10 at 100 % motion value.
    m = stand(1000)
    NOW = NOW + 5000
    msg("HIT\t100\t777\t1")
    assert(near(m.stance, 990), "a swing still takes 10: " .. 1000 - m.stance)
    m = stand(32)
    SENT = {}
    local function broken()
        local count = 0
        for _, text in ipairs(SENT) do
            if text:find("^BROKEN\t777") then count = count + 1 end
        end
        return count
    end
    creature.GetPlayersInRange = function() return { player } end
    for shot = 1, 5 do
        NOW = NOW - 1500 -- a second apart
        assert(m.broken_until == nil, "not broken before shot " .. shot)
        shoot("SHOT\t777\t1000\t1\t1")
    end
    assert(m.broken_until, "five headshots break a stance of 32")
    local fifth = CASTS[#CASTS].damage
    NOW = NOW - 1500
    shoot("SHOT\t777\t1000\t1\t1")
    assert(near(CASTS[#CASTS].damage, math.floor(fifth * 1.35 + 0.5)),
        "a broken creature takes 35 % more: " .. CASTS[#CASTS].damage .. " after " .. fifth)
    assert(broken() == 1, "the break is told once: " .. broken())
    creature.GetPlayersInRange = nil
    managed["777"] = nil
    NOW = NOW + 5000
end

-- Hiding. Crouched and out of combat the player hides on the next tick; a draw, a release and an
-- arrow in the air keep the hiding, and the arrow that lands ends it with a sneak attack.
local HIDE = 16122
local function tick()
    NOW = NOW + 250
    for _, fn in ipairs(TICKS or {}) do fn() end
end
assert(TICKS and #TICKS >= 1, "the script's tick is registered")
msg("CROUCH\t1")
tick()
assert(AURAS[HIDE], "a crouched player hides")
local function sneaks()
    local count = 0
    for _, text in ipairs(SENT) do
        if text:find("^SNEAK") then count = count + 1 end
    end
    return count
end
local before = sneaks()
NOW = NOW + 5000
msg("SHOT\t777\t1000\t0\t0")
assert(#TIMERS == 1 and AURAS[HIDE], "the release keeps the hiding")
tick()
assert(AURAS[HIDE], "the flight keeps the hiding")
local c = #CASTS
land()
assert(#CASTS == c + 1 and CASTS[c + 1].damage == 850, "the arrow from hiding is a sneak attack (x2.5): "
    .. tostring(CASTS[c + 1] and CASTS[c + 1].damage))
assert(sneaks() == before + 1, "the sneak attack is told")
assert(not AURAS[HIDE], "the hit that lands ends the hiding")
-- Two arrows from hiding: the first gives the player away, the second is a plain hit.
NOW = NOW + 6000
tick()
assert(AURAS[HIDE], "hidden again after the cooldown")
before = sneaks()
msg("SHOT\t777\t1000\t0\t0")
NOW = NOW + 800
msg("SHOT\t777\t800\t0\t0")
assert(#TIMERS == 2 and AURAS[HIDE], "two arrows in the air, still hidden")
c = #CASTS
land()
assert(#CASTS == c + 2 and sneaks() == before + 1, "only the first arrow is a sneak attack")
assert(CASTS[c + 2].damage == 200, "the second lands plain (0.8 of a draw, the roll itself): " .. tostring(CASTS[c + 2].damage))
-- An arrow that finds nothing keeps the hiding.
NOW = NOW + 6000
tick()
assert(AURAS[HIDE], "hidden once more")
SEEN = false
msg("SHOT\t777\t1000\t0\t0")
land()
assert(AURAS[HIDE], "an arrow into scenery keeps the hiding")
SEEN = true
NOW = NOW + 5000
msg("SHOT\t777\t1000\t0\t0")
creature.IsAlive = function() return false end
land()
creature.IsAlive = function() return true end
assert(AURAS[HIDE], "an arrow that misses keeps the hiding")
-- A swing: standing up for it would end the hiding, so the client stays crouched; the hit that
-- lands ends it, as a sneak attack.
before = sneaks()
c = #CASTS
NOW = NOW + 2000
msg("HIT\t100\t777\t1")
assert(#CASTS == c + 1 and sneaks() == before + 1, "a swing from hiding is a sneak attack")
assert(not AURAS[HIDE], "the swing that lands ends the hiding")

-- The client names its projectile's speed: two yards at 40 yd/s is 50 ms after the release.
msg("CROUCH\t0")
NOW = NOW + 6000
TIMERS = {}
msg("SHOT\t777\t1000\t0\t0\t40")
assert(#TIMERS == 1 and TIMERS[1].ms == 170, "the flight is timed at the client's speed: "
    .. tostring(TIMERS[1] and TIMERS[1].ms))
land()
-- A speed out of all reason is held to the bounds (600 yd/s: 3 ms).
NOW = NOW + 6000
msg("SHOT\t777\t1000\t0\t0\t999999")
assert(TIMERS[1].ms == 123, "a wild speed is bounded: " .. tostring(TIMERS[1] and TIMERS[1].ms))
land()

-- The unguided shot: LOOSE keeps it, ARROW lands it, once.
NOW = NOW + 6000
c = #CASTS
msg("ARROW\t777\t0")
assert(#CASTS == c, "no shot in the air, no hit")
msg("LOOSE\t1000")
assert(#CASTS == c and #TIMERS == 0, "loosing lands nothing and times nothing")
msg("LOOSE\t1000")
NOW = NOW + 400
msg("ARROW\t777\t1")
assert(#CASTS == c + 1 and CASTS[c + 1].spell == 857606, "the arrow lands as the shot spell")
assert(CASTS[c + 1].damage == 510, "a full draw on the head (1.7 x 1.5): " .. tostring(CASTS[c + 1].damage))
msg("ARROW\t777\t0")
assert(#CASTS == c + 1, "one loosed shot lands once (the second LOOSE was too soon)")
-- An arrow at a unit that is not there spends the shot.
NOW = NOW + 6000
msg("LOOSE\t1000")
msg("ARROW\t999\t0")
msg("ARROW\t777\t0")
assert(#CASTS == c + 1, "an arrow on nothing lands nothing and is spent")
-- A loosed shot that struck nothing is forgotten.
NOW = NOW + 6000
msg("LOOSE\t1000")
NOW = NOW + 9500
msg("ARROW\t777\t0")
assert(#CASTS == c + 1, "an arrow nine seconds late is no hit")
-- From hiding: loosing and the flight keep the hiding, the arrow that strikes ends it.
msg("CROUCH\t1")
NOW = NOW + 6000
tick()
assert(AURAS[HIDE], "hidden for the unguided shot")
before = sneaks()
msg("LOOSE\t0")
NOW = NOW + 1500
tick()
assert(AURAS[HIDE], "the unguided flight keeps the hiding")
msg("ARROW\t777\t0")
assert(#CASTS == c + 2 and CASTS[c + 2].damage == 350, "a tap from hiding (0.7 x 2.5): "
    .. tostring(CASTS[c + 2] and CASTS[c + 2].damage))
assert(sneaks() == before + 1 and not AURAS[HIDE], "the hit is a sneak attack and ends the hiding")

-- The client names its fire clip's release time: 400 ms, then two yards at 40 yd/s.
msg("CROUCH\t0")
NOW = NOW + 6000
TIMERS = {}
msg("SHOT\t777\t1000\t0\t0\t40\t400")
assert(#TIMERS == 1 and TIMERS[1].ms == 450, "the release is the client's: " .. tostring(TIMERS[1] and TIMERS[1].ms))
land()
NOW = NOW + 6000
msg("SHOT\t777\t1000\t0\t0\t40\t99999")
assert(TIMERS[1].ms == 1550, "a wild release is bounded: " .. tostring(TIMERS[1] and TIMERS[1].ms))
land()

-- Each arrow lands its own shot: a weak one that is still in the air does not lend its draw to
-- the full one that strikes first, and each lands once.
NOW = NOW + 6000
c = #CASTS
msg("LOOSE\t300\t11")
NOW = NOW + 6000
msg("LOOSE\t1000\t12")
msg("ARROW\t777\t0\t12")
assert(#CASTS == c + 1 and CASTS[c + 1].damage == 340, "the second arrow lands its own full draw: "
    .. tostring(CASTS[c + 1] and CASTS[c + 1].damage))
msg("ARROW\t777\t0\t12")
assert(#CASTS == c + 1, "an arrow lands once")
msg("ARROW\t777\t0\t99")
assert(#CASTS == c + 1, "an arrow whose shot was never loosed lands nothing")
msg("ARROW\t777\t0\t11")
assert(#CASTS == c + 2 and CASTS[c + 2].damage == 163, "the first arrow lands its own weak draw: "
    .. tostring(CASTS[c + 2] and CASTS[c + 2].damage))
-- A shot refused for the pace keeps nothing, so its arrow takes no other shot's place.
NOW = NOW + 6000
msg("LOOSE\t1000\t21")
msg("LOOSE\t1000\t22")
msg("ARROW\t777\t0\t22")
assert(#CASTS == c + 2, "the refused shot's arrow lands nothing")
msg("ARROW\t777\t0\t21")
assert(#CASTS == c + 3, "the shot that was taken still lands")
-- A hasted bow's full draw is a full one: 500 ms after the last shot, at up to 2.5 times the speed.
NOW = NOW + 6000
msg("LOOSE\t1000\t31")
msg("ARROW\t777\t0\t31")
NOW = NOW + 700
msg("LOOSE\t1000\t32")
msg("ARROW\t777\t0\t32")
assert(#CASTS == c + 5 and CASTS[c + 5].damage == 340, "a fast full draw is not cut down: "
    .. tostring(CASTS[c + 5] and CASTS[c + 5].damage))
-- A draw is still no fuller than its time allows at the fastest: a 1 s weapon's shot 320 ms
-- after the last is 0.8 of a draw, exactly the roll.
NOW = NOW + 6000
TAB = string.char(9)
FIELDS[6 + 0x3A] = 1000
msg("LOOSE" .. TAB .. "1000" .. TAB .. "35")
msg("ARROW" .. TAB .. "777" .. TAB .. "0" .. TAB .. "35")
NOW = NOW + 320
msg("LOOSE" .. TAB .. "1000" .. TAB .. "36")
msg("ARROW" .. TAB .. "777" .. TAB .. "0" .. TAB .. "36")
FIELDS[6 + 0x3A] = 2000
assert(#CASTS == c + 7 and CASTS[c + 7].damage == 200, "a draw is no fuller than its time allows: "
    .. tostring(CASTS[c + 7] and CASTS[c + 7].damage))
c = c + 2
-- The dead loose nothing, and an arrow in the air when its shooter died lands nothing.
NOW = NOW + 6000
msg("LOOSE\t1000\t41")
player.IsAlive = function() return false end
msg("ARROW\t777\t0\t41")
assert(#CASTS == c + 5, "a dead shooter's arrow lands nothing")
NOW = NOW + 6000
TIMERS = {}
msg("SHOT\t777\t1000\t0\t0\t40")
msg("LOOSE\t1000\t42")
assert(#TIMERS == 0, "the dead loose no shot")
player.IsAlive = function() return true end
msg("ARROW\t777\t0\t42")
assert(#CASTS == c + 5, "nor was the dead one's LOOSE kept")

-- The S01 build: a main-hand swing is the server's own auto-attack (Unit:SoulsMeleeHit), so the
-- core grants its rage, runs its queued strike and procs; the script must do neither again. The
-- off hand still lands through the strike spell, and a refused native swing falls back to raw
-- damage.
local MELEE, POWERS, QUEUED = {}, {}, 0
player.ModifyPower = function(_, amount) POWERS[#POWERS + 1] = amount end
player.GetCurrentSpell = function() QUEUED = QUEUED + 1; return nil end
player.SoulsMeleeHit = function(_, target, damage, crit)
    MELEE[#MELEE + 1] = { target = target, damage = damage, crit = crit }
    return true
end
NOW = NOW + 6000
local native_cast = #CASTS
msg("HIT\t100\t777\t1")
assert(#MELEE == 1 and MELEE[1].damage == 100 and MELEE[1].crit == false,
    "the main hand is the native swing: " .. tostring(MELEE[1] and MELEE[1].damage))
assert(#CASTS == native_cast, "no strike spell when the core swings")
assert(QUEUED == 0, "the core runs the queued strike, the script does not")
assert(#POWERS == 0, "the core grants the rage, the script does not")
NOW = NOW + 1000
msg("HIT\t100\t777\t1\toff")
assert(#MELEE == 1 and #CASTS == native_cast + 1 and CASTS[native_cast + 1].spell == 857603,
    "the off hand stays on the strike spell")
assert(#POWERS == 1, "the off hand still earns the script's rage")
-- The script's own crit is doubled before the swing and marked on it.
FIELDS[6 + 0x8E + 0x371] = 100
NOW = NOW + 1000
msg("HIT\t100\t777\t1")
assert(MELEE[2] and MELEE[2].damage == 200 and MELEE[2].crit == true,
    "a crit is doubled and told to the core: " .. tostring(MELEE[2] and MELEE[2].damage))
FIELDS[6 + 0x8E + 0x371] = 0
-- A core that refuses the swing (stunned, casting, dead target) lands it raw, and the script
-- grants that hit its own rage.
player.SoulsMeleeHit = function() return false end
local raw_before = #RAW
NOW = NOW + 1000
msg("HIT\t100\t777\t1")
assert(#RAW == raw_before + 1, "a refused native swing lands raw: " .. #RAW)
assert(#POWERS == 2, "and earns the script's rage again")
player.SoulsMeleeHit = function(_, target, damage, crit) return true end

-- The wand on the S01 build asks DealDamage for the wand's own Shoot spell (item spell 1), so
-- the bolt procs what a stock Shoot procs; before the build, and with no spell, it is the
-- school's own wand spell.
local CALLS = {}
player.DealDamage = function(_, _, damage, _, school, spell)
    CALLS[#CALLS + 1] = { damage = damage, school = school, spell = spell }
    RAW[#RAW + 1] = damage
end
local wand = weapon(19)
wand.GetEntry = function() return 1942 end
wand.GetSpellId = function(_, index) return index == 0 and 5019 or 0 end
RUSTWRATH_SOULS.wand_schools[1942] = 2 -- fire, as item_template dmg_type1 would read
SLOTS[17] = wand
ALE_RUSTWRATH_S01 = 1
NOW = NOW + 6000
msg("SHOT\t777\t0\t0\t1")
assert(land() == 1, "the wand bolt lands")
assert(#CALLS == 1 and CALLS[1].damage == 300 and CALLS[1].school == 2 and CALLS[1].spell == 5019,
    "the S01 wand asks for its Shoot: " .. tostring(CALLS[1] and CALLS[1].spell))
ALE_RUSTWRATH_S01 = nil
NOW = NOW + 6000
msg("SHOT\t777\t0\t0\t1")
assert(land() == 1 and #CALLS == 1 and CASTS[#CASTS].spell == 857612 and CASTS[#CASTS].damage == 300,
    "an older server casts the school's wand spell")
ALE_RUSTWRATH_S01 = 1
wand.GetSpellId = function() return 0 end
NOW = NOW + 6000
msg("SHOT\t777\t0\t0\t1")
assert(land() == 1 and #CALLS == 1 and CASTS[#CASTS].spell == 857612, "a wand with no Shoot casts it too")
ALE_RUSTWRATH_S01 = nil
SLOTS[17] = weapon(2)

-- S02-04: the server's Souls state. Everything above ran without the player methods (an older
-- server) and every wrapper was a no-op; now they exist and each answer is the server's.
local TUNING, ASKED = nil, {}
player.SetRWSoulsTuning = function(_, tuning) TUNING = tuning end
msg("MODE\t1")
-- The push is the player's tuning (the Stamina curve and the equip load tier's numbers), a copy
-- of RWSouls.TUNING with those overrides, not the table itself.
assert(type(TUNING) == "table" and TUNING.hit_cost == RWSouls.TUNING.hit_cost
    and TUNING.max_stamina == RWSouls.max_stamina_for(player)
    and TUNING.roll_cost and TUNING.iframe_ms and TUNING.regen_per_second,
    "the tuning is pushed when Souls is turned on")

-- An accepted swing asks about its target and stamina cost, and lands.
player.ValidateRWSoulsHit = function(_, target, cost)
    ASKED.hit = { target = target, cost = cost }
    return true
end
NOW = NOW + 6000
local c0 = #CASTS
msg("HIT\t100\t777\t1\toff")
assert(#CASTS == c0 + 1 and ASKED.hit.target == creature and ASKED.hit.cost == RWSouls.TUNING.hit_cost,
    "the server checks the swing's target and cost")
-- Refused: nothing lands and the client's bar flashes.
player.ValidateRWSoulsHit = function() return false end
NOW = NOW + 6000
c0 = #CASTS
msg("HIT\t100\t777\t1\toff")
assert(#CASTS == c0 and SENT[#SENT] == "REFUSED\tstamina", "a refused swing lands nothing")

-- A new roll is the server's too: refused, it is dropped; accepted, it goes on.
local ROLLS = 0
player.StartRWSoulsRoll = function() ROLLS = ROLLS + 1; return false end
msg("ROLL\t1")
assert(ROLLS == 1 and SENT[#SENT] == "REFUSED\tstamina", "a refused roll is dropped")
player.StartRWSoulsRoll = function() ROLLS = ROLLS + 1; return true end
msg("ROLL\t1")
assert(ROLLS == 2, "an accepted roll goes on")

-- The i-frame window is judged at the strike's deadline and the poise buffer can break.
player.InRWSoulsIFrames = function(_, when) ASKED.iframes = when; return false end
player.TakeRWSoulsHit = function(_, damage) ASKED.poise = damage; return true end
assert(RWSouls.in_iframes(player, 1234) == false and ASKED.iframes == 1234,
    "the window is asked at the deadline")
assert(RWSouls.take_hit(player, 20) == true and ASKED.poise == 20, "the poise buffer answers")
player.GetRWSoulsStamina = function() return 55 end
assert(RWSouls.stamina(player) == 55, "the stamina pool is readable")

-- Equip load (owner 2026-12-10): the gear's weight against a Stamina-grown capacity sets the
-- tier, the tier the core's regen, i-frames and roll cost, and overloaded a slow walk.
local function armour(sub)
    return object({ GetClass = function() return 4 end, GetSubClass = function() return sub end })
end
local function dress(sub, main, off, ranged)
    for slot in pairs(SLOTS) do SLOTS[slot] = nil end
    for _, slot in ipairs({ 0, 2, 4, 5, 6, 7, 8, 9 }) do SLOTS[slot] = armour(sub) end
    SLOTS[14], SLOTS[15], SLOTS[16], SLOTS[17] = armour(1), main, off, ranged
end
local STA = 1000
player.GetStat = function(_, stat) return stat == 2 and STA or (stat == 0 and 50 or 0) end
local SPEED, BACK, MOUNTED = 7, 4.5, false
player.GetSpeed = function(_, kind) return kind == 2 and BACK or SPEED end
player.SetSpeed = function(_, kind, rate)
    if kind == 2 then BACK = rate * 4.5 else SPEED = rate * 7 end
end
player.IsMounted = function() return MOUNTED end
local function last(prefix)
    for i = #SENT, 1, -1 do
        if SENT[i]:sub(1, #prefix) == prefix then return SENT[i] end
    end
end
msg("CROUCH\t0")
msg("ROLL\t0")         -- the ROLL steps above left a roll running

dress(1, weapon(10), nil, weapon(19))              -- cloth, a staff and a wand
tick()
assert(last("LOAD"):match("^LOAD\t%d\t%d+\tlight$"), "cloth is light: " .. last("LOAD"))
assert(TUNING.regen_per_second == 30 and TUNING.iframe_ms == 700 and TUNING.roll_cost == 25,
    "light: regen +50 %, the longest i-frames")
dress(4, weapon(5, 17), nil, weapon(16))           -- plate, a two-handed mace, a thrown weapon
tick()
local score = tonumber(last("LOAD"):match("^LOAD\t(%d+)\t%d+\theavy$"))
assert(score and score >= 27 and score <= 37, "plate with a two-hander is heavy, in the old heavy band")
assert(TUNING.regen_per_second == 16 and TUNING.iframe_ms == 450 and TUNING.roll_cost == 30,
    "heavy: regen -20 %, fewer i-frames")
-- The Stamina curve: more Stamina carries more, and the max stamina rises with it.
dress(4, weapon(7), armour(6), weapon(16))         -- plate, a sword and a shield
tick()
local max_before = TUNING.max_stamina
assert(RWSouls.equip_load(player).tier == "heavy", "plate and a shield at 1000 Stamina is heavy")
STA = 3000
tick()
assert(RWSouls.equip_load(player).tier == "medium" and TUNING.max_stamina > max_before
    and TUNING.regen_per_second == 20, "at 3000 Stamina it is medium, with more max stamina")

-- Overloaded: the roll is refused (the core's cost is past any pool, and the script refuses the
-- dodge itself), and the run is a walk, forward and back.
STA = 800
dress(4, weapon(5, 17), weapon(5, 17), weapon(3)) -- Titan's Grip: two 2H maces and a gun
tick()
assert(last("LOAD"):match("\toverloaded$") and TUNING.roll_cost == 100000, "overloaded")
assert(math.abs(SPEED - 2.8) < 0.01 and math.abs(BACK - 2.8) < 0.01, "overloaded walks: " .. SPEED)
local rolls = ROLLS
msg("SWING\tHeavyRollFront")
assert(ROLLS == rolls and SENT[#SENT] == "REFUSED\toverloaded", "an overloaded roll is refused")
-- A mount carries the load: its speed is the core's and stays; dismounted, the walk is back.
MOUNTED, SPEED, BACK = true, 14, 9
tick()
assert(SPEED == 14 and BACK == 9, "a mount is not slowed")
MOUNTED, SPEED, BACK = false, 7, 4.5
tick()
assert(math.abs(SPEED - 2.8) < 0.01, "dismounted, the walk again")
-- The core recomputing the speed (an aura ending) does not lift the walk.
SPEED = 7
tick()
assert(math.abs(SPEED - 2.8) < 0.01, "the walk is held against the core's recompute")
-- Dead, the ghost runs free: the walk is lifted; brought back, the walk again.
player.IsAlive = function() return false end
tick()
assert(SPEED == 7 and BACK == 4.5, "a ghost is not slowed: " .. SPEED .. " " .. BACK)
-- The core's own ghost speed (set before the tick saw the death) is kept, not overwritten.
player.IsAlive = function() return true end
tick()
assert(math.abs(SPEED - 2.8) < 0.01, "alive again, the walk is back")
player.IsAlive = function() return false end
SPEED, BACK = 10.5, 6.75
tick()
assert(SPEED == 10.5 and BACK == 6.75, "the core's ghost speed stays: " .. SPEED)
player.IsAlive = function() return true end
SPEED, BACK = 7, 4.5
tick()
assert(math.abs(SPEED - 2.8) < 0.01, "resurrected, the walk again")
-- Lighter again: the run comes back.
dress(1, weapon(10), nil, nil)
tick()
assert(SPEED == 7 and BACK == 4.5, "the run is restored: " .. SPEED .. " " .. BACK)

-- The chat line: a weapon swap back and forth across a tier line says the first change at once,
-- then nothing until the gap is up, then the tier it settled on.
local SAID = {}
player.SendBroadcastMessage = function(_, text) SAID[#SAID + 1] = text end
STA = 1000
NOW = NOW + 10000
tick()                                             -- the light tier above is said, if pending
NOW = NOW + 10000
SAID = {}
dress(4, weapon(7), armour(6), weapon(16))         -- heavy
tick()
assert(#SAID == 1 and SAID[1]:find("Heavy", 1, true), "the first change is said at once")
for _ = 1, 3 do
    dress(1, weapon(10), nil, nil)                 -- light
    tick()
    dress(4, weapon(7), armour(6), weapon(16))     -- heavy
    tick()
end
dress(1, weapon(10), nil, nil)
tick()
assert(#SAID == 1, "swaps inside the gap say nothing: " .. #SAID)
NOW = NOW + 8000
tick()
assert(#SAID == 2 and SAID[2]:find("Light", 1, true), "the settled tier is said after the gap")
NOW = NOW + 8000
tick()
assert(#SAID == 2, "an unchanged tier is not said again")

-- A dodge's start (SWING) is the core's roll; a roll attack or a swing is not.
rolls = ROLLS
for _, action in ipairs({ "RollFront", "LightRollBack", "MediumRollLeft", "Backstep" }) do
    msg("SWING\t" .. action)
end
assert(ROLLS == rolls + 4, "every dodge row starts the core's roll")
for _, action in ipairs({ "RollAttack", "LightRollAttack", "BackstepAttack", "Light1" }) do
    msg("SWING\t" .. action)
end
assert(ROLLS == rolls + 4, "attacks are no roll")

-- Alchemy's Vigor counts in the core's regen too (the client follows that pool).
RUSTWRATH_SOULS.modify(player, "regen", 150, 5000)
tick()
assert(TUNING.regen_per_second == 45, "light and Vigor: " .. TUNING.regen_per_second)
NOW = NOW + 6000
tick()
assert(TUNING.regen_per_second == 30, "Vigor ended")

print("souls shot: all ok")
