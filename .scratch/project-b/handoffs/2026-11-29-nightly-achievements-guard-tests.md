# Nightly: achievements guard-test repair

Status: landed on main (e5fbaef31, merge 219ddb78d)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: fix/achievements-guard-tests
Issue: none
Next: merge into the package-evidence integration; the next push reruns CI

Base: `origin/main` `21267ab82942a6c23b298050b08ff2f485195e49` (the P1 diagnostics
integration). This repairs two pre-existing failures in the achievements work already on main
(`3a0f179e6`, `31050d0d0`); the previous main run was cancelled by the integration push before
it could report them.

## Failure

CI run `46256898949`, `gates` job, `cargo test -p benilla-app --lib`:

1. `lanes::guard_tests::every_handler_queue_a_feed_takes_is_on_a_lane_or_listed` —
   `queue benilla_app::achievements::AchievementProgress` has no lane and no
   `NOT_YET_ON_A_LANE` row.
2. `net::handlers::tests::every_handler_names_the_kind_it_registered_for` — `on_progress` is
   registered for `AchievementList`, `AchievementEarned`, `CriteriaUpdate` and
   `AchievementDeleted` but its body names none of them.

## Change

- Add a `Row::Queue` exception for `::achievements::AchievementProgress` with the honest
  reason: the four handlers push the earned/criteria rows and `feed_progress` seats them into
  the VM before the next input pass. Moving this queue onto a lane needs per-op stamps and is a
  separate behavior change; this row is explicit, and the guard's stale check keeps it honest.
- Make `on_progress` match the four kinds it serves and pass only those to
  `AchievementProgress::apply`, naming each kind for the handler census. Every other session
  event is ignored.

No gameplay behavior changes: the same four registrations reach the same `apply` call with
the same events.

## Verification

- `rustfmt --edition 2021 --check crates/benilla-app/src/achievements.rs
  crates/benilla-app/src/lanes/guard_tests.rs`: clean.
- The two failing tests are the ones this change targets; CI compiles and runs the
  `benilla-app` suite because the crate changes.
- No Cargo, client, server or game data locally.
- CI 46260176394 (main e2aef9dc6): **success**, `gates` and `windows`. Another agent landed an
equivalent repair; the merge kept this branch's match and one lane row.

## Boundaries

This does not move achievements onto a lane and does not change the P2 achievement feature
scope. It restores the repo's guard invariants and main's green baseline.
