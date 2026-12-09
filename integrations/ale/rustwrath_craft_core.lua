--[[
RustWrath crafting core: the rules of the Work Panel (docs/architecture/crafting-synthesis.md).
ALE (Eluna) Lua 5.2. Pure: no server calls, no globals read; the forge script (and the tests) call
it. It defines one global table, `RustWrathCraftCore`.

A piece in work has:
  progress / difficulty     reach the recipe's difficulty to finish the piece
  quality  / max_quality    decides the grade chances (Plain, Fine, Masterwork) at the end
  durability / max          most actions cost 10; at 0 with progress short, the piece is ruined
  focus / max               what the careful actions cost
  condition                 rolled each step: steady, bright (quality x1.5), brilliant (x4, then
                            dim), dim (x0.5); bright and dim go back to steady
  rhythm                    0-10, +1 per landed quality action; each stack +10% quality, and
                            Masterstroke spends them all for +20% each
  buffs                     name -> steps left (momentum, inspiration, steady_hands, spare,
                            set_shape)

Every action has an id shared by all crafts (`ACTIONS`); a craft gives them its own names.
Risky actions take the window's timing press (0-100): a perfect press adds 30 points of chance.

Numbers are in `K` and `ACTIONS`: tune them live (ALE reloads the file).
]]

local Core = {}

local K = {
    RHYTHM_MAX = 10,
    RHYTHM_STEP = 0.10, -- quality per stack
    MASTER_PER_STACK = 0.20, -- Masterstroke's extra efficiency per stack spent
    PRESS_BONUS = 30, -- chance points a perfect timing press adds to a risky action
    -- Condition roll from a steady step (percent): brilliant, then bright; the rest stays steady.
    BRILLIANT = 4,
    BRIGHT = 22,
    CONDITION_QUALITY = { steady = 1, bright = 1.5, brilliant = 4, dim = 0.5 },
    TEMPER = 30,
    SECOND_WIND = 20,
    -- Fine materials: all of them Fine starts the piece at this share of max quality.
    FINE_START = 0.5,
    -- Grade curves: quality share -> chance (percent), interpolated. Masterwork uses the same curve
    -- on (share - 0.5) / 0.5, so it needs much more quality.
    CURVE = { { 0, 1 }, { 0.5, 15 }, { 0.7, 30 }, { 0.8, 70 }, { 0.9, 90 }, { 1, 100 } },
    MASTER_SHIFT = 0.5,
    QUICK_FINE = 10, -- Quick Craft: percent chance of Fine, never Masterwork
}
Core.K = K

-- kind: "progress", "quality", "both", "buff", "care". p/q: efficiency (percent). focus, wear:
-- costs. chance: percent to land (risky actions take the press). buff/steps: what it starts.
-- step = false: the action takes no step (no condition roll, no buff ticks).
local ACTIONS = {
    { id = "hammer", kind = "progress", p = 100, focus = 0, wear = 10 },
    { id = "heavy", kind = "progress", p = 250, focus = 0, wear = 10, chance = 50, risky = true },
    { id = "measured", kind = "progress", p = 150, focus = 7, wear = 10 },
    { id = "polish", kind = "quality", q = 100, focus = 18, wear = 10 },
    { id = "fine_polish", kind = "quality", q = 125, focus = 32, combo_after = "polish", combo_focus = 18, wear = 10 },
    { id = "risky_polish", kind = "quality", q = 100, focus = 0, wear = 10, chance = 60, risky = true },
    { id = "careful_polish", kind = "quality", q = 100, focus = 25, wear = 5 },
    { id = "masterstroke", kind = "quality", q = 100, focus = 24, wear = 10, needs_rhythm = true },
    { id = "momentum", kind = "buff", focus = 18, wear = 0, buff = "momentum", steps = 4 },
    { id = "inspiration", kind = "buff", focus = 18, wear = 0, buff = "inspiration", steps = 4 },
    { id = "steady_hands", kind = "buff", focus = 32, wear = 0, buff = "steady_hands", steps = 3 },
    { id = "set_shape", kind = "buff", focus = 1, wear = 0, buff = "set_shape", steps = 5, step = false },
    { id = "temper", kind = "care", focus = 88, wear = 0, mend = K.TEMPER },
    { id = "spare", kind = "care", focus = 56, wear = 0, buff = "spare", steps = 4 },
    { id = "second_wind", kind = "care", focus = 0, wear = 0, gain_focus = K.SECOND_WIND, conditions = { bright = true, brilliant = true } },
    { id = "watch", kind = "care", focus = 7, wear = 0 },
}
Core.ACTIONS = ACTIONS
Core.ACTION = {}
for _, a in ipairs(ACTIONS) do
    Core.ACTION[a.id] = a
end

-- What 100% efficiency gives a crafter with `stats` ({ skill, finesse }) on `recipe` ({ level }).
-- A recipe above the crafter's rank is harder: each rank short takes 2%, down to half; each rank
-- over gives 1%, up to +20%.
function Core.base(stats, recipe)
    local diff = (stats.rank or recipe.level) - recipe.level
    local f = diff < 0 and math.max(0.5, 1 + diff * 0.02) or math.min(1.2, 1 + diff * 0.01)
    local progress = math.floor((10 + stats.skill / 5) * f)
    local quality = math.floor((8 + stats.finesse / 6) * f)
    return progress, quality
end

-- Stats from the profession rank until custom stats (S02-03) exist.
function Core.stats_from_rank(rank)
    return { rank = rank, skill = 50 + rank, finesse = 50 + rank, focus = 220 + rank }
end

-- Starting quality from Fine materials. `needs`: { { entry, count } }, `fine`: entry -> how many of
-- that material are Fine (at most its count).
function Core.start_quality(recipe, needs, fine)
    local total, good = 0, 0
    for _, n in ipairs(needs) do
        total = total + n[2]
        good = good + math.min(n[2], math.max(0, (fine and fine[n[1]]) or 0))
    end
    if total == 0 then
        return 0
    end
    return math.floor(recipe.max_quality * K.FINE_START * good / total)
end

function Core.new(recipe, stats, start_quality)
    local bp, bq = Core.base(stats, recipe)
    return {
        step = 1, progress = 0, difficulty = recipe.difficulty,
        quality = math.min(recipe.max_quality, start_quality or 0), max_quality = recipe.max_quality,
        durability = recipe.durability, max_durability = recipe.durability,
        focus = stats.focus, max_focus = stats.focus,
        condition = "steady", rhythm = 0, buffs = {}, last = "",
        base_progress = bp, base_quality = bq, status = "open",
    }
end

local function focus_cost(s, a)
    local cost = a.focus
    if a.combo_after and s.last == a.combo_after then
        cost = a.combo_focus
    end
    return cost
end

local function wear_of(s, a)
    local wear = a.wear or 0
    if wear > 0 and (s.buffs.spare or 0) > 0 then
        wear = math.ceil(wear / 2)
    end
    return wear
end

local function progress_gain(s, a)
    if not a.p then
        return 0
    end
    local mult = 1 + (((s.buffs.momentum or 0) > 0) and 0.5 or 0)
    local gain = math.floor(s.base_progress * a.p / 100 * mult)
    local room = s.difficulty - s.progress
    if (s.buffs.set_shape or 0) > 0 then
        room = room - 1
    end
    return math.max(0, math.min(gain, room))
end

local function quality_gain(s, a)
    if not a.q then
        return 0
    end
    local eff = a.q
    if a.id == "masterstroke" then
        eff = eff + math.floor(K.MASTER_PER_STACK * 100) * s.rhythm
    end
    local buffs = 1 + (((s.buffs.inspiration or 0) > 0) and 0.5 or 0) + (((s.buffs.steady_hands or 0) > 0) and 1 or 0)
    local gain = s.base_quality * eff / 100 * (1 + K.RHYTHM_STEP * s.rhythm) * buffs
        * (K.CONDITION_QUALITY[s.condition] or 1)
    return math.min(math.floor(gain), s.max_quality - s.quality)
end

local function chance_of(a, press)
    if not a.chance then
        return 100
    end
    local bonus = 0
    if a.risky and press then
        bonus = math.floor(K.PRESS_BONUS * math.max(0, math.min(100, press)) / 100)
    end
    return math.min(100, a.chance + bonus)
end

local function ending(s, progress, durability)
    if progress >= s.difficulty then
        return "done"
    elseif durability <= 0 then
        return "fail"
    end
    return ""
end

-- What `id` would do now: { id, usable, reason, focus, wear, progress, quality, chance, eff_p,
-- eff_q, durability, end_hit, end_miss }. `press` (0-100) only for the chance shown.
function Core.preview(s, id, press)
    local a = Core.ACTION[id]
    if not a then
        return { id = id, usable = false, reason = "Unknown action." }
    end
    local o = {
        id = id, kind = a.kind, focus = focus_cost(s, a), wear = wear_of(s, a),
        progress = progress_gain(s, a), quality = quality_gain(s, a),
        chance = chance_of(a, press), risky = a.risky or false, reason = "",
    }
    o.eff_p = a.p and math.floor(a.p * (1 + (((s.buffs.momentum or 0) > 0) and 0.5 or 0))) or 0
    o.eff_q = a.q and (a.q + (a.id == "masterstroke" and math.floor(K.MASTER_PER_STACK * 100) * s.rhythm or 0)) or 0
    local mend = a.mend or 0
    o.durability = math.min(s.max_durability, s.durability - o.wear + mend)
    o.end_hit = ending(s, s.progress + o.progress, o.durability)
    o.end_miss = ending(s, s.progress, o.durability)
    if s.status ~= "open" then
        o.reason = "The piece is finished."
    elseif s.focus < o.focus then
        o.reason = "Not enough focus."
    elseif a.needs_rhythm and s.rhythm < 1 then
        o.reason = "No rhythm built yet."
    elseif a.conditions and not a.conditions[s.condition] then
        o.reason = "Only when the work goes bright or brilliant."
    elseif mend > 0 and s.durability >= s.max_durability then
        o.reason = "Durability is already full."
    elseif a.gain_focus and s.focus >= s.max_focus then
        o.reason = "Focus is already full."
    end
    o.usable = o.reason == ""
    return o
end

function Core.options(s, press)
    local list = {}
    for _, a in ipairs(ACTIONS) do
        list[#list + 1] = Core.preview(s, a.id, press)
    end
    return list
end

-- The next condition after a step from `c`; `roll` is 1-100.
function Core.next_condition(c, roll)
    if c == "brilliant" then
        return "dim"
    elseif c == "bright" or c == "dim" then
        return "steady"
    elseif roll <= K.BRILLIANT then
        return "brilliant"
    elseif roll <= K.BRILLIANT + K.BRIGHT then
        return "bright"
    end
    return "steady"
end

-- Applies `id`. `rolls` = { hit = 1-100, condition = 1-100 }; `press` 0-100 for risky actions.
-- Returns a result { hit, progress, quality, ended } or nil and the reason it can't be done.
function Core.apply(s, id, rolls, press)
    local o = Core.preview(s, id, press)
    if not o.usable then
        return nil, o.reason
    end
    local a = Core.ACTION[id]
    local hit = (rolls.hit or 1) <= o.chance
    local progress = hit and o.progress or 0
    local quality = hit and o.quality or 0
    s.focus = s.focus - o.focus
    s.durability = math.max(0, o.durability)
    s.progress = s.progress + progress
    s.quality = s.quality + quality
    if a.gain_focus then
        s.focus = math.min(s.max_focus, s.focus + a.gain_focus)
    end
    if a.kind == "quality" then
        if a.id == "masterstroke" then
            s.rhythm = 0
        elseif hit then
            s.rhythm = math.min(K.RHYTHM_MAX, s.rhythm + 1)
        end
        if (s.buffs.steady_hands or 0) > 0 then
            s.buffs.steady_hands = 0 -- spent by the next quality action, hit or miss
        end
    end
    local takes_step = a.step ~= false
    if takes_step then
        for name, left in pairs(s.buffs) do
            s.buffs[name] = left > 0 and left - 1 or 0
        end
    end
    if a.buff then
        s.buffs[a.buff] = a.steps
    end
    s.last = id
    local e = ending(s, s.progress, s.durability)
    if e == "done" then
        s.status = "done"
    elseif e == "fail" then
        s.status = "failed"
    elseif takes_step then
        s.step = s.step + 1
        s.condition = Core.next_condition(s.condition, rolls.condition or 100)
    end
    return { hit = hit, progress = progress, quality = quality, ended = e }
end

local function curve(share)
    local pts = K.CURVE
    if share <= pts[1][1] then
        return pts[1][2]
    end
    for i = 2, #pts do
        if share <= pts[i][1] then
            local a, b = pts[i - 1], pts[i]
            return a[2] + (b[2] - a[2]) * (share - a[1]) / (b[1] - a[1])
        end
    end
    return pts[#pts][2]
end

-- Percent chances at quality `q` of `max`: { fine = Fine or better, master = Masterwork }.
function Core.grade_chances(q, max)
    local share = max > 0 and math.min(1, q / max) or 0
    local fine = math.floor(curve(share))
    local master = math.floor(curve(math.max(0, (share - K.MASTER_SHIFT) / (1 - K.MASTER_SHIFT))))
    if share < K.MASTER_SHIFT then
        master = 0
    end
    return { fine = fine, master = math.min(fine, master) }
end

-- The grade a finished piece gets: "Plain", "Fine" or "Masterwork"; `roll` 1-100.
function Core.grade(q, max, roll)
    local c = Core.grade_chances(q, max)
    if roll <= c.master then
        return "Masterwork"
    elseif roll <= c.fine then
        return "Fine"
    end
    return "Plain"
end

-- Quick Craft: no panel, one roll.
function Core.quick_grade(roll)
    return roll <= K.QUICK_FINE and "Fine" or "Plain"
end

-- The state as one line for the window (the forge script's STATE message carries it).
function Core.encode(s)
    local buffs = {}
    for _, name in ipairs({ "momentum", "inspiration", "steady_hands", "spare", "set_shape" }) do
        buffs[#buffs + 1] = tostring(s.buffs[name] or 0)
    end
    local c = Core.grade_chances(s.quality, s.max_quality)
    return table.concat({ s.step, s.progress, s.difficulty, s.quality, s.max_quality, s.durability,
        s.max_durability, s.focus, s.max_focus, s.condition, s.rhythm, table.concat(buffs, ","), c.fine,
        c.master, s.base_progress, s.base_quality }, "\t")
end

RustWrathCraftCore = Core
return Core
