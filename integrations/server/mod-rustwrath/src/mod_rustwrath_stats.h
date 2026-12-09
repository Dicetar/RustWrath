#ifndef MOD_RUSTWRATH_STATS_H
#define MOD_RUSTWRATH_STATS_H

class Player;

// S02-03: the RustWrath custom stats (RustWrath::Stats, the core side table). This feature
// applies an equipped item's stat fields from its instance data (S02-02), drops them on unequip,
// and sends the player's totals to the client as
// `RWROW\trwstat\t<unit guid low>\tpoise=<n>;souls_stamina=<n>;craft_focus=<n>`.
namespace RustWrathStats
{
    // Re-applies every equipped item's stat mods (the whole inventory, bags included) and sends
    // the totals. Called at login and after any equip or unequip.
    void ResyncItems(Player* player);

    // Sends the player's current totals as one rwstat row.
    void SendRow(Player* player);
}

void AddRustWrathStatsScripts();

#endif
