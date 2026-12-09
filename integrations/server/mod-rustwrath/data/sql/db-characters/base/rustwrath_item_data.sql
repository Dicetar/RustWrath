-- S02-02: typed per-item data the server keeps beside the affixes (Item::GetInstanceData,
-- Item::SetData). Keyed by the item instance guid, so it rides with the item through mail, trade
-- and the auction house, and rows are removed wherever the core deletes its `item_instance` row.
-- grade: a crafted piece's quality raise (0 none, 1 Fine, 2 Masterwork), readable by loot rules,
-- vendors and mail without enchant slot 7; maker_guid: the creating character; item_level_bonus:
-- the extra item level the client prints.
CREATE TABLE IF NOT EXISTS `item_instance_data` (
  `item_guid` int unsigned NOT NULL,
  `grade` tinyint unsigned NOT NULL DEFAULT 0,
  `maker_guid` int unsigned NOT NULL DEFAULT 0,
  `item_level_bonus` smallint unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`item_guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
  COMMENT='RustWrath S02-02: typed per-item data (grade, maker, item level bonus)';
