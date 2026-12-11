# Souls stamina bar: move and resize

Status: landed on main; not compiled or seen in game here (no Cargo, no client).
Owner request (2026-12-11): "add an option to resize and move ER stamina bar".

## How to use

- `/rwstamina unlock`: a gold box sits over the stamina bar and the bar shows, full, in any mode.
  Drag the box to move the bar; the mouse wheel resizes it (Shift for fine steps); right-click
  the box or `/rwstamina lock` to finish. In Souls mode, hold the cursor key (Ctrl) to get the
  cursor.
- `/rwstamina scale <0.5-3>`, `/rwstamina reset` (stock place and size).
- Saved in `benilla-config/config.toml` as CVars, so it survives restarts:
  `rwUi_stamina_x`, `rwUi_stamina_y` (shares of the screen; -1 is the stock place),
  `rwUi_stamina_scale` (0.5-3), `rwUi_stamina_unlock` (reset to 0 at each load).
- For the options window: `RustWrathStamina_Unlock(on)`, `RustWrathStamina_SetScale(n)`,
  `RustWrathStamina_Reset()`.

## What moved

- `crates/benilla-app/assets/ui/ManaBars.xml`: registers the CVars, the mover, the slash command.
- `crates/benilla-app/assets/ui/SpellSlots.xml`: the catalyst spell slot follows the bar.
- `crates/benilla-souls/src/hud.rs`: `read_stamina_place` / `place_stamina` (in `combat_pass`)
  move and size the bar, mana line, mode chip, skill chip, load meter and eye meter.
- `crates/benilla-app/src/cvars/mod.rs`: `value_of`, exposed through `souls_seam::cvars`.

Applies with dx live code plus `/reload` (for the Lua); no client restart.
The mover's box size and the stock place use the screen resolution to turn host pixels into
interface units; with Windows display scaling above 100 % the box may sit a little off the bar
until the first drag. The bar itself always follows the box's centre.
