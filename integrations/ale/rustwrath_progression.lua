--[[
RustWrath progression: lets a player see where they stand in mod-individual-progression.
ALE (Eluna) Lua 5.2, live: no core rebuild, no restart. Task note:
`.scratch/project-b/handoffs/2026-12-10-ip-multiclass.md`.

The module keeps each character's progression as hidden quests 66001..66018: the highest one
rewarded is the character's tier (0 = none). It rewards them silently and only GMs have `.ip get`,
so a player never learns their tier, their level cap, or what opens the next one. This script:
  - `.progress` (any player): tier, level cap, and the next boss or quest that advances it.
  - announces a new tier when the module rewards one of those quests (chat line plus the
    centre-screen notice). Rewards in the first seconds after login are the module's own
    login fix-ups (starting tier, death knights, excluded bot accounts) and are not announced.
  - solo dungeon gates (SOLO_GATES, below; owner chose them 2026-12-10): a dungeon's
    last boss records a tier the same way the module does.
It reads and writes only the quest state the module already keeps, so it can never disagree
with it. Check: `python integrations/ale/audit/progression_test.py` (lupa, no worldserver).

Boss and quest lists are from mod-individual-progression `IndividualProgression.cpp`
(`checkKillProgression`, `checkIPProgression`) and `IndividualProgressionPlayer.cpp`
(`OnPlayerCompleteQuest`, `OnPlayerSetMaxLevel`). Any later boss also advances the tier
(the module only moves forward), so "next" is the nearest gate, not the only one.
]]

local FIRST_QUEST = 66001
local LAST_TIER = 18
local LOGIN_QUIET_SECONDS = 10

local EV = {
    PLAYER_ON_LOGIN = 3, PLAYER_ON_LOGOUT = 4, PLAYER_ON_KILL_CREATURE = 7, PLAYER_ON_COMMAND = 42,
    PLAYER_ON_COMPLETE_QUEST = 54, PLAYER_ON_PET_KILL = 58,
}

-- Solo dungeon gates (owner chose them on 2026-12-10). A five-player
-- dungeon's last boss also advances the tier, so a solo player is not held at 60/70 by 40- and
-- 25-player raids. The module cannot do this from config: it counts only kills above elite rank
-- (`OnPlayerCreatureKill`), and these bosses are rank 1. Raid bosses keep working as before.
-- Tiers 4-5 (the Ahn'Qiraj gong quests) and 7->8 ("Into the Breach") stay quests: they are
-- soloable. Wrath tiers 14-18 lie past the last level cap and stay with the raids.
local SOLO_GATES = true
-- [creature entry] = { tier it gives, who and where }. Entries and ranks checked against the
-- core's base creature_template (all rank 1, levels 56-72).
local GATE_BOSSES = {
    [9019] = { 1, "Emperor Dagran Thaurissan in Blackrock Depths" },
    [9568] = { 2, "Overlord Wyrmthalak in Lower Blackrock Spire" },
    [10363] = { 3, "General Drakkisath in Upper Blackrock Spire" },
    [10440] = { 6, "Baron Rivendare in Stratholme" },
    [1853] = { 7, "Darkmaster Gandling in Scholomance" },
    [16808] = { 9, "Warchief Kargath Bladefist in the Shattered Halls" },
    [17798] = { 10, "Warlord Kalithresh in the Steamvault" },
    [18708] = { 11, "Murmur in the Shadow Labyrinth" },
    [20912] = { 12, "Harbinger Skyriss in the Arcatraz" },
    [24664] = { 13, "Kael'thas Sunstrider in Magisters' Terrace" },
}
local GATE_RANGE = 100 -- yards: group members this close to the kill share it

-- [tier] = { name of the tier reached, what reaching it opens, gate to the next tier }
local TIERS = {
    -- The Onyxia's Lair and Naxxramas (40) portals refuse without a message (OnPlayerBeforeTeleport),
    -- so their entry rules are spelled out here; other gated portals say what they need.
    [0] = { "Vanilla", "Molten Core and Onyxia's Lair.", "Kill Ragnaros in Molten Core." },
    [1] = { "Molten Core cleared", "Blackwing Lair.",
        "Kill Onyxia in Onyxia's Lair (level 50 and the Drakefire Amulet to enter)." },
    [2] = { "Onyxia slain", "Nothing new; Blackwing Lair stays open.", "Kill Nefarian in Blackwing Lair." },
    [3] = { "Blackwing Lair cleared", "Zul'Gurub, the Ahn'Qiraj War Effort and the Scepter of the Shifting Sands quests.",
        "Ring the Scarab Gong: complete \"Bang a Gong!\"." },
    [4] = { "Ahn'Qiraj gates open", "The Ahn'Qiraj raids and the war in Silithus.",
        "Complete \"Chaos and Destruction\"." },
    [5] = { "War of the Shifting Sands", "Field Duty quests and all Cenarion Hold vendors.",
        "Kill C'Thun in Temple of Ahn'Qiraj." },
    [6] = { "C'Thun slain", "Naxxramas (40) and the Scourge Invasion.",
        "Kill Kel'Thuzad in Naxxramas (40) (complete a Naxxramas attunement quest to enter)." },
    [7] = { "Naxxramas (40) cleared", "The Dark Portal quest \"Into the Breach\".",
        "Complete \"Into the Breach\" at the Dark Portal." },
    [8] = { "The Burning Crusade", "Outland, level cap 70, Karazhan, Gruul's Lair and Magtheridon's Lair.",
        "Kill Prince Malchezaar in Karazhan." },
    [9] = { "Tier 4 cleared", "Serpentshrine Cavern and Tempest Keep.", "Kill Kael'thas Sunstrider in Tempest Keep." },
    [10] = { "Tier 5 cleared", "Mount Hyjal and the Black Temple.", "Kill Illidan Stormrage in the Black Temple." },
    [11] = { "Tier 6 cleared", "Zul'Aman.", "Kill Zul'jin in Zul'Aman." },
    [12] = { "Zul'Aman cleared", "The Isle of Quel'Danas, Magisters' Terrace and Sunwell Plateau.",
        "Kill Kil'jaeden in Sunwell Plateau." },
    [13] = { "Wrath of the Lich King", "Northrend, level cap 80, Naxxramas, Eye of Eternity and Obsidian Sanctum.",
        "Kill Kel'Thuzad in Naxxramas." },
    [14] = { "Naxxramas cleared", "Ulduar.", "Kill Yogg-Saron in Ulduar." },
    [15] = { "Ulduar cleared", "Trial of the Crusader.", "Kill Anub'arak in Trial of the Crusader." },
    [16] = { "Trial of the Crusader cleared", "Icecrown Citadel.", "Kill the Lich King in Icecrown Citadel." },
    [17] = { "The Lich King slain", "The Ruby Sanctum.", "Kill Halion in the Ruby Sanctum." },
    [18] = { "Halion slain", "Everything.", nil },
}

local TAG = "|cff66ccff[Progression]|r "
local LOGIN_AT = {}

local function tier_of(player)
    local tier = 0
    for i = 1, LAST_TIER do
        if player:GetQuestRewardStatus(FIRST_QUEST + i - 1) then
            tier = i
        end
    end
    return tier
end

-- OnPlayerSetMaxLevel: 60 before tier 8, 70 before tier 13, then the realm's own cap.
local function level_cap(tier)
    if tier < 8 then
        return "60"
    elseif tier < 13 then
        return "70"
    end
    return "80"
end

local function say(player, text)
    player:SendBroadcastMessage(TAG .. text)
end

-- The dungeon boss that gives the lowest tier above `tier`, or nil.
local function next_gate(tier)
    if not SOLO_GATES then
        return nil
    end
    local best
    for _, gate in pairs(GATE_BOSSES) do
        if gate[1] > tier and (not best or gate[1] < best[1]) then
            best = gate
        end
    end
    return best
end

local function say_next(player, tier, tail)
    local row = TIERS[tier]
    if not row[3] then
        say(player, "You have reached the last tier.")
        return
    end
    say(player, "Next: " .. row[3] .. tail)
    local gate = next_gate(tier)
    if gate then
        say(player, string.format("Or kill %s: it takes you to tier %d (%s).", gate[2], gate[1], TIERS[gate[1]][1]))
    end
end

local function report(player)
    local tier = tier_of(player)
    local row = TIERS[tier]
    say(player, string.format("Tier %d of %d: |cffffd100%s|r. Level cap %s.", tier, LAST_TIER, row[1], level_cap(tier)))
    say(player, "Open now: " .. row[2])
    say_next(player, tier, " Killing a later progression boss also counts.")
end

-- Records a tier the way the module's UpdateProgressionState does (take, complete and reward
-- the hidden quest); the module's own hooks and on_complete_quest then see it as any other.
-- ALE's AddQuest goes through Player::CanAddQuest, which (unlike the module's direct AddQuest)
-- needs a free quest log slot; it checks no level. A full log is reported, not worked around:
-- `.ip set` cannot be run for a player from the console (it reads the caller's target).
-- Differences from the module's own path: ALE's RewardQuest announces, so the client also prints
-- "Progression Quest completed."; and ProgressionLimit (0 here) is not read from the config.
local function advance(player, tier, boss)
    if tier <= tier_of(player) then
        return
    end
    local account = player:GetAccountName() or ""
    if account:upper():find("^RNDBOT") then
        return -- excluded accounts: the module syncs bots to their group leader
    end
    local quest = FIRST_QUEST + tier - 1
    player:AddQuest(quest)
    if player:GetQuestStatus(quest) == 0 then
        say(player, string.format("%s would open tier %d, but your quest log is full. Free a slot and kill it again.", boss, tier))
        return
    end
    player:CompleteQuest(quest)
    player:RewardQuest(quest)
    if not player:GetQuestRewardStatus(quest) then
        PrintInfo(string.format("[progression] tier %d for %s did not record (quest %d status %d)",
            tier, player:GetName(), quest, player:GetQuestStatus(quest)))
        say(player, string.format("%s should have opened tier %d, but it did not record. Tell the realm owner.", boss, tier))
    end
end

local function on_kill_creature(_, killer, killed)
    if not SOLO_GATES or not killer or not killed then
        return
    end
    local gate = GATE_BOSSES[killed:GetEntry()]
    if not gate then
        return
    end
    advance(killer, gate[1], gate[2])
    local group = killer:GetGroup()
    if not group then
        return
    end
    for _, member in pairs(group:GetMembers() or {}) do
        if member ~= killer and member:GetMapId() == killer:GetMapId()
            and member:GetInstanceId() == killer:GetInstanceId()
            and killer:GetDistance(member) <= GATE_RANGE then
            advance(member, gate[1], gate[2])
        end
    end
end

local function on_command(_, player, command)
    if not player then
        return
    end
    local word = tostring(command):lower():match("^%s*(%S+)")
    if word ~= "progress" and word ~= "progression" then
        return
    end
    report(player)
    return false
end

local function on_complete_quest(_, player, quest)
    if not player or not quest then
        return
    end
    local tier = quest:GetId() - FIRST_QUEST + 1
    if tier < 1 or tier > LAST_TIER then
        return
    end
    local since = LOGIN_AT[player:GetGUIDLow()]
    if not since or os.time() - since < LOGIN_QUIET_SECONDS then
        return
    end
    local row = TIERS[tier]
    player:SendAreaTriggerMessage("Progression advanced: " .. row[1])
    say(player, string.format("Advanced to tier %d: |cffffd100%s|r. Level cap %s. Now open: %s",
        tier, row[1], level_cap(tier), row[2]))
    say_next(player, tier, " Type .progress to see this again.")
end

local function on_login(_, player)
    LOGIN_AT[player:GetGUIDLow()] = os.time()
end

local function on_logout(_, player)
    LOGIN_AT[player:GetGUIDLow()] = nil
end

-- A `.reload ALE` loses LOGIN_AT; characters already online count as past their login.
for _, player in pairs(GetPlayersInWorld() or {}) do
    LOGIN_AT[player:GetGUIDLow()] = 0
end

RegisterPlayerEvent(EV.PLAYER_ON_LOGIN, on_login)
RegisterPlayerEvent(EV.PLAYER_ON_LOGOUT, on_logout)
RegisterPlayerEvent(EV.PLAYER_ON_KILL_CREATURE, on_kill_creature)
-- A pet or totem landing the killing blow skips the event above; its owner gets this one instead.
RegisterPlayerEvent(EV.PLAYER_ON_PET_KILL, on_kill_creature)
RegisterPlayerEvent(EV.PLAYER_ON_COMMAND, on_command)
RegisterPlayerEvent(EV.PLAYER_ON_COMPLETE_QUEST, on_complete_quest)
