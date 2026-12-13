--[=[
RustWrath: combining spare stones. ALE (Eluna) Lua, live: no core rebuild, no restart.

Design: docs/superpowers/specs/2026-12-13-greater-stones-design.md.

Recipes (B.RECIPES):
  5 Common Skill Stones (861020)  -> a Skill Stone holding a random named skill
  5 Moveset Stones (861000)       -> a Greater Moveset Stone (861001, rustwrath_weapon_movesets.lua)
  3 Memory Stones (861010)        -> a Skill Stone holding a named skill the player picks

The Common Skill and Moveset Stones' own menus show `B.label` and call `B.open`. The Memory Stone's
use opens `B.memory_menu` (rustwrath_souls_catalysts.lua): unlock a spell slot, or combine.

`B.exchange` never loses a stone: the result is given first (nothing is taken when it does not
fit), then the cost is taken and checked by count, and a short payment is undone. Only stones in
the bags count. It all happens in one call; an open menu holds nothing but the player's choice.

Global: RUSTWRATH_STONE_COMBINE = B.
]=]

local B = {}

local COMMON_SKILL, MOVESET, GREATER, MEMORY = 861020, 861000, 861001, 861010
local MENU_ID, NPC_TEXT = 920730, 1
local EV_LOGOUT, EV_GOSSIP_SELECT = 4, 2
local SLOT_MAIN = 15
local S_OPEN, S_SKILL, S_PAGE, S_CONFIRM, S_CANCEL, S_UNLOCK, S_ALL = 1, 2, 3, 4, 5, 6, 7
-- AzerothCore asserts on more than 32 gossip items; a page leaves room for its other lines.
local PAGE = 28

B.RECIPES = {
    [COMMON_SKILL] = { cost = 5, name = "Common Skill Stones", gives = "a random named Skill Stone" },
    [MOVESET] = { cost = 5, name = "Moveset Stones", gives = "a Greater Moveset Stone" },
    [MEMORY] = { cost = 3, name = "Memory Stones", gives = "a Skill Stone of your choice", choose = true },
}

-- Item texts that name the new use; the Moveset Stone's is its own script's.
local TEXTS = {
    [COMMON_SKILL] = "Use: choose a common skill for a wielded weapon, or combine 5 into a random named Skill Stone.",
    [MEMORY] = "Use: unlock one more spell slot (Souls mode, up to 10), or combine 3 into a Skill Stone of your choice.",
}

local PENDING = {} -- player guid low -> { entry, skill, all }

local function log(text)
    PrintInfo("[stone combine] " .. text)
end

local function say(player, text)
    player:SendBroadcastMessage("|cffd0a060Stones:|r " .. text)
end

local function skills()
    return type(RUSTWRATH_WEAPON_SKILLS) == "table" and RUSTWRATH_WEAPON_SKILLS or nil
end

-- The stones in the bags (the bank does not count).
function B.count(player, entry)
    return tonumber(player:GetItemCount(entry)) or 0
end

-- The menu line for a stone's recipe.
function B.label(player, entry)
    local r = B.RECIPES[entry]
    return string.format("Combine %d %s into %s (you have %d)", r.cost, r.name, r.gives, B.count(player, entry))
end

-- Gives first, then takes `cost` of `entry`. `give()` returns the new item or nil; `undo(item)`
-- takes it back. Returns the item, or nil and "few" | "full" | "kept".
function B.exchange(player, entry, cost, give, undo)
    local before = B.count(player, entry)
    if before < cost then
        return nil, "few"
    end
    local item = give()
    if not item then
        return nil, "full"
    end
    local ok, err = pcall(player.RemoveItem, player, entry, cost)
    local taken = before - B.count(player, entry)
    if taken >= cost then
        return item
    end
    log(string.format("player %d: %d of %d x %d taken (%s); undone", player:GetGUIDLow(), taken, cost, entry,
        ok and "no error" or tostring(err)))
    undo(item)
    if taken > 0 then
        player:AddItem(entry, taken)
    end
    return nil, "kept"
end

-- The named skills, by name; only those `group` can carry when it is given.
function B.named_skills(group)
    local W, out = skills(), {}
    for id = 1, W and #W.SKILLS or 0 do
        if W.SKILLS[id].kind == "named" and (not group or W.fits(id, group)) then
            out[#out + 1] = id
        end
    end
    table.sort(out, function(a, b)
        local x, y = W.SKILLS[a].name, W.SKILLS[b].name
        if x == y then return a < b end
        return x < y
    end)
    return out
end

local function is_named(id)
    local W = skills()
    return W and W.SKILLS[id] and W.SKILLS[id].kind == "named" or false
end

-- Makes the recipe. `skill` is the picked skill of a Memory Stone recipe. Returns whether it did.
function B.combine(player, entry, skill)
    local r = B.RECIPES[entry]
    if not r then
        return false
    end
    local made, give, undo
    if entry == MOVESET then
        if not GetItemTemplate(GREATER) then
            say(player, "Greater Moveset Stones are not ready; nothing was used.")
            return false
        end
        made = "a Greater Moveset Stone"
        give = function() return player:AddItem(GREATER, 1) end
        undo = function() player:RemoveItem(GREATER, 1) end
    else
        local W = skills()
        if not r.choose then
            local list = B.named_skills()
            skill = #list > 0 and list[math.random(#list)] or nil
        end
        if not W or not skill or not is_named(skill) then
            say(player, "that skill cannot be made; nothing was used.")
            return false
        end
        local name = W.SKILLS[skill].name
        made = "the " .. name .. " Skill Stone"
        give = function() return W.give_named_stone(player, "skill", skill) end
        undo = function(item)
            local guid = item:GetGUIDLow()
            player:RemoveItem(item, 1)
            CharDBExecute("DELETE FROM rw_weapon_traits WHERE item_guid = " .. guid)
            W.stone_rows[guid] = nil
        end
    end
    local item, why = B.exchange(player, entry, r.cost, give, undo)
    if item then
        say(player, string.format("%d %s became %s.", r.cost, r.name, made))
        return true
    end
    if why == "few" then
        say(player, string.format("you need %d %s in your bags and have %d; nothing was used.", r.cost, r.name,
            B.count(player, entry)))
    elseif why == "full" then
        say(player, "your bags are full. Free a slot and try again; nothing was used.")
    else
        say(player, "the stones could not be combined; you keep them.")
    end
    return false
end

-- Menus ----------------------------------------------------------------------------------------

local function send(player)
    player:GossipSendMenu(NPC_TEXT, player, MENU_ID)
end

local function show_confirm(player, p)
    local r = B.RECIPES[p.entry]
    local W = skills()
    player:GossipClearMenu()
    player:GossipMenuAddItem(6, string.format("Confirm: %d %s become %s", r.cost, r.name,
        p.skill and "the " .. W.SKILLS[p.skill].name .. " Skill Stone" or r.gives), S_CONFIRM, 0)
    if p.skill then
        player:GossipMenuAddItem(0, "Back", S_PAGE, p.page or 0)
    end
    player:GossipMenuAddItem(0, "Cancel", S_CANCEL, 0)
    send(player)
end

-- The named skills the main-hand weapon can carry, or all of them (`p.all`, or no weapon).
local function show_skills(player, p, page)
    local W = skills()
    local weapon = not p.all and player:GetItemByPos(255, SLOT_MAIN) or nil
    local group = weapon and type(rw_weapon_group) == "function" and rw_weapon_group(weapon) or nil
    local list = B.named_skills(group)
    local pages = math.max(1, math.ceil(#list / PAGE))
    p.page = math.max(0, math.min(math.floor(tonumber(page) or 0), pages - 1))
    player:GossipClearMenu()
    for i = p.page * PAGE + 1, math.min(#list, (p.page + 1) * PAGE) do
        local s = W.SKILLS[list[i]]
        player:GossipMenuAddItem(3, s.name .. ": " .. s.desc, S_SKILL, list[i])
    end
    if pages > 1 then
        local next_page = (p.page + 1) % pages
        player:GossipMenuAddItem(0, string.format("%s skills (%d/%d)", next_page == 0 and "First" or "More",
            next_page + 1, pages), S_PAGE, next_page)
    end
    if group then
        player:GossipMenuAddItem(0, "Show every named skill", S_ALL, 0)
    end
    player:GossipMenuAddItem(0, "Cancel", S_CANCEL, 0)
    send(player)
end

-- Opens the recipe of `entry`: the skill list or the confirm. With too few stones it only says so.
function B.open(player, entry)
    local r = B.RECIPES[entry]
    PENDING[player:GetGUIDLow()] = nil
    if not r then
        player:GossipComplete()
        return
    end
    local have = B.count(player, entry)
    if have < r.cost then
        say(player, string.format("you need %d %s in your bags and have %d.", r.cost, r.name, have))
        player:GossipComplete()
        return
    end
    if r.choose and not skills() then
        say(player, "weapon skills are not loaded; nothing was used.")
        player:GossipComplete()
        return
    end
    local p = { entry = entry }
    PENDING[player:GetGUIDLow()] = p
    if r.choose then
        show_skills(player, p, 0)
    else
        show_confirm(player, p)
    end
end

-- The Memory Stone's use: unlock a spell slot (below the most), or combine.
function B.memory_menu(player)
    local C = RUSTWRATH_CATALYSTS
    local have, most = C.slots(player).count, C.K.MAX_SLOTS
    PENDING[player:GetGUIDLow()] = nil
    player:GossipClearMenu()
    if have < most then
        player:GossipMenuAddItem(6, string.format("Unlock a spell slot (you have %d of %d; uses one stone)", have,
            most), S_UNLOCK, 0)
    end
    player:GossipMenuAddItem(3, B.label(player, MEMORY), S_OPEN, MEMORY)
    player:GossipMenuAddItem(0, "Close", S_CANCEL, 0)
    send(player)
end

function B.select(player, sender, intid)
    local low = player:GetGUIDLow()
    if sender == S_OPEN then
        B.open(player, intid)
        return
    elseif sender == S_UNLOCK then
        player:GossipComplete()
        RUSTWRATH_CATALYSTS.use_stone(player)
        return
    end
    local p = PENDING[low]
    if sender == S_CANCEL or not p then
        PENDING[low] = nil
        player:GossipComplete()
        return
    end
    local choose = B.RECIPES[p.entry].choose
    if sender == S_PAGE and choose then
        p.skill = nil
        show_skills(player, p, intid)
    elseif sender == S_ALL and choose then
        p.skill, p.all = nil, true
        show_skills(player, p, 0)
    elseif sender == S_SKILL and choose and is_named(intid) then
        p.skill = intid
        show_confirm(player, p)
    elseif sender == S_CONFIRM and (p.skill or not choose) then
        PENDING[low] = nil
        player:GossipComplete()
        B.combine(player, p.entry, p.skill)
    else
        PENDING[low] = nil
        player:GossipComplete()
    end
end

RUSTWRATH_STONE_COMBINE = B

-- Start ----------------------------------------------------------------------------------------

local function guarded(name, fn)
    return function(...)
        local ok, err = pcall(fn, ...)
        if not ok then
            log(name .. " failed: " .. tostring(err))
        end
        return nil
    end
end

RegisterPlayerGossipEvent(MENU_ID, EV_GOSSIP_SELECT, guarded("menu", function(_, player, _, sender, intid)
    B.select(player, sender, intid)
end))
RegisterPlayerEvent(EV_LOGOUT, function(_, player) PENDING[player:GetGUIDLow()] = nil end)

-- The item texts, once the stones' own scripts have made the items (a second after load).
CreateLuaEvent(guarded("texts", function()
    for entry, text in pairs(TEXTS) do
        local q = WorldDBQuery("SELECT `description` FROM `item_template` WHERE `entry` = " .. entry)
        if q and q:GetString(0) ~= text then
            WorldDBQuery(string.format("UPDATE `item_template` SET `description` = '%s' WHERE `entry` = %d", text,
                entry))
            local ok, why = rw_native_apply("item_template", entry)
            if not ok then
                log("item " .. entry .. " text not applied: " .. tostring(why))
            end
        end
    end
    log("ready")
end), 2000, 1)
