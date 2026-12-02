//! The 3.3.5 barber shop (`CGBarberShop`, wowdecomp `e67b6ffe` `WoW/Source/Ui/BarberShop.cpp` and
//! `BarberShop_Scripts.cpp`): the chair's style cursor over `BarberShopStyle.dbc`, its cost over
//! `gtBarberShopCostBase.dbc`, and the nine natives `Blizzard_BarberShopUI` calls. The app opens it
//! on `SMSG_ENABLE_BARBER_SHOP`, keeps the player's look current, closes it when the player leaves
//! the chair, and sends what it queues ([`BarberCommand`]).
//!
//! The reference fork marks two lines `// HoT: barber shop changes are free` (the total cost and
//! `GetBarberShopStyleInfo`'s third value). Those are the fork's change; this follows the code they
//! bypass, the 12340 client's own price.
//!
//! Not modelled: the character component's preview (`SetNextHairStyle` and its siblings re-render
//! the player model, `SMSG_ENABLE_BARBER_SHOP` hides the helm and shoulders and dresses tabard
//! 54559, and the camera moves to `BarberShopSetView`). The cursor moves and every native answers,
//! but the model in the world keeps the worn look until the server applies the change.

use std::sync::Arc;

use mlua::{Lua, MultiValue, Value};

use super::Model;

/// One `BarberShopStyle.dbc` row as the barber reads it (`BarberShopStyleRec`).
#[derive(Clone, Debug, PartialEq)]
pub struct BarberStyleRow {
    pub id: u32,
    /// 0 hair style, 2 facial hair, 3 skin colour.
    pub kind: u32,
    pub name: String,
    pub description: String,
    pub cost_modifier: f32,
    pub race: i32,
    /// 0 male, 1 female, -1 either.
    pub sex: i32,
    /// The customization id the row stands for.
    pub data: i32,
}

/// The active player's appearance and purse: `UNIT_FIELD_BYTES_0` race and sex, `PLAYER_BYTES`
/// skin, hair style and hair colour, `PLAYER_BYTES_2` facial hair, level and coinage.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct BarberLook {
    pub race: u8,
    pub sex: u8,
    pub skin: u8,
    pub hair_style: u8,
    pub hair_color: u8,
    pub facial_hair: u8,
    pub level: u32,
    pub money: u32,
}

/// What the barber asks the app to send.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum BarberCommand {
    /// `CMSG_ALTER_APPEARANCE`: the hair style's row id, the hair colour, the facial hair's row
    /// id, and the skin's row id or 0 (`ApplyAppearanceChange`, `0x0052EDA0`).
    AlterAppearance {
        hair: u32,
        hair_color: u32,
        facial: u32,
        skin: u32,
    },
    /// `DisableBarberShop`'s `ChangeStandState(UNIT_STANDING)` (`0x0052E9F0`), which sends
    /// `CMSG_STAND_STATE_CHANGE` 0.
    StandUp,
}

/// The character component's previewed preferences (`m_preferences`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
struct Preview {
    hair_style: u8,
    hair_color: u8,
    facial_hair: u8,
    skin: u8,
}

impl Preview {
    fn of(look: &BarberLook) -> Self {
        Self {
            hair_style: look.hair_style,
            hair_color: look.hair_color,
            facial_hair: look.facial_hair,
            skin: look.skin,
        }
    }
}

/// `CGBarberShop`'s statics: the enable flag, the three current-style rows and the preview.
#[derive(Clone, Debug, Default)]
pub(crate) struct BarberState {
    styles: Arc<Vec<BarberStyleRow>>,
    /// `gtBarberShopCostBase.dbc`, by level - 1.
    cost_base: Arc<Vec<f32>>,
    enabled: bool,
    look: BarberLook,
    /// Hair colour counts by hair style for the player's race and sex.
    hair_colors: Vec<u8>,
    /// `ChrRaces.dbc`'s hair and facial-hair customization tokens for the player.
    hair_customization: Option<String>,
    facial_customization: Option<String>,
    preview: Preview,
    /// `m_currentHairStyle`, `m_currentFacialHair`, `m_currentSkinColor`, as indices into `styles`.
    hair: Option<usize>,
    facial: Option<usize>,
    skin: Option<usize>,
    commands: Vec<BarberCommand>,
}

/// The kinds the natives' 0-based index names; 1 is the hair colour, which has no rows.
const HAIR: u32 = 0;
const FACIAL: u32 = 2;
const SKIN: u32 = 3;

impl BarberState {
    /// `CGBarberShop::GetStyle` (`0x0052F760`): the row of `kind` for the player's race and sex
    /// (or either sex) whose Data is `data`.
    fn find(&self, kind: u32, data: u8) -> Option<usize> {
        let (race, sex) = (i32::from(self.look.race), i32::from(self.look.sex));
        self.styles.iter().position(|row| {
            row.kind == kind
                && row.race == race
                && (row.sex == sex || row.sex == -1)
                && row.data == i32::from(data)
        })
    }

    /// The Data values `kind` offers the player, ascending: the ids the component's cycle steps
    /// through that `GetStyle` can name.
    fn values(&self, kind: u32) -> Vec<i32> {
        let (race, sex) = (i32::from(self.look.race), i32::from(self.look.sex));
        let mut values: Vec<i32> = self
            .styles
            .iter()
            .filter(|row| row.kind == kind && row.race == race && (row.sex == sex || row.sex == -1))
            .map(|row| row.data)
            .collect();
        values.sort_unstable();
        values.dedup();
        values
    }

    fn row(&self, index: Option<usize>) -> Option<&BarberStyleRow> {
        index.and_then(|i| self.styles.get(i))
    }

    /// `GetGameTableValue(0, level - 1, 0)` on `gtBarberShopCostBase.dbc`; 0 with no table.
    fn cost_base(&self) -> f32 {
        let index = self.look.level.saturating_sub(1) as usize;
        let last = self.cost_base.len().saturating_sub(1);
        self.cost_base.get(index.min(last)).copied().unwrap_or(0.0)
    }

    /// `Packet_SMSG_ENABLE_BARBER_SHOP` (`0x0052F9B0`): the current rows from the worn look, then
    /// enabled; the caller signals `BARBER_SHOP_OPEN`.
    fn open(&mut self) {
        self.preview = Preview::of(&self.look);
        self.hair = self.find(HAIR, self.look.hair_style);
        self.facial = self.find(FACIAL, self.look.facial_hair);
        self.skin = self.find(SKIN, self.look.skin);
        self.enabled = true;
    }

    /// `CGBarberShop::DisableBarberShop` (`0x0052E9F0`): false when already closed; else closed,
    /// the preview put back (`ResetAppearance`), and with a player in the world, a stand-up.
    fn disable(&mut self, stand_up: bool) -> bool {
        if !self.enabled {
            return false;
        }
        self.enabled = false;
        self.preview = Preview::of(&self.look);
        if stand_up {
            self.commands.push(BarberCommand::StandUp);
        }
        true
    }

    /// `CGBarberShop::IsCurrentStyle` (`0x0052E790`): whether the previewed choice of the 0-based
    /// `kind` is what the player wears. A kind with no current row reads as worn.
    fn is_current(&self, kind: u32) -> bool {
        match kind {
            HAIR => self
                .row(self.hair)
                .is_none_or(|row| row.data == i32::from(self.look.hair_style)),
            1 => self.look.hair_color == self.preview.hair_color,
            FACIAL => self
                .row(self.facial)
                .is_none_or(|row| row.data == i32::from(self.look.facial_hair)),
            SKIN => self.look.skin == self.preview.skin,
            _ => false,
        }
    }

    /// `CGBarberShop::GetTotalCost` (`0x0052EBA0`) without the fork's free override: the base
    /// truncated to whole copper, the hair style's modifier when it changes, else half the base
    /// for a colour change, plus the facial hair's and the skin's modifiers when they change.
    fn total_cost(&self) -> i64 {
        if !self.enabled {
            return 0;
        }
        let base = self.cost_base().trunc();
        let mut cost = 0i64;
        if !self.is_current(HAIR) {
            let modifier = self.row(self.hair).map_or(0.0, |row| row.cost_modifier);
            cost = (base * modifier) as i64;
        } else if !self.is_current(1) {
            cost = (base * 0.5) as i64;
        }
        if !self.is_current(FACIAL) {
            let modifier = self.row(self.facial).map_or(0.0, |row| row.cost_modifier);
            cost += (base * modifier) as i64;
        }
        if !self.is_current(SKIN) {
            let modifier = self.row(self.skin).map_or(0.0, |row| row.cost_modifier);
            cost += (base * modifier) as i64;
        }
        cost
    }

    /// `Script_GetBarberShopStyleInfo`'s answer for the 0-based `index` (`0x0052E850`): name,
    /// description, cost and whether it is worn; `None` for the zero-value returns.
    fn style_info(&self, index: u32) -> Option<(Option<String>, Option<String>, i64, bool)> {
        if !self.enabled || index > 3 || (index == SKIN && self.skin.is_none()) {
            return None;
        }
        let gt = self.cost_base();
        let (name, description, cost) = if index == 1 {
            (None, None, (gt * 0.5) as i64)
        } else {
            let current = match index {
                HAIR => self.hair,
                FACIAL => self.facial,
                _ => self.skin,
            };
            let row = self.row(current)?;
            (
                Some(row.name.clone()),
                Some(row.description.clone()),
                (gt * row.cost_modifier) as i64,
            )
        };
        Some((name, description, cost, self.is_current(index)))
    }

    /// `CGBarberShop::SetNextBarberShopStyle` (`0x0052FC80`): step the preview's `kind` choice
    /// forward or back, wrapping, and re-point the kind's current row.
    fn set_next(&mut self, kind: u32, backward: bool) {
        if !self.enabled {
            return;
        }
        match kind {
            HAIR => {
                let values = self.values(HAIR);
                if let Some(next) = step(&values, i32::from(self.preview.hair_style), backward) {
                    self.preview.hair_style = next as u8;
                    self.hair = self.find(HAIR, self.preview.hair_style);
                }
            }
            1 => {
                let count = self
                    .hair_colors
                    .get(usize::from(self.preview.hair_style))
                    .copied()
                    .unwrap_or(0);
                let values: Vec<i32> = (0..i32::from(count)).collect();
                if let Some(next) = step(&values, i32::from(self.preview.hair_color), backward) {
                    self.preview.hair_color = next as u8;
                }
            }
            FACIAL => {
                let values = self.values(FACIAL);
                if let Some(next) = step(&values, i32::from(self.preview.facial_hair), backward) {
                    self.preview.facial_hair = next as u8;
                    self.facial = self.find(FACIAL, self.preview.facial_hair);
                }
            }
            SKIN => {
                let values = self.values(SKIN);
                if let Some(next) = step(&values, i32::from(self.preview.skin), backward) {
                    self.preview.skin = next as u8;
                    self.skin = self.find(SKIN, self.preview.skin);
                }
            }
            _ => {}
        }
    }

    /// `CGBarberShop::Reset` (`0x0052F7D0`): the hair and facial rows back to the worn ones, then
    /// the whole preview (`ResetAppearance`). The skin row stays where it was, as the reference's.
    fn reset(&mut self) {
        if !self.enabled {
            return;
        }
        self.hair = self.find(HAIR, self.look.hair_style);
        self.facial = self.find(FACIAL, self.look.facial_hair);
        self.preview = Preview::of(&self.look);
    }

    /// `CGBarberShop::ApplyAppearanceChange` (`0x0052EDA0`): nothing when closed or unchanged;
    /// `ERR_NOT_ENOUGH_MONEY` past the purse; else the packet.
    fn apply(&mut self) -> Result<(), &'static str> {
        if !self.enabled {
            return Ok(());
        }
        let (Some(hair), Some(facial)) = (self.row(self.hair), self.row(self.facial)) else {
            return Ok(());
        };
        let look = &self.look;
        let skin = self.row(self.skin);
        if look.hair_color == self.preview.hair_color
            && i32::from(look.hair_style) == hair.data
            && i32::from(look.facial_hair) == facial.data
            && skin.is_none_or(|row| i32::from(look.skin) == row.data)
        {
            return Ok(());
        }
        if self.total_cost() > i64::from(look.money) {
            return Err("ERR_NOT_ENOUGH_MONEY");
        }
        let command = BarberCommand::AlterAppearance {
            hair: hair.id,
            hair_color: u32::from(self.preview.hair_color),
            facial: facial.id,
            skin: skin.map_or(0, |row| row.id),
        };
        self.commands.push(command);
        Ok(())
    }
}

/// The component's cycle (`SetNext*`/`SetPrev*`): the next value past `current` in `values`,
/// wrapping; `None` with nothing to step to.
fn step(values: &[i32], current: i32, backward: bool) -> Option<i32> {
    let next = if backward {
        values
            .iter()
            .rev()
            .find(|&&v| v < current)
            .or_else(|| values.last())
    } else {
        values
            .iter()
            .find(|&&v| v > current)
            .or_else(|| values.first())
    };
    next.copied().filter(|&v| v != current)
}

impl super::UiScript {
    /// Seat `BarberShopStyle.dbc` and `gtBarberShopCostBase.dbc`.
    pub fn set_barber_catalog(
        &mut self,
        styles: Arc<Vec<BarberStyleRow>>,
        cost_base: Arc<Vec<f32>>,
    ) {
        let mut model = self.model_mut();
        model.wrath_barber.styles = styles;
        model.wrath_barber.cost_base = cost_base;
    }

    /// The active player's look, its hair colour counts by style and its `ChrRaces.dbc`
    /// customization tokens, kept current while in the world.
    pub fn set_barber_player(
        &mut self,
        look: BarberLook,
        hair_colors: Vec<u8>,
        hair_customization: Option<String>,
        facial_customization: Option<String>,
    ) {
        let mut model = self.model_mut();
        let barber = &mut model.wrath_barber;
        barber.look = look;
        barber.hair_colors = hair_colors;
        barber.hair_customization = hair_customization;
        barber.facial_customization = facial_customization;
    }

    /// `SMSG_ENABLE_BARBER_SHOP` over the look set last; the caller signals `BARBER_SHOP_OPEN`.
    pub fn open_barber_shop(&mut self) {
        self.model_mut().wrath_barber.open();
    }

    /// Close the chair from the engine side; true when it was open, for `BARBER_SHOP_CLOSE`.
    /// `stand_up` is false when no player is in the world to stand.
    pub fn close_barber_shop(&mut self, stand_up: bool) -> bool {
        self.model_mut().wrath_barber.disable(stand_up)
    }

    /// Whether the chair is open (`m_barberShopEnabled`).
    pub fn barber_shop_open(&self) -> bool {
        self.model_mut().wrath_barber.enabled
    }

    /// Drain what the natives asked to send.
    pub fn take_barber_commands(&mut self) -> Vec<BarberCommand> {
        std::mem::take(&mut self.model_mut().wrath_barber.commands)
    }
}

fn barber(lua: &Lua) -> mlua::AppDataRefMut<'_, Model> {
    lua.app_data_mut::<Model>().expect("model app_data")
}

/// The 0-based index `Script_*BarberShopStyle*` takes, `(uint32)(int64)n - 1`.
fn style_index(n: f64) -> u32 {
    (n as i64 as u32).wrapping_sub(1)
}

/// Register the barber natives (`CGBarberShop::RegisterScriptFunctions`, `0x0052E520`). Only the
/// Wrath target installs them.
pub(super) fn install(lua: &Lua) -> mlua::Result<()> {
    let g = lua.globals();

    // `GetBarberShopStyleInfo(type)` (`0x0052E850`): closed, nothing; a non-number raises the
    // reference's own (misnamed) usage; then name, description, cost and 1 when worn, or nil.
    g.set(
        "GetBarberShopStyleInfo",
        lua.create_function(|lua, kind: Value| {
            if !barber(lua).wrath_barber.enabled {
                return Ok(MultiValue::new());
            }
            let n = super::binding_abi::float_arg(lua, kind, "Usage: GetBarberShopInfo(type)")?;
            let info = barber(lua).wrath_barber.style_info(style_index(n));
            let Some((name, description, cost, current)) = info else {
                return Ok(MultiValue::new());
            };
            let text = |s: Option<String>| -> mlua::Result<Value> {
                Ok(match s {
                    Some(s) => Value::String(lua.create_string(&s)?),
                    None => Value::Nil,
                })
            };
            Ok(MultiValue::from_vec(vec![
                text(name)?,
                text(description)?,
                Value::Integer(cost),
                if current {
                    Value::Number(1.0)
                } else {
                    Value::Nil
                },
            ]))
        })?,
    )?;

    // `SetNextBarberShopStyle(type[, backward])` (`0x0052FDD0`): the usage first, then a skin step
    // only with a skin row; `backward` is the reference's boolean coercion.
    g.set(
        "SetNextBarberShopStyle",
        lua.create_function(|lua, args: MultiValue| {
            let kind = args.front().cloned().unwrap_or(Value::Nil);
            let n = super::binding_abi::float_arg(
                lua,
                kind,
                "Usage: SetNextBarberShopStyle(type[, backward])",
            )?;
            let index = style_index(n);
            let backward = super::binding_abi::bool_or_default(args.get(1), false);
            let mut model = barber(lua);
            let barber = &mut model.wrath_barber;
            if index <= 3 && (index != SKIN || barber.skin.is_some()) {
                barber.set_next(index, backward);
            }
            Ok(())
        })?,
    )?;

    // `GetBarberShopTotalCost()` (`0x0052ED60`).
    g.set(
        "GetBarberShopTotalCost",
        lua.create_function(|lua, ()| Ok(barber(lua).wrath_barber.total_cost()))?,
    )?;

    // `ApplyBarberShopStyle()` (`0x0052EEF0`): the packet, or the red money error.
    g.set(
        "ApplyBarberShopStyle",
        lua.create_function(|lua, ()| {
            let applied = barber(lua).wrath_barber.apply();
            if let Err(key) = applied {
                super::calls::display_error(lua, key)?;
            }
            Ok(())
        })?,
    )?;

    // `CancelBarberShop()` (`0x0052ED80`): `DisableBarberShop`, which signals
    // `BARBER_SHOP_CLOSE` and stands the player up.
    g.set(
        "CancelBarberShop",
        lua.create_function(|lua, ()| {
            let mut model = barber(lua);
            if model.wrath_barber.disable(true) {
                model.raise("BARBER_SHOP_CLOSE", Vec::new());
            }
            Ok(())
        })?,
    )?;

    // `GetHairCustomization()` (`0x0052E9B0`) and `GetFacialHairCustomization()` (`0x0052E9D0`):
    // the race's `ChrRaces.dbc` tokens, "NORMAL" with no player or row.
    g.set(
        "GetHairCustomization",
        lua.create_function(|lua, ()| {
            let token = barber(lua).wrath_barber.hair_customization.clone();
            Ok(token.unwrap_or_else(|| "NORMAL".to_string()))
        })?,
    )?;
    g.set(
        "GetFacialHairCustomization",
        lua.create_function(|lua, ()| {
            let token = barber(lua).wrath_barber.facial_customization.clone();
            Ok(token.unwrap_or_else(|| "NORMAL".to_string()))
        })?,
    )?;

    // `BarberShopReset()` (`0x0052F900`). Deviation: the reference returns 1 with nothing pushed,
    // handing back whatever its stack holds; this returns nothing.
    g.set(
        "BarberShopReset",
        lua.create_function(|lua, ()| {
            barber(lua).wrath_barber.reset();
            Ok(())
        })?,
    )?;

    // `CanAlterSkin()` (`0x0052E4F0`): whether the player's skin has a barber row.
    g.set(
        "CanAlterSkin",
        lua.create_function(|lua, ()| Ok(barber(lua).wrath_barber.skin.is_some()))?,
    )?;

    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::script::{UiScript, UiTarget};

    fn row(id: u32, kind: u32, data: i32, cost_modifier: f32) -> BarberStyleRow {
        BarberStyleRow {
            id,
            kind,
            name: format!("Style {id}"),
            description: String::new(),
            cost_modifier,
            race: 1,
            sex: 0,
            data,
        }
    }

    /// A human male at level 80 with 10 gold: hair styles 0, 1 and 3, facial hair 0 and 2, no
    /// skin rows, two hair colours for every style, a cost base of 1000 at level 80.
    fn script() -> UiScript {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        let styles = vec![
            row(100, HAIR, 0, 1.0),
            row(101, HAIR, 1, 1.0),
            row(103, HAIR, 3, 1.0),
            row(200, FACIAL, 0, 0.75),
            row(202, FACIAL, 2, 0.75),
        ];
        let mut cost = vec![0.0f32; 100];
        cost[79] = 1000.0;
        s.set_barber_catalog(Arc::new(styles), Arc::new(cost));
        s.set_barber_player(
            BarberLook {
                race: 1,
                sex: 0,
                skin: 2,
                hair_style: 1,
                hair_color: 0,
                facial_hair: 0,
                level: 80,
                money: 100_000,
            },
            vec![2; 4],
            Some("HAIR".into()),
            None,
        );
        s
    }

    #[test]
    fn a_closed_chair_answers_nothing_and_sends_nothing() {
        let mut s = script();
        assert_eq!(
            s.eval::<i64>("return select('#', GetBarberShopStyleInfo(1))")
                .unwrap(),
            0
        );
        assert_eq!(s.eval::<i64>("return GetBarberShopTotalCost()").unwrap(), 0);
        s.run("SetNextBarberShopStyle(1) ApplyBarberShopStyle() CancelBarberShop()")
            .unwrap();
        assert!(s.take_barber_commands().is_empty());
        assert_eq!(
            s.eval::<String>("return GetHairCustomization()").unwrap(),
            "HAIR"
        );
        assert_eq!(
            s.eval::<String>("return GetFacialHairCustomization()")
                .unwrap(),
            "NORMAL"
        );
    }

    /// The worn rows open current; a step names the next row and prices it at the base times its
    /// modifier; a hair colour step alone costs half the base; skin has no row here.
    #[test]
    fn the_cursor_steps_and_prices_as_the_client_does() {
        let mut s = script();
        s.open_barber_shop();
        let info = |s: &UiScript, n: i64| -> (Option<String>, i64, Option<f64>) {
            s.eval(&format!(
                "local n, _, c, cur = GetBarberShopStyleInfo({n}) return n, c, cur"
            ))
            .unwrap()
        };
        assert_eq!(info(&s, 1), (Some("Style 101".into()), 1000, Some(1.0)));
        assert_eq!(s.eval::<i64>("return GetBarberShopTotalCost()").unwrap(), 0);
        assert!(!s.eval::<bool>("return CanAlterSkin()").unwrap());
        assert_eq!(
            s.eval::<i64>("return select('#', GetBarberShopStyleInfo(4))")
                .unwrap(),
            0
        );

        s.run("SetNextBarberShopStyle(1)").unwrap();
        assert_eq!(info(&s, 1), (Some("Style 103".into()), 1000, None));
        assert_eq!(
            s.eval::<i64>("return GetBarberShopTotalCost()").unwrap(),
            1000
        );
        // Forward from the last wraps to the first; back from the first wraps to the last.
        s.run("SetNextBarberShopStyle(1)").unwrap();
        assert_eq!(info(&s, 1).0.as_deref(), Some("Style 100"));
        s.run("SetNextBarberShopStyle(1, true)").unwrap();
        assert_eq!(info(&s, 1).0.as_deref(), Some("Style 103"));

        s.run("BarberShopReset() SetNextBarberShopStyle(2)")
            .unwrap();
        assert_eq!(info(&s, 2), (None, 500, None));
        assert_eq!(
            s.eval::<i64>("return GetBarberShopTotalCost()").unwrap(),
            500
        );
        s.run("SetNextBarberShopStyle(3)").unwrap();
        assert_eq!(
            s.eval::<i64>("return GetBarberShopTotalCost()").unwrap(),
            1250
        );
    }

    /// Apply sends the rows' ids and the colour; unchanged sends nothing; past the purse it shows
    /// the money error; cancel closes once and stands the player up.
    #[test]
    fn apply_and_cancel_queue_the_clients_packets() {
        let mut s = script();
        s.open_barber_shop();
        s.run("ApplyBarberShopStyle()").unwrap();
        assert!(s.take_barber_commands().is_empty(), "nothing changed");

        // The Lua type numbers are the reference's 1-based face of its 0-based kinds
        // (`Script_SetNextBarberShopStyle` subtracts the one): 1 hair, 2 colour, 3 facial.
        s.run(
            "SetNextBarberShopStyle(1) SetNextBarberShopStyle(2) SetNextBarberShopStyle(3) \
             ApplyBarberShopStyle()",
        )
        .unwrap();
        assert_eq!(
            s.take_barber_commands(),
            vec![BarberCommand::AlterAppearance {
                hair: 103,
                hair_color: 1,
                facial: 202,
                skin: 0,
            }]
        );

        s.set_barber_player(
            BarberLook {
                race: 1,
                sex: 0,
                skin: 2,
                hair_style: 1,
                level: 80,
                money: 10,
                ..BarberLook::default()
            },
            vec![2; 4],
            None,
            None,
        );
        s.run("ApplyBarberShopStyle()").unwrap();
        assert!(s.take_barber_commands().is_empty());
        assert_eq!(s.take_ui_errors(), vec!["ERR_NOT_ENOUGH_MONEY"]);

        s.run(
            r#"
            closes = 0
            local f = CreateFrame("Frame")
            f:RegisterEvent("BARBER_SHOP_CLOSE")
            f:SetScript("OnEvent", function() closes = closes + 1 end)
            CancelBarberShop()
            CancelBarberShop()
            "#,
        )
        .unwrap();
        s.tick(0.0);
        assert_eq!(s.eval::<i64>("return closes").unwrap(), 1);
        assert_eq!(s.take_barber_commands(), vec![BarberCommand::StandUp]);
        assert!(!s.barber_shop_open());
    }
}
