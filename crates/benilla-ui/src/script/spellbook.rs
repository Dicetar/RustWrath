//! The spellbook bindings, over a book the app pushes (tabs and a flat slot list, already resolved
//! to name, rank, icon and passive); `CastSpell`, `CastSpellByName` and the stops are script calls
//! applied inside the verb ([`super::calls`]).
//!
//! FrameXML passes every binding a 1-based book id (`SpellBook_GetSpellID`), and the reference's
//! marshaller (`0x4b3ec0`) subtracts 1, as [`slot_index`] does. `BOOKTYPE_PET` selects the pet's
//! slot list, fed from `SMSG_PET_SPELLS`, where `PickupSpell` and `CastSpell` produce a pet action
//! word and a `CMSG_PET_ACTION` instead.
//!
//! Deviation: `BOOKTYPE_SPELL`/`BOOKTYPE_PET` are engine globals here, where the reference defines
//! them in `SpellBookFrame.lua:5-6`, so this module's tests run without the stock file.

use mlua::{Lua, MultiValue, Value};

use super::action::ACTION_KIND_SPELL;
use super::binding_abi::{bool_or_default, flag};
use super::cursor::{clear_cursor, set_cursor, CursorPayload, CursorSpell};
use super::protected::{self, Tag};
use super::tick::verb;
use super::{Model, ScriptCall};

mod by_name;
pub use by_name::{resolve_spell_in_books, resolve_spell_in_list, NamedSpell};

const BOOKTYPE_SPELL: &str = "spell";
const BOOKTYPE_PET: &str = "pet";

/// `Usage: CastSpellByName(name [, onSelf])`, `0x846adc`.
const USAGE_CAST_SPELL_BY_NAME: &str = "Usage: CastSpellByName(name [, onSelf])";

/// `HasPetSpells`' second return when no token is resolved: the reference's literal (`0x846a40`),
/// pushed at `0x4b44a6` when the player object does not resolve. FrameXML concatenates it, so
/// never nil.
const PET_TOKEN_FALLBACK: &str = "PET";

/// One skill-line tab as `GetSpellTabInfo` returns it; `offset` is the tab's 0-based start in
/// [`SpellBookState::slots`], computed by the app.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct SpellTabView {
    pub name: SpellTabName,
    pub texture: Option<String>,
    pub offset: u32,
    pub num_spells: u32,
}

/// A tab's name as `GetSpellTabInfo` (`0x4b3ce0`) answers it.
#[derive(Clone, Debug, Default, PartialEq)]
pub enum SpellTabName {
    /// The General tab, line 0: the `GENERAL` string read at the call (`0x4b3d4d`-`0x4b3d52`).
    #[default]
    General,
    /// A skill line's `SkillLine.dbc` name (`0x4b3d8b`).
    Line(String),
    /// A skill line with no `SkillLine.dbc` row: nil, and a nil texture (`0x4b3dbd`).
    Missing,
}

impl From<&str> for SpellTabName {
    fn from(name: &str) -> Self {
        Self::Line(name.to_string())
    }
}

/// One spell in the flat book, every field resolved by the app.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct SpellSlotView {
    pub spell_id: u32,
    pub name: String,
    /// The rank line, `Spell.dbc`'s `NameSubtext`; `None` shows no second line.
    pub rank: Option<String>,
    pub texture: Option<String>,
    /// `SPELL_ATTR_PASSIVE`: grays the name and refuses `CastSpell` and `CastSpellByName`, never
    /// a pickup (the reference does not block one).
    pub passive: bool,
    /// `IsCurrentCast`, the checked ring: the reference (`0x4b3600`) answers it only for a
    /// shapeshift into the player's current form or the open trade-skill window's spell, never an
    /// ordinary cast.
    pub current: bool,
    /// `(start_ms on the GetTime clock, duration_ms, enabled)`, the triple the action bar carries;
    /// `None` is cold. The start is absolute, so a running cooldown never churns the book diff.
    pub cooldown: Option<(i64, u32, bool)>,
    /// `GetSpellAutocast`'s `(allowed, enabled)`, pet book only, read off the pet's raw word
    /// (`0x4bd160`, bits 31 and 30).
    pub autocast: Option<(bool, bool)>,
    /// The pet slot's packed word as the server sent it, which `PickupSpell(id, "pet")` puts on the
    /// cursor (`0x4b3260` hands `0x494e20` a pointer to it); 0 in the player book.
    pub packed: u32,
    /// The face an action bar paints for this spell now, when it is not `texture`: the weapon
    /// face (`0x4e6870`) or the live `ActiveIconID` (`0x4e6bbd`, the pet bar's `0x4bdd2f`), which
    /// the book never serves; `Some(None)` paints none. A drop onto a bar writes it, so the slot's
    /// in-place event reads the face its feed would.
    pub bar_texture: Option<Option<String>>,
}

impl SpellSlotView {
    /// The face an action bar paints for this spell.
    pub fn bar_face(&self) -> Option<String> {
        self.bar_texture
            .clone()
            .unwrap_or_else(|| self.texture.clone())
    }
}

/// The pet's book, the reference's second flat array (`0xb6f098`, count `0xb71174`):
///
/// - no tabs, so `GetNumSpellTabs` and `GetSpellTabInfo` take no book type: `SpellBookFrame_Update`
///   hides the skill-line tabs for it (`SpellBookFrame.lua:124`) and `SpellBook_GetSpellID` adds
///   no tab offset (`SpellBookFrame.lua:460-462`);
/// - its own add gate (`0x4b2f90`): in `Spell.dbc` with `Attributes & 0x80` (DO_NOT_DISPLAY)
///   clear, without the player book's tradeskill and `castUI` tests;
/// - the player book's order: `0x4b2fd0` sorts it with `0x4b30c0` (spell-line group, name, rank).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct PetBookState {
    /// `HasPetSpells`' second return, `ChrClasses.dbc` field 4 (`"PET"` or `"DEMON"`), a key
    /// FrameXML looks up as `PET_TYPE_<token>`; `None` only while there is no book.
    pub token: Option<String>,
    pub slots: Vec<SpellSlotView>,
}

/// The player's book: the skill-line tabs and the flat slot list they index into.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct SpellBookState {
    pub tabs: Vec<SpellTabView>,
    pub slots: Vec<SpellSlotView>,
}

/// 12340 CGSpellBook::UpdateSpells keeps the final ranked entry in each same-name run,
/// separately within each skill line. Unranked entries remain distinct.
fn highest_rank_slots(book: &SpellBookState, tab: &SpellTabView) -> Vec<usize> {
    let mut visible: Vec<usize> = Vec::new();
    for (index, slot) in book
        .slots
        .iter()
        .enumerate()
        .skip(tab.offset as usize)
        .take(tab.num_spells as usize)
    {
        // GetSpellProgressionRank (0x0053B540): a nonzero ASCII numeric rank.
        let ranked = slot
            .rank
            .as_deref()
            .unwrap_or_default()
            .bytes()
            .any(|byte| (b'1'..=b'9').contains(&byte));
        if ranked
            && visible
                .last()
                .is_some_and(|&last| book.slots[last].name == slot.name)
        {
            *visible.last_mut().expect("nonempty ranked run") = index;
        } else {
            visible.push(index);
        }
    }
    visible
}

impl super::UiScript {
    /// Replace the book; the app fires `SPELLS_CHANGED` on its own diff.
    pub fn set_spellbook(&mut self, state: SpellBookState) {
        self.model_mut().spellbook = state;
    }

    /// Replace the player's all-learned flat spell list (`s_spellList`), in reference slot order.
    pub fn set_spell_list(&mut self, state: Vec<SpellSlotView>) {
        self.model_mut().spell_list = state;
    }

    /// The player's all-learned flat spell list as it stands.
    pub fn spell_list(&self) -> Vec<SpellSlotView> {
        self.model_ref().spell_list.clone()
    }

    /// Replace the pet's book; its `SPELLS_CHANGED` is the pet spell message's own sort
    /// (`0x4bdadb` → `0x4b2fd0`), which the app signals at the packet.
    pub fn set_pet_book(&mut self, state: PetBookState) {
        self.model_mut().pet_book = state;
    }

    /// The pet's book as it stands, for the app's name lookups (a macro's bound spell).
    pub fn pet_spellbook(&self) -> PetBookState {
        self.model_mut().pet_book.clone()
    }

    /// Take the `CastSpell(id, "pet")` calls out of the call stream as `(spell id, onSelf)`: each
    /// is a `CMSG_PET_ACTION` with a type-1 word (`0x4b34ce`), not a player cast.
    pub fn take_pet_spell_casts(&mut self) -> Vec<(u32, bool)> {
        self.take_calls_where(|c| match c {
            ScriptCall::CastPetSpell { spell_id, on_self } => Some((*spell_id, *on_self)),
            _ => None,
        })
    }

    /// The spell ids the `ToggleSpellAutocast` calls a harness VM kept carry:
    /// `CMSG_PET_SPELL_AUTOCAST` (0x2F3, sent by `0x4bccb0`) names a spell id, where the pet bar's
    /// toggle sends `CMSG_PET_SET_ACTION`.
    pub fn take_pet_spell_autocasts(&mut self) -> Vec<u32> {
        self.take_calls_where(|c| match c {
            ScriptCall::Pet(super::PetCall::SpellAutocast(spell_id)) => Some(*spell_id),
            _ => None,
        })
    }

    /// The pushed book, for resolving a macro's spell by the rule `CastSpellByName` uses, so the
    /// bar and the cast agree on which rank a bare `/cast` means.
    pub fn spellbook(&self) -> SpellBookState {
        self.model_mut().spellbook.clone()
    }

    /// Take the `CastSpell` and `CastSpellByName` calls out of the call stream as
    /// `(spell id, onSelf)`.
    pub fn take_spell_casts(&mut self) -> Vec<(u32, bool)> {
        self.take_calls_where(|c| match c {
            ScriptCall::CastSpell {
                spell_id, on_self, ..
            } => Some((*spell_id, *on_self)),
            _ => None,
        })
    }

    /// Take the `SpellStopCasting()` calls out of the call stream: whether there was one. The app
    /// stops the auto-repeat first, else the in-flight cast, the reference's order.
    pub fn take_spell_stop(&mut self) -> bool {
        !self
            .take_calls_where(|c| matches!(c, ScriptCall::SpellStopCasting).then_some(()))
            .is_empty()
    }

    /// Whether the spell-targeting cursor is up, for `SpellIsTargeting()` and
    /// `SpellStopTargeting()`; pushed each frame before the input pass runs the ESC chain. Arming
    /// ends repair mode, as `HideRepairCursor` does: the targeting arm writes the Cast base mode
    /// over Repair (`0x6e50b0`), and its end restores Point (`0x6e49f5`, `0x6e554c`), never Repair.
    pub fn set_spell_targeting(&mut self, targeting: bool) {
        let mut model = self.model_mut();
        model.spell_targeting = targeting;
        if targeting {
            model.repair_mode = false;
        }
    }

    /// Take the `SpellStopTargeting()` calls, the ESC chain's rung (`UIParent.lua:1490`), out of
    /// the call stream: whether there was one. The app clears its targeting mode.
    pub fn take_stop_targeting(&mut self) -> bool {
        !self
            .take_calls_where(|c| matches!(c, ScriptCall::SpellStopTargeting).then_some(()))
            .is_empty()
    }
}

/// Whether `bookType` names the pet book: a case-insensitive compare with `"pet"` alone
/// (`0x4b3f27`), so any other string, `"spell"` included, is the player's book.
pub(super) fn is_pet_book(book_type: &str) -> bool {
    book_type.eq_ignore_ascii_case(BOOKTYPE_PET)
}

/// The reference's shared spell-slot marshaller (`0x4b3ec0`): arg 1 a number, arg 2 a number or
/// string (`0x4b3ee8`), and the index `trunc(arg1 - 1)` in `[0, 0x400)`, else the binding raises
/// `Invalid spell slot in <Verb>`. Answers the 1-based id and the normalised book type.
pub(super) fn spell_slot_args(
    id: Value,
    book_type: Value,
    verb: &str,
) -> mlua::Result<(u32, String)> {
    let invalid = || mlua::Error::runtime(format!("Invalid spell slot in {verb}"));
    // `lua_isnumber` + `lua_tonumber` (`0x6f34d0`/`0x6f3620`): a numeric string is a number.
    let index = match id {
        Value::Integer(i) => i as f64,
        Value::Number(n) => n,
        Value::String(s) => s
            .to_str()
            .ok()
            .and_then(|s| s.trim().parse::<f64>().ok())
            .ok_or_else(invalid)?,
        _ => return Err(invalid()),
    };
    let book = match book_type {
        Value::String(s) => s.to_str().map(|s| s.to_string()).map_err(|_| invalid())?,
        Value::Integer(_) | Value::Number(_) => String::new(),
        _ => return Err(invalid()),
    };
    // `fsub 1.0` then `_ftol` (`0x4b3efd`, `0x532dd9`): the cast wraps to its low dword, so
    // 4294967297 is slot 1, and the signed result must lie in `[0, 0x400)`.
    let index = super::binding_abi::ftol(index - 1.0);
    if !(0..1024).contains(&index) {
        return Err(invalid());
    }
    let book = if is_pet_book(&book) {
        BOOKTYPE_PET
    } else {
        BOOKTYPE_SPELL
    };
    Ok((index as u32 + 1, book.to_string()))
}

/// Wrath-only compatibility for `GetActionInfo`'s spell fallback. 12340's `GetActionInfo`
/// (`ActionBarFrame_Scripts.cpp::Script_GetActionInfo`, `0x005A8F10`, lines 72-143) answers
/// `GetSpellSlot(spellId, petSpell) + 1` as the spell's key; when the spell has no displayed book
/// slot Project B keeps the donor fallback and answers the spell ID instead (`action.rs`'s
/// `map_or(id, ...)`). Addons then pass that ID and the book type straight back to the spell
/// queries, where `GetSlotFromLua` (`SpellBookFrame.cpp:1447-1487`) would raise.
///
/// Accept exactly that pair: a numeric value outside the 1..=1024 book-slot range that is a spell
/// currently placed in an action slot. `None` for the vanilla target, an in-range slot, a
/// non-integral or out-of-`u32` value, and a value not on the action bar.
pub(super) fn action_bar_spell_id(model: &Model, value: f64) -> Option<u32> {
    if model.target != super::UiTarget::Wrath335 {
        return None;
    }
    if !value.is_finite() || value.fract() != 0.0 {
        return None;
    }
    if !(1.0..=f64::from(u32::MAX)).contains(&value) || value <= 1024.0 {
        return None;
    }
    let spell_id = value as u32;
    model
        .actions
        .values()
        .any(|slot| slot.kind == ACTION_KIND_SPELL && slot.action == spell_id)
        .then_some(spell_id)
}

/// The `(id, bookType)` form as a Wrath action-bar spell ID rather than a 1-based book slot.
/// Answers the spell ID. Only a numeric first argument and a player-book string qualify; a
/// numeric string is numeric, as `lua_isnumber` and [`spell_slot_args`] treat it. Every other
/// shape keeps the slot marshaller's error.
///
/// The pet book is rejected: `GetActionInfo`'s raw-ID fallback is always the player book. Its
/// `"pet"` arm resolves a slot in `pet_book.slots`, so `position()` always finds that spell and
/// `map_or(id, ...)` is never taken for it. Accepting `"pet"` would let a player bar ID read a pet
/// cooldown.
pub(super) fn action_bar_spell_reference(
    lua: &Lua,
    id: Value,
    book_type: Value,
) -> mlua::Result<Option<u32>> {
    let Value::String(book) = book_type else {
        return Ok(None);
    };
    if is_pet_book(&book.to_string_lossy()) {
        return Ok(None);
    }
    let Some(value) = lua.coerce_number(id)? else {
        return Ok(None);
    };
    let model = lua.app_data_ref::<Model>().expect("model app_data");
    Ok(action_bar_spell_id(&model, value))
}

/// The 1-based book id as a 0-based slot index.
fn slot_index(id: u32) -> Option<usize> {
    usize::try_from(id.checked_sub(1)?).ok()
}

/// Shared display shaping for the pushed book and the Wrath host's live owner query.
pub(super) fn cooldown_tuple(cooldown: Option<(i64, u32, bool)>, now: f64) -> (f64, f64, i32) {
    match cooldown {
        Some((start_ms, duration_ms, enabled)) => {
            let (start, duration) = (start_ms as f64 / 1000.0, f64::from(duration_ms) / 1000.0);
            if start + duration > now || !enabled {
                (
                    crate::script::clock::held_start(start, enabled, now),
                    duration,
                    i32::from(enabled),
                )
            } else {
                (0.0, 0.0, 1)
            }
        }
        None => (0.0, 0.0, 1),
    }
}

pub(super) fn book_cooldown(
    lua: &Lua,
    (id, book_type): (Value, Value),
) -> mlua::Result<(f64, f64, i32)> {
    let now = crate::script::clock::now(lua);
    let (id, book_type) = match spell_slot_args(id.clone(), book_type.clone(), "GetSpellCooldown") {
        Ok(slot) => slot,
        Err(err) => {
            // The same Wrath action-bar spell-ID pair `GetSpellInfo` accepts (see
            // `action_bar_spell_reference`). Forward to the cooldown owner directly, as the
            // reference's `Script_GetSpellCooldown` (`SpellBookFrame_Scripts.cpp:504-534`) calls
            // `Spell_C_GetSpellCooldown` without a `Spell.dbc` lookup; `None` is the cold answer.
            let Some(spell_id) = action_bar_spell_reference(lua, id, book_type)? else {
                return Err(err);
            };
            return Ok(cooldown_tuple(
                super::host::with_host(lua, |host| host.spell_cooldown(spell_id, false)).flatten(),
                now,
            ));
        }
    };
    let model = lua.app_data_ref::<Model>().expect("model app_data");
    Ok(cooldown_tuple(
        book_slot(&model, id, &book_type).and_then(|s| s.cooldown),
        now,
    ))
}

/// The slot a `bookType` binding reads. The reference forks `isPet ? [0xb6f098 + 4*i] :
/// [0xb700f0 + 4*i]` in each binding (`0x4b3f5d`, `0x4b40e6`, `0x4b3735`, `0x4b3339`) and in
/// `GameTooltip:SetSpell` (`0x532e1c`/`0x532e2a`), which shares this.
pub(super) fn book_slot<'a>(
    model: &'a Model,
    id: u32,
    book_type: &str,
) -> Option<&'a SpellSlotView> {
    let slots = if is_pet_book(book_type) {
        &model.pet_book.slots
    } else if !model.spell_list.is_empty() {
        &model.spell_list
    } else {
        &model.spellbook.slots
    };
    slots.get(slot_index(id)?)
}

/// `PickupSpell(id, bookType)` (`0x4b42a0` into `0x4b3260`), the spell button's drag and
/// shift-click (`SpellBookFrame.lua:266-290`). It reads the held spell, then clears with
/// `ClearCursor(1,1)` (`0x4b3293`) whatever is held. Picking up the spell already held only puts
/// it down (`0x4b329a`), and with another spell held the clear is all (`0x4b32aa`). Otherwise the
/// slot's setter runs, its own inner clear signalling again on the empty cursor: the pet arm puts
/// the pet's raw word on the cursor (`0x494e20`, cursor mode 4), the player arm a spell id
/// (`0x494d20`, mode 3); only the pet word drops on the pet bar. Returns whether a payload went
/// on.
fn pickup_spell(lua: &Lua, id: u32, book_type: &str) -> bool {
    let (payload, target, held) = {
        let model = lua.app_data_ref::<Model>().expect("model app_data");
        let held = match &model.cursor {
            Some(CursorPayload::Spell(s)) => s.spell_id,
            _ => 0,
        };
        let Some(slot) = book_slot(&model, id, book_type) else {
            drop(model);
            verb(lua, clear_cursor);
            return false;
        };
        let payload = if is_pet_book(book_type) {
            // `0x494e20` refuses type 0 and types 8 and up, before its clear.
            let packed = slot.packed;
            (1..=7).contains(&((packed >> 24) & 0x3F)).then(|| {
                CursorPayload::PetAction(super::cursor::CursorPetAction {
                    // No source slot: the word comes from the book, not the bar.
                    src_slot: 0,
                    packed,
                    passive: slot.passive,
                    texture: slot.texture.clone(),
                    view: super::pet::book_word_view(slot),
                })
            })
        } else {
            Some(CursorPayload::Spell(CursorSpell {
                spell_id: slot.spell_id,
                texture: slot.texture.clone(),
                passive: slot.passive,
            }))
        };
        (payload, slot.spell_id, held)
    };
    verb(lua, clear_cursor);
    if target == held || held != 0 {
        return false;
    }
    payload.is_some_and(|payload| set_cursor(lua, true, |_| Some(payload)))
}

/// `PickupCompanion`'s cursor (`CGSpellBook::PickupCompanion`): the companion's spell, with
/// [`pickup_spell`]'s clear and put-down rules, for a spell outside the book.
pub(super) fn pickup_spell_id(lua: &Lua, spell_id: u32, texture: Option<String>) -> bool {
    let held = match &lua.app_data_ref::<Model>().expect("model app_data").cursor {
        Some(CursorPayload::Spell(s)) => s.spell_id,
        _ => 0,
    };
    verb(lua, clear_cursor);
    if spell_id == held || held != 0 {
        return false;
    }
    let payload = CursorPayload::Spell(CursorSpell {
        spell_id,
        texture,
        passive: false,
    });
    set_cursor(lua, true, |_| Some(payload))
}

/// `IsHelpfulSpell`/`IsHarmfulSpell` (`SpellBookFrame_Scripts.cpp:448,469`): resolve the
/// `(id, bookType)` slot or the name/rank form through `GetSlotFromLua`, then ask the existing
/// spell catalog's `SpellRec::IsHelpfulOrHarmful` (`0x007FE1B0`). A numeric slot that is empty
/// answers nil; a name that resolves to no slot answers zero values, as the reference's failed
/// `GetSlotFromLua` does; a bad argument raises the marshaller's `Invalid spell slot`.
fn helpful_harmful(
    lua: &Lua,
    id: Value,
    book_type: Value,
    verb: &'static str,
    want: u8,
) -> mlua::Result<MultiValue> {
    let invalid = || mlua::Error::runtime(format!("Invalid spell slot in {verb}"));
    if lua.coerce_number(id.clone())?.is_some() {
        if lua.coerce_string(book_type.clone())?.is_none() {
            return Err(invalid());
        }
        let spell_id = match spell_slot_args(id.clone(), book_type.clone(), verb) {
            Ok((id, book)) => {
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                match book_slot(&model, id, &book) {
                    Some(slot) => slot.spell_id,
                    // An empty slot inside the range answers nil, not zero values
                    // (`SpellBookFrame_Scripts.cpp:458` reads spell id 0, which has no record).
                    None => return Ok(MultiValue::from_vec(vec![Value::Nil])),
                }
            }
            // The host's Wrath action-bar fallback: `GetActionInfo` can hand back a raw spell id
            // for a bar spell with no displayed book slot.
            Err(err) => match action_bar_spell_reference(lua, id, book_type)? {
                Some(spell_id) => spell_id,
                None => return Err(err),
            },
        };
        return classify_spell(lua, spell_id, want);
    }
    let Some(name) = lua.coerce_string(id)? else {
        return Err(invalid());
    };
    let mut name = name.to_string_lossy();
    let rank = lua.coerce_string(book_type)?;
    let model = lua.app_data_ref::<Model>().expect("model app_data");
    if let Some(rank) = rank {
        let rank = rank.to_string_lossy();
        if !model.unit(&rank).is_some_and(|unit| unit.exists) {
            name = format!("{name}({rank})");
        }
    }
    let player_slots = if model.spell_list.is_empty() {
        &model.spellbook.slots
    } else {
        &model.spell_list
    };
    let Some(spell) = resolve_spell_in_list(player_slots, &model.pet_book, &name) else {
        return Ok(MultiValue::new());
    };
    classify_spell(lua, spell.spell_id, want)
}

/// One classification answer: 1 when the catalog says `want`, else nil.
fn classify_spell(lua: &Lua, spell_id: u32, want: u8) -> mlua::Result<MultiValue> {
    let classification =
        super::host::with_host(lua, |host| host.spell_classification(spell_id)).flatten();
    Ok(MultiValue::from_vec(vec![match classification {
        Some(classification) if classification == want => flag(true),
        _ => Value::Nil,
    }]))
}

/// Register the spellbook globals.
pub(super) fn install(lua: &Lua) -> mlua::Result<()> {
    let g = lua.globals();

    g.set("BOOKTYPE_SPELL", BOOKTYPE_SPELL)?;
    g.set("BOOKTYPE_PET", BOOKTYPE_PET)?;

    // `UpdateSpells()` (`[0x4b43e0,0x4b43ec)`) only signals `SPELLS_CHANGED` (event 260, whose one
    // fire site is `0x4b302f`): no arguments read, no returns, no state change, and no re-sort,
    // which the other `SPELLS_CHANGED` sites do. The repaint is FrameXML's, through the event.
    // `SignalEvent` is synchronous, so this fires now, not on the next tick.
    g.set(
        "UpdateSpells",
        lua.create_function(|lua, ()| {
            super::tick::fire_event_into(lua, "SPELLS_CHANGED", Vec::new());
            Ok(())
        })?,
    )?;

    // `PlayerHasSpells()` is a constant 1 in the reference (it pushes 1.0 with no branch);
    // `MainMenuBarMicroButtons.xml:80` picks the spellbook micro button's tooltip by it.
    g.set("PlayerHasSpells", lua.create_function(|_, ()| Ok(1_i64))?)?;

    g.set(
        "GetNumSpellTabs",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.spellbook.tabs.len() as i64)
        })?,
    )?;

    if lua.app_data_ref::<Model>().expect("model app_data").target == super::UiTarget::Wrath335 {
        g.set(
            "GetKnownSlotFromHighestRankSlot",
            lua.create_function(|lua, index: Value| {
                let index = lua.coerce_number(index)?.unwrap_or(0.0).trunc();
                if !index.is_finite() || index < 1.0 || index > 1024.0 {
                    return Ok(0_i64);
                }
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                let book = &model.spellbook;
                // Script_GetKnownSlotFromHighestRankSlot (0x0053B650), absent slots return 0.
                Ok(book
                    .tabs
                    .iter()
                    .flat_map(|tab| highest_rank_slots(book, tab))
                    .nth(index as usize - 1)
                    .map_or(0, |known| known as i64 + 1))
            })?,
        )?;
    }

    // Vanilla GetSpellTabInfo(i) -> name, texture, offset, numSpells on every path.
    // Wrath adds the highest-rank offset/count (0x0053BE70).
    // (`0x4b3ce0`). Out of range, 0 and negatives included (`0x4b3d26`), is `nil, nil, 0, 0`
    // (`0x4b3e12`): `SpellBookFrame.lua:295` and `:328` compare `id > (offset + numSpells)`
    // unguarded, so the zeros hide every button where a nil would raise. In range, the General
    // tab's name is the `GENERAL` string read now (`0x4b3d4d`), a skill line with no DBC row
    // answers a nil name and texture (`0x4b3dbd`), and one with no icon a nil texture (SkillLine
    // 733, 753, 754). The index is truncated before the decrement, unlike in `0x4b3ec0`, so 0.5
    // is out of range.
    g.set(
        "GetSpellTabInfo",
        lua.create_function(|lua, i: Value| {
            let i = super::binding_abi::number_arg(lua, i, "Usage: GetSpellTabInfo(index)")?;
            // Zero or a negative fails `usize::try_from`, as the unsigned compare fails it.
            let (tab, wrath, visible_offset, visible_count) = {
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                let index = usize::try_from(i64::from(i) - 1).ok();
                let tab = index.and_then(|n| model.spellbook.tabs.get(n)).cloned();
                let wrath = model.target == super::UiTarget::Wrath335;
                let (offset, count) = match tab.as_ref() {
                    Some(tab) if wrath => {
                        let index = index.expect("resolved tab index");
                        let offset: usize = model.spellbook.tabs[..index]
                            .iter()
                            .map(|t| highest_rank_slots(&model.spellbook, t).len())
                            .sum();
                        (offset, highest_rank_slots(&model.spellbook, tab).len())
                    }
                    _ => (0, 0),
                };
                (tab, wrath, offset, count)
            };
            let Some(tab) = tab else {
                let mut values = vec![Value::Nil, Value::Nil, Value::Integer(0), Value::Integer(0)];
                if wrath {
                    values.extend([Value::Integer(0), Value::Integer(0)]);
                }
                return Ok(MultiValue::from_vec(values));
            };
            let texture = match &tab.texture {
                Some(t) => Value::String(lua.create_string(t)?),
                None => Value::Nil,
            };
            // A `GlobalStrings` read runs an `_G` `__index`, made with the Model released;
            // `GetText` answers a missing key with its empty string (`0x703bf0`).
            let name = match &tab.name {
                SpellTabName::General => Value::String(
                    lua.create_string(
                        crate::strings::global(
                            lua,
                            if wrath { "GENERAL_SPELLS" } else { "GENERAL" },
                        )
                        .unwrap_or_default(),
                    )?,
                ),
                SpellTabName::Line(name) => Value::String(lua.create_string(name)?),
                SpellTabName::Missing => Value::Nil,
            };
            let mut values = vec![
                name,
                texture,
                Value::Integer(i64::from(tab.offset)),
                Value::Integer(i64::from(tab.num_spells)),
            ];
            // Script_GetSpellTabInfo (0x0053BE70): Wrath adds the displayed interval.
            if wrath {
                values.extend([
                    Value::Integer(visible_offset as i64),
                    Value::Integer(visible_count as i64),
                ]);
            }
            Ok(MultiValue::from_vec(values))
        })?,
    )?;

    // GetSpellName(id, bookType) -> name, rank, always two values; a rankless spell's rank is "",
    // never nil: `0x4b4076` pushes `NameSubtext` through `0x6f3890`, which tests only pointer
    // nullity, and `SpellRec::Read` (`0x583750`) makes every string offset a pointer. 14,403 of
    // the 22,357 `Spell.dbc` rows have an empty one, `Attack` (spell 6603) among them.
    g.set(
        "GetSpellName",
        lua.create_function(|lua, (id, book_type): (Value, Value)| {
            let (id, book_type) =
                match spell_slot_args(id.clone(), book_type.clone(), "GetSpellName") {
                    Ok(slot) => slot,
                    Err(err) => {
                        // `GetSlotFromLua` (`SpellBookFrame.cpp:1447-1487`) raises for a numeric value
                        // outside the book; the ID `GetActionInfo` answers for a bar spell with no
                        // displayed slot is the one pair Wrath resolves through the host instead.
                        let Some(spell_id) = action_bar_spell_reference(lua, id, book_type)? else {
                            return Err(err);
                        };
                        let view =
                            super::host::with_host(lua, |host| host.spell_info(spell_id)).flatten();
                        let Some(view) = view else {
                            return Ok(MultiValue::from_vec(vec![Value::Nil, Value::Nil]));
                        };
                        return Ok(MultiValue::from_vec(vec![
                            Value::String(lua.create_string(&view.name)?),
                            Value::String(lua.create_string(view.rank.as_deref().unwrap_or(""))?),
                        ]));
                    }
                };
            // Out of `[0, 0x400)` already raised in `spell_slot_args`; the binding's own bound
            // check (`0x4b4018`) is never taken.
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(slot) = book_slot(&model, id, &book_type) else {
                // An empty slot inside the range answers two nils (`0x4b4086`).
                return Ok(MultiValue::from_vec(vec![Value::Nil, Value::Nil]));
            };
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string(&slot.name)?),
                Value::String(lua.create_string(slot.rank.as_deref().unwrap_or(""))?),
            ]))
        })?,
    )?;

    g.set(
        "GetSpellTexture",
        lua.create_function(|lua, (id, book_type): (Value, Value)| {
            let (id, book_type) = spell_slot_args(id, book_type, "GetSpellTexture")?;
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let tex = book_slot(&model, id, &book_type).and_then(|s| s.texture.clone());
            match tex {
                Some(t) => Ok(Value::String(lua.create_string(&t)?)),
                None => Ok(Value::Nil),
            }
        })?,
    )?;

    // IsCurrentCast(id, bookType) (`0x4b4370`) reads back the app's per-slot verdict,
    // `SpellSlotView::current`.
    // Wrath IsSelectedSpell (0x005412C0 -> IsSelectedSlot 0x0053D350) reads the same
    // form/profession selection verdict, rather than the transient in-flight cast.
    let wrath =
        lua.app_data_ref::<Model>().expect("model app_data").target == super::UiTarget::Wrath335;
    for verb in ["IsCurrentCast"]
        .into_iter()
        .chain(wrath.then_some("IsSelectedSpell"))
    {
        g.set(
            verb,
            lua.create_function(move |lua, (id, book_type): (Value, Value)| {
                let (id, book_type) = spell_slot_args(id, book_type, verb)?;
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                let current = book_slot(&model, id, &book_type).is_some_and(|s| s.current);
                // 1 or nil, never false, as the reference's bindings answer.
                match current {
                    true => Ok(Value::Integer(1)),
                    false => Ok(Value::Nil),
                }
            })?,
        )?;
    }

    if wrath {
        // 3.3.5a `IsHelpfulSpell`/`IsHarmfulSpell` (`SpellBookFrame_Scripts.cpp:448,469`):
        // the `GetSlotFromLua` slot/name resolution over the existing spell catalog's
        // `SpellRec::IsHelpfulOrHarmful`.
        for (verb, want) in [("IsHelpfulSpell", 1), ("IsHarmfulSpell", 2)] {
            g.set(
                verb,
                lua.create_function(move |lua, (id, book_type): (Value, Value)| {
                    helpful_harmful(lua, id, book_type, verb, want)
                })?,
            )?;
        }
    }

    // GetSpellCooldown(id, bookType) -> start, duration, enable in `GetTime` seconds, as
    // `GetActionCooldown`: enable 0 for an on-hold cooldown; an expired or empty one answers the
    // reference's no-cooldown `(0, 0, 1)`, so a re-feed cannot replay the finish flash.
    g.set("GetSpellCooldown", lua.create_function(book_cooldown)?)?;

    g.set(
        "IsSpellPassive",
        lua.create_function(|lua, (id, book_type): (Value, Value)| {
            let (id, book_type) = spell_slot_args(id, book_type, "IsSpellPassive")?;
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(flag(
                book_slot(&model, id, &book_type).is_some_and(|s| s.passive),
            ))
        })?,
    )?;

    if wrath {
        // 12340 Script_IsPassiveSpell (0x00541340): the real slot's attributes & 0x40.
        g.set(
            "IsPassiveSpell",
            lua.create_function(|lua, args: MultiValue| {
                let input = args.front().cloned().unwrap_or(Value::Nil);
                let second = args.get(1).cloned().unwrap_or(Value::Nil);
                if lua.coerce_number(input.clone())?.is_some()
                    && lua.coerce_string(second.clone())?.is_some()
                {
                    let (id, book) = spell_slot_args(input, second, "IsPassiveSpell")?;
                    let model = lua.app_data_ref::<Model>().expect("model app_data");
                    return Ok(MultiValue::from_vec(vec![flag(
                        book_slot(&model, id, &book).is_some_and(|slot| slot.passive),
                    )]));
                }
                let name = lua
                    .coerce_string(input)?
                    .ok_or_else(|| mlua::Error::runtime("IsPassiveSpell(): Invalid spell slot"))?;
                let mut name = name.to_str()?.to_owned();
                let rank = lua.coerce_string(second)?;
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                if let Some(rank) = rank {
                    let rank = rank.to_str()?;
                    if !model.unit(&rank).is_some_and(|unit| unit.exists) {
                        name = format!("{name}({rank})");
                    }
                }
                let player_slots = if model.spell_list.is_empty() {
                    &model.spellbook.slots
                } else {
                    &model.spell_list
                };
                let Some(spell) = resolve_spell_in_list(player_slots, &model.pet_book, &name)
                else {
                    return Ok(MultiValue::new());
                };
                Ok(MultiValue::from_vec(vec![flag(spell.passive)]))
            })?,
        )?;
    }

    // CastSpell(id, bookType [, onSelf]), the plain click, queues the slot's spell unless it is
    // passive. The third argument goes through `GetBoolOrDefault(L, 3, 0)` (`0x4b4333`-`0x4b433c`),
    // and a nonzero one swaps the target guid for the active player's (`0x4b4345`) before the
    // dispatcher `0x4b3300`. On the pet book that forks at `0x4b34c8` (the player's cast is
    // `0x6e5a90`) to send `CMSG_PET_ACTION` (0x175), `{ u64 [0xb714a0], u32 (spellId & 0xFFFF) |
    // 0x01000000, u64 target }` (`0x4b34ce`), so the pet book casts a spell not on the bar; the
    // target falls back to the selection (`0x4b34af`), as in `CastPetAction`. The app sends both at
    // the drain.
    g.set(
        "CastSpell",
        lua.create_function(
            |lua, (id, book_type, on_self): (Value, Value, Option<Value>)| {
                let (id, book_type) = spell_slot_args(id, book_type, "CastSpell")?;
                let on_self = bool_or_default(on_self.as_ref(), false);
                // The player book's cast is `TryCastSpell`, behind the gate's tag 2 (`0x6e4bc1`),
                // after the cancels of an active aura or form (`0x4b3466`, `0x4b35da`), so the call
                // is queued whatever the gate said and carries the answer to the cast alone; the
                // pet book's `CMSG_PET_ACTION` fork (`0x4b34c8`) is not gated.
                let pet = is_pet_book(&book_type);
                let may_cast = pet || protected::gate(lua, Tag::CAST);
                let spell_id = book_slot(
                    &lua.app_data_ref::<Model>().expect("model app_data"),
                    id,
                    &book_type,
                )
                .filter(|slot| !slot.passive)
                .map(|slot| slot.spell_id);
                if let Some(spell_id) = spell_id {
                    super::calls::submit(
                        lua,
                        if pet {
                            ScriptCall::CastPetSpell { spell_id, on_self }
                        } else {
                            ScriptCall::CastSpell {
                                spell_id,
                                on_self,
                                may_cast,
                            }
                        },
                    )?;
                }
                Ok(())
            },
        )?,
    )?;

    // HasPetSpells() -> numPetSpells, petToken: always two returns (`0x4b4410`), `(nil, nil)` with
    // no pet spells (`0x4b4420`). The count is a number: `SpellBook_GetCurrentPage` divides by it.
    g.set(
        "HasPetSpells",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let n = model.pet_book.slots.len();
            if n == 0 {
                return Ok(MultiValue::from_vec(vec![Value::Nil, Value::Nil]));
            }
            let token = match &model.pet_book.token {
                Some(t) => Value::String(lua.create_string(t)?),
                None => Value::String(lua.create_string(PET_TOKEN_FALLBACK)?),
            };
            Ok(MultiValue::from_vec(vec![Value::Integer(n as i64), token]))
        })?,
    )?;

    // GetSpellAutocast(id, bookType) -> autoCastAllowed, autoCastEnabled, 1 or nil each: always
    // two returns, `(nil, nil)` for the player book (`0x4b4180` tests the book at `0x4b41cb` and
    // `0x4b41d6`) and for an empty slot.
    g.set(
        "GetSpellAutocast",
        lua.create_function(move |lua, (id, book_type): (Value, Value)| {
            let (id, book_type) = spell_slot_args(id, book_type, "GetSpellAutocast")?;
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let (allowed, enabled) = book_slot(&model, id, &book_type)
                .filter(|_| is_pet_book(&book_type))
                .and_then(|s| s.autocast)
                .unwrap_or((false, false));
            Ok((flag(allowed), flag(enabled)))
        })?,
    )?;

    // ToggleSpellAutocast(id, bookType), the pet book's right click (`0x4b4240` → `0x4bccb0`): on a
    // usable pet (`0x4bccce`) an autocast-allowed word (`0x4bccf5`) flips bit 30, every bar slot
    // holding the same action takes the bit (`0x4bcd20`-`0x4bcd5a`), the host sends
    // `CMSG_PET_SPELL_AUTOCAST` inside the call, and `PET_BAR_UPDATE` fires before the verb
    // returns (`0x4bcdcb`).
    g.set(
        "ToggleSpellAutocast",
        lua.create_function(|lua, (id, book_type): (Value, Value)| {
            let (id, book_type) = spell_slot_args(id, book_type, "ToggleSpellAutocast")?;
            // `SendSpellAutocast 0x4bccb0` opens on the gate's tag 2 (`0x4bccc1`).
            if !is_pet_book(&book_type) || !protected::gate(lua, Tag::CAST) {
                return Ok(());
            }
            let flipped = super::tick::verb(lua, |model| {
                if !model.pet_bar.actions_usable {
                    return None;
                }
                let book = slot_index(id).and_then(|i| model.pet_book.slots.get_mut(i))?;
                if !book.autocast.is_some_and(|(allowed, _)| allowed) {
                    return None;
                }
                let word = book.packed ^ super::pet::AUTOCAST_ON;
                super::pet::set_book_word(book, word);
                let spell_id = book.spell_id;
                for slot in &mut model.pet_bar.slots {
                    let view = &mut slot.view;
                    if view.packed & super::pet::ACTION_MASK == word & super::pet::ACTION_MASK {
                        view.packed = (view.packed & !super::pet::AUTOCAST_ON)
                            | (word & super::pet::AUTOCAST_ON);
                        view.autocast_enabled = view.packed & super::pet::AUTOCAST_ON != 0;
                    }
                }
                Some(spell_id)
            });
            if let Some(spell_id) = flipped {
                super::calls::submit(
                    lua,
                    ScriptCall::Pet(super::PetCall::SpellAutocast(spell_id)),
                )?;
                super::tick::verb(lua, |model| model.raise("PET_BAR_UPDATE", Vec::new()));
            }
            Ok(())
        })?,
    )?;

    // CastSpellByName(name [, onSelf]) (`0x4b4ab0`), which `SlashCmdList["CAST"]` calls: the text
    // must be a string or a number (`lua_isstring`, `0x4b4abc`), else the usage error
    // (`0x846adc`). The target guid defaults to the selection (`0x4b4adb`), and a nonzero
    // `GetBoolOrDefault(L, 2, 0)` (`0x4b4aea`-`0x4b4af1`) swaps it for the active player's
    // (`0x4b4afa`). The name resolves in both books (`0x4b3950`), and the slot goes with its book
    // to the dispatcher `CastSpell` shares (`0x4b3300`, called at `0x4b4b24`): a pet match is the
    // `CMSG_PET_ACTION` fork (`0x4b34ce`), which tests no passive, and a player match the cast,
    // whose `TryCastSpell` refuses a passive silently (`0x6e4bb2`) ahead of its gate.
    g.set(
        "CastSpellByName",
        lua.create_function(|lua, (name, on_self): (Value, Option<Value>)| {
            let name = lua
                .coerce_string(name)?
                .ok_or_else(|| mlua::Error::runtime(USAGE_CAST_SPELL_BY_NAME))?;
            let on_self = bool_or_default(on_self.as_ref(), false);
            let found = {
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                let player_slots = if model.spell_list.is_empty() {
                    &model.spellbook.slots
                } else {
                    &model.spell_list
                };
                by_name::resolve_named_list(player_slots, &model.pet_book, &name.as_bytes())
            };
            let call = match found {
                Some(found) if found.pet => ScriptCall::CastPetSpell {
                    spell_id: found.spell_id,
                    on_self,
                },
                // `TryCastSpell`'s gate, tag 2 (`0x6e4bc1`), behind the cancels as for
                // `CastSpell`.
                Some(found) if !found.passive => ScriptCall::CastSpell {
                    spell_id: found.spell_id,
                    on_self,
                    may_cast: protected::gate(lua, Tag::CAST),
                },
                _ => return Ok(()),
            };
            super::calls::submit(lua, call)
        })?,
    )?;

    g.set(
        "PickupSpell",
        lua.create_function(|lua, (id, book_type): (Value, Value)| {
            let (id, book_type) = spell_slot_args(id, book_type, "PickupSpell")?;
            pickup_spell(lua, id, &book_type);
            Ok(())
        })?,
    )?;

    // SpellStopCasting() (`0x6e6e80`) stops the first of a running auto-repeat (`0x6ea080`,
    // `CMSG_CANCEL_AUTO_REPEAT_SPELL`) or an in-flight cast (`CMSG_CANCEL_CAST`) and answers 1,
    // else nil. A channel answers nil: the channel canceler `0x6e9b70` is never reached, and the
    // in-flight id `0xceca88` is 0 mid-channel (cleared at `0x6e7408`). The nil matters: the ESC
    // chain (`UIParent.lua:1489`) reaches the game menu only through it.
    g.set(
        "SpellStopCasting",
        lua.create_function(|lua, ()| {
            // The gate's tag 2 opens the function (`0x6e6e88`); a refusal answers nil, as nothing
            // to stop does (`0x6e6edd`).
            let may_stop = protected::gate(lua, Tag::CAST);
            // `0x6e6e80` reads only the auto-repeat key `0xceac30` and the in-flight id
            // `0xceca88`, which is 0 mid-channel, as the call that cast last left them.
            let stoppable = lua
                .app_data_ref::<Model>()
                .expect("model app_data")
                .cast_view
                .stoppable();
            if may_stop && stoppable {
                super::calls::submit(lua, ScriptCall::SpellStopCasting)?;
                Ok(Value::Integer(1))
            } else {
                Ok(Value::Nil)
            }
        })?,
    )?;

    // SpellIsTargeting() (`0x6e6cd0`): 1 while the targeting cursor is up, else nil.
    g.set(
        "SpellIsTargeting",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(flag(model.spell_targeting))
        })?,
    )?;

    // SpellCanTargetUnit("unit") (`0x6e6d00`): the argument is a string or a number (`0x6e6d0e`,
    // else `Usage:`), resolved through `0x515970` (`0x6e6d3a`), which raises for a token it does
    // not know; a token naming nobody answers nil (`0x6e6d43`), and a guid asks `0x6e6460`'s unit
    // leg whether the standing word clears against it, answering 1 or nil.
    g.set(
        "SpellCanTargetUnit",
        lua.create_function(|lua, unit: Value| {
            let token = crate::script::binding_abi::string_arg(
                lua,
                unit,
                r#"Usage: SpellCanTargetUnit("unit")"#,
            )?;
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let can = model
                .unit_guids
                .guid_of(&token)?
                .is_some_and(|guid| model.spell_targetable_units.contains(&guid));
            Ok(flag(can))
        })?,
    )?;

    // SpellStopTargeting() (`0x6e6e30`): while targeting, `0x6e4900` clears the word with no
    // packet and the binding answers 1, else nil, so the ESC chain (`UIParent.lua:1490`) falls
    // through to the game menu.
    g.set(
        "SpellStopTargeting",
        lua.create_function(|lua, ()| {
            // The gate's tag 2 opens the function (`0x6e6e38`); a refusal answers nil (`0x6e6e69`).
            let may_stop = protected::gate(lua, Tag::CAST);
            let targeting = lua
                .app_data_ref::<Model>()
                .expect("model app_data")
                .spell_targeting;
            if may_stop && targeting {
                super::calls::submit(lua, ScriptCall::SpellStopTargeting)?;
                Ok(Value::Integer(1))
            } else {
                Ok(Value::Nil)
            }
        })?,
    )?;

    Ok(())
}

/// `CGPetInfo::SetSpellAutocast(spell, on)`: the pet spell's word, its bar slots and the packet,
/// when it may autocast and is not already so.
fn set_pet_autocast(lua: &Lua, spell_id: u32, on: bool) -> mlua::Result<()> {
    let changed = super::tick::verb(lua, |model| {
        if !model.pet_bar.actions_usable {
            return false;
        }
        let Some(book) = model
            .pet_book
            .slots
            .iter_mut()
            .find(|slot| slot.spell_id == spell_id)
        else {
            return false;
        };
        if !book
            .autocast
            .is_some_and(|(allowed, now)| allowed && now != on)
        {
            return false;
        }
        let word = book.packed ^ super::pet::AUTOCAST_ON;
        super::pet::set_book_word(book, word);
        for slot in &mut model.pet_bar.slots {
            let view = &mut slot.view;
            if view.packed & super::pet::ACTION_MASK == word & super::pet::ACTION_MASK {
                view.packed =
                    (view.packed & !super::pet::AUTOCAST_ON) | (word & super::pet::AUTOCAST_ON);
                view.autocast_enabled = on;
            }
        }
        true
    });
    if changed {
        super::calls::submit(
            lua,
            ScriptCall::Pet(super::PetCall::SpellAutocast(spell_id)),
        )?;
        super::tick::verb(lua, |model| model.raise("PET_BAR_UPDATE", Vec::new()));
    }
    Ok(())
}

/// The spell verbs 3.3.5a takes by id (`SpellBookFrame_Scripts.cpp`).
pub(super) fn install_wrath(lua: &Lua) -> mlua::Result<()> {
    let g = lua.globals();
    // CastSpellByID(spellID [, unit]) (`0x53E060`): a spell of the player's book, else one of the
    // pet's while its bar answers.
    g.set(
        "CastSpellByID",
        lua.create_function(|lua, (id, unit): (Value, Option<Value>)| {
            let spell_id = super::binding_abi::index_arg32(
                lua,
                id,
                "Usage: CastSpellByID(spellID[, target])",
            )?;
            let Some(on_self) = super::container::wrath_cast_target(lua, unit.as_ref()) else {
                return Ok(());
            };
            if spell_id == 0 {
                return Ok(());
            }
            let (own, pet) = {
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                let slots = if model.spell_list.is_empty() {
                    &model.spellbook.slots
                } else {
                    &model.spell_list
                };
                (
                    slots.iter().any(|slot| slot.spell_id == spell_id),
                    model.pet_bar.actions_usable
                        && model
                            .pet_book
                            .slots
                            .iter()
                            .any(|slot| slot.spell_id == spell_id),
                )
            };
            // The totem bar's summon and recall spells are known without a book slot.
            let own = own
                || super::host::with_host(lua, |host| host.spell_known(spell_id, false)).flatten()
                    == Some(true);
            if own {
                let may_cast = protected::gate(lua, Tag::CAST);
                return super::calls::submit(
                    lua,
                    ScriptCall::CastSpell {
                        spell_id,
                        on_self,
                        may_cast,
                    },
                );
            }
            if pet {
                return super::calls::submit(lua, ScriptCall::CastPetSpell { spell_id, on_self });
            }
            Ok(())
        })?,
    )?;
    // IsCurrentSpell(spellID) or (slot, bookType) (`0x541500`): 1 while the spell is in flight or
    // waits for its target.
    g.set(
        "IsCurrentSpell",
        lua.create_function(|lua, args: mlua::MultiValue| {
            let first = args.front().cloned().unwrap_or(Value::Nil);
            let id = super::binding_abi::is_number(lua, first.clone()).filter(|_| args.len() == 1);
            let current = match (id, args.get(1)) {
                (Some(id), _) => {
                    let id = super::binding_abi::ftol(id) as u32;
                    let model = lua.app_data_ref::<Model>().expect("model app_data");
                    let view = &model.cast_view;
                    id != 0
                        && ([view.slot, view.targeting, view.auto_repeat].contains(&Some(id))
                            || model
                                .spellbook
                                .slots
                                .iter()
                                .chain(&model.spell_list)
                                .any(|slot| slot.spell_id == id && slot.current))
                }
                (None, Some(book)) => {
                    let (slot, book) = spell_slot_args(first, book.clone(), "IsCurrentSpell")?;
                    let model = lua.app_data_ref::<Model>().expect("model app_data");
                    book_slot(&model, slot, &book).is_some_and(|slot| slot.current)
                }
                (None, None) => {
                    let Some(name) = super::binding_abi::optional_string(lua, &first) else {
                        return Err(mlua::Error::runtime("Invalid spell slot in IsCurrentSpell"));
                    };
                    let model = lua.app_data_ref::<Model>().expect("model app_data");
                    let slots = if model.spell_list.is_empty() {
                        &model.spellbook.slots
                    } else {
                        &model.spell_list
                    };
                    by_name::resolve_named_list(slots, &model.pet_book, name.as_bytes())
                        .is_some_and(|found| {
                            slots
                                .iter()
                                .any(|slot| slot.spell_id == found.spell_id && slot.current)
                        })
                }
            };
            Ok(if current {
                Value::Integer(1)
            } else {
                Value::Nil
            })
        })?,
    )?;
    // EnableSpellAutocast and DisableSpellAutocast (`0x541140`, `0x5411A0`): `/petautocaston` and
    // `/petautocastoff` pass a name, an addon a slot of the pet's book.
    for (verb, on) in [
        ("EnableSpellAutocast", true),
        ("DisableSpellAutocast", false),
    ] {
        g.set(
            verb,
            lua.create_function(move |lua, (which, book): (Value, Option<Value>)| {
                if !protected::gate(lua, Tag::CAST) {
                    return Ok(());
                }
                let spell_id = match book.filter(|book| !matches!(book, Value::Nil)) {
                    Some(book) => {
                        let (id, book) = spell_slot_args(which, book, verb)?;
                        let model = lua.app_data_ref::<Model>().expect("model app_data");
                        is_pet_book(&book)
                            .then(|| book_slot(&model, id, &book).map(|slot| slot.spell_id))
                            .flatten()
                    }
                    None => {
                        let name =
                            super::binding_abi::optional_string(lua, &which).unwrap_or_default();
                        let model = lua.app_data_ref::<Model>().expect("model app_data");
                        by_name::resolve_named_list(&[], &model.pet_book, name.as_bytes())
                            .filter(|found| found.pet)
                            .map(|found| found.spell_id)
                    }
                };
                match spell_id.filter(|&id| id != 0) {
                    Some(id) => set_pet_autocast(lua, id, on),
                    None => Ok(()),
                }
            })?,
        )?;
    }
    Ok(())
}

#[cfg(test)]
mod by_name_tests;

#[cfg(test)]
mod tests {
    use super::{
        pickup_spell, PetBookState, SpellBookState, SpellSlotView, SpellTabName, SpellTabView,
    };
    use crate::script::cursor::{CursorAction, CursorPayload};
    use crate::script::{CallHost, CallTail, ScriptCall, UiScript, UiTarget};

    #[test]
    fn spell_is_targeting_answers_one_or_nil() {
        let mut s = UiScript::new().unwrap();
        assert!(s.eval::<bool>("return SpellIsTargeting() == nil").unwrap());
        s.set_spell_targeting(true);
        assert!(s.eval::<bool>("return SpellIsTargeting() == 1").unwrap());
        s.set_spell_targeting(false);
        assert!(s.eval::<bool>("return SpellIsTargeting() == nil").unwrap());
    }

    /// Two tabs: Fire (Fireball, and Fire Blast marked passive) and Frost (Frost Armor).
    fn book() -> SpellBookState {
        SpellBookState {
            tabs: vec![
                SpellTabView {
                    name: "Fire".into(),
                    texture: Some("Interface\\Icons\\Spell_Fire_FlameBolt".into()),
                    offset: 0,
                    num_spells: 2,
                },
                SpellTabView {
                    name: "Frost".into(),
                    texture: Some("Interface\\Icons\\Spell_Frost_FrostBolt02".into()),
                    offset: 2,
                    num_spells: 1,
                },
            ],
            slots: vec![
                SpellSlotView {
                    spell_id: 133,
                    name: "Fireball".into(),
                    rank: Some("Rank 1".into()),
                    texture: Some("Interface\\Icons\\Spell_Fire_FlameBolt".into()),
                    passive: false,
                    current: false,
                    cooldown: None,
                    ..Default::default()
                },
                SpellSlotView {
                    spell_id: 2136,
                    name: "Fire Blast".into(),
                    rank: Some("Rank 1".into()),
                    texture: Some("Interface\\Icons\\Spell_Fire_FireBolt02".into()),
                    passive: true, // not really passive: exercises the refusal
                    current: false,
                    cooldown: None,
                    ..Default::default()
                },
                SpellSlotView {
                    spell_id: 168,
                    name: "Frost Armor".into(),
                    rank: Some("Rank 1".into()),
                    texture: Some("Interface\\Icons\\Spell_Frost_FrostArmor02".into()),
                    passive: false,
                    current: false,
                    cooldown: None,
                    ..Default::default()
                },
            ],
        }
    }

    #[test]
    fn is_current_cast_reads_the_slot_verdict() {
        let mut s = UiScript::new().unwrap();
        assert!(s
            .eval::<bool>("return IsCurrentCast(1, BOOKTYPE_SPELL) == nil")
            .unwrap());
        let mut b = book();
        b.slots[0].current = true;
        s.set_spellbook(b);
        assert_eq!(
            s.eval::<i64>("return IsCurrentCast(1, BOOKTYPE_SPELL)")
                .unwrap(),
            1
        );
        assert!(s
            .eval::<bool>("return IsCurrentCast(2, BOOKTYPE_SPELL) == nil")
            .unwrap());
        assert!(s
            .eval::<bool>("return IsCurrentCast(1, BOOKTYPE_PET) == nil")
            .unwrap());
        assert!(s
            .eval::<bool>("return IsCurrentCast(99, BOOKTYPE_SPELL) == nil")
            .unwrap());
    }

    #[test]
    fn get_spell_cooldown_reads_the_slot_triple() {
        let mut s = UiScript::new().unwrap();
        s.set_spellbook(book());
        s.tick(20.0); // GetTime = 20

        // Cold slot: the reference's no-cooldown shape.
        assert_eq!(
            s.eval::<(f64, f64, i64)>("return GetSpellCooldown(1, BOOKTYPE_SPELL)")
                .unwrap(),
            (0.0, 0.0, 1)
        );

        let mut b = book();
        b.slots[0].cooldown = Some((14_000, 10_000, true)); // running: 4 s elapsed of 10
        b.slots[1].cooldown = Some((2_000, 8_000, false)); // on hold: parked since t=2
        b.slots[2].cooldown = Some((5_000, 10_000, true)); // elapsed at t=15: cold
        s.set_spellbook(b);
        assert_eq!(
            s.eval::<(f64, f64, i64)>("return GetSpellCooldown(1, BOOKTYPE_SPELL)")
                .unwrap(),
            (14.0, 10.0, 1)
        );
        // On hold survives the expiry guard, and its start is the call's now (`0x6e1517`).
        assert_eq!(
            s.eval::<(f64, f64, i64)>("return GetSpellCooldown(2, BOOKTYPE_SPELL)")
                .unwrap(),
            (20.0, 8.0, 0)
        );
        s.tick(0.02);
        let (start, _, _) = s
            .eval::<(f64, f64, i64)>("return GetSpellCooldown(2, BOOKTYPE_SPELL)")
            .unwrap();
        assert_eq!(start, s.eval::<f64>("return GetTime()").unwrap());
        assert!(
            (start - 20.02).abs() < 1e-9,
            "a second poll reads its own now"
        );
        // Elapsed goes cold.
        assert_eq!(
            s.eval::<(f64, f64, i64)>("return GetSpellCooldown(3, BOOKTYPE_SPELL)")
                .unwrap(),
            (0.0, 0.0, 1)
        );
        // No pet book, and past the book, answer cold too.
        assert_eq!(
            s.eval::<(f64, f64, i64)>("return GetSpellCooldown(1, BOOKTYPE_PET)")
                .unwrap(),
            (0.0, 0.0, 1)
        );
        assert_eq!(
            s.eval::<(f64, f64, i64)>("return GetSpellCooldown(99, BOOKTYPE_SPELL)")
                .unwrap(),
            (0.0, 0.0, 1)
        );
    }

    #[test]
    fn tab_info_shapes_and_book_id_offsets() {
        let mut s = UiScript::new().unwrap();
        assert_eq!(s.eval::<i64>("return GetNumSpellTabs()").unwrap(), 0);
        // Lua compares only the first value; `out_of_range_answers_four_values` checks the arity.
        assert!(s
            .eval::<bool>("return (GetSpellTabInfo(1)) == nil")
            .unwrap());

        s.set_spellbook(book());
        assert_eq!(s.eval::<i64>("return GetNumSpellTabs()").unwrap(), 2);

        let (name, texture, offset, num) = s
            .eval::<(String, String, i64, i64)>("return GetSpellTabInfo(1)")
            .unwrap();
        assert_eq!(
            (name.as_str(), texture.as_str(), offset, num),
            ("Fire", "Interface\\Icons\\Spell_Fire_FlameBolt", 0, 2)
        );
        let (name2, _tex2, offset2, num2) = s
            .eval::<(String, String, i64, i64)>("return GetSpellTabInfo(2)")
            .unwrap();
        assert_eq!((name2.as_str(), offset2, num2), ("Frost", 2, 1));

        // Out of range: nil first.
        assert!(s.eval::<bool>("return GetSpellTabInfo(3) == nil").unwrap());
    }

    /// The General tab's name is `GENERAL` read at the call (`0x4b3d4d`), so a rewrite reaches
    /// the next call, and empty without it (`0x703bf0`); a line with no DBC row answers a nil name
    /// and texture (`0x4b3dbd`).
    #[test]
    fn the_general_tab_reads_its_name_at_each_call() {
        let mut s = UiScript::new().unwrap();
        s.set_spellbook(SpellBookState {
            tabs: vec![
                SpellTabView {
                    name: SpellTabName::General,
                    texture: Some("Interface\\Icons\\Ability_Kick".into()),
                    offset: 0,
                    num_spells: 1,
                },
                SpellTabView {
                    name: SpellTabName::Missing,
                    texture: None,
                    offset: 1,
                    num_spells: 1,
                },
            ],
            slots: Vec::new(),
        });
        let first = |s: &UiScript| s.eval::<String>("return (GetSpellTabInfo(1))").unwrap();
        assert_eq!(first(&s), "");
        s.run(r#"GENERAL = "Allgemein""#).unwrap();
        assert_eq!(first(&s), "Allgemein");
        s.run(r#"GENERAL = "General""#).unwrap();
        assert_eq!(first(&s), "General");
        assert!(s
            .eval::<bool>("local n, t = GetSpellTabInfo(2) return n == nil and t == nil")
            .unwrap());
    }

    /// The reference's marshaller, `0x4b3ec0`.
    #[test]
    fn the_slot_marshaller_gates_the_index_and_names_the_book() {
        let mut s = UiScript::new().unwrap();
        s.set_spellbook(book());
        s.set_pet_book(pet_book());
        for bad in ["0", "-11", "1025", "nil", "\"x\"", "{}"] {
            let err = s
                .eval::<mlua::Value>(&format!("return GetSpellTexture({bad}, BOOKTYPE_SPELL)"))
                .expect_err(bad)
                .to_string();
            assert!(
                err.contains("Invalid spell slot in GetSpellTexture"),
                "{bad}: {err}"
            );
        }
        assert!(
            s.eval::<mlua::Value>("return GetSpellTexture(1)")
                .unwrap_err()
                .to_string()
                .contains("Invalid spell slot in GetSpellTexture"),
            "the book type is not optional"
        );
        // Inside the range but past the book: nil, not an error.
        assert!(s
            .eval::<bool>("return GetSpellTexture(1024, BOOKTYPE_SPELL) == nil")
            .unwrap());
        // Truncation toward zero: 1.9 is slot 1, and so is 0.99 (`trunc(-0.01)` is 0). A numeric
        // string is a number (`lua_isnumber`).
        for one in ["1.9", "0.99", "\"1\""] {
            assert_eq!(
                s.eval::<String>(&format!("return GetSpellName({one}, BOOKTYPE_SPELL)"))
                    .unwrap(),
                "Fireball",
                "{one}"
            );
        }
        let (name, _) = s
            .eval::<(String, String)>("return GetSpellName(1, \"PET\")")
            .unwrap();
        assert_eq!(
            name,
            pet_book().slots[0].name,
            "the pet list, case-insensitively"
        );
        let (name, _) = s
            .eval::<(String, String)>("return GetSpellName(1, 7)")
            .unwrap();
        assert_eq!(
            name, "Fireball",
            "a number is an accepted, player-book type"
        );
    }

    #[test]
    fn name_and_rank_read_through_the_book_id_seam() {
        let mut s = UiScript::new().unwrap();
        s.set_spellbook(book());

        // Book id 1 (tab 1 offset 0 + button 1) -> slot 0 -> Fireball.
        let (name, rank) = s
            .eval::<(String, String)>(r#"return GetSpellName(1, BOOKTYPE_SPELL)"#)
            .unwrap();
        assert_eq!((name.as_str(), rank.as_str()), ("Fireball", "Rank 1"));
        assert_eq!(
            s.eval::<String>(r#"return GetSpellTexture(1, BOOKTYPE_SPELL)"#)
                .unwrap(),
            "Interface\\Icons\\Spell_Fire_FlameBolt"
        );

        // Book id 3 (tab 2 offset 2 + button 1) -> slot 2 -> Frost Armor.
        let (name3, _rank3) = s
            .eval::<(String, String)>(r#"return GetSpellName(3, BOOKTYPE_SPELL)"#)
            .unwrap();
        assert_eq!(name3, "Frost Armor");

        // Past the book, and an absent pet book, answer nil.
        assert!(s
            .eval::<bool>(r#"return GetSpellName(99, BOOKTYPE_SPELL) == nil"#)
            .unwrap());
        assert!(s
            .eval::<bool>(r#"return GetSpellName(1, BOOKTYPE_PET) == nil"#)
            .unwrap());
    }

    #[test]
    fn pickup_spell_payload_and_cursor_update() {
        let mut s = UiScript::new().unwrap();
        s.set_spellbook(book());

        s.run(r#"PickupSpell(1, BOOKTYPE_SPELL)"#).unwrap();
        assert!(s.cursor_payload().is_some());
        assert!(
            matches!(
                s.cursor_payload(),
                Some(crate::script::CursorPayload::Spell(c))
                    if c.spell_id == 133
            ),
            "{:?}",
            s.cursor_payload()
        );

        // The pickup's events fired inside it; the listener below counts the next call's alone.
        s.tick(0.0);
        s.run(
            r#"
            cursorUpdates = 0
            local f = CreateFrame("Frame", "CursorListener")
            f:RegisterEvent("CURSOR_UPDATE")
            f:SetScript("OnEvent", function() cursorUpdates = cursorUpdates + 1 end)
            "#,
        )
        .unwrap();
        // Another spell held: the binding's clear is all (`0x4b3293`, `0x4b32aa`).
        s.run(r#"PickupSpell(3, BOOKTYPE_SPELL)"#).unwrap();
        s.tick(0.01);
        assert_eq!(s.eval::<i64>("return cursorUpdates").unwrap(), 1);
        assert!(s.cursor_payload().is_none(), "{:?}", s.cursor_payload());
    }

    #[test]
    fn pickup_spell_clears_a_held_payload_first() {
        let mut s = UiScript::new().unwrap();
        s.set_spellbook(book());
        crate::script::tick::heard::listen(
            &s,
            &["CURSOR_UPDATE", "ACTIONBAR_SHOWGRID", "ACTIONBAR_HIDEGRID"],
            Some("CursorHasSpell()"),
        );
        // Another payload: the binding's clear (`0x4b3293`) and the setter's (`0x494dab`) drop
        // it, then the spell goes on with its grid and no `CURSOR_UPDATE` after (`0x494dd1`).
        s.set_cursor_for_test(CursorPayload::Action(CursorAction {
            src_slot: 1,
            kind: 0,
            action: 111,
            texture: None,
            count: 0,
            consumable: false,
            state: None,
        }));
        assert!(pickup_spell(&s.lua, 1, "spell"));
        assert!(matches!(s.cursor_payload(), Some(CursorPayload::Spell(_))));
        assert_eq!(
            crate::script::tick::heard::take(&s),
            [
                "CURSOR_UPDATE nil",
                "CURSOR_UPDATE nil",
                "ACTIONBAR_SHOWGRID 1"
            ]
        );
        // The held spell again: put down, nothing picked up (`0x4b329a`).
        assert!(!pickup_spell(&s.lua, 1, "spell"));
        assert!(s.cursor_payload().is_none());
        assert_eq!(
            crate::script::tick::heard::take(&s),
            ["ACTIONBAR_HIDEGRID 1", "CURSOR_UPDATE nil"]
        );
        // Another spell held: the clear is all (`0x4b32aa`).
        assert!(pickup_spell(&s.lua, 1, "spell"));
        crate::script::tick::heard::take(&s);
        assert!(!pickup_spell(&s.lua, 2, "spell"));
        assert!(s.cursor_payload().is_none());
    }

    #[test]
    fn passive_refuses_the_cast_but_active_queues_it() {
        let mut s = UiScript::new().unwrap();
        s.keep_calls();
        s.set_spellbook(book());

        s.run(r#"CastSpell(1, BOOKTYPE_SPELL)"#).unwrap(); // Fireball: active
        assert_eq!(s.take_spell_casts(), vec![(133, false)]);

        s.run(r#"CastSpell(2, BOOKTYPE_SPELL)"#).unwrap(); // Fire Blast: passive, refused
        assert!(s.take_spell_casts().is_empty());

        assert!(s
            .eval::<bool>(r#"return IsSpellPassive(2, BOOKTYPE_SPELL)"#)
            .unwrap());
        assert!(!s
            .eval::<bool>(r#"return IsSpellPassive(1, BOOKTYPE_SPELL)"#)
            .unwrap());
    }

    /// `CastSpellByName`'s second argument goes through `GetBoolOrDefault(L, 2, 0)`
    /// (`0x4b4aea`-`0x4b4af1`), which is not Lua truthiness: `"0"`, `"false"` and `0.5` are false.
    #[test]
    fn cast_spell_by_name_reads_on_self_as_the_reference_coerces_it() {
        let mut s = UiScript::new().unwrap();
        s.keep_calls();
        s.set_spellbook(book());
        for (arg, on_self) in [
            ("", false),
            (", nil", false),
            (", false", false),
            (", 0", false),
            (", 0.5", false),
            (r#", "0""#, false),
            (r#", "false""#, false),
            (r#", "off""#, false),
            (", 1", true),
            (", true", true),
            (", 1, 0", true),
            (r#", "1""#, true),
            (r#", "yes""#, true),
            (r#", "on""#, true),
            (r#", "enabled""#, true),
        ] {
            s.run(&format!(r#"CastSpellByName("Fireball"{arg})"#))
                .unwrap();
            assert_eq!(
                s.take_spell_casts(),
                vec![(133, on_self)],
                "CastSpellByName(\"Fireball\"{arg})"
            );
        }
    }

    /// `CastSpell`'s third argument is `GetBoolOrDefault(L, 3, 0)` (`0x4b4333`-`0x4b433c`), on the
    /// pet book as well, and a passive is refused whatever it says.
    #[test]
    fn cast_spell_reads_on_self_from_its_third_argument() {
        let mut s = UiScript::new().unwrap();
        s.keep_calls();
        s.set_spellbook(book());
        s.set_pet_book(pet_book());
        for (arg, on_self) in [
            ("", false),
            (", 0.5", false),
            (r#", "false""#, false),
            (", 1", true),
            (", 1, 0", true),
            (r#", "yes""#, true),
            (r#", "on""#, true),
        ] {
            s.run(&format!("CastSpell(1, BOOKTYPE_SPELL{arg})"))
                .unwrap();
            assert_eq!(
                s.take_spell_casts(),
                vec![(133, on_self)],
                "CastSpell(1, BOOKTYPE_SPELL{arg})"
            );
            s.run(&format!("CastSpell(1, BOOKTYPE_PET{arg})")).unwrap();
            assert_eq!(
                s.take_pet_spell_casts(),
                vec![(2649, on_self)],
                "CastSpell(1, BOOKTYPE_PET{arg})"
            );
        }
        s.run("CastSpell(2, BOOKTYPE_SPELL, 1) CastSpell(3, BOOKTYPE_PET, 1)")
            .unwrap();
        assert!(s.take_spell_casts().is_empty(), "a passive is refused");
        assert!(s.take_pet_spell_casts().is_empty(), "a passive is refused");
    }

    /// With no pet book, as when the reference's count `[0xb71174]` is 0, every pet arm answers
    /// nothing.
    #[test]
    fn an_absent_pet_book_answers_empty_everywhere() {
        let mut s = UiScript::new().unwrap();
        s.set_spellbook(book());

        assert!(s
            .eval::<bool>(r#"return GetSpellName(1, BOOKTYPE_PET) == nil"#)
            .unwrap());
        assert!(s
            .eval::<bool>(r#"return GetSpellTexture(1, BOOKTYPE_PET) == nil"#)
            .unwrap());
        assert!(!s
            .eval::<bool>(r#"return IsSpellPassive(1, BOOKTYPE_PET)"#)
            .unwrap());
        assert!(s
            .eval::<bool>(r#"local n, t = HasPetSpells() return n == nil and t == nil"#)
            .unwrap());

        s.run(r#"CastSpell(1, BOOKTYPE_PET)"#).unwrap();
        assert!(s.take_spell_casts().is_empty(), "pet cast is a no-op");
        assert!(s.take_pet_spell_casts().is_empty());

        assert!(!pickup_spell(&s.lua, 1, "pet"));
        assert!(s.cursor_payload().is_none(), "pet pickup is a no-op");
    }

    /// A hunter's pet book: Growl (autocastable, on, cooling down), Claw (autocastable, off) and
    /// Avoidance (a passive, no autocast, `ACT_PASSIVE` 0x01).
    fn pet_book() -> PetBookState {
        PetBookState {
            token: Some("PET".into()),
            slots: vec![
                SpellSlotView {
                    spell_id: 2649,
                    name: "Growl".into(),
                    rank: Some("Rank 1".into()),
                    texture: Some("Interface\\Icons\\Ability_Physical_Taunt".into()),
                    cooldown: Some((9400, 5000, true)),
                    autocast: Some((true, true)),
                    packed: 0xC100_0000 | 2649,
                    ..Default::default()
                },
                SpellSlotView {
                    spell_id: 16827,
                    name: "Claw".into(),
                    rank: Some("Rank 1".into()),
                    texture: Some("Interface\\Icons\\Ability_Druid_Rake".into()),
                    autocast: Some((true, false)),
                    packed: 0x8100_0000 | 16827,
                    ..Default::default()
                },
                SpellSlotView {
                    spell_id: 3025,
                    name: "Avoidance".into(),
                    texture: Some("Interface\\Icons\\Spell_Nature_SpiritArmor".into()),
                    passive: true,
                    autocast: Some((false, false)),
                    packed: 0x0100_0000 | 3025,
                    ..Default::default()
                },
            ],
        }
    }

    #[test]
    fn has_pet_spells_answers_a_count_and_a_class_token() {
        let mut s = UiScript::new().unwrap();
        s.set_pet_book(pet_book());
        assert!(s
            .eval::<bool>(r#"local n, t = HasPetSpells() return n == 3 and t == "PET""#)
            .unwrap());

        // A warlock's token, which FrameXML reads as `PET_TYPE_DEMON`.
        let mut demon = pet_book();
        demon.token = Some("DEMON".into());
        s.set_pet_book(demon);
        assert_eq!(
            s.eval::<String>("local _, t = HasPetSpells() return t")
                .unwrap(),
            "DEMON"
        );

        // No token resolved (no `ChrClasses.dbc`) still answers a string.
        let mut untokened = pet_book();
        untokened.token = None;
        s.set_pet_book(untokened);
        assert_eq!(
            s.eval::<String>("local _, t = HasPetSpells() return t")
                .unwrap(),
            "PET"
        );
    }

    #[test]
    fn one_id_reads_two_different_books() {
        let mut s = UiScript::new().unwrap();
        s.set_spellbook(book());
        s.set_pet_book(pet_book());

        assert_eq!(
            s.eval::<String>(r#"return GetSpellName(1, BOOKTYPE_SPELL)"#)
                .unwrap(),
            "Fireball"
        );
        assert_eq!(
            s.eval::<String>(r#"return GetSpellName(1, BOOKTYPE_PET)"#)
                .unwrap(),
            "Growl"
        );
        // `"pet"` alone, without case (`0x4b3f27`); any other string, a typo too, is the player's.
        assert_eq!(
            s.eval::<String>(r#"return GetSpellName(1, "PeT")"#)
                .unwrap(),
            "Growl"
        );
        assert_eq!(
            s.eval::<String>(r#"return GetSpellName(1, "spel")"#)
                .unwrap(),
            "Fireball"
        );
        // Past the pet book's end: nil.
        assert!(s
            .eval::<bool>(r#"return GetSpellName(4, BOOKTYPE_PET) == nil"#)
            .unwrap());
    }

    #[test]
    fn autocast_is_a_pet_only_pair() {
        let mut s = UiScript::new().unwrap();
        s.set_spellbook(book());
        s.set_pet_book(pet_book());

        assert!(s
            .eval::<bool>(
                r#"local a, e = GetSpellAutocast(1, BOOKTYPE_PET) return a == 1 and e == 1"#
            )
            .unwrap());
        assert!(s
            .eval::<bool>(
                r#"local a, e = GetSpellAutocast(2, BOOKTYPE_PET) return a == 1 and e == nil"#
            )
            .unwrap());
        assert!(
            s.eval::<bool>(
                r#"local a, e = GetSpellAutocast(3, BOOKTYPE_PET) return a == nil and e == nil"#
            )
            .unwrap(),
            "a passive is not autocastable"
        );
        assert!(
            s.eval::<bool>(
                r#"local a, e = GetSpellAutocast(1, BOOKTYPE_SPELL) return a == nil and e == nil"#
            )
            .unwrap(),
            "the PLAYER book never answers a pair"
        );
        assert!(
            s.eval::<bool>(
                r#"local a, e = GetSpellAutocast(9, BOOKTYPE_PET) return a == nil and e == nil"#
            )
            .unwrap(),
            "still two returns out of range"
        );
    }

    /// `0x4bccb0` flips the book word and every bar slot holding the action, then signals
    /// `PET_BAR_UPDATE` before the verb returns; an unusable pet (`0x4bccce`) does nothing.
    #[test]
    fn a_book_autocast_toggle_repaints_book_and_bar_in_place() {
        let mut s = UiScript::new().unwrap();
        s.keep_calls();
        s.set_pet_book(pet_book());
        let growl = crate::script::PetActionView {
            name: Some("Growl".into()),
            autocast_allowed: true,
            autocast_enabled: true,
            packed: 0xC100_0000 | 2649,
            ..Default::default()
        };
        s.set_pet_actions(true, false, true, vec![growl.clone()]);
        s.run(
            "function PROBE() \
               local _, e = GetSpellAutocast(1, BOOKTYPE_PET) \
               local _, _, _, _, _, _, b = GetPetActionInfo(1) \
               return tostring(e) .. ',' .. tostring(b) \
             end",
        )
        .unwrap();
        crate::script::tick::heard::listen(&s, &["PET_BAR_UPDATE"], Some("PROBE()"));
        s.run("ToggleSpellAutocast(1, BOOKTYPE_PET)").unwrap();
        assert!(crate::script::tick::heard::take(&s).is_empty());
        assert!(
            s.take_pet_spell_autocasts().is_empty(),
            "unusable: nothing sent"
        );

        s.set_pet_actions(true, true, true, vec![growl]);
        s.run("ToggleSpellAutocast(1, BOOKTYPE_PET)").unwrap();
        assert_eq!(
            crate::script::tick::heard::take(&s),
            ["PET_BAR_UPDATE nil,nil"],
            "the book and the bar both read autocast off before the verb returns"
        );
        assert_eq!(s.take_pet_spell_autocasts(), vec![2649]);
    }

    #[test]
    fn only_an_autocastable_pet_slot_queues_a_toggle() {
        let mut s = UiScript::new().unwrap();
        s.keep_calls();
        s.set_spellbook(book());
        s.set_pet_book(pet_book());
        s.set_pet_actions(true, true, true, Vec::new());

        s.run(
            r#"ToggleSpellAutocast(1, BOOKTYPE_PET)
               ToggleSpellAutocast(3, BOOKTYPE_PET)
               ToggleSpellAutocast(9, BOOKTYPE_PET)
               ToggleSpellAutocast(1, BOOKTYPE_SPELL)"#,
        )
        .unwrap();
        assert_eq!(s.take_pet_spell_autocasts(), vec![2649]);
        assert!(s.take_pet_spell_autocasts().is_empty(), "drain empties");
        assert!(s.take_spell_casts().is_empty());
    }

    #[test]
    fn a_pet_cast_queues_apart_from_a_player_cast() {
        let mut s = UiScript::new().unwrap();
        s.keep_calls();
        s.set_spellbook(book());
        s.set_pet_book(pet_book());

        s.run(
            r#"CastSpell(1, BOOKTYPE_PET)
               CastSpell(3, BOOKTYPE_PET)
               CastSpell(1, BOOKTYPE_SPELL)"#,
        )
        .unwrap();
        assert_eq!(
            s.take_pet_spell_casts(),
            vec![(2649, false)],
            "the passive refused"
        );
        assert_eq!(s.take_spell_casts(), vec![(133, false)]);
        assert!(s.take_pet_spell_casts().is_empty(), "drain empties");
    }

    #[test]
    fn a_pet_book_pickup_carries_the_packed_word() {
        let mut s = UiScript::new().unwrap();
        s.set_spellbook(book());
        s.set_pet_book(pet_book());

        assert!(pickup_spell(&s.lua, 1, "pet"));
        let Some(CursorPayload::PetAction(p)) = s.cursor_payload() else {
            panic!(
                "expected a pet action payload, got {:?}",
                s.cursor_payload()
            );
        };
        assert_eq!(p.packed, 0xC100_0000 | 2649);
        assert_eq!(p.src_slot, 0, "it came out of the book, not off the bar");

        // The player book still produces a spell payload.
        s.run("ClearCursor()").unwrap();
        assert!(pickup_spell(&s.lua, 1, "spell"));
        assert!(matches!(s.cursor_payload(), Some(CursorPayload::Spell(_))));
    }

    /// The reference reads a pet book cooldown through `0x6e2ea0` (`edx = isPet`), as
    /// `GetPetActionCooldown` does, so the book and the bar agree.
    #[test]
    fn the_pet_books_cooldown_is_the_pets_own() {
        let mut s = UiScript::new().unwrap();
        s.tick(10.0); // GetTime == 10
        s.set_spellbook(book());
        s.set_pet_book(pet_book());

        let (start, duration, enable) = s
            .eval::<(f64, f64, i32)>(r#"return GetSpellCooldown(1, BOOKTYPE_PET)"#)
            .unwrap();
        assert!((start - 9.4).abs() < 1e-9, "start {start}");
        assert!((duration - 5.0).abs() < 1e-9);
        assert_eq!(enable, 1);
        // The player book's slot 1 has none.
        assert_eq!(
            s.eval::<(f64, f64, i32)>(r#"return GetSpellCooldown(1, BOOKTYPE_SPELL)"#)
                .unwrap(),
            (0.0, 0.0, 1)
        );

        s.tick(5.0); // now == 15 > 9.4 + 5.0
        assert_eq!(
            s.eval::<(f64, f64, i32)>(r#"return GetSpellCooldown(1, BOOKTYPE_PET)"#)
                .unwrap(),
            (0.0, 0.0, 1)
        );
    }

    #[test]
    fn a_rankless_spell_answers_an_empty_rank_and_still_two_values() {
        let mut s = UiScript::new().unwrap();
        s.set_spellbook(SpellBookState {
            tabs: Vec::new(),
            slots: vec![
                SpellSlotView {
                    spell_id: 6603,
                    name: "Attack".into(),
                    rank: None,
                    ..Default::default()
                },
                SpellSlotView {
                    spell_id: 78,
                    name: "Heroic Strike".into(),
                    rank: Some("Rank 1".into()),
                    ..Default::default()
                },
            ],
        });

        assert_eq!(s.arity(r#"GetSpellName(1, "spell")"#).unwrap(), 2);
        let (name, rank) = s
            .eval::<(String, String)>(r#"return GetSpellName(1, "spell")"#)
            .unwrap();
        assert_eq!((name.as_str(), rank.as_str()), ("Attack", ""));
        assert!(
            s.eval::<bool>(r#"local _, r = GetSpellName(1, "spell") return r ~= nil"#)
                .unwrap(),
            "the rankless rank must be a STRING, not nil"
        );
        // Two addon idioms that a nil rank breaks: a table key and a `string.find` argument.
        s.run(r#"local _, r = GetSpellName(1, "spell") local t = {} t[r] = 1"#)
            .expect("a rankless rank must be a legal table key");
        s.run(r#"local _, r = GetSpellName(1, "spell") string.find(r, "(%d+)")"#)
            .expect("a rankless rank must be a legal string.find argument");
        // A ranked spell is unchanged.
        assert_eq!(
            s.eval::<(String, String)>(r#"return GetSpellName(2, "spell")"#)
                .unwrap(),
            ("Heroic Strike".to_string(), "Rank 1".to_string())
        );

        // An empty slot inside the range is two nils.
        assert_eq!(s.arity(r#"GetSpellName(9, "spell")"#).unwrap(), 2);
        assert!(s
            .eval::<bool>(r#"local a, b = GetSpellName(9, "spell") return a == nil and b == nil"#)
            .unwrap());

        // Id 1025 is index 1024, past the `[0, 0x400)` gate: it raises.
        let err = s
            .run(r#"GetSpellName(1025, "spell")"#)
            .expect_err("an out-of-range slot must raise");
        assert!(
            format!("{err}").contains("Invalid spell slot in GetSpellName"),
            "got {err}"
        );
        // Id 1023 is inside it and answers.
        assert_eq!(s.arity(r#"GetSpellName(1023, "spell")"#).unwrap(), 2);
    }

    /// The assertion is that a handler ran, not that a frame repainted: the repaint is FrameXML's.
    #[test]
    fn update_spells_fires_spells_changed_and_touches_nothing() {
        let s = UiScript::new().unwrap();
        s.run(
            r#"
            fired = 0
            local f = CreateFrame("Frame", "SpellsWatcher")
            f:RegisterEvent("SPELLS_CHANGED")
            f:SetScript("OnEvent", function() fired = fired + 1 end)
            "#,
        )
        .unwrap();
        assert_eq!(s.eval::<i64>("return fired").unwrap(), 0);
        s.run("UpdateSpells()").unwrap();
        assert_eq!(
            s.eval::<i64>("return fired").unwrap(),
            1,
            "UpdateSpells must fire SPELLS_CHANGED synchronously, as SignalEvent does"
        );
        // Zero returns, `reference/bindings.tsv`'s `arity = 0 (exact)`.
        assert_eq!(s.arity("UpdateSpells()").unwrap(), 0);
        assert!(s.errors().is_empty(), "errors: {:?}", s.errors());
    }

    /// On an empty book, where a "has any spells" reading would answer 0.
    #[test]
    fn player_has_spells_is_one_even_with_an_empty_book() {
        let s = UiScript::new().unwrap();
        assert_eq!(s.eval::<i64>("return GetNumSpellTabs()").unwrap(), 0);
        assert_eq!(s.eval::<i64>("return PlayerHasSpells()").unwrap(), 1);
        assert_eq!(s.arity("PlayerHasSpells()").unwrap(), 1);
    }

    /// The count is the assertion: `(GetSpellTabInfo(0)) == nil` holds for a single nil too.
    #[test]
    fn out_of_range_answers_four_values() {
        let s = UiScript::new().unwrap();
        for idx in ["0", "1", "99", "-1", "0.5"] {
            assert_eq!(
                s.arity(&format!("GetSpellTabInfo({idx})")).unwrap(),
                4,
                "GetSpellTabInfo({idx}) must answer four values"
            );
            assert_eq!(
                s.eval::<i64>(&format!(
                    "local _,_,o,n = GetSpellTabInfo({idx}) return o + n"
                ))
                .unwrap(),
                0,
                "GetSpellTabInfo({idx}) slots 3+4 must be NUMBERS summing to 0"
            );
            assert!(s
                .eval::<bool>(&format!("return (GetSpellTabInfo({idx})) == nil"))
                .unwrap());
        }
    }

    #[test]
    fn wrath_spellbook_empty_tabs_supply_both_intervals() {
        let s = UiScript::with_target(crate::script::UiTarget::Wrath335).unwrap();
        for index in [0, 1, 99, -1] {
            assert_eq!(s.arity(&format!("GetSpellTabInfo({index})")).unwrap(), 6);
            assert_eq!(
                s.eval::<i64>(&format!(
                    "local _,_,a,b,c,d=GetSpellTabInfo({index}) return a+b+c+d"
                ))
                .unwrap(),
                0
            );
        }
    }

    #[test]
    fn wrath_passive_spell_reads_real_player_and_pet_flags() {
        let mut s = UiScript::with_target(crate::script::UiTarget::Wrath335).unwrap();
        s.set_spellbook(book());
        assert!(s
            .eval::<bool>("return IsPassiveSpell(1,'spell') == nil")
            .unwrap());
        assert_eq!(
            s.eval::<i64>("return IsPassiveSpell(2,'spell')").unwrap(),
            1
        );
        assert_eq!(
            s.eval::<i64>("return IsPassiveSpell('Fire Blast')")
                .unwrap(),
            1
        );
        assert_eq!(
            s.eval::<i64>("return IsPassiveSpell('Fire Blast','Rank 1')")
                .unwrap(),
            1
        );
        assert_eq!(s.arity("IsPassiveSpell('Missing')").unwrap(), 0);
        s.set_pet_book(PetBookState {
            slots: vec![SpellSlotView {
                name: "Pet passive".into(),
                passive: true,
                ..Default::default()
            }],
            ..Default::default()
        });
        assert_eq!(s.eval::<i64>("return IsPassiveSpell(1,'pet')").unwrap(), 1);
        assert!(s
            .eval::<bool>("return IsPassiveSpell(99,'pet') == nil")
            .unwrap());
        let vanilla = UiScript::new().unwrap();
        assert!(vanilla
            .eval::<bool>("return IsPassiveSpell == nil and type(IsSpellPassive)=='function'")
            .unwrap());
    }

    #[test]
    fn wrath_spellbook_highest_rank_view_maps_to_known_slots() {
        let mut s = UiScript::with_target(crate::script::UiTarget::Wrath335).unwrap();
        let slot = |name: &str, rank: Option<&str>, id| SpellSlotView {
            name: name.into(),
            rank: rank.map(str::to_owned),
            spell_id: id,
            ..Default::default()
        };
        s.set_spellbook(SpellBookState {
            tabs: vec![
                SpellTabView {
                    name: "Fire".into(),
                    offset: 0,
                    num_spells: 4,
                    ..Default::default()
                },
                SpellTabView {
                    name: "Frost".into(),
                    offset: 4,
                    num_spells: 2,
                    ..Default::default()
                },
            ],
            slots: vec![
                slot("Fireball", Some("Rank 1"), 133),
                slot("Fireball", Some("Rank 2"), 143),
                slot("Utility", None, 1),
                slot("Utility", None, 2),
                slot("Frostbolt", Some("Rank 1"), 116),
                slot("Frostbolt", Some("Rank 2"), 205),
            ],
        });
        assert_eq!(
            s.eval::<(i64, i64, i64, i64)>("local _,_,a,b,c,d=GetSpellTabInfo(1) return a,b,c,d")
                .unwrap(),
            (0, 4, 0, 3)
        );
        assert_eq!(
            s.eval::<(i64, i64, i64, i64)>("local _,_,a,b,c,d=GetSpellTabInfo(2) return a,b,c,d")
                .unwrap(),
            (4, 2, 3, 1)
        );
        for (displayed, known) in [(0, 0), (1, 2), (2, 3), (3, 4), (4, 6), (5, 0)] {
            assert_eq!(
                s.eval::<i64>(&format!(
                    "return GetKnownSlotFromHighestRankSlot({displayed})"
                ))
                .unwrap(),
                known
            );
        }
        assert_eq!(
            s.eval::<String>("return (GetSpellName(GetKnownSlotFromHighestRankSlot(4), 'spell'))")
                .unwrap(),
            "Frostbolt"
        );
        assert_eq!(s.eval::<String>(
            "local _,rank=GetSpellName(GetKnownSlotFromHighestRankSlot(1), 'spell') return rank"
        ).unwrap(), "Rank 2");
    }

    #[test]
    fn wrath_spellbook_general_name_is_localized_at_call_time() {
        let mut s = UiScript::with_target(crate::script::UiTarget::Wrath335).unwrap();
        s.run("GENERAL='Donor'; GENERAL_SPELLS='General spells'")
            .unwrap();
        s.set_spellbook(SpellBookState {
            tabs: vec![SpellTabView::default()],
            ..Default::default()
        });
        assert_eq!(
            s.eval::<String>("return (GetSpellTabInfo(1))").unwrap(),
            "General spells"
        );
        s.run("GENERAL_SPELLS='Localized'").unwrap();
        assert_eq!(
            s.eval::<String>("return (GetSpellTabInfo(1))").unwrap(),
            "Localized"
        );
        let vanilla = UiScript::new().unwrap();
        assert!(vanilla
            .eval::<bool>("return GetKnownSlotFromHighestRankSlot == nil")
            .unwrap());
        assert!(vanilla
            .eval::<bool>("return IsSelectedSpell == nil")
            .unwrap());
        s.set_spellbook(book());
        assert!(s
            .eval::<bool>("return IsSelectedSpell(1,'spell') == nil")
            .unwrap());
        let mut selected = book();
        selected.slots[0].current = true;
        s.set_spellbook(selected);
        assert_eq!(
            s.eval::<i64>("return IsSelectedSpell(1,'spell')").unwrap(),
            1
        );
    }

    #[test]
    fn tab_index_raises_when_absent_and_coerces_a_numeric_string() {
        let mut s = UiScript::new().unwrap();
        for bad in [
            "GetSpellTabInfo()",
            "GetSpellTabInfo(nil)",
            "GetSpellTabInfo({})",
            "GetSpellTabInfo('abc')",
        ] {
            let err = s.run(bad).expect_err(bad);
            assert!(
                format!("{err}").contains("Usage: GetSpellTabInfo(index)"),
                "{bad}: got {err}"
            );
        }
        s.set_spellbook(book());
        // "1" coerces as 1 does.
        assert_eq!(
            s.eval::<String>("return (GetSpellTabInfo('1'))").unwrap(),
            s.eval::<String>("return (GetSpellTabInfo(1))").unwrap()
        );
    }

    /// The book's casts and the two stops each apply inside their call with a host lent: the cast
    /// reaches `ArmCastTargets 0x6e5250` before `CastSpell` (`0x4b42f0`) or `CastSpellByName`
    /// (`0x4b4ab0`) returns.
    #[test]
    fn casts_and_stops_apply_in_the_call_with_a_host_lent() {
        use crate::script::ScriptCall;
        let mut s = UiScript::new().unwrap();
        s.set_spellbook(book());
        s.set_pet_book(PetBookState {
            token: Some("PET".into()),
            slots: vec![SpellSlotView {
                spell_id: 2649,
                name: "Growl".into(),
                ..Default::default()
            }],
        });
        let cast = |spell_id| ScriptCall::CastSpell {
            spell_id,
            on_self: false,
            may_cast: true,
        };
        assert_eq!(
            crate::script::host::test_support::applied_in_call(
                &mut s,
                "CastSpell(1, BOOKTYPE_SPELL)"
            ),
            vec![cast(133)]
        );
        assert_eq!(
            crate::script::host::test_support::applied_in_call(
                &mut s,
                r#"CastSpellByName("Frost Armor")"#
            ),
            vec![cast(168)]
        );
        assert_eq!(
            crate::script::host::test_support::applied_in_call(
                &mut s,
                "CastSpell(1, BOOKTYPE_PET)"
            ),
            vec![ScriptCall::CastPetSpell {
                spell_id: 2649,
                on_self: false
            }]
        );
        s.set_cast_view(crate::script::CastView {
            slot: Some(168),
            ..Default::default()
        });
        assert_eq!(
            crate::script::host::test_support::applied_in_call(&mut s, "SpellStopCasting()"),
            vec![ScriptCall::SpellStopCasting]
        );
        s.set_spell_targeting(true);
        assert_eq!(
            crate::script::host::test_support::applied_in_call(&mut s, "SpellStopTargeting()"),
            vec![ScriptCall::SpellStopTargeting]
        );
    }

    /// A host that classifies ids as the catalog would, for the two 3.3.5a natives.
    struct ClassifyHost {
        helpful: Vec<u32>,
        harmful: Vec<u32>,
    }

    impl CallHost for ClassifyHost {
        fn apply(&mut self, _script: &mut UiScript, _call: ScriptCall) -> Option<CallTail> {
            None
        }

        fn spell_classification(&mut self, id: u32) -> Option<u8> {
            if self.helpful.contains(&id) {
                Some(1)
            } else if self.harmful.contains(&id) {
                Some(2)
            } else {
                Some(0)
            }
        }
    }

    fn classified_slot(spell_id: u32, name: &str) -> SpellSlotView {
        SpellSlotView {
            spell_id,
            name: name.into(),
            ..Default::default()
        }
    }

    /// `IsHelpfulSpell(slot, bookType)` (`SpellBookFrame_Scripts.cpp:448`): the book slot's
    /// spell id through the catalog classifier, with the reference's name form and empty-slot nil.
    #[test]
    fn is_helpful_spell_reads_the_book_slot_and_the_spell_owner() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_spell_list(vec![
            classified_slot(133, "Fireball"),
            classified_slot(78, "Heroic Strike"),
        ]);
        let mut host = ClassifyHost {
            helpful: vec![133],
            harmful: vec![78],
        };
        s.hosted(&mut host, |s| {
            assert_eq!(
                s.eval::<Option<i64>>("return IsHelpfulSpell(1, BOOKTYPE_SPELL)")
                    .unwrap(),
                Some(1)
            );
            assert!(
                s.eval::<bool>("return IsHelpfulSpell(2, BOOKTYPE_SPELL) == nil")
                    .unwrap(),
                "a harmful spell is not helpful"
            );
            assert!(
                s.eval::<bool>("return IsHelpfulSpell(3, BOOKTYPE_SPELL) == nil")
                    .unwrap(),
                "an empty book slot answers nil"
            );
            assert_eq!(
                s.eval::<Option<i64>>(r#"return IsHelpfulSpell("Fireball")"#)
                    .unwrap(),
                Some(1),
                "the name form resolves through the book"
            );
            assert!(
                s.eval::<bool>(r#"return IsHelpfulSpell("Nope") == nil"#)
                    .unwrap(),
                "an unresolved name answers zero values, read as nil"
            );
            let err = s
                .run("IsHelpfulSpell({}, BOOKTYPE_SPELL)")
                .unwrap_err()
                .to_string();
            assert!(
                err.contains("Invalid spell slot in IsHelpfulSpell"),
                "{err}"
            );
        });
    }

    /// `IsHarmfulSpell(slot, bookType)` (`SpellBookFrame_Scripts.cpp:469`): the harmful half of
    /// the same classifier.
    #[test]
    fn is_harmful_spell_reads_the_book_slot_and_the_spell_owner() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_spell_list(vec![
            classified_slot(133, "Fireball"),
            classified_slot(78, "Heroic Strike"),
        ]);
        let mut host = ClassifyHost {
            helpful: vec![133],
            harmful: vec![78],
        };
        s.hosted(&mut host, |s| {
            assert_eq!(
                s.eval::<Option<i64>>("return IsHarmfulSpell(2, BOOKTYPE_SPELL)")
                    .unwrap(),
                Some(1)
            );
            assert!(
                s.eval::<bool>("return IsHarmfulSpell(1, BOOKTYPE_SPELL) == nil")
                    .unwrap(),
                "a helpful spell is not harmful"
            );
            assert_eq!(
                s.eval::<Option<i64>>(r#"return IsHarmfulSpell("Heroic Strike")"#)
                    .unwrap(),
                Some(1),
                "the name form resolves through the book"
            );
            assert!(
                s.eval::<bool>("return IsHarmfulSpell(3, BOOKTYPE_SPELL) == nil")
                    .unwrap(),
                "an empty book slot answers nil"
            );
        });
    }
}
