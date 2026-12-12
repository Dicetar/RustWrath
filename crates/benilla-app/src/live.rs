//! Writing code a live patch can always take (ADR-0002, "Live code").
//!
//! A patch replaces function bodies. Three kinds of change used to need a restart anyway, and
//! each has a patch-proof form here:
//!
//! - **A new system, or new parameters on a system** ([`run`]). The schedule is built once, and a
//!   system's parameter state is built for the parameters it had. A *dispatcher*, one exclusive
//!   system registered at startup, calls its systems through [`run`], which keeps each one's
//!   parameter state by the function's type and rebuilds it when the parameters change. Adding
//!   a system is then one more line in a dispatcher's body, and a changed parameter list is a
//!   rebuilt state, both of which a patch carries.
//! - **New state** ([`var`], [`set_var`], [`with_var`]). A resource or component with one more
//!   field has a new layout, and the values in memory keep the old one. State added live goes
//!   in the process-wide store instead, under a name. A stored value whose type no longer has
//!   the layout it was stored with is dropped unread and starts again from its default
//!   ([`LiveValue::LAYOUT`], [`live_state!`](crate::live_state)).
//! - **A new setting** lives in the `[live]` table of `souls.toml`, read by name with its
//!   default in code ([`crate::souls::SoulsConfig::live_flag`] and its siblings), so a new
//!   switch, number or key is no new field.
//!
//! What still needs a restart: a changed layout of a type the ECS or a long-lived value already
//! holds (move the changing part into the store instead), a new dependency, a new plugin, and a
//! Bevy upgrade.
//!
//! None of this depends on the `live_code` feature: without it the same code simply never sees
//! a patch.

use std::any::{Any, TypeId};
use std::collections::{BTreeMap, HashMap};
use std::sync::{Mutex, MutexGuard, PoisonError};

use benilla_world::live_shared::LiveShared;
use bevy::ecs::system::{SystemParamFunction, SystemState};
use bevy::prelude::*;

/// The parameter state of every system run through [`run`], by the system function's type.
#[derive(Resource, Default)]
pub struct LiveSystems(HashMap<TypeId, Box<dyn Any + Send + Sync>>);

/// Runs `system` once, now, as a schedule would: its parameters fetched from `world`, its change
/// detection and `Local`s kept from its last run here, its commands applied when it returns.
///
/// Called from a dispatcher, an exclusive system. The parameter state is kept by the function's
/// type, and rebuilt when the function's parameter list is no longer the one it was built for,
/// which is what lets a patch add a system or change a system's parameters. A rebuilt state
/// starts over: `Local`s are default and everything reads as changed, as on the first run.
///
/// A missing resource panics, as it does for a scheduled system.
pub fn run<Marker, F>(world: &mut World, mut system: F)
where
    F: SystemParamFunction<Marker, In = (), Out = ()>,
    F::Param: 'static,
{
    let key = TypeId::of::<F>();
    let stored = world
        .get_resource_or_insert_with(LiveSystems::default)
        .0
        .remove(&key);
    let mut state = match stored.map(|state| state.downcast::<SystemState<F::Param>>()) {
        Some(Ok(state)) => state,
        // The first run, or the parameters changed under a patch: the old state is dropped by
        // the code that built it, and a new one is built for the parameters as they are now.
        _ => Box::new(SystemState::<F::Param>::new(world)),
    };
    system.run((), state.get_mut(world));
    state.apply(world);
    world.resource_mut::<LiveSystems>().0.insert(key, state);
}

/// A type the live store can hold ([`var`]).
///
/// `LAYOUT` names the type's shape. The store compares it, with the type's size and alignment,
/// against what a value was stored with, and starts the value over when they differ: a patch
/// that changed the type must never read the old bytes as the new type. Types whose shape
/// cannot change (numbers, `bevy` math, `String`) leave it empty; a struct of our own declares
/// its fields with [`live_state!`](crate::live_state), which fills it in.
pub trait LiveValue: Any + Send {
    /// The type's fields as written, or empty for a type that never changes shape.
    const LAYOUT: &'static str = "";
}

macro_rules! fixed_shape {
    ($($ty:ty),* $(,)?) => {
        $(impl LiveValue for $ty {})*
    };
}

fixed_shape!(
    bool, u8, u16, u32, u64, usize, i8, i16, i32, i64, isize, f32, f64, char, String, Vec2, Vec3,
    Quat, Entity,
);

impl<T: LiveValue> LiveValue for Option<T> {
    const LAYOUT: &'static str = T::LAYOUT;
}

impl<T: LiveValue> LiveValue for Vec<T> {
    const LAYOUT: &'static str = T::LAYOUT;
}

/// Declares a struct the live store can hold: the struct as written, and a [`LiveValue`] whose
/// `LAYOUT` is its field list, so a patch that adds, removes, retypes or reorders a field starts
/// the stored value over instead of misreading it.
///
/// ```ignore
/// benilla_app::live_state! {
///     #[derive(Clone, Default)]
///     pub struct Framing { right: f32, up: f32 }
/// }
/// ```
#[macro_export]
macro_rules! live_state {
    (
        $(#[$meta:meta])*
        $vis:vis struct $name:ident {
            $($(#[$field_meta:meta])* $field_vis:vis $field:ident : $ty:ty),* $(,)?
        }
    ) => {
        $(#[$meta])*
        $vis struct $name {
            $($(#[$field_meta])* $field_vis $field: $ty),*
        }

        impl $crate::live::LiveValue for $name {
            const LAYOUT: &'static str = stringify!($($field: $ty),*);
        }
    };
}

/// One stored value and the shape of the type it was stored as.
struct Slot {
    type_id: TypeId,
    size: usize,
    align: usize,
    /// Copied: the declaring text may live in a patch's own image.
    layout: String,
    value: Box<dyn Any + Send>,
}

impl Slot {
    fn of<T: LiveValue>(value: T) -> Self {
        Self {
            type_id: TypeId::of::<T>(),
            size: size_of::<T>(),
            align: align_of::<T>(),
            layout: T::LAYOUT.to_string(),
            value: Box::new(value),
        }
    }

    /// `T` is still the type, in the shape, this value was stored as.
    fn fits<T: LiveValue>(&self) -> bool {
        self.type_id == TypeId::of::<T>()
            && self.size == size_of::<T>()
            && self.align == align_of::<T>()
            && self.layout == T::LAYOUT
    }
}

/// Rows by id, for a `static` every live patch shares: one marked
/// `#[cfg_attr(windows, link_section = ".data$live")]`, which the patched dx links to the running
/// client's own copy.
///
/// Its rows outlive the code that stored them, so a patch that changed the row type's shape starts
/// the table over, as the store does for a value ([`LiveValue::LAYOUT`]).
pub(crate) struct LiveTable<V> {
    rows: Mutex<BTreeMap<u32, V>>,
    /// [`Self::SHAPE`] of the code that stored the rows.
    shape: Mutex<(&'static str, usize)>,
}

impl<V: LiveValue> LiveTable<V> {
    const SHAPE: (&'static str, usize) = (V::LAYOUT, size_of::<V>());

    pub(crate) const fn new() -> Self {
        Self {
            rows: Mutex::new(BTreeMap::new()),
            shape: Mutex::new(Self::SHAPE),
        }
    }

    /// The rows, locked. Rows in a shape this code does not know are forgotten: neither read nor
    /// dropped.
    pub(crate) fn lock(&self) -> MutexGuard<'_, BTreeMap<u32, V>> {
        let mut rows = self.rows.lock().unwrap_or_else(PoisonError::into_inner);
        let mut shape = self.shape.lock().unwrap_or_else(PoisonError::into_inner);
        if *shape != Self::SHAPE {
            std::mem::forget(std::mem::take(&mut *rows));
            *shape = Self::SHAPE;
            warn!("a live table's rows changed shape under a patch; it starts over");
        }
        rows
    }
}

/// The store: the first build's, which every patch reads ([`share_tables`]).
static VARS: LiveShared<Option<HashMap<String, Slot>>> = LiveShared::new(None);

/// Connects a live patch to the process-wide tables it must not empty: this store and the world's
/// parked materials. [`crate::live_pass::feed_pass`] runs it every frame.
pub(crate) fn share_tables(world: &mut World) {
    VARS.share(world, join_vars);
    benilla_world::model_render::lazy::share_parked(world);
}

/// Adds what a patch stored before it found the store. A value already there wins: the patch, not
/// seeing it, started over from the default.
fn join_vars(vars: &mut Option<HashMap<String, Slot>>, early: Option<HashMap<String, Slot>>) {
    let vars = vars.get_or_insert_with(HashMap::new);
    for (key, slot) in early.into_iter().flatten() {
        vars.entry(key).or_insert(slot);
    }
}

/// The value under `key` as a `T`, or `None` when there is none or it no longer fits `T`. A
/// value that does not fit is taken out and forgotten: its bytes are in a shape this code does
/// not know, so it is neither read nor dropped.
fn stored<'a, T: LiveValue>(vars: &'a mut HashMap<String, Slot>, key: &str) -> Option<&'a mut T> {
    if vars.get(key).is_some_and(|slot| !slot.fits::<T>()) {
        if let Some(old) = vars.remove(key) {
            std::mem::forget(old.value);
            warn!("live state `{key}` changed shape under a patch; it starts over");
        }
    }
    vars.get_mut(key)?.value.downcast_mut::<T>()
}

/// Runs `f` on the store.
fn with_vars<R>(f: impl FnOnce(&mut HashMap<String, Slot>) -> R) -> R {
    f(VARS.lock().get_or_insert_with(HashMap::new))
}

/// The value stored under `key`, or `default` (which is then stored) when nothing fitting is.
///
/// For state a patch adds: a name here in place of a new field on a resource. Keys are global;
/// prefix them with their owner (`"souls.camera.framing"`).
pub fn var<T: LiveValue + Clone>(key: &str, default: T) -> T {
    with_vars(|vars| {
        if let Some(value) = stored::<T>(vars, key) {
            return value.clone();
        }
        vars.insert(key.to_string(), Slot::of(default.clone()));
        default
    })
}

/// Stores `value` under `key`.
pub fn set_var<T: LiveValue>(key: &str, value: T) {
    with_vars(|vars| {
        if let Some(slot) = stored::<T>(vars, key) {
            *slot = value;
            return;
        }
        vars.insert(key.to_string(), Slot::of(value));
    });
}

/// Runs `f` on the value under `key`, a default one when nothing fitting is stored. `f` must
/// not use the store itself: it is locked while `f` runs.
pub fn with_var<T: LiveValue + Default, R>(key: &str, f: impl FnOnce(&mut T) -> R) -> R {
    with_vars(|vars| {
        if stored::<T>(vars, key).is_none() {
            vars.insert(key.to_string(), Slot::of(T::default()));
        }
        let value = stored::<T>(vars, key).expect("the value was just stored as this type");
        f(value)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[derive(Resource, Default)]
    struct Count(u32);

    fn count(mut count: ResMut<Count>, mut runs: Local<u32>) {
        *runs += 1;
        count.0 = *runs;
    }

    #[derive(Component)]
    struct Spawned;

    fn spawn_one(mut commands: Commands) {
        commands.spawn(Spawned);
    }

    /// A system run through `run` keeps its `Local`s between runs, and its commands are applied
    /// when it returns.
    #[test]
    fn a_dispatched_system_keeps_its_state_and_applies_its_commands() {
        let mut world = World::new();
        world.init_resource::<Count>();
        run(&mut world, count);
        run(&mut world, count);
        assert_eq!(
            world.resource::<Count>().0,
            2,
            "the Local counted both runs"
        );
        run(&mut world, spawn_one);
        let spawned = world.query::<&Spawned>().iter(&world).count();
        assert_eq!(spawned, 1, "the spawn was applied");
        assert_eq!(world.resource::<LiveSystems>().0.len(), 2);
    }

    /// A table keeps its rows, and starts over when they were stored in another shape.
    #[test]
    fn a_live_table_starts_over_on_a_changed_shape() {
        let table = LiveTable::<Before>::new();
        table.lock().insert(7, Before::default());
        assert_eq!(table.lock().len(), 1);
        *table.shape.lock().unwrap() = (After::LAYOUT, size_of::<After>());
        assert!(table.lock().is_empty(), "stored by other code");
        table.lock().insert(7, Before::default());
        assert_eq!(table.lock().len(), 1, "it goes on in the new shape");
    }

    /// The patched dx knows a shared static by its section's name alone: another spelling links,
    /// runs, and starts over at every patch.
    #[test]
    fn every_shared_static_names_the_section_dx_knows() {
        fn sources(dir: &std::path::Path, out: &mut Vec<std::path::PathBuf>) {
            for entry in std::fs::read_dir(dir).into_iter().flatten().flatten() {
                let path = entry.path();
                if path.is_dir() {
                    sources(&path, out);
                } else if path.extension().is_some_and(|ext| ext == "rs") {
                    out.push(path);
                }
            }
        }
        let crates = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("..");
        let mut files = Vec::new();
        for entry in std::fs::read_dir(crates).unwrap().flatten() {
            sources(&entry.path().join("src"), &mut files);
        }
        let mut marked = 0;
        for file in files {
            let text = std::fs::read_to_string(&file).unwrap();
            for line in text.lines().map(str::trim) {
                if line.starts_with("#[") && line.contains("link_section =") {
                    assert_eq!(
                        line,
                        r#"#[cfg_attr(windows, link_section = ".data$live")]"#,
                        "{}",
                        file.display()
                    );
                    marked += 1;
                }
            }
        }
        assert!(marked > 0, "the statics are marked");
    }

    /// What a patch stored before it found the store joins it, and never replaces a standing value
    /// with the default the patch started from.
    #[test]
    fn a_patchs_early_values_do_not_replace_the_standing_ones() {
        let mut vars = Some(HashMap::from([("standing".to_string(), Slot::of(4_u32))]));
        let early = HashMap::from([
            ("standing".to_string(), Slot::of(0_u32)),
            ("new".to_string(), Slot::of(7_u32)),
        ]);
        join_vars(&mut vars, Some(early));
        let mut vars = vars.expect("the store stands");
        assert_eq!(stored::<u32>(&mut vars, "standing").copied(), Some(4));
        assert_eq!(stored::<u32>(&mut vars, "new").copied(), Some(7));
    }

    crate::live_state! {
        #[derive(Clone, Default, PartialEq, Debug)]
        struct Before {
            right: f32,
            up: f32,
        }
    }

    crate::live_state! {
        #[derive(Clone, Default, PartialEq, Debug)]
        struct After {
            right: f32,
            up: f32,
            zoom: f32,
        }
    }

    /// The store hands back what was stored, starts a value over when its type is no longer the
    /// one it was stored as, and declares a struct's shape by its fields.
    #[test]
    fn the_store_keeps_values_and_starts_over_on_a_changed_shape() {
        assert_eq!(var("test.live.number", 1.5_f32), 1.5, "the default");
        set_var("test.live.number", 4.0_f32);
        assert_eq!(var("test.live.number", 1.5_f32), 4.0, "the stored value");
        // The same name as another type: the old value does not fit and the default is taken.
        assert_eq!(var("test.live.number", 7_u32), 7);

        assert!(Before::LAYOUT.contains("right") && Before::LAYOUT.contains("f32"));
        assert_ne!(Before::LAYOUT, After::LAYOUT, "a new field is a new shape");
        set_var(
            "test.live.state",
            Before {
                right: 1.0,
                up: 2.0,
            },
        );
        with_var::<Before, _>("test.live.state", |state| state.up += 1.0);
        assert_eq!(
            var("test.live.state", Before::default()),
            Before {
                right: 1.0,
                up: 3.0
            }
        );
        // A patch that reshapes the struct: the stored value is not read as the new shape.
        assert_eq!(var("test.live.state", After::default()), After::default());
    }
}
