//! The 3.3.5 barber chair's engine side (`CGBarberShop`, wowdecomp `e67b6ffe`
//! `WoW/Source/Ui/BarberShop.cpp`): it seats `BarberShopStyle.dbc` and `gtBarberShopCostBase.dbc`
//! once per VM, keeps the active player's look current in the barber owner
//! ([`benilla_ui::script::BarberLook`]), and turns the world view's barber packets and field
//! changes into the client's events:
//!
//! - `SMSG_ENABLE_BARBER_SHOP` opens the chair and signals `BARBER_SHOP_OPEN` (`0x0052F9B0`).
//! - `SMSG_BARBER_SHOP_RESULT` 0 signals `BARBER_SHOP_SUCCESS`; 1 and 3 show `ERR_NOT_ENOUGH_MONEY`,
//!   2 `ERR_NOT_BARBER_SITTING` (`0x0052E5B0`).
//! - A change to the player's hair style, hair colour, facial hair or skin signals
//!   `BARBER_SHOP_APPEARANCE_APPLIED` once (`OnUpdatePlayerHairStyle` and its three siblings,
//!   `Player_C.cpp:519-614`, through `Script_SendUniqueSignal`).
//! - The chair closes with `BARBER_SHOP_CLOSE` when the player's stand state changes to one off a
//!   chair (`Player_C.cpp:1000-1012`), when the display id changes (`DisplayIDUpdateHandler`,
//!   `Unit_C.cpp:403`), and when the world changes (`LoadNewWorld`, `Client.cpp:907`).
//!
//! What the natives queue goes out here: `CMSG_ALTER_APPEARANCE` scoped to the world, and the
//! stand-up `DisableBarberShop` asks for. Not modelled: the battleground-entry close
//! (`BattlefieldInfo.cpp:518`), and the `DisplayError` sound with the two red errors.

use std::sync::Arc;

use benilla_protocol_wrath::fields;
use benilla_protocol_wrath::session::Phase;
use benilla_ui::script::{BarberCommand, BarberLook, BarberStyleRow, ScriptValue, UiTarget};
use bevy::prelude::*;

use super::VmMemo;
use crate::entities::CharCreate;
use crate::net::{ClientCommand, NetCommands};
use crate::script_calls::VmWith;
use crate::wrath::WrathWorldView;

/// The stand states a barber chair seats the player in, `UNIT_STAND_STATE_SIT_LOW_CHAIR` (4) to
/// `UNIT_STAND_STATE_SIT_HIGH_CHAIR` (6).
const CHAIR_STATES: std::ops::RangeInclusive<u8> = 4..=6;

/// Hair styles probed for their colour counts; the shipped grids stop well short.
const HAIR_STYLE_PROBE: u8 = 64;

/// What the feed last saw, per VM.
#[derive(Default)]
pub(crate) struct Memo {
    seeded: bool,
    scope: (u64, u64),
    open_serial: u64,
    result_serial: u64,
    /// The player guid and its last hair style, hair colour, facial hair and skin.
    appearance: Option<(u64, [u8; 4])>,
    /// The player's last stand state and display id.
    chair: Option<(u8, u32)>,
    look: Option<BarberLook>,
}

/// The active player's fields the barber reads, off the raw 3.3.5 window.
struct PlayerFields {
    look: BarberLook,
    stand_state: u8,
    display_id: u32,
}

fn player_fields(world: &WrathWorldView) -> Option<PlayerFields> {
    let window = world
        .entities
        .get(&world.player_guid)?
        .player_fields
        .as_ref()?;
    let word = |index: u16| window.get(index).unwrap_or(0);
    let byte = |value: u32, i: u32| ((value >> (8 * i)) & 0xff) as u8;
    let bytes_0 = word(fields::UNIT_FIELD_BYTES_0);
    let player_bytes = word(fields::PLAYER_BYTES);
    Some(PlayerFields {
        look: BarberLook {
            race: byte(bytes_0, 0),
            sex: byte(bytes_0, 2),
            skin: byte(player_bytes, 0),
            hair_style: byte(player_bytes, 2),
            hair_color: byte(player_bytes, 3),
            facial_hair: byte(word(fields::PLAYER_BYTES_2), 0),
            level: word(fields::UNIT_FIELD_LEVEL),
            money: word(fields::PLAYER_FIELD_COINAGE),
        },
        stand_state: byte(word(fields::UNIT_FIELD_BYTES_1), 0),
        display_id: word(fields::UNIT_FIELD_DISPLAYID),
    })
}

/// `SMSG_BARBER_SHOP_RESULT`'s outcome: the event for a success, the error key otherwise.
fn result_outcome(code: u32) -> Option<Result<&'static str, &'static str>> {
    match code {
        0 => Some(Ok("BARBER_SHOP_SUCCESS")),
        1 | 3 => Some(Err("ERR_NOT_ENOUGH_MONEY")),
        2 => Some(Err("ERR_NOT_BARBER_SITTING")),
        _ => None,
    }
}

/// Whether an open chair closes: the stand state changed to one off a chair
/// (`Player_C.cpp:1000-1012`), or the display id changed (`Unit_C.cpp:403`).
fn leaves_chair(was: Option<(u8, u32)>, now: (u8, u32)) -> bool {
    was.is_some_and(|(stand, display)| {
        (stand != now.0 && !CHAIR_STATES.contains(&now.0)) || display != now.1
    })
}

/// The barber catalog off the install, `None` (and a warning) when either table is missing.
fn load_catalog(assets: &benilla_assets::WorldAssets) -> Option<(Vec<BarberStyleRow>, Vec<f32>)> {
    use benilla_assets::LockRecover;
    let mut chain = assets.chain.lock_recover();
    let styles = match benilla_formats::load_barber_shop_styles(&mut chain) {
        Ok(rows) => rows,
        Err(e) => {
            warn!("barber: BarberShopStyle.dbc unavailable: {e:#}");
            return None;
        }
    };
    let cost = match benilla_formats::load_game_table(&mut chain, "BarberShopCostBase") {
        Ok(cost) => cost,
        Err(e) => {
            warn!("barber: gtBarberShopCostBase.dbc unavailable: {e:#}");
            return None;
        }
    };
    info!("barber: {} BarberShopStyle rows", styles.len());
    let styles = styles
        .into_iter()
        .map(|row| BarberStyleRow {
            id: row.id,
            kind: row.kind,
            name: row.name,
            description: row.description,
            cost_modifier: row.cost_modifier,
            race: row.race,
            sex: row.sex,
            data: row.data,
        })
        .collect();
    Some((styles, cost))
}

type BarberFeedReads = (
    Option<Res<'static, WrathWorldView>>,
    Option<Res<'static, NetCommands>>,
    Option<Res<'static, CharCreate>>,
    Option<Res<'static, benilla_assets::WorldAssets>>,
);

pub(crate) fn feed(mut vm: VmWith<BarberFeedReads>, mut memo: Local<VmMemo<Memo>>) {
    vm.feed(|script, (world, net, create, assets), fires| {
        let Some(script) = script.filter(|s| s.target() == UiTarget::Wrath335) else {
            return;
        };
        let (seen, _) = memo.get_reset(script);
        if !seen.seeded {
            if let Some(assets) = assets.as_deref() {
                seen.seeded = true;
                if let Some((styles, cost)) = load_catalog(assets) {
                    script.set_barber_catalog(Arc::new(styles), Arc::new(cost));
                }
            }
        }
        let Some(world) = world.as_deref() else {
            return;
        };

        // `LoadNewWorld`'s close: a new scope has no player to stand up yet.
        let scope = (world.session_epoch, world.world_generation);
        if seen.scope != scope {
            if script.close_barber_shop(false) {
                fires.post("BARBER_SHOP_CLOSE", Vec::new());
            }
            *seen = Memo {
                seeded: seen.seeded,
                scope,
                ..Memo::default()
            };
        }
        if world.phase != Some(Phase::InWorld) || world.player_guid == 0 {
            return;
        }
        let Some(player) = player_fields(world) else {
            return;
        };

        if seen.look.as_ref() != Some(&player.look) {
            let create = create.as_deref().map(|create| &create.0);
            let (race, sex) = (player.look.race, player.look.sex);
            let hair_colors = create.map_or_else(Vec::new, |create| {
                (0..HAIR_STYLE_PROBE)
                    .map(|style| create.hair_colors(race, sex, style))
                    .collect()
            });
            let hair = create.and_then(|c| c.hair_customization(race).map(str::to_string));
            let facial =
                create.and_then(|c| c.facial_hair_customization(race, sex).map(str::to_string));
            script.set_barber_player(player.look.clone(), hair_colors, hair, facial);
            seen.look = Some(player.look.clone());
        }

        // The four appearance watchers signal once for any of their bytes changing.
        let look = &player.look;
        let appearance = [
            look.hair_style,
            look.hair_color,
            look.facial_hair,
            look.skin,
        ];
        if seen
            .appearance
            .is_some_and(|(guid, was)| guid == world.player_guid && was != appearance)
        {
            fires.post("BARBER_SHOP_APPEARANCE_APPLIED", Vec::new());
        }
        seen.appearance = Some((world.player_guid, appearance));

        if world.barber_open_serial > seen.open_serial {
            script.open_barber_shop();
            fires.post("BARBER_SHOP_OPEN", Vec::new());
        }
        seen.open_serial = world.barber_open_serial;

        if world.barber_result_serial > seen.result_serial {
            match world.barber_result.and_then(result_outcome) {
                Some(Ok(event)) => fires.post(event, Vec::new()),
                Some(Err(key)) => {
                    let text = script
                        .lua()
                        .globals()
                        .get::<String>(key)
                        .unwrap_or_else(|_| key.to_string());
                    fires.post("UI_ERROR_MESSAGE", vec![ScriptValue::Str(text)]);
                }
                None => {}
            }
        }
        seen.result_serial = world.barber_result_serial;

        let now = (player.stand_state, player.display_id);
        if leaves_chair(seen.chair, now) && script.close_barber_shop(true) {
            fires.post("BARBER_SHOP_CLOSE", Vec::new());
        }
        seen.chair = Some(now);

        let commands = script.take_barber_commands();
        let Some(net) = net.as_deref() else {
            return;
        };
        for command in commands {
            let command = match command {
                BarberCommand::AlterAppearance {
                    hair,
                    hair_color,
                    facial,
                    skin,
                } => ClientCommand::AlterAppearance {
                    hair,
                    hair_color,
                    facial,
                    skin,
                    session_epoch: world.session_epoch,
                    world_generation: world.world_generation,
                },
                BarberCommand::StandUp => ClientCommand::StandStateChange { state: 0 },
            };
            let _ = net.0.send(command);
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_result_codes_follow_the_clients_switch() {
        assert_eq!(result_outcome(0), Some(Ok("BARBER_SHOP_SUCCESS")));
        assert_eq!(result_outcome(1), Some(Err("ERR_NOT_ENOUGH_MONEY")));
        assert_eq!(result_outcome(3), Some(Err("ERR_NOT_ENOUGH_MONEY")));
        assert_eq!(result_outcome(2), Some(Err("ERR_NOT_BARBER_SITTING")));
        assert_eq!(
            result_outcome(4),
            None,
            "the switch's default shows nothing"
        );
    }

    /// Sitting down into the chair keeps it open; standing, or a change between floor states,
    /// closes it, as does a new display id; the first reading closes nothing.
    #[test]
    fn the_chair_closes_on_standing_or_a_new_display() {
        assert!(!leaves_chair(None, (0, 49)), "the first reading");
        assert!(
            !leaves_chair(Some((0, 49)), (5, 49)),
            "sitting into the chair"
        );
        assert!(!leaves_chair(Some((5, 49)), (5, 49)));
        assert!(leaves_chair(Some((5, 49)), (0, 49)), "standing up");
        assert!(leaves_chair(Some((5, 49)), (1, 49)), "sitting on the floor");
        assert!(leaves_chair(Some((5, 49)), (5, 1060)), "a new display id");
    }
}
