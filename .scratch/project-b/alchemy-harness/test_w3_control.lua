-- Mock harness for rustwrath_alchemy_w3_control.lua (Lua 5.3 runner): stubs ALE, runs every effect
-- (apply and ward) on a creature and a player, with and without a known brewer, then drives hooks
-- and timers.
bit32 = {
    band = function(a, b) return math.floor(a) & math.floor(b) end,
    bor = function(a, b) return math.floor(a) | math.floor(b) end,
}
local T = 100000
function GetCurrTime() return T end
local LOG = {}
function PrintInfo(s) print("INFO " .. s) end
local QUERIES = 0
function WorldDBQuery(sql)
    QUERIES = QUERIES + 1
    if sql:find("creature_template") then
        local rows = { { 7269, 10, 30 }, { 10876, 1, 80 } }
        local i = 1
        return {
            GetUInt32 = function(_, c) return rows[i][c + 1] end,
            NextRow = function() i = i + 1; return rows[i] ~= nil end,
        }
    end
    return nil
end
local PEV, CEV, LEV, SEV = {}, {}, {}, {}
local function reg(tbl, id, fn)
    tbl[id] = tbl[id] or {}
    table.insert(tbl[id], fn)
    return function()
        for i, f in ipairs(tbl[id]) do if f == fn then table.remove(tbl[id], i) return end end
    end
end
function RegisterPlayerEvent(id, fn) return reg(PEV, id, fn) end
function RegisterAllCreatureEvent(id, fn) return reg(CEV, id, fn) end
function RegisterServerEvent(id, fn) return reg(SEV, id, fn) end
function CreateLuaEvent(fn, d, r) table.insert(LEV, fn) end
-- Fires every hook registered for `id` (none registered: nothing happens).
local function fire(tbl, id, ...)
    for _, fn in ipairs(tbl[id] or {}) do fn(id, ...) end
end
local MECH = 4096 -- stun
local SI = {
    GetAllEffectsMechanicMask = function() return MECH end,
    IsPositive = function() return false end,
    GetName = function() return "Stun" end,
}
function GetSpellInfo(id) return SI end

-- Engine stub ----------------------------------------------------------------------------------------
local Q, DMG, CASTS, KNOCKS = {}, {}, {}, 0
local SHAPE_ID = {}
local ENGINE_KEYS = { "slow", "speed", "heal", "dmg_done_pct", "water_breathing", "immune_root", "immune_stun",
    "immune_sleep", "immune_fear", "immune_disorient", "melee_haste", "spell_power", "mana_regen", "fear",
    "confuse", "root", "stun" }
for i, k in ipairs(ENGINE_KEYS) do SHAPE_ID[k] = 858000 + i end
local IDS = {}
RUSTWRATH_ALCHEMY_EFFECTS = {
    define = function(id, apply, ward)
        assert(type(apply) == "function", "define " .. id .. " without apply")
        Q[id] = { apply = apply, ward = ward }
    end,
    shape = function(s)
        assert(s.id >= 858500 and s.id <= 858599, "id " .. s.id)
        assert(not SHAPE_ID[s.key], "dup key " .. s.key)
        assert(not IDS[s.id], "dup id " .. s.id)
        IDS[s.id] = true
        SHAPE_ID[s.key] = s.id
    end,
    on_damage = function(fn) table.insert(DMG, fn) end,
    on_heal = function() error("this wave registers no heal handler") end,
    pct = function(s, per, cap) return math.min(cap or 80, s * per) end,
    knock = function(u, s, brew, shift, forward) KNOCKS = KNOCKS + 1 end,
    SHAPE_ID = SHAPE_ID,
    CLONE = { self_aura = 851500, dot = 854500, hot = 856000, nuke = 856500, heal = 857000 },
}
local E = RUSTWRATH_ALCHEMY_EFFECTS
RUSTWRATH_ALCHEMY_DATA = { effects = { { id = "warmth" } } }

-- Units ------------------------------------------------------------------------------------------------
local UNITS, EVENTS, NEXT_EV = {}, {}, 1
local MAP = {}
MAP.GetWorldObject = function(_, g) return UNITS[tonumber(g)] end
MAP.GetHeight = function(_, x, y, pm) return (x + y) % 7 end
local M = {}
local function new_unit(t, x, y)
    local u = setmetatable({ t = t, g = #UNITS + 1, hp = 1000, max = 1000, x = x or 0, y = y or 0, z = 0, o = 0,
        auras = {}, mana = 500, entry = 100, dead = false, faction = 1, react = 2, phase = 1, stand = 0 },
        { __index = function(self, k)
            local f = M[k]
            if not f then error("missing method " .. k, 2) end
            if (k == "IsMoving" or k == "IsFalling" or k == "IsFlying" or k == "GetSelection" or k == "SummonPlayer")
                and self.t ~= 4 then
                error("player-only method " .. k .. " on a creature", 2)
            end
            if (k == "AttackStart" or k == "SetReactState" or k == "GetReactState" or k == "SetRegeneratingHealth"
                or k == "IsWorldBoss" or k == "IsDungeonBoss" or k == "IsTrigger" or k == "DespawnOrUnsummon"
                or k == "GetHomePosition" or k == "SetUnitFlags" or k == "GetUnitFlags") and self.t ~= 3 then
                error("creature-only method " .. k .. " on a player", 2)
            end
            return f
        end })
    UNITS[u.g] = u
    return u
end
local function aura_obj(u, id)
    local a = u.auras[id]
    if not a then return nil end
    return {
        SetStackAmount = function(_, n) a.stacks = n end,
        GetDuration = function() return a.dur end,
        SetDuration = function(_, d) assert(d and d > 0, "SetDuration " .. tostring(d)); a.dur = d end,
        GetMaxDuration = function() return a.max end,
        SetMaxDuration = function(_, d) assert(d and d > 0, "SetMaxDuration " .. tostring(d)); a.max = d end,
        GetAuraId = function() return id end,
    }
end
E.cast = function(u, key, amount, ms)
    assert(SHAPE_ID[key], "unknown shape " .. tostring(key))
    assert(type(amount) == "number", "amount for " .. key)
    table.insert(CASTS, key)
    if u.dead then return false end
    local id = SHAPE_ID[key]
    if key:find("nuke") then
        for _, fn in ipairs(DMG) do fn(u, u, math.floor(amount)) end
        u.hp = math.max(0, u.hp - amount)
    elseif key ~= "heal" then
        assert(ms and ms > 0, "aura shape " .. key .. " cast with ms " .. tostring(ms))
        u.auras[id] = { dur = ms, max = ms, stacks = 1 }
    end
    return true
end
local DR = {} -- unit g -> count, to exercise DR scaling
function M.CastCustomSpell(c, t, id, trig)
    assert(id and id >= 858500, "custom spell id " .. tostring(id))
    DR[t.g] = (DR[t.g] or 0) + 1
    local lvl = (DR[t.g] - 1) % 5
    if lvl == 4 then return end -- immune
    local d = 10000 / (2 ^ lvl)
    t.auras[id] = { dur = d, max = d, stacks = 1 }
end
function M.GetGUID(u) return u.g end
function M.GetTypeId(u) return u.t end
function M.GetX(u) return u.x end
function M.GetY(u) return u.y end
function M.GetZ(u) return u.z end
function M.GetO(u) return u.o end
function M.GetMapId(u) return 0 end
function M.GetMap(u) return MAP end
function M.GetZoneId(u) return 12 end
function M.GetPhaseMask(u) return u.phase end
function M.SetPhaseMask(u, p) u.phase = p end
function M.RegisterEvent(u, fn, d, r) local id = NEXT_EV; NEXT_EV = NEXT_EV + 1; EVENTS[id] = { u = u, fn = fn, reps = r or 1 }; return id end
function M.RemoveEventById(u, id) EVENTS[id] = nil end
function M.GetHealth(u) return u.hp end
function M.GetMaxHealth(u) return u.max end
function M.SetHealth(u, h) u.hp = h end
function M.HealthBelowPct(u, p) return u.hp * 100 / u.max < p end
function M.IsDead(u) return u.dead end
function M.GetAura(u, id) return aura_obj(u, id) end
function M.AddAura(u, id, t) t.auras[id] = { dur = 10000, max = 10000, stacks = 1 }; return aura_obj(t, id) end
function M.HasAura(u, id) return u.auras[id] ~= nil end
function M.RemoveAura(u, id) assert(id, "RemoveAura(nil)"); u.auras[id] = nil end
local function side_ok(u, x, hostile)
    if hostile == 1 then return x.faction ~= u.faction end
    if hostile == 2 then return x.faction == u.faction end
    return true
end
function M.GetPlayersInRange(u, r, hostile) local o = {} for _, x in pairs(UNITS) do if x.t == 4 and x ~= u and side_ok(u, x, hostile) then table.insert(o, x) end end return o end
function M.GetCreaturesInRange(u, r, entry, hostile) local o = {} for _, x in pairs(UNITS) do if x.t == 3 and x ~= u and side_ok(u, x, hostile) then table.insert(o, x) end end return o end
function M.GetFriendlyUnitsInRange(u) local o = {} for _, x in pairs(UNITS) do if x ~= u and x.faction == u.faction then table.insert(o, x) end end return o end
function M.GetUnfriendlyUnitsInRange(u) local o = {} for _, x in pairs(UNITS) do if x ~= u and x.faction ~= u.faction then table.insert(o, x) end end return o end
function M.GetEntry(u) return u.entry end
function M.IsTrigger(u) return u.entry == 12999 end
function M.SendUnitEmote(u, s) table.insert(LOG, "EMOTE " .. s) end
function M.SendUnitSay(u, s, l) assert(type(l) == "number", "SendUnitSay language"); table.insert(LOG, "SAY " .. s) end
function M.SendBroadcastMessage(u, s) table.insert(LOG, "MSG " .. s) end
function M.GetName(u) return u.entry == 7269 and "Scarab" or ("Unit" .. u.g) end
function M.IsWorldBoss() return false end
function M.IsDungeonBoss() return false end
function M.GetDistance(u, o) return math.sqrt((u.x - o.x) ^ 2 + (u.y - o.y) ^ 2) end
function M.IsWithinLoS() return true end
function M.IsInFront(u, o, arc) return true end
function M.SpawnCreature(u, e, x, y, z, o, kind, ms) assert(kind and ms, "spawn type/timer"); local c = new_unit(3, x, y); c.entry = e; return c end
function M.SetFaction(u, f) assert(type(f) == "number", "faction"); u.faction = f end
function M.GetFaction(u) return u.faction end
function M.SetReactState(u, r) assert(type(r) == "number", "react " .. tostring(r)); u.react = r end
function M.GetReactState(u) return u.react end
function M.SetUnitFlags(u, f) u.flags = f end
function M.GetUnitFlags(u) return rawget(u, "flags") or 0 end
function M.DespawnOrUnsummon(u) UNITS[u.g] = nil end
function M.IsCasting(u) return u.casting or false end
function M.InterruptSpell(u, t) assert(t == 1); u.casting = false end
function M.IsInWater(u) return u.water or false end
function M.IsRooted(u) return false end
function M.IsFalling(u) local f = not rawget(u, "fall"); rawset(u, "fall", f); return f end
function M.GetVictim(u) return UNITS[2] end
function M.GetSelection(u) return UNITS[2] end
function M.GetLevel(u) return 20 end
function M.GetMaxPower(u, p) return 500 end
function M.GetPower(u, p) return u.mana end
function M.ModifyPower(u, n, p) assert(p == 0); u.mana = u.mana + n end
function M.EmoteState(u, e) assert(type(e) == "number") end
function M.SetStandState(u, s) u.stand = s end
function M.MoveTo(u, id, x, y, z) assert(u.t == 3, "MoveTo on a player"); assert(x and y and z, "MoveTo coords") end
function M.MoveFollow(u, t, d, a) assert(u.t == 3, "MoveFollow on a player") end
function M.MoveHome(u) assert(u.t == 3, "MoveHome on a player") end
function M.MoveRandom(u) assert(u.t == 3, "MoveRandom on a player") end
function M.MoveClear(u) end
function M.MoveFleeing(u, t, ms) assert(u.t == 3, "MoveFleeing on a player") end
function M.AttackStart(u, t) assert(t, "AttackStart nil") end
function M.AttackStop(u) return true end
function M.ClearThreatList(u) end
function M.ClearThreat(u, t) assert(t) end
function M.ClearInCombat(u) end
function M.IsInCombat(u) return false end
function M.IsCharmed(u) return false end
function M.GetOwner(u) return nil end
function M.SetFacing(u, o) u.o = o end
function M.SetFacingToObject(u, o) assert(o) end
function M.CastSpellAoF(u, x, y, z, id, trig) assert(id and trig ~= nil) end
function M.SetRegeneratingHealth(u, b) assert(type(b) == "boolean", "regen bool"); rawset(u, "regen", b) end
function M.IsRegeneratingHealth(u) assert(u.t == 3, "creature-only IsRegeneratingHealth"); return rawget(u, "regen") ~= false end
function M.GetInstanceId(u) return 0 end
function GetMapById(m, i) assert(m == 0 and i == 0, "GetMapById args"); return MAP end
function M.GetHomePosition(u) return 0, 0, 0, 0 end
function M.HasUnitState(u, s) return s == 128 end
function M.GetRelativePoint(u, d, a) return u.x + d, u.y, u.z end
function M.NearTeleport(u, x, y, z, o) u.x, u.y = x, y end
function M.SummonPlayer(u, s) assert(s) end

setmetatable(_G, { __index = function(_, k) error("undefined global " .. tostring(k), 2) end,
    __newindex = function(t, k, v) error("new global " .. tostring(k), 2) end })

local path = "D:/Projects/wow/worktrees/h01-finish/integrations/ale/rustwrath_alchemy_w3_control.lua"
local chunk = assert(loadfile(path))
chunk()

local function tick(n)
    for _ = 1, n or 1 do
        T = T + 1000
        local ids = {}
        for id in pairs(EVENTS) do table.insert(ids, id) end
        table.sort(ids)
        for _, id in ipairs(ids) do
            local ev = EVENTS[id]
            if ev and UNITS[ev.u.g] then
                ev.fn(id, 0, ev.reps, ev.u)
                if EVENTS[id] then
                    ev.reps = ev.reps - 1
                    if ev.reps <= 0 then EVENTS[id] = nil end
                end
            elseif ev then
                EVENTS[id] = nil
            end
        end
    end
end
local function dmg(a, v, n)
    local out = n
    for _, fn in ipairs(DMG) do local r = fn(a, v, out); if r then out = r end end
    v.hp = math.max(0, v.hp - out)
    return out
end

local player = new_unit(4, 0, 0)    -- g1
local mob = new_unit(3, 3, 0)       -- g2 (everyone's victim / selection)
local mob2 = new_unit(3, 5, 0)      -- g3, the mob's friend
local brewer = new_unit(4, 2, 2)    -- g4
mob.faction, mob2.faction = 14, 14
print("effects defined: " .. (function() local n = 0 for _ in pairs(Q) do n = n + 1 end return n end)())
local ids = {}
for id in pairs(Q) do table.insert(ids, id) end
table.sort(ids)
local fails, runs, zeroed, reversed = 0, 0, 0, 0
for _, id in ipairs(ids) do
    for _, mode in ipairs({ "apply", "ward" }) do
        local fn = Q[id][mode]
        if fn then
            for _, target in ipairs({ mob, player }) do
                for _, brew in ipairs({ { by = brewer.g, brewer = brewer.g, source = { x = 1, y = 1, z = 0 } }, {} }) do
                    runs = runs + 1
                    for _, u in pairs(UNITS) do u.dead, u.hp, u.casting, u.water = false, 1000, false, false end
                    local ok, err = pcall(function()
                        fn(target, 5, 50, 30000, brew)
                        target.x = target.x + 5
                        target.casting = true
                        tick(1)
                        target.water = true
                        if dmg(target, brewer, 100) == 0 then zeroed = zeroed + 1 end
                        dmg(player, target, 100)
                        dmg(target, mob2, 100)
                        for _, h in ipairs(PEV[18]) do
                            local r1, r2 = h(18, brewer, "Kneel and come here", 0, 0)
                            assert(r1 == true, "chat hook must return true")
                            if r2 then reversed = reversed + 1 end
                            local p1, p2 = h(18, target.t == 4 and target or player, "hello", 0, 0); if p2 then reversed = reversed + 1 end
                            assert(p1 == true, "chat hook must return true")
                        end
                        PEV[24][1](24, player, 1, 1, target.g)
                        local stun = { GetAuraId = function() return 858505 end, GetDuration = function() return 3000 end }
                        fire(PEV, 64, target, stun)
                        fire(CEV, 5, mob2, stun)
                        fire(PEV, 67, target, stun, 1)
                        fire(CEV, 8, mob, stun, 1)
                        tick(3)
                        for _ = 1, 12 do dmg(player, target, 30) end
                        tick(45)
                        LEV[1]()
                    end)
                    if not ok then
                        fails = fails + 1
                        print("FAIL " .. id .. " " .. mode .. " on " .. (target.t == 4 and "player" or "creature")
                            .. (brew.by and " (brewer)" or " (no brewer)") .. ": " .. tostring(err))
                    end
                    target.x, target.z = (target == mob) and 3 or 0, 0
                end
            end
        end
    end
end
-- Targeted checks ---------------------------------------------------------------------------------
local function check(name, cond)
    if not cond then fails = fails + 1; print("FAIL check: " .. name) else print("ok   check: " .. name) end
end
tick(120)
for _, u in pairs(UNITS) do u.auras = {} end
local bb = { by = brewer.g, brewer = brewer.g }
-- Bare Brow: the talisman lands on the brewer instead (a player: the backwards-speech fallback).
Q.forehead_talisman.ward(mob, 5, 50, 30000, bb)
Q.forehead_talisman.apply(mob, 5, 50, 30000, bb)
local _, rev = PEV[18][1](18, brewer, "abc", 0, 0)
check("bare brow reflects the talisman to the brewer", rev == "cba")
check("bare brow: the creature is not bound", mob.faction == 14)
-- Dream Vortex: a stun on one unit inside spreads to the others.
for _, u in pairs(UNITS) do u.auras = {} end
mob.x, mob.y, mob2.x, mob2.y, player.x, player.y = 1, 1, 2, 1, 1, 2
check("no aura hooks before a candle or vortex", #(PEV[64] or {}) == 0 and #(CEV[8] or {}) == 0)
player.faction = 2 -- an enemy player inside the vortex
local friend = new_unit(4, 1, 1) -- a player of the brewer's side inside it
Q.dream_vortex.apply(mob, 5, 50, 30000, { by = brewer.g, source = { x = 1, y = 1, z = 0 } })
check("aura hooks registered with the vortex", #(PEV[64] or {}) == 1 and #(CEV[5] or {}) == 1)
local stun = { GetAuraId = function() return 858505 end, GetDuration = function() return 3000 end }
fire(CEV, 5, mob, stun)
tick(1)
check("vortex spreads the stun to the other creature", mob2.auras[858505] ~= nil)
check("vortex caps an enemy player's copy at 3 s", player.auras[858505] ~= nil and player.auras[858505].dur <= 3000)
check("vortex spares the brewer's side", friend.auras[858505] == nil)
player.faction = 1
-- Hand of Glory: a stun broken by a hit near the candle comes back.
tick(30)
for _, u in pairs(UNITS) do u.auras = {} end
Q.hand_of_glory.apply(mob, 5, 50, 15000, { by = brewer.g, source = { x = 1, y = 1, z = 0 } })
dmg(player, mob2, 10)
fire(CEV, 8, mob2, stun, 1)
tick(1)
check("hand of glory puts a broken stun back", mob2.auras[858505] ~= nil)
-- Margin Note: the target's hits on the brewer are zeroed.
Q.margin_note.apply(mob, 5, 50, 30000, bb)
check("margin note zeroes hits on the brewer", dmg(mob, brewer, 100) == 0)
check("margin note leaves other hits", dmg(mob, player, 100) == 100)

-- Review checks -----------------------------------------------------------------------------------
tick(120)
LEV[1]()
for _, u in pairs(UNITS) do u.auras = {}; u.dead = false end
mob.x, mob.y, mob2.x, mob2.y, player.x, player.y, friend.x, friend.y = 3, 0, 5, 0, 0, 0, 40, 40
mob.react, mob.faction, mob.phase, mob.regen = 2, 14, 1, true
-- Overlapping passive states: a lure inside a devotion tree must not save "passive" as original.
Q.devotion_tree.apply(brewer, 5, 50, 20000, { by = brewer.g, source = { x = 3, y = 0, z = 0 } })
tick(1)
check("devotion makes the mob passive", mob.react == 0)
Q.decoy_racket.apply(brewer, 5, 50, 20000, { by = brewer.g, source = { x = 3, y = 0, z = 0 } })
tick(40)
check("react state restored after overlapping lure + devotion", mob.react == 2)
-- Thrall then reload: faction comes back.
tick(30)
Q.forehead_talisman.apply(mob, 5, 50, 30000, bb)
check("talisman binds the creature", mob.faction == brewer.faction)
fire(SEV, 16)
check("reload restores the thrall's faction", mob.faction == 14)
tick(60)
LEV[1]()
-- Conflict whose unit's updates stall: the janitor drops the poll, the cleanup still runs.
local saved = EVENTS
EVENTS = {}
Q.conflict.apply(mob, 5, 50, 30000, bb)
local stalled = EVENTS
EVENTS = saved
check("conflict turns the creature", mob.faction ~= 14)
T = T + 120000
LEV[1]()
for id, ev in pairs(stalled) do EVENTS[id] = ev end
tick(2)
check("stalled turn restored after the janitor drops its poll", mob.faction == 14)
-- Janitor backstop: a held field whose cleanup never runs is restored 30 s after its end.
EVENTS = {}
Q.sleepwalker.apply(mob, 5, 50, 10000, bb)
check("sleepwalker makes it passive", mob.react == 0)
EVENTS = {}
T = T + 60000
LEV[1]()
check("janitor restores a stale passive state", mob.react == 2)
-- Eggshell: the creature always comes back (phase and regeneration), even when the state was swept.
tick(30)
Q.eggshell.apply(mob, 5, 50, 15000, bb)
check("eggshell moves the creature to the holding phase", mob.phase == 1048576 and mob.regen == false)
LEV[1]()
tick(20)
check("eggshell creature hatches back to its phase", mob.phase == 1 and mob.regen == true)
Q.eggshell.apply(mob, 5, 50, 15000, bb)
fire(SEV, 16)
check("reload brings the egg's creature back", mob.phase == 1 and mob.regen == true)
tick(30)
-- Self-cast control on a player is under Lua-side DR.
local got = {}; DR[player.g] = 0
for i = 1, 4 do local ok = E.w3b.cc(player, "stun", 2000, nil); got[i] = ok and true or false end
check("self-cast stuns on a player hit DR immunity", got[1] and got[2] and got[3] and not got[4])
T = T + 20000
check("DR resets after 18 s", E.w3b.cc(player, "stun", 2000, nil) == true)
-- Hand of Glory: the brewer's own side is not frozen.
for _, u in pairs(UNITS) do u.auras = {} end
friend.x, friend.y = 1, 1
Q.hand_of_glory.apply(mob, 5, 50, 15000, { by = brewer.g, source = { x = 1, y = 1, z = 0 } })
tick(2)
check("candle spares the brewer's side", friend.auras[858505] == nil)
check("candle stuns the brewer's foes", mob.auras[858505] ~= nil or mob2.auras[858505] ~= nil)
tick(80)
LEV[1]()
check("aura hooks cancelled once no candle burns", #(PEV[64] or {}) == 0 and #(CEV[8] or {}) == 0)
-- Backwards chat: whole UTF-8 characters, no '|'.
Q.forehead_talisman.apply(player, 5, 50, 30000, bb)
local _, r1 = PEV[18][1](18, player, "ab\195\169|cff00", 0, 0)
check("backwards chat keeps UTF-8 whole and drops pipes", r1 == "00ffc\195\169ba")
local _, r2 = PEV[18][1](18, brewer, "hello", 0, 0)
check("other players' chat untouched", r2 == nil)

-- Drain remaining timers.
local ok, err = pcall(tick, 120)
if not ok then fails = fails + 1; print("FAIL drain: " .. tostring(err)) end
local ok2, err2 = pcall(LEV[1])
if not ok2 then fails = fails + 1; print("FAIL janitor: " .. tostring(err2)) end
print(string.format("runs: %d, failures: %d, casts: %d, knocks: %d, zeroed hits: %d, reversed chat: %d, log lines: %d, db queries: %d",
    runs, fails, #CASTS, KNOCKS, zeroed, reversed, #LOG, QUERIES))
local seen = {}
for _, c in ipairs(CASTS) do seen[c] = (seen[c] or 0) + 1 end
local ks = {}
for k, n in pairs(seen) do table.insert(ks, k .. ":" .. n) end
table.sort(ks)
print(table.concat(ks, " "))
local shown = {}
for _, l in ipairs(LOG) do if not shown[l] then shown[l] = true; print(l) end end
