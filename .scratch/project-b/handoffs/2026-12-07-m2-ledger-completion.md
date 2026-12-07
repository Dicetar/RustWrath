# Complete the M2 variant ledger against ticket 20

Status: ready to merge
Owner: OpenCode / DeepSeek
Branch: docs/m2-ledger-completion
Issue: none
Next: Integrator lands it; only the owner's base-profile visual run remains on ticket 20.

## What this is

Queue item 3 of the 2026-12-07 ticket run: compare `docs/architecture/m2-variant-ledger.md` with
ticket 20's acceptance list, fill what was missing, and confirm the v264 track-key and M2
error-test items are source-only and landed. Docs-only; no code, no Cargo, no client or server.

## What changed

- `docs/architecture/m2-variant-ledger.md` gains two sections:
  - **Route actor and player variant (2026-12-07)** — the Kobold Vermin (display 10913,
    `route_kobold_display_loads_from_the_base_profile` at `crates/benilla-assets/src/lib.rs:626`),
    the human-male player body (v264, `HumanMale00.skin`, 22 external `.anim` in both profiles)
    and the four Northshire NPCs that share it, each cited to the 2026-12-01 route census and
    marked SOURCE-OBSERVED with no visible run.
  - **Diagnostics (2026-12-07)** — the four `Error` variants and their strings, the test that
    checks the caller-visible strings (`m2_parse_errors_name_the_failure`, `error.rs:41`), the
    track-window tests, and the one exception (a missing `.anim` omits the sequence with a
    warning rather than failing the load).
- `.scratch/project-b/issues/20-wotlk-actor-rendered.md` gains a dated status line recording
  the ledger completion and that only the owner visual run remains.

## Checks run

- Every symbol the ledger names was re-grepped on `origin/main` `19bfaddd4`
  (`parse_m2_animations_wrath`, `parse_external_skin`, `M2TextureType`,
  `PlayableAnimationLookup`, `SkinBatch`, `dir_flags`, `parse_embedded_skin`) and exists;
  the three named tests exist at `track.rs:436,493` and `error.rs:41`.
- `error.rs` and `skin.rs` read directly to confirm which errors an external `.skin` returns.
- Not compiled, not run: no `cargo check/test`, no client, no server. Markdown-only push, so no
  CI run is expected.

## What is left

Ticket 20's five acceptance boxes still need the owner's base-profile run: the actor on screen
with correct mesh, skin, textures, orientation, scale, animation and attachments, and the
malformed-dependency behaviour judged in the running client. The ledger is now the complete
source-side list of variants for that run to check.
