//! A static that every live patch shares (ADR-0002, "Live code").
//!
//! A live patch rebuilds whole crates, and each `static` of a rebuilt crate is a new one in the
//! patch's own image, at its initial value: what the last build stored is still in memory, but the
//! new code looks elsewhere. The Bevy world is the one thing every build has in common, so it keeps
//! a reference to the first build's copy, and [`LiveShared`] in a later build goes to that one.
//!
//! Use it for a process-wide table a patch must not empty. In a client that takes no patches it is
//! a plain mutex. A static with no world at hand is marked for the patched dx instead
//! (`docs/agents/live-code.md`, "Statics").

use std::sync::{Mutex, MutexGuard, OnceLock, PoisonError};

use bevy::prelude::*;

/// The first build's copy of the table holding a `T`. Builds stay loaded until the process ends,
/// so the reference is always good.
#[derive(Resource)]
struct FirstBuild<T: Send + 'static>(&'static Mutex<T>);

/// A process-wide `T` that outlives live patches once [`Self::share`] runs each frame.
///
/// The world knows a table by its `T`, so two tables need two types. `T` is held across patches:
/// changing its layout needs a restart, as for any held type.
pub struct LiveShared<T: 'static> {
    /// This build's copy: the one in use in the first build, and in a patch until it is shared.
    own: Mutex<T>,
    /// The first build's copy, once known.
    first: OnceLock<&'static Mutex<T>>,
}

impl<T: Default + Send + 'static> LiveShared<T> {
    pub const fn new(value: T) -> Self {
        Self {
            own: Mutex::new(value),
            first: OnceLock::new(),
        }
    }

    pub fn lock(&'static self) -> MutexGuard<'static, T> {
        let table = self.first.get().copied().unwrap_or(&self.own);
        table.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// Finds the first build's copy through `world`, or makes this build's copy the first. Run it
    /// every frame: before any patch it puts the reference in the world, and after one it connects
    /// the new build. `join` adds what the new build stored before it was connected.
    pub fn share(&'static self, world: &mut World, join: impl FnOnce(&mut T, T)) {
        if self.first.get().is_some() {
            return;
        }
        let first = match world.get_resource::<FirstBuild<T>>() {
            Some(first) => first.0,
            None => {
                world.insert_resource(FirstBuild(&self.own));
                &self.own
            }
        };
        let _ = self.first.set(first);
        if !std::ptr::eq(first, &self.own) {
            let early =
                std::mem::take(&mut *self.own.lock().unwrap_or_else(PoisonError::into_inner));
            let mut table = self.lock();
            join(&mut table, early);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Two statics stand for one static in the client's first build and in a patch.
    #[test]
    fn a_patch_goes_on_with_the_first_builds_table() {
        static BEFORE: LiveShared<Vec<u32>> = LiveShared::new(Vec::new());
        static PATCH: LiveShared<Vec<u32>> = LiveShared::new(Vec::new());
        let mut world = World::new();
        BEFORE.share(&mut world, |_, _| {
            panic!("the first build has nothing to join")
        });
        BEFORE.lock().push(1);

        // The patch's code runs before the pass that connects it, and stores something.
        assert!(PATCH.lock().is_empty(), "a patch starts with its own copy");
        PATCH.lock().push(2);
        PATCH.share(&mut world, |table, mut early| table.append(&mut early));
        assert_eq!(*PATCH.lock(), [1, 2]);

        // Code kept from the first build (a Lua function, a network loop) sees the same table.
        BEFORE.lock().push(3);
        assert_eq!(*PATCH.lock(), [1, 2, 3]);
        PATCH.share(&mut world, |_, _| panic!("connected once"));
    }
}
