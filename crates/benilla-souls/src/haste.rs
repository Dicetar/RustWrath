//! Attack speed for the Souls swings.
//!
//! An Elden Ring swing has one speed, and the server's melee haste (Slice and Dice, Flurry,
//! Bloodlust, haste rating, a slow) changes only the stock auto-attack's timer, which Souls
//! combat does not use. So haste did nothing here. A share of it now speeds the swings: the
//! server's haste is read off the body as the weapon's own delay over its current attack time,
//! and [`HASTE_SHARE`] of that is published as a per-mille speed
//! ([`SWING_HASTE`], the live store). The playback clock runs that much faster while a melee
//! swing is the running action (`combat_playback::advance_playback`, with rage's bonus), so the
//! swing, its hit, its chain window and its recovery all come sooner together.
//!
//! Only a share, because a swing's length is what a dodge and a guard are timed against: at the
//! server's full haste a Bloodlust would make every moveset a third shorter.
//!
//! The share and its bounds are `[live]` settings of `souls.toml`: `haste_share`, `haste_cap`
//! and `haste_floor`.

use bevy::prelude::*;

use super::{souls_on, SoulsConfig};
use crate::combat_kit::PlayerKit;
use crate::combat_mode::CombatModeView;
use crate::creature_anim::Wielded;
use crate::items::Items;
use crate::net::{ObjectStore, SelfPlayer};
use crate::query_cache::Ask;

/// The live-store name of the swing speed from haste, per-mille of the authored speed (`u32`,
/// 1000 with no haste). Read by `combat_playback::advance_playback` under the same name.
pub(super) const SWING_HASTE: &str = "souls.swing_haste";

/// ESTIMATE: this much of the server's melee haste reaches a swing. Slice and Dice's 40 % is
/// then 10 %, Bloodlust's 30 % is 7.5 %.
const HASTE_SHARE: f32 = 0.25;
/// Haste speeds a swing by no more than this (a form's fixed attack time reads as a great deal).
const HASTE_CAP: f32 = 0.30;
/// And a slow holds it back by no more than this.
const HASTE_FLOOR: f32 = 0.15;
/// The bare hands' delay before haste, milliseconds.
const UNARMED_DELAY_MS: u32 = 2000;
/// `EQUIPMENT_SLOT_MAINHAND` and `_OFFHAND`.
const MAIN_HAND_SLOT: u8 = 15;
const OFF_HAND_SLOT: u8 = 16;

/// The swing speed, per-mille, for a weapon of `delay_ms` that the server now swings every
/// `attack_ms`: `share` of the haste between them, held inside `-floor..=cap`.
fn swing_speed(delay_ms: u32, attack_ms: u32, share: f32, cap: f32, floor: f32) -> u32 {
    if delay_ms == 0 || attack_ms == 0 {
        return 1000;
    }
    let haste = delay_ms as f32 / attack_ms as f32 - 1.0;
    let bonus = (haste * share).clamp(-floor.max(0.0), cap.max(0.0));
    (1000.0 + bonus * 1000.0).round() as u32
}

/// Publish the swing speed the body's haste gives ([`SWING_HASTE`]); 1000 with the mode off, or
/// when the weapon's own delay is not known.
pub(super) fn swing_haste(
    view: Res<CombatModeView>,
    config: Res<SoulsConfig>,
    kit: Res<PlayerKit>,
    items: Res<Items>,
    me: Query<(&ObjectStore, Option<&Wielded>), With<SelfPlayer>>,
) {
    let speed = me
        .single()
        .ok()
        .filter(|_| souls_on(&view))
        .and_then(|(store, wielded)| {
            // The weapon that swings: the left-hand one when it is the one held in both hands.
            let (slot, hand, armed) = if kit.off_in_both_hands() {
                (OFF_HAND_SLOT, 1, wielded.and_then(|w| w.armed_off()))
            } else {
                (MAIN_HAND_SLOT, 0, wielded.and_then(|w| w.armed_main()))
            };
            let attack_ms = store.0.unit_base_attack_time(hand)?;
            let delay_ms = match armed {
                None => UNARMED_DELAY_MS,
                // A weapon whose template is not at hand has no known delay: no haste read.
                Some(_) => {
                    let entry = store
                        .0
                        .player_visible_item_entry(slot)
                        .filter(|e| *e != 0)?;
                    items.template(entry, 0, Ask::Read)?.delay_ms
                }
            };
            Some(swing_speed(
                delay_ms,
                attack_ms,
                config.live_number("haste_share", HASTE_SHARE),
                config.live_number("haste_cap", HASTE_CAP),
                config.live_number("haste_floor", HASTE_FLOOR),
            ))
        })
        .unwrap_or(1000);
    if crate::live::var(SWING_HASTE, 1000_u32) != speed {
        crate::live::set_var(SWING_HASTE, speed);
        debug!("souls haste: swings at {speed} per-mille");
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A quarter of the server's haste reaches the swing, inside its bounds; an unknown delay or
    /// attack time is no haste.
    #[test]
    fn a_share_of_the_servers_haste_speeds_the_swing() {
        let speed = |delay, attack| swing_speed(delay, attack, HASTE_SHARE, HASTE_CAP, HASTE_FLOOR);
        assert_eq!(speed(2600, 2600), 1000, "no haste");
        // Slice and Dice: 40 % haste, so the attack time is the delay over 1.4.
        assert_eq!(speed(2800, 2000), 1100);
        // A slow: 20 % longer between swings is a sixth less haste, a quarter of which is felt.
        assert_eq!(speed(2000, 2400), 958);
        // A cat form's one-second attack time on a slow staff reads as a great deal: capped.
        assert_eq!(speed(3600, 1000), 1300);
        assert_eq!(speed(1000, 60_000), 850, "the floor");
        assert_eq!(speed(0, 2000), 1000);
        assert_eq!(speed(2000, 0), 1000);
    }
}
