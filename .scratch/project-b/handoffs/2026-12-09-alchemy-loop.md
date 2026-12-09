# Alchemy loop audit: ingredient -> volatility -> discovery -> notebook -> brew

Status: ready to merge
Owner: OpenCode / DeepSeek
Branch: audit/alchemy-loop
Issue: none
Next: Owner runs the in-game checklist below; the mock loop is green and no script change was needed.

The 2026-12-05 alchemy note's "Not done or not proven" list had nothing of the loop confirmed
in game. This drives the whole loop for one ingredient set through a mock server and records what
only the game can still show.

## What was driven

New test: `integrations/ale/audit/alchemy_loop_test.lua`, run by
`integrations/ale/audit/alchemy_loop_test.py` (lupa's Lua 5.2, never a game tool's DLL). It loads
the real `rustwrath_alchemy.lua`, its data and the effect engine (plus the other ALE scripts of
the mock server) into the alchemy harness's mock world, then speaks the window protocol as the
client does, for one ingredient set (Peacebloom 2447, the potion vessel 3371, the Wild catalyst
17031):

| Step | Sent | Checked |
|---|---|---|
| Ingredient | `OPEN` | `STATE` and `KNOWN_END` come back |
| Volatility | `PREVIEW potion 1 R 2447 5` | `PREVIEW_END <vol> <text>`, effects listed, the same pot previews the same |
| Discovery | `BREW` of the same pot | `RESULT 1`, a brew item is made, `STATE` follows, the character DB keeps the discovery |
| Notebook | `BOOK`, `NOTE 2447 ...`, `BOOK` | `BOOK_END`, at least one `EFFECT`, the note is saved and read back |
| Brew | `DISTIL 2447` | `RESULT`, `KNOWN 2447 ...:<amount>`, an extract |
| Volatility | `PREVIEW` and `BREW` with the Wild catalyst | volatility rises to 10, the preview says Volatile, the brew still succeeds and reports its misfire |
| Use | item use event on the brew | the effect lands (shape auras on the player) |

## What broke

- **The scripts did not break in the loop.** Every step answered and the brew was made, used and
  recorded. No change was made to any alchemy script.
- **One mock gap was fixed in the test**: the harness's character DB returned nothing, so a saved
  notebook note could not be read back. The loop test's mock now persists `rw_alch2_note` rows
  (REPLACE/DELETE/SELECT), which is what the server's characters DB does. Everything else in the
  mock is the harness's unchanged.

## Checks run

- `python integrations/ale/audit/alchemy_loop_test.py` -> `alchemy loop: all ok` (23 checks, Lua
  5.2 through lupa).
- The alchemy harness itself still passes (`python -I .scratch/project-b/alchemy-harness/run_lua.py
  .scratch/project-b/alchemy-harness/test_all.lua`), before and after nothing changed in the
  scripts.
- Not run: Cargo, the client, the server, a database. Nothing deployed. Markdown + `integrations/ale`
  pushes run no CI.

## Owner check list (what only the game can show)

At a cooking fire or alchemy lab, with the Alchemy profession and the window open:

1. **Window opens and fills**: `.alch` (or the station interaction) shows Cauldron, Still, Notebook
   and Primer; the reagent slots take a real herb stack, the vessel slot a vial stack; Preview
   fills and its volatility line matches the number on the Brew's result.
2. **Real reagents**: the primer lists real herbs with their main essences; the reagent tooltip
   shows the essence icons (unknown ones as `?`).
3. **Distil**: 5 units of one herb at a fire gives an extract and marks the essence with its
   amount in the reagent tooltip and the notebook. The 5 units are gone.
4. **Discovery**: the first brew that forms a new effect says "Discovered: <name>" (and a skill
   up); the notebook lists it; it still lists it after a relog.
5. **Notebook note**: save a note on a reagent, relog, and the note is still there.
6. **Volatile pot**: a Wild catalyst pot previews Volatile; brewing it says it misfires; using it
   can misfire (watch for the extra effect or the splash at your feet).
7. **Brew use**: a potion gives its aura icon and the announce line; a flask, smoke or trap aims
   and lands where thrown; the effect does what the line says.
8. **Sludge**: a deliberately overloaded pot can turn to sludge with a hint, and the sludge item
   arrives.
9. **Bags**: brew with reagents split across the Junk Bag and the ordinary bag next to the bank
   of the bag (see the junk-bag audit); the exact stack is used up and nothing else is taken.
