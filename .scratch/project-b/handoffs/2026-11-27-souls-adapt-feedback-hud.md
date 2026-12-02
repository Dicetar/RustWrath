# Souls Combat Feedback, `ADAPT` HUD & Combo-Point Pips

**Status:** SUPERSEDED DRAFT — code reverted from main in `685403608`; draft only.

- Status: ready for workstation cargo check/test
- Owner: cloud
- Branch: main
- Next: workstation verification:
  - `cargo test -p benilla-souls`
  - `cargo clippy -p benilla-souls --all-targets -- -D warnings`
  - `cargo check -p benilla-client --no-default-features`

## Summary of Changes

1. **Narrow floating-text seam (`crates/benilla-app`)**:
   - Exposed `CombatTextSpawn` (and its fields) and `TextBody` as `pub` in `crates/benilla-app/src/combat_text/mod.rs`.
   - Re-exported them via `souls_seam::combat_text` in `crates/benilla-app/src/lib.rs` and imported `combat_text` at the root of `crates/benilla-souls/src/lib.rs` (zero Bevy font asset or `default_font` dependency; uses the client's existing WoW-font `WORLDTEXTSTRING` renderer).

2. **`ADAPT` protocol, unparryable strike tracking & combat feedback (`crates/benilla-souls/src/server.rs`)**:
   - Added `Adaptation` (all 10 variants from `integrations/ale/rustwrath_souls.lua`: `feint`, `flurry`, `enrage`, `guard_break`, `poise_guard`, `swift`, `heavy`, `ward`, `lunge`, `mend`), `AdaptNotice`, and `Inbound::Adapt`.
   - Tracked `armed_guard_break` per creature so the next `STRIKE` after `ADAPT <guid> guard_break` sets `StrikeShown::unparryable = true` (consumed on `STRIKE` or cleared by a newer adaptation, matching `rustwrath_souls.lua:1190,1245-1246`).
   - Added `SoulsLink::opening(t)` returning `(creature_guid, remaining_ratio)` for active stance-break (`BROKEN`) or parry (`PARRIED`) riposte windows.
   - Added floating callouts (`CombatTextSpawn`) and camera impact shakes (`CameraShakes::add_impact`) for `ADAPT` variants, `PARRIED`, `STANCE BROKEN`, and `SNEAK ATTACK`.
   - Grouped `drive_link`'s output parameters into a single tuple so total system parameters stay at 15 (within Bevy's 16-param `IntoSystem` limit).
   - Added unit tests `adapt_messages_parse_all_ten_variants_and_reject_unknown` and `adapt_notice_and_opening_remaining_ratios_clamp_across_lifetime`.

3. **Local guard/poise break & critical feedback (`crates/benilla-souls/src/input.rs`)**:
   - Exported `GUARD_BREAK_SECONDS` and `GUARD_COUNTER_SECONDS` as `pub(super)` for `hud.rs`.
   - Emitted `CombatTextSpawn` callouts and `CameraShakes::add_impact` shakes for local `GUARD BROKEN`, `STAGGERED` (poise break), and `BACKSTAB` / `RIPOSTE` criticals.

4. **Souls HUD additions (`crates/benilla-souls/src/hud.rs`)**:
   - **Enemy `ADAPT` countdown bar** (`HudPart::Adapt` / `AdaptFill`): variant-tinted draining bar positioned beneath the creature's poise bar.
   - **Riposte / stance-break countdown bar**: `HudPart::Poise` / `PoiseFill` switches from pale-blue stance to a draining gold opening timer while `link.opening(t)` is active.
   - **Unparryable strike-bar warning**: `StrikeBar` turns vivid crimson with a crimson-tinted dodge zone and hides the gold parry tick when `unparryable` is true.
   - **Player Guard Counter & Guard Broken cues**: added draining amber `HudPart::Counter` / `CounterFill` directly above the stamina bar while `t < souls.counter_until`, plus a pulsing crimson stamina track/fill while `t < souls.guard_broken_until`.
   - **Combo-point pips** (`HudPart::Combo(0..5)`): 5 crimson-to-gold pips tucked below the stamina bar, reading `ObjectStore::0.player_combo_points()` / `player_combo_target()` (compatible with both 1.12 and Wrath `SMSG_UPDATE_COMBO_POINTS` projection) and staying hidden when `0`.
   - Added unit tests `unparryable_strike_bar_hides_parry_tick_and_turns_crimson`, `poise_bar_prefers_gold_opening_over_stance_meter`, and `combo_pip_colors_distinguish_filled_empty_and_full_cap`.

## Verification

- **SOURCE-OBSERVED ONLY**: Compilation, Clippy, and Cargo tests were **not run** (this environment has no `cargo` / `rustc` / `sccache` toolchain or game data).
