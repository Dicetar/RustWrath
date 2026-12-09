# 33 — Alchemy window: a new, modern design

**Status:** blocked 2026-12-09 on owner direction (below); proposed 2026-12-05, not started.
Owner priority: later.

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

## Decision needed from the owner (2026-12-09)

Nothing else blocks this. Answer these four and the redesign can start:

1. **Visual target.** What is "like in wow forever" concretely? A screenshot, an addon or UI
   pack, or that server's interface? Please attach or name the one to match.
2. **First pass.** All four pages (Cauldron, Still, Book, Primer) or the Cauldron first?
3. **Reskin or rework.** The same slots, steppers and buttons in modern art, or a new layout?
   The server protocol stays as it is either way unless you want new data on screen.
4. **Art direction.** Dark or light, flat or gradient, the accent colour, a font family, and
   whether you want open/close/page animations (Lua allows at most 32 upvalues per function).

Recommended default if you have no preference: keep the controls and pages, reskin the
Cauldron page first in dark flat art with one accent colour and no animations, and review it
in `.scratch/project-b/alchemy-harness` before the other pages.

**Blocked by:** owner direction on the look (the four answers above).
