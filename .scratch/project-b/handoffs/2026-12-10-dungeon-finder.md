# Dungeon Finder end to end: the LFD window, solo queue, harder dungeons, bigger rewards

Status: client landed (not compiled by me, not run); server reward Lua live; AutoBalance config
staged for the next worldserver restart; lock-reset option waiting on the owner's pick
Owner: Claude (session local_241dbeab side session), 2026-12-10
Branch: feat/dungeon-finder (landed on main)
Files: crates/benilla-ui/src/script/lfd.rs (new), wrath_natives.rs, model.rs, lfg.rs, instance.rs,
mod.rs; crates/benilla-formats/src/lfg_dungeons.rs; crates/benilla-app/src/wrath.rs,
ui_social/{mod,feed}.rs, ui_instance.rs, ui_script/wrath_rune_calendar_feed.rs;
integrations/ale/rustwrath_dungeon_rewards.lua (new)

Reference: D:/Projects/wow/reference/wowdecomp-reference, pin e67b6ffef23655dc7da061cb2d36b7963f6ef71a,
`WoW/Source/Ui/LFGInfo_Scripts.cpp`, `LFGInfo.cpp`, `CGLookingForGroup.cpp`.

## What was missing (client)

The wire side (opcodes, decoders, role check, proposal, boot, teleport, lock info, rewards) had
landed in earlier slices. The window could not work because the list natives `LFDFrame.lua` builds
its dungeon tree from did not exist, and `GetNumRandomDungeons` answered 0:

- Missing, now in `lfd.rs`: GetLFDChoiceOrder, GetLFRChoiceOrder, GetLFDChoiceInfo,
  GetLFDChoiceCollapseState, GetLFDChoiceEnabledState, GetLFDChoiceLockedState, GetLFGDungeonInfo,
  GetLFGRandomDungeonInfo, GetRandomDungeonBestChoice, IsLFGDungeonJoinable, GetLFDLockPlayerCount,
  SetLFGDungeonEnabled, SetLFGHeaderCollapsed, ClearLFGDungeon, IsInLFGDungeon, GetLFGInfoLocal,
  GetLastQueueStatusIndex, GetPartyLFGBackfillInfo, PartyLFGStartBackfill, GetLFGProposalEncounter.
- Wrong shapes, replaced (moved out of wrath_natives.rs): GetLFGProposal ("Dungeon #id", a 13-value
  4.x order; the reference pushes 12: true, typeID, id, name, texture, role, responded, total,
  completed, 5, isLeader, isHoliday), GetLFGProposalMember (reference: isLeader, role, 0, responded,
  accepted, nil, nil), GetLFGInfoServer (first value is party membership; 10 values),
  GetLFGQueueStats (13 values with myWait, DBC name, queued time in seconds; nothing when not
  queued), CanPartyLFGBackfill (was constant false), SetLFGDungeon(id) (now carries the row's type
  in the slot and the type rules; the old two-argument form is kept), JoinLFG (refuses without a
  selection or a role, `ERR_LFG_NO_SLOTS_SELECTED` / `ERR_LFG_NO_ROLES_SELECTED`).
- Data: `LFGDungeons.dbc` now loads the Wrath columns (target levels, map, difficulty, flags,
  expansion, order, group, description) and MaxPlayers from `MapDifficulty.dbc`; new loaders for
  `LFGDungeonGroup.dbc` (headers) and `LFGDungeonExpansion.dbc` (level bands by account expansion).
- `SMSG_GROUP_LIST`'s LFG tail (dungeon slot, status byte) is now fed to the UI
  (`WrathFeedEvent::LfgGroupSlot`), for IsInLFGDungeon (the eye menu's Teleport In/Out) and the
  backfill getters; `InstanceInfo` gained `map_id`.

Deviations named in lfd.rs: the ticked dungeons and collapsed headers live in the model (they
survive world changes, not a client restart) instead of the reference's CVar arrays;
`DungeonEncounter.dbc` is not loaded, so a specific dungeon's proposal reports no encounters; the
three trailing role numbers of GetLFGInfoServer/Local read 0.

Needs a client rebuild and restart (new model fields, new natives): not hot-patchable.

## Server

- Solo queue: SoloLfg is on (`SoloLFG.Enable = 1`); a solo JoinLFG needs a role ticked (the
  reference's guard). Nothing else on the client stops it.
- AutoBalance (`run/configs/modules/AutoBalance.conf`, backup
  `D:/WOW/WM_BridgeLab/backups/AutoBalance.conf.2026-12-10-pre-dungeon-finder`), staged, applies at
  the next worldserver restart:
  MinPlayers 1 -> 2, MinPlayers.Heroic 1 -> 3; normal Health 0.75 -> 1.0, Damage 0.50 -> 0.85,
  boss Health 0.75 -> 1.25, boss Damage 0.50 -> 0.9; heroic Health 0.75 -> 1.1, Damage 0.50 -> 0.9,
  heroic boss Health 0.75 -> 1.4, Damage 0.50 -> 1.0; RewardScaling.Money 1 -> 0 (solo keeps full
  gold); reward.enable 0 -> 1 (Emblems of Triumph per Wrath dungeon boss at 80: see below).
  To revert: copy the backup back and restart.
  Applied 2026-12-10: the owner OK'd a restart. All players were saved with a temporary ALE script,
  worldserver was stopped by PID, then started through WMI. It reported "ready...": port 8095 open,
  AutoBalance config loaded, ALE ran 55 Lua scripts with no errors, rw_dungeon watching 26 quests.
- `challenge_modes.conf` is the hardcore/iron-man player challenges, not dungeon difficulty; no
  mythic-keystone module is installed.
- `rustwrath_dungeon_rewards.lua` (live in run/lua_scripts since 2026-12-10, Server.log
  "[rw_dungeon] 26 reward quests watched"): on the LFG reward quest it adds the quest's item reward
  again, 75%/125% (normal/heroic) of its money, 10%/15% of a level's XP below 80, a 35%/60% chance
  at rare gear (10%/25% of those epic, class-filtered, with an extra enchant), a charm roll, and
  x1.5 on everything plus a catalyst roll in Souls mode. Numbers in its K table.
  Only random/seasonal Dungeon Finder runs pay (AzerothCore rewards only those).

## Other loot and reward modules (checked, left as they are)

- `mod-rdf-expansion.conf`: `RDF.Expansion = 2`, the Wrath default: each level band queues its own
  random dungeon. `lfg_dungeon_rewards` holds Classic (258), Burning Crusade (259, 260), Lich King
  (261, 262) and the four holiday bosses (285-288). The rewards Lua reads every row, so it pays in
  every band.
- `mod_dynamic_loot_rates.conf`: dungeon boss loot ×2 (`Dungeon.Rate.GroupAmount` and
  `ReferencedAmount` 2; raids ×1). This covers "more drops from bosses" in any dungeon, LFG or not.
  It doesn't overlap the Lua, which pays once at the end of a Dungeon Finder run.
- `reward_system.conf`: one roll per hour online (`RewardTime = 1`, `MaxRoll = 1000`, rewards in
  `acore_characters.reward_system`). It has nothing to do with dungeons.
- AutoBalance `reward.enable = 1` (live since the restart). Read from the module source
  (`ABGlobalScript.cpp`), not the config comment: it pays only on maps whose Dungeon Finder minimum
  level is above 70, so Wrath dungeons and raids, and only to level-80 players. A 5-man boss gives
  `dungeonToken` (Emblem of Triumph) × (1 + difficulty): 1 in normal, 2 in heroic, on top of the
  stock drops. With the free Cromi resets of heroic locks, heroics can be farmed for Triumph
  without the daily lockout. Owner's call: to turn it off, set `AutoBalance.reward.enable = 0` (a
  restart); to keep emblems but end the farming, set `instanceReset.NormalModeOnly = true` (also a
  restart). Together with the loot ×2 and the end cache, a solo heroic pays well. If it turns
  out too generous, lower `GOLD_SHARE` and `GEAR_CHANCE` in the Lua's K table first; they reload
  live.

## Lock resets (owner picked: spawn Cromi, free)

The installed instance-reset module's NPC, Cromi (creature 300000, free per
`instanceReset.TransactionType = 0`), resets every lock through its gossip. On 2026-12-10
`rustwrath_dungeon_rewards.lua` placed and saved one in front of each innkeeper (it skips a spot
that already has a Cromi within 15 yards, and retries maps that aren't loaded yet):
Stormwind Gilded Rose (map 0, -8866.4 671.0 98.1, guid 9201418), Orgrimmar inn (map 1,
1631.2 -4438.3 15.9, guid 9201419), Dalaran Legerdemain Lounge (map 571, 5849.5 638.0 647.7,
guid 9201420). Positions are 3 yards in front of the innkeeper and haven't been checked in game;
to move one, `.npc move` it in game, or delete its row and let the script place it again.

## Status of the landing

Client code on main in 7c1a9cee2..b9db61fbf; CI run 48453980065 failed on three missing DBC path
constants in `lfg_dungeons.rs` (a script edit had dropped them); fixed in 619c327f6 (merge
2c06d6798). The fix's CI run is the task's verdict: see the session report.

## Polish pass (2026-12-10)

Checked against the stock 3.3.5a FrameXML (LFDFrame, LFGFrame, LFRFrame, Minimap, UIParent,
read from the install's patch-enUS-3.mpq): every native they call exists, every event they
register is fired, and the list getters' table shapes match how `LFGFrame.lua` reads them
(negative header ids, `groupID` negated, collapse state keyed by dungeon id).

Fixed:
- The queue timer. `GetLFGQueueStats`'s 13th value was the packet's seconds-in-queue × 0.001, but
  `LFDSearchStatus` shows `GetTime() - queuedTime`, so "time in queue" read as the whole session.
  It is now the `GetTime()` second the queue began (`queued_at`, stamped when a new status
  arrives), as the reference does (`LFGInfo.cpp:1000`).
- `IsPartyLFG` read the queue's joined flag, which clears when the group forms. It now reads the
  group list's LFG slot, as the reference does (`CGPartyInfo::m_lfgSlot`). Inside the dungeon, the
  eye's Teleport Out/In menu and `GetLFGMode`'s "lfgparty"/"abandonedInDungeon" depend on it.
- Reward gear: only armour the class wears (mail/plate from 40), cloaks, necks, rings, trinkets,
  shields and off-hands where usable, and the class's weapons. Item level is capped at the old
  level caps, where raid tier shares the required level: 80 normal 200 / heroic 219, 70-72
  115 / 141, 60-62 63 / 66. Each class and bracket's query was run read-only first (all parse, every
  pool non-empty).

Checked, left as is: the Cromi reset is free. Its greeting is the module's stock text (C++,
changing it needs a rebuild). It clears normal, heroic and raid locks for every instance except
the one you stand in. The AutoBalance keys are all real (`RewardScaling.Money = 0` means full money).

## Semi-final polish (2026-12-10)

- The stock queue and proposal events were never fired: `LFG_UPDATE`, `LFG_QUEUE_STATUS_UPDATE`,
  `LFG_PROPOSAL_UPDATE`, `LFG_PROPOSAL_SHOW`, `LFG_PROPOSAL_SUCCEEDED` and `LFG_PROPOSAL_FAILED`.
  Without them the "Enter Dungeon" popup never opens and the minimap eye never shows the queue.
  They are now raised as the reference raises them (`LFGInfo.cpp`): the world view queues them per
  packet (`push_lfg_signal`), and `wrath_rune_calendar_feed` posts the new ones in order.
  `LFG_PROPOSAL_SHOW` fires once per new, unsilent proposal id. A decline by the player or their
  own group ends the proposal as failed. An update that leaves or requeues ends a pending proposal:
  succeeded for update type 10 (group found), else failed.
  Not fired yet (no packet path): `LFG_OFFER_CONTINUE`, `LFG_OPEN_FROM_GOSSIP`, `VOTE_KICK_REASON_NEEDED`.
- Souls mode in the reward cache reads `RUSTWRATH_SOULS.is_on` (the Souls script's own state);
  the MODE-message tracker stays as the fallback.
- Checked alongside the other features: the charm and catalyst hooks still match their scripts;
  Individual Progression gates raids and the Outland map, not 5-man instance maps, so a Dungeon
  Finder teleport is not refused. The Souls strike/bolt increases stack on the harder AutoBalance in
  dungeons: not tuned together yet, needs play.

## Cromi fixes and polish round 1 (2026-12-10)

- Cromi stood on the wanted board's spot (both 3 yd in front of the innkeeper), inside. She now
  stands on the street beside the moved boards (Stormwind, Orgrimmar; the spots in
  rustwrath_souls_bounties.lua BOARD_SPOTS) and west of the Legerdemain Lounge (Dalaran).
- Display 24877 (Chromie's gnome-female character display) draws in RustWrath as hair and shoulder
  pads, no body, though its baked skin is in common.mpq: a client gap with that character model.
  She wears 19315 (Nozari's young form, a plain creature model) instead; the template row is changed.
- The first inn spawns lived on in memory after their rows went (respawn 300 s; the guid lookup and
  the AI hook missed them). A 15 s sweep around players near the three towns now despawns any Cromi
  off a spot for a month; it found and removed all three.
- Proposal events: in a party update, types 1 and 16 also end a proposal as succeeded
  (`LFGInfo.cpp:1151`), as the reference does.
- Every native the stock LFD/LFG/minimap code calls exists (38; GetLFGMode and
  ToggleLFDParentFrame are FrameXML Lua). No Dungeon Finder run is in Server.log yet: the cache
  payout is unseen in play.

## Owner checks

1. Open the Dungeon Finder (I / LFD micro button): the Random list shows the level's random
   dungeon; Specific Dungeons shows headers with dungeons, locks greyed with a reason.
2. Tick a role, Find Group: the eye spins; SoloLfg forms a group at once; the "Enter Dungeon"
   proposal shows the dungeon name and icon; Accept teleports in.
3. Right-click the eye inside: Teleport Out / In works.
4. Finish a random dungeon: the normal reward window plus a "[Dungeon] Dungeon cache: ..." line.
