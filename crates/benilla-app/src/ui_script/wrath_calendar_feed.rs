//! Project live 3.3.5a interactive Calendar summaries, holidays, raid lockouts, open event,
//! invite roster, and pending invite counts from [`WrathWorldView`] into the Wrath UI VM,
//! firing `CALENDAR_UPDATE_EVENT_LIST`, `CALENDAR_OPEN_EVENT`, `CALENDAR_UPDATE_EVENT`,
//! `CALENDAR_CLOSE_EVENT`, `CALENDAR_UPDATE_INVITE_LIST`, and `CALENDAR_UPDATE_PENDING_INVITES`.
//!
//! Outbound `WrathScopedCommand::Calendar*` commands are drained by `wrath_rune_calendar_feed`
//! so a single feed owns the VM's scoped command queue.

use benilla_protocol_wrath::session::Phase;
use benilla_ui::script::{
    UiTarget, WrathCalendarEventSummaryView, WrathCalendarHolidayView, WrathCalendarInviteView,
    WrathCalendarOpenEventView, WrathCalendarRaidLockoutView,
};
use bevy::prelude::*;

use crate::names::NameCache;
use crate::query_cache::Ask;
use crate::script_calls::VmWith;
use crate::wrath::WrathWorldView;

pub(crate) fn feed(
    mut vm: VmWith<(
        Option<Res<'static, WrathWorldView>>,
        Option<Res<'static, NameCache>>,
    )>,
) {
    vm.turn(|script, (world, names)| {
        let Some(script) = script else {
            return;
        };
        if script.target() != UiTarget::Wrath335 {
            return;
        }
        let Some(world) = world.as_deref() else {
            return;
        };
        if world.phase != Some(Phase::InWorld) || world.player_guid == 0 {
            return;
        }

        let cd = &world.calendar_detail;
        if cd.list_revision == 0
            && cd.open_event_revision == 0
            && cd.invite_list_revision == 0
            && cd.pending_revision == 0
        {
            return;
        }

        let resolve_name = |guid: u64| -> String {
            if guid == 0 {
                return String::new();
            }
            names
                .as_deref()
                .and_then(|c| c.resolve_player(guid, Ask::Read))
                .unwrap_or("")
                .to_owned()
        };

        let events: Vec<WrathCalendarEventSummaryView> = cd
            .events
            .values()
            .map(|ev| {
                let calendar_type = if ev.flags & 0x40 != 0 {
                    "GUILD_ANNOUNCEMENT"
                } else if ev.flags & 0x400 != 0 || ev.invite_type == 1 {
                    "GUILD_EVENT"
                } else {
                    "PLAYER"
                }
                .to_owned();
                WrathCalendarEventSummaryView {
                    event_id: ev.event_id,
                    invite_id: ev.invite_id,
                    title: ev.title.clone(),
                    event_type: ev.event_type,
                    event_time: ev.event_time,
                    flags: ev.flags,
                    dungeon_id: ev.dungeon_id,
                    creator_guid: ev.creator_guid,
                    creator_name: resolve_name(ev.creator_guid),
                    calendar_type,
                    invite_status: ev.invite_status,
                    mod_status: ev.mod_status,
                    invite_type: ev.invite_type,
                }
            })
            .collect();

        let holidays: Vec<WrathCalendarHolidayView> = cd
            .holidays
            .iter()
            .map(|h| WrathCalendarHolidayView {
                id: h.id,
                name: format!("Holiday #{}", h.id),
                description: String::new(),
                texture: h.texture.clone(),
                start_time: h.dates[0],
            })
            .collect();

        let raid_lockouts: Vec<WrathCalendarRaidLockoutView> = cd
            .raid_lockouts
            .iter()
            .map(|r| WrathCalendarRaidLockoutView {
                map_id: r.map_id,
                difficulty: r.difficulty,
                reset_time_secs: r.time_left,
                instance_id: r.instance_id,
                name: format!("Instance #{}", r.map_id),
            })
            .collect();

        let open_event = cd.open_event.as_ref().map(|ev| {
            let self_invite_id = ev
                .invites
                .iter()
                .find(|i| i.invitee_guid == world.player_guid)
                .map(|i| i.invite_id)
                .or_else(|| cd.events.get(&ev.event_id).map(|s| s.invite_id))
                .unwrap_or(0);
            WrathCalendarOpenEventView {
                event_id: ev.event_id,
                self_invite_id,
                is_new: false,
                creator_guid: ev.creator_guid,
                creator_name: resolve_name(ev.creator_guid),
                title: ev.title.clone(),
                description: ev.description.clone(),
                event_type: ev.event_type,
                repeatable: ev.repeatable,
                max_size: ev.max_size,
                dungeon_id: ev.dungeon_id,
                flags: ev.flags,
                event_time: ev.event_time,
                lockout_time: ev.timezone_time,
                guild_id: ev.guild_id,
                dirty: false,
                invites: ev
                    .invites
                    .iter()
                    .map(|inv| WrathCalendarInviteView {
                        invite_id: inv.invite_id,
                        invitee_guid: inv.invitee_guid,
                        name: resolve_name(inv.invitee_guid),
                        level: inv.level,
                        class_name: String::new(),
                        class_file: String::new(),
                        invite_status: inv.status,
                        mod_status: inv.rank,
                        guild_member: inv.guild_member,
                        status_time: inv.status_time,
                        text: inv.text.clone(),
                    })
                    .collect(),
            }
        });

        let fired = script.set_wrath_calendar_detail(
            cd.server_time,
            cd.pending_invites,
            events,
            holidays,
            raid_lockouts,
            open_event,
            cd.list_revision,
            cd.open_event_revision,
            cd.invite_list_revision,
            cd.pending_revision,
        );
        for ev in fired {
            script.fire_event(ev, Vec::new());
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use benilla_protocol_wrath::gameplay::calendar::{
        pack_wow_time, CalendarEventInviteRow, CalendarEventRemovedAlert, CalendarSendEvent,
    };
    use benilla_protocol_wrath::gameplay::wrath_systems::{
        CalendarEvent, CalendarInvite, CalendarSendCalendar,
    };
    use benilla_ui::script::UiScript;
    use bevy::ecs::system::RunSystemOnce;

    #[test]
    fn wrath_calendar_feed_projects_calendar_open_event_and_removal() {
        let mut world = World::new();
        let mut script = UiScript::with_target(UiTarget::Wrath335).unwrap();
        script
            .run(
                r#"
                events = {}
                local f = CreateFrame("Frame")
                f:RegisterEvent("CALENDAR_UPDATE_EVENT_LIST")
                f:RegisterEvent("CALENDAR_OPEN_EVENT")
                f:RegisterEvent("CALENDAR_CLOSE_EVENT")
                f:RegisterEvent("CALENDAR_UPDATE_INVITE_LIST")
                f:RegisterEvent("CALENDAR_UPDATE_PENDING_INVITES")
                f:SetScript("OnEvent", function(_, ev) events[#events + 1] = ev end)
                "#,
            )
            .unwrap();
        world.insert_non_send_resource(script);

        let event_time = pack_wow_time(2026, 11, 29, 20, 0);
        let mut view = WrathWorldView {
            phase: Some(Phase::InWorld),
            player_guid: 0x101,
            ..WrathWorldView::default()
        };
        view.calendar_detail
            .apply_send_calendar(&CalendarSendCalendar {
                server_time: 1_700_000_000,
                zone_time: event_time,
                invites: vec![CalendarInvite {
                    event_id: 42,
                    invite_id: 77,
                    status: 0,
                    rank: 2,
                    invite_type: 0,
                    inviter: 0x101,
                }],
                events: vec![CalendarEvent {
                    event_id: 42,
                    title: "Naxx 25".into(),
                    event_type: 0,
                    time: event_time,
                    flags: 1,
                    dungeon_id: 227,
                    creator: 0x101,
                }],
                raid_lockouts: Vec::new(),
                relative_time: 0,
                raid_resets: Vec::new(),
                holidays: Vec::new(),
            });
        view.calendar_detail.apply_send_event(
            CalendarSendEvent {
                send_type: 0,
                creator_guid: 0x101,
                event_id: 42,
                title: "Naxx 25".into(),
                description: "Full clear".into(),
                event_type: 0,
                repeatable: 0,
                max_size: 25,
                dungeon_id: 227,
                flags: 1,
                event_time,
                timezone_time: 0,
                guild_id: 0,
                invites: vec![CalendarEventInviteRow {
                    invitee_guid: 0x101,
                    level: 80,
                    status: 1,
                    rank: 2,
                    guild_member: true,
                    invite_id: 77,
                    status_time: 0,
                    text: "Tank".into(),
                }],
            },
            0x101,
        );
        world.insert_resource(view);

        world.run_system_once(feed).unwrap();
        {
            let script = world.non_send_resource::<UiScript>();
            assert_eq!(
                script
                    .eval::<i64>("return CalendarGetNumDayEvents(0, 29)")
                    .unwrap(),
                1
            );
            let (title, desc): (String, String) =
                script.eval("return CalendarGetEventInfo()").unwrap();
            assert_eq!((title.as_str(), desc.as_str()), ("Naxx 25", "Full clear"));
            assert_eq!(
                script
                    .eval::<i64>("return CalendarEventGetNumInvites()")
                    .unwrap(),
                1
            );
            let fired: String = script.eval("return table.concat(events, ',')").unwrap();
            assert!(fired.contains("CALENDAR_UPDATE_EVENT_LIST"));
            assert!(fired.contains("CALENDAR_OPEN_EVENT"));
            assert!(fired.contains("CALENDAR_UPDATE_INVITE_LIST"));
            assert!(fired.contains("CALENDAR_UPDATE_PENDING_INVITES"));
        }

        // Removing the event clears day events and closes the open event.
        world
            .resource_mut::<WrathWorldView>()
            .calendar_detail
            .apply_removed_alert(CalendarEventRemovedAlert {
                show_alert: true,
                event_id: 42,
                event_time,
            });
        world.run_system_once(feed).unwrap();
        let script = world.non_send_resource::<UiScript>();
        assert_eq!(
            script
                .eval::<i64>("return CalendarGetNumDayEvents(0, 29)")
                .unwrap(),
            0
        );
        assert!(script
            .eval::<bool>("return CalendarGetEventInfo() == nil")
            .unwrap());
        let fired: String = script.eval("return table.concat(events, ',')").unwrap();
        assert!(fired.contains("CALENDAR_CLOSE_EVENT"));
    }
}
