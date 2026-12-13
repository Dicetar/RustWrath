-- Mock ALE world for rustwrath_any_gear.lua. Run any_gear_test.py (lupa, Lua 5.2).
local EVENTS, LATER, SQL, WORLD = {}, {}, {}, {}
function RegisterPlayerEvent(id, fn) EVENTS[id] = fn end
function CreateLuaEvent(fn) LATER[#LATER + 1] = fn end
function PrintInfo() end
function GetPlayersInWorld() return WORLD end
local MASK, MARKED = 4, false
function GetItemTemplate() return { GetAllowableClass = function() return MASK end } end
function WorldDBQuery(sql)
    SQL[#SQL + 1] = sql
    if sql:find("`entry` > 0") then return { GetUInt32 = function() return 16900 end } end
    if sql:find("`entry` = 0") then return MARKED and {} or nil end
    if sql:find("^INSERT") then MARKED = true end
end

-- `table_open`: the server has read rustwrath_any_gear.sql, so learning a proficiency gives its
-- skill (Player::LearnDefaultSkill). ALE's SetSkill hands its numbers on in the order
-- (id, maximum, step, value).
local TEACHES = {}
local function player(opts)
    local p = { skills = opts.skills or {}, spells = opts.spells or {}, told = {}, calls = 0 }
    function p.IsBot() return opts.bot == true end
    function p.GetLevel() return opts.level or 2 end
    function p.GetName() return "Test" end
    function p.HasSkill(self, id) return self.skills[id] ~= nil end
    function p.HasSpell(self, id) return self.spells[id] == true end
    function p.LearnSpell(self, id)
        self.calls = self.calls + 1
        self.spells[id] = true
        local skill = TEACHES[id]
        if skill and opts.table_open and not self.skills[skill] then self.skills[skill] = { 1, 10 } end
    end
    function p.SetSkill(self, id, max, step, value)
        assert(step == 0, "the step is 0")
        self.calls = self.calls + 1
        self.skills[id] = { value, max }
    end
    function p.SendBroadcastMessage(self, text) self.told[#self.told + 1] = text end
    return p
end

dofile(SCRIPT)
local G = RUSTWRATH_ANY_GEAR
for _, s in ipairs(G.SKILLS) do TEACHES[s.spell] = s.skill end

local out = {}
local function check(name, ok) out[#out + 1] = (ok and "PASS " or "FAIL ") .. name end
local login = EVENTS[3]

local WEAPONS = { 43, 44, 45, 46, 54, 55, 136, 160, 172, 173, 176, 226, 228, 229, 473 }
local ARMOR = { 293, 413, 414, 415, 433 }
local function full(p, value)
    for _, id in ipairs(WEAPONS) do
        if not p.skills[id] or p.skills[id][1] ~= value then return false end
    end
    for _, id in ipairs(ARMOR) do
        if not p.skills[id] or p.skills[id][1] ~= 1 then return false end
    end
    return p.skills[118] ~= nil and p.spells[750] and p.spells[9116] and p.spells[674] and p.spells[107]
end

local opened = player({ level = 20, table_open = true })
login(3, opened)
check("every_weapon_armor_and_shield_at_the_levels_skill", full(opened, 100) and #opened.told == 0)

local early = player({ level = 20 })
login(3, early)
check("works_before_the_restart_with_a_warning", full(early, 100) and #early.told == 1)

local trained = player({ level = 20, table_open = true, skills = { [43] = { 37, 100 } }, spells = { [201] = true } })
login(3, trained)
check("a_trained_skill_is_left_alone", trained.skills[43][1] == 37)

local calls = opened.calls
login(3, opened)
check("a_second_login_changes_nothing", opened.calls == calls)

local bot = player({ bot = true, table_open = true })
login(3, bot)
check("bots_keep_their_class_gear", bot.calls == 0)

local hunter = player({ table_open = true, spells = { [75] = true } })
login(3, hunter)
check("a_hunter_keeps_auto_shot_only", not hunter.spells[3018] and opened.spells[3018] and opened.spells[5019])

WORLD = { player({ table_open = true }), player({ bot = true }) }
for _, fn in ipairs(LATER) do fn() end
check("a_reload_serves_players_already_in", full(WORLD[1], 10) and WORLD[2].calls == 0)

local function epochs()
    local n = 0
    for _, sql in ipairs(SQL) do if sql:find("rw_native_cache_epoch") then n = n + 1 end end
    return n
end
local closed = epochs()
MASK = 4294967295 -- what the server answers for -1
G.refresh_client_items()
G.refresh_client_items()
check("clients_drop_their_saved_items_once_after_the_restart", closed == 0 and epochs() == 1)

-- G.free: a reputation item is opened in the database and the running server, once.
local ROW, APPLIED = { 38, 1, 890, 6 }, {}
local query = WorldDBQuery
function WorldDBQuery(sql)
    if sql:find("^SELECT `RequiredLevel`") then
        return { GetUInt32 = function(_, i) return ROW[i + 1] end, GetInt32 = function(_, i) return ROW[i + 1] end }
    end
    if sql:find("^UPDATE `item_template`") then ROW = { 0, -1, 0, 0 } end
    return query(sql)
end
function rw_native_apply(t, entry) APPLIED[#APPLIED + 1] = t .. " " .. entry; return true, {} end
function GetItemTemplate()
    return { GetAllowableClass = function() return #APPLIED > 0 and 4294967295 or 1 end,
        GetRequiredLevel = function() return #APPLIED > 0 and 0 or 38 end }
end
local before = #SQL
local freed = G.free(19554)
local saved = SQL[before + 1]
check("a_cache_drop_asks_for_nothing", freed and APPLIED[1] == "item_template 19554" and ROW[3] == 0)
check("its_old_requirements_are_kept", saved:find("rw_free_gear_undo") and saved:find("19554, 38, 1, 890, 6", 1, true))
check("a_free_item_is_not_swapped_again", G.free(19554) and #APPLIED == 1)
APPLIED = {}
check("an_open_row_the_server_has_not_read_is_swapped", G.free(19554) and #APPLIED == 1)
rw_native_apply = nil
APPLIED = {}
check("without_the_bridge_it_says_so", G.free(19554) == false)

return table.concat(out, "\n")
