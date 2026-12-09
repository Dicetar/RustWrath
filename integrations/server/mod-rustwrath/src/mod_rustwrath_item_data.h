#ifndef MOD_RUSTWRATH_ITEM_DATA_H
#define MOD_RUSTWRATH_ITEM_DATA_H

class Player;
class Item;

// S02-02: the typed per-item data the core keeps beside the item's affixes
// (Item::GetInstanceData, the `item_instance_data` table), sent to the RustWrath client as
// `RWROW\titem_data\t<item guid low>\tgrade=<0-2>\tilvl=<bonus>[\tmaker=<name>]`
// (crates/benilla-app/src/server_rows.rs). Same moments as the affix rows: login for everything
// the player holds, a new item, a trade/mail/guild bank receipt, an equip, and from ALE on a
// change.
namespace RustWrathItemData
{
    // Tells `player` about `item`'s data (no row when every field is 0, unless `always`).
    void SendRow(Player* player, Item* item, bool always = false);
    // Every item the player holds: worn, bags and their contents, bank and its bags, keyring.
    void SendAllRows(Player* player);
}

void AddRustWrathItemDataScripts();

#endif
