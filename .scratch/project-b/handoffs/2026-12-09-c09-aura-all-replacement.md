# C09: aura full-snapshot replacement

Status: ready to merge
Owner: OpenCode / SubQ Savant 1.4 Free (DeepSeek seat)
Branch: fix/18-c09-aura-all-replacement
Issue: 18
Next: Integrator lands it; the live aura check stays with the owner.

## What changed

- `crates/benilla-protocol-wrath/src/reducer.rs`: `reduce_aura_update` now treats
  `SMSG_AURA_UPDATE_ALL` as a full snapshot. After every block parses (so a malformed tail still
  leaves the held state untouched), the entry's `auras` and `aura_receipts` are cleared and the
  packet's blocks apply. A slot the server omits is gone, as the 12340 client does when it walks
  the complete visible set (`Unit::_UpdateAuras`). A plain `SMSG_AURA_UPDATE` is still a delta
  and never clears an unmentioned slot. The GUID-only `_ALL` (the server's forced empty
  snapshot) now leaves an observed-empty set.
- `crates/benilla-protocol-wrath/src/reducer.rs` tests: `an_aura_update_all_replaces_the_held_set_but_a_delta_merges`
  covers a two-slot snapshot, a delta that leaves the other slot alone, a snapshot that drops the
  omitted slot and its receipt, and the GUID-only empty snapshot.
- `.scratch/project-b/compatibility/first-loop-behaviors.md`: C09 row updated.
- `.scratch/project-b/issues/18-stock-replacement-inventory.md`: F05 evidence and a dated status
  line updated.

## What this does not prove

- No Cargo build or test run (queue rule: source only). The file passes `rustfmt --check`, which
  parses it, but compilation and the focused test are CI's job on the final push.
- The 48-slot donor descriptor mirror in `crates/benilla-app/src/wrath.rs:14114-14131` is left
  alone on purpose: the 1.12 field window has 48 aura slots, while the Wrath native path owns
  128. It is a compatibility projection, not the aura state owner.
- Live aura behavior (tooltip/expiration, refresh clocks, RAID policy) remains an owner run.
