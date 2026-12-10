"""Runs Forge.xml's Lua (the Work Panel) against a mock of the WoW API, in lupa's Lua 5.2.

    python integrations/ale/audit/forge_hud_test.py

Covers the Craft Focus surface (S02-03 stat): it shows on the recipe page and the work page,
updates from GetRWStat without a server message, and reads 0 on a stock client without the
global. Needs `pip install lupa`. Prints one PASS/FAIL line per case; exits 1 on any FAIL.
A mock, not the client.
"""
import pathlib
import re
import sys

import lupa.lua52 as lua

root = pathlib.Path(__file__).resolve().parents[3]
src = (root / "crates/benilla-app/assets/ui/Forge.xml").read_text(encoding="utf-8")
code = re.search(r"<!\[CDATA\[(.*)\]\]>", src, re.S).group(1)
rt = lua.LuaRuntime()
prelude = r'''
SENT, FRAMES, ALL = {}, {}, {}
RW_STATS = { craft_focus = 7 }
function GetRWStat(unit, name)
    if unit ~= "player" then return 0 end
    return RW_STATS[name] or 0
end

local function obj(name)
    local o = { name = name, shown = false, scripts = {}, events = {}, text = false }
    function o.CreateTexture(self) return obj() end
    function o.CreateFontString(self) return obj() end
    function o.SetScript(self, kind, fn) self.scripts[kind] = fn end
    function o.Show(self)
        local was = self.shown
        self.shown = true
        if not was and self.scripts.OnShow then self.scripts.OnShow(self) end
    end
    function o.Hide(self)
        local was = self.shown
        self.shown = false
        if was and self.scripts.OnHide then self.scripts.OnHide(self) end
    end
    function o.IsShown(self) return self.shown end
    function o.GetName(self) return self.name end
    function o.GetText(self) return self.text end
    function o.SetText(self, text) self.text = text end
    function o.RegisterEvent(self, ev) self.events[ev] = true end
    function o.SetTexture(self, tex) self.texture = tex end
    setmetatable(o, { __index = function(t, k)
        local noop = function() end
        rawset(t, k, noop)
        return noop
    end })
    table.insert(ALL, o)
    return o
end
UIParent = obj("UIParent")
UISpecialFrames = {}
SlashCmdList = {}
function CreateFrame(_, name, parent)
    local f = obj(name)
    if name then FRAMES[name] = f end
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
function GetItemInfo(entry)
    return "Item" .. entry, nil, 0, 80, 1, "Armor", "Misc", 1, 1, "Interface\\Icons\\Icon" .. entry
end
function GetItemIcon() return nil end
GameTooltip = obj("GameTooltip")
'''
rt.execute(prelude)
rt.execute(code)
test = r'''
out = {}
local function check(name, cond) table.insert(out, (cond and "PASS " or "FAIL ") .. name) end
local function focus_text()
    for _, o in ipairs(ALL) do
        if o.text and o.text:match("^Craft Focus ") then return o.text end
    end
    return nil
end

EVENT("CHAT_MSG_ADDON", "RWFORGE", "SHOW\tsmith")
check("the window opens", FRAMES.RustWrathForgeFrame.shown == true)
check("the recipe page shows Craft Focus", focus_text() == "Craft Focus 7")

EVENT("CHAT_MSG_ADDON", "RWFORGE",
    "RECIPE\tr1\tsmith\tCopper Bracer\t1\t30\t120\t240\t80\t2862\t2840:2:3\tPlain:1,Fine:1.2")
EVENT("CHAT_MSG_ADDON", "RWFORGE",
    "STATE\ts1\t1\tr1\t0\t1\t0\t100\t0\t200\t50\t80\t5\t10\tsteady\t0\t\t0\t0\t10\t8")
RustWrathForge_Render()
check("the work page shows Craft Focus", focus_text() == "Craft Focus 7")

RW_STATS.craft_focus = 12
FRAMES.RustWrathForgeFrame.scripts.OnUpdate(FRAMES.RustWrathForgeFrame, 1.1)
check("the row updates without a server message", focus_text() == "Craft Focus 12")

GetRWStat = nil
RustWrathForge_Render()
check("a stock client reads 0", focus_text() == "Craft Focus 0")

-- K01: the third craft is the server's; /cook opens the same window on it.
check("/cook is bound", type(SlashCmdList["RUSTWRATHCOOK"]) == "function")
SlashCmdList["RUSTWRATHCOOK"]()
check("/cook opens the Cooking Fire", SENT[#SENT] == "RWFORGE|OPEN\tcook")

-- LW01: the fourth craft, the plain/Fine split and the icons the server sends.
check("/leather is bound", type(SlashCmdList["RUSTWRATHLEATHER"]) == "function")
SlashCmdList["RUSTWRATHLEATHER"]()
check("/leather opens the Tanning Rack", SENT[#SENT] == "RWFORGE|OPEN\tleather")

-- The smith piece from above is still open, so the window would stay on its work page.
EVENT("CHAT_MSG_ADDON", "RWFORGE", "IDLE")
EVENT("CHAT_MSG_ADDON", "RWFORGE", "OPEN\tleather")
EVENT("CHAT_MSG_ADDON", "RWFORGE",
    "RECIPE\tb1\tleather\tHandstitched Leather Boots\t1\t1\t50\t100\t60\t2302"
    .. "\t2318:2:2,2320:1:1\tPlain:1,Fine:1.25,Masterwork:1.5\t2318:1:1,2320:1:0")
EVENT("CHAT_MSG_ADDON", "RWFORGE", "META\tb1\t1\t\t1\t\tLeatherworking")
EVENT("CHAT_MSG_ADDON", "RWFORGE", "TIP\tb1\tThe Tanning Rack\t")
EVENT("CHAT_MSG_ADDON", "RWFORGE", "HINT\tb1\tClose the stitching first.\t")
RustWrathForge_Render()
local page
for _, o in ipairs(ALL) do
    if o.text and type(o.text) == "string" and o.text:find("Handstitched Leather Boots", 1, true) then page = o.text end
end
check("the recipe page names the piece", page ~= nil)
check("the recipe page shows the plain/Fine split", page and page:find("1 + 1 Fine", 1, true) ~= nil)
check("a material with no Fine entry shows the count only", page and page:find("1/1|r  Item2320", 1, true) ~= nil)

EVENT("CHAT_MSG_ADDON", "RWFORGE",
    "STATE\ts2\t1\tb1\t0\t1\t0\t50\t0\t100\t60\t60\t5\t10\tsteady\t0\t\t0\t0\t10\t8")
EVENT("CHAT_MSG_ADDON", "RWFORGE",
    "OPT\thammer\tStitch\t1\t\t0\t10\t20\t0\t100\t100\t0\t0\t\t\tA plain, sure stitch."
    .. "\tInterface\\Icons\\Trade_LeatherWorking")
EVENT("CHAT_MSG_ADDON", "RWFORGE", "OPT_END")
RustWrathForge_Render()
local action = FRAMES.RustWrathForgeAction1
check("the action button uses the icon the server sent",
    action.icon.texture == "Interface\\Icons\\Trade_LeatherWorking")
-- A new STATE starts a new OPT list; the empty icon field means "use the client's table".
EVENT("CHAT_MSG_ADDON", "RWFORGE",
    "STATE\ts2\t1\tb1\t0\t1\t0\t50\t0\t100\t60\t60\t5\t10\tsteady\t0\t\t0\t0\t10\t8")
EVENT("CHAT_MSG_ADDON", "RWFORGE",
    "OPT\thammer\tStitch\t1\t\t0\t10\t20\t0\t100\t100\t0\t0\t\t\tA plain, sure stitch.\t")
EVENT("CHAT_MSG_ADDON", "RWFORGE", "OPT_END")
RustWrathForge_Render()
check("an empty icon field falls back to the client's own table",
    action.icon.texture == "Interface\\Icons\\Icon5956")
'''
rt.execute(test)
failed = 0
for line in rt.globals().out.values():
    print(line)
    if line.startswith("FAIL"):
        failed += 1
sys.exit(1 if failed else 0)
