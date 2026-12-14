--[[
RustWrath Souls combat: the server half, as ALE (Eluna) Lua. No core rebuild.

Install: copy this file into the server's `run\lua_scripts` folder. ALE auto-reloads it within a
second; `.reload ALE` does the same. Remove the file to turn the whole module off.

The client decides its own hits and its own defence (owner decisions 2026-11-14 §3, items 11-16);
this script applies the results through stock damage and turns enemy melee into telegraphed
strikes. Everything here acts only for players whose client said `MODE 1` (F10 on), and a
creature is changed only while it fights one of them. Turning F10 off, logging out or reloading
the script hands every creature back to stock melee.

Channel: addon whispers to oneself (LANG_ADDON, prefix RWSOULS); the server swallows them, and
answers with addon whispers from the player to the player. Fields are tab-separated.

Client -> server
  HELLO                       -> HELLO <version>
  MODE <1|0>                  -> MODE <1|0>   (also the client's keepalive)
  SPRINT <1|0>                   raise / restore the run speed
  CROUCH <1|0>                   lower / restore the run speed; the crouch pose for others; out of
                                combat, crouch stealth (see "Crouch stealth" below)
  ROLL <rate>                    run (forward and back) at <rate> times the run for a roll; 0 ends it
  HIT <mv%> <guid,guid,...> [hands] [off]   one hit window's struck units, nearest first; Elden
                                Ring damage with cleave (hands 2: a one-handed weapon held in both;
                                off: a dual wielder's off-hand hit, the off weapon's roll, cleave,
                                rage and enchants through 857603)
  SHOT <guid> <draw 0-1000> <head 0|1> [aimed 0|1] [speed yd/s] [release ms]   one shot of
                                the ranged weapon at a unit, loosed now; it lands when its
                                arrow, let go that long after and flying at that speed, arrives
                                (see on_shot)
  LOOSE <draw 0-1000> [id]       an unguided shot was loosed (manual aim): it counts against
                                the weapon's pace and may land once (see on_loose)
  ARROW <guid> <head 0|1> [id]   an unguided arrow struck that unit: the loosed shot of that id
                                (with none, the oldest) lands on it now (see on_arrow)
  SWING <action>                 relayed to Souls players nearby as SWING <guid> <action>; a
                                dodge's start is also the core's roll (RWSouls.on_action)
  VERDICT <id> <hit|guard|parry|dodge|miss> [age ms]   the client's judgement of strike <id>;
                                a parry carries how long the blow sat inside its 65 % window
  SKILL_START <skill id> <main|off> [windows]   the weapon skill of that hand's weapon starts
                                (windows: its clip's striking windows, 1 if absent): the server
                                checks the weapon's skill, the cooldown and the mana, spends
                                it, and applies a buff skill at once -> SKILL
  SKILL_HIT <skill id> <guid,guid,...> <hands 1|2>   the started skill's hit window struck
                                these units; one per announced window (each mv / windows),
                                within K.SKILL_HIT_WINDOW_MS + 1 s per extra window
  SKILL_FOLLOW <skill id> <windows>   the running skill's follow-up strike: more mana, a new
                                segment of windows (W.on_follow) -> SKILL
                                A stance Ash's SKILL_START carries a 5th field, light|heavy.
                                (rustwrath_weapon_skills.lua, W.on_start, W.on_hit, W.on_follow)

Server -> client
  STRIKE <id> <creature guid> <windup ms> <reach yd, centre to centre> <1 if you judge it|0>
  RESOLVE <id> <outcome>
  PARRIED <creature guid> <riposte ms>
  BROKEN <creature guid> <riposte ms>   its stance broke (to every Souls player nearby)
  SWING <player guid> <action>
  EYE <0 standing|1 hidden|2 crouched, seen> <suspicion 0-100> <creature guid|0>   the eye meter
  SNEAK <creature guid>          a sneak attack landed on it
  POISE <creature guid> <cur> <max>   the creature's stance (ER poise), for the bar over it
  ADAPT <creature guid> <variant>  the creature learned a trick from being parried (feint,
                                flurry, enrage, guard_break, poise_guard, swift, heavy, ward,
                                lunge, mend)
  AURA <regen|guard|poise> <percent> <ms>   an alchemy modifier of our stamina regen, guard
                                stamina cost or poise, in percent of normal, for <ms>; 100 or
                                0 ms ends it (see "Alchemy hooks")
  REFUSED <reason>              the server's Souls state refused a roll or a hit (its stamina
                                pool, attack window or i-frame window, or an overloaded roll):
                                the stamina bar flashes
  LOAD <score> <percent> <tier> the equip load (RWSouls.equip_load): the older roll score, the
                                share of capacity carried and light|medium|heavy|overloaded
  MOUNT <health> <max>          the ridden mount's own health (RUSTWRATH_SOULS.ride); 0 0 when
                                there is none any more
  POISEBREAK                    the server's poise buffer broke
  SKILL <id> OK <cooldown ms>   a SKILL_START was accepted: mana spent, cooldown started
  SKILL <id> NO <mana|cooldown|weapon|busy>   refused (with a notification line); nothing spent

ESTIMATE values are marked; tune them in play.

S02-04: the server also keeps the stamina pool, its regeneration, the roll's i-frame window,
the attack window and the poise buffer (mod-rustwrath, read and written here through the ALE
RWSouls methods). Its numbers are RWSouls.TUNING below, pushed when a player turns Souls on, so
they stay live. A reported hit is accepted only inside that window, in range and with stamina; a
dodge verdict only inside the server's i-frame window. Without the methods (an older build) the
wrappers are no-ops and this script behaves exactly as before.
]]

-- The script's constants live in one table, so they take one of the main chunk's 200 locals (Lua's
-- limit; the chunk once sat at it). New constants go here as `K.NAME = ...`.
local K = {}

K.PREFIX = "RWSOULS"
K.VERSION = 1
K.CHAT_MSG_WHISPER = 7
K.CMSG_ATTACKSWING = 0x141
K.PACKET_EVENT_ON_PACKET_RECEIVE = 5
K.ADDON_EVENT_ON_MESSAGE = 30
K.ALE_EVENT_ON_LUA_STATE_CLOSE = 16
K.PLAYER_EVENT_ON_LOGOUT = 4
K.PLAYER_EVENT_ON_DAMAGE = 66
-- PLAYER_CRIT_PERCENTAGE and PLAYER_OFFHAND_CRIT_PERCENTAGE (UNIT_END = OBJECT_END + 0x8E).
K.PLAYER_CRIT_PERCENTAGE = 6 + 0x8E + 0x371
K.PLAYER_OFFHAND_CRIT_PERCENTAGE = 6 + 0x8E + 0x373
K.STRIKE_CRIT_MULTIPLIER = 2     -- a melee crit, as the core's own

-- Update fields (AzerothCore UpdateFields.h, OBJECT_END = 6).
K.UNIT_FIELD_FLAGS = 6 + 0x35
K.UNIT_FIELD_BASEATTACKTIME = 6 + 0x38
K.UNIT_FIELD_COMBATREACH = 6 + 0x3C
K.UNIT_FIELD_MINDAMAGE = 6 + 0x40
K.UNIT_FIELD_MAXDAMAGE = 6 + 0x41
K.UNIT_FIELD_BYTES_1 = 6 + 0x44
K.UNIT_FIELD_RESISTANCES = 6 + 0x5D  -- the first is armour
K.UNIT_FLAG_PACIFIED = 0x00020000
K.BYTES_1_VIS_FLAG = 2          -- UNIT_BYTES_1_OFFSET_VIS_FLAG
K.STAND_FLAG_CREEP = 0x02       -- UNIT_STAND_FLAGS_CREEP (the stealth crouch pose)

K.MOVE_RUN = 1
K.MOVE_RUN_BACK = 2
K.BASE_RUN_SPEED = 7.0
K.BASE_RUN_BACK_SPEED = 4.5
K.MOVE_FLIGHT = 6
K.BASE_FLIGHT_SPEED = 7.0
K.SLOT_MAINHAND = 15
K.SLOT_OFFHAND = 16
K.ITEM_CLASS_WEAPON = 2
K.ITEM_CLASS_ARMOR = 4
K.INVTYPE_2HWEAPON = 17
K.ARMOR_SUBCLASS_SHIELD = 6
K.SLOT_RANGED = 17
-- The armour slots (head, shoulders, chest, waist, legs, feet, wrists, hands) the stealth's armour
-- weight counts. The equip load (the roll tier) is RWSouls.equip_load below.
K.LOAD_ARMOR_SLOTS = { 0, 2, 4, 5, 6, 7, 8, 9 }
K.EMOTE_ONESHOT_WOUND = 33
K.EMOTE_ONESHOT_WOUND_CRITICAL = 34
K.EMOTE_STATE_NONE = 0
K.EMOTE_STATE_STUN = 64

K.TICK_MS = 100
-- Fighting from the saddle (docs/superpowers/specs/2026-12-14-mounted-combat-design.md). ESTIMATE,
-- all of them.
K.RIDE_SPRINT_DAMAGE = 1.3      -- a swing that lands at a mounted sprint
K.RIDE_SPRINT_STANCE = 1.5      -- and the stance it wears down
K.MOUNT_HEALTH_SHARE = 0.5      -- the mount's health, of the rider's most
K.MOUNT_QUIET_MS = 8000         -- unhurt this long, it recovers...
K.MOUNT_RECOVERY = 0.1          -- ...this share of its health a second
K.MOUNT_SEND_MS = 500           -- a recovering mount's health goes out this often
K.THROWN_SPELL = 5164           -- stock "Knockdown": a stun and its animation, nothing else
K.THROWN_MS = 2000
K.SPRINT_RATE = 1.4             -- ESTIMATE: ER's sprint over its run
K.CROUCH_RATE = 0.5             -- ESTIMATE: ER's crouch walk over its run
K.STEALTH_SPRINT_RATE = 1.0     -- a crouched sprint (the client's stealth_moves) is no faster than a run
local ROLL_RATE_MIN, ROLL_RATE_MAX = 0.5, 3.0   -- the client's roll rate, kept sane
K.WINDUP_SHARE = 0.4            -- decision 16: 40 % of the attack time...
K.WINDUP_MIN_MS = 600           -- ...clamped 0.6-1.5 s
K.WINDUP_MAX_MS = 1500
K.START_SLACK_YARDS = 0.3       -- a strike starts (and reaches) this far past the melee range
-- Pacified (its stock melee swing is this script's strike), a creature cannot use a physical
-- ranged ability either: Throw and Shoot carry the pacify prevention type, so axe throwers and
-- archers stood at range doing nothing (owner, 2026-12-08: "enemy axe throwers not working").
-- Farther than this past its melee range it is let off, and pacified again as it comes back.
K.RANGED_FREE_YARDS = 3.0
-- A ranged creature (a bow, gun or thrown weapon in its equipment, or a SmartAI cast at range)
-- caught in melee hops back out of it (owner, 2026-12-09: new features while away), then is let
-- off the pacify and shoots again. ESTIMATE: the hop's length and speeds, the chance a creature
-- takes it when the player closes in, and the wait before the next one.
-- The hop is the hunter's Disengage (owner, 2026-12-11: "give them hunter's disengage instead of
-- teleport back"): the creature casts it (its cast and visual), and the leap is steered straight
-- away from the player at Disengage's own speeds (781: 20 yd/s across, 7.5 up, about 15 yd). The
-- client plays the leap on its arc as a jump.
K.KITE_SPELL = 781
K.KITE_HOP_YARDS = 15
K.KITE_SPEED_XY = 20
K.KITE_SPEED_Z = 7.5
K.KITE_CHANCE = 0.6
K.KITE_COOLDOWN_MIN_MS = 8000
K.KITE_COOLDOWN_MAX_MS = 14000
K.KITE_RETRY_MS = 3000          -- a roll that keeps it in place is taken again after this
K.VERDICT_GRACE_MS = 500        -- wait this long past the windup for the client's verdict
K.CONE_HALF_RADIANS = math.pi / 3   -- decision 16: a 120 degree frontal cone
K.GUARD_TAKEN_NO_SHIELD = 0.4   -- ESTIMATE: a weapon guard lets 40 % through; a shield none
K.PARRY_STAGGER_MS = 2500       -- ESTIMATE: a parried creature's next strike waits this long
K.RIPOSTE_MS = 3000             -- ESTIMATE: a hit this soon after a parry is a riposte...
K.RIPOSTE_MULTIPLIER = 3.0      -- ...for this many times the damage
-- A parry's lesson is inverted from its quality: a perfect read teaches almost nothing, a flimsy
-- early press teaches the most (up to 10 %). The chance accumulates with no cap and resets when a
-- variant triggers.
K.PARRY_TIERS = {
    { ms = 120, chance = 0.01 },   -- perfect: the blow landed in the window's first 120 ms
    { ms = 200, chance = 0.03 },
    { ms = 300, chance = 0.05 },
    { ms = 450, chance = 0.07 },
}
K.PARRY_CHANCE_WORST = 0.10    -- anything later in the window (a spam press), or no age sent
K.KIND_DAMAGE = { thrust = 0.75, sweep = 1.0, slam = 1.7 }  -- ESTIMATE: weight per strike shape
K.ELITE_DAMAGE = 1.35           -- ESTIMATE: an elite's blows hit this much harder
K.SOULS_STRIKE_DAMAGE = 1.2     -- owner 2026-12-09: every creature strike in Souls mode hits this much harder
K.ENRAGE_DAMAGE = 1.15
K.ENRAGE_MS = 6000
K.BROKEN_MULTIPLIER = 1.35   -- ESTIMATE: a stance-broken creature takes this much more
-- What a parried creature may learn, each with a weight so one never repeats back to back.
K.ADAPTATIONS = {
    { name = "feint", weight = 26 },
    { name = "flurry", weight = 18 },
    { name = "enrage", weight = 16 },
    { name = "guard_break", weight = 14 },
    { name = "poise_guard", weight = 8 },
    { name = "swift", weight = 12 },
    { name = "heavy", weight = 10 },
    { name = "ward", weight = 10 },
    { name = "lunge", weight = 10 },
    { name = "mend", weight = 8 },
}
-- Elden Ring damage per hit (see `defended` and on_hit): the weapon's roll times the attack's
-- motion value, the grip and counter bonuses, then the defense curve.
K.TWO_HAND_BONUS = 1.15         -- ESTIMATE: ER's two-handed Str x1.5 on a Str weapon's AR
K.COUNTER_BONUS = 1.15          -- ESTIMATE: ER's counter hit, landed during a windup
K.ARMOR_CAP = 0.75              -- WoW's armour reduction cap
-- Stance (ER's enemy poise): each hit costs the creature stance; at zero it breaks, staggering it
-- and opening a critical (riposte) window. It refills a while after the last hit.
K.STANCE_BASE = 30              -- ESTIMATE: a creature's stance is this...
K.STANCE_PER_LEVEL = 2          -- ...plus this a level...
K.STANCE_ELITE_MULTIPLIER = 2   -- ...times this for an elite
K.SHOT_STANCE = 3               -- ESTIMATE: an arrow's stance damage, times its draw's multiplier
K.WAND_STANCE = 3               -- ESTIMATE: a wand bolt's stance damage
K.STANCE_PER_MOTION = 10        -- ESTIMATE: stance damage of a hit at 100 % motion value
K.STANCE_REFILL_MS = 8000       -- ESTIMATE: stance refills this long after the last hit
K.STANCE_BREAK_MS = 3000        -- ESTIMATE: a broken stance staggers and opens a riposte this long
K.HIT_REACH_YARDS = 12         -- a reported unit farther than this is refused
-- A weapon skill's SKILL_HIT is accepted this long after its SKILL_START. The clip's length is
-- the client's; the server does not know it, so this covers the longest clip plus slack.
K.SKILL_HIT_WINDOW_MS = 3000
K.HITS_PER_SECOND = 12          -- a client sending more is throttled
K.MAX_TARGETS_REPORTED = 8
K.SWING_RELAY_YARDS = 60
K.MANAGE_RANGE_YARDS = 40
-- Trace every managed creature's turn into the server log (PrintInfo: Server.log). On while the
-- enemy strike cadence is being tuned; set false to quiet it.
K.TRACE = true
K.TRACE_HELD_MS = 2000          -- a creature held from striking is traced at most this often

-- Decision 6: cleave falloff c and the target cap per main-hand weapon subclass.
K.CLEAVE = {
    [15] = { 0.25, 2 },  -- dagger
    [13] = { 0.30, 2 },  -- fist
    [4]  = { 0.40, 3 },  -- 1H mace
    [7]  = { 0.50, 3 },  -- 1H sword
    [0]  = { 0.50, 3 },  -- 1H axe
    [10] = { 0.50, 4 },  -- staff
    [6]  = { 0.60, 4 },  -- polearm
    [5]  = { 0.65, 4 },  -- 2H mace
    [8]  = { 0.75, 5 },  -- 2H sword
    [1]  = { 0.75, 5 },  -- 2H axe
    [3]  = { 0.35, 3 },  -- gun
}
K.SINGLE_TARGET = { [2] = true, [16] = true, [18] = true, [19] = true }  -- bow, thrown, crossbow, wand
K.UNARMED = { 0.30, 2 }

-- S02-04: the server's Souls state (mod-rustwrath keeps it, the ALE RWSouls methods read and
-- write it). The tuning below is pushed when a player turns Souls on, so the numbers stay live.
-- On a build without the methods every wrapper is a no-op or answers "no objection", and the
-- script runs exactly as before.
RWSouls = RWSouls or {}
RWSouls.TUNING = {
    max_stamina = 100, regen_per_second = 20, regen_delay_ms = 750,
    roll_cost = 25, hit_cost = 10, iframe_ms = 600, attack_window_ms = 350,
    base_poise = 100, poise_refill_ms = 5000, poise_break_ms = 2000,
    hit_range_yards = 14.0, row_interval_ms = 200,
}
-- Owner 2026-12-10: max Souls stamina grows with the character's Stamina stat, Elden Ring
-- Endurance style, on a curve that flattens toward ~400. 100 base + 300 * (1 - e^(-sta/2000)):
-- a fresh level 80 (~1000 Stamina) has ~220, raid gear (~2000) ~290, ~3000 ~330, ~4000 ~360.
-- Regen stays flat, as in Elden Ring, so a bigger pool means more actions, not faster refills.
-- Item "souls stamina" stats still add on top (the server adds them to this base).
K.STAMINA_CURVE_BASE = 100
K.STAMINA_CURVE_RANGE = 300
K.STAMINA_CURVE_SCALE = 2000
function RWSouls.max_stamina_for(player)
    local sta = (player.GetStat and player:GetStat(2)) or 0
    if sta < 0 then sta = 0 end
    return math.floor(K.STAMINA_CURVE_BASE
        + K.STAMINA_CURVE_RANGE * (1 - math.exp(-sta / K.STAMINA_CURVE_SCALE)) + 0.5)
end

-- Equip load (owner 2026-12-10), Elden Ring style: what is worn and held weighs something, the
-- character carries up to a capacity that grows with Stamina (ER's Endurance), and the share
-- carried sets the roll and the stamina regen:
--   light       under 30 %    the fast, long roll, the longest i-frames, regen +50 %
--   medium      30-70 %       the roll as before, regen as before
--   heavy       70-100 %      the slow, short fat roll, fewer i-frames, regen -20 %
--   overloaded  over 100 %    no roll, a slow walk (no sprint), regen -20 %
-- Weights are ER-like units. Armour: a chest piece weighs its material's figure, every other
-- slot a share of it by size; a full set of cloth weighs ~9, leather ~22, mail ~31, plate ~45.
-- Back 0.5; neck, rings, trinkets nothing. Tuned so that at level 80 (~1000 Stamina) a caster
-- in cloth is light (~20 %), leather and mail wearers medium (~38 % and ~60 % with their usual
-- weapons), full plate with a two-hander or a shield heavy (~75-82 %). Only plate with two
-- two-handed maces (Titan's Grip) and a gun reaches 100 %, so overloaded stays rare.
K.EQUIP_BY_ARMOR = { [1] = 2, [2] = 5, [3] = 7, [4] = 10 }  -- cloth, leather, mail, plate chest
-- Equipment slot -> its share of a chest's weight.
K.EQUIP_ARMOR_SLOTS = {
    [0] = 0.55,  -- head
    [2] = 0.55,  -- shoulders
    [4] = 1.0,   -- chest
    [5] = 0.35,  -- waist
    [6] = 0.8,   -- legs
    [7] = 0.5,   -- feet
    [8] = 0.3,   -- wrists
    [9] = 0.4,   -- hands
}
K.EQUIP_BACK_SLOT = 14
K.EQUIP_BACK = 0.5
K.EQUIP_SHIELD = 6               -- a shield (armour subclass 6) in the off hand
K.EQUIP_HELD = 0.5               -- anything else held in the off hand (a tome, an orb)
-- A weapon's weight by subclass (main hand, off hand, ranged slot alike).
K.EQUIP_BY_WEAPON = {
    [0] = 4.5,   -- 1H axe
    [1] = 9,     -- 2H axe
    [2] = 3,     -- bow
    [3] = 4,     -- gun
    [4] = 4.5,   -- 1H mace
    [5] = 10,    -- 2H mace
    [6] = 8,     -- polearm
    [7] = 3.5,   -- 1H sword
    [8] = 9,     -- 2H sword
    [10] = 4,    -- staff
    [13] = 2,    -- fist weapon
    [14] = 1,    -- miscellaneous
    [15] = 1.5,  -- dagger
    [16] = 0.5,  -- thrown
    [17] = 7,    -- spear
    [18] = 5,    -- crossbow
    [19] = 0.5,  -- wand
    [20] = 1,    -- fishing pole
}
K.EQUIP_WEAPON_OTHER = 3         -- a weapon subclass not listed
-- Capacity: 58 + 28 * (1 - e^(-Stamina/2000)), the max stamina curve's shape. ~60 while levelling,
-- ~69 at a fresh level 80, ~76 in raid gear (~2000), ~80 at ~3000: more Stamina carries more.
K.EQUIP_CAPACITY_BASE = 58
K.EQUIP_CAPACITY_RANGE = 28
K.EQUIP_CAPACITY_SCALE = 2000
K.EQUIP_LIGHT_MAX = 30           -- percent: under this light
K.EQUIP_MEDIUM_MAX = 70          -- up to this medium
K.EQUIP_HEAVY_MAX = 100          -- up to this heavy, over it overloaded
-- Per tier: stamina regen times RWSouls.TUNING's, the roll's i-frames (ms) and its cost. An
-- overloaded roll costs more than any pool holds (the core clamps it to 100000), so the core's
-- StartRoll refuses it: the roll-refused flag without a rebuild.
K.EQUIP_TIERS = {
    light = { regen = 1.5, iframe_ms = 700, roll_cost = 25 },
    medium = { regen = 1.0, iframe_ms = 600, roll_cost = 25 },
    heavy = { regen = 0.8, iframe_ms = 450, roll_cost = 30 },
    overloaded = { regen = 0.8, iframe_ms = 0, roll_cost = 100000 },
}
-- Overloaded, the run is this share of the run speed (ER's overloaded walk; a walk is ~0.36).
K.OVERLOAD_RATE = 0.4
K.EQUIP_TIER_NAMES = { light = "Light", medium = "Medium", heavy = "Heavy", overloaded = "Overloaded" }
K.EQUIP_SAY_GAP_MS = 8000        -- the shortest gap between two equip load chat lines
K.EQUIP_TIER_NOTES = {
    light = ". Fast roll, stamina regenerates 50% faster.",
    medium = ". Normal roll and stamina regeneration.",
    heavy = ". Slow, short roll, stamina regenerates 20% slower.",
    overloaded = ". You cannot roll or run, and stamina regenerates 20% slower.",
}

function RWSouls.equip_item_weight(item, offhand)
    local class, subclass = item:GetClass(), item:GetSubClass()
    if class == K.ITEM_CLASS_WEAPON then
        return K.EQUIP_BY_WEAPON[subclass] or K.EQUIP_WEAPON_OTHER
    end
    if class == K.ITEM_CLASS_ARMOR and offhand then
        return subclass == K.ARMOR_SUBCLASS_SHIELD and K.EQUIP_SHIELD or K.EQUIP_HELD
    end
    return 0
end

-- The player's equip load: { weight, capacity, percent (whole), tier }.
function RWSouls.equip_load(player)
    local weight = 0
    for slot, share in pairs(K.EQUIP_ARMOR_SLOTS) do
        local item = player:GetEquippedItemBySlot(slot)
        if item and item:GetClass() == K.ITEM_CLASS_ARMOR then
            weight = weight + (K.EQUIP_BY_ARMOR[item:GetSubClass()] or 0) * share
        end
    end
    if player:GetEquippedItemBySlot(K.EQUIP_BACK_SLOT) then
        weight = weight + K.EQUIP_BACK
    end
    for _, slot in ipairs({ K.SLOT_MAINHAND, K.SLOT_OFFHAND, K.SLOT_RANGED }) do
        local item = player:GetEquippedItemBySlot(slot)
        if item then
            weight = weight + RWSouls.equip_item_weight(item, slot == K.SLOT_OFFHAND)
        end
    end
    local sta = (player.GetStat and player:GetStat(2)) or 0
    if sta < 0 then sta = 0 end
    local capacity = K.EQUIP_CAPACITY_BASE
        + K.EQUIP_CAPACITY_RANGE * (1 - math.exp(-sta / K.EQUIP_CAPACITY_SCALE))
    local percent = math.floor(100 * weight / capacity + 0.5)
    local tier
    if percent < K.EQUIP_LIGHT_MAX then
        tier = "light"
    elseif percent <= K.EQUIP_MEDIUM_MAX then
        tier = "medium"
    elseif percent <= K.EQUIP_HEAVY_MAX then
        tier = "heavy"
    else
        tier = "overloaded"
    end
    return { weight = weight, capacity = capacity, percent = percent, tier = tier }
end

-- The tuning pushed to the core for this player: RWSouls.TUNING, the Stamina-curve max stamina
-- and the equip load tier's regen, i-frames and roll cost.
function RWSouls.tuning_for(player)
    local tuning = {}
    for name, value in pairs(RWSouls.TUNING) do tuning[name] = value end
    tuning.max_stamina = RWSouls.max_stamina_for(player)
    local load = RWSouls.equip_load(player)
    local tier = K.EQUIP_TIERS[load.tier]
    -- Alchemy's Vigor (`regen`, percent of normal) counts here too: the client scales its own
    -- regen by it and by the tier, then follows this pool, so leaving it out would pull a
    -- Vigor-boosted bar back down.
    local vigor = (RUSTWRATH_SOULS and RUSTWRATH_SOULS.mod
        and RUSTWRATH_SOULS.mod(tostring(player:GetGUID()), "regen")) or 100
    tuning.regen_per_second = math.floor(RWSouls.TUNING.regen_per_second * tier.regen * vigor / 100 + 0.5)
    tuning.iframe_ms = tier.iframe_ms
    tuning.roll_cost = tier.roll_cost
    return tuning, load
end

-- The tuning's key: what, changed, needs a new push.
function RWSouls.tuning_key(tuning, load)
    return tuning.max_stamina .. " " .. load.tier .. " " .. tuning.regen_per_second
end

-- What was last pushed, by guid low (RWSouls.tuning_key).
RWSouls._tuning_pushed = RWSouls._tuning_pushed or {}
function RWSouls.set_tuning(player)
    if player.SetRWSoulsTuning then
        local tuning, load = RWSouls.tuning_for(player)
        RWSouls._tuning_pushed[tostring(player:GetGUIDLow())] = RWSouls.tuning_key(tuning, load)
        player:SetRWSoulsTuning(tuning)
    end
end
-- Re-push when gear, buffs or a level change move the stamina curve or the equip load tier, or a
-- Vigor brew starts or ends. Worked from the Souls tick.
function RWSouls.refresh_stamina(player)
    local want = RWSouls.tuning_key(RWSouls.tuning_for(player))
    if RWSouls._tuning_pushed[tostring(player:GetGUIDLow())] ~= want then
        RWSouls.set_tuning(player)
    end
end
function RWSouls.stamina(player)
    if not player.GetRWSoulsStamina then
        return nil
    end
    return player:GetRWSoulsStamina()
end
function RWSouls.start_roll(player)
    if not player.StartRWSoulsRoll then
        return true
    end
    return player:StartRWSoulsRoll()
end
-- `when` (GetCurrTime ms, the server's clock) judges the window at that moment: a strike's
-- verdict passes its deadline, so a late verdict is judged when the blow landed.
function RWSouls.in_iframes(player, when)
    if not player.InRWSoulsIFrames then
        return true
    end
    if when then
        return player:InRWSoulsIFrames(when)
    end
    return player:InRWSoulsIFrames()
end
function RWSouls.validate_hit(player, target, cost)
    if not player.ValidateRWSoulsHit then
        return true
    end
    return player:ValidateRWSoulsHit(target, cost or RWSouls.TUNING.hit_cost)
end
function RWSouls.take_hit(player, damage)
    if not player.TakeRWSoulsHit then
        return false
    end
    return player:TakeRWSoulsHit(damage)
end

-- Players in Souls mode, by guid string: { guid, sprint_rate, hit_second, hits }.
local souls = {}
-- Creatures this script drives, by guid string: { guid, map, instance, next_at, strike, parried_until }.
local managed = {}
local next_strike_id = 1

local function key(guid)
    return tostring(guid)
end

local function send(player, text)
    player:SendAddonMessage(K.PREFIX, text, K.CHAT_MSG_WHISPER, player)
end

local function split(text, separator)
    local out = {}
    for part in string.gmatch(text or "", "[^" .. separator .. "]+") do
        out[#out + 1] = part
    end
    return out
end

local function now_ms()
    return GetCurrTime()
end

local function trace(...)
    if K.TRACE then
        PrintInfo("[souls] " .. string.format(...))
    end
end

local function angle_diff(a, b)
    local d = (a - b) % (2 * math.pi)
    if d > math.pi then
        d = d - 2 * math.pi
    end
    return math.abs(d)
end

-- The off hand's damage fields: the stock off-hand roll, its dual-wield penalty and talents in.
K.UNIT_FIELD_MINOFFHANDDAMAGE = 6 + 0x42
K.UNIT_FIELD_MAXOFFHANDDAMAGE = 6 + 0x43
-- The ranged slot's: its attack time (ms), its roll with ammunition and attack power in, and
-- the wielder's ranged crit chance.
K.UNIT_FIELD_RANGEDATTACKTIME = 6 + 0x3A
K.UNIT_FIELD_MINRANGEDDAMAGE = 6 + 0x7B
K.UNIT_FIELD_MAXRANGEDDAMAGE = 6 + 0x7C
K.PLAYER_RANGED_CRIT_PERCENTAGE = 6 + 0x8E + 0x372
-- The Souls shot (`SHOT`, `LOOSE`/`ARROW`): bows, guns, thrown weapons, crossbows and, since
-- 2026-12-06, wands (owner: manual aim is unguided for a wand too, which the stock Shoot, a
-- spell at a unit, cannot be). A wand's hit is its own roll in its own school (land_shot).
K.SHOT_SUBCLASS = { [2] = true, [3] = true, [16] = true, [18] = true, [19] = true }
K.SUBCLASS_WAND = 19
-- Ammunition (owner, 2026-12-09, from the ranged handoff's "no ammunition is spent"): a bow's,
-- a crossbow's or a gun's shot spends one of the arrows or bullets in PLAYER_AMMO_ID, as a stock
-- Auto Shot does. A thrown weapon and a wand spend nothing. With K.SHOT_NEEDS_AMMO a shot with
-- none is refused; off (the default), it still flies, since the client looses the arrow before
-- the script answers and would show one that never lands.
K.PLAYER_AMMO_ID = 6 + 0x8E + 0x41A  -- AzerothCore UpdateFields.h
K.AMMO_SUBCLASS = { [2] = true, [3] = true, [18] = true }
K.SHOT_SPENDS_AMMO = true
K.SHOT_NEEDS_AMMO = false
-- ESTIMATE: an arrow or bullet the client says was picked up (PICKUP: walked over where it stuck)
-- gives one back at this chance, and never more than the shots spent since login.
K.AMMO_RECOVER_CHANCE = 0.6
K.SCHOOL_ARCANE = 6               -- a wand whose school cannot be read strikes as this
-- ESTIMATE (owner, 2026-12-10: "wand shot is a bit weak"): a wand's bolt lands this share of
-- its roll. A bow's full draw lands 1.7 (K.SHOT_FULL) and a wand has no draw to earn it.
K.WAND_DAMAGE = 1.5
-- A shot from the hip or at a locked target reaches the weapon's base range; an aimed one (the
-- client's manual aim) five times that (owner, 2026-12-06). Both doubled 2026-12-08 (owner): the
-- client holds 70 and 350; these allow for the target's and the wire's drift.
K.SHOT_HIP_RANGE_YARDS = 80
K.SHOT_RANGE_YARDS = 400
-- ESTIMATE: a new draw may begin this share of the weapon's attack time after the last shot, and
-- never sooner than the floor; the draw itself is the rest of a shot's time (0.6 and 500 ms
-- until 2026-12-06, when a shot was a press).
K.SHOT_PACE = 0.35
K.SHOT_MIN_MS = 350
-- How far a shot was drawn, 0 to 1 (the client's draw progress at the release), scales its
-- roll (owner, 2026-12-06): K.SHOT_BASE_DRAW of a draw is exactly the roll, a full draw is
-- K.SHOT_FULL of it (the full-draw bonus), and no draw at all K.SHOT_QUICK of it. Between
-- them the share of the way is raised to a power: K.SHOT_DRAW_CURVE below the base draw,
-- K.SHOT_OVERDRAW_CURVE above it (1 a straight line; more keeps the gain for the end).
K.SHOT_QUICK = 0.7
K.SHOT_BASE_DRAW = 0.8
K.SHOT_FULL = 1.7
K.SHOT_DRAW_CURVE = 1
K.SHOT_OVERDRAW_CURVE = 1
K.SHOT_FULL_MS = 1000
-- The client plays the draw at the weapon's attack speed, up to this many times as fast (its
-- SHOT_RATE_MAX): a hasted full draw takes that much less than K.SHOT_FULL_MS, and the check
-- of a draw against the time since the last shot allows for it (drawn).
K.SHOT_RATE_MAX = 2.5
K.SHOT_HEAD = 1.5                -- ESTIMATE: a headshot's bonus (the client's crosshair on the head)
K.SHOT_SLACK_MS = 80             -- a shot this early is still taken (frame and wire jitter)
K.SHOT_SPEED = 90                -- the arrow's flight, yards a second (the client flies it as fast)
-- The fire clip lets the arrow go this long after the release. The client names its own clip's
-- time (its release key, at the weapon's attack speed); this is for one that names none.
K.SHOT_RELEASE_MS = 120
K.SHOT_RELEASE_MAX_MS = 1500
K.SHOT_FLIGHT_MAX_MS = 4000      -- no arrow is in the air longer
-- The client names its projectile's speed (an arrow, a bolt, a bullet and a thrown weapon each
-- fly at their own); taken inside these, yards a second.
K.SHOT_SPEED_MIN = 20
K.SHOT_SPEED_MAX = 600
-- An unguided shot (LOOSE) may land (ARROW) this long after it was loosed, and this many may be
-- in the air at once: the client's flight ends within eight seconds.
K.LOOSE_LIFE_MS = 9000
K.LOOSE_MAX = 8

-- A unit's stock weapon hit: its main-hand roll (or, `off`, its off-hand roll), attack power
-- included.
local function weapon_roll(unit, off)
    local lo = unit:GetFloatValue(off and K.UNIT_FIELD_MINOFFHANDDAMAGE or K.UNIT_FIELD_MINDAMAGE) or 0
    local hi = unit:GetFloatValue(off and K.UNIT_FIELD_MAXOFFHANDDAMAGE or K.UNIT_FIELD_MAXDAMAGE) or lo
    if hi < lo then
        hi = lo
    end
    return lo + math.random() * (hi - lo)
end

-- A Souls swing replaces the stock auto-attack, so it earns the auto-attack's rage: AC's
-- `Unit::RewardRage(damage, weaponSpeedHitFactor, true)` (Unit.cpp), with the speed factor
-- `DealMeleeDamage` gives a main-hand hit (attack time in s x 3.5, doubled on a critical).
-- `Unit:DealDamage` passes no CleanDamage, so AC itself grants none for these hits.
K.POWER_RAGE = 1
K.RAGE_INCOME_RATE = 2           -- worldserver.conf Rate.Rage.Income
K.ENDLESS_RAGE = 29623           -- the one SPELL_AURA_MOD_RAGE_FROM_DAMAGE_DEALT talent, +25 %
-- An off-hand hit (`off`) uses the off hand's attack time and half the factor, as AC's does.
local function reward_rage(player, damage, critical, off)
    if damage <= 0 or player:GetPowerType() ~= K.POWER_RAGE then
        return
    end
    local level = player:GetLevel()
    local conversion = 0.0091107836 * level * level + 3.225598133 * level + 4.2652911
    if level > 70 then
        conversion = conversion + 13.27 * (level - 70)
    end
    -- The core keeps attack times as floats (Unit::SetAttackTime) and only the wire carries them
    -- as integers: read as an integer here, the field gave the float's bits (about 1.1e9), the
    -- speed term swamped the formula and every swing earned the cap, twice its damage's rage
    -- (found 2026-12-06 through the shot's pace).
    local attack_time = player:GetFloatValue(K.UNIT_FIELD_BASEATTACKTIME + (off and 1 or 0)) or 2000
    if attack_time <= 0 then
        attack_time = 2000
    end
    local speed = math.floor(attack_time / 1000 * (off and 1.75 or 3.5))
    if critical then
        speed = speed * 2
    end
    local from_damage = damage / conversion * 7.5
    local rage = math.min((from_damage + speed) / 2, from_damage * 2)
    if player:HasAura(K.ENDLESS_RAGE) then
        rage = rage * 1.25
    end
    player:ModifyPower(math.floor(rage * K.RAGE_INCOME_RATE * 10), K.POWER_RAGE)
end

-- A queued on-next-swing strike (Heroic Strike, Cleave, Maul, Raptor Strike) rides the Souls swing
-- instead of replacing it. Souls mode swallows CMSG_ATTACKSWING, so the server's own swing never
-- fires it (`Unit::AttackerStateUpdate`); `Spell:Cast(false)` runs its `CheckCast`, power cost,
-- cooldown and failure handling (cast result, finish). Its own hit is zeroed in `on_damage_dealt`
-- (`state.strike` is set only for the cast, which resolves at once: speed 0,
-- `Spell::handle_immediate`), and its weapon-damage bonus joins the swing's attack before the
-- motion value, grip, counter, riposte and the Elden Ring defense curve. So a strike always adds to
-- the swing; as its own WoW hit it went through armour and dropped the swing's scaling, which made
-- Heroic Strike on a heavy swing land about half of the plain heavy.
-- Returns nil when no strike went off (none queued, too little power, a failed cast: the swing
-- lands plain), else { flat, pct, hit = the creatures its own hit landed on }.
K.CURRENT_MELEE_SPELL = 0
local function queued_strike(player, state)
    local spell = player:GetCurrentSpell(K.CURRENT_MELEE_SPELL)
    if not spell then
        return nil
    end
    local id = spell:GetEntry()
    local entry = LookupEntry("Spell", id)
    local power = entry and entry:GetPowerType() or player:GetPowerType()
    local cost = spell:GetPowerCost()
    local before = player:GetPower(power)
    if before < cost then
        spell:Cast(false) -- SPELL_FAILED_NO_POWER drops the strike
        trace("queued strike %d: no power, plain swing", id)
        return nil
    end
    local strike = { flat = 0, pct = 1, hit = {} }
    state.strike = strike
    local ok, err = pcall(function()
        spell:Cast(false)
    end)
    state.strike = nil
    if not ok then
        trace("queued strike %d failed: %s", id, tostring(err))
        return nil
    end
    -- The cast took its cost (a miss refunds part of it, never all); a failed cast took none.
    if cost > 0 and player:GetPower(power) >= before then
        trace("queued strike %d: not cast, plain swing", id)
        return nil
    end
    if entry then
        -- SpellInfo::CalcValue: BasePoints + 1..DieSides. 17/58/121 add weapon damage (no school,
        -- plain, normalized); 31 is a weapon-damage percentage.
        local effects = entry:GetEffect() or {}
        local base = entry:GetEffectBasePoints() or {}
        local dice = entry:GetEffectDieSides() or {}
        for i, e in ipairs(effects) do
            local d = dice[i] or 0
            local v = (base[i] or 0) + (d >= 1 and (d + 1) / 2 or 0)
            if e == 17 or e == 58 or e == 121 then
                strike.flat = strike.flat + v
            elseif e == 31 then
                strike.pct = strike.pct * v / 100
            end
        end
    end
    trace("queued strike %d: +%.1f, x%.2f on the swing", id, strike.flat, strike.pct)
    return strike
end

-- The unit's main-hand roll range midpoint: the size of a 100 % motion value hit.
local function weapon_mean(unit)
    local lo = unit:GetFloatValue(K.UNIT_FIELD_MINDAMAGE) or 0
    local hi = unit:GetFloatValue(K.UNIT_FIELD_MAXDAMAGE) or lo
    return math.max(1, (lo + math.max(lo, hi)) / 2)
end

-- Elden Ring's defense curve: the share of an attack of `ratio` times the defense that lands.
-- 90 % from eight times the defense up, 10 % below an eighth, quadratic between.
local function er_defense_share(ratio)
    if ratio >= 8 then
        return 0.9
    elseif ratio >= 2.5 then
        return 0.9 - 0.8 / 121 * (ratio - 8) ^ 2
    elseif ratio >= 1 then
        return 0.7 - 0.4 / 3 * (ratio - 2.5) ^ 2
    elseif ratio >= 0.125 then
        return 0.1 + 0.3 * ((ratio - 0.125) / 0.875) ^ 2
    end
    return 0.1
end

-- The curve's inverse on [0.1, 0.9]: the attack-to-defense ratio that lands `share`.
local function er_defense_ratio(share)
    if share >= 0.9 then
        return 8
    elseif share >= 0.7 then
        return 8 - math.sqrt((0.9 - share) * 121 / 0.8)
    elseif share >= 0.4 then
        return 2.5 - math.sqrt((0.7 - share) * 3 / 0.4)
    elseif share > 0.1 then
        return 0.125 + 0.875 * math.sqrt((share - 0.1) / 0.3)
    end
    return 0.125
end

-- WoW's armour reduction of the victim's armour against the attacker's level.
local function armor_reduction(attacker, victim)
    local armor = victim:GetUInt32Value(K.UNIT_FIELD_RESISTANCES) or 0
    if armor <= 0 or armor > 1000000 then
        return 0
    end
    local level = attacker:GetLevel() or 1
    local k = level < 60 and (400 + 85 * level) or (467.5 * level - 22167.5)
    return math.min(K.ARMOR_CAP, armor / (armor + k))
end

-- How much of a `damage` blow lands through the victim's armour, Elden Ring's way. The victim's
-- armour sets its defense so that the attacker's average 100 % hit loses exactly WoW's armour
-- reduction; on Elden Ring's curve a heavier hit then loses less of itself and a lighter one more
-- (a dagger poke barely scratches plate, a greataxe slam goes through). No armour: all of it.
-- Returns the damage that lands and the share of it.
local function defended(attacker, victim, damage)
    local reduction = armor_reduction(attacker, victim)
    if reduction <= 0 then
        return damage, 1
    end
    -- The reference hit lands (1 - reduction); scaled by 0.9 onto the curve, whose top is 90 %.
    local reference = er_defense_ratio(0.9 * (1 - reduction))
    local defense = weapon_mean(attacker) / reference
    local share = er_defense_share(damage / defense) / 0.9
    return damage * share, share
end

-- Unit::GetMeleeRange: centre to centre, both bodies' reach already in it. Measure it with
-- centre_distance, not GetDistance or IsWithinDist, which add both bodies' sizes again.
local function melee_reach(attacker, victim)
    local a = attacker:GetFloatValue(K.UNIT_FIELD_COMBATREACH) or 1.5
    local b = victim:GetFloatValue(K.UNIT_FIELD_COMBATREACH) or 1.5
    return math.max(5.0, a + b + 4.0 / 3.0)
end

local function centre_distance(a, b)
    local dx, dy = a:GetX() - b:GetX(), a:GetY() - b:GetY()
    return math.sqrt(dx * dx + dy * dy)
end

local function has_shield(player)
    local item = player:GetEquippedItemBySlot(K.SLOT_OFFHAND)
    return item ~= nil and item:GetClass() == K.ITEM_CLASS_ARMOR and item:GetSubClass() == K.ARMOR_SUBCLASS_SHIELD
end

-- A shield held in both hands bashes (`HIT ... off` with a shield in the off hand). A shield has
-- no weapon damage, so the blow is its own. ESTIMATE: the shield's block value (which carries
-- Strength) plus a share of Strength, within a tenth either way; about half a one-handed
-- weapon's hit at level 20, as Elden Ring's shield is against its Longsword.
K.SHIELD_BASH_STRENGTH = 0.3
local function shield_roll(player)
    local ok, block = pcall(function() return player:GetShieldBlockValue() end)
    local base = (ok and tonumber(block) or 0) + K.SHIELD_BASH_STRENGTH * (player:GetStat(0) or 0)
    return math.max(1, base) * (0.9 + 0.2 * math.random())
end

-- A weapon in the off hand: what an off-hand hit (`HIT ... off`) is dealt with.
local function has_offhand_weapon(player)
    local item = player:GetEquippedItemBySlot(K.SLOT_OFFHAND)
    return item ~= nil and item:GetClass() == K.ITEM_CLASS_WEAPON
end

-- Elden Ring's two-handing: only a one-handed weapon gains (a two-handed one is made to be held
-- so). The weapon is the swinging hand's: the main hand's, or (`off`) the off hand's, which the
-- client's left-hand grip holds in both hands.
local function two_handing_one_hander(player, off)
    local item = player:GetEquippedItemBySlot(off and K.SLOT_OFFHAND or K.SLOT_MAINHAND)
    return item ~= nil and item:GetClass() == K.ITEM_CLASS_WEAPON
        and item:GetInventoryType() ~= K.INVTYPE_2HWEAPON
end

-- The swinging weapon's cleave: the main hand's, or (`off`) the off hand's.
local function cleave_of(player, off)
    local item = player:GetEquippedItemBySlot(off and K.SLOT_OFFHAND or K.SLOT_MAINHAND)
    if not item or item:GetClass() ~= K.ITEM_CLASS_WEAPON then
        return K.UNARMED[1], K.UNARMED[2]
    end
    local sub = item:GetSubClass()
    if K.SINGLE_TARGET[sub] then
        return 0, 1
    end
    local row = K.CLEAVE[sub] or { 0.50, 3 }
    return row[1], row[2]
end

-- Decisions 6-7: target k (nearest first, from 0) takes c^k of the hit up to the cap; units whose
-- circles touch form a blob, and each blob member then takes avg + (c / 2) * (1 - avg).
local function shares(units, c)
    local n = #units
    local share, parent = {}, {}
    for i = 1, n do
        share[i] = c ^ (i - 1)
        parent[i] = i
    end
    local function root(i)
        while parent[i] ~= i do
            i = parent[i]
        end
        return i
    end
    for i = 1, n do
        for j = i + 1, n do
            -- GetDistance already subtracts both units' sizes: circles touch within 0.5 yd.
            if units[i]:GetDistance(units[j]) <= 0.5 then
                parent[root(j)] = root(i)
            end
        end
    end
    local sum, count = {}, {}
    for i = 1, n do
        local r = root(i)
        sum[r] = (sum[r] or 0) + share[i]
        count[r] = (count[r] or 0) + 1
    end
    local beta = c / 2
    for i = 1, n do
        local r = root(i)
        if count[r] > 1 then
            local avg = sum[r] / count[r]
            share[i] = avg + beta * (1 - avg)
        end
    end
    return share
end

-- A rogue's Stealth, highest rank first. Its 30 % slow never applies in Souls mode (owner,
-- 2026-11-21): the run rate seen without it (`free_rate`, kept by the tick) is held instead.
K.ROGUE_STEALTH = { 1787, 1786, 1785, 1784 }
K.CLASS_ROGUE = 4

local function rogue_stealth_aura(player)
    for _, id in ipairs(K.ROGUE_STEALTH) do
        if player:HasAura(id) then
            return id
        end
    end
    return nil
end

-- The run rate to scale a stance from: the current one, or under Stealth the one without its slow.
local function natural_rate(player, state)
    if state.free_rate and rogue_stealth_aura(player) then
        return state.free_rate
    end
    return player:GetSpeed(K.MOVE_RUN) / K.BASE_RUN_SPEED
end

-- Stock 5116 "Concussive Shot", a plain slow: put on and taken off at once it makes the core work
-- out every speed again from the auras really there (ALE has no UpdateSpeed).
K.RECOUNT_SPELL = 5116

function RWSouls.recount_speed(player)
    if not player:HasAura(K.RECOUNT_SPELL) and player:AddAura(K.RECOUNT_SPELL, player) then
        player:RemoveAura(K.RECOUNT_SPELL)
    end
end

-- The rates held for the stance are only good until the core sets its own, which it does whenever
-- a speed aura comes or goes or the player mounts. A speed off the one we set is therefore the new
-- natural rate. Without this a roll begun under a slow "restored" the slow after it had ended, and
-- it stayed until relog (2026-12-12). True when the natural run rate changed. A rogue's Stealth is
-- left out: its slow is held off on purpose.
function RWSouls.adopt_core_speed(player, state)
    local back = player:GetSpeed(K.MOVE_RUN_BACK) / K.BASE_RUN_BACK_SPEED
    if state.back_rate and state.back_set and math.abs(back - state.back_set) > 0.007 then
        state.back_rate = nil
    end
    if not state.sprint_rate or not state.run_set or rogue_stealth_aura(player) then
        return false
    end
    local run = player:GetSpeed(K.MOVE_RUN) / K.BASE_RUN_SPEED
    if math.abs(run - state.run_set) <= 0.007 then
        return false
    end
    state.sprint_rate, state.run_set = run, run
    return true
end

local function restore_back(player, state)
    if state.back_rate then
        player:SetSpeed(K.MOVE_RUN_BACK, state.back_rate, true)
        state.back_rate = nil
    end
end

-- The flight rate a sprint raised, put back only while the speed is still the one the sprint set:
-- a mount or form that came or went since has had the core set its own, which is kept.
local function restore_flight(player, state)
    if state.flight_rate then
        local raised = state.flight_rate * K.SPRINT_RATE * K.BASE_FLIGHT_SPEED
        if math.abs(player:GetSpeed(K.MOVE_FLIGHT) - raised) <= 0.05 then
            player:SetSpeed(K.MOVE_FLIGHT, state.flight_rate, true)
        end
        state.flight_rate = nil
    end
end

-- A sprint raises the flight speed by the run's sprint rate (owner, 2026-12-11: "ER sprint while
-- flying"); a crouched sprint, a roll or no sprint leaves it as the core set it.
local function apply_flight(player, state)
    if state.sprint and not state.crouch then
        if not state.flight_rate then
            state.flight_rate = player:GetSpeed(K.MOVE_FLIGHT) / K.BASE_FLIGHT_SPEED
        end
        player:SetSpeed(K.MOVE_FLIGHT, state.flight_rate * K.SPRINT_RATE, true)
    else
        restore_flight(player, state)
    end
end

local function restore_speed(player, state)
    RWSouls.adopt_core_speed(player, state)
    if state.sprint_rate then
        player:SetSpeed(K.MOVE_RUN, state.sprint_rate, true)
        -- A rate under the plain run was taken under a slow, which may be over by now without the
        -- speed showing it (the stance's rate can equal the unslowed one): the core settles it.
        if state.sprint_rate < 0.995 then
            RWSouls.recount_speed(player)
            state.back_rate = nil
        end
        state.sprint_rate = nil
    end
    restore_back(player, state)
    restore_flight(player, state)
end

-- The stance's run-rate factor: overloaded on foot a slow walk whatever the stance (no roll, no
-- sprint; RWSouls.keep_overload keeps `overload_slow`), else a roll's own rate, a sprint's (a
-- crouched one only a run's), the crouch's, else 1.
local function stance_factor(state)
    if state.overload_slow then
        return K.OVERLOAD_RATE
    end
    if state.roll then
        return state.roll
    end
    if state.sprint then
        return state.crouch and K.STEALTH_SPRINT_RATE or K.SPRINT_RATE
    end
    return state.crouch and K.CROUCH_RATE or 1
end

-- The run speed for the client's stance: a roll runs at its own rate, sprinting raises it,
-- crouching lowers it.
local function apply_speed(player, state)
    local factor = stance_factor(state)
    if factor == 1 and not state.roll then
        restore_speed(player, state)
        return
    end
    apply_flight(player, state)
    RWSouls.adopt_core_speed(player, state)
    if not state.sprint_rate then
        state.sprint_rate = natural_rate(player, state)
    end
    state.run_set = state.sprint_rate * factor
    player:SetSpeed(K.MOVE_RUN, state.run_set, true)
    -- A roll back carries as fast as one forward; overloaded, walking back is as slow as forward.
    if state.roll or state.overload_slow then
        if not state.back_rate then
            state.back_rate = player:GetSpeed(K.MOVE_RUN_BACK) / K.BASE_RUN_BACK_SPEED
        end
        local back = state.sprint_rate * factor * K.BASE_RUN_SPEED / K.BASE_RUN_BACK_SPEED
        state.back_set = back
        player:SetSpeed(K.MOVE_RUN_BACK, back, true)
    else
        restore_back(player, state)
    end
end

-- Holds the overloaded walk, worked every tick after the stance's own speed:
-- - It slows only on foot. A mount carries the load, and mounting set the core's own mount
--   speed, so the rates held from afoot are forgotten (restoring them would undo the mount's).
--   Dismounting brings the walk back.
-- - Dead, the ghost runs free too. A run still at the walk's speed (the core has not set its
--   own since) is put back to the natural rate; else the core's ghost speed is kept. Coming back
--   to life brings the walk back.
-- - The core recomputes the speed whenever a speed aura comes or goes, which drops our walk; a
--   run speed off the walk's is taken as the new natural rate and slowed again.
function RWSouls.keep_overload(player, state)
    local carried = player:IsMounted() or not player:IsAlive()
    local slow = (state.overloaded and not carried) or nil
    if slow ~= state.overload_slow then
        local was_slow = state.overload_slow
        state.overload_slow = slow
        if not carried then
            apply_speed(player, state)
        elseif was_slow and state.sprint_rate and math.abs(player:GetSpeed(K.MOVE_RUN)
                - state.sprint_rate * K.OVERLOAD_RATE * K.BASE_RUN_SPEED) <= 0.05 then
            restore_speed(player, state)
        else
            state.sprint_rate, state.back_rate = nil, nil
        end
        return
    end
    -- Any stance, not only the walk: a slow or a buff that came or went is worked in at once.
    if RWSouls.adopt_core_speed(player, state) then
        apply_speed(player, state)
    end
end

-- The crouch pose for everyone else: the stealth CREEP stand flag, only if we set it (a real
-- stealth aura owns it otherwise).
local function set_creep(player, state, on)
    local flags = player:GetByteValue(K.UNIT_FIELD_BYTES_1, K.BYTES_1_VIS_FLAG) or 0
    local has = flags % (2 * K.STAND_FLAG_CREEP) >= K.STAND_FLAG_CREEP
    if on and not has then
        player:SetByteValue(K.UNIT_FIELD_BYTES_1, K.BYTES_1_VIS_FLAG, flags + K.STAND_FLAG_CREEP)
        state.creep_set = true
    elseif not on and has and state.creep_set then
        player:SetByteValue(K.UNIT_FIELD_BYTES_1, K.BYTES_1_VIS_FLAG, flags - K.STAND_FLAG_CREEP)
    end
    if not on then
        state.creep_set = nil
    end
end

-- Alchemy hooks (docs/architecture/alchemy-experimental-brewing.md, "Souls mode hooks") ----------
-- rustwrath_alchemy_effects.lua loads before this file and calls the global RUSTWRATH_SOULS when a
-- brew lands (its API: modify, stagger, steady, is_on; the rest is this script's own state):
-- `modify(unit, name, value, ms)` puts a modifier on the unit's guid for `ms`, read where Souls
-- combat works it:
--   regen, guard, poise   a player's stamina regen, guard stamina cost and poise, in percent of
--                         normal. The client owns all three, so they go out as
--                         AURA <name> <percent> <ms left> (when set, on every MODE 1, and as
--                         <name> 100 0 when they end early); the client also ends them by itself.
--                         On a creature, poise stretches its stance: hits cost it 100/poise of it.
--   suspicion             a hidden player's crouch-stealth suspicion grows this many times as fast
--   unseen                a hidden player builds no suspicion at all
--   glow                  a glowing player cannot crouch-hide; a glowing creature sees hidden
--                         players this many times as far
--   unrevealed            the player's glow is ignored
--   sight                 a creature sees hidden players this many times as far
--   steady                the unit cannot be knocked back (`RUSTWRATH_SOULS.steady(unit)`)
-- The newest of a name replaces the older one. A modifier set outside Souls mode is kept (it does
-- nothing until the player turns Souls on within its time); it ends with its time, on death, on
-- logout and on a reload.
RUSTWRATH_SOULS = {
    TYPEID_PLAYER = 4,
    AURA_NAMES = { "regen", "guard", "poise" },
    PRUNE_MS = 1000,
    -- guid string -> { guid, is_player, map, instance, on = { [name] = { value, ends } } }
    mods = {},
    pruned_at = 0,
}

-- A live modifier's value, or nil.
function RUSTWRATH_SOULS.mod(k, name)
    local m = RUSTWRATH_SOULS.mods[k]
    local e = m and m.on[name]
    if e and now_ms() < e.ends then
        return e.value
    end
    return nil
end

function RUSTWRATH_SOULS.send_aura(player, name, percent, ms)
    send(player, string.format("AURA\t%s\t%d\t%d", name, math.floor(percent + 0.5),
        math.max(0, math.floor(ms))))
end

-- Every live client-side modifier to a Souls player, with the time it has left.
function RUSTWRATH_SOULS.send_auras(player, k)
    local m = RUSTWRATH_SOULS.mods[k]
    if not m then
        return
    end
    local now = now_ms()
    for _, name in ipairs(RUSTWRATH_SOULS.AURA_NAMES) do
        local e = m.on[name]
        if e and now < e.ends then
            RUSTWRATH_SOULS.send_aura(player, name, e.value, e.ends - now)
        end
    end
end

-- Ends a player's client-side modifiers now (death, a reload).
function RUSTWRATH_SOULS.clear_auras(player, k)
    local m = RUSTWRATH_SOULS.mods[k]
    if not m or not souls[k] then
        return
    end
    local now = now_ms()
    for _, name in ipairs(RUSTWRATH_SOULS.AURA_NAMES) do
        local e = m.on[name]
        if e and now < e.ends then
            RUSTWRATH_SOULS.send_aura(player, name, 100, 0)
        end
    end
end

function RUSTWRATH_SOULS.modify(unit, name, value, ms)
    if not unit or type(name) ~= "string" or type(value) ~= "number" or not ms or ms <= 0
        or not unit:IsAlive() then
        return false
    end
    local k = key(unit:GetGUID())
    local m = RUSTWRATH_SOULS.mods[k]
    if not m then
        m = {
            guid = unit:GetGUID(),
            is_player = unit:GetTypeId() == RUSTWRATH_SOULS.TYPEID_PLAYER,
            map = unit:GetMapId(),
            instance = unit:GetInstanceId(),
            on = {},
        }
        RUSTWRATH_SOULS.mods[k] = m
    end
    m.on[name] = { value = value, ends = now_ms() + ms }
    if m.is_player and souls[k] then
        for _, n in ipairs(RUSTWRATH_SOULS.AURA_NAMES) do
            if n == name then
                RUSTWRATH_SOULS.send_aura(unit, name, value, ms)
            end
        end
    end
    trace("alchemy %s %.2f for %d ms on %s", name, value, math.floor(ms), k)
    return true
end

-- Drop ended modifiers, and every modifier of a unit that died or left.
function RUSTWRATH_SOULS.prune_mods(now)
    if now < RUSTWRATH_SOULS.pruned_at + RUSTWRATH_SOULS.PRUNE_MS then
        return
    end
    RUSTWRATH_SOULS.pruned_at = now
    for k, m in pairs(RUSTWRATH_SOULS.mods) do
        local live = false
        for name, e in pairs(m.on) do
            if now >= e.ends then
                m.on[name] = nil
            else
                live = true
            end
        end
        local unit
        if live then
            if m.is_player then
                unit = GetPlayerByGUID(m.guid)
            else
                local map = GetMapById(m.map, m.instance)
                unit = map and map:GetWorldObject(m.guid)
            end
        end
        if not unit or not unit:IsAlive() then
            if unit and m.is_player then
                RUSTWRATH_SOULS.clear_auras(unit, k)
            end
            RUSTWRATH_SOULS.mods[k] = nil
        end
    end
end

-- The player glows (Radiance) and nothing wards it: no crouch stealth.
function RUSTWRATH_SOULS.glowing(player)
    local k = key(player:GetGUID())
    return RUSTWRATH_SOULS.mod(k, "glow") ~= nil and RUSTWRATH_SOULS.mod(k, "unrevealed") == nil
end

-- Crouch stealth (owner decisions 2026-11-21) ----------------------------------------------------
-- A crouched Souls player out of combat hides: stock stealth (HIDE_SPELL, refreshed while they
-- stay hidden, so it lapses by itself if this script stops) keeps the core from seeing them past
-- a creature's own combat reach. Whether a creature notices them is decided here. Each hostile
-- creature nearby builds suspicion from sight (its view cone, in line of sight, the range shrunk
-- by darkness, a roof and holding still, stretched by plate) and from noise (all round, from
-- moving, more in armour heavier than leather). At NOTICE it stops and looks, at INVESTIGATE it
-- walks to where it last placed the player, at SPOTTED it attacks and the stealth breaks.
-- The stealth also breaks when one of the player's attacks lands (owner, 2026-12-06: on the
-- first hit that lands and no sooner; a wind-up, a swing that strikes nothing, a draw, a
-- release, an arrow in flight and an arrow that finds only scenery all keep it), on damage
-- taken, in combat,
-- rolling (ROLL) or mounted, and comes back STEALTH_COOLDOWN_MS later if they still crouch. A
-- crouched sprint keeps it (the client's stealth_moves), at the penalty of a run's speed and more
-- noise and sight (STEALTH_SPRINT_NOISE, STEALTH_SPRINT_SIGHT); a standing sprint breaks it.
-- A rogue's own Stealth rides along (its openers work) without its slow, and creatures notice a
-- rogue at half: half the view cone, half the noise, half the suspicion from what they see.
-- The first hit landed from hiding on an unaware creature is a sneak attack.
K.HIDE_SPELL = 16122            -- "Phasing": aura 16 at 99999, 4 s, broken by damage taken
K.HIDE_REFRESH_MS = 2500        -- refresh the aura's 4 s once it has less than this left
K.STEALTH_COOLDOWN_MS = 4000    -- owner: about 4 s after a break
K.SNEAK_MULTIPLIER = 2.5        -- ESTIMATE: a sneak attack's damage before armour
K.STEALTH_EVERY_MS = 200        -- suspicion is worked this often
K.SUSPECT_SCAN_YARDS = 30
K.SIGHT_YARDS = 20              -- ESTIMATE: a level-matched creature sees a crouched player moving in daylight this far
K.SIGHT_HALF_ARC = math.pi / 3  -- ESTIMATE: a 120 degree view cone
K.SIGHT_STILL = 0.55            -- ESTIMATE: holding still shrinks the sight range to this share
K.SIGHT_RATE = 90               -- ESTIMATE: suspicion a second at point-blank sight...
K.SIGHT_FLOOR = 0.25            -- ...falling to this share of it at the range's edge
K.NOISE_MOVE_YARDS = 5          -- ESTIMATE: moving is heard this far in cloth or leather...
K.NOISE_ARMOR_YARDS = 10        -- ...and this much farther in full plate (full mail half)
K.NOISE_RATE = 45               -- ESTIMATE: suspicion a second from noise at point blank
K.ARMOR_SHINE = 0.25            -- ESTIMATE: full plate is seen this much farther
K.SUSPICION_DECAY = 12          -- a second, while nothing is seen or heard
K.STEALTH_SPRINT_NOISE = 2.0    -- ESTIMATE: a crouched sprint is heard this much farther...
K.STEALTH_SPRINT_SIGHT = 1.3    -- ...and seen this much farther
local NOTICE, INVESTIGATE, SPOTTED = 30, 65, 100
K.LEVEL_STEP = 0.06             -- each level the creature has over the player (five at most) stretches its ranges this much
local NIGHT_SIGHT, DUSK_SIGHT, INDOOR_SIGHT = 0.6, 0.8, 0.75
K.ROOF_PROBE_YARDS = 30         -- no line of sight this far straight up: under a roof
K.ROGUE_SHARE = 0.5             -- owner: rogues are noticed at half
K.INVESTIGATE_REPATH_MS = 1500
K.INVESTIGATE_POINT_ID = 920800
K.EMOTE_ONESHOT_QUESTION = 6
K.EYE_STEP = 5                  -- the eye meter is sent in steps of this much suspicion
-- Armour weight past leather per armour slot (the load's eight; weapons, shields, back, jewellery
-- do not count): mail 1, plate 2. Full leather weighs nothing; full plate weighs 1.
K.WEIGHT_BY_ARMOR = { [3] = 1, [4] = 2 }
K.WEIGHT_MAX = 2 * #K.LOAD_ARMOR_SLOTS

local function armor_weight(player)
    local weight = 0
    for _, slot in ipairs(K.LOAD_ARMOR_SLOTS) do
        local item = player:GetEquippedItemBySlot(slot)
        if item and item:GetClass() == K.ITEM_CLASS_ARMOR then
            weight = weight + (K.WEIGHT_BY_ARMOR[item:GetSubClass()] or 0)
        end
    end
    return weight / K.WEIGHT_MAX
end

-- How far creatures see by the light: night and dusk outdoors (server time), any dungeon or a roof
-- overhead. Worked once a second.
local function light_share(player, state, now)
    if state.light and now < state.light_at then
        return state.light
    end
    local share = 1
    local map = player:GetMap()
    if (map and map:IsDungeon())
        or not player:IsWithinLoS(player:GetX(), player:GetY(), player:GetZ() + K.ROOF_PROBE_YARDS) then
        share = INDOOR_SIGHT
    else
        -- GetGameTime() is a 64-bit userdata that os.date refuses; the server's own clock is
        -- the game clock here.
        local hour = tonumber(os.date("%H"))
        if hour and (hour >= 22 or hour < 5) then
            share = NIGHT_SIGHT
        elseif hour and (hour >= 20 or hour < 7) then
            share = DUSK_SIGHT
        end
    end
    state.light, state.light_at = share, now + 1000
    return share
end

-- By the spell, not the class: mod-multiclass lets any class add Rogue and learn Stealth, while
-- GetClass() stays the character's first class.
local function rogue_rank(player)
    for _, id in ipairs(K.ROGUE_STEALTH) do
        if player:HasSpell(id) then
            return id
        end
    end
    return nil
end

-- The eye meter: 0 standing, 1 hidden, 2 crouched but seen (cooldown or combat); the highest
-- suspicion around and the creature holding it. Sent when any of it changes.
local function send_eye(player, state, mode, level, ck)
    level = math.floor(level / K.EYE_STEP + 0.5) * K.EYE_STEP
    local text = string.format("EYE\t%d\t%d\t%s", mode, level, ck or "0")
    if state.eye_sent ~= text then
        state.eye_sent = text
        send(player, text)
    end
end

local function hide(player, state)
    local aura = player:AddAura(K.HIDE_SPELL, player)
    if not aura then
        return
    end
    state.hidden = true
    local rank = rogue_rank(player)
    if rank and not rogue_stealth_aura(player) and player:AddAura(rank, player) then
        state.rogue_added = rank
    end
    -- Stealth's speed aura reset the run speed: the crouch rate again, from the unslowed one.
    apply_speed(player, state)
    set_creep(player, state, state.crouch == true)
end

-- Leave hiding; `cooldown` holds the next hide off.
local function unhide(player, state, cooldown)
    local now = now_ms()
    if state.hidden then
        state.hidden = nil
        state.unhid_at = now
        player:RemoveAura(K.HIDE_SPELL)
        if state.rogue_added then
            player:RemoveAura(state.rogue_added)
            state.rogue_added = nil
        end
        -- The last stealth aura took the crouch pose and the crouch speed with it.
        set_creep(player, state, state.crouch == true)
        apply_speed(player, state)
    end
    if cooldown then
        state.hide_after = now + K.STEALTH_COOLDOWN_MS
    end
end

-- A creature that was walked off to investigate goes home.
local function calm(player, s)
    if s.moved then
        local map = player:GetMap()
        local creature = map and map:GetWorldObject(s.guid)
        if creature and creature:IsAlive() and not creature:IsInCombat() then
            creature:MoveHome()
        end
    end
end

local function forget_suspects(player, state)
    for _, s in pairs(state.suspects or {}) do
        calm(player, s)
    end
    state.suspects = nil
end

-- A creature's reaction to its suspicion; returns true when it spotted the player.
local function react(creature, s, player, now)
    if s.v >= SPOTTED then
        return true
    end
    if s.v >= INVESTIGATE then
        if now >= (s.path_at or 0) and not creature:IsRooted() then
            s.path_at = now + K.INVESTIGATE_REPATH_MS
            s.moved = true
            creature:MoveTo(K.INVESTIGATE_POINT_ID, s.x, s.y, s.z)
        end
    elseif s.v >= NOTICE and not s.moved then
        if not s.noticed then
            s.noticed = true
            creature:PerformEmote(K.EMOTE_ONESHOT_QUESTION)
        end
        if now >= (s.face_at or 0) then
            s.face_at = now + 1000
            creature:SetFacingToObject(player)
        end
    end
    return false
end

-- A creature has not caught on: out of combat and not yet investigating.
local function unaware(state, unit)
    local s = state.suspects and state.suspects[key(unit:GetGUID())]
    return not unit:IsInCombat() and (not s or s.v < INVESTIGATE)
end

-- The suspicion of every hostile creature around a hidden player; decay for the rest.
local function work_suspicion(player, state, now)
    local dt = (now - (state.suspect_at or now)) / 1000
    if dt <= 0 or dt > 1 then
        dt = K.STEALTH_EVERY_MS / 1000
    end
    state.suspect_at = now
    state.suspects = state.suspects or {}
    local suspects = state.suspects
    local heard_or_seen = {}
    if state.hidden then
        -- Alchemy: Shade slows the suspicion down, Fade's brief invisibility stops it.
        local pk = key(player:GetGUID())
        local damp = RUSTWRATH_SOULS.mod(pk, "unseen") and 0
            or (RUSTWRATH_SOULS.mod(pk, "suspicion") or 1)
        local share = (player:GetClass() == K.CLASS_ROGUE or rogue_rank(player)) and K.ROGUE_SHARE or 1
        local moving = player:IsMoving()
        local weight = armor_weight(player)
        local sight_base = K.SIGHT_YARDS * light_share(player, state, now) * (moving and 1 or K.SIGHT_STILL)
            * (1 + K.ARMOR_SHINE * weight)
        local noise_base = moving and (K.NOISE_MOVE_YARDS + K.NOISE_ARMOR_YARDS * weight) * share or 0
        if state.sprint then
            noise_base = noise_base * K.STEALTH_SPRINT_NOISE
            sight_base = sight_base * K.STEALTH_SPRINT_SIGHT
        end
        local arc = 2 * K.SIGHT_HALF_ARC * share
        local level = player:GetLevel()
        for _, creature in ipairs(player:GetCreaturesInRange(K.SUSPECT_SCAN_YARDS, 0, 1, 1) or {}) do
            if not creature:IsInCombat() then
                local lv = math.max(-5, math.min(5, creature:GetLevel() - level))
                local stretch = 1 + K.LEVEL_STEP * lv
                local d = creature:GetDistance(player)
                local gain = 0
                local ck = key(creature:GetGUID())
                -- Alchemy: a glowing creature sees farther, and a creature's own sight modifier.
                local sight = sight_base * stretch * (RUSTWRATH_SOULS.mod(ck, "glow") or 1)
                    * (RUSTWRATH_SOULS.mod(ck, "sight") or 1)
                if d < sight and creature:IsInFront(player, arc) and creature:IsWithinLoS(player) then
                    gain = gain + K.SIGHT_RATE * share * (K.SIGHT_FLOOR + (1 - K.SIGHT_FLOOR) * (1 - d / sight))
                end
                local heard = noise_base * stretch
                if d < heard then
                    gain = gain + K.NOISE_RATE * (1 - d / heard)
                end
                gain = gain * damp
                if gain > 0 then
                    heard_or_seen[ck] = true
                    local s = suspects[ck] or { guid = creature:GetGUID(), v = 0 }
                    suspects[ck] = s
                    s.v = math.min(SPOTTED, s.v + gain * dt)
                    s.x, s.y, s.z = player:GetX(), player:GetY(), player:GetZ()
                    if react(creature, s, player, now) then
                        suspects[ck] = nil
                        trace("spotted by %s (entry %d)", ck, creature:GetEntry())
                        unhide(player, state, true)
                        creature:AttackStart(player)
                        send_eye(player, state, 2, SPOTTED, ck)
                        return
                    end
                end
            end
        end
    end
    local top, top_key = 0, nil
    for ck, s in pairs(suspects) do
        if not heard_or_seen[ck] then
            s.v = s.v - K.SUSPICION_DECAY * dt
        end
        if s.v <= 0 then
            calm(player, s)
            suspects[ck] = nil
        elseif s.v > top then
            top, top_key = s.v, ck
        end
    end
    send_eye(player, state, state.hidden and 1 or (state.crouch and 2 or 0), top, top_key)
end

-- Hide, refresh or break, then the suspicion; every tick, worked every STEALTH_EVERY_MS.
local function stealth_tick(player, state, now)
    local want = state.crouch and not state.roll and player:IsAlive()
        and not player:IsInCombat() and not player:IsMounted()
        and not RUSTWRATH_SOULS.glowing(player)  -- alchemy's Radiance
    if state.hidden then
        local aura = player:GetAura(K.HIDE_SPELL)
        if not want or not aura or (state.rogue_added and not player:HasAura(state.rogue_added)) then
            -- Damage taken, combat, a cast that ended the rogue's Stealth, sprint, roll, mount.
            -- Standing up alone (CROUCH 0) unhides before this, with no cooldown.
            unhide(player, state, true)
        elseif aura:GetDuration() < K.HIDE_REFRESH_MS then
            aura:SetDuration(4000)
        end
    elseif want and now >= (state.hide_after or 0) then
        hide(player, state)
    end
    if now >= (state.stealth_at or 0) then
        state.stealth_at = now + K.STEALTH_EVERY_MS
        if state.hidden or state.suspects then
            work_suspicion(player, state, now)
        else
            send_eye(player, state, state.crouch and 2 or 0, 0, nil)
        end
    end
end

-- Hold a rogue's run speed against Stealth's slow, and learn the unslowed rate while not stealthed.
local function keep_speed(player, state)
    if not rogue_stealth_aura(player) then
        if not state.sprint_rate then
            state.free_rate = player:GetSpeed(K.MOVE_RUN) / K.BASE_RUN_SPEED
        end
        return
    end
    local want
    if state.sprint_rate then
        want = state.sprint_rate * stance_factor(state)
    else
        want = state.free_rate
    end
    if want and math.abs(player:GetSpeed(K.MOVE_RUN) - want * K.BASE_RUN_SPEED) > 0.05 then
        player:SetSpeed(K.MOVE_RUN, want, true)
    end
end

local function restore_stance(player, state)
    state.sprint, state.crouch, state.roll = nil, nil, nil
    unhide(player, state, false)
    forget_suspects(player, state)
    restore_speed(player, state)
    set_creep(player, state, false)
end

local function leave(player, k)
    local state = souls[k]
    if state then
        if player then
            restore_stance(player, state)
        end
        souls[k] = nil
    end
end

-- Handing a creature back: stock melee resumes, and it chases its victim again.
local function release(creature, ck)
    local m = managed[ck]
    managed[ck] = nil
    if not creature or not m then
        return
    end
    creature:RemoveFlag(K.UNIT_FIELD_FLAGS, K.UNIT_FLAG_PACIFIED)
    if m.broken_until then
        creature:EmoteState(K.EMOTE_STATE_NONE)
    end
    if m.strike or m.broken_until then
        creature:SetRooted(false)
    end
end

local function managed_creature(m)
    local map = GetMapById(m.map, m.instance)
    return map and map:GetWorldObject(m.guid)
end

-- Defined below, beside the strike code; the hit report calls it.
local break_stance, react_to_hit

-- One creature's stance (ER poise) as the window's bar reads it.
local function poise_text(creature, m)
    return string.format("POISE\t%s\t%d\t%d", key(creature:GetGUID()),
        math.max(0, math.floor(m.stance)), math.floor(m.stance_max))
end

-- `player`'s hit takes `points` of stance from `unit` (a light swing is 10, K.STANCE_PER_MOTION):
-- a swing's (land_attack), a shot's (land_shot) and a spell's (rustwrath_souls_catalysts.lua). The
-- charms, the enchants, a stance guard and Alchemy's Weight count alike for all of them. It breaks
-- the stance or makes the creature flinch. False for a creature this script does not drive, a
-- dead one, or one already broken.
function RUSTWRATH_SOULS.spend_stance(player, unit, points)
    local k = unit and key(unit:GetGUID())
    local m = k and managed[k]
    if not m or m.broken_until or not unit:IsAlive() then
        return false
    end
    local now = now_ms()
    local cost = points
    -- Charms (rustwrath_charms.lua): the pouch's "+N% stance damage".
    if RustWrathCharms then
        cost = cost * (1 + RustWrathCharms.special(player, "stance_damage") / 100)
    end
    -- T6/T7 enchants (rustwrath_enchant_souls.lua): "+N% stance damage".
    cost = cost * (1 + RUSTWRATH_SOULS.bonus(player, "stance_damage") / 100)
    if m.stance_refill_at and now >= m.stance_refill_at then
        m.stance = m.stance_max
        send(player, poise_text(unit, m))
    end
    if m.stance_guard_until and now < m.stance_guard_until then
        cost = cost * 0.5
    end
    -- Alchemy's Weight: a weighted creature's stance holds longer.
    cost = cost * 100 / math.max(1, RUSTWRATH_SOULS.mod(k, "poise") or 100)
    m.stance = m.stance - cost
    m.stance_refill_at = now + K.STANCE_REFILL_MS
    send(player, poise_text(unit, m))
    if m.stance <= 0 then
        break_stance(unit, k, m, now)
        RUSTWRATH_SOULS.emit("break", player, unit)
    elseif cost > 0 then
        react_to_hit(unit, m, cost, now)
    end
    return true
end

-- What a hit on `unit` is multiplied by for its broken stance: K.BROKEN_MULTIPLIER, else 1.
function RUSTWRATH_SOULS.broken_bonus(unit)
    return RUSTWRATH_SOULS.is_broken(unit) and K.BROKEN_MULTIPLIER or 1
end

-- Strike delivery (owner P0, 2026-12-05). `DealDamage(unit, n, true)` subtracts health and shows a
-- white hit and nothing else (ALE UnitMethods DealDamage), so no weapon enchant, poison, talent or
-- aura proc ever fired from a Souls swing. Where the server has `Unit:SoulsMeleeHit` (the S01
-- build), a main-hand swing goes through it instead (`deliver_native` below): a real auto-attack
-- the core rolls around the script's damage and outcome, with the core's own rage, procs, weapon
-- skill and queued strike, and none of the script's rage or queued-strike handling. Everywhere
-- else, and for the off hand and a shield bash, a swing lands as the strike spell (857602): a melee-class
-- physical spell carrying the damage `on_hit` worked out, so the core's spell-hit path runs the
-- procs (Spell.cpp: ProcSkillsAndAuras, and Player::CastItemCombatSpell for melee-class spells, the
-- way Heroic Strike procs Crusader). The row keeps the number as computed: always hits and is
-- never blocked (ATTR3_ALWAYS_HIT, ATTR0_NO_ACTIVE_DEFENSE), never crits (ATTR2_CANT_CRIT), takes
-- no caster % damage modifiers (ATTR6_IGNORE_CASTER_DAMAGE_MODIFIERS), no armour a second time
-- (spell_custom_attr ATTR0_CU_IGNORE_ARMOR), any range and no line of sight (the client already
-- judged the hit). It is cast non-triggered: a triggered cast marks its procs
-- PROC_EX_INTERNAL_TRIGGERED, which most talent procs refuse. A cast that cannot go off (stunned,
-- mid-cast, the spell not loaded) falls back to DealDamage, so a swing never loses its damage.
-- 857602 is the main hand's swing; 857603, the off hand's (a dual wielder's left-hand chain, every
-- other paired hit), is the same row with REQUIRES_OFFHAND_WEAPON, which sets the core's attack
-- type to the off hand: its weapon's enchants and procs.
-- template: seeded shell "Enemy Direct Damage"; delivering: { key, landed } while the spell is
-- cast.
-- A loaded spell cannot be loaded again with a changed row ("spell replays are not supported"),
-- so a change to the rows takes the next pair of ids: 857600/857601 were the strikes that could
-- not crit and are retired.
RUSTWRATH_SOULS.strike_spell = { spell = 857602, off_spell = 857603, template = 856500, ready = false,
    off_ready = false, delivering = nil }
RUSTWRATH_SOULS.strike_spell.off_row = {
    Name_Lang_enUS = "'Souls Strike (off hand)'",
    AttributesEx3 = tostring(0x00040000 + 0x01000000), -- ALWAYS_HIT, REQUIRES_OFFHAND_WEAPON
}
-- The shot of the ranged stance (`SHOT`): the same row as a ranged-class hit. It is cast when
-- the arrow arrives (on_shot, land_shot), so it is instant and checks no line of sight of its
-- own: the script checked it at the release, and the shooter may have stepped behind a wall
-- since. The stock Shoot and Auto Shot stop when the shooter moves, which an Elden Ring bow
-- does not (owner, 2026-12-06).
-- A loaded row cannot change, so each change took the next id: 857604 flew at 50 yd/s, 857605
-- at 90 and was cast at the release, which broke hiding and began the fight before the arrow
-- had landed (owner, 2026-12-06: hiding breaks on the first hit that lands).
RUSTWRATH_SOULS.strike_spell.shot_spell = 857606
RUSTWRATH_SOULS.strike_spell.shot_ready = false
RUSTWRATH_SOULS.strike_spell.shot_row = {
    Name_Lang_enUS = "'Souls Shot'",
    DefenseType = "3", -- SPELL_DAMAGE_CLASS_RANGED: ranged procs
}
-- A wand's bolt lands as its school's spell: wand_spell + school (1 holy to 6 arcane). ALE's
-- school DealDamage reports a hit's number with the resisted part taken off twice (its
-- SendAttackStateUpdate takes the whole hit and is handed what is left), so a resisted bolt showed
-- too little, and one more than half resisted showed 4294967231 (owner, 2026-12-13). The health it
-- took was right. The spell path takes the resistance once and reports what landed.
RUSTWRATH_SOULS.strike_spell.wand_spell = 857610
RUSTWRATH_SOULS.strike_spell.wand_ready = {} -- by school
function RUSTWRATH_SOULS.strike_spell.wand_row(school)
    return {
        Name_Lang_enUS = "'Souls Wand'",
        SchoolMask = string.format("%d", 2 ^ school),
        DefenseType = "3", -- SPELL_DAMAGE_CLASS_RANGED: ranged procs and crit chance
        -- ALWAYS_HIT, IGNORE_CASTER_MODIFIERS: the roll is whole, no spell power comes on top.
        AttributesEx3 = tostring(0x00040000 + 0x20000000),
    }
end
RUSTWRATH_SOULS.strike_spell.row = {
    Name_Lang_enUS = "'Souls Strike'",
    Description_Lang_enUS = "''",
    Effect_1 = "2", -- SPELL_EFFECT_SCHOOL_DAMAGE, base points from the cast
    EffectBasePoints_1 = "0",
    EffectDieSides_1 = "0",
    ImplicitTargetA_1 = "6", -- the target enemy
    ImplicitTargetB_1 = "0",
    SchoolMask = "1", -- physical
    DefenseType = "2", -- SPELL_DAMAGE_CLASS_MELEE: melee procs and weapon enchants
    PreventionType = "2", -- pacify stops it, silence does not
    Attributes = tostring(0x00200000), -- NO_ACTIVE_DEFENSE
    AttributesEx = tostring(0x00000080), -- NO_REFLECTION
    -- IGNORE_LINE_OF_SIGHT. Not CANT_CRIT (0x20000000): a strike rolls the wielder's melee crit
    -- chance and a crit doubles it, as a weapon swing's does (owner, 2026-12-06).
    AttributesEx2 = tostring(0x00000004),
    AttributesEx3 = tostring(0x00040000), -- ALWAYS_HIT
    AttributesEx4 = "0",
    AttributesEx5 = "0",
    AttributesEx6 = tostring(0x20000000), -- IGNORE_CASTER_DAMAGE_MODIFIERS
    AttributesEx7 = "0",
    RangeIndex = "13", -- anywhere
    CastingTimeIndex = "1",
    DurationIndex = "0",
    StartRecoveryCategory = "0",
    StartRecoveryTime = "0",
    FacingCasterFlags = "0",
    SpellVisualID_1 = "0",
}

-- Creates one strike row (the main row with `overrides` on top) and loads it live once. Returns
-- whether the spell is loaded.
local function ensure_strike_row(id, overrides, what)
    local S = RUSTWRATH_SOULS.strike_spell
    -- A strike is a weapon swing: its number floats white, like a melee hit's, not spell gold.
    -- Marked before either path below sends the row.
    if type(rw_native_style_melee) == "function" then
        rw_native_style_melee(id)
    end
    if GetSpellInfo(id) then
        -- Loaded by an earlier run. The clients must still be told its row: the client floats a
        -- spell's damage only for a spell it has a record of, and a spell this path found
        -- already loaded was never registered for the login rows.
        if type(rw_native_announce_spell) == "function" then
            rw_native_announce_spell(id)
        end
        return true
    end
    if type(rw_native_apply) ~= "function" then
        PrintInfo("[souls] strike spell unavailable: the rw_native bridge is not loaded; swings stay raw damage")
        return false
    end
    if not WorldDBQuery("SELECT 1 FROM spell_dbc WHERE ID = " .. id) then
        local q = WorldDBQuery("SELECT COLUMN_NAME FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() "
            .. "AND TABLE_NAME = 'spell_dbc' ORDER BY ORDINAL_POSITION")
        if not q then
            PrintInfo("[souls] strike spell unavailable: spell_dbc columns could not be read")
            return false
        end
        local list = {}
        repeat
            local name = q:GetString(0)
            list[#list + 1] = (name == "ID" and tostring(id)) or overrides[name] or S.row[name] or ("`" .. name .. "`")
        until not q:NextRow()
        WorldDBQuery(string.format("INSERT INTO spell_dbc SELECT %s FROM spell_dbc WHERE ID = %d",
            table.concat(list, ", "), S.template))
    end
    -- ATTR0_CU_IGNORE_ARMOR: `defended` already took the victim's armour.
    WorldDBQuery(string.format("INSERT IGNORE INTO spell_custom_attr (spell_id, attributes) VALUES (%d, %d)",
        id, 0x00008000))
    local ok, info = rw_native_apply("spell_dbc", id)
    local ready = ok and GetSpellInfo(id) and true or false
    PrintInfo(string.format("[souls] strike spell %d: %s", id,
        ready and ("loaded live; " .. what .. " proc") or ("unavailable: " .. tostring(info))))
    return ready
end

-- Creates the rows and loads them live once; runs from a world-update event (rw_native contract).
function RUSTWRATH_SOULS.strike_spell.ensure()
    local S = RUSTWRATH_SOULS.strike_spell
    S.ready = ensure_strike_row(S.spell, {}, "swings")
    S.off_ready = S.ready and ensure_strike_row(S.off_spell, S.off_row, "off-hand swings")
    -- Not styled as a ranged spell for the client: that would play the bow's cast clips on the
    -- shooter when the arrow lands. The client flies the arrow and plays the draw itself.
    S.shot_ready = S.ready and ensure_strike_row(S.shot_spell, S.shot_row, "shots")
    for school = 1, 6 do
        S.wand_ready[school] = S.ready
            and ensure_strike_row(S.wand_spell + school, S.wand_row(school), "wand bolts")
    end
end

-- Whether the core itself rolls a strike spell's crit. It does only for a spell that was in
-- spell_dbc when the server started: a spell's "can crit" mark is computed once, at startup
-- (ObjectMgr::InitializeSpellInfoPrecomputedData), and a spell rw_native loads into a running
-- server never gets it, so its crit chance is always 0 (found 2026-12-06: strikes on 857602 did
-- not crit). ALE cannot read that mark, but it can read its sibling from the same startup pass,
-- IsStackableWithRanks, which is true for these rows once computed and false until then.
function RUSTWRATH_SOULS.strike_spell.core_crits(spell)
    local info = GetSpellInfo(spell)
    local ok, marked = pcall(function()
        return info ~= nil and info:IsStackableWithRanks()
    end)
    return ok and marked == true
end

-- A weapon swing's crit on the hand's own crit chance.
function RUSTWRATH_SOULS.strike_spell.roll_weapon_crit(player, off)
    local chance = player:GetFloatValue(off and K.PLAYER_OFFHAND_CRIT_PERCENTAGE or K.PLAYER_CRIT_PERCENTAGE)
    return type(chance) == "number" and chance > 0 and math.random() * 100 < chance
end

-- Until the core can (a server restart loads the rows at startup), the script rolls a weapon
-- swing's crit itself, on the hand's own crit chance. Such a crit doubles the damage but is not
-- marked as one on the wire: its number floats as a plain hit and on-crit procs do not fire.
function RUSTWRATH_SOULS.strike_spell.roll_crit(player, spell, off)
    if RUSTWRATH_SOULS.strike_spell.core_crits(spell) then
        return false
    end
    return RUSTWRATH_SOULS.strike_spell.roll_weapon_crit(player, off)
end

-- Lands one swing's damage. `procs` false keeps the raw path (a queued strike already procced);
-- `off` lands it as the off hand's. Returns the damage it landed and whether the script's own
-- roll made it a crit (a weapon swing only: not a bash, not a swing a queued strike rode).
function RUSTWRATH_SOULS.strike_spell.deliver(player, unit, damage, procs, off)
    local S = RUSTWRATH_SOULS.strike_spell
    local spell = off and S.off_spell or S.spell
    local crit = procs and S.roll_crit(player, spell, off) or false
    if crit then
        damage = math.floor(damage * K.STRIKE_CRIT_MULTIPLIER + 0.5)
        trace("critical strike on %s: %d", key(unit:GetGUID()), damage)
    end
    if procs and (off and S.off_ready or (not off and S.ready)) and not player:IsCasting() then
        -- `damage` is what the strike's hit should carry: a target whose AI zeroes it (a stock
        -- training dummy) is given it back in on_damage_dealt.
        local landing = { key = key(unit:GetGUID()), landed = false, damage = damage }
        S.delivering = landing
        -- Triggered from the saddle: the core refuses a rider any other cast.
        local ok, err = pcall(function()
            player:CastCustomSpell(unit, spell, player:IsMounted() == true, damage)
        end)
        RUSTWRATH_SOULS.strike_spell.delivering = nil
        if landing.landed then
            return damage, crit
        end
        trace("strike spell on %s did not land (%s); raw damage", landing.key, ok and "cast refused" or tostring(err))
    end
    player:DealDamage(unit, damage, true)
    return damage, crit
end

-- Whether the server swings a Souls hit itself (the S01 build's `Unit:SoulsMeleeHit`): the core
-- runs the main-hand auto-attack around the damage and outcome the script sends, with its own
-- queued strike, rage, procs, skill-ups and weapon durability.
local function souls_melee_hit(player)
    return type(player.SoulsMeleeHit) == "function"
end

-- One main-hand swing through that method. Returns the damage it landed and whether the script
-- made it a crit, or nil when the core refused the swing (a stun, a cast in progress, a dead
-- target), so the caller lands it the old way. The crit is the script's own roll and doubles the
-- damage here: the core marks and counts the hit as the crit it is told, it does not double it.
function RUSTWRATH_SOULS.strike_spell.deliver_native(player, unit, damage)
    local S = RUSTWRATH_SOULS.strike_spell
    local crit = S.roll_weapon_crit(player, false)
    if crit then
        damage = math.floor(damage * K.STRIKE_CRIT_MULTIPLIER + 0.5)
        trace("critical strike on %s: %d", key(unit:GetGUID()), damage)
    end
    local ok, landed = pcall(function()
        return player:SoulsMeleeHit(unit, damage, crit)
    end)
    if ok and landed then
        return damage, crit
    end
    trace("SoulsMeleeHit on %s refused (%s); landing it raw", key(unit:GetGUID()),
        ok and "no swing" or tostring(landed))
    return nil
end

-- The stock training dummy's AI swallows every hit inside Unit::DealDamage
-- (npc_training_dummy::DamageTaken sets the damage to 0 before ALE's damage hook runs), which
-- made a Souls strike land twice and show nothing. Its entries are read once from the world DB
-- so on_damage_dealt can give the strike its number back: a dummy is the cheapest melee and
-- enchant test target.
RUSTWRATH_SOULS.dummy_entries = RUSTWRATH_SOULS.dummy_entries or {}
do
    local ok, err = pcall(function()
        local q = WorldDBQuery("SELECT `entry` FROM `creature_template` WHERE `ScriptName` = 'npc_training_dummy'")
        if not q then
            return
        end
        repeat
            RUSTWRATH_SOULS.dummy_entries[q:GetUInt32(0)] = true
        until not q:NextRow()
    end)
    if not ok then
        PrintInfo("[souls] training dummy entries unread: " .. tostring(err))
    end
end

-- Attunements (rustwrath_weapon_skills.lua, `RUSTWRATH_WEAPON_SKILLS`): a weapon's row in the
-- movesets script's `rw_weapon_traits` names its attunement, which splits each hit before armour.
-- Without either script, or without a row, a hit has none (0) and lands as it always did.
RUSTWRATH_SOULS.weapon_mean = weapon_mean

local function weapon_skills()
    local W = RUSTWRATH_WEAPON_SKILLS
    return type(W) == "table" and W or nil
end

-- The attunement of the swinging hand's weapon: the main hand's, or (`off`) the off hand's. Read
-- through W.traits_of, which skips items of no weapon group and caches a miss (no database query
-- per hit).
local function attunement_of(player, off)
    local W = weapon_skills()
    if not W or type(W.traits_of) ~= "function" then
        return 0
    end
    local item = player:GetEquippedItemBySlot(off and K.SLOT_OFFHAND or K.SLOT_MAINHAND)
    if not item then
        return 0
    end
    local row = W.traits_of(item)
    return row and tonumber(row.attunement) or 0
end

-- The blood and poison counters (W.status_hit) after a landed hit, capped at three average hits.
-- `add` is a skill's own counters ({ blood, poison }). Returns what went off, or nil.
function RUSTWRATH_SOULS.status_hit(player, unit, attunement_id, add)
    local W = weapon_skills()
    if not W or not W.status_hit then
        return nil
    end
    return W.status_hit(player, unit, attunement_id, 3 * weapon_mean(player), add)
end

-- Lands one unit's share of an attack (the roll x motion value x grip x counter x riposte x
-- sneak x broken, before armour). Returns what it dealt, whether it crit, how much of that the
-- core's native swing landed (its rage is the core's own), and the heal buff's percent of max
-- health (0 without one): the caller heals that once per swing (heal_swing), not per target.
-- opts:
--   off        the off hand's weapon swings (its attunement, spell and crit chance)
--   bash       a shield bash: never split, no procs
--   procs      the strike spell may carry it (else raw DealDamage)
--   native     a main-hand swing through the S01 `SoulsMeleeHit`; refused, it lands the old way
--   share      this unit's cleave share
--   stance_mv  the motion value the stance damage scales with
--   charge     the stance damage's bonus for a swing at a mounted sprint, or nil
--   riposte    the hit is a riposte (stance damage x K.RIPOSTE_MULTIPLIER); it takes the
--              creature's riposte window, which closes here, before anything is dealt
--   note       the trace line's head (on_hit's roll breakdown), or nil
--   skill      (Task 3, weapon skills) { stance = multiplier on the stance damage,
--              element = { school, share } another elemental part of `attack`,
--              blood = n, poison = n counters added per hit }
-- A weapon-skill buff (War Cry, Sacred Blade: W.hit_buff) rides every hit landed here, a plain
-- HIT's too: damage_pct more attack, stance_pct more stance damage on a heavy hit (motion value
-- over 1, or a skill hit), holy_share of the attack as its own holy part, and heal_pct of the
-- player's max health, returned for the caller to heal once per swing.
-- The attunement splits `attack`: phys_mult x (1 - share) of it goes through armour and the strike
-- spell, `share` of it through DealDamage with its school (the target's resistance and absorbs
-- apply), doubled when the physical part crit. The stance damage uses the whole attack, as before.
local function land_attack(player, state, unit, attack, opts)
    local now = now_ms()
    local k = key(unit:GetGUID())
    local m = managed[k]
    local skill = opts.skill
    local cleave = opts.share or 1
    local stance_mv = opts.stance_mv or 1
    local buff
    if weapon_skills() and weapon_skills().hit_buff then
        local ok, b = pcall(weapon_skills().hit_buff, player)
        if ok then
            buff = type(b) == "table" and b or nil
        else
            trace("skill buff on %s failed: %s", k, tostring(b))
        end
    end
    if buff then
        attack = attack * (1 + (tonumber(buff.damage_pct) or 0) / 100)
    end
    local ash_parry = opts.riposte and m and m.parry_stance or 1
    if opts.riposte and m then
        m.parried_until = nil
        m.parried_by = nil
        m.parry_stance = nil
    end
    local attunement, phys_mult, elem_share, school = 0, 1, 0, nil
    if not opts.bash and weapon_skills() then
        local ok, err = pcall(function()
            attunement = attunement_of(player, opts.off)
            phys_mult, elem_share, school = weapon_skills().attune_split(player, attunement)
        end)
        if not ok then
            trace("attunement on %s failed (%s); the stock hit", k, tostring(err))
            attunement, phys_mult, elem_share, school = 0, 1, 0, nil
        end
        phys_mult = tonumber(phys_mult) or 1
        elem_share = tonumber(elem_share) or 0
        if not school then
            elem_share = 0
        end
    end
    -- The parts besides the physical one: the attunement's, then a skill's own element.
    local parts = {}
    if school and elem_share > 0 then
        parts[#parts + 1] = { school = school, n = math.floor(attack * elem_share * cleave) }
    end
    local skill_element = skill and skill.element
    if skill_element and skill_element.school and (skill_element.share or 0) > 0 then
        parts[#parts + 1] = { school = skill_element.school,
            n = math.floor(attack * skill_element.share * cleave) }
    end
    if buff and (tonumber(buff.holy_share) or 0) > 0 then
        parts[#parts + 1] = { school = 1, n = math.floor(attack * buff.holy_share * cleave) }
    end
    local phys = attack * phys_mult * (1 - elem_share)
    local landed, through = defended(player, unit, phys)
    local damage = math.max(1, math.floor(landed * cleave + 0.5))
    if opts.note then
        local extra = ""
        for _, p in ipairs(parts) do
            extra = extra .. string.format(" + %d school %d", p.n, p.school)
        end
        trace("%s; armour lets %.2f, cleave %.2f -> %d%s", opts.note, through, cleave, damage, extra)
    end
    local landed_damage, crit
    local native_dealt = 0
    if opts.native then
        landed_damage, crit = RUSTWRATH_SOULS.strike_spell.deliver_native(player, unit, damage)
        if landed_damage then
            native_dealt = landed_damage
        end
    end
    if not landed_damage then
        landed_damage, crit = RUSTWRATH_SOULS.strike_spell.deliver(player, unit, damage, opts.procs, opts.off)
    end
    local dealt = landed_damage or damage
    -- The elemental parts crit with the physical one. DealDamage may report what got through
    -- (a full resist: 0); a server whose method returns nothing counts the whole part.
    for _, p in ipairs(parts) do
        local n = crit and math.floor(p.n * K.STRIKE_CRIT_MULTIPLIER) or p.n
        if n > 0 and unit:IsAlive() then
            local ok, got = pcall(function()
                return player:DealDamage(unit, n, false, p.school)
            end)
            if not ok then
                trace("school %d part on %s failed: %s", p.school, k, tostring(got))
            else
                dealt = dealt + (type(got) == "number" and got or n)
            end
        end
    end
    if m then
        local cost = K.STANCE_PER_MOTION * stance_mv * cleave * (opts.charge or 1)
            * (opts.riposte and K.RIPOSTE_MULTIPLIER or 1) * (skill and skill.stance or 1) * ash_parry
        if buff and (stance_mv > 1 or skill) then
            cost = cost * (1 + (tonumber(buff.stance_pct) or 0) / 100)
        end
        RUSTWRATH_SOULS.spend_stance(player, unit, cost)
    end
    if opts.riposte and dealt > 0 then
        RUSTWRATH_SOULS.emit("riposte", player, unit, dealt)
    end
    -- Blood and poison count each landed hit (a bash is no weapon's).
    local add = skill and (skill.blood or skill.poison) and { blood = skill.blood, poison = skill.poison } or nil
    if not opts.bash and (attunement == 9 or attunement == 10 or add) then
        local ok, fired = pcall(RUSTWRATH_SOULS.status_hit, player, unit, attunement, add)
        if not ok then
            trace("status counters on %s failed: %s", k, tostring(fired))
        elseif fired then
            trace("%s on %s", fired, k)
        end
    end
    local heal_pct = buff and tonumber(buff.heal_pct) or 0
    return dealt, crit, native_dealt, heal_pct
end
RUSTWRATH_SOULS.land_attack = land_attack

-- A swing's heal buff (land_attack's fourth value): heal_pct of max health, once per swing.
local function heal_swing(player, heal_pct)
    if not heal_pct or heal_pct <= 0 or not player:IsAlive() then
        return
    end
    local ok, err = pcall(function()
        local max = player:GetMaxHealth() or 0
        local hp = player:GetHealth() or 0
        player:SetHealth(math.min(max, hp + math.floor(max * heal_pct / 100)))
    end)
    if not ok then
        trace("skill heal failed: %s", tostring(err))
    end
end

-- The per-second budget HIT and SKILL_START share: false once a client sent more than
-- K.HITS_PER_SECOND of them this second (the rest are dropped silently).
local function within_hit_budget(state)
    local second = math.floor(now_ms() / 1000)
    if state.hit_second ~= second then
        state.hit_second, state.hits = second, 0
    end
    state.hits = state.hits + 1
    return state.hits <= K.HITS_PER_SECOND
end

-- What the weapon skills script (W.on_start, W.on_hit) needs of this one. `managed` is a getter:
-- a reload replaces the table.
RUSTWRATH_SOULS.skill_api = {
    K = K,
    send = send,
    weapon_roll = weapon_roll,
    shares = shares,
    cleave_of = cleave_of,
    melee_reach = melee_reach,
    centre_distance = centre_distance,
    angle_diff = angle_diff,
    two_handing_one_hander = two_handing_one_hander,
    unhide = unhide,
    heal_swing = heal_swing,
    managed = function() return managed end,
}

local function on_hit(player, state, fields)
    local now = now_ms()
    if not within_hit_budget(state) then
        return
    end
    local mv = math.max(0, math.min(tonumber(fields[2]) or 100, 500)) / 100
    -- An off-hand hit (a dual wielder's left hand, or the left-hand weapon held in both hands):
    -- the off weapon's roll, cleave, enchants and rage.
    local off = fields[5] == "off" and has_offhand_weapon(player)
    -- The same report with a shield there: the shield held in both hands, bashing.
    local bash = fields[5] == "off" and not off and has_shield(player)
    local grip = (fields[4] == "2" and (bash or two_handing_one_hander(player, off))) and K.TWO_HAND_BONUS or 1
    local hostile = {}
    for _, unit in ipairs(player:GetUnfriendlyUnitsInRange(K.HIT_REACH_YARDS) or {}) do
        hostile[key(unit:GetGUID())] = unit
    end
    local units, seen = {}, {}
    for _, text in ipairs(split(fields[3], ",")) do
        local unit = hostile[text]
        if unit and not seen[text] and unit:IsAlive() and #units < K.MAX_TARGETS_REPORTED then
            seen[text] = true
            units[#units + 1] = unit
        end
    end
    if #units == 0 then
        return
    end
    -- The S01 server swings a main-hand hit itself, queued strike and all (`SoulsMeleeHit`).
    local native = not off and not bash and souls_melee_hit(player)
    -- Otherwise a queued strike rides the main-hand weapon's swing only.
    local strike = (not off and not bash and not native) and queued_strike(player, state) or nil
    table.sort(units, function(a, b)
        return player:GetDistance(a) < player:GetDistance(b)
    end)
    local c, cap = cleave_of(player, off)
    if bash then
        c, cap = 0, 1
    end
    while #units > cap do
        table.remove(units)
    end
    -- S02-04: the server accepts the swing only inside its attack window, in range and with
    -- stamina; refused, nothing lands and the client's bar flashes.
    if not RWSouls.validate_hit(player, units[1], RWSouls.TUNING.hit_cost) then
        send(player, "REFUSED\tstamina")
        return
    end
    local share = shares(units, c)
    -- The strike's bonus goes to the reported creatures its own hit landed on (Cleave: two), or to
    -- the nearest one when it struck none of them (its target unreported, or dodged).
    local boosted = {}
    if strike then
        for _, unit in ipairs(units) do
            local k = key(unit:GetGUID())
            if strike.hit[k] then
                boosted[k] = true
            end
        end
        if next(boosted) == nil then
            boosted[key(units[1]:GetGUID())] = true
        end
    end
    -- Decisions 8 and 10: AR is the weapon's DPS over the 2.0 s reference and MV = w = speed /
    -- 2.0, so a light swing deals the stock hit; the kit's motion value scales it from there.
    -- Elden Ring's per-hit damage on top: the grip, a counter hit on a creature mid-windup, a
    -- riposte, then the victim's armour through the defense curve (heavy hits lose less of it).
    local roll = bash and shield_roll(player) or weapon_roll(player, off)
    -- Speed matters from the saddle: at a sprint the mount's weight is behind the blow.
    local charge = state.sprint and player:IsMounted() == true
    local dealt, critical, native_dealt, heal_pct = 0, false, 0, 0
    local hidden = state.hidden
    for i, unit in ipairs(units) do
        local m = managed[key(unit:GetGUID())]
        local riposte = m and m.parried_until and now < m.parried_until
        local counter = (m and m.strike) and K.COUNTER_BONUS or 1
        -- A sneak attack: landed from hiding on a creature that has not caught on.
        local sneak = hidden and unaware(state, unit)
        local base = roll
        if boosted[key(unit:GetGUID())] then
            base = roll * strike.pct + strike.flat
        end
        local attack = base * mv * grip * counter * (riposte and K.RIPOSTE_MULTIPLIER or 1)
            * (sneak and K.SNEAK_MULTIPLIER or 1) * (charge and K.RIDE_SPRINT_DAMAGE or 1)
        if riposte then
            attack = attack * (1 + RUSTWRATH_SOULS.bonus(player, "riposte_damage") / 100)
        end
        if m and m.broken_until and now < m.broken_until then
            attack = attack * K.BROKEN_MULTIPLIER
        end
        if sneak then
            send(player, "SNEAK\t" .. key(unit:GetGUID()))
            trace("sneak attack on %s", key(unit:GetGUID()))
        end
        local note = K.TRACE and string.format("hit %s%s: roll %.1f%s x mv %.2f x grip %.2f x counter %.2f%s = %.1f",
            key(unit:GetGUID()), off and " (off hand)" or (bash and " (shield bash)" or ""), roll,
            base ~= roll and string.format(" -> %.1f strike", base) or "", mv, grip,
            counter, (riposte and " x riposte" or "") .. (charge and " x charge" or ""), attack) or nil
        -- A swing a queued strike rode already procced through the strike's own cast, and a
        -- shield bash is no weapon swing: both land raw, with no weapon procs.
        local landed_damage, crit, landed_native, healed = land_attack(player, state, unit, attack, {
            off = off, bash = bash, procs = not native and not strike and not bash, native = native,
            share = share[i], stance_mv = mv, riposte = riposte, note = note,
            charge = charge and K.RIDE_SPRINT_STANCE or nil,
        })
        dealt = dealt + landed_damage
        native_dealt = native_dealt + landed_native
        critical = critical or crit == true
        heal_pct = math.max(heal_pct, healed or 0)
    end
    -- A heal buff heals once per swing, however many it cleaved.
    heal_swing(player, heal_pct)
    -- One swing, one auto-attack's rage, on all it dealt (a cleave is still one swing). A swing a
    -- strike rode earns none, as a stock on-next-swing hit does not. A native swing's rage is the
    -- core's own, so only damage that had to land the old way earns the script's.
    if not strike then
        reward_rage(player, dealt - native_dealt, critical, off)
    end
    -- The attack landed: out of hiding (a swing that struck nothing never gets here).
    unhide(player, state, true)
end

local function on_swing(player, fields)
    local name = fields[2]
    if not name or #name > 48 then
        return
    end
    local text = "SWING\t" .. key(player:GetGUID()) .. "\t" .. name
    local me = key(player:GetGUID())
    for _, other in ipairs(player:GetPlayersInRange(K.SWING_RELAY_YARDS) or {}) do
        local ok = key(other:GetGUID())
        if ok ~= me and souls[ok] then
            send(other, text)
        end
    end
end

local function on_verdict(player, fields)
    local id = tonumber(fields[2])
    local outcome = fields[3]
    local k = key(player:GetGUID())
    for _, m in pairs(managed) do
        local strike = m.strike
        if strike and strike.id == id and strike.victim_key == k then
            if outcome == "hit" or outcome == "guard" or outcome == "parry" or outcome == "dodge" or outcome == "miss" then
                -- S02-04: a dodge is honoured only if the server's i-frame window covered the
                -- strike's deadline (resolve_at), not the verdict's arrival: the verdict may
                -- come up to VERDICT_GRACE_MS late. Outside the window the blow is a hit.
                -- A non-dodged blow takes the poise buffer.
                if outcome == "dodge" and not RWSouls.in_iframes(player, strike.resolve_at) then
                    outcome = "hit"
                    send(player, "REFUSED\tiframes")
                end
                if outcome == "hit" or outcome == "guard" then
                    if RWSouls.take_hit(player, 20) then
                        send(player, "POISEBREAK")
                    end
                end
                strike.verdict = outcome
                -- A parry carries how long the strike waited inside its window; the client sends
                -- it so the server can tell a read (perfect) from an early press.
                strike.parry_age = tonumber(fields[4])
            end
            return
        end
    end
end

-- Existing MODE keepalives refresh nearby clients' remote pose leases.
local function announce_peer(player, state)
    local me = key(player:GetGUID())
    local text = "PEER\t" .. me .. "\t" .. (state.sprint and "1" or "0")
    for _, other in ipairs(player:GetPlayersInRange(K.SWING_RELAY_YARDS) or {}) do
        local other_key = key(other:GetGUID())
        if other_key ~= me and souls[other_key] then
            send(other, text)
        end
    end
end

local on_critical

-- The roll score an older client picks its roll from (its `LOAD <score>`: 0-6 the light roll,
-- 7-26 the medium, 27-37 the heavy, each farther the lower it is), drawn from the tier and the
-- percent so an unrebuilt client already rolls by the equip load. Overloaded is past the heavy
-- band; the server refuses that roll.
function RWSouls.load_score(load)
    local p = load.percent
    if load.tier == "light" then
        return math.floor(6 * p / K.EQUIP_LIGHT_MAX + 0.5)
    elseif load.tier == "medium" then
        return 7 + math.floor(19 * (p - K.EQUIP_LIGHT_MAX) / (K.EQUIP_MEDIUM_MAX - K.EQUIP_LIGHT_MAX) + 0.5)
    elseif load.tier == "heavy" then
        return 27 + math.floor(10 * (p - K.EQUIP_MEDIUM_MAX) / (K.EQUIP_HEAVY_MAX - K.EQUIP_MEDIUM_MAX) + 0.5)
    end
    return 40
end

-- Tell the client its equip load when it changed, or always with `force`:
-- LOAD <roll score> <percent> <light|medium|heavy|overloaded>. Overloaded slows the run
-- (stance_factor), so a change of it re-applies the speed.
local function send_load(player, state, force)
    local load = RWSouls.equip_load(player)
    local text = "LOAD\t" .. RWSouls.load_score(load) .. "\t" .. load.percent .. "\t" .. load.tier
    if force or state.load ~= text then
        state.load = text
        send(player, text)
    end
    -- A chat line when the tier changes (and when Souls mode turns on): the client's HUD has no
    -- text, so this is where the percent and the tier are read. At most one a K.EQUIP_SAY_GAP_MS:
    -- a weapon swap back and forth across a tier line says the first change at once and the tier
    -- it settled on after the gap, not a line a swap (the HUD's meter follows every change).
    if state.load_tier ~= load.tier and now_ms() >= (state.load_said_until or 0) then
        state.load_tier = load.tier
        state.load_said_until = now_ms() + K.EQUIP_SAY_GAP_MS
        player:SendBroadcastMessage(string.format(
            "|cffd0a060Equip load:|r %s, %d%% (%.1f of %.1f)%s", K.EQUIP_TIER_NAMES[load.tier],
            load.percent, load.weight, load.capacity, K.EQUIP_TIER_NOTES[load.tier]))
    end
    local overloaded = load.tier == "overloaded" or nil
    if state.overloaded ~= overloaded then
        state.overloaded = overloaded
        trace("%s equip load %d%% %s", key(player:GetGUID()), load.percent, load.tier)
    end
    RWSouls.keep_overload(player, state)
end

-- A sprint or a roll breaks hiding with the cooldown. The client stands up for either, and its
-- CROUCH 0 may arrive first (no cooldown), so a hide ended just before counts too.
K.BROKE_COVER_MS = 500
local function broke_cover(player, state)
    if state.hidden or now_ms() - (state.unhid_at or -K.BROKE_COVER_MS) < K.BROKE_COVER_MS then
        unhide(player, state, true)
    end
end

-- The client paces its own roll and never sends ROLL; what it does send is SWING <action> as each
-- action starts. A dodge's start (a roll row of any load, `Roll…` but not `RollAttack`, or the
-- backstep) is the roll the core's state must know of: it spends the roll's stamina and opens
-- the i-frame window the dodge verdict is judged against. Before this, no roll ever reached
-- StartRWSoulsRoll, so every dodge verdict met a closed window. Overloaded, or short of the
-- core's stamina, the roll is refused: REFUSED flashes the bar and a dodge verdict is a hit.
function RWSouls.on_action(player, state, name)
    if type(name) ~= "string" then
        return
    end
    local bare = name:gsub("^Light", ""):gsub("^Medium", ""):gsub("^Heavy", "")
    local dodge = (bare:sub(1, 4) == "Roll" and not bare:find("Attack", 1, true)) or name == "Backstep"
    if not dodge then
        return
    end
    if state.overloaded then
        send(player, "REFUSED\toverloaded")
    elseif RWSouls.start_roll(player) == false then
        send(player, "REFUSED\tstamina")
    else
        broke_cover(player, state)
    end
end

-- A bow's, crossbow's or gun's Arts (owner, 2026-12-12: "bring new features"): the skill key with
-- the ranged weapon drawn. The client picks the Art by the weapon (a slow one Mighty Shot, a fast
-- bow Barrage, a thrown weapon Flurry), sends `ART <name>` as the draw begins, and the next `shots` shots are the Art's:
-- `damage` and `stance` multiply each, `pace_ms` replaces the weapon's pace. Paid in mana as a
-- weapon skill is, and answered as one (`SKILL <id> OK|NO`). `ART end` gives up what is left.
RUSTWRATH_SOULS.ARTS = {
    mighty = { id = 9001, name = "Mighty Shot", shots = 1, damage = 1.6, stance = 4 },
    barrage = { id = 9002, name = "Barrage", shots = 5, damage = 0.6, stance = 0.8, pace_ms = 200 },
    flurry = { id = 9004, name = "Flurry", shots = 3, damage = 0.9, stance = 1.2, pace_ms = 280, thrown = true },
}
K.THROWN_SUBCLASS = { [16] = true }
RUSTWRATH_SOULS.ART_LIFE_MS = 12000  -- an Art's shots are its own this long after its press
RUSTWRATH_SOULS.PERFECT = 1.15       -- a shot loosed right as the draw is full (the client's word)

function RUSTWRATH_SOULS.on_art(player, state, fields)
    local art = RUSTWRATH_SOULS.ARTS[fields[2] or ""]
    if not art then
        state.art = nil
        return
    end
    local W = weapon_skills()
    local weapon = player:GetEquippedItemBySlot(K.SLOT_RANGED)
    local why
    if not player:IsAlive() then
        why = "dead"
    elseif player:IsMounted() then
        why = "mounted"
    elseif not weapon or weapon:GetClass() ~= K.ITEM_CLASS_WEAPON
        or not (art.thrown and K.THROWN_SUBCLASS or K.AMMO_SUBCLASS)[weapon:GetSubClass()] then
        why = "weapon"
    elseif W and type(W.spend_mana) == "function" then
        local _, paid = W.spend_mana(player)
        why = not paid and "mana" or nil
    end
    if why then
        send(player, string.format("SKILL\t%d\tNO\t%s", art.id, why))
        return
    end
    state.art = { art = art, left = art.shots, until_ = now_ms() + RUSTWRATH_SOULS.ART_LIFE_MS }
    send(player, string.format("SKILL\t%d\tOK\t0", art.id))
    trace("%s begins", art.name)
end

-- The Art whose shot `state`'s next one is, or nil.
function RUSTWRATH_SOULS.art_now(state)
    local running = state.art
    if running and running.left > 0 and now_ms() <= running.until_ then
        return running.art
    end
    state.art = nil
    return nil
end

-- A shot of the running Art was loosed: that Art, or nil for an ordinary shot.
function RUSTWRATH_SOULS.take_art(state)
    local art = RUSTWRATH_SOULS.art_now(state)
    if art then
        state.art.left = state.art.left - 1
    end
    return art
end

-- What a draw of `draw` (0 to 1) makes of the ranged roll: K.SHOT_QUICK at none, exactly 1 at
-- K.SHOT_BASE_DRAW, K.SHOT_FULL at a full draw, each stretch along its own curve.
function RUSTWRATH_SOULS.draw_multiplier(draw)
    draw = math.max(0, math.min(1, tonumber(draw) or 0))
    local base = math.max(0.01, math.min(0.99, K.SHOT_BASE_DRAW))
    if draw >= 1 then
        return K.SHOT_FULL
    elseif draw == base then
        return 1
    elseif draw < base then
        return K.SHOT_QUICK + (1 - K.SHOT_QUICK) * (draw / base) ^ K.SHOT_DRAW_CURVE
    end
    return 1 + (K.SHOT_FULL - 1) * ((draw - base) / (1 - base)) ^ K.SHOT_OVERDRAW_CURVE
end

-- The damage school of the wand `entry` (item_template.dmg_type1: 1 holy, 2 fire, 3 nature,
-- 4 frost, 5 shadow, 6 arcane), read once an entry. Physical or unreadable reads as arcane: a
-- wand's bolt is never taken by armour.
RUSTWRATH_SOULS.wand_schools = RUSTWRATH_SOULS.wand_schools or {}
function RUSTWRATH_SOULS.wand_school(entry)
    entry = math.floor(tonumber(entry) or 0)
    local known = RUSTWRATH_SOULS.wand_schools[entry]
    if known then
        return known
    end
    local school = K.SCHOOL_ARCANE
    local q = WorldDBQuery("SELECT dmg_type1 FROM item_template WHERE entry = " .. entry)
    if q then
        local read = q:GetUInt32(0)
        if type(read) == "number" and read >= 1 and read <= 6 then
            school = read
        end
    end
    RUSTWRATH_SOULS.wand_schools[entry] = school
    return school
end

-- An arrow of `state`'s player arrives on the unit it was loosed at. The damage is rolled now:
-- the ranged roll (ammunition and attack power in) by the draw and the head, through the target's
-- armour, cast as the shot spell. A creature that has not caught on takes a sneak attack, and
-- the hit takes the player out of hiding: this is the first moment a shot does (owner,
-- 2026-12-06). A target that died or left meanwhile is a miss, and a miss keeps the hiding.
local function land_shot(player, state, shot)
    local S = RUSTWRATH_SOULS.strike_spell
    local map = player:GetMap()
    local unit = map and map:GetWorldObject(shot.guid)
    if not unit or not unit:IsAlive() or not unit:IsInWorld() then
        trace("shot at %s found nothing: the target is gone", shot.key)
        return
    end
    local lo = player:GetFloatValue(K.UNIT_FIELD_MINRANGEDDAMAGE) or 0
    local hi = math.max(lo, player:GetFloatValue(K.UNIT_FIELD_MAXRANGEDDAMAGE) or lo)
    local roll = lo + math.random() * (hi - lo)
    -- A wand's bolt: no draw to scale it, and its damage is the wand's own school, which the
    -- target's resistance and absorbs take from (no armour, no shot spell).
    local weapon = player:GetEquippedItemBySlot(K.SLOT_RANGED)
    if weapon and weapon:GetClass() == K.ITEM_CLASS_WEAPON and weapon:GetSubClass() == K.SUBCLASS_WAND then
        roll = roll * K.WAND_DAMAGE * (shot.head and K.SHOT_HEAD or 1) * RUSTWRATH_SOULS.broken_bonus(unit)
        local sneak = state.hidden and unaware(state, unit)
        if sneak then
            roll = roll * K.SNEAK_MULTIPLIER
            send(player, "SNEAK\t" .. shot.key)
        end
        local damage = math.max(1, math.floor(roll + 0.5))
        local school = RUSTWRATH_SOULS.wand_school(weapon:GetEntry())
        -- The S01 server's DealDamage deals a spell id's damage and runs its procs: the wand's
        -- own Shoot (item_template spellid_1) makes the bolt proc what a stock Shoot procs. An
        -- older server's spell branch deals 0, so it keeps the school-only form.
        local spell = ALE_RUSTWRATH_S01 == 1 and weapon:GetSpellId(0) or nil
        if not (type(spell) == "number" and spell > 0) then
            spell = nil
        end
        local bolt = not spell and S.wand_ready[school] and S.wand_spell + school or nil
        -- The script's own crit, unless the core rolls the bolt's (strike_spell.core_crits).
        local crit = false
        if not (bolt and S.core_crits(bolt)) then
            local chance = player:GetFloatValue(K.PLAYER_RANGED_CRIT_PERCENTAGE)
            crit = type(chance) == "number" and chance > 0 and math.random() * 100 < chance
            if crit then
                damage = math.floor(damage * K.STRIKE_CRIT_MULTIPLIER + 0.5)
            end
        end
        trace("wand bolt %s lands%s%s, school %d%s, roll %.1f%s -> %d", shot.key,
            shot.head and ", headshot" or "", sneak and ", sneak attack" or "", school,
            spell and string.format(", Shoot %d", spell) or "", roll,
            crit and ", critical" or "", damage)
        if spell then
            player:DealDamage(unit, damage, false, school, spell)
        else
            -- Triggered: it lands whatever the player is at, and the client, which plays a cast
            -- motion for a magic spell of its own, leaves a triggered one alone. A bolt wholly
            -- resisted or absorbed deals 0, so nothing lands it a second time.
            local ok, err = false, "no spell"
            if bolt then
                ok, err = pcall(function()
                    player:CastCustomSpell(unit, bolt, true, damage)
                end)
            end
            if not ok then
                trace("wand bolt on %s lands as raw damage: %s", shot.key, tostring(err))
                player:DealDamage(unit, damage, false, school)
            end
        end
        RUSTWRATH_SOULS.spend_stance(player, unit, K.WAND_STANCE * (shot.head and K.SHOT_HEAD or 1))
        unhide(player, state, true)
        return
    end
    local strength = RUSTWRATH_SOULS.draw_multiplier(shot.draw) * (shot.head and K.SHOT_HEAD or 1)
        * (shot.perfect and shot.draw >= 1 and RUSTWRATH_SOULS.PERFECT or 1)
    roll = roll * strength * (shot.art and shot.art.damage or 1) * RUSTWRATH_SOULS.broken_bonus(unit)
    -- A shot from hiding on a creature that has not caught on is a sneak attack, as a swing is.
    -- Judged as the arrow lands: a second arrow behind the one that gave the player away is none.
    local sneak = state.hidden and unaware(state, unit)
    if sneak then
        roll = roll * K.SNEAK_MULTIPLIER
        send(player, "SNEAK\t" .. shot.key)
    end
    local through = 1 - armor_reduction(player, unit)
    local damage = math.max(1, math.floor(roll * through + 0.5))
    -- The script's own crit while the core cannot roll it (strike_spell.core_crits).
    local crit = false
    if not S.core_crits(S.shot_spell) then
        local chance = player:GetFloatValue(K.PLAYER_RANGED_CRIT_PERCENTAGE)
        crit = type(chance) == "number" and chance > 0 and math.random() * 100 < chance
        if crit then
            damage = math.floor(damage * K.STRIKE_CRIT_MULTIPLIER + 0.5)
        end
    end
    trace("shot %s lands: drawn %.2f%s%s, roll %.1f, armour lets %.2f%s -> %d", shot.key, shot.draw,
        shot.head and ", headshot" or "", sneak and ", sneak attack" or "", roll, through,
        crit and ", critical" or "", damage)
    -- As a swing's (strike_spell.deliver): the spell, or the raw damage when it cannot be cast
    -- (stunned, mid-cast, the row not loaded), so an arrow that arrives never loses its damage.
    local landing = { key = shot.key, landed = false }
    if S.shot_ready and not player:IsCasting() then
        S.delivering = landing
        local ok, err = pcall(function()
            player:CastCustomSpell(unit, S.shot_spell, player:IsMounted() == true, damage)
        end)
        RUSTWRATH_SOULS.strike_spell.delivering = nil
        if not landing.landed then
            trace("shot spell on %s did not land (%s); raw damage", shot.key, ok and "cast refused" or tostring(err))
        end
    end
    if not landing.landed then
        player:DealDamage(unit, damage, true)
    end
    RUSTWRATH_SOULS.spend_stance(player, unit, K.SHOT_STANCE * strength * (shot.art and shot.art.stance or 1))
    -- The hit landed: out of hiding, as after a swing that landed.
    unhide(player, state, true)
end

-- Whether `player` may loose a shot now: not in the air on a flyer, a bow, gun, thrown weapon or crossbow in the
-- ranged slot, and K.SHOT_PACE of the weapon's attack time since the last shot. Returns the
-- time when they may, else nil (the refusal is traced).
local function may_shoot(player, state)
    if not player:IsAlive() then
        trace("shot refused: dead")
        return nil
    end
    if player:IsMounted() and (player:IsFlying() or player:IsTaxi()) then
        trace("shot refused: flying")
        return nil
    end
    local weapon = player:GetEquippedItemBySlot(K.SLOT_RANGED)
    if not weapon or weapon:GetClass() ~= K.ITEM_CLASS_WEAPON or not K.SHOT_SUBCLASS[weapon:GetSubClass()] then
        trace("shot refused: the ranged slot holds %s", weapon
            and string.format("class %d subclass %d", weapon:GetClass(), weapon:GetSubClass()) or "nothing")
        return nil
    end
    local now = now_ms()
    -- A float on the server (Unit::SetAttackTime); read as an integer it gave the float's bits
    -- and a pace of days, so every shot after the first was refused (found 2026-12-06).
    local attack_ms = player:GetFloatValue(K.UNIT_FIELD_RANGEDATTACKTIME) or 0
    if attack_ms <= 0 then
        attack_ms = 2000
    end
    local art = RUSTWRATH_SOULS.art_now(state)
    local pace = art and art.pace_ms or math.max(K.SHOT_MIN_MS, attack_ms * K.SHOT_PACE)
    if state.shot_at and now - state.shot_at < pace - K.SHOT_SLACK_MS then
        trace("shot refused: %d ms after the last, pace %d", now - state.shot_at, pace)
        return nil
    end
    return now
end

-- How far a shot was drawn, 0 to 1, from the client's thousandths: no further than the time
-- since the last shot (`last`, nil for none) allows the fastest draw there is (a hasted bow's:
-- K.SHOT_RATE_MAX; held to the unhasted time, a fast bow's full draw came out a weak one).
local function drawn(text, now, last)
    local draw = math.max(0, math.min(1, (tonumber(text) or 0) / 1000))
    if last then
        draw = math.min(draw, (now - last) * math.max(1, K.SHOT_RATE_MAX) / K.SHOT_FULL_MS)
    end
    return draw
end

-- Spend one of `player`'s selected arrows or bullets on a shot of the ranged-slot weapon.
-- Returns false when the shot must be refused for want of them (K.SHOT_NEEDS_AMMO), else true.
local function spend_ammo(player, state)
    if not K.SHOT_SPENDS_AMMO then
        return true
    end
    local weapon = player:GetEquippedItemBySlot(K.SLOT_RANGED)
    if not weapon or not K.AMMO_SUBCLASS[weapon:GetSubClass()] then
        return true
    end
    local entry = player:GetUInt32Value(K.PLAYER_AMMO_ID) or 0
    if entry > 0 and (player:GetItemCount(entry) or 0) > 0 then
        player:RemoveItem(entry, 1)
        state.ammo_spent = (state.ammo_spent or 0) + 1
        state.ammo_entry = entry
        return true
    end
    trace("shot %s: no ammunition selected or left", K.SHOT_NEEDS_AMMO and "refused" or "flies")
    return not K.SHOT_NEEDS_AMMO
end

-- PICKUP <count>: the client walked over that many stuck arrows and took them up. Each gives
-- back one of the ammunition last spent, at K.AMMO_RECOVER_CHANCE, up to what was spent.
local function on_pickup(player, state, fields)
    local count = math.max(0, math.min(50, math.floor(tonumber(fields[2]) or 0)))
    local entry = state.ammo_entry
    if count == 0 or not entry or not player:IsAlive() then
        return
    end
    local back = 0
    for _ = 1, count do
        if (state.ammo_spent or 0) <= back then
            break
        end
        if math.random() < K.AMMO_RECOVER_CHANCE then
            back = back + 1
        end
    end
    if back > 0 and player:AddItem(entry, back) then
        state.ammo_spent = state.ammo_spent - back
    end
    trace("picked up %d arrow(s): %d back of item %d", count, back, entry)
end

-- The unit `guid_key` names among those `player` may attack within `reach` yards, alive.
local function shot_target(player, guid_key, reach)
    for _, u in ipairs(player:GetUnfriendlyUnitsInRange(reach) or {}) do
        if key(u:GetGUID()) == guid_key then
            return u:IsAlive() and u or nil
        end
    end
    return nil
end

-- SHOT <target guid> <draw, thousandths> <head 0|1> [aimed 0|1] [speed yd/s] [release ms]
-- [perfect 0|1]: one
-- shot of the ranged-slot weapon at a unit the client chose (a locked enemy, or the hip's pick),
-- drawn that far. The client's fire clip lets the arrow go the release time after this
-- (K.SHOT_RELEASE_MS when it names none) and flies it at the speed it names (K.SHOT_SPEED); this
-- holds the hit until it would arrive and lands it then (land_shot). Nothing here breaks hiding
-- or starts the fight: the draw, the release and the flight keep both. A shot not aimed reaches
-- K.SHOT_HIP_RANGE_YARDS, an aimed one K.SHOT_RANGE_YARDS; a client that does not say is taken
-- as aiming. A target out of sight behind scenery is not hit. Shots come no faster than
-- K.SHOT_PACE of the weapon's attack time. A bow, crossbow or gun spends one of its ammunition
-- (spend_ammo).
local function on_shot(player, state, fields)
    local now = may_shoot(player, state)
    if not now then
        return
    end
    local reach = fields[5] == "0" and K.SHOT_HIP_RANGE_YARDS or K.SHOT_RANGE_YARDS
    local unit = shot_target(player, fields[2], reach)
    if not unit then
        trace("shot refused: %s is no living attackable unit within %d yd", tostring(fields[2]), reach)
        return
    end
    if not spend_ammo(player, state) then
        return
    end
    local last = state.shot_at
    state.shot_at = now
    local art = RUSTWRATH_SOULS.take_art(state)
    -- Scenery in the way takes the arrow: no hit, and the hiding stays.
    if player:IsWithinLoS(unit) == false then
        trace("shot at %s struck scenery: no line of sight", fields[2])
        return
    end
    local shot = { guid = unit:GetGUID(), key = fields[2], draw = drawn(fields[3], now, last),
        head = fields[4] == "1", perfect = fields[8] == "1", art = art }
    local speed = math.max(K.SHOT_SPEED_MIN, math.min(K.SHOT_SPEED_MAX, tonumber(fields[6]) or K.SHOT_SPEED))
    local release = math.max(0, math.min(K.SHOT_RELEASE_MAX_MS, tonumber(fields[7]) or K.SHOT_RELEASE_MS))
    local flight = math.max(1, math.floor(math.min(K.SHOT_FLIGHT_MAX_MS,
        release + (player:GetDistance(unit) or 0) / speed * 1000)))
    trace("shot %s loosed: drawn %.2f%s, %d ms in the air", shot.key, shot.draw,
        shot.head and ", at the head" or "", flight)
    local k = key(player:GetGUID())
    CreateLuaEvent(function()
        local st = souls[k]
        local shooter = st and GetPlayerByGUID(st.guid)
        if shooter and shooter:IsInWorld() and shooter:IsAlive() then
            local ok, err = pcall(land_shot, shooter, st, shot)
            if not ok then
                trace("shot on %s failed: %s", shot.key, tostring(err))
            end
        end
    end, flight, 1)
end

-- LOOSE <draw, thousandths> [id] [perfect 0|1]: an unguided shot was loosed (the client's manual aim). The
-- client flies the arrow itself, under its own speed and gravity, and resolves what it strikes;
-- when that is a unit it says so with ARROW. This counts the shot against the weapon's pace and
-- keeps it, drawn that far, for the one hit it may land. The id is the client's name for this
-- arrow, which its ARROW repeats: without it an arrow that struck took the oldest shot kept,
-- which after a miss was the missed arrow's, at that one's draw (seen 2026-12-07: loosed at
-- 0.98, landed as 1.00). Like SHOT it breaks no hiding and starts no fight.
local function on_loose(player, state, fields)
    local now = may_shoot(player, state)
    if not now then
        return
    end
    if not spend_ammo(player, state) then
        return
    end
    local last = state.shot_at
    state.shot_at = now
    local loosed = state.loosed or {}
    state.loosed = loosed
    -- Arrows that never struck anything have long landed.
    while loosed[1] and (now - loosed[1].at > K.LOOSE_LIFE_MS or #loosed >= K.LOOSE_MAX) do
        table.remove(loosed, 1)
    end
    loosed[#loosed + 1] = { at = now, draw = drawn(fields[2], now, last), id = tonumber(fields[3]),
        perfect = fields[4] == "1", art = RUSTWRATH_SOULS.take_art(state) }
    trace("shot loosed along the aim: drawn %.2f", loosed[#loosed].draw)
end

-- ARROW <target guid> <head 0|1> [id]: an unguided arrow struck that unit, in the head or not.
-- Its own shot (the LOOSE of that id; with no id, the oldest still in the air) lands on it now,
-- as a SHOT's does on arrival (land_shot): the hit, a sneak attack from hiding, and out of
-- hiding. An arrow whose shot is not kept (refused for the pace, landed already, too old) lands
-- nothing. The client resolved the scenery; the shooter and the unit must be alive, the unit
-- within K.SHOT_RANGE_YARDS.
local function on_arrow(player, state, fields)
    local now = now_ms()
    local loosed = state.loosed or {}
    while loosed[1] and now - loosed[1].at > K.LOOSE_LIFE_MS do
        table.remove(loosed, 1)
    end
    local id = tonumber(fields[4])
    local at = id == nil and 1 or nil
    for i = 1, id and #loosed or 0 do
        if loosed[i].id == id then
            at = i
            break
        end
    end
    local arrow = at and table.remove(loosed, at)
    if not arrow then
        trace("arrow on %s refused: %s", tostring(fields[2]),
            id and string.format("shot %s is not in the air", tostring(fields[4])) or "no shot is in the air")
        return
    end
    if not player:IsAlive() then
        trace("arrow on %s refused: the shooter is dead", tostring(fields[2]))
        return
    end
    local unit = shot_target(player, fields[2], K.SHOT_RANGE_YARDS)
    if not unit then
        trace("arrow on %s found nothing: no living attackable unit within %d yd", tostring(fields[2]),
            K.SHOT_RANGE_YARDS)
        return
    end
    land_shot(player, state, { guid = unit:GetGUID(), key = fields[2], draw = arrow.draw,
        head = fields[3] == "1", perfect = arrow.perfect, art = arrow.art })
end

local function on_addon(event, sender, msg_type, prefix, msg, target)
    if prefix ~= K.PREFIX then
        return
    end
    -- Only a whisper to oneself is ours; anything else with the prefix is dropped.
    if msg_type ~= K.CHAT_MSG_WHISPER or not target or key(target:GetGUID()) ~= key(sender:GetGUID()) then
        return false
    end
    local fields = split(msg, "\t")
    local verb = fields[1]
    local k = key(sender:GetGUID())
    local state = souls[k]
    if verb == "HELLO" then
        send(sender, "HELLO\t" .. K.VERSION)
    elseif verb == "MODE" then
        if fields[2] == "1" then
            if not state then
                souls[k] = { guid = sender:GetGUID(), hits = 0 }
                -- The last state may have gone with a stance's speed still on (a teleport).
                RWSouls.recount_speed(sender)
                sender:AttackStop()
                trace("mode on for %s", k)
            end
            RWSouls.set_tuning(sender)
            send(sender, "MODE\t1")
            announce_peer(sender, souls[k])
            send_load(sender, souls[k], true)
            RUSTWRATH_SOULS.send_auras(sender, k)
        else
            leave(sender, k)
            send(sender, "MODE\t0")
            local W = weapon_skills()
            if W and type(W.on_er_fx) == "function" then
                pcall(W.on_er_fx, sender, false)
            end
        end
    elseif verb == "ERFX" then
        -- The client draws the Ashes' own Elden Ring effects (sent with every MODE 1): the
        -- weapon-skill script then casts none of its stand-in spells for this player.
        local W = weapon_skills()
        if W and type(W.on_er_fx) == "function" then
            pcall(W.on_er_fx, sender, fields[2] == "1")
        end
    elseif state and verb == "SPRINT" then
        state.sprint = fields[2] == "1" or nil
        -- A crouched sprint stays hidden (the noise and sight penalty is in work_suspicion).
        if state.sprint and not state.crouch then
            broke_cover(sender, state)
        end
        apply_speed(sender, state)
        announce_peer(sender, state)
    elseif state and verb == "ROLL" then
        local rate = tonumber(fields[2]) or 0
        local was = state.roll
        state.roll = rate > 0 and math.min(math.max(rate, ROLL_RATE_MIN), ROLL_RATE_MAX) or nil
        -- S02-04: a new roll is checked by the server, which spends the stamina and opens the
        -- i-frame window. Refused (no stamina), the speed-up is dropped too and the bar flashes.
        if state.roll and not was and RWSouls.start_roll(sender) == false then
            state.roll = nil
            send(sender, "REFUSED\tstamina")
        end
        if state.roll then
            broke_cover(sender, state)
        end
        apply_speed(sender, state)
    elseif state and verb == "CROUCH" then
        state.crouch = fields[2] == "1" or nil
        if not state.crouch then
            unhide(sender, state, false)
        end
        apply_speed(sender, state)
        set_creep(sender, state, state.crouch == true)
    elseif state and verb == "HIT" then
        on_hit(sender, state, fields)
    elseif state and verb == "CRIT" then
        on_critical(sender, state, fields[2], fields[3] == "back")
    elseif state and verb == "SHOT" then
        on_shot(sender, state, fields)
    elseif state and verb == "LOOSE" then
        on_loose(sender, state, fields)
    elseif state and verb == "ARROW" then
        on_arrow(sender, state, fields)
    elseif state and verb == "ART" then
        if within_hit_budget(state) then
            RUSTWRATH_SOULS.on_art(sender, state, fields)
        end
    elseif state and verb == "PICKUP" then
        on_pickup(sender, state, fields)
    elseif state and verb == "SWING" then
        RWSouls.on_action(sender, state, fields[2])
        on_swing(sender, fields)
    elseif state and verb == "VERDICT" then
        on_verdict(sender, fields)
    elseif state and (verb == "SKILL_START" or verb == "SKILL_HIT" or verb == "SKILL_FOLLOW") then
        -- Weapon skills live in rustwrath_weapon_skills.lua; without it the verbs do nothing.
        -- A SKILL_START spends the HIT budget (each answers with a reply, a trace and maybe a
        -- notification); over it, it is dropped with no reply.
        local W = weapon_skills()
        local handler = W and (verb == "SKILL_START" and W.on_start
            or verb == "SKILL_FOLLOW" and W.on_follow or W.on_hit)
        if verb ~= "SKILL_HIT" and not within_hit_budget(state) then
            handler = nil
        end
        if type(handler) == "function" then
            local ok, err = pcall(handler, sender, state, fields)
            if not ok then
                PrintInfo("[souls] " .. verb .. " failed: " .. tostring(err))
            end
        end
    end
    return false
end

-- Souls mode blocks the player's own auto-attack: their swings are the kit's.
local function on_attack_swing(event, packet, player)
    if player and souls[key(player:GetGUID())] then
        return false
    end
end

local function on_logout(event, player)
    local k = key(player:GetGUID())
    leave(player, k)
    RUSTWRATH_SOULS.mods[k] = nil
end

-- Whether a creature fighting `victim` should strike Souls-style: its victim is in Souls mode,
-- or a Souls player is on its threat list (a bot or pet tanking it then gets the area check).
local function wanted(creature, victim)
    if souls[key(victim:GetGUID())] then
        return true
    end
    for _, unit in ipairs(creature:GetThreatList() or {}) do
        if souls[key(unit:GetGUID())] then
            return true
        end
    end
    return false
end

-- Promoted creatures (rustwrath_souls_bosses.lua, docs/architecture/promoted-creatures.md) hook in
-- here: `RUSTWRATH_SOULS.boss[name](...)`, called in pcall. Without that script, or when a hook
-- fails, every call returns nil and the creature fights as before.
local function boss_call(name, ...)
    local hooks = RUSTWRATH_SOULS.boss
    local fn = hooks and hooks[name]
    if type(fn) ~= "function" then
        return nil
    end
    local ok, result = pcall(fn, ...)
    if not ok then
        trace("boss hook %s failed: %s", name, tostring(result))
        return nil
    end
    return result
end

local function strike_watchers(creature, strike)
    local out = {}
    for _, other in ipairs(creature:GetPlayersInRange(K.MANAGE_RANGE_YARDS) or {}) do
        if souls[key(other:GetGUID())] then
            out[#out + 1] = other
        end
    end
    return out
end

-- Authored entry policy: kobold workers/miners thrust; Harvest Golems slam.
-- Everything else sweeps. No model/family guesses or extra server data required.
K.STRIKE_KIND_BY_ENTRY = { [6] = "thrust", [257] = "thrust", [36] = "slam", [114] = "slam" }
K.STRIKE_SHAPES = {
    sweep = { half_cone = math.rad(90), extra_reach = 0, windup_scale = 1 },
    thrust = { half_cone = math.rad(20), extra_reach = 1, windup_scale = 1 },
    slam = { half_cone = math.pi, extra_reach = 0, windup_scale = 1.5 },
}

-- What one parry teaches: a perfect read barely anything, a flimsy early press the most.
local function parry_chance(age)
    if not age or age < 0 then
        return K.PARRY_CHANCE_WORST
    end
    for _, tier in ipairs(K.PARRY_TIERS) do
        if age <= tier.ms then
            return tier.chance
        end
    end
    return K.PARRY_CHANCE_WORST
end

-- One adaptation the creature learns from being parried: a weighted draw that never repeats the
-- previous one. Each variant arms the creature's next blows and clears when consumed.
local function pick_adaptation(m)
    local list, total = {}, 0
    for _, a in ipairs(K.ADAPTATIONS) do
        if a.name ~= m.last_variant then
            list[#list + 1] = a
            total = total + a.weight
        end
    end
    if total <= 0 then
        return "feint"
    end
    local roll = math.random() * total
    for _, a in ipairs(list) do
        roll = roll - a.weight
        if roll <= 0 then
            return a.name
        end
    end
    return list[#list].name
end

local function adapt(creature, ck, m, now)
    local name = pick_adaptation(m)
    m.last_variant = name
    -- A new lesson replaces whatever the creature had armed: one trick at a time.
    m.feint, m.flurry, m.guard_break, m.heavy_next, m.lunge_next = nil, nil, nil, nil, nil
    if name == "feint" then
        m.feint = true
    elseif name == "flurry" then
        m.flurry = 2
    elseif name == "enrage" then
        m.enrage_until = now + K.ENRAGE_MS
    elseif name == "guard_break" then
        m.guard_break = true
        m.enrage_until = now + 4000
    elseif name == "poise_guard" then
        m.stance = m.stance_max
        m.stance_guard_until = now + K.ENRAGE_MS
    elseif name == "swift" then
        m.swift_until = now + K.ENRAGE_MS
    elseif name == "heavy" then
        m.heavy_next = true
    elseif name == "ward" then
        m.riposte_guard_until = now + K.ENRAGE_MS
    elseif name == "lunge" then
        m.lunge_next = true
    elseif name == "mend" then
        local max_health = creature:GetMaxHealth()
        local healed = math.min(max_health,
            creature:GetHealth() + math.floor(max_health * 0.10))
        pcall(function() creature:SetHealth(healed) end)
    end
    for _, watcher in ipairs(strike_watchers(creature, m.strike)) do
        send(watcher, "ADAPT\t" .. ck .. "\t" .. name)
    end
    trace("adaptation %s for %s", name, ck)
end

local function start_strike(creature, ck, m, victim, now)
    -- AzerothCore keeps the attack time as a float (Unit::SetAttackTime); read as an integer it
    -- is the float's bits (2000.0 reads 1157234688), which put every next strike days away.
    local attack_ms = creature:GetFloatValue(K.UNIT_FIELD_BASEATTACKTIME) or 2000
    if not (attack_ms >= 500 and attack_ms <= 10000) then
        attack_ms = 2000
    end
    -- A swift creature's next blows come faster; a heavy one turns the next into a slam; a lunge
    -- stretches its reach. Each is consumed here, like a feint.
    if m.swift_until and now < m.swift_until then
        attack_ms = attack_ms * 0.8
    end
    local heavy = m.heavy_next and true or false
    m.heavy_next = nil
    local lunge = m.lunge_next and true or false
    m.lunge_next = nil
    -- A promoted creature's plan (its combo step or special move) when no learned variant is
    -- armed: { kind, windup_scale, reach, weight, special, gap_ms }.
    local plan = nil
    if not heavy and not lunge and not m.feint and not (m.flurry and m.flurry > 0) then
        plan = boss_call("plan", creature, m, victim, now)
        if type(plan) ~= "table" or not K.STRIKE_SHAPES[plan.kind or "sweep"] then
            plan = nil
        end
    end
    local kind = (plan and plan.kind) or (heavy and "slam")
        or (K.STRIKE_KIND_BY_ENTRY[creature:GetEntry()] or "sweep")
    local shape = K.STRIKE_SHAPES[kind]
    -- A feint shortens the windup and deals nothing; a flurry shortens the next two. Both are
    -- consumed here, so a learned variant arms exactly the blows it promises.
    local feint = m.feint and true or false
    m.feint = nil
    local guard_break = m.guard_break and true or false
    m.guard_break = nil
    local windup_scale = shape.windup_scale * ((plan and plan.windup_scale) or 1)
    if feint then
        windup_scale = windup_scale * 0.6
    end
    if m.flurry and m.flurry > 0 then
        m.flurry = m.flurry - 1
        windup_scale = windup_scale * 0.7
    end
    local windup = math.floor(math.max(K.WINDUP_MIN_MS, math.min(K.WINDUP_MAX_MS, attack_ms * K.WINDUP_SHARE)) * windup_scale)
    local id = next_strike_id
    next_strike_id = next_strike_id + 1
    -- The stock chase stops inside the melee range; a strike reaches as far as it may start, so a
    -- victim who stays put is hit and one who steps back out of it is missed. It does not stretch
    -- to where the victim stands.
    local reach = melee_reach(creature, victim) + K.START_SLACK_YARDS
    if lunge then
        reach = reach + 3
    end
    if plan and plan.reach then
        reach = reach + plan.reach
    end
    -- Decision 9: the creature stops and its facing locks for the windup. A root, not MoveIdle:
    -- MoveIdle leaves a running chase on top of the motion master, and the stock chase resumes
    -- by itself once the root is lifted.
    creature:SetRooted(true)
    creature:SetFacing(creature:GetAngle(victim))
    m.strike = {
        id = id,
        victim = victim:GetGUID(),
        victim_key = key(victim:GetGUID()),
        reach = reach,
        kind = kind,
        resolve_at = now + windup,
        verdict = nil,
        feint = feint,
        guard_break = guard_break,
        weight = plan and plan.weight or nil,
        special = plan and plan.special or nil,
    }
    -- A combo's next blow follows its gap after this windup; the tick starts it once this one has
    -- resolved.
    m.next_at = now + ((plan and plan.gap_ms and windup + plan.gap_ms) or math.max(attack_ms, windup + 400))
    trace("strike %d from %s on %s: windup %d ms, next in %d ms", id, ck, m.strike.victim_key, windup,
        m.next_at - now)
    for _, watcher in ipairs(strike_watchers(creature, m.strike)) do
        local mine = key(watcher:GetGUID()) == m.strike.victim_key and 1 or 0
        send(watcher, string.format("STRIKE\t%d\t%s\t%d\t%.2f\t%d\t%s", id, ck, windup, reach, mine, kind))
    end
    -- A promoted creature draws its special move's own telegraph (a shockwave's ring).
    boss_call("started", creature, m, victim, m.strike, windup)
end

-- The server's own judgement: inside reach and the frontal cone.
local function area_check(creature, victim, strike)
    local shape = K.STRIKE_SHAPES[strike.kind]
    if centre_distance(creature, victim) > strike.reach + shape.extra_reach then
        return "miss"
    end
    if angle_diff(creature:GetO(), creature:GetAngle(victim)) > shape.half_cone then
        return "miss"
    end
    return "hit"
end

local function resolve_strike(creature, ck, m, now)
    local strike = m.strike
    m.strike = nil
    local victim = creature:GetMap():GetWorldObject(strike.victim)
    local outcome = "miss"
    if victim and victim:IsAlive() then
        local is_souls = souls[strike.victim_key] ~= nil
        outcome = (is_souls and strike.verdict) or area_check(creature, victim, strike)
        if strike.feint then
            -- A feint spends the defender's window and deals nothing at all.
            outcome = "miss"
        elseif strike.guard_break and outcome == "parry" then
            -- An unparryable blow: a parry still takes it, as a guard takes chip damage.
            outcome = "guard"
        end
        -- The shape's weight, then an elite's strength and any enrage.
        local weight = K.KIND_DAMAGE[strike.kind] or 1
        if creature:IsElite() then
            weight = weight * K.ELITE_DAMAGE
        end
        if m.enrage_until and now < m.enrage_until then
            weight = weight * K.ENRAGE_DAMAGE
        end
        -- A promoted creature's tier and its move's own weight.
        weight = weight * (strike.weight or 1)
        -- Every Souls-mode blow, so a telegraphed strike that lands is worth fearing.
        weight = weight * K.SOULS_STRIKE_DAMAGE
        -- A Nightfall expedition's tier and curses (rustwrath_nightfall.lua), keyed map:instance.
        local nightfall = RUSTWRATH_NIGHTFALL
        if nightfall and nightfall.damage then
            weight = weight * (nightfall.damage[creature:GetMapId() .. ":" .. creature:GetInstanceId()] or 1)
        end
        -- The player's armour, on the same curve.
        local roll = defended(creature, victim, weapon_roll(creature) * weight)
        if outcome == "hit" then
            local dealt = math.max(1, math.floor(roll + 0.5))
            creature:DealDamage(victim, dealt, true)
            -- Every hit: a promoted creature's affixes answer plain blows too (the hook returns at
            -- once for a creature that is not promoted).
            boss_call("landed", creature, m, victim, strike, dealt)
        elseif outcome == "guard" then
            -- Sent even at zero, so the client's guard pays its stamina for the blow. The share
            -- that gets through shrinks with Stamina and armour; a shield stops far more than a
            -- weapon, and an unparryable blow is the creature's answer to a shield.
            local stamina = victim:GetStat(2) or 0
            local armour = victim:GetUInt32Value(K.UNIT_FIELD_RESISTANCES) or 0
            local taken
            if has_shield(victim) then
                taken = 0.55 * 120 / (120 + stamina) + 0.20 * 3000 / (3000 + armour)
                taken = math.max(0.10, math.min(0.60, taken))
            else
                taken = 0.80 * 120 / (120 + stamina)
                taken = math.max(0.35, math.min(0.80, taken))
            end
            if strike.guard_break then
                taken = math.max(taken, 0.40)
            end
            creature:DealDamage(victim, math.floor(roll * taken + 0.5), false)
        elseif outcome == "parry" then
            m.parried_until = now + K.RIPOSTE_MS
            m.parried_by = strike.victim_key
            -- The Parry Ash's parry: its riposte takes the Ash's stance multiplier.
            local Wsk = weapon_skills()
            local ok, ash = pcall(function() return Wsk and Wsk.ash_parry_stance(victim, now) or 1 end)
            m.parry_stance = ok and tonumber(ash) or 1
            m.next_at = now + K.PARRY_STAGGER_MS
            creature:PerformEmote(K.EMOTE_ONESHOT_WOUND)
            send(victim, string.format("PARRIED\t%s\t%d", ck, K.RIPOSTE_MS))
            -- A perfect read teaches almost nothing; a flimsy early press up to 10 %. Uncapped,
            -- and a triggered variant resets it.
            m.adapt_chance = (m.adapt_chance or 0) + parry_chance(strike.parry_age)
            if math.random() < m.adapt_chance then
                m.adapt_chance = 0
                adapt(creature, ck, m, now)
            end
        end
    end
    for _, watcher in ipairs(strike_watchers(creature, strike)) do
        send(watcher, "RESOLVE\t" .. strike.id .. "\t" .. outcome)
    end
    if victim and victim:IsAlive() and souls[strike.victim_key] then
        -- How a Souls player met the blow: hit, guard, parry (parry_age: ms into the window,
        -- 120 or less is a perfect read), dodge or miss.
        RUSTWRATH_SOULS.emit("defend", victim, creature, outcome, strike.parry_age)
    end
    trace("strike %d from %s resolved %s; next in %d ms", strike.id, ck, outcome, m.next_at - now)
    creature:SetRooted(false)
end

-- A hit reaction cannot chain-lock a creature: separate, per-creature cooldowns.
K.FLINCH_COOLDOWN_MS = 450
K.INTERRUPT_COOLDOWN_MS = 1800
react_to_hit = function(creature, m, cost, now)
    if m.strike and cost >= m.stance_max / 3 and now >= (m.can_interrupt_at or 0) then
        local strike = m.strike
        m.strike = nil
        m.can_interrupt_at = now + K.INTERRUPT_COOLDOWN_MS
        m.can_flinch_at = now + K.FLINCH_COOLDOWN_MS
        for _, watcher in ipairs(strike_watchers(creature, strike)) do
            send(watcher, "RESOLVE\t" .. strike.id .. "\tinterrupted")
        end
        creature:SetRooted(false)
        creature:PerformEmote(K.EMOTE_ONESHOT_WOUND_CRITICAL)
        trace("strike %d interrupted: %.1f stance damage", strike.id, cost)
    elseif now >= (m.can_flinch_at or 0) then
        m.can_flinch_at = now + K.FLINCH_COOLDOWN_MS
        creature:PerformEmote(K.EMOTE_ONESHOT_WOUND)
        trace("flinch %s: %.1f stance damage", key(creature:GetGUID()), cost)
    end
end

-- A broken stance: the strike in progress is cancelled, casts are interrupted, and the creature
-- stands stunned with its riposte window open until it recovers.
break_stance = function(creature, ck, m, now)
    if m.strike then
        for _, watcher in ipairs(strike_watchers(creature, m.strike)) do
            send(watcher, "RESOLVE\t" .. m.strike.id .. "\tbroken")
        end
        m.strike = nil
    end
    m.broken_until = now + K.STANCE_BREAK_MS
    m.parried_until = nil
    m.parried_by = nil
    m.next_at = now + K.STANCE_BREAK_MS + 400
    m.stance = 0
    for _, watcher in ipairs(strike_watchers(creature, nil)) do
        send(watcher, poise_text(creature, m))
    end
    m.stance = m.stance_max
    m.stance_refill_at = nil
    creature:InterruptSpell(1)  -- CURRENT_GENERIC_SPELL
    creature:InterruptSpell(2)  -- CURRENT_CHANNELED_SPELL
    creature:SetRooted(true)
    creature:EmoteState(K.EMOTE_STATE_STUN)
    trace("stance of %s broken", ck)
    for _, watcher in ipairs(strike_watchers(creature, nil)) do
        send(watcher, string.format("BROKEN\t%s\t%d", ck, K.STANCE_BREAK_MS))
    end
end

local function end_break(creature, m)
    m.broken_until = nil
    creature:EmoteState(K.EMOTE_STATE_NONE)
    creature:SetRooted(false)
end

K.CRITICAL_MULTIPLIER = 3 -- ESTIMATE: critical damage before armour.
on_critical = function(player, state, guid, back)
    local m = managed[guid]
    local now = now_ms()
    if back then
        if now < (state.next_backstab or 0) or not player:IsAlive() then return end
        for _, creature in ipairs(player:GetUnfriendlyUnitsInRange(K.HIT_REACH_YARDS) or {}) do
            if key(creature:GetGUID()) == guid and creature:GetObjectType() == "Creature"
                and creature:IsAlive() and creature:IsWithinDist(player, melee_reach(creature, player)) then
                local away = angle_diff(creature:GetO(), creature:GetAngle(player)) >= 3 * math.pi / 4
                local victim = creature:GetVictim()
                local fighting_player = victim and key(victim:GetGUID()) == key(player:GetGUID())
                if away and not fighting_player then
                    state.next_backstab = now + 1000
                    local damage = defended(player, creature, weapon_roll(player) * K.CRITICAL_MULTIPLIER)
                    -- The crit is its own bonus: never let the riposte multiply it again.
                    if m then
                        m.parried_until, m.parried_by = nil, nil
                    end
                    player:DealDamage(creature, math.max(1, math.floor(damage + 0.5)), true)
                    reward_rage(player, math.max(1, math.floor(damage + 0.5)), true)
                    unhide(player, state, true)
                    trace("backstab %s: %.1f damage", guid, damage)
                end
                return
            end
        end
        return
    end
    if not m or not m.broken_until or now >= m.broken_until then
        return
    end
    local creature = managed_creature(m)
    if not creature or not creature:IsAlive() or not player:IsAlive()
        or creature:GetMap() ~= player:GetMap() then
        return
    end
    if not creature:IsWithinDist(player, melee_reach(creature, player))
        or angle_diff(creature:GetO(), creature:GetAngle(player)) > math.pi / 4 then
        return
    end
    end_break(creature, m)
    for _, watcher in ipairs(strike_watchers(creature, nil)) do
        send(watcher, "BROKEN\t" .. guid .. "\t0")
    end
    local damage = defended(player, creature, weapon_roll(player) * K.CRITICAL_MULTIPLIER)
    -- The crit is its own bonus: never let the riposte multiply it again.
    m.parried_until, m.parried_by = nil, nil
    player:DealDamage(creature, math.max(1, math.floor(damage + 0.5)), true)
    reward_rage(player, math.max(1, math.floor(damage + 0.5)), true)
    trace("critical %s: %.1f damage", guid, damage)
end

-- A player dealing damage: while a riposte window is open, the parrier's next damage on that
-- creature is multiplied here. This is the one path an ability's own spell damage passes through,
-- so Heroic Strike, Cleave, Overpower and every proc are covered, not just the client's swing.
local function on_damage_dealt(event, player, target, damage)
    if not player or not target then
        return
    end
    -- A queued strike resolving inside `on_hit` deals nothing of its own: its bonus rides the swing
    -- (`queued_strike`), which also takes any riposte, so the window stays open for it.
    -- The strike spell landing: on_hit already took any riposte, so the number stays as sent.
    local delivering = RUSTWRATH_SOULS.strike_spell.delivering
    if delivering and delivering.key == key(target:GetGUID()) then
        if damage and damage > 0 then
            delivering.landed = true
        elseif delivering.damage and RUSTWRATH_SOULS.dummy_entries[target:GetEntry()] then
            -- A training dummy's AI zeroed the hit before this hook. The core writes this hook's
            -- return back into the hit, so hand the strike its number again, never its last point
            -- of health: the dummy shows the hit and the swing is not landed twice.
            delivering.landed = true
            local room = math.max(0, (target:GetHealth() or 1) - 1)
            return math.min(delivering.damage, room)
        end
        return
    end
    if not damage or damage <= 0 then
        return
    end
    local state = souls[key(player:GetGUID())]
    if state and state.strike then
        state.strike.hit[key(target:GetGUID())] = true
        return 0
    end
    -- A blood burst or a poison tick (rustwrath_weapon_skills.lua) is no blow: it leaves a
    -- riposte window open for the swing that takes it.
    if RUSTWRATH_SOULS.status_dealing then
        return
    end
    local m = managed[key(target:GetGUID())]
    if not m or not m.parried_until or now_ms() >= m.parried_until then
        return
    end
    if not m.parried_by or key(player:GetGUID()) ~= m.parried_by then
        return
    end
    m.parried_until = nil
    m.parried_by = nil
    -- A warded creature protects its opening: its riposte bonus is cut, not removed.
    local multiplier = K.RIPOSTE_MULTIPLIER
    if m.riposte_guard_until and now_ms() < m.riposte_guard_until then
        multiplier = 1.5
    end
    if m.broken_until and now_ms() < m.broken_until then
        multiplier = multiplier * K.BROKEN_MULTIPLIER
    end
    local boosted = math.max(1, math.floor(damage * multiplier + 0.5))
    trace("riposte on %s: %d -> %d", key(target:GetGUID()), damage, boosted)
    return boosted
end

-- Whether creature `entry` fights at range: a ranged weapon in its equipment, or a SmartAI spell
-- cast on a range event that begins at least 5 yd out. Read once an entry.
RUSTWRATH_SOULS.ranged_entries = RUSTWRATH_SOULS.ranged_entries or {}
local function ranged_entry(entry)
    local known = RUSTWRATH_SOULS.ranged_entries[entry]
    if known ~= nil then
        return known
    end
    local ranged = WorldDBQuery(string.format(
        "SELECT 1 FROM creature_equip_template WHERE CreatureID = %d AND ItemID3 > 0 LIMIT 1", entry)) ~= nil
    if not ranged then
        ranged = WorldDBQuery(string.format("SELECT 1 FROM smart_scripts WHERE entryorguid = %d AND "
            .. "source_type = 0 AND event_type = 9 AND action_type = 11 AND event_param5 >= 5 LIMIT 1",
            entry)) ~= nil
    end
    RUSTWRATH_SOULS.ranged_entries[entry] = ranged
    return ranged
end

-- A ranged creature in melee with `victim` hops back K.KITE_HOP_YARDS, away from it, when its
-- roll says so. Returns true when it hopped.
local function kite(creature, ck, m, victim, now)
    m.kite_at = now + K.KITE_RETRY_MS
    if math.random() >= K.KITE_CHANCE then
        return false
    end
    local away = creature:GetAngle(victim) + math.pi - creature:GetO()
    local x, y, z = creature:GetRelativePoint(K.KITE_HOP_YARDS, away)
    if not x then
        return false
    end
    -- Disengage's own leap goes back from wherever the creature faces; the jump after it
    -- replaces that leap with one straight away from the victim.
    pcall(function() creature:CastSpell(creature, K.KITE_SPELL, true) end)
    creature:MoveJump(x, y, z, K.KITE_SPEED_XY, K.KITE_SPEED_Z)
    m.kite_at = now + math.random(K.KITE_COOLDOWN_MIN_MS, K.KITE_COOLDOWN_MAX_MS)
    trace("%s hops back from %s", ck, key(victim:GetGUID()))
    return true
end

local function adopt(creature, now)
    local ck = key(creature:GetGUID())
    if managed[ck] then
        return
    end
    creature:SetFlag(K.UNIT_FIELD_FLAGS, K.UNIT_FLAG_PACIFIED)
    local stance = K.STANCE_BASE + K.STANCE_PER_LEVEL * creature:GetLevel()
    if creature:IsElite() then
        stance = stance * K.STANCE_ELITE_MULTIPLIER
    end
    managed[ck] = {
        guid = creature:GetGUID(),
        map = creature:GetMapId(),
        instance = creature:GetInstanceId(),
        next_at = now + 300,
        stance = stance,
        stance_max = stance,
    }
    -- A promoted creature raises its stance and keeps its moveset on the record.
    boss_call("adopt", creature, managed[ck])
    trace("adopted %s (entry %d, level %d, stance %d)", ck, creature:GetEntry(), creature:GetLevel(), stance)
end

-- The ridden mount's health. The core has none (a mount is a look and a speed on its rider), so it
-- is kept here: a share of the rider's most, worn by whatever the rider loses (seen each tick, so a
-- blow, a spell and a fall alike), back after a quiet while. Empty, the mount throws its rider, who
-- lies down for K.THROWN_MS. In the air and on a taxi it takes nothing: nobody is thrown out of the
-- sky. state.ride = { hp, max, seen (the rider's health last tick), hurt_at, sent, sent_at }.
-- ride.kept holds it past the mode: off and on again in a fight mends no mount.
RUSTWRATH_SOULS.ride = { kept = {} }

function RUSTWRATH_SOULS.ride.send(player, ride, now)
    local text = string.format("MOUNT\t%d\t%d", math.ceil(ride.hp), ride.max)
    if text ~= ride.sent then
        ride.sent, ride.sent_at = text, now
        send(player, text)
    end
end

function RUSTWRATH_SOULS.ride.throw(player)
    trace("the mount throws %s", key(player:GetGUID()))
    player:Dismount()
    local aura = player:AddAura(K.THROWN_SPELL, player)
    if aura then
        aura:SetDuration(K.THROWN_MS)
    else
        trace("no knockdown for the thrown: spell %d gave no aura", K.THROWN_SPELL)
    end
end

function RUSTWRATH_SOULS.ride.tick(player, state, now)
    local ride = state.ride
    local kept, k = RUSTWRATH_SOULS.ride.kept, key(player:GetGUID())
    local rides = player:IsMounted() and player:IsAlive() and not player:IsTaxi()
    if not rides then
        if ride then
            state.ride = nil
            send(player, "MOUNT\t0\t0")
        end
        kept[k] = nil
        return
    end
    local health = player:GetHealth() or 0
    if not ride then
        local max = math.max(1, math.floor((player:GetMaxHealth() or 1) * K.MOUNT_HEALTH_SHARE))
        ride = { hp = max, max = max, seen = health, hurt_at = 0 }
        local old = kept[k]
        if old and now - old.hurt_at < K.MOUNT_QUIET_MS + 1000 / K.MOUNT_RECOVERY then
            ride.hp, ride.hurt_at = math.min(old.hp, max), old.hurt_at
        end
        state.ride, kept[k] = ride, ride
    end
    local lost = ride.seen - health
    ride.seen = health
    if lost > 0 and not player:IsFlying() then
        ride.hp = math.max(0, ride.hp - lost)
        ride.hurt_at = now
        RUSTWRATH_SOULS.ride.send(player, ride, now)
        if ride.hp <= 0 then
            state.ride, kept[k] = nil, nil
            send(player, "MOUNT\t0\t0")
            RUSTWRATH_SOULS.ride.throw(player)
        end
        return
    end
    if ride.hp < ride.max and now - ride.hurt_at >= K.MOUNT_QUIET_MS then
        ride.hp = math.min(ride.max, ride.hp + ride.max * K.MOUNT_RECOVERY * K.TICK_MS / 1000)
    end
    if not ride.sent or ride.hp >= ride.max or now - ride.sent_at >= K.MOUNT_SEND_MS then
        RUSTWRATH_SOULS.ride.send(player, ride, now)
    end
end

local function tick()
    local now = now_ms()
    RUSTWRATH_SOULS.prune_mods(now)
    -- Adopt the creatures fighting Souls players.
    for k, state in pairs(souls) do
        local player = GetPlayerByGUID(state.guid)
        if not player or not player:IsInWorld() then
            souls[k] = nil
        else
            send_load(player, state, false)
            -- Souls swings are the client's; a stock attack (Charge sets one server-side)
            -- would auto-swing on its own.
            if player:GetVictim() then
                player:AttackStop()
            end
            keep_speed(player, state)
            RWSouls.keep_overload(player, state)
            stealth_tick(player, state, now)
            RWSouls.refresh_stamina(player)
            local ok, err = pcall(RUSTWRATH_SOULS.ride.tick, player, state, now)
            if not ok then
                trace("the mount's health failed: %s", tostring(err))
            end
        end
        if player and souls[k] and player:IsInCombat() then
            -- Hostile and neutral alike (0): a neutral creature fights back once struck.
            for _, creature in ipairs(player:GetCreaturesInRange(K.MANAGE_RANGE_YARDS, 0, 0, 1) or {}) do
                local victim = creature:IsInCombat() and creature:GetVictim()
                if victim and wanted(creature, victim) then
                    adopt(creature, now)
                end
            end
        end
    end
    -- Drive them: one telegraphed strike per attack time while in reach.
    for ck, m in pairs(managed) do
        local creature = managed_creature(m)
        if not creature then
            trace("lost %s: not found on map %d instance %d", ck, m.map, m.instance)
            managed[ck] = nil
        else
            local victim = creature:IsAlive() and creature:IsInCombat() and creature:GetVictim()
            if not victim or not wanted(creature, victim) then
                trace("released %s: alive %s, in combat %s, victim %s", ck, tostring(creature:IsAlive()),
                    tostring(creature:IsInCombat()), victim and key(victim:GetGUID()) or "none")
                release(creature, ck)
            else
                local reach = melee_reach(creature, victim)
                local distance = centre_distance(creature, victim)
                -- Out past its melee range (and not mid-strike or broken), its ranged abilities
                -- are let off the pacify (K.RANGED_FREE_YARDS).
                local far = not m.strike and not m.broken_until
                    and distance > reach + K.RANGED_FREE_YARDS
                if far ~= (m.ranged_free == true) then
                    if far then
                        creature:RemoveFlag(K.UNIT_FIELD_FLAGS, K.UNIT_FLAG_PACIFIED)
                    else
                        creature:SetFlag(K.UNIT_FIELD_FLAGS, K.UNIT_FLAG_PACIFIED)
                    end
                    m.ranged_free = far
                    trace("%s %s: %.1f yd from %s", far and "freed" or "pacified", ck, distance,
                        key(victim:GetGUID()))
                end
                if m.broken_until then
                    if now >= m.broken_until then
                        end_break(creature, m)
                    end
                elseif m.strike then
                    local strike = m.strike
                    local judged = strike.verdict ~= nil or souls[strike.victim_key] == nil
                    if (judged and now >= strike.resolve_at) or now >= strike.resolve_at + K.VERDICT_GRACE_MS then
                        resolve_strike(creature, ck, m, now)
                    end
                elseif now >= (m.kite_at or 0) and distance <= reach + K.START_SLACK_YARDS
                    and not creature:IsCasting() and ranged_entry(creature:GetEntry())
                    and kite(creature, ck, m, victim, now) then
                    -- Hopped: no strike from here; out of reach it is let off the pacify.
                    m.next_at = math.max(m.next_at, now + 1000)
                elseif now >= m.next_at and distance > reach + K.START_SLACK_YARDS
                    and not creature:IsCasting()
                    and boss_call("close", creature, ck, m, victim, distance, now) then
                    -- A promoted creature leapt or charged in: it strikes on landing (its plan
                    -- holds the follow-up), once the jump has had its time. The boss script
                    -- traces the move.
                elseif now >= m.next_at then
                    local casting = creature:IsCasting()
                    if not casting and distance <= reach + K.START_SLACK_YARDS then
                        start_strike(creature, ck, m, victim, now)
                    elseif not m.held_traced_at or now >= m.held_traced_at + K.TRACE_HELD_MS then
                        m.held_traced_at = now
                        trace("held %s: casting %s, %.1f yd from %s (reach %.1f)", ck, tostring(casting),
                            distance, key(victim:GetGUID()), reach)
                    end
                end
            end
        end
    end
end

-- A reload or shutdown forgets this script's state: hand everything back first.
local function on_close()
    for ck, m in pairs(managed) do
        release(managed_creature(m), ck)
    end
    for k, state in pairs(souls) do
        local player = GetPlayerByGUID(state.guid)
        if player then
            -- The alchemy modifiers are forgotten too: end the client's side of them.
            RUSTWRATH_SOULS.clear_auras(player, k)
            restore_stance(player, state)
        end
    end
    managed, souls, RUSTWRATH_SOULS.mods = {}, {}, {}
end

-- Alchemy's Quake on a creature fighting a Souls player: its strike windup is interrupted and it
-- takes `stance` stance damage (a hit at 100 % motion value takes STANCE_PER_MOTION), which can
-- break it. Returns false for a creature this script does not drive (the stock interrupt and stun
-- in the alchemy script still apply to it).
function RUSTWRATH_SOULS.stagger(unit, stance)
    if not unit or not unit:IsAlive() then
        return false
    end
    local ck = key(unit:GetGUID())
    local m = managed[ck]
    if not m then
        return false
    end
    local now = now_ms()
    if m.broken_until then
        return true
    end
    if m.strike then
        local strike = m.strike
        m.strike = nil
        for _, watcher in ipairs(strike_watchers(unit, strike)) do
            send(watcher, "RESOLVE\t" .. strike.id .. "\tinterrupted")
        end
        unit:SetRooted(false)
    end
    if m.stance_refill_at and now >= m.stance_refill_at then
        m.stance = m.stance_max
    end
    local cost = math.max(0, tonumber(stance) or 0)
    if m.stance_guard_until and now < m.stance_guard_until then
        cost = cost * 0.5
    end
    cost = cost * 100 / math.max(1, RUSTWRATH_SOULS.mod(ck, "poise") or 100)
    m.stance = m.stance - cost
    m.stance_refill_at = now + K.STANCE_REFILL_MS
    trace("quake on %s: %.1f stance damage", ck, cost)
    if m.stance <= 0 then
        break_stance(unit, ck, m, now)
    else
        for _, watcher in ipairs(strike_watchers(unit, nil)) do
            send(watcher, poise_text(unit, m))
        end
        unit:PerformEmote(K.EMOTE_ONESHOT_WOUND_CRITICAL)
    end
    return true
end

-- Weight: the unit cannot be knocked back (for the alchemy script's knockback).
function RUSTWRATH_SOULS.steady(unit)
    return unit ~= nil and RUSTWRATH_SOULS.mod(key(unit:GetGUID()), "steady") ~= nil
end

-- Whether the player plays in Souls mode.
function RUSTWRATH_SOULS.is_on(player)
    return player ~= nil and souls[key(player:GetGUID())] ~= nil
end

-- Hooks for other scripts (the T6/T7 enchants, rustwrath_enchant_souls.lua). Kept in the global
-- table so a reload of either file keeps the other's registrations by owner.
--   RUSTWRATH_SOULS.on(event, owner, fn)   one listener per event and owner (a reload replaces it)
--     "defend"  fn(player, creature, outcome, parry_age)  a creature's blow on a Souls player
--               resolved: "hit", "guard", "parry", "dodge" or "miss"
--     "break"   fn(player, creature)          the player's hit broke the creature's stance
--     "riposte" fn(player, creature, dealt)   the player landed a riposte
--   RUSTWRATH_SOULS.add_bonus(owner, fn)  fn(player, name) -> percent; summed by bonus(player, name)
--     for "stance_damage" and "riposte_damage"
-- Listeners run inside Souls' own handlers: a listener that deals damage must defer it.
RUSTWRATH_SOULS.listeners = RUSTWRATH_SOULS.listeners or {}
RUSTWRATH_SOULS.bonuses = RUSTWRATH_SOULS.bonuses or {}

function RUSTWRATH_SOULS.on(event, owner, fn)
    RUSTWRATH_SOULS.listeners[event] = RUSTWRATH_SOULS.listeners[event] or {}
    RUSTWRATH_SOULS.listeners[event][owner] = fn
end

function RUSTWRATH_SOULS.emit(event, ...)
    for owner, fn in pairs(RUSTWRATH_SOULS.listeners[event] or {}) do
        local ok, err = pcall(fn, ...)
        if not ok then
            trace("%s listener %s failed: %s", event, owner, tostring(err))
        end
    end
end

function RUSTWRATH_SOULS.add_bonus(owner, fn)
    RUSTWRATH_SOULS.bonuses[owner] = fn
end

function RUSTWRATH_SOULS.bonus(player, name)
    local total = 0
    for _, fn in pairs(RUSTWRATH_SOULS.bonuses) do
        local ok, pct = pcall(fn, player, name)
        if ok and type(pct) == "number" then
            total = total + pct
        end
    end
    return total
end

-- A unit's live modifier of `name` (see modify), or nil.
function RUSTWRATH_SOULS.mod_of(unit, name)
    return unit and RUSTWRATH_SOULS.mod(key(unit:GetGUID()), name) or nil
end

-- Whether a creature's stance is broken now (it stands stunned, open to a riposte).
function RUSTWRATH_SOULS.is_broken(unit)
    local m = unit and managed[key(unit:GetGUID())]
    return m ~= nil and m.broken_until ~= nil and now_ms() < m.broken_until
end

-- The players in Souls mode who are in the world, for scripts that scan around them (the
-- promoted creatures); cheaper than GetPlayersInWorld with the playerbots online.
function RUSTWRATH_SOULS.players()
    local out = {}
    for _, state in pairs(souls) do
        local player = GetPlayerByGUID(state.guid)
        if player and player:IsInWorld() then
            out[#out + 1] = player
        end
    end
    return out
end

RegisterServerEvent(K.ADDON_EVENT_ON_MESSAGE, on_addon)
RegisterServerEvent(K.ALE_EVENT_ON_LUA_STATE_CLOSE, on_close)
RegisterPlayerEvent(K.PLAYER_EVENT_ON_LOGOUT, on_logout)
RegisterPlayerEvent(K.PLAYER_EVENT_ON_DAMAGE, on_damage_dealt)
RegisterPacketEvent(K.CMSG_ATTACKSWING, K.PACKET_EVENT_ON_PACKET_RECEIVE, on_attack_swing)
CreateLuaEvent(tick, K.TICK_MS, 0)
CreateLuaEvent(RUSTWRATH_SOULS.strike_spell.ensure, 1000, 1)
