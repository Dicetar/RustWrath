-- Tests for rustwrath_craft_core.lua (pure rules). Run craft_core_test.py.
local Core = dofile(SCRIPT)
local out, fails = {}, 0
local function check(name, ok, detail)
    out[#out + 1] = (ok and "PASS " or "FAIL ") .. name .. (detail and (" (" .. detail .. ")") or "")
    if not ok then fails = fails + 1 end
end

local RECIPE = { level = 30, difficulty = 120, max_quality = 240, durability = 80 }
local STATS = Core.stats_from_rank(30)
local SURE = { hit = 1, condition = 100 } -- lands, stays steady

-- Plain hammering finishes the piece with no quality.
do
    local s = Core.new(RECIPE, STATS, 0)
    local n = 0
    while s.status == "open" and n < 20 do
        assert(Core.apply(s, "hammer", SURE))
        n = n + 1
    end
    check("hammering alone finishes", s.status == "done" and s.quality == 0, n .. " blows")
end

-- Durability runs out on polishing: the piece fails.
do
    local s = Core.new(RECIPE, STATS, 0)
    for _ = 1, 8 do
        Core.apply(s, "risky_polish", SURE)
    end
    check("durability 0 before progress fails the piece", s.status == "failed")
end

-- A finishing blow at 0 durability still finishes (progress first).
do
    local s = Core.new(RECIPE, STATS, 0)
    s.durability, s.progress = 10, RECIPE.difficulty - 5
    Core.apply(s, "hammer", SURE)
    check("the last blow finishes even at 0 durability", s.status == "done")
end

-- Combo: Fine Polish costs less right after Polish.
do
    local s = Core.new(RECIPE, STATS, 0)
    local before = Core.preview(s, "fine_polish").focus
    Core.apply(s, "polish", SURE)
    check("fine polish is cheaper after polish", Core.preview(s, "fine_polish").focus < before)
end

-- Rhythm builds on landed quality actions and Masterstroke spends it for more quality.
do
    local s = Core.new(RECIPE, STATS, 0)
    check("masterstroke needs rhythm", not Core.preview(s, "masterstroke").usable)
    Core.apply(s, "polish", SURE)
    Core.apply(s, "polish", SURE)
    local plain = Core.preview(s, "polish").quality
    local master = Core.preview(s, "masterstroke").quality
    check("rhythm counts landed polishes", s.rhythm == 2)
    check("masterstroke beats a polish with rhythm", master > plain, plain .. " < " .. master)
    Core.apply(s, "masterstroke", SURE)
    check("masterstroke spends the rhythm", s.rhythm == 0)
end

-- A missed risky polish gives nothing and no rhythm, but still wears.
do
    local s = Core.new(RECIPE, STATS, 0)
    Core.apply(s, "risky_polish", { hit = 100, condition = 100 })
    check("a miss gives no quality or rhythm, wears", s.quality == 0 and s.rhythm == 0 and s.durability == 70)
end

-- The timing press raises a risky action's chance, up to +30.
do
    local s = Core.new(RECIPE, STATS, 0)
    check("press adds chance", Core.preview(s, "heavy", 0).chance == 50 and Core.preview(s, "heavy", 100).chance == 80
        and Core.preview(s, "heavy", 50).chance == 65)
end

-- Conditions: brilliant -> dim -> steady; bright -> steady; quality multipliers.
do
    check("brilliant is followed by dim", Core.next_condition("brilliant", 1) == "dim")
    check("dim and bright go back to steady", Core.next_condition("dim", 1) == "steady" and Core.next_condition("bright", 1) == "steady")
    check("a low roll from steady is brilliant", Core.next_condition("steady", 3) == "brilliant"
        and Core.next_condition("steady", 20) == "bright" and Core.next_condition("steady", 50) == "steady")
    local s = Core.new(RECIPE, STATS, 0)
    local q = Core.preview(s, "polish").quality
    s.condition = "brilliant"
    check("brilliant quadruples quality", Core.preview(s, "polish").quality == math.floor(s.base_quality * 4))
    s.condition = "steady"
    check("second wind only when bright", not Core.preview(s, "second_wind").usable)
    assert(q > 0)
end

-- Set Shape stops progress one short and takes no step.
do
    local s = Core.new(RECIPE, STATS, 0)
    s.progress = RECIPE.difficulty - 3
    Core.apply(s, "set_shape", SURE)
    check("set shape takes no step", s.step == 1)
    Core.apply(s, "heavy", SURE)
    check("set shape keeps the piece one short", s.status == "open" and s.progress == RECIPE.difficulty - 1)
end

-- Buffs last their steps.
do
    local s = Core.new(RECIPE, STATS, 0)
    Core.apply(s, "inspiration", SURE)
    local boosted = Core.preview(s, "polish").quality
    for _ = 1, 4 do Core.apply(s, "watch", SURE) end
    check("inspiration lasts 4 steps", boosted > Core.preview(s, "polish").quality)
end

-- Fine materials and grade curves.
do
    local needs = { { 1, 4 }, { 2, 1 } }
    check("all fine materials start at half quality", Core.start_quality(RECIPE, needs, { [1] = 4, [2] = 1 }) == 120)
    check("no fine materials start at 0", Core.start_quality(RECIPE, needs, {}) == 0)
    local c0, c50, c100 = Core.grade_chances(0, 400), Core.grade_chances(200, 400), Core.grade_chances(400, 400)
    check("grade curve", c0.fine == 1 and c0.master == 0 and c50.fine == 15 and c100.fine == 100 and c100.master == 100,
        c50.fine .. "/" .. c50.master)
    check("grade rolls", Core.grade(400, 400, 100) == "Masterwork" and Core.grade(0, 400, 50) == "Plain")
end

-- A sensible rotation at the recipe's rank: how often it ends Fine or better (no press, real rolls).
do
    math.randomseed(7)
    local done, fine, master, n, qsum = 0, 0, 0, 400, 0
    for _ = 1, n do
        local s = Core.new(RECIPE, STATS, 0)
        -- The policy a steady player follows: quality first (inspiration, polish combos, a
        -- masterstroke under steady hands), durability kept above one blow, then momentum and blows.
        local i = 1
        local function ok(id) return Core.preview(s, id).usable end
        while s.status == "open" and i <= 40 do
            local id
            local blow = math.max(1, math.floor(s.base_progress))
            local blows_left = math.ceil((s.difficulty - s.progress) / blow)
            local spare_dur = s.durability - blows_left * 10
            local finishing = s.quality >= s.max_quality * 0.9 or s.focus < 40
                or (spare_dur <= 10 and not ok("temper"))
            if spare_dur <= 10 and not finishing and ok("temper") then
                id = "temper"
            elseif s.condition == "bright" and ok("second_wind") and s.focus < 60 then
                id = "second_wind"
            elseif s.condition == "brilliant" and not finishing and ok("polish") then
                id = "polish"
            elseif not finishing then
                if (s.buffs.inspiration or 0) == 0 and s.rhythm < 5 and ok("inspiration") then
                    id = "inspiration"
                elseif s.rhythm >= 6 and (s.buffs.steady_hands or 0) == 0 and ok("steady_hands") then
                    id = "steady_hands"
                elseif s.rhythm >= 6 and ok("masterstroke") then
                    id = "masterstroke"
                elseif s.last == "polish" and ok("fine_polish") then
                    id = "fine_polish"
                elseif ok("polish") then
                    id = "polish"
                end
            end
            if not id then
                if (s.buffs.momentum or 0) == 0 and s.progress + blow * 2 < s.difficulty and ok("momentum") then
                    id = "momentum"
                else
                    id = "hammer"
                end
            end
            Core.apply(s, id, { hit = math.random(100), condition = math.random(100) })
            i = i + 1
        end
        if s.status == "done" then
            done = done + 1
            qsum = qsum + s.quality / s.max_quality
            local g = Core.grade(s.quality, s.max_quality, math.random(100))
            if g ~= "Plain" then fine = fine + 1 end
            if g == "Masterwork" then master = master + 1 end
        end
    end
    out[#out + 1] = string.format("INFO rotation: done %d%%, fine+ %d%%, masterwork %d%%, avg quality %d%%", math.floor(done * 100 / n), math.floor(fine * 100 / n), math.floor(master * 100 / n), math.floor(qsum * 100 / math.max(1, done)))
    check("a planned rotation finishes nearly always", done >= n * 0.9)
end

return table.concat(out, "\n") .. "\n" .. (fails == 0 and "all ok" or (fails .. " FAILED"))
