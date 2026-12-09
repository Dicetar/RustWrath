//! Projects the decoded 12340 arena-team slots from [`WrathWorldView`] into the Wrath UI VM,
//! firing `ARENA_TEAM_UPDATE` on a query/stats change and `ARENA_TEAM_ROSTER_UPDATE` on a
//! roster change, as `ArenaTeamFrame`'s handlers expect.

use benilla_ui::script::{UiTarget, WrathArenaTeamView};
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
        let (team_changed, roster_changed) =
            script.set_wrath_arena_teams(slots, teams.revision, teams.roster_revision);
        if team_changed {
            fires.post("ARENA_TEAM_UPDATE", Vec::new());
        }
        if roster_changed {
            fires.post("ARENA_TEAM_ROSTER_UPDATE", Vec::new());
        }
    });
}
