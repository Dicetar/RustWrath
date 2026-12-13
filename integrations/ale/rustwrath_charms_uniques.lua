--[[
RustWrath charms: the unique charms past the first three (owner, 2026-12-10: "more unique effects,
like 100 or more"). Data only; rustwrath_charms.lua makes the items and rolls them.

Each entry is one item (861100-861299, never reuse or renumber an entry: existing charms keep it)
with up to five stat keys from rustwrath_charms.lua's M.STATS; "attune" is one random attunement.
A unique rolls each plain stat at the top of the drop's level and each percentage in the top half
of its range, and half of them add 1-5 charm slots. Every active unique counts; a character holds
one of each at most.

Install: copy into run\lua_scripts beside rustwrath_charms.lua; it loads in either order.
]]

RUSTWRATH_CHARM_UNIQUES = {
    -- Brutes and warlords
    { entry = 861100, name = "Ogre-King's Knuckle", stats = { "str", "sta", "stance_damage", "crit_dmg" } },
    { entry = 861101, name = "Bloodied Warbanner Scrap", stats = { "str", "ap", "dmg_done", "kill_heal" } },
    { entry = 861102, name = "Gladiator's Tooth", stats = { "str", "crit", "expertise", "resilience" } },
    { entry = 861103, name = "Iron Oath Medallion", stats = { "sta", "armor", "parry", "block", "dmg_taken" } },
    { entry = 861104, name = "Headsman's Coin", stats = { "str", "armor_pen", "crit_dmg", "gold_find" } },
    { entry = 861105, name = "Shieldwall Rivet", stats = { "sta", "block", "armor", "health_pct" } },
    { entry = 861106, name = "Berserker's Clot", stats = { "str", "haste", "dmg_done", "kill_heal", "stance_damage" } },
    { entry = 861107, name = "Warlord's Seal", stats = { "all", "ap", "rep_bonus", "wanderer_gold" } },
    { entry = 861108, name = "Siegebreaker Shard", stats = { "str", "armor_pen", "stance_damage", "skill_cooldown" } },
    { entry = 861109, name = "Unbowed Pauldron Stud", stats = { "sta", "health", "resilience", "combat_regen" } },
    -- Hunters, rogues and duelists
    { entry = 861110, name = "Fang of the Grey Stalker", stats = { "agi", "crit", "move_speed", "kill_heal" } },
    { entry = 861111, name = "Cutpurse's Lucky Copper", stats = { "agi", "gold_find", "wanderer_gold", "move_speed" } },
    { entry = 861112, name = "Duelist's Ribbon", stats = { "agi", "expertise", "dodge", "parry", "crit_dmg" } },
    { entry = 861113, name = "Nightjar Feather", stats = { "agi", "haste", "dodge", "move_speed" } },
    { entry = 861114, name = "Viper's Fang", stats = { "agi", "ap", "res_nature", "attune_8" } },
    { entry = 861115, name = "Trapper's Snare-Knot", stats = { "agi", "hit", "catalyst_find", "kill_mana" } },
    { entry = 861116, name = "Assassin's Thimble", stats = { "agi", "armor_pen", "crit", "crit_dmg" } },
    { entry = 861117, name = "Windrunner Bead", stats = { "agi", "haste", "move_speed", "mount_speed" } },
    { entry = 861118, name = "Bandit Queen's Earring", stats = { "agi", "ap", "gold_find", "rep_bonus" } },
    { entry = 861119, name = "Shadowstep Sliver", stats = { "agi", "dodge", "res_shadow", "skill_cooldown" } },
    -- Mages and sorcerers
    { entry = 861120, name = "Archmage's Ink Stone", stats = { "int", "sp", "crit", "kill_mana" } },
    { entry = 861121, name = "Ember of the First Pyre", stats = { "int", "sp", "res_fire", "attune_6", "crit_dmg" } },
    { entry = 861122, name = "Glacial Heart", stats = { "int", "sp", "res_frost", "attune_5", "dmg_taken" } },
    { entry = 861123, name = "Stormcaller's Fulgurite", stats = { "int", "haste", "res_nature", "attune_8" } },
    { entry = 861124, name = "Riftglass Lens", stats = { "int", "hit", "res_arcane", "attune_4", "skill_cost" } },
    { entry = 861125, name = "Spellthief's Ring-Stone", stats = { "int", "sp", "mp5", "kill_mana" } },
    { entry = 861126, name = "Scholar's Bookmark", stats = { "int", "spi", "xp_bonus", "rep_bonus" } },
    { entry = 861127, name = "Evoker's Hourglass Sand", stats = { "int", "haste", "skill_cooldown", "skill_cost" } },
    { entry = 861128, name = "Conflux Prism", stats = { "sp", "attune", "dmg_done", "crit" } },
    { entry = 861129, name = "Mana-Wyrm Scale", stats = { "int", "mp5", "res_arcane", "kill_mana", "swim_speed" } },
    -- Priests, druids and healers
    { entry = 861130, name = "Saint's Knucklebone", stats = { "spi", "sp", "heal_taken", "attune_7" } },
    { entry = 861131, name = "Mossheart Acorn", stats = { "spi", "sta", "combat_regen", "res_nature" } },
    { entry = 861132, name = "Lamp-Oil Vial of the Pilgrim", stats = { "spi", "mp5", "heal_taken", "move_speed" } },
    { entry = 861133, name = "Mercy's Thread", stats = { "spi", "health", "heal_taken", "kill_heal" } },
    { entry = 861134, name = "Dawnbringer Shard", stats = { "int", "sp", "res_shadow", "attune_7", "crit" } },
    { entry = 861135, name = "Grove-Mother's Seed", stats = { "spi", "int", "combat_regen", "health_pct" } },
    { entry = 861136, name = "Chalice Fragment", stats = { "spi", "mp5", "resist", "heal_taken", "kill_mana" } },
    { entry = 861137, name = "Hermit's Prayer Bead", stats = { "spi", "sta", "dmg_taken", "xp_bonus" } },
    { entry = 861138, name = "Moonwell Pebble", stats = { "int", "spi", "res_arcane", "swim_speed" } },
    { entry = 861139, name = "Martyr's Ashes", stats = { "sta", "sp", "heal_taken", "resilience", "attune_7" } },
    -- Elemental relics
    { entry = 861140, name = "Cinder Crown Jewel", stats = { "res_fire", "attune_6", "dmg_done", "crit_dmg" } },
    { entry = 861141, name = "Frostbitten Locket", stats = { "res_frost", "attune_5", "armor", "dmg_taken" } },
    { entry = 861142, name = "Thunderhead Pearl", stats = { "res_nature", "attune_8", "haste", "move_speed" } },
    { entry = 861143, name = "Starlit Geode", stats = { "res_arcane", "attune_4", "int", "skill_cost" } },
    { entry = 861144, name = "Sunforged Rivet", stats = { "res_shadow", "attune_7", "str", "stance_damage" } },
    { entry = 861145, name = "Elemental Concord", stats = { "res_fire", "res_frost", "res_nature", "res_shadow", "res_arcane" } },
    { entry = 861146, name = "Salamander Tongue", stats = { "res_fire", "attune_6", "agi", "kill_heal" } },
    { entry = 861147, name = "Rime-Wolf Claw", stats = { "res_frost", "attune_5", "agi", "move_speed" } },
    { entry = 861148, name = "Lodestone of the Tempest", stats = { "res_nature", "attune_8", "ap", "skill_cooldown" } },
    { entry = 861149, name = "Voidtouched Opal", stats = { "res_arcane", "res_shadow", "sp", "crit_dmg" } },
    -- Guardians and tanks
    { entry = 861150, name = "Bulwark Keystone", stats = { "armor", "block", "dodge", "health_pct" } },
    { entry = 861151, name = "Troll Gristle Charm", stats = { "sta", "health", "combat_regen", "kill_heal" } },
    { entry = 861152, name = "Stonehide Scale", stats = { "armor", "resist", "dmg_taken", "sta" } },
    { entry = 861153, name = "Warden's Last Stand", stats = { "health_pct", "parry", "dodge", "resilience" } },
    { entry = 861154, name = "Tortoise-Shell Inlay", stats = { "armor", "res_nature", "swim_speed", "dmg_taken" } },
    { entry = 861155, name = "Mountain's Patience", stats = { "sta", "armor", "block", "stance_damage", "heal_taken" } },
    { entry = 861156, name = "Gatekeeper's Key", stats = { "sta", "parry", "expertise", "rep_bonus" } },
    { entry = 861157, name = "Ironbark Knot", stats = { "armor", "health", "res_fire", "combat_regen" } },
    { entry = 861158, name = "Unbreaking Vow", stats = { "all", "resilience", "dmg_taken" } },
    { entry = 861159, name = "Hollow Knight's Visor-Pin", stats = { "sta", "dodge", "kill_heal", "stance_damage" } },
    -- Wanderer-hunters
    { entry = 861160, name = "Bounty-Hunter's Tally", stats = { "wanderer_gold", "catalyst_find", "crit", "move_speed" } },
    { entry = 861161, name = "Trophy Tooth Necklace", stats = { "wanderer_gold", "stance_damage", "str", "agi" } },
    { entry = 861162, name = "Tyrant-Slayer's Brand", stats = { "stance_damage", "crit_dmg", "dmg_done", "armor_pen" } },
    { entry = 861163, name = "Alchemist's Lucky Dram", stats = { "catalyst_find", "int", "spi", "kill_mana" } },
    { entry = 861164, name = "Tracker's Compass", stats = { "catalyst_find", "wanderer_gold", "mount_speed", "xp_bonus" } },
    { entry = 861165, name = "Escort-Breaker Spike", stats = { "stance_damage", "haste", "ap", "kill_heal" } },
    { entry = 861166, name = "Marked Prey Sigil", stats = { "crit", "hit", "stance_damage", "gold_find" } },
    { entry = 861167, name = "Spoils-Taker's Purse", stats = { "gold_find", "wanderer_gold", "rep_bonus", "sta" } },
    { entry = 861168, name = "Hunter of Tyrants", stats = { "all", "stance_damage", "catalyst_find" } },
    { entry = 861169, name = "Dread-Eater's Fang", stats = { "dmg_done", "kill_heal", "wanderer_gold", "crit" } },
    -- Weapon-skill relics
    { entry = 861170, name = "Wellspring Whetstone", stats = { "skill_cost", "skill_cooldown", "ap", "kill_mana" } },
    { entry = 861171, name = "Ash of War Ember", stats = { "skill_cooldown", "attune_6", "str", "crit_dmg" } },
    { entry = 861172, name = "Flowing Form Scroll", stats = { "skill_cost", "haste", "agi", "dodge" } },
    { entry = 861173, name = "Battlemage's Gauntlet Gem", stats = { "skill_cost", "sp", "ap", "attune" } },
    { entry = 861174, name = "Echoing Strike Charm", stats = { "skill_cooldown", "stance_damage", "expertise", "hit" } },
    { entry = 861175, name = "Mana-Forged Pommel", stats = { "skill_cost", "int", "mp5", "str" } },
    { entry = 861176, name = "Thousand Cuts Bead", stats = { "skill_cooldown", "haste", "crit", "armor_pen" } },
    { entry = 861177, name = "Galvanic Coil", stats = { "attune_8", "skill_cooldown", "haste", "res_nature" } },
    { entry = 861178, name = "Hallowed Hilt-Wrap", stats = { "attune_7", "skill_cost", "heal_taken", "kill_heal" } },
    { entry = 861179, name = "Spellblade's Rune", stats = { "attune_4", "attune_5", "attune_6", "skill_cost" } },
    -- Travellers and explorers
    { entry = 861180, name = "Wayfarer's Sandal Buckle", stats = { "move_speed", "mount_speed", "sta", "xp_bonus" } },
    { entry = 861181, name = "Seafarer's Scrimshaw", stats = { "swim_speed", "res_frost", "sta", "gold_find" } },
    { entry = 861182, name = "Cartographer's Pin", stats = { "xp_bonus", "rep_bonus", "move_speed", "int" } },
    { entry = 861183, name = "Courier's Horseshoe Nail", stats = { "mount_speed", "move_speed", "dodge", "agi" } },
    { entry = 861184, name = "Pilgrim's Road Token", stats = { "rep_bonus", "xp_bonus", "combat_regen", "spi" } },
    { entry = 861185, name = "Diver's Pearl", stats = { "swim_speed", "health", "res_nature", "kill_heal" } },
    { entry = 861186, name = "Stormrider's Spur", stats = { "mount_speed", "res_nature", "haste", "attune_8" } },
    { entry = 861187, name = "Explorer's Lantern Glass", stats = { "xp_bonus", "catalyst_find", "move_speed", "resist" } },
    { entry = 861188, name = "Merchant Prince's Signet", stats = { "gold_find", "rep_bonus", "wanderer_gold", "mount_speed" } },
    { entry = 861189, name = "Nomad's Hearth Stone", stats = { "combat_regen", "health_pct", "move_speed", "xp_bonus" } },
    -- Dark and strange
    { entry = 861190, name = "Lich's Phylactery Chip", stats = { "int", "res_shadow", "res_frost", "kill_mana", "dmg_taken" } },
    { entry = 861191, name = "Vampire's Ruby", stats = { "kill_heal", "crit_dmg", "res_shadow", "str" } },
    { entry = 861192, name = "Grave-Dirt Locket", stats = { "res_shadow", "sta", "combat_regen", "resilience" } },
    { entry = 861193, name = "Cursed Doubloon", stats = { "gold_find", "dmg_done", "dmg_taken", "res_shadow" } },
    { entry = 861194, name = "Witch-Hazel Twig", stats = { "int", "spi", "attune_4", "res_arcane", "kill_mana" } },
    { entry = 861195, name = "Bone-Dice of Fate", stats = { "crit", "crit_dmg", "gold_find", "catalyst_find" } },
    { entry = 861196, name = "Hungering Maw", stats = { "kill_heal", "kill_mana", "dmg_done", "stance_damage" } },
    { entry = 861197, name = "Shard of the Pale Rider", stats = { "mount_speed", "res_shadow", "armor_pen", "crit" } },
    { entry = 861198, name = "Eye of the Watcher Below", stats = { "hit", "expertise", "res_arcane", "xp_bonus" } },
    { entry = 861199, name = "Heart of Corruption", stats = { "all", "dmg_done", "dmg_taken" } },
    -- Legends
    { entry = 861200, name = "Crown of the Wandering King", stats = { "all", "health_pct", "wanderer_gold", "catalyst_find" } },
    { entry = 861201, name = "Worldsoul Fragment", stats = { "all", "resist", "combat_regen", "xp_bonus" } },
    { entry = 861202, name = "Kingslayer's Ring-Stone", stats = { "dmg_done", "crit_dmg", "armor_pen", "stance_damage", "crit" } },
    { entry = 861203, name = "Undying Ember", stats = { "kill_heal", "health_pct", "heal_taken", "combat_regen", "res_fire" } },
    { entry = 861204, name = "Primeval Totem Shard", stats = { "attune", "attune", "sp", "ap" } },
    { entry = 861205, name = "Titan's Pulse", stats = { "str", "sta", "health_pct", "stance_damage", "armor" } },
    { entry = 861206, name = "Whisper of the Void", stats = { "sp", "crit_dmg", "res_arcane", "res_shadow", "skill_cost" } },
    { entry = 861207, name = "Evergreen Heartwood", stats = { "spi", "heal_taken", "combat_regen", "res_nature", "health" } },
    { entry = 861208, name = "Quicksilver Tear", stats = { "haste", "move_speed", "dodge", "skill_cooldown", "agi" } },
    { entry = 861209, name = "Gilded Skull of Greed", stats = { "gold_find", "wanderer_gold", "catalyst_find", "rep_bonus", "xp_bonus" } },
}

if RustWrathCharms and type(RustWrathCharms.add_uniques) == "function" then
    local n = RustWrathCharms.add_uniques(RUSTWRATH_CHARM_UNIQUES)
    PrintInfo(string.format("[rustwrath_charms_uniques] %d unique charms added", n))
end
