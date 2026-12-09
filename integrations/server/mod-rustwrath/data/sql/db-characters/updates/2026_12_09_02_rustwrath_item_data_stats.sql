-- S02-03: the RustWrath custom stat fields an item grants while equipped. Apply after the
-- S02-02 `item_instance_data` table exists; it is read once at world startup, so apply before
-- starting the new worldserver.
ALTER TABLE `item_instance_data`
  ADD COLUMN `stat_poise` smallint unsigned NOT NULL DEFAULT 0 AFTER `item_level_bonus`,
  ADD COLUMN `stat_souls_stamina` smallint unsigned NOT NULL DEFAULT 0 AFTER `stat_poise`,
  ADD COLUMN `stat_craft_focus` smallint unsigned NOT NULL DEFAULT 0 AFTER `stat_souls_stamina`;
