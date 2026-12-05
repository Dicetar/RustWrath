--[[
RustWrath alchemy, wave 3a: catalog section C, "Movement, space and position". ALE (Eluna) Lua 5.2,
live: no core rebuild, no restart.

Design: docs/architecture/alchemy-essence-mixing.md. Effect list and verdicts:
.scratch/project-b/research/alchemy-effect-catalog.md and feasibility-A-E.md, section C. Every GO
and SIMPLIFY row is here. Skipped: C8 Rooftop Climber (HARD: slope climbing is client physics),
C41 Runaway (GO+C: waits for wave 9), C47 Unwalled (NO: 3.3.5 has no unit collision), C48 Slick
Footing (HARD: client physics).

Rows marked with a dagger in the feasibility (C2 Receding Border, C25 Empty Pair) move a player by an untested
server spline. Here they move CREATURES by MoveTo / MoveFollow; a PLAYER gets a simpler fallback
(a knockback hop away, or a pull back to the partner), never a spline or charm.

How it plugs in (the engine's Extension API, end of rustwrath_alchemy_effects.lua):
- One data row per effect is appended to RUSTWRATH_ALCHEMY_DATA.effects.
- E.define(id, apply, ward) gives each effect its behaviour: (unit, strength, amount, ms, brew).
- Spell shapes are this file's fixed ids 858400 + n (block 858400-858499). Never reuse or renumber
  an id; append new shapes at the end of the block.
- Every damage and heal rewrite goes through E.on_damage / E.on_heal (one dispatcher each, below).
  Other hooks are registered once at load: spell cast (5), text emote (24), login (3), melee swing
  marks (69 / creature 10, observe only), area trigger (server 24) and weather change (server 25).

Movement tools: teleports are Unit:NearTeleport; pushes and pulls are knockbacks the unit casts on
itself (the engine's knock_1..4 KNOCK_BACK_DEST shapes aimed at a point, so players are moved by
the stock knockback packet the client already handles, creatures by MoveKnockbackFrom); lifts are
this file's KNOCK_BACK shape with a custom vertical speed. Ground heights come from Map:GetHeight,
which in ALE only sees terrain (it searches from MAX_HEIGHT), so a destination far from the terrain
keeps the unit's own height.

Commands (no new player spells): text emotes. /clap Clap Swap, /beckon Shadow Exchange, /wave Anchor
Travel, /gasp Six-Second Snapback, /point Far Hand, /salute Slingshot (Bungee Tether's ward).

Rules kept throughout: state lives in tables keyed by GUID string with an end time and is swept by
a janitor; hook objects are never kept (GUIDs are, refetched on the unit's own map); every side
effect of a hook runs from a timer, not inside the hook; aura shapes cast from a timer always carry
a positive duration and only while their effect still runs; damage this file emits is labelled (a
nuke shape the victim casts on itself) and does not re-enter our handlers (EMIT guard).
]]

local E = RUSTWRATH_ALCHEMY_EFFECTS
local DATA = RUSTWRATH_ALCHEMY_DATA

local function log(text)
    PrintInfo("[alchemy w3 motion] " .. tostring(text))
end

if type(E) ~= "table" or type(E.define) ~= "function" or type(E.shape) ~= "function"
    or type(E.on_damage) ~= "function" or type(E.on_heal) ~= "function" or type(E.cast) ~= "function" then
    log("effect engine (rustwrath_alchemy_effects.lua) with the Extension API is not loaded: wave 3a skipped")
    return
end
if type(DATA) ~= "table" or type(DATA.effects) ~= "table" then
    log("RUSTWRATH_ALCHEMY_DATA.effects (rustwrath_alchemy_data.lua) is missing: wave 3a skipped")
    return
end

-- Constants ---------------------------------------------------------------------------------------

local C = {
    BASE = 858400,
    PHYSICAL = 1, FIRE = 4, NATURE = 8, FROST = 16, ALL = 127,
    TRIGGER = 12999, -- World Invisible Trigger: stake casters
    TIMED_DESPAWN = 3,
    DEBUFF = "(`Attributes` | 67108864 | 2147483648)", -- AURA_IS_DEBUFF | NO_AURA_CANCEL
    NOCANCEL = "(`Attributes` | 2147483648)",
    BALL_PHASE = 536870912, -- phase bit 29: Lost-Hope Ball's private "dance floor"
    EGG_PHASE = 1048576, -- phase bit 20: Eggshell's holding phase (rustwrath_alchemy_w3_control.lua)
    MOUND = 15712, -- creature_template "Dirt Mound": Earth Swim's TRANSFORM (display 15294)
    IN_FLIGHT = 256, -- UNIT_STATE_IN_FLIGHT (taxi)
    FOLLOW_MOTION = 14,
    GRAVITY = 19.29,
    EMOTE = { clap = 24, beckon = 7, wave = 101, gasp = 43, point = 72, salute = 78 },
    RAIN = { [3] = true, [4] = true, [5] = true, [86] = true, [90] = true }, -- WeatherState
    PLATE = 4, -- ITEM_SUBCLASS_ARMOR_PLATE
    CHEST_SLOT = 4,
    HERBALISM = 182, MINING = 186,
}

-- Small helpers (U) -------------------------------------------------------------------------------

local U = {}

local function now()
    return GetCurrTime()
end

local function key(u)
    return tostring(u:GetGUID())
end

local function pct(s, per, cap)
    return E.pct(s, per, cap)
end

-- A state's window: the base's duration, at least 2 s, at most `cap` (default 10 min).
local function span(d, cap)
    return math.max(2000, math.min(d or 30000, cap or 600000))
end

local function flat(ax, ay, bx, by)
    return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

-- A unit on `from`'s map by GUID (players and creatures only), or nil.
function U.fetch(from, guid)
    if not from or not guid then
        return nil
    end
    local map = from:GetMap()
    local o = map and map:GetWorldObject(guid)
    if o then
        local t = o:GetTypeId()
        if t == 3 or t == 4 then
            return o
        end
    end
    return nil
end

-- Runs fn(unit) on the unit's own update, `ms` from now.
function U.later(u, ms, fn)
    u:RegisterEvent(function(_, _, _, x)
        local ok, err = pcall(fn, x)
        if not ok then
            log("timer: " .. tostring(err))
        end
    end, math.max(1, math.floor(ms)), 1)
end

-- A repeating poll per unit and tag (the wave 2 pattern). A new poll with the same tag replaces the
-- old one. fn(unit, n) returning false stops it; done(unit) runs when it stops.
-- Generations come from one counter that is never reset: a timer left from an ended poll can never
-- match a later one.
local GEN, GEN_SEQ = {}, 0
function U.every(u, tag, ms, total, fn, done)
    local k = key(u) .. ":" .. tag
    GEN_SEQ = GEN_SEQ + 1
    local gen = GEN_SEQ
    GEN[k] = { gen = gen, until_ = now() + total + 10000 }
    local reps = math.max(1, math.floor(total / ms))
    local n = 0
    u:RegisterEvent(function(ev, _, _, x)
        local g = GEN[k]
        if not g or g.gen ~= gen then
            x:RemoveEventById(ev)
            return
        end
        n = n + 1
        local ok, r = pcall(fn, x, n)
        if not ok then
            log(tag .. ": " .. tostring(r))
        end
        if not ok or r == false or n >= reps then
            if not ok or r == false then
                x:RemoveEventById(ev)
            end
            GEN[k] = nil
            if done then
                local ok2, e2 = pcall(done, x)
                if not ok2 then
                    log(tag .. " end: " .. tostring(e2))
                end
            end
        end
    end, ms, reps)
end

-- Every living player and creature within `r` of `c`, without `c` and without triggers.
function U.near(c, r)
    local out, me = {}, key(c)
    for _, p in ipairs(c:GetPlayersInRange(r) or {}) do
        if key(p) ~= me then
            table.insert(out, p)
        end
    end
    for _, m in ipairs(c:GetCreaturesInRange(r) or {}) do
        if key(m) ~= me and m:GetEntry() ~= C.TRIGGER and not m:IsTrigger() then
            table.insert(out, m)
        end
    end
    return out
end

-- Units hostile to `c` within `r`, without triggers. Hostile only (the range searchers' hostile
-- filter): "unfriendly" also takes in neutral town folk, critters and yellow mobs.
function U.foes(c, r)
    local out = {}
    for _, p in ipairs(c:GetPlayersInRange(r, 1) or {}) do
        table.insert(out, p)
    end
    for _, m in ipairs(c:GetCreaturesInRange(r, 0, 1) or {}) do
        if m:GetEntry() ~= C.TRIGGER and not m:IsTrigger() and not m:IsDead() then
            table.insert(out, m)
        end
    end
    return out
end

-- A creature a player owns (its pet, guardian or totem), or nil for a world creature.
function U.owned_by_player(m)
    local o = m:GetTypeId() == 3 and m:GetOwner()
    return o and o:GetTypeId() == 4 and o or nil
end

-- May `p` (a player) move `o` around? Players of its group, its own servants, and creatures
-- hostile to it; never a world NPC that is friendly or neutral (vendors, quest givers, guards stay
-- where they stand). Always in line of sight, so a swap can't reach into a sealed room.
function U.may_displace(p, o)
    if not p or not o or key(p) == key(o) or o:IsDead() then
        return false
    end
    if p:GetTypeId() == 4 and not p:IsWithinLoS(o) then
        return false
    end
    if p:GetTypeId() ~= 4 then
        return true -- a creature bearer: only its brewer/partner links lead here
    end
    if o:GetTypeId() == 4 then
        return p:IsInSameRaidWith(o) or p:IsInSameGroupWith(o)
    end
    local owner = U.owned_by_player(o)
    if owner then
        return key(owner) == key(p)
    end
    for _, m in ipairs(p:GetCreaturesInRange(p:GetDistance(o) + 2, o:GetEntry(), 1) or {}) do
        if key(m) == key(o) then
            return true
        end
    end
    return false
end

function U.friends(c, r)
    local out, me = {}, key(c)
    for _, v in ipairs(c:GetFriendlyUnitsInRange(r) or {}) do
        if key(v) ~= me and v:GetEntry() ~= C.TRIGGER and not v:IsDead() then
            table.insert(out, v)
        end
    end
    return out
end

function U.nearest(c, list)
    local best, bd
    for _, v in ipairs(list) do
        local d = c:GetDistance(v)
        if not bd or d < bd then
            best, bd = v, d
        end
    end
    return best, bd
end

function U.tell(p, text)
    if p and p:GetTypeId() == 4 then
        p:SendBroadcastMessage("|cffb07cff[Alchemy]|r " .. text)
    end
end

function U.is_boss(u)
    return u:GetTypeId() == 3 and (u:IsWorldBoss() or u:IsDungeonBoss())
end

-- A recorded position; `tr` when it was taken aboard a boat or zeppelin (world coordinates there
-- are a spot the transport has since left: never a teleport destination).
function U.pos(u)
    return { x = u:GetX(), y = u:GetY(), z = u:GetZ(), o = u:GetO(), map = u:GetMapId(),
        tr = u:GetTransport() ~= nil or nil }
end

-- The terrain height at (x, y), or nil (no map data, a terrain hole: ALE pushes the core's
-- VMAP_INVALID_HEIGHT_VALUE, far below any world).
function U.terrain(u, x, y)
    local map = u:GetMap()
    local h = map and map:GetHeight(x, y, u:GetPhaseMask())
    if type(h) == "number" and h > -50000 then
        return h
    end
    return nil
end

-- A height for (x, y) near `zref`: the terrain when it is close, else zref (WMO floors, bridges and
-- caves are invisible to ALE's Map:GetHeight). Only for creature MoveTo (the pathfinder settles it).
function U.ground(u, x, y, zref)
    local h = U.terrain(u, x, y)
    if h and math.abs(h - zref) <= 8 then
        return h + 0.2
    end
    return zref + 0.5
end

-- A teleport height for (x, y) near `zref`, or nil when the spot is not known to be safe. Strict
-- (far jumps): the terrain must be there and within 8 yd of zref (terrain far above means the spot
-- is under a hill or inside a cave's rock; none means a dungeon or a hole: no floor we can see), and
-- the spot in line of sight of `u`. `near` (a spot a few yards from where `u` just walked): its own
-- height stands in when the terrain says nothing useful, still in line of sight.
function U.spot(u, x, y, zref, near)
    local h = U.terrain(u, x, y)
    local z
    if h and math.abs(h - zref) <= 8 then
        z = h + 0.2
    elseif near then
        z = zref + 0.3
    else
        return nil
    end
    if not u:IsWithinLoS(x, y, z + 1.5) then
        return nil
    end
    return z
end

-- Compass word for the direction from u to (x, y): WoW's +X is north, +Y west.
function U.compass(u, x, y)
    local dx, dy = x - u:GetX(), y - u:GetY()
    local ns = dx >= 0 and "north" or "south"
    local ew = dy >= 0 and "west" or "east"
    if math.abs(dx) > 2 * math.abs(dy) then
        return ns
    elseif math.abs(dy) > 2 * math.abs(dx) then
        return ew
    end
    return ns .. "-" .. ew
end

-- The brew's centre: its source point (a splash, cloud or trap) or where the unit stands.
function U.centre(u, brew)
    local s = brew and brew.source
    if s and s.x then
        return { x = s.x, y = s.y, z = s.z or u:GetZ() }
    end
    return { x = u:GetX(), y = u:GetY(), z = u:GetZ() }
end

-- A second point for two-point effects: the brew's source if it is at least `min` yd away, else a
-- point `ahead` yd in front of the unit (GetRelativePoint is collision-aware).
function U.far_point(u, brew, min, ahead)
    local s = brew and brew.source
    if s and s.x and flat(s.x, s.y, u:GetX(), u:GetY()) >= min then
        return { x = s.x, y = s.y, z = s.z or u:GetZ() }
    end
    local x, y, z = u:GetRelativePoint(ahead, 0)
    return { x = x, y = y, z = z }
end

-- The brewer (brew.by / brew.brewer, set by rustwrath_alchemy.lua at use) if it is on u's map.
function U.brewer(u, brew)
    local g = brew and (brew.by or brew.brewer)
    return g and U.fetch(u, g) or nil
end

-- Movement per poll: flat yards moved and the delta since the last call, kept in `st`. A jump far
-- beyond running speed (a teleport) counts as no movement.
function U.step(x, st, ms)
    local cx, cy = x:GetX(), x:GetY()
    local lx, ly = st.lx or cx, st.ly or cy
    st.lx, st.ly = cx, cy
    local dx, dy = cx - lx, cy - ly
    local moved = math.sqrt(dx * dx + dy * dy)
    if moved > (ms or 500) * 0.04 + 8 then
        return 0, 0, 0
    end
    return moved, dx, dy
end

-- Emitting damage and heals ------------------------------------------------------------------------

local EMIT = 0

local function emitting(fn, ...)
    EMIT = EMIT + 1
    local ok, err = pcall(fn, ...)
    EMIT = EMIT - 1
    if not ok then
        log("emit: " .. tostring(err))
    end
end

-- Labelled damage: the unit casts one of our nuke shapes on itself.
function U.nuke(u, k, amount)
    amount = math.floor((amount or 0) + 0.5)
    if not u or u:IsDead() or amount < 1 then
        return
    end
    emitting(E.cast, u, k, amount)
end

function U.heal(u, amount)
    amount = math.floor((amount or 0) + 0.5)
    if not u or u:IsDead() or amount < 1 then
        return
    end
    emitting(E.cast, u, "heal", amount)
end

-- An aura shape with a real duration (never permanent).
function U.aura(u, k, amount, ms)
    if not u or not ms or ms <= 0 or u:IsDead() then
        return false
    end
    return E.cast(u, k, amount, math.floor(ms))
end

-- A slow shape (aura 33 counts only its most negative amount).
function U.slow(u, k, p, ms)
    return U.aura(u, k, -math.abs(p), ms)
end

function U.mark(u, k, ms, stacks)
    if not U.aura(u, k, 0, ms) then
        return
    end
    if stacks then
        U.stack(u, k, stacks)
    end
end

function U.stack(u, k, n)
    local id = E.SHAPE_ID[k]
    local a = id and u:GetAura(id)
    if a and n >= 1 then
        a:SetStackAmount(math.max(1, math.min(255, math.floor(n))))
    end
end

function U.unmark(u, k)
    local id = E.SHAPE_ID[k]
    if id and u then
        u:RemoveAura(id)
    end
end

-- State -------------------------------------------------------------------------------------------
-- S[id][guid string] = { guid, until_, ... }. Ward flags live as S["f_<name>"].

local S = setmetatable({}, { __index = function(t, k)
    local v = {}
    rawset(t, k, v)
    return v
end })

-- keep: an effect already running on the unit is extended, not restarted (a smoke cloud reapplies
-- every 3 s). Returns the state and whether it was kept.
local function begin(id, u, ms, init, keep)
    local k = key(u)
    local old = S[id][k]
    if keep and old and not old.closed and old.until_ >= now() then
        old.until_ = math.max(old.until_, now() + ms)
        return old, true
    end
    if old then
        old.closed = true
    end
    local st = init or {}
    st.guid = u:GetGUID()
    st.until_ = now() + ms
    st.map = u:GetMapId()
    S[id][k] = st
    return st, false
end

local function active(id, k)
    local st = S[id][k]
    if st and not st.closed and st.until_ >= now() then
        return st
    end
    return nil
end

local function finish(id, k, st)
    local cur = S[id][k]
    if cur and (st == nil or cur == st) then
        cur.closed = true
        S[id][k] = nil
    end
end

local function rem(st)
    return math.max(1000, st.until_ - now())
end

-- The effect's poll: fn(unit, st, n) every `ms` while the state runs (the unit alive, on the map it
-- started on); done(unit, st) once at the end, whatever ends it. `tag` names a second poll on the
-- same state (default: the id).
function U.run(u, id, st, ms, fn, done, tag)
    U.every(u, tag or id, ms, 610000, function(x, n)
        if st.closed or now() > st.until_ or x:IsDead() or x:GetMapId() ~= st.map or S[id][key(x)] ~= st then
            return false
        end
        return fn(x, st, n)
    end, function(x)
        finish(id, key(x), st)
        if done then
            done(x, st)
        end
    end)
end

local function has_flag(k, name)
    return active("f_" .. name, k) ~= nil
end

local function flag(u, name, ms)
    local st = begin("f_" .. name, u, ms, nil, true)
    U.mark(u, "mot_mk_ward", ms)
    return st
end

-- May our harmful effects move this unit at all (teleport, swap, loop)? Bosses, taxis, vehicles and
-- the pinned (Unbidden, Pinned Space, Lodestone, Rooted Fate, Reality Spike) stay put.
function U.can_move(u, harmful)
    if not u or u:IsDead() or u:HasUnitState(C.IN_FLIGHT) or u:IsOnVehicle() or u:GetTransport() then
        return false
    end
    if not harmful then
        return true
    end
    return not U.is_boss(u) and not has_flag(key(u), "pinned")
end

-- May our harmful effects push or pull it?
function U.can_pull(u)
    return U.can_move(u, true) and not has_flag(key(u), "lodestone")
end

function U.blink(u, x, y, z, o, harmful)
    if not U.can_move(u, harmful) then
        return false
    end
    u:NearTeleport(x, y, z, o or u:GetO())
    return true
end

-- Back to a recorded position (U.pos): same map only, never one taken aboard a transport.
function U.go(u, p, harmful, dz)
    if not p or p.tr or p.map ~= u:GetMapId() then
        return false
    end
    return U.blink(u, p.x, p.y, p.z + (dz or 0), p.o, harmful)
end

-- Knock the unit away from (ax, ay): the engine's knock_<tier> (about 3.5 / 6 / 10 / 15 yd).
function U.push(u, ax, ay, tier, harmful)
    if harmful ~= false and not U.can_pull(u) then
        return false
    end
    local id = E.SHAPE_ID["knock_" .. math.max(1, math.min(4, tier))]
    if not id or not GetSpellInfo(id) or u:IsDead() then
        return false
    end
    u:CastSpellAoF(ax, ay, u:GetZ(), id, true)
    return true
end

-- Knock the unit toward (tx, ty), sized to the distance (it never overshoots by much).
function U.toward(u, tx, ty, harmful, max_tier)
    local ux, uy = u:GetX(), u:GetY()
    local d = flat(ux, uy, tx, ty)
    if d < 2.5 then
        return false
    end
    local tier = (d < 5 and 1) or (d < 8 and 2) or (d < 13 and 3) or 4
    tier = math.min(tier, max_tier or 4)
    return U.push(u, 2 * ux - tx, 2 * uy - ty, tier, harmful)
end

-- Straight up at `vz` yd/s (about vz^2 / 39 yd high).
function U.lift(u, vz, harmful)
    if harmful ~= false and not U.can_pull(u) then
        return
    end
    E.cast(u, "mot_lift", math.min(400, vz * 10))
end

-- Shapes (fixed ids 858400 + n) ------------------------------------------------------------------

local function shape(n, k, from, aura_type, misc, school, name, icon, set)
    E.shape({ id = C.BASE + n, key = k, from = from, aura = aura_type, misc = misc, school = school, set = set,
        display = name and { name, icon } or nil })
end

local function merged(...)
    local out = {}
    for _, t in ipairs({ ... }) do
        for col, v in pairs(t) do
            out[col] = v
        end
    end
    return out
end

local function marker(n, k, name, icon, harmful, extra)
    shape(n, k, E.CLONE.self_aura, 4, 0, nil, name, icon,
        merged({ Attributes = harmful and C.DEBUFF or C.NOCANCEL, EffectAuraPeriod_1 = "0" }, extra or {}))
end

local function aura(n, k, aura_type, misc, name, icon, harmful, extra)
    shape(n, k, E.CLONE.self_aura, aura_type, misc, nil, name, icon,
        merged({ Attributes = harmful and C.DEBUFF or C.NOCANCEL }, extra or {}))
end

-- Effect `i` (2 or 3) as SPELL_AURA_EFFECT_IMMUNITY to spell effect `misc`.
local function immune(i, misc)
    local t = {}
    t["Effect_" .. i] = "6"
    t["EffectAura_" .. i] = "37"
    t["EffectMiscValue_" .. i] = tostring(misc)
    t["ImplicitTargetA_" .. i] = "1"
    for _, col in ipairs({ "ImplicitTargetB_", "EffectBasePoints_", "EffectDieSides_", "EffectAuraPeriod_",
        "EffectRadiusIndex_", "EffectTriggerSpell_" }) do
        t[col .. i] = "0"
    end
    return t
end

local NUKE = E.CLONE.nuke
-- SPELL_EFFECT_KNOCK_BACK (98) on the caster itself: the source is the caster, so the direction is
-- random (Position::GetSinCos) and the horizontal speed (misc / 10) tiny; the vertical speed is the
-- custom base points / 10. Creatures need a horizontal speed above 0.1 (MoveKnockbackFrom).
local KNOCK_SELF = { Effect_1 = "98", EffectDieSides_1 = "0", ImplicitTargetB_1 = "0" }
shape(0, "mot_lift", NUKE, nil, 3, C.PHYSICAL, nil, nil, KNOCK_SELF)
shape(1, "mot_nuke_physical", NUKE, nil, nil, C.PHYSICAL, "Crushing Force", "Ability_Warrior_Charge")
shape(2, "mot_nuke_fire", NUKE, nil, nil, C.FIRE, "Searing Collar", "Spell_Fire_FlameShock")
shape(3, "mot_nuke_frost", NUKE, nil, nil, C.FROST, "Cutting Drops", "Spell_Frost_IceShard")
aura(4, "mot_road_speed", 31, 0, "Borrowed Road", "Ability_Rogue_Sprint", false)
aura(5, "mot_lost_road", 33, 0, "Lost Road", "Spell_Nature_Slow", true)
aura(6, "mot_border_speed", 31, 0, "Near Border", "Ability_Druid_Dash", false)
marker(7, "mot_mk_ward", "Alchemical Ward", "Spell_Holy_Restoration", false)
marker(8, "mot_mk_wrap", "Wraparound Border", "Spell_Arcane_Blink", true)
marker(9, "mot_mk_gate", "Red Gate", "Spell_Fire_Fire", true)
marker(10, "mot_mk_gatekey", "Gate Key", "INV_Misc_Key_03", true)
marker(11, "mot_mk_bamboo", "Bamboo Loop", "Spell_Nature_StrangleVines", true)
marker(12, "mot_mk_leshy", "Leshy's Path", "Spell_Nature_FaerieFire", true)
marker(13, "mot_mk_azath", "Azath Ground", "Spell_Nature_Earthquake", true)
aura(14, "mot_azath_root", 26, 0, "Held by Azath Ground", "Spell_Nature_StrangleVines", true)
aura(15, "mot_ball_stun", 12, 0, "Lost-Hope Ball", "Spell_Shadow_Twilight", true)
marker(16, "mot_mk_skip", "Skipping Space", "Spell_Arcane_Blink", false)
marker(17, "mot_mk_hiccup", "Hiccup Blink", "Spell_Arcane_Blink", true)
marker(18, "mot_mk_clap", "Clap Swap", "Spell_Arcane_TeleportStormWind", false)
marker(19, "mot_mk_swap", "Place Swap", "Spell_Arcane_TeleportStormWind", false)
marker(20, "mot_mk_exchange", "Shadow Exchange", "Spell_Shadow_GatherShadows", false)
marker(21, "mot_mk_door", "Any Door", "INV_Misc_Key_03", false)
marker(22, "mot_mk_doorway", "Drawn Doorway", "Spell_Arcane_StudentOfMagic", false)
marker(23, "mot_mk_stakes", "Pulse Markers", "Spell_Nature_GroundingTotem", false)
marker(24, "mot_mk_barn", "Black Barn", "Spell_Shadow_GatherShadows", true)
marker(25, "mot_mk_anchor", "Anchor Travel", "Spell_Arcane_TeleportStormWind", false)
marker(26, "mot_mk_rewind", "Rewind Tincture", "INV_Misc_PocketWatch_01", false)
aura(27, "mot_rewind_drain", 133, 0, "Rewound", "Spell_Nature_TimeStop", true)
marker(28, "mot_mk_snap", "Six-Second Snapback", "INV_Misc_PocketWatch_01", false)
marker(29, "mot_mk_rift", "Displacement Incident", "Spell_Nature_Cyclone", true)
marker(30, "mot_mk_ring", "Fairy Ring Hours", "Spell_Nature_FaerieFire", false)
marker(31, "mot_mk_cord", "Lovers' Cord", "Spell_Shadow_SoulLeech", true)
marker(32, "mot_mk_pair", "Empty Pair", "Spell_Shadow_SoulLeech", true)
marker(33, "mot_mk_bungee", "Bungee Tether", "Ability_Ensnare", true)
marker(34, "mot_mk_leash", "Leash of Justice", "Spell_Fire_FlameShock", true)
aura(35, "mot_sink_slow", 33, 0, "Speed Sink", "Spell_Nature_Slow", true)
aura(36, "mot_sink_speed", 31, 0, "Speed Sink: Gathered", "Ability_Rogue_Sprint", false)
aura(37, "mot_feather", 105, 0, "Drifting", "Spell_Magic_FeatherFall", false)
aura(38, "mot_safe_fall", 144, 0, "Soft Landing", "Spell_Magic_FeatherFall", false)
aura(39, "mot_hover", 106, 0, "Helpless Float", "Spell_Nature_Cyclone", true)
marker(40, "mot_mk_column", "Lift Column", "Spell_Nature_Cyclone", true)
marker(41, "mot_mk_sky", "Sky Tether", "Spell_Nature_Cyclone", true)
-- Immovable: EFFECT_IMMUNITY to KNOCK_BACK (98), KNOCK_BACK_DEST (144) and PULL_TOWARDS (124);
-- the second shape to PULL_TOWARDS_DEST (145), JUMP (41) and JUMP_DEST (42, grips).
aura(42, "mot_unmovable", 37, 98, "Immovable", "Spell_Nature_EarthBindTotem", false, merged(immune(2, 144), immune(3, 124)))
aura(43, "mot_unmovable_b", 37, 145, "Immovable: Grip-proof", "Spell_Nature_EarthBindTotem", false,
    merged(immune(2, 41), immune(3, 42)))
aura(44, "mot_heavy_slow", 33, 0, "Neutron Heft", "Spell_Nature_EarthBindTotem", false)
aura(45, "mot_heavy_power", 79, C.ALL, "Neutron Heft: Mass", "Spell_Nature_Earthquake", false)
marker(46, "mot_mk_heavy", "Chosen Weight: Heavy", "Spell_Nature_Earthquake", false)
marker(47, "mot_mk_light", "Chosen Weight: Light", "Spell_Magic_FeatherFall", false)
marker(48, "mot_mk_rubber", "Rubber Bones", "INV_Misc_Bone_08", false)
marker(49, "mot_mk_gravity", "Gravity Turned Out", "Spell_Shadow_Twilight", false)
shape(50, "mot_inside_out", E.CLONE.dot, 3, nil, C.PHYSICAL, "Turned Inside Out", "Ability_Rogue_Rupture",
    { Mechanic = "15", Attributes = C.DEBUFF })
aura(51, "mot_fly", 201, 0, "Rain Stair", "Spell_Frost_Wisp", false)
marker(52, "mot_mk_rain", "Rain Stair", "Spell_Frost_Wisp", false)
aura(53, "mot_burrow_form", 56, C.MOUND, "Earth Swim", "Spell_Nature_Earthquake", false)
aura(54, "mot_burrow_hide", 93, 0, "Burrowed", "Spell_Nature_Earthquake", false)
marker(55, "mot_mk_frame", "Frame Rule", "INV_Misc_PocketWatch_01", true)
aura(56, "mot_frame_stun", 12, 0, "Frozen Frame", "Spell_Nature_TimeStop", true)
aura(57, "mot_frame_dash", 31, 0, "Animator", "Ability_Druid_Dash", false)
marker(58, "mot_mk_gale", "Gale Push", "Spell_Nature_Cyclone", true)
marker(59, "mot_mk_attract", "Attraction", "Spell_Nature_GroundingTotem", false)
-- SPELL_AURA_ADD_CASTER_HIT_TRIGGER: put on the magnet's allies by the magnet (Unit:AddAura), melee
-- and ranged hits on them go to the magnet instead (Unit::GetMeleeHitRedirectTarget).
aura(60, "mot_magnet", 111, 0, "Magnetized", "Spell_Nature_GroundingTotem", false)
marker(61, "mot_mk_magnet", "Creeping Magnetism", "Spell_Nature_GroundingTotem", true)
aura(62, "mot_spike_root", 26, 0, "Reality Spike", "Spell_Nature_EarthBindTotem", true)
aura(63, "mot_spike_slow", 33, 0, "Slow Anchor", "Spell_Nature_EarthBindTotem", false)
marker(64, "mot_mk_momentum", "Momentum Bank", "Spell_Nature_Lightning", false)
aura(65, "mot_momentum_speed", 31, 0, "Momentum Burst", "Ability_Rogue_Sprint", false)
aura(66, "mot_blaze_fire", 79, C.FIRE, "Restless Blaze", "Spell_Fire_Fire", false)
aura(67, "mot_blaze_resist", 22, C.FIRE, "Restless Blaze: Ward", "Spell_Fire_Fire", false)
marker(68, "mot_mk_farhand", "Far Hand", "Spell_Arcane_StudentOfMagic", false)
marker(69, "mot_mk_nurikabe", "Nurikabe", "Spell_Nature_EarthBindTotem", true)
aura(70, "mot_wall_root", 26, 0, "Invisible Wall", "Spell_Nature_EarthBindTotem", true)
aura(71, "mot_shell_slow", 33, 0, "Slowtime Shell", "Spell_Nature_TimeStop", true)
aura(72, "mot_tempo_speed", 31, 0, "Tempo Rush", "Ability_Rogue_Sprint", false)
aura(73, "mot_tempo_haste", 192, 0, "Tempo Rush: Haste", "Spell_Nature_Lightning", false)
aura(74, "mot_tempo_cast", 65, 0, "Tempo Rush: Quickening", "Spell_Nature_Lightning", false)
aura(75, "mot_drowsy_slow", 33, 0, "Drowsy Tempo", "Spell_Nature_Sleep", true)
aura(76, "mot_drowsy_haste", 192, 0, "Drowsy Tempo: Sluggish", "Spell_Nature_Sleep", true)
aura(77, "mot_drowsy_cast", 65, 0, "Drowsy Tempo: Heavy Lids", "Spell_Nature_Sleep", true)
-- A short random-direction drift: KNOCK_BACK on itself, horizontal 4 yd/s.
shape(78, "mot_drift", NUKE, nil, 40, C.PHYSICAL, nil, nil, KNOCK_SELF)
marker(79, "mot_mk_featherbone", "Featherbone", "Spell_Magic_FeatherFall", false)
marker(80, "mot_mk_receding", "Receding Border", "Ability_Rogue_Feint", false)
marker(81, "mot_mk_road", "Borrowed Road", "Ability_Hunter_Pathfinding", false)
marker(82, "mot_mk_sink", "Speed Sink", "Spell_Nature_Slow", true)
marker(83, "mot_mk_tempo", "Tempo Rush", "INV_Misc_PocketWatch_01", false)
marker(84, "mot_mk_shell", "Slowtime Shell", "Spell_Nature_TimeStop", false)
marker(85, "mot_mk_blink", "Lost-Hope Ball", "Spell_Shadow_Twilight", true)
-- Next free: 858486.

-- Data rows ---------------------------------------------------------------------------------------
-- id (stable forever, at most 32 characters), anchor (the recipe idea's main essence; Blood -> life,
-- Fate -> chaos, Space -> motion, Void -> shadow, Sound -> mind).

local ROWS = {
    { id = "borrowed_road", anchor = "motion", name = "Borrowed Road", effect = "Much faster while walking toward a marked point", ward = "Lost Road: enemies walking toward you are slowed", harmful = false },
    { id = "receding_border", anchor = "motion", name = "Receding Border", effect = "Slides away from whoever comes close", ward = "Near Border: the unit you chase can't outpace you", harmful = false },
    { id = "wraparound_border", anchor = "motion", name = "Wraparound Border", effect = "Walking out of the area puts it back on the opposite edge", ward = "Pathfinder: you walk out of loops and seals freely", harmful = true },
    { id = "red_gate", anchor = "motion", name = "Red Gate", effect = "The area is sealed until its marked creature dies", ward = "Gatebreaker: you leave sealed areas freely", harmful = true },
    { id = "bamboo_loop", anchor = "motion", name = "Bamboo Loop", effect = "Can't leave the area unless an item from outside is brought in", harmful = true },
    { id = "leshys_path", anchor = "motion", name = "Leshy's Path", effect = "Reeling steps; walking out of the area leads back to where it began", ward = "Inside-Out: you can't be disoriented or looped", harmful = true },
    { id = "azath_ground", anchor = "earth", name = "Azath Ground", effect = "Blinking or teleporting out of the area drags it back and holds it fast", harmful = true },
    { id = "lost_hope_ball", anchor = "time", name = "Lost-Hope Ball", effect = "Now and then it vanishes for a few seconds and misses everything", ward = "Unbidden: you can't be teleported, pulled or displaced", harmful = true },
    { id = "skipping_space", anchor = "motion", name = "Skipping Space", effect = "Struck, it may blink behind its attacker", ward = "Pinned Space: you can't be teleported or displaced", harmful = false },
    { id = "hiccup_blink", anchor = "motion", name = "Hiccup Blink", effect = "Teleports a short random hop at random moments", ward = "Lodestone: you can't be teleported, pulled or knocked back", harmful = true },
    { id = "clap_swap", anchor = "motion", name = "Clap Swap", effect = "It and the brewer trade places whenever either claps", harmful = false },
    { id = "place_swap", anchor = "motion", name = "Place Swap", effect = "When it ends, it and the brewer trade places", ward = "Rescue Swap: the brewer swaps in when you drop below a third of health", harmful = false },
    { id = "shadow_exchange", anchor = "shadow", name = "Shadow Exchange", effect = "Beckon to trade places with your summoned servant", harmful = false },
    { id = "any_door", anchor = "motion", name = "Any Door", effect = "The next door or portal it passes leads back to where it drank", harmful = false },
    { id = "drawn_doorway", anchor = "motion", name = "Drawn Doorway", effect = "Two linked circles: stepping into one brings it out of the other", harmful = false },
    { id = "pulse_markers", anchor = "motion", name = "Pulse Markers", effect = "Harmful spells aimed near the first stake echo from the second", harmful = false },
    { id = "black_barn", anchor = "shadow", name = "Black Barn", effect = "Dark doorways open beside it; stumbling in pulls it far away", harmful = true },
    { id = "anchor_travel", anchor = "motion", name = "Anchor Travel", effect = "Returns to its anchor at the end or on a wave, dragging along anyone touching it", ward = "Unmoored: you can't be dragged along", harmful = false },
    { id = "rewind_tincture", anchor = "time", name = "Rewind Tincture", effect = "When it ends, or on a killing blow, it snaps back to its start; the save costs max health", ward = "Unrewindable: you can't be rewound or snapped back", harmful = false },
    { id = "six_second_snapback", anchor = "time", name = "Six-Second Snapback", effect = "Once, position and health snap back six seconds, on a gasp or a killing blow", ward = "Snap the Hunters: the nearest enemy is snapped back instead", harmful = false },
    { id = "displacement_incident", anchor = "motion", name = "Displacement Incident", effect = "Dragged toward a rift, then flung to a random spot nearby", ward = "Rooted Fate: you can't be displaced", harmful = true },
    { id = "fairy_ring_hours", anchor = "motion", name = "Fairy Ring Hours", effect = "Stepping into the ring sends it somewhere that depends on the hour", harmful = false },
    { id = "lovers_cord", anchor = "life", name = "Lovers' Cord", effect = "Tied to a partner: pulling apart yanks and hurts both; heals on one heal both", ward = "Severed: you can't be chained, paired or tethered", harmful = true },
    { id = "empty_pair", anchor = "motion", name = "Empty Pair", effect = "Locked at a fixed gap from a partner and dragged along", harmful = true },
    { id = "bungee_tether", anchor = "motion", name = "Bungee Tether", effect = "Tied to a point; moving past range snaps it back", ward = "Slingshot: salute to pull the nearest ally to you", harmful = true },
    { id = "leash_of_justice", anchor = "law", name = "Leash of Justice", effect = "Leaving the area, or striking the brewer, sears it; staying out detonates the collar", ward = "Unleashed: leashes, loops and zone-binds on you snap", harmful = true },
    { id = "speed_sink", anchor = "motion", name = "Speed Sink", effect = "Speed drains out of everyone nearby into the slowest one", harmful = true },
    { id = "upward_fall", anchor = "motion", name = "Upward Fall", effect = "Falls up into the sky, then drifts down", ward = "Featherfall Escape: you are launched up and glide away", harmful = true },
    { id = "lift_column", anchor = "storm", name = "Lift Column", effect = "Inside the column it is tossed up again and again", harmful = true },
    { id = "sky_tether", anchor = "storm", name = "Sky Tether", effect = "Bounced skyward unless an ally stays beside it", harmful = true },
    { id = "helpless_float", anchor = "storm", name = "Helpless Float", effect = "Floats and drifts; can't melee grounded foes, nor be meleed by them", ward = "Gentle Float: you float only out of combat", harmful = true },
    { id = "featherbone", anchor = "motion", name = "Featherbone", effect = "Slow falls and no fall damage, but knockbacks throw it farther", ward = "Anchored Feather: slow falls and no knockbacks", harmful = false },
    { id = "neutron_heft", anchor = "earth", name = "Neutron Heft", effect = "Immovable, slower, hits harder; landing from a height slams the ground", ward = "Featherweight: you fall slowly and softly", harmful = false },
    { id = "chosen_weight", anchor = "earth", name = "Chosen Weight", effect = "Standing jumps land heavy and slam; running jumps float", harmful = false },
    { id = "rubber_bones", anchor = "motion", name = "Rubber Bones", effect = "No fall damage; landings bounce it back up", harmful = false },
    { id = "gravity_turned_out", anchor = "earth", name = "Gravity Turned Out", effect = "Nearby foes slide away; its hits leave them bleeding", harmful = false },
    { id = "rain_stair", anchor = "storm", name = "Rain Stair", effect = "While it rains it can climb the air, and drops around it cut foes", harmful = false },
    { id = "earth_swim", anchor = "earth", name = "Earth Swim", effect = "Burrows unseen and untouchable, but stopping suffocates; drink again to surface", harmful = false },
    { id = "sinking", anchor = "earth", name = "Sinking", effect = "Sinks through the floor to the ground below", harmful = false },
    { id = "frame_rule", anchor = "motion", name = "Frame Rule", effect = "Turning mid-frame freezes it for a second", ward = "Animator: a short dash at every frame", harmful = true },
    { id = "gale_push", anchor = "storm", name = "Gale Push", effect = "A steady wind shoves it the whole time", ward = "Anchored Boots: wind and knockbacks can't move you", harmful = true },
    { id = "attraction", anchor = "motion", name = "Attraction", effect = "Every few seconds nearby foes are dragged a step closer", ward = "Lodestone: you can't be pulled", harmful = false },
    { id = "creeping_magnetism", anchor = "storm", name = "Creeping Magnetism", effect = "Attacks on its allies swerve into it; plate-wearing foes are dragged to it", ward = "Repulsion: attacks from afar bend away from you", harmful = true },
    { id = "reality_spike", anchor = "motion", name = "Reality Spike", effect = "Nailed in place: can't walk, be moved or teleported, but can act", ward = "Slow Anchor: unmovable but able to walk slowly", harmful = true },
    { id = "momentum_bank", anchor = "motion", name = "Momentum Bank", effect = "Running stores charge; stopping releases speed and a harder next hit", harmful = false },
    { id = "restless_blaze", anchor = "heat", name = "Restless Blaze", effect = "Fire damage and resistance build while moving; standing still loses them", harmful = false },
    { id = "far_hand", anchor = "mind", name = "Far Hand", effect = "Point to open doors, pull levers and gather from 40 yards", harmful = false },
    { id = "nurikabe", anchor = "earth", name = "Nurikabe", effect = "Starting to run, it slams into an unseen wall; a strike at its feet breaks it", ward = "Wall-Walker: unseen walls let you through", harmful = true },
    { id = "slowtime_shell", anchor = "time", name = "Slowtime Shell", effect = "Foes slow down the closer they come", ward = "Unhurried: distance slows don't touch you", harmful = false },
    { id = "tempo_rush", anchor = "time", name = "Tempo Rush", effect = "Everything nearby, it included, speeds up in waves", ward = "Drowsy Tempo: everything nearby slows in waves instead", harmful = false },
}

local SKIP, HARMFUL = {}, {}
do
    local have = {}
    for _, e in ipairs(DATA.effects) do
        have[e.id] = true
    end
    for _, r in ipairs(ROWS) do
        HARMFUL[r.id] = r.harmful
        if have[r.id] then
            SKIP[r.id] = true
            log("effect id '" .. r.id .. "' already exists: its row and behaviour are skipped")
        else
            table.insert(DATA.effects, r)
            have[r.id] = true
        end
    end
end

local NOOP = function() end

-- A harmful effect without a Ward form does nothing under Ward (as the engine's own effects).
local function define(id, apply, ward)
    if SKIP[id] then
        return
    end
    if not ward and HARMFUL[id] then
        ward = NOOP
    end
    E.define(id, apply, ward)
end

-- Shared ledgers and handler lists (F: effect helpers; H: hook handlers) --------------------------

local L = {
    swing = {}, -- attacker key -> { v = victim key, t } (melee marks for Helpless Float)
    rain = {}, -- zone id -> WeatherState from WEATHER_EVENT_ON_CHANGE
    gates = {}, -- gate key -> { map, x, y, z, r, key_guid, open, until_ }
    claps = {}, -- clapper key -> { bearer key -> { guid, until_ } }
    gotype = {}, -- gameobject entry -> { type, loot }
    porter = {}, -- areatrigger id -> true when it teleports
    hits = {}, -- "attacker:victim" -> last time (bleeds, sears)
}
local F = {}
local H = { emote = {}, cast = {} }

local function on_emote(emote, fn)
    H.emote[emote] = H.emote[emote] or {}
    table.insert(H.emote[emote], fn)
end

local function on_cast(fn)
    table.insert(H.cast, fn)
end

-- A spell's dest point, or nil. Spell:GetTargetDest returns 3 without pushing anything when the
-- spell has no dest, so only numbers count.
function F.dest(spell)
    local x, y, z = spell:GetTargetDest()
    if type(x) == "number" and type(y) == "number" then
        return x, y, z
    end
    return nil
end

-- Rate limit per pair: true at most once every `ms`.
function F.every_pair(a, b, ms)
    local k = a .. ":" .. b
    local t = now()
    if L.hits[k] and t - L.hits[k] < ms then
        return false
    end
    L.hits[k] = t
    return true
end

-- The free-walking wards (Pathfinder, Gatebreaker, Inside-Out, Unleashed) all set "unbound".
function F.unbound(x)
    return has_flag(key(x), "unbound")
end

-- How each loop's edge looks (rustwrath_sfx.lua): a ring of this colour at the edge, and for the
-- bamboo a fence of stalks round it. A loop was invisible: only the teleport back showed it.
F.LOOP_LOOK = {
    bamboo_loop = { colour = "55cc44", posts = true },
    red_gate = { colour = "cc3333" },
    wraparound_border = { colour = "66aaff" },
    leshys_path = { colour = "7a9a3a" },
}
local function loop_ring(x, id, st)
    local sfx, look = RUSTWRATH_SFX, F.LOOP_LOOK[id]
    if not sfx or not look then
        return
    end
    -- A stalk about every 3.5 yards of the edge.
    local posts = look.posts and math.min(48, math.floor(2 * math.pi * st.r / 3.5)) or 0
    sfx.ring(id .. ":" .. key(x), x, st.c.x, st.c.y, st.c.z, st.r, look.colour, rem(st) / 1000, posts)
end

-- A loop poll shared by C3-C6: `out(x, st, d)` runs when x is farther than st.r from st.c.
function F.loop(u, id, st, out)
    loop_ring(u, id, st)
    U.run(u, id, st, 500, function(x, _, n)
        -- Again every 5 s, for whoever came near since (a line with the same id replaces it).
        if n % 10 == 0 then
            loop_ring(x, id, st)
        end
        if F.unbound(x) then
            return
        end
        local d = flat(x:GetX(), x:GetY(), st.c.x, st.c.y)
        if d > st.r + 60 then
            return false -- far away (a hearth, a flight): the loop lets go
        end
        if d > st.r then
            return out(x, st, d)
        end
    end, function(x)
        U.unmark(x, st.marker)
        if RUSTWRATH_SFX and F.LOOP_LOOK[id] then
            RUSTWRATH_SFX.off(id .. ":" .. key(x), x)
        end
    end)
end

-- The point on the circle opposite (or at, `same`) where x stands, `inset` yd inside the edge, or
-- nil when no safe spot is found. The far side must be open terrain in sight; failing that (or for
-- `same`) the near side, a few yards back along where x just walked, at x's own height.
function F.edge(x, st, d, same, inset)
    local cx, cy = st.c.x, st.c.y
    local nx, ny = (x:GetX() - cx) / d, (x:GetY() - cy) / d
    local r = st.r - (inset or 1.5)
    if not same then
        local px, py = cx - nx * r, cy - ny * r
        local pz = U.spot(x, px, py, st.c.z)
        if pz then
            return px, py, pz
        end
        r = st.r - 2
    end
    local px, py = cx + nx * r, cy + ny * r
    local pz = U.spot(x, px, py, x:GetZ(), true)
    if pz then
        return px, py, pz
    end
    return nil
end

-- C1 Borrowed Road --------------------------------------------------------------------------------

define("borrowed_road", function(u, s, amt, d, brew)
    local ms = span(d)
    local st, kept = begin("borrowed_road", u, ms, nil, true)
    if kept then
        return
    end
    st.m = U.far_point(u, brew, 5, 40)
    st.boost = pct(s, 12, 100)
    U.mark(u, "mot_mk_road", ms)
    U.tell(u, "The borrowed road runs " .. U.compass(u, st.m.x, st.m.y) .. ".")
    U.run(u, "borrowed_road", st, 500, function(x)
        local moved, dx, dy = U.step(x, st)
        local good = false
        if moved > 0.4 then
            local tx, ty = st.m.x - x:GetX(), st.m.y - x:GetY()
            local tl = math.sqrt(tx * tx + ty * ty)
            good = tl > 2 and (dx * tx + dy * ty) / (moved * tl) > 0.7
        end
        if good and not st.on then
            st.on = U.aura(x, "mot_road_speed", st.boost, rem(st))
        elseif not good and st.on then
            U.unmark(x, "mot_road_speed")
            st.on = false
        end
    end, function(x)
        U.unmark(x, "mot_road_speed")
        U.unmark(x, "mot_mk_road")
    end)
end, function(u, s, amt, d)
    -- Lost Road: enemies walking toward the bearer are slowed.
    local ms = span(d)
    local st, kept = begin("lost_road", u, ms, { last = {} }, true)
    flag(u, "lost_road", ms)
    if kept then
        return
    end
    local slow = pct(s, 6, 60)
    U.run(u, "lost_road", st, 1000, function(x)
        local seen = {}
        for _, v in ipairs(U.foes(x, 20)) do
            local k = key(v)
            seen[k] = { v:GetX(), v:GetY() }
            local p = st.last[k]
            if p then
                local dx, dy = v:GetX() - p[1], v:GetY() - p[2]
                local moved = math.sqrt(dx * dx + dy * dy)
                local tx, ty = x:GetX() - v:GetX(), x:GetY() - v:GetY()
                local tl = math.sqrt(tx * tx + ty * ty)
                if moved > 0.8 and moved < 20 and tl > 1 and (dx * tx + dy * ty) / (moved * tl) > 0.7 then
                    U.slow(v, "mot_lost_road", slow, 1500)
                end
            end
        end
        st.last = seen
    end)
end)

-- C2 Receding Border (dagger row) ------------------------------------------------------------------
-- Creatures slide away (MoveTo at the pursuer's run speed) and pick the chase back up after; a
-- player is knocked a hop away instead (no player spline).

define("receding_border", function(u, s, amt, d)
    local ms = span(d)
    local st, kept = begin("receding_border", u, ms, { cd = 0 }, true)
    if kept then
        return
    end
    U.mark(u, "mot_mk_receding", ms)
    U.run(u, "receding_border", st, 500, function(x)
        if now() < st.cd or not U.can_move(x, false) then
            return
        end
        local p, pd = U.nearest(x, U.foes(x, 4))
        if not p then
            return
        end
        st.cd = now() + 2500
        if x:GetTypeId() == 4 then
            U.push(x, p:GetX(), p:GetY(), 2, false)
            return
        end
        local dx, dy = x:GetX() - p:GetX(), x:GetY() - p:GetY()
        local l = math.max(0.1, pd)
        local tx, ty = x:GetX() + dx / l * 8, x:GetY() + dy / l * 8
        local speed = math.max(2, p:GetSpeed(1))
        x:MoveTo(0, tx, ty, U.ground(x, tx, ty, x:GetZ()), true)
        U.later(x, 8 / speed * 1000 + 1500, function(c)
            if not c:IsDead() and c:IsInCombat() then
                local v = c:GetVictim()
                if v then
                    c:MoveChase(v)
                end
            end
        end)
    end, function(x)
        U.unmark(x, "mot_mk_receding")
    end)
end, function(u, s, amt, d)
    -- Near Border: the unit you chase can't outpace you (your run speed matches its own).
    local ms = span(d)
    local st, kept = begin("near_border", u, ms, { boost = 0 }, true)
    flag(u, "near_border", ms)
    if kept then
        return
    end
    U.run(u, "near_border", st, 500, function(x)
        local v = x:GetVictim()
        local diff = 0
        if v and x:GetDistance(v) > 3 then
            local mine = x:GetSpeedRate(1) - (st.boost > 0 and st.boost / 100 or 0)
            diff = v:GetSpeedRate(1) - mine
        end
        local want = diff > 0.05 and math.min(200, math.floor(diff * 100 + 5)) or 0
        if want ~= st.boost then
            st.boost = want
            if want > 0 then
                U.aura(x, "mot_border_speed", want, rem(st))
            else
                U.unmark(x, "mot_border_speed")
            end
        end
    end, function(x)
        U.unmark(x, "mot_border_speed")
    end)
end)

-- C3 Wraparound Border ----------------------------------------------------------------------------

local function free_walker(name)
    return function(u, s, amt, d)
        flag(u, "unbound", span(d))
        U.tell(u, name)
    end
end

define("wraparound_border", function(u, s, amt, d, brew)
    local ms = span(d)
    local st, kept = begin("wraparound_border", u, ms, nil, true)
    if kept then
        return
    end
    st.c, st.r, st.marker = U.centre(u, brew), math.min(25, 10 + s * 2), "mot_mk_wrap"
    U.mark(u, st.marker, ms)
    F.loop(u, "wraparound_border", st, function(x, _, dist)
        local px, py, pz = F.edge(x, st, dist, false)
        if px and U.blink(x, px, py, pz, x:GetO(), true) then
            U.tell(x, "The border folds: you step back in on the far side.")
        end
    end)
end, free_walker("Pathfinder: loops and seals can't hold you."))

-- C4 Red Gate -------------------------------------------------------------------------------------
-- One gate per landing point; its key is the sturdiest creature inside when it forms.

function F.gate(u, brew, s, ms)
    local c = U.centre(u, brew)
    local gk = string.format("%d:%d:%d", u:GetMapId(), math.floor(c.x), math.floor(c.y))
    local g = L.gates[gk]
    if g and g.until_ >= now() then
        g.until_ = math.max(g.until_, now() + ms)
        return g
    end
    g = { map = u:GetMapId(), c = c, r = math.min(30, 12 + s * 2), until_ = now() + ms }
    -- The key must be killable by whoever is sealed in: a creature bearer is its own key; a player's
    -- key is the sturdiest creature inside HOSTILE to it, never a boss (no key: the gate just
    -- lasts its time). A friendly guard or vendor as the key would lock the player in for good.
    local best, hp
    if u:GetTypeId() == 3 then
        best = u
    else
        for _, m in ipairs(u:GetCreaturesInRange(g.r + flat(u:GetX(), u:GetY(), c.x, c.y), 0, 1) or {}) do
            if m:GetEntry() ~= C.TRIGGER and not m:IsTrigger() and not m:IsDead() and not U.is_boss(m)
                and flat(m:GetX(), m:GetY(), c.x, c.y) <= g.r and (not hp or m:GetMaxHealth() > hp) then
                best, hp = m, m:GetMaxHealth()
            end
        end
    end
    if best then
        g.key_guid = best:GetGUID()
        U.mark(best, "mot_mk_gatekey", ms)
        for _, p in ipairs(u:GetPlayersInRange(g.r + 30) or {}) do
            U.tell(p, "A red gate seals the area. It opens when " .. best:GetName() .. " dies.")
        end
    end
    L.gates[gk] = g
    return g
end

define("red_gate", function(u, s, amt, d, brew)
    local ms = span(d)
    local st, kept = begin("red_gate", u, ms, nil, true)
    if kept then
        return
    end
    local g = F.gate(u, brew, s, ms)
    st.g, st.c, st.r, st.marker = g, g.c, g.r, "mot_mk_gate"
    U.mark(u, st.marker, ms)
    -- The key's watch: when the gate opens or expires the state finishes and the loop lets go.
    U.run(u, "red_gate", st, 1000, function(x)
        if g.open or now() > g.until_ then
            return false
        end
        if g.key_guid then
            local k = U.fetch(x, g.key_guid)
            if not k or k:IsDead() then
                g.open = true
                U.tell(x, "The red gate opens.")
                return false
            end
        end
    end, nil, "red_gate_key")
    F.loop(u, "red_gate", st, function(x, _, dist)
        local px, py, pz = F.edge(x, st, dist, true, 2)
        if px and U.blink(x, px, py, pz, x:GetO(), true) then
            U.tell(x, "The red gate throws you back inside.")
        end
    end)
end, free_walker("Gatebreaker: sealed areas can't hold you."))

-- C5 Bamboo Loop ----------------------------------------------------------------------------------
-- A player's way out is one token item (a common trade good, named on landing) brought in from
-- outside: the loop breaks when it carries more of it than when the loop began.

local TOKENS = {
    { 2589, "Linen Cloth" }, { 2835, "Rough Stone" }, { 2770, "Copper Ore" }, { 2447, "Peacebloom" },
    { 765, "Silverleaf" }, { 2318, "Light Leather" }, { 4306, "Silk Cloth" }, { 2449, "Earthroot" },
}

define("bamboo_loop", function(u, s, amt, d, brew)
    local ms = span(d)
    local st, kept = begin("bamboo_loop", u, ms, nil, true)
    if kept then
        return
    end
    st.c, st.r, st.marker = U.centre(u, brew), math.min(25, 10 + s * 1.5), "mot_mk_bamboo"
    U.mark(u, st.marker, ms)
    if u:GetTypeId() == 4 then
        local t = TOKENS[math.random(1, #TOKENS)]
        st.token, st.had = t[1], u:GetItemCount(t[1])
        U.tell(u, "Bamboo closes around you. Only " .. t[2] .. " brought in from outside opens the loop.")
    end
    F.loop(u, "bamboo_loop", st, function(x, _, dist)
        if st.token and x:GetItemCount(st.token) > st.had then
            U.tell(x, "The bamboo parts for what you were brought.")
            return false
        end
        local px, py, pz = F.edge(x, st, dist, true, 2)
        if px then
            U.blink(x, px, py, pz, x:GetO(), true)
        end
    end)
end)

-- C6 Leshy's Path (simplified) --------------------------------------------------------------------
-- Leaving the area returns it to where it entered (where the brew found it); a player reels (the
-- drunk wobble the client already draws). The map drift is dropped.

define("leshys_path", function(u, s, amt, d)
    local ms = span(d)
    local st, kept = begin("leshys_path", u, ms, nil, true)
    if kept then
        return
    end
    st.c, st.r, st.marker = U.pos(u), math.min(35, 20 + s * 2), "mot_mk_leshy"
    U.mark(u, st.marker, ms)
    if u:GetTypeId() == 4 then
        st.drunk_was = u:GetDrunkValue()
        st.drunk = math.min(100, 40 + math.floor(s * 6))
        u:SetDrunkValue(math.max(st.drunk_was, st.drunk))
    end
    F.loop(u, "leshys_path", st, function(x)
        if U.go(x, st.c, true) then
            U.tell(x, "The path bends: you are back where you came in.")
        end
    end)
    if st.drunk then
        U.run(u, "leshys_path", st, 5000, function(x)
            if x:GetDrunkValue() < st.drunk then
                x:SetDrunkValue(st.drunk)
            end
        end, function(x)
            if x:GetTypeId() == 4 then
                x:SetDrunkValue(st.drunk_was or 0)
            end
        end, "leshys_drunk")
    end
end, function(u, s, amt, d)
    local ms = span(d)
    flag(u, "unbound", ms)
    E.cast(u, "immune_disorient", 0, ms)
    U.tell(u, "Inside-Out: no path can turn you around.")
end)

-- C7 Azath Ground ---------------------------------------------------------------------------------
-- A jump out of the area faster than any run (blink, teleport, leap, summon on the same map) drags it
-- back to its last spot inside and roots it.

define("azath_ground", function(u, s, amt, d, brew)
    local ms = span(d)
    local st, kept = begin("azath_ground", u, ms, nil, true)
    if kept then
        return
    end
    st.c, st.r = U.centre(u, brew), math.min(25, 12 + s * 1.5)
    st.last = U.pos(u)
    U.mark(u, "mot_mk_azath", ms)
    U.run(u, "azath_ground", st, 500, function(x)
        local p = U.pos(x)
        local jump = flat(p.x, p.y, st.last.x, st.last.y) > 14 or math.abs(p.z - st.last.z) > 15
        local inside = flat(p.x, p.y, st.c.x, st.c.y) <= st.r
        if jump and not inside and flat(st.last.x, st.last.y, st.c.x, st.c.y) <= st.r then
            if U.go(x, st.last, true) then
                U.aura(x, "mot_azath_root", 0, 3000 + s * 500)
                U.tell(x, "The ground drags you back down and holds you fast.")
            end
            return
        end
        st.last = p
    end, function(x)
        U.unmark(x, "mot_mk_azath")
    end)
end)

-- C9 Lost-Hope Ball -------------------------------------------------------------------------------
-- Every few seconds it slips into a private phase (gone from everyone's sight) and is held there,
-- then returns to the spot it left. Every exit brings a player back to its phase: the return timer,
-- the effect's end (death, map change, a ward), logout (the hook below), login, and a Lua reload
-- (the sweep at load: any online player still carrying the ball's phase bit). A creature caught
-- mid-dance by a Lua reload stays hidden until its grid reloads from the DB (no list of creatures
-- to sweep); it is stunned only for the dance itself.

function F.ball_return(x, st, stay)
    if not st.gone then
        return
    end
    local g = st.gone
    st.gone = nil
    x:SetPhaseMask(g.phase, true)
    U.unmark(x, "mot_ball_stun")
    if not stay and not x:IsDead() and x:GetMapId() == g.map then
        x:NearTeleport(g.x, g.y, g.z, g.o)
    end
end

-- A player carrying the ball's phase bit with no dance running (logout, reload): back to normal.
function F.ball_rescue(p)
    local ph = p:GetPhaseMask()
    if bit32.band(ph, C.BALL_PHASE) ~= 0 then
        local st = S.lost_hope_ball[key(p)]
        if st and st.gone then
            F.ball_return(p, st, true)
        else
            p:SetPhaseMask(1, true)
        end
        U.unmark(p, "mot_ball_stun")
    end
end

define("lost_hope_ball", function(u, s, amt, d)
    local ms = span(d)
    local st, kept = begin("lost_hope_ball", u, ms, nil, true)
    if kept then
        return
    end
    local every_ms = math.max(5000, 12000 - s * 1000)
    local away = math.min(5000, 2000 + s * 300)
    st.next = now() + 2000
    U.mark(u, "mot_mk_blink", ms)
    U.run(u, "lost_hope_ball", st, 500, function(x)
        if st.gone or now() < st.next then
            return
        end
        -- Eggshell (w3_control) holds the unit in its own phase and puts the phase back when it
        -- hatches: a dance now would save the egg's phase as the one to return to, and the unit
        -- would stay hidden for good. It dances once it has hatched.
        if bit32.band(x:GetPhaseMask(), C.EGG_PHASE) ~= 0 then
            return
        end
        st.next = now() + every_ms + away
        if not U.can_move(x, true) then
            return
        end
        local p = U.pos(x)
        p.phase = x:GetPhaseMask()
        if bit32.band(p.phase, C.BALL_PHASE) ~= 0 then
            p.phase = 1
        end
        st.gone = p
        x:SetPhaseMask(C.BALL_PHASE, true)
        U.aura(x, "mot_ball_stun", 0, away)
        U.tell(x, "A distant dance floor... the music stops as suddenly as it began.")
        U.later(x, away, function(y)
            F.ball_return(y, st)
        end)
    end, function(x)
        F.ball_return(x, st)
        U.unmark(x, "mot_mk_blink")
    end)
end, function(u, s, amt, d)
    -- Unbidden: no teleport, pull or displacement.
    local ms = span(d)
    flag(u, "pinned", ms)
    flag(u, "lodestone", ms)
    U.aura(u, "mot_unmovable", 0, ms)
    U.aura(u, "mot_unmovable_b", 0, ms)
end)

-- C10 Skipping Space ------------------------------------------------------------------------------

define("skipping_space", function(u, s, amt, d)
    local ms = span(d)
    local st = begin("skipping_space", u, ms, { cd = 0 }, true)
    st.chance = pct(s, 4, 35)
    U.mark(u, "mot_mk_skip", ms)
end, function(u, s, amt, d)
    local ms = span(d)
    flag(u, "pinned", ms)
end)

-- From the damage dispatcher (victim side).
function F.skip(a, v, ak, vk)
    local st = active("skipping_space", vk)
    if not st or ak == vk or now() < (st.cd or 0) or math.random(1, 100) > st.chance then
        return
    end
    st.cd = now() + 3000
    local ag = a:GetGUID()
    U.later(v, 1, function(x)
        local at = U.fetch(x, ag)
        if not at or at:IsDead() or x:GetDistance(at) > 30 then
            return
        end
        local px, py, pz = at:GetRelativePoint(2.5, math.pi)
        U.blink(x, px, py, pz, at:GetO(), false)
    end)
end

-- C11 Hiccup Blink --------------------------------------------------------------------------------

function F.hop(x, dist)
    for _ = 1, 4 do
        local a = math.random() * 2 * math.pi
        local px, py = x:GetX() + math.cos(a) * dist, x:GetY() + math.sin(a) * dist
        local pz = U.spot(x, px, py, x:GetZ(), dist <= 6)
        if pz then
            return px, py, pz
        end
    end
end

define("hiccup_blink", function(u, s, amt, d)
    local ms = span(d)
    local st, kept = begin("hiccup_blink", u, ms, nil, true)
    if kept then
        return
    end
    local gap = math.max(2000, 8000 - s * 600)
    local dist = math.min(12, 3 + s)
    st.next = now() + gap
    U.mark(u, "mot_mk_hiccup", ms)
    U.run(u, "hiccup_blink", st, 500, function(x)
        if now() < st.next then
            return
        end
        st.next = now() + gap * (0.7 + math.random() * 0.6)
        local px, py, pz = F.hop(x, dist)
        if px then
            U.blink(x, px, py, pz, x:GetO(), true)
        end
    end, function(x)
        U.unmark(x, "mot_mk_hiccup")
    end)
end, function(u, s, amt, d)
    -- Lodestone: no teleport, pull or knockback.
    local ms = span(d)
    flag(u, "pinned", ms)
    flag(u, "lodestone", ms)
    E.cast(u, "immune_knockback", 0, ms)
    U.aura(u, "mot_unmovable_b", 0, ms)
end)

-- C12 Clap Swap -----------------------------------------------------------------------------------
-- The bearer and the brewer trade places whenever either claps. Drunk by yourself: clap at a target
-- and you trade places with it.

function F.clap_link(a, b, guid, ms)
    L.claps[a] = L.claps[a] or {}
    L.claps[a][b] = { guid = guid, until_ = now() + ms }
end

-- Whom a self-drunk Clap Swap may trade places with (owner rule, 2026-12-06: any ally). What
-- U.may_displace allows (a groupmate, the bearer's own servant, a hostile creature), and any unit
-- friendly to the bearer, world NPCs included; always alive, in range, in sight and movable. A
-- swapped world NPC walks home afterwards (F.clap_home).
local CLAP_RANGE = 40
local CLAP_MARKS = 12 -- no more marked targets than this, the nearest first
local CLAP_COLOUR = "66ccff"

-- The units friendly to `p` within clap range, by key.
function F.clap_friends(p)
    local set = {}
    local ok, list = pcall(function()
        return p:GetFriendlyUnitsInRange(CLAP_RANGE)
    end)
    for _, o in ipairs(ok and list or {}) do
        set[key(o)] = true
    end
    return set
end

function F.clap_ok(p, o, friends)
    if not p or not o or key(p) == key(o) or o:IsDead() or p:GetDistance(o) > CLAP_RANGE then
        return false
    end
    if U.may_displace(p, o) then
        return true
    end
    friends = friends or F.clap_friends(p)
    return friends[key(o)] == true and p:IsWithinLoS(o) and U.can_move(o, true)
end

-- Everything `p` could trade places with now, nearest first: its live clap links, and with the
-- effect on itself, whatever F.clap_ok allows.
function F.clap_targets(p)
    local list, seen = {}, {}
    local pk, t = key(p), now()
    for bk, l in pairs(L.claps[pk] or {}) do
        if l.until_ >= t then
            local o = U.fetch(p, l.guid)
            if o and not o:IsDead() and p:GetDistance(o) <= CLAP_RANGE then
                seen[bk] = true
                list[#list + 1] = o
            end
        end
    end
    if active("clap_swap", pk) then
        local friends = F.clap_friends(p)
        for _, o in ipairs(U.near(p, CLAP_RANGE)) do
            if not seen[key(o)] and F.clap_ok(p, o, friends) then
                list[#list + 1] = o
            end
        end
    end
    table.sort(list, function(a, b)
        return p:GetDistance(a) < p:GetDistance(b)
    end)
    while #list > CLAP_MARKS do
        table.remove(list)
    end
    return list
end

-- A world NPC moved by a swap goes back where it stands, once it is out of any fight.
function F.clap_home(o)
    if not o or o:GetTypeId() ~= 3 or U.owned_by_player(o) then
        return
    end
    U.later(o, 8000, function(c)
        if not c:IsDead() and not c:IsInCombat() then
            pcall(function()
                c:MoveHome()
            end)
        end
    end)
end

define("clap_swap", function(u, s, amt, d, brew)
    local ms = span(d)
    local st, kept = begin("clap_swap", u, ms, nil, true)
    U.mark(u, "mot_mk_clap", ms)
    local b = U.brewer(u, brew)
    local uk = key(u)
    local sfx = RUSTWRATH_SFX
    if b and key(b) ~= uk then
        F.clap_link(key(b), uk, u:GetGUID(), ms)
        F.clap_link(uk, key(b), b:GetGUID(), ms)
        U.tell(b, "Clap to trade places with " .. u:GetName() .. ".")
        U.tell(u, "Clap to trade places with " .. b:GetName() .. ".")
        -- Each sees the other marked for as long as the link lasts (a mark is for one player's
        -- eyes: a creature at either end is shown nothing).
        if sfx then
            if b:GetTypeId() == 4 then
                sfx.mark("clap:" .. key(b) .. ":" .. uk, u, CLAP_COLOUR, ms / 1000, b)
            end
            if u:GetTypeId() == 4 then
                sfx.mark("clap:" .. uk .. ":" .. key(b), b, CLAP_COLOUR, ms / 1000, u)
            end
        end
    else
        U.tell(u, "Clap at someone to trade places with them. With no target, the nearest marked one.")
    end
    -- The bearer sees every unit it could trade places with marked, while the effect lasts.
    if sfx and not kept and u:GetTypeId() == 4 then
        U.run(u, "clap_swap", st, 1500, function(x)
            for _, o in ipairs(F.clap_targets(x)) do
                sfx.mark("clap:" .. key(x) .. ":" .. key(o), o, CLAP_COLOUR, 2.2, x)
            end
        end)
    end
end)

-- Trades the places of two units; both must be movable (a harmful move for anyone but the clapper).
function F.swap(a, b, a_harm, b_harm)
    if not a or not b or a:IsDead() or b:IsDead() or a:GetMapId() ~= b:GetMapId() or a:GetDistance(b) > 60 then
        return false
    end
    if not U.can_move(a, a_harm) or not U.can_move(b, b_harm) then
        return false
    end
    if not a:IsWithinLoS(b) then
        return false -- never through a wall or a closed door
    end
    local pa, pb = U.pos(a), U.pos(b)
    a:NearTeleport(pb.x, pb.y, pb.z, pb.o)
    b:NearTeleport(pa.x, pa.y, pa.z, pa.o)
    return true
end

on_emote(C.EMOTE.clap, function(p, target_guid)
    local pk = key(p)
    local t = now()
    local links = L.claps[pk]
    local chosen
    if links then
        local best, bd
        for bk, l in pairs(links) do
            if l.until_ < t then
                links[bk] = nil
            else
                local o = U.fetch(p, l.guid)
                if o and not o:IsDead() then
                    if target_guid and tostring(target_guid) == bk then
                        chosen = o
                        break
                    end
                    local dd = p:GetDistance(o)
                    if dd <= 40 and (not bd or dd < bd) then
                        best, bd = o, dd
                    end
                end
            end
        end
        chosen = chosen or best
    end
    if not chosen and active("clap_swap", pk) then
        -- Drunk by yourself: the target, when it is one F.clap_ok allows; with no target (or one
        -- that may not be moved), the nearest unit that is.
        local o = target_guid and U.fetch(p, target_guid)
        if o and F.clap_ok(p, o) then
            chosen = o
        else
            chosen = F.clap_targets(p)[1]
        end
    end
    if not chosen then
        if active("clap_swap", pk) then
            U.tell(p, "Nothing in sight to trade places with.")
        end
        return
    end
    local cg = chosen:GetGUID()
    U.later(p, 1, function(x)
        local o = U.fetch(x, cg)
        if o and F.swap(x, o, false, true) then
            local sfx = RUSTWRATH_SFX
            if sfx then
                sfx.burst("clapa:" .. key(x), x, "aaddff", 0.6, 14)
                sfx.burst("clapb:" .. key(x), o, "aaddff", 0.6, 14)
            end
            F.clap_home(o)
        end
    end)
end)

-- C13 Place Swap ----------------------------------------------------------------------------------
-- At the end the bearer and the brewer trade places (drunk by yourself: your target). Ward Rescue
-- Swap: the brewer swaps in the moment the bearer drops below a third of health.

function F.partner_of(x, st)
    local b = st.by and U.fetch(x, st.by)
    if b and key(b) ~= key(x) then
        return b
    end
    local v = x:GetVictim()
    if not v and x:GetTypeId() == 4 then
        v = x:GetSelection()
    end
    if v and key(v) ~= key(x) and (v:GetTypeId() == 3 or v:GetTypeId() == 4) and U.may_displace(x, v) then
        return v
    end
end

define("place_swap", function(u, s, amt, d, brew)
    local ms = span(d)
    local st, kept = begin("place_swap", u, ms, nil, true)
    if kept then
        return
    end
    st.by = brew and (brew.by or brew.brewer)
    U.mark(u, "mot_mk_swap", ms)
    U.run(u, "place_swap", st, 1000, function() end, function(x)
        U.unmark(x, "mot_mk_swap")
        if x:IsDead() or now() < st.until_ - 1500 then
            return -- ended early (death, map change): no swap
        end
        local p = F.partner_of(x, st)
        if p and F.swap(x, p, false, true) then
            U.tell(x, "Place swap: you trade places with " .. p:GetName() .. ".")
        end
    end)
end, function(u, s, amt, d, brew)
    local ms = span(d)
    local st = begin("rescue_swap", u, ms, nil, true)
    st.by = brew and (brew.by or brew.brewer)
    flag(u, "rescue_swap", ms)
end)

-- From the damage dispatcher (victim side): the hit leaves it below a third.
function F.rescue(v, vk, out)
    local st = active("rescue_swap", vk)
    if not st or st.used or v:GetHealth() - out > v:GetMaxHealth() / 3 then
        return
    end
    st.used = true
    U.later(v, 1, function(x)
        local b = st.by and U.fetch(x, st.by)
        if not b or key(b) == key(x) then
            b = U.nearest(x, (function()
                local l = {}
                for _, f in ipairs(U.friends(x, 30)) do
                    if f:GetTypeId() == 4 then
                        table.insert(l, f)
                    end
                end
                return l
            end)())
        end
        if b and F.swap(x, b, false, false) then
            U.tell(x, b:GetName() .. " swaps in to take your place.")
            U.tell(b, "Rescue swap: you take " .. x:GetName() .. "'s place.")
        end
        finish("rescue_swap", key(x), st)
    end)
end

-- C14 Shadow Exchange -----------------------------------------------------------------------------
-- Players: /beckon trades places with your pet or another creature you own within 40 yd. A
-- creature bearer has no command to give (it keeps the mark only).

define("shadow_exchange", function(u, s, amt, d)
    local ms = span(d)
    begin("shadow_exchange", u, ms, { cd = 0 }, true)
    U.mark(u, "mot_mk_exchange", ms)
    U.tell(u, "Beckon (/beckon) to trade places with your servant.")
end)

on_emote(C.EMOTE.beckon, function(p)
    local st = active("shadow_exchange", key(p))
    if not st or now() < st.cd then
        return
    end
    st.cd = now() + 4000
    U.later(p, 1, function(x)
        local servant = U.fetch(x, x:GetPetGUID())
        if not servant then
            local me = key(x)
            for _, m in ipairs(x:GetCreaturesInRange(40) or {}) do
                if tostring(m:GetOwnerGUID()) == me and not m:IsDead() then
                    servant = m
                    break
                end
            end
        end
        if not servant then
            U.tell(x, "No servant answers.")
            return
        end
        F.swap(x, servant, false, false)
    end)
end)

-- C15 Any Door ------------------------------------------------------------------------------------
-- The mark is where it stood when the brew landed. Portals (teleporting area triggers) and doors
-- (gameobject type 0 within 3 yd) lead there instead, once.

function F.go_info(entry)
    local info = L.gotype[entry]
    if info == nil then
        -- Data0/Data1: a door's or button's (startOpen, lockId); a chest's (lockId, lootId).
        local q = WorldDBQuery("SELECT type, Data0, Data1, (ScriptName <> '' OR AIName <> '') FROM gameobject_template"
            .. " WHERE entry = " .. tonumber(entry))
        if q then
            local t, d0, d1 = q:GetUInt32(0), q:GetUInt32(1), q:GetInt32(2)
            info = { type = t, scripted = q:GetUInt32(3) ~= 0,
                lock = (t == 3 and d0) or ((t == 0 or t == 1) and d1) or 0,
                loot = t == 3 and d1 or 0 }
        else
            info = false
        end
        L.gotype[entry] = info
    end
    return info or nil
end

function F.door_home(x, st)
    if flat(x:GetX(), x:GetY(), st.m.x, st.m.y) < 10 or not U.go(x, st.m, false) then
        return false
    end
    finish("any_door", key(x), st)
    U.unmark(x, "mot_mk_door")
    U.tell(x, "The door opens onto the place you marked.")
    return true
end

define("any_door", function(u, s, amt, d)
    local ms = span(d)
    local st, kept = begin("any_door", u, ms, nil, true)
    if kept then
        return
    end
    st.m = U.pos(u)
    U.mark(u, "mot_mk_door", ms)
    U.tell(u, "This spot is marked: the next door or portal you pass brings you back here.")
    U.run(u, "any_door", st, 500, function(x)
        for _, go in ipairs(x:GetGameObjectsInRange(3) or {}) do
            local info = F.go_info(go:GetEntry())
            if info and info.type == 0 then
                if F.door_home(x, st) then
                    return false
                end
            end
        end
    end, function(x)
        U.unmark(x, "mot_mk_door")
    end)
end)

-- From the area trigger hook: true when the trigger was taken over (the stock teleport is skipped).
function F.portal(p, trigger)
    local st = active("any_door", key(p))
    if not st or p:GetMapId() ~= st.m.map then
        return false
    end
    if L.porter[trigger] == nil then
        L.porter[trigger] = WorldDBQuery("SELECT 1 FROM areatrigger_teleport WHERE ID = " .. tonumber(trigger)) ~= nil
    end
    if not L.porter[trigger] or flat(p:GetX(), p:GetY(), st.m.x, st.m.y) < 10 or st.m.tr
        or not U.can_move(p, false) then
        return false
    end
    U.later(p, 1, function(x)
        F.door_home(x, st)
    end)
    return true
end

-- C16 Drawn Doorway -------------------------------------------------------------------------------

define("drawn_doorway", function(u, s, amt, d, brew)
    local ms = span(d)
    local st, kept = begin("drawn_doorway", u, ms, { ready = false }, true)
    if kept then
        return
    end
    st.a = U.pos(u)
    st.b = U.far_point(u, brew, 8, 25)
    st.b.map, st.b.tr = st.a.map, st.a.tr
    U.mark(u, "mot_mk_doorway", ms)
    U.tell(u, string.format("Two inked circles: one at your feet, one %d yards %s.",
        math.floor(flat(st.a.x, st.a.y, st.b.x, st.b.y)), U.compass(u, st.b.x, st.b.y)))
    U.run(u, "drawn_doorway", st, 500, function(x)
        local da = flat(x:GetX(), x:GetY(), st.a.x, st.a.y)
        local db = flat(x:GetX(), x:GetY(), st.b.x, st.b.y)
        if not st.ready then
            st.ready = da > 3 and db > 3
            return
        end
        local to = (da < 2 and st.b) or (db < 2 and st.a) or nil
        if to then
            st.ready = false
            to.o = x:GetO()
            U.go(x, to, false, 0.3)
        end
    end, function(x)
        U.unmark(x, "mot_mk_doorway")
    end)
end)

-- C17 Pulse Markers (simplified) ------------------------------------------------------------------
-- Two stakes: one where the brew found the player, one at the throw point (or 20 yd ahead). A
-- harmful spell the player lands within 6 yd of the first stake is cast again, triggered, from the
-- second stake at the enemy nearest it. Creatures cast no tracked spells: no echo for them.

define("pulse_markers", function(u, s, amt, d, brew)
    local ms = span(d)
    local st, kept = begin("pulse_markers", u, ms, { cd = 0 }, true)
    if kept then
        return
    end
    st.a = U.pos(u)
    st.b = U.far_point(u, brew, 8, 20)
    U.mark(u, "mot_mk_stakes", ms)
    U.tell(u, "Stakes planted: harmful spells you land near the first stake echo from the second, "
        .. U.compass(u, st.b.x, st.b.y) .. ".")
end)

-- May a stake (a creature) recast this player spell? Many spell scripts and core dummy handlers take
-- their caster for a player without checking (a crash, not a fizzle), so only plain spells echo: no
-- dummy, script, trigger, summon, teleport, jump, knockback, pull or charge effects, and no row in
-- spell_script_names for the spell or its first rank. Cached per spell id.
local ECHO = {}
local ECHO_BAD = { 3, 5, 28, 41, 42, 64, 77, 96, 98, 124, 140, 142, 144, 145, 149, 151 }
function F.echo_ok(id, si)
    if ECHO[id] ~= nil then
        return ECHO[id]
    end
    local ok = true
    for _, e in ipairs(ECHO_BAD) do
        if si:HasEffect(e) then
            ok = false
            break
        end
    end
    if ok then
        local first = id
        local r = WorldDBQuery("SELECT first_spell_id FROM spell_ranks WHERE spell_id = " .. tonumber(id))
        if r then
            first = r:GetUInt32(0)
        end
        ok = WorldDBQuery("SELECT 1 FROM spell_script_names WHERE spell_id IN (" .. tonumber(id) .. ", -"
            .. tonumber(first) .. ")") == nil
    end
    ECHO[id] = ok
    return ok
end

on_cast(function(p, spell, id)
    local pk = key(p)
    local st = active("pulse_markers", pk)
    if not st or now() < st.cd or p:GetMapId() ~= st.a.map then
        return
    end
    local si = GetSpellInfo(id)
    if not si or si:IsPositive() or not F.echo_ok(id, si) then
        return
    end
    local tx, ty
    local t = spell:GetTarget()
    if t and t.GetTypeId and (t:GetTypeId() == 3 or t:GetTypeId() == 4) then
        tx, ty = t:GetX(), t:GetY()
    else
        tx, ty = F.dest(spell)
    end
    if not tx or flat(tx, ty, st.a.x, st.a.y) > 6 then
        return
    end
    st.cd = now() + 1500
    U.later(p, 400, function(x)
        local stake = x:SpawnCreature(C.TRIGGER, st.b.x, st.b.y, st.b.z, 0, C.TIMED_DESPAWN, 4000)
        if not stake then
            return
        end
        stake:SetFaction(x:GetFaction())
        local foe = U.nearest(stake, U.foes(stake, 30))
        if foe then
            stake:CastSpell(foe, id, true)
        end
    end)
end)

-- C18 Black Barn ----------------------------------------------------------------------------------
-- Every 6 s a doorway opens 2-5 yd ahead of it (a creature walks into it; a player sees the warning);
-- within 1.5 yd of one, it is pulled to one fixed spot 60 yd away.

define("black_barn", function(u, s, amt, d)
    local ms = span(d)
    local st, kept = begin("black_barn", u, ms, { doors = {} }, true)
    if kept then
        return
    end
    -- The far spot: open terrain in sight, tried in a few directions and distances; none found (a
    -- dungeon, a building, a cave) and the doorways never form.
    for _ = 1, 8 do
        local a, r = math.random() * 2 * math.pi, 30 + math.random() * 30
        local fx, fy = u:GetX() + math.cos(a) * r, u:GetY() + math.sin(a) * r
        local fz = U.spot(u, fx, fy, u:GetZ())
        if fz then
            st.spot = { x = fx, y = fy, z = fz, map = u:GetMapId() }
            break
        end
    end
    st.next = now() + 2000
    U.mark(u, "mot_mk_barn", ms)
    U.run(u, "black_barn", st, 500, function(x)
        local t = now()
        if not st.spot then
            return false
        end
        if t >= st.next then
            st.next = t + 6000
            local px, py, pz = x:GetRelativePoint(2 + math.random() * 3, (math.random() - 0.5) * 1.2)
            table.insert(st.doors, { x = px, y = py, z = pz, until_ = t + 5000 })
            U.tell(x, "A dark doorway yawns open just ahead of you.")
        end
        for i = #st.doors, 1, -1 do
            local dr = st.doors[i]
            if dr.until_ < t then
                table.remove(st.doors, i)
            elseif flat(x:GetX(), x:GetY(), dr.x, dr.y) < 1.5 and math.abs(x:GetZ() - dr.z) < 3 then
                st.doors = {}
                -- Checked again from where it stands now: still open ground, still in sight.
                local sz = U.spot(x, st.spot.x, st.spot.y, st.spot.z)
                if sz and U.blink(x, st.spot.x, st.spot.y, sz, x:GetO(), true) then
                    U.tell(x, "You stumble through the dark doorway and out somewhere else.")
                end
                return
            end
        end
    end, function(x)
        U.unmark(x, "mot_mk_barn")
    end)
end)

-- C19 Anchor Travel -------------------------------------------------------------------------------

function F.anchor_go(x, st)
    if st.gone then
        return
    end
    st.gone = true
    -- Riders: players and player-owned creatures only (a town guard or vendor brushing past stays).
    local riders = {}
    for _, f in ipairs(U.friends(x, 3)) do
        if (f:GetTypeId() == 4 or U.owned_by_player(f)) and not has_flag(key(f), "unmoored")
            and U.can_move(f, true) then
            table.insert(riders, f)
        end
    end
    if not U.go(x, st.a, false) then
        return
    end
    for i, f in ipairs(riders) do
        local a = i * 1.3
        f:NearTeleport(st.a.x + math.cos(a) * 1.5, st.a.y + math.sin(a) * 1.5, st.a.z + 0.3, f:GetO())
        U.tell(f, "You are dragged along to " .. x:GetName() .. "'s anchor.")
    end
    U.tell(x, "You return to your anchor.")
end

define("anchor_travel", function(u, s, amt, d)
    local ms = span(d)
    local st, kept = begin("anchor_travel", u, ms, nil, true)
    if kept then
        return
    end
    st.a = U.pos(u)
    U.mark(u, "mot_mk_anchor", ms)
    U.tell(u, "Anchor set. Wave (/wave) to return early; you return when it ends.")
    U.run(u, "anchor_travel", st, 1000, function() end, function(x)
        U.unmark(x, "mot_mk_anchor")
        if not x:IsDead() and x:GetMapId() == st.a.map then
            F.anchor_go(x, st)
        end
    end)
end, function(u, s, amt, d)
    flag(u, "unmoored", span(d))
end)

on_emote(C.EMOTE.wave, function(p)
    local st = active("anchor_travel", key(p))
    if st and not st.gone then
        U.later(p, 1, function(x)
            F.anchor_go(x, st)
            finish("anchor_travel", key(x), st)
            U.unmark(x, "mot_mk_anchor")
        end)
    end
end)

-- C20 Rewind Tincture -----------------------------------------------------------------------------

function F.rewind(x, snap)
    if has_flag(key(x), "unrewindable") then
        return false
    end
    if snap.x then
        U.go(x, snap, false)
    end
    x:SetHealth(math.max(1, math.min(x:GetMaxHealth(), snap.hp)))
    if snap.power then
        x:SetPower(snap.power, snap.ptype)
    end
    return true
end

define("rewind_tincture", function(u, s, amt, d)
    local ms = span(d)
    if has_flag(key(u), "unrewindable") then
        return
    end
    local st, kept = begin("rewind_tincture", u, ms, nil, true)
    if kept then
        return
    end
    st.snap = U.pos(u)
    st.snap.hp, st.snap.ptype = u:GetHealth(), u:GetPowerType()
    st.snap.power = u:GetPower(st.snap.ptype)
    st.drain = pct(s, 3, 30)
    U.mark(u, "mot_mk_rewind", ms)
    U.run(u, "rewind_tincture", st, 1000, function() end, function(x)
        U.unmark(x, "mot_mk_rewind")
        if not st.used and not x:IsDead() and now() >= st.until_ - 1500 then
            st.used = true
            if F.rewind(x, st.snap) then
                U.tell(x, "The tincture runs out and the world rewinds around you.")
            end
        end
    end)
end, function(u, s, amt, d)
    flag(u, "unrewindable", span(d))
end)

-- From the damage dispatcher: a killing blow on a rewinding unit is cancelled; it rewinds and pays
-- with a long max-health drain. Returns true when it took the blow.
function F.rewind_lethal(v, vk)
    local st = active("rewind_tincture", vk)
    if not st or st.used or has_flag(vk, "unrewindable") then
        return false
    end
    st.used = true
    U.later(v, 1, function(x)
        if x:IsDead() then
            return
        end
        F.rewind(x, st.snap)
        U.aura(x, "mot_rewind_drain", -st.drain, 120000)
        U.unmark(x, "mot_mk_rewind")
        U.tell(x, "Death slides off you as time rewinds, at a price.")
        finish("rewind_tincture", key(x), st)
    end)
    return true
end

-- C21 Six-Second Snapback -------------------------------------------------------------------------
-- A ring buffer (0.5 s) of position and health; once, on /gasp or a killing blow, both snap back to
-- six seconds ago. Ward Snap the Hunters: the nearest enemy's position snaps back instead, on /gasp
-- or when the bearer drops below 35%.

function F.ring_push(list, rec, n)
    table.insert(list, rec)
    if #list > n then
        table.remove(list, 1)
    end
end

define("six_second_snapback", function(u, s, amt, d)
    local ms = span(d)
    local st, kept = begin("six_second_snapback", u, ms, { buf = {} }, true)
    if kept then
        return
    end
    U.mark(u, "mot_mk_snap", ms)
    U.tell(u, "Gasp (/gasp) to snap six seconds back; a killing blow does it for you.")
    U.run(u, "six_second_snapback", st, 500, function(x)
        local p = U.pos(x)
        p.hp = x:GetHealth()
        F.ring_push(st.buf, p, 13)
    end, function(x)
        U.unmark(x, "mot_mk_snap")
    end)
end, function(u, s, amt, d)
    local ms = span(d)
    local st, kept = begin("snap_hunters", u, ms, { bufs = {} }, true)
    flag(u, "snap_hunters", ms)
    if kept then
        return
    end
    U.tell(u, "Gasp (/gasp) to snap your nearest hunter six seconds back.")
    U.run(u, "snap_hunters", st, 500, function(x)
        local seen = {}
        for _, v in ipairs(U.foes(x, 30)) do
            local k = key(v)
            seen[k] = true
            st.bufs[k] = st.bufs[k] or { guid = v:GetGUID(), list = {} }
            F.ring_push(st.bufs[k].list, U.pos(v), 13)
        end
        for k in pairs(st.bufs) do
            if not seen[k] then
                st.bufs[k] = nil
            end
        end
    end)
end)

function F.snap_self(v, vk)
    local st = active("six_second_snapback", vk)
    if not st or st.used or #st.buf == 0 or has_flag(vk, "unrewindable") then
        return false
    end
    st.used = true
    local rec = st.buf[1]
    U.later(v, 1, function(x)
        F.rewind(x, rec)
        U.unmark(x, "mot_mk_snap")
        U.tell(x, "Six seconds fold back on themselves.")
        finish("six_second_snapback", key(x), st)
    end)
    return true
end

function F.snap_hunter(v, vk)
    local st = active("snap_hunters", vk)
    if not st or st.used then
        return
    end
    st.used = true
    U.later(v, 1, function(x)
        local best, bd, rec
        for k, b in pairs(st.bufs) do
            local o = U.fetch(x, b.guid)
            if o and not o:IsDead() and #b.list > 0 and not has_flag(k, "unrewindable") then
                local dd = x:GetDistance(o)
                if not bd or dd < bd then
                    best, bd, rec = o, dd, b.list[1]
                end
            end
        end
        if best and U.go(best, rec, true) then
            U.tell(x, best:GetName() .. " snaps six seconds back.")
        end
    end)
end

on_emote(C.EMOTE.gasp, function(p)
    local pk = key(p)
    if not F.snap_self(p, pk) then
        F.snap_hunter(p, pk)
    end
end)

-- C22 Displacement Incident -----------------------------------------------------------------------

define("displacement_incident", function(u, s, amt, d, brew)
    local ms = math.min(span(d), 6000 + s * 500)
    local st, kept = begin("displacement_incident", u, ms, nil, true)
    if kept then
        return
    end
    st.c = U.centre(u, brew)
    st.w = 15 + s * 3
    U.mark(u, "mot_mk_rift", ms)
    U.run(u, "displacement_incident", st, 2000, function(x)
        U.toward(x, st.c.x, st.c.y, true, 2)
    end, function(x)
        U.unmark(x, "mot_mk_rift")
        if x:IsDead() or now() < st.until_ - 2500 then
            return
        end
        for _ = 1, 5 do
            local a, r = math.random() * 2 * math.pi, st.w * (0.4 + math.random() * 0.6)
            local px, py = st.c.x + math.cos(a) * r, st.c.y + math.sin(a) * r
            local h = U.spot(x, px, py, x:GetZ())
            if h then
                if U.blink(x, px, py, h, x:GetO(), true) then
                    U.tell(x, "The rift spits you out somewhere else.")
                end
                return
            end
        end
    end)
end, function(u, s, amt, d)
    local ms = span(d)
    flag(u, "pinned", ms)
    flag(u, "lodestone", ms)
    U.aura(u, "mot_unmovable", 0, ms)
end)

-- C23 Fairy Ring Hours ----------------------------------------------------------------------------
-- The ring (3 yd) is where the brew landed. Stepping in (from outside) sends the unit 30 yd (day) or
-- 60 yd (night) along the direction the hour hand points, 12 o'clock being north.

define("fairy_ring_hours", function(u, s, amt, d, brew)
    local ms = span(d)
    local st, kept = begin("fairy_ring_hours", u, ms, nil, true)
    if kept then
        return
    end
    st.c = U.centre(u, brew)
    st.inside = flat(u:GetX(), u:GetY(), st.c.x, st.c.y) < 3
    st.cd = 0
    U.mark(u, "mot_mk_ring", ms)
    U.run(u, "fairy_ring_hours", st, 500, function(x)
        local inside = flat(x:GetX(), x:GetY(), st.c.x, st.c.y) < 3
        local entered = inside and not st.inside
        st.inside = inside
        if not entered or now() < st.cd then
            return
        end
        st.cd = now() + 5000
        local hour = tonumber(os.date("*t", GetGameTime()).hour) or 12
        local a = -(hour % 12) / 12 * 2 * math.pi
        local r = (hour < 6 or hour >= 20) and 60 or 30
        local px, py = st.c.x + math.cos(a) * r, st.c.y + math.sin(a) * r
        local pz = U.spot(x, px, py, x:GetZ())
        if not pz then
            U.tell(x, "The ring hums, but the hour points nowhere you could stand.")
            return
        end
        if U.blink(x, px, py, pz, a, false) then
            U.tell(x, string.format("The ring answers the hour (%d o'clock) and sets you down elsewhere.", hour))
        end
    end, function(x)
        U.unmark(x, "mot_mk_ring")
    end)
end)

-- C24 Lovers' Cord --------------------------------------------------------------------------------
-- The partner is the brewer, else the nearest friend. Past 15 yd both are yanked toward each other
-- and hurt; a heal on either heals the other by as much (our heal is not mirrored back).

local CORD = {} -- unit key -> { partner key -> partner guid, until_ }

function F.cord_link(a, b, bguid, ms)
    CORD[a] = CORD[a] or {}
    CORD[a][b] = { guid = bguid, until_ = now() + ms }
end

define("lovers_cord", function(u, s, amt, d, brew)
    local ms = span(d)
    local uk = key(u)
    if has_flag(uk, "severed") then
        return
    end
    local st, kept = begin("lovers_cord", u, ms, nil, true)
    if kept then
        return
    end
    local p = U.brewer(u, brew)
    if not p or key(p) == uk or u:GetDistance(p) > 40 then
        -- A player's fallback partner is another player or its own servant, never a world NPC
        -- (a guard or vendor would be yanked about and hurt).
        local l = {}
        for _, f in ipairs(U.friends(u, 20)) do
            if u:GetTypeId() == 3 or f:GetTypeId() == 4 or U.owned_by_player(f) then
                table.insert(l, f)
            end
        end
        p = U.nearest(u, l)
    end
    if not p or has_flag(key(p), "severed") then
        st.closed = true
        return
    end
    st.p = p:GetGUID()
    F.cord_link(uk, key(p), st.p, ms)
    F.cord_link(key(p), uk, u:GetGUID(), ms)
    U.mark(u, "mot_mk_cord", ms)
    U.mark(p, "mot_mk_cord", ms)
    U.tell(u, "A cord ties you to " .. p:GetName() .. ".")
    U.tell(p, "A cord ties you to " .. u:GetName() .. ".")
    local hurt = amt * 0.5
    U.run(u, "lovers_cord", st, 1000, function(x)
        local q = U.fetch(x, st.p)
        if not q or q:IsDead() or has_flag(key(x), "severed") or has_flag(key(q), "severed") then
            return false
        end
        if x:GetDistance(q) > 15 then
            local mx, my = (x:GetX() + q:GetX()) / 2, (x:GetY() + q:GetY()) / 2
            U.toward(x, mx, my, true, 3)
            U.toward(q, mx, my, true, 3)
            U.nuke(x, "mot_nuke_physical", hurt)
            U.nuke(q, "mot_nuke_physical", hurt)
        end
    end, function(x)
        U.unmark(x, "mot_mk_cord")
        local q = U.fetch(x, st.p)
        if q then
            U.unmark(q, "mot_mk_cord")
            if CORD[key(q)] then
                CORD[key(q)][key(x)] = nil
            end
        end
        if CORD[key(x)] then
            CORD[key(x)][key(q or x)] = nil
        end
    end)
end, function(u, s, amt, d)
    -- Severed: cords, pairs and tethers on you snap and can't form.
    local ms = span(d)
    local k = key(u)
    flag(u, "severed", ms)
    for _, id in ipairs({ "lovers_cord", "empty_pair", "bungee_tether" }) do
        if S[id][k] then
            S[id][k].until_ = now() - 1
        end
    end
end)

-- From the heal dispatcher: mirror a heal across the cord.
function F.cord_heal(r, rk, gain)
    local links = CORD[rk]
    if not links then
        return
    end
    local t = now()
    for pk, l in pairs(links) do
        if l.until_ < t then
            links[pk] = nil
        else
            local g = l.guid
            U.later(r, 1, function(x)
                local q = U.fetch(x, g)
                if q and not q:IsDead() and x:GetDistance(q) <= 60 then
                    U.heal(q, gain)
                end
            end)
        end
    end
end

-- C25 Empty Pair (dagger row) ---------------------------------------------------------------------
-- A creature follows its partner at the gap (MoveFollow). A player is never splined: when it drifts
-- more than 4 yd past the gap it is knocked back toward the partner.

define("empty_pair", function(u, s, amt, d, brew)
    local ms = span(d)
    local uk = key(u)
    if has_flag(uk, "severed") then
        return
    end
    local st, kept = begin("empty_pair", u, ms, nil, true)
    if kept then
        return
    end
    local p = U.brewer(u, brew)
    if not p or key(p) == uk or u:GetDistance(p) > 30 then
        p = U.nearest(u, U.near(u, 15))
    end
    if not p then
        st.closed = true
        return
    end
    st.p = p:GetGUID()
    st.gap = math.max(3, math.min(10, u:GetDistance(p)))
    U.mark(u, "mot_mk_pair", ms)
    U.tell(u, "You are locked at a fixed distance from " .. p:GetName() .. ".")
    U.run(u, "empty_pair", st, 500, function(x)
        local q = U.fetch(x, st.p)
        if not q or q:IsDead() or has_flag(key(x), "severed") then
            return false
        end
        if x:GetTypeId() == 3 then
            if U.can_move(x, true) and x:GetMovementType() ~= C.FOLLOW_MOTION then
                x:MoveFollow(q, st.gap, math.pi)
            end
        elseif x:GetDistance(q) > st.gap + 4 then
            U.toward(x, q:GetX(), q:GetY(), true, 3)
        end
    end, function(x)
        U.unmark(x, "mot_mk_pair")
        if x:GetTypeId() == 3 and not x:IsDead() then
            if x:GetMovementType() == C.FOLLOW_MOTION then
                x:MoveExpire(true)
            end
            local v = x:IsInCombat() and x:GetVictim()
            if v then
                x:MoveChase(v)
            end
        end
    end)
end)

-- C26 Bungee Tether -------------------------------------------------------------------------------

define("bungee_tether", function(u, s, amt, d, brew)
    local ms = span(d)
    if has_flag(key(u), "severed") then
        return
    end
    local st, kept = begin("bungee_tether", u, ms, { cd = 0 }, true)
    if kept then
        return
    end
    st.c = U.centre(u, brew)
    st.r = math.max(5, 14 - s)
    U.mark(u, "mot_mk_bungee", ms)
    U.run(u, "bungee_tether", st, 500, function(x)
        if has_flag(key(x), "severed") then
            return false
        end
        local dd = flat(x:GetX(), x:GetY(), st.c.x, st.c.y)
        if dd > st.r and now() >= st.cd and dd < st.r + 60 then
            st.cd = now() + 1000
            local tx = st.c.x + (x:GetX() - st.c.x) / dd * 2
            local ty = st.c.y + (x:GetY() - st.c.y) / dd * 2
            U.toward(x, tx, ty, true)
        end
    end, function(x)
        U.unmark(x, "mot_mk_bungee")
    end)
end, function(u, s, amt, d)
    -- Slingshot: /salute pulls the nearest friendly player (40 yd) to you.
    local ms = span(d)
    begin("slingshot", u, ms, { cd = 0 }, true)
    flag(u, "slingshot", ms)
    U.tell(u, "Salute (/salute) to pull your nearest ally to you.")
end)

on_emote(C.EMOTE.salute, function(p)
    local st = active("slingshot", key(p))
    if not st or now() < st.cd then
        return
    end
    st.cd = now() + 3000
    U.later(p, 1, function(x)
        local l = {}
        for _, f in ipairs(U.friends(x, 40)) do
            if f:GetTypeId() == 4 and not has_flag(key(f), "severed") then
                table.insert(l, f)
            end
        end
        local f = U.nearest(x, l)
        if f then
            U.toward(f, x:GetX(), x:GetY(), false)
        end
    end)
end)

-- C27 Leash of Justice ----------------------------------------------------------------------------
-- Bound to the area: each second outside sears it; three seconds outside detonate the collar (a
-- big hit, the leash ends). Striking the brewer sears it too.

define("leash_of_justice", function(u, s, amt, d, brew)
    local ms = span(d)
    if F.unbound(u) then
        return
    end
    local st, kept = begin("leash_of_justice", u, ms, { out = 0 }, true)
    if kept then
        return
    end
    st.c, st.r = U.centre(u, brew), math.min(30, 15 + s * 1.5)
    st.amt = amt
    st.by = brew and (brew.by or brew.brewer)
    st.named = st.by and tostring(st.by) or nil
    U.mark(u, "mot_mk_leash", ms)
    U.tell(u, "A collar of law closes around your neck: stay within reach.")
    U.run(u, "leash_of_justice", st, 1000, function(x)
        if F.unbound(x) then
            return false
        end
        if flat(x:GetX(), x:GetY(), st.c.x, st.c.y) <= st.r then
            st.out = 0
            return
        end
        st.out = st.out + 1
        if st.out >= 3 then
            U.nuke(x, "mot_nuke_fire", st.amt * 4)
            U.tell(x, "The collar detonates.")
            return false
        end
        U.nuke(x, "mot_nuke_fire", st.amt * 1.5)
    end, function(x)
        U.unmark(x, "mot_mk_leash")
    end)
end, function(u, s, amt, d)
    -- Unleashed: leashes, loops and zone-binds on you snap now and can't hold you while it lasts.
    local ms = span(d)
    local k = key(u)
    flag(u, "unbound", ms)
    for _, id in ipairs({ "leash_of_justice", "wraparound_border", "red_gate", "bamboo_loop", "leshys_path",
        "bungee_tether" }) do
        if S[id][k] then
            S[id][k].until_ = now() - 1
        end
    end
end)

-- From the damage dispatcher (attacker side).
function F.leash_strike(a, ak, vk)
    local st = active("leash_of_justice", ak)
    if not st or not st.named or st.named ~= vk or not F.every_pair(ak, vk, 1000) then
        return
    end
    local amount = st.amt
    U.later(a, 1, function(x)
        U.nuke(x, "mot_nuke_fire", amount)
    end)
end

-- C28 Speed Sink ----------------------------------------------------------------------------------
-- Every 2 s: the slowest unit within 10 yd (picked once, kept while it stays) gathers the speed the
-- others lose.

define("speed_sink", function(u, s, amt, d)
    local ms = span(d)
    local st, kept = begin("speed_sink", u, ms, nil, true)
    if kept then
        return
    end
    local drain = pct(s, 4, 40)
    U.mark(u, "mot_mk_sink", ms)
    U.run(u, "speed_sink", st, 2000, function(x)
        local all = U.near(x, 10)
        table.insert(all, x)
        local sink = st.sink and U.fetch(x, st.sink)
        if not sink or sink:IsDead() or x:GetDistance(sink) > 10 then
            sink = nil
            local low
            for _, v in ipairs(all) do
                local r = v:GetSpeedRate(1)
                if not low or r < low then
                    sink, low = v, r
                end
            end
            st.sink = sink and sink:GetGUID()
        end
        if not sink then
            return
        end
        local sk, n = key(sink), 0
        for _, v in ipairs(all) do
            if key(v) ~= sk and not U.is_boss(v) then
                U.slow(v, "mot_sink_slow", drain, 2500)
                n = n + 1
            end
        end
        if n > 0 then
            U.aura(sink, "mot_sink_speed", math.min(150, drain * n), 2500)
        end
    end, function(x)
        U.unmark(x, "mot_mk_sink")
    end)
end)

-- C29 Upward Fall ---------------------------------------------------------------------------------

define("upward_fall", function(u, s, amt, d)
    local key_ = key(u)
    local st = active("upward_fall", key_)
    if st then
        return -- still airborne from the last one (a smoke cloud's pulses)
    end
    st = begin("upward_fall", u, 6000)
    U.lift(u, math.min(25, 12 + s * 1.5), true)
    U.later(u, 500, function(x)
        if active("upward_fall", key(x)) == st then
            U.aura(x, "mot_feather", 0, 6000)
        end
    end)
end, function(u, s, amt, d)
    -- Featherfall Escape: launched up and forward, gliding down.
    U.lift(u, 15, false)
    U.aura(u, "mot_feather", 0, 8000)
    local x, y = u:GetX(), u:GetY()
    local o = u:GetO()
    U.push(u, x - math.cos(o), y - math.sin(o), 2, false)
end)

-- C30 Lift Column ---------------------------------------------------------------------------------
-- A 5 yd column at the landing point: every 2 s a unit inside is tossed up (random strength:
-- turbulence) and sometimes let drop without drifting.

define("lift_column", function(u, s, amt, d, brew)
    local ms = span(d)
    local st, kept = begin("lift_column", u, ms, nil, true)
    if kept then
        return
    end
    st.c = U.centre(u, brew)
    U.mark(u, "mot_mk_column", ms)
    U.run(u, "lift_column", st, 2000, function(x)
        if flat(x:GetX(), x:GetY(), st.c.x, st.c.y) > 5 then
            return
        end
        U.lift(x, 8 + math.random() * (6 + s), true)
        if math.random() < 0.7 then
            U.later(x, 400, function(y)
                if active("lift_column", key(y)) == st then
                    U.aura(y, "mot_feather", 0, 2500)
                end
            end)
        end
    end, function(x)
        U.unmark(x, "mot_mk_column")
    end)
end)

-- C31 Sky Tether (simplified) ---------------------------------------------------------------------

define("sky_tether", function(u, s, amt, d)
    local ms = span(d)
    local st, kept = begin("sky_tether", u, ms, nil, true)
    if kept then
        return
    end
    local vz = math.min(18, 8 + s)
    U.mark(u, "mot_mk_sky", ms)
    U.run(u, "sky_tether", st, 2000, function(x)
        if #U.friends(x, 3) > 0 then
            return
        end
        U.lift(x, vz, true)
        U.later(x, 300, function(y)
            if active("sky_tether", key(y)) == st then
                U.aura(y, "mot_feather", 0, 2500)
            end
        end)
    end, function(x)
        U.unmark(x, "mot_mk_sky")
    end)
end)

-- C32 Helpless Float (simplified) -----------------------------------------------------------------
-- HOVER and a small random drift every 3 s; melee between a floater and a grounded unit does
-- nothing (the damage dispatcher, with the swing marks). No loot ban.

function F.floating(k)
    local st = active("helpless_float", k)
    return st ~= nil and not st.grounded
end

define("helpless_float", function(u, s, amt, d)
    local ms = span(d)
    local st, kept = begin("helpless_float", u, ms, nil, true)
    if kept then
        U.aura(u, "mot_hover", 0, rem(st))
        return
    end
    U.aura(u, "mot_hover", 0, ms)
    U.run(u, "helpless_float", st, 3000, function(x)
        if U.can_pull(x) then
            E.cast(x, "mot_drift", 20)
        end
    end, function(x)
        U.unmark(x, "mot_hover")
    end)
end, function(u, s, amt, d)
    -- Gentle Float: hover out of combat only; combat sets you down softly.
    local ms = span(d)
    local st, kept = begin("helpless_float", u, ms, { gentle = true }, true)
    flag(u, "gentle_float", ms)
    if kept then
        return
    end
    U.run(u, "helpless_float", st, 1000, function(x)
        local fight = x:IsInCombat()
        if fight and not st.grounded then
            st.grounded = true
            U.unmark(x, "mot_hover")
            U.aura(x, "mot_feather", 0, 3000)
        elseif not fight and (st.grounded or not x:HasAura(E.SHAPE_ID.mot_hover)) then
            st.grounded = false
            U.aura(x, "mot_hover", 0, rem(st))
        end
    end, function(x)
        U.unmark(x, "mot_hover")
    end)
end)

-- C33 Featherbone (simplified) --------------------------------------------------------------------
-- Slow falls and no fall damage; when a player casts a knockback, featherbone units within 10 yd of
-- it are thrown again (a bonus knock away from the caster).

define("featherbone", function(u, s, amt, d)
    local ms = span(d)
    begin("featherbone", u, ms, nil, true)
    U.aura(u, "mot_feather", 0, ms)
    U.aura(u, "mot_safe_fall", 1000, ms)
    U.mark(u, "mot_mk_featherbone", ms)
end, function(u, s, amt, d)
    -- Anchored Feather: the same drift with no knockbacks at all.
    local ms = span(d)
    U.aura(u, "mot_feather", 0, ms)
    U.aura(u, "mot_safe_fall", 1000, ms)
    E.cast(u, "immune_knockback", 0, ms)
end)

on_cast(function(p, spell, id)
    if next(S.featherbone) == nil then
        return
    end
    local si = GetSpellInfo(id)
    if not si or not (si:HasEffect(98) or si:HasEffect(144)) then
        return
    end
    U.later(p, 300, function(x)
        for _, v in ipairs(U.near(x, 10)) do
            if active("featherbone", key(v)) then
                U.push(v, x:GetX(), x:GetY(), 2, false)
            end
        end
    end)
end)

-- Falls (players: Player:IsFalling) -----------------------------------------------------------------
-- fall(x, st, height) runs on landing; rise(x, st, standing) when a fall starts.

function F.falls(u, id, st, rise, land)
    st.top = nil
    U.run(u, id, st, 250, function(x)
        local z = x:GetZ()
        if x:IsFalling() then
            if not st.top then
                st.top = z
                local moved = U.step(x, st, 250)
                if rise then
                    rise(x, st, moved < 0.3)
                end
            else
                st.top = math.max(st.top, z)
            end
            st.lx, st.ly = x:GetX(), x:GetY()
        else
            U.step(x, st, 250)
            if st.top then
                local h = st.top - z
                st.top = nil
                land(x, st, h)
            end
        end
    end)
end

-- A ground slam around x: physical damage to foes within 5 yd.
function F.slam(x, amount)
    for _, v in ipairs(U.foes(x, 5)) do
        U.nuke(v, "mot_nuke_physical", amount)
    end
end

-- C34 Neutron Heft (simplified) -------------------------------------------------------------------

define("neutron_heft", function(u, s, amt, d)
    local ms = span(d)
    local st, kept = begin("neutron_heft", u, ms, nil, true)
    flag(u, "lodestone", ms)
    U.aura(u, "mot_unmovable", 0, ms)
    U.aura(u, "mot_unmovable_b", 0, ms)
    U.slow(u, "mot_heavy_slow", 30, ms)
    U.aura(u, "mot_heavy_power", pct(s, 3, 30), ms)
    if kept or u:GetTypeId() ~= 4 then
        return
    end
    F.falls(u, "neutron_heft", st, nil, function(x, _, h)
        if h >= 3 then
            F.slam(x, math.min(amt * 4, amt * 0.3 * h))
        end
    end)
end, function(u, s, amt, d)
    local ms = span(d)
    U.aura(u, "mot_feather", 0, ms)
    U.aura(u, "mot_safe_fall", 1000, ms)
end)

-- C35 Chosen Weight -------------------------------------------------------------------------------
-- A standing jump lands heavy (no knockback in the air, a slam on landing); a running jump floats.
-- A creature (no jumps to read) stays heavy.

define("chosen_weight", function(u, s, amt, d)
    local ms = span(d)
    local st, kept = begin("chosen_weight", u, ms, nil, true)
    if kept then
        return
    end
    if u:GetTypeId() ~= 4 then
        U.aura(u, "mot_unmovable", 0, ms)
        U.mark(u, "mot_mk_heavy", ms)
        return
    end
    U.tell(u, "Jump standing still to land heavy; jump running to float.")
    F.falls(u, "chosen_weight", st, function(x, _, standing)
        st.heavy = standing
        if standing then
            U.aura(x, "mot_unmovable", 0, 4000)
            U.mark(x, "mot_mk_heavy", 4000)
        else
            U.aura(x, "mot_feather", 0, 4000)
            U.mark(x, "mot_mk_light", 4000)
        end
    end, function(x, _, h)
        if st.heavy then
            U.unmark(x, "mot_unmovable")
            U.unmark(x, "mot_mk_heavy")
            F.slam(x, math.min(amt * 3, amt * (0.5 + 0.1 * math.max(0, h))))
        else
            U.unmark(x, "mot_feather")
            U.unmark(x, "mot_mk_light")
        end
    end)
end)

-- C36 Rubber Bones (simplified) -------------------------------------------------------------------
-- No fall damage; a player landing from 3 yd or more bounces back up half the height. Creatures
-- get the soft landing only (no fall to read).

define("rubber_bones", function(u, s, amt, d)
    local ms = span(d)
    local st, kept = begin("rubber_bones", u, ms, nil, true)
    U.aura(u, "mot_safe_fall", 1000, ms)
    U.mark(u, "mot_mk_rubber", ms)
    if kept or u:GetTypeId() ~= 4 then
        return
    end
    F.falls(u, "rubber_bones", st, nil, function(x, _, h)
        if h >= 3 then
            U.lift(x, math.min(30, math.sqrt(C.GRAVITY * h)), false)
        end
    end)
end)

-- C37 Gravity Turned Out --------------------------------------------------------------------------

define("gravity_turned_out", function(u, s, amt, d)
    local ms = span(d)
    local st, kept = begin("gravity_turned_out", u, ms, nil, true)
    st.bleed = amt * 0.4
    if kept then
        return
    end
    U.mark(u, "mot_mk_gravity", ms)
    U.run(u, "gravity_turned_out", st, 2000, function(x)
        for _, v in ipairs(U.foes(x, 8)) do
            U.push(v, x:GetX(), x:GetY(), 1, true)
        end
    end, function(x)
        U.unmark(x, "mot_mk_gravity")
    end)
end)

-- From the damage dispatcher (attacker side): its hits bleed (at most every 3 s per target).
function F.inside_out(a, v, ak, vk)
    local st = active("gravity_turned_out", ak)
    if not st or ak == vk or not F.every_pair(ak, vk, 3000) then
        return
    end
    local amount = st.bleed
    U.later(v, 1, function(x)
        U.aura(x, "mot_inside_out", amount, 9000)
    end)
end

-- C38 Rain Stair (simplified) ---------------------------------------------------------------------
-- While its zone's weather is rain (known from weather changes seen since load), a player can fly
-- (SPELL_AURA_FLY), and cutting drops around any bearer hurt foes within 5 yd every 3 s. When the
-- rain stops or the effect ends mid-air, a slow fall sets it down.
-- A stair, not open flight: the climb stops 35 yd above the terrain (or above where it began, where
-- there is no terrain) and 150 yd from where it began, so it can't carry a player over zone walls
-- or out of the world. Every exit sets it down slowly: rain stops, the effect ends, death, logout
-- (the hook below), login with the aura restored from the DB, and a Lua reload (the load sweep: a
-- fly aura with no running stair is traded for a slow fall).

function F.land_softly(x)
    U.unmark(x, "mot_fly")
    U.aura(x, "mot_feather", 0, 10000)
    U.aura(x, "mot_safe_fall", 1000, 10000)
end

function F.stair_ok(x, st)
    if flat(x:GetX(), x:GetY(), st.o.x, st.o.y) > 150 then
        return false
    end
    local h = U.terrain(x, x:GetX(), x:GetY()) or st.o.z
    return x:GetZ() - h <= 35
end

define("rain_stair", function(u, s, amt, d)
    local ms = span(d)
    local st, kept = begin("rain_stair", u, ms, { n = 0 }, true)
    if kept then
        return
    end
    st.o = U.pos(u)
    U.mark(u, "mot_mk_rain", ms)
    U.tell(u, "When it rains, you can climb the falling drops.")
    U.run(u, "rain_stair", st, 1000, function(x)
        local wet = C.RAIN[L.rain[x:GetZoneId()] or 0] == true
        if wet then
            if x:GetTypeId() == 4 then
                local ok = F.stair_ok(x, st)
                if ok and not st.flying then
                    st.flying = U.aura(x, "mot_fly", 0, rem(st))
                elseif not ok and st.flying then
                    st.flying = false
                    F.land_softly(x)
                    U.tell(x, "The drops thin out this high up.")
                end
            end
            st.n = st.n + 1
            if st.n % 3 == 0 then
                for _, v in ipairs(U.foes(x, 5)) do
                    U.nuke(v, "mot_nuke_frost", amt * 0.4)
                end
            end
        elseif st.flying then
            st.flying = false
            F.land_softly(x)
        end
    end, function(x)
        U.unmark(x, "mot_mk_rain")
        if st.flying then
            st.flying = false
            F.land_softly(x)
        end
    end)
end)

-- C39 Earth Swim (simplified) ---------------------------------------------------------------------
-- A dirt-mound form (TRANSFORM to creature 15712) that can't be attacked (MOD_UNATTACKABLE); each
-- second it stands still it suffocates. Drinking it again (not an area pulse) after 5 s surfaces it
-- early with a knock-up around it.

function F.surface(x, st, burst)
    U.unmark(x, "mot_burrow_form")
    U.unmark(x, "mot_burrow_hide")
    if burst then
        for _, v in ipairs(U.foes(x, 5)) do
            U.lift(v, 12, true)
            U.nuke(v, "mot_nuke_physical", st.amt)
        end
        U.tell(x, "You burst out of the ground.")
    end
end

define("earth_swim", function(u, s, amt, d, brew)
    local ms = span(d, 120000)
    local k = key(u)
    local old = active("earth_swim", k)
    if old then
        if not (brew and brew.source) and now() - old.from >= 5000 then
            finish("earth_swim", k, old)
            F.surface(u, old, true)
        else
            old.until_ = math.max(old.until_, now() + ms)
        end
        return
    end
    local st = begin("earth_swim", u, ms, { amt = amt, from = now() })
    U.aura(u, "mot_burrow_form", 0, ms)
    U.aura(u, "mot_burrow_hide", 0, ms)
    U.tell(u, "You sink into the soil. Keep moving, or suffocate; drink again to surface.")
    U.run(u, "earth_swim", st, 1000, function(x)
        local moved = U.step(x, st, 1000)
        if moved < 0.5 then
            U.nuke(x, "mot_nuke_physical", amt * 0.5)
        end
    end, function(x)
        if st.closed then
            F.surface(x, st, false)
        end
    end)
end)

-- C40 Sinking -------------------------------------------------------------------------------------
-- Down to the terrain under it when that is at least 3 yd below (a bridge, an upper floor, a ledge
-- over open ground). ALE's Map:GetHeight sees only terrain, so a floor inside a building or a cave
-- level below is not found: there it fizzles.

define("sinking", function(u, s, amt, d)
    local k = key(u)
    if active("sinking", k) then
        return
    end
    begin("sinking", u, 10000)
    local map = u:GetMap()
    local h = map and map:GetHeight(u:GetX(), u:GetY(), u:GetPhaseMask())
    if h and h < u:GetZ() - 3 and not u:IsInWater() then
        U.blink(u, u:GetX(), u:GetY(), h + 0.3, u:GetO(), false)
        U.tell(u, "You sink through the floor.")
    else
        U.tell(u, "The floor beneath you holds.")
    end
end)

-- C42 Frame Rule ----------------------------------------------------------------------------------
-- Frames tick every 1.5-3 s; turning more than 20 degrees within a frame freezes it for a second.

local function angle_diff(a, b)
    local dd = math.abs(a - b) % (2 * math.pi)
    return math.min(dd, 2 * math.pi - dd)
end

define("frame_rule", function(u, s, amt, d)
    local ms = span(d)
    local st, kept = begin("frame_rule", u, ms, nil, true)
    if kept then
        return
    end
    local frame = math.max(1500, 3000 - s * 150)
    st.o, st.next = u:GetO(), now() + frame
    U.mark(u, "mot_mk_frame", ms)
    U.run(u, "frame_rule", st, 250, function(x)
        local t = now()
        if t >= st.next then
            st.next, st.o, st.hit = t + frame, x:GetO(), false
            return
        end
        if not st.hit and angle_diff(x:GetO(), st.o) > 0.35 then
            st.hit = true
            U.aura(x, "mot_frame_stun", 0, 1000)
        end
    end, function(x)
        U.unmark(x, "mot_mk_frame")
    end)
end, function(u, s, amt, d)
    -- Animator: a short dash at every frame tick.
    local ms = span(d)
    local st, kept = begin("animator", u, ms, nil, true)
    flag(u, "animator", ms)
    if kept then
        return
    end
    local dash = pct(s, 8, 70)
    U.run(u, "animator", st, 2000, function(x)
        U.aura(x, "mot_frame_dash", dash, 800)
    end)
end)

-- C43 Gale Push (simplified) ----------------------------------------------------------------------
-- Every second a light knockback (about 3.5 yd) downwind: away from the brew's source, else a
-- random wind.

define("gale_push", function(u, s, amt, d, brew)
    local ms = span(d)
    local st, kept = begin("gale_push", u, ms, nil, true)
    if kept then
        return
    end
    local c = brew and brew.source
    local wx, wy
    if c and c.x and flat(c.x, c.y, u:GetX(), u:GetY()) > 0.5 then
        local l = flat(c.x, c.y, u:GetX(), u:GetY())
        wx, wy = (u:GetX() - c.x) / l, (u:GetY() - c.y) / l
    else
        local a = math.random() * 2 * math.pi
        wx, wy = math.cos(a), math.sin(a)
    end
    st.w = { wx, wy }
    U.mark(u, "mot_mk_gale", ms)
    U.run(u, "gale_push", st, 1000, function(x)
        U.push(x, x:GetX() - st.w[1] * 2, x:GetY() - st.w[2] * 2, 1, true)
    end, function(x)
        U.unmark(x, "mot_mk_gale")
    end)
end, function(u, s, amt, d)
    E.cast(u, "immune_knockback", 0, span(d))
end)

-- C44 Attraction ----------------------------------------------------------------------------------

define("attraction", function(u, s, amt, d)
    local ms = span(d)
    local st, kept = begin("attraction", u, ms, nil, true)
    if kept then
        return
    end
    local r = math.min(20, 10 + s)
    U.mark(u, "mot_mk_attract", ms)
    U.run(u, "attraction", st, 3000, function(x)
        for _, v in ipairs(U.foes(x, r)) do
            if v:GetDistance(x) > 3 then
                U.toward(v, x:GetX(), x:GetY(), true, 1)
            end
        end
    end, function(x)
        U.unmark(x, "mot_mk_attract")
    end)
end, function(u, s, amt, d)
    -- Lodestone: you can't be pulled.
    local ms = span(d)
    flag(u, "lodestone", ms)
    U.aura(u, "mot_unmovable", 0, ms)
    U.aura(u, "mot_unmovable_b", 0, ms)
end)

-- C45 Creeping Magnetism --------------------------------------------------------------------------
-- Every 2 s the magnet puts ADD_CASTER_HIT_TRIGGER on its allies within 8 yd (their incoming melee
-- and ranged hits go to the magnet), its stack grows, and its plate-wearing foes within 15 yd are
-- dragged toward it, harder with the stacks.

function F.plated(v)
    if v:GetTypeId() == 4 then
        local item = v:GetEquippedItemBySlot(C.CHEST_SLOT)
        return item ~= nil and item:GetClass() == 4 and item:GetSubClass() == C.PLATE
    end
    local c = v:GetClass()
    return c == 1 or c == 2
end

define("creeping_magnetism", function(u, s, amt, d)
    local ms = span(d)
    local st, kept = begin("creeping_magnetism", u, ms, { n = 0 }, true)
    if kept then
        return
    end
    local id = E.SHAPE_ID.mot_magnet
    U.mark(u, "mot_mk_magnet", ms)
    U.run(u, "creeping_magnetism", st, 2000, function(x)
        st.n = math.min(10, st.n + 1)
        U.stack(x, "mot_mk_magnet", st.n)
        if id and GetSpellInfo(id) then
            for _, f in ipairs(U.friends(x, 8)) do
                local a = x:AddAura(id, f)
                if a then
                    a:SetMaxDuration(2500)
                    a:SetDuration(2500)
                end
            end
        end
        local tier = math.min(3, 1 + math.floor(st.n / 4))
        for _, v in ipairs(U.foes(x, 15)) do
            if v:GetDistance(x) > 3 and F.plated(v) then
                U.toward(v, x:GetX(), x:GetY(), true, tier)
            end
        end
    end, function(x)
        U.unmark(x, "mot_mk_magnet")
    end)
end, function(u, s, amt, d)
    -- Repulsion: hits from attackers more than 8 yd away are bent aside (less damage).
    local ms = span(d)
    local st = begin("repulsion", u, ms, nil, true)
    st.cut = pct(s, 4, 40)
    flag(u, "repulsion", ms)
end)

-- C46 Reality Spike -------------------------------------------------------------------------------

define("reality_spike", function(u, s, amt, d)
    local ms = math.min(span(d), 6000 + s * 1000)
    flag(u, "pinned", ms)
    flag(u, "lodestone", ms)
    U.aura(u, "mot_spike_root", 0, ms)
    U.aura(u, "mot_unmovable", 0, ms)
    U.aura(u, "mot_unmovable_b", 0, ms)
end, function(u, s, amt, d)
    -- Slow Anchor: unmovable and unpullable, but walking at -70%.
    local ms = span(d)
    flag(u, "pinned", ms)
    flag(u, "lodestone", ms)
    U.slow(u, "mot_spike_slow", 70, ms)
    U.aura(u, "mot_unmovable", 0, ms)
    U.aura(u, "mot_unmovable_b", 0, ms)
end)

-- C49 Momentum Bank -------------------------------------------------------------------------------
-- A charge per second of running (up to 10 + strength); stopping releases it as a speed burst and
-- a harder next hit within 5 s.

define("momentum_bank", function(u, s, amt, d)
    local ms = span(d)
    local st, kept = begin("momentum_bank", u, ms, { charge = 0, still = 0 }, true)
    if kept then
        return
    end
    local cap = math.floor(10 + s)
    U.mark(u, "mot_mk_momentum", ms)
    U.run(u, "momentum_bank", st, 500, function(x, _, n)
        local moved = U.step(x, st)
        if moved > 0.6 then
            st.still = 0
            if n % 2 == 0 and st.charge < cap then
                st.charge = st.charge + 1
                U.stack(x, "mot_mk_momentum", st.charge)
            end
        else
            st.still = st.still + 1
            if st.still == 2 and st.charge >= 2 then
                U.aura(x, "mot_momentum_speed", math.min(100, st.charge * 6), 3000)
                st.bonus = st.charge * pct(s, 1.5, 15) / 100
                st.bonus_until = now() + 5000
                st.charge = 0
                U.stack(x, "mot_mk_momentum", 1)
            end
        end
    end, function(x)
        U.unmark(x, "mot_mk_momentum")
        U.unmark(x, "mot_momentum_speed")
    end)
end)

-- From the damage dispatcher (attacker side): the released charge adds to the next hit.
function F.momentum_hit(ak, out)
    local st = active("momentum_bank", ak)
    if st and st.bonus and now() <= (st.bonus_until or 0) then
        local b = st.bonus
        st.bonus = nil
        return out * (1 + b)
    end
end

-- C50 Restless Blaze ------------------------------------------------------------------------------

define("restless_blaze", function(u, s, amt, d)
    local ms = span(d)
    local st, kept = begin("restless_blaze", u, ms, { stacks = 0, still = 0 }, true)
    if kept then
        return
    end
    local fire, resist = pct(s, 1, 8), math.floor(s * 3)
    U.run(u, "restless_blaze", st, 1000, function(x)
        local moved = U.step(x, st, 1000)
        local was = st.stacks
        if moved > 1 then
            st.still = 0
            st.stacks = math.min(10, st.stacks + 1)
        else
            st.still = st.still + 1
            if st.still >= 2 then
                st.stacks = 0
            end
        end
        if st.stacks ~= was then
            if st.stacks == 0 then
                U.unmark(x, "mot_blaze_fire")
                U.unmark(x, "mot_blaze_resist")
            else
                U.aura(x, "mot_blaze_fire", fire * st.stacks, rem(st))
                U.aura(x, "mot_blaze_resist", resist * st.stacks, rem(st))
            end
        end
    end, function(x)
        U.unmark(x, "mot_blaze_fire")
        U.unmark(x, "mot_blaze_resist")
    end)
end)

-- C51 Far Hand (simplified) -----------------------------------------------------------------------
-- On each /point: the nearest door or button (type 0/1) within 40 yd in front of the player, in
-- sight, is used (GameObject:UseDoorOrButton), or else the nearest herb or ore node (type 3) is
-- harvested at range: its loot template is rolled in Lua (no references, no quest items), the
-- items go to the bags and the node despawns until its respawn.
-- Limits: doors and buttons only when unlocked (lockId 0), unscripted (no ScriptName/AIName: boss
-- doors, event levers) and outside dungeons, raids and battlegrounds; nodes only when their lock is
-- a plain Herbalism or Mining lock (the table below, from the 3.3.5a Lock.dbc) and the player's
-- skill meets it, and only while ready and unclaimed. Chests (keys, lockpicking, boss and group
-- loot, quest chests) are never opened.

-- Lock.dbc rows whose only requirement is Herbalism (2) or Mining (3): lock id -> { skill index,
-- required skill value }. Locks that also take a key or another lock type are left out.
local GATHER_LOCK = {}
do
    local herb = { 8, 25, 9, 50, 10, 75, 11, 100, 26, 125, 27, 150, 29, 0, 30, 15, 31, 70, 32, 115, 33, 120,
        34, 130, 35, 140, 45, 125, 47, 160, 48, 215, 49, 185, 50, 205, 51, 195, 439, 210, 440, 220, 441, 230,
        442, 235, 443, 245, 444, 250, 519, 85, 521, 170, 1119, 260, 1120, 270, 1121, 280, 1122, 285, 1123, 290,
        1124, 300, 1639, 315, 1641, 325, 1642, 335, 1643, 340, 1644, 350, 1645, 365, 1646, 375, 1786, 360,
        1787, 385, 1788, 400, 1789, 425, 1790, 435, 1791, 430, 1792, 450, 1793, 415 }
    local ore = { 18, 25, 19, 50, 20, 75, 21, 100, 22, 125, 25, 150, 38, 0, 39, 65, 40, 75, 41, 125, 42, 155,
        379, 175, 380, 205, 399, 310, 400, 230, 719, 230, 939, 255, 1632, 305, 1649, 275, 1650, 325, 1651, 375,
        1652, 350, 1782, 375, 1783, 400, 1784, 425, 1785, 450, 1800, 350, 1860, 25 }
    for i = 1, #herb, 2 do
        GATHER_LOCK[herb[i]] = { C.HERBALISM, herb[i + 1] }
    end
    for i = 1, #ore, 2 do
        GATHER_LOCK[ore[i]] = { C.MINING, ore[i + 1] }
    end
end

-- The node's skill need met by `p`, or false.
function F.gatherable(p, info)
    local need = GATHER_LOCK[info.lock or 0]
    return need ~= nil and p:HasSkill(need[1]) and p:GetSkillValue(need[1]) >= need[2]
end

-- Doors and buttons the far hand may work: unlocked, unscripted, in the open world.
function F.door_ok(p, info)
    if info.lock ~= 0 or info.scripted then
        return false
    end
    local map = p:GetMap()
    return map ~= nil and not map:IsDungeon() and not map:IsRaid() and not map:IsBattleground()
        and not map:IsArena()
end

function F.roll_loot(loot_id)
    local got = {}
    local q = WorldDBQuery("SELECT Item, Chance, GroupId, MinCount, MaxCount FROM gameobject_loot_template WHERE Entry = "
        .. tonumber(loot_id) .. " AND Reference = 0 AND QuestRequired = 0")
    if not q then
        return got
    end
    local groups = {}
    repeat
        local row = { item = q:GetUInt32(0), chance = q:GetFloat(1), group = q:GetUInt32(2),
            min = q:GetUInt32(3), max = q:GetUInt32(4) }
        if row.group == 0 then
            if math.random() * 100 < row.chance then
                table.insert(got, row)
            end
        else
            groups[row.group] = groups[row.group] or {}
            table.insert(groups[row.group], row)
        end
    until not q:NextRow()
    for _, list in pairs(groups) do
        local roll, acc = math.random() * 100, 0
        for _, row in ipairs(list) do
            acc = acc + (row.chance > 0 and row.chance or 100 / #list)
            if roll < acc then
                table.insert(got, row)
                break
            end
        end
    end
    return got
end

function F.far_hand(x)
    local best, bd, kind
    for _, go in ipairs(x:GetGameObjectsInRange(40) or {}) do
        local info = F.go_info(go:GetEntry())
        local usable = info and ((info.type == 3 and GATHER_LOCK[info.lock] ~= nil and info.loot > 0)
            or ((info.type == 0 or info.type == 1) and F.door_ok(x, info)))
        if usable and go:IsSpawned() and x:IsInFront(go, math.pi * 0.6) and x:IsWithinLoS(go) then
            local dd = x:GetDistance(go)
            -- Doors and buttons win over nodes at any distance.
            local rank = (info.type == 3 and 100 or 0) + dd
            if not bd or rank < bd then
                best, bd, kind = go, rank, info
            end
        end
    end
    if not best then
        U.tell(x, "Your far hand finds nothing to reach for.")
        return
    end
    if kind.type ~= 3 then
        best:UseDoorOrButton(30)
        U.tell(x, "Your far hand works " .. best:GetName() .. ".")
        return
    end
    -- Ready (GO_READY) and nobody's: a node someone has opened or claimed is theirs.
    local owner = best:GetLootRecipient()
    if best:GetLootState() ~= 1 or kind.loot <= 0 or (owner and key(owner) ~= key(x)) then
        return
    end
    if not F.gatherable(x, kind) then
        U.tell(x, "You lack the skill to gather " .. best:GetName() .. ".")
        return
    end
    local items = F.roll_loot(kind.loot)
    for _, row in ipairs(items) do
        x:AddItem(row.item, math.random(math.max(1, row.min), math.max(1, row.max, row.min)))
    end
    best:SetLootState(3) -- GO_JUST_DEACTIVATED: gone until its respawn
    U.tell(x, "Your far hand gathers " .. best:GetName() .. ".")
end

define("far_hand", function(u, s, amt, d)
    local ms = span(d)
    begin("far_hand", u, ms, { cd = 0 }, true)
    U.mark(u, "mot_mk_farhand", ms)
    if u:GetTypeId() == 4 then
        U.tell(u, "Point (/point) at a door, lever or node up to 40 yards away.")
    end
end)

on_emote(C.EMOTE.point, function(p)
    local st = active("far_hand", key(p))
    if not st or now() < st.cd then
        return
    end
    st.cd = now() + 3000
    U.later(p, 1, F.far_hand)
end)

-- C52 Nurikabe (simplified) -----------------------------------------------------------------------
-- Starting to run after standing still slams it into an unseen wall: rooted 1 s and knocked back
-- (at most every 4 s). A ground-targeted spell landing within 3 yd of it breaks the wall.

define("nurikabe", function(u, s, amt, d)
    local ms = span(d)
    local st, kept = begin("nurikabe", u, ms, { still = 0, cd = 0 }, true)
    if kept then
        return
    end
    U.mark(u, "mot_mk_nurikabe", ms)
    U.run(u, "nurikabe", st, 500, function(x)
        local moved, dx, dy = U.step(x, st)
        if moved < 0.4 then
            st.still = st.still + 1
            return
        end
        local start = st.still >= 2
        st.still = 0
        if not start or now() < st.cd or has_flag(key(x), "wallwalker") then
            return
        end
        st.cd = now() + 4000
        U.aura(x, "mot_wall_root", 0, 1000)
        U.push(x, x:GetX() + dx / moved, x:GetY() + dy / moved, 1, true)
        U.tell(x, "You slam into a wall that isn't there.")
    end, function(x)
        U.unmark(x, "mot_mk_nurikabe")
    end)
end, function(u, s, amt, d)
    flag(u, "wallwalker", span(d))
end)

on_cast(function(p, spell)
    if next(S.nurikabe) == nil then
        return
    end
    local tx, ty = F.dest(spell)
    if not tx then
        return
    end
    U.later(p, 1, function(x)
        for _, v in ipairs(U.near(x, 45)) do
            local k = key(v)
            local st = active("nurikabe", k)
            if st and flat(v:GetX(), v:GetY(), tx, ty) <= 3 then
                st.until_ = now() - 1
                U.unmark(v, "mot_mk_nurikabe")
                U.tell(v, "The strike at your feet breaks the unseen wall.")
                U.tell(x, "You break the wall around " .. v:GetName() .. ".")
            end
        end
    end)
end)

-- C53 Slowtime Shell ------------------------------------------------------------------------------

define("slowtime_shell", function(u, s, amt, d)
    local ms = span(d)
    local st, kept = begin("slowtime_shell", u, ms, nil, true)
    if kept then
        return
    end
    local most = pct(s, 8, 70)
    U.mark(u, "mot_mk_shell", ms)
    U.run(u, "slowtime_shell", st, 1000, function(x)
        for _, v in ipairs(U.foes(x, 15)) do
            if not has_flag(key(v), "unhurried") then
                local f = 1 - x:GetDistance(v) / 15
                if f > 0.05 then
                    U.slow(v, "mot_shell_slow", math.max(1, math.floor(most * f)), 1500)
                end
            end
        end
    end, function(x)
        U.unmark(x, "mot_mk_shell")
    end)
end, function(u, s, amt, d)
    local ms = span(d)
    flag(u, "unhurried", ms)
    U.unmark(u, "mot_shell_slow")
end)

-- C54 Tempo Rush ----------------------------------------------------------------------------------
-- Waves every 4 s: everything within 10 yd, the bearer included, gets faster run, attack and cast
-- speed, more with each wave (5 waves at most). Drowsy Tempo is the slowing version.

function F.tempo(u, s, d, drowsy)
    local ms = span(d)
    local id = drowsy and "drowsy_tempo" or "tempo_rush"
    local st, kept = begin(id, u, ms, { wave = 0 }, true)
    if kept then
        return
    end
    local per = pct(s, 2, 12)
    U.mark(u, "mot_mk_tempo", ms)
    U.run(u, id, st, 4000, function(x)
        st.wave = math.min(5, st.wave + 1)
        local v = math.min(50, per * st.wave)
        local all = U.near(x, 10)
        table.insert(all, x)
        for _, t in ipairs(all) do
            if drowsy then
                U.slow(t, "mot_drowsy_slow", v, 4500)
                U.aura(t, "mot_drowsy_haste", -v, 4500)
                U.aura(t, "mot_drowsy_cast", -v, 4500)
            else
                U.aura(t, "mot_tempo_speed", v, 4500)
                U.aura(t, "mot_tempo_haste", v, 4500)
                U.aura(t, "mot_tempo_cast", v, 4500)
            end
        end
    end, function(x)
        U.unmark(x, "mot_mk_tempo")
    end)
end

define("tempo_rush", function(u, s, amt, d)
    F.tempo(u, s, d, false)
end, function(u, s, amt, d)
    F.tempo(u, s, d, true)
end)

-- Dispatchers -------------------------------------------------------------------------------------
-- Damage: (attacker, victim, amount) -> new amount or nil. Multipliers first, then the melee float
-- rule, then lethal savers (they return 0 for the killing blow), then observers.

local DAMAGE_IDS = { "skipping_space", "rescue_swap", "rewind_tincture", "six_second_snapback", "snap_hunters",
    "leash_of_justice", "helpless_float", "gravity_turned_out", "momentum_bank", "repulsion" }

local function any(ids)
    for i = 1, #ids do
        if next(S[ids[i]]) ~= nil then
            return true
        end
    end
    return false
end

E.on_damage(function(a, v, amount)
    if EMIT > 0 or not a or not v or not amount or amount <= 0 or not any(DAMAGE_IDS) then
        return
    end
    local ak, vk = key(a), key(v)
    local out = amount
    if ak ~= vk then
        out = F.momentum_hit(ak, out) or out
        local rep = active("repulsion", vk)
        if rep and a:GetDistance(v) > 8 then
            out = out * (1 - rep.cut / 100)
        end
        -- Helpless Float: melee between a floater and a grounded unit lands on nothing.
        local sw = L.swing[ak]
        if sw and sw.v == vk and now() - sw.t < 1500 and F.floating(ak) ~= F.floating(vk) then
            L.swing[ak] = nil
            out = 0
        end
    end
    out = math.max(0, math.floor(out + 0.5))
    if out > 0 and out >= v:GetHealth() and not v:IsDead() then
        if F.rewind_lethal(v, vk) or F.snap_self(v, vk) then
            out = 0
        end
    end
    if out > 0 and ak ~= vk then
        F.skip(a, v, ak, vk)
        F.rescue(v, vk, out)
        F.leash_strike(a, ak, vk)
        F.inside_out(a, v, ak, vk)
        if active("snap_hunters", vk) and (v:GetHealth() - out) < v:GetMaxHealth() * 0.35 then
            F.snap_hunter(v, vk)
        end
    end
    if out ~= amount then
        return out
    end
end)

-- Heals: Lovers' Cord mirrors heals (observe only; the hub moves nothing when we return nil).
E.on_heal(function(h, r, gain)
    if EMIT > 0 or not r or not gain or gain <= 0 or next(CORD) == nil then
        return
    end
    F.cord_heal(r, key(r), gain)
end)

-- Hooks (registered once) -------------------------------------------------------------------------

local function safe(tag, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        log(tag .. ": " .. tostring(err))
    end
end

-- PLAYER_EVENT_ON_SPELL_CAST: Pulse Markers, Featherbone, Nurikabe. Our shapes and auto shots are
-- not casts that matter.
RegisterPlayerEvent(5, function(_, player, spell)
    if not player or not spell or #H.cast == 0 then
        return
    end
    local id = spell:GetEntry()
    if (id >= 858000 and id <= 859999) or id == 75 or id == 5019 or id == 3018 then
        return
    end
    for _, fn in ipairs(H.cast) do
        safe("cast", fn, player, spell, id)
    end
end)

-- PLAYER_EVENT_ON_TEXT_EMOTE: (player, textEmote, emoteNum, target guid).
RegisterPlayerEvent(24, function(_, player, text_emote, _, guid)
    local list = player and H.emote[text_emote]
    if not list then
        return
    end
    local target = guid
    if target and tostring(target) == key(player) then
        target = nil
    end
    for _, fn in ipairs(list) do
        safe("emote", fn, player, target)
    end
end)

-- A player whose state may have lost its poll (login, Lua reload): back to the normal phase, and a
-- Rain Stair fly aura with no running stair becomes a slow fall.
function F.recover(p)
    F.ball_rescue(p)
    local fly = E.SHAPE_ID.mot_fly
    if fly and p:HasAura(fly) and not active("rain_stair", key(p)) then
        F.land_softly(p)
    end
end

-- PLAYER_EVENT_ON_LOGIN.
RegisterPlayerEvent(3, function(_, player)
    if player then
        safe("login", F.recover, player)
    end
end)

-- PLAYER_EVENT_ON_LOGOUT: every state of the player ends now, with the undo steps its timers would
-- have run (they die with the session): the ball's phase, Leshy's Path's drunk value, Rain Stair's
-- flight (a slow fall is saved instead, so a mid-air logout does not log back in to a plunge).
function F.logout(p)
    local k = key(p)
    local ball = S.lost_hope_ball[k]
    if ball and ball.gone then
        F.ball_return(p, ball, true)
    end
    F.ball_rescue(p)
    local leshy = S.leshys_path[k]
    if leshy and leshy.drunk and not leshy.closed then
        p:SetDrunkValue(leshy.drunk_was or 0)
    end
    local rain = S.rain_stair[k]
    if (rain and rain.flying) or (E.SHAPE_ID.mot_fly and p:HasAura(E.SHAPE_ID.mot_fly)) then
        F.land_softly(p)
    end
    for _, tbl in pairs(S) do
        local st = tbl[k]
        if st then
            st.closed = true
            tbl[k] = nil
        end
    end
    L.claps[k], CORD[k] = nil, nil
end

RegisterPlayerEvent(4, function(_, player)
    if player then
        safe("logout", F.logout, player)
    end
end)

-- Load (a Lua reload drops every poll and timer): recover the players online now.
do
    local ok, err = pcall(function()
        for _, p in ipairs(GetPlayersInWorld() or {}) do
            F.recover(p)
        end
    end)
    if not ok then
        log("recovery at load failed: " .. tostring(err))
    end
end

-- Melee swing marks (before the hit roll; observe only, returns nothing): Helpless Float.
local function on_swing(_, attacker, target)
    if attacker and target and next(S.helpless_float) ~= nil then
        L.swing[key(attacker)] = { v = key(target), t = now() }
    end
end
RegisterPlayerEvent(69, on_swing) -- PLAYER_EVENT_ON_MODIFY_MELEE_DAMAGE
RegisterAllCreatureEvent(10, on_swing) -- ALL_CREATURE_EVENT_ON_MODIFY_MELEE_DAMAGE

-- TRIGGER_EVENT_ON_TRIGGER (server 24): boolean hook, default false = the stock trigger runs.
-- Always an explicit boolean; any error lets the trigger run.
RegisterServerEvent(24, function(_, player, trigger)
    if not player or not trigger or next(S.any_door) == nil then
        return false
    end
    local ok, taken = pcall(F.portal, player, trigger)
    if not ok then
        log("area trigger: " .. tostring(taken))
        return false
    end
    return taken == true
end)

-- WEATHER_EVENT_ON_CHANGE (server 25): rain per zone for Rain Stair.
RegisterServerEvent(25, function(_, zone, state)
    if zone then
        L.rain[zone] = state
    end
end)

-- Janitor: drop expired state and old ledger entries every minute (Lua tables only, no objects).
CreateLuaEvent(function()
    local t = now()
    local old = t - 60000
    for _, tbl in pairs(S) do
        for k, st in pairs(tbl) do
            if st.closed or st.until_ < old then
                tbl[k] = nil
            end
        end
    end
    for k, g in pairs(GEN) do
        if g.until_ < t then
            GEN[k] = nil
        end
    end
    for k, sw in pairs(L.swing) do
        if t - sw.t > 5000 then
            L.swing[k] = nil
        end
    end
    for k, g in pairs(L.gates) do
        if g.until_ < old then
            L.gates[k] = nil
        end
    end
    for _, ledger in ipairs({ L.claps, CORD }) do
        for k, links in pairs(ledger) do
            for b, l in pairs(links) do
                if l.until_ < t then
                    links[b] = nil
                end
            end
            if next(links) == nil then
                ledger[k] = nil
            end
        end
    end
    for k, at in pairs(L.hits) do
        if t - at > 10000 then
            L.hits[k] = nil
        end
    end
end, 60000, 0)

-- For other wave files: our ward and movement flags ("pinned", "lodestone", "unbound", "severed",
-- "unrewindable", ...) and whether a unit may be moved by a harmful effect.
E.w3a = {
    has_flag = function(unit, name)
        return unit ~= nil and has_flag(key(unit), name)
    end,
    can_move = function(unit)
        return U.can_move(unit, true)
    end,
}

do
    local n = 0
    for _, r in ipairs(ROWS) do
        if not SKIP[r.id] then
            n = n + 1
        end
    end
    log(string.format("loaded: %d effects of catalog section C, shapes %d-%d", n, C.BASE, C.BASE + 85))
end
