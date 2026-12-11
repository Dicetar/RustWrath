# Interface rewrite, step 2b: the options window's own pages, and the pet control bar

Status: landed on main; waiting for the owner to `/reload` and look
Owner: Claude Code / Opus 5.5
Branch: feat/options-second-pass (pushed as HEAD:main only)
Next: the owner builds the client (one new layer file, `RwPetBar.xml`) and looks at the options
pages and the pet bar below. Then Video, Sound and Key Bindings inside the options window, or
step 3 (HUD and Edit Mode), which is where moving and scaling the pet bar belongs.

Follows `2026-12-10-ui-rewrite-step-2-options.md` (the first pass). Design:
`docs/superpowers/specs/2026-12-10-ui-rewrite-design.md`, step 2.

## What landed

`crates/benilla-app/assets/ui/RwOptions.xml` only (an existing file: `/reload` picks it up, no
client build needed), and its test.

- **Our own pages for every stock Gameplay page**, Action Bars first: one scrolling column, label
  at the left, the kit's control at the right (`RW.Check`, `RW.Slider`, `RW.Dropdown`,
  `RW.Button`), a heading and the stock page's sub-text on top, a header strip where the stock
  page has a labelled box (Names, Combat "enemy cast bars") or where we added one (Action Bars:
  "Extra action bars", "Behaviour"). Indented rows are the ones another tick enables (Right
  ActionBar 2 under Right ActionBar) or that sit in a box. A disabled stock control shows dim and
  does nothing. Hovering a row shows the stock tooltip.
  Pages: Action Bars, Controls, Combat, Display, Camera, Mouse, Quests (Objectives), Social,
  Names, Floating Combat Text, Status Text, Unit Frames, Buffs and Debuffs, Features, Battle.net,
  Help (with its Reset Tutorials button). Not ours: Languages (its locale list is built at run
  time) and every addon page; those are the frames themselves, as before.
- **How a row applies a change:** it drives the stock control, never the setting behind it. A
  tick calls the stock tick box's `Click()`: its stock `OnClick` runs
  (`InterfaceOptionsPanel_CheckButton_OnClick`: the CVar or the uvar, the `setFunc`, the
  dependents). For Action Bars that is `InterfaceOptions_UpdateMultiActionBars`:
  `SetActionBarToggles`, `MultiActionBar_Update`, `UIParent_ManageFramePositions`, and for
  Always Show `MultiActionBar_UpdateGridVisibility` first. A slider sets the stock slider's value
  (its `SetValue` override or its `OnValueChanged` applies it). A dropdown calls the stock
  dropdown's `SetValue`, which is all the stock menu item does (`X_OnClick(self)` is
  `X:SetValue(self.value)` for every one; read from `InterfaceOptionsPanels.lua`). The lists the
  dropdowns offer are copied from the stock `_Initialize` functions.
- So applying, saving, reading back at open (each page's `refresh`), Defaults (the page's
  `default`, which is the stock defaults: bars "0", the CVars' `GetCVarDefault`) and closing (each
  page's `okay`) are the stock page's own. The bar toggles survive `/reload` as the stock ones do:
  `SetActionBarToggles` sends `CMSG_SET_ACTIONBAR_TOGGLES`, the rest are CVars.
- **Fallbacks:**
  - a "Stock page" button in the bottom row swaps the shown page for its stock page (and back)
    for the session;
  - `rwUi_stock_option_pages = 1` (a tick on the RustWrath page) shows every stock page, at once;
  - an error while one of our pages builds or applies a change shows its stock page until
    `/reload` and prints one chat line through `RW.Say`;
  - `rwUi_stock_options = 1` (at `/reload`) and the open-error fallback are as before.
- **RustWrath page** in the tree (its own header, above System): ticks for `rwUi_repaint`,
  `rwUi_stock_options`, `rwUi_stock_character`, `rwUi_stock_petbar`, `rwUi_stock_option_pages`, a
  note that the first four apply at `/reload`, and a Reload button. Defaults resets the five.
- **Search** indexes our rows' labels (the stock controls' own labels; a dropdown's `Label`, no
  longer its value text), Help's Reset Tutorials row and the RustWrath page's rows. A result opens
  the page, scrolls our row into view and boxes it in gold.
- `RustWrathOptions_Show(page)` (frame, global name, tree name or "RustWrath") and
  `RustWrathOptions_Rows()` ("label = value", "[header]", "(off)") for the test and `/run` checks.
- Test `the_options_window_replaces_the_stock_one`: the first Gameplay page is ours; Action Bars
  has the two headers and seven value rows; the stock page stays hidden.

The pick-up key is not on the stock Action Bars page in 3.3.5a (it is not in
`InterfaceOptionsPanels.xml` at all), so there is no row for it.

## The pet control bar (the owner asked for it next, 2026-12-11)

`crates/benilla-app/assets/ui/RwPetBar.xml`, a new layer file (`layer.toc`,
`manifest::WRATH_LAYER` and its test list), so it needs a client build.

- The stock pet action bar in the kit's look. The ten stock `PetActionButton`s are secure and stay
  exactly as they are, with their stock scripts (click, autocast, drag, cooldown, hotkey, the
  attack flash), in the stock `PetActionBarFrame`, which the stock code still shows, hides, slides
  and places. Nothing touches a protected frame; the file only draws: a plate on the kit's
  floating panel behind the bar, a sunken slot with a bronze edge behind each of the ten buttons
  (an empty slot reads as a slot), the stock bar art and the stock quick-slot ring set
  transparent, the icons cropped. `PetActionBar_Update` sets the ring's file again each update,
  so a `hooksecurefunc` clears it again after.
- `rwUi_stock_petbar = 1` keeps the stock look (at `/reload`); the RustWrath options page has the
  tick "Use the stock pet bar". An error while it dresses the bar, or in the hook, puts the stock
  look back for the session and prints one chat line.
- Not in this pass: moving and scaling the bar. The stock code re-anchors `PetActionBarFrame` on
  every slide and in `UIParent_ManageFramePositions`, and a frame holding secure buttons cannot be
  moved from our code in combat; that is Edit Mode's job (step 3), likely by re-parenting the
  buttons out of combat into a mover with a state driver for visibility.
- `RustWrathPetBar_View()` ("kit" or "stock", then each ring's alpha) and the data-gated Rust test
  `the_pet_bar_wears_the_kit`.

Owner check: build, summon a pet (or a hunter's or warlock's): the bar sits where the stock one
does, on a dark plate, each button in a bronze-edged slot, no round stock rings; click, autocast
(right click), drag and hotkeys work as before; the Attack button still flashes. Tick "Use the
stock pet bar" on the RustWrath options page and `/reload`: the stock bar is back.

## What the owner looks at

`/reload` (or Escape > Interface; `/rwoptions` toggles the window).

1. **Action Bars** in the tree: two headers, seven rows. Tick Bottom Left ActionBar: the bar
   appears at once. Tick Right ActionBar, then Right ActionBar 2 (dim until Right is on). Untick
   Lock ActionBars, tick Always Show ActionBars (empty slots show). `/reload`: all kept.
   Defaults: the extra bars go, lock is back on.
2. **Stock page** button (bottom row) on Action Bars: the stock page shows; again: ours.
3. Click through the other Gameplay pages. Camera and Mouse have sliders; Controls, Combat,
   Display, Social, Floating Combat Text, Camera and Mouse have dropdowns. Change one of each and
   check it took (camera distance, mouse look speed, the auto-loot key).
4. Search `lock`: the Action Bars row; click it: the page opens with the row boxed in gold.
5. **RustWrath** in the tree: the five ticks, the note, Reload.

Most likely to be off, since none of it was seen: row spacing and label widths; how the RW.Check
box sits with an empty label; the dropdown pop-up's strata over the window; any stock string
that is longer than the 323 px the label gets (it wraps onto two lines).

## Unverified

- Nothing was run in the client (owner rule). Whether benilla's scripted `CheckButton:Click()`
  fires the stock `OnClick` on a hidden tick box is read from `button.rs` (`Click`, `0x7826c0`,
  "the physical click's path, toggle and OnClick alike"), not seen.
- The Rust test is data-gated; CI skips it. Run locally:
  `cargo test -p benilla-app the_options_window`.

## Checks

- Every `<Script>` in `assets/ui` compiles as Lua 5.1 (lupa `lua51`); `RwOptions.xml` parses.
- A lupa run that loads the **real** stock `OptionsPanelTemplates.lua` and
  `InterfaceOptionsPanels.lua` (extracted read-only from the install into the session scratchpad,
  not the repo) and builds all 15 stock panels from the stock `InterfaceOptionsPanels.xml` with a
  small loader, then `RwKit.xml` and `RwOptions.xml`:
  - Action Bars rows read the stock state (Right ActionBar 2 off and disabled at first);
  - ticking rows calls `SetActionBarToggles` with "1"s, then `MultiActionBar_Update` and
    `UIParent_ManageFramePositions`, sets `SHOW_MULTI_ACTIONBAR_n`, enables Right ActionBar 2
    once Right is on, sets `lockActionBars`, `alwaysShowActionBars` (grid update first),
    `secureAbilityToggle`;
  - Defaults restores the stock defaults and the rows read them back;
  - every Gameplay page builds as ours; the camera slider and the camera style dropdown set
    their CVars through the stock controls;
  - search finds a row label and a RustWrath page row and opens the page;
  - the Stock page button swaps both ways, the stock page parented into our container;
  - an apply error and a build error each fall back to the stock page with one chat line.
- The first pass's stubbed check still passes (tree with the RustWrath rows).
- Pet bar, stubbed lupa run: dressed (plate in the stock bar, stock buttons keep their parent,
  rings transparent, icons cropped), the rings cleared again after a stock update; the switch
  keeps the stock look; an error part-way puts the stock look back with one chat line.
- rustfmt on the two Rust files. No Cargo run (owner rule).
