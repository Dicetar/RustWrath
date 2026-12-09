# Wand timing fallback

Status: ready to merge
Owner: OpenCode / SubQ Savant
Branch: fix/wand-timing-fallback
Issue: none
Next: owner review; nothing left on this branch.

Queue: `docs/2026-12-07-deepseek-queue-2.md`, item 3, revalidated against `origin/main`
(`5788a3648`): it was still open. A wand's press set its dodge-cancel window and recovery
deadline from `CLIP_FALLBACK_SECONDS`, because the cast clip's id (`bolts::WAND_CAST_ANIM`) is
only known a frame after the bolt is sent; the recovery loop already read that clip but not its
length.

## What changed

`crates/benilla-souls/src/ranged.rs` only.

- `wand_windows(clip, rate, share)`: the wand's dodge-cancel point and recovery deadline after
  the release, from the cast clip's length and release (or the one-second fallback when the clip
  is unknown), at the shot rate. It reuses `dodge_cancel_from`, so the cancel point stays the
  same share of the way from the release to the clip's end.
- The press sets its `cancel_at`/`over_at` through it with no clip (the fallback, as before).
- The recovery block: once `WAND_CAST_ANIM` names the clip and `clip_times` has its length and
  release, it rewrites both from the loose time. A wand with no visual row (`WAND_CAST_ANIM` 0)
  or a model that does not name the clip keeps the fallback.
- Focused test `the_wand_windows_follow_its_cast_clip_once_known`: fallback, a known half-second
  clip released at 0.2, and the same at twice the rate.

## Checks

- `rustfmt --edition 2021 --check crates/benilla-souls/src/ranged.rs`: clean.
- Source review against `origin/main`: `clip_times(Option<&ModelAnimations>, u16)` is the same
  call the draw's fire clip uses two branches above, `anims` comes from the `me` query, and
  `BowDraw` already holds `cancel_at`/`over_at` (no new fields).
- Not compiled, not run: no Cargo, client or server in this loop.
- CI 48287301108: compiles; tests pass (benilla-souls: 72 passed, 1 ignored; `the_wand_windows_follow_its_cast_clip_once_known` among them).
