# 33 — Alchemy window: a new, modern design

**Status:** proposed 2026-12-05, not started. Owner priority: later.

**Owner's words (2026-12-05):** "UI in alch window (i think i want completely new design later,
more modern looking, like in wow forever)".

**What to build:** a full redesign of the alchemy window (`crates/benilla-app/assets/ui/Alchemy.xml`,
its Lua script and textures) in a modern style. The current window, as polished on 2026-12-05
(`afca17128`: slots, steppers and buttons on one grid), stays until then.

**Before starting:**
- Ask the owner what "like in wow forever" means: which screenshots or UI to match (layout, art,
  fonts, animation).
- Brainstorm the layout with mockups first (the window has the Cauldron, Still, Book and Primer
  pages; `RustWrathAlchemy_Render` and its per-page render functions in `Alchemy.xml`).

**Constraints:**
- The client's Lua allows at most 32 upvalues per function (`1fcce65ee`); the mock in
  `.scratch/project-b/alchemy-harness` checks it.
- A layout change needs a client relaunch from dx; it isn't hot-patchable.
- The server protocol (the window's HELLO and the alchemy addon messages) stays as it is unless
  the owner wants new data on screen.

**Blocked by:** owner direction on the look.
