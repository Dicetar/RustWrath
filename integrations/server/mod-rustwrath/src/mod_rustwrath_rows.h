#ifndef MOD_RUSTWRATH_ROWS_H
#define MOD_RUSTWRATH_ROWS_H

#include <string>

class Player;

// S02-02: one place for the RWROW rows mod-rustwrath's features send the RustWrath client, so
// each feature only builds its text. Over the RustWrath channel when the session has it
// (S02-01), else as the addon whisper from the player to themself that every stock server
// accepts. crates/benilla-app/src/server_rows.rs reads them.
namespace RustWrathRows
{
    // Sends `RWROW\t<text>` to `player`; a no-op without a player.
    void Send(Player* player, std::string const& text);
}

#endif
