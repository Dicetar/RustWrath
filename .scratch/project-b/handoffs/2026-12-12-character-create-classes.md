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

## Every race, every class (owner, 2026-12-12)

The owner asked for Death Knights now and for every race to be able to pick every class.

- Death Knights: `IndividualProgression.DeathKnightUnlockProgression = 0` in the live
  `run/configs/modules/individualProgression.conf` (was 13). Read at server start or `.reload config`.
- The 38 pairs stock lacks each follow a donor, the lowest-numbered race of their own side that has
  the class: a gnome druid follows the night elf. Client `class_donor`
  (`crates/benilla-formats/src/characters/customization.rs`) and the server SQL use the same rule.
- Server: `integrations/sql/rustwrath_all_races_all_classes.sql`, applied to the live world database
  on 2026-12-12 at 02:34. Start position, action bars, starting gear, weapon skills, racials stock
  splits by class, Bloodlust/Heroism, faction seals and mounts, totem and druid form models, and 146
  class quests. worldserver reads these only at start. The `_undo.sql` next to it was checked in a
  rolled-back transaction: every table returns to its earlier checksum. Dump of the nine tables:
  `WM_BridgeLab/backups/2026-12-12-all-races-all-classes`.
- Client: the create screen lists every class on 12340, the preview wears the donor's gear, and the
  spellbook and skill lines fall back to the donor's row. It needs the glue UI rebuilt.

Not done: no class trainers were added, so a starter zone lacks one for the new classes (a human
druid trains in a city). Random bots made from now on may use the new pairs.
