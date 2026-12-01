//! Project live 3.3.5a Arena Team records and invites from [`WrathWorldView`] into the Wrath
//! UI VM, firing `ARENA_TEAM_UPDATE`, `ARENA_TEAM_ROSTER_UPDATE`, and
//! `ARENA_TEAM_INVITE_REQUEST`.
//!
//! Outbound `WrathScopedCommand::ArenaTeam*` commands are drained by `wrath_rune_calendar_feed`
//! so a single feed owns the VM's scoped command queue.

use benilla_protocol_wrath::session::Phase;
use benilla_ui::script::{
    ScriptValue, UiTarget, WrathArenaTeamMemberView, WrathArenaTeamView,
};
use bevy::prelude::*;

use crate::script_calls::VmWith;
use crate::wrath::WrathWorldView;

pub(crate) fn feed(mut vm: VmWith<Option<Res<'static, WrathWorldView>>>) {
    vm.turn(|script, world| {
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

        let teams = &world.arena_teams;
        if teams.revision != 0 || teams.roster_revision != 0 {
            let slots: [Option<WrathArenaTeamView>; 3] = std::array::from_fn(|i| {
                teams.slots[i].as_ref().map(|t| WrathArenaTeamView {
                    team_id: t.team_id,
                    name: t.name.clone(),
                    team_type: t.team_type,
                    rating: t.rating,
                    week_games: t.week_games,
                    week_wins: t.week_wins,
                    season_games: t.season_games,
                    season_wins: t.season_wins,
                    rank: t.rank,
                    background_color: t.background_color,
                    emblem_style: t.emblem_style,
                    emblem_color: t.emblem_color,
                    border_style: t.border_style,
                    border_color: t.border_color,
                    members: t
                        .members
                        .iter()
                        .map(|m| WrathArenaTeamMemberView {
                            guid: m.guid,
                            name: m.name.clone(),
                            rank: m.rank,
                            level: m.level,
                            class_id: m.class_id,
                            online: m.online,
                            week_games: m.week_games,
                            week_wins: m.week_wins,
                            season_games: m.season_games,
                            season_wins: m.season_wins,
                            personal_rating: m.personal_rating,
                        })
                        .collect(),
                })
            });
            let (team_changed, roster_changed) =
                script.set_wrath_arena_teams(slots, teams.revision, teams.roster_revision);
            if team_changed {
                script.fire_event("ARENA_TEAM_UPDATE", Vec::new());
            }
            if roster_changed {
                script.fire_event("ARENA_TEAM_ROSTER_UPDATE", Vec::new());
            }
        }

        if teams.invite_revision != 0 {
            if let Some((inviter, team_name)) = script
                .set_wrath_arena_team_invite(teams.pending_invite.clone(), teams.invite_revision)
            {
                script.fire_event(
                    "ARENA_TEAM_INVITE_REQUEST",
                    vec![ScriptValue::Str(inviter), ScriptValue::Str(team_name)],
                );
            }
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use benilla_protocol_wrath::gameplay::arena_team::{
        ArenaTeamInvite, ArenaTeamQueryResponse, ArenaTeamRoster, ArenaTeamRosterMember,
        ArenaTeamStats,
    };
    use benilla_ui::script::UiScript;
    use bevy::ecs::system::RunSystemOnce;

    #[test]
    fn arena_team_feed_projects_teams_roster_and_invite_events() {
        let mut world = World::new();
        let mut script = UiScript::with_target(UiTarget::Wrath335).unwrap();
        script
            .run(
                r#"
                events = {}
                local f = CreateFrame("Frame")
                f:RegisterEvent("ARENA_TEAM_UPDATE")
                f:RegisterEvent("ARENA_TEAM_ROSTER_UPDATE")
                f:RegisterEvent("ARENA_TEAM_INVITE_REQUEST")
                f:SetScript("OnEvent", function(_, ev, a1, a2)
                    events[#events + 1] = ev .. ":" .. tostring(a1) .. ":" .. tostring(a2)
                end)
                "#,
            )
            .unwrap();
        world.insert_non_send_resource(script);

        let mut view = WrathWorldView {
            phase: Some(Phase::InWorld),
            player_guid: 0x101,
            ..WrathWorldView::default()
        };
        view.arena_teams.apply_query_response(ArenaTeamQueryResponse {
            team_id: 77,
            name: "Stormwind Finest".into(),
            team_type: 2,
            background_color: 0xFF112233,
            emblem_style: 3,
            emblem_color: 0xFF445566,
            border_style: 1,
            border_color: 0xFF778899,
        });
        view.arena_teams.apply_stats(ArenaTeamStats {
            team_id: 77,
            rating: 1920,
            week_games: 12,
            week_wins: 10,
            season_games: 50,
            season_wins: 40,
            rank: 5,
        });
        view.arena_teams.apply_roster(ArenaTeamRoster {
            team_id: 77,
            team_type: 2,
            members: vec![ArenaTeamRosterMember {
                guid: 0x101,
                online: true,
                name: "Firna".into(),
                rank: 0,
                level: 80,
                class_id: 2,
                week_games: 12,
                week_wins: 10,
                season_games: 50,
                season_wins: 40,
                personal_rating: 1910,
            }],
        });
        view.arena_teams.apply_invite(ArenaTeamInvite {
            inviter_name: "Arthas".into(),
            team_name: "Icecrown Gladiators".into(),
        });
        world.insert_resource(view);

        world.run_system_once(feed).unwrap();

        let script = world.non_send_resource::<UiScript>();
        let (name, size, rating): (String, i64, i64) =
            script.eval("local n, s, r = GetArenaTeam(1); return n, s, r").unwrap();
        assert_eq!((name, size, rating), ("Stormwind Finest".into(), 2, 1920));
        assert_eq!(
            script
                .eval::<i64>("return GetNumArenaTeamMembers(1)")
                .unwrap(),
            1
        );
        let log: String = script.eval("return table.concat(events, '|')").unwrap();
        assert_eq!(
            log,
            "ARENA_TEAM_UPDATE:nil:nil|ARENA_TEAM_ROSTER_UPDATE:nil:nil|ARENA_TEAM_INVITE_REQUEST:Arthas:Icecrown Gladiators"
        );

        // Second tick with unchanged revisions does not re-fire events.
        world.run_system_once(feed).unwrap();
        let script = world.non_send_resource::<UiScript>();
        assert_eq!(script.eval::<i64>("return #events").unwrap(), 3);
    }
}
