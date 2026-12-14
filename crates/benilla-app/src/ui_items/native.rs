use bevy::input::mouse::MouseWheel;
use bevy::prelude::*;
use bevy::window::PrimaryWindow;

use benilla_ui::order::{Strata, ZKey};
use benilla_ui::script::{ContainerSlot, ContainerState, WrathCurrencyState};

use crate::items::Items;
use crate::local_state;
use crate::net::{ObjectStore, SelfPlayer};
use crate::query_cache::Ask;
use crate::ui_pass::{UiQuad, UiQuadAppend, UiQuads};
use crate::ui_script::{CursorPayloadHeld, PlayerUiPressConsumed, UiKeyboardCapture};

const SLOT: f32 = 40.0;
const GAP: f32 = 5.0;
const PADDING: f32 = 14.0;
const DEFAULT_COLS: usize = 8;
const MIN_COLS: usize = 4;
const MAX_COLS: usize = 12;
const DEFAULT_ROWS: usize = 4;
const MIN_ROWS: usize = 2;
const MAX_ROWS: usize = 10;
const TITLE_HEIGHT: f32 = 32.0;
const BAG_ORDER: [i64; 5] = [0, 1, 2, 3, 4];
const DIGIT_WIDTH: f32 = 4.0;
const DIGIT_HEIGHT: f32 = 7.0;
const DIGIT_GAP: f32 = 1.0;
const DIGIT_SEGMENT: f32 = 1.0;
const COPPER_ICON: &str = "Interface\\MoneyFrame\\UI-CopperIcon";
const SILVER_ICON: &str = "Interface\\MoneyFrame\\UI-SilverIcon";
const GOLD_ICON: &str = "Interface\\MoneyFrame\\UI-GoldIcon";
const PANEL_COUNT: usize = 3;
const DEFAULT_ALPHA: f32 = 0.97;
const MIN_ALPHA: f32 = 0.25;
const MAX_ALPHA: f32 = 1.0;
const PANEL_GAP: f32 = 18.0;
const BAG_BUTTON: f32 = 14.0;
const BAG_BUTTON_GAP: f32 = 4.0;
const SORT_BUTTON_GAP: f32 = 3.0;
const SORT_BUTTONS: usize = 5;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum SortMode {
    Slot,
    Price,
    Name,
    Weight,
    Category,
}

impl SortMode {
    fn parse(value: &str) -> Self {
        match value {
            "price" => Self::Price,
            "name" => Self::Name,
            "weight" => Self::Weight,
            "category" => Self::Category,
            _ => Self::Slot,
        }
    }

    fn as_str(self) -> &'static str {
        match self {
            Self::Slot => "slot",
            Self::Price => "price",
            Self::Name => "name",
            Self::Weight => "weight",
            Self::Category => "category",
        }
    }
}

#[derive(Clone, Copy, Debug)]
struct BagPanel {
    open: bool,
    position: Option<Vec2>,
    alpha: f32,
    dragging: bool,
    drag_offset: Vec2,
}

impl Default for BagPanel {
    fn default() -> Self {
        Self {
            open: true,
            position: None,
            alpha: DEFAULT_ALPHA,
            dragging: false,
            drag_offset: Vec2::ZERO,
        }
    }
}

#[derive(Resource)]
pub(crate) struct NativeBagWindow {
    open: bool,
    columns: usize,
    rows: usize,
    split: usize,
    sort: SortMode,
    panels: [BagPanel; PANEL_COUNT],
    money: u64,
    currency: WrathCurrencyState,
    hovered: Option<HoveredBagSlot>,
    /// The Shift/Ctrl/Alt mask the hovered slot's tooltip was last built under.
    hover_modifiers: u8,
    loaded: bool,
    dirty: bool,
}

impl NativeBagWindow {
    pub(crate) fn covers_pointer(&self, viewport: Vec2, cursor: Vec2, count: usize) -> bool {
        if !self.open {
            return false;
        }
        let part_count = count.div_ceil(self.split.max(1));
        self.panels.iter().enumerate().any(|(index, panel)| {
            if index >= self.split || !panel.open {
                return false;
            }
            let size = window_size(part_count, self.columns, self.rows);
            let origin = panel_origin(viewport, size, panel, index, self.split);
            cursor.x >= origin.x
                && cursor.x < origin.x + size.x
                && cursor.y >= origin.y
                && cursor.y < origin.y + size.y
        })
    }
}

impl Default for NativeBagWindow {
    fn default() -> Self {
        Self {
            open: false,
            columns: DEFAULT_COLS,
            rows: DEFAULT_ROWS,
            split: 1,
            sort: SortMode::Slot,
            panels: [BagPanel::default(); PANEL_COUNT],
            money: 0,
            currency: WrathCurrencyState::default(),
            hovered: None,
            hover_modifiers: 0,
            loaded: false,
            dirty: false,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct BagSlot {
    bag: i64,
    slot: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct HoveredBagSlot {
    bag: i64,
    slot: u32,
}

pub(crate) fn combined_slot_count(bags: &std::collections::HashMap<i64, ContainerState>) -> usize {
    slots(bags).len()
}

#[derive(Clone, Debug)]
struct SortData {
    name: String,
    sell_price: u32,
    item_level: u32,
    class: u32,
    subclass: u32,
}

fn sorted_slots<F>(
    bags: &std::collections::HashMap<i64, ContainerState>,
    sort: SortMode,
    template: F,
) -> Vec<BagSlot>
where
    F: Fn(&ContainerSlot) -> Option<SortData>,
{
    let mut result = slots(bags);
    // The Charms tab keeps its own order whatever the sort: the active slots first, then storage.
    if open_tab() == Some(Tab::Charms) {
        return result;
    }
    result.sort_by(|a, b| {
        let slot = |cell: &BagSlot| {
            bags.get(&cell.bag)
                .and_then(|bag| bag.slots.get(&cell.slot))
        };
        let ai = slot(a).and_then(&template);
        let bi = slot(b).and_then(&template);
        let empty = ai.is_none().cmp(&bi.is_none());
        if empty != std::cmp::Ordering::Equal {
            return empty;
        }
        let primary = match sort {
            SortMode::Slot => std::cmp::Ordering::Equal,
            SortMode::Price => bi
                .as_ref()
                .map_or(0, |v| v.sell_price)
                .cmp(&ai.as_ref().map_or(0, |v| v.sell_price)),
            SortMode::Name => ai
                .as_ref()
                .map_or("", |v| v.name.as_str())
                .cmp(bi.as_ref().map_or("", |v| v.name.as_str())),
            SortMode::Weight => bi
                .as_ref()
                .map_or(0_u64, |v| {
                    u64::from(slot(b).map_or(0, |s| s.count)) * u64::from(v.item_level)
                })
                .cmp(&ai.as_ref().map_or(0_u64, |v| {
                    u64::from(slot(a).map_or(0, |s| s.count)) * u64::from(v.item_level)
                })),
            SortMode::Category => (
                ai.as_ref().map_or(u32::MAX, |v| v.class),
                ai.as_ref().map_or(u32::MAX, |v| v.subclass),
            )
                .cmp(&(
                    bi.as_ref().map_or(u32::MAX, |v| v.class),
                    bi.as_ref().map_or(u32::MAX, |v| v.subclass),
                )),
        };
        primary.then_with(|| (a.bag, a.slot).cmp(&(b.bag, b.slot)))
    });
    result
}

fn template_data(items: &Items, slot: &ContainerSlot) -> Option<SortData> {
    items
        .template(slot.item_id, slot.guid, Ask::Read)
        .map(|item| SortData {
            name: item.name.to_ascii_lowercase(),
            sell_price: item.sell_price,
            item_level: item.item_level,
            class: item.class,
            subclass: item.subclass,
        })
}

fn slots(bags: &std::collections::HashMap<i64, ContainerState>) -> Vec<BagSlot> {
    BAG_ORDER
        .iter()
        .filter_map(|bag| bags.get(bag).map(|state| (*bag, state.num_slots)))
        .flat_map(|(bag, count)| (1..=count).map(move |slot| BagSlot { bag, slot }))
        .collect()
}

// The Junk Bag view (owner request, 2026-12-07; task note
// `.scratch/project-b/handoffs/2026-12-07-junk-bag.md`). A button in each panel's title bar, after
// the sort buttons, switches the window between the regular bags and the Junk Bag, a server-side
// store of grey items (`integrations/ale/rustwrath_junk_bag.lua`). The UI layer's `JunkBag.xml`
// holds what the server listed and does every action; this window draws its list in the same
// grid, sorted the same way, and hands it the slot clicks. Kept in the live store, not in
// `NativeBagWindow`, so a running client takes it as a patch.
//
// The Charms tab (owner request, 2026-12-11; `docs/superpowers/specs/2026-12-10-charms-design.md`)
// is a second such view, of the charms that count (`integrations/ale/rustwrath_charms.lua`), with
// its own button after the Junk button. The UI layer's `CharmTab.xml` offers the same functions
// as `JunkBag.xml`, under `RustWrathCharmTab_`. Its first cells are the active slots, where charms
// count, drawn on a green ground and never sorted; storage follows.
//
// The Catalyst Bag (owner request, 2026-12-11) is a third, of the alchemy catalysts the server
// keeps out of the bags (`integrations/ale/rustwrath_catalyst_bag.lua`), with its button after the
// Charms button; its UI layer is `CatalystBag.xml`, under `RustWrathCatalystBag_`.
const JUNK_VIEW: &str = "bags.junk_view";
const CHARM_VIEW: &str = "bags.charm_view";
const CATALYST_VIEW: &str = "bags.catalyst_view";
/// What the open tab's UI layer last listed (the Junk Bag's or the Charms tab's).
const TAB_LIST: &str = "bags.junk_list";
/// The hovered tab button: `panel * TABS.len() + tab`, or -1.
const JUNK_BUTTON_HOVER: &str = "bags.junk_button_hover";
const JUNK_BUTTON_GAP: f32 = 8.0;
const JUNK_BUTTON_ICON: &str = "Interface\\Icons\\INV_Misc_Bag_09";
const CHARM_BUTTON_ICON: &str = "Interface\\Icons\\INV_Misc_Rune_07";
const CATALYST_BUTTON_ICON: &str = "Interface\\Icons\\INV_Misc_Dust_02";
/// The fewest columns that leave room for the tab buttons between the sort and layout buttons.
const JUNK_MIN_COLS: usize = 6;

/// A view the window can show in place of the bags.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Tab {
    Junk,
    Charms,
    Catalysts,
}

const TABS: [Tab; 3] = [Tab::Junk, Tab::Charms, Tab::Catalysts];

impl Tab {
    /// The prefix of the UI layer's functions for this view.
    fn api(self) -> &'static str {
        match self {
            Tab::Junk => "RustWrathJunkBag",
            Tab::Charms => "RustWrathCharmTab",
            Tab::Catalysts => "RustWrathCatalystBag",
        }
    }

    fn name(self) -> &'static str {
        match self {
            Tab::Junk => "Junk Bag",
            Tab::Charms => "Charms",
            Tab::Catalysts => "Catalysts",
        }
    }

    fn icon(self) -> &'static str {
        match self {
            Tab::Junk => JUNK_BUTTON_ICON,
            Tab::Charms => CHARM_BUTTON_ICON,
            Tab::Catalysts => CATALYST_BUTTON_ICON,
        }
    }

    fn index(self) -> usize {
        match self {
            Tab::Junk => 0,
            Tab::Charms => 1,
            Tab::Catalysts => 2,
        }
    }

    /// The title stripe and the lit button while this view shows: the Junk Bag grey, the Charms
    /// tab the charms' green, the Catalyst Bag the catalysts' purple.
    fn lit(self) -> [f32; 4] {
        match self {
            Tab::Junk => [0.62, 0.62, 0.62, 1.0],
            Tab::Charms => [0.12, 0.78, 0.22, 1.0],
            Tab::Catalysts => [0.64, 0.21, 0.93, 1.0],
        }
    }
}

/// The view the window shows in place of the bags, if any.
fn open_tab() -> Option<Tab> {
    if crate::live::var(JUNK_VIEW, false) {
        Some(Tab::Junk)
    } else if crate::live::var(CHARM_VIEW, false) {
        Some(Tab::Charms)
    } else if crate::live::var(CATALYST_VIEW, false) {
        Some(Tab::Catalysts)
    } else {
        None
    }
}

fn junk_view() -> bool {
    open_tab().is_some()
}

#[cfg(test)]
fn parse_junk_list(text: &str) -> (std::collections::HashMap<i64, ContainerState>, Option<u32>) {
    parse_tab_list(text, Tab::Junk)
}

/// A tab view's list as one bag (key 0) of `cap` slots, and the slot the UI layer has picked up,
/// from `<api>_View()`: a first line `cap;held` (the Charms tab adds `;active`, see
/// [`active_cells`]), then `slot;entry;count;quality;texture`.
fn parse_tab_list(
    text: &str,
    tab: Tab,
) -> (std::collections::HashMap<i64, ContainerState>, Option<u32>) {
    let mut lines = text.lines();
    let mut head = lines.next().unwrap_or("").split(';');
    let cap = head
        .next()
        .and_then(|v| v.trim().parse().ok())
        .unwrap_or(0_u32);
    let held = head
        .next()
        .and_then(|v| v.trim().parse().ok())
        .filter(|v| *v > 0);
    let mut state = ContainerState {
        name: Some(tab.name().to_string()),
        num_slots: cap,
        ..Default::default()
    };
    for line in lines {
        let mut fields = line.splitn(5, ';');
        let mut number = || fields.next().and_then(|v| v.trim().parse::<u32>().ok());
        let (Some(slot), Some(entry), Some(count), quality) =
            (number(), number(), number(), number())
        else {
            continue;
        };
        if slot == 0 || slot > cap || count == 0 {
            continue;
        }
        let texture = fields.next().map(str::trim).filter(|t| !t.is_empty());
        state.slots.insert(
            slot,
            ContainerSlot {
                texture: Some(
                    texture
                        .unwrap_or("Interface\\Icons\\INV_Misc_QuestionMark")
                        .to_string(),
                ),
                count,
                quality: Some(quality.unwrap_or(0)),
                item_id: entry,
                ..Default::default()
            },
        );
    }
    let mut bags = std::collections::HashMap::new();
    bags.insert(0, state);
    (bags, held)
}

/// How many of the first cells of a tab list are the Charms tab's active slots: the third field
/// of its first line, 0 when there is none.
fn active_cells(text: &str) -> u32 {
    text.lines()
        .next()
        .and_then(|head| head.split(';').nth(2))
        .and_then(|v| v.trim().parse().ok())
        .unwrap_or(0)
}

/// The entries a tab list shows with the question mark: their templates are not cached. A tab's
/// items are server rows, not items the player holds, so nothing else asks the server for them
/// (`GetItemInfo` only reads the cache).
fn entries_without_icon(text: &str) -> Vec<u32> {
    text.lines()
        .skip(1)
        .filter(|line| line.ends_with("INV_Misc_QuestionMark"))
        .filter_map(|line| line.split(';').nth(1)?.trim().parse().ok())
        .collect()
}

/// The open tab's list as last listed, and the slot its UI layer has picked up.
fn open_tab_list() -> (std::collections::HashMap<i64, ContainerState>, Option<u32>) {
    parse_tab_list(
        &crate::live::var(TAB_LIST, String::new()),
        open_tab().unwrap_or(Tab::Junk),
    )
}

/// What the window shows: the regular bags, or the open tab as last listed.
fn view_bags(
    bags: &std::collections::HashMap<i64, ContainerState>,
) -> std::borrow::Cow<'_, std::collections::HashMap<i64, ContainerState>> {
    if junk_view() {
        std::borrow::Cow::Owned(open_tab_list().0)
    } else {
        std::borrow::Cow::Borrowed(bags)
    }
}

/// Shows `to` (a tab, or the bags with `None`), and has its UI layer ask the server for a fresh
/// list. The list of the tab left is dropped, so the new one never draws the old one's slots.
fn switch_view(
    state: &mut NativeBagWindow,
    hosted_vm: &mut crate::script_calls::HostedVm<'_, '_>,
    to: Option<Tab>,
) {
    let from = open_tab();
    crate::live::set_var(JUNK_VIEW, to == Some(Tab::Junk));
    crate::live::set_var(CHARM_VIEW, to == Some(Tab::Charms));
    crate::live::set_var(CATALYST_VIEW, to == Some(Tab::Catalysts));
    if from != to {
        crate::live::set_var(TAB_LIST, String::new());
    }
    state.hovered = None;
    if let Some(from) = from.filter(|from| Some(*from) != to) {
        tab_call(hosted_vm, from, "SetView", "false");
    }
    if let Some(to) = to {
        tab_call(hosted_vm, to, "SetView", "true");
    }
}

/// The view a click on `tab`'s button shows: the tab, or the bags when it already shows.
fn toggled(tab: Tab) -> Option<Tab> {
    (open_tab() != Some(tab)).then_some(tab)
}

/// A tab's button in a panel whose left edge and top are `left`, `top`: in the title bar's button
/// row, after the five sort buttons and a gap, one after another.
fn tab_button(left: f32, top: f32, tab: Tab) -> Rect {
    let x = sort_button_x(left, SORT_BUTTONS) - SORT_BUTTON_GAP
        + JUNK_BUTTON_GAP
        + tab.index() as f32 * (BAG_BUTTON + SORT_BUTTON_GAP);
    let y = top + 9.0;
    Rect::new(x, y, x + BAG_BUTTON, y + BAG_BUTTON)
}

/// The Junk button of a panel whose left edge and top are `left`, `top`.
#[cfg(test)]
fn junk_button(left: f32, top: f32) -> Rect {
    tab_button(left, top, Tab::Junk)
}

/// The tab whose button holds `cursor`, in a panel whose left edge and top are `left`, `top`.
fn tab_at(left: f32, top: f32, cursor: Vec2) -> Option<Tab> {
    TABS.into_iter()
        .find(|tab| tab_button(left, top, *tab).contains(cursor))
}

/// Calls `<api>_<name>(<args>)` from the tab's UI layer file, if it has it.
fn tab_call(
    hosted_vm: &mut crate::script_calls::HostedVm<'_, '_>,
    tab: Tab,
    name: &str,
    args: &str,
) {
    let api = tab.api();
    hosted_vm.run(|script| {
        if let Some(script) = script {
            let call = format!("if {api}_{name} then {api}_{name}({args}) end");
            if let Err(error) = script.run(&call) {
                warn!("{} action failed: {error}", tab.name());
            }
        }
    });
}

/// Lets go of what every tab's UI layer holds on its own cursor (the bags closing).
const DROP_HELD: &str = "if RustWrathJunkBag_Drop then RustWrathJunkBag_Drop() end; \
     if RustWrathCharmTab_Drop then RustWrathCharmTab_Drop() end; \
     if RustWrathCatalystBag_Drop then RustWrathCatalystBag_Drop() end";

// The equipped bags (owner request, 2026-12-13): a row of five icons under the grid, the backpack
// and the four bag slots, in every view. Each acts as the stock bag bar's button does, through the
// stock verbs: a bag dragged off its icon comes off, a bag dropped on one is equipped or swapped
// in, any other item dropped there goes into that bag. Kept in the live store, as the tabs are.

/// The four bag slots as last read, one line each ([`BAG_ROW_VIEW`]).
const BAG_ROW_LIST: &str = "bags.row_list";
/// The hovered bag icon's container id, or -1.
const BAG_ROW_HOVER: &str = "bags.row_hover";
/// What the hovered icon's tooltip was last built for: its container id and its line.
const BAG_ROW_TOOLTIP: &str = "bags.row_tooltip";
const BAG_ROW_HEIGHT: f32 = 38.0;
const BAG_ROW_ICON: f32 = 30.0;
/// The footer below the bag row: the purse, the currencies and the opacity bar.
const FOOTER_HEIGHT: f32 = 24.0;
const BACKPACK_ICON: &str = "Interface\\Buttons\\Button-Backpack-Up";
const EMPTY_BAG_ICON: &str = "Interface\\PaperDoll\\UI-PaperDoll-Slot-Bag";
/// The hovered bag icon's border, and the border of the slots that bag holds.
const BAG_ROW_LIT: [f32; 4] = [1.0, 0.82, 0.3, 1.0];
/// `item;quality;locked;texture` of bags 1-4, item 0 for an empty slot.
const BAG_ROW_VIEW: &str = r#"
    local out = {}
    for bag = 1, 4 do
        local slot = ContainerIDToInventoryID(bag)
        out[bag] = (GetInventoryItemID("player", slot) or 0) .. ";"
            .. (GetInventoryItemQuality("player", slot) or 0) .. ";"
            .. (IsInventoryItemLocked(slot) and 1 or 0) .. ";"
            .. (GetInventoryItemTexture("player", slot) or "")
    end
    return table.concat(out, "\n")
"#;

/// One equipped bag slot, off its [`BAG_ROW_VIEW`] line.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
struct EquippedBag {
    item: u32,
    quality: u32,
    locked: bool,
    texture: Option<String>,
}

fn parse_bag_row(text: &str) -> [EquippedBag; 4] {
    let mut lines = text.lines();
    std::array::from_fn(|_| {
        let mut fields = lines.next().unwrap_or("").splitn(4, ';');
        let mut number = || {
            fields
                .next()
                .and_then(|v| v.trim().parse::<u32>().ok())
                .unwrap_or(0)
        };
        let (item, quality, locked) = (number(), number(), number() != 0);
        EquippedBag {
            item,
            quality,
            locked,
            texture: fields
                .next()
                .map(str::trim)
                .filter(|t| !t.is_empty())
                .map(str::to_string),
        }
    })
}

/// The icon of container `bag` (0 the backpack, 1-4 the bag slots) in a panel of `size` whose left
/// edge and top are `left`, `top`.
fn bag_icon(left: f32, top: f32, size: Vec2, bag: i64) -> Rect {
    let x = left + PADDING + bag as f32 * (BAG_ROW_ICON + GAP);
    let y = top + size.y - PADDING - FOOTER_HEIGHT - BAG_ROW_HEIGHT + GAP;
    Rect::new(x, y, x + BAG_ROW_ICON, y + BAG_ROW_ICON)
}

/// The container whose icon holds `cursor`.
fn bag_icon_at(left: f32, top: f32, size: Vec2, cursor: Vec2) -> Option<i64> {
    BAG_ORDER
        .into_iter()
        .find(|bag| bag_icon(left, top, size, *bag).contains(cursor))
}

/// The stock verb for the left button on container `bag`'s icon: a release with something on the
/// cursor puts it there, a press with an empty cursor picks the bag up. A stack a tab's UI layer
/// holds on its own cursor is put back.
fn bag_icon_verb(bag: i64, dropping: bool) -> Option<String> {
    match (bag, dropping) {
        (0, true) => Some("PutItemInBackpack()".to_string()),
        (0, false) => None,
        (_, true) => Some(format!("PutItemInBag(ContainerIDToInventoryID({bag}))")),
        (_, false) => Some(format!(
            "if CursorHasItem() then ClearCursor() \
             else PickupBagFromSlot(ContainerIDToInventoryID({bag})) end"
        )),
    }
}

fn bag_icon_tooltip(bag: i64) -> String {
    let body = if bag == 0 {
        "GameTooltip:SetText(BACKPACK_TOOLTIP, 1, 1, 1)".to_string()
    } else {
        format!(
            "if not GameTooltip:SetInventoryItem(\"player\", ContainerIDToInventoryID({bag})) then \
             GameTooltip:SetText(EQUIP_CONTAINER, 1, 1, 1) end"
        )
    };
    format!("GameTooltip:SetOwner(UIParent, \"ANCHOR_CURSOR\"); {body}; GameTooltip:Show()")
}

/// A slot's border for an item of `quality`.
fn quality_color(quality: u32) -> [f32; 4] {
    let colors = [
        [0.28, 0.30, 0.30, 1.0],
        [0.62, 0.62, 0.62, 1.0],
        [0.20, 0.78, 0.24, 1.0],
        [0.18, 0.55, 0.88, 1.0],
        [0.68, 0.35, 0.90, 1.0],
        [0.95, 0.52, 0.12, 1.0],
        [0.90, 0.76, 0.20, 1.0],
    ];
    colors[quality.min(6) as usize]
}

/// Draws the row of equipped bags of one panel.
fn append_bag_row(
    quads: &mut UiQuads,
    assets: &mut Option<ResMut<benilla_assets::WorldAssets>>,
    images: &mut Assets<bevy::image::Image>,
    left: f32,
    top: f32,
    size: Vec2,
) {
    let row = parse_bag_row(&crate::live::var(BAG_ROW_LIST, String::new()));
    let hovered = crate::live::var(BAG_ROW_HOVER, -1_i64);
    for bag in BAG_ORDER {
        let rect = bag_icon(left, top, size, bag);
        let worn = usize::try_from(bag - 1).ok().and_then(|i| row.get(i));
        let empty = worn.is_some_and(|b| b.item == 0);
        let border = if hovered == bag {
            BAG_ROW_LIT
        } else {
            quality_color(worn.map_or(0, |b| b.quality))
        };
        let inner = Rect::new(
            rect.min.x + 2.0,
            rect.min.y + 2.0,
            rect.max.x - 2.0,
            rect.max.y - 2.0,
        );
        let ground = [0.015, 0.02, 0.025, 1.0];
        quads
            .overlays
            .push(quad(rect, border, native_bag_z(8), None));
        quads
            .overlays
            .push(quad(inner, ground, native_bag_z(9), None));
        let path = match worn {
            None => BACKPACK_ICON,
            Some(_) if empty => EMPTY_BAG_ICON,
            Some(b) => b
                .texture
                .as_deref()
                .unwrap_or("Interface\\Icons\\INV_Misc_QuestionMark"),
        };
        if let Some(handle) = assets
            .as_deref_mut()
            .and_then(|a| a.sprite_texture(path, images))
        {
            // A bag on the cursor or on its way dims, as a locked bag item does.
            let dim = if worn.is_some_and(|b| b.locked) {
                0.45
            } else if empty {
                0.6
            } else {
                1.0
            };
            quads.overlays.push(quad(
                inner,
                [dim, dim, dim, 1.0],
                native_bag_z(10),
                Some(handle),
            ));
        }
    }
}

fn grid_rows(count: usize, columns: usize, minimum_rows: usize) -> usize {
    minimum_rows.max(count.div_ceil(columns))
}

fn coin_denominations(money: u64) -> [(u64, &'static str); 3] {
    [
        (money / 10_000, GOLD_ICON),
        ((money / 100) % 100, SILVER_ICON),
        (money % 100, COPPER_ICON),
    ]
}

fn window_size(count: usize, columns: usize, minimum_rows: usize) -> Vec2 {
    let rows = grid_rows(count, columns, minimum_rows);
    Vec2::new(
        PADDING * 2.0 + columns as f32 * SLOT + (columns - 1) as f32 * GAP,
        PADDING * 2.0
            + rows as f32 * SLOT
            + rows.saturating_sub(1) as f32 * GAP
            + TITLE_HEIGHT
            + BAG_ROW_HEIGHT
            + FOOTER_HEIGHT,
    )
}

fn window_origin(viewport: Vec2, size: Vec2, position: Option<Vec2>) -> Vec2 {
    let origin = position.unwrap_or_else(|| (viewport - size) * 0.5);
    Vec2::new(
        origin.x.clamp(0.0, (viewport.x - size.x).max(0.0)),
        origin.y.clamp(0.0, (viewport.y - size.y).max(0.0)),
    )
}

fn panel_origin(viewport: Vec2, size: Vec2, panel: &BagPanel, index: usize, split: usize) -> Vec2 {
    let fallback = (viewport - size) * 0.5
        + Vec2::new(
            (index as f32 - (split.saturating_sub(1) as f32 / 2.0)) * (size.x + PANEL_GAP),
            0.0,
        );
    window_origin(viewport, size, panel.position.or(Some(fallback)))
}

fn load_layout(state: &mut NativeBagWindow) {
    let Some(path) = local_state::native_bags_path() else {
        state.loaded = true;
        return;
    };
    let Ok(text) = std::fs::read_to_string(path) else {
        state.loaded = true;
        return;
    };
    for line in text.lines() {
        let mut fields = line.split_whitespace();
        let Some(key) = fields.next() else { continue };
        let value = fields.next().unwrap_or_default();
        match key {
            "columns" => {
                state.columns = value
                    .parse()
                    .unwrap_or(DEFAULT_COLS)
                    .clamp(MIN_COLS, MAX_COLS)
            }
            "rows" => {
                state.rows = value
                    .parse()
                    .unwrap_or(DEFAULT_ROWS)
                    .clamp(MIN_ROWS, MAX_ROWS)
            }
            "split" => state.split = value.parse().unwrap_or(1).clamp(1, PANEL_COUNT),
            "sort" => state.sort = SortMode::parse(value),
            _ if key.starts_with("panel") => {
                let Ok(index) = key[5..].parse::<usize>() else {
                    continue;
                };
                let Some(panel) = state.panels.get_mut(index) else {
                    continue;
                };
                let values: Vec<_> = line.split_whitespace().skip(1).collect();
                if values.len() >= 4 {
                    panel.open = values[0] == "1";
                    panel.alpha = values[1]
                        .parse()
                        .unwrap_or(DEFAULT_ALPHA)
                        .clamp(MIN_ALPHA, MAX_ALPHA);
                    panel.position = match (values[2].parse(), values[3].parse()) {
                        (Ok(x), Ok(y)) => Some(Vec2::new(x, y)),
                        _ => None,
                    };
                }
            }
            _ => {}
        }
    }
    state.loaded = true;
}

fn save_layout(state: &mut NativeBagWindow) {
    if !state.dirty {
        return;
    }
    let Some(path) = local_state::native_bags_path() else {
        state.dirty = false;
        return;
    };
    let mut text = String::from("version 1\n");
    text.push_str(&format!(
        "columns {}\nrows {}\nsplit {}\nsort {}\n",
        state.columns,
        state.rows,
        state.split,
        state.sort.as_str()
    ));
    for (index, panel) in state.panels.iter().enumerate() {
        let (x, y) = panel.position.map_or(("none".into(), "none".into()), |p| {
            (p.x.to_string(), p.y.to_string())
        });
        text.push_str(&format!(
            "panel{index} {} {} {x} {y}\n",
            u8::from(panel.open),
            panel.alpha
        ));
    }
    if let Err(error) = local_state::write_atomic(&path, &text) {
        warn!("native bag layout save failed: {error}");
    }
    state.dirty = false;
}

fn native_bag_z(offset: u128) -> u128 {
    ZKey::frame(Strata::Tooltip, 0, 0)
        .raw()
        .saturating_sub(32)
        .saturating_add(offset)
}

fn layout_button_x(left: f32, width: f32, index: usize) -> f32 {
    left + width - PADDING - (5 - index) as f32 * BAG_BUTTON - (4 - index) as f32 * BAG_BUTTON_GAP
}

fn sort_button_x(left: f32, index: usize) -> f32 {
    left + PADDING + index as f32 * (BAG_BUTTON + SORT_BUTTON_GAP)
}

fn sort_mode_index(mode: SortMode) -> usize {
    match mode {
        SortMode::Slot => 0,
        SortMode::Price => 1,
        SortMode::Name => 2,
        SortMode::Weight => 3,
        SortMode::Category => 4,
    }
}

fn sort_mode_at(index: usize) -> SortMode {
    match index {
        1 => SortMode::Price,
        2 => SortMode::Name,
        3 => SortMode::Weight,
        4 => SortMode::Category,
        _ => SortMode::Slot,
    }
}

fn quad(
    rect: Rect,
    color: [f32; 4],
    z: u128,
    texture: Option<Handle<bevy::image::Image>>,
) -> UiQuad {
    UiQuad {
        rect,
        color,
        z_key: z,
        texture,
        ..default()
    }
}

fn append_native_bag_window(
    window: Query<&Window, With<PrimaryWindow>>,
    bags: Res<super::feed::BagView>,
    items: Res<Items>,
    mut assets: Option<ResMut<benilla_assets::WorldAssets>>,
    mut images: ResMut<Assets<bevy::image::Image>>,
    mut quads: ResMut<UiQuads>,
    state: Res<NativeBagWindow>,
) {
    if !state.open {
        return;
    }
    let shown = open_tab();
    let held = if shown.is_some() {
        open_tab_list().1
    } else {
        None
    };
    let active = if shown == Some(Tab::Charms) {
        active_cells(&crate::live::var(TAB_LIST, String::new()))
    } else {
        0
    };
    let view = view_bags(bags.snapshot());
    let all_entries = sorted_slots(&view, state.sort, |slot| template_data(&items, slot));
    let part_size = all_entries.len().div_ceil(state.split.max(1));
    let viewport = window.single().map_or(Vec2::new(1024.0, 768.0), |w| {
        Vec2::new(w.width(), w.height())
    });
    for panel_index in 0..state.split {
        let panel = &state.panels[panel_index];
        let panel_start = quads.overlays.len();
        if !panel.open {
            continue;
        }
        let entries: Vec<BagSlot> = all_entries
            .iter()
            .skip(panel_index * part_size)
            .take(part_size)
            .copied()
            .collect();
        let size = window_size(entries.len(), state.columns, state.rows);
        let origin = panel_origin(viewport, size, panel, panel_index, state.split);
        let panel_alpha = panel.alpha;
        let left = origin.x.round();
        let top = origin.y.round();
        quads.overlays.push(quad(
            Rect::new(left, top, left + size.x, top + size.y),
            [0.055, 0.07, 0.075, 0.97],
            native_bag_z(0),
            None,
        ));
        quads.overlays.push(quad(
            Rect::new(left, top, left + size.x, top + TITLE_HEIGHT),
            [0.12, 0.15, 0.16, 1.0],
            native_bag_z(1),
            None,
        ));
        quads.overlays.push(quad(
            Rect::new(left + 1.0, top + 1.0, left + size.x - 1.0, top + 3.0),
            shown.map_or([0.75, 0.55, 0.22, 1.0], Tab::lit),
            native_bag_z(2),
            None,
        ));
        for tab in TABS {
            // A tab's button: lit in its colour while its view shows, as the active sort button
            // is lit gold; its icon inside, or a drawn bag if the icon is missing.
            let button = tab_button(left, top, tab);
            let lit = shown == Some(tab);
            let hovered = crate::live::var(JUNK_BUTTON_HOVER, -1_i64)
                == (panel_index * TABS.len() + tab.index()) as i64;
            quads.overlays.push(quad(
                button,
                if lit {
                    tab.lit()
                } else if hovered {
                    [0.42, 0.48, 0.49, 1.0]
                } else {
                    [0.28, 0.34, 0.35, 1.0]
                },
                native_bag_z(3),
                None,
            ));
            let inner = Rect::new(
                button.min.x + 1.5,
                button.min.y + 1.5,
                button.max.x - 1.5,
                button.max.y - 1.5,
            );
            if let Some(handle) = assets
                .as_deref_mut()
                .and_then(|a| a.sprite_texture(tab.icon(), &mut images))
            {
                let shade = if lit || hovered { 1.0 } else { 0.7 };
                quads.overlays.push(quad(
                    inner,
                    [shade, shade, shade, 1.0],
                    native_bag_z(4),
                    Some(handle),
                ));
            } else {
                let (x, y) = (button.min.x, button.min.y);
                for (dx, dy, width, height) in [
                    (3.0, 5.0, 8.0, 6.0),
                    (5.0, 3.0, 4.0, 1.5),
                    (5.0, 3.0, 1.5, 3.0),
                    (7.5, 3.0, 1.5, 3.0),
                ] {
                    quads.overlays.push(quad(
                        Rect::new(x + dx, y + dy, x + dx + width, y + dy + height),
                        [0.04, 0.05, 0.05, 1.0],
                        native_bag_z(4),
                        None,
                    ));
                }
            }
        }
        let control_y = top + 9.0;
        let active_sort = sort_mode_index(state.sort);
        for index in 0..SORT_BUTTONS {
            let x = sort_button_x(left, index);
            let active = index == active_sort;
            quads.overlays.push(quad(
                Rect::new(x, control_y, x + BAG_BUTTON, control_y + BAG_BUTTON),
                if active {
                    [0.72, 0.52, 0.2, 1.0]
                } else {
                    [0.28, 0.34, 0.35, 1.0]
                },
                native_bag_z(3),
                None,
            ));
            let icon = [0.04, 0.05, 0.05, 1.0];
            match index {
                0 => {
                    for (dx, dy) in [(3.0, 3.0), (8.0, 3.0), (3.0, 8.0), (8.0, 8.0)] {
                        quads.overlays.push(quad(
                            Rect::new(x + dx, control_y + dy, x + dx + 3.0, control_y + dy + 3.0),
                            icon,
                            native_bag_z(4),
                            None,
                        ));
                    }
                }
                1 => {
                    quads.overlays.push(quad(
                        Rect::new(x + 3.0, control_y + 3.0, x + 11.0, control_y + 11.0),
                        [0.9, 0.78, 0.32, 1.0],
                        native_bag_z(4),
                        None,
                    ));
                    quads.overlays.push(quad(
                        Rect::new(x + 5.0, control_y + 5.0, x + 9.0, control_y + 9.0),
                        [0.4, 0.25, 0.08, 1.0],
                        native_bag_z(5),
                        None,
                    ));
                }
                2 => {
                    for (dy, width) in [(3.0, 8.0), (7.0, 6.0), (11.0, 8.0)] {
                        quads.overlays.push(quad(
                            Rect::new(
                                x + 3.0,
                                control_y + dy,
                                x + 3.0 + width,
                                control_y + dy + 1.5,
                            ),
                            icon,
                            native_bag_z(4),
                            None,
                        ));
                    }
                }
                3 => {
                    for (dy, width) in [(3.0, 3.0), (7.0, 6.0), (11.0, 8.0)] {
                        quads.overlays.push(quad(
                            Rect::new(
                                x + 3.0,
                                control_y + dy,
                                x + 3.0 + width,
                                control_y + dy + 1.5,
                            ),
                            icon,
                            native_bag_z(4),
                            None,
                        ));
                    }
                }
                _ => {
                    for (dy, width) in [(3.0, 8.0), (7.0, 5.0), (11.0, 8.0)] {
                        quads.overlays.push(quad(
                            Rect::new(
                                x + 3.0,
                                control_y + dy,
                                x + 3.0 + width,
                                control_y + dy + 1.5,
                            ),
                            icon,
                            native_bag_z(4),
                            None,
                        ));
                    }
                }
            }
        }
        for (color, index) in [
            ([0.4, 0.46, 0.47, 1.0], 0),
            ([0.7, 0.7, 0.68, 1.0], 1),
            ([0.4, 0.46, 0.47, 1.0], 2),
            ([0.7, 0.7, 0.68, 1.0], 3),
            ([0.8, 0.35, 0.3, 1.0], 4),
        ] {
            let x = layout_button_x(left, size.x, index);
            quads.overlays.push(quad(
                Rect::new(x, control_y, x + BAG_BUTTON, control_y + BAG_BUTTON),
                color,
                native_bag_z(3),
                None,
            ));
        }
        for (index, (x, y, width, height)) in [
            (0, (3.0, 6.0, 5.0, 2.0)),
            (0, (9.0, 3.0, 2.0, 8.0)),
            (1, (3.0, 6.0, 5.0, 2.0)),
            (1, (6.0, 4.0, 2.0, 4.0)),
            (2, (3.0, 6.0, 5.0, 2.0)),
            (2, (9.0, 3.0, 2.0, 8.0)),
            (3, (3.0, 6.0, 5.0, 2.0)),
            (3, (7.0, 4.0, 2.0, 4.0)),
            (4, (5.0, 3.0, 2.0, 8.0)),
            (4, (9.0, 3.0, 2.0, 8.0)),
        ] {
            let button_x = layout_button_x(left, size.x, index);
            quads.overlays.push(quad(
                Rect::new(
                    button_x + x,
                    control_y + y,
                    button_x + x + width,
                    control_y + y + height,
                ),
                [0.04, 0.05, 0.05, 1.0],
                native_bag_z(4),
                None,
            ));
        }
        let purse = state.money;
        for (index, (value, icon)) in coin_denominations(purse).into_iter().enumerate() {
            let x0 = left + PADDING + index as f32 * 68.0;
            if let Some(handle) = assets
                .as_deref_mut()
                .and_then(|a| a.sprite_texture(icon, &mut images))
            {
                quads.overlays.push(quad(
                    Rect::new(x0, top + size.y - 20.0, x0 + 16.0, top + size.y - 4.0),
                    [1.0; 4],
                    native_bag_z(6),
                    Some(handle),
                ));
            }
            for (digit, ch) in value.to_string().chars().enumerate() {
                for (segment, on) in digit_segments(ch).into_iter().enumerate() {
                    if on {
                        let (sx, sy, width, height) = digit_segment_rect(segment);
                        let x = x0 + 18.0 + digit as f32 * (DIGIT_WIDTH + DIGIT_GAP) + sx;
                        let y = top + size.y - 13.0 + sy;
                        quads.overlays.push(quad(
                            Rect::new(x, y, x + width, y + height),
                            [0.9, 0.9, 0.84, 1.0],
                            native_bag_z(6),
                            None,
                        ));
                    }
                }
            }
        }
        let currency_rows = state
            .currency
            .rows
            .iter()
            .filter(|row| !row.is_header && row.count > 0)
            .chain(state.currency.backpack.iter().filter(|row| row.count > 0));
        for (index, row) in currency_rows.take(4).enumerate() {
            let x = left + size.x - 24.0 - index as f32 * 26.0;
            if let Some(handle) = row.icon.as_deref().and_then(|path| {
                assets
                    .as_deref_mut()
                    .and_then(|a| a.sprite_texture(path, &mut images))
            }) {
                quads.overlays.push(quad(
                    Rect::new(x, top + size.y - 24.0, x + 20.0, top + size.y - 4.0),
                    [1.0; 4],
                    native_bag_z(7),
                    Some(handle),
                ));
            }
        }
        append_bag_row(&mut quads, &mut assets, &mut images, left, top, size);
        let lit_bag = crate::live::var(BAG_ROW_HOVER, -1_i64);
        for (index, cell) in entries.iter().enumerate() {
            let col = index % state.columns;
            let row = index / state.columns;
            let x = left + PADDING + col as f32 * (SLOT + GAP);
            let y = top + 32.0 + PADDING + row as f32 * (SLOT + GAP);
            let rect = Rect::new(x, y, x + SLOT, y + SLOT);
            let item = view.get(&cell.bag).and_then(|b| b.slots.get(&cell.slot));
            // The Junk Bag stack the UI layer has picked up shows dimmed, as a locked bag item does.
            let dim = if held == Some(cell.slot) { 0.45 } else { 1.0 };
            // Hovering a bag's icon lights the slots that bag holds.
            let border = if shown.is_none() && lit_bag == cell.bag {
                BAG_ROW_LIT
            } else {
                quality_color(item.and_then(|v| v.quality).unwrap_or(0))
            };
            // The Charms tab's active slots, where charms count, sit on a green ground.
            let ground = if cell.bag == 0 && cell.slot <= active {
                [0.06, 0.34, 0.11, 1.0]
            } else {
                [0.015, 0.02, 0.025, 1.0]
            };
            quads
                .overlays
                .push(quad(rect, ground, native_bag_z(8), None));
            for edge in [
                Rect::new(x, y, x + SLOT, y + 2.0),
                Rect::new(x, y + SLOT - 2.0, x + SLOT, y + SLOT),
                Rect::new(x, y, x + 2.0, y + SLOT),
                Rect::new(x + SLOT - 2.0, y, x + SLOT, y + SLOT),
            ] {
                quads
                    .overlays
                    .push(quad(edge, border, native_bag_z(9), None));
            }
            let Some(item) = item else { continue };
            let Some(path) = item.texture.as_deref() else {
                continue;
            };
            if let Some(handle) = assets
                .as_deref_mut()
                .and_then(|a| a.sprite_texture(path, &mut images))
            {
                quads.overlays.push(quad(
                    Rect::new(x + 4.0, y + 4.0, x + SLOT - 4.0, y + SLOT - 4.0),
                    [dim, dim, dim, 1.0],
                    native_bag_z(10),
                    Some(handle),
                ));
            }
            if item.count > 1 {
                let count = item.count.min(99_999).to_string();
                let total_width = count.len() as f32 * DIGIT_WIDTH
                    + count.len().saturating_sub(1) as f32 * DIGIT_GAP;
                for (digit, ch) in count.chars().enumerate() {
                    let bars = digit_segments(ch);
                    let bx =
                        x + SLOT - 3.0 - total_width + digit as f32 * (DIGIT_WIDTH + DIGIT_GAP);
                    for (segment, on) in bars.into_iter().enumerate() {
                        if !on {
                            continue;
                        }
                        let (sx, sy, width, height) = digit_segment_rect(segment);
                        quads.overlays.push(quad(
                            Rect::new(
                                bx + sx,
                                y + SLOT - 2.0 - DIGIT_HEIGHT + sy,
                                bx + sx + width,
                                y + SLOT - 2.0 - DIGIT_HEIGHT + sy + height,
                            ),
                            [1.0, 1.0, 0.88, 1.0],
                            native_bag_z(11),
                            None,
                        ));
                    }
                }
            }
        }
        for quad in quads.overlays.iter_mut().skip(panel_start) {
            quad.color[3] *= panel_alpha;
        }
        let alpha_track = Rect::new(
            left + size.x - 112.0,
            top + size.y - 8.0,
            left + size.x - 18.0,
            top + size.y - 5.0,
        );
        quads.overlays.push(quad(
            alpha_track,
            [0.18, 0.20, 0.20, panel_alpha],
            native_bag_z(12),
            None,
        ));
        quads.overlays.push(quad(
            Rect::new(
                alpha_track.min.x,
                alpha_track.min.y,
                alpha_track.min.x + alpha_track.width() * panel_alpha,
                alpha_track.max.y,
            ),
            [0.78, 0.58, 0.24, 1.0],
            native_bag_z(13),
            None,
        ));
    }
}

fn digit_segment_rect(segment: usize) -> (f32, f32, f32, f32) {
    match segment {
        0 => (0.0, 0.0, DIGIT_WIDTH, DIGIT_SEGMENT),
        1 => (
            DIGIT_WIDTH - DIGIT_SEGMENT,
            DIGIT_SEGMENT,
            DIGIT_SEGMENT,
            DIGIT_HEIGHT / 2.0 - DIGIT_SEGMENT,
        ),
        2 => (
            DIGIT_WIDTH - DIGIT_SEGMENT,
            DIGIT_HEIGHT / 2.0,
            DIGIT_SEGMENT,
            DIGIT_HEIGHT / 2.0 - DIGIT_SEGMENT,
        ),
        3 => (
            0.0,
            DIGIT_HEIGHT - DIGIT_SEGMENT,
            DIGIT_WIDTH,
            DIGIT_SEGMENT,
        ),
        4 => (
            0.0,
            DIGIT_HEIGHT / 2.0,
            DIGIT_SEGMENT,
            DIGIT_HEIGHT / 2.0 - DIGIT_SEGMENT,
        ),
        5 => (
            0.0,
            DIGIT_SEGMENT,
            DIGIT_SEGMENT,
            DIGIT_HEIGHT / 2.0 - DIGIT_SEGMENT,
        ),
        6 => (
            0.0,
            DIGIT_HEIGHT / 2.0 - DIGIT_SEGMENT / 2.0,
            DIGIT_WIDTH,
            DIGIT_SEGMENT,
        ),
        _ => (0.0, 0.0, 0.0, 0.0),
    }
}

fn digit_segments(ch: char) -> [bool; 7] {
    match ch {
        '0' => [true, true, true, true, true, true, false],
        '1' => [false, true, true, false, false, false, false],
        '2' => [true, true, false, true, true, false, true],
        '3' => [true, true, true, true, false, false, true],
        '4' => [false, true, true, false, false, true, true],
        '5' => [true, false, true, true, false, true, true],
        '6' => [true, false, true, true, true, true, true],
        '7' => [true, true, true, false, false, false, false],
        '8' => [true, true, true, true, true, true, true],
        '9' => [true, true, true, true, false, true, true],
        _ => [false; 7],
    }
}

/// `NUM_CONTAINER_FRAMES` is 12 in the stock files; one more covers the 13-frame builds.
const STOCK_BAG_FRAMES: usize = 13;

fn close_stock_bag_frames(
    state: Res<NativeBagWindow>,
    mut hosted_vm: crate::script_calls::HostedVm,
) {
    if !state.open {
        return;
    }
    hosted_vm.run(|script| {
        if let Some(script) = script {
            // The ordinary binding dispatch follows native input in this frame. Keep its stock
            // ContainerFrame presentation suppressed while the replacement window is open.
            // Only when one is up: the call costs a chunk compile and a walk of every bag frame.
            let shown =
                (1..=STOCK_BAG_FRAMES).any(|i| script.is_shown(&format!("ContainerFrame{i}")));
            if shown {
                let _ = script.run("CloseAllBags()");
            }
        }
    });
}

fn native_bag_hover(
    window: Query<&Window, With<PrimaryWindow>>,
    bags: Res<super::feed::BagView>,
    items: Res<Items>,
    keys: Res<ButtonInput<KeyCode>>,
    mut state: ResMut<NativeBagWindow>,
    mut hosted_vm: crate::script_calls::HostedVm,
) {
    let previous = state.hovered;
    let modifiers = modifier_mask(&keys);
    let mut hovered = None;
    let shown = open_tab();
    let previous_tab = crate::live::var(JUNK_BUTTON_HOVER, -1_i64);
    let mut tab_hovered = -1_i64;
    let mut bag_hovered = -1_i64;
    if state.open {
        if !state.loaded {
            load_layout(&mut state);
        }
        if let Ok(window) = window.single() {
            if let Some(cursor) = window.cursor_position() {
                let view = view_bags(bags.snapshot());
                let all_entries =
                    sorted_slots(&view, state.sort, |slot| template_data(&items, slot));
                let part_size = all_entries.len().div_ceil(state.split.max(1));
                let viewport = Vec2::new(window.width(), window.height());
                'panels: for panel_index in 0..state.split {
                    let panel = &state.panels[panel_index];
                    if !panel.open {
                        continue;
                    }
                    let entries: Vec<BagSlot> = all_entries
                        .iter()
                        .skip(panel_index * part_size)
                        .take(part_size)
                        .copied()
                        .collect();
                    let size = window_size(entries.len(), state.columns, state.rows);
                    let origin = panel_origin(viewport, size, panel, panel_index, state.split);
                    if let Some(tab) = tab_at(origin.x.round(), origin.y.round(), cursor) {
                        tab_hovered = (panel_index * TABS.len() + tab.index()) as i64;
                        break 'panels;
                    }
                    if let Some(bag) = bag_icon_at(origin.x.round(), origin.y.round(), size, cursor)
                    {
                        bag_hovered = bag;
                        break 'panels;
                    }
                    let x = cursor.x - origin.x - PADDING;
                    let y = cursor.y - origin.y - TITLE_HEIGHT - PADDING;
                    if x < 0.0 || y < 0.0 || y >= size.y - PADDING * 2.0 - TITLE_HEIGHT {
                        continue;
                    }
                    let col = (x / (SLOT + GAP)) as usize;
                    let row = (y / (SLOT + GAP)) as usize;
                    if col >= state.columns
                        || row >= grid_rows(entries.len(), state.columns, state.rows)
                        || x % (SLOT + GAP) >= SLOT
                        || y % (SLOT + GAP) >= SLOT
                    {
                        continue;
                    }
                    if let Some(cell) = entries.get(row * state.columns + col) {
                        if view
                            .get(&cell.bag)
                            .and_then(|bag| bag.slots.get(&cell.slot))
                            .is_some()
                        {
                            hovered = Some(HoveredBagSlot {
                                bag: cell.bag,
                                slot: cell.slot,
                            });
                            break 'panels;
                        }
                    }
                }
            }
        }
    }
    // The stock bag button re-runs its `OnEnter` while it owns the tooltip (its `UpdateTooltip`,
    // which `GameTooltip`'s `OnUpdate` calls), so a Shift pressed over a slot reaches the
    // tooltip's `OnTooltipSetItem` compare (`IsModifiedClick("COMPAREITEMS")`) and a release
    // hides it. This window owns the tooltip through `UIParent`, which has no `UpdateTooltip`:
    // without a rebuild on a modifier change the compare never shows.
    if tab_hovered != previous_tab {
        crate::live::set_var(JUNK_BUTTON_HOVER, tab_hovered);
        match tab_hovered {
            0.. => tab_call(
                &mut hosted_vm,
                TABS[tab_hovered as usize % TABS.len()],
                "ButtonTooltip",
                "",
            ),
            _ if hovered.is_none() => hosted_vm.run(|script| {
                if let Some(script) = script {
                    let _ = script.run("GameTooltip:Hide()");
                }
            }),
            _ => {}
        }
    }
    // The bag row's tooltip is rebuilt when the slot's bag changes under the pointer too.
    let tip = if bag_hovered < 0 {
        String::new()
    } else {
        let row = crate::live::var(BAG_ROW_LIST, String::new());
        let line = usize::try_from(bag_hovered - 1)
            .ok()
            .and_then(|index| row.lines().nth(index))
            .unwrap_or("");
        format!("{bag_hovered};{line}")
    };
    crate::live::set_var(BAG_ROW_HOVER, bag_hovered);
    if tip != crate::live::var(BAG_ROW_TOOLTIP, String::new()) {
        crate::live::set_var(BAG_ROW_TOOLTIP, tip);
        if bag_hovered >= 0 {
            run_bag_verb(&mut hosted_vm, &bag_icon_tooltip(bag_hovered));
        } else if hovered.is_none() && tab_hovered < 0 {
            run_bag_verb(&mut hosted_vm, "GameTooltip:Hide()");
        }
    }
    if previous == hovered && (hovered.is_none() || modifiers == state.hover_modifiers) {
        return;
    }
    state.hovered = hovered;
    state.hover_modifiers = modifiers;
    if let Some(tab) = shown {
        match hovered {
            Some(cell) => tab_call(&mut hosted_vm, tab, "Tooltip", &cell.slot.to_string()),
            None if previous.is_some() && tab_hovered < 0 && bag_hovered < 0 => {
                hosted_vm.run(|script| {
                    if let Some(script) = script {
                        let _ = script.run("GameTooltip:Hide()");
                    }
                })
            }
            None => {}
        }
        return;
    }
    hosted_vm.run(|script| {
        if let Some(script) = script {
            match hovered {
                Some(cell) => {
                    let _ = script.run(&format!(
                        "GameTooltip:SetOwner(UIParent, \"ANCHOR_CURSOR\"); GameTooltip:SetBagItem({}, {}); GameTooltip:Show()",
                        cell.bag, cell.slot
                    ));
                }
                None if previous.is_some() && tab_hovered < 0 && bag_hovered < 0 => {
                    let _ = script.run("GameTooltip:Hide()");
                }
                None => {}
            }
        }
    });
}

/// Runs one of the bag row's calls in the UI's VM.
fn run_bag_verb(hosted_vm: &mut crate::script_calls::HostedVm<'_, '_>, call: &str) {
    hosted_vm.run(|script| {
        if let Some(script) = script {
            if let Err(error) = script.run(call) {
                warn!("bag slot action failed: {error}");
            }
        }
    });
}

/// Shift, Ctrl and Alt, either side, as bits 0-2.
fn modifier_mask(keys: &ButtonInput<KeyCode>) -> u8 {
    let held = |a, b| keys.pressed(a) || keys.pressed(b);
    u8::from(held(KeyCode::ShiftLeft, KeyCode::ShiftRight))
        | (u8::from(held(KeyCode::ControlLeft, KeyCode::ControlRight)) << 1)
        | (u8::from(held(KeyCode::AltLeft, KeyCode::AltRight)) << 2)
}

fn native_bag_input(
    keys: Res<ButtonInput<KeyCode>>,
    buttons: Res<ButtonInput<MouseButton>>,
    mut wheel: MessageReader<MouseWheel>,
    window: Query<&Window, With<PrimaryWindow>>,
    bags: Res<super::feed::BagView>,
    items: Res<Items>,
    player: Query<&ObjectStore, With<SelfPlayer>>,
    mut state: ResMut<NativeBagWindow>,
    mut capture: ResMut<UiKeyboardCapture>,
    mut press: ResMut<PlayerUiPressConsumed>,
    payload_held: Res<CursorPayloadHeld>,
    mut hosted_vm: crate::script_calls::HostedVm,
) {
    if keys.just_pressed(KeyCode::Escape)
        && state.open
        && !capture.typing
        && !capture.consumed.contains(&KeyCode::Escape)
    {
        state.open = false;
        state.dirty = true;
        hosted_vm.run(|script| {
            if let Some(script) = script {
                let _ = script.run(&format!("CloseAllBags(); {DROP_HELD}"));
            }
        });
        return;
    }
    if keys.just_pressed(KeyCode::KeyB)
        && !capture.typing
        && !capture.consumed.contains(&KeyCode::KeyB)
    {
        state.open = !state.open;
        if state.open {
            let split = state.split;
            for panel in state.panels.iter_mut().take(split) {
                panel.open = true;
            }
        }
        state.dirty = true;
        capture.consumed.push(KeyCode::KeyB);
        hosted_vm.run(|script| {
            if let Some(script) = script {
                // Keep the compatibility API and its event behavior, but remove stock container
                // frames before the native combined window becomes visible.
                let _ = script.run(&format!("CloseAllBags(); {DROP_HELD}"));
            }
        });
    }
    // `/junk` or `/charms`: open the window on that tab, or back on the bags.
    // Asked on every fourth frame: each ask compiles a chunk, and a typed command can wait 60 ms.
    let due = crate::live::with_var("native_bag.request_poll", |n: &mut u32| {
        *n = n.wrapping_add(1);
        *n % 4 == 1
    });
    let asked = TABS.into_iter().filter(|_| due).find(|tab| {
        let api = tab.api();
        hosted_vm.run(|script| {
            script.is_some_and(|script| {
                script
                    .eval::<bool>(&format!(
                        "local r = {api}_Request == true; {api}_Request = nil; return r"
                    ))
                    .unwrap_or(false)
            })
        })
    });
    if let Some(tab) = asked {
        if !state.open {
            state.open = true;
            let split = state.split;
            for panel in state.panels.iter_mut().take(split) {
                panel.open = true;
            }
            state.dirty = true;
        }
        switch_view(&mut state, &mut hosted_vm, toggled(tab));
    }
    if !state.open {
        return;
    }
    if state.columns < JUNK_MIN_COLS {
        state.columns = JUNK_MIN_COLS;
        state.dirty = true;
    }
    state.money = player
        .single()
        .ok()
        .and_then(|p| p.0.player_money())
        .unwrap_or(0) as u64;
    hosted_vm.run(|script| {
        if let Some(script) = script {
            state.currency = script.wrath_currency_view();
        }
    });
    let row =
        hosted_vm.run(|script| script.and_then(|script| script.eval::<String>(BAG_ROW_VIEW).ok()));
    crate::live::set_var(BAG_ROW_LIST, row.unwrap_or_default());
    let shown = open_tab();
    if let Some(tab) = shown {
        // What the UI layer last heard from the server, for this frame and the next draw.
        let api = tab.api();
        let last = crate::live::var(TAB_LIST, String::new());
        let list = hosted_vm.run(|script| {
            let script = script?;
            let list = script
                .eval::<String>(&format!("return {api}_View and {api}_View() or '0'"))
                .ok()?;
            // Only when the list changed, so an entry the server refuses is not asked every frame.
            if list != last {
                script.ask_item_templates(entries_without_icon(&list));
            }
            Some(list)
        });
        crate::live::set_var(TAB_LIST, list.unwrap_or_default());
    }
    let Ok(window) = window.single() else { return };
    let Some(cursor) = window.cursor_position() else {
        return;
    };
    if !state.loaded {
        load_layout(&mut state);
    }
    let view = view_bags(bags.snapshot());
    let all_entries = sorted_slots(&view, state.sort, |slot| template_data(&items, slot));
    let part_size = all_entries.len().div_ceil(state.split.max(1));
    let viewport = Vec2::new(window.width(), window.height());
    let wheel_delta: f32 = wheel.read().map(|event| event.y).sum();
    for panel_index in 0..state.split {
        if !state.panels[panel_index].open {
            continue;
        }
        let entries: Vec<BagSlot> = all_entries
            .iter()
            .skip(panel_index * part_size)
            .take(part_size)
            .copied()
            .collect();
        let size = window_size(entries.len(), state.columns, state.rows);
        let origin = panel_origin(
            viewport,
            size,
            &state.panels[panel_index],
            panel_index,
            state.split,
        );
        let left = origin.x.round();
        let top = origin.y.round();
        if let Some(tab) = tab_at(left, top, cursor) {
            press.0 = true;
            if buttons.just_pressed(MouseButton::Left) && !payload_held.0 {
                switch_view(&mut state, &mut hosted_vm, toggled(tab));
            } else if buttons.just_released(MouseButton::Left) && payload_held.0 {
                // A bag item dropped on a tab's button goes into that tab.
                tab_call(&mut hosted_vm, tab, "Click", "0, \"LeftButton\"");
            }
            return;
        }
        let inside = cursor.x >= left
            && cursor.x < left + size.x
            && cursor.y >= top
            && cursor.y < top + size.y;
        if !inside {
            continue;
        }
        press.0 = true;
        if wheel_delta != 0.0 {
            let panel = &mut state.panels[panel_index];
            panel.alpha = (panel.alpha + wheel_delta * 0.05).clamp(MIN_ALPHA, MAX_ALPHA);
            state.dirty = true;
            return;
        }
        if buttons.just_pressed(MouseButton::Left)
            && cursor.y >= top + size.y - 14.0
            && cursor.x >= left + size.x - 112.0
            && cursor.x <= left + size.x - 18.0
            && !payload_held.0
        {
            state.panels[panel_index].alpha =
                ((cursor.x - (left + size.x - 112.0)) / 94.0).clamp(MIN_ALPHA, MAX_ALPHA);
            state.dirty = true;
            return;
        }
        let panel = &mut state.panels[panel_index];
        if panel.dragging {
            if buttons.pressed(MouseButton::Left) {
                panel.position = Some(cursor - panel.drag_offset);
                state.dirty = true;
                return;
            }
            panel.dragging = false;
        }
        if cursor.y < top + TITLE_HEIGHT {
            let relative_x = cursor.x - (left + size.x);
            let sort_x = cursor.x - (left + PADDING);
            if buttons.just_pressed(MouseButton::Left)
                && !payload_held.0
                && sort_x >= 0.0
                && sort_x < SORT_BUTTONS as f32 * (BAG_BUTTON + SORT_BUTTON_GAP)
            {
                let index = (sort_x / (BAG_BUTTON + SORT_BUTTON_GAP)) as usize;
                if index < SORT_BUTTONS && sort_x % (BAG_BUTTON + SORT_BUTTON_GAP) < BAG_BUTTON {
                    state.sort = sort_mode_at(index);
                    state.dirty = true;
                }
            } else if buttons.just_pressed(MouseButton::Right) && !payload_held.0 {
                state.sort = match state.sort {
                    SortMode::Slot => SortMode::Price,
                    SortMode::Price => SortMode::Name,
                    SortMode::Name => SortMode::Weight,
                    SortMode::Weight => SortMode::Category,
                    SortMode::Category => SortMode::Slot,
                };
                state.dirty = true;
            } else if buttons.just_pressed(MouseButton::Middle) && !payload_held.0 {
                state.split = if state.split == PANEL_COUNT {
                    1
                } else {
                    state.split + 1
                };
                state.dirty = true;
                return;
            } else if buttons.just_pressed(MouseButton::Left)
                && (-100.0..=-86.0).contains(&relative_x)
                && !payload_held.0
            {
                state.columns = (state.columns - 1).max(MIN_COLS.max(JUNK_MIN_COLS));
                state.dirty = true;
            } else if buttons.just_pressed(MouseButton::Left)
                && (-80.0..=-66.0).contains(&relative_x)
                && !payload_held.0
            {
                state.columns = (state.columns + 1).min(MAX_COLS);
                state.dirty = true;
            } else if buttons.just_pressed(MouseButton::Left)
                && (-60.0..=-46.0).contains(&relative_x)
                && !payload_held.0
            {
                state.rows = (state.rows - 1).max(MIN_ROWS);
                state.dirty = true;
            } else if buttons.just_pressed(MouseButton::Left)
                && (-40.0..=-26.0).contains(&relative_x)
                && !payload_held.0
            {
                state.rows = (state.rows + 1).min(MAX_ROWS);
                state.dirty = true;
            } else if buttons.just_pressed(MouseButton::Left)
                && (-28.0..=-14.0).contains(&relative_x)
                && !payload_held.0
            {
                panel.open = false;
                state.dirty = true;
            } else if buttons.just_pressed(MouseButton::Left) && !payload_held.0 {
                panel.dragging = true;
                panel.drag_offset = cursor - origin;
            }
            return;
        }
        if let Some(bag) = bag_icon_at(left, top, size, cursor) {
            // As in the grid: a press picks up, a release with something on the cursor places it.
            let dropping = buttons.just_released(MouseButton::Left) && payload_held.0;
            if dropping || (buttons.just_pressed(MouseButton::Left) && !payload_held.0) {
                if let Some(verb) = bag_icon_verb(bag, dropping) {
                    run_bag_verb(&mut hosted_vm, &verb);
                }
            }
            return;
        }
        let x = cursor.x - left - PADDING;
        let y = cursor.y - top - 32.0 - PADDING;
        if x < 0.0 || y < 0.0 || y >= size.y - PADDING * 2.0 - 32.0 {
            return;
        }
        let col = (x / (SLOT + GAP)) as usize;
        let row = (y / (SLOT + GAP)) as usize;
        if col >= state.columns || x % (SLOT + GAP) >= SLOT || y % (SLOT + GAP) >= SLOT {
            return;
        }
        let index = row * state.columns + col;
        let Some(cell) = entries.get(index).copied() else {
            return;
        };
        if let Some(tab) = shown {
            // A tab's slots act as bag slots: `JunkBag.xml` and `CharmTab.xml` pick up, drop,
            // move, take out, link, and take in a bag item off the cursor (the Junk Bag also
            // sells at a vendor).
            // As in the bags: a press picks up, a release with a bag item on the cursor places it.
            if (buttons.just_pressed(MouseButton::Left) && !payload_held.0)
                || (buttons.just_released(MouseButton::Left) && payload_held.0)
            {
                tab_call(
                    &mut hosted_vm,
                    tab,
                    "Click",
                    &format!("{}, \"LeftButton\"", cell.slot),
                );
            } else if buttons.just_pressed(MouseButton::Right) {
                tab_call(
                    &mut hosted_vm,
                    tab,
                    "Click",
                    &format!("{}, \"RightButton\"", cell.slot),
                );
            }
            return;
        }
        if buttons.just_pressed(MouseButton::Left) && !payload_held.0 {
            let chat_linked = hosted_vm.run(|script| {
                let Some(script) = script else { return false };
                script
                    .eval::<bool>(&format!(
                        "local e = ChatEdit_GetActiveWindow and ChatEdit_GetActiveWindow() or ChatFrameEditBox; return IsShiftKeyDown() and e and e:IsVisible() and GetContainerItemLink({}, {}) ~= nil",
                        cell.bag, cell.slot
                    ))
                    .unwrap_or(false)
            });
            if chat_linked {
                hosted_vm.run(|script| {
                    if let Some(script) = script {
                        let _ = script.run(&format!(
                            "local e = ChatEdit_GetActiveWindow and ChatEdit_GetActiveWindow() or ChatFrameEditBox; if e then e:Insert(GetContainerItemLink({}, {})) end",
                            cell.bag, cell.slot
                        ));
                    }
                });
            } else {
                let verb = format!("PickupContainerItem({}, {})", cell.bag, cell.slot);
                hosted_vm.run(|script| {
                    if let Some(script) = script {
                        if let Err(error) = script.run(&verb) {
                            warn!("native bag action failed: {error}");
                        }
                    }
                });
            }
        } else if buttons.just_pressed(MouseButton::Right)
            || (buttons.just_released(MouseButton::Left) && payload_held.0)
        {
            let verb = if buttons.just_pressed(MouseButton::Right) {
                // The stock bag button asks for the sockets first
                // (`ContainerFrameItemButton_OnModifiedClick`).
                format!(
                    "if IsModifiedClick and IsModifiedClick('SOCKETITEM') then \
                     SocketContainerItem({bag}, {slot}) else UseContainerItem({bag}, {slot}) end",
                    bag = cell.bag,
                    slot = cell.slot
                )
            } else {
                format!("PickupContainerItem({}, {})", cell.bag, cell.slot)
            };
            hosted_vm.run(|script| {
                if let Some(script) = script {
                    if let Err(error) = script.run(&verb) {
                        warn!("native bag action failed: {error}");
                    }
                }
            });
        }
        return;
    }
    save_layout(&mut state);
}

pub(super) fn install(app: &mut App) {
    app.init_resource::<NativeBagWindow>()
        .add_systems(
            Update,
            native_bag_hover
                .in_set(crate::ui_script::UiInput)
                .after(crate::ui_script::UiKeyFeed)
                .before(native_bag_input),
        )
        .add_systems(
            Update,
            native_bag_input
                .in_set(crate::ui_script::UiInput)
                .after(crate::ui_script::UiKeyFeed)
                .before(crate::bindings::BindingSet),
        )
        .add_systems(
            Update,
            close_stock_bag_frames
                .in_set(crate::ui_script::UiInput)
                .after(crate::bindings::BindingSet),
        )
        .add_systems(Update, append_native_bag_window.in_set(UiQuadAppend))
        .add_systems(Update, save_native_bag_layout.after(native_bag_input));
}

fn save_native_bag_layout(mut state: ResMut<NativeBagWindow>) {
    save_layout(&mut state);
}

#[cfg(test)]
mod tests {
    use super::{
        coin_denominations, digit_segment_rect, digit_segments, grid_rows, native_bag_z, slots,
        sort_mode_at, sort_mode_index, window_origin, window_size, Strata, ZKey, COPPER_ICON,
        DEFAULT_COLS, DEFAULT_ROWS, DIGIT_SEGMENT, DIGIT_WIDTH, GOLD_ICON, SILVER_ICON,
        SORT_BUTTONS,
    };
    use benilla_ui::script::ContainerState;
    use bevy::prelude::Vec2;
    use std::collections::HashMap;

    #[test]
    fn combines_backpack_and_equipped_bag_slots_in_stable_order() {
        let bags = HashMap::from([
            (
                0,
                ContainerState {
                    num_slots: 16,
                    ..Default::default()
                },
            ),
            (
                2,
                ContainerState {
                    num_slots: 6,
                    ..Default::default()
                },
            ),
        ]);
        let result = slots(&bags);
        assert_eq!(result.len(), 22);
        assert_eq!((result[15].bag, result[15].slot), (0, 16));
        assert_eq!((result[16].bag, result[16].slot), (2, 1));
        let narrow = window_size(result.len(), 4, 6);
        let wide = window_size(result.len(), 10, 4);
        assert!(narrow.x < wide.x && narrow.y > wide.y);
        assert_eq!(grid_rows(result.len(), 4, 2), 6);
        assert_eq!(grid_rows(result.len(), 10, 4), 4);
        assert!(window_size(result.len(), DEFAULT_COLS, DEFAULT_ROWS).x > 0.0);
        let origin = window_origin(Vec2::new(800.0, 600.0), wide, Some(Vec2::new(900.0, -20.0)));
        assert_eq!(origin.x, (800.0 - wide.x).max(0.0));
        assert_eq!(origin.y, 0.0);
    }

    #[test]
    fn grid_reflow_maps_every_slot_once_for_each_column_count() {
        for columns in 4..=12 {
            let rows = grid_rows(22, columns, 2);
            assert_eq!(rows, 22_usize.div_ceil(columns));
            assert_eq!(rows * columns >= 22, true);
        }
    }

    #[test]
    fn sort_modes_reorder_slots_without_changing_slot_identity() {
        use super::{sorted_slots, SortMode};
        use benilla_ui::script::ContainerSlot;

        let bags = HashMap::from([(
            0,
            ContainerState {
                name: None,
                num_slots: 3,
                slots: HashMap::from([
                    (
                        1,
                        ContainerSlot {
                            item_id: 1,
                            link: Some("|Hitem:1|h[Zinc]|h".into()),
                            count: 2,
                            ..Default::default()
                        },
                    ),
                    (
                        2,
                        ContainerSlot {
                            item_id: 2,
                            link: Some("|Hitem:2|h[Apple]|h".into()),
                            count: 1,
                            ..Default::default()
                        },
                    ),
                ]),
            },
        )]);
        let data = |slot: &ContainerSlot| match slot.item_id {
            1 => Some(super::SortData {
                name: "zinc".into(),
                sell_price: 5,
                item_level: 10,
                class: 4,
                subclass: 1,
            }),
            2 => Some(super::SortData {
                name: "apple".into(),
                sell_price: 20,
                item_level: 3,
                class: 0,
                subclass: 0,
            }),
            _ => None,
        };
        assert_eq!(sorted_slots(&bags, SortMode::Slot, data)[0].slot, 1);
        assert_eq!(sorted_slots(&bags, SortMode::Price, data)[0].slot, 2);
        assert_eq!(sorted_slots(&bags, SortMode::Name, data)[0].slot, 2);
        assert_eq!(sorted_slots(&bags, SortMode::Weight, data)[0].slot, 1);
        assert_eq!(sorted_slots(&bags, SortMode::Category, data)[0].slot, 2);
    }

    #[test]
    fn split_partitions_keep_every_slot_exactly_once() {
        let all = (1..=22).collect::<Vec<_>>();
        for parts in 1..=3 {
            let part_size = all.len().div_ceil(parts);
            let partitioned = (0..parts)
                .flat_map(|index| all.iter().skip(index * part_size).take(part_size).copied())
                .collect::<Vec<_>>();
            assert_eq!(partitioned, all);
        }
    }

    #[test]
    fn native_bag_quads_stay_below_scripted_tooltips() {
        let tooltip = ZKey::frame(Strata::Tooltip, 0, 0).raw();
        assert!(native_bag_z(13) < tooltip);
    }

    #[test]
    fn sort_buttons_cover_each_sort_mode_once() {
        for index in 0..SORT_BUTTONS {
            assert_eq!(sort_mode_index(sort_mode_at(index)), index);
        }
    }

    #[test]
    fn purse_denominations_are_gold_silver_copper_left_to_right() {
        assert_eq!(
            coin_denominations(12_345),
            [(1, GOLD_ICON), (23, SILVER_ICON), (45, COPPER_ICON)]
        );
    }

    #[test]
    fn count_digit_segments_cover_decimal_digits() {
        assert_eq!(digit_segments('8'), [true; 7]);
        assert_eq!(
            digit_segments('1'),
            [false, true, true, false, false, false, false]
        );
        assert_eq!(
            digit_segment_rect(0),
            (0.0, 0.0, DIGIT_WIDTH, DIGIT_SEGMENT)
        );
        assert_eq!(digit_segment_rect(1).2, DIGIT_SEGMENT);
        assert!(digit_segment_rect(4).1 > digit_segment_rect(0).1);
    }

    #[test]
    fn the_junk_list_becomes_one_bag_of_its_capacity() {
        let (bags, held) = super::parse_junk_list(
            "16;4\n1;878;3;0;Icon878\n4;555;20;0;Icon555\n17;1;1;0;Beyond\n2;9;0;0;Empty\nbad",
        );
        assert_eq!(held, Some(4));
        let junk = &bags[&0];
        assert_eq!(junk.num_slots, 16);
        assert_eq!(
            junk.slots.len(),
            2,
            "beyond the capacity, empty and bad lines are dropped"
        );
        assert_eq!(junk.slots[&1].item_id, 878);
        assert_eq!(junk.slots[&1].count, 3);
        assert_eq!(junk.slots[&4].texture.as_deref(), Some("Icon555"));
        assert_eq!(slots(&bags).len(), 16, "the grid shows every Junk Bag slot");
        let (_, none) = super::parse_junk_list("16;0");
        assert_eq!(none, None);
    }

    #[test]
    fn the_junk_button_sits_in_the_title_bar_between_the_button_groups() {
        let button = super::junk_button(100.0, 200.0);
        let last_sort = super::sort_button_x(100.0, SORT_BUTTONS - 1) + super::BAG_BUTTON;
        assert!(button.min.x > last_sort, "after the sort buttons");
        assert_eq!(button.min.y, 209.0, "in the sort buttons' row");
        assert!(
            button.max.y < 200.0 + super::TITLE_HEIGHT,
            "inside the title bar"
        );
        let narrowest = window_size(0, super::JUNK_MIN_COLS, DEFAULT_ROWS).x;
        assert!(
            button.max.x < super::layout_button_x(100.0, narrowest, 0),
            "clear of the layout buttons at the fewest columns"
        );
    }

    #[test]
    fn the_charms_button_follows_the_junk_button_and_fits_too() {
        let junk = super::junk_button(100.0, 200.0);
        let charms = super::tab_button(100.0, 200.0, super::Tab::Charms);
        assert!(charms.min.x > junk.max.x, "after the Junk button");
        assert_eq!(charms.min.y, junk.min.y, "in the same row");
        let narrowest = window_size(0, super::JUNK_MIN_COLS, DEFAULT_ROWS).x;
        assert!(
            charms.max.x < super::layout_button_x(100.0, narrowest, 0),
            "clear of the layout buttons at the fewest columns"
        );
        let middle = (charms.min + charms.max) / 2.0;
        assert_eq!(
            super::tab_at(100.0, 200.0, middle),
            Some(super::Tab::Charms)
        );
        let (bags, _) = super::parse_tab_list("42;0;6\n2;861031;1;3;IconX", super::Tab::Charms);
        assert_eq!(bags[&0].name.as_deref(), Some("Charms"));
        assert_eq!(bags[&0].num_slots, 42);
        assert_eq!(bags[&0].slots[&2].item_id, 861031);
        assert_eq!(super::active_cells("42;0;6\n2;861031;1;3;IconX"), 6);
        assert_eq!(
            super::active_cells("24;3"),
            0,
            "the Junk Bag's list has no active cells"
        );
        assert_eq!(
            super::entries_without_icon(
                "42;0;6\n1;861030;1;2;Interface\\Icons\\INV_Misc_QuestionMark\n2;861031;1;3;IconX"
            ),
            [861030],
            "only the uncached one is asked for"
        );
    }

    #[test]
    fn the_catalysts_button_follows_the_charms_button_and_fits_too() {
        let charms = super::tab_button(100.0, 200.0, super::Tab::Charms);
        let catalysts = super::tab_button(100.0, 200.0, super::Tab::Catalysts);
        assert!(catalysts.min.x > charms.max.x, "after the Charms button");
        assert_eq!(catalysts.min.y, charms.min.y, "in the same row");
        let narrowest = window_size(0, super::JUNK_MIN_COLS, DEFAULT_ROWS).x;
        assert!(
            catalysts.max.x < super::layout_button_x(100.0, narrowest, 0),
            "clear of the layout buttons at the fewest columns"
        );
        let middle = (catalysts.min + catalysts.max) / 2.0;
        assert_eq!(
            super::tab_at(100.0, 200.0, middle),
            Some(super::Tab::Catalysts)
        );
        assert_eq!(super::Tab::Catalysts.api(), "RustWrathCatalystBag");
        assert!(super::DROP_HELD.contains("RustWrathCatalystBag_Drop()"));
    }

    #[test]
    fn the_bag_row_sits_between_the_grid_and_the_purse_at_the_fewest_columns() {
        let (left, top) = (100.0, 200.0);
        for count in [16, 88] {
            let size = window_size(count, super::JUNK_MIN_COLS, DEFAULT_ROWS);
            let rows = grid_rows(count, super::JUNK_MIN_COLS, DEFAULT_ROWS) as f32;
            let grid_bottom =
                top + super::TITLE_HEIGHT + super::PADDING + rows * (super::SLOT + super::GAP)
                    - super::GAP;
            for bag in super::BAG_ORDER {
                let icon = super::bag_icon(left, top, size, bag);
                assert!(icon.min.y >= grid_bottom, "below the last slots");
                assert!(
                    icon.max.y <= top + size.y - super::FOOTER_HEIGHT,
                    "above the purse"
                );
                assert!(icon.max.x <= left + size.x - super::PADDING);
                let middle = (icon.min + icon.max) / 2.0;
                assert_eq!(super::bag_icon_at(left, top, size, middle), Some(bag));
            }
        }
    }

    #[test]
    fn the_bag_row_reads_every_slot_and_an_empty_one() {
        let row = super::parse_bag_row("4496;1;0;Icon\\Small\n0;0;0;\n5571;2;1;Icon5571\n0;0;0;");
        assert_eq!(
            (row[0].item, row[0].quality, row[0].locked),
            (4496, 1, false)
        );
        assert_eq!(row[0].texture.as_deref(), Some("Icon\\Small"));
        assert_eq!(row[1], super::EquippedBag::default());
        assert!(row[2].locked);
        assert_eq!(
            super::parse_bag_row(""),
            <[super::EquippedBag; 4]>::default()
        );
    }

    /// The row's own Lua against the 3.3.5a VM: an empty cursor and no bags is no error.
    #[test]
    fn the_bag_rows_calls_run_in_the_wrath_vm() {
        let s = benilla_ui::script::UiScript::with_target(benilla_ui::script::UiTarget::Wrath335)
            .unwrap();
        let row: String = s.eval(super::BAG_ROW_VIEW).unwrap();
        assert_eq!(row.lines().count(), 4);
        assert_eq!(super::parse_bag_row(&row)[3], super::EquippedBag::default());
        for bag in super::BAG_ORDER {
            for dropping in [false, true] {
                if let Some(verb) = super::bag_icon_verb(bag, dropping) {
                    s.run(&verb).unwrap();
                }
            }
        }
        assert_eq!(super::bag_icon_verb(0, false), None);
    }
}
