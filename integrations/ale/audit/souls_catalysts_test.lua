-- Mock ALE world for rustwrath_souls_catalysts.lua: the catalyst's spell power, the spell slots,
-- the Memory Stone and the RWCAST channel. Run souls_catalysts_test.py (lupa, Lua 5.2).
local EVENTS, SERVER, ITEMS, COMMANDS = {}, {}, {}, {}
local SENT, BROADCASTS, CHAR_SQL, LOG = {}, {}, {}, {}
local NOW = 1000

function RegisterPlayerEvent(id, fn) EVENTS["player:" .. id] = fn end
function RegisterServerEvent(id, fn) SERVER[id] = fn end
function RegisterAllCreatureEvent() end
function RegisterItemEvent(entry, id, fn) ITEMS[entry .. ":" .. id] = fn end
function RegisterPlayerGossipEvent() end
local TIMERS = {} -- { fn, ms, repeats }, run by hand
function CreateLuaEvent(fn, ms, repeats) TIMERS[#TIMERS + 1] = { fn = fn, ms = ms, repeats = repeats } end
local ONLINE = {}
function GetPlayerByGUID(guid) return ONLINE[tostring(guid)] end
local SPEEDS = {} -- spell -> missile speed
function LookupEntry(_, id) return { GetSpeed = function() return SPEEDS[id] or 0 end } end
function PrintInfo(s) LOG[#LOG + 1] = s end
function GetCurrTime() return NOW end
function GetItemTemplate(entry) return entry == 861010 and {} or nil end

-- A query result over rows of values (0-based column access as ALE's).
local function result(rows)
    if not rows or #rows == 0 then return nil end
    local i = 1
    return {
        GetUInt32 = function(_, c) return tonumber(rows[i][c + 1]) or 0 end,
        GetInt32 = function(_, c) return tonumber(rows[i][c + 1]) or 0 end,
        GetString = function(_, c) return tostring(rows[i][c + 1] or "") end,
        NextRow = function() i = i + 1; return rows[i] ~= nil end,
        GetRowCount = function() return #rows end,
    }
end

-- item_template stats by entry: { {type, value}, ... }
local ITEM_STATS = {}
-- rw_spell_slots rows by guid: { slots, selected, spells }
local SLOT_ROWS = {}
-- spell_ranks: spell id -> { first, rank }
local RANKS = {}

function WorldDBQuery(sql)
    local entry = sql:match("FROM `item_template` WHERE `entry` = (%d+)")
    if entry and sql:find("stat_type1") then
        local stats = ITEM_STATS[tonumber(entry)]
        if not stats then return nil end
        local row = {}
        for n = 1, 10 do
            local s = stats[n]
            row[#row + 1] = s and s[1] or 0
            row[#row + 1] = s and s[2] or 0
        end
        return result({ row })
    end
    local first = sql:match("FROM `spell_ranks` WHERE `first_spell_id` = (%d+)")
    if first then
        local rows = {}
        for id, r in pairs(RANKS) do
            if r[1] == tonumber(first) then rows[#rows + 1] = { id, r[2] } end
        end
        table.sort(rows, function(a, b) return a[2] < b[2] end)
        return result(rows)
    end
    local of = sql:match("FROM `spell_ranks` WHERE `spell_id` = (%d+)")
    if of then
        local r = RANKS[tonumber(of)]
        return r and result({ { r[1], r[2] } }) or nil
    end
    return nil
end

local OUT_ROWS = {} -- guid -> { [spell taken out of a slot] = true }
function CharDBQuery(sql)
    local guid = sql:match("FROM `rw_spell_slots` WHERE `guid` = (%d+)")
    if guid then
        local r = SLOT_ROWS[tonumber(guid)]
        return r and result({ { r.slots, r.selected, r.spells } }) or nil
    end
    guid = sql:match("FROM `rw_spell_slots_out` WHERE `guid` = (%d+)")
    if guid then
        local rows = {}
        for spell in pairs(OUT_ROWS[tonumber(guid)] or {}) do rows[#rows + 1] = { spell } end
        return #rows > 0 and result(rows) or nil
    end
    return nil
end
function CharDBExecute(sql)
    CHAR_SQL[#CHAR_SQL + 1] = sql
    local out_guid, out_spell = sql:match("REPLACE INTO `rw_spell_slots_out` .- VALUES %((%d+), (%d+)%)")
    if out_guid then
        OUT_ROWS[tonumber(out_guid)] = OUT_ROWS[tonumber(out_guid)] or {}
        OUT_ROWS[tonumber(out_guid)][tonumber(out_spell)] = true
    end
    out_guid, out_spell = sql:match("DELETE FROM `rw_spell_slots_out` WHERE `guid` = (%d+) AND `spell` = (%d+)")
    if out_guid and OUT_ROWS[tonumber(out_guid)] then
        OUT_ROWS[tonumber(out_guid)][tonumber(out_spell)] = nil
    end
    local guid, slots, selected, spells = sql:match(
        "REPLACE INTO `rw_spell_slots` %(`guid`, `slots`, `selected`, `spells`%) VALUES %((%d+), (%d+), (%d+), '([%d,]*)'%)")
    if guid then
        SLOT_ROWS[tonumber(guid)] = { slots = tonumber(slots), selected = tonumber(selected), spells = spells }
    end
end

-- Spell infos: id -> { mask = explicit target mask, positive = bool, passive, profession, autorepeat }
local SPELLS, INFOS = {}, {}
function GetSpellInfo(id)
    local s = SPELLS[id]
    if not s then return nil end
    if INFOS[id] then return INFOS[id] end
    INFOS[id] = {
        GetExplicitTargetMask = function() return s.mask or 0 end,
        IsPositive = function() return s.positive == true end,
        IsPassive = function() return s.passive == true end,
        IsProfessionOrRiding = function() return s.profession == true end,
        IsAutoRepeatRangedSpell = function() return s.autorepeat == true end,
        GetName = function() return s.name or ("Spell " .. id) end,
        GetSchoolMask = function() return s.school or 4 end,
    }
    return INFOS[id]
end
for _, id in ipairs({ 133, 2061, 857602, 999 }) do SPELLS[id] = { name = "Spell " .. id } end
SPELLS[2061].positive = true
SPELLS[2061].school = 2
SPELLS[857602].school = 1

local function item(entry, class, subclass, guid, quality)
    return {
        GetQuality = function() return quality or 2 end,
        GetEntry = function() return entry end,
        GetClass = function() return class end,
        GetSubClass = function() return subclass end,
        GetGUIDLow = function() return guid or entry end,
    }
end

local function player(guid, opts)
    opts = opts or {}
    local p = { _guid = guid, _souls = opts.souls ~= false, _level = opts.level or 80,
        _stats = opts.stats or { [0] = 100, [1] = 100, [2] = 100, [3] = 740, [4] = 370 },
        _gear = opts.gear or {}, _spells = opts.spells or {}, _bag = opts.bag or {},
        _combat = opts.combat or false, _near = opts.near or {}, _alive = not opts.dead }
    function p.IsAlive(self) return self._alive end
    function p.GetGUIDLow() return guid end
    function p.GetGUID() return "Player-" .. guid end
    function p.GetLevel(self) return self._level end
    function p.GetStat(self, i) return self._stats[i] or 0 end
    function p.GetEquippedItemBySlot(self, slot) return self._gear[slot] end
    function p.HasSpell(self, id) return self._spells[id] == true end
    function p.ToPlayer(self) return self end
    function p.IsInCombat(self) return self._combat end
    function p.GetSpells(self)
        local out = {}
        for id in pairs(self._spells) do out[#out + 1] = id end
        table.sort(out)
        return out
    end
    function p.GetCreaturesInRange(self) return self._near end
    function p.SendAddonMessage(_, prefix, text) SENT[#SENT + 1] = prefix .. "\t" .. text end
    function p.SendBroadcastMessage(_, text) BROADCASTS[#BROADCASTS + 1] = text end
    function p.GetItemCount(self, entry) return self._bag[entry] or 0 end
    function p.RemoveItem(self, entry, n)
        self._bag[entry] = (self._bag[entry] or 0) - n
        return true
    end
    function p.AddItem(self, entry, n)
        self._bag[entry] = (self._bag[entry] or 0) + n
        return true
    end
    return p
end

local MAIN, RANGED = 15, 17
RUSTWRATH_SOULS = { is_on = function(p) return p ~= nil and p._souls == true end }
RustWrathPanel = { shown = {}, updates = {}, defs = {} }
function RustWrathPanel.Define(id, def) RustWrathPanel.defs[id] = def; return id end
function RustWrathPanel.Show(p, id) RustWrathPanel.shown[#RustWrathPanel.shown + 1] = id end
function RustWrathPanel.Update(p, id, row) RustWrathPanel.updates[#RustWrathPanel.updates + 1] = row end
function RustWrathPanel.Close() end
function RustWrathPanel.IsOpen() return true end

dofile(SCRIPT)
local C = RUSTWRATH_CATALYSTS

local out = {}
local function check(name, ok) out[#out + 1] = (ok and "PASS " or "FAIL ") .. name end
local function near(a, b) return math.abs(a - b) < 1e-6 end

-- Task 1: the catalyst's spell power ---------------------------------------------------------

check("expected_matches_the_wand_curve", near(C.expected(80), 740) and near(C.expected(1), 21.1))
check("bonus_is_share_of_ratio_capped", near(C.bonus(740, 80), 0.15) and near(C.bonus(1973.4, 80), 0.40)
    and near(C.bonus(5000, 80), 0.40) and near(C.bonus(0, 80), 0))

ITEM_STATS[100] = { { 5, 20 }, { 6, 25 } } -- Int 20, Spi 25
ITEM_STATS[101] = { { 5, 15 }, { 6, 15 } } -- a tie
ITEM_STATS[102] = {}
local function same(a, b)
    if #a ~= #b then return false end
    for i = 1, #a do if a[i] ~= b[i] then return false end end
    return true
end
check("staff_uses_its_top_stat", same(C.catalyst_stats(item(100, 2, 10, 5001)), { 4 })
    and same(C.catalyst_stats(item(101, 2, 10, 5002)), { 3 })
    and same(C.catalyst_stats(item(102, 2, 10, 5003)), { 3 }))

local TRAITS = { [5001] = { attunement = 3 } }
function rw_weapon_traits(guid) return TRAITS[guid] end
local before = same(C.catalyst_stats(item(100, 2, 10, 5001)), { 4 })
RUSTWRATH_ATTUNEMENTS = { [3] = { stats = { 0, 1 } } }
local after = same(C.catalyst_stats(item(100, 2, 10, 5001)), { 0, 1 })
local quality = player(1, { gear = { [MAIN] = item(100, 2, 10, 5001) }, spells = { [133] = true },
    stats = { [0] = 600, [1] = 880, [3] = 0 } })
check("attunement_overrides", before and after and near(C.multiplier(quality, GetSpellInfo(133)), 1.15))
RUSTWRATH_ATTUNEMENTS = nil

local mage = player(2, { gear = { [MAIN] = item(100, 2, 10, 5005) }, spells = { [133] = true, [2061] = true } })
-- Spirit 370 at level 80: 0.15 x 0.5.
local m = C.multiplier(mage, GetSpellInfo(133))
check("staff_spirit_scales", near(m, 1.075))
local off = player(3, { souls = false, gear = { [MAIN] = item(100, 2, 10, 5006) }, spells = { [133] = true } })
local hit = EVENTS["player:70"]
local info = GetSpellInfo
check("scale_skips_unknown_and_strike_spells", near(C.multiplier(mage, info(857602)), 1)
    and near(C.multiplier(mage, info(999)), 1) and near(C.multiplier(off, info(133)), 1)
    and near(C.multiplier(mage, nil), 1)
    and hit ~= nil and hit(0, mage, {}, 100, info(857602)) == nil
    and hit(0, mage, {}, 100, info(999)) == nil
    and hit(0, mage, {}, 100, info(133)) == 107)

local wand = player(4, { gear = { [RANGED] = item(200, 2, 19, 5010) }, spells = { [133] = true } })
ITEM_STATS[200] = { { 5, 10 } }
check("a_wand_is_a_catalyst", C.catalyst(wand) ~= nil and near(C.multiplier(wand, GetSpellInfo(133)), 1.15)
    and C.catalyst(player(5, { gear = { [MAIN] = item(300, 2, 7, 5011) } })) == nil)

local tick = EVENTS["player:68"]
local phys = { GetSchoolMask = function() return 1 end }
check("dot_tick_is_scaled", tick ~= nil and tick(0, mage, {}, 200, GetSpellInfo(133)) == math.floor(200 * 1.075)
    and tick(0, mage, {}, 200, phys) == nil)

-- Event 71: ALE passes the receiver first and the healer second (the core swaps them).
local heal = EVENTS["player:71"]
local friend = player(9, {})
check("heals_are_scaled_by_the_healer", heal ~= nil
    and heal(0, friend, mage, 1000, GetSpellInfo(2061)) == 1075
    and heal(0, mage, friend, 1000, GetSpellInfo(2061)) == nil
    and heal(0, friend, {}, 1000, GetSpellInfo(2061)) == nil)

-- Task 2: slots, the Memory Stone, .memorize and RWCAST ----------------------------------------

local function last_sent()
    return SENT[#SENT]
end

local fresh = player(20, {})
local s = C.slots(fresh)
check("slots_default_to_two_empty", s.count == 2 and s.selected == 1 and s.spells[1] == 0 and s.spells[2] == 0)

C.set_slot(fresh, 1, 133)
C.set_slot(fresh, 2, 133)
s = C.slots(fresh)
check("set_slot_moves_a_duplicate", s.spells[1] == 0 and s.spells[2] == 133
    and SLOT_ROWS[20] and SLOT_ROWS[20].spells == "0,133")

local stoner = player(21, { bag = { [861010] = 20 } })
local uses = 0
while C.use_stone(stoner) do uses = uses + 1 end
check("stone_adds_until_ten_then_refuses", uses == 8 and C.slots(stoner).count == 10
    and stoner._bag[861010] == 12 and C.use_stone(stoner) == false and stoner._bag[861010] == 12)

-- Using the stone opens the unlock-or-combine menu (rustwrath_stone_combine.lua) and spends
-- nothing; without that script it unlocks a slot as before.
for _, t in ipairs(TIMERS) do
    if t.ms == 1000 and not ITEMS["861010:2"] then t.fn() end
end
local opened
RUSTWRATH_STONE_COMBINE = { memory_menu = function(pl) opened = pl end }
local menu_user = player(23, { bag = { [861010] = 2 } })
local stopped = ITEMS["861010:2"](2, menu_user) == false
check("stone_use_opens_the_menu", stopped and opened == menu_user and menu_user._bag[861010] == 2)
RUSTWRATH_STONE_COMBINE = nil
check("stone_use_unlocks_without_the_menu", ITEMS["861010:2"](2, menu_user) == false
    and menu_user._bag[861010] == 1 and C.slots(menu_user).count == 3)

C.select(fresh, 9)
local clamped = C.slots(fresh).selected
C.select(fresh, 2)
check("select_clamps_to_unlocked", clamped == 2 and C.slots(fresh).selected == 2)

SPELLS[133].mask = 0x82 -- unit + enemy
SPELLS[2061].mask = 0x2 -- unit, positive
SPELLS[190] = { mask = 0x40, name = "Blizzard" }
SPELLS[1459] = { mask = 0, positive = true, name = "Arcane Intellect" }
check("kind_maps_target_masks", C.kind(133) == "h" and C.kind(2061) == "f" and C.kind(190) == "g"
    and C.kind(1459) == "s" and C.kind(0) == "-")

local slotted = player(22, { gear = { [MAIN] = item(100, 2, 10, 5020) } })
SLOT_ROWS[22] = { slots = 3, selected = 2, spells = "133,0,2061" }
C.send_slots(slotted)
check("send_slots_line_format", last_sent() == "RWCAST\tSLOTS\t3\t2\t1\t133:h,0:-,2061:f")

local addon = SERVER[30]
addon(30, slotted, 7, "RWCAST", "SELECT\t3", slotted)
check("addon_select_echoes_slots", C.slots(slotted).selected == 3
    and last_sent() == "RWCAST\tSLOTS\t3\t3\t1\t133:h,0:-,2061:f")

local n_sent = #SENT
addon(30, slotted, 7, "RWCAST", "SELECT\t1", player(23, {}))
check("addon_ignores_other_senders", #SENT == n_sent and C.slots(slotted).selected == 3)

addon(30, slotted, 7, "RWCAST", "HELLO", slotted)
check("hello_answers_slots_and_no_walkcast", last_sent() == "RWCAST\tSLOTS\t3\t3\t1\t133:h,0:-,2061:f")

-- .memorize opens the client's slots window (a MEMORIZE line), at an innkeeper out of combat.
local function opened()
    local n = 0
    for _, line in ipairs(SENT) do
        if line == "RWCAST\tMEMORIZE" then n = n + 1 end
    end
    return n
end
local lonely = player(24, {})
C.memorize(lonely)
local refused = opened() == 0 and #BROADCASTS > 0
local innkeeper = { GetNPCFlags = function() return 0x10001 end }
local at_inn = player(25, { near = { innkeeper } })
C.memorize(at_inn)
local fighting = player(26, { near = { innkeeper }, combat = true })
C.memorize(fighting)
local shown_at_inn = opened() == 1
K = C.K
K.MEMORIZE_ANYWHERE = true
C.memorize(lonely)
K.MEMORIZE_ANYWHERE = false
check("memorize_refused_away_from_inn", refused and shown_at_inn and opened() == 2)

SPELLS[116] = { mask = 0x82, name = "Frostbolt" }
SPELLS[205] = { mask = 0x82, name = "Frostbolt" }
SPELLS[999].passive = true
RANKS[116] = { 116, 1 }
RANKS[205] = { 116, 2 }
local learner = player(27, { near = { innkeeper }, spells = { [116] = true, [205] = true, [133] = true, [999] = true } })
local list = C.learnable(learner)
local ids = {}
for _, id in ipairs(list) do ids[#ids + 1] = id end
check("learnable_keeps_the_top_rank_of_active_spells", #ids == 2 and ids[1] == 133 and ids[2] == 205)

-- A spell dropped on a socket (SET), and a socket cleared.
SLOT_ROWS[27] = nil
C.forget(learner)
addon(30, learner, 7, "RWCAST", "SET\t2\t205", learner)
local set_resent = last_sent() == "RWCAST\tSLOTS\t2\t1\t0\t0:-,205:h"
check("set_fills_a_socket", C.slots(learner).spells[2] == 205 and set_resent)
addon(30, learner, 7, "RWCAST", "SET\t2\t0", learner)
check("set_zero_clears_a_socket", C.slots(learner).spells[2] == 0)
addon(30, learner, 7, "RWCAST", "SET\t1\t999", learner)
addon(30, learner, 7, "RWCAST", "SET\t1\t4242", learner)
check("set_refuses_passive_and_unknown_spells", C.slots(learner).spells[1] == 0)

local before_stones = (learner._bag[861010] or 0)
C.give_stone(learner)
check("give_stone_adds_one", learner._bag[861010] == before_stones + 1)

-- Task 6: the walk-cast (S03-01) ---------------------------------------------------------------

local function sent_walkcast()
    for _, line in ipairs(SENT) do
        if line:match("^RWCAST\tWALKCAST") then
            return line
        end
    end
end

for i = #SENT, 1, -1 do SENT[i] = nil end
local plain = player(30, {})
addon(30, plain, 7, "RWCAST", "HELLO", plain)
local none = sent_walkcast() == nil
local walker = player(31, {})
local flags = {}
walker.SetWalkCast = function(_, on) flags[#flags + 1] = on end
addon(30, walker, 7, "RWCAST", "HELLO", walker)
local said = sent_walkcast()
walker._souls = false -- the Souls script handled MODE 0 first
addon(30, walker, 7, "RWSOULS", "MODE\t0", walker)
check("walkcast_only_with_the_method", none and said == "RWCAST\tWALKCAST\t1"
    and flags[1] == true and flags[#flags] == false)

-- Final review fixes --------------------------------------------------------------------------

-- A periodic heal: the core runs event 68 (caster first), then event 71 with the caster and
-- the target in that order. The tick is scaled once, at 68.
NOW = NOW + 1000
local tick_heal = tick(0, mage, mage, 1000, GetSpellInfo(2061))
local again = heal(0, mage, mage, tick_heal, GetSpellInfo(2061))
NOW = NOW + 1
check("hot_tick_is_scaled_once", tick_heal == 1075 and again == nil
    and heal(0, friend, mage, 1000, GetSpellInfo(2061)) == 1075)

-- A channel's damage comes from a triggered spell outside the spellbook, named as its parent.
SPELLS[133].name = "Arcane Missiles"
SPELLS[7268] = { name = "Arcane Missiles", school = 64 }
SPELLS[7269] = { name = "Not Known", school = 64 }
C.invalidate(mage)
check("triggered_child_scales_by_its_parents_name", hit(0, mage, {}, 100, GetSpellInfo(7268)) == 107
    and hit(0, mage, {}, 100, GetSpellInfo(7269)) == nil)

-- Polish pass (2026-12-10) ----------------------------------------------------------------------

-- Stamina is a body stat, not a spell stat: a level 80 has ~2000 of it against an expected 740,
-- so a Stamina-topped staff would sit at the cap. The pick ignores it.
ITEM_STATS[103] = { { 7, 50 }, { 5, 40 } } -- Sta 50, Int 40
ITEM_STATS[104] = { { 7, 30 } }            -- Sta only
ITEM_STATS[105] = { { 7, 60 }, { 6, 20 } } -- Sta 60, Spi 20
check("stamina_is_never_the_spell_stat", same(C.catalyst_stats(item(103, 2, 10, 5103)), { 3 })
    and same(C.catalyst_stats(item(104, 2, 10, 5104)), { 3 })
    and same(C.catalyst_stats(item(105, 2, 10, 5105)), { 4 }))

-- The walk-cast follows the Souls script's own state, not the text of a MODE line.
local liar = player(40, { souls = false })
local liar_flags = {}
liar.SetWalkCast = function(_, on) liar_flags[#liar_flags + 1] = on end
addon(30, liar, 7, "RWSOULS", "MODE\t1", liar)
check("mode_line_cannot_turn_walkcast_on", liar_flags[#liar_flags] == false)

-- Gear changes outside Souls mode (playerbots too) send nothing and query nothing.
local bot = player(41, { souls = false })
local sent_before = #SENT
EVENTS["player:29"](29, bot)
check("equip_outside_souls_sends_no_slots", #SENT == sent_before and C.slot_cache[41] == nil)

-- A drop is checked as the opening was: at an innkeeper and out of combat.
local wanderer = player(42, { spells = { [133] = true } })
addon(30, wanderer, 7, "RWCAST", "SET\t1\t133", wanderer)
check("set_refused_away_from_inn", C.slots(wanderer).spells[1] == 0)

-- A ghost at the innkeeper memorizes nothing.
local ghost = player(43, { spells = { [133] = true }, near = { innkeeper }, dead = true })
local told = #BROADCASTS
addon(30, ghost, 7, "RWCAST", "SET\t1\t133", ghost)
check("set_refused_while_dead", C.slots(ghost).spells[1] == 0
    and BROADCASTS[told + 1] == "You cannot memorize spells while dead.")

-- Bolts (2026-12-10): a harmful spell with nobody to take it flies as a projectile, as a wand's
-- shot. FREE charges its cost and cooldown when it is loosed; HIT lands the spell on what it struck.
SPELLS[116] = { name = "Frostbolt", mask = 0x2 }
SPELLS[2062] = { name = "Heal", mask = 0x2, positive = true }
local foe = { GetGUID = function() return "Creature-77" end, IsAlive = function() return true end }
local function bolter(guid, opts)
    local p = player(guid, opts)
    p._power, p._cds, p._casts, p._alive = { [0] = opts.mana or 100 }, {}, {}, true
    function p.IsAlive(self) return self._alive end
    function p.GetPower(self, t) return self._power[t] or 0 end
    function p.ModifyPower(self, d, t) self._power[t] = (self._power[t] or 0) + d end
    function p.HasSpellCooldown(self, id) return self._cds[id] ~= nil end
    function p.AddSpellCooldown(self, id, ms) self._cds[id] = ms end
    function p.GetUnfriendlyUnitsInRange() return { foe } end
    function p.CastSpell(self, target, id, triggered)
        self._casts[#self._casts + 1] = { target = target, id = id, triggered = triggered }
    end
    return p
end
local function staff_caster(guid, mana)
    local p = bolter(guid, { gear = { [MAIN] = item(100, 2, 10, 5000 + guid) },
        spells = { [116] = true, [2062] = true }, mana = mana })
    C.set_slot(p, 1, 116)
    C.set_slot(p, 2, 2062)
    return p
end

local bolt = staff_caster(50, 100)
addon(30, bolt, 7, "RWCAST", "FREE\t116\t4043309073\t30\t0\t8000", bolt)
local charged = bolt._power[0] == 70 and bolt._cds[116] == 8000
addon(30, bolt, 7, "RWCAST", "HIT\t4043309073\tCreature-77", bolt)
local landed = #bolt._casts == 1 and bolt._casts[1].target == foe and bolt._casts[1].id == 116
    and bolt._casts[1].triggered == true
addon(30, bolt, 7, "RWCAST", "HIT\t4043309073\tCreature-77", bolt)
check("bolt_is_charged_and_lands_once", charged and landed and #bolt._casts == 1)

local stray = staff_caster(51, 100)
addon(30, stray, 7, "RWCAST", "HIT\t4043309074\tCreature-77", stray)
check("bolt_hit_needs_its_loosing", #stray._casts == 0)

local poor = staff_caster(52, 10)
addon(30, poor, 7, "RWCAST", "FREE\t116\t4043309075\t30\t0\t0", poor)
addon(30, poor, 7, "RWCAST", "HIT\t4043309075\tCreature-77", poor)
check("bolt_refused_without_power", poor._power[0] == 10 and #poor._casts == 0)

local cooling = staff_caster(53, 100)
cooling._cds[116] = 5000
addon(30, cooling, 7, "RWCAST", "FREE\t116\t4043309076\t30\t0\t0", cooling)
addon(30, cooling, 7, "RWCAST", "HIT\t4043309076\tCreature-77", cooling)
check("bolt_refused_on_cooldown", cooling._power[0] == 100 and #cooling._casts == 0)

local odd = staff_caster(54, 100)
addon(30, odd, 7, "RWCAST", "FREE\t133\t4043309077\t0\t0\t0", odd)   -- not slotted
addon(30, odd, 7, "RWCAST", "FREE\t2062\t4043309078\t0\t0\t0", odd)  -- not harmful
addon(30, odd, 7, "RWCAST", "HIT\t4043309077\tCreature-77", odd)
addon(30, odd, 7, "RWCAST", "HIT\t4043309078\tCreature-77", odd)
local unarmed = bolter(55, { spells = { [116] = true } })
C.set_slot(unarmed, 1, 116)
addon(30, unarmed, 7, "RWCAST", "FREE\t116\t4043309079\t0\t0\t0", unarmed)
addon(30, unarmed, 7, "RWCAST", "HIT\t4043309079\tCreature-77", unarmed)
check("bolt_only_a_slotted_harmful_spell_from_a_catalyst", #odd._casts == 0 and #unarmed._casts == 0)

-- With S03-02 the landing cast lands at once (Unit:CastSpellLanded), not flown again.
local quick = staff_caster(56, 100)
quick._landed = {}
function quick.CastSpellLanded(self, target, id) self._landed[#self._landed + 1] = { target = target, id = id } end
addon(30, quick, 7, "RWCAST", "FREE\t116\t4043309080\t30\t0\t0", quick)
addon(30, quick, 7, "RWCAST", "HIT\t4043309080\tCreature-77", quick)
check("bolt_lands_at_once_with_s03_02", #quick._landed == 1 and quick._landed[1].target == foe
    and quick._landed[1].id == 116 and #quick._casts == 0)

-- A charged bolt (the heavy held through the cast and the full charge) hits harder, for its
-- spell alone and only within the window.
local charger = staff_caster(58, 100)
addon(30, charger, 7, "RWCAST", "FREE\t116\t4043309081\t0\t0\t0\t1", charger)
addon(30, charger, 7, "RWCAST", "HIT\t4043309081\tCreature-77", charger)
local spell_hit = EVENTS["player:70"]
local boosted = spell_hit(0, charger, foe, 100, GetSpellInfo(116))
local other = spell_hit(0, charger, foe, 100, GetSpellInfo(133))
NOW = NOW + C.K.CHARGE_WINDOW_MS + 1
local late = spell_hit(0, charger, foe, 100, GetSpellInfo(116))
local plain = staff_caster(59, 100)
addon(30, plain, 7, "RWCAST", "FREE\t116\t4043309082\t0\t0\t0\t0", plain)
addon(30, plain, 7, "RWCAST", "HIT\t4043309082\tCreature-77", plain)
check("a_charged_bolt_hits_harder", #charger._casts == 1 and boosted ~= nil and boosted > 100
    and (other == nil or other < boosted) and (late == nil or late < boosted)
    and #plain._casts == 1 and C.casts[59][1].share == 1)

-- Tap or hold (2026-12-12): FREE carries the share of the spell its cast earned and how long it
-- was held; the share scales what it lands, and the hit wears down the creature's stance.
SPELLS[42208] = { name = "Flamestrike", mask = 0x40 }
local friend_unit = { GetGUID = function() return "Creature-88" end, IsAlive = function() return true end }
local other_foe = { GetGUID = function() return "Creature-78" end, IsAlive = function() return true end }
local token = 4043310000
-- A caster whose catalyst adds nothing, so a number here is the share alone.
local function plain_caster(guid)
    local p = staff_caster(guid, 1000000)
    p._stats = {}
    p._spells[42208] = true
    C.set_slot(p, 1, 116)
    C.set_slot(p, 2, 2062)
    p._aof = {}
    function p.GetFriendlyUnitsInRange() return { friend_unit } end
    function p.GetX() return 100 end
    function p.GetY() return 200 end
    function p.GetZ() return 10 end
    function p.CastSpellAoF(self, x, y, z, id, triggered)
        self._aof[#self._aof + 1] = { x = x, y = y, z = z, id = id, triggered = triggered }
    end
    return p
end
-- FREE with `tail` (the share, and the hold), then HIT on `guid`, long after the last one.
local function loose(p, spell, tail, guid)
    token = token + 1
    NOW = NOW + 10000
    addon(30, p, 7, "RWCAST", "FREE\t" .. spell .. "\t" .. token .. "\t0\t0\t0" .. tail, p)
    if guid then
        addon(30, p, 7, "RWCAST", "HIT\t" .. token .. "\t" .. guid, p)
    end
end
local FROST = GetSpellInfo(116)
local function dealt(p, tail)
    loose(p, 116, tail, "Creature-77")
    return spell_hit(0, p, foe, 100, FROST) or 100
end
local tapper = plain_caster(60)
check("a_cast_lands_its_share", dealt(tapper, "\t350\t0") == 35 and dealt(tapper, "\t1500\t1000") == 150
    and dealt(tapper, "\t5000\t0") == 150 and dealt(tapper, "\t10\t0") == 35
    and dealt(tapper, "\t0") == 100 and dealt(tapper, "\t1") == 150 and dealt(tapper, "") == 100)

local dotter = plain_caster(61)
loose(dotter, 116, "\t350\t0", "Creature-77")
NOW = NOW + 6000
local ticks = tick(0, dotter, foe, 100, FROST) == 35 and tick(0, dotter, other_foe, 100, FROST) == nil
loose(dotter, 116, "\t1000\t1000", "Creature-77")
check("a_tap_scales_its_ticks", ticks and tick(0, dotter, foe, 100, FROST) == nil)

local healer = plain_caster(62)
loose(healer, 2062, "\t500\t300", "Creature-88")
local on_friend = #healer._casts == 1 and healer._casts[1].target == friend_unit
local healed = heal(0, friend, healer, 1000, GetSpellInfo(2062))
loose(healer, 2062, "\t500\t300", healer:GetGUID())
local on_self = #healer._casts == 2 and healer._casts[2].target == healer
loose(healer, 2062, "\t500\t300", "Creature-77")
local not_on_foe = #healer._casts == 2
C.set_slot(healer, 2, 42208)
loose(healer, 42208, "\t350\t0")
local flame = token
addon(30, healer, 7, "RWCAST", "LAND\t" .. flame .. "\t130.5\t200\t-9.5", healer)
addon(30, healer, 7, "RWCAST", "LAND\t" .. flame .. "\t130.5\t200\t-9.5", healer)
local put = healer._aof[1]
local burnt = spell_hit(0, healer, foe, 100, GetSpellInfo(42208))
loose(healer, 42208, "\t350\t0")
addon(30, healer, 7, "RWCAST", "LAND\t" .. token .. "\t400\t200\t10", healer)
check("friends_and_ground_take_their_spells", on_friend and healed == 500 and on_self and not_on_foe
    and #healer._aof == 1 and put.x == 130.5 and put.y == 200 and put.z == -9.5 and put.id == 42208
    and put.triggered == true and burnt == 35)

local SPENT = {}
local is_broken = false
function RUSTWRATH_SOULS.spend_stance(p, unit, points) SPENT[#SPENT + 1] = points; return true end
function RUSTWRATH_SOULS.broken_bonus() return is_broken and 1.35 or 1 end
local breaker = plain_caster(63)
local function spent(fn)
    SPENT = {}
    fn()
    return #SPENT == 1 and SPENT[1] or #SPENT == 0 and "none" or "many"
end
local costs = {}
for i, tail in ipairs({ "\t350\t0", "\t800\t500", "\t1000\t1000", "\t1500\t1000" }) do
    costs[i] = spent(function() dealt(breaker, tail) end)
end
local bar = spent(function() NOW = NOW + 10000; spell_hit(0, breaker, foe, 100, FROST) end)
local again = spent(function() NOW = NOW + 999; spell_hit(0, breaker, foe, 100, FROST) end)
local later = spent(function() NOW = NOW + 1; spell_hit(0, breaker, foe, 100, FROST) end)
local unscaled = spent(function()
    NOW = NOW + 10000
    tick(0, breaker, foe, 100, FROST)
    heal(0, friend, breaker, 100, GetSpellInfo(2062))
    spell_hit(0, breaker, foe, 100, GetSpellInfo(999))
end)
is_broken = true
local on_broken = dealt(breaker, "\t1000\t1000")
is_broken = false
check("spells_wear_down_stance", costs[1] == 5 and costs[2] == 10 and costs[3] == 15 and costs[4] == 25
    and bar == 5 and again == "none" and later == 5 and unscaled == "none" and on_broken == 135)

local runaway = plain_caster(64)
local alive = true
local far = { GetGUID = function() return "Creature-90" end, IsAlive = function() return alive end }
function runaway.GetCreaturesInRange(self, range, entry, hostile, dead) return dead == 0 and range >= 172 and { far } or {} end
function runaway.GetDistance(self, unit) return 172.4 end
local function lost(guid)
    local told = #LOG
    loose(runaway, 116, "\t1000\t1000", guid)
    return table.concat(LOG, "\n", told + 1)
end
local ran = lost("Creature-90"):find("out of range 172", 1, true)
alive = false
local died = lost("Creature-90")
check("a_lost_bolt_says_why", ran and died == "" and lost("Creature-91"):find("not there", 1, true))
RUSTWRATH_SOULS.spend_stance, RUSTWRATH_SOULS.broken_bonus = nil, nil

-- The flight (owner, 2026-12-12: "damage lags and range is too low"): HIT names its target as the
-- spell leaves the hand, with how long it flies. The core flies a spell that has a speed itself, so
-- it is cast at once; one with none, or with S03-02, is cast when the flight is over.
local function fired_since(n)
    local all = {}
    for i = n + 1, #TIMERS do all[#all + 1] = TIMERS[i] end
    return all
end
local function shoot(p, spell, ms)
    token = token + 1
    addon(30, p, 7, "RWCAST", "FREE\t" .. spell .. "\t" .. token .. "\t0\t0\t0\t1000\t1000", p)
    local n = #TIMERS
    addon(30, p, 7, "RWCAST", "HIT\t" .. token .. "\tCreature-77\t" .. ms, p)
    return fired_since(n)
end
SPEEDS[116] = 28
local flier = plain_caster(65)
ONLINE["Player-65"] = flier
local by_core = #shoot(flier, 116, 900) == 0 and #flier._casts == 1
SPEEDS[116] = 0
local timers = shoot(flier, 116, 900)
local waits = #timers == 1 and timers[1].ms == 900 and #flier._casts == 1
if timers[1] then timers[1].fn() end
check("the_hit_lands_as_the_bolt_arrives", by_core and waits and #flier._casts == 2)
flier._alive = false
timers = shoot(flier, 116, 900)
flier._alive = true
timers = shoot(flier, 116, 900)
flier._alive = false
if timers[1] then timers[1].fn() end
check("a_dead_caster_lands_nothing_late", #flier._casts == 2)

-- Two bolts in the air: each lands with its own share, though the second left before the first hit.
SPEEDS[116] = 28
local rapid = plain_caster(66)
NOW = NOW + 20000
local function quick_shot(share, ms)
    token = token + 1
    addon(30, rapid, 7, "RWCAST", "FREE\t116\t" .. token .. "\t0\t0\t0\t" .. share .. "\t0", rapid)
    addon(30, rapid, 7, "RWCAST", "HIT\t" .. token .. "\tCreature-77\t" .. ms, rapid)
end
quick_shot(500, 3000)
NOW = NOW + 900
quick_shot(1500, 3000)
NOW = NOW + 2150 -- 50 ms after the first is due
local first_hit = spell_hit(0, rapid, foe, 100, FROST)
NOW = NOW + 900
local second_hit = spell_hit(0, rapid, foe, 100, FROST)
check("bolts_in_the_air_keep_their_own_share", first_hit == 50 and second_hit == 150)

-- A critter is in nobody's list of enemies, yet a bolt takes it (seen live, 2026-12-12: paid for at
-- 16 yards, nothing landed).
local hunter = plain_caster(68)
local rabbit = { GetGUID = function() return "Creature-91" end, IsAlive = function() return true end }
function hunter.GetCreaturesInRange(self, range, entry, hostile, dead) return dead == 0 and { rabbit } or {} end
loose(hunter, 116, "\t1000\t1000", "Creature-91")
check("a_bolt_takes_a_critter", #hunter._casts == 1 and hunter._casts[1].target == rabbit)

-- Terra Magica: a sigil under the caster, paid in mana; spells cast from on it hit harder.
do
    local mana, objects, replies = 100, {}, {}
    RUSTWRATH_WEAPON_SKILLS = { spend_mana = function()
        if mana < 40 then return 40, false end
        mana = mana - 40
        return 40, true
    end }
    RUSTWRATH_SOULS.skill_api = { send = function(_, text) replies[#replies + 1] = text end }
    local sage = player(70, { gear = { [MAIN] = item(100, 2, 10, 5070) }, spells = { [133] = true } })
    local x, map = 10, 1
    function sage.GetX() return x end
    function sage.GetY() return 0 end
    function sage.GetZ() return 0 end
    function sage.GetMapId() return map end
    function sage.SummonGameObject(_, entry)
        local object = { entry = entry, RemoveFromWorld = function(self) self.gone = true end }
        objects[#objects + 1] = object
        return object
    end
    local plain = hit(0, sage, {}, 1000, info(133))
    addon(30, sage, 7, "RWCAST", "SIGIL", sage)
    local inside = hit(0, sage, {}, 1000, info(133))
    x = 10 + C.K.SIGIL_YARDS + 1
    local outside = hit(0, sage, {}, 1000, info(133))
    x = 10
    check("a_sigil_strengthens_spells_cast_on_it", #objects == 1 and replies[1] == "SKILL\t9003\tOK\t0"
        and math.abs(inside / plain - 1.25) < 0.01 and outside == plain)
    addon(30, sage, 7, "RWCAST", "SIGIL", sage)
    local moved = #objects == 2 and objects[1].gone == true
    addon(30, sage, 7, "RWCAST", "SIGIL", sage)
    check("a_sigil_moves_and_is_paid_for", moved and #objects == 2 and replies[3] == "SKILL\t9003\tNO\tmana")
    NOW = NOW + C.K.SIGIL_MS + 1
    check("a_sigil_fades", hit(0, sage, {}, 1000, info(133)) == plain)
    local swordsman = player(71, { gear = { [MAIN] = item(300, 2, 7, 5071) } })
    addon(30, swordsman, 7, "RWCAST", "SIGIL", swordsman)
    check("no_sigil_without_a_catalyst", replies[4] == "SKILL\t9003\tNO\tweapon" and #objects == 2)
    RUSTWRATH_WEAPON_SKILLS, RUSTWRATH_SOULS.skill_api = nil, nil
end

-- Reach: the core range-checks even a landing cast, so a hidden aura triples the range round it.
SPELLS[C.K.REACH_SPELL] = { name = "Catalyst Reach" }
local archmage = plain_caster(67)
archmage._auras, archmage._reach_at_cast = {}, {}
function archmage.AddAura(self, id, target) self._auras[id] = true; return {} end
function archmage.RemoveAura(self, id) self._auras[id] = nil end
function archmage.HasAura(self, id) return self._auras[id] == true end
local searched
function archmage.GetUnfriendlyUnitsInRange(_, range) searched = range; return { foe } end
local cast_spell = archmage.CastSpell
function archmage.CastSpell(self, ...)
    self._reach_at_cast[#self._reach_at_cast + 1] = self._auras[C.K.REACH_SPELL] == true
    return cast_spell(self, ...)
end
shoot(archmage, 116, 900)
check("a_landing_cast_reaches_three_times_as_far", archmage._reach_at_cast[1] == true
    and not archmage._auras[C.K.REACH_SPELL] and searched >= 123)

-- A stock cast (an instant at a unit, a channel) asks for the reach first; it goes when the cast ends.
ONLINE["Player-67"] = archmage
local busy = true
function archmage.IsCasting() return busy end
local n = #TIMERS
addon(30, archmage, 7, "RWCAST", "REACH\t116", archmage)
local given = archmage._auras[C.K.REACH_SPELL] == true
local poll = fired_since(n)[1]
NOW = NOW + 5000
if poll then poll.fn(0) end
local kept = archmage._auras[C.K.REACH_SPELL] == true
shoot(archmage, 116, 900)
local kept_through_a_bolt = archmage._auras[C.K.REACH_SPELL] == true
busy = false
if poll then poll.fn(0) end
local gone = not archmage._auras[C.K.REACH_SPELL]
addon(30, archmage, 7, "RWCAST", "REACH\t999", archmage)
check("a_stock_cast_is_lent_the_reach", given and kept and kept_through_a_bolt and gone
    and not archmage._auras[C.K.REACH_SPELL])

-- A slot follows its spell chain to the top rank known: at HELLO and when a rank is learnt.
SPELLS[837] = { mask = 0x82, name = "Frostbolt" }
RANKS[837] = { 116, 3 }
local climber = player(57, { spells = { [116] = true } })
SLOT_ROWS[57] = nil
C.forget(climber)
C.set_slot(climber, 1, 116)
climber._spells[205] = true
addon(30, climber, 7, "RWCAST", "HELLO", climber)
local at_hello = C.slots(climber).spells[1]
climber._spells[837] = true
for i = #SENT, 1, -1 do SENT[i] = nil end
EVENTS["player:44"](44, climber, 837)
local resent = SENT[#SENT] and SENT[#SENT]:match("^RWCAST\tSLOTS") ~= nil
check("a_slot_takes_the_top_rank_known", at_hello == 205 and C.slots(climber).spells[1] == 837 and resent)

-- Plain catalysts (2026-12-12) ------------------------------------------------------------------

-- A white staff casts like any other and scales, a little; an attunement or a better grade gives
-- the whole scaling.
local function caster(guid, quality)
    return player(guid, { gear = { [MAIN] = item(102, 2, 10, guid, quality) }, spells = { [133] = true } })
end
local gray, white, green = caster(5201, 0), caster(5202, 1), caster(5203, 2)
TRAITS[5204] = { attunement = 4 }
RUSTWRATH_ATTUNEMENTS = { [4] = { stats = { 3 } } }
local tuned = caster(5204, 1)
check("a_white_staff_scales_a_little", near(C.multiplier(gray, GetSpellInfo(133)), 1.05)
    and near(C.multiplier(white, GetSpellInfo(133)), 1.05)
    and near(C.multiplier(green, GetSpellInfo(133)), 1.15)
    and near(C.multiplier(tuned, GetSpellInfo(133)), 1.15))
RUSTWRATH_ATTUNEMENTS = nil

-- With nothing memorized yet a catalyst takes the caster's own attack spells, so a first staff
-- casts far from any innkeeper: the school spells at an enemy, not a weapon's.
SPELLS[348] = { mask = 0x82, name = "Immolate", school = 4 }
SPELLS[686] = { mask = 0x82, name = "Shadow Bolt", school = 32 }
SPELLS[687] = { mask = 0, positive = true, name = "Demon Skin", school = 32 }
SPELLS[6603] = { mask = 0x82, name = "Attack", school = 1 }
local known = { [348] = true, [686] = true, [687] = true, [6603] = true }
local warlock = player(5210, { gear = { [MAIN] = item(102, 2, 10, 5210, 1) }, spells = known })
addon(30, warlock, 7, "RWCAST", "HELLO", warlock)
check("a_first_catalyst_memorizes_the_attack_spells",
    last_sent() == "RWCAST\tSLOTS\t2\t1\t1\t348:h,686:h" and SLOT_ROWS[5210].spells == "348,686")

-- An empty slot takes an attack spell the caster knows, after what is slotted already, but never one
-- they took out themselves; a spell put back by hand, or learnt later, is taken again.
local chosen = player(5211, { gear = { [MAIN] = item(102, 2, 10, 5211, 1) }, spells = { [686] = true },
    near = { innkeeper } })
SLOT_ROWS[5211] = { slots = 4, selected = 2, spells = "0,686,0,0" }
addon(30, chosen, 7, "RWCAST", "HELLO", chosen)
local before = SLOT_ROWS[5211].spells
chosen._spells[348] = true
EVENTS["player:44"](44, chosen, 348)
local learnt, at = SLOT_ROWS[5211].spells, SLOT_ROWS[5211].selected
addon(30, chosen, 7, "RWCAST", "SET\t1\t0", chosen)
C.forget(chosen)
addon(30, chosen, 7, "RWCAST", "HELLO", chosen)
local taken_out = SLOT_ROWS[5211].spells
addon(30, chosen, 7, "RWCAST", "SET\t3\t348", chosen)
addon(30, chosen, 7, "RWCAST", "SET\t4\t348", chosen)
local moved = SLOT_ROWS[5211].spells
addon(30, chosen, 7, "RWCAST", "SET\t4\t133", chosen) -- not known: refused
check("empty_slots_take_new_attack_spells", before == "0,686,0,0" and learnt == "348,686,0,0" and at == 2)
check("a_spell_taken_out_stays_out", taken_out == "0,686,0,0" and moved == "0,686,0,348"
    and SLOT_ROWS[5211].spells == "0,686,0,348" and next(OUT_ROWS[5211] or {}) == nil)

local swordsman = player(5212, { spells = known })
addon(30, swordsman, 7, "RWCAST", "HELLO", swordsman)
check("a_sword_fills_no_slot", C.slots(swordsman).spells[1] == 0)

local warrior = player(5213, { gear = { [MAIN] = item(102, 2, 10, 5213, 1) }, spells = { [6603] = true } })
local lines = #BROADCASTS
addon(30, warrior, 7, "RWCAST", "HELLO", warrior)
addon(30, warrior, 7, "RWCAST", "HELLO", warrior)
check("a_catalyst_with_no_spell_says_so_once", #BROADCASTS == lines + 1)

return table.concat(out, "\n")
