-- Undoes rustwrath_orb_of_orahil_acolytes.sql: back to mod-individual-progression's value.

UPDATE `quest_template_addon` SET `PrevQuestID` = 1799
  WHERE `ID` IN (4962, 4963) AND `PrevQuestID` = -1799;
