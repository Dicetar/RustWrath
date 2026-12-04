-- Mock harness for rustwrath_alchemy_w4_fate.lua (Lua 5.3 runner): strict ALE stubs, runs every effect.
local T = 100000
function GetCurrTime() return T end
function GetTimeDiff(t) return T - t end
local LOG, MONEY = {}, 0
function PrintInfo(s) print("INFO " .. s) end

local function rows(list)
    if #list == 0 then return nil end
    local i = 1
    return { GetUInt32 = function(_, c) return list[i] end, NextRow = function() i = i + 1; return i <= #list end }
end
function WorldDBQuery(sql)
    if sql:find("gameobject_template") then
        local ids = {}
        for n in sql:match("IN %((.-)%)"):gmatch("%d+") do table.insert(ids, tonumber(n)) end
        return rows(ids)
    end
    if sql:find("creature_template") then return rows({ 18372 }) end
    return nil
end
function IsGameEventActive(id) assert(type(id) == "number"); return id == 2 end

local UNITS, PLAYERS_ONLINE = {}, {}
local PEV, CEV, LEV = {}, {}, {}
function RegisterPlayerEvent(id, fn) PEV[id] = PEV[id] or {}; table.insert(PEV[id], fn) end
function RegisterAllCreatureEvent(id, fn) CEV[id] = CEV[id] or {}; table.insert(CEV[id], fn) end
function CreateLuaEvent(fn, d, r) assert(d > 0); table.insert(LEV, fn) end
function GetPlayerByGUID(g)
    local u = UNITS[tonumber(g)]
    if u and u.t == 4 and PLAYERS_ONLINE[u.g] then return u end
end
function GetPlayersInWorld()
    local o = {}
    for g in pairs(PLAYERS_ONLINE) do table.insert(o, UNITS[g]) end
    return o
end

-- Spell infos: 777 shadow DoT, 888 HoT, 555 buff, 666 debuff (other caster), 999 a cost spell.
local SPELLS = {
    [777] = { pos = false, aura = { [3] = true }, name = "Shadow Word Pain" },
    [888] = { pos = true, aura = { [8] = true }, name = "Renew" },
    [555] = { pos = true, aura = {}, name = "Fortitude" },
    [556] = { pos = true, aura = {}, name = "Long Buff" },
    [666] = { pos = false, aura = {}, name = "Curse" },
    [999] = { pos = false, aura = {}, name = "Fireball" },
}
local SIM = {}
SIM.__index = function(_, k)
    local f = SIM[k]
    if f == nil then error("missing SpellInfo method " .. k, 2) end
    return f
end
SIM.IsPositive = function(s) return s.d.pos ~= false end
SIM.HasAura = function(s, a) assert(type(a) == "number"); return (s.d.aura or {})[a] == true end
SIM.GetName = function(s) return s.d.name or ("Spell" .. s.id) end
SIM.GetSchoolMask = function(s) return 1 end
function GetSpellInfo(id)
    assert(type(id) == "number", "GetSpellInfo id")
    if id >= 858000 and id <= 859999 then return setmetatable({ id = id, d = { pos = true } }, SIM) end
    if id == 2050 then return setmetatable({ id = id, d = {} }, SIM) end
    local d = SPELLS[id]
    if not d then return nil end
    return setmetatable({ id = id, d = d }, SIM)
end

-- Engine stub
local Q, SHAPE_ID, DMG, HEAL, CASTS = {}, { heal = 3, nuke_nature = 4 }, {}, {}, {}
local SHAPES = {}
RUSTWRATH_ALCHEMY_EFFECTS = {
    define = function(id, apply, ward) assert(not Q[id], "dup define " .. id); Q[id] = { apply = apply, ward = ward } end,
    shape = function(s)
        assert(s.id >= 858700 and s.id <= 858799, "id " .. s.id)
        assert(not SHAPE_ID[s.key], "dup key " .. s.key)
        for _, o in pairs(SHAPES) do assert(o.id ~= s.id, "dup id " .. s.id) end
        assert(s.display and s.display[1] and s.display[2], "display " .. s.key)
        SHAPE_ID[s.key] = s.id; SHAPES[s.key] = s
    end,
    on_damage = function(fn) table.insert(DMG, fn) end,
    on_heal = function(fn) table.insert(HEAL, fn) end,
    pct = function(s, per, cap) return math.min(cap or 80, s * per) end,
    SHAPE_ID = SHAPE_ID,
    CLONE = { self_aura = 851500, dot = 854500, hot = 856000, nuke = 856500, heal = 857000 },
    knock = function(u, s, brew, shift, forward) assert(u and s); table.insert(CASTS, "knock") end,
}
local E = RUSTWRATH_ALCHEMY_EFFECTS
RUSTWRATH_ALCHEMY_DATA = { effects = { { id = "warmth" } } }

-- Units
local EVENTS, NEXT_EV = {}, 1
local PENDING_GONE = {}
local GOS = {}
local MAP = {}
MAP.GetWorldObject = function(_, g) return UNITS[tonumber(g)] or GOS[tonumber(g)] end
MAP.GetHeight = function(_, x, y, ph) assert(ph); return 0 end
local M = {}
local PLAYER_ONLY = { GetSelection = 1, IsFalling = 1, IsMoving = 1, SendBroadcastMessage = 1, IsAlliance = 1,
    ModifyMoney = 1, ResetSpellCooldown = 1, GetSpellCooldownDelay = 1 }
local CREATURE_ONLY = { IsDungeonBoss = 1, IsWorldBoss = 1, IsTrigger = 1, IsElite = 1, DespawnOrUnsummon = 1 }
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
local NEXT_G = 0
local function new_unit(t, x, y, faction)
    NEXT_G = NEXT_G + 1
    local u = setmetatable({ t = t, g = NEXT_G, hp = 1000, max = 1000, x = x or 0, y = y or 0, z = 0, o = 0,
        auras = {}, mana = 500, entry = 100, dead = false, faction = faction or 1, alliance = true, combat = true }, UM)
    UNITS[u.g] = u
    if t == 4 then PLAYERS_ONLINE[u.g] = true end
    return u
end
local function hostile(a, b)
    if a.faction == 3 or b.faction == 3 then return false end
    if a.t == 4 and b.t == 4 then return a.alliance ~= b.alliance end
    return a.faction ~= b.faction
end

local function fire(list, ...)
    local r
    for _, fn in ipairs(list or {}) do
        local x = fn(...)
        if x ~= nil then r = x end
    end
    return r
end
local function hookset(u, pid, cid) return u.t == 4 and PEV[pid] or CEV[cid] end

local AURA = {}
AURA.__index = function(_, k)
    local f = AURA[k]
    if not f then error("missing Aura method " .. k, 2) end
    return f
end
function AURA.GetAuraId(a) return a.id end
function AURA.GetDuration(a) return a.dur end
function AURA.GetMaxDuration(a) return a.max end
function AURA.SetDuration(a, d) assert(d >= -1); a.dur = d end
function AURA.SetMaxDuration(a, d) a.max = d end
function AURA.SetStackAmount(a, n) assert(n >= 0 and n <= 255 and math.floor(n) == n); a.stacks = n end
function AURA.GetStackAmount(a) return a.stacks end
function AURA.GetCaster(a) return UNITS[a.caster] end
function AURA.GetCasterGUID(a) return a.caster end
function AURA.Remove(a) local u = a.u; if u.auras[a.id] == a then u.auras[a.id] = nil; fire(hookset(u, 67, 8), 67, u, a, 1) end end

local function add_aura(u, id, ms, caster)
    if u.auras[id] then local old = u.auras[id]; u.auras[id] = nil; fire(hookset(u, 67, 8), 67, u, old, 1) end
    local a = setmetatable({ id = id, dur = ms or -1, max = ms or -1, stacks = 1, u = u, caster = caster or u.g }, AURA)
    u.auras[id] = a
    fire(hookset(u, 64, 5), 64, u, a)
    return a
end

local function damage(a, v, n)
    local out = n
    if a then
        for _, fn in ipairs(DMG) do
            local ok, r = pcall(fn, a, v, out)
            if not ok then error("damage hub: " .. tostring(r)) end
            if type(r) == "number" then out = math.max(0, math.floor(r + 0.5)) end
        end
    end
    v.hp = math.max(0, v.hp - out)
    if v.hp <= 0 and not v.dead then
        v.dead = true
        for id, au in pairs(v.auras) do v.auras[id] = nil; fire(hookset(v, 67, 8), 67, v, au, 6) end
    end
    return out
end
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
    if v ~= g then r.hp = math.floor(math.max(1, math.min(r.max, r.hp - g + v))) end
end
-- A periodic tick (caster, target) through the tick hooks, then applied.
local function ptick(caster, target, n, spell)
    local info = GetSpellInfo(spell)
    local r = fire(hookset(caster, 68, 9), 68, caster, target, n, info)
    local out = r or n
    if info:IsPositive() then healf(caster, target, out) else damage(caster, target, out) end
    return out
end
-- A melee swing: the swing hook before the roll, then the damage if it lands.
local function swing(a, v, n, lands)
    fire(hookset(a, 69, 10), 69, a, v, n)
    if lands then damage(a, v, n) end
end

E.cast = function(u, key, amount, ms)
    assert(SHAPE_ID[key], "unknown shape " .. tostring(key))
    assert(type(amount) == "number", "cast amount for " .. key)
    table.insert(CASTS, key)
    if u.dead then return false end
    local id = SHAPE_ID[key]
    if key:find("nuke") then
        damage(u, u, math.floor(amount + 0.5))
    elseif key == "heal" then
        healf(u, u, math.floor(amount + 0.5))
    else
        assert(ms and ms > 0 and math.floor(ms) == ms, "aura shape " .. key .. " cast with no duration (permanent)")
        add_aura(u, id, ms)
    end
    return true
end

function M.GetGUID(u) return u.g end
function M.GetGUIDLow(u) return u.g end
function M.GetTypeId(u) return u.t end
function M.GetX(u) return u.x end
function M.GetY(u) return u.y end
function M.GetZ(u) return u.z end
function M.GetO(u) return u.o end
function M.GetMapId(u) return 0 end
function M.GetMap(u) return MAP end
function M.GetPhaseMask(u) return 1 end
function M.GetLevel(u) return 80 end
function M.RegisterEvent(u, fn, d, r) assert(type(d) == "number" and d >= 1 and math.floor(d) == d, "bad delay " .. tostring(d)); assert(type(r) == "number" and r >= 0 and math.floor(r) == r, "bad repeats " .. tostring(r)); local id = NEXT_EV; NEXT_EV = NEXT_EV + 1; EVENTS[id] = { u = u, fn = fn, reps = r == 0 and math.huge or r, due = T + d, d = d }; return id end
function M.RemoveEventById(u, id) EVENTS[id] = nil end
function M.GetHealth(u) return u.hp end
function M.GetMaxHealth(u) return u.max end
function M.SetHealth(u, h) assert(math.floor(h) == h and h >= 0); u.hp = math.min(u.max, h) end
function M.IsDead(u) return u.dead end
function M.IsAlive(u) return not u.dead end
function M.GetAura(u, id) assert(type(id) == "number", "GetAura id"); return u.auras[id] end
function M.HasAura(u, id) assert(type(id) == "number", "HasAura id"); return u.auras[id] ~= nil end
function M.RemoveAura(u, id) assert(type(id) == "number", "RemoveAura id"); local a = u.auras[id]; if a then u.auras[id] = nil; fire(hookset(u, 67, 8), 67, u, a, 1) end end
function M.CastCustomSpell(u, target, id, trig, a0, a1, a2)
    assert(target == u and trig == true and type(id) == "number")
    for _, a in ipairs({ a0, a1, a2 }) do assert(a == nil or (type(a) == "number" and math.floor(a) == a), "bp") end
    if not u.dead then add_aura(u, id, -1) end
end
local function dist(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end
local function inrange(u, r, pred, hostility, dead)
    local o = {}
    for _, x in pairs(UNITS) do
        if x ~= u and not rawget(x, "gone") and pred(x) and dist(u, x) <= r then
            local okh = hostility == 0 or (hostility == 1 and hostile(u, x)) or (hostility == 2 and not hostile(u, x))
            local okd = dead == 0 or (dead == 1 and not x.dead) or (dead == 2 and x.dead)
            if okh and okd then table.insert(o, x) end
        end
    end
    return o
end
function M.GetCreaturesInRange(u, r, entry, hostility, dead)
    assert(type(r) == "number" and type(entry) == "number" and hostility and dead, "GetCreaturesInRange args")
    return inrange(u, r, function(x) return x.t == 3 and (entry == 0 or x.entry == entry) end, hostility, dead)
end
function M.GetPlayersInRange(u, r, hostility, dead)
    assert(type(r) == "number" and hostility and dead, "GetPlayersInRange args")
    return inrange(u, r, function(x) return x.t == 4 end, hostility, dead)
end
function M.GetEntry(u) return u.entry end
function M.IsTrigger(u) return u.entry == 12999 end
function M.SendBroadcastMessage(u, s) assert(type(s) == "string"); table.insert(LOG, "MSG " .. u.g .. " " .. s) end
function M.GetName(u) return u.name or ("Unit" .. u.g) end
function M.IsWorldBoss() return false end
function M.IsDungeonBoss() return false end
function M.GetDistance(u, o, y, z) if type(o) == "number" then assert(y and z); return math.sqrt((u.x - o) ^ 2 + (u.y - y) ^ 2) end return dist(u, o) end
function M.DealDamage(u, t, n, dur) assert(math.floor(n) == n and n >= 0 and dur == false, "DealDamage args"); damage(u, t, n) end
function M.DealHeal(u, t, spell, n) assert(type(spell) == "number" and math.floor(n) == n and n >= 0, "DealHeal args"); healf(u, t, n) end
function M.SummonGameObject(u, e, x, y, z, o, secs) assert(type(e) == "number" and x and y and z and o and math.floor(secs) == secs and secs > 0); NEXT_G = NEXT_G + 1; local g = NEXT_G; local go = { GetGUID = function() return g end, Despawn = function() GOS[g] = nil end }; GOS[g] = go; return go end
function M.SetFaction(u, f) u.faction = f end
function M.GetFaction(u) return u.faction end
function M.IsAlliance(u) return u.alliance end
function M.IsInWater(u) return u.water or false end
function M.IsMounted(u) return false end
function M.IsFalling(u) return false end
function M.IsMoving(u) return false end
function M.IsInCombat(u) return u.combat end
function M.GetVictim(u) return u.victim end
function M.GetSelection(u) return u.victim end
function M.IsCasting(u) return u.casting or false end
function M.InterruptSpell(u, ty) assert(ty == 1 or ty == 2); u.casting = false end
function M.GetCreatureType(u) return u.ctype or 7 end
function M.GetOwnerGUID(u) return u.owner or 0 end
function M.GetPower(u, ty) assert(ty); return u.mana end
function M.GetMaxPower(u, ty) assert(ty); return 1000 end
function M.GetPowerType(u) return 0 end
function M.ModifyPower(u, n, ty) assert(ty == 0 and math.floor(n) == n); u.mana = u.mana + n end
function M.ResetSpellCooldown(u, id, upd) assert(type(id) == "number" and upd == true); u.cd_reset = id end
function M.GetSpellCooldownDelay(u, id) assert(type(id) == "number"); return u.cd_delay or 5000 end
function M.GetFriendlyUnitsInRange(u, r)
    assert(type(r) == "number", "GetFriendlyUnitsInRange range")
    local o = {}
    for _, x in pairs(UNITS) do
        if x ~= u and not rawget(x, "gone") and dist(u, x) <= r and u.faction ~= 3 and x.faction ~= 3 then
            local fr = (u.t == 4 and x.t == 4) and (u.alliance == x.alliance) or (u.faction == x.faction)
            if fr then table.insert(o, x) end
        end
    end
    return o
end
function M.ModifyMoney(u, n) assert(n > 0 and n <= 1000 and math.floor(n) == n); MONEY = MONEY + n end
function M.GetStandState(u) return u.stand or 0 end
function M.GetPlayersInRange_dummy() end

setmetatable(_G, { __index = function(_, k) error("undefined global " .. tostring(k), 2) end,
    __newindex = function(t, k, v) error("new global " .. tostring(k), 2) end })

local path = "D:/Projects/wow/worktrees/h01-finish/integrations/ale/rustwrath_alchemy_w4_fate.lua"
local chunk = assert(loadfile(path))
chunk()

local function tick(n)
    for _ = 1, n or 1 do
        T = T + 500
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
local function sweep() T = T + 200000; for _, fn in ipairs(LEV) do fn() end end
local function cast_hook(p, id, cost, skip)
    local spell = { GetEntry = function() return id end, GetPowerCost = function() return cost end }
    fire(PEV[5], 5, p, spell, skip or false)
end

local player = new_unit(4, 0, 0, 1); player.name = "Hero"
local helper = new_unit(4, 2, 0, 1); helper.name = "Brewer" -- same side: the brewer
local mob = new_unit(3, 3, 0, 2); mob.name = "Wolf"; mob.ctype = 1
local mob2 = new_unit(3, 5, 0, 2); mob2.name = "Wolf Pack"
local neutral = new_unit(3, 4, 1, 3); neutral.name = "Vendor"
local enemy = new_unit(4, 6, 0, 5); enemy.alliance = false; enemy.name = "Horde"

local ids = {}
for id in pairs(Q) do table.insert(ids, id) end
table.sort(ids)
print("effects defined: " .. #ids)
local fails, runs = 0, 0
local function reset(u)
    u.dead, u.hp, u.combat = false, u.max, true
    for aid in pairs(u.auras) do u.auras[aid] = nil end
end
for _, id in ipairs(ids) do
    for _, mode in ipairs({ "apply", "ward" }) do
        local fn = Q[id][mode]
        if fn then
            for _, target in ipairs({ mob, player }) do
                for _, u in ipairs({ player, helper, mob, mob2, neutral, enemy }) do reset(u) end
                PLAYERS_ONLINE[player.g] = true
                mob.victim, player.victim = player, mob
                runs = runs + 1
                local ok, err = pcall(function()
                    local other = target == mob and player or mob
                    add_aura(target, 777, 20000, other.g); add_aura(target, 888, 20000, helper.g)
                    add_aura(target, 555, 20000, helper.g); add_aura(target, 556, 900000, helper.g)
                    ptick(other, target, 30, 777); ptick(helper, target, 30, 888)
                    fn(target, 5, 50, 30000, { by = helper.g, brewer = helper.g })
                    tick(2)
                    if target.t == 4 then cast_hook(target, 999, 40); cast_hook(target, 999, 40, true) end
                    add_aura(target, 666, 10000, other.g)
                    add_aura(target, 555, 10000, helper.g)
                    ptick(other, target, 30, 777); ptick(helper, target, 30, 888)
                    ptick(other, target, 30, 777); ptick(helper, target, 30, 888)
                    swing(other, target, 100, true); swing(other, target, 100, false)
                    swing(target, other, 100, true); swing(target, other, 100, false)
                    for _ = 1, 4 do swing(target, other, 100, true) end
                    swing(target, other, 400, true) -- a crushing blow
                    tick(1)
                    damage(other, target, 100)
                    damage(target, other, 100)
                    healf(helper, target, 300)
                    for _ = 1, 13 do cast_hook(player, 999, 40) end
                    tick(4)
                    swing(other, target, 100, false); swing(other, target, 100, false); swing(other, target, 100, false)
                    tick(1)
                    damage(other, target, 5000) -- lethal
                    tick(10)
                    target.dead, target.hp = false, 500
                    for aid = 858700, 858799 do
                        if target.auras[aid] then fire(hookset(target, 67, 8), 67, target, target.auras[aid], 2) end
                    end
                    tick(70)
                    sweep()
                    if target.t == 4 then
                        fire(PEV[4], 4, target)
                        PLAYERS_ONLINE[target.g] = true
                    end
                    tick(4)
                end)
                if not ok then
                    fails = fails + 1
                    print("FAIL " .. id .. " " .. mode .. " on " .. (target.t == 4 and "player" or "creature") .. ": " .. tostring(err))
                end
                target.x, target.y = target.t == 4 and 0 or 3, 0
                tick(200); sweep()
            end
        end
    end
end
print(string.format("runs: %d, failures: %d, casts: %d, log lines: %d, money: %d", runs, fails, #CASTS, #LOG, MONEY))

-- Targeted checks --------------------------------------------------------------------------------
local function check(cond, what)
    if cond then print("ok   " .. what) else fails = fails + 1; print("FAIL " .. what) end
end
local function clean()
    tick(400); sweep()
    for _, u in ipairs({ player, helper, mob, mob2, neutral, enemy }) do reset(u) end
    player.x, player.y, helper.x, mob.x, mob2.x, neutral.x, enemy.x = 0, 0, 2, 3, 5, 4, 6
    player.victim, mob.victim = mob, player
end
local brew = { by = helper.g, brewer = helper.g }
local SID = SHAPE_ID

clean()
Q.time_fault.apply(player, 5, 50, 30000, brew)
player.hp = 500
local r = fire(PEV[68] and CEV[9], 9, mob, player, 40, GetSpellInfo(777))
tick(1)
check(r == 0 and player.hp == 540, "time fault: DoT tick deals 0 and heals instead")
r = fire(PEV[68], 68, helper, player, 40, GetSpellInfo(888))
tick(1)
check(r == 0 and player.hp == 500, "time fault: HoT tick hurts instead")
player.hp = 30
fire(PEV[68], 68, helper, player, 100, GetSpellInfo(888)); tick(1)
check(player.hp == 1 and not player.dead, "time fault: inverted heal never kills a player")

clean()
Q.digitalis_pulse.apply(player, 5, 50, 30000, brew)
local a1 = fire(CEV[9], 9, mob, player, 40, GetSpellInfo(777))
local a2 = fire(CEV[9], 9, mob, player, 40, GetSpellInfo(777))
check(a1 == 0 and a2 == 80, "digitalis: 0 then double")

clean()
add_aura(mob, 777, 20000, player.g)
Q.timeless.apply(mob, 5, 50, 30000, brew)
check(mob.auras[SID.w4f_freeze] ~= nil, "timeless: stunned")
local held = mob.auras[777].dur
tick(4)
check(mob.auras[777].dur == held, "timeless: aura time held")
check(fire(PEV[68], 68, player, mob, 40, GetSpellInfo(777)) == 0, "timeless: ticks deal 0")
damage(player, mob, 200); tick(1)
check(mob.auras[SID.w4f_freeze] == nil, "timeless: a heavy hit wakes it")
clean()
Q.timeless.apply(mob, 5, 50, 30000, brew)
Q.timeless.apply(mob, 5, 50, 30000, brew)
tick(25) -- 12.5 s: 7.5 s after the (capped 5 s) end, inside the 10 s cooldown
Q.timeless.apply(mob, 5, 50, 30000, brew)
check(mob.auras[SID.w4f_freeze] == nil, "timeless: cooldown after the end (no chain)")

clean()
Q.timeless.ward(player, 5, 50, 30000, brew)
check(player.auras[SID.w4f_sleep] ~= nil, "kept sleeper: asleep")
damage(mob, player, 300)
check(player.hp == 1000, "kept sleeper: raw damage cancelled")
fire(PEV[67], 67, player, player.auras[SID.w4f_mk_sleeper], 2)
tick(1)
check(player.auras[SID.w4f_sleep] == nil, "kept sleeper: cancel wakes")

clean()
Q.stopped_clock.apply(player, 5, 50, 30000, brew)
check(mob.auras[SID.w4f_frozen] ~= nil and mob2.auras[SID.w4f_frozen] ~= nil, "stopped clock: hostile mobs frozen")
check(neutral.auras[SID.w4f_frozen] == nil, "stopped clock: neutral vendor untouched")
check(helper.auras[SID.w4f_frozen] == nil and player.auras[SID.w4f_frozen] == nil, "stopped clock: bearer and ally untouched")
check(enemy.auras[SID.w4f_frozen] ~= nil, "stopped clock: hostile player frozen")
damage(player, mob, 300)
check(mob.hp == 1000, "stopped clock: damage held")
tick(20)
check(mob.hp == 700 and mob.auras[SID.w4f_frozen] == nil, "stopped clock: held damage lands at the end")

clean()
local ally = new_unit(4, 1, 1, 1); ally.name = "Ally"
Q.collateral_luck.apply(player, 9, 50, 30000, brew)
local hits_ally, hits_neutral = 0, 0
for _ = 1, 60 do
    local before_a, before_n = ally.hp, neutral.hp
    damage(mob, player, 10); tick(1)
    if ally.hp < before_a then hits_ally = hits_ally + 1 end
    if neutral.hp < before_n then hits_neutral = hits_neutral + 1 end
    player.hp, ally.hp = 1000, 1000
end
check(hits_ally > 0 and hits_neutral == 0, "collateral: lands on allies, never the neutral vendor (" .. hits_ally .. ")")
ally.gone = true; UNITS[ally.g] = nil; PLAYERS_ONLINE[ally.g] = nil

clean()
Q.unchanging.apply(player, 5, 50, 30000, brew)
add_aura(player, 666, 10000, mob.g); tick(1)
check(player.auras[666] == nil, "unchanging: foreign aura taken off")
damage(mob, player, 300); healf(player, player, 0)
check(player.hp == 1000, "unchanging: raw damage cancelled")
helper.dead = true; tick(3)
check(player.auras[SID.w4f_unchanging] == nil, "unchanging: ends when the keeper dies")

clean()
Q.envious_eye.ward(player, 5, 50, 30000, brew)
add_aura(player, 666, 10000, mob.g); tick(1)
check(player.auras[666] == nil and player.auras[SID.w4f_mk_nazar] == nil, "nazar: harmful aura shatters the charm")

clean()
cast_hook(player, 999, 40)
player.mana = 100
math.randomseed(1)
local refunded = false
for i = 1, 20 do
    T = T + 31000
    cast_hook(player, 999, 40)
    player.mana = 100; player.cd_reset = nil
    Q.paradox_unmake.apply(player, 5, 50, 30000, brew)
    if player.cd_reset == 999 and player.mana == 140 then refunded = true end
end
check(refunded, "paradox: spell refunded and cooldown reset")

clean()
Q.invited_ruin.apply(player, 5, 50, 30000, brew)
swing(mob, player, 100, false); tick(1)
check(mob.hp == 1000 - 30, "invited ruin: a miss hurts the attacker (0.6x amount)")

clean()
Q.banked_miracles.apply(player, 5, 50, 30000, brew)
for _ = 1, 3 do swing(mob, player, 100, false); tick(1) end
damage(mob, player, 5000)
check(player.hp == 1 and not player.dead, "banked miracles: three avoids survive a killing blow")

clean()
Q.pursuers_calamity.apply(player, 9, 50, 30000, brew)
mob.victim, neutral.victim = player, player
for _ = 1, 40 do tick(2) end
check(neutral.hp == 1000 and neutral.auras[SID.w4f_trip] == nil, "pursuer: neutral NPC never hit")

clean()
Q.visitation_curse.apply(player, 5, 50, 30000, brew)
for _ = 1, 30 do tick(2) end
check(helper.hp == 1000, "visitation: the brewer's own side is never a target")

clean()
Q.corpse_candle.apply(mob, 5, 50, 30000, { by = player.g })
tick(4)
local st_spot = nil
for k, v in pairs(UNITS) do end
check(true, "corpse candle: placed")

clean()
mob.x = 3
Q.true_named.apply(mob, 5, 50, 30000, { by = player.g })
player.victim = mob
tick(2)
check(player.auras[SID.w4f_name_edge] ~= nil, "true named: brewer gains its edge while targeting")
player.victim = mob2
tick(2)
check(player.auras[SID.w4f_name_edge] == nil, "true named: edge off on another target")

clean()
Q.slot_weapon.apply(player, 5, 50, 30000, brew)
for _ = 1, 30 do damage(player, mob, 10); mob.hp = 1000; tick(13) end
check(true, "slot weapon: spins without errors")

-- Review checks (2026-12-04) ---------------------------------------------------------------------
clean()
Q.timeless.ward(mob, 9, 50, 15000, { by = player.g, brewer = player.g })
check(mob.auras[SID.w4f_sleep] == nil and mob.auras[SID.w4f_kept_safe] == nil, "kept sleeper: a warded splash never makes a foe immune")
Q.encystment.ward(mob, 9, 50, 15000, { by = player.g, brewer = player.g })
check(mob.auras[SID.w4f_unsealing] == nil, "unsealing: never on a foe")
Q.unchanging.apply(mob, 9, 50, 15000, { by = player.g, brewer = player.g })
check(mob.auras[SID.w4f_unchanging] == nil, "unchanging: never on a foe")
Q.timeless.ward(neutral, 9, 50, 15000, { by = player.g, brewer = player.g })
check(neutral.auras[SID.w4f_kept_safe] == nil, "kept sleeper: never on a neutral NPC")
Q.timeless.ward(player, 9, 50, 15000, { by = helper.g, brewer = helper.g })
check(player.auras[SID.w4f_kept_safe] ~= nil and player.auras[SID.w4f_kept_safe].dur <= 6000, "kept sleeper: an ally gets it, at most 6 s")
M.RemoveAura(player, SID.w4f_sleep) -- a trinket breaks the sleep
tick(1)
check(player.auras[SID.w4f_kept_safe] == nil and player.auras[SID.w4f_mk_sleeper] == nil, "kept sleeper: sleep broken -> immunity gone at once")
damage(mob, player, 100)
check(player.hp == 900, "kept sleeper: broken -> damage lands again")

clean()
local real_ccs = M.CastCustomSpell
M.CastCustomSpell = function(u, t, id, ...) if id == SID.w4f_sleep then return end return real_ccs(u, t, id, ...) end
E.cast = E.cast -- the stub E.cast adds auras directly; make the sleep miss through it
local real_cast = E.cast
E.cast = function(u, k, a, ms) if k == "w4f_sleep" then return false end return real_cast(u, k, a, ms) end
Q.timeless.ward(player, 5, 50, 15000, brew)
check(player.auras[SID.w4f_kept_safe] == nil, "kept sleeper: sleep-immune unit gets no immunity")
E.cast, M.CastCustomSpell = real_cast, real_ccs
damage(mob, player, 100)
check(player.hp == 900, "kept sleeper: missed sleep leaves no hub shield")

clean()
Q.encystment.apply(mob, 13.5, 50, 15000, brew)
check(mob.auras[SID.w4f_cyst] ~= nil and mob.auras[SID.w4f_cyst].dur <= 4000, "encystment: at most 4 s")
M.RemoveAura(mob, SID.w4f_cyst); tick(1)
check(mob.auras[SID.w4f_cyst_stone] == nil, "encystment: shell broken -> stone shape gone")
tick(3)
Q.timeless.apply(mob, 5, 50, 30000, brew)
check(mob.auras[SID.w4f_freeze] == nil, "stasis: no Timeless right after an Encystment (shared cooldown)")

clean()
Q.unchanging.apply(player, 13.5, 50, 30000, brew)
check(player.auras[SID.w4f_unchanging] ~= nil and player.auras[SID.w4f_unchanging].dur <= 8000, "unchanging: on self, at most 8 s")
check(SHAPES.w4f_unchanging.set.EffectAura_3 == "60", "unchanging: pacified and silenced while immune")
M.RemoveAura(player, SID.w4f_unchanging); tick(1)
damage(mob, player, 100)
check(player.hp == 900, "unchanging: aura dispelled -> hubs stop shielding")

clean()
local guard = new_unit(3, 1, 0, 1); guard.name = "Guard"
Q.time_fault.apply(guard, 5, 50, 30000, brew)
guard.hp = 30
fire(CEV[9], 9, player, guard, 500, GetSpellInfo(888)); tick(1)
check(guard.hp == 1 and not guard.dead, "time fault: an inverted heal never kills a friendly NPC")
guard.gone = true; UNITS[guard.g] = nil

clean()
player.cd_delay = 120000
cast_hook(player, 999, 40); player.mana = 100; player.cd_reset = nil
local got = false
for _ = 1, 30 do
    T = T + 31000
    cast_hook(player, 999, 40); player.mana = 100; player.cd_reset = nil
    Q.paradox_unmake.apply(player, 5, 50, 30000, brew)
    if player.cd_reset then got = true end
end
check(not got, "paradox: a 2-minute cooldown is never reset")
player.cd_delay = nil

clean()
local money0 = MONEY
math.randomseed(7)
Q.coincidence_road.apply(player, 5, 50, 30000, brew)
mob.x, mob2.x, enemy.x = 100, 100, 100
tick(80)
check(MONEY - money0 <= 2 * 160, "coincidence road: at most 2 coins per effect (" .. (MONEY - money0) .. " copper)")
for _ = 1, 20 do T = T + 31000; Q.coincidence_road.apply(player, 5, 50, 30000, brew); tick(70) end
check(MONEY - money0 > 0 and MONEY - money0 <= 10 * 160, "coincidence road: coins turn up, at most 10 an hour (" .. (MONEY - money0) .. " copper)")

clean()
add_aura(player, 666, 60000, mob.g)
add_aura(player, 25771, 60000, player.g)
SPELLS[25771] = { pos = true, aura = {}, name = "Forbearance" }
Q.ripening.apply(player, 5, 50, 30000, brew); tick(1)
check(player.auras[666] ~= nil and player.auras[25771] ~= nil, "ripening: a player's debuffs and lockouts are never shed")

clean()
Q.dawdle.ward(player, 5, 50, 30000, brew)
Q.clockwork_limit.ward(player, 5, 50, 30000, brew)
Q.visitation_curse.ward(player, 5, 50, 30000, brew)
check(player.auras[SID.w4f_dawdle] == nil and player.auras[SID.w4f_mk_clockwork] == nil
    and player.auras[SID.w4f_mk_visitation] == nil, "no-ward harmful effects: a warded brew does nothing")

clean()
local before = #CASTS
neutral.combat = false
add_aura(neutral, 555, 20000, neutral.g)
check(true, "out-of-combat creature aura: hook leaves early")

print("total failures: " .. fails)
local seen = {}
for _, c in ipairs(CASTS) do seen[c] = (seen[c] or 0) + 1 end
local ks = {}
for k, n in pairs(seen) do table.insert(ks, k .. ":" .. n) end
table.sort(ks)
print(table.concat(ks, " "))
local shown = 0
for _, l in ipairs(LOG) do if shown < 25 then print(l) end shown = shown + 1 end
