//! 12340 arena-team state owner: the three bracket slots (2v2, 3v3, 5v5) populated from the
//! decoded `SMSG_ARENA_TEAM_QUERY_RESPONSE`/`SMSG_ARENA_TEAM_STATS`/`SMSG_ARENA_TEAM_ROSTER`
//! readers, plus the transient `SMSG_ARENA_TEAM_INVITE`/`_EVENT`/`_COMMAND_RESULT` notices, all
//! projected into the Wrath UI VM by `ui_script::wrath_arena_team_feed`.

use crate::ui_action::UiError;
use benilla_protocol_wrath::gameplay::arena_team as wire;
use benilla_ui::script::{WrathArenaTeamMemberView, WrathArenaTeamNotice, WrathArenaTeamView};

/// The inbound arena-team packets a state owner consumes.
#[derive(Clone, Debug, PartialEq)]
pub enum ArenaTeamPacket {
    Query(Box<wire::ArenaTeamQueryResponse>),
    Stats(wire::ArenaTeamStats),
    Roster(Box<wire::ArenaTeamRoster>),
    Invite(Box<wire::ArenaTeamInvite>),
    Event(Box<wire::ArenaTeamEvent>),
    CommandResult(Box<wire::ArenaTeamCommandResult>),
}

/// The three bracket slots plus the revision counters the UI feed diffs against.
#[derive(Default)]
pub(crate) struct WrathArenaTeams {
    /// `[2v2, 3v3, 5v5]`, mirroring `GetArenaTeam(1..=3)`.
    pub slots: [Option<WrathArenaTeamView>; 3],
    /// Bumped on a query or stats reply, so the feed fires `ARENA_TEAM_UPDATE`.
    pub revision: u64,
    /// Bumped on a roster reply, so the feed fires `ARENA_TEAM_ROSTER_UPDATE`.
    pub roster_revision: u64,
    /// The latest transient notice (invite, broadcast event, command result), projected by the
    /// feed and fired once per [`Self::notice_revision`].
    pub notice: Option<WrathArenaTeamNotice>,
    /// Bumped on each notice, so the feed fires the matching event exactly once.
    pub notice_revision: u64,
}

impl WrathArenaTeams {
    /// A session end or world transfer drops every bracket slot.
    pub fn clear(&mut self) {
        self.slots = [None, None, None];
        self.revision = 0;
        self.roster_revision = 0;
        self.notice = None;
        self.notice_revision = 0;
    }

    pub fn apply(&mut self, packet: ArenaTeamPacket) {
        match packet {
            ArenaTeamPacket::Query(query) => self.apply_query(&query),
            ArenaTeamPacket::Stats(stats) => self.apply_stats(&stats),
            ArenaTeamPacket::Roster(roster) => self.apply_roster(&roster),
            ArenaTeamPacket::Invite(invite) => {
                self.notice = Some(WrathArenaTeamNotice::Invite {
                    inviter: invite.inviter.clone(),
                    team: invite.team_name.clone(),
                });
                self.notice_revision += 1;
            }
            ArenaTeamPacket::Event(event) => {
                self.notice = Some(WrathArenaTeamNotice::Event {
                    event: event.event,
                    strings: event.strings.clone(),
                });
                self.notice_revision += 1;
            }
            ArenaTeamPacket::CommandResult(result) => {
                self.notice = Some(WrathArenaTeamNotice::CommandResult {
                    action: result.action,
                    team: result.team.clone(),
                    player: result.player.clone(),
                    error: result.error,
                });
                self.notice_revision += 1;
            }
        }
    }

    fn slot_index(team_type: u32) -> Option<usize> {
        match team_type {
            2 => Some(0),
            3 => Some(1),
            5 => Some(2),
            _ => None,
        }
    }

    fn apply_query(&mut self, query: &wire::ArenaTeamQueryResponse) {
        let Some(index) = Self::slot_index(query.team_type) else {
            return;
        };
        let slot = self.slots[index].get_or_insert_with(WrathArenaTeamView::default);
        slot.team_id = query.team_id;
        slot.name = query.name.clone();
        slot.team_type = query.team_type;
        slot.background_color = query.background_color;
        slot.emblem_style = query.emblem_style;
        slot.emblem_color = query.emblem_color;
        slot.border_style = query.border_style;
        slot.border_color = query.border_color;
        self.revision += 1;
    }

    fn apply_stats(&mut self, stats: &wire::ArenaTeamStats) {
        let Some(slot) = self
            .slots
            .iter_mut()
            .flatten()
            .find(|team| team.team_id != 0 && team.team_id == stats.team_id)
        else {
            // A stats reply before its team's query response has no slot to land in; the query
            // re-populates the slot, and the live run observes the ordering.
            return;
        };
        slot.rating = stats.rating;
        slot.week_games = stats.week_games;
        slot.week_wins = stats.week_wins;
        slot.season_games = stats.season_games;
        slot.season_wins = stats.season_wins;
        slot.rank = stats.rank;
        self.revision += 1;
    }

    fn apply_roster(&mut self, roster: &wire::ArenaTeamRoster) {
        let index = self
            .slots
            .iter()
            .position(|team| {
                team.as_ref()
                    .is_some_and(|t| t.team_id != 0 && t.team_id == roster.team_id)
            })
            .or_else(|| Self::slot_index(roster.team_type));
        let Some(index) = index else {
            return;
        };
        let slot = self.slots[index].get_or_insert_with(WrathArenaTeamView::default);
        slot.team_id = roster.team_id;
        slot.team_type = roster.team_type;
        slot.members = roster
            .members
            .iter()
            .map(|member| WrathArenaTeamMemberView {
                guid: member.guid,
                name: member.name.clone(),
                // The wire sends 0 for the captain and 1 for everyone else; the native's
                // `IsArenaTeamCaptain` reads the same 0/1 rank.
                rank: if member.captain { 0 } else { 1 },
                level: member.level,
                class_id: member.class,
                online: member.online,
                week_games: member.week_games,
                week_wins: member.week_wins,
                season_games: member.season_games,
                season_wins: member.season_wins,
                personal_rating: member.personal_rating,
            })
            .collect();
        self.roster_revision += 1;
    }
}

/// The line Packet_SMSG_ARENA_TEAM_COMMAND_RESULT (0x006CCB20) shows, exactly as its switch
/// does: on success the action's own message, otherwise the error's. Unknown actions and errors
/// show nothing, and error 8 splits on the leaving action.
pub(crate) fn command_result_line(result: &wire::ArenaTeamCommandResult) -> Option<UiError> {
    if result.error == 0 {
        return match result.action {
            0 => Some(UiError::s("ERR_ARENA_TEAM_CREATE_S", result.team.as_str())),
            1 => Some(UiError::strings(
                "ERR_ARENA_TEAM_INVITE_SS",
                &[result.player.as_str(), result.team.as_str()],
            )),
            3 => Some(UiError::s("ERR_ARENA_TEAM_QUIT_S", result.team.as_str())),
            14 => Some(UiError::s("ERR_ARENA_TEAM_FOUNDER_S", result.team.as_str())),
            _ => None,
        };
    }
    Some(match result.error {
        1 => UiError::key("ERR_ARENA_TEAM_INTERNAL"),
        2 => UiError::key("ERR_ALREADY_IN_ARENA_TEAM"),
        3 => UiError::s("ERR_ALREADY_IN_ARENA_TEAM_S", result.player.as_str()),
        4 => UiError::key("ERR_INVITED_TO_ARENA_TEAM"),
        5 => UiError::s(
            "ERR_ALREADY_INVITED_TO_ARENA_TEAM_S",
            result.player.as_str(),
        ),
        6 => UiError::key("ERR_ARENA_TEAM_NAME_INVALID"),
        7 => UiError::s("ERR_ARENA_TEAM_NAME_EXISTS_S", result.team.as_str()),
        8 if result.action == 3 => {
            UiError::s("ERR_ARENA_TEAM_LEADER_LEAVE_S", result.team.as_str())
        }
        8 => UiError::key("ERR_ARENA_TEAM_PERMISSIONS"),
        9 => UiError::key("ERR_ARENA_TEAM_PLAYER_NOT_IN_TEAM"),
        10 => UiError::strings(
            "ERR_ARENA_TEAM_PLAYER_NOT_IN_TEAM_SS",
            &[result.player.as_str(), result.team.as_str()],
        ),
        11 => UiError::s("ERR_ARENA_TEAM_PLAYER_NOT_FOUND_S", result.player.as_str()),
        12 => UiError::key("ERR_ARENA_TEAM_NOT_ALLIED"),
        19 => UiError::s("ERR_IGNORING_YOU_S", result.player.as_str()),
        21 => UiError::s("ERR_ARENA_TEAM_TARGET_TOO_LOW_S", result.player.as_str()),
        22 => UiError::s("ERR_ARENA_TEAM_TARGET_TOO_HIGH_S", result.player.as_str()),
        23 => UiError::s("ERR_ARENA_TEAM_TOO_MANY_MEMBERS_S", result.team.as_str()),
        27 => UiError::key("ERR_ARENA_TEAM_NOT_FOUND"),
        30 => UiError::key("ERR_ARENA_TEAMS_LOCKED"),
        _ => return None,
    })
}

/// The line Packet_SMSG_ARENA_TEAM_EVENT (0x006CC980) shows. A join compares the first string
/// with the local character's name: the same player gets ERR_ARENA_TEAM_YOU_JOIN_S with the team
/// alone, anyone else ERR_ARENA_TEAM_JOIN_SS. The other events keep the packet's own strings,
/// one to three of them, and an unknown event shows ERR_GUILD_INTERNAL as the reference's default
/// arm does. The name compare is case-insensitive ASCII, the reference's SStrCmpUTF8I for a name
/// the server sends back.
pub(crate) fn event_line(event: &wire::ArenaTeamEvent, local_name: &str) -> UiError {
    let strings: Vec<&str> = event.strings.iter().map(String::as_str).collect();
    let s = |index: usize| strings.get(index).copied().unwrap_or_default();
    match event.event {
        3 if s(0).eq_ignore_ascii_case(local_name) => UiError::s("ERR_ARENA_TEAM_YOU_JOIN_S", s(1)),
        3 => UiError::strings("ERR_ARENA_TEAM_JOIN_SS", &[s(0), s(1)]),
        4 => UiError::strings("ERR_ARENA_TEAM_LEAVE_SS", &strings),
        5 => UiError::strings("ERR_ARENA_TEAM_REMOVE_SSS", &strings),
        6 => UiError::strings("ERR_ARENA_TEAM_LEADER_IS_SS", &strings),
        7 => UiError::strings("ERR_ARENA_TEAM_LEADER_CHANGED_SSS", &strings),
        8 => UiError::strings("ERR_ARENA_TEAM_DISBANDED_S", &strings),
        _ => UiError::strings("ERR_GUILD_INTERNAL", &strings),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn query(team_type: u32, team_id: u32) -> wire::ArenaTeamQueryResponse {
        wire::ArenaTeamQueryResponse {
            team_id,
            name: format!("Team {team_type}"),
            team_type,
            ..Default::default()
        }
    }

    #[test]
    fn query_and_stats_land_in_the_bracket_slot_and_revision_advances() {
        let mut teams = WrathArenaTeams::default();
        teams.apply(ArenaTeamPacket::Query(Box::new(query(2, 11))));
        teams.apply(ArenaTeamPacket::Stats(wire::ArenaTeamStats {
            team_id: 11,
            rating: 1700,
            week_wins: 3,
            rank: 9,
            ..Default::default()
        }));
        let slot = teams.slots[0].as_ref().unwrap();
        assert_eq!(slot.team_id, 11);
        assert_eq!(slot.rating, 1700);
        assert_eq!(slot.week_wins, 3);
        assert_eq!(slot.rank, 9);
        assert_eq!(teams.revision, 2);
        assert_eq!(teams.roster_revision, 0);
    }

    #[test]
    fn roster_maps_captain_to_rank_zero_and_advances_the_roster_revision() {
        let mut teams = WrathArenaTeams::default();
        teams.apply(ArenaTeamPacket::Query(Box::new(query(3, 22))));
        teams.apply(ArenaTeamPacket::Roster(Box::new(wire::ArenaTeamRoster {
            team_id: 22,
            team_type: 3,
            members: vec![wire::ArenaTeamMember {
                guid: 0x101,
                online: true,
                name: "Firna".into(),
                captain: true,
                level: 80,
                class: 2,
                ..Default::default()
            }],
        })));
        let slot = teams.slots[1].as_ref().unwrap();
        assert_eq!(slot.members.len(), 1);
        assert_eq!(slot.members[0].rank, 0);
        assert_eq!(slot.members[0].name, "Firna");
        assert_eq!(teams.roster_revision, 1);
    }

    #[test]
    fn clear_drops_every_slot_and_revision() {
        let mut teams = WrathArenaTeams::default();
        teams.apply(ArenaTeamPacket::Query(Box::new(query(5, 33))));
        teams.clear();
        assert!(teams.slots.iter().all(Option::is_none));
        assert_eq!(teams.revision, 0);
        assert_eq!(teams.roster_revision, 0);
    }

    #[test]
    fn notices_record_the_latest_invite_event_and_command_result() {
        let mut teams = WrathArenaTeams::default();

        teams.apply(ArenaTeamPacket::Invite(Box::new(wire::ArenaTeamInvite {
            inviter: "Bram".into(),
            team_name: "Northshire Blades".into(),
        })));
        assert_eq!(teams.notice_revision, 1);
        match teams.notice.as_ref() {
            Some(WrathArenaTeamNotice::Invite { inviter, team }) => {
                assert_eq!(inviter.as_str(), "Bram");
                assert_eq!(team.as_str(), "Northshire Blades");
            }
            other => panic!("expected an invite notice, got {other:?}"),
        }

        teams.apply(ArenaTeamPacket::Event(Box::new(wire::ArenaTeamEvent {
            event: 4,
            strings: vec!["Firna".into(), "Northshire Blades".into()],
            guid: None,
        })));
        assert_eq!(teams.notice_revision, 2);
        assert!(matches!(
            teams.notice.as_ref(),
            Some(WrathArenaTeamNotice::Event { event: 4, .. })
        ));

        teams.apply(ArenaTeamPacket::CommandResult(Box::new(
            wire::ArenaTeamCommandResult {
                action: 1,
                team: "Northshire Blades".into(),
                player: "Firna".into(),
                error: 5,
            },
        )));
        assert_eq!(teams.notice_revision, 3);
        assert!(matches!(
            teams.notice.as_ref(),
            Some(WrathArenaTeamNotice::CommandResult {
                action: 1,
                error: 5,
                ..
            })
        ));

        teams.clear();
        assert!(teams.notice.is_none());
        assert_eq!(teams.notice_revision, 0);
    }
}

#[cfg(test)]
mod line_tests {
    use super::{command_result_line, event_line};
    use crate::ui_action::{FillArg, UiError};
    use benilla_protocol_wrath::gameplay::arena_team as wire;
    use benilla_ui::messages::{by_key, MsgKind};

    fn result(action: u32, error: u32) -> wire::ArenaTeamCommandResult {
        wire::ArenaTeamCommandResult {
            action,
            team: "Northshire Blades".into(),
            player: "Bram".into(),
            error,
        }
    }

    fn event(id: u8, strings: &[&str]) -> wire::ArenaTeamEvent {
        wire::ArenaTeamEvent {
            event: id,
            strings: strings.iter().map(|s| (*s).to_string()).collect(),
            guid: None,
        }
    }

    fn args(line: &UiError) -> Vec<&str> {
        line.args
            .iter()
            .filter_map(|a| match a {
                FillArg::S(s) => Some(s.as_str()),
                _ => None,
            })
            .collect()
    }

    #[test]
    fn command_result_success_names_the_action_and_failures_the_team_error() {
        let create = command_result_line(&result(0, 0)).expect("create");
        assert_eq!(create.key, "ERR_ARENA_TEAM_CREATE_S");
        assert_eq!(args(&create), ["Northshire Blades"]);

        let invite = command_result_line(&result(1, 0)).expect("invite");
        assert_eq!(invite.key, "ERR_ARENA_TEAM_INVITE_SS");
        assert_eq!(args(&invite), ["Bram", "Northshire Blades"]);

        assert_eq!(
            command_result_line(&result(3, 0)).map(|l| l.key),
            Some("ERR_ARENA_TEAM_QUIT_S")
        );
        assert_eq!(
            command_result_line(&result(14, 0)).map(|l| l.key),
            Some("ERR_ARENA_TEAM_FOUNDER_S")
        );
        // Other actions on success show nothing.
        assert!(command_result_line(&result(2, 0)).is_none());

        assert_eq!(
            command_result_line(&result(0, 1)).map(|l| l.key),
            Some("ERR_ARENA_TEAM_INTERNAL")
        );
        assert_eq!(
            command_result_line(&result(0, 7)).map(|l| l.key),
            Some("ERR_ARENA_TEAM_NAME_EXISTS_S")
        );
        // Error 8 is the leader-leave line only when leaving.
        assert_eq!(
            command_result_line(&result(3, 8)).map(|l| l.key),
            Some("ERR_ARENA_TEAM_LEADER_LEAVE_S")
        );
        assert_eq!(
            command_result_line(&result(0, 8)).map(|l| l.key),
            Some("ERR_ARENA_TEAM_PERMISSIONS")
        );
        // An unknown error shows nothing, as the reference's switch has no default.
        assert!(command_result_line(&result(0, 99)).is_none());
    }

    #[test]
    fn event_join_splits_self_from_another_member() {
        let other = event_line(&event(3, &["Bram", "Northshire Blades"]), "Firna");
        assert_eq!(other.key, "ERR_ARENA_TEAM_JOIN_SS");
        assert_eq!(args(&other), ["Bram", "Northshire Blades"]);

        let me = event_line(&event(3, &["Firna", "Northshire Blades"]), "Firna");
        assert_eq!(me.key, "ERR_ARENA_TEAM_YOU_JOIN_S");
        assert_eq!(args(&me), ["Northshire Blades"]);

        // Case-insensitive, as the reference's SStrCmpUTF8I.
        let me_lower = event_line(&event(3, &["firna", "Northshire Blades"]), "Firna");
        assert_eq!(me_lower.key, "ERR_ARENA_TEAM_YOU_JOIN_S");
    }

    #[test]
    fn event_families_keep_the_packet_strings_and_unknown_is_guild_internal() {
        for (id, key) in [
            (4, "ERR_ARENA_TEAM_LEAVE_SS"),
            (5, "ERR_ARENA_TEAM_REMOVE_SSS"),
            (6, "ERR_ARENA_TEAM_LEADER_IS_SS"),
            (7, "ERR_ARENA_TEAM_LEADER_CHANGED_SSS"),
            (8, "ERR_ARENA_TEAM_DISBANDED_S"),
        ] {
            let line = event_line(&event(id, &["a", "b", "c"]), "Firna");
            assert_eq!(line.key, key, "event {id}");
            assert_eq!(args(&line), ["a", "b", "c"], "event {id}");
        }
        let unknown = event_line(&event(99, &["a"]), "Firna");
        assert_eq!(unknown.key, "ERR_GUILD_INTERNAL");
    }

    #[test]
    fn every_line_key_resolves_to_a_chat_row() {
        let mut seen = Vec::new();
        for action in 0u32..=0x14 {
            for error in 0u32..=0x1f {
                seen.extend(command_result_line(&result(action, error)));
            }
        }
        for id in 0u8..=0x0f {
            seen.push(event_line(&event(id, &["a", "b"]), "Firna"));
        }
        assert!(seen.len() > 40, "the sweep found the tables");
        for line in &seen {
            let row =
                by_key(line.key).unwrap_or_else(|| panic!("{} is not a message row", line.key));
            assert_eq!(row.kind, MsgKind::Chat, "{}", line.key);
        }
    }
}
