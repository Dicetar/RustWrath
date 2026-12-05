-- Mock harness for rustwrath_alchemy_w8_summons.lua (Lua 5.3 runner): strict ALE stubs.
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
    ["Timber Wolf"] = 299, ["Water Elemental"] = 510, ["Raging Water Elemental"] = 510,
    ["Spirit Wolf"] = 4000, ["Wolf Spirit"] = 4000, ["Ghost Wolf"] = 4000, Spider = 30,
    ["Giant Spider"] = 30, Tarantula = 30, Lasher = 100, ["Vine Lasher"] = 100,
    ["Thistle Lasher"] = 100, Rat = 4075, Rabbit = 4076, Squirrel = 4077 }
function WorldDBQuery(sql)
    if sql:find("creature_template") and sql:find("name IN") then
        local inner = sql:match("name IN %((.-)%)") or ""
        local list = {}
        for name in inner:gmatch("'([^']*)'") do
            if CREATURE_NAMES[name] then table.insert(list, CREATURE_NAMES[name]) end
        end
        return rows(list)
    end
    if sql:find("creature_template") and sql:find("type =") then return rows({ 1002 }) end
    if sql:find("creature_template") then return rows({ 1 }) end
    if sql:find("quest_template") then return nil end
    if sql:find("creature_onkill_reputation") then return nil end
    if sql:find("gameobject_template") and sql:find("displayId") then return rows({ 259 }) end
    if sql:find("gameobject_template") then return rows({ 0 }) end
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
SIM.IsPositive = function() return true end
SIM.IsPassive = function() return false end
SIM.GetSpellSpecific = function() return 0 end
SIM.GetName = function(s) return "Spell" .. s.id end
SIM.GetSchoolMask = function() return 1 end
function GetSpellInfo(id)
    assert(type(id) == "number", "GetSpellInfo id")
    if id >= 858000 and id <= 859999 then return setmetatable({ id = id }, SIM) end
    return nil
end

local Q, DMG, SHAPE_ID, SHAPES = {}, {}, {}, {}
local APPLIED, CASTS, SPAWNS, DOOR_USES = {}, {}, {}, {}
RUSTWRATH_ALCHEMY_EFFECTS = {
    define = function(id, apply, ward) assert(not Q[id], "dup define " .. id); Q[id] = { apply = apply, ward = ward } end,
    shape = function(s)
        assert(s.id >= 859700 and s.id <= 859799, "id " .. tostring(s.id))
        assert(not SHAPE_ID[s.key], "dup key " .. s.key)
        for _, o in pairs(SHAPES) do assert(o.id ~= s.id, "dup id " .. s.id) end
        assert(s.display and s.display[1] and s.display[2], "display " .. s.key)
        assert(not s.display[1]:find("[:|;,\t]"), "display name with a separator: " .. s.display[1])
        SHAPE_ID[s.key] = s.id; SHAPES[s.key] = s
    end,
    on_damage = function(fn) table.insert(DMG, fn) end,
    on_heal = function(fn) end,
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
local GOS = {}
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
    Yell = 1, Say = 1, GetPet = 1, IsRested = 1, IsInWater = 1, GetTeam = 1, IsPvPFlagged = 1, IsFFAPvP = 1,
    InBattleground = 1, InArena = 1, SetFactionForRace = 1 }
local CREATURE_ONLY = { IsDungeonBoss = 1, IsWorldBoss = 1, IsTrigger = 1, IsElite = 1, DespawnOrUnsummon = 1,
    GetCreatureFamily = 1, AttackStart = 1, SetLootMode = 1, SetDisableReputationGain = 1, GetLoot = 1,
    GetHomePosition = 1, SetRegeneratingHealth = 1, RemoveCorpse = 1 }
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
        auras = {}, entry = t == 4 and 0 or 100, dead = false, faction = faction or 1,
        alliance = true, display = 50, ctype = ctype or 7, threat = {}, scale = 1, stand = 0,
        level = 80, team = 1, zone = 0, byte2 = 0, flags = 0, casting = false }, UM)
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
        if key == "w8_kit_vigor" then
            -- SPELL_AURA_MOD_INCREASE_HEALTH: max health and health rise by the amount.
            u.max = u.max + amount; u.hp = u.hp + amount
        end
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
function M.GetPhaseMask() return 1 end
function M.GetLevel(u) return u.level or 80 end
function M.GetRace(u) return 1 end
function M.GetClass(u) return 1 end
function M.GetTeam(u) return u.team or 1 end
function M.RegisterEvent(u, fn, d, r) assert(type(d) == "number" and d >= 1 and math.floor(d) == d, "bad delay " .. tostring(d)); assert(type(r) == "number" and r >= 0 and math.floor(r) == r, "bad repeats " .. tostring(r)); local id = NEXT_EV; NEXT_EV = NEXT_EV + 1; EVENTS[id] = { u = u, fn = fn, reps = r == 0 and math.huge or r, due = T + d, d = d }; return id end
function M.RemoveEventById(u, id) EVENTS[id] = nil end
function M.GetHealth(u) return u.hp end
function M.GetMaxHealth(u) return u.max end
function M.GetHealthPct(u) return u.hp * 100 / u.max end
function M.GetStat(u, s) assert(s >= 0 and s <= 4); return u.t == 4 and (u.stat or 1200) or 0 end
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
function M.CastSpell(u, target, id, trig)
    assert(type(id) == "number" and type(trig) == "boolean")
    assert(id < 858000 or id > 859999, "never casts an alchemy shape at another unit")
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
function M.GetGameObjectsInRange(u, r, entry, hostility)
    assert(type(r) == "number" and type(entry) == "number" and hostility, "GetGameObjectsInRange args")
    local o = {}
    for _, go in ipairs(GOS) do if dist(u, go) <= r then table.insert(o, go) end end
    return o
end
function M.GetEntry(u) return u.entry end
function M.IsTrigger(u) return u.entry == 12999 end
function M.SendBroadcastMessage(u, s) assert(type(s) == "string"); table.insert(LOG, "MSG " .. u.g .. " " .. s) end
function M.GetName(u) return u.name or ("Unit" .. u.g) end
function M.IsWorldBoss(u) return u.boss or false end
function M.IsDungeonBoss(u) return u.dboss or false end
function M.GetDistance(u, o, y, z) if type(o) == "number" then assert(y and z); return math.sqrt((u.x - o) ^ 2 + (u.y - y) ^ 2) end return dist(u, o) end
function M.DealDamage(u, t, n, dur, school) assert(math.floor(n) == n and n >= 0 and dur == false); assert(school == nil or (school >= 0 and school <= 6)); damage(u, t, n) end
function M.DealHeal(u, t, spell, n) assert(type(spell) == "number" and math.floor(n) == n and n >= 0); t.hp = math.min(t.max, t.hp + n) end
function M.GetFaction(u) return u.faction end
function M.SetFaction(u, f) assert(type(f) == "number" and f >= 1); u.faction = f end
function M.SetFactionForRace(u, race) assert(type(race) == "number"); u.faction = 1 end
function M.IsMounted(u) return u.mounted or false end
function M.IsInCombat(u) return true end
function M.IsRested(u) return u.rested or false end
function M.GetVictim(u) return u.victim end
function M.GetSelection(u) return u.selection end
function M.GetOwner(u) return u.owner end
function M.IsMoving(u) return u.moving or false end
function M.IsFalling(u) return u.falling or false end
function M.IsInWater(u) return u.inwater or false end
function M.IsUnderWater(u) return u.underwater or false end
function M.GetCreatureType(u) return u.ctype or 0 end
function M.GetCreatureFamily(u) return 0 end
function M.IsElite(u) return u.elite or false end
function M.IsPvPFlagged(u) return u.pvp or false end
function M.IsFFAPvP(u) return u.ffa or false end
function M.InBattleground(u) return u.bg or false end
function M.InArena(u) return u.arena or false end
function M.GetByteValue(u, idx, off) assert(idx == 122 and off == 1); return u.byte2 or 0 end
function M.HasFlag(u, idx, bit) assert(idx == 150); return ((u.flags or 0) / bit) % 2 >= 1 end
function M.GetZoneId(u) return u.zone or 0 end
function M.GetStandState(u) return u.stand or 0 end
function M.IsCasting(u) return u.casting or false end
function M.InterruptSpell(u, kind) u.casting = false; u.interrupted = true end
function M.AttackStop(u) u.victim = nil; u.attacked = false end
function M.Attack(u, t, melee) assert(t and t ~= u, "attack target"); u.victim = t; u.attacked = true; table.insert(LOG, "ATTACK " .. u.g .. "->" .. t.g); return true end
function M.AttackStart(u, t) assert(t and t ~= u, "attack target"); u.victim = t; u.attacked = true; table.insert(LOG, "ATTACK " .. u.g .. "->" .. t.g) end
function M.MoveFollow(u, t, d, a) assert(t and type(d) == "number"); u.follow = t end
function M.MoveChase(u, t, d, a) assert(t and type(d) == "number"); u.chase = t end
function M.MoveFleeing(u, t, ms) assert(t and type(ms) == "number"); u.fleeing = true end
function M.MoveRandom(u, r) assert(type(r) == "number"); u.random = true end
function M.MoveHome(u) u.home = true end
function M.MoveTo(u, id, x, y, z, gen) assert(type(id) == "number" and type(x) == "number" and type(gen) == "boolean"); u.moved = true end
function M.EmoteState(u, e) assert(type(e) == "number"); u.emote = e end
function M.SendUnitSay(u, s, lang) assert(type(s) == "string" and lang == 0); table.insert(LOG, "SAY " .. u.g .. " " .. s) end
function M.SendUnitYell(u, s, lang) assert(type(s) == "string" and lang == 0); table.insert(LOG, "YELL " .. u.g .. " " .. s) end
function M.Yell(u, s, lang) assert(type(s) == "string" and lang == 0) end
function M.Say(u, s, lang) assert(type(s) == "string" and lang == 0) end
function M.SendNotification(u, s) table.insert(LOG, "NOTE " .. tostring(s)) end
function M.SendAreaTriggerMessage(u, s) table.insert(LOG, "AT " .. tostring(s)) end
function M.GetAttackers(u) return u.attackers or {} end
function M.HasUnitState(u, s) assert(type(s) == "number"); return u.states and (u.states[s] == true) or false end
function M.GetThreat(u, t) return (u.threat and u.threat[t.g]) or 0 end
function M.AddThreat(u, t, n, spell) assert(t and type(n) == "number"); u.threat = u.threat or {}; u.threat[t.g] = (u.threat[t.g] or 0) + n end
function M.ClearThreat(u, t) if u.threat then u.threat[t.g] = nil end end
function M.ClearThreatList(u) u.threat = {} end
function M.GetThreatList(u) local o = {}; for g in pairs(u.threat or {}) do o[#o + 1] = g end; return o end
function M.IsWithinLoS(u, o) assert(o and o.GetGUID); return true end
function M.IsInFront(u, o) assert(o and o.GetGUID); return true end
function M.GetRelativePoint(u, d, a)
    assert(type(d) == "number" and type(a) == "number")
    return u.x + math.cos(a) * d, u.y + math.sin(a) * d, u.z
end
function M.GetScale(u) return u.scale or 1 end
function M.SetScale(u, s) assert(type(s) == "number" and s > 0); u.scale = s end
function M.GetDisplayId(u) return u.display or 50 end
function M.SetDisplayId(u, d) assert(type(d) == "number"); u.display = d end
function M.GetNativeDisplayId(u) return 50 end
function M.SetSpeedRate(u, t, r) assert(type(t) == "number" and type(r) == "number" and r > 0); u.speed = r end
function M.GetPet(u) return u.pet end
function M.SetLootMode(u, m) u.lootmode = m end
function M.SetDisableReputationGain(u, b) u.norep = b end
function M.GetLoot(u) return u.loot end
function M.GetHomePosition(u) return u.x, u.y, u.z, 0 end
function M.RemoveCorpse(u) u.corpse_removed = true end
local function new_loot()
    local l = { cleared = false, money = 0 }
    function l.Clear() l.cleared = true end
    function l.SetMoney(n) l.money = n end
    return l
end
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
    local c = new_spawn(entry, x, y, u.faction)
    return c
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

for k, id in pairs({ nuke_fire = 858006, nuke_frost = 858008, nuke_nature = 858009, nuke_shadow = 858010,
    nuke_holy = 858011, heal = 858012, immune_root = 858048, immune_snare = 858053, dot_nature = 858002 }) do
    SHAPE_ID[k] = id
end
local player = new_unit(4, 0, 0, 1); player.name = "Hero"
local pre_leftover = new_spawn(19833, 1, 1, 14)
add_aura(pre_leftover, 859731, 60000, pre_leftover.g)
local path = (debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./")
    .. "../../../integrations/ale/rustwrath_alchemy_w8_summons.lua"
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
    T = T + 200000
    tick(1)
    for _, fn in ipairs(LEV) do fn() end
    fire(SEV[16], 16)
end

local helper = new_unit(4, 2, 0, 1); helper.name = "Brewer"
local mob = new_unit(3, 3, 0, 2, 7); mob.name = "Wolf"
local beast = new_unit(3, 4, 0, 2, 1); beast.name = "Boar"
local undead = new_unit(3, 5, 0, 2, 6); undead.name = "Ghoul"
local neutral = new_unit(3, 6, 1, 3, 1); neutral.name = "Vendor"
local enemy = new_unit(4, 7, 0, 5); enemy.team = 2; enemy.name = "Horde"
local kin = new_unit(3, 1, 0, 1, 7); kin.name = "Kin"
local ALL = { player, helper, mob, beast, undead, neutral, enemy, kin }

local function reset(u)
    u.auras, u.dead, u.hp, u.max, u.victim, u.selection, u.threat = {}, false, 1000, 1000, nil, nil, {}
    u.gone = nil
    u.attacked, u.follow, u.chase, u.fleeing, u.random, u.home, u.moved, u.emote, u.moving = nil, nil, nil, nil, nil, nil, nil, nil, nil
    u.faction = u.orig_faction or u.faction
    u.scale, u.display, u.stand, u.casting, u.interrupted = 1, 50, 0, false, nil
    u.inwater, u.underwater, u.falling, u.rested, u.pvp, u.ffa, u.bg, u.arena = nil, nil, nil, nil, nil, nil, nil, nil
    u.pet, u.owner, u.lootmode, u.norep, u.loot = nil, nil, nil, nil, nil
end
for _, u in ipairs(ALL) do u.orig_faction = u.faction end

local function clean()
    tick(400); sweep()
    for _, u in ipairs(ALL) do reset(u) end
    player.x, player.y, helper.x, helper.y, mob.x, mob.y = 0, 0, 2, 0, 3, 0
    beast.x, undead.x, neutral.x, enemy.x, kin.x = 4, 5, 6, 7, 1
    player.victim, mob.victim = mob, player
    SPAWNS, GOS, CASTS, DOOR_USES = {}, {}, {}, {}
end

local function find_spawn(entry)
    for _, c in ipairs(SPAWNS) do
        if c.entry == entry and not c.gone and not c.dead then return c end
    end
end
local function count_spawns(entry)
    local n = 0
    for _, c in ipairs(SPAWNS) do
        if c.entry == entry and not c.gone and not c.dead then n = n + 1 end
    end
    return n
end
local function live_spawns()
    local n = 0
    for _, c in ipairs(SPAWNS) do
        if not c.gone and not c.dead then n = n + 1 end
    end
    return n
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
                for _, u in ipairs(ALL) do reset(u) end
                SPAWNS = {}
                runs = runs + 1
                local ok, err = pcall(function()
                    local other = target == mob and player or mob
                    local brew = target == mob and { by = player.g, brewer = player.g } or { by = helper.g, brewer = helper.g }
                    add_aura(target, 555, 20000, target.g)
                    fn(target, 5, 50, 30000, brew)
                    tick(2)
                    damage(other, target, 100)
                    damage(target, other, 100)
                    tick(20)
                    for aid = 859700, 859799 do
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
print(string.format("runs: %d, failures: %d, casts: %d", runs, fails, #CASTS))

-- Targeted checks --------------------------------------------------------------------------------
local function check(cond, what)
    if cond then print("ok   " .. what) else fails = fails + 1; print("FAIL " .. what) end
end
local SID = SHAPE_ID

check(#RUSTWRATH_ALCHEMY_DATA.effects == 31, "31 effect rows added")
check(#ids == 31, "31 effects defined")
local bad = 0
for _, r in ipairs(RUSTWRATH_ALCHEMY_DATA.effects) do
    if #r.id > 32 or r.id:find("[:|;,\t]") or (r.effect or ""):find("[:|;,\t]") or (r.ward or ""):find("[:|;,\t]") then
        bad = bad + 1
    end
end
check(bad == 0, "data ids and texts have no separators")
local badshape = 0
for _, s in pairs(SHAPES) do
    if s.id < 859700 or s.id > 859799 then badshape = badshape + 1 end
end
check(badshape == 0, "every shape is in 859700-859799")
check(SHAPES.w8_summon_mark ~= nil and SHAPES.w8_mark_follower ~= nil, "marker shapes exist")

-- K1
clean()
Q.unavoidable_follower.apply(player, 5, 50, 30000, { by = helper.g })
tick(2)
local walker = find_spawn(19833)
check(walker ~= nil and walker.faction == 14, "unavoidable follower spawns a hostile walker")
check(walker and walker.auras[SID.w8_invis] ~= nil, "the walker is unseen")
tick(100)
check(live_spawns() == 0, "the walker despawns at the end")

clean()
Q.unavoidable_follower.ward(player, 5, 50, 30000, { by = helper.g })
tick(1)
local before = player.hp
local dealt = damage(mob, player, 100)
check(dealt == 0 and player.hp == before, "shepherd takes one blow for the bearer")

-- K2
clean()
Q.highway_hunter.apply(player, 5, 50, 30000, { by = helper.g })
tick(1)
local hunter = find_spawn(299)
check(hunter ~= nil and hunter.faction == 14 and hunter.speed == 1.15, "highway hunter spawns at a fixed speed")

clean()
Q.highway_hunter.ward(player, 5, 50, 30000, { by = helper.g })
tick(1)
damage(mob, player, 50)
tick(3)
hunter = find_spawn(299)
check(hunter ~= nil and hunter.victim == mob, "hound for hire chases the last attacker")

-- K3
clean()
Q.lingering_watcher.apply(player, 5, 50, 30000, { by = helper.g })
tick(20)
local ghost = find_spawn(19833)
check(ghost ~= nil and ghost.auras[SID.w8_immune_all] ~= nil and ghost.speed == 0.7,
    "lingering watcher rises slow and unkillable")

-- K4
clean()
Q.hound_howl.apply(player, 5, 50, 30000, { by = helper.g })
tick(14)
local n = count_spawns(19833)
check(n >= 1 and n <= 3, "hound howl summons one or two bounded hounds")
tick(60)
check(count_spawns(19833) == 0, "hounds are gone at the end")

clean()
Q.hound_howl.ward(player, 5, 50, 30000, { by = helper.g })
tick(14)
local pack = find_spawn(19833)
check(pack ~= nil and pack.faction == player.faction, "pack scent makes the hounds packmates")

-- K5
clean()
Q.glimmer.apply(player, 5, 50, 30000, { by = helper.g })
tick(1)
check(player.auras[SID.w8_spell_power] ~= nil and player.auras[SID.w8_spell_crit] ~= nil, "glimmer buffs magic")
tick(22)
check(count_spawns(19833) >= 1, "glimmer draws hunters")

clean()
Q.glimmer.ward(player, 5, 50, 30000, { by = helper.g })
tick(22)
local lost = find_spawn(19833)
check(lost ~= nil and lost.random == true, "dim mind hunters lose the trail")

-- K6
clean()
Q.kinslayers_pursuit.apply(player, 5, 50, 30000, { by = helper.g })
fire(PEV[7], 7, player, kin)
tick(1)
check(count_spawns(299) >= 1, "kinslayer's pursuit calls pursuers")
check(player.auras[SID.w8_dmg_taken] ~= nil, "pursuit raises the damage the bearer takes")

-- K7
clean()
local killer = new_unit(3, 1, 0, 2, 3); killer.name = "Ghoul"; killer.display = 999
killer.orig_faction = 2; table.insert(ALL, killer)
fire(PEV[8], 8, killer, player)
Q.scream_made_flesh.apply(player, 5, 50, 30000, { by = helper.g })
tick(2)
local shade = find_spawn(19833)
check(shade ~= nil and shade.display == 999, "scream made flesh wears the killer's display")

clean()
fire(PEV[8], 8, killer, player)
Q.scream_made_flesh.ward(player, 5, 50, 30000, { by = helper.g })
local bonus = damage(player, killer, 100)
check(bonus == 150, "faced it adds ten percent per strength against that type")

-- K8
clean()
local victim1 = new_unit(3, 1, 0, 2); victim1.entry = 100; victim1.orig_faction = 2; table.insert(ALL, victim1)
fire(PEV[7], 7, player, victim1)
Q.haunting_guilt.apply(player, 5, 50, 30000, { by = helper.g })
tick(2)
check(count_spawns(100) >= 1, "haunting guilt raises recent kills")

clean()
Q.haunting_guilt.ward(player, 5, 50, 30000, { by = helper.g })
tick(1)
local soaked = damage(mob, player, 100)
check(soaked == 50, "grave wall soaks half the hit")

clean()
local petkill = new_unit(3, 1, 0, 2); petkill.entry = 100; petkill.orig_faction = 2
table.insert(ALL, petkill)
fire(PEV[58], 58, player, petkill)
Q.haunting_guilt.apply(player, 5, 50, 30000, { by = helper.g })
tick(2)
check(count_spawns(100) >= 1, "a pet kill counts as the owner's kill")

-- K11
clean()
Q.lake_follower.apply(player, 5, 50, 30000, { by = helper.g })
tick(1)
check(find_spawn(510) ~= nil, "lake follower spawns a watery double")
player.inwater = true
tick(3)
check(find_spawn(510) == nil, "water ends the lake follower")

-- K12
clean()
Q.okuri_inu.apply(player, 5, 50, 30000, { by = helper.g })
tick(1)
local dog = find_spawn(299)
check(dog ~= nil and dog.faction == player.faction, "okuri-inu guards the bearer")
E.cast(player, "w8_stun", 0, 2000)
tick(2)
check(dog.faction == 14 and dog.victim == player, "okuri-inu turns on a stumble")

-- Summon kit: stats from the summoner and the tier, and skills.
player.max, player.hp = 25000, 25000
local function kit_of(c)
    local function amt(k) local a = c and c.auras[SID[k]]; return a and a.amount or 0 end
    return { might = amt("w8_kit_might"), hide = amt("w8_kit_hide"), max = c and c.max or 0 }
end
clean(); player.max, player.hp = 25000, 25000
Q.okuri_inu.apply(player, 9, 50, 30000, { by = helper.g })
tick(1)
local k9 = kit_of(find_spawn(299))
clean(); player.max, player.hp = 25000, 25000
Q.okuri_inu.apply(player, 1.5, 50, 30000, { by = helper.g })
tick(1)
local k1 = kit_of(find_spawn(299))
print(string.format("kit T5 hit %d hp %d armor %d / T1 hit %d hp %d armor %d", k9.might, k9.max, k9.hide,
    k1.might, k1.max, k1.hide))
check(k1.might > 0 and k9.might > k1.might, "a tier 5 summon hits harder than a tier 1 summon")
check(k9.max > k1.max and k1.max >= 1000, "summon health scales from the summoner and the tier")
check(k1.hide > 0 and k9.hide > k1.hide, "summon armour scales with the tier")
clean(); player.max, player.hp = 25000, 25000
Q.hound_howl.apply(player, 5, 50, 60000, { by = helper.g })
tick(14)
local foe_hound = find_spawn(19833)
local kf = kit_of(foe_hound)
clean(); player.max, player.hp = 25000, 25000
Q.hound_howl.ward(player, 5, 50, 60000, { by = helper.g })
tick(14)
local ka = kit_of(find_spawn(19833))
print("hounds", kf.might, ka.might, kf.max, ka.max)
check(kf.might > 0 and kf.might < ka.might, "a curse's hounds are weaker than allied packmates")
clean(); player.max, player.hp = 25000, 25000
Q.okuri_inu.apply(player, 5, 50, 30000, { by = helper.g })
tick(1)
local kdog = find_spawn(299)
local mob_hp = mob.hp
player.victim = mob
kdog.victim = mob; kdog.x, kdog.y = 3, 1
tick(12)
local bit_ = false
for _, k in ipairs(CASTS) do if k == "w8_nuke_physical" then bit_ = true end end
print("bite", bit_, mob.hp, mob_hp, kdog.victim == mob, mob.dead)
check(bit_ and mob.hp < mob_hp, "an allied wolf bites its owner's foe")
player.max, player.hp = 1000, 1000
player.victim = nil

-- K13
clean()
Q.nahual_bond.apply(player, 5, 50, 30000, { by = helper.g })
tick(1)
local animal = find_spawn(4000) or find_spawn(299)
check(animal ~= nil and player.auras[SID.w8_split] ~= nil, "nahual bond splits damage with the animal")
player.hp = 1000
animal.dead, animal.hp = true, 0
tick(2)
check(player.hp < 1000, "the animal's death is felt at once")

-- K14
clean()
Q.tsukumogami.apply(player, 5, 50, 30000, { by = helper.g })
tick(1)
check(player.auras[SID.w8_disarm] ~= nil, "tsukumogami leaves the bearer unarmed")
check(find_spawn(19833) ~= nil, "the weapon spirit fights beside the bearer")
-- A cloud that catches the spirit must not make it call a spirit of its own (that chained).
local spirit = find_spawn(19833)
local before = #SPAWNS
Q.tsukumogami.apply(spirit, 5, 50, 30000, { by = player.g })
tick(1)
check(#SPAWNS == before, "a summon caught by a summoning effect calls no summon of its own")

-- K27
clean()
local other = new_unit(3, 4, 0, 2); other.entry = 100; other.orig_faction = 2; table.insert(ALL, other)
Q.fusion.apply(mob, 5, 50, 30000, { by = player.g })
check(mob.auras[SID.w8_max_health] ~= nil and mob.auras[SID.w8_scale] ~= nil
    and mob.auras[SID.w8_dmg_done] ~= nil, "fusion pools health and grows the body")

-- K30
clean()
Q.gum_doll.apply(player, 5, 50, 30000, { by = helper.g })
tick(1)
local doll = find_spawn(4075)
check(doll ~= nil and doll.scale == 0.5, "gum doll spawns a small decoy")
damage(mob, doll, 10)
check(mob.auras[SID.w8_slow] ~= nil, "first blow slows the attacker")
damage(mob, doll, 10)
check(mob.auras[SID.w8_root] ~= nil, "second blow roots the attacker")
damage(mob, doll, 10)
check(mob.auras[SID.w8_disarm] ~= nil, "third blow disarms the attacker")

-- K32
clean()
Q.mimic_shell.apply(player, 5, 50, 30000, { by = helper.g })
tick(1)
local decoy = find_spawn(1) or find_spawn(4075)
check(decoy ~= nil, "mimic shell hides behind a decoy")
local hp = mob.hp
damage(mob, decoy, 10)
check(mob.hp < hp and mob.auras[SID.w8_root] ~= nil, "the chest bites and holds the striker")

-- K33
clean()
Q.tethered_ghost.apply(player, 5, 50, 30000, { by = helper.g })
tick(14)
check(player.auras[SID.w8_magnet] ~= nil, "the ghost swallows a spell for the bearer")

-- K34
clean()
Q.phone_demon.apply(player, 5, 50, 30000, { by = helper.g })
tick(1)
damage(mob, player, 10)
tick(2)
check(player.auras[SID.w8_mark_phone] == nil and mob.auras[SID.w8_mark_phone] ~= nil,
    "a blow gives the blade spirit to the striker")

-- K35
clean()
local fallen = new_unit(3, 2, 0, 2); fallen.entry = 100; fallen.orig_faction = 2; table.insert(ALL, fallen)
fire(CEV[10], 10, fallen, player)
Q.ritual_echo.apply(player, 5, 50, 30000, { by = helper.g })
fire(PEV[7], 7, player, fallen)
tick(1)
check(find_spawn(100) ~= nil, "ritual echo raises the slain")

-- K36
clean()
local fallen2 = new_unit(3, 2, 0, 2); fallen2.entry = 100; fallen2.orig_faction = 2; table.insert(ALL, fallen2)
Q.echo_in_the_well.apply(player, 5, 50, 30000, { by = helper.g })
fire(PEV[7], 7, player, fallen2)
tick(1)
local echo = find_spawn(100)
check(echo ~= nil and echo.faction == player.faction, "echo in the well returns an ally")
if echo then
    echo.x = 100
    tick(3)
    check(echo.moved == true, "the echo cannot leave its well")
end

-- K37
clean()
Q.arise_chances.apply(player, 5, 50, 30000, { by = helper.g })
local rose = false
for i = 1, 20 do
    local d = new_unit(3, 2, 0, 2); d.entry = 100; d.orig_faction = 2; table.insert(ALL, d)
    fire(PEV[7], 7, player, d)
    tick(1)
    if find_spawn(100) then rose = true end
end
check(rose, "arise chances raises at least one servant in twenty kills")

-- K38
clean()
GOS = { { x = player.x + 3, y = player.y, GetEntry = function() return 5000 end,
    UseDoorOrButton = function() table.insert(DOOR_USES, 5000) end } }
Q.laborers_mask.apply(player, 5, 50, 30000, { by = helper.g })
tick(12)
check(#DOOR_USES > 0, "the laborer opens a door near the bearer")

-- K39
clean()
local corpse = new_unit(3, 1, 0, 2); corpse.entry = 100; corpse.dead = true; corpse.orig_faction = 2
table.insert(ALL, corpse)
Q.moulage_return.apply(player, 5, 50, 30000, { by = helper.g })
tick(12)
local hollow = find_spawn(100)
check(hollow ~= nil and hollow.moved == true, "a hollow copy walks home")
if hollow then
    hollow.x, hollow.y = mob.x, mob.y
    tick(3)
    check(mob.auras[SID.w8_slow] ~= nil, "the hollow copy slows whoever comes near")
end

-- K45
clean()
local corpse2 = new_unit(3, 1, 0, 2); corpse2.entry = 100; corpse2.dead = true; corpse2.orig_faction = 2
table.insert(ALL, corpse2)
Q.brood_host.apply(player, 5, 50, 30000, { by = helper.g })
tick(12)
local spiders = count_spawns(30)
check(spiders >= 1 and spiders <= 6, "brood host hatches bounded spiders")
check(spiders > 0 and find_spawn(30).faction == player.faction, "the spiders are allied")

-- K46
clean()
Q.parasite_brood.apply(player, 5, 50, 5000, { by = helper.g })
check(player.auras[SID.w8_armor] ~= nil, "parasite brood thickens the hide")
tick(12)
local larvae = find_spawn(30)
check(larvae ~= nil and larvae.faction == 14, "hostile larvae burst out at the end")

clean()
Q.parasite_brood.ward(player, 5, 50, 5000, { by = helper.g })
tick(12)
larvae = find_spawn(30)
check(larvae ~= nil and larvae.faction == player.faction, "friendly hatch larvae are loyal")

-- K47
clean()
Q.thornbloom.apply(player, 5, 50, 30000, { by = helper.g })
tick(10)
local plant = find_spawn(100)
check(plant ~= nil and plant.victim ~= nil, "thornbloom grows a plant that fights a foe")

-- K48
clean()
Q.leaking_nightmare.apply(player, 5, 50, 30000, { by = helper.g })
player.stand = 1
tick(6)
check(count_spawns(19833) >= 1, "leaking nightmare spawns phantoms while resting")

-- K49
clean()
local named = new_unit(3, 1, 0, 2); named.entry = 100; named.name = "Brightfang"; named.orig_faction = 2
table.insert(ALL, named)
player.selection = named
Q.naming_bond.apply(player, 5, 50, 30000, { by = helper.g })
fire(PEV[18], 18, player, "I name you Brightfang")
check(named.auras[SID.w8_scale] ~= nil and named.auras[SID.w8_dmg_done] ~= nil,
    "the named creature grows and hits harder")
fire(PEV[7], 7, player, named)
check(player.auras[SID.w8_stun] ~= nil, "the namer is stunned when the named one dies")

-- K50
clean()
local pet = new_unit(3, 1, 0, 1); pet.entry = 100; pet.owner = player; pet.orig_faction = 1
table.insert(ALL, pet)
player.pet = pet
Q.sealed_flask.apply(player, 5, 50, 5000, { by = helper.g })
check(pet.auras[SID.w8_unattackable] ~= nil and pet.auras[SID.w8_pacify] ~= nil, "the pet is sealed away")
tick(12)
local uncorked = nil
for _, c in ipairs(SPAWNS) do
    if c.entry == 100 and not c.gone then uncorked = c end
end
check(uncorked ~= nil and uncorked.faction == helper.faction, "the flask is uncorked for the brewer")

-- K51
clean()
player.victim = mob
mob.hp = 1000
Q.chattering_ancients.apply(player, 5, 50, 120000, { by = helper.g })
tick(18)
check(mob.hp < 1000, "the ancients cast for the bearer")
local oldrandom = math.random
math.random = function(a, b) if a then return a end return 0.1 end
player.casting = true
local broke = false
for i = 1, 60 do
    player.casting = true
    tick(2)
    if player.interrupted then broke = true end
end
math.random = oldrandom
check(broke, "the ancients argue and break a cast")

-- K52
clean()
Q.inner_voice.apply(player, 5, 50, 30000, { by = helper.g })
tick(32)
local said = false
for _, line in ipairs(LOG) do if line:find("voice", 1, true) then said = true end end
check(said, "inner voice whispers a hint")

-- K53
clean()
Q.mothers_hair.apply(player, 5, 50, 30000, { by = helper.g })
damage(mob, player, 10)
tick(1)
check(mob.auras[SID.w8_root] ~= nil, "mother's hair wraps the attacker")

-- Caps and cleanup
clean()
Q.hound_howl.apply(player, 5, 50, 60000, { by = helper.g })
for _ = 1, 14 do tick(7) end
local mine = 0
for _, c in ipairs(SPAWNS) do
    if not c.gone and not c.dead and c.summon_spawn and c.faction == 14 then mine = mine + 1 end
end
check(mine <= 3, "at most three summons per owner")

clean()
Q.hound_howl.apply(player, 5, 50, 60000, { by = helper.g })
tick(14)
check(live_spawns() > 0, "hounds exist before logout")
fire(PEV[4], 4, player)
check(live_spawns() == 0, "logout dismisses the owner's summons")

clean()
Q.hound_howl.apply(player, 5, 50, 60000, { by = helper.g })
tick(14)
damage(mob, player, 100000)
fire(PEV[8], 8, mob, player)
check(player.dead and live_spawns() == 0, "death dismisses the owner's summons")

clean()
Q.hound_howl.apply(player, 5, 50, 60000, { by = helper.g })
tick(14)
fire(SEV[16], 16)
check(live_spawns() == 0, "a Lua reload dismisses every summon")

check(pre_leftover.gone == true, "the load sweep despawns a marked leftover")

clean()
Q.hound_howl.apply(player, 5, 50, 60000, { by = helper.g })
tick(14)
local summon = find_spawn(19833)
check(summon ~= nil and summon.lootmode == 0 and summon.norep == true, "summons give no loot and no reputation")
if summon then
    check(fire(PEV[12], 12, player, 100, summon) == 0, "a summon gives no experience")
    fire(PEV[7], 7, player, summon)
    check(summon.loot.cleared == true and summon.corpse_removed == true, "a summon's loot is emptied and its corpse removed")
end

-- All effects at once.
clean()
local okstress, errstress = pcall(function()
    for _, id in ipairs(ids) do
        if Q[id].apply then Q[id].apply(player, 5, 50, 30000, { by = helper.g, brewer = helper.g }) end
        if Q[id].apply then Q[id].apply(mob, 5, 50, 30000, { by = player.g, brewer = player.g }) end
    end
    tick(5)
    player.victim = mob
    damage(mob, player, 100)
    damage(player, mob, 100)
    tick(40)
    sweep()
    tick(20)
end)
check(okstress, "all effects at once: no error (" .. tostring(errstress) .. ")")

print("total failures: " .. fails)
