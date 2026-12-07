# The Anvil: a turn-based forging minigame for Blacksmithing

Status: landed on main (4fd3ca2a4); server script live; client window not yet seen in game
Owner: Claude Code / Opus 5.5 (side session of the 2026-12-07 project handoff session)
Branch: feat/craft-minigame
Issue: none
Next: Owner: pull main into the client checkout, build and relaunch, then run "In-game check".

## What the owner asked for (2026-12-07)

An original turn-based crafting minigame in the genre of a synthesis loop: one recipe to start, a
progress target, a durability budget, a quality score and a pool of points; a small set of actions
that advance progress, improve quality or recover durability, with each action's costs and
expected effects shown before the player commits. Completing makes the item at the quality tier
earned; running out of durability first fails. The server owns the session and settles it once.
Ingredients come from the Regular Bag and the Junk Bag.

The task first said alchemy; the owner then moved it to another profession ("we already have a
bunch of alchemy stuff") and picked **Blacksmithing**, with **its own window and command** (the
stock recipes and their spells are unchanged). No alchemy file is touched.

Kept original: our own names (Shape, Finish, Integrity, Grit, Heat; Drive Blow, Sledge Strike,
Light Taps, Planish, Draw Out, Quench and Mend, Stoke the Forge, Fold in Scrap), our own numbers
and our own layout. The heat track is ours too: it has no counterpart in the genre loop.

## Design

### The recipe: Riveted Copper Girdle

- Needs Blacksmithing 30 and an anvil within 6 yards (any spell-focus object with focus 1, read
  from `gameobject_template` at load). A GM skips both checks.
- Ingredients: 4 Copper Bar (2840), 1 Rough Stone (2835), 1 Linen Cloth (2589). They are counted
  from the bags plus the Junk Bag and used up from the Junk Bag first, by the same rule as
  alchemy's `have`/`use_up` (copied, since alchemy keeps them local; see "Known limits").
- Shape target 60. Finish 0-100. Integrity 60. Grit 100. Heat starts at 3 (white-hot).

| Tier | Finish | Makes |
|---|---|---|
| Plain | 0-34 | Copper Chain Belt (2851, white) |
| Fine | 35-69 | Runed Copper Belt (2857, green) |
| Masterwork | 70+ | Runed Copper Belt and 2 Copper Bars back (less metal wasted) |

Item names and classes checked against the AzerothCore base `item_template.sql` (BridgeLab's
world DB itself was not read).

### State

`{ turn, shape, finish, integrity, grit, heat, scrap_used, status = open | done | failed }`.

### Actions

Gains are multiplied by the heat the action lands on (3: x1.25, 2 and 1: x1, 0: x0.5) and rounded
down; every hammer action then cools the metal by 1.

| Action | Grit | Integrity | Heat | Effect | Chance |
|---|---|---|---|---|---|
| Drive Blow | 0 | -10 | -1 | Shape +12 | sure |
| Sledge Strike | 10 | -20 | -1 | Shape +24 | 80%, a miss shapes nothing |
| Light Taps | 10 | -10 | -1 | Finish +10 | sure |
| Planish | 22 | -10 | -1 | Finish +20 | 75%, a miss gives Finish +5 |
| Draw Out | 16 | -10 | -1 | Shape +7, Finish +7 | sure |
| Quench and Mend | 25 | +20 | set to 0 | - | sure |
| Stoke the Forge | 6 | 0 | set to 3 | - | sure |
| Fold in Scrap | 0 | +10 | -1 | uses 1 grey scrap item, 2 per piece | sure |

Scrap is any of Broken Cog (813), Bent Spoon (5370), Rusted Engineering Parts (6457), Broken Boot
Knife (5379) or Broken Lock (16747): grey junk that the Junk Bag keeps, taken from it first.

Refused: not enough Grit; scrap over the limit or none held; a mend at full Integrity; stoking
white-hot metal.

### End and fail rule

After each action: Shape at the target or above → **done** (a last blow that also takes
Integrity to 0 still finishes); otherwise Integrity 0 → **failed** (cracked). **Walk away** (QUIT)
also fails. The ingredients were used up at the start, so a failure makes nothing and gives
nothing back. A finished piece also gives one Blacksmithing skill point (below the cap).

### Randomness and the preview

Two actions roll (Sledge Strike 80%, Planish 75%); the server rolls `math.random(1, 100)`. For
every action, the server sends what it would do now: Grit cost, Integrity and Heat after, Shape
and Finish gained on a hit and on a miss, the chance, and whether a hit or a miss would finish or
crack the piece. The window shows these on each action's row and, for the picked action, the
whole state after a hit and after a miss ("75% it lands: ... / 25% it misses: ... - cracks the
piece"). Nothing is sent until **Strike**.

Tuning, from an exhaustive search over every action sequence (the test's search case; no scrap):
with every chance landing the best Finish is 70 (Masterwork just reachable); taking no chance it
is 44 (Fine). With two scrap folds the numbers were 85 and 60. So Fine is a matter of play and
Masterwork needs a gamble or scrap and a gamble.

### The window (owner request 2026-12-07: an action bar and gauges)

The owner asked for the window to look like FFXIV's crafting window. Its art, icons and exact
layout can't be copied, so the owner picked "an action bar and gauges in our game's style":

- Top: the icon of the item the current Finish would make (hover for its tooltip) with the tier
  name, and a step counter.
- Two large gauges: Shape and Finish. Finish has tier marks with the tier names under them, lit
  once reached. The hovered or picked action's gain shows as a lighter strip after the fill.
- Side panel: Integrity as pips (one per 10). The pips the previewed action would cost turn red,
  and the pips it would mend show faint green. Grit as a bar, with the cost shown beside it. Heat
  as a three-segment strip from dark red to yellow-white. Scrap folded and held.
- A preview panel: the hovered action, else the picked one. It shows the costs, then the state
  after a hit and after a miss, and whether it finishes or cracks the piece.
- The action bar: eight square icon buttons (stock WoW item and spell icons: Blacksmith Hammer,
  Heavy Copper Maul, grinding and sharpening stones, Copper Bar, frost and fire, Broken Cog). Each
  shows its Grit cost and its chance. A rim marks it:
  - green: it would finish the piece;
  - orange: it finishes on a hit;
  - red: it could crack the piece;
  - gold: it is the picked action.
  Unusable actions are greyed. The action's name sits under its button.
- One click picks an action. Strike (or a second click on the same action) sends it.

### Messages (addon whispers to oneself, prefix RWFORGE)

- Client → server: `HELLO`/`OPEN` (recipes and the open piece), `START <recipe>`,
  `ACT <session> <turn> <action>`, `QUIT <session>`.
- Server → client: `SHOW`, `RECIPE` (needs with what you hold, tiers, can start and why not),
  `IDLE`, `STATE` + one `OPT` per action + `OPT_END` (the preview), `LOG`, `DONE`, `RESULT`.
- The full field list is in the script's header.

### How "settles once" is guaranteed

1. **One open piece per character.** `START` is refused while one is open. The ingredients are
   used up in the same call that creates the session, and that call runs in the world-update
   slot, so two STARTs run one after the other and the second sees the first.
2. **A turn number on every ACT.** The server applies an ACT only when its turn equals the
   session's turn, then advances it. A repeated or stale message gets the current state back and
   changes nothing.
3. **One settle path.** Only `settle` ends a piece. It refuses a session already marked settled
   (in the piece and in `SETTLED`, which lives as long as the script and survives logouts), marks
   it, writes the end to the DB (`status` done/failed, synchronous `CharDBQuery`) and only then
   gives items. An ACT or QUIT for a settled session gets the same `DONE` line again.
4. **Reconnect.** Every turn is written to `rw_forge_session` (characters DB) at once. Login loads
   the open row, so the piece resumes at the same turn. A row that still says `open` for a session
   in `SETTLED` is skipped, so a write that had not landed cannot pay twice. After `.reload ALE`,
   the DB status (written before the payout) is the guard, and online players' open pieces are
   read back.
5. The character is saved after the start (ingredients gone) and after a payout.

## Files

- `integrations/ale/rustwrath_forge.lua`: new. The state machine (pure, at the top), the
  session table, settlement, the window link, `.forge`. Exports `RustWrathForge`.
- `integrations/ale/audit/forge_test.lua`, `forge_test.py`: new. Mock world, lupa Lua 5.2.
- `crates/benilla-app/assets/ui/Forge.xml`: new. The Anvil window, `/forge`.
- `crates/benilla-app/assets/ui/layer.toc`, `src/ui_script/manifest.rs` (`WRATH_LAYER` and its
  test), `src/ui_script/shipped_xml_tests.rs` (the layer list, and a new data-gated load test
  `the_anvil_window_loads`).

Hot-patch note: the XML file is read from the source tree in a dev build, but it joins the load
list through the `WRATH_LAYER` const, so the running client needs that Rust change and a UI load
(relog or `/reload`). No new fields, systems or plugin registrations. No server C++ is needed;
nothing goes in `server-rebuild-batch.md`.

## What was checked, and what was not

- **Server script, in a mock world** (`python integrations/ale/audit/forge_test.py`, lupa's
  Lua 5.2): **10 of 10 pass**. Covered: the preview numbers and refusals; success (Masterwork),
  with the bars used from the Junk Bag first, the items and the skill point given once and the
  DB row done; **double settle** (the last ACT repeated, an ACT with the next turn, a QUIT, a
  direct second `settle` call: each gets the same DONE back, nothing more is given); a reconnect
  after the end with a stale `open` row (not loaded); a Fine piece without any chance taken;
  **fail** (Integrity out first: nothing made, metal gone, DB row failed, a repeat gets the same
  failure); a stale turn, a second START, a reconnect mid-piece (same turn, Shape and Heat);
  refusals (short a bar, low skill, no anvil) and QUIT; scrap from the Junk Bag and its limit; and
  the exhaustive tuning search. The mock models ALE's calls as the other scripts use them, not
  the real server.
- The window's Lua, run in lupa against no-op stub widgets (a scratch harness, not committed),
  goes through recipe, state, hover, pick, a second-click strike, a new state and DONE with no
  runtime error, and sends `ACT <sid> 1 sledge`.
- Lua syntax: `rustwrath_forge.lua` and the Lua inside `Forge.xml` compile in Lua 5.2 (lupa);
  `Forge.xml` parses as XML. `rustfmt --check` is clean on the two Rust files.
- **Not run:** the server (nothing deployed), the client, Cargo locally. CI result below.
- **Not proven:** the window's look and layout in this client (written in the same widgets as the
  test crate and alchemy windows: backdrop, WHITE8X8 bars, panel buttons); that `GetGameObjectsInRange`
  finds anvils in towns at 6 yards (alchemy uses the same call for its stations); that a
  synchronous `CharDBQuery` `REPLACE` lands as read from Eluna's source.

Known limits:
- `have`/`use_up` are a copy of alchemy's two helpers, because alchemy keeps them local and its
  file belongs to the alchemy session. Moving them into `RustWrathJunkBag` (as `have`/`use_up`)
  would let both scripts share one.
- Scrap drops are not checked: whether these five greys drop often enough on BridgeLab is
  unknown. `.additem 813 2` gives scrap for the check (it goes to the Junk Bag).
- A server crash between the DB write of a finished piece and the character save loses the item
  (never pays twice).
- An open piece never expires. Walk away to end one.

## Owner steps (nothing here was deployed)

1. Copy `integrations/ale/rustwrath_forge.lua` into
   `D:\Projects\wow\server\WM_BridgeLab\run\lua_scripts\`. ALE reloads it within a second.
   Server.log should show `[rustwrath_forge] N anvil objects` and `[rustwrath_forge] loaded`. It
   creates `rw_forge_session` in `acore_characters` itself.
2. Land the branch, then build and launch the client as usual (the new window loads at world
   entry).

## In-game check

1. On a character with Blacksmithing 30+ (or a GM), get 4 Copper Bar, 1 Rough Stone and 1 Linen
   Cloth. Put two of the bars in the Junk Bag if you want to see both bags used
   (`.additem 2840 4` puts them in the bags).
2. Away from an anvil, type `/forge`: the Anvil window shows the girdle, your counts (green or
   red), the three tiers and the items they make, and "Stand at an anvil." with Start greyed.
3. Walk to an anvil (e.g. in Goldshire or Stormwind's Dwarven District), `/forge` again: Start is
   on. Click it: the bars and stone leave the bags (Junk Bag first). The window shows Shape 0/60,
   Finish 0/100 with two tier marks, Integrity 60/60, Grit 100/100 and Heat white-hot.
4. Hover Sledge Strike: the Shape gauge shows a lighter strip for +30, two Integrity pips turn
   red and Grit shows -10. Click it once (gold rim), and the preview box reads "80% it lands: Shape 30/60 ...
   / 20% it misses: Shape 0/60 ...". Nothing changes until you click Strike.
5. Strike a few actions. Each changes the meters, and a log line says what happened ("Planish
   glances off: Finish +3."). Rows that would finish the piece read "finishes the piece"; rows that
   would crack it read "cracks the piece".
6. Finish the piece: a chat line "[Anvil] Riveted Copper Girdle: Fine work: Runed Copper Belt."
   and the item in your bags (Plain: Copper Chain Belt; Masterwork: Runed Copper Belt and 2 Copper
   Bars). One Blacksmithing point if below the cap.
7. Start another and Drive Blow six times from the start: Integrity runs out at Shape 57, "The
   piece cracked. The metal is lost." Nothing is made.
8. Start a third, strike once, log out and back in, `/forge`: the same piece at the same turn.
   Walk away (click twice): it ends as failed.
9. `.additem 813 2` (Broken Cog, to the Junk Bag), start a piece, strike once, then Fold in
   Scrap: Integrity +10 and one cog leaves the Junk Bag.

## Verification

- CI 47855259612 (first window): success; benilla-app library tests 6982 passed, 0 failed.
- CI 47935111455 (the action-bar window, origin/main merged in again): success. benilla-app
  library tests: 6985 passed, 0 failed, 52 ignored. `the_anvil_window_loads` reports ok, but it
  is data-gated, so without game data on CI it skips rather than loading the window.
- Landed: main 42f298bec..4fd3ca2a4 (2026-12-07). Its own main run 47941814977 and the next one
  were cancelled by newer main pushes. The newest run containing it, CI 47943572851 on
  53bce2015, succeeded: benilla-app library tests 6990 passed, 0 failed, 52 ignored.
- Server: `rustwrath_forge.lua` in `WM_BridgeLabun\lua_scripts` is identical to this branch's
  copy. Server.log: `[rustwrath_forge] 296 anvil objects`, `[rustwrath_forge] loaded`. Nothing
  about the Anvil in Errors.log or ALE.log.
