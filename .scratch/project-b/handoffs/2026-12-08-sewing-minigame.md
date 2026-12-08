# The Sewing Table: the crafting minigame for Tailoring

Status: landed on main (17970fa31); server script live; client window not yet seen in game
Owner: Claude Code / Opus 5.5 (side session of the 2026-12-07 project handoff session)
Branch: feat/sewing-minigame
Issue: none
Next: Owner: pull main into the client checkout, build and relaunch, then run "In-game check".

## What the owner asked for (2026-12-08)

"Do the next one", after the Anvil (Blacksmithing,
`.scratch/project-b/handoffs/2026-12-07-craft-minigame.md`). The owner picked **Tailoring** from
Tailoring, Leatherworking, Cooking and Engineering.

## Design

### One engine, several crafts

`integrations/ale/rustwrath_forge.lua` now holds every craft, and `Forge.xml` is one window for
all of them. A craft (`CRAFTS.smith`, `CRAFTS.tailor`) brings:
- its words for the five tracks;
- the names of its track's four steps;
- its title, chat tag, command, profession skill and station (or none);
- its grey "rags" item list;
- its texts (start, busy, ruined, walked away, hint);
- its eight actions.

The engine (state, preview, apply, settle once, the DB table, the turn guard and the reconnect)
is shared and unchanged. The Anvil behaves exactly as before. Two things moved:
- One open piece per character now holds across crafts.
- The log says "misses" where the Anvil said "glances off".

The window takes its words, title, hint, track names, track colours and commit verb ("Strike",
"Sew") from the recipe the server sends. `/forge` opens the Anvil and `/sew` opens the Sewing
Table (server: `.forge`, `.sew`). Opening one while a piece of the other craft is open shows that
piece.

### The recipe: Hemmed Linen Vest

- Needs Tailoring 30. No station: sewing works anywhere.
- Ingredients: 3 Bolt of Linen Cloth (2996) and 1 Coarse Thread (2320), from the bags and the
  Junk Bag.
- Seam target 60. Fit 0-100. Cloth 60. Patience 100. Tension starts taut.

| Tier | Fit | Makes |
|---|---|---|
| Plain | 0-34 | Brown Linen Vest (2568, white, item level 8) |
| Fine | 35-69 | Blue Linen Vest (6240, green, item level 12) |
| Masterwork | 70+ | Barbaric Linen Vest (2578, green, item level 14) |

Items checked against the AzerothCore base `item_template.sql`.

### Tracks and actions

| Track (Anvil) | Sewing Table |
|---|---|
| Shape (progress) | **Seam** |
| Finish (quality) | **Fit** |
| Integrity (durability) | **Cloth** |
| Grit (points) | **Patience** |
| Heat (3 to 0) | **Tension**: taut, even, loose, slack (taut x1.25, slack x0.5) |
| Scrap | **Rags** |

| Action | Patience | Cloth | Tension | Effect | Chance |
|---|---|---|---|---|---|
| Running Stitch | 0 | -10 | -1 | Seam +12 | sure |
| Long Stitch | 10 | -20 | -1 | Seam +24 | 80%, a miss sews nothing |
| Press the Seams | 10 | -10 | -1 | Fit +10 | sure |
| Fine Needlework | 22 | -10 | -1 | Fit +20 | 75%, a miss gives Fit +5 |
| Tack and Pin | 16 | -10 | -1 | Seam +7, Fit +7 | sure |
| Unpick and Patch | 25 | +20 | to slack | - | sure |
| Rethread | 6 | 0 | to taut | - | sure |
| Darn with Rags | 0 | +10 | -1 | uses 1 grey rag, 2 per piece | sure |

The numbers are the Anvil's on purpose: the exhaustive search in the test tuned them. With every
chance landing the best Fit is 70 (Masterwork). With no chance taken it is 44 (Fine).

Rags: Dirty Trogg Cloth (2591), Rag Doll (5433), A Frayed Knot (6150), Tattered Handkerchief
(23920), Torn Robes (35790), Dirt Stained Rags (39201) or Shredded Cloth (40361). All are grey
class-15 items that the Junk Bag keeps.

Fail: Cloth 0 before the Seam is closed means "The cloth tore. The linen is lost." Setting the
work aside fails it too. The ingredients were used at the start.

### Protocol changes (prefix RWFORGE, see the script header)

- `OPEN <craft>` and `SHOW <craft>`: the recipes of that craft, and the open piece with its recipe.
- `RECIPE` gains: the craft, the window title, the six words, the four track names, the hint and
  the skill name.
- `STATE` gains the recipe id at the end.
- A client built before this change still works for the Anvil. It sends a bare `OPEN`, which
  lists every recipe, so its recipe page would show the last one listed (the vest) with the
  Anvil's words. Building the new client removes that.

### Settles once

Unchanged from the Anvil note: one open piece per character, a turn number on every ACT, one
`settle` path that marks the id settled and writes the end to the DB before giving items, and a
reconnect that skips settled ids.

## Files

- `integrations/ale/rustwrath_forge.lua`: crafts table, the Tailoring craft and its recipe,
  per-craft words in previews, refusals and chat, `OPEN`/`SHOW` per craft, `.sew`.
- `integrations/ale/audit/forge_test.lua`: the Anvil cases now read `F.crafts.smith.actions`.
  Three new cases for the Sewing Table.
- `crates/benilla-app/assets/ui/Forge.xml`: words, title, hint, track names and colours, and the
  verb from the recipe; icons for the sewing actions; `/sew`.
- `crates/benilla-app/src/ui_script/shipped_xml_tests.rs`: the load test also checks `/sew`.

## What was checked, and what was not

- Server, mock world (`python integrations/ale/audit/forge_test.py`, lupa Lua 5.2): **13 of 13
  pass**. That is the Anvil's 10 (unchanged outcomes) plus:
  - `OPEN tailor` lists only the vest, with the Sewing Table's words, track names and skill;
  - a Masterwork vest made anywhere (no station), with a rag darned from the Junk Bag and a
    repeated last ACT paying nothing more;
  - the cloth tearing, and a second piece of the other craft refused while one is open.
- Window: its Lua runs in lupa against no-op stub widgets (a scratch harness, not committed),
  for the Anvil and then the Sewing Table. `/sew` sends `OPEN tailor`. The title, the "Sew:"
  button and "Patience 22" appear. A second click sends `ACT S2 1 needlework`. Both Lua files
  compile in Lua 5.2. `rustfmt --check` is clean.
- **Not run:** the client, Cargo locally, the server with this version. CI below.

## Owner steps

1. Copy `integrations/ale/rustwrath_forge.lua` over the one in
   `D:\Projects\wow\server\WM_BridgeLab\run\lua_scripts\`. Server.log should show
   `[rustwrath_forge] N station objects for focus 1` and `[rustwrath_forge] loaded`.
2. Pull `main` into the client checkout, build and relaunch (`Forge.xml` changed).

## In-game check

1. On a character with Tailoring 30+, get 3 Bolt of Linen Cloth and 1 Coarse Thread
   (`.additem 2996 3`, `.additem 2320 1`). `.additem 6150 2` gives two rags (they go to the
   Junk Bag).
2. Anywhere, type `/sew`. The window reads "The Sewing Table: Hemmed Linen Vest", with Tailoring
   30, your counts, and the three vests by Fit.
3. Start. The gauges read Seam and Fit, the side panel Cloth, Patience and Tension: taut, in a
   violet strip. The bar shows the eight sewing actions with their icons.
4. Hover Fine Needlework: "75% it lands: Seam 0/60, Fit 25 ...". The button reads "Sew: Fine
   Needlework" once picked.
5. Finish a vest: Plain gives the Brown Linen Vest, Fine the Blue Linen Vest, Masterwork the
   Barbaric Linen Vest. Chat says "[Sewing] Hemmed Linen Vest: ...".
6. Running Stitch six times from the start: "The cloth tore. The linen is lost."
7. With a vest in progress, `/forge` at an anvil shows the vest, not the girdle. Start on the
   girdle is refused: "Finish the piece you are sewing first."
8. The Anvil still works as in its own note.

## Verification

- CI 48139598186 on main (17970fa31): success. benilla-app library tests: 6990 passed, 0 failed,
  52 ignored. The window load test reports ok, but it is data-gated, so without game data on CI it
  skips rather than loading the window.
- Server: deployed 2026-12-08 over the Anvil version, which was checked to be the previous
  commit's copy first. Server.log: `[rustwrath_forge] 296 station objects for focus 1`,
  `[rustwrath_forge] loaded`. No forge lines in Errors.log.
