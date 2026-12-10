--[[
RustWrath crafting: the Work Panel's server side (docs/architecture/crafting-synthesis.md, ticket
C01; cooking from docs/architecture/fishing-and-cooking.md, ticket K01; leatherworking from
docs/architecture/skinning-and-leatherworking.md, ticket LW01). ALE (Eluna) Lua 5.2, live: no core
rebuild, no restart. The Anvil ('/forge', the server's '.forge') for Blacksmithing, the Sewing
Table ('/sew', '.sew') for Tailoring, the Cooking Fire ('/cook', '.cook') for Cooking and the
Tanning Rack ('/leather', '.leather') for Leatherworking; the rules themselves live in
'rustwrath_craft_core.lua' (global 'RustWrathCraftCore'), which must be in the same 'lua_scripts'
folder (its name sorts first, so it loads first; nothing here touches it until a player uses the
window, so a missing core is reported instead of breaking the load).

Each craft only brings its words: one name, one line of text and one stock icon for each of the
core's sixteen shared action ids, the station, the chat text. The icon rides on the action line
(OPT), so the client keeps no per-craft table (it falls back to its own when the field is empty).
A recipe has a level, a difficulty, a maximum quality, a durability and its ingredients; the work
is a piece in progress (progress/quality/durability/focus/condition/rhythm/buffs, see the core) and
the grade (Plain, Fine or Masterwork) is rolled at the end from the quality, exactly as the core
says. A Fine or Masterwork piece of equipment carries the quality enchants in item enchantment
slots 7+ (see "Crafted quality" below).

A cooking dish has no stats to enchant, so its grades are separate item entries instead (see
"Graded food" below): Plain gives the stock dish, Fine and Masterwork give "Fine <dish>" and
"Masterwork <dish>" (862500+), and eating a graded dish makes the Well Fed it leads to 25% / 50%
stronger (see "Well Fed"). The same rule covers any stackable LW01 makes: Light Leather's Fine
and Masterwork grades give Fine Light Leather 863000 (SK01's row; the Masterwork two). Fine
materials (F01's Fine fish, SK01's Fine Light Leather, 862000+/863000) raise the start quality and
are used up before plain ones.

A piece can also be started as Practice: the same panel with the same rules, but nothing is used
up, nothing is given, no skill is gained and no DB row is written; the end says what the piece
would have been.

Window protocol: addon whispers to oneself, prefix RWFORGE, TAB-separated. Every line stays under
255 bytes (the send falls back to a whisper even when player:SendRW exists until the client's
HELLO switches the RustWrath channel on, and whispers are capped); long free text is shortened.
Client to server:
  HELLO | OPEN [<craft>]           -> RECIPE/META/TIP/HINT for the craft's recipes (or all), then
                                      STATE + OPT*16 + OPT_END (the open piece) or IDLE
  START <recipe> [<entry:fine,...>]-> RESULT, then STATE + OPT + OPT_END
  PRACTICE <recipe>                -> RESULT, then STATE + OPT + OPT_END (nothing used or given)
  ACT <session> <turn> <action> [<press 0-100>]
                                   -> LOG, STATE + OPT + OPT_END, and DONE when it ends the piece
  QUIT <session>                   -> DONE (failed)
Server to client:
  SHOW <craft>
  RECIPE <id> <craft> <name> <skill> <level> <difficulty> <max_quality> <durability> <makes>
         <entry:count:have,...> <tier:mult,...> <entry:plain:fine,...>
                                  (have counts plain + Fine; the last field is the split: what of
                                  each material is held plain and what is its Fine entry)
  META <id> <can start 0/1> <reason> <can practice 0/1> <reason> <skill name>
  TIP <id> <craft title> <extra:entry:count,...>
  HINT <id> <hint>
  IDLE
  STATE <session> <turn> <recipe id> <practice 0/1> <Core.encode(state): step, progress, difficulty,
        quality, max_quality, durability, max_durability, focus, max_focus, condition (steady,
        bright, brilliant, dim), rhythm, buffs as momentum,inspiration,steady_hands,spare,set_shape,
        fine chance %, masterwork chance %, base progress, base quality>
  OPT <action id> <name> <usable 0/1> <reason> <focus> <wear> <progress +> <quality +> <chance %>
      <eff_p %> <eff_q %> <risky 0/1> <end on a hit> <end on a miss> <text> <icon>
                                  (end: "", "done" or "fail"; one line per action, sixteen; icon
                                  is the craft's stock texture path, "" when it names none)
  OPT_END
  LOG <text>
  DONE <session> <ok 0/1> <grade or ""> <text>
  RESULT <ok 0/1> <text>

Settles once: a piece is settled by 'settle' only, which marks it settled in memory (kept for the
server's life, across logouts) and writes the end to the DB before any item is given. A repeated
or stale ACT carries a turn number that no longer matches and only gets the state again; an ACT or
QUIT for a settled session gets its DONE line again and changes nothing. Ingredients are used up in
the same call that creates the session, which is refused while one is open.
]]

local PREFIX = "RWFORGE"

local EV = {
    ADDON_ON_MESSAGE = 30, PLAYER_ON_LOGIN = 3, PLAYER_ON_LOGOUT = 4, PLAYER_ON_COMMAND = 42,
    CHAT_MSG_WHISPER = 7, GAMEOBJECT_TYPE_SPELL_FOCUS = 8, MAIL_STATIONERY_DEFAULT = 41,
    -- Server batch 1 (S01-03): Aura:GetEffect / AuraEffect:SetAmount, and Unit:GetAuras.
    PLAYER_ON_AURA_APPLY = 64, PLAYER_ON_AURA_REMOVE = 67,
    ITEM_ON_USE = 2, -- ITEM_EVENT_ON_USE: (event, player, item, target)
}

-- Tunables ---------------------------------------------------------------------------------------

local K = {
    STATION_RANGE = 6,
    -- How long after a graded dish is used its Well Fed may land (the food aura triggers it after
    -- 10 s of eating; a meal broken by moving never lands, so the wait ends).
    WELL_FED_WINDOW = 60,
    -- A dish is instant: its eating aura lands in the same server tick as the use. The use hook
    -- runs before the cast's own checks (SpellHandler.cpp:197), so a use whose cast then fails
    -- (mounted, say) sets a boost no meal follows; with no eating aura this soon the boost is
    -- dropped, and a plain meal of the same food eaten later is never boosted by it.
    EAT_MS = 1000,
}

-- The server clock in ms and the wrap-safe time since (ALE GetCurrTime / GetTimeDiff).
local function now_ms()
    if type(GetCurrTime) == "function" then
        return GetCurrTime()
    end
    return os.time() * 1000
end

local function ms_since(at)
    if type(GetTimeDiff) == "function" then
        return GetTimeDiff(at)
    end
    return now_ms() - at
end

-- The crafts. A craft gives each core action id (rustwrath_craft_core.lua ACTIONS, sixteen ids
-- shared by every craft) its own name and one line of text; the numbers are the core's.
local CRAFTS = {
    smith = {
        id = "smith", title = "The Anvil", tag = "|cffe08a3c[Anvil]|r ", mail_from = "The Anvil",
        command = "forge", skill_id = 164, skill_name = "Blacksmithing",
        focus = 1, -- an anvil (SpellFocusObject.dbc)
        station_text = "Stand at an anvil.", act_station_text = "Stand at an anvil to work the piece.",
        start_text = "The metal is on the anvil.",
        busy_text = "Finish the piece on the anvil first.",
        fail_text = "The piece cracked. The metal is lost.",
        quit_text = "You walked away from the piece. The metal is lost.",
        hint = "Fill progress before durability runs out, or the piece is lost. Quality decides Fine and Masterwork.",
        actions = {
            { id = "hammer", name = "Hammer Blow", text = "A plain, sure blow that moves the metal.",
              icon = "Interface\\Icons\\Spell_Holy_FistOfJustice" },
            { id = "heavy", name = "Heavy Blow", text = "Hits hard: much more progress, but it can glance off.",
              icon = "Interface\\Icons\\Spell_Nature_EarthQuake" },
            { id = "measured", name = "Measured Blow", text = "A weighted blow that moves more metal for a little focus.",
              icon = "Interface\\Icons\\Spell_Holy_BorrowedTime" },
            { id = "polish", name = "Polish", text = "Works the surface toward a finer finish.",
              icon = "Interface\\Icons\\Spell_Holy_HolyBolt" },
            { id = "fine_polish", name = "Fine Polish", text = "A longer, finer polish. Cheaper right after a Polish.",
              icon = "Interface\\Icons\\Spell_Holy_BorrowedTime" },
            { id = "risky_polish", name = "Risky Polish", text = "A fast, showy polish that can drag a flaw across the face.",
              icon = "Interface\\Icons\\Spell_Fire_Fire" },
            { id = "careful_polish", name = "Careful Polish", text = "Slow, exact work: gentler on the metal, harder on focus.",
              icon = "Interface\\Icons\\Spell_Frost_FrostBolt02" },
            { id = "masterstroke", name = "Masterstroke", text = "Spends your rhythm for one perfect pass.",
              icon = "Interface\\Icons\\Spell_Holy_Heal" },
            { id = "momentum", name = "Momentum", text = "Four steps of heavier blows: more progress each.",
              icon = "Interface\\Icons\\Ability_Rogue_Sprint" },
            { id = "inspiration", name = "Inspiration", text = "Four steps where every pass counts for more quality.",
              icon = "Interface\\Icons\\Spell_Holy_ArcaneIntellect" },
            { id = "steady_hands", name = "Steady Hands", text = "The next quality action counts double.",
              icon = "Interface\\Icons\\Spell_Nature_Rejuvenation" },
            { id = "set_shape", name = "Set the Shape", text = "Lays the last inch so a finishing blow lands it.",
              icon = "Interface\\Icons\\Spell_Nature_EarthBind" },
            { id = "temper", name = "Temper", text = "Reheats and works out small cracks: restores durability.",
              icon = "Interface\\Icons\\Spell_Fire_Fire" },
            { id = "spare", name = "Spare the Metal", text = "Four steps where the metal wears half as fast.",
              icon = "Interface\\Icons\\Spell_Nature_Thorns" },
            { id = "second_wind", name = "Second Wind", text = "Bright or brilliant work steadies you: restores focus.",
              icon = "Interface\\Icons\\Spell_Nature_Regeneration" },
            { id = "watch", name = "Watch", text = "Do nothing: study the work and let a new condition come.",
              icon = "Interface\\Icons\\Spell_Holy_PrayerOfHealing" },
        },
    },
    tailor = {
        id = "tailor", title = "The Sewing Table", tag = "|cffc8a2e8[Sewing]|r ", mail_from = "The Sewing Table",
        command = "sew", skill_id = 197, skill_name = "Tailoring",
        focus = nil, -- sewing needs no station
        station_text = "",
        act_station_text = "",
        start_text = "The linen is pinned out.",
        busy_text = "Finish the piece you are sewing first.",
        fail_text = "The cloth tore. The linen is lost.",
        quit_text = "You set the work aside. The linen is lost.",
        hint = "Close the seam before the cloth wears through, or it tears. Quality decides Fine and Masterwork.",
        actions = {
            { id = "hammer", name = "Running Stitch", text = "Quick, even stitches along the seam.",
              icon = "Interface\\Icons\\Trade_Tailoring" },
            { id = "heavy", name = "Long Stitch", text = "Covers twice the seam and strains the cloth twice as hard. It can pucker.",
              icon = "Interface\\Icons\\INV_Misc_Thread_01" },
            { id = "measured", name = "Backstitch", text = "A locked, careful run: more seam for a little patience.",
              icon = "Interface\\Icons\\INV_Misc_ClothScrap_01" },
            { id = "polish", name = "Press", text = "A warm iron flattens the work and squares the edges.",
              icon = "Interface\\Icons\\INV_Misc_ClothScrap_05" },
            { id = "fine_polish", name = "Fine Needlework", text = "Tiny hidden stitches for a tailored fit. Cheaper right after a Press.",
              icon = "Interface\\Icons\\INV_Misc_ClothScrap_03" },
            { id = "risky_polish", name = "Hasty Hem", text = "Fast, showy stitching that can pull the whole seam crooked.",
              icon = "Interface\\Icons\\INV_Misc_ClothScrap_04" },
            { id = "careful_polish", name = "Tailored Seam", text = "Slow, exact stitching that barely strains the cloth.",
              icon = "Interface\\Icons\\INV_Misc_ClothScrap_02" },
            { id = "masterstroke", name = "Finishing Touch", text = "Spends your rhythm for one perfect flourish.",
              icon = "Interface\\Icons\\INV_Shirt_03" },
            { id = "momentum", name = "Steady Pace", text = "Four steps of quicker work: more seam each stitch.",
              icon = "Interface\\Icons\\INV_Boots_Cloth_01" },
            { id = "inspiration", name = "Pattern Sense", text = "Four steps where every stitch counts for more fit.",
              icon = "Interface\\Icons\\INV_Pants_Cloth_02" },
            { id = "steady_hands", name = "Sure Hands", text = "The next stitch counts double for fit.",
              icon = "Interface\\Icons\\INV_Gauntlets_04" },
            { id = "set_shape", name = "Set the Cut", text = "Lays out the last inch so a finishing stitch lands it.",
              icon = "Interface\\Icons\\INV_Chest_Cloth_01" },
            { id = "temper", name = "Mend and Patch", text = "Closes small tears: restores cloth.",
              icon = "Interface\\Icons\\INV_Misc_Bandage_01" },
            { id = "spare", name = "Spare the Cloth", text = "Four steps where the cloth wears half as fast.",
              icon = "Interface\\Icons\\INV_Misc_WartornScrap_Cloth" },
            { id = "second_wind", name = "Catch Your Breath", text = "Bright or brilliant work steadies you: restores patience.",
              icon = "Interface\\Icons\\Spell_Nature_Rejuvenation" },
            { id = "watch", name = "Wait and See", text = "Do nothing: let the work settle and a new condition come.",
              icon = "Interface\\Icons\\Spell_Holy_PrayerOfHealing" },
        },
    },
    cook = {
        id = "cook", title = "The Cooking Fire", tag = "|cffff8c40[Cooking]|r ", mail_from = "The Cooking Fire",
        command = "cook", skill_id = 185, skill_name = "Cooking",
        focus = 4, -- a cooking fire (SpellFocusObject.dbc; see "The station" below)
        station_text = "Stand at a cooking fire.",
        act_station_text = "Stand at a cooking fire to cook the dish.",
        start_text = "The pan is on the fire.",
        busy_text = "Finish the dish on the fire first.",
        fail_text = "The dish burned. The food is lost.",
        quit_text = "You took the pan off the fire. The food is lost.",
        hint = "Cook it through before the dish burns, or it is lost. Quality decides Fine and Masterwork, which are graded dishes.",
        actions = {
            { id = "hammer", name = "Sear", text = "A hot, quick sear that moves the dish along.",
              icon = "Interface\\Icons\\Spell_Fire_Fire" },
            { id = "heavy", name = "Flash Fry", text = "Very fast cooking: far more progress, but it can catch and burn.",
              icon = "Interface\\Icons\\Spell_Fire_FlameBolt" },
            { id = "measured", name = "Simmer", text = "A steady simmer that moves the dish more for a little focus.",
              icon = "Interface\\Icons\\INV_Misc_Cauldron_Fire" },
            { id = "polish", name = "Season", text = "Tastes and adjusts the dish toward a finer finish.",
              icon = "Interface\\Icons\\INV_Holiday_TOW_SpiceBowl" },
            { id = "fine_polish", name = "Fine Seasoning", text = "A careful, layered seasoning. Cheaper right after a Season.",
              icon = "Interface\\Icons\\INV_Misc_Bowl_01" },
            { id = "risky_polish", name = "Flambé", text = "A showy flare of heat that can scorch the whole pan.",
              icon = "Interface\\Icons\\Spell_Fire_FlameShock" },
            { id = "careful_polish", name = "Baste", text = "Slow, even basting: gentler on the dish, harder on focus.",
              icon = "Interface\\Icons\\INV_Misc_Food_01" },
            { id = "masterstroke", name = "Chef's Touch", text = "Spends your rhythm for one perfect adjustment.",
              icon = "Interface\\Icons\\INV_Misc_Food_123_Roast" },
            { id = "momentum", name = "Stoke the Fire", text = "Four steps of a hotter fire: more progress each.",
              icon = "Interface\\Icons\\Spell_Fire_Fireball02" },
            { id = "inspiration", name = "Taste and Adjust", text = "Four steps where every taste counts for more quality.",
              icon = "Interface\\Icons\\INV_Misc_Food_02" },
            { id = "steady_hands", name = "Steady Hand", text = "The next seasoning counts double.",
              icon = "Interface\\Icons\\INV_Misc_Food_66" },
            { id = "set_shape", name = "Plate It", text = "Sets the last garnish so a finishing touch lands it.",
              icon = "Interface\\Icons\\INV_Misc_Food_117_HeartySoup" },
            { id = "temper", name = "Cool the Pan", text = "Lifts the pan from the heat and works out small burns: restores durability.",
              icon = "Interface\\Icons\\INV_Drink_05" },
            { id = "spare", name = "Low Heat", text = "Four steps where the dish wears half as fast.",
              icon = "Interface\\Icons\\INV_Misc_Cauldron_Frost" },
            { id = "second_wind", name = "Catch Your Breath", text = "Bright or brilliant work steadies you: restores focus.",
              icon = "Interface\\Icons\\Spell_Holy_Renew" },
            { id = "watch", name = "Let It Rest", text = "Do nothing: let the dish settle and a new condition come.",
              icon = "Interface\\Icons\\INV_Misc_PocketWatch_02" },
        },
    },
    -- Leatherworking (LW01, docs/architecture/skinning-and-leatherworking.md): the Tanning Rack.
    -- Stock Leatherworking needs no station (like Sewing), so this craft has no focus and starts
    -- anywhere. Its Fine material is Fine Light Leather 863000 (SK01's row), the Fine grade of its
    -- own Light Leather.
    leather = {
        id = "leather", title = "The Tanning Rack", tag = "|cffc88a4a[Leather]|r ", mail_from = "The Tanning Rack",
        command = "leather", skill_id = 165, skill_name = "Leatherworking",
        focus = nil, -- leatherworking needs no station
        station_text = "",
        act_station_text = "",
        start_text = "The hide is on the rack.",
        busy_text = "Finish the piece on the rack first.",
        fail_text = "The leather split. The hide is lost.",
        quit_text = "You left the hide on the rack. The hide is lost.",
        hint = "Close the stitching before the leather splits, or it is lost. Quality decides Fine and Masterwork, which are graded leather.",
        actions = {
            { id = "hammer", name = "Stitch", text = "A plain, sure stitch that works the hide.",
              icon = "Interface\\Icons\\Trade_LeatherWorking" },
            { id = "heavy", name = "Heavy Stitch", text = "Bites through twice the leather at once, but it can tear out.",
              icon = "Interface\\Icons\\INV_Misc_LeatherScrap_01" },
            { id = "measured", name = "Saddle Stitch", text = "A long, doubled stitch that moves more of the hide for a little focus.",
              icon = "Interface\\Icons\\INV_Misc_LeatherScrap_02" },
            { id = "polish", name = "Burnish", text = "Smooths and works the surface toward a finer finish.",
              icon = "Interface\\Icons\\INV_Misc_LeatherScrap_03" },
            { id = "fine_polish", name = "Fine Burnish", text = "A slow, glowing rub. Cheaper right after a Burnish.",
              icon = "Interface\\Icons\\INV_Misc_LeatherScrap_04" },
            { id = "risky_polish", name = "Quick Tool", text = "A fast pass of the tool that can score right across the piece.",
              icon = "Interface\\Icons\\INV_Weapon_ShortBlade_01" },
            { id = "careful_polish", name = "Careful Tooling", text = "Slow, exact tooling: gentler on the hide, harder on focus.",
              icon = "Interface\\Icons\\INV_Misc_LeatherScrap_05" },
            { id = "masterstroke", name = "Master's Mark", text = "Spends your rhythm for one perfect stamp.",
              icon = "Interface\\Icons\\INV_Misc_Pelt_Bear_01" },
            { id = "momentum", name = "Work the Hide", text = "Four steps of working the leather: more progress each.",
              icon = "Interface\\Icons\\INV_Misc_Pelt_01" },
            { id = "inspiration", name = "Eye for Grain", text = "Four steps where you read the grain and every pass counts for more.",
              icon = "Interface\\Icons\\INV_Misc_Eye_01" },
            { id = "steady_hands", name = "Firm Grip", text = "The next finishing pass counts double.",
              icon = "Interface\\Icons\\INV_Gauntlets_05" },
            { id = "set_shape", name = "Cut to Pattern", text = "Cuts the last piece to the pattern so a finishing pass lands it.",
              icon = "Interface\\Icons\\INV_Weapon_ShortBlade_04" },
            { id = "temper", name = "Oil the Leather", text = "Works oil into small cracks: restores durability.",
              icon = "Interface\\Icons\\INV_Potion_01" },
            { id = "spare", name = "Spare the Hide", text = "Four steps where the leather wears half as fast.",
              icon = "Interface\\Icons\\INV_Misc_Pelt_Bear_Ruin_01" },
            { id = "second_wind", name = "Catch Your Breath", text = "Bright or brilliant work steadies you: restores focus.",
              icon = "Interface\\Icons\\Spell_Nature_Regeneration" },
            { id = "watch", name = "Let It Rest", text = "Do nothing: let the leather settle and a new condition come.",
              icon = "Interface\\Icons\\INV_Misc_PocketWatch_01" },
        },
    },
}
local CRAFT_ORDER = { "smith", "tailor", "cook", "leather" }
for _, c in pairs(CRAFTS) do
    c.action = {}
    for _, a in ipairs(c.actions) do
        c.action[a.id] = a
    end
end

-- Fine materials (docs/architecture/fishing-and-cooking.md, the table both scripts share): the
-- base item -> its Fine entry. F01 writes the fish rows (862000-862499) and SK01 the leather ones
-- (863000-863004); FINE_ENTRY only names them, so a Fine entry that does not exist yet simply
-- counts as zero (the plain item is used).
-- 862000 + n, in the design's order: 0 Raw Brilliant Smallfish, 1 Raw Longjaw Mud Snapper,
-- 2 Raw Bristle Whisker Catfish, 3+ more as recipes need them. The leather block is the same table
-- from skinning-and-leatherworking.md: Light Leather 2318 -> 863000 (Fine Light Leather), which is
-- also the Fine material the two leather pieces take.
local FINE_ENTRY = {
    [6291] = 862000, -- Raw Brilliant Smallfish -> Fine Raw Brilliant Smallfish
    [6289] = 862001, -- Raw Longjaw Mud Snapper -> Fine Raw Longjaw Mud Snapper
    [6308] = 862002, -- Raw Bristle Whisker Catfish -> Fine Raw Bristle Whisker Catfish
    [2318] = 863000, -- Light Leather -> Fine Light Leather (SK01)
}

-- The recipes. 'needs': { entry, count }; a base entry in FINE_ENTRY also accepts its Fine entry,
-- which is used up first and starts the piece with quality (the core's 'start_quality'). 'makes':
-- the one item a finished piece is. 'tiers': the grades by name (the core's 'grade' picks one at
-- the end): 'mult' what the grade multiplies the item's stats and armor by (its quality enchants,
-- see "Crafted quality" below); 'entry' the item a grade makes instead of 'makes' (graded food,
-- see "Graded food" below); 'food_mult' how much stronger the Well Fed it leads to is; 'extra'
-- items given beside the piece. The equipment numbers start at the ticket's (level 30, 120, 240,
-- 80) and are tuned live from here.
local RECIPES = {
    girdle = {
        id = "girdle", craft = "smith", name = "Riveted Copper Girdle", skill = 30,
        level = 30, difficulty = 120, max_quality = 240, durability = 80,
        needs = { { 2840, 4 }, { 2835, 1 }, { 2589, 1 } }, -- Copper Bar, Rough Stone, Linen Cloth
        makes = 2851, -- Copper Chain Belt
        tiers = {
            { name = "Plain" },
            { name = "Fine", mult = 1.25 },
            -- A masterwork wastes less metal: two Copper Bars come back.
            { name = "Masterwork", mult = 1.5, extra = { { 2840, 2 } } },
        },
    },
    vest = {
        id = "vest", craft = "tailor", name = "Hemmed Linen Vest", skill = 30,
        level = 30, difficulty = 120, max_quality = 240, durability = 80,
        needs = { { 2996, 3 }, { 2320, 1 } }, -- Bolt of Linen Cloth, Coarse Thread
        makes = 2568, -- Brown Linen Vest
        tiers = {
            { name = "Plain" },
            { name = "Fine", mult = 1.25 },
            { name = "Masterwork", mult = 1.5 },
        },
    },
    -- Cooking (K01). Stock counts from Spell.dbc 12340 (Reagent_1/ReagentCount_1: one fish or one
    -- cut of meat). The girdle and vest are skill 30 at 120 difficulty, 240 quality and 80
    -- durability; a dish is deliberately a short craft at its skill: two to three progress actions
    -- (40 at Cooking 1, 90 at Cooking 50) and quality twice the difficulty, which is three or four
    -- Seasoning actions. 'skill' is the stock recipe's learn rank (Longjaw Mud Snapper's recipe
    -- item asks Cooking 50; the other two are rank 1).
    brilliant = {
        id = "brilliant", craft = "cook", name = "Brilliant Smallfish", skill = 1,
        level = 1, difficulty = 40, max_quality = 80, durability = 50,
        needs = { { 6291, 1 } }, -- Raw Brilliant Smallfish
        makes = 6290, -- Brilliant Smallfish
        tiers = {
            { name = "Plain" },
            { name = "Fine", entry = 862500, food_mult = 1.25 },
            -- A Masterwork is two servings: the dish and one more of it.
            { name = "Masterwork", entry = 862520, food_mult = 1.5, extra = { { 862520, 1 } } },
        },
    },
    longjaw = {
        id = "longjaw", craft = "cook", name = "Longjaw Mud Snapper", skill = 50,
        level = 50, difficulty = 90, max_quality = 180, durability = 70,
        needs = { { 6289, 1 } }, -- Raw Longjaw Mud Snapper
        makes = 4592, -- Longjaw Mud Snapper
        tiers = {
            { name = "Plain" },
            { name = "Fine", entry = 862501, food_mult = 1.25 },
            { name = "Masterwork", entry = 862521, food_mult = 1.5, extra = { { 862521, 1 } } },
        },
    },
    -- The meat dish, so a character who does not fish can cook: wolves in the early zones drop
    -- Stringy Wolf Meat. Spiced Wolf Meat (stock Cooking 10, its use spell 5004 leads to Well Fed
    -- 19705) rather than Charred Wolf Meat (433, no Well Fed), so one early dish shows the Well Fed
    -- boost; the two fish dishes (433, 434) only restore.
    wolfmeat = {
        id = "wolfmeat", craft = "cook", name = "Spiced Wolf Meat", skill = 10,
        level = 10, difficulty = 50, max_quality = 100, durability = 50,
        needs = { { 2672, 1 }, { 2678, 1 } }, -- Stringy Wolf Meat, Mild Spices
        makes = 2680, -- Spiced Wolf Meat
        tiers = {
            { name = "Plain" },
            { name = "Fine", entry = 862502, food_mult = 1.25 },
            { name = "Masterwork", entry = 862522, food_mult = 1.5, extra = { { 862522, 1 } } },
        },
    },
    -- Leatherworking (LW01). Stock counts from Spell.dbc 12340 (Reagent_1/ReagentCount_1) and the
    -- learn rank from SkillLineAbility.dbc's MinSkillLineRank (skill line 165) of the stock recipe
    -- spells, read through the repo's MPQ reader (see the handoff note for the rows):
    --   2881 Light Leather            <- Ruined Leather Scraps 2934 x3, makes 2318, rank 1
    --   2149 Handstitched Leather Boots<- Light Leather 2318 x2 + Coarse Thread 2320 x1, makes 2302, rank 1
    --   3756 Embossed Leather Gloves  <- Light Leather 2318 x3 + Coarse Thread 2320 x2, makes 4239, rank 1
    -- The three are short crafts at low skill, as the cooking dishes are: at Leatherworking 1 the
    -- core gives base progress 20 and base quality 16. Light Leather is a stackable, so its grades
    -- are separate entries (the graded-stackables rule): Plain gives 2318, Fine and Masterwork give
    -- Fine Light Leather 863000 (SK01's row) and a Masterwork gives two of them. The two pieces of
    -- gear keep their grade in the slot-7 quality enchant like the vest, and take Fine Light Leather
    -- (863000) as their Fine material.
    light = {
        id = "light", craft = "leather", name = "Light Leather", skill = 1,
        level = 1, difficulty = 40, max_quality = 80, durability = 50,
        needs = { { 2934, 3 } }, -- Ruined Leather Scraps
        makes = 2318, -- Light Leather
        tiers = {
            { name = "Plain" },
            { name = "Fine", entry = 863000 },
            -- A Masterwork is two Fine Light Leather, as a Masterwork dish is two servings.
            { name = "Masterwork", entry = 863000, extra = { { 863000, 1 } } },
        },
    },
    boots = {
        id = "boots", craft = "leather", name = "Handstitched Leather Boots", skill = 1,
        level = 1, difficulty = 50, max_quality = 100, durability = 60,
        needs = { { 2318, 2 }, { 2320, 1 } }, -- Light Leather, Coarse Thread
        makes = 2302, -- Handstitched Leather Boots
        tiers = {
            { name = "Plain" },
            { name = "Fine", mult = 1.25 },
            { name = "Masterwork", mult = 1.5 },
        },
    },
    -- Trainer rank 55 (world DB trainer_spell 3756, checked 2026-12-10); sized like Longjaw (Cooking 50).
    gloves = {
        id = "gloves", craft = "leather", name = "Embossed Leather Gloves", skill = 55,
        level = 55, difficulty = 100, max_quality = 200, durability = 70,
        needs = { { 2318, 3 }, { 2320, 2 } }, -- Light Leather, Coarse Thread
        makes = 4239, -- Embossed Leather Gloves
        tiers = {
            { name = "Plain" },
            { name = "Fine", mult = 1.25 },
            { name = "Masterwork", mult = 1.5 },
        },
    },
}
local RECIPE_ORDER = { "girdle", "vest", "brilliant", "longjaw", "wolfmeat", "light", "boots", "gloves" }

local function log(text)
    PrintInfo("[rustwrath_forge] " .. text)
end

local function craft_of(recipe)
    return CRAFTS[recipe.craft]
end

-- The rules are the core's; it is looked up when used so a load-order slip is a clear message.
local function core()
    return RustWrathCraftCore
end

local function tier_of(recipe, grade)
    for _, t in ipairs(recipe.tiers) do
        if t.name == grade then
            return t
        end
    end
    return recipe.tiers[1]
end

-- The piece and the protocol's state ---------------------------------------------------------------

-- A piece is a core state ('Core.new') with the session's extras on it: 'sid', 'turn' (the stale
-- message guard, one per action taken), 'practice', and 'settled'.
local function new_piece(recipe, stats, start_quality, practice)
    local C = core()
    local st = C.new(recipe, stats, start_quality)
    st.recipe = recipe.id
    st.turn = 1
    st.practice = practice and true or false
    return st
end

-- The sixteen actions with this craft's names and lines, as 'Core.options' previewed them.
local function options_of(st)
    local C = core()
    local c = craft_of(RECIPES[st.recipe])
    local list = C.options(st, 0)
    for _, o in ipairs(list) do
        local a = c.action[o.id]
        o.name = a and a.name or o.id
        o.text = a and a.text or ""
    end
    return list
end

local COND_INDEX = { steady = 1, bright = 2, brilliant = 3, dim = 4 }
local COND_NAME = { "steady", "bright", "brilliant", "dim" }

-- The DB's 'state' column: nineteen comma-separated fields, decoded by 'decode'.
local function encode(st)
    local b = st.buffs
    return table.concat({ st.step, st.progress, st.quality, st.difficulty, st.max_quality, st.durability,
        st.max_durability, st.focus, st.max_focus, COND_INDEX[st.condition] or 1, st.rhythm,
        b.momentum or 0, b.inspiration or 0, b.steady_hands or 0, b.spare or 0, b.set_shape or 0,
        st.base_progress, st.base_quality, st.last ~= "" and st.last or "-" }, ",")
end

local function decode(recipe_id, turn, text)
    local recipe = RECIPES[recipe_id]
    if not recipe then
        return nil
    end
    local parts = {}
    for p in (tostring(text) .. ","):gmatch("([^,]*),") do
        parts[#parts + 1] = p
    end
    if #parts ~= 19 then
        return nil
    end
    local n = {}
    for i = 1, 18 do
        n[i] = tonumber(parts[i])
        if not n[i] then
            return nil
        end
    end
    return {
        recipe = recipe_id, turn = turn, step = n[1], progress = n[2], quality = n[3], difficulty = n[4],
        max_quality = n[5], durability = n[6], max_durability = n[7], focus = n[8], max_focus = n[9],
        condition = COND_NAME[n[10]] or "steady", rhythm = n[11],
        buffs = { momentum = n[12], inspiration = n[13], steady_hands = n[14], spare = n[15], set_shape = n[16] },
        base_progress = n[17], base_quality = n[18], last = parts[19] == "-" and "" or parts[19],
        status = "open", practice = false,
    }
end

-- The server side --------------------------------------------------------------------------------

CharDBQuery("CREATE TABLE IF NOT EXISTS `rw_forge_session` ("
    .. "`id` VARCHAR(40) NOT NULL PRIMARY KEY, `guid` INT UNSIGNED NOT NULL,"
    .. " `recipe` VARCHAR(16) NOT NULL, `status` VARCHAR(8) NOT NULL,"
    .. " `turn` SMALLINT UNSIGNED NOT NULL, `state` VARCHAR(255) NOT NULL,"
    .. " `tier` VARCHAR(16) NOT NULL DEFAULT '', `updated` INT UNSIGNED NOT NULL,"
    .. " KEY `guid_status` (`guid`, `status`)"
    .. ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='RustWrath crafting: pieces, one open per character'")
-- Tables made by the timing minigame held six numbers; the Work Panel's state is longer. Widening
-- an already-loaded column is a no-op for the rows and cheap on a table this small.
CharDBQuery("ALTER TABLE `rw_forge_session` MODIFY COLUMN `state` VARCHAR(255) NOT NULL")

local OWED_TEXT = "Your bags are full: the piece waits for you. Make room and open the window again."
local SESSION = {} -- guid -> the open piece (state + sid), loaded from the DB at login
local SETTLED = {} -- sid -> { ok, grade, text }: every piece settled since the script loaded
local SERIAL = 0

local function sql_text(text)
    return (tostring(text):gsub("[^%w%-_,: ]", ""))
end

local function save(st, guid)
    CharDBQuery(string.format(
        "REPLACE INTO `rw_forge_session` (`id`, `guid`, `recipe`, `status`,"
        .. " `turn`, `state`, `tier`, `updated`)"
        .. " VALUES ('%s', %d, '%s', '%s', %d, '%s', '%s', %d)",
        sql_text(st.sid), guid, sql_text(st.recipe), sql_text(st.status), st.turn, encode(st),
        sql_text(st.tier or ""), os.time()))
end

local function load_open(guid)
    local q = CharDBQuery("SELECT `id`, `recipe`, `turn`, `state` FROM"
        .. " `rw_forge_session` WHERE `guid` = " .. guid
        .. " AND `status` = 'open' ORDER BY `updated` DESC LIMIT 1")
    if not q then
        return nil
    end
    local sid = q:GetString(0)
    if SETTLED[sid] then
        return nil
    end
    local st = decode(q:GetString(1), q:GetUInt32(2), q:GetString(3))
    if st then
        st.sid = sid
        return st
    end
    -- An older engine's piece (six numbers) cannot be worked with the Work Panel: close it so it
    -- does not stand in the way of a new one. Its ingredients went at the start, as they do now.
    CharDBQuery(string.format("UPDATE `rw_forge_session` SET `status` = 'failed',"
        .. " `updated` = %d WHERE `id` = '%s'", os.time(), sql_text(sid)))
    log("closed an older-format piece " .. sid)
    return nil
end

-- S02-01: the RustWrath channel when mod-ale has SendRW, the addon whisper otherwise. SendRW
-- itself falls back to the whisper before the client's HELLO, so this only picks the method.
local function panel(player, line)
    if player.SendRW then
        player:SendRW(PREFIX, line)
        return
    end
    player:SendAddonMessage(PREFIX, line, EV.CHAT_MSG_WHISPER, player)
end

local function say(player, c, text)
    player:SendBroadcastMessage(c.tag .. text)
end

local function plain(text, limit)
    return (tostring(text):gsub("|", "/"):gsub("[\t\r\n]", " ")):sub(1, limit or 200)
end

local function result(player, ok, text)
    panel(player, "RESULT\t" .. (ok and 1 or 0) .. "\t" .. plain(text))
end

local function item_name(entry)
    local t = GetItemTemplate(entry)
    return t and t:GetName() or ("item " .. entry)
end

-- Ingredients count from the bags and the Junk Bag and are used up from the Junk Bag first, the
-- same rule as alchemy's 'have'/'use_up' (rustwrath_alchemy.lua). Without the Junk Bag, the bags.
local function have(player, entry)
    local n = player:GetItemCount(entry)
    local J = RustWrathJunkBag
    if type(J) == "table" and type(J.count) == "function" then
        n = n + J.count(player, entry)
    end
    return n
end

local function use_up(player, entry, n)
    local J = RustWrathJunkBag
    if type(J) == "table" and type(J.take) == "function" then
        n = n - J.take(player, entry, n)
    end
    if n > 0 then
        player:RemoveItem(entry, n)
    end
end

-- Gives 'count' of an item; what doesn't fit comes by mail.
local function give(player, c, entry, count)
    local before = player:GetItemCount(entry, true)
    player:AddItem(entry, count)
    local got = player:GetItemCount(entry, true) - before
    if got < count then
        SendMail(c.mail_from, "Your bags were full, so the rest came by mail.", player:GetGUIDLow(), 0,
            EV.MAIL_STATIONERY_DEFAULT, 0, 0, 0, entry, count - got)
    end
end

-- Crafted quality (owner, 2026-12-08) --------------------------------------------------------------
-- A recipe makes one item. A Fine or Masterwork piece carries quality enchants: the first five in
-- the item's PROP_ENCHANTMENT slots 7-11, which crafted items never use for a random property, and
-- any beyond them as item affixes (S01-05: Item:AddAffix, kept with the item and applied like a
-- slot's enchant) when the build has the affix methods. Their effects are the item's own stats and
-- armor times the tier's 'mult', less the item's own (every line at least +1), three lines per
-- enchant, the largest first: slot 7 holds the first three, slot 8 the next three, and so on. The
-- RustWrath client raises the piece's grade from the slot-7 id (crates/benilla-app/src/items.rs
-- 'craft_quality_bump'): the tier's band, 100700-100749 Fine (one grade) and 100750-100799
-- Masterwork (two). Stock clients and the server keep the template's.
--
-- Rows are content-addressed: each wanted enchant (name and effects) reuses the band's row with
-- the same content, or takes the band's next free id. A changed item or multiplier therefore gets
-- new rows live, with no restart, while pieces made before keep their old rows (a loaded enchant
-- is never replaced; the rw_native contract refuses it).
--
-- ALE's Item:SetEnchantment refuses slots past 6, and slot 6 (PRISMATIC) would give the piece a
-- free gem socket, so the ids are written straight into the item's fields while the new item is in
-- the bags: Player::_ApplyItemMods applies every slot's enchant when it is equipped, and the item's
-- first save (the player save in 'settle') stores them with the rest of its enchantments.
--
-- Mail and auction lists carry only enchant slots 0-6 (MAX_INSPECTED_ENCHANTMENT_SLOT), so when a
-- player asks for either list this script sends the grade of each crafted piece in it first
-- (RWROW craft_grade_mail by item guid, craft_grade_auction by auction id).
local QUALITY = {
    FIRST_SLOT = 7, LAST_SLOT = 11,
    FIELD_SLOT_0 = 6 + 0x10, -- ITEM_FIELD_ENCHANTMENT_1_1 (OBJECT_END + 0x10); slot s at + s * 3
    EFFECT_STAT = 5, -- ITEM_ENCHANTMENT_TYPE_STAT, arg ItemModType
    EFFECT_ARMOR = 4, -- ITEM_ENCHANTMENT_TYPE_RESISTANCE, arg 0 (UNIT_MOD_ARMOR)
    LINES_PER_ENCHANT = 3,
    BANDS = { Fine = { 100700, 100749, bump = 1 }, Masterwork = { 100750, 100799, bump = 2 } },
    CMSG_GET_MAIL_LIST = 0x23A, CMSG_AUCTION_LIST_ITEMS = 0x258, CMSG_AUCTION_LIST_OWNER_ITEMS = 0x259,
    CMSG_AUCTION_LIST_BIDDER_ITEMS = 0x264, PACKET_RECEIVE = 5,
}
local QUALITY_IDS = {} -- recipe id -> tier name -> { enchant id per slot from 7 }, once all are live
local STAT_NAMES = { [0] = "Mana", [1] = "Health", [3] = "Agility", [4] = "Strength", [5] = "Intellect",
    [6] = "Spirit", [7] = "Stamina", [12] = "Defense Rating", [13] = "Dodge Rating", [14] = "Parry Rating",
    [15] = "Block Rating", [31] = "Hit Rating", [32] = "Critical Strike Rating", [35] = "Resilience Rating",
    [36] = "Haste Rating", [37] = "Expertise Rating", [38] = "Attack Power", [43] = "Mana per 5 sec.",
    [45] = "Spell Power", [47] = "Spell Penetration", [48] = "Block Value" }

-- The quality enchants for an item 'base' ({ armor = n, stats = { { type, value }, ... } }) at
-- 'tier': a list of { name, lines = { { effect, arg, amount }, ... } }, at most three lines each,
-- one per three lines, with no cap: five go to the free slots and the rest become affixes
-- (give_piece decides which fit where). No server calls: the tests call it directly.
local function quality_effects(base, tier)
    local lines = {}
    local function add(effect, arg, value, label)
        if value and value > 0 then
            local bonus = math.max(1, math.floor(value * (tier.mult - 1) + 0.5))
            lines[#lines + 1] = { effect = effect, arg = arg, amount = bonus, label = label, order = #lines }
        end
    end
    for _, st in ipairs(base.stats or {}) do
        add(QUALITY.EFFECT_STAT, st[1], st[2], STAT_NAMES[st[1]] or ("stat " .. st[1]))
    end
    add(QUALITY.EFFECT_ARMOR, 0, base.armor, "Armor")
    table.sort(lines, function(a, b)
        if a.amount ~= b.amount then
            return a.amount > b.amount
        end
        return a.order < b.order
    end)
    local enchants = {}
    for at = 1, math.max(#lines, 1), QUALITY.LINES_PER_ENCHANT do
        local part, words = {}, {}
        for i = at, math.min(at + QUALITY.LINES_PER_ENCHANT - 1, #lines) do
            part[#part + 1] = lines[i]
            words[#words + 1] = "+" .. lines[i].amount .. " " .. lines[i].label
        end
        local head = #enchants == 0 and tier.name or (tier.name .. ", more")
        enchants[#enchants + 1] = { lines = part,
            name = head .. ": " .. (#words > 0 and table.concat(words, ", ") or "well made") }
    end
    return enchants
end

-- An enchant's identity: its name and effects, as stored.
local function enchant_key(name, lines)
    local parts = { name }
    for i = 1, QUALITY.LINES_PER_ENCHANT do
        local l = lines[i]
        parts[#parts + 1] = l and string.format("%d:%d:%d", l.effect, l.amount, l.arg) or "0:0:0"
    end
    return table.concat(parts, "|")
end

-- The band's rows: key -> id, and the highest id used.
local function band_rows(band)
    local rows, top = {}, band[1] - 1
    local q = WorldDBQuery(string.format("SELECT `ID`, `Name_Lang_enUS`, `Effect_1`,"
        .. " `EffectPointsMin_1`, `EffectArg_1`, `Effect_2`, `EffectPointsMin_2`,"
        .. " `EffectArg_2`, `Effect_3`, `EffectPointsMin_3`, `EffectArg_3`"
        .. " FROM `spellitemenchantment_dbc` WHERE `ID` BETWEEN %d AND %d", band[1], band[2]))
    if q then
        repeat
            local id = q:GetUInt32(0)
            local lines = {}
            for i = 1, QUALITY.LINES_PER_ENCHANT do
                local effect = q:GetUInt32(3 * i - 1)
                if effect ~= 0 then
                    lines[i] = { effect = effect, amount = q:GetUInt32(3 * i), arg = q:GetUInt32(3 * i + 1) }
                end
            end
            rows[enchant_key(q:GetString(1), lines)] = rows[enchant_key(q:GetString(1), lines)] or id
            top = math.max(top, id)
        until not q:NextRow()
    end
    return rows, top
end

local function item_base(entry)
    local cols = { "`armor`" }
    for i = 1, 10 do
        cols[#cols + 1] = "`stat_type" .. i .. "`, `stat_value" .. i .. "`"
    end
    local q = WorldDBQuery("SELECT " .. table.concat(cols, ", ") .. " FROM `item_template`"
        .. " WHERE `entry` = " .. entry)
    if not q then
        return nil
    end
    local base = { armor = q:GetInt32(0), stats = {} }
    for i = 1, 10 do
        local value = q:GetInt32(2 * i)
        if value > 0 then
            base.stats[#base.stats + 1] = { q:GetUInt32(2 * i - 1), value }
        end
    end
    return base
end

-- The id holding enchant 'e' in 'band': the row with the same content, else a new row.
local function enchant_id(band, e)
    local rows, top = band_rows(band)
    local key = enchant_key(e.name, e.lines)
    if rows[key] then
        return rows[key], false
    end
    local id = top + 1
    if id > band[2] then
        return nil, string.format("band %d-%d is full", band[1], band[2])
    end
    local columns, values = { "`ID`" }, { tostring(id) }
    for i, l in ipairs(e.lines) do
        columns[#columns + 1] = string.format("`Effect_%d`, `EffectPointsMin_%d`,"
            .. " `EffectPointsMax_%d`, `EffectArg_%d`", i, i, i, i)
        values[#values + 1] = string.format("%d, %d, %d, %d", l.effect, l.amount, l.amount, l.arg)
    end
    columns[#columns + 1] = "`Name_Lang_enUS`, `Name_Lang_Mask`, `MinLevel`"
    values[#values + 1] = string.format("'%s', 16712190, 0", (e.name:gsub("'", "''")))
    WorldDBQuery(string.format("INSERT INTO `spellitemenchantment_dbc` (%s) VALUES (%s)",
        table.concat(columns, ", "), table.concat(values, ", ")))
    return id, true
end

-- Finds or makes every tier's enchant rows and loads them into the running server through the
-- rw_native bridge (one already loaded counts as live).
local function ensure_quality()
    local made, live, failed = 0, 0, {}
    for _, recipe_id in ipairs(RECIPE_ORDER) do
        local r = RECIPES[recipe_id]
        QUALITY_IDS[recipe_id] = {}
        local base = item_base(r.makes)
        for _, tier in ipairs(r.tiers) do
            local band = QUALITY.BANDS[tier.name]
            if tier.mult and band then
                local ids, ok = {}, base ~= nil
                if not base then
                    failed[#failed + 1] = recipe_id .. " " .. tier.name .. ": no item_template row " .. r.makes
                end
                for _, e in ipairs(base and quality_effects(base, tier) or {}) do
                    local id, new = enchant_id(band, e)
                    if not id then
                        failed[#failed + 1] = recipe_id .. " " .. tier.name .. ": " .. tostring(new)
                        ok = false
                        break
                    end
                    made = made + (new and 1 or 0)
                    local applied, info = nil, "the rw_native bridge is not loaded"
                    if type(rw_native_apply) == "function" then
                        applied, info = rw_native_apply("spellitemenchantment_dbc", id)
                    end
                    if applied or tostring(info):find("already loaded", 1, true) then
                        live = live + 1
                        ids[#ids + 1] = id
                    else
                        failed[#failed + 1] = id .. ": " .. tostring(info)
                        ok = false
                    end
                end
                if ok then
                    QUALITY_IDS[recipe_id][tier.name] = ids
                end
            end
        end
    end
    PrintInfo(string.format("[rustwrath_forge] quality enchants: %d rows made, %d live%s", made, live,
        #failed > 0 and ("; not live: " .. table.concat(failed, "; ")) or ""))
end

-- The item a tier makes: its graded entry when the tier names one and that row is live, else the
-- recipe's own item. A graded row that is not live (the rw_native bridge or the row copy failed, or
-- the owning script has not written it yet) never becomes an undeliverable piece: the plain item is
-- given instead and the log names it. No server calls: the tests call it.
local function tier_entry(r, tier)
    local entry = tier.entry
    if not entry then
        return r.makes
    end
    if GetItemTemplate(entry) then
        return entry
    end
    PrintInfo(string.format("[rustwrath_forge] graded item %d is not live: %s is given instead",
        entry, r.id))
    return r.makes
end

-- Puts the finished piece in the bags: a graded food's own entry when its tier names one, else
-- the recipe's item, with its grade's quality enchants for equipment: the first five in slots 7-11
-- (the grade reads slot 7), any more as affixes when this build has Item:AddAffix, so there is no
-- line cap. False when the bags are full (nothing given; the caller keeps the piece owed). 'entry'
-- is 'tier_entry(r, tier)' when the caller already resolved it (settle does, so the log says it once).
local function give_piece(player, r, tier, entry)
    entry = entry or tier_entry(r, tier)
    local item = player:AddItem(entry, 1)
    if not item then
        return false
    end
    -- S02-02: the grade and maker go into the item's server-side data, where loot rules,
    -- vendors and mail read them without enchant slot 7 (the slot-7 write below stays for
    -- clients without the row). A build without the data store keeps only the slot. Graded food
    -- already carries its grade in its own entry's Quality, so it gets no raise here.
    if type(item.SetData) == "function" then
        local band = QUALITY.BANDS[tier.name]
        if band and tier.mult then
            item:SetData("grade", band.bump)
        end
        item:SetData("maker", player:GetGUIDLow())
    end
    local ids = tier.mult and (QUALITY_IDS[r.id] or {})[tier.name]
    if ids then
        local free = QUALITY.LAST_SLOT - QUALITY.FIRST_SLOT + 1
        local affix = type(item.AddAffix) == "function"
        local kept = 0
        for i, id in ipairs(ids) do
            if i <= free then
                item:SetUInt32Value(QUALITY.FIELD_SLOT_0 + (QUALITY.FIRST_SLOT + i - 1) * 3, id)
                kept = kept + 1
            elseif affix then
                item:AddAffix(id)
                kept = kept + 1
            end
        end
        if kept < #ids then
            PrintInfo(string.format("[rustwrath_forge] %s %s given without its last %d quality"
                .. " enchants: this build has no affix store", tier.name, r.id, #ids - kept))
        end
    elseif tier.mult then
        PrintInfo(string.format("[rustwrath_forge] %s %s given without its quality enchants (not live)",
            tier.name, r.id))
    end
    return true
end

-- Graded food (K01, docs/architecture/fishing-and-cooking.md) -------------------------------------
-- Things that stack keep their grade in the item entry, not in an enchant slot: each dish has a
-- "Fine <dish>" (Uncommon) and a "Masterwork <dish>" (Rare) row in 862500-862999, copied from the
-- stock dish (same use spell, stack size, class, food type) with the name, quality, vendor prices
-- (x1.5 Fine, x2 Masterwork) and a tooltip line changed. Rows are inserted when missing and made
-- live with the rw_native bridge's item_template upsert (H01-03), as rustwrath_charms.lua does.
-- F01 owns the Fine fish rows (862000-862499); these are the food rows.
local FOOD_AURA_PERIODIC_TRIGGER = 23 -- SPELL_AURA_PERIODIC_TRIGGER_SPELL
local DISH = {} -- graded entry -> its recipe tier (food_mult, well_fed)

local ITEM_COLUMNS
local function item_columns()
    if not ITEM_COLUMNS then
        local q = WorldDBQuery("SELECT COLUMN_NAME FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE()"
            .. " AND TABLE_NAME = 'item_template' ORDER BY ORDINAL_POSITION")
        if q then
            ITEM_COLUMNS = {}
            repeat
                ITEM_COLUMNS[#ITEM_COLUMNS + 1] = q:GetString(0)
            until not q:NextRow()
        end
    end
    return ITEM_COLUMNS
end

local function sql_quote(text)
    return "'" .. tostring(text):gsub("\\", "\\\\"):gsub("'", "''") .. "'"
end

-- The tooltip line of a graded dish (item_template.description, shown under the use text). It
-- says what the Well Fed bonus is when the dish leads to one at all.
local function food_description(tier, well_fed)
    local percent = math.floor((tier.food_mult - 1) * 100 + 0.5)
    if well_fed then
        return tier.name .. " cooking: restores " .. percent .. "% more, and its Well Fed is "
            .. percent .. "% stronger."
    end
    return tier.name .. " cooking: restores " .. percent .. "% more."
end

-- The INSERT that copies the stock dish into a graded entry: every column as it is, except the
-- entry, name, quality, both vendor prices and the tooltip line. No server calls: the tests call
-- it directly.
local function food_sql(r, tier)
    local columns = item_columns()
    if not columns or #columns == 0 then
        return nil, "no item_template column list"
    end
    local price = tier.name == "Masterwork" and "2" or "3 / 2"
    local changes = {
        entry = tostring(tier.entry),
        name = sql_quote((tier.name == "Fine" and "Fine " or "Masterwork ") .. item_name(r.makes)),
        Quality = tier.name == "Fine" and "2" or "3",
        BuyPrice = "FLOOR(`BuyPrice` * " .. price .. ")",
        SellPrice = "FLOOR(`SellPrice` * " .. price .. ")",
        description = sql_quote(food_description(tier, tier.well_fed)),
    }
    local list = {}
    for _, column in ipairs(columns) do
        list[#list + 1] = changes[column] or ("`" .. column .. "`")
    end
    return string.format("INSERT INTO `item_template` SELECT %s FROM `item_template` WHERE `entry` = %d",
        table.concat(list, ", "), r.makes)
end

-- The Well Fed spell a stock dish's use spell leads to, or nil. In 3.3.5 the dish's use spell is
-- a "Food" spell (spellid_1 of the item row) that applies an eating aura with a periodic trigger
-- (aura 23, 10 s) which casts the Well Fed spell (Spell.dbc 12340: Food 5004 has effect 2 aura 23
-- with EffectTriggerSpell 19705; 33258 -> 33257 and so on). The item rows themselves are in
-- item_template, so the chain is read there at load instead of being hard-coded per dish.
local function well_fed_of(entry)
    if type(LookupEntry) ~= "function" then
        return nil
    end
    local q = WorldDBQuery("SELECT `spellid_1`, `spellid_2`, `spellid_3`, `spellid_4`, `spellid_5`"
        .. " FROM `item_template` WHERE `entry` = " .. entry)
    if not q then
        return nil
    end
    -- Second value: the dish's own use spell (the eating aura), which every dish has; most early
    -- dishes (Brilliant Smallfish 433, Longjaw Mud Snapper 434) lead to no Well Fed at all.
    local food
    for slot = 0, 4 do
        local spell = q:GetUInt32(slot)
        if spell > 0 and not food then
            food = spell
        end
        local e = spell > 0 and LookupEntry("Spell", spell) or nil
        if e and e.GetEffectApplyAuraName and e.GetEffectTriggerSpell then
            -- ALE's SpellEntry effect getters return a 1-based table of all three effects.
            local auras, triggers = e:GetEffectApplyAuraName(), e:GetEffectTriggerSpell()
            for i = 1, 3 do
                if auras and auras[i] == FOOD_AURA_PERIODIC_TRIGGER then
                    local trigger = triggers and triggers[i] or 0
                    if trigger > 0 then
                        return trigger, spell
                    end
                end
            end
        end
    end
    return nil, food
end

-- Well Fed (K01): eating a graded dish makes the Well Fed aura it leads to stronger. The item's
-- use sets a pending boost (only a graded entry is bound here, so a stock dish never sets one);
-- the next matching aura application is multiplied once (x1.25 Fine, x1.5 Masterwork) through
-- Aura:GetEffect(i) / AuraEffect:SetAmount (server batch 1, S01-03). A boosted aura is not
-- boosted again while it lasts; it becomes eligible again when it fades.
local PENDING = {} -- guid -> { spell, mult, at }
local BOOSTED = {} -- guid -> the spell id of the aura that took the boost
local BOUND = {} -- graded entry -> true, so a reload does not bind twice

local function boosted_amount(amount, mult)
    return math.floor(amount * mult + 0.5)
end

-- The aura an item use waits for; nil when the dish leads to no Well Fed.
-- Every graded dish boosts its eating aura (the use spell's restore per tick); one that leads to a
-- Well Fed also boosts that when it lands.
local function on_dish_used(player, tier)
    if not player or not (tier.food_spell or tier.well_fed) then
        return
    end
    PENDING[player:GetGUIDLow()] = {
        food = tier.food_spell, spell = tier.well_fed, mult = tier.food_mult, at = os.time(),
        used_ms = now_ms(),
    }
end

-- Multiplies an aura's positive effect amounts once; the number of effects changed.
local function boost_aura(aura, mult)
    local effects = 0
    for i = 0, 2 do
        local effect = aura:GetEffect(i)
        if effect and effect.GetAmount and effect.SetAmount then
            local amount = effect:GetAmount()
            if amount and amount > 0 then
                effect:SetAmount(boosted_amount(amount, mult))
                effects = effects + 1
            end
        end
    end
    return effects
end

local function bind_dish(tier)
    if BOUND[tier.entry] or not (tier.food_spell or tier.well_fed) or type(RegisterItemEvent) ~= "function" then
        return
    end
    BOUND[tier.entry] = true
    RegisterItemEvent(tier.entry, EV.ITEM_ON_USE, function(_, player)
        on_dish_used(player, tier)
    end)
end

local function on_aura_apply(_, player, aura)
    if not player or not aura or not aura.GetAuraId or not aura.GetEffect then
        return
    end
    local guid = player:GetGUIDLow()
    local pending = PENDING[guid]
    if not pending then
        return
    end
    if os.time() > pending.at + K.WELL_FED_WINDOW then
        PENDING[guid] = nil -- a meal broken by moving never lands its Well Fed
        return
    end
    local spell = aura:GetAuraId()
    if pending.food and ms_since(pending.used_ms) > K.EAT_MS then
        PENDING[guid] = nil -- the use's cast failed: no meal began, so nothing is boosted
        return
    end
    if pending.food and spell == pending.food then
        -- The eating aura: a fresh one each meal, so every graded meal restores more.
        pending.food = nil
        boost_aura(aura, pending.mult)
        if not pending.spell then
            PENDING[guid] = nil
        end
        return
    end
    if spell ~= pending.spell then
        return
    end
    PENDING[guid] = nil
    if BOOSTED[guid] == spell then
        return -- already this aura's boost: a refresh does not stack it
    end
    local effects = boost_aura(aura, pending.mult)
    if effects > 0 then
        BOOSTED[guid] = spell
        log(string.format("well fed %d boosted x%.2f for %d (%d effects)", spell, pending.mult, guid, effects))
    end
end

local function on_aura_remove(_, player, aura)
    if not player or not aura or not aura.GetAuraId then
        return
    end
    local guid = player:GetGUIDLow()
    if BOOSTED[guid] and aura:GetAuraId() == BOOSTED[guid] then
        BOOSTED[guid] = nil
    end
end

if type(RegisterPlayerEvent) == "function" then
    RegisterPlayerEvent(EV.PLAYER_ON_AURA_APPLY, on_aura_apply)
    RegisterPlayerEvent(EV.PLAYER_ON_AURA_REMOVE, on_aura_remove)
end

-- Finds or makes each graded dish's row and loads it live, then binds its use for the Well Fed
-- boost. A dish whose stock row is missing (its use spell cannot be traced) still gets its row
-- and no boost; nothing here is fatal to the craft.
local function ensure_food()
    if type(rw_native_apply) ~= "function" then
        log("graded food not live: the rw_native bridge is not loaded")
        return
    end
    local made, live, failed = 0, 0, {}
    for _, id in ipairs(RECIPE_ORDER) do
        local r = RECIPES[id]
        local well_fed, food_spell
        if r.craft == "cook" then
            well_fed, food_spell = well_fed_of(r.makes)
        end
        for _, tier in ipairs(r.tiers) do
            -- Only the dishes' rows are this script's own (862500-862999). The leather band
            -- (863000+) belongs to rustwrath_skinning.lua (SK01): the forge names 863000 in
            -- FINE_ENTRY and in Light Leather's tiers, and gives the plain leather when the row
            -- is not live, but never writes or binds a row it does not own.
            if tier.entry and r.craft == "cook" then
                tier.well_fed = well_fed
                tier.food_spell = food_spell
                if not WorldDBQuery("SELECT 1 FROM `item_template` WHERE `entry` = " .. tier.entry) then
                    local sql, why = food_sql(r, tier)
                    if sql then
                        WorldDBQuery(sql)
                        made = made + 1
                    else
                        failed[#failed + 1] = tier.entry .. ": " .. tostring(why)
                    end
                end
                if not GetItemTemplate(tier.entry) then
                    local ok, info = rw_native_apply("item_template", tier.entry)
                    if ok then
                        live = live + 1
                    else
                        failed[#failed + 1] = tier.entry .. ": " .. tostring(info)
                    end
                end
                DISH[tier.entry] = tier
                bind_dish(tier)
            end
        end
    end
    log(string.format("graded food: %d rows made, %d live%s", made, live,
        #failed > 0 and ("; not live: " .. table.concat(failed, "; ")) or ""))
end

-- The grade raise a stored item carries: its slot-7 id's band, from item_instance.enchantments
-- ("id duration charges" per slot).
local function stored_bump(enchantments)
    local n, slot7 = 0, nil
    for word in tostring(enchantments):gmatch("%S+") do
        n = n + 1
        if n == QUALITY.FIRST_SLOT * 3 + 1 then
            slot7 = tonumber(word)
            break
        end
    end
    for _, band in pairs(QUALITY.BANDS) do
        if slot7 and slot7 >= band[1] and slot7 <= band[2] then
            return band.bump
        end
    end
    return 0
end

local SLOT7_SQL = "CAST(SUBSTRING_INDEX(SUBSTRING_INDEX(ii.`enchantments`, ' ', 22), ' ', -1)"
    .. " AS UNSIGNED)"
local SENT_AUCTIONS = {} -- player guid -> auction id -> true: each grade goes once a session

local function send_grades(player, table_name, sql, seen)
    if type(rw_native_send_row) ~= "function" then
        return
    end
    local q = CharDBQuery(sql)
    if not q then
        return
    end
    repeat
        local id, bump = q:GetUInt32(0), stored_bump(q:GetString(1))
        if bump > 0 and not (seen and seen[id]) then
            rw_native_send_row(player, table_name, id, { { "bump", bump } })
            if seen then
                seen[id] = true
            end
        end
    until not q:NextRow()
end

-- Every affixed item in the player's mail, as the client's own rows. Affixes live beside the
-- item's enchant slots and a mail list carries none of them, so the item guid keys the row
-- (S01-05). A server whose DB has not had the module's affix SQL applied gets a failed query log
-- line per list at worst; the list itself still goes on.
local function send_mail_affixes(player)
    if type(rw_native_send_row) ~= "function" then
        return
    end
    local q = CharDBQuery(string.format("SELECT ia.`item_guid`, ia.`enchant` FROM `mail_items` mi"
        .. " JOIN `item_instance_affix` ia ON ia.`item_guid` = mi.`item_guid`"
        .. " WHERE mi.`receiver` = %d ORDER BY ia.`item_guid`, ia.`idx`", player:GetGUIDLow()))
    if not q then
        return
    end
    local guid, ids
    local function flush()
        if guid then
            rw_native_send_row(player, "item_affix", guid, { { "ids", table.concat(ids, ",") } })
        end
    end
    repeat
        local g = q:GetUInt32(0)
        if g ~= guid then
            flush()
            guid, ids = g, {}
        end
        ids[#ids + 1] = q:GetUInt32(1)
    until not q:NextRow()
    flush()
end

-- S02-02: the mail list's item data (grade, maker, item level bonus). A mail list carries no
-- item object, so the item guid keys the row, exactly as the affix rows do. The grade row that
-- read slot 7 is gone for mail; the auction list keeps its own, since its view is keyed by
-- auction id and has no item guid.
local function send_mail_item_data(player)
    if type(rw_native_send_row) ~= "function" then
        return
    end
    local q = CharDBQuery(string.format("SELECT d.`item_guid`, d.`grade`, d.`item_level_bonus`,"
        .. " c.`name` FROM `mail_items` mi JOIN `item_instance_data` d"
        .. " ON d.`item_guid` = mi.`item_guid` LEFT JOIN `characters` c"
        .. " ON c.`guid` = d.`maker_guid` WHERE mi.`receiver` = %d"
        .. " AND (d.`grade` <> 0 OR d.`item_level_bonus` <> 0 OR d.`maker_guid` <> 0)",
        player:GetGUIDLow()))
    if not q then
        return
    end
    repeat
        local fields = { { "grade", q:GetUInt32(1) }, { "ilvl", q:GetUInt32(2) } }
        local maker = q:GetString(3)
        if maker and maker ~= "" then
            fields[#fields + 1] = { "maker", maker }
        end
        rw_native_send_row(player, "item_data", q:GetUInt32(0), fields)
    until not q:NextRow()
end

local function on_mail_list(_, _, player)
    if player then
        send_mail_item_data(player)
        send_mail_affixes(player)
    end
    return true
end

local function on_auction_list(_, _, player)
    if player then
        local guid = player:GetGUIDLow()
        SENT_AUCTIONS[guid] = SENT_AUCTIONS[guid] or {}
        send_grades(player, "craft_grade_auction", "SELECT a.`id`, ii.`enchantments`"
            .. " FROM `auctionhouse` a JOIN `item_instance` ii ON ii.`guid` = a.`itemguid`"
            .. " WHERE " .. SLOT7_SQL .. " BETWEEN 100700 AND 100799", SENT_AUCTIONS[guid])
    end
    return true
end

if type(RegisterPacketEvent) == "function" then
    RegisterPacketEvent(QUALITY.CMSG_GET_MAIL_LIST, QUALITY.PACKET_RECEIVE, on_mail_list)
    for _, op in ipairs({ QUALITY.CMSG_AUCTION_LIST_ITEMS, QUALITY.CMSG_AUCTION_LIST_OWNER_ITEMS,
        QUALITY.CMSG_AUCTION_LIST_BIDDER_ITEMS }) do
        RegisterPacketEvent(op, QUALITY.PACKET_RECEIVE, on_auction_list)
    end
end

local function gm(player)
    return player.IsGM ~= nil and player:IsGM() == true
end

-- The station objects of each focus a craft needs, read once. A craft's 'focus' is a
-- SpellFocusObject.dbc id: the Anvil is 1, the Cooking Fire is 4 (Spell.dbc 12340 gives the cooking
-- spells 2538/7751/7753 'RequiresSpellFocus' 4, the same column the Anvil's 1 comes from;
-- SpellFocusObject.dbc then names 4 "Cooking Fire"). A gameobject at the focus is station enough:
-- the cooking fire gameobjects are type 8 (SPELL_FOCUS) with Data0 = 4.
local STATION = {}
for _, id in ipairs(CRAFT_ORDER) do
    local focus = CRAFTS[id].focus
    if focus and not STATION[focus] then
        STATION[focus] = {}
        local q = WorldDBQuery(string.format(
            "SELECT `entry` FROM `gameobject_template` WHERE `type` = %d AND `Data0` = %d",
            EV.GAMEOBJECT_TYPE_SPELL_FOCUS, focus))
        local n = 0
        if q then
            repeat
                STATION[focus][q:GetUInt32(0)] = true
                n = n + 1
            until not q:NextRow()
        end
        log(n .. " station objects for focus " .. focus)
    end
end

local function at_station(player, c)
    if not c.focus or gm(player) then
        return true
    end
    local set = STATION[c.focus] or {}
    for _, go in ipairs(player:GetGameObjectsInRange(K.STATION_RANGE) or {}) do
        if set[go:GetEntry()] then
            return true
        end
    end
    return false
end

local function skill_of(player, c)
    return player:HasSkill(c.skill_id) and player:GetSkillValue(c.skill_id) or 0
end

-- A material's Fine entry (862000+), or nil when it has none yet.
local function fine_entry_of(base)
    return FINE_ENTRY[base]
end

-- Everything held of a need, plain and Fine together.
local function material_count(player, need)
    local n = have(player, need[1])
    local fine = fine_entry_of(need[1])
    if fine then
        n = n + have(player, fine)
    end
    return n
end

-- What of each need is held plain and what of its Fine entry (the RECIPE line's last field):
-- { { entry, plain, fine }, ... }. The page shows "N + M Fine"; the count that decides whether
-- the recipe can start is 'material_count' (plain + Fine together).
local function material_split(player, recipe)
    local list = {}
    for _, need in ipairs(recipe.needs) do
        local fine = fine_entry_of(need[1])
        list[#list + 1] = { need[1], have(player, need[1]), fine and have(player, fine) or 0 }
    end
    return list
end

-- How many of each need went in Fine: what the player holds of the Fine entry, up to the need.
-- The server counts them itself (a START claim cannot raise the start quality), and the Fine item
-- is used up before the plain one.
local function fine_materials(player, recipe)
    local fine = {}
    for _, need in ipairs(recipe.needs) do
        local entry = fine_entry_of(need[1])
        local n = entry and math.min(need[2], have(player, entry)) or 0
        if n > 0 then
            fine[need[1]] = n
        end
    end
    return fine
end

-- Why the player cannot start the recipe now (or start it as Practice), or nil. Practice needs the
-- skill and the station, but no ingredients.
local function start_problem(player, recipe, practice)
    local c = craft_of(recipe)
    if type(player.IsDead) == "function" and player:IsDead() then
        return "You cannot craft while dead."
    end
    if not gm(player) and skill_of(player, c) < recipe.skill then
        return "Needs " .. c.skill_name .. " " .. recipe.skill .. "."
    end
    if not practice then
        for _, need in ipairs(recipe.needs) do
            if material_count(player, need) < need[2] then
                return "You need " .. need[2] .. " " .. item_name(need[1]) .. "."
            end
        end
    end
    if not at_station(player, c) then
        return c.station_text
    end
    return nil
end

-- The protocol -----------------------------------------------------------------------------------

-- Every roll is 1-100 (the core's dice); the tests replace it to make a route deterministic.
local function default_roll(kind)
    return math.random(1, 100)
end

local function roll(kind)
    local f = RustWrathForge and RustWrathForge.roll
    if f then
        return f(kind)
    end
    return default_roll(kind)
end

local function no_core(player)
    if core() then
        return false
    end
    result(player, false, "The crafting rules are not loaded: rustwrath_craft_core.lua.")
    return true
end

-- The recipe's line (RECIPE), whether it can be started (META), the craft's title and its
-- Masterwork extras (TIP) and the hint (HINT).
local function send_recipe(player, r)
    local c = craft_of(r)
    local needs, tiers, split = {}, {}, {}
    for _, need in ipairs(r.needs) do
        needs[#needs + 1] = need[1] .. ":" .. need[2] .. ":" .. material_count(player, need)
    end
    for _, part in ipairs(material_split(player, r)) do
        split[#split + 1] = table.concat(part, ":")
    end
    for _, t in ipairs(r.tiers) do
        tiers[#tiers + 1] = t.name .. ":" .. tostring(t.mult or 1)
    end
    panel(player, table.concat({ "RECIPE", r.id, c.id, plain(r.name, 34), r.skill, r.level, r.difficulty,
        r.max_quality, r.durability, r.makes, table.concat(needs, ","), table.concat(tiers, ","),
        table.concat(split, ",") }, "\t"))
    local problem = start_problem(player, r, false)
    local practice_problem = start_problem(player, r, true)
    panel(player, table.concat({ "META", r.id, problem and 0 or 1, plain(problem or "", 40),
        practice_problem and 0 or 1, plain(practice_problem or "", 40), c.skill_name }, "\t"))
    local extra = {}
    for _, t in ipairs(r.tiers) do
        for _, g in ipairs(t.extra or {}) do
            extra[#extra + 1] = g[1] .. ":" .. g[2]
        end
    end
    panel(player, table.concat({ "TIP", r.id, plain(c.title, 24), table.concat(extra, ",") }, "\t"))
    panel(player, table.concat({ "HINT", r.id, plain(c.hint, 120) }, "\t"))
end

local function send_state(player, st)
    local r = RECIPES[st.recipe]
    panel(player, table.concat({ "STATE", st.sid, st.turn, r.id, st.practice and 1 or 0, core().encode(st) }, "\t"))
    local c = craft_of(r)
    for _, o in ipairs(options_of(st)) do
        -- The icon is this craft's own stock texture for the action (the craft's 'actions'), so the
        -- window needs no per-craft table; the client falls back to its own when the field is empty.
        local a = c.action[o.id]
        panel(player, table.concat({ "OPT", o.id, plain(o.name, 34), o.usable and 1 or 0,
            plain(o.reason or "", 44), o.focus or 0, o.wear or 0, o.progress or 0, o.quality or 0,
            o.chance or 100, o.eff_p or 0, o.eff_q or 0, o.risky and 1 or 0, o.end_hit or "", o.end_miss or "",
            plain(o.text, 96), (a and a.icon) or "" }, "\t"))
    end
    panel(player, "OPT_END")
end

local function done_line(player, sid, d)
    panel(player, table.concat({ "DONE", sid, d.ok and 1 or 0, d.grade or "", plain(d.text) }, "\t"))
end

-- Ends a piece: once per session id, whatever calls it and however often. A Practice piece settles
-- in memory only: no DB row, no item, no skill, nothing used.
local function settle(player, st)
    if st.settled or SETTLED[st.sid] then
        return false
    end
    st.settled = true
    local guid = player:GetGUIDLow()
    local r = RECIPES[st.recipe]
    local c = craft_of(r)
    local d
    if st.status == "done" then
        local grade = core().grade(st.quality, st.max_quality, roll("grade"))
        if st.practice then
            d = { ok = true, grade = grade, text = "Practice: would have been " .. grade .. "." }
            SESSION[guid] = nil
        else
            local tier = tier_of(r, grade)
            st.tier = grade
            -- The rated entry once: an extra that names the piece itself (a second serving, a second
            -- Fine Light Leather) follows it, so a row that is not live falls back for both.
            local made = tier_entry(r, tier)
            local names = { item_name(made) }
            for _, g in ipairs(tier.extra or {}) do
                -- A count that is not one reads as "2 Copper Bar"; one more of the piece itself
                -- reads as "1 Masterwork Brilliant Smallfish" rather than the name twice.
                local entry = g[1] == tier.entry and made or g[1]
                local count = (g[2] > 1 or entry == made) and (g[2] .. " ") or ""
                names[#names + 1] = count .. item_name(entry)
            end
            d = { ok = true, grade = grade, text = grade .. " work: " .. table.concat(names, " and ") .. "." }
            SETTLED[st.sid] = d
            save(st, guid) -- the end is written before anything is given
            SESSION[guid] = nil
            if not give_piece(player, r, tier, made) then
                -- Full bags: the piece waits, owed, until there is room (deliver_owed).
                st.status = "owed"
                save(st, guid)
                d.text = d.text .. " " .. OWED_TEXT
            end
            for _, g in ipairs(tier.extra or {}) do
                give(player, c, g[1] == tier.entry and made or g[1], g[2])
            end
            if player:HasSkill(c.skill_id)
                and player:GetSkillValue(c.skill_id) < player:GetMaxSkillValue(c.skill_id) then
                player:AdvanceSkill(c.skill_id, 1)
            end
            player:SaveToDB()
        end
    else
        d = { ok = false, text = st.practice
            and (st.durability <= 0 and "Practice: the piece would have been ruined. Nothing was used."
                or "Practice: set aside. Nothing was used.")
            or (st.durability <= 0 and c.fail_text or c.quit_text) }
        SETTLED[st.sid] = d
        if not st.practice then
            st.status = "failed"
            save(st, guid)
        end
        SESSION[guid] = nil
    end
    if not SETTLED[st.sid] then
        SETTLED[st.sid] = d
    end
    say(player, c, r.name .. ": " .. d.text)
    done_line(player, st.sid, d)
    return true
end

-- Gives the pieces a full bag held back (status 'owed'), oldest first, while there is room. The
-- row turns 'done' before the player is saved with the piece, as settle writes the end first.
local function deliver_owed(player)
    local guid = player:GetGUIDLow()
    local q = CharDBQuery("SELECT `id`, `recipe`, `tier` FROM `rw_forge_session`"
        .. " WHERE `guid` = " .. guid .. " AND `status` = 'owed' ORDER BY `updated`")
    if not q then
        return
    end
    local owed = {}
    repeat
        owed[#owed + 1] = { q:GetString(0), q:GetString(1), q:GetString(2) }
    until not q:NextRow()
    for _, o in ipairs(owed) do
        local r = RECIPES[o[2]]
        local tier
        for _, t in ipairs(r and r.tiers or {}) do
            if t.name == o[3] then
                tier = t
            end
        end
        if tier then
            if not give_piece(player, r, tier) then
                result(player, false, OWED_TEXT)
                return
            end
            CharDBQuery(string.format("UPDATE `rw_forge_session` SET `status` = 'done',"
                .. " `updated` = %d WHERE `id` = '%s' AND `status` = 'owed'",
                os.time(), sql_text(o[1])))
            player:SaveToDB()
            say(player, craft_of(r), r.name .. ": the waiting " .. tier.name .. " piece is in your bags.")
        end
    end
end

local function start(player, recipe_id, practice, fine_text)
    if no_core(player) then
        return
    end
    local guid = player:GetGUIDLow()
    local open = SESSION[guid]
    if open then
        result(player, false, craft_of(RECIPES[open.recipe]).busy_text)
        send_recipe(player, RECIPES[open.recipe])
        send_state(player, open)
        return
    end
    local r = RECIPES[recipe_id]
    if not r then
        result(player, false, "Unknown recipe.")
        return
    end
    local problem = start_problem(player, r, practice)
    if problem then
        result(player, false, problem)
        return
    end
    -- Fine materials (K01): the Fine fish are their own item entries (FINE_ENTRY), so the server
    -- counts what the player holds and ignores the START line's claim: a Fine fish starts the
    -- piece at half the maximum quality for its share and goes before the plain fish. A Fine entry
    -- F01 has not written yet is simply never held (zero Fine, the plain fish is used).
    local fine = fine_materials(player, r)
    local start_quality = core().start_quality(r, r.needs, fine)
    if not practice then
        for _, need in ipairs(r.needs) do
            local n = fine[need[1]] or 0
            if n > 0 then
                use_up(player, fine_entry_of(need[1]), n)
            end
            use_up(player, need[1], need[2] - n)
        end
    end
    SERIAL = SERIAL + 1
    local st = new_piece(r, core().stats_from_rank(skill_of(player, craft_of(r))), start_quality, practice)
    st.sid = string.format("%d-%d-%d-%d", guid, os.time(), SERIAL, math.random(1000, 9999))
    SESSION[guid] = st
    if not practice then
        save(st, guid)
        player:SaveToDB()
    end
    result(player, true, practice and ("Practice: " .. r.name .. ".") or craft_of(r).start_text)
    send_state(player, st)
end

local function act(player, sid, turn, action_id, press)
    if no_core(player) then
        return
    end
    local guid = player:GetGUIDLow()
    local st = SESSION[guid]
    if not st or st.sid ~= sid then
        local d = SETTLED[sid]
        if d then
            done_line(player, sid, d) -- a repeat after the end: the same result, nothing more
        else
            result(player, false, "There is no piece to work on.")
            if st then
                send_state(player, st)
            end
        end
        return
    end
    if turn ~= st.turn then
        send_state(player, st) -- a repeated or out-of-date message: the current state, nothing done
        return
    end
    local c = craft_of(RECIPES[st.recipe])
    if not at_station(player, c) then
        result(player, false, c.act_station_text)
        return
    end
    press = math.max(0, math.min(100, math.floor(tonumber(press) or 0)))
    local action = core().ACTION[action_id]
    local res, why = core().apply(st, action_id, { hit = roll("hit"), condition = roll("condition") }, press)
    if not res then
        result(player, false, why)
        send_state(player, st)
        return
    end
    st.turn = st.turn + 1
    local a = c.action[action_id]
    local parts = {}
    if res.progress > 0 then
        parts[#parts + 1] = "progress +" .. res.progress
    end
    if res.quality > 0 then
        parts[#parts + 1] = "quality +" .. res.quality
    end
    local line = (a and a.name or action_id)
        .. ((action and action.chance) and (res.hit and " lands" or " misses") or "")
        .. (#parts > 0 and (": " .. table.concat(parts, ", ")) or "") .. "."
    panel(player, "LOG\t" .. plain(line))
    if st.status == "open" and not st.practice then
        save(st, guid)
    end
    send_state(player, st)
    if st.status ~= "open" then
        settle(player, st)
    end
end

local function quit(player, sid)
    local st = SESSION[player:GetGUIDLow()]
    if st and st.sid == sid then
        st.status = "failed"
        settle(player, st)
    elseif SETTLED[sid] then
        done_line(player, sid, SETTLED[sid])
    end
end

-- The recipes of the craft (all when nil), and the open piece with its recipe.
local function hello(player, craft)
    local s = SESSION[player:GetGUIDLow()]
    local sent = {}
    for _, id in ipairs(RECIPE_ORDER) do
        local r = RECIPES[id]
        if not craft or not CRAFTS[craft] or r.craft == craft then
            send_recipe(player, r)
            sent[id] = true
        end
    end
    if s and core() then
        if not sent[s.recipe] then
            send_recipe(player, RECIPES[s.recipe])
        end
        send_state(player, s)
    else
        panel(player, "IDLE")
    end
end

-- The world-update slot for anything that changes items (rw_native contract).
local function later(player, fn)
    local guid = player:GetGUID()
    CreateLuaEvent(function()
        local p = GetPlayerByGUID(guid)
        if p then
            fn(p)
        end
    end, 1, 1)
end

local function split(text)
    local fields = {}
    for field in (text .. "\t"):gmatch("([^\t]*)\t") do
        fields[#fields + 1] = field
    end
    return fields
end

local function on_addon(_, sender, msg_type, prefix, msg, target)
    if prefix ~= PREFIX then
        return
    end
    if msg_type ~= EV.CHAT_MSG_WHISPER or not target or not sender
        or target:GetGUIDLow() ~= sender:GetGUIDLow() then
        return false
    end
    local f = split(msg or "")
    local verb = f[1]
    if verb == "HELLO" or verb == "OPEN" then
        hello(sender, f[2] ~= "" and f[2] or nil)
        later(sender, deliver_owed)
    elseif verb == "START" then
        local id, fine = f[2], f[3]
        later(sender, function(p) start(p, id, false, fine) end)
    elseif verb == "PRACTICE" then
        local id = f[2]
        later(sender, function(p) start(p, id, true, nil) end)
    elseif verb == "ACT" then
        local sid, turn, id, press = f[2] or "", math.floor(tonumber(f[3]) or -1), f[4], f[5]
        later(sender, function(p) act(p, sid, turn, id, press) end)
    elseif verb == "QUIT" then
        local sid = f[2] or ""
        later(sender, function(p) quit(p, sid) end)
    end
    return false
end

local COMMAND = {}
for id, c in pairs(CRAFTS) do
    COMMAND[c.command] = id
end

local function on_command(_, player, command)
    local craft = player and COMMAND[tostring(command):lower()]
    if not craft then
        return
    end
    panel(player, "SHOW\t" .. craft)
    hello(player, craft)
    later(player, deliver_owed)
    return false
end

local function on_login(_, player)
    local guid = player:GetGUIDLow()
    SESSION[guid] = load_open(guid)
    later(player, deliver_owed)
end

local function on_logout(_, player)
    local guid = player:GetGUIDLow()
    SESSION[guid] = nil
    SENT_AUCTIONS[guid] = nil -- a new login starts a new client session
    PENDING[guid] = nil -- a meal does not carry over a logout
    BOOSTED[guid] = nil
end

RegisterServerEvent(EV.ADDON_ON_MESSAGE, on_addon)
RegisterPlayerEvent(EV.PLAYER_ON_COMMAND, on_command)
RegisterPlayerEvent(EV.PLAYER_ON_LOGIN, on_login)
RegisterPlayerEvent(EV.PLAYER_ON_LOGOUT, on_logout)

-- A '.reload ALE' forgets the open pieces in memory: read them back for whoever is online.
for _, p in ipairs(GetPlayersInWorld() or {}) do
    SESSION[p:GetGUIDLow()] = load_open(p:GetGUIDLow())
end

-- For tuning from the console, and for the tests ('integrations/ale/audit/forge_test.py').
RustWrathForge = {
    crafts = CRAFTS, recipes = RECIPES, tunables = K, fine_entry = FINE_ENTRY,
    new_piece = new_piece, options_of = options_of, encode = encode, decode = decode, tier_of = tier_of,
    start_problem = start_problem, at_station = at_station, core = core,
    material_count = material_count, fine_materials = fine_materials, fine_entry_of = fine_entry_of,
    roll = default_roll,
    sessions = SESSION, settled = SETTLED, settle = settle,
    quality = QUALITY, quality_effects = quality_effects, quality_ids = QUALITY_IDS, stored_bump = stored_bump,
    ensure_quality = ensure_quality, give_piece = give_piece, tier_entry = tier_entry,
    material_split = material_split,
    dishes = DISH, food_sql = food_sql, food_description = food_description, well_fed_of = well_fed_of,
    ensure_food = ensure_food, boosted_amount = boosted_amount, pending = PENDING, boosted = BOOSTED,
    dish_used = on_dish_used,
}

-- The quality enchants and the graded food rows, from a deferred world-update event (the rw_native
-- contract's safe slot).
CreateLuaEvent(ensure_quality, 1000, 1)
CreateLuaEvent(ensure_food, 1000, 1)

log("loaded")
