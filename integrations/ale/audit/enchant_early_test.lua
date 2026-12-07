-- Checks rustwrath_enchant_rows.lua's early-access helpers (no server). Run enchant_early_test.py.
function PrintInfo() end
function WorldDBQuery() return nil end
function RegisterPlayerEvent() end
function GetPlayersInWorld() return {} end
local SET = {}
function rw_native_set_enchant_levels(t)
    local n = 0
    for id in pairs(t) do
        SET[id] = true
        n = n + 1
    end
    return n
end
dofile(SCRIPT)
local R = RW_ENCHANT_ROWS
local out, failed = {}, false
local function check(name, ok)
    out[#out + 1] = (ok and "PASS " or "FAIL ") .. name
    failed = failed or not ok
end
local function near(a, b) return math.abs(a - b) < 1e-9 end

-- Early strength follows creature health: tiny at 10, a third at 60, full at 80 and above.
check("scale at level 1", near(R.scale(1), 0.02))
check("scale at level 10", near(R.scale(10), 0.03))
check("scale at level 15 is between its anchors", near(R.scale(15), 0.05))
check("scale at level 60", near(R.scale(60), 0.33))
check("scale at level 80 is full", near(R.scale(80), 1.0))
check("scale above 80 stays full", near(R.scale(85), 1.0))
local rising = true
for level = 2, 80 do
    if R.scale(level) < R.scale(level - 1) then rising = false end
end
check("scale never falls with level", rising)
-- Seam Breaker's early T6 at level 10: 450 x 0.03, about 14 Shadow.
check("early Seam Breaker at 10 is about 14", math.floor(450 * R.scale(10) + 0.5) == 14)

-- Hand-out windows.
local a, b = R.hand_out(6, "full")
check("full T6 from 60, no end", a == 60 and b == nil)
a, b = R.hand_out(7, "full")
check("full T7 from 70, no end", a == 70 and b == nil)
a, b = R.hand_out(6, "percent")
check("percent T6 from 10, no end", a == 10 and b == nil)
a, b = R.hand_out(7, "early")
check("early T7 from 20 to 69", a == 20 and b == 69)

-- drop_levels records both ends, and a plain number clears an old end.
R.drop_levels({ [100658] = { 10, 59 }, [100620] = 60 })
check("early row records its window",
    RUSTWRATH_ENCHANT_ROLL_LEVEL[100658] == 10 and RUSTWRATH_ENCHANT_ROLL_MAX_LEVEL[100658] == 59)
RUSTWRATH_ENCHANT_ROLL_MAX_LEVEL[100620] = 99
R.drop_levels({ [100620] = 60 })
check("full row has no end", RUSTWRATH_ENCHANT_ROLL_LEVEL[100620] == 60
    and RUSTWRATH_ENCHANT_ROLL_MAX_LEVEL[100620] == nil)
check("required levels cleared live", SET[100658] and SET[100620])

return table.concat(out, "\n")
