# Repair retired references in the issue tickets

Status: in progress
Owner: OpenCode / DeepSeek
Branch: docs/ticket-reference-repair
Issue: none
Next: Patch the dead links in issues 16, 18, 22, 23, 30, 31 and 32, record 19/20/21 as already clean, push, and append the audit update.

## What this is

Queue item 1 of the 2026-12-07 ticket run: tickets that cite documents deleted by `da654b846`
or paths/commits that are not on `origin/main`. Base: `origin/main` at `19bfaddd4` ("Souls
shot: the weapon's own sounds..."). Docs-only: no code, no Cargo, no client, no server.

## Findings (before edits)

| Ticket | Dead reference | Current home / action |
|---|---|---|
| 16 | `docs/convergence/producer-proposal-r3-r4.md` (deleted) | Content adopted by `docs/opencode/bridge-health-contract-v2.1.md`; last content at `838b03f89`. Repoint. |
| 18 | `docs/architecture/release-matrix-2026-11-05.md` (deleted) | F/D row definitions exist only as this ticket's diagnostic tables; last content at `838b03f89`. Replace the link with a summary. |
| 19 | none found | Grep for every file deleted by `da654b846`: no citation remains. Nothing to change. |
| 20 | six hashes not on `main` | Already annotated in the 2026-12-04 audit status lines; the body no longer cites them as landed evidence. Nothing further. |
| 21 | none found | Same as 19. |
| 22 | `crates/benilla-app/src/preflight.rs` | Moved to `crates/benilla-dev/src/preflight.rs` by `62fe30b05`. Repoint. |
| 23 | `crates/benilla-app/src/net/gameplay{,/mover_control}.rs` | Moved to `crates/benilla-protocol-wrath/src/gameplay{,/mover_control}.rs`. Repoint. |
| 30 | `docs/opencode/live-change-integration.md` (deleted) | No current home: its subject (Spellwright) was scrapped 2026-12-05 (`docs/baseline/owner-decisions.md:101`). Summarize the content and name the last commit. |
| 31 | `docs/opencode/route-asset-handoff.md` (deleted) | Route asset facts live in `docs/baseline/route-assets.md`. Repoint. |
| 32 | `docs/opencode/live-change-integration.md` (deleted) | Same as 30; the current wire/health contract is `docs/opencode/bridge-health-contract-v2.1.md`. Repoint. |

Ticket 29 also cites the deleted document heavily, but 29 is dropped (owner decision 2026-12-05)
and out of scope for this run; it stays as historical text.

## Checks run

- `git show da654b846 --stat` and `git log --all -- <path>` for each deleted document.
- `Test-Path` for every cited source path; grep of all issue files for the 19 filenames the
  commit deleted.
- Source and history review only. Not compiled, not run.
