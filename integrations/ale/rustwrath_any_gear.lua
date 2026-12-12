--[=[
Any class uses any weapon, armor and shield (owner, 2026-12-12), as in Elden Ring.

At login a player gets every weapon skill (at their level's maximum), cloth to plate, shields,
dual wield, Block, and the shots a bow, a thrown weapon and a wand need. What they already have is
left alone. Playerbots are skipped: they pick gear by these skills and would dress out of class.

Two limits live in tables the server reads only at start, opened by
`integrations/sql/rustwrath_any_gear.sql`: the skill lines' classes, and the class list on items.
Until that start a granted skill works, but the next login drops it and mails the worn gear back;
the script sees this and says so in chat.

ALE quirk: `Player:SetSkill(id, a, b, c)` calls the core's `SetSkill(id, step = b, value = c,
maximum = a)`, not the order its own documentation gives.
]=]

local G = {}
RUSTWRATH_ANY_GEAR = G

local LOGIN = 3
local POINTS_PER_LEVEL = 5

-- Each skill with the passive spell that teaches it (and sends the client its proficiency).
-- `armor` skills are known or not; the others have a value.
G.SKILLS = {
    { skill = 43, spell = 201 },    -- swords
    { skill = 44, spell = 196 },    -- axes
    { skill = 45, spell = 264 },    -- bows
    { skill = 46, spell = 266 },    -- guns
    { skill = 54, spell = 198 },    -- maces
    { skill = 55, spell = 202 },    -- two-handed swords
    { skill = 136, spell = 227 },   -- staves
    { skill = 160, spell = 199 },   -- two-handed maces
    { skill = 172, spell = 197 },   -- two-handed axes
    { skill = 173, spell = 1180 },  -- daggers
    { skill = 176, spell = 2567 },  -- thrown
    { skill = 226, spell = 5011 },  -- crossbows
    { skill = 228, spell = 5009 },  -- wands
    { skill = 229, spell = 200 },   -- polearms
    { skill = 473, spell = 15590 }, -- fist weapons
    { skill = 118, spell = 674 },   -- dual wield
    { skill = 415, spell = 9078, armor = true }, -- cloth
    { skill = 414, spell = 9077, armor = true }, -- leather
    { skill = 413, spell = 8737, armor = true }, -- mail
    { skill = 293, spell = 750, armor = true },  -- plate
    { skill = 433, spell = 9116, armor = true }, -- shield
}

local BLOCK, SHOOT, THROW, SHOOT_WAND, AUTO_SHOT = 107, 3018, 2764, 5019, 75

local function log(text)
    PrintInfo("[rustwrath_any_gear] " .. text)
end

local function learn(player, spell)
    if not player:HasSpell(spell) then
        player:LearnSpell(spell)
    end
end

-- Gives `player` what is missing; answers how many skills that was.
function G.grant(player)
    local maximum = player:GetLevel() * POINTS_PER_LEVEL
    local given, closed = 0, false
    for _, s in ipairs(G.SKILLS) do
        local had = player:HasSkill(s.skill)
        learn(player, s.spell)
        if not had then
            given = given + 1
            -- With the skill line open the spell brings its skill; else the server has not read
            -- the SQL yet.
            closed = closed or not player:HasSkill(s.skill)
            local value = s.armor and 1 or maximum
            player:SetSkill(s.skill, value, 0, value)
        end
    end
    learn(player, BLOCK)
    if not player:HasSpell(AUTO_SHOT) then
        learn(player, SHOOT)
    end
    learn(player, THROW)
    learn(player, SHOOT_WAND)
    if closed then
        player:SendBroadcastMessage("|cffd0a060Any gear:|r you can use every weapon, armor and shield."
            .. " Until the server restarts, take off what your class could not wear before you log out,"
            .. " or it comes back by mail.")
    end
    if given > 0 then
        log(player:GetName() .. " was given " .. given .. " gear skills"
            .. (closed and " (until the next login: the server has not read the SQL yet)" or ""))
    end
    return given
end

local function serve(player)
    if player and not player:IsBot() then
        local ok, why = pcall(G.grant, player)
        if not ok then
            log("grant failed: " .. tostring(why))
        end
    end
end

-- Clients keep the items they have seen on disk, class list and all. Once the server runs with the
-- opened lists they are told to drop them (the bridge repeats the epoch at every login); the row
-- of entry 0 says it was done.
function G.refresh_client_items()
    local q = WorldDBQuery("SELECT `entry` FROM `rw_any_gear_undo` WHERE `entry` > 0 LIMIT 1")
    local item = q and GetItemTemplate(q:GetUInt32(0))
    if not item or item:GetAllowableClass() ~= -1
        or WorldDBQuery("SELECT 1 FROM `rw_any_gear_undo` WHERE `entry` = 0") then
        return false
    end
    WorldDBQuery("REPLACE INTO `rw_native_cache_epoch` (`table_name`, `epoch`)"
        .. " VALUES ('item_template', UNIX_TIMESTAMP())")
    WorldDBQuery("INSERT INTO `rw_any_gear_undo` (`entry`, `AllowableClass`) VALUES (0, 0)")
    log("clients drop their saved items at the next login")
    return true
end

WorldDBQuery("CREATE TABLE IF NOT EXISTS `rw_any_gear_undo` (`entry` INT UNSIGNED NOT NULL PRIMARY KEY,"
    .. " `AllowableClass` INT NOT NULL)")

RegisterPlayerEvent(LOGIN, function(_, player)
    serve(player)
end)

-- After a reload the players already in have had no login event.
CreateLuaEvent(function()
    local ok, why = pcall(G.refresh_client_items)
    if not ok then
        log("item refresh failed: " .. tostring(why))
    end
    for _, player in ipairs(GetPlayersInWorld() or {}) do
        serve(player)
    end
end, 1000, 1)

log("loaded")
