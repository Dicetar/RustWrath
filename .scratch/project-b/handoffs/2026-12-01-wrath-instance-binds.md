# Instance binds and lockout dialogs

Status: landed
Owner: Claude Code / Claude Opus 5.5
Branch: feat/wrath-instance-binds
Issue: none
Next: none in this slice; the follow-ups below are open for any agent
Files: crates/benilla-app/src/ui_instance.rs, crates/benilla-app/src/ui_dialog_verbs.rs, crates/benilla-app/src/wrath.rs, crates/benilla-protocol-wrath/src/gameplay/instance.rs, crates/benilla-ui/src/script/instance.rs

Review area 7, task 5 (P1). Taken from ClaudeJR's lane with the parent session's go-ahead
(ClaudeJR is on the LFR browser). Flight speed (4.2), the first pick, was already claimed by
DeepSeek (local `feat/wrath-flight-speed`), so this session yielded it.

## What changed

The Wrath decoder already read all seven instance messages, but `translate_gameplay` dropped
them in its "no app owner" block. A 3.3.5 session therefore printed no save, reset or refusal
line, never offered `CanShowResetInstances`, and showed no bind-warning dialog.

- **Bookkeeping and lines.** `SMSG_INSTANCE_SAVE_CREATED`, `SMSG_INSTANCE_RESET`,
  `SMSG_INSTANCE_RESET_FAILED`, `SMSG_UPDATE_LAST_INSTANCE` and `SMSG_UPDATE_INSTANCE_OWNERSHIP`
  now translate to the existing `SessionEvent`s. `ui_instance`'s 1.12 owners handle them; the
  12340 handlers do the same thing (`ChatFrame.cpp:2395-2440`, `PartyFrame.cpp:252`).
  AzerothCore's reset-failure reasons are 0/1/2 like the client's (`Player.h:798-800`).
- **Bind warning.** `SMSG_INSTANCE_LOCK_WARNING_QUERY` becomes the new
  `SessionEvent::InstanceLockWarning`. It drives `ui_instance::LockClock`, a copy of
  `SetInstanceLockTime` (`GameUI.cpp:7864`): the clock, the boss mask and the extend flag. The
  feed pushes the clock to the VM every frame (so a `/reload` keeps it) and then fires
  `INSTANCE_LOCK_START`/`_STOP`. The clock stops on:
  - a save with flag 0 (`PartyFrame.cpp:259`; `translate_gameplay` emits the clear first);
  - a far teleport (the `Worldport` handler; `LeaveWorld` from `DestructActivePlayer`,
    `Player_C.cpp:13497`);
  - a logout (`Player_C.cpp:13529`).
- **Natives** (Wrath target only, `benilla-ui/src/script/instance.rs` `install_wrath`):
  - `GetInstanceLockTimeRemaining` returns `(secs, extending, total, completed)`.
  - `GetInstanceLockTimeRemainingEncounter(i)` raises its usage for a non-number.
  - `RespondInstanceLock(accept)` uses `StringToBOOL` coercion and sends
    `CMSG_INSTANCE_LOCK_RESPONSE` (`0x13F`, one `u8`). AzerothCore reads one `u8`
    (`InstancePackets.cpp:70`); accepting binds, declining sends the player to the graveyard
    (`MiscHandler.cpp:1703`).
- **Boot countdown.** `SMSG_RAID_GROUP_ONLY` becomes the new `SessionEvent::WrathRaidGroupOnly`.
  It goes to `InstanceBoot::apply_wrath` with 12340's reasons (`Player_C.cpp:9606`): with no
  delay, 1 low level, 2 raid only, 3 full, 4 requirements. 1.12's reason 1 is now 2.
- **Raid message.** `SMSG_RAID_INSTANCE_MESSAGE` (`0x2FA`) was on the shared-1.12 list, but
  12340 inserts a difficulty word before the seconds and adds two lock bytes to the welcome
  (`ChatFrame.cpp:2349`; AzerothCore `Player.cpp:11884`). The 1.12 reader therefore took the
  difficulty (0 or 1) for the seconds. It now has a 3.3.5 decoder and is off the shared list.
  Kinds 1-3 go to the existing lines; kind 4 fires `RAID_INSTANCE_WELCOME` (`"%s%d%d%d"`), which
  `UIParent.lua` words; kind 5 prints `RAID_INSTANCE_EXPIRED`.

Tests (6, focused):
- the 0x2FA decoder;
- the translation;
- the lock clock;
- the handlers through `run_system_once_with` (warning, far teleport, welcome, expiry);
- the 12340 boot reasons;
- the three natives.

## Deviations, named

- `DungeonEncounter.dbc` is not loaded, so the encounter total and completed count are 0, and
  `GetInstanceLockTimeRemainingEncounter` returns `nil, nil, nil`. Both are the reference's
  no-row answer. The dialog's hover tooltip therefore lists no bosses.
- `MapDifficulty.dbc` is not loaded, so map names carry no difficulty suffix (the reference's
  no-row branch). An unknown map prints its id (the 1.12 rule) where 12340 prints an empty
  string.
- Kinds 1-3 still take the 1.12 `_P1` plural pick; 12340 asks for the bare token. They are
  identical unless the 3.3.5 `GlobalStrings.lua` defines `RAID_INSTANCE_WARNING_*_P1`.

## Follow-ups (not in this slice)

- `SMSG_RAID_INSTANCE_INFO` (`0x2CC`) is also on the shared-1.12 list, but 12340 rows are
  `map, difficulty, u64 instance, u8 locked, u8 extended, reset` (22 bytes, AzerothCore
  `PlayerStorage.cpp:6641-6646`) against 1.12's 12. So `GetSavedInstanceInfo` and
  `UPDATE_INSTANCE_INFO` misread every saved raid in a Wrath session. It needs a 3.3.5 decoder
  and the 3.3.5 `GetSavedInstanceInfo` shape.
- A `DungeonEncounter.dbc` catalog would serve this dialog and the LFG proposal and encounter
  natives alike.

## Owner checks

1. Enter a raid you are not saved to, in a group, with a server that warns on bind (for
   example Naxxramas 10). Expected: the "You have entered an instance…" (`INSTANCE_LOCK`) dialog
   shows a countdown. Accept → chat "You are now saved to this instance" and the dialog closes.
   Repeat and choose Leave → you are moved to the graveyard and the dialog closes.
2. Leave a heroic 5-man you killed a boss in, then right-click your portrait. Expected: "Reset
   all instances" is offered. Confirm → "<Dungeon> has been reset." (or the refusal line while a
   party member is still inside).
3. Zone into a raid you are saved to. Expected: the welcome line from `UIParent.lua`, with the
   real time left (not "0 hours").
4. Stand in a raid instance outside a raid group. Expected: the "not in raid group" countdown
   dialog, and no stray error line.

## Landing

Landed on `main` as `aa9bee738` (code `f11bef2cb`, note `fbb95a5aa`), after
waiting out a red `main` that was not this slice's (Wintergrasp test, CI 46762139180, fixed by
its owner in `3a3e510f4`, CI 46768009901 green).

CI 46770606520: compiles; tests pass (gates and windows). All six new tests ran and passed in
both jobs, with the handler guards `every_session_event_kind_has_one_owner` and
`every_handler_names_the_kind_it_registered_for` (`benilla-protocol-wrath`, `benilla-app`,
`benilla-ui`).
