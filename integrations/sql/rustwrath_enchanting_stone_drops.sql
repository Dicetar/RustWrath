-- Enchanting Stones (910015) drop from creatures' own loot tables at 10% at most (owner, 2026-12-12).
-- World database. It was 100% on 78 final bosses and 35% on 342 other dungeon and raid bosses, all
-- ungrouped rows, so nothing else these creatures drop changes. One stone each, as before.
-- Live: run this, then RWReload("creature_loot_template") or `.reload creature_loot_template`.
-- Safe to run twice; rustwrath_enchanting_stone_drops_undo.sql puts the old chances back.
--
-- The rows come from the server's mod-wm-bridge module, data/sql/world/updates/
-- 2026_06_10_00_wm_bridge_enchanting_stone.sql (35 / 100). The server ran it once and does not run it
-- again while that file is unchanged; run this file again after a fresh world database or an edit there.

START TRANSACTION;

UPDATE `creature_loot_template` SET `Chance` = 10
WHERE `Item` = 910015 AND `Chance` > 10 AND `GroupId` = 0 AND `Reference` = 0;

COMMIT;
