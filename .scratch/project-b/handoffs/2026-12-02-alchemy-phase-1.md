# Experimental alchemy, phase 1: engine and window

Status: landed on main as ed8c2ba91
Owner: Claude Code / Opus 5.5
Branch: feat/alchemy-phase-1
Issue: 3
Next: owner installs the two Lua files on the server and tries the window; phase 2 waits on H01-01 to H01-03

## Scope

Phase 1 of [experimental alchemy](../../../docs/architecture/alchemy-experimental-brewing.md), with
its [catalog](../../../docs/architecture/alchemy-catalog.md): catalog data and seed, distillation
knowledge, the compiler, chat feedback, the notebook, the primer and skill-ups, plus the RustWrath
alchemy window. No brew or extract items yet: those need H01 (live item types) and phase 2.

## What exists now

- `integrations/ale/rustwrath_alchemy_data.lua`: the catalog as data. 10 families with their
  metals (entries checked in the BridgeLab world DB), 51 qualities and 10 modifiers with effects
  and Ward forms, 11 themed pairs, the 7 bases with their stock base items (checked), 68
  synergies, 92 authored reagents (entries checked), keyword and class themes for every other
  eligible item.
- `integrations/ale/rustwrath_alchemy.lua`: the engine.
  - Server seed in world-DB `rw_alchemy_world`, created once. FNV-1a hashing kept exact in doubles.
  - Reagent profiles: main theme 4..10, others ±1..8 (20% negative), modifiers 2..6, plus one
    surprise quality ±1..4.
  - 8 hidden pairs and every synergy's surprise member, weights and window from the seed.
  - Distillation (Alchemy profession, a cooking fire or alchemy lab found through
    `gameobject_template` type 8 with focus 4 or 663, 5–20 units, the family's metal):
    - reveals the reagent's qualities and signs into `rw_alchemy_known`;
    - works out the extract from the hidden ideal bar count, and records it in `rw_alchemy_owed`;
    - gives a skill point for the first distillation of each reagent (`rw_alchemy_first`).
  - The compiler, exactly as the design doc: concentration, pair cancelling and instability,
    traces under 0.5, synergies by relative ratio window, modifiers at a fifth of the brew's
    strength, tiers, effect cap, sludge and mishap chances, volatile and misfire, yield and hints.
    In phase 1 it runs only as a dry run (`TEST`) for GM accounts and uses nothing up.
  - Notebook (`BOOK`, notes in `rw_alchemy_note`), primer pages, `.alch`, and the `RWALCH`
    protocol written at the top of the file.
- `crates/benilla-app/assets/ui/Alchemy.xml`: the window. Still, Pot (dry run), Notebook (with
  notes) and Primer tabs; `/alch` and the server's `SHOW` open it. It's in `layer.toc` and
  `WRATH_LAYER`, with a new data-gated load test `the_alchemy_window_loads_and_opens`.
- Design doc updated: gems count as reagents, base items named, distilling needs Alchemy.

## Checks run

- Both Lua files and the window's script compile under a local Lua 5.3 parser
  (`lua53-64.dll`, compile only). ALE runs Lua 5.2; the code uses `bit32`, which 5.2 has.
- The engine ran offline against stub ALE functions and the BridgeLab item templates (6,844
  eligible items):
  - the catalog builds (51 qualities, 19 pairs, 68 synergies);
  - profiles, the dry run's report, distillation (clear extract, metal that won't bind),
    primer pages and the SQL statements all came out as intended.
- `rustfmt --check` on the two touched Rust files passes. No local Cargo build or test (owner
  rule).
- CI 46991987590 (main at cc574bec, which contains ed8c2ba91): compiles; tests pass (gates and
  windows). The landing push's own run 46988542169 was cancelled by later pushes to main. The new
  UI test is data-gated, so CI skips it.
- Nothing was installed on the server and nothing ran in game.

## Not done, or not proven

- **Synergies are hard with raw reagents.** In the offline search, random pots of 2–5 authored
  reagents never hit one (20,000 pots), and a search focused on each synergy's carriers hit 8 of
  68 (3,000 pots each). Extracts, which are single-quality with a known strength, are the
  precise route, and they only become usable in pots in phase 2. Tuning knobs: the window (now
  ±5–15% relative), the surprise member, the trace cutoff (0.5).
- **Effect caps bite early.** A single reagent has about 4 qualities, so at skill 1 (cap 3) most
  pots are over the cap. This is the owner's breakpoint estimate; tune with the dry run.
- No owed extract is handed out yet (phase 2). Skill-ups from hard brews come with brewing
  (phase 2). The Souls interact key does not open the window yet (`/alch` does).
- The window's layout and behaviour have not been seen in game.

## Next

1. Owner: copy both Lua files into `run\lua_scripts`, open `/alch` at a Northshire campfire,
   distil, and try the dry run on a GM account.
2. Phase 2 after H01-01 to H01-03: brew, extract and sludge item types; real brewing; the seven
   bases' effects.
