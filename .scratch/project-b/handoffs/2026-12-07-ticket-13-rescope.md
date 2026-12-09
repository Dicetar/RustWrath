# Ticket 13 combat authority re-scope

Status: ready to merge
Owner: Pi / ClaudeJr
Branch: docs/ticket-13-rescope
Issue: 13
Next: Owner decides whether to close ticket 13 as superseded or rewrite it around the settled Souls client-authority seam.

## Decision brief

Ticket 13's original subject is **server-authoritative dodge (experimental combat v1)**. Its
acceptance asks for a server monotonic dodge window, authoritative stamina state machine,
duplicate/ordering handling, server hit-outcome propagation, and one live enemy telegraph/dodge
fight.

The owner decision recorded in
`docs/architecture/souls-combat-client-authority.md` supersedes that authority model:

- The Souls client owns weapon collision, dodge/guard/parry outcome and client-only stamina.
- The client reports `SwingStart`, `SwingHit`, and `StrikeVerdict` through the planned extension
  path; the server applies damage through stock functions.
- For incoming strikes, the client judges the verdict; the server uses a 120-degree cone fallback
  if no verdict arrives shortly after cast end.
- The offline `benilla-combat-core` and `docs/opencode/combat-core-integration.md` retain useful
  session/sequence validation and lifecycle concepts, but they explicitly do not establish a live
  server-authoritative path.

## What remains valid

1. The normal stock damage/proc/threat/loot/log path must remain authoritative for the damage that
   the server applies after a client verdict. A thin server adapter must preserve the existing
   `DealDamage` path and must not bypass it with a global zero-damage or early return.
2. Session/player/sequence/revision validation remains useful at the client-to-server extension
   boundary. Reconnect, stale and duplicate reports need explicit refusal semantics even though the
   gameplay verdict is client-owned.
3. The server fallback for a missing or late `StrikeVerdict` is a legitimate server responsibility,
   but it is not the old server-authoritative dodge window or stamina machine.
4. One pinned Firna-versus-kobold fight remains a valuable owner-run acceptance route, with visible
   refusal text and stock loot/XP evidence. Its expected authority must follow the Souls document.

## What is superseded

- Server monotonic `[start,end)` dodge eligibility as the authority for the player's dodge.
- Server-owned stamina `Ready -> Windup -> Active -> Recovery`, stamina spending and regeneration.
- A server allowlist that decides whether the player's dodge evades a hit.
- Requiring every melee/spell/periodic/split/shield/environmental source to enter one server dodge
  outcome graph for the Souls player dodge.
- Treating `CombatCore::EnemyHit` as a network or live damage proof. The integration note already
  says it is an offline model event.

## Recommendation

**Close ticket 13 as superseded**, and create a replacement only if the owner wants a separately
tracked implementation ticket. The replacement should be narrowly titled around the settled
client-authority boundary, for example: “Souls verdict transport and stock damage fallback.” It
should specify the actual wire messages, server validation/refusal, fallback timing, stock damage
application, and one visible combat proof. It should not retain the old server stamina state
machine or broad path-by-path dodge call graph.

Alternative: rewrite ticket 13 in place. This keeps traceability but preserves a misleading title
and old acceptance wording in history. Cost is a careful rewrite of the acceptance list and links.

No code should be written until that choice is made. Once decided, the next slice is the extension
carrier/server adapter and owner-run proof; the excluded ranged and alchemy files stay outside it.

## Evidence and checks

Revalidated source and docs against `origin/main` at the branch base. `git diff --check` passed.
No Cargo, Rust compiler, client, server, database, or live combat was run. This is a decision brief;
no implementation claim is made.
