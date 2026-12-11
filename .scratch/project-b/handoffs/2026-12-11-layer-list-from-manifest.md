# The Wrath layer list comes from layer.toc, not the binary

Status: landed on main; needs one client rebuild to take effect
Owner: Claude Code / Opus 5.5
Branch: feat/ember-ui
Issue: none
Next: the owner rebuilds once (delete the stale dx client copy first, see the memory note on dx
relaunching a stale copy). After that, a new layer file loads at the next login or `/reload`.

## The owner's two reports (2026-12-11, ~04:00)

1. **"After relogin there is old UI by default until /reload."** The running client was built at
   01:44 (`benilla-config/Logs/Launcher/20261211-014437-440/dx.log`). `RwCharacter.xml` landed at
   02:09, and `RwPetBar.xml` and `CharmTab.xml` later still. The Wrath target loaded the layer rows
   named in the compiled `manifest::WRATH_LAYER`, so a fresh login skipped every file added since
   the build. dx's hot patch of `load_layer` (which carries the new list) arrives only once the
   client is ready, so `/reload` after it loaded them. **Fixed here:** `layer.toc` says
   `## X-Wrath-From: BackdropCompat.xml`, and `manifest::wrath_rows` loads that row and every row
   after it. The manifest is read off the disk in a dev build (`content::read`), so a new file needs
   no rebuild. `WRATH_LAYER` stays as the fallback when the directive is missing or names a row the
   manifest lacks; tests: `wrath_layer_is_the_bottle_panel_and_in_the_manifest` (extended) and
   `the_wrath_rows_run_from_the_manifests_own_row` (new, plain unit test, runs in CI).
2. **"Client froze on /reload."** `benilla-config/Logs/session-failures.log` shows "wrath session
   failed: multiclass push queue overloaded" at that time. Root cause and fix are another session's
   `5e42a76f6` (04:00, "a full push queue no longer kills the world session"): `/reload` never
   re-attached the multiclass bridge to the new UI, so server pushes piled up until the session was
   ended. The owner's checkout (`9b384df84`) predates it. Not touched here.

## Checks

- rustfmt on `manifest.rs`; the two tests read by hand. No Cargo run (owner rule); the new unit
  test is not data-gated, so CI runs it.
- Not seen in the client.
