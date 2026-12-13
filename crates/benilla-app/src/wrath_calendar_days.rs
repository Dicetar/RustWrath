//! What the 3.3.5a calendar shows beside its events (`script::wrath_calendar_days` in benilla-ui):
//! the install's holidays, the ones the server moved, and the raids of the last calendar reply.

use bevy::prelude::*;

use benilla_formats::CalendarTables;
use benilla_ui::script::{CalendarDays, CalendarHoliday, CalendarLockout, CalendarReset, UiTarget};

use crate::ui_script::VmMemo;
use crate::wrath::WrathCalendar;

type Held = (
    Option<Res<'static, crate::wrath::WrathWorldView>>,
    Option<Res<'static, benilla_assets::WorldAssets>>,
    Option<Res<'static, benilla_assets::MapCatalogRes>>,
);

/// Hand the VM the days of each calendar reply, once. The tables are read with the first reply.
pub(crate) fn feed(
    mut vm: crate::script_calls::VmWith<Held>,
    mut tables: Local<Option<CalendarTables>>,
    mut pushed: Local<VmMemo<Option<(u64, u64, u64)>>>,
) {
    let reply = vm.own().0.and_then(|world| {
        world.calendar.as_ref()?;
        Some((
            world.session_epoch,
            world.world_generation,
            world.calendar_revision,
        ))
    });
    let Some(reply) = reply else { return };
    let due = vm.run(|script| {
        let Some(script) = script.filter(|script| script.target() == UiTarget::Wrath335) else {
            return false;
        };
        pushed.get(script).replace(reply) != Some(reply)
    });
    if !due {
        return;
    }
    let days = {
        let (world, assets, maps) = vm.own();
        let Some(calendar) = world.as_deref().and_then(|world| world.calendar.as_ref()) else {
            return;
        };
        let tables = tables.get_or_insert_with(|| assets.map_or_else(Default::default, read));
        days(calendar, tables, |map| {
            let name = maps.as_deref().and_then(|maps| maps.0.name(map));
            name.unwrap_or_default().to_string()
        })
    };
    vm.run(|script| {
        if let Some(script) = script {
            script.set_calendar_days(days);
        }
    });
}

fn read(assets: Res<benilla_assets::WorldAssets>) -> CalendarTables {
    use benilla_assets::LockRecover;
    benilla_formats::load_calendar_tables(&mut assets.chain.lock_recover())
        .inspect_err(|error| warn!("holiday tables failed; the calendar shows none: {error:#}"))
        .unwrap_or_default()
}

fn days(
    calendar: &WrathCalendar,
    tables: &CalendarTables,
    map_name: impl Fn(u32) -> String,
) -> CalendarDays {
    let difficulty_key = |map: u32, difficulty: u32| {
        let key = tables.difficulties.get(&(map, difficulty));
        key.cloned().unwrap_or_default()
    };
    CalendarDays {
        server_time: calendar.server_time,
        zone_time: calendar.zone_time,
        relative_time: calendar.relative_time,
        holidays: tables
            .holidays
            .iter()
            .map(|row| {
                let mut holiday = CalendarHoliday {
                    id: row.id,
                    name: row.name.clone(),
                    description: row.description.clone(),
                    texture: row.texture.clone(),
                    region: row.region,
                    looping: row.looping,
                    priority: row.priority,
                    filter: row.filter,
                    dates: row.dates.to_vec(),
                    durations: row.durations,
                    sides: row.sides,
                };
                // The server's row stands for everything but the name and description.
                if let Some(sent) = calendar.holidays.iter().find(|sent| sent.id == row.id) {
                    holiday.texture.clone_from(&sent.texture);
                    holiday.region = sent.region;
                    holiday.looping = sent.looping != 0;
                    holiday.priority = sent.priority as i32;
                    holiday.filter = sent.filter_type as i32;
                    holiday.dates = sent.dates.to_vec();
                    holiday.durations = sent.durations;
                    holiday.sides = sent.flags;
                }
                holiday
            })
            .collect(),
        lockouts: calendar
            .raid_lockouts
            .iter()
            .map(|lockout| CalendarLockout {
                map_id: lockout.map_id,
                name: map_name(lockout.map_id),
                difficulty: lockout.difficulty,
                difficulty_key: difficulty_key(lockout.map_id, lockout.difficulty),
                instance_id: lockout.instance_id,
                time_left: lockout.time_left,
            })
            .collect(),
        resets: calendar
            .raid_resets
            .iter()
            .map(|reset| {
                let map_id = reset.map_id as u32;
                CalendarReset {
                    map_id,
                    name: map_name(map_id),
                    difficulty_key: difficulty_key(map_id, 0),
                    period: reset.period,
                    offset: reset.offset,
                }
            })
            .collect(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use benilla_protocol_wrath::gameplay::wrath_systems as wire;

    #[test]
    fn a_holiday_the_server_moved_keeps_its_name_and_a_raid_gets_its_own() {
        let tables = CalendarTables {
            holidays: vec![
                benilla_formats::Holiday {
                    id: 374,
                    name: "Darkmoon Faire".into(),
                    texture: "Old".into(),
                    ..Default::default()
                },
                benilla_formats::Holiday {
                    id: 141,
                    name: "Feast of Winter Veil".into(),
                    ..Default::default()
                },
            ],
            difficulties: [((631, 1), "RAID_DIFFICULTY_25PLAYER".to_string())].into(),
        };
        let mut dates = [0; 26];
        dates[0] = 77;
        let calendar = WrathCalendar {
            server_time: 1,
            zone_time: 2,
            invites: Vec::new(),
            events: Vec::new(),
            raid_lockouts: vec![wire::CalendarRaidLockout {
                map_id: 631,
                difficulty: 1,
                time_left: 60,
                instance_id: 9,
            }],
            relative_time: 3,
            raid_resets: vec![wire::CalendarRaidReset {
                map_id: 631,
                period: 604_800,
                offset: 0,
            }],
            holidays: vec![wire::CalendarHoliday {
                id: 374,
                region: 0,
                looping: 0,
                priority: 5,
                filter_type: u32::MAX,
                dates,
                durations: [24; 10],
                flags: [3; 10],
                texture: "New".into(),
            }],
        };
        let days = days(&calendar, &tables, |map| format!("Map {map}"));
        let faire = &days.holidays[0];
        assert_eq!(
            (faire.name.as_str(), faire.texture.as_str(), faire.dates[0]),
            ("Darkmoon Faire", "New", 77)
        );
        assert_eq!((faire.priority, faire.filter), (5, -1));
        assert_eq!(days.holidays[1].name, "Feast of Winter Veil");
        assert_eq!(
            (
                days.lockouts[0].name.as_str(),
                days.lockouts[0].difficulty_key.as_str()
            ),
            ("Map 631", "RAID_DIFFICULTY_25PLAYER")
        );
        assert_eq!(days.resets[0].difficulty_key, "");
    }
}
