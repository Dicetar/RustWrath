"""Runs ServerPanel.xml's Lua (the generic server-driven panel) against a mock of the WoW API,
in lupa's Lua 5.2.

    python integrations/ale/audit/server_panel_ui_test.py

Covers the RWPANEL record parsing: the four row kinds, in-place updates, a full refresh, UPDATE
after END, clicks back, the X, CLOSE, HELLO and a long chunked list. Needs `pip install lupa`.
Prints one PASS/FAIL line per case; exits 1 on any FAIL. A mock, not the client.
"""
import pathlib
import re
import sys

import lupa.lua52 as lua

root = pathlib.Path(__file__).resolve().parents[3]
src = (root / "crates/benilla-app/assets/ui/ServerPanel.xml").read_text(encoding="utf-8")
code = re.search(r"<!\[CDATA\[(.*)\]\]>", src, re.S).group(1)
rt = lua.LuaRuntime()
prelude = r'''
SENT, FRAMES, ALL, SCROLL_COUNT = {}, {}, {}, 0
local function obj(name)
    local o = { name = name, shown = true, scripts = {} }
    function o.CreateTexture(self) return obj() end
    function o.CreateFontString(self) return obj() end
    function o.SetScript(self, kind, fn) self.scripts[kind] = fn end
    function o.Show(self) self.shown = true end
    function o.Hide(self)
        local was = self.shown
        self.shown = false
        if was and self.scripts.OnHide then self.scripts.OnHide(self) end
    end
    function o.IsShown(self) return self.shown end
    function o.GetName(self) return self.name end
    function o.RegisterEvent(self, ev)
        self.events = self.events or {}
        self.events[ev] = true
    end
    for _, m in ipairs({ "SetWidth", "SetHeight", "SetPoint", "SetFrameStrata", "SetToplevel",
        "EnableMouse", "SetMovable", "SetClampedToScreen", "RegisterForDrag", "SetBackdrop",
        "SetJustifyH", "SetHighlightTexture", "EnableMouseWheel", "StartMoving",
        "StopMovingOrSizing", "SetText", "SetTextColor", "SetTexture" }) do
        o[m] = function() end
    end
    return o
end
UIParent = obj("UIParent")
UISpecialFrames = {}
function CreateFrame(_, name)
    local f = obj(name)
    if name then FRAMES[name] = f end
    table.insert(ALL, f)
    return f
end
function EVENT(ev, ...)
    for _, f in ipairs(ALL) do
        if f.events and f.events[ev] and f.scripts.OnEvent then
            f.scripts.OnEvent(f, ev, ...)
            return
        end
    end
end
function SendAddonMessage(prefix, text) table.insert(SENT, prefix .. "|" .. text) end
function UnitName() return "Me" end
function FauxScrollFrame_Update(_, count) SCROLL_COUNT = count end
function FauxScrollFrame_GetOffset() return 0 end
function BenillaScrollTrough_Follow() end
function BenillaFauxScrollFrame_OnMouseWheel() end
function GetItemInfo(entry)
    return "Item" .. entry, "|cffffffff|Hitem:" .. entry .. ":|h[Item" .. entry .. "]|h|r", 0, 80, 1,
        "Armor", "Misc", 1, 1, "Interface\\Icons\\Icon" .. entry
end
function GetItemIcon() return nil end
GameTooltip = obj("GameTooltip")
'''
rt.execute(prelude)
rt.execute(code)
test = r'''
local out = {}
local function check(name, cond) table.insert(out, (cond and "PASS " or "FAIL ") .. name) end
local function lines(view)
    local n = 0
    for _ in view:gmatch("\n") do n = n + 1 end
    return n
end

EVENT("CHAT_MSG_ADDON", "RWPANEL", "OPEN\tvendor\tThomas Miller")
EVENT("CHAT_MSG_ADDON", "RWPANEL", "ROW\tvendor\t1\ttext\tHello there")
EVENT("CHAT_MSG_ADDON", "RWPANEL", "ROW\tvendor\t2\ticon\tInterface\\Icons\\INV_Misc_Bag\tBag")
EVENT("CHAT_MSG_ADDON", "RWPANEL", "ROW\tvendor\t3\titem\t2589\tbuy\tLinen Cloth")
EVENT("CHAT_MSG_ADDON", "RWPANEL", "ROW\tvendor\t4\tbutton\tclose\t\tDone")
EVENT("CHAT_MSG_ADDON", "RWPANEL", "END\tvendor")
local want = table.concat({
    "vendor;Thomas Miller",
    "1;text;Hello there",
    "2;icon;Interface\\Icons\\INV_Misc_Bag;Bag",
    "3;item;2589;buy;Linen Cloth",
    "4;button;close;;Done",
}, "\n")
check("the four row kinds draw in order", RustWrathServerPanel_View() == want)
check("the window opened", FRAMES.RustWrathServerPanelFrame.shown == true)
check("the scroll knows the row count", SCROLL_COUNT == 4)

EVENT("CHAT_MSG_ADDON", "RWPANEL", "ROW\tvendor\t1\ttext\tChanged")
check("a resent row id replaces in place",
    RustWrathServerPanel_View():find("1;text;Changed", 1, true) ~= nil
    and lines(RustWrathServerPanel_View()) == 4)

EVENT("CHAT_MSG_ADDON", "RWPANEL", "OPEN\tvendor\tAgain")
EVENT("CHAT_MSG_ADDON", "RWPANEL", "ROW\tvendor\t9\ttext\tOnly")
EVENT("CHAT_MSG_ADDON", "RWPANEL", "END\tvendor")
check("a re-OPEN is a full refresh", RustWrathServerPanel_View() == "vendor;Again\n9;text;Only")

EVENT("CHAT_MSG_ADDON", "RWPANEL", "UPDATE\tvendor\t9\ttext\tUpdated")
check("UPDATE replaces a row after END", RustWrathServerPanel_View() == "vendor;Again\n9;text;Updated")
EVENT("CHAT_MSG_ADDON", "RWPANEL", "UPDATE\tvendor\t10\ttext\tNew")
check("UPDATE adds an unknown row", RustWrathServerPanel_View():find("\n10;text;New", 1, true) ~= nil)

EVENT("CHAT_MSG_ADDON", "RWPANEL", "ROW\tvendor\t11\tbogus\tx")
check("an unknown kind is ignored", RustWrathServerPanel_View():find("11;", 1, true) == nil)

EVENT("CHAT_MSG_ADDON", "RWPANEL", "OPEN\tvendor\tT")
EVENT("CHAT_MSG_ADDON", "RWPANEL", "ROW\tvendor\t1\ttext\tplain")
EVENT("CHAT_MSG_ADDON", "RWPANEL", "ROW\tvendor\t2\tbutton\tbuy\t\tBuy")
EVENT("CHAT_MSG_ADDON", "RWPANEL", "ROW\tvendor\t3\titem\t2589\tuse\tLinen")
EVENT("CHAT_MSG_ADDON", "RWPANEL", "END\tvendor")
SENT = {}
check("a button row sends its click", RustWrathServerPanel_Click(2) == true
    and SENT[1] == "RWPANEL|CLICK\tvendor\t2\tbuy")
check("an item row sends its button", RustWrathServerPanel_Click(3) == true
    and SENT[2] == "RWPANEL|CLICK\tvendor\t3\tuse")
check("a plain row sends nothing", RustWrathServerPanel_Click(1) == false and #SENT == 2)
SENT = {}
FRAMES.RustWrathServerPanelRow2.scripts.OnClick()
check("the row frame is wired", SENT[1] == "RWPANEL|CLICK\tvendor\t2\tbuy")

SENT = {}
FRAMES.RustWrathServerPanelClose.scripts.OnClick()
check("the X hides and tells the server", FRAMES.RustWrathServerPanelFrame.shown == false
    and SENT[1] == "RWPANEL|CLICK\tvendor\t0\tclose")
check("the X clears the panel", RustWrathServerPanel_View() == "")

EVENT("CHAT_MSG_ADDON", "RWPANEL", "OPEN\tvendor\tT")
EVENT("CHAT_MSG_ADDON", "RWPANEL", "END\tvendor")
SENT = {}
EVENT("CHAT_MSG_ADDON", "RWPANEL", "CLOSE\tvendor")
check("CLOSE hides without echoing a click", FRAMES.RustWrathServerPanelFrame.shown == false
    and #SENT == 0)

SENT = {}
EVENT("PLAYER_ENTERING_WORLD")
check("world entry says HELLO", SENT[1] == "RWPANEL|HELLO")

EVENT("CHAT_MSG_ADDON", "RWPANEL", "OPEN\tboard\tQuest Board")
for i = 1, 30 do
    EVENT("CHAT_MSG_ADDON", "RWPANEL", "ROW\tboard\t" .. i .. "\ttext\tQuest " .. i)
end
EVENT("CHAT_MSG_ADDON", "RWPANEL", "END\tboard")
local view = RustWrathServerPanel_View()
check("a long chunked list arrives by row id", lines(view) == 30
    and view:find("30;text;Quest 30", 1, true) ~= nil)
check("the scroll counts every row", SCROLL_COUNT == 30)

return table.concat(out, "\n")
'''
out = rt.execute(test)
print(out)
sys.exit(1 if "FAIL" in out else 0)
