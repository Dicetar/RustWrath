//! The client's allocator. The Windows process heap cost 2 to 3 ms of a city frame on the main
//! thread; mimalloc serves the same small, short-lived blocks from per-thread pages.
//!
//! The static is alone here on purpose. A live-code patch carries a new copy of every crate it
//! replaces: a patch with its own copy of the allocator would free blocks the client's copy made.
//! Do not edit this crate while a client runs, and add nothing else to it.

/// Off under debug assertions, where `benilla-app` installs its realtime-audio tripwire instead.
#[cfg(not(debug_assertions))]
#[global_allocator]
static ALLOC: mimalloc::MiMalloc = mimalloc::MiMalloc;

#[cfg(all(test, not(debug_assertions)))]
mod tests {
    /// Blocks freed on another thread, and over-aligned ones, as the client's task pools do.
    #[test]
    fn blocks_cross_threads_and_keep_their_alignment() {
        #[repr(align(128))]
        struct Wide(u8);
        let made: Vec<(Vec<u8>, Box<Wide>)> = (0..10_000)
            .map(|i| (vec![i as u8; i % 5000], Box::new(Wide(i as u8))))
            .collect();
        std::thread::spawn(move || {
            for (i, (bytes, wide)) in made.into_iter().enumerate() {
                assert!(bytes.iter().all(|&b| b == i as u8));
                assert_eq!(wide.0, i as u8);
                assert_eq!(&*wide as *const Wide as usize % 128, 0);
            }
        })
        .join()
        .unwrap();
    }
}
