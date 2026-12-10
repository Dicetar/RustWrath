# RustWrath interface rewrite: design

Date: 2026-12-10. Status: awaiting owner approval. Branch: `feat/ember-ui`.

## Intent

The owner wants the whole in-game interface rewritten so it looks like one modern product that is
still medieval, and so it is "failproof and flexible for the future, like we did with the gossip
window". Existing RustWrath features (bags and the Junk Bag, the mana, stamina and Craft Focus
bars, the crafting windows) stay and join the same look.

The owner's style and feature reference is a set of 16 screenshots of the modern retail WoW
interface and of the "Forever" addon suite for classic clients: the options window, HUD Edit Mode,
the group finder, the auction house, the character sheet, the spellbook, an addon list and the
talent window. The reference is for style and for features. An earlier flat mockup and a minimal
"Ember" direction were shown first; the screenshots replace both.

## What the reference shows

Style:

- Near-black panels with a faint stone grain, inside a thin dark metal frame with a bronze edge.
- A title bar across the top: centred gold title, a red square close button at the right, and on
  main windows a round portrait or icon medallion overlapping the top-left corner.
- Gold for labels and titles, white for values, grey for secondary text; quality and class colours
  on names. A display serif for headings, the stock UI face for body text.
- Red buttons with gold text for actions, grey for disabled; gold tick marks in dark square boxes;
  sliders with a diamond thumb and arrow ends; steppers (left arrow, value, right arrow); dropdowns
  with a gold arrow button; search boxes with a magnifier.
- Lists in dark rows with a gold bar on the selected or hovered row, sortable column headers, and
  collapsible section headers.
- A parchment page inside the dark frame for reading surfaces (spellbook, addon list).
- Tabs along the bottom edge or as icon tabs down the right edge.

Features:

- Options: one window, a category tree on the left, a search box, a Defaults button per page.
- HUD Edit Mode: every HUD element shown as a movable box, a grid, snapping, show or hide per
  element, a small settings window per element (size, width, height, opacity), named layouts,
  revert and save.
- HUD: player, target, focus, pet, party (optionally raid-style) and boss frames, cast bar, buffs,
  action bars, a personal resource display under the character, an objective tracker, a minimap
  with coordinates, a tooltip in a fixed corner.
- Windows: character sheet with collapsible stat groups and explained stat tooltips; spellbook
  with search; talents as three trees side by side with spec tabs and apply; auction house with
  categories, sortable results and a sell page; group finder with roles and filters; addon list.

## Goals

1. One look everywhere, defined once (colours, fonts, frames, controls) and used by every window.
2. Every window is built the gossip-window way: our own window over the same game verbs the stock
   window reads, so any 3.3.5a server keeps working.
3. Every window and HUD element can be moved, scaled and reset, stays on screen at any resolution
   and UI scale, holds any amount of content (scrolls, never overflows), and remembers its state.
4. A broken window never blocks play: each replacement has a switch back to the stock window, and
   an error while one opens falls back to the stock window for the session and says so in chat.
5. The features listed above, in the order under "Build order".

## Non-goals

- Copying retail's art, files or exact layouts. The look is ours, built from what the 3.3.5a
  install holds plus colour and gradients.
- Retail-only game systems the 3.3.5a server does not have (premade group listings with
  playstyles, Mythic+ keys). The group finder covers what AzerothCore's Dungeon Finder and raid
  browser answer.
- The 1.12 donor target: it keeps its stock interface and `BenillaOptionsFrame`.
- Glue screens (login, character select).

## Anti-goals

- A reskin that leaves the stock windows' fixed layouts underneath as the end state.
- A window that works only at one resolution, or that needs a client restart to restyle.
- A change that removes a feature the stock window had.

## Constraints

- **No install art in the repo** (METHOD.md hard rule). Art is read from the player's install at
  runtime. The client today loads textures only from the install, not from the repo.
- **The interface is Lua and XML in `crates/benilla-app/assets/ui`**, flat, one layer after the
  stock FrameXML. A new file needs a row in `layer.toc` and in `manifest::WRATH_LAYER` (Rust),
  and a test names the files; so a new file needs a client build, while an edit to an existing
  file is picked up by `/reload` in the dev build.
- **The widget layer supports what the kit needs** (checked in `benilla-ui`): solid-colour
  textures, `SetGradientAlpha`, blend modes, `SetTexCoord`, backdrops, `SetClampedToScreen`,
  moving, `StartSizing` and resize bounds, `SetScale`, fonts and shadows, animation groups,
  `hooksecurefunc`, `RegisterCVar`.
- **State is kept in CVars** (`RegisterCVar`, saved in `benilla-config/config.toml`), as the
  gossip window does. The layer is not an addon and has no SavedVariables file.
- **Owner rules:** no Cargo, no client launch and no screenshots by the agent; the owner builds
  and looks in batches. CI once per task. Client Rust changes are written hot-patchable (function
  bodies only, state in the live store).
- **The Souls HUD is drawn in Rust** (`crates/benilla-souls/src/hud.rs`), not in the layer.
- **Third-party addons that hook stock frames** (the owner's targets are Bagnon, Bartender4 and
  Questie) may not attach to a replaced window. The stock switch is the answer for those.

## Approaches

1. **Repaint the stock windows** with a skinning script. Fast and complete, but the stock layouts
   stay fixed-size and brittle, which is the anti-goal.
2. **Replace every stock window with our own, all at once.** The right end state, but nothing
   looks coherent until the last window, and nothing can be judged in the client on the way.
3. **A shared kit, then replacements in play-time order, with a light repaint of whatever is not
   yet replaced.** Chosen by the agent, with the how handed over by the owner ("you know how to
   build a cool UI"); the owner chose "everything" for scope. It gives a coherent look early and
   the gossip-style flexibility where the time is spent, and each step is usable on its own.

## The design

### The look

Built from three sources only: solid colour and gradients; art already in every 3.3.5a install,
tinted and cropped at runtime (candidates: the achievement window's stone, metal and parchment
pieces, the red panel button, the tick-box mark, the quest parchment, round portraits from
`SetPortraitTexture`, the talent tree backgrounds); and the install's fonts (the display serif
for headings, the stock face for body).

- Panel: near-black fill with stone grain, 1 px bronze inner line, dark metal outer frame.
- Title bar: darker strip, centred gold title, red close button; an optional round medallion at
  the top-left corner showing a portrait or an icon.
- Text: gold labels, white values, grey secondary; quality and class colours kept.
- Controls: red action button, grey secondary button, tick box, slider with diamond thumb,
  stepper, dropdown, search box, bottom tabs, right-edge icon tabs, column header, collapsible
  section header, list row with gold selection bar, item slot with quality border, status bar.
- Reading surfaces: a parchment page inside the panel, dark ink text.

If the install's art cannot give this look, the fallback is textures drawn for the project and
loaded from the repo. That needs a client change and a build, and is the owner's call when the
style sheet (step 0) is seen.

### The kit

One shared library, loaded before every RustWrath window:

- **Theme:** every colour, font and size as a named value in one table; a window never holds a
  literal colour. Changing the table restyles everything on `/reload`.
- **Window base:** title bar, close, medallion, drag to move, optional resize with bounds,
  per-window scale, kept on screen (clamped and re-checked when the screen or UI scale changes),
  position, size and scale saved per window, reset to default, Escape closes, a raise order.
- **Controls:** the list under "The look", each made by one constructor.
- **Lists:** a pooled, scrolling list that holds any number of rows, with wheel, search filter,
  sort and section folding, as the gossip window does today.
- **Replacement helper:** takes over a stock window's events the way `Gossip.xml` does, behind a
  per-window CVar switch; runs the window's open inside a guard that, on an error, closes our
  window, shows the stock one for the rest of the session and prints one chat line.
- **Edit mode support:** any frame can register as a HUD element with a name, default anchor and
  the settings it offers.

### Build order

Each step lands on its own, is usable without the next, and gets its own short design and plan
when its turn comes. This document is the frame for all of them.

0. **Kit and style sheet.** The kit, plus a `/rwstyle` window that shows every control, text
   style and panel type. It is how the owner judges the look in the client before any window is
   converted.
1. **RustWrath's own windows on the kit:** Gossip, Server Panel, Junk Bag, Alchemy, Forge,
   Enchant Bottle, Test Crate, Hidden Slots, Fishing, Skinning. Behaviour unchanged.
2. **Options window:** category tree, search, Defaults per page; rows drive the same CVars and
   verbs the stock Interface, Video, Sound and Key Bindings windows drive. Holds the kit's own
   settings (font size, window scale, stock switches).
3. **HUD and Edit Mode:** unit frames (player, target, focus, pet, party, raid-style party,
   boss), cast bar, buffs and debuffs, action bars, minimap rim with coordinates, objective
   tracker, tooltip; the Souls HUD restyled in Rust to the theme's colours and made a movable
   element with a personal resource display; Edit Mode with grid, snap, show or hide, per-element
   settings and named layouts.
4. **Bags and trade:** one combined bag window with search and the Junk Bag as a tab; bank,
   merchant, loot, mail, trade.
5. **Character:** character sheet (model, slots, collapsible stat groups, explained tooltips),
   spellbook (parchment, search, ranks), talents (three trees side by side, spec tabs, preview
   and apply).
6. **The rest:** auction house, group finder, addon list, quest log, map frame, social, guild,
   PvP and the remaining windows. Until a window is replaced it gets a light repaint (colours,
   fonts, borders) so nothing looks foreign.

### Checks

- Every changed file compiles as Lua 5.1 (lupa `lua51`, never Cheat Engine's Lua) and parses as
  XML.
- Each window gets a data-gated test in `shipped_xml_tests.rs` like the gossip window's: open,
  fill with a large data set, check the view, the switch back to stock and the error fallback.
- The owner sees each step in the client; "done" for a step means the owner has looked at it.

## Calls made by the agent (owner to check)

- **The first plan covers step 0 only**, with the replacement helper and Edit Mode registration
  built for real, not stubbed. Work stops after step 0 until the owner has seen `/rwstyle` in
  the client and accepted the look; no window is converted before that.
- **The reference screenshots are not in the repo** (they show Blizzard's and third parties' art,
  and `origin` is public). They are kept at `D:\Projects\wow\docs\ui-reference-2026-12-10\`. The
  prose under "What the reference shows" is the specification; the pictures settle proportions.
- **`Gossip.xml` is the model for behaviour, not for code.** It has no stock switch, error guard
  or saved position today; the replacement helper is new, and Gossip moves onto it in step 1. A
  stock switch takes effect on `/reload`. A RustWrath window with no stock counterpart (Alchemy,
  Forge, Server Panel) has nothing to fall back to: on an error it closes and prints one chat line.
- **The light repaint of stock windows lands with step 1**, not step 6, since the early coherent
  look is the reason for this approach. It changes colours, fonts and borders only, and has its
  own switch.
- **The layer grows.** `layer.toc` and METHOD.md say it does not; RustWrath has grown it to 13
  Wrath files already, and this request cannot be met otherwise. New files are kept few: one for
  the kit, then about one per build step. Each needs a client build once.
- **`ManaBars.xml` and `SpellSlots.xml`** take the theme's colours in step 1 and become movable
  HUD elements in step 3.

## Left to the builder

- File layout of the kit and how many layer files it is (fewer files means fewer builds).
- CVar names and the encoding of saved window state and Edit Mode layouts.
- Which install textures give each part of the look, confirmed in the style sheet.
- How the Souls HUD reads its position and colours from the layer's settings without a restart.
- The per-step designs.

## Open for the owner

- Nameplates are drawn in Rust by the client, not by the layer. Nameplate options with a live
  preview (as in the reference) are a Rust change and are not in the steps above.
