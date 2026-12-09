# S02-01 — RustWrath channel: our own client <-> server packets

Status: done, landed on main at 307a2cb67 (server patch and client; CI 48209362318). Agents:
DeepSeek (server part A), ClaudeJr (client part B). Owner asked 2026-12-09: "do all besides
modules, begin from RW channel". Rules: S01-00 (dev tree, no builds, patches exported, note).
Plan: `docs/architecture/server-rebuild-1.md`.

## Why

Everything RustWrath-specific travels as addon whispers today (`RWROW` rows, the forge,
alchemy, Junk Bag, Enchant Bottle): 255 bytes of text per message, throttled by the server's chat
code, visible to any addon, and sent through chat handling meant for players. The channel gives us
a private, unthrottled, unlimited-size pipe, only between the RustWrath client and our server.

## Design (phase 1: a transport swap, nothing above it changes)

- **Opcodes:** two new opcodes past the 3.3.5 table: `SMSG_RW_MESSAGE = 0x51F` (server -> client)
  and `CMSG_RW_MESSAGE = 0x520` (client -> server); `NUM_MSG_TYPES` becomes `0x521`. Stock clients
  never see them: the server sends only to sessions that said hello.
- **Body** (both directions): `u8 version (1)`, `u8 kind`, then by kind:
  - kind 0 HELLO (client -> server, sent once right after `SMSG_LOGIN_VERIFY_WORLD`; server
    answers with its own HELLO): `u32 client_features` / `u32 server_features` bit sets (0 for now).
  - kind 1 MESSAGE: `cstring prefix`, `u32 length`, `length` bytes of text (UTF-8, no 255 cap,
    tabs and newlines allowed). Same meaning as an addon message with that prefix.
  - kinds 2-255 reserved for typed binary records (phase 2: rows, panels, item data, stats).
- **Server (part A):**
  - core patch: the two opcodes in `Opcodes.h/.cpp` (CMSG handler `STATUS_LOGGEDIN`,
    `PROCESS_THREADUNSAFE` so it runs on the world thread like chat), `NUM_MSG_TYPES` bump, a
    `WorldSession` flag `bool _rwChannel` with `HasRWChannel()`; the handler (in `mod-rustwrath`
    if the core lets a module handle it, else a small `RWChannelHandler.cpp` in the core patch).
  - on HELLO: set the flag, answer HELLO. On MESSAGE: hand prefix + text to ALE exactly as an
    addon whisper from the player to themself would arrive (`ALE::OnAddonMessage`, so existing
    Lua handlers registered on `ADDON_EVENT_ON_MESSAGE` (30) and the per-player chat hooks need no
    change); check what type/receiver the current scripts expect and match it.
  - ALE methods (mod-ale patch): `Player:HasRWChannel()`, `Player:SendRW(prefix, text)` (sends
    kind 1; if the session has no channel, falls back to `SendAddonMessage(prefix, text,
    CHAT_MSG_WHISPER, self)` split into 255-byte-safe pieces only if the text fits, else logs and
    drops). Then switch `rw_native_send_row` and the other Lua senders (`rustwrath_forge.lua`,
    `rustwrath_junk_bag*.lua`, `rustwrath_enchant_bottle*.lua`, `rw_native_bridge.lua`) to
    `SendRW` when the method exists, keeping the whisper path when it does not. Do not edit
    `rustwrath_alchemy*.lua` (another session owns them): list the lines that would change there.
- **Client (part B):** `benilla-protocol-wrath`: the opcode constants, a reader for
  `SMSG_RW_MESSAGE` producing the same `SessionEventKind` an addon message produces (so
  `server_rows.rs`, the Lua UI `CHAT_MSG_ADDON` handlers and every window keep working), plus a
  marker that it came over the channel for logs; a writer for `CMSG_RW_MESSAGE`. `benilla-app`:
  send HELLO after world login; once the server's HELLO arrives, send our addon messages whose
  prefix the server owns (`RWROW` and every prefix the Forge/JunkBag/EnchantBottle/Alchemy XML
  sends) over the channel instead of `CMSG_MESSAGECHAT`. Live-code patchable (function bodies and
  statics; no new resources, systems or fields), rustfmt-clean. A protocol unit test for each
  direction in `crates/benilla-protocol-wrath` (round trip of a 4 KB message).

## Phase 2 (separate tickets, after phase 1 is live)

Typed records on reserved kinds: `RWROW` rows as binary (S02-07 panels and S02-02 item data
build on that).

## Acceptance (after deploy, owner present)

Server.log shows the HELLO pair on login with the RustWrath client; the forge, Junk Bag and alchemy
windows work as before; a 2 KB test row arrives whole; a stock 3.3.5 client logs in and plays
unaffected (no RW opcode sent to it).
