# Agent task: landing rehearsal for the 2026-12-04 agent branches

Branch: `chore/landing-rehearsal-2026-12-04`, local only, cut from local `origin/main`. Your own worktree only.

## Goal
Twelve unmerged local branches from today's agent work need to land. Find the merge conflicts and cross-branch breakage before the owner lands them.

All twelve live in other OpenCode worktrees of the same repository, so they are visible as local branches (`git branch --list`):
`fix/player-diagnostics`, `feat/wm-action-sent-non-cast`, `fix/generation-aware-cleanup`, `feat/m2-track-error-ledger`, `fix/refuse-partial-route-profile`, `docs/m2-version-census`, `fix/moving-correction-tolerance`, `feat/reload-cache-rollback-revision`, `feat/content-offer-identity`, `docs/addon-api-gaps`, `feat/addon-natives`, `feat/addon-secure-handlers`.

## Steps
1. Merge them one by one, in the order above, into the rehearsal branch with `git merge --no-ff`.
2. Resolve each conflict preserving both sides' intent. Record each one: files, what clashed, how you resolved it.
3. After all merges, review the integration points by reading source: duplicate test names, functions or `use` items defined twice, a signature changed on one branch and called the old way on another (for example `quest_trace.rs` is edited by player-diagnostics, reload-cache and content-offer; `wrath.rs` by several branches; `wrath_security.rs` by both addon branches). Fix semantic breaks in the rehearsal branch and list them.
4. Write `.scratch/project-b/handoffs/2026-12-04-landing-rehearsal-result.md`: the merge order, every conflict and its resolution, the semantic fixes, and the risks left for CI.

## Rules
- No Cargo, no client, no server, no push. Do not modify the twelve source branches. Commit only on the rehearsal branch.
- Keep `rustfmt --edition 2021 --check` clean on every touched .rs file.
- Do not touch alchemy (`integrations/ale/rustwrath_alchemy*`, alchemy docs).
