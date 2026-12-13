-- Mock-world test for rustwrath_stone_combine.lua with the real weapon movesets and weapon skills
-- scripts beside it, over a small inventory: the three recipes, the Greater Moveset Stone, and
-- that no failure loses a stone. Run:
--   python run_lua_test.py stone_combine_test.lua ../rustwrath_stone_combine.lua
local LOG, ITEM_EVENTS, GOSSIP, LOGOUT, SQL, WSQL, APPLIED, SENT = {}, {}, {}, {}, {}, {}, {}, {}
function PrintInfo(s) LOG[#LOG + 1] = s end
function RegisterPlayerEvent(ev, fn) if ev == 4 then LOGOUT[#LOGOUT + 1] = fn end end
function RegisterItemEvent(entry, _, fn) ITEM_EVENTS[entry] = fn end
function RegisterPlayerGossipEvent(menu, _, fn) GOSSIP[menu] = fn end
function RegisterCreatureGossipEvent() end
function RegisterCreatureEvent() end
function RegisterServerEvent() end
function VendorRemoveItem() end
local VENDOR = {}
function AddVendorItem(_, item) VENDOR[item] = true end
local TEMPLATE_READY = true
function GetItemTemplate() return TEMPLATE_READY and {} or nil end
local LATER = {}
function CreateLuaEvent(fn, ms) LATER[#LATER + 1] = { fn = fn, ms = ms or 0 } end
function rw_native_apply(_, entry) APPLIED[entry] = (APPLIED[entry] or 0) + 1 return true end
function rw_native_send_row(_, _, id, fields) SENT[#SENT + 1] = { id = id, fields = fields } end
function CharDBQuery() return nil end
function CharDBExecute(s) SQL[#SQL + 1] = s end
function WorldDBQuery(s)
    WSQL[#WSQL + 1] = s
    if s:find("^SELECT `description` FROM") then
        return { GetString = function() return "Use: old text." end, NextRow = function() return false end }
    end
    return nil
end

local dir = arg[1]:match("^(.*[/\\])") or ""
dofile(arg[1])
dofile(dir .. "rustwrath_weapon_movesets.lua")
dofile(dir .. "rustwrath_weapon_skills.lua")
table.sort(LATER, function(a, b) return a.ms < b.ms end)
for _, e in ipairs(LATER) do e.fn() end
local B, M, W = RUSTWRATH_STONE_COMBINE, RUSTWRATH_WEAPON_MOVESETS, RUSTWRATH_WEAPON_SKILLS

local COMMON, MOVESET, GREATER, MEMORY, NAMED = 861020, 861000, 861001, 861010, 861022
RUSTWRATH_CATALYSTS = { K = { MAX_SLOTS = 10 } }
-- The catalysts script's own use of the Memory Stone (souls_catalysts_test.lua checks it).
ITEM_EVENTS[MEMORY] = function(_, pl) B.memory_menu(pl) return false end
local SLOTS = 6
RUSTWRATH_CATALYSTS.slots = function() return { count = SLOTS } end
RUSTWRATH_CATALYSTS.use_stone = function(pl)
    if SLOTS >= 10 then return false end
    pl:RemoveItem(MEMORY, 1)
    SLOTS = SLOTS + 1
    return true
end

local fails = 0
local function check(cond, what)
    if not cond then fails = fails + 1 print("FAIL: " .. what) end
end

-- A player: stones by entry, `free` bag slots, worn weapons; named stones are items of their own.
local next_guid = 1000
local MENU, SAID = {}, nil
local function weapon(guid, subclass, name, class, invtype)
    return { GetGUIDLow = function() return guid end, GetEntry = function() return 1 end,
        GetClass = function() return class or 2 end, GetSubClass = function() return subclass end,
        GetName = function() return name end, GetQuality = function() return 2 end,
        GetInventoryType = function() return invtype or 13 end, IsBag = function() return false end }
end
local function player(stones, free, worn)
    local p = { stones = stones, free = free, worn = worn or {}, named = {}, refuse = 0 }
    function p:GetGUIDLow() return 7 end
    function p:GetItemByPos(bag, slot) return bag == 255 and self.worn[slot] or nil end
    function p:GetItemCount(entry) return self.stones[entry] or 0 end
    function p:HasItem(entry, n) return (self.stones[entry] or 0) >= (n or 1) end
    function p:AddItem(entry, n)
        if entry ~= NAMED and (self.stones[entry] or 0) > 0 then
            self.stones[entry] = self.stones[entry] + n
            return { GetGUIDLow = function() return 1 end }
        end
        if self.free < 1 then return nil end
        self.free = self.free - 1
        if entry ~= NAMED then
            self.stones[entry] = n
            return { GetGUIDLow = function() return 1 end }
        end
        next_guid = next_guid + 1
        local guid = next_guid
        self.named[guid] = true
        return { named = guid, GetGUIDLow = function() return guid end }
    end
    -- `refuse` leaves that many of the next stack removal in the bags; "error" raises.
    function p:RemoveItem(what, n)
        if type(what) == "table" then
            self.named[what.named] = nil
            self.free = self.free + 1
            return
        end
        if self.refuse == "error" then self.refuse = 0 error("no such item") end
        local left = self.refuse
        self.refuse = 0
        self.stones[what] = self.stones[what] - n + left
        if self.stones[what] == 0 then self.free = self.free + 1 end
    end
    function p:SendBroadcastMessage(t) SAID = t end
    function p:GossipClearMenu() MENU = {} end
    function p:GossipMenuAddItem(_, text, sender, intid) MENU[#MENU + 1] = { text = text, sender = sender, intid = intid } end
    function p:GossipSendMenu(_, _, menu) MENU.id = menu end
    function p:GossipComplete() MENU = {} end
    function p:named_count() local n = 0 for _ in pairs(self.named) do n = n + 1 end return n end
    return p
end
local function find(text)
    for _, m in ipairs(MENU) do if m.text:find(text, 1, true) then return m end end
end
local function click(p, text)
    local m, id = find(text), MENU.id
    check(m ~= nil, "menu has '" .. text .. "'")
    if m then GOSSIP[id](2, p, p, m.sender, m.intid) end
end
local function use(p, entry)
    check(ITEM_EVENTS[entry](2, p, { GetEntry = function() return entry end, GetGUIDLow = function() return 5 end })
        == false, entry .. " use stops the cast")
end

-- Common Skill: five become a named stone, its skill in the traits row.
local p = player({ [COMMON] = 7 }, 1)
use(p, COMMON)
click(p, "Combine 5 Common Skill Stones into a random named Skill Stone (you have 7)")
check(p.stones[COMMON] == 7, "nothing taken before the confirm")
click(p, "Confirm: 5 Common Skill Stones")
check(p.stones[COMMON] == 2 and p:named_count() == 1, "five common for one named")
local row = W.stone_row(next_guid)
check(row and W.SKILLS[row.skill].kind == "named", "the stone holds a named skill")
use(p, COMMON)
click(p, "(you have 2)")
check(SAID:find("need 5 Common Skill Stones in your bags and have 2", 1, true) and #MENU == 0, "too few: says so")
check(p.stones[COMMON] == 2, "too few: kept")

-- Only the Common Skill Stone offers it.
W.stone_rows[5] = { skill = row.skill }
use(p, NAMED)
check(find("Combine") == nil, "a named stone does not combine")
use(p, 861021)
check(find("Combine") == nil, "an attunement stone does not combine")

-- Moveset: five become a Greater one, also with nothing wielded.
p = player({ [MOVESET] = 5 }, 1)
use(p, MOVESET)
click(p, "Combine 5 Moveset Stones")
click(p, "Confirm")
check(p.stones[MOVESET] == 0 and p.stones[GREATER] == 1, "five moveset for one greater")
GOSSIP[920730](2, p, p, 4, 0)
check(p.stones[GREATER] == 1, "a second confirm does nothing")

-- The Greater stone: every type on a dagger, the group (so the skill) unchanged, one stone used.
local dagger = weapon(50, 15, "Shiv")
p.worn[15] = dagger
p.worn[16] = weapon(51, 0, "Orb", 4, 23)
use(p, GREATER)
check(find("Off hand") == nil and find("Combine") == nil, "no held item, no combine line")
click(p, "Main hand: Shiv")
click(p, "Type: Dagger (change)")
check(#MENU == 25 and find("Reaper") and find("Colossal Weapon"), "all 24 types and Cancel: " .. #MENU)
click(p, "Rapier")
click(p, "Confirm (uses one Greater Moveset Stone)")
check(rw_weapon_traits(50).moveset == "rapier" and p.stones[GREATER] == 0, "the dagger swings as a rapier")
check(rw_weapon_group(dagger) == "dagger", "still a dagger to the skills")
check(SENT[#SENT].id == 50, "the client gets the new row")
-- An ordinary stone keeps the borrowed type for new moves, and offers only the group's own.
p.stones[MOVESET] = 1
use(p, MOVESET)
click(p, "Main hand: Shiv (Rapier)")
click(p, "Type: Rapier (change)")
check(#MENU == 2 and find("Dagger"), "an ordinary stone offers the group")
-- A forged type or a held item picked with a Greater stone changes nothing.
p.stones[GREATER] = 1
use(p, GREATER)
GOSSIP[M.MENU_ID](2, p, p, 1, 16)
check(SAID:find("no weapon in that hand", 1, true), "a held item is refused")

-- Memory: unlock or combine; a picked skill; the list follows the weapon, then shows all.
p = player({ [MEMORY] = 4 }, 1, { [15] = dagger })
use(p, MEMORY)
check(p.stones[MEMORY] == 4 and SLOTS == 6, "opening the menu uses nothing")
click(p, "Unlock a spell slot (you have 6 of 10")
check(p.stones[MEMORY] == 3 and SLOTS == 7, "one unlocks a slot")
SLOTS = 10
use(p, MEMORY)
check(find("Unlock") == nil, "no unlock at ten slots")
click(p, "Combine 3 Memory Stones")
local fitting = B.named_skills("dagger")
local shown = 0
for _, m in ipairs(MENU) do
    if m.sender == 2 then
        shown = shown + 1
        check(W.fits(m.intid, "dagger"), "only skills the dagger carries")
    end
end
check(shown == math.min(28, #fitting), "the fitting skills: " .. shown)
click(p, "Show every named skill")
local seen, pages = {}, 0
repeat
    pages = pages + 1
    check(#MENU <= 32, "a page fits a gossip menu")
    for _, m in ipairs(MENU) do if m.sender == 2 then seen[m.intid] = true end end
    local more = find("More skills")
    if more then click(p, "More skills") end
until not more or pages > 9
local all, named = 0, #B.named_skills()
for _ in pairs(seen) do all = all + 1 end
check(all == named and named > 60, "every named skill is listed: " .. all .. " of " .. named)
local want
for _, m in ipairs(MENU) do if m.sender == 2 then want = m break end end
click(p, want.text)
click(p, "Back")
click(p, want.text)
click(p, "Confirm: 3 Memory Stones become the " .. W.SKILLS[want.intid].name)
check(p.stones[MEMORY] == 0 and p:named_count() == 1 and W.stone_row(next_guid).skill == want.intid,
    "three memory for the picked skill")

-- Forged menu choices: a common skill, or a confirm with no skill picked.
p = player({ [MEMORY] = 3 }, 1)
use(p, MEMORY)
click(p, "Combine 3")
GOSSIP[920730](2, p, p, 2, 1)
check(W.SKILLS[1].kind == "common" and p.stones[MEMORY] == 3 and p:named_count() == 0, "no common skill")
use(p, MEMORY)
click(p, "Combine 3")
GOSSIP[920730](2, p, p, 4, 0)
check(p.stones[MEMORY] == 3 and p:named_count() == 0, "no confirm without a skill")

-- Never losing a stone: full bags, stones gone before the confirm, a payment that falls short.
for _, entry in ipairs({ COMMON, MOVESET }) do
    p = player({ [entry] = 6 }, 0)
    check(not B.combine(p, entry) and p.stones[entry] == 6 and SAID:find("bags are full", 1, true),
        entry .. " full bags: kept")
    p = player({ [entry] = 6 }, 1)
    B.open(p, entry)
    p.stones[entry] = 4
    click(p, "Confirm")
    check(p.stones[entry] == 4 and p:named_count() == 0 and (p.stones[GREATER] or 0) == 0,
        entry .. " moved away: kept")
    for _, refuse in ipairs({ 2, 5, "error" }) do
        p = player({ [entry] = 6 }, 1)
        p.refuse = refuse
        local rows = #SQL
        check(not B.combine(p, entry), entry .. " short payment fails")
        check(p.stones[entry] == 6 and p:named_count() == 0 and (p.stones[GREATER] or 0) == 0 and p.free >= 1,
            entry .. " short payment undone (" .. tostring(refuse) .. ")")
        if entry == COMMON then
            check(#SQL == rows + 2 and SQL[#SQL]:find("DELETE FROM rw_weapon_traits", 1, true)
                and W.stone_rows[next_guid] == nil, "its traits row goes too")
        end
    end
end
TEMPLATE_READY = false
p = player({ [MOVESET] = 5 }, 1)
check(not B.combine(p, MOVESET) and p.stones[MOVESET] == 5, "no greater item yet: kept")
TEMPLATE_READY = true

-- Logging out forgets the choice.
p = player({ [COMMON] = 5 }, 1)
B.open(p, COMMON)
for _, fn in ipairs(LOGOUT) do fn(4, p) end
GOSSIP[920730](2, p, p, 4, 0)
check(p.stones[COMMON] == 5, "a confirm after a relog does nothing")

-- Items: the greater stone is made and unsold; the texts are updated, and fit the column.
local made = false
for _, s in ipairs(WSQL) do
    if s:find("861001, 0, 8, -1, 'Greater Moveset Stone'", 1, true) then made = true end
    local text = s:match("SET `description` = '([^']*)' WHERE")
    check(not text or #text <= 255, "description fits")
end
check(made and not VENDOR[GREATER], "greater stone made, not sold")
check(APPLIED[MEMORY] and APPLIED[COMMON], "item texts applied live")
for _, line in ipairs(LOG) do check(not line:find("failed"), line) end

if fails == 0 then
    print("stone_combine_test: all passed")
else
    error(fails .. " failed")
end
