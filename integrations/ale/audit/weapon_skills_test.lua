-- Mock-world test for rustwrath_weapon_skills.lua: data, formulas, rolls and the on-roll hook.
-- Run:  python run_lua_test.py weapon_skills_test.lua ../rustwrath_weapon_skills.lua
local LOG = {}
function PrintInfo(s) LOG[#LOG + 1] = s end
function RegisterPlayerEvent() end
function CreateLuaEvent(fn) end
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
print("weapon_skills_test: OK")
