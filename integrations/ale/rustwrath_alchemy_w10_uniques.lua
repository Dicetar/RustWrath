--[[
RustWrath alchemy, wave 10a: the hidden uniques. ALE (Eluna) Lua 5.2, live; no core rebuild and no
restart.

Design: docs/architecture/alchemy-essence-mixing.md (hidden uniques are the biggest recipes and form
first; they are reached by exact proportions of four or five essences). Candidates and verdicts:
.scratch/project-b/research/alchemy-effect-catalog.md section 4 and
.scratch/project-b/research/feasibility-L-Q-uniques-modifiers.md section 4.

Every GO and SIMPLIFY candidate is built here as a distinct unique effect: E8 Headology and M1
Fuligin are GO+C and wait for wave 9's client pieces, so they are skipped. Several uniques already
have an ordinary cousin in an earlier wave (for example compound_debt named "Compound Interest" or
time_fault). Those rows stay as the ordinary clue; this file owns the hidden layer under new stable
ids (the u_ prefix). When the engine learns to read unique/essences it should drop the ordinary
cousin from the ordinary recipe pool; this file does not edit other waves.

What this file adds, through the effect engine's extension API (rustwrath_alchemy_effects.lua):
- one data row per unique in RUSTWRATH_ALCHEMY_DATA.effects, with unique = true and an essences
  list of four or five of the thirteen essences (the anchor is always one of them);
- each unique's behaviour (E.define) and its spell shapes (E.shape, fixed ids 859800-859899; this
  file's block, never reuse or renumber one);
- one damage rewrite and one heal rewrite (E.on_damage / E.on_heal);
- its own hooks, each registered once at load and each leaving at once when nobody carries the
  effect it serves: periodic ticks, aura apply/remove (the ledger), spell damage taken, text
  emotes, chat, kills, loot, death, logout and the ALE state close (reload).

Safety rules kept (task and the review-common bug list):
- Every shape is cast with a positive duration; nothing can become permanent. On end, death,
  logout and reload the file's auras are removed and its summons dismissed.
- Harmful effects only land on the brewer's foes; a warded splash never lands a helpful or ward
  form on a foe. No same-side player, neutral NPC, vendor, guard or pet is harmed.
- A price paid by a unit lowers health directly and stops at 1 (F.hurt): it never crosses the
  shared damage hub, so another wave's "takes more damage" rewrite cannot make it lethal.
- A scripted strike (F.strike) never kills a player outright: it is clamped to leave at least one
  point of health; creatures can still die to it.
- Players are never moved, charmed or possessed by script. Where a unique needs displacement,
  creatures are moved (NearTeleport) and players are answered with the engine's stock knockback
  shape or a short bounded debuff only.
- Creature fields this file changes (faction for Two-Coloured Hat, regeneration for Mind Wipe) are
  recorded and restored only while the value is still this file's, and every one is restored on a
  reload first.
- Only existing creature_template entries are summoned (checked at load); every summon is timed,
  capped per owner and server-wide, gives no loot, XP or reputation, and never casts a player spell.

Install: copy into the server's lua_scripts with the other alchemy files. It loads after
rustwrath_alchemy_effects.lua and rustwrath_alchemy_data.lua, before the engine's setup event makes
the shapes live.
]]

local E = RUSTWRATH_ALCHEMY_EFFECTS
local DATA = RUSTWRATH_ALCHEMY_DATA

local function log(text)
    PrintInfo("[alchemy w10 uniques] " .. tostring(text))
end

if type(E) ~= "table" or type(E.define) ~= "function" or type(E.shape) ~= "function"
    or type(E.on_damage) ~= "function" or type(E.on_heal) ~= "function" or type(E.cast) ~= "function"
    or type(E.pct) ~= "function" or type(E.SHAPE_ID) ~= "table" or type(E.CLONE) ~= "table" then
    log("not loaded: the effect engine's extension API (rustwrath_alchemy_effects.lua) is missing")
    return
end
if type(DATA) ~= "table" or type(DATA.effects) ~= "table" then
    log("not loaded: RUSTWRATH_ALCHEMY_DATA.effects (rustwrath_alchemy_data.lua) is missing")
    return
end

local pct = E.pct
local BT = string.char(96)

-- Everything this file keeps, in two tables, so the file has few top-level locals.
local F = {
    S = {},          -- per-effect state: F.S[effect][guid key] = { gen, t0, ms, ... }
    gen = 0,         -- one never-reset generation counter for every state and timed shape
    emit = 0,        -- > 0 while this file deals its own damage or heal (re-entry guard)
    sums = {},       -- guid key -> summon record
    orig = {},       -- creature guid key -> faction/regeneration record
    led = {},        -- guid key -> { order = { aura ids }, count = { [id] = n } }
    dollof = {},     -- doll guid key -> Dollhouse state
    fusionof = {},   -- either partner's guid key -> Fusion state
    cd = {},         -- "what:guid key" -> { t, ms }
    failed = {},     -- hook name -> true once its failure was logged
    added = {},      -- effect ids this file added
    elig = {},       -- summon entry -> may be copied
    act = {},        -- guid key -> last "acted" time (Scheherazade's Night)
    kneel = {},      -- guid key -> time a /kneel was last seen (Commandments)
}

local C = {
    BASE = 859800,
    MINE_LOW = 859800, MINE_HIGH = 859899,
    TRIGGER = 12999,     -- World Invisible Trigger: never a target
    TIMED = 3,           -- TEMPSUMMON_TIMED_DESPAWN
    MONSTER = 14,        -- hostile to all
    FALLBACK = 35,       -- friendly fallback for a faction lookup
    PHYSICAL = 1, HOLY = 2, FIRE = 4, NATURE = 8, FROST = 16, SHADOW = 32, ALL = 127,
    CONTROL_MS = 6000,   -- no scripted root, stun or silence lasts longer than this
    LIFE = 60000,        -- a summon's ordinary life
    LIFE_CAP = 120000,
    OWNER_CAP = 3,
    SERVER_CAP = 40,
    -- spell_dbc Attributes: aura is a debuff | no aura cancel, as the other waves write them.
    DEBUFF = "(" .. BT .. "Attributes" .. BT .. " | 67108864 | 2147483648)",
    NOCANCEL = "(" .. BT .. "Attributes" .. BT .. " | 2147483648)",
}

-- Common helpers -----------------------------------------------------------------------------------

local function key(u)
    return tostring(u:GetGUID())
end

local function now()
    return GetCurrTime()
end

local function age(t)
    return GetCurrTime() - t
end

local function is_player(u)
    return u and u:GetTypeId() == 4
end

local function is_creature(u)
    return u and u:GetTypeId() == 3
end

local function boss(u)
    return is_creature(u) and (u:IsWorldBoss() or u:IsDungeonBoss())
end

local function span(ms, cap)
    return math.max(1000, math.min(math.floor(ms or 0), cap or C.LIFE_CAP))
end

local function ctl(ms)
    return math.max(1, math.min(span(ms), C.CONTROL_MS))
end

local function clamp(v, lo, hi)
    return math.max(lo, math.min(hi, v))
end

local function active(eff, k)
    local t = F.S[eff]
    local s = t and t[k]
    if s and age(s.t0) < s.ms then
        return s
    end
end

local function left(s)
    return math.max(0, s.ms - age(s.t0))
end

local function where(u)
    return { x = u:GetX(), y = u:GetY(), z = u:GetZ() }
end

local function flat(ax, ay, bx, by)
    return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

-- Movement, creature-safe. Unit:IsMoving is a Player method in ALE, so a creature's motion is read
-- from its position between ticks (and a player answers directly). Used by the law and rot ticks.
function F.moving(u, st)
    if is_player(u) then
        return u:IsMoving()
    end
    if not st.track then
        st.track = {}
    end
    local k = key(u)
    local last = st.track[k]
    local x, y = u:GetX(), u:GetY()
    st.track[k] = { x = x, y = y }
    if not last then
        return false
    end
    return flat(x, y, last.x, last.y) > 0.5
end

-- A folded-back creature lands on the ground: the map's height at the destination keeps a teleport
-- from stranding it under the terrain. Without a terrain answer the caller's Z is kept.
function F.ground(u, x, y, z)
    local ok, map = pcall(function() return u:GetMap() end)
    if not ok or not map then
        return z
    end
    local okh, h = pcall(function() return map:GetHeight(x, y) end)
    if okh and type(h) == "number" then
        return h
    end
    return z
end

local function find(guid, near)
    if not guid then
        return nil
    end
    local p = GetPlayerByGUID(guid)
    if p then
        return p
    end
    local map = near and near:GetMap()
    return map and map:GetWorldObject(guid) or nil
end

local function tell(u, text)
    if is_player(u) then
        u:SendBroadcastMessage("|cffb07cff[Alchemy]|r " .. text)
    end
end

function F.guard(name, fn, ...)
    local ok, r = pcall(fn, ...)
    if ok then
        return r
    end
    if not F.failed[name] then
        F.failed[name] = true
        log(name .. " failed: " .. tostring(r))
    end
end

-- A cooldown: true while it runs, else it starts now and the answer is false.
function F.cooling(u, what, ms)
    local ck = what .. ":" .. key(u)
    local c = F.cd[ck]
    if c and age(c.t) < c.ms then
        return true
    end
    F.cd[ck] = { t = now(), ms = ms }
    return false
end

-- Relations -----------------------------------------------------------------------------------------

function F.by(brew)
    return brew and (brew.by or brew.brewer) or nil
end

function F.warded(brew)
    for _, e in ipairs((brew and brew.effects) or {}) do
        if e.kind == "modifier" and e.id == "ward" then
            return true
        end
    end
    return false
end

function F.friendly_to(a, b)
    if not a or not b or a:GetMapId() ~= b:GetMapId() then
        return false
    end
    local d = a:GetDistance(b)
    if d > 80 then
        return false
    end
    local bk = key(b)
    for _, v in ipairs(a:GetFriendlyUnitsInRange(d + 2) or {}) do
        if key(v) == bk then
            return true
        end
    end
    return false
end

function F.hostile_to(a, b)
    if not a or not b or a:GetMapId() ~= b:GetMapId() then
        return false
    end
    local d = a:GetDistance(b)
    if d > 80 then
        return false
    end
    local bk = key(b)
    local list
    if is_player(b) then
        list = a:GetPlayersInRange(d + 2, 1, 0)
    else
        list = a:GetCreaturesInRange(d + 2, b:GetEntry(), 1, 0)
    end
    for _, v in ipairs(list or {}) do
        if key(v) == bk then
            return true
        end
    end
    return false
end

-- Which side of the brewer u is on: "help" for a drinker and the brewer's own side, "harm" for
-- everyone else. With the brewer out of reach: players help, creatures harm.
function F.side(u, brew)
    local by = F.by(brew)
    if not by then
        return "help"
    end
    if tostring(by) == key(u) then
        return "help"
    end
    local b = find(by, u)
    if not b then
        return is_player(u) and "help" or "harm"
    end
    return F.friendly_to(b, u) and "help" or "harm"
end

function F.is_foe(st, u)
    local b = st.by and find(st.by, u)
    if not b then
        return is_creature(u)
    end
    return F.hostile_to(b, u)
end

-- Never-lethal price: lower health directly, clamped to at least 1. Never through the damage hub.
function F.hurt(u, amount)
    amount = math.floor((amount or 0) + 0.5)
    if not u or amount < 1 or u:IsDead() then
        return 0
    end
    local hp = u:GetHealth()
    if hp <= 1 then
        return 0
    end
    amount = math.min(amount, hp - 1)
    u:SetHealth(hp - amount)
    return amount
end

-- A scripted strike through a school nuke shape. It leaves a player at least 1 health, so a single
-- tick can never delete a player; a creature can die to it.
function F.strike(u, amount, school)
    amount = math.floor((amount or 0) + 0.5)
    if not u or amount < 1 or u:IsDead() then
        return
    end
    amount = math.min(amount, math.max(1, math.floor(u:GetMaxHealth() * 0.4)))
    if is_player(u) then
        amount = math.min(amount, math.max(0, u:GetHealth() - 1))
    end
    if amount < 1 then
        return
    end
    F.emit = F.emit + 1
    pcall(E.cast, u, school or "nuke_shadow", amount)
    F.emit = F.emit - 1
end

function F.heal(u, amount)
    amount = math.floor((amount or 0) + 0.5)
    if not u or amount < 1 or u:IsDead() then
        return
    end
    F.emit = F.emit + 1
    pcall(E.cast, u, "heal", amount)
    F.emit = F.emit - 1
end

-- Sums an area's health percentage, used by Sorrowful Toll.
function F.avg_health(list)
    local sum, n = 0, 0
    for _, v in ipairs(list) do
        if not v:IsDead() then
            sum = sum + v:GetHealth() / math.max(1, v:GetMaxHealth())
            n = n + 1
        end
    end
    if n == 0 then
        return nil, 0
    end
    return sum / n, n
end

-- States and timed shapes ---------------------------------------------------------------------------

local finish

local function put(u, k, amount, ms)
    if not u or not ms or ms < 1 or not E.SHAPE_ID[k] then
        return false
    end
    return E.cast(u, k, amount or 0, math.floor(ms))
end

local function unput(u, k)
    local id = E.SHAPE_ID[k]
    if u and id then
        u:RemoveAura(id)
    end
end

local function finish(eff, k, u, why)
    local t = F.S[eff]
    local s = t and t[k]
    if not s then
        return
    end
    t[k] = nil
    if u then
        if s.marker and E.SHAPE_ID[s.marker] then
            u:RemoveAura(E.SHAPE_ID[s.marker])
        end
        if s.shapes then
            for name in pairs(s.shapes) do
                unput(u, name)
            end
        end
    end
    if s.on_end then
        local ok, err = pcall(s.on_end, u, s, why or "end")
        if not ok then
            log(eff .. ": ending failed: " .. tostring(err))
        end
    end
    if s.tag then
        F.let_go(u, s.tag)
    end
    if u and not F.watching(k) then
        F.led[k] = nil
    end
end

local function begin(eff, u, ms, marker, amount)
    F.S[eff] = F.S[eff] or {}
    local k = key(u)
    local old = F.S[eff][k]
    local running = old and age(old.t0) < old.ms
    local s = running and old or {}
    F.gen = F.gen + 1
    s.gen = F.gen
    s.t0, s.ms, s.guid = now(), math.max(1, math.floor(ms)), u:GetGUID()
    if marker then
        s.marker = marker
        put(u, marker, amount or 0, s.ms)
    end
    F.S[eff][k] = s
    local gen = s.gen
    u:RegisterEvent(function(_, _, _, obj)
        local cur = F.S[eff] and F.S[eff][k]
        if cur and cur.gen == gen then
            finish(eff, k, obj, "end")
        end
    end, s.ms, 1)
    return s, running
end

-- Runs fn(unit, state) every period ms while the state lasts; false stops it; death ends it.
local function every(u, eff, period, fn)
    local k = key(u)
    local s = F.S[eff] and F.S[eff][k]
    if not s then
        return
    end
    local gen = s.gen
    u:RegisterEvent(function(id, _, _, obj)
        local cur = F.S[eff] and F.S[eff][k]
        if not cur or cur.gen ~= gen or age(cur.t0) >= cur.ms then
            obj:RemoveEventById(id)
            return
        end
        if obj:IsDead() then
            obj:RemoveEventById(id)
            finish(eff, k, obj, "death")
            return
        end
        local ok, r = pcall(fn, obj, cur)
        if not ok then
            log(eff .. ": tick failed: " .. tostring(r))
            obj:RemoveEventById(id)
        elseif r == false then
            obj:RemoveEventById(id)
        end
    end, period, math.floor(s.ms / period) + 2)
end

-- Runs fn(unit) once, ms later, from the unit's own update (outside any hook).
local function later(u, ms, fn)
    u:RegisterEvent(function(_, _, _, obj)
        local ok, err = pcall(fn, obj)
        if not ok then
            log("deferred step failed: " .. tostring(err))
        end
    end, math.max(1, math.floor(ms)), 1)
end

-- The aura ledger: foreign auras that land on a unit while one of the ledger watchers is active.
-- ALE cannot list a unit's auras, so the ledger starts empty after a reload; that is tolerated.

function F.watching(k)
    return active("claimants", k) or active("thought", k) or active("thought_ward", k)
        or active("ripen", k) or active("nigredo", k)
end

function F.watch(u)
    return F.watching(key(u))
end

function F.ledger_add(u, aura)
    if not F.watch(u) then
        return
    end
    local id = aura:GetAuraId()
    if id >= C.MINE_LOW and id <= C.MINE_HIGH then
        return
    end
    local info = GetSpellInfo(id)
    if not info or info:IsPassive() then
        return
    end
    local k = key(u)
    local l = F.led[k]
    if not l then
        l = { order = {}, count = {} }
        F.led[k] = l
    end
    if (l.count[id] or 0) > 0 then
        l.count[id] = l.count[id] + 1
        return
    end
    l.count[id] = 1
    table.insert(l.order, id)
    if #l.order > 16 then
        table.remove(l.order, 1)
    end
end

function F.ledger_remove(u, aura)
    local l = F.led[key(u)]
    if not l then
        return
    end
    local id = aura:GetAuraId()
    local n = l.count[id]
    if not n then
        return
    end
    if n > 1 then
        l.count[id] = n - 1
        return
    end
    l.count[id] = nil
    for i, v in ipairs(l.order) do
        if v == id then
            table.remove(l.order, i)
            break
        end
    end
end

function F.ledger_list(u)
    local l = F.led[u and key(u)]
    return l and l.order or {}
end

-- Summons ---------------------------------------------------------------------------------------------

function F.copy_ok(entry)
    local v = F.elig[entry]
    if v ~= nil then
        return v
    end
    local ok = false
    local q = WorldDBQuery(string.format("SELECT 1 FROM creature_template WHERE entry = %d AND KillCredit1 = 0 "
        .. "AND KillCredit2 = 0 AND ScriptName = '' AND AIName = '' AND npcflag = 0 AND `rank` = 0", entry))
    if q then
        ok = true
        if WorldDBQuery(string.format("SELECT 1 FROM quest_template WHERE RequiredNpcOrGo1 = %d OR "
            .. "RequiredNpcOrGo2 = %d OR RequiredNpcOrGo3 = %d OR RequiredNpcOrGo4 = %d LIMIT 1", entry, entry,
            entry, entry)) then
            ok = false
        end
        if ok and WorldDBQuery("SELECT 1 FROM creature_onkill_reputation WHERE creature_id = " .. entry
            .. " LIMIT 1") then
            ok = false
        end
    end
    F.elig[entry] = ok
    return ok
end

function F.find_entry(names)
    local quoted = {}
    for _, n in ipairs(names) do
        table.insert(quoted, "'" .. n:gsub("'", "") .. "'")
    end
    local q = WorldDBQuery("SELECT entry FROM creature_template WHERE name IN (" .. table.concat(quoted, ",")
        .. ") AND npcflag = 0 AND `rank` = 0 AND KillCredit1 = 0 AND KillCredit2 = 0 AND ScriptName = '' "
        .. "AND AIName = '' LIMIT 8")
    if not q then
        return nil
    end
    local list = {}
    repeat
        table.insert(list, q:GetUInt32(0))
    until not q:NextRow()
    for _, e in ipairs(list) do
        if F.copy_ok(e) then
            return e
        end
    end
end

function F.find_type(ctype)
    local q = WorldDBQuery(string.format("SELECT entry FROM creature_template WHERE type = %d AND npcflag = 0 "
        .. "AND `rank` = 0 AND KillCredit1 = 0 AND KillCredit2 = 0 AND ScriptName = '' AND AIName = '' LIMIT 8",
        ctype))
    if not q then
        return nil
    end
    local list = {}
    repeat
        table.insert(list, q:GetUInt32(0))
    until not q:NextRow()
    for _, e in ipairs(list) do
        if F.copy_ok(e) then
            return e
        end
    end
end

function F.count_sums(owner_key)
    local n = 0
    for _, s in pairs(F.sums) do
        if s.owner == owner_key then
            n = n + 1
        end
    end
    return n
end

function F.dismiss(s)
    if not s or s.gone then
        return
    end
    s.gone = true
    F.sums[s.key] = nil
    local map = type(GetMapById) == "function" and GetMapById(s.map, s.inst) or nil
    local c = map and map:GetWorldObject(s.guid)
    if c and c:GetTypeId() == 3 then
        pcall(function() c:DespawnOrUnsummon(0) end)
    end
end

function F.dismiss_owner(owner)
    local ok = key(owner)
    local list = {}
    for _, s in pairs(F.sums) do
        if s.owner == ok then
            table.insert(list, s)
        end
    end
    for _, s in ipairs(list) do
        F.dismiss(s)
    end
end

-- Wave 8 asks every wave whether a unit is one of its summons (E.is_alchemy_summon).
E.summon_checks = E.summon_checks or {}
E.summon_checks.w10 = function(u)
    return F.sums[key(u)] ~= nil
end

function F.spawn(owner, entry, x, y, z, ms, opts)
    opts = opts or {}
    if not owner or not entry or not F.copy_ok(entry) then
        return nil
    end
    -- A summon never calls summons of its own (a cloud that catches them would chain).
    if E.is_alchemy_summon and E.is_alchemy_summon(owner) then
        return nil
    end
    local owner_key = key(owner)
    if F.count_sums(owner_key) >= C.OWNER_CAP then
        for _, s in pairs(F.sums) do
            if s.owner == owner_key then
                F.dismiss(s)
                break
            end
        end
    end
    local n = 0
    for _ in pairs(F.sums) do
        n = n + 1
    end
    if n >= C.SERVER_CAP then
        return nil
    end
    -- The spawn point is grounded like a fold-back, so no summon starts under the terrain.
    z = F.ground(owner, x, y, z)
    local c = owner:SpawnCreature(entry, x, y, z, owner:GetO(), C.TIMED, math.floor(ms) + 3000)
    if not c then
        return nil
    end
    pcall(function() c:SetLevel(math.max(1, math.min(83, owner:GetLevel()))) end)
    pcall(function() c:SetLootMode(0) end)
    pcall(function() c:SetDisableReputationGain(true) end)
    if opts.display then
        pcall(function() c:SetDisplayId(opts.display) end)
    end
    if opts.scale then
        pcall(function() c:SetScale(opts.scale) end)
    end
    if opts.maxhealth then
        pcall(function()
            c:SetMaxHealth(opts.maxhealth)
            c:SetHealth(opts.maxhealth)
        end)
    end
    c:SetFaction(opts.ally and owner:GetFaction() or C.MONSTER)
    put(c, "u_m_summon", 0, math.floor(ms) + 2500)
    local s = {
        key = key(c), guid = c:GetGUID(), owner = owner_key, owner_guid = owner:GetGUID(),
        map = owner:GetMapId(), inst = owner:GetInstanceId(), until_ = now() + ms,
        entry = entry, ally = opts.ally and true or false, kind = opts.kind,
        target_guid = opts.target and opts.target:GetGUID() or nil, st = opts.st,
    }
    F.sums[s.key] = s
    if opts.follow then
        pcall(function() c:MoveFollow(opts.follow, 2, 0) end)
    end
    if opts.target then
        pcall(function() c:AttackStart(opts.target) end)
    end
    -- Stats from the summoner and the brew's tier, and a skill or two: wave 8's summon kit, looked
    -- up at call time (that file loads after this one). Kinds without a kit entry keep their stats.
    if type(E.summon_kit) == "function" then
        E.summon_kit(c, owner, { kind = "u_" .. tostring(opts.kind), ally = opts.ally, ms = ms,
            s = opts.st and opts.st.s, maxhealth = opts.maxhealth, target = opts.target })
    end
    return c
end

function F.sum_tick()
    local t = now()
    for k, s in pairs(F.sums) do
        local map = type(GetMapById) == "function" and GetMapById(s.map, s.inst) or nil
        local c = map and map:GetWorldObject(s.guid)
        local owner = map and map:GetWorldObject(s.owner_guid)
        if not c or c:GetTypeId() ~= 3 or c:IsDead() or t >= s.until_
            or not owner or owner:IsDead() or owner:GetMapId() ~= s.map then
            F.dismiss(s)
        end
    end
end

-- Creature fields this file changes: faction (Two-Coloured Hat) and health regeneration
-- (Mind Wipe). The first holder records the original; only a value still equal to this file's is
-- restored, and a reload restores every entry first (the Lua tables do not survive it).

function F.hold_faction(c)
    local k = key(c)
    local o = F.orig[k]
    if not o then
        o = { guid = c:GetGUID(), map = c:GetMapId(), inst = c:GetInstanceId(), orig = c:GetFaction(),
            set = nil, tag = nil, regen = nil }
        F.orig[k] = o
    end
    return o
end

function F.set_faction(c, o, value)
    o.set = value
    c:SetFaction(value)
end

function F.let_go(c, tag)
    if not c then
        return
    end
    local o = F.orig[key(c)]
    if not o or (o.tag and o.tag ~= tag) then
        return
    end
    o.tag = nil
    if o.set and c:GetTypeId() == 3 and c:GetFaction() == o.set then
        c:SetFaction(o.orig)
        c:AttackStop()
        c:ClearThreatList()
    end
    if o.regen ~= nil and c:GetTypeId() == 3 and c:IsRegeneratingHealth() == false then
        c:SetRegeneratingHealth(o.regen)
    end
    o.set, o.regen = nil, nil
    F.orig[key(c)] = nil
end

function F.restore_all()
    for k, o in pairs(F.orig) do
        F.orig[k] = nil
        local map = type(GetMapById) == "function" and GetMapById(o.map, o.inst) or nil
        local c = map and map:GetWorldObject(o.guid)
        if c and c:GetTypeId() == 3 then
            if o.set and c:GetFaction() == o.set then
                pcall(function()
                    c:SetFaction(o.orig)
                    c:AttackStop()
                    c:ClearThreatList()
                end)
            end
            if o.regen ~= nil and c:IsRegeneratingHealth() == false then
                pcall(function() c:SetRegeneratingHealth(o.regen) end)
            end
        end
    end
end

-- Shapes: 859800-859899 ------------------------------------------------------------------------------

local function shape(n, k, aura, misc, school, name, icon, harmful, set)
    local cols = { Attributes = harmful and C.DEBUFF or C.NOCANCEL, EffectAuraPeriod_1 = "0" }
    for col, v in pairs(set or {}) do
        cols[col] = v
    end
    E.shape({ id = C.BASE + n, key = k, from = E.CLONE.self_aura, aura = aura, misc = misc, school = school,
        set = cols, display = { name, icon } })
end

local function marker(n, k, name, icon, harmful)
    shape(n, k, 4, 0, nil, name, icon, harmful)
end

-- Effect markers (one per unique, so the aura bar names what is happening).
marker(1, "u_m_toll", "Sorrowful Toll", "Spell_Holy_BorrowedTime", false)
marker(2, "u_m_fault", "Time Fault", "Spell_Arcane_Arcane04", true)
marker(3, "u_m_clock", "Stopped Clock", "Spell_Frost_Stun", true)
marker(4, "u_m_domino", "Domino Link", "Spell_Shadow_ShadowBolt", true)
marker(5, "u_m_moth", "Moth-Wing Pattern", "Spell_Shadow_MindSteal", true)
marker(6, "u_m_needle", "Koschei's Needle", "INV_Misc_Bone_01", false)
marker(7, "u_m_night", "Scheherazade's Night", "Spell_Holy_BorrowedTime", false)
marker(8, "u_m_follower", "Unavoidable Follower", "Spell_Shadow_Shadowform", true)
marker(9, "u_m_hat", "Two-Coloured Hat", "INV_Misc_Hat_01", false)
marker(10, "u_m_interest", "Compound Interest", "INV_Misc_Coin_01", true)
marker(11, "u_m_border", "Wraparound Border", "Spell_Arcane_Blink", true)
marker(12, "u_m_clap", "Clap Swap", "Ability_Warrior_BattleShout", false)
marker(13, "u_m_fusion", "Fusion", "Spell_Shadow_Shadowform", false)
marker(14, "u_m_eggshell", "Eggshell", "INV_Egg_02", true)
marker(15, "u_m_snapback", "Six-Second Snapback", "Spell_Holy_BorrowedTime", false)
marker(16, "u_m_double", "Doomed Double", "Spell_Shadow_Shadowform", false)
marker(17, "u_m_claimants", "Three Claimants", "Spell_Shadow_CurseOfSargeras", false)
marker(18, "u_m_arbiter", "Arbiter's Law", "Spell_Holy_FistOfJustice", true)
marker(19, "u_m_court", "Courtroom", "Spell_Holy_FistOfJustice", true)
marker(20, "u_m_command", "Commandments", "Spell_Holy_SealOfWrath", true)
marker(21, "u_m_clause", "Scenario Clause", "INV_Misc_Book_09", true)
marker(22, "u_m_thought", "Three-Thought Limit", "Spell_Shadow_Brainwash", true)
marker(23, "u_m_grinder", "Meat Grinder", "Spell_Shadow_ShadowBolt", true)
marker(24, "u_m_emission", "Emission", "Spell_Nature_CallStorm", true)
marker(25, "u_m_ripen", "Ripening", "Spell_Nature_Regeneration", true)
marker(26, "u_m_word", "Living Sound-Word", "Spell_Shadow_MindSteal", false)
marker(27, "u_m_gilded", "Gilded Curse", "Spell_Holy_InnerFire", true)
marker(28, "u_m_wind", "Kamaitachi Wind", "Spell_Nature_Cyclone", true)
marker(29, "u_m_wordspirit", "Word-Spirit", "INV_Misc_Book_09", false)
marker(30, "u_m_okuri", "Okuri-inu", "Ability_Hunter_Pet_Wolf", false)
marker(31, "u_m_gebbeth", "Gebbeth Shadow", "Spell_Shadow_Shadowform", true)
marker(32, "u_m_dose", "Lethal Dose", "Ability_Creature_Poison_05", true)
marker(33, "u_m_plague", "Plague Carrier", "Ability_Creature_Poison_05", true)
marker(34, "u_m_doll", "Dollhouse", "INV_Misc_Toy_04", true)
marker(35, "u_m_wipe", "Mind Wipe", "Spell_Shadow_Brainwash", true)
marker(36, "u_m_rot", "Downhill Rot", "Ability_Creature_Poison_05", true)
marker(37, "u_m_door", "Death's Door", "Spell_Shadow_RaiseDead", false)
marker(38, "u_m_fastest", "Fastest Thing Dies", "Ability_Hunter_RunningShot", true)
marker(39, "u_m_nigredo", "Nigredo", "Spell_Shadow_Shadowform", true)
marker(40, "u_m_summon", "Alchemy Summon", "Spell_Shadow_SummonVoidWalker", false)

-- Shared auras.
shape(41, "u_root", 26, 0, nil, "Held Fast", "Spell_Nature_StrangleVines", true, { Mechanic = "7" })
shape(42, "u_stun", 12, 0, nil, "Struck Down", "Spell_Frost_Stun", true, { Mechanic = "12" })
shape(43, "u_slow", 33, 0, nil, "Mired", "Spell_Nature_Slow", true, { Mechanic = "11" })
shape(44, "u_fear", 7, 0, nil, "Panicked", "Spell_Shadow_PsychicScream", true, { Mechanic = "5" })
shape(45, "u_confuse", 5, 0, nil, "Disoriented", "Spell_Shadow_MindSteal", true, { Mechanic = "2" })
shape(46, "u_silence", 27, 0, nil, "Silenced", "Spell_Holy_Silence", true, { Mechanic = "9" })
shape(47, "u_disarm", 67, 0, nil, "Disarmed", "Ability_Warrior_Disarm", true)
shape(48, "u_pacify", 25, 0, nil, "Pacified", "Spell_Holy_SealOfWrath", true)
shape(49, "u_dmg_taken", 87, C.ALL, nil, "Exposed", "Ability_Warrior_Sunder", true)
shape(50, "u_dmg_done", 79, C.ALL, nil, "Fierce", "Spell_Shadow_UnholyFrenzy", false)
shape(51, "u_heal_taken", 118, 0, nil, "Withered", "Spell_Shadow_AbominationExplosion", true)
shape(52, "u_armor", 22, C.PHYSICAL, nil, "Thick Hide", "Spell_Nature_StoneSkinTotem", false)
shape(53, "u_max_health", 34, 0, nil, "Grown", "Spell_Nature_Strength", false)
shape(54, "u_scale", 61, 0, nil, "Resized", "Spell_Nature_Strength", false)
shape(55, "u_speed", 31, 0, nil, "Swift", "Ability_Rogue_Sprint", false)
shape(56, "u_spell_power", 13, 126, nil, "Focused", "Spell_Holy_MagicalSentry", false)
shape(57, "u_spell_crit", 57, 0, nil, "Keen", "Spell_Holy_MindVision", false)
shape(58, "u_absorb", 69, C.ALL, nil, "Halo", "Spell_Holy_PowerWordShield", false)
shape(59, "u_thorns_fire", 15, 0, C.FIRE, "Searing Aura", "Spell_Fire_Immolation", false)
shape(60, "u_detect", 17, 0, nil, "Radiant", "Spell_Holy_Restoration", false)
shape(61, "u_invis", 18, 0, nil, "Unseen", "Spell_Shadow_DetectInvisibility", false)
shape(62, "u_immune_all", 39, C.ALL, nil, "Unkillable", "Spell_Shadow_AntiMagicShell", false)
shape(63, "u_immune_root", 77, 7, nil, "Unbound", "Spell_Holy_Restoration", false)
shape(64, "u_immune_stun", 77, 12, nil, "Steadfast", "Spell_Holy_Restoration", false)
shape(65, "u_immune_fear", 77, 5, nil, "Fearless", "Spell_Holy_Restoration", false)
shape(66, "u_immune_silence", 77, 9, nil, "Clear Voice", "Spell_Holy_Restoration", false)
shape(67, "u_immune_disorient", 77, 2, nil, "Clear Mind", "Spell_Holy_Restoration", false)
shape(68, "u_immune_snare", 77, 11, nil, "Unhindered", "Spell_Holy_Restoration", false)
shape(69, "u_mana_regen", 85, 0, nil, "Clarity", "Spell_Nature_ManaRegenTotem", false)
shape(70, "u_melee_haste", 192, 0, nil, "Hastened", "Spell_Nature_BloodLust", false)
shape(71, "u_cast_haste", 65, 0, nil, "Quickened", "Spell_Nature_Lightning", false)
shape(72, "u_attack_power", 99, 0, nil, "Empowered", "Ability_Warrior_BattleShout", false)
shape(73, "u_dmg_taken_fire", 87, C.FIRE, nil, "Kindled", "Spell_Fire_SoulBurn", true)
shape(74, "u_dmg_taken_frost", 87, C.FROST, nil, "Chilled", "Spell_Frost_FrostShock", true)
shape(75, "u_dmg_taken_nature", 87, C.NATURE, nil, "Festering", "Ability_Creature_Poison_05", true)
shape(76, "u_dmg_taken_shadow", 87, C.SHADOW, nil, "Shadowmarked", "Spell_Shadow_ShadowWordPain", true)
shape(77, "u_resist_shadow", 22, C.SHADOW, nil, "Shadow Ward", "Spell_Shadow_AntiShadow", false)
shape(78, "u_resist_fire", 22, C.FIRE, nil, "Fire Ward", "Spell_Fire_FireArmor", false)
shape(79, "u_dodge", 49, 0, nil, "Slippery", "Ability_Rogue_Evasion", false)
shape(80, "u_stats", 29, -1, nil, "Fortified", "Spell_Nature_Regeneration", false)
shape(81, "u_heal_done", 136, 0, nil, "Blessed", "Spell_Holy_SurgeOfLight", false)
shape(82, "u_water_breathing", 82, 0, nil, "Water Breathing", "Spell_Shadow_DemonBreath", false)
shape(83, "u_feather_fall", 105, 0, nil, "Lightness", "Spell_Magic_FeatherFall", false)
shape(84, "u_swim", 58, 0, nil, "Gale", "Spell_Nature_Cyclone", false)
shape(85, "u_silence_pacify", 60, 0, nil, "Mute and Bound", "Spell_Holy_Silence", true)
shape(86, "u_dmg_done_fire", 13, C.FIRE, nil, "Fire-Handed", "Spell_Fire_Fire", false)

-- Data rows -----------------------------------------------------------------------------------------
-- Every unique carries unique = true and 4-5 essences (the anchor is always one of them). Texts
-- travel over the addon protocol: no ':' '|' ';' ',' or TAB.

local ROWS = {
    { id = "u_sorrowful_toll", anchor = "life", name = "Sorrowful Toll",
        effect = "A bell averages the health of everyone near the bearer - a comeback for a scattered group and a disaster for a full one",
        ward = "Sorrowful Chorus - the allies near the bearer are raised to their strongest member's health",
        harmful = false, unique = true, essences = { "life", "law", "mind", "chaos" } },
    { id = "u_time_fault", anchor = "time", name = "Time Fault",
        effect = "In a wide fault line healing becomes harm and damage over time becomes mending",
        ward = "Fault Line - only foes are turned around and the bearer's side is spared",
        harmful = true, unique = true, essences = { "time", "chaos", "life", "decay" } },
    { id = "u_stopped_clock", anchor = "time", name = "Stopped Clock",
        effect = "Time stops for everyone but the bearer - nearby foes freeze where they stand",
        ward = "Cogwork - foes freeze and the bearer's side is quickened instead",
        harmful = true, unique = true, essences = { "time", "cold", "shadow", "storm" } },
    { id = "u_domino_link", anchor = "life", name = "Domino Link",
        effect = "Up to four foes are linked - when one falls the others take a share of the loss",
        ward = "Domino Line - when a linked ally falls the rest are healed instead",
        harmful = true, unique = true, essences = { "life", "chaos", "law", "decay" } },
    { id = "u_moth_wing", anchor = "mind", name = "Moth-Wing Pattern",
        effect = "Foes facing the bearer are dazed and lose mana - strafe and side-step to escape",
        ward = "Wing Veil - the pattern shields the bearer's side and dazes only foes",
        harmful = true, unique = true, essences = { "mind", "shadow", "chaos", "motion" } },
    { id = "u_koschei_needle", anchor = "shadow", name = "Koschei's Needle",
        effect = "The bearer cannot die while a hidden needle survives nearby - find and break it",
        ward = "Needle Seeker - a brief unbreakable shell and a sight for hidden tokens",
        harmful = false, unique = true, essences = { "shadow", "chaos", "earth", "time" } },
    { id = "u_scheherazade_night", anchor = "time", name = "Scheherazade's Night",
        effect = "The bearer cannot die while it keeps acting - two still seconds and every postponed blow lands at once",
        ward = "Open Book - the night ends safely and the postponed blows become healing",
        harmful = false, unique = true, essences = { "time", "chaos", "mind", "life" } },
    { id = "u_unavoidable_follower", anchor = "shadow", name = "Unavoidable Follower",
        effect = "An unseen walker crosses every wall toward the bearer and drains it as it arrives",
        ward = "Shepherd - the walker takes one heavy blow for the bearer",
        harmful = true, unique = true, essences = { "shadow", "chaos", "time", "motion" } },
    { id = "u_two_coloured_hat", anchor = "mind", name = "Two-Coloured Hat",
        effect = "Nearby foes are split into two colours and set to fight each other",
        ward = "Hat Trick - the bearer's foes turn on each other but the field is otherwise still",
        harmful = false, unique = true, essences = { "mind", "chaos", "light", "law" } },
    { id = "u_compound_interest", anchor = "chaos", name = "Compound Interest",
        effect = "Damage to the bearer is booked and grows - burst it before the debt comes due",
        ward = "Payment Plan - the debt grows not at all and is paid back in a slow trickle",
        harmful = true, unique = true, essences = { "chaos", "time", "life", "law" } },
    { id = "u_wraparound_border", anchor = "motion", name = "Wraparound Border",
        effect = "A border no foe can leave - creatures are folded back across it and players are thrown back by the stock blast",
        ward = "Pathfinder - the bearer's side walks out freely",
        harmful = true, unique = true, essences = { "motion", "shadow", "law", "chaos" } },
    { id = "u_clap_swap", anchor = "motion", name = "Clap Swap",
        effect = "Clapping swaps two nearby creatures - players are staggered but never moved",
        ward = "Clap of Rescue - clapping pulls the bearer's ally out of trouble with a shield",
        harmful = false, unique = true, essences = { "motion", "mind", "chaos", "time" } },
    { id = "u_fusion", anchor = "life", name = "Fusion",
        effect = "Two bodies share one wound pool - part of every hit on one is paid by the other",
        ward = "Soul-Fused - only the bearer is wounded and both bodies grow",
        harmful = false, unique = true, essences = { "life", "chaos", "motion", "law" } },
    { id = "u_eggshell", anchor = "life", name = "Eggshell",
        effect = "The target is sealed in a shell - pacified silenced and held until it is struck three times",
        ward = "Egg Ward - the ally is sealed safely behind a shell of absorb",
        harmful = true, unique = true, essences = { "life", "shadow", "earth", "law" } },
    { id = "u_six_second_snapback", anchor = "time", name = "Six-Second Snapback",
        effect = "A killing blow snaps the bearer back to its health six seconds ago - creatures also snap back in place",
        ward = "Snap the Hunters - the killer is slowed and the bearer is steadied",
        harmful = false, unique = true, essences = { "time", "motion", "chaos", "law" } },
    { id = "u_doomed_double", anchor = "chaos", name = "Doomed Double",
        effect = "A double of the bearer takes part of every wound and one killing blow whole",
        ward = "Double Take - the double fights for the bearer against its foes",
        harmful = false, unique = true, essences = { "chaos", "time", "shadow", "life" } },
    { id = "u_three_claimants", anchor = "shadow", name = "Three Claimants",
        effect = "While three different schools of harm are on the bearer no single blow can kill it",
        ward = "Three Shields - each school of harm on the bearer grants an absorb layer",
        harmful = false, unique = true, essences = { "shadow", "law", "chaos", "mind" } },
    { id = "u_arbiters_law", anchor = "law", name = "Arbiter's Law",
        effect = "A patch of ground is given a law - no standing or no running or no healing - and breakers are punished",
        ward = "Arbiter's Grace - the bearer's side is exempt and armoured",
        harmful = true, unique = true, essences = { "law", "chaos", "earth", "light" } },
    { id = "u_courtroom", anchor = "law", name = "Courtroom",
        effect = "The area remembers what the bearer does - three kills or loots while under it bring a verdict",
        ward = "Acquittal - evidence is wiped and each charge shields the bearer",
        harmful = true, unique = true, essences = { "law", "light", "mind", "life" } },
    { id = "u_commandments", anchor = "law", name = "Commandments",
        effect = "Foes in the area must kneel - those who stand are judged and silenced",
        ward = "Mercy - the bearer's side is never judged and kneeling allies are mended",
        harmful = true, unique = true, essences = { "law", "mind", "earth", "light" } },
    { id = "u_scenario_clause", anchor = "law", name = "Scenario Clause",
        effect = "The area is handed a task and a timer - standing still or running on or leaving the mark brings a penalty",
        ward = "Safe Clause - only foes are judged",
        harmful = true, unique = true, essences = { "law", "time", "chaos", "mind" } },
    { id = "u_three_thought_limit", anchor = "law", name = "Three-Thought Limit",
        effect = "Only three effects may touch the bearer - a fourth pushes the oldest out",
        ward = "Thought Ward - the fourth is not pushed out and each effect shields the bearer",
        harmful = true, unique = true, essences = { "law", "mind", "shadow", "chaos" } },
    { id = "u_meat_grinder", anchor = "motion", name = "Meat Grinder",
        effect = "A grinding spot takes a huge bite out of the first foe to step on it and then cools",
        ward = "Grinder's Bypass - allies are never ground and foes are slowed instead",
        harmful = true, unique = true, essences = { "motion", "chaos", "life", "decay" } },
    { id = "u_emission", anchor = "storm", name = "Emission",
        effect = "At the end of a countdown a storm burst strikes every player still in the open area",
        ward = "Storm Cell - the burst heals the bearer's side instead",
        harmful = true, unique = true, essences = { "storm", "time", "shadow", "light" } },
    { id = "u_ripening", anchor = "time", name = "Ripening",
        effect = "Every effect that landed on the target while this ripened ends at once",
        ward = "Unripe - only harmful effects end and the target is mended",
        harmful = true, unique = true, essences = { "time", "decay", "life", "chaos" } },
    { id = "u_living_sound_word", anchor = "mind", name = "Living Sound-Word",
        effect = "A comic word is stamped on the target and becomes literally true",
        ward = "Kind Word - the word is a blessing",
        harmful = false, unique = true, essences = { "mind", "chaos", "motion", "life" } },
    { id = "u_gilded_curse", anchor = "earth", name = "Gilded Curse",
        effect = "A slow turn to gold - slowed then rooted then still - and the gilded body pays coin when it falls",
        ward = "Gilded Skin - armour up and slowed",
        harmful = true, unique = true, essences = { "earth", "light", "chaos", "law" } },
    { id = "u_kamaitachi_wind", anchor = "storm", name = "Kamaitachi Wind",
        effect = "Damage to the bearer is deferred until the wind stops and then lands all at once",
        ward = "Windward - the wind carries half the damage away and gives it back as healing",
        harmful = true, unique = true, essences = { "storm", "shadow", "decay", "motion" } },
    { id = "u_word_spirit", anchor = "mind", name = "Word-Spirit",
        effect = "The bearer's own words come true - saying it is fine mends and saying it is doomed hurts",
        ward = "True Word - only the kind statements come true",
        harmful = false, unique = true, essences = { "mind", "chaos", "life", "law" } },
    { id = "u_okuri_inu", anchor = "shadow", name = "Okuri-inu",
        effect = "A spectral dog guards the bearer but grows bolder with every stumble and may turn on it",
        ward = "Loyal Hound - the dog never turns and grows with every stumble",
        harmful = false, unique = true, essences = { "shadow", "law", "chaos", "motion" } },
    { id = "u_gebbeth_shadow", anchor = "shadow", name = "Gebbeth Shadow",
        effect = "The bearer's own shadow hunts it - fleeing feeds the shadow and striking it down grants a boon",
        ward = "Shadow Ally - the shadow hunts the bearer's foes instead",
        harmful = true, unique = true, essences = { "shadow", "mind", "light", "chaos" } },
    { id = "u_lethal_dose", anchor = "decay", name = "Lethal Dose",
        effect = "Any large heal on the bearer turns into poison - small mending is safe",
        ward = "Tolerance - the strongest heal each few seconds is halved and mends slowly instead",
        harmful = true, unique = true, essences = { "decay", "law", "life", "chaos" } },
    { id = "u_plague_carrier", anchor = "decay", name = "Plague Carrier",
        effect = "Foes in the area sicken until a hidden carrier among them is struck down",
        ward = "Carrier's Mercy - allies are immune and the carrier is revealed",
        harmful = true, unique = true, essences = { "decay", "chaos", "life", "shadow" } },
    { id = "u_dollhouse", anchor = "motion", name = "Dollhouse",
        effect = "A tiny doll of the target takes the blows and the real body feels every one",
        ward = "Doll Ward - blows on the doll are absorbed and mend the real body",
        harmful = true, unique = true, essences = { "motion", "earth", "mind", "shadow" } },
    { id = "u_mind_wipe", anchor = "mind", name = "Mind Wipe",
        effect = "A creature forgets the whole fight and walks home with its wounds - players only reel",
        ward = "Mercy - the creature forgets its anger and is mended",
        harmful = true, unique = true, essences = { "mind", "time", "shadow", "law" } },
    { id = "u_downhill_rot", anchor = "decay", name = "Downhill Rot",
        effect = "Every yard lost downhill while moving breeds rot - climbing is safe",
        ward = "Downhill Bloom - descending mends the bearer",
        harmful = true, unique = true, essences = { "decay", "earth", "motion", "life" } },
    { id = "u_deaths_door", anchor = "chaos", name = "Death's Door",
        effect = "The first killing blow leaves the bearer standing at one health - healing brings it back from the door",
        ward = "Stone Wall - the bearer is shielded and slowed effects slide off",
        harmful = false, unique = true, essences = { "chaos", "shadow", "life", "time" } },
    { id = "u_fastest_thing", anchor = "motion", name = "Fastest Thing Dies",
        effect = "A spectral hunter in the area chases whoever moves fastest and strikes on contact",
        ward = "Slow the Hunt - the hunter chases only foes",
        harmful = true, unique = true, essences = { "motion", "shadow", "law", "chaos" } },
    { id = "u_nigredo", anchor = "decay", name = "Nigredo",
        effect = "The target putrefies - its effects are stripped and it is weak - then it rises stronger for each one lost",
        ward = "Albedo - the bearer keeps its effects and rises anyway",
        harmful = true, unique = true, essences = { "decay", "light", "time", "life" } },
}

do
    local taken = {}
    for _, r in ipairs(DATA.effects) do
        taken[r.id] = true
    end
    for _, r in ipairs(ROWS) do
        if taken[r.id] then
            log("effect id already taken, row and behaviour skipped: " .. r.id)
        else
            table.insert(DATA.effects, r)
            F.added[r.id] = true
        end
    end
end

-- Effect registration ------------------------------------------------------------------------------

-- Every apply and ward is guarded; a warded splash never lands any of this file's forms on a foe.
local function def(id, apply, ward)
    if not F.added[id] then
        return
    end
    local function wrap(fn, what)
        if not fn then
            return nil
        end
        return function(u, s, amt, d, brew)
            if not u or u:IsDead() then
                return
            end
            if F.warded(brew) and F.side(u, brew) ~= "help" then
                return
            end
            return F.guard(id .. ":" .. what, fn, u, s, amt, d, brew)
        end
    end
    E.define(id, wrap(apply, "apply"), wrap(ward, "ward"))
end

-- Look up summon entries once; any missing entry only loses that summon.
C.E = {}
do
    local ok, err = pcall(function()
        C.E.wisp = F.find_entry({ "Wisp", "Forest Wisp" })
        C.E.wolf = F.find_entry({ "Wolf", "Dire Wolf", "Timber Wolf" }) or F.find_type(1)
        C.E.critter = F.find_entry({ "Rat", "Rabbit", "Squirrel" }) or F.find_type(8)
        C.E.humanoid = F.find_type(7)
        C.E.ghost = F.find_entry({ "Ghost", "Wisp", "Banshee" }) or C.E.wisp
    end)
    if not ok then
        log("world database lookups failed: " .. tostring(err))
    end
    for name, e in pairs(C.E) do
        if not e then
            log("no creature entry for " .. name .. ": that summon is skipped")
        end
    end
end

-- 1. Sorrowful Toll ---------------------------------------------------------------------------------
-- A one-shot: average the health percentage of the target's own side within 20 yards and set every
-- one of them to it (never below 1 for a foe; the brewer's side is never lowered). The ward raises
-- that side to its strongest member.

local function toll(u, s, d, brew, gentle)
    local ms = span(d, 60000)
    begin("toll", u, ms, "u_m_toll")
    local list = {}
    local seen = {}
    local function add(v)
        if v and not v:IsDead() and not seen[key(v)] and v:GetEntry() ~= C.TRIGGER then
            seen[key(v)] = true
            table.insert(list, v)
        end
    end
    add(u)
    for _, v in ipairs(u:GetFriendlyUnitsInRange(20) or {}) do
        add(v)
    end
    local avg, n = F.avg_health(list)
    if not avg then
        return
    end
    if gentle then
        local top = avg
        for _, v in ipairs(list) do
            top = math.max(top, v:GetHealth() / math.max(1, v:GetMaxHealth()))
        end
        avg = top
    end
    for _, v in ipairs(list) do
        local to = math.floor(v:GetMaxHealth() * avg)
        if gentle or F.side(v, brew) == "help" then
            to = math.max(to, v:GetHealth())
        else
            to = math.max(1, to)
        end
        to = clamp(to, 1, v:GetMaxHealth())
        if to ~= v:GetHealth() then
            v:SetHealth(to)
        end
    end
    tell(u, string.format("A bell tolls: %d souls are averaged to %d percent health.", n, math.floor(avg * 100)))
end

def("u_sorrowful_toll", function(u, s, amt, d, brew)
    toll(u, s, d, brew, false)
end, function(u, s, amt, d, brew)
    toll(u, s, d, brew, true)
end)

-- 2. Time Fault -------------------------------------------------------------------------------------
-- Zone state around the caster. Heals received inside become direct harm; damage-over-time ticks
-- inside become healing. The ward form (gentle) spares the brewer's side.

local function fault_zone(u)
    for _, st in pairs(F.S.fault or {}) do
        if age(st.t0) < st.ms and u:GetMapId() == st.map
            and (u:GetX() - st.x) ^ 2 + (u:GetY() - st.y) ^ 2 <= st.r * st.r then
            if F.is_foe(st, u) then
                return st
            end
        end
    end
end

def("u_time_fault", function(u, s, amt, d, brew)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("fault", u, ms, "u_m_fault")
    st.x, st.y, st.r, st.map = u:GetX(), u:GetY(), 14, u:GetMapId()
    st.by, st.gentle = F.by(brew), false
    tell(u, "A fault in time opens: healing turns to harm and rot to mending.")
end, function(u, s, amt, d, brew)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("fault", u, ms, "u_m_fault")
    st.x, st.y, st.r, st.map = u:GetX(), u:GetY(), 14, u:GetMapId()
    st.by, st.gentle = F.by(brew), true
    local allies = u:GetFriendlyUnitsInRange(14) or {}
    table.insert(allies, u)
    for _, v in ipairs(allies) do
        put(v, "u_absorb", math.max(1, s * v:GetLevel()), ms)
    end
    tell(u, "A fault in time opens for your foes alone.")
end)

-- 3. Stopped Clock ----------------------------------------------------------------------------------
-- Foes within 14 yards freeze (a bounded stun); the ward quickens the bearer's side as well.

def("u_stopped_clock", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    begin("clock", u, ms, "u_m_clock")
    local n = 0
    for _, v in ipairs(u:GetUnfriendlyUnitsInRange(14) or {}) do
        if not v:IsDead() and not boss(v) and not F.cooling(v, "clock", 12000) then
            put(v, "u_stun", 0, ctl(ms))
            put(v, "u_immune_stun", 0, ctl(ms) + 500)
            n = n + 1
        end
    end
    tell(u, string.format("The clock stops for %d foes.", n))
end, function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    begin("clock", u, ms, "u_m_clock")
    for _, v in ipairs(u:GetUnfriendlyUnitsInRange(14) or {}) do
        if not v:IsDead() and not boss(v) and not F.cooling(v, "clock", 12000) then
            put(v, "u_stun", 0, ctl(ms))
            put(v, "u_immune_stun", 0, ctl(ms) + 500)
        end
    end
    local allies = u:GetFriendlyUnitsInRange(14) or {}
    table.insert(allies, u)
    for _, v in ipairs(allies) do
        put(v, "u_melee_haste", pct(s, 3, 30), ms)
        put(v, "u_cast_haste", pct(s, 3, 30), ms)
    end
end)

-- 4. Domino Link ------------------------------------------------------------------------------------
-- Link up to four foes; when one dies the rest take a share of its loss. Ward links allies and heals.

local function domino(u, brew, ally)
    local ms = span(60000, C.LIFE_CAP)
    local st = begin(ally and "domino_ward" or "domino", u, ms, ally and nil or "u_m_domino")
    st.s, st.ally, st.by = 5, ally, F.by(brew)
    st.links, st.alive = {}, {}
    local function add(v)
        if v and not v:IsDead() and key(v) ~= key(u) and #st.links < 4 then
            st.links[#st.links + 1] = v:GetGUID()
            st.alive[key(v)] = true
        end
    end
    add(u)
    local list = ally and (u:GetFriendlyUnitsInRange(12) or {}) or (u:GetUnfriendlyUnitsInRange(12) or {})
    for _, v in ipairs(list) do
        add(v)
    end
    every(u, st.ally and "domino_ward" or "domino", 1000, function(x, cur)
        local alive = {}
        local died = false
        for _, guid in ipairs(cur.links) do
            local v = find(guid, x)
            if v and not v:IsDead() then
                alive[key(v)] = v
            elseif cur.alive[tostring(guid)] then
                died = true
            end
        end
        cur.alive = {}
        for k in pairs(alive) do
            cur.alive[k] = true
        end
        if died then
            for _, v in pairs(alive) do
                if not v:IsDead() then
                    if cur.ally then
                        F.heal(v, math.floor(v:GetMaxHealth() * 0.15))
                    else
                        F.strike(v, math.floor(v:GetMaxHealth() * 0.15), "nuke_shadow")
                    end
                end
            end
            tell(x, cur.ally and "A linked ally falls and the rest are mended." or "A link breaks and the rest feel it.")
        end
        if next(alive) == nil then
            return false
        end
    end)
end

def("u_domino_link", function(u, s, amt, d, brew)
    domino(u, brew, false)
end, function(u, s, amt, d, brew)
    domino(u, brew, true)
end)

-- 5. Moth-Wing Pattern ------------------------------------------------------------------------------
-- Foes facing the bearer are dazed and lose mana each half second. Ward keeps the bearer's side
-- shielded while foes are still dazed.

local function moth(u, s, d, gentle)
    local ms = span(d, C.LIFE_CAP)
    local st = begin(gentle and "moth_ward" or "moth", u, ms, "u_m_moth")
    st.s, st.gentle = s, gentle
    if gentle then
        local allies = u:GetFriendlyUnitsInRange(12) or {}
        table.insert(allies, u)
        for _, v in ipairs(allies) do
            put(v, "u_absorb", math.max(1, s * u:GetLevel()), ms)
        end
    end
    every(u, st.gentle and "moth_ward" or "moth", 500, function(x, cur)
        for _, v in ipairs(x:GetUnfriendlyUnitsInRange(20) or {}) do
            if not v:IsDead() and x:IsInFront(v) and not F.cooling(v, "moth", 3000) then
                put(v, "u_pacify", 0, 1500)
                local maxp = v:GetMaxPower(0) or 0
                if maxp > 0 then
                    local p = v:GetPower(0) or 0
                    v:SetPower(0, math.max(0, p - math.floor(maxp * 0.03 * cur.s)))
                end
            end
        end
    end)
end

def("u_moth_wing", function(u, s, amt, d)
    moth(u, s, d, false)
end, function(u, s, amt, d)
    moth(u, s, d, true)
end)

-- 6. Koschei's Needle -------------------------------------------------------------------------------
-- While a hidden token lives the bearer's killing blows are refused (health stops at 1). The token is
-- a small pacified hostile creature nearby; breaking it ends the protection. Ward: a brief shell.

local function needle_token(u, st, ms)
    local entry = C.E.critter or C.E.wisp
    if not entry then
        return
    end
    local a = math.random() * 2 * math.pi
    local d = 6 + math.random() * 4
    local c = F.spawn(u, entry, u:GetX() + math.cos(a) * d, u:GetY() + math.sin(a) * d, u:GetZ(),
        math.min(ms, C.LIFE), { ally = false, kind = "needle", st = st, maxhealth = 40 })
    if c then
        put(c, "u_root", 0, math.min(ms, C.LIFE))
        put(c, "u_pacify", 0, math.min(ms, C.LIFE))
        st.token = c:GetGUID()
        tell(u, "A needle lies hidden near you. Break it and the deathless hour ends.")
    end
end

def("u_koschei_needle", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("needle", u, ms, "u_m_needle")
    st.s = s
    st.shapes = { u_absorb = true }
    put(u, "u_absorb", math.max(1, s * u:GetLevel()), ms)
    local tok = st.token and find(st.token, u)
    if not tok or tok:IsDead() then
        needle_token(u, st, ms)
    end
    every(u, "needle", 1000, function(x, cur)
        local c = cur.token and find(cur.token, x)
        if not c or c:IsDead() then
            tell(x, "The needle is broken. You can die again.")
            return false
        end
    end)
end, function(u, s, amt, d)
    local ms = span(d, 10000)
    begin("needle_ward", u, ms, "u_m_needle")
    put(u, "u_immune_all", 0, ctl(ms))
    put(u, "u_detect", s * 5, ms)
    put(u, "u_absorb", math.max(1, s * u:GetLevel()), ms)
end)

-- 7. Scheherazade's Night ---------------------------------------------------------------------------
-- While the bearer keeps acting (moving, casting, hitting or being hit) each two seconds its killing
-- blows are postponed. Two still seconds pay the book at once. Ward pays it as healing.

local function night_act(x, st)
    st.acted = now()
end

local function night_pay(x, st, gentle)
    local debt = math.floor(st.debt or 0)
    st.debt = 0
    if debt < 1 then
        return
    end
    if gentle then
        F.heal(x, math.min(debt, math.floor(x:GetMaxHealth() * 0.4)))
        tell(x, "The open book closes and the postponed blows become mending.")
        return
    end
    local paid = 0
    local guard = 0
    while paid < debt and guard < 4 and not x:IsDead() do
        guard = guard + 1
        local chunk = math.min(debt - paid, math.floor(x:GetMaxHealth() * 0.4))
        F.hurt(x, chunk)
        paid = paid + chunk
    end
    tell(x, "The tale stops and every postponed blow lands at once.")
end

def("u_scheherazade_night", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("night", u, ms, "u_m_night")
    st.s, st.debt, st.acted, st.gentle = s, 0, now(), false
    st.on_end = function(x, cur, why)
        if why == "end" then
            night_pay(x, cur, false)
        end
    end
    every(u, "night", 500, function(x, cur)
        if (is_player(x) and x:IsMoving()) or x:IsCasting() then
            night_act(x, cur)
        end
        if age(cur.acted) >= 2000 then
            night_pay(x, cur, false)
            return false
        end
    end)
end, function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("night_ward", u, ms, "u_m_night")
    st.s, st.debt, st.acted, st.gentle = s, 0, now(), true
    put(u, "u_absorb", math.max(1, s * u:GetLevel()), ms)
    st.on_end = function(x, cur, why)
        if why == "end" then
            night_pay(x, cur, true)
        end
    end
    every(u, "night_ward", 500, function(x, cur)
        if (is_player(x) and x:IsMoving()) or x:IsCasting() then
            night_act(x, cur)
        end
        if age(cur.acted) >= 2000 then
            night_pay(x, cur, true)
            return false
        end
    end)
end)

-- 8. Unavoidable Follower ---------------------------------------------------------------------------
-- A walker crosses walls toward the bearer. Ward: a shepherd that takes one heavy blow.

local function follower(u, st, ms)
    local entry = C.E.wisp
    if not entry then
        return
    end
    local a = math.random() * 2 * math.pi
    local d = 20 + math.random() * 6
    local c = F.spawn(u, entry, u:GetX() + math.cos(a) * d, u:GetY() + math.sin(a) * d, u:GetZ(),
        math.min(ms, C.LIFE), { ally = false, kind = "follower", st = st, target = u })
    if c then
        put(c, "u_invis", 0, math.min(ms, C.LIFE))
        st.walker = c:GetGUID()
    end
end

def("u_unavoidable_follower", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("follower", u, ms, "u_m_follower")
    st.s, st.amt, st.cd = s, amt, 0
    local oldw = st.walker and find(st.walker, u)
    if not oldw or oldw:IsDead() then
        follower(u, st, ms)
    end
    local lx, ly = u:GetX(), u:GetY()
    every(u, "follower", 1000, function(x, cur)
        local w = cur.walker and find(cur.walker, x)
        if not w or w:IsDead() then
            cur.walker = nil
            follower(x, cur, math.max(3000, left(cur)))
            return
        end
        if flat(x:GetX(), x:GetY(), lx, ly) > 12 then
            F.dismiss(F.sums[key(w)])
            cur.walker = nil
            follower(x, cur, math.max(3000, left(cur)))
            return
        end
        lx, ly = x:GetX(), x:GetY()
        pcall(function() w:MoveTo(1, x:GetX(), x:GetY(), x:GetZ(), false) end)
        if w:GetDistance(x) <= 3 and now() >= cur.cd then
            cur.cd = now() + 2000
            F.hurt(x, math.max(1, math.floor(cur.amt * 0.5)))
            tell(x, "The unseen walker drains you.")
        end
    end)
end, function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("follower_ward", u, ms, "u_m_follower")
    st.s, st.amt = s, amt
    put(u, "u_absorb", math.max(1, amt), ms)
    if C.E.wisp then
        local c = F.spawn(u, C.E.wisp, u:GetX() + 2, u:GetY(), u:GetZ(), ms,
            { ally = true, follow = u, st = st, kind = "shepherd" })
        if c then
            st.shepherd = c:GetGUID()
        end
    end
end)

-- 9. Two-Coloured Hat -------------------------------------------------------------------------------
-- Split nearby foes into two colours by which side of the bearer they stand on, give one colour the
-- bearer's faction and the other the monster faction, and let them fight. Only foes of the bearer are
-- touched; the factions are restored on end and on reload.

def("u_two_coloured_hat", function(u, s, amt, d)
    local ms = span(d, 30000)
    local st = begin("hat", u, ms, "u_m_hat")
    st.tag = "hat:" .. tostring(st.gen)
    st.s = s
    st.touched = st.touched or {}
    local touched = st.touched
    every(u, "hat", 1000, function(x, cur)
        local facing = x:GetO()
        local fx, fy = math.cos(facing), math.sin(facing)
        for _, v in ipairs(x:GetUnfriendlyUnitsInRange(14) or {}) do
            if not v:IsDead() and not boss(v) and is_creature(v) and v:GetOwner() == nil and not v:IsTrigger() then
                local dx, dy = v:GetX() - x:GetX(), v:GetY() - x:GetY()
                local side = fx * dy - fy * dx
                local o = F.hold_faction(v)
                o.tag = cur.tag
                local value = side >= 0 and x:GetFaction() or C.MONSTER
                if v:GetFaction() ~= value then
                    F.set_faction(v, o, value)
                end
                touched[key(v)] = v:GetGUID()
            end
        end
        local list = x:GetUnfriendlyUnitsInRange(14) or {}
        for _, v in ipairs(list) do
            local o = F.orig[key(v)]
            if o and o.tag == cur.tag and not v:IsDead() then
                for _, w in ipairs(list) do
                    local wo = F.orig[key(w)]
                    if wo and wo.tag == cur.tag and w ~= v and not w:IsDead()
                        and is_creature(v) and is_creature(w) and v:GetFaction() ~= w:GetFaction() then
                        pcall(function() v:AttackStart(w) end)
                    end
                end
            end
        end
    end)
    st.on_end = function(x, cur)
        for _, guid in pairs(touched) do
            local v = find(guid, x)
            if v then
                F.let_go(v, cur.tag)
            end
        end
    end
end, function(u, s, amt, d)
    local ms = span(d, 30000)
    begin("hat_ward", u, ms, "u_m_hat")
    put(u, "u_dmg_done", pct(s, 3, 30), ms)
    for _, v in ipairs(u:GetUnfriendlyUnitsInRange(10) or {}) do
        if not v:IsDead() and not boss(v) then
            put(v, "u_confuse", 0, 1500)
        end
    end
end)

-- 10. Compound Interest -----------------------------------------------------------------------------
-- Damage to the bearer is booked, grows every 10 s, and is paid in one lump at the end or when it
-- passes the bearer's health. The ward books nothing and pays slowly.

local function interest(u, s, amt, d, gentle)
    local ms = span(d, C.LIFE_CAP)
    local eff = gentle and "interest_ward" or "interest"
    local st = begin(eff, u, ms, "u_m_interest")
    st.s, st.debt, st.gentle, st.grow = s, st.debt or 0, gentle, now()
    st.on_end = function(x, cur)
        if (cur.debt or 0) >= 1 then
            if cur.gentle then
                F.hurt(x, math.min(cur.debt / 2, x:GetMaxHealth() * 0.3))
            else
                F.hurt(x, math.min(cur.debt, x:GetMaxHealth() * 0.6))
            end
            tell(x, "The debt comes due.")
        end
    end
    every(u, eff, 1000, function(x, cur)
        if not cur.gentle and age(cur.grow) >= 10000 then
            cur.grow = now()
            cur.debt = math.min((cur.debt or 0) * 1.05, x:GetMaxHealth() * 4)
        end
        if not cur.gentle and (cur.debt or 0) >= x:GetHealth() then
            F.hurt(x, math.min(cur.debt, x:GetMaxHealth() * 0.6))
            cur.debt = 0
            tell(x, "The debt passes your health and is paid at once.")
            return false
        end
    end)
end

def("u_compound_interest", function(u, s, amt, d)
    interest(u, s, amt, d, false)
end, function(u, s, amt, d)
    interest(u, s, amt, d, true)
end)

-- 11. Wraparound Border -----------------------------------------------------------------------------
-- Foes that step past the border are folded back: creatures by NearTeleport, players by the stock
-- knockback shape plus a brief root. Ward leaves the bearer's side free (they are never foes).

def("u_wraparound_border", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("border", u, ms, "u_m_border")
    st.r, st.s = 12, s
    st.x, st.y, st.z, st.map = u:GetX(), u:GetY(), u:GetZ(), u:GetMapId()
    every(u, "border", 500, function(x, cur)
        for _, v in ipairs(x:GetUnfriendlyUnitsInRange(30) or {}) do
            if not v:IsDead() and not boss(v) then
                local dx, dy = v:GetX() - cur.x, v:GetY() - cur.y
                local dist = math.sqrt(dx * dx + dy * dy)
                if dist > cur.r then
                    if is_creature(v) then
                        local mx, my = cur.x - dx / dist * cur.r, cur.y - dy / dist * cur.r
                        pcall(function() v:NearTeleport(mx, my, F.ground(v, mx, my, cur.z), v:GetO()) end)
                    else
                        E.knock(v, cur.s, { source = { x = v:GetX() + dx, y = v:GetY() + dy, z = v:GetZ() } })
                        put(v, "u_slow", -pct(cur.s, 4, 40), 1000)
                    end
                end
            end
        end
    end)
end, function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("border_ward", u, ms, "u_m_border")
    st.x, st.y, st.z, st.map, st.r, st.s = u:GetX(), u:GetY(), u:GetZ(), u:GetMapId(), 12, s
    put(u, "u_speed", pct(s, 3, 30), ms)
    every(u, "border_ward", 500, function(x, cur)
        for _, v in ipairs(x:GetUnfriendlyUnitsInRange(30) or {}) do
            if not v:IsDead() and not boss(v) and is_creature(v) then
                local dx, dy = v:GetX() - cur.x, v:GetY() - cur.y
                local d2 = dx * dx + dy * dy
                if d2 > cur.r * cur.r then
                    local dist = math.sqrt(d2)
                    local mx, my = cur.x - dx / dist * cur.r, cur.y - dy / dist * cur.r
                    pcall(function()
                        v:NearTeleport(mx, my, F.ground(v, mx, my, cur.z), v:GetO())
                    end)
                end
            end
        end
    end)
end)

-- 12. Clap Swap -------------------------------------------------------------------------------------
-- A clap swaps the two nearest creatures the bearer can see; players are only staggered. Ward pulls
-- an ally out with a shield. The handler is registered once below (text emote 24).

local function clap_swap(p)
    local st = active("clap", key(p))
    if not st or p:IsDead() then
        return
    end
    if F.cooling(p, "clap", 2000) then
        return
    end
    if st.ward then
        for _, v in ipairs(p:GetFriendlyUnitsInRange(18) or {}) do
            if not v:IsDead() then
                put(v, "u_absorb", math.max(1, st.s * p:GetLevel()), 8000)
                break
            end
        end
        tell(p, "You clap and an ally is shielded.")
        return
    end
    local creatures = {}
    for _, v in ipairs(p:GetUnfriendlyUnitsInRange(18) or {}) do
        if is_creature(v) and not v:IsDead() and not boss(v) then
            table.insert(creatures, v)
            if #creatures >= 2 then
                break
            end
        end
    end
    if #creatures == 2 then
        local a, b = creatures[1], creatures[2]
        local ax, ay, az, ao = a:GetX(), a:GetY(), a:GetZ(), a:GetO()
        local bx, by, bz, bo = b:GetX(), b:GetY(), b:GetZ(), b:GetO()
        pcall(function()
            a:NearTeleport(bx, by, bz, bo)
            b:NearTeleport(ax, ay, az, ao)
        end)
        tell(p, "You clap and the two creatures trade places.")
    else
        for _, v in ipairs(p:GetUnfriendlyUnitsInRange(18) or {}) do
            if is_player(v) and not v:IsDead() and not F.cooling(v, "clapstun", 3000) then
                put(v, "u_confuse", 0, 1200)
            end
        end
        tell(p, "You clap. The air staggers those nearby.")
    end
end

def("u_clap_swap", function(u, s, amt, d, brew)
    local ms = span(d, 60000)
    local st = begin("clap", u, ms, "u_m_clap")
    st.s, st.by = s, F.by(brew)
    tell(u, "You may clap to swap two creatures.")
end, function(u, s, amt, d, brew)
    local ms = span(d, 60000)
    local st = begin("clap", u, ms, "u_m_clap")
    st.s, st.by, st.ward = s, F.by(brew), true
    tell(u, "You may clap to pull an ally out of trouble.")
end)

-- 13. Fusion ----------------------------------------------------------------------------------------
-- Pair the bearer with the nearest ally; part of every wound on either is paid by the other. Ward
-- keeps the partner safe and only grows both.

local function fusion(u, s, gentle)
    local ms = span(60000)
    local eff = gentle and "fusion_ward" or "fusion"
    local st = begin(eff, u, ms, "u_m_fusion")
    st.s, st.gentle = s, gentle
    st.giver_key, st.giver_guid = key(u), u:GetGUID()
    if not st.partner then
        -- Another player only: a friendly NPC, vendor, guard or pet must never pay a player's wound.
        for _, v in ipairs(u:GetFriendlyUnitsInRange(8) or {}) do
            if is_player(v) and key(v) ~= key(u) and not v:IsDead() then
                st.partner = v:GetGUID()
                st.pk_key = key(v)
                break
            end
        end
    end
    if st.partner then
        st.pk_key = st.pk_key or tostring(st.partner)
        F.fusionof[st.giver_key] = st
        F.fusionof[st.pk_key] = st
        st.on_end = function()
            for fk, fs in pairs(F.fusionof) do
                if fs == st then
                    F.fusionof[fk] = nil
                end
            end
        end
    end
    put(u, "u_max_health", s * u:GetLevel() * 2, ms)
    put(u, "u_scale", pct(s, 3, 25), ms)
    if st.partner then
        local v = find(st.partner, u)
        if v then
            put(v, "u_max_health", s * v:GetLevel() * 2, ms)
            put(v, "u_scale", pct(s, 3, 25), ms)
        end
    end
    every(u, eff, 1000, function(x, cur)
        local v = cur.partner and find(cur.partner, x)
        if not v or v:IsDead() then
            cur.partner = nil
            return false
        end
    end)
end

def("u_fusion", function(u, s, amt, d)
    fusion(u, s, false)
end, function(u, s, amt, d)
    fusion(u, s, true)
end)

-- 14. Eggshell --------------------------------------------------------------------------------------
-- Seal the target: pacified, silenced and held for a bounded few seconds, broken early by three hits.
-- Ward: an ally gets an absorb shell instead.

def("u_eggshell", function(u, s, amt, d)
    local ms = span(d, 20000)
    local st = begin("eggshell", u, ms, "u_m_eggshell")
    st.hits, st.s = 0, s
    local hold = ctl(ms)
    put(u, "u_pacify", 0, hold)
    put(u, "u_silence", 0, hold)
    put(u, "u_root", 0, hold)
    put(u, "u_silence_pacify", 0, hold)
    tell(u, "You are sealed in a shell. Strike it three times to break out.")
end, function(u, s, amt, d)
    local ms = span(d, 20000)
    begin("eggshell_ward", u, ms, "u_m_eggshell")
    put(u, "u_absorb", math.max(1, s * u:GetLevel() * 2), ms)
    put(u, "u_immune_root", 0, ms)
end)

-- 15. Six-Second Snapback ---------------------------------------------------------------------------
-- Keep the bearer's health (and a creature's place) from six seconds ago. A killing blow snaps the
-- bearer back instead. Ward steadies the bearer.

local function snapback(u, s, gentle)
    local ms = span(6000)
    local eff = gentle and "snap_ward" or "snap"
    local st = begin(eff, u, ms, "u_m_snapback")
    st.hp, st.x, st.y, st.z = u:GetHealth(), u:GetX(), u:GetY(), u:GetZ()
    st.gentle = gentle
    local gen = st.gen
    if gentle then
        put(u, "u_absorb", math.max(1, s * u:GetLevel()), ms)
    end
    later(u, ms, function(x)
        local cur = active(eff, key(x))
        if not cur or cur.gen ~= gen then
            return
        end
        if x:GetHealth() < cur.hp then
            x:SetHealth(math.min(x:GetMaxHealth(), cur.hp))
        end
        if is_creature(x) then
            pcall(function() x:NearTeleport(cur.x, cur.y, cur.z, x:GetO()) end)
        end
        tell(x, "Six seconds snap shut behind you.")
    end)
end

def("u_six_second_snapback", function(u, s, amt, d)
    snapback(u, s, false)
end, function(u, s, amt, d)
    snapback(u, s, true)
end)

-- 16. Doomed Double ---------------------------------------------------------------------------------
-- A copy of the bearer takes a quarter of every wound and one killing blow whole. Ward: it fights.

local function doomed(u, s, d, ally)
    local ms = span(d, 10000)
    local eff = ally and "double_ward" or "double"
    local st = begin(eff, u, ms, "u_m_double")
    st.s, st.ally = s, ally
    local entry = C.E.critter or C.E.wisp
    if not entry then
        return
    end
    local c = F.spawn(u, entry, u:GetX() + 1.5, u:GetY(), u:GetZ(), ms,
        { ally = ally, kind = "double", st = st, display = u:GetNativeDisplayId(),
          maxhealth = math.max(20, math.floor(u:GetMaxHealth() * 0.3)) })
    if c then
        st.double = c:GetGUID()
        if not ally then
            put(c, "u_pacify", 0, ms)
            put(c, "u_root", 0, ms)
        end
        if ally then
            local v = u:GetVictim()
            if v and F.hostile_to(u, v) then
                pcall(function() c:AttackStart(v) end)
            end
        end
    end
    every(u, eff, 1000, function(x, cur)
        local c2 = cur.double and find(cur.double, x)
        if not c2 or c2:IsDead() then
            return false
        end
    end)
end

def("u_doomed_double", function(u, s, amt, d)
    doomed(u, s, d, false)
end, function(u, s, amt, d)
    doomed(u, s, d, true)
end)

-- 17. Three Claimants -------------------------------------------------------------------------------
-- The aura ledger counts harmful schools. With three present no blow can kill the bearer. Ward turns
-- each school into an absorb layer.

def("u_three_claimants", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("claimants", u, ms, "u_m_claimants")
    st.s, st.schools = s, {}
    tell(u, "While three different harms claim you, no single blow can kill you.")
end, function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("claimants_ward", u, ms, "u_m_claimants")
    st.s, st.schools = s, {}
    put(u, "u_absorb", math.max(1, s * u:GetLevel()), ms)
end)

-- 18. Arbiter's Law ---------------------------------------------------------------------------------
-- A patch of ground gets one law. Foes in it are judged each second; the ward exempts the bearer's
-- side and armours it.

-- The law asks whether a foe moved this tick; F.moving keeps the check creature-safe.
local LAWS = {
    { key = "still", text = "No Running", breaks = function(moved) return moved end },
    { key = "move", text = "No Standing", breaks = function(moved) return not moved end },
    { key = "heal", text = "No Mending", breaks = function() return true end },
}

def("u_arbiters_law", function(u, s, amt, d, brew)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("arbiter", u, ms, "u_m_arbiter")
    st.x, st.y, st.z, st.map, st.r = u:GetX(), u:GetY(), u:GetZ(), u:GetMapId(), 14
    st.s, st.by, st.law = s, F.by(brew), math.random(1, #LAWS)
    st.gentle = false
    tell(u, string.format("The arbiter lays down the law: %s.", LAWS[st.law].text))
    every(u, "arbiter", 1000, function(x, cur)
        local law = LAWS[cur.law]
        for _, v in ipairs(x:GetUnfriendlyUnitsInRange(cur.r) or {}) do
            if not v:IsDead() and not boss(v) then
                local moved = F.moving(v, cur)
                if law.breaks(moved) then
                    if cur.law == 3 then
                        put(v, "u_heal_taken", -pct(cur.s, 8, 60), 2000)
                    else
                        F.hurt(v, math.max(1, math.floor(v:GetMaxHealth() * 0.015)))
                    end
                end
            end
        end
    end)
end, function(u, s, amt, d, brew)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("arbiter_ward", u, ms, "u_m_arbiter")
    st.x, st.y, st.z, st.map, st.r, st.s = u:GetX(), u:GetY(), u:GetZ(), u:GetMapId(), 14, s
    st.law, st.gentle = math.random(1, #LAWS), true
    local allies = u:GetFriendlyUnitsInRange(14) or {}
    table.insert(allies, u)
    for _, v in ipairs(allies) do
        put(v, "u_armor", s * v:GetLevel() * 4, ms)
    end
    tell(u, string.format("The arbiter's grace: your side is exempt from %s.", LAWS[st.law].text))
    every(u, "arbiter_ward", 1000, function(x, cur)
        local law = LAWS[cur.law]
        for _, v in ipairs(x:GetUnfriendlyUnitsInRange(cur.r) or {}) do
            if not v:IsDead() and not boss(v) then
                local moved = F.moving(v, cur)
                if law.breaks(moved) then
                    if cur.law == 3 then
                        put(v, "u_heal_taken", -pct(cur.s, 8, 60), 2000)
                    else
                        F.hurt(v, math.max(1, math.floor(v:GetMaxHealth() * 0.015)))
                    end
                end
            end
        end
    end)
end)

-- 19. Courtroom -------------------------------------------------------------------------------------
-- Charges from the bearer's kills and loots; three bring a verdict. Ward turns every charge into a
-- shield and never punishes.

local function court_charge(p, what)
    local st = active("court", key(p)) or active("court_ward", key(p))
    if not st then
        return
    end
    st.n = (st.n or 0) + 1
    if st.ward then
        put(p, "u_absorb", math.max(1, st.s * p:GetLevel()), 15000)
        return
    end
    tell(p, string.format("The court records %s %d of 3.", what, st.n))
    if st.n >= 3 then
        st.n = 0
        put(p, "u_silence", 0, ctl(3000))
        F.hurt(p, math.max(1, math.floor(p:GetMaxHealth() * 0.08)))
        for _, v in ipairs(p:GetUnfriendlyUnitsInRange(12) or {}) do
            if not v:IsDead() and not boss(v) then
                put(v, "u_confuse", 0, 1500)
            end
        end
        tell(p, "Verdict: the court finds against you.")
    end
end

def("u_courtroom", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("court", u, ms, "u_m_court")
    st.s, st.n, st.ward = s, 0, false
    tell(u, "The court is watching: three kills or loots bring a verdict.")
end, function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("court_ward", u, ms, "u_m_court")
    st.s, st.n, st.ward = s, 0, true
    put(u, "u_absorb", math.max(1, s * u:GetLevel()), ms)
    tell(u, "The court is watching, but you are a witness, not the accused.")
end)

-- 20. Commandments ----------------------------------------------------------------------------------
-- Foes in the area must kneel (sit or kneel). Those standing are judged and silenced. Ward heals foes
-- that kneel instead.

def("u_commandments", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("command", u, ms, "u_m_command")
    st.s, st.r = s, 16
    tell(u, "A commandment falls: kneel before the statue or be judged.")
    every(u, "command", 1000, function(x, cur)
        for _, v in ipairs(x:GetUnfriendlyUnitsInRange(cur.r) or {}) do
            if not v:IsDead() and not boss(v) then
                local stand = v:GetStandState() or 0
                local knelt = F.kneel[key(v)] and now() < F.kneel[key(v)]
                if stand == 0 and not knelt and not F.cooling(v, "command", 4000) then
                    F.hurt(v, math.max(1, math.floor(v:GetMaxHealth() * 0.02)))
                    put(v, "u_silence", 0, 1500)
                end
            end
        end
    end)
end, function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("command_ward", u, ms, "u_m_command")
    st.s, st.r = s, 16
    every(u, "command_ward", 1000, function(x, cur)
        for _, v in ipairs(x:GetFriendlyUnitsInRange(cur.r) or {}) do
            local knelt = F.kneel[key(v)] and now() < F.kneel[key(v)]
            if not v:IsDead() and not boss(v) and ((v:GetStandState() or 0) > 0 or knelt) then
                F.heal(v, math.max(1, math.floor(v:GetMaxHealth() * 0.02)))
            end
        end
    end)
end)

-- 21. Scenario Clause -------------------------------------------------------------------------------
-- A task and a timer. Standing still or running too long or leaving the mark brings a penalty.
-- Ward judges foes only.

def("u_scenario_clause", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("clause", u, ms, "u_m_clause")
    st.x, st.y = u:GetX(), u:GetY()
    st.s, st.task = s, math.random(1, 3)
    st.still, st.lastx, st.lasty = 0, u:GetX(), u:GetY()
    tell(u, "The clause sets a task: " .. ({ "keep moving", "stand still", "stay near the mark" })[st.task] .. ".")
    every(u, "clause", 1000, function(x, cur)
        local moved = flat(x:GetX(), x:GetY(), cur.lastx, cur.lasty)
        cur.lastx, cur.lasty = x:GetX(), x:GetY()
        local fail = false
        if cur.task == 1 and moved < 0.5 then
            cur.still = cur.still + 1
            fail = cur.still >= 4
        elseif cur.task == 2 and moved >= 1 then
            fail = true
        elseif cur.task == 3 and flat(x:GetX(), x:GetY(), cur.x, cur.y) > 8 then
            fail = true
        end
        if fail then
            cur.still = 0
            F.hurt(x, math.max(1, math.floor(x:GetMaxHealth() * 0.04)))
            for _, v in ipairs(x:GetUnfriendlyUnitsInRange(12) or {}) do
                if not v:IsDead() and not boss(v) then
                    F.strike(v, math.max(1, math.floor(v:GetMaxHealth() * 0.05)), "nuke_holy")
                end
            end
            tell(x, "The clause is broken. The penalty falls.")
        end
    end)
end, function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("clause_ward", u, ms, "u_m_clause")
    st.x, st.y = u:GetX(), u:GetY()
    st.s, st.task = s, math.random(1, 3)
    st.still, st.lastx, st.lasty = 0, u:GetX(), u:GetY()
    tell(u, "The safe clause binds your foes only.")
    every(u, "clause_ward", 1000, function(x, cur)
        local moved = flat(x:GetX(), x:GetY(), cur.lastx, cur.lasty)
        cur.lastx, cur.lasty = x:GetX(), x:GetY()
        local fail = false
        if cur.task == 1 and moved < 0.5 then
            cur.still = cur.still + 1
            fail = cur.still >= 4
        elseif cur.task == 2 and moved >= 1 then
            fail = true
        elseif cur.task == 3 and flat(x:GetX(), x:GetY(), cur.x, cur.y) > 8 then
            fail = true
        end
        if fail then
            cur.still = 0
            for _, v in ipairs(x:GetUnfriendlyUnitsInRange(12) or {}) do
                if not v:IsDead() and not boss(v) then
                    F.strike(v, math.max(1, math.floor(v:GetMaxHealth() * 0.05)), "nuke_holy")
                end
            end
        end
    end)
end)

-- 22. Three-Thought Limit ---------------------------------------------------------------------------
-- The ledger enforces the limit. Ward adds a shield per effect instead of pushing the oldest out.

def("u_three_thought_limit", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("thought", u, ms, "u_m_thought")
    st.s = s
    tell(u, "Only three effects may touch you. A fourth pushes the oldest out.")
end, function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("thought_ward", u, ms, "u_m_thought")
    st.s = s
    put(u, "u_absorb", math.max(1, s * u:GetLevel()), ms)
end)

-- 23. Meat Grinder ----------------------------------------------------------------------------------
-- A grinding spot bites the first foe to step on it, then cools for three seconds. Ward slows foes.

def("u_meat_grinder", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("grinder", u, ms, "u_m_grinder")
    st.x, st.y, st.z, st.map, st.s = u:GetX(), u:GetY(), u:GetZ(), u:GetMapId(), s
    st.cd = 0
    every(u, "grinder", 500, function(x, cur)
        if now() < cur.cd then
            return
        end
        for _, v in ipairs(x:GetUnfriendlyUnitsInRange(5) or {}) do
            if not v:IsDead() and not boss(v)
                and (v:GetX() - cur.x) ^ 2 + (v:GetY() - cur.y) ^ 2 <= 2.25 then
                F.hurt(v, math.max(1, math.floor(v:GetMaxHealth() * 0.2)))
                cur.cd = now() + 3000
                tell(x, "The grinder bites " .. v:GetName() .. ".")
                break
            end
        end
    end)
end, function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("grinder_ward", u, ms, "u_m_grinder")
    st.r, st.s = 5, s
    every(u, "grinder_ward", 500, function(x, cur)
        for _, v in ipairs(x:GetUnfriendlyUnitsInRange(cur.r) or {}) do
            if not v:IsDead() and not boss(v) then
                put(v, "u_slow", -pct(cur.s, 4, 40), 1000)
            end
        end
    end)
end)

-- 24. Emission --------------------------------------------------------------------------------------
-- Warn, then at the end of the countdown every player in range takes a storm burst. Ward heals the
-- bearer's side instead.

def("u_emission", function(u, s, amt, d, brew)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("emission", u, ms, "u_m_emission")
    st.s, st.by = s, F.by(brew)
    st.on_end = function(x, cur, why)
        if why ~= "end" then
            return
        end
        -- Only the brewer's foes: a same-side or neutral player is never caught in the burst.
        for _, v in ipairs(x:GetPlayersInRange(20, 0, 0) or {}) do
            if not v:IsDead() and F.is_foe(cur, v) then
                F.strike(v, math.max(1, math.floor(v:GetMaxHealth() * 0.15 * math.min(3, cur.s / 3))), "nuke_nature")
                tell(v, "The emission breaks over you.")
            end
        end
    end
    local gen = st.gen
    later(u, math.max(1000, ms - 2000), function(x)
        local cur = active("emission", key(x))
        if cur and cur.gen == gen then
            tell(x, "The emission is about to break. Find shelter or clear the area.")
        end
    end)
end, function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("emission_ward", u, ms, "u_m_emission")
    st.s = s
    st.on_end = function(x, cur, why)
        if why ~= "end" then
            return
        end
        for _, v in ipairs(x:GetFriendlyUnitsInRange(20) or {}) do
            if not v:IsDead() then
                F.heal(v, math.max(1, math.floor(v:GetMaxHealth() * 0.1)))
            end
        end
        F.heal(x, math.max(1, math.floor(x:GetMaxHealth() * 0.1)))
    end
end)

-- 25. Ripening -------------------------------------------------------------------------------------
-- Age every aura the ledger recorded on the target. Ward spares harmful effects and mends.

def("u_ripening", function(u, s, amt, d)
    local ms = span(d, 20000)
    begin("ripen", u, ms, "u_m_ripen")
    local n = 0
    for _, id in ipairs(F.ledger_list(u)) do
        local a = u:GetAura(id)
        if a then
            a:SetDuration(1)
            n = n + 1
        end
    end
    tell(u, string.format("Every effect on you ripens at once (%d).", n))
end, function(u, s, amt, d)
    local ms = span(d, 20000)
    begin("ripen_ward", u, ms, "u_m_ripen")
    put(u, "u_absorb", math.max(1, s * u:GetLevel()), ms)
    for _, id in ipairs(F.ledger_list(u)) do
        local info = GetSpellInfo(id)
        if info and not info:IsPositive() then
            local a = u:GetAura(id)
            if a then
                a:SetDuration(1)
            end
        end
    end
end)

-- 26. Living Sound-Word -----------------------------------------------------------------------------
-- A word becomes true: BOIL burns, FREEZE holds, FALL lightens, SHINE reveals, SHRINK shrinks.
-- Ward uses blessings: MEND heals, SWIFT speeds, WARD shields.

local HARMFUL_WORDS = {
    { key = "BOIL", act = function(u, s, amt, ms)
        put(u, "u_dmg_taken_fire", pct(s, 4, 40), ms)
        E.cast(u, "dot_fire", math.max(1, math.floor(amt * 0.5)), math.min(6000, ms))
    end },
    { key = "FREEZE", act = function(u, s, amt, ms)
        put(u, "u_root", 0, ctl(3000))
        put(u, "u_slow", -pct(s, 5, 50), ms)
    end },
    { key = "FALL", act = function(u, s, amt, ms)
        put(u, "u_feather_fall", 0, ms)
        put(u, "u_speed", pct(s, 4, 40), ms)
    end },
    { key = "SHINE", act = function(u, s, amt, ms) put(u, "u_detect", s * 5, ms) end },
    { key = "SHRINK", act = function(u, s, amt, ms)
        put(u, "u_scale", -pct(s, 5, 40), ms)
        put(u, "u_speed", pct(s, 3, 30), ms)
    end },
}
local KIND_WORDS = {
    { key = "MEND", act = function(u, s, amt, ms)
        F.heal(u, math.max(1, amt))
        put(u, "u_absorb", math.max(1, s * u:GetLevel()), ms)
    end },
    { key = "SWIFT", act = function(u, s, amt, ms)
        put(u, "u_speed", pct(s, 5, 50), ms)
        put(u, "u_melee_haste", pct(s, 3, 30), ms)
    end },
    { key = "WARD", act = function(u, s, amt, ms) put(u, "u_absorb", math.max(1, s * u:GetLevel() * 2), ms) end },
}

def("u_living_sound_word", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    begin("word", u, ms, "u_m_word")
    local w = HARMFUL_WORDS[math.random(1, #HARMFUL_WORDS)]
    w.act(u, s, amt, ms)
    tell(u, "The word " .. w.key .. " is stamped on you and comes true.")
end, function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    begin("word_ward", u, ms, "u_m_word")
    local w = KIND_WORDS[math.random(1, #KIND_WORDS)]
    w.act(u, s, amt, ms)
    tell(u, "The kind word " .. w.key .. " settles on you.")
end)

-- 27. Gilded Curse ----------------------------------------------------------------------------------
-- Slow, then root, then still, and a creature that dies gilded pays a tiny capped coin. Ward is armour
-- and a slow.

def("u_gilded_curse", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("gilded", u, ms, "u_m_gilded")
    st.s = s
    every(u, "gilded", 1000, function(x, cur)
        local t = age(cur.t0)
        if t < 4000 then
            put(x, "u_slow", -pct(cur.s, 5, 50), 2000)
        elseif t < 7000 then
            put(x, "u_root", 0, ctl(1500))
        elseif t < 8000 then
            put(x, "u_stun", 0, ctl(1000))
        end
    end)
end, function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    begin("gilded_ward", u, ms, "u_m_gilded")
    put(u, "u_armor", s * u:GetLevel() * 5, ms)
    put(u, "u_slow", -pct(s, 3, 30), ms)
end)

-- 28. Kamaitachi Wind -------------------------------------------------------------------------------
-- Book every wound, then pay it at the end in a few bounded lumps. Ward carries half away as healing.

local function wind(u, s, d, gentle)
    local ms = span(d, C.LIFE_CAP)
    local eff = gentle and "wind_ward" or "wind"
    local st = begin(eff, u, ms, "u_m_wind")
    st.s, st.debt, st.gentle = s, st.debt or 0, gentle
    if gentle then
        put(u, "u_absorb", math.max(1, s * u:GetLevel()), ms)
    end
    st.on_end = function(x, cur, why)
        if (cur.debt or 0) < 1 then
            return
        end
        if cur.gentle then
            F.heal(x, math.min(cur.debt / 2, x:GetMaxHealth() * 0.4))
            return
        end
        local debt, paid = math.floor(cur.debt), 0
        local guard = 0
        while paid < debt and guard < 3 and not x:IsDead() do
            guard = guard + 1
            local chunk = math.min(debt - paid, math.floor(x:GetMaxHealth() * 0.4))
            F.hurt(x, chunk)
            paid = paid + chunk
        end
        tell(x, "The wind stops and every deferred wound lands at once.")
    end
end

def("u_kamaitachi_wind", function(u, s, amt, d)
    wind(u, s, d, false)
end, function(u, s, amt, d)
    wind(u, s, d, true)
end)

-- 29. Word-Spirit -----------------------------------------------------------------------------------
-- The bearer's own chat lines become effects. Ward listens only for kind statements.

local WORD_SPIRIT = {
    { words = { "fine", "okay", "better" }, kind = function(u, s, amt)
        F.heal(u, math.max(1, amt))
        put(u, "u_absorb", math.max(1, s * u:GetLevel()), 8000)
    end },
    { words = { "doomed", "dead", "lost" }, bad = function(u, s, amt)
        F.hurt(u, math.max(1, math.floor(amt * 0.5)))
        put(u, "u_dmg_taken", pct(s, 3, 30), 8000)
    end },
    { words = { "strong", "mighty" }, kind = function(u, s, amt)
        put(u, "u_dmg_done", pct(s, 4, 40), 10000)
    end },
    { words = { "fast", "quick" }, kind = function(u, s, amt)
        put(u, "u_speed", pct(s, 5, 50), 10000)
    end },
    { words = { "weak", "tired" }, bad = function(u, s, amt)
        put(u, "u_dmg_done", -pct(s, 3, 30), 8000)
    end },
}

local function word_spirit(p, msg)
    local st = active("wordspirit", key(p)) or active("wordspirit_ward", key(p))
    if not st or not msg then
        return
    end
    if F.cooling(p, "wordspirit", 2000) then
        return
    end
    local text = msg:lower()
    for _, w in ipairs(WORD_SPIRIT) do
        for _, word in ipairs(w.words) do
            if text:find(word, 1, true) then
                if st.gentle and w.bad then
                    F.heal(p, math.max(1, st.amt))
                elseif w.kind then
                    w.kind(p, st.s, st.amt)
                elseif w.bad then
                    w.bad(p, st.s, st.amt)
                end
                tell(p, "Your word comes true.")
                return
            end
        end
    end
end

def("u_word_spirit", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("wordspirit", u, ms, "u_m_wordspirit")
    st.s, st.amt, st.gentle = s, amt, false
    tell(u, "Your words come true. Say how you are and it will be so.")
end, function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("wordspirit_ward", u, ms, "u_m_wordspirit")
    st.s, st.amt, st.gentle = s, amt, true
    tell(u, "Only your kind words come true.")
end)

-- 30. Okuri-inu -------------------------------------------------------------------------------------
-- A wolf follows and guards; a heavy hit or a fall makes it bold. Ward keeps it loyal and it grows.

local function okuri(u, s, d, loyal)
    local ms = span(d, C.LIFE_CAP)
    local eff = loyal and "okuri_ward" or "okuri"
    local st = begin(eff, u, ms, "u_m_okuri")
    st.s, st.loyal, st.bold = s, loyal, 0
    local entry = C.E.wolf or C.E.wisp
    if not entry then
        return
    end
    local c = F.spawn(u, entry, u:GetX() + 1.5, u:GetY(), u:GetZ(), ms,
        { ally = true, follow = u, st = st, kind = "okuri" })
    if c then
        st.dog = c:GetGUID()
        put(c, "u_dmg_done", pct(s, 2, 20), ms)
    end
    every(u, eff, 1000, function(x, cur)
        local dog = cur.dog and find(cur.dog, x)
        if not dog or dog:IsDead() then
            return false
        end
        if cur.turn_at then
            if now() >= cur.turn_at then
                cur.turn_at = nil
                if not cur.loyal then
                    pcall(function()
                        dog:SetFaction(x:GetFaction())
                        dog:AttackStop()
                        dog:MoveFollow(x, 2, 0)
                    end)
                end
            end
            return
        end
        local fall = is_player(x) and x:IsFalling()
        if fall or cur.hit then
            cur.hit = nil
            cur.bold = cur.bold + 1
            put(dog, "u_dmg_done", pct(cur.s, 2, 20) + cur.bold * 5, 5000)
            if not cur.loyal and cur.bold >= 2 and not F.cooling(x, "okuri", 20000) then
                cur.turn_at = now() + 6000
                pcall(function()
                    dog:SetFaction(C.MONSTER)
                    dog:AttackStart(x)
                end)
                tell(x, "The Okuri-inu turns on you.")
            end
        end
    end)
end

def("u_okuri_inu", function(u, s, amt, d)
    okuri(u, s, d, false)
end, function(u, s, amt, d)
    okuri(u, s, d, true)
end)

-- 31. Gebbeth Shadow --------------------------------------------------------------------------------
-- A shadow hunts the bearer; fleeing feeds it. Killing it grants a boon. Ward sends it at foes.

local function gebbeth(u, s, d, ally)
    local ms = span(d, C.LIFE_CAP)
    local eff = ally and "gebbeth_ward" or "gebbeth"
    local st = begin(eff, u, ms, "u_m_gebbeth")
    st.s, st.ally, st.grow = s, ally, 0
    local entry = C.E.wisp or C.E.ghost
    if not entry then
        return
    end
    local target = u
    if ally then
        target = nil
        for _, v in ipairs(u:GetUnfriendlyUnitsInRange(20) or {}) do
            if not v:IsDead() then
                target = v
                break
            end
        end
    end
    local c = F.spawn(u, entry, u:GetX() + 8, u:GetY(), u:GetZ(), ms,
        { ally = ally, kind = "gebbeth", st = st, target = target, scale = 0.7 })
    if c then
        st.shadow = c:GetGUID()
        put(c, "u_invis", 0, ms)
    end
    local last = 0
    every(u, eff, 1000, function(x, cur)
        local sh = cur.shadow and find(cur.shadow, x)
        if not sh or sh:IsDead() then
            if sh and sh:IsDead() and not cur.ally then
                put(x, "u_dmg_done", pct(cur.s, 5, 50), 15000)
                put(x, "u_speed", pct(cur.s, 4, 40), 15000)
                tell(x, "The shadow is slain and its strength passes to you.")
            end
            return false
        end
        local victim = cur.ally and x:GetVictim() or x
        if cur.ally and (not victim or victim:IsDead()) then
            for _, v in ipairs(x:GetUnfriendlyUnitsInRange(20) or {}) do
                if not v:IsDead() then
                    victim = v
                    break
                end
            end
        end
        if victim and not victim:IsDead() then
            pcall(function() sh:AttackStart(victim) end)
        end
        if not cur.ally then
            local dist = x:GetDistance(sh)
            if dist > last then
                cur.grow = math.min(10, cur.grow + 1)
                put(sh, "u_scale", pct(cur.s, 3, 30) + cur.grow * 3, 5000)
            end
            last = dist
        end
    end)
end

def("u_gebbeth_shadow", function(u, s, amt, d)
    gebbeth(u, s, d, false)
end, function(u, s, amt, d)
    gebbeth(u, s, d, true)
end)

-- 32. Lethal Dose -----------------------------------------------------------------------------------
-- A large heal turns into poison. Ward halves the largest heal each few seconds into a heal-over-time.

def("u_lethal_dose", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("dose", u, ms, "u_m_dose")
    st.s, st.amt, st.gentle = s, amt, false
    tell(u, "Large mending is poison to you.")
end, function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("dose_ward", u, ms, "u_m_dose")
    st.s, st.amt, st.gentle = s, amt, true
    tell(u, "The strongest mending is softened and given back slowly.")
end)

-- 33. Plague Carrier --------------------------------------------------------------------------------
-- Foes in the area sicken until a hidden carrier among them falls. Ward reveals the carrier and spares
-- allies.

local function plague(u, s, d, brew, gentle)
    local ms = span(d, C.LIFE_CAP)
    local eff = gentle and "plague_ward" or "plague"
    local st = begin(eff, u, ms, "u_m_plague")
    st.s, st.by, st.gentle = s, F.by(brew), gentle
    st.x, st.y, st.z, st.map = u:GetX(), u:GetY(), u:GetZ(), u:GetMapId()
    st.r = 18
    st.carrier = u:GetGUID()
    for _, v in ipairs(u:GetUnfriendlyUnitsInRange(st.r) or {}) do
        if not v:IsDead() and not boss(v) and math.random() < 0.35 then
            st.carrier = v:GetGUID()
            break
        end
    end
    if gentle then
        local c = find(st.carrier, u)
        if c then
            put(c, "u_detect", s * 5, ms)
        end
        tell(u, "The plague spares your side. The carrier is marked for you.")
    end
    every(u, eff, 3000, function(x, cur)
        local carrier = find(cur.carrier, x)
        if not carrier or carrier:IsDead() then
            for _, v in ipairs(x:GetUnfriendlyUnitsInRange(cur.r) or {}) do
                if not v:IsDead() then
                    F.heal(v, math.max(1, math.floor(v:GetMaxHealth() * 0.05)))
                end
            end
            tell(x, "The carrier falls and the plague lifts.")
            return false
        end
        for _, v in ipairs(x:GetUnfriendlyUnitsInRange(cur.r) or {}) do
            if not v:IsDead() and key(v) ~= key(carrier) then
                E.cast(v, "dot_nature", math.max(1, math.floor(cur.s * E.unit_amount(v:GetLevel()) * 0.15)), 4000)
            end
        end
    end)
end

def("u_plague_carrier", function(u, s, amt, d, brew)
    plague(u, s, d, brew, false)
end, function(u, s, amt, d, brew)
    plague(u, s, d, brew, true)
end)

-- 34. Dollhouse -------------------------------------------------------------------------------------
-- A tiny doll of a foe takes the blows; damage on the doll strikes the real body with a magic school.
-- Ward absorbs the blows into healing.

local function dollhouse(u, s, d, ward)
    local ms = span(d, 15000)
    local eff = ward and "doll_ward" or "doll"
    local st = begin(eff, u, ms, "u_m_doll")
    st.s, st.ward = s, ward
    local entry = C.E.critter or C.E.wisp
    if not entry then
        return
    end
    local target = u
    for _, v in ipairs(u:GetUnfriendlyUnitsInRange(15) or {}) do
        if not v:IsDead() and not boss(v) then
            target = v
            break
        end
    end
    st.real = target:GetGUID()
    local live = st.doll and find(st.doll, u)
    local c = live
    if not live or live:IsDead() then
        c = F.spawn(u, entry, u:GetX() + 1, u:GetY(), u:GetZ(), ms,
            { ally = true, kind = "doll", st = st, display = target:GetNativeDisplayId(), scale = 0.4 })
    end
    if c and not live then
        st.doll = c:GetGUID()
        F.dollof[key(c)] = st
        put(c, "u_immune_all", 0, ms)
        st.on_end = function(_, cur)
            for dk, ds in pairs(F.dollof) do
                if ds == cur then
                    F.dollof[dk] = nil
                end
            end
        end
    end
    every(u, eff, 1000, function(x, cur)
        local c2 = cur.doll and find(cur.doll, x)
        if not c2 or c2:IsDead() then
            return false
        end
    end)
end

def("u_dollhouse", function(u, s, amt, d)
    dollhouse(u, s, d, false)
end, function(u, s, amt, d)
    dollhouse(u, s, d, true)
end)

-- 35. Mind Wipe -------------------------------------------------------------------------------------
-- A creature forgets the fight and walks home; its health is put back when it arrives. Players reel.
-- Ward is a mercy: threat cleared and mended.

def("u_mind_wipe", function(u, s, amt, d)
    local ms = span(d, 30000)
    local st = begin("wipe", u, ms, "u_m_wipe")
    st.tag = "wipe:" .. tostring(st.gen)
    -- A boss is never sent home: walking an encounter off resets it. It reels like a player instead.
    if is_creature(u) and not boss(u) then
        local o = F.hold_faction(u)
        o.regen = u:IsRegeneratingHealth()
        st.hp = u:GetHealth()
        pcall(function()
            u:ClearThreatList()
            u:AttackStop()
            u:MoveHome()
            u:SetRegeneratingHealth(false)
        end)
        every(u, "wipe", 1000, function(x, cur)
            local hx, hy = x:GetHomePosition()
            if flat(x:GetX(), x:GetY(), hx, hy) <= 5 then
                if cur.hp then
                    x:SetHealth(clamp(cur.hp, 1, x:GetMaxHealth()))
                end
                tell(x, "The creature's mind comes back to it.")
                finish("wipe", key(x), x, "end")
                return false
            end
        end)
    else
        put(u, "u_confuse", 0, ctl(2000))
        put(u, "u_silence", 0, ctl(2000))
        tell(u, "Your thoughts scatter for a moment.")
    end
end, function(u, s, amt, d)
    local ms = span(d, 10000)
    begin("wipe_ward", u, ms, "u_m_wipe")
    if is_creature(u) then
        pcall(function()
            u:ClearThreatList()
            u:AttackStop()
        end)
    end
    F.heal(u, math.max(1, math.floor(u:GetMaxHealth() * 0.1)))
    put(u, "u_armor", s * u:GetLevel() * 3, ms)
end)

-- 36. Downhill Rot ----------------------------------------------------------------------------------
-- Moving downhill breeds rot scaled by the height lost. Ward heals on descent.

local function rot(u, s, d, gentle)
    local ms = span(d, C.LIFE_CAP)
    local eff = gentle and "rot_ward" or "rot"
    local st = begin(eff, u, ms, "u_m_rot")
    st.s, st.z, st.gentle = s, u:GetZ(), gentle
    every(u, eff, 500, function(x, cur)
        local z = x:GetZ()
        local drop = cur.z - z
        cur.z = z
        -- A player must be moving; a creature has no IsMoving, and losing ground height is itself
        -- movement, so a descent counts for it.
        local moved = not is_player(x) or x:IsMoving()
        if moved and drop > 1 then
            local amount = math.max(1, math.floor(E.unit_amount(x:GetLevel()) * cur.s * math.min(1, drop / 5) * 0.25))
            if cur.gentle then
                F.heal(x, amount)
            else
                F.strike(x, amount, "nuke_nature")
            end
        end
    end)
end

def("u_downhill_rot", function(u, s, amt, d)
    rot(u, s, d, false)
end, function(u, s, amt, d)
    rot(u, s, d, true)
end)

-- 37. Death's Door ----------------------------------------------------------------------------------
-- The first killing blow leaves the bearer at 1; healing 30 percent of its health brings it back.

local function door(u, s, d, gentle)
    local ms = span(d, C.LIFE_CAP)
    local eff = gentle and "door_ward" or "door"
    local st = begin(eff, u, ms, "u_m_door")
    st.s, st.healed, st.saved, st.gentle = s, 0, false, gentle
    if gentle then
        put(u, "u_absorb", math.max(1, s * u:GetLevel()), ms)
        put(u, "u_immune_snare", 0, ms)
    end
    tell(u, "Death's door stands open. The first killing blow will not take you.")
end

def("u_deaths_door", function(u, s, amt, d)
    door(u, s, amt, d, false)
end, function(u, s, amt, d)
    door(u, s, amt, d, true)
end)

-- 38. Fastest Thing Dies ----------------------------------------------------------------------------
-- A spectral hunter chases whoever moves fastest in the area and strikes on contact. Ward: foes only.

local function fastest(u, s, d, gentle)
    local ms = span(d, C.LIFE_CAP)
    local eff = gentle and "fastest_ward" or "fastest"
    local st = begin(eff, u, ms, "u_m_fastest")
    st.s, st.gentle = s, gentle
    if gentle then
        put(u, "u_speed", pct(s, 3, 30), ms)
    end
    local entry = C.E.wisp or C.E.ghost
    if not entry then
        return
    end
    local c = F.spawn(u, entry, u:GetX() + 10, u:GetY(), u:GetZ(), ms,
        { ally = false, kind = "fastest", st = st })
    if c then
        st.hunter = c:GetGUID()
        put(c, "u_immune_all", 0, ms)
    end
    local last = {}
    st.cd = 0
    every(u, eff, 1000, function(x, cur)
        local h = cur.hunter and find(cur.hunter, x)
        if not h or h:IsDead() then
            return false
        end
        local best, best_d
        for _, v in ipairs(x:GetUnfriendlyUnitsInRange(24) or {}) do
            -- The hunter itself is a hostile creature too; it never chases or strikes itself.
            if v ~= h and not v:IsDead() and not boss(v) then
                local k = key(v)
                local prev = last[k] or { x = v:GetX(), y = v:GetY() }
                local moved = flat(v:GetX(), v:GetY(), prev.x, prev.y)
                last[k] = { x = v:GetX(), y = v:GetY() }
                if not best or moved > best_d then
                    best, best_d = v, moved
                end
            end
        end
        if best then
            pcall(function() h:MoveChase(best, 0, 0) end)
            if h:GetDistance(best) <= 3 and now() >= cur.cd then
                cur.cd = now() + 1500
                F.strike(best, math.max(1, math.floor(best:GetMaxHealth() * 0.08 * math.min(3, cur.s / 3))), "nuke_shadow")
                tell(best, "The fastest thing in the room is caught.")
            end
        end
    end)
end

def("u_fastest_thing", function(u, s, amt, d)
    fastest(u, s, d, false)
end, function(u, s, amt, d)
    fastest(u, s, d, true)
end)

-- 39. Nigredo ---------------------------------------------------------------------------------------
-- Strip the tracked helpful effects, weaken for ten seconds, then rise stronger for each lost. Ward
-- keeps its effects and rises anyway.

def("u_nigredo", function(u, s, amt, d)
    local ms = span(d, 40000, C.LIFE_CAP)
    local st = begin("nigredo", u, ms, "u_m_nigredo")
    st.s, st.lost = s, 0
    local removed = {}
    for _, id in ipairs(F.ledger_list(u)) do
        local info = GetSpellInfo(id)
        if info and info:IsPositive() then
            removed[#removed + 1] = id
        end
    end
    st.lost = #removed
    for _, id in ipairs(removed) do
        u:RemoveAura(id)
    end
    put(u, "u_dmg_done", -pct(s, 5, 50), 10000)
    put(u, "u_heal_taken", -pct(s, 5, 50), 10000)
    tell(u, string.format("Nigredo: %d effects are stripped and you are weak.", st.lost))
    local gen = st.gen
    later(u, 10000, function(x)
        local cur = active("nigredo", key(x))
        if not cur or cur.gen ~= gen then
            return
        end
        local bonus = math.min(50, 5 + cur.lost * 5)
        put(x, "u_dmg_done", bonus, math.max(3000, left(cur)))
        put(x, "u_heal_done", bonus, math.max(3000, left(cur)))
        tell(x, "You rise from the black: your lost effects return doubled.")
    end)
end, function(u, s, amt, d)
    local ms = span(d, 40000)
    local st = begin("nigredo_ward", u, ms, "u_m_nigredo")
    st.s, st.lost = s, 0
    local bonus = math.min(30, 5 + s)
    put(u, "u_dmg_done", bonus, ms)
    put(u, "u_heal_done", bonus, ms)
    tell(u, "Albedo: your effects are kept and you rise whiter.")
end)

-- Damage and heal rewrites ---------------------------------------------------------------------------

-- The heal rewrite: Time Fault, Lethal Dose and Death's Door.
function F.on_heal(h, r, gain)
    if F.emit > 0 or not r or not gain or gain <= 0 then
        return
    end
    local fz = fault_zone(r)
    if fz then
        F.hurt(r, math.min(gain, math.floor(r:GetMaxHealth() * 0.25)))
        return 0
    end
    local dose = active("dose", key(r)) or active("dose_ward", key(r))
    if dose and gain >= r:GetMaxHealth() * 0.12 then
        if dose.gentle then
            if not F.cooling(r, "dose_ward", 10000) then
                E.cast(r, "hot", math.max(1, math.floor(gain * 0.5)), math.max(1000, math.min(8000, left(dose))))
                return 0
            end
        else
            E.cast(r, "dot_nature", math.max(1, math.floor(gain * 0.5)), math.max(1000, math.min(6000, left(dose))))
            tell(r, "The large mend turns to poison in your blood.")
            return 0
        end
    end
    local door = active("door", key(r)) or active("door_ward", key(r))
    if door then
        if door.healed + gain >= r:GetMaxHealth() * 0.3 then
            door.healed = r:GetMaxHealth()
            F.heal(r, math.max(0, math.floor(r:GetMaxHealth() * 0.1)))
            tell(r, "The door closes. You are back among the living.")
            return gain
        end
        door.healed = door.healed + gain
    end
end

-- The damage rewrite: the booked damage uniques, the death guards, the doubles and Dollhouse.
function F.on_damage(a, v, amount)
    if F.emit > 0 or not v or not amount or amount <= 0 then
        return
    end
    local vk = key(v)
    local night = active("night", vk) or active("night_ward", vk)
    if night then
        night_act(v, night)
    elseif a then
        local na = active("night", key(a))
        if na then
            night_act(a, na)
        end
    end
    local okuri_st = active("okuri", vk) or active("okuri_ward", vk)
    if okuri_st and amount >= v:GetMaxHealth() * 0.15 then
        okuri_st.hit = true
    end
    local egg = active("eggshell", vk)
    if egg then
        egg.hits = (egg.hits or 0) + 1
        if egg.hits >= 3 then
            unput(v, "u_pacify")
            unput(v, "u_silence")
            unput(v, "u_root")
            unput(v, "u_silence_pacify")
            finish("eggshell", vk, v, "broken")
            tell(v, "The shell cracks open.")
        end
    end
    local doll = F.dollof[vk]
    if doll then
        local real = find(doll.real, v)
        if real and not real:IsDead() then
            if doll.ward then
                F.heal(real, math.floor(amount * 0.5))
            else
                F.strike(real, amount, "nuke_shadow")
            end
        end
        return 0
    end
    local fus = active("fusion", vk) or active("fusion_ward", vk) or F.fusionof[vk]
    if fus and fus.partner and not fus.gentle then
        local other_guid
        if fus.giver_key and vk == fus.giver_key then
            other_guid = fus.partner
        elseif fus.pk_key and vk == fus.pk_key then
            other_guid = fus.giver_guid
        end
        local partner = other_guid and find(other_guid, v)
        if partner and not partner:IsDead() and key(partner) ~= vk then
            local share = math.floor(amount * 0.4)
            F.hurt(partner, share)
            return amount - share
        end
    end
    local ci = active("interest", vk) or active("interest_ward", vk)
    if ci then
        ci.debt = math.min((ci.debt or 0) + amount, v:GetMaxHealth() * 4)
        return 0
    end
    local wind = active("wind", vk) or active("wind_ward", vk)
    if wind then
        wind.debt = math.min((wind.debt or 0) + amount, v:GetMaxHealth() * 4)
        return 0
    end
    local dd = active("double", vk) or active("double_ward", vk)
    if dd then
        local dbl = dd.double and find(dd.double, v)
        if dbl and not dbl:IsDead() then
            if amount >= v:GetHealth() and not dd.saved then
                dd.saved = true
                F.hurt(dbl, dbl:GetHealth())
                tell(v, "Your double takes the blow.")
                return 0
            end
            local share = math.floor(amount * 0.25)
            F.hurt(dbl, share)
            return amount - share
        end
    end
    local sh = active("follower_ward", vk)
    if sh and sh.shepherd and not sh.saved and amount >= v:GetHealth() then
        local s = find(sh.shepherd, v)
        if s and not s:IsDead() then
            sh.saved = true
            F.hurt(s, s:GetHealth())
            tell(v, "Your shepherd takes the blow meant for you.")
            return 0
        end
    end
    local cl = active("claimants", vk)
    if cl then
        local n = 0
        for _, c in pairs(cl.schools or {}) do
            if c > 0 then
                n = n + 1
            end
        end
        if n >= 3 and amount >= v:GetHealth() then
            tell(v, "Three claimants refuse your death.")
            return math.max(0, v:GetHealth() - 1)
        end
    end
    local nd = active("needle", vk)
    if nd and amount >= v:GetHealth() then
        local tok = nd.token and find(nd.token, v)
        if tok and not tok:IsDead() then
            tell(v, "The needle holds your death.")
            return math.max(0, v:GetHealth() - 1)
        end
    end
    if night and amount >= v:GetHealth() then
        night.debt = (night.debt or 0) + (amount - v:GetHealth() + 1)
        night.acted = now()
        return 0
    end
    local door = active("door", vk) or active("door_ward", vk)
    if door and not door.saved and amount >= v:GetHealth() then
        door.saved = true
        return math.max(0, v:GetHealth() - 1)
    end
    local sb = active("snap", vk) or active("snap_ward", vk)
    if sb and amount >= v:GetHealth() then
        v:SetHealth(clamp(sb.hp, 1, v:GetMaxHealth()))
        if sb.gentle then
            put(v, "u_absorb", 1, 4000)
        end
        finish("snap", vk, v, "snap")
        finish("snap_ward", vk, v, "snap")
        tell(v, "Six seconds snap shut and the blow is undone.")
        return 0
    end
end

E.on_damage(function(a, v, amount)
    return F.guard("damage rewrite", F.on_damage, a, v, amount)
end)
E.on_heal(function(h, r, gain)
    return F.guard("heal rewrite", F.on_heal, h, r, gain)
end)

-- Hooks ---------------------------------------------------------------------------------------------

-- Periodic damage ticks: Time Fault turns damage ticks into heals.
function F.periodic(caster, target, amount, info)
    if F.emit > 0 or not target or not info or not amount or amount <= 0 then
        return
    end
    if info:HasAura(8) then
        return
    end
    local fz = fault_zone(target)
    if fz then
        F.heal(target, math.min(amount, math.floor(target:GetMaxHealth() * 0.25)))
        return 0
    end
end

local function on_periodic(_, caster, target, amount, info)
    if not (F.S.fault and next(F.S.fault)) then
        return
    end
    return F.guard("periodic hook", F.periodic, caster, target, amount, info)
end
RegisterPlayerEvent(68, on_periodic)      -- PLAYER_EVENT_ON_MODIFY_PERIODIC_DAMAGE_AURAS_TICK
RegisterAllCreatureEvent(9, on_periodic)  -- ALL_CREATURE_EVENT_ON_MODIFY_PERIODIC_DAMAGE_AURAS_TICK

-- Aura apply/remove: the ledger. The ledger watchers are Three Claimants, Three-Thought Limit,
-- Ripening and Nigredo.
local function on_aura_apply(_, unit, aura)
    if not unit or not aura then
        return
    end
    if not F.watch(unit) then
        return
    end
    F.guard("aura apply hook", function()
        local aid = aura:GetAuraId()
        if aid >= C.MINE_LOW and aid <= C.MINE_HIGH then
            return
        end
        F.ledger_add(unit, aura)
        local k = key(unit)
        local cl = active("claimants", k) or active("claimants_ward", k)
        local info = GetSpellInfo(aid)
        if cl and info and not info:IsPositive() then
            local mask = info:GetSchoolMask() or 1
            cl.schools[mask] = (cl.schools[mask] or 0) + 1
            if active("claimants_ward", k) then
                put(unit, "u_absorb", math.max(1, cl.s * unit:GetLevel()), 8000)
            end
        end
        local tw = active("thought_ward", k)
        if tw then
            put(unit, "u_absorb", math.max(1, tw.s * unit:GetLevel()), 8000)
        end
        local th = active("thought", k)
        if th then
            local l = F.led[key(unit)]
            if l and #l.order > 3 then
                local old = l.order[1]
                if old and old ~= aura:GetAuraId() then
                    unit:RemoveAura(old)
                    tell(unit, "A fourth thought pushes the oldest out.")
                end
            end
        end
    end)
end
RegisterPlayerEvent(64, on_aura_apply)      -- PLAYER_EVENT_ON_AURA_APPLY
RegisterAllCreatureEvent(5, on_aura_apply)  -- ALL_CREATURE_EVENT_ON_AURA_APPLY

local function on_aura_remove(_, unit, aura, mode)
    if not unit or not aura then
        return
    end
    if not F.led[key(unit)] then
        return
    end
    F.guard("aura remove hook", function()
        local aid = aura:GetAuraId()
        if aid >= C.MINE_LOW and aid <= C.MINE_HIGH then
            return
        end
        F.ledger_remove(unit, aura)
        local k = key(unit)
        local cl = active("claimants", k) or active("claimants_ward", k)
        local info = GetSpellInfo(aid)
        if cl and info and not info:IsPositive() then
            local mask = info:GetSchoolMask() or 1
            if (cl.schools[mask] or 0) > 0 then
                cl.schools[mask] = cl.schools[mask] - 1
            end
        end
    end)
end
RegisterPlayerEvent(67, on_aura_remove)      -- PLAYER_EVENT_ON_AURA_REMOVE
RegisterAllCreatureEvent(8, on_aura_remove)  -- ALL_CREATURE_EVENT_ON_AURA_REMOVE

-- Spell damage taken: the observer path for Scheherazade's Night. It never changes the amount.
local function on_spell_damage(_, victim, attacker, damage, info)
    if not victim or not info then
        return
    end
    if not (F.S.night and next(F.S.night)) and not (F.S.night_ward and next(F.S.night_ward)) then
        return
    end
    F.guard("spell damage hook", function()
        local night = active("night", key(victim)) or active("night_ward", key(victim))
        if night then
            night_act(victim, night)
        end
    end)
end
RegisterPlayerEvent(70, on_spell_damage)      -- PLAYER_EVENT_ON_MODIFY_SPELL_DAMAGE_TAKEN
RegisterAllCreatureEvent(11, on_spell_damage) -- ALL_CREATURE_EVENT_ON_MODIFY_SPELL_DAMAGE_TAKEN

-- Text emotes: Clap Swap. Only the bearer's own clap matters.
local function on_text_emote(_, player, textEmote, emoteNum, guid)
    if not player then
        return
    end
    if textEmote == 59 or emoteNum == 59 then
        F.kneel[key(player)] = now() + 4000
    end
    if textEmote ~= 24 and emoteNum ~= 4 and emoteNum ~= 21 then
        return
    end
    if not active("clap", key(player)) then
        return
    end
    F.guard("clap hook", function() clap_swap(player) end)
end
RegisterPlayerEvent(24, on_text_emote) -- PLAYER_EVENT_ON_TEXT_EMOTE

-- Chat: Word-Spirit. Only the bearer's own line and only its first matching word.
local function on_chat(_, player, msg, kind, lang)
    if not player or not msg then
        return
    end
    if not (active("wordspirit", key(player)) or active("wordspirit_ward", key(player))) then
        return
    end
    F.guard("chat hook", function() word_spirit(player, msg) end)
    return nil -- allow the message
end
RegisterPlayerEvent(18, on_chat) -- PLAYER_EVENT_ON_CHAT

-- Kills and loot: Courtroom's evidence and Gilded Curse's coin.
local function on_kill(killer, killed)
    if not killer or not killed then
        return
    end
    if is_player(killer) then
        F.guard("kill hook", function()
            if active("court", key(killer)) or active("court_ward", key(killer)) then
                court_charge(killer, "a kill")
            end
        end)
    end
    local g = active("gilded", key(killed))
    if g and is_player(killer) and is_creature(killed) then
        F.guard("gilded coin", function()
            local loot = killed:GetLoot()
            if loot and not F.cooling(killer, "gilded", 30000) then
                local money = loot:GetMoney() or 0
                loot:SetMoney(money + 25)
                tell(killer, "The gilded body sheds a few coins.")
            end
        end)
    end
end
RegisterPlayerEvent(6, function(_, killer, killed) on_kill(killer, killed) end)   -- ON_KILL_PLAYER
RegisterPlayerEvent(7, function(_, killer, killed) on_kill(killer, killed) end)   -- ON_KILL_CREATURE
RegisterPlayerEvent(58, function(_, killer, killed) on_kill(killer, killed) end) -- ON_PET_KILL

local function on_loot(_, player, item, count)
    if not player then
        return
    end
    if active("court", key(player)) or active("court_ward", key(player)) then
        F.guard("loot hook", function() court_charge(player, "a loot") end)
    end
end
RegisterPlayerEvent(32, on_loot) -- PLAYER_EVENT_ON_LOOT_ITEM

-- PLAYER_EVENT_ON_GIVE_XP (12): a summon of this file is never a kill worth experience. The record
-- is dropped by the same sweep that dismisses it; returning nil leaves any other kill unchanged.
RegisterPlayerEvent(12, function(_, _, amount, victim)
    if not victim or next(F.sums) == nil then
        return
    end
    local ok, mine = pcall(function() return F.sums[key(victim)] ~= nil end)
    if ok and mine then
        return 0
    end
end)

-- Death, logout and reload: end every state on that unit and dismiss its summons.
local function clear_unit(u, why)
    local k = key(u)
    local mine = {}
    for eff, t in pairs(F.S) do
        if t[k] then
            mine[#mine + 1] = eff
        end
    end
    for _, eff in ipairs(mine) do
        finish(eff, k, u, why)
    end
    F.dismiss_owner(u)
    F.led[k] = nil
    F.act[k] = nil
    F.kneel[k] = nil
end

RegisterPlayerEvent(4, function(_, player) -- ON_LOGOUT
    if player then
        F.guard("logout", clear_unit, player, "logout")
    end
end)

local function on_death(_, killer, killed)
    if killed then
        F.guard("death", clear_unit, killed, "death")
    end
end
RegisterPlayerEvent(6, on_death) -- ON_KILL_PLAYER
RegisterPlayerEvent(8, on_death) -- ON_KILLED_BY_CREATURE

RegisterAllCreatureEvent(2, function(_, creature) -- ON_REMOVE
    if not creature then
        return
    end
    local k = key(creature)
    for _, t in pairs(F.S) do
        if t[k] then
            F.guard("creature remove", clear_unit, creature, "death")
            return
        end
    end
end)

-- Strip every shape in this block from online players (reload or shutdown), and restore every
-- creature field this file changed.
local STRIP = {}
for _, id in pairs(E.SHAPE_ID) do
    if id >= C.MINE_LOW and id <= C.MINE_HIGH then
        STRIP[#STRIP + 1] = id
    end
end

local function strip_all()
    for _, p in ipairs(GetPlayersInWorld() or {}) do
        if p then
            for _, id in ipairs(STRIP) do
                if p:HasAura(id) then
                    p:RemoveAura(id)
                end
            end
        end
    end
end

RegisterServerEvent(16, function() -- ALE_EVENT_ON_LUA_STATE_CLOSE
    F.guard("state close", function()
        strip_all()
        F.restore_all()
        for _, s in pairs(F.sums) do
            F.dismiss(s)
        end
    end)
end)
F.guard("load sweep", function()
    strip_all()
    F.restore_all()
end)

-- Sweep: drop states whose unit is gone and stale summons. Runs cheaply, and only touches anything
-- when something exists.
local function sweep()
    for eff, tbl in pairs(F.S) do
        local stale = {}
        for k, s in pairs(tbl) do
            if age(s.t0) > s.ms + 60000 then
                stale[#stale + 1] = k
            end
        end
        for _, k in ipairs(stale) do
            local s = tbl[k]
            local p = GetPlayerByGUID(s.guid)
            if p then
                finish(eff, k, p, "end")
            else
                tbl[k] = nil
            end
        end
    end
    local old = {}
    for k, c in pairs(F.cd) do
        if age(c.t) >= c.ms then
            old[#old + 1] = k
        end
    end
    for _, k in ipairs(old) do
        F.cd[k] = nil
    end
    local stale = {}
    for k in pairs(F.led) do
        if not F.watching(k) then
            stale[#stale + 1] = k
        end
    end
    for _, k in ipairs(stale) do
        F.led[k] = nil
    end
    local kneel = {}
    for k, until_ in pairs(F.kneel) do
        if now() >= until_ then
            kneel[#kneel + 1] = k
        end
    end
    for _, k in ipairs(kneel) do
        F.kneel[k] = nil
    end
end

CreateLuaEvent(function()
    if F.S and next(F.S) then
        F.guard("sweep", sweep)
    end
    if F.sums and next(F.sums) then
        F.guard("summon sweep", F.sum_tick)
    end
end, 2000, 0)

local count = 0
for _ in pairs(F.added) do
    count = count + 1
end
log(string.format("wave 10a (hidden uniques): %d effects, shapes 859800-859886", count))
