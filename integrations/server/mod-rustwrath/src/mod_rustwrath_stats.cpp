#include "mod_rustwrath_stats.h"
#include "mod_rustwrath_rows.h"

#include "Bag.h"
#include "Item.h"
#include "Player.h"
#include "RWStats.h"
#include "ScriptMgr.h"

#include <string>

namespace
{
    // The item source prefix: one modifier set per equipped item guid.
    constexpr char const* ItemSourcePrefix = "item:";

    void ApplyItem(Player* player, Item* item)
    {
        if (!player || !item)
            return;

        std::string const source = ItemSourcePrefix + std::to_string(item->GetGUID().GetCounter());
        Item::ItemInstanceData const& data = item->GetInstanceData();
        RustWrath::Stats& stats = RustWrath::Stats::Instance();
        stats.AddMod(player, RustWrath::Stat::Poise, source, data.statPoise);
        stats.AddMod(player, RustWrath::Stat::SoulsStamina, source, data.statSoulsStamina);
        stats.AddMod(player, RustWrath::Stat::CraftFocus, source, data.statCraftFocus);
    }
}

namespace RustWrathStats
{
    void ResyncItems(Player* player)
    {
        if (!player)
            return;

        // Every item source is rebuilt from the current inventory, so an unequipped item's mods
        // cannot linger and no per-item bookkeeping is needed.
        RustWrath::Stats::Instance().RemoveSourcePrefix(player, ItemSourcePrefix);

        for (uint8 slot = 0; slot < PLAYER_SLOT_END; ++slot)
        {
            Item* item = player->GetItemByPos(INVENTORY_SLOT_BAG_0, slot);
            if (!item)
                continue;

            ApplyItem(player, item);
            // A bag's contents are separate items; their stats apply while the bag is equipped.
            if (Bag* bag = item->ToBag())
                for (uint8 inner = 0; inner < bag->GetBagSize(); ++inner)
                    ApplyItem(player, bag->GetItemByPos(inner));
        }

        SendRow(player);
    }

    void SendRow(Player* player)
    {
        if (!player)
            return;

        std::string text = "rwstat\t" + std::to_string(player->GetGUID().GetCounter());
        for (uint8 i = 0; i < RustWrath::MaxStats; ++i)
        {
            RustWrath::Stat const stat = RustWrath::Stat(i);
            text += "\t" + std::string(RustWrath::StatName(stat)) + "="
                + std::to_string(RustWrath::Stats::Instance().Get(player, stat));
        }
        RustWrathRows::Send(player, text);
    }
}

class RustWrathStatsPlayerScript : public PlayerScript
{
public:
    RustWrathStatsPlayerScript() : PlayerScript("RustWrathStatsPlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        RustWrathStats::ResyncItems(player);
    }

    // Equip and unequip both rebuild the item sources: the hook fires per item, and the walk is
    // cheap enough (at most the inventory) to keep one code path for both.
    void OnPlayerEquip(Player* player, Item* /*item*/, uint8 /*bag*/, uint8 /*slot*/, bool /*update*/) override
    {
        RustWrathStats::ResyncItems(player);
    }

    void OnPlayerUnequip(Player* player, Item* /*item*/) override
    {
        RustWrathStats::ResyncItems(player);
    }

    // The table is keyed by guid and the server is single-threaded for it; a logout drops the
    // entry so a reused guid cannot inherit stale modifiers.
    void OnPlayerLogout(Player* player) override
    {
        RustWrath::Stats::Instance().ClearUnit(player);
    }
};

void AddRustWrathStatsScripts()
{
    new RustWrathStatsPlayerScript();
}
