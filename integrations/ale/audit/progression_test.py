# Mock check of integrations/ale/rustwrath_progression.lua under pip lupa (its own Lua; never the
# Cheat Engine DLL). Usage: python integrations/ale/audit/progression_test.py [script path]
import re, sys, lupa

import os
path = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), '..', 'rustwrath_progression.lua')
src = open(path, encoding='utf-8').read()
PRE = r'''
EVENTS = {}; OUT = {}; LOG = {}
function PrintInfo(t) LOG[#LOG+1] = t end
function RegisterPlayerEvent(e, f) EVENTS[e] = f end
function GetPlayersInWorld() return {} end
function mkplayer(rewarded, opts)
  opts = opts or {}
  local p = {}; local qs = {}
  function p:GetQuestRewardStatus(id) return rewarded[id] == true end
  function p:SendBroadcastMessage(t) OUT[#OUT+1] = t end
  function p:SendAreaTriggerMessage(t) OUT[#OUT+1] = "AT:" .. t end
  function p:GetGUIDLow() return opts.guid or 7 end
  function p:GetLevel() return opts.level or 60 end
  function p:GetAccountName() return opts.account or "OWNER" end
  function p:GetGroup() return opts.group end
  function p:GetMapId() return 1 end
  function p:GetInstanceId() return opts.instance or 1 end
  p.dist = opts.dist or 5; function p:GetDistance(o) return o.dist end
  function p:GetName() return opts.name or "Tester" end
  function p:AddQuest(q) if not opts.full then qs[q] = 1 end end
  function p:GetQuestStatus(q) return qs[q] or 0 end
  function p:CompleteQuest(q) qs[q] = 2 end
  function p:RewardQuest(q) if opts.broken then return end; qs[q] = 6; rewarded[q] = true; EVENTS[54](54, p, {GetId=function() return q end}) end
  return p
end
'''

def run(code, gates):
    L = lupa.LuaRuntime()
    L.execute(PRE)
    switched = re.sub(r'^local SOLO_GATES = (true|false)$', 'local SOLO_GATES = %s' % ('true' if gates else 'false'), src, count=1, flags=re.M)
    assert switched.count('local SOLO_GATES = %s' % ('true' if gates else 'false')) == 1
    L.execute(switched)
    L.execute(code)

# Gates off: .progress, announcements, login quiet, kill ignored.
run(r'''
local p = mkplayer({[66001]=true,[66002]=true,[66003]=true})
assert(EVENTS[42](42, p, "progress") == false)
assert(EVENTS[42](42, p, "alch") == nil)
for _, l in ipairs(OUT) do print(l) end; assert(#OUT == 3)
OUT = {}
EVENTS[3](3, p)
local q = {GetId=function() return 66004 end}
EVENTS[54](54, p, q); assert(#OUT == 0, "login quiet")
local realtime = os.time; os.time = function() return realtime() + 60 end
EVENTS[54](54, p, q); assert(#OUT == 3)
OUT = {}; EVENTS[54](54, p, {GetId=function() return 12345 end}); assert(#OUT == 0)
OUT = {}; EVENTS[7](7, p, {GetEntry=function() return 10363 end}); assert(#OUT == 0, "gates off")
local top = {} for i=66001,66018 do top[i]=true end
OUT = {}; EVENTS[42](42, mkplayer(top), "progression"); assert(OUT[3]:find("last tier"))
print("off OK")
''', False)

# Gates on.
run(r'''
local bot = mkplayer({}, {account="RNDBOT123", guid=9})
local low = mkplayer({}, {level=55, guid=10})
local far = mkplayer({}, {dist=500, guid=11})
local other = mkplayer({}, {instance=2, guid=14})
local p
p = mkplayer({[66001]=true}, {group={GetMembers=function() return {p, bot, low, far, other} end}})
EVENTS[3](3, p)
local realtime = os.time; os.time = function() return realtime() + 60 end
OUT = {}; EVENTS[42](42, p, "progress"); for _, l in ipairs(OUT) do print(l) end
assert(OUT[4] and OUT[4]:find("Overlord Wyrmthalak"))
OUT = {}; EVENTS[7](7, p, {GetEntry=function() return 10363 end})
for _, l in ipairs(OUT) do print(l) end
assert(p:GetQuestRewardStatus(66003), "tier 3 recorded")
assert(not p:GetQuestRewardStatus(66002), "only the gate's own quest")
assert(not bot:GetQuestRewardStatus(66003), "bot skipped")
assert(not far:GetQuestRewardStatus(66003), "far skipped")
assert(not other:GetQuestRewardStatus(66003), "another instance of the map skipped")
-- the module counts kills at any level; so does the gate
assert(low:GetQuestRewardStatus(66003), "low-level member recorded")
-- lower gate after higher: nothing
OUT = {}; EVENTS[7](7, p, {GetEntry=function() return 9019 end}); assert(#OUT == 0)
-- full quest log: told, nothing recorded
local full = mkplayer({}, {full=true, guid=12})
OUT = {}; EVENTS[7](7, full, {GetEntry=function() return 9019 end}); assert(OUT[1]:find("quest log is full"))
assert(not full:GetQuestRewardStatus(66001))
-- a reward that does not record is told and logged
local broken = mkplayer({}, {broken=true, guid=13})
OUT = {}; LOG = {}; EVENTS[7](7, broken, {GetEntry=function() return 9019 end})
assert(OUT[1]:find("did not record") and LOG[1]:find("did not record"))
-- a pet or totem killing blow credits its owner (event 58)
local hunter = mkplayer({}, {guid=15})
OUT = {}; EVENTS[58](58, hunter, {GetEntry=function() return 9019 end})
assert(hunter:GetQuestRewardStatus(66001), "pet kill recorded")
-- a kill that is not a gate does nothing
OUT = {}; EVENTS[7](7, p, {GetEntry=function() return 448 end}); assert(#OUT == 0)
print("on OK")
''', True)
