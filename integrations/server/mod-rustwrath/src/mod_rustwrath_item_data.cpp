#include "mod_rustwrath_item_data.h"
#include "mod_rustwrath_rows.h"

#include "Bag.h"
#include "CharacterCache.h"
#include "Item.h"
#include "Player.h"
#include "ScriptMgr.h"

#include <string>

namespace RustWrathItemData
{
    void SendRow(Player* player, Item* item, bool always)
    {
        if (!player || !item)
            return;

        Item::ItemInstanceData const& data = item->GetInstanceData();
        if (!always && data.IsEmpty())
            return;

        std::string text = "item_data\t" + std::to_string(item->GetGUID().GetCounter())
            + "\tgrade=" + std::to_string(data.grade)
            + "\tilvl=" + std::to_string(data.itemLevelBonus);
        if (data.maker)
        {
            std::string name;
            if (sCharacterCache->GetCharacterNameByGuid(ObjectGuid(HighGuid::Player, data.maker), name))
                text += "\tmaker=" + name;
        }

        RustWrathRows::Send(player, text);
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

            // A bag's own data rides the bag; its contents are separate items.
            if (Bag* bag = item->ToBag())
                for (uint8 inner = 0; inner < bag->GetBagSize(); ++inner)
                    SendRow(player, bag->GetItemByPos(inner));
        }
    }
}

class RustWrathItemDataPlayerScript : public PlayerScript
{
public:
    RustWrathItemDataPlayerScript() : PlayerScript("RustWrathItemDataPlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        RustWrathItemData::SendAllRows(player);
    }

    void OnPlayerStoreNewItem(Player* player, Item* item, uint32 /*count*/) override
    {
        RustWrathItemData::SendRow(player, item);
    }

    void OnPlayerItemReceived(Player* player, Item* item, uint32 /*count*/) override
    {
        RustWrathItemData::SendRow(player, item);
    }

    void OnPlayerEquip(Player* player, Item* item, uint8 /*bag*/, uint8 /*slot*/, bool /*update*/) override
    {
        RustWrathItemData::SendRow(player, item, true);
    }
};

void AddRustWrathItemDataScripts()
{
    new RustWrathItemDataPlayerScript();
}
