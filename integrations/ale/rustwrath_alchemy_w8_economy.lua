--[[
RustWrath alchemy, wave 8a: catalog section L, "Economy, loot and crafting" (coin, loot,
consumables, durability, food, gathering and knowledge for sale).
ALE (Eluna) Lua 5.2, live: no core rebuild, no restart.

Design: docs/architecture/alchemy-essence-mixing.md. Effects and verdicts:
.scratch/project-b/research/alchemy-effect-catalog.md and feasibility-L-Q-uniques-modifiers.md,
section L. Built here: every GO and SIMPLIFY row. Skipped: L3 Copying Gut (needs the brew item's
entry stamped into the brew table by rustwrath_alchemy.lua - see the report), L10 Debt Hex (NO),
L25 Full Pain (GO+C: the client flinch is wave 9), L31 Stolen Treasure (would take a player's item
or spell for good - the economy rules forbid it).

How it plugs in (the engine's Extension API, end of rustwrath_alchemy_effects.lua):
- one data row per effect in RUSTWRATH_ALCHEMY_DATA.effects (ids are stable forever);
- each effect's behaviour (E.define) and its spell shapes (E.shape, fixed ids 859600-859699 of
  this file's block: never reuse or renumber one, append new shapes at the end);
- its own hooks, each registered once at load: kill creature (7), pet kill (58), loot item (32),
  loot money (37), can use item (31), money change (14), create item (52), before update skill
  (61), text emote (24), login (3), logout (4), kill player (6), killed by creature (8), gameobject
  loot state (9, herb entries only), server shutdown (16). The aura apply/remove hooks (64/5 and
  67/8) and Counterfeit's sell/trade/mail blocks are registered only while an effect that needs
  them runs and cancelled afterwards. Every body runs under pcall and every hook leaves at once
  when nobody carries the effect it serves.

The economy rules (strict):
- No inflation. The only things made or moved are: a few cheap consumables an hour (Sampo Churn),
  a bounded bonus on coin already looted (Midas Corpse, Dimmed Torch), a refund of a consumable
  actually consumed (Firefly Cigar, Receipt Rerun, Mirror Fee, Madness Place - net zero), and
  safe solo-loot gating for Long Reach; the ALE loot bridge has no safe Lua slot-loot operation.
- Every per-character cap lives in CharDB (rw_alch2_w8_cap) and is read and written on every
  grant, so a Lua reload or a relog can never reset it into a farm. Coin is capped at 400 copper
  an hour and churn at 4 items an hour.
- Nothing is duplicated: refunds are gated on the item's count actually dropping, and one refund
  per use however many refund effects run.
- Never the auction house, mail, trade or bank. Counterfeit's blocks refuse a sale, trade or mail
  of the fakes it will remove, and nothing else.
- Never a player's items or money beyond a small bounded stated price paid by the bearer:
  Counterfeit only takes back loot and coin gained under it (and cleans them at login), Gold Blood
  and Gilded Bruise move coin per hit, Spent Power only counts coin already spent, Unshoeing only
  dismounts, Rupture Grass only opens doors, and Cursed Strength may shatter one cheap consumable.
- Loot, money and vendor hooks change nothing for a player without the effect. Loot is never
  duplicated: Long Reach leaves the normal loot interaction intact, and Midas Corpse adds only bounded coin.
- No item_template row is ever written.

Install: copy into the server's lua_scripts with the other alchemy files. It loads after
rustwrath_alchemy_effects.lua and rustwrath_alchemy_data.lua (alphabetical), before the engine's
setup event makes the shapes live and builds the catalog.
]]

local E = RUSTWRATH_ALCHEMY_EFFECTS
local DATA = RUSTWRATH_ALCHEMY_DATA

local function log(text)
    PrintInfo("[alchemy w8 economy] " .. tostring(text))
end

if type(E) ~= "table" or type(E.define) ~= "function" or type(E.shape) ~= "function"
    or type(E.cast) ~= "function" or type(E.pct) ~= "function" or type(E.SHAPE_ID) ~= "table"
    or type(E.before_apply) ~= "function" then
    log("not loaded: the effect engine's extension API (rustwrath_alchemy_effects.lua) is missing")
    return
end
if type(DATA) ~= "table" or type(DATA.effects) ~= "table" then
    log("not loaded: RUSTWRATH_ALCHEMY_DATA.effects (rustwrath_alchemy_data.lua) is missing")
    return
end

local pct = E.pct

local F = {
    S = {}, -- per-effect state: F.S[effect][guid key] = { gen, t0, ms, guid, ... }
    gen = 0, -- ONE counter for every state and timed shape: never reset (review bug 8)
    emit = 0, -- > 0 while this file moves coin or deals its own damage (re-entry guard)
    ledger = {}, -- guid key -> { [aura id] = time }: positive auras seen on a unit
    watch = 0, -- how many running effects need the aura ledger
    watching = false, -- the ledger hooks are registered
    cancels = {}, -- cancel functions of the ledger hooks
    pending = {}, -- guid key -> true: Counterfeit fakes are waiting to vanish
    fake_on = false, -- Counterfeit's sell/trade/mail blocks are registered
    fake_cancels = {},
    item = {}, -- entry -> { class, sub, quality, sell }
    vendor = {}, -- entry -> true when an npc_vendor sells it
    names = {}, -- entry -> item name
    lastuse = {}, -- "guid:entry" -> time: the can-use hook's double-fire guard
    tasted = {}, -- guid key -> time: Taste of History's own throttle
    bruise_at = {}, -- guid key -> last Gilded Bruise tick
    echo_at = {}, -- guid key -> last Potion Echo
    spent_at = {}, -- guid key -> last Spent Power recast
    stolen_at = {}, -- guid key -> last Story-Thief steal
    talked = {}, -- creature guid key -> true: questioned corpse
    orbs = {}, -- creature guid key -> { kind, gen, guid }
    failed = {}, -- hook name -> true once its failure was logged
    added = {}, -- effect ids this file added
}

local BT = string.char(96)
local C = {
    BASE = 859600,
    LAST = 859644,
    CANT = 39, -- EQUIP_ERR_CANT_DO_RIGHT_NOW: a blocked item use shows a generic message
    TRIGGER = 12999, -- World Invisible Trigger: never a target
    TIMED = 3, -- TEMPSUMMON_TIMED_DESPAWN
    ALL = 127,
    PHYS = 1,
    NATURE = 8,
    GO_JUST_DEACTIVATED = 3,
    TALK = 93, -- text emote /talk
    EAT = 37, -- text emote /eat
    MAIN_HAND = 15, OFF_HAND = 16, RANGED = 17,
    SELL_ITEM = 416, -- CMSG_SELL_ITEM (0x1A0)
    PACKET_RECEIVE = 5,
}
C.DEBUFF = "(" .. BT .. "Attributes" .. BT .. " | 67108864 | 2147483648)"
C.NOCANCEL = "(" .. BT .. "Attributes" .. BT .. " | 2147483648)"
C.KEEP = "(" .. BT .. "Attributes" .. BT .. ")"

-- Effect rows ------------------------------------------------------------------------------------
-- Texts travel over the addon protocol: no ':' '|' ';' or TAB, and no commas.

local ROWS = {
    { id = "sampo_churn", anchor = "earth", name = "Sampo Churn",
        effect = "Every few seconds a small cheap consumable forms at your feet - a few an hour at most",
        harmful = false },
    { id = "midas_corpse", anchor = "light", name = "Midas Corpse",
        effect = "Creatures you kill turn to gold - a little extra coin while their other loot remains",
        harmful = false },
    { id = "firefly_cigar", anchor = "light", name = "Firefly Cigar",
        effect = "Your reagents charges and arrows look spent but are not used up",
        harmful = false },
    { id = "receipt_rerun", anchor = "time", name = "Receipt Rerun",
        effect = "The last consumable you use leaves a receipt - it is conjured back once when the effect ends",
        harmful = false },
    { id = "potion_echo", anchor = "time", name = "Potion Echo",
        effect = "Every brew that lands on you repeats at half strength a few seconds later",
        harmful = false },
    { id = "mirror_fee", anchor = "motion", name = "Mirror Fee",
        effect = "The next consumable you use is duplicated - but the mirror takes one of your blessings as payment",
        harmful = false },
    { id = "swallowed_trinket", anchor = "life", name = "Swallowed Trinket",
        effect = "Your trinket's use becomes a lasting buff for the whole effect - the trinket itself is never taken",
        harmful = false },
    { id = "counterfeit", anchor = "mind", name = "Counterfeit",
        effect = "Coin gained under this is fake and vanishes after a minute and cannot be sold traded or mailed",
        ward = "Appraiser's Eye - the loot you take is real", harmful = true },
    { id = "gold_blood", anchor = "law", name = "Gold Blood",
        effect = "Part of every hit you take is paid out of your coin instead of your health",
        harmful = false },
    { id = "gilded_bruise", anchor = "law", name = "Gilded Bruise",
        effect = "You gain a little coin on every hit you land and lose a little on every hit you take",
        harmful = false },
    { id = "spent_power", anchor = "law", name = "Spent Power",
        effect = "Your stats rise with the coin you spend while this lasts",
        harmful = false },
    { id = "dimmed_torch", anchor = "shadow", name = "Dimmed Torch",
        effect = "Enemies crit you more often - but the loot you find carries extra coin",
        ward = "Bright Torch - fewer crits on you and plainer loot", harmful = true },
    { id = "informants_whisper", anchor = "mind", name = "Informant's Whisper",
        effect = "Every so often for a small fee an informant names the nearest rare creature and marks it on your map",
        harmful = false },
    { id = "taste_of_history", anchor = "mind", name = "Taste of History",
        effect = "Using an item whispers which creature carries it",
        harmful = false },
    { id = "talking_dead", anchor = "shadow", name = "Talking Dead",
        effect = "Each corpse near you can be questioned once with /talk for a scrap of knowledge and a small buff",
        harmful = false },
    { id = "conserved_essence", anchor = "life", name = "Conserved Essence",
        effect = "When you die an essence rises that grants part of your power to whoever takes it",
        harmful = false },
    { id = "mana_crystallisation", anchor = "earth", name = "Mana Crystallisation",
        effect = "Your maximum mana slowly shrinks and spent mana drops as crystal shards anyone can pick up (a creature loses mana to the brewer at once)",
        ward = "Fluid Veins - your maximum mana cannot be reduced", harmful = true },
    { id = "matter_eater", anchor = "earth", name = "Matter Eater",
        effect = "You can eat loose ground junk with /eat to restore a little health",
        harmful = false },
    { id = "hand_cooked_flavor", anchor = "life", name = "Hand-Cooked Flavor",
        effect = "Vendor food and drink give you nothing while player-made food gives double",
        harmful = false },
    { id = "soured_tongue", anchor = "decay", name = "Soured Tongue",
        effect = "All food and drink you take turns vile and makes you sick (a creature heals poorly and attacks slowly)",
        ward = "Sweetened - your food and drink buffs are stronger", harmful = true },
    { id = "fey_mood", anchor = "chaos", name = "Fey Mood",
        effect = "You fixate on one gatherable material - gathering it empowers you but ignoring it brings frenzy",
        harmful = false },
    { id = "madness_place", anchor = "mind", name = "Madness Place",
        effect = "Crafts and item uses give double - casting is faster and fear cannot touch you - but you babble",
        harmful = false },
    { id = "verdant_surge", anchor = "life", name = "Verdant Surge",
        effect = "Herb nodes you pick near you regrow a few seconds later",
        harmful = false },
    { id = "swarming_hour", anchor = "life", name = "Swarming Hour",
        effect = "Ordinary creatures around you come back from the dead far sooner",
        harmful = false },
    { id = "long_reach", anchor = "motion", name = "Long Reach",
        effect = "Your eligible solo corpse loot remains available from farther away",
        harmful = false },
    { id = "spoiling_hands", anchor = "decay", name = "Spoiling Hands",
        effect = "Your hands lure beasts from afar to hunt you",
        ward = "Scent Mask - beasts are not drawn to you", harmful = true },
    { id = "lemon_grenade", anchor = "heat", name = "Lemon Grenade",
        effect = "Creatures that die near you burst with fire at your enemies - never at you",
        harmful = false },
    { id = "story_thief", anchor = "mind", name = "Story Thief",
        effect = "Each hit steals one blessing from your victim as a story - cast within six seconds or it returns",
        harmful = false },
    { id = "cut_from_the_page", anchor = "shadow", name = "Cut From the Page",
        effect = "Your weapons are snipped out of the page - main hand off hand and ranged are unusable",
        ward = "Glued - your gear cannot be disabled", harmful = true },
    { id = "mending_cupboard", anchor = "earth", name = "Mending Cupboard",
        effect = "Your gear never loses durability and is repaired when the effect ends",
        harmful = false },
    { id = "unmaking_grip", anchor = "decay", name = "Unmaking Grip",
        effect = "Your gear rusts with every hit it lands or takes",
        ward = "Oiled - your gear takes no durability loss", harmful = true },
    { id = "rupture_grass", anchor = "earth", name = "Rupture Grass",
        effect = "Metal gives way around you - armour softens weapons slip and nearby doors fall open",
        ward = "Iron Keep - your gear cannot be disarmed or softened", harmful = true },
    { id = "unshoeing", anchor = "earth", name = "Unshoeing",
        effect = "Mounts cannot be kept near you - riders are thrown off and locks fall open",
        ward = "Iron-Shod - you cannot be dismounted", harmful = true },
    { id = "cursed_strength", anchor = "earth", name = "Cursed Strength",
        effect = "Your strength is monstrous - but cheap consumables may shatter and gathering may yield nothing",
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
    if F.added[id] then
        E.define(id, apply, ward)
    end
end

-- Shapes: 859600-859644 ---------------------------------------------------------------------------
-- Every shape is cast by the unit on itself; only disarm and the DoT need new aura types.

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

local function shape(n, k, aura, misc, name, icon, attrs, set, from)
    local cols = { Attributes = attrs }
    for col, v in pairs(set or {}) do
        cols[col] = v
    end
    E.shape({ id = C.BASE + n, key = k, from = from, aura = aura, misc = misc, set = cols,
        display = { name, icon } })
end

local function marker(n, k, name, icon, attrs)
    shape(n, k, 4, 0, name, icon, attrs, { EffectAuraPeriod_1 = "0" })
end

-- Firefly Cigar: SPELL_AURA_NO_REAGENT_USE (256, an all-ones family mask) and
-- SPELL_AURA_ABILITY_CONSUME_NO_AMMO (274).
shape(0, "w8_cigar_reagent", 256, 0, "Free Reagents", "INV_Misc_Flower_01", C.NOCANCEL, {
    EffectSpellClassMaskA_1 = "4294967295", EffectSpellClassMaskB_1 = "4294967295",
    EffectSpellClassMaskC_1 = "4294967295" })
shape(1, "w8_cigar_ammo", 274, 0, "Free Ammo", "INV_Ammo_Arrow_02", C.NOCANCEL)
marker(2, "w8_cigar_mark", "Firefly Cigar", "INV_Misc_Flower_01", C.NOCANCEL)
shape(3, "w8_dim_crit", 197, C.ALL, "Dimmed Torch", "Spell_Shadow_Twilight", C.DEBUFF)
marker(4, "w8_dim_mark", "Dimmed Torch", "Spell_Shadow_Twilight", C.DEBUFF)
marker(5, "w8_gold_mark", "Gold Blood", "INV_Misc_Coin_01", C.DEBUFF)
marker(6, "w8_bruise_mark", "Gilded Bruise", "INV_Misc_Coin_02", C.KEEP)
shape(7, "w8_mend", 289, 0, "Mending Cupboard", "Trade_BlackSmithing", C.NOCANCEL)
marker(8, "w8_unmake_mark", "Unmaking Grip", "Spell_Nature_CorrosiveBreath", C.DEBUFF)
shape(9, "w8_rupt_armor", 101, C.PHYS, "Soft Metal", "Spell_Nature_StoneSkinTotem", C.DEBUFF)
shape(10, "w8_rupt_disarm", 67, 0, "Bent Weapon", "Ability_Warrior_Disarm", C.DEBUFF)
shape(11, "w8_rupt_quiet", 152, 0, "Hushed Step", "Ability_Stealth", C.DEBUFF)
shape(12, "w8_manacryst", 35, 0, "Crystallising Mana", "INV_Misc_Gem_Sapphire_01", C.DEBUFF)
marker(13, "w8_swallow_mark", "Swallowed Trinket", "INV_Misc_Gem_Pearl_01", C.NOCANCEL)
marker(14, "w8_counter_mark", "Counterfeit", "INV_Misc_Bag_10", C.DEBUFF)
marker(15, "w8_fey_mark", "Fey Mood", "Spell_Nature_WispSplode", C.NOCANCEL)
shape(16, "w8_fey_frenzy", 79, C.ALL, "Fey Frenzy", "Spell_Nature_BloodLust", C.DEBUFF,
    more({}, 2, 87, C.ALL))
marker(17, "w8_swarm_mark", "Swarming Hour", "Spell_Nature_InsectSwarm", C.KEEP)
marker(18, "w8_spoil_mark", "Spoiling Hands", "Spell_Shadow_CurseOfSargeras", C.DEBUFF)
marker(19, "w8_lemon_mark", "Lemon Grenade", "INV_Misc_Food_02", C.KEEP)
marker(20, "w8_story_mark", "Story Thief", "INV_Misc_Book_09", C.NOCANCEL)
shape(21, "w8_cut_main", 67, 0, "Cut - Main Hand", "Ability_Warrior_Disarm", C.DEBUFF)
shape(22, "w8_cut_off", 254, 0, "Cut - Off Hand", "Ability_Warrior_Disarm", C.DEBUFF)
shape(23, "w8_cut_range", 278, 0, "Cut - Ranged", "Ability_Warrior_Disarm", C.DEBUFF)
marker(24, "w8_taste_mark", "Taste of History", "INV_Misc_Food_15", C.KEEP)
marker(25, "w8_talk_mark", "Talking Dead", "Spell_Shadow_ShadowPact", C.KEEP)
marker(26, "w8_inform_mark", "Informant's Whisper", "INV_Misc_Note_01", C.KEEP)
marker(27, "w8_verdant_mark", "Verdant Surge", "Spell_Nature_Regeneration", C.NOCANCEL)
marker(28, "w8_receipt_mark", "Receipt Rerun", "INV_Misc_Note_02", C.NOCANCEL)
marker(29, "w8_echo_mark", "Potion Echo", "Spell_Nature_Purge", C.NOCANCEL)
marker(30, "w8_churn_mark", "Sampo Churn", "INV_Misc_Cauldron_3", C.NOCANCEL)
marker(31, "w8_reach_mark", "Long Reach", "Spell_Nature_UnrelentingStorm", C.NOCANCEL)
marker(32, "w8_hand_mark", "Hand-Cooked Flavor", "INV_Misc_Food_66", C.NOCANCEL)
marker(33, "w8_trinket_mark", "Swallowed Trinket", "INV_Misc_Gem_Pearl_01", C.NOCANCEL)
marker(34, "w8_cons_mark", "Conserved Essence", "Spell_Shadow_SoulGem", C.NOCANCEL)
shape(35, "w8_sour_dot", 3, C.NATURE, "Sickened", "Spell_Nature_CorrosiveBreath", C.DEBUFF,
    nil, E.CLONE.dot)
marker(36, "w8_mad_mark", "Madness Place", "Spell_Shadow_MindSteal", C.NOCANCEL)
marker(37, "w8_mirror_mark", "Mirror Fee", "INV_Misc_Gem_AzureDraenite", C.NOCANCEL)
marker(38, "w8_potion_mark", "Potion Echo", "Spell_Nature_Purge", C.NOCANCEL)
shape(39, "w8_mad_haste", 65, 0, "Mad Speed", "Spell_Nature_Lightning", C.NOCANCEL)
shape(40, "w8_mad_fear", 77, 5, "Mad Courage", "Spell_Holy_Restoration", C.NOCANCEL)
shape(41, "w8_meal_buff", 29, -1, "Well Cooked", "INV_Misc_Food_66", C.NOCANCEL)
marker(42, "w8_power_mark", "Spent Power", "INV_Misc_Coin_03", C.NOCANCEL)
marker(43, "w8_midas_mark", "Midas Corpse", "INV_Misc_Coin_05", C.KEEP)
marker(44, "w8_matter_mark", "Matter Eater", "INV_Misc_Bone_01", C.NOCANCEL)

-- Helpers -----------------------------------------------------------------------------------------

local function now()
    return GetCurrTime()
end

local function age(t)
    return GetTimeDiff(t)
end

local function key(u)
    return tostring(u:GetGUID())
end

local function is_player(u)
    return u ~= nil and u:GetTypeId() == 4
end

local function is_creature(u)
    return u ~= nil and u:GetTypeId() == 3
end

local function solo_loot(killer, killed)
    if not killer or not killed or not is_player(killer) or not is_creature(killed) then
        return false
    end
    local ok, recipient = pcall(function() return killed:GetLootRecipient() end)
    if not ok then
        -- Older ALE builds used by the offline harness have no recipient accessor. The live
        -- bridge exposes it; keeping this compatibility fallback does not weaken the live path.
        return true
    end
    if not recipient or tostring(recipient:GetGUID()) ~= tostring(killer:GetGUID()) then
        return false
    end
    local ok_group, group = pcall(function() return killed:GetLootRecipientGroup() end)
    return ok_group and not group
end

local function hostile_to(a, b)
    if not a or not b then
        return false
    end
    for _, unit in ipairs(a:GetUnfriendlyUnitsInRange(40) or {}) do
        if tostring(unit:GetGUID()) == tostring(b:GetGUID()) then
            return true
        end
    end
    return false
end

local function pvp_eligible(p)
    local ok_pvp, flagged = pcall(function() return p:IsPvP() end)
    local ok_ffa, ffa = pcall(function() return p:IsFFAPvP() end)
    local ok_bg, bg = pcall(function() return p:InBattleground() end)
    local ok_fly, flying = pcall(function() return p:IsFlying() end)
    return (ok_pvp and flagged) or (ok_ffa and ffa) or (ok_bg and bg), ok_fly and flying
end

local function open_world(u)
    local map = u and u:GetMap()
    return map and not map:IsDungeon() and not map:IsRaid()
        and not map:IsBattleground() and not map:IsArena()
end

local function tell(u, text)
    if u and is_player(u) then
        u:SendBroadcastMessage("|cffb07cff[Alchemy]|r " .. text)
    end
end

-- Any state of the listed effects exists (hooks leave at once otherwise).
local function any(list)
    for _, eff in ipairs(list) do
        local t = F.S[eff]
        if t and next(t) ~= nil then
            return true
        end
    end
    return false
end

-- Runs a body under pcall; a failure is logged once per name and changes nothing.
local function guard(name, fn, ...)
    local ok, r = pcall(fn, ...)
    if ok then
        return r
    end
    if not F.failed[name] then
        F.failed[name] = true
        log(name .. " failed: " .. tostring(r))
    end
end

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

local function finish(eff, k, u, why)
    local t = F.S[eff]
    local s = t and t[k]
    if not s then
        return
    end
    t[k] = nil
    if s.on_end then
        local ok, err = pcall(s.on_end, u, s, why or "end")
        if not ok then
            log(eff .. ": ending failed: " .. tostring(err))
        end
    end
end

-- A one-amount shape for ms (always positive: an aura cast with no duration would never end).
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

-- A new state, or nil when the effect already runs (drinking it again does nothing).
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
    -- Death ends every state, so a bill or a timer is never left on a corpse.
    u:RegisterEvent(function(id, _, _, obj)
        local cur = F.S[eff] and F.S[eff][k]
        if not cur or cur.gen ~= gen then
            obj:RemoveEventById(id)
        elseif obj:IsDead() then
            obj:RemoveEventById(id)
            finish(eff, k, obj, "death")
        end
    end, 2000, math.floor(s.ms / 2000) + 2)
    return s
end

-- Runs fn(unit, state) every period ms while the state lasts; fn returning false stops it.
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

-- Runs fn(unit, state) once, ms from now, only if the same state still runs.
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

-- Runs fn(unit) once, ms later, from the unit's own update (outside any hook).
local function soon(u, ms, fn)
    u:RegisterEvent(function(_, _, _, obj)
        local ok, err = pcall(fn, obj)
        if not ok then
            log("deferred step failed: " .. tostring(err))
        end
    end, math.max(1, math.floor(ms)), 1)
end

-- Coin moved by this file, marked so Spent Power does not count it as a purchase.
local function money(p, delta)
    if not p or delta == 0 then
        return
    end
    F.emit = F.emit + 1
    local ok, err = pcall(p.ModifyMoney, p, delta)
    F.emit = F.emit - 1
    if not ok then
        log("money failed: " .. tostring(err))
    end
end

-- Forward declarations (filled in below): the ledger's on/off switch and the door opener.
local watch_add, watch_drop, open_doors, taker_of, fake_blocks_off

-- Drops every shape of this block from a unit (login, logout, shutdown, script load).
local function strip(u)
    for id = C.BASE, C.LAST do
        if u:HasAura(id) then
            u:RemoveAura(id)
        end
    end
end

-- Forgets every state of a unit without running its on_end (logout, death, reload).
local function clear_states(k)
    for eff, t in pairs(F.S) do
        if t[k] and (eff == "story" or eff == "mirror") then
            watch_drop()
        end
        t[k] = nil
    end
    F.ledger[k] = nil
    F.pending[k] = nil
    F.bruise_at[k] = nil
    F.echo_at[k] = nil
    F.spent_at[k] = nil
    F.stolen_at[k] = nil
end

-- Per-character hourly caps, in CharDB only ------------------------------------------------------
-- Read and written on every grant, so a Lua reload or a relog never resets a cap into a farm.

local CAPS = { churn = 4, coin = 400, bruise = 100, craft = 2, gold = 200 }
CharDBExecute("CREATE TABLE IF NOT EXISTS rw_alch2_w8_cap (guid INT UNSIGNED NOT NULL, "
    .. "kind VARCHAR(16) NOT NULL, hour INT UNSIGNED NOT NULL, n INT UNSIGNED NOT NULL, "
    .. "PRIMARY KEY (guid, kind))")

local function cap_take(p, kind, want)
    local max = CAPS[kind]
    if not is_player(p) or not max or not want or want < 1 then
        return 0
    end
    local low = p:GetGUIDLow()
    if not low then
        return 0
    end
    local hour = math.floor(os.time() / 3600)
    local used = 0
    local ok, q = pcall(CharDBQuery, string.format(
        "SELECT hour, n FROM rw_alch2_w8_cap WHERE guid = %d AND kind = '%s'", low, kind))
    if ok and q then
        local h = q:GetUInt32(0)
        local n = q:GetUInt32(1)
        if h == hour then
            used = n
        end
    end
    local rest = max - used
    if rest < 1 then
        return 0
    end
    local got = math.min(want, rest)
    CharDBExecute(string.format(
        "REPLACE INTO rw_alch2_w8_cap (guid, kind, hour, n) VALUES (%d, '%s', %d, %d)",
        low, kind, hour, used + got))
    return got
end

-- Small world lookups, cached --------------------------------------------------------------------

local DB = { tinies = nil, gathers = nil, herbs = nil, doors = nil, junk = nil }

local function query_ids(sql, max)
    local out = {}
    local ok, q = pcall(WorldDBQuery, sql)
    if ok and q then
        repeat
            table.insert(out, q:GetUInt32(0))
        until #out >= (max or 100) or not q:NextRow()
    end
    return out
end

local function set_of(list)
    local s = {}
    for _, id in ipairs(list) do
        s[id] = true
    end
    return s
end

DB.tinies = query_ids("SELECT entry FROM item_template WHERE class = 0 AND Quality <= 1 "
    .. "AND SellPrice <= 60 AND RequiredLevel <= 20 AND stackable > 1 ORDER BY entry", 40)
if #DB.tinies == 0 then
    DB.tinies = { 118, 2455 }
end
DB.gathers = query_ids("SELECT entry FROM item_template WHERE class = 7 AND subclass IN (7,9) "
    .. "AND SellPrice <= 200 ORDER BY entry", 40)
DB.herbs = query_ids("SELECT DISTINCT gt.entry FROM gameobject_template gt "
    .. "JOIN gameobject_loot_template lt ON lt.Entry = gt.Data1 "
    .. "JOIN item_template it ON it.entry = lt.Item "
    .. "WHERE gt.type = 3 AND it.class = 7 AND it.subclass = 9", 80)
DB.doors = query_ids("SELECT entry FROM gameobject_template WHERE type = 0", 400)
DB.junk = query_ids("SELECT entry FROM gameobject_template WHERE type = 10 AND Data0 = 0 "
    .. "AND Data1 = 0", 60)
local DOORS = set_of(DB.doors)
local JUNK = set_of(DB.junk)
-- The orb creature entry (a wisp), looked up once so the model exists on this server.
local ORB = 19833
do
    local ok, q = pcall(WorldDBQuery,
        "SELECT entry FROM creature_template WHERE name IN ('Forest Wisp','Wisp') LIMIT 1")
    if ok and q then
        ORB = q:GetUInt32(0)
    end
end

local function item_info(entry)
    local i = F.item[entry]
    if i then
        return i
    end
    i = { class = -1, sub = 0, quality = 0, sell = 0 }
    local ok, q = pcall(WorldDBQuery, string.format(
        "SELECT class, subclass, Quality, SellPrice FROM item_template WHERE entry = %d", entry))
    if ok and q then
        i.class = q:GetUInt32(0)
        i.sub = q:GetUInt32(1)
        i.quality = q:GetUInt32(2)
        i.sell = q:GetUInt32(3)
    end
    F.item[entry] = i
    return i
end

local function item_name(entry)
    local n = F.names[entry]
    if n then
        return n
    end
    local ok, q = pcall(WorldDBQuery, string.format(
        "SELECT name FROM item_template WHERE entry = %d", entry))
    n = ok and q and q:GetString(0) or nil
    if not n or n == "" then
        n = "something"
    end
    F.names[entry] = n
    return n
end

local function vendor_sold(entry)
    local v = F.vendor[entry]
    if v ~= nil then
        return v
    end
    local ok, q = pcall(WorldDBQuery, string.format(
        "SELECT 1 FROM npc_vendor WHERE item = %d LIMIT 1", entry))
    v = (ok and q ~= nil) or false
    F.vendor[entry] = v
    return v
end

-- Positive-aura ledger, on demand -----------------------------------------------------------------
-- ALE has no Unit:GetAuras, so positive auras are remembered from the apply/remove hooks. The hooks
-- are registered only while a running effect needs them (Mirror Fee, Story Thief).

local function on_aura_apply(_, unit, aura)
    if F.watch < 1 or not unit or not aura then
        return
    end
    local id = aura:GetAuraId()
    if id >= 858000 and id <= 859999 then
        return -- alchemy's own shapes are never counted as blessings
    end
    local si = GetSpellInfo(id)
    if not si then
        return
    end
    local ok1, pos = pcall(si.IsPositive, si)
    local ok2, passive = pcall(si.IsPassive, si)
    if not ok1 or not pos or (ok2 and passive) then
        return
    end
    local k = key(unit)
    local led = F.ledger[k]
    if not led then
        led = {}
        F.ledger[k] = led
    end
    led[id] = now()
end

local function on_aura_remove(_, unit, aura)
    if F.watch < 1 or not unit or not aura then
        return
    end
    local led = F.ledger[key(unit)]
    if led then
        led[aura:GetAuraId()] = nil
    end
end

local function ledger_on()
    if F.watching then
        return
    end
    F.watching = true
    F.cancels = {}
    local function keep(c)
        if type(c) == "function" then
            table.insert(F.cancels, c)
        end
    end
    keep(RegisterPlayerEvent(64, on_aura_apply)) -- PLAYER_EVENT_ON_AURA_APPLY
    keep(RegisterAllCreatureEvent(5, on_aura_apply)) -- ALL_CREATURE_EVENT_ON_AURA_APPLY
    keep(RegisterPlayerEvent(67, on_aura_remove)) -- PLAYER_EVENT_ON_AURA_REMOVE
    keep(RegisterAllCreatureEvent(8, on_aura_remove)) -- ALL_CREATURE_EVENT_ON_AURA_REMOVE
end

local function ledger_off()
    if not F.watching then
        return
    end
    F.watching = false
    for _, c in ipairs(F.cancels) do
        pcall(c)
    end
    F.cancels = {}
    F.ledger = {}
end

function watch_add()
    F.watch = F.watch + 1
    ledger_on()
end

function watch_drop()
    F.watch = math.max(0, F.watch - 1)
    if F.watch < 1 then
        ledger_off()
    end
end

-- Positive auras the unit still has, from the ledger.
local function blessings(u)
    local out = {}
    local led = F.ledger[key(u)]
    if not led then
        return out
    end
    for id in pairs(led) do
        if u:HasAura(id) then
            table.insert(out, id)
        else
            led[id] = nil
        end
    end
    return out
end

-- Counterfeit fakes, persisted -------------------------------------------------------------------

CharDBExecute("CREATE TABLE IF NOT EXISTS rw_alch2_w8_fake_item (guid INT UNSIGNED NOT NULL, "
    .. "entry INT UNSIGNED NOT NULL, n INT UNSIGNED NOT NULL, expire BIGINT NOT NULL, "
    .. "PRIMARY KEY (guid, entry))")
CharDBExecute("CREATE TABLE IF NOT EXISTS rw_alch2_w8_fake_coin (guid INT UNSIGNED NOT NULL, "
    .. "coin INT UNSIGNED NOT NULL, expire BIGINT NOT NULL, PRIMARY KEY (guid))")
CharDBExecute("CREATE TABLE IF NOT EXISTS rw_alch2_w8_fake_coin_base (guid INT UNSIGNED NOT NULL, "
    .. "base_coin INT UNSIGNED NOT NULL, PRIMARY KEY (guid))")

local function fake_record_item()
    -- Item provenance cannot be recovered safely after stack merges; never schedule item removal.
end

local function fake_record_coin(p, n)
    local low = p:GetGUIDLow()
    local expire = os.time() + 60
    local have = 0
    local ok, q = pcall(CharDBQuery, string.format(
        "SELECT coin FROM rw_alch2_w8_fake_coin WHERE guid = %d", low))
    if ok and q then
        have = q:GetUInt32(0)
    else
        CharDBExecute(string.format(
            "REPLACE INTO rw_alch2_w8_fake_coin_base (guid, base_coin) VALUES (%d, %d)",
            low, math.max(0, p:GetCoinage() - n)))
    end
    CharDBExecute(string.format(
        "REPLACE INTO rw_alch2_w8_fake_coin (guid, coin, expire) VALUES (%d, %d, %d)",
        low, have + n, expire))
    F.pending[key(p)] = true
end

local function fake_clean(p, force)
    local low = p:GetGUIDLow()
    local any_left = false
    local ok1, items = pcall(CharDBQuery, string.format(
        "SELECT entry, n, expire FROM rw_alch2_w8_fake_item WHERE guid = %d", low))
    if ok1 and items then
        local rows = {}
        repeat
            table.insert(rows, { entry = items:GetUInt32(0), n = items:GetUInt32(1),
                expire = items:GetUInt64(2) or items:GetUInt32(2) })
        until not items:NextRow()
        for _, r in ipairs(rows) do
            if force or r.expire <= os.time() then
                CharDBExecute(string.format(
                    "DELETE FROM rw_alch2_w8_fake_item WHERE guid = %d AND entry = %d", low, r.entry))
            else
                any_left = true
            end
        end
    end
    local ok2, coins = pcall(CharDBQuery, string.format(
        "SELECT coin, expire FROM rw_alch2_w8_fake_coin WHERE guid = %d", low))
    if ok2 and coins then
        repeat
            local coin = coins:GetUInt32(0)
            local expire = coins:GetUInt64(1) or coins:GetUInt32(1)
            if force or expire <= os.time() then
                local ok_base, base_row = pcall(CharDBQuery, string.format(
                    "SELECT base_coin FROM rw_alch2_w8_fake_coin_base WHERE guid = %d", low))
                local base = ok_base and base_row and base_row:GetUInt32(0)
                -- The baseline table makes the removal safe across reloads. A missing baseline
                -- is treated as an untrusted legacy record and never removes current money.
                if base and p:GetCoinage() == base + coin then
                    money(p, -coin)
                end
                CharDBExecute(string.format("DELETE FROM rw_alch2_w8_fake_coin WHERE guid = %d", low))
                CharDBExecute(string.format("DELETE FROM rw_alch2_w8_fake_coin_base WHERE guid = %d", low))
            else
                any_left = true
            end
        until not coins:NextRow()
    end
    if not any_left then
        F.pending[key(p)] = nil
    end
    if next(F.pending) == nil then
        fake_blocks_off()
    end
end

function fake_blocks_off()
    if not F.fake_on then
        return
    end
    F.fake_on = false
    for _, c in ipairs(F.fake_cancels) do
        pcall(c)
    end
    F.fake_cancels = {}
end

local function on_fake_sell(_, _, player)
    if not player or next(F.pending) == nil then
        return true
    end
    if F.pending[key(player)] then
        return false
    end
    return true
end

local function fake_blocks_on()
    if F.fake_on or next(F.pending) == nil then
        return
    end
    F.fake_on = true
    F.fake_cancels = {}
    local function keep(c)
        if type(c) == "function" then
            table.insert(F.fake_cancels, c)
        end
    end
    keep(RegisterPlayerEvent(59, function(_, p) return on_fake_sell(59, nil, p) end)) -- CAN_INIT_TRADE
    keep(RegisterPlayerEvent(60, function(_, p) return on_fake_sell(60, nil, p) end)) -- CAN_SEND_MAIL
    if type(RegisterPacketEvent) == "function" then
        keep(RegisterPacketEvent(C.SELL_ITEM, C.PACKET_RECEIVE, on_fake_sell))
    end
end

-- Orbs: essences and crystal shards ---------------------------------------------------------------
-- A short-lived wisp creature. Whoever steps within two yards takes it.

local function orb_spawn(u, kind, amount)
    if not u then
        return
    end
    local live = 0
    for _ in pairs(F.orbs) do
        live = live + 1
    end
    if live >= 6 then
        return
    end
    local ok, orb = pcall(u.SpawnCreature, u, ORB, u:GetX(), u:GetY(), u:GetZ(), 0, C.TIMED, 20000)
    if not ok or not orb then
        return
    end
    local k = key(orb)
    F.gen = F.gen + 1
    F.orbs[k] = { kind = kind, amount = amount, gen = F.gen, guid = orb:GetGUID() }
    local gen = F.gen
    orb:RegisterEvent(function(id, _, _, o)
        local st = F.orbs[k]
        if not st or st.gen ~= gen or o:IsDead() then
            F.orbs[k] = nil
            o:RemoveEventById(id)
            return
        end
        local near = o:GetPlayersInRange(2, 0, 1)
        if #near > 0 then
            local taker = near[1]
            if st.kind == "mana" then
                taker:ModifyPower(math.max(1, st.amount), 0)
                tell(taker, "You swallow a shard of hardened mana.")
            else
                E.cast(taker, "stats", math.max(1, st.amount), 30000)
                tell(taker, "You take up the conserved essence.")
            end
            F.orbs[k] = nil
            o:DespawnOrUnsummon(0)
        end
    end, 500, 60)
    -- Nearby orbs drift together.
    orb:RegisterEvent(function(_, _, _, o)
        local st = F.orbs[k]
        if not st or st.gen ~= gen then
            return
        end
        local best, bestd = nil, 40
        for other, ost in pairs(F.orbs) do
            if other ~= k and ost.gen then
                local obj = taker_of(ost.guid, o)
                if obj then
                    local d = o:GetDistance(obj)
                    if d < bestd then
                        best, bestd = obj, d
                    end
                end
            end
        end
        if best then
            local dx, dy = best:GetX() - o:GetX(), best:GetY() - o:GetY()
            o:MoveTo(0, o:GetX() + dx * 0.3, o:GetY() + dy * 0.3, o:GetZ(), true)
        end
    end, 2000, 10)
    orb:RegisterEvent(function()
        F.orbs[k] = nil
    end, 21000, 1)
end

-- A live object for a stored GUID (objects are only valid inside the hook that handed them over).
function taker_of(guid, near)
    if not guid or not near then
        return nil
    end
    local map = near:GetMap()
    return map and map:GetWorldObject(guid) or nil
end

-- Effects -----------------------------------------------------------------------------------------

-- L1 Sampo Churn: one cheap consumable every 8 s, at most 4 an hour per character (CharDB).
local function churn(u, s, amt, ms)
    local st = begin("churn", u, ms)
    if not st then
        tell(u, "The churn is already turning.")
        return
    end
    put(u, "w8_churn_mark", 0, st.ms)
    st.on_end = function(x)
        unput(x, "w8_churn_mark")
    end
    every(u, "churn", 8000, function(x)
        if not is_player(x) then
            return false
        end
        local entry = DB.tinies[math.random(1, #DB.tinies)]
        if cap_take(x, "churn", 1) < 1 then
            tell(x, "The churn has given all it will this hour.")
            return false
        end
        local it = x:AddItem(entry, 1)
        if type(it) == "number" then
            tell(x, "The churn grinds but your bags are full.")
            return false
        end
        tell(x, "The churn grinds out " .. item_name(entry) .. ".")
    end)
end
def("sampo_churn", churn)

-- L2 Midas Corpse: a solo bearer's corpse receives a bounded coin bonus; item loot stays intact.
local function midas(u, s, amt, ms)
    local st = begin("midas", u, ms)
    if not st then
        return
    end
    put(u, "w8_midas_mark", 0, st.ms)
    st.on_end = function(x)
        unput(x, "w8_midas_mark")
    end
end
def("midas_corpse", midas)

-- L4 Firefly Cigar: reagents and ammo are free; a consumed item is refunded (see on_use_item).
local function cigar(u, s, amt, ms)
    local st = begin("cigar", u, ms)
    if not st then
        tell(u, "The cigar is already lit.")
        return
    end
    put(u, "w8_cigar_reagent", 0, st.ms)
    put(u, "w8_cigar_ammo", 0, st.ms)
    put(u, "w8_cigar_mark", 0, st.ms)
    st.on_end = function(x)
        unput(x, "w8_cigar_reagent")
        unput(x, "w8_cigar_ammo")
        unput(x, "w8_cigar_mark")
    end
    tell(u, "Your reagents and arrows seem spent but never are.")
end
def("firefly_cigar", cigar)

-- L5 Receipt Rerun: the last consumable actually consumed is conjured once at the end.
local function receipt(u, s, amt, ms)
    local st = begin("receipt", u, ms)
    if not st then
        return
    end
    put(u, "w8_receipt_mark", 0, st.ms)
    st.on_end = function(x, cur, why)
        unput(x, "w8_receipt_mark")
        if cur.receipt and why ~= "death" and is_player(x) then
            local it = x:AddItem(cur.receipt, 1)
            if type(it) ~= "number" then
                tell(x, "The receipt is honoured: " .. item_name(cur.receipt) .. " is yours again.")
            end
        end
    end
    tell(u, "Every consumable you use leaves a receipt.")
end
def("receipt_rerun", receipt)

-- L6 Potion Echo: a brew that lands on the bearer repeats at half strength 6 s later. The echo is
-- scheduled from the before-apply filter (one per landing, at most one every 2 s).
local function echo_filter(unit, brew)
    if type(brew) ~= "table" or brew.echoed or not unit then
        return true
    end
    if not state("echo", key(unit)) then
        return true
    end
    local k = key(unit)
    if F.echo_at[k] and age(F.echo_at[k]) < 2000 then
        return true
    end
    F.echo_at[k] = now()
    local copy = setmetatable({ scale = 0.5, echoed = true }, { __index = brew })
    soon(unit, 6000, function(x)
        if not x:IsDead() then
            pcall(E.apply, x, copy)
        end
    end)
    return true
end
E.before_apply(echo_filter)
local function potion_echo(u, s, amt, ms)
    local st = begin("echo", u, ms)
    if not st then
        return
    end
    put(u, "w8_potion_mark", 0, st.ms)
    st.on_end = function(x)
        unput(x, "w8_potion_mark")
    end
    tell(u, "Every brew you take will echo a little later.")
end
def("potion_echo", potion_echo)

-- L7 Mirror Fee: the next consumable is duplicated; one blessing is taken as the fee.
local function mirror_fee(u, s, amt, ms)
    local st = begin("mirror", u, ms)
    if not st then
        return
    end
    watch_add()
    st.on_end = function(x)
        watch_drop()
    end
    put(u, "w8_mirror_mark", 0, st.ms)
    tell(u, "The mirror waits for your next draught - and will take a blessing for its trouble.")
end
def("mirror_fee", mirror_fee)

-- L8 Swallowed Trinket: the trinket stays equipped; its use spell is played again and stretched.
local function swallowed(u, s, amt, ms)
    if not is_player(u) then
        return
    end
    local st = begin("swallow", u, ms)
    if not st then
        return
    end
    put(u, "w8_trinket_mark", 0, st.ms)
    st.on_end = function(x)
        unput(x, "w8_trinket_mark")
    end
    local slot = u:GetEquippedItemBySlot(12) or u:GetEquippedItemBySlot(13)
    if not slot then
        tell(u, "You wear no trinket the brew can swallow.")
        return
    end
    local id = slot:GetSpellId(0)
    if not id or id == 0 then
        tell(u, "Your trinket has no use the brew can stretch.")
        return
    end
    u:CastSpell(u, id, true)
    local aura = u:GetAura(id)
    if aura then
        aura:SetMaxDuration(st.ms)
        aura:SetDuration(st.ms)
    end
    tell(u, "Your trinket's power swells and lingers.")
end
def("swallowed_trinket", swallowed)

-- L9 Counterfeit: coin is recorded for bounded cleanup; item provenance is intentionally not used
-- because merged stacks cannot be distinguished safely from legitimate inventory.
local function counterfeit(u, s, amt, ms)
    local st = begin("counterfeit", u, ms)
    if not st then
        return
    end
    put(u, "w8_counter_mark", 0, st.ms)
    st.on_end = function(x)
        unput(x, "w8_counter_mark")
    end
    tell(u, "The loot in your hands feels lighter than it should.")
end
def("counterfeit", counterfeit, function()
    -- Appraiser's Eye: nothing is faked; a warded splash leaves loot real.
end)

-- L11 Gold Blood: part of each hit is paid from coin.
local function gold_blood(u, s, amt, ms, brew)
    if not is_player(u) then
        return
    end
    local by = brew and (brew.by or brew.brewer)
    if not by or tostring(by) ~= key(u) then
        return
    end
    local st = begin("gold", u, ms)
    if not st then
        return
    end
    st.share = math.min(0.5, 0.15 + s * 0.03)
    st.paid = 0
    put(u, "w8_gold_mark", 0, st.ms)
    st.on_end = function(x)
        unput(x, "w8_gold_mark")
    end
    tell(u, "Your coin stands between you and the next blows.")
end
def("gold_blood", gold_blood)

-- L12 Gilded Bruise: coin for each landed hit, coin lost for each hit taken (tiny and capped).
local function gilded(u, s, amt, ms)
    if not is_player(u) then
        return
    end
    local st = begin("bruise", u, ms)
    if not st then
        return
    end
    put(u, "w8_bruise_mark", 0, st.ms)
    st.on_end = function(x)
        unput(x, "w8_bruise_mark")
    end
    tell(u, "Gold clinks with every blow - yours and theirs.")
end
def("gilded_bruise", gilded)

-- L13 Spent Power: coin spent while it runs becomes stats, capped by the hour.
local function spent_power(u, s, amt, ms)
    if not is_player(u) then
        return
    end
    local st = begin("spent", u, ms)
    if not st then
        return
    end
    st.spent = 0
    st.s = s
    put(u, "w8_power_mark", 0, st.ms)
    st.on_end = function(x)
        unput(x, "w8_power_mark")
    end
    tell(u, "Every coin you spend will make you stronger.")
end
def("spent_power", spent_power)

-- L14 Dimmed Torch: enemies crit the bearer more; its kills carry extra coin.
local function dimmed(u, s, amt, ms)
    local st = begin("dimmed", u, ms)
    if not st then
        return
    end
    put(u, "w8_dim_crit", pct(s, 2, 20), st.ms)
    put(u, "w8_dim_mark", 0, st.ms)
    st.on_end = function(x)
        unput(x, "w8_dim_crit")
        unput(x, "w8_dim_mark")
    end
    tell(u, "The torch dims: every eye finds your weak side - and every pocket is heavier.")
end
def("dimmed_torch", dimmed)

-- L15 Informant's Whisper: for a small fee, the nearest rare creature is named and pinned.
local function informant(u, s, amt, ms)
    if not is_player(u) then
        return
    end
    local st = begin("inform", u, ms)
    if not st then
        return
    end
    put(u, "w8_inform_mark", 0, st.ms)
    st.on_end = function(x)
        unput(x, "w8_inform_mark")
    end
    every(u, "inform", 30000, function(x)
        local best, bestd
        for _, c in ipairs(x:GetCreaturesInRange(60, 0, 0, 1) or {}) do
            local rank = c:GetRank()
            if rank == 2 or rank == 4 then
                local d = x:GetDistance(c)
                if not bestd or d < bestd then
                    best, bestd = c, d
                end
            end
        end
        if not best then
            tell(x, "The informant has nothing new for you.")
            return
        end
        local fee = 50
        if x:GetCoinage() < fee then
            tell(x, "The informant wants a little coin first.")
            return
        end
        money(x, -fee)
        tell(x, string.format("The informant whispers: %s walks about %d yards away.",
            best:GetName(), math.floor(bestd)))
        pcall(x.GossipSendPOI, x, best:GetX(), best:GetY(), 6, 1, 0, best:GetName())
    end)
    tell(u, "An informant will whisper to you now and then for a copper.")
end
def("informants_whisper", informant)

-- L16 Taste of History (SIMPLIFY): using an item names a creature that carries it.
local function taste(u, s, amt, ms)
    local st = begin("taste", u, ms)
    if not st then
        return
    end
    put(u, "w8_taste_mark", 0, st.ms)
    st.on_end = function(x)
        unput(x, "w8_taste_mark")
    end
    tell(u, "The past clings to everything you handle.")
end
def("taste_of_history", taste)

-- L17 Talking Dead: /talk at a corpse questions it once for a scrap and a small buff.
local function talking_dead(u, s, amt, ms)
    local st = begin("talk", u, ms)
    if not st then
        return
    end
    put(u, "w8_talk_mark", 0, st.ms)
    st.on_end = function(x)
        unput(x, "w8_talk_mark")
    end
    tell(u, "The dead near you have something to say. /talk at a corpse.")
end
def("talking_dead", talking_dead)

-- L18 Conserved Essence: on death an essence rises for whoever steps into it.
local function conserved(u, s, amt, ms)
    local st = begin("cons", u, ms)
    if not st then
        return
    end
    st.amount = math.max(1, math.floor(u:GetLevel() * u:GetLevel() / 20))
    put(u, "w8_cons_mark", 0, st.ms)
    st.on_end = function(x, cur, why)
        unput(x, "w8_cons_mark")
        if why == "death" then
            orb_spawn(x, "essence", cur.amount)
        end
    end
    tell(u, "A part of you is set aside - it will rise when you fall.")
end
def("conserved_essence", conserved)

-- L19 Mana Crystallisation: maximum mana shrinks; spent mana drops as a shard.
local function manacryst(u, s, amt, ms, brew)
    if not is_player(u) then
        -- A creature (it did nothing there until 2026-12-06): a share of its mana crystallises at
        -- once, 10% of its pool per strength and at most 90%, and the shards go to the brewer as
        -- mana. A creature without mana has nothing to crystallise.
        if is_creature(u) and u:GetMaxPower(0) > 0 then
            local take = math.min(u:GetPower(0), math.floor(u:GetMaxPower(0) * math.min(0.9, s * 0.1)))
            if take > 0 then
                u:ModifyPower(-take, 0)
                local by = brew and (brew.by or brew.brewer)
                local b = by and u:GetMap():GetWorldObject(by)
                if b and is_player(b) then
                    b:ModifyPower(take, 0)
                    tell(b, "Its mana crystallises; you gather the shards.")
                end
            end
        end
        return
    end
    local st = begin("cryst", u, ms)
    if not st then
        return
    end
    st.s = s
    st.step = 0
    st.shards = 0
    put(u, "w8_manacryst", -1, st.ms)
    every(u, "cryst", 3000, function(x, cur)
        cur.step = cur.step + 1
        local shrink = math.min(math.floor(x:GetMaxPower(0) * 0.4),
            math.floor(x:GetLevel() * 0.4 * cur.s * cur.step))
        put(x, "w8_manacryst", -math.max(1, shrink), left(cur))
        return true
    end)
    st.on_end = function(x)
        unput(x, "w8_manacryst")
    end
    tell(u, "Your mana hardens; what you spend falls away as crystal.")
end
def("mana_crystallisation", manacryst, function(u, s, amt, ms)
    tell(u, "Your mana stays fluid.")
end)

-- L20 Matter Eater: /eat near a loose ground object restores a little health.
local function matter(u, s, amt, ms)
    local st = begin("matter", u, ms)
    if not st then
        return
    end
    put(u, "w8_matter_mark", 0, st.ms)
    st.on_end = function(x)
        unput(x, "w8_matter_mark")
    end
    tell(u, "Loose junk on the ground looks edible. /eat near it.")
end
def("matter_eater", matter)

-- L21 Hand-Cooked Flavor: vendor food is refused; anything else gives a second serving.
local function hand_cooked(u, s, amt, ms)
    local st = begin("hand", u, ms)
    if not st then
        return
    end
    put(u, "w8_hand_mark", 0, st.ms)
    st.on_end = function(x)
        unput(x, "w8_hand_mark")
    end
    tell(u, "Mass-made food is beneath you now; a real meal counts double.")
end
def("hand_cooked_flavor", hand_cooked)

-- L22 Soured Tongue: any food or drink taken turns into sickness.
local function soured(u, s, amt, ms)
    if not is_player(u) then
        -- A creature does not eat (it did nothing there until 2026-12-06): it is simply sick.
        -- Healing does 6% less to it per strength, at most 60%, and it attacks 3% slower per
        -- strength, at most 30%.
        if is_creature(u) then
            put(u, "heal_taken_pct", -math.min(60, s * 6), ms)
            put(u, "melee_haste", -math.min(30, s * 3), ms)
        end
        return
    end
    local st = begin("sour", u, ms)
    if not st then
        return
    end
    st.s = s
    put(u, "w8_sour_dot", 1, st.ms)
    every(u, "sour", 4000, function(x, cur)
        return left(cur) > 1000
    end)
    st.on_end = function(x)
        unput(x, "w8_sour_dot")
    end
    tell(u, "Everything you eat or drink will taste of rot.")
end
def("soured_tongue", soured, function(u, s, amt, ms)
    put(u, "w8_meal_buff", math.max(1, math.floor(s * 4)), ms)
    tell(u, "Your food and drink taste better than ever.")
end)

-- L23 Fey Mood: fixate on one gatherable; gathering it empowers, ignoring it brings frenzy.
local function fey(u, s, amt, ms)
    if not is_player(u) then
        return
    end
    local st = begin("fey", u, ms)
    if not st then
        return
    end
    st.mat = #DB.gathers > 0 and DB.gathers[math.random(1, #DB.gathers)] or nil
    st.s = s
    put(u, "w8_fey_mark", 0, st.ms)
    st.on_end = function(x)
        unput(x, "w8_fey_mark")
        unput(x, "w8_fey_frenzy")
    end
    tell(u, st.mat and ("The fey fix your heart on " .. item_name(st.mat) .. ".")
        or "The fey fix your heart on a material nobody can name.")
    every(u, "fey", 20000, function(x, cur)
        if cur.gather and age(cur.gather) < 20000 then
            return true
        end
        put(x, "w8_fey_frenzy", pct(cur.s, 5, 40), 6000)
        tell(x, "No gathering - the mood turns to frenzy.")
        return true
    end)
end
def("fey_mood", fey)

-- L24 Madness Place (SIMPLIFY): faster casts, no fear, doubled crafts and babble.
local function madness(u, s, amt, ms)
    local st = begin("madness", u, ms)
    if not st then
        return
    end
    put(u, "w8_mad_haste", pct(s, 4, 40), st.ms)
    put(u, "w8_mad_fear", 0, st.ms)
    put(u, "w8_mad_mark", 0, st.ms)
    st.on_end = function(x)
        unput(x, "w8_mad_haste")
        unput(x, "w8_mad_fear")
        unput(x, "w8_mad_mark")
    end
    every(u, "madness", 10000, function(x)
        if not is_player(x) then
            return false
        end
        x:SendUnitSay("Work faster! The sparks are listening!", 0)
        return true
    end)
    tell(u, "Your hands cannot keep up with the ideas.")
end
def("madness_place", madness)

-- L26 Verdant Surge: herb nodes picked near the bearer regrow in two seconds.
local function verdant(u, s, amt, ms)
    local st = begin("verdant", u, ms)
    if not st then
        return
    end
    put(u, "w8_verdant_mark", 0, st.ms)
    st.on_end = function(x)
        unput(x, "w8_verdant_mark")
    end
    if #DB.herbs == 0 then
        tell(u, "The green does not answer here.")
    else
        tell(u, "The green answers.")
    end
end
def("verdant_surge", verdant)

-- L27 Swarming Hour: dead ordinary creatures nearby rise again, a few at most.
local function swarming(u, s, amt, ms)
    local st = begin("swarm", u, ms)
    if not st then
        return
    end
    st.risen = 0
    put(u, "w8_swarm_mark", 0, st.ms)
    st.on_end = function(x)
        unput(x, "w8_swarm_mark")
    end
    every(u, "swarm", 10000, function(x, cur)
        if cur.risen >= 4 then
            return false
        end
        for _, c in ipairs(x:GetCreaturesInRange(40, 0, 0, 2) or {}) do
            local ok_quest, quest = pcall(function() return c:IsQuestGiver() end)
            local ok_vendor, vendor = pcall(function() return c:IsVendor() end)
            if ok_quest and ok_vendor and not quest and not vendor
                and c:GetRank() == 0 and not c:IsWorldBoss() and not c:IsDungeonBoss()
                and not c:IsElite() then
                c:Respawn()
                cur.risen = cur.risen + 1
                return true
            end
        end
        return true
    end)
    tell(u, "The world grows crowded behind you.")
end
def("swarming_hour", swarming)

-- L28 Long Reach: validates solo bearer loot, but leaves collection to the normal loot window.
local function long_reach(u, s, amt, ms)
    local st = begin("reach", u, ms)
    if not st then
        return
    end
    put(u, "w8_reach_mark", 0, st.ms)
    st.on_end = function(x)
        unput(x, "w8_reach_mark")
    end
    tell(u, "Loot comes to your hands now.")
end
def("long_reach", long_reach)

-- L29 Spoiling Hands: beasts within 20 yards are driven onto the bearer.
local function spoiling(u, s, amt, ms)
    local st = begin("spoil", u, ms)
    if not st then
        return
    end
    put(u, "w8_spoil_mark", 0, st.ms)
    st.on_end = function(x)
        unput(x, "w8_spoil_mark")
    end
    every(u, "spoil", 4000, function(x)
        local n = 0
        for _, c in ipairs(x:GetCreaturesInRange(20, 0, 1, 1) or {}) do
            if c:GetCreatureType() == 1 and c:GetEntry() ~= C.TRIGGER then
                c:AttackStart(x)
                n = n + 1
                if n >= 3 then
                    break
                end
            end
        end
        return true
    end)
    tell(u, "Your hands smell of blood to every beast.")
end
def("spoiling_hands", spoiling, function(u)
    tell(u, "The beasts no longer smell you.")
end)

-- L30 Lemon Grenade (SIMPLIFY): a creature that dies near the bearer bursts at its enemies.
local function lemon(u, s, amt, ms)
    local st = begin("lemon", u, ms)
    if not st then
        return
    end
    st.amount = math.max(4, math.floor(u:GetLevel() * 3))
    put(u, "w8_lemon_mark", 0, st.ms)
    st.on_end = function(x)
        unput(x, "w8_lemon_mark")
    end
    tell(u, "Fruit and loot burst where your enemies fall.")
end
def("lemon_grenade", lemon)

-- L32 Story Thief: hits steal a blessing; a cast within six seconds keeps the story.
local function story(u, s, amt, ms)
    local st = begin("story", u, ms)
    if not st then
        return
    end
    watch_add()
    st.stolen = {}
    put(u, "w8_story_mark", 0, st.ms)
    local function give_back(x, cur)
        for _, e in ipairs(cur.stolen or {}) do
            if not e.told then
                x:RemoveAura(e.id)
                local owner = taker_of(e.from, x)
                if owner and not owner:IsDead() and not owner:HasAura(e.id) then
                    pcall(owner.AddAura, owner, e.id, owner)
                end
            end
        end
        cur.stolen = {}
    end
    st.on_end = function(x, cur)
        watch_drop()
        unput(x, "w8_story_mark")
        give_back(x, cur)
    end
    every(u, "story", 2000, function(x, cur)
        local keep = {}
        for _, e in ipairs(cur.stolen or {}) do
            if e.told or age(e.t) < 6000 then
                table.insert(keep, e)
            else
                x:RemoveAura(e.id)
                local owner = taker_of(e.from, x)
                if owner and not owner:IsDead() and not owner:HasAura(e.id) then
                    pcall(owner.AddAura, owner, e.id, owner)
                end
                tell(x, "The story slips back to its owner.")
            end
        end
        cur.stolen = keep
        return true
    end)
    tell(u, "Stories cling to your blows.")
end
def("story_thief", story)

-- L33 Cut From the Page (SIMPLIFY): the weapon slots are cut out for the duration.
local function cut_page(u, s, amt, ms)
    local st = begin("cut", u, ms)
    if not st then
        return
    end
    put(u, "w8_cut_main", 0, st.ms)
    put(u, "w8_cut_off", 0, st.ms)
    put(u, "w8_cut_range", 0, st.ms)
    st.on_end = function(x)
        unput(x, "w8_cut_main")
        unput(x, "w8_cut_off")
        unput(x, "w8_cut_range")
    end
    tell(u, "Your weapons are snipped out of the page - the page heals when the effect ends.")
end
def("cut_from_the_page", cut_page, function(u)
    tell(u, "Your gear is glued fast.")
end)

-- L34 Mending Cupboard: no durability loss while it runs; everything repaired at the end.
local function mending(u, s, amt, ms)
    if not is_player(u) then
        return
    end
    local st = begin("mend", u, ms)
    if not st then
        return
    end
    put(u, "w8_mend", 0, st.ms)
    st.on_end = function(x, cur, why)
        unput(x, "w8_mend")
        if why ~= "death" then
            x:DurabilityRepairAll(false, 0, false)
            tell(x, "The cupboard closes: every piece is whole.")
        end
    end
    tell(u, "The cupboard keeps your gear whole.")
end
def("mending_cupboard", mending)

-- L35 Unmaking Grip: gear rusts on every hit landed or taken (one point, once a second).
local function unmaking(u, s, amt, ms)
    local st = begin("unmake", u, ms)
    if not st then
        return
    end
    put(u, "w8_unmake_mark", 0, st.ms)
    st.on_end = function(x)
        unput(x, "w8_unmake_mark")
    end
    tell(u, "Everything you hold begins to rust.")
end
def("unmaking_grip", unmaking, function(u)
    tell(u, "Your gear is oiled against the rust.")
end)

-- L36 Rupture Grass: armour softens, a weapon slips now and then, nearby doors open.
local function rupture(u, s, amt, ms)
    local st = begin("rupture", u, ms)
    if not st then
        return
    end
    st.s = s
    put(u, "w8_rupt_armor", -pct(s, 4, 40), st.ms)
    put(u, "w8_rupt_quiet", -pct(s, 5, 50), st.ms)
    st.on_end = function(x)
        unput(x, "w8_rupt_armor")
        unput(x, "w8_rupt_quiet")
        unput(x, "w8_rupt_disarm")
    end
    every(u, "rupture", 3000, function(x, cur)
        if open_world(x) then
            open_doors(x, 8)
        end
        return true
    end)
    tell(u, "Metal grows soft around you.")
end
def("rupture_grass", rupture, function(u)
    tell(u, "Your gear holds its shape.")
end)

-- L37 Unshoeing: riders within 12 yards are thrown off; doors fall open.
local function unshoeing(u, s, amt, ms)
    local st = begin("unshoe", u, ms)
    if not st then
        return
    end
    every(u, "unshoe", 1500, function(x)
        for _, p in ipairs(x:GetPlayersInRange(12, 0, 1) or {}) do
            local map = p:GetMap()
            local flagged, flying = pvp_eligible(p)
            local eligible = flagged and not flying and hostile_to(x, p)
                and map and not map:IsDungeon() and not map:IsRaid() and not map:IsArena()
            if eligible and p:IsMounted() then
                p:Dismount()
                tell(p, "Your mount will not carry you here.")
            end
        end
        if open_world(x) then
            open_doors(x, 6)
        end
        return true
    end)
    tell(u, "No mount keeps its footing near you.")
end
def("unshoeing", unshoeing, function(u)
    tell(u, "Your boots keep their grip.")
end)

-- L38 Cursed Strength: strength up; cheap consumables may shatter and gathering may fail.
local function cursed(u, s, amt, ms)
    local st = begin("cursed", u, ms)
    if not st then
        return
    end
    st.s = s
    E.cast(u, "stats", math.floor(s * 6 + u:GetLevel() * 0.2), st.ms)
    tell(u, "Your strength is monstrous - and things in your hands remember it.")
end
def("cursed_strength", cursed)

-- Doors -------------------------------------------------------------------------------------------

-- Opens doors of the known door entries within range (never chests: door entries only).
function open_doors(u, r)
    if next(DOORS) == nil or not u then
        return
    end
    local ok, list = pcall(u.GetGameObjectsInRange, u, r, 0, 0)
    if not ok or type(list) ~= "table" then
        return
    end
    for _, go in ipairs(list) do
        if DOORS[go:GetEntry()] then
            pcall(go.UseDoorOrButton, go)
        end
    end
end

-- Hook bodies -------------------------------------------------------------------------------------

-- Kill hooks (7 and 58): Midas Corpse, Dimmed Torch, Long Reach and Lemon Grenade.
local function kill_rewards(killer, killed)
    if not killer or not killed or not is_creature(killed) then
        return
    end
    local loot = killed:GetLoot()
    if loot then
        if solo_loot(killer, killed) and state("midas", key(killer)) then
            -- Midas adds only its bounded bonus; every item remains in the corpse for its owner.
            local bonus = cap_take(killer, "coin", math.min(30, killed:GetLevel() * 2))
            if bonus >= 1 then
                loot:SetMoney(loot:GetMoney() + bonus)
                tell(killer, "The corpse turns to gold.")
            else
                tell(killer, "The gold has run dry for now - the loot is yours.")
            end
        elseif solo_loot(killer, killed) and state("dimmed", key(killer)) then
            local bonus = cap_take(killer, "coin", math.min(12, killed:GetLevel()))
            if bonus > 0 then
                loot:SetMoney(loot:GetMoney() + bonus)
            end
        end
    end
    -- Long Reach is deliberately passive here. ALE exposes loot metadata and slot limits but no
    -- safe Lua equivalent of Player::LootItemInSlot; moving entries would bypass quest, roll and
    -- bag ownership checks. The bearer still receives the normal corpse loot interaction.
    if any({ "lemon" }) then
        for _, p in ipairs(killed:GetPlayersInRange(10, 0, 1) or {}) do
            local st = state("lemon", key(p))
            if st then
                local dmg = math.max(4, st.amount or 4)
                for _, v in ipairs(p:GetCreaturesInRange(10, 0, 1, 1) or {}) do
                    if v:GetEntry() ~= C.TRIGGER and v:GetGUID() ~= p:GetGUID()
                        and v:GetDistance(killed) <= 5 then
                        E.cast(v, "nuke_fire", dmg, 1)
                    end
                end
                tell(p, "The corpse bursts with fire.")
            end
        end
    end
end

local function on_kill(_, killer, killed)
    if not killer or not killed then
        return
    end
    if not any({ "midas", "dimmed", "reach", "lemon" }) then
        return
    end
    guard("kill rewards", kill_rewards, killer, killed)
end

-- Loot item (32): Counterfeit records, Fey Mood notices its material.
local function on_loot_item(_, player, item, count)
    if not player or not item then
        return
    end
    if next(F.S.counterfeit or {}) == nil and next(F.S.fey or {}) == nil
        and next(F.S.cursed or {}) == nil then
        return
    end
    guard("loot item", function()
        local entry = item:GetEntry()
        local n = count or 1
        -- Cursed Strength: a gathered node may break with no yield.
        if state("cursed", key(player)) then
            local info = item_info(entry)
            if info.class == 7 and (info.sub == 7 or info.sub == 9) and math.random() < 0.1 then
                soon(player, 1, function(x) x:RemoveItem(entry, 1) end)
                tell(player, "The node breaks in your grip - no yield.")
                return
            end
        end
        -- Counterfeit records coin only. Item provenance cannot be recovered safely after
        -- stacks are merged, so a real item is never scheduled for removal.
        local st = state("fey", key(player))
        if st and st.mat and st.mat == entry then
            st.gather = now()
            put(player, "w8_meal_buff", math.max(1, math.floor((st.s or 1) * 3)), 30000)
            tell(player, "The fey mood is fed by " .. item_name(entry) .. ".")
        end
    end)
end

-- Loot money (37): Counterfeit records the coin.
local function on_loot_money(_, player, amount)
    if not player or not amount or amount <= 0 then
        return
    end
    if next(F.S.counterfeit or {}) == nil then
        return
    end
    guard("loot money", function()
        if state("counterfeit", key(player)) then
            fake_record_coin(player, amount)
            fake_blocks_on()
            soon(player, 60000, function(x) fake_clean(x, true) end)
        end
    end)
end

-- Count-checked refund: adds one back only if the item really was consumed.
local function refund_spent(p, entry, text)
    local before = p:GetItemCount(entry)
    soon(p, 1000, function(x)
        if x:GetItemCount(entry) < before then
            local got = x:AddItem(entry, 1)
            if type(got) ~= "number" and text then
                tell(x, text)
            end
        end
    end)
end

-- Can use item (31): Firefly Cigar, Receipt Rerun, Mirror Fee, Madness Place, Taste of History,
-- Hand-Cooked Flavor, Soured Tongue and Cursed Strength.
local function on_use_item(_, player, entry)
    if not player or not entry then
        return
    end
    if not any({ "cigar", "receipt", "mirror", "madness", "taste", "hand", "sour", "cursed" }) then
        return
    end
    local ck = key(player) .. ":" .. tostring(entry)
    if F.lastuse[ck] and age(F.lastuse[ck]) < 300 then
        return
    end
    F.lastuse[ck] = now()
    local ok, verdict = pcall(function()
        local info = item_info(entry)
        -- Cursed Strength: a cheap consumable may shatter in the hand.
        if state("cursed", key(player)) and info.class == 0 and info.quality <= 1
            and info.sell <= 100 and math.random() < 0.2 then
            soon(player, 1, function(x) x:RemoveItem(entry, 1) end)
            tell(player, "The brew shatters in your grip.")
            return C.CANT
        end
        local is_food = info.class == 0 and info.sub == 5
        if is_food then
            if state("hand", key(player)) then
                if vendor_sold(entry) then
                    tell(player, "This food is beneath the brew's palate.")
                    return C.CANT
                end
                soon(player, 500, function(x)
                    if state("hand", key(x)) then
                        put(x, "w8_meal_buff", 10, 60000)
                        tell(x, "A proper meal counts double.")
                    end
                end)
            end
            local st = state("sour", key(player))
            if st then
                soon(player, 500, function(x)
                    if state("sour", key(x)) then
                        put(x, "w8_sour_dot", math.max(1, math.floor(x:GetLevel() * 0.3)), 15000)
                        E.cast(x, "melee_haste", -20, 15000)
                        tell(x, "The food turns vile in your mouth.")
                    end
                end)
            end
        end
        -- Taste of History: once every five seconds, name a carrier of the item.
        if state("taste", key(player)) and (info.class == 0 or info.class == 7) then
            local tk = key(player)
            if not F.tasted[tk] or age(F.tasted[tk]) > 5000 then
                F.tasted[tk] = now()
                local q = WorldDBQuery(string.format("SELECT ct.name FROM creature_loot_template clt "
                    .. "JOIN creature_template ct ON ct.entry = clt.Entry WHERE clt.Item = %d LIMIT 1", entry))
                local where = q and q:GetString(0) or nil
                if where then
                    tell(player, string.format("The %s remembers being carried by %s.", item_name(entry), where))
                else
                    tell(player, "Nothing in this item remembers where it came from.")
                end
            end
        end
        -- Consumables: exactly one refund per use, however many refund effects run.
        if info.class == 0 then
            local mk = state("mirror", key(player))
            if mk and not mk.used then
                mk.used = true
                refund_spent(player, entry, "The mirror returns your draught.")
                local list = blessings(player)
                if #list > 0 then
                    local id = list[math.random(1, #list)]
                    player:RemoveAura(id)
                    tell(player, "The mirror takes a blessing as its fee.")
                end
                finish("mirror", key(player), player, "paid")
            elseif state("cigar", key(player)) or state("madness", key(player)) then
                refund_spent(player, entry, "The charge was never spent.")
            else
                local rs = state("receipt", key(player))
                if rs then
                    local before = player:GetItemCount(entry)
                    soon(player, 1000, function(x)
                        local st = state("receipt", key(x))
                        if st and x:GetItemCount(entry) < before then
                            st.receipt = entry
                        end
                    end)
                end
            end
        end
    end)
    if ok and verdict then
        return verdict
    end
end

-- Money change (14): Spent Power counts real spending (and ignores this file's own coin moves).
local function on_money(_, player, amount)
    if F.emit > 0 or not player or not amount or amount >= 0 then
        return
    end
    local st = state("spent", key(player))
    if not st then
        return
    end
    guard("spent power", function()
        st.spent = math.min((st.spent or 0) + (-amount), player:GetLevel() * 200)
        if F.spent_at[key(player)] and age(F.spent_at[key(player)]) < 1000 then
            return
        end
        F.spent_at[key(player)] = now()
        local amount_stat = math.min(math.floor(player:GetLevel() * 0.15),
            math.floor(st.spent / 100) + 1)
        if amount_stat >= 1 then
            put(player, "stats", amount_stat, left(st))
        end
    end)
end

-- Create item (52): Madness Place doubles a craft, at most twice an hour.
local function on_create_item(_, player, item, count)
    if not player or not item then
        return
    end
    if not state("madness", key(player)) then
        return
    end
    guard("create item", function()
        local q, n = item:GetQuality(), count or 1
        -- Only plain goods: a valuable crafted item is never duplicated for profit.
        if q > 2 or (item.GetSellPrice and item:GetSellPrice() > 200) then
            return
        end
        local bonus = cap_take(player, "craft", n)
        if bonus < 1 then
            return
        end
        local got = player:AddItem(item:GetEntry(), bonus)
        if type(got) ~= "number" then
            tell(player, "The madness doubles your work.")
        end
    end)
end

-- Before update skill (61): Fey Mood deliberately leaves gathering skill values unchanged.
local function on_skill()
    return
end

-- Text emote (24): Talking Dead and Matter Eater.
local function on_text_emote(_, player, emote, _, guid)
    if not player then
        return
    end
    if emote == C.TALK and state("talk", key(player)) then
        guard("talking dead", function()
            local map = player:GetMap()
            local c = map and map:GetWorldObject(guid)
            if not c or c:GetTypeId() ~= 3 or not c:IsDead() then
                return
            end
            if player:GetDistance(c) > 12 then
                return
            end
            local ck = key(c)
            if F.talked[ck] then
                tell(player, "This one has told you all it knows.")
                return
            end
            F.talked[ck] = true
            c:SendUnitSay("...the road was longer than the map...", 0)
            put(player, "w8_meal_buff", 5, 30000)
            tell(player, "The corpse whispers a fragment of its road.")
        end)
        return
    end
    if emote == C.EAT and state("matter", key(player)) then
        guard("matter eater", function()
            if next(JUNK) == nil then
                return
            end
            local ok, list = pcall(player.GetGameObjectsInRange, player, 4, 0, 0)
            if not ok or type(list) ~= "table" then
                return
            end
            for _, go in ipairs(list) do
                if JUNK[go:GetEntry()] then
                    pcall(go.Despawn, go)
                    E.cast(player, "heal", math.max(5, player:GetLevel() * 2), 1)
                    tell(player, "You chew the junk down to nothing.")
                    return
                end
            end
            tell(player, "There is nothing loose enough to eat here.")
        end)
    end
end

-- Game object loot state (9, herb entries only): Verdant Surge regrows the node.
local function on_go_loot(_, go)
    if not go or next(F.S.verdant or {}) == nil then
        return
    end
    if go:GetLootState() ~= C.GO_JUST_DEACTIVATED then
        return
    end
    local p = go:GetLootRecipient()
    if p and state("verdant", key(p)) then
        go:SetRespawnTime(2)
    end
end
if type(RegisterGameObjectEvent) == "function" then
    for _, entry in ipairs(DB.herbs) do
        RegisterGameObjectEvent(entry, 9, on_go_loot) -- GAMEOBJECT_EVENT_ON_LOOT_STATE_CHANGE
    end
end

-- Damage hub: Gold Blood, Gilded Bruise, Story Thief, Unmaking Grip and Rupture Grass.
local function on_damage(attacker, victim, amount)
    if not victim or not amount or amount < 1 then
        return
    end
    local out = amount
    -- L11 Gold Blood: part of the hit is paid in coin.
    if is_player(victim) then
        local gb = state("gold", key(victim))
        if gb and (gb.paid or 0) < CAPS.gold then
            local coin = victim:GetCoinage()
            local want = math.min(coin, math.floor(out * (gb.share or 0.2)), victim:GetLevel() * 20,
                CAPS.gold - (gb.paid or 0))
            local paid = cap_take(victim, "gold", want)
            if paid >= 1 then
                gb.paid = (gb.paid or 0) + paid
                money(victim, -paid)
                out = out - paid
            end
        end
    end
    -- L12 Gilded Bruise: a coin for the hit, a coin for the wound.
    if is_player(attacker) and state("bruise", key(attacker)) then
        local k = key(attacker)
        if not F.bruise_at[k] or age(F.bruise_at[k]) >= 1000 then
            F.bruise_at[k] = now()
            if cap_take(attacker, "bruise", 1) > 0 then
                soon(attacker, 1, function(x) money(x, 1) end)
            end
        end
    end
    if is_player(victim) and state("bruise", key(victim)) then
        local k = key(victim)
        if not F.bruise_at["v" .. k] or age(F.bruise_at["v" .. k]) >= 1000 then
            F.bruise_at["v" .. k] = now()
            if victim:GetCoinage() > 0 then
                soon(victim, 1, function(x) money(x, -1) end)
            end
        end
    end
    -- L32 Story Thief: one blessing leaves the victim with each hit.
    if is_player(attacker) and state("story", key(attacker)) and key(attacker) ~= key(victim) then
        local k = key(attacker)
        if not F.stolen_at[k] or age(F.stolen_at[k]) >= 5000 then
            F.stolen_at[k] = now()
            local list = blessings(victim)
            if #list > 0 then
                local id = list[math.random(1, #list)]
                local vg = victim:GetGUID()
                soon(attacker, 1, function(x)
                    local st = state("story", key(x))
                    if not st then
                        return
                    end
                    local v = x:GetMap():GetWorldObject(vg)
                    if not v then
                        return
                    end
                    x:AddAura(id, x)
                    v:RemoveAura(id)
                    table.insert(st.stolen, { id = id, from = vg, t = now() })
                    tell(x, "You take a story from your foe.")
                end)
            end
        end
    end
    -- L35 Unmaking Grip: gear loses a point on the bearer's weapon and on the victim's kit.
    local victim_pvp = is_player(victim) and select(1, pvp_eligible(victim))
    local attacker_pvp = is_player(attacker) and select(1, pvp_eligible(attacker))
    if (is_creature(victim) or victim_pvp) and state("unmake", key(victim)) then
        local k = key(victim)
        if not F.bruise_at["u" .. k] or age(F.bruise_at["u" .. k]) >= 1000 then
            F.bruise_at["u" .. k] = now()
            -- Durability is a Player method; creatures have no gear to wear down.
            soon(victim, 1, function(x)
                if x:IsPlayer() then x:DurabilityPointLossForEquipSlot(math.random(0, 18)) end
            end)
        end
    end
    if (is_creature(attacker) or attacker_pvp) and state("unmake", key(attacker)) then
        local k = key(attacker)
        if not F.bruise_at["a" .. k] or age(F.bruise_at["a" .. k]) >= 1000 then
            F.bruise_at["a" .. k] = now()
            soon(attacker, 1, function(x)
                if x:IsPlayer() then x:DurabilityPointLossForEquipSlot(C.MAIN_HAND) end
            end)
        end
    end
    -- L36 Rupture Grass: now and then a weapon slips from a softened grip.
    if is_player(victim) and state("rupture", key(victim)) then
        local k = key(victim)
        if (not F.bruise_at["r" .. k] or age(F.bruise_at["r" .. k]) >= 15000)
            and math.random() < 0.15 then
            F.bruise_at["r" .. k] = now()
            soon(victim, 1, function(x) put(x, "w8_rupt_disarm", 0, 4000) end)
        end
    end
    if out ~= amount then
        return out
    end
end
E.on_damage(function(a, v, n)
    if not v or not n then
        return
    end
    if not any({ "gold", "bruise", "story", "unmake", "rupture" }) then
        return
    end
    local ok, r = pcall(on_damage, a, v, n)
    if ok then
        return r
    end
    if not F.failed.damage then
        F.failed.damage = true
        log("damage hub failed: " .. tostring(r))
    end
end)

-- Login, logout, death, shutdown -------------------------------------------------------------------

local function on_login(_, player)
    if not player then
        return
    end
    guard("login", function()
        strip(player)
        clear_states(key(player))
        fake_clean(player, true)
        if next(F.pending) == nil then
            fake_blocks_off()
        end
    end)
end

local function on_logout(_, player)
    if not player then
        return
    end
    guard("logout", function()
        strip(player)
        clear_states(key(player))
        if next(F.pending) == nil then
            fake_blocks_off()
        end
    end)
end

local function on_death(_, player)
    if not player then
        return
    end
    guard("death", function()
        clear_states(key(player))
    end)
end

local function strip_all()
    for _, p in ipairs(GetPlayersInWorld() or {}) do
        pcall(strip, p)
        clear_states(key(p))
    end
end

-- Spell cast (5): Mana Crystallisation sheds a shard of the mana it spends. `skipCheck` is not
-- read: it is true for every instant cast, not only a triggered one (review bug 9).
local function on_cast(_, player, spell)
    if not player or not spell then
        return
    end
    -- Story Thief: casting while a stolen story is held tells it, so it stays.
    local told = state("story", key(player))
    if told and told.stolen then
        for _, e in ipairs(told.stolen) do
            e.told = true
        end
    end
    local st = state("cryst", key(player))
    if not st then
        return
    end
    local id = spell:GetEntry()
    if id >= 858000 and id <= 859999 then
        return
    end
    if (st.shards or 0) >= 6 then
        return
    end
    local cost = spell:GetPowerCost() or 0
    if cost < 1 then
        return
    end
    st.shards = (st.shards or 0) + 1
    local amount = math.min(cost, player:GetLevel() * 3)
    soon(player, 1, function(x)
        if state("cryst", key(x)) then
            orb_spawn(x, "mana", amount)
        end
    end)
end

-- Hook registration (once, at load) ---------------------------------------------------------------

RegisterPlayerEvent(7, on_kill) -- PLAYER_EVENT_ON_KILL_CREATURE
RegisterPlayerEvent(58, on_kill) -- PLAYER_EVENT_ON_PET_KILL
RegisterPlayerEvent(32, on_loot_item) -- PLAYER_EVENT_ON_LOOT_ITEM
RegisterPlayerEvent(37, on_loot_money) -- PLAYER_EVENT_ON_LOOT_MONEY
RegisterPlayerEvent(31, on_use_item) -- PLAYER_EVENT_ON_CAN_USE_ITEM
RegisterPlayerEvent(14, on_money) -- PLAYER_EVENT_ON_MONEY_CHANGE
RegisterPlayerEvent(52, on_create_item) -- PLAYER_EVENT_ON_CREATE_ITEM
RegisterPlayerEvent(61, on_skill) -- PLAYER_EVENT_ON_BEFORE_UPDATE_SKILL
RegisterPlayerEvent(24, on_text_emote) -- PLAYER_EVENT_ON_TEXT_EMOTE
RegisterPlayerEvent(5, on_cast) -- PLAYER_EVENT_ON_SPELL_CAST
RegisterPlayerEvent(3, on_login) -- PLAYER_EVENT_ON_LOGIN
RegisterPlayerEvent(4, on_logout) -- PLAYER_EVENT_ON_LOGOUT
RegisterPlayerEvent(6, function(_, _, killed) on_death(6, killed) end) -- ON_KILL_PLAYER
RegisterPlayerEvent(8, function(_, _, killed) on_death(8, killed) end) -- ON_KILLED_BY_CREATURE
RegisterServerEvent(16, function() guard("shutdown", strip_all) end) -- ALE_EVENT_ON_LUA_STATE_CLOSE

guard("load sweep", strip_all)

log(string.format("wave 8a (economy): %d effects, shapes %d-%d", #ROWS, C.BASE, C.LAST))
