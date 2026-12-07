# Ticket 15 hot-patch decision

Status: ready to merge
Owner: Pi / ClaudeJr
Branch: docs/ticket-15-decision
Issue: 15-client-hotpatch
Next: Owner chooses whether to close C1/C2 as accepted slices, keep C3 as a long term proposal, or create a narrower native-module acceptance ticket.

## Revalidation

`origin/main` contains the C1/C2 implementation slices and the live-code launcher path:

- `tools/launch-client.ps1 -LiveCode` rejects release and release-set launches, selects a
  `dx` version matching the `subsecond` lock entry, verifies the RustWrath patched-dx marker,
  records `launch.txt` and starts `dx serve --hot-patch --package benilla --bin benilla` with
  `hotpatch,live_code`.
- `crates/benilla-app/src/live_code.rs` provides the `LiveCodePlugin`, patch announcement, one
  frame of `Rederive`, and the `call` wrapper for long-lived loops. It documents the reachable
  function-body boundary and the restart-required cases.
- `crates/benilla-app/src/live.rs` provides the `run` dispatcher for changed system parameter
  state and the named `LiveValue` store for state whose layout cannot change in memory. New
  settings are read by name from the live configuration table. The module explicitly keeps
  changed ECS/long-lived layouts, new dependencies, plugins, and Bevy upgrades on the restart
  side of the boundary.
- The source also contains C1/C2 supporting seams for staged profile/assets and UI reload, and
  the ticket 31/32 slices provide the versioned client-content publication work. These are source
  paths and contract evidence; no live client run was performed in this revalidation.

ADR-0002 is still marked **Proposed**. Its `Host`/publication design covers verified native pose
and movement modules with staged canaries, health, quarantine, rollback and persistent state. It
does not make arbitrary process-held dylibs safe to unload, nor does it provide a general ABI
contract for swapping an already loaded presentation library.

## C3 decision

C3 is the optional native presentation-module swap without a client restart at a safe state
boundary. There are three choices:

1. **Close ticket 15 as C1/C2 complete and leave C3 as an owner goal.** This matches the current
   evidence. The developer `dx` path already patches function bodies during a source session;
   the module host already supports a constrained verified pose/movement seam. The remaining
   arbitrary dylib swap has no accepted runtime proof or ABI/unload contract.
2. **Keep ticket 15 open as a C3 design/implementation ticket.** Before code, owner approves the
   module kind(s), ABI and host-version contract, publication directory and digest rules, safe
   activation boundary, failure/rollback behavior, and whether the old library remains mapped.
   The existing ADR-0002 proposal is the starting point, but it needs owner acceptance and a
   visible run before the ticket can close.
3. **Split C3 into a narrower native pose/movement acceptance ticket and close ticket 15's C1/C2
   umbrella.** This uses the existing `benilla_hotpatch` host and ADR-0002 seams, with acceptance
   limited to the module kinds already represented there. It avoids promising arbitrary dylib
   unloading and makes the remaining work measurable: owner approves ADR-0002, then runs staged
   A/B/rollback and failure recovery on an authorized client slot.

**Recommendation:** choose option 3 if native presentation work is still wanted; otherwise choose
option 1. Close C1/C2 as source-complete slices with the existing owner-run visible proof still
tracked by their tickets. Keep arbitrary native dylib replacement out of the acceptance wording
until the ABI, state-boundary, retention, and rollback rules are approved.

## Owner action after the decision

- Option 1: mark C1/C2 accepted where their individual tickets have visible evidence, close 15,
  and retain C3 as a new owner decision/ticket.
- Option 2: leave 15 open and assign the design gates above; no implementation should begin before
  ADR-0002 is accepted.
- Option 3: create the narrower pose/movement acceptance ticket, link ADR-0002, and define the
  owner run packet for stage, canary, activation, failure, rollback, and restart recovery.

## Checks

Read ticket 15, ADR-0002, `tools/launch-client.ps1`, `crates/benilla-app/src/live_code.rs`,
`crates/benilla-app/src/live.rs`, and the current hotpatch handoff material. No Cargo, Rust
compiler, client, server, database, network service, or live session was run. `git diff --check`
passed. Markdown-only branch; no CI run is expected.
