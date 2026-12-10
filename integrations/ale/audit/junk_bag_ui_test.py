"""Runs JunkBag.xml's Lua (the Junk Bag's UI layer) against a mock of the WoW API, in lupa's Lua 5.2.

    python integrations/ale/audit/junk_bag_ui_test.py

Covers what the native bag window's Junk tab calls: the slot list, pick up and put down, take out,
sell at a vendor, a bag item dropped in, and the chat filter. Needs `pip install lupa`. Prints one
PASS/FAIL line per case; exits 1 on any FAIL. A mock, not the client.
"""
import pathlib
import re
import sys

import lupa.lua52 as lua

root = pathlib.Path(__file__).resolve().parents[3]
src = (root / "crates/benilla-app/assets/ui/JunkBag.xml").read_text(encoding="utf-8")
code = re.search(r"<!\[CDATA\[(.*)\]\]>", src, re.S).group(1)
rt = lua.LuaRuntime()
prelude = r'''
SENT, CHAT, ERRS, FILTERS = {}, {}, {}, {}
local function obj()
  return setmetatable({}, { __index = function(t, k) return function() end end })
end
local scripts = {}
function CreateFrame() local f = obj(); f.CreateTexture = function() return obj() end; f.SetScript = function(s, n, fn) scripts[n] = fn end; LAST = f; return f end
UIParent = obj()
function UnitName() return "Me" end
function SendAddonMessage(p, t) table.insert(SENT, t) end
function GetItemInfo(e) return "Item"..e, "|Hitem:"..e..":|h", 0, nil,nil,nil,nil,nil,nil, "Icon"..e end
CUR = nil -- { id, bag, slot }
function CursorHasItem() return CUR ~= nil end
function GetCursorInfo() if CUR then return "item", CUR[1] end end
function ClearCursor() CUR = nil end
function GetContainerNumSlots(b) return b == 0 and 16 or 0 end
function GetContainerItemInfo(b, s) if CUR and CUR[2] == b and CUR[3] == s then return "tex", 1, true end end
function GetContainerItemLink(b, s) if CUR and CUR[2] == b and CUR[3] == s then return "|Hitem:"..CUR[1]..":0|h" end end
function PickupContainerItem(b, s) table.insert(SENT, "GAMEPICK "..b.." "..s) end
function UseContainerItem() end
function IsShiftKeyDown() return false end
MerchantFrame = { IsShown = function() return MERCHANT end }
DEFAULT_CHAT_FRAME = { AddMessage = function(_, t) table.insert(CHAT, t) end }
UIErrorsFrame = { AddMessage = function(_, t) table.insert(ERRS, t) end }
function ChatFrame_AddMessageEventFilter(ev, fn) FILTERS[ev] = fn end
GameTooltip = obj()
SlashCmdList = {}
function EVENT(...) scripts.OnEvent(nil, ...) end
'''
rt.execute(prelude)
rt.execute(code)
test = r'''
local out = {}
local function ok(name, c) table.insert(out, (c and "PASS " or "FAIL ") .. name) end
EVENT("CHAT_MSG_ADDON", "RWJUNK", "BAG\t16\t2")
EVENT("CHAT_MSG_ADDON", "RWJUNK", "ITEMS\t1:878:3,4:555:20")
EVENT("CHAT_MSG_ADDON", "RWJUNK", "END")
local v = RustWrathJunkBag_View()
ok("view: " .. v:gsub("\n", " | "), v:find("^16;0") and v:find("1;878;3;0;Icon878", 1, true) and v:find("4;555;20;0;", 1, true))
SENT = {}
RustWrathJunkBag_Click(1, "LeftButton")
ok("pick: held slot in view", RustWrathJunkBag_View():find("^16;1"))
RustWrathJunkBag_Click(5, "LeftButton")
ok("put down on another slot: MOVE", SENT[1] == "MOVE\t1\t5" and RustWrathJunkBag_View():find("^16;0"))
SENT = {}
RustWrathJunkBag_Click(4, "LeftButton")
PickupContainerItem(0, 3)
ok("held onto a bag slot: TAKE, no game pickup", SENT[1] == "TAKE\t4" and #SENT == 1)
SENT = {}
RustWrathJunkBag_Click(4, "RightButton")
MERCHANT = true
RustWrathJunkBag_Click(4, "RightButton")
MERCHANT = false
ok("right-click: TAKE, at a vendor SELL", SENT[1] == "TAKE\t4" and SENT[2] == "SELL\t4")
SENT = {}
CUR = { 1411, 0, 7 }
RustWrathJunkBag_Click(9, "LeftButton")
ok("bag item dropped on Junk: PUT, cursor cleared", SENT[1] == "PUT\t0\t7" and CUR == nil)
SENT = {}
CUR = { 1411, 0, 2 }
RustWrathJunkBag_Click(0, "LeftButton")
ok("dropped on the Junk button: PUT", SENT[1] == "PUT\t0\t2")
local f = FILTERS["CHAT_MSG_SYSTEM"]
ok("module line hidden", f(nil, "CHAT_MSG_SYSTEM", "|cff9d9d9d|Hitem:878::::::::80:::::|h[Fist-sized Spinneret]|h|rx2 sold for 1 silver and 12 copper.") == true)
ok("other system lines kept", f(nil, "CHAT_MSG_SYSTEM", "You have learned a new spell.") == false)
EVENT("CHAT_MSG_ADDON", "RWJUNK", "SOLD\t[Withered Staff] sold for 68 copper.")
EVENT("CHAT_MSG_ADDON", "RWJUNK", "ERR\tYour Junk Bag is full.")
ok("SOLD to chat, ERR to errors", CHAT[#CHAT] == "[Withered Staff] sold for 68 copper." and ERRS[1] == "Your Junk Bag is full.")
SENT = {}
SlashCmdList["RUSTWRATHJUNK"]("")
SlashCmdList["RUSTWRATHJUNK"]("collect")
ok("/junk asks the bag window to switch; /junk collect sweeps", RustWrathJunkBag_Request == true and SENT[1] == "COLLECT")
SENT = {}
EVENT("PLAYER_ENTERING_WORLD")
EVENT("BAG_UPDATE", 0) -- a loot: same slot total
local quiet = #SENT == 1
GetContainerNumSlots = function(b) return b == 0 and 16 or (b == 1 and 10 or 0) end
EVENT("BAG_UPDATE", 1) -- a 10-slot bag equipped
ok("bag swap asks for the listing again, a loot does not", quiet and SENT[1] == "HELLO" and SENT[2] == "HELLO" and #SENT == 2)
local SOUNDS = {}
PlaySound = function(n) table.insert(SOUNDS, n) end
RustWrathJunkBag_Click(1, "LeftButton")
RustWrathJunkBag_Click(1, "RightButton")
ok("pick and put down play the grab and drop sounds", SOUNDS[1] == "INTERFACESOUND_CURSORGRABOBJECT"
    and SOUNDS[2] == "INTERFACESOUND_CURSORDROPOBJECT" and #SOUNDS == 2)
return table.concat(out, "\n")
'''
out = rt.execute(test)
print(out)
sys.exit(1 if "FAIL" in out else 0)
