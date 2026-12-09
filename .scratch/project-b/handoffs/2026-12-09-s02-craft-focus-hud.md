# S02 gap: Craft Focus HUD surface in the Work Panel

Status: ready to merge
Owner: OpenCode / SubQ Savant 1.4 Free
Branch: feat/s02-craft-focus-hud
Issue: none (queue 4, Run A item 1)
Next: owner build/relaunch, then open /forge and check the top-right corner shows Craft Focus.

## What changed

- `crates/benilla-app/assets/ui/Forge.xml`: a `Craft Focus <n>` line in the Work Panel's
  top-right corner, on both the recipe page and the work page. It reads the S02-03 custom stat
  through the client's `GetRWStat("player", "craft_focus")` global (the `rwstat` server row);
  0 when the row has not arrived, and 0 on a stock client without the global. The frame's
  one-second OnUpdate also refreshes the line, because an `rwstat` row has no Lua event.
- `integrations/ale/audit/forge_hud_test.py`: new lupa lua52 test. It runs Forge.xml's CDATA
  against a mock WoW API and checks: the window opens; the recipe page and the work page show
  `Craft Focus 7`; a changed stat row updates the line on the next OnUpdate tick without a
  server message; a stock client (no `GetRWStat`) reads `Craft Focus 0`.

## Checks run

- `python integrations/ale/audit/forge_hud_test.py`: 5 cases, all PASS (lupa 2.8, Lua 5.2).
- `xml.etree.ElementTree` parses `Forge.xml`: OK.
- Not run: Cargo, the client. No Rust source changed; Forge.xml is a client asset.

## What is not proven

- The line in the running client: it needs the owner's build and relaunch, and a character
  with an equipped Craft Focus item so the server sends a nonzero `rwstat` row.
- Craft Focus has no consumer in the crafting rules yet; this only surfaces the stat.

## Server build

None. Client asset and a lupa test only.
