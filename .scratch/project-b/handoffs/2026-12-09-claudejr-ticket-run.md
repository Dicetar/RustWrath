# ClaudeJr ticket run 2: branches and what is left

Status: ready to merge
Owner: OpenCode / DeepSeek
Branch: docs/claudejr-ticket-run
Issue: none
Next: Integrator lands the four branches below after reading each diff and note; the owner then has the deploy and decision items listed at the end.

Base for every branch: `origin/main` at the time it was cut (2026-12-09, `6dc356a1a` or later). Docs and
`integrations/ale` branches run no CI; nothing here is Cargo-tracked.

## First queue (finished, merged)

Branches 16, 17, 13, 15, G06 and H01 were pushed by the previous session. Checked 2026-12-09: none of them is
in `git branch -r --no-merged origin/main`, so all are on main. Their notes are on main
(`2026-12-07-ticket-16-receiver.md`, `2026-12-07-ticket-17-wm-context.md`, `2026-12-07-ticket-13-rescope.md`,
`2026-12-07-ticket-15-decision.md`, `2026-12-07-g06-capacity-contracts.md`, `2026-12-07-h01-status.md`).
Not redone.

## This queue's branches

| Branch | Queue item | What it does | CI |
|---|---|---|---|
| `audit/server-not-live-2` | 0 and 1 | Finishes the server not-live route audit: every `server-rebuild-batch.md` item and the handoff's Server list classified as LIVE / NEEDS BUILD / DONE, with evidence. Carries the one ALE fix: a Souls strike on a stock training dummy now counts as landed and is given its damage back (the dummy's AI zeroes it before ALE's hook), capped at its last health point. New lupa test `integrations/ale/audit/souls_dummy_test.lua`. | none (Markdown + `integrations/ale`) |
| `docs/owner-decisions-brief` | 8 | One brief for every decision the owner holds: ticket 14's gate, ADR-0002, the 12340 behavioral port proposal, the alpha addon set, the G06 capacity contracts, ticket 13, ticket 15, and the 10/30 subject. Options, cost, one recommendation each. | none |
| `audit/alchemy-loop` | 2 and 3 | Drives the whole alchemy loop (ingredient, volatility, discovery, notebook, brew, use) through a mock server with the real scripts: 38 checks, all passing. Adds the Junk Bag cases: reagents split across bags and the Junk Bag, an exact stack, and the bag disabled. No alchemy script needed a change. | none |
| `docs/owner-run-sheet-ranged-alchemy` | 4 | Adds section 8 (Souls ranged) and section 9 (alchemy) to the owner run sheet, with pass/fail expectations and the evidence to keep. | none |

## Verification recorded

- `python integrations/ale/audit/souls_dummy_test.lua` runner: `souls dummy: all ok`; the same test fails on `origin/main`'s script at "a dummy's zeroed strike is not landed twice". The existing `souls_shot_test.lua` still passes.
- `python integrations/ale/audit/alchemy_loop_test.py`: `alchemy loop: all ok` (38 checks, lupa Lua 5.2).
- The alchemy harness `test_all.lua` still passes before and after (it was not changed).
- `git diff --check` on every branch. No Cargo, client, server or database run; nothing deployed.

## What the owner still has to do

| Where | Owner action |
|---|---|
| Dummy fix | Copy `integrations/ale/rustwrath_souls.lua` into the server's `run\lua_scripts` (ALE reloads it), then hit a dummy with a Souls swing. |
| Decision brief | Answer its 8 sections; each unblocks a branch or ticket without more source work. |
| Run sheet | Run sections 8 and 9 (and the rest of the sheet) and record pass/fail. |
| Server | Three items can only move with a server build: the Spellmaking submit shim (owner: still wanted?), the S01 `SoulsMeleeHit` procs patch (in the repo, not deployed), and the one-line mod-ale `DealDamage` spell-form fix. |

## Candidates for new tickets

1. **Stock training dummies never reset.** The ALE fix restores a strike's damage, but a stock dummy keeps
   the lost health (its C++ AI has no regen). Either give them a reset or point testers at the RustWrath
   test-crate dummy (820000), which resets 5 s after the last hit.
2. **`mod-ale` `DealDamage` with a spell id deals 0** (`UnitMethods.h:2498` never copies the damage into
   `SpellNonMeleeDamage`). One line, but it needs a server build.
3. **`rw_native` precomputed spell marks** (`CONTRACT.md:306`): a live-loaded spell never crits until a
   restart. The script-side crit roll is the current workaround.
