# S02-07 server-driven panels

Status: written; the two lupa suites are green; **not compiled and not run** in a client or on a
server (no cargo, no worldserver, no client). Left uncommitted in
`D:/Projects/wow/worktrees/s02-07-server-driven-panels` on branch
`feat/s02-07-server-driven-panels`, as the task rules ask; the coordinator reviews and commits.

Ticket: `S02-07` in `.scratch/project-b/issues/S02-02-to-07-server-roadmap.md`. Rules: S01-00.
Builds on S02-01's channel: `.scratch/project-b/handoffs/2026-12-09-S02-01-rw-channel-client.md`
and `...-server.md`.

## The record schema

One generic window in the client draws records the server sends under the addon prefix
`RWPANEL`, over the RustWrath channel when it is open, as an addon whisper to the player
otherwise (S02-01). Every record is one message, TAB-separated; values are text with TAB, CR and
LF replaced by spaces, so a field never splits.

Server -> client:

    OPEN   <panel_id> <title>
    ROW    <panel_id> <row_id> <kind> [fields]    one row; between OPEN and END it is the listing
    UPDATE <panel_id> <row_id> <kind> [fields]    replace one row after END
    END    <panel_id>                            the listing is complete: rows not resent are dropped
    CLOSE  <panel_id>

Client -> server:

    CLICK  <panel_id> <row_id> <button_id>        row_id 0 is the window itself (button "close")
    HELLO                                        at world entry: resend the panels still open

Row kinds (the display text is last, so a cut line keeps the ids):

    text    <text>
    icon    <texture> <text>
    item    <entry> <button_id|empty> <text>      an item link row; clickable when it has a button id
    button  <button_id> <texture|empty> <text>

Size and chunking: one record is one message, so a long list is many `ROW` messages reassembled
by the client on `(panel_id, row_id)` until `END`; nothing ever splits a record. The server
caps a row's text at 1024 bytes (`MAX_TEXT`), far under the channel's 8 KiB text limit
(`RWChannel::MaxMessageSize`, S02-01). On the whisper lane the whole line is cut to the stock
255-byte addon cap, at a UTF-8 boundary; the ids come first, so only display text can be lost.
One `Show` sends at most 500 rows (`MAX_ROWS`) and logs when it cuts.

Semantics: `OPEN` clears the panel and shows the window; `ROW`s fill it; `END` drops rows not
resent (a re-`OPEN` is a full refresh). `UPDATE` changes one row after `END`. `CLOSE` hides it.
The window's X and Escape hide it and send `CLICK ... 0 close` once; a server `CLOSE` does not
echo a click back.

## Deviation from the ticket: a text record family, not binary kind 2

The ticket says "a generic channel record family (phase 2 kinds)". This implementation carries the
records as RW channel **MESSAGE text** (kind 1) under the `RWPANEL` prefix, not as a binary kind 2
record: the existing S02-01 path already delivers MESSAGE text to Lua as an addon message, so the
whole family works without a new core packet parser, a new mod-ale sender or a new protocol
decoder, and a stock server without the channel still gets it over whispers. The field grammar is
typed (kind + fixed field order per row kind) and versionless in the same way a binary record
would be; a later kind 2 envelope can wrap the same text payload without touching the panel
definitions. The cost is a few bytes of field names per record and the 8 KiB text limit per
record, which the chunking above already respects. If the coordinator wants the binary envelope
now, that is a core + protocol + ALE sender change on top of this, not a rewrite of the panel.

## Files and functions

RustWrath repo (this worktree):

- `integrations/ale/rustwrath_server_panel.lua` (new): the server helper.
  - `RustWrathPanel.Define(id, def)` - `def = { title, rows, on_click, on_close }`; `rows` is a
    list or a `function(player)` returning one.
  - `RustWrathPanel.Show(player, id)`, `.Update(player, id, row)`, `.Close(player, id)`,
    `.IsOpen(player, id)`.
  - Internal: `send` (channel via `player.SendRW`, else `SendAddonMessage` whisper to self),
    `row_record`, `rows_of`, `clean` (field sanitising), `cut_utf8`, `on_addon` (HELLO/CLICK),
    `on_click` (button dispatch, `close` handling, pcall around the callbacks). The open set is
    per player guid and forgotten at login/logout.
  - `.rwpanel` opens a demo panel with every row kind (Update row 1, Done); its `on_click` lines
    are the demo's, a real panel defines its own.
- `crates/benilla-app/assets/ui/ServerPanel.xml` (new): the one generic window
  (`RustWrathServerPanelFrame`, 440x360, movable, `UISpecialFrames`, a `FauxScrollFrameTemplate`
  list of 14 row buttons, the X).
  - The model `S.panels` / `S.active`; `split`, `panel_for`, `parse_row`, `handle` (the record
    parser), `row_view`, `icon_of`.
  - Globals: `RustWrathServerPanel_Render()` (draw the pooled rows), `RustWrathServerPanel_Click(row_id, button_id)`
    (send `CLICK`), `RustWrathServerPanel_View()` (the model as text, for tests and a live debug).
  - The `CHAT_MSG_ADDON`/`PLAYER_ENTERING_WORLD` listener; item rows get a hyperlink tooltip and
    an OnUpdate retry for icons still missing from the item cache.
- `crates/benilla-app/assets/ui/layer.toc`: `ServerPanel.xml`, after `Forge.xml`.
- `crates/benilla-app/src/ui_script/manifest.rs`: `ServerPanel.xml` in `WRATH_LAYER`, and in the
  array `wrath_layer_is_the_bottle_panel_and_in_the_manifest` asserts.
- `crates/benilla-app/src/wrath.rs`: **the one Rust change** - `RWPANEL` added to
  `rw_addon_line`'s prefix list so the client's `CLICK`/HELLO records take the channel too (they
  work as whispers without it), plus one row in `only_rustwrath_addon_prefixes_take_the_channel`.
  No protocol change: records are channel MESSAGE text (kind 1), which the existing path already
  delivers to Lua as `CHAT_MSG_ADDON`.
- Tests: `integrations/ale/audit/server_panel_test.lua` + `server_panel_test.py` (the server
  helper, 29 cases), `integrations/ale/audit/server_panel_ui_test.py` (ServerPanel.xml's Lua
  against a WoW API mock, 18 cases).

Proof port: the Junk Bag's sell list is S02-06's area, so the demo is a vendor stock list
(`vendor_demo` in `server_panel_test.lua`): dynamic rows from the stock, one item row per line
with a Buy button, a row `UPDATE` after a buy, and a Done button. It is test code, not a
production window; `.rwpanel` is the in-game smoke test.

## What was not compiled or run

- No cargo, cmake, msbuild, cl, make, worldserver, client or DB. **The Rust edits are
  uncompiled** - `RWPANEL` in `wrath.rs` and the manifest list are only `rustfmt --check`ed
  (both touched files pass `rustfmt --edition 2021 --check`). CI's Windows job is the first
  compile.
- The XML has been loaded only by the lupa mock, not by the real UI VM; `FauxScrollFrameTemplate`,
  `UIPanelCloseButton`, `SetBackdrop` (BackdropCompat), `UISpecialFrames` and the wheel path are
  stock but unexercised here.
- The server Lua has been loaded only in lupa 5.2 with mocked ALE functions, not in ALE.
- Nothing was checked in game: no channel handshake, no records over the wire, no window.

Run:

    python integrations/ale/audit/server_panel_test.py
    python integrations/ale/audit/server_panel_ui_test.py

Result: 29 PASS / 0 FAIL and 18 PASS / 0 FAIL. `ServerPanel.xml` also parses as XML.

## Open questions

1. **The prefix list.** `RWPANEL` was added to `rw_addon_line` so clicks use the channel; without
   it they still arrive over the whisper lane. If the coordinator wants zero Rust changes, the
   one-line edit (and its test row) can be dropped and the feature still works, slower.
2. **The open set is memory only.** A server restart forgets open panels (the client keeps a stale
   window until it closes it); a persistence table would fix it if panels ever outlive a restart.
3. **`on_close` fires only for a client close.** `RustWrathPanel.Close` does not call it (the
   server is the one closing). Say if the callback should run either way.
4. **Rows are one line.** Long text is clipped by width; the tooltip shows all. Wrapping needs
   variable row heights.
5. **The channel lane truncates at `MAX_TEXT` bytes without a UTF-8 boundary check** (the whisper
   lane cuts at one). A mid-character cut only costs one replacement glyph on the client.
6. **No scrolling wheel on the window itself**, only on the list; a mouse over the row list scrolls.
7. **Next real port.** Nothing in production uses the generic panel yet. A vendor window, a quest
   board or the Junk Bag's sell list (S02-06) are the obvious first ones once their owners agree on
   the file.

## How to check in game after deploy

1. Copy `rustwrath_server_panel.lua` into the server's `run/lua_scripts`, `.reload ALE`; the log
   shows `[rustwrath_server_panel] loaded`.
2. Build the client with `ServerPanel.xml` in the layer (CI + the owner's build), log in.
3. Type `.rwpanel`: the window opens with a text row, an icon row, an item link row, an Update
   button and Done. Hover the item row (tooltip), click Update (row 1 changes), click Done (window
   closes).
4. Click the X or press Escape: the window hides, and the server should receive
   `CLICK <id> 0 close` (no error line in the log).
5. `/reload`: the window is gone; at world entry the client sends `HELLO` and the server resends
   any panel still open.
6. With a stock server (no channel), step 3 must still work over whispers, and a row longer than
   ~240 bytes is cut rather than dropped.
