//! S02-04: the server's authoritative Souls state, as `RWROW souls` rows carry it
//! ([crate::server_rows]): the stamina pool, the poise buffer and whether it is broken, keyed by
//! player guid low. The client keeps its own prediction for the frame; the HUD prefers this when
//! a row has arrived (`benilla-souls` reads it through `souls_seam`). A static every live patch
//! shares ([`LiveTable`]), so a patch keeps the rows.

use crate::live::LiveTable;

crate::live_state! {
    /// One player's server Souls state.
    #[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
    pub struct ServerSouls {
        pub stamina: i32,
        pub max_stamina: i32,
        pub poise: i32,
        pub max_poise: i32,
        pub broken: bool,
    }
}

/// The rows received this session, by player guid low. The server sends the whole state, so a
/// row replaces the player's entry.
#[cfg_attr(windows, link_section = ".data$live")]
static SERVER_SOULS: LiveTable<ServerSouls> = LiveTable::new();

/// Records a player's Souls state from a `souls` row.
pub fn set(guid_low: u32, souls: ServerSouls) {
    SERVER_SOULS.lock().insert(guid_low, souls);
}

/// The last state the server sent for the player `guid`, if any.
pub fn get(guid: u64) -> Option<ServerSouls> {
    SERVER_SOULS.lock().get(&(guid as u32)).copied()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_row_replaces_the_players_state() {
        set(
            41,
            ServerSouls {
                stamina: 30,
                max_stamina: 100,
                poise: 80,
                max_poise: 100,
                broken: false,
            },
        );
        let state = get(41).expect("stored");
        assert_eq!((state.stamina, state.max_stamina), (30, 100));
        assert!(!state.broken);
        set(
            41,
            ServerSouls {
                broken: true,
                ..Default::default()
            },
        );
        assert!(get(41).expect("stored").broken);
        assert!(get(42).is_none(), "another player");
    }
}
