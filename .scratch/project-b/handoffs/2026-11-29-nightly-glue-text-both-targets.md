# Glue TEXT helper on both targets

Status: landed on main (220ea38fe)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: fix/glue-text-both-targets
Issue: none
Next: one final CI run; the login-screen evidence is still owner-run

Base: `origin/main` `094e5459857ce7851ca0920003545508ad3bcb69`.

## Note: the stale CanShowAchievementUI stub is already gone

Current main has no `CanShowAchievementUI` install in `wrath_natives.rs`; the real function is
installed by `achievements.rs` and the existing test already checks the honest false without a
catalog and the absence of an unsupported-native warning. `git log -S` shows the stub was
removed by `7e64c7dc9`. No duplicate removal is made here.

## Problem

The previous glue `TEXT` fix installed the helper only inside the Wrath branch of the glue VM.
The custom realmlist layer (`AccountLoginRealmlist.xml`) loads on **every** glue target when the
layer is enabled, so a 1.12 glue run still evaluates `TEXT(OKAY)` with a nil global.

## Change

- Move the `TEXT` install out of the `is_wrath` block so both the Wrath and 1.12 glue VMs get
  it. The helper is target-independent; the in-game VM still does not install it, so the in-game
  global surface and its parity golden are unchanged.
- The `glue_text_resolves_a_global_and_falls_back_to_the_key` test now runs both targets and
  checks a named global, a missing key and the fallback.

## Verification

- `rustfmt --edition 2021 --check crates/benilla-ui/src/script/client.rs
  crates/benilla-ui/src/script/glue.rs`: clean.
- No Cargo, client, server or game data run locally. CI compiles and runs the `benilla-ui` tests.
- CI 46289056186 (first push 220ea38fe): **failed**; the 1.12 glue VM has no `_G`, and the glue
  surface golden did not list the new function. Fixed in 43b64d21f: the helper reads
  `getfenv(0)` (the environment both targets expose) and `TEXT` joined the
  `BEYOND_GLUE_1_12` list.
- CI 46290138046 (main 43b64d21f): **success**, `gates` and `windows`.

## Boundaries

No XML or login behavior changes. The helper preserves an existing stock `TEXT` definition if
one is installed first and never touches the in-game VM.
