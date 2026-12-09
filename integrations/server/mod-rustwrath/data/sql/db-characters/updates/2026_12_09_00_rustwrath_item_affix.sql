-- S01-05, 2026-12-09: the affix table for the item affix store (base/rustwrath_item_affix.sql).
CREATE TABLE IF NOT EXISTS `item_instance_affix` (
  `item_guid` int unsigned NOT NULL,
  `idx` tinyint unsigned NOT NULL,
  `enchant` int unsigned NOT NULL,
  PRIMARY KEY (`item_guid`, `idx`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
  COMMENT='RustWrath S01-05: extra enchants kept beside an item instance';
