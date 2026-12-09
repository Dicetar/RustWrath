# Owner run sheet: Souls ranged and alchemy steps

Status: ready to merge
Owner: OpenCode / DeepSeek
Branch: docs/owner-run-sheet-ranged-alchemy
Issue: none
Next: Owner reads sections 8 and 9 before the next run; nothing else changed.

The 2026-12-07 owner run sheet left out Souls ranged combat and alchemy. Two new sections were added to
`owner-run-sheet-2026-12.md`, both marked separate from the alpha gate:

- **Section 8, Souls ranged combat**: the in-game checks at the end of
  `2026-12-07-souls-ranged-combat.md` (the "Not checked in game" and "Not done" lists, including the
  2026-12-08/09 hips, draw lift, weapon displays, ammunition and picking arrows up, kiting) and
  `2026-12-07-mob-projectile-polish.md`'s five-step arrow/frostbolt list, split into your own shots,
  mob projectiles, and feel/tuning. It names what could look wrong and what evidence to keep.
- **Section 9, Alchemy**: the window, primer/tooltips, distil, discovery, notebook, volatile pot, brew
  use, sludge and the Junk Bag cases, from the mock audit in `2026-12-09-alchemy-loop.md` and the
  2026-12-05 alchemy note. It also says what only the game can show (the mock half is already proven).

The "Revalidated scope and excluded items" list now says sections 8 and 9 cover these; ticket 33 and
excluded server actions stay out.

## Checks

- `git diff --check` passes. Markdown only; no CI run.
- Not run: Cargo, the client, the server, a database; nothing deployed.
