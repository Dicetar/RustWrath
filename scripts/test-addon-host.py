"""Bounded Lua 5.1 checks of the host's actual embedded runner, using lupa only.

Optional installed-addon checks read selected Lua files in place. The frame/native fixture
models inputs and records outputs; it does not exercise Rust registrations, XML, rendering,
the in-house Lua VM, persistence or a server. No install content is copied to the repo.
Run: python scripts/test-addon-host.py [--addon-root <Interface/AddOns>]
"""

import argparse
from pathlib import Path
import re
import unittest

import lupa.lua51 as lua51


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "crates/benilla-ui/src/script/wrath_security.rs"
UNIT_WATCH_SOURCE = ROOT / "crates/benilla-ui/src/script/secure.rs"
ADDONS = None
FIXTURE = r"""
Frames = {}
local methods = {}
function CreateFrame(kind, name, parent, template)
    local f = setmetatable({name = name, parent = parent, children = {}, attrs = {},
        scripts = {}, events = {}, shown = true, protected = true}, {__index = methods})
    Frames[#Frames + 1] = f
    if parent then parent.children[#parent.children + 1] = f end
    if name then _G[name] = f end
    return f
end
function methods:GetName() return self.name end
function methods:GetParent() return self.parent end
function methods:GetChildren() return unpack(self.children) end
function methods:GetAttribute(key) return self.attrs[key] end
function methods:SetAttribute(key, value) self.attrs[key] = value end
function methods:IsProtected() return self.protected, self.protected end
function methods:SetScript(key, fn) self.scripts[key] = fn end
function methods:HookScript(key, fn) self.scripts[key] = fn end
function methods:RegisterEvent(key) self.events[key] = true end
function methods:Show() self.shown = true end
function methods:Hide() self.shown = false end
function methods:IsShown() return self.shown end
function methods:IsVisible() return self.shown and (not self.parent or self.parent:IsVisible()) end
function methods:GetRect() return unpack(self.rect or {0, 0, 20, 20}) end
function methods:GetEffectiveScale() return self.scale or 1 end
function methods:GetFrameLevel() return 1 end
function methods:CreateTexture() return CreateFrame('Texture') end
function methods:CreateFontString() return CreateFrame('FontString') end
function methods:GetHighlightTexture() return CreateFrame('Texture') end
function methods:SetText(text) self.text = text end
function methods:SetChecked(value) self.checked = value end
function methods:GetChecked() return self.checked end
function methods:Enable() self.enabled = true end
function methods:Disable() self.enabled = false end
-- Visual setters have no behavior assertions in this fixture.
for _, key in ipairs({'SetSize', 'SetPoint', 'SetFrameLevel', 'SetBackdrop',
    'RegisterForClicks', 'RegisterForDrag', 'SetTexCoord', 'SetTexture',
    'SetHighlightTexture', 'SetWidth', 'SetJustifyH'}) do
    methods[key] = function() end
end
function IsFixtureFrame(f) return type(f) == 'table' and f.attrs ~= nil end
function Fire(event, ...)
    for _, f in ipairs(Frames) do
        if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
    end
end
"""


class UnitWatchChecks(unittest.TestCase):
    def setUp(self):
        self.lua = lua51.LuaRuntime(unpack_returned_tuples=True)
        self.lua.execute(FIXTURE)
        frame_source = SOURCE.read_text(encoding="utf-8")
        frame_block = re.search(r'const FRAME_HANDLE_LUA: &str = r##"(.*?)"##;', frame_source, re.S)
        self.assertIsNotNone(frame_block, "embedded frame handles moved; update the harness")
        frame_init = self.lua.execute(frame_block.group(1))
        frame_init(self.lua.globals().IsFixtureFrame)
        self.lua.execute("""
            Clock = 0; Present = {}; Lookups = 0
            function GetTime() return Clock end
            function UnitExists(unit) Lookups = Lookups + 1; return Present[unit] end
            function CheckWatchFrame(frame)
                assert(IsFixtureFrame(frame), 'unit watch requires a frame')
                return frame
            end
            function CanChangeFixture(frame) return not frame.blocked end
            CursorX = 0; CursorY = 0
            function GetCursorPosition() return CursorX, CursorY end
            A = CreateFrame('Frame'); B = CreateFrame('Frame')
        """)
        source = UNIT_WATCH_SOURCE.read_text(encoding="utf-8")
        block = re.search(r'const UNIT_WATCH_LUA: &str = r##"(.*?)"##;', source, re.S)
        self.assertIsNotNone(block, "embedded unit watch moved; update the harness")
        init = self.lua.execute(block.group(1))
        self.lua.globals().TickUnitWatches = init(
            self.lua.globals().CheckWatchFrame, self.lua.globals().CanChangeFixture
        )
        auto_block = re.search(r'const AUTO_HIDE_LUA: &str = r##"(.*?)"##;', source, re.S)
        self.assertIsNotNone(auto_block, "embedded auto-hide moved; update the harness")
        auto_init = self.lua.execute(auto_block.group(1))
        self.lua.globals().TickAutoHide = auto_init(
            self.lua.globals().CheckWatchFrame, self.lua.globals().CanChangeFixture
        )

    def check(self, source):
        self.lua.execute(source)

    def test_registration_visibility_and_unregister(self):
        self.check("""
            A:SetAttribute('unit', 'target')
            RegisterUnitWatch(GetFrameHandle(A))
            assert(UnitWatchRegistered(A) and not A:IsShown())
            assert(UnitWatchRegistered(GetFrameHandle(A)))
            Present.target = true
            RegisterUnitWatch(A, false)
            assert(A:IsShown())
            UnregisterUnitWatch(GetFrameHandle(A))
            assert(not UnitWatchRegistered(A) and A:IsShown())
            assert(not UnitWatchRegistered(GetFrameHandle(A)))
            Present.target = false; TickUnitWatches()
            assert(A:IsShown())
            UnregisterUnitWatch(A)
            assert(not pcall(RegisterUnitWatch, {}))
            assert(not pcall(RegisterUnitWatch, nil))
            assert(not pcall(UnregisterUnitWatch, {}))
            assert(not pcall(UnregisterUnitWatch, nil))
            assert(not UnitWatchRegistered(nil) and not UnitWatchRegistered({}))
        """)

    def test_state_mode_sets_booleans_only_on_changes(self):
        self.check("""
            A:SetAttribute('unit', 'focus')
            local writes, setter = 0, A.SetAttribute
            A.SetAttribute = function(self, key, value)
                writes = writes + 1; setter(self, key, value)
            end
            RegisterUnitWatch(A, 0) -- Lua treats 0 as true.
            assert(A:GetAttribute('state-unitexists') == false and A:IsShown())
            TickUnitWatches(); assert(writes == 1)
            Present.focus = 1; Clock = 0.3; TickUnitWatches()
            assert(A:GetAttribute('state-unitexists') == true and writes == 2)
            Clock = 0.6; TickUnitWatches(); assert(writes == 2)
            A:Hide(); Present.focus = false; Clock = 0.9; TickUnitWatches()
            assert(A:GetAttribute('state-unitexists') == false and not A:IsShown())
        """)

    def test_poll_interval_event_refresh_and_per_scan_cache(self):
        self.check("""
            A:SetAttribute('unit', 'target'); B:SetAttribute('unit', 'target')
            RegisterUnitWatch(A); RegisterUnitWatch(B)
            Lookups = 0; TickUnitWatches(); assert(Lookups == 1)
            Clock = 0.1; Present.target = true; TickUnitWatches()
            assert(Lookups == 1 and not A:IsShown() and not B:IsShown())
            Fire('PLAYER_TARGET_CHANGED'); TickUnitWatches()
            assert(Lookups == 2 and A:IsShown() and B:IsShown())
            Present.target = false; Clock = 0.2; TickUnitWatches()
            assert(Lookups == 2 and A:IsShown())
            Clock = 0.4; TickUnitWatches()
            assert(Lookups == 3 and not A:IsShown() and not B:IsShown())
        """)

    def test_stock_unit_resolver_overrides_raw_attribute(self):
        self.check("""
            A:SetAttribute('unit', 'target'); Present.target = true
            function SecureButton_GetUnit(frame) assert(frame == A); return 'focus' end
            RegisterUnitWatch(A); assert(not A:IsShown())
            Present.focus = true; Clock = 0.3; TickUnitWatches(); assert(A:IsShown())
            SecureButton_GetUnit = function() return nil end
            Clock = 0.6; TickUnitWatches(); assert(not A:IsShown())
        """)


class AutoHideChecks(unittest.TestCase):
    setUp = UnitWatchChecks.setUp
    check = UnitWatchChecks.check

    def test_entry_exit_delay_reentry_and_one_shot_hide(self):
        self.check("""
            A.rect = {10, 10, 20, 20}; CursorX = 100; CursorY = 100
            GetFrameHandle(A):RegisterAutoHide(0.5)
            Clock = 100; TickAutoHide(); assert(A:IsShown())
            CursorX = 20; CursorY = 20; TickAutoHide()
            CursorX = 100; Clock = 100.1; TickAutoHide()
            Clock = 100.3; TickAutoHide(); assert(A:IsShown())
            CursorX = 20; Clock = 100.4; TickAutoHide()
            CursorX = 100; Clock = 100.5; TickAutoHide()
            Clock = 100.9; TickAutoHide(); assert(A:IsShown())
            Clock = 101.1; TickAutoHide()
            assert(not A:IsShown() and A:GetAttribute('statehidden') == true)
            A:Show(); Clock = 200; TickAutoHide(); assert(A:IsShown())
        """)

    def test_added_scaled_rect_and_fresh_registration_rule(self):
        self.check("""
            A.rect = {10, 10, 20, 20}; B.rect = {50, 50, 20, 20}; B.scale = 2
            GetFrameHandle(A):RegisterAutoHide(0.2)
            GetFrameHandle(A):AddToAutoHide(GetFrameHandle(B))
            assert(not pcall(function() GetFrameHandle(A):AddToAutoHide({}) end))
            CursorX = 110; CursorY = 110; TickAutoHide()
            assert(not pcall(AddToAutoHide, A, B))
            CursorX = 500; Clock = 0.1; TickAutoHide()
            Clock = 0.2; TickAutoHide(); assert(A:IsShown())
            Clock = 0.4; TickAutoHide(); assert(not A:IsShown())
        """)

    def test_move_hide_unregister_and_zero_delay(self):
        self.check("""
            A.rect = {10, 10, 20, 20}; CursorX = 20; CursorY = 20
            A.blocked = true; RegisterAutoHide(A, 0); TickAutoHide()
            A.blocked = false; CursorX = 500; TickAutoHide(); assert(A:IsShown())
            CursorX = 20
            RegisterAutoHide(A, 0); TickAutoHide()
            A.rect = {80, 10, 20, 20}; CursorX = 500; TickAutoHide()
            Clock = 100; TickAutoHide(); assert(A:IsShown())
            RegisterAutoHide(A, 0); A:Hide(); TickAutoHide(); A:Show()
            TickAutoHide(); assert(A:IsShown())
            RegisterAutoHide(A, -1); CursorX = 90; TickAutoHide()
            GetFrameHandle(A):UnregisterAutoHide(); CursorX = 500
            TickAutoHide(); assert(A:IsShown())
            RegisterAutoHide(A, -1); CursorX = 90; TickAutoHide()
            CursorX = 500; TickAutoHide(); assert(not A:IsShown())
        """)


class HostChecks(unittest.TestCase):
    def setUp(self):
        self.lua = lua51.LuaRuntime(unpack_returned_tuples=True)
        self.lua.execute(FIXTURE)
        source = SOURCE.read_text(encoding="utf-8")
        block = re.search(r'const FRAME_HANDLE_LUA: &str = r##"(.*?)"##;', source, re.S)
        self.assertIsNotNone(block, "embedded host runner moved; update the harness")
        init = self.lua.execute(block.group(1))
        _, _, _, runner = init(self.lua.globals().IsFixtureFrame)
        self.lua.globals().RunHost = runner
        self.lua.execute("A = CreateFrame('Frame', 'HeaderA'); B = CreateFrame('Button', 'ChildB', A)")

    def check(self, source):
        self.lua.execute(source)

    def load_addon(self, folder, relative):
        if ADDONS is None:
            self.skipTest("pass --addon-root for read-only installed-addon checks")
        path = ADDONS / folder / relative
        self.lua.execute(path.read_text(encoding="utf-8-sig"), folder, name=str(path))

    def test_header_globals_persist_and_owner_is_header(self):
        self.check("""
            RunHost(A, B, 'self', 'count = (count or 0) + 1')
            local count, same = RunHost(A, B, 'self', 'return count, owner == control')
            assert(count == 1 and same)
            assert(RunHost(A, B, 'self', 'return owner:GetName()') == 'HeaderA')
        """)

    def test_headers_are_isolated_and_global_table_is_restricted(self):
        self.check("""
            RunHost(A, A, 'self', '_G.private = 19; assert(_G == _G._G)')
            assert(RunHost(A, B, 'self', 'return private') == 19)
            assert(RunHost(B, B, 'self', 'return private') == nil)
            assert(private == nil)
            assert(RunHost(A, A, 'self', 'return os == nil and loadstring == nil'))
        """)

    def test_child_updates_share_environment_with_runfor(self):
        self.check("""
            B:SetAttribute('_childupdate-help', 'assist = message')
            GetFrameHandle(A):ChildUpdate('help', 'focus')
            GetFrameHandle(A):RunFor(GetFrameHandle(B), [[
                assert(self:GetName() == 'ChildB')
                self:SetAttribute('unit', assist)
                assert(owner:GetName() == 'HeaderA')
            ]])
            assert(B:GetAttribute('unit') == 'focus')
        """)

    def test_nested_run_and_errors_preserve_environment(self):
        self.check("""
            GetFrameHandle(A):Run([[
                count = 40
                control:Run('count = count + 1')
                assert(count == 41)
            ]])
            assert(not pcall(RunHost, A, B, 'self', 'count = count + 1; error("fixture")'))
            assert(RunHost(A, B, 'self', 'return count') == 42)
            assert(not pcall(RunHost, A, B, 'self', 'invalid lua @'))
            assert(RunHost(A, A, 'self', 'return count') == 42)
        """)

    def test_runner_signatures_and_nil_return_positions(self):
        self.check("""
            local a, b, c = RunHost(A, B, 'self,stateid,newstate',
                'return stateid, nil, newstate', 'vis', 'hide')
            assert(a == 'vis' and b == nil and c == 'hide')
            local a, b, c = RunHost(A, B, 'self,button,down',
                'return self:GetName(), button, down', 'RightButton', false)
            assert(a == 'ChildB' and b == 'RightButton' and c == false)
        """)

    def test_handles_remain_cached_and_reject_plain_tables(self):
        self.check("""
            local h = GetFrameHandle(A)
            assert(h == GetFrameHandle(A) and h == GetFrameHandle(h))
            assert(GetFrameHandle({}) == nil)
            assert(GetFrameHandle(B):GetParent() == h)
            assert(not pcall(function() h.injected = true end))
        """)

    def test_installed_wmquestie_load_order_and_filter(self):
        self.load_addon("WMQuestieCompat", "WMQuestieCompat.lua")
        self.check("""
            local errors = 0
            Questie = {db = {char = {TrackedQuests = {[900001] = true}, AutoUntrackedQuests = {}}},
                Error = function() errors = errors + 1 end}
            Fire('ADDON_LOADED', 'Unrelated')
            assert(not Questie._wmQuestieCompatPatched)
            Fire('ADDON_LOADED', 'Questie-335')
            local patched = Questie.Error
            Fire('PLAYER_LOGIN')
            assert(Questie.Error == patched)
            Questie:Error('Missing quest 900001,1 during tracker update')
            assert(errors == 0 and Questie.db.char.TrackedQuests[900001] == nil)
            assert(Questie.db.char.AutoUntrackedQuests[900001])
            Questie:Error('Missing quest 12,1 during tracker update')
            Questie:Error('other error')
            assert(errors == 2)
        """)

    def test_installed_wmbridge_hello_fallback_and_kill_tuple(self):
        self.check("""
            SlashCmdList = {}; NUM_CHAT_WINDOWS = 0; Joins = {}; Sends = {}; Confirmed = false
            function ChatFrame_AddMessageEventFilter() end
            function GetChannelName() return Confirmed and 1 or 0 end
            function JoinTemporaryChannel(name) Joins[#Joins + 1] = name end
            function UnitName() return 'Fixture' end
            function UnitGUID() return '0x0000000000000001' end
            function time() return 1 end
            function GetTime() return 0 end
            Hooks = {}
            function hooksecurefunc(name, fn) Hooks[name] = fn end
            function SendAddonMessage(prefix, body, kind, target)
                if kind == 'CHANNEL' then error('Unknown addon chat type') end
                Sends[#Sends + 1] = {prefix, body, kind, target}
            end
        """)
        self.load_addon("WMBridge", "WMBridge.lua")
        self.check("""
            Fire('PLAYER_LOGIN')
            assert(#Joins >= 1 and Joins[1] == 'WMBridgePrivate')
            WMBridgeFrame.scripts.OnUpdate(WMBridgeFrame, 0.5)
            assert(#Sends == 1 and Sends[1][1] == 'WMBRIDGE')
            assert(Sends[1][2]:find('type=HELLO', 1, true))
            assert(Sends[1][3] == 'WHISPER' and Sends[1][4] == 'Fixture')
            Confirmed = true
            Fire('CHAT_MSG_CHANNEL_NOTICE', 'YOU_JOINED')
            Fire('COMBAT_LOG_EVENT_UNFILTERED', 1, 'PARTY_KILL', '0x1', 'Fixture', 0,
                 '0xF130000001000002', 'Creature', 0)
            assert(#Sends == 2 and Sends[2][2]:find('type=KILL', 1, true))
            assert(Sends[2][3] == 'WHISPER')
            Fire('COMBAT_LOG_EVENT_UNFILTERED', 1, 'PARTY_KILL', '0x2', 'Other', 0,
                 '0xF130000001000002', 'Creature', 0)
            assert(#Sends == 2)
        """)

    def test_installed_bagnon_live_and_cached_item_shapes(self):
        self.check("""
            Bagnon = {BagSlotInfo = {IsCached = function() return Cached end}}
            function LibStub() return {GetAddon = function() return Bagnon end} end
            function GetContainerItemInfo() return 'icon', 3, true, -1, false, false, 'item:1' end
            function GetItemInfo() return 'Fixture', 'item:1', 2 end
            BagnonDB = {GetItemData = function() return 'item:2', 4, 'cached-icon', 1 end}
        """)
        self.load_addon("Bagnon", "utility/itemSlotInfo.lua")
        self.check("""
            local icon, count, locked, quality, readable, lootable, link = Bagnon.ItemSlotInfo:GetItemInfo('Fixture', 0, 1)
            assert(icon == 'icon' and count == 3 and locked and quality == 2)
            assert(readable == false and lootable == false and link == 'item:1')
            Cached = true
            local icon, count, locked, quality, _, _, link = Bagnon.ItemSlotInfo:GetItemInfo('Fixture', 0, 1)
            assert(icon == 'cached-icon' and count == 4 and locked == nil and quality == 1 and link == 'item:2')
            assert(Bagnon.ItemSlotInfo:IsLocked('Fixture', 0, 1) == false)
        """)

    def test_installed_bartender_assist_survives_action_refresh(self):
        if ADDONS is None:
            self.skipTest("pass --addon-root for read-only installed-addon checks")
        source = (ADDONS / "bartender4/actionbutton.lua").read_text(encoding="utf-8-sig")
        # Exercise only installed snippets, without copying proprietary interface templates.
        for attribute in ("_childupdate-assist-help", "UpdateAutoAssist"):
            match = re.search(r'SetAttribute\(["\']' + re.escape(attribute) + r'["\'],\s*\[\[(.*?)\]\]', source, re.S)
            self.assertIsNotNone(match, f"installed Bartender snippet moved: {attribute}")
            self.lua.globals().B.SetAttribute(self.lua.globals().B, attribute, match.group(1))
        self.check("""
            function GetActionInfo() return 'spell', 1, 'spell' end
            function IsHelpfulSpell() return 1 end
            function IsHarmfulSpell() return nil end
            B:SetAttribute('autoassist', true)
            B:SetAttribute('action', 1)
            local control = GetFrameHandle(A)
            control:ChildUpdate('assist-help', 'focus')
            control:RunFor(GetFrameHandle(B), B:GetAttribute('UpdateAutoAssist'))
            assert(B:GetAttribute('unit') == 'focus' and B:GetAttribute('assisttype') == 1)
            control:ChildUpdate('assist-help', 'target')
            control:RunFor(GetFrameHandle(B), B:GetAttribute('UpdateAutoAssist'))
            assert(B:GetAttribute('unit') == 'target')
        """)

    def test_installed_multiclass_spellbook_combat_deferral(self):
        self.check("""
            SpellBookFrame = CreateFrame('Frame'); BOOKTYPE_PET = 'pet'; BOOKTYPE_SPELL = 'spell'
            WM_MulticlassSpellClasses = {}
            function InCombatLockdown() return Combat end
            function UIDropDownMenu_SetWidth() end
            function UIDropDownMenu_SetText() end
            function UIDropDownMenu_Initialize() end
            function GetNumSpellTabs() return 0 end
        """)
        self.load_addon("WM_Multiclass", "WM_MulticlassSpellbook.lua")
        self.check("""
            local book = WM_MulticlassSpellbook
            book:SetClasses(3)
            assert(book:IsShown())
            Combat = true
            book:SetClasses(1)
            assert(book:IsShown())
            Combat = false
            Fire('PLAYER_REGEN_ENABLED')
            assert(not book:IsShown())
            book:SetClasses(3)
            SpellBookFrame.bookType = BOOKTYPE_PET
            book:Refresh()
            assert(not book:IsShown())
        """)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--addon-root", type=Path)
    args, remaining = parser.parse_known_args()
    ADDONS = args.addon_root
    unittest.main(argv=[__file__, *remaining], verbosity=2)
