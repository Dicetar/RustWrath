# Interface rewrite, step 0: the kit and the style sheet

Status: landed on main; waiting for the owner to look at `/rwstyle`
Owner: Claude Code / Fable 5.2
Branch: feat/ember-ui
Issue: none
Next: the owner builds the client, types `/rwstyle`, and accepts or changes the look. Step 1
(RustWrath's own windows on the kit, and a light repaint of the stock windows) starts only after
that.

Design: `docs/superpowers/specs/2026-12-10-ui-rewrite-design.md` (approved by the owner
2026-12-10). Plan: `docs/superpowers/plans/2026-12-10-ui-rewrite-step-0-kit.md`. The owner's 16
reference screenshots are outside the repo, at `D:\Projects\wow\docs\ui-reference-2026-12-10\`.

## What landed

- `crates/benilla-app/assets/ui/RwKit.xml`: the global table `RW`. Theme (`RW.theme`: colours,
  fonts, install textures by name), settings as CVars (`RW.Load`, `RW.Save`, names `rwUi_<key>`),
  `RW.Panel`, `RW.Text`, `RW.Window` (drag, resize, scale, saved place, pulled back on screen at
  every show, Escape closes), the controls (`Button`, `Check`, `Slider`, `Stepper`, `Dropdown`,
  `Search`, `Tabs`, `Section`, `Slot`, `Bar`), `RW.List` (pooled rows, wheel, bar, search query),
  `RW.Replace` and `RW.Guard` (the stock switch and the error fallback), and `RW.Hud` (a
  registered element keeps its place; `/rwedit` shows boxes that drag them).
- `crates/benilla-app/assets/ui/RwStyle.xml`: `/rwstyle`, a window with one of everything on
  three tabs (Controls, List with 500 rows, Parchment), a window-scale slider, a reset button and
  a sample HUD element.
- `layer.toc`, `manifest::WRATH_LAYER` and its test list: the two files, after
  `BackdropCompat.xml` and before every RustWrath window.
- `shipped_xml_tests.rs`: `the_kit_and_style_sheet_load_on_wrath` (data-gated).

Nothing existing is restyled yet, and the kit touches no stock frame at load.

## What the owner looks at

1. Build the client (two new layer files, so `/reload` alone is not enough the first time).
2. `/rwstyle`. Judge: the panel (stone ground, metal frame, bronze line), the title bar and the
   round medallion at the top-left corner, gold labels on dark, the red and grey buttons, the tick
   box, slider, stepper, dropdown and search box, the slots and bars, the list tab, and the
   parchment tab.
3. Drag the title bar, drag the bottom-right corner, move the Window scale slider, press Reset
   window. Close and reopen: it comes back where it was.
4. Press Sample HUD element, then `/rwedit`: drag the box, `/rwedit` again.

Where art from the install did not load, a flat colour shows instead (the parchment tab says how
to tell). The texture names are in `RW.theme.tex` and the colours in `RW.theme.color`; both are
edited in `RwKit.xml` and picked up by `/reload`.

## Checks

- Both files parse as XML and compile as Lua 5.1 (lupa `lua51`).
- A stubbed-frame run in lupa (scratch, not committed) passed: texture fallback to a solid
  colour; a saved window place off screen pulled back; garbage saved state giving the defaults;
  size and scale caps; a replacement that raises handing the event to the stock frame once, with
  one chat line, and the stock frame handling later events; the stock switch; a list with 0 and
  with 10 000 rows keeping 10 row frames; every control driving its value; the HUD place capped
  and reset; `/rwstyle` toggling and listing its eight sections.
- The new files pass what `the_layer_speaks_the_1_12_dialect` reads (no handler bodies, no
  `BLIZZARD`, no `SetDrawLayer`, no colour state textures), by reading the test.
- rustfmt on the two Rust files.
- No Cargo run (owner rule). The new Rust test is data-gated, so CI skips it: unrun. Run locally:
  `cargo test -p benilla-app the_kit_and_style_sheet`.
- Not seen in the client: the look itself is unjudged until the owner opens `/rwstyle`.

## Known limits

- `the_layer_does_not_grow` (ignored, already failing on main) is not updated: it has not listed
  the layer's files since `ServerPanel.xml`.
- The grain, ring, tick, knob, grip, search-glass and parchment textures are named from memory of
  the 3.3.5a install and were not checked against it; each has a solid-colour fallback.
- Fonts are the stock UI face throughout; the reference's heading face is close to it.

## CI

- Run 48603482460 (main f1a386c4e, this change): cancelled by a newer main push, not failed.
- Run 48605785498 (main 60d6a28ba, which contains f1a386c4e): success, the `windows` job
  compiles and its tests pass. The kit's own test is data-gated, so skipped there.

## Depth pass (owner: "it looks too flat", 2026-12-10)

- `RwKit.xml` only, so `/reload` picks it up in the dev build. Every panel and control is now lit
  from the top-left: panels are a top-to-bottom gradient in a bevelled metal band with a lit
  bronze line, corner studs, an inner shadow and a drop shadow on the world; the title bar is lit
  and casts a shadow on the content; fields, slots, the slider groove and insets are sunken;
  buttons, tabs and section headers are raised with a shine; list rows are striped and the picked
  row is a gold bar fading to the right.
- Where the install's art loads, it is used: the glossy panel button (desaturated for the grey
  button), the close button, the tick-box frame, the status-bar fill and the row and slot
  highlights. Each still has a drawn fallback.
- Checks: the lupa run passes on both paths (art loading, and art missing). Not seen in the client.
