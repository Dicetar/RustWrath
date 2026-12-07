# G06 session-delivery capacity contracts

Status: ready to merge
Owner: Pi / ClaudeJr
Branch: docs/g06-capacity-contracts
Issue: G06-01 through G06-13
Next: Owner approves or revises the bounds and overload outcomes; implementation tickets can then be assigned one channel at a time.

## Decision requested

Approve one capacity and overload contract for each G06 channel before implementation begins. The
numbers below are engineering proposals grounded in the current `origin/main` source and the
existing bounded session-delivery design. They are not runtime measurements. The implementation
must expose refusal, retirement, disconnect, expiry, or dropped-gap evidence at the boundary that
made the decision; a blocking `send` on the render thread, a worker holding a lock, or silent loss
of reliable gameplay is not an acceptable implementation of any row.

The contracts separate reliable state transitions from replaceable observations and from ownership
handles. A stalled consumer therefore has a defined result instead of an unbounded allocation.
Credentials, chat bodies, and action payloads must never be included in diagnostics.

## Shared rules

- Every bound counts queued logical entries and, where payload size can vary, also caps retained
  bytes. The implementation owns the counters and reports current depth, peak depth, refusals,
  expiries, and terminal/disconnect reason without recording secret or chat contents.
- Producers use nonblocking admission. A full queue returns a typed result to the caller or
  terminates the affected session through the existing lifecycle path. No producer waits for a
  render-frame consumer.
- Reliable gameplay, lifecycle, mutation, and ownership transitions retain FIFO order. They are
  never evicted to make room for a newer entry.
- A replacement is allowed only for a documented latest-value observation or a movement entry
  that the existing outbox contract already identifies as replaceable. Replacements increment a
  coalesced/replaced counter; drops of telemetry increment a gap counter.
- A scope or generation barrier resolves retained work exactly once. An accepted request whose
  server outcome is no longer knowable becomes `Unknown` with its scope, while work refused before
  admission becomes `Rejected` with the capacity or lifecycle reason. Nothing is replayed merely
  because a channel was full or a publisher reconnected.
- Shutdown closes admission, drains or retires owned state, and lets worker threads leave without
  a sender blocked on a receiver that will only be dropped after `join`.

## Channel contracts

### G06-01 — `WrathParkedCommand`

**Source seam:** `WrathControl::park_serve` and the parked worker's `try_iter`.

**Bound:** 32 queued commands per parked worker, plus a retained slot for one pending read-only
refresh (`Enumerate`, `RefreshRealms`, or `RealmSplit` for the same current scope). Cap retained
variable-size `Create`, `Delete`, and `Rename` payloads at 64 KiB total.

**Full behavior:**

- Identical read-only refreshes coalesce in place and increment `coalesced_refreshes`.
- `Create`, `Delete`, `Rename`, `Realm`, `Enter`, `LeaveRealm`, `CancelWorld`, `Close`, and
  `MulticlassRequest` are reliable ordered controls. A full queue refuses the new command to the
  caller with a typed `ParkAdmission::Full`; it does not evict an older mutation.
- `Close` and the scope's terminal command retain one reserved control slot. If that slot cannot
  be reserved, the parked session is closed through the existing worker retirement path and the
  refusal is recorded.

**Observation:** report depth, peak, accepted, coalesced, refused, and reserved-terminal counts;
include the parked session generation and command class, never request contents. Tests must fill
the queue with the worker stopped, prove mutations remain ordered, and show that close/shutdown
still completes.

### G06-02 — `WrathSessionEvent`

**Source seam:** `WrathControl::start` / `take_session_events` and the worker's session-reply
queue.

**Bound:** Keep the existing proposed contract: `WRATH_SESSION_REPLY_CAP = 4096` ordered
lifecycle/reply entries, `WRATH_SESSION_REPLY_HIGH_WATER = 2048`,
`WRATH_SESSION_REPLY_LOW_WATER = 1024`, two reserved terminal slots,
`WRATH_DRAIN_CEILING = 512`, and a 2 ms drain budget. Observation snapshots remain coalesced by
key, so they do not grow the queue without limit.

**Full behavior:** coalesce observations, then apply cancel-aware producer backpressure between
complete packets. If the hard cap remains full, end the affected worker through the existing
controlled bounded-backlog terminal path. Do not discard an arbitrary gameplay reply and do not
allow the terminal edge to sit behind the FIFO. On a terminal barrier, stale queued work is
retired as scoped delivery and is not sent into the next session.

**Observation:** retain the current queue depth, peak, delivered, coalesced, backpressure, and
controlled-overload counters in `SessionReplyStats`; log only counter changes with epoch/world
scope. The owner must observe ordered quest/loot replies, terminal delivery, and relog admission
under a stopped or stalled frame consumer. The existing source contract is documented in
`docs/architecture/bounded-session-delivery.md`; this row approves it for the G06 series without
claiming runtime validation.

### G06-03 — publisher retirement handles

**Source seam:** `WrathControl::publisher_retiring` / `publisher_retiring` handoff and
`PublisherManager` ownership.

**Bound:** At most 4 retiring publisher handles per Wrath worker, plus the current publisher. A
replacement proposal may not create a fifth retirement while any prior handle is still live.
The handle list is an ownership bound, not a byte queue; each handle's implementation must retain
its own bounded observation retry and action state.

**Full behavior:** refuse replacement admission with `PublisherAdmission::Retiring` and keep the
current publisher when the retirement bound is reached. Never drop a handle to force progress and
never overlap two admitted replacements for one ownership slot. On shutdown, stop all handles
with the existing bounded stop window, retain handles that report pending, and finish only after
explicit stopped evidence or the session's terminal retirement policy.

**Observation:** report current/peak retiring count, replacement refusals, stop requests,
stopped completions, and pending age. A replacement is accepted only after the previous owner has
acknowledged retirement; tests must stall retirement while requesting another replacement and
must prove no sender is blocked during shutdown.

### G06-04 — Wrath character and realm picks

**Source seam:** `wrath_pick_admission` and the `WrathPickQueue` receiver.

**Bound:** 16 queued pick/control requests per application scope, with one reserved close or
cancel slot. Retain at most one identical read-only roster/realm refresh per current session
scope. Cap retained rename/create strings and all queued variable payloads at 64 KiB total.

**Full behavior:** refreshes coalesce; `Enter`, `Realm`, `Create`, `Delete`, `Rename`, and
explicit close/cancel remain ordered and reliable. A full mutation queue returns an explicit
rejection to the originating UI action. A request carrying an older login/world generation is
rejected before it can call `start`; it must not be queued behind a newer generation. A full queue
never causes an older mutation to be discarded.

**Observation:** report depth, peak, generation, accepted, coalesced, refused, stale-generation,
and close-reservation counts. The caller-visible refusal is the acceptance evidence; source tests
must exercise a stopped admission consumer and verify mutation order and retired-generation
rejection.

### G06-05 — Wrath login requests

**Source seam:** `wrath_login_admission` and `WrathLoginQueue`.

**Bound:** One pending request per login generation, with at most two generations retained during
a replacement race: the currently running attempt and the newest pending attempt. Retained
credential strings are bounded to the existing protocol field limits plus a 16 KiB aggregate
safety cap; no third request is accepted while older state is being retired.

**Full behavior:** a newer generation supersedes the pending older generation before execution and
sets `login_abandon` for an older running attempt. The caller receives a generation-specific
`Superseded` or `Full` result where the existing UI seam supports one; otherwise the admission
counter is the evidence and the old worker emits its normal cancellation terminal. Credentials are
cleared when a request is superseded, refused, or consumed. Never log credentials, include them in
error text, or leave them in a diagnostic snapshot.

**Observation:** report pending count, generation transitions, superseded/refused counts, and
credential-cleared count without usernames or payloads. A stopped login consumer must retain only
the intended newest bounded state; tests must demonstrate that an old generation cannot start after
a newer one.

### G06-06 — WM action requests

**Source seam:** `wrath_wm_admit` and `benilla-wm-native::publisher::pump_actions`.

**Bound:** Preserve the existing 16 admitted/in-flight action cap. Add a pre-admission queue of at
most 32 requests or 256 KiB, whichever is reached first, and drain at most 16 requests per app
frame. Cancellation IDs are counted by G06-07 and do not consume action request slots.

**Full behavior:** publisher admission is nonblocking. A request beyond the queue or in-flight cap
gets an explicit `Rejected(Capacity)` `ActionResult` through the broker. The broker must answer
that refusal even if the app cannot currently admit the action. Accepted requests keep admission
order and remain subject to the existing scope/deadline rules. A full queue never evicts an
accepted action or invents a result.

**Observation:** retain received, admitted, refused, completed, in-flight, queued count/bytes,
peak, and per-frame drain counters. Do not record intent text or action payloads. The existing
Rust source tests already establish the 16 in-flight behavior; the missing evidence is a stopped
admission consumer, bounded bytes, explicit refusal, and the 16-action ceiling together.

### G06-07 — WM cancellation IDs

**Source seam:** `wrath_wm_admit` cancellation handling and `WrathWmActions::cancelled`.

**Bound:** Retain at most 64 unique cancellation IDs and 32 KiB of ID bytes, with a per-ID expiry
of 30 seconds or the current session/world scope barrier, whichever comes first. Duplicate IDs are
coalesced and counted. The cancellation set is separate from the 16 admitted action slots.

**Full behavior:** a cancellation received before its matching request is retained only within the
bound and expiry window. If the bound is full, return `Rejected(CancelCapacity)` to the
cancellation caller when that seam supports a result; otherwise record the refusal and do not
pretend the later request was cancelled. A matching request that arrives before expiry is rejected
or resolved as cancelled, never admitted. Expired IDs are removed and counted; a late request then
follows normal admission and is not retroactively cancelled.

**Observation:** report unique count, bytes, coalesced duplicates, refused, matched, expired, and
scope-retired IDs. Never log the IDs themselves. The stopped-consumer test must burst cancels before
requests and prove that every retained cancellation wins over its matching request.

### G06-08 — WM action results

**Source seam:** `WrathWmActions::answer` and `publisher::pump_actions` result delivery.

**Bound:** Retain at most 64 terminal `ActionResult` values or 256 KiB, whichever comes first,
when the publisher/socket consumer is absent or stalled. Drain at most `MAX_RESULTS_PER_TICK`
per publisher tick as today; the bound must apply before `try_iter` can collect an unbounded
channel. One result per request ID is retained, and result expiry is 30 seconds or the scope
barrier.

**Full behavior:** an accepted action's result is delivered once if possible. If result retention
is full, the broker records `Unknown(ResultCapacity)` and retires the request rather than silently
retrying or duplicating a server outcome. If a socket send fails, keep only the bounded result
policy's terminal evidence and increment an action error counter; reconnect must not replay an
already accepted server action. Scope retirement resolves remaining accepted actions as `Unknown`
and unadmitted work as `Rejected`.

**Observation:** report result depth/bytes/peak, delivered, send errors, expired, duplicate-ID
suppression, and unknown-on-overload counts. Do not include detail strings that can contain chat or
credentials. A stopped result consumer must leave bounded memory and distinct evidence for one
refused, one unknown, and one delivered outcome.

### G06-09 — shared `ClientCommand` ingress

**Source seam:** `net::io::spawn_net` command sender and `wrath_tap_commands` / the donor writer
path.

**Bound:** Preserve the existing 4096-entry outbound outbox and its separate 64-entry movement
replacement threshold. Add an upstream nonblocking admission bound of 512 commands or 1 MiB,
whichever comes first, with a per-frame tap drain of 64. Movement is the only replaceable class:
at its existing threshold, replace the older movement command for the same movement stream.
Critical actions, logout, transfer, and other reliable commands are refused with an explicit
`CommandRefusal` when the bound is full.

**Full behavior:** accepted critical commands preserve order and are never evicted by movement.
Movement replacement increments a replacement/gap counter and must not replace a critical command.
The donor and Wrath paths use the same admission shape but retain their separate mode semantics;
Wrath scope tags are not imposed on donor packets. A closed writer returns a typed refusal or the
existing receipt's terminal rejection, and no blocking send occurs on the render thread.

**Observation:** report queued count/bytes, movement replacements, critical refusals, closed-writer
refusals, drain count, outbox depth, and receipt terminal counts. Keep command payloads out of
logs. Tests must stop the downstream writer and burst both movement and critical actions, then
verify bounded storage, order, replacement scope, and receipts in donor and Wrath modes separately.

### G06-10 — donor session events

**Source seam:** donor `spawn_net` event sender and the donor net drain.

**Bound:** 4096 ordered donor gameplay/lifecycle events, 2 reserved terminal slots, and a 512
per-frame drain ceiling with a 2 ms budget. If donor events have an observation class, coalesce only
explicit absolute snapshots by key; do not apply Wrath epoch/world filtering or terminal semantics
that are not part of the donor protocol.

**Full behavior:** above high water the donor reader applies cancel-aware backpressure between
complete packets. At the hard cap, terminate the donor connection through its explicit disconnect
path, preserving terminal evidence in reserved capacity. Reliable events are never silently
removed to make room. The donor terminal policy must identify whether the connection ends as lost,
closed, or refused, without synthesizing Wrath scope tags.

**Observation:** report depth, peak, delivered, coalesced, backpressure, and disconnect-on-overload
counters under a donor-specific health surface. Keep donor packet payloads out of diagnostics. A
stopped donor frame consumer must show ordered gameplay and terminal behavior or an explicit donor
disconnect.

### G06-11 — donor parked controls

**Source seam:** `net::io::Parks` park sender and its donor read loop.

**Bound:** 32 queued donor park controls, one reserved close/cancel slot, and 64 KiB total for
variable request fields. Coalesce only identical read-only refreshes for the current donor scope;
retain mutation and selection controls in order.

**Full behavior:** a full queue returns a typed refusal to the donor UI caller; it does not evict an
older character or realm mutation. Close and shutdown remain admissible through the reserved slot.
Writer ownership and donor park state remain intact after a refusal, and the contract does not
borrow Wrath's epoch filtering.

**Observation:** report depth, peak, accepted, coalesced, refused, close-reserved, and shutdown
completion counters, with donor scope identity but no request bodies. The stopped parked-reader
case must prove ordered mutations, explicit excess refusal, and successful shutdown.

### G06-12 — donor login requests

**Source seam:** `Parks::login_rx` and the donor login loop.

**Bound:** One pending login per generation and at most two retained generations during a
replacement race, with a 16 KiB aggregate credential buffer. The bound applies before the donor
reader's `collect` or replacement logic; no unbounded queue may hold abandoned secrets.

**Full behavior:** the newest generation replaces a pending older generation and cancels an older
running attempt through the donor's existing abandon mechanism. A full or invalid generation is
explicitly refused. Credentials are cleared on consume, supersede, refusal, expiry, and scope end;
no credential value appears in logs, counters, traces, or error strings.

**Observation:** report pending generations as counts/monotonic IDs only, superseded, refused,
expired, cancelled, and cleared counts. The stopped-consumer test must prove that old credentials
are not retained beyond the two-generation bound and that a newer login cannot be followed by an
older one.

### G06-13 — donor socket writer transfer

**Source seam:** `WriterSwap` and `writer_loop`.

**Bound:** One current writer plus one pending `Install` or `Reclaim` transfer. A second install
or reclaim cannot queue behind an unacknowledged transfer; total retained transfer metadata is
bounded to 16 KiB, excluding the owned socket writer itself.

**Full behavior:** the read side sends a nonblocking transfer request and waits for an explicit
acknowledgement before treating ownership as changed. A pending replacement is refused or folded
into the one latest compatible install only when no live writer can be lost; `Reclaim` is never
coalesced away. If retirement is stalled, keep the current owner and return `WriterTransferBusy`
to the caller. A live socket is never silently dropped, and `writer_loop` can exit when all app
senders close without a sender blocked on the swap channel.

**Observation:** report current owner state, pending transfer, accepted/refused transfers,
acknowledged installs/reclaims, transfer age, writer send failures, and shutdown completion. Do not
log socket addresses or payloads. The stopped-writer test must demonstrate bounded transfer state,
no silent live-writer loss, acknowledgement before replacement ownership, and clean shutdown.

## Evidence and approval gates

This note is source-derived, not a runtime claim. The relevant current observations are:

- `wrath.rs` already exposes a bounded session-reply design with reserved terminal handling and
  per-frame drain limits; `docs/architecture/bounded-session-delivery.md` records its rationale.
- `WrathWmActions` already keeps an admitted/in-flight map whose current behavioral tests preserve
  the 16-action cap and answer admitted requests.
- The shared outbound outbox already has a 4096-entry bound and a separate 64-entry
  movement-only replacement threshold; G06-09 preserves that distinction while adding an
  upstream admission result.
- `spawn_net` currently constructs several `crossbeam_channel::unbounded` channels for donor
  events, commands, park requests, login requests, and writer swaps. Those channels remain
  implementation work until the owner approves this contract.
- `publisher::pump_actions` currently sends requests/cancels into the bridge and collects at most
  `MAX_RESULTS_PER_TICK` results, but that tick limit alone does not bound the bridge's retained
  result channel. G06-06 through G06-08 therefore specify admission and result bounds separately.

Before implementation is accepted, the owner should approve or revise:

1. the numeric bounds and whether count, bytes, or both are the governing limit;
2. the reliable versus replaceable class of every command/event type;
3. the exact caller result type for each refusal;
4. the terminal/disconnect policy for G06-02 and G06-10;
5. the diagnostic counters and redaction rules; and
6. one stopped-consumer test assignment per channel, with no live account action required.

No Cargo, Rust compiler, client, server, database, network service, or stress test was run. No
implementation was included. `git diff --check` is the pre-push check for this documentation-only
branch; no CI run is expected for Markdown-only changes.
