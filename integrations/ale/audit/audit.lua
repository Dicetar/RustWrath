-- Effect audit: loads the real alchemy engine and every wave file under a permissive mock world,
-- applies each effect alone at tiers 1, 3 and 5 (level 80) and records what it does and when.
-- Lua 5.2 (lupa). Globals in: ALE_DIR, OUT_PATH, ONLY (optional id filter), FOE_PLAYER (true: a
-- harmful effect lands on a hostile player instead of a hostile creature).
local DIR = ALE_DIR
math.randomseed(1) -- the same rolls every run, so two audits can be compared
local NOW = 5000000
function GetCurrTime() return NOW end
function GetTimeDiff(t) return NOW - (tonumber(t) or 0) end
function GetGameTime() return math.floor(NOW / 1000) end
function PrintInfo() end

-- Recording ---------------------------------------------------------------------------------
local REC, T0, RUN_ERR = nil, 0, nil
local function rec(who, what, detail)
    if REC then
        REC[#REC + 1] = { t = NOW - T0, who = who, what = what, detail = detail }
    end
end
local function short(v)
    local tv = type(v)
    if tv == "number" then
        if v == math.floor(v) then return string.format("%d", v) end
        return string.format("%.2f", v)
    elseif tv == "string" then
        return (#v > 60 and v:sub(1, 60) .. "~" or v):gsub("[\t\r\n|]", " ")
    elseif tv == "table" then
        return rawget(v, "tag") or "tbl"
    elseif tv == "function" then
        return "fn"
    end
    return tostring(v)
end
local function args(...)
    local out = {}
    for i = 1, select("#", ...) do
        out[i] = short((select(i, ...)))
    end
    return table.concat(out, ",")
end

-- Timers ------------------------------------------------------------------------------------
local TIMERS, NEXT_TIMER = {}, 1
local function add_timer(fn, ms, reps, owner)
    ms = tonumber(ms) or 1
    local id = NEXT_TIMER
    NEXT_TIMER = id + 1
    TIMERS[id] = { fn = fn, every = math.max(1, ms), at = NOW + math.max(1, ms), left = tonumber(reps) or 1, owner = owner }
    return id
end
function CreateLuaEvent(fn, ms, reps) return add_timer(fn, ms, reps, nil) end
function RemoveEventById(id) TIMERS[id] = nil end
local TIMER_ERR = {}
local function run_timers()
    local due = {}
    for id, t in pairs(TIMERS) do
        if t.at <= NOW then due[#due + 1] = id end
    end
    table.sort(due)
    for _, id in ipairs(due) do
        local t = TIMERS[id]
        if t then
            if t.owner and t.owner.gone then
                TIMERS[id] = nil
            else
                if t.left == 1 then
                    TIMERS[id] = nil
                else
                    if t.left > 1 then t.left = t.left - 1 end
                    t.at = t.at + t.every
                end
                local ok, err
                if t.owner then
                    ok, err = pcall(t.fn, id, t.every, t.left, t.owner)
                else
                    ok, err = pcall(t.fn, id, t.every, t.left)
                end
                if not ok then
                    local k = tostring(err):gsub("%d+", "#")
                    if not TIMER_ERR[k] then
                        TIMER_ERR[k] = true
                        rec("timer", "ERROR", tostring(err))
                    end
                end
            end
        end
    end
end

-- Hooks -------------------------------------------------------------------------------------
local HOOKS = { player = {}, creature = {}, server = {} }
local function hook(kind)
    return function(id, fn)
        HOOKS[kind][id] = HOOKS[kind][id] or {}
        table.insert(HOOKS[kind][id], fn)
    end
end
RegisterPlayerEvent = hook("player")
RegisterAllCreatureEvent = hook("creature")
RegisterServerEvent = hook("server")
function RegisterPacketEvent() end
function RegisterPlayerGossipEvent() end
function RegisterGameObjectEvent() end
function RegisterCreatureEvent() end
function RegisterItemEvent() end
function RegisterGameObjectGossipEvent() end
function RegisterCreatureGossipEvent() end
local function fire(kind, id, ...)
    local result
    for _, fn in ipairs(HOOKS[kind][id] or {}) do
        local ok, r = pcall(fn, id, ...)
        if ok and r ~= nil then result = r end
    end
    return result
end

-- DB ----------------------------------------------------------------------------------------
local function result(list)
    local i = 1
    return {
        GetString = function() return tostring(list[i]) end,
        GetUInt32 = function() return tonumber(list[i]) or 0 end,
        NextRow = function() i = i + 1; return list[i] ~= nil end,
        GetRowCount = function() return #list end,
    }
end
function WorldDBQuery(sql)
    if sql:find("COLUMN_NAME", 1, true) then return result({ "ID", "Name_Lang_enUS" }) end
    if sql:find("SELECT 1 FROM spell_dbc", 1, true) then return result({ 1 }) end
    return nil
end
function WorldDBExecute() end
function CharDBQuery() return nil end
function CharDBExecute() end
function rw_native_apply() return true, {} end
function rw_native_apply_range() return true, {} end

-- Spell infos: anything asked for exists; harmless and plain.
local SPELL = setmetatable({}, { __index = function(_, k)
    if type(k) ~= "string" then return nil end
    if k:match("^Is") or k:match("^Has") or k:match("^Can") then return function() return false end end
    if k == "GetName" then return function(s) return "Spell" .. tostring(s.id) end end
    if k == "GetSchoolMask" then return function() return 1 end end
    return function() return 0 end
end })
function GetSpellInfo(id) return setmetatable({ id = id, tag = "spell" .. tostring(id) }, { __index = SPELL }) end

-- World -------------------------------------------------------------------------------------
local UNITS, NEXT_GUID = {}, 1000
local MAP
local SHAPE_KEY = {} -- spell id -> shape key, filled after load
local M = {}

local function dist(a, b)
    return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end
local function others(self, want)
    local out = {}
    for _, u in pairs(UNITS) do
        if u ~= self and not u.gone and u.hp > 0 and want(u) then out[#out + 1] = u end
    end
    table.sort(out, function(a, b) return dist(self, a) < dist(self, b) end)
    return out
end
local function friendly(a, b) return a.side == b.side end

local AURA = {}
AURA.__index = function(_, k)
    local f = rawget(AURA, k)
    if f then return f end
    if type(k) ~= "string" or not k:match("^%u") then return nil end
    if k:match("^Get") then return function() return 0 end end
    if k:match("^Is") or k:match("^Has") then return function() return false end end
    return function() end
end
function AURA.SetDuration(a, ms) a.dur = ms; rec(a.unit.tag, "aura_duration", (SHAPE_KEY[a.id] or a.id) .. "=" .. short(ms)) end
function AURA.SetMaxDuration(a, ms) a.max = ms end
function AURA.GetDuration(a) return a.dur or 0 end
function AURA.GetMaxDuration(a) return a.max or a.dur or 0 end
function AURA.GetStackAmount(a) return a.stacks or 1 end
function AURA.SetStackAmount(a, n) a.stacks = n; rec(a.unit.tag, "aura_stacks", (SHAPE_KEY[a.id] or a.id) .. "=" .. short(n)) end
function AURA.GetAuraId(a) return a.id end
function AURA.GetCaster(a) return a.unit end
function AURA.GetCasterGUID(a) return a.unit.guid end
function AURA.GetOwner(a) return a.unit end
function AURA.Remove(a) a.unit.auras[a.id] = nil; rec(a.unit.tag, "aura_removed", SHAPE_KEY[a.id] or a.id) end

local function new_aura(unit, id, amount)
    local a = setmetatable({ id = id, unit = unit, amount = amount, tag = "aura" }, AURA)
    unit.auras[id] = a
    return a
end

M.GetGUID = function(u) return u.guid end
M.GetGUIDLow = function(u) return u.guid end
M.GetTypeId = function(u) return u.t end
M.GetEntry = function(u) return u.entry or 0 end
M.GetLevel = function(u) return u.level end
M.GetName = function(u) return u.tag end
M.GetHealth = function(u) return u.hp end
M.GetMaxHealth = function(u) return u.maxhp end
M.GetHealthPct = function(u) return u.hp * 100 / u.maxhp end
M.HealthBelowPct = function(u, p) return u.hp * 100 / u.maxhp < p end
M.HealthAbovePct = function(u, p) return u.hp * 100 / u.maxhp > p end
M.SetHealth = function(u, v)
    v = math.max(0, math.min(u.maxhp, v))
    if v ~= u.hp then rec(u.tag, "health", string.format("%+d", v - u.hp)) end
    u.hp = v
end
M.SetMaxHealth = function(u, v) rec(u.tag, "max_health", string.format("%+d", v - u.maxhp)); u.maxhp = v end
M.GetPower = function(u) return u.power end
M.GetMaxPower = function(u) return u.maxpower end
M.GetPowerType = function(u) return u.t == 4 and 0 or 0 end
M.GetPowerPct = function(u) return u.power * 100 / u.maxpower end
M.SetPower = function(u, a, b)
    -- (type, amount) or (amount, type): the larger argument is the amount.
    local v = math.max(tonumber(a) or 0, tonumber(b) or 0)
    if v ~= u.power then rec(u.tag, "power", string.format("%+d", v - u.power)) end
    u.power = v
end
M.ModifyPower = function(u, a, b) rec(u.tag, "power", args(a, b)) end
M.GetX = function(u) return u.x end
M.GetY = function(u) return u.y end
M.GetZ = function(u) return u.z end
M.GetO = function(u) return u.o end
M.GetLocation = function(u) return u.x, u.y, u.z, u.o end
M.GetHomePosition = function(u) return u.x, u.y, u.z, u.o end
M.GetMap = function() return MAP end
M.GetMapId = function() return 0 end
M.GetInstanceId = function() return 0 end
M.GetZoneId = function() return 12 end
M.GetAreaId = function() return 12 end
M.GetPhaseMask = function() return 1 end
M.GetDistance = function(u, a, b)
    if type(a) == "table" then return dist(u, a) end
    return math.sqrt((u.x - (a or 0)) ^ 2 + (u.y - (b or 0)) ^ 2)
end
M.GetDistance2d = M.GetDistance
M.GetExactDistance = M.GetDistance
M.GetExactDistance2d = M.GetDistance
M.IsWithinDist = function(u, o, d) return type(o) == "table" and dist(u, o) <= d end
M.IsWithinDistInMap = M.IsWithinDist
M.IsWithinLoS = function() return true end
M.IsWithinLOS = function() return true end
M.IsInFront = function() return true end
M.IsAlive = function(u) return u.hp > 0 end
M.IsDead = function(u) return u.hp <= 0 end
M.IsInWorld = function(u) return not u.gone end
M.IsPlayer = function(u) return u.t == 4 end
M.IsCreature = function(u) return u.t == 3 end
M.IsInCombat = function() return true end
M.IsStandState = function() return true end
M.IsFullHealth = function(u) return u.hp >= u.maxhp end
M.ToPlayer = function(u) return u.t == 4 and u or nil end
M.ToCreature = function(u) return u.t == 3 and u or nil end
M.ToUnit = function(u) return u end
M.GetClass = function() return 1 end
M.GetRace = function() return 1 end
M.GetGender = function() return 0 end
M.GetTeam = function() return 0 end
M.GetFaction = function(u) return u.side == "a" and 35 or 14 end
M.GetCreatureType = function() return 7 end
M.GetRank = function() return 0 end
M.GetDisplayId = function() return 100 end
M.GetNativeDisplayId = function() return 100 end
M.GetScale = function() return 1 end
M.GetVictim = function(u) return others(u, function(o) return not friendly(u, o) end)[1] end
M.GetSelection = M.GetVictim
M.GetTarget = function(u) local v = M.GetVictim(u); return v and v.guid or 0 end
M.GetOwner = function() return nil end
M.GetOwnerGUID = function() return 0 end
M.GetCharmerGUID = function() return 0 end
M.GetCreatorGUID = function() return 0 end
M.GetGroup = function() return nil end
M.GetGuild = function() return nil end
M.GetCorpse = function() return nil end
M.GetCurrentSpell = function() return nil end
M.GetItemByEntry = function() return nil end
M.GetItemByPos = function() return nil end
M.GetEquippedItemBySlot = function() return nil end
M.GetAITarget = function(u) return M.GetVictim(u) end
M.GetAITargets = function(u) return others(u, function(o) return not friendly(u, o) end) end
M.GetAttackers = function(u) return others(u, function(o) return not friendly(u, o) end) end
M.GetThreatList = function(u) return others(u, function(o) return not friendly(u, o) end) end
M.GetThreat = function() return 100 end
M.GetFriendlyUnitsInRange = function(u, r) return others(u, function(o) return friendly(u, o) and dist(u, o) <= (r or 100) end) end
M.GetUnfriendlyUnitsInRange = function(u, r) return others(u, function(o) return not friendly(u, o) and dist(u, o) <= (r or 100) end) end
M.GetPlayersInRange = function(u, r) return others(u, function(o) return o.t == 4 and dist(u, o) <= (r or 100) end) end
M.GetCreaturesInRange = function(u, r) return others(u, function(o) return o.t == 3 and dist(u, o) <= (r or 100) end) end
M.GetNearObjects = function(u, r) return others(u, function(o) return dist(u, o) <= (r or 100) end) end
M.GetGameObjectsInRange = function() return {} end
M.GetNearObject = function() return nil end
M.GetNearestPlayer = function(u) return others(u, function(o) return o.t == 4 end)[1] end
M.GetNearestCreature = function(u) return others(u, function(o) return o.t == 3 end)[1] end
M.GetNearestGameObject = function() return nil end
M.GetSpeed = function(u, kind) return (u.speed[kind or 1] or 1) end
M.SetSpeed = function(u, kind, rate) u.speed[kind] = rate; rec(u.tag, "speed", args(kind, rate)) end
M.GetStat = function() return 150 end
M.GetArmor = function() return 8000 end
M.GetUInt32Value = function(u, f) return u.fields[f] or 0 end
M.GetInt32Value = M.GetUInt32Value
M.GetUInt64Value = M.GetUInt32Value
M.GetFloatValue = function(u, f) return u.fields[f] or 1 end
M.GetByteValue = function() return 0 end
M.GetCoinage = function() return 5000000 end
M.GetMoney = M.GetCoinage
M.GetItemCount = function() return 0 end
M.GetSpells = function() return {} end
M.GetAuras = function() return {} end
M.HasAura = function(u, id) return u.auras[id] ~= nil end
M.GetAura = function(u, id) return u.auras[id] end
M.GetAuraCount = function(u, id) return u.auras[id] and 1 or 0 end
M.RemoveAura = function(u, id)
    if u.auras[id] then
        u.auras[id] = nil
        rec(u.tag, "aura_removed", SHAPE_KEY[id] or id)
    end
end
M.AddAura = function(u, id, target)
    target = type(target) == "table" and target or u
    rec(target.tag, "aura", (SHAPE_KEY[id] or id) .. (target ~= u and (" from " .. u.tag) or ""))
    return new_aura(target, id, 0)
end
M.CastCustomSpell = function(u, target, id, triggered, bp0, bp1, bp2)
    target = type(target) == "table" and target or u
    local key = SHAPE_KEY[id]
    rec(target.tag, key and "shape" or "spell", (key or id) .. "=" .. short(bp0 or 0)
        .. (target ~= u and (" from " .. u.tag) or ""))
    new_aura(target, id, bp0)
end
M.CastSpell = function(u, target, id)
    target = type(target) == "table" and target or u
    local key = SHAPE_KEY[id]
    rec(target.tag, key and "shape" or "spell", (key or tostring(id)) .. (target ~= u and (" from " .. u.tag) or ""))
    new_aura(target, id, 0)
end
M.CastSpellAoF = function(u, x, y, z, id) rec(u.tag, "spell_at", tostring(SHAPE_KEY[id] or id)) end
M.DealDamage = function(u, target, amount)
    amount = math.floor(tonumber(amount) or 0)
    rec(target.tag, "damage", short(amount) .. (target ~= u and (" from " .. u.tag) or ""))
    target.hp = math.max(1, target.hp - amount)
end
M.DealHeal = function(u, target, spell, amount)
    amount = math.floor(tonumber(amount) or 0)
    rec(target.tag, "heal", short(amount))
    target.hp = math.min(target.maxhp, target.hp + amount)
end
M.Kill = function(u, target) rec((target or u).tag, "kill", "") end
M.KillUnit = M.Kill
M.RegisterEvent = function(u, fn, ms, reps)
    if type(ms) == "table" then ms = ms[1] end
    rec(u.tag, "timer", short(ms) .. "x" .. short(reps or 1))
    return add_timer(fn, ms, reps, u)
end
M.RemoveEvents = function(u)
    for id, t in pairs(TIMERS) do
        if t.owner == u then TIMERS[id] = nil end
    end
end
M.RemoveEventById = function(_, id) TIMERS[id] = nil end
M.SendBroadcastMessage = function(u, text) rec(u.tag, "says", tostring(text)) end
M.SendAreaTriggerMessage = M.SendBroadcastMessage
M.SendNotification = M.SendBroadcastMessage
M.SendUnitWhisper = function(u, text, _, target) rec((type(target) == "table" and target or u).tag, "says", tostring(text)) end
M.SendUnitSay = function(u, text) rec(u.tag, "speaks", tostring(text)) end
M.SendUnitYell = M.SendUnitSay
M.SendUnitEmote = M.SendUnitSay
M.Say = M.SendUnitSay
M.Yell = M.SendUnitSay
M.Whisper = function(u, text) rec(u.tag, "says", tostring(text)) end
M.SendAddonMessage = function(u, prefix, msg) rec(u.tag, "addon", tostring(prefix) .. " " .. tostring(msg)) end
M.NearTeleport = function(u, x, y, z) rec(u.tag, "moved", string.format("%.0f yd", math.sqrt((x - u.x) ^ 2 + (y - u.y) ^ 2))); u.x, u.y = x, y end
M.Teleport = function(u, map, x, y) rec(u.tag, "teleport", args(map, x, y)) end
M.Relocate = M.NearTeleport

local function new_unit(kind, side, tag)
    NEXT_GUID = NEXT_GUID + 1
    local u = { guid = NEXT_GUID, t = kind == "player" and 4 or 3, side = side, tag = tag, level = 80,
        hp = kind == "player" and 24000 or 12600, x = 0, y = 0, z = 0, o = 0, auras = {}, speed = {}, fields = {},
        power = 8000, maxpower = 10000, entry = kind == "player" and 0 or 30000 }
    u.maxhp = u.hp
    setmetatable(u, { __index = function(self, k)
        if type(k) ~= "string" or not k:match("^%u") then return nil end
        local f = M[k]
        if f then return f end
        if k:match("^Is") or k:match("^Has") or k:match("^Can") then
            return function() return false end
        end
        if k:match("^Get") then
            return function() return 0 end
        end
        return function(u2, ...)
            rec(u2.tag, k, args(...))
        end
    end })
    UNITS[u.guid] = u
    return u
end
M.SpawnCreature = function(u, entry, x, y, z)
    local c = new_unit("creature", u.side, "summon" .. tostring(entry))
    c.x, c.y, c.z, c.entry, c.summoned = x or u.x, y or u.y, z or u.z, entry, true
    rec(u.tag, "summons", "creature " .. tostring(entry))
    return c
end
M.SummonCreature = M.SpawnCreature
local GO = setmetatable({}, { __index = function(_, k)
    if type(k) ~= "string" or not k:match("^%u") then return nil end
    if k:match("^Is") or k:match("^Has") then return function() return true end end
    if k == "GetGUID" or k == "GetGUIDLow" then return function(g) return g.guid end end
    if k == "GetX" then return function(g) return g.x end end
    if k == "GetY" then return function(g) return g.y end end
    if k == "GetZ" then return function(g) return g.z end end
    if k == "GetMap" then return function() return MAP end end
    if k == "RegisterEvent" then return function(g, fn, ms, reps) return add_timer(fn, ms, reps, g) end end
    if k:match("^Get") then return function() return 0 end end
    return function() end
end })
M.SummonGameObject = function(u, entry, x, y, z)
    NEXT_GUID = NEXT_GUID + 1
    rec(u.tag, "summons", "object " .. tostring(entry))
    return setmetatable({ guid = NEXT_GUID, x = x or u.x, y = y or u.y, z = z or u.z, tag = "object" }, { __index = GO })
end
MAP = setmetatable({ tag = "map" }, { __index = function(_, k)
    if type(k) ~= "string" or not k:match("^%u") then return nil end
    if k == "GetWorldObject" then return function(_, g) local u = UNITS[tonumber(g) or g]; return u and not u.gone and u or nil end end
    if k == "GetPlayers" then return function() local o = {}; for _, u in pairs(UNITS) do if u.t == 4 and not u.gone then o[#o + 1] = u end end; return o end end
    if k == "GetCreatures" then return function() local o = {}; for _, u in pairs(UNITS) do if u.t == 3 and not u.gone then o[#o + 1] = u end end; return o end end
    if k:match("^Is") or k:match("^Has") then return function() return false end end
    if k == "GetName" then return function() return "Map" end end
    if k:match("^Get") then return function() return 0 end end
    return function() end
end })
function GetMapById() return MAP end
function GetPlayerByGUID(g) local u = UNITS[tonumber(g) or g]; return u and u.t == 4 and not u.gone and u or nil end
function GetPlayerByName() return nil end
function GetPlayersInWorld() local o = {}; for _, u in pairs(UNITS) do if u.t == 4 and not u.gone then o[#o + 1] = u end end; return o end
function GetGUIDLow(g) return g end
function GetGUIDType() return 0 end
function GetGUIDEntry() return 0 end
function GetItemLink() return "[item]" end
function SendWorldMessage() end
function GetUnitGUID(g) return g end
function GetPlayerGUID(g) return g end

-- The SFX channel, recorded.
RUSTWRATH_SFX = setmetatable({}, { __index = function(_, name)
    return function(id) rec("sfx", "look", name .. " " .. tostring(id)); return 1 end
end })

-- Load --------------------------------------------------------------------------------------
dofile(DIR .. "/rustwrath_alchemy_data.lua")
dofile(DIR .. "/rustwrath_alchemy_effects.lua")
local E = RUSTWRATH_ALCHEMY_EFFECTS
local OWNER, CURRENT = {}, "engine"
local define = E.define
E.define = function(id, apply, ward)
    OWNER[id] = CURRENT
    return define(id, apply, ward)
end
local SHAPE_META = {}
local shape = E.shape
E.shape = function(s)
    if s and s.key then SHAPE_META[s.key] = s end
    return shape(s)
end
local LOAD_ERR = {}
for _, name in ipairs(WAVES) do
    CURRENT = name
    local ok, err = pcall(dofile, DIR .. "/rustwrath_alchemy_" .. name .. ".lua")
    if not ok then LOAD_ERR[#LOAD_ERR + 1] = name .. ": " .. tostring(err) end
end
E.ensure_shapes()
for key, id in pairs(E.SHAPE_ID) do SHAPE_KEY[id] = key end
-- One-shot setup events the files queued at load.
for _ = 1, 40 do
    NOW = NOW + 250
    run_timers()
end

local DATA = RUSTWRATH_ALCHEMY_DATA
local TIER = { 3, 4.5, 6, 7.5, 9 }
local HARMFUL = {}
for _, e in ipairs(DATA.effects) do HARMFUL[e.id] = e.harmful and true or false end

local function wipe()
    for g, u in pairs(UNITS) do u.gone = true; UNITS[g] = nil end
    for id, t in pairs(TIMERS) do
        if t.owner then TIMERS[id] = nil end
    end
end

-- One run: the effect alone. Helpful: a potion the player drinks. Harmful: a flask's splash on
-- a hostile creature (15 s base). Two foes and a friend stand within 4 yd.
local function run(effect, tier)
    wipe()
    NOW = NOW + 600000
    local player = new_unit("player", "a", "me")
    local friend = new_unit("player", "a", "friend")
    local mob = new_unit(FOE_PLAYER and "player" or "creature", "b", "foe")
    local mob2 = new_unit("creature", "b", "foe2")
    friend.x, mob.x, mob2.x, mob2.y = -3, 3, 3, 3
    friend.hp = 16000
    player.hp = 18000
    local harmful = HARMFUL[effect.id]
    local target = harmful and mob or player
    local brew = { base = harmful and "flask" or "potion",
        effects = { { kind = "quality", id = effect.id, strength = TIER[tier] } },
        by = player.guid, brewer = player.guid, no_burst = true,
        is_harmful = function(id) return HARMFUL[id] end }
    REC, T0 = {}, NOW
    local ok, err = pcall(E.apply, target, brew)
    if not ok then rec("apply", "ERROR", tostring(err)) end
    local span = (harmful and 15000 or 30000) * E.tier_duration(TIER[tier]) + 8000
    local step, next_fight = 250, 1000
    for _ = 1, math.floor(span / step) do
        NOW = NOW + step
        run_timers()
        if NOW - T0 >= next_fight then
            next_fight = next_fight + 3000
            -- A round of fighting: I hit the foe, it hits me, my friend heals me.
            local saved = REC
            local function hub(kind, id, a, b, amount, tag)
                local r = fire(kind, id, a, b, amount)
                if type(r) == "number" and r ~= amount then
                    saved[#saved + 1] = { t = NOW - T0, who = tag, what = "rewrites", detail = amount .. "->" .. short(r) }
                end
            end
            if mob.hp > 1 and player.hp > 1 then
                hub("player", 66, player, mob, 1000, "my hit on foe")
                hub("creature", 7, mob, player, 800, "foe's hit on me")
                hub("player", 65, friend, player, 1500, "heal on me")
            end
        end
    end
    local out = REC
    REC = nil
    return out, ok
end

-- Summaries ---------------------------------------------------------------------------------
local QUIET = { timer = true, aura_removed = true, RemoveEvents = true }
local function summarise(list)
    local first, counts, order, sample = nil, {}, {}, {}
    local dmg, heal = {}, {}
    for _, r in ipairs(list) do
        if not QUIET[r.what] then
            if not first then first = r.t end
            local key = r.what
            if r.what == "shape" or r.what == "spell" or r.what == "aura" then
                key = r.what .. " " .. (r.detail:match("^[^=]+") or r.detail):gsub(" from .*", "")
            elseif r.what == "look" then
                key = "look " .. (r.detail:match("^%S+") or "")
            elseif r.what == "addon" then
                key = "addon " .. (r.detail:match("^%S+%s+%S+") or r.detail):sub(1, 24)
            end
            key = r.who .. ": " .. key
            if not counts[key] then
                counts[key] = 0
                order[#order + 1] = key
                sample[key] = { t = r.t, detail = r.detail }
            end
            counts[key] = counts[key] + 1
            if r.what == "damage" then dmg[r.who] = (dmg[r.who] or 0) + (tonumber(r.detail:match("^%-?%d+")) or 0) end
            if r.what == "heal" then heal[r.who] = (heal[r.who] or 0) + (tonumber(r.detail:match("^%-?%d+")) or 0) end
        end
    end
    local parts = {}
    for _, key in ipairs(order) do
        local s = sample[key]
        local d = s.detail
        if key:find(": shape ") or key:find(": spell ") or key:find(": aura ") then
            d = d:match("=(.*)$") or ""
            d = d:gsub(" from .*", "")
        end
        parts[#parts + 1] = string.format("%s%s%s @%.1fs%s", key, d ~= "" and " [" .. d .. "]" or "",
            counts[key] > 1 and (" x" .. counts[key]) or "", s.t / 1000, "")
    end
    local totals = {}
    for who, v in pairs(dmg) do totals[#totals + 1] = who .. " takes " .. v end
    for who, v in pairs(heal) do totals[#totals + 1] = who .. " healed " .. v end
    table.sort(totals)
    return first, parts, totals
end

local out = io.open(OUT_PATH, "w")
for _, e in ipairs(LOAD_ERR) do out:write("LOADERR\t" .. e .. "\n") end
local n = 0
for _, effect in ipairs(DATA.effects) do
    if not ONLY or effect.id:find(ONLY) then
        n = n + 1
        out:write(string.format("EFFECT\t%s\t%s\t%s\t%s\t%s\t%s\n", effect.id, OWNER[effect.id] or "engine",
            effect.harmful and "harmful" or "helpful", effect.name or "", (effect.effect or ""):gsub("[\t\n]", " "),
            E.NOT_LIVE[effect.id] and "NOT_LIVE" or ""))
        for _, tier in ipairs({ 1, 3, 5 }) do
            local list = run(effect, tier)
            local first, parts, totals = summarise(list)
            out:write(string.format("T%d\t%s\t%s\t%s\n", tier, first and string.format("%.1f", first / 1000) or "never",
                table.concat(totals, "; "), table.concat(parts, " | ")))
        end
    end
end
out:close()
print("audited " .. n .. " effects; load errors: " .. #LOAD_ERR)
