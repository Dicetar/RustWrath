--[[
RustWrath alchemy, wave 3b: catalog section D, "Control and binding". ALE (Eluna) Lua 5.2, live:
no core rebuild, no restart.

Design: docs/architecture/alchemy-essence-mixing.md. Effect list and verdicts:
.scratch/project-b/research/alchemy-effect-catalog.md and feasibility-A-E.md, section D. Every GO
and SIMPLIFY row is here. D4 Kibeth's Step, D42 Stiff Flag and D43 Hut on Hen's Legs (GO+C) wait
for wave 9.

How it plugs in (the engine's Extension API, end of rustwrath_alchemy_effects.lua):
- One data row per effect is appended to RUSTWRATH_ALCHEMY_DATA.effects; the engine's setup event
  rolls their recipes once and keeps them.
- E.define(id, apply, ward) gives each effect its behaviour: (unit, strength, amount, ms, brew).
- Spell shapes are this file's fixed ids 858500-858575 (block 858500-858599). Never reuse or
  renumber an id; append new shapes at the end of the block.
- The damage rewrites go through E.on_damage (one dispatcher, below). Other hooks are registered
  once at load: chat (18), text emote (24), aura apply (64, creatures 5) and aura remove (67,
  creatures 8).

Players (owner's NO list: no player-controlled bodies or clones, no possession). Rows marked (dagger) in
the feasibility (D2, D3, D5, D16, D28, D39) move a player by the untested server-spline harness:
here they move CREATURES only, and a player gets a simpler fallback, named at each effect. The
charm rows (D15, D17, D20, D27, D30, D32, D33) never charm anyone: a creature "obeys" by taking
its master's faction and a Lua follow/attack poll (restored afterwards; Unit:RestoreFaction is not
available, so the old faction is stored), and a player gets a short stun, disorient or silence.
Players are only moved by stock knockbacks (E.knock), never by MoveTo.

Hard control: stun, sleep, root, silence, disarm, fear, disorient, pacify and dance are the
ctl_cc_* shapes: a real 10 s duration (DurationIndex 1) and a mechanic, so the core's diminishing
returns apply (SpellMgr: mechanic -> DR group). They are cast by the brewer when the brewer is a
player in range and sight (the core counts DR only when a player casts on someone else); otherwise
by the unit itself (the core still shortens by the current DR level, it just does not count up).
The requested time is then scaled by what the core left (DR 100/50/25 %, immune = no aura). Every
player gets at most PCAP below.

Rules kept throughout: state lives in tables keyed by GUID string with an end time and is swept by
a janitor; hook objects are never kept (GUIDs are, refetched on the unit's own map); side effects
of a hook run from a timer; no shape is cast from a delayed callback without checking that its
effect is still running, and never with a duration of 0. A creature's faction, react state, phase
and regeneration change only through F.hold / F.let_go (restored by the last holder, by the
janitor if a cleanup never ran, and before any ALE reload). Area control lands on the brewer's
foes only (hostile to the area's centre, which carries the brewer's faction). Control the core
does not count for DR on a player (self-casts, copied auras) is counted in Lua (F.pdr).
]]

local E = RUSTWRATH_ALCHEMY_EFFECTS
local DATA = RUSTWRATH_ALCHEMY_DATA

local function log(text)
    PrintInfo("[alchemy w3 control] " .. tostring(text))
end

if type(E) ~= "table" or type(E.define) ~= "function" or type(E.shape) ~= "function"
    or type(E.on_damage) ~= "function" or type(E.cast) ~= "function" or type(E.knock) ~= "function" then
    log("effect engine (rustwrath_alchemy_effects.lua) with the Extension API is not loaded: wave 3b skipped")
    return
end
if type(DATA) ~= "table" or type(DATA.effects) ~= "table" then
    log("RUSTWRATH_ALCHEMY_DATA.effects (rustwrath_alchemy_data.lua) is missing: wave 3b skipped")
    return
end

-- Constants ---------------------------------------------------------------------------------------

local C = {
    BASE = 858500,
    PHYSICAL = 1, FIRE = 4, NATURE = 8, FROST = 16, SHADOW = 32,
    TRIGGER = 12999, -- World Invisible Trigger: candles, rings, vortexes, lanterns (always invisible)
    TIMED_DESPAWN = 3,
    DEBUFF = "(`Attributes` | 67108864 | 2147483648)", -- AURA_IS_DEBUFF | NO_AURA_CANCEL
    NOCANCEL = "(`Attributes` | 2147483648)",
    CC_BASE = 10000, -- the ctl_cc_* shapes' own duration (SpellDuration 1 = 10 s)
    HOLD_PHASE = 1048576, -- Eggshell's holding phase (bit 20)
    BALL_PHASE = 536870912, -- Lost-Hope Ball's dance phase (bit 29, rustwrath_alchemy_w3_motion.lua)
    STAND = 0, SIT = 1, KNEEL = 8,
    EMOTE_NONE = 0, EMOTE_DANCE = 10, EMOTE_LAUGH = 392,
    FLEEING = 128, -- UNIT_STATE_FLEEING
    PASSIVE = 0,
    FRIENDLY = 35,
    INERT = 2 + 33554432, -- UNIT_FLAG_NON_ATTACKABLE | UNIT_FLAG_NOT_SELECTABLE (decor creatures)
    FALLBACK_FACTION = 1, -- a turned creature with no player to side with (hostile to monsters)
    -- Mechanics a Hand of Glory keeps asleep: stun 12, sleep 10, knockout 14, polymorph 17,
    -- shackle 20, sapped 30.
    WAKE_MASK = 4096 + 1024 + 16384 + 131072 + 1048576 + 1073741824,
    -- Mechanics Dream Vortex spreads: disoriented 2, fear 5, root 7, sleep 10, stun 12, freeze 13,
    -- knockout 14, polymorph 17, shackle 20, horror 24, sapped 30 (charm 1 never).
    CONTROL_MASK = 4 + 32 + 128 + 1024 + 4096 + 8192 + 16384 + 131072 + 1048576 + 16777216 + 1073741824,
}

-- Longest hard control a player gets per kind (ms), before DR.
local PCAP = { stun = 2500, sleep = 3000, root = 4000, root_break = 4000, silence = 3000, disarm = 5000,
    fear = 3000, disorient = 2500, bind = 5000, pacify = 4000, dance = 4000, sap = 4000 }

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
    return math.max(2000, math.min(d or 30000, cap or 600000))
end

local function is_player(u)
    return u:GetTypeId() == 4
end

local function is_creature(u)
    return u:GetTypeId() == 3
end

local function is_boss(u)
    return is_creature(u) and (u:IsWorldBoss() or u:IsDungeonBoss())
end

local function is_trigger(u)
    return is_creature(u) and (u:GetEntry() == C.TRIGGER or u:IsTrigger())
end

-- A unit on `from`'s map by GUID (players and creatures only), or nil.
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

-- Runs fn(unit) on the unit's own update, `ms` from now.
local function later(u, ms, fn)
    u:RegisterEvent(function(_, _, _, x)
        local ok, err = pcall(fn, x)
        if not ok then
            log("timer: " .. tostring(err))
        end
    end, math.max(1, math.floor(ms)), 1)
end

-- A repeating poll per unit and tag. A new poll with the same tag replaces the old one. fn(unit, n)
-- returning false stops it; `done(unit)` runs when it stops (by false, error, running out, or the
-- janitor dropping it because the unit's updates stalled, e.g. in an idle grid). A poll replaced by
-- a newer one with the same tag stops without `done`: the newer poll owns the cleanup.
-- Generations (polls and CCGEN) come from one counter that is never reset: a timer left from an
-- ended poll or control can never match a later one.
local GEN, GEN_SEQ = {}, 0
local function every(u, tag, ms, total, fn, done)
    local k = key(u) .. ":" .. tag
    GEN_SEQ = GEN_SEQ + 1
    local gen = GEN_SEQ
    GEN[k] = { gen = gen, until_ = now() + total + 10000 }
    local reps = math.max(1, math.floor(total / ms))
    local n = 0
    u:RegisterEvent(function(ev, _, _, x)
        local g = GEN[k]
        if g and g.gen ~= gen then
            x:RemoveEventById(ev)
            return
        end
        local ok, r
        if g then
            n = n + 1
            ok, r = pcall(fn, x, n)
            if not ok then
                log(tag .. ": " .. tostring(r))
            end
        else
            ok, r = true, false -- dropped by the janitor: stop now and clean up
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

-- Movement poll: step(unit, flat yards moved, n) every `ms`. Teleports and map changes are skipped
-- (IsMoving is player-only, so creatures and players are both measured by position).
local function motion(u, tag, ms, total, step, done)
    local lx, ly, lm = u:GetX(), u:GetY(), u:GetMapId()
    every(u, tag, ms, total, function(x, n)
        local cx, cy, cm = x:GetX(), x:GetY(), x:GetMapId()
        local flat = math.sqrt((cx - lx) ^ 2 + (cy - ly) ^ 2)
        local jump = cm ~= lm or flat > ms * 0.04 + 10
        lx, ly, lm = cx, cy, cm
        if jump then
            return
        end
        return step(x, flat, n)
    end, done)
end

-- Every living player and creature within `r` of `c`, without `c` and without triggers.
local function units_near(c, r)
    local out, me = {}, key(c)
    for _, p in ipairs(c:GetPlayersInRange(r) or {}) do
        if key(p) ~= me and not p:IsDead() then
            table.insert(out, p)
        end
    end
    for _, m in ipairs(c:GetCreaturesInRange(r) or {}) do
        if key(m) ~= me and not is_trigger(m) and not m:IsDead() then
            table.insert(out, m)
        end
    end
    return out
end

-- Living units unfriendly to `u` within `r` (no triggers); `creatures` = creatures only.
local function foes(u, r, creatures)
    local out = {}
    for _, v in ipairs(u:GetUnfriendlyUnitsInRange(r) or {}) do
        if not v:IsDead() and not is_trigger(v) and (not creatures or is_creature(v)) then
            table.insert(out, v)
        end
    end
    return out
end

-- Living units within `r` of `c` that the core counts as hostile (`hostile` 1) or friendly (2) to
-- it, without triggers. Unlike "unfriendly", hostile leaves out neutral town folk, critters and
-- same-side players: area control lands on foes only (an area's centre carries the brewer's
-- faction).
local function by_side(c, r, hostile)
    local out, me = {}, key(c)
    for _, p in ipairs(c:GetPlayersInRange(r, hostile) or {}) do
        if key(p) ~= me and not p:IsDead() then
            table.insert(out, p)
        end
    end
    for _, m in ipairs(c:GetCreaturesInRange(r, 0, hostile) or {}) do
        if key(m) ~= me and not is_trigger(m) and not m:IsDead() then
            table.insert(out, m)
        end
    end
    return out
end

local function hostiles(c, r)
    return by_side(c, r, 1)
end

local function emote(u, text)
    if u and not u:IsDead() then
        u:SendUnitEmote(text)
    end
end

local function tell(p, text)
    if p and is_player(p) then
        p:SendBroadcastMessage("|cffb07cff[Alchemy]|r " .. text)
    end
end

local function tell_near(c, r, text)
    for _, p in ipairs(c:GetPlayersInRange(r) or {}) do
        tell(p, text)
    end
end

-- Emitting damage ----------------------------------------------------------------------------------

-- While > 0, damage is our own: the dispatcher skips its handlers.
local EMIT = 0

-- Labelled damage: the unit casts the school's nuke shape on itself.
local function nuke(u, school, amount)
    amount = math.floor((amount or 0) + 0.5)
    if not u or u:IsDead() or amount < 1 then
        return
    end
    EMIT = EMIT + 1
    local ok, err = pcall(E.cast, u, "ctl_nuke_" .. school, amount)
    EMIT = EMIT - 1
    if not ok then
        log("emit: " .. tostring(err))
    end
end

-- Shapes (fixed ids 858500 + n) ------------------------------------------------------------------

local function shape(n, k, from, aura, misc, school, name, icon, set)
    E.shape({ id = C.BASE + n, key = k, from = from, aura = aura, misc = misc, school = school, set = set,
        display = name and { name, icon } or nil })
end

local function aura(n, k, aura_type, misc, name, icon, harmful, extra)
    local set = { Attributes = harmful and C.DEBUFF or C.NOCANCEL, EffectAuraPeriod_1 = "0" }
    for col, v in pairs(extra or {}) do
        set[col] = v
    end
    shape(n, k, E.CLONE.self_aura, aura_type, misc, nil, name, icon, set)
end

-- A hard-control shape: real 10 s duration, castable on another unit (TARGET_UNIT_TARGET_ANY, 100
-- yd), a mechanic for DR and immunities, optionally broken by any damage (AuraInterruptFlags 0x2).
local function control(n, kind, aura_type, mechanic, name, icon, breaks, extra)
    local set = { DurationIndex = "1", ImplicitTargetA_1 = "25", ImplicitTargetB_1 = "0", RangeIndex = "6",
        Mechanic = tostring(mechanic), AuraInterruptFlags = breaks and "2" or "0" }
    for col, v in pairs(extra or {}) do
        set[col] = v
    end
    aura(n, "ctl_cc_" .. kind, aura_type, 0, name, icon, true, set)
end

local NUKE = E.CLONE.nuke
shape(0, "ctl_nuke_physical", NUKE, nil, nil, C.PHYSICAL, "Alchemical Strike", "Ability_Gouge")
shape(1, "ctl_nuke_frost", NUKE, nil, nil, C.FROST, "Alchemical Frost", "Spell_Frost_FrostShock")
shape(2, "ctl_nuke_nature", NUKE, nil, nil, C.NATURE, "Alchemical Blight", "Spell_Nature_CorrosiveBreath")
shape(3, "ctl_nuke_fire", NUKE, nil, nil, C.FIRE, "Alchemical Fire", "Spell_Fire_Fireball02")
shape(4, "ctl_nuke_shadow", NUKE, nil, nil, C.SHADOW, "Alchemical Shadow", "Spell_Shadow_ShadowBolt")
control(5, "stun", 12, 12, "Stunned", "Spell_Frost_Stun")
control(6, "sleep", 12, 10, "Asleep", "Spell_Nature_Sleep", true)
control(7, "root", 26, 7, "Held Fast", "Spell_Nature_StrangleVines")
control(8, "root_break", 26, 7, "Perched", "Spell_Nature_StrangleVines", true)
control(9, "silence", 27, 9, "Choked Silent", "Spell_Holy_Silence")
control(10, "disarm", 67, 3, "Arm Claimed", "Ability_Warrior_Disarm")
control(11, "fear", 7, 5, "Sent Away", "Spell_Shadow_PsychicScream")
control(12, "disorient", 5, 2, "Lost Mind", "Spell_Shadow_MindSteal")
-- Bound arms: MOD_PACIFY_SILENCE (walking allowed); silence mechanic for DR.
control(13, "bind", 60, 9, "Struggling Bands", "Spell_Nature_Web")
control(14, "pacify", 25, 0, "Crushed by Gloom", "Spell_Shadow_SoothingKiss")
-- Dance: MOD_ROOT and, in effect 2, MOD_PACIFY_SILENCE; root mechanic for DR.
control(15, "dance", 26, 7, "Compelled Dance", "Spell_Shadow_Charm", false, {
    Effect_2 = "6", EffectAura_2 = "60", EffectMiscValue_2 = "0", ImplicitTargetA_2 = "25",
    ImplicitTargetB_2 = "0", EffectBasePoints_2 = "0", EffectDieSides_2 = "0", EffectAuraPeriod_2 = "0",
    EffectRadiusIndex_2 = "0", EffectTriggerSpell_2 = "0" })
-- Sap: a stun with the sapped mechanic (DR disorient), broken by damage.
control(16, "sap", 12, 30, "Mesmerized", "Spell_Holy_MindVision", true)
aura(17, "ctl_no_dodge", 49, 0, "Dancing: No Dodge", "Spell_Shadow_Charm", true)
aura(18, "ctl_no_parry", 47, 0, "Dancing: No Parry", "Spell_Shadow_Charm", true)
aura(19, "ctl_no_block", 51, 0, "Dancing: No Block", "Spell_Shadow_Charm", true)
-- Sasabonsam's hoist: KNOCK_BACK_DEST (144) almost straight up: 0.1 yd/s across, 15 yd/s up.
shape(20, "ctl_hoist", NUKE, nil, 1, C.PHYSICAL, nil, nil, { Effect_1 = "144", EffectBasePoints_1 = "150",
    EffectDieSides_1 = "0", Targets = "64", ImplicitTargetB_1 = "0" })
aura(21, "ctl_mk_ward", 4, 0, "Alchemical Ward", "Spell_Holy_Restoration", false)
aura(22, "ctl_immune_charm", 77, 1, "Unridable", "Spell_Holy_Restoration", false)
aura(23, "ctl_inertia", 33, 0, "Inertia", "Spell_Frost_ChillingBlast", true)
aura(24, "ctl_stone", 33, 0, "Turning to Stone", "INV_Stone_04", true)
aura(25, "ctl_net", 33, 0, "Tightening Net", "Spell_Nature_Web", true)
aura(26, "ctl_glue", 33, 0, "Creeping Glue", "Spell_Nature_EarthBind", true)
aura(27, "ctl_entranced", 25, 0, "Entranced", "Spell_Nature_Polymorph", true)

-- One marker (a dummy aura with the effect's name and icon) per effect: the bar shows what holds
-- the unit and for how long; stacks show meters. Fixed order: append only.
local MARKS = {
    { "gyrator_spin", "Gyrator's Spin", "Spell_Nature_Cyclone", true },
    { "puppet_hypnosis", "Puppet Hypnosis", "Spell_Shadow_ShadowWordDominate", true },
    { "handlinger_rider", "Handlinger Rider", "Ability_Rogue_Ambush", true },
    { "owl_delusion", "Owl Delusion", "Ability_Hunter_Pet_Moth", true },
    { "rusalka_pull", "Rusalka Pull", "Spell_Frost_SummonWaterElemental", true },
    { "kremlin_lure", "Kremlin Lure", "INV_Misc_Spyglass_02", true },
    { "sasabonsam_grip", "Sasabonsam's Grip", "Spell_Shadow_UnholyStrength", true },
    { "hand_of_glory", "Hand of Glory", "INV_Torch_Lit", true },
    { "sung_under", "Sung Under", "Spell_Nature_Earthquake", true },
    { "hemlock_climb", "Hemlock Climb", "Spell_Frost_FrozenCore", true },
    { "fairy_ring", "Fairy Ring", "Spell_Nature_FaerieFire", true },
    { "struggling_bands", "Struggling Bands", "Spell_Nature_Web", true },
    { "rumor_has_it", "Rumor Has It", "INV_Misc_Note_02", true },
    { "sleepwalker", "Sleepwalker", "Spell_Nature_Sleep", true },
    { "compelling_tune", "Compelling Tune", "INV_Misc_Bell_01", true },
    { "forehead_talisman", "Forehead Talisman", "INV_Misc_Book_09", true },
    { "margin_note", "Margin Note", "INV_Misc_Book_11", true },
    { "written_name", "Written Name", "INV_Misc_Book_11", true },
    { "scale_of_obedience", "Scale of Obedience", "Spell_Arcane_MindMastery", true },
    { "eggshell", "Eggshell", "INV_Egg_02", true },
    { "mutual_stillness", "Mutual Stillness", "Spell_Nature_StoneClawTotem", false },
    { "librarians_stare", "Librarian's Stare", "INV_Misc_Eye_01", false },
    { "inertia_gaze", "Inertia Gaze", "Spell_Frost_ChillingBlast", false },
    { "stone_admiration", "Stone Admiration", "INV_Stone_04", false },
    { "moth_wing_pattern", "Moth-Wing Pattern", "Ability_Hunter_Pet_Moth", false },
    { "spirit_threads", "Spirit Threads", "Spell_Shadow_LifeDrain", true },
    { "lovestruck", "Lovestruck", "Spell_Shadow_SoothingKiss", true },
    { "mind_wipe", "Mind Wipe", "Spell_Arcane_MassDispel", true },
    { "conflict", "Conflict", "Spell_Shadow_UnholyFrenzy", true },
    { "red_mist", "Red Mist", "Ability_Racial_BloodRage", false },
    { "grudge_eye", "Grudge Eye", "Spell_Shadow_Possession", true },
    { "madness_doll", "Madness Doll", "INV_Misc_Toy_08", false },
    { "contagious_laughter", "Contagious Laughter", "Spell_Shadow_MindRot", true },
    { "choking", "Choking", "Spell_Shadow_DeathScream", true },
    { "tightening_net", "Tightening Net", "Spell_Nature_Web", true },
    { "creeping_glue", "Creeping Glue", "Spell_Nature_EarthBind", true },
    { "st_vitus_dance", "St. Vitus' Dance", "Spell_Fire_Incinerate", true },
    { "moth_restless", "Moth Restless", "Ability_Hunter_Pet_Moth", true },
    { "sandfall", "Sandfall", "Spell_Nature_Drowsy", true },
    { "sudden_sleep", "Sudden Sleep", "Spell_Nature_Sleep", true },
    { "fear_hand", "Fear Hand", "Spell_Shadow_DeathPact", false },
    { "burrowers_lure", "Burrower's Lure", "Spell_Nature_InsectSwarm", true },
    { "dream_vortex", "Dream Vortex", "Spell_Shadow_Twilight", true },
    { "foxfire_lanterns", "Foxfire Lanterns", "Spell_Nature_WispSplode", false },
    { "decoy_racket", "Decoy Racket", "INV_Misc_Bell_01", false },
    { "negative_ghost", "Negative Ghost", "Spell_Shadow_SummonVoidWalker", true },
    { "mesmer_vision", "Mesmer Vision", "Spell_Holy_MindVision", false },
    { "devotion_tree", "Devotion Tree", "Ability_Druid_TreeofLife", false },
}
for i, m in ipairs(MARKS) do
    aura(27 + i, "ctl_mk_" .. m[1], 4, 0, m[2], m[3], m[4])
end
-- 27 + #MARKS = 75: next free 858576.

-- Data rows ---------------------------------------------------------------------------------------
-- id (stable forever, at most 32 characters: rw_alch2_effect.effect), anchor (the recipe idea's
-- main essence; Blood -> life, Fate -> chaos, Space -> motion, Void -> shadow, Sound -> mind).

local ROWS = {
    { id = "gyrator_spin", anchor = "motion", name = "Gyrator's Spin", effect = "Spun around every second: blows that land behind it miss", ward = "Fixed Facing: nothing can turn you, and creatures keep facing their foe", harmful = true },
    { id = "puppet_hypnosis", anchor = "mind", name = "Puppet Hypnosis", effect = "A creature copies the brewer's every step; a player is held still while the brewer stands", ward = "Free Will: your steps cannot be dictated", harmful = true },
    { id = "handlinger_rider", anchor = "mind", name = "Handlinger Rider", effect = "A rider claims an arm (disarm) or a leg (slow); a creature walks where the brewer faces", ward = "Unridable: you cannot be charmed or move-controlled", harmful = true },
    { id = "owl_delusion", anchor = "mind", name = "Owl Delusion", effect = "A creature climbs to the nearest high point and perches until struck; a player is rooted until struck", harmful = true },
    { id = "rusalka_pull", anchor = "cold", name = "Rusalka Pull", effect = "Drawn toward known water; in water slowed and drowning", ward = "Ashore: water cannot hold you, and you breathe under it", harmful = true },
    { id = "kremlin_lure", anchor = "mind", name = "Kremlin Lure", effect = "Pulled step by step toward a point unless it keeps acting", ward = "Iron Will: lures fail on you", harmful = true },
    { id = "sasabonsam_grip", anchor = "shadow", name = "Sasabonsam's Grip", effect = "Now and then hoisted into the air and left dangling (more often under forest trees)", harmful = true },
    { id = "hand_of_glory", anchor = "heat", name = "Hand of Glory", effect = "A candle's smoke freezes the brewer's foes; sleepers near it cannot be woken by hits", ward = "Milk Douse: you snuff candles you touch and wake those near you", harmful = true },
    { id = "sung_under", anchor = "earth", name = "Sung Under", effect = "Each verse sinks it deeper: slowed, rooted, then buried and helpless", ward = "Unsinkable: immune to roots and stuns", harmful = true },
    { id = "hemlock_climb", anchor = "cold", name = "Hemlock Climb", effect = "Numbness climbs: feet slowed, hands disarmed, tongue silenced, heart struck", ward = "Rising Warmth: heart healed, then hands, tongue and feet quickened", harmful = true },
    { id = "fairy_ring", anchor = "chaos", name = "Fairy Ring", effect = "Those in the ring can only dance, unable to dodge, parry or block, until an ally touches them", harmful = true },
    { id = "struggling_bands", anchor = "earth", name = "Struggling Bands", effect = "Arms bound: can walk but not attack or cast; each jump tears a second off", ward = "Slipknot: each jump tears a second off any bind or root on you", harmful = true },
    { id = "rumor_has_it", anchor = "mind", name = "Rumor Has It", effect = "Obeys the brewer's spoken word: kneel, drop, away or sleep (each word hurts the speaker's throat)", ward = "Deaf to Gossip: spoken commands do not reach you", harmful = true },
    { id = "sleepwalker", anchor = "mind", name = "Sleepwalker", effect = "Sleeps on its feet hitting twice as hard, without will of its own, until damage wakes it", ward = "Insomnia: you cannot fall asleep", harmful = true },
    { id = "compelling_tune", anchor = "mind", name = "Compelling Tune", effect = "Must act out the verse: dance, sit or walk forward", ward = "Tone-Deaf: song compulsions do not take", harmful = true },
    { id = "forehead_talisman", anchor = "law", name = "Forehead Talisman", effect = "A creature serves the brewer speaking backwards until its own side knocks the talisman loose; a player speaks backwards and cannot hurt the brewer", ward = "Bare Brow: no talisman sticks, and control aimed at you bounces back", harmful = true },
    { id = "margin_note", anchor = "law", name = "Margin Note", effect = "Cannot harm the brewer", ward = "Locked Pages: you cannot be charmed, commanded or pacified", harmful = true },
    { id = "written_name", anchor = "law", name = "Written Name", effect = "Its name is in the brewer's book: the brewer can call it to their side once", harmful = true },
    { id = "scale_of_obedience", anchor = "mind", name = "Scale of Obedience", effect = "Brewer and target are weighed by mana: a losing creature serves, a losing player is stunned", harmful = true },
    { id = "eggshell", anchor = "life", name = "Eggshell", effect = "A creature is sealed in an egg the brewer can carry; a player is stunned in the shell", harmful = true },
    { id = "mutual_stillness", anchor = "earth", name = "Mutual Stillness", effect = "Your target cannot move while you face it and stand still" },
    { id = "librarians_stare", anchor = "mind", name = "Librarian's Stare", effect = "Creatures cannot advance while you face them, and charge when you turn away" },
    { id = "inertia_gaze", anchor = "cold", name = "Inertia Gaze", effect = "Your target slows more the longer you watch it", ward = "Slippery Form: gazes on you reset every few seconds" },
    { id = "stone_admiration", anchor = "earth", name = "Stone Admiration", effect = "Foes who keep facing you slow, then turn to stone" },
    { id = "moth_wing_pattern", anchor = "mind", name = "Moth-Wing Pattern", effect = "Foes facing you are entranced and drained of mana", ward = "Mirror Sight: gaze effects cannot touch you" },
    { id = "spirit_threads", anchor = "mind", name = "Spirit Threads", effect = "The brewer staying close gathers its threads: a creature becomes a puppet for a while, a player is stunned", ward = "Cut Strings: threads cannot gather on you", harmful = true },
    { id = "lovestruck", anchor = "mind", name = "Lovestruck", effect = "Cannot harm the first creature it sees; a creature drifts after it", ward = "Imprint: you fix on the brewer and speed toward them", harmful = true },
    { id = "mind_wipe", anchor = "mind", name = "Mind Wipe", effect = "A creature forgets the fight and walks home, keeping its wounds; a player is disoriented", ward = "Clean Slate: fears and mind effects are cleansed and kept off", harmful = true },
    { id = "conflict", anchor = "mind", name = "Conflict", effect = "A creature turns on its own nearest friend; a player is disoriented", ward = "Calm Centre: conflict never targets you", harmful = true },
    { id = "red_mist", anchor = "heat", name = "Red Mist", effect = "Much more damage, but hits splash onto your own allies", ward = "Clear Eye: half the fury, none of the blindness" },
    { id = "grudge_eye", anchor = "shadow", name = "Grudge Eye", effect = "Hits fill its anger: when full a creature turns on its allies, a player loses its mind", harmful = true },
    { id = "madness_doll", anchor = "mind", name = "Madness Doll", effect = "Attackers are marked; when the doll tears they turn on their allies" },
    { id = "contagious_laughter", anchor = "mind", name = "Contagious Laughter", effect = "Collapses laughing; those watching may catch it", harmful = true },
    { id = "choking", anchor = "life", name = "Choking", effect = "Silenced and choking until an ally walks up and gestures at it", harmful = true },
    { id = "tightening_net", anchor = "light", name = "Tightening Net", effect = "Every move tightens a slow that eases only standing still", harmful = true },
    { id = "creeping_glue", anchor = "earth", name = "Creeping Glue", effect = "Standing still glues it down; only moving keeps it free", harmful = true },
    { id = "st_vitus_dance", anchor = "mind", name = "St. Vitus' Dance", effect = "Hurts while standing still, and casts made standing still break", harmful = true },
    { id = "moth_restless", anchor = "mind", name = "Moth Restless", effect = "After a few idle seconds it drifts off", ward = "Settled: idle drift cannot move you", harmful = true },
    { id = "sandfall", anchor = "mind", name = "Sandfall", effect = "Idling fills a drowsiness meter; full, it falls asleep until hit", ward = "Waking Watch: you cannot sleep, and standing still restores mana", harmful = true },
    { id = "sudden_sleep", anchor = "mind", name = "Sudden Sleep", effect = "Drops asleep at random moments; any hit wakes it", ward = "Wakeful: immune to sleep", harmful = true },
    { id = "fear_hand", anchor = "shadow", name = "Fear Hand", effect = "Frightened or failing foes near you are choked silent" },
    { id = "burrowers_lure", anchor = "earth", name = "Burrower's Lure", effect = "Burrowers rise from the ground to hunt it", ward = "Earthquiet: burrowers flee from you", harmful = true },
    { id = "dream_vortex", anchor = "mind", name = "Dream Vortex", effect = "Any control landing on one unit in the area lands on all of them", ward = "Own Dreams: control cannot spread to or from you", harmful = true },
    { id = "foxfire_lanterns", anchor = "light", name = "Foxfire Lanterns", effect = "False lights around you draw foes to chase them", ward = "True Lantern: you ignore false lights and lures" },
    { id = "decoy_racket", anchor = "mind", name = "Decoy Racket", effect = "A noise at the spot draws idle creatures to investigate", ward = "Deaf Spot: thrown sounds do not fool you" },
    { id = "negative_ghost", anchor = "shadow", name = "Negative Ghost", effect = "Kneels in gloom muttering, unable to attack", ward = "Bright Mood: you cannot be pacified or made to kneel", harmful = true },
    { id = "mesmer_vision", anchor = "mind", name = "Mesmer Vision", effect = "Creatures near you stare at an apparition, passive until disturbed" },
    { id = "devotion_tree", anchor = "life", name = "Devotion Tree", effect = "Hostile creatures near the sapling stop attacking" },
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

local S = setmetatable({}, { __index = function(t, k)
    local v = {}
    rawset(t, k, v)
    return v
end })

local function begin(id, u, ms, init)
    local st = init or {}
    st.guid = u:GetGUID()
    st.until_ = now() + ms
    S[id][key(u)] = st
    return st
end

local function active(id, k)
    local st = S[id][k]
    if st and not st.closed and st.until_ >= now() then
        return st
    end
    return nil
end

local function finish(id, k, st)
    local cur = S[id][k]
    if cur and (st == nil or cur == st) then
        cur.closed = true
        S[id][k] = nil
    end
end

local function any(ids)
    for i = 1, #ids do
        if next(S[ids[i]]) ~= nil then
            return true
        end
    end
    return false
end

local function has_flag(k, name)
    return active("f_" .. name, k) ~= nil
end

local function flag(u, name, ms)
    local st = begin("f_" .. name, u, ms)
    E.cast(u, "ctl_mk_ward", 0, ms)
    return st
end

-- The effect's marker; `stacks` sets a meter.
local function mark(u, id, ms, stacks)
    if not ms or ms < 250 or u:IsDead() then
        return
    end
    E.cast(u, "ctl_mk_" .. id, 0, ms)
    if stacks then
        local sid = E.SHAPE_ID["ctl_mk_" .. id]
        local a = sid and u:GetAura(sid)
        if a then
            a:SetStackAmount(math.max(1, math.min(255, math.floor(stacks))))
        end
    end
end

local function unmark(u, id)
    local sid = E.SHAPE_ID["ctl_mk_" .. id]
    if sid then
        u:RemoveAura(sid)
    end
end

local function shape_id(k)
    return E.SHAPE_ID[k]
end

-- Shared ledgers (pruned by the janitor).
local L = {
    acted = {}, -- unit key -> last time it dealt damage (Kremlin Lure, Sandfall)
    hit = {}, -- unit key -> last time it took damage (Hand of Glory)
    candles = {}, -- { guid, map, x, y, until_, bk, b, wakes }
    rings = {}, -- { map, x, y, until_ } (Fairy Ring: one ring per spot)
    vortex = {}, -- { guid, map, x, y, r, until_ } (Dream Vortex)
    spots = {}, -- { map, x, y, until_ } (Decoy Racket, Mesmer Vision, Devotion Tree: one per spot)
    water = {}, -- map id -> { { x, y, z } } learned water points (Rusalka Pull)
    names = {}, -- brewer key -> { guid, name, until_ } (Written Name)
    rumor_cd = {}, -- speaker key -> time of the last command
    laughed = {}, -- unit key -> time it last caught the laughter
    lured = {}, -- creature key -> lure end time (Foxfire Lanterns)
}

local F = {}
local H = { damage = {} }

local function on_damage(ids, fn)
    table.insert(H.damage, { ids = ids, fn = fn })
end

-- Which ward flags block a harmful effect, and which effects a Bare Brow reflects to the brewer.
local BLOCK = {
    gyrator_spin = { "fixed_facing" },
    puppet_hypnosis = { "free_will", "unridable" },
    handlinger_rider = { "unridable" },
    owl_delusion = { "unridable" },
    rusalka_pull = { "ashore", "unsinkable" },
    kremlin_lure = { "iron_will", "true_lantern" },
    sung_under = { "unsinkable" },
    rumor_has_it = { "deaf_to_gossip", "locked_pages" },
    sleepwalker = { "insomnia" },
    compelling_tune = { "tone_deaf" },
    forehead_talisman = { "locked_pages", "unridable" },
    margin_note = { "locked_pages" },
    scale_of_obedience = { "locked_pages" },
    spirit_threads = { "cut_strings", "locked_pages" },
    lovestruck = { "unridable" },
    moth_restless = { "settled", "unridable" },
    sandfall = { "insomnia", "tone_deaf" },
    sudden_sleep = { "insomnia" },
    conflict = { "calm_centre" },
    burrowers_lure = { "earthquiet" },
    negative_ghost = { "bright_mood", "locked_pages" },
    dream_vortex = { "own_dreams" },
}
local REFLECT = { forehead_talisman = true, margin_note = true, scale_of_obedience = true, spirit_threads = true,
    handlinger_rider = true, puppet_hypnosis = true, rumor_has_it = true, lovestruck = true }

local NOOP = function() end

-- Who used the brew (the engine sets brew.by / brew.brewer to the user's GUID), on u's map.
function F.brewer(u, brew)
    local g = brew and (brew.by or brew.brewer)
    if g then
        return fetch(u, g)
    end
    return nil
end

-- A harmful effect without a Ward form does nothing under Ward (as the engine's own effects).
-- Ward flags block the effects listed in BLOCK; a Bare Brow sends REFLECT effects to the brewer.
local function define(id, apply, ward)
    if SKIP[id] then
        return
    end
    if not ward and HARMFUL[id] then
        ward = NOOP
    end
    E.define(id, function(u, s, amt, d, brew)
        if not u or u:IsDead() then
            return
        end
        local k = key(u)
        for _, f in ipairs(BLOCK[id] or {}) do
            if has_flag(k, f) then
                return
            end
        end
        if REFLECT[id] and has_flag(k, "bare_brow") then
            if brew and brew.reflected then
                return
            end
            local b = F.brewer(u, brew)
            if b and key(b) ~= k and not b:IsDead() then
                tell(b, "Your " .. id:gsub("_", " ") .. " bounces back from " .. u:GetName() .. ".")
                local g = u:GetGUID()
                local copy = setmetatable({ reflected = true, by = g, brewer = g }, { __index = brew or {} })
                return apply(b, s, amt, d, copy)
            end
            return
        end
        return apply(u, s, amt, d, brew)
    end, ward)
end

-- Hard control (see the header). `by` is who imposes it (a player counts DR). Returns true and the
-- time it got, or false (immune, DR immune, dead, shape not live).
local CCGEN = {}
local LIVE = {}

-- Lua-side diminishing returns for a player whose control the core does not count (a self-cast,
-- or an aura copied with AddAura): within 18 s of the last one, 100 / 50 / 25 %, then immune until
-- 18 s pass. Groups follow the mechanics' DR groups; "pacify" (mechanic 0) and "copied" (Dream
-- Vortex, Hand of Glory) are this file's own.
local PDR = {}
local DR_GROUP = { stun = "stun", sleep = "sleep", root = "root", root_break = "root", dance = "root",
    silence = "silence", bind = "silence", disarm = "disarm", fear = "fear", disorient = "disorient",
    sap = "disorient", pacify = "pacify" }
function F.pdr(u, group)
    local k = key(u) .. ":" .. group
    local t = now()
    local d = PDR[k]
    if not d or t - d.last > 18000 then
        d = { level = 0, last = 0 }
        PDR[k] = d
    end
    local f = ({ 1, 0.5, 0.25 })[d.level + 1]
    if not f then
        return 0
    end
    d.level, d.last = d.level + 1, t
    return f
end

function F.cc(u, kind, ms, by)
    if not u or u:IsDead() then
        return false
    end
    local id = shape_id("ctl_cc_" .. kind)
    if not id then
        return false
    end
    if LIVE[id] == nil then
        LIVE[id] = GetSpellInfo(id) ~= nil or nil
    end
    if not LIVE[id] then
        return false
    end
    ms = math.min(ms or 2000, is_player(u) and (PCAP[kind] or 3000) or 20000)
    if ms < 250 then
        return false
    end
    local c = u
    if by and not by:IsDead() and is_player(by) and key(by) ~= key(u) and by:GetMapId() == u:GetMapId()
        and by:GetDistance(u) <= 60 and by:IsWithinLoS(u) then
        c = by
    end
    if c == u and is_player(u) then
        -- The core neither counts a self-cast for DR nor caps it: count it here.
        ms = math.floor(ms * F.pdr(u, DR_GROUP[kind] or kind))
        if ms < 250 then
            return false
        end
    end
    u:RemoveAura(id)
    c:CastCustomSpell(u, id, true)
    local a = u:GetAura(id)
    if not a then
        return false
    end
    local got = a:GetMaxDuration()
    if not got or got <= 0 or got > C.CC_BASE then
        got = C.CC_BASE
    end
    local want = math.max(250, math.floor(ms * got / C.CC_BASE))
    a:SetMaxDuration(want)
    a:SetDuration(want)
    local gk = key(u) .. ":" .. id
    GEN_SEQ = GEN_SEQ + 1
    CCGEN[gk] = GEN_SEQ
    local gen = CCGEN[gk]
    later(u, want + 250, function(x)
        if CCGEN[gk] == gen then
            CCGEN[gk] = nil
            x:RemoveAura(id)
        end
    end)
    return true, want
end

function F.uncc(u, kind)
    local id = shape_id("ctl_cc_" .. kind)
    if id and u then
        u:RemoveAura(id)
    end
end

-- Ground height at x, y near z (Map:GetHeight). With no height there, ALE returns its last argument
-- (the phase mask we pass), so that value is rejected.
function F.ground(u, x, y, z)
    local map = u:GetMap()
    local pm = u:GetPhaseMask()
    local h = map and map:GetHeight(x, y, pm)
    if type(h) == "number" and h ~= pm and math.abs(h - z) < 15 then
        return h
    end
    return z
end

-- Moves u up to `yards` toward a point: a creature walks (MoveTo); a player gets the lightest stock
-- knockback toward it (never a server spline on a player).
function F.drag(u, tx, ty, tz, yards)
    local x, y = u:GetX(), u:GetY()
    local dx, dy = tx - x, ty - y
    local d = math.sqrt(dx * dx + dy * dy)
    if d < 1.5 then
        return false
    end
    if is_player(u) then
        E.knock(u, 1, { source = { x = x - dx / d, y = y - dy / d, z = u:GetZ() } })
    else
        local f = math.min(1, yards / d)
        local nx, ny = x + dx * f, y + dy * f
        u:MoveTo(0, nx, ny, F.ground(u, nx, ny, tz or u:GetZ()))
    end
    return true
end

-- The unit a gaze is aimed at: a player's selection, a creature's victim.
function F.gaze_target(x)
    local t
    if is_player(x) then
        t = x:GetSelection()
    else
        t = x:GetVictim()
    end
    if t and key(t) ~= key(x) and not t:IsDead() then
        return t
    end
    return nil
end

function F.gaze_immune(v)
    return has_flag(key(v), "mirror_sight")
end

function F.in_list(list, u)
    local k = key(u)
    for _, v in ipairs(list or {}) do
        if key(v) == k then
            return true
        end
    end
    return false
end

-- An invisible centre (trigger) at a point, for `ms`, with a faction.
function F.centre(near, x, y, z, ms, faction)
    local t = near:SpawnCreature(C.TRIGGER, x, y, z, 0, C.TIMED_DESPAWN, ms)
    if t and faction then
        t:SetFaction(faction)
    end
    return t
end

-- An inert visible creature (wisp, sapling, egg) for show, when the world DB has one.
function F.decor(near, entry, x, y, z, ms)
    if not entry then
        return nil
    end
    local c = near:SpawnCreature(entry, x, y, z, 0, C.TIMED_DESPAWN, ms)
    if c then
        c:SetFaction(C.FRIENDLY)
        c:SetReactState(C.PASSIVE)
        c:SetUnitFlags(bit32.bor(c:GetUnitFlags(), C.INERT))
    end
    return c
end

-- One area per spot: true if `list` has a live one (of `kind`, when given) within `r` of x, y on
-- this map.
function F.taken(list, map, x, y, r, kind)
    local t = now()
    for _, rec in ipairs(list) do
        if rec.map == map and rec.until_ > t and (not kind or rec.kind == kind)
            and (rec.x - x) ^ 2 + (rec.y - y) ^ 2 <= r * r then
            return true
        end
    end
    return false
end

-- Where an area effect sits: the brew's source point (a thrown flask, a cloud), else the unit.
function F.where(u, brew)
    local src = brew and brew.source
    if src and src.x then
        return src.x, src.y, src.z or u:GetZ()
    end
    return u:GetX(), u:GetY(), u:GetZ()
end

function F.entry(names)
    for _, n in ipairs(names) do
        local q = WorldDBQuery("SELECT `entry` FROM `creature_template` WHERE `name` = '" .. n .. "' ORDER BY `entry` LIMIT 1")
        if q then
            return q:GetUInt32(0)
        end
    end
    return nil
end

-- Decor creatures (looked up once; any may be missing, then the area is invisible).
local VIS = {
    wisp = F.entry({ "Forest Wisp", "Wisp" }),
    sapling = F.entry({ "Sapling" }),
    egg = F.entry({ "Gorishi Egg", "Silithid Creeper Egg" }),
}

-- Creature fields this file changes: faction (thralls, turned), react state (passive), phase
-- (Eggshell) and health regeneration. Neither death nor evade puts faction or regeneration back,
-- so every change goes through here: the first holder of a field records the original, each holder
-- lets go when its effect ends, and the last one restores it (overlapping effects never save each
-- other's passive state as the "original"). Backstops: the janitor restores entries whose holders
-- all ended over 30 s ago without letting go (stalled grid, error), and an ALE reload (any script
-- change) restores every entry first, since the reload loses these tables
-- (ALE_EVENT_ON_LUA_STATE_CLOSE, below).
local ORIG = {}
local FIELDS = {
    faction = { get = function(c) return c:GetFaction() end, set = function(c, v)
        c:SetFaction(v)
        c:AttackStop()
        c:ClearThreatList()
    end },
    react = { get = function(c) return c:GetReactState() end, set = function(c, v) c:SetReactState(v) end },
    phase = { get = function(c) return c:GetPhaseMask() end, set = function(c, v) c:SetPhaseMask(v, true) end },
    regen = { get = function(c) return c:IsRegeneratingHealth() end, set = function(c, v)
        c:SetRegeneratingHealth(v and true or false)
    end },
}

-- `tag` (one per effect instance) is about to change `field` of creature c for about `ms`.
function F.hold(c, field, tag, ms)
    local k = key(c)
    local o = ORIG[k]
    if not o then
        o = { guid = c:GetGUID(), map = c:GetMapId(), inst = c:GetInstanceId(), f = {} }
        ORIG[k] = o
    end
    local h = o.f[field]
    if not h then
        local orig = FIELDS[field].get(c)
        -- Restless Foes (rustwrath_alchemy_w2_life.lua) switches a creature's regeneration off and
        -- back on by its own timer: its "off" is not the original (the hatch would keep it for good).
        local restless = shape_id("w2l_restless")
        if field == "regen" and not orig and restless and c:HasAura(restless) then
            orig = true
        end
        h = { orig = orig, by = {} }
        o.f[field] = h
    end
    h.by[tag] = now() + (ms or 600000)
end

-- `tag` lets go of `field`; the last holder puts the original back. True when restored (or nobody
-- held it).
function F.let_go(c, field, tag)
    local k = key(c)
    local o = ORIG[k]
    local h = o and o.f[field]
    if not h then
        return true
    end
    h.by[tag] = nil
    if next(h.by) ~= nil then
        return false
    end
    o.f[field] = nil
    if next(o.f) == nil then
        ORIG[k] = nil
    end
    FIELDS[field].set(c, h.orig)
    return true
end

function F.holds(c, field, tag)
    local o = ORIG[key(c)]
    return o ~= nil and o.f[field] ~= nil and o.f[field].by[tag] ~= nil
end

-- Restores entries from the global context (janitor, reload): all of them, or those whose holders
-- all ended over 30 s ago. Runs on the world thread between map updates.
function F.restore_stale(all)
    local t = now()
    for k, o in pairs(ORIG) do
        local last = 0
        for _, h in pairs(o.f) do
            for _, till in pairs(h.by) do
                last = math.max(last, till)
            end
        end
        if all or t > last + 30000 then
            ORIG[k] = nil
            local map = type(GetMapById) == "function" and GetMapById(o.map, o.inst) or nil
            local c = map and map:GetWorldObject(o.guid)
            if c and c:GetTypeId() == 3 then
                for field, h in pairs(o.f) do
                    local ok, err = pcall(FIELDS[field].set, c, h.orig)
                    if not ok then
                        log("restore " .. field .. ": " .. tostring(err))
                    end
                end
            end
        end
    end
end

-- Bound creatures: thralls (follow and fight for a master) and turned ones (attack their own
-- friends). Both swap the faction (held above) and restore it and home afterwards.
function F.unbind(x)
    local k = key(x)
    local st = S.bound[k]
    if not st and not F.holds(x, "faction", "bound") then
        return
    end
    if st then
        finish("bound", k, st)
    end
    F.let_go(x, "faction", "bound")
    x:AttackStop()
    x:ClearThreatList()
    if not x:IsDead() then
        x:MoveHome()
    end
end

function F.can_bind(c)
    -- Never a pet, guardian or totem (anything with an owner), a charmed unit or one already bound
    -- (or not yet let go), nor a Second Breath servant (rustwrath_alchemy_w2_life.lua's "Turned"
    -- marker): it swaps the faction too, and the hold would keep its borrowed faction for good.
    local turned = shape_id("w2l_turned")
    return is_creature(c) and not c:IsDead() and not is_boss(c) and not c:IsCharmed() and not is_trigger(c)
        and active("bound", key(c)) == nil and not F.holds(c, "faction", "bound") and c:GetOwner() == nil
        and not (turned and c:HasAura(turned))
end

-- A thrall: takes the master's faction, follows it and attacks what it attacks.
function F.thrall(c, master, ms)
    if not master or not F.can_bind(c) or master:IsDead() then
        return false
    end
    local ck = key(c)
    local st = begin("bound", c, ms, { master = master:GetGUID() })
    F.hold(c, "faction", "bound", ms)
    c:SetFaction(master:GetFaction())
    c:AttackStop()
    c:ClearThreatList()
    c:MoveFollow(master, 2.5, math.pi * 0.75)
    every(c, "bound", 1000, ms, function(x)
        if S.bound[ck] ~= st then
            return false
        end
        local m = fetch(x, st.master)
        if not m or m:IsDead() then
            return false
        end
        local v = m:GetVictim()
        if v and key(v) ~= ck and not v:IsDead() then
            x:AttackStart(v)
        elseif not x:IsInCombat() then
            x:MoveFollow(m, 2.5, math.pi * 0.75)
        end
    end, function(x)
        if S.bound[ck] == st then
            F.unbind(x)
        end
    end)
    return true
end

-- Turned: attacks its own nearest friends (never a Calm Centre holder), siding with `by`.
function F.turn(c, ms, by)
    if not F.can_bind(c) then
        return false
    end
    local ck = key(c)
    local friends = {}
    for _, f in ipairs(c:GetFriendlyUnitsInRange(15) or {}) do
        if is_creature(f) and not f:IsDead() and not is_trigger(f) and not has_flag(key(f), "calm_centre") then
            table.insert(friends, f:GetGUID())
        end
    end
    if #friends == 0 then
        return false
    end
    local faction = (by and is_player(by)) and by:GetFaction() or C.FALLBACK_FACTION
    local st = begin("bound", c, ms, { friends = friends })
    F.hold(c, "faction", "bound", ms)
    c:SetFaction(faction)
    c:AttackStop()
    c:ClearThreatList()
    local function strike(x)
        local best, bd
        for _, g in ipairs(st.friends) do
            local f = fetch(x, g)
            if f and not f:IsDead() then
                local dd = x:GetDistance(f)
                if not bd or dd < bd then
                    best, bd = f, dd
                end
            end
        end
        if best then
            x:AttackStart(best)
        end
        return best ~= nil
    end
    strike(c)
    emote(c, "turns on its own kind!")
    every(c, "bound", 1000, ms, function(x)
        if S.bound[ck] ~= st then
            return false
        end
        local v = x:GetVictim()
        if not v or v:IsDead() then
            return strike(x)
        end
    end, function(x)
        if S.bound[ck] == st then
            F.unbind(x)
        end
    end)
    return true
end

-- Dispatcher --------------------------------------------------------------------------------------
-- fn(attacker, victim, amount so far, attacker key, victim key) returns a new amount or nil.

local LURE_IDS = { "kremlin_lure", "sandfall" }

E.on_damage(function(a, v, amount)
    if not a or not v or EMIT > 0 then
        return
    end
    local out = amount
    local ak, vk
    if any(LURE_IDS) then
        ak = key(a)
        L.acted[ak] = now()
    end
    if #L.candles > 0 then
        vk = key(v)
        L.hit[vk] = now()
    end
    for _, h in ipairs(H.damage) do
        if any(h.ids) then
            ak = ak or key(a)
            vk = vk or key(v)
            local ok, r = pcall(h.fn, a, v, out, ak, vk)
            if not ok then
                log("damage handler: " .. tostring(r))
            elseif type(r) == "number" then
                out = math.max(0, math.floor(r + 0.5))
            end
        end
    end
    if out ~= amount then
        return out
    end
end)

-- D1 Gyrator's Spin (SIMPLIFY) ----------------------------------------------------------------------
-- Spun every second (players every 2 s: the facing spline halts them); its blows on a victim not in
-- front of it at hit time deal nothing.

define("gyrator_spin", function(u, s, amt, d)
    local ms = span(d, 60000)
    local k = key(u)
    local st = begin("gyrator_spin", u, ms)
    mark(u, "gyrator_spin", ms)
    local arc = math.min(math.pi, 0.6 + s * 0.25)
    every(u, "gyrator_spin", is_player(u) and 2000 or 1000, ms, function(x)
        if S.gyrator_spin[k] ~= st then
            return false
        end
        x:SetFacing(x:GetO() + (math.random() * 2 - 1) * arc)
    end, function()
        finish("gyrator_spin", k, st)
    end)
end, function(u, s, amt, d)
    local ms = span(d)
    flag(u, "fixed_facing", ms)
    if is_creature(u) then
        every(u, "fixed_facing", 1000, ms, function(x)
            local v = x:GetVictim()
            if v then
                x:SetFacingToObject(v)
            end
        end)
    end
end)

on_damage({ "gyrator_spin" }, function(a, v, amount, ak, vk)
    if ak ~= vk and active("gyrator_spin", ak) and not a:IsInFront(v, math.pi * 0.66) then
        return 0
    end
end)

-- D2 Puppet Hypnosis ((dagger)) ------------------------------------------------------------------------------
-- A creature copies the brewer's movement step for step (MoveTo its start + the brewer's offset,
-- hazards included). Player fallback: rooted whenever the brewer stands still (DR root). Without a
-- brewer other than the unit: a plain slow.

define("puppet_hypnosis", function(u, s, amt, d, brew)
    local ms = span(d, 30000)
    local k = key(u)
    local b = F.brewer(u, brew)
    mark(u, "puppet_hypnosis", ms)
    if not b or key(b) == k then
        E.cast(u, "slow", pct(s, 5, 50), ms)
        return
    end
    local st = begin("puppet_hypnosis", u, ms, { b = b:GetGUID(), bx = b:GetX(), by = b:GetY(), vx = u:GetX(),
        vy = u:GetY(), lx = b:GetX(), ly = b:GetY() })
    every(u, "puppet_hypnosis", 500, ms, function(x)
        if S.puppet_hypnosis[k] ~= st then
            return false
        end
        local m = fetch(x, st.b)
        if not m or m:IsDead() then
            return false
        end
        local mx, my = m:GetX(), m:GetY()
        local moved = math.sqrt((mx - st.lx) ^ 2 + (my - st.ly) ^ 2)
        st.lx, st.ly = mx, my
        if moved > 25 then
            return false -- the brewer teleported: the strings snap
        end
        if is_player(x) then
            if moved < 0.2 then
                if not x:HasAura(shape_id("ctl_cc_root")) then
                    F.cc(x, "root", 1500, m)
                end
            else
                F.uncc(x, "root")
            end
        elseif moved >= 0.2 then
            local tx, ty = st.vx + (mx - st.bx), st.vy + (my - st.by)
            x:MoveTo(0, tx, ty, F.ground(x, tx, ty, x:GetZ()))
        end
    end, function()
        finish("puppet_hypnosis", k, st)
    end)
end, function(u, s, amt, d)
    flag(u, "free_will", span(d))
end)

-- D3 Handlinger Rider ((dagger)) -----------------------------------------------------------------------------
-- Each application claims a limb: odd marks an arm (disarm, DR), even a leg (slow). A creature walks
-- where the brewer faces (every 1.5 s a point 6 yd ahead along the brewer's facing). Player
-- fallback: the limb marks only.

define("handlinger_rider", function(u, s, amt, d, brew)
    local ms = span(d, 30000)
    local k = key(u)
    local b = F.brewer(u, brew)
    local st = active("handlinger_rider", k)
    local fresh = st == nil
    if fresh then
        st = begin("handlinger_rider", u, ms, { marks = 0 })
    end
    st.marks = st.marks + 1
    if st.marks % 2 == 1 then
        F.cc(u, "disarm", math.min(ms, 3000 + s * 600), b)
    else
        E.cast(u, "slow", pct(s, 6, 60), math.max(1000, st.until_ - now()))
    end
    mark(u, "handlinger_rider", math.max(1000, st.until_ - now()), st.marks)
    if not fresh or not b or key(b) == k or is_player(u) or is_boss(u) then
        return
    end
    st.b = b:GetGUID()
    every(u, "handlinger_rider", 1500, ms, function(x)
        if S.handlinger_rider[k] ~= st then
            return false
        end
        local m = fetch(x, st.b)
        if not m or m:IsDead() then
            return false
        end
        local o = m:GetO()
        local tx, ty = x:GetX() + 6 * math.cos(o), x:GetY() + 6 * math.sin(o)
        x:MoveTo(0, tx, ty, F.ground(x, tx, ty, x:GetZ()))
    end, function()
        finish("handlinger_rider", k, st)
    end)
end, function(u, s, amt, d)
    local ms = span(d)
    flag(u, "unridable", ms)
    E.cast(u, "ctl_immune_charm", 0, ms)
end)

-- D5 Owl Delusion ((dagger)) ---------------------------------------------------------------------------------
-- A creature walks (passive) to the highest ground on a 5 x 5 grid, 8 yd apart, around it, and
-- perches there rooted until struck. Player fallback: a root that breaks on damage (DR root).

function F.perch(u)
    local map = u:GetMap()
    local x0, y0, z0 = u:GetX(), u:GetY(), u:GetZ()
    local bx, by, bz = x0, y0, z0
    if not map then
        return bx, by, bz
    end
    local pm = u:GetPhaseMask()
    for i = -2, 2 do
        for j = -2, 2 do
            local x, y = x0 + i * 8, y0 + j * 8
            local h = map:GetHeight(x, y, pm)
            if type(h) == "number" and h ~= pm and h > bz + 0.5 and h < z0 + 30 then
                bx, by, bz = x, y, h
            end
        end
    end
    return bx, by, bz
end

define("owl_delusion", function(u, s, amt, d, brew)
    local ms = span(d, 30000)
    mark(u, "owl_delusion", ms)
    if is_player(u) then
        F.cc(u, "root_break", ms, F.brewer(u, brew))
        return
    end
    if is_boss(u) then
        return
    end
    local k = key(u)
    local px, py, pz = F.perch(u)
    local st = begin("owl_delusion", u, ms, { x = px, y = py })
    F.hold(u, "react", "owl", ms)
    u:AttackStop()
    u:SetReactState(C.PASSIVE)
    u:MoveTo(0, px, py, pz)
    emote(u, "flaps its arms and makes for the high ground.")
    every(u, "owl_delusion", 1000, ms, function(x)
        if S.owl_delusion[k] ~= st or st.struck then
            return false
        end
        if not st.perched and (x:GetX() - st.x) ^ 2 + (x:GetY() - st.y) ^ 2 < 9 then
            st.perched = true
            local left = st.until_ - now()
            if left > 500 then
                E.cast(x, "ctl_cc_root", 0, left)
            end
        end
    end, function(x)
        finish("owl_delusion", k, st)
        if st.perched then
            F.uncc(x, "root")
        end
        F.let_go(x, "react", "owl")
    end)
end)

on_damage({ "owl_delusion" }, function(a, v, amount, ak, vk)
    local st = active("owl_delusion", vk)
    if st and amount > 0 and ak ~= vk then
        st.struck = true
    end
end)

-- D6 Rusalka Pull (SIMPLIFY) --------------------------------------------------------------------------
-- Lua has no liquid query at a point, so water is a designer table (WATER: map id -> points) plus
-- points learned live wherever a Rusalka victim was IsInWater. Out of water: dragged 3 yd toward the
-- nearest known water within 40 yd every 2 s. In water: slowed and drowning (frost damage).

local WATER = {
    -- [map id] = { { x, y, z }, ... }: add lakes and rivers here.
}

function F.learn_water(x)
    local m = x:GetMapId()
    L.water[m] = L.water[m] or {}
    local list = L.water[m]
    local px, py = x:GetX(), x:GetY()
    for _, w in ipairs(list) do
        if (w.x - px) ^ 2 + (w.y - py) ^ 2 < 100 then
            return
        end
    end
    table.insert(list, { x = px, y = py, z = x:GetZ() })
    if #list > 60 then
        table.remove(list, 1)
    end
end

function F.nearest_water(x, r)
    local m = x:GetMapId()
    local px, py = x:GetX(), x:GetY()
    local best, bd
    for _, list in ipairs({ WATER[m] or {}, L.water[m] or {} }) do
        for _, w in ipairs(list) do
            local wx, wy, wz = w.x or w[1], w.y or w[2], w.z or w[3]
            local dd = (wx - px) ^ 2 + (wy - py) ^ 2
            if dd <= r * r and (not bd or dd < bd) then
                best, bd = { x = wx, y = wy, z = wz }, dd
            end
        end
    end
    return best
end

define("rusalka_pull", function(u, s, amt, d)
    local ms = span(d, 60000)
    local k = key(u)
    local st = begin("rusalka_pull", u, ms)
    mark(u, "rusalka_pull", ms)
    every(u, "rusalka_pull", 2000, ms, function(x)
        if S.rusalka_pull[k] ~= st then
            return false
        end
        if x:IsInWater() then
            F.learn_water(x)
            E.cast(x, "slow", pct(s, 6, 60), 2500)
            nuke(x, "frost", amt * 0.5)
        else
            local w = F.nearest_water(x, 40)
            if w then
                F.drag(x, w.x, w.y, w.z, 3)
            end
        end
    end, function()
        finish("rusalka_pull", k, st)
    end)
end, function(u, s, amt, d)
    local ms = span(d)
    flag(u, "ashore", ms)
    E.cast(u, "water_breathing", 0, ms)
end)

-- D7 Kremlin Lure ---------------------------------------------------------------------------------
-- Pulled toward a fixed point (the thrown brew's point, else where the brewer stood) every 1 s
-- (players every 2 s, by the lightest knockback), unless it attacked or was casting in the last 2 s.

define("kremlin_lure", function(u, s, amt, d, brew)
    local ms = span(d, 60000)
    local k = key(u)
    local px, py, pz
    if brew and brew.source and brew.source.x then
        px, py, pz = brew.source.x, brew.source.y, brew.source.z or u:GetZ()
    else
        local b = F.brewer(u, brew)
        if not b or key(b) == k then
            return
        end
        px, py, pz = b:GetX(), b:GetY(), b:GetZ()
    end
    local st = begin("kremlin_lure", u, ms, { x = px, y = py, z = pz })
    mark(u, "kremlin_lure", ms)
    every(u, "kremlin_lure", is_player(u) and 2000 or 1000, ms, function(x)
        if S.kremlin_lure[k] ~= st then
            return false
        end
        if x:IsCasting() or (L.acted[k] and now() - L.acted[k] < 2000) then
            return
        end
        F.drag(x, st.x, st.y, st.z, 2.5)
    end, function()
        finish("kremlin_lure", k, st)
    end)
end, function(u, s, amt, d)
    flag(u, "iron_will", span(d))
end)

-- D8 Sasabonsam's Grip (SIMPLIFY) ---------------------------------------------------------------------
-- Trees are not server data, so "under trees" is a list of forest zones (AreaTable ids, checked):
-- there it is hoisted every 5-7 s, elsewhere every 10-14 s. A hoist is a near-vertical knockback,
-- then a stun as it dangles (DR stun; bosses and giants are not knocked, Spell::EffectKnockBack).

local FOREST = {
    [10] = true, [12] = true, [16] = true, [28] = true, [33] = true, [44] = true, [47] = true, [85] = true,
    [130] = true, [139] = true, [141] = true, [148] = true, [267] = true, [331] = true, [357] = true,
    [361] = true, [394] = true, [490] = true, [493] = true, [495] = true, [618] = true, [2817] = true,
    [3430] = true, [3433] = true, [3519] = true, [3521] = true, [3524] = true, [3525] = true, [3711] = true,
}

function F.hoist(x, st)
    local id = shape_id("ctl_hoist")
    if id and not x:IsRooted() then
        x:CastSpellAoF(x:GetX(), x:GetY(), x:GetZ(), id, true)
    end
    emote(x, "is hoisted off the ground by unseen hooked feet!")
    later(x, 700, function(y)
        if active("sasabonsam_grip", key(y)) == st then
            F.cc(y, "stun", is_player(y) and 1500 or 2500, st.b and fetch(y, st.b))
        end
    end)
end

define("sasabonsam_grip", function(u, s, amt, d, brew)
    local ms = span(d, 60000)
    local k = key(u)
    local b = F.brewer(u, brew)
    local st = begin("sasabonsam_grip", u, ms, { b = b and b:GetGUID(), next_ = now() + 2000 })
    mark(u, "sasabonsam_grip", ms)
    every(u, "sasabonsam_grip", 1000, ms, function(x)
        if S.sasabonsam_grip[k] ~= st then
            return false
        end
        if now() < st.next_ then
            return
        end
        local base = FOREST[x:GetZoneId()] and 5000 or 10000
        st.next_ = now() + base + math.random(0, math.floor(base * 0.4))
        F.hoist(x, st)
    end, function()
        finish("sasabonsam_grip", k, st)
    end)
end)

-- D9 Hand of Glory ------------------------------------------------------------------------------------
-- A candle (invisible centre) burns at the spot for up to 15 s: every 2 s its smoke stuns the
-- brewer's foes within 6 yd (hostile to the candle, which carries the brewer's faction; DR stun,
-- counted in Lua when the core does not); while it burns, a sleep, stun or sap on a unit within 8 yd
-- that a hit breaks is put back for the rest of its time (players at most 3 s, 3 times per unit).
-- Milk Douse: a holder within 3 yd snuffs it; the ward also wakes friends within 8 yd.

function F.candle_at(u, r)
    local m, x, y, t = u:GetMapId(), u:GetX(), u:GetY(), now()
    for _, rec in ipairs(L.candles) do
        if rec.map == m and rec.until_ > t and not rec.snuffed and (rec.x - x) ^ 2 + (rec.y - y) ^ 2 <= r * r then
            return rec
        end
    end
    return nil
end

function F.candle_tick(c, rec)
    if rec.snuffed or now() > rec.until_ then
        rec.until_ = 0
        c:DespawnOrUnsummon(0)
        return
    end
    local near = units_near(c, 6)
    for _, v in ipairs(near) do
        if c:GetDistance(v) <= 3 and has_flag(key(v), "milk_douse") then
            rec.snuffed, rec.until_ = true, 0
            tell_near(c, 20, v:GetName() .. " snuffs the Hand of Glory.")
            c:DespawnOrUnsummon(0)
            return
        end
    end
    -- The smoke freezes the brewer's foes (the candle carries the brewer's faction): never neutral
    -- town folk, critters or the brewer's own side.
    local by = rec.b and fetch(c, rec.b)
    for _, v in ipairs(hostiles(c, 6)) do
        if key(v) ~= rec.bk then
            F.cc(v, "stun", is_player(v) and 1500 or 2000, by)
        end
    end
end

define("hand_of_glory", function(u, s, amt, d, brew)
    local ms = span(d, 15000)
    local x, y, z = F.where(u, brew)
    local m = u:GetMapId()
    if F.taken(L.candles, m, x, y, 3) then
        return
    end
    local b = F.brewer(u, brew)
    local t = F.centre(u, x, y, z, ms + 1000, b and b:GetFaction() or u:GetFaction())
    if not t then
        return
    end
    local rec = { guid = t:GetGUID(), map = m, x = x, y = y, until_ = now() + ms, b = b and b:GetGUID(),
        bk = b and key(b), wakes = {} }
    table.insert(L.candles, rec)
    F.aura_hooks(true)
    mark(u, "hand_of_glory", ms)
    tell_near(t, 25, "A Hand of Glory flickers alight: its smoke freezes the foes near it.")
    t:RegisterEvent(function(_, _, _, c)
        local ok, err = pcall(F.candle_tick, c, rec)
        if not ok then
            log("candle: " .. tostring(err))
        end
    end, 2000, math.max(1, math.floor(ms / 2000)))
end, function(u, s, amt, d)
    flag(u, "milk_douse", span(d))
    local list = u:GetFriendlyUnitsInRange(8) or {}
    table.insert(list, u)
    for _, f in ipairs(list) do
        if not f:IsDead() then
            for _, kind in ipairs({ "sleep", "stun", "sap" }) do
                F.uncc(f, kind)
            end
        end
    end
end)

-- Aura remove (hook): a sleep/stun broken by a hit near a burning candle comes back.
function F.glory_rewake(unit, a, mode)
    if #L.candles == 0 or mode ~= 1 then -- AURA_REMOVE_BY_DEFAULT: interrupt flags, scripts
        return
    end
    local k = key(unit)
    if not L.hit[k] or now() - L.hit[k] > 500 then
        return
    end
    local id = a:GetAuraId()
    local si = GetSpellInfo(id)
    if not si or bit32.band(si:GetAllEffectsMechanicMask(), C.WAKE_MASK) == 0 then
        return
    end
    local rec = F.candle_at(unit, 8)
    if not rec then
        return
    end
    local left = a:GetDuration()
    if not left or left < 300 then
        return
    end
    rec.wakes[k] = (rec.wakes[k] or 0) + 1
    if rec.wakes[k] > 3 then
        return
    end
    left = math.min(left, is_player(unit) and 3000 or 10000)
    later(unit, 1, function(x)
        if x:IsDead() or not F.candle_at(x, 8) then
            return
        end
        if is_player(x) then
            -- AddAura skips the core's DR: count it here (with the candle's own stuns).
            left = math.floor(left * F.pdr(x, "stun"))
            if left < 250 then
                return
            end
        end
        local na = x:AddAura(id, x)
        if na then
            na:SetMaxDuration(left)
            na:SetDuration(left)
        end
    end)
end

-- D10 Sung Under --------------------------------------------------------------------------------------
-- Three verses, 3 s apart: slowed, then rooted (DR root), then buried to the chest: stunned
-- (DR stun; players 2 s).

define("sung_under", function(u, s, amt, d, brew)
    local k = key(u)
    local b = F.brewer(u, brew)
    local st = begin("sung_under", u, 9500, { b = b and b:GetGUID() })
    mark(u, "sung_under", 9500)
    E.cast(u, "slow", pct(s, 6, 50), 9500)
    emote(u, "sinks into the softening ground as the first verse rises.")
    every(u, "sung_under", 3000, 9000, function(x, n)
        if S.sung_under[k] ~= st then
            return false
        end
        local by = st.b and fetch(x, st.b)
        if n == 1 then
            F.cc(x, "root", 3000, by)
        elseif n == 2 then
            F.cc(x, "stun", is_player(x) and 2000 or 4000, by)
            emote(x, "is sung under, buried to the chest.")
        end
    end, function()
        finish("sung_under", k, st)
    end)
end, function(u, s, amt, d)
    local ms = span(d)
    flag(u, "unsinkable", ms)
    E.cast(u, "immune_root", 0, ms)
    E.cast(u, "immune_stun", 0, ms)
end)

-- D11 Hemlock Climb -----------------------------------------------------------------------------------
-- Feet slowed at once; 4 s later hands disarmed (DR), 8 s tongue silenced (DR), 12 s the heart is
-- struck (frost, 3 x the amount). Rising Warmth runs in reverse: a heal now, then melee haste,
-- spell power and speed bloom every 4 s for the rest of the ward.

define("hemlock_climb", function(u, s, amt, d, brew)
    local k = key(u)
    local b = F.brewer(u, brew)
    local st = begin("hemlock_climb", u, 13000, { b = b and b:GetGUID() })
    mark(u, "hemlock_climb", 13000)
    E.cast(u, "slow", pct(s, 5, 50), 13000)
    every(u, "hemlock_climb", 4000, 12000, function(x, n)
        if S.hemlock_climb[k] ~= st then
            return false
        end
        local by = st.b and fetch(x, st.b)
        if n == 1 then
            F.cc(x, "disarm", 4000, by)
            emote(x, "loses all feeling in its hands.")
        elseif n == 2 then
            F.cc(x, "silence", 3000, by)
        else
            nuke(x, "frost", amt * 3)
            emote(x, "clutches its chest as the hemlock reaches the heart.")
        end
    end, function()
        finish("hemlock_climb", k, st)
    end)
end, function(u, s, amt, d)
    local ms = span(d)
    local k = key(u)
    local st = begin("rising_warmth", u, ms)
    E.cast(u, "heal", amt * 2)
    E.cast(u, "ctl_mk_ward", 0, ms)
    every(u, "rising_warmth", 4000, 12000, function(x, n)
        if S.rising_warmth[k] ~= st then
            return false
        end
        local left = st.until_ - now()
        if left < 500 then
            return false
        end
        if n == 1 then
            E.cast(x, "melee_haste", pct(s, 3, 30), left)
        elseif n == 2 then
            E.cast(x, "spell_power", s * 4 + x:GetLevel(), left)
        else
            E.cast(x, "speed", pct(s, 4, 40), left)
        end
    end)
end)

-- D12 Fairy Ring --------------------------------------------------------------------------------------
-- A ring (5 yd) at the spot for up to 15 s. Each unit that enters (once per ring; not the brewer,
-- not Tone-Deaf) dances: root + pacify-silence (dance shape, DR root; players at most 4 s, creatures
-- for the ring's rest), dodge, parry and block at -100 %. A friend of the dancer within 2 yd who is
-- not dancing frees it.

function F.release_dance(x)
    F.uncc(x, "dance")
    for _, k in ipairs({ "ctl_no_dodge", "ctl_no_parry", "ctl_no_block" }) do
        x:RemoveAura(shape_id(k))
    end
    x:EmoteState(C.EMOTE_NONE)
end

function F.ring_tick(c, rec)
    if now() > rec.until_ then
        return
    end
    local by = rec.b and fetch(c, rec.b)
    for _, v in ipairs(hostiles(c, 5)) do -- the brewer's foes only (the ring carries its faction)
        local vk = key(v)
        if not rec.caught[vk] and vk ~= rec.bk and not has_flag(vk, "tone_deaf") then
            local hold = math.max(1000, rec.until_ - now())
            local ok, got = F.cc(v, "dance", hold, by)
            if ok then
                rec.caught[vk] = { guid = v:GetGUID(), until_ = now() + got }
                for _, k in ipairs({ "ctl_no_dodge", "ctl_no_parry", "ctl_no_block" }) do
                    E.cast(v, k, -100, got)
                end
                v:EmoteState(C.EMOTE_DANCE)
                emote(v, "is caught in the fairy ring and starts to dance.")
                local cg = rec.caught[vk]
                later(v, got, function(x)
                    if not cg.freed then
                        cg.freed = true
                        x:EmoteState(C.EMOTE_NONE)
                    end
                end)
            else
                rec.caught[vk] = { freed = true }
            end
        end
    end
    -- An outside touch frees a dancer.
    for vk, cg in pairs(rec.caught) do
        if not cg.freed and cg.until_ > now() then
            local v = fetch(c, cg.guid)
            if v then
                for _, f in ipairs(v:GetFriendlyUnitsInRange(2) or {}) do
                    local fc = rec.caught[key(f)]
                    if not is_trigger(f) and not f:IsDead() and (not fc or fc.freed) then
                        cg.freed = true
                        F.release_dance(v)
                        emote(f, "pulls " .. v:GetName() .. " out of the fairy ring.")
                        break
                    end
                end
            end
        end
    end
end

define("fairy_ring", function(u, s, amt, d, brew)
    local ms = span(d, 15000)
    local x, y, z = F.where(u, brew)
    local m = u:GetMapId()
    if F.taken(L.rings, m, x, y, 4) then
        return
    end
    local b = F.brewer(u, brew)
    local t = F.centre(u, x, y, z, ms + 1000, b and b:GetFaction() or u:GetFaction())
    if not t then
        return
    end
    local rec = { map = m, x = x, y = y, until_ = now() + ms, b = b and b:GetGUID(), bk = b and key(b), caught = {} }
    table.insert(L.rings, rec)
    mark(u, "fairy_ring", ms)
    tell_near(t, 20, "A ring of toadstools springs up: whoever steps inside must dance.")
    t:RegisterEvent(function(_, _, _, c)
        local ok, err = pcall(F.ring_tick, c, rec)
        if not ok then
            log("fairy ring: " .. tostring(err))
        end
    end, 1000, math.max(1, math.floor(ms / 1000)))
    F.ring_tick(t, rec)
end)

-- D13 Struggling Bands --------------------------------------------------------------------------------
-- Arms bound: pacify-silence (DR silence; players at most 5 s). A player's jump (IsFalling rising
-- edge, player-only in ALE) tears 1 s off. Slipknot: every jump tears 1 s off any root or bind this
-- file or the engine laid (the stock auras cannot be enumerated from Lua).

local ROOTS = { "ctl_cc_root", "ctl_cc_root_break", "ctl_cc_dance", "ctl_cc_bind", "root" }

function F.jumps(u, tag, ms, on_jump)
    if not is_player(u) then
        return
    end
    local was = u:IsFalling()
    every(u, tag, 250, ms, function(x)
        local f = x:IsFalling()
        if f and not was then
            on_jump(x)
        end
        was = f
    end)
end

function F.tear(x, k, ms)
    local id = shape_id(k)
    local a = id and x:GetAura(id)
    if a then
        local left = a:GetDuration() - ms
        if left <= 0 then
            x:RemoveAura(id)
        else
            a:SetDuration(left)
        end
        return true
    end
    return false
end

define("struggling_bands", function(u, s, amt, d, brew)
    local hold = math.min(span(d), 4000 + s * 1000)
    local ok, got = F.cc(u, "bind", hold, F.brewer(u, brew))
    if not ok then
        return
    end
    mark(u, "struggling_bands", got)
    F.jumps(u, "struggling_bands", got, function(x)
        if F.tear(x, "ctl_cc_bind", 1000) then
            emote(x, "tears at the bands.")
        end
    end)
end, function(u, s, amt, d)
    local ms = span(d)
    flag(u, "slipknot", ms)
    F.jumps(u, "slipknot", ms, function(x)
        for _, k in ipairs(ROOTS) do
            F.tear(x, k, 1000)
        end
    end)
end)

-- D14 Rumor Has It ------------------------------------------------------------------------------------
-- The marked unit believes the brewer's word (any player's, without a known brewer) said within
-- 20 yd: "kneel" (kneel + DR stun), "drop" (DR disarm), "away"/"leave" (DR fear: the core
-- moves it), "sleep" (DR sleep, broken by hits). Each command hurts the speaker's throat; one
-- command per speaker every 4 s.

local COMMANDS = { kneel = "kneel", drop = "drop", away = "away", leave = "away", sleep = "sleep" }

define("rumor_has_it", function(u, s, amt, d, brew)
    local ms = span(d, 120000)
    local b = F.brewer(u, brew)
    local st = begin("rumor_has_it", u, ms, { b = b and key(b) or nil, amt = amt })
    mark(u, "rumor_has_it", ms)
    if b and key(b) ~= key(u) then
        tell(b, u:GetName() .. " will believe what you say: kneel, drop, away or sleep.")
    end
    return st
end, function(u, s, amt, d)
    flag(u, "deaf_to_gossip", span(d))
end)

function F.obey(v, cmd, p)
    if cmd == "kneel" then
        v:SetStandState(C.KNEEL)
        local ok, got = F.cc(v, "stun", is_player(v) and 2000 or 3000, p)
        later(v, ok and got or 500, function(x)
            if not x:IsDead() then
                x:SetStandState(C.STAND)
            end
        end)
    elseif cmd == "drop" then
        F.cc(v, "disarm", 5000, p)
    elseif cmd == "away" then
        F.cc(v, "fear", 2500, p)
    else
        F.cc(v, "sleep", is_player(v) and 3000 or 6000, p)
    end
end

function F.rumor(player, msg)
    if next(S.rumor_has_it) == nil or type(msg) ~= "string" then
        return
    end
    local cmd
    for w in msg:lower():gmatch("%a+") do
        if COMMANDS[w] then
            cmd = COMMANDS[w]
            break
        end
    end
    if not cmd then
        return
    end
    local pk = key(player)
    if L.rumor_cd[pk] and now() - L.rumor_cd[pk] < 4000 then
        return
    end
    local targets, throat = {}, 0
    for k, st in pairs(S.rumor_has_it) do
        if active("rumor_has_it", k) and (st.b == nil or st.b == pk) and k ~= pk then
            table.insert(targets, st.guid)
            throat = math.max(throat, st.amt * 0.4)
        end
    end
    if #targets == 0 then
        return
    end
    L.rumor_cd[pk] = now()
    later(player, 1, function(p)
        local n = 0
        for _, g in ipairs(targets) do
            local v = fetch(p, g)
            if v and not v:IsDead() and p:GetDistance(v) <= 20 and not has_flag(key(v), "deaf_to_gossip") then
                F.obey(v, cmd, p)
                n = n + 1
            end
        end
        if n > 0 then
            nuke(p, "physical", throat)
            tell(p, "Your rumor is taken as fact (" .. n .. "), and your throat burns for it.")
        end
    end)
end

-- D15 Sleepwalker -------------------------------------------------------------------------------------
-- Sleeps on its feet with +100 % damage until damage wakes it (then the bonus stays 5 s). A creature
-- turns passive and wanders (no will of its own); woken, it attacks whoever woke it. Player fallback
-- (never charmed): the damage bonus, a 50 % slow and a short silence (DR) at once; a hit wakes it and
-- clears the slow and silence.

define("sleepwalker", function(u, s, amt, d, brew)
    local ms = span(d, 20000)
    local k = key(u)
    local st = begin("sleepwalker", u, ms)
    mark(u, "sleepwalker", ms)
    E.cast(u, "dmg_done_pct", pct(s, 15, 100), ms)
    emote(u, "falls asleep on its feet.")
    if is_player(u) then
        E.cast(u, "slow", 50, ms)
        F.cc(u, "silence", 3000, F.brewer(u, brew))
        return
    end
    if is_boss(u) then
        return
    end
    F.hold(u, "react", "sleepwalker", ms)
    u:AttackStop()
    u:SetReactState(C.PASSIVE)
    u:MoveRandom(6)
    every(u, "sleepwalker", 1000, ms, function()
        if S.sleepwalker[k] ~= st or st.woke then
            return false
        end
    end, function(x)
        finish("sleepwalker", k, st)
        F.let_go(x, "react", "sleepwalker")
        x:MoveClear(true)
    end)
end, function(u, s, amt, d)
    local ms = span(d)
    flag(u, "insomnia", ms)
    E.cast(u, "immune_sleep", 0, ms)
end)

on_damage({ "sleepwalker" }, function(a, v, amount, ak, vk)
    local st = active("sleepwalker", vk)
    if not st or st.woke or amount <= 0 or ak == vk then
        return
    end
    st.woke = true
    local ag = a:GetGUID()
    later(v, 1, function(x)
        if x:IsDead() then
            return
        end
        emote(x, "wakes with a start.")
        if is_player(x) then
            x:RemoveAura(shape_id("slow"))
            F.uncc(x, "silence")
        else
            F.let_go(x, "react", "sleepwalker")
            local w = fetch(x, ag)
            if w and not w:IsDead() then
                x:AttackStart(w)
            end
        end
        E.cast(x, "dmg_done_pct", 100, 5000)
        finish("sleepwalker", key(x), st)
    end)
end)

-- D16 Compelling Tune ((dagger)) -----------------------------------------------------------------------------
-- A verse every 3 s: dance (dance shape, DR root, 2.5 s), sit (sitting + DR root), walk forward (a
-- creature walks 6 yd ahead; player fallback: the lightest forward knockback).

define("compelling_tune", function(u, s, amt, d, brew)
    local ms = span(d, 30000)
    local k = key(u)
    local b = F.brewer(u, brew)
    local st = begin("compelling_tune", u, ms, { b = b and b:GetGUID() })
    mark(u, "compelling_tune", ms)
    local function verse(x, n)
        local by = st.b and fetch(x, st.b)
        local v = (n - 1) % 3
        if v == 0 then
            if F.cc(x, "dance", 2500, by) then
                x:EmoteState(C.EMOTE_DANCE)
                later(x, 2500, function(y)
                    y:EmoteState(C.EMOTE_NONE)
                end)
            end
        elseif v == 1 then
            x:SetStandState(C.SIT)
            F.cc(x, "root", 2500, by)
            later(x, 2500, function(y)
                if not y:IsDead() then
                    y:SetStandState(C.STAND)
                end
            end)
        elseif is_player(x) then
            E.knock(x, 1, nil, 0, true)
        elseif not is_boss(x) then
            local o = x:GetO()
            local tx, ty = x:GetX() + 6 * math.cos(o), x:GetY() + 6 * math.sin(o)
            x:MoveTo(0, tx, ty, F.ground(x, tx, ty, x:GetZ()))
        end
    end
    verse(u, 1)
    every(u, "compelling_tune", 3000, ms, function(x, n)
        if S.compelling_tune[k] ~= st then
            return false
        end
        verse(x, n + 1)
    end, function()
        finish("compelling_tune", k, st)
    end)
end, function(u, s, amt, d)
    flag(u, "tone_deaf", span(d))
end)

-- D17 Forehead Talisman -------------------------------------------------------------------------------
-- A creature becomes the brewer's thrall (faction + follow/attack poll; up to 20 s) and says its
-- lines backwards; hits from anyone but the brewer knock the talisman loose after 3 + s/2 of them.
-- Player fallback (never charmed): its chat comes out backwards and it cannot hurt the brewer, up
-- to 15 s. Bare Brow reflects it (see define).

local TALISMAN_LINES = { "I obey the paper.", "My master commands.", "The talisman binds me.", "I hear and obey." }

define("forehead_talisman", function(u, s, amt, d, brew)
    local b = F.brewer(u, brew)
    local k = key(u)
    if not b or key(b) == k then
        return
    end
    if is_player(u) then
        local ms = math.min(span(d), 15000)
        begin("forehead_talisman", u, ms, { bk = key(b), player = true })
        mark(u, "forehead_talisman", ms)
        tell(u, "A talisman sticks to your brow: your words come out backwards.")
        return
    end
    local ms = math.min(span(d), 8000 + s * 1500, 20000)
    if not F.thrall(u, b, ms) then
        return
    end
    local st = begin("forehead_talisman", u, ms, { bk = key(b), hits = 0, need = 3 + math.floor(s / 2) })
    mark(u, "forehead_talisman", ms)
    every(u, "forehead_talisman", 5000, ms, function(x, n)
        if S.forehead_talisman[k] ~= st then
            return false
        end
        x:SendUnitSay(string.reverse(TALISMAN_LINES[(n - 1) % #TALISMAN_LINES + 1]), 0)
    end, function(x)
        finish("forehead_talisman", k, st)
        unmark(x, "forehead_talisman")
    end)
end, function(u, s, amt, d)
    flag(u, "bare_brow", span(d))
end)

on_damage({ "forehead_talisman" }, function(a, v, amount, ak, vk)
    -- A talismaned player cannot hurt the brewer.
    local pa = active("forehead_talisman", ak)
    if pa and pa.player and pa.bk == vk then
        return 0
    end
    local st = active("forehead_talisman", vk)
    if st and not st.player and ak ~= st.bk and ak ~= vk and amount > 0 then
        st.hits = st.hits + 1
        if st.hits >= st.need then
            st.until_ = 0
            later(v, 1, function(x)
                finish("forehead_talisman", key(x), st)
                unmark(x, "forehead_talisman")
                emote(x, "shakes the talisman loose.")
                F.unbind(x)
            end)
        end
    end
end)

-- D18 Margin Note -------------------------------------------------------------------------------------
-- It cannot hurt the brewer (its damage to the brewer is 0); a creature also drops the brewer's
-- threat every second.

define("margin_note", function(u, s, amt, d, brew)
    local b = F.brewer(u, brew)
    local k = key(u)
    if not b or key(b) == k then
        return
    end
    local ms = span(d, 60000)
    local st = begin("margin_note", u, ms, { b = b:GetGUID(), bk = key(b) })
    mark(u, "margin_note", ms)
    if is_creature(u) then
        every(u, "margin_note", 1000, ms, function(x)
            if S.margin_note[k] ~= st then
                return false
            end
            local m = fetch(x, st.b)
            if m then
                x:ClearThreat(m)
            end
        end, function()
            finish("margin_note", k, st)
        end)
    end
end, function(u, s, amt, d)
    local ms = span(d)
    flag(u, "locked_pages", ms)
    E.cast(u, "ctl_immune_charm", 0, ms)
end)

on_damage({ "margin_note" }, function(a, v, amount, ak, vk)
    local st = active("margin_note", ak)
    if st and st.bk == vk then
        return 0
    end
end)

-- D19 Written Name ------------------------------------------------------------------------------------
-- The brewer's book holds the name (up to 10 min). The brewer says "come" (or the name) to call it,
-- once: a creature (not a boss) is teleported beside the brewer, a player gets a summon request it
-- can accept or decline (Player:SummonPlayer). Same map, within 100 yd.

define("written_name", function(u, s, amt, d, brew)
    local b = F.brewer(u, brew)
    if not b or key(b) == key(u) or not is_player(b) then
        return
    end
    local ms = span(d, 600000)
    L.names[key(b)] = { guid = u:GetGUID(), name = u:GetName():lower(), until_ = now() + ms }
    mark(u, "written_name", ms)
    tell(b, u:GetName() .. " is written in your book: say \"come\" to call it to your side once.")
end)

function F.call_name(player, msg)
    local pk = key(player)
    local rec = L.names[pk]
    if not rec or type(msg) ~= "string" then
        return
    end
    if rec.until_ < now() then
        L.names[pk] = nil
        return
    end
    local low = msg:lower()
    local called = low:find(rec.name, 1, true) ~= nil
    for w in low:gmatch("%a+") do
        if w == "come" then
            called = true
        end
    end
    if not called then
        return
    end
    L.names[pk] = nil
    local g = rec.guid
    later(player, 1, function(p)
        local v = fetch(p, g)
        if not v or v:IsDead() then
            tell(p, "The name in your book is smudged: nothing answers.")
            return
        end
        if p:GetDistance(v) > 100 or is_boss(v) or (is_creature(v) and v:GetOwner() ~= nil) then
            tell(p, v:GetName() .. " hears its name, but it is beyond your call.")
            return
        end
        unmark(v, "written_name")
        if is_player(v) then
            v:SummonPlayer(p)
            tell(p, "You call " .. v:GetName() .. " by name: a summons is on its way.")
        else
            local x, y, z = p:GetRelativePoint(2, 0)
            v:NearTeleport(x, y, z, p:GetO() + math.pi)
            tell(p, "You call " .. v:GetName() .. " by name, and it appears at your side.")
        end
    end)
end

-- D20 Scale of Obedience ------------------------------------------------------------------------------
-- Brewer and target weighed by mana left: a losing creature serves the winner for 3-8 s (thrall); a
-- losing player is stunned 2 s instead (DR), the brewer included (owner's NO list: no player body
-- is ever controlled).

define("scale_of_obedience", function(u, s, amt, d, brew)
    local b = F.brewer(u, brew)
    if not b or key(b) == key(u) then
        return
    end
    local bm, um = b:GetPower(0), u:GetPower(0)
    if bm == um then
        tell(b, "The scale hangs level: nobody obeys.")
        return
    end
    local win, lose = b, u
    if um > bm then
        win, lose = u, b
    end
    local ms = math.min(8000, 3000 + s * 500)
    mark(lose, "scale_of_obedience", ms)
    emote(lose, "is outweighed on the Scale of Obedience.")
    if is_creature(lose) and is_player(win) and F.thrall(lose, win, ms) then
        return
    end
    F.cc(lose, "stun", 2000, win)
end)

-- D21 Eggshell ----------------------------------------------------------------------------------------
-- A creature (not a boss) is sealed: moved to a holding phase with its health kept (no evade heal),
-- and an egg (a decor "Gorishi Egg" when the world DB has one, else an invisible centre) sits at
-- its spot. The brewer picks the egg up by walking within 3 yd: it follows them. When the effect
-- ends (up to 20 s) the creature hatches where the egg is. Player fallback: stunned 3 s (DR).

define("eggshell", function(u, s, amt, d, brew)
    local b = F.brewer(u, brew)
    if is_player(u) then
        mark(u, "eggshell", 3000)
        F.cc(u, "stun", 3000, b)
        return
    end
    local k = key(u)
    -- Never a boss, a pet or guardian (anything with an owner), a charmed or bound unit, one still
    -- held in the shell, or one mid-dance in Lost-Hope Ball's phase (w3_motion): the hatch would
    -- restore the dance phase as the original and the unit would stay hidden for good.
    if is_boss(u) or is_trigger(u) or u:GetOwner() ~= nil or u:IsCharmed() or active("eggshell", k)
        or active("bound", k) or F.holds(u, "phase", "eggshell")
        or bit32.band(u:GetPhaseMask(), C.BALL_PHASE) ~= 0 then
        return
    end
    local ms = math.min(span(d), 20000)
    local x, y, z = u:GetX(), u:GetY(), u:GetZ()
    local egg = F.decor(u, VIS.egg, x, y, z, ms + 3000) or F.centre(u, x, y, z, ms + 3000, C.FRIENDLY)
    if not egg then
        return
    end
    local st = begin("eggshell", u, ms, { hp = u:GetHealth(), x = x, y = y, z = z,
        egg = egg:GetGUID(), b = b and b:GetGUID() })
    u:AttackStop()
    u:ClearThreatList()
    -- Phase and regeneration are held: the hatch below, the janitor or a reload put them back.
    F.hold(u, "regen", "eggshell", ms)
    F.hold(u, "phase", "eggshell", ms)
    u:SetRegeneratingHealth(false)
    u:SetPhaseMask(C.HOLD_PHASE, true)
    if b then
        tell(b, u:GetName() .. " is sealed in an egg: walk up to it to carry it.")
    end
    local carried = false
    every(egg, "eggshell", 1000, ms, function(e)
        if carried or not st.b then
            return
        end
        local m = fetch(e, st.b)
        if m and e:GetDistance(m) <= 3 then
            carried = true
            e:MoveFollow(m, 1.5, math.pi)
            tell(m, "You pick up the egg.")
        end
    end)
    -- The hatch always runs once the time is up (even if the state was swept or replaced); dead or
    -- alive, the creature gets its phase and regeneration back.
    later(u, ms, function(c)
        if st.hatched then
            return
        end
        st.hatched = true
        finish("eggshell", k, st)
        local e = fetch(c, st.egg)
        local hx, hy, hz = st.x, st.y, st.z
        if e then
            hx, hy, hz = e:GetX(), e:GetY(), e:GetZ()
            e:DespawnOrUnsummon(0)
        end
        F.let_go(c, "phase", "eggshell")
        F.let_go(c, "regen", "eggshell")
        if c:IsDead() then
            return
        end
        c:NearTeleport(hx, hy, hz, c:GetO())
        if c:GetHealth() > st.hp then
            c:SetHealth(math.max(1, st.hp))
        end
        emote(c, "hatches out of the egg.")
    end)
end)

-- D22 Mutual Stillness --------------------------------------------------------------------------------
-- While the bearer stands still facing its target (a player's selection, a creature's victim; a foe
-- within 30 yd in sight), the target is rooted (DR root, 2 s, renewed when it lapses); the root is
-- lifted as soon as the bearer moves or looks away.

define("mutual_stillness", function(u, s, amt, d)
    local ms = span(d, 120000)
    local k = key(u)
    local st = begin("mutual_stillness", u, ms)
    mark(u, "mutual_stillness", ms)
    local function release(x)
        local t = st.held and fetch(x, st.held)
        if t then
            F.uncc(t, "root")
        end
        st.held = nil
    end
    motion(u, "mutual_stillness", 1000, ms, function(x, moved)
        if S.mutual_stillness[k] ~= st then
            return false
        end
        local t = F.gaze_target(x)
        if t and moved < 0.2 and x:GetDistance(t) <= 30 and x:IsInFront(t) and x:IsWithinLoS(t)
            and not F.gaze_immune(t) and F.in_list(x:GetUnfriendlyUnitsInRange(31), t) then
            if st.held and tostring(st.held) ~= key(t) then
                release(x)
            end
            st.held = t:GetGUID()
            if not t:HasAura(shape_id("ctl_cc_root")) then
                F.cc(t, "root", 2000, x)
            end
        elseif st.held then
            release(x)
        end
    end, function(x)
        release(x)
        finish("mutual_stillness", k, st)
    end)
end)

-- D23 Librarian's Stare -------------------------------------------------------------------------------
-- Hostile creatures within 20 yd that the bearer faces (in sight) cannot advance: held by a 1.5 s
-- root renewed each second (creatures only, cast on themselves: no combat from it). The moment the
-- bearer turns away they are let go with a 2 s charge (speed +40 %).

define("librarians_stare", function(u, s, amt, d)
    local ms = span(d, 120000)
    local k = key(u)
    local st = begin("librarians_stare", u, ms, { held = {} })
    mark(u, "librarians_stare", ms)
    every(u, "librarians_stare", 1000, ms, function(x)
        if S.librarians_stare[k] ~= st then
            return false
        end
        local seen = {}
        for _, c in ipairs(foes(x, 20, true)) do
            local ck = key(c)
            if not is_boss(c) and x:IsInFront(c) and x:IsWithinLoS(c) then
                seen[ck] = true
                st.held[ck] = c:GetGUID()
                E.cast(c, "ctl_cc_root", 0, 1500)
            end
        end
        for ck, g in pairs(st.held) do
            if not seen[ck] then
                st.held[ck] = nil
                local c = fetch(x, g)
                if c and not c:IsDead() then
                    F.uncc(c, "root")
                    E.cast(c, "speed", 40, 2000)
                end
            end
        end
    end, function(x)
        for _, g in pairs(st.held) do
            local c = fetch(x, g)
            if c then
                F.uncc(c, "root")
            end
        end
        finish("librarians_stare", k, st)
    end)
end)

-- D24 Inertia Gaze ------------------------------------------------------------------------------------
-- The bearer's target (a foe within 40 yd in sight) slows 10 % more each second it is watched, up
-- to 70 %; losing sight or switching targets resets it. Slippery Form: gazes on the holder reset
-- every 3 s (and Mirror Sight blocks them).

define("inertia_gaze", function(u, s, amt, d)
    local ms = span(d, 120000)
    local k = key(u)
    local st = begin("inertia_gaze", u, ms, { n = 0 })
    mark(u, "inertia_gaze", ms)
    every(u, "inertia_gaze", 1000, ms, function(x)
        if S.inertia_gaze[k] ~= st then
            return false
        end
        local t = F.gaze_target(x)
        if t and (x:GetDistance(t) > 40 or not x:IsWithinLoS(t) or F.gaze_immune(t)
            or not F.in_list(x:GetUnfriendlyUnitsInRange(41), t)) then
            t = nil
        end
        if not t or key(t) ~= st.tk then
            local old = st.t and fetch(x, st.t)
            if old then
                old:RemoveAura(shape_id("ctl_inertia"))
            end
            st.t, st.tk, st.n = t and t:GetGUID(), t and key(t), 0
        end
        if not t then
            return
        end
        st.n = st.n + 1
        if has_flag(st.tk, "slippery") and st.n % 3 == 0 then
            st.n = 0
            t:RemoveAura(shape_id("ctl_inertia"))
            return
        end
        E.cast(t, "ctl_inertia", -math.min(70, st.n * 10), 1500)
    end, function()
        finish("inertia_gaze", k, st)
    end)
end, function(u, s, amt, d)
    flag(u, "slippery", span(d))
end)

-- D25 Stone Admiration --------------------------------------------------------------------------------
-- Foes within 15 yd who keep facing the bearer (in sight): after 2 s slowed 30 %, after 4 s 60 %,
-- after 6 s turned to stone (DR stun; players 2 s, creatures 4 s), then 4 s of grace. Facing away
-- resets them.

define("stone_admiration", function(u, s, amt, d)
    local ms = span(d, 120000)
    local k = key(u)
    local st = begin("stone_admiration", u, ms, { n = {} })
    mark(u, "stone_admiration", ms)
    every(u, "stone_admiration", 1000, ms, function(x)
        if S.stone_admiration[k] ~= st then
            return false
        end
        local seen = {}
        for _, v in ipairs(foes(x, 15)) do
            local vk = key(v)
            if not F.gaze_immune(v) and v:IsInFront(x) and x:IsWithinLoS(v) then
                seen[vk] = true
                local c = (st.n[vk] or 0) + 1
                if has_flag(vk, "slippery") and c > 0 and c % 3 == 0 then
                    c = 0
                end
                st.n[vk] = c
                if c == 2 then
                    E.cast(v, "ctl_stone", -30, 3000)
                elseif c == 4 then
                    E.cast(v, "ctl_stone", -60, 3000)
                elseif c >= 6 then
                    v:RemoveAura(shape_id("ctl_stone"))
                    if F.cc(v, "stun", is_player(v) and 2000 or 4000, x) then
                        emote(v, "turns to stone in admiration.")
                    end
                    st.n[vk] = -4
                end
            end
        end
        for vk in pairs(st.n) do
            if not seen[vk] then
                st.n[vk] = nil
            end
        end
    end, function()
        finish("stone_admiration", k, st)
    end)
end)

-- D26 Moth-Wing Pattern (SIMPLIFY) --------------------------------------------------------------------
-- Foes within 20 yd who have faced the bearer for over a second are entranced (MOD_PACIFY, 1.5 s,
-- renewed while they keep looking) and drained of mana each second, the bearer gaining it; turning
-- their backs drops it. The mirrored camera is client work and is not built. The catalog lists it
-- as harmful, but the pattern sits on the bearer and hurts those who look, so the row is helpful:
-- a smoke gives it to friends. Mirror Sight: gaze effects (D22-D26) cannot touch the holder.

define("moth_wing_pattern", function(u, s, amt, d)
    local ms = span(d, 120000)
    local k = key(u)
    local st = begin("moth_wing_pattern", u, ms, { n = {} })
    mark(u, "moth_wing_pattern", ms)
    local drain = math.max(1, math.floor(amt * 0.3))
    every(u, "moth_wing_pattern", 1000, ms, function(x)
        if S.moth_wing_pattern[k] ~= st then
            return false
        end
        local seen = {}
        for _, v in ipairs(foes(x, 20)) do
            local vk = key(v)
            if not F.gaze_immune(v) and v:IsInFront(x) and x:IsWithinLoS(v) then
                seen[vk] = true
                st.n[vk] = (st.n[vk] or 0) + 1
                -- A player is pacified under Lua-side DR (the renewals would otherwise hold it as long
                -- as it looks: up to about 2.6 s per 18 s).
                local hold = 0
                if st.n[vk] >= 2 then
                    hold = is_player(v) and math.floor(1500 * F.pdr(v, "pacify")) or 1500
                end
                if hold >= 250 then
                    E.cast(v, "ctl_entranced", 0, hold)
                    if v:GetMaxPower(0) > 0 then
                        local n = math.min(v:GetPower(0), drain)
                        if n > 0 then
                            v:ModifyPower(-n, 0)
                            if x:GetMaxPower(0) > 0 then
                                x:ModifyPower(n, 0)
                            end
                        end
                    end
                end
            end
        end
        for vk in pairs(st.n) do
            if not seen[vk] then
                st.n[vk] = nil
            end
        end
    end, function()
        finish("moth_wing_pattern", k, st)
    end)
end, function(u, s, amt, d)
    flag(u, "mirror_sight", span(d))
end)

-- D27 Spirit Threads ----------------------------------------------------------------------------------
-- While the brewer stays within 8 yd, a thread gathers each second (the marker's stacks; away, one
-- frays). At 10 - s/2 threads (at least 5): a creature becomes the brewer's puppet (thrall, 4-8 s),
-- a player is stunned 2 s (DR); then 15 s before the next.

define("spirit_threads", function(u, s, amt, d, brew)
    local b = F.brewer(u, brew)
    local k = key(u)
    if not b or key(b) == k then
        return
    end
    local ms = span(d, 60000)
    local st = begin("spirit_threads", u, ms, { b = b:GetGUID(), n = 0, need = math.max(5, 10 - math.floor(s / 2)), cd = 0 })
    mark(u, "spirit_threads", ms)
    every(u, "spirit_threads", 1000, ms, function(x)
        if S.spirit_threads[k] ~= st then
            return false
        end
        local m = fetch(x, st.b)
        if not m or m:IsDead() then
            return
        end
        if x:GetDistance(m) <= 8 then
            st.n = st.n + 1
        else
            st.n = math.max(0, st.n - 1)
        end
        local left = st.until_ - now()
        if left > 500 then
            mark(x, "spirit_threads", left, math.max(1, st.n))
        end
        if st.n >= st.need and now() >= st.cd then
            st.n, st.cd = 0, now() + 15000
            emote(x, "is pulled taut by its own spirit threads.")
            if not (is_creature(x) and F.thrall(x, m, math.min(8000, 4000 + s * 500))) then
                F.cc(x, "stun", 2000, m)
            end
        end
    end, function()
        finish("spirit_threads", k, st)
    end)
end, function(u, s, amt, d)
    flag(u, "cut_strings", span(d))
end)

-- D28 Lovestruck ((dagger)) ----------------------------------------------------------------------------------
-- The beloved is the nearest unit it can see within 30 yd: its damage to the beloved is 0, and a
-- creature drops the beloved from its threat and drifts after it when idle. Player fallback: only
-- the harmlessness toward the beloved. Imprint (ward): the holder fixes on the brewer: speed +s*6 %
-- for 1.5 s whenever it closes in; a creature holder follows the brewer when idle.

define("lovestruck", function(u, s, amt, d)
    local k = key(u)
    local best, bd
    for _, v in ipairs(units_near(u, 30)) do
        local dd = u:GetDistance(v)
        if (not bd or dd < bd) and u:IsWithinLoS(v) then
            best, bd = v, dd
        end
    end
    if not best then
        return
    end
    local ms = span(d, 60000)
    local st = begin("lovestruck", u, ms, { g = best:GetGUID(), bk = key(best) })
    mark(u, "lovestruck", ms)
    emote(u, "gazes adoringly at " .. best:GetName() .. ".")
    if not is_creature(u) or is_boss(u) then
        return
    end
    every(u, "lovestruck", 2000, ms, function(x)
        if S.lovestruck[k] ~= st then
            return false
        end
        local bel = fetch(x, st.g)
        if not bel or bel:IsDead() then
            return false
        end
        local v = x:GetVictim()
        if v and key(v) == st.bk then
            x:AttackStop()
            x:ClearThreat(bel)
            v = nil
        end
        if not v then
            x:MoveFollow(bel, 2, math.pi / 2)
        end
    end, function()
        finish("lovestruck", k, st)
    end)
end, function(u, s, amt, d, brew)
    local ms = span(d)
    flag(u, "imprint", ms)
    local b = F.brewer(u, brew)
    if not b or key(b) == key(u) then
        return
    end
    local g = b:GetGUID()
    local last = u:GetDistance(b)
    every(u, "imprint", 1000, ms, function(x)
        local m = fetch(x, g)
        if not m then
            return false
        end
        local dist = x:GetDistance(m)
        if dist < last - 0.5 then
            E.cast(x, "speed", pct(s, 6, 50), 1500)
        end
        last = dist
        if is_creature(x) and not x:IsInCombat() and dist > 4 then
            x:MoveFollow(m, 2, math.pi)
        end
    end)
end)

on_damage({ "lovestruck" }, function(a, v, amount, ak, vk)
    local st = active("lovestruck", ak)
    if st and st.bk == vk then
        return 0
    end
end)

-- D29 Mind Wipe ---------------------------------------------------------------------------------------
-- A creature (not a boss) forgets the fight: threat and combat cleared, passive, walking home with
-- regeneration off; at home (or after 15 s) its health is set back to what it had (the damage
-- stays), regeneration comes back, and 3 s later its react state. Player fallback: disoriented 2 s
-- (DR-less disorient mechanic; short). Clean Slate: the holder's fear, disorient, sleep, pacify,
-- dance and bind auras from alchemy go, it is immune to fear and disorient, and a bound creature
-- is released.

local MIND_KINDS = { "fear", "disorient", "sleep", "pacify", "dance", "bind", "sap" }

define("mind_wipe", function(u, s, amt, d, brew)
    if is_player(u) then
        mark(u, "mind_wipe", 2000)
        F.cc(u, "disorient", 2000, F.brewer(u, brew))
        return
    end
    local k = key(u)
    if is_boss(u) or active("mind_wipe", k) then
        return
    end
    F.unbind(u)
    local st = begin("mind_wipe", u, 15000, { hp = u:GetHealth() })
    mark(u, "mind_wipe", 15000)
    F.hold(u, "react", "mind_wipe", 18000)
    F.hold(u, "regen", "mind_wipe", 15000)
    u:ClearThreatList()
    u:AttackStop()
    u:ClearInCombat()
    u:SetRegeneratingHealth(false)
    u:SetReactState(C.PASSIVE)
    u:MoveHome()
    emote(u, "blinks, forgets the fight and wanders home.")
    every(u, "mind_wipe", 500, 15000, function(x)
        if S.mind_wipe[k] ~= st then
            return false
        end
        local hx, hy = x:GetHomePosition()
        if hx and (x:GetX() - hx) ^ 2 + (x:GetY() - hy) ^ 2 < 9 then
            return false
        end
    end, function(x)
        finish("mind_wipe", k, st)
        unmark(x, "mind_wipe")
        if not x:IsDead() and x:GetHealth() > st.hp then
            x:SetHealth(math.max(1, st.hp))
        end
        F.let_go(x, "regen", "mind_wipe")
        later(x, 3000, function(y)
            F.let_go(y, "react", "mind_wipe")
        end)
    end)
end, function(u, s, amt, d)
    local ms = math.min(span(d), 10000)
    flag(u, "clean_slate", ms)
    for _, kind in ipairs(MIND_KINDS) do
        F.uncc(u, kind)
    end
    u:RemoveAura(shape_id("fear"))
    u:RemoveAura(shape_id("confuse"))
    u:RemoveAura(shape_id("ctl_entranced"))
    E.cast(u, "immune_fear", 0, ms)
    E.cast(u, "immune_disorient", 0, ms)
    if is_creature(u) then
        F.unbind(u)
    end
end)

-- D30 Conflict ----------------------------------------------------------------------------------------
-- The single-target version: a creature turns on its own nearest friends (6-15 s), siding with the
-- brewer's faction. The area version is a smoke of it. Player fallback: disoriented 2.5 s. Calm
-- Centre: never chosen as a target.

define("conflict", function(u, s, amt, d, brew)
    local b = F.brewer(u, brew)
    local ms = math.min(span(d), 6000 + s * 1000, 15000)
    mark(u, "conflict", ms)
    if is_creature(u) and F.turn(u, ms, b) then
        return
    end
    if is_player(u) then
        F.cc(u, "disorient", 2500, b)
    end
end, function(u, s, amt, d)
    flag(u, "calm_centre", span(d))
end)

-- D31 Red Mist ----------------------------------------------------------------------------------------
-- Damage done +s*10 % (cap 100 %), and every hit splashes 40 % of itself onto one of the bearer's
-- own allies within 5 yd of the victim (at most every 1.5 s): it cannot tell friend from foe.
-- Clear Eye: half the bonus and no splash.

define("red_mist", function(u, s, amt, d)
    local ms = span(d)
    begin("red_mist", u, ms, { cd = 0 })
    mark(u, "red_mist", ms)
    E.cast(u, "dmg_done_pct", pct(s, 10, 100), ms)
end, function(u, s, amt, d)
    local ms = span(d)
    flag(u, "clear_eye", ms)
    E.cast(u, "dmg_done_pct", pct(s, 5, 50), ms)
end)

on_damage({ "red_mist" }, function(a, v, amount, ak, vk)
    local st = active("red_mist", ak)
    if not st or ak == vk or amount <= 0 or now() < st.cd or has_flag(ak, "clear_eye") then
        return
    end
    local pick
    for _, f in ipairs(a:GetFriendlyUnitsInRange(a:GetDistance(v) + 6) or {}) do
        local fk = key(f)
        -- Allies in the fight only: players and owned units (pets, guardians), never town folk.
        if fk ~= vk and fk ~= ak and not f:IsDead() and not is_trigger(f) and v:GetDistance(f) <= 5
            and (is_player(f) or f:GetOwner() ~= nil) then
            pick = f
            break
        end
    end
    if not pick then
        return
    end
    st.cd = now() + 1500
    local g, splash = pick:GetGUID(), amount * 0.4
    later(a, 1, function(x)
        local f = fetch(x, g)
        if f then
            nuke(f, "physical", splash)
        end
    end)
end)

-- D32 Grudge Eye --------------------------------------------------------------------------------------
-- Each hit taken fills anger by 10 + the share of maximum health it took; at 100 the grudge takes
-- it (20 s between): a creature turns on its allies for 6 s, a player is disoriented 2.5 s and
-- hits 30 % harder for 6 s.

define("grudge_eye", function(u, s, amt, d, brew)
    local ms = span(d, 60000)
    local b = F.brewer(u, brew)
    begin("grudge_eye", u, ms, { anger = 0, cd = 0, b = b and b:GetGUID() })
    mark(u, "grudge_eye", ms)
end)

on_damage({ "grudge_eye" }, function(a, v, amount, ak, vk)
    local st = active("grudge_eye", vk)
    if not st or ak == vk or amount <= 0 then
        return
    end
    st.anger = st.anger + 10 + math.floor(amount * 100 / math.max(1, v:GetMaxHealth()))
    if st.anger < 100 or now() < st.cd then
        return
    end
    st.anger, st.cd = 0, now() + 20000
    later(v, 1, function(x)
        if x:IsDead() or active("grudge_eye", key(x)) ~= st then
            return
        end
        local b = st.b and fetch(x, st.b)
        emote(x, "is possessed by its grudge!")
        if is_creature(x) and F.turn(x, 6000, b) then
            return
        end
        if is_player(x) then
            F.cc(x, "disorient", 2500, b)
            E.cast(x, "dmg_done_pct", 30, 6000)
        end
    end)
end)

-- D33 Madness Doll ------------------------------------------------------------------------------------
-- Everyone who damages the bearer is marked; when the doll tears (the effect's end, at most 30 s,
-- or the 12th mark) every marked attacker within 40 yd turns on its allies: creatures for 5 s,
-- players are disoriented 2.5 s.

function F.tear_doll(x, st)
    if st.torn then
        return
    end
    st.torn = true
    finish("madness_doll", key(x), st)
    unmark(x, "madness_doll")
    emote(x, "clutches a madness doll as it tears apart.")
    for _, g in pairs(st.marks) do
        local m = fetch(x, g)
        if m and not m:IsDead() and x:GetDistance(m) <= 40 then
            if not (is_creature(m) and F.turn(m, 5000, x)) and is_player(m) then
                F.cc(m, "disorient", 2500, x)
            end
        end
    end
end

define("madness_doll", function(u, s, amt, d)
    local ms = span(d, 30000)
    local k = key(u)
    local st = begin("madness_doll", u, ms, { marks = {}, n = 0 })
    mark(u, "madness_doll", ms)
    later(u, ms, function(x)
        if S.madness_doll[k] == st then
            F.tear_doll(x, st)
        end
    end)
end)

on_damage({ "madness_doll" }, function(a, v, amount, ak, vk)
    local st = active("madness_doll", vk)
    if not st or ak == vk or amount <= 0 or st.marks[ak] then
        return
    end
    st.marks[ak] = a:GetGUID()
    st.n = st.n + 1
    if st.n >= 12 then
        later(v, 1, function(x)
            F.tear_doll(x, st)
        end)
    end
end)

-- D34 Contagious Laughter -----------------------------------------------------------------------------
-- Collapses laughing: DR stun (players 2 s, creatures 4 s) with the laugh emote state. Each second
-- anyone of its own side within 10 yd facing the laugher has a 25 % chance to catch it (once per 20 s per unit, at
-- most three hand-offs from the first laugher).

function F.laugh(u, s, gen, by)
    local k = key(u)
    if L.laughed[k] and now() - L.laughed[k] < 20000 then
        return
    end
    local ok, got = F.cc(u, "stun", is_player(u) and 2000 or 4000, by)
    if not ok then
        return
    end
    L.laughed[k] = now()
    mark(u, "contagious_laughter", got)
    u:EmoteState(C.EMOTE_LAUGH)
    emote(u, "collapses, helpless with laughter.")
    later(u, got, function(x)
        x:EmoteState(C.EMOTE_NONE)
    end)
    if gen >= 3 then
        return
    end
    local bg = by and by:GetGUID()
    local bk = by and key(by)
    every(u, "contagious_laughter", 1000, got, function(x)
        -- It spreads among the laugher's own side (friendly to it: never neutral town folk), never to
        -- the brewer.
        for _, v in ipairs(by_side(x, 10, 2)) do
            if key(v) ~= bk and v:IsInFront(x) and math.random() < 0.25 then
                F.laugh(v, s, gen + 1, bg and fetch(x, bg))
            end
        end
    end)
end

define("contagious_laughter", function(u, s, amt, d, brew)
    F.laugh(u, s, 0, F.brewer(u, brew))
end)

-- D35 Choking -----------------------------------------------------------------------------------------
-- Silenced (DR; players at most 3 s) and choking (physical damage every 2 s) for up to 15 s, until a
-- friendly player within 5 yd aims any emote at it (/point, /hug... the text emote hook carries the
-- target).

define("choking", function(u, s, amt, d, brew)
    local ms = math.min(span(d), 15000)
    local k = key(u)
    local b = F.brewer(u, brew)
    local st = begin("choking", u, ms)
    mark(u, "choking", ms)
    F.cc(u, "silence", ms, b)
    emote(u, "clutches its throat, choking.")
    every(u, "choking", 2000, ms, function(x)
        if S.choking[k] ~= st then
            return false
        end
        nuke(x, "physical", amt * 0.4)
    end, function(x)
        finish("choking", k, st)
    end)
end)

function F.clear_airway(player, guid)
    if next(S.choking) == nil or not guid then
        return
    end
    local vk = tostring(guid)
    local st = active("choking", vk)
    if not st or vk == key(player) then
        return
    end
    later(player, 1, function(p)
        local v = fetch(p, st.guid)
        if not v or p:GetDistance(v) > 5 or not F.in_list(v:GetFriendlyUnitsInRange(6), p) then
            return
        end
        finish("choking", vk, st)
        F.uncc(v, "silence")
        unmark(v, "choking")
        emote(p, "clears " .. v:GetName() .. "'s airway.")
    end)
end

-- D36 Tightening Net / D37 Creeping Glue / D38 St. Vitus' Dance / D39 Moth Restless -----------------
-- Movement polls (1 s, by position: IsMoving is player-only in ALE).

define("tightening_net", function(u, s, amt, d)
    local ms = span(d, 60000)
    local k = key(u)
    local st = begin("tightening_net", u, ms, { n = 0 })
    mark(u, "tightening_net", ms)
    local per = pct(s, 1.5, 10)
    motion(u, "tightening_net", 1000, ms, function(x, moved)
        if S.tightening_net[k] ~= st then
            return false
        end
        if moved >= 0.5 then
            st.n = math.min(8, st.n + 1)
        else
            st.n = math.max(0, st.n - 1)
        end
        if st.n > 0 then
            E.cast(x, "ctl_net", -math.min(80, st.n * per), 1500)
        else
            x:RemoveAura(shape_id("ctl_net"))
        end
    end, function(x)
        finish("tightening_net", k, st)
    end)
end)

define("creeping_glue", function(u, s, amt, d, brew)
    local ms = span(d, 60000)
    local k = key(u)
    local b = F.brewer(u, brew)
    local st = begin("creeping_glue", u, ms, { n = 0, b = b and b:GetGUID() })
    mark(u, "creeping_glue", ms)
    local need = math.max(3, 6 - math.floor(s / 3))
    motion(u, "creeping_glue", 1000, ms, function(x, moved)
        if S.creeping_glue[k] ~= st then
            return false
        end
        if moved >= 0.5 then
            st.n = 0
            x:RemoveAura(shape_id("ctl_glue"))
            return
        end
        st.n = st.n + 1
        if st.n >= need then
            st.n = 0
            x:RemoveAura(shape_id("ctl_glue"))
            F.cc(x, "root", 2000 + s * 200, st.b and fetch(x, st.b))
            emote(x, "is glued fast to the ground.")
        else
            E.cast(x, "ctl_glue", -math.min(70, st.n * 15), 1500)
        end
    end, function()
        finish("creeping_glue", k, st)
    end)
end)

define("st_vitus_dance", function(u, s, amt, d)
    local ms = span(d, 60000)
    local k = key(u)
    local st = begin("st_vitus_dance", u, ms)
    mark(u, "st_vitus_dance", ms)
    motion(u, "st_vitus_dance", 1000, ms, function(x, moved)
        if S.st_vitus_dance[k] ~= st then
            return false
        end
        if moved < 0.3 then
            nuke(x, "fire", amt * 0.4)
            if x:IsCasting() then
                x:InterruptSpell(1)
            end
        end
    end, function()
        finish("st_vitus_dance", k, st)
    end)
end)

-- Moth Restless ((dagger)): after 4 - s/3 idle seconds (at least 2) it drifts 6-10 yd in a random
-- direction: a creature walks (not a boss); player fallback: the lightest stock knockback that way.
define("moth_restless", function(u, s, amt, d)
    local ms = span(d, 60000)
    local k = key(u)
    local st = begin("moth_restless", u, ms, { idle = 0 })
    mark(u, "moth_restless", ms)
    local need = math.max(2, 4 - math.floor(s / 3))
    motion(u, "moth_restless", 1000, ms, function(x, moved)
        if S.moth_restless[k] ~= st then
            return false
        end
        if moved >= 0.3 or x:IsCasting() then
            st.idle = 0
            return
        end
        st.idle = st.idle + 1
        if st.idle < need or is_boss(x) then
            return
        end
        st.idle = 0
        local a = math.random() * 2 * math.pi
        local r = 6 + math.random() * 4
        F.drag(x, x:GetX() + r * math.cos(a), x:GetY() + r * math.sin(a), x:GetZ(), r)
    end, function()
        finish("moth_restless", k, st)
    end)
end, function(u, s, amt, d)
    flag(u, "settled", span(d))
end)

-- D40 Sandfall / D41 Sudden Sleep ---------------------------------------------------------------------

-- Sandfall: each idle second (not moving, not casting, no damage dealt in 2 s) fills the meter (the
-- marker's stacks), activity drains it; full (8 - s/2, at least 4) it falls asleep (DR sleep, broken
-- by hits; players 3 s, creatures 8 s). Waking Watch: immune to sleep, mana while standing still.
define("sandfall", function(u, s, amt, d, brew)
    local ms = span(d, 60000)
    local k = key(u)
    local b = F.brewer(u, brew)
    local st = begin("sandfall", u, ms, { n = 0, b = b and b:GetGUID() })
    local need = math.max(4, 8 - math.floor(s / 2))
    mark(u, "sandfall", ms, 1)
    motion(u, "sandfall", 1000, ms, function(x, moved)
        if S.sandfall[k] ~= st then
            return false
        end
        local idle = moved < 0.3 and not x:IsCasting() and not (L.acted[k] and now() - L.acted[k] < 2000)
        st.n = idle and st.n + 1 or math.max(0, st.n - 1)
        if st.n >= need then
            st.n = 0
            if F.cc(x, "sleep", is_player(x) and 3000 or 8000, st.b and fetch(x, st.b)) then
                emote(x, "nods off in the falling sand.")
            end
        end
        local left = st.until_ - now()
        if left > 500 then
            mark(x, "sandfall", left, math.max(1, st.n))
        end
    end, function()
        finish("sandfall", k, st)
    end)
end, function(u, s, amt, d)
    local ms = span(d)
    flag(u, "insomnia", ms)
    E.cast(u, "immune_sleep", 0, ms)
    local regen = math.max(1, math.floor(amt / 3))
    motion(u, "waking_watch", 1000, ms, function(x, moved)
        if moved < 0.3 then
            E.cast(x, "mana_regen", regen, 1500)
        end
    end)
end)

-- Sudden Sleep: each second a s*2 % chance (cap 20 %) to drop asleep (DR sleep, broken by hits;
-- players 2 s, creatures 3 s), at least 5 s apart. Wakeful: immune to sleep.
define("sudden_sleep", function(u, s, amt, d, brew)
    local ms = span(d, 60000)
    local k = key(u)
    local b = F.brewer(u, brew)
    local st = begin("sudden_sleep", u, ms, { cd = now() + 2000, b = b and b:GetGUID() })
    mark(u, "sudden_sleep", ms)
    local chance = pct(s, 2, 20)
    every(u, "sudden_sleep", 1000, ms, function(x)
        if S.sudden_sleep[k] ~= st then
            return false
        end
        if now() >= st.cd and math.random() * 100 < chance then
            st.cd = now() + 5000
            if F.cc(x, "sleep", is_player(x) and 2000 or 3000, st.b and fetch(x, st.b)) then
                emote(x, "suddenly drops asleep.")
            end
        end
    end, function()
        finish("sudden_sleep", k, st)
    end)
end, function(u, s, amt, d)
    local ms = span(d)
    flag(u, "insomnia", ms)
    E.cast(u, "immune_sleep", 0, ms)
end)

-- D44 Fear Hand ---------------------------------------------------------------------------------------
-- Foes within 10 yd of the bearer that are fleeing (UNIT_STATE_FLEEING: fear or low-health flight)
-- or below 20 % health are choked silent (DR silence, 3 s), each at most every 8 s.

define("fear_hand", function(u, s, amt, d)
    local ms = span(d, 120000)
    local k = key(u)
    local st = begin("fear_hand", u, ms, { cd = {} })
    mark(u, "fear_hand", ms)
    every(u, "fear_hand", 1000, ms, function(x)
        if S.fear_hand[k] ~= st then
            return false
        end
        for _, v in ipairs(foes(x, 10)) do
            local vk = key(v)
            if (not st.cd[vk] or now() >= st.cd[vk]) and (v:HasUnitState(C.FLEEING) or v:HealthBelowPct(20)) then
                st.cd[vk] = now() + 8000
                if F.cc(v, "silence", 3000, x) then
                    emote(v, "is choked silent by an unseen hand.")
                end
            end
        end
    end, function()
        finish("fear_hand", k, st)
    end)
end)

-- D45 Burrower's Lure ---------------------------------------------------------------------------------
-- Every 6 s: burrowers within 40 yd that are hostile to it and idle (names ending Scarab, Burrower,
-- Borer, Worm or with Nerubian) come to attack it, and one burrower of a fitting level (world DB,
-- normal rank, no script) bursts from the ground beside it, at most 3, each for 30 s. On a creature
-- the risen burrowers side with the brewer. Earthquiet: burrowers near the holder flee from it.

local BURROWERS = {}
do
    local q = WorldDBQuery("SELECT `entry`, `minlevel`, `maxlevel` FROM `creature_template` WHERE `rank` = 0 "
        .. "AND (`name` LIKE '%Scarab' OR `name` LIKE '%Burrower' OR `name` LIKE '%Borer' OR `name` LIKE '%Worm') "
        .. "AND `name` NOT LIKE '%(%' AND `name` NOT LIKE '%[%' AND `ScriptName` = '' ORDER BY `minlevel`")
    if q then
        repeat
            table.insert(BURROWERS, { e = q:GetUInt32(0), lo = q:GetUInt32(1), hi = q:GetUInt32(2) })
        until not q:NextRow()
    end
end

function F.is_burrower(c)
    local n = c:GetName()
    return n:find("Scarab$") or n:find("Burrower$") or n:find("Borer$") or n:find("Worm$") or n:find("Nerubian")
end

function F.burrower_entry(level)
    local fit = {}
    for _, b in ipairs(BURROWERS) do
        if b.lo <= level + 2 and b.hi >= level - 2 then
            table.insert(fit, b.e)
        end
    end
    if #fit == 0 then
        return nil
    end
    return fit[math.random(1, #fit)]
end

define("burrowers_lure", function(u, s, amt, d, brew)
    local ms = span(d, 60000)
    local k = key(u)
    local b = F.brewer(u, brew)
    local st = begin("burrowers_lure", u, ms, { risen = 0, b = b and b:GetGUID() })
    mark(u, "burrowers_lure", ms)
    every(u, "burrowers_lure", 6000, ms, function(x)
        if S.burrowers_lure[k] ~= st then
            return false
        end
        for _, c in ipairs(foes(x, 40, true)) do
            if not c:IsInCombat() and not is_boss(c) and F.is_burrower(c) then
                c:AttackStart(x)
            end
        end
        if st.risen >= 3 then
            return
        end
        local e = F.burrower_entry(x:GetLevel())
        if not e then
            return
        end
        local px, py, pz = x:GetRelativePoint(4, math.random() * 2 * math.pi)
        -- TIMED_DESPAWN: gone after 30 s even mid-fight (TIMED_OR_DEAD pauses its timer in combat).
        local c = x:SpawnCreature(e, px, py, pz, x:GetO(), C.TIMED_DESPAWN, 30000)
        if c then
            st.risen = st.risen + 1
            if is_creature(x) then
                local m = st.b and fetch(x, st.b)
                c:SetFaction(m and m:GetFaction() or C.FALLBACK_FACTION)
            end
            c:AttackStart(x)
            emote(c, "bursts up out of the ground.")
        end
    end, function()
        finish("burrowers_lure", k, st)
    end)
end, function(u, s, amt, d)
    local ms = span(d)
    flag(u, "earthquiet", ms)
    every(u, "earthquiet", 1000, ms, function(x)
        for _, c in ipairs(x:GetCreaturesInRange(15) or {}) do
            if not c:IsDead() and not is_boss(c) and F.is_burrower(c) then
                c:ClearThreat(x)
                c:MoveFleeing(x, 3000)
            end
        end
    end)
end)

-- D46 Dream Vortex ------------------------------------------------------------------------------------
-- An 8 yd vortex at the spot for up to 20 s: when a control aura (stun, fear, root, sleep,
-- polymorph, sap, disorient, horror...; never charm) lands on a unit inside, every other unit inside
-- that is the brewer's foe gets the same aura (on itself) for the time left (players at most 3 s,
-- with Lua-side DR, creatures 6 s). Own Dreams: control does not spread to or from the holder.

local SPREAD = false

define("dream_vortex", function(u, s, amt, d, brew)
    local ms = span(d, 20000)
    local x, y, z = F.where(u, brew)
    local m = u:GetMapId()
    if F.taken(L.vortex, m, x, y, 4) then
        return
    end
    local b = F.brewer(u, brew)
    local t = F.centre(u, x, y, z, ms + 1000, b and b:GetFaction() or u:GetFaction())
    if not t then
        return
    end
    table.insert(L.vortex, { guid = t:GetGUID(), map = m, x = x, y = y, r = 8, until_ = now() + ms })
    F.aura_hooks(true)
    mark(u, "dream_vortex", ms)
    tell_near(t, 20, "The air folds into a dream vortex: what binds one binds all.")
end, function(u, s, amt, d)
    flag(u, "own_dreams", span(d))
end)

function F.vortex_spread(unit, a)
    if SPREAD or #L.vortex == 0 then
        return
    end
    local k = key(unit)
    if has_flag(k, "own_dreams") then
        return
    end
    local m, ux, uy, t = unit:GetMapId(), unit:GetX(), unit:GetY(), now()
    local rec
    for _, v in ipairs(L.vortex) do
        if v.map == m and v.until_ > t and (v.x - ux) ^ 2 + (v.y - uy) ^ 2 <= v.r * v.r then
            rec = v
            break
        end
    end
    if not rec then
        return
    end
    local id = a:GetAuraId()
    local si = GetSpellInfo(id)
    if not si or si:IsPositive() then
        return
    end
    local mask = si:GetAllEffectsMechanicMask()
    if bit32.band(mask, C.CONTROL_MASK) == 0 or bit32.band(mask, 2) ~= 0 then
        return
    end
    local left = a:GetDuration()
    if not left or left <= 0 then
        left = 4000
    end
    later(unit, 1, function(x)
        local c = fetch(x, rec.guid)
        if not c then
            return
        end
        -- Only the brewer's foes inside (hostile to the vortex, which carries the brewer's faction).
        for _, v in ipairs(hostiles(c, rec.r)) do
            local vk = key(v)
            if vk ~= k and not has_flag(vk, "own_dreams") and not v:HasAura(id) then
                local dur = math.min(left, is_player(v) and 3000 or 6000)
                if is_player(v) then
                    dur = math.floor(dur * F.pdr(v, "copied")) -- AddAura skips the core's DR
                end
                if dur >= 250 then
                    SPREAD = true
                    local ok, na = pcall(v.AddAura, v, id, v)
                    SPREAD = false
                    if ok and na then
                        na:SetMaxDuration(dur)
                        na:SetDuration(dur)
                    end
                end
            end
        end
    end)
end

-- D47 Foxfire Lanterns --------------------------------------------------------------------------------
-- Three false lights 8 yd around the bearer for up to 20 s (invisible centres with a decor wisp
-- each when the world DB has one). Each second, hostile creatures within 12 yd of a light (not
-- bosses, not lured in the last 10 s, not True Lantern) chase it: passive and walking to the light
-- for 3 s, then their own react state again.

function F.lure(c, x, y, z, ms)
    local ck = key(c)
    if (L.lured[ck] and L.lured[ck] > now()) or is_boss(c) or has_flag(ck, "true_lantern")
        or has_flag(ck, "deaf_spot") then
        return false
    end
    L.lured[ck] = now() + ms + 7000
    F.hold(c, "react", "lure", ms)
    c:AttackStop()
    c:SetReactState(C.PASSIVE)
    c:MoveTo(0, x + math.random() * 2 - 1, y + math.random() * 2 - 1, z)
    later(c, ms, function(y2)
        F.let_go(y2, "react", "lure")
    end)
    return true
end

define("foxfire_lanterns", function(u, s, amt, d)
    local k = key(u)
    if active("foxfire_lanterns", k) then
        return
    end
    local ms = math.min(span(d), 20000)
    begin("foxfire_lanterns", u, ms)
    mark(u, "foxfire_lanterns", ms)
    local base = math.random() * 2 * math.pi
    for i = 0, 2 do
        local a = base + i * 2 * math.pi / 3
        local lx, ly = u:GetX() + 8 * math.cos(a), u:GetY() + 8 * math.sin(a)
        local lz = F.ground(u, lx, ly, u:GetZ())
        local t = F.centre(u, lx, ly, lz, ms + 1000, u:GetFaction())
        if t then
            F.decor(u, VIS.wisp, lx, ly, lz, ms)
            t:RegisterEvent(function(_, _, _, c)
                local ok, err = pcall(function()
                    for _, v in ipairs(foes(c, 12, true)) do
                        F.lure(v, c:GetX(), c:GetY(), c:GetZ(), 3000)
                    end
                end)
                if not ok then
                    log("lantern: " .. tostring(err))
                end
            end, 1000, math.max(1, math.floor(ms / 1000)))
        end
    end
end, function(u, s, amt, d)
    flag(u, "true_lantern", span(d))
end)

-- D48 Decoy Racket ------------------------------------------------------------------------------------
-- A racket at the spot (the thrown brew's point, else 10 yd ahead of the user): hostile creatures
-- within 20 yd that are not fighting walk over to investigate (lure, 6 s), then go home.

define("decoy_racket", function(u, s, amt, d, brew)
    local x, y, z
    if brew and brew.source and brew.source.x then
        x, y, z = F.where(u, brew)
    else
        x, y, z = u:GetRelativePoint(10, 0)
    end
    local m = u:GetMapId()
    if F.taken(L.spots, m, x, y, 4, "decoy") then
        return
    end
    table.insert(L.spots, { kind = "decoy", map = m, x = x, y = y, until_ = now() + 5000 })
    local t = F.centre(u, x, y, z, 8000, u:GetFaction())
    if not t then
        return
    end
    mark(u, "decoy_racket", 6000)
    emote(t, "A clatter of pots and voices rings out.")
    for _, c in ipairs(foes(t, 20, true)) do
        if not c:IsInCombat() and F.lure(c, x, y, z, 6000) then
            later(c, 6500, function(y2)
                if not y2:IsInCombat() and not y2:IsDead() then
                    y2:MoveHome()
                end
            end)
        end
    end
end, function(u, s, amt, d)
    flag(u, "deaf_spot", span(d))
end)

-- D49 Negative Ghost ----------------------------------------------------------------------------------
-- Kneels in gloom, pacified (no attacks; players at most 4 s, creatures up to 10 s) and muttering sad
-- lines (a creature says them; a player is told them).

local GLOOM_LINES = { "What's the point of any of it...", "Nobody will remember us.", "It was all for nothing.",
    "I should have stayed home." }

define("negative_ghost", function(u, s, amt, d, brew)
    local ok, got = F.cc(u, "pacify", math.min(span(d), 10000), F.brewer(u, brew))
    if not ok then
        return
    end
    local k = key(u)
    local st = begin("negative_ghost", u, got)
    mark(u, "negative_ghost", got)
    u:SetStandState(C.KNEEL)
    emote(u, "sinks to its knees as a ghost passes through it.")
    local function mutter(x, n)
        local line = GLOOM_LINES[(n - 1) % #GLOOM_LINES + 1]
        if is_player(x) then
            tell(x, "|cff8888aaYou mutter:|r " .. line)
        else
            x:SendUnitSay(line, 0)
        end
    end
    mutter(u, math.random(1, #GLOOM_LINES))
    every(u, "negative_ghost", 3000, got, function(x, n)
        if S.negative_ghost[k] ~= st then
            return false
        end
        mutter(x, n)
    end, function(x)
        finish("negative_ghost", k, st)
        if not x:IsDead() then
            x:SetStandState(C.STAND)
        end
    end)
end, function(u, s, amt, d)
    flag(u, "bright_mood", span(d))
end)

-- D50 Mesmer Vision -----------------------------------------------------------------------------------
-- An apparition at the bearer (or the thrown point) for up to 20 s: every 2 s, hostile creatures
-- within 10 yd (not bosses), each once, turn to stare at it and are mesmerized (a sap cast on
-- themselves: no combat from it, broken by damage) for the rest of its time.

define("mesmer_vision", function(u, s, amt, d, brew)
    local ms = math.min(span(d), 20000)
    local x, y, z = F.where(u, brew)
    local m = u:GetMapId()
    if F.taken(L.spots, m, x, y, 4, "vision") then
        return
    end
    local rec = { kind = "vision", map = m, x = x, y = y, until_ = now() + ms, done = {} }
    table.insert(L.spots, rec)
    local t = F.centre(u, x, y, z, ms + 1000, u:GetFaction())
    if not t then
        return
    end
    F.decor(u, VIS.wisp, x, y, z, ms)
    mark(u, "mesmer_vision", ms)
    local function tick(c)
        local left = rec.until_ - now()
        if left < 500 then
            return
        end
        for _, v in ipairs(foes(c, 10, true)) do
            local vk = key(v)
            if not rec.done[vk] and not is_boss(v) then
                rec.done[vk] = true
                v:SetFacingToObject(c)
                E.cast(v, "ctl_cc_sap", 0, left)
            end
        end
    end
    tick(t)
    t:RegisterEvent(function(_, _, _, c)
        local ok, err = pcall(tick, c)
        if not ok then
            log("mesmer: " .. tostring(err))
        end
    end, 2000, math.max(1, math.floor(ms / 2000)))
end)

-- D51 Devotion Tree -----------------------------------------------------------------------------------
-- A sapling at the bearer (or the thrown point) for up to 30 s (a decor "Sapling" when the world DB
-- has one): hostile creatures within 10 yd (not bosses) fall into devotion: they stop attacking
-- (AttackStop + passive). Leaving 12 yd, death or the tree's end gives them their react state back.

define("devotion_tree", function(u, s, amt, d, brew)
    local ms = math.min(span(d), 30000)
    local x, y, z = F.where(u, brew)
    local m = u:GetMapId()
    if F.taken(L.spots, m, x, y, 4, "tree") then
        return
    end
    local rec = { kind = "tree", map = m, x = x, y = y, until_ = now() + ms, dev = {} }
    table.insert(L.spots, rec)
    local t = F.centre(u, x, y, z, ms + 2000, u:GetFaction())
    if not t then
        return
    end
    F.decor(u, VIS.sapling, x, y, z, ms)
    mark(u, "devotion_tree", ms)
    tell_near(t, 20, "A devotion sapling takes root.")
    local tag = "tree:" .. tostring(rec)
    local function restore(c, ck)
        local dv = rec.dev[ck]
        rec.dev[ck] = nil
        local cr = dv and fetch(c, dv.g)
        if cr then
            F.let_go(cr, "react", tag)
        end
    end
    every(t, "devotion_tree", 1000, ms, function(c)
        for _, v in ipairs(foes(c, 10, true)) do
            local vk = key(v)
            if not rec.dev[vk] and not is_boss(v) then
                rec.dev[vk] = { g = v:GetGUID() }
                F.hold(v, "react", tag, rec.until_ - now())
                v:AttackStop()
                v:SetReactState(C.PASSIVE)
                emote(v, "lowers its guard before the sapling.")
            end
        end
        for vk, dv in pairs(rec.dev) do
            local v = fetch(c, dv.g)
            if not v or v:IsDead() or c:GetDistance(v) > 12 then
                restore(c, vk)
            end
        end
    end, function(c)
        for vk in pairs(rec.dev) do
            restore(c, vk)
        end
    end)
end)

-- Hooks (registered once) -------------------------------------------------------------------------

-- A line backwards by characters (UTF-8 sequences kept whole), without '|': a byte-reversed line
-- would be broken UTF-8, and reversed link or colour codes would reach the clients unvalidated (the
-- core checks links before this hook).
function F.backwards(msg)
    local chars = {}
    for ch in msg:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        if ch ~= "|" then
            table.insert(chars, 1, ch)
        end
    end
    local out = table.concat(chars)
    return out ~= "" and out or "..."
end

-- PLAYER_EVENT_ON_CHAT (18): Rumor Has It's commands, Written Name's call, and a talismaned
-- player's words reversed. The hook's result defaults to "allow" (ALE OnChat: only an explicit
-- false blocks); this always returns true, plus the new text when it rewrites it.
RegisterPlayerEvent(18, function(_, player, msg)
    if not player or type(msg) ~= "string" then
        return true
    end
    local ok, err = pcall(function()
        F.rumor(player, msg)
        F.call_name(player, msg)
    end)
    if not ok then
        log("chat: " .. tostring(err))
    end
    local st = next(S.forehead_talisman) ~= nil and active("forehead_talisman", key(player))
    if st and st.player then
        return true, F.backwards(msg)
    end
    return true
end)

-- PLAYER_EVENT_ON_TEXT_EMOTE (24): a targeted emote clears a choking friend's airway.
RegisterPlayerEvent(24, function(_, player, _, _, guid)
    if player then
        local ok, err = pcall(F.clear_airway, player, guid)
        if not ok then
            log("emote: " .. tostring(err))
        end
    end
end)

-- Aura apply: Dream Vortex.
local function on_aura_apply(_, unit, a)
    if unit and a and #L.vortex > 0 then
        local ok, err = pcall(F.vortex_spread, unit, a)
        if not ok then
            log("aura apply: " .. tostring(err))
        end
    end
end

-- Aura remove: Hand of Glory.
local function on_aura_remove(_, unit, a, mode)
    if unit and a and #L.candles > 0 then
        local ok, err = pcall(F.glory_rewake, unit, a, mode)
        if not ok then
            log("aura remove: " .. tostring(err))
        end
    end
end

-- The aura hooks fire for every aura on every player and creature on the server, so they are
-- registered only while a candle or vortex exists (on its creation) and cancelled by the janitor
-- once none is left.
local AURA_HOOKS
function F.aura_hooks(on)
    if on and not AURA_HOOKS then
        AURA_HOOKS = {
            RegisterPlayerEvent(64, on_aura_apply), -- PLAYER_EVENT_ON_AURA_APPLY
            RegisterAllCreatureEvent(5, on_aura_apply), -- ALL_CREATURE_EVENT_ON_AURA_APPLY
            RegisterPlayerEvent(67, on_aura_remove), -- PLAYER_EVENT_ON_AURA_REMOVE
            RegisterAllCreatureEvent(8, on_aura_remove), -- ALL_CREATURE_EVENT_ON_AURA_REMOVE
        }
    elseif not on and AURA_HOOKS then
        for _, cancel in pairs(AURA_HOOKS) do
            if type(cancel) == "function" then
                pcall(cancel)
            end
        end
        AURA_HOOKS = nil
    end
end

-- ALE_EVENT_ON_LUA_STATE_CLOSE (16): a reload (any script change) or shutdown is about to drop
-- every table here. Put every held creature field back first (world thread, between map updates).
RegisterServerEvent(16, function()
    local ok, err = pcall(F.restore_stale, true)
    if not ok then
        log("state close: " .. tostring(err))
    end
end)

-- Janitor: drop expired state and old ledger entries every minute (Lua tables only, no objects).
CreateLuaEvent(function()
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
    for k in pairs(CCGEN) do
        CCGEN[k] = nil -- the auras carry their own durations; the backstop is only a backstop
    end
    for _, ledger in ipairs({ L.acted, L.hit, L.rumor_cd, L.laughed }) do
        for k, at in pairs(ledger) do
            if t - at > 30000 then
                ledger[k] = nil
            end
        end
    end
    for k, till in pairs(L.lured) do
        if till < t then
            L.lured[k] = nil
        end
    end
    for k, rec in pairs(L.names) do
        if rec.until_ < t then
            L.names[k] = nil
        end
    end
    for _, list in ipairs({ L.candles, L.rings, L.vortex, L.spots }) do
        for i = #list, 1, -1 do
            if list[i].until_ < old then
                table.remove(list, i)
            end
        end
    end
    for k, d in pairs(PDR) do
        if t - d.last > 18000 then
            PDR[k] = nil
        end
    end
    -- Aura hooks only while a candle or vortex burns.
    local live = false
    for _, list in ipairs({ L.candles, L.vortex }) do
        for _, rec in ipairs(list) do
            if rec.until_ > t then
                live = true
            end
        end
    end
    if not live then
        F.aura_hooks(false)
    end
    -- Creature fields whose holders all ended over 30 s ago without letting go.
    local ok, err = pcall(F.restore_stale, false)
    if not ok then
        log("janitor restore: " .. tostring(err))
    end
end, 60000, 0)

-- Sort-free dispatch order is registration order (no multipliers here: every handler either zeroes
-- a hit or observes it).

-- For other wave files: our ward flags ("locked_pages", "insomnia", "unridable", ...).
E.w3b = {
    has_flag = function(unit, name)
        return unit ~= nil and has_flag(key(unit), name)
    end,
    cc = function(unit, kind, ms, by)
        return F.cc(unit, kind, ms, by)
    end,
}

do
    local n = 0
    for _, r in ipairs(ROWS) do
        if not SKIP[r.id] then
            n = n + 1
        end
    end
    log(string.format("loaded: %d effects of catalog section D, shapes %d-%d", n, C.BASE, C.BASE + 27 + #MARKS))
end
