# Issue 24: one realm dial per reconnect

Status: source complete on its branch, pushed once; owner-run acceptance unchanged
Owner: DeepSeek (OpenCode)
Branch: `fix/24-reconnect-realm-list` (from `origin/main` `4ad3299c1`)
Issue: 24
Next: the integrator lands it; a live disconnect/return still exercises the whole path

Base: `4ad3299c1`. Source-only run: no Cargo, rustc, client, server or database command.
`rustfmt --edition 2021 --check` passes on the changed file. No compilation or test execution
is claimed; the branch's one CI push is the compile/test check.

## What changed

`crates/benilla-app/src/glue_session/reconnect.rs`: a realm list is a full snapshot, so
`answer_reconnect` now answers only the newest `RealmListMessage` in a frame instead of
dialing once per list. A second dial queues behind the first `RealmRequest::Enter`; the park
services it on the new link as a realm change, dropping the session just established.

The test module gains `only_the_newest_realm_list_dials`: two lists in one frame produce one
`Enter` for the kept realm and no roster ask.

## Unresolved

The ticket's live disconnect/return and map-transition acceptance remains owner-run; this
branch only removes one duplicate-dial edge on the unattended reconnect.
