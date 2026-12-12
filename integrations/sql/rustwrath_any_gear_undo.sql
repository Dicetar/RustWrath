-- Undoes rustwrath_any_gear.sql. Remove rustwrath_any_gear.lua from lua_scripts first, or it gives
-- the skills again. At the next login a character loses the skills its class never had, and worn gear
-- it can no longer use comes back by mail.

START TRANSACTION;

DELETE FROM `skillraceclassinfo_dbc` WHERE `ID` BETWEEN 102000 AND 102999;
UPDATE `item_template` AS i JOIN `rw_any_gear_undo` AS u ON u.`entry` = i.`entry`
  SET i.`AllowableClass` = u.`AllowableClass` WHERE u.`entry` > 0;
-- Clients drop the items they saved with the opened class lists.
REPLACE INTO `rw_native_cache_epoch` (`table_name`, `epoch`) VALUES ('item_template', UNIX_TIMESTAMP());
DELETE FROM `rw_any_gear_undo`;

COMMIT;
