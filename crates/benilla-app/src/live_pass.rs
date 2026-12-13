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
    live::run(world, crate::wrath_sockets::feed);
    live::run(world, crate::wrath_calendar_days::feed);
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
    retire_archetypes(world);
    single_thread_schedules(world);
}

/// Puts the main world's remaining schedules on the single-threaded executor, once. `Update` and
/// `PostUpdate` start there (`benilla_client::launch`); the multi-threaded one hands each system to
/// a worker and sleeps until it answers. In the owner's session of 2026-12-13, with other programs
/// on every core, the small schedules around those two cost 1.4 ms a frame, 0.8 of it asleep.
///
/// A schedule that is running is out of `Schedules` and keeps its executor. `WOW_MT_SMALL=1` leaves
/// them all alone, to measure.
fn single_thread_schedules(world: &mut World) {
    const DONE: &str = "live_pass.single_threaded";
    if live::var(DONE, false) {
        return;
    }
    live::set_var(DONE, true);
    if std::env::var_os("WOW_MT_SMALL").is_some() {
        return;
    }
    let Some(mut schedules) = world.get_resource_mut::<Schedules>() else {
        return;
    };
    for (_, schedule) in schedules.iter_mut() {
        schedule.set_executor_kind(bevy::ecs::schedule::ExecutorKind::SingleThreaded);
    }
}

/// Takes the archetypes no entity is in out of the queries once enough were made or revived
/// (`third_party/bevy_ecs/BENILLA.md`). Units gain their components one by one, so a session makes
/// thousands, and every query of every frame steps over each.
///
/// Every query then rebuilds its cache, which is a cost of its own: hence the step, and the share
/// of the last count that keeps a world truly using many from doing it again and again.
fn retire_archetypes(world: &mut World) {
    const KEPT: &str = "live_pass.archetypes_kept";
    const STEP: usize = 400;
    let kept = live::var(KEPT, 0_usize);
    let count = world.archetypes().unretired();
    if count < kept + STEP.max(kept) {
        return;
    }
    world.retire_empty_archetypes();
    live::set_var(KEPT, world.archetypes().unretired());
}

#[cfg(test)]
mod tests {
    use super::*;

    #[derive(Resource, Default)]
    struct Runs(u32);

    fn count(mut runs: ResMut<Runs>) {
        runs.0 += 1;
    }

    #[derive(Component)]
    struct A;
    #[derive(Component)]
    struct B;
    #[derive(Component)]
    #[component(storage = "SparseSet")]
    struct C;

    /// A schedule that already ran keeps its systems, and their state, on the new executor.
    #[test]
    fn a_schedule_that_ran_goes_on_single_threaded() {
        use bevy::ecs::schedule::ExecutorKind;
        let mut world = World::new();
        world.init_resource::<Runs>();
        let mut schedule = Schedule::new(First);
        schedule.set_executor_kind(ExecutorKind::MultiThreaded);
        schedule.add_systems((count, count).chain());
        world.add_schedule(schedule);
        world.run_schedule(First);
        live::set_var("live_pass.single_threaded", false);
        single_thread_schedules(&mut world);
        world.run_schedule(First);
        assert_eq!(world.resource::<Runs>().0, 4);
        let kinds: Vec<_> = (world.resource::<Schedules>().iter())
            .map(|(_, schedule)| schedule.get_executor_kind())
            .collect();
        assert_eq!(kinds, [ExecutorKind::SingleThreaded]);
    }

    /// Retired archetypes leave the queries and come back with their first entity, for a query
    /// made before, between and after, dense or not.
    #[test]
    fn a_retired_archetype_comes_back_with_an_entity() {
        let mut world = World::new();
        let mut dense = world.query_filtered::<Entity, With<A>>();
        let mut sparse = world.query_filtered::<Entity, With<C>>();
        let mut without = world.query_filtered::<Entity, (With<A>, Without<B>)>();
        let e = world.spawn((A, C)).id();
        world.entity_mut(e).insert(B);
        assert_eq!(dense.iter(&world).count(), 1);
        assert_eq!(sparse.iter(&world).count(), 1);
        let matched = |q: &QueryState<Entity, With<A>>| q.matched_archetypes().count();
        assert!(matched(&dense) > 1, "the empty ones are still stepped over");

        world.retire_empty_archetypes();
        dense.update_archetypes(&world);
        assert_eq!(matched(&dense), 1, "only the one in use");
        assert_eq!(dense.iter(&world).collect::<Vec<_>>(), [e]);
        assert_eq!(without.iter(&world).count(), 0);

        // Back into archetypes that were retired.
        world.entity_mut(e).remove::<B>();
        let f = world.spawn((A, C)).id();
        let mut late = world.query_filtered::<Entity, With<A>>();
        assert_eq!(dense.iter(&world).count(), 2);
        assert_eq!(late.iter(&world).count(), 2);
        assert_eq!(sparse.iter(&world).count(), 2);
        assert_eq!(without.iter(&world).count(), 2);
        assert!(without.get(&world, e).is_ok() && without.get(&world, f).is_ok());

        // A second retirement before anyone looked: every cache starts over from what is in use.
        world.entity_mut(f).insert(B);
        world.entity_mut(e).remove::<C>();
        world.retire_empty_archetypes();
        world.entity_mut(e).insert(C);
        assert_eq!(sparse.iter(&world).count(), 2);
        assert_eq!(without.iter(&world).collect::<Vec<_>>(), [e]);
        assert_eq!(dense.iter(&world).count(), 2);

        // And one made after it.
        #[derive(Component)]
        struct D;
        let g = world.spawn((A, D)).id();
        assert!(dense.get(&world, g).is_ok());
        assert_eq!(dense.iter(&world).count(), 3);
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
