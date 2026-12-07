# Owner run sheet for the private-alpha route and outstanding visible checks

Status: ready to merge
Owner: Pi / ClaudeJr
Branch: docs/owner-run-sheet
Issue: none
Next: Integrator reviews and lands the owner run sheet; owner performs the packaged/runtime checks in `.scratch/project-b/owner-run-sheet-2026-12.md`.

## Scope and starting evidence

Started 2026-12-07 from `origin/main` at `19bfaddd4432745386beb8493a3a9615ec5fd489`. Task note was pushed first (Markdown only; no CI). The integrated checkout has pre-existing local changes in `Cargo.lock` and untracked `.scratch/project-b/diagnostics/launcher-20261108-001747-093/`; they are untouched. The separate remote branch `origin/docs/ticket-reference-repair` is not this task and was left alone.

This sheet gathers visible/in-game work into one owner-controlled session. It does not deploy scripts, mutate server/DB state, enter credentials, or claim gameplay acceptance. Follow `docs/agents/local-launch.md` and `docs/launching.md`; use only the named client/profile and preserve evidence by filename. Do not put credentials, addresses, game data, or logs in the public repository.

## Verification

No build, test, client, server or database was run. This is documentation work; no CI run is expected. Current `origin/main` and relevant source/ticket/task-note references are being revalidated before finalizing the checklist.

## Result

Added `.scratch/project-b/owner-run-sheet-2026-12.md`: one route-ordered owner session from package/launch through login, realm/roster, addon checks, Firna/Northshire, optional guild/LFG/instance/Wintergrasp checks, combat/quest/death/reconnect, reload and Souls world checks. Each step names observable pass/fail outcomes, evidence filenames and ticket/task-note linkage. Second-machine/package prerequisites are separate. The sheet excludes Souls ranged combat/alchemy, does not schedule server or DB mutations, and marks WM receiver/context integration as a separate workstream rather than pretending it can be tested in the alpha route.

Revalidation: fetched `origin/main` at `19bfaddd4432745386beb8493a3a9615ec5fd489`; confirmed issue 05/12/19–28/31 bodies and dated audit update 2026-12-05; reviewed current launch guide, local-launch evidence filenames, release-campaign gates, and the 2026-12-02/06 owner-check handoffs. Current source confirms issue 16/17 are separate and still lack receiver/context runtime acceptance. Issue 15/ADR-0002 and `benilla_app::live` confirm the developer dx function-body hotpatch is distinct from dylib swapping.

Checks: `git diff --check` and source/status review only. No Cargo, Python tests, client, server, DB, game data, process inspection or live action was performed. Documentation-only push; **no CI run**.

Next: owner executes only the authorized route and available prerequisite checks, records pass/fail/not-run against each ticket, and preserves/redacts private evidence before sharing. Integrator lands this branch. This sheet is a checklist, not runtime evidence or a claim of alpha readiness.
