--[[
RustWrath alchemy, wave 5a: catalog section N, "Defence, links and wards" (41 effects). ALE (Eluna)
Lua 5.2, live: no core rebuild, no restart.

Design: docs/architecture/alchemy-essence-mixing.md. Effects and verdicts:
.scratch/project-b/research/alchemy-effect-catalog.md and feasibility-L-Q-uniques-modifiers.md, section N.
Every row is GO or SIMPLIFY; all 41 are built here (the SIMPLIFY rows N14, N23, N24 and N29 as the
review's buildable version). Nothing in section N is HARD, NO or GO+C.

How it plugs in (the engine's Extension API, end of rustwrath_alchemy_effects.lua):
- one data row per effect is appended to RUSTWRATH_ALCHEMY_DATA.effects (ids are stable forever);
- E.define gives each effect its behaviour (unit, strength, amount, ms, brew);
- spell shapes are this file's fixed ids 858800 + n (block 858800-858899): never reuse or renumber
  one, append new ones at the end;
- damage and heal rewrites go through E.on_damage / E.on_heal (one dispatcher each). Other hooks are
  registered once at load: aura apply (64, creatures 5), aura remove (67, creatures 8), periodic tick
  (68, creatures 9), spell damage taken (70, creatures 11), melee swing (69, creatures 10; observe
  only), player spell cast (5), group chat (20, returns true/false explicitly), text emote (24),
  login (3), logout (4), map change (28) and packet receive for CMSG_INSPECT (returns true). Every
  hook body runs under pcall and leaves at once while nobody carries an effect that needs it.

Safety rules kept throughout (from the reviews of waves 2-4):
- Links (Domino Link, Wrath Resonance, Living Simile, Love-Parting Pair, Tragic Play, The Bill,
  Rose Transfer, Level Upper, Mana Channel) break on distance, death, logout, map change, the
  effect's end and Lua reload (state is Lua only). Linked damage only reaches a unit that is alive,
  in combat, on the same map and in range; a player only as the link's owner, in the owner's group,
  or as the owner's enemy (consent: bearer and own group). Routed, redirected and reflected damage
  never kills a player or a player's pet; it lands as raw damage from the original attacker (credit)
  or, between same-side players, as the unit's own damage.
- Protective wards, immunities, absorbs and redirects land only on the drinker or the brewer's own
  side (F.ally_only): a warded or plain flask splash never shields a foe or a neutral NPC.
- Hostile-only searches; never neutral or friendly NPCs, vendors, guards or pets. Citizen Proxy is
  the one deliberate exception: it may hand a hit to a wild critter (creature type 8, unowned, not a
  civilian, guard or vendor) - the catalog's whole effect.
- Every immunity is short (Ambrosial Stain at most 5 s on a player and ends the moment the unit acts;
  Magic Drought pacifies and silences while immune, 4 s on a player); every stun on a player is at
  most 2.5 s; bosses are never linked, swapped, stunned or set to a health value.
- Every shape is cast with a positive duration and only while its effect still runs. This block's
  shapes are stripped from players at login, logout and when the script loads. Nothing is stored in
  the database; no creature field (faction, flags, react state) is changed.

Changed meanings (the catalog sentence could not be built as written):
- N9 Proxy Vessel: the vessel is a growing marker (stacks), not a creature; "turns on the unit" is the
  stored harm bursting back as shadow damage (never lethal on a player).
- N14 Abracadabra Triangle (SIMPLIFY): damage-over-time ticks shrink a step every 2 s, stacked debuffs
  lose a stack every 2 s, other debuffs lose time faster. Only harm that lands after it (ALE cannot
  list auras). Reverse Triangle: damage-over-time ticks on a foe of the brewer grow a step every 2 s.
- N19 Pain Sun: the shockwave is fire damage to the bearer's foes within 8 yd.
- N23 Vector Battery (SIMPLIFY): magic is reflected, knockbacks ignored, arrows miss; the battery is a
  timer (reflect charges need proc rows), and when it runs out the unit is stunned and silenced.
  A reflected spell never kills a player.
- N24 Lodestone Lash (SIMPLIFY): a spell-magnet area aura around the target (8 yd) pulls hostile
  magic aimed at its allies onto it; attacks on it hit more. Reverse Lash: attacks miss you more.
- N25 Lightning Rod: no chain-spell redirection; the rod draws a lightning strike every 3 s.
- N28 Scrying Mine: detection = Stalked or Bind Sight auras, and inspecting the bearer.
- N29 Veiled (SIMPLIFY): player single-target spells on it fizzle at the end of the cast, creature
  cast-time spells are interrupted; creature instants still land.
- N31 Fourth Wall: the bearer cannot speak in party or raid chat (incoming chat is not filtered).
- N32 Negating Hand: its hits strip one magic buff from the target; magic buffs from others are taken
  off the bearer and its healing taken is cut.
- N36 Level Upper: the shared stat bonus is an all-stats amount from the network's average stats.
- N40 Property Swap: health share or run speed (resistances cannot be read in ALE).

Install: copy into the server's lua_scripts with the other alchemy files. It loads after
rustwrath_alchemy_effects.lua and rustwrath_alchemy_data.lua (alphabetical), before the engine's
setup event makes the shapes live.
]]

local E = RUSTWRATH_ALCHEMY_EFFECTS
local DATA = RUSTWRATH_ALCHEMY_DATA

local function log(text)
    PrintInfo("[alchemy w5 wards] " .. tostring(text))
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

-- Everything this file keeps, in one table, so the file has few top-level locals.
local F = {
    S = {}, -- per-effect state: F.S[effect][guid key] = { gen, t0, ms, guid, marker, on_end, ... }
    emit = 0, -- > 0 while this file deals its own damage or heal (re-entry guard)
    routing = 0, -- routed hits bypass this file's shared-damage rules
    cap = nil, -- while emitting a self-cast nuke on a player: the most it may land for
    cd = {}, -- "what:guid key" -> { t, ms }: cooldowns
    groups = {}, -- link groups (Wrath Resonance, Level Upper): group key -> { guid key -> guid }
    simile_of = {}, -- ally guid key -> bearer guid key (Living Simile's reverse index)
    swings = {}, -- attacker guid key -> { vk, t }: a melee swing on its way (Negating Hand)
    thorn = {}, -- guid key -> { n, t }: Crystal Thorn's dispel window
    copied = {}, -- "guid key:aura id" -> time: an aura this file just copied (no ping-pong)
    inspect = {}, -- inspector guid key -> time: Scrying Mine's packet records
    dots_until = 0, -- this file's damage-over-time shapes may tick until then
    copying = 0, -- > 0 while this file copies an aura (its apply hook leaves it alone)
    failed = {}, -- hook name -> true once its failure was logged
}

local C = {
    BASE = 858800,
    TRIGGER = 12999, -- World Invisible Trigger: never a target
    ALL = 127, MAGIC = 126,
    SHAPE_LOW = 858000, SHAPE_HIGH = 859999, -- every alchemy shape
    MINE_LOW = 858800, MINE_HIGH = 858899, -- this file's block
    -- spell_dbc Attributes: SPELL_ATTR0_AURA_IS_DEBUFF (0x04000000) | SPELL_ATTR0_NO_AURA_CANCEL
    -- (0x80000000), as waves 2-4: the shells compute positivity from base points 0.
    DEBUFF = "(`Attributes` | 67108864 | 2147483648)",
    NOCANCEL = "(`Attributes` | 2147483648)",
    REMOVE_CANCEL = 2, REMOVE_DISPEL = 3, -- AURA_REMOVE_BY_CANCEL, AURA_REMOVE_BY_ENEMY_SPELL
    CRITTER = 8, BEAST = 1,
    POWER_MANA = 0, MOVE_RUN = 1,
    SCHOOL = { fire = 2, nature = 3, shadow = 5 }, -- SpellSchools for Unit:DealDamage
    MAIL = 3, PLATE = 4, SLOT_CHEST = 4, -- ITEM_SUBCLASS_ARMOR_*, EQUIPMENT_SLOT_CHEST
    CMSG_INSPECT = 276, PACKET_RECEIVE = 5, -- 0x114, PACKET_EVENT_ON_PACKET_RECEIVE
    FEIGN_DEATH = 5384,
    MAGIC_DISPEL_BIT = 2, -- 1 << DISPEL_MAGIC
    -- Lockout debuffs that gate a cooldown or a penalty: never shortened, removed or copied
    -- (Forbearance, Avenging Wrath Marker, Immune Shield Marker, Weakened Soul, Hypothermia, Sated,
    -- Exhaustion, Deserter, Resurrection Sickness, Recently Bandaged, Ardent Defender's cooldown).
    LOCKOUTS = { [25771] = true, [61987] = true, [61988] = true, [6788] = true, [41425] = true,
        [57724] = true, [57723] = true, [26013] = true, [15007] = true, [11196] = true, [66233] = true },
    -- Mechanics (SharedDefines Mechanics) as bit values of GetAllEffectsMechanicMask.
    MECH = { charm = 2, disorient = 4, fear = 32, root = 128, sleep = 1024, snare = 2048, stun = 4096,
        freeze = 8192, knockout = 16384, polymorph = 131072, banish = 262144, horror = 16777216,
        sapped = 1073741824 },
}

-- Effect rows ------------------------------------------------------------------------------------
-- Texts travel over the addon protocol: no ':' '|' ';' or TAB, and no commas.

local ROWS = {
    { id = "sorrowful_toll", anchor = "life", name = "Sorrowful Toll",
        effect = "A bell tolls - you and everyone in reach are set to the same share of health", harmful = false },
    { id = "domino_link", anchor = "life", name = "Domino Link",
        effect = "Up to four creatures are linked - wounds and stuns on one spread to the rest and a death fells them all",
        ward = "Severed - links cannot bind you", harmful = false },
    { id = "wrath_resonance", anchor = "life", name = "Wrath Resonance",
        effect = "Everyone carrying it splits any damage one of them takes evenly",
        ward = "Closed Heart - you are left out of shared-damage links", harmful = true },
    { id = "living_simile", anchor = "life", name = "Living Simile",
        effect = "You become like an ally - you share each other's buffs and you take a share of its wounds",
        ward = "Shared Sorrow - two enemies share every debuff", harmful = false },
    { id = "love_parting_pair", anchor = "life", name = "Love-Parting Pair",
        effect = "Two units share their healing - and if one dies the other is struck down", harmful = true },
    { id = "tragic_play", anchor = "life", name = "Tragic Play",
        effect = "Two units play a tragedy in three acts - shared wounds then shared sickness then a shared final blow",
        harmful = true },
    { id = "the_bill", anchor = "life", name = "The Bill",
        effect = "Damage you take is paid by a bound bearer - your pet or an ally - who pays half again as much",
        ward = "Paid in Full - you cannot be chosen as anyone's bearer", harmful = false },
    { id = "citizen_proxy", anchor = "life", name = "Citizen Proxy",
        effect = "Blows aimed at you land on nearby wild critters instead - one at a time", harmful = false },
    { id = "proxy_vessel", anchor = "shadow", name = "Proxy Vessel",
        effect = "A vessel eats every harm placed on you and swells - until it bursts or spills the harm back on you",
        harmful = false },
    { id = "rose_transfer", anchor = "life", name = "Rose Transfer",
        effect = "A share of every wound you take is pushed onto your marked foe",
        ward = "Sealed Flesh - wounds cannot be pushed onto you", harmful = false },
    { id = "bakus_appetite", anchor = "mind", name = "Baku's Appetite",
        effect = "Stuns and fears landing on nearby allies are eaten and turn into healing for you", harmful = false },
    { id = "origin_word", anchor = "mind", name = "Origin Word",
        effect = "A foe's first blow teaches you its origin - its later blows heal you for a share", harmful = false },
    { id = "sage_adaptation", anchor = "mind", name = "Sage Adaptation",
        effect = "Each time the same spell hits you it does less to you", harmful = false },
    { id = "abracadabra_triangle", anchor = "law", name = "Abracadabra Triangle",
        effect = "Harm on you shrinks away step by step - ticks weaken and stacks fall off",
        ward = "Reverse Triangle - harm on your foes grows step by step", harmful = false },
    { id = "story_damage", anchor = "mind", name = "Story Damage",
        effect = "Part of the damage you take is only told - it heals back once you leave combat",
        ward = "Hard Facts - damage you deal cannot be undone by stories", harmful = false },
    { id = "ambrosial_stain", anchor = "light", name = "Ambrosial Stain",
        effect = "Untouchable for a moment - the stain washes off in water or the moment you act", harmful = false },
    { id = "threshold_barrier", anchor = "light", name = "Threshold Barrier",
        effect = "Small hits pass through but the next heavy blow is blocked completely", harmful = false },
    { id = "malleable_hide", anchor = "earth", name = "Malleable Hide",
        effect = "Each hit you take grows a bigger shield - it fades when you go unhit", harmful = false },
    { id = "pain_sun", anchor = "heat", name = "Pain Sun",
        effect = "Damage you take is softened and stored - then bursts out as a burning shockwave", harmful = false },
    { id = "simple_circle", anchor = "motion", name = "Simple Circle",
        effect = "A small circle counters the first foe that steps into it every few seconds", harmful = false },
    { id = "free_wind", anchor = "storm", name = "Free Wind",
        effect = "Roots and snares on you turn into bursts of speed and pulls cannot move you", harmful = false },
    { id = "loophole", anchor = "law", name = "Loophole",
        effect = "Control on you may be reread as something milder - a stun becomes a slow", harmful = false },
    { id = "vector_battery", anchor = "motion", name = "Vector Battery",
        effect = "Spells bounce off you and pushes slide away - until the battery dies and leaves you helpless",
        harmful = false },
    { id = "lodestone_lash", anchor = "motion", name = "Lodestone Lash",
        effect = "Spells aimed at anyone near it curve into it and attacks on it rarely miss",
        ward = "Reverse Lash - attacks aimed at you veer away", harmful = true },
    { id = "lightning_rod", anchor = "storm", name = "Lightning Rod",
        effect = "Lightning seeks it out every few seconds and arcs to its allies close by",
        ward = "Grounded - lightning is sent into the ground", harmful = true },
    { id = "conductor", anchor = "storm", name = "Conductor",
        effect = "Lightning arcs from you to the nearest foe - and jumps to allies in mail or plate",
        ward = "Grounded - lightning is sent into the ground", harmful = false },
    { id = "black_blood", anchor = "life", name = "Black Blood",
        effect = "Whatever drains or bites you is poisoned by your blood", harmful = false },
    { id = "scrying_mine", anchor = "mind", name = "Scrying Mine",
        effect = "Foes who mark or inspect you set off an explosion on themselves", harmful = false },
    { id = "veiled", anchor = "shadow", name = "Veiled",
        effect = "Single-target spells on it fizzle - hostile and friendly alike",
        ward = "Hexproof - only hostile spells on you fizzle for a short while", harmful = true },
    { id = "magic_drought", anchor = "shadow", name = "Magic Drought",
        effect = "Untouched by any magic - but it can do nothing at all", harmful = true },
    { id = "fourth_wall", anchor = "mind", name = "Fourth Wall",
        effect = "Shut off from mind effects - but your party cannot hear you", harmful = false },
    { id = "negating_hand", anchor = "shadow", name = "Negating Hand",
        effect = "Your blows strip magic from foes - but magic cannot help you and luck turns from you",
        harmful = false },
    { id = "crystal_thorn", anchor = "earth", name = "Crystal Thorn",
        effect = "Every lingering harm on you is torn out - each one leaves a bleeding thorn", harmful = false },
    { id = "devil_salts", anchor = "heat", name = "Devil Salts",
        effect = "Wakes you from stuns and fears and sleep at once - then you thrash in panic",
        ward = "Calm Salts - wakes you from fear and sleep without the panic", harmful = false },
    { id = "statue_polish", anchor = "light", name = "Statue Polish",
        effect = "Rot and poison are scoured off and your polished armor dazzles the first attacker", harmful = false },
    { id = "level_upper", anchor = "mind", name = "Level Upper",
        effect = "Everyone in the network shares the network's strength - and collapses asleep when it ends",
        harmful = false },
    { id = "mana_channel", anchor = "mind", name = "Mana Channel",
        effect = "Your party's mana is pooled and evened out every few seconds",
        ward = "Sealed Well - your mana cannot be pooled or drawn", harmful = false },
    { id = "breath_tithe", anchor = "life", name = "Breath Tithe",
        effect = "Borrowed breath strengthens you - emote at an ally to pass a breath on but at none you go grey and weak",
        harmful = false },
    { id = "antithesis", anchor = "light", name = "Antithesis",
        effect = "When it ends the wounds you and your foe took since it began are swapped", harmful = false },
    { id = "property_swap", anchor = "chaos", name = "Property Swap",
        effect = "Two units trade their health or their speed",
        ward = "Fixed Nature - your properties cannot be traded", harmful = true },
    { id = "vein_swap", anchor = "chaos", name = "Vein Swap",
        effect = "Your health and mana trade places", harmful = false },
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

-- Shapes: 858800-858899 ---------------------------------------------------------------------------
-- Every aura shape is cast by the unit on itself (E.cast, or F.put3 for shapes with three amounts).

local function shape(n, k, aura, misc, name, icon, harmful, set, from, school)
    local cols = { Attributes = harmful and C.DEBUFF or C.NOCANCEL }
    for col, v in pairs(set or {}) do
        cols[col] = v
    end
    E.shape({ id = C.BASE + n, key = k, from = from, aura = aura, misc = misc, school = school, set = cols,
        display = { name, icon } })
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

-- Effect `i` of an instant shape as a plain spell effect (dispel 38, dispel mechanic 108) on the
-- caster (implicit target 1) unless `target` says otherwise.
local function effect(set, i, eff, misc, bp, target)
    set["Effect_" .. i] = tostring(eff)
    set["EffectAura_" .. i] = "0"
    set["EffectMiscValue_" .. i] = tostring(misc or 0)
    set["ImplicitTargetA_" .. i] = tostring(target or 1)
    set["ImplicitTargetB_" .. i] = "0"
    set["EffectBasePoints_" .. i] = tostring(bp or 0)
    set["EffectDieSides_" .. i] = "0"
    set["EffectAuraPeriod_" .. i] = "0"
    set["EffectRadiusIndex_" .. i] = "0"
    set["EffectTriggerSpell_" .. i] = "0"
    return set
end

-- A dummy aura (4) that shows a state.
local function marker(n, k, name, icon, harmful)
    shape(n, k, 4, 0, name, icon, harmful, { EffectAuraPeriod_1 = "0" })
end

local STUN = { Mechanic = "12" }
marker(0, "w5w_mk_domino", "Domino Link", "Spell_Shadow_SoulLeech_3", true)
marker(1, "w5w_mk_severed", "Severed", "Ability_Rogue_FeignDeath", false)
marker(2, "w5w_mk_resonance", "Wrath Resonance", "Spell_Shadow_UnholyFrenzy", true)
marker(3, "w5w_mk_closed", "Closed Heart", "Spell_Holy_SealOfSacrifice", false)
marker(4, "w5w_mk_simile", "Living Simile", "Spell_Holy_PrayerOfHealing", false)
marker(5, "w5w_mk_sorrow", "Shared Sorrow", "Spell_Shadow_CurseOfTounges", true)
marker(6, "w5w_mk_love", "Love-Parting Pair", "INV_ValentinesCard02", true)
marker(7, "w5w_mk_tragic", "Tragic Play", "INV_Misc_Book_09", true)
marker(8, "w5w_mk_bill", "The Bill", "INV_Misc_Note_01", false)
marker(9, "w5w_mk_paid", "Paid in Full", "INV_Misc_Coin_01", false)
marker(10, "w5w_mk_proxy", "Citizen Proxy", "Ability_Hunter_Pet_Rat", false)
marker(11, "w5w_mk_vessel", "Proxy Vessel", "INV_Misc_Orb_02", false)
marker(12, "w5w_mk_rose", "Rose Transfer", "INV_Misc_Flower_02", false)
marker(13, "w5w_mk_sealed", "Sealed Flesh", "Spell_Holy_SealOfProtection", false)
marker(14, "w5w_mk_baku", "Baku's Appetite", "Spell_Nature_Sleep", false)
marker(15, "w5w_mk_origin", "Origin Word", "INV_Misc_Book_11", false)
marker(16, "w5w_mk_sage", "Sage Adaptation", "Spell_Holy_MindVision", false)
marker(17, "w5w_mk_triangle", "Abracadabra Triangle", "Spell_Holy_SealOfWisdom", false)
marker(18, "w5w_mk_reverse", "Reverse Triangle", "Spell_Shadow_CurseOfMannoroth", true)
marker(19, "w5w_mk_story", "Story Damage", "INV_Misc_Book_09", false)
marker(20, "w5w_mk_facts", "Hard Facts", "INV_Misc_Book_11", false)
-- DAMAGE_IMMUNITY (40) for every school: at most a few seconds, ends when the unit acts.
shape(21, "w5w_stain", 40, C.ALL, "Ambrosial Stain", "Spell_Holy_DivineIntervention", false)
marker(22, "w5w_mk_threshold", "Threshold Barrier", "Spell_Holy_PowerWordBarrier", false)
shape(23, "w5w_hide", 69, C.ALL, "Malleable Hide", "Spell_Nature_StoneSkinTotem", false)
shape(24, "w5w_painsun", 69, C.ALL, "Pain Sun", "Spell_Fire_SunKey", false)
marker(25, "w5w_mk_circle", "Simple Circle", "Spell_Holy_CircleOfRenewal", false)
shape(26, "w5w_circle_stun", 12, 0, "Countered", "Ability_Warrior_Riposte", true, STUN)
-- EFFECT_IMMUNITY (37) to SPELL_EFFECT_PULL_TOWARDS (124) and PULL_TOWARDS_DEST (145).
shape(27, "w5w_free_wind", 37, 124, "Free Wind", "Spell_Nature_Cyclone", false, more({}, 2, 37, 145, 0))
shape(28, "w5w_wind_speed", 31, 0, "Tailwind", "Ability_Rogue_Sprint", false)
marker(29, "w5w_mk_loophole", "Loophole", "INV_Misc_Note_02", false)
shape(30, "w5w_lh_slow", 33, 0, "Reread as a Slow", "Spell_Nature_Slow", true)
shape(31, "w5w_lh_daze", 5, 0, "Reread as a Daze", "Spell_Shadow_MindSteal", true)
-- REFLECT_SPELLS (28, chance from the cast) and attackers' ranged hit (185) down.
shape(32, "w5w_battery", 28, 0, "Vector Battery", "Spell_Arcane_Blink", false, more({}, 2, 185, 0, 0))
shape(33, "w5w_helpless", 12, 0, "Battery Dead", "Spell_Nature_Purge", true, more({ Mechanic = "12" }, 2, 27, 0, 0))
-- SPELL_MAGNET (96) as an area aura on the owner's friends (APPLY_AREA_AURA_FRIEND 128, 8 yd).
shape(34, "w5w_magnet", 96, 0, "Lodestone Lash", "Spell_Nature_EarthBindTotem", true,
    { Effect_1 = "128", EffectRadiusIndex_1 = "14", EffectAuraPeriod_1 = "0" })
-- Attackers' melee, ranged and spell hit chance against the unit (184, 185, 186).
shape(35, "w5w_lash_exposed", 184, 0, "Lodestone", "Spell_Nature_EarthBindTotem", true,
    more(more({}, 2, 185, 0, 0), 3, 186, 0, 0))
shape(36, "w5w_reverse_lash", 184, 0, "Reverse Lash", "Spell_Nature_Cyclone", false,
    more(more({}, 2, 185, 0, 0), 3, 186, 0, 0))
shape(37, "w5w_rod", 87, 8, "Lightning Rod", "Spell_Nature_Lightning", true)
shape(38, "w5w_grounded", 87, 8, "Grounded", "Spell_Nature_GroundingTotem", false)
marker(39, "w5w_mk_conductor", "Conductor", "Spell_Nature_ChainLightning", false)
marker(40, "w5w_mk_blackblood", "Black Blood", "Spell_Shadow_LifeDrain", false)
shape(41, "w5w_venom", 3, 0, "Black Blood", "Spell_Nature_CorrosiveBreath", true, nil, E.CLONE.dot, 8)
marker(42, "w5w_mk_mine", "Scrying Mine", "Spell_Fire_SelfDestruct", false)
marker(43, "w5w_mk_veiled", "Veiled", "Spell_Shadow_Twilight", true)
marker(44, "w5w_mk_hexproof", "Hexproof", "Spell_Holy_SealOfProtection", false)
-- SCHOOL_IMMUNITY (39) to every magic school, and MOD_PACIFY_SILENCE (60): immune, never acting.
shape(45, "w5w_drought", 39, C.MAGIC, "Magic Drought", "Spell_Shadow_Teleport", true, more({}, 2, 60, 0, 0))
-- MECHANIC_IMMUNITY_MASK (147): charm, disorient, fear, sleep, polymorph, horror.
shape(46, "w5w_fourth_wall", 147, 2 + 4 + 32 + 1024 + 131072 + 16777216, "Fourth Wall", "Spell_Shadow_AntiShadow", false)
-- Healing taken (118) and own hit chance (54), both negative.
shape(47, "w5w_negating", 118, 0, "Negating Hand", "Spell_Shadow_DetectInvisibility", false, more({}, 2, 54, 0, 0))
-- An instant dispel of one magic buff, cast by the striker on its enemy target (implicit target 6).
shape(48, "w5w_negate_dispel", nil, nil, "Negated", "Spell_Holy_DispelMagic", false,
    effect({}, 1, 38, 1, 0, 6), E.CLONE.nuke)
-- An instant self-dispel of every dispel type (DISPEL_ALL 7): the caster's harmful auras go.
shape(49, "w5w_thorn_cleanse", nil, nil, "Crystal Thorn", "INV_Misc_Gem_Crystal_01", false,
    effect({}, 1, 38, 7, 9), E.CLONE.heal)
shape(50, "w5w_thorn_bleed", 3, 0, "Crystal Thorns", "Ability_Gouge", true, nil, E.CLONE.dot, 1)
-- Instant self-dispel of the stun (12), fear (5) and sleep (10) mechanics (DISPEL_MECHANIC 108).
shape(51, "w5w_salts_free", nil, nil, "Devil Salts", "INV_Misc_Dust_02", false,
    effect(effect(effect({}, 1, 108, 12, 0), 2, 108, 5, 0), 3, 108, 10, 0), E.CLONE.heal)
shape(52, "w5w_salts_panic", 5, 0, "Panic", "Spell_Shadow_DeathScream", true)
shape(53, "w5w_polish_cleanse", nil, nil, "Statue Polish", "INV_Misc_Dust_06", false,
    effect(effect({}, 1, 38, 3, 9), 2, 38, 4, 9), E.CLONE.heal)
marker(54, "w5w_mk_polish", "Statue Polish", "Spell_Holy_InnerFire", false)
shape(55, "w5w_dazzled", 54, 0, "Dazzled", "Spell_Holy_SearingLight", true)
shape(56, "w5w_level", 29, -1, "Level Upper", "Spell_Holy_MindVision", false)
shape(57, "w5w_level_sleep", 12, 0, "Collapsed", "Spell_Nature_Sleep", true, { Mechanic = "10" })
marker(58, "w5w_mk_channel", "Mana Channel", "Spell_Nature_ManaRegenTotem", false)
marker(59, "w5w_mk_well", "Sealed Well", "Spell_Frost_ManaRecharge", false)
shape(60, "w5w_breath", 29, -1, "Breath Tithe", "Spell_Holy_Restoration", false)
shape(61, "w5w_borrowed", 29, -1, "Borrowed Breath", "Spell_Holy_Restoration", false)
-- Damage done (79) and run speed (33), both negative: grey and weak.
shape(62, "w5w_grey", 79, C.ALL, "Breathless", "Spell_Shadow_AbominationExplosion", true, more({}, 2, 33, 0, 0))
marker(63, "w5w_mk_antithesis", "Antithesis", "Spell_Holy_SealOfMight", false)
shape(64, "w5w_swap_speed", 31, 0, "Traded Stride", "Ability_Rogue_Sprint", false)
shape(65, "w5w_swap_slow", 33, 0, "Traded Stride", "Spell_Nature_Slow", true)
marker(66, "w5w_mk_fixed", "Fixed Nature", "Spell_Nature_StoneClawTotem", false)
marker(67, "w5w_mk_grounded", "Grounded", "Spell_Nature_GroundingTotem", false)
shape(68, "w5w_struck", 12, 0, "Struck Down", "Spell_Shadow_DeathScream", true, STUN)
marker(69, "w5w_mk_hide", "Malleable Hide", "Spell_Nature_StoneSkinTotem", false)
shape(70, "w5w_sickness", 3, 0, "Shared Sickness", "Spell_Nature_NullifyDisease", true, nil, E.CLONE.dot, 8)
shape(71, "w5w_salts_calm", nil, nil, "Calm Salts", "INV_Misc_Dust_01", false,
    effect(effect({}, 1, 108, 5, 0), 2, 108, 10, 0), E.CLONE.heal)

-- Names of this file's damage-over-time shapes: their ticks never kill a player.
F.DOT_NAMES = { ["Alchemy w5w_venom"] = true, ["Alchemy w5w_thorn_bleed"] = true, ["Alchemy w5w_sickness"] = true }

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

-- A state's window: the base's duration, at least 2 s, at most `cap` (default 2 min).
local function span(d, cap)
    return math.max(2000, math.min(d or 30000, cap or 120000))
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

function F.any(list)
    for _, eff in ipairs(list) do
        local t = F.S[eff]
        if t and next(t) ~= nil then
            return true
        end
    end
    return false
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

-- A shape with up to three amounts (one per effect; nil keeps the row's base points).
F.gen3 = {}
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
    F.gen3[gk] = (F.gen3[gk] or 0) + 1
    local gen = F.gen3[gk]
    u:RegisterEvent(function(_, _, _, x)
        if F.gen3[gk] == gen then
            F.gen3[gk] = nil
            x:RemoveAura(id)
        end
    end, ms, 1)
    return true
end

-- Starts (or refreshes) a state for `ms`; the marker aura shows it. Returns the state and whether it
-- was already running (a refresh keeps its fields). A watcher ends it at its time or at death.
local function begin(eff, u, ms, mark, amount)
    F.S[eff] = F.S[eff] or {}
    local k = key(u)
    local old = F.S[eff][k]
    local running = old ~= nil and age(old.t0) < old.ms
    if old and not running then
        finish(eff, k, u, "end") -- its own watcher was lost: run its undo now
        old = nil
    end
    local s = running and old or {}
    s.gen = ((old and old.gen) or 0) + 1
    s.t0, s.ms, s.guid, s.marker = now(), math.max(1, math.floor(ms)), u:GetGUID(), mark
    F.S[eff][k] = s
    if mark then
        put(u, mark, amount or 0, s.ms)
    end
    local gen = s.gen
    u:RegisterEvent(function(id, _, _, obj)
        local cur = F.S[eff] and F.S[eff][k]
        if not cur or cur.gen ~= gen then
            obj:RemoveEventById(id)
            return
        end
        if obj:IsDead() then
            obj:RemoveEventById(id)
            finish(eff, k, obj, "death")
        elseif age(cur.t0) >= cur.ms then
            obj:RemoveEventById(id)
            finish(eff, k, obj, "end")
        end
    end, 500, math.floor(s.ms / 500) + 2)
    return s, running
end

-- Runs fn(unit, state) every `period` ms while the state lasts; fn returning false stops it.
local function every(u, eff, period, fn)
    local k = key(u)
    local s = F.S[eff] and F.S[eff][k]
    if not s then
        return
    end
    local gen = s.gen
    u:RegisterEvent(function(id, _, _, obj)
        local cur = F.S[eff] and F.S[eff][k]
        if not cur or cur.gen ~= gen or age(cur.t0) >= cur.ms or obj:IsDead() then
            obj:RemoveEventById(id)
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

function F.valid(g)
    return g ~= nil and g ~= 0 and tostring(g) ~= "0"
end

-- A unit again from its GUID: players anywhere, others on `near`'s map.
local function find(guid, near)
    if not F.valid(guid) then
        return nil
    end
    local p = GetPlayerByGUID(guid)
    if p then
        return p
    end
    local map = near and near:GetMap()
    local o = map and map:GetWorldObject(guid) or nil
    if o and (o:GetTypeId() == 3 or o:GetTypeId() == 4) then
        return o
    end
    return nil
end

local function tell(u, text)
    if u and is_player(u) then
        u:SendBroadcastMessage("|cffb07cff[Alchemy]|r " .. text)
    end
end

function F.boss(u)
    return is_creature(u) and (u:IsWorldBoss() or u:IsDungeonBoss())
end

function F.trigger(u)
    return is_creature(u) and (u:GetEntry() == C.TRIGGER or u:IsTrigger())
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

function F.near(a, b, r)
    return a and b and a:GetMapId() == b:GetMapId() and a:GetDistance(b) <= r
end

-- The applier recorded on the brew (rustwrath_alchemy.lua stamps the user), unless it is the unit.
function F.applier(u, brew)
    local by = brew and (brew.by or brew.brewer)
    if F.valid(by) and tostring(by) ~= key(u) then
        return by
    end
end

-- Units hostile to `u` (Unit::IsHostileTo), alive, no helper anchors, no one's pets.
function F.foes(u, r)
    local out = {}
    for _, v in ipairs(u:GetCreaturesInRange(r, 0, 1, 1) or {}) do
        if not F.trigger(v) and not v:IsDead() then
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

-- `u`'s own side: its group players and its own pets and guardians for a player; living creatures
-- of its faction for a creature. Never neutral NPCs.
function F.allies(u, r)
    local out, me = {}, key(u)
    if is_player(u) then
        for _, p in ipairs(u:GetPlayersInRange(r, 2, 1) or {}) do
            if key(p) ~= me and u:IsInSameGroupWith(p) then
                table.insert(out, p)
            end
        end
        for _, c in ipairs(u:GetCreaturesInRange(r, 0, 2, 1) or {}) do
            local owner = c:GetOwnerGUID()
            if F.valid(owner) and tostring(owner) == me then
                table.insert(out, c)
            end
        end
    else
        for _, c in ipairs(u:GetCreaturesInRange(r, 0, 2, 1) or {}) do
            if key(c) ~= me and c:GetFaction() == u:GetFaction() and not F.trigger(c) then
                table.insert(out, c)
            end
        end
    end
    return out
end

function F.nearest(u, list)
    local best, bd
    for _, v in ipairs(list) do
        local d = u:GetDistance(v)
        if not bd or d < bd then
            best, bd = v, d
        end
    end
    return best
end

-- PvP links and damage only involve flagged/FFA players or opponents in the same battleground.
function F.pvp_allowed(a, b)
    if not is_player(a) or not is_player(b) then
        return true
    end
    local function flagged(p)
        return p:IsPvPFlagged() or p:IsFFAPvP() or p:GetBattlegroundId() ~= 0
    end
    return a:IsFFAPvP() or b:IsFFAPvP()
        or (a:GetBattlegroundId() ~= 0 and a:GetBattlegroundId() == b:GetBattlegroundId())
        or (a:GetTeam() ~= b:GetTeam() and flagged(a) and flagged(b))
end

-- Whether `a` sees `b` as hostile (its own hostile search, so the core's rules decide).
function F.hostile_to(a, b)
    if not a or not b or a:GetMapId() ~= b:GetMapId() or key(a) == key(b) then
        return false
    end
    if is_player(a) and is_player(b) then
        return (a:GetTeam() ~= b:GetTeam() or a:IsFFAPvP() or b:IsFFAPvP()
            or (a:GetBattlegroundId() ~= 0 and a:GetBattlegroundId() == b:GetBattlegroundId()))
            and F.pvp_allowed(a, b)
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
    if key(a) == key(b) then
        return true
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

-- A creature a player's raw damage must leave alone: friendly to the player (guards, escorts, pets
-- of its side), or neither hostile nor fighting (neutral NPCs).
function F.protected(c, p)
    if F.friendly_to(p, c) then
        return true
    end
    return not c:IsInCombat() and not F.hostile_to(p, c)
end

-- A creature a player controls (pet, guardian): self-inflicted and linked damage never kills it.
function F.player_owned(u)
    if not is_creature(u) then
        return false
    end
    local og = u:GetOwnerGUID()
    return F.valid(og) and GetPlayerByGUID(og) ~= nil
end

-- Protective wards, immunities, absorbs and redirects are for the drinker and the brewer's own side
-- only: a splash never shields a foe or a neutral NPC.
function F.ally_only(u, brew)
    local by = F.applier(u, brew)
    if not by then
        return true
    end
    local b = find(by, u)
    return b ~= nil and F.friendly_to(b, u)
end

-- The owner of a link: the brewer when someone else and at hand, else the unit itself.
function F.owner(u, brew)
    local by = F.applier(u, brew)
    return (by and find(by, u)) or u
end

-- Whether linked damage may reach `x` for a link owned by `owner_guid`: creatures always (they are
-- the owner's foes or its own side, picked at link time); a player or a player's pet only as the
-- owner, in the owner's group, or as an enemy of the owner.
function F.consents(x, owner_guid)
    if is_creature(x) then
        if not F.player_owned(x) then
            return true
        end
        x = GetPlayerByGUID(x:GetOwnerGUID())
        if not x then
            return false
        end
    end
    if not F.valid(owner_guid) then
        return false
    end
    if tostring(owner_guid) == key(x) then
        return true
    end
    local o = GetPlayerByGUID(owner_guid)
    if not o then
        return false
    end
    if o:GetTeam() ~= x:GetTeam() then
        return true
    end
    return o:IsInSameGroupWith(x)
end

-- Raw damage (or school damage with `school`) to `u`, from `from` when it may hit `u` (credit and
-- threat), else as the unit's own damage, which never kills a player or a player's pet. `nolethal`
-- stops it at 1 health for every unit; `force` skips the protection check (Citizen Proxy's critters).
function F.hurt(u, amount, from, nolethal, school, force)
    amount = math.floor((amount or 0) + 0.5)
    if not u or amount < 1 or u:IsDead() then
        return 0
    end
    if from and (from:IsDead() or key(from) == key(u) or from:GetMapId() ~= u:GetMapId()) then
        from = nil
    end
    if from and is_player(from) then
        if is_player(u) then
            if from:GetTeam() == u:GetTeam() then
                from = nil -- same side: never a raw kill by a friend
            elseif not F.pvp_allowed(from, u) then
                return 0
            end
        elseif not force and F.protected(u, from) then
            return 0
        end
    end
    if nolethal or (not from and (is_player(u) or F.player_owned(u))) then
        amount = math.min(amount, u:GetHealth() - 1)
        if amount < 1 then
            return 0
        end
        u:SetHealth(u:GetHealth() - amount)
        return amount
    end
    local src = from or u
    F.emit = F.emit + 1
    local prev = F.cap
    F.cap = (nolethal or is_player(u)) and amount or nil
    local ok, err
    if school then
        ok, err = pcall(src.DealDamage, src, u, amount, false, school)
    else
        ok, err = pcall(src.DealDamage, src, u, amount, false)
    end
    F.cap = prev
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

-- A labelled self-cast nuke (no kill credit): on a player at most 15% of max health, never lethal
-- (the damage dispatcher holds the landed hit to the cap).
function F.punish(u, school, amount)
    if not u or u:IsDead() then
        return
    end
    amount = math.floor(amount or 0)
    if is_player(u) or F.player_owned(u) then
        amount = math.min(amount, math.floor(u:GetMaxHealth() * 0.15), u:GetHealth() - 1)
    end
    if amount < 1 then
        return
    end
    if is_player(u) or F.player_owned(u) then
        u:SetHealth(u:GetHealth() - amount)
        return
    end
    if not E.SHAPE_ID["nuke_" .. school] then
        return
    end
    F.emit = F.emit + 1
    local prev = F.cap
    F.cap = (is_player(u) or F.player_owned(u)) and amount or nil
    local ok, err = pcall(E.cast, u, "nuke_" .. school, amount)
    F.cap = prev
    F.emit = F.emit - 1
    if not ok then
        log("punish failed: " .. tostring(err))
    end
end

-- Hands `amount` of a hit to `x`, a unit linked to the victim, from the attacker `from_guid`, for a
-- link owned by `owner_guid`. Only a living unit in combat that consents; never lethal to a player or
-- a pet. Returns true when the hit is on its way.
function F.route(x, amount, from_guid, owner_guid)
    amount = math.floor(amount or 0)
    if amount < 1 or not x or x:IsDead() or not x:IsInCombat() or not F.consents(x, owner_guid) then
        return false
    end
    local nolethal = is_player(x) or F.player_owned(x)
    later(x, 1, function(y)
        F.routing = F.routing + 1
        local ok, err = pcall(F.hurt, y, amount, find(from_guid, y), nolethal)
        F.routing = F.routing - 1
        if not ok then
            log("routed damage failed: " .. tostring(err))
        end
    end)
    return true
end

-- A link may bind `u`: alive, no boss, no anchor, not Severed.
function F.linkable(u)
    return u and not u:IsDead() and not F.boss(u) and not F.trigger(u) and not state("severed", key(u))
end

-- `x` is on `b`'s side: both players of one team, `b`'s own pet, or creatures of one faction.
function F.same_side(b, x)
    if key(b) == key(x) then
        return false
    end
    if is_player(b) and is_player(x) then
        return b:GetTeam() == x:GetTeam()
    end
    if is_player(b) then
        local og = x:GetOwnerGUID()
        return F.valid(og) and tostring(og) == key(b)
    end
    if is_creature(x) then
        return x:GetFaction() == b:GetFaction()
    end
    return false
end

-- A partner for a pair (Living Simile, Love-Parting Pair, Tragic Play): the brewer when it is on
-- the unit's side, else the player's pet or nearest group member, else the creature's nearest
-- same-faction creature.
function F.partner(u, brew, r, eff)
    local function ok(x)
        return x and F.linkable(x) and F.near(u, x, r) and not (eff and state(eff, key(x)))
            and (not is_player(x) or not is_player(u) or u:IsInSameGroupWith(x))
    end
    local by = F.applier(u, brew)
    local b = by and find(by, u)
    if b and F.same_side(u, b) and ok(b) then
        return b
    end
    if is_player(u) then
        local pet = find(u:GetPetGUID(), u)
        if pet and ok(pet) then
            return pet
        end
    end
    local list = {}
    for _, x in ipairs(F.allies(u, r)) do
        if ok(x) then
            table.insert(list, x)
        end
    end
    return F.nearest(u, list)
end

-- The foe a unit is fighting: a player's selection, a creature's victim (hostile, alive, no boss).
function F.target_of(u)
    local t
    if is_player(u) then
        t = u:GetSelection()
    else
        t = u:GetVictim()
    end
    if t and (t:GetTypeId() == 3 or t:GetTypeId() == 4) and not t:IsDead() and not F.boss(t) and F.hostile_to(u, t) then
        return t
    end
end

-- The kind of control an aura is (stun, sleep, poly, fear, charm, root, snare), or nil.
function F.control(info)
    -- The mask comes back as a 64-bit userdata, which arithmetic refuses (the aura hook failed on
    -- every apply, found 2026-12-06): through its text to a number.
    local m = tonumber(tostring(info:GetAllEffectsMechanicMask() or 0)) or 0
    local function has(b)
        return math.floor(m / b) % 2 == 1
    end
    if has(C.MECH.sleep) then
        return "sleep"
    end
    if has(C.MECH.polymorph) or has(C.MECH.sapped) then
        return "poly"
    end
    if info:HasAura(12) or has(C.MECH.stun) or has(C.MECH.freeze) or has(C.MECH.knockout) then
        return "stun"
    end
    if info:HasAura(7) or has(C.MECH.fear) or has(C.MECH.horror) then
        return "fear"
    end
    if info:HasAura(6) or has(C.MECH.charm) then
        return "charm"
    end
    if info:HasAura(5) or has(C.MECH.disorient) then
        return "confuse"
    end
    if info:HasAura(26) or has(C.MECH.root) then
        return "root"
    end
    if info:HasAura(33) or has(C.MECH.snare) then
        return "snare"
    end
end

-- A timed, non-passive aura from someone else (or an alchemy shape of another wave), not a lockout
-- and not one of this file's shapes: the auras this file's hooks act on.
function F.foreign(u, aura, id, info)
    if id >= C.MINE_LOW and id <= C.MINE_HIGH or C.LOCKOUTS[id] then
        return false
    end
    local md = aura:GetMaxDuration()
    if not md or md <= 0 or info:IsPassive() then
        return false
    end
    if id >= C.SHAPE_LOW and id <= C.SHAPE_HIGH then
        return true
    end
    local cg = aura:GetCasterGUID()
    return not (F.valid(cg) and tostring(cg) == key(u))
end

-- Copies a player's aura `id` (cast by `caster`) onto `to` for `ms`: only between units that both
-- exist, never single-target, area or channelled spells, never onto a unit that has it already.
function F.copy_aura(caster, id, to, ms)
    if not caster or not is_player(caster) or not to or to:IsDead() or to:HasAura(id) or ms < 500 then
        return false
    end
    local info = GetSpellInfo(id)
    if not info or info:IsSingleTarget() or info:HasAreaAuraEffect() or info:IsChanneled() then
        return false
    end
    F.copied[key(to) .. ":" .. id] = now()
    F.copying = F.copying + 1
    local ok, a = pcall(caster.AddAura, caster, id, to)
    F.copying = F.copying - 1
    if ok and a then
        pcall(function()
            a:SetMaxDuration(ms)
            a:SetDuration(ms)
        end)
        return true
    end
    return false
end

-- Behaviours -------------------------------------------------------------------------------------
-- (unit, strength, amount, ms, brew): `amount` is one hit or tick at the unit's level.

-- N1 Sorrowful Toll: every unit within 10 yd of the unit that the brewer may judge - the unit, the
-- brewer, the brewer's group, and units hostile to the brewer - is set to their average health share.
-- Bosses and neutral NPCs are left out; nobody drops below 1 health. Once per 10 s per brewer.
def("sorrowful_toll", function(u, s, amt, d, brew)
    local owner = F.owner(u, brew)
    if F.cooling(owner, "toll", 10000) then
        return
    end
    local og = owner:GetGUID()
    later(u, 1, function(x)
        F.toll(x, find(og, x) or x)
    end)
end)

function F.toll(x, owner)
    local set, list = {}, {}
    local function add(v)
        if v and not v:IsDead() and not F.boss(v) and not F.trigger(v) and F.near(x, v, 10) and not set[key(v)] then
            set[key(v)] = true
            table.insert(list, v)
        end
    end
    add(x)
    add(owner)
    for _, v in ipairs(F.allies(owner, 30)) do
        if is_player(v) or F.player_owned(v) then
            add(v)
        end
    end
    for _, v in ipairs(F.foes(owner, 40)) do
        add(v)
    end
    if #list < 2 then
        return
    end
    local sum = 0
    for _, v in ipairs(list) do
        sum = sum + v:GetHealth() / math.max(1, v:GetMaxHealth())
    end
    local avg = sum / #list
    for _, v in ipairs(list) do
        v:SetHealth(math.max(1, math.floor(v:GetMaxHealth() * avg)))
        tell(v, string.format("A sorrowful toll: everyone in reach stands at %d%% health.", math.floor(avg * 100)))
    end
end

-- N2 Domino Link: up to four creatures hostile to the brewer (or, drunk, to the drinker) within 10 yd
-- of the unit are linked for the effect's time (at most 1 min). A hit on one copies a share (8% per
-- strength, at most 50%) to the others from the same attacker; a stun, fear, root or daze on one
-- lands on the others too (as this engine's own shapes, at most 4 s, once per 6 s each); a death
-- fells the rest for 10% of their health per strength (at most 90%, from the brewer). Members leave
-- at 30 yd from the others, at death and at the end. Ward Severed: links cannot bind the unit.
def("domino_link", function(u, s, amt, d, brew)
    local ms = span(d, 60000)
    local k = key(u)
    if state("domino", k) then
        return -- already linked (a smoke pulse): the link runs its own time
    end
    local owner = F.owner(u, brew)
    local pool = {}
    if key(owner) ~= k and is_creature(u) and F.hostile_to(owner, u) then
        table.insert(pool, u)
        for _, c in ipairs(F.allies(u, 10)) do
            table.insert(pool, c)
        end
    else
        for _, c in ipairs(F.foes(u, 10)) do
            table.insert(pool, c)
        end
    end
    local G = { members = {}, n = 0, share = pct(s, 8, 50) / 100, fell = pct(s, 10, 90) / 100,
        by = owner:GetGUID() }
    for _, c in ipairs(pool) do
        if G.n < 4 and is_creature(c) and F.linkable(c) and not F.player_owned(c) and not state("domino", key(c)) then
            G.members[key(c)] = c:GetGUID()
            G.n = G.n + 1
        end
    end
    if G.n < 2 then
        return
    end
    for mk, g in pairs(G.members) do
        local m = find(g, u)
        if m then
            local ms2 = begin("domino", m, ms, "w5w_mk_domino")
            ms2.g = G
            ms2.on_end = function(x, s2, why)
                F.domino_leave(x, s2, why)
            end
            every(m, "domino", 1000, F.domino_check)
        end
    end
    tell(owner, string.format("%d creatures fall into a domino link.", G.n))
end, function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    begin("severed", u, span(d, 300000), "w5w_mk_severed")
    -- Severing cuts the links the unit is in now.
    local k = key(u)
    for _, eff in ipairs({ "domino", "resonance", "love", "tragic", "simile", "sorrow" }) do
        finish(eff, k, u, "severed")
    end
end)

function F.domino_check(x, st)
    local G = st.g
    local close = false
    for mk, g in pairs(G.members) do
        if mk ~= key(x) then
            local m = find(g, x)
            if m and not m:IsDead() and F.near(x, m, 30) then
                close = true
                break
            end
        end
    end
    if not close then
        finish("domino", key(x), x, "apart")
        return false
    end
end

function F.domino_leave(x, st, why)
    local G = st.g
    local k = key(x)
    G.members[k] = nil
    G.n = G.n - 1
    if why ~= "death" then
        return
    end
    -- The fall: each other member loses a share of its health, from the brewer when it may hit it.
    for mk, g in pairs(G.members) do
        local m = find(g, x)
        if m and not m:IsDead() and F.near(x, m, 30) then
            local amount = math.floor(m:GetMaxHealth() * G.fell)
            local by = G.by
            later(m, 1, function(y)
                F.hurt(y, amount, find(by, y))
                tell(find(by, y), y:GetName() .. " falls with the domino.")
            end)
        end
    end
end

-- N3 Wrath Resonance: units carrying it from one brewer (foes and friends never mix) split every hit
-- one of them takes evenly with the others within 30 yd that are in combat (at most six). A player
-- joins only as the brewer or in the brewer's group (or as the brewer's enemy). Ward Closed Heart:
-- the unit is left out of shared-damage links (and leaves the one it is in).
def("wrath_resonance", function(u, s, amt, d, brew)
    local k = key(u)
    if F.boss(u) or F.trigger(u) or state("closed", k) or state("severed", k) then
        return
    end
    local owner = F.owner(u, brew)
    local og = owner:GetGUID()
    if is_player(u) and not F.consents(u, og) then
        return
    end
    local side = (key(owner) ~= k and F.hostile_to(owner, u)) and "f" or "a"
    local gk = tostring(og) .. ":" .. side
    local grp = F.groups[gk] or {}
    F.groups[gk] = grp
    local n = 0
    for _ in pairs(grp) do
        n = n + 1
    end
    if not grp[k] and n >= 6 then
        return
    end
    local st = begin("resonance", u, span(d, 60000), "w5w_mk_resonance")
    st.gk, st.owner = gk, og
    grp[k] = u:GetGUID()
    st.on_end = function(x, s2)
        local g2 = F.groups[s2.gk]
        if g2 then
            g2[key(x)] = nil
            if next(g2) == nil then
                F.groups[s2.gk] = nil
            end
        end
    end
end, function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    begin("closed", u, span(d, 300000), "w5w_mk_closed")
    finish("resonance", key(u), u, "closed")
end)

-- N4 Living Simile: the unit becomes like an ally (the brewer when on its side, else its pet or
-- nearest group member, else a same-faction creature, within 30 yd): a share of every hit the ally
-- takes (5% per strength, at most 40%) is taken by the unit instead, while both are within 40 yd and
-- the unit is in combat; buffs that players cast on either are copied to the other when both are
-- players. Ward Shared Sorrow: two enemies (the unit and its nearest ally when it is the brewer's
-- foe, else the unit's two nearest foes) share every debuff players put on either.
def("living_simile", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) or state("severed", key(u)) then
        return
    end
    local k = key(u)
    local old = state("simile", k)
    local ally = old and find(old.ally, u) or F.partner(u, brew, 30)
    if not ally then
        tell(u, "No ally is near enough to be like.")
        return
    end
    local st = begin("simile", u, span(d, 300000), "w5w_mk_simile")
    st.ally, st.share = ally:GetGUID(), pct(s, 5, 40) / 100
    st.owner = u:GetGUID()
    F.simile_of[key(ally)] = k
    st.on_end = function(x, s2)
        for ak, bk in pairs(F.simile_of) do
            if bk == key(x) then
                F.simile_of[ak] = nil
            end
        end
    end
    every(u, "simile", 1000, function(x, s2)
        local a = find(s2.ally, x)
        if not a or a:IsDead() or not F.near(x, a, 40) or state("severed", key(a)) then
            tell(x, "Your likeness fades.")
            finish("simile", key(x), x, "apart")
            return false
        end
    end)
    tell(u, "You become like " .. ally:GetName() .. ".")
end, function(u, s, amt, d, brew)
    local ms = span(d, 60000)
    local by = F.applier(u, brew)
    local b = by and find(by, u)
    local a, c
    if b and F.hostile_to(b, u) then
        a = u
        local list = {}
        for _, x in ipairs(F.allies(u, 10)) do
            if F.linkable(x) and not F.player_owned(x) then
                table.insert(list, x)
            end
        end
        c = F.nearest(u, list)
    elseif F.ally_only(u, brew) then
        local list = {}
        for _, x in ipairs(F.foes(u, 15)) do
            if F.linkable(x) and not state("sorrow", key(x)) then
                table.insert(list, x)
            end
        end
        table.sort(list, function(p, q)
            return u:GetDistance(p) < u:GetDistance(q)
        end)
        a, c = list[1], list[2]
    end
    if not a or not c or F.boss(a) or state("sorrow", key(a)) or state("sorrow", key(c)) then
        return
    end
    for _, pair in ipairs({ { a, c }, { c, a } }) do
        local st = begin("sorrow", pair[1], ms, "w5w_mk_sorrow")
        st.partner = pair[2]:GetGUID()
        every(pair[1], "sorrow", 1000, function(x, s2)
            local p = find(s2.partner, x)
            if not p or p:IsDead() or not F.near(x, p, 30) or not state("sorrow", key(p)) then
                finish("sorrow", key(x), x, "apart")
                return false
            end
        end)
    end
end)

-- N5 Love-Parting Pair: the unit and a partner on its side (pet or group member for a player, a
-- same-faction creature for a creature; within 20 yd) share healing: a share of every heal one gets
-- (6% per strength, at most 50%) also heals the other. If one dies the other is struck down: a
-- creature in combat dies (from the brewer when it may hit it), a player or pet loses 90% of its
-- health (never lethal) and is stunned 2 s. Apart beyond 40 yd, the bond breaks.
function F.pair(eff, u, s, ms, brew, r, mark, setup)
    if F.boss(u) or F.trigger(u) or state("severed", key(u)) or state(eff, key(u)) then
        return
    end
    local p = F.partner(u, brew, r, eff)
    if not p then
        return
    end
    local by = F.applier(u, brew)
    for _, pair in ipairs({ { u, p }, { p, u } }) do
        local st = begin(eff, pair[1], ms, mark)
        st.partner, st.s, st.by = pair[2]:GetGUID(), s, by
        st.share = pct(s, 6, 50) / 100
        if setup then
            setup(st)
        end
        st.on_end = function(x, s2, why)
            F.pair_end(eff, x, s2, why)
        end
        every(pair[1], eff, 500, function(x, s2)
            local q = find(s2.partner, x)
            if not q or not state(eff, key(q)) then
                finish(eff, key(x), x, "apart")
                return false
            end
            if not q:IsDead() and not F.near(x, q, 40) then
                tell(x, "You drift too far apart: the bond breaks.")
                finish(eff, key(x), x, "apart")
                finish(eff, key(q), q, "apart")
                return false
            end
        end)
    end
    return p
end

function F.pair_end(eff, x, st, why)
    local q = find(st.partner, x)
    if why ~= "death" or not q then
        return
    end
    local qst = state(eff, key(q))
    if not qst or (eff == "tragic" and F.act(qst) < 3) then
        if qst then
            finish(eff, key(q), q, "apart")
        end
        return
    end
    qst.struck = true
    finish(eff, key(q), q, "partner")
    local by = st.by
    later(q, 1, function(y)
        F.strike(y, by)
    end)
end

function F.strike(y, by)
    if y:IsDead() then
        return
    end
    if is_player(y) or F.player_owned(y) then
        F.hurt(y, math.floor(y:GetHealth() * 0.9), nil, true)
        put(y, "w5w_struck", 0, 2000)
        tell(y, "Your partner falls, and you are struck down with them.")
    elseif y:IsInCombat() then
        local b = find(by, y)
        F.hurt(y, y:GetHealth(), b)
    else
        F.hurt(y, math.floor(y:GetHealth() * 0.5), nil, true)
    end
end

def("love_parting_pair", function(u, s, amt, d, brew)
    local p = F.pair("love", u, s, span(d, 60000), brew, 20, "w5w_mk_love")
    if p then
        tell(u, "You and " .. p:GetName() .. " are bound until one of you falls.")
    end
end)

-- N6 Tragic Play: a pair as Love-Parting Pair, in three acts of a third of the time each (at least
-- 2 s, at most 20 s each): act one copies a share of every hit on one (5% per strength, at most 40%)
-- to the other; in act two each harm that lands on one makes the other sick (a nature
-- damage-over-time of half the effect's amount for the harm's time, at most 9 s, at most once per 3 s;
-- never lethal on a player); in act three one's death strikes the other down.
function F.act(st)
    return math.min(3, 1 + math.floor(age(st.t0) * 3 / math.max(1, st.ms)))
end

def("tragic_play", function(u, s, amt, d, brew)
    local p = F.pair("tragic", u, s, math.max(6000, span(d, 60000)), brew, 20, "w5w_mk_tragic", function(st)
        st.share, st.amt = pct(s, 5, 40) / 100, amt
    end)
    if p then
        for _, x in ipairs({ u, p }) do
            local st = state("tragic", key(x))
            if st then
                every(x, "tragic", 1000, function(y, s2)
                    local a = F.act(s2)
                    if a ~= s2.shown then
                        s2.shown = a
                        F.show(y, "w5w_mk_tragic", a)
                        tell(y, ({ "Act one: shared wounds.", "Act two: shared sickness.", "Act three: the shared final blow." })[a])
                    end
                end)
            end
        end
    end
end)

-- N7 The Bill: damage the unit takes is paid by a bound bearer - its pet, a guardian, or the nearest
-- group member (a creature: the nearest same-faction creature) within 20 yd - who pays half again as
-- much, while the bearer is alive, in combat and within 30 yd. A bearer that is a player or a pet
-- pays at most down to 1 health; the rest of the hit stays on the unit. Ward Paid in Full: the unit
-- cannot be chosen as a bearer.
def("the_bill", function(u, s, amt, d, brew)
    if F.boss(u) or F.trigger(u) then
        return
    end
    local st = begin("bill", u, span(d, 120000), "w5w_mk_bill")
    st.owner = u:GetGUID()
    st.bearer = F.bill_bearer(u)
    every(u, "bill", 2000, function(x, s2)
        local b = find(s2.bearer, x)
        if not b or b:IsDead() or not F.near(x, b, 30) then
            s2.bearer = F.bill_bearer(x)
        end
    end)
    local b = find(st.bearer, u)
    if b then
        tell(u, "The bill for your wounds goes to " .. b:GetName() .. ".")
    else
        tell(u, "Nobody is near to bear your bill yet.")
    end
end, function(u, s, amt, d, brew)
    if F.ally_only(u, brew) then
        begin("paid", u, span(d, 300000), "w5w_mk_paid")
    end
end)

function F.bill_bearer(u)
    local function ok(x)
        return x and not x:IsDead() and not F.trigger(x) and not F.boss(x) and F.near(u, x, 20)
            and not state("paid", key(x)) and key(x) ~= key(u)
    end
    if is_player(u) then
        for _, g in ipairs({ u:GetPetGUID(), u:GetMinionGUID() }) do
            local x = find(g, u)
            if ok(x) then
                return x:GetGUID()
            end
        end
    end
    local list = {}
    for _, x in ipairs(F.allies(u, 20)) do
        if ok(x) then
            table.insert(list, x)
        end
    end
    local b = F.nearest(u, list)
    return b and b:GetGUID() or nil
end

-- N8 Citizen Proxy: each hit on the unit (at most one per second, up to 4x the effect's amount) lands
-- on a wild critter within 15 yd instead - unowned critters only (creature type 8), never civilians,
-- guards, vendors or anything friendly to the unit; the critter takes the blow from the unit.
def("citizen_proxy", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    local st = begin("proxy", u, span(d, 120000), "w5w_mk_proxy")
    st.max, st.last = math.floor(amt * 4), 0
end)

function F.critter(v)
    local best, bd
    for _, c in ipairs(v:GetCreaturesInRange(15, 0, 0, 1) or {}) do
        if c:GetCreatureType() == C.CRITTER and not F.trigger(c) and not F.valid(c:GetOwnerGUID())
            and not c:IsCivilian() and not c:IsGuard() and not c:IsVendor() and not c:IsQuestGiver()
            and not c:IsDead() then
            local d = v:GetDistance(c)
            if not bd or d < bd then
                best, bd = c, d
            end
        end
    end
    if best and not F.friendly_to(v, best) then
        return best
    end
end

-- N9 Proxy Vessel: harmful auras others put on the unit are eaten by its vessel (removed); the
-- vessel swells (stacks) until it holds 3 + half the strength. Then at even odds it bursts
-- harmlessly, or spills the stored harm back: shadow damage of the effect's amount per harm (at most
-- a quarter of max health; never lethal on a player).
def("proxy_vessel", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    local st, running = begin("vessel", u, span(d, 120000), "w5w_mk_vessel")
    if not running then
        st.n = 0
    end
    st.cap, st.amt = 3 + math.floor(s / 2), amt
    F.show(u, "w5w_mk_vessel", math.max(1, st.n))
end)

function F.vessel_eat(x, id)
    local st = state("vessel", key(x))
    if not st or not x:HasAura(id) then
        return
    end
    x:RemoveAura(id)
    st.n = st.n + 1
    F.show(x, "w5w_mk_vessel", st.n)
    if st.n < st.cap then
        return
    end
    local stored = st.n * st.amt
    finish("vessel", key(x), x, "full")
    if math.random() < 0.5 then
        tell(x, "Your vessel bursts, and the harm it held is gone.")
    else
        tell(x, "Your vessel turns on you and spills what it held.")
        F.punish(x, "shadow", math.min(stored, math.floor(x:GetMaxHealth() * 0.25)))
    end
end

-- N10 Rose Transfer: a share of every hit on the unit (5% per strength, at most 40%) is pushed onto
-- its marked foe (its target when it lands, else the nearest foe within 20 yd) as the unit's own
-- damage, while that foe is alive, in combat and within 40 yd; on a player at most 15% of its max
-- health per hit and never lethal. Ward Sealed Flesh: wounds cannot be pushed onto the unit.
def("rose_transfer", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    local t = F.target_of(u)
    if not t or state("sealed", key(t)) then
        local list = {}
        for _, v in ipairs(F.foes(u, 20)) do
            if not F.boss(v) and not state("sealed", key(v)) then
                table.insert(list, v)
            end
        end
        t = F.nearest(u, list)
    end
    if not t then
        tell(u, "No foe is near enough to mark.")
        return
    end
    local st = begin("rose", u, span(d, 120000), "w5w_mk_rose")
    st.target, st.share = t:GetGUID(), pct(s, 5, 40) / 100
    tell(u, "Your wounds will bloom on " .. t:GetName() .. ".")
end, function(u, s, amt, d, brew)
    if F.ally_only(u, brew) then
        begin("sealed", u, span(d, 300000), "w5w_mk_sealed")
    end
end)

-- N11 Baku's Appetite: stuns, sleeps, fears, polymorphs, charms and roots that land on the unit's
-- allies within 20 yd (from someone else) are eaten - taken off - and heal the unit for 1.5x the
-- effect's amount. It eats 2 + half the strength, then it is sated.
def("bakus_appetite", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    local st = begin("baku", u, span(d, 120000), "w5w_mk_baku")
    st.left, st.heal = 2 + math.floor(s / 2), amt * 1.5
    F.show(u, "w5w_mk_baku", st.left)
end)

function F.baku(x, id)
    local xk = key(x)
    for bk, st in pairs(F.S.baku or {}) do
        if bk ~= xk and age(st.t0) < st.ms and st.left > 0 then
            local b = find(st.guid, x)
            if b and not b:IsDead() and F.near(b, x, 20) and F.same_side(b, x) then
                st.left = st.left - 1
                local heal, bg = st.heal, st.guid
                later(x, 1, function(y)
                    if y:HasAura(id) then
                        y:RemoveAura(id)
                    end
                    local b2 = find(bg, y)
                    local s2 = b2 and state("baku", key(b2))
                    if b2 and s2 then
                        F.heal(b2, heal)
                        F.show(b2, "w5w_mk_baku", math.max(1, s2.left))
                        tell(b2, "You eat the spell binding " .. y:GetName() .. ".")
                        if s2.left <= 0 then
                            finish("baku", key(b2), b2, "sated")
                        end
                    end
                end)
                return true
            end
        end
    end
    return false
end

-- N12 Origin Word: the first blow a foe deals the unit teaches it that foe's origin; that foe's
-- later blows heal the unit for a share (4% per strength, at most 40%, at most 3x the amount each).
def("origin_word", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    local st, running = begin("origin", u, span(d, 120000), "w5w_mk_origin")
    if not running then
        st.seen = {}
    end
    st.share, st.max = pct(s, 4, 40) / 100, amt * 3
end)

-- N13 Sage Adaptation: each hit of the same spell (by name; direct hits and ticks) does a step less
-- to the unit (3% per strength per hit, at most 20% a step and 60% in all); repeat debuffs of a
-- spell it has met are shortened by the same share.
def("sage_adaptation", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    local st, running = begin("sage", u, span(d, 300000), "w5w_mk_sage")
    if not running then
        st.hits = {}
    end
    st.step = pct(s, 3, 20) / 100
end)

function F.sage_factor(st, name)
    local n = st.hits[name] or 0
    st.hits[name] = n + 1
    return 1 - math.min(0.6, n * st.step)
end

-- N14 Abracadabra Triangle (simplified): damage-over-time ticks on the unit shrink a step every 2 s
-- (3% per strength a step, at most 20%), and harmful auras that land on it from others shrink every
-- 2 s: a stack falls off, or a single one loses extra time. Lockouts are never touched. Ward Reverse
-- Triangle: on a foe of the brewer, damage-over-time ticks grow a step every 2 s (at most +60%).
def("abracadabra_triangle", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    local st, running = begin("triangle", u, span(d, 120000), "w5w_mk_triangle")
    if not running then
        st.first, st.debuffs, st.nd = {}, {}, 0
    end
    st.step = pct(s, 3, 20) / 100
    every(u, "triangle", 2000, F.triangle_tick)
end, function(u, s, amt, d, brew)
    local by = F.applier(u, brew)
    local b = by and find(by, u)
    if not b or not F.hostile_to(b, u) then
        return
    end
    local st, running = begin("reverse", u, span(d, 60000), "w5w_mk_reverse")
    if not running then
        st.first = {}
    end
    st.step = pct(s, 3, 20) / 100
end)

function F.triangle_tick(x, st)
    local extra = math.floor(1000 * (0.5 + st.step * 5))
    for id in pairs(st.debuffs) do
        local a = x:GetAura(id)
        if not a then
            st.debuffs[id] = nil
            st.nd = st.nd - 1
        else
            local n = a:GetStackAmount() or 1
            if n > 1 then
                a:SetStackAmount(n - 1)
            else
                local rem = a:GetDuration()
                if rem and rem > 0 then
                    if rem <= extra then
                        a:Remove()
                    else
                        a:SetDuration(rem - extra)
                    end
                end
            end
        end
    end
end

-- The tick factor of a triangle state for one spell: steps since its first tick.
function F.tri_steps(st, name)
    local t0 = st.first[name]
    if not t0 then
        st.first[name] = now()
        return 0
    end
    return math.floor(age(t0) / 2000)
end

-- N15 Story Damage: a share of every hit on the unit (6% per strength, at most 50%) is only told: once
-- the unit is out of combat it heals back (within a minute after the effect ends; at most max
-- health). Ward Hard Facts: damage the unit deals is never booked by a story.
def("story_damage", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    local st, running = begin("story", u, span(d, 300000), "w5w_mk_story")
    if not running then
        st.booked = 0
    end
    st.share = pct(s, 6, 50) / 100
    st.on_end = function(x, s2)
        F.story_after(x, s2.booked)
    end
    every(u, "story", 1000, function(x, s2)
        if s2.booked > 0 and not x:IsInCombat() then
            F.heal(x, s2.booked)
            tell(x, "The story ends: " .. s2.booked .. " of your wounds were only told.")
            s2.booked = 0
        end
    end)
end, function(u, s, amt, d, brew)
    if F.ally_only(u, brew) then
        begin("facts", u, span(d, 300000), "w5w_mk_facts")
    end
end)

-- After the effect: the told wounds still heal once the unit leaves combat, for up to a minute.
function F.story_after(x, booked)
    if not booked or booked < 1 or x:IsDead() then
        return
    end
    if not x:IsInCombat() then
        F.heal(x, booked)
        return
    end
    local n = 0
    x:RegisterEvent(function(id, _, _, y)
        n = n + 1
        if y:IsDead() or n > 60 then
            y:RemoveEventById(id)
        elseif not y:IsInCombat() then
            y:RemoveEventById(id)
            F.heal(y, booked)
            tell(y, "The story ends: " .. booked .. " of your wounds were only told.")
        end
    end, 1000, 61)
end

-- N16 Ambrosial Stain: immune to all damage for 3 s + 0.3 s per strength (at most 5 s on a player, 8
-- s otherwise). It washes off in water, when the unit deals damage, or when a player casts. Not again
-- within 15 s of the end. The drinker and the brewer's side only.
def("ambrosial_stain", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    local ms = math.min(d, 3000 + s * 300, is_player(u) and 5000 or 8000)
    if state("stain", key(u)) or F.cooling(u, "stain", ms + 15000) then
        return
    end
    local st = begin("stain", u, ms)
    st.on_end = function(x)
        unput(x, "w5w_stain")
    end
    put(u, "w5w_stain", 0, ms)
    local id = E.SHAPE_ID.w5w_stain
    if not id or not u:HasAura(id) then
        finish("stain", key(u), u, "immune") -- the dispatcher must never shield a unit the aura missed
        return
    end
    every(u, "stain", 500, function(x)
        if not x:HasAura(id) then
            finish("stain", key(x), x, "broken")
            return false
        end
        if x:IsInWater() then
            tell(x, "The water washes your stain away.")
            finish("stain", key(x), x, "water")
            return false
        end
    end)
end)

function F.unstain(x)
    if state("stain", key(x)) then
        finish("stain", key(x), x, "acted")
        tell(x, "Acting washes your stain away.")
    end
end

-- N17 Threshold Barrier: hits below the threshold (30% of max health less 2% per strength, at least
-- 12%) pass; the next hit at or above it is blocked completely. 1 + a quarter of the strength blocks.
def("threshold_barrier", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    local st = begin("threshold", u, span(d, 300000), "w5w_mk_threshold")
    st.charges = 1 + math.floor(s / 4)
    st.frac = math.max(12, 30 - s * 2) / 100
    F.show(u, "w5w_mk_threshold", st.charges)
end)

-- N18 Malleable Hide: each hit on the unit recasts its absorb shield bigger than the last (half the
-- effect's amount per hit in a row, five at most, at most 30% of max health); the shield lasts 4 s
-- and the count resets after 4 s unhit.
def("malleable_hide", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    local st, running = begin("hide", u, span(d, 300000), "w5w_mk_hide")
    if not running then
        st.n, st.last = 0, 0
    end
    st.base = amt * 0.5
    st.on_end = function(x)
        unput(x, "w5w_hide")
    end
end)

-- N19 Pain Sun: an absorb shield of twice the effect's amount; a share of every other hit (4% per
-- strength, at most 30%) is softened and stored. A quarter of max health stored, the effect's end,
-- or the shield broken by damage releases it: fire damage to every foe within 8 yd (six at most;
-- stored plus the broken shield, at most 6x the amount each).
def("pain_sun", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    local ms = span(d, 120000)
    local st, running = begin("painsun", u, ms)
    if not running then
        st.store = 0
    end
    st.share, st.shield, st.amt = pct(s, 4, 30) / 100, math.floor(amt * 2), amt
    st.on_end = function(x, s2, why)
        unput(x, "w5w_painsun")
        if why ~= "death" and s2.store > 0 then
            F.sun_burst(x, s2, 0)
        end
    end
    put(u, "w5w_painsun", st.shield, ms)
end)

function F.sun_burst(x, st, extra)
    local total = st.store + (extra or 0)
    st.store = 0
    if total < 1 or x:IsDead() then
        return
    end
    local each = math.min(total, math.floor(st.amt * 6))
    local n = 0
    for _, f in ipairs(F.foes(x, 8)) do
        if n >= 6 then
            break
        end
        if F.hurt(f, each, x, is_player(f) or F.player_owned(f), C.SCHOOL.fire) > 0 then
            n = n + 1
        end
    end
    tell(x, string.format("Your pain bursts as a burning sun (%d caught).", n))
end

-- N20 Simple Circle: a 3 yd circle around the unit: the first foe that steps in (at most every 4 s)
-- is countered for 1.5x the effect's amount and stunned 1.5 s (not bosses).
def("simple_circle", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    local st, running = begin("circle", u, span(d, 300000), "w5w_mk_circle")
    if not running then
        st.inside, st.next = {}, 0
    end
    st.amt = amt * 1.5
    every(u, "circle", 500, F.circle_tick)
end)

function F.circle_tick(x, st)
    local cur = {}
    local newcomer
    for _, f in ipairs(F.foes(x, 3)) do
        local fk = key(f)
        cur[fk] = true
        if not st.inside[fk] and not newcomer then
            newcomer = f
        end
    end
    st.inside = cur
    if newcomer and now() >= st.next then
        st.next = now() + 4000
        F.hurt(newcomer, st.amt, x, is_player(newcomer) or F.player_owned(newcomer))
        if not F.boss(newcomer) then
            put(newcomer, "w5w_circle_stun", 0, 1500)
        end
        tell(x, newcomer:GetName() .. " steps into your circle and is countered.")
    end
end

-- N21 Free Wind: roots and snares that land on the unit (from others, or another wave's shapes) are
-- taken off and become a burst of speed (6% per strength, at most 60%, 3 s); pulls cannot move it
-- (immune to the pull effects).
def("free_wind", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    local ms = span(d, 300000)
    local st = begin("wind", u, ms, "w5w_free_wind")
    st.speed = pct(s, 6, 60)
end)

-- N22 Loophole: a stun, sleep, polymorph, fear, charm or root landing on the unit (from others or
-- another wave's shapes) is, at 30% + 7% per strength (at most 90%), reread as something milder: a
-- stun, sleep or polymorph becomes a 50% slow, a fear or charm a 2 s daze, a root a 40% slow, for
-- what was left of it (at most 4 s).
def("loophole", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    local st = begin("loophole", u, span(d, 300000), "w5w_mk_loophole")
    st.chance = math.min(0.9, 0.3 + s * 0.07)
end)

function F.reread(x, id, kind)
    local a = x:GetAura(id)
    if not a or not state("loophole", key(x)) then
        return
    end
    local rem = a:GetDuration()
    if not rem or rem <= 0 then
        rem = 4000
    end
    rem = math.max(500, math.min(rem, 4000))
    x:RemoveAura(id)
    if kind == "fear" or kind == "charm" then
        put(x, "w5w_lh_daze", 0, math.min(rem, 2000))
    elseif kind == "root" then
        put(x, "w5w_lh_slow", -40, rem)
    else
        put(x, "w5w_lh_slow", -50, rem)
    end
    tell(x, "A loophole: the spell binding you is reread as something milder.")
end

-- N23 Vector Battery (simplified): for 2.5 s + 0.5 s per strength (at most 6 s on a player, 8 s
-- otherwise) magic is reflected, knockbacks miss and arrows miss more often (5% per strength, at
-- most 50%). When the battery runs out the unit is stunned and silenced (1.5 s on a player, 2.5 s
-- otherwise; not bosses). Not again within 15 s. A reflected spell never kills a player.
def("vector_battery", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    local ms = math.min(d, 2500 + s * 500, is_player(u) and 6000 or 8000)
    if state("battery", key(u)) or F.cooling(u, "battery", ms + 15000) then
        return
    end
    local st = begin("battery", u, ms)
    F.cd["battery:" .. key(u)] = { t = now(), ms = ms + 15000 }
    st.on_end = function(x, s2, why)
        unput(x, "w5w_battery")
        unput(x, "immune_knockback")
        if why == "end" and not F.boss(x) then
            put(x, "w5w_helpless", 0, is_player(x) and 1500 or 2500)
            tell(x, "Your vector battery dies, and you with it, for a moment.")
        end
    end
    F.put3(u, "w5w_battery", 100, -pct(s, 5, 50), nil, ms)
    put(u, "immune_knockback", 0, ms)
end)

-- A reflected spell is the caster's own: a player's self-damage while a battery is near never kills.
function F.battery_near(v)
    for _, st in pairs(F.S.battery or {}) do
        if age(st.t0) < st.ms then
            local b = find(st.guid, v)
            if b and F.near(b, v, 50) then
                return true
            end
        end
    end
    return false
end

-- N24 Lodestone Lash (simplified): an 8 yd spell-magnet area aura around the unit draws hostile
-- magic aimed at its allies onto it, and attacks on it hit more (4% per strength, at most 40%). At
-- most 1 min. Ward Reverse Lash: attacks aimed at the unit miss more by the same share.
def("lodestone_lash", function(u, s, amt, d, brew)
    if F.trigger(u) then
        return
    end
    local ms = span(d, 60000)
    local x = pct(s, 4, 40)
    local st = begin("lash", u, ms)
    st.on_end = function(y)
        unput(y, "w5w_magnet")
        unput(y, "w5w_lash_exposed")
    end
    put(u, "w5w_magnet", 0, ms)
    F.put3(u, "w5w_lash_exposed", x, x, x, ms)
end, function(u, s, amt, d, brew)
    if F.ally_only(u, brew) then
        local x = pct(s, 4, 40)
        F.put3(u, "w5w_reverse_lash", -x, -x, -x, span(d, 120000))
    end
end)

-- N25 Lightning Rod: the unit takes more nature damage (5% per strength, at most 50%) and lightning
-- strikes it every 3 s for the effect's amount (a self-cast nuke: on a player at most 15% of max
-- health, never lethal); allies within 5 yd that are in combat are hit for half (a player's group
-- only, never lethal to players). At most 1 min. Ward Grounded: nature damage taken down by the same
-- share, and lightning from this file passes the unit by.
def("lightning_rod", function(u, s, amt, d, brew)
    if F.trigger(u) then
        return
    end
    local ms = span(d, 60000)
    local st = begin("rod", u, ms)
    st.amt = amt
    st.on_end = function(x)
        unput(x, "w5w_rod")
    end
    put(u, "w5w_rod", pct(s, 5, 50), ms)
    every(u, "rod", 3000, F.rod_strike)
end, function(u, s, amt, d, brew)
    if F.ally_only(u, brew) then
        local ms = span(d, 300000)
        begin("grounded", u, ms, "w5w_mk_grounded")
        put(u, "w5w_grounded", -pct(s, 5, 50), ms)
        finish("rod", key(u), u, "grounded")
    end
end)

function F.rod_strike(x, st)
    if state("grounded", key(x)) then
        return
    end
    F.punish(x, "nature", st.amt)
    for _, a in ipairs(F.allies(x, 5)) do
        if a:IsInCombat() and not state("grounded", key(a)) and not F.boss(a) then
            local nolethal = is_player(a) or F.player_owned(a)
            F.hurt(a, st.amt * 0.5, nil, nolethal, C.SCHOOL.nature)
        end
    end
end

-- N26 Conductor: every 3 s lightning arcs from the unit to its nearest foe within 10 yd (the effect's
-- amount, from the unit) and jumps to group members within 8 yd in mail or plate who are in combat
-- (half, never lethal). Ward Grounded: as Lightning Rod's.
def("conductor", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    local st = begin("conductor", u, span(d, 120000), "w5w_mk_conductor")
    st.amt = amt
    every(u, "conductor", 3000, F.conduct)
end, function(u, s, amt, d, brew)
    if F.ally_only(u, brew) then
        local ms = span(d, 300000)
        begin("grounded", u, ms, "w5w_mk_grounded")
        put(u, "w5w_grounded", -pct(s, 5, 50), ms)
    end
end)

function F.conduct(x, st)
    local list = {}
    for _, f in ipairs(F.foes(x, 10)) do
        if not state("grounded", key(f)) then
            table.insert(list, f)
        end
    end
    local f = F.nearest(x, list)
    if not f then
        return
    end
    F.hurt(f, st.amt, x, is_player(f) or F.player_owned(f), C.SCHOOL.nature)
    if not is_player(x) then
        return
    end
    for _, p in ipairs(F.allies(x, 8)) do
        if is_player(p) and p:IsInCombat() and not state("grounded", key(p)) then
            local item = p:GetEquippedItemBySlot(C.SLOT_CHEST)
            local sub = item and item:GetSubClass()
            if sub == C.MAIL or sub == C.PLATE then
                F.hurt(p, st.amt * 0.5, nil, true, C.SCHOOL.nature)
                tell(p, "Lightning jumps to your armor.")
            end
        end
    end
end

-- N27 Black Blood: whoever leeches the unit (leech, mana leech or health funnel auras) or a beast
-- that hits it is poisoned: a nature damage-over-time of 0.6x the effect's amount for 6 s (cast by
-- the poisoned unit on itself; never lethal on a player), at most once per 3 s per attacker.
def("black_blood", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    local st = begin("blackblood", u, span(d, 120000), "w5w_mk_blackblood")
    st.amt = amt
end)

function F.poison(attacker_guid, near, amount)
    local a = find(attacker_guid, near)
    if not a or a:IsDead() or F.cooling(a, "blackblood", 3000) then
        return
    end
    F.dots_until = math.max(F.dots_until, now() + 10000)
    put(a, "w5w_venom", math.max(1, math.floor(amount * 0.6)), 6000)
    tell(a, "Black blood burns in your veins.")
end

-- N28 Scrying Mine: whoever puts a mark or sight on the unit (Stalked or Bind Sight auras) or inspects
-- it, when hostile to it, takes a fire explosion of 3x the effect's amount from the unit (at most once
-- per 10 s per caster; never lethal to a player).
def("scrying_mine", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    local st = begin("mine", u, span(d, 300000), "w5w_mk_mine")
    st.amt = amt * 3
end)

function F.mine_blast(bearer, caster)
    local st = state("mine", key(bearer))
    if not st or not caster or caster:IsDead() or not F.hostile_to(bearer, caster) then
        return
    end
    if F.cooling(caster, "mine", 10000) then
        return
    end
    F.hurt(caster, st.amt, bearer, is_player(caster) or F.player_owned(caster), C.SCHOOL.fire)
    tell(caster, "Your scrying sets off a mine on " .. bearer:GetName() .. ".")
    tell(bearer, caster:GetName() .. " scried you and set off your mine.")
end

-- N29 Veiled (simplified): single-target spells aimed at the unit fizzle - a player's at the end of
-- its cast, a creature's cast-time spell when it is seen (every 0.5 s); creature instants still land.
-- 10 s on a player, at most 30 s otherwise. Ward Hexproof: only hostile spells, at most 6 s, the
-- drinker and the brewer's side only.
def("veiled", function(u, s, amt, d, brew)
    if F.trigger(u) then
        return
    end
    local st = begin("veiled", u, math.max(2000, math.min(d, is_player(u) and 10000 or 30000)), "w5w_mk_veiled")
    st.hostile_only = false
    every(u, "veiled", 500, F.veil_watch)
end, function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    local st = begin("hexproof", u, math.max(2000, math.min(d, 6000)), "w5w_mk_hexproof")
    st.hostile_only = true
    every(u, "hexproof", 500, F.veil_watch)
end)

-- Creature casts aimed at a veiled unit are interrupted.
function F.veil_watch(x, st)
    local list
    if st.hostile_only then
        list = x:GetCreaturesInRange(40, 0, 1, 1)
    else
        list = x:GetCreaturesInRange(40, 0, 0, 1)
    end
    local xk = key(x)
    for _, c in ipairs(list or {}) do
        if c:IsCasting() and key(c) ~= xk then
            local sp = c:GetCurrentSpell(1)
            local ok, tg = pcall(function()
                return sp and sp:GetTarget()
            end)
            local ok2, tk = pcall(function()
                return tg and tostring(tg:GetGUID())
            end)
            if ok and ok2 and tk == xk then
                sp:Cancel()
            end
        end
    end
end

-- N30 Magic Drought: immune to every magic school and pacified and silenced (it can do nothing): 4 s
-- on a player, at most 6 s otherwise; not bosses; not again within 20 s.
def("magic_drought", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) or F.boss(u) or F.trigger(u) then
        return
    end
    local ms = math.min(d, is_player(u) and 4000 or 6000)
    if state("drought", key(u)) or F.cooling(u, "drought", ms + 20000) then
        return
    end
    local st = begin("drought", u, ms)
    st.on_end = function(x)
        unput(x, "w5w_drought")
    end
    put(u, "w5w_drought", 0, ms)
end)

-- N31 Fourth Wall: immune to charm, disorient, fear, sleep, polymorph and horror for at most 20 s;
-- the unit cannot speak in party or raid chat meanwhile. The drinker and the brewer's side only.
def("fourth_wall", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    local ms = math.max(2000, math.min(d, 20000))
    local st = begin("fourth", u, ms)
    st.on_end = function(x)
        unput(x, "w5w_fourth_wall")
    end
    put(u, "w5w_fourth_wall", 0, ms)
end)

-- N32 Negating Hand: the unit's landed melee hits (at most one per 2 s) strip one magic buff from
-- the target; magic buffs others put on the unit are taken off, its healing taken is cut (5% per
-- strength, at most 50%) and its hit chance drops (1% per strength, at most 10%).
def("negating_hand", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    local ms = span(d, 120000)
    local st = begin("negating", u, ms)
    st.on_end = function(x)
        unput(x, "w5w_negating")
    end
    F.put3(u, "w5w_negating", -pct(s, 5, 50), -pct(s, 1, 10), nil, ms)
end)

function F.negate(attacker_guid, target)
    local a = find(attacker_guid, target)
    local id = E.SHAPE_ID.w5w_negate_dispel
    if not a or a:IsDead() or target:IsDead() or not id or not GetSpellInfo(id) or not state("negating", key(a)) then
        return
    end
    if not F.hostile_to(a, target) or F.cooling(a, "negate", 2000) then
        return
    end
    a:CastCustomSpell(target, id, true, 1)
end

-- N33 Crystal Thorn: every dispellable harmful aura on the unit (magic, curse, disease, poison) is
-- torn out at once; each one leaves a thorn: a physical bleed of a quarter of the effect's amount per
-- thorn every 3 s for 9 s (never lethal on a player). Once per 8 s.
def("crystal_thorn", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) or F.cooling(u, "thorn", 8000) then
        return
    end
    local id = E.SHAPE_ID.w5w_thorn_cleanse
    if not id or not GetSpellInfo(id) then
        return
    end
    local k = key(u)
    F.thorn[k] = { n = 0, t = now() }
    E.cast(u, "w5w_thorn_cleanse", 10)
    later(u, 1, function(x)
        local th = F.thorn[key(x)]
        F.thorn[key(x)] = nil
        local n = th and th.n or 0
        if n > 0 then
            F.dots_until = math.max(F.dots_until, now() + 12000)
            put(x, "w5w_thorn_bleed", math.max(1, math.floor(amt * 0.25 * n)), 9000)
            tell(x, string.format("Crystal thorns tear out %d harms, and you bleed for each.", n))
        end
    end)
end)

-- N34 Devil Salts: stun, fear and sleep effects on the unit are broken at once (and a player's feign
-- death ends); then it panics, disoriented for 3 s. Once per 10 s. Ward Calm Salts: fear and sleep
-- only, no panic. The drinker and the brewer's side only.
def("devil_salts", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) or F.cooling(u, "salts", 10000) then
        return
    end
    E.cast(u, "w5w_salts_free", 0)
    if is_player(u) and u:HasAura(C.FEIGN_DEATH) then
        u:RemoveAura(C.FEIGN_DEATH)
    end
    later(u, 1, function(x)
        put(x, "w5w_salts_panic", 0, 3000)
        tell(x, "The salts jolt you awake - and into a panic.")
    end)
end, function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) or F.cooling(u, "salts", 10000) then
        return
    end
    E.cast(u, "w5w_salts_calm", 0)
end)

-- N35 Statue Polish: diseases and poisons on the unit are scoured off (and this engine's rot and
-- venom); the first foe that hits it afterwards is dazzled: its hit chance drops (5% per strength, at
-- most 50%) for 4 s.
def("statue_polish", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    E.cast(u, "w5w_polish_cleanse", 10)
    if E.SHAPE_ID.dot_nature then
        u:RemoveAura(E.SHAPE_ID.dot_nature)
    end
    local st = begin("polish", u, span(d, 120000), "w5w_mk_polish")
    st.dazzle = pct(s, 5, 50)
end)

-- N36 Level Upper: units carrying it from one brewer (foes and friends apart) form a network: each
-- gains all stats equal to a share (2% per strength, at most 15%) of the network's summed average
-- stat, refreshed every 3 s, among members within 40 yd. When it ends each member collapses asleep
-- (2 s on a player, 4 s otherwise; not bosses). At most 2 min.
def("level_upper", function(u, s, amt, d, brew)
    if F.trigger(u) then
        return
    end
    local k = key(u)
    local owner = F.owner(u, brew)
    local side = (key(owner) ~= k and F.hostile_to(owner, u)) and "f" or "a"
    local gk = "lvl:" .. tostring(owner:GetGUID()) .. ":" .. side
    local grp = F.groups[gk] or {}
    F.groups[gk] = grp
    grp[k] = u:GetGUID()
    local st = begin("level", u, span(d, 120000))
    st.gk, st.share, st.shown = gk, pct(s, 2, 15) / 100, 0
    st.on_end = function(x, s2, why)
        local g2 = F.groups[s2.gk]
        if g2 then
            g2[key(x)] = nil
            if next(g2) == nil then
                F.groups[s2.gk] = nil
            end
        end
        unput(x, "w5w_level")
        if why == "end" and not F.boss(x) then
            put(x, "w5w_level_sleep", 0, is_player(x) and 2000 or 4000)
            tell(x, "The network goes quiet, and you collapse asleep.")
        end
    end
    F.level_tick(u, st)
    every(u, "level", 3000, F.level_tick)
end)

function F.level_tick(x, st)
    local total = 0
    for mk, g in pairs(F.groups[st.gk] or {}) do
        local m = (mk == key(x)) and x or find(g, x)
        if m and not m:IsDead() and F.near(x, m, 40) and state("level", mk) then
            local sum = 0
            for i = 0, 4 do
                sum = sum + (m:GetStat(i) or 0)
            end
            total = total + sum / 5
        end
    end
    local amount = math.floor(total * st.share)
    if amount >= 1 and math.abs(amount - st.shown) > math.max(1, st.shown * 0.1) then
        st.shown = amount
        put(x, "w5w_level", amount, left(st))
    end
end

-- N37 Mana Channel: every 3 s the mana of the unit and its group members within 30 yd is evened out
-- (the average share of each one's maximum). Players only. Ward Sealed Well: the unit's mana is
-- never pooled or drawn.
def("mana_channel", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) or not is_player(u) then
        return
    end
    begin("channel", u, span(d, 120000), "w5w_mk_channel")
    every(u, "channel", 3000, F.channel_tick)
end, function(u, s, amt, d, brew)
    if F.ally_only(u, brew) then
        begin("well", u, span(d, 300000), "w5w_mk_well")
    end
end)

function F.channel_tick(x)
    local list = {}
    for _, p in ipairs(F.allies(x, 30)) do
        table.insert(list, p)
    end
    table.insert(list, x)
    local members, sum = {}, 0
    for _, p in ipairs(list) do
        if is_player(p) and not p:IsDead() and not state("well", key(p)) and (p:GetMaxPower(C.POWER_MANA) or 0) > 0 then
            table.insert(members, p)
            sum = sum + p:GetPower(C.POWER_MANA) / p:GetMaxPower(C.POWER_MANA)
        end
    end
    if #members < 2 then
        return
    end
    local avg = sum / #members
    for _, p in ipairs(members) do
        p:SetPower(math.floor(p:GetMaxPower(C.POWER_MANA) * avg), C.POWER_MANA)
    end
end

-- N38 Breath Tithe: the unit holds 2 + half the strength stacks of borrowed breath; each stack gives
-- all stats (2 per strength + a fifth of the level). A player passes one stack on by aiming a text
-- emote at an ally (group member or own pet within 10 yd), who gains that stack for the rest of the
-- time. With no stacks left the unit goes grey and weak: damage done and run speed down 20%.
def("breath_tithe", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) then
        return
    end
    local ms = span(d, 300000)
    local st = begin("breath", u, ms)
    st.n, st.per = 2 + math.floor(s / 2), math.floor(s * 2 + u:GetLevel() * 0.2)
    st.on_end = function(x)
        unput(x, "w5w_breath")
        unput(x, "w5w_grey")
    end
    unput(u, "w5w_grey")
    F.breath_show(u, st)
end)

function F.breath_show(x, st)
    if st.n > 0 then
        put(x, "w5w_breath", st.per * st.n, left(st))
        F.show(x, "w5w_breath", st.n)
    else
        unput(x, "w5w_breath")
        F.put3(x, "w5w_grey", -20, -20, nil, left(st))
        tell(x, "Your last breath is given away: you go grey and weak.")
    end
end

function F.breath_pass(p, tg)
    local st = state("breath", key(p))
    if not st or st.n <= 0 then
        return
    end
    local t = find(tg, p)
    if not t or t:IsDead() or not F.near(p, t, 10) then
        return
    end
    local mine = is_creature(t) and F.valid(t:GetOwnerGUID()) and tostring(t:GetOwnerGUID()) == key(p)
    if not mine and not (is_player(t) and p:IsInSameGroupWith(t)) then
        return
    end
    st.n = st.n - 1
    F.breath_show(p, st)
    local ms = left(st)
    if ms < 500 then
        return
    end
    local bst = state("borrowed", key(t))
    local n = (bst and bst.n or 0) + 1
    bst = begin("borrowed", t, ms)
    bst.n = n
    bst.on_end = function(x)
        unput(x, "w5w_borrowed")
    end
    put(t, "w5w_borrowed", st.per * n, ms)
    F.show(t, "w5w_borrowed", n)
    tell(p, "You pass a breath to " .. t:GetName() .. ".")
    tell(t, p:GetName() .. " passes you a borrowed breath.")
end

-- N39 Antithesis: the unit marks its foe (its target, hostile, no boss); when the effect ends (at most
-- 30 s) the health each lost since it began is swapped (gains count as negative losses). Neither is
-- set below 1 health. Death, logout, distance (60 yd) or a lost foe cancel the swap.
def("antithesis", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) or F.boss(u) then
        return
    end
    local t = F.target_of(u)
    if not t or state("antithesis", key(u)) then
        return
    end
    local st = begin("antithesis", u, math.max(2000, math.min(d, 30000)), "w5w_mk_antithesis")
    st.t, st.h0, st.th0 = t:GetGUID(), u:GetHealth(), t:GetHealth()
    st.on_end = function(x, s2, why)
        if why ~= "end" then
            return
        end
        local y = find(s2.t, x)
        if not y or y:IsDead() or x:IsDead() or not F.near(x, y, 60) then
            return
        end
        local lost_x, lost_y = s2.h0 - x:GetHealth(), s2.th0 - y:GetHealth()
        local hx = math.max(1, math.min(x:GetMaxHealth(), s2.h0 - lost_y))
        local hy = math.max(1, math.min(y:GetMaxHealth(), s2.th0 - lost_x))
        x:SetHealth(math.floor(hx))
        y:SetHealth(math.floor(hy))
        tell(x, "Antithesis: your wounds and " .. y:GetName() .. "'s trade places.")
        tell(y, "Antithesis: your wounds and " .. x:GetName() .. "'s trade places.")
    end
    tell(u, "Antithesis binds your wounds to " .. t:GetName() .. "'s.")
end)

-- N40 Property Swap: the unit and a partner (the brewer when near, else the unit's target) trade
-- their health share or their run speed (speed for up to 15 s through speed and slow shapes). Never
-- bosses, never below 1 health; not again within 15 s for either. Ward Fixed Nature: the unit's
-- properties cannot be traded.
def("property_swap", function(u, s, amt, d, brew)
    if F.boss(u) or F.trigger(u) or state("fixed", key(u)) then
        return
    end
    local by = F.applier(u, brew)
    local p = by and find(by, u)
    if not p or p:IsDead() or not F.near(u, p, 30) then
        p = F.target_of(u)
    end
    if not p or F.boss(p) or state("fixed", key(p)) or F.cooling(u, "swap", 15000) or F.cooling(p, "swap", 15000) then
        return
    end
    local pg = p:GetGUID()
    local what = math.random() < 0.5 and "health" or "speed"
    later(u, 1, function(x)
        local y = find(pg, x)
        if not y or y:IsDead() or x:IsDead() then
            return
        end
        if what == "health" then
            local fx, fy = x:GetHealth() / x:GetMaxHealth(), y:GetHealth() / y:GetMaxHealth()
            x:SetHealth(math.max(1, math.floor(x:GetMaxHealth() * fy)))
            y:SetHealth(math.max(1, math.floor(y:GetMaxHealth() * fx)))
        else
            local sx, sy = x:GetSpeed(C.MOVE_RUN) or 1, y:GetSpeed(C.MOVE_RUN) or 1
            local ms = math.max(2000, math.min(d, 15000))
            F.swap_speed(x, sx, sy, ms)
            F.swap_speed(y, sy, sx, ms)
        end
        tell(x, "You trade your " .. what .. " with " .. y:GetName() .. ".")
        tell(y, "You trade your " .. what .. " with " .. x:GetName() .. ".")
    end)
end, function(u, s, amt, d, brew)
    if F.ally_only(u, brew) then
        begin("fixed", u, span(d, 300000), "w5w_mk_fixed")
    end
end)

function F.swap_speed(x, mine, theirs, ms)
    if mine <= 0 or theirs <= 0 then
        return
    end
    local r = theirs / mine
    if r > 1.02 then
        put(x, "w5w_swap_speed", math.min(100, (r - 1) * 100), ms)
    elseif r < 0.98 then
        put(x, "w5w_swap_slow", -math.min(70, (1 - r) * 100), ms)
    end
end

-- N41 Vein Swap: the unit's health share and mana share trade places (units with mana; health never
-- below 5%). Once per 10 s. The drinker and the brewer's side only.
def("vein_swap", function(u, s, amt, d, brew)
    if not F.ally_only(u, brew) or F.boss(u) then
        return
    end
    local mm = u:GetMaxPower(C.POWER_MANA) or 0
    if mm <= 0 or F.cooling(u, "vein", 10000) then
        return
    end
    later(u, 1, function(x)
        local maxm = x:GetMaxPower(C.POWER_MANA) or 0
        if maxm <= 0 or x:IsDead() then
            return
        end
        local hp, mp = x:GetHealth() / x:GetMaxHealth(), x:GetPower(C.POWER_MANA) / maxm
        x:SetHealth(math.max(1, math.floor(x:GetMaxHealth() * math.max(0.05, mp))))
        x:SetPower(math.floor(maxm * hp), C.POWER_MANA)
        tell(x, "Your veins swap: blood for mana and mana for blood.")
    end)
end)

-- The damage rewrite (one hub entry for the whole section) ------------------------------------------

F.DMG_IDS = { "stain", "threshold", "proxy", "bill", "rose", "painsun", "resonance", "simile", "tragic",
    "domino", "story", "hide", "origin", "polish", "blackblood", "negating", "battery" }

function F.on_damage(a, v, amount)
    if not v or not amount then
        return
    end
    if F.routing > 0 then
        return
    end
    if F.emit > 0 then
        -- Non-player emitted hits use the hub; player costs are applied directly before reaching it.
        if amount > 0 and F.cap and (is_player(v) or F.player_owned(v)) then
            local cap = math.min(F.cap, v:GetHealth() - 1)
            if amount > cap then
                return math.max(0, cap)
            end
        end
        return
    end
    if amount <= 0 or not F.any(F.DMG_IDS) then
        return
    end
    local vk = key(v)
    local ak = a and key(a)
    local other = a and ak ~= vk
    local ag = a and a:GetGUID()
    if other and is_player(a) and is_player(v) and not F.pvp_allowed(a, v) then
        return 0
    end
    local out = amount
    -- The victim's side: immunity, blocks and redirects first.
    if state("stain", vk) then
        return 0
    end
    if other and state("stain", ak) then
        later(a, 1, F.unstain)
    end
    local th = state("threshold", vk)
    if th and other and out >= v:GetMaxHealth() * th.frac then
        th.charges = th.charges - 1
        later(v, 1, function(x)
            local s2 = state("threshold", key(x))
            if s2 then
                tell(x, "Your threshold barrier blocks the blow.")
                if s2.charges <= 0 then
                    finish("threshold", key(x), x, "used")
                else
                    F.show(x, "w5w_mk_threshold", s2.charges)
                end
            end
        end)
        return 0
    end
    local px = state("proxy", vk)
    if px and other and age(px.last) >= 1000 then
        local c = F.critter(v)
        if c then
            px.last = now()
            local moved = math.min(out, px.max)
            out = out - moved
            local cg = c:GetGUID()
            later(v, 1, function(x)
                local y = find(cg, x)
                if y and not y:IsDead() then
                    F.hurt(y, y:GetHealth(), x, false, nil, true)
                    tell(x, y:GetName() .. " takes the blow meant for you.")
                end
            end)
        end
    end
    local bl = state("bill", vk)
    if bl and other and out > 0 then
        local b = find(bl.bearer, v)
        if b and not b:IsDead() and F.near(v, b, 30) and not state("paid", key(b)) then
            local pay = math.floor(out * 1.5)
            if is_player(b) or F.player_owned(b) then
                pay = math.min(pay, b:GetHealth() - 1)
            end
            if pay >= 1 and F.route(b, pay, ag, bl.owner) then
                out = math.max(0, out - math.floor(pay / 1.5))
            end
        end
    end
    local ro = state("rose", vk)
    if ro and other and out > 0 then
        local t = find(ro.target, v)
        if t and not t:IsDead() and t:IsInCombat() and F.near(v, t, 40) and not state("sealed", key(t)) then
            local cut = math.floor(out * ro.share)
            if is_player(t) or F.player_owned(t) then
                cut = math.min(cut, math.floor(t:GetMaxHealth() * 0.15), t:GetHealth() - 1)
            end
            if cut >= 1 then
                out = out - cut
                local tg, nolethal = ro.target, is_player(t) or F.player_owned(t)
                later(v, 1, function(x)
                    local y = find(tg, x)
                    if y then
                        F.hurt(y, cut, x, nolethal)
                    end
                end)
            end
        end
    end
    local ps = state("painsun", vk)
    if ps and other and out > 0 then
        local cut = math.floor(out * ps.share)
        out = out - cut
        ps.store = math.min(math.floor(v:GetMaxHealth() * 0.5), ps.store + cut)
        if ps.store >= v:GetMaxHealth() * 0.25 then
            later(v, 1, function(x)
                local s2 = state("painsun", key(x))
                if s2 then
                    F.sun_burst(x, s2, 0)
                end
            end)
        end
    end
    local rs = state("resonance", vk)
    if rs and other and out > 0 then
        local others = {}
        for mk, g in pairs(F.groups[rs.gk] or {}) do
            local m2 = mk ~= vk and state("resonance", mk)
            if m2 and m2.gk == rs.gk then
                local m = find(g, v)
                if m and not m:IsDead() and m:IsInCombat() and F.near(v, m, 30) and not state("closed", mk) then
                    table.insert(others, m)
                end
            end
        end
        if #others > 0 then
            local share = math.floor(out / (#others + 1))
            if share >= 1 then
                for _, m in ipairs(others) do
                    if F.route(m, share, ag, rs.owner) then
                        out = out - share
                    end
                end
            end
        end
    end
    local bk = F.simile_of[vk]
    local sm = bk and state("simile", bk)
    if sm and other and out > 0 and ak ~= bk then
        local b = find(sm.guid, v)
        if b and not b:IsDead() and F.near(v, b, 40) and not state("closed", bk) then
            local cut = math.floor(out * sm.share)
            if cut >= 1 and F.route(b, cut, ag, sm.owner) then
                out = out - cut
            end
        end
    end
    -- Copies: the victim keeps its hit, linked units take a share as well.
    local tp = state("tragic", vk)
    if tp and other and out > 0 and F.act(tp) == 1 then
        local p = find(tp.partner, v)
        if p and not p:IsDead() and F.near(v, p, 40) and not state("closed", key(p)) then
            F.route(p, math.floor(out * tp.share), ag, tp.partner)
        end
    end
    local dm = state("domino", vk)
    if dm and other and out > 0 then
        local G = dm.g
        for mk, g in pairs(G.members) do
            if mk ~= vk and mk ~= ak then
                local m = find(g, v)
                if m and not m:IsDead() and F.near(v, m, 30) then
                    F.route(m, math.floor(out * G.share), ag, G.by)
                end
            end
        end
    end
    -- Observers on the victim.
    local sd = state("story", vk)
    if sd and other and out > 0 and not state("facts", ak) then
        sd.booked = math.min(v:GetMaxHealth(), sd.booked + math.floor(out * sd.share))
    end
    local hd = state("hide", vk)
    if hd and other and out > 0 then
        hd.n = math.min(5, ((age(hd.last) < 4000) and hd.n or 0) + 1)
        hd.last = now()
        local amt2 = math.min(math.floor(v:GetMaxHealth() * 0.3), math.floor(hd.base * hd.n))
        later(v, 1, function(x)
            local s2 = state("hide", key(x))
            if s2 then
                put(x, "w5w_hide", amt2, math.min(4000, left(s2)))
            end
        end)
    end
    local ow = state("origin", vk)
    if ow and other and out > 0 then
        if ow.seen[ak] then
            local h = math.min(ow.max, math.floor(out * ow.share))
            later(v, 1, function(x)
                if state("origin", key(x)) then
                    F.heal(x, h)
                end
            end)
        else
            ow.seen[ak] = true
            later(v, 1, function(x)
                tell(x, "You learn the origin of " .. ((a and a:GetName()) or "your foe") .. ".")
            end)
        end
    end
    local pl = state("polish", vk)
    if pl and other and out > 0 then
        local dz = pl.dazzle
        finish("polish", vk, v, "used")
        later(a, 1, function(x)
            put(x, "w5w_dazzled", -dz, 4000)
            tell(x, "Polished armor dazzles you.")
        end)
    end
    local bb = state("blackblood", vk)
    if bb and other and is_creature(a) and a:GetCreatureType() == C.BEAST then
        local amt3 = bb.amt
        later(v, 1, function(x)
            F.poison(ag, x, amt3)
        end)
    end
    -- The attacker's side: Negating Hand on a landed melee swing.
    if other and state("negating", ak) then
        local sw = F.swings[ak]
        if sw and sw.vk == vk and age(sw.t) < 1500 then
            F.swings[ak] = nil
            later(v, 1, function(x)
                F.negate(ag, x)
            end)
        end
    end
    -- A reflected spell (the caster hits itself) never kills a player while a battery is near.
    if not other and is_player(v) and out >= v:GetHealth() and F.S.battery and next(F.S.battery) and F.battery_near(v) then
        v:SetHealth(1)
        return 0
    end
    if out ~= amount then
        return out
    end
end

-- The heal rewrite: (healer, receiver, effective gain); observers only (nothing is returned).
function F.on_heal(h, r, gain)
    if F.emit > 0 or not r or not gain or gain <= 0 then
        return
    end
    if not F.any({ "love", "tragic" }) then
        return
    end
    local lp = state("love", key(r))
    if lp then
        local p = find(lp.partner, r)
        if p and not p:IsDead() and F.near(r, p, 40) then
            local amount = math.floor(gain * lp.share)
            later(p, 1, function(x)
                if state("love", key(x)) then
                    F.heal(x, amount)
                end
            end)
        end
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

-- Periodic ticks (caster, target): this file's own damage-over-time never kills a player; Sage
-- Adaptation, Abracadabra Triangle and Reverse Triangle scale them.
F.TICK_IDS = { "sage", "triangle", "reverse" }

function F.periodic(caster, target, amount, info)
    if not target or not info or not amount or amount <= 0 then
        return
    end
    local mine = now() < F.dots_until and F.DOT_NAMES[info:GetName()]
    if not mine and not F.any(F.TICK_IDS) then
        return
    end
    local name = info:GetName()
    local tk = key(target)
    local out = amount
    local heal_tick = info:HasAura(8) or info:HasAura(20)
    if not heal_tick then
        local sg = state("sage", tk)
        if sg then
            out = out * F.sage_factor(sg, name)
        end
        local tr = state("triangle", tk)
        if tr then
            out = out * math.max(0, 1 - F.tri_steps(tr, name) * tr.step)
        end
        local rv = state("reverse", tk)
        if rv then
            out = out * math.min(1.6, 1 + F.tri_steps(rv, name) * rv.step)
        end
    end
    out = math.floor(out + 0.5)
    if mine and (is_player(target) or F.player_owned(target)) then
        out = math.min(out, math.max(0, target:GetHealth() - 1))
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

-- Direct spell damage (attacker, target) with its spell: Sage Adaptation.
function F.spell_taken(attacker, target, amount, info)
    if not target or not info or not amount or amount <= 0 or not F.S.sage or next(F.S.sage) == nil then
        return
    end
    local sg = state("sage", key(target))
    if not sg then
        return
    end
    local out = math.floor(amount * F.sage_factor(sg, info:GetName()) + 0.5)
    if out ~= amount then
        return out
    end
end

local function on_spell_taken(_, attacker, target, amount, info)
    return F.guard("spell damage hook", F.spell_taken, attacker, target, amount, info)
end
RegisterPlayerEvent(70, on_spell_taken) -- PLAYER_EVENT_ON_MODIFY_SPELL_DAMAGE_TAKEN
RegisterAllCreatureEvent(11, on_spell_taken) -- ALL_CREATURE_EVENT_ON_MODIFY_SPELL_DAMAGE_TAKEN

-- Melee swings (attacker, target), before the roll: observe only (Negating Hand).
local function on_swing(_, attacker, target)
    if attacker and target and F.S.negating and next(F.S.negating) then
        F.guard("swing hook", function()
            local ak = key(attacker)
            if state("negating", ak) then
                F.swings[ak] = { vk = key(target), t = now() }
            end
        end)
    end
end
RegisterPlayerEvent(69, on_swing) -- PLAYER_EVENT_ON_MODIFY_MELEE_DAMAGE
RegisterAllCreatureEvent(10, on_swing) -- ALL_CREATURE_EVENT_ON_MODIFY_MELEE_DAMAGE

-- Aura apply: control, debuffs and buffs that this section's effects eat, copy, reread or count.
F.AURA_IDS = { "domino", "simile", "sorrow", "tragic", "vessel", "baku", "sage", "triangle", "wind",
    "loophole", "mine", "negating", "blackblood" }

function F.aura_apply(u, aura)
    if F.copying > 0 or not F.any(F.AURA_IDS) then
        return
    end
    local id = aura:GetAuraId()
    if id >= C.MINE_LOW and id <= C.MINE_HIGH then
        return
    end
    local info = GetSpellInfo(id)
    if not info then
        return
    end
    local k = key(u)
    local ck = k .. ":" .. id
    if F.copied[ck] and age(F.copied[ck]) < 1000 then
        return -- an aura this file just copied here
    end
    if not F.foreign(u, aura, id, info) then
        return
    end
    local alchemy = id >= C.SHAPE_LOW and id <= C.SHAPE_HIGH
    local positive = info:IsPositive()
    local kind = (not positive or alchemy) and F.control(info) or nil
    local caster = aura:GetCaster()
    local rem = aura:GetDuration() or 0
    -- Copies between linked units (players' spells only).
    if not alchemy and caster and is_player(caster) then
        local cg = caster:GetGUID()
        local function copy_to(pg)
            later(u, 1, function(x)
                local c2, p2 = find(cg, x), find(pg, x)
                if c2 and p2 and F.near(x, p2, 40) then
                    F.copy_aura(c2, id, p2, rem)
                end
            end)
        end
        if positive then
            local sm = state("simile", k)
            local ally = sm and find(sm.ally, u)
            local bk = F.simile_of[k]
            local bearer = bk and state("simile", bk) and find(F.S.simile[bk].guid, u)
            local pal = ally or bearer
            if pal and is_player(u) and is_player(pal) then
                copy_to(pal:GetGUID())
            end
        else
            local so = state("sorrow", k)
            if so then
                copy_to(so.partner)
            end
        end
    end
    -- Tragic Play, act two: harm on one makes the other sick.
    local tp = not positive and state("tragic", k)
    if tp and F.act(tp) == 2 then
        local pg, amt, ms = tp.partner, tp.amt or 0, math.max(1000, math.min(rem > 0 and rem or 9000, 9000))
        later(u, 1, function(x)
            local p = find(pg, x)
            local pst = p and state("tragic", key(p))
            if pst and F.act(pst) == 2 and F.near(x, p, 40) and not F.cooling(p, "sick", 3000) then
                F.dots_until = math.max(F.dots_until, now() + ms + 4000)
                put(p, "w5w_sickness", math.max(1, math.floor(amt * 0.5)), ms)
                tell(p, "Act two: you sicken with " .. x:GetName() .. ".")
            end
        end)
    end
    -- Domino Link: control on one lands on the others (as this engine's shapes).
    local dm = kind and state("domino", k)
    if dm and kind ~= "snare" and not F.cooling(u, "domino_cc", 6000) then
        local shape_key = ({ stun = "stun", sleep = "stun", poly = "confuse", fear = "fear", charm = "confuse",
            confuse = "confuse", root = "root" })[kind]
        local ms = math.max(500, math.min(rem > 0 and rem or 4000, 4000))
        for mk, g in pairs(dm.g.members) do
            if mk ~= k then
                later(u, 1, function(x)
                    local m = find(g, x)
                    if m and state("domino", mk) and not F.cooling(m, "domino_cc", 6000) then
                        put(m, shape_key, 0, ms)
                    end
                end)
            end
        end
    end
    -- Harm the unit itself deals with.
    if not positive and not alchemy then
        if state("vessel", k) then
            later(u, 1, function(x)
                F.vessel_eat(x, id)
            end)
            return
        end
        local tri = state("triangle", k)
        if tri and tri.nd < 20 and not tri.debuffs[id] then
            tri.debuffs[id] = true
            tri.nd = tri.nd + 1
        end
        local sg = state("sage", k)
        if sg and (sg.hits[info:GetName()] or 0) > 0 and rem > 0 then
            local cut = math.min(0.6, sg.hits[info:GetName()] * sg.step)
            later(u, 1, function(x)
                local a2 = x:GetAura(id)
                local d2 = a2 and a2:GetDuration()
                if d2 and d2 > 0 then
                    a2:SetDuration(math.max(1, math.floor(d2 * (1 - cut))))
                end
            end)
        end
        local bb = state("blackblood", k)
        if bb and caster and (info:HasAura(53) or info:HasAura(64) or info:HasAura(62)) then
            local cg, amt = caster:GetGUID(), bb.amt
            later(u, 1, function(x)
                F.poison(cg, x, amt)
            end)
        end
        if state("mine", k) and caster and (info:HasAura(68) or info:HasAura(1)) then
            local cg = caster:GetGUID()
            later(u, 1, function(x)
                F.mine_blast(x, find(cg, x))
            end)
        end
    end
    if positive and not alchemy and state("negating", k) then
        local m = info:GetDispelMask() or 0
        if math.floor(m / C.MAGIC_DISPEL_BIT) % 2 == 1 then
            later(u, 1, function(x)
                if state("negating", key(x)) and x:HasAura(id) then
                    x:RemoveAura(id)
                    tell(x, "Your negating hand turns the blessing away.")
                end
            end)
        end
    end
    if kind then
        local wd = state("wind", k)
        if wd and (kind == "root" or kind == "snare") then
            local speed = wd.speed
            later(u, 1, function(x)
                if state("wind", key(x)) and x:HasAura(id) then
                    x:RemoveAura(id)
                    put(x, "w5w_wind_speed", speed, 3000)
                end
            end)
            return
        end
        local lh = state("loophole", k)
        if lh and kind ~= "snare" and kind ~= "confuse" and math.random() < lh.chance then
            later(u, 1, function(x)
                F.reread(x, id, kind)
            end)
            return
        end
        if kind ~= "snare" and F.S.baku and next(F.S.baku) then
            F.baku(u, id)
        end
    end
end

local function on_aura_apply(_, unit, aura)
    if unit and aura then
        F.guard("aura apply hook", F.aura_apply, unit, aura)
    end
end
RegisterPlayerEvent(64, on_aura_apply) -- PLAYER_EVENT_ON_AURA_APPLY
RegisterAllCreatureEvent(5, on_aura_apply) -- ALL_CREATURE_EVENT_ON_AURA_APPLY

-- Aura remove: Crystal Thorn counts what its dispel tore out; a broken Pain Sun shield bursts; the
-- immunities' own auras gone end their states at once.
F.BREAKS = { w5w_stain = "stain", w5w_drought = "drought", w5w_fourth_wall = "fourth" }

function F.aura_remove(u, aura, mode)
    local id = aura:GetAuraId()
    local own = id >= C.MINE_LOW and id <= C.MINE_HIGH
    if not own and next(F.thorn) == nil then
        return -- the hook stays cheap server-wide
    end
    local k = key(u)
    local th = F.thorn[k]
    if th and mode == C.REMOVE_DISPEL and age(th.t) < 1000 and (id < C.MINE_LOW or id > C.MINE_HIGH) then
        th.n = th.n + 1
        return
    end
    if id < C.MINE_LOW or id > C.MINE_HIGH then
        return
    end
    if id == E.SHAPE_ID.w5w_painsun and mode == C.REMOVE_DISPEL then
        local ps = state("painsun", k)
        if ps then
            later(u, 1, function(x)
                local s2 = state("painsun", key(x))
                if s2 then
                    F.sun_burst(x, s2, s2.shield)
                end
            end)
        end
        return
    end
    for shape_key, eff in pairs(F.BREAKS) do
        if id == E.SHAPE_ID[shape_key] then
            if state(eff, k) then
                -- Deferred: a recast removes the aura before it lands again.
                later(u, 1, function(x)
                    if state(eff, key(x)) and not x:HasAura(id) then
                        finish(eff, key(x), x, "broken")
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

-- A player's cast: Veiled and Hexproof fizzle single-target spells on their bearer (Spell:Cancel in
-- this hook stops the cast); a stained player who casts washes the stain off.
function F.on_cast(p, spell)
    local id = spell:GetEntry()
    if id >= C.SHAPE_LOW and id <= C.SHAPE_HIGH then
        return
    end
    local pk = key(p)
    if state("stain", pk) then
        later(p, 1, F.unstain)
    end
    if not F.any({ "veiled", "hexproof" }) then
        return
    end
    local ok, t = pcall(function()
        return spell:GetTarget()
    end)
    local ok2, tk = pcall(function()
        return t and tostring(t:GetGUID())
    end)
    if not ok or not ok2 or not tk or tk == pk then
        return
    end
    local vs, hp = state("veiled", tk), state("hexproof", tk)
    if not vs and not hp then
        return
    end
    if not vs then
        local bearer = find(t:GetGUID(), p)
        if not bearer or not F.hostile_to(bearer, p) then
            return
        end
    end
    spell:Cancel()
    tell(p, "Your spell slides off the veil.")
end

RegisterPlayerEvent(5, function(_, player, spell) -- PLAYER_EVENT_ON_SPELL_CAST
    if player and spell and F.any({ "veiled", "hexproof", "stain" }) then
        F.guard("cast hook", F.on_cast, player, spell)
    end
end)

-- Party and raid chat: Fourth Wall silences its bearer there. Always an explicit answer; allowed on
-- any error.
RegisterPlayerEvent(20, function(_, player) -- PLAYER_EVENT_ON_GROUP_CHAT
    if not player or not F.S.fourth or next(F.S.fourth) == nil then
        return true
    end
    local ok, blocked = pcall(function()
        return state("fourth", key(player)) ~= nil
    end)
    if ok and blocked then
        tell(player, "Behind the fourth wall, your party cannot hear you.")
        return false
    end
    return true
end)

-- Text emotes aimed at an ally pass on a breath (Breath Tithe).
RegisterPlayerEvent(24, function(_, player, text_emote, emote_num, guid) -- PLAYER_EVENT_ON_TEXT_EMOTE
    if not player or not F.S.breath or next(F.S.breath) == nil or not F.valid(guid) then
        return
    end
    if state("breath", key(player)) and tostring(guid) ~= key(player) then
        local pg = player:GetGUID()
        later(player, 1, function(x)
            if key(x) == tostring(pg) then
                F.breath_pass(x, guid)
            end
        end)
    end
end)

-- Inspecting a Scrying Mine bearer: the packet is only read (and always allowed); the blast runs from
-- the inspector's next update.
if type(RegisterPacketEvent) == "function" then
    RegisterPacketEvent(C.CMSG_INSPECT, C.PACKET_RECEIVE, function(_, packet, player)
        if not player or not F.S.mine or next(F.S.mine) == nil then
            return true
        end
        F.guard("inspect hook", function()
            local g = packet:ReadGUID()
            if F.valid(g) and state("mine", tostring(g)) and not F.inspect[key(player)] then
                F.inspect[key(player)] = now()
                later(player, 1, function(x)
                    F.inspect[key(x)] = nil
                    local b = find(g, x)
                    if b then
                        F.mine_blast(b, x)
                    end
                end)
            end
        end)
        return true
    end)
end

-- Logout and map change: every state of the player ends now (links break; undo runs while the
-- player is at hand); this block's shapes come off.
function F.strip(p)
    for id = C.MINE_LOW, C.MINE_HIGH do
        if p:HasAura(id) then
            p:RemoveAura(id)
        end
    end
end

function F.leave(p, strip)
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
    F.swings[k], F.thorn[k], F.inspect[k], F.simile_of[k] = nil, nil, nil, nil
    if strip then
        F.strip(p)
    end
end

RegisterPlayerEvent(4, function(_, player) -- PLAYER_EVENT_ON_LOGOUT
    if player then
        F.guard("logout hook", F.leave, player, true)
    end
end)
RegisterPlayerEvent(28, function(_, player) -- PLAYER_EVENT_ON_MAP_CHANGE
    if player then
        F.guard("map change hook", F.leave, player, true)
    end
end)
RegisterPlayerEvent(3, function(_, player) -- PLAYER_EVENT_ON_LOGIN
    if player then
        F.guard("login hook", F.strip, player)
    end
end)

-- Sweep: once a minute, drop what outlived its use (despawned creatures never end their states). A
-- player still online whose watcher was lost gets its undo now.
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
                local s = t[k]
                t[k] = nil
                -- Groups and indexes must not keep the dropped unit.
                if s.gk and F.groups[s.gk] then
                    F.groups[s.gk][k] = nil
                    if next(F.groups[s.gk]) == nil then
                        F.groups[s.gk] = nil
                    end
                end
                if s.g and s.g.members then
                    s.g.members[k] = nil
                end
            end
        end
    end
    for ak, bk in pairs(F.simile_of) do
        if not state("simile", bk) then
            F.simile_of[ak] = nil
        end
    end
    local function drop(tbl, ms, field)
        local old = {}
        for k, e in pairs(tbl) do
            local t = field and e[field] or e
            if type(t) ~= "number" or age(t) > ms then
                table.insert(old, k)
            end
        end
        for _, k in ipairs(old) do
            tbl[k] = nil
        end
    end
    drop(F.swings, 10000, "t")
    drop(F.thorn, 10000, "t")
    drop(F.copied, 10000)
    drop(F.inspect, 10000)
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

-- A Lua reload loses every state: players online now lose this block's shapes too.
F.guard("load strip", function()
    for _, p in ipairs(GetPlayersInWorld() or {}) do
        F.strip(p)
    end
end)

do
    local count = 0
    for _ in pairs(F.added) do
        count = count + 1
    end
    log(string.format("wave 5a (defence, links and wards): %d effects, shapes 858800-858871", count))
end
