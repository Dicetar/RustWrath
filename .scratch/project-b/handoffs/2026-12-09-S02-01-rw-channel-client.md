# S02-01 client part B: the RustWrath channel (opcodes, reader/writer, HELLO, send routing)

Status: written, rustfmt-clean, **not compiled and not run** (no cargo, no client). Commit is local;
not pushed. Ticket: `.scratch/project-b/issues/S02-01-rw-channel.md` (Client (part B) only).
Server half: `.scratch/project-b/handoffs/2026-12-09-S02-01-rw-channel-server.md` (in the server
worktree) and `rw-dev/wt/S02-01-core/src/server/game/Server/Protocol/RWChannel.h`.

## What changed

### `crates/benilla-protocol-wrath/src/opcode.rs`

- `SMSG_RW_MESSAGE: u16 = 0x51F`, `CMSG_RW_MESSAGE: u32 = 0x520` (next to the collision-height
  pair, with the server header and the "stock clients never see it" note). The module is
  `#![allow(dead_code)]`, so the constants need no consumer of their own.

### `crates/benilla-protocol-wrath/src/gameplay.rs`

- `RW_CHANNEL_VERSION` (1), `RW_CHANNEL_HELLO` (0), `RW_CHANNEL_MESSAGE` (1), `RW_MAX_PREFIX` (64),
  `RW_MAX_TEXT` (8 * 1024) — the numbers from `RWChannel.h`.
- `rw_hello(client_features) -> Vec<u8>`: version, kind 0, `u32` features (we send 0).
- `rw_message(prefix, text) -> Option<Vec<u8>>`: version, kind 1, prefix cstring, `u32` length, raw
  text. `None` when the server would drop it: empty/over-64/NUL-carrying prefix, or text over
  8 KiB. The caller then keeps the whisper lane (see below).
- `RwChannelBody { Hello { features }, Message { prefix, text }, Reserved { kind } }` and
  `ServerEvent::RwChannel(RwChannelBody)`. `Reserved` is kept as a number so the app can name the
  kind in a log instead of calling the packet malformed.
- `read_rw_channel`: rejects `version != 1`, an empty/over-long prefix, a text over 8 KiB, a
  body where the declared length runs past the packet, and trailing bytes after a HELLO or
  MESSAGE. Reserved kinds decode without a trailing-byte check (their layout is phase 2's).
- `parse`: `SMSG_RW_MESSAGE => read_rw_channel(body)`.
- Five unit tests (not run): `rw_channel_hello_round_trips_both_ways`,
  `rw_channel_client_message_round_trips_four_kilobytes`,
  `rw_channel_server_message_round_trips_four_kilobytes`,
  `rw_channel_truncated_message_is_rejected` (also a wrong version),
  `rw_channel_writer_refuses_what_the_server_drops`.

### `crates/benilla-app/src/wrath.rs`

- `static RW_CHANNEL_OPEN: AtomicBool` (a static, not a resource/field), cleared at every world
  connection in `run_recorded_session`'s `'realm` loop and set when the server's HELLO arrives.
- `rw_addon_line(text)`: splits `prefix` TAB `message`; only the RustWrath prefixes
  `RWROW, RWNATIVE, RWCRATE, RWJUNK, RWFORGE, RWBOTTLE, RWALCH` are ours.
- `rw_channel_packet(text)`: `Some((CMSG_RW_MESSAGE, body))` only while the channel is open and
  the line fits; `None` means "keep the whisper lane".
- `wrath_tap_commands`'s `ClientCommand::Chat` arm: an addon `LANG_ADDON` whisper
  (`language == u32::MAX`, which is what `SendAddonMessage(..., "WHISPER", ...)` becomes) whose
  prefix is ours now encodes `CMSG_RW_MESSAGE`; every other chat line, and every RustWrath line
  before the server's HELLO or over the 8 KiB cap, still encodes `CMSG_MESSAGECHAT`.
- Session loop: after a successful reduce of `SMSG_LOGIN_VERIFY_WORLD` it writes one
  `CMSG_RW_MESSAGE` HELLO body `01 00 00 00 00 00`. On `SMSG_RW_MESSAGE`:
  - HELLO: sets `RW_CHANNEL_OPEN` and logs `wrath: RW channel open: the server answered HELLO with
    features 0x0; RustWrath addon messages now use it` (`info!`) — this is the "came over the
    channel" marker, on the lane switch.
  - MESSAGE: `debug!("wrath: RW channel {prefix} ({} bytes) - not an addon whisper")` — the per-line
    marker, so a log reader can tell the lane apart from the whisper path.
  - RESERVED: `debug!` that the kind is phase 2's and ignored.
  - Then `translate_live` as for any other packet.
- `translate_gameplay`: `RwChannel(Message { prefix, text })` becomes
  `SessionEvent::Chat` with 1.12 `CHAT_MSG_WHISPER`, `LANGUAGE_ADDON`, `sender_guid =
  target_guid = self_guid`, and text `prefix` TAB `text`. That is exactly the shape a self addon
  whisper has, so `server_rows.rs` (`RWROW`), `live_templates.rs` (`RWNATIVE`), the Lua
  `CHAT_MSG_ADDON` handlers (Forge/JunkBag/EnchantBottle/Alchemy/TestCrate), the Souls and alchemy-FX
  taps, and every window keep working with no change. HELLO/Reserved produce no chat line.
- One app test (not run): `only_rustwrath_addon_prefixes_take_the_channel` (kept pure, so no
  global-state flakiness).

No changes outside these three files. `integrations/ale/rustwrath_alchemy*.lua` untouched.

## Decisions the ticket left open

- **Over the 8 KiB cap: whisper, never split.** `rw_message` returns `None` and the old
  `CMSG_MESSAGECHAT` path is used, which the server still accepts exactly as before. Splitting is
  only possible for records the receiver parses incrementally; a split `RWROW`/`RWFORGE` line is
  two broken records (the same reason the server's `SendRW` fallback refuses to split,
  server note open question 2). Today's Lua senders cannot even reach the cap: the Wrath binding
  truncates addon text at 2047 bytes, so this branch is for future Rust senders only.
- **Only the self-whisper lane is routed.** The stock UI's `SendAddonMessage(..., "WHISPER", ...)`
  arrives as `ClientCommand::Chat` with `LANG_ADDON`; that is the lane every RustWrath XML uses.
  The `ClientCommand::AddonMessage` lane (party/raid/guild/battleground, `AddonDistribution`) was
  deliberately left alone: the channel is a private client<->server pipe and the server delivers
  it as a self whisper, so routing a group broadcast there would change its recipients.
- **Prefix set includes `RWROW`/`RWNATIVE`/`RWCRATE` as well as the four window prefixes.** The
  client sends none of the first three today, but the routing is by prefix, and listing them costs
  nothing; the four the XMLs send are `RWJUNK, RWFORGE, RWBOTTLE, RWALCH`.
- **The target name is not verified.** The channel has no addon target (the server addresses the
  sender's session), so a `LANG_ADDON` whisper of one of our prefixes is routed even if the
  stock target named someone else. All current senders pass `UnitName("player")`; no RustWrath
  script whispers another player under its prefix.
- **The marker is a log line, not a field.** `SessionEvent`/`ChatMessage` stay untouched so the
  event the UI sees is byte-for-byte the one the whisper path produces; the lane is visible in the
  `info!`/`debug!` lines above.

## Not compiled or run

- `cargo build/check/test/clippy`: not run, per the rules. CI's Windows job is the first compile.
- The five protocol tests and the app test: written, not run.
- `rustfmt --edition 2021 --check --config skip_children=true` on all three files: passes.
- No worldserver, no client launch, no packet capture.

## Open questions

1. **A stock AzerothCore is sent our HELLO.** Any 3.3.5 core without the S02-01 core patch gets one
   `CMSG_RW_MESSAGE` per login world; AC logs an unknown opcode (debug under `Logger.network`)
   and ignores it. The client then never receives a HELLO and keeps whispering, so gameplay
   should be unaffected, but the owner may want HELLO gated behind a config flag if the alpha also
   points at a stock realm.
2. **HELLO is also re-sent on a defensive `LOGIN_VERIFY_WORLD` map change.** The server answers a
   repeated HELLO on an open session, so this is harmless; the alternative was adding state to
   distinguish the login-only case.
3. **The server's HELLO answer is not required before the first window request in theory, but is
   in practice**: the owner cannot click an Anvil before `SMSG_LOGIN_VERIFY_WORLD` and the answer
   follows in the same login burst. Before the answer the window sends keep whispering.
4. **Feature bits are 0 both ways and ignored**, as the server note says; there is no negotiation
   to add until something needs one.
5. If phase 2 wants client->server records over 8 KiB, the socket's `ClientHeader` still caps a
   payload at 10235 bytes (`header.rs:20`), so chunking or a raised server limit is a protocol
   decision, not a client one.

## How to check in game after the server patch is deployed

1. Apply the core patch, then the mod-ale patch; build the core; copy the server Lua; rebuild the
   client (CI + the owner's build); restart the server.
2. Log in with the RustWrath client against the patched server. Server.log must show, once:
   `RW channel: HELLO from <character> (client features 0x0), answered with features 0x0`.
   A stock 3.3.5a client must log in and play, and must produce no such line.
3. The app log (RUST_LOG/WOW_MOVE_TRACE as used before) must show
   `wrath: RW channel open: the server answered HELLO with features 0x0; RustWrath addon messages
   now use it` after login, and `wrath: RW channel <prefix> (N bytes) - not an addon whisper` for
   each server line. A whisper keeps the old `net: addon chat ...` line and no RW line.
4. Open the Anvil/forge, the Junk Bag, the Enchant Bottle and Alchemy; every window must behave as
   before. Before the HELLO answer (or with a stock server) the client must still whisper; the
   stock `net: addon chat ...` trace proves that lane.
5. Ask for a long row (`rw_native_send_row`, ~2 KB) and check it arrives whole; a 300-byte row
   proves the 255-byte cap is gone. If the server asks for a reply, the Forge panel's answer must
   arrive as `CMSG_RW_MESSAGE` (0x520) rather than `CMSG_MESSAGECHAT` in a packet log.

## Coordinator change (2026-12-09)

The HELLO is sent as an addon whisper to ourselves (`RW_HELLO_LINE`, prefix `RWCHAN`) instead of
`CMSG_RW_MESSAGE`: a server without the channel closes the socket on an unknown opcode. The
server answer (`SMSG_RW_MESSAGE` HELLO) still opens the channel. `gameplay::rw_hello` stays for
the tests and a later direct HELLO.

## CI

Landed on main at 307a2cb67 with the server half. CI run 48209362318: success (fmt, check, clippy,
tests, live-code check). Server patches not compiled; in game unchecked.
