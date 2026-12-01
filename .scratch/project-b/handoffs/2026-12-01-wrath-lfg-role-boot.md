# Wrath LFG role check, boot vote, teleport denied

Status: landed
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/wrath-lfg-role-boot
Issue: none
Next: main's remaining red is the boss-frames task's two tests, not this slice

Base: `origin/main` `8b5c9c1cb` (threat meter). Reference pin `e67b6ffe`; AzerothCore
`5e741c37364f`.

## Survey (12340 client)

### Role check — `SMSG_LFG_ROLE_CHECK_UPDATE` (0x363)

Handler `LFGPacketHandler`, `WoW/Source/Ui/LFGInfo.cpp:881-948`:

- reads `u32 state` (`LfgRoleCheckState`, `LFGMgr.h:122-130`), `u8 beginning`,
  `u8 slotCount` + `u32` slots, `u8 memberCount` + `{u64 guid, u8 confirmed, u32 roles,
  u8 level}` rows. The server writes `confirmed = roles > 0` (`LFGHandler.cpp:415`) and sends
  the leader first (`:412`).
- keeps `CGLookingForGroup::m_roleCheckState` (int), `m_roleCheckSlots` (growable `u32`),
  `m_roleCheckMembers` (growable `LFGRoleCheckMember`) — `LFGInfo.h:189-201`.
- signals, in this order: when `beginning` — `ERR_LFG_ROLE_CHECK_INITIATED` (`:915`), a
  sound, then one `LFG_ROLE_CHECK_ROLE_CHOSEN` `"%s%b%b%b"` per already-confirmed member
  (`:918-931`); then `LFG_ROLE_CHECK_UPDATE` (`:933`); then
  - `LFG_ROLE_CHECK_SHOW` when the local member is unconfirmed **and** `state == 2`
    (`LFG_ROLECHECK_INITIALITING`), `:935-936`;
  - else, at `state == 5` (`LFG_ROLECHECK_ABORTED`), `ERR_LFG_ROLE_CHECK_ABORTED` + a sound,
    then `LFG_ROLE_CHECK_HIDE` (`:937-940`);
  - else `LFG_ROLE_CHECK_HIDE` (with a sound at `state == 6`), `:941-946`.
- `ClearPartyInfo` (`CGLookingForGroup.cpp:523-527`) drops the rows and signals
  `LFG_ROLE_CHECK_HIDE` when `state == 2`.

Natives (`CGLookingForGroup.cpp`):

| native | anchor | body |
|---|---|---|
| `GetLFGRoleUpdate` | `:126` (`Script_GetLFGRoleUpdate` `0x554680`) | `(m_roleCheckState == 2, slots.count, members.count)` |
| `GetLFGRoleUpdateSlot(i)` | `:196` (`0x554740`) | 1-based; `(slot >> 24, slot & 0xFFFFFF)`; nothing out of range |
| `GetLFGRoleUpdateMember(i)` | `:333` (`0x554750`) | 1-based; `(confirmed, level, name, class, isLeader, isTank, isHealer, isDamage)`; name/class from `g_nameDBCache.GetRecord(..., false)`, nil on a miss; the four role flags are nil while unconfirmed |
| `CompleteLFGRoleCheck(accept)` | `LFGInfo_Scripts.cpp:1545` (`0x553E20`) | throttle; `false` + `ERR_LFG_NO_ROLES_SELECTED` when accepting with no role (`roles & 0xE == 0`); else `CMSG_LFG_SET_ROLES` with the filtered roles, or 0 to decline; `true` |
| `SetLFGRoles(a,b,c,d)` | `LFGInfo_Scripts.cpp:133` (`0x553D60`) | stores the CVar, signals `LFG_ROLE_UPDATE`, **sends nothing** |
| `GetLFGRoles()` | `LFGInfo_Scripts.cpp:65` | `(roles & 1, &2, &4, &8)` — already implemented |

So a role is answered only by `CompleteLFGRoleCheck`: `LFGMgr::UpdateRoleCheck`
(`LFGMgr.cpp:1493-1524`) stores the byte as that player's answer and finishes the check when
every member's byte is non-zero. Sending it from `SetLFGRoles` would answer the check on every
checkbox click, so that send is removed here (`SetLFGRoles` keeps the model write and now signals
`LFG_ROLE_UPDATE`).

### Boot vote — `SMSG_LFG_BOOT_PROPOSAL_UPDATE` (0x36D)

Handler `LFGInfo.cpp:1210-1232`: `u8 in_progress, u8 did_vote, u8 agree, u64 victim,
u32 total_votes, u32 agree_count, u32 seconds_left, u32 votes_needed, cstring reason`; keeps
`CGLookingForGroup::m_bootProposal` (`LFGInfo.h:167-179`). When the vote has ended it shows
`ERR_PARTY_LFG_BOOT_VOTE_FAILED` or `ERR_PARTY_LFG_BOOT_VOTE_SUCCEEDED` with the victim's
cached name, on `agree < votes_needed`, before signalling `LFG_BOOT_PROPOSAL_UPDATE`.
`GetLFGBootProposal` (`CGLookingForGroup.cpp:400`) pushes `(false)` alone when no vote runs,
else `(true, didVote, myVote, victimName, totalVotes, bootVotes, timeLeft, reason)` with the
name cache's full name (nil when uncached). `SetLFGBootVote(vote)`
(`CGLookingForGroup.cpp:370`) does nothing with no vote running, stores `m_myVote` at once,
then sends `CMSG_LFG_SET_BOOT_VOTE` with the one byte.

### Teleport denied — `SMSG_LFG_TELEPORT_DENIED` (0x200)

`LFGInfo.cpp:701-731`, one `u32` reason (`LfgTeleportError`, `LFGMgr.h:86-97`):

| reason | line |
|---|---|
| 0, 5, 7 | none (silent; the client documents 5 as "no client reaction") |
| 1 | `ERR_PLAYER_DEAD` |
| 2 | `ERR_NOT_WHILE_FALLING` |
| 4 | `ERR_NOT_WHILE_FATIGUED` |
| 6 | `ERR_INVALID_TELEPORT_LOCATION`, then `ERR_CLIENT_LOCKED_OUT` |
| anything else (3, 8, ...) | `ERR_CLIENT_LOCKED_OUT` |

### CMSG layouts (AzerothCore `5e741c37364f`)

| opcode | handler | body |
|---|---|---|
| `CMSG_LFG_SET_ROLES` 0x36A | `Handlers/LFGHandler.cpp:105-119` | `u8 roles` |
| `CMSG_LFG_SET_BOOT_VOTE` 0x36C | `:132-140` | `bool agree` (one byte) |
| `CMSG_LFG_TELEPORT` 0x370 | `:142-149` | `bool out` (one byte; not declared today and no `LFGTeleport` native exists, so the deny path has no send to pair it with) |

`CMSG_LFG_SET_BOOT_VOTE` was missing from `opcode.rs` (`Opcodes.cpp:1007`) and is added.

## Swarm

Two read-only research calls, both opencode on its native default model:

- `call_c3b0ce15f6be4ef785b3b3f68151ff42` — client role-check signal sites and the 12340
  `EVENT(...)` LFG names. **Verified**: every file:line it named against
  `LFGInfo.cpp:816/928/933/936/940/946` and `Types.h:1221-1237`; the SHOW/HIDE condition
  chain I use is the one I read at `LFGInfo.cpp:935-947`. Its id table matches the source.
- `call_f2c9fa6a9a704bb5a7bab8772a9dba1e` — the three server writers, the three client
  handlers, the enums and `UpdateRoleCheck`. **Verified**: the writers at
  `LFGHandler.cpp:390-435`/`:507-536`/`:610-614`, the handlers at `:105-119`/`:132-140`,
  `LfgRoleCheckState`/`LfgTeleportError` in `LFGMgr.h`, `UpdateRoleCheck` at
  `LFGMgr.cpp:1493-1524`. Its answer is consistent with my own reading; the one thing I did
  not take from it is "three per ten seconds" — the local throttle convention is two per ten
  seconds, as in `RequestLFDPartyLockInfo`.

## Change

- **Protocol** (`benilla-protocol-wrath`): `CMSG_LFG_SET_BOOT_VOTE = 0x36C`;
  `encode_lfg_set_boot_vote` (+ assertions in the existing encoder test).
- **Owner** (`benilla-app/src/wrath.rs`): `WrathWorldView` gains
  `lfg_role_check` + `lfg_role_check_serial`, `lfg_boot_proposal` +
  `lfg_boot_proposal_serial`, `lfg_teleport_denied` + `lfg_teleport_denied_serial`;
  `apply_lfg_role_check` / `apply_lfg_boot_proposal` / `apply_lfg_teleport_denied`.
  A `SMSG_LFG_UPDATE_PLAYER/PARTY` that reports `joined = false` clears the role check and
  the vote with the queue and proposal; `clear_rune_calendar` clears all six with the scope.
  The three variants leave the "no owner" arm and join the LFG arm of the earlier
  `Vec::new()` group; `WrathFeedEvent`'s decoder IO arms and the drain arms sit next to their
  `LfgPlayerReward` siblings.
- **UI model** (`benilla-ui`): `WrathLfgRoleCheckState`, `WrathLfgRoleCheckMemberState`,
  `WrathLfgBootProposalState`; `WrathLfgState::{role_check, boot_proposal, boot_vote_local}`;
  `WrathScopedCommand::LfgSetBootVote`; `SetLFGBootVote`/`CompleteLFGRoleCheck` throttle
  counters on `Model`; setters `set_wrath_lfg_role_check` / `set_wrath_lfg_boot_proposal`.
  `boot_vote_local` is the reference's `m_myVote` cell, so a click survives the frame's
  model push until the server's row carries the vote back.
- **Natives** (`wrath_natives.rs`): the `GetLFGRoleUpdate` stub is replaced by the real
  getter, and `GetLFGRoleUpdateSlot`, `GetLFGRoleUpdateMember`, `GetLFGBootProposal`,
  `SetLFGBootVote` and `CompleteLFGRoleCheck` are added next to it. Names and classes come
  from the model's name cache (`units_by_guid`, `party.members`, the raid roster, the
  player record), never a query. `SetLFGRoles` no longer sends; it signals `LFG_ROLE_UPDATE`.
- **Feed** (`ui_script/wrath_rune_calendar_feed.rs`): three more `Local<ScopedSerial>`
  memos. The role check fires the reference's order (beginning notice, one
  `LFG_ROLE_CHECK_ROLE_CHOSEN` per confirmed member, `LFG_ROLE_CHECK_UPDATE`, then SHOW or
  the aborting line + HIDE); the boot vote fires the outcome line (only when the victim's name
  is cached, as the reference's `if (name)` does) then `LFG_BOOT_PROPOSAL_UPDATE`; the
  teleport denial posts the reason's lines. Lines go out as `UI_ERROR_MESSAGE` with the
  `GlobalStrings` text, the route the equipment feed's `EQUIPMENT_MANAGER_BAGS_FULL` uses.
  The new `LfgSetBootVote` scoped command drains to `ClientCommand::LfgSetBootVote`.
- **Commands** (`net.rs`, `net/io.rs`, `wrath_tap_commands`): `ClientCommand::LfgSetBootVote`
  → `CMSG_LFG_SET_BOOT_VOTE`, scope-checked like the other LFG sends.

## Not modelled

- The role-check **sounds** (`0x43A6` on beginning, `0x43BD` on abort/failure) and the
  `ERR_LFG_ROLE_CHECK_FAILED` join-result line are not queued; the existing LFG join result
  still only reaches the model.
- `LFGTeleport(out)` and `CMSG_LFG_TELEPORT` (0x370) are still absent, so the stock frame's
  teleport button has no send; only the denial it would receive is owned here.
- The reference's class-role mask (`GetClassRoles`) is not applied by `SetLFGRoles` or
  `CompleteLFGRoleCheck`; `CompleteLFGRoleCheck` only enforces the reference's
  `roles & 0xE` test.
- `CGLookingForGroup::m_proposal`'s `LFG_PROPOSAL_*` lines and `LFG_UPDATE` are untouched.
- A one-frame burst of role-check/boot/teleport packets signals the capped
  `WRATH_LFG_EVENT_CAPACITY` times from the latest row, like the completion-reward burst;
  the reference signals once per packet with each packet's own row.
- Class names resolve only where the model already has them (a streamed unit, the raid roster,
  our own char record); a plain party member's class is nil, the reference's name-cache miss
  answer.
- `GetLFGBootProposal` pushes the bare name; the reference appends `-realm` when the name
  cache carries a realm name, which this model has no field for.

## Tests (five)

- `wrath::tests::lfg_role_check_serial_counts_packets_and_clears_with_the_scope` — owner
  transitions and the scope clear.
- `wrath::tests::lfg_boot_proposal_and_teleport_denied_clear_with_the_scope` — vote row,
  last reason, scope clear.
- `wrath::wrath_rune_calendar_feed::tests::role_check_boot_and_teleport_signal_once_per_packet`
  — registered feed, signal order, the aborting state, the boot outcome line, no re-fire on an
  unchanged serial, and the teleport-denial mapping through reason 6's two lines.
- `wrath_natives::tests::lfg_role_check_natives_read_the_push_and_answer_it` — the three
  getters, accept/decline bytes, the throttle, the no-role refusal.
- `wrath_natives::tests::lfg_boot_proposal_natives_read_and_answer_the_vote` — the eight
  returns, the local vote cell, the ended vote's bare false.

No local Cargo, client or server run. `rustfmt --edition 2021` is clean on every touched file;
CI was the first compile.

## Landing

Landed on `main` as `f7a07a656` (the merge of `origin/main` into `feat/wrath-lfg-role-boot`,
parents `edacc86ca` and `ade3a15c9`); the note and survey commits went with it. Two commits
after it in the landing sequence were content-identical to what the boss-frames owner pushed at
the same time and are not on main: my `3744722ca` (the same two clippy fixes as `d42e8dc0a`)
and its merge.

- CI 46688056390 (push `131b9018f`): **failed**, both jobs at `check` — E0609, ``no field
  `raid` on type `&Model` ``, in `member_class`. Fixed by `ade3a15c9` (`model.party.raid`).
- CI 46690348717 (push `f7a07a656`): `windows` **success**; `gates` red at `player-clippy`
  only — one `clippy::explicit_auto_deref` in the teleport mapping (`*key`) and one unused
  `script` binding in the boss-frames' `wrath_encounter_feed.rs`. Both fixed (the same two
  fixes also reached main as `d42e8dc0a`). Every earlier step passed in both jobs, including
  all five tests above in `benilla-ui` and `benilla-app`.
- CI 46694184648 (`d42e8dc0a`): red on two **boss-frames** tests only —
  `ui_unit::tests::wrath_target_path_resolves_focus_vehicle_and_boss_state` (`ui_unit.rs:2088`,
  `left: None, right: Some(33)`) and
  `wrath::field_audit_tests::encounter_units_order_by_priority_and_handle_disengage_refresh`
  (`wrath.rs:22298`). Neither is in a file this task changed; this task's three `benilla-app`
  tests passed in both jobs of that run too (that push's `changed` set was `benilla-app` only,
  so the two `benilla-ui` tests did not run there; they ran green in 46690348717).
- CI 46698602734 (`c36074e28`, the boss-frames owner's next fix): the same two tests still fail
  (`left: None, right: Some(33)`; `left: [(48, 0), (32, 1), (64, 1)]`, `right: [(48, 0),
  (32, 1)]`). The boss-frames task is iterating; nothing here is this slice's line.

Note for the owner: the first push to `main` cancelled the boss-frames merge's own CI run
(46686513405, 8m into it) through the workflow's per-ref concurrency group. Its code was
compiled and tested in 46690348717 and in every run since.
