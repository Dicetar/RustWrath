--[[
RustWrath Souls: promoted creatures, the minibosses that grow out of ordinary creatures. ALE (Eluna)
Lua 5.2, live: no core rebuild, no restart, no client build.
Design: docs/architecture/promoted-creatures.md.

A hostile creature near a Souls player rolls once per life to step up: common -> rare -> elite ->
boss, each step rarer. A promoted creature is bigger and tougher, and fights with a moveset drawn
at random: special moves (leap, charge, shockwave, grab), combos of the three strike shapes, and,
for a boss, phases by health. A boss walks a loop around its spawn. Killing one gives alchemy
catalysts, a boss also a piece of gear with extra enchants, and its corpse's loot runs richer.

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
    SCAN_YARDS = 40,
    -- Promotion chances for a normal creature, per life. A DB elite rolls only the boss step, at
    -- DB_ELITE_BOSS_FACTOR times the chance.
    CHANCE = { rare = 0.06, elite = 0.02, boss = 0.006 },
    DB_ELITE_BOSS_FACTOR = 3,
    -- A creature this many levels under the player is not worth promoting.
    LEVEL_GAP = 10,
    -- Unpromoted creatures are not rolled again for this long (one roll per life, roughly).
    ROLLED_KEEP_MS = 30 * 60 * 1000,
    TIERS = {
        rare = { rank = 1, label = "Hardened", scale = 1.15, health = 1.5, stance = 1.5, damage = 1.15,
            windup = 1.0, moves = 1, combos = 0 },
        elite = { rank = 2, label = "Dread", scale = 1.3, health = 2.5, stance = 2.0, damage = 1.3,
            windup = 0.95, moves = 2, combos = 1 },
        boss = { rank = 3, label = "Tyrant", scale = 1.5, health = 4.0, stance = 3.0, damage = 1.5,
            windup = 0.9, moves = 3, combos = 2 },
    },
    -- Special moves, one at most from each category. Cooldowns are per creature.
    MOVES = {
        leap = { category = "closer", min_yards = 7, max_yards = 25, speed_xy = 20, speed_z = 9,
            follow = { kind = "slam", windup_scale = 0.75, weight = 1.1 } },
        charge = { category = "closer", min_yards = 5, max_yards = 18, speed_xy = 28, speed_z = 1.5,
            follow = { kind = "thrust", windup_scale = 0.8, weight = 1.2, reach = 2 } },
        shockwave = { category = "area", kind = "slam", reach = 4, windup_scale = 1.3, weight = 1.2 },
        grab = { category = "hold", kind = "thrust", windup_scale = 1.1, weight = 2.0 },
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
        { below = 30, windup = 0.88, damage = 1.2, combo = false, text = "%s is driven to a frenzy!" },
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
    CATALYST = { -- per tier: { chance of a rare catalyst, chance of a legendary one }
        rare = { 0.25, 0 },
        elite = { 1.0, 0 },
        boss = { 1.0, 0.2 },
    },
    -- Trade goods, consumables, reagents and the like looted from a promoted corpse may come twice.
    DOUBLE_CHANCE = { rare = 0, elite = 0.3, boss = 0.6 },
    DOUBLE_CLASSES = { [0] = true, [5] = true, [7] = true, [15] = true },
    -- Weapons and armour looted from a promoted corpse gain one extra enchant at the item's quality
    -- plus the tier's rank; a boss's own gear gets GEAR_AFFIXES of them.
    GEAR_AFFIXES = 2,
    -- Events.
    PLAYER_EVENT_ON_KILL_CREATURE = 7,
    PLAYER_EVENT_ON_LOOT_ITEM = 32,
    ALE_EVENT_ON_LUA_STATE_CLOSE = 16,
    MAIL_STATIONERY_DEFAULT = 41,
    -- Never promoted.
    SKIP_TYPES = { [8] = true, [11] = true, [12] = true }, -- critter, totem, non-combat pet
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

-- Promotion -------------------------------------------------------------------------------------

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
    return creature:GetLevel() + K.LEVEL_GAP >= player:GetLevel()
end

local function roll_tier(creature)
    local r = math.random()
    local rank = creature:GetRank() or 0
    if rank == 1 or rank == 2 then
        return r < K.CHANCE.boss * K.DB_ELITE_BOSS_FACTOR and "boss" or nil
    end
    if r < K.CHANCE.boss then
        return "boss"
    elseif r < K.CHANCE.boss + K.CHANCE.elite then
        return "elite"
    elseif r < K.CHANCE.boss + K.CHANCE.elite + K.CHANCE.rare then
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

local function promote(creature, tier_name, now)
    local tier = K.TIERS[tier_name]
    local ck = key(creature:GetGUID())
    local p = {
        guid = creature:GetGUID(),
        map = creature:GetMapId(),
        instance = creature:GetInstanceId(),
        tier = tier_name,
        name = creature:GetName(),
        scale0 = creature:GetScale(),
        max0 = creature:GetMaxHealth(),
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
    local max = math.floor(p.max0 * tier.health)
    p.max = max
    creature:SetMaxHealth(max)
    creature:SetHealth(max)
    if tier_name == "boss" then
        p.roams = true
        p.leg = 1
        p.leg_at = 0
        tell_near(creature, string.format("|cffff8040A hulking %s prowls nearby.|r", p.name))
    end
    promoted[ck] = p
    trace("promoted %s (%s, entry %d) to %s: moves %s, %d combos", ck, p.name, creature:GetEntry(),
        tier_name, table.concat(p.moves, ","), #p.combos)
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

local function forget(ck, creature)
    local p = promoted[ck]
    if p then
        restore(creature, p)
        promoted[ck] = nil
    end
    rolled[ck] = nil
end

-- Hooks into rustwrath_souls.lua ----------------------------------------------------------------

-- The souls script adopted the creature: its stance grows with the tier.
function H.adopt(creature, m)
    local p = promoted[key(creature:GetGUID())]
    if not p then
        return
    end
    m.stance_max = m.stance_max * K.TIERS[p.tier].stance
    m.stance = m.stance_max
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

-- A special strike landed on `victim`.
function H.landed(creature, m, victim, strike)
    if strike.special ~= "grab" then
        return
    end
    local aura = creature:AddAura(K.GRAB_STUN_SPELL, victim)
    if not aura then
        return
    end
    local guid = victim:GetGUID()
    CreateLuaEvent(function()
        local player = GetPlayerByGUID(guid)
        if player then
            player:RemoveAura(K.GRAB_STUN_SPELL)
        end
    end, K.GRAB_HOLD_MS, 1)
    trace("%s grabs %s", key(creature:GetGUID()), key(guid))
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

local function gear_entry(killed)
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
            .. " AND `RequiredLevel` BETWEEN %d AND %d AND `ItemLevel` > 0"
            .. " AND `name` NOT LIKE '%%Test%%' AND `name` NOT LIKE '%%Deprecated%%'"
            .. " AND `name` NOT LIKE 'Monster%%' ORDER BY RAND() LIMIT 1",
        math.max(1, level - 5), math.max(1, level)))
    return q and q:GetUInt32(0) or nil
end

local function give_gear(player, killed, tier_rank)
    local entry = gear_entry(killed)
    if not entry then
        return
    end
    later(player, function(p)
        local item = p:AddItem(entry, 1)
        if not item then
            SendMail("Spoils", "Your bags were full, so the spoils came by mail.", p:GetGUIDLow(), 0,
                K.MAIL_STATIONERY_DEFAULT, 0, 0, 0, entry, 1)
            return
        end
        local added = enchant(item, K.GEAR_AFFIXES, tier_rank, math.max(p:GetLevel(), item:GetRequiredLevel() or 0))
        p:SendBroadcastMessage(string.format("|cffff8000The tyrant's spoils: %s, with %d extra enchant%s.|r",
            item:GetName(), added, added == 1 and "" or "s"))
    end)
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
    spoils[ck] = { tier = p.tier, until_at = now_ms() + K.LOOT_KEEP_MS }
    forget(ck, killed)
    trace("%s (%s) killed by %s", ck, p.tier, key(killer:GetGUID()))
    local odds = K.CATALYST[p.tier]
    later(killer, function(player)
        if math.random() < odds[1] then
            give_catalyst(player, "rare")
        end
        if math.random() < odds[2] then
            give_catalyst(player, "legendary")
        end
    end)
    if p.tier == "boss" then
        give_gear(killer, killed, tier.rank)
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
                p:SendBroadcastMessage(string.format("|cff1eff00%s carries the %s's strength.|r",
                    held:GetName(), K.TIERS[s.tier].label:lower()))
            end
        end)
    elseif K.DOUBLE_CLASSES[class] and math.random() < (K.DOUBLE_CHANCE[s.tier] or 0) then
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
        if not creature or not creature:IsAlive() then
            forget(ck, creature)
        elseif not creature:IsInCombat() and creature:GetMaxHealth() ~= p.max
            and math.abs((creature:GetScale() or 0) - p.scale) > 0.01 then
            -- The core gave it a new body (a respawn between two scans, a re-created object): both
            -- the scale and the health pool we set are gone, so this record belongs to a life that
            -- is over. (A scale effect alone, such as an alchemy shrink mid-fight, is not this.)
            -- Drop it without restoring, so the new life keeps its own body, and let it roll again.
            promoted[ck] = nil
            trace("%s has a new body: promotion dropped", ck)
        else
            roam(creature, p, now)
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
    for ck, p in pairs(promoted) do
        local creature = creature_of(p)
        restore(creature, p)
        -- A roamer out of a fight walks back to its spawn; left at a route point, a creature with
        -- no movement of its own would stand there for good.
        if creature and p.route then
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

-- For tests and the GM: promote the creature to `tier` now.
function H.promote(creature, tier)
    if not creature or not K.TIERS[tier] then
        return nil
    end
    local ck = key(creature:GetGUID())
    forget(ck, creature)
    return promote(creature, tier, now_ms())
end

H.K = K
H.promoted = promoted
if RUSTWRATH_SOULS then
    RUSTWRATH_SOULS.boss = H
end
RUSTWRATH_SOULS_BOSSES = H

RegisterPlayerEvent(K.PLAYER_EVENT_ON_KILL_CREATURE, on_kill)
RegisterPlayerEvent(K.PLAYER_EVENT_ON_LOOT_ITEM, on_loot)
RegisterServerEvent(K.ALE_EVENT_ON_LUA_STATE_CLOSE, on_close)
CreateLuaEvent(scan, K.SCAN_MS, 0)
PrintInfo("[souls bosses] loaded")
