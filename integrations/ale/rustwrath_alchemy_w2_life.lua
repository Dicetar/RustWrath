--[[
RustWrath alchemy, wave 2b: catalog section B, "Healing, life and death" (40 effects). ALE Lua, live:
no core rebuild, no restart.

Design: docs/architecture/alchemy-essence-mixing.md. Effects and verdicts:
.scratch/project-b/research/alchemy-effect-catalog.md and feasibility-A-E.md, section B (35 GO and
5 SIMPLIFY rows, all built here; section B has no GO+C row).

What this file adds, through the effect engine's extension API (rustwrath_alchemy_effects.lua):
- one row per effect in RUSTWRATH_ALCHEMY_DATA.effects (ids are stable forever);
- each effect's behaviour (E.define) and its spell shapes (E.shape, fixed ids 858300-858399, this
  file's block: never reuse or renumber one);
- one damage rewrite (E.on_damage) and one heal rewrite (E.on_heal) that carry every damage and
  heal rule of the section;
- its own hooks for what the hubs do not cover, each registered once at load: aura apply/remove
  (the aura ledger), the pre-mitigation spell and periodic damage hooks, the heal-received hook
  (observe only: the raw size of a heal, for overheal), the player cast, can-resurrect, released
  ghost, login and logout hooks.

Facts this file is built on (checked in the BridgeLab source):
- The heal hub runs on PLAYER/ALL_CREATURE ON_HEAL (65/6), which AC calls from Unit::DealHeal
  AFTER the health has changed (Unit.cpp: ModifyHealth, then sScriptMgr->OnHeal). Its arguments
  are always (healer, receiver, effective gain), for direct heals and heal-over-time ticks alike.
  Returning a new gain only changes what is reported, so a heal rewrite here also moves the health
  itself (W.after_heal); see HEAL_HUB_AFTER below. The heal-received hook (71/12), which runs
  before, passes (receiver, healer) for direct heals and (healer, receiver) for ticks; this file
  only reads its amount from it, keyed by both units, so the order does not matter.
- The damage hub runs inside Unit::DealDamage before health drops: a lethal blow can be rewritten.
- Lua DealHeal goes through HealBySpell (both heal hooks fire again) but skips the healing-taken
  modifiers, so a no-healing aura (MOD_HEALING_PCT -100) does not stop this file's own heals; Lua
  DealDamage with no school deals raw damage through Unit::DealDamage (the damage hub fires again).
  Re-entry from this file's own heals and hits is marked by W.emit.
- ALE cannot list a unit's auras or read an aura's amount: the ledger below records timed auras
  from the apply/remove hooks, and every use re-checks with GetAura.
- PLAYER_EVENT_ON_CAN_RESURRECT (59) gates every Player::ResurrectPlayer.
- Hook objects are valid only inside the hook: state keeps GUIDs, timers fetch units again.

Who applied a brew: the engine's brew carries no user. This file wraps E.flask, E.smoke, E.trap and
E.oil once at load so the brew they pass on carries `by` (the user's GUID); a drunk potion or salve
has no `by` and its effects treat the unit itself as the applier. Effects that need the applier:
Second Breath, Turned Rise, Mana Dye, Hunger Tax, Peacock Vines.

Anything that could outlast the session is bounded by the effect's duration and undone at logout:
blocked resurrection (True Death, Stone Wall), a taken ability (Finger Tithe, recorded in the
character table rw_alch2_w2_tithe before it is taken; given back at its end, or at the next login
after a logout, crash or Lua reload),
stripped buffs (Nigredo), changed factions (servants).

Install: copy into the server's lua_scripts with the other alchemy files. It loads after
rustwrath_alchemy_effects.lua and rustwrath_alchemy_data.lua (alphabetical), before the engine's
setup event makes the shapes live.
]]

local E = RUSTWRATH_ALCHEMY_EFFECTS
local DATA = RUSTWRATH_ALCHEMY_DATA

local function log(text)
    PrintInfo("[alchemy w2 life] " .. text)
end

if type(E) ~= "table" or type(E.define) ~= "function" or type(E.shape) ~= "function"
    or type(E.on_damage) ~= "function" or type(E.on_heal) ~= "function" or type(E.cast) ~= "function"
    or type(E.SHAPE_ID) ~= "table" then
    log("not loaded: the effect engine's extension API (rustwrath_alchemy_effects.lua) is missing")
    return
end
if type(DATA) ~= "table" or type(DATA.effects) ~= "table" then
    log("not loaded: RUSTWRATH_ALCHEMY_DATA.effects (rustwrath_alchemy_data.lua) is missing")
    return
end

local cast, pct = E.cast, E.pct

-- Everything this file keeps, in one table, so the file has few top-level locals.
local W = {
    S = {}, -- per-effect state: W.S[effect][guid key] = { gen, t0, ms, guid, ... }
    emit = 0, -- > 0 while this file deals its own damage or heal (re-entry guard)
    raw = {}, -- guid key -> { heal, t }: the raw heal the heal-received hook saw last
    periodic = {}, -- guid key -> time: a damage-over-time tick is on its way to this unit
    ledger = {}, -- guid key -> { [aura id] = time applied }: timed auras on the unit
    fake = {}, -- guid key -> { t, ms }: a creature lying in fake death (hits do nothing)
    died = {}, -- guid key -> time: a player death already handled
    rake = {}, -- dead player's guid key -> { guid, got = { gatherer key -> pieces } }
    tithe_cd = {}, -- guid key -> time of the last Finger Tithe
    purge_cd = {}, -- guid key -> time of the last Blood Purge
    gen_seq = 0, -- every state's generation comes from this one counter, never reset, so a timer
    -- left from an ended state can never match a later one
}

-- The heal hub's hook runs after the heal has landed (see the header). If the engine ever moves
-- it to the heal-received hook, set this to false: rewrites then only return the new amount.
local HEAL_HUB_AFTER = false -- the hub (rustwrath_alchemy_effects.lua) moves health itself now

local TRIGGER = 12999 -- World Invisible Trigger: the anchor of every helper spot (as the engine's areas)
local TEMPSUMMON_TIMED_DESPAWN = 3
local TYPE_CREATURE, TYPE_PLAYER = 3, 4
local STAND_UP, STAND_DEAD = 0, 7
local REMOVE_CANCEL = 2
local POWER_MANA = 0
local SHAPE_LOW, SHAPE_HIGH = 858000, 859999 -- alchemy's own shapes: never stripped or counted

-- Effect rows ------------------------------------------------------------------------------------
-- Texts travel over the addon protocol: no ':' '|' ';' or TAB, and no commas.

local ROWS = {
    { id = "untiring_nourishment", anchor = "life", name = "Untiring Nourishment",
        effect = "Health and mana regenerate in combat as if resting",
        ward = "Restless Foes - enemies near you stop regenerating", harmful = false },
    { id = "fickle_relic", anchor = "light", name = "Fickle Relic",
        effect = "Your heals land on the most wounded unit nearby - friend or foe - with a bonus", harmful = false },
    { id = "equilibrium", anchor = "light", name = "Equilibrium",
        effect = "Your heals also strike the nearest other unit for the same amount",
        ward = "Balanced Scales - damage you take partly heals your nearest ally", harmful = false },
    { id = "deaths_door", anchor = "chaos", name = "Death's Door",
        effect = "At zero health you walk on as a shade - hits may finish you and healing pulls you back",
        ward = "Stone Wall - no one near you can be raised", harmful = false },
    { id = "not_today", anchor = "life", name = "Not Today",
        effect = "At zero health you stay at 1 but each refused death costs a tenth of your max health (cancel to accept)",
        ward = "Inevitable - cheat-death effects on you fail", harmful = false },
    { id = "brink_mending", anchor = "life", name = "Brink Mending",
        effect = "Strong healing while nearly dead - then you faint when it ends", harmful = false },
    { id = "scheherazades_night", anchor = "time", name = "Scheherazade's Night",
        effect = "You cannot die while you act every 2 seconds - stop and every postponed blow lands", harmful = false },
    { id = "three_claimants", anchor = "shadow", name = "Three Claimants",
        effect = "While cursed by three schools no blow can kill you",
        ward = "Contested Ground - three hostile schools on you make every hit harder", harmful = false },
    { id = "koschei_needle", anchor = "shadow", name = "Koschei's Needle",
        effect = "You cannot die while your hidden needle stands nearby - enemies must find and break it",
        ward = "Needle Seeker - hidden needles nearby are marked on your map", harmful = false },
    { id = "phylactery", anchor = "shadow", name = "Phylactery",
        effect = "You come back at your vessel when you die until it is smashed", harmful = false },
    { id = "blood_seal", anchor = "life", name = "Blood Seal",
        effect = "Ignores one death - but being disarmed stuns you", harmful = false },
    { id = "cauldron_of_rebirth", anchor = "life", name = "Cauldron of Rebirth",
        effect = "Rises once after death but flawed - mute or small or weak or misplaced",
        ward = "Turned Rise - on an enemy it rises fighting for the brewer", harmful = false },
    { id = "second_breath", anchor = "shadow", name = "Second Breath",
        effect = "Dying or nearly dead it rises as the brewer's undead servant for a while",
        ward = "Spark Blood - you cannot be enslaved or raised as a servant", harmful = true },
    { id = "grown_again", anchor = "life", name = "Grown Again",
        effect = "Dying in a forest or by your sapling a new body grows 20 yards away",
        ward = "Withering Field - plant creatures near you wither", harmful = false },
    { id = "cartoon_martyr", anchor = "life", name = "Cartoon Martyr",
        effect = "Soaks a share of damage on nearby allies and gets up once after dying", harmful = false },
    { id = "ninth_life", anchor = "life", name = "Ninth Life",
        effect = "The killing blow rebounds on the killer and you get up with a sliver of health", harmful = false },
    { id = "tuonela_rake", anchor = "life", name = "Tuonela Rake",
        effect = "On death your pieces scatter - an ally who gathers all three raises you whole", harmful = false },
    { id = "xolo_guide", anchor = "shadow", name = "Xolo Guide",
        effect = "As a ghost you run fast to your marked body and rise the moment you reach it", harmful = false },
    { id = "true_death", anchor = "shadow", name = "True Death",
        effect = "The marked and those the bearer kills rise only at their corpse - the bearer hits the dying harder",
        ward = "Undying Anchor - you can always be raised", harmful = true },
    { id = "dead_water", anchor = "cold", name = "Dead Water",
        effect = "Wounds seal - damage over time pauses but no healing lands", harmful = false },
    { id = "living_water", anchor = "life", name = "Living Water",
        effect = "A heal multiplied by the paused effects on you", harmful = false },
    { id = "finger_tithe", anchor = "life", name = "Finger Tithe",
        effect = "A huge heal and one pull back from death - paid with an ability until it ends", harmful = false },
    { id = "domovoi_hearth", anchor = "heat", name = "Domovoi's Hearth",
        effect = "Lights a fire - strong regen within 30 yards of it and uneasy weakness farther away", harmful = false },
    { id = "brightness", anchor = "life", name = "Brightness",
        effect = "Regen grows the longer you stay in one area - leaving it burns you",
        ward = "Foreign Body - area effects neither help nor harm you", harmful = false },
    { id = "earth_spirit_favor", anchor = "earth", name = "Earth Spirit's Favor",
        effect = "Fast regen while on foot - not mounted or swimming or in the air", harmful = false },
    { id = "sunbathing_skin", anchor = "light", name = "Sunbathing Skin",
        effect = "Regen and speed by daylight outside dungeons",
        ward = "Moonbloom - the same at night or underground", harmful = false },
    { id = "satiation_store", anchor = "life", name = "Satiation Store",
        effect = "Overhealing is stored and slowly fed back", harmful = false },
    { id = "stored_mercy", anchor = "life", name = "Stored Mercy",
        effect = "Overhealing you give or receive is stored - when full your next hit releases it", harmful = false },
    { id = "mana_dye", anchor = "life", name = "Mana Dye",
        effect = "Heals from your partner are stronger - anyone else's heals hurt a little",
        ward = "Undyed - all healing on you is treated normally", harmful = false },
    { id = "jureve_sleep", anchor = "life", name = "Jureve Sleep",
        effect = "Deep sleep that dissolves debuffs one by one - waking early by damage brings them back", harmful = false },
    { id = "bloodthirst", anchor = "life", name = "Bloodthirst",
        effect = "No healing except by damaging living creatures", harmful = false },
    { id = "rally", anchor = "life", name = "Rally",
        effect = "Strike back within a few seconds to claw back health you lost", harmful = false },
    { id = "blood_purge", anchor = "life", name = "Blood Purge",
        effect = "Health drops to one and healing orbs scatter around", harmful = false },
    { id = "gloom_touched", anchor = "shadow", name = "Gloom-Touched",
        effect = "Gloom shrinks max health - standing still in daylight clears it",
        ward = "Sunny - gloom on you fades and you recover", harmful = true },
    { id = "fungal_rest", anchor = "life", name = "Fungal Rest",
        effect = "Standing still grows a healing ring around you", harmful = false },
    { id = "undead_inversion", anchor = "shadow", name = "Undead Inversion",
        effect = "Healing hurts - shadow and poison heal",
        ward = "Lifeward - your healing cannot be inverted", harmful = true },
    { id = "torment_days", anchor = "shadow", name = "Torment Days",
        effect = "Pulses of pain - each one survived adds lasting power", harmful = false },
    { id = "hunger_tax", anchor = "life", name = "Hunger Tax",
        effect = "Half of every heal is eaten and fed to whoever applied it", harmful = true },
    { id = "peacock_vines", anchor = "life", name = "Peacock Vines",
        effect = "Vines drain mana and bloom flowers the brewer can eat to heal", harmful = true },
    { id = "nigredo", anchor = "decay", name = "Nigredo",
        effect = "Every buff is stripped and you are weak for a while - then they return with power", harmful = false },
}

W.added = {}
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
            W.added[r.id] = true
        end
    end
end

local function def(id, apply, ward)
    if W.added[id] then
        E.define(id, apply, ward)
    end
end

-- Shapes: 858300-858399 ---------------------------------------------------------------------------
-- Markers are dummy auras (4) that show the state on the unit. The others carry an amount: the
-- shape is cast by the unit on itself with E.cast(unit, key, amount, ms).

local function shape(id, key, name, icon, aura, extra)
    local s = { id = id, key = key, aura = aura or 4, display = { name, icon } }
    for k, v in pairs(extra or {}) do
        s[k] = v
    end
    E.shape(s)
end

shape(858300, "w2l_untiring_regen", "Untiring Nourishment", "Spell_Nature_Rejuvenation", 116)
shape(858301, "w2l_untiring_mana", "Untiring Nourishment", "Spell_Nature_ManaRegenTotem", 134)
shape(858302, "w2l_restless", "Restless", "Spell_Shadow_UnholyFrenzy", 88)
shape(858303, "w2l_fickle", "Fickle Relic", "Spell_Holy_Renew")
shape(858304, "w2l_equilibrium", "Equilibrium", "Spell_Holy_SealOfWisdom")
shape(858305, "w2l_balanced", "Balanced Scales", "Spell_Holy_SealOfWisdom")
shape(858306, "w2l_door", "Death's Door", "Spell_Shadow_DeathPact")
shape(858307, "w2l_shade", "Shade", "Spell_Shadow_Twilight")
shape(858308, "w2l_stonewall", "Stone Wall", "Spell_Nature_StoneClawTotem")
shape(858309, "w2l_not_today", "Not Today", "Spell_Holy_GuardianSpirit")
shape(858310, "w2l_not_today_cut", "Refused Death", "Spell_Shadow_LifeDrain02", 133)
shape(858311, "w2l_inevitable", "Inevitable", "Spell_Shadow_DeathScream")
shape(858312, "w2l_brink", "Brink Mending", "Spell_Holy_LayOnHands")
shape(858313, "w2l_faint", "Faint", "Spell_Nature_Sleep", 12, { set = { Mechanic = "12" } })
shape(858314, "w2l_schehe", "Scheherazade's Night", "INV_Misc_Book_09")
shape(858315, "w2l_claimants", "Three Claimants", "Spell_Shadow_CurseOfTounges")
shape(858316, "w2l_contested", "Contested Ground", "Spell_Shadow_CurseOfTounges")
shape(858317, "w2l_koschei", "Koschei's Needle", "INV_Misc_Bone_HumanSkull_01")
shape(858318, "w2l_seeker", "Needle Seeker", "Ability_Hunter_SniperShot")
shape(858319, "w2l_phylactery", "Phylactery", "INV_Misc_Gem_Pearl_04")
shape(858320, "w2l_seal", "Blood Seal", "Spell_Shadow_LifeDrain")
shape(858321, "w2l_seal_stun", "Severed Seal", "Spell_Frost_Stun", 12, { set = { Mechanic = "12" } })
shape(858322, "w2l_cauldron", "Cauldron of Rebirth", "INV_Misc_Cauldron_Nature")
shape(858323, "w2l_turned", "Turned", "Spell_Shadow_RaiseDead")
shape(858324, "w2l_flaw_mute", "Mute Rebirth", "Spell_Holy_Silence", 27)
shape(858325, "w2l_flaw_small", "Shrunken Rebirth", "Spell_Nature_Strength", 61)
shape(858326, "w2l_flaw_weak", "Weak Rebirth", "Spell_Shadow_CurseOfMannoroth", 79, { misc = 127 })
shape(858327, "w2l_fake_dead", "Fallen", "Spell_Shadow_DeathCoil", 12, { set = { Mechanic = "12" } })
shape(858328, "w2l_breath", "Second Breath", "Spell_Shadow_AnimateDead")
shape(858329, "w2l_thrall", "Enthralled", "Spell_Shadow_ShadowWordDominate")
shape(858330, "w2l_sting", "Hungry Sting", "Spell_Shadow_AbominationExplosion", 3,
    { from = E.CLONE.dot, school = 32 })
shape(858331, "w2l_spark_blood", "Spark Blood", "Spell_Holy_SearingLight")
shape(858332, "w2l_grown", "Grown Again", "Spell_Nature_ResistNature")
shape(858333, "w2l_withering", "Withering Field", "Spell_Nature_Drowsy")
shape(858334, "w2l_martyr", "Cartoon Martyr", "Spell_Holy_SealOfSacrifice")
shape(858335, "w2l_ninth", "Ninth Life", "Ability_Druid_Mangle")
shape(858336, "w2l_ninth_down", "Knocked Down", "Spell_Frost_Stun", 12, { set = { Mechanic = "12" } })
shape(858337, "w2l_rake", "Tuonela Rake", "INV_Misc_Bone_01")
shape(858338, "w2l_xolo", "Xolo Guide", "Ability_Mount_WhiteDireWolf")
-- Applied with AddAura on a ghost (E.cast refuses dead units), so the amount is in the row; the
-- dead-target attribute lets the aura land on a dead player.
shape(858339, "w2l_ghost_run", "Xolo's Lead", "Ability_Mount_WhiteDireWolf", 31,
    { set = { EffectBasePoints_1 = "100", EffectDieSides_1 = "0", AttributesEx2 = "(`AttributesEx2` | 1)" } })
shape(858340, "w2l_true_death", "True Death", "Spell_Shadow_DeathAndDecay")
shape(858341, "w2l_anchor", "Undying Anchor", "Spell_Holy_Resurrection")
shape(858342, "w2l_seal_noheal", "Dead Water", "Spell_Frost_SummonWaterElemental", 118)
shape(858343, "w2l_tithe", "Finger Tithe", "INV_Jewelry_Ring_03")
shape(858344, "w2l_hearth", "Domovoi's Hearth", "Spell_Fire_Fire")
shape(858345, "w2l_uneasy", "Uneasy", "Spell_Shadow_Possession", 79, { misc = 127 })
shape(858346, "w2l_brightness", "Brightness", "Spell_Holy_SurgeOfLight", 4, { set = { CumulativeAura = "10" } })
shape(858347, "w2l_foreign", "Foreign Body", "Spell_Arcane_Blink")
shape(858348, "w2l_earth", "Earth Spirit's Favor", "Spell_Nature_EarthBindTotem")
shape(858349, "w2l_sun", "Sunbathing Skin", "Spell_Holy_HolySmite")
shape(858350, "w2l_moon", "Moonbloom", "Spell_Nature_Starfall")
shape(858351, "w2l_sun_speed", "Sunlit Stride", "Ability_Rogue_Sprint", 31)
shape(858352, "w2l_satiation", "Satiation Store", "INV_Misc_Food_15")
shape(858353, "w2l_mercy", "Stored Mercy", "Spell_Holy_SealOfMercy")
shape(858354, "w2l_dye", "Mana Dye", "INV_Misc_Dye_01")
shape(858355, "w2l_undyed", "Undyed", "Spell_Holy_Purify")
shape(858356, "w2l_sleep", "Jureve Sleep", "Spell_Nature_Sleep", 12, { set = { Mechanic = "10" } })
shape(858357, "w2l_thirst_noheal", "Bloodthirst", "Spell_Shadow_LifeDrain02", 118)
shape(858358, "w2l_rally", "Rally", "Ability_Warrior_RallyingCry")
shape(858359, "w2l_gloom_hp", "Gloom-Touched", "Spell_Shadow_GatherShadows", 133)
shape(858360, "w2l_sunny", "Sunny", "Spell_Holy_SurgeOfLight")
shape(858361, "w2l_fungal", "Fungal Rest", "INV_Mushroom_11")
shape(858362, "w2l_inversion", "Undead Inversion", "Spell_Shadow_RaiseDead")
shape(858363, "w2l_lifeward", "Lifeward", "Spell_Holy_Renew")
shape(858364, "w2l_torment", "Torment Days", "Spell_Shadow_ShadowWordPain")
shape(858365, "w2l_torment_power", "Tormented Strength", "Spell_Shadow_UnholyStrength", 79, { misc = 127 })
shape(858366, "w2l_hunger_tax", "Hunger Tax", "Spell_Shadow_LifeDrain")
shape(858367, "w2l_vines", "Peacock Vines", "Spell_Nature_StrangleVines")
shape(858368, "w2l_nigredo_weak", "Nigredo", "Spell_Shadow_AbominationExplosion", 79, { misc = 127 })
shape(858369, "w2l_nigredo_power", "Albedo", "Spell_Holy_PowerInfusion", 79, { misc = 127 })
shape(858370, "w2l_nigredo_heal", "Albedo", "Spell_Holy_PowerInfusion", 136)

-- Markers whose cancel (right-click) ends their helpful effect early. Not Today's cancel is
-- "accepting". Finger Tithe and Torment Days are left out: cancelling would dodge their price.
W.cancel = {
    [858303] = "fickle", [858304] = "equilibrium", [858305] = "balanced", [858306] = "door",
    [858309] = "not_today", [858312] = "brink", [858314] = "schehe", [858315] = "claimants",
    [858317] = "koschei", [858319] = "phylactery", [858320] = "seal", [858322] = "cauldron",
    [858332] = "grown", [858334] = "martyr", [858335] = "ninth", [858337] = "rake", [858338] = "xolo",
    [858344] = "hearth", [858346] = "brightness", [858348] = "earth", [858349] = "sun",
    [858350] = "moon", [858352] = "satiation", [858353] = "mercy", [858358] = "rally",
    [858361] = "fungal",
}

-- Visuals for helper spots (type 5 decorations and the cooking campfire), checked at load.
W.GO = {
    campfire = 29784, -- Basic Campfire
    greenery = 2109, -- Fragrant Flowers
    needle = 180425, -- SkullCandle01
    vessel = 181114, -- The Phylactery of Kel'Thuzad (a decoration)
    bones = 177604, -- Pile of Bones
    orb = 19538, -- Small Wisp
    mushrooms = 173174, -- Dark Earth Fungus and Mushrooms
    flower = 181103, -- Flower
}
do
    local ids, found = {}, {}
    for _, e in pairs(W.GO) do
        table.insert(ids, e)
    end
    local q = WorldDBQuery("SELECT entry FROM gameobject_template WHERE entry IN (" .. table.concat(ids, ",") .. ")")
    if q then
        repeat
            found[q:GetUInt32(0)] = true
        until not q:NextRow()
    end
    for name, e in pairs(W.GO) do
        if not found[e] then
            W.GO[name] = nil
            log("gameobject " .. e .. " (" .. name .. ") is missing: that spot is invisible")
        end
    end
end

-- Forest zones for Grown Again (zone ids, 3.3.5 AreaTable).
W.FOREST = {
    [10] = true, [12] = true, [33] = true, [85] = true, [141] = true, [148] = true, [331] = true,
    [357] = true, [361] = true, [394] = true, [490] = true, [493] = true, [3430] = true, [3519] = true,
    [3524] = true, [3525] = true, [3711] = true,
}

-- Spells Finger Tithe never takes (basic actions present in every spell book).
W.TITHE_SKIP = {
    [6603] = true, [75] = true, [5019] = true, [3018] = true, [2764] = true, [2567] = true, [7266] = true,
    [7267] = true, [2479] = true, [8386] = true, [21651] = true, [21652] = true, [22027] = true,
    [22810] = true, [45927] = true, [61437] = true, [6233] = true, [6246] = true, [6247] = true,
    [6477] = true, [6478] = true, [7355] = true, [1843] = true, [3365] = true, [8690] = true,
    [818] = true, [2383] = true, [2580] = true,
}

-- Plant creature names for Withering Field.
W.PLANT_WORDS = { "treant", "lasher", "sapling", "vine", "thorn", "bloom", "plant", "flower", "spore",
    "shroom", "mushroom", "creeper", "bramble", "briar" }

-- Helpers -----------------------------------------------------------------------------------------

local function key(u)
    return tostring(u:GetGUID())
end

local function age(t)
    return GetTimeDiff(t)
end

-- An active state of an effect on a unit (by guid key), or nil.
local function state(eff, k)
    local t = W.S[eff]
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
    local t = W.S[eff]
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

-- Starts (or refreshes) a state for `ms`; the marker aura shows it. Returns the state and whether
-- it was already running (a refresh keeps its fields).
local function begin(eff, u, ms, marker, amount)
    W.S[eff] = W.S[eff] or {}
    local k = key(u)
    local old = W.S[eff][k]
    local running = old and age(old.t0) < old.ms
    local s = running and old or {}
    W.gen_seq = W.gen_seq + 1
    s.gen = W.gen_seq
    s.t0, s.ms, s.guid, s.marker = GetCurrTime(), ms, u:GetGUID(), marker
    W.S[eff][k] = s
    if marker then
        cast(u, marker, amount or 0, ms)
    end
    local gen = s.gen
    u:RegisterEvent(function(_, _, _, obj)
        local cur = W.S[eff] and W.S[eff][k]
        if cur and cur.gen == gen then
            finish(eff, k, obj, "end")
        end
    end, math.max(1, ms), 1)
    return s, running
end

-- Runs fn(unit, state) every `period` ms while the state lasts; fn returning false stops it.
local function every(u, eff, period, fn)
    local k = key(u)
    local s = W.S[eff] and W.S[eff][k]
    if not s then
        return
    end
    local gen = s.gen
    u:RegisterEvent(function(id, _, _, obj)
        local cur = W.S[eff] and W.S[eff][k]
        if not cur or cur.gen ~= gen or age(cur.t0) >= cur.ms then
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

local function is_player(u)
    return u:GetTypeId() == TYPE_PLAYER
end

local function is_creature(u)
    return u:GetTypeId() == TYPE_CREATURE
end

local function is_boss(u)
    return is_creature(u) and (u:IsWorldBoss() or u:IsDungeonBoss())
end

-- Not undead, mechanical, elemental, totem or gas cloud.
local function is_living(u)
    if not is_creature(u) then
        return true
    end
    local t = u:GetCreatureType()
    return t ~= 4 and t ~= 6 and t ~= 9 and t ~= 11 and t ~= 13
end

local function daylight()
    local h = os.date("*t").hour
    return h >= 6 and h < 20
end

local function in_dungeon(u)
    local map = u:GetMap()
    return map and map:IsDungeon() or false
end

-- Ground height at x, y near the unit's own height.
local function ground(u, x, y)
    local map = u:GetMap()
    local z = map and map:GetHeight(x, y, u:GetPhaseMask())
    if z and math.abs(z - u:GetZ()) < 10 then
        return z + 0.1
    end
    return u:GetZ()
end

local function offset(u, rmin, rmax)
    local a = math.random() * 2 * math.pi
    local r = rmin + math.random() * (rmax - rmin)
    local x, y = u:GetX() + r * math.cos(a), u:GetY() + r * math.sin(a)
    return x, y, ground(u, x, y)
end

-- The applier recorded on the brew (see the header), unless it is the unit itself.
local function applier(u, brew)
    local by = brew and brew.by
    if by and tostring(by) ~= key(u) then
        return by
    end
end

-- Units around `u`: "friend", "foe" or "all"; alive, no helper anchors, not `u`.
local function around(u, range, which)
    local out = {}
    local function add(list)
        for _, v in ipairs(list or {}) do
            if v:GetEntry() ~= TRIGGER and not v:IsDead() then
                table.insert(out, v)
            end
        end
    end
    if which ~= "foe" then
        add(u:GetFriendlyUnitsInRange(range))
    end
    if which ~= "friend" then
        add(u:GetUnfriendlyUnitsInRange(range))
    end
    return out
end

local function nearest(u, list, skip)
    local best, dist
    for _, v in ipairs(list) do
        if not (skip and skip[key(v)]) then
            local d = u:GetDistance(v)
            if not dist or d < dist then
                best, dist = v, d
            end
        end
    end
    return best
end

local function heal_spell()
    local id = E.SHAPE_ID.heal
    if id and GetSpellInfo(id) then
        return id
    end
    return 2050 -- Lesser Heal: only names the heal in the combat log
end

-- Heals through HealBySpell. `emitted` marks it as this file's own transfer, which the heal
-- rewrites leave alone (no loops); a plain heal is treated like any other.
local function heal(src, dst, amount, emitted)
    amount = math.floor(amount or 0)
    if amount <= 0 or not src or not dst or dst:IsDead() then
        return
    end
    if emitted then
        W.emit = W.emit + 1
    end
    local ok, err = pcall(src.DealHeal, src, dst, heal_spell(), amount)
    if emitted then
        W.emit = W.emit - 1
    end
    if not ok then
        log("heal failed: " .. tostring(err))
    end
end

-- Raw damage (no school: skips armor, absorbs and resistances), always marked as this file's own.
local function hurt(src, dst, amount)
    amount = math.floor(amount or 0)
    if amount <= 0 or not src or not dst or dst:IsDead() then
        return
    end
    W.emit = W.emit + 1
    local ok, err = pcall(src.DealDamage, src, dst, amount)
    W.emit = W.emit - 1
    if not ok then
        log("damage failed: " .. tostring(err))
    end
end

-- Moves health after the post-application heal hook so the heal lands as `new` instead of `gain`.
local function after_heal(receiver, gain, new)
    if not HEAL_HUB_AFTER or new == gain then
        return
    end
    local h = receiver:GetHealth() - gain + new
    receiver:SetHealth(math.floor(math.max(1, math.min(receiver:GetMaxHealth(), h))))
end
W.after_heal = after_heal

local function foreign(u)
    return state("foreign", key(u)) ~= nil
end

-- Healing that this file's regeneration effects give: nothing while a no-healing state holds.
local function regen(u, amount)
    local k = key(u)
    if foreign(u) or state("seal_water", k) or state("thirst", k) then
        return
    end
    if u:GetHealth() < u:GetMaxHealth() then
        heal(u, u, amount, false)
    end
end

-- A helper spot: an invisible anchor creature (the unit's faction, gone after `ms`) with an
-- optional visual object it owns (removed with it). `tick(anchor)` runs every `period` ms; it
-- returning false stops it. Returns the anchor's GUID.
local function place(near, x, y, z, ms, go, tick, period)
    local t = near:SpawnCreature(TRIGGER, x, y, z, near:GetO(), TEMPSUMMON_TIMED_DESPAWN, ms)
    if not t then
        return nil
    end
    t:SetFaction(near:GetFaction())
    if go then
        t:SummonGameObject(go, x, y, z, near:GetO(), math.ceil(ms / 1000) + 1)
    end
    if tick then
        period = period or 1000
        t:RegisterEvent(function(id, _, _, obj)
            local ok, r = pcall(tick, obj)
            if not ok then
                log("helper spot failed: " .. tostring(r))
                obj:RemoveEventById(id)
            elseif r == false then
                obj:RemoveEventById(id)
            end
        end, period, math.floor(ms / period) + 1)
    end
    return t:GetGUID()
end

local function unplace(guid, near)
    local t = find(guid, near)
    if t and t.DespawnOrUnsummon then
        t:DespawnOrUnsummon(0)
    end
end

local function tell(u, text)
    if u and is_player(u) then
        u:SendBroadcastMessage("|cffb07cff[Alchemy]|r " .. text)
    end
end

-- A spot that the owner's enemies break by standing within 3 yd of it for 2 s.
local function breakable(label)
    local near_for = 0
    return function(t)
        local foes = {}
        for _, v in ipairs(t:GetUnfriendlyUnitsInRange(3) or {}) do
            if v:GetEntry() ~= TRIGGER and not v:IsDead() then
                table.insert(foes, v)
            end
        end
        if #foes == 0 then
            near_for = 0
            return
        end
        near_for = near_for + 1
        if near_for >= 2 then
            for _, v in ipairs(foes) do
                tell(v, "You break the " .. label .. ".")
            end
            t:DespawnOrUnsummon(0)
            return false
        end
    end
end

-- The aura ledger ------------------------------------------------------------------------------------

local function ledger_add(u, aura)
    local md = aura:GetMaxDuration()
    if not md or md <= 0 then
        return -- passive and permanent auras are left out
    end
    local k = key(u)
    local l = W.ledger[k]
    if not l then
        l = { n = 0 }
        W.ledger[k] = l
    end
    local id = aura:GetAuraId()
    if not l[id] then
        if l.n >= 48 then
            return
        end
        l.n = l.n + 1
    end
    l[id] = GetCurrTime()
end

local function ledger_remove(u, aura)
    local k = key(u)
    local l = W.ledger[k]
    local id = aura:GetAuraId()
    if l and l[id] then
        l[id] = nil
        l.n = l.n - 1
        if l.n <= 0 then
            W.ledger[k] = nil
        end
    end
end

-- The unit's ledgered auras that are still on it and pass want(info, aura): { id, aura, info }.
local function auras_of(u, want)
    local out = {}
    local l = W.ledger[key(u)]
    if not l then
        return out
    end
    for id in pairs(l) do
        if id ~= "n" then
            local aura = u:GetAura(id)
            if not aura then
                l[id] = nil
                l.n = l.n - 1
            elseif id < SHAPE_LOW or id > SHAPE_HIGH then
                local info = GetSpellInfo(id)
                if info and want(info, aura) then
                    table.insert(out, { id = id, aura = aura, info = info })
                end
            end
        end
    end
    return out
end

local function harmful_periodic(info)
    return not info:IsPositive() and (info:HasAura(3) or info:HasAura(89) or info:HasAura(53))
end

-- How many spell schools the unit's hostile auras come from.
local function hostile_schools(u)
    local bits = {}
    for _, a in ipairs(auras_of(u, function(info) return not info:IsPositive() end)) do
        local mask = a.info:GetSchoolMask()
        for i = 0, 6 do
            if math.floor(mask / 2 ^ i) % 2 == 1 then
                bits[i] = true
            end
        end
    end
    local n = 0
    for _ in pairs(bits) do
        n = n + 1
    end
    return n
end

-- Shared pieces of the death effects ------------------------------------------------------------------

-- Creatures fake their death: they lie down stunned and take no damage for `ms`, then rise(unit).
local function fake_death(v, ms, rise)
    local k = key(v)
    W.fake[k] = { t = GetCurrTime(), ms = ms }
    later(v, 1, function(c)
        cast(c, "w2l_fake_dead", 0, ms)
        c:SetStandState(STAND_DEAD)
    end)
    later(v, ms, function(c)
        W.fake[k] = nil
        if c:IsDead() then
            return
        end
        c:SetStandState(STAND_UP)
        rise(c)
    end)
    return math.max(0, v:GetHealth() - 1)
end

local function faking(k)
    local f = W.fake[k]
    if f and age(f.t) < f.ms then
        return true
    end
    W.fake[k] = nil
end

-- Whether this file's resurrection gate refuses the player now (the can-resurrect hook below
-- asks the same): True Death away from the own corpse, or a Stone Wall within 20 yd.
local function rise_blocked(p)
    local k = key(p)
    if state("anchor", k) then
        return false
    end
    if state("true_dead", k) then
        local corpse = p:GetCorpse()
        if not corpse or p:GetDistance(corpse) > 40 then
            return true
        end
    end
    if W.S.stonewall and not foreign(p) then
        for sk, sw in pairs(W.S.stonewall) do
            if age(sw.t0) < sw.ms and sk ~= k then
                local b = find(sw.guid, p)
                if b and b:GetMapId() == p:GetMapId() and p:GetDistance(b) <= 20 then
                    return true
                end
            end
        end
    end
    return false
end

-- Raises a dead player at `frac` (0-1) of its health. ALE's ResurrectPlayer hands its number to
-- Player::ResurrectPlayer, which takes a fraction, and turns the corpse to bones even when the
-- resurrection is refused, so this file asks its own gate first (a refused player keeps its
-- corpse for the run back).
local function revive(p, frac)
    if not p:IsDead() or rise_blocked(p) then
        return false
    end
    p:ResurrectPlayer(frac, false)
    return not p:IsDead()
end

-- A dead player rises `ms` later (if still dead and allowed), then after(player).
local function rise_later(p, ms, frac, after)
    later(p, ms, function(x)
        if revive(x, frac) and after then
            after(x)
        end
    end)
end

-- Rebirth's flaw: mute, smaller, weaker or a random nearby spot.
local function flaw(x, ms)
    local r = math.random(1, 4)
    if r == 1 then
        cast(x, "w2l_flaw_mute", 0, ms)
        tell(x, "You come back mute.")
    elseif r == 2 then
        cast(x, "w2l_flaw_small", -30, ms)
        tell(x, "You come back small.")
    elseif r == 3 then
        cast(x, "w2l_flaw_weak", -25, ms)
        tell(x, "You come back weak.")
    else
        local px, py, pz = offset(x, 10, 20)
        x:NearTeleport(px, py, pz, x:GetO())
        tell(x, "You come back somewhere else.")
    end
end

-- A creature fighting for `by` for `ms`; it dies when its time is up (it was dying already).
local function servant(c, by, ms)
    local master = find(by, c)
    if not master or master:IsDead() or not is_creature(c) or is_boss(c) then
        return false
    end
    local st, running = begin("servant", c, ms, "w2l_turned")
    st.by = by
    if not running then
        st.faction = c:GetFaction() -- Unit:RestoreFaction is not registered in this ALE
    end
    st.lent = master:GetFaction()
    c:SetFaction(st.lent)
    c:ClearThreatList()
    c:AttackStop()
    c:MoveFollow(master, 2, math.pi)
    st.on_end = function(x, s2)
        if x:IsDead() then
            return
        end
        -- Only while it still has the faction lent here: if another script (a thrall in
        -- rustwrath_alchemy_w3_control.lua) has put its own original back meanwhile, that one stays.
        -- A dead creature respawns with the faction it died with.
        if x:GetFaction() == s2.lent then
            x:SetFaction(s2.faction)
        end
        local m = find(s2.by, x)
        if m and not m:IsDead() then
            m:Kill(x)
        else
            x:Kill(x)
        end
    end
    every(c, "servant", 1000, function(x, s2)
        local m = find(s2.by, x)
        if not m or m:IsDead() then
            finish("servant", key(x), x, "master gone")
            return false
        end
        local foe = m:GetVictim()
        if foe and not foe:IsDead() and key(foe) ~= key(x) then
            x:AttackStart(foe)
        elseif not x:GetVictim() then
            x:MoveFollow(m, 2, math.pi)
        end
    end)
    return true
end

-- Behaviours ------------------------------------------------------------------------------------------
-- (unit, strength, amount, ms, brew): `amount` is one hit or tick at the unit's level.

-- B1 Untiring Nourishment: in-combat regeneration (MOD_REGEN_DURING_COMBAT 116) and mana regen
-- that casting does not interrupt (134). Ward Restless Foes: enemies within 20 yd lose their
-- health regeneration (MOD_HEALTH_REGEN_PERCENT -100; creatures also stop regenerating).
def("untiring_nourishment", function(u, s, amt, d)
    cast(u, "w2l_untiring_regen", pct(s, 20, 100), d)
    cast(u, "w2l_untiring_mana", pct(s, 20, 100), d)
end, function(u, s, amt, d)
    for _, v in ipairs(around(u, 20, "foe")) do
        if not foreign(v) then
            cast(v, "w2l_restless", -100, d)
            if is_creature(v) and v:IsRegeneratingHealth() then
                v:SetRegeneratingHealth(false)
                later(v, d, function(c) c:SetRegeneratingHealth(true) end)
            end
        end
    end
end)

-- B2 Fickle Relic: heals the bearer casts land on the most wounded unit within 30 yd (heal hub).
def("fickle_relic", function(u, s, amt, d)
    local st = begin("fickle", u, d, "w2l_fickle")
    st.bonus = pct(s, 6, 60) / 100
end)

-- B3 Equilibrium: each heal the bearer casts also hits the nearest other unit (heal hub). Ward
-- Balanced Scales: a share of damage taken heals the nearest ally (damage hub).
def("equilibrium", function(u, s, amt, d)
    begin("equilibrium", u, d, "w2l_equilibrium")
end, function(u, s, amt, d)
    local st = begin("balanced", u, d, "w2l_balanced")
    st.share = pct(s, 5, 50) / 100
end)

-- B4 Death's Door: the first killing blow leaves a shade at 1 health; while a shade, each
-- further killing blow kills only on a roll, and healing worth 35% of max health ends the shade
-- (damage and heal hubs). Ward Stone Wall: no player within 20 yd of the unit can be raised
-- (can-resurrect hook) while it lasts.
def("deaths_door", function(u, s, amt, d)
    local st = begin("door", u, d, "w2l_door")
    st.kill_chance = math.max(0.15, 0.6 - s * 0.05)
    st.on_end = function(x)
        x:RemoveAura(E.SHAPE_ID.w2l_shade or 0)
    end
end, function(u, s, amt, d)
    begin("stonewall", u, d, "w2l_stonewall")
end)

-- B5 Not Today: every killing blow leaves 1 health and takes a tenth of max health
-- (MOD_INCREASE_HEALTH_PERCENT) until the effect ends; cancelling the aura accepts death (the
-- refusals stop). Ward Inevitable: this file's cheat-death effects fail on the unit.
def("not_today", function(u, s, amt, d)
    local st = begin("not_today", u, d, "w2l_not_today")
    st.refused = st.refused or 0
    st.on_end = function(x)
        x:RemoveAura(E.SHAPE_ID.w2l_not_today_cut or 0)
    end
end, function(u, s, amt, d)
    begin("inevitable", u, d, "w2l_inevitable")
end)

-- B6 Brink Mending: every second below 25% health, a strong heal; when it ends, a 2.5 s faint.
def("brink_mending", function(u, s, amt, d)
    local st = begin("brink", u, d, "w2l_brink")
    st.amt = amt
    st.on_end = function(x, _, why)
        if why ~= "logout" and not x:IsDead() then
            cast(x, "w2l_faint", 0, 2500)
        end
    end
    every(u, "brink", 1000, function(x, s2)
        if not x:IsDead() and x:GetHealthPct() < 25 then
            heal(x, x, s2.amt * 1.5, false)
        end
    end)
end)

-- B7 Scheherazade's Night: killing blows are banked while the unit acted (cast, or dealt damage
-- that was not a periodic tick) in the last 2 s; once it stops acting, or the effect ends, every
-- banked blow lands at once.
local function schehe_pay(x, st)
    if st.bank <= 0 then
        return
    end
    local amount = st.bank
    st.bank = 0
    st.paying = true
    local src = find(st.from, x)
    if not src or src:IsDead() then
        src = x
    end
    tell(x, "Your stories run out: every postponed blow lands.")
    hurt(src, x, amount)
    st.paying = false
end

def("scheherazades_night", function(u, s, amt, d)
    local st = begin("schehe", u, d, "w2l_schehe")
    st.last = st.last or GetCurrTime()
    st.bank = st.bank or 0
    st.on_end = function(x, s2, why)
        if why ~= "logout" then
            schehe_pay(x, s2)
        end
    end
    every(u, "schehe", 500, function(x, s2)
        if s2.bank > 0 and age(s2.last) >= 2000 then
            schehe_pay(x, s2)
        end
    end)
end)

-- B8 Three Claimants: with hostile auras from three or more schools (aura ledger), a killing blow
-- leaves 1 health. Ward Contested Ground: with three schools, all damage taken is raised.
def("three_claimants", function(u, s, amt, d)
    begin("claimants", u, d, "w2l_claimants")
end, function(u, s, amt, d)
    local st = begin("contested", u, d, "w2l_contested")
    st.extra = pct(s, 3, 40) / 100
end)

-- B9 Koschei's Needle: a needle is hidden 15-25 yd away; while it stands the unit cannot die.
-- The unit's enemies break it by standing at it for 2 s. Ward Needle Seeker: the nearest needle
-- within 200 yd is marked on the player's map every 5 s.
local function point_needles(p)
    local best, dist
    local map = p:GetMap()
    for _, st in pairs(W.S.koschei or {}) do
        if age(st.t0) < st.ms and st.token then
            local t = map and map:GetWorldObject(st.token)
            if t then
                local dd = p:GetDistance(t)
                if dd <= 200 and (not dist or dd < dist) then
                    best, dist = t, dd
                end
            end
        end
    end
    if best then
        p:GossipSendPOI(best:GetX(), best:GetY(), 7, 99, 0, "Hidden needle")
    end
end

def("koschei_needle", function(u, s, amt, d)
    local st, running = begin("koschei", u, d, "w2l_koschei")
    if running and st.token and find(st.token, u) then
        return
    end
    local x, y, z = offset(u, 15, 25)
    st.token = place(u, x, y, z, d, W.GO.needle, breakable("hidden needle"), 1000)
    st.on_end = function(x2, s2)
        unplace(s2.token, x2)
    end
end, function(u, s, amt, d)
    begin("seeker", u, d, "w2l_seeker")
    if is_player(u) then
        point_needles(u)
        every(u, "seeker", 5000, function(p) point_needles(p) end)
    end
end)

-- B10 Phylactery: a vessel is placed at the unit's feet. While it stands, a dying creature
-- returns to it at 60% health, and a dead player rises there 3 s later. Enemies smash it by
-- standing at it for 2 s.
def("phylactery", function(u, s, amt, d)
    local st, running = begin("phylactery", u, d, "w2l_phylactery")
    if running and st.vessel and find(st.vessel, u) then
        return
    end
    st.vx, st.vy, st.vz, st.vo = u:GetX(), u:GetY(), u:GetZ(), u:GetO()
    st.vessel = place(u, st.vx, st.vy, st.vz, d, W.GO.vessel, breakable("phylactery"), 1000)
    st.on_end = function(x2, s2)
        unplace(s2.vessel, x2)
    end
end)

-- B11 Blood Seal: the first killing blow leaves 1 health; a disarm on the unit stuns it 3 s
-- (aura apply hook, MOD_DISARM 67). Unequipping is not covered (no unequip hook).
def("blood_seal", function(u, s, amt, d)
    local st, running = begin("seal", u, d, "w2l_seal")
    st.used = running and st.used or false
end)

-- B12 Cauldron of Rebirth: dies once and rises 3 s later at 40% health with a flaw for 60 s
-- (players are resurrected; creatures fake their death). Ward Turned Rise: a creature rises at
-- 50% health fighting for the brewer for up to 30 s, then dies (players: no effect).
def("cauldron_of_rebirth", function(u, s, amt, d)
    local st, running = begin("cauldron", u, d, "w2l_cauldron")
    st.used = running and st.used or false
end, function(u, s, amt, d, brew)
    local by = applier(u, brew)
    if not by or not is_creature(u) or state("spark_blood", key(u)) then
        return
    end
    local st = begin("turned_rise", u, d, "w2l_turned")
    st.by = by
end)

-- B13 Second Breath: a creature brought below 15% (or killed) turns to the brewer's side for up
-- to 30 s, then dies. A player is kept at 15% health, enthralled 10 s (its hits on the brewer do
-- nothing) and stung by a shadow DoT. Ward Spark Blood: immune to this and to Turned Rise.
def("second_breath", function(u, s, amt, d, brew)
    if state("spark_blood", key(u)) or is_boss(u) then
        return
    end
    local st, running = begin("breath", u, d, "w2l_breath")
    st.by = applier(u, brew)
    st.amt = amt
    st.used = running and st.used or false
end, function(u, s, amt, d)
    local k = key(u)
    finish("breath", k, u, "warded")
    finish("turned_rise", k, u, "warded")
    begin("spark_blood", u, d, "w2l_spark_blood")
end)

-- B14 Grown Again: greenery is planted at the unit's feet. Dying in a forest zone or within 15 yd
-- of it, the unit regrows 20 yd away after 5 s at 50% health, once. Ward Withering Field: hostile
-- unowned plant creatures within 10 yd die (by name, not humanoids or bosses), and no one regrows
-- within 20 yd of the ward's bearer.
def("grown_again", function(u, s, amt, d)
    local st, running = begin("grown", u, d, "w2l_grown")
    if not running then
        st.used = false
    end
    if not (running and st.sapling and find(st.sapling, u)) then
        st.sx, st.sy, st.sz, st.smap = u:GetX(), u:GetY(), u:GetZ(), u:GetMapId()
        st.sapling = place(u, st.sx, st.sy, st.sz, d, W.GO.greenery)
    end
    st.on_end = function(x2, s2)
        unplace(s2.sapling, x2)
    end
end, function(u, s, amt, d)
    begin("withering", u, d, "w2l_withering")
    every(u, "withering", 2000, function(x)
        -- Hostile wild creatures only: never pets, guardians or totems (owned), friendly or
        -- neutral NPCs, or humanoids whose names merely contain a plant word.
        for _, c in ipairs(x:GetUnfriendlyUnitsInRange(10) or {}) do
            if is_creature(c) and not c:IsDead() and c:GetEntry() ~= TRIGGER and not is_boss(c)
                and not c:GetOwner() and c:GetCreatureType() ~= 7 then
                local name = string.lower(c:GetName() or "")
                for _, w in ipairs(W.PLANT_WORDS) do
                    if string.find(name, w, 1, true) then
                        x:Kill(c)
                        break
                    end
                end
            end
        end
    end)
end)

local function can_regrow(u, st)
    for _, w in pairs(W.S.withering or {}) do
        if age(w.t0) < w.ms then
            local b = find(w.guid, u)
            if b and b:GetMapId() == u:GetMapId() and u:GetDistance(b) <= 20 then
                return false
            end
        end
    end
    if W.FOREST[u:GetZoneId()] then
        return true
    end
    return st.smap == u:GetMapId() and u:GetDistance(st.sx, st.sy, st.sz) <= 15
end

-- B15 Cartoon Martyr: a share of damage dealt to friendly units within 20 yd goes to the martyr
-- instead (damage hub; allies refreshed every second). Dying, it gets up once 4 s later at 50%.
def("cartoon_martyr", function(u, s, amt, d)
    local st, running = begin("martyr", u, d, "w2l_martyr")
    st.share = pct(s, 4, 50) / 100
    if not running then
        st.used = false
    end
    st.allies = st.allies or {}
    every(u, "martyr", 1000, function(x, s2)
        local set = {}
        if not x:IsDead() then
            for _, v in ipairs(around(x, 20, "friend")) do
                set[key(v)] = true
            end
        end
        s2.allies = set
    end)
end)

-- B16 Ninth Life: the first killing blow leaves 5% health, the killer takes the same amount as
-- raw damage, and the unit is knocked down 1.5 s.
def("ninth_life", function(u, s, amt, d)
    local st, running = begin("ninth", u, d, "w2l_ninth")
    st.used = running and st.used or false
end)

-- B17 Tuonela Rake: a player dying with it scatters three pieces (5-12 yd, 90 s); a friendly
-- player who walks over all three raises it at full health beside them. Creatures: no effect.
def("tuonela_rake", function(u, s, amt, d)
    if is_player(u) then
        begin("rake", u, d, "w2l_rake")
    end
end)

local function rake_scatter(p)
    local dk = key(p)
    local r = { guid = p:GetGUID(), got = {}, t = GetCurrTime() }
    W.rake[dk] = r
    local name = p:GetName()
    for _ = 1, 3 do
        local x, y, z = offset(p, 5, 12)
        place(p, x, y, z, 90000, W.GO.bones, function(t)
            for _, v in ipairs(t:GetFriendlyUnitsInRange(2) or {}) do
                if is_player(v) and key(v) ~= dk and not v:IsDead() then
                    local gk = key(v)
                    r.got[gk] = (r.got[gk] or 0) + 1
                    tell(v, string.format("You gather a piece of %s (%d of 3).", name, r.got[gk]))
                    t:DespawnOrUnsummon(0)
                    if r.got[gk] >= 3 then
                        W.rake[dk] = nil
                        local dead = GetPlayerByGUID(r.guid)
                        if dead and dead:IsDead() then
                            local gx, gy, gz, go, gm = v:GetX(), v:GetY(), v:GetZ(), v:GetO(), v:GetMapId()
                            if revive(dead, 1) then
                                dead:Teleport(gm, gx, gy, gz, go)
                                tell(dead, "Your pieces are gathered: you rise whole.")
                            end
                        end
                    end
                    return false
                end
            end
        end, 500)
    end
    tell(p, "Your pieces scatter. An ally who gathers all three raises you.")
end

-- B18 Xolo Guide: a player dying with it is guided after release: its body is marked on the map,
-- its ghost runs 100% faster, and reaching the body (6 yd) raises it at 70% at once. The spirit
-- dog is not drawn: a creature ghosts can see needs a template flag (no Lua method).
def("xolo_guide", function(u, s, amt, d)
    if is_player(u) then
        begin("xolo", u, d, "w2l_xolo")
    end
end)

local function xolo_release(p)
    local corpse = p:GetCorpse()
    if not corpse then
        return
    end
    local cx, cy, cz = corpse:GetX(), corpse:GetY(), corpse:GetZ()
    p:GossipSendPOI(cx, cy, 7, 99, 0, "Your body")
    local run = E.SHAPE_ID.w2l_ghost_run
    if run and GetSpellInfo(run) then
        local a = p:AddAura(run, p)
        if a then
            a:SetMaxDuration(120000)
            a:SetDuration(120000)
        end
    end
    tell(p, "A spirit dog leads you back to your body.")
    every(p, "xolo_dead", 500, function(x)
        if not x:IsDead() then
            if run then
                x:RemoveAura(run)
            end
            return false
        end
        if x:GetDistance(cx, cy, cz) <= 6 then
            if revive(x, 0.7) then
                if run then
                    x:RemoveAura(run)
                end
                finish("xolo_dead", key(x), x, "risen")
                return false
            end
        end
    end)
end

-- B19 True Death: a player who dies while marked, or is killed by a bearer, can only rise at its
-- own corpse (corpse run) until the source effect ends (can-resurrect hook); the bearer's hits on
-- targets under 25% health are raised. Creatures are out of scope (they are not raised).
-- Ward Undying Anchor: this file never blocks the unit's resurrection.
def("true_death", function(u, s, amt, d)
    local st = begin("true_death", u, d, "w2l_true_death")
    st.bonus = pct(s, 4, 40) / 100
end, function(u, s, amt, d)
    finish("true_death", key(u), u, "warded")
    finish("true_dead", key(u), u, "warded")
    begin("anchor", u, d, "w2l_anchor")
end)

-- B20 Dead Water: no healing lands (MOD_HEALING_PCT -100); harmful periodic auras on the unit
-- (ledger, and new ones as they land) hold their remaining time, and their ticks deal nothing
-- (periodic hooks). When it ends they run on.
def("dead_water", function(u, s, amt, d)
    local st = begin("seal_water", u, d, "w2l_seal_noheal", -100)
    st.held = st.held or {}
    for _, a in ipairs(auras_of(u, harmful_periodic)) do
        if not st.held[a.id] then
            st.held[a.id] = a.aura:GetDuration()
        end
    end
    every(u, "seal_water", 500, function(x, s2)
        for id, rem in pairs(s2.held) do
            local a = x:GetAura(id)
            if a then
                a:SetDuration(rem)
            else
                s2.held[id] = nil
            end
        end
    end)
end)

-- B21 Living Water: a heal of amount x (1 + 2 per effect Dead Water holds on the unit).
def("living_water", function(u, s, amt, d)
    local n = 0
    local st = state("seal_water", key(u))
    if st then
        for id in pairs(st.held) do
            if u:HasAura(id) then
                n = n + 1
            end
        end
    end
    heal(u, u, amt * (1 + 2 * n), false)
end)

-- B22 Finger Tithe: a heal of half max health (at least 5x amount) and one pull back from death
-- while it lasts. Payment (players): one random ability is taken (Player:RemoveSpell, with every
-- higher rank it drags along) until the effect ends, recorded in rw_alch2_w2_tithe and given back
-- at the end, at logout, or at the next login. Once a minute per unit.
CharDBExecute("CREATE TABLE IF NOT EXISTS rw_alch2_w2_tithe (guid INT UNSIGNED NOT NULL, "
    .. "spell INT UNSIGNED NOT NULL, PRIMARY KEY (guid, spell))")

-- Gives the spells back, saves the character (so character_spell holds them again) and only then
-- drops the record: a crash in between relearns them at the next login instead of losing them.
-- Not used at logout: AC saves the character BEFORE the logout hook (WorldSession::LogoutPlayer),
-- so a relearn there is never saved; the record stays and the next login gives them back.
local function tithe_restore(p, spells)
    for _, id in ipairs(spells or {}) do
        p:LearnSpell(id)
    end
    p:SaveToDB()
    CharDBExecute("DELETE FROM rw_alch2_w2_tithe WHERE guid = " .. p:GetGUIDLow())
end

-- Spell effects and skill lines whose removal is not undone by LearnSpell: learn-spell effects
-- (AC refuses to re-add them), skill and skill-step spells and languages (removing them resets the
-- skill), and abilities whose skill AC resets on removal (lockpicking, runeforging), plus mounts
-- and companions (not abilities).
W.TITHE_BAD_EFFECTS = { 36, 39, 44, 118 }
W.TITHE_BAD_SKILLS = { 633, 776, 777, 778 }

local function tithe_candidate(id)
    if W.TITHE_SKIP[id] then
        return false
    end
    local info = GetSpellInfo(id)
    if not info or info:IsPassive() or info:IsProfessionOrRiding() then
        return false
    end
    for _, e in ipairs(W.TITHE_BAD_EFFECTS) do
        if info:HasEffect(e) then
            return false
        end
    end
    for _, sk in ipairs(W.TITHE_BAD_SKILLS) do
        if info:IsAbilityOfSkillType(sk) then
            return false
        end
    end
    return true
end

local function tithe_take(p, st)
    local low = p:GetGUIDLow()
    -- Candidates: saved spells known in every spec (specMask 255). Talents and their extra ranks
    -- are per spec, and LearnSpell gives those back to the active spec only.
    local talents, pick = {}, {}
    local q = CharDBQuery("SELECT spell FROM character_talent WHERE guid = " .. low)
    if q then
        repeat
            talents[q:GetUInt32(0)] = true
        until not q:NextRow()
    end
    q = CharDBQuery("SELECT spell FROM character_spell WHERE specMask = 255 AND guid = " .. low)
    if q then
        repeat
            local id = q:GetUInt32(0)
            if not talents[id] and p:HasSpell(id) and tithe_candidate(id) then
                table.insert(pick, id)
            end
        until not q:NextRow()
    end
    if #pick == 0 then
        return
    end
    -- What the player knows now, from memory (spells learned since the last save included):
    -- RemoveSpell also takes every higher rank, and each one must be recorded to come back.
    local have = {}
    for _, s in ipairs(p:GetSpells() or {}) do
        if p:HasSpell(s) then
            table.insert(have, s)
        end
    end
    local id = pick[math.random(1, #pick)]
    st.taken = st.taken or {}
    local row = "REPLACE INTO rw_alch2_w2_tithe (guid, spell) VALUES (%d, %d)"
    CharDBExecute(string.format(row, low, id)) -- recorded before it is taken
    p:RemoveSpell(id)
    for _, s in ipairs(have) do
        if not p:HasSpell(s) then
            table.insert(st.taken, s)
            if s ~= id then
                CharDBExecute(string.format(row, low, s))
            end
        end
    end
    local info = GetSpellInfo(id)
    tell(p, "The tithe is paid: " .. (info and info:GetName() or "an ability") .. " is taken until it ends.")
end

def("finger_tithe", function(u, s, amt, d)
    local k = key(u)
    if W.tithe_cd[k] and age(W.tithe_cd[k]) < 60000 then
        return
    end
    W.tithe_cd[k] = GetCurrTime()
    local st = begin("tithe", u, d, "w2l_tithe")
    st.saved = false
    heal(u, u, math.max(amt * 5, u:GetMaxHealth() * 0.5), false)
    if is_player(u) and not st.taken then
        st.taken = {} -- one payment per tithe, also while the deferred step below is pending
        -- Taken from the player's own update, outside whatever hook applied the brew.
        later(u, 1, function(p)
            if state("tithe", k) ~= st then
                return -- ended (or logged out) before the payment
            end
            local ok, err = pcall(tithe_take, p, st)
            if not ok then
                log("finger tithe: taking an ability failed: " .. tostring(err))
            end
        end)
    end
    st.on_end = function(x, s2, why)
        if is_player(x) and s2.taken and #s2.taken > 0 and why ~= "logout" then
            tithe_restore(x, s2.taken)
            tell(x, "The tithe is lifted: your ability returns.")
        end
    end
end)

-- B23 Domovoi's Hearth: a campfire is lit at the unit's feet for the effect's time; within 30 yd
-- of it the unit regenerates (a heal of 0.6x amount a second), farther away it is uneasy (damage
-- done down).
def("domovoi_hearth", function(u, s, amt, d)
    local st, running = begin("hearth", u, d, "w2l_hearth")
    st.amt, st.s = amt, s
    if not (running and st.fire and find(st.fire, u)) then
        st.fx, st.fy, st.fz, st.fmap = u:GetX(), u:GetY(), u:GetZ(), u:GetMapId()
        st.fire = place(u, st.fx, st.fy, st.fz, d, W.GO.campfire)
    end
    st.on_end = function(x)
        x:RemoveAura(E.SHAPE_ID.w2l_uneasy or 0)
    end
    every(u, "hearth", 1000, function(x, s2)
        if x:IsDead() or foreign(x) then
            return
        end
        local uneasy = E.SHAPE_ID.w2l_uneasy
        if x:GetMapId() == s2.fmap and x:GetDistance(s2.fx, s2.fy, s2.fz) <= 30 then
            x:RemoveAura(uneasy or 0)
            regen(x, s2.amt * 0.6)
        elseif uneasy and not x:HasAura(uneasy) then
            cast(x, "w2l_uneasy", -pct(s2.s, 2, 20), left(s2))
        end
    end)
end)

-- B24 Brightness: every 2 s in the same area adds a stack (up to 10) and heals amount x stacks
-- / 10; changing area burns for amount x stacks / 3 and resets. Ward Foreign Body: this file's
-- area effects (regen spots, rings, orbs, Restless Foes, Stone Wall) ignore the unit.
def("brightness", function(u, s, amt, d)
    local st = begin("brightness", u, d, "w2l_brightness")
    st.amt = amt
    every(u, "brightness", 2000, function(x, s2)
        if x:IsDead() then
            return
        end
        local area = x:GetAreaId()
        if not s2.area then
            s2.area, s2.n = area, 0
        end
        if area == s2.area then
            s2.n = math.min(10, s2.n + 1)
            regen(x, s2.amt * s2.n / 10)
        else
            if s2.n > 0 and not foreign(x) then
                cast(x, "nuke_fire", s2.amt * s2.n / 3)
            end
            s2.area, s2.n = area, 0
        end
        local a = x:GetAura(E.SHAPE_ID.w2l_brightness or 0)
        if a then
            a:SetStackAmount(math.max(1, s2.n))
        end
    end)
end, function(u, s, amt, d)
    begin("foreign", u, d, "w2l_foreign")
end)

-- B25 Earth Spirit's Favor (simplified): every second on foot (not mounted, not in water; players
-- also not falling or flying), a heal of 0.6x amount.
local function on_foot(x)
    if x:IsMounted() or x:IsInWater() then
        return false
    end
    if is_player(x) and (x:IsFalling() or x:IsFlying()) then
        return false
    end
    return true
end

def("earth_spirit_favor", function(u, s, amt, d)
    local st = begin("earth", u, d, "w2l_earth")
    st.amt = amt
    every(u, "earth", 1000, function(x, s2)
        if not x:IsDead() and on_foot(x) then
            regen(x, s2.amt * 0.6)
        end
    end)
end)

-- B26 Sunbathing Skin (simplified): by day (06-20 server time) outside dungeons, a heal of 0.5x
-- amount every 2 s and a run speed bonus. Ward Moonbloom: the same at night or in a dungeon.
local function sunlit(eff)
    return function(x, s2)
        if x:IsDead() then
            return
        end
        local lit = daylight() and not in_dungeon(x)
        if eff == "moon" then
            lit = not lit
        end
        local speed = E.SHAPE_ID.w2l_sun_speed
        if lit and not foreign(x) then
            regen(x, s2.amt * 0.5)
            if speed and not x:HasAura(speed) then
                cast(x, "w2l_sun_speed", pct(s2.s, 4, 30), left(s2))
            end
        elseif speed then
            x:RemoveAura(speed)
        end
    end
end

local function sunbathe(eff, marker)
    return function(u, s, amt, d)
        local st = begin(eff, u, d, marker)
        st.amt, st.s = amt, s
        st.on_end = function(x)
            x:RemoveAura(E.SHAPE_ID.w2l_sun_speed or 0)
        end
        every(u, eff, 2000, sunlit(eff))
    end
end

def("sunbathing_skin", sunbathe("sun", "w2l_sun"), sunbathe("moon", "w2l_moon"))

-- B27 Satiation Store: overheal on the unit is stored (heal hub, up to max health) and fed back
-- every 2 s, at most amount per feed.
def("satiation_store", function(u, s, amt, d)
    local st = begin("satiation", u, d, "w2l_satiation")
    st.amt = amt
    st.store = st.store or 0
    every(u, "satiation", 2000, function(x, s2)
        if s2.store > 0 and not x:IsDead() then
            local give = math.min(s2.store, s2.amt, x:GetMaxHealth() - x:GetHealth())
            if give > 0 then
                s2.store = s2.store - give
                heal(x, x, give, true)
            end
        end
    end)
end)

-- B28 Stored Mercy: overheal the unit gives or receives is stored (heal hub); once the store
-- reaches a quarter of max health, the unit's next hit adds all of it (damage hub).
def("stored_mercy", function(u, s, amt, d)
    local st = begin("mercy", u, d, "w2l_mercy")
    st.store = st.store or 0
end)

-- B29 Mana Dye: heals from the partner land stronger; any other healer's heal is cancelled and
-- hurts for a tenth (heal hub). The partner is the brew's applier, or else the player's selected
-- unit, or else the unit's own heals. Ward Undyed: ends Mana Dye, Undead Inversion, Hunger Tax and
-- Bloodthirst on the unit and keeps them off while it lasts.
def("mana_dye", function(u, s, amt, d, brew)
    if state("undyed", key(u)) then
        return
    end
    local st = begin("dye", u, d, "w2l_dye")
    st.bonus = pct(s, 8, 80) / 100
    local partner = applier(u, brew)
    if not partner and is_player(u) then
        local sel = u:GetSelection()
        if sel and key(sel) ~= key(u) and sel.GetHealth then
            partner = sel:GetGUID()
        end
    end
    st.partner = partner and tostring(partner) or key(u)
end, function(u, s, amt, d)
    local k = key(u)
    for _, eff in ipairs({ "dye", "inversion", "hunger_tax", "thirst" }) do
        finish(eff, k, u, "warded")
    end
    begin("undyed", u, d, "w2l_undyed")
end)

-- B30 Jureve Sleep: a stun with the sleep mechanic for up to 10 s + 1.5 s per strength; every
-- 2 s one harmful aura is taken off and stored, and damage-over-time ticks on the sleeper deal
-- nothing. Direct damage wakes it early: the stored auras come back with their remaining time.
def("jureve_sleep", function(u, s, amt, d)
    local k = key(u)
    if state("sleep", k) then
        return
    end
    local ms = math.min(d, 10000 + math.floor(s * 1500))
    local st = begin("sleep", u, ms, "w2l_sleep")
    st.stored = {}
    every(u, "sleep", 2000, function(x, s2)
        local list = auras_of(x, function(info) return not info:IsPositive() and not info:IsPassive() end)
        local a = list[1]
        if a then
            table.insert(s2.stored, { id = a.id, rem = a.aura:GetDuration() })
            a.aura:Remove()
        end
    end)
end)

local function jureve_wake(x)
    local k = key(x)
    local st = state("sleep", k)
    if not st then
        return
    end
    local stored = st.stored
    finish("sleep", k, x, "woken")
    for _, e in ipairs(stored or {}) do
        local a = x:AddAura(e.id, x)
        if a and e.rem and e.rem > 0 then
            a:SetDuration(e.rem)
        end
    end
    if stored and #stored > 0 then
        tell(x, "You wake too soon: the dissolved afflictions return.")
    end
end

-- B31 Bloodthirst: no healing lands (MOD_HEALING_PCT -100); damage the unit deals to living
-- creatures heals it for a share (damage hub; Lua heals pass the aura).
def("bloodthirst", function(u, s, amt, d)
    if state("undyed", key(u)) then
        return
    end
    local st = begin("thirst", u, d, "w2l_thirst_noheal", -100)
    st.share = pct(s, 4, 40) / 100
end)

-- B32 Rally: health lost to hits is logged for 4 s; the unit's own hits in that window heal back
-- a share of the damage dealt, up to what it lost.
def("rally", function(u, s, amt, d)
    local st = begin("rally", u, d, "w2l_rally")
    st.share = pct(s, 8, 80) / 100
    st.lost = st.lost or {}
end)

-- B33 Blood Purge: health drops to 1 (bosses and elites lose 30% of max instead), and 3 + strength
-- / 3 orbs scatter 3-8 yd around for 20 s; a friendly unit touching one is healed for its share
-- of the health lost (x 1.1). Once per 30 s per unit.
def("blood_purge", function(u, s, amt, d)
    local k = key(u)
    if W.purge_cd[k] and age(W.purge_cd[k]) < 30000 then
        return
    end
    W.purge_cd[k] = GetCurrTime()
    local h, max = u:GetHealth(), u:GetMaxHealth()
    local to = 1
    if is_creature(u) and (u:IsElite() or is_boss(u)) then
        to = math.max(1, h - math.floor(max * 0.3))
    end
    local lost = h - to
    if lost <= 0 then
        return
    end
    u:SetHealth(to)
    local n = 3 + math.floor(s / 3)
    local each = math.floor(lost * 1.1 / n)
    for _ = 1, n do
        local x, y, z = offset(u, 3, 8)
        place(u, x, y, z, 20000, W.GO.orb, function(t)
            for _, v in ipairs(t:GetFriendlyUnitsInRange(2) or {}) do
                if v:GetEntry() ~= TRIGGER and not v:IsDead() and not foreign(v) then
                    heal(v, v, each, false)
                    t:DespawnOrUnsummon(0)
                    return false
                end
            end
        end, 500)
    end
end)

-- B34 Gloom-Touched (simplified): 1-6 gloom stacks cut max health 5% each
-- (MOD_INCREASE_HEALTH_PERCENT); standing still 10 s by day outside dungeons clears one stack.
-- Ward Sunny: ends the gloom, keeps it off while it lasts, and heals for amount.
local function gloom_set(x, st)
    if st.stacks <= 0 then
        finish("gloom", key(x), x, "cleared")
        return false
    end
    cast(x, "w2l_gloom_hp", -5 * st.stacks, left(st))
end

def("gloom_touched", function(u, s, amt, d)
    local k = key(u)
    if state("sunny", k) then
        return
    end
    local st = begin("gloom", u, d)
    st.stacks = math.max(st.stacks or 0, math.min(6, 1 + math.floor(s / 2)))
    st.marker = "w2l_gloom_hp"
    st.still, st.px, st.py = 0, u:GetX(), u:GetY()
    gloom_set(u, st)
    every(u, "gloom", 1000, function(x, s2)
        local moved = math.abs(x:GetX() - s2.px) + math.abs(x:GetY() - s2.py) > 0.3
        s2.px, s2.py = x:GetX(), x:GetY()
        if moved or not daylight() or in_dungeon(x) then
            s2.still = 0
            return
        end
        s2.still = s2.still + 1
        if s2.still >= 10 then
            s2.still = 0
            s2.stacks = s2.stacks - 1
            return gloom_set(x, s2)
        end
    end)
end, function(u, s, amt, d)
    finish("gloom", key(u), u, "warded")
    begin("sunny", u, d, "w2l_sunny")
    heal(u, u, amt, false)
end)

-- B35 Fungal Rest: standing still 3 s grows a mushroom ring at the unit's feet for 10 s; every
-- 2 s it heals friendly units within 5 yd (the unit included) for 0.6x amount. One ring at a time.
def("fungal_rest", function(u, s, amt, d)
    local st = begin("fungal", u, d, "w2l_fungal")
    st.amt = amt
    st.still, st.px, st.py = 0, u:GetX(), u:GetY()
    every(u, "fungal", 1000, function(x, s2)
        local moved = math.abs(x:GetX() - s2.px) + math.abs(x:GetY() - s2.py) > 0.3
        s2.px, s2.py = x:GetX(), x:GetY()
        if moved or x:IsDead() then
            s2.still = 0
            return
        end
        s2.still = s2.still + 1
        if s2.still >= 3 and not (s2.ring and find(s2.ring, x)) then
            local each = math.floor(s2.amt * 0.6)
            s2.ring = place(x, x:GetX(), x:GetY(), x:GetZ(), 10000, W.GO.mushrooms, function(t)
                for _, v in ipairs(t:GetFriendlyUnitsInRange(5) or {}) do
                    if v:GetEntry() ~= TRIGGER and not v:IsDead() and not foreign(v) then
                        heal(t, v, each, false)
                    end
                end
            end, 2000)
        end
    end)
end)

-- B36 Undead Inversion: heals on the unit are cancelled and deal their size as damage (heal hub);
-- shadow and nature (poison) spell damage and ticks on it heal instead (pre-mitigation hooks).
-- Ward Lifeward: the unit's own heals are never inverted.
def("undead_inversion", function(u, s, amt, d)
    if state("undyed", key(u)) then
        return
    end
    begin("inversion", u, d, "w2l_inversion")
end, function(u, s, amt, d)
    begin("lifeward", u, d, "w2l_lifeward")
end)

-- B37 Torment Days: every 5 s a shadow pulse of 1.2x amount; surviving it adds a stack of damage
-- done (up to 10, 0.6% x strength each, max 5%) that lasts 60 s past the effect.
def("torment_days", function(u, s, amt, d)
    local st = begin("torment", u, d, "w2l_torment")
    st.amt, st.s = amt, s
    st.n = st.n or 0
    every(u, "torment", 5000, function(x, s2)
        if x:IsDead() then
            return
        end
        cast(x, "nuke_shadow", s2.amt * 1.2)
        later(x, 400, function(y)
            if y:IsDead() or not state("torment", key(y)) then
                return
            end
            s2.n = math.min(10, s2.n + 1)
            cast(y, "w2l_torment_power", s2.n * pct(s2.s, 0.6, 5), left(s2) + 60000)
        end)
    end)
end)

-- B38 Hunger Tax: half of every heal on the unit is taken back and heals the applier (heal hub).
-- No ward form in the catalog: with Ward it does nothing.
def("hunger_tax", function(u, s, amt, d, brew)
    if state("undyed", key(u)) then
        return
    end
    local st = begin("hunger_tax", u, d, "w2l_hunger_tax")
    st.by = applier(u, brew)
end, function() end)

-- B39 Peacock Vines: every 3 s, half amount of mana is drained from the unit (to the applier when
-- it is near); every 6 s a flower blooms 2-4 yd away (at most 3, 20 s each) that the applier (or,
-- without one, any hostile player) eats by walking over it, for a heal of 2x amount.
def("peacock_vines", function(u, s, amt, d, brew)
    local st = begin("vines", u, d, "w2l_vines")
    st.by = applier(u, brew)
    st.amt = amt
    st.flowers = st.flowers or 0
    st.n = 0
    every(u, "vines", 3000, function(x, s2)
        if x:IsDead() then
            return
        end
        if x:GetPowerType() == POWER_MANA then
            local m = math.min(math.floor(s2.amt * 0.5), x:GetPower(POWER_MANA))
            if m > 0 then
                x:ModifyPower(-m, POWER_MANA)
                local b = find(s2.by, x)
                if b and not b:IsDead() and b:GetMapId() == x:GetMapId() and x:GetDistance(b) <= 40 then
                    b:ModifyPower(m, POWER_MANA)
                end
            end
        end
        s2.n = s2.n + 1
        if s2.n % 2 == 0 and s2.flowers < 3 then
            s2.flowers = s2.flowers + 1
            local px, py, pz = offset(x, 2, 4)
            local by = s2.by and tostring(s2.by)
            local amount = s2.amt * 2
            place(x, px, py, pz, 20000, W.GO.flower, function(t)
                for _, v in ipairs(t:GetUnfriendlyUnitsInRange(2) or {}) do
                    if not v:IsDead() and ((by and key(v) == by) or (not by and is_player(v))) then
                        heal(v, v, amount, false)
                        tell(v, "You eat a peacock flower.")
                        t:DespawnOrUnsummon(0)
                        return false
                    end
                end
            end, 500)
            later(x, 20000, function() s2.flowers = math.max(0, s2.flowers - 1) end)
        end
    end)
end, function() end)

-- B40 Nigredo (simplified): every timed buff on the unit (ledger) is stripped and stored; the
-- unit is weak (damage done -3% x strength, max 30%) for a third of the duration (5-15 s); then
-- every buff returns with its stored time, plus damage and healing done +3% per buff lost (max
-- 30%) for the rest of the duration (at least 15 s). Not refreshed while it runs.
local function nigredo_return(x, st)
    if st.returned then
        return
    end
    st.returned = true
    for _, b in ipairs(st.buffs) do
        local a = x:AddAura(b.id, x)
        if a and b.rem and b.rem > 0 then
            a:SetDuration(b.rem)
        end
    end
    local n = #st.buffs
    if n > 0 then
        local ms = math.max(15000, left(st))
        cast(x, "w2l_nigredo_power", math.min(30, 3 * n), ms)
        cast(x, "w2l_nigredo_heal", math.min(30, 3 * n), ms)
        tell(x, string.format("You emerge from the blackening: %d blessings return stronger.", n))
    end
end

def("nigredo", function(u, s, amt, d)
    local k = key(u)
    if state("nigredo", k) then
        return
    end
    local weak = math.max(5000, math.min(15000, math.floor(d / 3)))
    local st = begin("nigredo", u, math.max(d, weak + 1000))
    st.buffs = {}
    for _, a in ipairs(auras_of(u, function(info) return info:IsPositive() and not info:IsPassive() end)) do
        table.insert(st.buffs, { id = a.id, rem = a.aura:GetDuration() })
        a.aura:Remove()
    end
    cast(u, "w2l_nigredo_weak", -pct(s, 3, 30), weak)
    st.on_end = function(x, s2)
        nigredo_return(x, s2)
    end
    later(u, weak, function(x)
        local cur = state("nigredo", k)
        if cur == st and not x:IsDead() then
            nigredo_return(x, st)
        end
    end)
end)

-- The damage rewrite (one hub entry for the whole section) ------------------------------------------

-- A player died (or may have): what happens to the body. Called one update after the lethal hit.
local function on_player_death(p, killer)
    local k = key(p)
    if W.died[k] and age(W.died[k]) < 2000 then
        return
    end
    W.died[k] = GetCurrTime()
    -- True Death: the marked, and the bearer's kills, rise only at their corpse.
    local mark = state("true_death", k)
    local bearer = killer and W.S.true_death and W.S.true_death[tostring(killer)]
    if bearer and age(bearer.t0) >= bearer.ms then
        bearer = nil
    end
    local src = mark or bearer
    if src and not state("anchor", k) then
        begin("true_dead", p, math.max(30000, left(src)))
        tell(p, "True death: you can only rise at your own corpse.")
    end
    if state("xolo", k) then
        begin("xolo_dead", p, 360000)
    end
    local ph = state("phylactery", k)
    if ph and ph.vessel and find(ph.vessel, p) then
        local x, y, z, o = ph.vx, ph.vy, ph.vz, ph.vo
        rise_later(p, 3000, 0.6, function(q)
            q:NearTeleport(x, y, z, o)
            tell(q, "You return to your phylactery.")
        end)
        return
    end
    local ca = state("cauldron", k)
    if ca and not ca.used then
        ca.used = true
        rise_later(p, 3000, 0.4, function(q) flaw(q, 60000) end)
        return
    end
    local gr = state("grown", k)
    if gr and not gr.used and can_regrow(p, gr) then
        gr.used = true
        rise_later(p, 5000, 0.5, function(q)
            local x, y, z = offset(q, 20, 20)
            q:NearTeleport(x, y, z, q:GetO())
            tell(q, "A new body grows out of the green.")
        end)
        return
    end
    local ma = state("martyr", k)
    if ma and not ma.used then
        ma.used = true
        rise_later(p, 4000, 0.5, function(q) tell(q, "You dust yourself off.") end)
        return
    end
    if state("rake", k) then
        finish("rake", k, nil)
        rake_scatter(p)
    end
end

local function watch_death(v, attacker)
    local killer = attacker and attacker:GetGUID()
    later(v, 1, function(p)
        if p:IsDead() then
            on_player_death(p, killer)
        end
    end)
end

-- A killing blow (amount >= health). Returns the amount to deal.
local function lethal(attacker, victim, amount, vk, ak)
    local h = victim:GetHealth()
    local keep = math.max(0, h - 1)
    local max = victim:GetMaxHealth()

    -- Second Breath (harmful, from the brewer): before every cheat-death of the victim's own.
    local br = state("breath", vk)
    if br and not br.used and br.by then
        br.used = true
        if is_creature(victim) then
            local by = br.by
            later(victim, 1, function(c)
                c:SetHealth(math.max(1, math.floor(c:GetMaxHealth() * 0.3)))
                servant(c, by, math.min(30000, math.max(5000, left(br))))
            end)
            return keep
        elseif is_player(victim) then
            local to = math.max(1, math.floor(max * 0.15))
            local by, sting = br.by, math.floor(br.amt * 0.5)
            later(victim, 1, function(p)
                p:SetHealth(to)
                local th = begin("thrall", p, 10000, "w2l_thrall")
                th.by = tostring(by)
                cast(p, "w2l_sting", sting, 10000)
                tell(p, "You rise in thrall to the one who poisoned you.")
            end)
            return keep
        end
    end

    if not state("inevitable", vk) then
        -- Koschei's Needle: alive while the needle stands.
        local ko = state("koschei", vk)
        if ko and ko.token and find(ko.token, victim) then
            return keep
        end
        -- Three Claimants.
        if state("claimants", vk) and hostile_schools(victim) >= 3 then
            return keep
        end
        -- Scheherazade's Night: banked while acting.
        local sc = state("schehe", vk)
        if sc and not sc.paying and age(sc.last) < 2000 then
            sc.bank = sc.bank + amount
            sc.from = attacker and attacker:GetGUID() or sc.from
            return 0
        end
        -- Death's Door: a shade, finished only on a roll.
        local door = state("door", vk)
        if door then
            if not door.shade then
                door.shade, door.healed = true, 0
                later(victim, 1, function(x)
                    -- E.cast with no time left would make the aura permanent.
                    if state("door", vk) == door and left(door) > 0 then
                        cast(x, "w2l_shade", 0, left(door))
                        tell(x, "You stand at death's door, a shade.")
                    end
                end)
                return keep
            elseif math.random() >= door.kill_chance then
                return keep
            end
        end
        -- Not Today: the tenth refusal has nothing left to give, and that death lands.
        local nt = state("not_today", vk)
        if nt and nt.refused < 9 then
            nt.refused = nt.refused + 1
            local cut = math.min(90, 10 * nt.refused)
            later(victim, 1, function(x)
                -- Ended in between: no cut (with no time left E.cast would make it permanent).
                if state("not_today", vk) == nt and left(nt) > 0 then
                    cast(x, "w2l_not_today_cut", -cut, left(nt))
                end
                tell(x, "Not today. (" .. nt.refused .. " refused)")
            end)
            return keep
        end
        -- Blood Seal: once.
        local se = state("seal", vk)
        if se and not se.used then
            se.used = true
            later(victim, 1, function(x) finish("seal", vk, x, "used") end)
            return keep
        end
        -- Ninth Life: once, the killer takes the blow.
        local nl = state("ninth", vk)
        if nl and not nl.used then
            nl.used = true
            local sliver = math.max(1, math.floor(max * 0.05))
            local back, from = amount, attacker and attacker:GetGUID()
            later(victim, 1, function(x)
                if x:GetHealth() < sliver then
                    x:SetHealth(sliver)
                end
                local a = find(from, x)
                if a and not a:IsDead() and key(a) ~= vk then
                    hurt(x, a, back)
                end
                cast(x, "w2l_ninth_down", 0, 1500)
                finish("ninth", vk, x, "used")
            end)
            return h > sliver and (h - sliver) or 0
        end
        -- Finger Tithe: one pull back from death.
        local ti = state("tithe", vk)
        if ti and not ti.saved then
            ti.saved = true
            later(victim, 1, function(x) x:SetHealth(math.max(1, math.floor(x:GetMaxHealth() * 0.3))) end)
            return keep
        end
        -- Creatures: the rising effects fake the death or move the body.
        if is_creature(victim) then
            local ph = state("phylactery", vk)
            if ph and ph.vessel and find(ph.vessel, victim) and not (ph.cd and age(ph.cd) < 5000) then
                ph.cd = GetCurrTime()
                local x, y, z, o = ph.vx, ph.vy, ph.vz, ph.vo
                later(victim, 1, function(c)
                    c:NearTeleport(x, y, z, o)
                    c:SetHealth(math.floor(c:GetMaxHealth() * 0.6))
                end)
                return keep
            end
            local ca = state("cauldron", vk)
            if ca and not ca.used then
                ca.used = true
                return fake_death(victim, 3000, function(c)
                    c:SetHealth(math.floor(c:GetMaxHealth() * 0.4))
                    flaw(c, 60000)
                end)
            end
            local gr = state("grown", vk)
            if gr and not gr.used and can_regrow(victim, gr) then
                gr.used = true
                return fake_death(victim, 5000, function(c)
                    local x, y, z = offset(c, 20, 20)
                    c:NearTeleport(x, y, z, c:GetO())
                    c:SetHealth(math.floor(c:GetMaxHealth() * 0.5))
                end)
            end
            local ma = state("martyr", vk)
            if ma and not ma.used then
                ma.used = true
                return fake_death(victim, 4000, function(c)
                    c:SetHealth(math.floor(c:GetMaxHealth() * 0.5))
                end)
            end
        end
    end

    -- Turned Rise (ward form on an enemy creature): rises fighting for the brewer.
    local tr = state("turned_rise", vk)
    if tr and is_creature(victim) and not is_boss(victim) and not state("spark_blood", vk) then
        finish("turned_rise", vk, nil)
        local by, ms = tr.by, math.min(30000, math.max(5000, left(tr)))
        return fake_death(victim, 3000, function(c)
            c:SetHealth(math.floor(c:GetMaxHealth() * 0.5))
            servant(c, by, ms)
        end)
    end

    if is_player(victim) then
        watch_death(victim, attacker)
    end
    return amount
end

E.on_damage(function(attacker, victim, amount)
    if not victim or not amount or amount <= 0 then
        return
    end
    local vk = key(victim)
    if faking(vk) then
        return 0
    end
    local pt = W.periodic[vk]
    local periodic = pt and age(pt) <= 2
    if pt then
        W.periodic[vk] = nil
    end
    local v = amount
    local ak = attacker and key(attacker)
    local mine = W.emit > 0

    -- The attacker's side.
    if ak and ak ~= vk then
        local sc = state("schehe", ak)
        if sc and not periodic then
            sc.last = GetCurrTime()
        end
        local th = state("thrall", ak)
        if th and th.by == vk then
            return 0
        end
        local me = state("mercy", ak)
        if me and not mine and me.store >= attacker:GetMaxHealth() * 0.25 then
            v = v + me.store
            me.store = 0
        end
        local td = state("true_death", ak)
        if td and victim:HealthBelowPct(25) then
            v = v * (1 + td.bonus)
        end
        if not mine and v > 0 then
            local bt = state("thirst", ak)
            if bt and is_living(victim) then
                local back = v * bt.share
                later(attacker, 1, function(a) heal(a, a, back, true) end)
            end
            local ra = state("rally", ak)
            if ra then
                local pool = 0
                for _, e in ipairs(ra.lost) do
                    if age(e.t) <= 4000 then
                        pool = pool + e.amt
                    end
                end
                local back = math.min(pool, v * ra.share)
                if back >= 1 then
                    local need = back
                    for _, e in ipairs(ra.lost) do
                        local take = math.min(e.amt, need)
                        e.amt, need = e.amt - take, need - take
                    end
                    later(attacker, 1, function(a) heal(a, a, back, true) end)
                end
            end
        end
    end

    -- The victim's side.
    local sl = state("sleep", vk)
    if sl then
        if periodic then
            return 0
        end
        later(victim, 1, jureve_wake)
    end
    local cg = state("contested", vk)
    if cg and hostile_schools(victim) >= 3 then
        v = v * (1 + cg.extra)
    end
    if not mine and W.S.martyr then
        for mk, ma in pairs(W.S.martyr) do
            if mk ~= vk and age(ma.t0) < ma.ms and ma.allies[vk] then
                local cut = math.floor(v * ma.share)
                local m = find(ma.guid, victim)
                if cut > 0 and m and not m:IsDead() then
                    v = v - cut
                    local from = attacker and attacker:GetGUID()
                    later(m, 1, function(x)
                        local a = find(from, x)
                        hurt((a and not a:IsDead()) and a or x, x, cut)
                    end)
                    break
                end
            end
        end
    end
    local bs = state("balanced", vk)
    if bs and not mine then
        local back = v * bs.share
        later(victim, 1, function(x)
            local ally = nearest(x, around(x, 30, "friend"))
            if ally then
                heal(x, ally, back, true)
            end
        end)
    end
    local ra = state("rally", vk)
    if ra then
        table.insert(ra.lost, { t = GetCurrTime(), amt = v })
        if #ra.lost > 8 then
            table.remove(ra.lost, 1)
        end
    end

    v = math.floor(v + 0.5)
    -- Second Breath on a creature: dropping under 15% turns it too (a killing blow: lethal()).
    local br = state("breath", vk)
    if br and not br.used and br.by and is_creature(victim) and v < victim:GetHealth()
        and victim:GetHealth() - v < victim:GetMaxHealth() * 0.15 then
        br.used = true
        local by, ms = br.by, math.min(30000, math.max(5000, left(br)))
        later(victim, 1, function(c)
            c:SetHealth(math.max(c:GetHealth(), math.floor(c:GetMaxHealth() * 0.3)))
            servant(c, by, ms)
        end)
    end
    if v >= victim:GetHealth() then
        v = lethal(attacker, victim, v, vk, ak)
    end
    if v ~= amount then
        return v
    end
end)

-- The heal rewrite ----------------------------------------------------------------------------------
-- (healer, receiver, gain): gain is the effective heal, already on the receiver's health.

local function take_raw(k, gain)
    local r = W.raw[k]
    W.raw[k] = nil
    if r and age(r.t) <= 1 and r.heal >= gain then
        return r.heal
    end
    return gain
end

E.on_heal(function(healer, receiver, gain)
    if not healer or not receiver or not gain or gain <= 0 then
        return
    end
    local hk, rk = key(healer), key(receiver)
    local raw = take_raw(rk, gain)
    local over = raw - gain
    local new = gain
    local mine = W.emit > 0

    -- Observers.
    local door = state("door", rk)
    if door and door.shade then
        door.healed = door.healed + gain
        if door.healed >= receiver:GetMaxHealth() * 0.35 then
            door.shade = false
            receiver:RemoveAura(E.SHAPE_ID.w2l_shade or 0)
            tell(receiver, "You are pulled back from death's door.")
        end
    end
    if over > 0 then
        local sa = state("satiation", rk)
        if sa then
            sa.store = math.min(receiver:GetMaxHealth(), sa.store + over)
        end
        local me = state("mercy", rk)
        if me then
            me.store = math.min(receiver:GetMaxHealth(), me.store + over)
        end
        local mh = hk ~= rk and state("mercy", hk)
        if mh then
            mh.store = math.min(healer:GetMaxHealth(), mh.store + over)
        end
    end
    if mine then
        return
    end

    -- Fickle Relic: the heal goes to the most wounded unit nearby instead.
    local fi = state("fickle", hk)
    if fi then
        local moved = math.floor(gain * (1 + fi.bonus))
        new = 0
        later(healer, 1, function(h)
            local best, low
            local list = around(h, 30, "all")
            table.insert(list, h)
            for _, v in ipairs(list) do
                local p = v:GetHealthPct()
                if p < 100 and (not low or p < low) then
                    best, low = v, p
                end
            end
            if best then
                heal(h, best, moved, true)
            end
        end)
        after_heal(receiver, gain, new)
        return new
    end

    -- Equilibrium: the same amount strikes the nearest other unit.
    if state("equilibrium", hk) then
        local skip = { [hk] = true, [rk] = true }
        later(healer, 1, function(h)
            local list = around(h, 30, "foe")
            for _, v in ipairs(around(h, 30, "friend")) do
                if is_player(v) then
                    table.insert(list, v)
                end
            end
            local target = nearest(h, list, skip)
            if target then
                hurt(h, target, gain)
            end
        end)
    end

    local lifeward = state("lifeward", hk) ~= nil
    -- Undead Inversion: the heal hurts instead.
    if not lifeward and state("inversion", rk) then
        local amount, hg = new, healer:GetGUID()
        new = 0
        later(receiver, 1, function(x)
            local h = find(hg, x)
            hurt((h and not h:IsDead()) and h or x, x, amount)
        end)
    end
    -- Mana Dye: the partner's heals land stronger, anyone else's hurt.
    local dye = new > 0 and state("dye", rk)
    if dye then
        if dye.partner == hk then
            new = math.floor(new * (1 + dye.bonus))
        else
            local sting = math.floor(new * 0.1)
            new = 0
            later(receiver, 1, function(x) hurt(x, x, sting) end)
        end
    end
    -- Hunger Tax: half is eaten and fed to the applier.
    local tax = new > 0 and state("hunger_tax", rk)
    if tax then
        local half = math.floor(new / 2)
        new = new - half
        if tax.by then
            local by = tax.by
            later(receiver, 1, function(x)
                local b = find(by, x)
                if b and not b:IsDead() then
                    heal(b, b, half, true)
                end
            end)
        end
    end

    if new ~= gain then
        after_heal(receiver, gain, new)
        return new
    end
end)

-- Hooks --------------------------------------------------------------------------------------------

-- The raw size of a heal, before it lands (observe only). Direct heals pass (receiver, healer),
-- ticks (healer, receiver): both units are keyed, the heal hub reads the receiver's.
local function on_heal_received(_, a, b, amount)
    if not amount or amount <= 0 then
        return
    end
    local r = { heal = amount, t = GetCurrTime() }
    if a then
        W.raw[key(a)] = r
    end
    if b then
        W.raw[key(b)] = r
    end
end
RegisterPlayerEvent(71, on_heal_received) -- PLAYER_EVENT_ON_MODIFY_HEAL_RECEIVED
RegisterAllCreatureEvent(12, on_heal_received) -- ALL_CREATURE_EVENT_ON_MODIFY_HEAL_RECEIVED

local function inverted_school(info)
    if not info or info:IsPositive() then
        return false
    end
    local mask = info:GetSchoolMask()
    return math.floor(mask / 8) % 2 == 1 or math.floor(mask / 32) % 2 == 1 -- nature or shadow
end

-- Damage-over-time ticks (caster, target): Dead Water and Jureve Sleep hold them at 0, Undead
-- Inversion turns shadow and poison ticks into heals; every tick is flagged for the damage hub.
local function on_periodic(_, caster, target, damage, info)
    if not target then
        return
    end
    if not info or info:IsPositive() then
        return -- heal-over-time ticks pass here too
    end
    local tk = key(target)
    W.periodic[tk] = GetCurrTime()
    if state("seal_water", tk) or state("sleep", tk) then
        return 0
    end
    if damage and damage > 0 and state("inversion", tk) and inverted_school(info) then
        later(target, 1, function(x) heal(x, x, damage, true) end)
        return 0
    end
end
RegisterPlayerEvent(68, on_periodic) -- PLAYER_EVENT_ON_MODIFY_PERIODIC_DAMAGE_AURAS_TICK
RegisterAllCreatureEvent(9, on_periodic) -- ALL_CREATURE_EVENT_ON_MODIFY_PERIODIC_DAMAGE_AURAS_TICK

-- Direct spell damage (attacker, target): Undead Inversion heals shadow and nature hits.
local function on_spell_damage(_, attacker, target, damage, info)
    if not target or not damage or damage <= 0 then
        return
    end
    if state("inversion", key(target)) and inverted_school(info) then
        later(target, 1, function(x) heal(x, x, damage, true) end)
        return 0
    end
end
RegisterPlayerEvent(70, on_spell_damage) -- PLAYER_EVENT_ON_MODIFY_SPELL_DAMAGE_TAKEN
RegisterAllCreatureEvent(11, on_spell_damage) -- ALL_CREATURE_EVENT_ON_MODIFY_SPELL_DAMAGE_TAKEN

-- Aura ledger, plus Blood Seal's disarm and Dead Water's new wounds.
local function on_aura_apply(_, unit, aura)
    if not unit or not aura then
        return
    end
    ledger_add(unit, aura)
    local k = key(unit)
    local seal, water = state("seal", k), state("seal_water", k)
    if not seal and not water then
        return
    end
    local info = GetSpellInfo(aura:GetAuraId())
    if not info then
        return
    end
    if seal and info:HasAura(67) then
        later(unit, 1, function(x)
            cast(x, "w2l_seal_stun", 0, 3000)
            tell(x, "Your blood seal is severed from your weapon.")
        end)
    end
    if water and harmful_periodic(info) and not water.held[aura:GetAuraId()] then
        water.held[aura:GetAuraId()] = aura:GetDuration()
    end
end
RegisterPlayerEvent(64, on_aura_apply) -- PLAYER_EVENT_ON_AURA_APPLY
RegisterAllCreatureEvent(5, on_aura_apply) -- ALL_CREATURE_EVENT_ON_AURA_APPLY

local function on_aura_remove(_, unit, aura, mode)
    if not unit or not aura then
        return
    end
    ledger_remove(unit, aura)
    local eff = W.cancel[aura:GetAuraId()]
    if eff and mode == REMOVE_CANCEL then
        local k = key(unit)
        if state(eff, k) then
            later(unit, 1, function(x) finish(eff, k, x, "cancel") end)
        end
    end
end
RegisterPlayerEvent(67, on_aura_remove) -- PLAYER_EVENT_ON_AURA_REMOVE
RegisterAllCreatureEvent(8, on_aura_remove) -- ALL_CREATURE_EVENT_ON_AURA_REMOVE

-- A player's cast counts as acting for Scheherazade's Night.
RegisterPlayerEvent(5, function(_, player) -- PLAYER_EVENT_ON_SPELL_CAST
    local sc = player and state("schehe", key(player))
    if sc then
        sc.last = GetCurrTime()
    end
end)

-- Resurrection gate: True Death (only at the own corpse) and Stone Wall (no one within 20 yd);
-- Undying Anchor lets everything through. ALE calls this hook with CallAllFunctionsBool and a
-- default of FALSE (ALE::CanPlayerResurrect): returning nothing (or failing) refuses the
-- resurrection for every player on the server, so this always returns an explicit boolean and
-- allows on any error.
RegisterPlayerEvent(59, function(_, player) -- PLAYER_EVENT_ON_CAN_RESURRECT
    if not player then
        return true
    end
    local ok, blocked = pcall(rise_blocked, player)
    if not ok then
        log("resurrection gate failed (allowed): " .. tostring(blocked))
        return true
    end
    return not blocked
end)

RegisterPlayerEvent(73, function(_, player) -- PLAYER_EVENT_ON_RELEASED_GHOST
    if player and state("xolo_dead", key(player)) then
        xolo_release(player)
    end
end)

-- Login: give back abilities a Finger Tithe still holds (logout, or the server stopped before it
-- ended). Also run once at load for players already online: a Lua reload drops every state and
-- timer, so their tithe would otherwise wait for the next login.
local function tithe_recover(player)
    local q = CharDBQuery("SELECT spell FROM rw_alch2_w2_tithe WHERE guid = " .. player:GetGUIDLow())
    if not q then
        return
    end
    local spells = {}
    repeat
        table.insert(spells, q:GetUInt32(0))
    until not q:NextRow()
    tithe_restore(player, spells)
    tell(player, "An old tithe is lifted: your abilities return.")
end

RegisterPlayerEvent(3, function(_, player) -- PLAYER_EVENT_ON_LOGIN
    tithe_recover(player)
end)

do
    local ok, err = pcall(function()
        for _, p in ipairs(GetPlayersInWorld() or {}) do
            tithe_recover(p)
        end
    end)
    if not ok then
        log("finger tithe: recovery at load failed: " .. tostring(err))
    end
end

-- Logout: every state of this player ends now (its undo runs while the player is at hand).
RegisterPlayerEvent(4, function(_, player) -- PLAYER_EVENT_ON_LOGOUT
    local k = key(player)
    local mine = {}
    for eff, t in pairs(W.S) do
        if t[k] then
            table.insert(mine, eff)
        end
    end
    for _, eff in ipairs(mine) do
        finish(eff, k, player, "logout")
    end
    W.ledger[k], W.raw[k], W.periodic[k], W.died[k], W.rake[k] = nil, nil, nil, nil, nil
end)

-- Sweep: once a minute, drop state whose unit is gone (despawned creatures never end theirs). A
-- player still online whose end timer was lost gets its undo now (Finger Tithe's ability back).
CreateLuaEvent(function()
    local ok, err = pcall(function()
        for eff, t in pairs(W.S) do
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
        for k, l in pairs(W.ledger) do
            for id, at in pairs(l) do
                if id ~= "n" and age(at) > 2 * 3600000 then
                    l[id] = nil
                    l.n = l.n - 1
                end
            end
            if l.n <= 0 then
                W.ledger[k] = nil
            end
        end
        W.raw, W.periodic = {}, {}
        for _, name in ipairs({ "fake", "died", "tithe_cd", "purge_cd" }) do
            for k, at in pairs(W[name]) do
                local t = type(at) == "table" and at.t or at
                if age(t) > 120000 then
                    W[name][k] = nil
                end
            end
        end
        for k, r in pairs(W.rake) do
            if age(r.t) > 100000 then
                W.rake[k] = nil
            end
        end
    end)
    if not ok then
        log("sweep failed: " .. tostring(err))
    end
end, 60000, 0)

-- The applier: area uses and oils stamp the user's GUID on the brew they pass on (see the header).
if not E.w2_life_by_stamp then
    E.w2_life_by_stamp = true
    for _, name in ipairs({ "flask", "smoke", "trap", "oil" }) do
        local orig = E[name]
        if type(orig) == "function" then
            E[name] = function(user, brew, ...)
                if user and type(brew) == "table" and not brew.by then
                    brew = setmetatable({ by = user:GetGUID() }, { __index = brew })
                end
                return orig(user, brew, ...)
            end
        end
    end
end

local count = 0
for _ in pairs(W.added) do
    count = count + 1
end
log(string.format("wave 2b (healing, life and death): %d effects, shapes 858300-858370", count))
