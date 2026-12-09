-- S01-05: an item's affixes, the extra SpellItemEnchantment ids the server keeps beside the
-- item's twelve protocol slots (Item::GetAffixes, Item::LoadAffixes). Keyed by the item instance
-- guid, so the list rides with the item through mail, trade and the auction house, and rows are
-- removed wherever the core deletes its `item_instance` row (Item::DeleteFromDB,
-- Item::SaveToDB's ITEM_REMOVED, the buyback purge, deleted and expired mail, a deleted
-- character).
CREATE TABLE IF NOT EXISTS `item_instance_affix` (
  `item_guid` int unsigned NOT NULL,
  `idx` tinyint unsigned NOT NULL,
  `enchant` int unsigned NOT NULL,
  PRIMARY KEY (`item_guid`, `idx`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
  COMMENT='RustWrath S01-05: extra enchants kept beside an item instance';
