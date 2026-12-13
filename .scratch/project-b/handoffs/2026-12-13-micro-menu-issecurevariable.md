# Micro menu missing under Bartender4: `issecurevariable` did not exist

Status: fixed in source; not compiled or tested locally (no Cargo); CI is the check; unseen in game
Owner: Claude (interface rewrite session), 2026-12-13
Files: crates/benilla-ui/src/script/{wrath_security,taint}.rs, tests/protected_gate.rs

## Cause

Bartender4's micro menu module is its only user of AceHook's `SecureHook`, and AceHook-3.0 calls
`issecurevariable` before every hook. The client never defined that native, so the module's
`OnEnable` raised (`acehook-3.0.lua:153`) before it moved the ten micro buttons to its own bar. They
stayed on `MainMenuBarArtFrame`, which Bartender hides. Reproduced with the installed addon in a
lupa harness: with the native missing the buttons stay on the hidden frame, with it they move.

The native follows `Script_issecurevariable` (`0x00816DE0`). The host keeps a taint context on
functions only, so an addon's plain value reads as the client's.

## Dungeon Finder

- `ToggleLFDParentFrame` does nothing below `SHOW_LFD_LEVEL` = 15 (stock `Constants.lua:131`), and
  the micro button is disabled there. Hynlia was level 9 when the owner reported it.
- The window itself is still unseen in play; Server.log has no queue activity.

## Still missing: natives the stock files call that nothing in `crates/` names

Done in [the stock natives note](2026-12-13-missing-stock-natives.md): the names a player can reach
are defined, the rest are listed there with a reason, and a test keeps the list exact.
