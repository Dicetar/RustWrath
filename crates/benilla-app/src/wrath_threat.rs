//! The 12340 threat lists and the per-target map the threat natives read, fed by the four threat
//! messages ([`benilla_protocol_wrath::gameplay::threat`]).
//!
//! The model is the client's, from `wowdecomp-reference` (pin `e67b6ffef2`),
//! `WoW/Source/Object/ObjectClient/Unit_C.cpp` and `WoW/Source/Ui/GameUI.cpp`:
//!
//! * each unit holds `m_threats` (one entry per victim: `m_status`, `m_percent`, `m_threat`) and
//!   `m_highestThreatGuid`;
//! * `CGGameUI::s_threatMap` maps a victim to the units whose lists hold it, which
//!   `UnitThreatSituation(unit)` folds through `ComputeMaxThreatLevel` (`0x519d50`);
//! * `Script_SendUniqueSignal` (`ScriptEvents.cpp:209`) queues one `(guid, event)` pair per frame.
//!   Here each signal stamps the guid with the next value of one monotonic counter, so a reader
//!   that remembers the last counter it saw fires every signal since, once per frame
//!   ([`WrathThreat::signals_since`]).
//!
//! Entry status is the client's 1..4: 1 below the top's threat, 2 at or over it without being the
//! top, 3 the top with someone else at status 2 ("insecurely tanking"), 4 the top alone ("securely
//! tanking"). The Lua natives answer `status - 1`.
//!
//! The active player's transitions also queue [`ThreatCue`]s, the presentation side effects the
//! client runs inline: the two sounds (`SI2::PlayUISound` 15262/15263), the world-text warning
//! (`AddWorldThreatUpdateText`) and the threat tutorial (`ThreatMapAdd`'s `TriggerTutorial(53)`).
//! [`crate::wrath_threat_presentation`] applies their gates and plays them.
//!
//! Not modelled: the tooltip refresh (`UnitTooltipUpdate`).

use std::collections::{BTreeMap, BTreeSet, VecDeque};

use benilla_protocol_wrath::gameplay::threat::{ThreatList, ThreatRemove};
use bevy::ecs::system::SystemParam;
use bevy::prelude::*;

/// One decoded threat message, as the IO thread hands it to the drain.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ThreatPacket {
    /// `SMSG_HIGHEST_THREAT_UPDATE` (`new_top` set) or `SMSG_THREAT_UPDATE`.
    Update(Box<ThreatList>),
    /// `SMSG_THREAT_REMOVE`.
    Remove(ThreatRemove),
    /// `SMSG_THREAT_CLEAR`: the unit whose list emptied.
    Clear(u64),
}

impl ThreatPacket {
    /// The unit whose list the message edits.
    pub(crate) fn unit(&self) -> u64 {
        match self {
            Self::Update(list) => list.unit,
            Self::Remove(remove) => remove.unit,
            Self::Clear(unit) => *unit,
        }
    }
}

/// `UnitThreat`: one victim's row in a unit's list.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) struct ThreatEntry {
    /// 1..4, see the module docs.
    pub status: u8,
    /// `m_percent`: the victim's threat as a percentage of the top's, capped at 250, or 255 for a
    /// fresh entry no update has scaled yet (`CreateThreatEntry`, `0x7416f0`).
    pub percent: u8,
    /// `m_threat`: the wire value, threat times 100, read as the client's signed `int32`.
    pub threat: i32,
}

impl ThreatEntry {
    const FRESH: Self = Self {
        status: 1,
        percent: 0xFF,
        threat: 0,
    };
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
struct UnitThreat {
    /// `m_highestThreatGuid`; 0 when none.
    highest: u64,
    entries: BTreeMap<u64, ThreatEntry>,
    /// `m_clientFlags & 0x8`: the active player's entry was just created
    /// (`CreateThreatEntry`, `0x7416f0`), so its first status change shows no world text. The
    /// first rescale of the player's entry, or a status pass with the player on top, clears it.
    player_fresh: bool,
}

/// `SI2::PlayUISound` kit on the active player's 1 to 2 (`UpdateThreatEntry`, `0x71c3b0`).
pub(crate) const SOUND_OVER_THREAT: u32 = 15262;
/// `SI2::PlayUISound` kit on a change of the active player's 3 or 4 as the top
/// (`UpdateThreatStatus`, `0x737620`).
pub(crate) const SOUND_TOP_STATUS: u32 = 15263;

/// How many cues the owner keeps for a reader that falls behind; the presentation reads every
/// frame, so only a burst within one frame could reach it.
const CUE_CAPACITY: usize = 64;

/// A presentation side effect of the active player's threat, queued where the client runs it
/// inline. The cue carries no gate: [`crate::wrath_threat_presentation`] reads the CVars and the
/// warning gate when it plays it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum ThreatCue {
    /// `ThreatMapAdd` (`0x52b370`) put the active player on a list: tutorial 53 when the warning
    /// is enabled and the player is level 14 or above.
    PlayerListed,
    /// `SI2::PlayUISound(kit)` under `threatPlaySounds`.
    Sound(u32),
    /// `AddWorldThreatUpdateText(old, new)` on `unit`, the mob whose list changed.
    WorldText { unit: u64, old: u8, new: u8 },
}

/// `CalculateThreat` (`0x7374c0`) for one victim on one unit, before the range scaling of the
/// percent, which needs positions ([`Self::scaled_percent`]).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) struct ThreatReading {
    /// 0 when the victim is not on the list; otherwise 1..4, or 1 for a listed victim while the
    /// unit has no top.
    pub status: u8,
    /// Whether the victim is the unit's top.
    pub top: bool,
    pub raw_percent: u8,
    pub threat: i32,
}

impl ThreatReading {
    /// `CalculateThreat`'s float percent: 100 for the top, otherwise the raw percent times
    /// `1/1.1` inside the unit's melee range or `1/1.3` outside it (`0x737560`-`0x7375a4`). A
    /// reading with no top has 0.
    pub(crate) fn scaled_percent(&self, in_melee_range: bool) -> f32 {
        // A reading with no top or no entry carries a raw percent of 0, so it scales to 0.
        if self.top {
            100.0
        } else if in_melee_range {
            f32::from(self.raw_percent) * 0.909_090_9
        } else {
            f32::from(self.raw_percent) * 0.769_230_8
        }
    }
}

/// Every unit's threat list in the current world scope, with the signals they raised.
#[derive(Clone, Debug, Default)]
pub struct WrathThreat {
    units: BTreeMap<u64, UnitThreat>,
    /// `s_threatMap`: victim → the units whose lists hold it.
    victims: BTreeMap<u64, BTreeSet<u64>>,
    /// The counter the signals are stamped from. Never reset, so a reader's memo stays valid
    /// across a scope clear.
    counter: u64,
    /// `UNIT_THREAT_SITUATION_UPDATE` per victim guid: the counter at its last signal.
    situation: BTreeMap<u64, u64>,
    /// `UNIT_THREAT_LIST_UPDATE` per unit guid: the counter at its last signal.
    list: BTreeMap<u64, u64>,
    /// `ClntObjMgrGetActivePlayer()` for the message being applied; 0 for none.
    active_player: u64,
    /// The active player's cues, stamped from [`Self::counter`], oldest first.
    cues: VecDeque<(u64, ThreatCue)>,
}

/// One of the two threat events, as [`WrathThreat::signals_since`] reports it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum ThreatSignal {
    Situation,
    List,
}

impl WrathThreat {
    fn signal_situation(&mut self, guid: u64) {
        self.counter += 1;
        self.situation.insert(guid, self.counter);
    }

    fn signal_list(&mut self, guid: u64) {
        self.counter += 1;
        self.list.insert(guid, self.counter);
    }

    fn cue(&mut self, cue: ThreatCue) {
        self.counter += 1;
        if self.cues.len() == CUE_CAPACITY {
            self.cues.pop_front();
        }
        self.cues.push_back((self.counter, cue));
    }

    /// The cues queued after the reader's memo `seen`, oldest first.
    pub(crate) fn cues_since(&self, seen: u64) -> impl Iterator<Item = ThreatCue> + '_ {
        self.cues
            .iter()
            .filter(move |&&(at, _)| at > seen)
            .map(|&(_, cue)| cue)
    }

    fn is_active_player(&self, guid: u64) -> bool {
        guid != 0 && guid == self.active_player
    }

    /// The counter now; a reader stores it after firing what [`Self::signals_since`] gave it.
    pub(crate) fn counter(&self) -> u64 {
        self.counter
    }

    /// Every signal stamped after the reader's memo `seen`, in the order raised: each guid once
    /// per event, at its latest stamp, as the client's unique-signal queue holds it.
    pub(crate) fn signals_since(&self, seen: u64) -> Vec<(u64, ThreatSignal)> {
        let mut out: Vec<(u64, u64, ThreatSignal)> = self
            .situation
            .iter()
            .filter(|&(_, &at)| at > seen)
            .map(|(&guid, &at)| (at, guid, ThreatSignal::Situation))
            .chain(
                self.list
                    .iter()
                    .filter(|&(_, &at)| at > seen)
                    .map(|(&guid, &at)| (at, guid, ThreatSignal::List)),
            )
            .collect();
        out.sort_unstable_by_key(|&(at, ..)| at);
        out.into_iter()
            .map(|(_, guid, signal)| (guid, signal))
            .collect()
    }

    /// `CreateThreatEntry` (`0x7416f0`), with `ThreatMapAdd` (`0x52b370`).
    fn create_entry(&mut self, unit: u64, victim: u64) {
        let player = self.is_active_player(victim);
        let list = self.units.entry(unit).or_default();
        if list.entries.contains_key(&victim) {
            return;
        }
        list.entries.insert(victim, ThreatEntry::FRESH);
        if player {
            list.player_fresh = true;
        }
        self.victims.entry(victim).or_default().insert(unit);
        if player {
            self.cue(ThreatCue::PlayerListed);
        }
    }

    /// `ThreatMapRemove` (`0x52a160`).
    fn unmap(&mut self, unit: u64, victim: u64) {
        if let Some(units) = self.victims.get_mut(&victim) {
            units.remove(&unit);
            if units.is_empty() {
                self.victims.remove(&victim);
            }
        }
    }

    /// `UpdateThreatEntry` (`0x71c3b0`): rescale one non-top entry against the top's threat;
    /// true when its status changed.
    fn update_entry(&mut self, unit: u64, victim: u64, highest_threat: i32) -> bool {
        let player = self.is_active_player(victim);
        let Some(list) = self.units.get_mut(&unit) else {
            return false;
        };
        let fresh = list.player_fresh;
        let Some(entry) = list.entries.get_mut(&victim) else {
            return false;
        };
        let percent = if highest_threat == 0 {
            100
        } else if entry.threat <= 0 {
            0
        } else {
            let scaled = 100i64 * i64::from(entry.threat) / i64::from(highest_threat);
            // A negative top makes the quotient negative; the client's byte cast is only ever
            // fed the capped non-negative range in practice, so clamp both ends.
            scaled.clamp(0, 250) as u8
        };
        if percent == entry.percent {
            return false;
        }
        entry.percent = percent;
        let status = if percent < 100 { 1 } else { 2 };
        let old = entry.status;
        entry.status = status;
        // A rescale clears the fresh flag whether or not the status moved (the tail of
        // `UpdateThreatEntry`).
        if player {
            list.player_fresh = false;
        }
        if status == old {
            return false;
        }
        if player {
            if status == 2 && old == 1 {
                self.cue(ThreatCue::Sound(SOUND_OVER_THREAT));
            }
            if !fresh {
                self.cue(ThreatCue::WorldText {
                    unit,
                    old,
                    new: status,
                });
            }
        }
        self.signal_situation(victim);
        true
    }

    /// `UpdateThreatStatus` (`0x737620`): the top's 3 or 4.
    fn update_status(&mut self, unit: u64) {
        let player_guid = self.active_player;
        let Some(list) = self.units.get_mut(&unit) else {
            return;
        };
        let highest = list.highest;
        let player = highest != 0 && highest == player_guid;
        let fresh = list.player_fresh;
        let contested = list
            .entries
            .iter()
            .any(|(&victim, entry)| victim != highest && entry.status == 2);
        let Some(top) = list.entries.get_mut(&highest) else {
            return;
        };
        let status = if contested { 3 } else { 4 };
        let old = top.status;
        top.status = status;
        if player {
            list.player_fresh = false;
        }
        if old == status {
            return;
        }
        if player && !fresh {
            self.cue(ThreatCue::WorldText {
                unit,
                old,
                new: status,
            });
            self.cue(ThreatCue::Sound(SOUND_TOP_STATUS));
        }
        self.signal_situation(highest);
    }

    /// `CGUnit_C::UpdateThreat` (`0x7417a0`) for `SMSG_HIGHEST_THREAT_UPDATE` (with `new_top`) and
    /// `SMSG_THREAT_UPDATE` (without). The caller drops a message whose unit the object manager
    /// does not hold, as `Packet_ThreatUpdate` (`0x741c90`) does.
    pub(crate) fn apply_update(&mut self, update: &ThreatList) {
        let unit = update.unit;
        let highest_form = update.new_top.is_some();
        let mut top_in_list = highest_form;
        if let Some(top) = update.new_top {
            self.units.entry(unit).or_default().highest = top;
            if top != 0 {
                self.create_entry(unit, top);
            }
        }
        let highest = self.units.get(&unit).map_or(0, |list| list.highest);
        for row in &update.entries {
            self.create_entry(unit, row.victim);
            if let Some(entry) = self
                .units
                .get_mut(&unit)
                .and_then(|list| list.entries.get_mut(&row.victim))
            {
                entry.threat = row.threat as i32;
            }
            if row.victim == highest {
                top_in_list = true;
            }
        }
        let highest_threat = self
            .units
            .get(&unit)
            .filter(|list| list.highest != 0)
            .and_then(|list| list.entries.get(&list.highest))
            .map(|top| top.threat);
        let mut changed = false;
        if let Some(highest_threat) = highest_threat {
            // With the top in this message every entry is rescaled; otherwise only the rows sent.
            let victims: Vec<u64> = if top_in_list {
                self.units
                    .get(&unit)
                    .map(|list| list.entries.keys().copied().collect())
                    .unwrap_or_default()
            } else {
                update.entries.iter().map(|row| row.victim).collect()
            };
            for victim in victims {
                if victim != highest && self.update_entry(unit, victim, highest_threat) {
                    changed = true;
                }
            }
        }
        if highest_form || changed {
            self.update_status(unit);
        }
        self.signal_list(unit);
    }

    /// `CGUnit_C::RemoveThreat` (`0x737750`) for `SMSG_THREAT_REMOVE`.
    pub(crate) fn apply_remove(&mut self, remove: ThreatRemove) {
        let (unit, victim) = (remove.unit, remove.victim);
        let Some(list) = self.units.get_mut(&unit) else {
            return;
        };
        let Some(entry) = list.entries.remove(&victim) else {
            return;
        };
        let mut update = false;
        if victim == list.highest {
            list.highest = 0;
        } else if entry.status > 1 {
            update = true;
        }
        self.unmap(unit, victim);
        self.signal_situation(victim);
        if update {
            self.update_status(unit);
        }
        self.signal_list(unit);
    }

    /// `CGUnit_C::ClearThreatList` (`0x7345c0`): `SMSG_THREAT_CLEAR`, and the teardown of a unit
    /// that leaves the object manager (`Unit_C.cpp:10519`). A unit with no entries signals
    /// nothing.
    pub(crate) fn clear_unit(&mut self, unit: u64) {
        let Some(list) = self.units.remove(&unit) else {
            return;
        };
        if list.entries.is_empty() {
            return;
        }
        for &victim in list.entries.keys() {
            self.signal_situation(victim);
            self.unmap(unit, victim);
        }
        self.signal_list(unit);
    }

    /// Apply one message, as its `Packet_*` handler does. `active_player` is the session's own guid
    /// (`ClntObjMgrGetActivePlayer`), whose transitions queue [`ThreatCue`]s.
    pub(crate) fn apply(&mut self, packet: &ThreatPacket, active_player: u64) {
        self.active_player = active_player;
        match packet {
            ThreatPacket::Update(list) => self.apply_update(list),
            ThreatPacket::Remove(remove) => self.apply_remove(*remove),
            ThreatPacket::Clear(unit) => self.clear_unit(*unit),
        }
    }

    /// Every list ends with its world scope: each unit is torn down, so each clears as it goes.
    pub(crate) fn clear(&mut self) {
        let units: Vec<u64> = self.units.keys().copied().collect();
        for unit in units {
            self.clear_unit(unit);
        }
    }

    /// `CalculateThreat` (`0x7374c0`) of `victim` on `unit`'s list; `None` when the object manager
    /// holds no list for `unit` (an empty answer to the natives).
    pub(crate) fn reading(&self, unit: u64, victim: u64) -> Option<ThreatReading> {
        let list = self.units.get(&unit)?;
        let entry = list.entries.get(&victim);
        Some(match entry {
            Some(entry) if list.highest != 0 => ThreatReading {
                status: entry.status,
                top: victim == list.highest,
                raw_percent: entry.percent,
                threat: entry.threat,
            },
            _ => ThreatReading {
                status: u8::from(entry.is_some()),
                top: false,
                raw_percent: 0,
                threat: 0,
            },
        })
    }

    /// `CGUnit_C::GetThreatSituation` (`0x52a1a0`) through `ComputeMaxThreatLevel`: the highest
    /// status `victim` holds on any list, where a 3 anywhere beats a 4 (one contested list makes
    /// the victim insecure). 0 when it is on none.
    pub(crate) fn situation(&self, victim: u64) -> u8 {
        let Some(units) = self.victims.get(&victim) else {
            return 0;
        };
        let mut low = 0u8;
        let mut tanking: Option<u8> = None;
        for &unit in units {
            let status = self.reading(unit, victim).map_or(0, |r| r.status);
            match status {
                0..=2 => low = low.max(status),
                3 => tanking = Some(3),
                _ => {
                    tanking.get_or_insert(4);
                }
            }
        }
        tanking.unwrap_or(low)
    }
}

/// `CGUnit::GetMeleeRange` (`0x4f5f40`): both combat reaches plus 4/3, at least 5 yards.
fn melee_range(a_reach: f32, b_reach: f32) -> f32 {
    (a_reach + b_reach + 1.333_333_4).max(5.0)
}

/// The threat natives' reads, lent to the script host: the threat lists, and the two units'
/// reaches and positions for the detailed percent's range test.
#[derive(SystemParam)]
pub(crate) struct ThreatQueries<'w, 's> {
    world: Option<Res<'w, crate::wrath::WrathWorldView>>,
    index: Option<Res<'w, crate::net::GuidIndex>>,
    units: Query<'w, 's, (&'static crate::net::ObjectStore, &'static Transform)>,
    warning: Option<Res<'w, crate::wrath_threat_presentation::ThreatWarning>>,
}

impl ThreatQueries<'_, '_> {
    /// `Script_IsThreatWarningEnabled` (`0x517d30`): the warning gate; `None` with no gate owner.
    pub(crate) fn warning_enabled(&self) -> Option<bool> {
        self.warning.as_deref().map(|warning| warning.enabled())
    }

    fn threat(&self) -> Option<&WrathThreat> {
        let world = self.world.as_deref()?;
        (world.phase == Some(benilla_protocol_wrath::session::Phase::InWorld))
            .then_some(&world.threat)
    }

    /// `CGUnit_C::GetThreatSituation` (`0x52a1a0`).
    pub(crate) fn situation(&self, victim: u64) -> Option<u8> {
        self.threat().map(|threat| threat.situation(victim))
    }

    /// `CalculateThreat` (`0x7374c0`) of `victim` on `unit`'s list, with the percent scaled by
    /// whether `victim` stands inside `unit`'s melee range.
    pub(crate) fn reading(
        &self,
        victim: u64,
        unit: u64,
    ) -> Option<benilla_ui::script::WrathThreatReading> {
        let reading = self.threat()?.reading(unit, victim)?;
        let in_melee_range = !reading.top && self.in_melee_range(unit, victim);
        Some(benilla_ui::script::WrathThreatReading {
            status: reading.status,
            tanking: reading.top,
            scaled_percent: reading.scaled_percent(in_melee_range),
            raw_percent: reading.raw_percent,
            threat: reading.threat,
        })
    }

    /// `range * range >= GetDistanceToPos` (`0x737573`-`0x73758a`), centre to centre. A victim the
    /// object manager does not hold reads as outside, as the client's null unit does.
    fn in_melee_range(&self, unit: u64, victim: u64) -> bool {
        let Some(index) = self.index.as_deref() else {
            return false;
        };
        let place = |guid: u64| {
            index
                .0
                .get(&guid)
                .and_then(|&entity| self.units.get(entity).ok())
        };
        let (Some((unit_store, unit_at)), Some((victim_store, victim_at))) =
            (place(unit), place(victim))
        else {
            return false;
        };
        let range = melee_range(
            unit_store.0.unit_combat_reach(),
            victim_store.0.unit_combat_reach(),
        );
        range * range >= unit_at.translation.distance_squared(victim_at.translation)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use benilla_protocol_wrath::gameplay::threat::ThreatEntry as Row;

    const MOB: u64 = 0xF130_0000_0000_0042;
    const OTHER_MOB: u64 = 0xF130_0000_0000_0043;
    const TANK: u64 = 0x101;
    const DPS: u64 = 0x202;

    fn rows(rows: &[(u64, u32)]) -> Vec<Row> {
        rows.iter()
            .map(|&(victim, threat)| Row { victim, threat })
            .collect()
    }

    fn highest(unit: u64, top: u64, list: &[(u64, u32)]) -> ThreatList {
        ThreatList {
            unit,
            new_top: Some(top),
            entries: rows(list),
        }
    }

    #[test]
    fn statuses_follow_the_clients_four_states() {
        let mut threat = WrathThreat::default();
        threat.apply_update(&highest(MOB, TANK, &[(TANK, 10_000), (DPS, 5_000)]));
        // Tank alone at the top: securely tanking; the dps is below 100 %.
        assert_eq!(threat.situation(TANK), 4);
        assert_eq!(threat.situation(DPS), 1);
        let dps = threat.reading(MOB, DPS).unwrap();
        assert_eq!((dps.status, dps.raw_percent, dps.threat), (1, 50, 5_000));
        assert!((dps.scaled_percent(true) - 45.454_544).abs() < 1e-3);
        assert!((dps.scaled_percent(false) - 38.461_54).abs() < 1e-3);
        let tank = threat.reading(MOB, TANK).unwrap();
        assert!(tank.top);
        assert_eq!(tank.scaled_percent(false), 100.0);

        // The dps passes the tank without pulling: over threat (2), the tank insecure (3).
        threat.apply_update(&ThreatList {
            unit: MOB,
            new_top: None,
            entries: rows(&[(DPS, 11_000)]),
        });
        assert_eq!(threat.situation(DPS), 2);
        assert_eq!(threat.situation(TANK), 3);
        assert_eq!(threat.reading(MOB, DPS).unwrap().raw_percent, 110);

        // The dps leaves the list: the tank is secure again.
        threat.apply_remove(ThreatRemove {
            unit: MOB,
            victim: DPS,
        });
        assert_eq!(threat.situation(DPS), 0);
        assert_eq!(threat.situation(TANK), 4);
        assert!(threat.reading(MOB, DPS).unwrap().status == 0);
    }

    #[test]
    fn one_contested_list_makes_a_tank_insecure_across_mobs() {
        let mut threat = WrathThreat::default();
        threat.apply_update(&highest(MOB, TANK, &[(TANK, 10_000)]));
        threat.apply_update(&highest(OTHER_MOB, TANK, &[(TANK, 10_000), (DPS, 12_000)]));
        assert_eq!(threat.situation(TANK), 3);
        assert_eq!(threat.situation(DPS), 2);
    }

    #[test]
    fn signals_fire_once_per_change_and_clear_tears_everything_down() {
        use ThreatSignal::{List, Situation};
        let mut threat = WrathThreat::default();
        threat.apply_update(&highest(MOB, TANK, &[(TANK, 10_000), (DPS, 5_000)]));
        // The tank's status moved to 4; the dps stayed at 1; the unit signals its list last.
        assert_eq!(
            threat.signals_since(0),
            vec![(TANK, Situation), (MOB, List)]
        );

        // Same numbers again: only the list signals.
        let seen = threat.counter();
        threat.apply_update(&ThreatList {
            unit: MOB,
            new_top: None,
            entries: rows(&[(DPS, 5_000)]),
        });
        assert_eq!(threat.signals_since(seen), vec![(MOB, List)]);

        let seen = threat.counter();
        threat.clear();
        assert_eq!(threat.situation(TANK), 0);
        assert!(threat.reading(MOB, TANK).is_none());
        let mut cleared = threat.signals_since(seen);
        cleared.sort_unstable_by_key(|&(guid, _)| guid);
        assert_eq!(
            cleared,
            vec![(TANK, Situation), (DPS, Situation), (MOB, List)]
        );
        assert!(threat.signals_since(threat.counter()).is_empty());
    }

    /// The active player's transitions queue the client's inline side effects: tutorial 53's
    /// listing, 15262 on 1 to 2, 15263 and world text on a change as the top, and no world text
    /// for the first change of a fresh entry (`m_clientFlags & 0x8`).
    #[test]
    fn the_players_transitions_queue_sounds_text_and_the_tutorial() {
        use ThreatCue::{PlayerListed, Sound, WorldText};
        let player = DPS;
        let mut threat = WrathThreat::default();
        let cues_after = |threat: &mut WrathThreat, packet: ThreatPacket| {
            let seen = threat.counter();
            threat.apply(&packet, player);
            threat.cues_since(seen).collect::<Vec<_>>()
        };
        let update = |unit, top, list: &[(u64, u32)]| {
            ThreatPacket::Update(Box::new(ThreatList {
                unit,
                new_top: top,
                entries: rows(list),
            }))
        };

        // Listed below the tank: the listing only; the first rescale keeps status 1.
        assert_eq!(
            cues_after(
                &mut threat,
                update(MOB, Some(TANK), &[(TANK, 10_000), (DPS, 5_000)])
            ),
            vec![PlayerListed]
        );
        // Over the tank without pulling: the sound and the text.
        assert_eq!(
            cues_after(&mut threat, update(MOB, None, &[(DPS, 11_000)])),
            vec![
                Sound(SOUND_OVER_THREAT),
                WorldText {
                    unit: MOB,
                    old: 1,
                    new: 2
                }
            ]
        );
        // Pulled: the player is the top alone, 2 to 4.
        assert_eq!(
            cues_after(
                &mut threat,
                update(MOB, Some(DPS), &[(DPS, 12_000), (TANK, 11_000)])
            ),
            vec![
                WorldText {
                    unit: MOB,
                    old: 2,
                    new: 4
                },
                Sound(SOUND_TOP_STATUS)
            ]
        );
        // A fresh entry that lands over the top at once sounds, but shows no text.
        assert_eq!(
            cues_after(
                &mut threat,
                update(OTHER_MOB, Some(TANK), &[(TANK, 10_000), (DPS, 12_000)])
            ),
            vec![PlayerListed, Sound(SOUND_OVER_THREAT)]
        );
        // The tank climbs over the player: the player's top is contested, 4 to 3. The tank's own
        // 1 to 2 queues nothing; it is not the active player.
        assert_eq!(
            cues_after(&mut threat, update(MOB, None, &[(TANK, 30_000)])),
            vec![
                WorldText {
                    unit: MOB,
                    old: 4,
                    new: 3
                },
                Sound(SOUND_TOP_STATUS)
            ]
        );
    }

    #[test]
    fn a_listed_victim_without_a_top_reads_status_one() {
        let mut threat = WrathThreat::default();
        threat.apply_update(&ThreatList {
            unit: MOB,
            new_top: None,
            entries: rows(&[(DPS, 5_000)]),
        });
        let reading = threat.reading(MOB, DPS).unwrap();
        assert_eq!(
            (reading.status, reading.raw_percent, reading.threat),
            (1, 0, 0)
        );
        // Status 1 is the natives' 0, which `UnitThreatSituation` still answers.
        assert_eq!(threat.situation(DPS), 1);
    }
}
