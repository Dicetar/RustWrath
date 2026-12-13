//! 3.3.5a (build 12340) Arena Teams UI state and Lua natives (`PVPFrame.lua`).
//!
//! Backed by live server packets (`SMSG_ARENA_TEAM_QUERY_RESPONSE` `0x34C`,
//! `SMSG_ARENA_TEAM_ROSTER` `0x34E`, `SMSG_ARENA_TEAM_STATS` `0x35B`) decoded in
//! `benilla-protocol-wrath` and projected by `benilla-app`'s
//! `ui_script::wrath_arena_team_feed`. Outbound team verbs (roster request, invite, leave,
//! disband, accept/decline) are a separate slice and are not wired here.

use mlua::{Lua, MultiValue, Value};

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

/// A transient arena-team notice projected to the UI: an invite, a broadcast event, or a
/// command result. `ui_script::wrath_arena_team_feed` fires the matching event once per notice
/// revision.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum WrathArenaTeamNotice {
    Invite {
        inviter: String,
        team: String,
    },
    Event {
        event: u8,
        strings: Vec<String>,
    },
    CommandResult {
        action: u32,
        team: String,
        player: String,
        error: u32,
    },
}

/// Host-side Arena Teams UI state held on [`Model`].
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WrathArenaTeamsUiState {
    pub slots: [Option<WrathArenaTeamView>; 3],
    pub show_offline: bool,
    pub selected_member: [usize; 3],
    pub revision: u64,
    pub roster_revision: u64,
    pub notice: Option<WrathArenaTeamNotice>,
    pub notice_revision: u64,
}

impl Default for WrathArenaTeamsUiState {
    fn default() -> Self {
        Self {
            slots: [None, None, None],
            show_offline: true,
            selected_member: [0; 3],
            revision: 0,
            roster_revision: 0,
            notice: None,
            notice_revision: 0,
        }
    }
}

impl WrathArenaTeamsUiState {
    pub fn clear(&mut self) {
        self.slots = [None, None, None];
        self.selected_member = [0; 3];
        self.revision = 0;
        self.roster_revision = 0;
        self.notice = None;
        self.notice_revision = 0;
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

fn find_local_member<'a>(
    model: &Model,
    team: &'a WrathArenaTeamView,
) -> Option<&'a WrathArenaTeamMemberView> {
    let player = model.unit("player")?;
    if player.guid != 0 {
        if let Some(member) = team.members.iter().find(|m| m.guid == player.guid) {
            return Some(member);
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

/// Resolve a 1-based team index to its cached id, or 0 when out of range or unpopulated,
/// mirroring `Script_ArenaTeam*`'s `index >= 3 ? 0 : m_arenaTeams[index].m_teamId`.
fn team_id_for(model: &Model, team: i64) -> u32 {
    let idx = team - 1;
    if (0..3).contains(&idx) {
        model.wrath_arena_teams.slots[idx as usize]
            .as_ref()
            .map_or(0, |t| t.team_id)
    } else {
        0
    }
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

    // Outbound team verbs (`ArenaTeam_Scripts.cpp`): each resolves the 1-based team index to
    // its cached id and queues the scoped `CMSG_ARENA_TEAM_*` command. A stale or empty scope
    // drops the verb; an out-of-range index sends team id 0, as the reference does.
    lua.globals().set(
        "ArenaTeamRoster",
        lua.create_function(|lua, team: Value| -> mlua::Result<()> {
            let Some(idx) = lua.coerce_integer(team)? else {
                return Ok(());
            };
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let team_id = team_id_for(&model, idx);
            let Some((session_epoch, world_generation)) = model.wrath_scope else {
                return Ok(());
            };
            if model.wrath_scoped_commands.len() < 16 {
                model.wrath_scoped_commands.push_back(
                    super::model::WrathScopedCommand::ArenaTeamRoster {
                        team_id,
                        session_epoch,
                        world_generation,
                    },
                );
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "ArenaTeamLeave",
        lua.create_function(|lua, team: Value| -> mlua::Result<()> {
            let Some(idx) = lua.coerce_integer(team)? else {
                return Ok(());
            };
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let team_id = team_id_for(&model, idx);
            let Some((session_epoch, world_generation)) = model.wrath_scope else {
                return Ok(());
            };
            if model.wrath_scoped_commands.len() < 16 {
                model.wrath_scoped_commands.push_back(
                    super::model::WrathScopedCommand::ArenaTeamLeave {
                        team_id,
                        session_epoch,
                        world_generation,
                    },
                );
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "ArenaTeamDisband",
        lua.create_function(|lua, team: Value| -> mlua::Result<()> {
            let Some(idx) = lua.coerce_integer(team)? else {
                return Ok(());
            };
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let team_id = team_id_for(&model, idx);
            let Some((session_epoch, world_generation)) = model.wrath_scope else {
                return Ok(());
            };
            if model.wrath_scoped_commands.len() < 16 {
                model.wrath_scoped_commands.push_back(
                    super::model::WrathScopedCommand::ArenaTeamDisband {
                        team_id,
                        session_epoch,
                        world_generation,
                    },
                );
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "ArenaTeamInviteByName",
        lua.create_function(|lua, (team, name): (Value, Value)| -> mlua::Result<()> {
            let Some(idx) = lua.coerce_integer(team)? else {
                return Ok(());
            };
            let name = match lua.coerce_string(name)? {
                Some(s) => s.to_string_lossy(),
                None => return Ok(()),
            };
            if name.is_empty() {
                return Ok(());
            }
            if name.len() > 48 {
                return Err(mlua::Error::runtime("Name too long"));
            }
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let team_id = team_id_for(&model, idx);
            let Some((session_epoch, world_generation)) = model.wrath_scope else {
                return Ok(());
            };
            if model.wrath_scoped_commands.len() < 16 {
                model.wrath_scoped_commands.push_back(
                    super::model::WrathScopedCommand::ArenaTeamInviteByName {
                        team_id,
                        name,
                        session_epoch,
                        world_generation,
                    },
                );
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "ArenaTeamUninviteByName",
        lua.create_function(|lua, (team, name): (Value, Value)| -> mlua::Result<()> {
            let Some(idx) = lua.coerce_integer(team)? else {
                return Ok(());
            };
            let name = match lua.coerce_string(name)? {
                Some(s) => s.to_string_lossy(),
                None => return Ok(()),
            };
            if name.is_empty() {
                return Ok(());
            }
            if name.len() > 48 {
                return Err(mlua::Error::runtime("Name too long"));
            }
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let team_id = team_id_for(&model, idx);
            let Some((session_epoch, world_generation)) = model.wrath_scope else {
                return Ok(());
            };
            if model.wrath_scoped_commands.len() < 16 {
                model.wrath_scoped_commands.push_back(
                    super::model::WrathScopedCommand::ArenaTeamUninviteByName {
                        team_id,
                        name,
                        session_epoch,
                        world_generation,
                    },
                );
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "ArenaTeamSetLeaderByName",
        lua.create_function(|lua, (team, name): (Value, Value)| -> mlua::Result<()> {
            let Some(idx) = lua.coerce_integer(team)? else {
                return Ok(());
            };
            let name = match lua.coerce_string(name)? {
                Some(s) => s.to_string_lossy(),
                None => return Ok(()),
            };
            if name.is_empty() {
                return Ok(());
            }
            if name.len() > 48 {
                return Err(mlua::Error::runtime("Name too long"));
            }
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let team_id = team_id_for(&model, idx);
            let Some((session_epoch, world_generation)) = model.wrath_scope else {
                return Ok(());
            };
            if model.wrath_scoped_commands.len() < 16 {
                model.wrath_scoped_commands.push_back(
                    super::model::WrathScopedCommand::ArenaTeamSetLeaderByName {
                        team_id,
                        name,
                        session_epoch,
                        world_generation,
                    },
                );
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "AcceptArenaTeam",
        lua.create_function(|lua, ()| -> mlua::Result<()> {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let Some((session_epoch, world_generation)) = model.wrath_scope else {
                return Ok(());
            };
            if model.wrath_scoped_commands.len() < 16 {
                model.wrath_scoped_commands.push_back(
                    super::model::WrathScopedCommand::AcceptArenaTeam {
                        session_epoch,
                        world_generation,
                    },
                );
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "DeclineArenaTeam",
        lua.create_function(|lua, ()| -> mlua::Result<()> {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let Some((session_epoch, world_generation)) = model.wrath_scope else {
                return Ok(());
            };
            if model.wrath_scoped_commands.len() < 16 {
                model.wrath_scoped_commands.push_back(
                    super::model::WrathScopedCommand::DeclineArenaTeam {
                        session_epoch,
                        world_generation,
                    },
                );
            }
            Ok(())
        })?,
    )?;

    Ok(())
}

impl super::UiScript {
    /// Project Arena Team bracket slots and the latest transient notice, returning
    /// `(team_changed, roster_changed, notice_changed)`. A reset (all revisions 0) clears the
    /// stored slots and notice.
    pub fn set_wrath_arena_teams(
        &mut self,
        slots: [Option<WrathArenaTeamView>; 3],
        revision: u64,
        roster_revision: u64,
        notice: Option<WrathArenaTeamNotice>,
        notice_revision: u64,
    ) -> (bool, bool, bool) {
        let mut model = self.model_mut();
        if revision == 0 && roster_revision == 0 && notice_revision == 0 {
            if model.wrath_arena_teams.revision != 0
                || model.wrath_arena_teams.roster_revision != 0
                || model.wrath_arena_teams.notice_revision != 0
            {
                model.wrath_arena_teams.clear();
            }
            return (false, false, false);
        }
        let team_changed = revision != model.wrath_arena_teams.revision;
        let roster_changed = roster_revision != model.wrath_arena_teams.roster_revision;
        let notice_changed = notice_revision != model.wrath_arena_teams.notice_revision;
        if team_changed || roster_changed {
            model.wrath_arena_teams.slots = slots;
            if team_changed {
                model.wrath_arena_teams.revision = revision;
            }
            if roster_changed {
                model.wrath_arena_teams.roster_revision = roster_revision;
            }
        }
        if notice_changed {
            model.wrath_arena_teams.notice = notice;
            model.wrath_arena_teams.notice_revision = notice_revision;
        }
        drop(model);
        if team_changed || roster_changed {
            apply_roster_sort(&self.lua);
        }
        (team_changed, roster_changed, notice_changed)
    }
}

/// The roster headers clicked, latest first, each with whether it is flipped
/// (`CGArenaTeamInfo::m_sortOrder`).
#[derive(Default)]
struct RosterSort(Vec<(usize, bool)>);

/// The roster's columns in the reference's numbering.
const ROSTER_COLUMNS: [&str; 7] = [
    "name",
    "class",
    "played",
    "won",
    "seasonplayed",
    "seasonwon",
    "rating",
];

/// One column's own first order: the figures from the top, the words from A.
fn compare_members(
    column: usize,
    a: &WrathArenaTeamMemberView,
    b: &WrathArenaTeamMemberView,
) -> std::cmp::Ordering {
    match column {
        0 => a.name.cmp(&b.name),
        1 => class_names(a.class_id).0.cmp(class_names(b.class_id).0),
        2 => b.week_games.cmp(&a.week_games),
        3 => b.week_wins.cmp(&a.week_wins),
        4 => b.season_games.cmp(&a.season_games),
        5 => b.season_wins.cmp(&a.season_wins),
        _ => b.personal_rating.cmp(&a.personal_rating),
    }
}

/// Order each team's members by the headers clicked; the selected row follows its member.
fn apply_roster_sort(lua: &Lua) {
    let Some(sort) = lua.app_data_ref::<RosterSort>() else {
        return;
    };
    if sort.0.is_empty() {
        return;
    }
    let mut model = lua.app_data_mut::<Model>().expect("model app_data");
    let teams = &mut model.wrath_arena_teams;
    for (team, selected) in teams.slots.iter_mut().zip(&mut teams.selected_member) {
        let Some(team) = team else { continue };
        let chosen = selected.checked_sub(1).and_then(|i| {
            visible_members(team, teams.show_offline)
                .get(i)
                .map(|m| m.guid)
        });
        team.members.sort_by(|a, b| {
            sort.0
                .iter()
                .map(|&(column, flipped)| {
                    let order = compare_members(column, a, b);
                    if flipped {
                        order.reverse()
                    } else {
                        order
                    }
                })
                .find(|order| order.is_ne())
                .unwrap_or(std::cmp::Ordering::Equal)
        });
        if let Some(guid) = chosen {
            *selected = visible_members(team, teams.show_offline)
                .iter()
                .position(|m| m.guid == guid)
                .map_or(0, |i| i + 1);
        }
    }
}

/// The arena team window's sort, its close, and whether the player has a team
/// (`ArenaTeamInfo_Scripts.cpp`).
pub(super) fn install_wrath(lua: &Lua) -> mlua::Result<()> {
    let g = lua.globals();
    lua.set_app_data(RosterSort::default());
    // SortArenaTeamRoster("type") (`0x5A3490`): an unknown word sorts by name.
    g.set(
        "SortArenaTeamRoster",
        lua.create_function(|lua, kind: Value| {
            let kind =
                super::binding_abi::string_arg(lua, kind, "Usgae: SortArenaTeamRoster(\"type\")")?;
            let column = ROSTER_COLUMNS
                .iter()
                .position(|name| name.eq_ignore_ascii_case(&kind))
                .unwrap_or(0);
            if let Some(mut sort) = lua.app_data_mut::<RosterSort>() {
                let at = sort.0.iter().position(|&(held, _)| held == column);
                let flipped = match at {
                    Some(0) => !sort.0.remove(0).1,
                    Some(i) => sort.0.remove(i).1,
                    None => false,
                };
                sort.0.insert(0, (column, flipped));
            }
            apply_roster_sort(lua);
            super::tick::fire_event_into(lua, "ARENA_TEAM_ROSTER_UPDATE", Vec::new());
            Ok(())
        })?,
    )?;
    // CloseArenaTeamRoster() (`0x5A22A0`) is empty in the reference: the window only hides.
    g.set("CloseArenaTeamRoster", lua.create_function(|_, ()| Ok(()))?)?;
    // IsInArenaTeam() (`0x5A1FB0`).
    g.set(
        "IsInArenaTeam",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model
                .wrath_arena_teams
                .slots
                .iter()
                .flatten()
                .any(|team| team.team_id != 0))
        })?,
    )?;
    // SortBGList() (`0x54C9F0`): the random battleground first, then the holiday's, then by
    // number. The reference's third key, the lowest level each takes, is not held here.
    g.set(
        "SortBGList",
        lua.create_function(|lua, ()| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            model
                .wrath_battleground_types
                .sort_by_key(|bg| (bg.id != 32, !bg.is_holiday, bg.id));
            Ok(true)
        })?,
    )?;
    // RequestBattlegroundInstanceInfo(index) (`0x54E6D0`): `CMSG_BATTLEFIELD_LIST` for one row.
    g.set(
        "RequestBattlegroundInstanceInfo",
        lua.create_function(|lua, index: Value| {
            let index = super::binding_abi::index_arg32(
                lua,
                index,
                "Usage: RequestBattlegroundInstanceInfo(index)",
            )?;
            let (id, no_gain) = {
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                let id = model
                    .wrath_battleground_types
                    .get(index.wrapping_sub(1) as usize)
                    .map(|bg| bg.id);
                // `PLAYER_FLAGS_NO_XP_GAIN`, whose battlegrounds are listed apart.
                let no_gain = model
                    .unit("player")
                    .is_some_and(|unit| (unit.player_flags >> 25) & 1 != 0);
                (id, no_gain)
            };
            if let Some(id) = id {
                let mut body = id.to_le_bytes().to_vec();
                // Asked from the PvP window.
                body.extend([1, u8::from(no_gain)]);
                super::wrath_outbox::send(lua, super::wrath_outbox::CMSG_BATTLEFIELD_LIST, body);
            }
            Ok(())
        })?,
    )?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::{WrathArenaTeamMemberView, WrathArenaTeamView};
    use crate::script::{UiScript, UiTarget, UnitState};

    #[test]
    fn arena_team_getters_roster_filtering_and_captain() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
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
            s.set_wrath_arena_teams([Some(team), None, None], 1, 1, None, 0),
            (true, true, false)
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
            (size, rating, played, wins, s_played, s_wins, p_played, sp_played, rank, p_rat),
            (2, 1850, 10, 8, 40, 30, 10, 35, 12, 1842)
        );
        assert_eq!(
            s.eval::<i64>("return select('#', GetArenaTeam(1))")
                .unwrap(),
            22
        );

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
            (
                "Bram".into(),
                1,
                80,
                "Priest".into(),
                false,
                1790,
                "PRIEST".into()
            )
        );

        // A reset clears the slots.
        assert_eq!(
            s.set_wrath_arena_teams([None, None, None], 0, 0, None, 0),
            (false, false, false)
        );
        assert!(s.eval::<bool>("return GetArenaTeam(1) == nil").unwrap());
    }

    #[test]
    fn outbound_verbs_resolve_the_index_and_queue_scoped_commands() {
        use crate::script::WrathScopedCommand as C;
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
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
        let team = WrathArenaTeamView {
            team_id: 42,
            name: "Northshire Blades".into(),
            team_type: 2,
            ..Default::default()
        };
        assert_eq!(
            s.set_wrath_arena_teams([Some(team), None, None], 1, 1, None, 0),
            (true, true, false)
        );
        s.set_wrath_scope(3, 5);

        s.run("ArenaTeamRoster(1)").unwrap();
        s.run("ArenaTeamLeave(1)").unwrap();
        s.run("ArenaTeamDisband(2)").unwrap();
        s.run("ArenaTeamInviteByName(1, 'Bram')").unwrap();
        s.run("AcceptArenaTeam()").unwrap();
        s.run("DeclineArenaTeam()").unwrap();

        let cmds = s.take_wrath_scoped_commands();
        assert_eq!(cmds.len(), 6);
        assert!(matches!(
            &cmds[0],
            C::ArenaTeamRoster {
                team_id: 42,
                session_epoch: 3,
                world_generation: 5
            }
        ));
        assert!(matches!(
            &cmds[1],
            C::ArenaTeamLeave {
                team_id: 42,
                session_epoch: 3,
                world_generation: 5
            }
        ));
        assert!(matches!(&cmds[2], C::ArenaTeamDisband { team_id: 0, .. }));
        assert!(matches!(
            &cmds[5],
            C::DeclineArenaTeam {
                session_epoch: 3,
                world_generation: 5
            }
        ));

        // An empty or non-string name drops the verb without queuing.
        s.run("ArenaTeamInviteByName(1, '')").unwrap();
        s.run("ArenaTeamInviteByName(1, nil)").unwrap();
        assert!(s.take_wrath_scoped_commands().is_empty());
    }

    #[test]
    fn notices_surface_the_invite_and_command_result_once_each() {
        use crate::script::WrathArenaTeamNotice as N;
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();

        let invite = Some(N::Invite {
            inviter: "Bram".into(),
            team: "Northshire Blades".into(),
        });
        assert_eq!(
            s.set_wrath_arena_teams([None, None, None], 0, 0, invite, 1),
            (false, false, true)
        );
        // The same revision does not re-fire, even with a different notice payload.
        assert_eq!(
            s.set_wrath_arena_teams([None, None, None], 0, 0, None, 1),
            (false, false, false)
        );

        let result = Some(N::CommandResult {
            action: 3,
            team: "Northshire Blades".into(),
            player: "Firna".into(),
            error: 0,
        });
        assert_eq!(
            s.set_wrath_arena_teams([None, None, None], 0, 0, result, 2),
            (false, false, true)
        );
    }
}
