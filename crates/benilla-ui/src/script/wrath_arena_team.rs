//! 3.3.5a (build 12340) Arena Teams UI state and Lua natives (`PVPFrame.lua`, `UnitPopup.lua`).
//!
//! Backed by live server packets (`SMSG_ARENA_TEAM_QUERY_RESPONSE` `0x34C`,
//! `SMSG_ARENA_TEAM_ROSTER` `0x34E`, `SMSG_ARENA_TEAM_STATS` `0x35B`,
//! `SMSG_ARENA_TEAM_INVITE` `0x350`, `SMSG_ARENA_TEAM_EVENT` `0x357`,
//! `SMSG_ARENA_TEAM_COMMAND_RESULT` `0x349`).

use mlua::{Lua, MultiValue, Value};

use super::model::WrathScopedCommand;
use super::Model;

/// One member row projected for `GetArenaTeamRosterInfo`.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct WrathArenaTeamMemberView {
    pub guid: u64,
    pub name: String,
    /// `0` = captain, `1` = member.
    pub rank: u32,
    pub level: u8,
    pub class_id: u8,
    pub online: bool,
    pub week_games: u32,
    pub week_wins: u32,
    pub season_games: u32,
    pub season_wins: u32,
    pub personal_rating: u32,
}

/// One Arena Team bracket slot (`2v2` = slot 0, `3v3` = slot 1, `5v5` = slot 2).
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct WrathArenaTeamView {
    pub team_id: u32,
    pub name: String,
    /// `2`, `3`, or `5`.
    pub team_type: u32,
    pub rating: u32,
    pub week_games: u32,
    pub week_wins: u32,
    pub season_games: u32,
    pub season_wins: u32,
    pub rank: u32,
    pub background_color: u32,
    pub emblem_style: u32,
    pub emblem_color: u32,
    pub border_style: u32,
    pub border_color: u32,
    pub members: Vec<WrathArenaTeamMemberView>,
}

/// Host-side Arena Teams UI state held on [`Model`].
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WrathArenaTeamsUiState {
    pub slots: [Option<WrathArenaTeamView>; 3],
    pub pending_invite: Option<(String, String)>,
    pub show_offline: bool,
    pub selected_member: [usize; 3],
    pub revision: u64,
    pub roster_revision: u64,
    pub invite_revision: u64,
}

impl Default for WrathArenaTeamsUiState {
    fn default() -> Self {
        Self {
            slots: [None, None, None],
            pending_invite: None,
            show_offline: true,
            selected_member: [0; 3],
            revision: 0,
            roster_revision: 0,
            invite_revision: 0,
        }
    }
}

impl WrathArenaTeamsUiState {
    pub fn clear(&mut self) {
        self.slots = [None, None, None];
        self.pending_invite = None;
        self.selected_member = [0; 3];
        self.revision = 0;
        self.roster_revision = 0;
        self.invite_revision = 0;
    }
}

fn unpack_argb_rgb(argb: u32) -> (f64, f64, f64) {
    let r = f64::from((argb >> 16) & 0xFF) / 255.0;
    let g = f64::from((argb >> 8) & 0xFF) / 255.0;
    let b = f64::from(argb & 0xFF) / 255.0;
    (r, g, b)
}

fn class_names(class_id: u8) -> (&'static str, &'static str) {
    match class_id {
        1 => ("Warrior", "WARRIOR"),
        2 => ("Paladin", "PALADIN"),
        3 => ("Hunter", "HUNTER"),
        4 => ("Rogue", "ROGUE"),
        5 => ("Priest", "PRIEST"),
        6 => ("Death Knight", "DEATHKNIGHT"),
        7 => ("Shaman", "SHAMAN"),
        8 => ("Mage", "MAGE"),
        9 => ("Warlock", "WARLOCK"),
        11 => ("Druid", "DRUID"),
        _ => ("", ""),
    }
}

fn resolve_team_id(lua: &Lua, model: &Model, arg: Value) -> Option<u32> {
    if let Ok(Some(idx)) = lua.coerce_integer(arg.clone()) {
        if (1..=3).contains(&idx) {
            return model.wrath_arena_teams.slots[(idx - 1) as usize]
                .as_ref()
                .map(|t| t.team_id)
                .filter(|&id| id != 0);
        }
    }
    if let Value::String(s) = arg {
        let needle = s.to_string_lossy();
        for team in model.wrath_arena_teams.slots.iter().flatten() {
            if team.team_id != 0 && team.name.eq_ignore_ascii_case(&needle) {
                return Some(team.team_id);
            }
        }
    }
    None
}

fn find_local_member<'a>(
    model: &Model,
    team: &'a WrathArenaTeamView,
) -> Option<&'a WrathArenaTeamMemberView> {
    let player = model.unit("player")?;
    if player.guid != 0 {
        if let Some(m) = team.members.iter().find(|m| m.guid == player.guid) {
            return Some(m);
        }
    }
    let name = player.name.as_deref()?;
    team.members
        .iter()
        .find(|m| m.name.eq_ignore_ascii_case(name))
}

fn visible_members<'a>(
    team: &'a WrathArenaTeamView,
    show_offline: bool,
) -> Vec<&'a WrathArenaTeamMemberView> {
    team.members
        .iter()
        .filter(|m| show_offline || m.online)
        .collect()
}

fn empty_arena_team_tuple() -> MultiValue {
    let mut out = MultiValue::new();
    out.push_back(Value::Nil);
    for _ in 0..21 {
        out.push_back(Value::Number(0.0));
    }
    out
}

pub(crate) fn install(lua: &Lua) -> mlua::Result<()> {
    // `GetArenaTeam(team)` (`PVPFrame.lua:198`, `ArenaTeam_Scripts.cpp`):
    // returns 22 values:
    // `(teamName, teamSize, teamRating, teamPlayed, teamWins, seasonTeamPlayed, seasonTeamWins,
    //   playerPlayed, seasonPlayerPlayed, teamRank, playerRating,
    //   bgR, bgG, bgB, emblem, emblemR, emblemG, emblemB, border, borderR, borderG, borderB)`
    // or `(nil, 0 x 21)` when empty/out of range.
    lua.globals().set(
        "GetArenaTeam",
        lua.create_function(|lua, team: Value| -> mlua::Result<MultiValue> {
            let idx =
                crate::script::binding_abi::number_arg(lua, team, "Usage: GetArenaTeam(team)")?;
            if !(1..=3).contains(&idx) {
                return Ok(empty_arena_team_tuple());
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(t) = model.wrath_arena_teams.slots[(idx - 1) as usize].as_ref() else {
                return Ok(empty_arena_team_tuple());
            };
            if t.team_id == 0 || t.name.is_empty() {
                return Ok(empty_arena_team_tuple());
            }
            let local = find_local_member(&model, t);
            let player_played = local.map_or(0, |m| m.week_games);
            let season_player_played = local.map_or(0, |m| m.season_games);
            let player_rating = local.map_or(0, |m| m.personal_rating);
            let (bg_r, bg_g, bg_b) = unpack_argb_rgb(t.background_color);
            let (em_r, em_g, em_b) = unpack_argb_rgb(t.emblem_color);
            let (bo_r, bo_g, bo_b) = unpack_argb_rgb(t.border_color);
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string(&t.name)?),
                Value::Integer(i64::from(t.team_type)),
                Value::Integer(i64::from(t.rating)),
                Value::Integer(i64::from(t.week_games)),
                Value::Integer(i64::from(t.week_wins)),
                Value::Integer(i64::from(t.season_games)),
                Value::Integer(i64::from(t.season_wins)),
                Value::Integer(i64::from(player_played)),
                Value::Integer(i64::from(season_player_played)),
                Value::Integer(i64::from(t.rank)),
                Value::Integer(i64::from(player_rating)),
                Value::Number(bg_r),
                Value::Number(bg_g),
                Value::Number(bg_b),
                Value::Integer(i64::from(t.emblem_style)),
                Value::Number(em_r),
                Value::Number(em_g),
                Value::Number(em_b),
                Value::Integer(i64::from(t.border_style)),
                Value::Number(bo_r),
                Value::Number(bo_g),
                Value::Number(bo_b),
            ]))
        })?,
    )?;

    // `GetNumArenaTeamMembers(teamIndex, showOffline)` (`PVPFrame.lua`).
    lua.globals().set(
        "GetNumArenaTeamMembers",
        lua.create_function(
            |lua, (team_index, show_offline): (Value, Option<Value>)| -> mlua::Result<i64> {
                let Some(idx) = lua.coerce_integer(team_index)? else {
                    return Ok(0);
                };
                if !(1..=3).contains(&idx) {
                    return Ok(0);
                }
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                let Some(team) = model.wrath_arena_teams.slots[(idx - 1) as usize].as_ref() else {
                    return Ok(0);
                };
                let include_offline = match show_offline {
                    Some(Value::Nil) | None => model.wrath_arena_teams.show_offline,
                    Some(Value::Boolean(b)) => b,
                    Some(Value::Integer(n)) => n != 0,
                    Some(Value::Number(n)) => n != 0.0,
                    Some(_) => true,
                };
                Ok(visible_members(team, include_offline).len() as i64)
            },
        )?,
    )?;

    // `GetArenaTeamRosterInfo(teamIndex, memberIndex)` (`PVPFrame.lua`):
    // `(name, rank, level, class, online, played, win, seasonPlayed, seasonWin, personalRating, classFileName)`.
    lua.globals().set(
        "GetArenaTeamRosterInfo",
        lua.create_function(
            |lua, (team_index, member_index): (Value, Value)| -> mlua::Result<MultiValue> {
                let (Some(t_idx), Some(m_idx)) = (
                    lua.coerce_integer(team_index)?,
                    lua.coerce_integer(member_index)?,
                ) else {
                    return Ok(MultiValue::new());
                };
                if !(1..=3).contains(&t_idx) || m_idx < 1 {
                    return Ok(MultiValue::new());
                }
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                let Some(team) = model.wrath_arena_teams.slots[(t_idx - 1) as usize].as_ref()
                else {
                    return Ok(MultiValue::new());
                };
                let members = visible_members(team, model.wrath_arena_teams.show_offline);
                let Some(m) = members.get((m_idx - 1) as usize) else {
                    return Ok(MultiValue::new());
                };
                let (class_display, class_file) = class_names(m.class_id);
                Ok(MultiValue::from_vec(vec![
                    Value::String(lua.create_string(&m.name)?),
                    Value::Integer(i64::from(m.rank)),
                    Value::Integer(i64::from(m.level)),
                    Value::String(lua.create_string(class_display)?),
                    Value::Boolean(m.online),
                    Value::Integer(i64::from(m.week_games)),
                    Value::Integer(i64::from(m.week_wins)),
                    Value::Integer(i64::from(m.season_games)),
                    Value::Integer(i64::from(m.season_wins)),
                    Value::Integer(i64::from(m.personal_rating)),
                    Value::String(lua.create_string(class_file)?),
                ]))
            },
        )?,
    )?;

    lua.globals().set(
        "GetArenaTeamRosterShowOffline",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.wrath_arena_teams.show_offline)
        })?,
    )?;

    lua.globals().set(
        "SetArenaTeamRosterShowOffline",
        lua.create_function(|lua, show: Option<Value>| {
            let flag = match show {
                Some(Value::Boolean(b)) => b,
                Some(Value::Integer(n)) => n != 0,
                Some(Value::Number(n)) => n != 0.0,
                Some(Value::Nil) | None => false,
                Some(_) => true,
            };
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if model.wrath_arena_teams.show_offline != flag {
                model.wrath_arena_teams.show_offline = flag;
                model.raise("ARENA_TEAM_ROSTER_UPDATE", Vec::new());
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "GetArenaTeamRosterSelection",
        lua.create_function(|lua, team_index: Value| -> mlua::Result<i64> {
            let Some(idx) = lua.coerce_integer(team_index)? else {
                return Ok(0);
            };
            if !(1..=3).contains(&idx) {
                return Ok(0);
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.wrath_arena_teams.selected_member[(idx - 1) as usize] as i64)
        })?,
    )?;

    lua.globals().set(
        "SetArenaTeamRosterSelection",
        lua.create_function(|lua, (team_index, member_index): (Value, Value)| {
            let (Some(t_idx), Some(m_idx)) = (
                lua.coerce_integer(team_index)?,
                lua.coerce_integer(member_index)?,
            ) else {
                return Ok(());
            };
            if (1..=3).contains(&t_idx) && m_idx >= 0 {
                let mut model = lua.app_data_mut::<Model>().expect("model app_data");
                model.wrath_arena_teams.selected_member[(t_idx - 1) as usize] = m_idx as usize;
            }
            Ok(())
        })?,
    )?;

    // `ArenaTeamRoster(teamIndex)` -> sends `CMSG_ARENA_TEAM_ROSTER` (`0x34D`).
    lua.globals().set(
        "ArenaTeamRoster",
        lua.create_function(|lua, team: Value| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let Some(team_id) = resolve_team_id(lua, &model, team) else {
                return Ok(());
            };
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                if model.wrath_scoped_commands.len() < 16 {
                    model
                        .wrath_scoped_commands
                        .push_back(WrathScopedCommand::ArenaTeamRoster {
                            team_id,
                            session_epoch,
                            world_generation,
                        });
                }
            }
            Ok(())
        })?,
    )?;

    // `ArenaTeamInviteByName(team, playerName)` -> sends `CMSG_ARENA_TEAM_INVITE` (`0x34F`).
    lua.globals().set(
        "ArenaTeamInviteByName",
        lua.create_function(|lua, (team, player_name): (Value, Option<String>)| {
            let Some(name) = player_name.filter(|s| !s.trim().is_empty()) else {
                return Ok(());
            };
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let Some(team_id) = resolve_team_id(lua, &model, team) else {
                return Ok(());
            };
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                if model.wrath_scoped_commands.len() < 16 {
                    model
                        .wrath_scoped_commands
                        .push_back(WrathScopedCommand::ArenaTeamInvite {
                            team_id,
                            player_name: name,
                            session_epoch,
                            world_generation,
                        });
                }
            }
            Ok(())
        })?,
    )?;

    // `ArenaTeamLeave(team)` -> sends `CMSG_ARENA_TEAM_LEAVE` (`0x353`).
    lua.globals().set(
        "ArenaTeamLeave",
        lua.create_function(|lua, team: Value| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let Some(team_id) = resolve_team_id(lua, &model, team) else {
                return Ok(());
            };
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                if model.wrath_scoped_commands.len() < 16 {
                    model
                        .wrath_scoped_commands
                        .push_back(WrathScopedCommand::ArenaTeamLeave {
                            team_id,
                            session_epoch,
                            world_generation,
                        });
                }
            }
            Ok(())
        })?,
    )?;

    // `ArenaTeamUninviteByName(team, playerName)` -> sends `CMSG_ARENA_TEAM_REMOVE` (`0x354`).
    lua.globals().set(
        "ArenaTeamUninviteByName",
        lua.create_function(|lua, (team, player_name): (Value, Option<String>)| {
            let Some(name) = player_name.filter(|s| !s.trim().is_empty()) else {
                return Ok(());
            };
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let Some(team_id) = resolve_team_id(lua, &model, team) else {
                return Ok(());
            };
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                if model.wrath_scoped_commands.len() < 16 {
                    model
                        .wrath_scoped_commands
                        .push_back(WrathScopedCommand::ArenaTeamRemove {
                            team_id,
                            player_name: name,
                            session_epoch,
                            world_generation,
                        });
                }
            }
            Ok(())
        })?,
    )?;

    // `ArenaTeamSetLeaderByName(team, playerName)` -> sends `CMSG_ARENA_TEAM_LEADER` (`0x356`).
    lua.globals().set(
        "ArenaTeamSetLeaderByName",
        lua.create_function(|lua, (team, player_name): (Value, Option<String>)| {
            let Some(name) = player_name.filter(|s| !s.trim().is_empty()) else {
                return Ok(());
            };
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let Some(team_id) = resolve_team_id(lua, &model, team) else {
                return Ok(());
            };
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                if model.wrath_scoped_commands.len() < 16 {
                    model
                        .wrath_scoped_commands
                        .push_back(WrathScopedCommand::ArenaTeamLeader {
                            team_id,
                            player_name: name,
                            session_epoch,
                            world_generation,
                        });
                }
            }
            Ok(())
        })?,
    )?;

    // `ArenaTeamDisband(team)` -> sends `CMSG_ARENA_TEAM_DISBAND` (`0x355`).
    lua.globals().set(
        "ArenaTeamDisband",
        lua.create_function(|lua, team: Value| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let Some(team_id) = resolve_team_id(lua, &model, team) else {
                return Ok(());
            };
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                if model.wrath_scoped_commands.len() < 16 {
                    model
                        .wrath_scoped_commands
                        .push_back(WrathScopedCommand::ArenaTeamDisband {
                            team_id,
                            session_epoch,
                            world_generation,
                        });
                }
            }
            Ok(())
        })?,
    )?;

    // `AcceptArenaTeam()` -> sends `CMSG_ARENA_TEAM_ACCEPT` (`0x351`).
    lua.globals().set(
        "AcceptArenaTeam",
        lua.create_function(|lua, ()| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            model.wrath_arena_teams.pending_invite = None;
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                if model.wrath_scoped_commands.len() < 16 {
                    model
                        .wrath_scoped_commands
                        .push_back(WrathScopedCommand::ArenaTeamAccept {
                            session_epoch,
                            world_generation,
                        });
                }
            }
            Ok(())
        })?,
    )?;

    // `DeclineArenaTeam()` -> sends `CMSG_ARENA_TEAM_DECLINE` (`0x352`).
    lua.globals().set(
        "DeclineArenaTeam",
        lua.create_function(|lua, ()| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            model.wrath_arena_teams.pending_invite = None;
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                if model.wrath_scoped_commands.len() < 16 {
                    model
                        .wrath_scoped_commands
                        .push_back(WrathScopedCommand::ArenaTeamDecline {
                            session_epoch,
                            world_generation,
                        });
                }
            }
            Ok(())
        })?,
    )?;

    // `IsArenaTeamCaptain(teamIndex)` (`PVPFrame.lua`, `UnitPopup.lua`).
    lua.globals().set(
        "IsArenaTeamCaptain",
        lua.create_function(|lua, team_index: Value| -> mlua::Result<bool> {
            let Some(idx) = lua.coerce_integer(team_index)? else {
                return Ok(false);
            };
            if !(1..=3).contains(&idx) {
                return Ok(false);
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(team) = model.wrath_arena_teams.slots[(idx - 1) as usize].as_ref() else {
                return Ok(false);
            };
            Ok(find_local_member(&model, team).is_some_and(|m| m.rank == 0))
        })?,
    )?;

    Ok(())
}

impl super::UiScript {
    /// Project Arena Team bracket slots and return `(team_changed, roster_changed)`.
    pub fn set_wrath_arena_teams(
        &mut self,
        slots: [Option<WrathArenaTeamView>; 3],
        revision: u64,
        roster_revision: u64,
    ) -> (bool, bool) {
        let mut model = self.model_mut();
        let team_changed = revision != 0 && revision != model.wrath_arena_teams.revision;
        let roster_changed =
            roster_revision != 0 && roster_revision != model.wrath_arena_teams.roster_revision;
        if team_changed || roster_changed {
            model.wrath_arena_teams.slots = slots;
            if team_changed {
                model.wrath_arena_teams.revision = revision;
            }
            if roster_changed {
                model.wrath_arena_teams.roster_revision = roster_revision;
            }
        }
        (team_changed, roster_changed)
    }

    /// Project a pending `SMSG_ARENA_TEAM_INVITE` (`0x350`). Returns `Some((inviter, team_name))`
    /// once per new `invite_revision` so the app feed can fire `ARENA_TEAM_INVITE_REQUEST`.
    pub fn set_wrath_arena_team_invite(
        &mut self,
        invite: Option<(String, String)>,
        invite_revision: u64,
    ) -> Option<(String, String)> {
        let mut model = self.model_mut();
        if invite_revision == 0 || invite_revision == model.wrath_arena_teams.invite_revision {
            return None;
        }
        model.wrath_arena_teams.invite_revision = invite_revision;
        model.wrath_arena_teams.pending_invite = invite.clone();
        invite
    }
}

#[cfg(test)]
mod tests {
    use super::{WrathArenaTeamMemberView, WrathArenaTeamView};
    use crate::script::{UiScript, UiTarget, UnitState, WrathScopedCommand};

    #[test]
    fn arena_team_getters_roster_filtering_captain_and_scoped_commands() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_wrath_scope(3, 9);
        s.set_unit(
            "player",
            Some(UnitState {
                exists: true,
                has_object: true,
                guid: 0x101,
                name: Some("Firna".into()),
                ..Default::default()
            }),
        );

        // Empty slot keeps the exact 22-value `(nil, 0 x 21)` shape and usage error.
        assert_eq!(
            s.eval::<i64>("return select('#', GetArenaTeam(1))")
                .unwrap(),
            22
        );
        assert!(s.eval::<bool>("return GetArenaTeam(1) == nil").unwrap());
        assert!(s.run("GetArenaTeam('bad')").is_err());

        let team = WrathArenaTeamView {
            team_id: 42,
            name: "Northshire Blades".into(),
            team_type: 2,
            rating: 1850,
            week_games: 10,
            week_wins: 8,
            season_games: 40,
            season_wins: 30,
            rank: 12,
            background_color: 0xFF_FF_80_00,
            emblem_style: 4,
            emblem_color: 0xFF_00_FF_00,
            border_style: 2,
            border_color: 0xFF_00_00_FF,
            members: vec![
                WrathArenaTeamMemberView {
                    guid: 0x101,
                    name: "Firna".into(),
                    rank: 0,
                    level: 80,
                    class_id: 1,
                    online: true,
                    week_games: 10,
                    week_wins: 8,
                    season_games: 35,
                    season_wins: 27,
                    personal_rating: 1842,
                },
                WrathArenaTeamMemberView {
                    guid: 0x202,
                    name: "Bram".into(),
                    rank: 1,
                    level: 80,
                    class_id: 5,
                    online: false,
                    week_games: 5,
                    week_wins: 4,
                    season_games: 20,
                    season_wins: 15,
                    personal_rating: 1790,
                },
            ],
        };
        assert_eq!(
            s.set_wrath_arena_teams([Some(team), None, None], 1, 1),
            (true, true)
        );

        let (name, size, rating, played, wins, s_played, s_wins, p_played, sp_played, rank, p_rat): (
            String,
            i64,
            i64,
            i64,
            i64,
            i64,
            i64,
            i64,
            i64,
            i64,
            i64,
        ) = s
            .eval(
                "local a,b,c,d,e,f,g,h,i,j,k = GetArenaTeam(1); return a,b,c,d,e,f,g,h,i,j,k",
            )
            .unwrap();
        assert_eq!(name, "Northshire Blades");
        assert_eq!(
            (
                size, rating, played, wins, s_played, s_wins, p_played, sp_played, rank, p_rat
            ),
            (2, 1850, 10, 8, 40, 30, 10, 35, 12, 1842)
        );
        assert_eq!(
            s.eval::<i64>("return select('#', GetArenaTeam(1))")
                .unwrap(),
            22
        );
        let (bg_r, em_style, em_g, bo_style, bo_b): (f64, i64, f64, i64, f64) = s
            .eval(
                "local _,_,_,_,_,_,_,_,_,_,_,bgr,_,_,ems,_,emg,_,bos,_,_,bob = GetArenaTeam(1); return bgr,ems,emg,bos,bob",
            )
            .unwrap();
        assert!((bg_r - 1.0).abs() < 1e-6);
        assert_eq!(em_style, 4);
        assert!((em_g - 1.0).abs() < 1e-6);
        assert_eq!(bo_style, 2);
        assert!((bo_b - 1.0).abs() < 1e-6);

        assert!(s.eval::<bool>("return IsArenaTeamCaptain(1)").unwrap());
        assert!(!s.eval::<bool>("return IsArenaTeamCaptain(2)").unwrap());
        assert_eq!(
            s.eval::<i64>("return GetNumArenaTeamMembers(1, 1)")
                .unwrap(),
            2
        );
        assert_eq!(
            s.eval::<i64>("return GetNumArenaTeamMembers(1, 0)")
                .unwrap(),
            1
        );

        let (m_name, m_rank, m_lvl, m_cls, m_online, m_pr, m_file): (
            String,
            i64,
            i64,
            String,
            bool,
            i64,
            String,
        ) = s
            .eval(
                "local n,r,l,c,o,_,_,_,_,pr,cf = GetArenaTeamRosterInfo(1, 2); return n,r,l,c,o,pr,cf",
            )
            .unwrap();
        assert_eq!(
            (m_name, m_rank, m_lvl, m_cls, m_online, m_pr, m_file),
            ("Bram".into(), 1, 80, "Priest".into(), false, 1790, "PRIEST".into())
        );

        s.run(
            r#"
            SetArenaTeamRosterShowOffline(false)
            ArenaTeamRoster(1)
            ArenaTeamInviteByName(1, "Newcomer")
            ArenaTeamUninviteByName("Northshire Blades", "Bram")
            ArenaTeamSetLeaderByName(1, "Bram")
            ArenaTeamLeave(1)
            ArenaTeamDisband(1)
            AcceptArenaTeam()
            DeclineArenaTeam()
            "#,
        )
        .unwrap();
        assert!(!s
            .eval::<bool>("return GetArenaTeamRosterShowOffline()")
            .unwrap());
        assert_eq!(
            s.eval::<i64>("return GetNumArenaTeamMembers(1)").unwrap(),
            1
        );

        let cmds = s.take_wrath_scoped_commands();
        assert_eq!(
            cmds,
            vec![
                WrathScopedCommand::ArenaTeamRoster {
                    team_id: 42,
                    session_epoch: 3,
                    world_generation: 9,
                },
                WrathScopedCommand::ArenaTeamInvite {
                    team_id: 42,
                    player_name: "Newcomer".into(),
                    session_epoch: 3,
                    world_generation: 9,
                },
                WrathScopedCommand::ArenaTeamRemove {
                    team_id: 42,
                    player_name: "Bram".into(),
                    session_epoch: 3,
                    world_generation: 9,
                },
                WrathScopedCommand::ArenaTeamLeader {
                    team_id: 42,
                    player_name: "Bram".into(),
                    session_epoch: 3,
                    world_generation: 9,
                },
                WrathScopedCommand::ArenaTeamLeave {
                    team_id: 42,
                    session_epoch: 3,
                    world_generation: 9,
                },
                WrathScopedCommand::ArenaTeamDisband {
                    team_id: 42,
                    session_epoch: 3,
                    world_generation: 9,
                },
                WrathScopedCommand::ArenaTeamAccept {
                    session_epoch: 3,
                    world_generation: 9,
                },
                WrathScopedCommand::ArenaTeamDecline {
                    session_epoch: 3,
                    world_generation: 9,
                },
            ]
        );
    }
}
