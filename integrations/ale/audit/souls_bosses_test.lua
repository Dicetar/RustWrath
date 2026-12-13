-- Mock-world test for rustwrath_souls_bosses.lua: promotion, plans, combos, phases, closers, grab,
-- loot and the reload restore. Run: python run_lua_test.py souls_bosses_test.lua ../rustwrath_souls_bosses.lua
local LOG, EVENTS, TICKS, ONCE = {}, {}, {}, {}
local NOW = 100000
-- The server runs Lua 5.2 (bit32); lupa runs a newer Lua without it.
bit32 = bit32 or { band = load("return function(a, b) return a & b end")() }
function PrintInfo(s) LOG[#LOG + 1] = s end
function GetCurrTime() return NOW end
function RegisterPlayerEvent(ev, fn) EVENTS["p" .. ev] = fn end
function RegisterServerEvent(ev, fn) EVENTS["s" .. ev] = fn end
function CreateLuaEvent(fn, ms, times)
    if times == 1 then ONCE[#ONCE + 1] = fn else TICKS[#TICKS + 1] = fn end
end
local function run_once()
    local list = ONCE
    ONCE = {}
    for _, fn in ipairs(list) do fn() end
end
local MAILS = {}
function SendMail(...) MAILS[#MAILS + 1] = { ... } end
local QUERIES = {}
function WorldDBQuery(sql)
    QUERIES[#QUERIES + 1] = sql
    local value
    if LOOT_ROWS and sql:find("FROM `(%a+)_loot_template` t") then
        local rows, i = LOOT_ROWS[sql:match("FROM `(%a+)_loot_template` t")], 1
        local function col(_, n) return rows[i][n + 1] end
        return { GetUInt32 = col, GetInt32 = col, GetFloat = col,
            NextRow = function() i = i + 1; return rows[i] ~= nil end }
    end
    if LOOT_ROWS and sql:find("`bonding` = 2") then value = sql:find("`Quality` = 3") and 6003 or 6002
    elseif sql:find("`lootid`") then value = 900
    elseif sql:find("creature_loot_template") then value = 4444 end
    if not value then return nil end
    return { GetUInt32 = function() return value end }
end

local function object(t)
    return setmetatable(t, { __index = function() return function() return nil end end })
end

-- The player.
local BROADCAST, BAG, AURAS = {}, {}, {}
local ITEMS = {}
local function make_item(entry, class, quality)
    local it = object({ entry = entry, affixes = {},
        GetEntry = function() return entry end, GetClass = function() return class end,
        GetQuality = function() return quality end, GetRequiredLevel = function() return 10 end,
        GetName = function() return "Item" .. entry end, GetGUID = function() return "item" .. entry end })
    it.AddAffix = function(self, id) self.affixes[#self.affixes + 1] = id; return #self.affixes - 1 end
    ITEMS["item" .. entry] = it
    return it
end
local player = object({
    GetGUID = function() return 42 end, GetGUIDLow = function() return 42 end,
    GetLevel = function() return 20 end, IsAlive = function() return true end,
    SendBroadcastMessage = function(_, s) BROADCAST[#BROADCAST + 1] = s end,
    GetItemCount = function(_, entry) return BAG[entry] or 0 end,
    AddItem = function(_, entry, n) BAG[entry] = (BAG[entry] or 0) + n; return make_item(entry, 4, 2) end,
    GetItemByGUID = function(_, g) return ITEMS[g] end,
    RemoveAura = function(_, id) AURAS[id] = nil end,
    GetX = function() return 0 end, GetY = function() return 0 end, GetZ = function() return 0 end,
    GetAngle = function() return 0 end,
})
function GetPlayerByGUID() return player end
function GetPlayersInWorld() return { player } end

-- The creature.
local jumps, moves, emotes = {}, {}, {}
local creature = object({
    scale = 1, max = 1000, health = 1000, pct = 100, combat = false, alive = true,
    GetGUID = function() return 777 end, GetEntry = function() return 299 end,
    GetName = function() return "Young Wolf" end, GetLevel = function() return 18 end,
    GetMapId = function() return 0 end, GetInstanceId = function() return 0 end,
    evading = false, rooted = false,
    GetCreatureType = function() return 1 end, GetNPCFlags = function() return 0 end,
    GetUnitFlags = function() return 0 end, GetRank = function() return 0 end,
    IsDungeonBoss = function() return false end, IsWorldBoss = function() return false end,
    GetOwner = function() return nil end,
    IsWithinLoS = function() return true end,
    GetX = function() return 10 end, GetY = function() return 0 end, GetZ = function() return 0 end,
    GetRelativePoint = function(_, d, a) return d * math.cos(a), d * math.sin(a), 0 end,
    GetDistance = function() return 5 end,
    GetHomePosition = function() return 10, 0, 0, 0 end,
    GetPlayersInRange = function() return { player } end,
})
creature.IsAlive = function(self) return self.alive end
creature.IsInCombat = function(self) return self.combat end
creature.GetScale = function(self) return self.scale end
creature.SetScale = function(self, s) self.scale = s end
creature.GetMaxHealth = function(self) return self.max end
creature.SetMaxHealth = function(self, v) self.max = v end
creature.GetHealth = function(self) return self.health end
creature.SetHealth = function(self, v) self.health = v end
creature.GetHealthPct = function(self) return self.pct end
creature.MoveJump = function(_, ...) jumps[#jumps + 1] = { ... } end
creature.MoveTo = function(_, ...) moves[#moves + 1] = { ... } end
creature.IsInEvadeMode = function(self) return self.evading end
creature.IsRooted = function(self) return self.rooted end
local homed = 0
creature.MoveHome = function() homed = homed + 1 end
creature.PerformEmote = function(_, e) emotes[#emotes + 1] = e end
creature.AddAura = function(_, id, target) AURAS[id] = target; return { SetDuration = function(_, ms) AURAS.ms = ms end } end
creature.GetAngle = function() return math.pi end
player.GetCreaturesInRange = function() return { creature } end
function GetMapById() return object({ GetWorldObject = function() return creature end }) end

RUSTWRATH_SOULS = { is_on = function(p) return p == player end }
RUSTWRATH_ALCHEMY_DATA = { catalysts = {
    { entry = 5001, rarity = "rare", new = true }, { entry = 5002, rarity = "legendary", new = true },
    { entry = 5003, rarity = "rare", new = false } } }
RUSTWRATH_RANDOM_ENCHANTS = { pick = function(item, tier) return 3000 + tier end }

-- A scripted random: queue values, then fall back to the real one.
local RANDOM = {}
local real_random = math.random
math.random = function(a, b)
    if #RANDOM > 0 then
        local v = table.remove(RANDOM, 1)
        if a == nil then return v end
        return a + math.floor(v * ((b or a) - a + 0.999))
    end
    if a == nil then return real_random() end
    return real_random(a, b)
end

dofile(arg and arg[1] or "rustwrath_souls_bosses.lua")
local H = RUSTWRATH_SOULS_BOSSES
assert(RUSTWRATH_SOULS.boss == H, "hooks handed to the souls script")
local K = H.K

-- 1. An unlucky roll leaves the creature alone and remembers it.
RANDOM = { 0.99 }
TICKS[1]()
assert(not H.promoted["777"], "no promotion on a high roll")
TICKS[1]()
assert(creature.scale == 1, "rolled once per life")

-- 2. A boss roll: bigger, tougher, a route, an announcement and a moveset.
local p = H.promote(creature, "boss", { affixes = {} })
assert(creature.scale == 1.5 and creature.max == 4000 and creature.health == 4000, "boss body")
assert(p.roams and not p.route, "boss roams; its loop is laid out at home")
assert(BROADCAST[#BROADCAST]:find("Young Wolf prowls to the north%."), "announced")
assert(#p.moves == 3 and #p.combos == 2, "boss moveset: " .. #p.moves .. " moves, " .. #p.combos .. " combos")
local categories = {}
for _, move in ipairs(p.moves) do
    local c = K.MOVES[move].category
    assert(not categories[c], "one move per category")
    categories[c] = true
end
-- It roams out of combat, one MoveTo per leg.
TICKS[1]()
assert(p.route and #p.route == K.ROUTE_POINTS, "loop laid out at home")
assert(#moves == 1 and moves[1][1] == K.ROUTE_MOVE_ID, "walks its route")
TICKS[1]()
assert(#moves == 1, "no second MoveTo while the leg is under way")

-- 3. Adopt: stance grows with the tier.
local m = { stance = 100, stance_max = 100 }
H.adopt(creature, m)
assert(m.stance_max == 300 and m.stance == 300, "boss stance x3")

-- 4. Plans: a combo opens, then its blows follow with gaps; the last has none.
p.moves = { "shockwave" }
RANDOM = { 0.99, 0.0, 0.0 } -- no special, combo yes, the first combo
local plan = H.plan(creature, m, player, NOW)
assert(plan.gap_ms and plan.kind == p.combos[1][1].kind, "combo opener")
local blows = 1
while p.combo_left do
    plan = H.plan(creature, m, player, NOW)
    blows = blows + 1
end
assert(blows == #p.combos[1] and plan.gap_ms == nil, "combo runs out: " .. blows)
-- A special in reach, then its cooldown.
RANDOM = { 0.0 }
plan = H.plan(creature, m, player, NOW)
assert(plan.special == "shockwave" and plan.kind == "slam" and plan.reach == 4, "shockwave")
RANDOM = { 0.0, 0.99 }
plan = H.plan(creature, m, player, NOW)
assert(plan.special == nil, "shockwave on cooldown")
assert(plan.weight == K.TIERS.boss.damage, "plain blow carries the tier's damage")

-- 5. Phases: below 60 % the boss roars, refills stance, speeds up and learns a combo.
m.stance = 10
creature.pct = 50
RANDOM = { 0.99, 0.99 }
local combos = #p.combos
H.plan(creature, m, player, NOW)
assert(p.phase == 1 and m.stance == m.stance_max, "phase 2 refills stance")
assert(#p.combos == combos + 1, "phase 2 learns a combo")
assert(emotes[#emotes] == K.EMOTE_ONESHOT_ROAR, "roars")
assert(math.abs(p.windup - K.TIERS.boss.windup * 0.85) < 1e-6, "faster windups")
creature.pct = 20
RANDOM = { 0.99, 0.99 }
H.plan(creature, m, player, NOW)
assert(p.phase == 2 and math.abs(p.damage - K.TIERS.boss.damage * K.PHASES[2].damage) < 1e-6
    and K.PHASES[2].damage > 1, "phase 3 hits harder")

-- 6. A leap from range, then its follow-up slam on landing.
p.moves = { "leap" }
p.close_at = 0
m.next_at = NOW
assert(H.close(creature, "777", m, player, 12, NOW), "leaps in")
assert(#jumps == 1 and m.next_at > NOW, "jumped and waits for the landing")
plan = H.plan(creature, m, player, NOW + 700)
assert(plan.kind == "slam" and plan.special == "leap", "lands with a slam")
assert(not H.close(creature, "777", m, player, 12, NOW + 800), "leap on cooldown")
-- Too close for a closer.
p.close_at = 0
assert(not H.close(creature, "777", m, player, 3, NOW + 900), "no leap at 3 yd")

-- 7. A landed grab stuns (56 "Stun", not 5530 Mace Specialization, which has no aura), and lets go.
assert(K.GRAB_STUN_SPELL == 56, "the grab holds with a real stun aura")
H.landed(creature, m, player, { special = "grab" })
assert(AURAS[K.GRAB_STUN_SPELL] == player, "grab stuns")
run_once()
assert(AURAS.ms == K.GRAB_HOLD_MS, "the grab lets go by its own duration")

-- 8. The kill: body restored, catalysts and gear given, the corpse's spoils run rich.
RANDOM = { 0.0, 0.0, 0.0, 0.0, 0.0 } -- stones; rare and legendary catalyst, each its roll and its pick
EVENTS.p7(7, player, creature)
assert(creature.scale == 1 and creature.max == 1000, "restored on death")
assert(not H.promoted["777"], "forgotten")
run_once()
assert(BAG[5001] == 1 and BAG[5002] == 1 and not BAG[5003], "a rare and a legendary new catalyst")
assert(BAG[4444] == 1, "gear from its loot table")
assert(BAG[K.ENCHANTING_STONE] == K.STONES.boss and K.STONES.boss == 3, "a boss gives three Enchanting Stones")
local gear = ITEMS["item4444"]
assert(#gear.affixes == K.GEAR_AFFIXES and gear.affixes[1] == 3000 + 2 + 3, "gear affixes at quality + rank")
-- Looted weapon: one extra enchant. Looted trade goods: doubled at 60 %.
local sword = make_item(77, 2, 2)
EVENTS.p32(32, player, sword, 1, 777)
run_once()
assert(#sword.affixes == 1, "looted weapon enchanted")
assert(BROADCAST[#BROADCAST]:find("carries the strength of a Tyrant foe", 1, true), BROADCAST[#BROADCAST])
local cloth = make_item(88, 7, 1)
RANDOM = { 0.1 }
EVENTS.p32(32, player, cloth, 2, 777)
run_once()
assert(BAG[88] == 2, "trade goods doubled")
local quest = make_item(99, 12, 1)
EVENTS.p32(32, player, quest, 1, 777)
run_once()
assert(not BAG[99], "quest items never doubled")
-- Without the enchant script the gear still comes, and the message does not boast "0 extra enchants".
local enchants = RUSTWRATH_RANDOM_ENCHANTS
RUSTWRATH_RANDOM_ENCHANTS = nil
H.give_gear(player, creature, 3)
run_once()
assert(BROADCAST[#BROADCAST]:find("The tyrant's spoils", 1, true) and not BROADCAST[#BROADCAST]:find("0 extra", 1, true),
    BROADCAST[#BROADCAST])
RUSTWRATH_RANDOM_ENCHANTS = enchants

-- 8b. What a corpse holds. `rolls` are used in order: green, blue, epic (each only with a chance;
-- a hit is followed by its pick), the random gear, its blue or green.
assert(K.CATALYST.boss[1] + K.CATALYST.boss[2] <= 0.05 and K.CATALYST.elite[1] <= 0.05 and K.STONE_CHANCE <= 0.1,
    "with the charms' second roll nothing is above 10 %")
local function corpse(tier, gold, rolls)
    local c = { money = gold, items = {}, flag = nil }
    creature.GetLoot = function()
        return { IsLooted = function() return c.money == 0 end, GetMoney = function() return c.money end,
            SetMoney = function(_, m) c.money = m end, SetLootOwner = function() c.owner = true end,
            AddItem = function(_, id) c.items[#c.items + 1] = id end }
    end
    creature.SetFlag = function(_, at, flag) c.flag = at == 0x4F and flag end
    creature.alive = true
    H.promote(creature, tier, { affixes = {}, no_escort = true })
    creature.alive = false
    RANDOM = rolls
    EVENTS.p7(7, player, creature)
    c.left = #RANDOM
    RANDOM = {}
    run_once()
    return c
end
-- { item, reference, chance, group, max count, quality, counts }: a green at 3 %, a quest-only
-- green, a blue shared in a group of two at 1 % through a reference.
LOOT_ROWS = {
    creature = { { 7002, 0, 3, 0, 1, 2, 1 }, { 7009, 0, 50, 0, 1, 2, 0 }, { 1, 500, 1, 0, 1, 0, 0 } },
    reference = { { 7003, 0, 0, 1, 1, 3, 1 }, { 7004, 0, 0, 1, 1, 3, 1 } },
}
local NO = 0.999
local c = corpse("rare", 0, { NO, NO, NO })
assert(c.money == (18 * 18 * 0.5 + 18 * 5) * 5 and c.flag == 1 and #c.items == 0, "rare: five times the floor, lootable")
c = corpse("boss", 1000000, { NO, NO, NO })
assert(c.money == 1000000 + 18 * 18 * 2 * 20 and c.flag == nil, "boss: twenty times, capped: " .. c.money)
-- Green 3 %: x5 = 15 %, less the 3 % the core rolled = 12 %; x10 = 27 %; x20 = 57 %.
for tier, extra in pairs({ rare = 0.12, elite = 0.27, boss = 0.57 }) do
    c = corpse(tier, 5, { extra - 0.001, 0.5, NO, NO })
    assert(#c.items == 1 and c.items[1] == 7002, tier .. ": its own green, never the quest item")
    assert(#corpse(tier, 5, { extra + 0.001, NO, NO }).items == 0, tier .. ": the green's chance")
end
-- Blue 1 %: x20 = 20 %, less 1 %.
c = corpse("boss", 5, { NO, 0.189, 0.9, NO })
assert(#c.items == 1 and c.items[1] == 7004, "the group's second blue")
assert(#corpse("boss", 5, { NO, 0.191, NO }).items == 0, "the blue's chance")
-- The random green or blue: 20 %.
assert(corpse("rare", 5, { NO, NO, 0.19, 0.5 }).items[1] == 6002, "a random green")
assert(corpse("rare", 5, { NO, NO, 0.19, 0.2 }).items[1] == 6003, "a random blue")
assert(#corpse("rare", 5, { NO, NO, 0.21 }).items == 0, "four in five times none")
-- An escort's corpse stays as it is.
c = corpse("minion", 5, {})
assert(c.money == 5 and #c.items == 0, "an escort's corpse is not enriched")
-- An expedition far from the player's level: the extras and the Tyrant's gear are for that level.
local old_night = RUSTWRATH_NIGHTFALL
local fitted = 0
RUSTWRATH_NIGHTFALL = { fit_corpse = function() fitted = fitted + 1; return 70 end }
BAG[6003], QUERIES = nil, {}
c = corpse("boss", 5, { 0.1, NO, NO, NO })
assert(fitted == 1 and c.items[1] == 6002, "a green of the player's level, not the creature's own")
local asked = false
for _, q in ipairs(QUERIES) do asked = asked or q:find("BETWEEN 65 AND 70", 1, true) ~= nil end
assert(asked, "for level 70")
assert(BAG[6003] == 1, "the Tyrant's gear too: a blue for the level")
RUSTWRATH_NIGHTFALL = old_night
LOOT_ROWS, creature.GetLoot = nil, nil
-- A stone found in the corpse is never doubled.
local stone = make_item(K.ENCHANTING_STONE, 0, 2)
corpse("boss", 0, {})
local stones_before = BAG[K.ENCHANTING_STONE] -- after the kill's own roll
creature.GetLoot = nil
RANDOM = { 0.0 }
EVENTS.p32(32, player, stone, 1, 777)
run_once()
assert(BAG[K.ENCHANTING_STONE] == stones_before, "no second stone")
RANDOM = {}

-- 9. A reload hands everything back.
creature.alive = true
H.promote(creature, "elite")
assert(creature.scale == 1.3, "elite body")
EVENTS.s16(16)
assert(creature.scale == 1 and creature.max == 1000, "restored on reload")
assert(RUSTWRATH_SOULS.boss == nil, "hooks withdrawn on reload")

-- 10. Vendors, critters and DB bosses never roll.
creature.GetNPCFlags = function() return 128 end
RUSTWRATH_SOULS.boss = H
H.promoted["777"] = nil
RANDOM = { 0.0 }
TICKS[1]()
assert(not H.promoted["777"], "a vendor is never promoted")
creature.GetNPCFlags = function() return 0 end

-- 11. A creature already fighting is not promoted (it would heal), and may roll after the fight.
creature.combat = true
RANDOM = { 0.0 }
TICKS[1]()
assert(not H.promoted["777"] and creature.scale == 1, "no promotion mid-fight")
creature.combat = false
RANDOM = { 0.0 }
TICKS[1]()
assert(H.promoted["777"] and H.promoted["777"].tier == "boss", "rolls once the fight is over")

-- 12. A new body from the core (respawned between scans) drops the record without touching it;
-- a scale effect mid-fight does not.
p = H.promoted["777"]
creature.combat = true
creature.scale = 0.8
TICKS[1]()
assert(H.promoted["777"] == p, "a shrink mid-fight keeps the promotion")
creature.combat = false
creature.scale, creature.max = 1, 1000
TICKS[1]()
assert(not H.promoted["777"] and creature.scale == 1 and creature.max == 1000, "new life left alone")

-- 13. Roaming: held while it fights or walks home, resumed a while after.
p = H.promote(creature, "boss")
TICKS[1]()
local walked = #moves
creature.evading = true
TICKS[1]()
assert(#moves == walked and p.held, "no MoveTo while it walks home")
creature.evading = false
TICKS[1]()
assert(#moves == walked, "waits at home first")
NOW = NOW + K.ROUTE_RESUME_MS
TICKS[1]()
assert(#moves == walked + 1, "resumes its loop")

-- 14. Closers: never out of a root, never up a cliff.
p.moves = { "leap", "charge" }
p.close_at = 0
creature.rooted = true
assert(not H.close(creature, "777", m, player, 12, NOW), "no jump out of a root")
creature.rooted = false
p.close_at = 0
player.GetZ = function() return 20 end
assert(not H.close(creature, "777", m, player, 12, NOW), "no jump up a cliff")
player.GetZ = function() return 0 end

-- 15. The scan asks the souls script for its players; the world list is not walked.
GetPlayersInWorld = function() error("walked every player") end
RUSTWRATH_SOULS.players = function() return { player } end
TICKS[1]()

-- 16. A reload sends a roamer out of a fight home.
EVENTS.s16(16)
assert(homed == 1 and creature.scale == 1, "roamer sent home and restored")

-- 17. Looks: a tier mark and an affix ring every 4 s, telegraphs for specials, all cleared on death.
local SFX = {}
RUSTWRATH_SFX = {}
for _, fn in ipairs({ "ring", "ring_on", "mark", "strand", "burst", "burst_at", "off" }) do
    RUSTWRATH_SFX[fn] = function(id, ...) SFX[#SFX + 1] = { fn = fn, id = id, args = { ... } } end
end
local function drawn(fn, pred)
    for _, c in ipairs(SFX) do
        if c.fn == fn and (not pred or pred(c)) then return c end
    end
end
creature.GetCreaturesInRange = function() return {} end
RUSTWRATH_SOULS.boss = H
player.GetX, player.GetY = function() return 10 end, function() return -10 end -- the wolf: 10 yd west
p = H.promote(creature, "boss", { affixes = { "storm" } })
player.GetX, player.GetY = function() return 0 end, function() return 0 end
assert(p.affixes[1] == "storm", "a bounty can fix the affixes")
assert(BROADCAST[#BROADCAST]:find("hulking storm%-wreathed Young Wolf prowls to the west%."), "affix and direction in the announcement")
TICKS[1]()
local mark = drawn("mark")
assert(mark and mark.id == "pc:777:tier" and mark.args[2] == "FF8000", "boss mark")
assert(drawn("ring_on", function(c) return c.args[3] == K.AFFIXES.storm.colour end), "affix ring")
local seen = #SFX
NOW = NOW + 1000
TICKS[1]()
for i = seen + 1, #SFX do assert(SFX[i].fn ~= "mark", "marks every 4 s, not every scan") end
H.started(creature, m, player, { special = "shockwave", reach = 6 }, 900)
local ring = drawn("ring", function(c) return c.id == "pc:777:shockwave" end)
assert(ring and ring.args[5] == 6 and ring.args[6] == "FF2020" and math.abs(ring.args[7] - 0.9) < 1e-6,
    "shockwave ring for the windup")
p.moves = { "leap" }
p.close_at = 0
assert(H.close(creature, "777", m, player, 12, NOW), "leaps")
ring = drawn("ring", function(c) return c.id == "pc:777:leap" end)
assert(ring and ring.args[5] == K.LEAP_RING_YARDS, "landing ring")
local ids = {}
for _, c in ipairs(SFX) do if c.fn ~= "off" then ids[c.id] = true end end
EVENTS.p7(7, player, creature)
for _, c in ipairs(SFX) do if c.fn == "off" then ids[c.id] = nil end end
assert(next(ids) == nil, "every look cleared on death: " .. tostring(next(ids)))
run_once()

-- 18. Escort packs: recruited by kind and faction, kept on re-promotion, scatter, enrage.
local WORLD = { [777] = creature }
function GetMapById() return object({ GetWorldObject = function(_, g) return WORLD[g] end }) end
local function make_mob(guid, faction)
    local c = object({ scale = 1, max = 500, health = 500, combat = false, alive = true,
        follows = 0, fled = 0, attacked = 0 })
    c.GetGUID = function() return guid end
    c.GetName = function() return "Pack Wolf" end
    c.GetEntry = function() return 299 end
    c.GetLevel = function() return 18 end
    c.GetCreatureType = function() return 1 end
    c.GetFaction = function() return faction end
    c.IsAlive = function(self) return self.alive end
    c.IsInCombat = function(self) return self.combat end
    c.GetScale = function(self) return self.scale end
    c.SetScale = function(self, s) self.scale = s end
    c.GetMaxHealth = function(self) return self.max end
    c.SetMaxHealth = function(self, v) self.max = v end
    c.GetHealth = function(self) return self.health end
    c.SetHealth = function(self, v) self.health = v end
    c.MoveFollow = function(self) self.follows = self.follows + 1 end
    c.MoveFleeing = function(self) self.fled = self.fled + 1 end
    c.AttackStart = function(self) self.attacked = self.attacked + 1 end
    WORLD[guid] = c
    return c
end
creature.GetFaction = function() return 14 end
creature.alive = true
local w1, w2, w3, w4 = make_mob(801, 14), make_mob(802, 14), make_mob(803, 7), make_mob(804, 14)
creature.GetCreaturesInRange = function() return { w1, w2, w3, w4 } end
local lead = H.promote(creature, "elite", { affixes = {} })
assert(H.promoted["801"] and H.promoted["801"].tier == "minion" and H.promoted["802"], "two escorts")
assert(not H.promoted["803"] and not H.promoted["804"], "other faction skipped; an elite takes two")
assert(w1.follows == 1 and w2.follows == 1, "escorts follow the leader")
assert(w1.scale == 1.1 and w1.max == 750, "escort body")
lead = H.promote(creature, "elite", { affixes = {} })
local pack = 0
for _ in pairs(lead.minions) do pack = pack + 1 end
assert(pack == 2 and not H.promoted["804"], "re-promotion keeps its pack: " .. pack)
creature.GetVictim = function() return player end
H.adopt(creature, { stance = 100, stance_max = 100 })
assert(w1.attacked == 1 and w2.attacked == 1, "the pack joins the fight")
creature.GetVictim = nil
EVENTS.p7(7, player, creature)
assert(w1.fled == 1 and w2.fled == 1, "escorts scatter when the leader dies")
assert(math.abs(H.promoted["801"].damage - K.TIERS.minion.damage * K.SCATTER_DAMAGE) < 1e-6
    and not H.promoted["801"].leader, "and fight on weaker, alone")
run_once()
creature.alive = true
local w5, w6 = make_mob(805, 14), make_mob(806, 14)
creature.GetCreaturesInRange = function() return { w5, w6 } end
lead = H.promote(creature, "elite", { affixes = {} })
local windup0, damage0 = lead.windup, lead.damage
local bag0, stones0 = BAG[5001] or 0, BAG[K.ENCHANTING_STONE] or 0
w5.alive = false
EVENTS.p7(7, player, w5)
assert(lead.windup == windup0, "one escort down: no enrage yet")
w6.alive = false
EVENTS.p7(7, player, w6)
run_once()
assert(math.abs(lead.windup - windup0 * K.PACK_ENRAGE.windup) < 1e-6
    and math.abs(lead.damage - damage0 * K.PACK_ENRAGE.damage) < 1e-6, "enraged by the loss of its pack")
assert(BROADCAST[#BROADCAST]:find("enraged by the loss of its pack"), "told")
assert((BAG[5001] or 0) == bag0, "escorts drop no catalyst")
assert((BAG[K.ENCHANTING_STONE] or 0) == stones0, "escorts drop no stones")
-- A bounty's mark survives the kill for the bounty script to read.
creature.alive = true
creature.GetCreaturesInRange = function() return {} end
lead = H.promote(creature, "boss", { affixes = {} })
lead.bounty = 5001
EVENTS.p7(7, player, creature)
local spoil = H.killed("777")
assert(spoil and spoil.bounty == 5001 and spoil.promoted == "boss", "kill remembers the bounty")
run_once()

-- 19. Affixes.
local DEALT = {}
creature.DealDamage = function(_, target, amount, _, school)
    DEALT[#DEALT + 1] = { target = target, amount = amount, school = school }
end
player.GetMaxHealth = function() return 1000 end
player.GetMapId = function() return 0 end
player.GetInstanceId = function() return 0 end
player.GetX = function() return 10 end
-- Every hold is an aura with a duration of its own: nothing is left for a Lua timer to undo.
local until_at = {}
local function on_for(spell) return (until_at[spell] or 0) - NOW end
local function add_aura(_, spell, target)
    AURAS[spell], until_at[spell] = target, NOW + 5000
    return { SetDuration = function(_, ms) until_at[spell] = NOW + ms end }
end
player.AddAura, creature.AddAura = add_aura, add_aura
player.SetRooted = function() error("a root no aura ends") end
local ROOT = K.ROOT_SPELL
local function fresh(affix)
    EVENTS.s16(16)
    RUSTWRATH_SOULS.boss = H
    creature.alive, creature.combat, creature.pct = true, true, 100
    creature.GetCreaturesInRange = function() return {} end
    SFX, DEALT = {}, {}
    return H.promote(creature, "elite", { affixes = { affix } })
end
-- Burning: a patch at its feet, then fire for whoever stands in it.
p = fresh("burning")
TICKS[1]()
assert(drawn("ring", function(c) return c.args[6] == K.AFFIXES.burning.colour end), "fire patch drawn")
NOW = NOW + 1000
TICKS[1]()
assert(DEALT[1] and DEALT[1].target == player and DEALT[1].amount == math.floor(1000 * K.AFFIXES.burning.pct)
    and DEALT[1].school == 2, "the patch burns")
-- Patches stacked where it stands burn once a second, not once per patch.
NOW = NOW + K.AFFIXES.burning.every_max_ms - 1000 -- the first patch still burns
TICKS[1]()
NOW = NOW + 1000
local live_patches = 0
for _, patch in pairs(p.patches) do if NOW < patch.until_at then live_patches = live_patches + 1 end end
assert(live_patches == 2, "two patches burning: " .. live_patches)
DEALT = {}
TICKS[1]()
assert(#DEALT == 1, "overlapping patches burn once: " .. #DEALT)
-- Storm: a ring under the player, then a bolt if still inside.
p = fresh("storm")
TICKS[1]()
assert(drawn("ring", function(c) return c.args[6] == K.AFFIXES.storm.colour end), "storm marks the player")
run_once()
assert(DEALT[1] and DEALT[1].amount == 80 and DEALT[1].school == 3, "lightning hits the player still inside")
NOW = NOW + 13000
TICKS[1]()
player.GetX = function() return 20 end
DEALT = {}
run_once()
assert(#DEALT == 0, "dodged by stepping out")
player.GetX = function() return 10 end
-- Vampiric: drinks a share of each landed blow.
p = fresh("vampiric")
creature.health = 1000
H.landed(creature, m, player, {}, 200)
assert(creature.health == 1050, "drinks 25 % of the blow")
-- Frozen: blows chill; death leaves a frost ring that roots after its fuse, then lets go.
p = fresh("frozen")
H.landed(creature, m, player, {}, 100)
assert(AURAS[K.AFFIXES.frozen.slow_spell] == player
    and on_for(K.AFFIXES.frozen.slow_spell) == K.AFFIXES.frozen.slow_ms, "chilled")
H.landed(creature, m, player, { special = "grab" }, 100)
assert(on_for(K.GRAB_STUN_SPELL) == K.GRAB_HOLD_MS, "held by the grab")
creature.alive = false
EVENTS.p7(7, player, creature)
assert(drawn("ring", function(c) return c.args[5] == K.AFFIXES.frozen.radius end), "frost ring at death")
run_once()
assert(AURAS[ROOT] == player and on_for(ROOT) == K.AFFIXES.frozen.root_ms, "rooted after the fuse")
run_once()
AURAS[ROOT] = nil
-- A frost ring in another instance of the map roots nobody here.
creature.GetInstanceId = function() return 5 end
creature.alive = true
H.promote(creature, "elite", { affixes = { "frozen" } })
creature.alive = false
EVENTS.p7(7, player, creature)
run_once()
assert(not AURAS[ROOT], "another instance's ring")
creature.GetInstanceId = function() return 0 end
run_once()
-- Warded: at half health a ward absorbs, then ends with a burst.
p = fresh("warded")
creature.pct, creature.health = 45, 1100
TICKS[1]()
assert(p.ward_until, "ward raised at half health")
creature.health = 900
TICKS[1]()
assert(creature.health == 1100, "the ward absorbs")
NOW = NOW + K.AFFIXES.warded.ms
SFX = {}
TICKS[1]()
assert(not p.ward_until and drawn("burst"), "the ward ends with a burst")
-- A reload defuses a storm in flight.
p = fresh("storm")
TICKS[1]()
EVENTS.s16(16)
run_once()
assert(#DEALT == 0, "a reload defuses the storm")

-- Nightfall expeditions: an instance's rules, health_mult, no_roam, base health and the Sigil hook.
local function count_keys(t)
    local n = 0
    for _ in pairs(t or {}) do n = n + 1 end
    return n
end
local function fresh_creature(guid, instance)
    for k in pairs(H.promoted) do H.promoted[k] = nil end -- the mock has one creature object for every record
    creature.GetGUID = function() return guid end
    WORLD[guid] = creature
    creature.GetInstanceId = function() return instance end
    creature.alive, creature.combat, creature.pct = true, false, 100
    creature.scale, creature.max, creature.health = 1, 1000, 1000
end
local sigils = {}
RUSTWRATH_NIGHTFALL = {
    rules = { ["0:7"] = { chance = { rare = 1, elite = 0, boss = 0 }, min_affixes = 1, health_mult = 2 } },
    base_health = { ["781"] = 500 },
    on_promoted_kill = function(pl, tier) sigils[#sigils + 1] = tier end,
}
fresh_creature(778, 7)
RANDOM = { 0.5 }
TICKS[1]()
local nr = H.promoted["778"]
assert(nr and nr.tier == "rare", "the run's chance promotes")
assert(#nr.affixes >= 1, "the run's affix floor")
assert(creature.max == 3000, "the run's health multiplier: " .. tostring(creature.max))
fresh_creature(779, 8)
RANDOM = { 0.5 }
TICKS[1]()
assert(not H.promoted["779"], "another instance keeps the world chance")
fresh_creature(780, 9)
nr = H.promote(creature, "boss", { affixes = {}, health_mult = 2, no_roam = true, no_escort = true })
assert(creature.max == 8000, "health_mult option: " .. tostring(creature.max))
assert(not nr.roams, "no_roam")
creature.alive = false
EVENTS.p7(7, player, creature)
run_once()
assert(#sigils == 1 and sigils[1] == "boss", "the Sigil hook on a Tyrant kill")
fresh_creature(781, 9)
creature.max = 600
H.promote(creature, "rare", { affixes = {} })
assert(creature.max == 750, "promoted from the expedition's base health: " .. tostring(creature.max))
creature.alive = false
EVENTS.p7(7, player, creature)
run_once()
assert(creature.max == 500, "restored to the base health")
assert(#sigils == 1, "no Sigil roll for a Hardened kill")
-- AutoBalance gives a promoted creature a new pool when the party size changes (same body, same
-- scale): the tier and the run's multiplier go back on top of the new pool, health kept as a share.
fresh_creature(782, 9)
nr = H.promote(creature, "boss", { affixes = {}, health_mult = 2, no_roam = true, no_escort = true })
assert(creature.max == 8000, "boss pool before the re-pool")
creature.max, creature.health = 1500, 1500
TICKS[1]()
assert(H.promoted["782"] == nr, "a re-pool keeps the promotion")
assert(creature.max == 12000 and creature.health == 12000, "re-pooled out of combat: " .. creature.max .. "/" .. creature.health)
creature.combat = true
creature.max, creature.health = 1000, 500
TICKS[1]()
assert(creature.max == 8000 and creature.health == 4000, "re-pooled mid-fight keeps the share: " .. creature.max .. "/" .. creature.health)
creature.combat = false
creature.alive = false
EVENTS.p7(7, player, creature)
run_once()
assert(creature.max == 1000, "restored to AutoBalance's latest pool: " .. tostring(creature.max))
-- An escort in a run takes the run's health but never its affix floor (no fire from every wolf).
fresh_creature(783, 7)
nr = H.promote(creature, "minion", { leader = "1" })
assert(#nr.affixes == 0, "escort without affixes in a run: " .. #nr.affixes)
RUSTWRATH_NIGHTFALL = nil

-- A Tyrant rolled inside a dungeon instance holds its post: a loop there drags it through other packs.
fresh_creature(785, 3)
nr = H.promote(creature, "boss", { affixes = {}, no_escort = true })
assert(not nr.roams, "no roaming in an instance")

-- A re-promotion keeps no more escorts than the new tier leads; a rare leads none.
fresh_creature(784, 0)
creature.GetCreaturesInRange = function()
    return { make_mob(811, 14), make_mob(812, 14), make_mob(813, 14) }
end
nr = H.promote(creature, "boss", { affixes = {}, no_roam = true })
assert(count_keys(nr.minions) == 3, "a boss leads three")
creature.GetCreaturesInRange = function() return {} end
nr = H.promote(creature, "elite", { affixes = {} })
assert(count_keys(nr.minions) == 2, "an elite keeps two: " .. count_keys(nr.minions))
local loose = 0
for _, g in ipairs({ "811", "812", "813" }) do
    if H.promoted[g] and not H.promoted[g].leader then loose = loose + 1 end
end
assert(loose == 1, "the third goes its own way: " .. loose)
nr = H.promote(creature, "rare", { affixes = {} })
for _, g in ipairs({ "811", "812", "813" }) do
    assert(not (H.promoted[g] and H.promoted[g].leader), "a rare leads no escort: " .. g)
end

-- Every tier is announced in the open world, with its word and direction; escorts are not, and in
-- a dungeon (a Nightfall run promotes many) only a Tyrant is.
fresh_creature(786, 0)
local told = #BROADCAST
H.promote(creature, "elite", { affixes = { "burning" }, no_escort = true })
assert(#BROADCAST == told + 1 and BROADCAST[#BROADCAST]:find("A dread burning Young Wolf stalks "), BROADCAST[#BROADCAST])
fresh_creature(787, 0)
H.promote(creature, "rare", { affixes = {} })
assert(BROADCAST[#BROADCAST]:find("A hardened Young Wolf lurks "), BROADCAST[#BROADCAST])
fresh_creature(788, 3)
told = #BROADCAST
H.promote(creature, "rare", { affixes = {} })
assert(#BROADCAST == told, "a rare in a dungeon is not announced")
fresh_creature(789, 0)
told = #BROADCAST
H.promote(creature, "minion", { affixes = {} })
assert(#BROADCAST == told, "an escort is not announced")

-- Marks reach every Souls player out to the scan range, each sent to the player by name (the
-- looks script alone reaches 80 yd).
SFX = {}
fresh_creature(790, 0)
p = H.promote(creature, "elite", { affixes = { "storm" }, no_escort = true })
NOW = NOW + 10000
TICKS[1]()
local tier_mark = drawn("mark", function(c) return c.id == "pc:790:tier" end)
assert(tier_mark and tier_mark.args[4] == player, "the tier mark is sent to the player by name")
assert(drawn("ring_on", function(c) return c.id == "pc:790:affix1" and c.args[6] == player end),
    "affix rings too")

-- A pet or totem killing blow (PLAYER_EVENT_ON_PET_KILL 58, owner and killed) counts as the owner's.
assert(EVENTS.p58 and EVENTS.p58 == EVENTS.p7, "pet and totem kills give the spoils")

print("souls_bosses_test: ok")
