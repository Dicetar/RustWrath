-- Mock world for rustwrath_server_panel.lua (no server): a player with the RW channel and
-- without it, clicks, HELLO, UPDATE, CLOSE, and a vendor stock list as the probe panel.
-- Run server_panel_test.py.
local out = {}
local function check(name, ok)
    table.insert(out, (ok and "PASS " or "FAIL ") .. name)
end

function PrintInfo(text) end
local SERVER, HOOKS = {}, {}
function RegisterServerEvent(id, fn) SERVER[id] = fn end
function RegisterPlayerEvent(id, fn) HOOKS[id] = fn end
function GetPlayerByGUID() return P end

local P = { guid = 7, channel = {}, whisper = {} }
function P:GetGUIDLow() return self.guid end
function P:SendRW(prefix, text)
    table.insert(self.channel, prefix .. "\t" .. text)
    return true
end
function P:SendAddonMessage(prefix, text, kind, target)
    table.insert(self.whisper, prefix .. "\t" .. text)
    self.last_kind, self.last_target = kind, target
end
P.msgs = {}
function P:SendBroadcastMessage(text) table.insert(self.msgs, text) end

dofile(SCRIPT)

local clicks, closed = {}, false
RustWrathPanel.Define("probe", {
    title = "A Probe",
    rows = {
        { id = 1, kind = "text", text = "a\tb\nc" },
        { id = 2, kind = "icon", icon = "Interface\\Icons\\INV_Misc_Bag", text = "bag" },
        { id = 3, kind = "item", entry = 2589, button = "use", text = "linen" },
        { id = 4, kind = "button", button = "ok", text = "OK" },
        { id = 5, kind = "nope" },
    },
    on_click = function(_, row_id, button) table.insert(clicks, row_id .. ":" .. button) end,
    on_close = function() closed = true end,
})

P.channel = {}
check("show returns true", RustWrathPanel.Show(P, "probe") == true)
check("open record", P.channel[1] == "RWPANEL\tOPEN\tprobe\tA Probe")
check("text row, TAB and LF became spaces", P.channel[2] == "RWPANEL\tROW\tprobe\t1\ttext\ta b c")
check("icon row", P.channel[3] == "RWPANEL\tROW\tprobe\t2\ticon\tInterface\\Icons\\INV_Misc_Bag\tbag")
check("item row", P.channel[4] == "RWPANEL\tROW\tprobe\t3\titem\t2589\tuse\tlinen")
check("button row", P.channel[5] == "RWPANEL\tROW\tprobe\t4\tbutton\tok\t\tOK")
check("an unknown kind is skipped and END closes the listing", #P.channel == 6 and P.channel[6] == "RWPANEL\tEND\tprobe")
check("open on this player", RustWrathPanel.IsOpen(P, "probe") == true)

SERVER[30](30, P, 7, "RWPANEL", "CLICK\tprobe\t4\tok", P)
check("a button row's click reaches on_click", clicks[1] == "4:ok")
SERVER[30](30, P, 7, "RWPANEL", "CLICK\tnope\t1\tok", P)
check("a click for a panel not open is ignored", #clicks == 1)
SERVER[30](30, P, 7, "RWPANEL", "CLICK\tprobe\t4\tok", { GetGUIDLow = function() return 8 end })
check("a click from another player's target is ignored", #clicks == 1)

P.channel = {}
SERVER[30](30, P, 7, "RWPANEL", "CLICK\tprobe\t0\tclose", P)
check("the close click runs on_close", closed == true)
check("the close click answers CLOSE", P.channel[1] == "RWPANEL\tCLOSE\tprobe")
check("the closed panel is forgotten", RustWrathPanel.IsOpen(P, "probe") == false)
SERVER[30](30, P, 7, "RWPANEL", "CLICK\tprobe\t4\tok", P)
check("a click after close is ignored", #clicks == 1)

RustWrathPanel.Show(P, "probe")
P.channel = {}
SERVER[30](30, P, 7, "RWPANEL", "HELLO", P)
check("HELLO resends the open panel", P.channel[1] == "RWPANEL\tOPEN\tprobe\tA Probe" and P.channel[#P.channel] == "RWPANEL\tEND\tprobe")

P.channel = {}
check("update returns true", RustWrathPanel.Update(P, "probe", { id = 1, kind = "text", text = "new" }) == true)
check("update record", P.channel[1] == "RWPANEL\tUPDATE\tprobe\t1\ttext\tnew")
check("update of an undefined panel sends nothing", RustWrathPanel.Update(P, "nope", { id = 1, kind = "text" }) == false)

-- The whisper fallback: no SendRW on this server, the stock 255-byte lane.
local rw = P.SendRW
P.SendRW = nil
P.whisper = {}
RustWrathPanel.Define("long", { title = "Long", rows = {
    { id = 1, kind = "text", text = string.rep("x", 400) },
} })
RustWrathPanel.Show(P, "long")
check("fallback keeps the prefix", P.whisper[1]:sub(1, 7) == "RWPANEL")
check("fallback is a whisper to oneself", P.last_kind == 7 and P.last_target == P)
check("fallback line fits the 255-byte cap", #P.whisper[1] <= 255)
check("fallback keeps the record head", P.whisper[2]:find("ROW\tlong\t1\ttext\t", 1, true) ~= nil)
P.SendRW = rw

-- `.rwpanel`: the in-game demo command, its Update button and its Done.
P.channel = {}
HOOKS[42](42, P, "rwpanel")
check("the rwpanel command opens the demo", P.channel[1] == "RWPANEL\tOPEN\tdemo\tServer-driven panel"
    and P.channel[#P.channel] == "RWPANEL\tEND\tdemo")
P.channel = {}
SERVER[30](30, P, 7, "RWPANEL", "CLICK\tdemo\t4\tupdate", P)
check("the demo's Update button updates row 1", P.channel[1] == "RWPANEL\tUPDATE\tdemo\t1\ttext\tUpdated 1 time(s).")
check("the demo answers the click in chat", P.msgs[1] == "[rwpanel] row 4, button update")

-- The demo port: a vendor's stock as a generic panel, one item row per stock line with a Buy
-- button, an update after a buy, and a Done button that closes.
local STOCK = { { entry = 2589, price = 13, left = 20 }, { entry = 2320, price = 100, left = 5 } }
local bought = {}
RustWrathPanel.Define("vendor_demo", {
    title = "Thomas Miller",
    rows = function()
        local rows = {}
        for i, item in ipairs(STOCK) do
            rows[#rows + 1] = { id = i, kind = "item", entry = item.entry, button = "buy",
                text = item.price .. "c x" .. item.left }
        end
        rows[#rows + 1] = { id = 99, kind = "button", button = "close", text = "Done" }
        return rows
    end,
    on_click = function(player, row_id, button)
        local item = STOCK[row_id]
        if button == "buy" and item and item.left > 0 then
            item.left = item.left - 1
            table.insert(bought, item.entry)
            RustWrathPanel.Update(player, "vendor_demo",
                { id = row_id, kind = "item", entry = item.entry, button = "buy",
                  text = item.price .. "c x" .. item.left })
        end
    end,
})
P.channel = {}
RustWrathPanel.Show(P, "vendor_demo")
check("vendor: OPEN, two items, Done, END", #P.channel == 5 and P.channel[1] == "RWPANEL\tOPEN\tvendor_demo\tThomas Miller"
    and P.channel[2] == "RWPANEL\tROW\tvendor_demo\t1\titem\t2589\tbuy\t13c x20"
    and P.channel[4] == "RWPANEL\tROW\tvendor_demo\t99\tbutton\tclose\t\tDone")
SERVER[30](30, P, 7, "RWPANEL", "CLICK\tvendor_demo\t1\tbuy", P)
check("vendor: a buy updates its row", P.channel[#P.channel] == "RWPANEL\tUPDATE\tvendor_demo\t1\titem\t2589\tbuy\t13c x19")
check("vendor: the buy reached the stock", bought[1] == 2589 and STOCK[1].left == 19)

return table.concat(out, "\n")
