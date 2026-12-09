-- Mock ALE world for rustwrath_aura_stats.lua: aura apply/remove events and a unit with the
-- S02-03 rw stat methods. Run aura_stats_test.py.
local EVENTS = {}
local APPLIED = {} -- unit guid -> stat -> source -> amount

function RegisterPlayerEvent(id, fn) EVENTS["player:" .. id] = fn end
function RegisterAllCreatureEvent(id, fn) EVENTS["creature:" .. id] = fn end

local function unit(guid, bare)
    local u = { guid = guid }
    if bare then
        return u
    end
    function u.AddRWStatMod(self, stat, source, amount)
        APPLIED[self.guid] = APPLIED[self.guid] or {}
        APPLIED[self.guid][stat] = APPLIED[self.guid][stat] or {}
        APPLIED[self.guid][stat][source] = amount
        return true
    end
    function u.RemoveRWStatMod(self, stat, source)
        local byStat = APPLIED[self.guid] and APPLIED[self.guid][stat]
        if byStat and byStat[source] ~= nil then
            byStat[source] = nil
            return true
        end
        return false
    end
    return u
end

local function aura(id, stacks)
    return { GetAuraId = function() return id end,
        GetStackAmount = function() return stacks or 1 end }
end

local function fire(kind, id, who, what, mode)
    local fn = assert(EVENTS[kind .. ":" .. id], "no handler for " .. kind .. ":" .. id)
    return fn(0, who, what, mode)
end

local function mod(guid, stat, source)
    local byStat = APPLIED[guid] and APPLIED[guid][stat]
    return byStat and byStat[source]
end

local function count(guid, stat)
    local byStat = APPLIED[guid] and APPLIED[guid][stat]
    local n = 0
    for _ in pairs(byStat or {}) do n = n + 1 end
    return n
end

dofile(SCRIPT)

local out = {}
local function check(name, ok) out[#out + 1] = (ok and "PASS " or "FAIL ") .. name end

check("all four aura events are registered",
    EVENTS["player:64"] and EVENTS["creature:5"] and EVENTS["player:67"] and EVENTS["creature:8"])
local u = unit(7)
fire("player", 64, u, aura(5001))
check("an unlisted aura adds nothing", count(7, "craft_focus") == 0)

RustWrathAuraStats.add(5001, "craft_focus", 5)
fire("player", 64, u, aura(5001))
check("an apply adds the stat", mod(7, "craft_focus", "aura:5001:craft_focus") == 5)
fire("player", 64, u, aura(5001))
check("a second apply replaces, not adds", count(7, "craft_focus") == 1
    and mod(7, "craft_focus", "aura:5001:craft_focus") == 5)
fire("player", 67, u, aura(5001), 2)
check("a remove clears it, whatever the mode", count(7, "craft_focus") == 0)

RustWrathAuraStats.add(5002, "poise", 2, { per_stack = true })
fire("creature", 5, u, aura(5002, 3))
check("a creature's aura scales by stacks", mod(7, "poise", "aura:5002:poise") == 6)
fire("creature", 5, u, aura(5002, 1))
check("a refresh at fewer stacks lowers it", mod(7, "poise", "aura:5002:poise") == 2)
fire("creature", 8, u, aura(5002), 1)
check("the creature remove clears it", count(7, "poise") == 0)

RustWrathAuraStats.add(5003, "craft_focus", 4)
RustWrathAuraStats.add(5003, "souls_stamina", 10)
fire("player", 64, u, aura(5003))
check("one aura can grant two stats", mod(7, "craft_focus", "aura:5003:craft_focus") == 4
    and mod(7, "souls_stamina", "aura:5003:souls_stamina") == 10)
fire("player", 67, u, aura(5003))
check("its remove clears both", count(7, "craft_focus") == 0 and count(7, "souls_stamina") == 0)

RustWrathAuraStats.add(5004, "poise", 1, { key = "buff_a" })
RustWrathAuraStats.add(5004, "poise", 2, { key = "buff_b" })
fire("player", 64, u, aura(5004))
check("two entries of one aura can share a stat", count(7, "poise") == 2
    and mod(7, "poise", "aura:5004:buff_a") == 1 and mod(7, "poise", "aura:5004:buff_b") == 2)
RustWrathAuraStats.add(5004, "poise", 3, { key = "buff_a" })
fire("player", 64, u, aura(5004))
check("adding the same key replaces the entry", count(7, "poise") == 2
    and mod(7, "poise", "aura:5004:buff_a") == 3)
fire("player", 67, u, aura(5004))
check("the remove clears every entry of the aura", count(7, "poise") == 0)

local bare = unit(8, true)
fire("player", 64, bare, aura(5001))
check("a build without the stat methods does nothing", true)
fire("player", 67, bare, aura(5001))
check("nor does its remove", true)
fire("player", 64, nil, nil)
fire("player", 67, u, nil)
check("nil arguments are ignored", true)
check("add refuses a bad stat", RustWrathAuraStats.add(5005, "", 1) == nil
    and RustWrathAuraStats.add("x", "poise", 1) == nil and RustWrathAuraStats.add(5005, "poise", "x") == nil)

return table.concat(out, "\n")
