# Alchemy phase 2, slice 1: real brews, extract items, effects

Status: live on BridgeLab and checked by the owner (2026-12-03); landed on main.
Owner: Claude Opus 5.5. Design: `docs/architecture/alchemy-experimental-brewing.md`.

## What is live

- **Items** (`rustwrath_alchemy.lua`, table `rw_alchemy_item`): brews 811000-811899, extracts
  811900-811989, sludge 811990-811999. Made on first need by cloning a stock item per base and
  inserting it live through `rw_native` (H01-03). Same identity (base, effects with tiers,
  volatile) = same item, so brews stack. Names: one effect "Potion of X", two "X Potion of Y",
  three or more a rare two-word name plus the base.
- **BREW**: consumes the pot and one base per brew, then mishap, sludge or brew; chat and window
  report; skill-ups for first synergies and new brews. The window has a Brew button for everyone;
  the dry run stays GM-only.
- **Extracts**: distillation hands out extract items; phase 1's owed extracts are paid at login;
  extracts work as pot ingredients.
- **Effects** (`rustwrath_alchemy_effects.lua`): 54 "shapes" (858000-858053), spell_dbc rows
  cloned from the seeded shells with their aura type, misc and school changed, inserted live
  through `rw_native` spell_dbc (H01-05) in one batch. Each affected unit casts the shape on itself
  with the exact amount; a timer removes it. Every quality and its Ward form; modifiers Ward,
  Linger, Fierce, Echo, Delay; six mishaps.
- **Uses**: potion, elixir, salve (self or a friendly unit in 5 yd), sludge (one small random
  effect); a volatile brew can misfire with an extra effect; per-brew cooldowns from the base.
- **Client icons**: when the alchemy window says HELLO, the server sends each shape's name and
  icon as `RWROW spell_dbc` rows; the client's `server_rows` adds them to the spell catalog and
  keeps them across live patches.

## Owner check (Firna, Alchemy 1)

Distil → extract item; brew a potion and drink it (effects applied, icons after the row fix);
overload → sludge with a hint. Bugs found and fixed live: brewed items had no effect strengths on
first use; a misfire mutated the cached item.

## Slice 2 (next)

Flask (throw, 6 yd splash, needs a target point), smoke, trap, oil (buildup); knockback (Recoil,
Gale); Souls hooks (Vigor, Weight's poise, Grit, Shade); Gloom; Spread, Sticky, Contagion,
Mirror; synergies' own effects (today: members at the synergy's strength); aura timers and
tooltip text for the shapes. Balance: brews over the cap are allowed with a sludge chance, as
designed; at Alchemy 1 that already gives 4-6 effect brews, worth tuning.

## Tooling done on the way

- dx: new files are live-patched and a stale `benilla-<hash>.exe` is never reopened
  (`tools/live-code` patch; installed).
- `live_code::after_rederive` for data layered on a re-derived store.
