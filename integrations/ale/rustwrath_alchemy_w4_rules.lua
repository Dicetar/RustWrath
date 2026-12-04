--[[
RustWrath alchemy, wave 4a: catalog section H, "Rules and conditions (if X then Y)". ALE (Eluna) Lua 5.2,
live: no core rebuild, no restart.

Design: docs/architecture/alchemy-essence-mixing.md. Effect list and verdicts:
.scratch/project-b/research/alchemy-effect-catalog.md and feasibility-F-K.md, section H. Every GO row is
here (section H has no SIMPLIFY, HARD or NO row). H31 The Silence (GO+C: client unit alpha) waits for
wave 9.

How it plugs in (the engine's Extension API, end of rustwrath_alchemy_effects.lua):
- One data row per effect is appended to RUSTWRATH_ALCHEMY_DATA.effects; the engine's setup event rolls
  their recipes once and keeps them.
- E.define(id, apply, ward) gives each effect its behaviour: (unit, strength, amount, ms, brew).
- Spell shapes are this file's fixed ids 858600-858696 (block 858600-858699). Never reuse or renumber an
  id; append new shapes at the end of the block.
- Damage and heal go through E.on_damage / E.on_heal (one dispatcher each, below). Other hooks are
  registered once at load: spell cast (5), chat (18), text emote (24), kill creature (7), killed by
  creature (8), kill player (6), resurrect (36), loot item (32), aura apply (64, creatures 5), aura
  remove (67, creatures 8), melee swing (69, creatures 10), creature spell damage (creatures 11), login
  (3) and logout (4). None of them blocks or changes anything (chat returns true, the rest nil).

Rules kept throughout:
- State lives in tables keyed by GUID string with an end time and is swept by a janitor; hook objects
  are never kept (GUIDs are, refetched on the unit's own map); side effects of a hook (damage, auras,
  spawns) run from a timer, not inside the hook. The one exception is Spell:Cancel() inside the
  player cast hook (5), which is how a locked ability fails: AC's Spell::_cast checks the spell's
  state after the hook and stops before power, cooldown and effects.
- Every shape is cast with a positive duration; no shape is cast from a delayed callback without
  checking that its effect still runs.
- Punishments are labelled self-cast nukes (the unit casts the school's nuke shape on itself, so no
  one gets kill credit); on a player they are capped at 15% of its health and never lethal.
- Area rules judge only the units the brew landed on and units HOSTILE to the brewer (hostile-only
  searches: GetCreaturesInRange/GetPlayersInRange with hostile = 1); never neutral or friendly NPCs,
  vendors, guards or pets, never the brewer's side.
- Nothing is persisted: locks, laws and roles are Lua state. A player's shapes of this block are
  stripped at login and logout and for players online when the script loads; a player's states and
  locks end at death (and again at resurrection); a polled state ends when its unit dies.
- Abilities are spells the player knows (Player:HasSpell): triggered casts, procs and item spells
  never count, and are never locked or fizzled.
- No player control: no charm or possession; players are moved only by stock knockbacks (E.knock).
  Hard control on players is short (PCAP) and always within the effect's time.

Changed meanings (the catalog sentence could not be built as written):
- H2 Sworn Motto: a block cannot be seen from Lua without spell_proc rows; the vow "never block" is
  "never shield yourself" (no helpful spell cast on yourself).
- H8 Penalty Quest: no teleport (no scripted player movement); the "survival arena" is a 10 yard
  circle where the unit takes more damage and its edge burns, 15 s, inside the effect's time.
- H12 Three-Thought Limit: ALE cannot list auras, so only effects gained after it lands are counted.
  Its ward Unforgetting protects from push-out (dispel immunity would block auras, not dispels).
- H39 Many Gods' Prayer: "every school" is five different schools in a row (no class has all seven).
- H40 First Attempt: the fizzle is at the end of the cast (the cast hook), not a mid-cast cancel.
]]

local E = RUSTWRATH_ALCHEMY_EFFECTS
local DATA = RUSTWRATH_ALCHEMY_DATA

local function log(text)
    PrintInfo("[alchemy w4 rules] " .. tostring(text))
end

if type(E) ~= "table" or type(E.define) ~= "function" or type(E.shape) ~= "function"
    or type(E.on_damage) ~= "function" or type(E.on_heal) ~= "function" or type(E.cast) ~= "function"
    or type(E.knock) ~= "function" or type(E.SHAPE_ID) ~= "table" or type(E.CLONE) ~= "table" then
    log("effect engine (rustwrath_alchemy_effects.lua) with the Extension API is not loaded: wave 4a skipped")
    return
end
if type(DATA) ~= "table" or type(DATA.effects) ~= "table" then
    log("RUSTWRATH_ALCHEMY_DATA.effects (rustwrath_alchemy_data.lua) is missing: wave 4a skipped")
    return
end

-- Constants ---------------------------------------------------------------------------------------

local C = {
    BASE = 858600,
    TRIGGER = 12999, -- World Invisible Trigger: area anchors and truth spots (always invisible)
    TIMED_DESPAWN = 3,
    FRIENDLY = 35,
    DEBUFF = "(`Attributes` | 67108864 | 2147483648)", -- AURA_IS_DEBUFF | NO_AURA_CANCEL
    NOCANCEL = "(`Attributes` | 2147483648)",
    ALCH_LOW = 858000, ALCH_HIGH = 859999, -- every alchemy shape (never counted as a buff or thought)
    PLAYER_FLAGS = 150, -- UNIT_END (0x94) + 0x02
    HIDE_HELM = 1024, -- PLAYER_FLAGS_HIDE_HELM
    FLEEING = 128, -- UNIT_STATE_FLEEING
    CHAT_SAY = 1, CHAT_YELL = 6,
    REMOVE_DISPEL = 3, -- AURA_REMOVE_BY_ENEMY_SPELL
    EMOTE = { bow = 17, cheer = 21, kneel = 59, pray = 74, salute = 78 },
    FOOD = { [19] = true, [20] = true, [21] = true }, -- SPELL_SPECIFIC_FOOD, _DRINK, _FOOD_AND_DRINK
    BEAT_SOUND = 11742, -- SoundEntries "Simon Game - Game Tick"
    GO_TRUTH = 180425, -- SkullCandle01 (checked at load)
    -- Not abilities: auto attack, auto shot, wand shoot, shoot.
    NOT_ABILITY = { [6603] = true, [75] = true, [5019] = true, [3018] = true },
    SCHOOLS = {
        { bit = 1, name = "physical", label = "Physical" }, { bit = 2, name = "holy", label = "Holy" },
        { bit = 4, name = "fire", label = "Fire" }, { bit = 8, name = "nature", label = "Nature" },
        { bit = 16, name = "frost", label = "Frost" }, { bit = 32, name = "shadow", label = "Shadow" },
        { bit = 64, name = "arcane", label = "Arcane" },
    },
    CTYPE = { [1] = "beasts", [2] = "dragonkin", [3] = "demons", [4] = "elementals", [5] = "giants",
        [6] = "undead", [7] = "humanoids", [8] = "critters", [9] = "mechanicals", [10] = "creatures" },
    TABOO = {
        backward = "never step backward", ["repeat"] = "never use the same ability twice in a row",
        last = "strike only the last one who struck you", fire = "never touch fire",
    },
    VOWS = { retreat = "never retreat", shield = "never shield yourself", heal = "never accept healing" },
    WORDS = { "Valor", "Thunder", "Ironheart", "Ashes", "Dawnbreak", "Wolfsbane", "Kingsfall", "Ember" },
    COLOURS = { "red", "blue", "green" },
}

-- Longest hard control a player gets per kind (ms).
local PCAP = { stun = 2500, frame = 4000, fold = 3000, confuse = 2000, silence = 4000, root = 600, daze = 3000 }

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

local function has_bit(mask, b)
    return math.floor((mask or 0) / b) % 2 == 1
end

local function sid(k)
    return E.SHAPE_ID[k] or 0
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
-- returning false stops it; `done(unit)` runs when it stops (by false, error or running out).
-- Generations come from one counter that is never reset: a timer left from an ended poll can never
-- match a later one.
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

local function tell_near(c, r, text)
    for _, p in ipairs(c:GetPlayersInRange(r) or {}) do
        tell(p, text)
    end
    tell(c, text)
end

local function emote(u, text)
    if u and not u:IsDead() then
        u:SendUnitEmote(text)
    end
end

local function dist2(u, x, y)
    return (u:GetX() - x) ^ 2 + (u:GetY() - y) ^ 2
end

-- Shapes (fixed ids 858600 + n) ------------------------------------------------------------------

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

aura(0, "rul_mk_ward", 4, 0, "Alchemical Ward", "Spell_Holy_Restoration", false)
aura(1, "rul_stun", 12, 0, "Oathbroken", "Spell_Frost_Stun", true, { Mechanic = "12" })
-- Framed: a freeze broken by any damage (AuraInterruptFlags 0x2 = take damage).
aura(2, "rul_frame", 12, 0, "Framed", "INV_Misc_Note_06", true, { Mechanic = "13", AuraInterruptFlags = "2" })
-- Folded: stunned and immune to every school (effect 2: SCHOOL_IMMUNITY 127), banish mechanic.
aura(3, "rul_fold", 12, 0, "Folded in Fear", "INV_Misc_Note_01", true, { Mechanic = "18",
    Effect_2 = "6", EffectAura_2 = "39", EffectMiscValue_2 = "127", ImplicitTargetA_2 = "1",
    ImplicitTargetB_2 = "0", EffectBasePoints_2 = "0", EffectDieSides_2 = "0", EffectAuraPeriod_2 = "0",
    EffectRadiusIndex_2 = "0", EffectTriggerSpell_2 = "0" })
aura(4, "rul_daze", 33, 0, "Out of Order", "Spell_Frost_Stun", true, { Mechanic = "11" })
aura(5, "rul_silence", 27, 0, "Confiscated", "Spell_Holy_Silence", true, { Mechanic = "9" })
aura(6, "rul_confuse", 5, 0, "Lost the Role", "Spell_Shadow_MindSteal", true, { Mechanic = "2" })
aura(7, "rul_root", 26, 0, "Off the Beat", "Spell_Nature_StrangleVines", true, { Mechanic = "7" })
aura(8, "rul_motto_power", 79, 127, "Sworn Motto", "Ability_Warrior_BattleShout", false)
aura(9, "rul_ritual_power", 79, 127, "Rite Kept", "INV_Misc_Book_07", false)
aura(10, "rul_quest_reward", 79, 127, "Quest Reward", "INV_Misc_Note_02", false)
aura(11, "rul_quest_arena", 87, 127, "Survival Arena", "Ability_Warrior_Challange", true)
aura(12, "rul_majority_up", 79, 127, "Majority", "Spell_Holy_PrayerOfSpirit", false)
aura(13, "rul_majority_down", 79, 127, "Outnumbered", "Spell_Shadow_CurseOfMannoroth", true)
-- Law Domain: every school but one costs more (MOD_POWER_COST_SCHOOL_PCT, misc = the other schools).
for i, sc in ipairs(C.SCHOOLS) do
    aura(13 + i, "rul_cost_" .. sc.name, 72, 127 - sc.bit, "Law Domain", "Spell_Holy_SealOfRighteousness", true)
end
aura(21, "rul_lod_loss", 133, 0, "Life Taken", "Spell_Shadow_LifeDrain02", true)
aura(22, "rul_lod_gain", 133, 0, "Life Won", "Spell_Shadow_LifeDrain", false)
-- Undispellable: DispelType 0 (no dispel type).
aura(23, "rul_truths_curse", 79, 127, "Three Truths Lock", "INV_Misc_Key_13", true, { DispelType = "0" })
shape(24, "rul_hex", E.CLONE.dot, 3, nil, 32, "Bound Hex", "Spell_Shadow_AntiShadow", { Attributes = C.DEBUFF,
    DispelType = "0" })
for i, sc in ipairs(C.SCHOOLS) do
    aura(24 + i, "rul_quiz_" .. sc.name, 87, sc.bit, "Quiz: " .. sc.label, "INV_Misc_QuestionMark", false)
end
aura(32, "rul_sage_lock", 60, 0, "Beyond the Sage", "Spell_Holy_Silence", true)
aura(33, "rul_sage_power", 79, 127, "Near the Sage", "Spell_Holy_MindVision", false)
aura(34, "rul_role_power", 79, 127, "Acting the Role", "INV_Misc_Bandana_03", false)
aura(35, "rul_story_power", 79, 127, "Storybook Power", "INV_Misc_Book_09", false)
aura(36, "rul_belief_power", 79, 127, "Self-Belief", "Spell_Holy_Heroism", false)
aura(37, "rul_vigil_power", 79, 127, "Solitary Vigil", "Spell_Nature_Sleep", false)
aura(38, "rul_kappa_full", 79, 127, "Kappa's Dish: Full", "Spell_Frost_SummonWaterElemental", false)
aura(39, "rul_kappa_spilled", 79, 127, "Kappa's Dish: Spilled", "Spell_Frost_SummonWaterElemental", true)
shape(40, "rul_food_spoiled", E.CLONE.dot, 3, nil, 8, "Spoiled Meal", "INV_Misc_Food_02",
    { Attributes = C.DEBUFF })
aura(41, "rul_unstained", 87, 127, "Unstained", "Spell_Holy_PureOfHeart", false)
aura(42, "rul_dreamers_power", 79, 127, "Thousand Dreamers", "Spell_Nature_Sleep", false)
aura(43, "rul_gods_blessing", 79, 127, "Many Gods' Blessing", "Spell_Holy_PrayerOfHealing", false)
aura(44, "rul_gods_exhaust", 79, 127, "Prayer Spent", "Spell_Shadow_DeathPact", true)
aura(45, "rul_curious_power", 79, 127, "Curiosity Fed", "INV_Misc_Eye_01", false)
-- Progress Seal: no energy (misc 4) or runic power (misc 7) regeneration (PREVENT_REGENERATE_POWER,
-- misc = power + 1).
aura(46, "rul_seal", 294, 4, "Progress Seal", "INV_Misc_Key_14", true, {
    Effect_2 = "6", EffectAura_2 = "294", EffectMiscValue_2 = "7", ImplicitTargetA_2 = "1",
    ImplicitTargetB_2 = "0", EffectBasePoints_2 = "0", EffectDieSides_2 = "0", EffectAuraPeriod_2 = "0",
    EffectRadiusIndex_2 = "0", EffectTriggerSpell_2 = "0" })
aura(47, "rul_glyph", 79, 127, "Ink Glyph", "INV_Inscription_Tradeskill01", false)
aura(48, "rul_cry_power", 79, 127, "Battle-Cry", "Ability_Warrior_BattleShout", false)
aura(49, "rul_underdog_power", 79, 127, "Underdog Banner", "INV_BannerPVP_02", false)
for i = 2, 7 do -- Author's Note: holy, fire, nature, frost, shadow, arcane (not physical)
    local sc = C.SCHOOLS[i]
    aura(48 + i, "rul_note_" .. sc.name, 87, sc.bit, "Author's Note: " .. sc.label, "INV_Misc_Book_11", true)
end

-- One marker (a dummy aura with the effect's name and icon) per effect: the bar shows what holds
-- the unit and for how long; stacks show meters. Fixed order: append only.
local MARKS = {
    { "geas", "Geas", "Spell_Holy_SealOfWrath", true },
    { "motto", "Sworn Motto", "Ability_Warrior_RallyingCry", false },
    { "ritual", "Book of Ritual", "INV_Misc_Book_07", false },
    { "arbiter", "Arbiter's Law", "Spell_Holy_SealOfRighteousness", true },
    { "court", "Courtroom", "INV_Hammer_05", true },
    { "commandments", "Commandments", "INV_Misc_StoneTablet_05", true },
    { "scenario", "Scenario Clause", "INV_Misc_PocketWatch_01", true },
    { "quest", "Penalty Quest", "INV_Misc_Note_02", false },
    { "arena", "Survival Arena", "Ability_Warrior_Challange", true },
    { "first_blow", "First Blow Law", "Ability_Warrior_Revenge", false },
    { "fair_prey", "Fair Prey", "Ability_Hunter_SniperShot", true },
    { "majority", "Majority Rule", "Spell_Holy_PrayerOfSpirit", false },
    { "law_domain", "Law Domain", "Spell_Holy_SealOfRighteousness", true },
    { "three", "Three-Thought Limit", "Spell_Shadow_MindRot", true },
    { "fold_watch", "Folded in Fear", "INV_Misc_Note_01", true },
    { "missile", "Answer Missile", "Spell_Arcane_StarFire", true },
    { "question", "Life or Death", "INV_Misc_QuestionMark", true },
    { "sage", "Sage Range", "Spell_Holy_MindVision", true },
    { "role", "Acting Digestion", "INV_Misc_Bandana_03", false },
    { "wolf", "Role: Wolf", "Ability_Mount_WhiteDireWolf", false },
    { "hunter", "Role: Hunter", "Ability_Hunter_SniperShot", false },
    { "grandmother", "Role: Grandmother", "INV_Misc_Food_29", false },
    { "fox", "Vain Fox", "Ability_Hunter_Pet_Fox", false },
    { "food", "Food Honor", "INV_Misc_Food_15", false },
    { "still", "Stillness Armor", "Spell_Nature_StoneClawTotem", false },
    { "hunted", "Fastest Thing Dies", "Spell_Shadow_Haunting", true },
    { "framed", "Framed", "INV_Misc_Note_06", true },
    { "heartbeat", "Heartbeat Drum", "Spell_Nature_Rejuvenation", false },
    { "beat", "On the Beat", "INV_Misc_Drum_01", false },
    { "rave", "Endless Rave", "INV_Misc_Drum_02", false },
    { "star", "Constellation Order", "Spell_Arcane_StarFire", true },
    { "red", "Color Tag: Red", "INV_Misc_Gem_Ruby_02", true },
    { "blue", "Color Tag: Blue", "INV_Misc_Gem_Sapphire_02", true },
    { "green", "Color Tag: Green", "INV_Misc_Gem_Emerald_02", true },
    { "high_ground", "High Ground Tag", "Spell_Nature_EarthBindTotem", false },
    { "first_attempt", "First Attempt", "Spell_Holy_SealOfMight", false },
    { "curiosity", "Curiosity Feed", "INV_Misc_Eye_01", true },
    { "cry", "Battle-Cry Key", "Ability_Warrior_BattleShout", false },
    { "author", "Author's Note", "INV_Misc_Book_11", true },
    { "truths", "Three Truths", "INV_Misc_Key_13", true },
    { "dreamers", "Thousand Dreamers", "Spell_Nature_Sleep", false },
}
for i, m in ipairs(MARKS) do
    aura(55 + i, "rul_mk_" .. m[1], 4, 0, m[2], m[3], m[4])
end
-- 55 + #MARKS = 96: next free 858697.

-- Data rows ---------------------------------------------------------------------------------------
-- id (stable forever, at most 32 characters: rw_alch2_effect.effect), anchor (the recipe idea's main
-- essence; Blood -> life, Fate -> chaos, Space -> motion, Void -> shadow, Sound -> mind). Texts travel
-- over the addon protocol: no ':' '|' ';' TAB and no commas.

local ROWS = {
    { id = "geas", anchor = "law", name = "Geas", effect = "Bound by a taboo it is told - each breach hurts and may lock the ability", ward = "Sealed Book - your abilities cannot be locked", harmful = true },
    { id = "sworn_motto", anchor = "law", name = "Sworn Motto", effect = "Swear a vow - you grow stronger while you keep it and breaking it stuns you", harmful = false },
    { id = "book_of_ritual", anchor = "law", name = "Book of Ritual", effect = "Three of your abilities used in the shown order build power - out of order dazes", harmful = false },
    { id = "arbiters_law", anchor = "law", name = "Arbiter's Law", effect = "A law rules the area (no fire or no running or no healing) and breakers are punished", ward = "Diplomatic Immunity - area laws do not bind you", harmful = true },
    { id = "courtroom", anchor = "law", name = "Courtroom", effect = "Tried for a recent crime - guilty loses an ability and a repeat offence brings the blade", ward = "Acquittal - nothing can confiscate or lock your abilities", harmful = true },
    { id = "commandments", anchor = "law", name = "Commandments", effect = "Statues demand a gesture now and then - those who do not obey are punished", harmful = true },
    { id = "scenario_clause", anchor = "law", name = "Scenario Clause", effect = "The area sets a task and a timer - failure punishes everyone inside", harmful = true },
    { id = "penalty_quest", anchor = "law", name = "Penalty Quest", effect = "Finish the goal in time for a reward - fail and survive the arena", harmful = false },
    { id = "first_blow_law", anchor = "law", name = "First Blow Law", effect = "Whoever strikes first here is fair prey - those who only retaliate are shielded", harmful = false },
    { id = "majority_rule", anchor = "law", name = "Majority Rule", effect = "The side with more fighters here grows stronger and the outnumbered weaker", ward = "Dissenter - you are never counted", harmful = false },
    { id = "law_domain", anchor = "law", name = "Law Domain", effect = "Only the brewer's school flows freely here - every other school costs double", harmful = true },
    { id = "three_thought_limit", anchor = "law", name = "Three-Thought Limit", effect = "Holds only three new effects - each new one pushes out the oldest", ward = "Unforgetting - your effects cannot be pushed out", harmful = true },
    { id = "folded_in_fear", anchor = "law", name = "Folded in Fear", effect = "Its first show of fear folds it into a paper slip - stunned and untouchable", ward = "Poker Face - fear and low health triggers ignore you", harmful = true },
    { id = "answer_missile", anchor = "law", name = "Answer Missile", effect = "Answer fight or flee - every act against the answer grows a missile that strikes you", harmful = true },
    { id = "life_or_death", anchor = "law", name = "Life or Death", effect = "Show fear within eight seconds and part of your max health goes to the brewer", harmful = true },
    { id = "three_truths_lock", anchor = "law", name = "Three Truths Lock", effect = "An undispellable curse - only someone who learned its three truths can lift it", harmful = true },
    { id = "bound_hex", anchor = "law", name = "Bound Hex", effect = "An undispellable hex that ends early only if its maker dies", ward = "Hex Mirror - dispelling a curse on you strikes down its caster", harmful = true },
    { id = "quiz_rule", anchor = "law", name = "Quiz Rule", effect = "A ward against every school - each school a nearby foe uses takes its ward away", harmful = false },
    { id = "sage_range", anchor = "law", name = "Sage Range", effect = "Your abilities work only within 20 yards of one chosen ally", harmful = true },
    { id = "acting_digestion", anchor = "law", name = "Acting Digestion", effect = "Act your role (Hunter or Spectator) to build power - acting against it loses you", harmful = false },
    { id = "storybook_roles", anchor = "law", name = "Storybook Roles", effect = "Cast as Wolf or Hunter or Grandmother - acting the tale out builds power", harmful = false },
    { id = "self_belief", anchor = "heat", name = "Self-Belief", effect = "Power rises while you face stronger foes or shield allies and falls when you retreat", harmful = false },
    { id = "solitary_vigil", anchor = "mind", name = "Solitary Vigil", effect = "Stronger the farther you are from any ally", ward = "Kinship - stronger for each ally near you", harmful = false },
    { id = "kappas_dish", anchor = "cold", name = "Kappa's Dish", effect = "Very strong while the water on your head stays - jumping or knockback or bowing spills it", harmful = false },
    { id = "vain_fox", anchor = "life", name = "Vain Fox", effect = "Your next hit is a huge fox bite - if your face is showing", harmful = false },
    { id = "food_honor", anchor = "law", name = "Food Honor", effect = "Bow or pray then sit to eat and the meal heals more - rushed food spoils", harmful = false },
    { id = "unstained", anchor = "law", name = "Unstained", effect = "Much less damage taken while no other brew touches you", harmful = false },
    { id = "stillness_armor", anchor = "earth", name = "Stillness Armor", effect = "Almost unharmed while you neither move nor act", ward = "Statue Fault - double damage taken while standing still", harmful = false },
    { id = "fastest_thing_dies", anchor = "motion", name = "Fastest Thing Dies", effect = "An apparition hunts whatever moves fastest nearby - the bearer included", ward = "Leashed Hunter - the apparition hunts only your fastest foe", harmful = true },
    { id = "framed", anchor = "law", name = "Framed", effect = "Anything standing still here for three seconds is frozen into a painting until struck", ward = "Unframed - you cannot be frozen into a scene", harmful = true },
    { id = "heartbeat_drum", anchor = "life", name = "Heartbeat Drum", effect = "Regenerate while you act on a steady rhythm", harmful = false },
    { id = "on_the_beat", anchor = "mind", name = "On the Beat", effect = "Your attacks land only on the beat - but those land harder", harmful = false },
    { id = "endless_rave", anchor = "mind", name = "Endless Rave", effect = "Allies here share one power pool and never tire - but move only on the beat", ward = "Wallflower - you are never pulled into shared pools or rhythms", harmful = false },
    { id = "constellation_order", anchor = "law", name = "Constellation Order", effect = "Marked units carry stars - only the next star in order can be hit and the wrong one pushes back", harmful = true },
    { id = "color_tag", anchor = "law", name = "Color Tag", effect = "A colour is named in turn - only units marked with it can be hurt", harmful = true },
    { id = "high_ground_tag", anchor = "earth", name = "High Ground Tag", effect = "Here whoever stands higher deals more damage and takes less", harmful = false },
    { id = "thousand_dreamers", anchor = "mind", name = "Thousand Dreamers", effect = "Grows a tier stronger for every two allies near you who share it", harmful = false },
    { id = "many_gods_prayer", anchor = "light", name = "Many Gods' Prayer", effect = "Each new school you use adds a blessing - a repeat wipes them and five in a row burst", harmful = false },
    { id = "first_attempt", anchor = "chaos", name = "First Attempt", effect = "The first use of each ability strikes hardest - repeats weaken and may fizzle", ward = "Certainty - repeats grow stronger and first tries fail", harmful = false },
    { id = "curiosity_feed", anchor = "mind", name = "Curiosity Feed", effect = "Each buff it gains makes nearby enemies stronger", harmful = true },
    { id = "progress_seal", anchor = "law", name = "Progress Seal", effect = "Sealed - no new buffs and no energy build-up", harmful = true },
    { id = "ink_glyph", anchor = "law", name = "Ink Glyph", effect = "A strong glyph of power that breaks when a blade strikes you", harmful = false },
    { id = "battle_cry_key", anchor = "mind", name = "Battle-Cry Key", effect = "Dormant until you shout its word - then full power for a minute", harmful = false },
    { id = "underdog_banner", anchor = "light", name = "Underdog Banner", effect = "Allies near you grow stronger the mightier the foe they face", harmful = false },
    { id = "authors_note", anchor = "law", name = "Author's Note", effect = "Creatures of one kind here are rewritten weak to one school", ward = "Canon - your weaknesses cannot be rewritten", harmful = true },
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

-- keep: an effect already running on the unit is extended, not restarted (a smoke cloud reapplies
-- every 3 s). Returns the state and whether it was already running.
local function begin(id, u, ms, init, keep)
    local k = key(u)
    local old = S[id][k]
    if keep and old and not old.closed and old.until_ >= now() then
        old.until_ = math.max(old.until_, now() + ms)
        return old, true
    end
    local st = init or {}
    st.guid = u:GetGUID()
    st.until_ = now() + ms
    S[id][k] = st
    return st, false
end

local function active(id, k)
    local st = rawget(S, id)
    st = st and st[k]
    if st and not st.closed and st.until_ >= now() then
        return st
    end
    return nil
end

-- True if any of the ids has a state somewhere; "@kind" asks for a live area of that kind.
local F = {}
local function any(ids)
    for i = 1, #ids do
        local id = ids[i]
        if id:sub(1, 1) == "@" then
            if F.any_area(id:sub(2)) then
                return true
            end
        else
            local t = rawget(S, id)
            if t and next(t) ~= nil then
                return true
            end
        end
    end
    return false
end

local function has_flag(k, name)
    return active("f_" .. name, k) ~= nil
end

local function flag(u, name, ms, data)
    local st = begin("f_" .. name, u, ms, data)
    E.cast(u, "rul_mk_ward", 0, ms)
    return st
end

local function rem(st)
    return math.max(1000, st.until_ - now())
end
F.rem = rem

-- The effect's marker; `stacks` sets a meter.
local function mark(u, id, ms, stacks)
    if not ms or ms < 250 or u:IsDead() then
        return
    end
    E.cast(u, "rul_mk_" .. id, 0, ms)
    if stacks then
        local a = u:GetAura(sid("rul_mk_" .. id))
        if a then
            a:SetStackAmount(math.max(1, math.min(255, math.floor(stacks))))
        end
    end
end

local function unmark(u, id)
    u:RemoveAura(sid("rul_mk_" .. id))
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

-- A poll while the state runs: fn(unit, st, n) every `period` ms; returning false stops the poll
-- (the state goes on). When the state's time is up the poll ends it (F.stop).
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
            -- Death ends the state (a creature respawns with the same GUID; nothing carries over).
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
        if not stopped and not st.closed and S[id][k] == st and st.until_ < now() + period then
            F.stop(id, x, st)
        end
    end)
end

-- Shared ledgers (pruned by the janitor).
local L = {
    acted = {}, -- unit key -> last time it acted (cast or hit)
    dealt = {}, -- unit key -> last time it dealt damage
    hit_by = {}, -- unit key -> { k, g, t }: who last hit it
    recent = {}, -- player key -> recent ability ids (oldest first, distinct, at most 12)
    beats = {}, -- unit key -> { prev, last }: its last two actions (Heartbeat Drum)
    school = {}, -- unit key -> school mask of its last spell (Law Domain, Author's Note)
    locks = {}, -- player key -> { spell id -> until }
    crimes = {}, -- unit key -> { what, t }
    convicted = {}, -- unit key -> time of the last conviction
    swing = {}, -- attacker key -> { vk, t } (Ink Glyph: a melee swing on its way)
    curious = {}, -- unit key -> { n, t } (Curiosity Feed stacks on enemies)
    areas = {}, -- live areas (see Areas)
    groups = {}, -- constellation and colour groups by key
}
local LEDGER_IDS = { "geas", "missile", "role", "still", "heartbeat", "fold_watch", "lod", "quest", "story",
    "motto", "belief", "fastest", "leashed", "f_statue_fault" }

-- Emitting ------------------------------------------------------------------------------------------

-- While > 0, damage or healing is our own: the dispatchers skip their handlers.
local EMIT = 0
-- The cap of the punishment being dealt (players only): the dispatcher holds the landed hit to it, so
-- a crit or a damage-taken aura cannot push it past 15% of max health.
local EMIT_CAP

-- A punishment: the unit casts the school's nuke shape on itself (labelled, no kill credit). On a
-- player it is at most 15% of its max health and never lethal (the damage dispatcher keeps it at 1).
function F.punish(u, school, amount)
    if not u or u:IsDead() then
        return
    end
    amount = math.floor(amount or 0)
    if is_player(u) then
        amount = math.min(amount, math.floor(u:GetMaxHealth() * 0.15), u:GetHealth() - 1)
    end
    if amount < 1 then
        return
    end
    EMIT = EMIT + 1
    local prev_cap = EMIT_CAP
    EMIT_CAP = is_player(u) and amount or nil
    local ok, err = pcall(E.cast, u, "nuke_" .. school, amount)
    EMIT_CAP = prev_cap
    EMIT = EMIT - 1
    if not ok then
        log("punish: " .. tostring(err))
    end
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

-- Short hard control: kind is stun, frame, fold, confuse, silence, root or daze. Players get at most
-- PCAP; nothing outlasts `ms`.
function F.cc(u, kind, ms)
    if not u or u:IsDead() then
        return false
    end
    if is_player(u) then
        ms = math.min(ms, PCAP[kind] or 2000)
    end
    ms = math.floor(ms)
    if ms < 250 then
        return false
    end
    return E.cast(u, "rul_" .. kind, kind == "daze" and -50 or 0, ms)
end

-- Relations -------------------------------------------------------------------------------------------

-- Who used the brew (the engine sets brew.by / brew.brewer to the user's GUID), when someone else.
function F.brewer(u, brew)
    local g = brew and (brew.by or brew.brewer)
    if g and tostring(g) ~= key(u) then
        return fetch(u, g)
    end
    return nil
end

-- Is b hostile to a? Two players: different teams. Otherwise a hostile-only search from a.
function F.hostile(a, b, dead)
    if not a or not b or key(a) == key(b) then
        return false
    end
    if is_player(a) and is_player(b) then
        return a:GetTeam() ~= b:GetTeam()
    end
    local d = a:GetDistance(b) + 2
    local bk = key(b)
    local list
    if is_player(b) then
        list = a:GetPlayersInRange(d, 1, dead and 0 or 1)
    else
        list = a:GetCreaturesInRange(d, b:GetEntry(), 1, dead and 0 or 1)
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
    local bk = key(b)
    for _, v in ipairs(a:GetFriendlyUnitsInRange(a:GetDistance(b) + 2) or {}) do
        if key(v) == bk then
            return true
        end
    end
    return false
end

-- Living hostile units around `u` (no triggers, no one's pets or guardians).
function F.foes(u, r)
    local out = {}
    for _, v in ipairs(u:GetCreaturesInRange(r, 0, 1, 1) or {}) do
        if not is_trigger(v) and v:GetOwner() == nil then
            table.insert(out, v)
        end
    end
    for _, p in ipairs(u:GetPlayersInRange(r, 1, 1) or {}) do
        table.insert(out, p)
    end
    return out
end

-- Living friendly units around `u` (no triggers, not u).
function F.friends(u, r)
    local out, me = {}, key(u)
    for _, v in ipairs(u:GetFriendlyUnitsInRange(r) or {}) do
        if key(v) ~= me and not v:IsDead() and not is_trigger(v) then
            table.insert(out, v)
        end
    end
    return out
end

function F.where(u, brew)
    local src = brew and brew.source
    if src and type(src.x) == "number" then
        return src.x, src.y, src.z or u:GetZ()
    end
    return u:GetX(), u:GetY(), u:GetZ()
end

-- Ground height at x, y near z (Map:GetHeight). With no height there ALE returns its last argument
-- (the phase mask), so that value is rejected.
function F.ground(u, x, y, z)
    local map = u:GetMap()
    local pm = u:GetPhaseMask()
    local h = map and map:GetHeight(x, y, pm)
    if type(h) == "number" and h ~= pm and math.abs(h - z) < 15 then
        return h
    end
    return z
end

function F.school_of(mask)
    for _, sc in ipairs(C.SCHOOLS) do
        if has_bit(mask, sc.bit) then
            return sc
        end
    end
    return C.SCHOOLS[1]
end

function F.spell_name(id)
    local info = GetSpellInfo(id)
    return info and info:GetName() or ("spell " .. tostring(id))
end

-- Areas -------------------------------------------------------------------------------------------
-- An area sits on a point (the brew's source, else the unit) for a time, with an invisible anchor
-- creature (the brewer's faction, else the unit's) that runs its poll. Units the brew landed on are
-- its members; with a brewer, units HOSTILE to the brewer inside it are judged too. A smoke cloud's
-- pulses refresh the same area (one per kind, brewer and spot).

local AREA = {} -- kind -> { tick = fn(a, anchor, n), done = fn(a, anchor), period, law }

function F.any_area(kind)
    local t = now()
    for _, a in ipairs(L.areas) do
        if a.kind == kind and not a.closed and a.until_ >= t then
            return true
        end
    end
    return false
end

-- The live area of `kind` that holds u, or nil.
function F.area_at(u, kind)
    local t = now()
    local m = u:GetMapId()
    for _, a in ipairs(L.areas) do
        if a.kind == kind and not a.closed and a.until_ >= t and a.map == m and dist2(u, a.x, a.y) <= a.r * a.r then
            return a
        end
    end
    return nil
end

function F.anchor(a, near)
    local def = AREA[a.kind]
    local period = def.period or 1000
    local t = now()
    local life = math.max(1000, a.until_ - t) + 3000
    local c = near:SpawnCreature(C.TRIGGER, a.x, a.y, a.z, 0, C.TIMED_DESPAWN, life)
    if not c then
        return false
    end
    c:SetFaction(a.faction)
    local g = c:GetGUID()
    a.anchor, a.anchor_until = g, t + life - 1500
    local n = 0
    c:RegisterEvent(function(ev, _, _, x)
        if a.anchor ~= g or a.closed then
            x:RemoveEventById(ev)
            return
        end
        n = n + 1
        if now() >= a.until_ then
            a.closed = true
            x:RemoveEventById(ev)
            if def.done then
                local ok, err = pcall(def.done, a, x)
                if not ok then
                    log(a.kind .. " end: " .. tostring(err))
                end
            end
            x:DespawnOrUnsummon(0)
            return
        end
        local ok, err = pcall(def.tick, a, x, n)
        if not ok then
            log(a.kind .. ": " .. tostring(err))
        end
    end, period, math.floor(life / period) + 1)
    return true
end

-- The area of `kind` for this brew at this spot: an existing one is refreshed (u joins it), else a
-- new one. Returns the area and whether it is new, or nil.
function F.area(kind, u, brew, r, ms, s, amt)
    local x, y, z = F.where(u, brew)
    local map = u:GetMapId()
    local b = F.brewer(u, brew)
    local byk = b and key(b) or ""
    local t = now()
    local k = key(u)
    for _, a in ipairs(L.areas) do
        if a.kind == kind and not a.closed and a.until_ >= t and a.map == map and a.byk == byk
            and (a.x - x) ^ 2 + (a.y - y) ^ 2 <= (r * 0.5) ^ 2 then
            a.until_ = math.max(a.until_, t + ms)
            a.members[k] = u:GetGUID()
            if a.anchor_until < a.until_ then
                F.anchor(a, u)
            end
            return a, false
        end
    end
    local a = { kind = kind, map = map, x = x, y = y, z = z, r = r, until_ = t + ms, byk = byk,
        by = b and b:GetGUID() or nil, faction = (b or u):GetFaction(), members = { [k] = u:GetGUID() },
        s = s, amt = amt, born = t, cd = {} }
    if not F.anchor(a, u) then
        return nil
    end
    table.insert(L.areas, a)
    return a, true
end

function F.arem(a)
    return math.max(1000, a.until_ - now())
end

-- Who the area judges now (living, inside, no triggers; law areas skip Diplomatic Immunity).
function F.subjects(a, c)
    local out, seen = {}, {}
    local law = AREA[a.kind].law
    local function add(v)
        local k = key(v)
        if seen[k] then
            return
        end
        seen[k] = true
        if v:IsDead() or is_trigger(v) or (law and has_flag(k, "immunity")) then
            return
        end
        if dist2(v, a.x, a.y) <= a.r * a.r then
            table.insert(out, v)
        end
    end
    for _, g in pairs(a.members) do
        local v = fetch(c, g)
        if v then
            add(v)
        end
    end
    if a.by then
        for _, v in ipairs(F.foes(c, a.r)) do
            add(v)
        end
    end
    return out
end

-- Whether the area judges u (used from hooks: reads only).
function F.is_subject(a, u)
    local k = key(u)
    if AREA[a.kind].law and has_flag(k, "immunity") then
        return false
    end
    if a.members[k] then
        return true
    end
    if not a.by then
        return false
    end
    local c = fetch(u, a.anchor)
    return c ~= nil and F.hostile(c, u)
end

function F.announce(a, near, text)
    for _, p in ipairs(near:GetPlayersInRange(a.r + 20) or {}) do
        tell(p, text)
    end
    tell(near, text)
end

-- A rule broken inside an area: punished a moment later (at most once per 2 s per unit).
function F.law_breach(a, v, what)
    local k = key(v)
    local t = now()
    if a.cd[k] and t - a.cd[k] < 2000 then
        return
    end
    a.cd[k] = t
    local amount = a.amt * 0.8
    later(v, 1, function(x)
        F.punish(x, "holy", amount)
        tell(x, "The law punishes you for " .. what .. ".")
    end)
end

-- Locks (Geas, Courtroom) ----------------------------------------------------------------------------
-- A locked ability fails in the cast hook (Spell:Cancel). Lua state only: a relog or reload frees it.

function F.lockout_immune(u)
    local k = key(u)
    return has_flag(k, "sealed_book") or has_flag(k, "acquittal")
end

function F.lock(u, spell_id, ms, why)
    if not u or not is_player(u) or not spell_id or spell_id == 0 or ms < 500 then
        return false
    end
    if F.lockout_immune(u) then
        tell(u, "Your ward keeps " .. F.spell_name(spell_id) .. " free.")
        return false
    end
    local k = key(u)
    L.locks[k] = L.locks[k] or {}
    L.locks[k][spell_id] = now() + ms
    tell(u, F.spell_name(spell_id) .. " is locked for " .. math.ceil(ms / 1000) .. " s (" .. why .. ").")
    return true
end

function F.ability_ok(id)
    if C.NOT_ABILITY[id] or (id >= C.ALCH_LOW and id <= C.ALCH_HIGH) then
        return false
    end
    local info = GetSpellInfo(id)
    return info ~= nil and not info:IsPassive() and not info:IsProfessionOrRiding()
end

-- The player's most recently used ability, else a random one it knows.
function F.recent_ability(p)
    local r = L.recent[key(p)]
    if r and #r > 0 then
        return r[#r]
    end
    local pool = {}
    for _, id in ipairs(p:GetSpells() or {}) do
        if F.ability_ok(id) then
            table.insert(pool, id)
            if #pool >= 60 then
                break
            end
        end
    end
    if #pool == 0 then
        return nil
    end
    return pool[math.random(#pool)]
end

-- Dispatchers ---------------------------------------------------------------------------------------
-- Handlers are gated by the state ids (or "@area" kinds) they need, so idle effects cost nothing.

local H = { damage = {}, heal = {}, cast = {}, cspell = {}, aura = {}, unaura = {} }

local function on(list, ids, fn)
    table.insert(H[list], { ids = ids, fn = fn })
end

local function run(list, ...)
    for _, h in ipairs(H[list]) do
        if any(h.ids) then
            local ok, err = pcall(h.fn, ...)
            if not ok then
                log(list .. ": " .. tostring(err))
            end
        end
    end
end

-- Damage: fn(attacker, victim, amount so far, attacker key, victim key) returns a new amount or nil.
E.on_damage(function(a, v, amount)
    if not a or not v then
        return
    end
    if EMIT > 0 then
        -- Our punishments never kill a player and never land above their cap (this file's handler is
        -- the last in the engine's chain: wave files load alphabetically, w4_rules last).
        if amount > 0 and is_player(v) then
            local cap = math.min(EMIT_CAP or amount, v:GetHealth() - 1)
            if amount > cap then
                return math.max(0, cap)
            end
        end
        return
    end
    local ak, vk = key(a), key(v)
    if ak ~= vk and amount > 0 and any(LEDGER_IDS) then
        local t = now()
        L.acted[ak], L.dealt[ak] = t, t
        L.hit_by[vk] = { k = ak, g = a:GetGUID(), t = t }
        if is_creature(a) then
            F.beat_push(ak, t)
        end
    end
    local out = amount
    for _, h in ipairs(H.damage) do
        if any(h.ids) then
            local ok, r = pcall(h.fn, a, v, out, ak, vk)
            if not ok then
                log("damage: " .. tostring(r))
            elseif type(r) == "number" then
                out = math.max(0, math.floor(r + 0.5))
            end
        end
    end
    if out ~= amount then
        return out
    end
end)

-- Heals: observers only, fn(healer, receiver, gain, healer key, receiver key).
E.on_heal(function(h, r, gain)
    if EMIT > 0 or not h or not r or not gain or gain <= 0 then
        return
    end
    run("heal", h, r, gain, key(h), key(r))
end)

-- Abilities -------------------------------------------------------------------------------------------

function F.recent_push(k, id)
    local r = L.recent[k]
    if not r then
        r = {}
        L.recent[k] = r
    end
    for i = #r, 1, -1 do
        if r[i] == id then
            table.remove(r, i)
        end
    end
    table.insert(r, id)
    if #r > 12 then
        table.remove(r, 1)
    end
end

function F.beat_push(k, t)
    local b = L.beats[k]
    if not b then
        L.beats[k] = { prev = 0, last = t }
    elseif t - b.last >= 400 then
        b.prev, b.last = b.last, t
    end
end

-- A player's cast (hook 5, inside Spell::_cast before its effects). Returns after a cancel.
-- Only spells the player knows are abilities: the hook also fires for triggered casts (procs,
-- periodic triggers such as Arcane Missiles' bolts or Blizzard's ticks, item spells). Counting those
-- would breach vows and taboos the player never chose, and cancelling one (a lock or fizzle) would
-- void a channel or proc whose cost was already paid.
function F.on_cast(p, spell)
    local id = spell:GetEntry()
    if (id >= C.ALCH_LOW and id <= C.ALCH_HIGH) or C.NOT_ABILITY[id] or not p:HasSpell(id) then
        return
    end
    local k = key(p)
    local t = now()
    local lk = L.locks[k]
    if lk and lk[id] then
        if lk[id] > t then
            spell:Cancel()
            tell(p, F.spell_name(id) .. " is locked.")
            return
        end
        lk[id] = nil
    end
    local info = GetSpellInfo(id)
    local mask = info and info:GetSchoolMask() or 1
    local positive = info ~= nil and info:IsPositive()
    local target = spell:GetTarget()
    local selfcast = target == nil or tostring(target:GetGUID()) == k
    local fa = active("first_attempt", k)
    if fa and F.first_cast(p, spell, id, fa) then
        return
    end
    L.acted[k] = t
    L.school[k] = mask
    F.recent_push(k, id)
    F.beat_push(k, t)
    run("cast", p, id, mask, positive, selfcast, k)
end

-- A creature's spell damage (hook 11): its school, for the rules that watch schools. The hook fires
-- for every creature spell hit on the server, so it does nothing unless such a rule runs.
local CSPELL_IDS = { "geas", "@arbiter", "quiz", "gods" }
function F.on_creature_spell(c, target, info)
    if not info or not any(CSPELL_IDS) then
        return
    end
    local ck = key(c)
    local mask = info:GetSchoolMask()
    L.school[ck] = mask
    run("cspell", c, target, mask, ck)
end

-- Fear signs (Folded in Fear, Life or Death) -------------------------------------------------------------

-- Fleeing: a creature in the fleeing state, or a unit moving away from its last attacker.
function F.fled(x, st)
    if is_creature(x) and x:HasUnitState(C.FLEEING) then
        return true
    end
    local h = L.hit_by[key(x)]
    if not h or now() - h.t > 6000 then
        st.fd = nil
        return false
    end
    local a = fetch(x, h.g)
    if not a or a:IsDead() then
        st.fd = nil
        return false
    end
    local d = x:GetDistance(a)
    local fled = st.fd ~= nil and d > st.fd + 3
    st.fd = d
    return fled
end

function F.fear_sign(u, why)
    local k = key(u)
    if has_flag(k, "poker_face") then
        return
    end
    local fw = active("fold_watch", k)
    if fw then
        F.fold(u, fw, why)
    end
    local lod = active("lod", k)
    if lod then
        F.lod_take(u, lod, why)
    end
end

-- H1 Geas -----------------------------------------------------------------------------------------------
-- A random taboo (players: backward, repeat, last attacker, fire; creatures: no repeat). Each breach
-- (at most every 2 s) is a shadow punishment; a breaching ability is also locked for a few seconds.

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

function F.geas_breach(u, st, spell_id, what)
    local t = now()
    if st.closed or t - (st.last or 0) < 2000 then
        return
    end
    st.last = t
    st.n = (st.n or 0) + 1
    later(u, 1, function(x)
        if st.closed then
            return
        end
        F.punish(x, "shadow", st.dmg)
        mark(x, "geas", rem(st), st.n + 1)
        tell(x, "You break your geas (" .. what .. ").")
    end)
    if spell_id then
        -- Never locked past the geas itself.
        F.lock(u, spell_id, math.min(st.lock_ms, st.until_ - t), "geas")
    end
end

define("geas", function(u, s, amt, d)
    local st, running = begin("geas", u, span(d, 180000), nil, true)
    mark(u, "geas", rem(st), (st.n or 0) + 1)
    if running then
        return
    end
    local list = is_player(u) and { "backward", "repeat", "last", "fire" } or { "backward", "last", "fire" }
    st.taboo = list[math.random(#list)]
    st.dmg = amt * 0.8
    st.lock_ms = math.floor(3000 + s * 500)
    tell(u, "A geas binds you: " .. C.TABOO[st.taboo] .. ".")
    if st.taboo == "backward" then
        local lx, ly = u:GetX(), u:GetY()
        watch(u, "geas", st, 500, function(x)
            local cx, cy = x:GetX(), x:GetY()
            local dx, dy = cx - lx, cy - ly
            lx, ly = cx, cy
            local flat = math.sqrt(dx * dx + dy * dy)
            if flat < 0.4 or flat > 15 then
                return
            end
            local o = x:GetO()
            if dx * math.cos(o) + dy * math.sin(o) < -0.6 * flat then
                F.geas_breach(x, st, nil, "you stepped back")
            end
        end)
    end
end, function(u, s, amt, d)
    flag(u, "sealed_book", span(d))
    L.locks[key(u)] = nil
end)

on("cast", { "geas" }, function(p, id, mask, positive, selfcast, k)
    local st = active("geas", k)
    if not st then
        return
    end
    if st.taboo == "repeat" then
        if st.last_spell == id then
            F.geas_breach(p, st, id, "a repeated ability")
        end
        st.last_spell = id
    elseif st.taboo == "fire" and has_bit(mask, 4) then
        F.geas_breach(p, st, id, "fire")
    end
end)

on("cspell", { "geas" }, function(c, target, mask, ck)
    local st = active("geas", ck)
    if st and st.taboo == "fire" and has_bit(mask, 4) then
        F.geas_breach(c, st, nil, "fire")
    end
end)

on("damage", { "geas" }, function(a, v, out, ak, vk)
    local st = active("geas", ak)
    if st and st.taboo == "last" and ak ~= vk then
        local h = L.hit_by[ak]
        if h and h.k ~= vk and now() - h.t < 30000 then
            F.geas_breach(a, st, nil, "you struck someone else")
        end
    end
end)

-- H2 Sworn Motto ------------------------------------------------------------------------------------
-- A player says its vow (retreat, shield or heal) within 10 s, else one is chosen; creatures vow never
-- to retreat. Kept in combat, power stacks every 3 s; a break stuns and ends it.

function F.motto_break(u, st, why)
    if st.closed or st.broken then
        return
    end
    st.broken = true
    later(u, 1, function(x)
        F.stop("motto", x, st)
        F.cc(x, "stun", 2500)
        tell(x, "You broke your vow (" .. why .. ").")
    end)
end

define("sworn_motto", function(u, s, amt, d)
    local st, running = begin("motto", u, span(d), nil, true)
    mark(u, "motto", rem(st))
    if running then
        if st.stacks and st.stacks > 0 then
            E.cast(u, "rul_motto_power", math.min(60, st.stacks * pct(st.s, 1, 8)), rem(st))
        end
        return
    end
    st.s, st.stacks = s, 0
    st.on_end = function(x)
        x:RemoveAura(sid("rul_motto_power"))
        unmark(x, "motto")
    end
    if is_player(u) then
        tell(u, "Swear your motto within 10 s - say never retreat or never shield or never heal.")
    else
        st.vow = "retreat"
    end
    watch(u, "motto", st, 1000, function(x, _, n)
        if not st.vow then
            if n >= 10 then
                local list = { "retreat", "shield", "heal" }
                st.vow = list[math.random(3)]
                tell(x, "Silence chose your vow: " .. C.VOWS[st.vow] .. ".")
            end
            return
        end
        local v = x:GetVictim()
        if st.vow == "retreat" and v and not v:IsDead() then
            local dd = x:GetDistance(v)
            if st.vd and dd > st.vd + 2.5 then
                F.motto_break(x, st, "you retreated")
                return false
            end
            st.vd = dd
        else
            st.vd = nil
        end
        if n % 3 == 0 and st.stacks < 10 and x:IsInCombat() then
            st.stacks = st.stacks + 1
            E.cast(x, "rul_motto_power", math.min(60, st.stacks * pct(s, 1, 8)), rem(st))
        end
    end)
end)

on("cast", { "motto" }, function(p, id, mask, positive, selfcast, k)
    local st = active("motto", k)
    if st and st.vow == "shield" and positive and selfcast then
        F.motto_break(p, st, "you shielded yourself")
    end
end)

on("heal", { "motto" }, function(h, r, gain, hk, rk)
    local st = active("motto", rk)
    if st and st.vow == "heal" then
        F.motto_break(r, st, "you accepted healing")
    end
end)

-- H3 Book of Ritual ----------------------------------------------------------------------------------
-- Three of the player's abilities (recent ones first) in a fixed order: the full rite stacks power,
-- one of the three out of order dazes. A creature keeps its rite while it fights (a stack every 4 s).

function F.pick_ritual(p)
    local pool, seen = {}, {}
    local r = L.recent[key(p)] or {}
    for i = #r, 1, -1 do
        if not seen[r[i]] and F.ability_ok(r[i]) then
            seen[r[i]] = true
            table.insert(pool, r[i])
        end
    end
    if #pool < 3 then
        for _, id in ipairs(p:GetSpells() or {}) do
            if not seen[id] and F.ability_ok(id) then
                seen[id] = true
                table.insert(pool, id)
                if #pool >= 40 then
                    break
                end
            end
        end
    end
    local out = {}
    while #out < 3 and #pool > 0 do
        table.insert(out, table.remove(pool, math.random(#pool)))
    end
    return out
end

function F.ritual_done(x, st)
    st.stacks = math.min(10, st.stacks + 1)
    E.cast(x, "rul_ritual_power", math.min(60, st.stacks * pct(st.s, 1.5, 10)), rem(st))
    mark(x, "ritual", rem(st), st.stacks)
end

define("book_of_ritual", function(u, s, amt, d)
    local st, running = begin("ritual", u, span(d), nil, true)
    mark(u, "ritual", rem(st), math.max(1, st.stacks or 0))
    if running then
        return
    end
    st.s, st.stacks, st.pos = s, 0, 1
    st.on_end = function(x)
        x:RemoveAura(sid("rul_ritual_power"))
    end
    if is_player(u) then
        st.seq = F.pick_ritual(u)
        if #st.seq < 3 then
            st.seq = nil
            tell(u, "The Book of Ritual finds no rite in you.")
            return
        end
        tell(u, "Your Book of Ritual: " .. F.spell_name(st.seq[1]) .. " - then " .. F.spell_name(st.seq[2])
            .. " - then " .. F.spell_name(st.seq[3]) .. ".")
    else
        watch(u, "ritual", st, 4000, function(x)
            if x:IsInCombat() then
                F.ritual_done(x, st)
            end
        end)
    end
end)

on("cast", { "ritual" }, function(p, id, mask, positive, selfcast, k)
    local st = active("ritual", k)
    if not st or not st.seq then
        return
    end
    local seq = st.seq
    if id == seq[st.pos] then
        st.pos = st.pos + 1
        if st.pos > 3 then
            st.pos = 1
            later(p, 1, function(x)
                if not st.closed then
                    F.ritual_done(x, st)
                    tell(x, "The rite is complete (" .. st.stacks .. ").")
                end
            end)
        end
    elseif id == seq[1] or id == seq[2] or id == seq[3] then
        st.pos = (id == seq[1]) and 2 or 1
        later(p, 1, function(x)
            if not st.closed then
                F.cc(x, "daze", math.min(3000, rem(st)))
                tell(x, "Out of order: the rite dazes you.")
            end
        end)
    end
end)

-- H4 Arbiter's Law -----------------------------------------------------------------------------------
-- A 10 yd area with a random law: no fire (player casts, creature spell hits), no running (more than
-- 4.5 yd in a second) or no healing (the healer). Breakers are punished.

AREA.arbiter = { law = true, tick = function(a, c)
    if a.law_kind ~= "running" then
        return
    end
    for _, v in ipairs(F.subjects(a, c)) do
        local k = key(v)
        local p = a.pos[k]
        local x, y = v:GetX(), v:GetY()
        if p then
            local moved = math.sqrt((x - p.x) ^ 2 + (y - p.y) ^ 2)
            if moved >= 4.5 and moved < 20 then
                F.law_breach(a, v, "running")
            end
        end
        a.pos[k] = { x = x, y = y }
    end
end }

define("arbiters_law", function(u, s, amt, d, brew)
    local a, fresh = F.area("arbiter", u, brew, 10, span(d, 120000), s, amt)
    if not a then
        return
    end
    mark(u, "arbiter", F.arem(a))
    if fresh then
        local laws = { "fire", "running", "healing" }
        a.law_kind = laws[math.random(3)]
        a.pos = {}
        F.announce(a, u, "Arbiter's Law rules here: no " .. a.law_kind .. ".")
    end
end, function(u, s, amt, d)
    flag(u, "immunity", span(d))
end)

on("cast", { "@arbiter" }, function(p, id, mask)
    if has_bit(mask, 4) then
        local a = F.area_at(p, "arbiter")
        if a and a.law_kind == "fire" and F.is_subject(a, p) then
            F.law_breach(a, p, "fire")
        end
    end
end)

on("cspell", { "@arbiter" }, function(c, target, mask)
    if has_bit(mask, 4) then
        local a = F.area_at(c, "arbiter")
        if a and a.law_kind == "fire" and F.is_subject(a, c) then
            F.law_breach(a, c, "fire")
        end
    end
end)

on("heal", { "@arbiter" }, function(h)
    local a = F.area_at(h, "arbiter")
    if a and a.law_kind == "healing" and F.is_subject(a, h) then
        F.law_breach(a, h, "healing")
    end
end)

-- H5 Courtroom ----------------------------------------------------------------------------------------
-- Crimes: a player murdering a peaceful creature (one not hostile to it that is a civilian, critter,
-- guard or humanoid: hunting neutral wildlife is no crime), picking a living creature's pocket, or
-- looting a kill tagged by someone outside its group; a creature killing a player (or fighting when
-- tried). Ordinary looting is no crime. Guilty: a player's latest ability is confiscated (locked), a
-- creature silenced; a second conviction within 10 min (or a crime during the trial) brings the
-- executioner's blade.

-- Cheap checks first: the hostility search runs only for a creature that could be peaceful.
function F.peaceful(p, c)
    if not is_creature(c) or c:GetOwner() ~= nil or is_trigger(c) then
        return false
    end
    local ct = c:GetCreatureType()
    if not (c:IsCivilian() or c:IsGuard() or ct == 7 or ct == 8) then
        return false
    end
    return not F.hostile(p, c, true)
end

-- A loot from `src` (the loot GUID of hook 32): a living creature is a pickpocket's mark; a corpse
-- tagged by a player outside the looter's group or raid is another's kill.
function F.loot_crime(p, src)
    local c = fetch(p, src)
    if not c or not is_creature(c) then
        return nil
    end
    if not c:IsDead() then
        return "picking pockets"
    end
    local r = c:GetLootRecipient()
    if r and key(r) ~= key(p) and not p:IsInSameRaidWith(r) then
        return "robbing another's kill"
    end
    return nil
end

function F.crime(u, what)
    local k = key(u)
    L.crimes[k] = { what = what, t = now() }
    local st = active("court", k)
    if st and st.guilty and not st.again then
        st.again = true
        later(u, 1, function(x)
            if not st.closed then
                tell_near(x, 30, x:GetName() .. " offends again before the court.")
                F.convict(x, st)
            end
        end)
    end
end

function F.convict(u, st)
    local k = key(u)
    local prior = L.convicted[k]
    L.convicted[k] = now()
    if prior and now() - prior < 600000 then
        emote(u, "is struck by the executioner's blade.")
        F.punish(u, "holy", st.amt * 3)
    end
    if F.lockout_immune(u) then
        return
    end
    if is_player(u) then
        local id = F.recent_ability(u)
        if id then
            F.lock(u, id, math.min(rem(st), 60000), "confiscated by the court")
        end
    else
        F.cc(u, "silence", math.min(rem(st), 8000))
    end
end

define("courtroom", function(u, s, amt, d)
    local st, running = begin("court", u, span(d, 120000), nil, true)
    mark(u, "court", rem(st))
    if running then
        return
    end
    st.amt = amt
    local c = L.crimes[key(u)]
    local what
    if c and now() - c.t < 600000 then
        what = c.what
    elseif is_creature(u) and u:IsInCombat() then
        what = "violence"
    end
    tell_near(u, 30, "The court tries " .. u:GetName() .. ": " .. (what and ("guilty of " .. what) or "acquitted") .. ".")
    if what then
        st.guilty = true
        F.convict(u, st)
    end
end, function(u, s, amt, d)
    flag(u, "acquittal", span(d))
    L.locks[key(u)] = nil
end)

-- H6 Commandments ------------------------------------------------------------------------------------
-- Every 10 s the statues of a 12 yd area demand a gesture (/bow, /kneel, /cheer, /salute) within 6 s;
-- players who do not obey are punished; creatures obey half the time.

AREA.commandments = { law = true, tick = function(a, c)
    local t = now()
    if not a.demand then
        if t >= a.next then
            local names = { "bow", "kneel", "cheer", "salute" }
            a.demand, a.deadline, a.done = names[math.random(4)], t + 6000, {}
            for _, v in ipairs(F.subjects(a, c)) do
                tell(v, "The statues demand: /" .. a.demand .. " within 6 s.")
            end
        end
        return
    end
    if t < a.deadline then
        return
    end
    for _, v in ipairs(F.subjects(a, c)) do
        if not a.done[key(v)] then
            if is_creature(v) and math.random() < 0.5 then
                emote(v, "bows before the statues.")
            else
                F.law_breach(a, v, "defying the statues")
            end
        end
    end
    a.demand, a.next = nil, t + 10000
end }

define("commandments", function(u, s, amt, d, brew)
    local a, fresh = F.area("commandments", u, brew, 12, span(d, 120000), s, amt)
    if not a then
        return
    end
    mark(u, "commandments", F.arem(a))
    if fresh then
        a.next = now() + 4000
        F.announce(a, u, "Unseen statues watch this place: obey their demands.")
    end
end)

-- H7 Scenario Clause --------------------------------------------------------------------------------
-- A 15 yd area states a task: slay a creature, or let no one inside move for 10 s, within 15-60 s.
-- Failure punishes everyone it judges.

AREA.scenario = { law = true, tick = function(a, c)
    if a.judged then
        return
    end
    local list = F.subjects(a, c)
    if a.task == "still" and not a.done then
        local moved = false
        for _, v in ipairs(list) do
            local k = key(v)
            local p = a.pos[k]
            if p and (v:GetX() - p.x) ^ 2 + (v:GetY() - p.y) ^ 2 > 0.25 then
                moved = true
            end
            a.pos[k] = { x = v:GetX(), y = v:GetY() }
        end
        a.still_for = moved and 0 or (a.still_for + 1)
        if a.still_for >= 10 then
            a.done = true
        end
    end
    if a.done then
        a.judged = true
        for _, v in ipairs(list) do
            tell(v, "The clause is fulfilled.")
        end
    elseif now() >= a.deadline then
        a.judged = true
        for _, v in ipairs(list) do
            tell(v, "The clause is broken: all here suffer.")
            F.punish(v, "shadow", a.amt)
        end
    end
end }

define("scenario_clause", function(u, s, amt, d, brew)
    local window = math.max(15000, math.min(span(d), 60000))
    local a, fresh = F.area("scenario", u, brew, 15, window + 2000, s, amt)
    if not a then
        return
    end
    mark(u, "scenario", F.arem(a))
    if fresh then
        a.task = math.random() < 0.5 and "kill" or "still"
        a.deadline, a.still_for, a.pos = now() + window, 0, {}
        local secs = math.floor(window / 1000)
        F.announce(a, u, a.task == "kill" and ("Scenario Clause: slay a creature here within " .. secs .. " s.")
            or ("Scenario Clause: no one here may move for 10 s - within " .. secs .. " s."))
    end
end)

-- H8 Penalty Quest ---------------------------------------------------------------------------------------
-- A goal (players: slay 1-2 creatures; creatures: deal damage) before the effect's last 15 s. Success:
-- a heal and power. Failure: the survival arena for the last 15 s (more damage taken; leaving the
-- 10 yd circle burns).

function F.quest_progress(u, st, n)
    if st.won or st.closed then
        return
    end
    st.got = st.got + n
    if st.got >= st.need and now() <= st.deadline then
        st.won = true
        later(u, 1, function(x)
            F.heal(x, st.amt * 2)
            E.cast(x, "rul_quest_reward", pct(st.s, 4, 40), 30000)
            tell(x, "Penalty Quest complete: your reward.")
            F.stop("quest", x, st)
        end)
    end
end

function F.arena(x, st)
    local ms = math.min(15000, rem(st))
    st.arena = { x = x:GetX(), y = x:GetY() }
    E.cast(x, "rul_quest_arena", 20, ms)
    mark(x, "arena", ms)
    tell(x, "Penalty Quest failed: survive the arena - stay inside its circle.")
end

define("penalty_quest", function(u, s, amt, d)
    if active("quest", key(u)) then
        return -- a quest is not extended by another pulse
    end
    local total = math.max(30000, math.min(span(d), 75000))
    local st = begin("quest", u, total)
    st.s, st.amt, st.got = s, amt, 0
    st.need = is_player(u) and (s >= 5 and 2 or 1) or math.floor(amt * 4)
    st.deadline = now() + total - 15000
    mark(u, "quest", total - 15000)
    st.on_end = function(x)
        unmark(x, "quest")
        x:RemoveAura(sid("rul_quest_arena"))
        unmark(x, "arena")
    end
    tell(u, is_player(u) and ("Penalty Quest: slay " .. st.need .. " within " .. math.floor((total - 15000) / 1000)
        .. " s - or face the arena.") or "Penalty Quest given.")
    watch(u, "quest", st, 1000, function(x)
        if st.won then
            return false
        end
        if not st.arena and now() >= st.deadline then
            F.arena(x, st)
        elseif st.arena and (x:GetX() - st.arena.x) ^ 2 + (x:GetY() - st.arena.y) ^ 2 > 100 then
            F.punish(x, "shadow", st.amt * 0.5)
            tell(x, "The arena's edge burns you.")
        end
    end)
end)

on("damage", { "quest" }, function(a, v, out, ak, vk)
    local st = ak ~= vk and is_creature(a) and active("quest", ak)
    if st then
        F.quest_progress(a, st, out)
    end
end)

-- H9 First Blow Law ---------------------------------------------------------------------------------------
-- In a 12 yd area whoever strikes a unit that never struck it is fair prey for 30 s: hits on fair
-- prey are 50% stronger, and fair prey hits units that only retaliate for half.

AREA.first_blow = { law = true, tick = NOOP }

define("first_blow_law", function(u, s, amt, d, brew)
    local a, fresh = F.area("first_blow", u, brew, 12, span(d, 120000), s, amt)
    if not a then
        return
    end
    mark(u, "first_blow", F.arem(a))
    if fresh then
        a.struck, a.prey = {}, {}
        F.announce(a, u, "First Blow Law: whoever strikes first here is fair prey.")
    end
end)

on("damage", { "@first_blow" }, function(a, v, out, ak, vk)
    if ak == vk then
        return
    end
    local ar = F.area_at(v, "first_blow")
    if not ar or dist2(a, ar.x, ar.y) > ar.r * ar.r then
        return
    end
    local t = now()
    local retaliating = ar.struck[ak] and ar.struck[ak][vk]
    ar.struck[vk] = ar.struck[vk] or {}
    ar.struck[vk][ak] = true
    if not retaliating and not has_flag(ak, "immunity") and not (ar.prey[ak] and ar.prey[ak] > t) then
        local ms = math.min(30000, F.arem(ar))
        ar.prey[ak] = t + ms
        later(a, 1, function(x)
            mark(x, "fair_prey", ms)
            tell(x, "You struck first: you are fair prey.")
        end)
    end
    if has_flag(vk, "immunity") then
        return
    end
    if ar.prey[vk] and ar.prey[vk] > t then
        return out * 1.5
    elseif ar.prey[ak] and ar.prey[ak] > t then
        return out * 0.5
    end
end)

-- H10 Majority Rule ---------------------------------------------------------------------------------------
-- Every 3 s in a 15 yd area: the brewer's side (players, and creatures that are fighting) against the
-- units hostile to it. The bigger side gains power, the smaller loses it (never friendly NPCs).

AREA.majority = { period = 3000, tick = function(a, c)
    local A, B = {}, {}
    local function ok(v)
        return not v:IsDead() and not is_trigger(v) and not has_flag(key(v), "dissenter")
    end
    -- The brewer's side is FRIENDLY to it (a not-hostile search would also count neutral creatures,
    -- such as the yellow boar fighting the brewer).
    for _, v in ipairs(c:GetFriendlyUnitsInRange(a.r) or {}) do
        if ok(v) and (is_player(v) or (v:IsInCombat() and v:GetOwner() == nil)) then
            table.insert(A, v)
        end
    end
    for _, v in ipairs(F.foes(c, a.r)) do
        if ok(v) then
            table.insert(B, v)
        end
    end
    if #A == #B then
        return
    end
    local ms = math.min(3500, F.arem(a))
    local up, down = pct(a.s, 3, 30), -pct(a.s, 3, 30)
    local big, small = A, B
    if #B > #A then
        big, small = B, A
    end
    for _, v in ipairs(big) do
        E.cast(v, "rul_majority_up", up, ms)
    end
    for _, v in ipairs(small) do
        if small == B or is_player(v) then
            E.cast(v, "rul_majority_down", down, ms)
        end
    end
end }

define("majority_rule", function(u, s, amt, d, brew)
    local a, fresh = F.area("majority", u, brew, 15, span(d, 120000), s, amt)
    if not a then
        return
    end
    mark(u, "majority", F.arem(a))
    if fresh then
        F.announce(a, u, "Majority Rule: the side with more fighters here prevails.")
    end
end, function(u, s, amt, d)
    flag(u, "dissenter", span(d))
end)

-- H11 Law Domain ------------------------------------------------------------------------------------------
-- A 12 yd area: players it judges pay double for every school but the brewer's (its last spell's
-- school; holy without one).

AREA.law_domain = { law = true, period = 2000, tick = function(a, c)
    local ms = math.min(2500, F.arem(a))
    for _, v in ipairs(F.subjects(a, c)) do
        if is_player(v) then
            E.cast(v, "rul_cost_" .. a.school.name, 100, ms)
        end
    end
end }

define("law_domain", function(u, s, amt, d, brew)
    local a, fresh = F.area("law_domain", u, brew, 12, span(d, 120000), s, amt)
    if not a then
        return
    end
    mark(u, "law_domain", F.arem(a))
    if fresh then
        local m = a.byk ~= "" and L.school[a.byk]
        a.school = m and F.school_of(m) or C.SCHOOLS[2]
        F.announce(a, u, "Law Domain: only " .. a.school.label .. " flows freely here.")
    end
end)

-- H12 Three-Thought Limit ----------------------------------------------------------------------------------
-- New timed auras (not alchemy shapes, not passive) are counted in order; a fourth pushes out the
-- oldest, good or bad.

define("three_thought_limit", function(u, s, amt, d)
    if has_flag(key(u), "unforgetting") then
        return
    end
    local st, running = begin("three", u, span(d, 300000), nil, true)
    mark(u, "three", rem(st))
    if running then
        return
    end
    st.list = {}
    st.on_end = function(x)
        unmark(x, "three")
    end
    tell(u, "Your mind holds only three new thoughts.")
end, function(u, s, amt, d)
    flag(u, "unforgetting", span(d))
    local k = key(u)
    local st = active("three", k)
    if st then
        F.stop("three", u, st)
    end
end)

-- Whether a rule may strip this aura from u: never from a boss (its script may need its auras), never
-- a control aura (possess 2, charm 6, vehicle control 236: removing it mid-ride or mid-charm breaks
-- the controller's state).
function F.strippable(u, info)
    return not is_boss(u) and not info:HasAura(2) and not info:HasAura(6) and not info:HasAura(236)
end

on("aura", { "three" }, function(u, a, k, id, info)
    local st = active("three", k)
    if not st or (id >= C.ALCH_LOW and id <= C.ALCH_HIGH) or info:IsPassive() or not F.strippable(u, info) then
        return
    end
    local md = a:GetMaxDuration()
    if not md or md <= 0 then
        return
    end
    for i = #st.list, 1, -1 do
        if st.list[i] == id then
            table.remove(st.list, i)
        end
    end
    table.insert(st.list, id)
    if #st.list > 3 then
        local old = table.remove(st.list, 1)
        later(u, 1, function(x)
            if x:HasAura(old) then
                x:RemoveAura(old)
                tell(x, "A thought is pushed out: " .. F.spell_name(old) .. ".")
            end
        end)
    end
end)

on("unaura", { "three" }, function(u, a, k, id)
    local st = active("three", k)
    if st then
        for i = #st.list, 1, -1 do
            if st.list[i] == id then
                table.remove(st.list, i)
            end
        end
    end
end)

-- H13 Folded in Fear ----------------------------------------------------------------------------------
-- The first tell (a blow that drops it below 30%, fleeing, or a helpful spell on itself in combat)
-- folds it: stunned and immune to every school, 3 s (players) or 5 s.

function F.fold(u, st, why)
    if st.used or st.closed then
        return
    end
    st.used = true
    later(u, 1, function(x)
        F.stop("fold_watch", x, st)
        if F.cc(x, "fold", is_player(x) and 3000 or 5000) then
            emote(x, "is folded into a paper slip.")
            tell(x, "Your fear folds you into paper (" .. why .. ").")
        end
    end)
end

define("folded_in_fear", function(u, s, amt, d)
    if has_flag(key(u), "poker_face") then
        return
    end
    local st, running = begin("fold_watch", u, span(d, 120000), nil, true)
    mark(u, "fold_watch", rem(st))
    if running then
        return
    end
    st.on_end = function(x)
        unmark(x, "fold_watch")
    end
    watch(u, "fold_watch", st, 1000, function(x)
        if F.fled(x, st) then
            F.fear_sign(x, "you fled")
        end
    end)
end, function(u, s, amt, d)
    flag(u, "poker_face", span(d))
end)

on("damage", { "fold_watch", "lod" }, function(a, v, out, ak, vk)
    local mx = v:GetMaxHealth()
    local hp = v:GetHealth()
    if ak ~= vk and out > 0 and out < hp and hp >= mx * 0.3 and hp - out < mx * 0.3 then
        F.fear_sign(v, "your health broke")
    end
end)

on("damage", { "fold_watch" }, function(a, v, out)
    if v:HasAura(sid("rul_fold")) then
        return 0
    end
end)

on("cast", { "fold_watch", "lod" }, function(p, id, mask, positive, selfcast)
    if positive and selfcast and p:IsInCombat() then
        F.fear_sign(p, "you reached for a defence")
    end
end)

-- H14 Answer Missile ----------------------------------------------------------------------------------
-- A player answers fight or flee in chat (8 s; silence means fight); creatures fight. Acting against
-- the answer (fight: holding back for 5 s in combat or retreating; flee: striking) adds a missile;
-- the third strikes, and what is left strikes at the end.

function F.missile_add(x, st, why)
    local t = now()
    if st.closed or t - (st.lastc or 0) < 2000 then
        return
    end
    st.lastc = t
    st.stacks = st.stacks + 1
    later(x, 1, function(y)
        if st.closed then
            return
        end
        tell(y, "A missile gathers (" .. why .. ").")
        if st.stacks >= 3 then
            F.punish(y, "holy", st.amt * st.stacks * 0.8)
            st.stacks = 0
            tell(y, "Your answer's missiles strike you.")
        end
        mark(y, "missile", rem(st), math.max(1, st.stacks))
    end)
end

define("answer_missile", function(u, s, amt, d)
    local st, running = begin("missile", u, span(d, 120000), nil, true)
    mark(u, "missile", rem(st), math.max(1, st.stacks or 0))
    if running then
        return
    end
    st.amt, st.stacks = amt, 0
    st.on_end = function(x)
        if st.stacks > 0 then
            F.punish(x, "holy", st.amt * st.stacks * 0.8)
        end
        unmark(x, "missile")
    end
    if is_player(u) then
        tell(u, "Answer now: fight or flee? Say it within 8 s (silence means fight).")
    else
        st.answer = "fight"
    end
    watch(u, "missile", st, 1000, function(x, _, n)
        if not st.answer then
            if n >= 8 then
                st.answer = "fight"
                tell(x, "Silence: you answered fight.")
            end
            return
        end
        if st.answer ~= "fight" then
            return
        end
        local k = key(x)
        if x:IsInCombat() and now() - (L.dealt[k] or 0) > 5000 then
            F.missile_add(x, st, "you held back")
        end
        local v = x:GetVictim()
        if v and not v:IsDead() then
            local dd = x:GetDistance(v)
            if st.vd and dd > st.vd + 3 then
                F.missile_add(x, st, "you retreated")
            end
            st.vd = dd
        else
            st.vd = nil
        end
    end)
end)

on("damage", { "missile" }, function(a, v, out, ak, vk)
    local st = ak ~= vk and active("missile", ak)
    if st and st.answer == "flee" then
        F.missile_add(a, st, "you struck after choosing flight")
    end
end)

-- H15 Life or Death -----------------------------------------------------------------------------------
-- 8 s of question: a fear sign (as Folded in Fear) costs up to 30% max health for the effect's time,
-- and the brewer gains the same.

function F.lod_take(u, st, why)
    if st.taken or st.closed or now() > st.window then
        return
    end
    st.taken = true
    later(u, 1, function(x)
        if st.closed then
            return
        end
        local ms = rem(st)
        E.cast(x, "rul_lod_loss", -st.pctv, ms)
        tell(x, "Your fear costs you " .. st.pctv .. "% of your life (" .. why .. ").")
        local b = fetch(x, st.by)
        if b and not b:IsDead() and key(b) ~= key(x) then
            E.cast(b, "rul_lod_gain", st.pctv, ms)
            tell(b, x:GetName() .. " showed fear: you take its life.")
        end
    end)
end

define("life_or_death", function(u, s, amt, d, brew)
    if has_flag(key(u), "poker_face") then
        return
    end
    local st, running = begin("lod", u, span(d, 120000), nil, true)
    if running then
        return
    end
    local b = F.brewer(u, brew)
    st.by = b and b:GetGUID()
    st.window = now() + 8000
    st.pctv = math.floor(math.min(30, s * 3))
    st.on_end = function(x)
        x:RemoveAura(sid("rul_lod_loss"))
        unmark(x, "question")
    end
    mark(u, "question", 8000)
    tell(u, "Life or death: show no fear for 8 seconds.")
    watch(u, "lod", st, 1000, function(x)
        if now() > st.window then
            return false
        end
        if F.fled(x, st) then
            F.fear_sign(x, "you fled")
        end
    end)
end)

-- H16 Three Truths Lock ---------------------------------------------------------------------------------
-- An undispellable curse (less damage done). Three candles 12-20 yd from its spot each hold a truth: a
-- player who stood by all three and comes within 5 yd of the cursed unit lifts it.

do
    local q = WorldDBQuery("SELECT entry FROM gameobject_template WHERE entry = " .. C.GO_TRUTH)
    if not q then
        C.GO_TRUTH = nil
        log("gameobject " .. tostring(180425) .. " is missing: truth spots are invisible")
    end
end

function F.truths_tick(x, st)
    for i, sp in pairs(st.spots) do
        local t = fetch(x, sp.g)
        if t then
            for _, p in ipairs(t:GetPlayersInRange(3) or {}) do
                local pk = key(p)
                st.learned[pk] = st.learned[pk] or { n = 0 }
                local l = st.learned[pk]
                if not l[i] then
                    l[i], l.n = true, l.n + 1
                    tell(p, "A truth (" .. l.n .. "/3): " .. st.facts[i] .. ".")
                end
            end
        end
    end
    local near = x:GetPlayersInRange(5) or {}
    if is_player(x) then
        table.insert(near, x)
    end
    for _, p in ipairs(near) do
        local l = st.learned[key(p)]
        if l and l.n >= 3 then
            tell(p, "You speak the three truths: the curse on " .. x:GetName() .. " breaks.")
            tell(x, "The Three Truths Lock is lifted.")
            F.stop("truths", x, st)
            return false
        end
    end
end

define("three_truths_lock", function(u, s, amt, d, brew)
    local st, running = begin("truths", u, span(d, 300000), nil, true)
    E.cast(u, "rul_truths_curse", -pct(s, 3, 30), rem(st))
    mark(u, "truths", rem(st))
    if running then
        return
    end
    local ms = rem(st)
    local cx, cy, cz = F.where(u, brew)
    local b = F.brewer(u, brew)
    st.spots, st.learned = {}, {}
    st.facts = { "it was brewed by " .. (b and b:GetName() or "its own bearer"),
        "it took hold at " .. os.date("%H:%M"), "it is sealed by Law" }
    for i = 1, 3 do
        local ang = (i - 1) * 2.094 + math.random() * 0.8
        local r = 12 + math.random() * 8
        local x, y = cx + r * math.cos(ang), cy + r * math.sin(ang)
        local z = F.ground(u, x, y, cz)
        local t = u:SpawnCreature(C.TRIGGER, x, y, z, 0, C.TIMED_DESPAWN, ms + 2000)
        if t then
            t:SetFaction(C.FRIENDLY)
            if C.GO_TRUTH then
                t:SummonGameObject(C.GO_TRUTH, x, y, z, 0, math.ceil(ms / 1000) + 1)
            end
            st.spots[i] = { g = t:GetGUID() }
        end
    end
    st.on_end = function(x)
        x:RemoveAura(sid("rul_truths_curse"))
        unmark(x, "truths")
        for _, sp in pairs(st.spots) do
            local t = fetch(x, sp.g)
            if t then
                t:DespawnOrUnsummon(0)
            end
        end
    end
    tell_near(u, 40, "A Three Truths Lock binds " .. u:GetName() .. " - three candles nearby hold its truths.")
    watch(u, "truths", st, 1000, F.truths_tick)
end)

-- H17 Bound Hex ---------------------------------------------------------------------------------------
-- An undispellable shadow hex; it ends early only when its maker (the brewer) dies.

define("bound_hex", function(u, s, amt, d, brew)
    local st, running = begin("hex", u, span(d, 120000), nil, true)
    E.cast(u, "rul_hex", math.max(1, amt * 0.5), rem(st))
    if running then
        return
    end
    local b = F.brewer(u, brew)
    st.by = b and b:GetGUID()
    st.on_end = function(x)
        x:RemoveAura(sid("rul_hex"))
    end
    tell(u, "A bound hex takes you: only its maker's death can lift it early.")
    if st.by then
        watch(u, "hex", st, 1000, function(x)
            local m = fetch(x, st.by)
            if m and m:IsDead() then
                tell(x, "The hex dies with its maker.")
                F.stop("hex", x, st)
                return false
            end
        end)
    end
end, function(u, s, amt, d)
    flag(u, "hex_mirror", span(d), { amt = amt })
end)

-- Hex Mirror: a harmful aura dispelled off the holder strikes its caster (a hostile non-boss
-- creature dies; anyone else takes a heavy, for players never lethal, punishment).
on("unaura", { "f_hex_mirror" }, function(u, a, k, id, mode)
    local fl = active("f_hex_mirror", k)
    if not fl or mode ~= C.REMOVE_DISPEL then
        return
    end
    local info = GetSpellInfo(id)
    local caster = a:GetCaster()
    if not info or info:IsPositive() or not caster then
        return
    end
    local cg = caster:GetGUID()
    if tostring(cg) == k then
        return
    end
    later(u, 1, function(x)
        local c = fetch(x, cg)
        if not c or c:IsDead() then
            return
        end
        if is_creature(c) and not is_boss(c) and c:GetOwner() == nil and F.hostile(x, c) then
            tell(x, "Your Hex Mirror strikes down " .. c:GetName() .. ".")
            x:Kill(c)
        else
            tell(x, "Your Hex Mirror lashes " .. c:GetName() .. ".")
            F.punish(c, "shadow", (fl.amt or 50) * 3)
        end
    end)
end)

-- H18 Quiz Rule ----------------------------------------------------------------------------------------
-- A ward per school (less damage taken of it). A hostile unit within 20 yd using a school (a player's
-- spell, a creature's spell hit, a melee swing for physical) takes that ward away.

define("quiz_rule", function(u, s, amt, d)
    local st, running = begin("quiz", u, span(d), nil, true)
    if not running then
        st.has = {}
        for _, sc in ipairs(C.SCHOOLS) do
            st.has[sc.name] = true
        end
        st.v = -pct(s, 5, 40)
        st.on_end = function(x)
            for _, sc in ipairs(C.SCHOOLS) do
                x:RemoveAura(sid("rul_quiz_" .. sc.name))
            end
        end
    end
    for _, sc in ipairs(C.SCHOOLS) do
        if st.has[sc.name] then
            E.cast(u, "rul_quiz_" .. sc.name, st.v, rem(st))
        end
    end
end)

function F.quiz_hit(caster, mask)
    local ck = key(caster)
    local t = now()
    for bk, st in pairs(S.quiz) do
        if bk ~= ck and not st.closed and st.until_ >= t then
            local b = fetch(caster, st.guid)
            if b and not b:IsDead() and b:GetDistance(caster) <= 20 then
                local gone = {}
                for _, sc in ipairs(C.SCHOOLS) do
                    if st.has[sc.name] and has_bit(mask, sc.bit) then
                        table.insert(gone, sc)
                    end
                end
                if #gone > 0 and F.hostile(b, caster) then
                    for _, sc in ipairs(gone) do
                        st.has[sc.name] = nil
                    end
                    later(b, 1, function(x)
                        for _, sc in ipairs(gone) do
                            x:RemoveAura(sid("rul_quiz_" .. sc.name))
                            tell(x, "Quiz: " .. sc.label .. " was answered - that ward is gone.")
                        end
                    end)
                end
            end
        end
    end
end

on("cast", { "quiz" }, function(p, id, mask)
    F.quiz_hit(p, mask)
end)

on("cspell", { "quiz" }, function(c, target, mask)
    F.quiz_hit(c, mask)
end)

-- H19 Sage Range ---------------------------------------------------------------------------------------
-- One ally (the brewer if friendly, else the nearest friend, players first): beyond 20 yd of it the
-- unit cannot attack or cast (pacify and silence, refreshed each second); within, a little power.

define("sage_range", function(u, s, amt, d, brew)
    local st, running = begin("sage", u, span(d, 120000), nil, true)
    mark(u, "sage", rem(st))
    if running then
        return
    end
    local ally
    local b = F.brewer(u, brew)
    if b and not b:IsDead() and F.friendly(u, b) then
        ally = b
    else
        local best, bd
        for _, v in ipairs(F.friends(u, 30)) do
            local dd = u:GetDistance(v) - (is_player(v) and 100 or 0)
            if not bd or dd < bd then
                best, bd = v, dd
            end
        end
        ally = best
    end
    if not ally then
        tell(u, "No sage stands near: the rule passes over you.")
        return
    end
    st.ally = ally:GetGUID()
    st.on_end = function(x)
        x:RemoveAura(sid("rul_sage_lock"))
        x:RemoveAura(sid("rul_sage_power"))
        unmark(x, "sage")
    end
    tell(u, "Your abilities answer only within 20 yards of " .. ally:GetName() .. ".")
    watch(u, "sage", st, 1000, function(x)
        local a = fetch(x, st.ally)
        local ms = math.min(1500, rem(st))
        if not a or a:IsDead() then
            -- A dead or vanished sage frees the unit (no lock with no way to lift it).
            tell(x, "Your sage is gone: the rule lets you go.")
            F.stop("sage", x, st)
            return false
        end
        if x:GetDistance(a) <= 20 then
            x:RemoveAura(sid("rul_sage_lock"))
            E.cast(x, "rul_sage_power", pct(s, 2, 20), ms)
        elseif not F.lockout_immune(x) then
            x:RemoveAura(sid("rul_sage_power"))
            E.cast(x, "rul_sage_lock", 0, ms)
        end
    end)
end)

-- H20 Acting Digestion ----------------------------------------------------------------------------------
-- A role: Hunter (players and creatures: dealing damage) or Spectator (players: out of combat with no
-- foe within 15 yd). Acting it builds power stacks; acting against it fills a meter, and a full meter
-- (5) disorients.

function F.role_power(x, st)
    E.cast(x, "rul_role_power", math.min(50, st.stacks * pct(st.s, 1, 6)), rem(st))
    mark(x, "role", rem(st), math.max(1, st.stacks))
end

define("acting_digestion", function(u, s, amt, d)
    local st, running = begin("role", u, span(d), nil, true)
    mark(u, "role", rem(st), math.max(1, st.stacks or 0))
    if running then
        return
    end
    st.s, st.stacks, st.meter = s, 0, 0
    st.role = (is_player(u) and math.random() < 0.5) and "spectator" or "hunter"
    st.on_end = function(x)
        x:RemoveAura(sid("rul_role_power"))
    end
    tell(u, st.role == "hunter" and "Your role: Hunter - strike to digest the brew."
        or "Your role: Spectator - lurk unseen to digest the brew.")
    watch(u, "role", st, 1000, function(x)
        local k = key(x)
        local t = now()
        local on_role, off_role
        if st.role == "hunter" then
            on_role = t - (L.dealt[k] or 0) <= 2000
            off_role = not on_role and x:IsInCombat() and t - (L.dealt[k] or 0) > 5000
        else
            off_role = x:IsInCombat() or t - (L.dealt[k] or 0) <= 2000
            on_role = not off_role and #F.foes(x, 15) == 0
        end
        if on_role and st.stacks < 10 then
            st.stacks = st.stacks + 1
            F.role_power(x, st)
        elseif off_role then
            st.meter = st.meter + 1
            if st.meter >= 5 then
                st.meter = 0
                F.cc(x, "confuse", 4000)
                tell(x, "You lose yourself, acting against your role.")
            end
        end
    end)
end)

-- H21 Storybook Roles -----------------------------------------------------------------------------------
-- Each unit the brew lands on is cast as Wolf, Hunter or Grandmother. A Wolf hitting a Grandmother or a
-- Hunter hitting a Wolf gains a stack; a Grandmother gains one for every 3 s she keeps still and
-- peaceful. Stacks are power.

function F.story_power(x, st)
    E.cast(x, "rul_story_power", math.min(50, st.stacks * pct(st.s, 1, 6)), rem(st))
    mark(x, st.role, rem(st), math.max(1, st.stacks))
end

define("storybook_roles", function(u, s, amt, d)
    local st, running = begin("story", u, span(d), nil, true)
    if running then
        mark(u, st.role, rem(st), math.max(1, st.stacks))
        return
    end
    local roles = { "wolf", "hunter", "grandmother" }
    st.role, st.s, st.stacks = roles[math.random(3)], s, 0
    mark(u, st.role, rem(st))
    st.on_end = function(x)
        x:RemoveAura(sid("rul_story_power"))
        unmark(x, st.role)
    end
    tell(u, "The storybook casts you as the " .. st.role .. ".")
    if st.role == "grandmother" then
        local lx, ly = u:GetX(), u:GetY()
        watch(u, "story", st, 3000, function(x)
            local moved = (x:GetX() - lx) ^ 2 + (x:GetY() - ly) ^ 2 > 0.25
            lx, ly = x:GetX(), x:GetY()
            if not moved and now() - (L.dealt[key(x)] or 0) > 3000 and st.stacks < 10 then
                st.stacks = st.stacks + 1
                F.story_power(x, st)
            end
        end)
    end
end)

on("damage", { "story" }, function(a, v, out, ak, vk)
    local sa = ak ~= vk and active("story", ak)
    local sv = sa and active("story", vk)
    if not sv or sa.stacks >= 10 or now() - (sa.lastp or 0) < 1500 then
        return
    end
    if (sa.role == "wolf" and sv.role == "grandmother") or (sa.role == "hunter" and sv.role == "wolf") then
        sa.lastp = now()
        sa.stacks = sa.stacks + 1
        later(a, 1, function(x)
            if not sa.closed then
                F.story_power(x, sa)
            end
        end)
    end
end)

-- H22 Self-Belief ---------------------------------------------------------------------------------------
-- Each second: facing a stronger foe (higher level or 1.5x the health) or standing between a friend and
-- the foe adds a stack; retreating from the foe takes two. Stacks are power.

define("self_belief", function(u, s, amt, d)
    local st, running = begin("belief", u, span(d), nil, true)
    if running then
        return
    end
    st.stacks = 0
    st.on_end = function(x)
        x:RemoveAura(sid("rul_belief_power"))
    end
    watch(u, "belief", st, 1000, function(x)
        local v = x:GetVictim()
        local was = st.stacks
        if v and not v:IsDead() and x:IsInCombat() then
            local dd = x:GetDistance(v)
            if st.vd and dd > st.vd + 2 then
                st.stacks = math.max(0, st.stacks - 2)
            else
                local heroic = v:GetLevel() > x:GetLevel() or v:GetMaxHealth() > x:GetMaxHealth() * 1.5
                if not heroic then
                    for _, f in ipairs(F.friends(x, 10)) do
                        if f:GetDistance(v) > dd + 2 then
                            heroic = true
                            break
                        end
                    end
                end
                if heroic then
                    st.stacks = math.min(10, st.stacks + 1)
                end
            end
            st.vd = dd
        else
            st.vd = nil
        end
        if st.stacks ~= was then
            if st.stacks > 0 then
                E.cast(x, "rul_belief_power", math.min(60, st.stacks * pct(s, 1, 6)), rem(st))
            else
                x:RemoveAura(sid("rul_belief_power"))
            end
        end
    end)
end)

-- H23 Solitary Vigil ------------------------------------------------------------------------------------
-- Power by the distance to the nearest friend (full at 40 yd). Ward Kinship: power per friend within
-- 15 yd.

function F.vigil(u, s, d, kin)
    local st, running = begin("vigil", u, span(d), nil, true)
    st.kin = kin
    if running then
        return
    end
    st.on_end = function(x)
        x:RemoveAura(sid("rul_vigil_power"))
    end
    watch(u, "vigil", st, 2000, function(x)
        local bonus
        if st.kin then
            bonus = math.min(pct(s, 6, 50), #F.friends(x, 15) * pct(s, 1.5, 12))
        else
            local nd = 40
            for _, f in ipairs(F.friends(x, 40)) do
                nd = math.min(nd, x:GetDistance(f))
            end
            bonus = pct(s, 6, 50) * nd / 40
        end
        bonus = math.floor(bonus)
        if bonus ~= st.bonus then
            st.bonus = bonus
            if bonus > 0 then
                E.cast(x, "rul_vigil_power", bonus, rem(st))
            else
                x:RemoveAura(sid("rul_vigil_power"))
            end
        end
    end)
end

define("solitary_vigil", function(u, s, amt, d)
    F.vigil(u, s, d, false)
end, function(u, s, amt, d)
    F.vigil(u, s, d, true)
end)

-- H24 Kappa's Dish --------------------------------------------------------------------------------------
-- Strong while full. A player's jump or knockback (IsFalling), a creature's sudden height change, or a
-- /bow spills it: weak instead; standing in water fills it again.

function F.kappa_spill(x, st, why)
    if not st.full or st.closed then
        return
    end
    st.full = false
    x:RemoveAura(sid("rul_kappa_full"))
    E.cast(x, "rul_kappa_spilled", -pct(st.s, 4, 40), rem(st))
    tell(x, "The water on your head spills (" .. why .. ").")
end

define("kappas_dish", function(u, s, amt, d)
    local st, running = begin("kappa", u, span(d), nil, true)
    if running then
        if st.full then
            E.cast(u, "rul_kappa_full", pct(st.s, 5, 50), rem(st))
        end
        return
    end
    st.s, st.full = s, true
    E.cast(u, "rul_kappa_full", pct(s, 5, 50), rem(st))
    st.on_end = function(x)
        x:RemoveAura(sid("rul_kappa_full"))
        x:RemoveAura(sid("rul_kappa_spilled"))
    end
    local lz = u:GetZ()
    watch(u, "kappa", st, 500, function(x)
        local z = x:GetZ()
        local dz = math.abs(z - lz)
        lz = z
        if st.full then
            if (is_player(x) and x:IsFalling()) or (is_creature(x) and dz > 1.5) then
                F.kappa_spill(x, st, "you were thrown about")
            end
        elseif x:IsInWater() then
            st.full = true
            x:RemoveAura(sid("rul_kappa_spilled"))
            E.cast(x, "rul_kappa_full", pct(st.s, 5, 50), rem(st))
            tell(x, "The dish on your head fills again.")
        end
    end)
end)

-- H25 Vain Fox -------------------------------------------------------------------------------------------
-- The next hit bites for 2.5x the effect's amount on top, if the face shows (helm hidden or none worn;
-- creatures always).

function F.face_showing(u)
    if not is_player(u) then
        return true
    end
    return u:HasFlag(C.PLAYER_FLAGS, C.HIDE_HELM) or u:GetEquippedItemBySlot(0) == nil
end

define("vain_fox", function(u, s, amt, d)
    local st, running = begin("fox", u, span(d), nil, true)
    mark(u, "fox", rem(st))
    if running then
        return
    end
    st.bite = amt * 2.5
    st.on_end = function(x)
        unmark(x, "fox")
    end
    if not F.face_showing(u) then
        tell(u, "The fox will not answer a hidden face: show it (hide your helm).")
    end
end)

on("damage", { "fox" }, function(a, v, out, ak, vk)
    local st = ak ~= vk and out > 0 and active("fox", ak)
    if st and not st.used and F.face_showing(a) then
        st.used = true
        later(a, 1, function(x)
            tell(x, "A spirit fox bites your foe.")
            F.stop("fox", x, st)
        end)
        return out + st.bite
    end
end)

-- H26 Food Honor -----------------------------------------------------------------------------------------
-- A player who /bows or /prays and then eats sitting gets a large heal with the meal; a meal without
-- the bow is spoiled (the food aura goes, a small nature sickness instead).

define("food_honor", function(u, s, amt, d)
    local st, running = begin("food", u, span(d), nil, true)
    mark(u, "food", rem(st))
    if running then
        return
    end
    st.amt = amt
    if is_player(u) then
        tell(u, "Food Honor: bow or pray before you eat.")
    end
end)

on("aura", { "food" }, function(u, a, k, id, info)
    local st = is_player(u) and active("food", k)
    if not st or not C.FOOD[info:GetSpellSpecific()] then
        return
    end
    later(u, 500, function(x)
        if st.closed then
            return
        end
        local honored = st.honored and now() - st.honored <= 30000 and x:GetStandState() ~= 0
        if honored then
            st.honored = nil
            F.heal(x, st.amt * 2)
            tell(x, "Your meal is honored.")
        else
            if x:HasAura(id) then
                x:RemoveAura(id)
            end
            E.cast(x, "rul_food_spoiled", math.max(1, st.amt * 0.3), 9000)
            tell(x, "Rushed and unblessed - the food spoils.")
        end
    end)
end)

-- H27 Unstained ------------------------------------------------------------------------------------------
-- Much less damage taken while no other alchemy shape is on the unit; the first one breaks it.

function F.stained(u)
    local own = sid("rul_unstained")
    for _, id in pairs(E.SHAPE_ID) do
        if id ~= own and u:HasAura(id) then
            return true
        end
    end
    return false
end

define("unstained", function(u, s, amt, d)
    local st, running = begin("unstained", u, span(d), nil, true)
    if running then
        if st.clean then
            E.cast(u, "rul_unstained", -pct(st.s, 6, 60), rem(st))
        end
        return
    end
    st.s = s
    st.on_end = function(x)
        x:RemoveAura(sid("rul_unstained"))
    end
    if F.stained(u) then
        tell(u, "Already stained by another brew: Unstained finds no purchase.")
        return
    end
    st.clean = true
    E.cast(u, "rul_unstained", -pct(s, 6, 60), rem(st))
end)

on("aura", { "unstained" }, function(u, a, k, id)
    local st = active("unstained", k)
    if st and st.clean and id >= C.ALCH_LOW and id <= C.ALCH_HIGH and id ~= sid("rul_unstained") then
        st.clean = false
        later(u, 1, function(x)
            x:RemoveAura(sid("rul_unstained"))
            tell(x, "Another brew stains you: Unstained breaks.")
        end)
    end
end)

-- H28 Stillness Armor ------------------------------------------------------------------------------------
-- Still (not moved and not acted for a second): damage taken is a tenth. Ward Statue Fault: double
-- damage taken while still.

function F.stillness(u, s, d, fault)
    local st, running = begin("still", u, span(d), nil, true)
    st.fault = fault
    mark(u, "still", rem(st))
    if running then
        return
    end
    st.still, st.still_for = false, 0
    st.on_end = function(x)
        unmark(x, "still")
    end
    local lx, ly = u:GetX(), u:GetY()
    watch(u, "still", st, 500, function(x)
        local moved = (x:GetX() - lx) ^ 2 + (x:GetY() - ly) ^ 2 > 0.04
        lx, ly = x:GetX(), x:GetY()
        if moved or now() - (L.acted[key(x)] or 0) < 1000 then
            st.still_for, st.still = 0, false
        else
            st.still_for = st.still_for + 500
            st.still = st.still_for >= 1000
        end
    end)
end

define("stillness_armor", function(u, s, amt, d)
    F.stillness(u, s, d, false)
end, function(u, s, amt, d)
    F.stillness(u, s, d, true)
end)

on("damage", { "still" }, function(a, v, out, ak, vk)
    local st = active("still", vk)
    if st and st.still then
        return st.fault and out * 2 or out * 0.1
    end
end)

-- H29 Fastest Thing Dies -----------------------------------------------------------------------------------
-- An unseen apparition starts 8 yd from the bearer and moves 7 yd a second toward whatever moves
-- fastest within 25 yd of the bearer (the bearer and units hostile to it), striking what it reaches
-- (at most every 2 s). Ward Leashed Hunter: it hunts only the holder's fastest foe.

function F.hunt(u, s, amt, d, leashed)
    local id = leashed and "leashed" or "fastest"
    local st, running = begin(id, u, span(d, 60000), nil, true)
    if not leashed then
        mark(u, "hunted", rem(st))
    else
        flag(u, "leashed_hunter", rem(st))
    end
    if running then
        return
    end
    local o = math.random() * 2 * math.pi
    st.px, st.py = u:GetX() + 8 * math.cos(o), u:GetY() + 8 * math.sin(o)
    st.pos, st.amt = {}, amt
    st.on_end = function(x)
        unmark(x, "hunted")
    end
    tell(u, leashed and "A leashed hunter follows you, hunting your fastest foe."
        or "Something unseen hunts whatever moves fastest here. Be still.")
    watch(u, id, st, 1000, function(x)
        local list = F.foes(x, 25)
        if not leashed then
            table.insert(list, x)
        end
        local best, bs
        local seen = {}
        for _, v in ipairs(list) do
            local k = key(v)
            seen[k] = true
            local p = st.pos[k]
            local cx, cy = v:GetX(), v:GetY()
            if p then
                local sp = math.sqrt((cx - p.x) ^ 2 + (cy - p.y) ^ 2)
                if sp > 0.5 and sp < 30 and (not bs or sp > bs) then
                    best, bs = v, sp
                end
            end
            st.pos[k] = { x = cx, y = cy }
        end
        for k in pairs(st.pos) do
            if not seen[k] then
                st.pos[k] = nil
            end
        end
        if not best then
            return
        end
        local dx, dy = best:GetX() - st.px, best:GetY() - st.py
        local dd = math.sqrt(dx * dx + dy * dy)
        local step = math.min(7, dd)
        if dd > 0.01 then
            st.px, st.py = st.px + dx / dd * step, st.py + dy / dd * step
        end
        if dd - step <= 2.5 and now() - (st.lasthit or 0) >= 2000 then
            st.lasthit = now()
            tell(best, "The apparition catches the fastest thing here: you.")
            F.punish(best, "shadow", st.amt * 1.2)
        end
    end)
end

define("fastest_thing_dies", function(u, s, amt, d)
    F.hunt(u, s, amt, d, false)
end, function(u, s, amt, d)
    F.hunt(u, s, amt, d, true)
end)

-- H30 Framed -------------------------------------------------------------------------------------------
-- In a 10 yd area anything it judges that stands still 3 s is frozen into the painting until struck
-- (players at most 4 s, creatures 15 s; never past the area's time).

AREA.framed = { tick = function(a, c)
    local t = now()
    for _, v in ipairs(F.subjects(a, c)) do
        local k = key(v)
        if not has_flag(k, "unframed") and not v:HasAura(sid("rul_frame")) and t >= (a.cd[k] or 0) then
            local p = a.pos[k]
            local x, y = v:GetX(), v:GetY()
            if p and (x - p.x) ^ 2 + (y - p.y) ^ 2 <= 0.09 then
                p.n = p.n + 1
                if p.n >= 3 then
                    local ms = math.min(is_player(v) and 4000 or 15000, F.arem(a))
                    if F.cc(v, "frame", ms) then
                        emote(v, "is framed into the painting.")
                    end
                    a.cd[k] = t + ms + 2000
                    p.n = 0
                end
            else
                a.pos[k] = { x = x, y = y, n = 0 }
            end
        end
    end
end, done = function(a, c)
    for _, v in ipairs(F.subjects(a, c)) do
        v:RemoveAura(sid("rul_frame"))
    end
end }

define("framed", function(u, s, amt, d, brew)
    local a, fresh = F.area("framed", u, brew, 10, span(d, 60000), s, amt)
    if not a then
        return
    end
    mark(u, "framed", F.arem(a))
    if fresh then
        a.pos = {}
        F.announce(a, u, "A frame hangs in the air here: whoever stands still becomes its picture.")
    end
end, function(u, s, amt, d)
    flag(u, "unframed", span(d))
    u:RemoveAura(sid("rul_frame"))
end)

-- H32 Heartbeat Drum ----------------------------------------------------------------------------------
-- A heal each second while the unit acts on a rhythm: its last two actions (player casts, creature
-- hits) 0.8-3.5 s apart and the last within 3 s.

define("heartbeat_drum", function(u, s, amt, d)
    local st, running = begin("heartbeat", u, span(d), nil, true)
    mark(u, "heartbeat", rem(st))
    if running then
        return
    end
    st.on_end = function(x)
        unmark(x, "heartbeat")
    end
    watch(u, "heartbeat", st, 1000, function(x)
        local b = L.beats[key(x)]
        local t = now()
        if b and t - b.last <= 3000 and b.last - b.prev >= 800 and b.last - b.prev <= 3500 then
            if x:GetHealth() < x:GetMaxHealth() then
                F.heal(x, amt * 0.35)
            end
        end
    end)
end)

-- H33 On the Beat -------------------------------------------------------------------------------------
-- A beat every 1.5 s (a tick sound for players): hits inside the 0.6 s window land harder, hits
-- between beats do nothing.

define("on_the_beat", function(u, s, amt, d)
    local st, running = begin("beat", u, span(d), nil, true)
    mark(u, "beat", rem(st))
    if running then
        return
    end
    st.t0, st.bonus = now(), pct(s, 3, 30) / 100
    st.on_end = function(x)
        unmark(x, "beat")
    end
    if is_player(u) then
        tell(u, "Strike on the beat.")
        watch(u, "beat", st, 1500, function(x)
            x:PlayDirectSound(C.BEAT_SOUND, x)
        end)
    end
end)

on("damage", { "beat" }, function(a, v, out, ak, vk)
    local st = ak ~= vk and active("beat", ak)
    if not st then
        return
    end
    local phase = (now() - st.t0) % 1500
    if phase <= 300 or phase >= 1200 then
        return out * (1 + st.bonus)
    end
    return 0
end)

-- H34 Endless Rave -------------------------------------------------------------------------------------
-- A 12 yd area: the players it holds (the units the brew landed on and players not hostile to the
-- brewer) share their power per team and power type, topped up 5% a second; every other second is an
-- off-beat that holds them in place for 0.6 s.

AREA.rave = { tick = function(a, c, n)
    local list, seen = {}, {}
    local function add(p)
        local k = key(p)
        if not seen[k] and is_player(p) and not p:IsDead() and not has_flag(k, "wallflower")
            and dist2(p, a.x, a.y) <= a.r * a.r then
            seen[k] = true
            table.insert(list, p)
        end
    end
    for _, g in pairs(a.members) do
        local p = fetch(c, g)
        if p then
            add(p)
        end
    end
    for _, p in ipairs(c:GetFriendlyUnitsInRange(a.r) or {}) do
        add(p) -- players friendly to the anchor (add skips creatures)
    end
    local pools = {}
    for _, p in ipairs(list) do
        local pt = p:GetPowerType()
        local pk = tostring(p:GetTeam()) .. ":" .. pt
        pools[pk] = pools[pk] or { pt = pt, sum = 0, list = {} }
        local pool = pools[pk]
        pool.sum = pool.sum + p:GetPower(pt)
        table.insert(pool.list, p)
    end
    for _, pool in pairs(pools) do
        local avg = pool.sum / #pool.list
        for _, p in ipairs(pool.list) do
            local mx = p:GetMaxPower(pool.pt)
            p:SetPower(math.floor(math.min(mx, avg + mx * 0.05)), pool.pt)
        end
    end
    if n % 2 == 0 and F.arem(a) > 600 then
        for _, p in ipairs(list) do
            F.cc(p, "root", 600)
        end
    end
end }

define("endless_rave", function(u, s, amt, d, brew)
    local a, fresh = F.area("rave", u, brew, 12, span(d, 60000), s, amt)
    if not a then
        return
    end
    mark(u, "rave", F.arem(a))
    if fresh then
        F.announce(a, u, "The Endless Rave begins: share the pool - move on the beat.")
    end
end, function(u, s, amt, d)
    flag(u, "wallflower", span(d))
end)

-- H35 Constellation Order ------------------------------------------------------------------------------
-- The units one brewer's brew lands on are stars 1, 2, 3... in order. Only the next star can be hurt;
-- a landed hit on it moves the order on. A foe within 4 yd that targets a star out of turn is knocked
-- back from it (stock knockback).

function F.group(kind, u, brew, ms)
    local b = F.brewer(u, brew)
    local gk = kind .. ":" .. (b and key(b) or ("self:" .. key(u)))
    local g = L.groups[gk]
    local t = now()
    if not g or g.until_ < t then
        g = { kind = kind, members = {}, n = 0, next = 1, until_ = t + ms }
        L.groups[gk] = g
    end
    g.until_ = math.max(g.until_, t + ms)
    return g, gk
end

function F.live_star(x, g, idx)
    local m = g.members[idx]
    local v = m and fetch(x, m.g)
    local st = v and active("star", key(v))
    if v and not v:IsDead() and st and st.gk == g.gk then
        return v
    end
    return nil
end

-- The next live star after `idx` (wrapping), or nil.
function F.next_star(x, g, idx)
    for i = 1, g.n do
        local j = (idx + i - 1) % g.n + 1
        if F.live_star(x, g, j) then
            return j
        end
    end
    return nil
end

define("constellation_order", function(u, s, amt, d, brew)
    local ms = span(d, 60000)
    local k = key(u)
    local old = active("star", k)
    if old then
        old.until_ = math.max(old.until_, now() + ms)
        mark(u, "star", rem(old), old.idx)
        return
    end
    local g, gk = F.group("star", u, brew, ms)
    g.gk = gk
    if g.n >= 9 then
        return
    end
    g.n = g.n + 1
    g.members[g.n] = { g = u:GetGUID() }
    local st = begin("star", u, ms, { gk = gk, idx = g.n })
    mark(u, "star", ms, g.n)
    st.on_end = function(x)
        unmark(x, "star")
    end
    tell_near(u, 30, u:GetName() .. " becomes star " .. g.n .. " of a constellation.")
    watch(u, "star", st, 1000, function(x)
        local cur = L.groups[gk]
        if not cur then
            return false
        end
        local nx = F.next_star(x, cur, cur.next - 1)
        if not nx or nx == st.idx then
            return
        end
        local me = key(x)
        for _, f in ipairs(F.foes(x, 4)) do
            local fk = key(f)
            local tgt = is_player(f) and f:GetSelection() or f:GetVictim()
            if tgt and key(tgt) == me and now() - (cur[fk] or 0) >= 3000 then
                cur[fk] = now()
                E.knock(f, s, { source = { x = x:GetX(), y = x:GetY(), z = x:GetZ() } })
                tell(f, "Out of turn: strike star " .. nx .. " first.")
            end
        end
    end)
end)

on("damage", { "star" }, function(a, v, out, ak, vk)
    local st = active("star", vk)
    local g = st and L.groups[st.gk]
    if not g or out <= 0 then
        return
    end
    local nx = F.next_star(v, g, g.next - 1)
    if not nx then
        return
    end
    if nx ~= st.idx then
        return 0
    end
    g.next = (st.idx % g.n) + 1
end)

-- H36 Color Tag ---------------------------------------------------------------------------------------
-- The units one brewer's brew lands on are marked red, blue or green; every 8 s a colour is named
-- (said to players within 30 yd) and only marked units of that colour can be hurt.

define("color_tag", function(u, s, amt, d, brew)
    local ms = span(d, 60000)
    local k = key(u)
    local old = active("colour", k)
    if old then
        old.until_ = math.max(old.until_, now() + ms)
        mark(u, old.colour, rem(old))
        return
    end
    local g, gk = F.group("colour", u, brew, ms)
    if not g.named then
        g.named, g.next_name = C.COLOURS[math.random(3)], now() + 8000
    end
    local st = begin("colour", u, ms, { gk = gk, colour = C.COLOURS[math.random(3)] })
    mark(u, st.colour, ms)
    st.on_end = function(x)
        unmark(x, st.colour)
    end
    tell_near(u, 30, u:GetName() .. " is tagged " .. st.colour .. ". The named colour is " .. g.named .. ".")
    watch(u, "colour", st, 1000, function(x)
        local cur = L.groups[gk]
        if cur and now() >= cur.next_name then
            cur.named, cur.next_name = C.COLOURS[math.random(3)], now() + 8000
            tell_near(x, 30, "The named colour is now " .. cur.named .. ".")
        end
    end)
end)

on("damage", { "colour" }, function(a, v, out, ak, vk)
    local st = active("colour", vk)
    local g = st and L.groups[st.gk]
    if g and g.named and g.named ~= st.colour then
        return 0
    end
end)

-- H37 High Ground Tag ---------------------------------------------------------------------------------
-- In a 15 yd area a hit from higher up (more than 1 yd) is stronger and from lower down weaker, by 4%
-- per yard times strength/5 (at most 50%).

AREA.high_ground = { law = true, tick = NOOP }

define("high_ground_tag", function(u, s, amt, d, brew)
    local a, fresh = F.area("high_ground", u, brew, 15, span(d, 120000), s, amt)
    if not a then
        return
    end
    mark(u, "high_ground", F.arem(a))
    if fresh then
        F.announce(a, u, "High Ground Tag: here the higher hits harder.")
    end
end)

on("damage", { "@high_ground" }, function(a, v, out, ak, vk)
    if ak == vk then
        return
    end
    local ar = F.area_at(v, "high_ground")
    if not ar or dist2(a, ar.x, ar.y) > ar.r * ar.r or has_flag(vk, "immunity") then
        return
    end
    local dz = a:GetZ() - v:GetZ()
    if math.abs(dz) <= 1 then
        return
    end
    local f = math.max(-0.5, math.min(0.5, dz * 0.04 * ar.s / 5))
    return out * (1 + f)
end)

-- H38 Thousand Dreamers --------------------------------------------------------------------------------
-- Every 2 s: two more strength (one tier) for every two friends within 30 yd who also dream.

define("thousand_dreamers", function(u, s, amt, d)
    local st, running = begin("dreamers", u, span(d), nil, true)
    mark(u, "dreamers", rem(st))
    if running then
        return
    end
    st.s = s
    st.on_end = function(x)
        x:RemoveAura(sid("rul_dreamers_power"))
        unmark(x, "dreamers")
    end
    watch(u, "dreamers", st, 2000, function(x)
        local me = key(x)
        local n = 0
        for k, o in pairs(S.dreamers) do
            if k ~= me and not o.closed and o.until_ >= now() then
                local v = fetch(x, o.guid)
                if v and not v:IsDead() and x:GetDistance(v) <= 30 and F.friendly(x, v) then
                    n = n + 1
                end
            end
        end
        local s2 = math.min(15, st.s + 2 * math.floor(n / 2))
        local v = math.floor(pct(s2, 3, 60))
        if v ~= st.v then
            st.v = v
            E.cast(x, "rul_dreamers_power", v, rem(st))
            mark(x, "dreamers", rem(st), 1 + math.floor(n / 2))
        end
    end)
end)

-- H39 Many Gods' Prayer ------------------------------------------------------------------------------
-- Each new school (player spells, creature spell hits) adds a blessing; the same school twice in a row
-- wipes them; five schools in a row burst (a heal, holy punishment on foes within 8 yd) and then
-- exhaust for 10 s.

function F.pray(u, st, mask)
    local sc = F.school_of(mask)
    if st.closed then
        return
    end
    if st.last == sc.name then
        st.last, st.seen, st.n = nil, {}, 0
        later(u, 1, function(x)
            x:RemoveAura(sid("rul_gods_blessing"))
            tell(x, "You prayed to " .. sc.label .. " twice: the gods turn away.")
        end)
        return
    end
    st.last = sc.name
    if st.seen[sc.name] then
        return
    end
    st.seen[sc.name] = true
    st.n = st.n + 1
    local n = st.n
    later(u, 1, function(x)
        if st.closed then
            return
        end
        if n >= 5 then
            st.seen, st.n, st.last = {}, 0, nil
            x:RemoveAura(sid("rul_gods_blessing"))
            F.heal(x, st.amt * 3)
            for _, f in ipairs(F.foes(x, 8)) do
                F.punish(f, "holy", st.amt * 2)
            end
            E.cast(x, "rul_gods_exhaust", -20, math.min(10000, rem(st)))
            tell(x, "Five gods answer at once - then leave you spent.")
        else
            E.cast(x, "rul_gods_blessing", math.min(50, n * pct(st.s, 1.5, 10)), rem(st))
        end
    end)
end

define("many_gods_prayer", function(u, s, amt, d)
    local st, running = begin("gods", u, span(d), nil, true)
    if running then
        return
    end
    st.s, st.amt, st.seen, st.n = s, amt, {}, 0
    st.on_end = function(x)
        x:RemoveAura(sid("rul_gods_blessing"))
    end
end)

on("cast", { "gods" }, function(p, id, mask, positive, selfcast, k)
    local st = active("gods", k)
    if st then
        F.pray(p, st, mask)
    end
end)

on("cspell", { "gods" }, function(c, target, mask, ck)
    local st = active("gods", ck)
    if st then
        F.pray(c, st, mask)
    end
end)

-- H40 First Attempt -----------------------------------------------------------------------------------
-- Players: a hit within 2.5 s of the first cast of an ability deals 1.5x; after a repeat, 10% less per
-- repeat (at least half), and a repeat may fizzle (5% per repeat, at most 30%). Creatures: the first
-- hit on each victim 1.5x, repeats weaker. Ward Certainty: the first try of each ability fails and
-- repeats grow stronger (at most 1.5x).

-- Called from the cast hook before anything else; returns true when it cancelled the cast.
function F.first_cast(p, spell, id, st)
    local n = st.used[id] or 0
    st.used[id] = n + 1
    st.cast = { n = n, t = now() }
    local fail
    if st.certain then
        fail = n == 0
    else
        fail = n >= 1 and math.random() < math.min(0.3, 0.05 * n)
    end
    if fail then
        spell:Cancel()
        tell(p, F.spell_name(id) .. (st.certain and " fails: a first try never lands." or " fizzles."))
        return true
    end
    return false
end

function F.attempt(u, d, certain)
    local st, running = begin("first_attempt", u, span(d), nil, true)
    st.certain = certain
    mark(u, "first_attempt", rem(st))
    if running then
        return
    end
    st.used, st.hits = {}, {}
end

define("first_attempt", function(u, s, amt, d)
    F.attempt(u, d, false)
end, function(u, s, amt, d)
    F.attempt(u, d, true)
end)

on("damage", { "first_attempt" }, function(a, v, out, ak, vk)
    local st = ak ~= vk and active("first_attempt", ak)
    if not st then
        return
    end
    local n
    if is_player(a) then
        local c = st.cast
        if not c or now() - c.t > 2500 then
            return
        end
        n = c.n
    else
        n = st.hits[vk] or 0
        st.hits[vk] = n + 1
    end
    if st.certain then
        return n == 0 and out * 0.5 or out * math.min(1.5, 1 + 0.1 * n)
    end
    return n == 0 and out * 1.5 or out * math.max(0.5, 1 - 0.1 * n)
end)

-- H41 Curiosity Feed --------------------------------------------------------------------------------
-- Every helpful timed aura the unit gains (at most one feeding per 2 s) gives a stack of power to each
-- unit hostile to it within 20 yd (up to 10 stacks, 20 s).

define("curiosity_feed", function(u, s, amt, d)
    local st, running = begin("curiosity", u, span(d), nil, true)
    mark(u, "curiosity", rem(st))
    if running then
        return
    end
    st.s = s
    st.on_end = function(x)
        unmark(x, "curiosity")
    end
end)

on("aura", { "curiosity" }, function(u, a, k, id, info)
    local st = active("curiosity", k)
    if not st or (id >= C.ALCH_LOW and id <= C.ALCH_HIGH) or not info:IsPositive() or info:IsPassive() then
        return
    end
    local md = a:GetMaxDuration()
    if not md or md <= 0 or now() - (st.fed or 0) < 2000 then
        return
    end
    st.fed = now()
    later(u, 1, function(x)
        if st.closed then
            return
        end
        local t = now()
        local ms = math.min(20000, rem(st))
        for _, f in ipairs(F.foes(x, 20)) do
            local fk = key(f)
            local c = L.curious[fk]
            if not c or t - c.t > 20000 then
                c = { n = 0 }
            end
            c.n, c.t = math.min(10, c.n + 1), t
            L.curious[fk] = c
            E.cast(f, "rul_curious_power", c.n * pct(st.s, 1, 6), ms)
        end
        tell(x, "Your enemies watch you closely and grow stronger.")
    end)
end)

-- H42 Progress Seal ----------------------------------------------------------------------------------
-- Helpful timed auras gained while sealed are removed at once; energy and runic power do not build.

define("progress_seal", function(u, s, amt, d)
    local st, running = begin("seal", u, span(d, 120000), nil, true)
    E.cast(u, "rul_seal", 0, rem(st))
    if running then
        return
    end
    st.on_end = function(x)
        x:RemoveAura(sid("rul_seal"))
    end
    tell(u, "A Progress Seal holds you: nothing new can take.")
end)

on("aura", { "seal" }, function(u, a, k, id, info)
    local st = active("seal", k)
    if not st or (id >= C.ALCH_LOW and id <= C.ALCH_HIGH) or not info:IsPositive() or info:IsPassive()
        or not F.strippable(u, info) then
        return
    end
    local md = a:GetMaxDuration()
    if not md or md <= 0 then
        return
    end
    later(u, 1, function(x)
        if not st.closed and x:HasAura(id) then
            x:RemoveAura(id)
            tell(x, "The seal refuses " .. F.spell_name(id) .. ".")
        end
    end)
end)

-- H43 Ink Glyph -----------------------------------------------------------------------------------------
-- Power until a melee swing lands on the unit (the swing hook marks the swing, the damage hook
-- confirms it hit).

define("ink_glyph", function(u, s, amt, d)
    local st, running = begin("glyph", u, span(d), nil, true)
    if st.broken then
        return
    end
    E.cast(u, "rul_glyph", pct(s, 5, 50), rem(st))
    if running then
        return
    end
    st.on_end = function(x)
        x:RemoveAura(sid("rul_glyph"))
    end
end)

on("damage", { "glyph" }, function(a, v, out, ak, vk)
    local st = active("glyph", vk)
    local sw = st and L.swing[ak]
    if st and not st.broken and sw and sw.vk == vk and now() - sw.t <= 1000 and out > 0 then
        L.swing[ak] = nil
        st.broken = true
        later(v, 1, function(x)
            x:RemoveAura(sid("rul_glyph"))
            tell(x, "A blade cuts your ink glyph.")
        end)
    end
end)

-- H44 Battle-Cry Key ------------------------------------------------------------------------------------
-- Dormant until the player says or yells its word (creatures yell it at once); then power for 60 s.

function F.cry_wake(x, st)
    if st.awake or st.closed then
        return
    end
    st.awake = true
    E.cast(x, "rul_cry_power", pct(st.s, 5, 50), 60000)
    F.stop("cry", x, st)
    tell(x, "The battle-cry wakes the brew: full power for a minute.")
end

define("battle_cry_key", function(u, s, amt, d)
    local st, running = begin("cry", u, span(d), nil, true)
    mark(u, "cry", rem(st))
    if running then
        return
    end
    st.s, st.word = s, C.WORDS[math.random(#C.WORDS)]
    st.on_end = function(x)
        unmark(x, "cry")
    end
    if is_player(u) then
        tell(u, "Shout " .. st.word .. " (say or yell) to wake the brew.")
    else
        later(u, 1, function(x)
            if not st.closed then
                x:SendUnitYell(st.word .. "!", 0)
                F.cry_wake(x, st)
            end
        end)
    end
end)

-- H45 Underdog Banner ----------------------------------------------------------------------------------
-- Every 2 s: the bearer and friends within 20 yd that fight get power by how much stronger their foe is
-- (level and health).

define("underdog_banner", function(u, s, amt, d)
    local st, running = begin("underdog", u, span(d), nil, true)
    if running then
        return
    end
    watch(u, "underdog", st, 2000, function(x)
        local list = F.friends(x, 20)
        table.insert(list, x)
        local ms = math.min(2500, rem(st))
        for _, a in ipairs(list) do
            local v = a:GetVictim()
            if v and not v:IsDead() then
                local score = (v:GetLevel() - a:GetLevel()) + 2 * (v:GetMaxHealth() / math.max(1, a:GetMaxHealth()) - 1)
                score = math.max(0, math.min(5, score))
                if score > 0 then
                    E.cast(a, "rul_underdog_power", math.min(50, pct(s, 1, 10) * (1 + score)), ms)
                end
            end
        end
    end)
end)

-- H46 Author's Note -----------------------------------------------------------------------------------
-- A 20 yd area: creatures of one type (the unit's, else the most common foe's) that it judges take
-- more damage from one school (the brewer's last non-physical spell, else a random one).

AREA.author = { period = 2000, tick = function(a, c)
    local ms = math.min(3000, F.arem(a))
    for _, v in ipairs(F.subjects(a, c)) do
        if is_creature(v) and v:GetCreatureType() == a.ctype and not has_flag(key(v), "canon") then
            E.cast(v, "rul_note_" .. a.school.name, pct(a.s, 5, 50), ms)
        end
    end
end }

define("authors_note", function(u, s, amt, d, brew)
    local a, fresh = F.area("author", u, brew, 20, span(d, 120000), s, amt)
    if not a then
        return
    end
    mark(u, "author", F.arem(a))
    if not fresh then
        return
    end
    if is_creature(u) then
        a.ctype = u:GetCreatureType()
    else
        local count, best, bn = {}, nil, 0
        for _, v in ipairs(F.foes(u, 20)) do
            if is_creature(v) then
                local ct = v:GetCreatureType()
                count[ct] = (count[ct] or 0) + 1
                if count[ct] > bn then
                    best, bn = ct, count[ct]
                end
            end
        end
        a.ctype = best or 7
    end
    local m = a.byk ~= "" and L.school[a.byk]
    local sc = m and F.school_of(m)
    if not sc or sc.bit == 1 then
        sc = C.SCHOOLS[math.random(2, 7)]
    end
    a.school = sc
    F.announce(a, u, "The Author's Note: all " .. (C.CTYPE[a.ctype] or "creatures") .. " here are weak to "
        .. sc.label .. ".")
end, function(u, s, amt, d)
    flag(u, "canon", span(d))
    for i = 2, 7 do
        u:RemoveAura(sid("rul_note_" .. C.SCHOOLS[i].name))
    end
end)

-- Hooks (registered once) -------------------------------------------------------------------------

-- PLAYER_EVENT_ON_SPELL_CAST (5): void hook (no return value used).
RegisterPlayerEvent(5, function(_, player, spell)
    if not player or not spell then
        return
    end
    local ok, err = pcall(F.on_cast, player, spell)
    if not ok then
        log("cast: " .. tostring(err))
    end
end)

-- ALL_CREATURE_EVENT_ON_MODIFY_SPELL_DAMAGE_TAKEN (11): observe only (nil keeps the damage).
RegisterAllCreatureEvent(11, function(_, creature, target, damage, info)
    if creature and target then
        local ok, err = pcall(F.on_creature_spell, creature, target, info)
        if not ok then
            log("creature spell: " .. tostring(err))
        end
    end
end)

-- Melee swings, before the hit roll (69 players, 10 creatures): observe only. Ink Glyph's swing mark;
-- Quiz Rule's physical school.
local function on_swing(_, attacker, target)
    if not attacker or not target then
        return
    end
    local ok, err = pcall(function()
        if next(S.glyph) and active("glyph", key(target)) then
            L.swing[key(attacker)] = { vk = key(target), t = now() }
        end
        if next(S.quiz) then
            F.quiz_hit(attacker, 1)
        end
    end)
    if not ok then
        log("swing: " .. tostring(err))
    end
end
RegisterPlayerEvent(69, on_swing) -- PLAYER_EVENT_ON_MODIFY_MELEE_DAMAGE
RegisterAllCreatureEvent(10, on_swing) -- ALL_CREATURE_EVENT_ON_MODIFY_MELEE_DAMAGE

-- PLAYER_EVENT_ON_CHAT (18): Sworn Motto's vow, Answer Missile's answer, Battle-Cry Key's word. The
-- hook's result defaults to "allow" (ALE OnChat: only an explicit false blocks); this never blocks or
-- changes a message and always returns true.
function F.on_chat(p, msg, kind)
    local k = key(p)
    local low = string.lower(msg)
    local mo = active("motto", k)
    if mo and not mo.vow then
        for vow, text in pairs(C.VOWS) do
            if low:find(vow, 1, true) then
                mo.vow = vow
                tell(p, "Your vow is sworn: " .. text .. ".")
                break
            end
        end
    end
    local mi = active("missile", k)
    if mi and not mi.answer then
        if low:find("flee", 1, true) then
            mi.answer = "flee"
        elseif low:find("fight", 1, true) then
            mi.answer = "fight"
        end
        if mi.answer then
            tell(p, "You answered " .. mi.answer .. ". Act by it.")
        end
    end
    local cr = active("cry", k)
    if cr and (kind == C.CHAT_SAY or kind == C.CHAT_YELL) and low:find(string.lower(cr.word), 1, true) then
        later(p, 1, function(x)
            F.cry_wake(x, cr)
        end)
    end
end

RegisterPlayerEvent(18, function(_, player, msg, kind)
    if player and type(msg) == "string" and (next(S.motto) or next(S.missile) or next(S.cry)) then
        local ok, err = pcall(F.on_chat, player, msg, kind)
        if not ok then
            log("chat: " .. tostring(err))
        end
    end
    return true
end)

-- PLAYER_EVENT_ON_TEXT_EMOTE (24): void. Commandments, Kappa's Dish (a bow spills), Food Honor.
function F.on_emote(p, te)
    local k = key(p)
    local a = F.any_area("commandments") and F.area_at(p, "commandments")
    if a and a.demand and C.EMOTE[a.demand] == te and not a.done[k] then
        a.done[k] = true
        tell(p, "The statues are satisfied.")
    end
    local kp = active("kappa", k)
    if kp and kp.full and te == C.EMOTE.bow then
        later(p, 1, function(x)
            F.kappa_spill(x, kp, "you bowed")
        end)
    end
    local fo = active("food", k)
    if fo and (te == C.EMOTE.bow or te == C.EMOTE.pray) then
        fo.honored = now()
        tell(p, "Your meal will be honored.")
    end
end

RegisterPlayerEvent(24, function(_, player, te)
    if player then
        local ok, err = pcall(F.on_emote, player, te)
        if not ok then
            log("emote: " .. tostring(err))
        end
    end
end)

-- PLAYER_EVENT_ON_KILL_CREATURE (7): Courtroom crimes, Scenario Clause and Penalty Quest kills.
RegisterPlayerEvent(7, function(_, killer, killed)
    if not killer or not killed then
        return
    end
    local ok, err = pcall(function()
        if F.peaceful(killer, killed) then
            F.crime(killer, "murdering a peaceful creature")
        end
        local a = F.any_area("scenario") and F.area_at(killer, "scenario")
        if a and a.task == "kill" and not a.done then
            a.done = true
        end
        local st = active("quest", key(killer))
        if st then
            F.quest_progress(killer, st, 1)
        end
    end)
    if not ok then
        log("kill: " .. tostring(err))
    end
end)

-- A player's death ends everything of this file on it (Lua state at once; this block's auras, which
-- death mostly removes anyway, are stripped at resurrection).
function F.clean_state(k)
    for _, t in pairs(S) do
        if t[k] then
            t[k].closed = true
            t[k] = nil
        end
    end
    L.locks[k], L.beats[k], L.hit_by[k] = nil, nil, nil
end

-- PLAYER_EVENT_ON_KILLED_BY_CREATURE (8): the creature's crime; the player's states end.
RegisterPlayerEvent(8, function(_, killer, killed)
    if killer and killed then
        L.crimes[key(killer)] = { what = "killing " .. killed:GetName(), t = now() }
        F.clean_state(key(killed))
    end
end)

-- PLAYER_EVENT_ON_KILL_PLAYER (6): the killed player's states end.
RegisterPlayerEvent(6, function(_, _, killed)
    if killed then
        F.clean_state(key(killed))
    end
end)

-- PLAYER_EVENT_ON_RESURRECT (36): whatever the death (falls, drowning, lava have no kill hook), the
-- player comes back free of this file's states, locks and auras.
RegisterPlayerEvent(36, function(_, player)
    if player then
        F.clean_state(key(player))
        later(player, 1, function(x)
            F.clean_player(x)
        end)
    end
end)

-- PLAYER_EVENT_ON_LOOT_ITEM (32, void: it can never block or change loot): a crime only for picking
-- pockets or robbing another's kill. Money (37) carries no source, so it is not watched at all.
RegisterPlayerEvent(32, function(_, player, _, _, src)
    if player and src then
        local ok, err = pcall(function()
            local what = F.loot_crime(player, src)
            if what then
                F.crime(player, what)
            end
        end)
        if not ok then
            log("loot: " .. tostring(err))
        end
    end
end)

-- Aura apply (64 players, 5 creatures): Three-Thought Limit, Food Honor, Unstained, Curiosity Feed,
-- Progress Seal. Observe only; removals run from a timer.
local AURA_IDS = { "three", "food", "unstained", "curiosity", "seal" }
local function on_aura_apply(_, unit, a)
    if not unit or not a or not any(AURA_IDS) then
        return
    end
    local ok, err = pcall(function()
        local id = a:GetAuraId()
        local info = GetSpellInfo(id)
        if info then
            run("aura", unit, a, key(unit), id, info)
        end
    end)
    if not ok then
        log("aura apply: " .. tostring(err))
    end
end
RegisterPlayerEvent(64, on_aura_apply) -- PLAYER_EVENT_ON_AURA_APPLY
RegisterAllCreatureEvent(5, on_aura_apply) -- ALL_CREATURE_EVENT_ON_AURA_APPLY

-- Aura remove (67 players, 8 creatures): Three-Thought Limit's count, Hex Mirror.
local UNAURA_IDS = { "three", "f_hex_mirror" }
local function on_aura_remove(_, unit, a, mode)
    if not unit or not a or not any(UNAURA_IDS) then
        return
    end
    local ok, err = pcall(function()
        run("unaura", unit, a, key(unit), a:GetAuraId(), mode)
    end)
    if not ok then
        log("aura remove: " .. tostring(err))
    end
end
RegisterPlayerEvent(67, on_aura_remove) -- PLAYER_EVENT_ON_AURA_REMOVE
RegisterAllCreatureEvent(8, on_aura_remove) -- ALL_CREATURE_EVENT_ON_AURA_REMOVE

-- A player's states and this block's auras go at logout and login (and for everyone online when the
-- script loads): nothing of this file survives a session.
function F.clean_player(p)
    local k = key(p)
    for name, t in pairs(S) do
        if t[k] then
            t[k].closed = true
            t[k] = nil
        end
    end
    L.locks[k], L.recent[k], L.beats[k], L.hit_by[k] = nil, nil, nil, nil
    for id = C.BASE, C.BASE + 99 do
        if p:HasAura(id) then
            p:RemoveAura(id)
        end
    end
end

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
        local ok, err = pcall(F.clean_player, player)
        if not ok then
            log("logout: " .. tostring(err))
        end
    end
end)

do
    local ok, err = pcall(function()
        for _, p in ipairs(GetPlayersInWorld() or {}) do
            F.clean_player(p)
        end
    end)
    if not ok then
        log("cleanup at load failed: " .. tostring(err))
    end
end

-- Janitor: drop expired state and old ledger entries every minute (Lua tables only, no objects).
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
        for _, ledger in ipairs({ L.acted, L.dealt, L.school, L.convicted }) do
            for k, at in pairs(ledger) do
                if type(at) ~= "number" or t - at > 600000 then
                    ledger[k] = nil
                end
            end
        end
        for _, ledger in ipairs({ L.hit_by, L.swing, L.curious, L.crimes }) do
            for k, rec in pairs(ledger) do
                if t - rec.t > 600000 then
                    ledger[k] = nil
                end
            end
        end
        for k, b in pairs(L.beats) do
            if t - b.last > 60000 then
                L.beats[k] = nil
            end
        end
        for k, lk in pairs(L.locks) do
            for id, till in pairs(lk) do
                if till < t then
                    lk[id] = nil
                end
            end
            if next(lk) == nil then
                L.locks[k] = nil
            end
        end
        for k, r in pairs(L.recent) do
            if not L.acted[k] then
                L.recent[k] = nil
            end
        end
        for i = #L.areas, 1, -1 do
            if L.areas[i].closed or L.areas[i].until_ < old then
                table.remove(L.areas, i)
            end
        end
        for gk, g in pairs(L.groups) do
            if g.until_ < old then
                L.groups[gk] = nil
            end
        end
    end)
    if not ok then
        log("janitor: " .. tostring(err))
    end
end, 60000, 0)

-- For other wave files: this file's ward flags ("immunity", "acquittal", "sealed_book", ...).
E.w4_rules = {
    has_flag = function(unit, name)
        return unit ~= nil and has_flag(key(unit), name)
    end,
}

do
    local n = 0
    for _, r in ipairs(ROWS) do
        if not SKIP[r.id] then
            n = n + 1
        end
    end
    log(string.format("loaded: %d effects of catalog section H, shapes %d-%d", n, C.BASE, C.BASE + 55 + #MARKS))
end
