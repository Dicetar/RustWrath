-- Menara's acolytes offer their quests again (owner, 2026-12-13). World database; worldserver reads
-- it at start. Do not `.reload quest_template` with playerbots online: it frees every quest, and
-- TravelMgr keeps pointers to them.
--
-- Shard of a Felhound (4962) and Shard of an Infernal (4963) are the two ways through Fragments of
-- the Orb of Orahil (1799), offered while it is in the log: PrevQuestID is -1799 in AzerothCore.
-- mod-individual-progression (zone_barrens.sql) makes it +1799, "after 1799 is turned in", which
-- cannot happen without the shard one of them gives.
-- Safe to run twice; rustwrath_orb_of_orahil_acolytes_undo.sql takes it back out.

UPDATE `quest_template_addon` SET `PrevQuestID` = -1799
  WHERE `ID` IN (4962, 4963) AND `PrevQuestID` = 1799;
