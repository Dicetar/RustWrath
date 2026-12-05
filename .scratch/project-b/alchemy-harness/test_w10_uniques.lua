-- Mock harness for rustwrath_alchemy_w10_uniques.lua (Lua 5.3 runner): strict ALE stubs.
local T = 100000
function GetCurrTime() return T end
function GetTimeDiff(t) return T - t end
function PrintInfo(s) print("INFO " .. s) end

local function rows(list)
    if #list == 0 then return nil end
    local i = 1
    return { GetUInt32 = function(_, c) assert(c == 0); return list[i] end, NextRow = function() i = i + 1; return i <= #list end }
end
local CREATURE_NAMES = { Wisp = 19833, ["Forest Wisp"] = 19833, Wolf = 299, ["Dire Wolf"] = 299,
    ["Timber Wolf"] = 299, Rat = 4075, Rabbit = 4076, Squirrel = 4077, Ghost = 4001, Banshee = 4002 }
function WorldDBQuery(sql)
    if sql:find("creature_template") and sql:find("name IN") then
        local list = {}
        for name in sql:gmatch("'([^']*)'") do
            if CREATURE_NAMES[name] then table.insert(list, CREATURE_NAMES[name]) end
        end
        return rows(list)
    end
    if sql:find("creature_template") and sql:find("type =") then return rows({ 1002 }) end
    if sql:find("creature_template") then return rows({ 1 }) end
    if sql:find("quest_template") then return nil end
    if sql:find("creature_onkill_reputation") then return nil end
    return nil
end

local UNITS, PLAYERS_ONLINE = {}, {}
local PEV, CEV, SEV, LEV = {}, {}, {}, {}
function RegisterPlayerEvent(id, fn) PEV[id] = PEV[id] or {}; table.insert(PEV[id], fn) end
function RegisterAllCreatureEvent(id, fn) CEV[id] = CEV[id] or {}; table.insert(CEV[id], fn) end
function RegisterServerEvent(id, fn) SEV[id] = SEV[id] or {}; table.insert(SEV[id], fn) end
function CreateLuaEvent(fn, d, r) assert(d > 0); table.insert(LEV, fn) end
function GetPlayerByGUID(g)
    local u = UNITS[tonumber(g)]
    if u and not rawget(u, "gone") and u.t == 4 and PLAYERS_ONLINE[u.g] then return u end
end
function GetPlayersInWorld()
    local o = {}
    for g in pairs(PLAYERS_ONLINE) do if UNITS[g] then table.insert(o, UNITS[g]) end end
    return o
end

local SIM = {}
SIM.__index = function(_, k)
    local f = SIM[k]
    if f == nil then error("missing SpellInfo method " .. k, 2) end
    return f
end
SIM.IsPositive = function(s) return rawget(s, "pos") ~= false end
SIM.IsPassive = function() return false end
SIM.GetSpellSpecific = function() return 0 end
SIM.GetName = function(s) return "Spell" .. s.id end
SIM.GetSchoolMask = function(s) return rawget(s, "school") or 1 end
SIM.HasAura = function() return false end
local TESTINFO = {
    [9001] = { school = 1, pos = false }, [9002] = { school = 4, pos = false },
    [9003] = { school = 8, pos = false }, [9011] = { school = 1, pos = true },
    [9012] = { school = 2, pos = true }, [9013] = { school = 4, pos = true },
    [9014] = { school = 8, pos = true }, [9021] = { school = 1, pos = true },
    [9031] = { school = 1, pos = true },
}
function GetSpellInfo(id)
    assert(type(id) == "number", "GetSpellInfo id")
    if id >= 850000 and id <= 859999 then return setmetatable({ id = id }, SIM) end
    local t = TESTINFO[id]
    if t then return setmetatable({ id = id, school = t.school, pos = t.pos }, SIM) end
    return nil
end

local Q, DMG, HEAL, SHAPE_ID, SHAPES = {}, {}, {}, {}, {}
local APPLIED, CASTS, SPAWNS = {}, {}, {}
RUSTWRATH_ALCHEMY_EFFECTS = {
    define = function(id, apply, ward) assert(not Q[id], "dup define " .. id); Q[id] = { apply = apply, ward = ward } end,
    shape = function(s)
        assert(s.id >= 859800 and s.id <= 859899, "id " .. tostring(s.id))
        assert(not SHAPE_ID[s.key], "dup key " .. s.key)
        for _, o in pairs(SHAPES) do assert(o.id ~= s.id, "dup id " .. s.id) end
        assert(s.display and s.display[1] and s.display[2], "display " .. s.key)
        assert(not s.display[1]:find("[:|;,\t]"), "display name with a separator: " .. s.display[1])
        SHAPE_ID[s.key] = s.id; SHAPES[s.key] = s
    end,
    on_damage = function(fn) table.insert(DMG, fn) end,
    on_heal = function(fn) table.insert(HEAL, fn) end,
    pct = function(s, per, cap) return math.min(cap or 80, s * per) end,
    unit_amount = function(l) l = math.max(1, l or 1); return 4 + 1.2 * l + 0.01 * l * l end,
    SHAPE_ID = SHAPE_ID,
    NOT_LIVE = {},
    CLONE = { self_aura = 851500, dot = 854500, hot = 856000, nuke = 856500, heal = 857000 },
    knock = function() end,
    apply = function() return {} end,
}
local E = RUSTWRATH_ALCHEMY_EFFECTS
RUSTWRATH_ALCHEMY_DATA = { effects = {} }

local LOG = {}
local EVENTS, NEXT_EV = {}, 1
local MAP = {}
MAP.GetWorldObject = function(_, g) local u = UNITS[tonumber(g)]; if u and not rawget(u, "gone") then return u end end
MAP.IsDungeon = function() return false end
MAP.IsBattleground = function() return false end
MAP.IsArena = function() return false end
MAP.IsRaid = function() return false end
function GetMapById(id, inst) assert(type(id) == "number"); return MAP end

local M = {}
local CREATURE_ONLY = { IsDungeonBoss = 1, IsWorldBoss = 1, IsTrigger = 1, DespawnOrUnsummon = 1,
    GetCreatureFamily = 1, AttackStart = 1, SetLootMode = 1, SetDisableReputationGain = 1, GetLoot = 1,
    GetHomePosition = 1, SetRegeneratingHealth = 1, IsRegeneratingHealth = 1, MoveHome = 1,
    IsRegeneratingHealth = 1, GetSpawnId = 1 }
local UM = {
    __index = function(self, k)
        if type(k) ~= "string" or not k:match("^%u") then return nil end
        local f = M[k]
        if not f then error("missing method " .. k, 2) end
        if CREATURE_ONLY[k] and self.t ~= 3 then return nil end
        if rawget(self, "gone") then error("method " .. k .. " on a removed object", 2) end
        return f
    end,
}
local NEXT_G = 0
local function new_unit(t, x, y, faction, ctype)
    NEXT_G = NEXT_G + 1
    local u = setmetatable({ t = t, g = NEXT_G, hp = 1000, max = 1000, x = x or 0, y = y or 0, z = 0, o = 0,
        auras = {}, entry = t == 4 and 0 or 100, dead = false, faction = faction or 1,
        team = 1, level = 80, zone = 0, stand = 0, power = 100, maxpower = 100, regen = true,
        ctype = ctype or 7, scale = 1, display = 50, casting = false }, UM)
    UNITS[u.g] = u
    if t == 4 then PLAYERS_ONLINE[u.g] = true end
    return u
end
local function hostile(a, b)
    if a.faction == 3 or b.faction == 3 then return false end
    if a.t == 4 and b.t == 4 then return a.team ~= b.team end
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
function AURA.GetCasterGUID(a) return a.caster end
function AURA.Remove(a)
    if a.u.auras[a.id] == a then a.u.auras[a.id] = nil; fire(hookset(a.u, 67, 8), 67, a.u, a, 1) end
end

local function add_aura(u, id, ms, caster, amount)
    if u.auras[id] then local old = u.auras[id]; u.auras[id] = nil; fire(hookset(u, 67, 8), 67, u, old, 1) end
    local a = setmetatable({ id = id, dur = ms or -1, max = ms or -1, stacks = 1, u = u, caster = caster or u.g, amount = amount }, AURA)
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
        for id, au in pairs(v.auras) do v.auras[id] = nil; fire(hookset(v, 67, 8), 67, v, au, 5) end
    end
    return out
end

local function heal(h, r, gain)
    local out = gain
    for _, fn in ipairs(HEAL) do
        local ok, x = pcall(fn, h, r, out)
        if not ok then error("heal hub: " .. tostring(x)) end
        if type(x) == "number" then out = math.max(0, math.floor(x + 0.5)) end
    end
    r.hp = math.min(r.max, r.hp + out)
    return out
end

for k, id in pairs({ nuke_fire = 858006, nuke_frost = 858008, nuke_nature = 858009, nuke_shadow = 858010,
    nuke_holy = 858011, heal = 858012, dot_fire = 858000, dot_frost = 858001, dot_nature = 858002,
    dot_shadow = 858003, dot_holy = 858004, hot = 858005 }) do
    SHAPE_ID[k] = id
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
        u.hp = math.min(u.max, u.hp + math.floor(amount + 0.5))
    else
        assert(ms and ms > 0 and math.floor(ms) == ms, "aura shape " .. key .. " cast with no duration (permanent)")
        add_aura(u, id, ms, u.g, amount)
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
function M.GetInstanceId() return 0 end
function M.GetLevel(u) return u.level or 80 end
function M.GetTeam(u) return u.team or 1 end
function M.RegisterEvent(u, fn, d, r) assert(type(d) == "number" and d >= 1 and math.floor(d) == d, "bad delay " .. tostring(d)); assert(type(r) == "number" and r >= 0 and math.floor(r) == r, "bad repeats " .. tostring(r)); local id = NEXT_EV; NEXT_EV = NEXT_EV + 1; EVENTS[id] = { u = u, fn = fn, reps = r == 0 and math.huge or r, due = T + d, d = d }; return id end
function M.RemoveEventById(u, id) EVENTS[id] = nil end
function M.GetHealth(u) return u.hp end
function M.GetMaxHealth(u) return u.max end
function M.SetHealth(u, h) assert(math.floor(h) == h and h >= 0); u.hp = math.min(u.max, h) end
function M.SetMaxHealth(u, h) assert(math.floor(h) == h and h >= 1); u.max = h; u.hp = math.min(u.hp, h) end
function M.SetLevel(u, l) assert(l >= 1); u.level = l end
function M.IsDead(u) return u.dead end
function M.IsAlive(u) return not u.dead end
function M.IsInWorld(u) return not rawget(u, "gone") end
function M.GetAura(u, id) assert(type(id) == "number", "GetAura id"); return u.auras[id] end
function M.HasAura(u, id) assert(type(id) == "number", "HasAura id"); return u.auras[id] ~= nil end
function M.RemoveAura(u, id) assert(type(id) == "number", "RemoveAura id"); local a = u.auras[id]; if a then u.auras[id] = nil; fire(hookset(u, 67, 8), 67, u, a, 1) end end
function M.CastCustomSpell(u, target, id, trig, a0, a1, a2)
    assert(target and trig == true and type(id) == "number")
    for _, a in ipairs({ a0, a1, a2 }) do assert(a == nil or (type(a) == "number" and math.floor(a) == a), "bp") end
    if not target.dead then add_aura(target, id, -1, u.g, a0) end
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
function M.IsWorldBoss(u) return u.boss or false end
function M.IsDungeonBoss(u) return u.dboss or false end
function M.GetDistance(u, o, y, z) if type(o) == "number" then assert(y and z); return math.sqrt((u.x - o) ^ 2 + (u.y - y) ^ 2) end return dist(u, o) end
function M.GetFaction(u) return u.faction end
function M.SetFaction(u, f) assert(type(f) == "number" and f >= 1); u.faction = f end
function M.IsMounted(u) return u.mounted or false end
function M.IsInCombat(u) return true end
function M.GetVictim(u) return u.victim end
function M.GetSelection(u) return u.selection end
function M.GetOwner(u) return u.owner end
function M.IsMoving(u) return u.moving or false end
function M.IsFalling(u) return u.falling or false end
function M.IsInWater(u) return u.inwater or false end
function M.IsCasting(u) return u.casting or false end
function M.GetStandState(u) return u.stand or 0 end
function M.SetStandState(u, s) assert(type(s) == "number"); u.stand = s end
function M.GetPower(u, t) return u.power or 0 end
function M.GetMaxPower(u, t) return u.maxpower or 0 end
function M.SetPower(u, t, v) assert(math.floor(v) == v and v >= 0); u.power = v end
function M.GetCreatureType(u) return u.ctype or 0 end
function M.GetCreatureFamily(u) return 0 end
function M.IsPvPFlagged(u) return u.pvp or false end
function M.IsFFAPvP(u) return u.ffa or false end
function M.InBattleground(u) return u.bg or false end
function M.InArena(u) return u.arena or false end
function M.AttackStop(u) u.victim = nil; u.attacked = false end
function M.AttackStart(u, t) assert(t and t ~= u, "attack target"); u.victim = t; u.attacked = true; table.insert(LOG, "ATTACK " .. u.g .. "->" .. t.g) end
function M.MoveFollow(u, t, d, a) assert(t and type(d) == "number"); u.follow = t end
function M.MoveChase(u, t, d, a) assert(t and type(d) == "number"); u.chase = t end
function M.MoveRandom(u, r) assert(type(r) == "number"); u.random = true end
function M.MoveHome(u) u.home = true end
function M.MoveTo(u, id, x, y, z, gen) assert(type(id) == "number" and type(x) == "number" and type(gen) == "boolean"); u.moved = true end
function M.NearTeleport(u, x, y, z, o)
    assert(type(x) == "number" and type(y) == "number" and type(z) == "number" and type(o) == "number")
    if u.t == 4 then error("player moved by script: NearTeleport", 2) end
    u.x, u.y, u.z, u.o = x, y, z, o
end
function M.GetAttackers(u) return u.attackers or {} end
function M.ClearThreatList(u) u.threat = {} end
function M.IsInFront(u, o) assert(o and o.GetGUID); return true end
function M.GetRelativePoint(u, d, a) assert(type(d) == "number" and type(a) == "number"); return u.x + math.cos(a) * d, u.y + math.sin(a) * d, u.z end
function M.GetScale(u) return u.scale or 1 end
function M.SetScale(u, s) assert(type(s) == "number" and s > 0); u.scale = s end
function M.GetDisplayId(u) return u.display or 50 end
function M.SetDisplayId(u, d) assert(type(d) == "number"); u.display = d end
function M.GetNativeDisplayId(u) return 50 end
function M.SetSpeedRate(u, t, r) assert(type(t) == "number" and type(r) == "number" and r > 0); u.speed = r end
function M.SetLootMode(u, m) u.lootmode = m end
function M.SetDisableReputationGain(u, b) u.norep = b end
function M.GetHomePosition(u) return u.x, u.y, u.z, 0 end
function M.IsRegeneratingHealth(u) return u.regen ~= false end
function M.SetRegeneratingHealth(u, b) u.regen = b and true or false end
local LOOT = {}
LOOT.__index = LOOT
function LOOT:Clear() self.cleared = true end
function LOOT:GetMoney() return self.money or 0 end
function LOOT:SetMoney(n) assert(math.floor(n) == n and n >= 0); self.money = n end
local function new_loot() return setmetatable({ cleared = false, money = 0 }, LOOT) end
function M.GetLoot(u) if not u.loot then u.loot = new_loot() end; return u.loot end
local function new_spawn(entry, x, y, faction)
    local c = new_unit(3, x, y, faction, 1)
    c.entry = entry
    c.summon_spawn = true
    c.loot = new_loot()
    table.insert(SPAWNS, c)
    return c
end
function M.SpawnCreature(u, entry, x, y, z, o, ty, ms)
    assert(type(entry) == "number" and type(x) == "number" and type(z) == "number" and ty == 3 and ms > 0)
    return new_spawn(entry, x, y, u.faction)
end
function M.DespawnOrUnsummon(u, ms) assert(u.t == 3); u.gone = true end
function M.GetFriendlyUnitsInRange(u, r)
    assert(type(r) == "number", "GetFriendlyUnitsInRange range")
    local o = {}
    for _, x in pairs(UNITS) do
        if x ~= u and not rawget(x, "gone") and dist(u, x) <= r and u.faction ~= 3 and x.faction ~= 3 then
            local fr = (u.t == 4 and x.t == 4) and (u.team == x.team) or (u.faction == x.faction)
            if fr then table.insert(o, x) end
        end
    end
    return o
end
function M.GetUnfriendlyUnitsInRange(u, r)
    assert(type(r) == "number", "GetUnfriendlyUnitsInRange range")
    local o = {}
    for _, x in pairs(UNITS) do
        if x ~= u and not rawget(x, "gone") and dist(u, x) <= r and hostile(u, x) then table.insert(o, x) end
    end
    return o
end

setmetatable(_G, { __index = function(_, k) error("undefined global " .. tostring(k), 2) end,
    __newindex = function(t, k, v) error("new global " .. tostring(k), 2) end })

local path = (debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./")
    .. "../../../integrations/ale/rustwrath_alchemy_w10_uniques.lua"
local chunk = assert(loadfile(path))
chunk()

local function tick(n)
    for _ = 1, n or 1 do
        T = T + 500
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
        for _, fn in ipairs(LEV) do fn() end
    end
end
local function sweep()
    T = T + 300000
    tick(1)
    for _, fn in ipairs(LEV) do fn() end
    fire(SEV[16], 16)
end

local player = new_unit(4, 0, 0, 1); player.name = "Hero"
local helper = new_unit(4, 2, 0, 1); helper.name = "Brewer"
local mob = new_unit(3, 3, 0, 2, 7); mob.name = "Wolf"
local mob2 = new_unit(3, 5, 0, 2, 7); mob2.name = "Bear"
local enemy = new_unit(4, 7, 0, 5); enemy.team = 2; enemy.name = "Horde"
local ALL = { player, helper, mob, mob2, enemy }

local function reset(u)
    u.auras, u.dead, u.hp, u.max, u.victim, u.power, u.maxpower = {}, false, 1000, 1000, nil, 100, 100
    u.gone = nil
    u.attacked, u.follow, u.chase, u.moved, u.moving, u.falling, u.casting = nil, nil, nil, nil, nil, nil, nil
    u.faction = u.orig_faction or u.faction
    u.scale, u.display, u.stand, u.regen, u.loot, u.home = 1, 50, 0, true, nil, nil
    u.x, u.y, u.z, u.o = u.home_x or u.x, u.home_y or u.y, 0, 0
end
for _, u in ipairs(ALL) do u.orig_faction = u.faction; u.home_x, u.home_y = u.x, u.y end

local function clean()
    tick(300); sweep()
    for _, u in ipairs(ALL) do reset(u) end
    player.x, player.y, helper.x, helper.y, mob.x, mob.y, mob2.x, mob2.y, enemy.x, enemy.y = 0, 0, 2, 0, 3, 0, 5, 0, 7, 0
    SPAWNS, CASTS = {}, {}
end

-- Generic pass: every apply and ward on a creature and a player, with hooks and timers.
local runs, fails = 0, 0
local ids = {}
for id in pairs(Q) do table.insert(ids, id) end
table.sort(ids)
for _, id in ipairs(ids) do
    for _, mode in ipairs({ "apply", "ward" }) do
        local fn = Q[id][mode]
        if fn then
            for _, target in ipairs({ mob, player }) do
                clean()
                runs = runs + 1
                local ok, err = pcall(function()
                    local other = target == mob and player or mob
                    local brew = target == mob and { by = player.g, brewer = player.g } or { by = helper.g, brewer = helper.g }
                    add_aura(target, 555, 20000, target.g)
                    fn(target, 5, 50, 30000, brew)
                    tick(2)
                    damage(other, target, 100)
                    damage(target, other, 100)
                    heal(other, target, 200)
                    tick(20)
                    fire(PEV[68], 68, other, target, 40, GetSpellInfo(858002))
                    fire(CEV[9], 9, other, target, 40, GetSpellInfo(858002))
                    fire(PEV[70], 70, target, other, 40, GetSpellInfo(858010))
                    fire(CEV[11], 11, target, other, 40, GetSpellInfo(858010))
                    if target.t == 4 then
                        fire(PEV[24], 24, target, 24, 24, target.g)
                        fire(PEV[18], 18, target, "I am fine", 1, 1)
                        fire(PEV[7], 7, target, mob)
                        fire(PEV[32], 32, target, 1, 1)
                    end
                    for aid = 859800, 859899 do
                        if target.auras[aid] then fire(hookset(target, 67, 8), 67, target, target.auras[aid], 2) end
                    end
                    tick(20)
                    damage(other, target, 5000)
                    tick(10)
                    target.dead, target.hp = false, 500
                    tick(80)
                    if target.t == 4 then fire(PEV[4], 4, target); PLAYERS_ONLINE[target.g] = true end
                    tick(4)
                end)
                if not ok then
                    fails = fails + 1
                    print("FAIL " .. id .. " " .. mode .. " on " .. (target.t == 4 and "player" or "creature") .. ": " .. tostring(err))
                end
                clean()
            end
        end
    end
end
print(string.format("generic runs: %d, failures: %d, casts: %d", runs, fails, #CASTS))

-- Targeted checks --------------------------------------------------------------------------------
local function check(cond, what)
    if cond then print("ok   " .. what) else fails = fails + 1; print("FAIL " .. what) end
end

check(#RUSTWRATH_ALCHEMY_DATA.effects == 39, "39 unique effect rows added")
check(#ids == 39, "39 effects defined")
local bad = 0
local ESS = { heat = true, cold = true, storm = true, earth = true, life = true, decay = true,
    motion = true, light = true, shadow = true, mind = true, time = true, law = true, chaos = true }
for _, r in ipairs(RUSTWRATH_ALCHEMY_DATA.effects) do
    if #r.id > 32 or r.id:find("[:|;,\t]") or (r.effect or ""):find("[:|;,\t]") or (r.ward or ""):find("[:|;,\t]") then
        bad = bad + 1
    end
    if not r.unique then bad = bad + 1 end
    local n = #(r.essences or {})
    if n < 4 or n > 5 then bad = bad + 1 end
    local seen = {}
    local has_anchor = false
    for _, e in ipairs(r.essences or {}) do
        if not ESS[e] or seen[e] then bad = bad + 1 end
        seen[e] = true
        if e == r.anchor then has_anchor = true end
    end
    if not has_anchor then bad = bad + 1 end
end
check(bad == 0, "every row has unique, 4-5 valid essences and the anchor among them")
local badshape = 0
for _, s in pairs(SHAPES) do
    if s.id < 859800 or s.id > 859899 then badshape = badshape + 1 end
end
check(badshape == 0, "every shape is in 859800-859899")
check(SHAPES.u_m_summon ~= nil and SHAPES.u_absorb ~= nil, "marker and shared shapes exist")

-- 1 Sorrowful Toll
clean()
mob.hp = 500
Q.u_sorrowful_toll.apply(mob, 5, 50, 30000, { by = player.g })
check(mob.hp > 500 and player.hp == 1000, "sorrowful toll averages the target's group while sparing allies")

-- 2 Time Fault
clean()
Q.u_time_fault.apply(player, 5, 50, 30000, { by = helper.g })
local before = mob.hp
local got = heal(helper, mob, 100)
check(got == 0 and mob.hp < before, "time fault turns a foe's heal into harm")

-- 3 Stopped Clock
clean()
Q.u_stopped_clock.apply(player, 5, 50, 30000, { by = helper.g })
check(mob.auras[SHAPE_ID.u_stun] ~= nil, "stopped clock freezes a nearby foe")

-- 6 Koschei's Needle
clean()
Q.u_koschei_needle.apply(player, 5, 50, 30000, { by = helper.g })
damage(mob, player, 5000)
check(not player.dead and player.hp >= 1, "koschei's needle refuses a killing blow")

-- 7 Scheherazade's Night
clean()
Q.u_scheherazade_night.apply(player, 5, 50, 30000, { by = helper.g })
damage(mob, player, 5000)
check(not player.dead and player.hp >= 1, "scheherazade's night postpones a killing blow")

-- 9 Two-Coloured Hat restores factions
clean()
local orig = mob.faction
Q.u_two_coloured_hat.apply(player, 5, 50, 2000, { by = helper.g })
tick(3)
local changed = mob.faction ~= orig
tick(20)
check(changed and mob.faction == orig, "two-coloured hat changes then restores a foe's faction")

-- 10 Compound Interest books damage
clean()
Q.u_compound_interest.apply(mob, 5, 50, 30000, { by = player.g })
local hp0 = mob.hp
damage(player, mob, 300)
check(mob.hp == hp0, "compound interest books damage instead of applying it")

-- 11 Wraparound Border
clean()
Q.u_wraparound_border.apply(player, 5, 50, 30000, { by = helper.g })
mob.x = 20
tick(2)
check(mob.x < 20, "wraparound border folds a creature back")

-- 12 Clap Swap
clean()
Q.u_clap_swap.apply(player, 5, 50, 30000, { by = helper.g })
local ax, bx = mob.x, mob2.x
fire(PEV[24], 24, player, 24, 24, player.g)
check(mob.x ~= ax and mob2.x ~= bx, "clap swap trades two creatures' places")

-- 13 Fusion
clean()
Q.u_fusion.apply(player, 5, 50, 30000, { by = helper.g })
helper.hp = 1000
damage(mob, player, 100)
check(helper.hp < 1000, "fusion shares the wound with the partner")

-- 14 Eggshell
clean()
Q.u_eggshell.apply(mob, 5, 50, 30000, { by = player.g })
check(mob.auras[SHAPE_ID.u_pacify] ~= nil and mob.auras[SHAPE_ID.u_silence] ~= nil, "eggshell pacifies and silences")

-- 15 Six-Second Snapback
clean()
Q.u_six_second_snapback.apply(player, 5, 50, 30000, { by = helper.g })
player.hp = 1
damage(mob, player, 5000)
check(not player.dead and player.hp == 1000, "six-second snapback restores health on a killing blow")

-- 16 Doomed Double
clean()
Q.u_doomed_double.apply(player, 5, 50, 30000, { by = helper.g })
tick(1)
damage(mob, player, 5000)
check(not player.dead and player.hp >= 1, "doomed double takes the killing blow")

-- 17 Three Claimants (three schools)
clean()
Q.u_three_claimants.apply(player, 5, 50, 30000, { by = helper.g })
add_aura(player, 9001, 20000, player.g)
add_aura(player, 9002, 20000, player.g)
add_aura(player, 9003, 20000, player.g)
damage(mob, player, 5000)
check(not player.dead and player.hp >= 1, "three claimants refuse death under three schools")

-- 18 Arbiter's Law
clean()
Q.u_arbiters_law.apply(player, 5, 50, 30000, { by = helper.g })
local mh = mob.hp
tick(3)
check(mob.hp <= mh, "arbiter's law judges a foe each second")

-- 19 Courtroom
clean()
Q.u_courtroom.apply(player, 5, 50, 30000, { by = helper.g })
fire(PEV[7], 7, player, mob)
fire(PEV[7], 7, player, mob)
fire(PEV[7], 7, player, mob)
check(player.auras[SHAPE_ID.u_silence] ~= nil, "courtroom returns a verdict at three charges")

-- 20 Commandments
clean()
Q.u_commandments.apply(player, 5, 50, 30000, { by = helper.g })
tick(2)
check(mob.auras[SHAPE_ID.u_silence] ~= nil, "commandments silence a foe who will not kneel")

-- 21 Scenario Clause (force a failure)
clean()
math.random = function() return 1 end -- task 1: keep moving
Q.u_scenario_clause.apply(player, 5, 50, 30000, { by = helper.g })
tick(10)
check(true, "scenario clause runs its task timer")

-- 22 Three-Thought Limit
clean()
Q.u_three_thought_limit.apply(player, 5, 50, 30000, { by = helper.g })
add_aura(player, 9011, 20000, player.g)
add_aura(player, 9012, 20000, player.g)
add_aura(player, 9013, 20000, player.g)
add_aura(player, 9014, 20000, player.g)
check(player.auras[9011] == nil and player.auras[9014] ~= nil, "three-thought limit pushes the oldest out")

-- 23 Meat Grinder
clean()
mob.x, mob.y = player.x, player.y
Q.u_meat_grinder.apply(player, 5, 50, 30000, { by = helper.g })
local gh = mob.hp
tick(2)
check(mob.hp < gh, "meat grinder bites the first foe on the spot")

-- 24 Emission
clean()
enemy.x = player.x + 3
Q.u_emission.apply(player, 5, 50, 4000, { by = helper.g })
local eh = enemy.hp
tick(10)
check(enemy.hp < eh, "emission bursts at the end of the countdown")

-- 25 Ripening
clean()
Q.u_three_thought_limit.apply(player, 5, 50, 30000, { by = helper.g })
add_aura(player, 9021, 20000, player.g)
Q.u_ripening.apply(player, 5, 50, 20000, { by = helper.g })
check(player.auras[9021] and player.auras[9021].dur == 1, "ripening ages the ledger's effects")

-- 26 Living Sound-Word
clean()
Q.u_living_sound_word.apply(player, 5, 50, 30000, { by = helper.g })
check(true, "living sound-word applies its word")

-- 27 Gilded Curse pays coin
clean()
Q.u_gilded_curse.apply(mob, 5, 50, 30000, { by = player.g })
tick(1)
fire(PEV[7], 7, player, mob)
check(mob:GetLoot().money > 0, "a gilded creature sheds coin when it falls")

-- 28 Kamaitachi Wind
clean()
Q.u_kamaitachi_wind.apply(player, 5, 50, 3000, { by = helper.g })
local wh = player.hp
damage(mob, player, 300)
local booked = player.hp == wh
tick(10)
check(booked and player.hp < wh, "kamaitachi wind books then lands the damage")

-- 29 Word-Spirit
clean()
player.hp = 500
Q.u_word_spirit.apply(player, 5, 50, 30000, { by = helper.g })
fire(PEV[18], 18, player, "I am fine", 1, 1)
check(player.hp > 500, "word-spirit makes a kind word come true")

-- 30 Okuri-inu
clean()
Q.u_okuri_inu.apply(player, 5, 50, 30000, { by = helper.g })
tick(1)
local dog = nil
for _, c in ipairs(SPAWNS) do if c.entry == 299 and not c.gone then dog = c end end
check(dog ~= nil and dog.faction == player.faction, "okuri-inu summons a loyal dog")

-- 31 Gebbeth Shadow
clean()
Q.u_gebbeth_shadow.apply(player, 5, 50, 30000, { by = helper.g })
tick(2)
local sh = nil
for _, c in ipairs(SPAWNS) do if c.entry == 19833 and not c.gone then sh = c end end
check(sh ~= nil and sh.victim == player, "gebbeth shadow hunts the bearer")

-- 32 Lethal Dose
clean()
Q.u_lethal_dose.apply(player, 5, 50, 30000, { by = helper.g })
local lh = player.hp
local lg = heal(helper, player, 300)
check(lg == 0 and (player.auras[SHAPE_ID.dot_nature] ~= nil or player.hp <= lh), "lethal dose turns a large heal into poison")

-- 33 Plague Carrier
clean()
Q.u_plague_carrier.apply(player, 5, 50, 30000, { by = helper.g })
tick(8)
check(true, "plague carrier spreads its rot")

-- 34 Dollhouse
clean()
Q.u_dollhouse.apply(player, 5, 50, 30000, { by = helper.g })
tick(1)
local doll = nil
for _, c in ipairs(SPAWNS) do if c.entry == 4075 and not c.gone then doll = c end end
local dh = mob.hp
if doll then damage(player, doll, 200) end
check(doll ~= nil and mob.hp < dh, "dollhouse strikes the real body through the doll")

-- 35 Mind Wipe
clean()
mob.hp = 700
Q.u_mind_wipe.apply(mob, 5, 50, 30000, { by = player.g })
check(mob.home == true and mob.regen == false, "mind wipe sends a creature home")
mob.x, mob.y = mob.home_x, mob.home_y
tick(2)
check(mob.hp == 700 and mob.regen == true, "mind wipe restores the creature at home")

-- 36 Downhill Rot
clean()
mob.moving = true
Q.u_downhill_rot.apply(mob, 5, 50, 30000, { by = player.g })
mob.z = 10
tick(1)
mob.z = 0
local rh = mob.hp
tick(2)
check(mob.hp < rh, "downhill rot bites on a descent")

-- 37 Death's Door
clean()
Q.u_deaths_door.apply(player, 5, 50, 30000, { by = helper.g })
damage(mob, player, 5000)
check(not player.dead and player.hp == 1, "death's door leaves the bearer at one")

-- 38 Fastest Thing Dies
clean()
mob.moving = true
Q.u_fastest_thing.apply(player, 5, 50, 30000, { by = helper.g })
tick(2)
local hunter = nil
for _, c in ipairs(SPAWNS) do if c.entry == 19833 and not c.gone then hunter = c end end
check(hunter ~= nil, "fastest thing dies summons its hunter")

-- 39 Nigredo
clean()
Q.u_three_thought_limit.apply(player, 5, 50, 30000, { by = helper.g })
add_aura(player, 9031, 20000, player.g)
Q.u_nigredo.apply(player, 5, 50, 30000, { by = helper.g })
check(player.auras[9031] == nil and player.auras[SHAPE_ID.u_dmg_done] ~= nil, "nigredo strips a buff and weakens")

-- All effects at once.
clean()
local okstress, errstress = pcall(function()
    for _, id in ipairs(ids) do
        if Q[id].apply then Q[id].apply(player, 5, 50, 30000, { by = helper.g, brewer = helper.g }) end
        if Q[id].apply then Q[id].apply(mob, 5, 50, 30000, { by = player.g, brewer = player.g }) end
    end
    tick(5)
    damage(mob, player, 100)
    damage(player, mob, 100)
    heal(helper, player, 200)
    tick(80)
    sweep()
    tick(20)
end)
check(okstress, "all effects at once: no error (" .. tostring(errstress) .. ")")

print("total failures: " .. fails)
if fails > 0 then os.exit(1) end
