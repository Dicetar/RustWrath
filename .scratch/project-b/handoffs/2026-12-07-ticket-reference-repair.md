# Repair retired references in the issue tickets

Status: ready to merge
Owner: OpenCode / DeepSeek
Branch: docs/ticket-reference-repair
Issue: none
Next: Integrator reads the diff and lands it; no owner action and no code follow-up.

## What this is

Queue item 1 of the 2026-12-07 ticket run: tickets that cited documents deleted by `da654b846`
or paths/commits that are not on `origin/main`. Base: `origin/main` at `19bfaddd4` ("Souls
shot: the weapon's own sounds..."). Docs-only; no crate, launcher or server file changed.

## What changed

| Ticket | Before | Now |
|---|---|---|
| 16 | Broken link to `docs/convergence/producer-proposal-r3-r4.md` | Names the retirement (`da654b846`), the last commit with content (`838b03f89`), and points at `docs/opencode/bridge-health-contract-v2.1.md`, which carries the R3/R4 policy (`world_generation`, four counters, receiver ack). |
| 18 | Broken link to `docs/architecture/release-matrix-2026-11-05.md` | Same retirement and last-commit note; says the F/D row definitions survive only as this ticket's tables A–F, so the 32-row denominator lives here. Also fixes the row that named the never-existing `crates/benilla-app/src/ui_quest_poi.rs` (`ui_quest_log.rs` + the protocol `quest_poi.rs` are the real owners) and two pre-existing shallow relative links. |
| 20 | Six hashes not on `main` | Already annotated by the 2026-12-04 audit status lines; the body no longer cites them as landed. Left unchanged. |
| 22 | `crates/benilla-app/src/preflight.rs` | `crates/benilla-dev/src/preflight.rs` (moved by `62fe30b05`). |
| 23 | `crates/benilla-app/src/net/gameplay{,/mover_control}.rs` | `crates/benilla-protocol-wrath/src/gameplay{,/mover_control}.rs`. |
| 30 | Three citations of the deleted `docs/opencode/live-change-integration.md` | A reference-repair block says the document is retired (last content `838b03f89`) and has no current home because Spellwright was scrapped (owner decision 2026-12-05); the inline citations are marked historical and the current contract is named. |
| 31 | Method line cited `docs/opencode/route-asset-handoff.md` | Points at the current route-asset facts, `docs/baseline/route-assets.md`, with the retirement/last-commit note. |
| 32 | Method line cited the deleted `docs/opencode/live-change-integration.md` | Retirement + last-commit note; current wire/health contract named. |
| AUDIT-2026-12-04 | Cross-cutting finding said these citations remained | Dated 2026-12-07 update records the repair and the two tickets (19, 21) that turned out not to cite any retired document. |

Ticket 29 still cites the retired document in several places, but 29 was dropped on 2026-12-05 and
is out of scope for this run; it is left as historical text.

## Checks run

- `git show da654b846 --stat`, `git log --all --oneline -- <path>` for each deleted document, and
  `git log --follow` for the moved source paths.
- `Test-Path` on every source path touched; grep of all issue files for the 19 filenames the
  retirement commit deleted; a relative-link resolution pass over every `.md` in
  `.scratch/project-b/issues/` (all resolve after the edits).
- One mistake to record: I ran `scripts/doc-links.py` once before noticing it shells out to
  `cargo doc`. It exited 0 ("doc-links ok"), but it is a doc build and the run should not have
  happened under the no-Cargo rule. Nothing else invoked Cargo, and no client/server ran.
- Not compiled, not run beyond that: no `cargo check/test`, no launcher, no `worldserver`/
  `authserver`, no client. Markdown-only push, so no CI run is expected.

## What is left

Nothing on this task. The owner-run halves of tickets 16-32 are unchanged; this branch only
repairs their references. Ticket 29's retired citations are a candidate for a later docs sweep if
the owner ever revives it.
