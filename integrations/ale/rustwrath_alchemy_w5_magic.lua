--[[
RustWrath alchemy, wave 5c: catalog section P, "Magic, abilities and brews". ALE (Eluna) Lua 5.2, live:
no core rebuild, no restart.

Design: docs/architecture/alchemy-essence-mixing.md. Effect list and verdicts:
.scratch/project-b/research/alchemy-effect-catalog.md and feasibility-L-Q-uniques-modifiers.md, section P.
Built: every GO and SIMPLIFY row except the ones below.
- P23 Fermentation is GO+C (client screen blur): wave 9.
- P24 Degenerate Fusion needs an engine change: a per-unit registry of the active shapes in
  rustwrath_alchemy_effects.lua's cast() (key, amount, expiry), so two can be merged and recast with
  E.cast at a summed duration. ALE cannot read an aura's amount, and the engine's removal timer cuts any
  aura this file would extend.
- P25 Dao Mark needs an engine change: E.apply would have to pass each effect's id and family through a
  strength hook (for example E.on_apply(fn(unit, effect_id, strength) -> new strength)); the shapes that
  reach the unit carry no essence.

How it plugs in (the engine's Extension API, end of rustwrath_alchemy_effects.lua):
- One data row per effect is appended to RUSTWRATH_ALCHEMY_DATA.effects; E.define gives the behaviour.
- Spell shapes are this file's fixed ids 859000-859099 (only 859000-859038 used). Never reuse or
  renumber an id; append new shapes at the end of the block.
- Damage and heal rewrites go through E.on_damage / E.on_heal only. Other hooks are registered once at
  load: player spell cast (5), player and creature spell damage (70, 11: observe only, they mark a hit
  for the damage hub), aura apply (64, creatures 5), aura remove (67, creatures 8), can use item (31),
  kill player (6), killed by creature (8), resurrect (36), login (3) and logout (4).

Rules kept throughout:
- Abilities are spells the player knows (Player:HasSpell): triggered casts, procs and item spells never
  count, are never locked and never fizzle. Spell:Cancel() runs only inside the player cast hook, where
  AC's Spell::_cast stops before power, reagents, cooldown and effects.
- A known spell is never removed or altered. "Forgetting" and "plucking" are locks (the cast is
  cancelled) that live in Lua and end with the effect, death, logout or a reload.
- Lent spells (Open Head, Bookmark, Inherited Diary, Past-Life Memory) are learned only when the player
  knows neither the spell nor any rank of its chain (world spell_ranks), are recorded in CharDB
  rw_alch2_w5_lent BEFORE they are learned, and are removed at the end, at death, at resurrection, at
  the next login, and for everyone online when this script loads.
- Copies (Copycat Eye) only cast player abilities the source player knows, harmful, with no dummy,
  script, trigger, summon, movement or charm effect; a creature's spell is never cast by anyone: its
  copy is a plain hit of its school.
- Cooldown resets only for cooldowns of 30 s or less; power refunds are capped at 25% of the pool.
- Self-damage is a labelled self-cast nuke (no kill credit), capped and never lethal for any unit.
- Echoes and copies only hit units hostile to their source; never neutral or friendly NPCs, and a player
  never deals a raw hit to a player of its own side.
- Every shape is cast with a positive duration; delayed casts check that their effect still runs.
- Ward forms that are buffs land only on the drinker or the brewer's own side (never a foe in a splash).
- Server-wide hooks return at once while no unit is under an effect that needs them.

Changed meanings (the catalog sentence could not be built as written):
- P2 Belgaer's Unremembering: ALE cannot start a cooldown; the last three abilities are forgotten
  (locked) for a few seconds instead. Creatures are silenced briefly.
- P6 Open Head: the brewer plucks (locks) the target's most recent ability when the target is hostile to
  the brewer; otherwise the brewer's (or the selected friend's) most recent ability is slipped in.
- P19 Lifespan Forge: "weapons" are a damage-done aura scaled to the buff time burned.
- P20 Notarised: ALE cannot list auras; the sealed effect is the longest-lasting aura on the unit that
  comes from its own or the brewer's spellbook.
- P21 Toxic Wellspring and P22 Pill Toxin: the engine has no toxicity counter (feasibility R8), so these
  two keep their own residue meter: each brew that lands on the unit while either effect runs adds one
  (decaying one per 15 s). "Weaker brews" are shorter: above the threshold the engine's own shapes last
  half as long. Nothing in the brew path is changed.
- P26 Twitch Trigger: only on-use trinkets with no charges and a cooldown of at least 10 s, and never
  while the player is casting.
- P27 Fumbled Pack: players at most 20 s; a creature is disarmed briefly instead.
]]

local E = RUSTWRATH_ALCHEMY_EFFECTS
local DATA = RUSTWRATH_ALCHEMY_DATA

local function log(text)
    PrintInfo("[alchemy w5 magic] " .. tostring(text))
end

if type(E) ~= "table" or type(E.define) ~= "function" or type(E.shape) ~= "function"
    or type(E.on_damage) ~= "function" or type(E.on_heal) ~= "function" or type(E.cast) ~= "function"
    or type(E.SHAPE_ID) ~= "table" or type(E.CLONE) ~= "table" or type(E.pct) ~= "function" then
    log("effect engine (rustwrath_alchemy_effects.lua) with the Extension API is not loaded: wave 5c skipped")
    return
end
if type(DATA) ~= "table" or type(DATA.effects) ~= "table" then
    log("RUSTWRATH_ALCHEMY_DATA.effects (rustwrath_alchemy_data.lua) is missing: wave 5c skipped")
    return
end

-- Constants ---------------------------------------------------------------------------------------

local function set_of(list)
    local t = {}
    for _, v in ipairs(list) do
        t[v] = true
    end
    return t
end

local C = {
    BASE = 859000,
    TRIGGER = 12999,
    DEBUFF = "(`Attributes` | 67108864 | 2147483648)", -- AURA_IS_DEBUFF | NO_AURA_CANCEL
    NOCANCEL = "(`Attributes` | 2147483648)",
    ALCH_LOW = 858000, ALCH_HIGH = 859999, -- every alchemy shape
    CORE_HIGH = 858199, -- the engine's own shapes and throws
    MANA = 0,
    MECHANICAL = 9, -- creature type
    TRINKETS = { 12, 13 }, -- EQUIPMENT_SLOT_TRINKET1/2
    ON_USE = 0, -- ITEM_SPELLTRIGGER_ON_USE
    CANT_DO_RIGHT_NOW = 39, -- EQUIP_ERR_CANT_DO_RIGHT_NOW
    REMOVE_BY_DISPEL = 3, -- AURA_REMOVE_BY_ENEMY_SPELL
    -- Not abilities: auto attack, auto shot, wand shoot, shoot.
    NOT_ABILITY = { [6603] = true, [75] = true, [5019] = true, [3018] = true },
    SCHOOL_INDEX = { [1] = 0, [2] = 1, [4] = 2, [8] = 3, [16] = 4, [32] = 5, [64] = 6 },
    NUKE = { [2] = "holy", [4] = "fire", [8] = "nature", [16] = "frost", [32] = "shadow" },
    STATS = { "Strength", "Agility", "Stamina", "Intellect", "Spirit" },
    -- Spell effects that make a spell unfit to lend, replay or copy: movement, summons, items, learning,
    -- skills, teleports, resurrection, pets, rituals, taxis, talents.
    BAD_EFFECTS = set_of({ 4, 5, 11, 12, 13, 14, 15, 16, 18, 24, 25, 26, 28, 29, 33, 34, 36, 39, 40, 41, 42,
        43, 44, 45, 46, 47, 50, 53, 54, 55, 56, 57, 59, 60, 66, 70, 71, 73, 74, 76, 81, 82, 83, 84, 85, 86, 94,
        95, 96, 97, 99, 100, 101, 102, 103, 104, 105, 106, 107, 109, 113, 116, 117, 118, 120, 123, 124, 127,
        130, 133, 134, 135, 138, 139, 140, 141, 145, 146, 147, 149, 150, 152, 153, 154, 155, 156, 157, 158,
        159, 160, 161, 162 }),
    -- Copies (cast by someone who does not know the spell) also skip scripted and triggering effects.
    COPY_BAD_EFFECTS = set_of({ 3, 32, 64, 77, 142, 148, 151 }),
    -- ... and charm, possession, vehicle, dummy and trigger auras.
    COPY_BAD_AURAS = set_of({ 2, 4, 6, 23, 42, 128, 177, 226, 236 }),
    -- Past-Life Memory: first ranks of other classes' mana spells (class id -> { id, expected name }).
    PAST = {
        [2] = { { 635, "Holy Light" }, { 19750, "Flash of Light" } },
        [3] = { { 1130, "Hunter's Mark" } },
        [5] = { { 585, "Smite" }, { 139, "Renew" }, { 589, "Shadow Word: Pain" } },
        [7] = { { 403, "Lightning Bolt" }, { 331, "Healing Wave" }, { 8042, "Earth Shock" } },
        [8] = { { 133, "Fireball" }, { 116, "Frostbolt" }, { 122, "Frost Nova" } },
        [9] = { { 686, "Shadow Bolt" }, { 172, "Corruption" }, { 348, "Immolate" } },
        [11] = { { 5176, "Wrath" }, { 774, "Rejuvenation" }, { 8921, "Moonfire" } },
    },
    -- Lifespan Forge: the engine's shapes that are only ever helpful.
    FORGE_KEYS = { "hot", "cast_haste", "spell_power", "spell_crit", "mana_regen", "absorb", "absorb_fire",
        "absorb_frost", "thorns_nature", "water_breathing", "water_walk", "feather_fall", "swim_speed" },
    LEND_MAX = 4, -- one lent spell for each of the four lending effects
}

-- Longest hard control a player gets per kind (ms).
local PCAP = { silence = 4000, forget = 12000, fumble = 20000 }

-- Shared tables: helper functions (F), ledgers (L), effect states (S).
local F = {}
local L = {
    recent = {}, -- player key -> { {id, name, t}... } distinct abilities, newest last (at most 8)
    locks = {}, -- player key -> { spell name -> until }
    pend = {}, -- attacker key -> { vk, f, t }: a spell hit the damage hub scales
    rscale = {}, -- player key -> { spell name -> until }: replayed spells hit at half
    dedupe = {}, -- creature key .. name -> time (one "cast" per spell per second)
    cname = {}, -- creature key -> name of the last spell it landed
    lent = {}, -- player key -> { spell id -> until }
    lent_effect = {}, -- player key -> { effect id -> spell id }
    res = {}, -- unit key -> { v, t }: brew residue (Toxic Wellspring, Pill Toxin)
    burst = {}, -- unit key -> time of the last brew counted
    cd = {}, -- unit key .. tag -> time (per-unit cooldowns)
    chain = {}, -- first spell id -> list of ranks (spell_ranks cache)
    trinket = {}, -- item entry -> true/false (no charges, real cooldown)
}
local S = setmetatable({}, { __index = function(t, k)
    local v = {}
    rawset(t, k, v)
    return v
end })

-- Small helpers -----------------------------------------------------------------------------------

local function now()
    return GetCurrTime()
end

local function key(u)
    return tostring(u:GetGUID())
end

local function pct(s, per, cap)
    return E.pct(s, per, cap)
end

-- A state's window: the base's duration, at least 2 s, at most `cap` (default 10 min).
local function span(d, cap)
    return math.floor(math.max(2000, math.min(d or 30000, cap or 600000)))
end

local function is_player(u)
    return u:GetTypeId() == 4
end

local function is_creature(u)
    return u:GetTypeId() == 3
end

local function is_trigger(u)
    return is_creature(u) and (u:GetEntry() == C.TRIGGER or u:IsTrigger())
end

local function has_bit(mask, b)
    return math.floor((mask or 0) / b) % 2 == 1
end

local function sid(k)
    return E.SHAPE_ID[k] or 0
end

function F.fetch(from, guid)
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

-- Runs fn(unit) on the unit's own update, `ms` from now (never inside the hook that asked).
local function later(u, ms, fn)
    u:RegisterEvent(function(_, _, _, x)
        local ok, err = pcall(fn, x)
        if not ok then
            log("timer: " .. tostring(err))
        end
    end, math.max(1, math.floor(ms)), 1)
end

-- A repeating poll per unit and tag; a new poll with the same tag replaces the old one. fn(unit, n)
-- returning false stops it; done(unit) runs when it stops.
local GEN = {}
local function every(u, tag, ms, total, fn, done)
    local k = key(u) .. ":" .. tag
    local gen = ((GEN[k] and GEN[k].gen) or 0) + 1
    GEN[k] = { gen = gen, until_ = now() + total + 10000 }
    local reps = math.max(1, math.floor(total / ms))
    local n = 0
    u:RegisterEvent(function(ev, _, _, x)
        local g = GEN[k]
        if not g or g.gen ~= gen then
            x:RemoveEventById(ev)
            return
        end
        n = n + 1
        local ok, r = pcall(fn, x, n)
        if not ok then
            log(tag .. ": " .. tostring(r))
        end
        if not ok or r == false or n >= reps then
            if not ok or r == false then
                x:RemoveEventById(ev)
            end
            GEN[k] = nil
            if done then
                local ok2, e2 = pcall(done, x)
                if not ok2 then
                    log(tag .. " end: " .. tostring(e2))
                end
            end
        end
    end, ms, reps)
end

local function tell(p, text)
    if p and is_player(p) then
        p:SendBroadcastMessage("|cffb07cff[Alchemy]|r " .. text)
    end
end

-- A per-unit cooldown: true while `tag` ran on the unit less than `ms` ago (else it starts now).
local function cooling(u, tag, ms)
    local ck = key(u) .. ":" .. tag
    local t = now()
    if L.cd[ck] and t - L.cd[ck] < ms then
        return true
    end
    L.cd[ck] = t
    return false
end

function F.spell_name(id)
    local info = GetSpellInfo(id)
    return info and info:GetName() or ("spell " .. tostring(id))
end

-- Shapes (fixed ids 859000 + n) ------------------------------------------------------------------

local function shape(n, k, from, aura_type, misc, school, name, icon, set)
    E.shape({ id = C.BASE + n, key = k, from = from, aura = aura_type, misc = misc, school = school, set = set,
        display = name and { name, icon } or nil })
end

local function aura(n, k, aura_type, misc, name, icon, harmful, extra)
    local set = { Attributes = harmful and C.DEBUFF or C.NOCANCEL, EffectAuraPeriod_1 = "0" }
    for col, v in pairs(extra or {}) do
        set[col] = v
    end
    shape(n, k, E.CLONE.self_aura, aura_type, misc, nil, name, icon, set)
end

aura(0, "w5m_mk_ward", 4, 0, "Magic Ward", "Spell_Holy_Restoration", false)
aura(1, "w5m_silence", 27, 0, "Spellsapped", "Spell_Holy_Silence", true, { Mechanic = "9" })
aura(2, "w5m_forget", 27, 0, "Unremembered", "Spell_Shadow_MindRot", true, { Mechanic = "9" })
-- MOD_POWER_COST_SCHOOL_PCT, every school: the percent is rerolled after each ability.
aura(3, "w5m_cost", 72, 127, "Scrambled Costs", "Spell_Arcane_ManaTap", true)
aura(4, "w5m_burden", 87, 127, "Mounting Burden", "Spell_Nature_Slow", true)
aura(5, "w5m_settle", 87, 127, "Settling Load", "Spell_Holy_SealOfWisdom", false)
aura(6, "w5m_rites", 79, 126, "Borrowed Rites", "Spell_Shadow_LifeDrain", false) -- magic schools
aura(7, "w5m_vessel", 85, 0, "Overflowing Vessel", "Spell_Arcane_Arcane02", false) -- mana per 5 s
aura(8, "w5m_heat", 79, 4, "Heat Sink", "Spell_Fire_Fire", false) -- fire damage done
aura(9, "w5m_forge", 79, 127, "Lifespan Forge", "Spell_Holy_BorrowedTime", false)
aura(10, "w5m_pastlife", 79, 127, "Old Reflexes", "INV_Misc_Book_06", false)
-- MOD_ATTACKER_SPELL_HIT_CHANCE on the magic schools: spells aimed at the unit miss more.
aura(11, "w5m_apt", 186, 126, "Aptitude Clash", "INV_Gizmo_02", false)
aura(12, "w5m_disarm", 67, 0, "Fumbled", "Ability_Warrior_Disarm", true, { Mechanic = "1" })
for i = 0, 4 do -- Bookmark: one MOD_STAT shape per stat
    aura(13 + i, "w5m_bm_stat" .. i, 29, i, "Bookmark: " .. C.STATS[i + 1], "INV_Misc_Book_09", false)
end

-- One marker (a dummy aura with the effect's name and icon) per effect: the bar shows what holds the
-- unit and for how long; stacks show meters. Fixed order: append only.
local MARKS = {
    { "spent", "Spent Spells", "Spell_Arcane_MindMastery", false },
    { "unremember", "Belgaer's Unremembering", "Spell_Shadow_MindRot", true },
    { "palindrome", "Sator Palindrome", "INV_Misc_Book_11", false },
    { "echo", "Maestro Echo", "Spell_Nature_Lightning", false },
    { "copycat", "Copycat Eye", "INV_Misc_Eye_01", false },
    { "copy_ready", "Copy Ready", "Spell_Arcane_Arcane01", false },
    { "pluck", "Open Head", "Spell_Shadow_Charm", true },
    { "lent", "Borrowed Spell", "INV_Misc_Note_01", false },
    { "diary", "Inherited Diary", "INV_Misc_Book_07", false },
    { "spin", "Spin Thinker", "Spell_Nature_Cyclone", false },
    { "sap", "Spellsap", "Spell_Shadow_ImpPhaseShift", true },
    { "dud", "Dud Cards", "INV_Misc_Note_02", true },
    { "heir", "Blood-Coughing Heir", "Spell_Shadow_DeathCoil", false },
    { "notarised", "Notarised", "Spell_Holy_SealOfRighteousness", false },
    { "wellspring", "Toxic Wellspring", "Spell_Nature_Poisoncleansingtotem", false },
    { "pill", "Pill Toxin", "Spell_Nature_CorrosiveBreath", true },
    { "twitch", "Twitch Trigger", "INV_Jewelry_Talisman_07", false },
    { "fumble", "Fumbled Pack", "Ability_Rogue_Disguise", true },
    { "heat_sink", "Heat Sink", "Spell_Fire_SoulBurn", false },
    { "vessel", "Overflowing Vessel", "Spell_Arcane_Arcane03", false },
}
for i, m in ipairs(MARKS) do
    aura(18 + i, "w5m_mk_" .. m[1], 4, 0, m[2], m[3], m[4])
end
-- 18 + #MARKS = 38: next free 859039.

-- Data rows ---------------------------------------------------------------------------------------
-- id (stable forever, at most 32 characters), anchor (the recipe idea's main essence; Blood -> life,
-- Fate -> chaos, Space -> motion, Void -> shadow, Sound -> mind). Texts travel over the addon
-- protocol: no ':' '|' ';' TAB and no commas.

local ROWS = {
    { id = "spent_spells", anchor = "mind", name = "Spent Spells", effect = "Each ability's first use is free and hits harder - then it stays locked until the effect ends", ward = "Free Echo - abilities you already used cost nothing but deal half", harmful = false },
    { id = "belgaers_unremembering", anchor = "mind", name = "Belgaer's Unremembering", effect = "Its last three abilities are forgotten for a few seconds", ward = "Belgaer's Recall - the cooldown of your most recent ability resets", harmful = true },
    { id = "sator_palindrome", anchor = "time", name = "Sator Palindrome", effect = "After five abilities they replay by themselves in reverse order at half strength", harmful = false },
    { id = "maestro_echo", anchor = "mind", name = "Maestro Echo", effect = "A hit you land is echoed by a smaller repeat a moment later", ward = "Dampening Hush - echoes on you fizzle", harmful = false },
    { id = "copycat_eye", anchor = "mind", name = "Copycat Eye", effect = "Watch a foe's ability three times or take it once - your next attack carries a copy of it", harmful = false },
    { id = "open_head", anchor = "mind", name = "Open Head", effect = "The brewer plucks a foe's latest ability out of its head - or slips one into a friend's", ward = "Locked Mind - your spellbook and memory cannot be edited", harmful = true },
    { id = "bookmark", anchor = "mind", name = "Bookmark", effect = "Borrow the stat profile or one ability of a nearby ally", harmful = false },
    { id = "inherited_diary", anchor = "life", name = "Inherited Diary", effect = "If an ally dies near you its last-used ability passes to you for a while", harmful = false },
    { id = "past_life_memory", anchor = "mind", name = "Past-Life Memory", effect = "You remember a past life and gain one ability of another class", harmful = false },
    { id = "spin_thinker", anchor = "motion", name = "Spin Thinker", effect = "Each full turn in place readies a short cooldown or winds up your next hit", harmful = false },
    { id = "spellsap", anchor = "mind", name = "Spellsap", effect = "Every spell it casts feeds a growing silence that locks it out of magic", harmful = true },
    { id = "dud_cards", anchor = "chaos", name = "Dud Cards", effect = "Each ability it uses may fire an empty dud", harmful = true },
    { id = "scrambled_costs", anchor = "chaos", name = "Scrambled Costs", effect = "Ability costs are rerolled after every use", ward = "Lucky Costs - costs only ever reroll downward", harmful = true },
    { id = "mounting_burden", anchor = "time", name = "Mounting Burden", effect = "Each ability it uses makes it take a little more damage - stacking", ward = "Settling Load - each ability you use makes you take a little less damage", harmful = true },
    { id = "borrowed_rites", anchor = "life", name = "Borrowed Rites", effect = "Spells hit much harder but every cast tears your body and burns mana by its cost", harmful = false },
    { id = "blood_coughing_heir", anchor = "life", name = "Blood-Coughing Heir", effect = "Each power you use costs health and a bloody cough - foes lose interest in you", harmful = false },
    { id = "overflowing_vessel", anchor = "mind", name = "Overflowing Vessel", effect = "Mana floods back absurdly fast - and a full pool burns you", ward = "Vent Valve - overflowing mana is wasted harmlessly", harmful = false },
    { id = "heat_sink", anchor = "heat", name = "Heat Sink", effect = "Each spell adds heat and fire power - too hot and you scorch - cold damage vents it", harmful = false },
    { id = "lifespan_forge", anchor = "time", name = "Lifespan Forge", effect = "Burn the time left on your buffs to forge raw striking power", harmful = false },
    { id = "notarised", anchor = "law", name = "Notarised", effect = "One aura on you is sealed - it cannot be dispelled and its timer stands still", harmful = false },
    { id = "toxic_wellspring", anchor = "decay", name = "Toxic Wellspring", effect = "While brew residue runs high every ability you use heals you", harmful = false },
    { id = "pill_toxin", anchor = "decay", name = "Pill Toxin", effect = "Each brew leaves residue - past a limit new brews fade fast and the residue burns", ward = "Purged Meridians - no residue builds on you", harmful = true },
    { id = "twitch_trigger", anchor = "chaos", name = "Twitch Trigger", effect = "Your on-use trinkets fire by themselves whenever they are ready", harmful = false },
    { id = "fumbled_pack", anchor = "shadow", name = "Fumbled Pack", effect = "It cannot use any items", harmful = true },
    { id = "aptitude_clash", anchor = "storm", name = "Aptitude Clash", effect = "Spells often miss you - but your own magic often fails near machines", harmful = false },
}

local SKIP, HARMFUL = {}, {}
do
    local have = {}
    for _, e in ipairs(DATA.effects) do
        have[e.id] = true
    end
    for _, r in ipairs(ROWS) do
        HARMFUL[r.id] = r.harmful
        if have[r.id] then
            SKIP[r.id] = true
            log("effect id '" .. r.id .. "' already exists: its row and behaviour are skipped")
        else
            table.insert(DATA.effects, r)
            have[r.id] = true
        end
    end
end

-- State -------------------------------------------------------------------------------------------
-- S[id][guid string] = { guid, until_, ... }. Ward flags live as S["f_<name>"].

-- keep: an effect already running on the unit is extended, not restarted (a smoke cloud reapplies
-- every 3 s). Returns the state and whether it was already running.
local function begin(id, u, ms, init, keep)
    local k = key(u)
    local old = S[id][k]
    if keep and old and not old.closed and old.until_ >= now() then
        old.until_ = math.max(old.until_, now() + ms)
        return old, true
    end
    if old and not old.closed then
        F.stop(id, u, old)
    end
    local st = init or {}
    st.guid = u:GetGUID()
    st.until_ = now() + ms
    S[id][k] = st
    return st, false
end

local function active(id, k)
    local t = rawget(S, id)
    local st = t and t[k]
    if st and not st.closed and st.until_ >= now() then
        return st
    end
    return nil
end

local function any(ids)
    for i = 1, #ids do
        local t = rawget(S, ids[i])
        if t and next(t) ~= nil then
            return true
        end
    end
    return false
end

local function rem(st)
    return math.floor(math.max(1000, st.until_ - now()))
end

local function has_flag(k, name)
    return active("f_" .. name, k) ~= nil
end

local function flag(u, name, ms)
    local st = begin("f_" .. name, u, ms)
    E.cast(u, "w5m_mk_ward", 0, ms)
    return st
end

-- Ends a state now: it is closed, dropped, and its on_end(unit, st) runs with the unit at hand.
function F.stop(id, u, st)
    if not st or st.closed then
        return
    end
    st.closed = true
    local t = rawget(S, id)
    local k = key(u)
    if t and t[k] == st then
        t[k] = nil
    end
    if st.on_end then
        local ok, err = pcall(st.on_end, u, st)
        if not ok then
            log(id .. " end: " .. tostring(err))
        end
    end
end

-- A poll while the state runs: fn(unit, st, n) every `period` ms; when the state's time is up, or the
-- unit dies, the poll ends it (F.stop).
local function watch(u, id, st, period, fn)
    local k = key(u)
    local stopped = false
    every(u, id, period, 3600000, function(x, n)
        if st.closed or S[id][k] ~= st then
            stopped = true
            return false
        end
        if st.until_ < now() then
            return false
        end
        if x:IsDead() then
            stopped = true
            F.stop(id, x, st)
            return false
        end
        local r = fn(x, st, n)
        if r == false then
            stopped = true
        end
        return r
    end, function(x)
        if not stopped and not st.closed and S[id][k] == st then
            F.stop(id, x, st)
        end
    end)
end

-- A state that only needs to end on time (no poll): the end runs from a timer.
local function expire(u, id, st)
    later(u, rem(st) + 50, function(x)
        if not st.closed and S[id][key(x)] == st and st.until_ <= now() + 100 then
            F.stop(id, x, st)
        end
    end)
end

-- The effect's marker; `stacks` sets a meter.
local function mark(u, id, ms, stacks)
    if not ms or ms < 250 or u:IsDead() then
        return
    end
    E.cast(u, "w5m_mk_" .. id, 0, math.floor(ms))
    if stacks then
        local a = u:GetAura(sid("w5m_mk_" .. id))
        if a then
            a:SetStackAmount(math.max(1, math.min(255, math.floor(stacks))))
        end
    end
end

local function unmark(u, id)
    u:RemoveAura(sid("w5m_mk_" .. id))
end

-- A shape cast with a positive duration only (a delayed cast never becomes permanent).
local function put(u, k, amount, ms)
    if not u or u:IsDead() or not ms or ms < 250 then
        return false
    end
    return E.cast(u, k, math.floor(amount + 0.5), math.floor(ms))
end

-- Emitting ------------------------------------------------------------------------------------------

-- While > 0, damage or healing is this file's own: its hub handlers skip it.
local EMIT = 0
-- The cap of the self-damage being dealt: the hub holds the landed hit to it (crits and damage-taken
-- auras included) and below the unit's health.
local EMIT_CAP
-- A synchronous replay or copy: { k = caster key, f = scale } while its CastSpell runs.
local CUR
-- While > 0, the player cast hook ignores casts (replays and copies are not abilities).
local REPLAYING = 0

-- Self-damage: the unit casts the school's nuke shape on itself (labelled, no kill credit). At most
-- `cap_pct` (default 15%) of its max health, never lethal for any unit.
function F.punish(u, school, amount, cap_pct)
    if not u or u:IsDead() then
        return
    end
    amount = math.floor(math.min(amount or 0, u:GetMaxHealth() * (cap_pct or 0.15), u:GetHealth() - 1))
    if amount < 1 then
        return
    end
    u:SetHealth(u:GetHealth() - amount)
end

function F.heal(u, amount)
    amount = math.floor(amount or 0)
    if not u or u:IsDead() or amount < 1 then
        return
    end
    EMIT = EMIT + 1
    local ok, err = pcall(E.cast, u, "heal", amount)
    EMIT = EMIT - 1
    if not ok then
        log("heal: " .. tostring(err))
    end
end

-- A plain hit from `a` on `v` (echoes, creature replays, copied creature spells): only when `a` may hit
-- `v` (F.may_hit). `school` is a school mask or nil (physical).
function F.strike(a, v, amount, school)
    amount = math.floor(amount or 0)
    if amount < 1 or not F.may_hit(a, v) then
        return false
    end
    EMIT = EMIT + 1
    local idx = school and C.SCHOOL_INDEX[school]
    local ok, err
    if idx and idx > 0 then
        ok, err = pcall(a.DealDamage, a, v, amount, false, idx)
    else
        ok, err = pcall(a.DealDamage, a, v, amount, false)
    end
    EMIT = EMIT - 1
    if not ok then
        log("strike: " .. tostring(err))
    end
    return ok
end

-- Relations -------------------------------------------------------------------------------------------

-- Who used the brew (the engine sets brew.by / brew.brewer), when someone else.
function F.brewer(u, brew)
    local g = brew and (brew.by or brew.brewer)
    if g and tostring(g) ~= key(u) then
        return F.fetch(u, g)
    end
    return nil
end

-- Is b hostile to a? Two players: different teams. Otherwise a hostile-only search from a.
function F.hostile(a, b)
    if not a or not b or key(a) == key(b) or a:GetMapId() ~= b:GetMapId() then
        return false
    end
    if is_player(a) and is_player(b) then
        local function pvp(p)
            return p:IsPvPFlagged() or p:IsFFAPvP() or p:GetBattlegroundId() ~= 0
        end
        return a:GetTeam() ~= b:GetTeam() and pvp(a) and pvp(b)
    end
    local d = a:GetDistance(b) + 2
    if d > 80 then
        return false
    end
    local bk = key(b)
    local list
    if is_player(b) then
        list = a:GetPlayersInRange(d, 1, 1)
    else
        list = a:GetCreaturesInRange(d, b:GetEntry(), 1, 1)
    end
    for _, v in ipairs(list or {}) do
        if key(v) == bk then
            return true
        end
    end
    return false
end

function F.friendly(a, b)
    if not a or not b then
        return false
    end
    if key(a) == key(b) then
        return true
    end
    if a:GetMapId() ~= b:GetMapId() then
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

-- Ward forms that are buffs: the drinker, or a unit the brewer sees as friendly (never a foe or a
-- neutral NPC caught in a warded splash).
function F.ally_only(u, brew)
    local g = brew and (brew.by or brew.brewer)
    if not g or tostring(g) == key(u) then
        return true
    end
    local b = F.fetch(u, g)
    return b ~= nil and F.friendly(b, u)
end

-- May `a` deal a raw hit to `v`? Alive, near, hostile; never two players of one side.
function F.may_hit(a, v)
    if not a or not v or v:IsDead() or a:IsDead() or key(a) == key(v) then
        return false
    end
    if a:GetMapId() ~= v:GetMapId() or a:GetDistance(v) > 50 then
        return false
    end
    if is_trigger(v) then
        return false
    end
    return F.hostile(a, v)
end

-- Abilities and the recent ledger --------------------------------------------------------------------

function F.ability_ok(id)
    if not id or C.NOT_ABILITY[id] or (id >= C.ALCH_LOW and id <= C.ALCH_HIGH) then
        return false
    end
    local info = GetSpellInfo(id)
    return info ~= nil and not info:IsPassive() and not info:IsProfessionOrRiding()
end

function F.recent_push(k, id, name, t)
    local r = L.recent[k]
    if not r then
        r = {}
        L.recent[k] = r
    end
    for i = #r, 1, -1 do
        if r[i].name == name then
            table.remove(r, i)
        end
    end
    table.insert(r, { id = id, name = name, t = t })
    if #r > 8 then
        table.remove(r, 1)
    end
end

-- The player's most recent ability (id), else a random one it knows.
function F.recent_ability(p)
    local r = L.recent[key(p)]
    if r and #r > 0 then
        return r[#r].id
    end
    return F.random_ability(p)
end

function F.random_ability(p)
    local pool, seen = {}, 0
    for _, id in ipairs(p:GetSpells() or {}) do
        seen = seen + 1
        if seen > 400 then
            break
        end
        if p:HasSpell(id) and F.ability_ok(id) then
            table.insert(pool, id)
        end
    end
    if #pool == 0 then
        return nil
    end
    return pool[math.random(#pool)]
end

-- The id behind a player's spell hit, by name, from its recent ledger.
function F.id_by_name(k, name)
    local r = L.recent[k]
    if not r then
        return nil
    end
    for i = #r, 1, -1 do
        if r[i].name == name and now() - r[i].t < 15000 then
            return r[i].id
        end
    end
    return nil
end

local function has_any_effect(info, set)
    for e in pairs(set) do
        if info:HasEffect(e) then
            return true
        end
    end
    return false
end

-- Fit to be cast again by its own caster (replays) or lent: no movement, summons, items, learning.
function F.spell_clean(id)
    if not F.ability_ok(id) then
        return false
    end
    local info = GetSpellInfo(id)
    if info:IsChanneled() or info:NeedsComboPoints() or info:IsAutoRepeatRangedSpell() then
        return false
    end
    return not has_any_effect(info, C.BAD_EFFECTS)
end

-- Fit to be copied by someone who does not know it: harmful, clean, no scripts, charms or triggers.
function F.copyable(id)
    if not F.spell_clean(id) then
        return false
    end
    local info = GetSpellInfo(id)
    if info:IsPositive() or info:IsRangedWeaponSpell() or has_any_effect(info, C.COPY_BAD_EFFECTS) then
        return false
    end
    for a in pairs(C.COPY_BAD_AURAS) do
        if info:HasAura(a) then
            return false
        end
    end
    return true
end

-- Locks ("forgotten" and "plucked" abilities): the cast hook cancels them. Lua state only.
function F.lock(p, name, ms, why)
    if not p or not is_player(p) or not name or ms < 500 then
        return false
    end
    local k = key(p)
    if has_flag(k, "locked_mind") then
        tell(p, "Your locked mind keeps " .. name .. ".")
        return false
    end
    L.locks[k] = L.locks[k] or {}
    L.locks[k][name] = now() + ms
    tell(p, name .. " is " .. why .. " for " .. math.ceil(ms / 1000) .. " s.")
    return true
end

-- Lending spells ----------------------------------------------------------------------------------------
-- Recorded in CharDB before they are learned, so a crash, a reload or a logout never leaves one behind:
-- the next login (or this script's next load) takes every recorded spell back.

CharDBExecute("CREATE TABLE IF NOT EXISTS rw_alch2_w5_lent (guid INT UNSIGNED NOT NULL, "
    .. "spell INT UNSIGNED NOT NULL, PRIMARY KEY (guid, spell))")

-- Every rank of the spell's chain (world spell_ranks), cached; a spell without ranks is its own chain.
function F.chain(id)
    local first = id
    local q = WorldDBQuery("SELECT first_spell_id FROM spell_ranks WHERE spell_id = " .. id)
    if q then
        first = q:GetUInt32(0)
    end
    if L.chain[first] then
        return L.chain[first]
    end
    local list = { id }
    q = WorldDBQuery("SELECT spell_id FROM spell_ranks WHERE first_spell_id = " .. first)
    if q then
        list = {}
        repeat
            table.insert(list, q:GetUInt32(0))
        until not q:NextRow()
    end
    L.chain[first] = list
    return list
end

function F.lendable(p, id)
    if not id or not F.spell_clean(id) then
        return false
    end
    for _, r in ipairs(F.chain(id)) do
        if p:HasSpell(r) then
            return false
        end
    end
    return not p:HasSpell(id)
end

-- Lends `id` to player p for `ms` (never past the calling effect). Returns true if it was learned.
function F.lend(p, id, ms, why)
    if not p or not is_player(p) or p:IsDead() or not id or ms < 1000 then
        return false
    end
    local k = key(p)
    local effect = (why or ""):match("^([%w_]+)")
    effect = ({ Open = "open_head", Bookmark = "bookmark", ["Past"] = "past_life_memory",
        ["Inherited"] = "inherited_diary" })[effect] or effect
    local mine = L.lent[k] or {}
    local n = 0
    for _ in pairs(mine) do
        n = n + 1
    end
    L.lent_effect[k] = L.lent_effect[k] or {}
    if n >= C.LEND_MAX or mine[id] or (effect and L.lent_effect[k][effect]) or not F.lendable(p, id) then
        return false
    end
    local low = p:GetGUIDLow()
    CharDBExecute(string.format("REPLACE INTO rw_alch2_w5_lent (guid, spell) VALUES (%d, %d)", low, id))
    p:LearnSpell(id)
    if not p:HasSpell(id) then
        CharDBExecute(string.format("DELETE FROM rw_alch2_w5_lent WHERE guid = %d AND spell = %d", low, id))
        return false
    end
    L.lent[k] = mine
    mine[id] = now() + ms
    if effect then
        L.lent_effect[k][effect] = id
    end
    mark(p, "lent", ms)
    tell(p, why .. ": you know " .. F.spell_name(id) .. " for " .. math.ceil(ms / 1000) .. " s.")
    later(p, ms, function(x)
        local m = L.lent[key(x)]
        if m and m[id] and m[id] <= now() + 500 then -- not a newer lend of the same spell
            F.unlend(x, id, true)
        end
    end)
    return true
end

-- Takes a lent spell back (only one this file lent and still records).
function F.unlend(p, id, say)
    local k = key(p)
    local mine = L.lent[k]
    if not mine or not mine[id] then
        return
    end
    mine[id] = nil
    for effect, spell in pairs(L.lent_effect[k] or {}) do
        if spell == id then
            L.lent_effect[k][effect] = nil
        end
    end
    if L.lent_effect[k] and next(L.lent_effect[k]) == nil then
        L.lent_effect[k] = nil
    end
    if next(mine) == nil then
        L.lent[k] = nil
        unmark(p, "lent")
    end
    local known_rank = false
    for _, rank in ipairs(F.chain(id)) do
        if rank ~= id and p:HasSpell(rank) then
            known_rank = true
            break
        end
    end
    if p:HasSpell(id) and not known_rank then
        p:RemoveSpell(id)
        p:SaveToDB()
    end
    CharDBExecute(string.format("DELETE FROM rw_alch2_w5_lent WHERE guid = %d AND spell = %d", p:GetGUIDLow(), id))
    if say then
        tell(p, "The borrowed " .. F.spell_name(id) .. " fades from your mind.")
    end
end

function F.unlend_all(p)
    local mine = L.lent[key(p)]
    if not mine then
        return
    end
    local ids = {}
    for id in pairs(mine) do
        table.insert(ids, id)
    end
    for _, id in ipairs(ids) do
        F.unlend(p, id, false)
    end
end

-- Login and load: every recorded spell is taken back (the session that lent it is gone).
function F.restore_lent(p)
    local low = p:GetGUIDLow()
    local q = CharDBQuery("SELECT spell FROM rw_alch2_w5_lent WHERE guid = " .. low)
    if not q then
        return
    end
    local any_removed = false
    repeat
        local id = q:GetUInt32(0)
        if p:HasSpell(id) then
            p:RemoveSpell(id)
            any_removed = true
        end
    until not q:NextRow()
    if any_removed then
        p:SaveToDB()
    end
    CharDBExecute("DELETE FROM rw_alch2_w5_lent WHERE guid = " .. low)
end

-- Define ------------------------------------------------------------------------------------------------

local NOOP = function() end

-- A harmful effect without a Ward form does nothing under Ward (as the engine's own effects). Every
-- apply runs protected: a failing effect never breaks the rest of the brew.
local function define(id, apply, ward)
    if SKIP[id] then
        return
    end
    if not ward and HARMFUL[id] then
        ward = NOOP
    end
    local function wrap(fn)
        if not fn then
            return nil
        end
        return function(u, s, amt, d, brew)
            if not u or u:IsDead() then
                return
            end
            local ok, err = pcall(fn, u, s, amt, d, brew)
            if not ok then
                log(id .. ": " .. tostring(err))
            end
        end
    end
    E.define(id, wrap(apply), wrap(ward))
end

-- Creature cast watch: one poll per creature under Spent Spells, Open Head, Dud Cards or Aptitude
-- Clash. It sees cast-time spells only (creature instants have no hook); each new cast is judged once.
local CWATCH_IDS = { "spent", "pluck", "dud", "apt" }

function F.cwatch(u)
    if not is_creature(u) then
        return
    end
    local k = key(u)
    local last
    every(u, "cwatch", 250, 3600000, function(x)
        local busy = false
        for _, id in ipairs(CWATCH_IDS) do
            if active(id, k) then
                busy = true
            end
        end
        if not busy or x:IsDead() then
            return false
        end
        local sp = x:GetCurrentSpell(1)
        if not sp then
            last = nil
            return
        end
        local entry = sp:GetEntry()
        if last == entry then
            return
        end
        last = entry
        local name = F.spell_name(entry)
        if F.creature_cast_blocked(x, k, name) then
            x:InterruptSpell(1)
        end
    end)
end

-- Whether a creature's new cast of `name` breaks off (Spent Spells repeat, Open Head, Dud, Aptitude).
function F.creature_cast_blocked(x, k, name)
    local t = now()
    local sp = active("spent", k)
    if sp and sp.used[name] then
        return true
    end
    local pl = active("pluck", k)
    if pl then
        pl.name = pl.name or name
        if pl.name == name then
            return true
        end
    end
    local du = active("dud", k)
    if du then
        du.rolled[name] = t
        if math.random() < du.chance then
            x:SendUnitEmote("fumbles a dud.")
            return true
        end
    end
    local ap = active("apt", k)
    if ap and F.near_machine(x) and math.random() < ap.chance then
        x:SendUnitEmote("sputters as its magic fails near the machinery.")
        return true
    end
    return false
end

function F.near_machine(u)
    for _, c in ipairs(u:GetCreaturesInRange(10, 0, 0, 1) or {}) do
        if c:GetCreatureType() == C.MECHANICAL and key(c) ~= key(u) then
            return true
        end
    end
    return false
end

-- P1 Spent Spells -----------------------------------------------------------------------------------------
-- Players: the first use of each ability (by name, so every rank) is refunded (capped at 25% of the
-- pool) and its direct hits deal +pct(s,6,60)% for 8 s; every later use is cancelled until the effect
-- ends (at most 60 s). Creatures: their first hit with each spell is boosted and later casts of it break
-- off (cast-time spells). Ward Free Echo (allies only): repeats are refunded but deal half.

define("spent_spells", function(u, s, amt, d)
    local st = begin("spent", u, span(d, 60000), { used = {}, boost = {}, half = {}, mult = 1 + pct(s, 6, 60) / 100 }, true)
    mark(u, "spent", rem(st))
    expire(u, "spent", st)
    st.on_end = function(x)
        unmark(x, "spent")
    end
    F.cwatch(u)
    tell(u, "Every ability you use is spent: free and fierce once - then gone until this ends.")
end, function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) or not is_player(u) then
        return
    end
    local st = begin("spent", u, span(d, 60000), { used = {}, boost = {}, half = {}, mult = 1, ward = true }, true)
    mark(u, "spent", rem(st))
    expire(u, "spent", st)
    st.on_end = function(x)
        unmark(x, "spent")
    end
    tell(u, "Free Echo: abilities you have used cost nothing - but deal half.")
end)

-- A power refund, capped at 25% of the pool, from the player's own update after the cost was paid.
function F.refund(p, cost)
    if not cost or cost <= 0 then
        return
    end
    local ptype = p:GetPowerType()
    later(p, 1, function(x)
        local mx = x:GetMaxPower(ptype)
        local n = math.floor(math.min(cost, mx * 0.25))
        if n > 0 and x:GetPowerType() == ptype then
            x:ModifyPower(n, ptype)
        end
    end)
end

-- Returns true when the cast was cancelled.
function F.spent_cast(p, spell, name, st)
    local t = now()
    if st.used[name] then
        if st.ward then
            F.refund(p, spell:GetPowerCost())
            st.half[name] = t + 8000
            return false
        end
        spell:Cancel()
        if not cooling(p, "spent_msg", 2000) then
            tell(p, name .. " is spent until the effect ends.")
        end
        return true
    end
    st.used[name] = true
    if not st.ward then
        F.refund(p, spell:GetPowerCost())
        st.boost[name] = t + 8000
    end
    return false
end

-- P2 Belgaer's Unremembering --------------------------------------------------------------------------------
-- Players: their last three abilities (else three they know) are forgotten (locked) for
-- min(4 + s, 12) s, never past the effect. Creatures: silenced min(1.5 + 0.3 s, 4) s. Locked Mind
-- (Open Head's ward) refuses it. Ward Belgaer's Recall (allies only): the most recent ability's cooldown
-- resets if the whole cooldown is 30 s or less; once per 30 s.

define("belgaers_unremembering", function(u, s, amt, d)
    local k = key(u)
    if has_flag(k, "locked_mind") then
        tell(u, "Your locked mind keeps every memory.")
        return
    end
    if not is_player(u) then
        put(u, "w5m_forget", 0, math.min(d, 1500 + s * 300, PCAP.silence))
        return
    end
    local ms = math.floor(math.min(span(d), 4000 + s * 1000, PCAP.forget))
    local names, seen = {}, {}
    local r = L.recent[k] or {}
    for i = #r, 1, -1 do
        if #names < 3 and not seen[r[i].name] then
            seen[r[i].name] = true
            table.insert(names, r[i].name)
        end
    end
    local tries = 0
    while #names < 3 and tries < 8 do
        tries = tries + 1
        local id = F.random_ability(u)
        if not id then
            break
        end
        local name = F.spell_name(id)
        if not seen[name] then
            seen[name] = true
            table.insert(names, name)
        end
    end
    for _, name in ipairs(names) do
        F.lock(u, name, ms, "forgotten")
    end
    mark(u, "unremember", ms)
end, function(u, s, amt, d, brew)
    if not is_player(u) or not F.ally_only(u, brew) or cooling(u, "recall", 30000) then
        return
    end
    local r = L.recent[key(u)]
    local rec = r and r[#r]
    if not rec then
        return
    end
    local delay = u:GetSpellCooldownDelay(rec.id) or 0
    if delay > 0 and delay + (now() - rec.t) <= 30000 then
        u:ResetSpellCooldown(rec.id, true)
        tell(u, "Belgaer's Recall: " .. rec.name .. " is ready again.")
    end
end)

-- P3 Sator Palindrome -----------------------------------------------------------------------------------------
-- Players: the next five clean abilities (no movement, summons, items; known, not channelled) are
-- recorded with their targets; then they replay by themselves in reverse order, 0.8 s apart, as triggered
-- casts at half strength (the damage and heal hubs halve them). Harmful replays need a living hostile
-- target in reach and sight; helpful ones go to self or a friend. Spells on a cooldown over 30 s are not
-- replayed. One replay per 20 s; at most 2 min. Creatures: their next five spell hits replay in reverse
-- as plain hits of the same school at half strength on the same victims.

define("sator_palindrome", function(u, s, amt, d)
    local st, running = begin("palindrome", u, span(d, 120000), { list = {}, last = 0 }, true)
    mark(u, "palindrome", rem(st), #st.list + 1)
    if running then
        return
    end
    expire(u, "palindrome", st)
    st.on_end = function(x)
        unmark(x, "palindrome")
    end
    tell(u, "Five deeds from now your words will run backwards.")
end)

function F.pal_record(u, st, rec)
    table.insert(st.list, rec)
    mark(u, "palindrome", rem(st), #st.list + 1)
    if #st.list < 5 then
        return
    end
    local list = st.list
    st.list = {}
    if now() - st.last < 20000 then
        return
    end
    st.last = now()
    for i = 1, #list do
        local r = list[#list + 1 - i]
        later(u, 800 * i, function(x)
            if st.closed or x:IsDead() then
                return
            end
            F.pal_replay(x, r)
        end)
    end
end

function F.pal_replay(x, r)
    local k = key(x)
    if r.school then -- a creature's hit
        local v = F.fetch(x, r.vg)
        if v then
            F.strike(x, v, r.dmg * 0.5, r.school)
        end
        return
    end
    if not x:HasSpell(r.id) or (x:HasSpellCooldown(r.id) and x:GetSpellCooldownDelay(r.id) > 30000) then
        return
    end
    local target = r.tg and F.fetch(x, r.tg) or x
    if not target or target:IsDead() then
        return
    end
    if r.pos then
        if not F.friendly(x, target) or x:GetDistance(target) > 40 then
            return
        end
    elseif key(target) == k or not F.hostile(x, target) or x:GetDistance(target) > 40
        or not x:IsWithinLoS(target) then
        return
    end
    F.cast_as(x, target, r.id, 0.5)
end

-- A triggered cast that is not an ability (the cast hook ignores it), its hits scaled by `f`: at once
-- through CUR, and for 2 s (travel time) through the spell hit marks.
function F.cast_as(x, target, id, f)
    local k = key(x)
    if f ~= 1 then
        L.rscale[k] = L.rscale[k] or {}
        L.rscale[k][F.spell_name(id)] = now() + 2000
    end
    REPLAYING = REPLAYING + 1
    local prev = CUR
    CUR = { k = k, f = f }
    local ok, err = pcall(x.CastSpell, x, target, id, true)
    CUR = prev
    REPLAYING = REPLAYING - 1
    if not ok then
        log("cast_as: " .. tostring(err))
    end
end

-- P4 Maestro Echo ----------------------------------------------------------------------------------------------
-- A hit the unit lands (at most one per 1.5 s) is echoed 0.6 s later by a plain hit of pct(s,4,35)% of
-- it, if the unit may still hit that target (hostile, near, alive; never a same-side player). Ward
-- Dampening Hush (allies only): this file's echoes on you fizzle.

define("maestro_echo", function(u, s, amt, d)
    local st = begin("echo", u, span(d), { share = pct(s, 4, 35) / 100, last = 0 }, true)
    mark(u, "echo", rem(st))
    expire(u, "echo", st)
    st.on_end = function(x)
        unmark(x, "echo")
    end
end, function(u, s, amt, d, brew)
    if F.ally_only(u, brew) then
        flag(u, "hush", span(d))
        tell(u, "Dampening Hush: echoes fizzle on you.")
    end
end)

function F.echo(a, v, out, st)
    local t = now()
    if t - st.last < 1500 then
        return
    end
    st.last = t
    local n = math.floor(out * st.share)
    if n < 1 then
        return
    end
    local vg = v:GetGUID()
    later(a, 600, function(x)
        local tv = F.fetch(x, vg)
        if not tv or st.closed then
            return
        end
        if has_flag(key(tv), "hush") then
            return
        end
        F.strike(x, tv, n, nil)
    end)
end

-- P5 Copycat Eye -------------------------------------------------------------------------------------------------
-- A copy is ready after watching a hostile player use one ability three times within 30 yd, or at once
-- when a foe's spell hits the unit. A player's ability is copied only if the source knows it and it is
-- copyable (harmful; no dummy, script, trigger, summon, movement, charm). A creature's spell is never
-- cast: its copy is a plain hit of its school (at most 4x amount). Players: their next ability aimed at
-- a hostile unit carries the copy (one per 10 s). Creatures fire it at their victim at once.

define("copycat_eye", function(u, s, amt, d)
    local st, running = begin("copy", u, span(d), { seen = {}, used = 0, cap = amt * 4 }, true)
    mark(u, "copycat", rem(st))
    if running then
        return
    end
    expire(u, "copy", st)
    st.on_end = function(x)
        unmark(x, "copycat")
        unmark(x, "copy_ready")
    end
end)

function F.copy_ready(u, st, ready)
    if st.ready or now() - st.used < 10000 then
        return
    end
    st.ready = ready
    local ug = u:GetGUID()
    later(u, 1, function(x)
        if st.closed or key(x) ~= tostring(ug) then
            return
        end
        mark(x, "copy_ready", rem(st))
        tell(x, "Copycat Eye: you have a copy of " .. ready.name .. ".")
        if is_creature(x) then
            local v = x:GetVictim()
            if v then
                F.copy_fire(x, st, v)
            end
        end
    end)
end

function F.copy_fire(x, st, target)
    local ready = st.ready
    if not ready or st.closed or not F.may_hit(x, target) then
        return
    end
    st.ready, st.used = nil, now()
    unmark(x, "copy_ready")
    if ready.id then
        F.cast_as(x, target, ready.id, 1)
    else
        F.strike(x, target, ready.dmg, ready.school)
    end
end

-- A foe's spell hits the holder (spell hit hooks).
function F.copy_hit(v, st, a, name, info, damage, a_player)
    if not F.hostile(v, a) then
        return
    end
    if a_player then
        local id = F.id_by_name(key(a), name)
        if id and a:HasSpell(id) and F.copyable(id) then
            F.copy_ready(v, st, { id = id, name = name })
        end
    elseif damage and damage > 0 then
        F.copy_ready(v, st, { name = name, school = info:GetSchoolMask(), dmg = math.min(damage, st.cap) })
    end
end

-- A player's ability seen by copycat holders within 30 yd.
function F.copy_watch(p, id, name)
    local pk = key(p)
    for hk, st in pairs(S.copy) do
        if hk ~= pk and not st.closed and not st.ready then
            local h = F.fetch(p, st.guid)
            if h and h:GetDistance(p) <= 30 and F.hostile(h, p) then
                st.seen[name] = (st.seen[name] or 0) + 1
                if st.seen[name] >= 3 and F.copyable(id) then
                    st.seen[name] = 0
                    F.copy_ready(h, st, { id = id, name = name })
                end
            end
        end
    end
end

-- P6 Open Head ----------------------------------------------------------------------------------------------------
-- Hostile to the brewer: its most recent ability is plucked (locked) for the effect (at most 30 s);
-- a creature's first spell seen or landed breaks off whenever it is cast. Otherwise (a friend, or the
-- drinker): the brewer's (or the drinker's selected friend's) most recent ability is slipped in (lent)
-- for the effect (at most 5 min). Locked Mind refuses both. Ward Locked Mind (allies only).

define("open_head", function(u, s, amt, d, brew)
    local k = key(u)
    if has_flag(k, "locked_mind") then
        tell(u, "Your locked mind cannot be opened.")
        return
    end
    local b = F.brewer(u, brew)
    if b and F.hostile(b, u) then
        local ms = span(d, 30000)
        if is_player(u) then
            local id = F.recent_ability(u)
            if id then
                F.lock(u, F.spell_name(id), ms, "plucked out of your head")
                mark(u, "pluck", ms)
            end
        else
            local st = begin("pluck", u, ms, { name = L.cname[k] })
            mark(u, "pluck", ms)
            expire(u, "pluck", st)
            F.cwatch(u)
        end
        return
    end
    if not is_player(u) then
        return
    end
    local src = b
    if not src or not is_player(src) then
        local sel = u:GetSelection()
        if sel and is_player(sel) and key(sel) ~= k and F.friendly(u, sel) then
            src = sel
        end
    end
    if not src or not is_player(src) then
        tell(u, "Open Head: no friendly mind to borrow from.")
        return
    end
    local r = L.recent[key(src)]
    local id = r and r[#r] and r[#r].id
    if not id or not F.lend(u, id, span(d, 300000), "Open Head") then
        tell(u, "Open Head: nothing new could be slipped in.")
    end
end, function(u, s, amt, d, brew)
    if F.ally_only(u, brew) then
        flag(u, "locked_mind", span(d))
        tell(u, "Locked Mind: your spellbook and memory cannot be edited.")
    end
end)

-- P7 Bookmark --------------------------------------------------------------------------------------------------------
-- The ally: the brewer (a friend within 30 yd), else the drinker's selected friend, else the nearest
-- friendly player within 20 yd. Half the time a player borrows the ally's most recent ability (an ally
-- of another class; lent for the effect, at most 5 min); otherwise every stat where the ally is ahead
-- is raised by the difference (at most s x level x 0.5 + 10 per stat) for the effect.

function F.pick_ally(u, brew)
    local k = key(u)
    local b = F.brewer(u, brew)
    if b and not b:IsDead() and u:GetDistance(b) <= 30 and F.friendly(u, b) then
        return b
    end
    if is_player(u) then
        local sel = u:GetSelection()
        if sel and key(sel) ~= k and not sel:IsDead() and u:GetDistance(sel) <= 30 and F.friendly(u, sel) then
            return sel
        end
    end
    local best, bd
    for _, v in ipairs(u:GetFriendlyUnitsInRange(20) or {}) do
        if key(v) ~= k and is_player(v) and not v:IsDead() then
            local dd = u:GetDistance(v)
            if not bd or dd < bd then
                best, bd = v, dd
            end
        end
    end
    return best
end

define("bookmark", function(u, s, amt, d, brew)
    local ally = F.pick_ally(u, brew)
    if not ally then
        tell(u, "Bookmark: no ally near to borrow from.")
        return
    end
    if is_player(u) and is_player(ally) and ally:GetClass() ~= u:GetClass() and math.random() < 0.5 then
        local r = L.recent[key(ally)]
        local id = r and r[#r] and r[#r].id
        if id and F.lend(u, id, span(d, 300000), "Bookmark") then
            return
        end
    end
    local cap = math.floor(s * u:GetLevel() * 0.5) + 10
    local got = 0
    for i = 0, 4 do
        local diff = math.floor((ally:GetStat(i) or 0) - (u:GetStat(i) or 0))
        if diff > 0 then
            put(u, "w5m_bm_stat" .. i, math.min(diff, cap), span(d))
            got = got + 1
        end
    end
    tell(u, got > 0 and ("Bookmark: you borrow " .. ally:GetName() .. "'s strengths.")
        or ("Bookmark: " .. ally:GetName() .. " has nothing you lack."))
end)

-- P8 Inherited Diary -----------------------------------------------------------------------------------------------
-- While it runs, when a friendly player within 40 yd dies (killed by a creature or a player), the
-- holder (a player) learns the dead ally's most recent ability for 60 s (never past the effect).

define("inherited_diary", function(u, s, amt, d)
    local st, running = begin("diary", u, span(d), {}, true)
    mark(u, "diary", rem(st))
    if not running then
        expire(u, "diary", st)
    end
end)

function F.diary_death(dead)
    local dk = key(dead)
    local r = L.recent[dk]
    local id = r and r[#r] and r[#r].id
    if not id then
        return
    end
    for hk, st in pairs(S.diary) do
        if hk ~= dk and not st.closed and st.until_ > now() then
            local h = F.fetch(dead, st.guid)
            if h and is_player(h) and not h:IsDead() and h:GetDistance(dead) <= 40 and h:GetTeam() == dead:GetTeam() then
                local name = dead:GetName()
                later(h, 1, function(x)
                    if not st.closed then
                        F.lend(x, id, math.min(60000, rem(st)), "Inherited Diary (" .. name .. ")")
                    end
                end)
            end
        end
    end
end

-- P9 Past-Life Memory ------------------------------------------------------------------------------------------------
-- Players with mana learn one first-rank mana spell of another class (Fireball, Renew, Wrath...) for the
-- effect (at most 10 min); the id's name is checked at use. Others (no mana, creatures, or nothing new
-- to learn) remember old reflexes: damage done +pct(s,2,15)% for the effect.

define("past_life_memory", function(u, s, amt, d)
    if is_player(u) and u:GetPowerType() == C.MANA and u:GetMaxPower(C.MANA) > 0 then
        local pool = {}
        for class, list in pairs(C.PAST) do
            if class ~= u:GetClass() then
                for _, e in ipairs(list) do
                    if F.spell_name(e[1]) == e[2] then
                        table.insert(pool, e[1])
                    end
                end
            end
        end
        for _ = 1, 4 do
            if #pool == 0 then
                break
            end
            local i = math.random(#pool)
            if F.lend(u, pool[i], span(d, 600000), "Past-Life Memory") then
                return
            end
            table.remove(pool, i)
        end
    end
    put(u, "w5m_pastlife", pct(s, 2, 15), span(d))
    tell(u, "Past-Life Memory: old reflexes stir in you.")
end)

-- P10 Spin Thinker --------------------------------------------------------------------------------------------------
-- A poll every 150 ms adds up the unit's turning; each full turn in one direction readies one of the
-- player's recent abilities whose whole cooldown is 30 s or less (at most one per 3 s), else winds up
-- the next hit (+pct(s,3,20)% per wind, up to 5 winds).

define("spin_thinker", function(u, s, amt, d)
    local st, running = begin("spin", u, span(d), { acc = 0, wind = 0, per = pct(s, 3, 20), last_reset = 0 }, true)
    mark(u, "spin", rem(st))
    if running then
        return
    end
    st.o = u:GetO()
    watch(u, "spin", st, 150, function(x, s2)
        local o = x:GetO()
        local dO = o - s2.o
        s2.o = o
        while dO > math.pi do
            dO = dO - 2 * math.pi
        end
        while dO < -math.pi do
            dO = dO + 2 * math.pi
        end
        if (s2.acc > 0 and dO < 0) or (s2.acc < 0 and dO > 0) then
            s2.acc = 0
        end
        s2.acc = s2.acc + dO
        if math.abs(s2.acc) >= 2 * math.pi then
            s2.acc = 0
            F.spin_turn(x, s2)
        end
    end)
    st.on_end = function(x)
        unmark(x, "spin")
    end
end)

function F.spin_turn(x, st)
    local t = now()
    if is_player(x) and t - st.last_reset >= 3000 then
        local r = L.recent[key(x)] or {}
        for i = #r, 1, -1 do
            local rec = r[i]
            if x:HasSpellCooldown(rec.id) then
                local delay = x:GetSpellCooldownDelay(rec.id) or 0
                if delay > 0 and delay + (t - rec.t) <= 30000 then
                    x:ResetSpellCooldown(rec.id, true)
                    st.last_reset = t
                    tell(x, "Spin Thinker: " .. rec.name .. " is ready.")
                    return
                end
            end
        end
    end
    st.wind = math.min(5, st.wind + 1)
    mark(x, "spin", rem(st), st.wind + 1)
end

-- P11 Spellsap ---------------------------------------------------------------------------------------------------------
-- Every ability (players) or spell landed (creatures, one per spell per second) adds a stack; at
-- max(3, 8 - s/2) it is silenced for min(1.5 + 0.3 s, 4) s and the count restarts.

define("spellsap", function(u, s, amt, d)
    local st, running = begin("sap", u, span(d), { n = 0, need = math.max(3, 8 - math.floor(s / 2)),
        ms = math.min(1500 + s * 300, PCAP.silence) }, true)
    mark(u, "sap", rem(st), st.n + 1)
    if not running then
        expire(u, "sap", st)
        st.on_end = function(x)
            unmark(x, "sap")
        end
    end
end)

function F.sap_act(u, st)
    st.n = st.n + 1
    later(u, 1, function(x)
        if st.closed then
            return
        end
        if st.n >= st.need then
            st.n = 0
            put(x, "w5m_silence", 0, math.min(st.ms, rem(st)))
            tell(x, "Spellsap: your magic is sapped away.")
        end
        mark(x, "sap", rem(st), st.n + 1)
    end)
end

-- P12 Dud Cards ---------------------------------------------------------------------------------------------------------
-- Each ability may fizzle as a dud (chance pct(s,4,35)%): a player's cast is cancelled before its cost;
-- a creature's cast-time spell breaks off; a creature's instant spell hit deals nothing.

define("dud_cards", function(u, s, amt, d)
    local st, running = begin("dud", u, span(d), { chance = pct(s, 4, 35) / 100, rolled = {} }, true)
    mark(u, "dud", rem(st))
    if not running then
        expire(u, "dud", st)
        F.cwatch(u)
    end
end)

-- P13 Scrambled Costs ----------------------------------------------------------------------------------------------------
-- After each ability the cost aura is rerolled: -50% to +min(100, 20 + 10 s)%. Ward Lucky Costs (allies
-- only): only ever 0 to -pct(s,6,50)%.

function F.scramble(u, st)
    local v
    if st.lucky then
        v = -math.random(0, math.floor(pct(st.s, 6, 50)))
    else
        v = math.random(-50, math.floor(math.min(100, 20 + st.s * 10)))
    end
    put(u, "w5m_cost", v, rem(st))
end

local function scrambled(u, s, d, lucky)
    local st = begin("scramble", u, span(d), { s = s, lucky = lucky }, true)
    expire(u, "scramble", st)
    st.on_end = function(x)
        x:RemoveAura(sid("w5m_cost"))
    end
    F.scramble(u, st)
end

define("scrambled_costs", function(u, s, amt, d)
    scrambled(u, s, d, false)
end, function(u, s, amt, d, brew)
    if F.ally_only(u, brew) then
        scrambled(u, s, d, true)
    end
end)

-- P14 Mounting Burden -----------------------------------------------------------------------------------------------------
-- Each ability adds max(1, 0.4 s)% damage taken, up to 40%. Ward Settling Load (allies only): each one
-- takes that much off instead, up to 25%.

local function burden(u, s, d, ward)
    local st = begin("burden", u, span(d), { n = 0, per = math.max(1, s * 0.4), ward = ward }, true)
    expire(u, "burden", st)
    st.on_end = function(x)
        x:RemoveAura(sid(st.ward and "w5m_settle" or "w5m_burden"))
    end
end

define("mounting_burden", function(u, s, amt, d)
    burden(u, s, d, false)
end, function(u, s, amt, d, brew)
    if F.ally_only(u, brew) then
        burden(u, s, d, true)
    end
end)

function F.burden_act(u, st)
    st.n = st.n + 1
    later(u, 1, function(x)
        if st.closed then
            return
        end
        if st.ward then
            put(x, "w5m_settle", -math.min(25, st.n * st.per), rem(st))
        else
            put(x, "w5m_burden", math.min(40, st.n * st.per), rem(st))
        end
    end)
end

-- P15 Borrowed Rites --------------------------------------------------------------------------------------------------------
-- Magic damage done +pct(s,4,40)%. Each ability with a cost burns half its cost again in mana and tears
-- the body for 40% of the cost (at most amount, 8% of max health, never lethal); one tear per second.
-- Creatures: each spell landed tears for 0.3x amount.

define("borrowed_rites", function(u, s, amt, d)
    local st = begin("rites", u, span(d), { amt = amt, last = 0 }, true)
    put(u, "w5m_rites", pct(s, 4, 40), rem(st))
    expire(u, "rites", st)
end)

function F.rites_act(u, st, cost)
    local t = now()
    if t - st.last < 1000 then
        return
    end
    st.last = t
    later(u, 1, function(x)
        if st.closed then
            return
        end
        if is_player(x) then
            if not cost or cost <= 0 then
                return
            end
            if x:GetPowerType() == C.MANA then
                local burn = math.floor(math.min(x:GetPower(C.MANA), cost * 0.5))
                if burn > 0 then
                    x:ModifyPower(-burn, C.MANA)
                end
            end
            F.punish(x, "shadow", math.min(cost * 0.4, st.amt), 0.08)
        else
            F.punish(x, "shadow", st.amt * 0.3, 0.08)
        end
    end)
end

-- P16 Blood-Coughing Heir ------------------------------------------------------------------------------------------------------
-- Each ability (one per 1.5 s) costs health (0.4x amount, at most 5%, never lethal) and a visible
-- bloody cough; hostile creatures in combat within 30 yd shed pct(s,4,40)% of their threat on a player.

define("blood_coughing_heir", function(u, s, amt, d)
    local st = begin("heir", u, span(d), { amt = amt, drop = math.floor(pct(s, 4, 40)), last = 0 }, true)
    mark(u, "heir", rem(st))
    expire(u, "heir", st)
end)

function F.heir_act(u, st)
    local t = now()
    if t - st.last < 1500 then
        return
    end
    st.last = t
    later(u, 1, function(x)
        if st.closed then
            return
        end
        F.punish(x, "shadow", st.amt * 0.4, 0.05)
        x:SendUnitEmote("coughs up blood.")
        if is_player(x) then
            for _, c in ipairs(x:GetCreaturesInRange(30, 0, 1, 1) or {}) do
                if c:IsInCombat() and not is_trigger(c) then
                    c:ModifyThreatPct(x, -st.drop)
                end
            end
        end
    end)
end

-- P17 Overflowing Vessel ---------------------------------------------------------------------------------------------------------
-- Mana per 5 s +pct(s,3,25)% of the pool. A poll each second: at 98% mana or more it burns for 0.3x
-- amount (at most 4%, never lethal). Units without mana are untouched. Ward Vent Valve (allies only):
-- the same flood, the overflow wasted harmlessly.

local function vessel(u, s, amt, d, vent)
    local mx = u:GetMaxPower(C.MANA)
    if not mx or mx <= 0 then
        tell(u, "Overflowing Vessel: you hold no mana to flood.")
        return
    end
    local st = begin("vessel", u, span(d), { amt = amt, vent = vent })
    put(u, "w5m_vessel", mx * pct(s, 3, 25) / 100, rem(st))
    mark(u, "vessel", rem(st))
    watch(u, "vessel", st, 1000, function(x, s2)
        if s2.vent then
            return
        end
        local m = x:GetMaxPower(C.MANA)
        if m > 0 and x:GetPower(C.MANA) >= m * 0.98 then
            F.punish(x, "fire", s2.amt * 0.3, 0.04)
        end
    end)
    st.on_end = function(x)
        x:RemoveAura(sid("w5m_vessel"))
        unmark(x, "vessel")
    end
end

define("overflowing_vessel", function(u, s, amt, d)
    vessel(u, s, amt, d, false)
end, function(u, s, amt, d, brew)
    if F.ally_only(u, brew) then
        vessel(u, s, amt, d, true)
    end
end)

-- P18 Heat Sink ------------------------------------------------------------------------------------------------------------------
-- Each ability (players) or spell landed (creatures) adds heat: fire damage done +heat x pct(s,0.5,4)%
-- (at most 30%). Past 6 heat each one scorches (0.5x amount per heat above 6, at most 10%, never lethal).
-- Frost damage taken vents all heat.

define("heat_sink", function(u, s, amt, d)
    local st, running = begin("heat", u, span(d), { n = 0, amt = amt, per = pct(s, 0.5, 4) }, true)
    mark(u, "heat_sink", rem(st), st.n + 1)
    if not running then
        expire(u, "heat", st)
        st.on_end = function(x)
            x:RemoveAura(sid("w5m_heat"))
            unmark(x, "heat_sink")
        end
    end
end)

function F.heat_act(u, st)
    st.n = st.n + 1
    later(u, 1, function(x)
        if st.closed then
            return
        end
        put(x, "w5m_heat", math.min(30, st.n * st.per), rem(st))
        mark(x, "heat_sink", rem(st), st.n + 1)
        if st.n > 6 then
            F.punish(x, "fire", st.amt * 0.5 * (st.n - 6), 0.10)
            tell(x, "Heat Sink: you scorch yourself.")
        end
    end)
end

function F.heat_vent(v, st)
    if st.n == 0 then
        return
    end
    st.n = 0
    later(v, 1, function(x)
        if st.closed then
            return
        end
        x:RemoveAura(sid("w5m_heat"))
        mark(x, "heat_sink", rem(st), 1)
        tell(x, "Heat Sink: the cold vents your heat.")
    end)
end

-- P19 Lifespan Forge --------------------------------------------------------------------------------------------------------------
-- The unit's buffs with a timer (2 s to 1 h left; its own spellbook's auras, and the engine's
-- always-helpful shapes) are burned: removed, their remaining time summed (at most 10 min). The forge:
-- damage done +min(60, 5 + seconds x s x 0.03)% for min(20 s, the effect). Nothing to burn: nothing.

define("lifespan_forge", function(u, s, amt, d)
    later(u, 1, function(x)
        local ids, seen = {}, {}
        if is_player(x) then
            local n = 0
            for _, id in ipairs(x:GetSpells() or {}) do
                n = n + 1
                if n > 600 then
                    break
                end
                if not seen[id] and x:HasAura(id) then
                    seen[id] = true
                    table.insert(ids, id)
                end
            end
        end
        for _, k in ipairs(C.FORGE_KEYS) do
            local id = E.SHAPE_ID[k]
            if id and not seen[id] and x:HasAura(id) then
                seen[id] = true
                table.insert(ids, id)
            end
        end
        local total = 0
        for _, id in ipairs(ids) do
            local a = x:GetAura(id)
            local info = GetSpellInfo(id)
            local dur = a and a:GetDuration() or -1
            if info and info:IsPositive() and not info:IsPassive() and dur > 2000 and dur <= 3600000 then
                total = total + dur
                x:RemoveAura(id)
            end
        end
        total = math.min(total, 600000)
        if total < 2000 then
            tell(x, "Lifespan Forge: no buff time to burn.")
            return
        end
        local secs = total / 1000
        put(x, "w5m_forge", math.min(60, 5 + secs * s * 0.03), math.min(20000, span(d)))
        tell(x, string.format("Lifespan Forge: %d seconds of buffs burn into raw striking power.", math.floor(secs)))
    end)
end)

-- P20 Notarised --------------------------------------------------------------------------------------------------------------------
-- The sealed aura: the one with the most time left (2 s to 1 h) among the unit's own and the brewer's
-- spellbook auras. A poll each second holds its timer still; dispelled (a helpful one only), it is put
-- back once per 5 s with its sealed time; gone any other way, the seal ends. At most 60 s. Never an
-- immunity (school, damage, mechanic, effect, state or dispel immunity: no frozen Divine Shield), and on a
-- player only a helpful aura (a frozen crowd control on a player is never made).
C.NOTA_NO_AURAS = { 37, 38, 39, 40, 41, 77 }

function F.sealable(u, id)
    local info = GetSpellInfo(id)
    if not info or info:IsPassive() or (is_player(u) and not info:IsPositive()) then
        return false
    end
    for _, a in ipairs(C.NOTA_NO_AURAS) do
        if info:HasAura(a) then
            return false
        end
    end
    return true
end

define("notarised", function(u, s, amt, d, brew)
    local b = F.brewer(u, brew)
    local best, bdur
    local function scan(book)
        if not book or not is_player(book) then
            return
        end
        local n = 0
        for _, id in ipairs(book:GetSpells() or {}) do
            n = n + 1
            if n > 600 then
                break
            end
            local a = u:GetAura(id)
            if a then
                local dur = a:GetDuration()
                if dur > 2000 and dur <= 3600000 and (not bdur or dur > bdur) and F.sealable(u, id) then
                    best, bdur = id, dur
                end
            end
        end
    end
    scan(u)
    scan(b)
    if not best then
        tell(u, "Notarised: there is nothing on you to seal.")
        return
    end
    local info = GetSpellInfo(best)
    local st = begin("nota", u, span(d, 60000), { id = best, dur = bdur, pos = info ~= nil and info:IsPositive(), readd = 0 })
    mark(u, "notarised", rem(st))
    tell(u, "Notarised: " .. F.spell_name(best) .. " is sealed.")
    watch(u, "nota", st, 1000, function(x, s2)
        local a = x:GetAura(s2.id)
        if a then
            s2.dispelled = nil
            if a:GetDuration() ~= s2.dur then
                a:SetDuration(s2.dur)
            end
            return
        end
        if s2.dispelled and s2.pos and now() - s2.readd >= 5000 then
            s2.readd = now()
            s2.dispelled = nil
            x:AddAura(s2.id, x)
            local a2 = x:GetAura(s2.id)
            if a2 then
                a2:SetDuration(s2.dur)
                return
            end
        end
        tell(x, "Notarised: the seal on " .. F.spell_name(s2.id) .. " is broken.")
        F.stop("nota", x, s2)
        return false
    end)
    st.on_end = function(x)
        unmark(x, "notarised")
    end
end)

-- P21 Toxic Wellspring / P22 Pill Toxin: the residue meter ---------------------------------------------------------------------
-- Residue per unit: +1 for each brew that lands on it while either effect runs (shapes of 858000-859999
-- outside this file's block, counted once per 0.3 s burst), +2 when either effect lands; -1 per 15 s;
-- at most 10. Purged Meridians keeps it at 0.

local RES_IDS = { "well", "pill" }

function F.res(k)
    local r = L.res[k]
    if not r then
        return 0
    end
    local t = now()
    local drop = math.floor((t - r.t) / 15000)
    if drop > 0 then
        r.v = math.max(0, r.v - drop)
        r.t = r.t + drop * 15000
    end
    return r.v
end

function F.res_add(k, n)
    if has_flag(k, "purged") then
        return
    end
    local v = F.res(k)
    local r = L.res[k]
    if not r then
        r = { v = 0, t = now() }
        L.res[k] = r
    end
    r.v = math.min(10, v + n)
end

-- P21: while the residue is 5 or more, each ability (players) or spell landed (creatures) heals 0.6x
-- amount (one per 1.5 s).
define("toxic_wellspring", function(u, s, amt, d)
    local k = key(u)
    local st = begin("well", u, span(d), { amt = amt, last = 0 }, true)
    F.res_add(k, 2)
    mark(u, "wellspring", rem(st), F.res(k) + 1)
    expire(u, "well", st)
end)

function F.well_act(u, st)
    local t = now()
    if F.res(key(u)) < 5 or t - st.last < 1500 then
        return
    end
    st.last = t
    later(u, 1, function(x)
        if not st.closed then
            F.heal(x, st.amt * 0.6)
        end
    end)
end

-- P22: while the residue is 4 or more, the engine's own shapes landing on the unit last half as long,
-- and a poll every 3 s burns (nature) for 0.15x amount per residue above 3 (at most 8%, never lethal).
-- Ward Purged Meridians (allies only): no residue builds; what there was is gone.
define("pill_toxin", function(u, s, amt, d)
    local k = key(u)
    if has_flag(k, "purged") then
        return
    end
    local st, running = begin("pill", u, span(d), { amt = amt }, true)
    F.res_add(k, 2)
    mark(u, "pill", rem(st), F.res(k) + 1)
    if running then
        return
    end
    watch(u, "pill", st, 3000, function(x, s2)
        local r = F.res(key(x))
        mark(x, "pill", rem(s2), r + 1)
        if r > 3 then
            F.punish(x, "nature", s2.amt * 0.15 * (r - 3), 0.08)
        end
    end)
    st.on_end = function(x)
        unmark(x, "pill")
    end
end, function(u, s, amt, d, brew)
    if F.ally_only(u, brew) then
        local k = key(u)
        L.res[k] = nil
        flag(u, "purged", span(d))
        tell(u, "Purged Meridians: no residue builds in you.")
    end
end)

-- A brew's shape lands on a unit under Wellspring or Pill Toxin (aura apply hooks).
function F.res_aura(unit, id)
    if id < C.ALCH_LOW or id > C.ALCH_HIGH or (id >= C.BASE and id <= C.BASE + 99) then
        return
    end
    local k = key(unit)
    local well, pill = active("well", k), active("pill", k)
    if not well and not pill then
        return
    end
    local t = now()
    if t - (L.burst[k] or 0) > 300 then
        L.burst[k] = t
        F.res_add(k, 1)
    end
    if pill and id <= C.CORE_HIGH and F.res(k) >= 4 then
        later(unit, 1, function(x)
            local a = x:GetAura(id)
            local dur = a and a:GetDuration() or -1
            if a and dur > 2000 then
                a:SetDuration(math.floor(dur / 2))
            end
        end)
    end
end

-- P26 Twitch Trigger -------------------------------------------------------------------------------------------------------------
-- Players: a poll each second fires an equipped on-use trinket whose spell is off cooldown (never while
-- casting): a helpful spell on self, a harmful one on a hostile victim or selection within 30 yd.
-- Only trinkets with no charges and a cooldown of 10 s or more (item_template); a slot waits 10 s after
-- each attempt. The item's own cooldown starts as if used.

function F.trinket_ok(entry)
    local c = L.trinket[entry]
    if c ~= nil then
        return c
    end
    c = false
    local q = WorldDBQuery("SELECT spellcharges_1, spellcooldown_1, spellcategorycooldown_1 FROM item_template "
        .. "WHERE entry = " .. entry)
    if q then
        local charges, cd, ccd = q:GetInt16(0), q:GetInt32(1), q:GetInt32(2)
        c = charges == 0 and math.max(cd, ccd) >= 10000
    end
    L.trinket[entry] = c
    return c
end

define("twitch_trigger", function(u, s, amt, d)
    if not is_player(u) then
        return
    end
    local st, running = begin("twitch", u, span(d), { next = {} }, true)
    mark(u, "twitch", rem(st))
    if running then
        return
    end
    watch(u, "twitch", st, 1000, function(x, s2)
        if x:IsCasting() or x:IsMounted() or x:IsOnVehicle() then
            return
        end
        local t = now()
        for _, slot in ipairs(C.TRINKETS) do
            local item = x:GetEquippedItemBySlot(slot)
            if item and t >= (s2.next[slot] or 0) then
                F.twitch(x, s2, slot, item, t)
            end
        end
    end)
    st.on_end = function(x)
        unmark(x, "twitch")
    end
end)

function F.twitch(x, st, slot, item, t)
    local sp = item:GetSpellId(0)
    if not sp or sp == 0 or item:GetSpellTrigger(0) ~= C.ON_USE or not F.trinket_ok(item:GetEntry())
        or x:HasSpellCooldown(sp) then
        return
    end
    local info = GetSpellInfo(sp)
    if not info then
        return
    end
    local target = x
    if not info:IsPositive() then
        target = x:GetVictim() or x:GetSelection()
        if not target or not F.may_hit(x, target) or x:GetDistance(target) > 30 then
            return
        end
    end
    st.next[slot] = t + 10000
    x:CastCustomSpell(target, sp, false, nil, nil, nil, item)
    tell(x, "Your " .. item:GetName() .. " twitches and fires.")
end

-- P27 Fumbled Pack -----------------------------------------------------------------------------------------------------------------
-- Players: no item can be used (the can-use-item hook answers "can't do that right now"; equipping is
-- refused too) for the effect, at most 20 s. Creatures: disarmed for at most 6 s.

define("fumbled_pack", function(u, s, amt, d)
    if not is_player(u) then
        put(u, "w5m_disarm", 0, math.min(d, 6000))
        return
    end
    local st = begin("fumble", u, span(d, PCAP.fumble), {}, true)
    mark(u, "fumble", rem(st))
    expire(u, "fumble", st)
    tell(u, "Your pack slips from your grip: no items for " .. math.ceil(rem(st) / 1000) .. " s.")
end)

-- P28 Aptitude Clash ---------------------------------------------------------------------------------------------------------------
-- Spells aimed at the unit miss pct(s,3,30)% more. Within 10 yd of a mechanical creature its own
-- abilities fail (chance pct(s,5,40)%): a player's cast is cancelled before its cost, a creature's
-- cast-time spell breaks off.

define("aptitude_clash", function(u, s, amt, d)
    local st = begin("apt", u, span(d), { chance = pct(s, 5, 40) / 100 }, true)
    put(u, "w5m_apt", -pct(s, 3, 30), rem(st))
    expire(u, "apt", st)
    F.cwatch(u)
end)

-- Damage and heal hubs ----------------------------------------------------------------------------------------------------

E.on_damage(function(a, v, amount)
    if not a or not v or not amount then
        return
    end
    if EMIT > 0 then
        -- This file's self-damage: held to its cap and never lethal (crits and damage-taken auras too).
        if EMIT_CAP and amount > 0 then
            local cap = math.max(0, math.min(EMIT_CAP, v:GetHealth() - 1))
            if amount > cap then
                return cap
            end
        end
        return
    end
    if amount <= 0 then
        return
    end
    local ak, vk = key(a), key(v)
    if ak == vk then
        return
    end
    local out = amount
    local p = L.pend[ak]
    if p then
        L.pend[ak] = nil
        if p.vk == vk and now() - p.t <= 100 then
            out = out * p.f
        end
    end
    if CUR and CUR.k == ak then
        out = out * CUR.f
    end
    if next(S.spin) then
        local sp = active("spin", ak)
        if sp and sp.wind > 0 and out > 0 then
            out = out * (1 + sp.wind * sp.per / 100)
            sp.wind = 0
        end
    end
    if next(S.echo) and out > 0 then
        local st = active("echo", ak)
        if st then
            F.echo(a, v, out, st)
        end
    end
    if out ~= amount then
        return out
    end
end)

E.on_heal(function(h, r, gain)
    if EMIT > 0 or not h or not CUR or not gain or gain <= 0 then
        return
    end
    if CUR.k == key(h) then
        return gain * CUR.f
    end
end)

-- Player casts --------------------------------------------------------------------------------------------------------------

local CAST_IDS = { "spent", "palindrome", "copy", "sap", "dud", "scramble", "burden", "rites", "heir", "heat",
    "well", "apt" }

-- A player's cast (hook 5, inside Spell::_cast before its cost and effects). Abilities only.
function F.on_cast(p, spell)
    if REPLAYING > 0 then
        return
    end
    local id = spell:GetEntry()
    if (id >= C.ALCH_LOW and id <= C.ALCH_HIGH) or C.NOT_ABILITY[id] or not p:HasSpell(id) then
        return
    end
    local k = key(p)
    local t = now()
    local name = F.spell_name(id)
    F.recent_push(k, id, name, t)
    local locks = L.locks[k]
    if locks and locks[name] then
        if locks[name] > t then
            spell:Cancel()
            if not cooling(p, "lock_msg", 2000) then
                tell(p, name .. " slips your mind.")
            end
            return
        end
        locks[name] = nil
    end
    if next(S.copy) then
        F.copy_watch(p, id, name)
    end
    if not any(CAST_IDS) then
        return
    end
    local du = active("dud", k)
    if du and math.random() < du.chance then
        spell:Cancel()
        tell(p, "Dud! " .. name .. " fizzles.")
        return
    end
    local ap = active("apt", k)
    if ap and F.near_machine(p) and math.random() < ap.chance then
        spell:Cancel()
        tell(p, name .. " sputters out near the machinery.")
        return
    end
    local sp = active("spent", k)
    if sp and F.spent_cast(p, spell, name, sp) then
        return
    end
    local cost = spell:GetPowerCost() or 0
    local target = spell:GetTarget()
    local tg = target and target.GetGUID and target:GetGUID() or nil
    local st = active("palindrome", k)
    if st and F.spell_clean(id) then
        local info = GetSpellInfo(id)
        F.pal_record(p, st, { id = id, tg = tg, pos = info:IsPositive() })
    end
    local cp = active("copy", k)
    if cp and cp.ready and tg and tostring(tg) ~= k then
        local tgu = F.fetch(p, tg)
        if tgu and F.hostile(p, tgu) then
            later(p, 1, function(x)
                local v = F.fetch(x, tg)
                if v then
                    F.copy_fire(x, cp, v)
                end
            end)
        end
    end
    local sc = active("scramble", k)
    if sc then
        later(p, 1, function(x)
            if not sc.closed then
                F.scramble(x, sc)
            end
        end)
    end
    F.act(p, k, cost)
end

-- What every ability (players) or spell landed (creatures) feeds.
function F.act(u, k, cost)
    local st = active("sap", k)
    if st then
        F.sap_act(u, st)
    end
    st = active("burden", k)
    if st then
        F.burden_act(u, st)
    end
    st = active("rites", k)
    if st then
        F.rites_act(u, st, cost)
    end
    st = active("heir", k)
    if st then
        F.heir_act(u, st)
    end
    st = active("heat", k)
    if st then
        F.heat_act(u, st)
    end
    st = active("well", k)
    if st then
        F.well_act(u, st)
    end
end

RegisterPlayerEvent(5, function(_, player, spell) -- PLAYER_EVENT_ON_SPELL_CAST
    if not player or not spell then
        return
    end
    local ok, err = pcall(F.on_cast, player, spell)
    if not ok then
        log("cast: " .. tostring(err))
    end
end)

-- Spell hits (70 players, 11 creatures): observe only; a scale goes to the damage hub as a mark -------------------

local SPDMG_IDS = { "spent", "palindrome", "copy", "dud", "heat", "sap", "burden", "rites", "heir", "well",
    "pluck" }

function F.on_spell_hit(a, v, damage, info, a_player)
    if not info then
        return
    end
    local scaled = next(L.rscale) ~= nil
    if not scaled and not any(SPDMG_IDS) then
        return
    end
    local ak, vk = key(a), key(v)
    local t = now()
    local name = info:GetName()
    local f = 1
    local sp = active("spent", ak)
    if sp then
        if a_player then
            if (sp.boost[name] or 0) > t then
                f = f * sp.mult
            end
            if (sp.half[name] or 0) > t then
                f = f * 0.5
            end
        elseif not sp.used[name] then
            sp.used[name] = true
            f = f * sp.mult
        end
    end
    local rs = L.rscale[ak]
    if rs and (rs[name] or 0) > t and not (CUR and CUR.k == ak) then -- CUR already scales a synchronous hit
        f = f * 0.5
    end
    if not a_player then
        local du = active("dud", ak)
        if du and t - (du.rolled[name] or 0) > 4000 and math.random() < du.chance then
            f = 0
        end
    end
    if f ~= 1 then
        L.pend[ak] = { vk = vk, f = f, t = t }
    end
    if not a_player and ak ~= vk then
        L.cname[ak] = name
        local dk = ak .. ":" .. name
        if t - (L.dedupe[dk] or 0) >= 1000 then
            L.dedupe[dk] = t
            F.act(a, ak, 0)
            local st = active("palindrome", ak)
            if st and damage and damage > 0 then
                F.pal_record(a, st, { school = info:GetSchoolMask(), dmg = damage, vg = v:GetGUID() })
            end
        end
    end
    if ak ~= vk then
        local cp = active("copy", vk)
        if cp then
            F.copy_hit(v, cp, a, name, info, damage, a_player)
        end
        local h = active("heat", vk)
        if h and has_bit(info:GetSchoolMask(), 16) then
            F.heat_vent(v, h)
        end
    end
end

RegisterPlayerEvent(70, function(_, player, target, damage, info) -- PLAYER_EVENT_ON_MODIFY_SPELL_DAMAGE_TAKEN
    if player and target then
        local ok, err = pcall(F.on_spell_hit, player, target, damage, info, true)
        if not ok then
            log("player spell hit: " .. tostring(err))
        end
    end
end)

RegisterAllCreatureEvent(11, function(_, creature, target, damage, info) -- ALL_CREATURE_..._SPELL_DAMAGE_TAKEN
    if creature and target then
        local ok, err = pcall(F.on_spell_hit, creature, target, damage, info, false)
        if not ok then
            log("creature spell hit: " .. tostring(err))
        end
    end
end)

-- Aura hooks: residue (apply) and Notarised's dispel (remove). Observe only. ------------------------------------------------

local function on_aura_apply(_, unit, a)
    if not unit or not a or not any(RES_IDS) then
        return
    end
    local ok, err = pcall(F.res_aura, unit, a:GetAuraId())
    if not ok then
        log("aura apply: " .. tostring(err))
    end
end
RegisterPlayerEvent(64, on_aura_apply) -- PLAYER_EVENT_ON_AURA_APPLY
RegisterAllCreatureEvent(5, on_aura_apply) -- ALL_CREATURE_EVENT_ON_AURA_APPLY

local function on_aura_remove(_, unit, a, mode)
    if not unit or not a or next(S.nota) == nil then
        return
    end
    local ok, err = pcall(function()
        local st = active("nota", key(unit))
        if st and a:GetAuraId() == st.id and mode == C.REMOVE_BY_DISPEL then
            st.dispelled = true
        end
    end)
    if not ok then
        log("aura remove: " .. tostring(err))
    end
end
RegisterPlayerEvent(67, on_aura_remove) -- PLAYER_EVENT_ON_AURA_REMOVE
RegisterAllCreatureEvent(8, on_aura_remove) -- ALL_CREATURE_EVENT_ON_AURA_REMOVE

-- PLAYER_EVENT_ON_CAN_USE_ITEM (31): the hook's default is EQUIP_ERR_OK and only a NUMBER changes it (the
-- last numeric answer wins), so a player who is not fumbling gets nil: an explicit 0 would overwrite
-- another script's refusal. On an error the item is allowed (nil).
RegisterPlayerEvent(31, function(_, player)
    if not player or next(S.fumble) == nil then
        return nil
    end
    local ok, r = pcall(function()
        if active("fumble", key(player)) then
            return C.CANT_DO_RIGHT_NOW
        end
        return nil
    end)
    if ok then
        return r
    end
    log("can use item: " .. tostring(r))
    return nil
end)

-- Deaths, resurrection, login and logout -----------------------------------------------------------------------------------

-- A player's states end at death; lent spells and this block's auras go now or at resurrection.
function F.clean_state(k)
    for _, t in pairs(S) do
        local st = t[k]
        if st then
            st.closed = true
            t[k] = nil
        end
    end
    L.locks[k], L.pend[k], L.rscale[k], L.res[k], L.burst[k] = nil, nil, nil, nil, nil
end

function F.on_death(killed)
    if next(S.diary) then
        F.diary_death(killed)
    end
    F.clean_state(key(killed))
    later(killed, 1, function(x)
        F.unlend_all(x)
    end)
end

RegisterPlayerEvent(6, function(_, _, killed) -- PLAYER_EVENT_ON_KILL_PLAYER
    if killed then
        local ok, err = pcall(F.on_death, killed)
        if not ok then
            log("kill player: " .. tostring(err))
        end
    end
end)

RegisterPlayerEvent(8, function(_, _, killed) -- PLAYER_EVENT_ON_KILLED_BY_CREATURE
    if killed then
        local ok, err = pcall(F.on_death, killed)
        if not ok then
            log("killed by creature: " .. tostring(err))
        end
    end
end)

-- Every state, lock, lent spell and aura of this file on the player goes.
function F.clean_player(p)
    local k = key(p)
    F.clean_state(k)
    L.recent[k], L.lent[k], L.lent_effect[k] = nil, nil, nil
    for id = C.BASE, C.BASE + 99 do
        if p:HasAura(id) then
            p:RemoveAura(id)
        end
    end
end

-- PLAYER_EVENT_ON_RESURRECT (36): whatever the death (falls and drowning have no kill hook).
RegisterPlayerEvent(36, function(_, player)
    if player then
        local ok, err = pcall(function()
            F.unlend_all(player)
            F.clean_player(player)
        end)
        if not ok then
            log("resurrect: " .. tostring(err))
        end
    end
end)

RegisterPlayerEvent(3, function(_, player) -- PLAYER_EVENT_ON_LOGIN
    if player then
        local ok, err = pcall(function()
            F.clean_player(player)
            F.restore_lent(player)
        end)
        if not ok then
            log("login: " .. tostring(err))
        end
    end
end)

-- Logout: AC saved the character before this hook, so lent spells are taken back at the next login
-- (their CharDB record stays until then).
RegisterPlayerEvent(4, function(_, player) -- PLAYER_EVENT_ON_LOGOUT
    if player then
        local ok, err = pcall(F.clean_player, player)
        if not ok then
            log("logout: " .. tostring(err))
        end
    end
end)

-- Load (a reload drops every Lua state): everyone online is cleaned and gets lent spells taken back.
do
    local ok, err = pcall(function()
        for _, p in ipairs(GetPlayersInWorld() or {}) do
            F.clean_player(p)
            F.restore_lent(p)
        end
    end)
    if not ok then
        log("cleanup at load failed: " .. tostring(err))
    end
end

-- Janitor: once a minute, drop expired state and old ledger entries; a lent spell whose timer was lost
-- (its owner online) is taken back.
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
        for k, g in pairs(GEN) do
            if g.until_ < t then
                GEN[k] = nil
            end
        end
        for k, r in pairs(L.recent) do
            if #r == 0 or t - r[#r].t > 600000 then
                L.recent[k] = nil
            end
        end
        for k, lk in pairs(L.locks) do
            for name, till in pairs(lk) do
                if till < t then
                    lk[name] = nil
                end
            end
            if next(lk) == nil then
                L.locks[k] = nil
            end
        end
        for k, rs in pairs(L.rscale) do
            for name, till in pairs(rs) do
                if till < t then
                    rs[name] = nil
                end
            end
            if next(rs) == nil then
                L.rscale[k] = nil
            end
        end
        for k, p in pairs(L.pend) do
            if t - p.t > 1000 then
                L.pend[k] = nil
            end
        end
        for k, at in pairs(L.dedupe) do
            if t - at > 10000 then
                L.dedupe[k] = nil
            end
        end
        for k, at in pairs(L.cd) do
            if t - at > 600000 then
                L.cd[k] = nil
            end
        end
        for k, at in pairs(L.burst) do
            if t - at > 600000 then
                L.burst[k] = nil
            end
        end
        for k in pairs(L.res) do
            if F.res(k) == 0 then
                L.res[k] = nil
            end
        end
        for k in pairs(L.cname) do
            if not rawget(S, "pluck") or not S.pluck[k] then
                L.cname[k] = nil
            end
        end
        local due = {}
        for k, mine in pairs(L.lent) do
            for id, till in pairs(mine) do
                if till + 5000 < t then
                    table.insert(due, { k = k, id = id })
                end
            end
        end
        for _, e in ipairs(due) do
            local p = nil
            for _, q in ipairs(GetPlayersInWorld() or {}) do
                if key(q) == e.k then
                    p = q
                    break
                end
            end
            if p then
                F.unlend(p, e.id, true)
            elseif L.lent[e.k] then
                L.lent[e.k][e.id] = nil
            end
        end
    end)
    if not ok then
        log("janitor: " .. tostring(err))
    end
end, 60000, 0)

do
    local n = 0
    for _, r in ipairs(ROWS) do
        if not SKIP[r.id] then
            n = n + 1
        end
    end
    log(string.format("loaded: %d effects of catalog section P, shapes %d-%d", n, C.BASE, C.BASE + 18 + #MARKS))
end
