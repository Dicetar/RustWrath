# Gossip menu: scroll and any number of options

Status: landed on main
Owner: Claude Code / Opus 5.5
Branch: fix/gossip-scroll
Issue: none
Next: owner builds the client and opens a long server menu (stone-lore NPC) to see it

## Why it broke (three causes)

1. **Engine scroll range never followed the child's content.** 12340 marks a scroll frame's range
   whenever a scrolled descendant shows, resizes or redraws (`CSimpleFrame::NotifyScrollParent`,
   decomp `Engine/Source/Frame/CSimpleFrame.cpp`, called from `OnFrameSizeChanged`, `OnLayerShow`,
   `NotifyDrawLayerChanged`; pin e67b6ffef). Ours marked only on `UpdateScrollChildRect`,
   `SetScrollChild` and the scroll frame's own resize. Stock `GossipFrameUpdate` never calls
   `UpdateScrollChildRect`, so the range and the bar stayed stale: the list overflowed and the
   bar/wheel had nothing to scroll. Every stock scroll window that relies on the notify had the
   same bug.
2. **Stock row pool is 32** (`NUMGOSSIPBUTTONS`); row 33 indexes a nil `GossipTitleButton` and
   raises, leaving the window half drawn.
3. **App refused option 17+**: `SelectGossipOption` kept the reference's 16-slot store check.

## What changed

- `crates/benilla-ui/src/script/scrollframe.rs`: the frame's update measures the scroll child's
  content box each update and marks the range when its width or height changes
  (`ScrollFrameState::seen_extent`). Deviation, documented: a descendant that only moves and
  stretches the box also marks.
- `crates/benilla-app/assets/ui/FrameXMLFixes.xml`: wraps `GossipFrameUpdate` to grow the row pool
  to the menu's rows (quests + their spacer rows + options) with the stock template and anchor
  chain, then runs the stock update unchanged. No separate window was needed.
- `crates/benilla-app/src/ui_gossip/verbs.rs`: every option the message carried is selectable
  (deviation from the 16-slot store). The Wrath parser was already uncapped.
- Tests: `shipped_gossip_frame_holds_and_scrolls_a_hundred_options` (panel_tests: 100 options, a
  wrapped long label, range = content overhang, bar max, wheel, bar to the end, click on row 100
  selects 100); verb test for slot 100's wire index; two engine scrollframe tests updated from
  "a child's resize marks nothing" to the decomp's behaviour.

## Checks

- rustfmt on the touched files. No Cargo run locally (owner rule).
- CI run 48447362013 (main 4d3a88be5, contains this change): compiles; benilla-app 7025 passed,
  including the slot-100 verb test; all benilla-ui scrollframe tests pass with the updated two.
  The run is red only on 7 `script::quest_log` tests from another task (94f443598).
- CI has no game data (`WOW_DATA` empty), so `shipped_gossip_frame_holds_and_scrolls_a_hundred_options`
  and the other stock-FrameXML panel tests return early there: it is unrun. Run it locally with
  game data: `cargo test -p benilla-app shipped_gossip_frame_holds`.
- Not seen in game: needs the owner's client build.

## Follow-up fixes (same day)

- Main's 7 red `script::quest_log` tests: their `is_complete` helper used `select`, which the
  1.12 target's Lua 5.0 lacks; it now reads a table.
- The 100-option panel test now builds the 3.3.5 VM (`UiTarget::Wrath335`): `UiScript::new()`
  is the 1.12 VM, which has neither `select` nor the `GetNumGossip*` counts the stock 3.3.5
  GossipFrame.lua calls. The older gossip panel tests in that file still use `UiScript::new()`
  and are probably broken the same way; CI skips all of them (no game data).

## Polish rounds (2026-12-10)

- Since fe05fa53f the player-facing menu on Wrath is RustWrath's own window (`Gossip.xml`, the
  gossip-features task), which unregisters the stock frame's GOSSIP_SHOW. This task's stock
  row-pool growth is now a fallback; the option-17+ select and the engine scroll-range mark
  still serve that window and every stock scroll window.
- Handed to gossip-features: that window's row labels have no authored width or height, so a
  long label is laid out on one line past its fixed-height row (our engine wraps only an authored
  width, `types.rs` `wrap_width`).
- The engine change added a `ScrollFrameState` field: it needs a client rebuild, not a hot patch.

## Server-side note

AzerothCore's `GossipMenu::AddMenuItem` asserts on more than `GOSSIP_MAX_MENU_ITEMS` (32) items.
The ALE menus already page under it (`rustwrath_weapon_skills.lua` `OPTION_PAGE = 20`, the
bounty board's pages), so nothing trips it. Showing more per page would need that limit raised in
C++ in a planned server batch; the client now holds any number.
