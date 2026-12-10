local LOG = {}
function PrintInfo(s) LOG[#LOG + 1] = s end
local HANDLERS = {}
function RegisterPlayerEvent(ev, fn) HANDLERS[ev] = HANDLERS[ev] or {}; table.insert(HANDLERS[ev], fn) end
function CreateLuaEvent(fn) fn() end
function CharDBQuery() return nil end
local WSQL, VENDOR_ADDS, VENDOR_REMOVES, APPLIED, ITEM_EVENTS, GOSSIP = {}, {}, {}, {}, {}, {}
-- Task 6: two innkeepers (map 0 facing +x at the origin, map 1 facing +y) and the stone-lore
-- spawns saved so far (what a reload's DB query finds).
local LORE_SPAWNS, CR_GOSSIP, CR_EVENTS = {}, {}, {}
local function rows_of(rows)
    local i = 1
    return { GetUInt32 = function(_, c) return rows[i][(c or 0) + 1] end,
        GetFloat = function(_, c) return rows[i][(c or 0) + 1] end,
        NextRow = function() i = i + 1 return rows[i] ~= nil end }
end
function WorldDBQuery(s)
    WSQL[#WSQL + 1] = s
    if s:find("creature_template", 1, true) then
        local rows, i = { 111, 222 }, 1
        return { GetUInt32 = function() return rows[i] end,
            NextRow = function() i = i + 1 return rows[i] ~= nil end }
    end
    if s:find("FROM `creature` WHERE `id1` IN", 1, true) then
        return rows_of({ { 0, 0, 0, 0, 0 }, { 1, 100, 100, 5, math.pi / 2 } })
    end
    local entry, map, x, y = s:match("FROM `creature` WHERE `id1` = (%d+) AND `map` = (%d+) AND ABS%(`position_x` %- ([%-%d%.]+)%) < %d+ AND ABS%(`position_y` %- ([%-%d%.]+)%)")
    if entry then
        for _, sp in ipairs(LORE_SPAWNS) do
            if sp.entry == tonumber(entry) and sp.map == tonumber(map) and math.abs(sp.x - tonumber(x)) < 6
                and math.abs(sp.y - tonumber(y)) < 6 then
                return rows_of({ { 1 } })
            end
        end
    end
    return nil
end
local NPCFLAGS = {}
function PerformIngameSpawn(kind, entry, map, inst, x, y, z, o, save)
    local sp = { kind = kind, entry = entry, map = map, x = x, y = y, z = z, o = o, save = save }
    LORE_SPAWNS[#LORE_SPAWNS + 1] = sp
    return { SetNPCFlags = function(_, f) NPCFLAGS[#NPCFLAGS + 1] = f end, GetEntry = function() return entry end }
end
function RegisterCreatureGossipEvent(entry, ev, fn) CR_GOSSIP[entry .. ":" .. ev] = fn end
function RegisterCreatureEvent(entry, ev, fn) CR_EVENTS[entry .. ":" .. ev] = fn end
function VendorRemoveItem(v, i) VENDOR_REMOVES[#VENDOR_REMOVES + 1] = { v, i } end
function AddVendorItem(v, i) VENDOR_ADDS[#VENDOR_ADDS + 1] = { v, i } end
function rw_native_apply(kind, id) APPLIED[#APPLIED + 1] = kind .. ":" .. id return true end
function RegisterItemEvent(entry, ev, fn) ITEM_EVENTS[entry] = fn end
function RegisterPlayerGossipEvent(menu, ev, fn) GOSSIP[menu] = fn end
-- the movesets script is not loaded: stand in for its group lookup
function rw_weapon_group(item) return item.group end

dofile(arg[1])
local W = RUSTWRATH_WEAPON_SKILLS
local function ser(t)
    if type(t) ~= "table" then return tostring(t) end
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    local out = {}
    for _, k in ipairs(keys) do
        local v = t[k]
        if type(v) == "table" then v = ser(v) elseif v == true then v = "y" end
        out[#out + 1] = tostring(k) .. "=" .. tostring(v)
    end
    return "{" .. table.concat(out, ",") .. "}"
end
for id = 1, #W.SKILLS do
    local s = W.SKILLS[id]
    local groups = {}
    for g in pairs(s.groups or {}) do groups[#groups + 1] = g end
    table.sort(groups)
    local pose = ((s.buff and s.mv == 0) or W.MISSILES[id] or s.parry) and "1" or "0"
    print(table.concat({ "ROW", id, s.name, s.kind, tostring(s.er_art), tostring(W.SKILL_ARTS[id]),
        W.skill_clips(id) or "", tostring(s.mv), tostring(s.stance), ser(s.area), ser(s.element),
        tostring(s.blood), tostring(s.poison), tostring(s.counter), ser(s.buff), ser(W.MISSILES[id]),
        ser(W.VFX[id]), pose, tostring(s.stance_art), tostring(s.parry), tostring(s.follows),
        tostring(s.follow_mv), tostring(s.heavy_mv), tostring(s.cost_scale), tostring(s.follow_cost),
        table.concat(groups, " "), s.desc or "" }, "\t"))
end
