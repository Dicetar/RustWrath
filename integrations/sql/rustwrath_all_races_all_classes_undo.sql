-- Undoes rustwrath_all_races_all_classes.sql. A character already made as one of the new pairs does not load
-- without these rows: delete or convert it first.

START TRANSACTION;

DELETE FROM `playercreateinfo` WHERE (`race`, `class`) IN ((10,1), (2,2), (4,2), (5,2), (6,2), (7,2), (8,2), (1,3), (5,3), (7,3), (6,4), (11,4), (2,5), (6,5), (7,5), (1,7), (3,7), (4,7), (5,7), (7,7), (10,7), (2,8), (3,8), (4,8), (6,8), (3,9), (4,9), (6,9), (8,9), (11,9), (1,11), (2,11), (3,11), (5,11), (7,11), (8,11), (10,11), (11,11));
DELETE FROM `playercreateinfo_action` WHERE (`race`, `class`) IN ((10,1), (2,2), (4,2), (5,2), (6,2), (7,2), (8,2), (1,3), (5,3), (7,3), (6,4), (11,4), (2,5), (6,5), (7,5), (1,7), (3,7), (4,7), (5,7), (7,7), (10,7), (2,8), (3,8), (4,8), (6,8), (3,9), (4,9), (6,9), (8,9), (11,9), (1,11), (2,11), (3,11), (5,11), (7,11), (8,11), (10,11), (11,11));
DELETE FROM `charstartoutfit_dbc` WHERE `ID` BETWEEN 101000 AND 101999;
DELETE FROM `playercreateinfo_skills` WHERE `comment` LIKE 'RustWrath all classes:%';
DELETE FROM `skillraceclassinfo_dbc` WHERE `ID` BETWEEN 101000 AND 101999;
DELETE FROM `skilllineability_dbc` WHERE `ID` IN (7594, 12518, 13151, 14013, 14022, 14023, 14024, 14779, 14784, 14787, 14788, 14795, 15034, 15035, 15252, 15253, 18299, 18308, 18311, 18314, 20089, 20090, 20091, 20092, 20142, 20173, 20176, 20179, 20182, 20665);
DELETE FROM `player_totem_model` WHERE `RaceID` IN (1, 4, 5, 7, 10);
DELETE FROM `player_shapeshift_model` WHERE `RaceID` IN (1, 2, 3, 5, 7, 8, 10, 11);
UPDATE `quest_template` SET `AllowableRaces` = `AllowableRaces` & ~512 WHERE `ID` IN (2383);
UPDATE `quest_template` SET `AllowableRaces` = `AllowableRaces` & ~72 WHERE `ID` IN (1641, 1642, 1643, 1644, 1780, 1781, 1786, 1787, 1788, 1790, 2998, 3101, 3681, 7637, 7638, 7639, 7640, 7641, 7642, 7643, 7644, 7645, 7646, 7647, 7670);
UPDATE `quest_template` SET `AllowableRaces` = `AllowableRaces` & ~178 WHERE `ID` IN (9676, 9677, 9678, 9681, 9684, 9685, 9686, 9690, 9691, 9692, 9707, 9710, 9712, 9721, 9722, 9723, 9735, 9736, 9737, 10069);
UPDATE `quest_template` SET `AllowableRaces` = `AllowableRaces` & ~16 WHERE `ID` IN (3087, 6062, 6068, 6069, 6070, 6081, 6082, 6083);
UPDATE `quest_template` SET `AllowableRaces` = `AllowableRaces` & ~65 WHERE `ID` IN (3108, 6064, 6074, 6075, 6076, 6084, 6085, 6086);
UPDATE `quest_template` SET `AllowableRaces` = `AllowableRaces` & ~32 WHERE `ID` IN (3088);
UPDATE `quest_template` SET `AllowableRaces` = `AllowableRaces` & ~1024 WHERE `ID` IN (3102);
UPDATE `quest_template` SET `AllowableRaces` = `AllowableRaces` & ~34 WHERE `ID` IN (5644, 5646, 5658, 5659, 5660, 5661, 5662, 5663, 5679);
UPDATE `quest_template` SET `AllowableRaces` = `AllowableRaces` & ~64 WHERE `ID` IN (3103, 5634, 5635, 5636, 5637, 5638, 5639, 5640, 5676, 5677, 5678);
UPDATE `quest_template` SET `AllowableRaces` = `AllowableRaces` & ~77 WHERE `ID` IN (9421, 9500, 9501, 9503, 9504, 9508, 9509, 9547, 9551, 9552, 9553, 9554, 10490, 10491);
UPDATE `quest_template` SET `AllowableRaces` = `AllowableRaces` & ~528 WHERE `ID` IN (1516, 1517, 1518, 3089);
UPDATE `quest_template` SET `AllowableRaces` = `AllowableRaces` & ~12 WHERE `ID` IN (1861, 3104);
UPDATE `quest_template` SET `AllowableRaces` = `AllowableRaces` & ~32 WHERE `ID` IN (1499);
UPDATE `quest_template` SET `AllowableRaces` = `AllowableRaces` & ~160 WHERE `ID` IN (1501, 1504, 1506, 3090, 10790);
UPDATE `quest_template` SET `AllowableRaces` = `AllowableRaces` & ~1036 WHERE `ID` IN (1598, 3105);
UPDATE `quest_template` SET `AllowableRaces` = `AllowableRaces` & ~1196 WHERE `ID` IN (7562, 7563, 7564, 7623, 7624, 7625, 7626, 7627, 7628, 7629, 7630, 7631);
UPDATE `quest_template` SET `AllowableRaces` = `AllowableRaces` & ~658 WHERE `ID` IN (27, 28, 30, 31, 5922, 5926, 5927, 5928, 5930, 5932, 6002);
UPDATE `quest_template` SET `AllowableRaces` = `AllowableRaces` & ~1093 WHERE `ID` IN (26, 29, 272, 5061, 5921, 5923, 5924, 5925, 5929, 5931, 6001);

COMMIT;
