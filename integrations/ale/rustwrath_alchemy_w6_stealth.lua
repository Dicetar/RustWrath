--[[
RustWrath alchemy, wave 6b: catalog section M, "Stealth, light and darkness". ALE (Eluna) Lua 5.2, live:
no core rebuild, no restart.

Design: docs/architecture/alchemy-essence-mixing.md. Effect list and verdicts:
.scratch/project-b/research/alchemy-effect-catalog.md and feasibility-L-Q-uniques-modifiers.md, section M.
Every GO and SIMPLIFY row is here. Skipped (client pieces, wave 9): M1 Fuligin, M2 Void Obscurity (its
simplified form is a client feature too), M3 Eaten Name, M11 Sold Shadow and M14 Belladonna Eyes (GO+C);
the ward of M25 (Seer's Squint) needs a per-viewer display override (client).

How it plugs in (the engine's Extension API, end of rustwrath_alchemy_effects.lua):
- One data row per effect is appended to RUSTWRATH_ALCHEMY_DATA.effects; the engine's setup event rolls
  their recipes once and keeps them.
- E.define(id, apply, ward) gives each effect its behaviour: (unit, strength, amount, ms, brew).
- Spell shapes are this file's fixed ids 859200-859259 (block 859200-859299). Never reuse or renumber
  an id; append new shapes at the end of the block.
- Damage goes through E.on_damage (one handler, below). Other hooks are registered once at load: spell
  cast (5), chat (18-22), kill creature (7), pet kill (58), give XP (12), killed (6, 8), resurrect (36),
  login (3), logout (4), aura apply (64, creatures 5), packet receive (CMSG_LOOT, CMSG_GAMEOBJ_USE,
  CMSG_GAMEOBJ_REPORT_USE) and the Lua state close (server 16). Every one exits at once while nobody is
  under the effect it serves and returns an explicit value. The only exception to "registered once" is
  the packet SEND filter (Silent Casting, Wordless Flight): it would run for every spell and combat-log
  packet on the server, so it is registered while someone holds one of those two and cancelled by the
  janitor afterwards (as rustwrath_alchemy_w3_control.lua does with its aura hooks).
- Kraken Lungs registers an E.before_apply filter (installed once per load) so a smoke cloud's
  pulse skips a unit that holds its breath.

Visibility, phase and display (review lessons):
- Every hiding effect is a stock aura on the hidden unit, never SetVisible or a raw phase mask: a
  "veil" is SPELL_AURA_MOD_STEALTH (16) of stealth type 1 (the trap type: rogues' and creatures' normal
  detection never reaches it) at 1000 points, so nobody sees the unit beyond melee reach unless it holds
  SPELL_AURA_DETECT_STEALTH (228) for type 1. Stealth, not invisibility: an invisible unit in AC cannot
  see units that do not detect its invisibility type (Object.cpp CanDetectInvisibilityOf), a stealthed
  one sees everything. Every veil breaks on casting, attacking, using an object or talking to an NPC
  (AuraInterruptFlags), like stock stealth; Shadowcrawl also breaks on damage. A veil that comes back on
  its own (Druid Mist, Fern-Seed Veil, Blink Vanish) only comes back out of combat.
- Phases are SPELL_AURA_PHASE (261) shapes; display changes are SPELL_AURA_TRANSFORM (56). The core puts
  the old phase or display back when the aura goes, whatever the reason (end, cancel, death, dispel),
  and every shape carries its real duration, so it also ends after a Lua reload. This block's auras are
  stripped from players at login, logout, at load and at the Lua state close (reload or shutdown).
  Phase bits used: 21 (Warren Step), 22-24 (Pillar Drift), 25 (Mirror Keep), 26 (Mystery Book); bits
  20 and 29 belong to wave 3.
- Helpful hiding (veils, phases, disguises) and every ward of this file land only on players on the
  brewer's side (the brewer, a group member or the same team): a splash never hides or shields a foe.
  Creatures are never veiled, disguised or phased away for long (Warren Step on a creature: never;
  Mystery Book on a creature: a 6 s banish). Bosses are skipped by everything except damage.
- Players are never moved: denizens, lures and misled trackers are creatures. Damage on players is a
  self-cast labelled nuke (no kill credit), capped per second and never lethal.
- Denizens (Warren Step, Pillar Drift) are timed copies of creatures already near the unit, only of
  entries without quest kill, kill credit, on-kill reputation or script (WorldDB check, cached), with
  no loot (loot mode 0, loot cleared at the kill) and no XP (the XP hook returns 0 for them).

Changed meanings (SIMPLIFY rows and server limits):
- M7 Ghostwalk: no walking through walls; attackers miss more, no attacking, no looting or using objects.
- M8 Shade-Phase: ALE cannot list a unit's auras, so "strips its buffs" takes, from the 6th second on,
  one buff every 2 s among the alchemy buffs it holds and the buffs it gained while thin.
- M12 Shadow Toll / M13 Shadowless / M17 Fern-Seed Veil: "shade", "sunlight" and "grass" are indoors
  (an outdoor-only probe aura, players), the night (server clock 21:00-06:00) and fire objects (spell
  focus forge/cooking fire within 5 yd). Creatures count as outdoors on the four continents only.
- M10 Mystery Book: no teleport; the pocket room is a private phase where the clue (a book) lies 10-15
  yd away; walking up to it frees the player, and so does the end of the effect (at most 20 s).
- M16 Druid Mist: the mist hides the brewer's side only.
- M19 Backward Feet: a misled creature drops the unit from its threat and walks off; if it has nobody
  else to fight it evades home instead.
- M24 Kraken Lungs: stops a smoke cloud's pulses (the engine's smoke base) reaching it.
- M25 Instant Disguise: four props (keg, haystack, crate, barrel) by creature transform; any missing in
  the world DB are left out.
- Wards of veils (Breach, Mist-Piercer): one type-1 detection, so they see every alchemy veil.
]]

local E = RUSTWRATH_ALCHEMY_EFFECTS
local DATA = RUSTWRATH_ALCHEMY_DATA

local function log(text)
    PrintInfo("[alchemy w6 stealth] " .. tostring(text))
end

if type(E) ~= "table" or type(E.define) ~= "function" or type(E.shape) ~= "function"
    or type(E.on_damage) ~= "function" or type(E.cast) ~= "function" or type(E.SHAPE_ID) ~= "table"
    or type(E.CLONE) ~= "table" or type(E.pct) ~= "function" then
    log("effect engine (rustwrath_alchemy_effects.lua) with the Extension API is not loaded: wave 6b skipped")
    return
end
if type(DATA) ~= "table" or type(DATA.effects) ~= "table" then
    log("RUSTWRATH_ALCHEMY_DATA.effects (rustwrath_alchemy_data.lua) is missing: wave 6b skipped")
    return
end

-- Constants ---------------------------------------------------------------------------------------

local C = {
    BASE = 859200,
    LAST = 859299,
    ALCH_LOW = 858000, ALCH_HIGH = 859999,
    TRIGGER = 12999, -- World Invisible Trigger: the mist's centre
    TIMED_DESPAWN = 3,
    DEBUFF = "(`Attributes` | 67108864 | 2147483648)", -- AURA_IS_DEBUFF | NO_AURA_CANCEL
    NOCANCEL = "(`Attributes` | 2147483648)",
    CANCEL = "(`Attributes` & 2147483647)", -- the player may right-click it away
    OUTDOOR = "(`Attributes` | 32768 | 2147483648)", -- SPELL_ATTR0_ONLY_OUTDOORS (the indoor probe)
    PURGE = "(`AttributesEx` | 32768)", -- SPELL_ATTR1_IMMUNITY_PURGES_EFFECT
    VEIL = 1000, -- stealth points of a veil (type 1)
    -- Veils break on cast, talk, use, melee and spell attack (0x4 0x400 0x800 0x1000 0x2000);
    -- Shadowcrawl also on damage (0x2).
    VEIL_BREAK = "15364", CRAWL_BREAK = "15366",
    PH = { warren = 2097152, drift = { 4194304, 8388608, 16777216 }, mirror = 33554432, book = 67108864 },
    BYTES_1 = 74, -- UNIT_FIELD_BYTES_1: byte 2 holds UNIT_STAND_FLAGS_CREEP (2) while stealthed
    PLAYER_FLAGS = 150, -- UNIT_END + 2; PLAYER_FLAGS_RESTING = 32 (inns and cities)
    DEMON = 3, UNDEAD = 6,
    CITIES = { [1519] = true, [1537] = true, [1657] = true, [1637] = true, [1638] = true, [1497] = true,
        [3557] = true, [3487] = true, [3703] = true, [4395] = true },
    CONTINENTS = { [0] = true, [1] = true, [530] = true, [571] = true },
    OP = { SPELL_START = 0x131, SPELL_GO = 0x132, MELEE = 0x14A, HEALLOG = 0x150, NONMELEE = 0x250,
        LOOT = 0x15D, GO_USE = 0x0B1, GO_REPORT_USE = 0x481 },
    PACKET_RECEIVE = 5, PACKET_SEND = 7,
    BOOK_GO = { 191140, 2695, 191128 }, -- WotLK Light Book Open, Book, WotLK Light Book Stack
    PROPS = { 23700, 30096, 33185, 35337 }, -- Festive Keg, Dry Haystack, Grenade Crate, Bountiful Barrel
    NOT_ACTION = { [6603] = true, [75] = true, [5019] = true, [3018] = true }, -- auto attack, shoot
}

-- Longest a player is held by something another player put on it (ms).
local PCAP = { disarm = 5000, book = 20000, black_dog = 30000, drag = 6000 }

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

local function span(d, cap)
    return math.floor(math.max(2000, math.min(d or 30000, cap or 600000)))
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

-- A dungeon or raid: Clamour, Backward Feet and Unwritten Name never steer or blind instance
-- creatures (no pulling a pack from across a boss room, no misdirecting a scripted encounter).
local function in_instance(u)
    local map = u:GetMap()
    return map ~= nil and (map:IsDungeon() or map:IsRaid())
end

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

local function later(u, ms, fn)
    u:RegisterEvent(function(_, _, _, x)
        local ok, err = pcall(fn, x)
        if not ok then
            log("timer: " .. tostring(err))
        end
    end, math.max(1, math.floor(ms)), 1)
end

-- A repeating poll per unit and tag (as wave 3): a newer poll with the same tag replaces the old one;
-- fn(unit, n) returning false stops it; done(unit) runs when it stops by itself.
local GEN = {}
local function every(u, tag, ms, total, fn, done)
    local k = key(u) .. ":" .. tag
    local gen = ((GEN[k] and GEN[k].gen) or 0) + 1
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
            ok, r = true, false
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

local function emote(u, text)
    if u and not u:IsDead() then
        u:SendUnitEmote(text)
    end
end

-- Living hostile players and creatures (no triggers) within r of u.
local function hostiles(u, r)
    local out = {}
    for _, p in ipairs(u:GetPlayersInRange(r, 1, 1) or {}) do
        if not p:IsDead() then
            table.insert(out, p)
        end
    end
    for _, c in ipairs(u:GetCreaturesInRange(r, 0, 1, 1) or {}) do
        if not c:IsDead() and not is_trigger(c) then
            table.insert(out, c)
        end
    end
    return out
end

-- Hostile creatures fit to be steered (lured, blinded, misled): no boss, trigger, pet or vendor.
local function plain_foes(u, r)
    local out = {}
    for _, c in ipairs(u:GetCreaturesInRange(r, 0, 1, 1) or {}) do
        if not c:IsDead() and not is_trigger(c) and not is_boss(c) and c:GetOwner() == nil
            and c:GetNPCFlags() == 0 then
            table.insert(out, c)
        end
    end
    return out
end

local function flat(u, x, y)
    return math.sqrt((u:GetX() - x) ^ 2 + (u:GetY() - y) ^ 2)
end

local function bit_set(v, b)
    return math.floor(v / b) % 2 == 1
end

-- Shapes (fixed ids 859200 + n) -------------------------------------------------------------------

local function shape(n, k, from, aura_type, misc, school, name, icon, set)
    E.shape({ id = C.BASE + n, key = k, from = from, aura = aura_type, misc = misc, school = school, set = set,
        display = { name, icon } })
end

-- An aura shape; `kind` is "debuff", "buff" (cannot be cancelled) or "cancel" (can be).
local function aura(n, k, aura_type, misc, name, icon, kind, extra)
    local attr = (kind == "debuff" and C.DEBUFF) or (kind == "cancel" and C.CANCEL) or C.NOCANCEL
    local set = { Attributes = attr, EffectAuraPeriod_1 = "0" }
    for col, v in pairs(extra or {}) do
        set[col] = v
    end
    shape(n, k, E.CLONE.self_aura, aura_type, misc, nil, name, icon, set)
end

-- Effect 2 or 3 of a shape: another aura on the caster with a fixed amount.
local function eff(i, aura_type, misc, amount, into)
    into = into or {}
    into["Effect_" .. i] = "6"
    into["EffectAura_" .. i] = tostring(aura_type)
    into["EffectMiscValue_" .. i] = tostring(misc or 0)
    into["ImplicitTargetA_" .. i] = "1"
    into["ImplicitTargetB_" .. i] = "0"
    into["EffectBasePoints_" .. i] = tostring(amount or 0)
    into["EffectDieSides_" .. i] = "0"
    into["EffectRealPointsPerLevel_" .. i] = "0"
    into["EffectAuraPeriod_" .. i] = "0"
    into["EffectRadiusIndex_" .. i] = "0"
    into["EffectTriggerSpell_" .. i] = "0"
    return into
end

local function veil(n, k, name, icon, extra)
    local set = { AuraInterruptFlags = C.VEIL_BREAK }
    for col, v in pairs(extra or {}) do
        set[col] = v
    end
    aura(n, k, 16, 1, name, icon, "cancel", set)
end

-- Sight of type-1 stealth (228) plus a zero stealth-detect (17), whose handler refreshes what the
-- holder sees at once (228 has no handler of its own).
local function sight(n, k, name, icon, kind, extra)
    local set = eff(2, 17, 1, 0)
    for col, v in pairs(extra or {}) do
        set[col] = v
    end
    aura(n, k, 228, 1, name, icon, kind, set)
end

local NUKE = E.CLONE.nuke
aura(0, "w6s_mk_ward", 4, 0, "Alchemical Ward", "Spell_Holy_Restoration", "buff")
veil(1, "w6s_veil_cross", "Crosshatched", "Spell_Shadow_Teleport")
sight(2, "w6s_see_cross", "Half-Seen", "Spell_Shadow_DetectInvisibility", "buff")
sight(3, "w6s_breach", "Breach", "Spell_Arcane_PortalShattrath", "buff", eff(3, 17, 0, 30))
aura(4, "w6s_warren", 261, C.PH.warren, "Warren Step", "Spell_Shadow_Twilight", "cancel")
aura(5, "w6s_mirror", 261, C.PH.mirror, "Mirror Keep", "Spell_Holy_InnerFire", "buff")
aura(6, "w6s_disarm", 67, 0, "Unarmed in the Mirror", "Ability_Warrior_Disarm", "debuff",
    eff(3, 278, 0, 0, eff(2, 254, 0, 0, { Mechanic = "3" })))
aura(7, "w6s_ghost", 184, 0, "Ghostwalk", "Spell_Shadow_Twilight", "cancel",
    eff(3, 25, 0, 0, eff(2, 186, 0, -25)))
aura(8, "w6s_shade", 40, 1, "Shade-Phase", "Spell_Shadow_ShadeTrueSight", "cancel", eff(2, 79, 1, -100))
aura(9, "w6s_drift_1", 261, 1 + C.PH.drift[1], "Pillar Drift", "Spell_Arcane_Blink", "debuff")
aura(10, "w6s_drift_2", 261, 1 + C.PH.drift[2], "Pillar Drift", "Spell_Arcane_Blink", "debuff")
aura(11, "w6s_drift_3", 261, 1 + C.PH.drift[3], "Pillar Drift", "Spell_Arcane_Blink", "debuff")
aura(12, "w6s_book", 261, C.PH.book, "Mystery Book", "INV_Misc_Book_06", "debuff")
aura(13, "w6s_banish", 12, 0, "Mystery Book", "INV_Misc_Book_06", "debuff", eff(2, 39, 127, 0, { Mechanic = "18" }))
shape(14, "w6s_nuke_shadow", NUKE, nil, nil, 32, "Shadow Toll", "Spell_Shadow_ShadowWordPain")
shape(15, "w6s_nuke_holy", NUKE, nil, nil, 2, "Searing Light", "Spell_Holy_SearingLight")
shape(16, "w6s_nuke_nature", NUKE, nil, nil, 8, "Held Too Long", "Spell_Nature_Drowsy")
aura(17, "w6s_shade_cloak", 69, 127, "Shade Cloak", "Spell_Shadow_AntiShadow", "buff")
aura(18, "w6s_probe", 4, 0, "Open Sky", "Spell_Nature_Cyclone", "buff", { Attributes = C.OUTDOOR })
aura(19, "w6s_holy_taken", 87, 2, "Shadowless", "Spell_Holy_SearingLightPriest", "debuff")
aura(20, "w6s_night_eyes", 17, 0, "Night Eyes", "Spell_Shadow_DetectInvisibility", "buff")
aura(21, "w6s_glow", 17, 0, "Hoarlight", "Spell_Frost_FrostWard", "debuff",
    eff(3, 185, 0, 15, eff(2, 38, 16, 0, { AttributesEx = C.PURGE })))
aura(22, "w6s_far_seen", 152, 0, "Seen From Afar", "Spell_Holy_MindVision", "debuff")
aura(23, "w6s_revealed", 38, 16, "Revealed", "Spell_Holy_SearingLight", "debuff", { AttributesEx = C.PURGE })
aura(24, "w6s_shared_glow", 54, 0, "Shared Glow", "Spell_Frost_FrostWard", "buff")
veil(25, "w6s_veil_mist", "Druid Mist", "Spell_Frost_ArcticWinds")
sight(26, "w6s_mist_sight", "Mist-Piercer", "Ability_Hunter_EagleEye", "buff")
veil(27, "w6s_veil_fern", "Fern-Seed Veil", "INV_Misc_Herb_11")
veil(28, "w6s_pebble", "Pebble Under the Tongue", "INV_Stone_02", eff(2, 27, 0, 0))
aura(29, "w6s_mk_backward", 4, 0, "Backward Feet", "Ability_Rogue_Sprint", "buff")
aura(30, "w6s_tracker", 17, 0, "Tracker's Eye", "Ability_Hunter_SniperShot", "buff")
veil(31, "w6s_veil_blink", "Blink Vanish", "Spell_Magic_LesserInvisibilty")
veil(32, "w6s_veil_rank", "Rank-Gated Stealth", "Ability_Stealth")
sight(33, "w6s_see_rank", "Higher Rank", "Spell_Shadow_DetectInvisibility", "buff")
aura(34, "w6s_unseen_sight", 91, 0, "Unwritten Name", "Spell_Shadow_GatherShadows", "debuff")
aura(35, "w6s_named_sight", 91, 0, "Named Aloud", "Spell_Shadow_UnholyFrenzy", "debuff")
aura(36, "w6s_mk_named", 4, 0, "Named Aloud", "Spell_Shadow_UnholyFrenzy", "buff")
aura(37, "w6s_mk_breath", 4, 0, "Held Breath", "Spell_Frost_FrozenCore", "buff")
aura(38, "w6s_breath_sight", 91, 0, "Breath Unheard", "Spell_Frost_FrozenCore", "debuff")
aura(39, "w6s_kraken", 82, 0, "Kraken Lungs", "Spell_Shadow_DemonBreath", "buff")
aura(40, "w6s_kraken_power", 79, 127, "Breath Held", "Spell_Nature_UnrelentingStorm", "buff")
for i, entry in ipairs(C.PROPS) do
    aura(40 + i, "w6s_prop_" .. i, 56, entry, "Instant Disguise", "INV_Misc_Bag_10", "cancel")
end
aura(45, "w6s_still", 152, 0, "Still as a Prop", "INV_Misc_Bag_10", "buff")
aura(46, "w6s_crawl", 16, 1, "Shadowcrawl", "Ability_Stealth", "cancel",
    eff(3, 60, 0, 0, eff(2, 31, 0, 30, { AuraInterruptFlags = C.CRAWL_BREAK })))
aura(47, "w6s_mk_ashen", 4, 0, "Ashen Kill", "Spell_Fire_Incinerate", "buff")
aura(48, "w6s_mk_clamour", 4, 0, "Clamour", "Spell_Shadow_DeathScream", "debuff")
aura(49, "w6s_hush", 152, 0, "Hush", "Spell_Holy_Silence", "buff")
aura(50, "w6s_mk_silent", 4, 0, "Silent Casting", "Spell_Shadow_ImpPhaseShift", "buff")
aura(51, "w6s_mk_loud", 4, 0, "Loud Magic", "Spell_Holy_PowerInfusion", "buff")
aura(52, "w6s_wordless", 152, 0, "Wordless Flight", "Spell_Holy_Silence", "cancel")
aura(53, "w6s_black_dog", 38, 16, "Black Dog Blood", "Spell_Shadow_BloodBoil", "debuff",
    eff(3, 38, 56, 0, eff(2, 38, 18, 0, { AttributesEx = C.PURGE })))
aura(54, "w6s_black_dog_shift", 38, 36, "Black Dog Blood", "Spell_Shadow_BloodBoil", "debuff",
    { AttributesEx = C.PURGE })
aura(55, "w6s_mk_corporeal", 4, 0, "Corporeal", "Spell_Holy_DevotionAura", "buff")
aura(56, "w6s_mk_anchored", 4, 0, "Anchored Here", "Spell_Nature_EarthBindTotem", "buff")
aura(57, "w6s_mk_mist_hook", 4, 0, "Mist Hook", "INV_Misc_Hook_01", "buff")
aura(58, "w6s_mk_toll", 4, 0, "Shadow Toll", "Spell_Shadow_ShadowWordPain", "debuff")
aura(59, "w6s_mk_drift", 4, 0, "Pillar Drift", "Spell_Arcane_Blink", "debuff")

local SID = E.SHAPE_ID

-- Data rows ---------------------------------------------------------------------------------------
-- id (stable forever, at most 32 characters), anchor (the recipe idea's main essence; Blood -> life,
-- Fate -> chaos, Space -> motion, Void -> shadow, Sound -> mind).

local ROWS = {
    { id = "crosshatched", anchor = "motion", name = "Crosshatched", effect = "Half in another city: only every other foe can see or target it", ward = "Breach: you see through alchemical veils" },
    { id = "warren_step", anchor = "shadow", name = "Warren Step", effect = "Steps into an overlapping layer: foes outside cannot see it, but the layer's own denizens attack it" },
    { id = "mirror_keep", anchor = "light", name = "Mirror Keep", effect = "Slips into a mirror layer with its group; the foe it has selected is dragged in unarmed" },
    { id = "ghostwalk", anchor = "shadow", name = "Ghostwalk", effect = "Spectral: attacks often miss it, but it cannot attack, loot or open anything", ward = "Mist Hook: hostile ghosts near you are pulled out of the mist" },
    { id = "shade_phase", anchor = "shadow", name = "Shade-Phase", effect = "Physical blows pass through it and its own pass through everything; staying thin strips its buffs", ward = "Corporeal: you cannot be phased, and phased foes near you become hittable" },
    { id = "pillar_drift", anchor = "motion", name = "Pillar Drift", effect = "Every few seconds it slips into another version of the area with other foes in it (a creature is banished a moment)", ward = "Anchored Here: you cannot be phased away", harmful = true },
    { id = "mystery_book", anchor = "motion", name = "Mystery Book", effect = "Pulled into a pocket room until it finds the hidden clue; a creature is banished a moment", harmful = true },
    { id = "shadow_toll", anchor = "shadow", name = "Shadow Toll", effect = "Safe in daylight, but heavy shadow damage every second indoors or at night", ward = "Shade Cloak: a shield that holds only indoors or at night", harmful = true },
    { id = "shadowless", anchor = "light", name = "Shadowless", effect = "Daylight, fires and holy spells burn it; indoors and at night it is safe and sees well", harmful = true },
    { id = "hoarlight", anchor = "light", name = "Hoarlight", effect = "Glows: reveals stealthed foes near it, is seen from afar and hit by ranged attacks, and can never stealth", ward = "Shared Glow: the glow lights up your group instead, raising their hit chance", harmful = true },
    { id = "druid_mist", anchor = "shadow", name = "Druid Mist", effect = "A mist ring hides your side while they walk slowly inside it; running or leaving reveals them", ward = "Mist-Piercer: you see through mists and veils" },
    { id = "fern_seed_veil", anchor = "life", name = "Fern-Seed Veil", effect = "Unseen out in the wilds; seen indoors, in towns and in water" },
    { id = "pebble_tongue", anchor = "earth", name = "Pebble Under the Tongue", effect = "Unseen while it keeps the pebble, but it cannot cast or speak" },
    { id = "backward_feet", anchor = "motion", name = "Backward Feet", effect = "Creatures chasing it that lose sight of it run off the wrong way", ward = "Tracker's Eye: false trails do not fool you, and you spot the hidden a little better" },
    { id = "blink_vanish", anchor = "shadow", name = "Blink Vanish", effect = "Every few seconds it blinks out of sight for a moment (out of combat)" },
    { id = "rank_gated_stealth", anchor = "shadow", name = "Rank-Gated Stealth", effect = "Unseen by anything of lower level" },
    { id = "unwritten_name", anchor = "shadow", name = "Unwritten Name", effect = "Demons and undead barely notice it unless it walks into them", ward = "Named Aloud: demons and undead near you turn toward you" },
    { id = "held_breath", anchor = "cold", name = "Held Breath", effect = "While it stands still and does nothing, undead cannot perceive it; holding too long chokes it" },
    { id = "kraken_lungs", anchor = "storm", name = "Kraken Lungs", effect = "Breathes no air: smoke clouds cannot reach it, and its damage grows while it does not cast" },
    { id = "instant_disguise", anchor = "mind", name = "Instant Disguise", effect = "Looks like a keg, haystack, crate or barrel, ignored while still; each move swaps the prop" },
    { id = "shadowcrawl", anchor = "shadow", name = "Shadowcrawl", effect = "A fast, low shadow that cannot be noticed but cannot attack or cast" },
    { id = "ashen_kill", anchor = "shadow", name = "Ashen Kill", effect = "Creatures it kills crumble to ash once looted" },
    { id = "clamour", anchor = "mind", name = "Clamour", effect = "Every action it takes makes noise, and creatures nearby come to look (a creature takes more damage)", ward = "Hush: your actions make no sound, and creatures notice you later", harmful = true },
    { id = "silent_casting", anchor = "shadow", name = "Silent Casting", effect = "Its spells show no cast bar or casting until they land", ward = "Loud Magic: you see and hear every silent cast" },
    { id = "wordless_flight", anchor = "motion", name = "Wordless Flight", effect = "Makes no sound: no chat, no combat text for others, and creatures notice it later" },
    { id = "black_dog_blood", anchor = "life", name = "Black Dog Blood", effect = "Stealth, invisibility, disguises and shapeshifts are torn off and cannot be put back on for a while", harmful = true },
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
-- S[id][guid string] = { guid, until_, ... }; ward flags live as S["f_<name>"].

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

local function left(st)
    return st.until_ - now()
end

local function has_flag(k, name)
    return active("f_" .. name, k) ~= nil
end

local function any(ids)
    for i = 1, #ids do
        if next(S[ids[i]]) ~= nil then
            return true
        end
    end
    return false
end

local L = {
    acted = {}, -- unit key -> last time it dealt damage or cast (Held Breath)
    cast = {}, -- player key -> last time it cast (Kraken Lungs)
    hit = {}, -- unit key -> last time it took damage (Held Breath)
    noise = {}, -- unit key -> last noise (Clamour)
    den = {}, -- denizen key -> { guid, owner, until_ }
    elig = {}, -- creature entry -> may be copied as a denizen
    mists = {}, -- { map, inst, x, y, until_ }
    muted = {}, -- player key -> last "you cannot speak" note
    misled = {}, -- creature key -> until (Backward Feet)
}

local F = {}
local NOOP = function() end
local OWN = 0 -- > 0 while this file casts its own shapes (the cast hook ignores them)
local EMIT = 0 -- > 0 while this file deals its own damage (the damage handler ignores it)

local function cast(u, k, amount, ms)
    OWN = OWN + 1
    local ok, r = pcall(E.cast, u, k, amount or 0, ms)
    OWN = OWN - 1
    if not ok then
        log("cast " .. tostring(k) .. ": " .. tostring(r))
        return false
    end
    return r
end

local function uncast(u, k)
    local id = SID[k]
    if id and u:HasAura(id) then
        u:RemoveAura(id)
    end
end

local function holds(u, k)
    local id = SID[k]
    return id ~= nil and u:HasAura(id)
end

-- Labelled damage, the unit's own nuke shape on itself. On a player at most `cap` of its health and
-- never lethal.
local function nuke(u, school, amount, cap)
    amount = math.floor(amount or 0)
    if is_player(u) then
        amount = math.min(amount, math.floor(u:GetMaxHealth() * (cap or 0.05)), u:GetHealth() - 1)
    end
    if amount < 1 or u:IsDead() then
        return
    end
    EMIT = EMIT + 1
    cast(u, "w6s_nuke_" .. school, amount)
    EMIT = EMIT - 1
end

-- The brewer (the engine sets brew.by / brew.brewer to the user's GUID), on u's map.
function F.brewer(u, brew)
    local g = brew and (brew.by or brew.brewer)
    if g then
        return fetch(u, g)
    end
    return nil
end

-- A player on the brewer's side: the brewer, a group member, or the same team. Helpful hiding and
-- every ward of this file land only here (never on a foe through a splash).
function F.ally(u, brew)
    if not u or not is_player(u) or u:IsDead() then
        return false
    end
    local g = brew and (brew.by or brew.brewer)
    if not g then
        return false
    end
    if tostring(g) == key(u) then
        return true
    end
    local b = fetch(u, g)
    if not b or not is_player(b) then
        return false
    end
    return b:IsInSameGroupWith(u) or b:GetTeam() == u:GetTeam()
end

-- May u be moved into another phase (not a Corporeal or Anchored holder)?
function F.phasable(u)
    local k = key(u)
    return not has_flag(k, "corporeal") and not has_flag(k, "anchored")
end

local function flag(u, name, ms, mark)
    local st = begin("f_" .. name, u, ms)
    cast(u, mark or "w6s_mk_ward", 0, ms)
    return st
end

-- Behaviour: a harmful effect without a ward does nothing under Ward (as the engine's own); every
-- ward lands on the brewer's side only; bodies are pcalled so one failing effect cannot stop the rest
-- of a brew.
local function define(id, apply, ward)
    if SKIP[id] then
        return
    end
    local function guarded(fn, is_ward)
        return function(u, s, amt, d, brew)
            if not u or u:IsDead() then
                return
            end
            if is_ward and not F.ally(u, brew) then
                return
            end
            local ok, err = pcall(fn, u, s, amt, d, brew)
            if not ok then
                log(id .. (is_ward and " ward: " or ": ") .. tostring(err))
            end
        end
    end
    if not ward and HARMFUL[id] then
        ward = NOOP
    end
    E.define(id, guarded(apply, false), ward and guarded(ward, true) or nil)
end

-- Places ---------------------------------------------------------------------------------------------

-- Outdoors: a player keeps the outdoor-only probe aura (cast again if missing; the core removes it
-- indoors, Player.cpp UpdateArea); a creature counts as outdoors on the four continents.
function F.outdoors(u, ms)
    if not is_player(u) then
        return C.CONTINENTS[u:GetMapId()] == true
    end
    local id = SID.w6s_probe
    if not id then
        return true
    end
    if not u:HasAura(id) then
        cast(u, "w6s_probe", 0, math.max(1000, math.floor(ms or 60000)))
    end
    return u:HasAura(id)
end

function F.night()
    local h = os.date("*t").hour
    return h >= 21 or h < 6
end

-- Forge and cooking-fire objects (spell focus 3 and 4), read once.
local FIRES = {}
do
    local ok, err = pcall(function()
        local q = WorldDBQuery("SELECT entry FROM gameobject_template WHERE type = 8 AND Data0 IN (3, 4)")
        if q then
            repeat
                FIRES[q:GetUInt32(0)] = true
            until not q:NextRow()
        end
    end)
    if not ok then
        log("fire objects: " .. tostring(err))
    end
end

function F.near_fire(u)
    for _, go in ipairs(u:GetGameObjectsInRange(5) or {}) do
        if FIRES[go:GetEntry()] then
            return true
        end
    end
    return false
end

-- A town: a capital zone, or a resting place (inn or city flag).
function F.in_town(p)
    if C.CITIES[p:GetZoneId()] then
        return true
    end
    return bit_set(p:GetUInt32Value(C.PLAYER_FLAGS), 32)
end

function F.stealthed(u)
    return bit_set(u:GetByteValue(C.BYTES_1, 2), 2)
end

-- Lookups at load: which clue book and which props exist in this world DB.
local BOOK, PROPS = nil, {}
do
    local ok, err = pcall(function()
        local have = {}
        local q = WorldDBQuery("SELECT entry FROM gameobject_template WHERE entry IN (" .. table.concat(C.BOOK_GO, ", ") .. ")")
        if q then
            repeat
                have[q:GetUInt32(0)] = true
            until not q:NextRow()
        end
        for _, e in ipairs(C.BOOK_GO) do
            if have[e] and not BOOK then
                BOOK = e
            end
        end
        local q2 = WorldDBQuery("SELECT entry FROM creature_template WHERE entry IN (" .. table.concat(C.PROPS, ", ") .. ")")
        local props = {}
        if q2 then
            repeat
                props[q2:GetUInt32(0)] = true
            until not q2:NextRow()
        end
        for i, e in ipairs(C.PROPS) do
            if props[e] then
                table.insert(PROPS, i)
            end
        end
    end)
    if not ok then
        log("lookups: " .. tostring(err))
    end
    if not BOOK then
        log("no clue book object found: Mystery Book frees players at its end only")
    end
end

-- Denizens ------------------------------------------------------------------------------------------

-- An entry may be copied when no quest needs its kill, it gives no kill credit or reputation and it
-- runs no script (cached per entry).
function F.eligible(entry)
    local v = L.elig[entry]
    if v ~= nil then
        return v
    end
    local ok = WorldDBQuery(string.format("SELECT 1 FROM creature_template WHERE entry = %d AND KillCredit1 = 0 "
        .. "AND KillCredit2 = 0 AND ScriptName = '' AND AIName = ''", entry)) ~= nil
    if ok and WorldDBQuery(string.format("SELECT 1 FROM quest_template WHERE RequiredNpcOrGo1 = %d OR "
        .. "RequiredNpcOrGo2 = %d OR RequiredNpcOrGo3 = %d OR RequiredNpcOrGo4 = %d LIMIT 1", entry, entry, entry,
        entry)) then
        ok = false
    end
    if ok and WorldDBQuery("SELECT 1 FROM creature_onkill_reputation WHERE creature_id = " .. entry .. " LIMIT 1") then
        ok = false
    end
    L.elig[entry] = ok
    return ok
end

-- Entries of plain hostile creatures near u, close to its level. Call before u leaves the phase.
function F.denizen_entries(u)
    local lvl, list, seen = u:GetLevel(), {}, {}
    for _, c in ipairs(plain_foes(u, 40)) do
        local e = c:GetEntry()
        if not seen[e] and not c:IsElite() and not L.den[key(c)] and math.abs(c:GetLevel() - lvl) <= 5 then
            seen[e] = true
            if F.eligible(e) then
                table.insert(list, e)
            end
        end
    end
    return list
end

-- One timed copy of `entry` 8-12 yd from u, in `phase` only, that attacks u. Returns its GUID.
function F.spawn_denizen(u, entry, phase, ms)
    local x, y, z = u:GetRelativePoint(8 + math.random() * 4, math.random() * 2 * math.pi)
    if type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then
        return nil
    end
    local cr = u:SpawnCreature(entry, x, y, z, u:GetO(), C.TIMED_DESPAWN, math.floor(ms) + 2000)
    if not cr then
        return nil
    end
    cr:SetPhaseMask(phase, true)
    cr:SetLootMode(0)
    local g = cr:GetGUID()
    L.den[key(cr)] = { guid = g, owner = key(u), until_ = now() + ms + 10000 }
    later(u, 400, function(x2)
        local c = fetch(x2, g)
        if c and not c:IsDead() and not x2:IsDead() then
            c:AttackStart(x2)
        end
    end)
    return g
end

function F.despawn(u, guids)
    for _, g in ipairs(guids or {}) do
        local c = fetch(u, g)
        if c and is_creature(c) then
            c:DespawnOrUnsummon(0)
        end
        L.den[tostring(g)] = nil
    end
end

-- M4 Crosshatched -------------------------------------------------------------------------------------
-- Veiled; every other foe (by GUID parity) gets sight of veils while it is near.

define("crosshatched", function(u, s, amt, d, brew)
    if not F.ally(u, brew) then
        return
    end
    local ms = span(d, 60000)
    local k = key(u)
    if not cast(u, "w6s_veil_cross", C.VEIL, ms) then
        return
    end
    local st = begin("crosshatched", u, ms, { viewers = {} })
    local parity = u:GetGUIDLow() % 2
    every(u, "crosshatched", 1500, ms, function(x)
        if S.crosshatched[k] ~= st or not holds(x, "w6s_veil_cross") then
            return false
        end
        local rest = left(st)
        if rest < 500 then
            return false
        end
        for _, v in ipairs(hostiles(x, 40)) do
            local vk = key(v)
            if (v:GetGUIDLow() + parity) % 2 == 0 and not st.viewers[vk] then
                st.viewers[vk] = v:GetGUID()
                cast(v, "w6s_see_cross", 0, math.floor(rest))
            end
        end
    end, function(x)
        if S.crosshatched[k] == st then
            finish("crosshatched", k, st)
            uncast(x, "w6s_veil_cross")
        end
        for _, g in pairs(st.viewers) do
            local v = fetch(x, g)
            if v then
                uncast(v, "w6s_see_cross")
            end
        end
    end)
end, function(u, s, amt, d)
    cast(u, "w6s_breach", 0, span(d, 600000))
end)

-- M5 Warren Step --------------------------------------------------------------------------------------

define("warren_step", function(u, s, amt, d, brew)
    if not F.ally(u, brew) or not F.phasable(u) then
        return
    end
    local ms = span(d, 20000)
    local entries = F.denizen_entries(u) -- before the step: afterwards the world's creatures are gone
    if not cast(u, "w6s_warren", 0, ms) then
        return
    end
    local k = key(u)
    local st = begin("warren", u, ms, { den = {} })
    tell(u, "You step into the warren: only its own denizens see you now.")
    for i = 1, math.min(#entries, s >= 5 and 2 or 1) do
        local g = F.spawn_denizen(u, entries[math.random(1, #entries)], C.PH.warren, ms)
        if g then
            table.insert(st.den, g)
        end
    end
    every(u, "warren", 1000, ms, function(x)
        if S.warren[k] ~= st or not holds(x, "w6s_warren") then
            return false
        end
    end, function(x)
        if S.warren[k] == st then
            finish("warren", k, st)
            uncast(x, "w6s_warren")
        end
        -- Old denizens always go: a reapplied Warren Step starts its own set.
        F.despawn(x, st.den)
    end)
end)

-- M6 Mirror Keep ---------------------------------------------------------------------------------------

define("mirror_keep", function(u, s, amt, d, brew)
    if not F.ally(u, brew) or not F.phasable(u) then
        return
    end
    local ms = span(d, 20000)
    local k = key(u)
    -- The selected foe, found before the keep closes (afterwards it is in another phase).
    local sel = u:GetSelection()
    local foe
    if sel and (is_creature(sel) or is_player(sel)) and not sel:IsDead() and not is_boss(sel) and not is_trigger(sel) then
        for _, v in ipairs(hostiles(u, 30)) do
            if key(v) == key(sel) then
                foe = v
            end
        end
    end
    -- A player dragged into the keep must never be phased in a battleground or arena (it would hide
    -- them from their team for the cap's length); the disarm still applies when they are here.
    if foe and is_player(foe) then
        local fmap = foe:GetMap()
        if fmap and (fmap:IsBattleground() or fmap:IsBattleArena()) then
            foe = nil
        end
    end
    local members = {}
    for _, p in ipairs(u:GetPlayersInRange(15, 2, 1) or {}) do
        if key(p) ~= k and u:IsInSameGroupWith(p) and F.phasable(p) then
            table.insert(members, p)
        end
    end
    if not cast(u, "w6s_mirror", 0, ms) then
        return
    end
    local st = begin("mirror", u, ms, { inside = {} })
    for _, p in ipairs(members) do
        if cast(p, "w6s_mirror", 0, ms) then
            st.inside[key(p)] = p:GetGUID()
            tell(p, u:GetName() .. " takes you into the Mirror Keep.")
        end
    end
    if foe and F.phasable(foe) then
        local fm = is_player(foe) and math.min(ms, PCAP.drag) or math.min(ms, 10000)
        if cast(foe, "w6s_mirror", 0, fm) then
            st.inside[key(foe)] = foe:GetGUID()
            cast(foe, "w6s_disarm", 0, is_player(foe) and math.min(fm, PCAP.disarm) or fm)
            tell(foe, "You are dragged into a mirror, unarmed.")
        end
    end
    tell(u, "The Mirror Keep closes around you.")
    every(u, "mirror", 1000, ms, function(x)
        if S.mirror[k] ~= st or not holds(x, "w6s_mirror") then
            return false
        end
    end, function(x)
        local cur = S.mirror[k]
        if cur == st then
            finish("mirror", k, st)
            uncast(x, "w6s_mirror")
        end
        -- Release this run's members and dragged foe, except whoever the new run took over.
        local keep = (cur and cur ~= st) and cur.inside or {}
        for kk, g in pairs(st.inside) do
            if not keep[kk] then
                local v = fetch(x, g)
                if v then
                    uncast(v, "w6s_mirror")
                    uncast(v, "w6s_disarm")
                end
            end
        end
    end)
end)

-- M7 Ghostwalk (SIMPLIFY) ---------------------------------------------------------------------------
-- Attackers miss more, no attacking (pacify), and the packet hooks below refuse looting and using
-- objects. A Mist Hook holder hostile to it within 8 yd pulls it out.

define("ghostwalk", function(u, s, amt, d)
    if is_boss(u) then
        return
    end
    local ms = span(d, 30000)
    if not cast(u, "w6s_ghost", -pct(s, 6, 60), ms) then
        return
    end
    local k = key(u)
    local st = begin("ghost", u, ms)
    tell(u, "You turn to grey mist: blows pass through you, and your hands pass through everything.")
    every(u, "ghost", 1000, ms, function(x)
        if S.ghost[k] ~= st or not holds(x, "w6s_ghost") then
            return false
        end
        if next(S.f_mist_hook) ~= nil then
            for _, v in ipairs(hostiles(x, 8)) do
                if has_flag(key(v), "mist_hook") then
                    tell(x, v:GetName() .. " hooks you out of the mist.")
                    return false
                end
            end
        end
    end, function(x)
        if S.ghost[k] == st then
            finish("ghost", k, st)
        end
        uncast(x, "w6s_ghost")
    end)
end, function(u, s, amt, d)
    flag(u, "mist_hook", span(d, 600000), "w6s_mk_mist_hook")
end)

-- M8 Shade-Phase -----------------------------------------------------------------------------------
-- Immune to physical damage, deals none. From the 6th second, one buff every 2 s is stripped (alchemy
-- buffs it holds, and buffs it gained while thin: ALE cannot list auras). A Corporeal holder hostile
-- to it within 8 yd makes it solid again.

function F.thin_buffs(u, st)
    local own = SID.w6s_shade
    for id = C.ALCH_LOW, C.ALCH_HIGH do
        if id ~= own and u:HasAura(id) then
            local info = GetSpellInfo(id)
            if info and info:IsPositive() then
                st.buffs[id] = true
            end
        end
    end
end

define("shade_phase", function(u, s, amt, d)
    if is_boss(u) then
        return
    end
    local ms = span(d, 15000)
    if not cast(u, "w6s_shade", 0, ms) then
        return
    end
    local k = key(u)
    local st = begin("shade", u, ms, { buffs = {}, thin_at = now() + 6000, scanned = false })
    every(u, "shade", 1000, ms, function(x, n)
        if S.shade[k] ~= st or not holds(x, "w6s_shade") then
            return false
        end
        if next(S.f_corporeal) ~= nil then
            for _, v in ipairs(hostiles(x, 8)) do
                if has_flag(key(v), "corporeal") then
                    tell(x, v:GetName() .. " drags you back into the solid world.")
                    return false
                end
            end
        end
        if now() >= st.thin_at and n % 2 == 0 then
            if not st.scanned then
                st.scanned = true
                F.thin_buffs(x, st)
            end
            for id in pairs(st.buffs) do
                st.buffs[id] = nil
                if x:HasAura(id) then
                    x:RemoveAura(id)
                    tell(x, "You are stretched thin: a blessing slips off you.")
                    break
                end
            end
        end
    end, function(x)
        if S.shade[k] == st then
            finish("shade", k, st)
        end
        uncast(x, "w6s_shade")
    end)
end, function(u, s, amt, d)
    flag(u, "corporeal", span(d, 600000), "w6s_mk_corporeal")
end)

-- M9 Pillar Drift ----------------------------------------------------------------------------------
-- Players only: every 5 s the next of three layers (each also keeps the normal world); each layer holds
-- one denizen, met the first time the player drifts into it.

define("pillar_drift", function(u, s, amt, d)
    if is_creature(u) then
        -- A creature has no other version of the area to meet (it did nothing there until
        -- 2026-12-06): it slips out of this one for a moment, banished as by Mystery Book, for 2 s
        -- plus 0.4 s per strength and at most 6 s.
        if not is_boss(u) and not is_trigger(u) then
            cast(u, "w6s_banish", 0, math.min(6000, math.floor(2000 + s * 400)))
        end
        return
    end
    if not is_player(u) or not F.phasable(u) then
        return
    end
    local ms = span(d, 30000)
    local k = key(u)
    local st = begin("drift", u, ms, { den = {}, layer = 0, met = {}, entries = F.denizen_entries(u) })
    cast(u, "w6s_mk_drift", 0, ms)
    local function drift(x)
        local nxt = st.layer % 3 + 1
        for i = 1, 3 do
            if i ~= nxt then
                uncast(x, "w6s_drift_" .. i)
            end
        end
        local rest = math.floor(left(st))
        if rest < 500 or not cast(x, "w6s_drift_" .. nxt, 0, rest) then
            return false
        end
        st.layer = nxt
        if not st.met[nxt] and #st.entries > 0 then
            st.met[nxt] = true
            local g = F.spawn_denizen(x, st.entries[math.random(1, #st.entries)], C.PH.drift[nxt], rest)
            if g then
                table.insert(st.den, g)
            end
        end
        return true
    end
    if not drift(u) then
        finish("drift", k, st)
        return
    end
    tell(u, "The world slides sideways under your feet.")
    every(u, "drift", 5000, ms, function(x)
        if S.drift[k] ~= st or not F.phasable(x) then
            return false
        end
        return drift(x)
    end, function(x)
        if S.drift[k] == st then
            finish("drift", k, st)
            for i = 1, 3 do
                uncast(x, "w6s_drift_" .. i)
            end
            uncast(x, "w6s_mk_drift")
        end
        F.despawn(x, st.den)
    end)
end, function(u, s, amt, d)
    flag(u, "anchored", span(d, 600000), "w6s_mk_anchored")
    for i = 1, 3 do
        uncast(u, "w6s_drift_" .. i)
    end
end)

-- M10 Mystery Book (players: pocket phase and a clue to find; creatures: a short banish) -------------

define("mystery_book", function(u, s, amt, d)
    if is_boss(u) or is_trigger(u) then
        return
    end
    if is_creature(u) then
        cast(u, "w6s_banish", 0, math.min(span(d, 6000), 6000))
        return
    end
    if not F.phasable(u) then
        return
    end
    local ms = math.min(span(d, PCAP.book), PCAP.book)
    local k = key(u)
    -- The clue: a book 10-15 yd away, in the pocket phase only.
    local clue, cx, cy
    if BOOK then
        local x, y, z = u:GetRelativePoint(10 + math.random() * 5, math.random() * 2 * math.pi)
        if type(x) == "number" and type(y) == "number" and type(z) == "number" then
            local go = u:SummonGameObject(BOOK, x, y, z, 0, math.ceil(ms / 1000) + 2)
            if go then
                go:SetPhaseMask(C.PH.book, true)
                clue, cx, cy = go:GetGUID(), x, y
            end
        end
    end
    if not cast(u, "w6s_book", 0, ms) then
        if clue then
            local go = u:GetMap():GetWorldObject(clue)
            if go then
                go:Despawn()
            end
        end
        return
    end
    local st = begin("book", u, ms, { clue = clue })
    tell(u, clue and "Pages close around you. Somewhere in this room lies the clue that lets you out."
        or "Pages close around you.")
    every(u, "book", 500, ms, function(x)
        if S.book[k] ~= st or not holds(x, "w6s_book") then
            return false
        end
        if cx and flat(x, cx, cy) <= 3 then
            tell(x, "You find the clue, and the book lets you go.")
            return false
        end
    end, function(x)
        if S.book[k] == st then
            finish("book", k, st)
            uncast(x, "w6s_book")
        end
        if clue then
            local go = x:GetMap():GetWorldObject(clue)
            if go then
                go:Despawn()
            end
        end
    end)
end)

-- M12 Shadow Toll (SIMPLIFY) --------------------------------------------------------------------------

function F.dark(u, ms)
    return F.night() or not F.outdoors(u, ms)
end

define("shadow_toll", function(u, s, amt, d)
    local ms = span(d, 60000)
    local k = key(u)
    local st = begin("toll", u, ms)
    cast(u, "w6s_mk_toll", 0, ms)
    every(u, "toll", 1000, ms, function(x)
        if S.toll[k] ~= st then
            return false
        end
        if F.dark(x, left(st)) then
            nuke(x, "shadow", amt * 0.6, 0.05)
        end
    end, function(x)
        if S.toll[k] == st then
            finish("toll", k, st)
            uncast(x, "w6s_mk_toll")
        end
    end)
end, function(u, s, amt, d)
    local ms = span(d, 600000)
    local k = key(u)
    local st = flag(u, "shade_cloak", ms)
    local last = 0
    every(u, "shade_cloak", 2000, ms, function(x)
        if S.f_shade_cloak[k] ~= st then
            return false
        end
        if F.dark(x, left(st)) then
            if not holds(x, "w6s_shade_cloak") and now() - last >= 10000 then
                last = now()
                cast(x, "w6s_shade_cloak", amt * 2, math.floor(math.min(left(st), 30000)))
            end
        else
            uncast(x, "w6s_shade_cloak")
        end
    end, function(x)
        if S.f_shade_cloak[k] == st then
            uncast(x, "w6s_shade_cloak")
        end
    end)
end)

-- M13 Shadowless (SIMPLIFY) ----------------------------------------------------------------------------

define("shadowless", function(u, s, amt, d)
    local ms = span(d, 120000)
    local k = key(u)
    cast(u, "w6s_holy_taken", pct(s, 4, 40), ms)
    local st = begin("shadowless", u, ms)
    every(u, "shadowless", 2000, ms, function(x)
        if S.shadowless[k] ~= st then
            return false
        end
        local rest = math.floor(left(st))
        local day_out = not F.night() and F.outdoors(x, rest)
        if day_out or F.near_fire(x) then
            uncast(x, "w6s_night_eyes")
            nuke(x, "holy", amt * 0.5, 0.04)
        elseif not holds(x, "w6s_night_eyes") and rest > 500 then
            cast(x, "w6s_night_eyes", s * 10, rest)
        end
    end, function(x)
        if S.shadowless[k] == st then
            finish("shadowless", k, st)
            uncast(x, "w6s_night_eyes")
        end
    end)
end)

-- M15 Hoarlight ----------------------------------------------------------------------------------------
-- The glow: sees stealth far, cannot stealth (state immunity to stealth, purging), ranged hits land.
-- A glowing player reveals stealthed foes within 15 yd (a 4 s stealth immunity on them).

define("hoarlight", function(u, s, amt, d)
    if is_boss(u) then
        return
    end
    local ms = span(d, 60000)
    if not cast(u, "w6s_glow", s * 15, ms) then
        return
    end
    cast(u, "w6s_far_seen", math.floor(s * 2), ms)
    if not is_player(u) then
        return
    end
    local k = key(u)
    local st = begin("glow", u, ms)
    every(u, "glow", 2000, ms, function(x)
        if S.glow[k] ~= st or not holds(x, "w6s_glow") then
            return false
        end
        for _, v in ipairs(hostiles(x, 15)) do
            if not is_boss(v) and F.stealthed(v) then
                cast(v, "w6s_revealed", 0, 4000)
                tell(v, "A cold glow strips the shadows off you.")
            end
        end
    end, function(x)
        if S.glow[k] == st then
            finish("glow", k, st)
        end
    end)
end, function(u, s, amt, d)
    local ms = span(d, 120000)
    local k = key(u)
    local st = flag(u, "shared_glow", ms)
    every(u, "shared_glow", 3000, ms, function(x)
        if S.f_shared_glow[k] ~= st then
            return false
        end
        local rest = math.floor(math.min(left(st), 4000))
        if rest < 500 then
            return false
        end
        for _, p in ipairs(x:GetPlayersInRange(20, 2, 1) or {}) do
            if key(p) ~= k and x:IsInSameGroupWith(p) then
                cast(p, "w6s_shared_glow", pct(s, 1, 10), rest)
            end
        end
    end)
end)

-- M16 Druid Mist -----------------------------------------------------------------------------------------
-- One 8 yd ring per spot (a splash calls this once per unit hit: the first one makes the mist). Each
-- second, the brewer's side inside it that moved at most walking pace since the last second and is out
-- of combat is veiled; runners, fighters and leavers are revealed.

function F.mist_at(u, x, y)
    local map, t = u:GetMapId(), now()
    for _, m in ipairs(L.mists) do
        if m.map == map and m.until_ > t and (m.x - x) ^ 2 + (m.y - y) ^ 2 < 16 then
            return m
        end
    end
    return nil
end

function F.mist_tick(c, rec)
    local seen = {}
    local rest = math.floor(rec.until_ - now())
    for _, p in ipairs(c:GetPlayersInRange(8, 0, 1) or {}) do
        local pk = key(p)
        if F.ally(p, rec.brew) then
            seen[pk] = p:GetGUID()
            local last = rec.pos[pk]
            local px, py = p:GetX(), p:GetY()
            rec.pos[pk] = { px, py }
            local slow = last ~= nil and math.sqrt((px - last[1]) ^ 2 + (py - last[2]) ^ 2) <= 3.5
            if slow and not p:IsInCombat() and not p:IsMounted() then
                if not holds(p, "w6s_veil_mist") and rest > 500 then
                    cast(p, "w6s_veil_mist", C.VEIL, rest)
                end
            elseif holds(p, "w6s_veil_mist") then
                uncast(p, "w6s_veil_mist")
                tell(p, "You break out of the mist's cover.")
            end
        end
    end
    for pk, g in pairs(rec.inside) do
        if not seen[pk] then
            local p = fetch(c, g)
            if p then
                uncast(p, "w6s_veil_mist")
            end
            rec.pos[pk] = nil
        end
    end
    rec.inside = seen
end

define("druid_mist", function(u, s, amt, d, brew)
    local src = brew and brew.source
    local x, y, z = u:GetX(), u:GetY(), u:GetZ()
    if src and type(src.x) == "number" then
        x, y, z = src.x, src.y, src.z
    end
    if F.mist_at(u, x, y) then
        return
    end
    local ms = span(d, 30000)
    local c = u:SpawnCreature(C.TRIGGER, x, y, z, 0, C.TIMED_DESPAWN, ms + 1000)
    if not c then
        return
    end
    local rec = { map = u:GetMapId(), x = x, y = y, until_ = now() + ms,
        brew = { by = brew and (brew.by or brew.brewer) }, pos = {}, inside = {} }
    table.insert(L.mists, rec)
    for _, p in ipairs(c:GetPlayersInRange(15, 0, 1) or {}) do
        tell(p, "A grey mist settles here: walk slowly inside it and you will not be seen.")
    end
    every(c, "mist", 1000, ms, function(cc)
        F.mist_tick(cc, rec)
    end, function(cc)
        rec.until_ = 0
        for _, g in pairs(rec.inside) do
            local p = fetch(cc, g)
            if p then
                uncast(p, "w6s_veil_mist")
            end
        end
        rec.inside = {}
    end)
end, function(u, s, amt, d)
    cast(u, "w6s_mist_sight", 0, span(d, 600000))
end)

-- M17 Fern-Seed Veil (SIMPLIFY) -----------------------------------------------------------------------

define("fern_seed_veil", function(u, s, amt, d, brew)
    if not F.ally(u, brew) then
        return
    end
    local ms = span(d, 600000)
    local k = key(u)
    local st = begin("fern", u, ms)
    every(u, "fern", 1000, ms, function(x)
        if S.fern[k] ~= st then
            return false
        end
        local rest = math.floor(left(st))
        local wild = rest > 500 and F.outdoors(x, rest) and not F.in_town(x) and not x:IsInWater()
        if wild and not x:IsInCombat() then
            if not holds(x, "w6s_veil_fern") then
                cast(x, "w6s_veil_fern", C.VEIL, rest)
            end
        elseif holds(x, "w6s_veil_fern") then
            uncast(x, "w6s_veil_fern")
        end
    end, function(x)
        if S.fern[k] == st then
            finish("fern", k, st)
        end
        uncast(x, "w6s_veil_fern")
    end)
end)

-- M18 Pebble Under the Tongue ----------------------------------------------------------------------------
-- Veil and silence in one aura (cancel it to spit the pebble out); the chat hooks keep it quiet.

define("pebble_tongue", function(u, s, amt, d, brew)
    if not F.ally(u, brew) then
        return
    end
    local ms = span(d, 180000)
    if not cast(u, "w6s_pebble", C.VEIL, ms) then
        return
    end
    local k = key(u)
    local st = begin("pebble", u, ms)
    tell(u, "You slip the pebble under your tongue. Spit it out (cancel the aura) to speak again.")
    every(u, "pebble", 1000, ms, function(x)
        if S.pebble[k] ~= st or not holds(x, "w6s_pebble") then
            return false
        end
    end, function(x)
        if S.pebble[k] == st then
            finish("pebble", k, st)
        end
        uncast(x, "w6s_pebble")
    end)
end)

-- M19 Backward Feet --------------------------------------------------------------------------------------

define("backward_feet", function(u, s, amt, d)
    if not is_player(u) or in_instance(u) then
        return
    end
    local ms = span(d, 120000)
    local k = key(u)
    cast(u, "w6s_mk_backward", 0, ms)
    local st = begin("backward", u, ms)
    every(u, "backward", 1000, ms, function(x)
        if S.backward[k] ~= st or in_instance(x) then
            return false
        end
        local t = now()
        for _, c in ipairs(plain_foes(x, 40)) do
            local ck = key(c)
            local v = c:GetVictim()
            if v and key(v) == k and (L.misled[ck] or 0) < t and not has_flag(ck, "tracker")
                and not c:IsWithinLoS(x) then
                L.misled[ck] = t + 8000
                local ax, ay = c:GetX() - x:GetX(), c:GetY() - x:GetY()
                local n = math.max(0.1, math.sqrt(ax * ax + ay * ay))
                c:ClearThreat(x)
                c:AttackStop()
                c:MoveTo(0, c:GetX() + ax / n * 15, c:GetY() + ay / n * 15, c:GetZ(), true)
                emote(c, "follows the tracks the wrong way.")
            end
        end
    end, function(x)
        if S.backward[k] == st then
            finish("backward", k, st)
        end
    end)
end, function(u, s, amt, d)
    local ms = span(d, 600000)
    flag(u, "tracker", ms)
    cast(u, "w6s_tracker", math.floor(s * 5), ms)
end)

-- M20 Blink Vanish ------------------------------------------------------------------------------------------

define("blink_vanish", function(u, s, amt, d, brew)
    if not F.ally(u, brew) then
        return
    end
    local ms = span(d, 120000)
    local k = key(u)
    local st = begin("blink", u, ms)
    every(u, "blink", 3000, ms, function(x)
        if S.blink[k] ~= st then
            return false
        end
        if not x:IsInCombat() and left(st) > 600 then
            cast(x, "w6s_veil_blink", C.VEIL, 600)
        end
    end, function(x)
        if S.blink[k] == st then
            finish("blink", k, st)
        end
    end)
end)

-- M21 Rank-Gated Stealth ------------------------------------------------------------------------------------
-- Veiled; foes and players near it of its level or higher get sight of veils while near.

define("rank_gated_stealth", function(u, s, amt, d, brew)
    if not F.ally(u, brew) then
        return
    end
    local ms = span(d, 120000)
    if not cast(u, "w6s_veil_rank", C.VEIL, ms) then
        return
    end
    local k = key(u)
    local st = begin("rank", u, ms, { viewers = {} })
    local lvl = u:GetLevel()
    local function grant(x)
        local rest = math.floor(left(st))
        if rest < 500 then
            return false
        end
        local list = hostiles(x, 40)
        for _, p in ipairs(x:GetPlayersInRange(40, 2, 1) or {}) do
            table.insert(list, p)
        end
        for _, v in ipairs(list) do
            local vk = key(v)
            if vk ~= k and v:GetLevel() >= lvl and not st.viewers[vk] then
                st.viewers[vk] = v:GetGUID()
                cast(v, "w6s_see_rank", 0, rest)
            end
        end
        return true
    end
    grant(u)
    every(u, "rank", 2000, ms, function(x)
        if S.rank[k] ~= st or not holds(x, "w6s_veil_rank") then
            return false
        end
        return grant(x)
    end, function(x)
        if S.rank[k] == st then
            finish("rank", k, st)
            uncast(x, "w6s_veil_rank")
        end
        for _, g in pairs(st.viewers) do
            local v = fetch(x, g)
            if v then
                uncast(v, "w6s_see_rank")
            end
        end
    end)
end)

-- M22 Unwritten Name -------------------------------------------------------------------------------------------
-- Hostile demons and undead near it that are not fighting get their sight shrunk to the 5 yd minimum.

local function demon_or_undead(c)
    local t = c:GetCreatureType()
    return t == C.DEMON or t == C.UNDEAD
end

define("unwritten_name", function(u, s, amt, d)
    if in_instance(u) then
        return
    end
    local ms = span(d, 600000)
    local k = key(u)
    local st = begin("unwritten", u, ms)
    every(u, "unwritten", 2000, ms, function(x)
        if S.unwritten[k] ~= st or in_instance(x) then
            return false
        end
        for _, c in ipairs(plain_foes(x, 30)) do
            if demon_or_undead(c) and not c:IsInCombat() then
                cast(c, "w6s_unseen_sight", -40, 2500)
            end
        end
    end, function(x)
        if S.unwritten[k] == st then
            finish("unwritten", k, st)
        end
    end)
end, function(u, s, amt, d)
    if in_instance(u) then
        return
    end
    local ms = span(d, 120000)
    local k = key(u)
    local st = flag(u, "named_aloud", ms, "w6s_mk_named")
    every(u, "named_aloud", 2000, ms, function(x)
        if S.f_named_aloud[k] ~= st or in_instance(x) then
            return false
        end
        for _, c in ipairs(plain_foes(x, 40)) do
            if demon_or_undead(c) and not c:IsInCombat() then
                c:SetFacingToObject(x)
                cast(c, "w6s_named_sight", 20, 2500)
            end
        end
    end)
end)

-- M23 Held Breath ----------------------------------------------------------------------------------------------
-- Players only. Standing still without casting or fighting: undead within 25 yd cannot perceive it
-- (sight shrunk, and it drops off their threat once). Casting or dealing damage lets the breath out
-- (the effect ends); after 10 s of holding it chokes, a little more each second.

define("held_breath", function(u, s, amt, d)
    if not is_player(u) then
        return
    end
    local ms = span(d, 120000)
    local k = key(u)
    cast(u, "w6s_mk_breath", 0, ms)
    local st = begin("breath", u, ms, { held = 0, x = u:GetX(), y = u:GetY(), since = now(), dropped = {} })
    every(u, "breath", 1000, ms, function(x)
        if S.breath[k] ~= st then
            return false
        end
        local t = now()
        if (L.acted[k] or 0) > st.since then
            tell(x, "You let out your breath.")
            return false
        end
        local moved = flat(x, st.x, st.y) > 0.3
        st.x, st.y = x:GetX(), x:GetY()
        if moved or x:IsCasting() or t - (L.hit[k] or 0) < 2000 then
            st.held = 0
            return
        end
        st.held = st.held + 1
        for _, c in ipairs(plain_foes(x, 25)) do
            if c:GetCreatureType() == C.UNDEAD then
                cast(c, "w6s_breath_sight", -40, 1500)
                local v = c:GetVictim()
                local ck = key(c)
                if v and key(v) == k and not st.dropped[ck] then
                    st.dropped[ck] = true
                    c:ClearThreat(x)
                end
            end
        end
        if st.held > 10 then
            nuke(x, "nature", amt * 0.1 * (st.held - 10), 0.03)
        end
    end, function(x)
        if S.breath[k] == st then
            finish("breath", k, st)
        end
        uncast(x, "w6s_mk_breath")
    end)
end)

-- M24 Kraken Lungs -------------------------------------------------------------------------------------------
-- Water breathing; smoke pulses skip it (the before_apply filter below); every 2 s without casting
-- adds damage done, and any cast resets it.

define("kraken_lungs", function(u, s, amt, d)
    local ms = span(d, 600000)
    local k = key(u)
    if not cast(u, "w6s_kraken", 0, ms) then
        return
    end
    local st = begin("kraken", u, ms, { stacks = 0, since = now() })
    every(u, "kraken", 2000, ms, function(x)
        if S.kraken[k] ~= st or not holds(x, "w6s_kraken") then
            return false
        end
        local rest = math.floor(left(st))
        if rest < 500 then
            return false
        end
        if (L.cast[k] or 0) >= st.since or x:IsCasting() then
            st.since = now()
            if st.stacks > 0 then
                st.stacks = 0
                uncast(x, "w6s_kraken_power")
            end
            return
        end
        st.since = now()
        st.stacks = math.min(10, st.stacks + 1)
        cast(x, "w6s_kraken_power", math.min(pct(s, 4, 40), st.stacks * pct(s, 0.5, 4)), rest)
    end, function(x)
        if S.kraken[k] == st then
            finish("kraken", k, st)
        end
        uncast(x, "w6s_kraken")
        uncast(x, "w6s_kraken_power")
    end)
end)

function F.kraken_skips(unit, brew)
    return brew.base == "smoke" and active("kraken", key(unit)) ~= nil
end

-- The engine's filter hook, not a wrap of E.apply: every wave file's filters share the one list, and
-- a reload replaces it with this load's closure. Runs only while someone holds Kraken Lungs.
if type(E.before_apply) == "function" and not E.w6s_smoke_filter then
    E.w6s_smoke_filter = true
    E.before_apply(function(unit, brew)
        if next(S.kraken) == nil or not unit or type(brew) ~= "table" or brew.base ~= "smoke" then
            return
        end
        return not F.kraken_skips(unit, brew)
    end)
end

-- M25 Instant Disguise --------------------------------------------------------------------------------------
-- A prop transform; standing still, creatures notice it only close by (detected range down); starting
-- to move swaps the prop.

define("instant_disguise", function(u, s, amt, d, brew)
    if not F.ally(u, brew) then
        return
    end
    if #PROPS == 0 then
        tell(u, "The disguise finds no shape to take here.")
        return
    end
    local ms = span(d, 300000)
    local k = key(u)
    local pick = math.random(1, #PROPS)
    if not cast(u, "w6s_prop_" .. PROPS[pick], 0, ms) then
        return
    end
    local st = begin("disguise", u, ms, { pick = pick, x = u:GetX(), y = u:GetY(), still = false })
    every(u, "disguise", 1000, ms, function(x)
        if S.disguise[k] ~= st or not holds(x, "w6s_prop_" .. PROPS[st.pick]) then
            return false
        end
        local rest = math.floor(left(st))
        if rest < 500 then
            return false
        end
        local moved = flat(x, st.x, st.y) > 0.3
        st.x, st.y = x:GetX(), x:GetY()
        if not moved and not st.still then
            st.still = true
            cast(x, "w6s_still", -math.floor(pct(s, 4, 30)), rest)
        elseif moved and st.still then
            st.still = false
            uncast(x, "w6s_still")
            if #PROPS > 1 then
                local old = st.pick
                st.pick = old % #PROPS + 1
                uncast(x, "w6s_prop_" .. PROPS[old])
                if not cast(x, "w6s_prop_" .. PROPS[st.pick], 0, rest) then
                    return false
                end
            end
        end
    end, function(x)
        if S.disguise[k] == st then
            finish("disguise", k, st)
        end
        for i = 1, #C.PROPS do
            uncast(x, "w6s_prop_" .. i)
        end
        uncast(x, "w6s_still")
    end)
end)

-- M26 Shadowcrawl ---------------------------------------------------------------------------------------------

define("shadowcrawl", function(u, s, amt, d, brew)
    if not F.ally(u, brew) then
        return
    end
    if cast(u, "w6s_crawl", C.VEIL, span(d, 60000)) then
        tell(u, "You drop low and become a running shadow.")
    end
end)

-- M27 Ashen Kill ------------------------------------------------------------------------------------------------
-- The kill hooks below: a creature it kills crumbles once its loot is taken (or at once if it has none).

define("ashen_kill", function(u, s, amt, d)
    if not is_player(u) then
        return
    end
    local ms = span(d, 600000)
    cast(u, "w6s_mk_ashen", 0, ms)
    begin("ashen", u, ms)
end)

function F.crumble(killer, killed)
    if not active("ashen", key(killer)) or is_boss(killed) or L.den[key(killed)] then
        return
    end
    local g = killed:GetGUID()
    every(killer, "ashen:" .. tostring(g), 1000, 60000, function(x)
        local c = fetch(x, g)
        if not c or not is_creature(c) then
            return false
        end
        if not c:IsDead() then
            return false
        end
        -- Fully looted only: gold, items and every quest item gone. A corpse with unlooted quest
        -- items is left alone (the window closes after 60 s and the corpse stays).
        local loot = c:GetLoot()
        local done = loot == nil or (loot:IsLooted() and not loot:HasQuestItems())
        if done then
            emote(c, "crumbles to ash.")
            c:RemoveCorpse()
            return false
        end
    end)
end

-- M28 Clamour ---------------------------------------------------------------------------------------------------
-- Players only, never inside a dungeon or raid; Hush and Wordless Flight holders make no sound. Each
-- action (a cast, damage dealt) at most every 3 s draws idle hostile creatures within the ring to the
-- spot.

define("clamour", function(u, s, amt, d)
    if is_creature(u) then
        -- A creature that cannot move quietly gives every blow away (it did nothing there until
        -- 2026-12-06): it takes 3% more damage per strength, at most 30%.
        if not is_trigger(u) then
            cast(u, "dmg_taken_pct", math.min(30, s * 3), span(d, 30000))
        end
        return
    end
    if not is_player(u) or in_instance(u) then
        return
    end
    local ms = span(d, 120000)
    cast(u, "w6s_mk_clamour", 0, ms)
    begin("clamour", u, ms, { ring = math.min(30, 15 + s * 2) })
end, function(u, s, amt, d)
    local ms = span(d, 600000)
    flag(u, "hush", ms)
    cast(u, "w6s_hush", -math.floor(s * 2), ms)
end)

function F.noise(u)
    local k = key(u)
    local st = active("clamour", k)
    if not st or has_flag(k, "hush") or active("wordless", k) or in_instance(u) then
        return
    end
    local t = now()
    if t - (L.noise[k] or 0) < 3000 then
        return
    end
    L.noise[k] = t
    local x, y, z = u:GetX(), u:GetY(), u:GetZ()
    later(u, 1, function(p)
        local n = 0
        for _, c in ipairs(plain_foes(p, st.ring)) do
            if not c:IsInCombat() and n < 6 then
                n = n + 1
                c:MoveTo(0, x, y, z, true)
            end
        end
        if n > 0 then
            tell(p, "Your racket draws attention.")
        end
    end)
end

-- M29 Silent Casting / M30 Wordless Flight -------------------------------------------------------------------
-- The packet send filter (registered while anyone holds one of them): a silent caster's cast start and
-- cast go, and a wordless unit's damage, melee and heal log lines, reach only itself (and Loud Magic
-- holders, for silent casts).

local PKT
function F.packet_blocks(packet, viewer)
    local op = packet:GetOpcode()
    local caster, silent
    if op == C.OP.SPELL_START or op == C.OP.SPELL_GO then
        packet:ReadPackedGUID()
        caster = tostring(packet:ReadPackedGUID())
        silent = true
        if not active("silent", caster) then
            return false
        end
    elseif op == C.OP.MELEE then
        packet:ReadULong()
        caster = tostring(packet:ReadPackedGUID())
        if not active("wordless", caster) then
            return false
        end
    elseif op == C.OP.NONMELEE or op == C.OP.HEALLOG then
        packet:ReadPackedGUID()
        caster = tostring(packet:ReadPackedGUID())
        if not active("wordless", caster) then
            return false
        end
    else
        return false
    end
    if viewer then
        local vk = key(viewer)
        if vk == caster or (silent and has_flag(vk, "loud")) then
            return false
        end
    end
    return true
end

-- A live holder of id (an expired state row is not a holder).
local function holding(id)
    local t = now()
    for _, st in pairs(S[id]) do
        if not st.closed and st.until_ >= t then
            return true
        end
    end
    return false
end

-- Cancels the send filter once the last live holder is gone. Called when a holder's state ends, when
-- a player leaves, and from the janitor; the filter itself only runs while someone holds one.
function F.packet_check()
    if not holding("silent") and not holding("wordless") then
        F.packet_hooks(false)
    end
end

local function on_packet_send(_, packet, viewer)
    if not holding("silent") and not holding("wordless") then
        return true
    end
    local ok, block = pcall(F.packet_blocks, packet, viewer)
    if ok and block then
        return false
    end
    return true
end

function F.packet_hooks(on)
    if on and not PKT then
        PKT = {}
        for _, op in ipairs({ C.OP.SPELL_START, C.OP.SPELL_GO, C.OP.MELEE, C.OP.HEALLOG, C.OP.NONMELEE }) do
            -- A registration that hands back no cancel function stays registered; on_packet_send
            -- passes every packet through once nobody holds the effects.
            local cancel = RegisterPacketEvent(op, C.PACKET_SEND, on_packet_send)
            if cancel then
                table.insert(PKT, cancel)
            end
        end
    elseif not on and PKT then
        for _, cancel in ipairs(PKT) do
            if type(cancel) == "function" then
                pcall(cancel)
            end
        end
        PKT = nil
    end
end

define("silent_casting", function(u, s, amt, d, brew)
    if not F.ally(u, brew) then
        return
    end
    local ms = span(d, 300000)
    cast(u, "w6s_mk_silent", 0, ms)
    local st = begin("silent", u, ms)
    local k = key(u)
    F.packet_hooks(true)
    tell(u, "Your spells go quiet: no one sees them coming.")
    every(u, "silent", 1000, ms, function(x)
        if S.silent[k] ~= st or not holds(x, "w6s_mk_silent") then
            return false
        end
    end, function(x)
        if S.silent[k] == st then
            finish("silent", k, st)
        end
        uncast(x, "w6s_mk_silent")
        F.packet_check()
    end)
end, function(u, s, amt, d)
    flag(u, "loud", span(d, 600000), "w6s_mk_loud")
end)

define("wordless_flight", function(u, s, amt, d, brew)
    if not F.ally(u, brew) then
        return
    end
    local ms = span(d, 300000)
    if not cast(u, "w6s_wordless", -math.floor(s * 2), ms) then
        return
    end
    local k = key(u)
    local st = begin("wordless", u, ms)
    F.packet_hooks(true)
    tell(u, "You go wordless: no voice, no sound. Cancel the aura to speak again.")
    every(u, "wordless", 1000, ms, function(x)
        if S.wordless[k] ~= st or not holds(x, "w6s_wordless") then
            return false
        end
    end, function(x)
        if S.wordless[k] == st then
            finish("wordless", k, st)
        end
        uncast(x, "w6s_wordless")
        F.packet_check()
    end)
end)

-- M31 Black Dog Blood ---------------------------------------------------------------------------------------
-- State immunity to stealth, invisibility, transform and shapeshift auras, purging the ones it has.

define("black_dog_blood", function(u, s, amt, d)
    if is_boss(u) or is_trigger(u) then
        return
    end
    local ms = span(d, 60000)
    if is_player(u) then
        ms = math.min(ms, PCAP.black_dog)
    end
    cast(u, "w6s_black_dog", 0, ms)
    cast(u, "w6s_black_dog_shift", 0, ms)
    emote(u, "is stripped bare of every guise.")
end)

-- Hooks (registered once) ---------------------------------------------------------------------------------

local ACT_IDS = { "breath", "kraken", "clamour" }

-- Damage: who acted and who was hit (Held Breath, Kraken Lungs) and Clamour's noise. Observes only.
E.on_damage(function(a, v, amount)
    if not a or not v or EMIT > 0 or not any(ACT_IDS) then
        return
    end
    local ak = key(a)
    if ak == key(v) then
        return
    end
    local t = now()
    L.acted[ak] = t
    L.hit[key(v)] = t
    if next(S.clamour) ~= nil and amount > 0 then
        F.noise(a)
    end
end)

-- PLAYER_EVENT_ON_SPELL_CAST (5, void): a player's own casts (not this block's shapes, not auto attack).
RegisterPlayerEvent(5, function(_, player, spell)
    if OWN > 0 or not player or not spell or not any(ACT_IDS) then
        return
    end
    local ok, err = pcall(function()
        local id = spell:GetEntry()
        if C.NOT_ACTION[id] or (id >= C.ALCH_LOW and id <= C.ALCH_HIGH) then
            return
        end
        L.acted[key(player)] = now()
        L.cast[key(player)] = now()
        if next(S.clamour) ~= nil then
            F.noise(player)
        end
    end)
    if not ok then
        log("spell cast: " .. tostring(err))
    end
end)

-- Chat (18 say/yell/emote, 19 whisper, 20 group, 21 guild, 22 channel): Pebble Under the Tongue and
-- Wordless Flight keep the player quiet. These hooks default to "allow"; this always answers.
function F.muted(player)
    local k = key(player)
    if not (active("pebble", k) or active("wordless", k)) then
        return false
    end
    local t = now()
    if t - (L.muted[k] or 0) > 5000 then
        L.muted[k] = t
        tell(player, "No words come out.")
    end
    return true
end

local function on_chat(_, player)
    if not player or (next(S.pebble) == nil and next(S.wordless) == nil) then
        return true
    end
    local ok, muted = pcall(F.muted, player)
    if ok and muted then
        return false
    end
    return true
end
for _, ev in ipairs({ 18, 19, 20, 21, 22 }) do
    RegisterPlayerEvent(ev, on_chat)
end

-- Packets from a ghostwalking player that loot or use objects are refused (packet receive, 5).
local function on_touch(_, _, player)
    if not player or next(S.ghost) == nil then
        return true
    end
    local ok, ghost = pcall(function()
        return active("ghost", key(player)) ~= nil
    end)
    if ok and ghost then
        tell(player, "Your hands pass straight through it.")
        return false
    end
    return true
end
for _, op in ipairs({ C.OP.LOOT, C.OP.GO_USE, C.OP.GO_REPORT_USE }) do
    RegisterPacketEvent(op, C.PACKET_RECEIVE, on_touch)
end

-- PLAYER_EVENT_ON_KILL_CREATURE (7) / ON_PET_KILL (58), void: Ashen Kill, and a denizen's loot (the
-- loot is filled before the hook) is emptied.
local function on_kill(_, killer, killed)
    if not killer or not killed or (next(L.den) == nil and next(S.ashen) == nil) then
        return
    end
    local ok, err = pcall(function()
        if L.den[key(killed)] then
            local loot = killed:GetLoot()
            if loot then
                loot:Clear()
                loot:SetMoney(0)
            end
            return
        end
        if next(S.ashen) ~= nil then
            F.crumble(killer, killed)
        end
    end)
    if not ok then
        log("kill: " .. tostring(err))
    end
end
RegisterPlayerEvent(7, on_kill)
RegisterPlayerEvent(58, on_kill)

-- PLAYER_EVENT_ON_GIVE_XP (12): no XP for a denizen. Always returns the amount.
RegisterPlayerEvent(12, function(_, _, amount, victim)
    if next(L.den) == nil or not victim then
        return amount
    end
    local ok, den = pcall(function()
        return L.den[key(victim)] ~= nil
    end)
    if ok and den then
        return 0
    end
    return amount
end)

-- Aura apply (64 players, 5 creatures): buffs a shade-phased unit gains are recorded to strip later.
local function on_aura_apply(_, unit, a)
    if not unit or not a or next(S.shade) == nil then
        return
    end
    local ok, err = pcall(function()
        local st = active("shade", key(unit))
        if not st then
            return
        end
        local id = a:GetAuraId()
        if id >= C.ALCH_LOW and id <= C.ALCH_HIGH then
            return
        end
        local info = GetSpellInfo(id)
        if info and info:IsPositive() and not info:IsPassive() then
            st.buffs[id] = true
        end
    end)
    if not ok then
        log("aura apply: " .. tostring(err))
    end
end
RegisterPlayerEvent(64, on_aura_apply)
RegisterAllCreatureEvent(5, on_aura_apply)

-- A player's states end with it: at death (Lua state; death removes the auras) and again at
-- resurrection, login and logout (states and this block's auras). Denizens it brought are dismissed.
function F.clean_state(p)
    local k = key(p)
    for name, t in pairs(S) do
        local st = t[k]
        if st then
            if st.den then
                F.despawn(p, st.den)
            end
            st.closed = true
            t[k] = nil
        end
    end
    L.acted[k], L.cast[k], L.hit[k], L.noise[k], L.muted[k] = nil, nil, nil, nil, nil
    F.packet_check()
end

function F.clean_player(p)
    F.clean_state(p)
    for id = C.BASE, C.LAST do
        if p:HasAura(id) then
            p:RemoveAura(id)
        end
    end
end

-- (killer, killed): the killed player's states end, and a tick later its shapes are stripped too, so
-- a phase aura whose duration outlives the corpse cannot leave the ghost phased.
local function on_player_death(_, _, killed)
    if killed and is_player(killed) then
        local ok, err = pcall(F.clean_state, killed)
        if not ok then
            log("death: " .. tostring(err))
        end
        later(killed, 1, F.clean_player)
    end
end
RegisterPlayerEvent(8, on_player_death) -- PLAYER_EVENT_ON_KILLED_BY_CREATURE
RegisterPlayerEvent(6, on_player_death) -- PLAYER_EVENT_ON_KILL_PLAYER
RegisterPlayerEvent(36, function(_, player) -- PLAYER_EVENT_ON_RESURRECT
    if player then
        F.clean_state(player)
        later(player, 1, F.clean_player)
    end
end)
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

function F.clean_all()
    for _, p in ipairs(GetPlayersInWorld() or {}) do
        local ok, err = pcall(F.clean_player, p)
        if not ok then
            log("clean: " .. tostring(err))
        end
    end
end

-- At load (a reload dropped the old tables) and at ALE_EVENT_ON_LUA_STATE_CLOSE (16: reload or shutdown):
-- every player loses this block's auras (veils, phases, disguises), so nothing outlives its Lua state.
F.clean_all()
RegisterServerEvent(16, function()
    local ok, err = pcall(function()
        F.packet_hooks(false)
        F.clean_all()
    end)
    if not ok then
        log("state close: " .. tostring(err))
    end
end)

-- Janitor: drop expired state and old ledger entries every minute (Lua tables only).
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
        for _, ledger in ipairs({ L.acted, L.cast, L.hit, L.noise, L.muted }) do
            for k, at in pairs(ledger) do
                if t - at > 600000 then
                    ledger[k] = nil
                end
            end
        end
        for k, rec in pairs(L.den) do
            if rec.until_ < t then
                L.den[k] = nil
            end
        end
        for k, till in pairs(L.misled) do
            if till < t then
                L.misled[k] = nil
            end
        end
        for i = #L.mists, 1, -1 do
            if L.mists[i].until_ < old then
                table.remove(L.mists, i)
            end
        end
        F.packet_check()
    end)
    if not ok then
        log("janitor: " .. tostring(err))
    end
end, 60000, 0)

-- For other wave files: this file's ward flags ("corporeal", "anchored", "hush", "loud", ...).
E.w6_stealth = {
    has_flag = function(unit, name)
        return unit ~= nil and has_flag(key(unit), name)
    end,
    veiled = function(unit)
        return unit ~= nil and F.stealthed(unit)
    end,
}

do
    local n = 0
    for _, r in ipairs(ROWS) do
        if not SKIP[r.id] then
            n = n + 1
        end
    end
    log(string.format("loaded: %d effects of catalog section M, shapes %d-%d", n, C.BASE, C.BASE + 59))
end
