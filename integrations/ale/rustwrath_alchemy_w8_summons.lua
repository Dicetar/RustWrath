--[[
RustWrath alchemy, wave 8b: catalog section K, "Summons, doubles and companions". ALE (Eluna) Lua
5.2, live: no core rebuild, no restart.

Design: docs/architecture/alchemy-essence-mixing.md. Effect list and verdicts:
.scratch/project-b/research/alchemy-effect-catalog.md and feasibility-F-K.md, section K.
Every GO and SIMPLIFY row is built here except the GO+C rows (K9, K10, K15-K26, K29, K31, K42) and
the NO rows (K40, K41, K43), which need wave 9's client mirror pieces or player control. K44
Parasite Rider is skipped as HARD: it needs a Vehicle.dbc kit and seat flags that cannot be chosen
or verified hotpatch-only, and the brief forbids scripted player movement, which is the fallback.

What this file adds, through the effect engine's extension API (rustwrath_alchemy_effects.lua):
- one data row per effect in RUSTWRATH_ALCHEMY_DATA.effects (ids are stable forever);
- each effect's behaviour (E.define) and its spell shapes (E.shape, fixed ids 859700-859799, this
  file's block: never reuse or renumber one);
- one damage rewrite (E.on_damage) for the effects that redirect or answer a hit;
- its own hooks, registered once at load: give XP (12), kills (7, 58, 6), killed by creature (8),
  chat (18), login/logout (3, 4), player death (6, 8), Lua state close (server 16). Every boolean
  hook returns its default when it has nothing to do (give XP returns the amount; chat returns
  nothing, which allows the line).

Summon rules kept here (task and review bug list):
- Only existing creature_template entries, checked at load: no KillCredit, no quest objective, no
  on-kill reputation, no ScriptName or AIName, no npcflag (so never a quest giver, vendor, trainer,
  innkeeper or flight master) and rank 0 (never an elite, rare or boss). Every summon is a timed
  temporary summon with a bounded life; no summon gives loot, XP or reputation.
- At most 3 summons per owner and 40 server-wide. Effect end, owner death, owner logout, owner map
  change and a Lua reload remove them: each summon carries a private marker aura, so the sweep at
  load can find and despawn leftovers near online players, and its own timed despawn is the
  backstop.
- Allied summons take the owner's faction and follow it; they attack only what the owner fights,
  and never a same-side player, friendly NPC, pet or trigger.
- Hostile summons are never made in a city, an inn, a sanctuary, a dungeon or a raid, never on a
  player below level 10, and never aimed at a same-side player other than the drinker.
- No creature casts a player spell: summons use their own melee AI, and every scripted strike is
  one of the engine's self-cast nuke shapes or direct non-lethal health loss (never through the
  damage hub, so another wave's "takes more damage" cannot make a price lethal).
- Players are never moved, charmed, possessed or given a pet bar. Every aura shape is cast with a
  positive duration. Only summons change faction, display or scale, and they despawn; no real
  creature field is edited (K49's growth is a timed scale aura).

Changed meanings (simplified where the catalog sentence could not be built as written):
- K11 Lake Follower: running water cannot be told from still water, so any water ends it.
- K27 Fusion: creature-only; the merged body grows and pools health, but no world creature is
  despawned (that would outlive the effect); the second body is borrowed health.
- K32 Mimic Shell: the chest is a decoy creature (a chest-named one if the world has one, else a
  critter), not a gameobject; a strike on the decoy is the "attempt to open it".
- K34 Phone Demon: the charm is the bearer's hold; a blow on the bearer transfers the guard.
- K35 Ritual Echo: an echo repeats its last action as an attack aimed at the nearest foe of its
  killer; it never casts the dead creature's spell.
- K38 Laborer's Mask: it opens doors only; chests are left alone so no loot can be lost.
- K45 Brood Host: corpses are not removed, so their loot stays.
- K50 Sealed Flask: the pet or summon is sealed in place (unattackable, pacified, rooted, unseen)
  and a copy fights for the brewer when the seal ends; the pet itself is never destroyed.

Install: copy into the server's lua_scripts with the other alchemy files. It loads after
rustwrath_alchemy_effects.lua and rustwrath_alchemy_data.lua (alphabetical), before the engine's
setup event makes the shapes live.
]]

local E = RUSTWRATH_ALCHEMY_EFFECTS
local DATA = RUSTWRATH_ALCHEMY_DATA

local function log(text)
    PrintInfo("[alchemy w8 summons] " .. tostring(text))
end

if type(E) ~= "table" or type(E.define) ~= "function" or type(E.shape) ~= "function"
    or type(E.on_damage) ~= "function" or type(E.cast) ~= "function" or type(E.pct) ~= "function"
    or type(E.SHAPE_ID) ~= "table" or type(E.CLONE) ~= "table" then
    log("not loaded: the effect engine's extension API (rustwrath_alchemy_effects.lua) is missing")
    return
end
if type(DATA) ~= "table" or type(DATA.effects) ~= "table" then
    log("not loaded: RUSTWRATH_ALCHEMY_DATA.effects (rustwrath_alchemy_data.lua) is missing")
    return
end

-- Constants ---------------------------------------------------------------------------------------

local BT = string.char(96)

local C = {
    BASE = 859700,
    LAST = 859799,
    ALCH_LOW = 858000, ALCH_HIGH = 859999,
    TRIGGER = 12999, -- World Invisible Trigger: never a target
    TIMED = 3, -- TEMPSUMMON_TIMED_DESPAWN
    DEBUFF = "(" .. BT .. "Attributes" .. BT .. " | 67108864 | 2147483648)", -- debuff, no cancel
    NOCANCEL = "(" .. BT .. "Attributes" .. BT .. " | 2147483648)",
    MONSTER = 14, -- hostile to all: a hunter that must be fought
    FRIENDLY = 35,
    PHYSICAL = 1, HOLY = 2, FIRE = 4, NATURE = 8, FROST = 16, SHADOW = 32, ALL = 127,
    BYTES_2 = 122, -- UNIT_FIELD_BYTES_2; byte 1 carries UNIT_BYTE2_FLAG_SANCTUARY (0x08)
    PLAYER_FLAGS = 150, RESTING = 32, -- PLAYER_FLAGS_RESTING: an inn or a city
    CAPITAL = { [1519] = true, [1537] = true, [1657] = true, [3557] = true, [1637] = true, [1638] = true,
        [1497] = true, [3487] = true, [3703] = true, [4395] = true },
    CROUCH = { [1] = true, [2] = true, [3] = true, [4] = true, [5] = true, [6] = true, [8] = true },
    IN_FLIGHT = 256, -- UNIT_STATE_IN_FLIGHT (taxi)
    OWNER_CAP = 3,
    SERVER_CAP = 40,
    LIFE = 60000,
    LIFE_CAP = 120000,
    WHISPERS = {
        "The bones remember a debt you have not paid.",
        "One of the voices calls your name and then denies it.",
        "They say the left path is watched.",
        "A bargain made long ago is coming due.",
        "Do not trust the quiet one.",
        "The old stone under this ground still counts.",
    },
}

-- State and scratch ---------------------------------------------------------------------------------

-- S[effect][guid key] = state. Every state gets a generation from ONE counter (L.gen) that is never
-- reset, so a stale timer can never end a newer state (review bug 8).
local S = setmetatable({}, { __index = function(t, k)
    local v = {}
    rawset(t, k, v)
    return v
end })

local L = {
    gen = 0,
    elig = {}, -- creature entry -> may be copied
    tell = {}, -- guid key -> last tell time
    kills = {}, -- player key -> recent kills { entry, t } for Haunting Guilt
    killer = {}, -- player key -> { entry, display, type, t } for Scream Made Flesh
    action = {}, -- creature key -> time of its last damaging action (Ritual Echo)
    door = {}, -- gameobject entry -> is a door
    castgen = {},
}

local F = { failed = {}, added = {}, orig = {} }

local function now()
    return GetCurrTime()
end

local function key(u)
    return tostring(u:GetGUID())
end

local function is_player(u)
    return u and u:GetTypeId() == 4
end

local function is_creature(u)
    return u and u:GetTypeId() == 3
end

local function is_boss(u)
    return is_creature(u) and (u:IsWorldBoss() or u:IsDungeonBoss())
end

local function is_trigger(u)
    return is_creature(u) and (u:GetEntry() == C.TRIGGER or u:IsTrigger())
end

local function has_bit(mask, b)
    return math.floor((mask or 0) / b) % 2 == 1
end

local function flat(ax, ay, bx, by)
    return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

local function sid(k)
    return E.SHAPE_ID[k] or 0
end

local function span(d, cap)
    return math.max(2000, math.min(math.floor(d or 30000), cap or C.LIFE_CAP))
end

-- A unit on from's map by GUID (players and creatures only), or nil.
local function fetch(from, guid)
    if not from or not guid then
        return nil
    end
    local map = from:GetMap()
    local o = map and map:GetWorldObject(guid)
    if o then
        local t = o:GetTypeId()
        if t == 3 or t == 4 then
            return o
        end
    end
    return nil
end

local function later(u, ms, fn)
    u:RegisterEvent(function(_, _, _, x)
        local ok, err = pcall(fn, x)
        if not ok then
            log("timer: " .. tostring(err))
        end
    end, math.max(1, math.floor(ms)), 1)
end

local function tell(u, text)
    if not is_player(u) then
        return
    end
    local k = key(u)
    local t = now()
    if t - (L.tell[k] or 0) < 4000 then
        return
    end
    L.tell[k] = t
    u:SendBroadcastMessage("|cffb07cff[Alchemy]|r " .. text)
end

-- Relations -----------------------------------------------------------------------------------------

-- A city, an inn or a sanctuary: hostile summons are never made there.
function F.calm(u)
    if not u then
        return false
    end
    if math.floor((u:GetByteValue(C.BYTES_2, 1) or 0) / 8) % 2 == 1 then
        return true
    end
    if is_player(u) and u:HasFlag(C.PLAYER_FLAGS, C.RESTING) then
        return true
    end
    return C.CAPITAL[u:GetZoneId()] == true
end

function F.pvp_ok(owner, p)
    if not owner or not p or p:IsDead() or key(owner) == key(p) then
        return false
    end
    if is_player(owner) and p:GetTeam() == owner:GetTeam() then
        return false
    end
    if F.calm(p) then
        return false
    end
    return p:IsPvPFlagged() or p:IsFFAPvP() or p:InBattleground() or p:InArena()
end

-- The player whose brew this is (brew.by / brew.brewer), on u's map, or nil.
function F.brewer(u, brew)
    local g = brew and (brew.by or brew.brewer)
    if not g then
        return nil
    end
    if tostring(g) == key(u) then
        return is_player(u) and u or nil
    end
    local b = fetch(u, g)
    if b and is_player(b) then
        return b
    end
    return nil
end

function F.by(brew)
    return brew and (brew.by or brew.brewer) or nil
end

function F.locate(guid, map, inst)
    local p = type(GetPlayerByGUID) == "function" and GetPlayerByGUID(guid) or nil
    if p then
        return p
    end
    local m = type(GetMapById) == "function" and GetMapById(map, inst) or nil
    return m and m:GetWorldObject(guid) or nil
end

function F.ally_of(owner, v)
    if not owner or not v then
        return false
    end
    if key(owner) == key(v) then
        return true
    end
    if is_player(v) then
        return is_player(owner) and v:GetTeam() == owner:GetTeam()
    end
    local o = v:GetOwner()
    return o ~= nil and is_player(o) and is_player(owner) and o:GetTeam() == owner:GetTeam()
end

function F.foe_of(owner, v)
    if not owner or not v or v:IsDead() or key(owner) == key(v) then
        return false
    end
    if is_player(v) then
        return F.pvp_ok(owner, v)
    end
    if is_trigger(v) then
        return false
    end
    local o = v:GetOwner()
    if o and is_player(o) then
        return F.pvp_ok(owner, o)
    end
    local d = owner:GetDistance(v)
    if d > 100 then
        return false
    end
    local vk = key(v)
    for _, m in ipairs(owner:GetCreaturesInRange(d + 2, v:GetEntry(), 1, 1) or {}) do
        if key(m) == vk then
            return true
        end
    end
    return false
end

function F.friendly_to(a, b)
    if not a or not b or a == b or a:GetMapId() ~= b:GetMapId() then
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

function F.same_side(a, b)
    if not a or not b then
        return false
    end
    if is_player(a) and is_player(b) then
        return a:GetTeam() == b:GetTeam()
    end
    if is_player(a) and is_creature(b) then
        return F.friendly_to(a, b)
    end
    if is_creature(a) and is_player(b) then
        return F.friendly_to(a, b)
    end
    return is_creature(a) and is_creature(b) and a:GetFaction() == b:GetFaction()
end

-- Whether a hostile summon may exist at u at all: not in a city, inn, sanctuary or instance, and
-- never on a low-level player.
function F.hostile_ok(u)
    if not u or u:IsDead() then
        return false
    end
    if F.calm(u) then
        return false
    end
    local m = u:GetMap()
    if m and (m:IsDungeon() or m:IsRaid() or m:IsBattleground() or m:IsArena()) then
        return false
    end
    if is_player(u) and u:GetLevel() < 10 then
        return false
    end
    return true
end

function F.warded(brew)
    for _, e in ipairs(brew and brew.effects or {}) do
        if e.kind == "modifier" and e.id == "ward" then
            return true
        end
    end
    return false
end

function F.side(u, brew)
    local by = F.by(brew)
    if not by or tostring(by) == key(u) then
        return "help"
    end
    local b = fetch(u, by)
    if not b then
        return is_player(u) and "help" or "harm"
    end
    return F.friendly_to(b, u) and "help" or "harm"
end

function F.far_point(u, lo, hi)
    local a = math.random() * 2 * math.pi
    local d = lo + math.random() * (hi - lo)
    return u:GetX() + math.cos(a) * d, u:GetY() + math.sin(a) * d, u:GetZ()
end

-- A never-lethal price: lower health directly, clamped to at least 1. It does not pass the shared
-- damage hub, so another wave's "takes more damage" rewrite cannot make a price lethal (bug 11).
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

-- Casts one of this block's auras from an explicit caster onto a target (taunt, magnet, split).
function F.cast_on(caster, target, k, amount, ms)
    local id = sid(k)
    if id == 0 or not caster or not target or target:IsDead() or not GetSpellInfo(id) then
        return false
    end
    ms = math.max(1, math.floor(ms))
    target:RemoveAura(id)
    local ok = pcall(function() caster:CastCustomSpell(target, id, true, math.floor(amount or 0)) end)
    if not ok then
        return false
    end
    if E.look then
        E.look(target, k, ms, caster) -- the engine's automatic looks (this cast does not pass E.cast)
    end
    local a = target:GetAura(id)
    if a then
        a:SetMaxDuration(ms)
        a:SetDuration(ms)
    end
    L.gen = L.gen + 1
    local gk = key(target) .. ":" .. id
    L.castgen[gk] = L.gen
    local gen = L.gen
    target:RegisterEvent(function(_, _, _, t)
        if L.castgen[gk] == gen then
            L.castgen[gk] = nil
            t:RemoveAura(id)
        end
    end, ms, 1)
    return true
end

-- States ---------------------------------------------------------------------------------------------

local function active(eff, k)
    local tbl = rawget(S, eff)
    local st = tbl and tbl[k]
    if st and not st.closed and st.until_ > now() then
        return st
    end
end

local finish

local function begin(eff, u, ms, marker)
    ms = math.max(1000, math.floor(ms))
    local k = key(u)
    local tbl = S[eff]
    local old = tbl[k]
    local st = old and old.until_ > now() and old or {}
    L.gen = L.gen + 1
    st.gen = L.gen
    st.guid = u:GetGUID()
    st.map = u:GetMapId()
    st.inst = u:GetInstanceId()
    st.until_ = now() + ms
    st.marker = marker or st.marker
    st.closed = false
    tbl[k] = st
    if marker then
        E.cast(u, marker, 0, ms)
    end
    local gen = st.gen
    u:RegisterEvent(function(ev, _, _, x)
        local cur = rawget(S, eff)
        cur = cur and cur[k]
        if cur and cur.gen == gen then
            finish(eff, k, x, "end")
        else
            x:RemoveEventById(ev)
        end
    end, ms, 1)
    return st
end

finish = function(eff, k, u, why)
    local tbl = rawget(S, eff)
    local st = tbl and tbl[k]
    if not st then
        return
    end
    tbl[k] = nil
    st.closed = true
    if st.marker and sid(st.marker) ~= 0 and u and not u:IsDead() then
        u:RemoveAura(sid(st.marker))
    end
    if st.on_end then
        local ok, err = pcall(st.on_end, u, st, why or "end")
        if not ok then
            log(eff .. ": ending failed: " .. tostring(err))
        end
    end
    F.dismiss_state(st)
end

local function every(u, eff, period, fn)
    local k = key(u)
    local st = active(eff, k)
    if not st then
        return
    end
    local gen = st.gen
    local reps = math.max(1, math.floor((st.until_ - now()) / period) + 2)
    u:RegisterEvent(function(ev, _, _, x)
        local cur = rawget(S, eff)
        cur = cur and cur[k]
        if not cur or cur.gen ~= gen or now() > cur.until_ then
            x:RemoveEventById(ev)
            return
        end
        if x:IsDead() then
            x:RemoveEventById(ev)
            finish(eff, k, x, "death")
            return
        end
        local ok, r = pcall(fn, x, cur)
        if not ok then
            log(eff .. ": tick failed: " .. tostring(r))
            x:RemoveEventById(ev)
        elseif r == false then
            x:RemoveEventById(ev)
        end
    end, period, reps)
end

-- Summons --------------------------------------------------------------------------------------------
-- Every summon is a timed temporary creature with a private marker aura. SUM[guid] holds its owner,
-- map, life and optional drive hooks; the sweep, the tick and the effect's on_end all go through
-- F.dismiss, so no summon outlives its effect, its owner's session or a reload.

local SUM = {}
local WELL = {} -- guid -> home point (Echo in the Well)
local MOULAGE = {} -- guid -> spawn point (Moulage Return)
local DOLL = {} -- guid -> { st, stacks } (Gum Doll)
local DECOY = {} -- guid -> state (Mimic Shell)
local GUARD = {} -- bearer key -> { guid, until_ } (Shepherd)
local MARK = "w8_summon_mark"

function F.count(owner_key)
    local n = 0
    for _, s in pairs(SUM) do
        if s.owner == owner_key then
            n = n + 1
        end
    end
    return n
end

function F.oldest(owner_key, ally)
    local best
    for _, s in pairs(SUM) do
        if s.owner == owner_key and (ally == nil or s.ally == ally) then
            if not best or s.seq < best.seq then
                best = s
            end
        end
    end
    return best
end

function F.dismiss(s)
    if not s or s.gone then
        return
    end
    s.gone = true
    SUM[s.key] = nil
    WELL[s.key] = nil
    MOULAGE[s.key] = nil
    DOLL[s.key] = nil
    DECOY[s.key] = nil
    local map = type(GetMapById) == "function" and GetMapById(s.map, s.inst) or nil
    local c = map and map:GetWorldObject(s.guid)
    if c and c:GetTypeId() == 3 then
        pcall(function() c:DespawnOrUnsummon(0) end)
    end
end

function F.dismiss_state(st)
    if not st or not st.summons then
        return
    end
    local list = st.summons
    st.summons = {}
    for _, k in ipairs(list) do
        local s = SUM[k]
        if s then
            F.dismiss(s)
        end
    end
end

function F.dismiss_owner(owner)
    local ok = key(owner)
    local list = {}
    for _, s in pairs(SUM) do
        if s.owner == ok then
            table.insert(list, s)
        end
    end
    for _, s in ipairs(list) do
        F.dismiss(s)
    end
end

function F.spawn(owner, entry, x, y, z, ms, opts)
    opts = opts or {}
    if not owner or not entry or type(entry) ~= "number" then
        return nil
    end
    if not F.copy_ok(entry) then
        return nil
    end
    -- A summon never calls summons of its own: a cloud of Tsukumogami caught its own wisps, and
    -- each wisp called another every pulse.
    if E.is_alchemy_summon(owner) then
        return nil
    end
    -- Hostile summons are never made in a city, an inn, a sanctuary or an instance, nor on a
    -- low-level player.
    if not opts.ally and not F.hostile_ok(owner) then
        return nil
    end
    local owner_key = key(owner)
    if F.count(owner_key) >= C.OWNER_CAP then
        local old = F.oldest(owner_key)
        if old then
            F.dismiss(old)
        end
    end
    local n = 0
    for _ in pairs(SUM) do
        n = n + 1
    end
    if n >= C.SERVER_CAP then
        return nil
    end
    local c = owner:SpawnCreature(entry, x, y, z, owner:GetO(), C.TIMED, math.floor(ms) + 3000)
    if not c then
        return nil
    end
    -- A failure here must not leave a creature that SUM never counts (the caps would miss it).
    local set_ok, set_err = pcall(function()
        c:SetLevel(math.max(1, math.min(83, math.floor(opts.level or owner:GetLevel()))))
        c:SetLootMode(0)
        c:SetDisableReputationGain(true)
        if opts.ally then
            c:SetFaction(owner:GetFaction())
        else
            c:SetFaction(C.MONSTER)
        end
    end)
    if not set_ok then
        pcall(function() c:DespawnOrUnsummon(0) end)
        error(set_err, 0)
    end
    if opts.display then
        pcall(function() c:SetDisplayId(opts.display) end)
    end
    if opts.scale then
        pcall(function() c:SetScale(opts.scale) end)
    end
    if opts.speed then
        pcall(function() c:SetSpeedRate(1, opts.speed) end)
    end
    E.cast(c, MARK, 0, math.floor(ms) + 2500)
    L.gen = L.gen + 1
    local s = {
        key = key(c), guid = c:GetGUID(), owner = owner_key, owner_guid = owner:GetGUID(),
        map = owner:GetMapId(), inst = owner:GetInstanceId(), until_ = now() + ms, entry = entry,
        ally = opts.ally and true or false, seq = L.gen, kind = opts.kind,
        target_guid = opts.target and opts.target:GetGUID() or nil, fixed = opts.fixed,
        st = opts.st, drive = opts.drive,
    }
    SUM[s.key] = s
    if opts.st then
        opts.st.summons = opts.st.summons or {}
        table.insert(opts.st.summons, s.key)
    end
    if opts.follow then
        pcall(function() c:MoveFollow(opts.follow, 2, 0) end)
    end
    if opts.random then
        pcall(function() c:MoveRandom(8) end)
    end
    if opts.target then
        local tguid = opts.target:GetGUID()
        later(c, 500, function(x2)
            local t = fetch(x2, tguid)
            if t and not t:IsDead() and not x2:IsDead() then
                pcall(function() x2:AttackStart(t) end)
            end
        end)
    end
    -- Stats from the summoner and the brew's tier, and the kind's skills (summon kit, below).
    local ok, err = pcall(F.kit, c, owner, { kind = opts.kind, ally = opts.ally, ms = ms,
        s = F.kit_strength(owner, opts), target = opts.target })
    if not ok then
        log("summon kit: " .. tostring(err))
    end
    return c
end

-- Drives one summon for a second: allied summons fight what the owner fights, hostile ones chase
-- their target; both give up when their target is gone, the target is somewhere forbidden, or the
-- owner left the map.
function F.drive(s, c, owner, map)
    if s.drive then
        local ok, err = pcall(s.drive, c, owner, s)
        if not ok then
            log(s.kind .. " drive: " .. tostring(err))
        end
    end
    if not s.ally and F.calm(c) then
        return F.dismiss(s)
    end
    if s.kind == "moulage" then
        for _, v in ipairs(c:GetUnfriendlyUnitsInRange(2) or {}) do
            E.cast(v, "w8_slow", -20, 2000)
        end
        return
    end
    if s.kind == "well" then
        local h = WELL[s.key]
        if h and flat(c:GetX(), c:GetY(), h.x, h.y) > 15 then
            pcall(function() c:MoveTo(1, h.x, h.y, h.z, true) end)
            return
        end
    end
    -- A summon held by its own effect (Okuri-inu turned on its owner) is not re-aimed.
    if s.hold then
        return
    end
    local target
    if s.fixed and s.target_guid then
        target = map:GetWorldObject(s.target_guid)
    elseif s.ally then
        target = owner:GetVictim()
    else
        target = s.target_guid and map:GetWorldObject(s.target_guid)
    end
    if s.ally then
        if not target or target:IsDead() then
            for _, v in ipairs(owner:GetAttackers() or {}) do
                if not v:IsDead() and F.foe_of(owner, v) then
                    target = v
                    break
                end
            end
        end
        if target and target ~= c and not target:IsDead() and F.foe_of(owner, target)
            and owner:GetDistance(target) <= 50 then
            if c:GetVictim() ~= target then
                pcall(function() c:AttackStart(target) end)
            end
        elseif not c:GetVictim() and c:GetDistance(owner) > 20 then
            pcall(function() c:MoveFollow(owner, 2, 0) end)
        end
        return
    end
    if s.target_guid and (not target or target:IsDead()) then
        return F.dismiss(s)
    end
    if not target then
        return
    end
    if is_player(target) and is_player(owner) and key(target) ~= key(owner)
        and target:GetTeam() == owner:GetTeam() then
        return F.dismiss(s)
    end
    if F.calm(target) or target:GetMapId() ~= s.map then
        return F.dismiss(s)
    end
    if c:GetVictim() ~= target then
        pcall(function() c:AttackStart(target) end)
    end
end

function F.summon_tick()
    local t = now()
    for k, s in pairs(SUM) do
        if s.gone then
            SUM[k] = nil
        else
            local map = type(GetMapById) == "function" and GetMapById(s.map, s.inst) or nil
            local c = map and map:GetWorldObject(s.guid)
            local owner = map and map:GetWorldObject(s.owner_guid)
            if not c or c:GetTypeId() ~= 3 or c:IsDead() then
                SUM[k] = nil
            elseif not owner or owner:IsDead() or owner:GetMapId() ~= s.map
                or owner:GetInstanceId() ~= s.inst then
                F.dismiss(s)
            elseif t >= s.until_ then
                F.dismiss(s)
            else
                local ok, err = pcall(F.drive, s, c, owner, map)
                if not ok then
                    log("summon drive: " .. tostring(err))
                end
            end
        end
    end
end

-- Summon kit -----------------------------------------------------------------------------------------
-- A summoned creature keeps its template's stats for the level it was made at: SetLevel moves only the
-- number (Unit::SetLevel), so a level-5 wolf called by a level-80 brewer stayed a level-5 wolf with
-- level-5 health and bite. The kit gives every alchemy summon stats from its summoner and the brew's
-- tier, as timed auras on the summon (flat melee damage, health, armour, which survive any later stat
-- update), and one or two skills run from the summon's own timer. Waves 7 and 10 use it through
-- E.summon_kit; decoys, tokens and scripted walkers have no kit entry and keep their old stats.
--
-- lvl = the summon's level (its summoner's, or a copied creature's own), s = the brew's strength
-- (1.5 at tier 1 up to 9 at tier 5):
--   melee hit  5 x 1.07^lvl (about a same-level creature's swing: 10 at 10, 290 at 60, 1100 at 80)
--              plus a tenth of a player summoner's best primary stat, x (0.35 + 0.07 s) x role;
--   health     the summoner's max health (at most 350 x lvl) x role x (0.5 + 0.07 s), raised only;
--   armour     (20 lvl + 0.012 lvl^3) x role x (0.5 + 0.07 s).
-- Hostile summons (a curse's hunters) get 60 percent of all three. Skills strike through self-cast
-- shapes (the victim casts the nuke on itself), so no creature casts a player spell, and an allied
-- summon's skill only lands on a foe of its owner, a hostile one's only on the one it hunts.

local KIT_ROLE = {
    brute = { hp = 0.45, dmg = 1.0, armor = 1.0 },
    guard = { hp = 0.7, dmg = 0.55, armor = 1.5 },
    spirit = { hp = 0.3, dmg = 0.7, armor = 0.5 },
    swarm = { hp = 0.15, dmg = 0.45, armor = 0.6 },
    plant = { hp = 0.25, dmg = 0.7, armor = 1.2 },
    copy = { hp = 0.35, dmg = 0.5, armor = 0.8 },
    hunter = { hp = 0.35, dmg = 0.8, armor = 0.8 },
    decoy = { hp = 0.4, dmg = 0, armor = 1.2 },
}

-- kind -> { role, skills }; `foe` is used instead when the summon is hostile. Kinds of wave 10 carry
-- the prefix "u_", wave 7's verse spirit is "verse". A kind missing here gets no kit.
local KIT = {
    -- allies
    shepherd = { role = "guard", skills = { "guard", "ward" } },
    hunter_ward = { role = "brute", skills = { "bite", "hamstring" } },
    howl_ward = { role = "swarm", skills = { "bite" } },
    guilt_ward = { role = "guard", skills = { "guard" } },
    okuri = { role = "brute", skills = { "bite", "hamstring" } },
    nahual = { role = "guard", skills = { "bite", "mend" } },
    tsuku = { role = "brute", skills = { "slash", "rend" } },
    ghost = { role = "spirit", skills = { "shadow_bolt", "mend" } },
    phone = { role = "brute", skills = { "slash", "rend" } },
    well = { role = "copy", skills = { "slash" } },
    arise = { role = "copy", skills = { "shadow_bolt" } },
    laborer = { role = "guard", skills = { "guard" } },
    brood = { role = "swarm", skills = { "venom" } },
    thorn = { role = "plant", skills = { "grasp", "venom" } },
    flask = { role = "copy", skills = { "bite" } },
    parasite = { role = "swarm", skills = { "venom" }, foe = { role = "swarm", skills = { "venom" } } },
    -- hostile hunters
    hunter = { role = "hunter", skills = { "hamstring" } },
    watcher = { role = "hunter", skills = { "drain" } },
    howl = { role = "swarm", skills = { "bite" } },
    glimmer = { role = "hunter", skills = { "shadow_bolt" } },
    pursuer = { role = "hunter", skills = { "bite" } },
    scream = { role = "hunter", skills = { "terror", "bite" } },
    guilt = { role = "copy", skills = { "slash" } },
    lake = { role = "hunter", skills = { "chill" } },
    echo = { role = "copy", skills = { "slash" } },
    nightmare = { role = "hunter", skills = { "terror" } },
    doll = { role = "decoy" },
    mimic = { role = "decoy" },
    moulage = { role = "decoy" },
    -- wave 10 uniques
    u_shepherd = { role = "guard", skills = { "guard", "ward" } },
    u_okuri = { role = "brute", skills = { "bite", "hamstring" } },
    u_double = { role = "brute", skills = { "slash" }, foe = { role = "decoy" } },
    u_gebbeth = { role = "spirit", skills = { "shadow_bolt" }, foe = { role = "hunter", skills = { "drain" } } },
    -- wave 7: Summoned by Verse
    verse = { role = "spirit", skills = { "holy_verse" } },
}

-- The summon's current foe if a skill may land on it, within `range`.
local function kit_victim(c, rec, range)
    local v = c:GetVictim()
    if not v or v:IsDead() or is_trigger(v) or c:GetDistance(v) > range then
        return nil
    end
    local owner = fetch(c, rec.owner)
    if rec.ally then
        if not owner or not F.foe_of(owner, v) then
            return nil
        end
    else
        local vk = key(v)
        if vk ~= rec.owner_key and vk ~= rec.target_key then
            return nil
        end
    end
    return v, owner
end

-- Skills: `every` ms (a little jitter is added), `ally` = only an allied summon has it.
local SKILL = {
    bite = { every = 6000, fn = function(c, r)
        local v = kit_victim(c, r, 5)
        if v then
            E.cast(v, "w8_nuke_physical", r.hit * 1.5)
        end
    end },
    slash = { every = 5000, fn = function(c, r)
        local v = kit_victim(c, r, 5)
        if v then
            E.cast(v, "w8_nuke_physical", r.hit * 1.3)
        end
    end },
    rend = { every = 9000, fn = function(c, r)
        local v = kit_victim(c, r, 5)
        if v then
            E.cast(v, "w8_kit_bleed", math.max(1, r.hit * 0.35), 9000)
        end
    end },
    venom = { every = 8000, fn = function(c, r)
        local v = kit_victim(c, r, 6)
        if v then
            E.cast(v, "dot_nature", math.max(1, r.hit * 0.3), 9000)
        end
    end },
    hamstring = { every = 10000, fn = function(c, r)
        local v = kit_victim(c, r, 5)
        if v then
            E.cast(v, "w8_slow", r.ally and 30 or 20, r.ally and 4000 or 3000)
        end
    end },
    grasp = { every = 10000, fn = function(c, r)
        local v = kit_victim(c, r, 8)
        if v then
            E.cast(v, "w8_root", 0, 2000)
            E.cast(v, "nuke_nature", r.hit * 0.8)
        end
    end },
    chill = { every = 8000, fn = function(c, r)
        local v = kit_victim(c, r, 6)
        if v then
            E.cast(v, "nuke_frost", r.hit * 0.8)
            E.cast(v, "w8_slow", 25, 3000)
        end
    end },
    shadow_bolt = { every = 5000, fn = function(c, r)
        local v = kit_victim(c, r, 30)
        if v then
            E.cast(v, "nuke_shadow", r.hit * 1.2)
        end
    end },
    holy_verse = { every = 4000, fn = function(c, r)
        local v = kit_victim(c, r, 30)
        if v then
            E.cast(v, "nuke_holy", r.hit * 1.3)
        end
    end },
    drain = { every = 6000, fn = function(c, r)
        local v = kit_victim(c, r, 30)
        if v then
            E.cast(v, "nuke_shadow", r.hit)
            E.cast(c, "heal", r.hit)
        end
    end },
    terror = { every = 15000, fn = function(c, r)
        local v = kit_victim(c, r, 8)
        if v then
            E.cast(v, "w8_fear", 0, 1500)
        end
    end },
    -- Owner support: heal when hurt, a shield in a fight, and pulling the owner's attackers.
    mend = { every = 10000, ally = true, fn = function(c, r)
        local o = fetch(c, r.owner)
        if o and not o:IsDead() and o:GetHealthPct() < 90 and c:GetDistance(o) <= 30 then
            E.cast(o, "heal", r.hit * 2)
        end
    end },
    ward = { every = 15000, ally = true, fn = function(c, r)
        local o = fetch(c, r.owner)
        if o and not o:IsDead() and o:IsInCombat() and c:GetDistance(o) <= 30 then
            E.cast(o, "w8_kit_ward", r.hit * 3, 8000)
        end
    end },
    guard = { every = 4000, ally = true, fn = function(c, r)
        local o = fetch(c, r.owner)
        if not o or o:IsDead() then
            return
        end
        for _, v in ipairs(o:GetAttackers() or {}) do
            if is_creature(v) and not is_boss(v) and not v:IsDead() and c:GetDistance(v) <= 15
                and F.foe_of(o, v) then
                pcall(function() v:AddThreat(c, r.hit * 4) end)
                if not c:GetVictim() then
                    pcall(function() c:AttackStart(v) end)
                end
            end
        end
    end },
}

-- The brew strength a summon was made from: given, the state's, or read back from the state's amount
-- (amt = s x E.unit_amount(level), the engine's formula); 3 (tier 2) when nothing says.
function F.kit_strength(owner, opts)
    local st = opts.st
    local s = opts.s or (st and st.s)
    if not s and st and st.amt and owner then
        s = st.amt / E.unit_amount(owner:GetLevel())
    end
    return math.max(1, math.min(10, tonumber(s) or 3))
end

-- Stats and skills for one summon. o = { kind, ally, s, ms, maxhealth (keep a fixed health), target }.
-- Returns the per-hit amount it settled on, or nil when the kind has no kit.
function F.kit(c, owner, o)
    local def = o and KIT[o.kind]
    if not def or not c or not owner or c:IsDead() then
        return nil
    end
    if not o.ally and def.foe then
        def = def.foe
    end
    local role = KIT_ROLE[def.role]
    if not role then
        return nil
    end
    local lvl = math.max(1, math.min(83, c:GetLevel()))
    local s = math.max(1, math.min(10, o.s or 3))
    local side = o.ally and 1 or 0.6
    local tdmg, tbody = 0.35 + 0.07 * s, 0.5 + 0.07 * s
    local power = 0
    if is_player(owner) then
        for _, stat in ipairs({ 0, 1, 3 }) do -- strength, agility, intellect
            local ok, v = pcall(function() return owner:GetStat(stat) end)
            if ok and type(v) == "number" and v > power then
                power = v
            end
        end
    end
    local life = math.floor(o.ms or C.LIFE) + 2500
    local hit = math.floor((5 * 1.07 ^ lvl + power * 0.1) * tdmg * role.dmg * side)
    if hit > 0 then
        E.cast(c, "w8_kit_might", hit, life)
    end
    if not o.maxhealth then
        local want = math.floor(math.min(owner:GetMaxHealth(), lvl * 350) * role.hp * tbody * side)
        local have = c:GetMaxHealth()
        if want > have then
            E.cast(c, "w8_kit_vigor", want - have, life)
            c:SetHealth(c:GetMaxHealth())
        end
    end
    local armor = math.floor((20 * lvl + 0.012 * lvl ^ 3) * role.armor * tbody * side)
    if armor > 0 then
        E.cast(c, "w8_kit_hide", armor, life)
    end
    local rec = {
        hit = math.max(1, hit > 0 and hit or math.floor(5 * 1.07 ^ lvl * tdmg * side)),
        ally = o.ally and true or false, owner = owner:GetGUID(), owner_key = key(owner),
        target_key = o.target and key(o.target) or nil,
    }
    for _, name in ipairs(def.skills or {}) do
        local sk = SKILL[name]
        if sk and (rec.ally or not sk.ally) then
            -- Bounded by the summon's life: the despawn ends the timer, this is the backstop.
            local every_ms = sk.every + math.random(0, 1500)
            c:RegisterEvent(function(ev, _, _, x)
                if x:IsDead() then
                    x:RemoveEventById(ev)
                    return
                end
                local ok, err = pcall(sk.fn, x, rec)
                if not ok then
                    log("summon skill " .. name .. ": " .. tostring(err))
                    x:RemoveEventById(ev)
                end
            end, every_ms, math.max(1, math.floor(life / every_ms)))
        end
    end
    return rec.hit
end

-- Is `u` a creature some alchemy wave summoned? Each wave registers its own table check, so the
-- answer covers waves 8 and 10 whichever loads first.
E.summon_checks = E.summon_checks or {}
E.summon_checks.w8 = function(u)
    return SUM[key(u)] ~= nil
end
E.is_alchemy_summon = function(u)
    if not u then
        return false
    end
    for _, check in pairs(E.summon_checks) do
        local ok, yes = pcall(check, u)
        if ok and yes then
            return true
        end
    end
    return false
end

-- For waves 7 and 10 (looked up at call time; they load before this file).
E.summon_kit = function(c, owner, o)
    local ok, r = pcall(F.kit, c, owner, o or {})
    if not ok then
        log("summon kit: " .. tostring(r))
        return nil
    end
    return r
end

-- Summon entries -------------------------------------------------------------------------------------
-- Checked against creature_template at load. An entry may be copied when no quest needs its kill, it
-- gives no kill credit or reputation, it runs no script and no AI, it is not an NPC with a role
-- (quest giver, vendor, trainer, flight master, innkeeper: npcflag 0) and it is not an elite, rare
-- or boss (rank 0).

function F.copy_ok(entry)
    local v = L.elig[entry]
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
    L.elig[entry] = ok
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

function F.find_like(names)
    local parts = {}
    for _, n in ipairs(names) do
        table.insert(parts, "name LIKE '%" .. n:gsub("'", "") .. "%'")
    end
    local q = WorldDBQuery("SELECT entry FROM creature_template WHERE (" .. table.concat(parts, " OR ")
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

-- Shapes: 859700-859799 --------------------------------------------------------------------------

local function shape(n, k, from, aura_type, misc, school, name, icon, set)
    E.shape({ id = C.BASE + n, key = k, from = from, aura = aura_type, misc = misc, school = school, set = set,
        display = name and { name, icon } or nil })
end

local function merged(...)
    local out = {}
    for _, t in ipairs({ ... }) do
        for col, v in pairs(t) do
            out[col] = v
        end
    end
    return out
end

local function aura(n, k, aura_type, misc, name, icon, harmful, extra)
    shape(n, k, E.CLONE.self_aura, aura_type, misc, nil, name, icon,
        merged({ Attributes = harmful and C.DEBUFF or C.NOCANCEL, EffectAuraPeriod_1 = "0" }, extra or {}))
end

local function marker(n, k, name, icon, harmful)
    aura(n, k, 4, 0, name, icon, harmful)
end

local function nuke(n, k, school, name, icon)
    shape(n, k, E.CLONE.nuke, nil, nil, school, name, icon, { Attributes = C.DEBUFF })
end

-- Effect markers (one per effect, so the aura bar names what is happening).
marker(0, "w8_mark_follower", "Unavoidable Follower", "Spell_Shadow_Shadowform", true)
marker(1, "w8_mark_hunter", "Highway Hunter", "Spell_Shadow_Haunting", true)
marker(2, "w8_mark_watcher", "Lingering Watcher", "Spell_Shadow_ShadeTrueSight", true)
marker(3, "w8_mark_howl", "Hound Howl", "Ability_Hunter_Pet_Wolf", true)
marker(4, "w8_mark_glimmer", "Glimmer", "Spell_Holy_MagicalSentry", false)
marker(5, "w8_mark_kinslayer", "Kinslayer's Pursuit", "Spell_Shadow_CurseOfSargeras", true)
marker(6, "w8_mark_scream", "Scream Made Flesh", "Spell_Shadow_PsychicScream", true)
marker(7, "w8_mark_guilt", "Haunting Guilt", "Spell_Shadow_Haunting", true)
marker(8, "w8_mark_lake", "Lake Follower", "Spell_Frost_SummonWaterElemental", true)
marker(9, "w8_mark_okuri", "Okuri-inu", "Ability_Hunter_Pet_Wolf", false)
marker(10, "w8_mark_nahual", "Nahual Bond", "Spell_Nature_SpiritWolf", false)
marker(11, "w8_mark_tsuku", "Tsukumogami", "INV_Sword_04", false)
marker(12, "w8_mark_fusion", "Fusion", "Spell_Shadow_Shadowform", false)
marker(13, "w8_mark_doll", "Gum Doll", "INV_Misc_Toy_04", true)
marker(14, "w8_mark_mimic", "Mimic Shell", "INV_Box_01", false)
marker(15, "w8_mark_ghost", "Tethered Ghost", "Spell_Shadow_DetectLesserInvisibility", false)
marker(16, "w8_mark_phone", "Phone Demon", "INV_Sword_04", false)
marker(17, "w8_mark_ritual", "Ritual Echo", "Spell_Shadow_RaiseDead", false)
marker(18, "w8_mark_well", "Echo in the Well", "Spell_Shadow_RaiseDead", false)
marker(19, "w8_mark_arise", "Arise Chances", "Spell_Shadow_RaiseDead", false)
marker(20, "w8_mark_laborer", "Laborer's Mask", "INV_Misc_Bandana_03", false)
marker(21, "w8_mark_moulage", "Moulage Return", "Spell_Shadow_RaiseDead", false)
marker(22, "w8_mark_brood", "Brood Host", "Ability_Hunter_Pet_Spider", false)
marker(23, "w8_mark_parasite", "Parasite Brood", "Ability_Creature_Poison_05", false)
marker(24, "w8_mark_thorn", "Thornbloom", "Spell_Nature_StrangleVines", false)
marker(25, "w8_mark_nightmare", "Leaking Nightmare", "Spell_Shadow_Haunting", true)
marker(26, "w8_mark_naming", "Naming Bond", "INV_Misc_Book_09", false)
marker(27, "w8_mark_flask", "Sealed Flask", "INV_Misc_Bag_11", true)
marker(28, "w8_mark_ancients", "Chattering Ancients", "INV_Misc_Bone_01", false)
marker(29, "w8_mark_voice", "Inner Voice", "INV_Misc_Eye_01", false)
marker(30, "w8_mark_hair", "Mother's Hair", "Spell_Nature_Regenerate", false)
-- The private mark every summon carries (the load sweep finds leftovers by it).
marker(31, MARK, "Alchemy Summon", "Spell_Shadow_SummonVoidWalker", false)

-- Shared auras.
aura(32, "w8_root", 26, 0, "Held Fast", "Spell_Nature_StrangleVines", true, { Mechanic = "7" })
aura(33, "w8_stun", 12, 0, "Struck Down", "Spell_Frost_Stun", true, { Mechanic = "12" })
aura(34, "w8_slow", 33, 0, "Mired", "Spell_Nature_Slow", true, { Mechanic = "11" })
aura(35, "w8_fear", 7, 0, "Panicked", "Spell_Shadow_PsychicScream", true, { Mechanic = "5" })
aura(36, "w8_disarm", 67, 0, "Disarmed", "Ability_Warrior_Disarm", true, { DispelType = "0" })
aura(37, "w8_pacify", 60, 0, "Pacified", "Spell_Holy_SealOfWrath", true, { DispelType = "0" })
aura(38, "w8_silence", 27, 0, "Silenced", "Spell_Holy_Silence", true, { Mechanic = "9", DispelType = "0" })
aura(39, "w8_unattackable", 93, 0, "Sealed Away", "Spell_Shadow_DetectLesserInvisibility", false)
aura(40, "w8_invis", 18, 0, "Unseen", "Spell_Shadow_DetectInvisibility", false)
aura(41, "w8_stealth", 16, 0, "Hidden", "Ability_Stealth", false)
aura(42, "w8_immune_all", 39, C.ALL, "Unkillable", "Spell_Shadow_AntiMagicShell", false, { DispelType = "0" })
aura(43, "w8_dmg_taken", 87, C.ALL, "Exposed", "Ability_Warrior_Sunder", true)
aura(44, "w8_dmg_done", 79, C.ALL, "Fierce", "Spell_Shadow_UnholyFrenzy", false)
aura(45, "w8_heal_taken", 118, 0, "Withered", "Spell_Shadow_AbominationExplosion", true)
aura(46, "w8_spell_power", 13, 126, "Glimmer", "Spell_Holy_MagicalSentry", false)
aura(47, "w8_spell_crit", 57, 0, "Keen", "Spell_Holy_MindVision", false)
aura(48, "w8_armor", 22, C.PHYSICAL, "Thick Hide", "Spell_Nature_StoneSkinTotem", false)
aura(49, "w8_max_health", 34, 0, "Grown", "Spell_Nature_Strength", false)
aura(50, "w8_scale", 61, 0, "Grown", "Spell_Nature_Strength", false)
-- Cast by a summon on its owner: implicit target 25 (explicit target) so the aura lands on the
-- owner with the summon as its caster (split damage, taunt, spell magnet).
aura(51, "w8_split", 81, C.ALL, "Bonded", "Spell_Holy_PowerWordShield", false, { ImplicitTargetA_1 = "25" })
aura(52, "w8_taunt", 11, 0, "Taunted", "Ability_Warrior_Challange", true, { ImplicitTargetA_1 = "25" })
aura(53, "w8_magnet", 96, 0, "Tethered", "Spell_Nature_GroundingTotem", false,
    { ProcCharges = "1", ImplicitTargetA_1 = "25" })
aura(54, "w8_stats", 29, -1, "Drained", "Spell_Shadow_CurseOfSargeras", true)
nuke(55, "w8_nuke_physical", C.PHYSICAL, "Bite", "Ability_Creature_Poison_01")
-- The summon kit (below): a summon's stats from its summoner, and the bleed and ward its skills use.
-- Flat melee damage is SPELL_AURA_MOD_DAMAGE_DONE with the physical school: on a creature it is the
-- TOTAL_VALUE of its weapon damage, added to every swing (Creature::CalculateMinMaxDamage).
aura(56, "w8_kit_might", 13, C.PHYSICAL, "Summoner's Might", "Ability_Warrior_BattleShout", false)
aura(57, "w8_kit_vigor", 34, 0, "Summoner's Vigor", "Spell_Holy_WordFortitude", false)
aura(58, "w8_kit_hide", 22, C.PHYSICAL, "Summoner's Hide", "Spell_Nature_StoneSkinTotem", false)
shape(59, "w8_kit_bleed", E.CLONE.dot, 3, nil, C.PHYSICAL, "Rend", "Ability_Gouge",
    { Attributes = C.DEBUFF, Mechanic = "15" })
aura(60, "w8_kit_ward", 69, C.ALL, "Guardian's Ward", "Spell_Holy_PowerWordShield", false)
-- Next free: 859761.

-- Data rows -------------------------------------------------------------------------------------------
-- id (stable forever, at most 32 characters), anchor (the recipe idea's main essence; Blood -> life,
-- Fate -> chaos, Space -> motion, Void -> shadow, Sound -> mind). "Both" effects are not harmful:
-- they land from friendly splashes too, and their harmful parts judge only foes.

local ROWS = {
    { id = "unavoidable_follower", anchor = "shadow", name = "Unavoidable Follower",
        effect = "An unseen walker crosses every wall toward you and strikes hard when it reaches you",
        ward = "Shepherd - the walker escorts you instead and takes one blow for you", harmful = true },
    { id = "highway_hunter", anchor = "motion", name = "Highway Hunter",
        effect = "A phantom chases you at a steady pace and drains you while it touches",
        ward = "Hound for Hire - the phantom chases whoever last hit you", harmful = true },
    { id = "lingering_watcher", anchor = "time", name = "Lingering Watcher",
        effect = "Stay too long in one spot and a slow unkillable ghost comes hunting", harmful = true },
    { id = "hound_howl", anchor = "shadow", name = "Hound Howl",
        effect = "Spectral hounds appear out of nowhere and hunt you",
        ward = "Pack Scent - summoned hunters treat you as a packmate", harmful = true },
    { id = "glimmer", anchor = "light", name = "Glimmer",
        effect = "Your magic grows stronger but hunters come for you again and again",
        ward = "Dim Mind - hunters lose your trail", harmful = false },
    { id = "kinslayers_pursuit", anchor = "shadow", name = "Kinslayer's Pursuit",
        effect = "Killing your own kind calls three spectral pursuers and each blow hurts more",
        ward = "Absolved - kin-killing marks nothing on you", harmful = true },
    { id = "scream_made_flesh", anchor = "mind", name = "Scream Made Flesh",
        effect = "A shade of the creature type that last killed you appears and hunts you",
        ward = "Faced It - you deal bonus damage to the type that killed you", harmful = true },
    { id = "haunting_guilt", anchor = "shadow", name = "Haunting Guilt",
        effect = "Pale copies of your recent kills rise and hound you",
        ward = "Grave Wall - your recent kills rise as a screen that soaks hits", harmful = true },
    { id = "lake_follower", anchor = "cold", name = "Lake Follower",
        effect = "A watery double trails you and drains you until you enter water", harmful = true },
    { id = "okuri_inu", anchor = "shadow", name = "Okuri-inu",
        effect = "A spectral dog guards you but turns on you when you stumble", harmful = false },
    { id = "nahual_bond", anchor = "life", name = "Nahual Bond",
        effect = "A spirit animal walks with you and takes half your damage but its death is pain",
        harmful = false },
    { id = "tsukumogami", anchor = "earth", name = "Tsukumogami",
        effect = "Your weapon wakes and fights beside you while you fight unarmed", harmful = false },
    { id = "fusion", anchor = "life", name = "Fusion",
        effect = "A nearby creature fuses into this body - creatures only - and pooled health and size follow",
        harmful = false },
    { id = "gum_doll", anchor = "earth", name = "Gum Doll",
        effect = "A sticky decoy draws foes and each blow on it slows roots then disarms them",
        ward = "Slick Skin - sticky and binding effects slide off you", harmful = true },
    { id = "mimic_shell", anchor = "shadow", name = "Mimic Shell",
        effect = "You hide behind a decoy and whoever strikes it is bitten and held", harmful = false },
    { id = "tethered_ghost", anchor = "shadow", name = "Tethered Ghost",
        effect = "A small ghost follows and scouts for you and swallows a spell now and then", harmful = false },
    { id = "phone_demon", anchor = "cold", name = "Phone Demon",
        effect = "A blade spirit guards you but a blow on you gives it to the striker", harmful = false },
    { id = "ritual_echo", anchor = "decay", name = "Ritual Echo",
        effect = "Creatures slain near you rise for a moment and strike whoever is nearest",
        ward = "Laid to Rest - corpses near you cannot be raised", harmful = false },
    { id = "echo_in_the_well", anchor = "shadow", name = "Echo in the Well",
        effect = "A creature you kill returns as an echo that fights for you and cannot leave",
        ward = "Quiet Grave - nothing you kill can be raised", harmful = false },
    { id = "arise_chances", anchor = "shadow", name = "Arise Chances",
        effect = "Each kill gives three chances to raise a shadow servant",
        ward = "Final Rest - your kills cannot be raised", harmful = false },
    { id = "laborers_mask", anchor = "decay", name = "Laborer's Mask",
        effect = "A masked helper walks with you and opens doors in your path", harmful = false },
    { id = "moulage_return", anchor = "shadow", name = "Moulage Return",
        effect = "Nearby corpses rise as hollow copies that walk home and slow whoever nears", harmful = false },
    { id = "brood_host", anchor = "decay", name = "Brood Host",
        effect = "Corpses near you split open into small spiders that fight for you", harmful = false },
    { id = "parasite_brood", anchor = "life", name = "Parasite Brood",
        effect = "Thick hide and a spit attack but hostile larvae burst out when it ends",
        ward = "Friendly Hatch - the larvae hatch loyal to you", harmful = false },
    { id = "thornbloom", anchor = "life", name = "Thornbloom",
        effect = "Grasping plants sprout around foes and fight on your side", harmful = false },
    { id = "leaking_nightmare", anchor = "mind", name = "Leaking Nightmare",
        effect = "Resting leaks hostile phantoms out of your nightmares", harmful = true },
    { id = "naming_bond", anchor = "life", name = "Naming Bond",
        effect = "Name a creature to make it stronger while it drains you and stuns you if it dies",
        harmful = false },
    { id = "sealed_flask", anchor = "law", name = "Sealed Flask",
        effect = "A summoned creature or pet is sealed away and later fights for the brewer",
        ward = "Unsealable - your summons cannot be bottled", harmful = true },
    { id = "chattering_ancients", anchor = "mind", name = "Chattering Ancients",
        effect = "Voices grant power and sometimes cast for you but they argue and interrupt", harmful = false },
    { id = "inner_voice", anchor = "mind", name = "Inner Voice",
        effect = "A voice whispers hints about dangers and enemies but some hints are lies",
        ward = "Heckler - the voice lies on purpose", harmful = false },
    { id = "mothers_hair", anchor = "life", name = "Mother's Hair",
        effect = "Strands guard you and wrap up anyone who hurts you", harmful = false },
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
            -- Ward is protection for the brewer's side: neither a ward form nor a helpful form
            -- lands on the brewer's foes through a warded splash (review bug 10).
            if F.warded(brew) and F.side(u, brew) ~= "help" then
                return
            end
            local ok, err = pcall(fn, u, s, amt, d, brew)
            if not ok and not F.failed[id .. ":" .. what] then
                F.failed[id .. ":" .. what] = true
                log(id .. " " .. what .. " failed: " .. tostring(err))
            end
        end
    end
    E.define(id, wrap(apply, "apply"), wrap(ward, "ward"))
end

-- Entries ----------------------------------------------------------------------------------------------
-- The look of a summon. Any missing entry only loses that summon, never the effect's auras.

C.E = {}
do
    local ok = pcall(function()
        C.E.wisp = F.find_entry({ "Wisp", "Forest Wisp" })
        C.E.wolf = F.find_entry({ "Wolf", "Dire Wolf", "Timber Wolf" })
        C.E.water = F.find_entry({ "Water Elemental", "Raging Water Elemental" })
        C.E.spirit = F.find_entry({ "Spirit Wolf", "Wolf Spirit", "Ghost Wolf" }) or C.E.wolf
        C.E.spider = F.find_entry({ "Spider", "Giant Spider", "Tarantula" })
        C.E.lasher = F.find_entry({ "Lasher", "Vine Lasher", "Thistle Lasher" })
        C.E.critter = F.find_entry({ "Rat", "Rabbit", "Squirrel" })
        C.E.chest = F.find_like({ "Chest", "Mimic", "Box" })
        C.E.humanoid = F.find_type(7)
    end)
    if not ok then
        log("world database lookups failed: summons are skipped where an entry is missing")
    end
    for name, e in pairs(C.E) do
        if not e then
            log("no creature entry for " .. name .. ": that summon is skipped")
        end
    end
end

-- Effect behaviours ------------------------------------------------------------------------------------

-- K1 Unavoidable Follower ------------------------------------------------------------------------------
-- An unseen walker 20-26 yd out, re-aimed straight through walls every second; at 2.5 yd it strikes
-- hard every 3 s. A jump further than any run (blink, teleport) respawns it at the same distance.
def("unavoidable_follower", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("follower", u, ms, "w8_mark_follower")
    st.amt, st.s = amt, s
    if not C.E.wisp or not F.hostile_ok(u) then
        tell(u, "The walker finds no path to you here.")
        return
    end
    local function walker()
        if not F.hostile_ok(u) then
            return
        end
        local x, y, z = F.far_point(u, 20, 26)
        local w = F.spawn(u, C.E.wisp, x, y, z, math.max(5000, st.until_ - now()),
            { ally = false, target = u, st = st, kind = "follower" })
        if w then
            E.cast(w, "w8_invis", 0, math.max(5000, st.until_ - now()))
            st.walker = w:GetGUID()
        end
    end
    walker()
    local lx, ly = u:GetX(), u:GetY()
    st.cd = 0
    every(u, "follower", 1000, function(x, cur)
        local w = cur.walker and fetch(x, cur.walker)
        if not w or w:IsDead() then
            cur.walker = nil
            walker()
            return
        end
        local moved = flat(x:GetX(), x:GetY(), lx, ly)
        lx, ly = x:GetX(), x:GetY()
        if moved > 12 then
            F.dismiss(SUM[key(w)])
            cur.walker = nil
            walker()
            return
        end
        pcall(function() w:MoveTo(1, x:GetX(), x:GetY(), x:GetZ(), false) end)
        if w:GetDistance(x) <= 2.5 and now() >= cur.cd then
            cur.cd = now() + 3000
            F.hurt(x, math.max(1, math.floor(cur.amt * 1.5)))
            tell(x, "The unseen walker strikes.")
        end
    end)
end, function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("follower_shepherd", u, ms, "w8_mark_follower")
    st.amt, st.s = amt, s
    if not C.E.wisp then
        return
    end
    local x, y, z = F.far_point(u, 2, 4)
    local w = F.spawn(u, C.E.wisp, x, y, z, ms, { ally = true, follow = u, st = st, kind = "shepherd" })
    if w then
        st.guard = w:GetGUID()
        GUARD[key(u)] = { guid = w:GetGUID(), until_ = st.until_ }
        st.on_end = function(x2)
            GUARD[key(x2)] = nil
        end
    end
end)

-- K2 Highway Hunter ------------------------------------------------------------------------------------
-- A phantom at a fixed run speed that drains the bearer while touching. Ward: it chases whoever last
-- hit the bearer instead.
def("highway_hunter", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("hunter", u, ms, "w8_mark_hunter")
    st.amt, st.s = amt, s
    if not C.E.wolf or not F.hostile_ok(u) then
        return
    end
    local x, y, z = F.far_point(u, 14, 18)
    local h = F.spawn(u, C.E.wolf, x, y, z, ms,
        { ally = false, target = u, st = st, kind = "hunter", speed = 1.15 })
    st.pet = h and h:GetGUID() or nil
    st.cd = 0
    every(u, "hunter", 1000, function(x2, cur)
        local h2 = cur.pet and fetch(x2, cur.pet)
        if not h2 or h2:IsDead() then
            return false
        end
        pcall(function() h2:MoveTo(1, x2:GetX(), x2:GetY(), x2:GetZ(), false) end)
        if h2:GetDistance(x2) <= 3 and now() >= cur.cd then
            cur.cd = now() + 1500
            F.hurt(x2, math.max(1, math.floor(cur.amt * 0.35)))
        end
    end)
end, function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("hunter_ward", u, ms, "w8_mark_hunter")
    st.amt, st.s = amt, s
    if not C.E.wolf then
        return
    end
    local x, y, z = F.far_point(u, 3, 5)
    local h = F.spawn(u, C.E.wolf, x, y, z, ms, { ally = true, follow = u, st = st, kind = "hunter_ward" })
    st.pet = h and h:GetGUID() or nil
    every(u, "hunter_ward", 1000, function(x2, cur)
        local h2 = cur.pet and fetch(x2, cur.pet)
        if not h2 or h2:IsDead() then
            return false
        end
        local last = cur.last
        if last and now() - last.t < 10000 then
            local t = fetch(x2, last.guid)
            if t and not t:IsDead() then
                if h2:GetVictim() ~= t then
                    pcall(function() h2:AttackStart(t) end)
                end
                return
            end
        end
        if h2:GetVictim() then
            pcall(function() h2:AttackStop() end)
        end
        pcall(function() h2:MoveFollow(x2, 2, 0) end)
    end)
end)

-- K3 Lingering Watcher ---------------------------------------------------------------------------------
-- Standing still for 8 s inside one small spot calls a slow, unkillable ghost.
def("lingering_watcher", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("watcher", u, ms, "w8_mark_watcher")
    st.amt, st.s = amt, s
    local lx, ly = u:GetX(), u:GetY()
    local still = 0
    every(u, "watcher", 1000, function(x, cur)
        local moved = flat(x:GetX(), x:GetY(), lx, ly)
        lx, ly = x:GetX(), x:GetY()
        if moved < 1.5 then
            still = still + 1
        else
            still = 0
        end
        if still >= 8 and not cur.ghost and C.E.wisp and F.hostile_ok(x) then
            local gx, gy, gz = F.far_point(x, 8, 12)
            local rest = math.max(5000, cur.until_ - now())
            local g = F.spawn(x, C.E.wisp, gx, gy, gz, rest,
                { ally = false, target = x, st = cur, kind = "watcher", speed = 0.7 })
            if g then
                cur.ghost = g:GetGUID()
                E.cast(g, "w8_immune_all", 0, rest)
                tell(x, "A watcher that waited with you stands up.")
            end
        end
    end)
end)

-- K4 Hound Howl ----------------------------------------------------------------------------------------
-- Every 6 s one or two hounds, at most three alive. Ward: the hounds are packmates and follow.
def("hound_howl", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("howl", u, ms, "w8_mark_howl")
    st.amt, st.s = amt, s
    every(u, "howl", 6000, function(x, cur)
        if not C.E.wisp or not F.hostile_ok(x) then
            return
        end
        local live = 0
        for _, g in ipairs(cur.summons or {}) do
            local c = fetch(x, g)
            if c and not c:IsDead() then
                live = live + 1
            end
        end
        if live >= 3 then
            return
        end
        for _ = 1, math.random(1, 2) do
            local hx, hy, hz = F.far_point(x, 5, 9)
            F.spawn(x, C.E.wisp, hx, hy, hz, 12000, { ally = false, target = x, st = cur, kind = "howl" })
        end
    end)
end, function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("howl_ward", u, ms, "w8_mark_howl")
    st.s = s
    every(u, "howl_ward", 6000, function(x, cur)
        if not C.E.wisp then
            return
        end
        local hx, hy, hz = F.far_point(x, 4, 7)
        F.spawn(x, C.E.wisp, hx, hy, hz, 10000, { ally = true, follow = x, st = cur, kind = "howl_ward" })
    end)
end)

-- K5 Glimmer -------------------------------------------------------------------------------------------
-- Spell power and crit up; hunters every 10 s. Ward: the hunters spawn but wander, having lost the trail.
def("glimmer", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("glimmer", u, ms, "w8_mark_glimmer")
    st.amt, st.s = amt, s
    E.cast(u, "w8_spell_power", s * u:GetLevel() * 0.3 + u:GetLevel(), ms)
    E.cast(u, "w8_spell_crit", E.pct(s, 1, 10), ms)
    every(u, "glimmer", 10000, function(x, cur)
        if not C.E.wisp or not F.hostile_ok(x) then
            return
        end
        local hx, hy, hz = F.far_point(x, 12, 16)
        F.spawn(x, C.E.wisp, hx, hy, hz, 12000, { ally = false, target = x, st = cur, kind = "glimmer" })
    end)
end, function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("glimmer_ward", u, ms, "w8_mark_glimmer")
    st.s = s
    E.cast(u, "w8_spell_power", s * u:GetLevel() * 0.3 + u:GetLevel(), ms)
    E.cast(u, "w8_spell_crit", E.pct(s, 1, 10), ms)
    every(u, "glimmer_ward", 10000, function(x, cur)
        if not C.E.wisp then
            return
        end
        local hx, hy, hz = F.far_point(x, 12, 16)
        local h = F.spawn(x, C.E.wisp, hx, hy, hz, 12000, { ally = false, st = cur, kind = "glimmer_ward" })
        if h then
            pcall(function() h:MoveRandom(8) end)
        end
    end)
end)

-- K6 Kinslayer's Pursuit --------------------------------------------------------------------------------
-- A kill of the bearer's own side calls three pursuers and raises the damage the bearer takes.
def("kinslayers_pursuit", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("kinslayer", u, ms, "w8_mark_kinslayer")
    st.s = s
    st.amt, st.count = amt, 0
    st.on_end = function(x)
        if x then
            x:RemoveAura(sid("w8_dmg_taken"))
        end
    end
end, function(u, s, amt, d)
    begin("kinslayer_ward", u, span(d, C.LIFE_CAP), "w8_mark_kinslayer")
end)

function F.pursuers(u, st, killed)
    if not C.E.wolf or not F.hostile_ok(u) then
        return
    end
    st.count = math.min(3, (st.count or 0) + 1)
    E.cast(u, "w8_dmg_taken", math.min(15, st.count * 5), math.max(1000, st.until_ - now()))
    for _ = 1, 3 do
        local x, y, z = F.far_point(u, 8, 12)
        F.spawn(u, C.E.wolf, x, y, z, 12000, { ally = false, target = u, st = st, kind = "pursuer" })
    end
    tell(u, "Kin-killing calls pursuers: " .. killed:GetName() .. " is not forgotten.")
end

-- K7 Scream Made Flesh ----------------------------------------------------------------------------------
-- A shade with the display of the creature type that last killed the bearer. Ward: bonus damage against
-- that type.
def("scream_made_flesh", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("scream", u, ms, "w8_mark_scream")
    st.amt, st.s = amt, s
    local k = L.killer[key(u)]
    if not k or now() - k.t > 600000 or not C.E.wisp or not F.hostile_ok(u) then
        tell(u, "No death clings to you yet.")
        return
    end
    local x, y, z = F.far_point(u, 8, 12)
    local sh = F.spawn(u, C.E.wisp, x, y, z, ms, { ally = false, target = u, st = st, kind = "scream" })
    if sh then
        if k.display then
            pcall(function() sh:SetDisplayId(k.display) end)
        end
        st.shade = sh:GetGUID()
        tell(u, "A shade of what killed you comes for you.")
    end
end, function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("scream_ward", u, ms, "w8_mark_scream")
    local k = L.killer[key(u)]
    st.type = k and k.type or nil
    st.s = s
end)

-- K8 Haunting Guilt -------------------------------------------------------------------------------------
-- Up to three of the bearer's recent kills rise as hostile copies. Ward: two copies follow and soak hits.
def("haunting_guilt", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("guilt", u, ms, "w8_mark_guilt")
    st.amt, st.s = amt, s
    if not F.hostile_ok(u) then
        tell(u, "Nothing rises here.")
        return
    end
    local kills = L.kills[key(u)] or {}
    local n = 0
    for i = #kills, 1, -1 do
        local e = kills[i]
        if n >= 3 then
            break
        end
        if now() - e.t < 300000 and F.copy_ok(e.entry) then
            local x, y, z = F.far_point(u, 6, 12)
            F.spawn(u, e.entry, x, y, z, 15000,
                { ally = false, target = u, st = st, kind = "guilt", level = e.level })
            n = n + 1
        end
    end
    if n == 0 then
        tell(u, "No recent kill answers the guilt.")
    end
end, function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("guilt_ward", u, ms, "w8_mark_guilt")
    st.amt, st.s = amt, s
    st.wall = {}
    if not C.E.wisp then
        return
    end
    for _ = 1, 2 do
        local x, y, z = F.far_point(u, 3, 6)
        local w = F.spawn(u, C.E.wisp, x, y, z, ms, { ally = true, follow = u, st = st, kind = "guilt_ward" })
        if w then
            table.insert(st.wall, w:GetGUID())
        end
    end
end)

-- K11 Lake Follower -------------------------------------------------------------------------------------
-- A watery double drains while touching; any water ends it (running water cannot be told from still).
def("lake_follower", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("lake", u, ms, "w8_mark_lake")
    st.amt, st.s = amt, s
    if not C.E.water or not F.hostile_ok(u) then
        return
    end
    local x, y, z = F.far_point(u, 8, 12)
    local w = F.spawn(u, C.E.water, x, y, z, ms, { ally = false, target = u, st = st, kind = "lake" })
    st.pet = w and w:GetGUID() or nil
    st.cd = 0
    every(u, "lake", 1000, function(x2, cur)
        if x2:IsUnderWater() or (is_player(x2) and x2:IsInWater()) then
            tell(x2, "Water washes the follower away.")
            F.dismiss_state(cur)
            finish("lake", key(x2), x2, "water")
            return false
        end
        local w2 = cur.pet and fetch(x2, cur.pet)
        if not w2 or w2:IsDead() then
            return false
        end
        pcall(function() w2:MoveTo(1, x2:GetX(), x2:GetY(), x2:GetZ(), false) end)
        if w2:GetDistance(x2) <= 3 and now() >= cur.cd then
            cur.cd = now() + 2000
            F.hurt(x2, math.max(1, math.floor(cur.amt * 0.3)))
        end
    end)
end)

-- K12 Okuri-inu -----------------------------------------------------------------------------------------
-- A dog follows and guards; a stumble (stun, root or a fall) turns it on its owner for 5 s.
def("okuri_inu", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("okuri", u, ms, "w8_mark_okuri")
    st.amt, st.s = amt, s
    st.turn = 0
    if not C.E.wolf then
        return
    end
    local x, y, z = F.far_point(u, 2, 4)
    local w = F.spawn(u, C.E.wolf, x, y, z, ms, { ally = true, follow = u, st = st, kind = "okuri" })
    st.pet = w and w:GetGUID() or nil
    every(u, "okuri", 1000, function(x2, cur)
        local dog = cur.pet and fetch(x2, cur.pet)
        if not dog or dog:IsDead() then
            return false
        end
        local stumble = (is_player(x2) and x2:IsFalling()) or x2:HasAura(sid("w8_stun"))
            or x2:HasAura(sid("w8_root")) or x2:HasUnitState(8) or x2:HasUnitState(1024)
        if stumble and now() >= cur.turn then
            cur.turn = now() + 5000
            local s = SUM[key(dog)]
            if s then
                s.hold = true
            end
            pcall(function()
                dog:SetFaction(C.MONSTER)
                dog:AttackStart(x2)
            end)
            tell(x2, "You stumble and the dog turns on you.")
        elseif cur.turn > 0 and now() > cur.turn then
            cur.turn = 0
            local s = SUM[key(dog)]
            if s then
                s.hold = false
            end
            pcall(function()
                dog:AttackStop()
                dog:SetFaction(x2:GetFaction())
                dog:MoveFollow(x2, 2, 0)
            end)
        end
    end)
end)

-- K13 Nahual Bond ---------------------------------------------------------------------------------------
-- A spirit animal follows; a stock split-damage aura (caster: the animal) takes half the bearer's hits.
-- Its death is felt at once.
def("nahual_bond", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("nahual", u, ms, "w8_mark_nahual")
    st.amt, st.s = amt, s
    if not C.E.spirit then
        return
    end
    local x, y, z = F.far_point(u, 2, 4)
    local w = F.spawn(u, C.E.spirit, x, y, z, ms, { ally = true, follow = u, st = st, kind = "nahual" })
    if w then
        st.pet = w:GetGUID()
        st.max = w:GetMaxHealth()
        F.cast_on(w, u, "w8_split", 50, ms)
    end
    every(u, "nahual", 1000, function(x2, cur)
        local pet = cur.pet and fetch(x2, cur.pet)
        if pet and not pet:IsDead() then
            return
        end
        if cur.pet and not cur.pain then
            cur.pain = true
            F.hurt(x2, math.max(1, math.floor((cur.max or 0) * 0.5)))
            tell(x2, "The spirit animal dies and its pain is yours.")
        end
        return false
    end)
end)

-- K14 Tsukumogami ---------------------------------------------------------------------------------------
-- The bearer fights unarmed while a weapon-spirit follows and strikes what the bearer fights.
def("tsukumogami", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("tsuku", u, ms, "w8_mark_tsuku")
    st.amt, st.s = amt, s
    -- Fights unarmed, but a bound: this effect can also land on a foe from a harmful splash.
    E.cast(u, "w8_disarm", 0, math.min(ms, 30000))
    if not C.E.wisp then
        return
    end
    local x, y, z = F.far_point(u, 2, 4)
    local w = F.spawn(u, C.E.wisp, x, y, z, ms, { ally = true, follow = u, st = st, kind = "tsuku" })
    st.pet = w and w:GetGUID() or nil
end)

-- K27 Fusion --------------------------------------------------------------------------------------------
-- Creature-only: the nearest other copyable creature within 8 yd lends its health; the body grows.
def("fusion", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    if not is_creature(u) then
        tell(u, "Only creatures fuse.")
        return
    end
    local st = begin("fusion", u, ms, "w8_mark_fusion")
    st.amt, st.s = amt, s
    local best
    for _, v in ipairs(u:GetCreaturesInRange(8, 0, 0, 1) or {}) do
        if v ~= u and not is_boss(v) and not v:GetOwner() and F.copy_ok(v:GetEntry()) then
            best = v
            break
        end
    end
    if not best then
        return
    end
    E.cast(u, "w8_max_health", math.floor(best:GetMaxHealth() * 0.5), ms)
    E.cast(u, "w8_scale", 50, ms)
    E.cast(u, "w8_dmg_done", 25, ms)
    tell(u, "Two bodies fuse into one.")
end)

-- K30 Gum Doll ------------------------------------------------------------------------------------------
-- A small sticky doll taunts nearby creatures; each strike on it adds a limb: slow, root, disarm.
def("gum_doll", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("doll", u, ms, "w8_mark_doll")
    st.amt, st.s = amt, s
    if not C.E.critter or not F.hostile_ok(u) then
        return
    end
    local x, y, z = u:GetRelativePoint(2, math.random() * 2 * math.pi)
    local doll = F.spawn(u, C.E.critter, x, y, z, ms, { ally = false, st = st, kind = "doll", scale = 0.5 })
    if doll then
        st.doll = doll:GetGUID()
        DOLL[key(doll)] = { st = st, stacks = {} }
        st.on_end = function()
            DOLL[tostring(st.doll)] = nil
        end
        every(u, "doll", 2000, function(x2, cur)
            local d2 = cur.doll and fetch(x2, cur.doll)
            if not d2 or d2:IsDead() then
                return false
            end
            for _, v in ipairs(x2:GetUnfriendlyUnitsInRange(8) or {}) do
                if is_creature(v) and not is_boss(v) and v:GetOwner() == nil then
                    F.cast_on(d2, v, "w8_taunt", 0, 2500)
                end
            end
        end)
    end
end, function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    begin("doll_ward", u, ms, "w8_mark_doll")
    E.cast(u, "immune_root", 0, ms)
    E.cast(u, "immune_snare", 0, ms)
end)

-- K32 Mimic Shell ---------------------------------------------------------------------------------------
-- The bearer hides under stealth and root; a decoy (a chest-like creature if the world has one) stands
-- where it is, and a strike on the decoy bites and roots the attacker.
def("mimic_shell", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("mimic", u, ms, "w8_mark_mimic")
    st.amt, st.s = amt, s
    E.cast(u, "w8_stealth", 0, ms)
    -- Rooted only while settling into cover: a control never lasts as long as the effect.
    E.cast(u, "w8_root", 0, math.min(ms, 8000))
    local look = C.E.chest or C.E.critter
    if not look or not F.hostile_ok(u) then
        return
    end
    local decoy = F.spawn(u, look, u:GetX(), u:GetY(), u:GetZ(), ms,
        { ally = false, st = st, kind = "mimic" })
    if decoy then
        st.decoy = decoy:GetGUID()
        DECOY[key(decoy)] = st
        st.on_end = function()
            DECOY[tostring(st.decoy)] = nil
        end
    end
end)

-- K33 Tethered Ghost ------------------------------------------------------------------------------------
-- A ghost follows and scouts ahead; every 6 s it takes a hostile spell aimed at the bearer (magnet aura).
def("tethered_ghost", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("ghost", u, ms, "w8_mark_ghost")
    st.amt, st.s = amt, s
    if not C.E.wisp then
        return
    end
    local x, y, z = F.far_point(u, 2, 4)
    local w = F.spawn(u, C.E.wisp, x, y, z, ms, { ally = true, follow = u, st = st, kind = "ghost" })
    st.pet = w and w:GetGUID() or nil
    st.next = now() + 6000
    every(u, "ghost", 3000, function(x2, cur)
        local g = cur.pet and fetch(x2, cur.pet)
        if not g or g:IsDead() then
            return false
        end
        if now() >= cur.next then
            cur.next = now() + 6000
            F.cast_on(g, x2, "w8_magnet", 0, 6000)
        end
        local a = x2:GetO()
        local sx, sy = x2:GetX() + math.cos(a) * 10, x2:GetY() + math.sin(a) * 10
        pcall(function() g:MoveTo(1, sx, sy, x2:GetZ(), true) end)
        later(g, 1500, function(c2)
            local o = fetch(c2, x2:GetGUID())
            if o then
                pcall(function() c2:MoveFollow(o, 2, 0) end)
            end
        end)
    end)
end)

-- K34 Phone Demon ---------------------------------------------------------------------------------------
-- A blade spirit guards the bearer; a blow on the bearer gives it to the striker.
function F.phone_start(u, s, amt, ms, marker)
    local st = begin("phone", u, ms, marker or "w8_mark_phone")
    st.amt, st.s = amt, s
    st.holder = key(u)
    if not C.E.wisp then
        return st
    end
    local x, y, z = F.far_point(u, 2, 4)
    local w = F.spawn(u, C.E.wisp, x, y, z, ms, { ally = true, follow = u, st = st, kind = "phone" })
    st.pet = w and w:GetGUID() or nil
    every(u, "phone", 2000, function(x2, cur)
        local g = cur.pet and fetch(x2, cur.pet)
        if not g or g:IsDead() then
            return false
        end
        if key(x2) ~= cur.holder then
            return false
        end
        local v = x2:GetVictim()
        if v and not v:IsDead() and F.foe_of(x2, v) then
            pcall(function() g:AttackStart(v) end)
        end
    end)
    return st
end

def("phone_demon", function(u, s, amt, d)
    F.phone_start(u, s, amt, span(d, C.LIFE_CAP))
end)

function F.phone_steal(u, aguid)
    local st = active("phone", key(u))
    if not st then
        return
    end
    local ms = math.max(2000, st.until_ - now())
    local s, amt = st.s, st.amt
    local a = fetch(u, aguid)
    if not a or a:IsDead() then
        return
    end
    finish("phone", key(u), u, "stolen")
    F.phone_start(a, s, amt, ms)
    tell(u, "The blade spirit leaves you for whoever struck you.")
    tell(a, "The blade spirit now answers your hand.")
end

-- K35 Ritual Echo ---------------------------------------------------------------------------------------
-- A creature slain near the bearer rises for 5 s and strikes the nearest foe of its killer.
function F.ritual_echo(killer, killed, st)
    if not is_creature(killed) or not F.copy_ok(killed:GetEntry()) or not F.hostile_ok(killer) then
        return
    end
    if killer:GetDistance(killed) > 40 then
        return
    end
    local e = F.spawn(killer, killed:GetEntry(), killed:GetX(), killed:GetY(), killed:GetZ(), 5000,
        { ally = false, st = st, kind = "echo", display = killed:GetDisplayId(), level = killed:GetLevel() })
    if not e then
        return
    end
    local best, bd
    for _, v in ipairs(e:GetUnfriendlyUnitsInRange(10) or {}) do
        if not is_trigger(v) and F.foe_of(killer, v) then
            local d2 = e:GetDistance(v)
            if not bd or d2 < bd then
                best, bd = v, d2
            end
        end
    end
    if best then
        local tguid = best:GetGUID()
        later(e, 300, function(c)
            local t = fetch(c, tguid)
            if t and not t:IsDead() then
                pcall(function() c:AttackStart(t) end)
            end
        end)
    end
    tell(killer, killed:GetName() .. " echoes what it last did.")
end

def("ritual_echo", function(u, s, amt, d)
    local st = begin("ritual", u, span(d, C.LIFE_CAP), "w8_mark_ritual")
    st.amt, st.s = amt, s
end, function(u, s, amt, d)
    begin("ritual_ward", u, span(d, C.LIFE_CAP), "w8_mark_ritual")
end)

-- K36 Echo in the Well ----------------------------------------------------------------------------------
-- A creature the bearer kills returns as an ally echo bound to where it fell.
function F.well_echo(killer, killed, st)
    if not is_creature(killed) or not F.copy_ok(killed:GetEntry()) then
        return
    end
    local e = F.spawn(killer, killed:GetEntry(), killed:GetX(), killed:GetY(), killed:GetZ(), 20000,
        { ally = true, follow = killer, st = st, kind = "well" })
    if e then
        WELL[key(e)] = { x = e:GetX(), y = e:GetY(), z = e:GetZ() }
        tell(killer, killed:GetName() .. " returns as an echo bound to this place.")
    end
end

def("echo_in_the_well", function(u, s, amt, d)
    local st = begin("well", u, span(d, C.LIFE_CAP), "w8_mark_well")
    st.amt, st.s = amt, s
end, function(u, s, amt, d)
    begin("well_ward", u, span(d, C.LIFE_CAP), "w8_mark_well")
end)

-- K37 Arise Chances -------------------------------------------------------------------------------------
-- Three rolls per kill (50, 25, 12 percent) for a shadow servant of the dead creature.
function F.arise(killer, killed, st)
    if not is_creature(killed) or not F.copy_ok(killed:GetEntry()) then
        return
    end
    for _, odds in ipairs({ 0.5, 0.25, 0.12 }) do
        if math.random() < odds then
            local e = F.spawn(killer, killed:GetEntry(), killed:GetX(), killed:GetY(), killed:GetZ(), 20000,
                { ally = true, follow = killer, st = st, kind = "arise", scale = 0.8 })
            if e then
                tell(killer, killed:GetName() .. " rises as a shadow servant.")
            end
            return
        end
    end
end

def("arise_chances", function(u, s, amt, d)
    begin("arise", u, span(d, C.LIFE_CAP), "w8_mark_arise").s = s
end, function(u, s, amt, d)
    begin("arise_ward", u, span(d, C.LIFE_CAP), "w8_mark_arise")
end)

-- K38 Laborer's Mask ------------------------------------------------------------------------------------
-- A masked helper follows and opens doors near the bearer (doors only: a chest's loot is never touched).
def("laborers_mask", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("laborer", u, ms, "w8_mark_laborer")
    st.amt, st.s = amt, s
    st.cd = {}
    if not C.E.humanoid then
        return
    end
    local x, y, z = F.far_point(u, 2, 4)
    local w = F.spawn(u, C.E.humanoid, x, y, z, ms, { ally = true, follow = u, st = st, kind = "laborer" })
    st.pet = w and w:GetGUID() or nil
    every(u, "laborer", 5000, function(x2, cur)
        local c = cur.pet and fetch(x2, cur.pet)
        if not c or c:IsDead() then
            return false
        end
        for _, go in ipairs(x2:GetGameObjectsInRange(15, 0, 0) or {}) do
            local e = go:GetEntry()
            local isdoor = L.door[e]
            if isdoor == nil then
                local q = WorldDBQuery("SELECT type FROM gameobject_template WHERE entry = " .. e)
                isdoor = q ~= nil and q:GetUInt32(0) == 0
                L.door[e] = isdoor
            end
            if isdoor then
                local last = cur.cd[e] or 0
                if now() - last > 8000 then
                    cur.cd[e] = now()
                    pcall(function() go:UseDoorOrButton(0) end)
                    break
                end
            end
        end
    end)
end)

-- K39 Moulage Return ------------------------------------------------------------------------------------
-- Up to three corpses near the bearer rise as hollow copies that walk home and slow whoever comes close.
def("moulage_return", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("moulage", u, ms, "w8_mark_moulage")
    st.amt, st.s = amt, s
    st.used = {}
    if not F.hostile_ok(u) then
        return
    end
    every(u, "moulage", 5000, function(x, cur)
        if not F.hostile_ok(x) then
            return
        end
        local n = 0
        for _, c in ipairs(x:GetCreaturesInRange(10, 0, 0, 2) or {}) do
            if n >= 3 then
                break
            end
            local ck = key(c)
            if not cur.used[ck] and F.copy_ok(c:GetEntry()) then
                cur.used[ck] = now()
                local m = F.spawn(x, c:GetEntry(), c:GetX(), c:GetY(), c:GetZ(), 8000,
                    { ally = false, st = cur, kind = "moulage", level = c:GetLevel() })
                if m then
                    if c:GetDisplayId() then
                        pcall(function() m:SetDisplayId(c:GetDisplayId()) end)
                    end
                    local hx, hy, hz = c:GetHomePosition()
                    if type(hx) == "number" then
                        pcall(function() m:MoveTo(1, hx, hy, hz, false) end)
                    end
                    MOULAGE[key(m)] = { x = c:GetX(), y = c:GetY() }
                    n = n + 1
                end
            end
        end
    end)
end)

-- K45 Brood Host ----------------------------------------------------------------------------------------
-- Corpses near the bearer split open into small allied spiders (the corpse is left lootable).
def("brood_host", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("brood", u, ms, "w8_mark_brood")
    st.amt, st.s = amt, s
    st.used = {}
    every(u, "brood", 5000, function(x, cur)
        local n = 0
        for _, c in ipairs(x:GetCreaturesInRange(8, 0, 0, 2) or {}) do
            if n >= 3 then
                break
            end
            local ck = key(c)
            if not cur.used[ck] and F.copy_ok(c:GetEntry()) then
                cur.used[ck] = now()
                if C.E.spider then
                    for _ = 1, 2 do
                        local sx, sy, sz = F.far_point(c, 1, 2)
                        F.spawn(x, C.E.spider, sx, sy, sz, 12000,
                            { ally = true, follow = x, st = cur, kind = "brood" })
                    end
                    n = n + 1
                end
            end
        end
    end)
end)

-- K46 Parasite Brood ------------------------------------------------------------------------------------
-- Thick hide and a spit; when it runs out, larvae burst out (hostile, or loyal under the ward).
function F.parasite_start(u, s, amt, d, ally)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("parasite", u, ms, "w8_mark_parasite")
    st.amt, st.s = amt, s
    E.cast(u, "w8_armor", s * u:GetLevel() * 6, ms)
    every(u, "parasite", 4000, function(x, cur)
        local v = x:GetVictim()
        if v and not v:IsDead() and F.foe_of(x, v) then
            E.cast(v, "nuke_nature", math.max(1, math.floor(cur.amt * 0.4)))
        end
    end)
    st.on_end = function(x, cur, why)
        if why ~= "end" or not C.E.spider or (not ally and not F.hostile_ok(x)) then
            return
        end
        for _ = 1, 2 do
            local lx, ly, lz = F.far_point(x, 2, 4)
            F.spawn(x, C.E.spider, lx, ly, lz, 12000,
                { ally = ally, follow = ally and x or nil, target = ally and nil or x, kind = "parasite", s = cur.s })
        end
        tell(x, ally and "Loyal larvae hatch around you." or "Larvae burst out of you.")
    end
end

def("parasite_brood", function(u, s, amt, d)
    F.parasite_start(u, s, amt, d, false)
end, function(u, s, amt, d)
    F.parasite_start(u, s, amt, d, true)
end)

-- K47 Thornbloom ----------------------------------------------------------------------------------------
-- Every 4 s a grasping plant rises beside a foe of the bearer (at most 3) and fights it.
def("thornbloom", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("thorn", u, ms, "w8_mark_thorn")
    st.amt, st.s = amt, s
    every(u, "thorn", 4000, function(x, cur)
        if not C.E.lasher then
            return
        end
        local live = 0
        for _, g in ipairs(cur.summons or {}) do
            local c = fetch(x, g)
            if c and not c:IsDead() then
                live = live + 1
            end
        end
        if live >= 3 then
            return
        end
        for _, v in ipairs(x:GetUnfriendlyUnitsInRange(12) or {}) do
            if not is_boss(v) and (is_creature(v) or F.pvp_ok(x, v)) then
                local px, py, pz = v:GetRelativePoint(1, math.random() * 2 * math.pi)
                F.spawn(x, C.E.lasher, px, py, pz, 12000,
                    { ally = true, st = cur, kind = "thorn", target = v, fixed = true })
                break
            end
        end
    end)
end)

-- K48 Leaking Nightmare ---------------------------------------------------------------------------------
-- Sitting or resting leaks hostile phantoms out of the bearer, at most once every 12 s.
def("leaking_nightmare", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("nightmare", u, ms, "w8_mark_nightmare")
    st.amt, st.s = amt, s
    st.cd = 0
    every(u, "nightmare", 2000, function(x, cur)
        if now() < cur.cd then
            return
        end
        local crouch = C.CROUCH[x:GetStandState()] == true or (is_player(x) and x:IsRested())
        if crouch and C.E.wisp and F.hostile_ok(x) then
            cur.cd = now() + 12000
            for _ = 1, 2 do
                local nx, ny, nz = F.far_point(x, 3, 6)
                F.spawn(x, C.E.wisp, nx, ny, nz, 12000,
                    { ally = false, target = x, st = cur, kind = "nightmare" })
            end
            tell(x, "Your nightmares leak out.")
        end
    end)
end)

-- K49 Naming Bond ---------------------------------------------------------------------------------------
-- Say "I name you <name>" with a creature targeted within 10 yd: it grows and hits harder, the namer is
-- drained, and its death stuns the namer.
function F.name_creature(p, name)
    local st = active("naming", key(p))
    if not st then
        return
    end
    if st.named then
        tell(p, "You have already named a creature.")
        return
    end
    local c = p:GetSelection()
    if not c or not is_creature(c) or p:GetDistance(c) > 10 then
        tell(p, "Target a creature within 10 yards and name it.")
        return
    end
    if is_boss(c) or c:GetOwner() ~= nil or not F.copy_ok(c:GetEntry()) then
        tell(p, "That creature cannot be named.")
        return
    end
    local rest = math.max(2000, st.until_ - now())
    st.named = c:GetGUID()
    st.named_key = key(c)
    E.cast(c, "w8_scale", 50, rest)
    E.cast(c, "w8_dmg_done", 20, rest)
    E.cast(c, "w8_max_health", math.floor(c:GetMaxHealth() * 0.2), rest)
    E.cast(c, "w8_mark_naming", 0, rest)
    E.cast(p, "w8_stats", -10, rest)
    F.hurt(p, math.max(1, math.floor(st.amt * 0.3)))
    tell(p, "You name " .. c:GetName() .. ". It grows and you feel drained.")
end

def("naming_bond", function(u, s, amt, d)
    local st = begin("naming", u, span(d, C.LIFE_CAP), "w8_mark_naming")
    st.amt, st.s = amt, s
    tell(u, "Say 'I name you <name>' while targeting a creature to bind it.")
end)

-- K50 Sealed Flask --------------------------------------------------------------------------------------
-- The pet or summoned creature is sealed in place for the duration; when it ends a copy fights for the
-- brewer for 10 s.
def("sealed_flask", function(u, s, amt, d, brew)
    local ms = span(d, C.LIFE_CAP)
    local sealed
    if is_player(u) then
        sealed = u:GetPet()
    elseif is_creature(u) and u:GetOwner() ~= nil then
        sealed = u
    end
    if not sealed or sealed:IsDead() then
        tell(u, "No summoned creature or pet to seal.")
        return
    end
    local st = begin("flask", u, ms, "w8_mark_flask")
    st.amt, st.s = amt, s
    st.sealed = sealed:GetGUID()
    st.entry = sealed:GetEntry()
    st.by = F.by(brew)
    E.cast(sealed, "w8_unattackable", 0, ms)
    E.cast(sealed, "w8_pacify", 0, ms)
    E.cast(sealed, "w8_silence", 0, ms)
    E.cast(sealed, "w8_root", 0, ms)
    E.cast(sealed, "w8_invis", 0, ms)
    tell(u, "Your summon is sealed in a flask.")
    st.on_end = function(x, cur, why)
        if why ~= "end" then
            return
        end
        local c = cur.sealed and fetch(x, cur.sealed)
        local bx, by, bz = x:GetX(), x:GetY(), x:GetZ()
        if c then
            bx, by, bz = c:GetX(), c:GetY(), c:GetZ()
        end
        local brewer = cur.by and fetch(x, cur.by) or x
        if not brewer then
            return
        end
        local copy = F.spawn(brewer, cur.entry, bx, by, bz, 10000,
            { ally = true, follow = brewer, kind = "flask", target = brewer:GetVictim(), s = cur.s })
        if copy then
            tell(brewer, "The flask is uncorked and what was inside fights for you.")
        end
    end
end, function(u, s, amt, d)
    begin("flask_ward", u, span(d, C.LIFE_CAP), "w8_mark_flask")
end)

-- K51 Chattering Ancients -------------------------------------------------------------------------------
-- Passive power, whispered warnings, a strike now and then, and arguments that break the bearer's cast.
def("chattering_ancients", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("ancients", u, ms, "w8_mark_ancients")
    st.amt, st.s = amt, s
    E.cast(u, "w8_spell_power", s * u:GetLevel() * 0.2, ms)
    E.cast(u, "w8_spell_crit", E.pct(s, 1, 10), ms)
    st.next_cast, st.next_whisper, st.next_argue = now() + 8000, now() + 20000, now() + 15000
    every(u, "ancients", 1000, function(x, cur)
        local t = now()
        if t >= cur.next_cast then
            cur.next_cast = t + 8000
            local v = x:GetVictim()
            if v and not v:IsDead() and F.foe_of(x, v) then
                E.cast(v, "nuke_shadow", math.max(1, math.floor(cur.amt * 0.5)))
            end
        end
        if t >= cur.next_whisper then
            cur.next_whisper = t + 20000
            tell(x, C.WHISPERS[math.random(1, #C.WHISPERS)])
        end
        if t >= cur.next_argue then
            cur.next_argue = t + 15000
            if x:IsCasting() and math.random() < 0.25 then
                pcall(function() x:InterruptSpell(1) end)
                tell(x, "The voices argue and your spell breaks.")
            end
        end
    end)
end)

-- K52 Inner Voice ---------------------------------------------------------------------------------------
-- Facts about the surroundings, whispered every 15 s; some are lies (the ward's are always lies).
function F.voice_line(u, lie)
    local facts = {}
    local foe, dist = nil, nil
    for _, v in ipairs(u:GetUnfriendlyUnitsInRange(30) or {}) do
        if not v:IsDead() and not is_trigger(v) then
            local d2 = u:GetDistance(v)
            if not dist or d2 < dist then
                foe, dist = v, d2
            end
        end
    end
    if foe then
        table.insert(facts, { true, string.format("%s is about %d yards away", foe:GetName(), math.floor(dist + 0.5)) })
        table.insert(facts, { false, string.format("%s is right behind you", foe:GetName()) })
    end
    local caster
    for _, v in ipairs(u:GetCreaturesInRange(20, 0, 0, 1) or {}) do
        if v:IsCasting() and v:GetVictim() == u then
            caster = v
            break
        end
    end
    table.insert(facts, { caster ~= nil, caster and (caster:GetName() .. " is casting at you")
        or "Nothing is casting at you right now" })
    local hurt = u:GetHealth() < u:GetMaxHealth() * 0.5
    table.insert(facts, { hurt, hurt and "Your wounds are bleeding badly" or "Your wounds are holding" })
    if #facts == 0 then
        return nil
    end
    local f = facts[math.random(1, #facts)]
    local truth = f[1]
    if lie then
        truth = not truth
    end
    return truth and ("The voice says: " .. f[2] .. ".") or ("The voice lies: " .. f[2] .. " is false.")
end

def("inner_voice", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("voice", u, ms, "w8_mark_voice")
    st.amt, st.s = amt, s
    st.next = now() + 15000
    every(u, "voice", 1000, function(x, cur)
        if now() < cur.next then
            return
        end
        cur.next = now() + 15000
        local line = F.voice_line(x, false)
        if line then
            tell(x, line)
        end
    end)
end, function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("voice_ward", u, ms, "w8_mark_voice")
    st.amt, st.s = amt, s
    st.next = now() + 15000
    every(u, "voice_ward", 1000, function(x, cur)
        if now() < cur.next then
            return
        end
        cur.next = now() + 15000
        local line = F.voice_line(x, true)
        if line then
            tell(x, line)
        end
    end)
end)

-- K53 Mother's Hair -------------------------------------------------------------------------------------
-- Strands guard the bearer; whoever strikes it is wrapped (rooted) at most once every 3 s per attacker.
def("mothers_hair", function(u, s, amt, d)
    local ms = span(d, C.LIFE_CAP)
    local st = begin("hair", u, ms, "w8_mark_hair")
    st.amt, st.s = amt, s
    st.cd = {}
    E.cast(u, "w8_armor", s * u:GetLevel() * 3, ms)
    -- The strands, waving about the bearer for as long as they guard it (rustwrath_sfx.lua). The
    -- client holds a look ten minutes at most; a longer guard just stops waving.
    if RUSTWRATH_SFX then
        RUSTWRATH_SFX.strand("hair:" .. key(u), u, nil, "3a2416", math.min(600, ms / 1000), 7)
    end
end)

-- The damage rewrite ------------------------------------------------------------------------------------
-- One handler for every effect that redirects, soaks, answers or scales a hit (review bug 7: it exits
-- at once when nobody carries one of them).
function F.damage_live()
    if next(GUARD) ~= nil or next(DOLL) ~= nil or next(DECOY) ~= nil then
        return true
    end
    for _, name in ipairs({ "scream_ward", "guilt_ward", "phone", "hair", "hunter_ward" }) do
        local t = rawget(S, name)
        if t and next(t) ~= nil then
            return true
        end
    end
    return false
end

E.on_damage(function(a, v, amount)
    if not a or not v or not amount or amount <= 0 or not F.damage_live() then
        return
    end
    local vk, ak = key(v), key(a)
    -- K1 Shepherd: one blow is taken by the escort.
    local g = GUARD[vk]
    if g then
        local w = fetch(v, g.guid)
        if w and not w:IsDead() then
            F.hurt(w, amount)
            GUARD[vk] = nil
            local st = active("follower_shepherd", vk)
            if st then
                st.guard = nil
            end
            local s = SUM[tostring(w:GetGUID())]
            if s then
                F.dismiss(s)
            end
            return 0
        end
        GUARD[vk] = nil
    end
    -- K8 Grave Wall: a living copy soaks half of the hit.
    local gs = active("guilt_ward", vk)
    if gs and gs.wall then
        for i, guid in ipairs(gs.wall) do
            local w = fetch(v, guid)
            if w and not w:IsDead() then
                local share = math.floor(amount * 0.5)
                if share > 0 then
                    F.hurt(w, share)
                    return amount - share
                end
                break
            end
            table.remove(gs.wall, i)
            break
        end
    end
    -- K7 Faced It: bonus damage against the type that last killed the bearer.
    local fw = active("scream_ward", ak)
    if fw and fw.type and is_creature(v) and v:GetCreatureType() == fw.type then
        return math.floor(amount * (1 + 0.1 * (fw.s or 1)))
    end
    -- K30 Gum Doll: a strike on the doll adds a limb to the attacker.
    local d = DOLL[vk]
    if d and d.st and not d.st.closed then
        local n = (d.stacks[ak] or 0) + 1
        d.stacks[ak] = n
        if n == 1 then
            E.cast(a, "w8_slow", -30, 4000)
        elseif n == 2 then
            E.cast(a, "w8_root", 0, 2000)
        elseif n == 3 then
            E.cast(a, "w8_disarm", 0, 3000)
        end
        return
    end
    -- K32 Mimic Shell: a strike on the chest bites and holds the striker.
    local m = DECOY[vk]
    if m and not m.closed then
        F.hurt(a, math.max(1, math.floor((m.amt or 0) * 0.5)))
        E.cast(a, "w8_root", 0, 2000)
        tell(a, "The chest bites and holds you.")
        return
    end
    -- K34 Phone Demon: a blow on the holder steals the spirit.
    local ps = active("phone", vk)
    if ps and ps.holder == vk and ak ~= vk then
        local aguid = a:GetGUID()
        later(v, 1, function(x)
            if not x:IsDead() then
                F.phone_steal(x, aguid)
            end
        end)
    end
    -- K53 Mother's Hair: wrap the attacker.
    local hs = active("hair", vk)
    if hs then
        local last = hs.cd[ak] or 0
        if now() - last > 3000 then
            hs.cd[ak] = now()
            local aguid = a:GetGUID()
            later(a, 1, function(x)
                local cur = active("hair", vk)
                if cur and not x:IsDead() then
                    E.cast(x, "w8_root", 0, is_player(x) and 1500 or 2000)
                    -- The lash: strands from the bearer to the one they wrap, for the root's length.
                    local bearer = RUSTWRATH_SFX and cur.guid and x:GetMap() and x:GetMap():GetWorldObject(cur.guid)
                    if bearer then
                        RUSTWRATH_SFX.strand("hairlash:" .. vk .. ":" .. key(x), bearer, x, "3a2416",
                            is_player(x) and 1.5 or 2, 5)
                    end
                end
            end)
        end
    end
    -- K2 Hound for Hire: remember who hit the bearer.
    local hw = active("hunter_ward", vk)
    if hw and F.foe_of(v, a) then
        hw.last = { guid = a:GetGUID(), t = now() }
    end
end)

-- Hooks -------------------------------------------------------------------------------------------------

local function clear_loot(c)
    local ok = pcall(function()
        local loot = c:GetLoot()
        if loot then
            loot:Clear()
            loot:SetMoney(0)
        end
    end)
    return ok
end

-- Kills: a summon's loot is emptied, the bearer's recent kills and every kill-triggered effect are run.
local function on_kill(_, killer, killed)
    if not killer or not killed then
        return
    end
    if SUM[key(killed)] then
        clear_loot(killed)
        -- No corpse to skin or loot either.
        pcall(function() killed:RemoveCorpse() end)
        return
    end
    if not is_player(killer) then
        return
    end
    local kk = key(killer)
    if is_creature(killed) then
        local list = L.kills[kk]
        if not list then
            list = {}
            L.kills[kk] = list
        end
        table.insert(list, { entry = killed:GetEntry(), level = killed:GetLevel(), t = now() })
        if #list > 10 then
            table.remove(list, 1)
        end
    end
    local ok, err = pcall(function()
        local ks = active("kinslayer", kk)
        if ks and F.same_side(killer, killed) then
            F.pursuers(killer, ks, killed)
        end
        local nm = active("naming", kk)
        if nm and nm.named_key == key(killed) then
            E.cast(killer, "w8_stun", 0, 2000)
            tell(killer, "The name you gave dies with it.")
            finish("naming", kk, killer, "named died")
        end
        if is_creature(killed) then
            local rs = active("ritual", kk)
            if rs then
                F.ritual_echo(killer, killed, rs)
            end
            local ws = active("well", kk)
            if ws then
                F.well_echo(killer, killed, ws)
            end
            local as = active("arise", kk)
            if as then
                F.arise(killer, killed, as)
            end
        end
    end)
    if not ok then
        log("kill: " .. tostring(err))
    end
end
RegisterPlayerEvent(7, on_kill) -- PLAYER_EVENT_ON_KILL_CREATURE
-- PLAYER_EVENT_ON_PET_KILL passes (player, killed): the pet's kill counts as the owner's.
RegisterPlayerEvent(58, function(_, player, killed)
    if player and killed then
        on_kill(58, player, killed)
    end
end)
RegisterPlayerEvent(6, on_kill) -- PLAYER_EVENT_ON_KILL_PLAYER

-- Killed by creature (8): remember what killed the player, for Scream Made Flesh.
RegisterPlayerEvent(8, function(_, killer, killed)
    if not is_player(killed) or not killer then
        return
    end
    local ok, err = pcall(function()
        L.killer[key(killed)] = { entry = killer:GetEntry(), display = killer:GetDisplayId(),
            type = killer:GetCreatureType(), t = now() }
    end)
    if not ok then
        log("killed by: " .. tostring(err))
    end
end)

-- Creature damage marks (10 melee, 11 spell): which creatures have acted, for Ritual Echo's last action.
local function mark_action(_, attacker)
    local ritual = rawget(S, "ritual")
    if not attacker or not is_creature(attacker) or not ritual or next(ritual) == nil then
        return
    end
    L.action[key(attacker)] = now()
end
RegisterAllCreatureEvent(10, mark_action) -- ALL_CREATURE_EVENT_ON_MODIFY_MELEE_DAMAGE
RegisterAllCreatureEvent(11, mark_action) -- ALL_CREATURE_EVENT_ON_MODIFY_SPELL_DAMAGE_TAKEN

-- Chat (18): K49's naming. Never blocks or changes the line (returns nothing).
RegisterPlayerEvent(18, function(_, player, msg)
    local naming = rawget(S, "naming")
    if not player or type(msg) ~= "string" or not naming or next(naming) == nil then
        return
    end
    local name = msg:lower():match("^%s*i name you%s+(.+)$")
    if not name then
        return
    end
    local ok, err = pcall(F.name_creature, player, name)
    if not ok then
        log("naming: " .. tostring(err))
    end
end)

-- PLAYER_EVENT_ON_GIVE_XP (12): a summon gives no experience. Always returns the amount otherwise.
RegisterPlayerEvent(12, function(_, _, amount, victim)
    if not victim or next(SUM) == nil then
        return amount
    end
    local ok, summon = pcall(function()
        return SUM[key(victim)] ~= nil
    end)
    if ok and summon then
        return 0
    end
    return amount
end)

-- Ends every state of this file on a unit, dismisses its summons and strips its shapes.
function F.clean_unit(u, why)
    if not u then
        return
    end
    local k = key(u)
    local live = {}
    for eff, tbl in pairs(S) do
        if tbl[k] then
            table.insert(live, eff)
        end
    end
    for _, eff in ipairs(live) do
        finish(eff, k, u, why)
    end
    F.dismiss_owner(u)
    if is_player(u) then
        for id = C.BASE, C.LAST do
            if u:HasAura(id) then
                u:RemoveAura(id)
            end
        end
    end
end

-- Players online when the script loads: strip this block's auras. The reload sweep (only at load,
-- never at login) also despawns any leftover summon near them: every summon carries the private
-- marker, and no other creature ever does.
function F.clean_player(p, sweep)
    F.clean_unit(p, "load")
    if not sweep then
        return
    end
    local ok, err = pcall(function()
        for _, c in ipairs(p:GetCreaturesInRange(150, 0, 0, 1) or {}) do
            if is_creature(c) and c:HasAura(sid(MARK)) then
                pcall(function() c:DespawnOrUnsummon(0) end)
            end
        end
    end)
    if not ok then
        log("sweep: " .. tostring(err))
    end
end

local function on_player_death(_, _, killed)
    if killed and is_player(killed) then
        local ok, err = pcall(F.clean_unit, killed, "death")
        if not ok then
            log("death: " .. tostring(err))
        end
    end
end
RegisterPlayerEvent(8, on_player_death) -- killed by creature
RegisterPlayerEvent(6, on_player_death) -- killed by player
RegisterPlayerEvent(36, function(_, player) -- PLAYER_EVENT_ON_RESURRECT
    if player then
        local ok, err = pcall(F.clean_unit, player, "resurrect")
        if not ok then
            log("resurrect: " .. tostring(err))
        end
    end
end)

RegisterPlayerEvent(3, function(_, player) -- PLAYER_EVENT_ON_LOGIN
    if player then
        local ok, err = pcall(F.clean_player, player)
        if not ok then
            log("login: " .. tostring(err))
        end
    end
end)

RegisterPlayerEvent(4, function(_, player) -- PLAYER_EVENT_ON_LOGOUT
    if player then
        local ok, err = pcall(function()
            F.clean_unit(player, "logout")
            L.kills[key(player)] = nil
            L.tell[key(player)] = nil
        end)
        if not ok then
            log("logout: " .. tostring(err))
        end
    end
end)

-- ALE_EVENT_ON_LUA_STATE_CLOSE (16): a reload or shutdown drops these tables, so every summon goes now.
RegisterServerEvent(16, function()
    local list = {}
    for _, s in pairs(SUM) do
        table.insert(list, s)
    end
    for _, s in ipairs(list) do
        local ok, err = pcall(F.dismiss, s)
        if not ok then
            log("state close: " .. tostring(err))
        end
    end
    for _, p in ipairs(GetPlayersInWorld() or {}) do
        local ok, err = pcall(function()
            for id = C.BASE, C.LAST do
                if p:HasAura(id) then
                    p:RemoveAura(id)
                end
            end
        end)
        if not ok then
            log("state close strip: " .. tostring(err))
        end
    end
end)

-- The shared summon tick (one timer for every summon).
CreateLuaEvent(function()
    local ok, err = pcall(F.summon_tick)
    if not ok then
        log("summon tick: " .. tostring(err))
    end
end, 1000, 0)

-- Janitor: drop expired states and old ledgers every minute (Lua tables only).
CreateLuaEvent(function()
    local ok, err = pcall(function()
        local t = now()
        local old = t - 60000
        for _, tbl in pairs(S) do
            for k, st in pairs(tbl) do
                if st.closed or st.until_ < old then
                    tbl[k] = nil
                end
            end
        end
        for k, at in pairs(L.tell) do
            if t - at > 60000 then
                L.tell[k] = nil
            end
        end
        for k, at in pairs(L.action) do
            if t - at > 600000 then
                L.action[k] = nil
            end
        end
        for k, v in pairs(L.killer) do
            if t - v.t > 600000 then
                L.killer[k] = nil
            end
        end
        for k, list in pairs(L.kills) do
            for i = #list, 1, -1 do
                if t - list[i].t > 600000 then
                    table.remove(list, i)
                end
            end
            if #list == 0 then
                L.kills[k] = nil
            end
        end
        for k, g in pairs(GUARD) do
            if g.until_ < t then
                GUARD[k] = nil
            end
        end
    end)
    if not ok then
        log("janitor: " .. tostring(err))
    end
end, 60000, 0)

-- A reload leaves nothing of ours on the players who are online.
for _, p in ipairs(GetPlayersInWorld() or {}) do
    local ok, err = pcall(F.clean_player, p, true)
    if not ok then
        log("load sweep: " .. tostring(err))
    end
end

log(string.format("wave 8b (summons and companions): %d effects, shapes %d-%d", #ROWS, C.BASE, C.LAST))

return E
