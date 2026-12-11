//! Elden Ring sounds `benilla-souls` asks for: the recordings an Ash of War's TimeAct plays
//! (the bake's `sound/<id>.wav`). Queued here in the live store and played by the mixer's
//! per-frame service (`sound::poll_mix_health`) as one-shot 3D sounds at the effects volume.

use bevy::math::Vec3;

/// The live-store name of the queue.
const QUEUE: &str = "souls.er_sound.queue";
/// No more than this many wait; a frame that asks for more drops the rest.
const MAX_QUEUED: usize = 32;

crate::live_state! {
    /// One sound to play.
    #[derive(Clone, Debug, Default, PartialEq)]
    pub struct ErSound {
        /// The WAV file.
        pub path: String,
        /// Its volume, dB (0 is as recorded).
        pub volume_db: f32,
        /// Playback rate (1 is as recorded).
        pub rate: f32,
        /// Where it plays, world (Bevy) axes.
        pub pos: Vec3,
    }
}

/// Queue `sound` for the mixer's next frame.
pub fn queue(sound: ErSound) {
    crate::live::with_var(QUEUE, |queued: &mut Vec<ErSound>| {
        if queued.len() < MAX_QUEUED {
            queued.push(sound);
        }
    });
}

/// Everything queued, emptying the queue.
pub(crate) fn take() -> Vec<ErSound> {
    crate::live::with_var(QUEUE, |queued: &mut Vec<ErSound>| std::mem::take(queued))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn queued_sounds_are_taken_once() {
        let _ = take();
        queue(ErSound {
            path: "a.wav".into(),
            volume_db: -3.0,
            rate: 1.0,
            pos: Vec3::ONE,
        });
        let got = take();
        assert_eq!(got.len(), 1);
        assert_eq!(got[0].path, "a.wav");
        assert!(take().is_empty());
    }
}
