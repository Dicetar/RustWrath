# Gossip window: RustWrath's own NPC menu window

Status: landed on main
Owner: Claude Code / Opus 5.5
Branch: feat/gossip-window
Issue: none
Next: owner builds the client and opens an NPC menu (weapon skill stones) to see it

Design agreed with the owner 2026-12-10 (brainstorm session; full note in the side-session notes,
`gossip-menu-features.md`). Step B of that design: a RustWrath window replaces the stock
`GossipFrame` on the Wrath target and reads the same gossip verbs. Step C (server-sent per-option
extras over addon whispers) is later.

## Plan

1. `crates/benilla-app/assets/ui/Gossip.xml` (new, one `<Script>`, closures that read neither
   `this` nor `self`, built like `ServerPanel.xml`):
   - Takeover: unregister `GOSSIP_SHOW`/`GOSSIP_CLOSED` from stock `GossipFrame`; our frame
     `RustWrathGossipFrame` (a `UIPanelWindows` left panel, like the stock one) handles them,
     keeping the stock single-non-gossip-option shortcut (`ForceGossip`) and `CloseGossip` on hide.
   - Model: quests (available then active) and options from the stock verbs; labels shaped
     `-- Text --` become foldable, unclickable headers; every real row keeps the server's index.
   - Faux-scrolled row pool sized to the window height; window height drag-resizable (width fixed
     at the panel width); font size (A-/A+) and compact/roomy spacing buttons in the header; saved
     in CVars `rwGossipFontSize`, `rwGossipRoomy`, `rwGossipHeight` (`RegisterCVar`).
   - Search box filtering rows by plain, case-insensitive substring of the colour-stripped label;
     "N options" / "M of N" count.
   - Numbers 1-9 on the first nine clickable rows on screen; keys 1-9 (and numpad) pick them only
     while the mouse is over the window (override bindings on hover, cleared on leave/hide).
   - Dead-click: after a select, if within 1 s no gossip/window/chat/addon/error/cast/money/bag event
     arrives, the row is marked "(no response)" and a chat line names NPC, index and label.
   - Per-menu memory (session): scroll offset and folded headers, keyed by NPC name + greeting.
   - Debug/test surface: `RustWrathGossip_View()`, `RustWrathGossip_SetFilter(text)`,
     `RustWrathGossip_ClickRow(n)`, `RustWrathGossip_Key(n)`.
2. `layer.toc` row and `manifest.rs` `WRATH_LAYER` entry (and its test list).
3. Test `the_gossip_window_replaces_the_stock_one` in `shipped_xml_tests.rs` (data-gated like its
   neighbours): loads the default UI, pushes a menu with headers, fires `GOSSIP_SHOW`, checks the
   view, the filter, a fold, a click's selected index, and the stock frame stays hidden.

## Status

Built as planned (items 1-3). Deviations from the design note:
- The dead-click report goes to the chat frame, not `/errors`: `ScriptLogFrame.xml` is not in
  `WRATH_LAYER`, so the Wrath client has no `/errors` window.
- Settings live in the window (A-, A+, Compact/Roomy buttons), not in `BenillaOptionsFrame`, which is
  also 1.12-only. CVars `rwGossipFontSize` (11-20, default 14), `rwGossipRoomy`, `rwGossipHeight`
  (320-1000, default 512).
- Per-menu memory is keyed by NPC name + greeting (the client sees no menu id); the search text is
  kept while the same menu re-opens and cleared for a new one.
- Rows are one line (a label too long for the row is clipped); hovering shows the whole label.

## Checks

- Lua: compiles as Lua 5.1 (lupa `lua51`), and `Gossip.xml` parses as XML.
- A stubbed-frame run of the script in lupa (scratch, not committed) gave exactly the views and
  selects `the_gossip_window_replaces_the_stock_one` asserts: list, click → slot 3, key 2 → slot 2,
  key 1 → available quest 1, header fold, search "QUICK" → "1 of 4", lone vendor → select 1, and a
  1 s silent click → `;dead`.
- rustfmt on the touched Rust files.
- CI 48521431909 (main 9a353f465, this change merged): red before any test ran, on `benilla-souls` compile errors from the weapon-skills commits (catalyst.rs:522 private `yaw_dir`, server.rs:778 `Hand` not Display). benilla-app itself was checked with no error from this change; its tests did not run. Reported to the weapon-skills session.
- No Cargo run (owner rule). The new test is data-gated (`wow_data_or_skip!`) like its
  neighbours, so CI skips it: unrun. Run locally: `cargo test -p benilla-app the_gossip_window`.
- Not seen in game: needs the owner's client build.

## Found in passing (not fixed here)

- `FrameXMLFixes.xml` and `ScrollTemplates.xml` are not in `WRATH_LAYER`, so on the Wrath client
  the gossip scroll fix's row-pool growth never loads (moot now: this window replaces the stock
  one), and `ServerPanel.xml`'s mouse wheel calls `BenillaFauxScrollFrame_OnMouseWheel`, which is
  nil there: wheeling over a server panel raises a script error.
- Buff tooltips show placeholder text instead of time remaining (owner report).

## Polish pass (feat/gossip-polish)

- Gossip window: the wheel scrolls from anywhere over the window (stock `FauxScrollFrame_Update`
  hides the scroll frame when every row fits, so a wheel handler on it alone goes dead), and stops
  at the last full page; a clicked row shows `...` until an answer comes (another unit's cast no
  longer counts as one); a greeting over 320 characters is cut at a word with `(more)` and shows
  in full on hover, so the list keeps its room.
- `ServerPanel.xml`, two Wrath bugs from "Found in passing": the wheel called
  `BenillaFauxScrollFrame_OnMouseWheel`, nil on Wrath (`ScrollTemplates.xml` is 1.12-only), and now
  steps the bar one row a notch itself; its rows were children of the scroll frame, which
  `FauxScrollFrame_Update` hides when every row fits, so a short panel drew no rows. They are now
  children of the window, anchored as before.
- Checks: both files compile as Lua 5.1 (lupa) and parse as XML; the stubbed run gives the same
  views as before, plus `...` while waiting and its removal on a chat answer. No Cargo; not seen
  in game.
- CI 48523573190 (main 5fdf67340, this pass merged): compiles; tests pass (benilla-app; the gossip window test is data-gated, so skipped there).

## Semi-final audit (2026-12-10)

- Server menus checked: every ALE gossip (weapon skills and stone-lore, movesets, Nightfall,
  bounties, enchant bottle, alchemy bargains). Their inert info rows (Nightfall `PAGE_NOP`,
  bottle header, bounty "nothing") all re-send the menu or close it, so they never read as
  "(no response)". No label starts with `--`, so nothing becomes a header by accident. Pages stay
  at 20-30 rows (server cap 32).
- Fixed: the list re-draws once its room is known (greeting measured, scroll frame possibly hidden),
  instead of relying on OnSizeChanged; a drag-resize never leaves the bottom off screen; the A-,
  A+ and spacing buttons have tooltips (the spacing one names the corner grip).
- Deploy: client UI only. A dev (dx) build reads `assets/ui` from the source tree, so a UI reload or
  client restart shows it; a player build embeds it and needs a rebuild. No server Lua changed.
- Still rough: rows are one line (long labels clip; full text on hover); the per-menu memory keys
  on NPC name + greeting; item and player-script menus show no portrait; nothing seen in game yet.

## Polish round 1 (2026-12-10)

- Dead players: the window's panel entry now copies the stock GossipFrame's and always carries
  `whileDead`; without it `ShowUIPanel` refuses the dead, so a ghost's spirit-healer menu opened and
  closed at once.
- More answers count for the click check: battlemaster list, guild and arena registrars, arena
  charter vendor, a teleport or zone change, resurrection.
- Unseen: everything in game. Edge cases reviewed in source: relog and reload (menu memory is
  per session; the look survives in CVars), mounted and grouped (nothing differs), full bags
  (a buy's error message is an answer).

## Polish round 2 (2026-12-10)

- Logs: `benilla-config/Logs/FrameXML.log` (client loads at 18:26 and 19:52) has no Gossip or Server
  Panel errors. No other thread changed the gossip code; the UI kit (e3aa3672b, 9082d80f8) dresses
  the window (`RW.Dress`, `RW.Chrome`, `RW.Field`): its title bar and corner portrait clear the
  look buttons and the greeting, so the layout holds.
- Text: the dead-click line now reads `Gossip: <NPC> did not answer "<label>" (option N).` (it said
  "to available 1" for a quest row); the "Search" hint hides while the box has the cursor.

## Long labels (round 3 follow-up, reported by the gossip-scroll session)

- A row's label had only LEFT/RIGHT anchors and no authored size, so the engine measured it on one
  line (no `wrap_width`) and a long label (weapon-skill stones, ~60 characters) ran past the row.
  Each label now has an authored width (`WIDTH - 112`) and the row's height at every render, which
  arms the stock ellipsis truncate (`ui_text` gate `0x771ec0`: width plus height): one line, cut
  with an ellipsis, the whole label in the row's tooltip.
- The "..." (waiting) and "(no response)" marks now lead the label, so the ellipsis cannot hide
  them.
