-- rw_native_bridge.lua's quest_template path in a mock world: who is sent the new quest text,
-- what is remembered for later logins, and that a refusal changes nothing.
--   python run_lua_test.py quest_apply_test.lua ../rw_native_bridge.lua
local remembered, login, log = {}, nil, {}
local players = {}

local function player(name, bot)
    local p = { got = {} }
    function p:GetName() return name end
    function p:IsBot() return bot end
    function p:SendAddonMessage() end
    function p:SendPacket(packet) p.got[#p.got + 1] = packet end
    return p
end

function PrintInfo(text) log[#log + 1] = text end
function GetPlayersInWorld() return players end
function RegisterPlayerEvent(id, fn) if id == 3 then login = fn end end
function CreatePacket(opcode, size)
    local p = { opcode = opcode, size = size, body = {} }
    function p:WriteUByte(b) p.body[#p.body + 1] = b end
    return p
end
function WorldDBQuery(sql)
    local id = sql:match("INSERT IGNORE INTO rw_native_live_quest .*%((%d+)%)")
    if id then remembered[tonumber(id)] = true end
    if not sql:find("SELECT quest_id FROM rw_native_live_quest", 1, true) then return nil end
    local ids, at = {}, 1
    for quest in pairs(remembered) do ids[#ids + 1] = quest end
    if #ids == 0 then return nil end
    table.sort(ids)
    return {
        GetUInt32 = function() return ids[at] end,
        NextRow = function() at = at + 1 return ids[at] ~= nil end,
    }
end

local quest = {}
function quest.upsert(id)
    if id == 9 then return nil, "no quest_template row for 9" end
    return true, { quests = tostring(id), warnings = "" }
end
function quest.upsert_range() return true, { quests = "5,7", warnings = "7: pooled" } end
function quest.read(id) return true, { packet = string.char(81, 0, id, 127) } end
package.preload["rw_native"] = function() return { quest_template = quest } end
dofile(arg[1])

local owner, bot = player("Owner", false), player("Bot", true)
players = { owner, bot }

assert(rw_native_apply("quest_template", 5))
assert(#owner.got == 1 and #bot.got == 0, "only real players are sent the quest")
assert(owner.got[1].opcode == 0x5D and owner.got[1].size == 4)
assert(table.concat(owner.got[1].body, ",") == "81,0,5,127", "the body is copied byte for byte")
assert(remembered[5])

local ok, reason = rw_native_apply("quest_template", 9)
assert(ok == nil and reason:find("no quest_template row"), "a refusal is passed on")
assert(#owner.got == 1 and not remembered[9], "a refusal sends and remembers nothing")

assert(rw_native_apply_range("quest_template", 1, 8))
assert(#owner.got == 3 and remembered[7] and not remembered[6], "a range covers the quests it names")

local late = player("Late", false)
login(3, late)
assert(#late.got == 2, "a later login gets every changed quest")
login(3, bot)
assert(#bot.got == 0)

quest.read = function() error("boom") end
assert(rw_native_apply("quest_template", 5), "a failed send does not hide the apply")
assert(log[#log - 1]:find("not sent"), "and is logged")

-- An older DLL without the table: logins still work, the apply is refused in words.
rw_native.quest_template = nil
login(3, player("Old", false))
assert(select(2, rw_native_apply("quest_template", 5)):find("unknown table"))
print("quest apply: ok")
