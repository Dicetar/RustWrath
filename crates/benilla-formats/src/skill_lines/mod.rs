//! The skill tables: a spell's skill line, a line's name and icon, and the per-race/class routing
//! the spellbook tabs and the skills pane read. Columns follow vmangos `DBCfmt.h`/`DBCStructure.h`,
//! which parse the same 5875 files.
//!
//! - `SkillLine.dbc`, `SkillLinefmt = "nixssssssssxxxxxxxxxxi"`.
//! - `SkillLineAbility.dbc`, `SkillLineAbilityfmt = "niiiixxiiiiixxi"`: a spell's row for a race
//!   and class, as the reference indexes it (`0x6de040`), and its rank link, the first non-zero
//!   `forward_spellid` across the spell's rows as in vmangos's
//!   `SpellMgr::GetSpellBookSuccessorSpellId`.
//! - `SkillRaceClassInfo.dbc`, `SkillRaceClassInfofmt = "diiiiiix"`: the row admitting the
//!   player's race and class, which the reference resolves at `0x6ddf90`; here the first such row.
//!   With flag `0x80`, or with no such row, a spell's tab is General.
//! - `SkillLineCategory.dbc`, 11 fields read off the raw file: the skills-pane headers in
//!   `displayOrder`. `Not Displayed` (12) is an ordinary header; the reference hides
//!   `GENERIC (DND)` by `SkillRaceClassInfo.flags & 0x2`, not by category.
//!
//! WotLK uses sixteen-locale name blocks and a 56-column SkillLine row. Its 14-column
//! SkillLineAbility removes Abandonable, shifting the CharacterPoints pair by one slot.

use std::collections::HashMap;

use anyhow::{bail, Context, Result};
use benilla_dbc::{FieldType, Schema, SchemaField};

use crate::characters::class_donor;
use crate::dbc::{field_count, loc_str, parse, u32_at};
use crate::Chain;

const SKILL_LINE: &str = "DBFilesClient\\SkillLine.dbc";
const SKILL_LINE_ABILITY: &str = "DBFilesClient\\SkillLineAbility.dbc";
const SKILL_RACE_CLASS_INFO: &str = "DBFilesClient\\SkillRaceClassInfo.dbc";

const SKILL_LINE_FIELDS: usize = 22;
const COL_SL_NAME: usize = 3;
const COL_SL_DESC: usize = 12;
const COL_SL_SPELL_ICON: usize = 21;
const WRATH_SKILL_LINE_FIELDS: usize = 56;
const WRATH_COL_SL_DESC: usize = 20;
const WRATH_COL_SL_SPELL_ICON: usize = 37;
/// `SkillLineRec::m_canLink` (12340 `SkillLineRec.h:22`, `SkillLineRec.cpp:82`), column 55 of
/// the 56-column Wrath `SkillLine.dbc` row; absent in the 22-column vanilla row.
const WRATH_COL_SL_CAN_LINK: usize = 55;

const SKILL_LINE_ABILITY_FIELDS: usize = 15;
const COL_SLA_SKILL_ID: usize = 1;
const COL_SLA_SPELL_ID: usize = 2;
const COL_SLA_RACE_MASK: usize = 3;
const COL_SLA_CLASS_MASK: usize = 4;
const COL_SLA_NOT_RACE: usize = 5;
const COL_SLA_NOT_CLASS: usize = 6;
const COL_SLA_REQ_SKILL_VALUE: usize = 7;
const COL_SLA_FORWARD_SPELL: usize = 8;
const COL_SLA_TRIVIAL_HIGH: usize = 10;
const COL_SLA_TRIVIAL_LOW: usize = 11;
const COL_SLA_REQ_TRAIN_POINTS: usize = 14;
const WRATH_SKILL_LINE_ABILITY_FIELDS: usize = 14;
const WRATH_COL_SLA_REQ_TRAIN_POINTS: usize = 13;

/// Cap on a rank-chain walk; the 5875 data is acyclic, 9 hops at most, so only a bad DBC hits it.
const MAX_RANK_CHAIN: usize = 16;

const SKILL_LINE_CATEGORY: &str = "DBFilesClient\\SkillLineCategory.dbc";
const SKILL_LINE_CATEGORY_FIELDS: usize = 11;
const COL_SLC_NAME: usize = 1;
const COL_SLC_ORDER: usize = 10;
const WRATH_SKILL_LINE_CATEGORY_FIELDS: usize = 19;
const WRATH_COL_SLC_ORDER: usize = 18;

const SKILL_RACE_CLASS_INFO_FIELDS: usize = 8;
const COL_SRCI_SKILL_ID: usize = 1;
const COL_SRCI_RACE_MASK: usize = 2;
const COL_SRCI_CLASS_MASK: usize = 3;
const COL_SRCI_FLAGS: usize = 4;
const COL_SRCI_MIN_LEVEL: usize = 5;
const COL_SRCI_TIER_ID: usize = 6;
const COL_SRCI_COST_INDEX: usize = 7;

/// Flag `0x80` (cmangos `SKILL_FLAG_DISPLAY_SORTED`), which the tab classifier reads as the low
/// byte's sign: the line's spells go to the General tab.
const SKILL_FLAG_DISPLAY_SORTED: u32 = 0x80;

/// Flag `0x20` (vmangos `SKILL_FLAG_UNLEARNABLE`), the unlearn button's gate: the server drops and
/// flags a `CMSG_UNLEARN_SKILL` for a line without it (`SkillHandler.cpp`).
const SKILL_FLAG_UNLEARNABLE: u32 = 0x20;

/// Flag `0x1`: the Skills tab lists the line even at rank 0 (`0x4d2cb0`); unnamed in mangos.
const SKILL_FLAG_ALWAYS_DISPLAY: u32 = 0x1;

/// Flag `0x2`: the Skills tab drops the line (`0x4d2d9f`); it also silences skill-ups, hence
/// mangos's name, `SKILL_FLAG_NO_SKILLUP_MESSAGE`.
const SKILL_FLAG_HIDDEN: u32 = 0x2;

/// Flag `0x4`: an untrained line shows from the row's `reqLevel`; unnamed in mangos.
const SKILL_FLAG_TRAINABLE_AT_LEVEL: u32 = 0x4;

/// Flag `0x400` (vmangos `SKILL_FLAG_MONO_VALUE`): `GetSkillLineInfo` returns `skillMaxRank` 1
/// whatever the descriptor says (`0x4d3610`), so `SkillFrame.lua` draws a proficiency bar.
const SKILL_FLAG_MONO_VALUE: u32 = 0x400;

/// A skill line's display: the spellbook tab's name and icon, and its skills-pane category.
#[derive(Clone, Debug, PartialEq)]
pub struct SkillLineInfo {
    pub name: String,
    /// `categoryId`, column 1: the skills-pane group ([`SkillLineCatalog::category`]).
    pub category_id: u32,
    /// The tab icon's extensionless path (`Interface\Icons\…`), from `spellIcon`
    /// (vanilla column 21, WotLK 37).
    pub icon: Option<String>,
    /// `description_lang` (vanilla column 12, WotLK 20), read at the locale:
    /// `GetSkillLineInfo`'s 13th return.
    pub description: String,
    /// `m_canLink` (WotLK column 55, `SkillLineRec.h:22`): whether the profession can be linked
    /// via `|Htrade:` (`0x005DB060`, `0x005DE120`). Always false on 22-column vanilla rows.
    pub can_link: bool,
}

/// One `SkillRaceClassInfo.dbc` row: the race and class masks, and its [`SkillRaceClass`].
#[derive(Clone, Copy, Debug)]
struct SrciRow {
    race_mask: u32,
    class_mask: u32,
    row: SkillRaceClass,
}

/// The `SkillRaceClassInfo.dbc` fields the reference's Skills tab reads for a line, race and class
/// (the list build `0x4d2cb0`, `GetSkillLineInfo` `0x4d3610`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SkillRaceClass {
    /// `flags`, column 4.
    pub flags: u32,
    /// `reqLevel`, column 5: the level an untrained `0x4` line starts showing at.
    pub min_level: u32,
    /// `skillTierID`, column 6: the `SkillTiers.dbc` row `BuySkillTier` prices a step by
    /// (`0x6de1c0` reads it at `+0x18`).
    pub tier_id: u32,
    /// `skillCostID`, column 7: `GetSkillLineInfo`'s 12th return is this plus one (`0x4d3a06`).
    pub cost_index: u32,
}

impl SkillRaceClass {
    /// Whether the Skills tab drops the line: this keeps `Dual Wield`, the racials, the riding
    /// lines and `GENERIC (DND)` off the pane though the server sends them like any other.
    pub fn hidden(self) -> bool {
        self.flags & SKILL_FLAG_HIDDEN != 0
    }

    /// Whether the line is single-rank ([`SKILL_FLAG_MONO_VALUE`]).
    pub fn mono(self) -> bool {
        self.flags & SKILL_FLAG_MONO_VALUE != 0
    }

    /// Whether a rank change prints no skill-up line: the reference's watcher (`0x5de180`) skips it
    /// when the flags carry `0x402`, tested at `0x5de358` on the row `0x6ddf90` resolves, never on
    /// a `SkillLine.dbc` field.
    pub fn skill_up_silent(self) -> bool {
        self.flags & (SKILL_FLAG_MONO_VALUE | SKILL_FLAG_HIDDEN) != 0
    }

    /// Whether the line can be unlearned; the reference also requires a nonzero skill step, which
    /// the descriptor carries.
    pub fn unlearnable(self) -> bool {
        self.flags & SKILL_FLAG_UNLEARNABLE != 0
    }

    /// Whether a rank-0 line gets a row at `player_level` (`0x4d2cb0`); a trained line never asks.
    pub fn displays_untrained(self, player_level: u32) -> bool {
        self.flags & SKILL_FLAG_ALWAYS_DISPLAY != 0
            || (self.flags & SKILL_FLAG_TRAINABLE_AT_LEVEL != 0 && player_level >= self.min_level)
    }
}

/// A spell's `SkillLineAbility.dbc` row: its line, required rank, and the trivial ranks the
/// crafting book's difficulty colours band on (`0x4fca20`).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct SlaInfo {
    /// `skillId`, column 1.
    pub skill_id: u32,
    /// `req_skill_value`, column 7: the line rank the ability needs.
    pub req_skill_value: u32,
    /// `forward_spellid`, column 8: the next rank, or 0. Only the abilities the server supersedes
    /// carry it (vmangos `Player::AddSpell`); caster ranks carry 0 and all stay castable.
    pub forward_spell_id: u32,
    /// `min_value`, column 11: yellow from here, orange below.
    pub trivial_low: u32,
    /// `max_value`, column 10: gray from here, green from the low/high midpoint; 0 on non-recipes.
    pub trivial_high: u32,
}

/// One `SkillLineAbility.dbc` row as the race index reads it (`0x6ddbe0`): its ability and the
/// race and class masks (`+0x0c`, `+0x10`), each complemented when its flag (`+0x14`, `+0x18`) is
/// nonzero.
#[derive(Clone, Copy, Debug)]
struct SlaRow {
    info: SlaInfo,
    race_mask: u32,
    class_mask: u32,
    not_race: bool,
    not_class: bool,
    /// A fixture row ([`SkillLineCatalog::from_spell_lines`]): every race and class, with or
    /// without a race-class row.
    any: bool,
}

/// `RaceClassMasksAdmit` (`0x6dddd0`): each mask, complemented when flagged, is zero or holds bit
/// `race - 1` (`class - 1`), the shift taken mod 32 (`0x6dddf7`, `0x6dde11`).
fn masks_admit(race: u8, class: u8, row: &SlaRow) -> bool {
    let mask = |m: u32, not: bool| if not { !m } else { m };
    let admits = |m: u32, v: u8| m == 0 || m & 1u32.wrapping_shl(u32::from(v).wrapping_sub(1)) != 0;
    admits(mask(row.race_mask, row.not_race), race)
        && admits(mask(row.class_mask, row.not_class), class)
}

/// A fixture's rows, one per spell, each admitting every race and class.
fn fixture_rows(abilities: &HashMap<u32, SlaInfo>) -> HashMap<u32, Vec<SlaRow>> {
    abilities
        .iter()
        .map(|(&spell, &info)| {
            let row = SlaRow {
                info,
                race_mask: 0,
                class_mask: 0,
                not_race: false,
                not_class: false,
                any: true,
            };
            (spell, vec![row])
        })
        .collect()
}

/// The `SkillLineAbility.dbc` row `FindSkillLineAbilityBySkillLine` (`0x6de0d0`) returns for a
/// skill line and a spell: the first in file order with both.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct LineAbility {
    /// `supercededBySpell`, column 8 (`+0x20`): the next rank `KnowsHigherRank` (`0x60c8d0`) walks.
    pub superseded_by: u32,
    /// The second `CharacterPoints` word (vanilla column 14, WotLK 13): the legacy
    /// training-point cost `GetCraftInfo` answers
    /// (`0x4f704b`).
    pub train_points: u32,
}

/// One `SkillLineAbility.dbc` row retained in raw file order for trade-skill link bitmap
/// encoding and decoding (`SpellTableBuildSkillLineLinkInfo` `0x00812030`,
/// `SpellTableGetSkillLineLinkInfo` `0x008104A0`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SkillLineLinkAbility {
    pub spell_id: u32,
    pub race_mask: u32,
    pub class_mask: u32,
    pub trivial_low: u32,
    pub trivial_high: u32,
}

/// The skill tables joined: a spell's line, a line's display, and the per-race/class routing.
pub struct SkillLineCatalog {
    lines: HashMap<u32, SkillLineInfo>,
    /// Each spell's rows in file order, for the race index (`0x6de040`).
    sla_rows: HashMap<u32, Vec<SlaRow>>,
    /// Each spell's first row, carrying the rank link of [`Self::rank_successor`].
    abilities: HashMap<u32, SlaInfo>,
    /// `(skill line, spell)` to its first row in file order, the linear scan `0x6de0d0`.
    line_abilities: HashMap<(u32, u32), LineAbility>,
    /// First contiguous raw-DBC run of `SkillLineAbility.dbc` rows per linkable skill line
    /// (`0x00812030`, `0x008104A0`).
    link_abilities: HashMap<u32, Vec<SkillLineLinkAbility>>,
    /// `SkillLineCategory.dbc`: id to (name, displayOrder).
    categories: HashMap<u32, (String, u32)>,
    /// Skill line id to its `SkillRaceClassInfo` rows; empty if the DBC failed to load.
    race_class: HashMap<u32, Vec<SrciRow>>,
    /// `forward_spellid` inverted, next rank to previous; injective on the 5875 data.
    rank_prev: HashMap<u32, u32>,
}

impl SkillLineCatalog {
    /// A catalog of spell-to-line pairs only, for tests and fixtures.
    /// Each row admits every race and class.
    pub fn from_spell_lines(pairs: impl IntoIterator<Item = (u32, u32)>) -> Self {
        let abilities: HashMap<u32, SlaInfo> = pairs
            .into_iter()
            .map(|(spell, line)| {
                (
                    spell,
                    SlaInfo {
                        skill_id: line,
                        req_skill_value: 0,
                        forward_spell_id: 0,
                        trivial_low: 0,
                        trivial_high: 0,
                    },
                )
            })
            .collect();
        Self {
            sla_rows: fixture_rows(&abilities),
            abilities,
            lines: HashMap::new(),
            line_abilities: HashMap::new(),
            link_abilities: HashMap::new(),
            categories: HashMap::new(),
            race_class: HashMap::new(),
            rank_prev: HashMap::new(),
        }
    }

    /// This catalog with `SkillLine.dbc` display rows for `(id, name)` pairs, for tests and
    /// fixtures.
    pub fn with_line_names<'a>(mut self, lines: impl IntoIterator<Item = (u32, &'a str)>) -> Self {
        for (id, name) in lines {
            self.lines.insert(
                id,
                SkillLineInfo {
                    name: name.to_string(),
                    category_id: 0,
                    icon: None,
                    description: String::new(),
                    can_link: false,
                },
            );
        }
        self
    }

    /// Set `SkillLine.dbc`'s `m_canLink` flag on a synthetic test line.
    pub fn with_can_link(mut self, line_id: u32, can_link: bool) -> Self {
        self.lines
            .entry(line_id)
            .and_modify(|info| info.can_link = can_link)
            .or_insert_with(|| SkillLineInfo {
                name: format!("Skill {line_id}"),
                category_id: 0,
                icon: None,
                description: String::new(),
                can_link,
            });
        self
    }

    /// Seat synthetic raw-order `SkillLineAbility.dbc` rows for trade-skill link tests
    /// (`0x00812030`) and mark `line_id` linkable.
    pub fn with_link_abilities(
        mut self,
        line_id: u32,
        rows: impl IntoIterator<Item = SkillLineLinkAbility>,
    ) -> Self {
        let rows: Vec<SkillLineLinkAbility> = rows.into_iter().collect();
        if !rows.is_empty() {
            self.link_abilities.insert(line_id, rows);
        }
        self.with_can_link(line_id, true)
    }

    /// This catalog with a `SkillRaceClassInfo.dbc` row of `flags` for every race and class on
    /// each line, for tests and fixtures.
    pub fn with_race_class_flags(mut self, lines: impl IntoIterator<Item = (u32, u32)>) -> Self {
        for (id, flags) in lines {
            self.race_class.entry(id).or_default().push(SrciRow {
                race_mask: 0,
                class_mask: 0,
                row: SkillRaceClass {
                    flags,
                    min_level: 0,
                    tier_id: 0,
                    cost_index: 0,
                },
            });
        }
        self
    }

    /// This catalog with `(skill line, spell, row)` triples for [`Self::line_ability`], for tests
    /// and fixtures; the first triple for a pair wins, as file order does.
    pub fn with_line_abilities(
        mut self,
        rows: impl IntoIterator<Item = (u32, u32, LineAbility)>,
    ) -> Self {
        for (line, spell, row) in rows {
            self.line_abilities.entry((line, spell)).or_insert(row);
        }
        self
    }

    /// This catalog with `(spell, skill line, race mask, class mask)` rows after its own, each
    /// admitted as a file row is ([`Self::ability`]), for tests and fixtures.
    pub fn with_race_ability_rows(
        mut self,
        rows: impl IntoIterator<Item = (u32, u32, u32, u32)>,
    ) -> Self {
        for (spell, line, race_mask, class_mask) in rows {
            self.sla_rows.entry(spell).or_default().push(SlaRow {
                info: SlaInfo {
                    skill_id: line,
                    req_skill_value: 0,
                    forward_spell_id: 0,
                    trivial_low: 0,
                    trivial_high: 0,
                },
                race_mask,
                class_mask,
                not_race: false,
                not_class: false,
                any: false,
            });
        }
        self
    }

    /// The first `SkillLineAbility.dbc` row in file order with `line` and `spell` (`0x6de0d0`).
    pub fn line_ability(&self, line: u32, spell: u32) -> Option<&LineAbility> {
        self.line_abilities.get(&(line, spell))
    }

    /// `FindSkillLineAbility` (`0x6de040`), the row the client indexes for a spell, a 1-based
    /// race and a class: of the spell's rows whose masks admit them ([`masks_admit`]) on a line
    /// with a `SkillRaceClassInfo` row admitting them (`0x6ddbf4`), the later in file order, as
    /// each new node goes to its slot's head (`0x6ddbe0`). Every caller passes a unit's own race and
    /// class (`UNIT_FIELD_BYTES_0` `+0x78`, `+0x79`). A pair stock lacks reads its donor's row when
    /// it has none of its own ([`class_donor`]).
    pub fn ability(&self, spell_id: u32, race: u8, class: u8) -> Option<&SlaInfo> {
        let rows = self.sla_rows.get(&spell_id)?;
        let admitted = |race: u8| {
            rows.iter().rev().find_map(|r| {
                let admitted = r.any
                    || (masks_admit(race, class, r)
                        && self.srci_row(r.info.skill_id, race, class).is_some());
                admitted.then_some(&r.info)
            })
        };
        admitted(race).or_else(|| admitted(class_donor(race, class)?))
    }

    /// The skill line of [`Self::ability`].
    pub fn spell_to_line(&self, spell_id: u32, race: u8, class: u8) -> Option<u32> {
        self.ability(spell_id, race, class).map(|a| a.skill_id)
    }

    /// Presentation-only class-training candidates for WM's multiclass trainer extension.
    /// Match Build-SpellClasses.py: class skills (category 7, except mounts 777) inherit a
    /// missing class mask from their line; armor/weapon skills (6/8) require an explicit mask.
    /// Race restrictions are intentionally absent from this extension's fallback.
    pub fn class_training_lines(&self) -> HashMap<u32, Vec<(u16, u32)>> {
        let class_line = |id| {
            id != 777
                && self
                    .lines
                    .get(&id)
                    .is_some_and(|line| line.category_id == 7)
        };
        let mut line_masks = HashMap::<u32, u16>::new();
        for row in self.sla_rows.values().flatten() {
            if class_line(row.info.skill_id) {
                *line_masks.entry(row.info.skill_id).or_default() |= (row.class_mask & 1535) as u16;
            }
        }
        let mut candidates = HashMap::<u32, Vec<(u16, u32)>>::new();
        for (&spell, rows) in &self.sla_rows {
            for row in rows {
                let line = row.info.skill_id;
                let mut mask = (row.class_mask & 1535) as u16;
                if class_line(line) {
                    if mask == 0 {
                        mask = line_masks.get(&line).copied().unwrap_or(0);
                    }
                } else if !self
                    .lines
                    .get(&line)
                    .is_some_and(|line| matches!(line.category_id, 6 | 8))
                {
                    continue;
                }
                if mask != 0 {
                    candidates.entry(spell).or_default().push((mask, line));
                }
            }
        }
        for rows in candidates.values_mut() {
            rows.sort_unstable();
            rows.dedup();
        }
        candidates
    }

    /// The line of a spell's first `SkillLineAbility.dbc` row in file order, whatever race or
    /// class it admits: for the data tests that pin the file.
    pub fn first_line(&self, spell_id: u32) -> Option<u32> {
        self.abilities.get(&spell_id).map(|a| a.skill_id)
    }

    /// The next rank of `spell_id`, as vmangos's `SpellMgr::GetSpellBookSuccessorSpellId`.
    pub fn rank_successor(&self, spell_id: u32) -> Option<u32> {
        self.abilities
            .get(&spell_id)
            .map(|a| a.forward_spell_id)
            .filter(|&id| id != 0)
    }

    /// The first rank of `spell_id`'s chain, `spell_id` itself when it has none.
    fn chain_head(&self, spell_id: u32) -> u32 {
        let mut head = spell_id;
        for _ in 0..MAX_RANK_CHAIN {
            match self.rank_prev.get(&head) {
                Some(&prev) if prev != head => head = prev,
                _ => break,
            }
        }
        head
    }

    /// Whether a higher rank of `spell_id` is known, the reference's `KnownHigherRank`
    /// (`0x60c8d0`); the trainer's colouring and state re-evaluator OR it with plain known-ness.
    pub fn higher_rank_known(
        &self,
        spell_id: u32,
        known: &std::collections::BTreeSet<u32>,
    ) -> bool {
        let mut cur = spell_id;
        for _ in 0..MAX_RANK_CHAIN {
            let Some(next) = self.rank_successor(cur) else {
                return false;
            };
            if known.contains(&next) {
                return true;
            }
            cur = next;
        }
        false
    }

    /// `spell_id` and each later rank of its chain, in order: what the item tooltip's known-recipe
    /// test asks `0x60c740` and `KnownHigherRank` (`0x60c8d0`) of, together.
    pub fn rank_and_later(&self, spell_id: u32) -> Vec<u32> {
        let mut ranks = vec![spell_id];
        let mut cur = spell_id;
        for _ in 0..MAX_RANK_CHAIN {
            let Some(next) = self.rank_successor(cur) else {
                break;
            };
            ranks.push(next);
            cur = next;
        }
        ranks
    }

    /// A catalog of ability rows only, each admitting every race and class, for tests.
    pub fn from_abilities(abilities: impl IntoIterator<Item = (u32, SlaInfo)>) -> Self {
        let abilities: HashMap<u32, SlaInfo> = abilities.into_iter().collect();
        let rank_prev = abilities
            .iter()
            .filter(|(_, a)| a.forward_spell_id != 0)
            .map(|(id, a)| (a.forward_spell_id, *id))
            .collect();
        Self {
            sla_rows: fixture_rows(&abilities),
            abilities,
            lines: HashMap::new(),
            line_abilities: HashMap::new(),
            link_abilities: HashMap::new(),
            categories: HashMap::new(),
            race_class: HashMap::new(),
            rank_prev,
        }
    }

    /// The highest known rank of `spell_id`'s chain, the rank an action-bar slot must hold. It
    /// walks from the chain's head, so a downgrade resolves too; the server keeps one rank of a
    /// chain active (vmangos `Player::AddSpell`).
    pub fn highest_known_rank(
        &self,
        spell_id: u32,
        known: &std::collections::BTreeSet<u32>,
    ) -> Option<u32> {
        let mut cur = self.chain_head(spell_id);
        let mut best = known.contains(&cur).then_some(cur);
        for _ in 0..MAX_RANK_CHAIN {
            let Some(next) = self.rank_successor(cur) else {
                break;
            };
            cur = next;
            if known.contains(&cur) {
                best = Some(cur);
            }
        }
        best
    }

    /// The spellbook tab for a spell and a 1-based `race`/`class`: its skill line, or 0 for
    /// General. An unknown race or class, or no routing data, keeps the raw line.
    pub fn spell_tab(&self, spell_id: u32, race: u8, class: u8) -> u32 {
        if self.race_class.is_empty() || !(1..=32).contains(&race) || !(1..=32).contains(&class) {
            return self.first_line(spell_id).unwrap_or(0);
        }
        let Some(line) = self.spell_to_line(spell_id, race, class) else {
            return 0; // no skill line → General
        };
        match self.srci_row(line, race, class) {
            Some(r) if r.row.flags & SKILL_FLAG_DISPLAY_SORTED == 0 => line,
            _ => 0,
        }
    }

    /// The first row of `line_id` admitting `race`/`class`; a zero mask admits all. A pair stock
    /// lacks falls back to its donor's row ([`class_donor`]), for the weapons its class learns on
    /// some races only.
    fn srci_row(&self, line_id: u32, race: u8, class: u8) -> Option<&SrciRow> {
        if !(1..=32).contains(&race) || !(1..=32).contains(&class) {
            return None;
        }
        let rows = self.race_class.get(&line_id)?;
        let class_bit = 1u32 << (class - 1);
        let admitting = |race: u8| {
            let race_bit = 1u32 << (race - 1);
            rows.iter().find(|r| {
                (r.race_mask == 0 || r.race_mask & race_bit != 0)
                    && (r.class_mask == 0 || r.class_mask & class_bit != 0)
            })
        };
        admitting(race).or_else(|| admitting(class_donor(race, class)?))
    }

    /// Whether `race`/`class` can unlearn `line_id`, the server's own gate (`SkillHandler.cpp`);
    /// false when unresolved, as the server flags a refused unlearn.
    pub fn abandonable(&self, line_id: u32, race: u8, class: u8) -> bool {
        self.race_class(line_id, race, class)
            .is_some_and(SkillRaceClass::unlearnable)
    }

    /// The row the reference resolves for `line_id`, `race` and `class`; with none, its list build
    /// drops the line (`0x4d2cb0`), and so must the pane.
    pub fn race_class(&self, line_id: u32, race: u8, class: u8) -> Option<SkillRaceClass> {
        self.srci_row(line_id, race, class).map(|r| r.row)
    }

    /// Whether `line_id` is single-rank for `race`/`class`; unresolved keeps the server's numbers.
    pub fn mono_value(&self, line_id: u32, race: u8, class: u8) -> bool {
        self.race_class(line_id, race, class)
            .is_some_and(SkillRaceClass::mono)
    }

    /// Whether a rank change in `line_id` prints a skill-up line for `race`/`class`; with no
    /// admitting row the reference stays silent too (`0x5de352`).
    pub fn announces_skill_ups(&self, line_id: u32, race: u8, class: u8) -> bool {
        self.race_class(line_id, race, class)
            .is_some_and(|rc| !rc.skill_up_silent())
    }

    /// A skill line's display, by id.
    pub fn line(&self, line_id: u32) -> Option<&SkillLineInfo> {
        self.lines.get(&line_id)
    }

    /// Whether `SkillLine.dbc` marks `line_id` as linkable (`m_canLink != 0`, `0x005DB060`,
    /// `0x005DE120`).
    pub fn can_link(&self, line_id: u32) -> bool {
        self.lines.get(&line_id).is_some_and(|l| l.can_link)
    }

    /// The first contiguous raw-DBC slice of `SkillLineAbility.dbc` rows for a linkable skill
    /// line (`SpellTableGetSkillLineLinkInfo` `0x008104A0`).
    pub fn link_abilities(&self, line_id: u32) -> Option<&[SkillLineLinkAbility]> {
        self.link_abilities.get(&line_id).map(Vec::as_slice)
    }

    /// A `SkillLineCategory.dbc` row's `(name, displayOrder)`, a skills-pane header.
    pub fn category(&self, category_id: u32) -> Option<(&str, u32)> {
        self.categories
            .get(&category_id)
            .map(|(n, o)| (n.as_str(), *o))
    }

    pub fn len(&self) -> usize {
        self.lines.len()
    }

    pub fn is_empty(&self) -> bool {
        self.lines.is_empty()
    }
}

fn skill_line_schema(columns: usize, description_column: usize) -> Schema {
    let mut s = Schema::new("SkillLine");
    for i in 0..columns {
        if i == COL_SL_NAME {
            s.add_field(SchemaField::new("NameEnUs", FieldType::String));
        } else if i == description_column {
            s.add_field(SchemaField::new("DescEnUs", FieldType::String));
        } else {
            s.add_field(SchemaField::new(format!("F{i}"), FieldType::UInt32));
        }
    }
    s
}

fn skill_line_ability_schema(columns: usize) -> Schema {
    let mut s = Schema::new("SkillLineAbility");
    for i in 0..columns {
        s.add_field(SchemaField::new(format!("F{i}"), FieldType::UInt32));
    }
    s
}

fn skill_line_category_schema(columns: usize) -> Schema {
    let mut s = Schema::new("SkillLineCategory");
    for i in 0..columns {
        let ty = if i == COL_SLC_NAME {
            FieldType::String
        } else {
            FieldType::UInt32
        };
        s.add_field(SchemaField::new(format!("F{i}"), ty));
    }
    s
}

/// `SkillLineCategory.dbc`; an unreadable file gives an empty map and the pane one flat group.
fn load_categories(chain: &mut Chain) -> HashMap<u32, (String, u32)> {
    let mut map = HashMap::new();
    let locale = chain.locale();
    let Ok(bytes) = chain.read_file(SKILL_LINE_CATEGORY) else {
        return map;
    };
    // ID + localized name + flags + sort index: eight locale slots in vanilla, sixteen in WotLK.
    let (columns, order_column) = match field_count(&bytes) {
        Some(SKILL_LINE_CATEGORY_FIELDS) => (SKILL_LINE_CATEGORY_FIELDS, COL_SLC_ORDER),
        Some(WRATH_SKILL_LINE_CATEGORY_FIELDS) => {
            (WRATH_SKILL_LINE_CATEGORY_FIELDS, WRATH_COL_SLC_ORDER)
        }
        _ => return map,
    };
    let Ok(set) = parse(
        &bytes,
        skill_line_category_schema(columns),
        "SkillLineCategory.dbc",
    ) else {
        return map;
    };
    for r in set.records() {
        let Some(id) = u32_at(r, 0) else { continue };
        if let Some(name) = loc_str(&set, r, COL_SLC_NAME, locale) {
            map.insert(id, (name, u32_at(r, order_column).unwrap_or(0)));
        }
    }
    map
}

fn skill_race_class_info_schema() -> Schema {
    let mut s = Schema::new("SkillRaceClassInfo");
    for i in 0..SKILL_RACE_CLASS_INFO_FIELDS {
        s.add_field(SchemaField::new(format!("F{i}"), FieldType::UInt32));
    }
    s
}

/// `SkillRaceClassInfo.dbc` rows by skill line; an unreadable file gives an empty map.
fn load_race_class_info(chain: &mut Chain) -> HashMap<u32, Vec<SrciRow>> {
    let mut map: HashMap<u32, Vec<SrciRow>> = HashMap::new();
    let bytes = match chain.read_file(SKILL_RACE_CLASS_INFO) {
        Ok(b) => b,
        Err(_) => return map,
    };
    let set = match parse(
        &bytes,
        skill_race_class_info_schema(),
        "SkillRaceClassInfo.dbc",
    ) {
        Ok(s) => s,
        Err(_) => return map,
    };
    for r in set.records() {
        let Some(skill) = u32_at(r, COL_SRCI_SKILL_ID) else {
            continue;
        };
        map.entry(skill).or_default().push(SrciRow {
            race_mask: u32_at(r, COL_SRCI_RACE_MASK).unwrap_or(0),
            class_mask: u32_at(r, COL_SRCI_CLASS_MASK).unwrap_or(0),
            row: SkillRaceClass {
                flags: u32_at(r, COL_SRCI_FLAGS).unwrap_or(0),
                min_level: u32_at(r, COL_SRCI_MIN_LEVEL).unwrap_or(0),
                tier_id: u32_at(r, COL_SRCI_TIER_ID).unwrap_or(0),
                cost_index: u32_at(r, COL_SRCI_COST_INDEX).unwrap_or(0),
            },
        });
    }
    map
}

/// Group consecutive `SkillLineAbility.dbc` rows per linkable skill line in raw file order
/// (`SpellTableBuildSkillLineLinkInfo` `0x00812030`). Only the first contiguous run for each
/// skill line is kept, matching `SpellTableGetSkillLineLinkInfo` (`0x008104A0`).
fn build_link_abilities(
    rows: impl IntoIterator<Item = (u32, SkillLineLinkAbility)>,
    mut can_link: impl FnMut(u32) -> bool,
) -> HashMap<u32, Vec<SkillLineLinkAbility>> {
    let mut link_abilities: HashMap<u32, Vec<SkillLineLinkAbility>> = HashMap::new();
    let mut active_link_line: Option<u32> = None;
    let mut last_skill_line: Option<u32> = None;

    for (skill_id, link_row) in rows {
        if last_skill_line == Some(skill_id) {
            if let Some(active) = active_link_line {
                if let Some(run) = link_abilities.get_mut(&active) {
                    run.push(link_row);
                }
            }
        } else {
            last_skill_line = Some(skill_id);
            if can_link(skill_id) && !link_abilities.contains_key(&skill_id) {
                link_abilities.insert(skill_id, vec![link_row]);
                active_link_line = Some(skill_id);
            } else {
                active_link_line = None;
            }
        }
    }

    link_abilities
}

/// Load the joined skill-line catalog off the patch chain.
pub fn load_skill_line_catalog(chain: &mut Chain) -> Result<SkillLineCatalog> {
    let icons = crate::dbc::load_spell_icon_map(chain)?;

    let sl_bytes = chain
        .read_file(SKILL_LINE)
        .context("reading SkillLine.dbc")?;
    // AzerothCore DBCStructure.h::SkillLineEntry: names at 3, descriptions at 20, icon at 37.
    let (columns, description_column, icon_column) = match field_count(&sl_bytes) {
        Some(SKILL_LINE_FIELDS) => (SKILL_LINE_FIELDS, COL_SL_DESC, COL_SL_SPELL_ICON),
        Some(WRATH_SKILL_LINE_FIELDS) => (
            WRATH_SKILL_LINE_FIELDS,
            WRATH_COL_SL_DESC,
            WRATH_COL_SL_SPELL_ICON,
        ),
        Some(columns) => {
            bail!("unsupported SkillLine.dbc layout: {columns} fields (expected 22 or 56)")
        }
        None => bail!("parsing SkillLine.dbc header: truncated field count"),
    };
    let sl_set = parse(
        &sl_bytes,
        skill_line_schema(columns, description_column),
        "SkillLine.dbc",
    )?;
    let locale = chain.locale();
    let has_can_link = columns == WRATH_SKILL_LINE_FIELDS;
    let mut lines: HashMap<u32, SkillLineInfo> = HashMap::new();
    for r in sl_set.records() {
        let Some(id) = u32_at(r, 0) else { continue };
        let name = loc_str(&sl_set, r, COL_SL_NAME, locale).unwrap_or_default();
        let icon = u32_at(r, icon_column)
            .filter(|&i| i != 0)
            .and_then(|i| icons.get(&i).cloned());
        let category_id = u32_at(r, 1).unwrap_or(0);
        let description = loc_str(&sl_set, r, description_column, locale).unwrap_or_default();
        let can_link = has_can_link && u32_at(r, WRATH_COL_SL_CAN_LINK).is_some_and(|v| v != 0);
        lines.insert(
            id,
            SkillLineInfo {
                name,
                category_id,
                icon,
                description,
                can_link,
            },
        );
    }

    let sla_bytes = chain
        .read_file(SKILL_LINE_ABILITY)
        .context("reading SkillLineAbility.dbc")?;
    // The 3.3.5 row retains the two CharacterPoints words at 12/13 after removing Abandonable.
    let (columns, train_points_column) = match field_count(&sla_bytes) {
        Some(SKILL_LINE_ABILITY_FIELDS) => (SKILL_LINE_ABILITY_FIELDS, COL_SLA_REQ_TRAIN_POINTS),
        Some(WRATH_SKILL_LINE_ABILITY_FIELDS) => (
            WRATH_SKILL_LINE_ABILITY_FIELDS,
            WRATH_COL_SLA_REQ_TRAIN_POINTS,
        ),
        Some(columns) => {
            bail!("unsupported SkillLineAbility.dbc layout: {columns} fields (expected 15 or 14)")
        }
        None => bail!("parsing SkillLineAbility.dbc header: truncated field count"),
    };
    let sla_set = parse(
        &sla_bytes,
        skill_line_ability_schema(columns),
        "SkillLineAbility.dbc",
    )?;
    let mut abilities: HashMap<u32, SlaInfo> = HashMap::new();
    let mut sla_rows: HashMap<u32, Vec<SlaRow>> = HashMap::new();
    let mut line_abilities: HashMap<(u32, u32), LineAbility> = HashMap::new();
    let mut raw_link_rows: Vec<(u32, SkillLineLinkAbility)> = Vec::new();
    for r in sla_set.records() {
        if let (Some(skill_id), Some(spell_id)) =
            (u32_at(r, COL_SLA_SKILL_ID), u32_at(r, COL_SLA_SPELL_ID))
        {
            let forward_spell_id = u32_at(r, COL_SLA_FORWARD_SPELL).unwrap_or(0);
            let col = |c| u32_at(r, c).unwrap_or(0);
            let race_mask = col(COL_SLA_RACE_MASK);
            let class_mask = col(COL_SLA_CLASS_MASK);
            let trivial_low = col(COL_SLA_TRIVIAL_LOW);
            let trivial_high = col(COL_SLA_TRIVIAL_HIGH);
            let info = SlaInfo {
                skill_id,
                req_skill_value: col(COL_SLA_REQ_SKILL_VALUE),
                forward_spell_id,
                trivial_low,
                trivial_high,
            };
            sla_rows.entry(spell_id).or_default().push(SlaRow {
                info,
                race_mask,
                class_mask,
                not_race: col(COL_SLA_NOT_RACE) != 0,
                not_class: col(COL_SLA_NOT_CLASS) != 0,
                any: false,
            });
            line_abilities
                .entry((skill_id, spell_id))
                .or_insert(LineAbility {
                    superseded_by: forward_spell_id,
                    train_points: u32_at(r, train_points_column).unwrap_or(0),
                });
            raw_link_rows.push((
                skill_id,
                SkillLineLinkAbility {
                    spell_id,
                    race_mask,
                    class_mask,
                    trivial_low,
                    trivial_high,
                },
            ));
            // The first row in file order holds the rank link.
            let slot = abilities.entry(spell_id).or_insert(info);
            // Except the rank link: the first non-zero across the rows, as vmangos scans them all.
            if slot.forward_spell_id == 0 {
                slot.forward_spell_id = forward_spell_id;
            }
        }
    }
    let link_abilities = build_link_abilities(raw_link_rows, |id| {
        lines.get(&id).is_some_and(|l| l.can_link)
    });
    let rank_prev = abilities
        .iter()
        .filter(|(_, a)| a.forward_spell_id != 0)
        .map(|(&spell, a)| (a.forward_spell_id, spell))
        .collect();

    let race_class = load_race_class_info(chain);
    let categories = load_categories(chain);

    Ok(SkillLineCatalog {
        lines,
        sla_rows,
        abilities,
        line_abilities,
        link_abilities,
        categories,
        race_class,
        rank_prev,
    })
}

#[cfg(test)]
mod tests;
