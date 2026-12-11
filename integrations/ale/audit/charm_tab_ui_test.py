"""Runs CharmTab.xml's Lua (the Charms tab's UI layer) against a mock of the WoW API, in lupa's Lua 5.2.

    python integrations/ale/audit/charm_tab_ui_test.py

Covers what the native bag window's Charms tab calls: the cells from TAB/ITEM/END (the active slots
first, then storage), the tooltip from the server's roll lines, pick up and put down, take out, a
bag charm dropped in, `/charms`, and the cursor wraps over JunkBag.xml's (loaded first, as layer.toc
does); then CatalystBag.xml (loaded last): its list, a pick-up the alchemy pot reads, and `/catalysts`.
Needs `pip install lupa`. Prints one PASS/FAIL line per case; exits 1 on any FAIL. A mock, not the
client.
"""
import pathlib
import re
import sys

import lupa.lua52 as lua

root = pathlib.Path(__file__).resolve().parents[3]


def cdata(name):
    src = (root / "crates/benilla-app/assets/ui" / name).read_text(encoding="utf-8")
    return re.search(r"<!\[CDATA\[(.*)\]\]>", src, re.S).group(1)


rt = lua.LuaRuntime()
prelude = r'''
SENT, ERRS, TIP = {}, {}, {}
local function obj()
  return setmetatable({}, { __index = function(t, k) return function() end end })
end
LISTENERS = {}
function CreateFrame()
  local f = obj()
  f.CreateTexture = function() return obj() end
  f.SetScript = function(s, n, fn) if n == "OnEvent" then table.insert(LISTENERS, fn) end end
  return f
end
UIParent = obj()
function UnitName() return "Me" end
function SendAddonMessage(p, t) table.insert(SENT, p .. "|" .. t) end
-- The client knows the stock look items, not the server's own charm entries.
function GetItemInfo(e) if e < 800000 then return "Item"..e, "|Hitem:"..e..":|h", 1, nil,nil,nil,nil,nil,nil, "Icon"..e end end
CUR = nil -- { id, bag, slot }
function CursorHasItem() return CUR ~= nil end
function GetCursorInfo() if CUR then return "item", CUR[1] end end
function ClearCursor() CUR = nil end
function GetContainerNumSlots(b) return b == 0 and 16 or 0 end
function GetContainerItemInfo(b, s) if CUR and CUR[2] == b and CUR[3] == s then return "tex", 1, true end end
function GetContainerItemLink(b, s) if CUR and CUR[2] == b and CUR[3] == s then return "|Hitem:"..CUR[1]..":0|h" end end
function PickupContainerItem(b, s) table.insert(SENT, "GAMEPICK "..b.." "..s) end
function UseContainerItem() end
SHIFT = false
function IsShiftKeyDown() return SHIFT end
LINKS = {}
function ChatEdit_InsertLink(l) table.insert(LINKS, l) end
ITEM_QUALITY_COLORS = { [3] = { r = 0, g = 0.44, b = 0.87, hex = "|cff0070dd" } }
MerchantFrame = { IsShown = function() return false end }
DEFAULT_CHAT_FRAME = { AddMessage = function() end }
UIErrorsFrame = { AddMessage = function(_, t) table.insert(ERRS, t) end }
function ChatFrame_AddMessageEventFilter() end
GameTooltip = setmetatable({
  SetText = function(_, t, r, g, b) TIP = { t, r, g, b } end,
  AddLine = function(_, t) table.insert(TIP, t) end,
}, { __index = function() return function() end end })
SlashCmdList = {}
function EVENT(...) for _, fn in ipairs(LISTENERS) do fn(nil, ...) end end
'''
rt.execute(prelude)
rt.execute(cdata("JunkBag.xml"))
rt.execute(cdata("CharmTab.xml"))
rt.execute(cdata("CatalystBag.xml"))
test = r'''
local out = {}
local function ok(name, c) table.insert(out, (c and "PASS " or "FAIL ") .. name) end
-- 6 active slots, storage from server slot 13 (36 of it): cells 1-6 active, cell 7 = slot 13.
EVENT("CHAT_MSG_ADDON", "RWCHARM", "TAB\t6\t13\t36")
EVENT("CHAT_MSG_ADDON", "RWCHARM", "ITEM\t1\t861031\t1529\t3\tLarge Charm\t+4 Agility\t+2 Hit Rating")
EVENT("CHAT_MSG_ADDON", "RWCHARM", "ITEM\t14\t861033\t12363\t5\tTyrant's Heart\t+2 to all stats\tIn storage")
local before = RustWrathCharmTab_View()
ok("nothing shows before END", before == "0;0;0")
EVENT("CHAT_MSG_ADDON", "RWCHARM", "END")
local v = RustWrathCharmTab_View()
ok("view: cells, held, active; storage slot 14 is cell 8: " .. v:gsub("\n", " | "), v:find("^42;0;6") and v:find("1;861031;1;3;Icon1529", 1, true)
    and v:find("8;861033;1;5;Icon12363", 1, true))
ok("the Junk Bag's view is untouched", RustWrathJunkBag_View() == "0;0")
RustWrathCharmTab_Tooltip(1)
ok("tooltip: name in its quality colour, then the rolls, active", TIP[1] == "Large Charm" and TIP[4] == 0.87
    and TIP[5] == "+4 Agility" and TIP[6] == "+2 Hit Rating" and TIP[7]:find("^Active"))
RustWrathCharmTab_Tooltip(9)
ok("an empty storage cell says what storage is", TIP[1] == "Charm storage")
SENT = {}
RustWrathCharmTab_Click(8, "LeftButton")
ok("pick from storage: held cell in view", RustWrathCharmTab_View():find("^42;8;6"))
ok("the held charm answers the cursor", CursorHasItem() and select(2, GetCursorInfo()) == 861033)
RustWrathCharmTab_Click(2, "LeftButton")
ok("put down on an active cell: MOVE server slots", SENT[1] == "RWCHARM|MOVE\t14\t2" and RustWrathCharmTab_View():find("^42;0;6"))
SENT = {}
RustWrathCharmTab_Click(1, "LeftButton")
PickupContainerItem(0, 3)
ok("held onto a bag slot: TAKE, no game pickup", SENT[1] == "RWCHARM|TAKE\t1" and #SENT == 1)
SENT = {}
RustWrathCharmTab_Click(8, "RightButton")
ok("right-click a stored charm: TAKE its slot", SENT[1] == "RWCHARM|TAKE\t14")
SENT = {}
CUR = { 861030, 0, 7 }
RustWrathCharmTab_Click(3, "LeftButton")
ok("bag charm dropped on an active cell: PUT there, cursor cleared", SENT[1] == "RWCHARM|PUT\t0\t7\t3" and CUR == nil)
SENT = {}
CUR = { 861030, 0, 2 }
RustWrathCharmTab_Click(0, "LeftButton")
ok("dropped on the Charms button: PUT to storage", SENT[1] == "RWCHARM|PUT\t0\t2")
SHIFT = true
RustWrathCharmTab_Click(1, "LeftButton")
SHIFT = false
ok("shift-click: a link with its name", LINKS[1] == "|cff0070dd|Hitem:861031:0:0:0:0:0:0:0:0:0|h[Large Charm]|h|r")
local a, st, size = RustWrathCharmTab_Count()
ok("count: active, stored, active slots", a == 1 and st == 1 and size == 6)
EVENT("CHAT_MSG_ADDON", "RWCHARM", "ERR\tYour Charms tab is full.")
ok("ERR to errors", ERRS[1] == "Your Charms tab is full.")
SENT = {}
EVENT("CHAT_MSG_ADDON", "RWJUNK", "BAG\t16\t0")
EVENT("CHAT_MSG_ADDON", "RWJUNK", "ITEMS\t3:878:2")
EVENT("CHAT_MSG_ADDON", "RWJUNK", "END")
ok("Junk lines leave the tab alone", RustWrathCharmTab_View():find("^42;0;6") and RustWrathJunkBag_View():find("^16;0"))
RustWrathJunkBag_Click(3, "LeftButton")
PickupContainerItem(0, 9)
ok("a Junk pick-up still takes out through every wrap", SENT[1] == "RWJUNK|TAKE\t3" and #SENT == 1)
SENT = {}
SlashCmdList["RUSTWRATHCHARMTAB"]("")
ok("/charms asks the bag window to switch", RustWrathCharmTab_Request == true and SLASH_RUSTWRATHCHARMTAB1 == "/charms")
-- The Catalyst Bag.
EVENT("CHAT_MSG_ADDON", "RWCATBAG", "BAG\t48\t1")
EVENT("CHAT_MSG_ADDON", "RWCATBAG", "ITEMS\t2:814000:7")
EVENT("CHAT_MSG_ADDON", "RWCATBAG", "END")
ok("catalysts: list and count", RustWrathCatalystBag_View():find("^48;0") and RustWrathCatalystBag_View():find("2;814000;7;", 1, true)
    and RustWrathCatalystBag_Count(814000) == 7)
SENT = {}
RustWrathCatalystBag_Click(2, "LeftButton")
ok("a picked catalyst answers the cursor (the alchemy pot reads it)", CursorHasItem() and select(2, GetCursorInfo()) == 814000)
ClearCursor()
RustWrathCatalystBag_Click(2, "RightButton")
ok("right-click: TAKE, never SELL", SENT[1] == "RWCATBAG|TAKE\t2")
SlashCmdList["RUSTWRATHCATALYSTS"]("")
ok("/catalysts asks the bag window to switch", RustWrathCatalystBag_Request == true and SLASH_RUSTWRATHCATALYSTS1 == "/catalysts")
SENT = {}
EVENT("PLAYER_ENTERING_WORLD")
local hello, cathello = false, false
for _, s in ipairs(SENT) do
  if s == "RWCHARM|HELLO" then hello = true end
  if s == "RWCATBAG|HELLO" then cathello = true end
end
ok("entering the world asks for the tab and the Catalyst Bag", hello and cathello)
EVENT("CHAT_MSG_ADDON", "RWCHARM", "TAB\t9")
EVENT("CHAT_MSG_ADDON", "RWCHARM", "END")
ok("an older server's TAB line: active slots only", RustWrathCharmTab_View() == "9;0;9" and select(3, RustWrathCharmTab_Count()) == 9)
return table.concat(out, "\n")
'''
out = rt.execute(test)
print(out)
sys.exit(1 if "FAIL" in out else 0)
