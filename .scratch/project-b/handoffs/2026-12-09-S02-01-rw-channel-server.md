# S02-01 server part A: the RustWrath channel (opcodes, handler, ALE methods, Lua senders)

Status: written, not compiled, not run on a server. Patches exported; Lua tests green.
Ticket: `.scratch/project-b/issues/S02-01-rw-channel.md` (part A only), rules S01-00.
Branches: core `s02-01` (`wt/S02-01-core`), mod-ale `s02-01` (`wt/S02-01-ale`),
RustWrath `feat/s02-01-rw-channel-server`. None pushed.

Part A is complete as designed. The client (part B) can be written from "Wire format" below.

## Wire format, byte by byte

All integers are little endian, like the rest of the WoW protocol. The RW body is the whole
packet payload; the packet header is the normal 3.3.5 one and is **not** ours:

- client -> server: `u16 size` (big endian, includes the 4-byte opcode) + `u32 opcode` (little
  endian). The server's `ClientPktHeader::IsValidSize()` requires `4 <= size < 10240`
  (`WorldSocket.h:63`), so the body is at most **10235 bytes**; `IsValidOpcode()` accepts
  `opcode < NUM_OPCODE_HANDLERS` (`WorldSocket.h:64`), which the `NUM_MSG_TYPES` bump provides.
- server -> client: `u16 size` (big endian, includes opcode) + `u16 opcode`, or a
  `0x80 | size>>16` first byte for payloads over 0x7FFF (`ServerPktHeader.h:33-54`).

Opcodes (past the stock table, `Opcodes.h:1346-1348`):
`SMSG_RW_MESSAGE = 0x51F` (server -> client), `CMSG_RW_MESSAGE = 0x520` (client -> server),
`NUM_MSG_TYPES = 0x521` (`NUM_OPCODE_HANDLERS` at `Opcodes.h:1353`).

Body, both directions:

    offset  bytes   field
    0       1       version = 0x01
    1       1       kind

`kind = 0` HELLO:

    2       4       features, u32
                    client -> server: client_features (0 today)
                    server -> client: server_features = 0 (RWChannel::ServerFeatures)

Total body 6 bytes. The server ignores a HELLO whose version is not 1 (it does **not** open the
channel and sends no answer). A HELLO on an already-open session is answered again.

`kind = 1` MESSAGE:

    2       n       prefix: NUL-terminated bytes, 1 <= n <= 64, not counted in n
    2+n     4       length, u32: number of text bytes
    6+n     length  text: UTF-8 bytes; tabs, CR and LF are allowed; no terminator

Total body = 6 + n + length. No sequence number, no ack, no compression, no response to a
MESSAGE. The server never echoes a message back.

`kind = 2..255` are reserved for typed records (phase 2, S02-02/S02-07); the server drops them
with a debug line.

Limits and drops (server side, `RWChannelHandler.cpp`):
- body shorter than 2 bytes, or version != 1: dropped.
- kind 1 before HELLO: dropped.
- prefix empty or longer than 64: dropped.
- `length > 8192` (`RWChannel::MaxMessageSize`, `RWChannel.h:60`) or the packet does not contain
  `length` bytes: dropped.
- 8 KiB is our protocol limit both ways. Client -> server is additionally bounded by the 10240
  byte socket header above (see open question 2).

Handshake:
1. Client logs in; the server sends `SMSG_LOGIN_VERIFY_WORLD` as before.
2. Client sends `CMSG_RW_MESSAGE`: `01 00 00000000` (version 1, kind 0, client_features 0).
3. Server sets `WorldSession::_rwChannel` and answers `SMSG_RW_MESSAGE`: `01 00 00000000`
   (version 1, kind 0, server_features 0). Server.log gets one line, level Info, logger "server":
   `RW channel: HELLO from <account/character> (client features 0x0), answered with features 0x0`.
4. Client sends kind 1 for its prefixes after it sees the server's HELLO.
5. Server -> client kind 1 from `Player:SendRW` only for sessions with the flag; everyone else
   keeps the addon whisper (see the mod-ale section below).

A HELLO sent immediately on `SMSG_LOGIN_VERIFY_WORLD` is safe: the login handler finishes and
adds the player to the map in the same world pass, and queued client packets are only dispatched
in `WorldSession::Update` afterwards (`WorldSession.cpp:426` `STATUS_LOGGEDIN`, with the
`_player->IsInWorld()` gate at `:440`).

## What changed

### Core patch: `integrations/server/patches/core/S02-01-rw-channel.patch`

- `Server/Protocol/Opcodes.h:1346-1348`: `SMSG_RW_MESSAGE = 0x51F`,
  `CMSG_RW_MESSAGE = 0x520`, `NUM_MSG_TYPES = 0x521`.
- `Server/Protocol/Opcodes.cpp:1442-1443`: `SMSG_RW_MESSAGE` server handler (STATUS_NEVER) and
  `CMSG_RW_MESSAGE` as `DEFINE_HANDLER(..., STATUS_LOGGEDIN, PROCESS_THREADUNSAFE,
  &WorldSession::HandleRWMessageOpcode)`. The world-thread processing is what the ticket asked
  for; it matches `CMSG_MESSAGECHAT` (`Opcodes.cpp:280`).
- New `Server/Protocol/RWChannel.h`: the constants above and the format comment. Both the core
  handler and mod-ale include it, so there is one copy of the numbers.
- New `Handlers/RWChannelHandler.cpp:38-133`: `WorldSession::HandleRWMessageOpcode`. HELLO at
  line 63, MESSAGE at 89. MESSAGE reads the prefix with `ReadCString(false)` (line 97; addon
  data is not UTF-8 validated in `ChatHandler.cpp:254` either), the length at 111, and hands
  `prefix + '\t' + text` to `sScriptMgr->OnPlayerCanUseChat(player, CHAT_MSG_WHISPER,
  LANG_ADDON, addon, player)` at line 127.
- `WorldSession.h:426` `bool HasRWChannel() const`; `:939` the handler declaration; `:1306`
  `bool _rwChannel`. `WorldSession.cpp:141` initialises it false and `:807` clears it in
  `LogoutPlayer` (a new character session sends HELLO again).

Why the handler is in core, not mod-rustwrath: the opcode table stores
`WorldSession::*` member pointers (`Opcodes.cpp:76-97`, table initialized at 123) and the flag
is session-private state, so a module cannot own it without a new core dispatch hook. The ticket
allows this branch ("else a small RWChannelHandler.cpp in the core patch"). **No mod-rustwrath
file is needed and none was added**; the module loader stays as S01-01 left it.

Why no new script hook: the exact path a client addon whisper to itself takes is
`ChatHandler.cpp:421` -> `Player::Whisper` (`Player.cpp:9601`) ->
`sScriptMgr->OnPlayerCanUseChat(this, CHAT_MSG_WHISPER, language, _text, target)`
(`Player.cpp:9612`) -> mod-ale's override (`ALE_SC.cpp:666-672`) -> `ALE::OnChat`
(`PlayerHooks.cpp:535`) -> `ALE::OnAddonMessage` (`ServerHooks.cpp:33`), which pushes
`(sender, type=7, prefix, text, receiver)` after splitting at the first tab
(`ServerHooks.cpp:39-54`). Calling that same hook with `receiver = player` gives the Lua
handlers exactly what they already match: `CHAT_MSG_WHISPER` (7, `SharedDefines.h:3394`) and a
self target. `LANG_ADDON` is `SharedDefines.h:741`; the hook signature is `ScriptMgr.h:482`
and `PlayerScript.h:695`, dispatch in `PlayerScript.cpp:887-890`. The private-chat hook is in
ALE's enabled hook list (`ALE_SC.cpp:590`).

### mod-ale patch: `integrations/server/patches/mod-ale/S02-01-rw-channel.patch`

Depends on the core patch for `RWChannel.h`, the opcodes and `HasRWChannel()`; apply core
first.

- `src/LuaEngine/methods/PlayerMethods.h:3479-3483` `Player:HasRWChannel()` (bool, the session
  flag) and `:3498-3553` `Player:SendRW(prefix, text)` (bool sent):
  - with the channel: one `SMSG_RW_MESSAGE`, version 1, kind 1, prefix cstring, u32 length, raw
    text (lines 3514-3526);
  - without: builds the same `SMSG_MESSAGECHAT` packet `SendAddonMessage` builds
    (`PlayerMethods.h:3449-3471`) for the player to themself, but only if
    `len(prefix) + 1 + len(text) <= 255`; longer is logged (ALE_LOG_DEBUG) and dropped, and the
    method returns `false`.
  - invalid prefix (empty, over 64, contains NUL) or text over 8192: logged, returns false.
- `src/LuaEngine/LuaFunctions.cpp:734-735`: the two method names.

The docs are in the `/** ... */` form ALE generates docs from.

### RustWrath repo (this branch)

Lua senders now use the channel when the server has the method, whisper when it does not. The
shape is the same in all four files: `if player.SendRW then player:SendRW(PREFIX, line) ... else
SendAddonMessage(...)`; the C++ `SendRW` itself falls back before the client's HELLO, so the Lua
only chooses the method that exists.

- `integrations/ale/rw_native_bridge.lua:51-61` new `send(player, prefix, text)`;
  `send_rows` (89-95) now uses it, so `rw_native_send_row`, `rw_native_send_rows` and the
  notice go over the channel; the login cache-epoch lines use it at 262.
- `integrations/ale/rustwrath_forge.lua:380-388` `panel`.
- `integrations/ale/rustwrath_junk_bag.lua:98-106` `panel`.
- `integrations/ale/rustwrath_enchant_bottle.lua:304-313` `panel`.
- `integrations/ale/audit/junk_bag_test.lua:253-267`: the lupa lua52 fallback cases.

`integrations/ale/rustwrath_alchemy*.lua` were **not** touched, per the ticket. Lines that
would change later (same pattern):
- `rustwrath_alchemy.lua:755-757` (`panel`).
- `rustwrath_alchemy_w9_screen.lua:461-478` (`send_cfx`; the `SendAddonMessage` guard, the
  `CFX_CLEAR` line and the per-effect line).
Also not switched because the ticket did not list them, same one-line change each:
`rustwrath_souls.lua:210`, `rustwrath_souls_bolts.lua:60`, `rustwrath_sfx.lua:78`,
`rustwrath_test_crate.lua:355`. Until then they keep travelling as whispers; the server still
accepts them exactly as before.

## Checks

Not compiled and not run: no CMake, MSBuild, cl, cargo, worldserver or DB, per the rules. The
coordinator's build is the first compile.

Run:
- `python integrations/ale/audit/junk_bag_test.py`: 23 PASS, including the two new cases
  "SendRW present: the window uses the channel" and "SendRW absent: the window falls back to
  whispers". The older cases all exercise the whisper fallback because the mock has no
  `SendRW`.
- `python integrations/ale/audit/forge_test.py`: 19 PASS (the forge's panel now takes the
  fallback in the mock).
- lupa lua52 compile check (`load`) of the four changed Lua files: all OK.
- Both patches: `git apply --check --reverse` against their branches succeeds.
- Client: not touched (part B).

Not verified: C++ compilation, the packet actually arriving, the opcode table at runtime, the
Lua methods in a live ALE, and anything in game.

## Open questions and where the ticket did not fit the code

1. **"Unlimited-size" is not possible client -> server as the core stands.** Client packets are
   rejected above 10239 bytes by `ClientPktHeader::IsValidSize()` (`WorldSocket.h:63`). Our
   protocol limit is 8 KiB of text, so a 2 KB row (the acceptance case) is fine, and server ->
   client rows are only bounded by our 8 KiB. If phase 2 needs bigger client -> server records,
   the options are raising that socket limit (DoS-sensitive) or chunking on a reserved kind.
   I did not change the socket limit.
2. **The fallback does not split.** The ticket's "split into 255-byte-safe pieces" cannot work
   for structured records: the receiver parses each addon message as a whole row, so splitting a
   row makes two broken rows. `SendRW` therefore logs and drops a too-long fallback message
   instead of splitting (PlayerMethods.h:3529-3537). If chunking is wanted, it should be a
   protocol kind with a reassembly key, not a whisper split.
3. **Chat gates are bypassed on purpose.** The channel is not checked against
   `CONFIG_ADDON_CHANNEL`, the 2-hour play-time mute, the addon flood counter
   (`_addonMessageReceiveCount`) or `AddonChannelCommandHandler`; it is private to our client and
   runs on the world thread, like the ticket's "unthrottled". Say if a config gate is wanted.
4. **mod-rustwrath stayed empty** (see above). If the coordinator expected the loader here, it
   is not needed for this ticket.
5. **WorldSession layout.** Adding `bool _rwChannel` moves members after it. The rw_native
   CONTRACT does not name any WorldSession offset (checked `integrations/native/rw_native`), so
   no gate should break, but S01-09 re-validates the DLL against the new exe anyway.
6. **Feature bits are 0 both ways**; the client can ignore them. Kind 2-255 are unanswered.
7. **The private chat hook is shared.** Channel messages reach Lua through
   `PlayerScript::OnPlayerCanUseChat(..., Player*)`, so any future module override of that hook
   would also see them. Today mod-ale is the only implementer (`ALE_SC.cpp:666`). If that
   coupling becomes undesirable, the alternative is a dedicated core hook, which adds a virtual
   to `PlayerScript` (an ABI change) - the reason this patch avoids it.
8. The unknown-opcode log for a wrong version is debug under "network", which the live
   `worldserver.conf` does not show (`Logger.root=2`, `Logger.network` commented). Only the
   HELLO line is Info/"server" so it reaches Server.log; enable `Logger.network=5` when
   debugging drops.

## How to check in game after deploy

1. Coordinator: apply core patch, then mod-ale patch; build; copy the Lua files; restart.
2. Log in with the RustWrath client that sends HELLO (part B). Server.log should show, once:
   `RW channel: HELLO from ... answered with features 0x0`. A stock 3.3.5a client must log in
   and play, and Server.log must show no HELLO line for it.
3. Open the Anvil/forge, the Junk Bag and the Enchant Bottle menu (alchemy still whispers). They
   must behave as before; the server should now send `SMSG_RW_MESSAGE` instead of
   `SMSG_MESSAGECHAT` to that client (watch with a packet log if unsure).
4. Ask for a long row (for example `rw_native_send_row` with ~2 KB of text) and check the client
   receives it whole; a 300-byte row over the channel proves the 255 cap is gone.
5. Before the client sends HELLO (or with a stock client), the server must still send whispers:
   `SendRW` returns true through the fallback and the windows keep working.

## Coordinator change: the handshake goes over a whisper (2026-12-09)

Review found that a server without the channel closes the socket on any opcode past its table
(`WorldSocket.h:64` `IsValidOpcode`, checked in `ReadHeaderHandler`), so a client that sent
`CMSG_RW_MESSAGE` HELLO first would be disconnected on today's server. Now:

- The client sends its HELLO as an addon whisper to itself: `RWCHAN` TAB `HELLO` TAB `<features>`.
- `integrations/ale/rustwrath_rw_channel.lua` answers it with the new ALE method
  `Player:OpenRWChannel(features)`, which calls the new `WorldSession::OpenRWChannel` (sets the
  flag, logs the HELLO line, sends the `SMSG_RW_MESSAGE` HELLO). The CMSG HELLO path calls the same
  function and stays valid.
- On a server without the channel the method is missing, the script only swallows the line, and
  the client keeps whispering.
