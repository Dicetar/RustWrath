"""Runs CharmTab.xml's Lua (the Charms tab's UI layer) against a mock of the WoW API, in lupa's Lua 5.2.

    python integrations/ale/audit/charm_tab_ui_test.py

Covers what the native bag window's Charms tab calls: the slot list from TAB/ITEM/END, the tooltip
from the server's roll lines, pick up and put down, take out, a bag charm dropped in, `/charms`,
and the cursor wraps over JunkBag.xml's (loaded first, as layer.toc does). Needs `pip install
lupa`. Prints one PASS/FAIL line per case; exits 1 on any FAIL. A mock, not the client.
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
test = r'''
local out = {}
local function ok(name, c) table.insert(out, (c and "PASS " or "FAIL ") .. name) end
EVENT("CHAT_MSG_ADDON", "RWCHARM", "TAB\t6")
EVENT("CHAT_MSG_ADDON", "RWCHARM", "ITEM\t1\t861031\t1529\t3\tLarge Charm\t+4 Agility\t+2 Hit Rating")
EVENT("CHAT_MSG_ADDON", "RWCHARM", "ITEM\t4\t861033\t12363\t5\tTyrant's Heart\t+2 to all stats")
local before = RustWrathCharmTab_View()
ok("nothing shows before END", before == "0;0")
EVENT("CHAT_MSG_ADDON", "RWCHARM", "END")
local v = RustWrathCharmTab_View()
ok("view: " .. v:gsub("\n", " | "), v:find("^6;0") and v:find("1;861031;1;3;Icon1529", 1, true)
    and v:find("4;861033;1;5;Icon12363", 1, true))
ok("the Junk Bag's view is untouched", RustWrathJunkBag_View() == "0;0")
RustWrathCharmTab_Tooltip(1)
ok("tooltip: name in its quality colour, then the rolls", TIP[1] == "Large Charm" and TIP[4] == 0.87
    and TIP[5] == "+4 Agility" and TIP[6] == "+2 Hit Rating")
SENT = {}
RustWrathCharmTab_Click(1, "LeftButton")
ok("pick: held slot in view", RustWrathCharmTab_View():find("^6;1"))
ok("the held charm answers the cursor", CursorHasItem() and select(2, GetCursorInfo()) == 861031)
RustWrathCharmTab_Click(5, "LeftButton")
ok("put down on another slot: MOVE", SENT[1] == "RWCHARM|MOVE\t1\t5" and RustWrathCharmTab_View():find("^6;0"))
SENT = {}
RustWrathCharmTab_Click(4, "LeftButton")
PickupContainerItem(0, 3)
ok("held onto a bag slot: TAKE, no game pickup", SENT[1] == "RWCHARM|TAKE\t4" and #SENT == 1)
SENT = {}
RustWrathCharmTab_Click(4, "RightButton")
ok("right-click: TAKE", SENT[1] == "RWCHARM|TAKE\t4")
SENT = {}
CUR = { 861030, 0, 7 }
RustWrathCharmTab_Click(2, "LeftButton")
ok("bag charm dropped on the tab: PUT, cursor cleared", SENT[1] == "RWCHARM|PUT\t0\t7" and CUR == nil)
SENT = {}
CUR = { 861030, 0, 2 }
RustWrathCharmTab_Click(0, "LeftButton")
ok("dropped on the Charms button: PUT", SENT[1] == "RWCHARM|PUT\t0\t2")
SHIFT = true
RustWrathCharmTab_Click(1, "LeftButton")
SHIFT = false
ok("shift-click: a link with its name", LINKS[1] == "|cff0070dd|Hitem:861031:0:0:0:0:0:0:0:0:0|h[Large Charm]|h|r")
EVENT("CHAT_MSG_ADDON", "RWCHARM", "ERR\tYour Charms tab is full.")
ok("ERR to errors", ERRS[1] == "Your Charms tab is full.")
SENT = {}
EVENT("CHAT_MSG_ADDON", "RWJUNK", "BAG\t16\t0")
EVENT("CHAT_MSG_ADDON", "RWJUNK", "ITEMS\t3:878:2")
EVENT("CHAT_MSG_ADDON", "RWJUNK", "END")
ok("Junk lines leave the tab alone", RustWrathCharmTab_View():find("^6;0") and RustWrathJunkBag_View():find("^16;0"))
RustWrathJunkBag_Click(3, "LeftButton")
PickupContainerItem(0, 9)
ok("a Junk pick-up still takes out through both wraps", SENT[1] == "RWJUNK|TAKE\t3" and #SENT == 1)
SENT = {}
SlashCmdList["RUSTWRATHCHARMTAB"]("")
ok("/charms asks the bag window to switch", RustWrathCharmTab_Request == true and SLASH_RUSTWRATHCHARMTAB1 == "/charms")
EVENT("PLAYER_ENTERING_WORLD")
local hello = false
for _, s in ipairs(SENT) do if s == "RWCHARM|HELLO" then hello = true end end
ok("entering the world asks for the tab", hello)
EVENT("CHAT_MSG_ADDON", "RWCHARM", "TAB\t9")
EVENT("CHAT_MSG_ADDON", "RWCHARM", "END")
ok("an empty grown tab", RustWrathCharmTab_View() == "9;0" and select(2, RustWrathCharmTab_Count()) == 9)
return table.concat(out, "\n")
'''
out = rt.execute(test)
print(out)
sys.exit(1 if "FAIL" in out else 0)
