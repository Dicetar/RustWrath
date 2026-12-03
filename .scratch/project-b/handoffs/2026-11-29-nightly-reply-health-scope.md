# Nightly: reply-queue health carries its own scope

Status: landed on main (be9d08c31, merge 823bd9682)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: fix/reply-health-scope
Issue: none
Next: merge with the collector fix in one integration push; no runtime proof

Base: `origin/main` `21267ab82942a6c23b298050b08ff2f485195e49`.

## Problem

The reply-queue health poll attributed the last drained counters to the current
`WrathWorldView` scope. After a reconnect, the app view can adopt the new world before the
replacement worker's first drain, so the previous queue's final depth/peak/dropped row could
be read as if it belonged to the new session. The queue is per worker and already knows the
scope it adopted.

## Change

- `SessionReplyStats` carries `scope: Option<(u64, u64)>`, copied from the queue's own
  `adopted` scope by `stats()`.
- `poll_session_replies` prefers that scope and falls back to the current view only while the
  queue has not adopted a world (the pre-world login window).
- The existing scope-adoption queue test asserts the counters carry `Some((2, 1))`.

## Changed

- `crates/benilla-app/src/wrath.rs`: stats field and population; the accessor doc states the
  queue's own scope.
- `crates/benilla-app/src/quest_trace.rs`: the health row's scope choice.
- No new stage, vector or report field.

## Verification

- `rustfmt --edition 2021 --check crates/benilla-app/src/wrath.rs
  crates/benilla-app/src/quest_trace.rs`: clean.
- No Cargo, client, server or game data locally. CI compiles the workspace and runs the
  `benilla-app` tests because this push changes that crate.
- CI 46260176394 (main e2aef9dc6, includes this change): **success**, `gates` and `windows`.

## Boundaries

Diagnostic attribution only. It does not change when a reply is delivered, dropped or retired.
