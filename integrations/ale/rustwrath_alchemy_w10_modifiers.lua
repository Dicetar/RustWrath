--[[
RustWrath alchemy, wave 10b: catalyst modifiers that change how a brew's effects land. ALE
(Eluna) Lua 5.2, live; no core rebuild and no restart.

Design: docs/architecture/alchemy-essence-mixing.md ("Catalysts": one catalyst changes every
active effect of the brew). Candidates and verdicts:
.scratch/project-b/research/alchemy-effect-catalog.md section 5 and
.scratch/project-b/research/feasibility-L-Q-uniques-modifiers.md section 5.

This file adds the GO and SIMPLIFY brew modifiers: the ones applied through E.define_modifier
(rustwrath_alchemy_effects.lua) and carried in the brew to every target. Cap catalysts and mixing
catalysts act in the pot (compile) and belong to the engine task; HARD/NO rows and GO+C rows with
client pieces are left out. Rows that only repeat a built-in modifier are skipped: Fermenting Must
(Linger), Echo Drop (Echo), Contagion Spore (Contagion), Suspension Salt (too close to Delay) and
the Spread-like rows. Suspension Salt is kept because it is a slower, stronger Delay (six
seconds and one tier up), which no built-in provides. Overload Flux is kept because it turns a
single-target brew into an area at lower strength, not a wider area.

Modifier behaviour uses only the registry's three hooks:
- scale(ctx)        before the effects: adjust factor and ms (bounded);
- each(u, id, s, ctx) per effect: return a new strength or false;
- after(unit, brew, ctx) once, after the effects land.
No server-wide hooks are registered here. Every timed action is a one-shot on the unit, checks
that the unit still exists and is alive, and never casts a player-only spell on a creature.

Safety limits kept (task and review-common):
- ctx.factor is clamped to 2.5 and ctx.ms to 30 min; every copy gets a positive duration.
- A brew copy strips every wave modifier (all but the built-in "ward") so a copied brew cannot
  re-trigger another wave's modifier or this file's own after timers (no loops, no stale timers).
- Copies to friends use only = "helpful"; copies to foes contain only quality effects whose
  brew.is_harmful(id) is true and never carry Ward. Helpful effects never land on a foe; harmful
  effects are never sent to a friend by this file. The only harmful landing on the same unit is
  Trojan Draught's delayed part, and it skips a friendly splash (brew.only == "helpful").
- No scripted damage, movement, charm, control, items or money. Players are not moved.
- Conditions that cannot be read for creatures (indoors, open sky) are approximated and named in
  the report; they still only scale bounded strengths.

Catalysts: common/uncommon modifiers use an existing trade good or reagent checked in
item_template (not a catalyst, not an authored reagent, not a quest item). Rare modifiers use new
entries 814200-814204, made live by the engine like Potent/Impotent; their drop sources are a
separate engine task.

Install: copy into the server's lua_scripts with the other alchemy files. It loads after
rustwrath_alchemy_effects.lua and rustwrath_alchemy_data.lua, before the engine's setup event.
]]

local E = RUSTWRATH_ALCHEMY_EFFECTS
local DATA = RUSTWRATH_ALCHEMY_DATA

local function log(text)
    PrintInfo("[alchemy w10 modifiers] " .. tostring(text))
end

if type(E) ~= "table" or type(E.define_modifier) ~= "function" or type(E.apply) ~= "function"
    or type(E.BASES) ~= "table" then
    log("not loaded: the effect engine's modifier registry (rustwrath_alchemy_effects.lua) is missing")
    return
end
if type(DATA) ~= "table" or type(DATA.modifiers) ~= "table" or type(DATA.catalysts) ~= "table" then
    log("not loaded: RUSTWRATH_ALCHEMY_DATA.modifiers/catalysts (rustwrath_alchemy_data.lua) is missing")
    return
end

local TRIGGER = 12999 -- World Invisible Trigger: never a target
local MAX_MS = 30 * 60 * 1000
local MAX_FACTOR = 2.5

-- Authored modifiers ------------------------------------------------------------------------------
-- id, name, rarity, tooltip text (no : | ; ,), catalyst item. "new" rows carry clone/name/desc.
local ROWS = {
    { id = "suspension_salt", name = "Suspension Salt", rarity = "uncommon", entry = 3713,
        text = "The effects hang for six seconds then land one tier stronger" },
    { id = "hidden_payload", name = "Hidden Payload", rarity = "rare", entry = 814200, new = true,
        clone = 3371, cname = "Buried Charge",
        cdesc = "A catalyst that leaves a harmful splash when the brew ends",
        text = "When the effects end a harmful splash erupts around the bearer" },
    { id = "trojan_draught", name = "Trojan Draught", rarity = "rare", entry = 814201, new = true,
        clone = 5498, cname = "Hollow Pearl",
        cdesc = "A catalyst that hides harmful effects until the helpful ones fade",
        text = "Harmful effects start only after the helpful ones fade" },
    { id = "rebound_seal", name = "Rebound Seal", rarity = "uncommon", entry = 2321,
        text = "The whole brew returns once at half duration when it ends" },
    { id = "retained_core", name = "Retained Core", rarity = "uncommon", entry = 18256,
        text = "The strongest effect lingers for one more full duration" },
    { id = "breathable_aroma", name = "Breathable Aroma", rarity = "uncommon", entry = 43560,
        text = "The brew also drifts to nearby friends and foes" },
    { id = "careful_hand", name = "Careful Hand", rarity = "uncommon", entry = 2320,
        text = "Area brews pass over the brewer's party" },
    { id = "backstabbers_lens", name = "Backstabber's Lens", rarity = "common", entry = 5498,
        text = "Effects take hold only on units facing away" },
    { id = "bonded_pair", name = "Bonded Pair", rarity = "rare", entry = 814202, new = true,
        clone = 2321, cname = "Twin Knot",
        cdesc = "A catalyst that ties a nearby ally to one brew",
        text = "A nearby ally shares the brew's effects" },
    { id = "overload_flux", name = "Overload Flux", rarity = "rare", entry = 814203, new = true,
        clone = 8925, cname = "Wide Lens",
        cdesc = "A catalyst that spreads a single brew to everyone nearby",
        text = "A single brew also reaches everyone within eight yards at lower strength" },
    { id = "moon_stars_dust", name = "Moon-and-Stars Dust", rarity = "uncommon", entry = 11176,
        text = "Effects grow stronger at night and under a full moon" },
    { id = "city_grime", name = "City Grime", rarity = "uncommon", entry = 9262,
        text = "Effects gain strength in cities and lose it in the wild" },
    { id = "drunkards_proof", name = "Drunkard's Proof", rarity = "uncommon", entry = 13464,
        text = "Effects grow stronger with the drinker's drunkenness" },
    { id = "quiet_brew", name = "Quiet Brew", rarity = "rare", entry = 814204, new = true,
        clone = 11137, cname = "Hush Dust",
        cdesc = "A catalyst that strengthens a brew when no other player is near",
        text = "Effects gain strength when no other player is near" },
    { id = "threshold_shard", name = "Threshold Shard", rarity = "common", entry = 2324,
        text = "Seven or more Empty Vials make every effect stronger" },
    { id = "hellbent_coal", name = "Hellbent Coal", rarity = "uncommon", entry = 3857,
        text = "Effects grow stronger the emptier the bearer's bags" },
    { id = "planetary_hour_dust", name = "Planetary Hour Dust", rarity = "uncommon", entry = 16204,
        text = "Effects of the day's favoured essences grow stronger" },
    { id = "last_stand_thorn", name = "Last-Stand Thorn", rarity = "common", entry = 5635,
        text = "Effects grow stronger as the bearer's health falls" },
    { id = "all_or_nothing_die", name = "All-or-Nothing Die", rarity = "uncommon", entry = 4470,
        text = "Each effect lands at the top tier or at the bottom" },
    { id = "convoke_bell", name = "Convoke Bell", rarity = "uncommon", entry = 4371,
        text = "Nearby allies strengthen the whole brew" },
}

-- Register data rows and catalysts. Idempotent: a reload re-runs the data file first, so this
-- normally adds once; the checks keep a hand-reload from doubling a row.
local function catalyst_known(entry)
    for _, c in ipairs(DATA.catalysts) do
        if c.entry == entry then
            return true
        end
    end
end

for _, r in ipairs(ROWS) do
    if type(DATA.modifiers[r.id]) ~= "table" then
        DATA.modifiers[r.id] = { name = r.name, brew = true, text = r.text }
    end
    if not catalyst_known(r.entry) then
        local c = { entry = r.entry, modifier = r.id, rarity = r.rarity }
        if r.new then
            c.new, c.clone, c.name, c.description = true, r.clone, r.cname, r.cdesc
        end
        table.insert(DATA.catalysts, c)
    end
end

-- Common helpers ----------------------------------------------------------------------------------

local function clamp(v, lo, hi)
    return math.max(lo, math.min(hi, v))
end

local function is_player(u)
    return u and u:GetTypeId() == 4
end

local function alive(u)
    return u and not u:IsDead()
end

local function brewer_of(brew)
    if brew and brew.by then
        return GetPlayerByGUID(brew.by)
    end
end

local function has(brew, id)
    for _, e in ipairs(brew.effects or {}) do
        if e.kind == "modifier" and e.id == id then
            return true
        end
    end
end

-- A strength multiplier applied to ctx.factor, keeping the final factor in bounds.
local function mul(ctx, f)
    if type(f) == "number" and f > 0 then
        ctx.factor = clamp((ctx.factor or 1) * f, 0.1, MAX_FACTOR)
    end
end

-- The scale that reproduces this apply's final factor on a copied brew (the copy has no scale
-- functions of its own).
local function rel_scale(ctx)
    local base = E.BASES[ctx.brew.base] or E.BASES.potion
    local f = base and base.factor or 1
    if type(f) ~= "number" or f <= 0 then
        f = 1
    end
    return clamp((ctx.factor or 1) / f, 0.1, MAX_FACTOR)
end

local function copy_ms(ctx)
    return clamp(math.floor(ctx.ms or 1000), 1000, MAX_MS)
end

-- When the effects really end. Suspension Salt's copy carries no built-in Delay, so it lands at
-- six seconds; otherwise Delay adds its 3 s before the effect pass. Linger and Fierce are already
-- folded into ctx.ms by the engine.
local function landing_delay(brew)
    if has(brew, "suspension_salt") then
        return 6000
    end
    return has(brew, "delay") and 3000 or 0
end

local function landing_wait(brew, ctx)
    return clamp(copy_ms(ctx) + landing_delay(brew), 1000, MAX_MS)
end

-- A brew copy with every wave modifier removed. Only the built-in Ward is kept (it is a form
-- choice, not a timer), unless the caller drops it for a harmful-only copy.
local function rebuild(brew, opts)
    opts = opts or {}
    local effects = {}
    for _, e in ipairs(brew.effects or {}) do
        local keep = true
        if e.kind == "modifier" then
            keep = (e.id == "ward" and not opts.drop_ward) or (opts.keep and opts.keep[e.id]) or false
        end
        if keep and not (opts.skip and opts.skip(e)) then
            table.insert(effects, e)
        end
    end
    local b = setmetatable({}, getmetatable(brew))
    for k, v in pairs(brew) do
        b[k] = v
    end
    b.effects = effects
    if opts.scale then
        b.scale = opts.scale
    end
    if opts.ms then
        b.ms = opts.ms
    end
    if opts.only ~= nil then
        b.only = opts.only
    end
    return b
end

-- A harmful-only copy: quality effects the brew marks harmful, no Ward, no synergy (a synergy
-- could carry a helpful member through). nil when there is nothing harmful.
local function harmful_brew(brew, ctx, mult)
    if has(brew, "ward") or brew.only == "helpful" then
        return nil
    end
    local b = rebuild(brew, {
        drop_ward = true,
        scale = rel_scale(ctx) * (mult or 1),
        ms = copy_ms(ctx),
        skip = function(e)
            return not (e.kind == "quality" and type(brew.is_harmful) == "function" and brew.is_harmful(e.id))
        end,
    })
    if #b.effects == 0 then
        return nil
    end
    return b
end

-- One timed action on the unit; the event dies with the unit and does nothing if it has gone.
local function later(unit, ms, fn)
    if not unit then
        return
    end
    ms = clamp(math.floor(ms or 1000), 1, MAX_MS)
    unit:RegisterEvent(function(_, _, _, u)
        local ok, live = pcall(function() return u and not u:IsDead() end)
        if not ok or not live then
            return
        end
        local ran, err = pcall(fn, u)
        if not ran then
            log("timed modifier action failed: " .. tostring(err))
        end
    end, ms, 1)
end

-- Every friendly unit within radius of unit gets the helpful copy; every unfriendly unit gets the
-- harmful copy. Range is measured from unit, using the brewer as the relationship anchor so a
-- hostile creature's allies are still treated as foes of the brewer.
local function shower(unit, brew, ctx, radius, mult)
    local p = brewer_of(brew)
    if not p then
        return
    end
    local range = radius
    if p ~= unit then
        range = radius + p:GetDistance(unit)
    end
    for _, v in ipairs(p:GetFriendlyUnitsInRange(range) or {}) do
        if v ~= unit and v:GetEntry() ~= TRIGGER and alive(v) and v:GetDistance(unit) <= radius then
            E.apply(v, rebuild(brew, {
                only = "helpful",
                scale = rel_scale(ctx) * mult,
                ms = copy_ms(ctx),
            }))
        end
    end
    local hb = harmful_brew(brew, ctx, mult)
    if not hb then
        return
    end
    for _, v in ipairs(p:GetUnfriendlyUnitsInRange(range) or {}) do
        if v ~= unit and v:GetEntry() ~= TRIGGER and alive(v) and v:GetDistance(unit) <= radius then
            E.apply(v, hb)
        end
    end
end

-- The nearest other unit within radius that the brewer considers friendly or hostile. Returns the
-- unit and true for a friend. Used by Bonded Pair.
local function partner_of(unit, brew, radius)
    local p = brewer_of(brew)
    if not p then
        return nil
    end
    local range = radius
    if p ~= unit then
        range = radius + p:GetDistance(unit)
    end
    local best, best_d, best_friend
    local function consider(list, friend)
        for _, v in ipairs(list or {}) do
            if v ~= unit and v:GetEntry() ~= TRIGGER and alive(v) then
                local d = v:GetDistance(unit)
                if d <= radius and (not best_d or d < best_d) then
                    best, best_d, best_friend = v, d, friend
                end
            end
        end
    end
    consider(p:GetFriendlyUnitsInRange(range), true)
    consider(p:GetUnfriendlyUnitsInRange(range), false)
    return best, best_friend
end

-- Effect id -> anchor essence, rebuilt lazily because later wave files append effect rows after
-- this file loads.
local ANCHOR, ANCHOR_N = {}, -1
local function anchor_of(id)
    local n = #DATA.effects
    if n ~= ANCHOR_N then
        ANCHOR = {}
        for _, r in ipairs(DATA.effects) do
            if r.id then
                ANCHOR[r.id] = r.anchor
            end
        end
        ANCHOR_N = n
    end
    return ANCHOR[id]
end

-- Moon phase in days since the new moon of 2000-01-06 18:14 UTC (29.530588853-day cycle).
local function lunar_phase(t)
    local noon = os.time({ year = t.year, month = t.month, day = t.day, hour = 12, min = 0, sec = 0 })
    return ((noon - 947182440) / 86400) % 29.530588853
end

local function is_full_moon(t)
    local p = lunar_phase(t)
    return p >= 13.5 and p <= 16.0
end

local CITY_ZONES = {
    [1519] = true, [1637] = true, [1537] = true, [1657] = true, [1638] = true, [1497] = true,
    [3487] = true, [3557] = true, [3703] = true, [4395] = true,
}

-- Favoured essences by weekday. os.date's wday is 1 = Sunday.
local WEEKDAY = {
    [1] = { light = true, life = true },
    [2] = { shadow = true, time = true },
    [3] = { earth = true, law = true },
    [4] = { storm = true, motion = true },
    [5] = { mind = true, chaos = true },
    [6] = { heat = true, life = true },
    [7] = { cold = true, decay = true },
}

-- Modifier definitions ----------------------------------------------------------------------------

-- Timing: the whole brew hangs for six seconds, then lands one tier (x1.2) stronger.
E.define_modifier("suspension_salt", {
    each = function()
        return false
    end,
    after = function(unit, brew, ctx)
        if not alive(unit) then
            return
        end
        local b = rebuild(brew, {
            scale = math.min(rel_scale(ctx) * 1.2, MAX_FACTOR),
            ms = copy_ms(ctx),
        })
        later(unit, 6000, function(u) E.apply(u, b) end)
    end,
})

-- Timing: the harmful part waits until the helpful part has run its course.
E.define_modifier("trojan_draught", {
    each = function(u, id, s, ctx)
        if type(ctx.brew.is_harmful) == "function" and ctx.brew.is_harmful(id) then
            return false
        end
        return s
    end,
    after = function(unit, brew, ctx)
        if brew.only == "helpful" or not alive(unit) then
            return
        end
        local p = brewer_of(brew)
        if is_player(unit) and not p then
            return -- no brewer to judge friend or foe: never leave a delayed harmful payload
        end
        if p and is_player(unit) and tostring(unit:GetGUID()) ~= tostring(p:GetGUID())
            and p:IsInSameGroupWith(unit) then
            return -- never a delayed harmful payload on a party member
        end
        local hb = harmful_brew(brew, ctx)
        if hb then
            later(unit, landing_wait(brew, ctx), function(u) E.apply(u, hb) end)
        end
    end,
})

-- Timing: a concealed harmful splash when the brew ends.
E.define_modifier("hidden_payload", {
    after = function(unit, brew, ctx)
        if not alive(unit) then
            return
        end
        local hb = harmful_brew(brew, ctx, 0.75)
        if not hb then
            return
        end
        later(unit, landing_wait(brew, ctx), function(u)
            local p = brewer_of(brew)
            if not p then
                return
            end
            local range = 5
            local search = range
            if p ~= u then
                search = range + p:GetDistance(u)
            end
            for _, v in ipairs(p:GetUnfriendlyUnitsInRange(search) or {}) do
                if v ~= u and v:GetEntry() ~= TRIGGER and alive(v) and v:GetDistance(u) <= range then
                    E.apply(v, hb)
                end
            end
        end)
    end,
})

-- Duration: the whole set returns once at half duration.
E.define_modifier("rebound_seal", {
    after = function(unit, brew, ctx)
        if not alive(unit) then
            return
        end
        local b = rebuild(brew, {
            scale = rel_scale(ctx),
            ms = clamp(math.floor(copy_ms(ctx) / 2), 1000, MAX_MS),
        })
        later(unit, landing_wait(brew, ctx), function(u) E.apply(u, b) end)
    end,
})

-- Duration: the strongest single effect stays for one more full duration.
E.define_modifier("retained_core", {
    after = function(unit, brew, ctx)
        if not alive(unit) then
            return
        end
        local best, best_s
        for _, e in ipairs(brew.effects or {}) do
            if e.kind ~= "modifier" then
                local s = e.strength or 1
                local wanted = not (brew.only == "helpful" and type(brew.is_harmful) == "function"
                    and brew.is_harmful(e.id))
                if wanted and (not best_s or s > best_s) then
                    best, best_s = e, s
                end
            end
        end
        if not best then
            return
        end
        local b = rebuild(brew, {
            scale = rel_scale(ctx),
            ms = copy_ms(ctx),
            skip = function(e) return e.kind ~= "modifier" and e ~= best end,
        })
        later(unit, landing_wait(brew, ctx), function(u) E.apply(u, b) end)
    end,
})

-- Targeting: a self brew also drifts to everyone within 8 yd.
E.define_modifier("breathable_aroma", {
    after = function(unit, brew, ctx)
        local base = brew.base
        if base ~= "potion" and base ~= "elixir" and base ~= "salve" then
            return
        end
        if not alive(unit) then
            return
        end
        local d = landing_delay(brew)
        if d > 0 then
            later(unit, d, function() shower(unit, brew, ctx, 8, 0.75) end)
        else
            shower(unit, brew, ctx, 8, 0.75)
        end
    end,
})

-- Targeting: area brews skip the brewer's party (the brewer themself still gets it).
E.define_modifier("careful_hand", {
    each = function(u, id, s, ctx)
        local p = brewer_of(ctx.brew)
        if p and is_player(u) and tostring(u:GetGUID()) ~= tostring(p:GetGUID())
            and p:IsInSameGroupWith(u) then
            return false
        end
        return s
    end,
})

-- Targeting: only units facing away from the brewer are affected.
E.define_modifier("backstabbers_lens", {
    each = function(u, id, s, ctx)
        local p = brewer_of(ctx.brew)
        if p and tostring(u:GetGUID()) ~= tostring(p:GetGUID()) and u:IsInBack(p) ~= true then
            return false
        end
        return s
    end,
})

-- Targeting: the nearest other unit shares the brew.
E.define_modifier("bonded_pair", {
    after = function(unit, brew, ctx)
        if not alive(unit) then
            return
        end
        local function bond()
            local other, friend = partner_of(unit, brew, 8)
            if not other then
                return
            end
            if friend then
                E.apply(other, rebuild(brew, {
                    only = "helpful",
                    scale = rel_scale(ctx),
                    ms = copy_ms(ctx),
                }))
            else
                local hb = harmful_brew(brew, ctx)
                if hb then
                    E.apply(other, hb)
                end
            end
        end
        local d = landing_delay(brew)
        if d > 0 then
            later(unit, d, bond)
        else
            bond()
        end
    end,
})

-- Targeting: a single-target brew reaches everyone within 8 yd at 0.7 strength.
E.define_modifier("overload_flux", {
    after = function(unit, brew, ctx)
        local base = brew.base
        if base == "flask" or base == "smoke" or base == "trap" then
            return
        end
        if not alive(unit) then
            return
        end
        local d = landing_delay(brew)
        if d > 0 then
            later(unit, d, function() shower(unit, brew, ctx, 8, 0.7) end)
        else
            shower(unit, brew, ctx, 8, 0.7)
        end
    end,
})

-- Conditions: night and full moon.
E.define_modifier("moon_stars_dust", {
    scale = function(ctx)
        local t = os.date("*t", GetGameTime())
        local night = t.hour >= 20 or t.hour < 6
        if night and is_full_moon(t) then
            mul(ctx, 1.55)
        elseif night then
            mul(ctx, 1.3)
        else
            mul(ctx, 0.9)
        end
    end,
})

-- Conditions: city or wild. Indoors cannot be read for creatures; a city zone is the proxy.
E.define_modifier("city_grime", {
    scale = function(ctx)
        if CITY_ZONES[ctx.unit:GetZoneId()] then
            mul(ctx, 1.2)
        else
            mul(ctx, 0.9)
        end
    end,
})

-- Conditions: drunkenness (players only; a creature is neutral).
E.define_modifier("drunkards_proof", {
    scale = function(ctx)
        if is_player(ctx.unit) then
            local d = clamp((ctx.unit:GetDrunkValue() or 0) / 100, 0, 1)
            mul(ctx, 0.9 + 0.6 * d)
        end
    end,
})

-- Conditions: quiet when nobody else is nearby.
E.define_modifier("quiet_brew", {
    scale = function(ctx)
        local n = #(ctx.unit:GetPlayersInRange(30, 0, 1) or {})
        if is_player(ctx.unit) then
            n = n - 1
        end
        if n <= 0 then
            mul(ctx, 1.4)
        elseif n <= 3 then
            mul(ctx, 1.1)
        else
            mul(ctx, 0.8)
        end
    end,
})

-- Conditions: seven Empty Vials in the bearer's bags.
E.define_modifier("threshold_shard", {
    scale = function(ctx)
        local u = ctx.unit
        if is_player(u) and (u:GetItemCount(3371, false) or 0) >= 7 then
            mul(ctx, 1.3)
        end
    end,
})

-- Conditions: the emptier the bags, the stronger the brew.
E.define_modifier("hellbent_coal", {
    scale = function(ctx)
        local u = ctx.unit
        if is_player(u) then
            local free = clamp(u:GetInventoryFreeSlots() or 0, 0, 16)
            mul(ctx, 0.85 + 0.55 * free / 16)
        end
    end,
})

-- Conditions: the weekday favours two essences.
E.define_modifier("planetary_hour_dust", {
    each = function(u, id, s, ctx)
        local day = WEEKDAY[os.date("*t", GetGameTime()).wday] or {}
        if day[anchor_of(id)] then
            return math.min(s * 1.2, MAX_FACTOR * 9)
        end
        return math.min(s * 0.95, MAX_FACTOR * 9)
    end,
})

-- Conditions: health below half and below a third.
E.define_modifier("last_stand_thorn", {
    scale = function(ctx)
        local hp = ctx.unit:GetHealthPct() or 100
        if hp < 30 then
            mul(ctx, 1.6)
        elseif hp < 50 then
            mul(ctx, 1.4)
        else
            mul(ctx, 0.8)
        end
    end,
})

-- Risk: each effect is either the top tier or the bottom tier.
E.define_modifier("all_or_nothing_die", {
    each = function(u, id, s, ctx)
        local top, bot
        for _, e in ipairs(ctx.brew.effects or {}) do
            if e.kind == "quality" then
                local v = e.strength or 1
                top = top and math.max(top, v) or v
                bot = bot and math.min(bot, v) or v
            end
        end
        local own
        for _, e in ipairs(ctx.brew.effects or {}) do
            if e.kind == "quality" and e.id == id then
                own = e.strength or 1
                break
            end
        end
        if own then
            local pick = math.random() < 0.5 and (top or own) or (bot or own)
            s = pick * (ctx.factor or 1)
        else
            s = s * (math.random() < 0.5 and 1.6 or 0.5)
        end
        return math.min(s, MAX_FACTOR * 9)
    end,
})

-- Cost: every nearby ally strengthens the whole brew.
E.define_modifier("convoke_bell", {
    scale = function(ctx)
        local p = brewer_of(ctx.brew) or ctx.unit
        local n = #(p:GetFriendlyUnitsInRange(5) or {})
        mul(ctx, 1 + 0.06 * clamp(n, 0, 5))
    end,
})

log(string.format("loaded %d brew modifiers and %d catalyst rows", #ROWS, #DATA.catalysts))
