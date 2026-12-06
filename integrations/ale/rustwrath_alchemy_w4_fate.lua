--[[
RustWrath alchemy, wave 4b: catalog section G, "Time and fate" (32 effects). ALE Lua, live: no core
rebuild, no restart.

Design: docs/architecture/alchemy-essence-mixing.md. Effects and verdicts:
.scratch/project-b/research/alchemy-effect-catalog.md and feasibility-F-K.md, section G: every GO
and SIMPLIFY row is built here (the SIMPLIFY rows as the feasibility review's buildable version).
Skipped: G13 Tarot Spread (GO+C, wave 9). Rewinds and snapbacks live in wave 3 motion (C20, C21).

What this file adds, through the effect engine's extension API (rustwrath_alchemy_effects.lua):
- one row per effect in RUSTWRATH_ALCHEMY_DATA.effects (ids are stable forever);
- each effect's behaviour (E.define) and its spell shapes (E.shape, fixed ids 858700-858799, this
  file's block: never reuse or renumber one);
- one damage rewrite (E.on_damage) and one heal rewrite (E.on_heal) that carry every damage and
  heal rule of the section;
- its own hooks for what the hubs do not cover, each registered once at load: aura apply/remove
  (the aura ledger), the periodic tick hook (damage AND heal-over-time ticks pass it: AC calls
  ModifyPeriodicDamageAurasTick for heal ticks too, SpellAuraEffects.cpp HandlePeriodicHealAurasTick),
  the melee swing hook (observe only), the player cast hook and the logout hook. None of them is a
  boolean hook; numeric hooks return nil to leave the amount alone.

Facts this file is built on (checked in the BridgeLab source):
- The melee swing hook (PLAYER 69 / ALL_CREATURE 10) runs inside Unit::CalculateMeleeDamage for
  every swing, BEFORE the hit roll; the damage hub runs for the swing only if it lands. A swing
  the hub never confirms missed, was dodged or parried, or did nothing (fully absorbed). This is
  how this file sees misses and dodges: there is no outcome hook without spell_proc rows.
- A critical strike is not visible either. "A crushing blow" here is a landed melee hit at least
  1.75 times the unit's running average hit (crits are 2x): a heuristic, melee only.
- Crit chance: SPELL_AURA_MOD_CRIT_PCT (290) moves melee, ranged and spell crit for players and
  creatures alike (Unit::GetUnitCriticalChance, HandleAuraModCritPct).
- ALE's range searches with a hostility argument use Unit::IsHostileTo: GetCreaturesInRange(r, 0,
  1, 1) and GetPlayersInRange(r, 1, 1) list only units hostile to the searcher (neutral NPCs,
  vendors, guards of your side, same-side players outside duels are left out). Every "foe" search
  in this file uses them; "allies" are same-side players and their pets, or same-faction creatures.
- ALE cannot list a unit's auras or read an aura's amount, and SpellInfo has no id or effect
  amounts: the ledger below records timed auras from the apply/remove hooks, and periodic tick
  sizes are cached by spell name from the tick hook.
- Lua DealDamage with no school deals raw damage through Unit::DealDamage (the damage hub fires
  again); Lua DealHeal goes through HealBySpell (the heal hub fires again). Re-entry from this
  file's own hits and heals is marked by F.emit.

Safety rules (from earlier reviews):
- Hostile-only searches; raw damage from a player never lands on a creature that is not hostile
  to it and not in combat, and same-side players never take raw damage from each other (it lands
  as the unit's own damage and stops at 1 health). Self-inflicted damage never kills a player.
- Every stun-like state (Timeless, Kept Sleeper, Encystment, the frozen foes of Stopped Clock,
  Clockwork's halt) is capped at a few seconds, cannot be refreshed while it runs, has a cooldown
  after it, and skips bosses. Every aura is cast with a positive duration (it expires on its own
  after a logout or a Lua reload); nothing is stored in the database.
- Nothing is taken from a player for good: no coin, item or buff is removed. The Collector's
  penalty is a timed debuff and a tenth of current power; Coincidence Road's coins are tiny and
  capped per hour; Coinflip Fate's extra durability loss is left out (it could not be undone).

Install: copy into the server's lua_scripts with the other alchemy files. It loads after
rustwrath_alchemy_effects.lua and rustwrath_alchemy_data.lua (alphabetical), before the engine's
setup event makes the shapes live.
]]

local E = RUSTWRATH_ALCHEMY_EFFECTS
local DATA = RUSTWRATH_ALCHEMY_DATA

local function log(text)
    PrintInfo("[alchemy w4 fate] " .. text)
end

if type(E) ~= "table" or type(E.define) ~= "function" or type(E.shape) ~= "function"
    or type(E.on_damage) ~= "function" or type(E.on_heal) ~= "function" or type(E.cast) ~= "function"
    or type(E.pct) ~= "function" or type(E.SHAPE_ID) ~= "table" then
    log("not loaded: the effect engine's extension API (rustwrath_alchemy_effects.lua) is missing")
    return
end
if type(DATA) ~= "table" or type(DATA.effects) ~= "table" then
    log("not loaded: RUSTWRATH_ALCHEMY_DATA.effects (rustwrath_alchemy_data.lua) is missing")
    return
end

local pct = E.pct

-- Everything this file keeps, in one table, so the file has few top-level locals.
local F = {
    S = {}, -- per-effect state: F.S[effect][guid key] = { gen, t0, ms, guid, ... }
    emit = 0, -- > 0 while this file deals its own damage or heal (re-entry guard)
    ledger = {}, -- guid key -> { n, [aura id] = time applied }: timed auras on the unit
    ticks = {}, -- "guid key:spell name" -> { amt, t, period, heal }: the last periodic tick
    pulse = {}, -- "guid key:spell name" -> { n, t }: Digitalis Pulse's tick counter
    swings = {}, -- attacker guid key -> the swing waiting for its outcome
    ema = {}, -- guid key -> { v, n, t }: the unit's running average landed melee hit
    last_cast = {}, -- player guid key -> { id, cost, ptype, t }: last spell with a power cost
    last_hit = {}, -- guid key -> { amt, t }: last damage taken
    frozen = {}, -- guid key -> { bank, t, ms, cap }: a foe held by a Stopped Clock
    cd = {}, -- "what:guid key" -> { t, ms }: cooldowns
    coins = {}, -- player guid key -> { n, t }: Coincidence Road's coins this hour
    gen3 = {}, -- "guid key:shape id" -> generation of a multi-amount shape's removal timer
    gen_seq = 0, -- every generation (states, gen3) comes from this one counter, never reset, so a
    -- timer left from an ended state or shape can never match a later one
    failed = {}, -- hook name -> true once its failure was logged
}

local C = {
    BASE = 858700,
    TRIGGER = 12999, -- World Invisible Trigger: never a target
    ALL = 127,
    SHAPE_LOW = 858000, SHAPE_HIGH = 859999, -- alchemy's own shapes: never held, ripened or stripped
    REMOVE_CANCEL = 2,
    STAND_SIT = 1,
    BEAST = 1,
    -- spell_dbc Attributes: SPELL_ATTR0_AURA_IS_DEBUFF (0x04000000) | SPELL_ATTR0_NO_AURA_CANCEL
    -- (0x80000000), as wave 2: the shells compute positivity from base points 0.
    DEBUFF = "(`Attributes` | 67108864 | 2147483648)",
    NOCANCEL = "(`Attributes` | 2147483648)",
    STATUE = 18372, -- Rough Stone Statue: Encystment's stone shell (TRANSFORM), checked at load
    GO = { wisp = 19538, bones = 177604 }, -- Small Wisp, Pile of Bones (type 5), checked at load
    -- Holiday game events (AzerothCore game_event ids): Midsummer, Winter Veil, Lunar Festival,
    -- Love is in the Air, Noblegarden, Children's Week, Harvest Festival, Hallow's End, Brewfest,
    -- Pilgrim's Bounty.
    HOLIDAYS = { 1, 2, 7, 8, 9, 10, 11, 12, 24, 26 },
    -- Attack, Auto Shot, Shoot (wand), Shoot: known spells but not acts (as wave 4a's NOT_ABILITY)
    NOT_ABILITY = { [6603] = true, [75] = true, [5019] = true, [3018] = true },
}

-- Effect rows ------------------------------------------------------------------------------------
-- Texts travel over the addon protocol: no ':' '|' ';' or TAB, and no commas.

local ROWS = {
    { id = "time_fault", anchor = "time", name = "Time Fault",
        effect = "Time runs backward on you - damage over time heals and healing over time hurts",
        ward = "Straight Time - periodic effects you cast or carry cannot be inverted", harmful = false },
    { id = "timeless", anchor = "time", name = "Timeless",
        effect = "Frozen in time - stunned while your effects hold their time and their ticks pause (a heavy hit wakes you)",
        ward = "Kept Sleeper - you sleep unharmed and wake with everything intact (cancel to wake)", harmful = true },
    { id = "ripening", anchor = "time", name = "Ripening",
        effect = "Every effect on you ages at once - damage and healing over time land in one go and short effects end",
        harmful = false },
    { id = "encystment", anchor = "time", name = "Encystment",
        effect = "Sealed in a stone shell - you cannot act or be harmed and your effects hold their time",
        ward = "Unsealing - immune to stuns and banishes and to being sealed or stopped", harmful = true },
    { id = "unchanging", anchor = "time", name = "Unchanging",
        effect = "Nothing about you changes - no damage or healing lands and no new effects stick but you cannot strike or cast - until your keeper falls",
        harmful = false },
    { id = "stopped_clock", anchor = "time", name = "Stopped Clock",
        effect = "Time stops for every foe around you - blows struck on them wait until it restarts", harmful = false },
    { id = "digitalis_pulse", anchor = "time", name = "Digitalis Pulse",
        effect = "Every periodic effect on you ticks half as often for double the amount", harmful = false },
    { id = "dawdle", anchor = "time", name = "Dawdle",
        effect = "You act late - slower casts and swings and sudden stalls after you act", harmful = true },
    { id = "clockwork_limit", anchor = "time", name = "Clockwork Limit",
        effect = "Every twelfth ability cast near you halts the fight for a moment and your foes grow stronger",
        harmful = true },
    { id = "overtime", anchor = "time", name = "Overtime",
        effect = "Weak at first - grows to full damage and healing after a minute of fighting or at once by night",
        harmful = false },
    { id = "planetary_hour", anchor = "time", name = "Planetary Hour",
        effect = "The planet ruling the hour grants its gift - stronger on its own day and on holidays", harmful = false },
    { id = "paradox_unmake", anchor = "time", name = "Paradox Unmake",
        effect = "Your last action is undone at even odds - your last spell refunded and ready or your last wound healed",
        ward = "Kind Undo - only your last wound is undone", harmful = false },
    { id = "riddle_prophecy", anchor = "chaos", name = "Riddle Prophecy",
        effect = "A riddle foretells your next minute - heed it to be rewarded", harmful = false },
    { id = "envious_eye", anchor = "chaos", name = "Envious Eye",
        effect = "Every stroke of fortune - a crushing blow or a kill or a new blessing - stings you",
        ward = "Nazar - the next harmful effect aimed at you shatters the charm instead", harmful = true },
    { id = "coincidence_road", anchor = "chaos", name = "Coincidence Road",
        effect = "Small lucky accidents happen around you - foes stumble and fumble spells and coins turn up",
        ward = "Coincidence-Proof - critical strikes against you are rarer", harmful = false },
    { id = "pursuers_calamity", anchor = "chaos", name = "Pursuer's Calamity",
        effect = "Foes who chase or strike you suffer mishaps - trips and falling debris and veering aim",
        ward = "Chaser's Curse - the target suffers mishaps whenever it closes in on its prey", harmful = false },
    { id = "invited_ruin", anchor = "chaos", name = "Invited Ruin",
        effect = "Enemies who swing at you and miss hurt themselves", harmful = false },
    { id = "collateral_luck", anchor = "chaos", name = "Collateral Luck",
        effect = "Blows aimed at you sometimes land on a nearby friend instead",
        ward = "Bad Company Charm - you are never the friend who pays", harmful = false },
    { id = "luck_thief", anchor = "chaos", name = "Luck Thief",
        effect = "Your critical strikes and dodges are stolen by the brewer",
        ward = "Lucky Charm - your luck cannot be stolen or soured", harmful = true },
    { id = "coinflip_fate", anchor = "chaos", name = "Coinflip Fate",
        effect = "Fortune turns against you - fewer critical strikes and dodges and foes crit you more",
        ward = "Lucky Star - fortune favours you instead", harmful = true },
    { id = "coin_fate", anchor = "chaos", name = "Coin Fate",
        effect = "Every attack by or against you tends to crit or miss",
        ward = "Own Coin - only your own attacks are coinflips", harmful = false },
    { id = "probability_lean", anchor = "chaos", name = "Probability Lean",
        effect = "Chance leans your way with more critical strikes and dodges - but foes crit you more too",
        harmful = false },
    { id = "fixed_outcome", anchor = "chaos", name = "Fixed Outcome",
        effect = "Your damage and healing are fixed high but can never crit", harmful = false },
    { id = "possible_blade", anchor = "chaos", name = "Possible Blade",
        effect = "Each melee hit also lands its other outcomes as weaker echoes",
        ward = "Collapsed Odds - attacks against you cannot crit", harmful = false },
    { id = "inevitable", anchor = "chaos", name = "Inevitable",
        effect = "Whatever last happened in your melee - a miss or a dodge or a crushing blow - happens again",
        harmful = false },
    { id = "banked_miracles", anchor = "chaos", name = "Banked Miracles",
        effect = "Dodges and crushing blows are banked - three of them cash out to survive a killing blow",
        harmful = false },
    { id = "slot_weapon", anchor = "chaos", name = "Slot Weapon",
        effect = "Your hits spin a slot machine - one of nine bonuses until used or a jackpot of undying regeneration",
        harmful = false },
    { id = "the_collector", anchor = "chaos", name = "The Collector",
        effect = "You are bound to a wager - lose it and a collector spirit takes its due",
        ward = "House Edge - ties and draws on your wagers count as wins", harmful = true },
    { id = "probability_debt", anchor = "chaos", name = "Probability Debt",
        effect = "Great power - but every action adds debt and crossing the limit fires a random backlash",
        harmful = false },
    { id = "visitation_curse", anchor = "chaos", name = "Visitation Curse",
        effect = "The longer you stay in one place the more hazards fall around you and your companions",
        harmful = true },
    { id = "corpse_candle", anchor = "light", name = "Corpse Candle",
        effect = "A ghost light marks a spot - reach it before the effect ends and you take huge damage",
        ward = "Lit the Way - reaching your own candle fully heals you", harmful = true },
    { id = "true_named", anchor = "chaos", name = "True-Named",
        effect = "The brewer knows your true name - its attacks on you cannot miss until you land a crushing blow on it",
        ward = "Use-Name - you cannot be named and attacks miss you more often", harmful = true },
}

F.added = {}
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
    if F.added[id] then
        E.define(id, apply, ward)
    end
end

-- What exists in this world database: the statue for Encystment's shell, the helper visuals.
do
    local ok, err = pcall(function()
        local q = WorldDBQuery("SELECT entry FROM creature_template WHERE entry = " .. C.STATUE)
        if not q then
            C.STATUE = nil
            log("creature " .. 18372 .. " is missing: Encystment's shell keeps the unit's own look")
        end
        local ids, found = {}, {}
        for _, e in pairs(C.GO) do
            table.insert(ids, e)
        end
        q = WorldDBQuery("SELECT entry FROM gameobject_template WHERE entry IN (" .. table.concat(ids, ",") .. ")")
        if q then
            repeat
                found[q:GetUInt32(0)] = true
            until not q:NextRow()
        end
        for name, e in pairs(C.GO) do
            if not found[e] then
                C.GO[name] = nil
                log("gameobject " .. e .. " (" .. name .. ") is missing: that visual is skipped")
            end
        end
    end)
    if not ok then
        log("world database check failed: " .. tostring(err))
    end
end

-- Shapes: 858700-858799 ---------------------------------------------------------------------------
-- Every shape is cast by the unit on itself (E.cast, or F.put3 for shapes with three amounts).

local function shape(n, k, aura, misc, name, icon, harmful, set)
    local cols = { Attributes = harmful and C.DEBUFF or C.NOCANCEL }
    for col, v in pairs(set or {}) do
        cols[col] = v
    end
    E.shape({ id = C.BASE + n, key = k, aura = aura, misc = misc, set = cols, display = { name, icon } })
end

-- Effect `i` (2 or 3) of a shape as another aura with fixed base points (a cast may override).
local function more(set, i, aura, misc, bp)
    set["Effect_" .. i] = "6"
    set["EffectAura_" .. i] = tostring(aura)
    set["EffectMiscValue_" .. i] = tostring(misc or 0)
    set["ImplicitTargetA_" .. i] = "1"
    set["ImplicitTargetB_" .. i] = "0"
    set["EffectBasePoints_" .. i] = tostring(bp or 0)
    set["EffectDieSides_" .. i] = "0"
    set["EffectAuraPeriod_" .. i] = "0"
    set["EffectRadiusIndex_" .. i] = "0"
    set["EffectTriggerSpell_" .. i] = "0"
    return set
end

-- A dummy aura (4) that shows a state. `cancel` lets the player right-click it away.
local function marker(n, k, name, icon, harmful, cancel)
    local set = { EffectAuraPeriod_1 = "0" }
    if cancel then
        set.Attributes = "`Attributes`"
    end
    shape(n, k, 4, 0, name, icon, harmful, set)
end

local STUN = { Mechanic = "12" }
marker(0, "w4f_mk_fault", "Time Fault", "Spell_Holy_BorrowedTime", false)
marker(1, "w4f_mk_straight", "Straight Time", "INV_Misc_PocketWatch_01", false)
shape(2, "w4f_freeze", 12, 0, "Timeless", "Spell_Nature_TimeStop", true, STUN)
shape(3, "w4f_sleep", 12, 0, "Kept Sleeper", "Spell_Nature_Sleep", true, { Mechanic = "10" })
marker(4, "w4f_mk_sleeper", "Kept Sleeper", "Spell_Nature_Sleep", false, true)
shape(5, "w4f_kept_safe", 39, C.ALL, "Kept Safe", "Spell_Holy_PowerWordShield", false)
-- Stone shell: stun, immune to every school, unattackable (MOD_UNATTACKABLE 93).
shape(6, "w4f_cyst", 12, 0, "Encysted", "Spell_Nature_StoneSkinTotem", true,
    more(more({ Mechanic = "12" }, 2, 39, C.ALL, 0), 3, 93, 0, 0))
if C.STATUE then
    shape(7, "w4f_cyst_stone", 56, C.STATUE, "Encysted", "Spell_Nature_StoneSkinTotem", true)
end
-- MECHANIC_IMMUNITY banish (18) and stun (12).
shape(8, "w4f_unsealing", 77, 18, "Unsealing", "Spell_Holy_Restoration", false, more({}, 2, 77, 12, 0))
-- Immune to every school, healing taken -100%, and pacified and silenced (MOD_PACIFY_SILENCE 60):
-- an immune unit must never be free to strike or cast.
shape(9, "w4f_unchanging", 39, C.ALL, "Unchanging", "Spell_Holy_SealOfWisdom", false,
    more(more({}, 2, 118, 0, -100), 3, 60, 0, 0))
shape(10, "w4f_frozen", 12, 0, "Stopped in Time", "Spell_Nature_TimeStop", true, STUN)
marker(11, "w4f_mk_clock", "Stopped Clock", "INV_Misc_PocketWatch_01", false)
marker(12, "w4f_mk_digitalis", "Digitalis Pulse", "Spell_Nature_Rejuvenation", false)
-- Cast speed (65) and attack speed (192), both negative.
shape(13, "w4f_dawdle", 65, 0, "Dawdle", "Spell_Nature_Slow", true, more({}, 2, 192, 0, 0))
shape(14, "w4f_stall", 60, 0, "Dawdling", "Spell_Nature_Sleep", true)
marker(15, "w4f_mk_clockwork", "Clockwork Limit", "INV_Misc_PocketWatch_01", true)
shape(16, "w4f_halt", 12, 0, "Clockwork Halt", "Spell_Frost_Stun", true, STUN)
shape(17, "w4f_clock_wrath", 79, C.ALL, "Clockwork Wrath", "Spell_Shadow_UnholyFrenzy", false)
shape(18, "w4f_overtime", 79, C.ALL, "Overtime", "Spell_Holy_BorrowedTime", false, more({}, 2, 136, 0, 0))
shape(19, "w4f_sun", 79, C.ALL, "Hour of the Sun", "Spell_Holy_HolySmite", false)
shape(20, "w4f_moon", 118, 0, "Hour of the Moon", "Spell_Nature_Starfall", false)
shape(21, "w4f_mars", 290, 0, "Hour of Mars", "Spell_Shadow_UnholyFrenzy", false)
shape(22, "w4f_venus", 136, 0, "Hour of Venus", "Spell_Holy_SealOfMercy", false)
shape(23, "w4f_mercury", 65, 0, "Hour of Mercury", "Spell_Nature_Lightning", false, more({}, 2, 192, 0, 0))
shape(24, "w4f_jupiter", 133, 0, "Hour of Jupiter", "Spell_Nature_Strength", false)
shape(25, "w4f_saturn", 22, 1, "Hour of Saturn", "Spell_Nature_StoneSkinTotem", false)
marker(26, "w4f_mk_riddle", "Riddle Prophecy", "INV_Misc_Book_09", false)
shape(27, "w4f_riddle_boon", 79, C.ALL, "Prophecy Fulfilled", "Spell_Holy_MindVision", false, more({}, 2, 136, 0, 0))
marker(28, "w4f_mk_envious", "Envious Eye", "Spell_Shadow_CurseOfTounges", true)
marker(29, "w4f_mk_nazar", "Nazar", "INV_Misc_Gem_Pearl_04", false)
marker(30, "w4f_mk_coincidence", "Coincidence Road", "Spell_Holy_SurgeOfLight", false)
shape(31, "w4f_coin_proof", 197, 0, "Coincidence-Proof", "Spell_Holy_Restoration", false)
shape(32, "w4f_trip", 12, 0, "Stumbled", "Spell_Frost_Stun", true, STUN)
marker(33, "w4f_mk_pursuer", "Pursuer's Calamity", "Ability_Hunter_SniperShot", false)
marker(34, "w4f_mk_chaser", "Chaser's Curse", "Spell_Shadow_CurseOfTounges", true)
-- Melee/ranged hit (54) and spell hit (55), both negative.
shape(35, "w4f_veer", 54, 0, "Veering", "Spell_Shadow_GatherShadows", true, more({}, 2, 55, 0, 0))
marker(36, "w4f_mk_ruin", "Invited Ruin", "Spell_Shadow_DeathScream", false)
marker(37, "w4f_mk_collateral", "Collateral Luck", "Spell_Shadow_LifeDrain", false)
marker(38, "w4f_mk_badcompany", "Bad Company Charm", "INV_Jewelry_Ring_03", false)
-- Crit (290) and dodge (49).
shape(39, "w4f_thief_down", 290, 0, "Luck Stolen", "Spell_Shadow_GatherShadows", true, more({}, 2, 49, 0, 0))
shape(40, "w4f_thief_up", 290, 0, "Stolen Luck", "Spell_Holy_SurgeOfLight", false, more({}, 2, 49, 0, 0))
marker(41, "w4f_mk_charm", "Lucky Charm", "INV_Jewelry_Ring_03", false)
-- Crit (290), dodge (49) and the crit chance of attacks against the unit (197).
shape(42, "w4f_coinflip", 290, 0, "Coinflip Fate", "Spell_Shadow_CurseOfTounges", true,
    more(more({}, 2, 49, 0, 0), 3, 197, 0, 0))
shape(43, "w4f_luckystar", 290, 0, "Lucky Star", "Spell_Nature_Starfall", false,
    more(more({}, 2, 49, 0, 0), 3, 197, 0, 0))
-- Own hit (54, 55) -50 and crit (290) +100; attacks against the unit: hit (184, 186) -50, crit
-- (197) +100.
shape(44, "w4f_coinfate", 54, 0, "Coin Fate", "INV_Misc_PocketWatch_01", false,
    more(more({ EffectBasePoints_1 = "-50", EffectDieSides_1 = "0" }, 2, 55, 0, -50), 3, 290, 0, 100))
shape(45, "w4f_coinfate_taken", 184, 0, "Coin Fate", "INV_Misc_PocketWatch_01", false,
    more(more({ EffectBasePoints_1 = "-50", EffectDieSides_1 = "0" }, 2, 186, 0, -50), 3, 197, 0, 100))
shape(46, "w4f_lean", 290, 0, "Probability Lean", "Spell_Holy_SurgeOfLight", false,
    more(more({}, 2, 49, 0, 0), 3, 197, 0, 0))
-- Never crits (290 -100); damage done (79) and healing done (136) up.
shape(47, "w4f_fixed", 290, 0, "Fixed Outcome", "Spell_Holy_SealOfWisdom", false,
    more(more({}, 2, 79, C.ALL, 0), 3, 136, 0, 0))
marker(48, "w4f_mk_blade", "Possible Blade", "Spell_Shadow_UnholyFrenzy", false)
shape(49, "w4f_collapsed", 197, 0, "Collapsed Odds", "Spell_Holy_Restoration", false)
shape(50, "w4f_inev_crit", 290, 0, "Inevitable Blow", "Spell_Shadow_UnholyFrenzy", false)
shape(51, "w4f_inev_miss", 54, 0, "Inevitable Miss", "Spell_Shadow_GatherShadows", true, more({}, 2, 55, 0, -100))
shape(52, "w4f_inev_dodge", 49, 0, "Inevitable Dodge", "Ability_Rogue_Sprint", false)
marker(53, "w4f_mk_inevitable", "Inevitable", "Spell_Shadow_DeathScream", false)
marker(54, "w4f_mk_banked", "Banked Miracles", "Spell_Holy_GuardianSpirit", false)
marker(55, "w4f_mk_slot", "Slot Weapon", "INV_Misc_Gem_Pearl_04", false)
shape(56, "w4f_slot_haste", 192, 0, "Lemons", "Spell_Nature_Lightning", false)
shape(57, "w4f_slot_speed", 31, 0, "Plums", "Ability_Rogue_Sprint", false)
shape(58, "w4f_slot_shield", 69, C.ALL, "Bars", "Spell_Holy_PowerWordShield", false)
marker(59, "w4f_jackpot", "Jackpot", "Spell_Holy_SurgeOfLight", false)
marker(60, "w4f_mk_collector", "The Collector", "INV_Misc_Bone_HumanSkull_01", true)
shape(61, "w4f_collected", 79, C.ALL, "Collected", "Spell_Shadow_LifeDrain", true)
shape(62, "w4f_wager_won", 79, C.ALL, "Wager Won", "Spell_Holy_SurgeOfLight", false)
shape(63, "w4f_debt_power", 79, C.ALL, "Borrowed Odds", "Spell_Holy_PowerInfusion", false, more({}, 2, 136, 0, 0))
marker(64, "w4f_mk_debt", "Probability Debt", "Spell_Shadow_DeathPact", false)
marker(65, "w4f_mk_visitation", "Visitation Curse", "Spell_Shadow_DeathScream", true)
marker(66, "w4f_mk_candle", "Corpse Candle", "Spell_Shadow_GatherShadows", true)
marker(67, "w4f_mk_litway", "Lit the Way", "Spell_Holy_SurgeOfLight", false)
marker(68, "w4f_mk_named", "True-Named", "Spell_Shadow_CurseOfTounges", true)
-- Melee and spell hit +100 (cannot miss) and MOD_IGNORE_TARGET_RESIST (269) all schools +100.
shape(69, "w4f_name_edge", 54, 0, "True Name", "Spell_Holy_MindVision", false,
    more(more({}, 2, 55, 0, 100), 3, 269, C.ALL, 100))
-- Attacks against the unit: melee, ranged and spell hit (184, 185, 186) down.
shape(70, "w4f_usename", 184, 0, "Use-Name", "Spell_Holy_Restoration", false,
    more(more({}, 2, 185, 0, 0), 3, 186, 0, 0))

-- Helpers -----------------------------------------------------------------------------------------

local function key(u)
    return tostring(u:GetGUID())
end

local function now()
    return GetCurrTime()
end

local function age(t)
    return GetTimeDiff(t)
end

local function is_player(u)
    return u:GetTypeId() == 4
end

local function is_creature(u)
    return u:GetTypeId() == 3
end

-- An active state of an effect on a unit (by guid key), or nil.
local function state(eff, k)
    local t = F.S[eff]
    local s = t and t[k]
    if s and age(s.t0) < s.ms then
        return s
    end
end

local function left(s)
    return math.max(0, s.ms - age(s.t0))
end

-- Ends a state now. `u` is the unit when it is at hand (then its marker goes and on_end runs).
local function finish(eff, k, u, why)
    local t = F.S[eff]
    local s = t and t[k]
    if not s then
        return
    end
    t[k] = nil
    if not u then
        return
    end
    if s.marker and E.SHAPE_ID[s.marker] then
        u:RemoveAura(E.SHAPE_ID[s.marker])
    end
    if s.on_end then
        local ok, err = pcall(s.on_end, u, s, why or "end")
        if not ok then
            log(eff .. ": ending failed: " .. tostring(err))
        end
    end
end

-- A shape for `ms` (always positive: an aura cast with no duration would never end).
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

-- A shape with up to three amounts (one per effect; nil keeps the row's base points).
function F.put3(u, k, a0, a1, a2, ms)
    local id = E.SHAPE_ID[k]
    if not u or not id or not ms or ms < 1 or u:IsDead() or not GetSpellInfo(id) then
        return false
    end
    ms = math.floor(ms)
    local function r(v)
        if v == nil then
            return nil
        end
        return math.floor(v + 0.5)
    end
    u:RemoveAura(id)
    u:CastCustomSpell(u, id, true, r(a0), r(a1), r(a2))
    if E.look then
        E.look(u, k, ms) -- the engine's automatic looks (this cast does not pass E.cast)
    end
    local aura = u:GetAura(id)
    if aura then
        aura:SetMaxDuration(ms)
        aura:SetDuration(ms)
    end
    local gk = key(u) .. ":" .. id
    F.gen_seq = F.gen_seq + 1
    F.gen3[gk] = F.gen_seq
    local gen = F.gen3[gk]
    u:RegisterEvent(function(_, _, _, x)
        if F.gen3[gk] == gen then
            F.gen3[gk] = nil
            x:RemoveAura(id)
        end
    end, ms, 1)
    return true
end

-- Starts (or refreshes) a state for `ms`; the marker aura shows it. Returns the state and whether
-- it was already running (a refresh keeps its fields).
local function begin(eff, u, ms, mark, amount)
    F.S[eff] = F.S[eff] or {}
    local k = key(u)
    local old = F.S[eff][k]
    local running = old and age(old.t0) < old.ms
    local s = running and old or {}
    F.gen_seq = F.gen_seq + 1
    s.gen = F.gen_seq
    s.t0, s.ms, s.guid, s.marker = now(), math.max(1, math.floor(ms)), u:GetGUID(), mark
    F.S[eff][k] = s
    if mark then
        put(u, mark, amount or 0, s.ms)
    end
    local gen = s.gen
    u:RegisterEvent(function(_, _, _, obj)
        local cur = F.S[eff] and F.S[eff][k]
        if cur and cur.gen == gen then
            finish(eff, k, obj, "end")
        end
    end, s.ms, 1)
    return s, running
end

-- Runs fn(unit, state) every `period` ms while the state lasts; fn returning false stops it. A
-- dead unit ends the state.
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

-- Runs fn(unit) once, `ms` later, from the unit's own update (outside any hook).
local function later(u, ms, fn)
    u:RegisterEvent(function(_, _, _, obj)
        local ok, err = pcall(fn, obj)
        if not ok then
            log("deferred step failed: " .. tostring(err))
        end
    end, math.max(1, math.floor(ms)), 1)
end

-- A unit or object again from its GUID: players anywhere, others on `near`'s map.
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
    if u and is_player(u) then
        u:SendBroadcastMessage("|cffb07cff[Alchemy]|r " .. text)
    end
end

function F.boss(u)
    return is_creature(u) and (u:IsWorldBoss() or u:IsDungeonBoss())
end

-- A cooldown: true while it runs; otherwise it starts now and the answer is false.
function F.cooling(u, what, ms)
    local ck = what .. ":" .. key(u)
    local c = F.cd[ck]
    if c and age(c.t) < c.ms then
        return true
    end
    F.cd[ck] = { t = now(), ms = ms }
    return false
end

function F.show(u, k, n)
    local id = E.SHAPE_ID[k]
    local a = id and u:GetAura(id)
    if a then
        a:SetStackAmount(math.max(1, math.min(255, math.floor(n))))
    end
end

function F.night()
    local h = os.date("*t").hour
    return h >= 20 or h < 6
end

-- Ground height at x, y near the unit's own height.
function F.ground(u, x, y)
    local map = u:GetMap()
    local z = map and map:GetHeight(x, y, u:GetPhaseMask())
    if z and math.abs(z - u:GetZ()) < 10 then
        return z + 0.1
    end
    return u:GetZ()
end

function F.spot(u, rmin, rmax)
    local a = math.random() * 2 * math.pi
    local r = rmin + math.random() * (rmax - rmin)
    local x, y = u:GetX() + r * math.cos(a), u:GetY() + r * math.sin(a)
    return x, y, F.ground(u, x, y)
end

-- The applier recorded on the brew (rustwrath_alchemy.lua stamps the user), unless it is the unit.
function F.applier(u, brew)
    local by = brew and (brew.by or brew.brewer)
    if by and tostring(by) ~= key(u) then
        return by
    end
end

-- Units hostile to `u` (Unit::IsHostileTo), alive, no helper anchors.
function F.foes(u, r)
    local out = {}
    for _, v in ipairs(u:GetCreaturesInRange(r, 0, 1, 1) or {}) do
        if v:GetEntry() ~= C.TRIGGER and not v:IsTrigger() and not v:IsDead() then
            table.insert(out, v)
        end
    end
    for _, v in ipairs(u:GetPlayersInRange(r, 1, 1) or {}) do
        if not v:IsDead() then
            table.insert(out, v)
        end
    end
    return out
end

-- `u`'s own side: same-side players and the player's pets and guardians; for a creature, living
-- creatures of its faction. Never neutral NPCs.
function F.allies(u, r)
    local out, me = {}, key(u)
    if is_player(u) then
        for _, p in ipairs(u:GetPlayersInRange(r, 2, 1) or {}) do
            if key(p) ~= me and p:IsAlliance() == u:IsAlliance() then
                table.insert(out, p)
            end
        end
        for _, c in ipairs(u:GetCreaturesInRange(r, 0, 2, 1) or {}) do
            local owner = c:GetOwnerGUID()
            if owner and tostring(owner) == me then
                table.insert(out, c)
            end
        end
    else
        for _, c in ipairs(u:GetCreaturesInRange(r, 0, 2, 1) or {}) do
            if key(c) ~= me and c:GetFaction() == u:GetFaction() and c:GetEntry() ~= C.TRIGGER and not c:IsTrigger() then
                table.insert(out, c)
            end
        end
    end
    return out
end

-- Whether `a` sees `b` as hostile (its own hostile search, so the core's rules decide).
function F.hostile_to(a, b)
    if not a or not b or a:GetMapId() ~= b:GetMapId() then
        return false
    end
    local d = a:GetDistance(b)
    if d > 80 then
        return false
    end
    local list
    if is_player(b) then
        list = a:GetPlayersInRange(d + 2, 1, 0)
    else
        list = a:GetCreaturesInRange(d + 2, b:GetEntry(), 1, 0)
    end
    local bk = key(b)
    for _, v in ipairs(list or {}) do
        if key(v) == bk then
            return true
        end
    end
    return false
end

-- Whether `a` sees `b` as friendly (its own friendly search, so the core's rules decide).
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

-- A creature a player's raw damage must leave alone: friendly to the player (guards, escorts,
-- pets of its side, even while they fight), or neither hostile nor fighting (neutral NPCs).
function F.protected(c, p)
    if F.friendly_to(p, c) then
        return true
    end
    return not c:IsInCombat() and not F.hostile_to(p, c)
end

-- A creature a player controls (pet, guardian): its self-inflicted damage never kills it either.
function F.player_owned(u)
    if not is_creature(u) then
        return false
    end
    local og = u:GetOwnerGUID()
    return og ~= nil and og ~= 0 and GetPlayerByGUID(og) ~= nil
end

-- Protective wards and immunities (Kept Sleeper, Unsealing, Unchanging) are for the drinker and
-- the brewer's own side only: a splash never makes a foe or a neutral NPC immune. True when the
-- brew is the unit's own (drunk, rubbed) or the brewer sees the unit as friendly.
function F.ally_only(u, brew)
    local by = F.applier(u, brew)
    if not by then
        return true
    end
    local b = find(by, u)
    return b ~= nil and F.friendly_to(b, u)
end

-- Raw damage (no school) to `u`, from `from` when it may hit `u` (credit and threat), else as the
-- unit's own damage, which never kills a player or a player's pet. `nolethal` caps it at 1 health
-- for every unit (Time Fault's inverted heals). Returns the amount dealt.
function F.hurt(u, amount, from, nolethal)
    amount = math.floor((amount or 0) + 0.5)
    if not u or amount < 1 or u:IsDead() then
        return 0
    end
    if from and (from:IsDead() or key(from) == key(u) or from:GetMapId() ~= u:GetMapId()) then
        from = nil
    end
    if from and is_player(from) then
        if is_player(u) then
            if from:IsAlliance() == u:IsAlliance() then
                from = nil -- same side: never a raw kill by a friend
            end
        elseif F.protected(u, from) then
            return 0
        end
    end
    if nolethal or (not from and (is_player(u) or F.player_owned(u))) then
        amount = math.min(amount, u:GetHealth() - 1)
        if amount < 1 then
            return 0
        end
    end
    local src = from or u
    F.emit = F.emit + 1
    local ok, err = pcall(src.DealDamage, src, u, amount, false)
    F.emit = F.emit - 1
    if not ok then
        log("damage failed: " .. tostring(err))
        return 0
    end
    return amount
end

-- A heal through HealBySpell, marked as this file's own.
function F.heal(u, amount)
    amount = math.floor((amount or 0) + 0.5)
    if not u or amount < 1 or u:IsDead() then
        return
    end
    local id = E.SHAPE_ID.heal
    if not id or not GetSpellInfo(id) then
        id = 2050 -- Lesser Heal: only names the heal in the combat log
    end
    F.emit = F.emit + 1
    local ok, err = pcall(u.DealHeal, u, u, id, amount)
    F.emit = F.emit - 1
    if not ok then
        log("heal failed: " .. tostring(err))
    end
end

-- Unsealing (Encystment's ward): this file's stasis and stuns skip the unit.
function F.sealed(u)
    return state("unsealed", key(u)) ~= nil
end

-- Nazar (Envious Eye's ward): the next harmful effect of this file shatters the charm instead.
function F.nazar(u)
    local k = key(u)
    if state("nazar", k) then
        finish("nazar", k, u, "shattered")
        tell(u, "Your nazar shatters, and the harm with it.")
        return true
    end
    return false
end

-- The ward of a harmful effect that has no protective form. The engine runs `apply` when a warded
-- brew finds no ward (E.apply: `(mods.ward and def.ward) or def.apply`), and a warded splash
-- reaches friends: without this, Dawdle, Clockwork Limit and Visitation Curse would land on them.
function F.NO_WARD()
end

-- A harmful behaviour that Nazar can stop.
local function harm(fn)
    return function(u, ...)
        if F.nazar(u) then
            return
        end
        return fn(u, ...)
    end
end

-- Whether a stasis (Timeless, Kept Sleeper, Encystment) may start: not sealed, none running, and
-- not within 10 s after the last one of ANY kind (smoke pulses must not chain them, nor alternate
-- Timeless and Encystment).
function F.stasis_ok(u, what, ms)
    local k = key(u)
    if F.sealed(u) or state("timeless", k) or state("sleeper", k) or state("cyst", k) then
        return false
    end
    return not F.cooling(u, "stasis", ms + 10000)
end

-- The aura that IS each stasis: when it is gone (it never landed on an immune unit, or a trinket,
-- Every Man for Himself or a dispel broke it) the stasis ends at once, so no immunity, held timer
-- or stone shape outlives it.
F.STASIS_AURA = { timeless = "w4f_freeze", sleeper = "w4f_sleep", cyst = "w4f_cyst" }

function F.stasis_landed(u, eff)
    local id = E.SHAPE_ID[F.STASIS_AURA[eff]]
    return id ~= nil and u:HasAura(id)
end

-- The hold loop of a stasis: keeps the held timers, and ends the stasis when its aura is gone.
function F.stasis_keep(eff)
    return function(x, st)
        if not F.stasis_landed(x, eff) then
            finish(eff, key(x), x, "broken")
            return false
        end
        F.keep(x, st)
    end
end

-- A landed melee hit `amount` times the unit's running average: true for a crushing blow.
function F.big(k, amount)
    local e = F.ema[k]
    if not e then
        F.ema[k] = { v = amount, n = 1, t = now() }
        return false
    end
    e.t = now()
    if e.n >= 3 and amount >= e.v * 1.75 then
        return true
    end
    e.v = e.v * 0.8 + amount * 0.2
    e.n = e.n + 1
    return false
end

-- The aura ledger --------------------------------------------------------------------------------

function F.ledger_add(u, aura)
    local md = aura:GetMaxDuration()
    if not md or md <= 0 then
        return -- passive and permanent auras are left out
    end
    local k = key(u)
    local l = F.ledger[k]
    if not l then
        l = { n = 0 }
        F.ledger[k] = l
    end
    local id = aura:GetAuraId()
    if not l[id] then
        if l.n >= 48 then
            return
        end
        l.n = l.n + 1
    end
    l[id] = now()
end

function F.ledger_remove(u, aura)
    local k = key(u)
    local l = F.ledger[k]
    local id = aura:GetAuraId()
    if l and l[id] then
        l[id] = nil
        l.n = l.n - 1
        if l.n <= 0 then
            F.ledger[k] = nil
        end
    end
end

-- The unit's ledgered auras that are still on it (alchemy shapes left out): { id, aura, info }.
function F.auras(u)
    local out = {}
    local l = F.ledger[key(u)]
    if not l then
        return out
    end
    local gone = {}
    for id in pairs(l) do
        if id ~= "n" then
            local aura = u:GetAura(id)
            if not aura then
                table.insert(gone, id)
            elseif id < C.SHAPE_LOW or id > C.SHAPE_HIGH then
                local info = GetSpellInfo(id)
                if info then
                    table.insert(out, { id = id, aura = aura, info = info })
                end
            end
        end
    end
    for _, id in ipairs(gone) do
        l[id] = nil
        l.n = l.n - 1
    end
    return out
end

-- Held auras (Timeless, Kept Sleeper, Encystment): remaining times kept while the state runs.
function F.hold(u, st)
    st.held = st.held or {}
    for _, a in ipairs(F.auras(u)) do
        if st.held[a.id] == nil then
            st.held[a.id] = a.aura:GetDuration()
        end
    end
end

function F.keep(x, st)
    for id, rem in pairs(st.held or {}) do
        local a = x:GetAura(id)
        if a and rem > 0 then
            a:SetDuration(rem)
        else
            st.held[id] = nil
        end
    end
end

-- Behaviours -------------------------------------------------------------------------------------
-- (unit, strength, amount, ms, brew): `amount` is one hit or tick at the unit's level.

-- G1 Time Fault: damage-over-time ticks on the unit heal it and heal-over-time ticks hurt it
-- (periodic hook: the tick deals 0, the same amount lands the other way; an inverted heal never
-- takes any unit below 1 health, so a friendly heal never kills). Ward Straight Time:
-- periodic effects the unit casts or carries are never inverted.
def("time_fault", function(u, s, amt, d)
    begin("fault", u, d, "w4f_mk_fault")
end, function(u, s, amt, d)
    begin("straight", u, d, "w4f_mk_straight")
end)

-- G2 Timeless (simplified): stunned for 3 s + 0.7 s per strength (at most 5 s); the unit's timed auras
-- hold their remaining time (refreshed every 0.5 s) and their ticks deal nothing (periodic hook),
-- so they resume afterwards. A hit worth a tenth of max health wakes it. Cooldowns keep running.
-- Ward Kept Sleeper: asleep, immune to every school, timers held, for 4 s + 1 s per
-- strength (at most 6 s), the drinker and the brewer's side only; cancelling the marker wakes it.
def("timeless", harm(function(u, s, amt, d)
    local ms = math.min(d, 3000 + s * 700, 5000)
    if F.boss(u) or not F.stasis_ok(u, "timeless", ms) then
        return
    end
    local st = begin("timeless", u, ms)
    st.on_end = function(x)
        unput(x, "w4f_freeze")
    end
    put(u, "w4f_freeze", 0, ms)
    if not F.stasis_landed(u, "timeless") then
        finish("timeless", key(u), u, "immune") -- stun-immune: no held timers while acting
        return
    end
    F.hold(u, st)
    every(u, "timeless", 500, F.stasis_keep("timeless"))
end), function(u, s, amt, d, brew)
    -- Asleep AND immune to every school: the drinker's and the brewer's own side only.
    if not F.ally_only(u, brew) then
        return
    end
    local ms = math.min(d, 4000 + s * 1000, 6000)
    if F.boss(u) or not F.stasis_ok(u, "sleeper", ms) then
        return
    end
    local st = begin("sleeper", u, ms, "w4f_mk_sleeper")
    st.on_end = function(x)
        unput(x, "w4f_sleep")
        unput(x, "w4f_kept_safe")
    end
    -- The sleep first: the immunity only ever sits under it (a sleep-immune unit, e.g. under Will
    -- of the Forsaken, would otherwise be immune and free to act).
    put(u, "w4f_sleep", 0, ms)
    if not F.stasis_landed(u, "sleeper") then
        finish("sleeper", key(u), u, "immune")
        return
    end
    put(u, "w4f_kept_safe", 0, ms)
    F.hold(u, st)
    every(u, "sleeper", 500, F.stasis_keep("sleeper"))
end)

function F.wake(x)
    local k = key(x)
    if state("timeless", k) then
        finish("timeless", k, x, "woken")
        tell(x, "A heavy blow jolts you back into time.")
    end
end

-- G3 Ripening: every timed aura on the unit (aura ledger; alchemy's own shapes excepted) ages.
-- Damage and heal over time pay out their remaining ticks at once (tick size and period from the
-- tick cache) and end; an aura that has not ticked yet loses two minutes instead. Other auras
-- with two minutes or less left end now; longer ones lose two minutes. On a player its harmful
-- non-periodic auras are left alone (no shedding Forbearance or Deserter), on a boss everything but
-- damage and heal over time, and the lockouts in F.LOCKOUTS never. Once per 10 s per unit.
def("ripening", function(u, s, amt, d)
    if F.cooling(u, "ripening", 10000) then
        return
    end
    later(u, 1, function(x)
        F.ripen(x)
    end)
end)

-- Lockout debuffs that gate a cooldown or a penalty: never aged (ending them early would allow
-- back-to-back Divine Shields, Power Word: Shields, Ice Blocks or Heroisms, or shed Deserter and
-- Resurrection Sickness). Forbearance, Avenging Wrath Marker, Immune Shield Marker, Weakened Soul,
-- Hypothermia, Sated, Exhaustion, Deserter, Resurrection Sickness, Recently Bandaged, Ardent
-- Defender's cooldown.
F.LOCKOUTS = { [25771] = true, [61987] = true, [61988] = true, [6788] = true, [41425] = true,
    [57724] = true, [57723] = true, [26013] = true, [15007] = true, [11196] = true, [66233] = true }

function F.ripen(x)
    local k = key(x)
    local n = 0
    local guarded = is_player(x) or F.boss(x)
    for _, a in ipairs(F.auras(x)) do
        local info, aura = a.info, a.aura
        local rem = aura:GetDuration()
        local dmg = info:HasAura(3) or info:HasAura(89) or info:HasAura(53)
        local hot = info:HasAura(8) or info:HasAura(20)
        -- A player's harmful non-periodic auras (lockouts, penalties) and a boss's scripted auras
        -- are left alone: only damage and heal over time ripen there.
        local skip = F.LOCKOUTS[a.id] or (guarded and not (dmg or hot)
            and (F.boss(x) or not info:IsPositive()))
        if skip then
            rem = nil
        end
        if rem and rem > 0 then
            local tick = F.ticks[k .. ":" .. info:GetName()]
            if (dmg or hot) and tick and tick.amt > 0 then
                local count = math.min(40, math.floor(rem / math.max(500, tick.period)))
                local total = tick.amt * count
                local caster = aura:GetCaster()
                aura:Remove()
                if dmg then
                    F.hurt(x, total, caster)
                else
                    F.heal(x, total)
                end
            elseif rem <= 120000 and not (dmg or hot) then
                aura:Remove()
            else
                aura:SetDuration(math.max(1, rem - 120000))
            end
            n = n + 1
        end
    end
    if n > 0 then
        tell(x, "Time ripens on you: " .. n .. " effects age at once.")
    end
end

-- G4 Encystment (simplified): a stone shell for 2 s + 0.8 s per strength (at most 4 s): stunned, immune
-- to every school, unattackable, shown as a stone statue (not while mounted), timed auras held as
-- Timeless. Ward Unsealing: immune to stun and banish mechanics, and this file's stasis and stuns
-- skip the unit; any running Timeless or Encystment on it ends.
def("encystment", harm(function(u, s, amt, d)
    local ms = math.min(d, 2000 + s * 800, 4000)
    if F.boss(u) or not F.stasis_ok(u, "cyst", ms) then
        return
    end
    local st = begin("cyst", u, ms)
    st.on_end = function(x)
        unput(x, "w4f_cyst")
        unput(x, "w4f_cyst_stone")
    end
    put(u, "w4f_cyst", 0, ms)
    if not F.stasis_landed(u, "cyst") then
        finish("cyst", key(u), u, "immune")
        return
    end
    if E.SHAPE_ID.w4f_cyst_stone and not u:IsMounted() then
        put(u, "w4f_cyst_stone", 0, ms)
    end
    F.hold(u, st)
    every(u, "cyst", 500, F.stasis_keep("cyst"))
end), function(u, s, amt, d, brew)
    -- Stun and banish immunity: the drinker's and the brewer's own side only.
    if not F.ally_only(u, brew) then
        return
    end
    begin("unsealed", u, d)
    put(u, "w4f_unsealing", 0, d)
    local k = key(u)
    finish("timeless", k, u, "unsealed")
    finish("cyst", k, u, "unsealed")
end)

-- G5 Unchanging (simplified): for up to 4 s + 0.8 s per strength (at most 8 s), immune to every
-- school and to healing (healing taken -100%; the hubs also cancel raw hits and Lua heals), and
-- timed auras that others put on it are taken off as they land. The unit can move but cannot
-- strike or cast (pacify and silence: immune and acting would be an exploit); its existing
-- effects run on. Only the drinker and the brewer's own side (a splash never makes a foe immune).
-- It ends early when its keeper (the brewer, when someone else) dies, leaves or changes map. Not
-- again within 10 s of the end.
def("unchanging", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    local ms = math.min(d, 4000 + s * 800, 8000)
    if state("unchanging", key(u)) or F.cooling(u, "unchanging", ms + 10000) then
        return
    end
    local st = begin("unchanging", u, ms)
    st.keeper = F.applier(u, brew)
    st.on_end = function(x)
        unput(x, "w4f_unchanging")
    end
    local id = E.SHAPE_ID.w4f_unchanging
    put(u, "w4f_unchanging", 0, ms)
    if not id or not u:HasAura(id) then
        finish("unchanging", key(u), u, "immune") -- the hubs must never shield a unit the aura missed
        return
    end
    -- The aura gone (Mass Dispel, a script) ends the state too: the hubs' cancelled hits and heals
    -- never outlive the pacify (the aura remove hook ends it at once, this loop is the backstop).
    every(u, "unchanging", 500, function(x, s2)
        if not x:HasAura(id) then
            finish("unchanging", key(x), x, "broken")
            return false
        end
        if s2.keeper then
            local kp = find(s2.keeper, x)
            if not kp or kp:IsDead() or kp:GetMapId() ~= x:GetMapId() then
                tell(x, "Your keeper is gone: you can change again.")
                finish("unchanging", key(x), x, "keeper")
                return false
            end
        end
    end)
end)

-- G6 Stopped Clock (simplified): for 2.5 s + 0.5 s per strength (at most 5 s), every unit hostile to the
-- bearer within 8 yd + strength (max 20) is stunned (bosses and Unsealing excepted; newcomers are
-- caught every second). Damage on a frozen unit is held (damage hub) and lands at once from the
-- bearer when time restarts (at most 40% of a player's max health). Missiles already in flight
-- still land. Not again within 15 s.
def("stopped_clock", function(u, s, amt, d)
    local ms = math.min(d, 2500 + s * 500, 5000)
    if state("clock", key(u)) or F.cooling(u, "clock", ms + 15000) then
        return
    end
    local st = begin("clock", u, ms, "w4f_mk_clock")
    st.r, st.frozen = math.min(20, 8 + s), {}
    st.on_end = function(x, s2)
        F.clock_release(x, s2)
    end
    F.clock_pulse(u, st)
    every(u, "clock", 1000, F.clock_pulse)
end)

function F.clock_pulse(x, st)
    local rem = left(st)
    local id = E.SHAPE_ID.w4f_frozen
    if rem < 200 or not id then
        return
    end
    for _, v in ipairs(F.foes(x, st.r)) do
        local vk = key(v)
        local held = F.frozen[vk]
        -- A unit another clock already holds is left to it (its bank must not be overwritten).
        if not st.frozen[vk] and not (held and age(held.t) < held.ms) and not F.boss(v) and not F.sealed(v) then
            put(v, "w4f_frozen", 0, rem)
            if v:HasAura(id) then
                st.frozen[vk] = v:GetGUID()
                F.frozen[vk] = { bank = 0, t = now(), ms = rem,
                    cap = is_player(v) and math.floor(v:GetMaxHealth() * 0.4) or 2000000000 }
            end
        end
    end
end

function F.clock_release(x, st)
    local by = x:GetGUID()
    for vk, g in pairs(st.frozen) do
        local fz = F.frozen[vk]
        F.frozen[vk] = nil
        local v = find(g, x)
        if v then
            unput(v, "w4f_frozen")
            local bank = fz and fz.bank or 0
            if bank > 0 then
                later(v, 1, function(y)
                    F.hurt(y, bank, find(by, y))
                    tell(y, "Time restarts: every held blow lands at once.")
                end)
            end
        end
    end
    st.frozen = {}
end

-- G7 Digitalis Pulse: every periodic tick on the unit (damage and healing) alternates: the odd
-- ones deal nothing, the even ones twice the amount (periodic hook, per spell). Same total, half
-- the cadence.
def("digitalis_pulse", function(u, s, amt, d)
    begin("digitalis", u, d, "w4f_mk_digitalis")
end)

-- G8 Dawdle (simplified): casts and swings slower (cast speed and attack speed -3% per strength,
-- max 30%); each spell a player casts has a 10% + 3% per strength (max 40%) chance to stall it
-- 1 s afterwards (pacify and silence; at most once per 3 s). Creatures stall at random every 2 s
-- in combat. Instant actions cannot be postponed server-side.
def("dawdle", harm(function(u, s, amt, d)
    local x = pct(s, 3, 30)
    local st = begin("dawdle", u, d)
    st.chance = math.min(0.4, 0.1 + s * 0.03)
    F.put3(u, "w4f_dawdle", -x, -x, nil, d)
    st.on_end = function(y)
        unput(y, "w4f_dawdle")
    end
    if not is_player(u) then
        every(u, "dawdle", 2000, function(y, s2)
            if y:IsInCombat() and math.random() < s2.chance then
                put(y, "w4f_stall", 0, math.min(1000, left(s2)))
            end
        end)
    end
end), F.NO_WARD)

-- G9 Clockwork Limit: every spell a player casts within 30 yd of the bearer winds its clock
-- (shown in the marker's stacks); every twelfth halts the fight: the bearer and every unit in
-- combat hostile to it within 30 yd are stunned 1 s (bosses and Unsealing excepted), and those
-- foes gain 6% damage per strike (max 30%) for the rest of the effect. Creature casts are not
-- counted (no hook for every creature cast).
def("clockwork_limit", harm(function(u, s, amt, d)
    local st = begin("clockwork", u, d, "w4f_mk_clockwork")
    st.n, st.power = st.n or 0, st.power or 0
    F.show(u, "w4f_mk_clockwork", math.max(1, st.n % 12))
end), F.NO_WARD)

function F.clock_count(p)
    for _, st in pairs(F.S.clockwork) do
        if age(st.t0) < st.ms then
            local b = find(st.guid, p)
            if b and not b:IsDead() and b:GetMapId() == p:GetMapId() and b:GetDistance(p) <= 30 then
                st.n = st.n + 1
                local n = st.n
                later(b, 1, function(x)
                    F.show(x, "w4f_mk_clockwork", math.max(1, n % 12))
                    if n % 12 == 0 then
                        F.clock_strike(x)
                    end
                end)
            end
        end
    end
end

function F.clock_strike(b)
    local st = state("clockwork", key(b))
    if not st then
        return
    end
    st.power = math.min(5, st.power + 1)
    local rem = left(st)
    if not F.sealed(b) and not F.boss(b) then
        put(b, "w4f_halt", 0, 1000)
    end
    for _, v in ipairs(F.foes(b, 30)) do
        if v:IsInCombat() then
            if not F.boss(v) and not F.sealed(v) then
                put(v, "w4f_halt", 0, 1000)
            end
            put(v, "w4f_clock_wrath", st.power * 6, rem)
        end
    end
    for _, p in ipairs(b:GetPlayersInRange(30, 0, 1) or {}) do
        tell(p, "The clockwork limit strikes: the fight halts, and " .. b:GetName() .. "'s foes grow stronger.")
    end
    tell(b, "The clockwork limit strikes: the fight halts, and your foes grow stronger.")
end

-- G10 Overtime: damage and healing done +3% per strength (max 40%) times a ramp: a fifth at first,
-- full after 60 s in combat (counted every 3 s); at night (20:00-06:00 server time) full at once.
def("overtime", function(u, s, amt, d)
    local st = begin("overtime", u, d)
    st.s, st.fight, st.last = s, st.fight or 0, nil
    st.on_end = function(x)
        unput(x, "w4f_overtime")
    end
    F.overtime_tick(u, st)
    every(u, "overtime", 3000, F.overtime_tick)
end)

function F.overtime_tick(x, st)
    if x:IsInCombat() then
        st.fight = st.fight + 3
    end
    local frac = F.night() and 1 or math.min(1, 0.2 + 0.8 * st.fight / 60)
    local amount = math.floor(pct(st.s, 3, 40) * frac + 0.5)
    if amount > 0 and amount ~= st.last then
        st.last = amount
        F.put3(x, "w4f_overtime", amount, amount, nil, left(st))
    end
end

-- G11 Planetary Hour: the planet ruling the server hour (Chaldean order, hours counted from 06:00,
-- the day's ruler first) grants its gift: Saturn armor, Jupiter max health, Mars crit, the Sun
-- damage, Venus healing done, Mercury haste, the Moon healing taken. Half again as strong in the
-- planet's own day's hour, and half again during a holiday event. Checked every minute.
F.PLANETS = {
    { name = "Saturn", key = "w4f_saturn", gift = "stone-hard armor" },
    { name = "Jupiter", key = "w4f_jupiter", gift = "greater vigor" },
    { name = "Mars", key = "w4f_mars", gift = "keener strikes" },
    { name = "the Sun", key = "w4f_sun", gift = "burning strength" },
    { name = "Venus", key = "w4f_venus", gift = "gentler hands" },
    { name = "Mercury", key = "w4f_mercury", gift = "quicker wits" },
    { name = "the Moon", key = "w4f_moon", gift = "deeper healing" },
}
-- os.date wday (1 = Sunday) -> the day's ruler (index in F.PLANETS).
F.DAY_RULER = { 4, 7, 3, 6, 2, 5, 1 }

function F.planet_now()
    local t = os.date("*t")
    local wday = t.wday
    if t.hour < 6 then
        wday = ((wday - 2) % 7) + 1 -- before sunrise the night belongs to the day before
    end
    local day = F.DAY_RULER[wday]
    local hours = (t.hour - 6) % 24
    local ruler = ((day - 1 + hours) % 7) + 1
    return ruler, ruler == day
end

function F.holiday()
    for _, id in ipairs(C.HOLIDAYS) do
        local ok, on = pcall(IsGameEventActive, id)
        if ok and on then
            return true
        end
    end
    return false
end

def("planetary_hour", function(u, s, amt, d)
    local st = begin("planetary", u, d)
    st.s = s
    st.on_end = function(x, s2)
        if s2.ruler then
            unput(x, F.PLANETS[s2.ruler].key)
        end
    end
    F.planet_tick(u, st)
    every(u, "planetary", 60000, F.planet_tick)
end)

function F.planet_tick(x, st)
    local ruler, own = F.planet_now()
    local holiday = F.holiday()
    local m = 1 + (own and 0.5 or 0) + (holiday and 0.5 or 0)
    local s, rem = st.s, left(st)
    local p = F.PLANETS[ruler]
    local amount
    if ruler == 1 then
        amount = s * x:GetLevel() * 5 * m
    elseif ruler == 2 then
        amount = pct(s, 2, 20) * m
    elseif ruler == 3 then
        amount = pct(s, 1, 10) * m
    elseif ruler == 4 then
        amount = pct(s, 2.5, 25) * m
    elseif ruler == 5 or ruler == 7 then
        amount = pct(s, 3, 30) * m
    else
        amount = pct(s, 2.5, 25) * m
    end
    amount = math.floor(amount + 0.5)
    if ruler == st.ruler and amount == st.amount then
        return
    end
    if st.ruler and st.ruler ~= ruler then
        unput(x, F.PLANETS[st.ruler].key)
    end
    st.ruler, st.amount = ruler, amount
    if ruler == 6 then
        F.put3(x, p.key, amount, amount, nil, rem)
    else
        put(x, p.key, amount, rem)
    end
    tell(x, "The hour of " .. p.name .. " grants you " .. p.gift
        .. ((own or holiday) and " (its power runs high)." or "."))
end

-- G12 Paradox Unmake: at even odds either the player's last spell with a power cost (within 15 s)
-- is refunded (ModifyPower) and its cooldown reset, or the unit's last damage taken (within 10 s,
-- at most 30% of max health) is healed back. Creatures, or no spell to undo: the damage branch.
-- Only cooldowns of 30 s or less are reset (longer ones keep running; the cost is still
-- refunded); one undo per cast. Once per 30 s per unit, so a refund never feeds a casting loop.
-- Ward Kind Undo: only the damage branch.
function F.paradox(u, kind)
    if F.cooling(u, "paradox", 30000) then
        return
    end
    local k = key(u)
    if not kind and is_player(u) and math.random() < 0.5 then
        local lc = F.last_cast[k]
        if lc and age(lc.t) < 15000 and lc.cost > 0 and lc.ptype == u:GetPowerType() then
            F.last_cast[k] = nil -- one undo per cast
            -- The remaining cooldown (ms) plus the time since the cast is the spell's whole
            -- cooldown: only short ones (30 s or less) are reset, so no long cooldown is skipped.
            local delay = u:GetSpellCooldownDelay(lc.id) or 0
            u:ModifyPower(lc.cost, lc.ptype)
            if delay > 0 and delay + age(lc.t) <= 30000 then
                u:ResetSpellCooldown(lc.id, true)
                tell(u, "Paradox: your last spell never happened. Its cost is back and it is ready again.")
            else
                tell(u, "Paradox: your last spell never happened. Its cost is back.")
            end
            return
        end
    end
    local lh = F.last_hit[k]
    if lh and age(lh.t) < 10000 and lh.amt > 0 then
        F.heal(u, math.min(lh.amt, u:GetMaxHealth() * 0.3))
        F.last_hit[k] = nil
        tell(u, "Paradox: your last wound never happened.")
    end
end

def("paradox_unmake", function(u)
    F.paradox(u, false)
end, function(u)
    F.paradox(u, true)
end)

-- G13 Tarot Spread: GO+C, wave 9 (client card strip). Not built here.

-- G14 Riddle Prophecy (players): a four-line riddle names a condition for the next minute (the
-- effect's duration, at least 20 s, at most 60 s). Meeting it (checked every second; a beast kill
-- through the damage hub) grants damage and healing done +3% per strength (max 30%) for 60 s.
-- Creatures cannot read riddles: no effect.
F.RIDDLES = {
    { cond = "water", lines = {
        "The hour ahead runs wet with fortune.",
        "Where fish keep their counsel, luck keeps its purse.",
        "Step where your boots would rather not.",
        "The dry will wait in vain." } },
    { cond = "still", lines = {
        "The hasty hour outruns its gifts.",
        "A stone that does not roll gathers more than moss.",
        "Hold your ground and count six heartbeats.",
        "Fortune comes to those who stop to let it." } },
    { cond = "north", lines = {
        "A star that never sets keeps watch over this minute.",
        "Turn your face to where it hangs, cold and true.",
        "The needle knows the way. So should you.",
        "Look away and the blessing looks away too." } },
    { cond = "sit", lines = {
        "Kings stand and soldiers stand and both grow tired.",
        "The wise one takes a seat when the hour turns.",
        "Rest your bones upon the earth a moment.",
        "Fortune bends to meet those already low." } },
    { cond = "beast", lines = {
        "Fang and claw are coming for your hour.",
        "Let a wild thing fall by your hand.",
        "The hunter's luck is paid in fur.",
        "Spare them all and you spare yourself the prize." } },
    { cond = "fall", lines = {
        "The ground is jealous of the sky.",
        "Leave it, if only for a breath.",
        "What leaps is lifted. What stays is kept.",
        "Jump, and the hour jumps with you." } },
}

def("riddle_prophecy", function(u, s, amt, d)
    if not is_player(u) or state("riddle", key(u)) then
        return
    end
    local r = F.RIDDLES[math.random(#F.RIDDLES)]
    local st = begin("riddle", u, math.max(20000, math.min(d, 60000)), "w4f_mk_riddle")
    st.cond, st.s, st.met, st.still = r.cond, s, false, 0
    st.x, st.y = u:GetX(), u:GetY()
    tell(u, "A prophecy whispers:")
    for _, line in ipairs(r.lines) do
        u:SendBroadcastMessage("|cffd8c090" .. line .. "|r")
    end
    every(u, "riddle", 1000, F.riddle_tick)
end)

function F.riddle_tick(x, st)
    local met = st.met
    if st.cond == "water" then
        met = x:IsInWater()
    elseif st.cond == "still" then
        local dx, dy = x:GetX() - st.x, x:GetY() - st.y
        st.x, st.y = x:GetX(), x:GetY()
        st.still = (dx * dx + dy * dy < 0.25) and st.still + 1 or 0
        met = st.still >= 6
    elseif st.cond == "north" then
        local o = x:GetO()
        met = o < 0.35 or o > 2 * math.pi - 0.35
    elseif st.cond == "sit" then
        met = x:GetStandState() == C.STAND_SIT
    elseif st.cond == "fall" then
        met = x:IsFalling()
    end
    if met then
        local b = pct(st.s, 3, 30)
        F.put3(x, "w4f_riddle_boon", b, b, nil, 60000)
        tell(x, "The prophecy is fulfilled: fortune keeps its word.")
        finish("riddle", key(x), x, "met")
        return false
    end
end

-- G15 Envious Eye: every stroke of fortune stings the unit for half an amount (raw, from the
-- brewer when it may hit the unit; at most once per 1.5 s): a crushing melee blow (heuristic), a
-- killing blow (damage hub), or a new buff landing on it (aura hook). Ward Nazar: the next
-- harmful aura someone else puts on the unit is taken off at once (aura hook), and the next
-- harmful effect of this file fails; either shatters the charm.
def("envious_eye", harm(function(u, s, amt, d, brew)
    local st = begin("envious", u, d, "w4f_mk_envious")
    st.amt, st.by = amt, F.applier(u, brew)
end), function(u, s, amt, d)
    begin("nazar", u, d, "w4f_mk_nazar")
end)

function F.sting(x)
    local st = state("envious", key(x))
    if not st or F.cooling(x, "sting", 1500) then
        return
    end
    if F.hurt(x, st.amt * 0.5, find(st.by, x)) > 0 then
        tell(x, "An envious eye stings you for your luck.")
    end
end

-- G16 Coincidence Road: every 4 s a small lucky accident: a hostile unit within 15 yd stumbles
-- (1 s stun, bosses excepted), or a hostile caster within 20 yd fumbles its spell (interrupted),
-- or a coin turns up (players in combat: twice the level in copper, at most 2 per effect and 10
-- an hour per character, kept across logouts: at level 80 at most 16 silver an hour), or else a
-- small heal (half an amount). Doors and traps are left alone (a door could skip a dungeon gate).
-- Ward Coincidence-Proof: the crit chance of attacks against the unit -2% per strength (max 20%).
def("coincidence_road", function(u, s, amt, d)
    local st = begin("coincidence", u, d, "w4f_mk_coincidence")
    st.amt = amt
    every(u, "coincidence", 4000, F.lucky)
end, function(u, s, amt, d)
    put(u, "w4f_coin_proof", -pct(s, 2, 20), d)
end)

function F.lucky(x, st)
    local roll = math.random()
    if roll < 0.35 then
        local pool = {}
        for _, v in ipairs(F.foes(x, 15)) do
            if not F.boss(v) and not F.sealed(v) then
                table.insert(pool, v)
            end
        end
        if #pool > 0 then
            local v = pool[math.random(#pool)]
            put(v, "w4f_trip", 0, 1000)
            tell(x, v:GetName() .. " stumbles over nothing at all.")
            return
        end
    elseif roll < 0.6 then
        for _, v in ipairs(F.foes(x, 20)) do
            if v:IsCasting() then
                v:InterruptSpell(1)
                v:InterruptSpell(2)
                tell(x, v:GetName() .. " sneezes and loses the spell.")
                return
            end
        end
    elseif roll < 0.75 and is_player(x) and x:IsInCombat() and (st.coins or 0) < 2 and F.coin(x) then
        st.coins = (st.coins or 0) + 1
        return
    end
    if x:GetHealth() < x:GetMaxHealth() then
        F.heal(x, st.amt * 0.5)
    end
end

function F.coin(p)
    local k = key(p)
    local c = F.coins[k]
    if not c or age(c.t) > 3600000 then
        c = { n = 0, t = now() }
        F.coins[k] = c
    end
    if c.n >= 10 then
        return false
    end
    c.n = c.n + 1
    p:ModifyMoney(math.max(1, p:GetLevel() * 2))
    tell(p, "A coin turns up at your feet.")
    return true
end

-- G17 Pursuer's Calamity: every second, each unit hostile to the bearer within 25 yd that came
-- 1.5 yd closer or is attacking it may (35%, once per 3 s per unit) suffer a mishap: a trip (1 s
-- stun, bosses excepted), falling debris (raw damage 0.6x amount from the bearer) or veering aim
-- (hit and spell hit -3% per strength, max 30%, for 4 s). Ward Chaser's Curse: the unit itself
-- suffers those mishaps when it closes in on whatever it is attacking (only on a foe of the
-- brewer; drunk, it curses the drinker).
function F.mishap(v, from, s, amt)
    local r = math.random(3)
    if r == 1 and not F.boss(v) and not F.sealed(v) then
        put(v, "w4f_trip", 0, 1000)
        return "trips"
    elseif r == 2 then
        F.hurt(v, amt * 0.6, from)
        return "is struck by falling debris"
    end
    local x = pct(s, 3, 30)
    F.put3(v, "w4f_veer", -x, -x, nil, 4000)
    return "loses its aim"
end

def("pursuers_calamity", function(u, s, amt, d)
    local st = begin("pursuer", u, d, "w4f_mk_pursuer")
    st.s, st.amt, st.dist = s, amt, st.dist or {}
    every(u, "pursuer", 1000, F.pursue)
end, function(u, s, amt, d, brew)
    local by = F.applier(u, brew)
    local b = by and find(by, u)
    if b and not F.hostile_to(b, u) then
        return -- the brewer's own side is not cursed
    end
    if F.nazar(u) then
        return
    end
    local st = begin("chaser", u, d, "w4f_mk_chaser")
    st.s, st.amt, st.by = s, amt, by
    every(u, "chaser", 1000, F.chase)
end)

function F.pursue(x, st)
    local seen, me = {}, key(x)
    for _, v in ipairs(F.foes(x, 25)) do
        local vk = key(v)
        seen[vk] = true
        local dist = x:GetDistance(v)
        local prev = st.dist[vk]
        st.dist[vk] = dist
        local vic = v:GetVictim()
        local chasing = (prev and prev - dist >= 1.5) or (vic and key(vic) == me)
        if chasing and math.random() < 0.35 and not F.cooling(v, "calamity", 3000) then
            tell(x, v:GetName() .. " " .. F.mishap(v, x, st.s, st.amt) .. ".")
        end
    end
    for vk in pairs(st.dist) do
        if not seen[vk] then
            st.dist[vk] = nil
        end
    end
end

function F.chase(x, st)
    local vic = x:GetVictim()
    if not vic or vic:IsDead() then
        st.vk, st.prev = nil, nil
        return
    end
    local vk, dist = key(vic), x:GetDistance(vic)
    if st.vk == vk and st.prev and st.prev - dist >= 1 and math.random() < 0.35
        and not F.cooling(x, "calamity", 3000) then
        tell(x, "The chase goes badly: " .. x:GetName() .. " " .. F.mishap(x, find(st.by, x), st.s, st.amt) .. ".")
    end
    st.vk, st.prev = vk, dist
end

-- G18 Invited Ruin: an enemy whose melee swing at the bearer misses, is dodged or parried (a swing
-- the damage hub never confirms) hurts itself for 0.6x amount (at most once per 1.5 s per enemy;
-- never lethal to a player). Spell misses are not visible to Lua.
def("invited_ruin", function(u, s, amt, d)
    local st = begin("ruin", u, d, "w4f_mk_ruin")
    st.amt = amt
end)

-- G19 Collateral Luck: a hit on the bearer has a 15% + 3% per strength chance (max 40%; +20% for
-- a hit worth 15% of max health) to land on a random ally within 8 yd instead (damage hub): the
-- attacker deals it to the ally, under the same-side rules. Ward Bad Company Charm: never chosen.
def("collateral_luck", function(u, s, amt, d)
    local st = begin("collateral", u, d, "w4f_mk_collateral")
    st.chance = math.min(0.4, 0.15 + s * 0.03)
end, function(u, s, amt, d)
    begin("badcompany", u, d, "w4f_mk_badcompany")
end)

function F.collateral(a, v, amount, st)
    local chance = st.chance + ((amount >= v:GetMaxHealth() * 0.15) and 0.2 or 0)
    if math.random() >= chance then
        return false
    end
    local pool, ak = {}, key(a)
    for _, f in ipairs(F.allies(v, 8)) do
        if not f:IsDead() and key(f) ~= ak and not state("badcompany", key(f))
            and not (is_player(a) and is_creature(f) and F.protected(f, a)) then
            table.insert(pool, f)
        end
    end
    if #pool == 0 then
        return false
    end
    local f = pool[math.random(#pool)]
    local ag, vname = a:GetGUID(), v:GetName()
    later(f, 1, function(y)
        if F.hurt(y, amount, find(ag, y)) > 0 then
            tell(y, "Bad luck: you take a blow meant for " .. vname .. ".")
        end
    end)
    return true
end

-- G20 Luck Thief (simplified): the unit's crit and dodge chance -1.5% per strength (max 15%), and
-- the brewer (on the same map) gains the same. Ward Lucky Charm: this file's luck thefts and
-- soured odds (Luck Thief, Coinflip Fate, Inevitable's forced miss) are taken off and fail.
def("luck_thief", harm(function(u, s, amt, d, brew)
    if state("charm", key(u)) then
        return
    end
    local x = pct(s, 1.5, 15)
    F.put3(u, "w4f_thief_down", -x, -x, nil, d)
    local by = F.applier(u, brew)
    local b = by and find(by, u)
    if b and not b:IsDead() and b:GetMapId() == u:GetMapId() then
        F.put3(b, "w4f_thief_up", x, x, nil, d)
        tell(b, "You steal " .. u:GetName() .. "'s luck.")
    end
end), function(u, s, amt, d)
    begin("charm", u, d, "w4f_mk_charm")
    unput(u, "w4f_thief_down")
    unput(u, "w4f_coinflip")
    unput(u, "w4f_inev_miss")
end)

-- G21 Coinflip Fate (simplified): rolls cannot be rerolled, so the odds shift: own crit and dodge
-- -1.5% per strength (max 15%), crit chance of attacks against the unit up the same. Extra gear
-- wear is left out (durability loss could not be undone). Ward Lucky Star: the reverse.
def("coinflip_fate", harm(function(u, s, amt, d)
    if state("charm", key(u)) then
        return
    end
    local x = pct(s, 1.5, 15)
    F.put3(u, "w4f_coinflip", -x, -x, x, d)
end), function(u, s, amt, d)
    local x = pct(s, 1.5, 15)
    F.put3(u, "w4f_luckystar", x, x, -x, d)
end)

-- G22 Coin Fate: own hit and spell hit -50% and crit +100%; attacks against the unit: melee and
-- spell hit -50%, crit +100%. Dodge, parry and block still happen in between. Ward Own Coin: only
-- the unit's own attacks.
def("coin_fate", function(u, s, amt, d)
    F.put3(u, "w4f_coinfate", -50, -50, 100, d)
    F.put3(u, "w4f_coinfate_taken", -50, -50, 100, d)
end, function(u, s, amt, d)
    F.put3(u, "w4f_coinfate", -50, -50, 100, d)
end)

-- G23 Probability Lean: own crit and dodge +1.5% per strength (max 15%), and the crit chance of
-- attacks against the unit up the same ("better procs" read as crit and dodge).
def("probability_lean", function(u, s, amt, d)
    local x = pct(s, 1.5, 15)
    F.put3(u, "w4f_lean", x, x, x, d)
end)

-- G24 Fixed Outcome (simplified): never crits (crit -100%), and damage and healing done +6% + 2%
-- per strength (max 30%) standing in for a maximum roll (the roll range is not reachable).
def("fixed_outcome", function(u, s, amt, d)
    local x = math.min(30, 6 + s * 2)
    F.put3(u, "w4f_fixed", -100, x, x, d)
end)

-- G25 Possible Blade: each melee hit the bearer lands (swing hook + damage hub) also deals its
-- other outcomes as raw echoes: a "crit" of 2x and a "glance" of 0.7x the hit, each times 2.5%
-- per strength (max 22%). Ward Collapsed Odds: attacks against the unit cannot crit (glancing
-- blows and the average roll are not reachable).
def("possible_blade", function(u, s, amt, d)
    local st = begin("blade", u, d, "w4f_mk_blade")
    st.frac = pct(s, 2.5, 22) / 100
end, function(u, s, amt, d)
    put(u, "w4f_collapsed", -100, d)
end)

-- G26 Inevitable: the unit's last melee outcome repeats once: its swing missed -> its next swing
-- misses (hit -100%); a swing at it was avoided -> the next one is dodged (dodge +100%); it landed
-- a crushing blow -> its next attack crits (crit +100%). A forced outcome is used up by the next
-- swing and never forces another; each lasts at most 10 s.
def("inevitable", function(u, s, amt, d)
    local st = begin("inevitable", u, d, "w4f_mk_inevitable")
    st.on_end = function(x)
        F.inev_clear(x)
        unput(x, "w4f_inev_dodge")
    end
end)

function F.inev_clear(a)
    unput(a, "w4f_inev_crit")
    unput(a, "w4f_inev_miss")
end

-- G27 Banked Miracles: each swing at the unit it avoids and each crushing blow it lands banks a
-- miracle (marker stacks, max 9); a killing blow with three banked leaves it at 1 health and
-- spends them (damage hub), at most once per 30 s.
def("banked_miracles", function(u, s, amt, d)
    local st = begin("banked", u, d, "w4f_mk_banked")
    st.n = st.n or 0
    F.show(u, "w4f_mk_banked", st.n)
end)

function F.bank(x, st)
    st.n = math.min(9, st.n + 1)
    F.show(x, "w4f_mk_banked", st.n)
    if st.n == 3 then
        tell(x, "Three small miracles banked: the next killing blow will miss its mark.")
    end
end

-- G28 Slot Weapon: a hit the bearer lands (at most every 6 s, while no bonus is held) spins the
-- slots: one of nine bonuses - Cherries (next hit +50%), Bells (next heal +50%), Bars (a shield of
-- 2x amount for 15 s), Sevens (next hit doubled), Lemons (attack speed +25% for 8 s), Horseshoe
-- (next hit taken halved), Clover (a heal of amount), Diamond (5% of max power back), Plums (run
-- speed +30% for 8 s) - or one time in twenty the Jackpot: for up to 30 s (within the effect) a
-- heal of 0.6x amount every 2 s and every killing blow leaves 1 health; at most once per 10
-- minutes per unit.
F.SLOT_TEXT = {
    cherries = "Cherries - your next hit lands half again as hard",
    bells = "Bells - your next heal lands half again as strong",
    bars = "Bars - a shield wraps around you",
    sevens = "Sevens - your next hit lands twice as hard",
    lemon = "Lemons - your arms quicken",
    horseshoe = "Horseshoe - the next blow on you lands half as hard",
    clover = "Clover - you mend",
    diamond = "Diamond - your power is topped up",
    plum = "Plums - your feet quicken",
}
F.SLOTS = { "cherries", "bells", "bars", "sevens", "lemon", "horseshoe", "clover", "diamond", "plum" }

def("slot_weapon", function(u, s, amt, d)
    local st = begin("slot", u, d, "w4f_mk_slot")
    st.amt = amt
end)

function F.slot_roll(x)
    local st = state("slot", key(x))
    if not st or st.bonus then
        return
    end
    local rem = left(st)
    -- The jackpot (undying) at most once per 10 minutes per unit: a 30-minute elixir must not
    -- re-roll it into near-permanent immortality.
    if math.random(20) == 20 and not F.jackpot(st) and not F.cooling(x, "jackpot", 600000) then
        local ms = math.min(rem, 30000)
        if ms < 1000 then
            return
        end
        st.jack_t, st.jack_ms = now(), ms
        put(x, "w4f_jackpot", 0, ms)
        if st.regen ~= st.gen then -- one regen loop per run of the state (a refresh starts a new run)
            st.regen = st.gen
            every(x, "slot", 2000, function(y, s2)
                if s2.jack_t and age(s2.jack_t) < s2.jack_ms and y:GetHealth() < y:GetMaxHealth() then
                    F.heal(y, s2.amt * 0.6)
                end
            end)
        end
        tell(x, "JACKPOT! For a while nothing can finish you, and you mend as you fight.")
        return
    end
    local b = F.SLOTS[math.random(#F.SLOTS)]
    if b == "bars" then
        put(x, "w4f_slot_shield", st.amt * 2, math.min(rem, 15000))
    elseif b == "lemon" then
        put(x, "w4f_slot_haste", 25, math.min(rem, 8000))
    elseif b == "plum" then
        put(x, "w4f_slot_speed", 30, math.min(rem, 8000))
    elseif b == "clover" then
        F.heal(x, st.amt)
    elseif b == "diamond" then
        local pt = x:GetPowerType()
        local mx = x:GetMaxPower(pt)
        if mx and mx > 0 then
            x:ModifyPower(math.floor(mx * 0.05), pt)
        end
    else
        st.bonus = b
    end
    tell(x, "The slots spin: " .. F.SLOT_TEXT[b] .. ".")
end

function F.jackpot(st)
    return st and st.jack_t and age(st.jack_t) < st.jack_ms
end

-- G29 The Collector: a wager is announced and settled within the effect: land your next three
-- hits (a melee miss loses; three hits win; the clock running out loses), stay above half health
-- for 12 s (falling below loses; the clock wins), or strike within 5 s (a hit wins; the clock
-- loses). Won: damage done +2% per strength (max 20%) for the rest of the effect. Lost: a
-- collector spirit takes its due - damage done -3% per strength (max 30%) for the rest of the
-- effect and a tenth of current power. Coin, items and buffs are never taken (they could not be
-- given back after a logout). Ward House Edge: the clock running out counts as a win.
F.WAGERS = {
    hits = "You wager that you land your next three hits",
    steady = "You wager that you stay above half health for twelve seconds",
    quick = "You wager that you strike within five seconds",
}

function F.wager(u, s, d, edge)
    if state("collector", key(u)) then
        return
    end
    local kinds = { "hits", "steady", "quick" }
    local w = kinds[math.random(#kinds)]
    local st = begin("collector", u, d, "w4f_mk_collector")
    st.wager, st.edge, st.s, st.hits, st.done = w, edge, s, 0, false
    st.win_ms = math.min(d, w == "quick" and 5000 or 12000)
    tell(u, "A collector spirit takes your bet. " .. F.WAGERS[w] .. ".")
    every(u, "collector", 1000, F.wager_tick)
end

def("the_collector", harm(function(u, s, amt, d)
    F.wager(u, s, d, false)
end), function(u, s, amt, d)
    F.wager(u, s, d, true)
end)

function F.wager_tick(x, st)
    if st.done then
        return false
    end
    if st.wager == "steady" and x:GetHealth() < x:GetMaxHealth() * 0.5 then
        F.wager_end(x, st, false)
        return false
    end
    if age(st.t0) >= st.win_ms then
        F.wager_end(x, st, st.wager == "steady" or st.edge)
        return false
    end
end

function F.wager_end(x, st, won)
    if st.done then
        return
    end
    st.done = true
    local rem = left(st)
    if won then
        if rem >= 1000 then
            put(x, "w4f_wager_won", pct(st.s, 2, 20), rem)
        end
        tell(x, "You win the wager. The collector bows and leaves.")
    else
        if rem >= 1000 then
            put(x, "w4f_collected", -pct(st.s, 3, 30), rem)
        end
        local pt = x:GetPowerType()
        local cur = x:GetPower(pt)
        if cur and cur > 0 then
            x:ModifyPower(-math.floor(cur * 0.1), pt)
        end
        tell(x, "You lose the wager: a collector spirit takes its due.")
    end
    finish("collector", key(x), x, "settled")
end

-- G30 Probability Debt: damage and healing done +4% per strength (max 50%); every spell a player
-- casts (creatures: a landed hit, at most every 2 s) adds a debt (marker stacks); past the limit
-- (12 - strength / 2, at least 6) a random backlash fires and the debt clears: lightning on the
-- unit (2x amount, at most 30% of current health), a stock knockback, or a burst (1.5x amount raw
-- to every hostile unit within 6 yd and 0.5x amount to the unit, at most 30% of its health).
def("probability_debt", function(u, s, amt, d)
    local st = begin("debt", u, d, "w4f_mk_debt")
    st.n, st.s, st.amt = st.n or 0, s, amt
    st.limit = math.max(6, 12 - math.floor(s / 2))
    F.put3(u, "w4f_debt_power", pct(s, 4, 50), pct(s, 4, 50), nil, d)
    st.on_end = function(x)
        unput(x, "w4f_debt_power")
    end
    F.show(u, "w4f_mk_debt", math.max(1, st.n))
end)

function F.debt_use(x)
    local st = state("debt", key(x))
    if not st then
        return
    end
    st.n = st.n + 1
    if st.n > st.limit then
        st.n = 0
        F.backlash(x, st)
    end
    F.show(x, "w4f_mk_debt", math.max(1, st.n))
end

function F.backlash(x, st)
    local r = math.random(3)
    if r == 1 then
        E.cast(x, "nuke_nature", math.min(st.amt * 2, x:GetHealth() * 0.3))
        tell(x, "Probability collects its debt: lightning finds you.")
    elseif r == 2 then
        E.knock(x, st.s, nil, 0, false)
        tell(x, "Probability collects its debt: the world shoves you aside.")
    else
        for _, v in ipairs(F.foes(x, 6)) do
            F.hurt(v, st.amt * 1.5, x)
        end
        F.hurt(x, math.min(st.amt * 0.5, x:GetHealth() * 0.3), nil)
        tell(x, "Probability collects its debt: the odds burst around you.")
    end
end

-- G31 Visitation Curse: every 2 s the unit's lingering is measured (moving 3 yd resets it); after
-- 6 s in one place, every 4 s 1-4 hazards (more the longer it stays) fall on the cursed unit and
-- on its allies within 15 yd who are foes of the brewer: a pile of bones marks the spot and 1.5 s
-- later whoever of them is still within 2.5 yd of it takes 0.8x amount raw from the brewer.
-- Without a known brewer only the cursed unit is targeted.
def("visitation_curse", harm(function(u, s, amt, d, brew)
    local st = begin("visitation", u, d, "w4f_mk_visitation")
    st.amt, st.by = amt, F.applier(u, brew)
    st.ax, st.ay, st.linger, st.beat = u:GetX(), u:GetY(), 0, 0
    every(u, "visitation", 2000, F.visit)
end), F.NO_WARD)

function F.visit(x, st)
    local dx, dy = x:GetX() - st.ax, x:GetY() - st.ay
    if dx * dx + dy * dy > 9 then
        st.ax, st.ay, st.linger = x:GetX(), x:GetY(), 0
        return
    end
    st.linger = st.linger + 2
    st.beat = st.beat + 1
    if st.linger < 6 or st.beat % 2 == 1 then
        return
    end
    local n = math.min(4, math.floor(st.linger / 6))
    local b = st.by and find(st.by, x)
    local pool = { x }
    if b then
        for _, f in ipairs(F.allies(x, 15)) do
            if F.hostile_to(b, f) then
                table.insert(pool, f)
            end
        end
    end
    for _ = 1, n do
        F.hazard(x, pool[math.random(#pool)], st)
    end
    if not F.cooling(x, "visit_tell", 10000) then
        tell(x, "Misfortune gathers around everyone who lingers near you.")
    end
end

function F.hazard(x, v, st)
    local sx, sy, sz = v:GetX(), v:GetY(), v:GetZ()
    if C.GO.bones then
        x:SummonGameObject(C.GO.bones, sx, sy, sz, 0, 3)
    end
    local vg, by, amt = v:GetGUID(), st.by, st.amt
    later(x, 1500, function(y)
        local w = find(vg, y)
        if w and not w:IsDead() and w:GetDistance(sx, sy, sz) <= 2.5 then
            F.hurt(w, amt * 0.8, find(by, y))
        end
    end)
end

-- G32 Corpse Candle: a ghost light drifts from the unit to a spot 12-20 yd away and burns there
-- for the effect; reaching it (2 yd) before the end deals 5x amount raw (from the brewer when it
-- may hit the unit) and ends the effect. Ward Lit the Way: reaching your own candle heals you to
-- full (once a minute per unit). One candle at a time.
function F.candle(u, amt, d, by, kind)
    local eff = kind and "litway" or "candle"
    if state(eff, key(u)) or (kind and F.cooling(u, "litway", 60000)) then
        return
    end
    local x, y, z = F.spot(u, 12, 20)
    local st = begin(eff, u, d, kind and "w4f_mk_litway" or "w4f_mk_candle")
    st.x, st.y, st.z, st.amt, st.by = x, y, z, amt, by
    local ux, uy, uz = u:GetX(), u:GetY(), u:GetZ()
    if C.GO.wisp then
        for i = 1, 2 do
            local f = i / 3
            later(u, i * 600, function(w)
                w:SummonGameObject(C.GO.wisp, ux + (x - ux) * f, uy + (y - uy) * f, uz + (z - uz) * f, 0, 2)
            end)
        end
        later(u, 1800, function(w)
            local s2 = state(eff, key(w))
            if s2 then
                local go = w:SummonGameObject(C.GO.wisp, x, y, z, 0, math.ceil(left(s2) / 1000) + 1)
                s2.go = go and go:GetGUID() or nil
            end
        end)
    end
    st.on_end = function(w, s2)
        local go = s2.go and find(s2.go, w)
        if go then
            go:Despawn()
        end
    end
    if kind then
        tell(u, "A friendly light settles nearby: reach it to be made whole.")
    else
        tell(u, "A corpse candle settles nearby. Stay away from it.")
    end
    every(u, eff, 500, function(w, s2)
        if w:GetDistance(s2.x, s2.y, s2.z) <= 2 then
            if kind then
                F.heal(w, w:GetMaxHealth() - w:GetHealth())
                tell(w, "You reach the light, and it makes you whole.")
            else
                F.hurt(w, s2.amt * 5, find(s2.by, w))
                tell(w, "You walk into your own corpse candle.")
            end
            finish(eff, key(w), w, "reached")
            return false
        end
    end)
end

def("corpse_candle", harm(function(u, s, amt, d, brew)
    F.candle(u, amt, d, F.applier(u, brew), false)
end), function(u, s, amt, d)
    F.candle(u, amt, d, nil, true)
end)

-- G33 True-Named: the brewer (someone else, on the same map) gains melee and spell hit +100% and
-- ignores the unit's resistances, but only while its target is the named unit (checked every
-- 0.5 s). If the named unit lands a crushing melee blow on the brewer, the knowledge flips: the
-- unit gets the same edge against the brewer instead, for the rest of the effect. Dodge and
-- parry still happen. Ward Use-Name: this file cannot name the unit (a running naming ends), and
-- attacks against it are 1% per strength (max 10%) likelier to miss.
def("true_named", harm(function(u, s, amt, d, brew)
    local by = F.applier(u, brew)
    local b = by and find(by, u)
    if not b or b:GetMapId() ~= u:GetMapId() then
        return
    end
    if state("usename", key(u)) then
        tell(b, u:GetName() .. " cannot be named.")
        return
    end
    local st = begin("named", u, d, "w4f_mk_named")
    st.by, st.flipped = by, false
    st.on_end = function(x, s2)
        F.name_edges(x, s2, true)
    end
    every(u, "named", 500, F.name_edges)
    tell(b, "You learn " .. u:GetName() .. "'s true name: your attacks on it cannot miss.")
    tell(u, "Someone has spoken your true name.")
end), function(u, s, amt, d)
    begin("usename", u, d)
    local x = pct(s, 1, 10)
    F.put3(u, "w4f_usename", -x, -x, -x, d)
    finish("named", key(u), u, "unnamed")
end)

function F.name_edges(x, st, off)
    local id = E.SHAPE_ID.w4f_name_edge
    if not id then
        return
    end
    local b = find(st.by, x)
    if not b or b:IsDead() or b:GetMapId() ~= x:GetMapId() then
        off, b = true, nil
    end
    local holder, other = b, x
    if st.flipped then
        holder, other = x, b
    end
    local loser = st.flipped and b or x
    if loser then
        loser:RemoveAura(id)
    end
    if not holder then
        return
    end
    local on = false
    if not off and other then
        local v = holder:GetVictim()
        if not v and is_player(holder) then
            v = holder:GetSelection()
        end
        on = v ~= nil and key(v) == key(other)
    end
    if on then
        if not holder:HasAura(id) then
            F.put3(holder, "w4f_name_edge", 100, 100, 100, math.min(left(st), 600000))
        end
    else
        holder:RemoveAura(id)
    end
end

-- Swings: outcomes the core does not report ---------------------------------------------------------

F.WATCH_A = { "blade", "inevitable", "banked", "envious", "collector", "named" }
F.WATCH_V = { "ruin", "inevitable", "banked" }

-- The melee swing hook, before the roll: remembers the swing when an effect cares about it; one
-- update later F.resolve reads whether the damage hub saw it land.
-- Whether any state in `list` exists anywhere (a table lookup per effect, no GUID strings): the
-- swing hook runs for every melee swing on the server and leaves at once when nothing watches.
function F.any(list)
    for _, eff in ipairs(list) do
        local t = F.S[eff]
        if t and next(t) then
            return true
        end
    end
    return false
end

function F.swing(a, v)
    if not F.any(F.WATCH_A) and not F.any(F.WATCH_V) then
        return
    end
    local ak, vk = key(a), key(v)
    local watch = false
    for _, eff in ipairs(F.WATCH_A) do
        if state(eff, ak) then
            watch = true
            break
        end
    end
    if not watch then
        for _, eff in ipairs(F.WATCH_V) do
            if state(eff, vk) then
                watch = true
                break
            end
        end
    end
    if not watch then
        return
    end
    local id_c, id_m, id_d = E.SHAPE_ID.w4f_inev_crit, E.SHAPE_ID.w4f_inev_miss, E.SHAPE_ID.w4f_inev_dodge
    F.swings[ak] = {
        vk = vk, vguid = v:GetGUID(), t = now(), landed = false,
        fo = (id_c and a:HasAura(id_c)) or (id_m and a:HasAura(id_m)) or false,
        fv = (id_d and v:HasAura(id_d)) or false,
    }
    later(a, 1, function(x)
        F.resolve(x)
    end)
end

function F.resolve(a)
    local ak = key(a)
    local sw = F.swings[ak]
    F.swings[ak] = nil
    if not sw or age(sw.t) > 3000 then
        return
    end
    local v = find(sw.vguid, a)
    if not v then
        return
    end
    local vk = sw.vk
    if sw.landed then
        local big = F.big(ak, sw.landed)
        local bl = state("blade", ak)
        if bl and not v:IsDead() then
            F.hurt(v, sw.landed * bl.frac * 2, a)
            F.hurt(v, sw.landed * bl.frac * 0.7, a)
        end
        if big then
            if state("envious", ak) then
                F.sting(a)
            end
            local bm = state("banked", ak)
            if bm then
                F.bank(a, bm)
            end
            local nm = state("named", ak)
            if nm and not nm.flipped and tostring(nm.by) == vk then
                nm.flipped = true
                F.name_edges(a, nm)
                tell(a, "Your blow turns the knowledge around: now YOU know " .. v:GetName() .. "'s name.")
                tell(v, a:GetName() .. " turns your knowledge of its name against you.")
            end
        end
        local inv = state("inevitable", ak)
        if inv then
            if sw.fo then
                F.inev_clear(a)
            elseif big then
                put(a, "w4f_inev_crit", 100, math.min(10000, left(inv)))
            end
        end
        if sw.fv and state("inevitable", vk) then
            unput(v, "w4f_inev_dodge")
        end
        return
    end
    if v:IsDead() then
        return
    end
    local ru = state("ruin", vk)
    if ru and not F.cooling(a, "ruin", 1500) then
        F.hurt(a, ru.amt * 0.6, nil)
    end
    local bm = state("banked", vk)
    if bm then
        F.bank(v, bm)
    end
    local iv = state("inevitable", vk)
    if iv then
        if sw.fv then
            unput(v, "w4f_inev_dodge")
        else
            put(v, "w4f_inev_dodge", 100, math.min(10000, left(iv)))
        end
    end
    local inv = state("inevitable", ak)
    if inv then
        if sw.fo then
            F.inev_clear(a)
        elseif not state("charm", ak) then
            F.put3(a, "w4f_inev_miss", -100, -100, nil, math.min(10000, left(inv)))
        end
    end
    local cl = state("collector", ak)
    if cl and cl.wager == "hits" and not cl.done then
        F.wager_end(a, cl, false)
    end
end

-- The damage rewrite (one hub entry for the whole section) ------------------------------------------

function F.on_damage(a, v, amount)
    if F.emit > 0 or not v or not amount then
        return
    end
    local vk = key(v)
    local ak = a and key(a)
    local out = amount
    if amount > 0 then
        local lh = F.last_hit[vk]
        if lh then
            lh.amt, lh.t = amount, now()
        else
            F.last_hit[vk] = { amt = amount, t = now() }
        end
        local sw = ak and F.swings[ak]
        if sw and sw.vk == vk and not sw.landed then
            sw.landed = amount
        end
    end
    -- The victim's side.
    local fz = F.frozen[vk]
    if fz then
        if age(fz.t) < fz.ms then
            fz.bank = math.min(fz.cap, fz.bank + out)
            return 0
        end
        F.frozen[vk] = nil
    end
    if state("unchanging", vk) or state("sleeper", vk) or state("cyst", vk) then
        return 0
    end
    if out >= v:GetMaxHealth() * 0.1 and state("timeless", vk) then
        later(v, 1, F.wake)
    end
    local col = state("collateral", vk)
    if col and a and ak ~= vk and out > 0 and F.collateral(a, v, out, col) then
        return 0
    end
    local slot = state("slot", vk)
    if slot and slot.bonus == "horseshoe" and out > 0 then
        slot.bonus = nil
        out = math.floor(out * 0.5)
    end
    if out >= v:GetHealth() and out > 0 then
        local bm = state("banked", vk)
        if bm and bm.n >= 3 and not F.cooling(v, "miracle", 30000) then
            bm.n = bm.n - 3
            out = math.max(0, v:GetHealth() - 1)
            later(v, 1, function(x)
                F.show(x, "w4f_mk_banked", bm.n)
                tell(x, "A banked miracle: the killing blow misses its mark.")
            end)
        elseif F.jackpot(slot) then
            out = math.max(0, v:GetHealth() - 1)
        end
    end
    -- The attacker's side.
    if a and ak ~= vk and out > 0 then
        local as = state("slot", ak)
        if as then
            if as.bonus == "cherries" then
                as.bonus = nil
                out = math.floor(out * 1.5)
            elseif as.bonus == "sevens" then
                as.bonus = nil
                out = out * 2
            end
            if not as.bonus and (not as.next_roll or age(as.next_roll) >= 6000) then
                as.next_roll = now()
                later(a, 1, F.slot_roll)
            end
        end
        local db = state("debt", ak)
        if db and not is_player(a) and (not db.last or age(db.last) >= 2000) then
            db.last = now()
            later(a, 1, F.debt_use)
        end
        local cl = state("collector", ak)
        if cl and not cl.done then
            cl.hits = cl.hits + 1
            if cl.wager == "quick" or (cl.wager == "hits" and cl.hits >= 3) then
                later(a, 1, function(x)
                    local c2 = state("collector", key(x))
                    if c2 then
                        F.wager_end(x, c2, true)
                    end
                end)
            end
        end
        if out >= v:GetHealth() then
            if state("envious", ak) then
                later(a, 1, F.sting)
            end
            local rd = state("riddle", ak)
            if rd and rd.cond == "beast" and is_creature(v) and v:GetCreatureType() == C.BEAST then
                rd.met = true
            end
        end
    end
    if out ~= amount then
        return out
    end
end

-- The heal rewrite: (healer, receiver, effective gain); the hub moves the health itself.
function F.on_heal(h, r, gain)
    if F.emit > 0 or not r or not gain or gain <= 0 then
        return
    end
    local rk = key(r)
    if state("unchanging", rk) then
        return 0
    end
    local slot = state("slot", rk)
    if slot and slot.bonus == "bells" then
        slot.bonus = nil
        return math.floor(gain * 1.5)
    end
end

-- Hooks --------------------------------------------------------------------------------------------

-- Runs a hook body under pcall; a failure is logged once per hook and changes nothing.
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

E.on_damage(function(a, v, amount)
    return F.guard("damage rewrite", F.on_damage, a, v, amount)
end)
E.on_heal(function(h, r, gain)
    return F.guard("heal rewrite", F.on_heal, h, r, gain)
end)

-- Periodic ticks (caster, target): damage AND heal-over-time ticks (see the header). Caches the
-- tick for Ripening; Timeless, Kept Sleeper and Encystment hold it at 0; Digitalis Pulse doubles
-- every second tick and drops the others; Time Fault turns it the other way.
function F.periodic(caster, target, amount, info)
    local tk = target and key(target)
    if not tk or not info or not amount then
        return
    end
    local name = info:GetName()
    local heal_tick = info:HasAura(8) or info:HasAura(20)
    local pk = tk .. ":" .. name
    local c = F.ticks[pk]
    if c then
        local gap = age(c.t)
        if gap >= 500 and gap <= 10000 then
            c.period = gap
        end
        c.amt, c.t, c.heal = amount, now(), heal_tick
    else
        F.ticks[pk] = { amt = amount, t = now(), period = 3000, heal = heal_tick }
    end
    if state("timeless", tk) or state("sleeper", tk) or state("cyst", tk) then
        return 0
    end
    local out = amount
    if state("digitalis", tk) then
        local p = F.pulse[pk]
        if not p then
            p = { n = 0 }
            F.pulse[pk] = p
        end
        p.n, p.t = p.n + 1, now()
        out = (p.n % 2 == 1) and 0 or amount * 2
    end
    if out > 0 and state("fault", tk) and not state("straight", tk)
        and not (caster and state("straight", key(caster))) then
        if heal_tick then
            -- Never lethal, for any unit: a friendly heal must never kill a player, a pet or a
            -- friendly NPC that carries the fault.
            later(target, 1, function(x)
                F.hurt(x, out, nil, true)
            end)
        else
            later(target, 1, function(x)
                F.heal(x, out)
            end)
        end
        return 0
    end
    if out ~= amount then
        return out
    end
end

local function on_periodic(_, caster, target, amount, info)
    return F.guard("periodic hook", F.periodic, caster, target, amount, info)
end
RegisterPlayerEvent(68, on_periodic) -- PLAYER_EVENT_ON_MODIFY_PERIODIC_DAMAGE_AURAS_TICK
RegisterAllCreatureEvent(9, on_periodic) -- ALL_CREATURE_EVENT_ON_MODIFY_PERIODIC_DAMAGE_AURAS_TICK

-- Melee swings (attacker, target), before the roll: observe only.
local function on_swing(_, attacker, target)
    if attacker and target then
        F.guard("swing hook", F.swing, attacker, target)
    end
end
RegisterPlayerEvent(69, on_swing) -- PLAYER_EVENT_ON_MODIFY_MELEE_DAMAGE
RegisterAllCreatureEvent(10, on_swing) -- ALL_CREATURE_EVENT_ON_MODIFY_MELEE_DAMAGE

-- Aura ledger; Unchanging strips auras others put on it; Nazar shatters on the next harmful one;
-- Envious Eye stings on a new buff.
F.WATCH_AURA = { "unchanging", "nazar", "envious" }

function F.aura_apply(u, aura)
    -- Creature auras out of combat (patrol buffs, scripts, idle casters in every loaded grid) are
    -- left out unless an aura-watching state exists: the hook stays cheap server-wide. Ripening
    -- and the stasis holds see what lands on a creature once it fights.
    local fighting = not is_creature(u) or u:IsInCombat()
    if not fighting and not F.any(F.WATCH_AURA) then
        return
    end
    if fighting then
        F.ledger_add(u, aura)
    end
    local k = key(u)
    local un, nz, en = state("unchanging", k), state("nazar", k), state("envious", k)
    if not un and not nz and not en then
        return
    end
    local id = aura:GetAuraId()
    if id >= C.SHAPE_LOW and id <= C.SHAPE_HIGH then
        return
    end
    local md = aura:GetMaxDuration()
    if not md or md <= 0 then
        return -- passive and permanent auras (forms, mounts) are never touched
    end
    local info = GetSpellInfo(id)
    if not info then
        return
    end
    local cg = aura:GetCasterGUID()
    local own = cg ~= nil and tostring(cg) == k
    if un and not own then
        later(u, 1, function(x)
            if state("unchanging", key(x)) then
                x:RemoveAura(id)
            end
        end)
        return
    end
    if nz and not own and not info:IsPositive() then
        later(u, 1, function(x)
            if state("nazar", key(x)) then
                x:RemoveAura(id)
                finish("nazar", key(x), x, "shattered")
                tell(x, "Your nazar shatters, and the harm with it.")
            end
        end)
        return
    end
    if en and info:IsPositive() then
        later(u, 1, F.sting)
    end
end

local function on_aura_apply(_, unit, aura)
    if unit and aura then
        F.guard("aura apply hook", F.aura_apply, unit, aura)
    end
end
RegisterPlayerEvent(64, on_aura_apply) -- PLAYER_EVENT_ON_AURA_APPLY
RegisterAllCreatureEvent(5, on_aura_apply) -- ALL_CREATURE_EVENT_ON_AURA_APPLY

-- Ledger; cancelling the Kept Sleeper marker wakes the sleeper; a stasis or Unchanging whose own
-- aura is removed (trinket, dispel, death) ends at once with its whole undo, so an immunity, held
-- timers or the stone shape never outlive it.
F.BREAKS = { w4f_freeze = "timeless", w4f_sleep = "sleeper", w4f_cyst = "cyst", w4f_unchanging = "unchanging" }

function F.aura_remove(u, aura, mode)
    local id = aura:GetAuraId()
    if id < C.SHAPE_LOW or id > C.SHAPE_HIGH then
        -- Out-of-combat creatures were never ledgered (a stale entry is dropped by F.auras or
        -- the sweep): the hook leaves at once for them.
        if not is_creature(u) or u:IsInCombat() or u:IsDead() then
            F.ledger_remove(u, aura)
        end
        return
    end
    if mode == C.REMOVE_CANCEL and id == E.SHAPE_ID.w4f_mk_sleeper then
        local k = key(u)
        if state("sleeper", k) then
            later(u, 1, function(x)
                finish("sleeper", k, x, "cancel")
            end)
        end
        return
    end
    for shape_key, eff in pairs(F.BREAKS) do
        if id == E.SHAPE_ID[shape_key] then
            local k = key(u)
            if state(eff, k) then
                -- Deferred: a recast removes the aura before it lands again.
                later(u, 1, function(x)
                    if state(eff, k) and not x:HasAura(id) then
                        finish(eff, k, x, "broken")
                    end
                end)
            end
            return
        end
    end
end

local function on_aura_remove(_, unit, aura, mode)
    if unit and aura then
        F.guard("aura remove hook", F.aura_remove, unit, aura, mode)
    end
end
RegisterPlayerEvent(67, on_aura_remove) -- PLAYER_EVENT_ON_AURA_REMOVE
RegisterAllCreatureEvent(8, on_aura_remove) -- ALL_CREATURE_EVENT_ON_AURA_REMOVE

-- A player's cast: Paradox's record (spells with a power cost only, so an item's use is never
-- refunded), Dawdle's stalls, Probability Debt, Clockwork Limit. Triggered casts count for none.
-- The hook's skipCheck is no triggered flag (Spell::prepare casts every instant with cast(true))
-- and ALE's Spell has no IsTriggered: as wave 4a, only spells the player knows are acts.
function F.on_cast(p, spell)
    local id = spell:GetEntry()
    if id >= C.SHAPE_LOW and id <= C.SHAPE_HIGH then
        return
    end
    local k = key(p)
    local cost = spell:GetPowerCost() or 0
    if cost > 0 then
        F.last_cast[k] = { id = id, cost = cost, ptype = p:GetPowerType(), t = now() }
    end
    if C.NOT_ABILITY[id] or not p:HasSpell(id) then
        return
    end
    local dw = state("dawdle", k)
    if dw and math.random() < dw.chance and not F.cooling(p, "stall", 3000) then
        later(p, 1, function(x)
            local s2 = state("dawdle", key(x))
            if s2 then
                put(x, "w4f_stall", 0, math.min(1000, left(s2)))
            end
        end)
    end
    if state("debt", k) then
        later(p, 1, F.debt_use)
    end
    if F.S.clockwork and next(F.S.clockwork) then
        F.clock_count(p)
    end
end

RegisterPlayerEvent(5, function(_, player, spell) -- PLAYER_EVENT_ON_SPELL_CAST
    if player and spell then
        F.guard("cast hook", F.on_cast, player, spell)
    end
end)

-- Logout: every state of this player ends now (its undo runs while the player is at hand).
function F.logout(p)
    local k = key(p)
    local mine = {}
    for eff, t in pairs(F.S) do
        if t[k] then
            table.insert(mine, eff)
        end
    end
    for _, eff in ipairs(mine) do
        finish(eff, k, p, "logout")
    end
    F.ledger[k], F.swings[k], F.ema[k], F.last_cast[k], F.last_hit[k], F.frozen[k] = nil, nil, nil, nil, nil, nil
end

RegisterPlayerEvent(4, function(_, player) -- PLAYER_EVENT_ON_LOGOUT
    if player then
        F.guard("logout hook", F.logout, player)
    end
end)

-- Sweep: once a minute, drop what outlived its use (despawned creatures never end their states).
-- A player still online whose end timer was lost gets its undo now.
function F.sweep()
    for eff, t in pairs(F.S) do
        local stale = {}
        for k, s in pairs(t) do
            if age(s.t0) > s.ms + 60000 then
                table.insert(stale, k)
            end
        end
        for _, k in ipairs(stale) do
            local p = GetPlayerByGUID(t[k].guid)
            if p then
                finish(eff, k, p, "end")
            else
                t[k] = nil
            end
        end
    end
    for k, l in pairs(F.ledger) do
        for id, at in pairs(l) do
            if id ~= "n" and age(at) > 2 * 3600000 then
                l[id] = nil
                l.n = l.n - 1
            end
        end
        if l.n <= 0 then
            F.ledger[k] = nil
        end
    end
    local function drop(tbl, field, ms)
        local old = {}
        for k, e in pairs(tbl) do
            if age(e[field] or 0) > ms then
                table.insert(old, k)
            end
        end
        for _, k in ipairs(old) do
            tbl[k] = nil
        end
    end
    drop(F.ticks, "t", 60000)
    drop(F.pulse, "t", 60000)
    drop(F.swings, "t", 10000)
    drop(F.ema, "t", 300000)
    drop(F.last_cast, "t", 60000)
    drop(F.last_hit, "t", 60000)
    drop(F.coins, "t", 3600000)
    local fz = {}
    for k, e in pairs(F.frozen) do
        if age(e.t) > e.ms + 60000 then
            table.insert(fz, k)
        end
    end
    for _, k in ipairs(fz) do
        F.frozen[k] = nil
    end
    local cds = {}
    for k, c in pairs(F.cd) do
        if age(c.t) > c.ms then
            table.insert(cds, k)
        end
    end
    for _, k in ipairs(cds) do
        F.cd[k] = nil
    end
end

CreateLuaEvent(function()
    F.guard("sweep", F.sweep)
end, 60000, 0)

local count = 0
for _ in pairs(F.added) do
    count = count + 1
end
log(string.format("wave 4b (time and fate): %d effects, shapes 858700-858770", count))
