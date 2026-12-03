# Alchemy phase 2, slice 1: real brews, extract items, effects

Status: slices 1 and 2 live on BridgeLab and checked by the owner (2026-12-03); landed on main. Next: aiming (phase 3).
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

## Slice 2 (same day): the other four bases

- Flask (6 yd splash at the selected unit in 25 yd, else 8 yd ahead), smoke (8 yd cloud, pulses
  every 3 s for 30 s at x0.3), trap (at your feet, arms in 2 s, the first foe in 3 yd sets it off,
  4 yd burst, 3 per player), oil (60 s / 20 hits; helpful effects on you per hit, five hits build
  the harmful effects onto the target). Spread widens, Sticky doubles trap shots / lengthens the
  cloud / 40 oil hits. Areas centre on a World Invisible Trigger with the user's faction: friends
  get helpful effects, foes everything.
- Volatile misfires: an extra effect, a splash at your feet, or a cloud at your feet.
- Aura countdowns: each shape aura gets its real duration (icons count down).
- Fixes found live: brew items inherited Engineering/First Aid requirements from their stock
  templates (cleared on clone; existing items repaired live on load); `.alch` forgot the window
  after every `.reload ALE` (it now always asks the window to open).
- Owner check: traps and oil work, timers show. Missing: **aiming** for flask and smoke (phase 3:
  send the use spell's targeting in its RWROW row so the client's ground-target circle picks
  the point).

## Phase 3 start (same day): aiming, and stacks x2

- **Aiming** (server live, client in the landing push): flask and smoke items use throw spells
  858100/858101 (cloned from the nuke shell: `Targets` 0x40, implicit target 87, dummy effect,
  Iron Grenade visual 3819 at speed 25; flask range 25 yd / 6 yd circle, smoke 20 yd / 8 yd).
  Item use parks the brew; `PLAYER_EVENT_ON_SPELL_CAST` reads `spell:GetTargetDest()` and sets
  it off after the flight time. The rows (with `targets`, `implicit_target`, `range_index`,
  `radius_index`, `description`) go out at login and on HELLO; `server_rows.rs` reads them, so
  `cast_target_mask` gives 0x40 and the ground cursor rises with the circle. The six existing
  flask/smoke items were re-pointed live. Not checked in the client yet.
- **Stacks x2** (live): every `stackable > 1` doubled in the world DB (10,387 rows; restore
  script `item_template_stackable_backup.sql` in `server/WM_BridgeLab/run`), reloaded live by
  rw_native v6 `item_template.refresh_all()` (56,161 items, ~2 s). Checked: Runic Healing Potion
  max 40. Brews now stack to 40. The client drops its saved item cache once per server epoch
  (`RWNATIVE item_template all <epoch>`, sent at login) — needs this push's client.
- **Trap aiming** (live): Set Trap 858102, 5 yd range, 4 yd circle; the three-trap limit is
  checked at use, a trap that won't sit is given back. Throw rows are also sent to everyone in
  world on every script load (a client already in world had no circle until then). Owner
  checked: flask and trap circles show, the trap goes where clicked.
- **Every quality live** (deployed, not checked in game), written by two subagents and merged:
  - Recoil and Gale's push: self-cast `KNOCK_BACK_DEST` shapes 858054-858057 (four strength
    tiers) away from the effect's source; Ward "Anchored" 858058. Gloom: shape 858059 shrinks a
    creature's aggro radius, drops targets beyond its sight, and shortens its crouch-stealth
    sight; Ward "Clear Sight" 858060. Contagion: effects jump once to a unit within 5 yd when
    they end. Mirror: whoever lands a melee hit gets the effects at half strength.
  - Souls hooks (`RUSTWRATH_SOULS.modify/stagger/steady/is_on` in `rustwrath_souls.lua`):
    Vigor, Grit and Weight's poise reach the client as `AURA <regen|guard|poise> <percent> <ms>`
    (new in `benilla-souls`); Quake staggers a creature's strike; Shade, Fade and Radiance
    change crouch-stealth suspicion. `rustwrath_souls.lua` is at Lua's 200-local limit: new
    state goes in the `RUSTWRATH_SOULS` table.
- Owner check next: relaunch the client from dx (the `live_templates` handler's parameters
  changed, so a restart, not a hot patch); stack sizes in bags; throw a flask and a smoke at a
  point with the ground circle.
