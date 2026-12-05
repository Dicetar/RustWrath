-- Mock harness for rustwrath_alchemy_w7_mind.lua (Lua 5.3 runner): strict ALE stubs.
local T = 100000
function GetCurrTime() return T end
function GetTimeDiff(t) return T - t end
local LOG = {}
function PrintInfo(s) print("INFO " .. s) end

local function rows(list)
    if #list == 0 then return nil end
    local i = 1
    return { GetUInt32 = function(_, c) assert(c == 0); return list[i] end, NextRow = function() i = i + 1; return i <= #list end }
end
function WorldDBQuery(sql)
    if sql:find("creature_template") then return rows({ 19833 }) end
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

local SPELLS = {
    [4540] = { pos = true, spec = 19, name = "Food" },
    [555] = { pos = true, spec = 0, name = "Fortitude" },
    [666] = { pos = false, spec = 0, name = "Curse" },
    [8690] = { pos = true, spec = 0, name = "Hearthstone" },
}
local SIM = {}
SIM.__index = function(_, k)
    local f = SIM[k]
    if f == nil then error("missing SpellInfo method " .. k, 2) end
    return f
end
SIM.IsPositive = function(s) return s.d.pos ~= false end
SIM.IsPassive = function(s) return false end
SIM.GetSpellSpecific = function(s) return s.d.spec or 0 end
SIM.GetName = function(s) return s.d.name or ("Spell" .. s.id) end
SIM.GetSchoolMask = function(s) return s.d.mask or 1 end
function GetSpellInfo(id)
    assert(type(id) == "number", "GetSpellInfo id")
    if id >= 858000 and id <= 859999 then return setmetatable({ id = id, d = { pos = true, spec = 0, mask = 1 } }, SIM) end
    if id == 2050 then return setmetatable({ id = id, d = { pos = true, spec = 0 } }, SIM) end
    local d = SPELLS[id]
    if not d then return nil end
    return setmetatable({ id = id, d = d }, SIM)
end

local Q, DMG, HEAL, SHAPE_ID, SHAPES = {}, {}, {}, {}, {}
local APPLIED, KNOCKS, CASTS = {}, {}, {}
RUSTWRATH_ALCHEMY_EFFECTS = {
    define = function(id, apply, ward) assert(not Q[id], "dup define " .. id); Q[id] = { apply = apply, ward = ward } end,
    shape = function(s)
        assert(s.id >= 859400 and s.id <= 859499, "id " .. tostring(s.id))
        assert(not SHAPE_ID[s.key], "dup key " .. s.key)
        for _, o in pairs(SHAPES) do assert(o.id ~= s.id, "dup id " .. s.id) end
        assert(s.display and s.display[1] and s.display[2], "display " .. s.key)
        assert(not s.display[1]:find("[:|;,\t]"), "display name with a separator: " .. s.display[1])
        SHAPE_ID[s.key] = s.id; SHAPES[s.key] = s
    end,
    on_damage = function(fn) table.insert(DMG, fn) end,
    on_heal = function(fn) table.insert(HEAL, fn) end,
    pct = function(s, per, cap) return math.min(cap or 80, s * per) end,
    SHAPE_ID = SHAPE_ID,
    NOT_LIVE = {},
    CLONE = { self_aura = 851500, dot = 854500, hot = 856000, nuke = 856500, heal = 857000 },
    knock = function(u, s, brew, shift, forward) assert(u and type(s) == "number"); table.insert(KNOCKS, { u = u, brew = brew, forward = forward }) end,
}
local E = RUSTWRATH_ALCHEMY_EFFECTS
E.apply = function(u, brew)
    assert(brew.effects and brew.ms and brew.ms > 0, "apply brew")
    for _, e in ipairs(brew.effects) do
        table.insert(APPLIED, { u = u, id = e.id, s = e.strength, brew = brew })
        local def = Q[e.id]
        if def and def.apply then def.apply(u, e.strength, e.strength * 100, brew.ms, brew) end
    end
    return {}
end
RUSTWRATH_ALCHEMY_DATA = { effects = {} }

local EVENTS, NEXT_EV = {}, 1
local MAP = {}
MAP.GetWorldObject = function(_, g) local u = UNITS[tonumber(g)]; if u and not rawget(u, "gone") then return u end end
MAP.GetHeight = function() return 0 end
MAP.IsDungeon = function() return false end
MAP.IsBattleground = function() return false end
MAP.IsArena = function() return false end
MAP.IsRaid = function() return false end
function GetMapById(id, inst) assert(type(id) == "number"); return MAP end

local M = {}
local PLAYER_ONLY = { GetSelection = 1, IsMoving = 1, IsFalling = 1, SendBroadcastMessage = 1, IsAlliance = 1,
    Yell = 1, Say = 1, GetNearestGameObject = 1 }
local CREATURE_ONLY = { IsDungeonBoss = 1, IsWorldBoss = 1, IsTrigger = 1, IsElite = 1, DespawnOrUnsummon = 1,
    GetCreatureType = 1, GetCreatureFamily = 1, AttackStart = 1 }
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
local function new_unit(t, x, y, faction, ctype)
    NEXT_G = NEXT_G + 1
    local u = setmetatable({ t = t, g = NEXT_G, hp = 1000, max = 1000, x = x or 0, y = y or 0, z = 0, o = 0,
        auras = {}, mana = 500, entry = t == 4 and 0 or 100, dead = false, faction = faction or 1,
        alliance = true, combat = true, display = 50, native = 50, ctype = ctype or 7, threat = {},
        class = 1, race = 1 }, UM)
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
        add_aura(u, id, ms, u.g, amount)
    end
    return true
end

local CASTSPELL = {}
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
function M.GetPhaseMask() return 1 end
function M.GetLevel(u) return 80 end
function M.GetRace(u) return u.race or 1 end
function M.GetClass(u) return u.class or 1 end
function M.RegisterEvent(u, fn, d, r) assert(type(d) == "number" and d >= 1 and math.floor(d) == d, "bad delay " .. tostring(d)); assert(type(r) == "number" and r >= 0 and math.floor(r) == r, "bad repeats " .. tostring(r)); local id = NEXT_EV; NEXT_EV = NEXT_EV + 1; EVENTS[id] = { u = u, fn = fn, reps = r == 0 and math.huge or r, due = T + d, d = d }; return id end
function M.RemoveEventById(u, id) EVENTS[id] = nil end
function M.GetHealth(u) return u.hp end
function M.GetMaxHealth(u) return u.max end
function M.SetHealth(u, h) assert(math.floor(h) == h and h >= 0); u.hp = math.min(u.max, h) end
function M.SetMaxHealth(u, h) assert(math.floor(h) == h and h >= 1); u.max = h; u.hp = math.min(u.hp, h) end
function M.SetLevel(u, l) assert(l >= 1); u.level = l end
function M.IsDead(u) return u.dead end
function M.IsAlive(u) return not u.dead end
function M.GetAura(u, id) assert(type(id) == "number", "GetAura id"); return u.auras[id] end
function M.HasAura(u, id) assert(type(id) == "number", "HasAura id"); return u.auras[id] ~= nil end
function M.RemoveAura(u, id) assert(type(id) == "number", "RemoveAura id"); local a = u.auras[id]; if a then u.auras[id] = nil; fire(hookset(u, 67, 8), 67, u, a, 1) end end
function M.CastCustomSpell(u, target, id, trig, a0, a1, a2)
    assert(target and trig == true and type(id) == "number")
    for _, a in ipairs({ a0, a1, a2 }) do assert(a == nil or (type(a) == "number" and math.floor(a) == a), "bp") end
    if not target.dead then add_aura(target, id, -1, u.g, a0) end
end
function M.CastSpell(u, target, id, trig)
    assert(type(id) == "number" and type(trig) == "boolean")
    assert(id < 858000 or id > 859999, "never casts an alchemy shape at another unit")
    table.insert(CASTSPELL, { u = u, t = target, id = id, trig = trig })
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
function M.DealDamage(u, t, n, dur, school)
    assert(math.floor(n) == n and n >= 0 and dur == false, "DealDamage args")
    assert(school == nil or (school >= 0 and school <= 6), "school")
    damage(u, t, n)
end
function M.DealHeal(u, t, spell, n) assert(type(spell) == "number" and math.floor(n) == n and n >= 0, "DealHeal args"); healf(u, t, n) end
function M.GetFaction(u) return u.faction end
function M.SetFaction(u, f) assert(type(f) == "number" and f >= 1); u.faction = f end
function M.SetFactionForRace(u, race) assert(type(race) == "number"); u.faction = u.alliance and 1 or 2 end
function M.IsAlliance(u) return u.alliance end
function M.IsMounted(u) return u.mounted or false end
function M.IsInCombat(u) return u.combat end
function M.IsRested(u) return u.rested or false end
function M.GetVictim(u) return u.victim end
function M.GetSelection(u) return u.selection end
function M.GetOwner(u) return u.owner end
function M.IsMoving(u) return u.moving or false end
function M.GetCreatureType(u) return u.ctype end
function M.GetCreatureFamily(u) return 0 end
function M.IsElite(u) return u.elite or false end
function M.AttackStop(u) u.victim = nil; u.attacked = false end
function M.Attack(u, t, melee) assert(t and t ~= u, "attack target"); u.victim = t; u.attacked = true; table.insert(LOG, "ATTACK " .. u.g .. "->" .. t.g); return true end
function M.MoveFollow(u, t, d, a) assert(t and type(d) == "number"); u.follow = t end
function M.MoveFleeing(u, t, ms) assert(t and type(ms) == "number"); u.fleeing = true end
function M.MoveRandom(u, r) assert(type(r) == "number"); u.random = true end
function M.MoveHome(u) u.home = true end
function M.MoveTo(u, id, x, y, z, gen) assert(type(id) == "number" and type(x) == "number" and type(gen) == "boolean"); u.moved = true end
function M.EmoteState(u, e) assert(type(e) == "number"); u.emote = e end
function M.SendUnitSay(u, s, lang) assert(type(s) == "string" and lang == 0); table.insert(LOG, "SAY " .. u.g .. " " .. s) end
function M.SendUnitYell(u, s, lang) assert(type(s) == "string" and lang == 0); table.insert(LOG, "YELL " .. u.g .. " " .. s) end
function M.Yell(u, s, lang) assert(type(s) == "string" and lang == 0); table.insert(LOG, "YELL " .. u.g .. " " .. s) end
function M.Say(u, s, lang) assert(type(s) == "string" and lang == 0); table.insert(LOG, "SAY " .. u.g .. " " .. s) end
function M.SendNotification(u, s) table.insert(LOG, "NOTE " .. tostring(s)) end
function M.SendAreaTriggerMessage(u, s) table.insert(LOG, "AT " .. tostring(s)) end
function M.GetNearestGameObject(u, r, entry, hostile) return nil end
function M.GetThreat(u, t) return (u.threat and u.threat[t.g]) or 0 end
function M.AddThreat(u, t, n, spell) assert(t and type(n) == "number"); u.threat = u.threat or {}; u.threat[t.g] = (u.threat[t.g] or 0) + n end
function M.ClearThreat(u, t) if u.threat then u.threat[t.g] = nil end end
function M.ClearThreatList(u) u.threat = {} end
function M.GetThreatList(u) local o = {}; for g in pairs(u.threat or {}) do o[#o + 1] = g end; return o end
function M.IsWithinLoS(u, o) assert(o and o.GetGUID); return true end
function M.IsInFront(u, o) assert(o and o.GetGUID); return true end
local SPAWNS = {}
function M.SpawnCreature(u, entry, x, y, z, o, ty, ms)
    assert(type(entry) == "number" and type(x) == "number" and type(z) == "number" and ty == 3 and ms > 0)
    local c = new_unit(3, x, y, u.faction, 1)
    c.entry = entry
    c.summon_spawn = true
    c.despawn_ms = ms
    table.insert(SPAWNS, c)
    return c
end
function M.DespawnOrUnsummon(u, ms) assert(u.t == 3); u.gone = true end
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

for k, id in pairs({ fear = 858037, dot_nature = 858002, nuke_frost = 858008, nuke_holy = 858010,
    speed = 858012, slow = 858013, melee_haste = 858014, hit_chance = 858038 }) do
    SHAPE_ID[k] = id
end
local path = (debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./")
    .. "../../../integrations/ale/rustwrath_alchemy_w7_mind.lua"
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
    end
end
local function sweep() T = T + 200000; tick(1); for _, fn in ipairs(LEV) do fn() end; fire(SEV[16], 16) end
local function emote(p, te, target) fire(PEV[24], 24, p, te, 0, target and target.g or 0); tick(1) end
local function chat(p, msg, kind)
    local a, b
    for _, fn in ipairs(PEV[18] or {}) do
        local x, y = fn(18, p, msg, kind or 1, 0)
        if x ~= nil then a = x end
        if y ~= nil then b = y end
    end
    tick(1)
    return a, b
end
local function cast_hook(p, id, target)
    local st = { cancelled = false }
    local spell = { GetEntry = function() return id end, GetPowerCost = function() return 0 end,
        GetTarget = function(self) if target then return target end return self end,
        Cancel = function() st.cancelled = true end }
    fire(PEV[5], 5, p, spell, true)
    return st.cancelled
end

local player = new_unit(4, 0, 0, 1); player.name = "Hero"
local helper = new_unit(4, 2, 0, 1); helper.name = "Brewer"
local mob = new_unit(3, 3, 0, 2, 7); mob.name = "Wolf"
local beast = new_unit(3, 4, 0, 2, 1); beast.name = "Boar"
local undead = new_unit(3, 5, 0, 2, 6); undead.name = "Ghoul"
local neutral = new_unit(3, 6, 1, 3, 1); neutral.name = "Vendor"
local enemy = new_unit(4, 7, 0, 5); enemy.alliance = false; enemy.name = "Horde"
local ALL = { player, helper, mob, beast, undead, neutral, enemy }

local function reset(u)
    u.auras, u.dead, u.hp, u.max, u.victim, u.selection, u.threat = {}, false, 1000, 1000, nil, nil, {}
    u.gone = nil
    u.attacked, u.follow, u.fleeing, u.random, u.home, u.moved, u.emote, u.moving = nil, nil, nil, nil, nil, nil, nil, nil
    u.faction = u.orig_faction or u.faction
    u.combat = true
    u.elite, u.vendor, u.questgiver, u.owner, u.boss, u.dboss = nil, nil, nil, nil, nil, nil
end
for _, u in ipairs(ALL) do u.orig_faction = u.faction end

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
                for _, u in ipairs(ALL) do reset(u) end
                PLAYERS_ONLINE[player.g] = true
                PLAYERS_ONLINE[helper.g] = true
                PLAYERS_ONLINE[enemy.g] = true
                mob.victim, player.victim, beast.victim, undead.victim = player, mob, player, player
                runs = runs + 1
                local ok, err = pcall(function()
                    local other = target == mob and player or mob
                    local brew = target == mob and { by = player.g, brewer = player.g } or { by = helper.g, brewer = helper.g }
                    add_aura(target, 4540, 20000, target.g)
                    add_aura(target, 555, 20000, helper.g)
                    fn(target, 5, 50, 30000, brew)
                    tick(2)
                    emote(target, 60, target)
                    emote(target, 77, target)
                    emote(target, 41, target)
                    emote(target, 21, target)
                    chat(target, "i'm fine", 1)
                    chat(target, "i fear it", 1)
                    chat(target, "please help me", 1)
                    tick(1)
                    cast_hook(target, 8690, nil)
                    add_aura(target, 666, 10000, other.g)
                    damage(other, target, 100)
                    damage(target, other, 100)
                    healf(helper, target, 300)
                    healf(target, helper, 300)
                    tick(8)
                    for aid = 859400, 859493 do
                        if target.auras[aid] then fire(hookset(target, 67, 8), 67, target, target.auras[aid], 2) end
                    end
                    tick(20)
                    damage(other, target, 5000)
                    tick(10)
                    target.dead, target.hp = false, 500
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
                tick(400); sweep()
            end
        end
    end
end
print(string.format("runs: %d, failures: %d, casts: %d, log lines: %d", runs, fails, #CASTS, #LOG))

-- Targeted checks --------------------------------------------------------------------------------
local function check(cond, what)
    if cond then print("ok   " .. what) else fails = fails + 1; print("FAIL " .. what) end
end
local function clean()
    tick(400); sweep()
    for _, u in ipairs(ALL) do reset(u) end
    player.x, player.y, helper.x, mob.x, beast.x, undead.x, neutral.x, enemy.x = 0, 0, 2, 3, 4, 5, 6, 7
    player.victim, mob.victim = mob, player
    player.mounted, player.form, player.display = nil, nil, 50
    APPLIED, KNOCKS, CASTSPELL = {}, {}, {}
end
local SID = SHAPE_ID

check(#RUSTWRATH_ALCHEMY_DATA.effects == 43, "43 effect rows added")
check(SHAPES.w7_forgotten_side and SHAPES.w7_forgotten_side.aura == 243, "forgotten side aura exists")
local bad = 0
for _, r in ipairs(RUSTWRATH_ALCHEMY_DATA.effects) do
    if #r.id > 32 or r.id:find("[:|;,\t]") or (r.effect or ""):find("[:|;,\t]") or (r.ward or ""):find("[:|;,\t]") then bad = bad + 1 end
end
check(bad == 0, "data ids and texts have no separators")

clean()
Q.garbled_tongue.apply(player, 5, 50, 30000, { by = helper.g })
local r1, r2 = chat(player, "hello world", 1)
check(r2 and r2 ~= "hello world", "garbled tongue rewrites the bearer's line")
clean()
Q.verse_tongue.apply(player, 5, 50, 30000, { by = helper.g })
local _, v = chat(player, "the quick brown fox jumps over", 1)
check(type(v) == "string" and v:find(" / ", 1, true), "verse tongue splits the line")
clean()
Q.wordless_shield.apply(player, 5, 50, 30000, { by = helper.g })
local allow = chat(player, "hello", 1)
check(allow == false, "wordless shield blocks the bearer's chat")

clean()
Q.word_spirit.apply(player, 5, 50, 30000, { by = helper.g })
player.hp = 500
chat(player, "i'm fine", 1); tick(2)
check(player.hp > 500, "word spirit heals on a claim of being fine")
clean()
Q.forbidden_words.apply(player, 5, 50, 30000, { by = helper.g })
local fw = player.auras[SID.w7_forbidden_mark]
player.hp = 500
chat(player, "brewer", 1); tick(2)
check(fw and player.hp < 500, "forbidden word hurts")

clean()
Q.deepest_fear.apply(player, 5, 50, 30000, { by = helper.g })
check(player.auras[SID.w7_deep_fear_root] ~= nil, "deepest fear roots")
chat(player, "I fear nothing", 1); tick(2)
check(player.auras[SID.w7_deep_fear_root] == nil, "saying a fear ends the hold")

clean()
Q.true_name_seal.apply(player, 5, 50, 30000, { by = helper.g })
player.hp = 20
local dealt = damage(mob, player, 100); tick(1)
check(dealt == 19 and not player.dead and player.hp == 1, "true-name seal prevents a lethal blow")
chat(helper, "hero", 1); tick(2)
check(true, "a nearby true name is spoken without error")

clean()
Q.yuki_onnas_secret.apply(player, 5, 50, 30000, { by = helper.g })
local before = mob.hp
chat(player, "hello", 1); tick(2)
check(mob.hp < before, "yuki-onna's secret bursts on speech")

clean()
Q.borrowed_allegiance.apply(player, 5, 50, 30000, { by = helper.g })
player.faction = 1
damage(player, mob, 50); tick(2)
check(player.faction == mob.faction, "borrowed allegiance takes the victim's faction")
tick(80); sweep()
check(player.faction == 1, "borrowed allegiance restores the player faction")

clean()
Q.forgotten_side.apply(mob, 5, 50, 30000, { by = player.g })
check(mob.faction == 35, "forgotten side makes a creature friendly")
tick(80); sweep()
check(mob.faction == mob.orig_faction, "forgotten side restores the creature faction")

clean()
Q.susto.apply(player, 5, 50, 30000, { by = helper.g })
local wisp
for _, u in ipairs(SPAWNS) do if u.entry == 19833 then wisp = u end end
check(wisp ~= nil, "susto spawns a wisp")
if wisp then wisp.x, wisp.y = player.x, player.y; tick(3) end
check(player.auras[SID.w7_listless_slow] == nil, "walking into the wisp ends susto")

clean()
Q.sanity_leak.apply(mob, 5, 50, 120000, { by = player.g })
player.hp = 1000
for i = 1, 12 do tick(12) end
check(player.auras[SID.w7_sanity_confuse] ~= nil, "sanity leak confuses a player at empty")

clean()
Q.beast_calling.apply(player, 5, 50, 30000, { by = helper.g })
tick(8)
check(beast.faction == player.faction, "beast calling turns a beast")
damage(player, beast, 10); tick(2)
check(beast.faction == beast.orig_faction, "harming a called beast breaks the call")

clean()
Q.paranoia.apply(player, 5, 50, 30000, { by = helper.g })
player.hp = 500
healf(helper, player, 300); tick(1)
check(player.hp == 800, "paranoia allows a same-side player's heal")
player.hp = 500
healf(enemy, player, 300); tick(1)
check(player.hp == 500, "paranoia blocks a hostile player's heal")

clean()
Q.comic_relief.apply(player, 5, 50, 30000, { by = helper.g })
emote(player, 60, nil)
local dealt = damage(mob, player, 300); tick(1)
check(dealt == 1, "comic relief turns a hit into slapstick")

clean()
Q.satire_blisters.apply(mob, 5, 50, 30000, { by = player.g })
mob.hp = 1000
emote(player, 77, mob); tick(2)
check(mob.hp < 1000, "satire blisters answer a hostile mocking emote")

clean()
Q.applause_power.apply(player, 5, 50, 30000, { by = helper.g })
emote(helper, 21, player); tick(2)
check(player.auras[SID.w7_applause_mark] ~= nil, "applause power takes a cheer")

clean()
Q.rage_meter.apply(player, 5, 50, 30000, { by = helper.g })
emote(helper, 77, player); tick(2)
local rage = player.auras[SID.w7_rage_mark]
check(rage and rage.stacks and rage.stacks >= 2, "rage meter takes a rude emote at the bearer")

clean()
Q.ravenous_hunger.ward(player, 5, 50, 30000, { by = helper.g })
add_aura(player, 4540, 10000, player.g)
player.hp = 500
healf(helper, player, 100); tick(1)
check(player.hp == 700, "feast doubles a heal while fed")

clean()
Q.guides_lantern.apply(player, 5, 50, 30000, { by = helper.g })
undead.hp = 50
local dealt = damage(player, undead, 100); tick(2)
check(dealt == 0 and undead.gone, "guide's lantern lays undead to rest")

clean()
Q.two_mouth_herb.apply(player, 5, 50, 30000, { by = helper.g })
local tm = nil
for _, st in pairs({}) do end
add_aura(player, 4540, 10000, player.g)
tick(8)
check(player.auras[SID.w7_two_mouth_sickness] ~= nil or player.auras[SID.w7_two_mouth_blessing] ~= nil,
    "two-mouth herb resolves a solo meal")

clean()
Q.recited_verse.apply(player, 5, 50, 30000, { by = helper.g })
mob.hp = 1000
chat(player, "a word of wind", 1); tick(2)
check(#KNOCKS > 0, "recited verse's wind knocks a foe back")

clean()
Q.muscle_mystery.apply(player, 5, 50, 30000, { by = helper.g })
player.moving = false
emote(player, 41, nil); tick(2)
check(player.auras[SID.w7_mystery_boon] ~= nil, "muscle mystery flexes into a boon")

clean()
Q.divine_punishment.apply(player, 5, 50, 30000, { by = helper.g })
mob.threat = { [player.g] = 100 }
tick(5)
check(mob.auras[SID.w7_divine_stun] ~= nil or mob.hp < 1000, "divine punishment stuns or strikes a hostile")

clean()
Q.haint_speaker.apply(player, 5, 50, 30000, { by = helper.g })
undead.victim = player
tick(8)
check(undead.fleeing or undead.victim ~= player, "haint-speaker turns undead away")

clean()
undead.faction = player.faction
undead.victim = nil
Q.haint_speaker.apply(player, 5, 50, 30000, { by = helper.g })
tick(8)
check(not undead.fleeing, "haint-speaker leaves friendly undead alone")

clean()
Q.spirit_bargain.apply(player, 5, 50, 30000, { by = helper.g })
local spirit
for _, u in ipairs(SPAWNS) do if u.entry == 19833 and not u.gone then spirit = u end end
check(spirit ~= nil, "spirit bargain summons a spirit")

clean()
Q.against_conscience.apply(player, 5, 50, 30000, { by = helper.g })
helper.selection = player
mob.victim = player
tick(8)
check(helper.auras[SID.w7_conscience_heal] ~= nil, "against conscience marks a targeter")
local det = player.auras[SID.w7_conscience_detaunt]
check(det ~= nil and tostring(det.caster) == tostring(mob.g), "against conscience casts detaunt with the creature as caster")
player.hp = 100
healf(helper, player, 100); tick(1)
check(player.hp == 100, "against conscience cancels a marked healer's heal")

clean()
Q.small_god.apply(player, 5, 50, 30000, { by = helper.g })
tick(8)
check(player.auras[SID.w7_attention_power] ~= nil, "small god counts attention")

clean()
Q.witnessed.apply(player, 5, 50, 30000, { by = helper.g })
tick(8)
check(player.auras[SID.w7_witnessed_down] ~= nil, "witnessed lowers damage")

-- Summons: capped per owner, bounded lifetime and dismissed on a reload ---------------------------
clean()
for _ = 1, 5 do Q.susto.apply(player, 5, 50, 30000, { by = helper.g }) end
local live, longest = 0, 0
for _, c in ipairs(SPAWNS) do
    if c.summon_spawn and not c.gone then
        live = live + 1
        longest = math.max(longest, c.despawn_ms or 0)
    end
end
check(live == 3, "summons are capped at three per owner (got " .. live .. ")")
check(longest <= 90000, "a summon lives at most 90 seconds (got " .. longest .. ")")

clean()
Q.susto.apply(player, 5, 50, 30000, { by = helper.g })
local wisp
for _, c in ipairs(SPAWNS) do
    if c.summon_spawn and not c.gone and c.entry == 19833 then wisp = c end
end
Q.forgotten_side.apply(mob, 5, 50, 30000, { by = player.g })
local turned = mob.faction == 35
fire(SEV[16], 16)
check(wisp ~= nil and wisp.gone and turned and mob.faction == mob.orig_faction,
    "a reload dismisses summons and restores factions")

-- Protected creatures: no faction turn, no forced attack, no lantern rest ------------------------
clean()
mob.elite = true
Q.forgotten_side.apply(mob, 5, 50, 30000, { by = player.g })
check(mob.faction == mob.orig_faction, "forgotten side skips an elite creature")
clean()
beast.elite = true
Q.beast_calling.apply(player, 5, 50, 30000, { by = helper.g })
tick(8)
check(beast.faction == beast.orig_faction, "beast calling skips a protected beast")
clean()
undead.elite = true
undead.hp = 50
local elite_dealt = damage(player, undead, 100)
tick(2)
check(elite_dealt == 100 and not undead.gone,
    "guide's lantern leaves an elite undead to normal damage")
clean()
undead.elite = true
undead.victim = player
Q.haint_speaker.apply(player, 5, 50, 30000, { by = helper.g })
tick(8)
check(not undead.fleeing, "haint-speaker leaves an elite undead alone")
clean()

local okstress, errstress = pcall(function()
    for _, id in ipairs(ids) do
        if Q[id].apply then Q[id].apply(player, 5, 50, 30000, { by = helper.g, brewer = helper.g }) end
        if Q[id].apply then Q[id].apply(mob, 5, 50, 30000, { by = player.g, brewer = player.g }) end
    end
    tick(5)
    chat(player, "i'm fine", 1)
    chat(player, "I fear this", 1)
    emote(player, 60, player)
    emote(helper, 21, player)
    damage(mob, player, 100)
    healf(helper, player, 100)
    tick(40)
    sweep()
    tick(20)
end)
check(okstress, "all effects at once: no error (" .. tostring(errstress) .. ")")
check(player.faction == player.orig_faction and mob.faction == mob.orig_faction, "all effects at once: factions restored")	

print("total failures: " .. fails)
local seen = {}
for _, c in ipairs(CASTS) do seen[c] = (seen[c] or 0) + 1 end
local ks = {}
for k, cnt in pairs(seen) do table.insert(ks, k .. ":" .. cnt) end
table.sort(ks)
print(table.concat(ks, " "))
