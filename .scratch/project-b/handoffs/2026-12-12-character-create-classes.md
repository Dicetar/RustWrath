# Character creation: class icons, centre line, Death Knight refusal

Status: ready to merge
Owner: Claude Code / Opus 5.5
Branch: fix/character-create-classes
Issue: none
Next: the owner opens the create screen and checks the class bar and the centre line

## Symptoms (owner screenshots, 2026-12-12)

1. Every class button after Warrior drew the whole class icon sheet, with no name.
2. A thin black line ran down the middle of the create screen, over the character.
3. Creating a Death Knight answered "Character creation on this realm is currently disabled".

## Causes

1. `IsRaceClassValid` was never registered. `CharacterCreateEnumerateClasses` calls it right after
   it names the first class, so the loop raised there. Added in `glue_create.rs` from 12340's
   `Script_IsRaceClassValid`.
2. The HD create screen makes `CustomizationBG2` with a width of -5. 12340 draws texture batches
   with culling on, so a quad wound backwards shows nothing; `convert_entry` rebuilt it with
   `Rect::new`, which swaps the edges back. It now skips a texture inverted on one axis.
3. Not a client fault: the server sent `CHAR_CREATE_DISABLED` (0x33). `mod-individual-progression`
   refuses a Death Knight until a character on the account reaches
   `IndividualProgression.DeathKnightUnlockProgression` (13). The account's best is 10. Owner
   decision; no server file was changed.

## Verification

- rustfmt clean on the three Rust files. The library code compiled in the live-code patch build
  of 2026-12-12; the new test has not been compiled or run.
- CI run 48907938141 (`8db966f18`) failed at `fmt`, on files outside this change (`er_fx`,
  `er_lane.rs`, `live_pass.rs` and others), so its check, test and clippy steps were skipped.
- Not seen in the client: it had closed before the patch was ready.
- `IsRaceClassValid` is a Lua native, so it needs the glue UI rebuilt after the patch.

## Known gaps

The paid-service verbs (`CustomizeExistingCharacter`, `PaidChange_*`) are still missing on the
create screen; only a paid race, faction or appearance change reaches them.
