//! The self-seat probe: from each world entry until our own character is seated in the UI, it
//! appends every change along the seat chain to `Logs/self-seat.log`. The chain runs session
//! phase → the Wrath view's own entity → `SelfGuid` → the ECS entity tagged `SelfPlayer` →
//! the in-game VM's `"player"` push. An "empty character" login (the roster stand-in at level 0,
//! no avatar, `Release Spirit` over a live character) then shows the first link that never
//! formed, which the bounded interaction diagnostics evict before anyone reads them.
//!
//! Diagnostic only: it reads state, never writes it. One line per change, plus one verdict line
//! per world entry (`seated`, or `NOT SEATED` after [`GIVE_UP_MS`]).

use std::sync::Mutex;

use benilla_ui::script::{UiScript, VmKind};
use bevy::prelude::*;

use crate::net::{GuidIndex, ObjectStore, SelfGuid, SelfPlayer};
use crate::wrath::WrathWorldView;

/// How long a world entry may go unseated before the probe writes its verdict and stops.
const GIVE_UP_MS: u64 = 30_000;

/// Everything the probe compares, one frame's view of the seat chain.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub(crate) struct SeatSnapshot {
    pub scope: (u64, u64),
    pub phase: String,
    pub player_guid: u64,
    pub view_entered: bool,
    /// The view holds our own entity, and the level its descriptor carried.
    pub view_self: bool,
    pub view_level: Option<u32>,
    pub self_guid: Option<u64>,
    pub index_has_self: bool,
    pub indexed_is_tagged: bool,
    pub tagged_entities: usize,
    pub ecs_level: Option<u32>,
    pub vm: Option<(u64, &'static str)>,
    pub ui_player_exists: Option<bool>,
    pub ui_player_level: Option<u32>,
    pub ui_player_health: Option<u32>,
}

impl SeatSnapshot {
    /// Seated: the in-game VM's `"player"` is the live unit, not the roster stand-in.
    pub(crate) fn seated(&self) -> bool {
        matches!(self.vm, Some((_, "InGame")))
            && self.ui_player_exists == Some(true)
            && self.ui_player_level.is_some_and(|level| level > 0)
    }

    /// A world entry is being watched while the session is past character selection.
    fn watched(&self) -> bool {
        matches!(
            self.phase.as_str(),
            "EnteringWorld" | "InWorld" | "TransferPending" | "Loading"
        )
    }

    fn line(&self) -> String {
        let opt = |v: Option<u32>| v.map_or("-".to_string(), |v| v.to_string());
        format!(
            "scope e{}/g{} phase={} guid={:#x} entered={} view_self={} view_level={} \
             self_guid={} index={} tagged={} self_entities={} ecs_level={} vm={} \
             ui_player={} ui_level={} ui_health={}",
            self.scope.0,
            self.scope.1,
            self.phase,
            self.player_guid,
            self.view_entered,
            self.view_self,
            opt(self.view_level),
            self.self_guid
                .map_or("-".to_string(), |g| format!("{g:#x}")),
            self.index_has_self,
            self.indexed_is_tagged,
            self.tagged_entities,
            opt(self.ecs_level),
            self.vm
                .map_or("-".to_string(), |(id, kind)| format!("{kind}#{id}")),
            self.ui_player_exists
                .map_or("-".to_string(), |e| if e { "live" } else { "stand-in" }
                    .to_string()),
            opt(self.ui_player_level),
            opt(self.ui_player_health),
        )
    }
}

/// Which world entry is watched, since when, and what was last written for it.
#[derive(Debug, Default)]
pub(crate) struct SeatTracker {
    /// The player guid and scope of the entry being watched, and its start in ms.
    entry: Option<((u64, (u64, u64)), u64)>,
    last: Option<SeatSnapshot>,
    done: bool,
}

impl SeatTracker {
    /// The lines `snapshot` adds at `now_ms`: a new entry's first line, each change, and one
    /// verdict. Nothing once the verdict is written, until the next entry.
    pub(crate) fn observe(&mut self, snapshot: &SeatSnapshot, now_ms: u64) -> Vec<String> {
        let mut lines = Vec::new();
        if !snapshot.watched() {
            if self.entry.is_some() && !self.done {
                if let Some(last) = &self.last {
                    lines.push(format!("left the world unseated; last: {}", last.line()));
                }
            }
            *self = Self::default();
            return lines;
        }
        let key = (snapshot.player_guid, snapshot.scope);
        // A new session epoch or world generation is a new entry, as is our guid arriving.
        if self.entry.map(|(k, _)| k) != Some(key) {
            let carried = self.entry.is_some() && !self.done;
            self.entry = Some((key, now_ms));
            self.last = None;
            self.done = false;
            if carried {
                lines.push("new scope before the seat formed".to_string());
            }
        }
        if self.done {
            return lines;
        }
        let start = self.entry.map_or(now_ms, |(_, start)| start);
        let elapsed = now_ms.saturating_sub(start);
        if self.last.as_ref() != Some(snapshot) {
            lines.push(format!("+{elapsed}ms {}", snapshot.line()));
            self.last = Some(snapshot.clone());
        }
        if snapshot.seated() {
            lines.push(format!("+{elapsed}ms seated"));
            self.done = true;
        } else if elapsed >= GIVE_UP_MS {
            lines.push(format!(
                "+{elapsed}ms NOT SEATED after {}s: {}",
                GIVE_UP_MS / 1000,
                snapshot.line()
            ));
            self.done = true;
        }
        lines
    }
}

static TRACKER: Mutex<Option<SeatTracker>> = Mutex::new(None);

/// One frame's snapshot of the seat chain, read without changing anything.
fn snapshot(world: &mut World) -> Option<SeatSnapshot> {
    let view = world.get_resource::<WrathWorldView>()?;
    let player_guid = view.player_guid;
    let own = view.entities.get(&player_guid);
    let mut snap = SeatSnapshot {
        scope: (view.session_epoch, view.world_generation),
        phase: view
            .phase
            .map_or("None".to_string(), |phase| format!("{phase:?}")),
        player_guid,
        view_entered: view.entered_world,
        view_self: own.is_some(),
        view_level: own.and_then(|entity| entity.level),
        self_guid: world.get_resource::<SelfGuid>().and_then(|g| g.0),
        ..Default::default()
    };
    let indexed = world
        .get_resource::<GuidIndex>()
        .and_then(|index| index.0.get(&player_guid).copied());
    snap.index_has_self = indexed.is_some();
    if let Some(entity) = indexed.filter(|&e| world.get_entity(e).is_ok()) {
        snap.indexed_is_tagged = world.get::<SelfPlayer>(entity).is_some();
        snap.ecs_level = world
            .get::<ObjectStore>(entity)
            .and_then(|store| store.0.unit_level());
    }
    snap.tagged_entities = world
        .query_filtered::<(), With<SelfPlayer>>()
        .iter(world)
        .count();
    if let Some(script) = world.get_non_send_resource::<UiScript>() {
        let kind = match script.vm_kind() {
            VmKind::InGame => "InGame",
            VmKind::Glue => "Glue",
        };
        snap.vm = Some((script.session(), kind));
        let player = script.unit_view("player");
        snap.ui_player_exists = player.as_ref().map(|p| p.exists);
        snap.ui_player_level = player.as_ref().map(|p| p.level);
        snap.ui_player_health = player.as_ref().map(|p| p.health);
    }
    Some(snap)
}

fn now_ms() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |d| d.as_millis() as u64)
}

/// Observe this frame and append any new lines to `Logs/self-seat.log`.
///
/// A few times a second, not each frame: counting the tagged entities builds a query over every
/// archetype in the world, 1.2 % of the main thread at one a frame.
pub(crate) fn observe(world: &mut World) {
    const EVERY_MS: u64 = 250;
    let now = now_ms();
    if now.saturating_sub(crate::live::var("self_seat_probe.at", 0_u64)) < EVERY_MS {
        return;
    }
    crate::live::set_var("self_seat_probe.at", now);
    let Some(snap) = snapshot(world) else {
        return;
    };
    let lines = {
        let Ok(mut tracker) = TRACKER.lock() else {
            return;
        };
        tracker
            .get_or_insert_with(SeatTracker::default)
            .observe(&snap, now)
    };
    if lines.is_empty() {
        return;
    }
    let Some(dir) = crate::local_state::logs_dir() else {
        return;
    };
    use std::io::Write as _;
    let _ = std::fs::create_dir_all(&dir);
    if let Ok(mut file) = std::fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(dir.join("self-seat.log"))
    {
        let stamp = now / 1000;
        for line in lines {
            let _ = writeln!(file, "{stamp} {line}");
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn entering() -> SeatSnapshot {
        SeatSnapshot {
            scope: (2, 3),
            phase: "InWorld".to_string(),
            player_guid: 0x1520,
            vm: Some((27, "InGame")),
            ui_player_exists: Some(false),
            ui_player_level: Some(0),
            ..Default::default()
        }
    }

    #[test]
    fn an_unseated_entry_logs_each_change_once_and_one_verdict() {
        let mut tracker = SeatTracker::default();
        let snap = entering();
        assert_eq!(tracker.observe(&snap, 1_000).len(), 1);
        assert!(
            tracker.observe(&snap, 2_000).is_empty(),
            "no change, no line"
        );
        let mut viewed = snap.clone();
        viewed.view_self = true;
        assert_eq!(tracker.observe(&viewed, 3_000).len(), 1);
        let verdict = tracker.observe(&viewed, 1_000 + GIVE_UP_MS);
        assert_eq!(verdict.len(), 1);
        assert!(verdict[0].contains("NOT SEATED"), "{verdict:?}");
        assert!(
            tracker.observe(&viewed, 99_000).is_empty(),
            "one verdict per entry"
        );
    }

    #[test]
    fn a_live_player_push_is_the_seated_verdict_and_a_new_scope_rewatches() {
        let mut tracker = SeatTracker::default();
        tracker.observe(&entering(), 0);
        let mut seated = entering();
        seated.ui_player_exists = Some(true);
        seated.ui_player_level = Some(70);
        let lines = tracker.observe(&seated, 500);
        assert!(
            lines.last().is_some_and(|l| l.ends_with("seated")),
            "{lines:?}"
        );
        assert!(tracker.observe(&seated, 600).is_empty());
        let mut next = entering();
        next.scope = (3, 1);
        assert_eq!(
            tracker.observe(&next, 700).len(),
            1,
            "a new entry is watched again"
        );
        let glue = SeatSnapshot {
            phase: "CharacterSelection".to_string(),
            ..Default::default()
        };
        let left = tracker.observe(&glue, 800);
        assert!(left[0].starts_with("left the world unseated"), "{left:?}");
    }
}
