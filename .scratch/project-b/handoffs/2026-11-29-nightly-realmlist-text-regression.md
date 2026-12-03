# Realmlist `TEXT` app-level regression

Status: landed on main (a2512ba1d)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: test/realmlist-text-regression
Issue: none
Next: one final CI run; the realmlist test needs a WoW install to run

Base: `origin/main` `f6b108d90725fdbc14f4e5be6ffc8da146dc8b26` (code `43b64d21f`).

## Problem

The glue `TEXT` helper has a unit test, but the actual symptom was at app level: the custom
`AccountLoginRealmlist.xml` layer sets `GlueDialogTypes["BENILLA_REALMLIST"].button1` and
`.button2` with `TEXT(OKAY)`/`TEXT(CANCEL)` during the stock glue load. A nil helper leaves
both labels nil, and the existing realmlist test did not check them.

## Change

- `the_realmlist_button_writes_realmlist` now asserts, after the stock glue load, that
  `type(GlueDialogTypes["BENILLA_REALMLIST"].button1)` and `.button2` are both `"string"`.
- No production code changes.

## Verification

- `rustfmt --edition 2021 --check crates/benilla-app/src/ui_script/glue_mgr_tests.rs`: clean.
- The test starts with `benilla_formats::wow_data_or_skip!()`; in this CI run it **did not
  skip**: `the_realmlist_button_writes_realmlist ... ok` in `gates`, `player-tests` and
  `windows`.
- CI 46291718315 (main a2512ba1d): **success**, `gates` and `windows`.
- No Cargo, client, server or game data run locally.

## Boundaries

Test-only. It does not change the helper, the XML, or the login flow.
