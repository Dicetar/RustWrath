# Interface rewrite, step 1a: RustWrath's own windows in the kit's frame

Status: landed on main; waiting for the owner to look
Owner: Claude Code / Fable 5.2
Branch: feat/ember-ui
Issue: none
Next: the owner `/reload`s and opens the windows below. Then step 1b: the windows' insides
(buttons, fields, lists, bars) onto the kit's controls, the light repaint of the stock windows,
and the mana bars and spell slot.

Design: `docs/superpowers/specs/2026-12-10-ui-rewrite-design.md`. The owner accepted the look of
`/rwstyle` on 2026-12-10 ("Looks right") after the depth pass.

## What landed

- `RwKit.xml`: `RW.Dress(frame, o)` puts the kit's panel, and a title bar unless `o.bar` is false,
  on frames one and two levels under a window that builds itself, so nothing the window draws is
  covered; `o.kind = "inset"` paints a sunken box on the frame itself; `o.name` keeps the window's
  place (saved when it hides, put back on screen when it shows). If the kit's frame cannot be
  built, the stock dialog frame is set and one chat line says so. `RW.Chrome(frame, o)` moves the
  window's own title, close button and portrait to where the title bar has them and hides the
  stock header plate.
- Ten windows call them in place of their stock `SetBackdrop`, each keeping the stock call as
  the branch taken when the kit is not loaded: Gossip (portrait as a corner medallion; its place
  stays the stock left-panel slot), Server Panel, Test Crate, Hidden Slots, Memorized Spells
  (`SpellSlots.xml`'s window), Alchemy and Enchant Bottle (their inner boxes are insets), the Work
  Panel (`Forge.xml`, with its two pop-over panels), and the Fishing and Skinning bars (no title
  bar). Behaviour is unchanged: no handler, event or layout number was edited.

Only existing layer files changed, so `/reload` shows it in the dev build.

## What the owner looks at

`/reload`, then open: an NPC gossip menu, `/alch`, `/forge`, `/bottle`, `/hideslots`, a server
panel (a vendor board), a test crate, the Memorized Spells window, and a fishing bite or a
skinning cut. For each: the frame and title bar match `/rwstyle`; the title is centred in the
bar; the close button sits at the bar's right end; nothing overlaps the bar; a dragged window
reopens where it was left.

## Not in this pass

- The insides of the windows still use the stock templates (red panel buttons, tick boxes, input
  boxes, faux scroll bars). The stock red button is the same art the kit's button uses.
- `JunkBag.xml` (a view over the stock bag windows) waits for the bags step; `ManaBars.xml` and
  the Souls spell slot wait for the HUD step.
- The light repaint of the stock windows.

## Checks

- Every `<Script>` in `assets/ui` compiles as Lua 5.1 (lupa `lua51`); every file parses as XML.
- A stubbed-frame run in lupa: `RW.Dress` and `RW.Chrome` build; the stock header is hidden; a
  place saved off screen comes back on screen; the inset and bar-less forms build; a frame whose
  level cannot be read gets the stock backdrop and one chat line.
- No Rust changed. No Cargo run, and not seen in the client: positions inside each title bar are
  unjudged until the owner looks.
