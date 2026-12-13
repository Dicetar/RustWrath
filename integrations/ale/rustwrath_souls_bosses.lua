--[[
RustWrath Souls: promoted creatures, the minibosses that grow out of ordinary creatures. ALE (Eluna)
Lua 5.2, live: no core rebuild, no restart, no client build.
Design: docs/architecture/promoted-creatures.md.

A hostile creature near a Souls player rolls once per life to step up: common -> rare -> elite ->
boss, each step rarer. A promoted creature is bigger and tougher, and fights with a moveset drawn
at random: special moves (leap, charge, shockwave, grab), combos of the three strike shapes, and,
for a boss, phases by health. A boss walks a loop around its spawn. Its corpse holds more money and
better items than its kind's (K.RICH), a boss also gives a piece of gear with extra enchants, and
catalysts and Enchanting Stones are a small chance.

The fighting itself is rustwrath_souls.lua's: this file only answers its hooks
(`RUSTWRATH_SOULS.boss`: adopt, plan, landed, close), so every blow is a normal telegraphed
strike and the client needs nothing new. Needs rustwrath_souls.lua in the same folder.
Optional: rustwrath_alchemy_data.lua (catalysts), rustwrath_random_enchants.lua (enchants) and an
S01-05 build (Item:AddAffix); without them that part of the loot is skipped.

Every change this file makes to a creature (scale, max health) is recorded and restored when the
creature dies, leaves, or this script reloads. Numbers are in K: tune them live.

Install: copy into the server's `run\lua_scripts` beside rustwrath_souls.lua.
]]

local K = {
    TRACE = true,
    SCAN_MS = 1000,
    -- Creatures this close to a Souls player are rolled; wide enough that a ranged class opening
    -- from max range meets the creature already promoted (it does not roll mid-fight).
    SCAN_YARDS = 200,
    -- Promotion chances for a normal creature, per life. A DB elite rolls only the boss step, at
    -- DB_ELITE_BOSS_FACTOR times the chance.
    CHANCE = { rare = 0.06, elite = 0.02, boss = 0.006 },
    DB_ELITE_BOSS_FACTOR = 3,
    -- A creature this many levels under the player is not worth promoting.
    LEVEL_GAP = 10,
    -- Unpromoted creatures are not rolled again for this long (one roll per life, roughly).
    ROLLED_KEEP_MS = 30 * 60 * 1000,
    -- Damage was trimmed 2026-12-10 when Souls strikes grew 20 % (rustwrath_souls.lua): a Tyrant's
    -- blow stays near its old weight instead of compounding with phases, enrage and specials.
    TIERS = {
        rare = { rank = 1, label = "Hardened", scale = 1.15, health = 1.5, stance = 1.5, damage = 1.05,
            windup = 1.0, moves = 1, combos = 0 },
        elite = { rank = 2, label = "Dread", scale = 1.3, health = 2.5, stance = 2.0, damage = 1.15,
            windup = 0.95, moves = 2, combos = 1 },
        boss = { rank = 3, label = "Tyrant", scale = 1.5, health = 4.0, stance = 3.0, damage = 1.3,
            windup = 0.9, moves = 3, combos = 2 },
        -- An elite's or boss's escort: never rolled, only recruited.
        minion = { rank = 0, label = "Escort", scale = 1.1, health = 1.5, stance = 1.25, damage = 1.0,
            windup = 1.0, moves = 0, combos = 0 },
    },
    -- Escort packs: a promoted elite or boss recruits neighbours of its own kind and faction.
    ESCORTS = { elite = 2, boss = 3 },
    ESCORT_YARDS = 15,
    FOLLOW_YARDS = 3.5,
    -- Out of a fight an escort that lost its leader (an evade took it home) follows again.
    FOLLOW_LOST_YARDS = 9,
    FOLLOW_RENEW_MS = 3000,
    -- The leader dies: escorts flee for SCATTER_MS and fight on weaker. All escorts die: it enrages.
    SCATTER_MS = 4000,
    SCATTER_DAMAGE = 0.8,
    PACK_ENRAGE = { windup = 0.85, damage = 1.15, text = "%s is enraged by the loss of its pack!" },
    -- Elemental affixes: elites roll one, bosses one or two. Damage is a share of the player's max
    -- health; schools: 2 fire, 3 nature.
    AFFIX_ORDER = { "burning", "frozen", "storm", "vampiric", "warded" },
    AFFIX_COUNT = { elite = { 1, 1 }, boss = { 1, 2 } },
    -- How the Tyrant's announcement reads each affix ("A hulking storm-wreathed Young Wolf ...").
    AFFIX_WORD = { burning = "burning", frozen = "frost-rimed", storm = "storm-wreathed",
        vampiric = "blood-drinking", warded = "rune-warded" },
    -- The promotion announcement per tier: "A dread burning Young Wolf stalks to the north." In the
    -- tier mark's colour; escorts have none.
    ANNOUNCE = {
        rare = { word = "hardened", verb = "lurks", colour = "C8C8C8" },
        elite = { word = "dread", verb = "stalks", colour = "A335EE" },
        boss = { word = "hulking", verb = "prowls", colour = "FF8000" },
    },
    AFFIXES = {
        burning = { colour = "FF6020", every_min_ms = 4000, every_max_ms = 6000, radius = 3, ms = 8000,
            max = 3, pct = 0.03, school = 2 },
        -- 6136 "Chilled": stock slow (aura 33) with melee haste down, 5 s; cut to slow_ms.
        frozen = { colour = "80E0FF", slow_spell = 6136, slow_ms = 3000, radius = 8, fuse_ms = 1200,
            root_ms = 2000 },
        storm = { colour = "FFF060", every_min_ms = 9000, every_max_ms = 12000, targets = 2, yards = 20,
            radius = 2.5, fuse_ms = 1500, pct = 0.08, school = 3 },
        vampiric = { colour = "C00020", share = 0.25 },
        -- Once, at `below` % health: absorbs up to `shield` of its max health for up to `ms`.
        warded = { colour = "4080FF", below = 50, ms = 12000, shield = 0.15 },
    },
    -- Looks (RUSTWRATH_SFX), resent every MARK_EVERY_MS with a MARK_LIFE_S life so late arrivals
    -- see them and they fade by themselves if the script stops.
    TIER_COLOUR = { rare = "C8C8C8", elite = "A335EE", boss = "FF8000", minion = "808080" },
    DANGER_COLOUR = "FF2020",
    MARK_EVERY_MS = 4000,
    MARK_LIFE_S = 5,
    AFFIX_RING_YARDS = 1.6,
    AFFIX_RING_STEP = 0.6,
    LEAP_RING_YARDS = 3,
    -- Special moves, one at most from each category. Cooldowns are per creature.
    MOVES = {
        leap = { category = "closer", min_yards = 7, max_yards = 25, speed_xy = 20, speed_z = 9,
            follow = { kind = "slam", windup_scale = 0.75, weight = 1.1 } },
        charge = { category = "closer", min_yards = 5, max_yards = 18, speed_xy = 28, speed_z = 1.5,
            follow = { kind = "thrust", windup_scale = 0.8, weight = 1.2, reach = 2 } },
        shockwave = { category = "area", kind = "slam", reach = 4, windup_scale = 1.3, weight = 1.2 },
        -- The grab also stuns for GRAB_HOLD_MS: its blow need not be a double one as well.
        grab = { category = "hold", kind = "thrust", windup_scale = 1.1, weight = 1.7 },
    },
    MOVE_ORDER = { "leap", "charge", "shockwave", "grab" },
    SPECIAL_CHANCE = 0.25,
    SPECIAL_COOLDOWN_MIN_MS = 6000,
    SPECIAL_COOLDOWN_MAX_MS = 10000,
    CLOSE_COOLDOWN_MIN_MS = 8000,
    CLOSE_COOLDOWN_MAX_MS = 12000,
    CLOSE_RETRY_MS = 1500,
    -- A leap or charge is a straight jump: not up or down a bigger height difference than this
    -- (a cliff, a ledge), and never out of a root.
    CLOSE_MAX_RISE_YARDS = { leap = 8, charge = 3 },
    -- A closer's follow-up must start this soon after landing, or it is dropped.
    FOLLOW_KEEP_MS = 2500,
    -- A grab that lands stuns and is lifted after GRAB_HOLD_MS. 56 "Stun" is a plain 3 s stun aura
    -- (Spell.dbc: apply aura 12, mod stun). Not 5530: in 3.3.5 that is Mace Specialization, an
    -- energize proc with no aura, so the grab never held anyone.
    GRAB_STUN_SPELL = 56,
    -- The frost ring's root: stock 27868 "Freeze" (aura 26, no break on damage).
    ROOT_SPELL = 27868,
    GRAB_HOLD_MS = 1500,
    COMBO_CHANCE = 0.35,
    COMBOS = {
        { "sweep", "sweep" },
        { "sweep", "thrust" },
        { "thrust", "thrust", "sweep" },
        { "sweep", "sweep", "slam" },
        { "thrust", "sweep", "thrust" },
        { "sweep", "thrust", "sweep", "slam" },
    },
    COMBO_GAP_MIN_MS = 250,
    COMBO_GAP_MAX_MS = 500,
    -- Boss phases by health percent.
    PHASES = {
        { below = 60, windup = 0.85, damage = 1.0, combo = true, text = "%s roars, its fury rising!" },
        { below = 30, windup = 0.88, damage = 1.15, combo = false, text = "%s is driven to a frenzy!" },
    },
    EMOTE_ONESHOT_ROAR = 15,
    -- Roaming: a boss walks a loop of ROUTE_POINTS points ROUTE_YARDS around its home (spawn) point.
    -- The loop is laid out the first time it stands within ROUTE_HOME_YARDS of home out of combat,
    -- so one promoted mid-chase does not loop around wherever the chase left it. After a fight it
    -- walks home first (the core's evade) and resumes ROUTE_RESUME_MS after getting there.
    ROUTE_POINTS = 4,
    ROUTE_YARDS = 25,
    ROUTE_HOME_YARDS = 8,
    ROUTE_ARRIVE_YARDS = 3,
    ROUTE_LEG_MS = 40000,
    ROUTE_RESUME_MS = 4000,
    ROUTE_MOVE_ID = 857700,
    -- The rolled and spoils tables are pruned this often, not every scan.
    PRUNE_MS = 30000,
    -- Loot.
    LOOT_KEEP_MS = 10 * 60 * 1000,
    -- Owner's rule (2026-12-12): no stone or catalyst drops from a kill more than 10 % of the time,
    -- charms included. The charms' catalyst_find (up to +100 %) rolls these odds a second time, so
    -- a tier's sum stays at 0.05 or below.
    CATALYST = { -- per tier: { chance of a rare catalyst, chance of a legendary one }
        rare = { 0.03, 0 },
        elite = { 0.04, 0 },
        boss = { 0.04, 0.01 },
    },
    -- Enchanting Stones (910015, mod-wm-bridge's upgrade: +N costs N) given to the killer: how many
    -- per tier, and the chance of getting them.
    ENCHANTING_STONE = 910015,
    STONES = { elite = 1, boss = 3 },
    STONE_CHANCE = 0.10,
    -- What the corpse holds on top of the creature's own loot, per tier.
    --   money    this many times the creature's own gold, taken as at least MONEY_FLOOR x level^2 +
    --            MONEY_PER_LEVEL x level copper (beasts carry none) and at most MONEY_CAP x level^2
    --   quality  the chance of a green, a blue and an epic item is this many times the creature's
    --            own (at most one extra of each, at most 100 %)
    RICH = {
        rare = { money = 5, quality = 5 },
        elite = { money = 10, quality = 10 },
        boss = { money = 20, quality = 20 },
    },
    MONEY_FLOOR = 0.5,
    MONEY_PER_LEVEL = 5,
    MONEY_CAP = 2,
    -- A creature whose own loot has less green or blue gear than this counts as having this chance
    -- of it, about what an ordinary creature has; what its loot lacks is drawn by its level.
    QUALITY_FLOOR = { [2] = 0.02, [3] = 0.002, [4] = 0 },
    -- Only bags, weapons, armour and recipes: never stones, catalysts, reagents or quest items.
    QUALITY_CLASSES = "1, 2, 4, 9",
    -- And this chance of one random green or blue item of the creature's level, blue this often.
    GEAR_CHANCE = 0.20,
    GEAR_BLUE = 0.25,
    -- Trade goods, consumables, reagents and the like looted from a promoted corpse may come twice.
    DOUBLE_CHANCE = { rare = 0, elite = 0.3, boss = 0.6 },
    DOUBLE_CLASSES = { [0] = true, [5] = true, [7] = true, [15] = true },
    -- RustWrath's own items (stones, catalysts, potions, charms) start here; they never double.
    CUSTOM_ITEMS_FROM = 800000,
    -- Weapons and armour looted from a promoted corpse gain one extra enchant at the item's quality
    -- plus the tier's rank; a boss's own gear gets GEAR_AFFIXES of them.
    GEAR_AFFIXES = 2,
    -- Events.
    PLAYER_EVENT_ON_KILL_CREATURE = 7,
    -- A pet's or totem's killing blow fires this one instead (owner, killed), not 7.
    PLAYER_EVENT_ON_PET_KILL = 58,
    PLAYER_EVENT_ON_LOOT_ITEM = 32,
    ALE_EVENT_ON_LUA_STATE_CLOSE = 16,
    MAIL_STATIONERY_DEFAULT = 41,
    -- Never promoted.
    SKIP_TYPES = { [8] = true, [11] = true, [12] = true }, -- critter, totem, non-combat pet
    UNIT_DYNAMIC_FLAGS = 0x4F,
    UNIT_DYNFLAG_LOOTABLE = 0x1,
    UNIT_FLAG_NOT_ATTACKABLE = 0x00000002 + 0x00000100 + 0x02000000, -- non-attackable, immune to PC, not selectable
}

local promoted = {} -- ck -> record
local rolled = {}   -- ck -> time of an unpromoted roll
local spoils = {}   -- ck of a promoted corpse -> { tier, until }
local H = {}

local function key(guid)
    return tostring(guid)
end

local function now_ms()
    return GetCurrTime()
end

local function trace(...)
    if K.TRACE then
        PrintInfo("[souls bosses] " .. string.format(...))
    end
end

local function souls_on(player)
    local S = RUSTWRATH_SOULS
    return S and type(S.is_on) == "function" and S.is_on(player)
end

local function creature_of(p)
    local map = GetMapById(p.map, p.instance)
    return map and map:GetWorldObject(p.guid)
end

local function later(player, fn, ms)
    local guid = player:GetGUID()
    CreateLuaEvent(function()
        local p = GetPlayerByGUID(guid)
        if p then
            fn(p)
        end
    end, ms or 1, 1)
end

local function give(player, entry, count)
    local before = player:GetItemCount(entry, true)
    local item = player:AddItem(entry, count)
    local got = player:GetItemCount(entry, true) - before
    if got < count then
        SendMail("Spoils", "Your bags were full, so the rest came by mail.", player:GetGUIDLow(), 0,
            K.MAIL_STATIONERY_DEFAULT, 0, 0, 0, entry, count - got)
    end
    return item
end

local function souls_players_near(creature)
    local out = {}
    for _, player in ipairs(creature:GetPlayersInRange(K.SCAN_YARDS) or {}) do
        if souls_on(player) then
            out[#out + 1] = player
        end
    end
    return out
end

local function tell_near(creature, text)
    for _, player in ipairs(souls_players_near(creature)) do
        player:SendBroadcastMessage(text)
    end
end

-- Compass word for where the creature stands as seen from the player: "to the northeast", or
-- "nearby" within a few yards. World +x is north and +y is west.
local COMPASS = { "north", "northwest", "west", "southwest", "south", "southeast", "east", "northeast" }
local atan2 = math.atan2 or math.atan
local function direction_from(player, creature)
    local dx, dy = creature:GetX() - player:GetX(), creature:GetY() - player:GetY()
    if dx * dx + dy * dy < 25 then
        return "nearby"
    end
    local sector = math.floor((atan2(dy, dx) + math.pi / 8) / (math.pi / 4)) % 8
    return "to the " .. COMPASS[sector + 1]
end

-- tell_near with "%s" in the text filled per player with the creature's direction.
local function tell_near_from(creature, text)
    for _, player in ipairs(souls_players_near(creature)) do
        player:SendBroadcastMessage(string.format(text, direction_from(player, creature)))
    end
end

-- The players in Souls mode. The souls script keeps that list; GetPlayersInWorld would hand over
-- every playerbot (about 1500) each second only to drop them.
local function souls_players()
    local S = RUSTWRATH_SOULS
    if S and type(S.players) == "function" then
        return S.players()
    end
    local out = {}
    for _, player in ipairs(GetPlayersInWorld() or {}) do
        if souls_on(player) then
            out[#out + 1] = player
        end
    end
    return out
end

local function count(set)
    local n = 0
    for _ in pairs(set or {}) do
        n = n + 1
    end
    return n
end

local function dist(unit, x, y, z)
    local dx, dy, dz = unit:GetX() - x, unit:GetY() - y, unit:GetZ() - z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- Bumped when the Lua state closes: a timer from before the reload finds it changed and does nothing.
local generation = 0

-- Looks -----------------------------------------------------------------------------------------

local function look_id(ck, name)
    return "pc:" .. ck .. ":" .. name
end

-- RUSTWRATH_SFX[fn](id, ...), remembered in p.looks so the creature's looks can be cleared together.
local function draw(p, ck, name, fn, ...)
    local S = RUSTWRATH_SFX
    if not S or type(S[fn]) ~= "function" then
        return
    end
    local id = look_id(ck, name)
    p.looks = p.looks or {}
    p.looks[id] = true
    pcall(S[fn], id, ...)
end

local function undraw(p, ck, name, about)
    local S = RUSTWRATH_SFX
    local id = look_id(ck, name)
    if p.looks then
        p.looks[id] = nil
    end
    if S and type(S.off) == "function" and about then
        pcall(S.off, id, about)
    end
end

-- Every look still standing. Without the creature to show it about, they fade on their own lives.
local function clear_looks(p, creature)
    local S = RUSTWRATH_SFX
    if S and type(S.off) == "function" and creature then
        for id in pairs(p.looks or {}) do
            pcall(S.off, id, creature)
        end
    end
    p.looks = nil
end

-- An aura on a player for `ms`, ended by the server itself: its own duration runs out through a
-- kill, a teleport, a relog or a reload of this script. Never a state undone by a Lua timer, which
-- can be missed (a root lifted by one held a player until relog, 2026-12-11).
local function afflict(source, player, spell, ms)
    local aura = source:AddAura(spell, player)
    if aura then
        aura:SetDuration(ms)
    end
    return aura
end

-- Held by a frost ring. A second ring while rooted starts the hold afresh.
local function root(player, ms, colour)
    if not afflict(player, player, K.ROOT_SPELL, ms) then
        return
    end
    local S = RUSTWRATH_SFX
    if S and type(S.mark) == "function" then
        pcall(S.mark, "pc:root:" .. key(player:GetGUID()), player, colour, ms / 1000)
    end
end

-- Moveset ---------------------------------------------------------------------------------------

local function shuffled(list)
    local out = {}
    for i, v in ipairs(list) do
        out[i] = v
    end
    for i = #out, 2, -1 do
        local j = math.random(1, i)
        out[i], out[j] = out[j], out[i]
    end
    return out
end

-- `count` special moves, at most one from each category.
local function draw_moves(count)
    local moves, taken = {}, {}
    for _, name in ipairs(shuffled(K.MOVE_ORDER)) do
        if #moves >= count then
            break
        end
        local category = K.MOVES[name].category
        if not taken[category] then
            taken[category] = true
            moves[#moves + 1] = name
        end
    end
    return moves
end

-- One combo with its own gaps, so a creature's combo keeps its rhythm.
local function draw_combo(owned)
    local pool = {}
    for i, combo in ipairs(K.COMBOS) do
        if not owned[i] then
            pool[#pool + 1] = i
        end
    end
    if #pool == 0 then
        return nil
    end
    local index = pool[math.random(1, #pool)]
    owned[index] = true
    local steps = {}
    for i, kind in ipairs(K.COMBOS[index]) do
        steps[i] = { kind = kind, gap = math.random(K.COMBO_GAP_MIN_MS, K.COMBO_GAP_MAX_MS) }
    end
    return steps
end

local function has_move(p, name)
    for _, move in ipairs(p.moves) do
        if move == name then
            return true
        end
    end
    return false
end

local function has_affix(p, name)
    for _, affix in ipairs(p.affixes or {}) do
        if affix == name then
            return true
        end
    end
    return false
end

local function roll_affixes(tier_name)
    local range = K.AFFIX_COUNT[tier_name]
    local out = {}
    if not range then
        return out
    end
    local n = math.random(range[1], range[2])
    for i, name in ipairs(shuffled(K.AFFIX_ORDER)) do
        if i > n then
            break
        end
        out[i] = name
    end
    return out
end

-- Promotion -------------------------------------------------------------------------------------

-- `player` nil: no level check (an escort, judged by its leader).
local function eligible(creature, player)
    if not creature:IsAlive() or creature:GetOwner() then
        return false
    end
    -- Not mid-fight: promotion grows the body and fills the larger health pool, which would heal
    -- a creature someone is already fighting. It rolls once the fight is over (it is not marked
    -- rolled here).
    if creature:IsInCombat() then
        return false
    end
    if K.SKIP_TYPES[creature:GetCreatureType() or 0] then
        return false
    end
    if (creature:GetNPCFlags() or 0) ~= 0 then
        return false
    end
    if creature:IsDungeonBoss() or creature:IsWorldBoss() or (creature:GetRank() or 0) == 3 then
        return false
    end
    if bit32.band(creature:GetUnitFlags() or 0, K.UNIT_FLAG_NOT_ATTACKABLE) ~= 0 then
        return false
    end
    return not player or creature:GetLevel() + K.LEVEL_GAP >= player:GetLevel()
end

-- A Nightfall expedition's rules for the instance the creature stands in, or nil
-- (rustwrath_nightfall.lua: { chance = { rare, elite, boss }, min_affixes, extra_affixes, health_mult }).
local function run_rules(creature)
    local N = RUSTWRATH_NIGHTFALL
    local rules = N and N.rules
    return rules and rules[creature:GetMapId() .. ":" .. creature:GetInstanceId()] or nil
end

-- The creature's own max health: an expedition may have scaled it already (its base, or nil).
local function run_base_health(ck)
    local N = RUSTWRATH_NIGHTFALL
    return N and N.base_health and N.base_health[ck] or nil
end

local function roll_tier(creature)
    local r = math.random()
    local rules = run_rules(creature)
    local chance = rules and rules.chance or K.CHANCE
    local rank = creature:GetRank() or 0
    -- In an expedition every creature rolls every step: dungeon trash is mostly DB elite.
    if not rules and (rank == 1 or rank == 2) then
        return r < chance.boss * K.DB_ELITE_BOSS_FACTOR and "boss" or nil
    end
    if r < chance.boss then
        return "boss"
    elseif r < chance.boss + chance.elite then
        return "elite"
    elseif r < chance.boss + chance.elite + chance.rare then
        return "rare"
    end
    return nil
end

-- The loop around where the creature stands (its home: roam only lays it out there). The points
-- come from the core's close-point search, so they sit on the ground and clear of walls.
local function make_route(creature)
    local route = {}
    for i = 1, K.ROUTE_POINTS do
        local angle = (i - 1) * 2 * math.pi / K.ROUTE_POINTS
        local x, y, z = creature:GetRelativePoint(K.ROUTE_YARDS, angle)
        if x then
            route[#route + 1] = { x = x, y = y, z = z }
        end
    end
    return #route >= 2 and route or nil
end

-- An escort walks at its own place around the leader.
local function follow(creature, leader, slot, size)
    pcall(creature.MoveFollow, creature, leader, K.FOLLOW_YARDS,
        2 * math.pi * (slot + 0.5) / math.max(1, size))
end

local promote

-- Recruit the leader's escort: the ones it kept (a re-promotion), then neighbours of its own
-- creature type and faction, unpromoted and eligible, up to the tier's count.
local function recruit(leader, ck, p, now, kept)
    p.minions = {}
    local cap = K.ESCORTS[p.tier] or 0
    for mk in pairs(kept or {}) do
        local mp = promoted[mk]
        if mp and count(p.minions) < cap then
            mp.leader = ck
            p.minions[mk] = true
        elseif mp and mp.leader == ck then
            mp.leader = nil -- more than the new tier leads: it goes its own way
        end
    end
    local want = cap - count(p.minions)
    local kind, faction = leader:GetCreatureType(), leader:GetFaction()
    for _, other in ipairs(leader:GetCreaturesInRange(K.ESCORT_YARDS) or {}) do
        if want <= 0 then
            break
        end
        local mk = key(other:GetGUID())
        if mk ~= ck and not promoted[mk] and other:GetCreatureType() == kind and other:GetFaction() == faction
            and eligible(other) then
            promote(other, "minion", now, { leader = ck })
            p.minions[mk] = true
            want = want - 1
        end
    end
    p.pack_size = count(p.minions)
    local slot = 0
    for mk in pairs(p.minions) do
        local mp = promoted[mk]
        local escort = creature_of(mp)
        mp.slot = slot
        if escort then
            follow(escort, leader, slot, p.pack_size)
        end
        slot = slot + 1
    end
    if p.pack_size > 0 then
        trace("%s leads %d escorts", ck, p.pack_size)
    end
end

function promote(creature, tier_name, now, opts)
    opts = opts or {}
    local tier = K.TIERS[tier_name]
    local ck = key(creature:GetGUID())
    local p = {
        guid = creature:GetGUID(),
        map = creature:GetMapId(),
        instance = creature:GetInstanceId(),
        tier = tier_name,
        name = creature:GetName(),
        scale0 = creature:GetScale(),
        max0 = run_base_health(ck) or creature:GetMaxHealth(),
        windup = tier.windup,
        damage = tier.damage,
        moves = draw_moves(tier.moves),
        combos = {},
        owned = {},
        cooldown = {},
        phase = 0,
    }
    for _ = 1, tier.combos do
        local combo = draw_combo(p.owned)
        if combo then
            p.combos[#p.combos + 1] = combo
        end
    end
    p.scale = p.scale0 * tier.scale
    creature:SetScale(p.scale)
    local rules = run_rules(creature)
    p.health_mult = tier.health * (opts.health_mult or (rules and rules.health_mult) or 1)
    local max = math.floor(p.max0 * p.health_mult)
    p.max = max
    creature:SetMaxHealth(max)
    creature:SetHealth(max)
    p.affixes = opts.affixes or roll_affixes(tier_name)
    if rules and not opts.affixes and tier_name ~= "minion" then
        -- An expedition's floor and its curse's extra affixes, never one twice.
        local want = math.min(#K.AFFIX_ORDER, math.max(#p.affixes, rules.min_affixes or 0) + (rules.extra_affixes or 0))
        for _, name in ipairs(shuffled(K.AFFIX_ORDER)) do
            if #p.affixes >= want then
                break
            end
            if not has_affix(p, name) then
                p.affixes[#p.affixes + 1] = name
            end
        end
    end
    p.leader = opts.leader
    if tier_name == "boss" then
        -- Only in the open world: in a dungeon its loop would drag it through the next packs.
        p.roams = not opts.no_roam and (creature:GetInstanceId() or 0) == 0
        p.leg = 1
        p.leg_at = 0
    end
    -- Told to Souls players near, with the way to it. Escorts never; in a dungeon (a Nightfall run
    -- promotes whole packs) only a Tyrant.
    local say = K.ANNOUNCE[tier_name]
    if say and (tier_name == "boss" or (creature:GetInstanceId() or 0) == 0) then
        local word = p.affixes[1] and (K.AFFIX_WORD[p.affixes[1]] or p.affixes[1])
        local adjective = word and (word .. " ") or ""
        local line = string.format("|cff%sA %s %s%s %s ", say.colour, say.word, adjective, p.name, say.verb)
        tell_near_from(creature, line:gsub("%%", "%%%%") .. "%s.|r")
    end
    promoted[ck] = p
    trace("promoted %s (%s, entry %d) to %s: moves %s, %d combos, affixes %s", ck, p.name, creature:GetEntry(),
        tier_name, table.concat(p.moves, ","), #p.combos, table.concat(p.affixes, ","))
    if K.ESCORTS[tier_name] and not opts.no_escort then
        recruit(creature, ck, p, now, opts.minions)
    else
        -- A re-promotion to a tier that leads no pack lets the old escort go its own way.
        for mk in pairs(opts.minions or {}) do
            local mp = promoted[mk]
            if mp and mp.leader == ck then
                mp.leader = nil
            end
        end
    end
    return p
end

local function restore(creature, p)
    if creature then
        pcall(function()
            creature:SetScale(p.scale0)
            if creature:IsAlive() then
                local health = math.min(creature:GetHealth(), p.max0)
                creature:SetMaxHealth(p.max0)
                creature:SetHealth(math.max(1, health))
            else
                creature:SetMaxHealth(p.max0)
            end
        end)
    end
end

-- A record from before health_mult was stored (a live reload keeps old records) derives it.
local function repool(creature, ck, p)
    local pool = creature:GetMaxHealth()
    if not pool or pool <= 0 then
        return
    end
    local mult = p.health_mult or (p.max0 > 0 and p.max / p.max0) or K.TIERS[p.tier].health
    local share = math.max(0, math.min(1, (creature:GetHealth() or pool) / pool))
    p.health_mult = mult
    p.max0 = pool
    p.max = math.floor(pool * mult)
    creature:SetMaxHealth(p.max)
    creature:SetHealth(math.max(1, math.floor(p.max * share + 0.5)))
    trace("%s re-pooled to %d: health %d", ck, pool, p.max)
end

local function enrage(leader, lck, lp)
    lp.enraged = true
    lp.windup = lp.windup * K.PACK_ENRAGE.windup
    lp.damage = lp.damage * K.PACK_ENRAGE.damage
    leader:PerformEmote(K.EMOTE_ONESHOT_ROAR)
    draw(lp, lck, "enrage", "burst", leader, K.TIER_COLOUR[lp.tier], 0.8, 16)
    tell_near(leader, "|cffff4040" .. string.format(K.PACK_ENRAGE.text, lp.name) .. "|r")
    trace("%s enraged: its pack is dead", lck)
end

-- The pack ties of a record that is going away. `died`: the leader's escorts scatter, and the last
-- escort to die enrages its leader; otherwise (a despawn, a re-promotion) the ties are just cut.
local function unlink(ck, p, creature, died)
    for mk in pairs(p.minions or {}) do
        local mp = promoted[mk]
        if mp then
            mp.leader = nil
            if died then
                mp.damage = mp.damage * K.SCATTER_DAMAGE
                local escort = creature_of(mp)
                if escort and escort:IsAlive() then
                    pcall(escort.MoveFleeing, escort, creature or escort, K.SCATTER_MS)
                end
            end
        end
    end
    local lp = p.leader and promoted[p.leader]
    if lp and lp.minions then
        lp.minions[ck] = nil
        if died and not lp.enraged and (lp.pack_size or 0) > 0 and next(lp.minions) == nil then
            local leader = creature_of(lp)
            if leader and leader:IsAlive() then
                enrage(leader, p.leader, lp)
            end
        end
    end
end

local frost_ring

local function forget(ck, creature, died)
    local p = promoted[ck]
    if p then
        clear_looks(p, creature)
        restore(creature, p)
        promoted[ck] = nil
        unlink(ck, p, creature, died)
        if died and creature and has_affix(p, "frozen") then
            frost_ring(creature, ck)
        end
    end
    rolled[ck] = nil
end

-- Hooks into rustwrath_souls.lua ----------------------------------------------------------------

-- The souls script adopted the creature: its stance grows with the tier.
-- The leader and its escorts, alive, but not `ck` itself.
local function pack_of(ck, p)
    local lck = p.leader or ck
    local lp = promoted[lck]
    local out = {}
    if not lp then
        return out
    end
    local members = { [lck] = true }
    for mk in pairs(lp.minions or {}) do
        members[mk] = true
    end
    for mk in pairs(members) do
        local mp = promoted[mk]
        local unit = mk ~= ck and mp and creature_of(mp)
        if unit and unit:IsAlive() then
            out[#out + 1] = unit
        end
    end
    return out
end

-- The souls script adopted the creature (it entered a fight): its stance grows with the tier, and
-- the rest of its pack joins the fight on the same victim.
function H.adopt(creature, m)
    local ck = key(creature:GetGUID())
    local p = promoted[ck]
    if not p then
        return
    end
    m.stance_max = m.stance_max * K.TIERS[p.tier].stance
    m.stance = m.stance_max
    local victim = creature:GetVictim()
    if victim then
        for _, member in ipairs(pack_of(ck, p)) do
            if not member:IsInCombat() then
                pcall(member.AttackStart, member, victim)
            end
        end
    end
end

local function enter_phases(creature, m, p)
    if p.tier ~= "boss" then
        return
    end
    local pct = creature:GetHealthPct() or 100
    while p.phase < #K.PHASES and pct < K.PHASES[p.phase + 1].below do
        p.phase = p.phase + 1
        local phase = K.PHASES[p.phase]
        p.windup = p.windup * phase.windup
        p.damage = p.damage * phase.damage
        if phase.combo then
            local combo = draw_combo(p.owned)
            if combo then
                p.combos[#p.combos + 1] = combo
            end
        end
        m.stance = m.stance_max
        p.combo_left = nil
        creature:PerformEmote(K.EMOTE_ONESHOT_ROAR)
        draw(p, key(creature:GetGUID()), "phase", "burst", creature, K.TIER_COLOUR[p.tier], 0.8, 16)
        tell_near(creature, "|cffff4040" .. string.format(phase.text, p.name) .. "|r")
        trace("%s enters phase %d at %d%%", key(creature:GetGUID()), p.phase + 1, pct)
    end
end

local function plain(p)
    return { windup_scale = p.windup, weight = p.damage }
end

-- The souls script is about to start a strike: this creature's plan for it, or nil for a plain one.
function H.plan(creature, m, victim, now)
    local p = promoted[key(creature:GetGUID())]
    if not p then
        return nil
    end
    enter_phases(creature, m, p)
    -- A leap or charge's follow-up, on landing.
    local follow = p.follow
    p.follow = nil
    if follow and now <= follow.until_at then
        return { kind = follow.kind, windup_scale = p.windup * follow.windup_scale,
            weight = p.damage * follow.weight, reach = follow.reach, special = follow.special }
    end
    -- The next blow of a combo in progress.
    if p.combo_left and #p.combo_left > 0 then
        local step = table.remove(p.combo_left, 1)
        local last = #p.combo_left == 0
        if last then
            p.combo_left = nil
        end
        return { kind = step.kind, windup_scale = p.windup * 0.85, weight = p.damage,
            gap_ms = not last and step.gap or nil }
    end
    -- A special move in reach.
    if math.random() < K.SPECIAL_CHANCE then
        for _, name in ipairs(shuffled(p.moves)) do
            local move = K.MOVES[name]
            if move.kind and now >= (p.cooldown[name] or 0) then
                p.cooldown[name] = now + math.random(K.SPECIAL_COOLDOWN_MIN_MS, K.SPECIAL_COOLDOWN_MAX_MS)
                trace("%s uses %s", key(creature:GetGUID()), name)
                return { kind = move.kind, windup_scale = p.windup * move.windup_scale,
                    weight = p.damage * move.weight, reach = move.reach, special = name }
            end
        end
    end
    -- A combo's first blow.
    if #p.combos > 0 and math.random() < K.COMBO_CHANCE then
        local combo = p.combos[math.random(1, #p.combos)]
        local left = {}
        for i = 2, #combo do
            left[#left + 1] = combo[i]
        end
        p.combo_left = left
        trace("%s opens a %d-blow combo", key(creature:GetGUID()), #combo)
        return { kind = combo[1].kind, windup_scale = p.windup, weight = p.damage, gap_ms = combo[1].gap }
    end
    return plain(p)
end

-- A strike started: a shockwave draws its ring for the windup (plain strikes keep the client's
-- own telegraph).
function H.started(creature, m, victim, strike, windup)
    local ck = key(creature:GetGUID())
    local p = promoted[ck]
    if not p or strike.special ~= "shockwave" then
        return
    end
    draw(p, ck, "shockwave", "ring", creature, creature:GetX(), creature:GetY(), creature:GetZ(),
        strike.reach, K.DANGER_COLOUR, windup / 1000, 0)
end

-- A strike landed on `victim` for `dealt`: affixes answer every blow, a grab holds.
function H.landed(creature, m, victim, strike, dealt)
    local ck = key(creature:GetGUID())
    local p = promoted[ck]
    if not p then
        return
    end
    dealt = dealt or 0
    if has_affix(p, "vampiric") and dealt > 0 then
        local A = K.AFFIXES.vampiric
        creature:SetHealth(math.min(creature:GetMaxHealth(), creature:GetHealth() + math.floor(dealt * A.share)))
        draw(p, ck, "drink", "strand", victim, creature, A.colour, 0.6, 2)
    end
    if has_affix(p, "frozen") then
        local A = K.AFFIXES.frozen
        afflict(creature, victim, A.slow_spell, A.slow_ms)
    end
    if strike.special ~= "grab" then
        return
    end
    if not afflict(creature, victim, K.GRAB_STUN_SPELL, K.GRAB_HOLD_MS) then
        return
    end
    draw(p, ck, "grab", "mark", victim, K.DANGER_COLOUR, K.GRAB_HOLD_MS / 1000)
    trace("%s grabs %s", key(creature:GetGUID()), key(victim:GetGUID()))
end

-- The victim is out of reach: leap or charge in. True when the creature moved.
function H.close(creature, ck, m, victim, distance, now)
    local p = promoted[ck]
    if not p or now < (p.close_at or 0) then
        return false
    end
    p.close_at = now + K.CLOSE_RETRY_MS
    -- A jump would carry it out of a root (a frost nova, a trap).
    if creature:IsRooted() then
        return false
    end
    local rise = math.abs(victim:GetZ() - creature:GetZ())
    for _, name in ipairs(shuffled(p.moves)) do
        local move = K.MOVES[name]
        if move.category == "closer" and distance >= move.min_yards and distance <= move.max_yards
            and rise <= (K.CLOSE_MAX_RISE_YARDS[name] or 0) and creature:IsWithinLoS(victim) then
            -- Land a step short of the victim, on its side toward the creature.
            local angle = victim:GetAngle(creature)
            local x = victim:GetX() + math.cos(angle) * 1.5
            local y = victim:GetY() + math.sin(angle) * 1.5
            local z = victim:GetZ()
            creature:SetFacing(creature:GetAngle(victim))
            creature:MoveJump(x, y, z, move.speed_xy, move.speed_z)
            local flight = math.floor(distance / move.speed_xy * 1000)
            m.next_at = now + flight + 150
            -- Its tell: where a leap comes down, the path a charge runs.
            if name == "leap" then
                draw(p, ck, "leap", "ring", creature, x, y, z, K.LEAP_RING_YARDS, K.DANGER_COLOUR,
                    (flight + 1200) / 1000, 0)
            else
                draw(p, ck, "charge", "strand", creature, victim, K.DANGER_COLOUR, flight / 1000 + 0.3, 3)
            end
            p.follow = { kind = move.follow.kind, windup_scale = move.follow.windup_scale,
                weight = move.follow.weight, reach = move.follow.reach, special = name,
                until_at = now + flight + K.FOLLOW_KEEP_MS }
            p.close_at = now + math.random(K.CLOSE_COOLDOWN_MIN_MS, K.CLOSE_COOLDOWN_MAX_MS)
            trace("%s %ss at %s from %.1f yd", ck, name, key(victim:GetGUID()), distance)
            return true
        end
    end
    return false
end

-- Loot ------------------------------------------------------------------------------------------

local function catalysts(rarity)
    local out = {}
    local data = RUSTWRATH_ALCHEMY_DATA
    for _, c in ipairs(data and data.catalysts or {}) do
        if c.new and c.rarity == rarity and c.entry then
            out[#out + 1] = c.entry
        end
    end
    table.sort(out)
    return out
end

local function give_catalyst(player, rarity)
    local list = catalysts(rarity)
    if #list == 0 then
        return
    end
    local entry = list[math.random(1, #list)]
    give(player, entry, 1)
    player:SendBroadcastMessage(string.format("|cffa335eeAmong the spoils: a %s catalyst.|r", rarity))
end

-- Extra enchants on a weapon or armour item: as affixes when the build has them, else in an empty
-- random-enchant slot. Returns how many were added.
local function enchant(item, count, tier_rank, level)
    local R = RUSTWRATH_RANDOM_ENCHANTS
    if not R or type(R.pick) ~= "function" then
        return 0
    end
    local added = 0
    for _ = 1, count do
        local id = R.pick(item, (item:GetQuality() or 1) + tier_rank, level)
        if not id then
            break
        end
        local done = false
        if type(item.AddAffix) == "function" then
            done = item:AddAffix(id) ~= false
        else
            for _, slot in ipairs({ 0, 1, 5 }) do
                if (item:GetEnchantmentId(slot) or 0) == 0 then
                    done = item:SetEnchantment(id, slot) and true or false
                    break
                end
            end
        end
        if not done then
            break
        end
        added = added + 1
    end
    return added
end

-- The piece asks for no level, reputation or class (rustwrath_any_gear.lua).
local function free_gear(entry)
    local G = RUSTWRATH_ANY_GEAR
    if G and type(G.free) == "function" then
        local ok, why = pcall(G.free, entry)
        if not ok then
            PrintInfo(string.format("[souls bosses] item %d keeps its requirements: %s", entry, tostring(why)))
        end
    end
end

-- The SQL test for a required level, freed items included.
local function level_filter(low, high)
    local G = RUSTWRATH_ANY_GEAR
    if G and type(G.level_filter) == "function" then
        return G.level_filter(low, high)
    end
    return string.format("`RequiredLevel` BETWEEN %d AND %d", low, high)
end

-- Set below; also used for a level other than the creature's own.
local random_gear

local function gear_entry(killed, for_level)
    if for_level then
        return random_gear(for_level, 3)
    end
    local entry = killed:GetEntry()
    local loot = WorldDBQuery(string.format("SELECT `lootid` FROM `creature_template` WHERE `entry` = %d", entry))
    local lootid = loot and loot:GetUInt32(0) or 0
    if lootid > 0 then
        local q = WorldDBQuery(string.format(
            "SELECT clt.`Item` FROM `creature_loot_template` clt JOIN `item_template` it ON it.`entry` = clt.`Item`"
                .. " WHERE clt.`Entry` = %d AND clt.`Reference` = 0 AND it.`class` IN (2, 4)"
                .. " AND it.`Quality` BETWEEN 2 AND 4 ORDER BY RAND() LIMIT 1", lootid))
        if q then
            return q:GetUInt32(0)
        end
    end
    local level = killed:GetLevel()
    local q = WorldDBQuery(string.format(
        "SELECT `entry` FROM `item_template` WHERE `class` IN (2, 4) AND `Quality` = 3"
            .. " AND %s AND `ItemLevel` > 0"
            .. " AND `name` NOT LIKE '%%Test%%' AND `name` NOT LIKE '%%Deprecated%%'"
            .. " AND `name` NOT LIKE 'Monster%%' ORDER BY RAND() LIMIT 1",
        level_filter(math.max(1, level - 5), math.max(1, level))))
    return q and q:GetUInt32(0) or nil
end

-- `count` extra enchants (K.GEAR_AFFIXES when nil); `label` names the spoils in the message.
-- `for_level`: a piece for that level instead of one from the creature's own table.
local function give_gear(player, killed, tier_rank, count, label, for_level)
    local entry = gear_entry(killed, for_level)
    if not entry then
        return
    end
    later(player, function(p)
        free_gear(entry)
        local item = p:AddItem(entry, 1)
        if not item then
            SendMail("Spoils", "Your bags were full, so the spoils came by mail.", p:GetGUIDLow(), 0,
                K.MAIL_STATIONERY_DEFAULT, 0, 0, 0, entry, 1)
            return
        end
        local added = enchant(item, count or K.GEAR_AFFIXES, tier_rank,
            math.max(p:GetLevel(), item:GetRequiredLevel() or 0))
        local extra = added > 0 and string.format(", with %d extra enchant%s", added, added == 1 and "" or "s") or ""
        p:SendBroadcastMessage(string.format("|cffff8000%s: %s%s.|r", label or "The tyrant's spoils", item:GetName(), extra))
    end)
end

-- The creature's own odds of good items, from its loot table and the tables that refers to:
-- { { item, quality, chance }, ... }, chance 0..1. A grouped row without a chance shares what its
-- group has left, as the core rolls it. Quest rows and rows with conditions are left out.
local loot_tables = {}
local function loot_table(name, id, depth)
    local tk = name .. id
    if loot_tables[tk] then
        return loot_tables[tk]
    end
    local out = {}
    loot_tables[tk] = out
    local q = WorldDBQuery(string.format(
        "SELECT t.`Item`, t.`Reference`, t.`Chance`, t.`GroupId`, t.`MaxCount`, IFNULL(it.`Quality`, 0),"
            .. " IF(t.`Reference` = 0 AND t.`QuestRequired` = 0 AND it.`startquest` = 0 AND it.`bonding` < 4"
            .. " AND it.`class` IN (%s) AND NOT EXISTS (SELECT 1 FROM `conditions` c"
            .. " WHERE c.`SourceTypeOrReferenceId` = %d AND c.`SourceGroup` = t.`Entry`"
            .. " AND c.`SourceEntry` = t.`Item`), 1, 0)"
            .. " FROM `%s` t LEFT JOIN `item_template` it ON it.`entry` = t.`Item`"
            .. " WHERE t.`Entry` = %d AND (t.`LootMode` & 1) = 1",
        K.QUALITY_CLASSES, name == "creature_loot_template" and 1 or 10, name, id))
    if not q then
        return out
    end
    local rows, used, unset = {}, {}, {}
    repeat
        local r = { item = q:GetUInt32(0), ref = math.abs(q:GetInt32(1)), chance = q:GetFloat(2),
            group = q:GetUInt32(3), times = q:GetUInt32(4), quality = q:GetUInt32(5), good = q:GetUInt32(6) == 1 }
        rows[#rows + 1] = r
        if r.group > 0 then
            used[r.group] = (used[r.group] or 0) + r.chance
            unset[r.group] = (unset[r.group] or 0) + (r.chance == 0 and 1 or 0)
        end
    until not q:NextRow()
    for _, r in ipairs(rows) do
        local chance = r.chance
        if chance == 0 and r.group > 0 then
            chance = math.max(0, 100 - used[r.group]) / unset[r.group]
        end
        chance = math.min(1, chance / 100)
        if r.ref > 0 then
            if depth < 4 and chance > 0 then
                for _, e in ipairs(loot_table("reference_loot_template", r.ref, depth + 1)) do
                    out[#out + 1] = { item = e.item, quality = e.quality,
                        chance = e.chance * chance * math.max(1, r.times) }
                end
            end
        elseif r.good and chance > 0 and r.quality >= 2 and r.quality <= 4 then
            out[#out + 1] = { item = r.item, quality = r.quality, chance = chance }
        end
    end
    return out
end

-- A random weapon or armour of `quality` (2 green to 4 epic) for about `level`: only stock
-- bind-on-equip ones, so no quest reward. Where a quality has none (blues start at level 15 or so,
-- epics at 35), the next one down.
function random_gear(level, quality)
    local q = WorldDBQuery(string.format(
        "SELECT `entry` FROM `item_template` WHERE `class` IN (2, 4) AND `Quality` = %d AND `bonding` = 2"
            .. " AND `InventoryType` > 0 AND `SellPrice` > 0 AND `entry` < 56807"
            .. " AND `RequiredLevel` BETWEEN %d AND %d"
            .. " AND `name` NOT LIKE '%%Test%%' AND `name` NOT LIKE '%%Deprecated%%'"
            .. " AND `name` NOT LIKE 'Monster%%' ORDER BY RAND() LIMIT 1",
        quality, math.max(1, math.min(level, 80) - 5), math.max(6, level)))
    if q then
        return q:GetUInt32(0)
    end
    return quality > 2 and random_gear(level, quality - 1) or nil
end

-- One item of `quality` the creature can drop, by its own odds; else one of its level.
local function pick_item(list, quality, total, level)
    if total > 0 then
        local at, last = math.random() * total, nil
        for _, e in ipairs(list) do
            if e.quality == quality then
                at, last = at - e.chance, e.item
                if at <= 0 then
                    break
                end
            end
        end
        return last
    end
    return random_gear(level, quality)
end

-- Money and items added to the corpse. The core has filled its loot by now (Unit::Kill does so
-- before either kill event); a corpse it found empty is marked lootable here.
local function enrich(killer, killed, tier)
    local rich = K.RICH[tier]
    local loot = rich and killed:GetLoot()
    if not loot then
        return
    end
    -- An expedition far from the player's level: the corpse is fitted to it, and so is what is added.
    local N = RUSTWRATH_NIGHTFALL
    local for_level = N and type(N.fit_corpse) == "function" and N.fit_corpse(killed) or nil
    local level = for_level or killed:GetLevel()
    local was_empty = loot:IsLooted()
    local gold = loot:GetMoney()
    local own = math.max(K.MONEY_FLOOR * level * level + K.MONEY_PER_LEVEL * level,
        math.min(K.MONEY_CAP * level * level, gold))
    local money = gold + math.floor(own * rich.money)
    loot:SetMoney(money)

    local entry = killed:GetEntry()
    local q = WorldDBQuery(string.format("SELECT `lootid` FROM `creature_template` WHERE `entry` = %d", entry))
    local lootid = q and q:GetUInt32(0) or 0
    if lootid == 0 then
        loot:SetLootOwner(killer:GetGUID()) -- the core sets none without a loot table
    end
    local list = lootid > 0 and loot_table("creature_loot_template", lootid, 0) or {}
    local added = {}
    local function add(item)
        if item then
            loot:AddItem(item, 1, 1, 100, 1, false, false)
            added[#added + 1] = item
        end
    end
    for quality = 2, 4 do
        local total = 0
        for _, e in ipairs(list) do
            if e.quality == quality then
                total = total + e.chance
            end
        end
        -- The creature's own roll is already in the corpse: this is the rest of the raised chance.
        local base = math.max(total, K.QUALITY_FLOOR[quality])
        local extra = math.min(1, base * rich.quality) - math.min(1, total)
        if extra > 0 and math.random() < extra then
            add(pick_item(list, quality, for_level and 0 or total, level))
        end
    end
    if math.random() < K.GEAR_CHANCE then
        add(random_gear(level, math.random() < K.GEAR_BLUE and 3 or 2))
    end
    if was_empty then
        killed:SetFlag(K.UNIT_DYNAMIC_FLAGS, K.UNIT_DYNFLAG_LOOTABLE)
    end
    trace("%s corpse of %d (level %d): money %d -> %d, items added: %s", tier, entry, level, gold, money,
        #added > 0 and table.concat(added, ", ") or "none")
    return for_level
end

local function on_kill(_, killer, killed)
    if not killer or not killed then
        return
    end
    local ck = key(killed:GetGUID())
    local p = promoted[ck]
    if not p then
        return
    end
    local tier = K.TIERS[p.tier]
    -- An escort's corpse loots as a rare's; it gives no catalyst.
    -- `promoted` and `bounty` are read by the bounty script's kill handler, which runs after this one.
    spoils[ck] = { tier = p.tier == "minion" and "rare" or p.tier, until_at = now_ms() + K.LOOT_KEEP_MS,
        promoted = p.tier, bounty = p.bounty }
    forget(ck, killed, true)
    trace("%s (%s) killed by %s", ck, p.tier, key(killer:GetGUID()))
    local rich_ok, rich_err = pcall(enrich, killer, killed, p.tier)
    if not rich_ok then
        trace("corpse loot failed: %s", tostring(rich_err))
    end
    local odds = K.CATALYST[p.tier]
    if odds then
        later(killer, function(player)
            if math.random() < odds[1] then
                give_catalyst(player, "rare")
            end
            if math.random() < odds[2] then
                give_catalyst(player, "legendary")
            end
        end)
    end
    if p.tier == "boss" then
        give_gear(killer, killed, tier.rank, nil, nil, rich_ok and rich_err or nil)
    end
    local stones = K.STONES[p.tier] or 0
    if stones > 0 and math.random() < K.STONE_CHANCE then
        later(killer, function(player)
            give(player, K.ENCHANTING_STONE, stones)
            player:SendBroadcastMessage(string.format("You found %d Enchanting Stone%s.", stones,
                stones == 1 and "" or "s"))
        end)
    end
    -- A Dread or Tyrant may drop a Nightfall Sigil (rustwrath_nightfall.lua rolls it).
    local N = RUSTWRATH_NIGHTFALL
    if (p.tier == "elite" or p.tier == "boss") and N and type(N.on_promoted_kill) == "function" then
        local ok, err = pcall(N.on_promoted_kill, killer, p.tier)
        if not ok then
            trace("nightfall sigil hook failed: %s", tostring(err))
        end
    end
end

local function on_loot(_, player, item, count, guid)
    if not player or not item or not guid then
        return
    end
    local s = spoils[key(guid)]
    if not s or now_ms() > s.until_at then
        return
    end
    local rank = K.TIERS[s.tier].rank
    local class = item:GetClass()
    if class == 2 or class == 4 then
        local item_guid = item:GetGUID()
        later(player, function(p)
            local held = p:GetItemByGUID(item_guid)
            if held and enchant(held, 1, rank, math.max(p:GetLevel(), held:GetRequiredLevel() or 0)) > 0 then
                p:SendBroadcastMessage(string.format("|cff1eff00%s carries the strength of a %s foe.|r",
                    held:GetName(), K.TIERS[s.tier].label))
            end
        end)
    elseif K.DOUBLE_CLASSES[class] and item:GetEntry() < K.CUSTOM_ITEMS_FROM
        and math.random() < (K.DOUBLE_CHANCE[s.tier] or 0) then
        local entry, n = item:GetEntry(), math.max(1, count or 1)
        later(player, function(p)
            give(p, entry, n)
        end)
    end
end

-- The loop --------------------------------------------------------------------------------------

-- One MoveTo per leg: on arrival, or again after ROUTE_LEG_MS if it got stuck; never while it
-- fights or walks home from a fight (a MoveTo there would cut the core's return home short, so it
-- would skip JustReachedHome and its addon reload). After a fight it waits ROUTE_RESUME_MS at home.
local function roam(creature, p, now)
    if not p.roams then
        return
    end
    if creature:IsInCombat() or creature:IsInEvadeMode() then
        p.held = true
        return
    end
    if p.held then
        p.held = nil
        p.leg_at = now + K.ROUTE_RESUME_MS
        return
    end
    if not p.route then
        local hx, hy, hz = creature:GetHomePosition()
        if not hx or creature:GetDistance(hx, hy, hz) > K.ROUTE_HOME_YARDS then
            return
        end
        p.route = make_route(creature)
        if not p.route then
            p.roams = nil
            return
        end
    end
    local point = p.route[p.leg]
    local arrived = creature:GetDistance(point.x, point.y, point.z) <= K.ROUTE_ARRIVE_YARDS
    if arrived or now >= p.leg_at then
        if arrived then
            p.leg = p.leg % #p.route + 1
            point = p.route[p.leg]
        end
        creature:MoveTo(K.ROUTE_MOVE_ID, point.x, point.y, point.z, true)
        p.leg_at = now + K.ROUTE_LEG_MS
    end
end

-- Affixes ---------------------------------------------------------------------------------------

local function share(player, pct)
    return math.max(1, math.floor((player:GetMaxHealth() or 0) * pct))
end

-- Burning: in a fight it drops a fire patch at its feet every few seconds (the oldest goes when a
-- fourth comes); a Souls player standing in one at a scan takes fire damage. Patches outlive the
-- fight by their own time.
local function burning(creature, ck, p, now)
    local A = K.AFFIXES.burning
    p.patches = p.patches or {}
    if creature:IsInCombat() and now >= (p.burn_at or 0) then
        p.burn_at = now + math.random(A.every_min_ms, A.every_max_ms)
        p.patch_n = (p.patch_n or 0) % A.max + 1
        local x, y, z = creature:GetX(), creature:GetY(), creature:GetZ()
        p.patches[p.patch_n] = { x = x, y = y, z = z, at = now, until_at = now + A.ms }
        draw(p, ck, "burn" .. p.patch_n, "ring", creature, x, y, z, A.radius, A.colour, A.ms / 1000, 0)
    end
    local live = {}
    for i, patch in pairs(p.patches) do
        if now >= patch.until_at then
            p.patches[i] = nil
        elseif now > patch.at then
            live[#live + 1] = patch
        end
    end
    if #live == 0 then
        return
    end
    -- Patches overlap where it stands its ground: a player burns once a scan, however many.
    for _, player in ipairs(souls_players_near(creature)) do
        if player:IsAlive() then
            for _, patch in ipairs(live) do
                if dist(player, patch.x, patch.y, patch.z) <= A.radius then
                    creature:DealDamage(player, share(player, A.pct), true, A.school)
                    break
                end
            end
        end
    end
end

-- Storm: every so often it marks up to two Souls players with a ring under their feet; whoever is
-- still inside when the fuse runs out is struck by lightning.
local function storm(creature, ck, p, now)
    local A = K.AFFIXES.storm
    if not creature:IsInCombat() or now < (p.storm_at or 0) then
        return
    end
    p.storm_at = now + math.random(A.every_min_ms, A.every_max_ms)
    local gen, n = generation, 0
    for _, player in ipairs(creature:GetPlayersInRange(A.yards) or {}) do
        if n >= A.targets then
            break
        end
        if souls_on(player) and player:IsAlive() then
            n = n + 1
            local x, y, z = player:GetX(), player:GetY(), player:GetZ()
            local guid = player:GetGUID()
            local slot = n
            draw(p, ck, "storm" .. slot, "ring", creature, x, y, z, A.radius, A.colour, A.fuse_ms / 1000, 0)
            CreateLuaEvent(function()
                if gen ~= generation or promoted[ck] ~= p then
                    return
                end
                local target = GetPlayerByGUID(guid)
                local caster = creature_of(p)
                if target and caster and target:IsAlive() and dist(target, x, y, z) <= A.radius then
                    caster:DealDamage(target, share(target, A.pct), true, A.school)
                    draw(p, ck, "bolt" .. slot, "burst_at", caster, x, y, z, A.colour, 0.5, 14)
                end
            end, A.fuse_ms, 1)
        end
    end
    if n > 0 then
        trace("%s calls the storm on %d", ck, n)
    end
end

-- Warded: once, at half health, a ward soaks damage (health given back at each scan, up to the
-- shield) until the shield is spent or its time runs out.
local function warded(creature, ck, p, now)
    local A = K.AFFIXES.warded
    if p.ward_until then
        local health = creature:GetHealth()
        if health < p.ward_hp and p.ward_left > 0 then
            local absorbed = math.min(p.ward_hp - health, p.ward_left)
            p.ward_left = p.ward_left - absorbed
            creature:SetHealth(health + absorbed)
        end
        if now >= p.ward_until or p.ward_left <= 0 then
            p.ward_until = nil
            undraw(p, ck, "ward", creature)
            draw(p, ck, "ward_end", "burst", creature, A.colour, 0.8, 16)
            trace("%s's ward breaks", ck)
        end
    elseif not p.ward_done and creature:IsInCombat() and (creature:GetHealthPct() or 100) <= A.below then
        p.ward_done = true
        p.ward_until = now + A.ms
        p.ward_hp = creature:GetHealth()
        p.ward_left = math.floor(creature:GetMaxHealth() * A.shield)
        draw(p, ck, "ward", "ring_on", creature, K.AFFIX_RING_YARDS * (p.scale or 1) + 1, A.colour, A.ms / 1000, 6)
        tell_near(creature, string.format("|cff4080ff%s raises a ward!|r", p.name))
    end
end

-- Frozen, on death: a frost ring that roots the Souls players still inside when its fuse ends.
function frost_ring(creature, ck)
    local A = K.AFFIXES.frozen
    local x, y, z = creature:GetX(), creature:GetY(), creature:GetZ()
    local map, instance = creature:GetMapId(), creature:GetInstanceId()
    local S = RUSTWRATH_SFX
    if S and type(S.ring) == "function" then
        pcall(S.ring, look_id(ck, "frost"), creature, x, y, z, A.radius, A.colour, (A.fuse_ms + 300) / 1000, 0)
    end
    local gen = generation
    CreateLuaEvent(function()
        if gen ~= generation then
            return
        end
        for _, player in ipairs(souls_players()) do
            if player:GetMapId() == map and player:GetInstanceId() == instance and player:IsAlive()
                and dist(player, x, y, z) <= A.radius then
                root(player, A.root_ms, A.colour)
            end
        end
    end, A.fuse_ms, 1)
end

local function affix_tick(creature, ck, p, now)
    if has_affix(p, "burning") then
        burning(creature, ck, p, now)
    end
    if has_affix(p, "storm") then
        storm(creature, ck, p, now)
    end
    if has_affix(p, "warded") then
        warded(creature, ck, p, now)
    end
end

-- The tier mark, affix rings and an escort's strand to its leader, every MARK_EVERY_MS.
local function draw_marks(creature, ck, p, now)
    if now < (p.marked_at or 0) then
        return
    end
    p.marked_at = now + K.MARK_EVERY_MS
    local life = K.MARK_LIFE_S
    local lp = p.leader and promoted[p.leader]
    local leader = lp and creature_of(lp)
    -- Sent to each Souls player out to the scan range by name: the looks script on its own reaches
    -- 80 yd, so a creature seen from further off showed no mark until the player came close.
    for _, viewer in ipairs(souls_players_near(creature)) do
        draw(p, ck, "tier", "mark", creature, K.TIER_COLOUR[p.tier], life, viewer)
        for i, name in ipairs(p.affixes or {}) do
            draw(p, ck, "affix" .. i, "ring_on", creature, (K.AFFIX_RING_YARDS + (i - 1) * K.AFFIX_RING_STEP)
                * (p.scale or 1), K.AFFIXES[name].colour, life, 0, viewer)
        end
        if leader then
            draw(p, ck, "pack", "strand", creature, leader, K.TIER_COLOUR[lp.tier], life, 1, viewer)
        end
    end
end

-- An escort out of a fight that has fallen behind (an evade took it to its own spawn) follows again.
local function keep_following(creature, p, now)
    if creature:IsInCombat() or creature:IsInEvadeMode() or now < (p.follow_at or 0) then
        return
    end
    local lp = promoted[p.leader]
    local leader = lp and creature_of(lp)
    if not leader or not leader:IsAlive() then
        return
    end
    if (creature:GetDistance(leader) or 0) > K.FOLLOW_LOST_YARDS then
        follow(creature, leader, p.slot or 0, lp.pack_size or 1)
        p.follow_at = now + K.FOLLOW_RENEW_MS
    end
end

local pruned_at = 0

local function scan()
    local now = now_ms()
    -- The souls script may have reloaded: hand it the hooks again.
    if RUSTWRATH_SOULS and RUSTWRATH_SOULS.boss ~= H then
        RUSTWRATH_SOULS.boss = H
    end
    for _, player in ipairs(souls_players()) do
        if player:IsAlive() then
            for _, creature in ipairs(player:GetCreaturesInRange(K.SCAN_YARDS, 0, 1, 1) or {}) do
                local ck = key(creature:GetGUID())
                if not promoted[ck] and not rolled[ck] and eligible(creature, player) then
                    local tier = roll_tier(creature)
                    if tier then
                        promote(creature, tier, now)
                    else
                        rolled[ck] = now
                    end
                end
            end
        end
    end
    for ck, p in pairs(promoted) do
        local creature = creature_of(p)
        if not promoted[ck] then
            -- Dropped earlier in this loop (a leader's forget can touch its escorts' records).
        elseif not creature or not creature:IsAlive() then
            forget(ck, creature, creature ~= nil)
        elseif not creature:IsInCombat() and creature:GetMaxHealth() ~= p.max
            and math.abs((creature:GetScale() or 0) - p.scale) > 0.01 then
            -- The core gave it a new body (a respawn between two scans, a re-created object): both
            -- the scale and the health pool we set are gone, so this record belongs to a life that
            -- is over. (A scale effect alone, such as an alchemy shrink mid-fight, is not this.)
            -- Drop it without restoring, so the new life keeps its own body, and let it roll again.
            promoted[ck] = nil
            clear_looks(p, creature)
            unlink(ck, p, nil, false)
            trace("%s has a new body: promotion dropped", ck)
        elseif creature:GetMaxHealth() ~= p.max and math.abs((creature:GetScale() or 0) - p.scale) <= 0.01 then
            -- Same body, new pool: AutoBalance re-pooled it after the party size changed. Put the tier
            -- back on top of the new pool, keeping the share of health it had.
            repool(creature, ck, p)
        else
            draw_marks(creature, ck, p, now)
            affix_tick(creature, ck, p, now)
            if p.leader then
                keep_following(creature, p, now)
            else
                roam(creature, p, now)
            end
        end
    end
    if now < pruned_at + K.PRUNE_MS then
        return
    end
    pruned_at = now
    for ck, at in pairs(rolled) do
        if now - at > K.ROLLED_KEEP_MS then
            rolled[ck] = nil
        end
    end
    for ck, s in pairs(spoils) do
        if now > s.until_at then
            spoils[ck] = nil
        end
    end
end

local function on_close()
    generation = generation + 1
    for ck, p in pairs(promoted) do
        local creature = creature_of(p)
        clear_looks(p, creature)
        restore(creature, p)
        -- A roamer or an escort out of a fight walks back to its spawn; left at a route point or
        -- beside its leader, a creature with no movement of its own would stand there for good.
        if creature and (p.route or p.leader or p.slot) then
            pcall(function()
                if creature:IsAlive() and not creature:IsInCombat() and not creature:IsInEvadeMode() then
                    creature:MoveHome()
                end
            end)
        end
        promoted[ck] = nil
    end
    if RUSTWRATH_SOULS and RUSTWRATH_SOULS.boss == H then
        RUSTWRATH_SOULS.boss = nil
    end
end

-- Promote the creature to `tier` now (bounties, tests, the GM). An earlier promotion is replaced;
-- its escort stays with it. opts: { affixes = { names } } fixes the affixes ({} for none),
-- no_escort skips recruiting.
function H.promote(creature, tier, opts)
    if not creature or not K.TIERS[tier] then
        return nil
    end
    local ck = key(creature:GetGUID())
    local old = promoted[ck]
    local kept = old and old.minions
    if old then
        old.minions = nil
    end
    forget(ck, creature)
    local o = {}
    for k, v in pairs(opts or {}) do
        o[k] = v
    end
    o.minions = kept
    return promote(creature, tier, now_ms(), o)
end

H.K = K
H.promoted = promoted
-- For rustwrath_souls_bounties.lua: a posting's affixes, a bounty's catalyst.
H.roll_affixes = roll_affixes
H.give_catalyst = give_catalyst
-- For rustwrath_nightfall.lua: give_gear(player, killed, tier_rank, count, label, for_level) for its
-- cache, random_gear(level, quality) for the corpses of a far-off dungeon.
H.give_gear = give_gear
H.random_gear = random_gear
-- What a creature killed by a player was: { promoted = tier, bounty = spawn id or nil }, or nil.
function H.killed(ck)
    return spoils[ck]
end
if RUSTWRATH_SOULS then
    RUSTWRATH_SOULS.boss = H
end
RUSTWRATH_SOULS_BOSSES = H

RegisterPlayerEvent(K.PLAYER_EVENT_ON_KILL_CREATURE, on_kill)
RegisterPlayerEvent(K.PLAYER_EVENT_ON_PET_KILL, on_kill)
RegisterPlayerEvent(K.PLAYER_EVENT_ON_LOOT_ITEM, on_loot)
RegisterServerEvent(K.ALE_EVENT_ON_LUA_STATE_CLOSE, on_close)
CreateLuaEvent(scan, K.SCAN_MS, 0)
PrintInfo("[souls bosses] loaded")
