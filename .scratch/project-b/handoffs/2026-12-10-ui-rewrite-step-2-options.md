# Interface rewrite, step 2: the options window

Status: landed on main; waiting for the owner to build and look
Owner: Claude Code / Fable 5.2
Branch: feat/ember-ui
Issue: none
Next: the owner builds the client (one new layer file), opens Escape > Interface, and says what
to change. Then either the options window's second pass (below) or step 3, the HUD and Edit Mode.

Design: `docs/superpowers/specs/2026-12-10-ui-rewrite-design.md`, step 2. The owner picked the
options window over the HUD as the next replacement on 2026-12-10.

## The short design

The stock Interface Options window parents each options page (a frame) into its own container.
`RwOptions.xml` parents the same frames into its container instead. So every stock control keeps
its own stock script (its CVar, its dependents, its dropdown), every addon's options page works
unchanged, and this window adds what the reference shows around them: the kit's frame, one
category tree (Gameplay, AddOns, System), a search, Defaults for the page, and a window scale.

Considered and not built in this pass: drawing each setting as our own row (label left, control
right, one scrolling column, as the reference does). It reads better, but it means re-creating
each stock control's behaviour from the outside, without the stock source at hand and without a
client to try it in. The pages-as-they-are form cannot get a setting wrong.

## What landed

- `crates/benilla-app/assets/ui/RwOptions.xml`:
  - `RustWrathOptionsFrame`, an `RW.Window` at strata HIGH; a 623 x 568 container (the stock
    container's size, so the stock pages lay out as designed); a tree list at the left.
  - Opening: `InterfaceOptionsFrame`'s `OnShow` is hooked; ours opens and the stock window is
    hidden again. `InterfaceOptionsFrame_OpenToCategory` selects the page in ours. `/rwoptions`
    toggles it.
  - At open every page's `refresh` runs, as the stock window's `OnShow` does. A change applies
    as the stock control applies it. Closing runs every page's `okay`, then shows the frame the
    stock window would have gone back to (the game menu). There is no Cancel.
  - Search: every page name and every labelled control (`<name>Text` or `<name>Label`); a
    result opens its page and puts a gold box round the control for 2.5 s.
  - Defaults: the shown page's `default`, then its `refresh`.
  - System rows open the stock Video, Sound and Key Bindings windows.
  - `rwUi_stock_options = 1` keeps the stock window (at `/reload`). An error while ours opens
    leaves the stock window up for the session, gives it its page back and prints one chat line.
- `layer.toc`, `manifest::WRATH_LAYER` and its test list: the file, after `RwStyle.xml`.
- `shipped_xml_tests.rs`: `the_options_window_replaces_the_stock_one` (data-gated).

## What the owner looks at

1. Build the client (a new layer file).
2. Escape > Interface: our window opens. Click through the tree; each page shows at the right.
3. Change a setting, close, reopen: it is kept. Closing returns to the game menu.
4. Type in the search box (for example `loot`): results list; click one.
5. Defaults on a page; the Scale stepper; drag the title bar; the System rows.

Things most likely to be off, since none of it was seen: how the stock pages' own titles and
boxes sit on the inset; whether the stock window flashes for a frame before ours shows; the
strata of dropdown menus over the window.

## Second pass, not started

- Video, Sound and Key Bindings inside this window instead of their stock windows.
- Our own rows (the reference's layout) page by page, starting with the pages used most.
- The kit's own settings page (stock switches, repaint switch, font size).

## Checks

- Compiles as Lua 5.1 (lupa `lua51`) and parses as XML.
- A stubbed run in lupa with stand-in stock frames: showing the stock window opens ours and
  hides it; the tree is Gameplay, AddOns, System with their rows; every page refreshed; the page
  is parented into our container; a search finds two controls by label and a page by name, and an
  empty search is the tree again; closing runs every `okay` and goes back to the game menu.
- rustfmt on the two Rust files. No Cargo run (owner rule). The new Rust test is data-gated, so
  CI skips it: unrun. Run locally: `cargo test -p benilla-app the_options_window`.
- Not seen in the client. The names it relies on (`INTERFACEOPTIONS_FRAMECATEGORIES`,
  `INTERFACEOPTIONS_ADDONCATEGORIES`, `InterfaceOptionsFramePanelContainer.displayedPanel`,
  `InterfaceOptionsFrame.lastFrame`, a page's `controls`, `refresh`, `okay`, `default`) are from
  memory of the 3.3.5a FrameXML, not read from the install; each is nil-checked.
