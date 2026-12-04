-- Mock harness for rustwrath_alchemy_w2_wounds.lua (Lua 5.3 runner): stubs ALE, runs every effect,
-- then targeted checks. Stricter stubs (from test_w2_life.lua): wrong-class methods are absent,
-- methods on removed objects throw, aura shapes need a duration, RegisterEvent needs integer
-- delays, GetCreaturesByAreaId is keyed by spawn id, range searches honour ALE's hostile flag.
bit32 = { band = function(a, b) return math.floor(a) & math.floor(b) end }
local T = 100000
function GetCurrTime() return T end
local LOG = {}
function PrintInfo(s) print("INFO " .. s) end
function WorldDBQuery(sql)
    if sql:find("creature_template") then
        return { GetUInt32 = function(_, i) return 4075 end }
    end
    return nil
end
local PEV, CEV, LEV = {}, {}, {}
function RegisterPlayerEvent(id, fn) PEV[id] = PEV[id] or {}; table.insert(PEV[id], fn) end
function RegisterAllCreatureEvent(id, fn) CEV[id] = CEV[id] or {}; table.insert(CEV[id], fn) end
function CreateLuaEvent(fn, d, r) table.insert(LEV, fn) end

-- SpellInfo: 777 poison DoT (bleed mechanic, physical), 888 a heal-over-time (aura 8).
local SIM = {}
SIM.__index = function(_, k) local f = SIM[k]; if not f then error("missing SpellInfo method " .. k, 2) end return f end
function SIM.GetDispelMask(s) return s.d.dispel or 0 end
function SIM.GetName(s) return s.d.name or ("Spell" .. s.id) end
function SIM.HasAura(s, a) return (s.d.aura or {})[a] == true end
function SIM.HasEffect(s, e) return (s.d.effect or {})[e] == true end
function SIM.GetAllEffectsMechanicMask(s) return s.d.mech or 0 end
function SIM.GetSchoolMask(s) return s.d.school or 1 end
local SPELLS = {
    [777] = { dispel = 16, name = "Deadly Poison", aura = { [3] = true, [26] = true }, effect = { [98] = true }, mech = 32768, school = 1 },
    [888] = { name = "Rejuvenation", aura = { [8] = true }, school = 8 },
    [12294] = { name = "Mortal Strike", effect = { [98] = true } },
}
function GetSpellInfo(id) return setmetatable({ id = id, d = SPELLS[id] or {} }, SIM) end
local SI = GetSpellInfo(777)
local SI_HOT = GetSpellInfo(888)

-- Engine stub
local Q, SHAPE_ID, DMG, HEAL, CASTS = {}, { stun = 1, root = 2, heal = 3, dot_fire = 4, dot_nature = 5 }, {}, {}, {}
RUSTWRATH_ALCHEMY_EFFECTS = {
    define = function(id, apply, ward) Q[id] = { apply = apply, ward = ward } end,
    shape = function(s) assert(s.id >= 858200 and s.id <= 858299, "id " .. s.id); assert(not SHAPE_ID[s.key], "dup " .. s.key); SHAPE_ID[s.key] = s.id end,
    on_damage = function(fn) table.insert(DMG, fn) end,
    on_heal = function(fn) table.insert(HEAL, fn) end,
    pct = function(s, per, cap) return math.min(cap or 80, s * per) end,
    SHAPE_ID = SHAPE_ID,
    CLONE = { self_aura = 851500, dot = 854500, hot = 856000, nuke = 856500, heal = 857000 },
}
local E = RUSTWRATH_ALCHEMY_EFFECTS
RUSTWRATH_ALCHEMY_DATA = { effects = { { id = "warmth" } } }

-- Factions: 1 players' side, 2 monsters (hostile to 1 and 4), 3 neutral, 4 the other side.
local HOSTILE = { ["1:2"] = true, ["2:1"] = true, ["1:4"] = true, ["4:1"] = true, ["2:4"] = true, ["4:2"] = true }
local function hostile(a, b) return HOSTILE[a.faction .. ":" .. b.faction] == true end
local function friendly(a, b) return a.faction == b.faction end

-- Units
local UNITS, EVENTS, NEXT_EV = {}, {}, 1
local PENDING_GONE = {}
local NEXT_G, NEXT_SPAWN = 0, 0
local MAP = {}
MAP.GetWorldObject = function(_, g) return UNITS[tonumber(g)] end
MAP.GetCreaturesByAreaId = function(_, area)
    local o = {}
    for _, u in pairs(UNITS) do if u.t == 3 and u.spawn then o[u.spawn] = u end end -- keyed by spawn id
    return o
end
local M = {}
local PLAYER_ONLY = { IsAlliance = 1, GetEquippedItemBySlot = 1, SendBroadcastMessage = 1 }
local CREATURE_ONLY = { IsWorldBoss = 1, IsDungeonBoss = 1, IsTrigger = 1, GetCreatureFamily = 1,
    SetReactState = 1, DespawnOrUnsummon = 1 }
local UM = {
    __index = function(self, k)
        if type(k) ~= "string" or not k:match("^%u") then return nil end
        local f = M[k]
        if not f then error("missing method " .. k, 2) end
        if PLAYER_ONLY[k] and self.t ~= 4 then return nil end
        if CREATURE_ONLY[k] and self.t ~= 3 then return nil end
        if rawget(self, "gone") then error("method " .. k .. " on a removed object", 2) end
        return f
    end,
}
local function new_unit(t, x, y, faction)
    NEXT_G = NEXT_G + 1
    local u = setmetatable({ t = t, g = NEXT_G, hp = 1000, max = 1000, x = x or 0, y = y or 0, z = 0, o = 0,
        auras = {}, mana = 500, entry = 100, dead = false, faction = faction or 1, fam = 1, ctype = 6 }, UM)
    if t == 3 then NEXT_SPAWN = NEXT_SPAWN + 7; u.spawn = NEXT_SPAWN end
    UNITS[u.g] = u
    return u
end

local AURA = {}
AURA.__index = function(_, k) local f = AURA[k]; if not f then error("missing Aura method " .. k, 2) end return f end
function AURA.GetAuraId(a) return a.id end
function AURA.GetDuration(a) return a.dur end
function AURA.SetStackAmount(a, n) assert(n >= 0 and n <= 255 and math.floor(n) == n, "stacks " .. tostring(n)); a.stacks = n end

local function fire(list, ...)
    local r
    for _, fn in ipairs(list or {}) do local x = fn(...); if x ~= nil then r = x end end
    return r
end
local function hookset(u, pid, cid) return u.t == 4 and PEV[pid] or CEV[cid] end

local function remove_aura(u, id, mode)
    local a = u.auras[id]
    if a then u.auras[id] = nil; fire(hookset(u, 67, 8), 67, u, a, mode or 1) end
end
local function add_aura(u, id, ms)
    remove_aura(u, id, 1)
    local a = setmetatable({ id = id, dur = ms or -1, stacks = 1, u = u }, AURA)
    u.auras[id] = a
    fire(hookset(u, 64, 5), 64, u, a)
    return a
end

local function damage(a, v, n)
    if v.dead then return 0 end
    local out = n
    for _, fn in ipairs(DMG) do
        local ok, r = pcall(fn, a, v, out)
        if not ok then error("damage hub: " .. tostring(r)) end
        if type(r) == "number" then out = math.max(0, math.floor(r + 0.5)) end
    end
    v.hp = math.max(0, v.hp - out)
    if v.hp <= 0 and not v.dead then
        v.dead = true
        v.killer = a
        for id in pairs(v.auras) do remove_aura(v, id, 6) end
    end
    return out
end
local HEALREW = 0
local function healf(h, r, n)
    if r.dead then return end
    local before = r.hp
    r.hp = math.min(r.max, r.hp + n)
    local g = r.hp - before
    if g <= 0 then return end
    local v = g
    for _, fn in ipairs(HEAL) do
        local ok, x = pcall(fn, h, r, v)
        if not ok then error("heal hub: " .. tostring(x)) end
        if type(x) == "number" then v = math.max(0, math.floor(x + 0.5)) end
    end
    if v ~= g then r.hp = math.floor(math.max(1, math.min(r.max, r.hp - g + v))); HEALREW = HEALREW + 1 end
end

local CRIT = 1 -- multiplier on our nukes, to model crits and damage-taken auras
E.cast = function(u, key, amount, ms)
    assert(SHAPE_ID[key], "unknown shape " .. tostring(key))
    assert(type(amount) == "number", "cast amount for " .. key)
    table.insert(CASTS, key .. "=" .. tostring(amount))
    if rawget(u, "gone") then error("cast on a removed object", 2) end
    if u.dead then return false end
    local id = SHAPE_ID[key]
    if key:find("nuke") then
        damage(u, u, math.floor(amount * CRIT + 0.5))
    elseif key == "heal" then
        healf(u, u, math.floor(amount + 0.5))
    else
        assert(ms and ms > 0, "aura shape " .. key .. " cast with no duration (permanent)")
        add_aura(u, id, ms)
    end
    return true
end

function M.GetGUID(u) return u.g end
function M.GetTypeId(u) return u.t end
function M.GetX(u) return u.x end
function M.GetY(u) return u.y end
function M.GetZ(u) return u.z end
function M.GetO(u) return u.o end
function M.GetMapId(u) return 0 end
function M.GetMap(u) return MAP end
function M.GetAreaId(u) return 12 end
function M.RegisterEvent(u, fn, d, r)
    assert(type(d) == "number" and d >= 1 and math.floor(d) == d, "bad delay " .. tostring(d))
    assert(type(r) == "number" and r >= 0 and math.floor(r) == r, "bad repeats " .. tostring(r))
    local id = NEXT_EV; NEXT_EV = NEXT_EV + 1
    EVENTS[id] = { u = u, fn = fn, reps = r == 0 and math.huge or r, due = T + d, d = d }
    return id
end
function M.RemoveEventById(u, id) EVENTS[id] = nil end
function M.GetHealth(u) return u.hp end
function M.GetMaxHealth(u) return u.max end
function M.SetHealth(u, h) assert(math.floor(h) == h and h >= 0, "SetHealth " .. tostring(h)); u.hp = math.min(u.max, h) end
function M.IsDead(u) return u.dead end
function M.GetAura(u, id) return u.auras[id] end
function M.HasAura(u, id) return u.auras[id] ~= nil end
function M.RemoveAura(u, id) assert(type(id) == "number", "RemoveAura id"); remove_aura(u, id, 1) end
local function inrange(u, r, pred)
    local o = {}
    for _, x in pairs(UNITS) do
        if x ~= u and not rawget(x, "gone") and not x.dead and pred(x) and math.sqrt((u.x - x.x) ^ 2 + (u.y - x.y) ^ 2) <= r then
            table.insert(o, x)
        end
    end
    return o
end
local function hflag(u, x, h) return h == nil or h == 0 or (h == 1) == hostile(u, x) end
function M.GetPlayersInRange(u, r, h) return inrange(u, r, function(x) return x.t == 4 and hflag(u, x, h) end) end
function M.GetCreaturesInRange(u, r, e, h) return inrange(u, r, function(x) return x.t == 3 and hflag(u, x, h) and (not e or e == 0 or x.entry == e) end) end
function M.GetFriendlyUnitsInRange(u, r) return inrange(u, r, function(x) return friendly(u, x) end) end
function M.GetUnfriendlyUnitsInRange(u, r) return inrange(u, r, function(x) return not friendly(u, x) end) end
function M.GetEntry(u) return u.entry end
function M.IsTrigger(u) return u.entry == 12999 end
function M.SendUnitEmote(u, s) table.insert(LOG, "EMOTE " .. s) end
function M.SendBroadcastMessage(u, s) table.insert(LOG, "MSG " .. s) end
function M.GetName(u) return "Unit" .. u.g end
function M.IsWorldBoss() return false end
function M.IsDungeonBoss() return false end
function M.GetDistance(u, o) return math.sqrt((u.x - o.x) ^ 2 + (u.y - o.y) ^ 2) end
function M.DealDamage(u, t, n, durability) assert(math.floor(n) == n and n >= 0, "DealDamage amount " .. tostring(n)); damage(u, t, n) end
function M.SpawnCreature(u, e, x, y, z, o, ty, ms)
    assert(ty == 3 and type(ms) == "number" and ms > 0, "spawn without a timed despawn")
    local c = new_unit(3, x, y); c.entry = e; c.spawn = nil; c.ctype = 10
    M.RegisterEvent(c, function() PENDING_GONE[#PENDING_GONE + 1] = c end, ms, 1)
    return c
end
function M.SetFaction(u, f) u.faction = f end
function M.GetFaction(u) return u.faction end
function M.DespawnOrUnsummon(u) PENDING_GONE[#PENDING_GONE + 1] = u end
function M.IsCasting(u) return u.casting or false end
function M.GetCurrentSpell(u) return { GetCastTime = function() return 2500 end } end
function M.InterruptSpell(u) u.casting = false end
function M.IsInWater(u) return false end
function M.GetStandState(u) return 1 end
function M.GetVictim(u) return nil end
function M.GetCreatureType(u) return u.ctype end
function M.GetClass(u) return 1 end
function M.GetEquippedItemBySlot(u, s) return { GetClass = function() return 4 end, GetSubClass = function() return 4 end } end
function M.GetLevel(u) return 20 end
function M.GetStat(u, i) return 50 + i end
function M.GetMaxPower(u) return 500 end
function M.GetPower(u) return u.mana end
function M.SetPower(u, n, ty) assert(ty == 0 and n >= 0, "SetPower(amount, type)"); u.mana = n end
function M.ModifyPower(u, n, ty) assert(ty == 0); u.mana = u.mana + n end
function M.EmoteState(u, s) u.emote = s end
function M.IsInFront() return true end
function M.IsInBack() return true end
function M.IsWithinLoS() return true end
function M.GetAngle() return math.pi end
function M.GetCreatureFamily(u) return u.fam end
function M.MoveChase() end
function M.MoveFollow() end
function M.SetReactState() end
function M.IsAlliance(u) return u.faction == 1 end
function M.GetOwnerGUID(u) return u.owner and u.owner.g or 0 end
function M.GetOwner(u) return u.owner end

-- Catch undefined globals from here on.
setmetatable(_G, { __index = function(_, k) error("undefined global " .. tostring(k), 2) end,
    __newindex = function(t, k, v) error("new global " .. tostring(k), 2) end })

local path = "D:/Projects/wow/worktrees/h01-finish/integrations/ale/rustwrath_alchemy_w2_wounds.lua"
local chunk = assert(loadfile(path))
chunk()

local function tick(n)
    for _ = 1, n or 1 do
        T = T + 1000
        for _, g in ipairs(PENDING_GONE) do g.gone = true; UNITS[g.g] = nil end
        PENDING_GONE = {}
        local ids = {}
        for id in pairs(EVENTS) do table.insert(ids, id) end
        table.sort(ids)
        for _, id in ipairs(ids) do
            local ev = EVENTS[id]
            while ev and ev.due <= T and EVENTS[id] do
                if rawget(ev.u, "gone") then EVENTS[id] = nil break end
                ev.fn(id, ev.d, ev.reps, ev.u)
                if EVENTS[id] then
                    ev.reps = ev.reps - 1
                    ev.due = ev.due + ev.d
                    if ev.reps <= 0 then EVENTS[id] = nil end
                end
            end
        end
    end
end
local function no_ret(r, what) if r ~= nil then error(what .. " hook returned " .. tostring(r)) end end

local player = new_unit(4, 0, 0, 1)
local mob = new_unit(3, 3, 0, 2)
local mob2 = new_unit(3, 5, 0, 2)
local ids = {}
for id in pairs(Q) do table.insert(ids, id) end
table.sort(ids)
print("effects defined: " .. #ids)
local fails, runs = 0, 0
for _, id in ipairs(ids) do
    for _, mode in ipairs({ "apply", "ward" }) do
        local fn = Q[id][mode]
        if fn then
            for _, target in ipairs({ mob, player }) do
                target.dead, target.hp, target.casting = false, 1000, false
                mob2.dead, mob2.hp = false, 1000
                runs = runs + 1
                local ok, err = pcall(function()
                    fn(target, 5, 50, 30000, { source = { x = 1, y = 1, z = 0 } })
                    target.x, target.z = target.x + 5, target.z - 2
                    target.casting = true
                    no_ret(fire(PEV[5], 5, player, { GetEntry = function() return 12294 end, GetTargetDest = function() return 1, 1, 0 end }), "spell cast")
                    tick(1)
                    damage(player, target, 100)
                    damage(target, mob2, 100)
                    healf(player, target, 300)
                    no_ret(fire(PEV[68], 68, player, target, 30, SI), "periodic tick")
                    no_ret(fire(PEV[68], 68, player, target, 30, SI_HOT), "periodic heal tick")
                    add_aura(target, 777, 6000)
                    remove_aura(target, 777, 3)
                    no_ret(fire(hookset(mob, 69, 10), 69, mob, target, 50), "melee")
                    no_ret(fire(PEV[18], 18, target.t == 4 and target or player, "ember hush still douse quench ashen tallow wick", 1, 0), "chat")
                    tick(3)
                    damage(player, target, 2000)
                    tick(40)
                    for _, f in ipairs(LEV) do f() end
                end)
                if not ok then
                    fails = fails + 1
                    print("FAIL " .. id .. " " .. mode .. " on " .. (target.t == 4 and "player" or "creature") .. ": " .. tostring(err))
                end
                target.x, target.z = target.t == 4 and 0 or 3, 0
                for aid in pairs(target.auras) do target.auras[aid] = nil end
            end
        end
    end
end
print(string.format("runs: %d, failures: %d, heal rewrites: %d, casts: %d, log lines: %d", runs, fails, HEALREW, #CASTS, #LOG))

-- Targeted checks --------------------------------------------------------------------------------
local function check(cond, what)
    if cond then print("ok   " .. what) else fails = fails + 1; print("FAIL " .. what) end
end
local function reset() tick(700); for _, f in ipairs(LEV) do f() end; T = T + 200000; for _, f in ipairs(LEV) do f() end end
local function fresh(u, x, y) u.dead, u.hp, u.x, u.y, u.auras = false, 1000, x, y, {} end
reset()
for _, u in pairs(UNITS) do if u ~= player and u ~= mob and u ~= mob2 then u.gone = true; UNITS[u.g] = nil end end

-- Whole Family: same-faction kin hit; a friendly-faction beast of the family is not.
fresh(mob, 3, 0); fresh(mob2, 5, 0)
local tame = new_unit(3, 6, 0, 1)
Q.whole_family.apply(mob, 5, 50, 30000, {})
damage(player, mob, 5000)
tick(2)
check(mob2.hp < 1000, "whole family: kin of the same faction wounded (spawn-id keyed table walked)")
check(tame.hp == 1000, "whole family: friendly beast of the same family untouched")
tame.gone = true; UNITS[tame.g] = nil
reset()

-- Plague Carrier: never picks a friendly town NPC; does not sicken the town or the players.
fresh(mob, 3, 0); fresh(mob2, 5, 0); fresh(player, 0, 0)
local vendor = new_unit(3, 4, 0, 1)
local neutral = new_unit(3, 2, 0, 3)
math.randomseed(7)
for _ = 1, 10 do
    Q.plague_carrier.apply(mob, 5, 50, 30000, {})
    tick(9)
    check(vendor.hp == 1000 and neutral.hp == 1000 and player.hp == 1000, "plague: town NPC, neutral and player not sickened ("
        .. vendor.hp .. "/" .. neutral.hp .. "/" .. player.hp .. ")")
    check((mob.hp < 1000) ~= (mob2.hp < 1000), "plague: exactly one of the two monsters sickens (the other carries)")
    reset()
    fresh(mob, 3, 0); fresh(mob2, 5, 0)
    vendor.hp, neutral.hp, player.hp = 1000, 1000, 1000
end
vendor.gone, neutral.gone = true, true; UNITS[vendor.g], UNITS[neutral.g] = nil, nil

-- Volatile Sweat: a mine fires on hostiles, not on neutral town folk.
fresh(player, 0, 0); fresh(mob, 300, 300)
local neutral2 = new_unit(3, 10, 0, 3)
Q.volatile_sweat.apply(player, 5, 50, 30000, {})
player.x = 10 -- runs 10 yd: drops a mine at 10,0, under the neutral
tick(6)
check(neutral2.hp == 1000, "sweat: neutral NPC on the mine left alone")
mob.x, mob.y = 10, 1
tick(2)
check(mob.hp < 1000, "sweat: hostile on the mine blown up")
neutral2.gone = true; UNITS[neutral2.g] = nil
reset()

-- Corpse Bloom: a player's pet with the bloom killed by a monster does not burst on the player.
fresh(player, 0, 0); fresh(mob, 3, 0)
local pet = new_unit(3, 1, 0, 1); pet.owner = player
Q.corpse_bloom.apply(pet, 5, 50, 30000, {})
damage(mob, pet, 5000)
tick(2)
check(player.hp == 1000, "corpse bloom: pet killed by a monster does not hurt its owner")
-- ...and a hostile creature with the bloom killed by the player bursts on its allies.
fresh(mob, 3, 0); fresh(mob2, 5, 0)
Q.corpse_bloom.apply(mob, 5, 50, 30000, {})
damage(player, mob, 5000)
tick(2)
check(mob2.hp < 1000 and player.hp == 1000, "corpse bloom: monster killed by a player bursts on its allies")
pet.gone = true; UNITS[pet.g] = nil
reset()

-- Halving Torment: never lethal, even when the nuke crits.
fresh(player, 0, 0)
CRIT = 3
Q.halving_torment.apply(player, 10, 500, 30000, {})
CRIT = 1
check(not player.dead and player.hp >= 1, "halving torment: a crit does not kill")
reset()

-- Banked duel damage: a same-side player's bank does not come back as a raw kill.
fresh(player, 0, 0)
local friend = new_unit(4, 2, 0, 1)
Q.jaghut_ice.apply(player, 5, 50, 30000, {})
damage(friend, player, 3000)
tick(15)
check(not player.dead and player.hp == 1, "pay: duel bank from a same-side player stops at 1 health")
-- ...while an enemy player's bank does kill.
fresh(player, 0, 0)
local enemy = new_unit(4, 2, 0, 4)
Q.jaghut_ice.apply(player, 5, 50, 30000, {})
damage(enemy, player, 3000)
tick(15)
check(player.dead and player.killer == enemy, "pay: enemy bank lands as the enemy's kill")
friend.gone, enemy.gone = true, true; UNITS[friend.g], UNITS[enemy.g] = nil, nil
reset()

-- Pinned Butterflies: a HoT on an ally is not counted; a DoT on a foe is.
fresh(player, 0, 0); fresh(mob, 3, 0)
local ally = new_unit(4, 1, 0, 1)
Q.pinned_butterfly.apply(player, 5, 50, 30000, {})
tick(1)
fire(PEV[68], 68, player, ally, 30, SI_HOT)
tick(2)
check(player.auras[858218] == nil, "butterflies: a HoT tick adds no butterfly")
fire(PEV[68], 68, player, mob, 30, SI)
tick(2)
check(player.auras[858218] ~= nil, "butterflies: a DoT tick on a foe adds one")
ally.gone = true; UNITS[ally.g] = nil
reset()

-- Nothing left running after the sweep: no event outlives its effect by minutes.
local left = 0
for _ in pairs(EVENTS) do left = left + 1 end
check(left == 0, "no events left after every effect ended (" .. left .. ")")

print("total failures: " .. fails)
local seen = {}
for _, c in ipairs(CASTS) do local k = c:match("^[^=]+"); seen[k] = (seen[k] or 0) + 1 end
local ks = {}
for k, n in pairs(seen) do table.insert(ks, k .. ":" .. n) end
table.sort(ks)
print(table.concat(ks, " "))
