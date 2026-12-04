-- Mock harness for rustwrath_alchemy_w4_rules.lua (Lua 5.3 runner): strict ALE stubs, runs every
-- effect (apply and ward) on a creature and a player, with and without a brewer, then drives every
-- hook and timer.
local T = 100000
function GetCurrTime() return T end
local LOG = {}
function PrintInfo(s) print("INFO " .. s) end
local QUERIES = 0
function WorldDBQuery(sql)
    QUERIES = QUERIES + 1
    if sql:find("gameobject_template") then
        return { GetUInt32 = function() return 180425 end, NextRow = function() return false end }
    end
    return nil
end
local PEV, CEV, LEV = {}, {}, {}
function RegisterPlayerEvent(id, fn) PEV[id] = PEV[id] or {}; table.insert(PEV[id], fn) end
function RegisterAllCreatureEvent(id, fn) CEV[id] = CEV[id] or {}; table.insert(CEV[id], fn) end
function CreateLuaEvent(fn, d, r) assert(d and d > 0 and r == 0); table.insert(LEV, fn) end

-- Spell infos: 133 fire bolt, 116 frost bolt, 2050 heal (positive), 555 buff, 777 shadow curse,
-- 433 food (spell specific 19), 99 a passive.
local SPELLS = {
    [133] = { pos = false, school = 4 }, [116] = { pos = false, school = 16 }, [2050] = { pos = true, school = 2 },
    [555] = { pos = true, school = 2 }, [777] = { pos = false, school = 32 }, [433] = { pos = true, school = 1, spec = 19 },
    [99] = { pos = true, school = 1, passive = true }, [8921] = { pos = false, school = 64 }, [403] = { pos = false, school = 8 },
    [78] = { pos = false, school = 1 },
    [7268] = { pos = false, school = 64 }, -- a triggered bolt (not a known spell)
    [6000] = { pos = true, school = 1, vehicle = true }, -- a vehicle-control aura
}
local KNOWN = { [133] = 1, [116] = 1, [2050] = 1, [555] = 1, [777] = 1, [8921] = 1, [403] = 1, [99] = 1, [78] = 1 }
local SIM = {}
SIM.__index = function(_, k)
    local f = SIM[k]
    if f == nil then error("missing SpellInfo method " .. k, 2) end
    return f
end
function SIM.IsPositive(s) return s.d.pos ~= false end
function SIM.IsPassive(s) return s.d.passive == true end
function SIM.GetSchoolMask(s) return s.d.school or 1 end
function SIM.GetName(s) return "Spell" .. s.id end
function SIM.IsProfessionOrRiding() return false end
function SIM.GetSpellSpecific(s) return s.d.spec or 0 end
function SIM.HasAura(s, t) assert(type(t) == "number", "HasAura type"); return t == 236 and s.d.vehicle == true end
function GetSpellInfo(id)
    if id >= 858000 and id <= 859999 then return setmetatable({ id = id, d = { pos = true } }, SIM) end
    local d = SPELLS[id]
    if not d then return nil end
    return setmetatable({ id = id, d = d }, SIM)
end

-- Engine stub ------------------------------------------------------------------------------------
local Q, DMG, HEAL, CASTS, KNOCKS = {}, {}, {}, {}, 0
local SHAPE_ID = { nuke_fire = 858006, nuke_frost = 858007, nuke_nature = 858008, nuke_shadow = 858009,
    nuke_holy = 858010, heal = 858011, slow = 858013 }
local IDS = {}
RUSTWRATH_ALCHEMY_EFFECTS = {
    define = function(id, apply, ward)
        assert(type(apply) == "function", "define " .. id .. " without apply")
        assert(not Q[id], "defined twice " .. id)
        Q[id] = { apply = apply, ward = ward }
    end,
    shape = function(s)
        assert(s.id >= 858600 and s.id <= 858699, "id " .. s.id)
        assert(not SHAPE_ID[s.key], "dup key " .. s.key)
        assert(not IDS[s.id], "dup id " .. s.id)
        assert(s.key and s.display, "shape without display " .. tostring(s.key))
        IDS[s.id] = s
        SHAPE_ID[s.key] = s.id
    end,
    on_damage = function(fn) table.insert(DMG, fn) end,
    on_heal = function(fn) table.insert(HEAL, fn) end,
    pct = function(s, per, cap) return math.min(cap or 80, s * per) end,
    knock = function(u, s, brew) assert(brew and brew.source and brew.source.x, "knock without source"); KNOCKS = KNOCKS + 1 end,
    SHAPE_ID = SHAPE_ID,
    CLONE = { self_aura = 851500, dot = 854500, hot = 856000, nuke = 856500, heal = 857000 },
}
local E = RUSTWRATH_ALCHEMY_EFFECTS
RUSTWRATH_ALCHEMY_DATA = { effects = { { id = "warmth" } } }

-- Units --------------------------------------------------------------------------------------------
local UNITS, EVENTS, NEXT_EV, NEXT_G = {}, {}, 1, 0
local PENDING_GONE = {}
local MAP = {}
MAP.GetWorldObject = function(_, g) local u = UNITS[tonumber(g)]; if u and not rawget(u, "gone") then return u end end
MAP.GetHeight = function(_, x, y, pm) return (x + y) % 3 end
local M = {}
local PLAYER_ONLY = { GetSelection = 1, IsFalling = 1, GetEquippedItemBySlot = 1, GetSpells = 1, GetTeam = 1,
    SendBroadcastMessage = 1, IsMoving = 1, SendAreaTriggerMessage = 1, HasSpell = 1, IsInSameRaidWith = 1 }
local CREATURE_ONLY = { IsTrigger = 1, IsWorldBoss = 1, IsDungeonBoss = 1, DespawnOrUnsummon = 1, SetReactState = 1,
    GetReactState = 1, AttackStart = 1, MoveTo = 1, IsCivilian = 1, IsGuard = 1, GetLootRecipient = 1 }
local UM = {
    __index = function(self, k)
        if type(k) ~= "string" or not k:match("^%u") then return nil end
        local f = M[k]
        if not f then error("missing method " .. k, 2) end
        if PLAYER_ONLY[k] and self.t ~= 4 then error("player-only method " .. k .. " on a creature", 2) end
        if CREATURE_ONLY[k] and self.t ~= 3 then error("creature-only method " .. k .. " on a player", 2) end
        if rawget(self, "gone") then error("method " .. k .. " on a removed object", 2) end
        return f
    end,
}
local function new_unit(t, x, y, faction)
    NEXT_G = NEXT_G + 1
    local u = setmetatable({ t = t, g = NEXT_G, hp = 1000, max = 1000, x = x or 0, y = y or 0, z = 0, o = 0,
        auras = {}, power = 500, entry = 100, dead = false, faction = faction or 1, level = 20, stand = 0,
        incombat = false, ctype = 1 }, UM)
    UNITS[u.g] = u
    return u
end
local NEUTRAL = { [35] = true, [7] = true }
local function hostile(a, b) return a.faction ~= b.faction and not NEUTRAL[a.faction] and not NEUTRAL[b.faction] end
local function friendly(a, b) return a.faction == b.faction or a.faction == 35 or b.faction == 35 end

local function fire(list, ...)
    local r
    for _, fn in ipairs(list or {}) do
        local x = fn(...)
        if x ~= nil then r = x end
    end
    return r
end
local function hookset(u, pid, cid) if u.t == 4 then return PEV[pid] end return CEV[cid] end

local AURA = {}
AURA.__index = function(_, k)
    local f = AURA[k]
    if not f then error("missing Aura method " .. k, 2) end
    return f
end
function AURA.GetAuraId(a) return a.id end
function AURA.GetDuration(a) return a.dur end
function AURA.GetMaxDuration(a) return a.max end
function AURA.SetDuration(a, d) assert(d and d > 0, "SetDuration " .. tostring(d)); a.dur = d end
function AURA.SetMaxDuration(a, d) assert(d and d > 0, "SetMaxDuration " .. tostring(d)); a.max = d end
function AURA.SetStackAmount(a, n) assert(n >= 1 and n <= 255 and math.floor(n) == n, "stacks " .. tostring(n)); a.stacks = n end
function AURA.GetCaster(a) return a.caster end

local function remove_aura(u, id, mode)
    local a = u.auras[id]
    if a then
        u.auras[id] = nil
        fire(hookset(u, 67, 8), 67, u, a, mode or 1)
    end
end
local function add_aura(u, id, ms, caster)
    remove_aura(u, id, 1)
    local a = setmetatable({ id = id, dur = ms or -1, max = ms or -1, stacks = 1, u = u, caster = caster }, AURA)
    u.auras[id] = a
    fire(hookset(u, 64, 5), 64, u, a)
    return a
end

local function damage(a, v, n)
    local out = n
    for _, fn in ipairs(DMG) do
        local ok, r = pcall(fn, a, v, out)
        if not ok then error("damage hub: " .. tostring(r)) end
        if type(r) == "number" then out = math.max(0, math.floor(r + 0.5)) end
    end
    v.hp = math.max(0, v.hp - out)
    if v.hp <= 0 and not v.dead then
        v.dead = true
        if v.t == 4 then table.insert(LOG, "PLAYER DIED " .. v.g) end
        for id in pairs(v.auras) do remove_aura(v, id, 5) end
    end
    return out
end
local function healf(h, r, n)
    if r.dead then return end
    local before = r.hp
    r.hp = math.min(r.max, r.hp + n)
    local g = r.hp - before
    if g <= 0 then return end
    for _, fn in ipairs(HEAL) do
        local ok, x = pcall(fn, h, r, g)
        if not ok then error("heal hub: " .. tostring(x)) end
    end
end

local INSTANT = { nuke_fire = 1, nuke_frost = 1, nuke_nature = 1, nuke_shadow = 1, nuke_holy = 1, heal = 1 }
E.cast = function(u, key, amount, ms)
    assert(SHAPE_ID[key], "unknown shape " .. tostring(key))
    assert(type(amount) == "number" and amount == amount, "cast amount for " .. key)
    table.insert(CASTS, key)
    if u.dead then return false end
    if INSTANT[key] then
        if key == "heal" then healf(u, u, math.floor(amount + 0.5))
        else damage(u, u, math.floor(amount + 0.5)) end
    else
        assert(ms and ms > 0, "aura shape " .. key .. " cast with ms " .. tostring(ms))
        add_aura(u, SHAPE_ID[key], math.floor(ms))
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
function M.GetPhaseMask(u) return 1 end
function M.RegisterEvent(u, fn, d, r)
    assert(type(fn) == "function", "event fn")
    assert(type(d) == "number" and d >= 1 and math.floor(d) == d, "bad delay " .. tostring(d))
    assert(type(r) == "number" and r >= 0 and math.floor(r) == r, "bad repeats " .. tostring(r))
    local id = NEXT_EV; NEXT_EV = NEXT_EV + 1
    EVENTS[id] = { u = u, fn = fn, reps = r == 0 and math.huge or r, due = T + d, d = d }
    return id
end
function M.RemoveEventById(u, id) EVENTS[id] = nil end
function M.GetHealth(u) return u.hp end
function M.GetMaxHealth(u) return u.max end
function M.IsDead(u) return u.dead end
function M.GetAura(u, id) return u.auras[id] end
function M.HasAura(u, id) assert(type(id) == "number", "HasAura id"); return u.auras[id] ~= nil end
function M.RemoveAura(u, id) assert(type(id) == "number", "RemoveAura id"); remove_aura(u, id, 1) end
local function inrange(u, r, pred)
    local o = {}
    for _, x in pairs(UNITS) do
        if x ~= u and not rawget(x, "gone") and pred(x) and math.sqrt((u.x - x.x) ^ 2 + (u.y - x.y) ^ 2) <= r then
            table.insert(o, x)
        end
    end
    return o
end
local function relation_ok(u, x, h)
    if h == 1 then return hostile(u, x) elseif h == 2 then return not hostile(u, x) end
    return true
end
local function dead_ok(x, dd) if dd == 1 then return not x.dead elseif dd == 2 then return x.dead end return true end
function M.GetPlayersInRange(u, r, h, dd)
    return inrange(u, r or 533, function(x) return x.t == 4 and relation_ok(u, x, h or 0) and dead_ok(x, dd or 1) end)
end
function M.GetCreaturesInRange(u, r, entry, h, dd)
    return inrange(u, r or 533, function(x) return x.t == 3 and (not entry or entry == 0 or x.entry == entry)
        and relation_ok(u, x, h or 0) and dead_ok(x, dd or 1) end)
end
function M.GetFriendlyUnitsInRange(u, r) return inrange(u, r, function(x) return friendly(u, x) and not x.dead end) end
function M.GetUnfriendlyUnitsInRange(u, r) return inrange(u, r, function(x) return not friendly(u, x) and not x.dead end) end
function M.GetEntry(u) return u.entry end
function M.IsTrigger(u) return u.entry == 12999 end
function M.SendUnitEmote(u, s) table.insert(LOG, "EMOTE " .. s) end
function M.SendUnitYell(u, s, l) assert(type(l) == "number", "yell language"); table.insert(LOG, "YELL " .. s) end
function M.SendBroadcastMessage(u, s) table.insert(LOG, "MSG " .. u.g .. " " .. s) end
function M.GetName(u) return "Unit" .. u.g end
function M.IsWorldBoss() return false end
function M.IsDungeonBoss() return false end
function M.GetDistance(u, o) return math.sqrt((u.x - o.x) ^ 2 + (u.y - o.y) ^ 2) end
function M.SpawnCreature(u, e, x, y, z, o, kind, ms)
    assert(kind == 3 and type(ms) == "number" and ms > 0 and math.floor(ms) == ms, "spawn type/timer " .. tostring(ms))
    local c = new_unit(3, x, y); c.entry = e; c.z = z; return c
end
function M.SummonGameObject(u, e, x, y, z, o, secs) assert(math.floor(secs) == secs and secs > 0); return {} end
function M.SetFaction(u, f) assert(type(f) == "number", "faction"); u.faction = f end
function M.GetFaction(u) return u.faction end
function M.DespawnOrUnsummon(u) PENDING_GONE[#PENDING_GONE + 1] = u end
function M.IsInWater(u) return u.water or false end
function M.IsFalling(u) local f = not rawget(u, "fall"); rawset(u, "fall", f); return f end
function M.GetVictim(u) return rawget(u, "victim") end
function M.GetSelection(u) return rawget(u, "victim") end
function M.GetCreatureType(u) return u.ctype end
function M.GetOwner(u) return rawget(u, "owner") end
function M.GetLevel(u) return u.level end
function M.GetPower(u, p) assert(type(p) == "number"); return u.power end
function M.GetMaxPower(u, p) assert(type(p) == "number"); return 1000 end
function M.SetPower(u, n, p) assert(math.floor(n) == n and n >= 0 and type(p) == "number", "SetPower"); u.power = n end
function M.GetPowerType(u) return 0 end
function M.GetTeam(u) return u.faction == 1 and 0 or 1 end
function M.IsInCombat(u) return u.incombat end
function M.HasUnitState(u, s) assert(s == 128); return rawget(u, "fleeing") or false end
function M.GetStandState(u) return u.stand end
function M.HasFlag(u, i, f) assert(i == 150 and f == 1024); return rawget(u, "hidehelm") or false end
function M.GetEquippedItemBySlot(u, s) assert(s == 0); return rawget(u, "helm") end
function M.GetSpells(u) return { 133, 116, 2050, 99, 6603, 403 } end
function M.PlayDirectSound(u, id, p) assert(type(id) == "number" and p, "sound") end
function M.Kill(u, t) t.hp = 0; t.dead = true; table.insert(LOG, "KILL " .. t.g) end
function M.HasSpell(u, id) assert(type(id) == "number", "HasSpell id"); return KNOWN[id] ~= nil end
function M.IsInSameRaidWith(u, o) assert(o and o.t == 4, "IsInSameRaidWith needs a player"); return rawget(u, "raid") ~= nil and rawget(u, "raid") == rawget(o, "raid") end
function M.IsCivilian(u) return rawget(u, "civilian") or false end
function M.IsGuard(u) return false end
function M.GetLootRecipient(u) return rawget(u, "tagger") end

setmetatable(_G, { __index = function(_, k) error("undefined global " .. tostring(k), 2) end,
    __newindex = function(t, k, v) error("new global " .. tostring(k), 2) end })

local ONLINE = {}
rawset(_G, "GetPlayersInWorld", function() return ONLINE end)

local path = "D:/Projects/wow/worktrees/h01-finish/integrations/ale/rustwrath_alchemy_w4_rules.lua"
local chunk = assert(loadfile(path))
chunk()

local function tick(n)
    for _ = 1, n or 1 do
        T = T + 1000
        for _, g in ipairs(PENDING_GONE) do g.gone = true end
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

local function spell(id, target)
    local s = { cancelled = false }
    s.GetEntry = function() return id end
    s.Cancel = function() s.cancelled = true end
    s.GetTarget = function() return target end
    return s
end
local function cast(p, id, target)
    local s = spell(id, target)
    fire(PEV[5], 5, p, s, false)
    return s.cancelled
end
local function chat(p, msg, kind)
    for _, h in ipairs(PEV[18]) do
        local r1, r2 = h(18, p, msg, kind or 1, 0)
        assert(r1 == true, "chat hook must return true")
        assert(r2 == nil, "chat hook must not rewrite messages")
    end
end

local player = new_unit(4, 0, 0, 1)     -- the bearer when the target is a player
local brewer = new_unit(4, 2, 2, 1)     -- the brewer (same side as player)
local mob = new_unit(3, 3, 0, 14)       -- hostile creature
local mob2 = new_unit(3, 5, 0, 14)      -- its friend
local vendor = new_unit(3, 1, 1, 1)     -- a friendly NPC (brewer's side)
local neutral = new_unit(3, -2, 1, 7)   -- a neutral creature
local foe = new_unit(4, 6, 1, 2)        -- a hostile player
ONLINE = { player, brewer, foe }
player.incombat, mob.incombat = true, true
rawset(player, "victim", mob); rawset(mob, "victim", player); rawset(brewer, "victim", mob)

local count = 0
for _ in pairs(Q) do count = count + 1 end
print("effects defined: " .. count .. ", shapes: " .. (function() local n = 0 for _ in pairs(IDS) do n = n + 1 end return n end)())
local ids = {}
for id in pairs(Q) do table.insert(ids, id) end
table.sort(ids)
local fails, runs = 0, 0
local function reset_units()
    for _, u in pairs(UNITS) do
        if not rawget(u, "gone") then u.dead, u.hp, u.power, u.stand, u.water = false, 1000, 500, 0, false end
    end
end
for _, id in ipairs(ids) do
    for _, mode in ipairs({ "apply", "ward" }) do
        local fn = Q[id][mode]
        if fn then
            for _, target in ipairs({ mob, player }) do
                for _, brew in ipairs({ { by = brewer.g, brewer = brewer.g, source = { x = 1, y = 1, z = 0 } }, { by = target.g } }) do
                    runs = runs + 1
                    reset_units()
                    local ok, err = pcall(function()
                        fn(target, 5, 50, 30000, brew)
                        fn(target, 5, 50, 3500, brew) -- a smoke pulse refreshes it
                        tick(1)
                        target.x = target.x + 5
                        if target.t == 4 then
                            cast(target, 133, mob); cast(target, 133, mob); cast(target, 555, nil); cast(target, 2050, target)
                            cast(target, 116, mob); cast(target, 403, mob); cast(target, 8921, mob)
                            chat(target, "I swear never retreat and I fight", 1)
                            fire(PEV[24], 24, target, 17, 0, 0); fire(PEV[24], 24, target, 74, 0, 0)
                            fire(PEV[24], 24, target, 59, 0, 0)
                            add_aura(target, 433, 30000)
                            target.stand = 1
                        end
                        chat(brewer, "hello there", 6)
                        damage(foe, target, 100)
                        damage(target, mob2, 100)
                        damage(brewer, target, 30)
                        damage(mob, player, 40)
                        healf(brewer, target, 200)
                        healf(target, target, 50)
                        fire(PEV[69], 69, foe, target, 10)
                        fire(CEV[10], 10, mob2, target, 10)
                        damage(mob2, target, 10)
                        fire(CEV[11], 11, mob2, target, 20, GetSpellInfo(133))
                        fire(CEV[11], 11, mob, player, 20, GetSpellInfo(116))
                        add_aura(target, 555, 20000); add_aura(target, 2050, 20000); add_aura(target, 116, 20000)
                        add_aura(target, 99, -1); add_aura(target, 403, 15000)
                        add_aura(target, 777, 20000, mob)
                        remove_aura(target, 777, 3)
                        fire(PEV[7], 7, brewer, neutral); fire(PEV[7], 7, target.t == 4 and target or brewer, mob2)
                        fire(PEV[8], 8, mob, player)
                        fire(PEV[32], 32, brewer, {}, 1, 0); fire(PEV[37], 37, target.t == 4 and target or brewer, 5)
                        fire(PEV[32], 32, target.t == 4 and target or brewer, {}, 1, mob2.g)
                        if target.t == 4 then cast(target, 7268, mob) end
                        tick(3)
                        target.x = target.x - 5
                        rawset(target, "fleeing", true)
                        tick(5)
                        rawset(target, "fleeing", false)
                        if target.t == 4 then cast(target, 133, mob) end
                        damage(mob, target, 700)
                        tick(40)
                        for _, h in ipairs(LEV) do h() end
                        if target.t == 4 then
                            fire(PEV[6], 6, foe, target)
                            fire(PEV[36], 36, target)
                            fire(PEV[4], 4, target)
                            fire(PEV[3], 3, target)
                        end
                        tick(80)
                        for _, h in ipairs(LEV) do h() end
                    end)
                    if not ok then
                        fails = fails + 1
                        print("FAIL " .. id .. " " .. mode .. " on " .. (target.t == 4 and "player" or "creature")
                            .. (brew.source and " (brewer)" or " (no brewer)") .. ": " .. tostring(err))
                    end
                    target.x, target.y, target.z = (target == mob) and 3 or 0, 0, 0
                    for _, u in pairs(UNITS) do u.auras = {} end
                end
            end
        end
    end
end
print(string.format("runs: %d, failures: %d", runs, fails))

-- Targeted checks ------------------------------------------------------------------------------------
local function check(name, cond)
    if not cond then fails = fails + 1; print("FAIL check: " .. name) else print("ok   check: " .. name) end
end
tick(400)
for _, h in ipairs(LEV) do h() end
reset_units()
for _, u in pairs(UNITS) do u.auras = {} end
local bb = { by = brewer.g, brewer = brewer.g, source = { x = 0, y = 0, z = 0 } }

-- Courtroom: ordinary looting and hunting neutral wildlife are no crimes.
local function court_verdict(setup)
    tick(700) -- older crimes fall out of the 10 min window
    for _, h in ipairs(LEV) do h() end
    fire(PEV[4], 4, player); fire(PEV[3], 3, player)
    setup()
    LOG = {}
    Q.courtroom.apply(player, 5, 50, 30000, bb)
    local guilty = false
    for _, l in ipairs(LOG) do if l:find("guilty of", 1, true) then guilty = true end end
    fire(PEV[4], 4, player); fire(PEV[3], 3, player)
    return guilty
end
neutral.ctype = 1
check("court: killing a neutral beast is no crime", not court_verdict(function() fire(PEV[7], 7, player, neutral) end))
check("court: looting your own kill is no crime", not court_verdict(function()
    mob2.dead = true; rawset(mob2, "tagger", player); fire(PEV[32], 32, player, {}, 1, mob2.g); fire(PEV[37], 37, player, 9)
    mob2.dead = false; rawset(mob2, "tagger", nil) end))
check("court: looting a raid mate's kill is no crime", not court_verdict(function()
    rawset(player, "raid", 1); rawset(brewer, "raid", 1)
    mob2.dead = true; rawset(mob2, "tagger", brewer); fire(PEV[32], 32, player, {}, 1, mob2.g)
    mob2.dead = false; rawset(mob2, "tagger", nil); rawset(player, "raid", nil); rawset(brewer, "raid", nil) end))
check("court: robbing a stranger's kill is a crime", court_verdict(function()
    mob2.dead = true; rawset(mob2, "tagger", foe); fire(PEV[32], 32, player, {}, 1, mob2.g)
    mob2.dead = false; rawset(mob2, "tagger", nil) end))
check("court: picking a living mob's pocket is a crime", court_verdict(function()
    fire(PEV[32], 32, player, {}, 1, mob2.g) end))
neutral.ctype = 7
check("court: murdering a neutral humanoid is a crime", court_verdict(function() fire(PEV[7], 7, player, neutral) end))
neutral.ctype = 1
check("court: killing a hostile humanoid is no crime", court_verdict(function()
    mob.ctype = 7; fire(PEV[7], 7, player, mob); mob.ctype = 1 end) == false)
tick(700)
for _, h in ipairs(LEV) do h() end

-- Courtroom: a crime, then the trial locks the player's latest ability; a cast of it is cancelled.
neutral.ctype = 7
fire(PEV[7], 7, player, neutral)
neutral.ctype = 1
cast(player, 116, mob)
Q.courtroom.apply(player, 5, 50, 30000, bb)
check("courtroom locks the latest ability (cast cancelled)", cast(player, 116, mob) == true)
check("courtroom leaves other abilities", cast(player, 133, mob) == false)
fire(PEV[4], 4, player)
check("logout frees locks", cast(player, 116, mob) == false)
fire(PEV[3], 3, player)

-- Acquittal ward: no lock.
tick(200)
fire(PEV[7], 7, player, neutral)
cast(player, 403, mob)
Q.courtroom.ward(player, 5, 50, 30000, bb)
Q.courtroom.apply(player, 5, 50, 30000, bb)
check("acquittal keeps abilities free", cast(player, 403, mob) == false)

-- Punishments never kill a player.
tick(200)
player.hp = 5
local before_dead = player.dead
Q.scenario_clause.apply(player, 9, 5000, 15000, bb)
tick(25)
check("scenario punishment leaves a player alive", not player.dead and not before_dead)
player.hp = 1000

-- Framed: the hostile mob standing still gets framed; the friendly vendor and the neutral never do.
tick(200)
for _, u in pairs(UNITS) do u.auras = {} end
mob.x, mob.y, vendor.x, vendor.y, neutral.x, neutral.y = 2, 0, 1, 0, -1, 0
Q.framed.apply(mob, 5, 50, 30000, bb)
tick(5)
check("framed freezes the hostile mob", mob.auras[SHAPE_ID.rul_frame] ~= nil)
check("framed never touches the friendly vendor", vendor.auras[SHAPE_ID.rul_frame] == nil)
check("framed never touches the neutral creature", neutral.auras[SHAPE_ID.rul_frame] == nil)
check("framed never touches the brewer", brewer.auras[SHAPE_ID.rul_frame] == nil)
tick(40)
check("frame gone when the area ends", mob.auras[SHAPE_ID.rul_frame] == nil)

-- Battle-Cry Key: the word wakes it.
tick(200)
for _, u in pairs(UNITS) do u.auras = {} end
LOG = {}
Q.battle_cry_key.apply(player, 5, 50, 30000, {})
local word
for _, l in ipairs(LOG) do word = word or l:match("Shout (%a+) ") end
chat(player, "for " .. tostring(word) .. "!", 6)
tick(1)
check("battle-cry word wakes the brew", player.auras[SHAPE_ID.rul_cry_power] ~= nil)

-- Constellation Order: only the next star can be hurt.
tick(200)
for _, u in pairs(UNITS) do u.auras = {} end
reset_units()
local cb = { by = brewer.g, brewer = brewer.g, source = { x = 4, y = 0, z = 0 } }
Q.constellation_order.apply(mob, 5, 50, 30000, cb)
Q.constellation_order.apply(mob2, 5, 50, 30000, cb)
check("star 2 out of turn takes nothing", damage(player, mob2, 100) == 0)
check("star 1 takes the hit", damage(player, mob, 100) == 100)
check("then star 2 is next", damage(player, mob2, 100) == 100)

-- A hostile player targeting star 2 out of turn within 4 yd is knocked back (players never moved otherwise).
foe.x, foe.y = mob2.x + 2, mob2.y
rawset(foe, "victim", mob2)
local k0 = KNOCKS
tick(2)
check("out-of-turn attacker is knocked back", KNOCKS > k0)
rawset(foe, "victim", nil)
foe.x, foe.y = 6, 1

-- Arbiter's Law (running): a running friendly vendor is never punished; a running hostile mob is.
tick(200)
for _, u in pairs(UNITS) do u.auras = {} end
reset_units()
local got_running = false
for try = 1, 40 do
    local cx = 100 + try * 100
    brewer.x, brewer.y = cx + 25, 0
    mob.x, mob.y, vendor.x, vendor.y = cx, 0, cx + 1, 0
    LOG = {}
    Q.arbiters_law.apply(mob, 5, 50, 30000, { by = brewer.g, brewer = brewer.g, source = { x = cx, y = 0, z = 0 } })
    local running = false
    for _, l in ipairs(LOG) do if l:find("no running", 1, true) then running = true end end
    if running then
        got_running = true
        tick(1)
        local vhp, mhp = vendor.hp, mob.hp
        for i = 1, 4 do
            mob.x, vendor.x = mob.x + (i % 2 == 0 and 6 or -6), vendor.x + (i % 2 == 0 and 6 or -6)
            tick(1)
        end
        tick(1)
        check("arbiter never punishes the friendly vendor", vendor.hp == vhp)
        check("arbiter punishes the running hostile mob", mob.hp < mhp)
        break
    end
    tick(40)
end
check("arbiter rolled the running law in 40 tries", got_running)
brewer.x, brewer.y = 2, 2

-- Stillness Armor: still for a while, damage drops to a tenth.
tick(200)
for _, u in pairs(UNITS) do u.auras = {} end
reset_units()
Q.stillness_armor.apply(mob, 5, 50, 30000, {})
tick(3)
check("stillness: a still unit takes a tenth", damage(player, mob, 100) == 10)

-- Hex Mirror: a dispelled curse kills its hostile creature caster.
tick(200)
for _, u in pairs(UNITS) do u.auras = {} end
reset_units()
Q.bound_hex.ward(player, 5, 50, 30000, {})
add_aura(player, 777, 20000, mob)
remove_aura(player, 777, 3)
tick(1)
check("hex mirror strikes the hostile caster down", mob.dead)
reset_units()

-- Three-Thought Limit: the fourth new aura pushes out the first.
tick(200)
for _, u in pairs(UNITS) do u.auras = {} end
Q.three_thought_limit.apply(player, 5, 50, 30000, {})
add_aura(player, 555, 20000); add_aura(player, 116, 20000); add_aura(player, 403, 20000); add_aura(player, 777, 20000)
tick(1)
check("three thoughts: the oldest is pushed out", player.auras[555] == nil and player.auras[777] ~= nil)

-- First Attempt (Certainty): a known ability's first try fails; a triggered bolt (not known) never.
tick(200)
fire(PEV[4], 4, player); fire(PEV[3], 3, player)
Q.first_attempt.ward(player, 5, 50, 30000, {})
check("certainty fails a known ability's first try", cast(player, 133, mob) == true)
check("certainty never cancels a triggered cast", cast(player, 7268, mob) == false and cast(player, 7268, mob) == false)
fire(PEV[4], 4, player); fire(PEV[3], 3, player)

-- Death frees a player's locks and states (killed by a creature, then resurrected).
tick(700)
for _, h in ipairs(LEV) do h() end
neutral.ctype = 7
fire(PEV[7], 7, player, neutral)
neutral.ctype = 1
cast(player, 116, mob)
Q.courtroom.apply(player, 5, 50, 30000, bb)
check("death test: the lock holds first", cast(player, 116, mob) == true)
fire(PEV[8], 8, mob, player)
fire(PEV[36], 36, player)
tick(1)
check("death frees the lock", cast(player, 116, mob) == false)
fire(PEV[4], 4, player); fire(PEV[3], 3, player)

-- A polled state ends when its unit dies (Sage Range on the mob).
tick(200)
reset_units()
for _, u in pairs(UNITS) do u.auras = {} end
mob.x, mob.y, mob2.x, mob2.y = 3, 0, 4, 0
Q.sage_range.apply(mob, 5, 50, 30000, {})
check("sage test: the sage power is on first", mob.auras[SHAPE_ID.rul_sage_power] ~= nil or (tick(1) or mob.auras[SHAPE_ID.rul_sage_power] ~= nil))
mob.dead = true
tick(2)
mob.dead = false
tick(3)
check("a dead unit's polled state ends", mob.auras[SHAPE_ID.rul_sage_lock] == nil and mob.auras[SHAPE_ID.rul_sage_power] == nil)
mob2.x, mob2.y = 5, 0

-- Geas: a breach lock never outlasts the geas.
tick(200)
fire(PEV[4], 4, player); fire(PEV[3], 3, player)
do
    local locked_past = false
    for try = 1, 60 do
        LOG = {}
        Q.geas.apply(player, 15, 50, 3000, {})
        local rep = false
        for _, l in ipairs(LOG) do if l:find("same ability twice", 1, true) then rep = true end end
        if rep then
            tick(2) -- 1 s of the geas left
            cast(player, 403, mob); cast(player, 403, mob)
            tick(2) -- the geas is over
            if cast(player, 403, mob) then locked_past = true end
            break
        end
        fire(PEV[4], 4, player); fire(PEV[3], 3, player)
        tick(10)
    end
    check("geas lock never outlasts the geas", not locked_past)
end
fire(PEV[4], 4, player); fire(PEV[3], 3, player)

-- Punishment cap: even an amplified punishment (a crit, a damage-taken aura) lands at most 15%.
tick(200)
reset_units()
for _, u in pairs(UNITS) do u.auras = {} end
table.insert(DMG, 1, function(a, v, n) if a == v then return n * 3 end end)
do
    local punished, worst = false, 0
    for try = 1, 30 do
        player.hp = 1000
        LOG = {}
        Q.scenario_clause.apply(player, 9, 5000, 15000, bb)
        local kill = false
        for _, l in ipairs(LOG) do if l:find("slay a creature", 1, true) then kill = true end end
        for _ = 1, 25 do
            local h = player.hp
            tick(1)
            worst = math.max(worst, h - player.hp)
        end
        if kill then punished = true break end
        tick(40)
    end
    check("scenario rolled the kill task (punishment ran)", punished)
    check("an amplified punishment is still capped at 15% and not lethal", worst > 0 and worst <= 150 and not player.dead)
end
table.remove(DMG, 1)

-- Majority Rule: a neutral creature fighting near the brewer is not counted (nor buffed).
tick(200)
reset_units()
for _, u in pairs(UNITS) do u.auras = {} end
neutral.incombat = true
neutral.x, neutral.y = 1, 0
Q.majority_rule.apply(player, 5, 50, 30000, bb)
tick(4)
check("majority never buffs a neutral creature", neutral.auras[SHAPE_ID.rul_majority_up] == nil
    and neutral.auras[SHAPE_ID.rul_majority_down] == nil)
neutral.incombat = false
neutral.x, neutral.y = -2, 1

-- Progress Seal: a vehicle-control aura is never stripped; an ordinary buff is.
tick(200)
for _, u in pairs(UNITS) do u.auras = {} end
Q.progress_seal.apply(player, 5, 50, 30000, {})
add_aura(player, 6000, 20000); add_aura(player, 555, 20000)
tick(1)
check("seal keeps a vehicle-control aura", player.auras[6000] ~= nil)
check("seal strips an ordinary buff", player.auras[555] == nil)
fire(PEV[4], 4, player); fire(PEV[3], 3, player)

-- Hook contract: no money hook; loot/creature-spell hooks return nothing.
check("no loot-money hook", PEV[37] == nil)
check("loot hook returns nothing", fire(PEV[32], 32, player, {}, 1, mob2.g) == nil)

-- Drain remaining timers.
local ok, err = pcall(tick, 200)
if not ok then fails = fails + 1; print("FAIL drain: " .. tostring(err)) end
local ok2, err2 = pcall(function() for _, h in ipairs(LEV) do h() end end)
if not ok2 then fails = fails + 1; print("FAIL janitor: " .. tostring(err2)) end
print(string.format("total failures: %d, casts: %d, knocks: %d, log lines: %d, db queries: %d", fails, #CASTS, KNOCKS,
    #LOG, QUERIES))
local seen = {}
for _, c in ipairs(CASTS) do seen[c] = (seen[c] or 0) + 1 end
local ks = {}
for k, n in pairs(seen) do table.insert(ks, k .. ":" .. n) end
table.sort(ks)
print(table.concat(ks, " "))
local shown = {}
local nshown = 0
for _, l in ipairs(LOG) do
    if not shown[l] and nshown < 30 then shown[l] = true; nshown = nshown + 1; print(l) end
end
