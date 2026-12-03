# Glue TEXT helper

Status: landed on main (944cb7f84)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: fix/glue-text-global
Issue: none
Next: one final CI run; the login-screen evidence is still owner-run

Base: `origin/main` `01d62fea6e663495682ef0aa079f2330732ae010`.

## Problem

The custom glue layer `crates/benilla-app/assets/ui/AccountLoginRealmlist.xml` runs
`TEXT(OKAY)` and `TEXT(CANCEL)` in its inline script. That layer loads before the stock
`GlueParent.lua` defines the `TEXT` helper, so the realmlist dialog raised
`attempt to call global 'TEXT' (a nil value)` on the login screen. The 2026-11-25 flight-recorder
report still shows the error; no fix has landed since.

## Change

- The Wrath glue VM installs `TEXT` after `GetText` if it is not already defined: it returns
  the named global when one exists, otherwise the key itself. `TEXT(OKAY)` sees the
  already-localized `"OK"`, finds no global named `OK`, and returns `"OK"` unchanged;
  `TEXT("MISSING")` returns `"MISSING"` instead of nil.
- Only the glue VM installs it, because only the custom realmlist layer needs it; the in-game
  global surface and its parity golden are unchanged. A stock `TEXT` loaded later is not
  replaced at install time; the guard leaves an existing definition alone.
- The login layer keeps using `TEXT`; no XML text or behavior changes.

## Evidence

- `crates/benilla-ui/src/script/client.rs` test
  `glue_text_resolves_a_global_and_falls_back_to_the_key` covers a named global, a missing key
  and the Wrath glue VM.
- No Cargo, client, server or game data run locally. CI compiles and runs the `benilla-ui` tests.
- CI 46271685776 (main b14b2614d): **success**, `gates` and `windows`.

## Boundaries

This is the stock helper's fallback semantics, not a new localization path. It does not claim the
realmlist dialog's layout or the login flow is runtime-verified.
