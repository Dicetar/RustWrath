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
    if sql:find("`lootid`") then value = 900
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
creature.AddAura = function(_, id, target) AURAS[id] = target; return {} end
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
local p = H.promote(creature, "boss")
assert(creature.scale == 1.5 and creature.max == 4000 and creature.health == 4000, "boss body")
assert(p.roams and not p.route, "boss roams; its loop is laid out at home")
assert(BROADCAST[#BROADCAST]:find("Young Wolf prowls"), "announced")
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
assert(p.phase == 2 and math.abs(p.damage - K.TIERS.boss.damage * 1.2) < 1e-6, "phase 3 hits harder")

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
assert(AURAS[K.GRAB_STUN_SPELL] == nil, "grab lets go")

-- 8. The kill: body restored, catalysts and gear given, the corpse's spoils run rich.
RANDOM = { 0.0, 0.0, 0.0, 0.0 } -- rare and legendary catalyst, each its roll and its pick
EVENTS.p7(7, player, creature)
assert(creature.scale == 1 and creature.max == 1000, "restored on death")
assert(not H.promoted["777"], "forgotten")
run_once()
assert(BAG[5001] == 1 and BAG[5002] == 1 and not BAG[5003], "a rare and a legendary new catalyst")
assert(BAG[4444] == 1, "gear from its loot table")
local gear = ITEMS["item4444"]
assert(#gear.affixes == K.GEAR_AFFIXES and gear.affixes[1] == 3000 + 2 + 3, "gear affixes at quality + rank")
-- Looted weapon: one extra enchant. Looted trade goods: doubled at 60 %.
local sword = make_item(77, 2, 2)
EVENTS.p32(32, player, sword, 1, 777)
run_once()
assert(#sword.affixes == 1, "looted weapon enchanted")
local cloth = make_item(88, 7, 1)
RANDOM = { 0.1 }
EVENTS.p32(32, player, cloth, 2, 777)
run_once()
assert(BAG[88] == 2, "trade goods doubled")
local quest = make_item(99, 12, 1)
EVENTS.p32(32, player, quest, 1, 777)
run_once()
assert(not BAG[99], "quest items never doubled")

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

print("souls_bosses_test: ok")
