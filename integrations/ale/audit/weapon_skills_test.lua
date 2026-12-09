-- Mock-world test for rustwrath_weapon_skills.lua: data, formulas, rolls and the on-roll hook.
-- Run:  python run_lua_test.py weapon_skills_test.lua ../rustwrath_weapon_skills.lua
local LOG = {}
function PrintInfo(s) LOG[#LOG + 1] = s end
local HANDLERS = {}
function RegisterPlayerEvent(ev, fn) HANDLERS[ev] = HANDLERS[ev] or {}; table.insert(HANDLERS[ev], fn) end
function CreateLuaEvent(fn) fn() end
function CharDBQuery() return nil end
function WorldDBQuery() return nil end
-- the movesets script is not loaded: stand in for its group lookup
function rw_weapon_group(item) return item.group end

local function player(t)
    local p = { guid = t.guid or 1 }
    function p:GetLevel() return t.level or 1 end
    function p:GetStat(i) return (t.stats or {})[i] or 0 end
    function p:GetGUIDLow() return self.guid end
    return p
end
local function item(t) return t end

dofile(arg[1])
local W = RUSTWRATH_WEAPON_SKILLS
assert(W, "global missing")
assert(rw_weapon_traits_on_roll and rw_weapon_traits_on_roll.weapon_skills, "hook missing")

assert(W.expected_stat(80) == 740)
assert(W.skill_cost(900, 80) == 72 + 1 + 16)           -- 89
assert(W.skill_cost(0, 1) == 1)
assert(math.abs(W.mana_bonus(1617) - 1.1617) < 1e-9)
-- level 80, Int 0: flat 30 % arcane; Int 1110 (ratio 1.5): capped 45 %
local p = player{ level = 80, stats = { [3] = 0 } }
local m, share, school = W.attune_split(p, 4); assert(m == 1 and share == 0.30 and school == 6)
p = player{ level = 80, stats = { [3] = 1110 } }
m, share = W.attune_split(p, 4); assert(math.abs(share - 0.45) < 1e-9)
p = player{ level = 80, stats = { [0] = 740 } }
m, share, school = W.attune_split(p, 1); assert(math.abs(m - 1.10) < 1e-9 and share == 0 and school == nil)
m = W.attune_split(p, 0); assert(m == 1)
m, share, school = W.attune_split(p, 3); assert(math.abs(m - 1.05) < 1e-9 and share == 0)
m, share, school = W.attune_split(p, 9); assert(m == 1 and share == 0 and school == nil)
assert(W.fits(2, "blades-2h") and not W.fits(2, "dagger"))
assert(W.fits(13, "held-offhand") and not W.fits(13, "poles"))
for _ = 1, 200 do local id = W.roll_skill("dagger", false); assert(W.fits(id, "dagger")) end
for _ = 1, 50 do assert(W.SKILLS[W.roll_skill("poles", true)].kind == "named") end
for id, a in pairs(W.ATTUNEMENTS) do assert(type(a.stats) == "table") end
assert(W.ATTUNEMENTS[8].stats[1] == 1 and W.ATTUNEMENTS[3].stats[2] == 1)

-- every group has both kinds of skill; rolls stay in range
for g in pairs(W.SKILLS[1].groups) do
    assert(W.SKILLS[W.roll_skill(g, true)].kind == "named", g)
    assert(W.SKILLS[W.roll_skill(g, false)], g)
end
local counts = {}
for _ = 1, 20000 do local id = W.roll_attunement(); counts[id] = (counts[id] or 0) + 1 end
for id in pairs(counts) do assert(W.ATTUNEMENTS[id]) end
assert(counts[0] > 11000 and counts[0] < 13000, "standard ~60%")
assert(counts[1] > 1900 and counts[1] < 2800, "heavy ~11.67%")
for id = 4, 10 do assert(counts[id] and counts[id] > 0, "named " .. id) end
for id = 4, 10 do assert(W.STONE_POOLS["attunement:" .. id].types[1]) end
for id = 6, 13 do assert(W.STONE_POOLS["skill:" .. id].text) end

-- on-roll hook sets both columns on a grouped weapon
local row = { skill = 0, attunement = 0 }
rw_weapon_traits_on_roll.weapon_skills(p, item{ group = "poles" }, row, 0)
assert(row.skill > 0 and W.fits(row.skill, "poles"))
-- a recent promoted kill forces a named skill; an old one does not
W.recent_promoted_kill[p:GetGUIDLow()] = os.time()
for _ = 1, 30 do
    row = {}
    rw_weapon_traits_on_roll.weapon_skills(p, item{ group = "poles" }, row, 0)
    assert(W.SKILLS[row.skill].kind == "named")
end
W.recent_promoted_kill[p:GetGUIDLow()] = os.time() - 500
local common = 0
for _ = 1, 100 do
    row = {}
    rw_weapon_traits_on_roll.weapon_skills(p, item{ group = "poles" }, row, 0)
    if W.SKILLS[row.skill].kind == "common" then common = common + 1 end
end
assert(common > 70)
-- no group: row untouched
row = { skill = 0, attunement = 0 }
rw_weapon_traits_on_roll.weapon_skills(p, item{}, row, 0)
assert(row.skill == 0 and row.attunement == 0)

-- Task 4: catalog rows, promoted kills, named stones, backfill ---------------------------------
local SENT, SQL = {}, {}
function rw_native_send_row(pl, kind, id, fields) SENT[#SENT + 1] = { kind = kind, id = id, fields = fields } end
function CharDBExecute(s) SQL[#SQL + 1] = s end
local ROWS, RESENT = {}, {}
function rw_weapon_traits(guid) return ROWS[guid] end
function rw_weapon_traits_send(pl, it) RESENT[#RESENT + 1] = it:GetGUIDLow() end
local function count(kind) local n = 0 for _, r in ipairs(SENT) do if r.kind == kind then n = n + 1 end end return n end

local NEXT_GUID, GIVEN, MSGS = 5000, {}, {}
local function full_player(held)
    local pl = player{ level = 80, guid = 7 }
    function pl:GetGUID() return 7 end
    function pl:GetItemByPos(bag, slot) if bag == 255 then return held[slot] end end
    function pl:AddItem(entry, n)
        NEXT_GUID = NEXT_GUID + 1
        GIVEN[#GIVEN + 1] = { entry = entry, guid = NEXT_GUID }
        return { GetGUIDLow = function() return NEXT_GUID end }
    end
    function pl:SendBroadcastMessage(t) MSGS[#MSGS + 1] = t end
    return pl
end

-- backfill: a grouped weapon with a moveset and no skill is rolled, saved and resent
local old_item = { group = "poles", guid = 900, GetGUIDLow = function() return 900 end }
local fresh_item = { group = "poles", guid = 901, GetGUIDLow = function() return 901 end }
local plain = { guid = 902, GetGUIDLow = function() return 902 end }
ROWS[900] = { item_guid = 900, moveset = "pole-a", moves = "", origin = 0, skill = 0, attunement = 0 }
ROWS[901] = { item_guid = 901, moveset = "pole-a", moves = "", origin = 0, skill = 3, attunement = 1 }
local pl = full_player{ [15] = old_item, [16] = fresh_item, [17] = plain }
for _, h in ipairs(HANDLERS[3]) do h(3, pl) end
assert(count("weapon_skill") == 13, "13 skill rows, got " .. count("weapon_skill"))
assert(count("weapon_attunement") == 11, "11 attunement rows")
for _, r in ipairs(SENT) do
    if r.kind == "weapon_skill" and r.id == 3 then
        local f = {} for _, kv in ipairs(r.fields) do f[kv[1]] = kv[2] end
        assert(f.name == "Bulwark" and f.clip == "GuardCounter" and f.cd == 20000 and f.kind == "common" and f.pose == "1")
    end
    if r.kind == "weapon_skill" and r.id == 1 then
        local f = {} for _, kv in ipairs(r.fields) do f[kv[1]] = kv[2] end
        assert(f.pose == "0")
    end
end
assert(ROWS[900].skill > 0 and W.fits(ROWS[900].skill, "poles"), "backfilled skill")
assert(#RESENT == 1 and RESENT[1] == 900, "only the unrolled weapon is resent")
assert(ROWS[901].skill == 3 and ROWS[902] == nil)
assert(SQL[1]:find("REPLACE INTO rw_weapon_traits", 1, true) and SQL[1]:find("900", 1, true))
-- level up resends the catalog
local before = count("weapon_skill")
for _, h in ipairs(HANDLERS[13]) do h(13, pl) end
assert(count("weapon_skill") == before + 13)
-- equip backfills that item
ROWS[903] = { item_guid = 903, moveset = "pole-a", moves = "", origin = 0, skill = 0, attunement = 0 }
local eq = { group = "poles", GetGUIDLow = function() return 903 end }
for _, h in ipairs(HANDLERS[29]) do h(29, pl, eq) end
assert(ROWS[903].skill > 0 and RESENT[#RESENT] == 903)

-- kill: a promoted creature drops a named stone (random stubbed to 0) and marks the kill
local real_random = math.random
math.random = function(a, b) if a then return a end return 0 end
RUSTWRATH_SOULS_BOSSES = { promoted = { ["guid-boss"] = true } }
local function creature(guid, ctype, elite)
    return { GetGUID = function() return guid end, GetCreatureType = function() return ctype end,
        IsElite = function() return elite end }
end
SQL = {}
for _, h in ipairs(HANDLERS[7]) do h(7, pl, creature("guid-boss", 4, false)) end
assert(#GIVEN == 1 and (GIVEN[1].entry == 861022 or GIVEN[1].entry == 861023), "one named stone")
assert(W.recent_promoted_kill[7] and os.time() - W.recent_promoted_kill[7] <= 1)
assert(#SQL == 1 and SQL[1]:find("REPLACE INTO rw_weapon_traits", 1, true)
    and SQL[1]:find(tostring(GIVEN[1].guid), 1, true) and SQL[1]:find("''", 1, true), SQL[1])
assert(#MSGS == 1)
-- an elite that is not promoted: 4 % chance, random 0 drops; a plain creature never drops
for _, h in ipairs(HANDLERS[7]) do h(7, pl, creature("guid-x", 6, true)) end
assert(#GIVEN == 2)
for _, h in ipairs(HANDLERS[7]) do h(7, pl, creature("guid-y", 6, false)) end
assert(#GIVEN == 2)
-- a creature type in no pool drops nothing
for _, h in ipairs(HANDLERS[7]) do h(7, pl, creature("guid-boss", 10, false)) end
assert(#GIVEN == 2)
math.random = real_random
-- the on-roll hook gives a named skill within 120 s of the kill
row = {}
rw_weapon_traits_on_roll.weapon_skills(pl, item{ group = "poles" }, row, 0)
assert(W.SKILLS[row.skill].kind == "named")

-- give_named_stone writes the row readable through the cache when present
ROWS[NEXT_GUID + 1] = { item_guid = NEXT_GUID + 1, moveset = "x", moves = "", origin = 0, skill = 0, attunement = 0 }
local stone = W.give_named_stone(pl, "attunement", 6)
assert(stone and GIVEN[#GIVEN].entry == 861023)
assert(ROWS[stone:GetGUIDLow()].attunement == 6 and ROWS[stone:GetGUIDLow()].moveset == "")
print("weapon_skills_test: OK")
