-- S02-02: apply to an existing characters DB. `item_instance_data` is read once at world
-- startup, so apply this before starting the new worldserver (see rustwrath_item_data.sql).
CREATE TABLE IF NOT EXISTS `item_instance_data` (
  `item_guid` int unsigned NOT NULL,
  `grade` tinyint unsigned NOT NULL DEFAULT 0,
  `maker_guid` int unsigned NOT NULL DEFAULT 0,
  `item_level_bonus` smallint unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`item_guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
  COMMENT='RustWrath S02-02: typed per-item data (grade, maker, item level bonus)';
