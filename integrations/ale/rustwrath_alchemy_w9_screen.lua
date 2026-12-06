--[[
RustWrath alchemy, wave 9: catalog section E rows whose only client need is a screen tint or a
black screen. ALE (Eluna) Lua 5.2, live: no core rebuild, no restart.

Design: docs/architecture/alchemy-essence-mixing.md ("Wave 9 client protocol") and
.scratch/project-b/research/alchemy-effect-catalog.md, section E. The client keeps a table
spell id -> screen effect, fed by addon whispers to the player:

    CFX<TAB>spell_id<TAB>tint<TAB>r,g,b,a
    CFX<TAB>spell_id<TAB>black
    CFX_CLEAR

Only an aura with a registered spell id draws a pass. Registrations clear on logout, disconnect
and map change, so this file sends the whole registry (CFX_CLEAR first, then one CFX per entry) to
a client on its alchemy HELLO, after a relog (when this Lua state remembers the character), and on
every map change. Playerbots never send HELLO, so the login resend is limited to characters that
have; map changes skip any player whose session says it is a bot.

Rows built (the tint/black part of each; the server-side half a row needed is simplified or noted):
- E1  One Colour        grey tint; fear and horror immunity on the brewer's side.
- E12 Pleroma Glimpse   brief gold tint (the aura reveal half is not scriptable: ALE cannot list a
                        unit's auras, so no stealth/illusion strip here).
- E15 Blindmind         short black screen (mind-sight half left out).
- E36 Sense Cutoff      short black screen; Lantern Mind ward.
- E37 Nightmare Overlay dark red tint.
- E38 Dark Call         dark violet tint (control drift left out).
- E40 Heavy Lids        short black blinks, more often as the effect runs.
- E42 Retro Sight       grey-blue wash (pixelation left out).

Rows that needed more than tint/black (E2, E3, E5, E8, E9, E11, HUD/minimap/nameplate rows) are
not here. The screen half lands on players only: a creature has no client screen. So that the
six harmful rows are worth throwing at a creature (they were no-ops there until 2026-12-06), a
creature gets what losing that sense would do to it, through the engine's own shapes: blinded
(misses), terrified (flees), lost (wanders), drowsy (attacks slowly) or dulled (hits weaker); see
`on_creature`. Harmful forms land on the brewer or a foe, never on another ally through a splash. All auras carry a real, bounded duration; a black screen on a player is at most
four seconds, and no aura ever blocks the UI or logging out.

How it plugs in (the engine's Extension API, end of rustwrath_alchemy_effects.lua):
- E.shape: this file's fixed ids 859900-859911 (block 859900-859999). Never reuse or renumber.
- E.define(id, apply, ward): (unit, strength, amount, ms, brew).
]]

local E = RUSTWRATH_ALCHEMY_EFFECTS
local DATA = RUSTWRATH_ALCHEMY_DATA

local function log(text)
    PrintInfo("[alchemy w9 screen] " .. tostring(text))
end

if type(E) ~= "table" or type(E.define) ~= "function" or type(E.shape) ~= "function"
    or type(E.cast) ~= "function" or type(E.SHAPE_ID) ~= "table" or type(E.CLONE) ~= "table" then
    log("effect engine (rustwrath_alchemy_effects.lua) with the Extension API is not loaded: wave 9 skipped")
    return
end
if type(DATA) ~= "table" or type(DATA.effects) ~= "table" then
    log("RUSTWRATH_ALCHEMY_DATA.effects (rustwrath_alchemy_data.lua) is missing: wave 9 skipped")
    return
end

-- Constants ---------------------------------------------------------------------------------------

local PREFIX = "RWALCH"
local EV = {
    ADDON_ON_MESSAGE = 30, PLAYER_ON_LOGIN = 3, PLAYER_ON_LOGOUT = 4,
    PLAYER_ON_MAP_CHANGE = 28, PLAYER_ON_KILL_PLAYER = 6, PLAYER_ON_KILLED_BY_CREATURE = 8,
    CHAT_MSG_WHISPER = 7,
}

local C = {
    BASE = 859900,
    LAST = 859910,
    DEBUFF = "(`Attributes` | 67108864 | 2147483648)", -- AURA_IS_DEBUFF | NO_AURA_CANCEL
    NOCANCEL = "(`Attributes` | 2147483648)",
    CANCEL = "(`Attributes` & 2147483647)", -- the player may right-click it away
    BLACK_MAX = 4000, -- a black screen on a player is never longer than four seconds
    TINT_MAX = 15000,
    GOLD_MAX = 4000,
    LIDS_MAX = 12000,
    LIDS_PULSE = 420, -- each blink of Heavy Lids
}

-- Small helpers -----------------------------------------------------------------------------------

local function key(u)
    return tostring(u:GetGUID())
end

local function is_player(u)
    return u and u:GetTypeId() == 4
end

local function fetch(from, guid)
    if not from or not guid then
        return nil
    end
    local map = from:GetMap()
    local o = map and map:GetWorldObject(guid)
    if o and (o:GetTypeId() == 3 or o:GetTypeId() == 4) then
        return o
    end
    return nil
end

local function brewer_guid(brew)
    return brew and (brew.by or brew.brewer)
end

-- A player on the brewer's side: the brewer, a group member, or the same team. Helpful forms land
-- only here; a splash never gives a friend a foe's screen.
local function ally(u, brew)
    if not is_player(u) then
        return false
    end
    local g = brewer_guid(brew)
    if not g then
        return true
    end
    if tostring(g) == key(u) then
        return true
    end
    local b = fetch(u, g)
    if not b or not is_player(b) then
        return false
    end
    return b:IsInSameGroupWith(u) or b:GetTeam() == u:GetTeam()
end

-- A harmful screen lands on the brewer itself or on a foe, never on another ally.
local function self_or_foe(u, brew)
    if not is_player(u) then
        return false
    end
    local g = brewer_guid(brew)
    if not g then
        return false
    end
    if tostring(g) == key(u) then
        return true
    end
    local b = fetch(u, g)
    if not b or not is_player(b) then
        return false
    end
    return not (b:IsInSameGroupWith(u) or b:GetTeam() == u:GetTeam())
end

local function bounded(d, lo, hi)
    d = math.floor(tonumber(d) or hi)
    if d < lo then
        d = lo
    end
    if d > hi then
        d = hi
    end
    return d
end

local function later(u, ms, fn)
    u:RegisterEvent(function(_, _, _, x)
        local ok, err = pcall(fn, x)
        if not ok then
            log("timer: " .. tostring(err))
        end
    end, math.max(1, math.floor(ms)), 1)
end

local function cast(u, k, amount, ms)
    local ok, r = pcall(E.cast, u, k, amount or 0, ms)
    if not ok then
        log("cast " .. tostring(k) .. ": " .. tostring(r))
        return false
    end
    return r
end

local SID = E.SHAPE_ID

local function holds(u, k)
    local id = SID[k]
    return id ~= nil and u:HasAura(id)
end

-- Shapes (fixed ids 859900 + n) -------------------------------------------------------------------

local function shape(n, k, from, aura_type, misc, school, name, icon, set)
    E.shape({ id = C.BASE + n, key = k, from = from, aura = aura_type, misc = misc, school = school, set = set,
        display = { name, icon } })
end

-- An aura shape; kind is "debuff", "buff" (cannot be cancelled) or "cancel" (can be).
local function aura(n, k, aura_type, misc, name, icon, kind, extra)
    local attr = (kind == "debuff" and C.DEBUFF) or (kind == "cancel" and C.CANCEL) or C.NOCANCEL
    local set = { Attributes = attr, EffectAuraPeriod_1 = "0" }
    for col, v in pairs(extra or {}) do
        set[col] = v
    end
    shape(n, k, E.CLONE.self_aura, aura_type, misc, nil, name, icon, set)
end

-- Effect 2 or 3 of a shape: another aura on the caster with a fixed amount.
local function eff(i, aura_type, misc, amount, into)
    into = into or {}
    into["Effect_" .. i] = "6"
    into["EffectAura_" .. i] = tostring(aura_type)
    into["EffectMiscValue_" .. i] = tostring(misc or 0)
    into["ImplicitTargetA_" .. i] = "1"
    into["ImplicitTargetB_" .. i] = "0"
    into["EffectBasePoints_" .. i] = tostring(amount or 0)
    into["EffectDieSides_" .. i] = "0"
    into["EffectRealPointsPerLevel_" .. i] = "0"
    into["EffectAuraPeriod_" .. i] = "0"
    into["EffectRadiusIndex_" .. i] = "0"
    into["EffectTriggerSpell_" .. i] = "0"
    return into
end

-- Screen shapes, ascending: a black id is below every tint, so the client's "lowest spell id
-- wins" rule lets a blackout cover a tint when a brew wakes both.
aura(0, "w9_cfx_black_blind", 4, 0, "Blindmind", "Spell_Shadow_MindSteal", "debuff")
aura(1, "w9_cfx_black_sense", 4, 0, "Sense Cutoff", "Spell_Shadow_ShadeTrueSight", "debuff")
aura(2, "w9_cfx_black_lids", 4, 0, "Heavy Lids", "Spell_Nature_Sleep", "debuff")
aura(3, "w9_cfx_tint_colour", 4, 0, "One Colour", "Spell_Holy_InnerFire", "cancel")
aura(4, "w9_cfx_tint_pleroma", 4, 0, "Pleroma Glimpse", "Spell_Holy_SearingLight", "cancel")
aura(5, "w9_cfx_tint_nightmare", 4, 0, "Nightmare Overlay", "Spell_Shadow_PsychicScream", "debuff")
aura(6, "w9_cfx_tint_dark", 4, 0, "Dark Call", "Spell_Shadow_Teleport", "debuff")
aura(7, "w9_cfx_tint_retro", 4, 0, "Retro Sight", "Spell_Arcane_Blink", "debuff")
-- E1's splendid half: fear and horror immunity (mechanic 5 and 24) on the brewer's side.
aura(8, "w9_fear_ward", 77, 5, "One Colour", "Spell_Holy_DevotionAura", "buff", eff(2, 77, 24, 0))
-- Ward of E36 (the holder's sight cannot be blacked out) and Heavy Lids' running marker.
aura(9, "w9_mk_lantern", 4, 0, "Lantern Mind", "Spell_Holy_MindVision", "buff")
aura(10, "w9_mk_lids", 4, 0, "Heavy Lids", "Spell_Nature_Sleep", "debuff")

-- Data rows ---------------------------------------------------------------------------------------
-- id (stable forever, at most 32 characters), anchor (one of the 13 essences).

local ROWS = {
    { id = "one_colour", anchor = "light", name = "One Colour",
        effect = "The world drains to grey, so friend and foe look alike; fear and horror cannot touch your side" },
    { id = "pleroma_glimpse", anchor = "light", name = "Pleroma Glimpse",
        effect = "A gold flash of the true world; the illusions themselves stay (a server limit)" },
    { id = "blindmind", anchor = "shadow", name = "Blindmind",
        effect = "Its eyes go black for a few seconds: it must act blind (a creature misses most blows)", harmful = true },
    { id = "sense_cutoff", anchor = "shadow", name = "Sense Cutoff",
        effect = "Sight, sound and nameplates are cut off; it must act blind (a creature loses its targets and stands lost)", harmful = true,
        ward = "Lantern Mind: your sight cannot be blacked out" },
    { id = "nightmare_overlay", anchor = "mind", name = "Nightmare Overlay",
        effect = "The world runs red and hellish for a while (a creature flees it)", harmful = true },
    { id = "dark_call", anchor = "mind", name = "Dark Call",
        effect = "A distant mind overlays the world in violet (a creature wanders after the call)", harmful = true },
    { id = "heavy_lids", anchor = "time", name = "Heavy Lids",
        effect = "The screen blinks shut, more and more often, as if it has not slept (a creature attacks slowly)", harmful = true },
    { id = "retro_sight", anchor = "chaos", name = "Retro Sight",
        effect = "Colours wash out to a grey-blue haze (a creature hits weaker)", harmful = true },
}

local SKIP, HARMFUL = {}, {}
do
    local have = {}
    for _, e in ipairs(DATA.effects) do
        have[e.id] = true
    end
    for _, r in ipairs(ROWS) do
        HARMFUL[r.id] = r.harmful
        if have[r.id] then
            SKIP[r.id] = true
            log("effect id '" .. r.id .. "' already exists: its row and behaviour are skipped")
        else
            table.insert(DATA.effects, r)
            have[r.id] = true
        end
    end
end

-- Behaviour ---------------------------------------------------------------------------------------

local GEN = 0 -- one never-reset counter: a newer Heavy Lids blink sequence supersedes the old
local WINK = {} -- player key -> current Heavy Lids generation

local function define(id, apply, ward)
    if SKIP[id] then
        return
    end
    local function guarded(fn)
        return function(u, s, amt, d, brew)
            if not u or u:IsDead() then
                return
            end
            local ok, err = pcall(fn, u, s, amt, d, brew)
            if not ok then
                log(id .. ": " .. tostring(err))
            end
        end
    end
    if HARMFUL[id] then
        ward = ward or function() end -- a hostile effect without a ward does nothing under Ward
    end
    E.define(id, guarded(apply), ward and guarded(ward) or nil)
end

-- What a harmful screen effect does to a creature, which has no screen: the engine shape `k` at
-- `amount`, for `ms`. Returns true when `u` is a creature (handled here).
local function on_creature(u, k, amount, ms)
    if not u or u:GetTypeId() ~= 3 then
        return false
    end
    cast(u, k, amount, ms)
    return true
end

-- E1: the grey wash lands on any player; fear and horror immunity only on the brewer's side.
define("one_colour", function(u, s, amt, d, brew)
    if not is_player(u) then
        return
    end
    local ms = bounded(d, 5000, C.TINT_MAX)
    cast(u, "w9_cfx_tint_colour", 0, ms)
    if ally(u, brew) then
        cast(u, "w9_fear_ward", 0, ms)
    end
end)

-- E12: a brief gold flash. The aura reveal needs an aura list ALE does not expose.
define("pleroma_glimpse", function(u, s, amt, d, brew)
    if not is_player(u) then
        return
    end
    cast(u, "w9_cfx_tint_pleroma", 0, bounded(d, 2000, C.GOLD_MAX))
end)

define("blindmind", function(u, s, amt, d, brew)
    -- A blinded creature swings wild: -8% to hit per strength, at most -75%.
    if on_creature(u, "hit_chance", -math.min(75, s * 8), bounded(d, 4000, 12000)) then
        return
    end
    if not self_or_foe(u, brew) then
        return
    end
    cast(u, "w9_cfx_black_blind", 0, bounded(d, 1500, C.BLACK_MAX))
end)

define("sense_cutoff", function(u, s, amt, d, brew)
    -- A creature cut off from its senses loses its targets and stands lost for a moment.
    if u and u:GetTypeId() == 3 then
        cast(u, "gloom", -math.min(30, s * 5), bounded(d, 4000, 15000))
        cast(u, "confuse", 0, math.min(6000, 1500 + s * 400))
        return
    end
    if not self_or_foe(u, brew) or holds(u, "w9_mk_lantern") then
        return
    end
    cast(u, "w9_cfx_black_sense", 0, bounded(d, 1500, C.BLACK_MAX))
end, function(u, s, amt, d, brew)
    if not ally(u, brew) then
        return
    end
    cast(u, "w9_mk_lantern", 0, bounded(d, 3000, 30000))
end)

define("nightmare_overlay", function(u, s, amt, d, brew)
    -- A creature in the nightmare flees it: 1.5 s plus 0.4 s per strength, at most 6 s.
    if on_creature(u, "fear", 0, math.min(6000, 1500 + s * 400)) then
        return
    end
    if not self_or_foe(u, brew) then
        return
    end
    cast(u, "w9_cfx_tint_nightmare", 0, bounded(d, 4000, C.TINT_MAX))
end)

define("dark_call", function(u, s, amt, d, brew)
    -- A creature that hears the call wanders after it: 1.5 s plus 0.4 s per strength, at most 6 s.
    if on_creature(u, "confuse", 0, math.min(6000, 1500 + s * 400)) then
        return
    end
    if not self_or_foe(u, brew) then
        return
    end
    cast(u, "w9_cfx_tint_dark", 0, bounded(d, 4000, C.TINT_MAX))
end)

-- E40: a short black blink now and then, the gaps shrinking while the marker lasts. Every blink
-- is a real aura with a short duration, and the marker is a real debuff, so a dispel or its end
-- stops the sequence.
local function wink(p, k, gen)
    if WINK[k] ~= gen then -- a newer sequence or a logout/death already stopped this one
        return
    end
    if not p or p:IsDead() or not holds(p, "w9_mk_lids") then
        return
    end
    cast(p, "w9_cfx_black_lids", 0, C.LIDS_PULSE)
end

define("heavy_lids", function(u, s, amt, d, brew)
    -- A drowsy creature attacks slowly: -6% attack speed per strength, at most -50%.
    if on_creature(u, "melee_haste", -math.min(50, s * 6), bounded(d, 4000, 20000)) then
        return
    end
    if not self_or_foe(u, brew) then
        return
    end
    local total = bounded(d, 4000, C.LIDS_MAX)
    cast(u, "w9_mk_lids", 0, total)
    GEN = GEN + 1
    local gen = GEN
    local k = key(u)
    WINK[k] = gen
    for _, at in ipairs({ 900, 2400, 3700, 4800, 5700, 6500, 7200, 7800 }) do
        if at + C.LIDS_PULSE <= total then
            later(u, at, function(p) wink(p, k, gen) end)
        end
    end
    later(u, total + 500, function(p)
        if p and WINK[k] == gen then
            WINK[k] = nil
        end
    end)
end)

define("retro_sight", function(u, s, amt, d, brew)
    -- A creature seeing the world washed out hits weaker: -4% damage per strength, at most -35%.
    if on_creature(u, "dmg_done_pct", -math.min(35, s * 4), bounded(d, 4000, 20000)) then
        return
    end
    if not self_or_foe(u, brew) then
        return
    end
    cast(u, "w9_cfx_tint_retro", 0, bounded(d, 4000, C.TINT_MAX))
end)

-- The CFX registry and its resend points ----------------------------------------------------------

local CFX = {}
local function cfx(shape_key, kind, rgba)
    local id = SID[shape_key]
    if id then
        table.insert(CFX, { id = id, kind = kind, rgba = rgba })
    end
end
cfx("w9_cfx_black_blind", "black")
cfx("w9_cfx_black_sense", "black")
cfx("w9_cfx_black_lids", "black")
cfx("w9_cfx_tint_colour", "tint", "150,150,150,120")
cfx("w9_cfx_tint_pleroma", "tint", "255,215,80,110")
cfx("w9_cfx_tint_nightmare", "tint", "96,0,12,140")
cfx("w9_cfx_tint_dark", "tint", "48,0,72,130")
cfx("w9_cfx_tint_retro", "tint", "120,128,136,110")
table.sort(CFX, function(a, b) return a.id < b.id end)

local LAST = {} -- player key -> when the registry last went out (login resend dedupe)
local CLIENT = {} -- player key -> true once this character has sent RWALCH HELLO

local function is_bot(p)
    local ok, bot = pcall(function()
        return p.IsBot ~= nil and p:IsBot()
    end)
    return ok and bot == true
end

local function send_cfx(p, dedupe)
    if not p or not p.SendAddonMessage or is_bot(p) then
        return
    end
    local k = key(p)
    local now = GetCurrTime()
    if dedupe and LAST[k] and now - LAST[k] < 6000 then
        return
    end
    LAST[k] = now
    p:SendAddonMessage(PREFIX, "CFX_CLEAR", EV.CHAT_MSG_WHISPER, p)
    for _, e in ipairs(CFX) do
        local line = "CFX\t" .. e.id .. "\t" .. e.kind
        if e.kind == "tint" then
            line = line .. "\t" .. e.rgba
        end
        p:SendAddonMessage(PREFIX, line, EV.CHAT_MSG_WHISPER, p)
    end
end

RegisterServerEvent(EV.ADDON_ON_MESSAGE, function(_, sender, msg_type, prefix, msg, target)
    if prefix ~= PREFIX or msg_type ~= EV.CHAT_MSG_WHISPER then
        return
    end
    if not sender or not target or sender:GetGUIDLow() ~= target:GetGUIDLow() then
        return
    end
    local verb = tostring(msg or ""):match("^(%S+)")
    if verb ~= "HELLO" and verb ~= "OPEN" then
        return
    end
    CLIENT[key(sender)] = true
    send_cfx(sender, false)
end)

RegisterPlayerEvent(EV.PLAYER_ON_LOGIN, function(_, player)
    if not player or is_bot(player) or not CLIENT[key(player)] then
        return
    end
    -- A relog clears the client's registrations and this state already knows the client: send
    -- again once the character is in the world. A first session is covered by its HELLO.
    later(player, 2500, function(p)
        if p and not p:IsDead() then
            send_cfx(p, true)
        end
    end)
end)

RegisterPlayerEvent(EV.PLAYER_ON_LOGOUT, function(_, player)
    if player then
        WINK[key(player)] = nil
    end
end)

-- The client clears every registration on a map change (AlchemyFx::worldport), so send them back.
-- Only bots are skipped: a real player who has not opened the window since a Lua reload still
-- gets the registry, and a bot map change costs no whisper storm.
RegisterPlayerEvent(EV.PLAYER_ON_MAP_CHANGE, function(_, player)
    if not player or is_bot(player) then
        return
    end
    send_cfx(player, false)
end)

-- Death clears the blink sequence; the marker aura's own end stops it too.
local function on_death(_, _, killed)
    if killed and is_player(killed) then
        WINK[key(killed)] = nil
    end
end
RegisterPlayerEvent(EV.PLAYER_ON_KILL_PLAYER, on_death)
RegisterPlayerEvent(EV.PLAYER_ON_KILLED_BY_CREATURE, on_death)

log(string.format("loaded: %d effects, %d CFX registrations, shapes %d-%d", #ROWS, #CFX, C.BASE, C.LAST))
