#ifndef MOD_RUSTWRATH_ITEM_AFFIX_H
#define MOD_RUSTWRATH_ITEM_AFFIX_H

class Player;
class Item;

// S01-05: item affixes are extra enchant ids the core keeps beside an item's twelve slots
// (Item::GetAffixes, the `item_instance_affix` table). This module tells the RustWrath client
// about them as server rows, `RWROW\titem_affix\t<item guid low>\tids=<id,id,...>`
// (crates/benilla-app/src/server_rows.rs), wherever an item reaches the player's bags:
// login (everything the player holds), a new item in the bags, a trade/mail/guild bank receipt,
// an equip, and - from the ALE methods in mod-ale - every affix change. The item guid is the key, so the row outlives the
// item's create in the client and a row for an unknown guid is simply stored.
namespace RustWrathItemAffix
{
    // Tells `player` about `item`'s affixes (no row for none).
    void SendRow(Player* player, Item* item);
    // Every item the player holds: worn, bags and their contents, bank and its bags, keyring.
    void SendAllRows(Player* player);
}

void AddRustWrathItemAffixScripts();

#endif
