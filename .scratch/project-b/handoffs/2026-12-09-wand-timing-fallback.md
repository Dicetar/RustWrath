# Wand timing fallback

Status: in progress
Owner: OpenCode / SubQ Savant
Branch: fix/wand-timing-fallback
Issue: none
Next: take the wand cast clip's own length once `bolts::WAND_CAST_ANIM` is known.

Queue: `docs/2026-12-07-deepseek-queue-2.md`, item 3, revalidated against `origin/main`
(`5788a3648`): still open. A wand's press sets its dodge-cancel window and recovery deadline
from `CLIP_FALLBACK_SECONDS` because the cast clip's id is only known a frame after the bolt is
sent; the recovery loop already reads that clip but not its length.

## Plan

- One helper for the wand's windows after the release (dodge-cancel point, recovery deadline)
  from the cast clip's length and release at the shot rate, the fallback when the clip is not
  known.
- The press uses it with the fallback; the recovery block, once `WAND_CAST_ANIM` names the clip
  and `clip_times` has its length, rewrites `cancel_at`/`over_at` from the loose time.
- Focused test for the helper: fallback, known clip, and haste.

Nothing is compiled or run here (no Cargo in the loop): every changed line is checked against
`origin/main` by source review.
