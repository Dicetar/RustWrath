--[[
RustWrath alchemy, wave 7a: catalog section F, "Mind and social (chat, emotes, factions, NPC
attitudes)". ALE (Eluna) Lua 5.2, live: no core rebuild, no restart.

Design: docs/architecture/alchemy-essence-mixing.md. Effects and verdicts:
.scratch/project-b/research/alchemy-effect-catalog.md and feasibility-F-K.md, section F.
Every GO and SIMPLIFY row is built here except the GO+C rows (F8, F9, F10, F11, F31, F46), which
wait for wave 9's client work. F10 and F11 are SIMPLIFY rows whose simplified version is GO+C.

What this file adds, through the effect engine's extension API (rustwrath_alchemy_effects.lua):
- one row per effect in RUSTWRATH_ALCHEMY_DATA.effects (ids are stable forever);
- each effect's behaviour (E.define) and its spell shapes (E.shape, fixed ids 859400-859493, this
  file's block: never reuse or renumber one);
- one damage rewrite (E.on_damage) and one heal rewrite (E.on_heal);
- its own hooks, each registered once at load and each leaving at once when nobody carries the
  effect it serves: chat (18, 19, 20, 21), text emote (24), spell cast (5), aura apply (64/5),
  creature remove (2), login/logout, kills, death and resurrect. None is a boolean hook without a
  default: chat handlers return true (or false only for Wordless Shield), the rest return nil.

Safety rules (from the task and earlier reviews):
- Chat and emotes: only the bearer's own lines are rewritten or blocked, and only by the effect
  that says so. Nothing is sent as another player; creature lines use the creature's own name.
  Every script line is rate limited (one per player every 4 s, one creature line server-wide every
  4 s, only when a player is nearby). There is no broadcast.
- Factions: no reputation is ever written. Creature and player factions change only through
  F.fac/F.unfac, which restore only if the current faction is still one this file set, at end,
  death, despawn, logout and reload. Guards (elite), vendors and quest givers are never turned;
  bosses are skipped everywhere a faction or forced attack is involved.
- No player is charmed, possessed or moved. Player-facing emotions use stock confusion, fear and
  slow auras; only creatures are given attacks or movement, and those are stock Unit:Attack /
  MoveFleeing. No body is borrowed.
- Every shape is cast with a positive duration. Raw prices lower health directly and stop at 1.
  Damage and heals go through the shapes or the engine's hubs; no new spell is cast at a player.

Install: copy into the server's lua_scripts with the other alchemy files. It loads after
rustwrath_alchemy_effects.lua and rustwrath_alchemy_data.lua (alphabetical), before the engine's
setup event makes the shapes live.
]]

local E = RUSTWRATH_ALCHEMY_EFFECTS
local DATA = RUSTWRATH_ALCHEMY_DATA

local function log(text)
    PrintInfo("[alchemy w7 mind] " .. tostring(text))
end

if type(E) ~= "table" or type(E.define) ~= "function" or type(E.shape) ~= "function"
    or type(E.on_damage) ~= "function" or type(E.on_heal) ~= "function" or type(E.cast) ~= "function"
    or type(E.pct) ~= "function" or type(E.SHAPE_ID) ~= "table" or type(E.CLONE) ~= "table"
    or type(E.apply) ~= "function" then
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
    BASE = 859400,
    TRIGGER = 12999, -- World Invisible Trigger: never a target
    TIMED = 3, -- TEMPSUMMON_TIMED_DESPAWN
    DEBUFF = "(" .. BT .. "Attributes" .. BT .. " | 67108864 | 2147483648)", -- debuff, no cancel
    NOCANCEL = "(" .. BT .. "Attributes" .. BT .. " | 2147483648)",
    FRIENDLY = 35,
    SAY = 1, YELL = 6, -- CHAT_MSG_SAY, CHAT_MSG_YELL
    FOOD = { [19] = true, [20] = true, [21] = true }, -- SPELL_SPECIFIC_FOOD, DRINK, BOTH
    -- Text emotes (EmotesText.dbc ids; some are not the same as the EMOTE_ONESHOT enum).
    BOW = 17, CHEER = 21, KNEEL = 59, PRAY = 74, SALUTE = 78,
    APPLAUD = 5, PRAISE = 122, GOLFCLAP = 343,
    LAUGH = 60, JOKE = 329, CHICKEN = 22, DANCE = 34, ROFL = 76, GIGGLE = 45, CHUCKLE = 23,
    SMILE = 163, RUDE = 77, TAUNT = 136, MOCK = 119, TEASE = 137, INSULT = 113, POINT = 72,
    SPIT = 89, SLAP = 130, FLEX = 41, SHOO = 129,
    -- Mocks and jokes that feed Satire Blisters and Comic Relief.
    MOCKING = { [77] = true, [60] = true, [136] = true, [119] = true, [137] = true, [113] = true,
        [72] = true, [89] = true, [130] = true },
    JOKING = { [60] = true, [329] = true, [22] = true, [34] = true, [76] = true, [45] = true,
        [23] = true },
    JOY = { [60] = true, [21] = true, [163] = true, [329] = true, [122] = true, [5] = true },
    CHEERING = { [21] = true, [5] = true, [74] = true, [122] = true, [343] = true },
    -- Spells whose use Lotus Forgetting makes slip away (hearth and the portal/teleport family).
    PORTALS = { [8690] = true, [3561] = true, [3562] = true, [3563] = true, [3565] = true,
        [3566] = true, [3567] = true, [32271] = true, [32272] = true, [33690] = true,
        [33691] = true, [35715] = true, [35716] = true, [35717] = true, [49358] = true,
        [49359] = true, [49360] = true, [49361] = true, [53140] = true, [53142] = true },
    SECRETS = { "ash", "bell", "bone", "cinder", "dawn", "feather", "frost", "glass", "iron",
        "lantern", "moth", "river", "salt", "shadow", "silver", "thorn" },
    INSULTS = { "You fight like a sick sheep!", "Was that a spell or a sneeze?",
        "Your armour has more sense than you!", "Even the trees dodge better!",
        "I have seen smarter kobolds!", "You call that a weapon?" },
    RHYMES = { "so it goes", "as the river flows", "under the moon", "before too soon",
        "and none were saved", "as the stones behave" },
    FEAR_WORDS = { "fear", "afraid", "scared", "dread", "terrified", "frightened" },
}

-- State and scratch ---------------------------------------------------------------------------------

-- S[effect][guid key] = state. A state always has guid, until_, gen and marker. A new state gets a
-- generation from ONE counter (L.gen) that is never reset, so a stale timer can never end a newer
-- state (review bug 8).
local S = setmetatable({}, { __index = function(t, k)
    local v = {}
    rawset(t, k, v)
    return v
end })

local L = {
    gen = 0,
    castgen = {},
    tell = {}, -- guid key -> last tell time
    say = 0, -- last creature line time, server-wide
    food = {}, -- guid key -> time a food/drink aura landed
    lines = {}, -- recent player chat lines for Voice Thief
    eat = {}, -- guid key -> last food/drink aura time for Two-Mouth Herb
}

local F = { added = {}, failed = {}, orig = {}, summons = {} }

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

local function protected_creature(c)
    if not is_creature(c) or is_boss(c) or c:IsElite() or c:GetOwner() then
        return true
    end
    local ok_guard, guard = pcall(function() return c:IsGuard() end)
    local ok_vendor, vendor = pcall(function() return c:IsVendor() end)
    local ok_quest, quest = pcall(function() return c:IsQuestGiver() end)
    return (ok_guard and guard) or (ok_vendor and vendor) or (ok_quest and quest) or is_trigger(c)
end

local function span(d, cap)
    return math.max(1000, math.min(math.floor(d or 0), cap or 600000))
end

local function later(u, ms, fn)
    u:RegisterEvent(function(_, _, _, x)
        local ok, err = pcall(fn, x)
        if not ok then
            log("timer: " .. tostring(err))
        end
    end, math.max(1, math.floor(ms)), 1)
end

local function find(guid, near)
    if not guid then
        return nil
    end
    local p = type(GetPlayerByGUID) == "function" and GetPlayerByGUID(guid) or nil
    if p then
        return p
    end
    local map = near and near:GetMap()
    local o = map and map:GetWorldObject(guid)
    if o then
        local t = o:GetTypeId()
        if t == 3 or t == 4 then
            return o
        end
    end
    return nil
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

-- One creature line or one player self-line, at most every 4 s for the whole server, and only when
-- someone is close enough to hear it. Never sent as another player.
function F.speak(u, text, yell)
    local t = now()
    if t - L.say < 4000 or type(text) ~= "string" or #text == 0 then
        return
    end
    local near = u:GetPlayersInRange(30, 0, 1) or {}
    if #near == 0 then
        return
    end
    L.say = t
    local ok = pcall(function()
        if is_player(u) then
            if yell then
                u:Yell(text, 0)
            else
                u:Say(text, 0)
            end
        elseif yell then
            u:SendUnitYell(text, 0)
        else
            u:SendUnitSay(text, 0)
        end
    end)
    if not ok then
        log("speak failed")
    end
end

function F.foes_near(u, r)
    local out = {}
    for _, v in ipairs(u:GetUnfriendlyUnitsInRange(r) or {}) do
        if not v:IsDead() and not is_trigger(v) then
            table.insert(out, v)
        end
    end
    return out
end

function F.allies_near(u, r)
    local out = {}
    for _, v in ipairs(u:GetFriendlyUnitsInRange(r) or {}) do
        if not v:IsDead() and not is_trigger(v) then
            table.insert(out, v)
        end
    end
    return out
end

function F.all_near(u, r)
    local out, seen = {}, {}
    for _, v in ipairs(u:GetPlayersInRange(r, 0, 1) or {}) do
        seen[key(v)] = true
        table.insert(out, v)
    end
    for _, v in ipairs(u:GetCreaturesInRange(r, 0, 0, 1) or {}) do
        if not seen[key(v)] and not is_trigger(v) then
            table.insert(out, v)
        end
    end
    return out
end

function F.hostile_to(a, b)
    if not a or not b or a == b or a:GetMapId() ~= b:GetMapId() then
        return false
    end
    local d = a:GetDistance(b)
    if d > 80 then
        return false
    end
    local bk = key(b)
    for _, v in ipairs(a:GetUnfriendlyUnitsInRange(d + 2) or {}) do
        if key(v) == bk then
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

-- A never-lethal price: lower health directly, clamped to at least 1. It does not pass the shared
-- damage hub, so another wave's "takes more damage" rewrite cannot turn it into a killing blow.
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

function F.heal(healer, target, amount)
    amount = math.floor((amount or 0) + 0.5)
    if not target or amount < 1 or target:IsDead() then
        return
    end
    local h = healer or target
    pcall(function()
        h:DealHeal(target, 2050, amount) -- Lesser Heal: only names the heal in the log
    end)
end

function F.show(u, k, n)
    local id = E.SHAPE_ID[k]
    local a = id and u:GetAura(id)
    if a then
        a:SetStackAmount(math.max(1, math.min(255, math.floor(n))))
    end
end

-- Casts one of this block's auras from an explicit caster onto a target (needed when the
-- core reads the aura's caster, as with MOD_DETAUNT). The duration is always positive.
function F.cast_on(caster, target, k, amount, ms)
    local id = E.SHAPE_ID[k]
    if not id or not caster or not target or target:IsDead() or not GetSpellInfo(id) then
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

function F.cooling(u, tag, ms)
    local k = "cd:" .. tag .. ":" .. key(u)
    local t = now()
    if (L[k] or 0) > t then
        return true
    end
    L[k] = t + ms
    return false
end

-- Faction changes: the first holder records the original; the last one restores it, and only when
-- the current faction is still one this file set (review bug 5). A player is put back on its race's
-- faction; no reputation is touched.
function F.fac(c, tag, value)
    if is_creature(c) and protected_creature(c) then
        return false
    end
    local k = key(c)
    local h = F.orig[k]
    if not h then
        h = { guid = c:GetGUID(), map = c:GetMapId(), inst = c:GetInstanceId(), orig = c:GetFaction(),
            tags = {}, values = {} }
        F.orig[k] = h
    end
    local t = h.tags[tag]
    if not t then
        t = {}
        h.tags[tag] = t
    end
    t.value = value
    h.values[value] = true
    c:SetFaction(value)
end

function F.unfac(c, tag)
    local k = key(c)
    local h = F.orig[k]
    local t = h and h.tags[tag]
    if not t then
        return
    end
    h.tags[tag] = nil
    if next(h.tags) ~= nil then
        return
    end
    F.orig[k] = nil
    local cur = c:GetFaction()
    if h.values[cur] then
        if c:GetTypeId() == 4 then
            pcall(function() c:SetFactionForRace(c:GetRace()) end)
        else
            c:SetFaction(h.orig)
        end
    end
end

function F.unfac_all(c)
    local h = F.orig[key(c)]
    if not h then
        return
    end
    for tag in pairs(h.tags) do
        F.unfac(c, tag)
    end
end

-- A unit again from a stored state; players anywhere, others on their stored map.
function F.locate(guid, map, inst)
    local p = type(GetPlayerByGUID) == "function" and GetPlayerByGUID(guid) or nil
    if p then
        return p
    end
    local m = type(GetMapById) == "function" and GetMapById(map, inst) or nil
    return m and m:GetWorldObject(guid) or nil
end

-- Runs from a reload or shutdown: put every held faction back before the Lua tables vanish.
function F.restore_all()
    for k, h in pairs(F.orig) do
        local p = type(GetPlayerByGUID) == "function" and GetPlayerByGUID(h.guid) or nil
        local map = type(GetMapById) == "function" and GetMapById(h.map, h.inst) or nil
        local c = p or (map and map:GetWorldObject(h.guid))
        if c and (c:GetTypeId() == 3 or c:GetTypeId() == 4) then
            local cur = c:GetFaction()
            if h.values[cur] then
                pcall(function()
                    if c:GetTypeId() == 4 then
                        c:SetFactionForRace(c:GetRace())
                    else
                        c:SetFaction(h.orig)
                    end
                end)
            end
        end
        F.orig[k] = nil
    end
end

local finish

-- Ends every state of this file on a unit and puts its faction back. Used at death, logout,
-- despawn and reload; tracked summons are cleaned with their owner.
function F.clean_unit(u, why)
    if not u then
        return
    end
    local k = key(u)
    F.clear_summons(k)
    local live = {}
    for eff, tbl in pairs(S) do
        if tbl[k] then
            table.insert(live, eff)
        end
    end
    for _, eff in ipairs(live) do
        finish(eff, k, u, why)
    end
    F.unfac_all(u)
    if is_player(u) then
        for _, id in pairs(E.SHAPE_ID) do
            if id >= C.BASE and id <= C.BASE + 99 then
                u:RemoveAura(id)
            end
        end
    end
end

-- States ------------------------------------------------------------------------------------------

function finish(eff, k, u, why)
    local tbl = rawget(S, eff)
    local st = tbl and tbl[k]
    if not st then
        return
    end
    tbl[k] = nil
    if st.marker and E.SHAPE_ID[st.marker] and u and not u:IsDead() then
        u:RemoveAura(E.SHAPE_ID[st.marker])
    end
    if st.on_end then
        local ok, err = pcall(st.on_end, u, st, why or "end")
        if not ok then
            log(eff .. ": ending failed: " .. tostring(err))
        end
    end
end

local function active(eff, k)
    local tbl = rawget(S, eff)
    local st = tbl and tbl[k]
    if st and st.until_ > now() then
        return st
    end
end

local function begin(eff, u, ms, marker)
    ms = math.max(1000, math.floor(ms))
    local k = key(u)
    local tbl = S[eff]
    local old = tbl[k]
    local running = old and old.until_ > now()
    local st = running and old or {}
    L.gen = L.gen + 1
    st.gen = L.gen
    st.guid = u:GetGUID()
    st.map = u:GetMapId()
    st.inst = u:GetInstanceId()
    st.until_ = now() + ms
    st.marker = marker or st.marker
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

-- Shapes: 859400-859493 ----------------------------------------------------------------------------

local function shape(n, k, aura, misc, name, icon, harmful, set, from)
    local cols = { Attributes = harmful and C.DEBUFF or C.NOCANCEL }
    for col, v in pairs(set or {}) do
        cols[col] = v
    end
    E.shape({ id = C.BASE + n, key = k, from = from, aura = aura, misc = misc, set = cols,
        display = { name, icon } })
end

local function marker(n, k, name, icon, harmful)
    shape(n, k, 4, 0, name, icon, harmful, { EffectAuraPeriod_1 = "0" })
end

local function aura(n, k, aura_type, misc, name, icon, harmful, from)
    shape(n, k, aura_type, misc, name, icon, harmful, nil, from)
end

marker(0, "w7_hat_red", "Red Hat", "INV_Misc_Bandana_03", false)
marker(1, "w7_hat_blue", "Blue Hat", "INV_Misc_Bandana_07", false)
shape(2, "w7_same_hat_confuse", 77, 2, "Same Hat", "Spell_Holy_Restoration", false)
shape(3, "w7_same_hat_charm", 77, 1, "Same Hat", "Spell_Holy_Restoration", false)
marker(4, "w7_satire_mark", "Satire Blisters", "Spell_Shadow_CurseOfTounges", true)
marker(5, "w7_praise_mark", "Praise-Song", "Spell_Holy_HolyBolt", false)
marker(6, "w7_yuki_mark", "Yuki-onna's Secret", "Spell_Frost_FrostArmor02", false)
shape(7, "w7_yuki_frost_immune", 39, 16, "Yuki-onna's Secret", "Spell_Frost_FrostWard", false)
aura(8, "w7_listless_slow", 33, 0, "Listless", "Spell_Shadow_CurseOfSargeras", true)
marker(9, "w7_susto_mark", "Susto", "Spell_Shadow_PsychicScream", true)
shape(10, "w7_rooted_soul", 232, 5, "Rooted Soul", "Spell_Holy_Restoration", false)
marker(11, "w7_lotus_mark", "Lotus Forgetting", "Spell_Nature_Sleep", false)
shape(12, "w7_lotus_immune_fear", 77, 5, "Lotus Forgetting", "Spell_Holy_Restoration", false)
marker(13, "w7_borrowed_mark", "Borrowed Allegiance", "Spell_Shadow_Charm", true)
marker(14, "w7_known_self", "Known Self", "Spell_Holy_MindVision", false)
shape(15, "w7_forgotten_side", 243, 35, "Forgotten Side", "Spell_Shadow_MindSteal", false)
marker(16, "w7_word_spirit_mark", "Word-Spirit", "INV_Misc_Book_09", false)
marker(17, "w7_forbidden_mark", "Forbidden Words", "INV_Misc_Note_06", true)
shape(18, "w7_heart_squeeze", 12, 0, "Heart Squeeze", "Spell_Shadow_ShadowWordPain", true)
marker(19, "w7_loose_tongue", "Loose Tongue", "Spell_Holy_Restoration", false)
marker(20, "w7_deep_fear_mark", "Deepest Fear", "Spell_Shadow_PsychicScream", true)
shape(21, "w7_deep_fear_root", 26, 0, "Deepest Fear", "Spell_Nature_StrangleVines", true)
shape(22, "w7_deep_fear_silence", 27, 0, "Deepest Fear", "Spell_Holy_Silence", true)
marker(23, "w7_verse_mark", "Recited Verse", "INV_Misc_Book_07", false)
marker(24, "w7_deaf_ear", "Deaf Ear", "Spell_Holy_Restoration", false)
marker(25, "w7_summon_verse_mark", "Summoned by Verse", "INV_Misc_Book_09", false)
marker(26, "w7_backward_mark", "Backward Name", "INV_Misc_Note_06", false)
marker(27, "w7_true_name_mark", "True-Name Seal", "INV_Misc_Key_13", false)
marker(28, "w7_garbled_mark", "Garbled Tongue", "Spell_Shadow_CurseOfTounges", true)
marker(29, "w7_verse_tongue_mark", "Verse Tongue", "INV_Misc_Book_11", false)
marker(30, "w7_barbed_mark", "Barbed Tongue", "Spell_Shadow_CurseOfTounges", true)
aura(31, "w7_barbed_weak", 79, 127, "Barbed Insult", "Spell_Shadow_CurseOfTounges", true)
marker(32, "w7_voice_thief_mark", "Voice Thief", "Spell_Shadow_ShadowWordPain", true)
marker(33, "w7_rust_mark", "Rust Voice", "Ability_Creature_Poison_05", true)
aura(34, "w7_rust_slow", 33, 0, "Rusted", "Spell_Nature_Slow", true)
marker(35, "w7_wordless_mark", "Wordless Shield", "Spell_Holy_PowerWordShield", false)
marker(36, "w7_comic_mark", "Comic Relief", "INV_Misc_Bandana_01", false)
marker(37, "w7_applause_mark", "Applause Power", "Spell_Holy_HolyBolt", false)
aura(38, "w7_applause_power", 79, 127, "Applause", "Spell_Holy_Heroism", false)
marker(39, "w7_small_god_mark", "Small God", "Spell_Holy_MindVision", false)
aura(40, "w7_attention_power", 79, 127, "Small God", "Spell_Holy_Heroism", false)
marker(41, "w7_unbeliever", "Unbeliever", "Spell_Holy_Restoration", false)
marker(42, "w7_witnessed_mark", "Witnessed", "Spell_Shadow_ShadowWordPain", true)
aura(43, "w7_witnessed_down", 79, 127, "Witnessed", "Spell_Shadow_CurseOfSargeras", true)
marker(44, "w7_quiet_craft", "Quiet Craft", "Spell_Holy_MindVision", false)
marker(45, "w7_muscle_mark", "Muscle Mystery", "Ability_Warrior_BattleShout", false)
aura(46, "w7_mystery_boon", 79, 127, "Bent Luck", "Spell_Holy_Heroism", false)
marker(47, "w7_sanity_mark", "Sanity Leak", "Spell_Shadow_MindRot", true)
shape(48, "w7_sanity_confuse", 5, 0, "Sanity Lost", "Spell_Shadow_MindSteal", true)
marker(49, "w7_ironmind", "Ironmind", "Spell_Holy_Restoration", false)
marker(50, "w7_haunted_mark", "Haunted Smoke", "Spell_Shadow_GatherShadows", true)
aura(51, "w7_haunted_rage", 79, 127, "Rage", "Spell_Shadow_UnholyFrenzy", true)
shape(52, "w7_haunted_fear", 7, 0, "Terror", "Spell_Shadow_PsychicScream", true)
aura(53, "w7_haunted_grief", 33, 0, "Grief", "Spell_Shadow_CurseOfSargeras", true)
marker(54, "w7_itcher_mark", "Itcher", "Spell_Shadow_MindRot", true)
shape(55, "w7_itcher_gloom", 88, 0, "Gloom", "Spell_Shadow_GatherShadows", true)
aura(56, "w7_itcher_bleed", 3, 0, "Nosebleed", "Ability_Creature_Poison_05", true, E.CLONE.dot)
marker(57, "w7_stoic", "Stoic", "Spell_Holy_Restoration", false)
marker(58, "w7_dread_mark", "Creeping Dread", "Spell_Shadow_AuraOfDarkness", true)
aura(59, "w7_despair_dot", 3, 0, "Despair", "Spell_Shadow_ShadowWordPain", true, E.CLONE.dot)
marker(60, "w7_contentment", "Contentment", "Spell_Holy_Restoration", false)
marker(61, "w7_gauge_mark", "Dread Gauge", "Spell_Shadow_MindRot", false)
aura(62, "w7_dread_virtue", 79, 127, "Virtue", "Spell_Holy_Heroism", false)
aura(63, "w7_dread_affliction", 3, 0, "Affliction", "Spell_Shadow_ShadowWordPain", true, E.CLONE.dot)
marker(64, "w7_rage_mark", "Rage Meter", "Ability_Warrior_Rampage", false)
shape(65, "w7_rage_power", 79, 127, "Rage Unleashed", "Ability_Warrior_Rampage", false,
    { Effect_2 = "6", EffectAura_2 = "192", EffectMiscValue_2 = "0", ImplicitTargetA_2 = "1",
      ImplicitTargetB_2 = "0", EffectBasePoints_2 = "0", EffectDieSides_2 = "0", EffectAuraPeriod_2 = "0",
      EffectRadiusIndex_2 = "0", EffectTriggerSpell_2 = "0" })
marker(66, "w7_revulsion_mark", "Orsted's Revulsion", "Spell_Shadow_CurseOfSargeras", true)
marker(67, "w7_silver_tongue", "Silver Tongue", "Spell_Holy_Restoration", false)
marker(68, "w7_scent_mark", "Witch's Scent", "Spell_Shadow_GatherShadows", true)
shape(69, "w7_scent_threat", 103, 0, "Witch's Scent", "Spell_Shadow_GatherShadows", true)
shape(70, "w7_scent_detect", 152, 0, "Witch's Scent", "Spell_Shadow_GatherShadows", true)
marker(71, "w7_scent_mask", "Scent Mask", "Spell_Holy_Restoration", false)
marker(72, "w7_beast_mark", "Beast Calling", "Ability_Hunter_Pet_Wolf", false)
marker(73, "w7_wild_heart", "Wild Heart", "Spell_Holy_Restoration", false)
marker(74, "w7_haint_mark", "Haint-Speaker", "Spell_Shadow_AntiShadow", false)
marker(75, "w7_bargain_mark", "Spirit Bargain", "Spell_Shadow_GatherShadows", false)
marker(76, "w7_conscience_mark", "Against Conscience", "Spell_Shadow_MindSteal", false)
shape(77, "w7_conscience_heal", 118, 0, "Conscience", "Spell_Shadow_CurseOfSargeras", true)
shape(78, "w7_conscience_threat", 10, 127, "Conscience", "Spell_Nature_Sleep", true)
shape(79, "w7_conscience_detaunt", 221, 0, "Conscience", "Spell_Shadow_CurseOfSargeras", true)
marker(80, "w7_divine_mark", "Divine Punishment", "Spell_Holy_SearingLight", false)
shape(81, "w7_divine_stun", 12, 0, "Divine Punishment", "Spell_Holy_SearingLight", true)
marker(82, "w7_feigned_calm", "Feigned Calm", "Spell_Holy_Restoration", false)
marker(83, "w7_paranoia_mark", "Paranoia", "Spell_Shadow_AuraOfDarkness", true)
marker(84, "w7_trusting", "Trusting", "Spell_Holy_Restoration", false)
marker(85, "w7_background_mark", "Background Extra", "Spell_Shadow_DetectLesserInvisibility", false)
shape(86, "w7_background_threat", 103, 0, "Background Extra", "Spell_Nature_Sleep", false)
shape(87, "w7_background_detect", 152, 0, "Background Extra", "Spell_Shadow_DetectLesserInvisibility", false)
marker(88, "w7_two_mouth_mark", "Two-Mouth Herb", "INV_Misc_Food_15", false)
shape(89, "w7_two_mouth_blessing", 79, 127, "Two-Mouth Blessing", "Spell_Holy_Heroism", false)
aura(90, "w7_two_mouth_sickness", 3, 0, "Two-Mouth Sickness", "Ability_Creature_Poison_05", true, E.CLONE.dot)
marker(91, "w7_hunger_mark", "Ravenous Hunger", "Spell_Shadow_Haunting", true)
marker(92, "w7_feast", "Feast", "INV_Misc_Food_15", false)
marker(93, "w7_lantern_mark", "Guide's Lantern", "Spell_Holy_PrayerOfHealing", false)

-- Effect rows ---------------------------------------------------------------------------------------
-- id (stable forever, at most 32 characters), anchor, name, effect/ward texts. Texts travel over
-- the addon protocol: no ':' '|' ';' TAB and no commas.

local ROWS = {
    { id = "two_coloured_hat", anchor = "mind", name = "Two-Coloured Hat",
        effect = "Your foes see you as red or blue by which side they stand and those on opposite sides fight each other",
        ward = "Same Hat - confusion and infighting cannot touch you", harmful = false },
    { id = "satire_blisters", anchor = "mind", name = "Satire Blisters",
        effect = "Every mocking emote aimed at you raises blisters of shadow",
        ward = "Praise-Song - friendly emotes aimed at you heal a little", harmful = true },
    { id = "yuki_onnas_secret", anchor = "cold", name = "Yuki-onna's Secret",
        effect = "You are untouchable by frost while you stay silent - speaking breaks the secret in a frost burst",
        harmful = false },
    { id = "susto", anchor = "mind", name = "Susto",
        effect = "A fright knocks your spirit loose - it drifts nearby and you are listless until you walk into it",
        ward = "Rooted Soul - fear cannot dislodge your spirit and fear ends early", harmful = true },
    { id = "lotus_forgetting", anchor = "mind", name = "Lotus Forgetting",
        effect = "You forget the way home - hearth and portal spells fail - but fear cannot touch your calm",
        harmful = false },
    { id = "borrowed_allegiance", anchor = "mind", name = "Borrowed Allegiance",
        effect = "You believe you belong to the side of the last creature you hit and your faction follows it",
        ward = "Known Self - faction swaps on you fail", harmful = true },
    { id = "forgotten_side", anchor = "mind", name = "Forgotten Side",
        effect = "You forget which side you are on - for a while nobody can attack you and you can attack nobody",
        harmful = false },
    { id = "word_spirit", anchor = "mind", name = "Word-Spirit",
        effect = "Lines you say about yourself come a little true - a claim of being fine heals and a claim of doom hurts",
        harmful = false },
    { id = "forbidden_words", anchor = "mind", name = "Forbidden Words",
        effect = "A secret word and the brewer's name squeeze your heart when you say them",
        ward = "Loose Tongue - chat-triggered curses on you are ignored", harmful = true },
    { id = "deepest_fear", anchor = "mind", name = "Deepest Fear",
        effect = "You are rooted and silenced until you say in chat what you fear",
        harmful = true },
    { id = "recited_verse", anchor = "mind", name = "Recited Verse",
        effect = "Words of light wind and silence in your chat fire small spells",
        ward = "Deaf Ear - verse effects cannot target you", harmful = false },
    { id = "summoned_by_verse", anchor = "mind", name = "Summoned by Verse",
        effect = "A line you say in the open summons a short-lived spirit whose strength follows the line's length",
        harmful = false },
    { id = "backward_name", anchor = "law", name = "Backward Name",
        effect = "The state holds until you type your own name backwards in chat",
        harmful = true },
    { id = "true_name_seal", anchor = "law", name = "True-Name Seal",
        effect = "You cannot die while the seal holds - someone who says your true name breaks it",
        harmful = false },
    { id = "garbled_tongue", anchor = "mind", name = "Garbled Tongue",
        effect = "Your chat comes out slurred or reversed or in a cipher",
        harmful = true },
    { id = "verse_tongue", anchor = "mind", name = "Verse Tongue",
        effect = "Your chat comes out as three broken lines with a rhyming tag",
        harmful = false },
    { id = "barbed_tongue", anchor = "mind", name = "Barbed Tongue",
        effect = "Now and then you shout an insult that weakens nearby allies for a moment",
        harmful = true },
    { id = "voice_thief", anchor = "mind", name = "Voice Thief",
        effect = "Creatures near you repeat recent party words to lure you away",
        harmful = true },
    { id = "rust_voice", anchor = "decay", name = "Rust Voice",
        effect = "Anyone who speaks near you spreads rust and slowness around themselves",
        harmful = true },
    { id = "wordless_shield", anchor = "mind", name = "Wordless Shield",
        effect = "You cannot chat - attacks on nearby allies are absorbed by a pool on you",
        harmful = false },
    { id = "comic_relief", anchor = "chaos", name = "Comic Relief",
        effect = "While you keep doing joke emotes the damage you take becomes harmless slapstick",
        harmful = false },
    { id = "applause_power", anchor = "light", name = "Applause Power",
        effect = "Each cheer or prayer aimed at you adds a stack of power that fades when ignored",
        harmful = false },
    { id = "small_god", anchor = "mind", name = "Small God",
        effect = "You grow stronger for each nearby unit that targets you or keeps you in view",
        ward = "Unbeliever - attention no longer feeds you", harmful = false },
    { id = "witnessed", anchor = "mind", name = "Witnessed",
        effect = "Your damage falls for each unit that can see you",
        ward = "Quiet Craft - few witnesses make your strikes stronger", harmful = true },
    { id = "muscle_mystery", anchor = "motion", name = "Muscle Mystery",
        effect = "Stand still and flex - a door opens or a trap disarms or your next hit bends the world",
        harmful = false },
    { id = "sanity_leak", anchor = "mind", name = "Sanity Leak",
        effect = "Units near you lose a sanity meter - at empty players are confused and creatures turn on their own side",
        ward = "Ironmind - your meter cannot drop", harmful = true },
    { id = "haunted_smoke", anchor = "shadow", name = "Haunted Smoke",
        effect = "Smoke carries the last feeling of the dead - those who enter share rage or fear or grief",
        harmful = true },
    { id = "itcher", anchor = "chaos", name = "Itcher",
        effect = "Nearby foes roll a random emotion - rage or panic or gloom or a nosebleed",
        ward = "Stoic - emotion rolls skip you", harmful = true },
    { id = "creeping_dread", anchor = "shadow", name = "Creeping Dread",
        effect = "Dread eats your contentment buffs and becomes despair unless a joyful effect comes in time",
        ward = "Contentment - dread cannot take hold", harmful = true },
    { id = "dread_gauge", anchor = "mind", name = "Dread Gauge",
        effect = "Hits fill a horror meter - when it fills your resolve is tested for an affliction or a virtue",
        harmful = true },
    { id = "rage_meter", anchor = "mind", name = "Rage Meter",
        effect = "Hits and rude emotes fill a hidden meter - at full it erupts into great power",
        harmful = false },
    { id = "orsteds_revulsion", anchor = "shadow", name = "Orsted's Revulsion",
        effect = "Every creature dislikes you - neutral beasts attack and foes flinch away",
        ward = "Silver Tongue - grudges are forgiven", harmful = true },
    { id = "witchs_scent", anchor = "shadow", name = "Witch's Scent",
        effect = "You reek - every enemy in a wide radius prefers you as its target",
        ward = "Scent Mask - forced targeting cannot land on you", harmful = true },
    { id = "beast_calling", anchor = "life", name = "Beast Calling",
        effect = "Beasts nearby turn friendly and follow you - harming one breaks the call for all",
        ward = "Wild Heart - beasts are not drawn to you", harmful = false },
    { id = "haint_speaker", anchor = "shadow", name = "Haint-Speaker",
        effect = "Restless dead will not attack you and can be told to stand aside",
        harmful = false },
    { id = "spirit_bargain", anchor = "shadow", name = "Spirit Bargain",
        effect = "A spirit waits for the right gesture and then acts - its mood decides whether it obeys",
        harmful = false },
    { id = "against_conscience", anchor = "mind", name = "Against Conscience",
        effect = "Anyone who targets you is pushed against its role - healers falter and tanks lose their grip",
        harmful = false },
    { id = "divine_punishment", anchor = "mind", name = "Divine Punishment",
        effect = "Those who build hostility toward you while you can see them collapse under it",
        ward = "Feigned Calm - hostility cannot collapse you", harmful = false },
    { id = "paranoia", anchor = "shadow", name = "Paranoia",
        effect = "Beneficial spells from other players fail on you",
        ward = "Trusting - help from allies lands stronger", harmful = true },
    { id = "background_extra", anchor = "shadow", name = "Background Extra",
        effect = "Enemies treat you as a nameless bystander and lose interest until you strike or heal",
        harmful = false },
    { id = "two_mouth_herb", anchor = "life", name = "Two-Mouth Herb",
        effect = "Eat at the same moment as your partner for a great blessing - a late bite sickens you both",
        harmful = false },
    { id = "ravenous_hunger", anchor = "life", name = "Ravenous Hunger",
        effect = "You lose health unless you eat or drink and nearby creatures stop to feed on corpses",
        ward = "Feast - eating and drinking restore double", harmful = true },
    { id = "guides_lantern", anchor = "light", name = "Guide's Lantern",
        effect = "Undead you strike are laid to rest and leave the fight instead of dying",
        harmful = false },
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
            -- lands on the brewer's foes through a warded splash (review bug 10). Self-drinkers
            -- and the brewer's own side get it.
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

-- Where the spirit helpers come from (checked at load; missing means no helper, not a crash).
do
    local ok = pcall(function()
        local q = WorldDBQuery("SELECT entry FROM creature_template WHERE name IN ('Forest Wisp','Wisp') LIMIT 1")
        if q then
            C.WISP = q:GetUInt32(0)
        end
        local q2 = WorldDBQuery("SELECT entry FROM creature_template WHERE name IN ('Spirit Wolf','Wolf Spirit') LIMIT 1")
        if q2 then
            C.SPIRIT = q2:GetUInt32(0)
        end
    end)
    if not ok then
        log("world database check failed: no spirit helpers")
    end
end

-- Small helpers used by the effects ---------------------------------------------------------------

function F.by(brew)
    return brew and (brew.by or brew.brewer) or nil
end

function F.applier(u, brew)
    local by = F.by(brew)
    if by and tostring(by) ~= key(u) then
        return by
    end
end

function F.warded(brew)
    for _, e in ipairs(brew and brew.effects or {}) do
        if e.kind == "modifier" and e.id == "ward" then
            return true
        end
    end
    return false
end

-- Whether any hook of this file has work to do. These keep the server-wide chat, emote,
-- damage and heal hooks from doing lookups when nobody carries a relevant effect.
function F.emote_live()
    return next(S.satire) or next(S.praise) or next(S.comic) or next(S.applause)
        or next(S.muscle) or next(S.dread) or next(S.rage_meter) or next(S.haint) or next(S.bargain)
end

function F.chat_live()
    return next(S.wordless) or next(S.voice_thief) or next(S.word) or next(S.forbidden)
        or next(S.deep_fear) or next(S.backward) or next(S.seal) or next(S.yuki) or next(S.verse)
        or next(S.summon_verse) or next(S.rust) or next(S.bargain) or next(S.garbled)
        or next(S.verse_tongue)
end

function F.damage_live()
    return next(S.seal) or next(S.comic) or next(S.borrowed) or next(S.gauge)
        or next(S.rage_meter) or next(S.beast) or next(S.lantern) or next(S.wordless)
        or next(S.background)
end

function F.heal_live()
    return next(S.paranoia) or next(S.trusting) or next(S.conscience) or next(S.feast)
        or next(S.background)
end

function F.side(u, brew)
    local by = F.applier(u, brew)
    if not by then
        return "help"
    end
    local b = find(by, u)
    if not b then
        return is_player(u) and "help" or "harm"
    end
    return F.friendly_to(b, u) and "help" or "harm"
end

function F.where(u)
    return { x = u:GetX(), y = u:GetY(), z = u:GetZ() }
end

function F.nearest(list, from)
    local best, bd
    for _, v in ipairs(list) do
        if not v:IsDead() and v:GetMapId() == from:GetMapId() then
            local d = from:GetDistance(v)
            if not bd or d < bd then
                best, bd = v, d
            end
        end
    end
    return best
end

function F.nearest_foe(u, r)
    return F.nearest(F.foes_near(u, r), u)
end

-- The nearest unit on a creature's own side, excluding itself, elites, pets and triggers. Used
-- when an emotion makes a creature turn on its own kind; never a vendor/guard or another player's
-- pet.
function F.own_target(v, r)
    local best, bd
    for _, t in ipairs(v:GetFriendlyUnitsInRange(r) or {}) do
        if t ~= v and not protected_creature(t) then
            local d = v:GetDistance(t)
            if not bd or d < bd then
                best, bd = t, d
            end
        end
    end
    return best
end

function F.rev(s)
    local out = {}
    for i = #s, 1, -1 do
        out[#out + 1] = s:sub(i, i)
    end
    return table.concat(out)
end

function F.shift(s, n)
    local out = {}
    for i = 1, #s do
        local c = s:byte(i)
        local ch = s:sub(i, i)
        if c >= 97 and c <= 122 then
            out[#out + 1] = string.char(97 + (c - 97 + n) % 26)
        elseif c >= 65 and c <= 90 then
            out[#out + 1] = string.char(65 + (c - 65 + n) % 26)
        else
            out[#out + 1] = ch
        end
    end
    return table.concat(out)
end

function F.garble(msg, mode)
    if mode == 1 then
        return (msg:gsub("[aeiou]", function(c) return c .. c end)):sub(1, 240)
    elseif mode == 2 then
        local words = {}
        for w in msg:gmatch("%S+") do
            words[#words + 1] = F.rev(w)
        end
        return table.concat(words, " "):sub(1, 240)
    end
    return F.shift(msg, 3):sub(1, 240)
end

function F.verse(msg)
    local words = {}
    for w in msg:gmatch("%S+") do
        words[#words + 1] = w
    end
    local n = #words
    if n == 0 then
        return msg
    end
    local a = math.max(1, math.floor(n / 3))
    local b = math.max(a, math.floor(2 * n / 3))
    local p1 = table.concat(words, " ", 1, a)
    local p2 = table.concat(words, " ", a + 1, b)
    local p3 = table.concat(words, " ", b + 1, n)
    if p2 == "" then
        p2 = "and"
    end
    if p3 == "" then
        p3 = "so"
    end
    local rhyme = C.RHYMES[math.random(1, #C.RHYMES)]
    return (p1 .. " / " .. p2 .. " / " .. p3 .. " (" .. rhyme .. ")"):sub(1, 240)
end

function F.summon(u, entry, ms)
    if not entry or not u then
        return nil
    end
    local owner_key = key(u)
    local count = 0
    for _, s in pairs(F.summons) do
        if s.owner == owner_key then count = count + 1 end
    end
    if count >= 3 then return nil end
    local lifetime = math.min(math.max(1000, ms or 60000), 90000)
    local c = u:SpawnCreature(entry, u:GetX() + 1, u:GetY() + 1, u:GetZ(), 0, C.TIMED, lifetime)
    if c then
        c:SetFaction(u:GetFaction())
        c:SetLevel(math.max(1, u:GetLevel()))
        pcall(function()
            c:SetMaxHealth(math.min(1000, math.max(100, c:GetMaxHealth())))
            c:SetHealth(c:GetMaxHealth())
        end)
        c:MoveFollow(u, 2, 0)
        F.summons[key(c)] = { guid = c:GetGUID(), owner = owner_key,
            map = u:GetMapId(), inst = u:GetInstanceId() }
    end
    return c
end

function F.clear_summons(owner_key)
    for summon_key, summon in pairs(F.summons) do
        if not owner_key or summon.owner == owner_key then
            -- The record carries the owner's map: a lookup without one finds no creature and the
            -- summon would only be forgotten, never despawned.
            local c = F.locate(summon.guid, summon.map, summon.inst)
            if c and c:GetTypeId() == 3 then
                pcall(function() c:DespawnOrUnsummon(0) end)
            end
            F.summons[summon_key] = nil
        end
    end
end

-- Same party/raid. Used where "allies" must not mean every same-faction player or NPC.
function F.same_group(a, b)
    if not is_player(a) or not is_player(b) or a == b then
        return false
    end
    local ok, ga = pcall(function() return a:GetGroup() end)
    local ok2, gb = pcall(function() return b:GetGroup() end)
    if not ok or not ok2 or not ga or not gb then
        return false
    end
    local ok3, ia = pcall(function() return ga:GetGUID() end)
    local ok4, ib = pcall(function() return gb:GetGUID() end)
    return ok3 and ok4 and tostring(ia) == tostring(ib)
end

function F.attention(u)
    local n = 0
    local seen = {}
    local guid = u:GetGUID()
    for _, v in ipairs(F.all_near(u, 25)) do
        if v ~= u and not seen[key(v)] then
            local looks = false
            if is_player(v) then
                local ok, sel = pcall(function() return v:GetSelection() end)
                if ok and sel and tostring(sel:GetGUID()) == tostring(guid) then
                    looks = true
                end
            end
            if v:GetVictim() == u then
                looks = true
            end
            if not looks and v:IsInFront(u) and v:IsWithinLoS(u) then
                looks = true
            end
            if looks then
                seen[key(v)] = true
                n = n + 1
            end
        end
    end
    return n
end

-- F1 Two-Coloured Hat -----------------------------------------------------------------------------

function F.hat_tick(x, st)
    local front, back = {}, {}
    for _, v in ipairs(F.foes_near(x, 20)) do
        if x:IsInFront(v) then
            table.insert(front, v)
        else
            table.insert(back, v)
        end
    end
    for _, v in ipairs(front) do
        E.cast(v, "w7_hat_red", 0, 3000)
    end
    for _, v in ipairs(back) do
        E.cast(v, "w7_hat_blue", 0, 3000)
    end
    local function fight(list, other)
        for _, v in ipairs(list) do
            if is_creature(v) and not protected_creature(v) then
                local best = F.nearest(other, v)
                -- Both halves are foes of the bearer; only force a fight when they are also
                -- hostile to each other, so two creatures of one side never turn on each other.
                if best and v:GetDistance(best) <= 20 and F.hostile_to(v, best) then
                    pcall(function() v:Attack(best, true) end)
                    st.touched[key(v)] = v:GetGUID()
                end
            end
        end
    end
    fight(front, back)
    fight(back, front)
end

def("two_coloured_hat", function(u, s, amt, d)
    local st = begin("two_hat", u, span(d, 60000), "w7_hat_red")
    st.s = s
    st.touched = st.touched or {}
    F.hat_tick(u, st)
    every(u, "two_hat", 2000, F.hat_tick)
    st.on_end = function(x)
        for _, guid in pairs(st.touched) do
            local c = find(guid, x)
            if c then
                pcall(function() c:AttackStop() end)
            end
        end
    end
end, function(u, s, amt, d)
    begin("same_hat", u, span(d, 60000))
    E.cast(u, "w7_same_hat_confuse", 0, span(d, 60000))
    E.cast(u, "w7_same_hat_charm", 0, span(d, 60000))
end)

-- F2 Satire Blisters ------------------------------------------------------------------------------

def("satire_blisters", function(u, s, amt, d)
    local st = begin("satire", u, span(d, 60000), "w7_satire_mark")
    st.s, st.amt = s, amt
end, function(u, s, amt, d)
    local st = begin("praise", u, span(d, 60000), "w7_praise_mark")
    st.amt = amt
end)

-- F3 Yuki-onna's Secret ----------------------------------------------------------------------------

def("yuki_onnas_secret", function(u, s, amt, d)
    local st = begin("yuki", u, span(d, 60000), "w7_yuki_mark")
    st.amt = amt
    E.cast(u, "w7_yuki_frost_immune", 0, st.until_ - now())
    st.on_end = function(x)
        x:RemoveAura(E.SHAPE_ID.w7_yuki_frost_immune)
    end
end)

-- F4 Susto ----------------------------------------------------------------------------------------

def("susto", function(u, s, amt, d)
    local ms = span(d, 60000)
    local st = begin("susto", u, ms, "w7_susto_mark")
    st.amt, st.s = amt, s
    E.cast(u, "w7_listless_slow", -30, ms)
    if C.WISP then
        local w = F.summon(u, C.WISP, ms)
        if w then
            w:SetFaction(C.FRIENDLY)
            st.wisp = w:GetGUID()
            st.on_end = function(x)
                local v = find(st.wisp, x)
                if v and not v:IsDead() then
                    pcall(function() v:DespawnOrUnsummon(0) end)
                end
                if x then
                    x:RemoveAura(E.SHAPE_ID.w7_listless_slow)
                end
            end
        end
    end
    every(u, "susto", 1000, function(x, cur)
        if cur.wisp then
            local w = find(cur.wisp, x)
            if not w then
                finish("susto", key(x), x, "spirit gone")
            elseif x:GetDistance(w) <= 2 then
                pcall(function() w:DespawnOrUnsummon(0) end)
                finish("susto", key(x), x, "spirit found")
            end
        end
    end)
end, function(u, s, amt, d)
    local ms = span(d, 60000)
    begin("rooted_soul", u, ms)
    E.cast(u, "w7_rooted_soul", -50, ms)
end)

-- F5 Lotus Forgetting -----------------------------------------------------------------------------

def("lotus_forgetting", function(u, s, amt, d)
    local ms = span(d, 60000)
    local st = begin("lotus", u, ms, "w7_lotus_mark")
    E.cast(u, "w7_lotus_immune_fear", 0, ms)
    st.on_end = function(x)
        x:RemoveAura(E.SHAPE_ID.w7_lotus_immune_fear)
    end
end)

-- F6 Borrowed Allegiance --------------------------------------------------------------------------

def("borrowed_allegiance", function(u, s, amt, d)
    local k = key(u)
    if active("known_self", k) then
        return
    end
    local ms = span(d, 60000)
    local st = begin("borrowed", u, ms, "w7_borrowed_mark")
    st.s = s
    st.on_end = function(x)
        F.unfac(x, "borrowed")
    end
end, function(u, s, amt, d)
    begin("known_self", u, span(d, 60000), "w7_known_self")
end)

-- F7 Forgotten Side -------------------------------------------------------------------------------

def("forgotten_side", function(u, s, amt, d)
    if is_boss(u) then
        return
    end
    if is_creature(u) and protected_creature(u) then
        return -- never a guard, vendor, quest giver, boss or pet
    end
    local ms = span(d, 60000)
    local st = begin("forgotten", u, ms, nil)
    pcall(function() u:AttackStop() end)
    if is_creature(u) then
        F.fac(u, "forgotten", C.FRIENDLY)
        u:AttackStop()
        u:ClearThreatList()
    else
        E.cast(u, "w7_forgotten_side", 0, ms)
    end
    st.on_end = function(x)
        F.unfac(x, "forgotten")
        if is_player(x) then
            x:RemoveAura(E.SHAPE_ID.w7_forgotten_side)
        end
    end
end)

-- F12 Word-Spirit ---------------------------------------------------------------------------------

def("word_spirit", function(u, s, amt, d)
    local st = begin("word", u, span(d, 60000), "w7_word_spirit_mark")
    st.s, st.amt = s, amt
    st.cd = {}
end)

-- F13 Forbidden Words -----------------------------------------------------------------------------

def("forbidden_words", function(u, s, amt, d, brew)
    local k = key(u)
    if active("loose_tongue", k) then
        return
    end
    local ms = span(d, 90000)
    local st = begin("forbidden", u, ms, "w7_forbidden_mark")
    st.amt = amt
    st.secret = C.SECRETS[math.random(1, #C.SECRETS)]
    local by = F.applier(u, brew)
    st.brewer = by
    if by then
        local b = find(by, u)
        if b then
            st.brewer_name = b:GetName():lower()
        end
    end
    tell(u, "A secret word binds you. It is: " .. st.secret .. ".")
end, function(u, s, amt, d)
    begin("loose_tongue", u, span(d, 90000), "w7_loose_tongue")
end)

-- F14 Deepest Fear --------------------------------------------------------------------------------

def("deepest_fear", function(u, s, amt, d)
    local ms = span(d, 45000)
    local st = begin("deep_fear", u, ms, "w7_deep_fear_mark")
    st.amt = amt
    E.cast(u, "w7_deep_fear_root", 0, ms)
    E.cast(u, "w7_deep_fear_silence", 0, ms)
    tell(u, "Say what you fear to be free.")
    st.on_end = function(x)
        x:RemoveAura(E.SHAPE_ID.w7_deep_fear_root)
        x:RemoveAura(E.SHAPE_ID.w7_deep_fear_silence)
    end
end)

-- F15 Recited Verse -------------------------------------------------------------------------------

def("recited_verse", function(u, s, amt, d)
    local st = begin("verse", u, span(d, 90000), "w7_verse_mark")
    st.s, st.amt = s, amt
end, function(u, s, amt, d)
    begin("deaf_ear", u, span(d, 90000), "w7_deaf_ear")
end)

-- F16 Summoned by Verse ---------------------------------------------------------------------------

def("summoned_by_verse", function(u, s, amt, d)
    local st = begin("summon_verse", u, span(d, 90000), "w7_summon_verse_mark")
    st.s, st.amt = s, amt
    st.cd = 0
end)

-- F17 Backward Name -------------------------------------------------------------------------------

def("backward_name", function(u, s, amt, d)
    local st = begin("backward", u, span(d, 60000), "w7_backward_mark")
    st.name = u:GetName():lower()
    st.amt = amt
    tell(u, "Type your name backwards in chat to be free.")
end)

-- F18 True-Name Seal ------------------------------------------------------------------------------

def("true_name_seal", function(u, s, amt, d)
    if is_boss(u) then
        return
    end
    local ms = span(d, 120000)
    local st = begin("seal", u, ms, "w7_true_name_mark")
    st.tname = u:GetName()
    st.s = s
    local clue = F.rev(st.tname:lower())
    tell(u, "A true-name seal holds you. The letters are: " .. clue .. ".")
    for _, p in ipairs(u:GetPlayersInRange(15, 0, 1) or {}) do
        if p ~= u then
            tell(p, "A true-name seal holds " .. st.tname .. ". Its letters are: " .. clue .. ".")
        end
    end
end)

-- F19 Garbled Tongue ------------------------------------------------------------------------------

def("garbled_tongue", function(u, s, amt, d)
    local st = begin("garbled", u, span(d, 90000), "w7_garbled_mark")
    st.mode = math.random(1, 3)
    st.amt = amt
end)

-- F20 Verse Tongue --------------------------------------------------------------------------------

def("verse_tongue", function(u, s, amt, d)
    begin("verse_tongue", u, span(d, 90000), "w7_verse_tongue_mark")
end)

-- F21 Barbed Tongue -------------------------------------------------------------------------------

def("barbed_tongue", function(u, s, amt, d)
    local st = begin("barbed", u, span(d, 90000), "w7_barbed_mark")
    st.s, st.amt = s, amt
    every(u, "barbed", 15000, function(x, cur)
        F.speak(x, C.INSULTS[math.random(1, #C.INSULTS)], true)
        for _, v in ipairs(F.allies_near(x, 8)) do
            -- Nearby allies means party/raid members for a player; a creature bearer uses its own
            -- faction instead. Never a vendor/guard or another player's pet.
            local ally = (is_player(x) and F.same_group(x, v))
                or (not is_player(x) and F.friendly_to(x, v))
            if v ~= x and is_player(v) and ally then
                E.cast(v, "w7_barbed_weak", -10, 5000)
            end
        end
    end)
end)

-- F22 Voice Thief ---------------------------------------------------------------------------------

def("voice_thief", function(u, s, amt, d)
    local st = begin("voice", u, span(d, 90000), "w7_voice_thief_mark")
    st.said = 0
    every(u, "voice", 8000, function(x, cur)
        if cur.said >= 10 then
            return false
        end
        local creature
        for _, c in ipairs(x:GetCreaturesInRange(15, 0, 0, 1) or {}) do
            if c ~= x and not protected_creature(c) and not c:IsDead() then
                creature = c
                break
            end
        end
        if creature and #L.lines > 0 then
            local line = L.lines[math.random(1, #L.lines)]
            if now() - line.t < 60000 and line.map == x:GetMapId()
                and x:GetDistance(line.x, line.y, x:GetZ()) <= 30 then
                F.speak(creature, line.text, false)
                cur.said = cur.said + 1
            end
        end
    end)
end)

-- F23 Rust Voice ----------------------------------------------------------------------------------

def("rust_voice", function(u, s, amt, d)
    local st = begin("rust", u, span(d, 90000), "w7_rust_mark")
    st.s, st.amt = s, amt
end)

-- F24 Wordless Shield -----------------------------------------------------------------------------

def("wordless_shield", function(u, s, amt, d)
    local ms = span(d, 60000)
    local st = begin("wordless", u, ms, "w7_wordless_mark")
    st.amt = amt
    st.pool = amt * 3
    st.max = amt * 3
    every(u, "wordless", 3000, function(x, cur)
        cur.pool = math.min(cur.max, cur.pool + cur.max * 0.1)
    end)
end)

-- F25 Comic Relief --------------------------------------------------------------------------------

def("comic_relief", function(u, s, amt, d)
    local st = begin("comic", u, span(d, 60000), "w7_comic_mark")
    st.window = now() + 8000
    every(u, "comic", 2000, function(x, cur)
        if now() > cur.window then
            finish("comic", key(x), x, "laughter stopped")
            return false
        end
    end)
end)

-- F26 Applause Power ------------------------------------------------------------------------------

def("applause_power", function(u, s, amt, d)
    local st = begin("applause", u, span(d, 90000), "w7_applause_mark")
    st.stacks = 1
    st.s = s
    E.cast(u, "w7_applause_power", 2, 5000)
    F.show(u, "w7_applause_mark", 1)
    every(u, "applause", 5000, function(x, cur)
        cur.stacks = cur.stacks - 1
        if cur.stacks <= 0 then
            finish("applause", key(x), x, "ignored")
            return false
        end
        E.cast(x, "w7_applause_power", cur.stacks * 2, 5000)
        F.show(x, "w7_applause_mark", cur.stacks)
    end)
end)

-- F27 Small God -----------------------------------------------------------------------------------

def("small_god", function(u, s, amt, d)
    local st = begin("small_god", u, span(d, 90000), "w7_small_god_mark")
    st.s = s
    every(u, "small_god", 3000, function(x, cur)
        local n = F.attention(x)
        if active("unbeliever", key(x)) then
            n = 0
        end
        n = math.min(10, n)
        if n > 0 then
            E.cast(x, "w7_attention_power", n * 3, 4000)
        else
            x:RemoveAura(E.SHAPE_ID.w7_attention_power)
        end
        F.show(x, "w7_small_god_mark", math.max(1, n))
    end)
end, function(u, s, amt, d)
    begin("unbeliever", u, span(d, 90000), "w7_unbeliever")
end)

-- F28 Witnessed -----------------------------------------------------------------------------------

def("witnessed", function(u, s, amt, d)
    local st = begin("witnessed", u, span(d, 90000), "w7_witnessed_mark")
    st.s = s
    every(u, "witnessed", 3000, function(x, cur)
        local n = 0
        for _, v in ipairs(F.all_near(x, 25)) do
            if v ~= x and v:IsInFront(x) and v:IsWithinLoS(x)
                and (is_player(v) or (is_creature(v) and not protected_creature(v))) then
                n = n + 1
            end
        end
        n = math.min(10, n)
        if active("quiet_craft", key(x)) then
            if n <= 2 then
                E.cast(x, "w7_mystery_boon", 6, 4000)
            end
            x:RemoveAura(E.SHAPE_ID.w7_witnessed_down)
        elseif n > 0 then
            E.cast(x, "w7_witnessed_down", -n * 3, 4000)
        else
            x:RemoveAura(E.SHAPE_ID.w7_witnessed_down)
        end
        F.show(x, "w7_witnessed_mark", math.max(1, n))
    end)
end, function(u, s, amt, d)
    local ms = span(d, 90000)
    local st = begin("quiet_craft", u, ms, "w7_quiet_craft")
    st.s = s
    every(u, "quiet_craft", 3000, function(x, cur)
        local n = 0
        for _, v in ipairs(F.all_near(x, 25)) do
            if v ~= x and v:IsInFront(x) and v:IsWithinLoS(x)
                and (is_player(v) or (is_creature(v) and not protected_creature(v))) then
                n = n + 1
            end
        end
        if n <= 2 then
            E.cast(x, "w7_mystery_boon", 6, 4000)
        else
            x:RemoveAura(E.SHAPE_ID.w7_mystery_boon)
        end
    end)
end)

-- F29 Muscle Mystery ------------------------------------------------------------------------------

def("muscle_mystery", function(u, s, amt, d)
    local st = begin("muscle", u, span(d, 90000), "w7_muscle_mark")
    st.s, st.amt = s, amt
end)

-- F30 Sanity Leak ---------------------------------------------------------------------------------

def("sanity_leak", function(u, s, amt, d)
    local st = begin("sanity", u, span(d, 90000), "w7_sanity_mark")
    st.m = {}
    st.s, st.amt = s, amt
    every(u, "sanity", 3000, function(x, cur)
        for _, v in ipairs(F.foes_near(x, 12)) do
            local vk = key(v)
            if not active("ironmind", vk) then
                cur.m[vk] = (cur.m[vk] or 0) + 1
                E.cast(v, "w7_sanity_mark", cur.m[vk], 6000)
                F.show(v, "w7_sanity_mark", cur.m[vk])
                if cur.m[vk] >= 10 then
                    cur.m[vk] = 0
                    if is_player(v) then
                        E.cast(v, "w7_sanity_confuse", 0, 3000)
                        tell(v, "Your thoughts scatter.")
                    elseif not protected_creature(v) and F.hostile_to(v, x) then
                        local t = F.own_target(v, 10)
                        if t then
                            F.fac(v, "sanity", 14)
                            pcall(function() v:Attack(t, true) end)
                            later(v, 6000, function(c)
                                F.unfac(c, "sanity")
                                pcall(function()
                                    c:AttackStop()
                                    c:ClearThreatList()
                                    c:MoveHome()
                                end)
                            end)
                        end
                    end
                end
            end
        end
    end)
end, function(u, s, amt, d)
    begin("ironmind", u, span(d, 90000), "w7_ironmind")
end)

-- F32 Haunted Smoke -------------------------------------------------------------------------------

def("haunted_smoke", function(u, s, amt, d)
    local st = begin("haunted", u, span(d, 90000), "w7_haunted_mark")
    st.s, st.amt = s, amt
    st.mood = ({ "rage", "fear", "grief" })[math.random(1, 3)]
    st.last = {}
    every(u, "haunted", 4000, function(x, cur)
        for _, v in ipairs(F.foes_near(x, 8)) do
            local vk = key(v)
            if now() - (cur.last[vk] or 0) > 8000 then
                cur.last[vk] = now()
                if cur.mood == "rage" then
                    E.cast(v, "w7_haunted_rage", 15, 5000)
                elseif cur.mood == "fear" then
                    E.cast(v, "w7_haunted_fear", 0, 3000)
                else
                    E.cast(v, "w7_haunted_grief", -20, 5000)
                end
            end
        end
    end)
end)

-- F33 Itcher --------------------------------------------------------------------------------------

def("itcher", function(u, s, amt, d)
    if active("stoic", key(u)) then
        return
    end
    local st = begin("itcher", u, span(d, 90000), "w7_itcher_mark")
    st.s, st.amt = s, amt
    st.last, st.touched = {}, st.touched or {}
    st.on_end = function(x)
        for _, guid in pairs(st.touched) do
            local c = find(guid, x)
            if c then
                pcall(function() c:AttackStop() end)
            end
        end
    end
    every(u, "itcher", 5000, function(x, cur)
        for _, v in ipairs(F.foes_near(x, 12)) do
            local vk = key(v)
            if not active("stoic", vk) and now() - (cur.last[vk] or 0) > 10000 then
                cur.last[vk] = now()
                local roll = math.random(1, 4)
                if roll == 1 then
                    if is_player(v) then
                        E.cast(v, "w7_haunted_rage", 10, 5000)
                    elseif not protected_creature(v) and F.hostile_to(v, x) then
                        local t = F.own_target(v, 10)
                        if t then
                            pcall(function() v:Attack(t, true) end)
                            cur.touched[key(v)] = v:GetGUID()
                        end
                    end
                elseif roll == 2 then
                    if is_player(v) then
                        E.cast(v, "w7_haunted_fear", 0, 3000)
                    else
                        pcall(function() v:MoveFleeing(x, 2000) end)
                    end
                elseif roll == 3 then
                    E.cast(v, "w7_itcher_gloom", -50, 5000)
                else
                    E.cast(v, "w7_itcher_bleed", math.max(1, cur.amt * 0.2), 6000)
                end
            end
        end
    end)
end, function(u, s, amt, d)
    begin("stoic", u, span(d, 90000), "w7_stoic")
end)

-- F34 Creeping Dread ------------------------------------------------------------------------------

def("creeping_dread", function(u, s, amt, d)
    local k = key(u)
    if active("contentment", k) then
        return
    end
    local ms = span(d, 90000)
    local st = begin("dread", u, ms, "w7_dread_mark")
    st.joy = now()
    st.despair = false
    every(u, "dread", 5000, function(x, cur)
        if not cur.despair and now() - cur.joy > 15000 then
            cur.despair = true
            E.cast(x, "w7_despair_dot", math.max(1, 10 + x:GetLevel()), 12000)
            tell(x, "Despair takes hold.")
        end
    end)
end, function(u, s, amt, d)
    begin("contentment", u, span(d, 90000), "w7_contentment")
end)

-- F35 Dread Gauge ---------------------------------------------------------------------------------

def("dread_gauge", function(u, s, amt, d)
    local st = begin("gauge", u, span(d, 120000), "w7_gauge_mark")
    st.m = 0
    st.amt = amt
end)

-- F36 Rage Meter ----------------------------------------------------------------------------------

def("rage_meter", function(u, s, amt, d)
    local st = begin("rage_meter", u, span(d, 120000), "w7_rage_mark")
    st.m = 0
    st.amt = amt
end)

-- F37 Orsted's Revulsion --------------------------------------------------------------------------

def("orsteds_revulsion", function(u, s, amt, d)
    if active("silver_tongue", key(u)) then
        return
    end
    local st = begin("revulsion", u, span(d, 90000), "w7_revulsion_mark")
    st.s, st.amt = s, amt
    st.beasts = st.beasts or {}
    st.on_end = function(x)
        for _, guid in pairs(st.beasts) do
            local c = find(guid, x)
            if c then
                pcall(function()
                    c:AttackStop()
                    c:MoveHome()
                end)
            end
        end
    end
    every(u, "revulsion", 3000, function(x, cur)
        for _, c in ipairs(x:GetCreaturesInRange(25, 0, 0, 1) or {}) do
            if c ~= x and not protected_creature(c) then
                if F.hostile_to(c, x) then
                    if math.random() < 0.2 then
                        pcall(function() c:MoveFleeing(x, 1500) end)
                    end
                end
            end
        end
    end)
end, function(u, s, amt, d)
    begin("silver_tongue", u, span(d, 90000), "w7_silver_tongue")
end)

-- F38 Witch's Scent -------------------------------------------------------------------------------

def("witchs_scent", function(u, s, amt, d)
    if active("scent_mask", key(u)) then
        return
    end
    local ms = span(d, 90000)
    local st = begin("scent", u, ms, "w7_scent_mark")
    st.s, st.amt = s, amt
    E.cast(u, "w7_scent_threat", 20, ms)
    E.cast(u, "w7_scent_detect", 10, ms)
    every(u, "scent", 3000, function(x, cur)
        for _, c in ipairs(x:GetCreaturesInRange(25, 0, 1, 1) or {}) do
            if not protected_creature(c) and F.hostile_to(c, x) then
                pcall(function() c:AddThreat(x, cur.amt * 0.5, 0) end)
            end
        end
    end)
end, function(u, s, amt, d)
    begin("scent_mask", u, span(d, 90000), "w7_scent_mask")
end)

-- F39 Beast Calling -------------------------------------------------------------------------------

def("beast_calling", function(u, s, amt, d)
    if active("wild_heart", key(u)) then
        return
    end
    local st = begin("beast", u, span(d, 90000), "w7_beast_mark")
    st.s, st.amt = s, amt
    st.called = {}
    every(u, "beast", 3000, function(x, cur)
        for _, c in ipairs(x:GetCreaturesInRange(20, 0, 0, 1) or {}) do
            if c ~= x and c:GetCreatureType() == 1 and not protected_creature(c)
                and F.hostile_to(c, x) then
                local ck = key(c)
                cur.called[ck] = c:GetGUID()
                if not F.fac(c, "beast", x:GetFaction()) then
                    goto continue_beast
                end
                c:MoveFollow(x, 2, 0)
                local v = x:GetVictim()
                if v and F.hostile_to(c, v) then
                    pcall(function() c:Attack(v, true) end)
                end
            end
            ::continue_beast::
        end
    end)
    st.on_end = function(x)
        for ck, guid in pairs(st.called) do
            local c = find(guid, x)
            if c then
                F.unfac(c, "beast")
                pcall(function() c:AttackStop() end)
                pcall(function() c:MoveHome() end)
            end
            st.called[ck] = nil
        end
    end
end, function(u, s, amt, d)
    begin("wild_heart", u, span(d, 90000), "w7_wild_heart")
end)

-- F40 Haint-Speaker -------------------------------------------------------------------------------

def("haint_speaker", function(u, s, amt, d)
    local st = begin("haint", u, span(d, 90000), "w7_haint_mark")
    st.s, st.amt = s, amt
    every(u, "haint", 3000, function(x, cur)
        for _, c in ipairs(x:GetCreaturesInRange(15, 0, 0, 1) or {}) do
            if c ~= x and c:GetCreatureType() == 6 and not protected_creature(c)
                and (F.hostile_to(c, x) or c:GetVictim() == x) then
                pcall(function()
                    if c:GetVictim() == x then
                        c:AttackStop()
                    end
                    c:ClearThreat(x)
                    c:MoveFleeing(x, 2000)
                end)
            end
        end
    end)
end)

-- F41 Spirit Bargain ------------------------------------------------------------------------------

def("spirit_bargain", function(u, s, amt, d)
    local ms = span(d, 90000)
    local st = begin("bargain", u, ms, "w7_bargain_mark")
    st.s, st.amt = s, amt
    st.mood = 0.2 + math.random() * 0.6
    st.asked = false
    if C.SPIRIT or C.WISP then
        local w = F.summon(u, C.SPIRIT or C.WISP, ms)
        if w then
            st.spirit = w:GetGUID()
        end
    end
    every(u, "bargain", 5000, function(x, cur)
        cur.mood = math.max(0.1, math.min(0.9, cur.mood + (math.random() - 0.5) * 0.2))
        local w = cur.spirit and find(cur.spirit, x)
        if w then
            w:MoveFollow(x, 2, 0)
        end
    end)
    st.on_end = function(x)
        local w = st.spirit and find(st.spirit, x)
        if w and not w:IsDead() then
            pcall(function() w:DespawnOrUnsummon(0) end)
        end
    end
end)

-- F42 Against Conscience --------------------------------------------------------------------------

def("against_conscience", function(u, s, amt, d)
    local st = begin("conscience", u, span(d, 90000), "w7_conscience_mark")
    st.s, st.amt = s, amt
    st.targets = {}
    every(u, "conscience", 3000, function(x, cur)
        for _, v in ipairs(F.all_near(x, 30)) do
            local vk = key(v)
            local looks = false
            if is_player(v) then
                local ok, sel = pcall(function() return v:GetSelection() end)
                if ok and sel and tostring(sel:GetGUID()) == tostring(x:GetGUID()) then
                    looks = true
                end
            end
            if v:GetVictim() == x then
                looks = true
            end
            if looks then
                cur.targets[vk] = now()
                if is_player(v) then
                    E.cast(v, "w7_conscience_heal", -30, 5000)
                    E.cast(v, "w7_conscience_threat", -100, 5000)
                else
                    -- The threat manager needs the aura on the victim, cast by the creature.
                    F.cast_on(v, x, "w7_conscience_detaunt", -100, 5000)
                end
            end
        end
    end)
end)

-- F43 Divine Punishment ---------------------------------------------------------------------------

def("divine_punishment", function(u, s, amt, d)
    local k = key(u)
    if active("feigned_calm", k) then
        return
    end
    local st = begin("divine", u, span(d, 90000), "w7_divine_mark")
    st.s, st.amt = s, amt
    every(u, "divine", 2000, function(x, cur)
        for _, c in ipairs(x:GetCreaturesInRange(25, 0, 1, 1) or {}) do
            if not protected_creature(c) and F.hostile_to(c, x) then
                local ok, threat = pcall(function() return c:GetThreat(x) end)
                if ok and threat and threat > 0 and x:IsInFront(c) and x:IsWithinLoS(c) then
                    E.cast(c, "w7_divine_stun", 0, 1000)
                    local dmg = math.min(cur.amt * 0.5, cur.amt * 0.1 + threat * 0.2)
                    E.cast(c, "nuke_holy", math.max(1, dmg))
                end
            end
        end
    end)
end, function(u, s, amt, d)
    begin("feigned_calm", u, span(d, 90000), "w7_feigned_calm")
end)

-- F44 Paranoia ------------------------------------------------------------------------------------

def("paranoia", function(u, s, amt, d)
    if active("trusting", key(u)) then
        return
    end
    begin("paranoia", u, span(d, 90000), "w7_paranoia_mark")
end, function(u, s, amt, d)
    begin("trusting", u, span(d, 90000), "w7_trusting")
end)

-- F45 Background Extra ----------------------------------------------------------------------------

def("background_extra", function(u, s, amt, d)
    local ms = span(d, 90000)
    local st = begin("background", u, ms, "w7_background_mark")
    st.s, st.amt = s, amt
    E.cast(u, "w7_background_threat", -50, ms)
    E.cast(u, "w7_background_detect", -10, ms)
    st.on_end = function(x)
        x:RemoveAura(E.SHAPE_ID.w7_background_threat)
        x:RemoveAura(E.SHAPE_ID.w7_background_detect)
    end
    every(u, "background", 2000, function(x, cur)
        for _, c in ipairs(x:GetCreaturesInRange(20, 0, 1, 1) or {}) do
            if not protected_creature(c) and c:GetVictim() == x then
                pcall(function()
                    c:AttackStop()
                    c:ClearThreat(x)
                end)
            end
        end
    end)
end)

-- F47 Two-Mouth Herb ------------------------------------------------------------------------------

def("two_mouth_herb", function(u, s, amt, d)
    local st = begin("two_mouth", u, span(d, 90000), "w7_two_mouth_mark")
    st.s, st.amt = s, amt
    st.selfkey = key(u)
    local partners = {}
    for _, v in ipairs(F.allies_near(u, 10)) do
        if is_player(v) then
            table.insert(partners, v)
        end
    end
    local partner = F.nearest(partners, u)
    if partner then
        st.partner = key(partner)
        st.partner_guid = partner:GetGUID()
        tell(u, "Share a meal with " .. partner:GetName() .. " at the same moment.")
    else
        tell(u, "Eat at the same moment as a partner for a blessing.")
    end
end)

-- F48 Ravenous Hunger -----------------------------------------------------------------------------

def("ravenous_hunger", function(u, s, amt, d)
    local st = begin("hunger", u, span(d, 90000), "w7_hunger_mark")
    st.s, st.amt = s, amt
    every(u, "hunger", 5000, function(x, cur)
        local fed = L.food[key(x)] and now() - L.food[key(x)] < 15000
        if not fed then
            F.hurt(x, math.max(1, cur.amt * 0.1))
            tell(x, "Hunger gnaws at you.")
        end
        for _, c in ipairs(x:GetCreaturesInRange(10, 0, 0, 1) or {}) do
            if c ~= x and F.hostile_to(c, x) and not protected_creature(c)
                and math.random() < 0.3 then
                pcall(function()
                    c:AttackStop()
                    c:MoveRandom(3)
                    c:EmoteState(7) -- eat
                end)
            end
        end
    end)
end, function(u, s, amt, d)
    begin("feast", u, span(d, 90000), "w7_feast")
end)

-- F49 Guide's Lantern -----------------------------------------------------------------------------

def("guides_lantern", function(u, s, amt, d)
    local st = begin("lantern", u, span(d, 90000), "w7_lantern_mark")
    st.s, st.amt = s, amt
end)

-- Chat ----------------------------------------------------------------------------------------------

function F.word_spirit(u, st, what)
    if what == "heal" then
        F.heal(u, u, st.amt * 0.5)
    elseif what == "hurt" then
        F.hurt(u, st.amt * 0.15)
    elseif what == "strong" then
        E.cast(u, "w7_mystery_boon", 10, 10000)
    elseif what == "weak" then
        E.cast(u, "w7_witnessed_down", -10, 10000)
    elseif what == "fast" then
        E.cast(u, "speed", 20, 10000)
    elseif what == "slow" then
        E.cast(u, "slow", 20, 10000)
    else
        E.cast(u, "hit_chance", 5, 10000)
    end
    tell(u, "Your words come a little true.")
end

local PHRASES = {
    { "i'm fine", "heal" }, { "i am fine", "heal" }, { "i'm doomed", "hurt" },
    { "i am doomed", "hurt" }, { "i'm strong", "strong" }, { "i am strong", "strong" },
    { "i'm weak", "weak" }, { "i am weak", "weak" }, { "i'm fast", "fast" },
    { "i'm slow", "slow" }, { "i'm lucky", "lucky" },
}

function F.chat(p, msg, kind)
    if type(msg) ~= "string" or not F.chat_live() then
        return true
    end
    local k = key(p)
    local low = string.lower(msg)
    -- Recent lines for Voice Thief (only while somebody carries it). A line Wordless Shield
    -- blocks is not stored: the bearer did not say it.
    -- Only open say/yell and party/raid lines are kept: whispers, guild and channel talk are
    -- private and are never republished by Voice Thief.
    if next(S.voice_thief) and not active("wordless", k)
        and (kind == C.SAY or kind == C.YELL or kind == 2 or kind == 3)
        and #msg >= 3 and #msg <= 120 then
        table.insert(L.lines, { text = msg:sub(1, 120), guid = p:GetGUID(), t = now(),
            map = p:GetMapId(), x = p:GetX(), y = p:GetY() })
        if #L.lines > 20 then
            table.remove(L.lines, 1)
        end
    end
    -- Wordless Shield stops the bearer's own lines.
    if active("wordless", k) then
        return false, msg
    end
    -- Word-Spirit.
    local ws = active("word", k)
    if ws then
        for _, phrase in ipairs(PHRASES) do
            if low:find(phrase[1], 1, true) then
                if not ws.cd[phrase[1]] or now() >= ws.cd[phrase[1]] then
                    ws.cd[phrase[1]] = now() + 5000
                    later(p, 1, function(x)
                        if active("word", key(x)) == ws then
                            F.word_spirit(x, ws, phrase[2])
                        end
                    end)
                end
                break
            end
        end
    end
    -- Forbidden Words.
    local fw = active("forbidden", k)
    if fw and (low:find(fw.secret, 1, true) or (fw.brewer_name and low:find(fw.brewer_name, 1, true))) then
        if not F.cooling(p, "forbidden", 4000) then
            later(p, 1, function(x)
                if active("forbidden", key(x)) ~= fw then
                    return
                end
                E.cast(x, "w7_heart_squeeze", 0, 1000)
                F.hurt(x, fw.amt * 0.1)
                tell(x, "The forbidden word squeezes your heart.")
            end)
        end
    end
    -- Deepest Fear.
    local df = active("deep_fear", k)
    if df then
        for _, word in ipairs(C.FEAR_WORDS) do
            if low:find(word, 1, true) then
                later(p, 1, function(x)
                    if active("deep_fear", key(x)) ~= df then
                        return
                    end
                    finish("deep_fear", key(x), x, "named")
                    tell(x, "You named your fear and the hold breaks.")
                end)
                break
            end
        end
    end
    -- Backward Name.
    local bw = active("backward", k)
    if bw and low:gsub("%s+", "") == F.rev(bw.name) then
        later(p, 1, function(x)
            finish("backward", key(x), x, "named")
            tell(x, "Your name runs forward again.")
        end)
    end
    -- True-Name Seal: anyone who says the sealed unit's name nearby frees it.
    if next(S.seal) then
        for tk, st in pairs(S.seal) do
            local t = find(st.guid, p)
            if t and p:GetMapId() == t:GetMapId() and low:find(string.lower(st.tname), 1, true)
                and p:GetDistance(t) <= 40 then
                later(t, 1, function(x)
                    finish("seal", tk, x, "named")
                    tell(p, "The true name is spoken and the seal breaks.")
                end)
            end
        end
    end
    -- Yuki-onna's Secret: speaking breaks the silence.
    local yk = active("yuki", k)
    if yk then
        later(p, 1, function(x)
            if not active("yuki", key(x)) then
                return
            end
            for _, v in ipairs(F.foes_near(x, 8)) do
                E.cast(v, "nuke_frost", math.max(1, yk.amt * 0.5))
            end
            finish("yuki", key(x), x, "spoken")
            tell(x, "The silence breaks in a burst of frost.")
        end)
    end
    -- Recited Verse.
    local rv = active("verse", k)
    if rv then
        local words = { "light", "wind", "silence" }
        for _, w in ipairs(words) do
            if low:find(w, 1, true) and not F.cooling(p, "verse:" .. w, 5000) then
                later(p, 1, function(x)
                    if active("verse", key(x)) ~= rv then
                        return
                    end
                    if w == "light" then
                        F.heal(x, x, rv.amt * 0.5)
                    else
                        local t = x:GetTypeId() == 4 and x:GetSelection() or x:GetVictim()
                        if not t or not F.hostile_to(x, t) then
                            t = F.nearest_foe(x, 20)
                        end
                        if t and not active("deaf_ear", key(t)) then
                            if w == "wind" then
                                E.knock(t, rv.s, { source = F.where(x) }, 1)
                            else
                                E.cast(t, "w7_deep_fear_silence", 0, 3000)
                            end
                        end
                    end
                end)
                break
            end
        end
    end
    -- Summoned by Verse: a /say line calls a spirit.
    local sv = active("summon_verse", k)
    if sv and kind == C.SAY and #msg >= 4 and now() >= (sv.cd or 0) then
        sv.cd = now() + 8000
        later(p, 1, function(x)
            if active("summon_verse", key(x)) ~= sv then
                return
            end
            local w = F.summon(x, C.SPIRIT or C.WISP, 15000)
            if w then
                -- The line's length sets its strength: a short line calls half the brew's tier, a
                -- long one (60+ letters) half again. Stats and its holy verse come from wave 8's
                -- summon kit; without that file, the old fixed health.
                local s = (sv.s or 3) * math.min(1.5, 0.5 + #msg / 60)
                if type(E.summon_kit) ~= "function"
                    or not E.summon_kit(w, x, { kind = "verse", ally = true, s = s, ms = 15000 }) then
                    w:SetMaxHealth(math.min(1000, 200 + #msg * 20))
                    w:SetHealth(w:GetMaxHealth())
                end
                local v = x:GetVictim()
                if v and F.hostile_to(w, v) then
                    pcall(function() w:Attack(v, true) end)
                end
                tell(x, "A verse-spirit answers your line.")
            end
        end)
    end
    -- Rust Voice: a speaker near the bearer spreads rust and slowness.
    if next(S.rust) then
        for rk, st in pairs(S.rust) do
            local bearer = find(st.guid, p)
            if bearer and p:GetMapId() == bearer:GetMapId() and p:GetDistance(bearer) <= 15
                and not F.cooling(p, "rust:" .. rk, 5000) then
                later(p, 1, function(x)
                    if active("rust", rk) ~= st then
                        return
                    end
                    for _, v in ipairs(F.foes_near(x, 8)) do
                        E.cast(v, "w7_rust_slow", -20, 6000)
                        E.cast(v, "dot_nature", math.max(1, st.amt * 0.2), 6000)
                    end
                end)
            end
        end
    end
    -- Spirit Bargain: a polite word asks the spirit to act.
    if next(S.bargain) then
        for bk, st in pairs(S.bargain) do
            local bearer = find(st.guid, p)
            local w = st.spirit and find(st.spirit, p)
            if bearer == p and w and p:GetDistance(w) <= 20 and not st.asked
                and (low:find("please", 1, true) or low:find("aid me", 1, true) or low:find("help me", 1, true)) then
                st.asked = true
                later(p, 1, function(x)
                    if active("bargain", key(x)) == st then
                        F.bargain_ask(x, st, bearer, w)
                    end
                end)
            end
        end
    end
    -- Garbled Tongue and Verse Tongue rewrite the bearer's own line.
    local gb = active("garbled", k)
    if gb then
        msg = F.garble(msg, gb.mode)
    end
    if active("verse_tongue", k) then
        msg = F.verse(msg)
    end
    return true, msg
end

function F.chat_wrap(p, msg, kind)
    local ok, allow, out = pcall(F.chat, p, msg, kind)
    if not ok then
        log("chat: " .. tostring(allow))
        return true
    end
    if allow == false then
        return false, out
    end
    if type(out) == "string" then
        return true, out
    end
    return true
end

-- Emotes -------------------------------------------------------------------------------------------

function F.bargain_ask(p, st, bearer, w)
    st.asked = false
    if math.random() <= st.mood then
        local v = bearer and bearer:GetVictim()
        if v and F.hostile_to(w, v) then
            pcall(function() w:Attack(v, true) end)
            tell(p, "The spirit accepts the bargain.")
        else
            tell(p, "The spirit waits for a foe.")
        end
    else
        tell(p, "The spirit refuses and fades.")
        if w and not w:IsDead() then
            pcall(function() w:DespawnOrUnsummon(0) end)
        end
        if bearer then
            finish("bargain", key(bearer), bearer, "refused")
        end
    end
end

function F.on_emote(p, te, targetGuid)
    local k = key(p)
    -- Wordless Shield: the visual emote cannot be blocked by ALE, but none of this file's emote
    -- effects respond to the bearer's own gesture while the shield holds.
    if active("wordless", k) then
        return
    end
    -- Satire Blisters and Praise-Song: the state is on the emote's target, not the emoter.
    local victim = targetGuid and find(targetGuid, p) or nil
    if victim then
        local sat = active("satire", key(victim))
        if sat and C.MOCKING[te] and F.hostile_to(p, victim) then
            later(victim, 1, function(x)
                if active("satire", key(x)) ~= sat then
                    return
                end
                F.hurt(x, math.max(1, sat.amt * 0.15))
                tell(x, "Mockery raises blisters.")
            end)
        end
        local pra = active("praise", key(victim))
        if pra and not C.MOCKING[te] and F.friendly_to(p, victim) then
            later(victim, 1, function(x)
                if active("praise", key(x)) ~= pra then
                    return
                end
                F.heal(p, x, math.max(1, pra.amt * 0.1))
            end)
        end
    end
    -- Comic Relief: a joke emote refreshes the window.
    local cm = active("comic", k)
    if cm and C.JOKING[te] then
        cm.window = now() + 8000
    end
    -- Applause Power: the state is on the player being cheered at.
    local ap = victim and active("applause", key(victim)) or nil
    if ap and C.CHEERING[te] and F.friendly_to(p, victim) then
        later(victim, 1, function(x)
            if active("applause", key(x)) ~= ap then
                return
            end
            ap.stacks = math.min(10, ap.stacks + 1)
            E.cast(x, "w7_applause_power", ap.stacks * 2, 5000)
            F.show(x, "w7_applause_mark", ap.stacks)
        end)
    end
    -- Muscle Mystery: stand still and flex.
    local mm = active("muscle", k)
    if mm and te == C.FLEX and is_player(p) then
        local ok, moving = pcall(function() return p:IsMoving() end)
        if ok and not moving and not F.cooling(p, "muscle", 3000) then
            later(p, 1, function(x)
                if active("muscle", key(x)) ~= mm then
                    return
                end
                -- Open world only: instance and battleground doors gate encounters and events.
                local m = x:GetMap()
                local instanced = not m or m:IsDungeon() or m:IsRaid() or m:IsBattleground()
                    or m:IsArena()
                local go = (not instanced) and x:GetNearestGameObject(5, 0, 0) or nil
                if go then
                    local name = go:GetName():lower()
                    -- Only a door or a button is touched: never a quest trap or other scenery object
                    -- (GameObject:Despawn would take it out for its respawn window).
                    if name:find("door", 1, true) or name:find("gate", 1, true)
                        or name:find("button", 1, true) or name:find("portcullis", 1, true) then
                        local used = pcall(function() go:UseDoorOrButton() end)
                        if used then
                            tell(x, "A small piece of the world bends your way.")
                            return
                        end
                    end
                end
                E.cast(x, "w7_mystery_boon", 20, 6000)
                tell(x, "Your flex bends the next blow your way.")
            end)
        end
    end
    -- Creeping Dread: joy pushes despair back.
    for dk, st in pairs(S.dread) do
        local bearer = find(st.guid, p)
        if bearer == p and C.JOY[te] then
            st.joy = now()
            st.despair = false
            p:RemoveAura(E.SHAPE_ID.w7_despair_dot)
            tell(p, "A little joy pushes the dread back.")
        end
    end
    -- Rage Meter: a rude emote at the bearer feeds the bearer's meter.
    local rm = victim and active("rage_meter", key(victim)) or nil
    if rm and te == C.RUDE then
        later(victim, 1, function(x) F.rage_gain(x, rm, 2) end)
    end
    -- Haint-Speaker: shoo an undead away.
    local hs = active("haint", k)
    if hs and te == C.SHOO and targetGuid then
        local c = find(targetGuid, p)
        if c and is_creature(c) and c:GetCreatureType() == 6 and not protected_creature(c)
            and (F.hostile_to(c, p) or c:GetVictim() == p)
            and p:GetMapId() == c:GetMapId() and p:GetDistance(c) <= 20 then
            later(c, 1, function(x)
                local dx, dy = x:GetX() - p:GetX(), x:GetY() - p:GetY()
                local d = math.max(1, math.sqrt(dx * dx + dy * dy))
                pcall(function() x:MoveTo(0, x:GetX() + dx / d * 8, x:GetY() + dy / d * 8, x:GetZ(), true) end)
                tell(p, "The dead shuffles aside.")
            end)
        end
    end
    -- Spirit Bargain: the right gesture.
    for bk, st in pairs(S.bargain) do
        local bearer = find(st.guid, p)
        local w = st.spirit and find(st.spirit, p)
        if bearer == p and w and not st.asked and (te == C.BOW or te == C.KNEEL or te == C.PRAY) then
            st.asked = true
            later(p, 1, function(x)
                if active("bargain", key(x)) == st then
                    F.bargain_ask(x, st, bearer, w)
                end
            end)
        end
    end
end

RegisterPlayerEvent(24, function(_, player, te, emoteNum, targetGuid)
    if player and F.emote_live() then
        local ok, err = pcall(F.on_emote, player, te, targetGuid)
        if not ok then
            log("emote: " .. tostring(err))
        end
    end
end)

-- F35/F36 damage and rage tracking ----------------------------------------------------------------

function F.rage_gain(u, st, n)
    if active("rage_meter", key(u)) ~= st then
        return
    end
    st.m = st.m + n
    local id = E.SHAPE_ID.w7_rage_mark
    local a = u:GetAura(id)
    if a then
        a:SetStackAmount(math.max(1, math.min(10, st.m)))
    end
    if st.m >= 10 then
        st.m = 0
        E.cast(u, "w7_rage_power", 25, 10000)
        E.cast(u, "melee_haste", 20, 10000)
        tell(u, "Your rage erupts into power.")
    end
end

function F.gauge_gain(u, st, amount)
    if active("gauge", key(u)) ~= st then
        return
    end
    st.m = st.m + math.max(1, math.floor((amount or 0) / math.max(1, u:GetMaxHealth()) * 10))
    local id = E.SHAPE_ID.w7_gauge_mark
    local a = u:GetAura(id)
    if a then
        a:SetStackAmount(math.max(1, math.min(10, st.m)))
    end
    if st.m >= 10 then
        st.m = 0
        if math.random() < 0.5 then
            E.cast(u, "w7_dread_virtue", 20, 15000)
            tell(u, "Your resolve hardens into a virtue.")
        else
            E.cast(u, "w7_dread_affliction", math.max(1, st.amt * 0.3), 8000)
            E.cast(u, "fear", 0, 2000)
            tell(u, "Your resolve cracks into an affliction.")
        end
    end
end

-- Damage rewrite -----------------------------------------------------------------------------------

E.on_damage(function(attacker, victim, amount)
    if not attacker or not victim or not amount or amount <= 0 or not F.damage_live() then
        return
    end
    -- F18 True-Name Seal: the sealed unit cannot die while the seal holds.
    local seal = active("seal", key(victim))
    if seal and amount >= victim:GetHealth() then
        return math.max(0, victim:GetHealth() - 1)
    end
    -- F25 Comic Relief: accepted damage becomes slapstick.
    local comic = active("comic", key(victim))
    if comic and now() <= comic.window then
        return 1
    end
    -- F6 Borrowed Allegiance: the bearer takes the faction of what it hits.
    local borrowed = active("borrowed", key(attacker))
    if borrowed and attacker ~= victim and not F.cooling(attacker, "borrowed", 1500) then
        local vg = victim:GetGUID()
        later(attacker, 1, function(x)
            if active("borrowed", key(x)) ~= borrowed then
                return
            end
            local v = find(vg, x)
            if v and not v:IsDead() then
                F.fac(x, "borrowed", v:GetFaction())
                tell(x, "You feel a borrowed allegiance.")
            end
        end)
    end
    -- F35 Dread Gauge.
    if next(S.gauge) then
        local g = active("gauge", key(victim))
        if g then
            later(victim, 1, function(x)
                if active("gauge", key(x)) == g then
                    F.gauge_gain(x, g, amount)
                end
            end)
        end
    end
    -- F36 Rage Meter.
    if next(S.rage_meter) then
        local r = active("rage_meter", key(victim))
        if r then
            later(victim, 1, function(x)
                if active("rage_meter", key(x)) == r then
                    F.rage_gain(x, r, 1)
                end
            end)
        end
    end
    -- F39 Beast Calling: harming a called beast breaks that call, whoever lands the blow.
    if next(S.beast) then
        local vk = key(victim)
        for bk, bst in pairs(S.beast) do
            if bst.called[vk] then
                local bearer = find(bst.guid, victim)
                if bearer then
                    later(bearer, 1, function(x)
                        if active("beast", bk) ~= bst then
                            return
                        end
                        finish("beast", bk, x, "beast harmed")
                        tell(x, "The call breaks as a called beast is harmed.")
                    end)
                end
            end
        end
    end
    -- F49 Guide's Lantern: an undead's killing blow lays it to rest instead.
    if is_creature(victim) and victim:GetCreatureType() == 6 and not protected_creature(victim) then
        local lantern = active("lantern", key(attacker))
        if lantern and amount >= victim:GetHealth() then
            local vg = victim:GetGUID()
            later(attacker, 1, function(x)
                local v = find(vg, x)
                if v and not v:IsDead() then
                    pcall(function() v:DespawnOrUnsummon(0) end)
                    tell(x, "The restless dead find rest.")
                end
            end)
            return 0
        end
    end
    -- F24 Wordless Shield: damage to the bearer's nearby allies comes out of its pool.
    if next(S.wordless) then
        for _, st in pairs(S.wordless) do
            local b = find(st.guid, victim)
            if b and b ~= victim and b:GetMapId() == victim:GetMapId()
                and b:GetDistance(victim) <= 8 and st.pool and st.pool > 0
                and F.friendly_to(b, victim) and not F.hostile_to(b, victim) then
                local absorb = math.min(st.pool, amount)
                st.pool = st.pool - absorb
                if absorb > 0 then
                    return amount - absorb
                end
            end
        end
    end
    -- F45 Background Extra ends when the bearer deals damage.
    if next(S.background) then
        local bg = active("background", key(attacker))
        if bg then
            later(attacker, 1, function(x)
                finish("background", key(x), x, "acted")
            end)
        end
    end
end)

-- Heal rewrite -------------------------------------------------------------------------------------

E.on_heal(function(healer, receiver, gain)
    if not healer or not receiver or not gain or gain <= 0 or not F.heal_live() then
        return
    end
    -- F44 Paranoia: hostile-player help fails; friendly-player help remains valid. Trusting makes it stronger.
    if active("paranoia", key(receiver)) and healer ~= receiver and is_player(healer)
        and F.hostile_to(healer, receiver) then
        tell(receiver, "Paranoia refuses the helping hand.")
        return 0
    end
    if active("trusting", key(receiver)) and healer ~= receiver and is_player(healer) then
        return math.floor(gain * 1.3)
    end
    -- F42 Against Conscience: a targeted healer's heal on someone else fails and bites back.
    -- The state lives on the bearer, so every bearer's marked targeters are checked here.
    if next(S.conscience) and receiver ~= healer and is_player(healer) then
        local hk = key(healer)
        for _, cs in pairs(S.conscience) do
            if cs.targets[hk] and now() - cs.targets[hk] < 6000 then
                F.hurt(healer, gain * 0.25)
                tell(healer, "Your conscience turns the healing aside.")
                return 0
            end
        end
    end
    -- F48 Ravenous Hunger's Feast ward: eating and drinking restore double.
    if active("feast", key(receiver)) and L.food[key(receiver)] and now() - L.food[key(receiver)] < 15000 then
        return math.floor(gain * 2)
    end
    -- F45 Background Extra ends when the bearer heals.
    if next(S.background) then
        local bg = active("background", key(healer))
        if bg then
            later(healer, 1, function(x)
                finish("background", key(x), x, "acted")
            end)
        end
    end
end)

-- Aura apply --------------------------------------------------------------------------------------

function F.on_aura(unit, au)
    local dread = next(S.dread) ~= nil
    local para = next(S.paranoia) ~= nil
    local feeding = next(S.hunger) ~= nil or next(S.feast) ~= nil or next(S.two_mouth) ~= nil
    if not (dread or para or feeding) then
        return
    end
    local k = key(unit)
    local id = au:GetAuraId()
    -- Food and drink tracking for Ravenous Hunger and Two-Mouth Herb.
    local info = type(GetSpellInfo) == "function" and GetSpellInfo(id) or nil
    if info then
        local ok, specific = pcall(function() return info:GetSpellSpecific() end)
        if ok and C.FOOD[specific] then
            L.food[k] = now()
            L.eat[k] = now()
            local tm = active("two_mouth", k)
            if tm then
                -- Wait past the two-second window before calling a late bite a miss.
                later(unit, 2500, function(x)
                    if active("two_mouth", key(x)) == tm then
                        F.two_mouth_check(x, tm)
                    end
                end)
            end
        end
        -- Creeping Dread eats contentment buffs (food and drink).
        if active("dread", k) and ok and C.FOOD[specific] then
            au:Remove()
            tell(unit, "Dread spoils your contentment.")
            return
        end
        -- Paranoia: positive auras from another hostile player fail.
        if active("paranoia", k) and ok and info:IsPositive() then
            local caster = au:GetCasterGUID()
            local cp = caster and type(GetPlayerByGUID) == "function" and GetPlayerByGUID(caster) or nil
            -- Only another player's help fails; creature/NPC/pet auras are left alone.
            if cp and tostring(cp:GetGUID()) ~= tostring(unit:GetGUID())
                and F.hostile_to(cp, unit) then
                au:Remove()
                tell(unit, "The helping spell slides away.")
                return
            end
        end
    end
end

RegisterPlayerEvent(64, function(_, player, au)
    if player and au then
        local ok, err = pcall(F.on_aura, player, au)
        if not ok then
            log("aura apply: " .. tostring(err))
        end
    end
end)
RegisterAllCreatureEvent(5, function(_, creature, au)
    if creature and au then
        local ok, err = pcall(F.on_aura, creature, au)
        if not ok then
            log("creature aura apply: " .. tostring(err))
        end
    end
end)

function F.two_mouth_check(unit, st)
    if not active("two_mouth", st.selfkey) then
        return
    end
    local a = L.eat[st.selfkey]
    local b = st.partner and L.eat[st.partner]
    if not a then
        return
    end
    if b and math.abs(a - b) <= 2000 then
        F.heal(unit, unit, st.amt)
        E.cast(unit, "w7_two_mouth_blessing", 30, 20000)
        local partner = st.partner and find(st.partner_guid, unit)
        if partner then
            F.heal(partner, partner, st.amt)
            E.cast(partner, "w7_two_mouth_blessing", 30, 20000)
            tell(partner, "The shared meal blesses you both.")
        end
        tell(unit, "The shared meal blesses you both.")
        finish("two_mouth", st.selfkey, unit, "shared")
        if st.partner then
            finish("two_mouth", st.partner, partner, "shared")
        end
    else
        E.cast(unit, "w7_two_mouth_sickness", math.max(1, st.amt * 0.3), 8000)
        local partner = st.partner and find(st.partner_guid, unit)
        if partner then
            E.cast(partner, "w7_two_mouth_sickness", math.max(1, st.amt * 0.3), 8000)
            tell(partner, "One bite came late and you both sicken.")
        end
        tell(unit, "One bite came late and you both sicken.")
        finish("two_mouth", st.selfkey, unit, "late")
        if st.partner then
            finish("two_mouth", st.partner, partner, "late")
        end
    end
end

-- Spell cast (F5 Lotus Forgetting) -----------------------------------------------------------------

RegisterPlayerEvent(5, function(_, player, spell, skipCheck)
    if not player or not spell or next(S.lotus) == nil then
        return
    end
    local ok, id = pcall(function() return spell:GetEntry() end)
    if ok and id and C.PORTALS[id] and active("lotus", key(player)) then
        pcall(function() spell:Cancel() end)
        tell(player, "The way home slips from your mind.")
    end
end)

-- Kills (F32 Haunted Smoke) ------------------------------------------------------------------------

RegisterPlayerEvent(7, function(_, killer, killed)
    if not killer or not killed or next(S.haunted) == nil then
        return
    end
    local ok, err = pcall(function()
        for _, st in pairs(S.haunted) do
            local bearer = find(st.guid, killed)
            if bearer and bearer:GetMapId() == killed:GetMapId() and bearer:GetDistance(killed) <= 30 then
                st.mood = ({ "rage", "fear", "grief" })[math.random(1, 3)]
                tell(killer, "The smoke takes the last feeling of " .. killed:GetName() .. ".")
            end
        end
    end)
    if not ok then
        log("kill: " .. tostring(err))
    end
end)

-- Login, logout, death, resurrect, despawn and reload ----------------------------------------------

RegisterPlayerEvent(3, function(_, player) -- login: strip any aura left by an earlier session
    if player then
        pcall(F.clean_unit, player, "login")
    end
end)
RegisterPlayerEvent(4, function(_, player) -- logout
    if player then
        pcall(F.clean_unit, player, "logout")
    end
end)
RegisterPlayerEvent(6, function(_, _, killed) -- killed a player
    if killed then
        pcall(F.clean_unit, killed, "death")
    end
end)
RegisterPlayerEvent(8, function(_, _, killed) -- killed by a creature
    if killed then
        pcall(F.clean_unit, killed, "death")
    end
end)
RegisterPlayerEvent(36, function(_, player) -- resurrect
    if player then
        pcall(F.clean_unit, player, "resurrect")
    end
end)
RegisterAllCreatureEvent(2, function(_, creature) -- creature removed
    if creature and (F.orig[key(creature)] or F.summons[key(creature)]) then
        pcall(F.clean_unit, creature, "despawn")
        F.summons[key(creature)] = nil
    end
end)
local STRIP = {}
for _, id in pairs(E.SHAPE_ID) do
    if id >= C.BASE and id <= C.BASE + 93 then
        table.insert(STRIP, id)
    end
end

local function strip_all()
    if type(GetPlayersInWorld) ~= "function" then
        return
    end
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

RegisterServerEvent(16, function() -- ALE state close (reload or shutdown)
    local ok, err = pcall(function()
        for _, p in ipairs(GetPlayersInWorld() or {}) do
            F.clean_unit(p, "reload")
        end
        F.clear_summons()
        F.restore_all()
        strip_all()
    end)
    if not ok then
        log("state close: " .. tostring(err))
    end
end)

-- A previous load may have left this block's auras on players; strip them now.
pcall(strip_all)

-- Chat hooks: say/yell (18), whisper (19), group (20), guild (21). Channel chat is left alone:
-- the bots use it heavily and nothing here needs to rewrite it.
RegisterPlayerEvent(18, function(_, p, msg, kind) return F.chat_wrap(p, msg, kind) end)
RegisterPlayerEvent(19, function(_, p, msg, kind) return F.chat_wrap(p, msg, kind) end)
RegisterPlayerEvent(20, function(_, p, msg, kind) return F.chat_wrap(p, msg, kind) end)
RegisterPlayerEvent(21, function(_, p, msg, kind) return F.chat_wrap(p, msg, kind) end)

-- Janitor: a despawned or out-of-sight unit can lose its end timer. Once a state is two
-- minutes past its end, end it (undoing its on_end) and drop it. Factions are released only
-- when no other state on that unit is still running.
CreateLuaEvent(function()
    local t = now()
    for eff, tbl in pairs(S) do
        local stale = {}
        for k, st in pairs(tbl) do
            if st.until_ and t > st.until_ + 120000 then
                table.insert(stale, k)
            end
        end
        for _, k in ipairs(stale) do
            local st = tbl[k]
            tbl[k] = nil
            local u = F.locate(st.guid, st.map, st.inst)
            if u then
                if st.on_end then
                    pcall(st.on_end, u, st, "stale")
                end
                local busy = false
                for eff2, tbl2 in pairs(S) do
                    local other = tbl2[k]
                    if eff2 ~= eff and other and other.until_ > t then
                        busy = true
                        break
                    end
                end
                if not busy then
                    F.unfac_all(u)
                end
            end
        end
    end
    -- Scratch tables keyed by GUID would otherwise live for the server's uptime.
    local cut = t - 600000
    for k, v in pairs(L.tell) do
        if v < cut then
            L.tell[k] = nil
        end
    end
    for k, v in pairs(L.food) do
        if v < cut then
            L.food[k] = nil
        end
    end
    for k, v in pairs(L.eat) do
        if v < cut then
            L.eat[k] = nil
        end
    end
    for k, v in pairs(L) do
        if type(k) == "string" and k:sub(1, 3) == "cd:" and type(v) == "number" and v < cut then
            L[k] = nil
        end
    end
end, 60000, 0)

log(string.format("loaded: %d effects of catalog section F, shapes %d-%d", #ROWS, C.BASE, C.BASE + 93))
