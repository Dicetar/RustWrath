#include "mod_rustwrath_mana.h"

#include "Config.h"
#include "DBCStores.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "WorldSession.h"
#include "WorldSessionMgr.h"

#include <algorithm>
#include <cmath>
#include <unordered_map>

namespace
{
    struct Tuning
    {
        bool enable = true;
        float basePct = 20.0f;
        float combatSpiritPct = 100.0f;
        float outOfCombatPctPerSec = 3.0f;
    };
    Tuning _tuning;

    // The regen tick: time since the last one and the fraction of a mana point not yet given,
    // per player guid.
    struct Tick
    {
        uint32 elapsed = 0;
        float carry = 0.0f;
    };
    std::unordered_map<uint64, Tick> _ticks;

    constexpr uint32 TickMs = 1000;

    void LoadTuning()
    {
        _tuning.enable = sConfigMgr->GetOption<bool>("RustWrath.Mana.Enable", true);
        _tuning.basePct = std::max(0.0f, sConfigMgr->GetOption<float>("RustWrath.Mana.BasePct", 20.0f));
        _tuning.combatSpiritPct = std::max(0.0f, sConfigMgr->GetOption<float>("RustWrath.Mana.CombatSpiritPct", 100.0f));
        _tuning.outOfCombatPctPerSec = std::max(0.0f, sConfigMgr->GetOption<float>("RustWrath.Mana.OutOfCombatPctPerSec", 3.0f));
    }

    // The characters this feature serves: their class (or classes) give no base mana. A
    // multiclass character who owns a caster class has base mana and keeps the caster's rules.
    bool Martial(Player const* player)
    {
        return _tuning.enable && player && player->GetCreateMana() == 0;
    }

    // RustWrath.Mana.BasePct % of a mage's base mana at the player's level.
    float BasePool(Player const* player)
    {
        PlayerClassLevelInfo mage;
        sObjectMgr->GetPlayerClassLevelInfo(CLASS_MAGE, player->GetLevel(), &mage);
        return float(mage.basemana) * _tuning.basePct / 100.0f;
    }

    // Spirit regeneration per second at the mage's rate (Player::OCTRegenMPPerSpirit with the mage
    // row of gtRegenMPPerSpt, whose warrior, rogue and death knight rows are all zero), scaled by
    // Intellect as Player::UpdateManaRegen does.
    float SpiritPerSecond(Player* player)
    {
        uint8 const level = std::min<uint8>(player->GetLevel(), GT_MAX_LEVEL);
        GtRegenMPPerSptEntry const* ratio =
            sGtRegenMPPerSptStore.LookupEntry((CLASS_MAGE - 1) * GT_MAX_LEVEL + level - 1);
        if (!ratio)
            return 0.0f;
        float const intellect = std::max(0.0f, player->GetStat(STAT_INTELLECT));
        float const spirit = std::max(0.0f, player->GetStat(STAT_SPIRIT));
        return std::sqrt(intellect) * spirit * ratio->ratio * _tuning.combatSpiritPct / 100.0f;
    }

    void Regenerate(Player* player)
    {
        uint32 const max = player->GetMaxPower(POWER_MANA);
        if (!max || !player->IsAlive()
            || player->HasAuraTypeWithMiscvalue(SPELL_AURA_PREVENT_REGENERATE_POWER, POWER_MANA + 1))
            return;

        Tick& tick = _ticks[player->GetGUID().GetRawValue()];
        uint32 const current = player->GetPower(POWER_MANA);
        if (current >= max)
        {
            tick.carry = 0.0f;
            return;
        }

        float gain = SpiritPerSecond(player);
        if (!player->IsInCombat())
            gain += float(max) * _tuning.outOfCombatPctPerSec / 100.0f;
        gain += tick.carry;

        int32 const whole = int32(gain);
        tick.carry = gain - float(whole);
        if (whole > 0)
            player->ModifyPower(POWER_MANA, whole);
    }

    void RecomputeOnline()
    {
        for (auto const& [id, session] : sWorldSessionMgr->GetAllSessions())
            if (Player* player = session ? session->GetPlayer() : nullptr)
                if (player->IsInWorld())
                    player->UpdateMaxPower(POWER_MANA);
    }
}

class RustWrathManaPlayerScript : public PlayerScript
{
public:
    RustWrathManaPlayerScript() : PlayerScript("RustWrathManaPlayerScript", {
        PLAYERHOOK_ON_AFTER_UPDATE_MAX_POWER,
        PLAYERHOOK_ON_PLAYER_HAS_ACTIVE_POWER_TYPE,
        PLAYERHOOK_ON_UPDATE,
        PLAYERHOOK_ON_LOGOUT,
    }) {}

    // The core has applied base mana (0 here), gear and auras; add the pool and Intellect.
    void OnPlayerAfterUpdateMaxPower(Player* player, Powers& power, float& value) override
    {
        if (power != POWER_MANA || !Martial(player))
            return;
        value += BasePool(player) + player->GetManaBonusFromIntellect();
    }

    bool OnPlayerHasActivePowerType(Player const* player, Powers power) override
    {
        return power == POWER_MANA && Martial(player);
    }

    void OnPlayerUpdate(Player* player, uint32 diff) override
    {
        if (!Martial(player))
            return;
        Tick& tick = _ticks[player->GetGUID().GetRawValue()];
        tick.elapsed += diff;
        if (tick.elapsed < TickMs)
            return;
        tick.elapsed -= TickMs;
        // A long stall (a loading screen) gives one tick, not a burst.
        if (tick.elapsed >= TickMs)
            tick.elapsed = 0;
        Regenerate(player);
    }

    void OnPlayerLogout(Player* player) override
    {
        _ticks.erase(player->GetGUID().GetRawValue());
    }
};

class RustWrathManaWorldScript : public WorldScript
{
public:
    RustWrathManaWorldScript() : WorldScript("RustWrathManaWorldScript", {
        WORLDHOOK_ON_AFTER_CONFIG_LOAD,
    }) {}

    void OnAfterConfigLoad(bool reload) override
    {
        LoadTuning();
        if (reload)
            RecomputeOnline();
    }
};

void AddRustWrathManaScripts()
{
    new RustWrathManaPlayerScript();
    new RustWrathManaWorldScript();
}
