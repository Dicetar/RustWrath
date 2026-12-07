# Ticket 17 WM native state context handoff

Status: in progress
Owner: Pi / ClaudeJr
Branch: docs/ticket-17-wm-context
Issue: 17
Next: Record the current RustWrath source coverage and the precise wm-project lifecycle/context work that remains.

## Revalidation

Revalidated against `origin/main` at `d73ca9fec73cd615927a137dc7e87e8899de9a58`.
The RustWrath-side integration is already present:

- `integrations/wm-native/src/wm_native/runtime.py` composes one store, receiver and loader,
  supports no-token disable/fallback, reports live health, and makes `close()` idempotent.
- `integrations/wm-native/src/wm_native/context_adapter.py` exposes only fresh native snapshots and
  composes native-first with an existing fallback loader.
- The checked-in WM lifecycle changes described by the current v2.1 contract are reflected in the
  source checkpoint: `AutoplayService.run_forever` starts the optional runtime, passes its loader to
  the three existing session/chat context paths, records startup failure, and closes it in `finally`.
- `build_session_context_pack` and `build_chat_world_context` preserve the DB loader when native
  state is missing or stale.

No RustWrath source change is needed for this slice.

## WM-project handoff (separate repository)

The WM owner should carry this list into `D:\Projects\wow\server\wm-project` on its own branch:

1. Keep `src/wm/autoplay/service.py` as the single owner of one
   `NativeObservationRuntime` per `run_forever` lifetime. Start it after the runtime marker and
   active-player selection, pass the configured `player_guid` as `allowed_player_guid`, and treat
   missing `WM_NATIVE_OBSERVATION_TOKEN` as the normal DB-only path.
2. On `NativeObservationStartupError`, record the existing `native_receiver_unavailable` issue,
   leave the runtime unset, and continue the existing autoplay loop with the DB loader. Do not add a
   second receiver or restart supervisor.
3. In the existing `finally`, call `close()` once when present, clear the service reference, and
   write the normal stopped marker. `close()` must invalidate the store and repeated close must stay
   safe; health must come from `runtime.health()` so a failed thread cannot look healthy because it
   started earlier.
4. Thread `runtime.loader` through the existing calls to `build_chat_world_context` and
   `build_session_context_pack` (chat, ambient, and validated-draft/session paths). Do not create a
   new orchestration or command path.
5. In `build_session_context_pack`, wrap the native loader around
   `LatestNativeContextSnapshotLoader` with `FallbackNativeContextSnapshotLoader`. A fresh accepted
   native snapshot wins; no token, wrong player, stale/expired state, disconnect, or receiver
   failure falls through to the existing DB snapshot loader.
6. Preserve the v2.1 payload fields, especially target `unknown` versus `none` and
   `visibility.complete == false`; do not infer a target or complete visibility from missing data.
7. Package/import `wm_native` from the WM project's owned `src` layout. Do not use an absolute path
   to an agent worktree or copy runtime files ad hoc.
8. Add/retain focused WM tests for no-token startup, invalid bind/start cleanup, native-first versus
   fallback selection, wrong-player/stale/disconnected fallback, health after receiver failure, and
   repeated shutdown. Run only the touched test files under the WM project's approved environment.
9. Owner runtime evidence must record the accepted player/session/world/sequence/revision/source
   timestamps, unknown target and incomplete visibility, plus startup/shutdown and context-read
   results. Keep credentials and raw private logs out of the public repository.

The WM checkout was inspected read-only and is independently dirty with unrelated work; its current
source already contains items 1–7, while items 8–9 remain verification work. Do not reset or clean
that checkout.

## Checks

`git diff --check` will be run before commit. No Cargo, Rust compiler, client, server, WM process,
DB, or socket runtime was started. Python pytest is unavailable in the installed interpreters, so no
pytest command was run for this documentation-only branch.

## Remaining

Ticket 17 remains partly accepted until the WM owner runs focused lifecycle/context tests and the
owner performs a real receiver-to-context proof. Ticket 16's receiver tests and separate runtime
blocker are on `fix/ticket-16-receiver`.
