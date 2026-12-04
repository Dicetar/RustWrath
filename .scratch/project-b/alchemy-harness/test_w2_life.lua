-- Mock harness for rustwrath_alchemy_w2_life.lua (Lua 5.3 runner): stubs ALE, runs every effect.
local T = 100000
function GetCurrTime() return T end
function GetTimeDiff(t) return T - t end
local LOG, SQL = {}, {}
function PrintInfo(s) print("INFO " .. s) end

-- Character DB emulation: character_spell (saved snapshot), the tithe table.
local TITHE = {} -- [guid] = { [spell] = true }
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
    return nil
end
local UNITS, PLAYERS_ONLINE = {}, {}
function CharDBExecute(sql)
    table.insert(SQL, sql)
    local g, s = sql:match("REPLACE INTO rw_alch2_w2_tithe %(guid, spell%) VALUES %((%d+), (%d+)%)")
    if g then
        g, s = tonumber(g), tonumber(s)
        TITHE[g] = TITHE[g] or {}
        TITHE[g][s] = true
    end
    g = sql:match("DELETE FROM rw_alch2_w2_tithe WHERE guid = (%d+)")
    if g then TITHE[tonumber(g)] = nil end
end
function CharDBQuery(sql)
    table.insert(SQL, "Q " .. sql)
    local g = tonumber(sql:match("guid = (%d+)"))
    if sql:find("FROM character_talent") then return nil end
    if sql:find("FROM character_spell") then
        local u = UNITS[g]
        local out = {}
        for id, mask in pairs(u.saved or {}) do
            if not sql:find("specMask = 255") or mask == 255 then table.insert(out, id) end
        end
        table.sort(out)
        return rows(out)
    end
    if sql:find("FROM rw_alch2_w2_tithe") then
        local out = {}
        for id in pairs(TITHE[g] or {}) do table.insert(out, id) end
        table.sort(out)
        return rows(out)
    end
end

local PEV, CEV, LEV = {}, {}, {}
function RegisterPlayerEvent(id, fn) PEV[id] = PEV[id] or {}; table.insert(PEV[id], fn) end
function RegisterAllCreatureEvent(id, fn) CEV[id] = CEV[id] or {}; table.insert(CEV[id], fn) end
function CreateLuaEvent(fn, d, r) table.insert(LEV, fn) end
function GetPlayerByGUID(g)
    local u = UNITS[tonumber(g)]
    if u and u.t == 4 and PLAYERS_ONLINE[u.g] then return u end
end
function GetPlayersInWorld()
    local o = {}
    for g in pairs(PLAYERS_ONLINE) do table.insert(o, UNITS[g]) end
    return o
end

-- Spell infos: 777 shadow DoT, 778 fire debuff, 779 frost debuff, 555 buff, 676 disarm,
-- 133/143/145 a ranked player spell chain, 668 a language, 1804 pick lock, 6603 attack.
local SPELLS = {
    [777] = { pos = false, aura = { [3] = true }, school = 32 },
    [778] = { pos = false, aura = {}, school = 4 },
    [779] = { pos = false, aura = {}, school = 16 },
    [555] = { pos = true, aura = {}, school = 2 },
    [676] = { pos = false, aura = { [67] = true }, school = 1 },
    [133] = { pos = false, school = 4 }, [143] = { pos = false, school = 4 }, [145] = { pos = false, school = 4 },
    [668] = { pos = true, effect = { [39] = true, [118] = true } },
    [1804] = { pos = true, skill = { [633] = true } },
}
local SIM = {}
SIM.__index = function(_, k)
    local f = SIM[k]
    if f == nil then error("missing SpellInfo method " .. k, 2) end
    return f
end
SIM.IsPositive = function(s) return s.d.pos ~= false end
SIM.HasAura = function(s, a) return (s.d.aura or {})[a] == true end
SIM.IsPassive = function(s) return false end
SIM.GetSchoolMask = function(s) return s.d.school or 1 end
SIM.GetName = function(s) return "Spell" .. s.id end
SIM.IsProfessionOrRiding = function() return false end
SIM.HasEffect = function(s, e) return (s.d.effect or {})[e] == true end
SIM.IsAbilityOfSkillType = function(s, k) return (s.d.skill or {})[k] == true end
function GetSpellInfo(id)
    if id >= 858300 and id <= 858399 then return setmetatable({ id = id, d = { pos = true } }, SIM) end
    local d = SPELLS[id]
    if not d then return nil end
    return setmetatable({ id = id, d = d }, SIM)
end
local SI_DOT = GetSpellInfo(777)
local SI_HOT = setmetatable({ id = 1, d = { pos = true } }, SIM)

-- Engine stub
local Q, SHAPE_ID, DMG, HEAL, CASTS = {}, { heal = 3, nuke_fire = 4, nuke_shadow = 5 }, {}, {}, {}
RUSTWRATH_ALCHEMY_EFFECTS = {
    define = function(id, apply, ward) Q[id] = { apply = apply, ward = ward } end,
    shape = function(s) assert(s.id >= 858300 and s.id <= 858399, "id " .. s.id); assert(not SHAPE_ID[s.key], "dup " .. s.key); SHAPE_ID[s.key] = s.id end,
    on_damage = function(fn) table.insert(DMG, fn) end,
    on_heal = function(fn) table.insert(HEAL, fn) end,
    pct = function(s, per, cap) return math.min(cap or 80, s * per) end,
    SHAPE_ID = SHAPE_ID,
    CLONE = { self_aura = 851500, dot = 854500, hot = 856000, nuke = 856500, heal = 857000 },
    flask = function(user, brew) return brew end, smoke = function(user, brew) return brew end,
    trap = function(user, brew) return brew end, oil = function(user, brew) return brew end,
}
local E = RUSTWRATH_ALCHEMY_EFFECTS
RUSTWRATH_ALCHEMY_DATA = { effects = { { id = "warmth" } } }

-- Units
local EVENTS, NEXT_EV = {}, 1
local PENDING_GONE = {}
local MAP = {}
MAP.GetWorldObject = function(_, g) return UNITS[tonumber(g)] end
MAP.GetHeight = function() return 0 end
MAP.IsDungeon = function() return false end
local M = {}
local PLAYER_ONLY = { GetCorpse = 1, GetSelection = 1, GossipSendPOI = 1, IsFalling = 1, IsFlying = 1,
    LearnSpell = 1, RemoveSpell = 1, ResurrectPlayer = 1, SaveToDB = 1, SendBroadcastMessage = 1,
    Teleport = 1, GetSpells = 1 }
local CREATURE_ONLY = { AttackStart = 1, DespawnOrUnsummon = 1, IsDungeonBoss = 1, IsElite = 1,
    IsRegeneratingHealth = 1, IsWorldBoss = 1, SetRegeneratingHealth = 1 }
local UM = {
    __index = function(self, k)
        if type(k) ~= "string" or not k:match("^%u") then return nil end -- data fields
        local f = M[k]
        if not f then error("missing method " .. k, 2) end
        if PLAYER_ONLY[k] and self.t ~= 4 then return nil end -- ALE: method absent on this class
        if CREATURE_ONLY[k] and self.t ~= 3 then return nil end
        if rawget(self, "gone") then error("method " .. k .. " on a removed object", 2) end
        return f
    end,
}
local NEXT_G = 0
local function new_unit(t, x, y)
    NEXT_G = NEXT_G + 1
    local u = setmetatable({ t = t, g = NEXT_G, hp = 1000, max = 1000, x = x or 0, y = y or 0, z = 0, o = 0,
        auras = {}, mana = 500, entry = 100, dead = false, faction = 1, regen = true }, UM)
    UNITS[u.g] = u
    if t == 4 then PLAYERS_ONLINE[u.g] = true end
    return u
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
function AURA.SetDuration(a, d) a.dur = d end
function AURA.SetMaxDuration(a, d) a.max = d end
function AURA.SetStackAmount(a, n) assert(n >= 0 and n <= 255); a.stacks = n end
function AURA.Remove(a) local u = a.u; if u.auras[a.id] == a then u.auras[a.id] = nil; fire(hookset(u, 67, 8), 67, u, a, 1) end end

local function add_aura(u, id, ms)
    if u.auras[id] then u.auras[id] = nil; fire(hookset(u, 67, 8), 67, u, { GetAuraId = function() return id end }, 1) end
    local a = setmetatable({ id = id, dur = ms or -1, max = ms or -1, stacks = 1, u = u }, AURA)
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
        v.corpse = { x = v.x, y = v.y, z = v.z, GetX = function(c) return c.x end, GetY = function(c) return c.y end, GetZ = function(c) return c.z end }
        for id, au in pairs(v.auras) do v.auras[id] = nil; fire(hookset(v, 67, 8), 67, v, au, 6) end
    end
    return out
end
local HEALREW = 0
local function healf(h, r, n)
    if r.dead then return end
    fire(hookset(h, 71, 12), 71, r, h, n, SI_HOT) -- direct heals: (receiver, healer)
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

E.cast = function(u, key, amount, ms)
    assert(SHAPE_ID[key], "unknown shape " .. tostring(key))
    assert(type(amount) == "number", "cast amount for " .. key)
    table.insert(CASTS, key .. "=" .. tostring(amount))
    if u.dead then return false end
    local id = SHAPE_ID[key]
    if key:find("nuke") then
        damage(u, u, math.floor(amount + 0.5))
    elseif key == "heal" then
        healf(u, u, math.floor(amount + 0.5))
    else
        assert(ms and ms > 0, "aura shape " .. key .. " cast with no duration (permanent)")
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
function M.GetAreaId(u) return u.area or 12 end
function M.GetZoneId(u) return 12 end
function M.GetPhaseMask(u) return 1 end
function M.RegisterEvent(u, fn, d, r) assert(type(d) == "number" and d >= 1 and math.floor(d) == d, "bad delay " .. tostring(d)); assert(type(r) == "number" and r >= 0 and math.floor(r) == r, "bad repeats " .. tostring(r)); local id = NEXT_EV; NEXT_EV = NEXT_EV + 1; EVENTS[id] = { u = u, fn = fn, reps = r == 0 and math.huge or r, due = T + d, d = d }; return id end
function M.RemoveEventById(u, id) EVENTS[id] = nil end
function M.GetHealth(u) return u.hp end
function M.GetMaxHealth(u) return u.max end
function M.GetHealthPct(u) return 100 * u.hp / u.max end
function M.HealthBelowPct(u, p) return 100 * u.hp / u.max < p end
function M.SetHealth(u, h) assert(math.floor(h) == h and h >= 0, "SetHealth " .. tostring(h)); u.hp = math.min(u.max, h) end
function M.IsDead(u) return u.dead end
function M.GetAura(u, id) return u.auras[id] end
function M.HasAura(u, id) return u.auras[id] ~= nil end
function M.AddAura(u, id, target) assert(type(id) == "number"); return add_aura(target, id, 10000) end
function M.RemoveAura(u, id) assert(type(id) == "number", "RemoveAura id"); local a = u.auras[id]; if a then u.auras[id] = nil; fire(hookset(u, 67, 8), 67, u, a, 1) end end
local function inrange(u, r, pred) local o = {} for _, x in pairs(UNITS) do if x ~= u and not rawget(x, "gone") and pred(x) and math.sqrt((u.x - x.x) ^ 2 + (u.y - x.y) ^ 2) <= r then table.insert(o, x) end end return o end
function M.GetCreaturesInRange(u, r) return inrange(u, r, function(x) return x.t == 3 end) end
function M.GetFriendlyUnitsInRange(u, r) return inrange(u, r, function(x) return x.faction == u.faction end) end
function M.GetUnfriendlyUnitsInRange(u, r) return inrange(u, r, function(x) return x.faction ~= u.faction end) end
function M.GetEntry(u) return u.entry end
function M.SendBroadcastMessage(u, s) table.insert(LOG, "MSG " .. u.g .. " " .. s) end
function M.GetName(u) return u.name or ("Unit" .. u.g) end
function M.IsWorldBoss() return false end
function M.IsDungeonBoss() return false end
function M.IsElite() return false end
function M.GetDistance(u, o, y, z) if type(o) == "number" then return math.sqrt((u.x - o) ^ 2 + (u.y - y) ^ 2) end return math.sqrt((u.x - o.x) ^ 2 + (u.y - o.y) ^ 2) end
function M.DealDamage(u, t, n) assert(math.floor(n) == n and n >= 0, "DealDamage amount " .. tostring(n)); damage(u, t, n) end
function M.DealHeal(u, t, spell, n) assert(type(spell) == "number" and math.floor(n) == n and n >= 0, "DealHeal args"); healf(u, t, n) end
function M.SpawnCreature(u, e, x, y, z, o, ty, ms) local c = new_unit(3, x, y); c.entry = e; return c end
function M.SummonGameObject(u, e, x, y, z, o, secs) assert(math.floor(secs) == secs); return {} end
function M.SetFaction(u, f) u.faction = f end
function M.GetFaction(u) return u.faction end
function M.DespawnOrUnsummon(u) PENDING_GONE[#PENDING_GONE + 1] = u end
function M.IsInWater(u) return false end
function M.IsMounted(u) return false end
function M.IsFalling(u) return false end
function M.IsFlying(u) return false end
function M.GetVictim(u) return nil end
function M.GetCreatureType(u) return u.ctype or 7 end
function M.GetOwner(u) return nil end
function M.GetPower(u, ty) return u.mana end
function M.GetPowerType(u) return 0 end
function M.ModifyPower(u, n, ty) assert(ty == 0); u.mana = u.mana + n end
function M.MoveFollow() end
function M.AttackStart() end
function M.AttackStop() end
function M.ClearThreatList() end
function M.SetStandState(u, s) u.stand = s end
function M.NearTeleport(u, x, y, z, o) assert(x and y and z and o); u.x, u.y, u.z = x, y, z end
function M.Teleport(u, m, x, y, z, o) assert(m and x and y and z and o); u.x, u.y, u.z = x, y, z end
function M.Kill(u, t) t.hp = 0; t.dead = true end
function M.IsRegeneratingHealth(u) return u.regen end
function M.SetRegeneratingHealth(u, b) u.regen = b end
function M.GetSelection(u) return nil end
function M.GossipSendPOI(u, x, y, icon, flags, data, text) assert(type(text) == "string") end
function M.GetCorpse(u) return u.corpse end
function M.ResurrectPlayer(u, frac, sick)
    -- ALE::CanPlayerResurrect: CallAllFunctionsBool with default FALSE.
    local allowed = true
    if PEV[59] and #PEV[59] > 0 then
        allowed = false
        for _, fn in ipairs(PEV[59]) do if fn(59, u) == true then allowed = true end end
    end
    u.corpse = nil -- ALE's ResurrectPlayer turns the corpse to bones either way
    if not allowed then table.insert(LOG, "REZ REFUSED " .. u.g); return end
    assert(frac > 0 and frac <= 1, "ResurrectPlayer takes a fraction")
    u.dead = false; u.hp = math.floor(u.max * frac)
end
-- Player spells: u.spells[id] = "known" | "removed"; u.saved[id] = specMask (character_spell).
local CHAIN = { [133] = 143, [143] = 145 }
function M.HasSpell(u, id) return u.spells and u.spells[id] == "known" end
function M.GetSpells(u) local o = {} for id in pairs(u.spells or {}) do table.insert(o, id) end table.sort(o) return o end
function M.RemoveSpell(u, id) if CHAIN[id] then M.RemoveSpell(u, CHAIN[id]) end if u.spells[id] then u.spells[id] = "removed" end end
function M.LearnSpell(u, id) u.spells[id] = "known" end
function M.SaveToDB(u) table.insert(SQL, "SAVE " .. u.g); u.saved = {} for id, s in pairs(u.spells) do if s == "known" then u.saved[id] = 255 end end end

-- Catch undefined globals from here on.
setmetatable(_G, { __index = function(_, k) error("undefined global " .. tostring(k), 2) end,
    __newindex = function(t, k, v) error("new global " .. tostring(k), 2) end })

local path = "D:/Projects/wow/worktrees/h01-finish/integrations/ale/rustwrath_alchemy_w2_life.lua"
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
local function sweep() T = T + 200000; for _, fn in ipairs(LEV) do fn() end end
local function can_rez(p) local ok = false; for _, fn in ipairs(PEV[59]) do if fn(59, p) == true then ok = true end end return ok end

local player = new_unit(4, 0, 0)
local helper = new_unit(4, 2, 0) -- the brewer (applier)
local mob = new_unit(3, 3, 0); mob.faction = 2; mob.name = "Thorn Lasher"; mob.ctype = 4
local mob2 = new_unit(3, 5, 0); mob2.faction = 2
player.spells = { [133] = "known", [143] = "known", [6603] = "known", [668] = "known", [1804] = "known" }
player.saved = { [133] = 255, [143] = 255, [6603] = 255, [668] = 255, [1804] = 255 }
helper.spells, helper.saved = {}, {}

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
                target.dead, target.hp, target.corpse = false, 1000, nil
                mob2.dead, mob2.hp = false, 1000
                PLAYERS_ONLINE[player.g] = true
                runs = runs + 1
                local ok, err = pcall(function()
                    add_aura(target, 777, 20000); add_aura(target, 778, 20000); add_aura(target, 779, 20000)
                    add_aura(target, 555, 20000)
                    fn(target, 5, 50, 30000, { by = helper.g })
                    tick(1)
                    if target.t == 4 then fire(PEV[5], 5, target, {}, false) end
                    damage(helper, target, 100)
                    damage(target, mob2, 100)
                    healf(helper, target, 300)
                    healf(target, target, 300)
                    fire(hookset(helper, 68, 9), 68, helper, target, 30, SI_DOT)
                    fire(hookset(helper, 70, 11), 70, helper, target, 40, SI_DOT)
                    add_aura(target, 676, 5000)
                    tick(3)
                    damage(helper, target, 5000) -- lethal
                    tick(6)
                    if target.t == 4 and target.dead then
                        fire(PEV[73], 73, target)
                        tick(2)
                        can_rez(target)
                    end
                    damage(helper, target, 5000) -- lethal again
                    tick(40)
                    for aid = 858300, 858370 do
                        if target.auras[aid] then fire(hookset(target, 67, 8), 67, target, target.auras[aid], 2) end
                    end
                    tick(2)
                    sweep()
                    if target.t == 4 then
                        fire(PEV[4], 4, target)
                        PLAYERS_ONLINE[target.g] = nil
                        PLAYERS_ONLINE[target.g] = true
                        fire(PEV[3], 3, target)
                    end
                    for aid in pairs(target.auras) do target.auras[aid] = nil end
                end)
                if not ok then
                    fails = fails + 1
                    print("FAIL " .. id .. " " .. mode .. " on " .. (target.t == 4 and "player" or "creature") .. ": " .. tostring(err))
                end
                target.x, target.y, target.z = target.t == 4 and 0 or 3, 0, 0
            end
        end
    end
end
print(string.format("runs: %d, failures: %d, heal rewrites: %d, casts: %d, log lines: %d", runs, fails, HEALREW, #CASTS, #LOG))

-- Targeted checks --------------------------------------------------------------------------------
local function check(cond, what)
    if cond then print("ok   " .. what) else fails = fails + 1; print("FAIL " .. what) end
end
-- Reset all state by ticking far ahead.
tick(400); sweep()
player.dead, player.hp = false, 1000
check(can_rez(player), "can-resurrect: no state -> explicit true (ALE default is false)")
-- Stone Wall: a bearer within 20 yd blocks; far away allows.
Q.deaths_door.ward(helper, 5, 50, 30000, {})
player.dead = true
check(not can_rez(player), "can-resurrect: Stone Wall within 20 yd blocks")
helper.x = 100
check(can_rez(player), "can-resurrect: Stone Wall far away allows")
helper.x = 2
tick(40)
check(can_rez(player), "can-resurrect: Stone Wall over -> allowed")
player.dead = false

-- Finger Tithe: normal end.
TITHE = {}
SQL = {}
player.spells = { [133] = "known", [143] = "known", [145] = "known", [6603] = "known", [668] = "known", [1804] = "known" }
player.saved = { [133] = 255, [143] = 255, [6603] = 255, [668] = 255, [1804] = 255 } -- 145 learned since save
Q.finger_tithe.apply(player, 5, 50, 30000, {})
check(player.spells[133] == "known", "tithe: nothing taken inside the applying call")
tick(1)
local removed = {}
for sid, s in pairs(player.spells) do if s == "removed" then table.insert(removed, sid) end end
table.sort(removed)
print("     taken: " .. table.concat(removed, ","))
check(#removed > 0, "tithe: an ability is taken")
check(player.spells[6603] == "known" and player.spells[668] == "known" and player.spells[1804] == "known",
    "tithe: attack, language and pick lock never taken")
local rec = TITHE[player.g] or {}
local all_rec = true
for _, sid in ipairs(removed) do if not rec[sid] then all_rec = false end end
check(all_rec, "tithe: every removed spell (incl. unsaved higher rank) recorded")
tick(35)
local back = true
for _, sid in ipairs(removed) do if player.spells[sid] ~= "known" then back = false end end
check(back, "tithe: abilities back at the end")
check(TITHE[player.g] == nil, "tithe: record dropped at the end")
local save_at, del_at
for i, s in ipairs(SQL) do
    if s == "SAVE " .. player.g then save_at = save_at or i end
    if s:find("^DELETE FROM rw_alch2_w2_tithe") then del_at = i end
end
check(save_at and del_at and save_at < del_at, "tithe: character saved before the record is dropped")

-- Finger Tithe: logout while it runs (AC saves BEFORE the logout hook).
T = T + 120000
TITHE = {}
Q.finger_tithe.apply(player, 5, 50, 30000, {})
tick(1)
removed = {}
for sid, s in pairs(player.spells) do if s == "removed" then table.insert(removed, sid) end end
check(#removed > 0, "tithe/logout: an ability is taken")
M.SaveToDB(player) -- WorldSession::LogoutPlayer saves first
fire(PEV[4], 4, player)
PLAYERS_ONLINE[player.g] = nil
local rows_left = 0
for _ in pairs(TITHE[player.g] or {}) do rows_left = rows_left + 1 end
check(rows_left == #removed, "tithe/logout: record kept for the next login")
-- Login: the in-memory spells come from the save (removed ones missing).
for _, sid in ipairs(removed) do player.spells[sid] = nil end
PLAYERS_ONLINE[player.g] = true
fire(PEV[3], 3, player)
back = true
for _, sid in ipairs(removed) do if player.spells[sid] ~= "known" then back = false end end
check(back, "tithe/login: abilities back")
check(TITHE[player.g] == nil, "tithe/login: record dropped")

-- Withering Field: a hostile plant elemental dies; a friendly-faction plant and an owned pet do not.
mob.dead, mob.hp, mob.x, mob.faction = false, 1000, 3, 2
local pet = new_unit(3, 4, 0); pet.faction = player.faction; pet.name = "Thornfang"; pet.ctype = 1
Q.grown_again.ward(player, 5, 50, 30000, {})
tick(3)
check(mob.dead, "withering: hostile plant creature withers")
check(not pet.dead, "withering: friendly pet with a plant name is left alone")

print("total failures: " .. fails)
local seen = {}
for _, c in ipairs(CASTS) do local k = c:match("^[^=]+"); seen[k] = (seen[k] or 0) + 1 end
local ks = {}
for k, n in pairs(seen) do table.insert(ks, k .. ":" .. n) end
table.sort(ks)
print(table.concat(ks, " "))
local shown = 0
for _, l in ipairs(LOG) do if shown < 40 then print(l) end shown = shown + 1 end
