//! Server-defined screen effects gated by the local player's auras.

use std::collections::HashMap;

use bevy::prelude::*;
use bevy::window::PrimaryWindow;

use crate::net::{ObjectStore, SelfPlayer};
use crate::ui_pass::{UiQuad, UiQuadAppend, UiQuads};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Effect {
    Tint([u8; 4]),
    Black,
}

#[derive(Debug, PartialEq, Eq)]
enum Message {
    Register(u32, Effect),
    Clear,
}

fn parse_message(text: &str) -> Option<Message> {
    let mut fields = text.split('\t');
    match fields.next()? {
        "CFX_CLEAR" if fields.next().is_none() => Some(Message::Clear),
        "CFX" => {
            let spell: u32 = fields.next()?.parse().ok()?;
            if spell == 0 {
                return None;
            }
            let kind = fields.next()?;
            let effect = match kind {
                "black" if fields.next().is_none() => Effect::Black,
                "tint" => {
                    let mut components = fields.next()?.split(',');
                    let rgba = [
                        components.next()?.parse().ok()?,
                        components.next()?.parse().ok()?,
                        components.next()?.parse().ok()?,
                        components.next()?.parse().ok()?,
                    ];
                    if components.next().is_some() || fields.next().is_some() {
                        return None;
                    }
                    Effect::Tint(rgba)
                }
                _ => return None,
            };
            Some(Message::Register(spell, effect))
        }
        _ => None,
    }
}

#[derive(Resource, Default)]
pub(crate) struct AlchemyFx {
    effects: HashMap<u32, Effect>,
    map: Option<u32>,
}

impl AlchemyFx {
    pub(crate) fn receive(&mut self, text: &str) {
        match parse_message(text) {
            Some(Message::Register(spell, effect)) => {
                self.effects.insert(spell, effect);
            }
            Some(Message::Clear) => self.effects.clear(),
            None => {}
        }
    }

    pub(crate) fn worldport(&mut self, map: u32) {
        if self.map.is_some_and(|previous| previous != map) {
            self.effects.clear();
        }
        self.map = Some(map);
    }

    pub(crate) fn clear_session(&mut self) {
        self.effects.clear();
        self.map = None;
    }
}

pub(crate) struct AlchemyFxPlugin;

impl Plugin for AlchemyFxPlugin {
    fn build(&self, app: &mut App) {
        app.init_resource::<AlchemyFx>()
            .add_systems(Update, draw_effect.in_set(UiQuadAppend));
    }
}

fn draw_effect(
    mut effects: ResMut<AlchemyFx>,
    player: Query<&ObjectStore, With<SelfPlayer>>,
    wrath: Option<Res<crate::wrath::WrathWorldView>>,
    window: Query<&Window, With<PrimaryWindow>>,
    mut quads: ResMut<UiQuads>,
) {
    let (Ok(player), Ok(window)) = (player.single(), window.single()) else {
        return;
    };
    if let Some(world) = wrath.as_ref().filter(|world| world.player_guid != 0) {
        effects.worldport(world.map_id);
    }
    // Lowest spell id wins when several registered auras are active.
    let ids: Vec<u32> = if let Some(world) = wrath.as_ref().filter(|world| world.player_guid != 0) {
        world
            .auras(world.player_guid)
            .iter()
            .map(|aura| aura.spell_id)
            .collect()
    } else {
        player.0.unit_aura_ids().collect()
    };
    let effect = ids
        .into_iter()
        .filter_map(|id| effects.effects.get(&id).map(|effect| (id, effect)))
        .min_by_key(|(id, _)| *id);
    let Some((_, effect)) = effect else { return };
    let rgba = match effect {
        Effect::Tint(rgba) => *rgba,
        Effect::Black => [0, 0, 0, 255],
    };
    quads.overlays.push(UiQuad {
        rect: Rect::new(0.0, 0.0, window.width(), window.height()),
        z_key: 0,
        color: rgba.map(|component| f32::from(component) / 255.0),
        ..default()
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_supported_messages() {
        assert_eq!(
            parse_message("CFX\t42\ttint\t1,2,3,255"),
            Some(Message::Register(42, Effect::Tint([1, 2, 3, 255])))
        );
        assert_eq!(
            parse_message("CFX\t43\tblack"),
            Some(Message::Register(43, Effect::Black))
        );
        assert_eq!(parse_message("CFX_CLEAR"), Some(Message::Clear));
    }

    #[test]
    fn rejects_invalid_messages() {
        for text in [
            "CFX\t0\tblack",
            "CFX\tx\tblack",
            "CFX\t1\tblack\t",
            "CFX\t1\ttint\t1,2,3",
            "CFX\t1\ttint\t1,2,3,256",
            "CFX\t1\ttint\t1,2,3,4,5",
            "CFX\t1\ttint\t1,2,3,4\textra",
            "CFX\t1\tunknown",
            "CFX_CLEAR\textra",
        ] {
            assert_eq!(parse_message(text), None, "{text:?}");
        }
    }
}
