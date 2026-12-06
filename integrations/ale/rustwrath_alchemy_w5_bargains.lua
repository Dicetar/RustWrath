--[[
RustWrath alchemy, wave 5b: catalog section Q, "Bargains and prices" (big power with a bill attached).
ALE (Eluna) Lua 5.2, live: no core rebuild, no restart.

Design: docs/architecture/alchemy-essence-mixing.md. Effects and verdicts:
.scratch/project-b/research/alchemy-effect-catalog.md and feasibility-L-Q-uniques-modifiers.md, section Q.
Every GO row is built here (section Q has no SIMPLIFY, HARD or NO row). Skipped: Q10 Hemalurgic Edge
(GO+C: the whisper pulse and hidden health bar are client work, wave 9).

How it plugs in (the engine's Extension API, end of rustwrath_alchemy_effects.lua):
- one data row per effect in RUSTWRATH_ALCHEMY_DATA.effects (ids are stable forever);
- each effect's behaviour (E.define) and its spell shapes (E.shape, fixed ids 858900-858936 of this
  file's block 858900-858999: never reuse or renumber one, append new shapes at the end);
- one damage observer (E.on_damage) and one heal rewrite (E.on_heal);
- its own hooks, each registered once at load: login (3), logout (4), spell cast (5), kill player (6),
  kill creature (7), killed by creature (8), give XP (12), resurrect (36), loot money (37), pet kill
  (58) and one player gossip menu (858950); the aura apply (64, creatures 5) and aura remove (67,
  creatures 8) hooks fire for every aura on the server, so they are registered only while a bargain
  that needs them runs and cancelled by the sweep afterwards. None of them is a boolean hook
  (START_HOOK, no default to refuse); XP returns a number (the new amount) or nil (unchanged), the
  rest return nothing. Every body runs under pcall and every hook leaves at once when nobody carries
  the effect it serves.

The price rules (from the reviews of earlier waves):
- A price is paid by the bearer alone, is bounded and temporary, and comes due INSIDE the effect's own
  time: the power holds for the first part of the duration and the bill for the rest, so no debuff,
  root or drain outlives the effect.
- No price kills: health prices are set (not dealt through the shared damage hub, where another
  wave's rewrite could raise them) and stop at 1 health for every unit; a creature's starving or
  lightning never makes a free kill either.
- Every bargain is forgiven at death (a 2 s watcher per bargain, and the resurrect hook for a quick
  resurrection), so a bill never comes due after a death for a power the death already took.
- Nothing is taken for good: no item, money, XP, reputation, talent or spell. Wish Debt's "bleeding
  experience" is halved XP gains while the debt runs; Fair Price's "something it values" is a weakness
  for the time it cut short; the Starving Worm eats what the bearer eats (food and drink it uses
  itself) and its kills, never an item from the bags.
- Money from nothing (Real Stakes' doubled coin): the bonus is a copy of looted coin, at most level x 10
  copper per loot and level x 100 copper per character per hour, however many brews are drunk; in the
  first hour after a Lua reload the allowance grows with the time since the load, so reloads never
  reset the hourly cap into a farm.
  Reputation is not doubled (the hook hands an absolute standing near caps; too easy to corrupt), and
  no loot is duplicated.
- Cooldown resets (Value Exchange) only for spells whose whole cooldown is 30 s or less.
- Nothing is persisted. A bargain ends (forgiven, no bill) at logout and death, and a player's shapes
  of this block are stripped at login, at logout and for every player online when the script loads,
  so a relog or a Lua reload never leaves a price behind.
- Hostile-only searches: Secret Price's leak reaches at most 10 hostile players and pulls an idle
  ordinary hostile creature (no boss, guard, civilian, service or quest NPC, pet or summon);
  Breakthrough Tribulation's lightning splashes only attackable units hostile to the bearer (players
  only under PvP rules: battleground, arena, both free-for-all or both PvP-flagged);
  same-side players never take raw damage from each other; neutral NPCs, vendors, guards and pets are
  never touched.
- A bargain is struck once: drinking it again while it runs does nothing (a smoke cloud's pulses
  cannot refresh the power and skip the bill).

Changed meanings (the catalog sentence could not be built as written under the rules above):
- Q1 Two-Year Flame "ends in the unit's death": it ends spent instead - a player's health drops to a
  tenth (never below 1) and every unit burns out (damage and healing down) for the last fifth.
- Q3 Fair Price: the cost of ending it early is a matching weakness for the time cut short.
- Q5 Muse's Kiss: no bonus crafted copy (it would duplicate items); crits and the life cost only.
- Q8 Starving Worm: fed by eating or drinking and by kills, not by a reagent taken from the bags.
- Q13 Real Stakes: the "lasting" penalty lasts until the effect would have ended (10 min at most).
- Q16 Breakthrough Tribulation: the lightning never kills (it stops at 1 health).

Install: copy into the server's lua_scripts with the other alchemy files. It loads after
rustwrath_alchemy_effects.lua and rustwrath_alchemy_data.lua (alphabetical), before the engine's
setup event makes the shapes live.
]]

local E = RUSTWRATH_ALCHEMY_EFFECTS
local DATA = RUSTWRATH_ALCHEMY_DATA

local function log(text)
    PrintInfo("[alchemy w5 bargains] " .. tostring(text))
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
    cd = {}, -- "what:guid key" -> { t, ms }: cooldowns
    last_cast = {}, -- player guid key -> { id, t }: the last spell cast (Value Exchange's reset)
    purse = {}, -- player guid key -> { n, t }: Real Stakes' bonus copper this hour
    owed = {}, -- player guid key -> { till, s }: Real Stakes' penalty, due at resurrection
    failed = {}, -- hook name -> true once its failure was logged
    loaded = GetCurrTime(), -- when this script loaded (Real Stakes' purse after a reload)
}

local C = {
    BASE = 858900,
    LAST = 858936, -- the last shape id in use (login and logout strip BASE..LAST)
    MENU = 858950, -- player gossip menu id (Value Exchange, Golden Sphere)
    NPC_TEXT = 1, -- stock "Greetings" header text
    GOSSIP_SELECT = 2,
    S_VALUE = 1, S_SPHERE = 2, S_NO = 3, -- gossip senders
    TRIGGER = 12999, -- World Invisible Trigger: never a target
    CRITTER = 8, -- creature type: critters never count as kills or deaths
    ALL = 127, PHYSICAL = 1, NATURE = 8,
    SHAPE_LOW = 858000, SHAPE_HIGH = 859999, -- alchemy's own shapes: never food, never counted
    REMOVE_CANCEL = 2, REMOVE_DISPEL = 3, -- AuraRemoveMode (SpellAuraDefines.h)
    POWER_MANA = 0,
    -- UpdateFields.h: UNIT_FIELD_FLAGS = OBJECT_END (6) + 0x35; PLAYER_DUEL_ARBITER = UNIT_END (0x94).
    UNIT_FIELD_FLAGS = 59,
    DUEL_ARBITER = 148,
    -- UNIT_FLAG_NON_ATTACKABLE 0x2 | UNIT_FLAG_NOT_ATTACKABLE_1 0x80 | UNIT_FLAG_IMMUNE_TO_PC 0x100
    -- | UNIT_FLAG_NOT_SELECTABLE 0x02000000.
    UNIT_UNTOUCHABLE = 33554818,
    LEAK_MAX = 10, -- Secret Price: at most this many hostile players hear each leak
    SCHOOL_NATURE = 3, -- SpellSchools index for Unit:DealDamage
    -- spell_dbc Attributes: SPELL_ATTR0_AURA_IS_DEBUFF (0x04000000) | SPELL_ATTR0_NO_AURA_CANCEL
    -- (0x80000000), as waves 2 and 4.
    DEBUFF = "(`Attributes` | 67108864 | 2147483648)",
    NOCANCEL = "(`Attributes` | 2147483648)",
    KEEP = "`Attributes`", -- the shell's own: the player may right-click it away
}

-- Effect rows ------------------------------------------------------------------------------------
-- Texts travel over the addon protocol: no ':' '|' ';' or TAB, and no commas.

local ROWS = {
    { id = "two_year_flame", anchor = "heat", name = "Two-Year Flame",
        effect = "Every power you have burns far brighter and cannot be put out - until the flame spends you and you burn out",
        harmful = false },
    { id = "wish_debt", anchor = "chaos", name = "Wish Debt",
        effect = "A huge surge of power now - then the debt comes due and you grow weaker and learn at half speed",
        harmful = false },
    { id = "fair_price", anchor = "law", name = "Fair Price",
        effect = "A strong blessing - but ending it early costs you an equal weakness for the time cut short",
        harmful = false },
    { id = "secret_price", anchor = "mind", name = "Secret Price",
        effect = "Great strength - but your whereabouts and health are whispered to every enemy nearby",
        harmful = false },
    { id = "muses_kiss", anchor = "life", name = "Muse's Kiss",
        effect = "Your spells and blows turn brilliant and crit far more often - but every success costs a little life",
        harmful = false },
    { id = "spend_before_sunset", anchor = "chaos", name = "Spend Before Sunset",
        effect = "A windfall of power and speed - spend it all before sunset or be rooted and drained as payment",
        harmful = false },
    { id = "value_exchange", anchor = "life", name = "Value Exchange",
        effect = "Pay part of your life to buy a blessing of your choice or a ready spell - the life returns when it ends",
        harmful = false },
    { id = "starving_worm", anchor = "life", name = "Starving Worm",
        effect = "A living worm grants you great vigour - feed it by eating or killing every minute or it bites",
        harmful = false },
    { id = "creeping_hunger", anchor = "life", name = "Creeping Hunger",
        effect = "Your weapon hits far harder - but it must feed on blows or kills every few seconds or it eats your health",
        harmful = false },
    { id = "prides_harvest", anchor = "life", name = "Pride's Harvest",
        effect = "Every kill makes you stronger - but at the end the harvest turns into an equal weakness",
        harmful = false },
    { id = "golden_sphere", anchor = "chaos", name = "Golden Sphere",
        effect = "Once a life ends near you the sphere grants a great boon of your choice",
        harmful = false },
    { id = "real_stakes", anchor = "chaos", name = "Real Stakes",
        effect = "Experience and coin you earn are doubled - but dying while staked weakens you until it ends",
        harmful = false },
    { id = "even_trade", anchor = "law", name = "Even Trade",
        effect = "Stronger blows and heals - but every heal drains as much mana and every hit costs a slice of your health",
        harmful = false },
    { id = "rebound_toll", anchor = "law", name = "Rebound Toll",
        effect = "Pile on too many blessings and the toll is taken - an arm or a leg or your voice stops working for a while",
        harmful = true },
    { id = "breakthrough_tribulation", anchor = "storm", name = "Breakthrough Tribulation",
        effect = "Lightning strikes you and everyone hostile beside you - survive the trial for a huge empowerment",
        ward = "Lightning Rod - you draw your friends' tribulation strikes to yourself and resist lightning", harmful = false },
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

-- Shapes: 858900-858936 ---------------------------------------------------------------------------
-- Every shape is cast by the unit on itself (put, or F.put3 for shapes with several amounts).

local function shape(n, k, aura, misc, name, icon, attrs, set)
    local cols = { Attributes = attrs }
    for col, v in pairs(set or {}) do
        cols[col] = v
    end
    E.shape({ id = C.BASE + n, key = k, aura = aura, misc = misc, set = cols, display = { name, icon } })
end

-- Effect `i` (2 or 3) of a shape as another aura (amounts come from F.put3).
local function more(set, i, aura, misc)
    set["Effect_" .. i] = "6"
    set["EffectAura_" .. i] = tostring(aura)
    set["EffectMiscValue_" .. i] = tostring(misc or 0)
    set["ImplicitTargetA_" .. i] = "1"
    set["ImplicitTargetB_" .. i] = "0"
    set["EffectBasePoints_" .. i] = "0"
    set["EffectDieSides_" .. i] = "0"
    set["EffectAuraPeriod_" .. i] = "0"
    set["EffectRadiusIndex_" .. i] = "0"
    set["EffectTriggerSpell_" .. i] = "0"
    return set
end

-- A dummy aura (4) that shows a state.
local function marker(n, k, name, icon, attrs)
    shape(n, k, 4, 0, name, icon, attrs, { EffectAuraPeriod_1 = "0" })
end

-- Prices cannot be dispelled (dispel type none) or cancelled.
local function price(set)
    set = set or {}
    set.DispelType = "0"
    return set
end

shape(0, "w5b_flame", 79, C.ALL, "Two-Year Flame", "Spell_Fire_Incinerate", C.NOCANCEL,
    price(more(more({}, 2, 136), 3, 192)))
shape(1, "w5b_burnout", 79, C.ALL, "Burnt Out", "Spell_Fire_BlueImmolation", C.DEBUFF, price(more({}, 2, 136)))
shape(2, "w5b_wish", 79, C.ALL, "Granted Wish", "Spell_Holy_PowerInfusion", C.NOCANCEL, more(more({}, 2, 192), 3, 65))
shape(3, "w5b_debt", 79, C.ALL, "Wish Debt", "Spell_Shadow_DeathPact", C.DEBUFF, price())
shape(4, "w5b_fair", 29, -1, "Fair Price", "INV_Misc_Coin_02", C.KEEP, more({}, 2, 79, C.ALL))
shape(5, "w5b_fair_due", 29, -1, "Price Paid", "INV_Misc_Coin_04", C.DEBUFF, price(more({}, 2, 79, C.ALL)))
shape(6, "w5b_secret", 79, C.ALL, "Secret Price", "Spell_Shadow_Charm", C.KEEP, more({}, 2, 136))
-- Crit (290), spell crit (57) and healing done (136).
shape(7, "w5b_muse", 290, 0, "Muse's Kiss", "Spell_Holy_MindVision", C.KEEP, more(more({}, 2, 57), 3, 136))
shape(8, "w5b_windfall", 192, 0, "Windfall", "INV_Misc_Coin_01", C.NOCANCEL, more({}, 2, 65))
shape(9, "w5b_sunset_root", 26, 0, "Sunset Payment", "Spell_Nature_StrangleVines", C.DEBUFF, price({ Mechanic = "7" }))
marker(10, "w5b_mk_value", "Value Exchange", "INV_Misc_Coin_03", C.NOCANCEL)
shape(11, "w5b_value_paid", 34, 0, "Value Paid", "Spell_Shadow_LifeDrain", C.DEBUFF, price())
shape(12, "w5b_value_might", 79, C.ALL, "Bought Might", "Spell_Shadow_UnholyFrenzy", C.NOCANCEL)
shape(13, "w5b_value_speed", 192, 0, "Bought Speed", "Spell_Nature_Lightning", C.NOCANCEL, more({}, 2, 65))
shape(14, "w5b_value_ward", 69, C.ALL, "Bought Ward", "Spell_Holy_PowerWordShield", C.NOCANCEL)
-- All stats % (137, misc -1) and health regen (84).
shape(15, "w5b_worm_boon", 137, -1, "Starving Worm", "INV_Misc_MonsterTail_03", C.KEEP, more({}, 2, 84))
marker(16, "w5b_mk_hungry", "Hungry Worm", "Ability_Hunter_Pet_Worm", C.DEBUFF)
shape(17, "w5b_hunger_edge", 79, C.PHYSICAL, "Creeping Hunger", "Ability_Warrior_Rampage", C.KEEP)
marker(18, "w5b_mk_starving", "Starving Blade", "Spell_Shadow_LifeDrain", C.DEBUFF)
shape(19, "w5b_pride", 29, -1, "Pride's Harvest", "Spell_Holy_SealOfMight", C.NOCANCEL)
shape(20, "w5b_pride_fall", 29, -1, "Pride's Fall", "Spell_Shadow_CurseOfTounges", C.DEBUFF, price())
marker(21, "w5b_mk_sphere", "Golden Sphere", "INV_Misc_Gem_Pearl_04", C.NOCANCEL)
shape(22, "w5b_sphere_might", 79, C.ALL, "Sphere of Might", "Spell_Holy_SurgeOfLight", C.NOCANCEL, more({}, 2, 136))
-- Melee haste (192), cast speed (65) and run speed (31).
shape(23, "w5b_sphere_haste", 192, 0, "Sphere of Haste", "Spell_Nature_Lightning", C.NOCANCEL,
    more(more({}, 2, 65), 3, 31))
shape(24, "w5b_sphere_bulwark", 87, C.ALL, "Sphere of Bulwark", "Spell_Holy_DevotionAura", C.NOCANCEL)
shape(25, "w5b_sphere_renewal", 118, 0, "Sphere of Renewal", "Spell_Nature_Rejuvenation", C.NOCANCEL, more({}, 2, 84))
marker(26, "w5b_mk_stakes", "Real Stakes", "INV_Misc_Dice_01", C.NOCANCEL)
shape(27, "w5b_stakes_lost", 79, C.ALL, "Stakes Lost", "INV_Misc_Dice_02", C.DEBUFF, price(more({}, 2, 136)))
-- A creature with stakes: damage done (79) and taken (87) up.
shape(28, "w5b_stakes_creature", 79, C.ALL, "Real Stakes", "INV_Misc_Dice_01", C.NOCANCEL, more({}, 2, 87, C.ALL))
shape(29, "w5b_even", 79, C.ALL, "Even Trade", "Spell_Holy_SealOfWisdom", C.KEEP, more({}, 2, 118))
marker(30, "w5b_mk_toll", "Rebound Toll", "Spell_Shadow_DeathPact", C.DEBUFF)
shape(31, "w5b_toll_arm", 67, 0, "Toll - Arm", "Ability_Warrior_Disarm", C.DEBUFF, { Mechanic = "1" })
shape(32, "w5b_toll_leg", 26, 0, "Toll - Leg", "Spell_Nature_StrangleVines", C.DEBUFF, { Mechanic = "7" })
shape(33, "w5b_toll_head", 27, 0, "Toll - Voice", "Spell_Holy_Silence", C.DEBUFF, { Mechanic = "9" })
marker(34, "w5b_mk_trib", "Tribulation", "Spell_Nature_CallStorm", C.KEEP)
shape(35, "w5b_ascended", 79, C.ALL, "Breakthrough", "Spell_Nature_LightningOverload", C.NOCANCEL,
    more(more({}, 2, 136), 3, 192))
shape(36, "w5b_rod", 22, C.NATURE, "Lightning Rod", "Spell_Nature_LightningShield", C.NOCANCEL)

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

-- Ends a state now. `u` is the unit when it is at hand (then on_end runs with the reason).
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
    if s.on_end then
        local ok, err = pcall(s.on_end, u, s, why or "end")
        if not ok then
            log(eff .. ": ending failed: " .. tostring(err))
        end
    end
end

-- A one-amount shape for `ms` (always positive: an aura cast with no duration would never end).
local function put(u, k, amount, ms)
    if not u or not ms or ms < 1 or not E.SHAPE_ID[k] or u:IsDead() then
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

-- Generations of multi-amount shapes' removal timers.
F.gen3 = {}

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
    -- The entry is dropped by its timer, or by the sweep when the unit despawned first.
    local gk = key(u) .. ":" .. id
    F.gen = F.gen + 1
    local gen = F.gen
    F.gen3[gk] = { n = gen, t = now(), ms = ms }
    u:RegisterEvent(function(_, _, _, x)
        local g = F.gen3[gk]
        if g and g.n == gen then
            F.gen3[gk] = nil
            x:RemoveAura(id)
        end
    end, ms, 1)
    return true
end

-- Starts a bargain for `ms`, or returns nil when one already runs on the unit (a bargain is struck
-- once: re-drinking or a smoke pulse cannot refresh the power and skip the bill).
-- Generations come from one counter for the whole file (never per unit): a bargain that ended early
-- (death, cancel, logout) and was struck again must never be served by the old one's pending
-- timers, which would end the new one early or run its bill at the old time.
F.gen = 0

local function begin(eff, u, ms)
    F.S[eff] = F.S[eff] or {}
    local k = key(u)
    if state(eff, k) then
        return nil
    end
    F.gen = F.gen + 1
    local s = { gen = F.gen, t0 = now(), ms = math.max(1, math.floor(ms)), guid = u:GetGUID() }
    F.S[eff][k] = s
    local gen = s.gen
    u:RegisterEvent(function(_, _, _, obj)
        local cur = F.S[eff] and F.S[eff][k]
        if cur and cur.gen == gen then
            finish(eff, k, obj, "end")
        end
    end, s.ms, 1)
    -- Every bargain is forgiven at death: a unit that dies (and may be resurrected or respawn inside
    -- the duration) never pays a bill or keeps a timer for a power it lost with its auras.
    u:RegisterEvent(function(id, _, _, obj)
        local cur = F.S[eff] and F.S[eff][k]
        if not cur or cur.gen ~= gen then
            obj:RemoveEventById(id)
        elseif obj:IsDead() then
            obj:RemoveEventById(id)
            finish(eff, k, obj, "death")
        end
    end, 2000, math.floor(s.ms / 2000) + 2)
    if F.aura_hooks and (F.WATCHED[eff]) then
        F.aura_hooks(true)
    end
    return s
end

-- Runs fn(unit, state) every `period` ms while the state lasts; fn returning false stops it. A dead
-- unit ends the state (reason "death": every bargain is forgiven at death).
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

-- Runs fn(unit, state) once, `ms` after now, only if the same state still runs then (so no shape
-- is ever cast for a bargain that has ended).
local function at(u, eff, ms, fn)
    local k = key(u)
    local s = F.S[eff] and F.S[eff][k]
    if not s then
        return
    end
    local gen = s.gen
    u:RegisterEvent(function(_, _, _, obj)
        local cur = F.S[eff] and F.S[eff][k]
        if not cur or cur.gen ~= gen or age(cur.t0) >= cur.ms or obj:IsDead() then
            return
        end
        local ok, err = pcall(fn, obj, cur)
        if not ok then
            log(eff .. ": phase failed: " .. tostring(err))
        end
    end, math.max(1, math.floor(ms)), 1)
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

local function tell(u, text)
    if u and is_player(u) then
        u:SendBroadcastMessage("|cffb07cff[Alchemy]|r " .. text)
    end
end

function F.boss(u)
    return is_creature(u) and (u:IsWorldBoss() or u:IsDungeonBoss())
end

-- Any state of the listed effects exists (hooks leave at once otherwise).
function F.any(list)
    for _, eff in ipairs(list) do
        local t = F.S[eff]
        if t and next(t) ~= nil then
            return true
        end
    end
    return false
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

-- The applier recorded on the brew (rustwrath_alchemy.lua stamps the user), unless it is the unit.
function F.applier(u, brew)
    local by = brew and (brew.by or brew.brewer)
    if by and tostring(by) ~= key(u) then
        return by
    end
end

function F.find(guid, near)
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

-- Units hostile to `u` (Unit::IsHostileTo), alive, no helper anchors, no player-owned pets of a
-- player's own side (the core's hostility already leaves those out).
function F.foes(u, r)
    local out = {}
    for _, v in ipairs(u:GetCreaturesInRange(r, 0, 1, 1) or {}) do
        if F.fair_target(v) then
            table.insert(out, v)
        end
    end
    -- Faction hostility alone is not consent to PvP: an unflagged player of the other side is
    -- "hostile" to a player bearer too. A player bearer's lightning reaches players only in a
    -- battleground or arena, between two free-for-all players, or when both carry the PvP flag.
    local pvp = not is_player(u) or u:InBattleground() or u:InArena()
    for _, v in ipairs(u:GetPlayersInRange(r, 1, 1) or {}) do
        if not v:IsDead() and (pvp or (u:IsFFAPvP() and v:IsFFAPvP())
            or (u:IsPvPFlagged() and v:IsPvPFlagged())) then
            table.insert(out, v)
        end
    end
    return out
end

-- A creature that may be struck or drawn in: alive, no helper anchor, attackable by players (no
-- not-attackable, immune-to-players or not-selectable unit flag) and not in evade.
function F.fair_target(c)
    return c:GetEntry() ~= C.TRIGGER and not c:IsTrigger() and not c:IsDead()
        and not c:HasFlag(C.UNIT_FIELD_FLAGS, C.UNIT_UNTOUCHABLE) and not c:IsInEvadeMode()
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

-- Protective wards are for the drinker and the brewer's own side only: a splash never shields a foe
-- or a neutral NPC. True when the brew is the unit's own or the brewer sees the unit as friendly.
function F.ally_only(u, brew)
    local by = F.applier(u, brew)
    if not by then
        return true
    end
    local b = F.find(by, u)
    return b ~= nil and F.friendly_to(b, u)
end

-- A price in health, paid by `u` itself and never lethal for any unit: it stops at `floor` health
-- (at least 1). It is set, not dealt: Unit::DealDamage runs the shared damage hub, where another
-- wave's rewrite (a "takes more damage" effect) could raise a clamped price past the last health
-- point. Setting it also gives no kill credit, starts no combat and no ward absorbs the bill.
-- Returns the amount paid.
function F.pay(u, amount, floor)
    amount = math.floor((amount or 0) + 0.5)
    if not u or amount < 1 or u:IsDead() then
        return 0
    end
    local hp = u:GetHealth()
    amount = math.min(amount, hp - math.max(1, math.floor(floor or 1)))
    if amount < 1 then
        return 0
    end
    u:SetHealth(hp - amount)
    return amount
end

-- Lightning on `v` from `from`: never lethal. A strike with no source (the bearer's own, or a
-- Lightning Rod's) is a price and is paid like one (F.pay). A strike from the bearer on a hostile
-- unit is dealt by the bearer (threat and combat as for any hit; Unit::DealDamage applies no
-- resistance or absorb, the school only names it).
function F.strike(v, amount, from)
    amount = math.floor((amount or 0) + 0.5)
    if not v or amount < 1 or v:IsDead() then
        return 0
    end
    if from and (from:IsDead() or key(from) == key(v) or from:GetMapId() ~= v:GetMapId()) then
        from = nil
    end
    if from and is_player(from) and is_player(v) and from:IsAlliance() == v:IsAlliance() then
        from = nil
    end
    if not from then
        return F.pay(v, amount, 1)
    end
    amount = math.min(amount, v:GetHealth() - 1)
    if amount < 1 then
        return 0
    end
    local src = from
    F.emit = F.emit + 1
    local ok, err = pcall(src.DealDamage, src, v, amount, false, C.SCHOOL_NATURE)
    F.emit = F.emit - 1
    if not ok then
        log("lightning failed: " .. tostring(err))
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

-- The bill's share of the duration: the power holds until `share` of it, the bill runs the rest.
function F.split(ms, share)
    return math.max(1, math.floor(ms * share))
end

-- The player right-clicked the bargain's aura away (or it was stripped): its shape is gone while
-- the bargain still has time left (the last 1.5 s are the aura's own expiry, not a cancel).
function F.cancelled(x, cur, k)
    local id = E.SHAPE_ID[k]
    return id ~= nil and left(cur) > 1500 and not x:HasAura(id)
end

-- A harmful effect without a protective form: under Ward it does nothing.
function F.NO_WARD()
end

-- Removes every shape of this block from a player (login, logout, script load).
function F.strip(u)
    for id = C.BASE, C.LAST do
        if u:HasAura(id) then
            u:RemoveAura(id)
        end
    end
end

-- Removes the listed shapes; used at logout and death so nothing is carried past a bargain.
function F.clear(u, keys)
    for _, k in ipairs(keys) do
        unput(u, k)
    end
end

-- Q1 Two-Year Flame ------------------------------------------------------------------------------
-- Damage and healing done +6% and attack speed +3% per strength (max 60/50/30%), for the first four
-- fifths; the aura cannot be cancelled or dispelled, and if anything strips it the flame relights.
-- Then it spends the unit: a player's health drops to a tenth of its maximum (never below 1; a
-- creature keeps its health, so the flame is no free kill) and it burns out (damage and healing
-- -4% per strength, max 40%) for the last fifth. Logout and death forgive the burn, an arena forgives
-- it, and in a duel health is not dropped.
F.FLAME_KEYS = { "w5b_flame", "w5b_burnout" }

function F.flame(u, s, amt, ms)
    local st = begin("flame", u, ms)
    if not st then
        tell(u, "The flame already burns in you.")
        return
    end
    st.burn_at = F.split(st.ms, 0.8)
    st.power = { pct(s, 6, 60), pct(s, 5, 50), pct(s, 3, 30) }
    st.s = s
    F.put3(u, "w5b_flame", st.power[1], st.power[2], st.power[3], st.burn_at)
    st.on_end = function(x, _, why)
        if why ~= "end" then
            F.clear(x, F.FLAME_KEYS)
        end
    end
    tell(u, "A flame takes you. Everything you do burns brighter - for now.")
    at(u, "flame", st.burn_at, function(x, cur)
        cur.burnt = true
        unput(x, "w5b_flame")
        -- An arena match strips the flame on entry and resets the fighters: the burn is forgiven
        -- there. In a duel the burn-out holds but health is not dropped (a duel is a game, and a
        -- tenth of health would hand it to the other side by script).
        if is_player(x) and x:InArena() then
            finish("flame", key(x), x, "arena")
            return
        end
        if is_player(x) and not F.dueling(x) then
            local floor = math.max(1, math.floor(x:GetMaxHealth() * 0.1))
            if x:GetHealth() > floor then
                x:SetHealth(floor)
            end
        end
        F.put3(x, "w5b_burnout", -pct(cur.s, 4, 40), -pct(cur.s, 4, 40), nil, left(cur))
        tell(x, "The flame has spent you. You burn out.")
    end)
end

-- A duel requested or running (PLAYER_DUEL_ARBITER holds the flag object's GUID; 64-bit GUIDs come
-- as userdata and an empty one reads "0").
function F.dueling(p)
    return F.has_guid(p:GetUInt64Value(C.DUEL_ARBITER))
end

-- Relights a stripped flame for the rest of its burning time (from the aura remove hook). Never on a
-- dead unit or in an arena (arena entry strips buffs on purpose).
function F.relight(x)
    local st = state("flame", key(x))
    if not st or st.burnt or x:IsDead() or (is_player(x) and x:InArena()) then
        return
    end
    local rest = st.burn_at - age(st.t0)
    if rest >= 1000 and not x:HasAura(E.SHAPE_ID.w5b_flame) then
        F.put3(x, "w5b_flame", st.power[1], st.power[2], st.power[3], rest)
        tell(x, "The flame cannot be put out.")
    end
end

def("two_year_flame", function(u, s, amt, ms)
    F.flame(u, s, amt, ms)
end)

-- Q2 Wish Debt -----------------------------------------------------------------------------------
-- The wish: damage done +5%, attack and cast speed +4% per strength (max 50/40/40%) for the first
-- three fifths. Then the debt for the rest: damage done -3% per strength (max 30%) and every XP gain
-- halved (no XP is ever taken; level-capped characters pay the weakness alone).
F.WISH_KEYS = { "w5b_wish", "w5b_debt" }

def("wish_debt", function(u, s, amt, ms)
    local st = begin("wish", u, ms)
    if not st then
        tell(u, "Your wish is already granted - and owed.")
        return
    end
    st.s = s
    local surge = F.split(st.ms, 0.6)
    F.put3(u, "w5b_wish", pct(s, 5, 50), pct(s, 4, 40), pct(s, 4, 40), surge)
    st.on_end = function(x, _, why)
        if why ~= "end" then
            F.clear(x, F.WISH_KEYS)
        end
        if why == "end" then
            tell(x, "Your wish debt is paid.")
        end
    end
    tell(u, "Your wish is granted. The debt comes later.")
    at(u, "wish", surge, function(x, cur)
        cur.debt = true
        unput(x, "w5b_wish")
        put(x, "w5b_debt", -pct(cur.s, 3, 30), left(cur))
        tell(x, "The wish debt comes due: you are weaker and learn at half speed until it is paid.")
    end)
end)

-- Q3 Fair Price ----------------------------------------------------------------------------------
-- All stats +4 per strength (plus a tenth of the level) and damage done +3% per strength (max 30%)
-- for the whole time. The player may cancel it, and a dispel may strip it: ending it early costs the
-- same amounts as a weakness for the time that was cut short (at most 10 min, never past the
-- effect's own end).
F.FAIR_KEYS = { "w5b_fair", "w5b_fair_due" }

def("fair_price", function(u, s, amt, ms)
    local st = begin("fair", u, ms)
    if not st then
        tell(u, "You already have a fair price to keep.")
        return
    end
    st.stat = math.floor(s * 4 + u:GetLevel() * 0.1)
    st.dmg = pct(s, 3, 30)
    F.put3(u, "w5b_fair", st.stat, st.dmg, nil, st.ms)
    st.on_end = function(x, _, why)
        if why ~= "end" and why ~= "early" then
            F.clear(x, F.FAIR_KEYS)
        end
    end
    tell(u, "A fair price: the blessing is yours if you keep it to the end.")
end)

-- The blessing ended early (aura remove hook, cancel or dispel).
function F.fair_due(x)
    local k = key(x)
    local st = state("fair", k)
    if not st or x:HasAura(E.SHAPE_ID.w5b_fair) then
        return
    end
    local due = math.min(left(st), 600000)
    finish("fair", k, x, "early")
    if due >= 1000 then
        F.put3(x, "w5b_fair_due", -st.stat, -st.dmg, nil, due)
        tell(x, "You broke the bargain early. The fair price is paid in weakness.")
    end
end

-- Q4 Secret Price --------------------------------------------------------------------------------
-- Damage and healing done +5% per strength (max 50%) for the whole time. Every 10 s the secret
-- leaks: every player hostile to the bearer within 60 yd is told where it is and how hurt it is, with
-- a map point; and for a player bearer, at 35% odds, the nearest hostile creature within 25 yd that
-- is not fighting (no bosses, no pets) comes for it. Cancelling the aura ends the leak with it.
def("secret_price", function(u, s, amt, ms)
    local st = begin("secret", u, ms)
    if not st then
        tell(u, "Your secret is already out.")
        return
    end
    F.put3(u, "w5b_secret", pct(s, 5, 50), pct(s, 5, 50), nil, st.ms)
    st.on_end = function(x, _, why)
        unput(x, "w5b_secret")
    end
    tell(u, "Strength flows in - and your secret flows out to every enemy near you.")
    every(u, "secret", 10000, function(x, cur)
        if F.cancelled(x, cur, "w5b_secret") then
            finish("secret", key(x), x, "cancel")
            return false
        end
        F.leak(x)
    end)
end)

-- The range searches only return units in the bearer's phase (the core's list searchers check it).
function F.leak(x)
    local name, hp = x:GetName(), math.floor(x:GetHealthPct())
    local told = 0
    for _, p in ipairs(x:GetPlayersInRange(60, 1, 1) or {}) do
        told = told + 1
        if told > C.LEAK_MAX then
            break
        end
        tell(p, string.format("A secret reaches you: %s is close by at %d%% health.", name, hp))
        p:GossipSendPOI(x:GetX(), x:GetY(), 7, 99, 0, name)
    end
    if not is_player(x) or x:IsTaxi() or math.random() >= 0.35 then
        return
    end
    local best, bd
    for _, c in ipairs(x:GetCreaturesInRange(25, 0, 1, 1) or {}) do
        if F.pullable(c, x) then
            local d = x:GetDistance(c)
            if not bd or d < bd then
                best, bd = c, d
            end
        end
    end
    if best then
        best:AttackStart(x)
        tell(x, best:GetName() .. " heard your secret and comes for you.")
    end
end

-- A creature Secret Price may send after the bearer: an ordinary hostile fighter that is idle. Never
-- a boss, a guard, a civilian, an NPC with any service or quest (npcflag), a pet, summon or charmed
-- unit, an untouchable or evading one, or one that cannot see the bearer.
function F.pullable(c, x)
    if not F.fair_target(c) or c:IsInCombat() or F.boss(c) or c:IsGuard() or c:IsCivilian()
        or c:IsQuestGiver() or (c:GetNPCFlags() or 0) ~= 0 then
        return false
    end
    if F.has_guid(c:GetOwnerGUID()) or F.has_guid(c:GetCharmerGUID()) or F.has_guid(c:GetCreatorGUID()) then
        return false
    end
    return c:IsWithinLoS(x)
end

-- GUIDs come as 64-bit userdata: an empty one reads "0".
function F.has_guid(g)
    return g ~= nil and tostring(g) ~= "0"
end

-- Q5 Muse's Kiss ---------------------------------------------------------------------------------
-- Critical strike chance (melee, ranged and spell) +2% per strength (max 20%) and healing done +3%
-- per strength (max 30%). Every cast a player completes (not triggered, not an alchemy shape) costs
-- 2% of its maximum health, at most once a second; a creature pays the same for its landed hits, at
-- most once every 2 s. Never below 1 health. The player may cancel the kiss to stop paying.
def("muses_kiss", function(u, s, amt, ms)
    local st = begin("muse", u, ms)
    if not st then
        tell(u, "The muse already favours you.")
        return
    end
    F.put3(u, "w5b_muse", pct(s, 2, 20), pct(s, 2, 20), pct(s, 3, 30), st.ms)
    st.on_end = function(x)
        unput(x, "w5b_muse")
    end
    tell(u, "The muse kisses you: brilliance - at the cost of a little life each time.")
end)

function F.muse_pay(x)
    local st = state("muse", key(x))
    if not st then
        return
    end
    if F.cancelled(x, st, "w5b_muse") then
        finish("muse", key(x), x, "cancel")
        return
    end
    F.pay(x, x:GetMaxHealth() * 0.02, 1)
end

-- Q6 Spend Before Sunset -------------------------------------------------------------------------
-- A player's power (mana, rage, energy or runic power) is filled to its maximum, and attack and cast
-- speed rise +3% per strength (max 30%) until sunset, three quarters through. By then it must spend
-- what it was given (at least a quarter of its maximum): power costs of its own casts in that power
-- count. Unspent at sunset: rooted for up to 4 s and half its current power drained. A creature gets
-- the speed and is rooted for 3 s at sunset (bosses are not rooted).
def("spend_before_sunset", function(u, s, amt, ms)
    local st = begin("sunset", u, ms)
    if not st then
        tell(u, "Your windfall is still unspent.")
        return
    end
    st.deadline = F.split(st.ms, 0.75)
    if is_player(u) then
        local ptype = u:GetPowerType()
        local maxp = u:GetMaxPower(ptype) or 0
        local cur = u:GetPower(ptype) or 0
        st.ptype = ptype
        st.owe = math.max(maxp - cur, math.floor(maxp * 0.25))
        st.spent = 0
        if maxp > 0 then
            u:SetPower(maxp, ptype)
        else
            st.settled = true
        end
    end
    F.put3(u, "w5b_windfall", pct(s, 3, 30), pct(s, 3, 30), nil, st.deadline)
    st.on_end = function(x, _, why)
        if why ~= "end" then
            unput(x, "w5b_windfall")
            unput(x, "w5b_sunset_root")
        end
    end
    tell(u, "A windfall of power. Spend it all before sunset.")
    at(u, "sunset", st.deadline, function(x, cur)
        unput(x, "w5b_windfall")
        if cur.settled then
            tell(x, "Sunset: you spent your windfall. Nothing is owed.")
            return
        end
        if not F.boss(x) then
            put(x, "w5b_sunset_root", 0, math.min(is_player(x) and 4000 or 3000, left(cur)))
        end
        if is_player(x) and cur.ptype then
            local have = x:GetPower(cur.ptype) or 0
            local drain = math.floor(have * 0.5)
            if drain > 0 then
                x:ModifyPower(-drain, cur.ptype)
            end
            tell(x, "Sunset: your windfall went unspent. You are held and drained as payment.")
        end
    end)
end)

-- A player's cast with a power cost (cast hook): counts toward the windfall.
function F.sunset_spend(p, cost)
    local st = state("sunset", key(p))
    if not st or st.settled or not st.ptype or cost <= 0 or age(st.t0) >= st.deadline then
        return
    end
    if p:GetPowerType() ~= st.ptype then
        return
    end
    st.spent = st.spent + cost
    if st.spent >= st.owe then
        st.settled = true
        tell(p, "Your windfall is spent. Nothing will be owed at sunset.")
    end
end

-- Q7 Value Exchange ------------------------------------------------------------------------------
-- A player gets a choice (a gossip menu): pay 15% of its maximum health (maximum health is lowered
-- until the effect ends) for one of: Might (damage done +5% per strength, max 50%), Speed (attack and
-- cast speed +4% per strength, max 40%), Ward (an absorb shield of 3x amount) or Readiness (the last
-- spell it cast within 30 s is ready again, only if that spell's whole cooldown is 30 s or less). One
-- purchase per bargain; closing the menu buys nothing. At the end the paid health is healed back. A
-- creature buys one at random. Logout and death return the health at once (nothing is owed).
F.VALUE_KEYS = { "w5b_mk_value", "w5b_value_paid", "w5b_value_might", "w5b_value_speed", "w5b_value_ward" }
F.VALUE_OPTIONS = {
    { "might", "Might - stronger blows and spells" },
    { "speed", "Speed - quicker attacks and casts" },
    { "ward", "Ward - a shield that absorbs harm" },
    { "ready", "Readiness - your last spell ready again (short cooldowns only)" },
}

def("value_exchange", function(u, s, amt, ms)
    local st = begin("value", u, ms)
    if not st then
        tell(u, "You already have a bargain to settle.")
        return
    end
    st.s, st.amt = s, amt
    put(u, "w5b_mk_value", 0, st.ms)
    st.on_end = function(x, cur, why)
        F.clear(x, F.VALUE_KEYS)
        if cur.paid and x:IsAlive() then
            F.heal(x, math.min(cur.paid, x:GetMaxHealth() - x:GetHealth()))
            tell(x, "The bargain ends. Your life is returned.")
        end
    end
    if is_player(u) then
        F.value_menu(u)
    else
        local opts = { "might", "speed", "ward" }
        F.value_buy(u, st, opts[math.random(#opts)])
    end
end)

function F.value_menu(p)
    p:GossipClearMenu()
    for i, o in ipairs(F.VALUE_OPTIONS) do
        p:GossipMenuAddItem(3, o[2] .. " (costs part of your life)", C.S_VALUE, i)
    end
    p:GossipMenuAddItem(0, "Keep your life", C.S_NO, 0)
    p:GossipSendMenu(C.NPC_TEXT, p, C.MENU)
end

-- Pays and grants `what`. Returns true when the purchase went through.
function F.value_buy(x, st, what)
    if st.paid then
        return false
    end
    local rest = left(st)
    if rest < 1000 then
        return false
    end
    if what == "ready" then
        local lc = F.last_cast[key(x)]
        local delay = lc and age(lc.t) < 30000 and x:GetSpellCooldownDelay(lc.id) or 0
        if not lc or delay <= 0 or delay + age(lc.t) > 30000 then
            tell(x, "Nothing worth buying back: no recent spell with a short cooldown is waiting.")
            return false
        end
        x:ResetSpellCooldown(lc.id, true)
        F.last_cast[key(x)] = nil
    elseif what == "might" then
        put(x, "w5b_value_might", pct(st.s, 5, 50), rest)
    elseif what == "speed" then
        F.put3(x, "w5b_value_speed", pct(st.s, 4, 40), pct(st.s, 4, 40), nil, rest)
    elseif what == "ward" then
        put(x, "w5b_value_ward", st.amt * 3, rest)
    else
        return false
    end
    local paid = math.floor(x:GetMaxHealth() * 0.15)
    st.paid = paid
    unput(x, "w5b_mk_value")
    put(x, "w5b_value_paid", -paid, rest)
    tell(x, "The exchange is made. Your life is held as the price until the bargain ends.")
    return true
end

-- Q8 Starving Worm -------------------------------------------------------------------------------
-- All stats +2% per strength (max 20%) and health regeneration while the worm is fed. It must be fed
-- every interval (a third of the duration, 15 s to 60 s): a player feeds it by eating or drinking
-- (a food or drink aura it gives itself) or by a killing blow; a creature by landing hits. The first
-- meal is free. Unfed, the vigour fades and the worm bites every 5 s for 5% of maximum health (never
-- below 1) until fed. The player may cancel the boon to be rid of the worm.
F.WORM_KEYS = { "w5b_worm_boon", "w5b_mk_hungry" }

def("starving_worm", function(u, s, amt, ms)
    local st = begin("worm", u, ms)
    if not st then
        tell(u, "A worm already lives in you.")
        return
    end
    st.s, st.amt = s, amt
    st.every = math.max(15000, math.min(60000, math.floor(st.ms / 3)))
    st.fed = now()
    F.put3(u, "w5b_worm_boon", pct(s, 2, 20), math.floor(amt / 2), nil, st.ms)
    st.on_end = function(x)
        F.clear(x, F.WORM_KEYS)
    end
    tell(u, "A worm settles in you, generous while it is fed.")
    every(u, "worm", 2500, function(x, cur)
        if not cur.hungry and F.cancelled(x, cur, "w5b_worm_boon") then
            finish("worm", key(x), x, "cancel")
            tell(x, "You cast the worm out.")
            return false
        end
        if not cur.hungry and age(cur.fed) > cur.every then
            cur.hungry = true
            unput(x, "w5b_worm_boon")
            put(x, "w5b_mk_hungry", 0, left(cur))
            tell(x, "The worm wakes hungry. Feed it - eat or kill.")
        end
        if cur.hungry and not F.cooling(x, "bite", 5000) then
            F.pay(x, x:GetMaxHealth() * 0.05, 1)
        end
    end)
end)

function F.worm_feed(x)
    local st = state("worm", key(x))
    if not st then
        return
    end
    st.fed = now()
    if st.hungry then
        st.hungry = false
        unput(x, "w5b_mk_hungry")
        F.put3(x, "w5b_worm_boon", pct(st.s, 2, 20), math.floor(st.amt / 2), nil, left(st))
        tell(x, "The worm feeds and settles.")
    end
end

-- Q9 Creeping Hunger -----------------------------------------------------------------------------
-- Physical damage done +6% per strength (max 50%). The weapon feeds on any damage the unit deals (a
-- kill feeds it for 20 s); 8 s without feeding it starves and eats 3% of maximum health every 2 s in
-- combat (never below 1), 1% out of combat (never below a quarter). The player may cancel the edge.
F.HUNGER_KEYS = { "w5b_hunger_edge", "w5b_mk_starving" }

def("creeping_hunger", function(u, s, amt, ms)
    local st = begin("hunger", u, ms)
    if not st then
        tell(u, "Your weapon is already hungry.")
        return
    end
    st.fed = now()
    put(u, "w5b_hunger_edge", pct(s, 6, 50), st.ms)
    st.on_end = function(x)
        F.clear(x, F.HUNGER_KEYS)
    end
    tell(u, "Your weapon wakes, strong and hungry. Keep it fed.")
    every(u, "hunger", 2000, function(x, cur)
        if F.cancelled(x, cur, "w5b_hunger_edge") then
            finish("hunger", key(x), x, "cancel")
            tell(x, "You put the hungry weapon to sleep.")
            return false
        end
        if age(cur.fed) <= 8000 then
            if cur.starving then
                cur.starving = false
                unput(x, "w5b_mk_starving")
            end
            return
        end
        if not cur.starving then
            cur.starving = true
            put(x, "w5b_mk_starving", 0, left(cur))
            tell(x, "Your weapon starves and turns on you.")
        end
        local max = x:GetMaxHealth()
        if x:IsInCombat() then
            F.pay(x, max * 0.03, 1)
        else
            F.pay(x, max * 0.01, max * 0.25)
        end
    end)
end)

function F.hunger_feed(x, ms)
    local st = state("hunger", key(x))
    if st then
        st.fed = math.max(st.fed, now() + (ms or 0))
    end
end

-- Q10 Hemalurgic Edge: GO+C, wave 9 (client whisper pulse and hidden health bar). Not built here.

-- Q11 Pride's Harvest ----------------------------------------------------------------------------
-- For the first three quarters every kill (not a critter) adds a stack of all stats (2 per strength,
-- at least 1), up to 10 stacks. Then the harvest inverts: the same total as a weakness for the last
-- quarter.
def("prides_harvest", function(u, s, amt, ms)
    local st = begin("pride", u, ms)
    if not st then
        tell(u, "Your pride is already harvesting.")
        return
    end
    st.per = math.max(1, math.floor(s * 2))
    st.stacks = 0
    st.fall = F.split(st.ms, 0.75)
    st.on_end = function(x, _, why)
        if why ~= "end" then
            unput(x, "w5b_pride_fall")
        end
        unput(x, "w5b_pride")
    end
    tell(u, "Pride takes root. Every kill feeds it - until it turns.")
    at(u, "pride", st.fall, function(x, cur)
        cur.fallen = true
        unput(x, "w5b_pride")
        if cur.stacks > 0 then
            put(x, "w5b_pride_fall", -cur.stacks * cur.per, left(cur))
            F.show(x, "w5b_pride_fall", cur.stacks)
            tell(x, "Pride comes before the fall: your harvest turns against you.")
        end
    end)
end)

function F.pride_kill(x)
    local st = state("pride", key(x))
    if not st or st.fallen or st.stacks >= 10 then
        return
    end
    local rest = st.fall - age(st.t0)
    if rest < 1000 then
        return
    end
    st.stacks = st.stacks + 1
    put(x, "w5b_pride", st.stacks * st.per, rest)
    F.show(x, "w5b_pride", st.stacks)
end

-- Q12 Golden Sphere ------------------------------------------------------------------------------
-- Waits until a unit (not a critter or a helper anchor) that was alive when the effect began dies
-- within 30 yd. Then a player chooses a boon (a gossip menu; no choice in 15 s picks one at random),
-- a creature gets one at random, for the rest of the time: Might (damage and healing done +5% per
-- strength, max 60%), Haste (attack, cast and run speed +4% per strength, max 40%), Bulwark (damage
-- taken -4% per strength, max 40%) or Renewal (healing taken +5% per strength, max 50%, and health
-- regeneration).
F.SPHERE_KEYS = { "w5b_mk_sphere", "w5b_sphere_might", "w5b_sphere_haste", "w5b_sphere_bulwark", "w5b_sphere_renewal" }
F.SPHERE_OPTIONS = {
    { "might", "Might - damage and healing" },
    { "haste", "Haste - speed in all things" },
    { "bulwark", "Bulwark - harm turned aside" },
    { "renewal", "Renewal - healing and regrowth" },
}

function F.dead_near(x)
    local out = {}
    for _, c in ipairs(x:GetCreaturesInRange(30, 0, 0, 2) or {}) do
        if c:GetEntry() ~= C.TRIGGER and c:GetCreatureType() ~= C.CRITTER then
            out[key(c)] = true
        end
    end
    for _, p in ipairs(x:GetPlayersInRange(30, 0, 2) or {}) do
        out[key(p)] = true
    end
    return out
end

def("golden_sphere", function(u, s, amt, ms)
    local st = begin("sphere", u, ms)
    if not st then
        tell(u, "A golden sphere already waits beside you.")
        return
    end
    st.s, st.amt = s, amt
    st.before = F.dead_near(u)
    put(u, "w5b_mk_sphere", 0, st.ms)
    st.on_end = function(x)
        F.clear(x, F.SPHERE_KEYS)
    end
    tell(u, "A golden sphere hangs beside you, waiting for a life to end.")
    every(u, "sphere", 2000, function(x, cur)
        if cur.granted then
            return false
        end
        if cur.unlocked then
            if age(cur.unlocked) >= 15000 then
                F.sphere_grant(x, cur, F.SPHERE_OPTIONS[math.random(#F.SPHERE_OPTIONS)][1])
                return false
            end
            return
        end
        for k in pairs(F.dead_near(x)) do
            if not cur.before[k] then
                F.sphere_unlock(x, cur)
                return
            end
        end
    end)
end)

function F.sphere_unlock(x, st)
    if st.unlocked or st.granted then
        return
    end
    st.unlocked = now()
    if not is_player(x) then
        F.sphere_grant(x, st, F.SPHERE_OPTIONS[math.random(#F.SPHERE_OPTIONS)][1])
        return
    end
    tell(x, "A life has ended near you. The golden sphere opens: choose your boon.")
    x:GossipClearMenu()
    for i, o in ipairs(F.SPHERE_OPTIONS) do
        x:GossipMenuAddItem(3, o[2], C.S_SPHERE, i)
    end
    x:GossipSendMenu(C.NPC_TEXT, x, C.MENU)
end

function F.sphere_grant(x, st, what)
    if st.granted then
        return false
    end
    local rest, s = left(st), st.s
    if rest < 1000 then
        return false
    end
    st.granted = true
    unput(x, "w5b_mk_sphere")
    if what == "might" then
        F.put3(x, "w5b_sphere_might", pct(s, 5, 60), pct(s, 5, 60), nil, rest)
    elseif what == "haste" then
        F.put3(x, "w5b_sphere_haste", pct(s, 4, 40), pct(s, 4, 40), pct(s, 4, 40), rest)
    elseif what == "bulwark" then
        put(x, "w5b_sphere_bulwark", -pct(s, 4, 40), rest)
    else
        F.put3(x, "w5b_sphere_renewal", pct(s, 5, 50), math.floor(st.amt / 2), nil, rest)
    end
    tell(x, "The golden sphere grants you " .. what .. ".")
    return true
end

-- Q13 Real Stakes --------------------------------------------------------------------------------
-- A player's XP gains are doubled; looted coin earns as much again (at most level x 10 copper per
-- loot and level x 100 copper an hour per character). Dying while staked ends the stakes, and after
-- resurrection the unit is weakened (damage and healing done -3% per strength, max 30%) until the
-- effect would have ended (10 min at most). Logout forgives it. A creature with stakes deals and
-- takes 3% more damage per strength (max 30%).
def("real_stakes", function(u, s, amt, ms)
    local st = begin("stakes", u, ms)
    if not st then
        tell(u, "You are already staked.")
        return
    end
    st.s = s
    if not is_player(u) then
        F.put3(u, "w5b_stakes_creature", pct(s, 3, 30), pct(s, 3, 30), nil, st.ms)
        st.on_end = function(x)
            unput(x, "w5b_stakes_creature")
        end
        return
    end
    put(u, "w5b_mk_stakes", 0, st.ms)
    st.on_end = function(x, cur, why)
        unput(x, "w5b_mk_stakes")
        if why == "death" then
            local till = cur.t0 + cur.ms
            if till - now() >= 1000 then
                F.owed[key(x)] = { till = math.min(till, now() + 600000), s = cur.s }
            end
        end
    end
    tell(u, "The stakes are real: every reward doubled - and death will cost you.")
end)

-- After resurrection (hook 36): the death penalty for the rest of the staked time.
function F.stakes_due(x)
    local k = key(x)
    local o = F.owed[k]
    F.owed[k] = nil
    if not o or x:IsDead() then
        return
    end
    local rest = o.till - now()
    if rest >= 1000 then
        F.put3(x, "w5b_stakes_lost", -pct(o.s, 3, 30), -pct(o.s, 3, 30), nil, rest)
        tell(x, "You lost the stakes. You are weakened until they would have ended.")
    end
end

-- Looted coin (hook 37): the same again, capped per loot and per hour.
function F.stakes_coin(p, amount)
    if not state("stakes", key(p)) or not amount or amount <= 0 then
        return
    end
    local k, lvl = key(p), p:GetLevel()
    local cap = lvl * 100
    local c = F.purse[k]
    if not c or age(c.t) > 3600000 then
        -- The purse lives in Lua only, so a reload forgets it. In the first hour after the script
        -- loaded, the window starts at the load and its allowance is only the part of the hour that
        -- has passed: however often the scripts are reloaded, no more than one cap per hour of
        -- real time is paid out.
        local since = age(F.loaded)
        if since < 3600000 then
            c = { n = math.floor(cap * (1 - since / 3600000)), t = F.loaded }
        else
            c = { n = 0, t = now() }
        end
        F.purse[k] = c
    end
    local bonus = math.min(amount, lvl * 10, cap - c.n)
    if bonus < 1 then
        return
    end
    c.n = c.n + bonus
    later(p, 1, function(x)
        if state("stakes", key(x)) then
            x:ModifyMoney(bonus)
        end
    end)
end

-- Q14 Even Trade ---------------------------------------------------------------------------------
-- Damage done and healing taken +3% per strength (max 30%). Every heal it receives (not this file's
-- own) drains as much mana; a unit without mana gets half the heal instead. Every hit it lands costs
-- a tenth of the damage (at most 3% of maximum health per hit), paid once a second, never below 1.
def("even_trade", function(u, s, amt, ms)
    local st = begin("even", u, ms)
    if not st then
        tell(u, "You already trade evenly.")
        return
    end
    st.owed = 0
    F.put3(u, "w5b_even", pct(s, 3, 30), pct(s, 3, 30), nil, st.ms)
    st.on_end = function(x)
        unput(x, "w5b_even")
    end
    tell(u, "An even trade: every gain will cost you.")
    every(u, "even", 1000, function(x, cur)
        if F.cancelled(x, cur, "w5b_even") then
            finish("even", key(x), x, "cancel")
            return false
        end
        if cur.owed >= 1 then
            local due = cur.owed
            cur.owed = 0
            F.pay(x, due, 1)
        end
    end)
end)

-- Q15 Rebound Toll -------------------------------------------------------------------------------
-- Harmful. Each helpful timed aura that lands on the unit counts as power (a strong brew already
-- counts strength / 3). Past the cap (5) the toll is taken and the count starts over: one limb stops
-- working - the arm (disarmed 4 s), a leg (rooted 3 s) or the voice (silenced 3 s), at most once every
-- 15 s, never on bosses. No ward form: under Ward it does nothing.
F.TOLL_CAP = 5
F.TOLL = {
    { "w5b_toll_arm", 4000, "Your arm goes numb under the toll." },
    { "w5b_toll_leg", 3000, "Your leg gives way under the toll." },
    { "w5b_toll_head", 3000, "Your voice is taken as the toll." },
}

def("rebound_toll", function(u, s, amt, ms)
    local st = begin("toll", u, ms)
    if not st then
        return
    end
    st.count = math.floor(s / 3)
    put(u, "w5b_mk_toll", 0, st.ms)
    st.on_end = function(x)
        F.clear(x, { "w5b_mk_toll", "w5b_toll_arm", "w5b_toll_leg", "w5b_toll_head" })
    end
    tell(u, "A toll is set on you. Gather too much power and it will be taken.")
end, F.NO_WARD)

function F.toll_count(x)
    local st = state("toll", key(x))
    if not st then
        return
    end
    st.count = st.count + 1
    if st.count <= F.TOLL_CAP or F.boss(x) or F.cooling(x, "toll", 15000) then
        return
    end
    st.count = 0
    local t = F.TOLL[math.random(#F.TOLL)]
    put(x, t[1], 0, math.min(t[2], left(st)))
    tell(x, t[3])
end

-- Q16 Breakthrough Tribulation -------------------------------------------------------------------
-- The trial: for two fifths of the time (at most 60 s) lightning strikes the unit every 4 s for 1.2x
-- amount (nature, never lethal) and every unit hostile to it within 5 yd for 0.6x. A Lightning Rod
-- friendly to the unit within 10 yd draws the strike on the unit instead, at half. If the unit is
-- still standing when the trial ends: damage and healing done +6% and attack speed +4% per strength
-- (max 60/60/40%) for the rest. The player may cancel the trial (no reward).
-- Ward Lightning Rod: nature resistance +12 per strength, and it draws friends' strikes.
function F.rod_for(x)
    local k = key(x)
    for _, v in ipairs(x:GetFriendlyUnitsInRange(10) or {}) do
        local vk = key(v)
        if vk ~= k and not v:IsDead() and state("rod", vk) then
            return v
        end
    end
end

function F.trib_strike(x, cur)
    local rod = F.rod_for(x)
    if rod then
        F.strike(rod, cur.amt * 0.6, nil)
        tell(rod, "Your rod draws " .. x:GetName() .. "'s lightning.")
    else
        F.strike(x, cur.amt * 1.2, nil)
    end
    for _, v in ipairs(F.foes(x, 5)) do
        F.strike(v, cur.amt * 0.6, x)
    end
end

def("breakthrough_tribulation", function(u, s, amt, ms)
    local st = begin("trib", u, ms)
    if not st then
        tell(u, "Your tribulation is already under way.")
        return
    end
    st.s, st.amt = s, amt
    st.trial = math.min(60000, F.split(st.ms, 0.4))
    -- The marker outlasts the trial a little (the phase below removes it), so its own expiry is
    -- never read as the player turning away.
    put(u, "w5b_mk_trib", 0, math.min(st.ms, st.trial + 2000))
    st.on_end = function(x)
        F.clear(x, { "w5b_mk_trib", "w5b_ascended" })
    end
    tell(u, "The heavens test you. Survive the lightning.")
    every(u, "trib", 4000, function(x, cur)
        if age(cur.t0) >= cur.trial then
            return false
        end
        if not x:HasAura(E.SHAPE_ID.w5b_mk_trib) then
            finish("trib", key(x), x, "cancel")
            tell(x, "You turn away from the trial.")
            return false
        end
        F.trib_strike(x, cur)
    end)
    at(u, "trib", st.trial, function(x, cur)
        unput(x, "w5b_mk_trib")
        cur.ascended = true
        F.put3(x, "w5b_ascended", pct(cur.s, 6, 60), pct(cur.s, 6, 60), pct(cur.s, 4, 40), left(cur))
        tell(x, "You survived the tribulation. You break through.")
    end)
end, function(u, s, amt, ms, brew)
    if not F.ally_only(u, brew) then
        return
    end
    local st = begin("rod", u, ms)
    if not st then
        return
    end
    put(u, "w5b_rod", math.floor(s * 12), st.ms)
    st.on_end = function(x)
        unput(x, "w5b_rod")
    end
end)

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

-- Damage hub, observe only (never rewrites the amount): the hungry weapon and the creature's worm
-- feed on landed damage; Even Trade's slice and a creature's Muse's Kiss cost are booked.
F.DMG_WATCH = { "hunger", "worm", "even", "muse" }

function F.on_damage(a, v, amount)
    if F.emit > 0 or not a or not v or not amount or amount <= 0 or not F.any(F.DMG_WATCH) then
        return
    end
    local ak = key(a)
    if ak == key(v) then
        return
    end
    if state("hunger", ak) then
        F.hunger_feed(a, 0)
    end
    if is_creature(a) and state("worm", ak) then
        F.worm_feed(a)
    end
    local ev = state("even", ak)
    if ev then
        ev.owed = ev.owed + math.min(amount * 0.1, a:GetMaxHealth() * 0.03)
    end
    if is_creature(a) and state("muse", ak) and not F.cooling(a, "muse", 2000) then
        later(a, 1, F.muse_pay)
    end
end

-- Heal hub: Even Trade. A heal drains as much mana (after the heal, from the unit's own update); a
-- unit without mana keeps half. This file's own heals (Value Exchange's return) are left alone.
function F.on_heal(h, r, gain)
    if F.emit > 0 or not r or not gain or gain <= 0 then
        return
    end
    local t = F.S.even
    if not t or next(t) == nil or not state("even", key(r)) then
        return
    end
    if r:GetPowerType() == C.POWER_MANA and (r:GetMaxPower(C.POWER_MANA) or 0) > 0 then
        later(r, 1, function(x)
            if state("even", key(x)) then
                local take = math.min(gain, x:GetPower(C.POWER_MANA) or 0)
                if take > 0 then
                    x:ModifyPower(-take, C.POWER_MANA)
                end
            end
        end)
        return
    end
    return math.floor(gain / 2)
end

E.on_damage(function(a, v, amount)
    return F.guard("damage observer", F.on_damage, a, v, amount)
end)
E.on_heal(function(h, r, gain)
    return F.guard("heal rewrite", F.on_heal, h, r, gain)
end)

-- Aura apply: the Starving Worm eats (a food or drink aura the player gave itself); Rebound Toll
-- counts helpful timed auras.
F.APPLY_WATCH = { "worm", "toll" }

function F.aura_apply(u, aura)
    if not F.any(F.APPLY_WATCH) then
        return
    end
    local k = key(u)
    local worm, toll = state("worm", k), state("toll", k)
    if not worm and not toll then
        return
    end
    local id = aura:GetAuraId()
    if id >= C.BASE and id <= C.BASE + 99 then
        return -- this file's own shapes never count
    end
    local md = aura:GetMaxDuration()
    if not md or md <= 0 then
        return
    end
    local info = GetSpellInfo(id)
    if not info or not info:IsPositive() then
        return
    end
    if worm and is_player(u) and (id < C.SHAPE_LOW or id > C.SHAPE_HIGH) and (info:HasAura(84) or info:HasAura(85)) then
        local cg = aura:GetCasterGUID()
        if cg and tostring(cg) == k then
            later(u, 1, F.worm_feed)
        end
    end
    if toll then
        later(u, 1, F.toll_count)
    end
end

local function on_aura_apply(_, unit, aura)
    if unit and aura then
        F.guard("aura apply hook", F.aura_apply, unit, aura)
    end
end

-- Aura remove: Two-Year Flame relights when stripped; Fair Price's blessing ended early (cancel or
-- dispel) bills the rest. Only this file's two shapes are looked at.
F.REMOVE_WATCH = { "flame", "fair" }

function F.aura_remove(u, aura, mode)
    if not F.any(F.REMOVE_WATCH) then
        return
    end
    local id = aura:GetAuraId()
    if id ~= E.SHAPE_ID.w5b_flame and id ~= E.SHAPE_ID.w5b_fair then
        return
    end
    if mode ~= C.REMOVE_CANCEL and mode ~= C.REMOVE_DISPEL then
        return
    end
    local k = key(u)
    if id == E.SHAPE_ID.w5b_flame and state("flame", k) then
        later(u, 1, F.relight)
    elseif id == E.SHAPE_ID.w5b_fair and state("fair", k) then
        later(u, 1, F.fair_due)
    end
end

local function on_aura_remove(_, unit, aura, mode)
    if unit and aura then
        F.guard("aura remove hook", F.aura_remove, unit, aura, mode)
    end
end

-- The aura hooks fire for every aura on every player and creature of the server, so they are
-- registered only while a bargain that needs them runs (begin) and cancelled by the sweep once none
-- is left. A Lua reload drops them with the rest of the state.
F.WATCHED = {}
for _, eff in ipairs(F.APPLY_WATCH) do
    F.WATCHED[eff] = true
end
for _, eff in ipairs(F.REMOVE_WATCH) do
    F.WATCHED[eff] = true
end
function F.aura_hooks(on)
    if on and not F.AURA_HOOKS then
        F.AURA_HOOKS = {
            RegisterPlayerEvent(64, on_aura_apply), -- PLAYER_EVENT_ON_AURA_APPLY
            RegisterAllCreatureEvent(5, on_aura_apply), -- ALL_CREATURE_EVENT_ON_AURA_APPLY
            RegisterPlayerEvent(67, on_aura_remove), -- PLAYER_EVENT_ON_AURA_REMOVE
            RegisterAllCreatureEvent(8, on_aura_remove), -- ALL_CREATURE_EVENT_ON_AURA_REMOVE
        }
    elseif not on and F.AURA_HOOKS then
        for _, cancel in pairs(F.AURA_HOOKS) do
            if type(cancel) == "function" then
                pcall(cancel)
            end
        end
        F.AURA_HOOKS = nil
    end
end

-- A player's cast: Value Exchange's record (for Readiness), Muse's Kiss's cost, the windfall spent.
-- Triggered casts (skip) count for none.
F.CAST_WATCH = { "value", "muse", "sunset" }

function F.on_cast(p, spell, skip)
    if skip or not F.any(F.CAST_WATCH) then
        return
    end
    local id = spell:GetEntry()
    if id >= C.SHAPE_LOW and id <= C.SHAPE_HIGH then
        return
    end
    local k = key(p)
    if state("value", k) then
        F.last_cast[k] = { id = id, t = now() }
    end
    if state("muse", k) and not F.cooling(p, "muse", 1000) then
        later(p, 1, F.muse_pay)
    end
    if state("sunset", k) then
        F.sunset_spend(p, spell:GetPowerCost() or 0)
    end
end

RegisterPlayerEvent(5, function(_, player, spell, skip) -- PLAYER_EVENT_ON_SPELL_CAST
    if player and spell then
        F.guard("cast hook", F.on_cast, player, spell, skip)
    end
end)

-- Kills: Pride's Harvest stacks, the hungry weapon and the worm feed, the Golden Sphere opens.
F.KILL_WATCH = { "pride", "hunger", "worm", "sphere" }

function F.on_kill(killer, killed)
    if not killer or not killed or not F.any(F.KILL_WATCH) then
        return
    end
    if is_creature(killed) and (killed:GetCreatureType() == C.CRITTER or killed:GetEntry() == C.TRIGGER) then
        return
    end
    local k = key(killer)
    if state("pride", k) then
        later(killer, 1, F.pride_kill)
    end
    if state("hunger", k) then
        F.hunger_feed(killer, 20000)
    end
    if is_player(killer) and state("worm", k) then
        later(killer, 1, F.worm_feed)
    end
    local sp = state("sphere", k)
    if sp and not sp.unlocked then
        later(killer, 1, function(x)
            local cur = state("sphere", key(x))
            if cur then
                F.sphere_unlock(x, cur)
            end
        end)
    end
end

RegisterPlayerEvent(6, function(_, killer, killed) -- PLAYER_EVENT_ON_KILL_PLAYER
    F.guard("kill player hook", F.on_kill, killer, killed)
end)
RegisterPlayerEvent(7, function(_, killer, killed) -- PLAYER_EVENT_ON_KILL_CREATURE
    F.guard("kill creature hook", F.on_kill, killer, killed)
end)
RegisterPlayerEvent(8, function(_, killer, killed) -- PLAYER_EVENT_ON_KILLED_BY_CREATURE
    F.guard("killed by creature hook", F.on_kill, killer, killed)
end)
RegisterPlayerEvent(58, function(_, player, killed) -- PLAYER_EVENT_ON_PET_KILL (player, killed)
    F.guard("pet kill hook", F.on_kill, player, killed)
end)

-- XP (hook 12, returns the new amount or nil): Real Stakes doubles, Wish Debt's debt halves.
function F.on_xp(p, amount)
    if not amount or amount <= 0 then
        return
    end
    local k = key(p)
    local stakes = state("stakes", k)
    local wish = state("wish", k)
    local out = amount
    if stakes then
        out = out * 2
    end
    if wish and wish.debt then
        out = math.floor(out / 2)
    end
    if out ~= amount then
        return math.max(0, math.floor(out))
    end
end

RegisterPlayerEvent(12, function(_, player, amount) -- PLAYER_EVENT_ON_GIVE_XP
    if not player or not F.any({ "stakes", "wish" }) then
        return
    end
    return F.guard("xp hook", F.on_xp, player, amount)
end)

RegisterPlayerEvent(37, function(_, player, amount) -- PLAYER_EVENT_ON_LOOT_MONEY (read only)
    if player and F.S.stakes and next(F.S.stakes) ~= nil then
        F.guard("loot money hook", F.stakes_coin, player, amount)
    end
end)

-- Ends every bargain a unit still holds (logout, or a death the 2 s watcher did not see because the
-- player was resurrected first).
function F.end_all(p, why)
    local k = key(p)
    local mine = {}
    for eff, t in pairs(F.S) do
        if t[k] then
            table.insert(mine, eff)
        end
    end
    for _, eff in ipairs(mine) do
        finish(eff, k, p, why)
    end
end

RegisterPlayerEvent(36, function(_, player) -- PLAYER_EVENT_ON_RESURRECT
    if not player then
        return
    end
    F.guard("resurrect hook", F.end_all, player, "death")
    if F.owed[key(player)] then
        later(player, 500, function(x)
            F.guard("stakes due", F.stakes_due, x)
        end)
    end
end)

-- The choice menu (Value Exchange, Golden Sphere). Only a bargain that still runs and has not chosen
-- can buy; anything else just closes the menu.
-- The core only delivers a select for the menu the player holds (menu id and the player's own GUID
-- are checked, and sender/intid come from the server's copy of the items); ALE clears the menu
-- before this runs, so one shown menu yields one select at most.
function F.on_gossip(p, sender, intid)
    local k = key(p)
    if p:IsDead() then
        sender = C.S_NO
    end
    if sender == C.S_VALUE then
        local st = state("value", k)
        local o = F.VALUE_OPTIONS[intid]
        if st and o and not F.value_buy(p, st, o[1]) and not st.paid then
            F.value_menu(p)
            return
        end
    elseif sender == C.S_SPHERE then
        local st = state("sphere", k)
        local o = F.SPHERE_OPTIONS[intid]
        if st and o and st.unlocked then
            F.sphere_grant(p, st, o[1])
        end
    end
    p:GossipComplete()
end

RegisterPlayerGossipEvent(C.MENU, C.GOSSIP_SELECT, function(_, player, _, sender, intid)
    if player then
        F.guard("gossip select", F.on_gossip, player, sender, intid)
    end
end)

-- Logout: every bargain of this player ends now, forgiven (no bill), and its shapes are stripped.
function F.logout(p)
    local k = key(p)
    F.end_all(p, "logout")
    F.owed[k], F.last_cast[k] = nil, nil
    F.strip(p)
end

RegisterPlayerEvent(4, function(_, player) -- PLAYER_EVENT_ON_LOGOUT
    if player then
        F.guard("logout hook", F.logout, player)
    end
end)

-- Login: no bargain outlives a session, so any shape of this block that came back with the saved
-- auras is stripped.
RegisterPlayerEvent(3, function(_, player) -- PLAYER_EVENT_ON_LOGIN
    if player then
        F.guard("login hook", F.strip, player)
    end
end)

-- Sweep: once a minute, drop what outlived its use (despawned creatures never end their states).
-- A player still online whose end timer was lost gets its ending now.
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
    drop(F.last_cast, "t", 60000)
    drop(F.purse, "t", 3600000)
    local owed = {}
    for k, o in pairs(F.owed) do
        if o.till < now() then
            table.insert(owed, k)
        end
    end
    for _, k in ipairs(owed) do
        F.owed[k] = nil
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
    -- Removal timers of a unit that despawned before they fired.
    local g3 = {}
    for k, g in pairs(F.gen3) do
        if age(g.t) > g.ms + 60000 then
            table.insert(g3, k)
        end
    end
    for _, k in ipairs(g3) do
        F.gen3[k] = nil
    end
    if not F.any(F.APPLY_WATCH) and not F.any(F.REMOVE_WATCH) then
        F.aura_hooks(false)
    end
end

CreateLuaEvent(function()
    F.guard("sweep", F.sweep)
end, 60000, 0)

-- A Lua reload forgets every bargain: strip this block's shapes from everyone online now.
do
    local ok, err = pcall(function()
        for _, p in ipairs(GetPlayersInWorld() or {}) do
            F.strip(p)
        end
    end)
    if not ok then
        log("load strip failed: " .. tostring(err))
    end
end

local count = 0
for _ in pairs(F.added) do
    count = count + 1
end
log(string.format("wave 5b (bargains and prices): %d effects, shapes %d-%d", count, C.BASE, C.LAST))
