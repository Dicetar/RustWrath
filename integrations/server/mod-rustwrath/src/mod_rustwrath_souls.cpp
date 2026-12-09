#include "mod_rustwrath_souls.h"
#include "mod_rustwrath_rows.h"

#include "Player.h"
#include "RWSouls.h"
#include "ScriptMgr.h"
#include "Timer.h"

#include <string>
#include <unordered_map>

namespace
{
    // The last row per player guid: stamina and poise. The tick sends only a change, at most
    // once per the tuning's row interval, so an idle player generates no traffic.
    struct LastRow
    {
        int32 stamina = 0;
        int32 poise = 0;
        bool broken = false;
        bool seen = false;
    };
    std::unordered_map<uint64, LastRow> _lastRows;
}

namespace RustWrathSouls
{
    void SendRow(Player* player)
    {
        if (!player)
            return;

        RustWrath::Souls& souls = RustWrath::Souls::Instance();
        if (!souls.Active(player))
            return;
        int32 const stamina = souls.Stamina(player);
        int32 const poise = souls.Poise(player);
        bool const broken = souls.PoiseBroken(player);

        LastRow& last = _lastRows[player->GetGUID().GetRawValue()];
        if (last.seen && last.stamina == stamina && last.poise == poise && last.broken == broken)
            return;
        if (last.seen && int32(getMSTime() - souls.RowDueAt(player)) < 0)
            return;

        last.seen = true;
        last.stamina = stamina;
        last.poise = poise;
        last.broken = broken;
        souls.MarkRowSent(player);

        RustWrathRows::Send(player, "souls\t" + std::to_string(player->GetGUID().GetCounter())
            + "\tstamina=" + std::to_string(stamina)
            + "\tmax_stamina=" + std::to_string(souls.MaxStamina(player))
            + "\tpoise=" + std::to_string(poise)
            + "\tmax_poise=" + std::to_string(souls.MaxPoise(player))
            + "\tbroken=" + (broken ? "1" : "0"));
    }
}

class RustWrathSoulsPlayerScript : public PlayerScript
{
public:
    RustWrathSoulsPlayerScript() : PlayerScript("RustWrathSoulsPlayerScript") {}

    // The core tick: stamina regeneration and poise refill, then a row when it changed.
    void OnPlayerUpdate(Player* player, uint32 diff) override
    {
        RustWrath::Souls::Instance().Update(player, diff);
        RustWrathSouls::SendRow(player);
    }

    void OnPlayerLogin(Player* player) override
    {
        RustWrathSouls::SendRow(player);
    }

    void OnPlayerLogout(Player* player) override
    {
        _lastRows.erase(player->GetGUID().GetRawValue());
        RustWrath::Souls::Instance().Clear(player);
    }
};

void AddRustWrathSoulsScripts()
{
    new RustWrathSoulsPlayerScript();
}
