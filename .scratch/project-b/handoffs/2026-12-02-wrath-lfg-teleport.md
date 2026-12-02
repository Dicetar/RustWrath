# LFGTeleport: the Dungeon Finder's teleport verb

Status: landed
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/wrath-lfg-teleport
Issue: none
Next: none; the owner checks below need a live LFD group
Files: crates/benilla-protocol-wrath/src/opcode.rs, crates/benilla-protocol-wrath/src/gameplay/wrath_systems.rs, crates/benilla-ui/src/script/model.rs, crates/benilla-ui/src/script/wrath_natives.rs, crates/benilla-app/src/wrath.rs, crates/benilla-app/src/net.rs, crates/benilla-app/src/net/io.rs, crates/benilla-app/src/ui_script/wrath_rune_calendar_feed.rs

Follow-up to `2026-12-01-wrath-lfg-role-boot`, whose note lists `LFGTeleport` and
`CMSG_LFG_TELEPORT` as absent: the LFD frame's Teleport button calls a nil global today.

## Survey

`Script_LFGTeleport` (`LFGInfo_Scripts.cpp`, body quoted in the earlier slice's survey):

1. no active player object → **no values**;
2. throttle, three per ten seconds (`s_teleportCount` starts at 2) → `false`;
3. in combat → `ERR_NOT_IN_COMBAT`, `false`;
4. dead or ghost → `ERR_PLAYER_DEAD`, `false`;
5. falling (`m_flags & 0x1000`) → `ERR_NOT_WHILE_FALLING`, `false`;
6. on a transport (`IsOnTransport`) → `ERR_CLIENT_LOCKED_OUT`, `false`;
7. the `EXHAUSTION` mirror timer with a negative scale → `ERR_NOT_WHILE_FATIGUED`, `false`;
8. `out = StringToBOOL(L, 1)`, send `CMSG_LFG_TELEPORT` with `u8 out`, answer `true`.

AzerothCore's handler (`LFGHandler.cpp:142-149`) reads the one bool and calls `TeleportPlayer`,
which re-checks everything and answers `SMSG_LFG_TELEPORT_DENIED` (owned already).

## Change

- **Protocol**: `CMSG_LFG_TELEPORT = 0x370` and `encode_lfg_teleport(out)` (one byte).
- **Model**: the throttle pair and `WrathScopedCommand::LfgTeleport`.
- **Native**: the guard ladder above, reading the player's `UnitState` (`in_combat`, `dead`,
  `ghost`) and the exhaustion timer's scale; refusals go through `display_error`, as
  `CompleteLFGRoleCheck`'s do.
- **Commands**: `ClientCommand::LfgTeleport` → the `CMSG`, scope-checked, drained next to the
  other LFG sends.

## Not modelled

- The falling and on-transport guards: this model holds no movement flags or transport riding for
  the local player. Both cases are refused by the server, whose denial line is already owned.
- `IsInLFGDungeon` (the other new native in that file) needs the instance's LFG slot, which no
  decoder carries; not built here.

## Tests (one)

- `wrath_natives::tests::lfg_teleport_walks_the_reference_guards_then_queues_the_byte` — no
  player's no values, the send with the byte, the throttle's `false`, and the combat and death
  refusals with their lines.

No local Cargo, client or server run; `rustfmt --edition 2021 --check` is clean; CI is the first
compile.

## Owner checks

1. In an LFD group, the dungeon's Teleport button sends you in; inside, it takes you out.
2. Pressing it in combat prints "You can't do that right now." (the reference's `ERR_NOT_IN_COMBAT`)
   and nothing moves.
3. A refused teleport (dead, falling, on a transport, fatigued) prints the reference's line.

## Landing

Landed on `main` as `4a3ec05ab`. CI 46882889916 failed both jobs on a pre-existing barber test
whose expected packet contradicted the reference's type mapping (`SetNextBarberShopStyle`
subtracts one from the Lua type, so type 3, not 2, moves facial hair); the barber landing's own
push had skipped CI, and this was the first run to compile `benilla-ui` after it. `65b76f886`
corrects that test, and CI 46889722892 is **success** (`gates` and `windows`). This slice's
`lfg_teleport_walks_the_reference_guards_then_queues_the_byte` ran green in both jobs.
