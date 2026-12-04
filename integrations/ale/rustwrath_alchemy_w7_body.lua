-- RustWrath alchemy wave 7b: catalog I, Transformation and body.
-- ALE Lua 5.2. The GO+C rows I2, I10, I11 and I43 belong to wave 9 and are omitted.

local E, DATA = RUSTWRATH_ALCHEMY_EFFECTS, RUSTWRATH_ALCHEMY_DATA
local function log(s) PrintInfo("[alchemy w7b] " .. tostring(s)) end
if type(E) ~= "table" or type(DATA) ~= "table" or type(DATA.effects) ~= "table"
    or type(E.define) ~= "function" or type(E.shape) ~= "function" or type(E.cast) ~= "function"
    or type(E.on_damage) ~= "function" then
    log("not loaded: extension API or effect data is missing")
    return
end

local C = {
    BASE = 859500, BYTES2 = 122, FORM_BYTE = 3, TRANSFORM = 56, SHAPESHIFT = 36,
    PHYSICAL = 1, FIRE = 4, NATURE = 8, SHADOW = 32,
    DEBUFF = "(`Attributes` | 67108864 | 2147483648)",
    NOCANCEL = "(`Attributes` | 2147483648)",
    COMBAT_REACH = 0x003C,
    PHYSICAL_IMMUNITY = 40,
}
local F = { state = {}, units = {}, current = nil, gen = 0, added = {}, models = {}, model_ok = {}, failed = {}, critter_ok = {} }

local ROWS = {
 {"swollen_toe","earth","Swollen Toe","Heavy-footed: reduced movement speed and a periodic moving thump staggers nearby hostile units",true},
 {"devolution","life","Devolution","Stages weaken armor and finish by turning the target into a timed ooze",true,"Fixed Form: polymorph immunity"},
 {"moly_root","life","Moly Root","Polymorph immunity; attempted transformations are removed from the target",false},
 {"wolfsbane","life","Wolfsbane","Removes shapeshift and transform auras and suppresses new ones",true},
 {"moonturn","time","Moonturn","Night brings a beast form and strength; day brings a weaker body",false,"Silver Pulse: polymorph immunity"},
 {"solve_et_coagula","cold","Solve et Coagula","Timed water form is immune to physical damage and pacified, then reforms",false,"Coagula: dissolution immunity"},
 {"rokurokubi","life","Rokurokubi","Increased combat reach and increased attackers' critical chance",false},
 {"adze_firefly","light","Adze Firefly","Tiny timed firefly form; the first hit ends it and staggers the target",false},
 {"night_head","shadow","Night Head","Rooted body sends a timed skull helper effect to hostile nearby units",false},
 {"doorway_beast","life","Doorway Beast","Periodic indoor/outdoor checks reroll a timed beast form",false},
 {"beard_bloom","life","Beard Bloom","Growth slows casting and hostile attackers are briefly rooted",true,"Close Shave: growth is harmless"},
 {"throwable_arm","earth","Throwable Arm","Short timed main-hand disarm represents the thrown arm",false},
 {"shape_warp","chaos","Shape Warp","Timed random creature form and shuffled stat aura, rerolled periodically",true,"Shape Anchor: polymorph immunity"},
 {"age_shift","time","Age Shift","Alternates young quick/weak and old slow/frail/mana-rich aura sets",false,"Rewound Wounds: hostile debuffs are shortened"},
 {"unzipped","motion","Unzipped","Existing segmented creature form with high dodge and silence",false},
 {"gilded_curse","earth","Gilded Curse","Slow, root and stun stages; death while gilded awards the killer a coin",true,"Gilded Skin: armor up and slowed"},
 {"spreading_stone","earth","Spreading Stone","Stone stacks slow, then root; stacks decay on their timer",true,"Fleshform: root and slow immunity"},
 {"wish_shape","life","Wish-Shape","Casts, melee hits and movement build energy, speed and attack power",false},
 {"skin_glyph","life","Skin Glyph","Timed feather-fall or claw glyph; water removes it",false},
 {"severed_nerve","decay","Severed Nerve","Random limb impairment: disarm, pacify or root",true},
 {"restriction_trade","law","Restriction Trade","Silence and physical strength; ward trades disarm for stronger spells",true,"Spirit Trade: disarmed and spell damage up"},
 {"lost_control","chaos","Lost Control","Monstrous timed form with stronger damage and reduced defence",true,"Anchored Self: polymorph and charm immunity"},
 {"dragon_blood_awakening","heat","Dragon-Blood Awakening","Fire damage grants temporary scales, glide or fire thorns",false},
 {"wild_mutation","chaos","Wild Mutation","Random timed gills, speed, armor or harmful frail hide",false,"Stable Form: mutations fail"},
 {"slime_doom","decay","Slime Doom","Countdown ends in a timed slime form and silence unless fire clears it",true},
 {"rain_kin","cold","Rain-Kin","Water breathing and swim speed; dry land periodically causes damage",false,"Endless Breath: water breathing"},
 {"paper_body","motion","Paper Body","Side-arc hits miss; frontal and rear hits deal triple damage",false},
 {"boneless","life","Boneless","Root and snare immune but disarmed",false,"Supple: root and snare immunity"},
 {"unlocked_self","motion","Unlocked Self","Extra damage taken; a temporary lock-opening ability is represented by a marker",false,"Sealed: damage taken reduced"},
 {"unmaking_hand","decay","Unmaking Hand","Strikes remove absorb auras; healing received is suppressed",false},
 {"kin_disguise","mind","Kin Disguise","Timed beast disguise approximates the last slain creature kind",false},
 {"analeptic_feast","life","Analeptic Feast","Timed regeneration and stamina benefit represents a corpse feast",false,"Undigestible: allied bodies are untouched"},
 {"stitched_borrowing","decay","Stitched Borrowing","Creature kills build temporary graft strength",false},
 {"bornes_absorption","life","Borne's Absorption","Small nearby critters or totems are consumed for a temporary trait",false},
 {"field_borrower","life","Field Borrower","Nearest beast supplies a temporary speed, armor or detection trait",false,"Unborrowable: borrowing is blocked"},
 {"evolving","life","Evolving","Nearby stronger creatures build timed power stacks",false},
 {"pain_engine","life","Pain Engine","Damage taken builds size and power with a small periodic self-cost",false},
 {"crisis_engine","storm","Crisis Engine","Power rises with nearby attackers and harmful effects",false,"Steady State: nearby enemies weaken"},
 {"hungry_strength","life","Hungry Strength","Hunger builds strength until food or drink resets it",false},
}
for _, r in ipairs(ROWS) do
    if #r[1] > 32 then error("effect id too long: " .. r[1]) end
    if F.added[r[1]] then error("duplicate effect id: " .. r[1]) end
    F.added[r[1]] = true
end
local existing = {}
for _, r in ipairs(DATA.effects) do existing[r.id] = true end
for _, r in ipairs(ROWS) do
    if not existing[r[1]] then
        DATA.effects[#DATA.effects + 1] = { id=r[1], anchor=r[2], name=r[3], effect=r[4], ward=r[6], harmful=r[5] }
    else
        F.added[r[1]] = false
        log("duplicate effect id skipped: " .. r[1])
    end
end

local function query_entries(entries)
    local found = {}
    local ok, q = pcall(WorldDBQuery, "SELECT entry FROM creature_template WHERE entry IN (" .. table.concat(entries, ",") .. ")")
    if ok and q then
        repeat found[q:GetUInt32(0)] = true until not q:NextRow()
    end
    return found
end
local model_entries = { ooze=119, beast=330, water=955, firefly=1547, cloud=1009, skull=16314, worm=15712, gold=17556 }
local available = query_entries({119,330,955,1547,1009,16314,15712,17556})
for name, entry in pairs(model_entries) do if available[entry] then F.models[name] = entry end end

local ALIAS = {
    [100]="w7b_borne_mark", [101]="w7b_young_speed", [102]="w7b_gilded_armor",
    [104]="w7b_borne_mark", [105]="w7b_wish_power", [106]="w7b_borne_mark", [107]="w7b_firefly_scale",
    [108]="w7b_wish_power", [109]="w7b_rain_dry", [110]="w7b_borne_mark", [111]="w7b_wish_power",
    [112]="w7b_young_weak", [113]="w7b_borne_mark", [114]="w7b_wish_power",
}
-- Borrowed Senses is a detection aura: it reuses the engine's own registered STEALTH_DETECT shape
-- (same aura type), never a dummy marker, so one id still means one spell row.
local ALIAS_KEY = { w7b_field_sense = "stealth_detect" }
local function shape(n, key, from, aura, misc, school, name, icon, harmful, set)
    if ALIAS[n] or ALIAS_KEY[key] then
        E.SHAPE_ID[key] = E.SHAPE_ID[ALIAS[n] or ALIAS_KEY[key]]
        return
    end
    local cols = set or {}
    cols.Attributes = harmful and C.DEBUFF or C.NOCANCEL
    E.shape({ id=C.BASE+n, key=key, from=from or E.CLONE.self_aura, aura=aura, misc=misc,
        school=school, set=cols, display={name, icon} })
end
local function marker(n, key, name, icon, bad)
    shape(n, key, E.CLONE.self_aura, 4, 0, nil, name, icon, bad)
end
local function aura(n, key, typ, misc, name, icon, bad, set)
    shape(n, key, E.CLONE.self_aura, typ, misc or 0, nil, name, icon, bad, set)
end
local function form_shape(n, key, model, name, icon, bad)
    if model then shape(n, key, E.CLONE.self_aura, C.TRANSFORM, model, nil, name, icon, bad) end
end

marker(0,"w7b_swollen_mark","Swollen Toe","Ability_Rogue_Trip",true)
aura(1,"w7b_swollen_slow",33,0,"Heavy Foot","Spell_Nature_Slow",true)
marker(2,"w7b_devolution_mark","Devolution","Spell_Shadow_Charm",true)
aura(3,"w7b_devolution_armor",142,C.PHYSICAL,"Devolved Armor","Spell_Shadow_Charm",true)
marker(4,"w7b_moly_ward","Fixed Form","Spell_Holy_Restoration",false)
marker(5,"w7b_wolfsbane_mark","Wolfsbane","Ability_Druid_CatForm",true)
marker(6,"w7b_moonturn_mark","Moonturn","Spell_Nature_MoonGlow",false)
form_shape(7,"w7b_moonturn_form",F.models.beast,"Moon Beast","Ability_Druid_CatForm",false)
aura(8,"w7b_moonturn_power",79,127,"Moon Strength","Spell_Nature_MoonGlow",false)
aura(9,"w7b_moonturn_weak",79,127,"Day Weakness","Spell_Shadow_CurseOfMannoroth",true)
marker(10,"w7b_solve_mark","Solve et Coagula","Spell_Frost_SummonWaterElemental",false)
form_shape(11,"w7b_solve_form",F.models.water,"Liquid Form","Spell_Frost_SummonWaterElemental",false)
aura(12,"w7b_solve_physical",C.PHYSICAL_IMMUNITY,C.PHYSICAL,"Dissolved","Spell_Frost_FrostNova",false)
aura(13,"w7b_solve_pacify",25,0,"Pacified","Spell_Holy_Silence",true)
marker(14,"w7b_reach_mark","Rokurokubi","Ability_Hunter_RunningShot",false)
aura(15,"w7b_attacker_crit",187,0,"Long Reach","Ability_Hunter_RunningShot",true)
marker(16,"w7b_firefly_mark","Adze Firefly","Spell_Nature_WispSplode",false)
form_shape(17,"w7b_firefly_form",F.models.firefly,"Firefly Form","Spell_Nature_WispSplode",false)
aura(18,"w7b_firefly_scale",61,-60,"Tiny","Spell_Nature_WispSplode",false)
marker(22,"w7b_night_mark","Night Head","INV_Misc_Bone_HumanSkull_01",false)
aura(23,"w7b_night_root",26,0,"Rooted Body","Spell_Nature_StrangleVines",true)
aura(19,"w7b_night_bite",3,C.SHADOW,"Night Bite","Spell_Shadow_ShadowWordPain",true)
marker(24,"w7b_door_mark","Doorway Beast","Ability_Hunter_Pet_Bear",false)
marker(25,"w7b_beard_mark","Beard Bloom","Spell_Nature_Thorns",true)
aura(26,"w7b_beard_slow",65,-25,"Wild Beard","Spell_Nature_Slow",true)
marker(27,"w7b_arm_mark","Throwable Arm","Ability_Warrior_Disarm",false)
aura(28,"w7b_arm_disarm",67,0,"Missing Arm","Ability_Warrior_Disarm",true)
marker(29,"w7b_warp_mark","Shape Warp","Spell_Shadow_Metamorphosis",true)
form_shape(30,"w7b_warp_form",F.models.beast,"Warped Form","Spell_Shadow_Metamorphosis",true)
aura(31,"w7b_warp_stats",29,-1,"Shuffled Form","Spell_Shadow_Metamorphosis",true)
aura(32,"w7b_young_scale",61,-35,"Young","Spell_Nature_Rejuvenation",false)
aura(33,"w7b_young_speed",31,30,"Young Stride","Ability_Rogue_Sprint",false)
aura(34,"w7b_young_weak",79,-25,"Young Frailty","Spell_Shadow_CurseOfMannoroth",true)
aura(35,"w7b_old_scale",61,25,"Old","Spell_Shadow_CurseOfMannoroth",false)
aura(36,"w7b_old_slow",33,25,"Old Pace","Spell_Nature_Slow",true)
aura(37,"w7b_old_weak",133,-25,"Old Frailty","Spell_Shadow_CurseOfMannoroth",true)
aura(38,"w7b_old_mana",132,0,"Old Reserve","Spell_Holy_MagicalSentry",false)
form_shape(39,"w7b_unzipped_form",F.models.worm,"Segmented Form","Ability_Hunter_Pet_Worm",false)
aura(40,"w7b_unzipped_dodge",49,40,"Slippery Body","Ability_Rogue_Evasion",false)
aura(41,"w7b_unzipped_silence",27,0,"Unzipped Silence","Spell_Holy_Silence",true)
marker(42,"w7b_gilded_mark","Gilded Curse","Spell_Holy_InnerFire",true)
aura(43,"w7b_gilded_slow",33,30,"Gilded","Spell_Nature_Slow",true)
aura(44,"w7b_gilded_root",26,0,"Gold Statue","Spell_Nature_StrangleVines",true)
aura(45,"w7b_gilded_stun",12,0,"Petrified","Spell_Frost_Stun",true)
aura(46,"w7b_gilded_armor",22,C.PHYSICAL,"Gilded Skin","Spell_Holy_InnerFire",false)
marker(47,"w7b_stone_mark","Spreading Stone","Spell_Nature_StoneClawTotem",true)
aura(48,"w7b_stone_slow",33,35,"Stone","Spell_Nature_Slow",true)
aura(49,"w7b_stone_root",26,0,"Stone Root","Spell_Nature_StrangleVines",true)
marker(50,"w7b_wish_mark","Wish-Shape","Spell_Nature_Regeneration",false)
aura(51,"w7b_wish_energy",35,0,"Caster Graft","Spell_Holy_MagicalSentry",false)
aura(52,"w7b_wish_speed",31,0,"Runner Graft","Ability_Rogue_Sprint",false)
aura(53,"w7b_wish_power",79,127,"Fighter Graft","Ability_Warrior_BattleShout",false)
marker(54,"w7b_glyph_mark","Skin Glyph","Spell_Holy_FlashHeal",false)
aura(55,"w7b_glyph_wings",105,0,"Wing Glyph","Spell_Magic_FeatherFall",false)
aura(56,"w7b_glyph_claws",79,127,"Claw Glyph","Ability_Druid_Rake",false)
marker(57,"w7b_nerve_mark","Severed Nerve","Ability_Warrior_Disarm",true)
aura(58,"w7b_nerve_disarm",67,0,"Dead Arm","Ability_Warrior_Disarm",true)
aura(59,"w7b_nerve_pacify",25,0,"Dead Arm","Spell_Holy_Silence",true)
aura(60,"w7b_nerve_root",26,0,"Dead Leg","Spell_Nature_StrangleVines",true)
marker(61,"w7b_trade_mark","Restriction Trade","Spell_Shadow_Metamorphosis",true)
aura(62,"w7b_trade_silence",27,0,"Muted","Spell_Holy_Silence",true)
aura(63,"w7b_trade_power",79,127,"Physical Might","Ability_Warrior_BattleShout",false)
aura(64,"w7b_trade_ward",67,0,"Spirit Trade","Ability_Warrior_Disarm",false)
marker(65,"w7b_lost_mark","Lost Control","Spell_Shadow_DemonForm",true)
form_shape(66,"w7b_lost_form",F.models.gold,"Monstrous Form","Spell_Shadow_DemonForm",true)
aura(67,"w7b_lost_power",79,127,"Monstrous Might","Ability_Warrior_BattleShout",true)
marker(68,"w7b_dragon_mark","Dragon-Blood","Spell_Fire_Fire",false)
aura(69,"w7b_dragon_armor",22,C.PHYSICAL,"Dragon Scales","Spell_Fire_FireArmor",false)
aura(70,"w7b_dragon_glide",105,0,"Dragon Glide","Spell_Magic_FeatherFall",false)
aura(71,"w7b_dragon_thorns",15,C.FIRE,"Dragon Heat","Spell_Fire_Fire",false)
marker(72,"w7b_mutation_mark","Wild Mutation","Spell_Nature_EarthBindTotem",false)
aura(73,"w7b_mutation_gills",82,0,"Gills","Spell_Shadow_DemonBreath",false)
aura(74,"w7b_mutation_speed",31,35,"Quick Hide","Ability_Rogue_Sprint",false)
aura(75,"w7b_mutation_armor",22,C.PHYSICAL,"Shell Hide","Spell_Nature_StoneSkinTotem",false)
aura(76,"w7b_mutation_bad",87,127,"Frail Hide","Spell_Shadow_CurseOfMannoroth",true)
marker(77,"w7b_slime_mark","Slime Doom","Ability_Creature_Poison_05",true)
form_shape(78,"w7b_slime_form",F.models.ooze,"Slime Form","Ability_Creature_Poison_05",true)
aura(79,"w7b_slime_silence",27,0,"Slime Mute","Spell_Holy_Silence",true)
marker(80,"w7b_rain_mark","Rain-Kin","Ability_Warrior_ShieldWall",false)
aura(81,"w7b_rain_breath",82,0,"Water Breathing","Spell_Shadow_DemonBreath",false)
aura(82,"w7b_rain_swim",58,35,"Swift Swim","Ability_Druid_AquaticForm",false)
aura(83,"w7b_rain_dry",3,C.NATURE,"Drying","Ability_Creature_Poison_01",true)
marker(84,"w7b_paper_mark","Paper Body","INV_Misc_Note_01",false)
marker(85,"w7b_boneless_mark","Boneless","Spell_Nature_EarthBindTotem",false)
aura(86,"w7b_boneless_immune",77,7,"Boneless","Spell_Nature_EarthBindTotem",false)
aura(87,"w7b_boneless_disarm",67,0,"Weaponless","Ability_Warrior_Disarm",true)
marker(88,"w7b_unlocked_mark","Unlocked Self","Ability_Rogue_LockPicking",false)
aura(89,"w7b_unlocked_taken",87,127,"Open Self","Spell_Shadow_CurseOfSargeras",true)
aura(90,"w7b_sealed_taken",87,127,"Sealed","Spell_Holy_Retribution",false)
marker(91,"w7b_unmaking_mark","Unmaking Hand","Spell_Shadow_ShadowWordPain",false)
aura(92,"w7b_unmaking_heal",136,-100,"Cannot Mend","Spell_Shadow_Charm",true)
marker(93,"w7b_kin_mark","Kin Disguise","Ability_Hunter_Pet_Cat",false)
form_shape(94,"w7b_kin_form",F.models.beast,"Borrowed Kin","Ability_Hunter_Pet_Cat",false)
marker(95,"w7b_feast_mark","Analeptic Feast","INV_Misc_Food_15",false)
aura(96,"w7b_feast_regen",116,25,"Feast Graft","Spell_Nature_Rejuvenation",false)
marker(97,"w7b_stitched_mark","Stitched Borrowing","INV_Misc_Bandage_12",false)
aura(98,"w7b_stitched_power",79,0,"Graft Strength","Spell_Nature_Strength",false)
marker(99,"w7b_borne_mark","Borne's Absorption","Spell_Nature_Regeneration",false)
marker(100,"w7b_field_mark","Field Borrower","Ability_Hunter_Pet_Wolf",false)
aura(101,"w7b_field_speed",31,35,"Borrowed Speed","Ability_Rogue_Sprint",false)
aura(102,"w7b_field_armor",22,C.PHYSICAL,"Borrowed Shell","Spell_Nature_StoneSkinTotem",false)
aura(103,"w7b_field_sense",17,0,"Borrowed Senses","Spell_Holy_MindVision",false)
marker(104,"w7b_evolve_mark","Evolving","Spell_Nature_Regeneration",false)
aura(105,"w7b_evolve_power",79,0,"Evolving","Ability_Warrior_BattleShout",false)
marker(106,"w7b_pain_mark","Pain Engine","Spell_Shadow_LifeDrain",false)
aura(107,"w7b_pain_scale",61,0,"Pain Growth","Spell_Nature_Strength",false)
aura(108,"w7b_pain_power",79,0,"Pain Power","Ability_Warrior_BattleShout",false)
aura(109,"w7b_pain_cost",3,C.SHADOW,"Pain Cost","Spell_Shadow_ShadowWordPain",true)
marker(110,"w7b_crisis_mark","Crisis Engine","Spell_Shadow_Metamorphosis",false)
aura(111,"w7b_crisis_power",79,0,"Crisis Power","Ability_Warrior_BattleShout",false)
aura(112,"w7b_crisis_weak",79,0,"Steady State","Spell_Nature_Slow",true)
marker(113,"w7b_hungry_mark","Hungry Strength","INV_Misc_Food_15",false)
aura(114,"w7b_hungry_power",79,0,"Hungry Strength","Ability_Warrior_BattleShout",false)

local function k(u) return tostring(u:GetGUID()) end
local function player(u) return u and u:GetTypeId() == 4 end
local function creature(u) return u and u:GetTypeId() == 3 end
local function active(u, id) local s=F.state[k(u)]; return s and s[id] end
local function alive(u) return u and not u:IsDead() end
local function span(ms) return math.max(1000, math.min(math.floor(ms or 30000), 600000)) end
-- A harmful control (root, silence, disarm, pacify, stun) never lasts longer than this, so no brew
-- can lock a player for a whole long effect; the effect's other parts keep their full duration.
local CONTROL_MS = 8000
local function ctl(ms) return math.min(span(ms), CONTROL_MS) end
-- A price paid by the unit itself: health is lowered directly and stops at 1, so it never kills and
-- never crosses the shared damage hub (another wave cannot turn it lethal).
local function hurt(u, amount)
    amount=math.floor((amount or 0)+0.5)
    if not alive(u) or amount<1 then return 0 end
    local hp=u:GetHealth()
    if hp<=1 then return 0 end
    amount=math.min(amount, hp-1)
    u:SetHealth(hp-amount)
    return amount
end
-- Neither a quest creature nor an owned pet/summon/totem may be consumed (cached per entry).
local function critter_ok(entry)
    local v=F.critter_ok[entry]
    if v~=nil then return v end
    local q=WorldDBQuery(string.format("SELECT 1 FROM creature_template WHERE entry = %d AND KillCredit1 = 0 "
        .. "AND KillCredit2 = 0 AND ScriptName = '' AND AIName = '' AND npcflag = 0 AND `rank` = 0", entry))
    v=q~=nil
    if v and WorldDBQuery(string.format("SELECT 1 FROM quest_template WHERE RequiredNpcOrGo1 = %d OR "
        .. "RequiredNpcOrGo2 = %d OR RequiredNpcOrGo3 = %d OR RequiredNpcOrGo4 = %d LIMIT 1", entry, entry,
        entry, entry)) then v=false end
    if v and WorldDBQuery("SELECT 1 FROM creature_onkill_reputation WHERE creature_id = " .. entry
        .. " LIMIT 1") then v=false end
    F.critter_ok[entry]=v
    return v
end
local function form(u) return (u:GetByteValue(C.BYTES2, C.FORM_BYTE) or 0) ~= 0 end
local function boss(u) return creature(u) and (u:IsWorldBoss() or u:IsDungeonBoss()) end
local function can_morph(u, own)
    if not alive(u) or boss(u) or u:IsMounted() or form(u) or u:GetVehicleKit() then return false end
    if u:GetDisplayId() ~= u:GetNativeDisplayId() and not u:HasAura(own) then return false end
    return true
end
local function cast(u, key, amount, ms)
    if not E.SHAPE_ID[key] then return false end
    local ok=E.cast(u, key, amount or 0, span(ms))
    if ok and F.current and F.current.u==u then
        F.current.s.shapes[key]=true
    end
    return ok
end
local function mark(u, n, ms, amount) return cast(u, "w7b_" .. n, amount or 0, ms) end
local function morph(u, st, key, ms)
    if cast(u,key,0,ms) then st.form=key; return true end
    return false
end
local function clear_shapes(u)
    for id=0,99 do u:RemoveAura(C.BASE + id) end
end
local function drop(u, id)
    local s=F.state[k(u)]; if s then s[id]=nil; if not next(s) then F.state[k(u)]=nil; F.units[k(u)]=nil end end
end
local function owned_shape(u, id)
    local all=F.state[k(u)]
    if not all then return true end
    for _,s in pairs(all) do
        if s.marker and E.SHAPE_ID[s.marker]==id then return false end
        if s.form and E.SHAPE_ID[s.form]==id then return false end
        for key in pairs(s.shapes or {}) do if E.SHAPE_ID[key]==id then return false end end
    end
    return true
end
local function finish(u, id)
    local s=active(u,id); if not s then return end
    s.finishing=true; s.until_=0
    local marker_id=s.marker and E.SHAPE_ID[s.marker]
    local form_id=s.form and E.SHAPE_ID[s.form]
    local owned={}
    for key in pairs(s.shapes or {}) do owned[#owned+1]=E.SHAPE_ID[key] end
    drop(u,id)
    if marker_id and owned_shape(u,marker_id) then u:RemoveAura(marker_id) end
    if form_id and owned_shape(u,form_id) then u:RemoveAura(form_id) end
    for _,shape_id in ipairs(owned) do if shape_id and owned_shape(u,shape_id) then u:RemoveAura(shape_id) end end
    if id=="solve_et_coagula" and alive(u) then cast(u,"w7b_solve_pacify",0,1500) end
    if id=="slime_doom" and alive(u) then
        if F.models.ooze and can_morph(u,E.SHAPE_ID.w7b_slime_mark) then morph(u,s,"w7b_slime_form",5000) end
        cast(u,"w7b_slime_silence",1,5000)
    end
end
local function begin(u, id, ms, init)
    if not alive(u) then return end
    local all=F.state[k(u)] or {}; F.state[k(u)]=all; F.units[k(u)]=u
    F.gen=F.gen+1
    local s={gen=F.gen,until_=GetCurrTime()+span(ms),tick=0,shapes={}}; all[id]=s
    if init then init(s) end
    local gen=s.gen
    u:RegisterEvent(function(event,_,_,x)
        local cur=active(x,id)
        if not cur or cur.gen~=gen then x:RemoveEventById(event); return end
        cur.tick=cur.tick+1
        if not alive(x) or GetCurrTime()>=cur.until_ then finish(x,id); x:RemoveEventById(event); return end
        if cur.run then
            local previous=F.current; F.current={u=x,s=cur}
            cur.run(x,cur,cur.ward)
            F.current=previous
        end
    end,1000,0)
    return s
end
local function hostile_list(u, range)
    local out={}
    for _,v in ipairs(u:GetUnfriendlyUnitsInRange(range) or {}) do
        if alive(v) and not boss(v) and (not v.GetTypeId or v:GetTypeId()~=3 or not v:IsTrigger()) then out[#out+1]=v end
    end
    return out
end
local function ward_allowed(u, brew)
    if not brew or not brew.by then return true end
    local brewer=GetPlayerByGUID(brew.by)
    if not brewer then return false end
    if k(brewer)==k(u) then return true end
    for _, ally in ipairs(brewer:GetFriendlyUnitsInRange(500) or {}) do
        if k(ally)==k(u) then return true end
    end
    return false
end
-- Does this brew carry the Ward modifier?
local function warded(b)
    for _, e in ipairs((b and b.effects) or {}) do
        if e.kind == "modifier" and e.id == "ward" then return true end
    end
    return false
end
local function safe_apply(id, fn, ward)
    if not F.added[id] then return end
    -- Under Ward a splash reaches foes too: nothing of this file lands on a unit outside the
    -- brewer's side then, so no helpful form lands on a foe either (review bug 10).
    E.define(id,function(u,s,a,ms,b)
            if warded(b) and not ward_allowed(u,b) then return end
            local ok,e=pcall(fn,u,s,a,ms,b,false); if not ok and not F.failed[id] then F.failed[id]=true; log(id..": "..e) end
        end,
        ward and function(u,s,a,ms,b) if not ward_allowed(u,b) then return end; local ok,e=pcall(fn,u,s,a,ms,b,true); if not ok and not F.failed[id] then F.failed[id]=true; log(id.." ward: "..e) end end or nil)
end

local function pulse(u,id,markn,ms,fn,ward)
    local s=begin(u,id,ms,function(st) st.s=0; st.marker="w7b_"..markn; st.ward=ward; mark(u,markn,ms) end)
    if not s then return end
    s.run=fn
    local previous=F.current; F.current={u=u,s=s}
    fn(u,s,ward)
    F.current=previous
end

safe_apply("swollen_toe",function(u,s,a,ms)
    pulse(u,"swollen_toe","swollen_mark",ms,function(x,st) cast(x,"w7b_swollen_slow",-math.min(60,s*5),ms); st.s=s end)
end)
safe_apply("devolution",function(u,s,a,ms,b,ward)
    pulse(u,"devolution","devolution_mark",ms,function(x,st)
        if ward then cast(x,"w7b_moly_ward",0,ms); return end
        cast(x,"w7b_devolution_armor",-math.min(100,s*10),ms)
        if s>=5 and F.models.ooze and can_morph(x,E.SHAPE_ID.w7b_devolution_mark) then morph(x,st,"w7b_slime_form",math.min(ms,8000)) end
    end)
end,function() end)
safe_apply("moly_root",function(u,s,a,ms) pulse(u,"moly_root","moly_ward",ms,function(x) cast(x,"w7b_moly_ward",0,ms) end) end)
safe_apply("wolfsbane",function(u,s,a,ms) pulse(u,"wolfsbane","wolfsbane_mark",ms,function() end) end)
safe_apply("moonturn",function(u,s,a,ms,b,ward)
    pulse(u,"moonturn","moonturn_mark",ms,function(x,st)
        if ward then cast(x,"w7b_moly_ward",0,ms); return end
        local h=tonumber(os.date("%H")); local night=h<6 or h>=18
        if night and F.models.beast and can_morph(x,E.SHAPE_ID.w7b_moonturn_mark) then morph(x,st,"w7b_moonturn_form",ms); cast(x,"w7b_moonturn_power",s*4,ms) else if st.form then x:RemoveAura(E.SHAPE_ID[st.form]); st.form=nil end; cast(x,"w7b_moonturn_weak",-s*3,ms) end
    end)
end,function() end)
safe_apply("solve_et_coagula",function(u,s,a,ms,b,ward)
    pulse(u,"solve_et_coagula","solve_mark",ms,function(x,st)
        if ward then return end
        if F.models.water and can_morph(x,E.SHAPE_ID.w7b_solve_mark) then morph(x,st,"w7b_solve_form",ms) end
        cast(x,"w7b_solve_physical",1,ms); cast(x,"w7b_solve_pacify",1,ms)
    end)
end,function() end)
safe_apply("rokurokubi",function(u,s,a,ms)
    -- ALE exposes the public combat-reach field for writes but no getter; use the supported
    -- attacker-crit part and leave the reach field untouched rather than risking bad restoration.
    pulse(u,"rokurokubi","reach_mark",ms,function(x) cast(x,"w7b_attacker_crit",s*5,ms) end)
end)
safe_apply("adze_firefly",function(u,s,a,ms)
    pulse(u,"adze_firefly","firefly_mark",ms,function(x,st)
        if F.models.firefly and can_morph(x,E.SHAPE_ID.w7b_firefly_mark)
            and (not st.form or not x:HasAura(E.SHAPE_ID[st.form])) then
            morph(x,st,"w7b_firefly_form",ms); cast(x,"w7b_firefly_scale",-40,ms)
        end
    end)
end)
safe_apply("night_head",function(u,s,a,ms)
    pulse(u,"night_head","night_mark",ms,function(x,st) for _,v in ipairs(hostile_list(x,6)) do cast(v,"w7b_night_bite",math.max(1,math.floor(a/4)),1500) end; if st.tick==1 then cast(x,"w7b_night_root",1,ctl(ms)) end end)
end)
safe_apply("doorway_beast",function(u,s,a,ms)
    pulse(u,"doorway_beast","door_mark",ms,function(x,st) if F.models.beast and can_morph(x,E.SHAPE_ID.w7b_door_mark) then morph(x,st,"w7b_kin_form",math.min(ms,6000)) end end)
end)
safe_apply("beard_bloom",function(u,s,a,ms,b,ward)
    -- Close Shave (ward): growth is harmless, so the ward form applies nothing at all.
    if ward then return end
    pulse(u,"beard_bloom","beard_mark",ms,function(x,st)
        cast(x,"w7b_beard_slow",-math.min(80,s*5),ms)
        if st.tick%3==1 then for _,v in ipairs(hostile_list(x,3)) do cast(v,"w7b_nerve_root",1,700) end end
    end)
end,function() end)
safe_apply("throwable_arm",function(u,s,a,ms) pulse(u,"throwable_arm","arm_mark",ms,function(x,st) if st.tick>1 then return end; cast(x,"w7b_arm_disarm",1,ctl(math.min(ms,5000))) end) end)
safe_apply("shape_warp",function(u,s,a,ms,b,ward)
    pulse(u,"shape_warp","warp_mark",ms,function(x,st)
        if ward then cast(x,"w7b_moly_ward",0,ms); return end
        if F.models.beast and can_morph(x,E.SHAPE_ID.w7b_warp_mark) then morph(x,st,"w7b_warp_form",math.min(ms,6000)) end
        cast(x,"w7b_warp_stats",math.random(2)==1 and s*4 or -s*4,ms)
    end)
end,function() end)
safe_apply("age_shift",function(u,s,a,ms)
    pulse(u,"age_shift","young_scale",ms,function(x,st)
        if st.tick%10<5 then cast(x,"w7b_young_scale",-35,ms); cast(x,"w7b_young_speed",30,ms); cast(x,"w7b_young_weak",-s*3,ms)
        else cast(x,"w7b_old_scale",25,ms); cast(x,"w7b_old_slow",-25,ms); cast(x,"w7b_old_weak",-s*3,ms); cast(x,"w7b_old_mana",s*3,ms) end
    end)
end)
safe_apply("unzipped",function(u,s,a,ms) pulse(u,"unzipped","unzipped_form",ms,function(x,st) if F.models.worm and can_morph(x,E.SHAPE_ID.w7b_unzipped_form) then cast(x,"w7b_unzipped_form",0,ms) end; cast(x,"w7b_unzipped_dodge",s*5,ms); if st.tick==1 then cast(x,"w7b_unzipped_silence",1,ctl(ms)) end end) end)
safe_apply("gilded_curse",function(u,s,a,ms,b,ward)
    pulse(u,"gilded_curse","gilded_mark",ms,function(x,st)
        if ward then cast(x,"w7b_gilded_armor",s*4,ms); cast(x,"w7b_gilded_slow",-s*3,ms); return end
        -- Slow, then root, then the statue: three bounded stages, never a chained stun for the rest
        -- of a long effect.
        if st.tick<4 then cast(x,"w7b_gilded_slow",-s*4,ms)
        elseif st.tick<8 then cast(x,"w7b_gilded_root",1,ctl(1500))
        elseif st.tick==8 then cast(x,"w7b_gilded_stun",1,ctl(5000)) end
    end)
end,function() end)
safe_apply("spreading_stone",function(u,s,a,ms,b,ward)
    pulse(u,"spreading_stone","stone_mark",ms,function(x,st) if ward then cast(x,"w7b_boneless_immune",1,ms) else local n=math.min(8,math.floor(st.tick/2)); cast(x,"w7b_stone_slow",-n*s,ms); if n>=6 and st.tick%4==0 then cast(x,"w7b_stone_root",1,ctl(1500)) end end end)
end,function() end)
safe_apply("wish_shape",function(u,s,a,ms) pulse(u,"wish_shape","wish_mark",ms,function(x) cast(x,"w7b_wish_energy",s*3,ms); cast(x,"w7b_wish_speed",s*2,ms); cast(x,"w7b_wish_power",s*2,ms) end) end)
safe_apply("skin_glyph",function(u,s,a,ms) pulse(u,"skin_glyph","glyph_mark",ms,function(x) if x:IsInWater() then finish(x,"skin_glyph") else if math.random(2)==1 then cast(x,"w7b_glyph_wings",1,ms) else cast(x,"w7b_glyph_claws",s*3,ms) end end end) end)
safe_apply("severed_nerve",function(u,s,a,ms) pulse(u,"severed_nerve","nerve_mark",ms,function(x,st) if st.tick>1 then return end; local n=math.random(3); cast(x,n==1 and "w7b_nerve_disarm" or n==2 and "w7b_nerve_pacify" or "w7b_nerve_root",1,ctl(math.min(ms,5000))) end) end)
safe_apply("restriction_trade",function(u,s,a,ms,b,ward) pulse(u,"restriction_trade","trade_mark",ms,function(x,st) if ward then cast(x,"w7b_trade_ward",1,ctl(ms)); cast(x,"w7b_trade_power",s*5,ms) else if st.tick==1 then cast(x,"w7b_trade_silence",1,ctl(ms)) end; cast(x,"w7b_trade_power",s*5,ms) end end) end,function() end)
safe_apply("lost_control",function(u,s,a,ms,b,ward) pulse(u,"lost_control","lost_mark",ms,function(x,st) if ward then cast(x,"w7b_moly_ward",1,ms) else if F.models.gold and can_morph(x,E.SHAPE_ID.w7b_lost_mark) then morph(x,st,"w7b_lost_form",ms) end; cast(x,"w7b_lost_power",s*4,ms) end end) end,function() end)
safe_apply("dragon_blood_awakening",function(u,s,a,ms) pulse(u,"dragon_blood_awakening","dragon_mark",ms,function(x) cast(x,"w7b_dragon_armor",s*4,ms) end) end)
safe_apply("wild_mutation",function(u,s,a,ms,b,ward) pulse(u,"wild_mutation","mutation_mark",ms,function(x) if ward then return end; local n=math.random(4); cast(x,({"w7b_mutation_gills","w7b_mutation_speed","w7b_mutation_armor","w7b_mutation_bad"})[n],s*4,ms) end) end,function() end)
safe_apply("slime_doom",function(u,s,a,ms) pulse(u,"slime_doom","slime_mark",ms,function() end) end)
safe_apply("rain_kin",function(u,s,a,ms,b,ward) pulse(u,"rain_kin","rain_mark",ms,function(x,st) cast(x,"w7b_rain_breath",1,ms); cast(x,"w7b_rain_swim",s*5,ms); if not ward and not x:IsInWater() then hurt(x, math.max(1, math.floor(a/5))) end end) end,function(u,s,a,ms) cast(u,"w7b_rain_breath",1,ms) end)
safe_apply("paper_body",function(u,s,a,ms) pulse(u,"paper_body","paper_mark",ms,function() end) end)
safe_apply("boneless",function(u,s,a,ms,b,ward) pulse(u,"boneless","boneless_mark",ms,function(x,st) cast(x,"w7b_boneless_immune",1,ms); if not ward and st.tick==1 then cast(x,"w7b_boneless_disarm",1,ctl(ms)) end end) end,function() end)
safe_apply("unlocked_self",function(u,s,a,ms,b,ward)
    pulse(u,"unlocked_self","unlocked_mark",ms,function(x)
        if ward then cast(x,"w7b_sealed_taken",-s*4,ms) else cast(x,"w7b_unlocked_taken",s*4,ms) end
    end)
end,function() end)
safe_apply("unmaking_hand",function(u,s,a,ms) pulse(u,"unmaking_hand","unmaking_mark",ms,function(x) cast(x,"w7b_unmaking_heal",-100,ms) end) end)
safe_apply("kin_disguise",function(u,s,a,ms) pulse(u,"kin_disguise","kin_mark",ms,function(x,st) if F.models.beast and can_morph(x,E.SHAPE_ID.w7b_kin_mark) then morph(x,st,"w7b_kin_form",ms) end end) end)
safe_apply("analeptic_feast",function(u,s,a,ms,b,ward) pulse(u,"analeptic_feast","feast_mark",ms,function(x) if not ward then cast(x,"w7b_feast_regen",s*4,ms) end end) end,function() end)
safe_apply("stitched_borrowing",function(u,s,a,ms) pulse(u,"stitched_borrowing","stitched_mark",ms,function(x) cast(x,"w7b_stitched_power",s*3,ms) end) end)
-- Only an unowned wild critter may be consumed: a totem or pet always has an owner (never another
  -- player's), and a creature a quest needs (kill credit, objective, reputation, script, role) is
  -- left alone. One critter per pulse.
safe_apply("bornes_absorption",function(u,s,a,ms) pulse(u,"bornes_absorption","borne_mark",ms,function(x) for _,v in ipairs(x:GetCreaturesInRange(2) or {}) do
    if alive(v) and not boss(v) and v:GetOwner()==nil and v:GetCreatureType()==8 and critter_ok(v:GetEntry()) then
        v:DespawnOrUnsummon(1); cast(x,"w7b_field_sense",s*3,ms); break
    end
end end) end)
safe_apply("field_borrower",function(u,s,a,ms,b,ward) pulse(u,"field_borrower","field_mark",ms,function(x) if ward then return end; local list=x:GetCreaturesInRange(15) or {}; local v=list[1]; if v and v:GetCreatureType()==1 then local n=v:GetCreatureFamily()%3; cast(x,n==0 and "w7b_field_speed" or n==1 and "w7b_field_armor" or "w7b_field_sense",s*4,ms) end end) end,function() end)
safe_apply("evolving",function(u,s,a,ms) pulse(u,"evolving","evolve_mark",ms,function(x,st) for _,v in ipairs(x:GetCreaturesInRange(12) or {}) do if alive(v) and v:GetLevel()>x:GetLevel() then st.s=math.min(10,st.s+1); break end end; cast(x,"w7b_evolve_power",st.s*s,ms) end) end)
safe_apply("pain_engine",function(u,s,a,ms) pulse(u,"pain_engine","pain_mark",ms,function(x,st) cast(x,"w7b_pain_scale",math.min(50,st.s),ms); cast(x,"w7b_pain_power",math.min(60,st.s*2),ms)
    -- The periodic price: direct health loss clamped to 1, never a damage spell (bug 11).
    if st.tick%3==0 then hurt(x, math.max(1, math.floor(a/10))) end end) end)
safe_apply("crisis_engine",function(u,s,a,ms,b,ward)
    pulse(u,"crisis_engine","crisis_mark",ms,function(x)
        local n=0
        for _,v in ipairs(x:GetAttackers() or {}) do if alive(v) then n=n+1 end end
        if ward then
            -- Steady State: the attackers lose power instead of the bearer gaining it.
            local hit=0
            for _,v in ipairs(x:GetAttackers() or {}) do
                if alive(v) and hit<5 then hit=hit+1; cast(v,"w7b_crisis_weak",-math.min(40,s*3),ms) end
            end
            if hit==0 then cast(x,"w7b_sealed_taken",-s*2,ms) end
        else
            cast(x,"w7b_crisis_power",math.min(40,n*s*2),ms)
        end
    end)
end,function() end)
safe_apply("hungry_strength",function(u,s,a,ms) pulse(u,"hungry_strength","hungry_mark",ms,function(x,st) cast(x,"w7b_hungry_power",math.min(70,st.tick*s/2),ms) end) end)

local function on_damage(a,v,damage)
    if not a or not v or damage<=0 then return end
    local st=F.state[k(v)]
    if not st then return end
    if st.paper_body and k(a)~=k(v) and player(v) then
        -- Blows only: a hit from further than a swing counts as normal, so ranged attacks still land.
        if v:GetDistance(a)<=6 then
            local dx,dy=a:GetX()-v:GetX(),a:GetY()-v:GetY()
            -- Lua 5.2 has no two-argument math.atan; atan2 is the portable form.
            local base=math.atan2 and math.atan2(dy,dx) or math.atan(dy,dx)
            local ang=math.abs((base-v:GetO()+math.pi)%(2*math.pi)-math.pi)
            if ang>0.45 and ang<2.69 then return 0 end
            -- Triple is capped below a killing blow on the carrier.
            local cap=math.floor(v:GetMaxHealth()*0.3)
            return math.max(damage, math.min(damage*3, cap))
        end
    end
    if st.pain_engine then st.pain_engine.s=math.min(20,st.pain_engine.s+damage/math.max(1,v:GetMaxHealth())*10) end
    if st.adze_firefly then cast(v,"w7b_nerve_root",1,1500); finish(v,"adze_firefly") end
    if st.unmaking_hand then v:RemoveAura(E.SHAPE_ID.w7b_unmaking_heal) end
    if st.kin_disguise then finish(v,"kin_disguise") end
end
E.on_damage(on_damage)
local function on_spell_damage(_,a,v,damage,info)
    if not a or not v or not info or damage<=0 then return end
    local st=F.state[k(v)]
    if not st then return end
    local mask=info:GetSchoolMask()
    if st.slime_doom and mask==C.FIRE then finish(v,"slime_doom") end
    if st.dragon_blood_awakening and mask==C.FIRE then
        local n=math.random(3)
        cast(v,n==1 and "w7b_dragon_armor" or n==2 and "w7b_dragon_glide" or "w7b_dragon_thorns",st.dragon_blood_awakening.s*4,math.min(6000,st.dragon_blood_awakening.until_-GetCurrTime()))
    end
end
RegisterPlayerEvent(70,on_spell_damage)
RegisterAllCreatureEvent(11,on_spell_damage)
local function on_aura_remove(_,u,a)
    if not u or not a then return end
    local id=a:GetAuraId()
    local st=F.state[k(u)]
    if st and st.adze_firefly and not st.adze_firefly.finishing
        and (id==E.SHAPE_ID.w7b_firefly_form or id==E.SHAPE_ID.w7b_firefly_mark) then
        finish(u,"adze_firefly")
    end
end
RegisterPlayerEvent(67,on_aura_remove)
RegisterAllCreatureEvent(8,on_aura_remove)

local function clear(u)
    if not u then return end
    F.state[k(u)]=nil; F.units[k(u)]=nil; clear_shapes(u)
end
RegisterPlayerEvent(6,function(_,killer,killed) clear(killed) end)
RegisterPlayerEvent(8,function(_,killer,killed) clear(killed) end)
RegisterPlayerEvent(4,function(_,u) clear(u) end)
RegisterPlayerEvent(3,function(_,u) clear(u) end)
RegisterAllCreatureEvent(2,function(_,u) clear(u) end)
RegisterServerEvent(16,function()
    for _,u in pairs(F.units) do pcall(clear,u) end
end)

local function has_any()
    for _,s in pairs(F.state) do if next(s) then return true end end
    return false
end
local function moving(u) return player(u) and u:IsMoving() end
local function tick_unit(u)
    local st=F.state[k(u)]; if not st then return end
    if st.swollen_toe and moving(u) and st.swollen_toe.tick%2==0 then for _,v in ipairs(hostile_list(u,4)) do cast(v,"w7b_nerve_root",1,700) end end
    if st.age_shift and st.age_shift.tick%5==0 then local ms=math.max(1000,st.age_shift.until_-GetCurrTime()); if st.age_shift.tick%10<5 then cast(u,"w7b_young_speed",30,ms) else cast(u,"w7b_old_slow",-25,ms) end end
    if st.rain_kin and not u:IsInWater() then cast(u,"w7b_rain_dry",1,2500) end
end
local function global_tick()
    if not has_any() then return end
    for _,u in ipairs(GetPlayersInWorld() or {}) do if alive(u) then tick_unit(u) end end
end
CreateLuaEvent(function() global_tick() end,1000,0)

local function aura_apply(_,u,a)
    if not u or not a then return end
    local st=F.state[k(u)]; if not st then return end
    local info=GetSpellInfo(a:GetAuraId())
    if (st.moly_root or st.wolfsbane) and info and (info:HasAura(C.TRANSFORM) or info:HasAura(C.SHAPESHIFT)) then u:RemoveAura(a:GetAuraId()) end
end
RegisterPlayerEvent(64,aura_apply)
RegisterAllCreatureEvent(5,aura_apply)

log("loaded " .. tostring(#ROWS) .. " GO/SIMPLIFY rows; shape block 859500-859599; models: " .. tostring(next(F.models) ~= nil))
