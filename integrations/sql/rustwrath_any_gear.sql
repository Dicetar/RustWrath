-- Any class uses any weapon, armor and shield (owner, 2026-12-12). World database; worldserver reads
-- it at start. The skills themselves are given by integrations/ale/rustwrath_any_gear.lua.
-- Safe to run twice; rustwrath_any_gear_undo.sql takes it back out.

CREATE TABLE IF NOT EXISTS `rw_any_gear_undo` (
  `entry` INT UNSIGNED NOT NULL PRIMARY KEY,
  `AllowableClass` INT NOT NULL
);

START TRANSACTION;

-- The skill lines, open to every race and class (a mask of 0). Without these rows the server deletes
-- the skill at the next login. A class's own row still comes first.
DELETE FROM `skillraceclassinfo_dbc` WHERE `ID` BETWEEN 102000 AND 102999;
INSERT INTO `skillraceclassinfo_dbc`
  (`ID`, `SkillID`, `RaceMask`, `ClassMask`, `Flags`, `MinLevel`, `SkillTierID`, `SkillCostIndex`) VALUES
  (102043, 43, 0, 0, 128, 0, 0, 0),  -- Swords
  (102044, 44, 0, 0, 128, 0, 0, 0),  -- Axes
  (102045, 45, 0, 0, 128, 0, 0, 0),  -- Bows
  (102046, 46, 0, 0, 128, 0, 0, 0),  -- Guns
  (102054, 54, 0, 0, 128, 0, 0, 0),  -- Maces
  (102055, 55, 0, 0, 128, 0, 0, 0),  -- Two-Handed Swords
  (102118, 118, 0, 0, 146, 0, 0, 0), -- Dual Wield
  (102136, 136, 0, 0, 128, 0, 0, 0), -- Staves
  (102160, 160, 0, 0, 128, 0, 0, 0), -- Two-Handed Maces
  (102172, 172, 0, 0, 128, 0, 0, 0), -- Two-Handed Axes
  (102173, 173, 0, 0, 128, 0, 0, 0), -- Daggers
  (102176, 176, 0, 0, 128, 0, 0, 0), -- Thrown
  (102226, 226, 0, 0, 128, 0, 0, 0), -- Crossbows
  (102228, 228, 0, 0, 128, 0, 0, 0), -- Wands
  (102229, 229, 0, 0, 128, 0, 0, 0), -- Polearms
  (102293, 293, 0, 0, 128, 0, 0, 0), -- Plate
  (102413, 413, 0, 0, 128, 0, 0, 0), -- Mail
  (102414, 414, 0, 0, 128, 0, 0, 0), -- Leather
  (102415, 415, 0, 0, 128, 0, 0, 0), -- Cloth
  (102433, 433, 0, 0, 128, 0, 0, 0), -- Shield
  (102473, 473, 0, 0, 130, 0, 0, 0); -- Fist Weapons

-- Weapons and armor made for some classes only (tier sets and the like). Relics (librams, idols,
-- totems, sigils) stay with their class: they only change that class's spells. 1535 is every
-- playable class; a list of no playable class marks an unused item.
INSERT IGNORE INTO `rw_any_gear_undo` (`entry`, `AllowableClass`)
  SELECT `entry`, `AllowableClass` FROM `item_template`
  WHERE (`class` = 2 OR (`class` = 4 AND `subclass` NOT IN (7, 8, 9, 10)))
    AND (`AllowableClass` & 1535) NOT IN (0, 1535);
UPDATE `item_template` AS i JOIN `rw_any_gear_undo` AS u ON u.`entry` = i.`entry`
  SET i.`AllowableClass` = -1 WHERE u.`entry` > 0;

COMMIT;
