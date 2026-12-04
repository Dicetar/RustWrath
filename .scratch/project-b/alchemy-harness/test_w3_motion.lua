-- Mock harness for rustwrath_alchemy_w3_motion.lua (Lua 5.3 runner): stubs ALE, runs every effect's
-- apply and ward on a creature and a player through hooks and timers.
bit32 = {
    band = function(a, b) return math.floor(a) & math.floor(b) end,
    bor = function(a, b) return math.floor(a) | math.floor(b) end,
}
local T = 100000
local HEIGHT_FN, IN_DUNGEON, LOS_BLOCK
function GetCurrTime() return T end
function GetGameTime() return 1764800000 + math.floor(T / 1000) end
local LOG = {}
function PrintInfo(s) print("INFO " .. s) end

-- World DB: gameobject types, loot, teleport triggers.
local function query(rows)
    local i = 1
    return {
        GetUInt32 = function(_, c) return rows[i][c + 1] end,
        GetInt32 = function(_, c) return rows[i][c + 1] end,
        GetFloat = function(_, c) return rows[i][c + 1] end,
        NextRow = function() i = i + 1; return rows[i] ~= nil end,
    }
end
local SQL = {}
function WorldDBQuery(sql)
    table.insert(SQL, sql)
    if sql:find("FROM gameobject_template") then
        local e = tonumber(sql:match("entry = (%d+)"))
        if e == 500 then return query({ { 0, 0, 0, 0 } }) end -- door (startOpen 0, lock 0, unscripted)
        if e == 501 then return query({ { 3, 29, 777, 0 } }) end -- herb node (lock 29: Herbalism 0)
        if e == 502 then return query({ { 3, 57, 778, 0 } }) end -- locked chest
        if e == 503 then return query({ { 0, 0, 99, 0 } }) end -- locked door
        if e == 504 then return query({ { 3, 1124, 779, 0 } }) end -- herb needing 300 skill
        return nil
    end
    if sql:find("spell_ranks") then return nil end
    if sql:find("spell_script_names") then
        return sql:find("%-?6666") and query({ { 1 } }) or nil
    end
    if sql:find("gameobject_loot_template") then
        return query({ { 2447, 100, 0, 1, 3 }, { 765, 50, 1, 1, 1 }, { 2449, 50, 1, 1, 1 } })
    end
    if sql:find("areatrigger_teleport") then
        return query({ { 1 } })
    end
    return nil
end

local PEV, CEV, SEV, LEV = {}, {}, {}, {}
function RegisterPlayerEvent(id, fn) PEV[id] = PEV[id] or {}; table.insert(PEV[id], fn) end
function RegisterAllCreatureEvent(id, fn) CEV[id] = CEV[id] or {}; table.insert(CEV[id], fn) end
function RegisterServerEvent(id, fn) SEV[id] = SEV[id] or {}; table.insert(SEV[id], fn) end
function CreateLuaEvent(fn, d, r) table.insert(LEV, fn) end
local SI = {
    HasEffect = function(_, e) return e == 98 end,
    IsPositive = function() return false end,
}
function GetSpellInfo(id) return SI end

-- Engine stub ----------------------------------------------------------------------------------
local Q, DMG, HEAL, CASTS, PERM = {}, {}, {}, {}, {}
local SHAPE_ID = { heal = 1, knock_1 = 2, knock_2 = 3, knock_3 = 4, knock_4 = 5, immune_knockback = 6,
    immune_disorient = 7 }
local INSTANT = { heal = true, mot_lift = true, mot_drift = true, mot_nuke_physical = true, mot_nuke_fire = true,
    mot_nuke_frost = true }
local SHAPES = {}
RUSTWRATH_ALCHEMY_EFFECTS = {
    define = function(id, apply, ward) assert(not Q[id], "dup define " .. id); Q[id] = { apply = apply, ward = ward } end,
    shape = function(s)
        assert(s.id >= 858400 and s.id <= 858499, "id " .. s.id)
        assert(not SHAPE_ID[s.key], "dup key " .. s.key)
        assert(not SHAPES[s.id], "dup id " .. s.id)
        assert(s.from, "no clone for " .. s.key)
        if s.display then assert(type(s.display[1]) == "string" and type(s.display[2]) == "string", "display " .. s.key) end
        SHAPES[s.id] = s.key
        SHAPE_ID[s.key] = s.id
    end,
    on_damage = function(fn) table.insert(DMG, fn) end,
    on_heal = function(fn) table.insert(HEAL, fn) end,
    pct = function(s, per, cap) return math.min(cap or 80, s * per) end,
    SHAPE_ID = SHAPE_ID,
    CLONE = { self_aura = 851500, dot = 854500, hot = 856000, nuke = 856500, heal = 857000 },
}
local E = RUSTWRATH_ALCHEMY_EFFECTS
RUSTWRATH_ALCHEMY_DATA = { effects = { { id = "warmth" } } }

-- Units ----------------------------------------------------------------------------------------
local UNITS, EVENTS, NEXT_EV = {}, {}, 1
local TELEPORTS, PUSHES, MOVES = 0, 0, 0
local MAP = {}
MAP.GetWorldObject = function(_, g) if g == nil then return nil end return UNITS[tonumber(tostring(g))] end
MAP.GetHeight = function(_, x, y, ph) assert(type(ph) == "number"); return HEIGHT_FN and HEIGHT_FN(x, y) or -1 end
MAP.IsDungeon = function() return IN_DUNGEON or false end
MAP.IsRaid = function() return false end
MAP.IsBattleground = function() return false end
MAP.IsArena = function() return false end
local ONLINE = {}
function GetPlayersInWorld() return ONLINE end
local M, PONLY, CONLY = {}, {}, {}
for _, n in ipairs({ "IsFalling", "GetSelection", "GetDrunkValue", "SetDrunkValue", "HasSkill", "AddItem",
    "GetItemCount", "GetEquippedItemBySlot", "IsMoving", "GetSkillValue", "IsInSameRaidWith",
    "IsInSameGroupWith" }) do PONLY[n] = true end
for _, n in ipairs({ "IsWorldBoss", "IsDungeonBoss", "IsTrigger", "SetHover", "SetDisableGravity" }) do CONLY[n] = true end
local function new_unit(t, x, y)
    local u = setmetatable({ t = t, g = #UNITS + 1, hp = 1000, max = 1000, x = x or 0, y = y or 0, z = 0, o = 0,
        auras = {}, power = 500, entry = 100, dead = false, faction = 1, phase = 1, drunk = 0, items = {},
        follow = false, falling = false }, {
        __index = function(self, k)
            local f = M[k]
            if not f then error("missing method " .. k, 2) end
            if PONLY[k] and self.t ~= 4 then error("player-only method " .. k .. " on a creature", 2) end
            if CONLY[k] and self.t ~= 3 then error("creature-only method " .. k .. " on a player", 2) end
            return f
        end })
    UNITS[u.g] = u
    return u
end
E.cast = function(u, k, amount, ms)
    assert(SHAPE_ID[k], "unknown shape " .. tostring(k))
    assert(type(amount) == "number", "amount for " .. k)
    table.insert(CASTS, k)
    if not INSTANT[k] and (not ms or ms <= 0) then
        PERM[k] = (PERM[k] or 0) + 1
    end
    if u.dead then return false end
    local id = SHAPE_ID[k]
    if k:find("nuke") then
        local out = math.floor(amount)
        for _, fn in ipairs(DMG) do local r = fn(u, u, out); if r then out = r end end
        u.hp = math.max(0, u.hp - out)
    elseif k == "heal" then
        for _, fn in ipairs(HEAL) do fn(u, u, math.floor(amount)) end
    elseif not INSTANT[k] then
        u.auras[id] = { dur = ms, stacks = 1 }
    end
    return true
end
local function aura_obj(a)
    return { SetStackAmount = function(_, n) a.stacks = n end, SetDuration = function(_, d) a.dur = d end,
        SetMaxDuration = function(_, d) a.max = d end }
end
function M.GetGUID(u) return u.g end
function M.GetTypeId(u) return u.t end
function M.GetX(u) return u.x end
function M.GetY(u) return u.y end
function M.GetZ(u) return u.z end
function M.GetO(u) return u.o end
function M.GetMapId(u) return 0 end
function M.GetZoneId(u) return 12 end
function M.GetMap(u) return MAP end
function M.GetPhaseMask(u) return u.phase end
function M.SetPhaseMask(u, p, upd) assert(type(p) == "number" and upd == true); u.phase = p end
function M.RegisterEvent(u, fn, d, r)
    assert(type(d) == "number" and d >= 1, "event delay")
    local id = NEXT_EV; NEXT_EV = NEXT_EV + 1; EVENTS[id] = { u = u, fn = fn, reps = r or 1 }; return id
end
function M.RemoveEventById(u, id) EVENTS[id] = nil end
function M.GetHealth(u) return u.hp end
function M.GetMaxHealth(u) return u.max end
function M.SetHealth(u, h) assert(h >= 0); u.hp = h end
function M.GetPowerType(u) return 0 end
function M.GetPower(u, t) return u.power end
function M.SetPower(u, n, t) u.power = n end
function M.IsDead(u) return u.dead end
function M.GetAura(u, id) local a = u.auras[id]; if not a then return nil end return aura_obj(a) end
function M.HasAura(u, id) return u.auras[id] ~= nil end
function M.RemoveAura(u, id) u.auras[id] = nil end
function M.AddAura(u, id, t) t.auras[id] = { dur = -1 }; return aura_obj(t.auras[id]) end
-- hostile: 0 both, 1 hostile, 2 friendly (faction equality stands in for reactions; faction 3 is a
-- neutral town NPC: neither hostile nor friendly to anyone).
local function hostile_ok(u, x, h)
    h = h or 0
    if h == 0 then return true end
    if h == 1 then return x.faction ~= u.faction and x.faction ~= 3 and u.faction ~= 3 end
    return x.faction == u.faction
end
function M.GetPlayersInRange(u, r, h) local o = {} for _, x in pairs(UNITS) do if x.t == 4 and x ~= u and not x.dead and hostile_ok(u, x, h) then table.insert(o, x) end end return o end
function M.GetCreaturesInRange(u, r, e, h) local o = {} for _, x in pairs(UNITS) do if x.t == 3 and x ~= u and not x.dead and (not e or e == 0 or x.entry == e) and hostile_ok(u, x, h) then table.insert(o, x) end end return o end
function M.GetTransport(u) return rawget(u, "transport") end
function M.GetOwner(u) local o = rawget(u, "owner"); return o and UNITS[o] or nil end
function M.IsInSameRaidWith(u, o) return rawget(u, "group") ~= nil and rawget(u, "group") == rawget(o, "group") end
function M.IsInSameGroupWith(u, o) return rawget(u, "group") ~= nil and rawget(u, "group") == rawget(o, "group") end
function M.GetSkillValue(u, s) return rawget(u, "skill") or 1 end
function M.GetFriendlyUnitsInRange(u) local o = {} for _, x in pairs(UNITS) do if x ~= u and x.faction == u.faction and not x.dead then table.insert(o, x) end end return o end
function M.GetUnfriendlyUnitsInRange(u) local o = {} for _, x in pairs(UNITS) do if x ~= u and x.faction ~= u.faction and not x.dead then table.insert(o, x) end end return o end
local GOS = {}
function M.GetGameObjectsInRange(u, r)
    local o = {}
    for _, g in ipairs(GOS) do
        if math.sqrt((u.x - g.x) ^ 2 + (u.y - g.y) ^ 2) <= r then table.insert(o, g) end
    end
    return o
end
function M.GetEntry(u) return u.entry end
function M.IsTrigger(u) return u.entry == 12999 end
function M.SendBroadcastMessage(u, s) assert(u.t == 4); table.insert(LOG, "MSG " .. s) end
function M.GetName(u) return "Unit" .. u.g end
function M.IsWorldBoss() return false end
function M.IsDungeonBoss() return false end
function M.GetDistance(u, o) return math.sqrt((u.x - o.x) ^ 2 + (u.y - o.y) ^ 2) end
function M.SpawnCreature(u, e, x, y, z, o, kind, ms) assert(kind == 3 and ms > 0); local c = new_unit(3, x, y); c.entry = e; return c end
function M.SetFaction(u, f) u.faction = f end
function M.GetFaction(u) return u.faction end
function M.CastSpell(u, t, id, trig) assert(t and id and trig == true) end
function M.CastSpellAoF(u, x, y, z, id, trig) assert(type(x) == "number" and type(z) == "number" and trig == true); PUSHES = PUSHES + 1 end
function M.NearTeleport(u, x, y, z, o)
    assert(type(x) == "number" and type(y) == "number" and type(z) == "number" and type(o) == "number", "teleport args")
    TELEPORTS = TELEPORTS + 1; u.x, u.y, u.z, u.o = x, y, z, o
end
function M.GetRelativePoint(u, d, a) return u.x + d * math.cos(u.o + a), u.y + d * math.sin(u.o + a), u.z end
function M.IsWithinLoS(u, x, y, z)
    if type(x) == "table" then return not (LOS_BLOCK and LOS_BLOCK(x.x, x.y)) end
    assert(type(z) == "number"); return not (LOS_BLOCK and LOS_BLOCK(x, y))
end
function M.HasUnitState(u, s) return false end
function M.IsOnVehicle(u) return false end
function M.IsInWater(u) return false end
function M.IsInCombat(u) return true end
function M.GetVictim(u) return u.t == 3 and UNITS[1] or UNITS[2] end
function M.GetSpeed(u, t) assert(t == 1); return 7 end
function M.GetSpeedRate(u, t) assert(t == 1); return u.g == 2 and 1.2 or 1 end
function M.MoveTo(u, id, x, y, z, gen) assert(type(z) == "number"); MOVES = MOVES + 1 end
function M.MoveChase(u, t) assert(t); MOVES = MOVES + 1 end
function M.MoveFollow(u, t, d, a) assert(t and d and a); u.follow = true; MOVES = MOVES + 1 end
function M.MoveExpire(u, r) u.follow = false end
function M.GetMovementType(u) return u.follow and 14 or 5 end
function M.GetClass(u) return 1 end
function M.GetPetGUID(u) return 3 end
function M.GetOwnerGUID(u) return 0 end
function M.IsInFront(u, o, arc) return true end
-- player-only
function M.IsFalling(u) return u.falling or false end
function M.GetSelection(u) return UNITS[3] end
function M.GetDrunkValue(u) return u.drunk end
function M.SetDrunkValue(u, v) assert(v >= 0 and v <= 100); u.drunk = v end
function M.HasSkill(u, s) return true end
function M.AddItem(u, e, n) assert(e and n >= 1); u.items[e] = (u.items[e] or 0) + n end
function M.GetItemCount(u, e) return u.items[e] or 0 end
function M.GetEquippedItemBySlot(u, s) return { GetClass = function() return 4 end, GetSubClass = function() return 4 end } end

local function go(entry, x, y)
    local g = { entry = entry, state = 1, x = x, y = y, z = 0 }
    g.GetEntry = function() return entry end
    g.IsSpawned = function() return true end
    g.GetLootState = function() return g.state end
    g.SetLootState = function(_, s) g.state = s end
    g.UseDoorOrButton = function(_, d) g.used = true end
    g.GetName = function() return entry == 500 and "Door" or "Peacebloom" end
    g.GetLootRecipient = function() return nil end
    g.IsWithinLoS = function() return true end
    return g
end
GOS = { go(500, 1000, 0), go(501, 20, 1) }

-- Catch undefined globals from here on.
setmetatable(_G, { __index = function(_, k) error("undefined global " .. tostring(k), 2) end,
    __newindex = function(t, k, v) error("new global " .. tostring(k), 2) end })

local path = "D:/Projects/wow/worktrees/h01-finish/integrations/ale/rustwrath_alchemy_w3_motion.lua"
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
            if ev then
                ev.fn(id, 0, ev.reps, ev.u)
                if EVENTS[id] then
                    ev.reps = ev.reps - 1
                    if ev.reps <= 0 then EVENTS[id] = nil end
                end
            end
        end
    end
end
local function dmg(a, v, n)
    local out = n
    for _, fn in ipairs(DMG) do local r = fn(a, v, out); if r then out = r end end
    v.hp = math.max(0, v.hp - out)
    if v.hp <= 0 then v.dead = true end
    return out
end
local function healf(h, r, n)
    local before = r.hp; r.hp = math.min(r.max, r.hp + n); local g = r.hp - before
    for _, fn in ipairs(HEAL) do fn(h, r, g) end
end
local SPELL = { GetEntry = function() return 12294 end, GetTargetDest = function() return 1, 1, 0 end,
    GetTarget = function() return UNITS[1] end }
local SPELL_NODEST = { GetEntry = function() return 133 end, GetTargetDest = function(self) return self, nil, nil end,
    GetTarget = function() return nil end }

local player = new_unit(4, 0, 0) -- 1
local ally = new_unit(4, 2, 0) -- 2: the brewer
local mob = new_unit(3, 3, 0) -- 3
local mob2 = new_unit(3, 6, 0) -- 4
mob.faction, mob2.faction = 2, 2

local ids = {}
for id in pairs(Q) do table.insert(ids, id) end
table.sort(ids)
print("effects defined: " .. #ids)
local rows = 0
for _, r in ipairs(RUSTWRATH_ALCHEMY_DATA.effects) do
    if r.id ~= "warmth" then
        rows = rows + 1
        assert(#r.id <= 32, "id too long " .. r.id)
        assert(Q[r.id], "row without behaviour " .. r.id)
        local ok_anchor = ({ heat = 1, cold = 1, storm = 1, earth = 1, life = 1, decay = 1, motion = 1, light = 1,
            shadow = 1, mind = 1, time = 1, law = 1, chaos = 1 })[r.anchor]
        assert(ok_anchor, "bad anchor " .. r.id)
        assert(type(r.harmful) == "boolean", "harmful flag " .. r.id)
    end
end
print("data rows: " .. rows)

local fails = 0
local trig_results = {}
for _, id in ipairs(ids) do
    for _, mode in ipairs({ "apply", "ward" }) do
        local fn = Q[id][mode]
        if fn then
            for _, target in ipairs({ mob, player }) do
                for _, brew in ipairs({ { source = { x = 1, y = 1, z = 0 }, by = ally.g }, { by = target.g } }) do
                    for _, u in pairs(UNITS) do
                        if u.g <= 4 then
                            u.dead, u.hp, u.falling = false, 1000, false
                        end
                    end
                    target.x, target.y, target.z, target.o = 0, 0, 0, 0
                    mob2.x, mob2.y = 6, 0
                    local ok, err = pcall(function()
                        fn(target, 5, 50, 30000, brew)
                        tick(2)
                        -- walk out of every area and back, turn, fall
                        for step = 1, 8 do
                            target.x = target.x + (step == 2 and 30 or 6)
                            -- the other mob walks toward the target
                            local fx, fy = target.x - mob2.x, target.y - mob2.y
                            local fl = math.max(0.1, math.sqrt(fx * fx + fy * fy))
                            mob2.x, mob2.y = mob2.x + fx / fl * 1.5, mob2.y + fy / fl * 1.5
                            target.o = target.o + 0.5
                            if target.t == 4 then target.falling = (step % 3 == 1); target.z = target.falling and 8 or 0 end
                            tick(1)
                        end
                        target.x = 1; target.y = 1
                        tick(2)
                        for _, e in ipairs({ 24, 7, 101, 43, 72, 78 }) do
                            PEV[24][1](24, player, e, 0, mob.g)
                            PEV[24][1](24, ally, e, 0, player.g)
                        end
                        PEV[5][1](5, player, SPELL, false)
                        PEV[5][1](5, player, SPELL_NODEST, false)
                        local r = SEV[24][1](24, player, 45)
                        assert(type(r) == "boolean", "area trigger hook returned " .. type(r))
                        trig_results[tostring(r)] = (trig_results[tostring(r)] or 0) + 1
                        SEV[25][1](25, 12, 4, 0.5)
                        PEV[69][1](69, player, mob, 50)
                        CEV[10][1](10, mob, player, 50)
                        PEV[3][1](3, player)
                        tick(2)
                        dmg(ally, target, 100)
                        dmg(mob, target, 100)
                        dmg(target, mob2, 100)
                        healf(ally, target, 300)
                        tick(3)
                        dmg(mob, target, 5000) -- lethal
                        target.dead = target.hp <= 0
                        tick(80)
                        LEV[1]()
                        SEV[25][1](25, 12, 0, 0)
                    end)
                    if not ok then
                        fails = fails + 1
                        print("FAIL " .. id .. " " .. mode .. " on " .. (target.t == 4 and "player" or "creature") .. ": " .. tostring(err))
                    end
                    -- let everything finish
                    T = T + 700000
                    tick(3)
                    LEV[1]()
                    for _, u in pairs(UNITS) do u.auras = {} end
                end
            end
        end
    end
end
-- Focused: Any Door through a door gameobject.
do
    player.dead, player.x, player.y = false, 0, 0
    Q.any_door.apply(player, 5, 50, 30000, {})
    player.x = 999
    tick(2)
    if not (player.x == 0 and player.y == 0) then
        fails = fails + 1
        print("FAIL any_door: the door did not lead home (x=" .. player.x .. ")")
    else
        print("any_door via door: ok")
    end
    T = T + 700000
    tick(2)
    -- and through a portal (teleporting area trigger)
    player.x, player.y = 0, 0
    Q.any_door.apply(player, 5, 50, 30000, {})
    player.x = 500
    local r = SEV[24][1](24, player, 45)
    tick(1)
    if r ~= true or player.x ~= 0 then
        fails = fails + 1
        print("FAIL any_door portal: returned " .. tostring(r) .. ", x=" .. player.x)
    else
        print("any_door via portal: ok (trigger taken over)")
    end
    local r2 = SEV[24][1](24, player, 45)
    print("area trigger after use: " .. tostring(r2))
    if r2 ~= false then fails = fails + 1 end
    T = T + 700000
    tick(2)
end

-- Focused checks for the review fixes -----------------------------------------------------------
local function check(name, cond, detail)
    if cond then
        print("ok   " .. name)
    else
        fails = fails + 1
        print("FAIL " .. name .. (detail and (": " .. detail) or ""))
    end
end
local function reset()
    T = T + 700000
    tick(3)
    LEV[1]()
    for _, u in pairs(UNITS) do
        if u.g <= 4 then
            u.auras, u.dead, u.hp, u.x, u.y, u.z, u.o, u.phase, u.drunk = {}, false, 1000, 0, 0, 0, 0, 1, 0
        end
    end
    mob.x, mob2.x = 3, 6
    HEIGHT_FN, IN_DUNGEON, LOS_BLOCK = nil, nil, nil
end
local BALL = 536870912
do -- Lost-Hope Ball: logout mid-dance, login with the bit, both back to phase 1.
    reset()
    Q.lost_hope_ball.apply(player, 5, 50, 30000, {})
    for _ = 1, 8 do
        if player.phase == BALL then break end
        tick(1) -- this harness fires every timer each tick: catch the dance before its return timer
    end
    check("ball: player slips into the private phase", player.phase == BALL, "phase " .. player.phase)
    PEV[4][1](4, player)
    check("ball: logout restores the phase", player.phase == 1, "phase " .. player.phase)
    check("ball: logout lifts the stun", not player.auras[E.SHAPE_ID.mot_ball_stun])
    tick(20)
    check("ball: no dance after logout", player.phase == 1, "phase " .. player.phase)
    reset()
    player.phase = BALL
    PEV[3][1](3, player)
    check("ball: login clears a stray phase bit", player.phase == 1)
end
do -- Leshy's Path: logout restores the drunk value.
    reset()
    player.drunk = 10
    Q.leshys_path.apply(player, 5, 50, 30000, {})
    tick(1)
    check("leshy: drunk while it runs", player.drunk >= 40, "drunk " .. player.drunk)
    PEV[4][1](4, player)
    check("leshy: logout restores drunk", player.drunk == 10, "drunk " .. player.drunk)
end
do -- Rain Stair: flight ends softly on logout, on login with a stray aura, and above the ceiling.
    reset()
    SEV[25][1](25, 12, 4, 0.5)
    Q.rain_stair.apply(player, 5, 50, 30000, {})
    tick(3)
    local fly, feather = E.SHAPE_ID.mot_fly, E.SHAPE_ID.mot_feather
    check("rain: flying in the rain", player.auras[fly] ~= nil)
    player.z = 80
    tick(3)
    check("rain: ceiling drops the flight", player.auras[fly] == nil and player.auras[feather] ~= nil)
    player.z = 5
    tick(3)
    check("rain: flight back under the ceiling", player.auras[fly] ~= nil)
    PEV[4][1](4, player)
    check("rain: logout trades flight for a slow fall", player.auras[fly] == nil and player.auras[feather] ~= nil)
    reset()
    player.auras[fly] = { dur = 300000 }
    PEV[3][1](3, player)
    check("rain: login with a stray fly aura lands softly", player.auras[fly] == nil and player.auras[feather] ~= nil)
    SEV[25][1](25, 12, 0, 0)
end
do -- Far Hand: locked chest, locked door, under-skilled herb: nothing granted, nothing opened.
    reset()
    local saved = GOS
    local chest, door, herb = go(502, 5, 0), go(503, 6, 0), go(504, 7, 0)
    chest.GetName = function() return "Locked Chest" end
    GOS = { chest, door, herb }
    player.items = {}
    Q.far_hand.apply(player, 5, 50, 30000, {})
    PEV[24][1](24, player, 72, 0, nil)
    tick(1)
    check("far hand: no items from chest or high herb", next(player.items) == nil)
    check("far hand: locked door stays shut", not door.used)
    check("far hand: chest untouched", chest.state == 1 and herb.state == 1)
    GOS = { go(501, 5, 0) }
    T = T + 4000
    player.skill = 1
    PEV[24][1](24, player, 72, 0, nil)
    tick(1)
    check("far hand: a skill-0 herb is gathered", player.items[2447] ~= nil and GOS[1].state == 3)
    GOS = saved
end
do -- Wraparound: the far side under a hill is never a destination; the near side stands in.
    reset()
    HEIGHT_FN = function(x, y) return x < -5 and 60 or -1 end
    Q.wraparound_border.apply(player, 5, 50, 30000, { source = { x = 0, y = 0, z = 0 } })
    tick(1)
    player.x = 22
    tick(1)
    check("wrap: not teleported under the hill", not (player.x < -5 and player.z < 59), "x " .. player.x .. " z " .. player.z)
    reset()
    IN_DUNGEON = true
    HEIGHT_FN = function() return -200000 end
    Q.black_barn.apply(player, 5, 50, 30000, {})
    tick(30)
    check("barn: no far spot without terrain", math.abs(player.x) < 10, "x " .. player.x)
end
do -- Friendly world NPCs are never moved.
    reset()
    local npc = new_unit(3, 1, 0)
    npc.faction = 1 -- friendly town NPC, no owner
    Q.anchor_travel.apply(player, 5, 50, 30000, {})
    player.x, npc.x = 30, 31
    PEV[24][1](24, player, 101, 0, nil)
    tick(1)
    check("anchor: a friendly NPC is not dragged", npc.x == 31, "npc x " .. npc.x)
    reset()
    npc.x = 5
    Q.clap_swap.apply(player, 5, 50, 30000, { by = player.g })
    PEV[24][1](24, player, 24, 0, npc.g)
    tick(1)
    check("clap: a friendly NPC is not swapped", npc.x == 5 and player.x == 0)
    PEV[24][1](24, player, 24, 0, mob.g)
    tick(1)
    check("clap: a hostile mob in sight is swapped", player.x == 3)
    reset()
    npc.x, mob.x, mob2.x = 2, 200, 200
    Q.red_gate.apply(player, 5, 50, 30000, {})
    tick(1)
    player.x = 40
    tick(1)
    check("red gate: no friendly key (the loop holds only for its time)", not npc.auras[E.SHAPE_ID.mot_mk_gatekey])
    npc.dead = true
end
do -- Pulse Markers: a scripted spell never echoes from the stake.
    reset()
    local echoed = 0
    local old = M.CastSpell
    M.CastSpell = function(u, t, id, trig) echoed = echoed + 1 end
    Q.pulse_markers.apply(player, 5, 50, 30000, {})
    local S6666 = { GetEntry = function() return 6666 end, GetTargetDest = function() return 0, 0, 0 end,
        GetTarget = function() return nil end }
    PEV[5][1](5, player, S6666, false)
    tick(2)
    check("pulse: scripted spell not echoed", echoed == 0)
    M.CastSpell = old
end

local perm = {}
for k, n in pairs(PERM) do table.insert(perm, k .. ":" .. n) end
print("permanent aura casts (must be none): " .. table.concat(perm, " "))
if #perm > 0 then fails = fails + 1 end
print("area trigger results: true=" .. tostring(trig_results["true"]) .. " false=" .. tostring(trig_results["false"]))
print("failures: " .. fails .. ", casts: " .. #CASTS .. ", teleports: " .. TELEPORTS .. ", pushes: " .. PUSHES
    .. ", moves: " .. MOVES .. ", log lines: " .. #LOG .. ", sql: " .. #SQL)
local seen = {}
for _, c in ipairs(CASTS) do seen[c] = (seen[c] or 0) + 1 end
local ks = {}
for k, n in pairs(seen) do table.insert(ks, k .. ":" .. n) end
table.sort(ks)
print(table.concat(ks, " "))
local unused = {}
for k, id in pairs(SHAPE_ID) do if id >= 858400 and not seen[k] then table.insert(unused, k) end end
table.sort(unused)
print("shapes never cast: " .. table.concat(unused, " "))
local msgs = {}
for _, l in ipairs(LOG) do msgs[l] = (msgs[l] or 0) + 1 end
local ml = {}
for l, n in pairs(msgs) do table.insert(ml, n .. "x " .. l) end
table.sort(ml)
for _, l in ipairs(ml) do print(l) end
