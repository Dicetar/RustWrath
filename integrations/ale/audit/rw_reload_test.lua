-- Mock world for rustwrath_reload.lua (no server): captures RunCommand. Run rw_reload_test.py.
local COMMANDS = {}
function RunCommand(command) table.insert(COMMANDS, command) end

dofile(SCRIPT)

local results = {}
local function check(name, ok)
    table.insert(results, (ok and "PASS " or "FAIL ") .. name)
end

local function last()
    return COMMANDS[#COMMANDS]
end

local ok, command = RWReload("spell_ranks")
check("spell_ranks reloads", ok == true and command == "reload spell_ranks" and last() == "reload spell_ranks")

ok, command = RWReload("spell_area")
check("spell_area reuses the core command", ok == true and command == "reload spell_area")

ok, command = RWReload("spell_group_stack_rules")
check("stack rules reload", ok == true and command == "reload spell_group_stack_rules")

ok, command = RWReload("creature_template", 1234)
check("creature template by entry", ok == true and command == "reload creature_template 1234" and last() == "reload creature_template 1234")

ok, command = RWReload("creature_template")
check("creature template, whole table", ok == true and command == "reload creature_template")

local before = #COMMANDS
ok, command = RWReload("creature_template", "not a number")
check("creature template refuses a bad entry", ok == nil and command:find("positive entry") ~= nil and #COMMANDS == before)

before = #COMMANDS
ok, command = RWReload("nope")
check("unknown table refused", ok == nil and command == "no live reload for nope" and #COMMANDS == before)

-- Every listed table really maps to a reload command, and the list is sorted.
local names = RWReloadTables()
local sorted, allReload = true, true
for i, name in ipairs(names) do
    if i > 1 and names[i - 1] > name then sorted = false end
    local sent, cmd = RWReload(name)
    if sent ~= true or cmd:sub(1, 7) ~= "reload " then allReload = false end
end
check("every table in the registry reloads (" .. #names .. " tables)", allReload)
check("the registry is sorted", sorted)
check("the registry has spell_ranks", RWReload("spell_ranks") ~= nil)

-- Without ALE's global RunCommand nothing is sent.
local saved = RunCommand
RunCommand = nil
before = #COMMANDS
ok, command = RWReload("spell_ranks")
check("no RunCommand: refused, nothing sent", ok == nil and command == "RunCommand is not available" and #COMMANDS == before)
RunCommand = saved

return table.concat(results, "\n")
