#include "mod_rustwrath_item_affix.h"
#include "Bag.h"
#include "Item.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "WorldPacket.h"
#include "WorldSession.h"

#include <string>

namespace
{
    // One `RWROW` row to `player`, in the shape `rw_native_bridge.lua` and the ALE method
    // `Player:SendAddonMessage` (PlayerMethods.h:3448-3479) send it: an addon whisper from the
    // player to themself, `RWROW\t<table>\t<id>\t<key>=<value>` (server_rows.rs:24).
    void SendAddonRow(Player* player, std::string const& text)
    {
        std::string const full = "RWROW\t" + text;

        WorldPacket data(SMSG_MESSAGECHAT, 100);
        data << uint8(CHAT_MSG_WHISPER);
        data << int32(LANG_ADDON);
        data << player->GetGUID();
        data << uint32(0);
        data << player->GetGUID();
        data << uint32(full.length() + 1);
        data << full;
        data << uint8(0);
        player->GetSession()->SendPacket(&data);
    }
}

namespace RustWrathItemAffix
{
    void SendRow(Player* player, Item* item)
    {
        if (!player || !item || item->GetAffixCount() == 0)
            return;

        std::string ids;
        for (uint32 enchantId : item->GetAffixes())
        {
            if (!ids.empty())
                ids += ',';
            ids += std::to_string(enchantId);
        }

        SendAddonRow(player, "item_affix\t" + std::to_string(item->GetGUID().GetCounter()) + "\tids=" + ids);
    }

    void SendAllRows(Player* player)
    {
        if (!player)
            return;

        for (uint8 slot = 0; slot < PLAYER_SLOT_END; ++slot)
        {
            Item* item = player->GetItemByPos(INVENTORY_SLOT_BAG_0, slot);
            if (!item)
                continue;

            SendRow(player, item);

            // A bag's own affixes ride the bag; its contents are separate items.
            if (Bag* bag = item->ToBag())
                for (uint8 inner = 0; inner < bag->GetBagSize(); ++inner)
                    SendRow(player, bag->GetItemByPos(inner));
        }
    }
}

class RustWrathItemAffixPlayerScript : public PlayerScript
{
public:
    RustWrathItemAffixPlayerScript() : PlayerScript("RustWrathItemAffixPlayerScript") {}

    // Login is the one moment the whole inventory is known at once, and the first the client can
    // be told: rows are keyed by item guid, so their order against the item's own create does not
    // matter. Bank and bag contents ride the same walk (Player::GetItemByPos, PlayerStorage.cpp:450).
    void OnPlayerLogin(Player* player) override
    {
        RustWrathItemAffix::SendAllRows(player);
    }

    // A new item in the bags: loot, crafting, vendor, quest reward (Player::StoreNewItem,
    // PlayerStorage.cpp:2674). Trade, mail and auction deliveries raise OnPlayerItemReceived
    // instead (Player::MoveItemToInventory); the forge Lua's mail list covers its own rows.
    void OnPlayerStoreNewItem(Player* player, Item* item, uint32 /*count*/) override
    {
        RustWrathItemAffix::SendRow(player, item);
    }

    // An item arrived from a trade, a mailbox or a guild bank withdrawal (Player::MoveItemToInventory,
    // PlayerStorage.cpp:3092 -> ScriptMgr::OnPlayerItemReceived). The item guid does not change for
    // those moves, so telling the receiver now spares them a relog for the tooltip's affix lines.
    void OnPlayerItemReceived(Player* player, Item* item, uint32 /*count*/) override
    {
        RustWrathItemAffix::SendRow(player, item);
    }

    // Equipping is the first moment an affix's effects are live; send the row again so a tooltip
    // that was built before the item moved into the doll still finds it.
    void OnPlayerEquip(Player* player, Item* item, uint8 /*bag*/, uint8 /*slot*/, bool /*update*/) override
    {
        RustWrathItemAffix::SendRow(player, item);
    }
};

void AddRustWrathItemAffixScripts()
{
    new RustWrathItemAffixPlayerScript();
}
