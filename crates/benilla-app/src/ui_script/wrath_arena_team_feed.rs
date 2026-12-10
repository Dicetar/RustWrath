//! Projects the decoded 12340 arena-team slots and transient notices from [`WrathWorldView`]
//! into the Wrath UI VM: `ARENA_TEAM_UPDATE` on a query/stats change, `ARENA_TEAM_ROSTER_UPDATE`
//! on a roster change, and the invite/command-result events on a notice, as `ArenaTeamFrame`'s
//! handlers expect.

use benilla_ui::script::{ScriptValue, UiTarget, WrathArenaTeamNotice, WrathArenaTeamView};
use bevy::prelude::*;

use crate::script_calls::VmWith;
use crate::wrath::WrathWorldView;

pub(crate) fn feed(mut vm: VmWith<Option<Res<'static, WrathWorldView>>>) {
    vm.feed(|script, world, fires| {
        let Some(script) = script.filter(|script| script.target() == UiTarget::Wrath335) else {
            return;
        };
        let Some(world) = world else {
            return;
        };
        let teams = &world.arena_teams;
        let slots: [Option<WrathArenaTeamView>; 3] =
            std::array::from_fn(|index| teams.slots[index].clone());
        let (team_changed, roster_changed, notice_changed) = script.set_wrath_arena_teams(
            slots,
            teams.revision,
            teams.roster_revision,
            teams.notice.clone(),
            teams.notice_revision,
        );
        if team_changed {
            fires.post("ARENA_TEAM_UPDATE", Vec::new());
        }
        if roster_changed {
            fires.post("ARENA_TEAM_ROSTER_UPDATE", Vec::new());
        }
        if notice_changed {
            if let Some(notice) = &teams.notice {
                match notice {
                    // `Script_ArenaTeamRoster`/`Packet_SMSG_ARENA_TEAM_INVITE` signal
                    // `ARENA_TEAM_INVITE_REQUEST` with the inviter and team name.
                    WrathArenaTeamNotice::Invite { inviter, team } => fires.post(
                        "ARENA_TEAM_INVITE_REQUEST",
                        vec![
                            ScriptValue::Str(inviter.clone()),
                            ScriptValue::Str(team.clone()),
                        ],
                    ),
                    // A membership broadcast leaves the roster stale; the stock handler re-asks
                    // the roster (`CGArenaTeamInfo::UpdateRoster`), which the UI signals here.
                    WrathArenaTeamNotice::Event { .. } => {
                        fires.post("ARENA_TEAM_ROSTER_UPDATE", Vec::new());
                    }
                    WrathArenaTeamNotice::CommandResult {
                        action,
                        team,
                        player,
                        error,
                    } => fires.post(
                        "ARENA_TEAM_COMMAND_RESULT",
                        vec![
                            ScriptValue::Int(i64::from(*action)),
                            ScriptValue::Str(team.clone()),
                            ScriptValue::Str(player.clone()),
                            ScriptValue::Int(i64::from(*error)),
                        ],
                    ),
                }
            }
        }
    });
}
