# Talent Learn, mount dismount and native-bag compare

Status: landed
Owner: Claude Code / Opus 5.5
Branch: fix/talents-mount-bag-compare
Issue: none
Next: owner build and live check of the three symptoms below

Three owner-reported bugs (2026-12-02).

## 1. Talents not applied on "Learn"

`LearnPreviewTalents` sent each previewed talent's rank *count* (1-based). AzerothCore's
`HandleLearnPreviewTalents` passes the value to `Player::LearnTalent` / `LearnPetTalent`, which
read it as the 0-based rank index (`RankID[rank]`, cost `rank - current + 1`, refuse
`rank >= MAX_TALENT_RANK`). So every entry asked for one rank too many: a 1-point talent was
refused outright, a maxed one hit the `>= 5` guard, and the rest cost a point more than the
player had. Fix: send `preview - 1` (`crates/benilla-ui/src/script/talent.rs`), as the single
`LearnTalent` packet already does. The two tests that pinned the old value now expect the index.

## 2. Pressing the ridden mount does not dismount

Two causes:

- The press-again toggle was the 1.12 rule (`ActiveIconID` != 0), which mount spells lack, so
  the press fell through to the "You are mounted" refusal. 12340's `Spell_C_IsActiveSpell`
  (`0x802CB0`) also counts a `SPELL_AURA_MOUNTED` spell as active while any aura mounts the same
  `EffectMiscValue[0]`, and `Spell_C_CancelAura` cancels that aura. New
  `ui_action::toggle::active_toggle_cancel`, used by the action bar (`UseAction`), `CastSpell` /
  `CallCompanion` / `/cast`, and item use.
- The Mounts tab never learned the mount came or went: 12340 fires `COMPANION_UPDATE("MOUNT")`
  on a mount aura's add/remove (`Unit_C.cpp:16689`, `RemoveAuraEffect 0x71E930`); ours fired only
  on a collection change, so the tab kept "Summon". `ui_spellbook::feed_spellbook` now watches the
  player's mount auras and fires it.

## 3. No equipped-item comparison in the native bag window

The native window (`ui_items/native.rs`) built `GameTooltip:SetBagItem` once per hovered slot.
Stock bag buttons rebuild their tooltip while hovered (`UpdateTooltip`), which is how Shift
reaches `OnTooltipSetItem`'s `IsModifiedClick("COMPAREITEMS")` compare. The window now rebuilds
the tooltip when Shift/Ctrl/Alt change over a slot.

Unsupported: `GameTooltip:IsEquippedItem` is not bound, so the stock `alwaysCompareItems = 1`
path would raise; with the default 0 it is never reached.

## Checks

Not compiled, not run locally (owner rule). `rustfmt --check` on the changed files: clean.
CI: see the landing run.
