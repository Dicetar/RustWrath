//! The client's live passes: where a new `benilla-app` system goes so a live patch can add it
//! (ADR-0002, "Live code").
//!
//! The schedule is built once, at startup, so a new `add_systems` line (or a new
//! parameter on a scheduled system) waits for the next restart. Each pass here is one
//! exclusive system registered at startup at a fixed point of the frame; its body is a list of
//! [`live::run`] calls, and a patch that adds a line to a body adds that system to the running
//! client. A system run this way keeps its `Local`s and change detection between frames, as a
//! scheduled one does ([`live::run`]).
//!
//! Pick the pass by what the system must see and who must see it:
//!
//! - [`feed_pass`]: in [`UiFeed`], after this frame's packets are applied and before the UI tick.
//!   A push the Lua must see this frame (a new event, a new store a native reads). It also runs
//!   [`live::share_tables`], which keeps the process-wide tables through a patch.
//! - [`before_control_pass`]: in the world's input stage, before the player controller reads the
//!   aim, the camera rig and the movement queue. In world only.
//! - [`after_control_pass`]: right after the controller moved the player. In world only.
//! - [`drain_pass`]: in [`UiDrain`], after the UI tick: a drain of what the Lua asked for (a
//!   send, a sound, a window's verb).
//! - [`post_update_pass`]: in `PostUpdate`, after the frame's game logic, before rendering
//!   extracts it.
//!
//! The Souls crate has its own dispatchers (`claim_pass` and the rest in `benilla-souls`); Souls
//! work goes there. A system that must sit at another exact point of the frame still needs an
//! `add_systems` line and a restart: say so before landing it.
//!
//! The passes run in every build, `play` and release included: a system added here is game code,
//! not a development aid. An empty pass costs one exclusive step a frame.

use benilla_world::schedule::WorldStage;
use bevy::prelude::*;

use crate::live;
use crate::player::PlayerControlSet;
use crate::ui_script::{UiDrain, UiFeed};

/// Registers the passes. Part of `LiveCodePlugin`, so every client has them.
pub(crate) fn add_passes(app: &mut App) {
    app.add_systems(
        Update,
        (
            feed_pass.in_set(UiFeed),
            before_control_pass
                .in_set(WorldStage::Input)
                .before(PlayerControlSet)
                .in_set(crate::client_state::InWorldGated),
            after_control_pass
                .in_set(WorldStage::Input)
                .after(PlayerControlSet)
                .in_set(crate::client_state::InWorldGated),
            drain_pass.in_set(UiDrain),
        ),
    )
    .add_systems(PostUpdate, post_update_pass);
}

/// Pushes the UI tick must see this frame. One `live::run(world, system);` line per system.
pub(crate) fn feed_pass(world: &mut World) {
    // First, so the frame after a patch has the tables again.
    live::share_tables(world);
}

/// Before the player controller, in world.
pub(crate) fn before_control_pass(world: &mut World) {
    let _ = world;
}

/// After the player controller, in world.
pub(crate) fn after_control_pass(world: &mut World) {
    let _ = world;
}

/// Drains of what the UI tick asked for.
pub(crate) fn drain_pass(world: &mut World) {
    live::run(world, crate::wrath_outbox::bridge);
}

/// After the frame's game logic.
pub(crate) fn post_update_pass(world: &mut World) {
    #[cfg(feature = "dev")]
    crate::perf::change_census(world);
    let _ = world;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[derive(Resource, Default)]
    struct Runs(u32);

    fn count(mut runs: ResMut<Runs>) {
        runs.0 += 1;
    }

    /// The passes are in the schedules they name, and a system run from a pass's body runs each
    /// frame, as a line a patch adds would.
    #[test]
    fn the_passes_are_scheduled_and_run_their_systems() {
        let mut app = App::new();
        add_passes(&mut app);
        fn count_in(app: &App, label: impl bevy::ecs::schedule::ScheduleLabel) -> usize {
            app.get_schedule(label)
                .expect("the pass's schedule exists")
                .graph()
                .systems
                .iter()
                .count()
        }
        assert_eq!(
            count_in(&app, Update),
            4,
            "feed, before/after control, drain"
        );
        assert_eq!(count_in(&app, PostUpdate), 1, "post-update");

        app.init_resource::<Runs>();
        app.add_systems(Update, |world: &mut World| live::run(world, count));
        app.update();
        app.update();
        assert_eq!(app.world().resource::<Runs>().0, 2);
    }
}
