//! H01-04: live `creature_template_model` upsert.
//!
//! The model rows are already in the world DB. `upsert(creatureId)` replaces that creature's
//! default model list through the core's own `ObjectMgr::LoadCreatureTemplateModels`, so the
//! display-id check and scale correction are the startup load's, not a copy.
//!
//! The startup loader *appends* to `CreatureTemplate::Models`, so a second call would duplicate
//! every list. This file snapshots every creature's list, clears them, runs the loader once and
//! keeps the result; on any failure it restores the snapshot, so a failed call leaves the server
//! exactly as it was. The whole list table is re-read per call (one startup-shaped load), and
//! `upsert_range` pays for one re-read rather than one per creature.
//!
//! A creature the store does not already hold cannot be given models: the loader skips rows for a
//! missing creature, and adding a new `creature_template` live is out of scope (the core's
//! `.reload creature_template` also requires the entry to exist).

#include "table_support.h"

#include "ObjectMgr.h"

#include <string>
#include <utility>
#include <vector>

namespace
{
using InstanceFn = ObjectMgr* (*)();
using LoadFn = void (ObjectMgr::*)();
using GetCreatureFn = CreatureTemplate const* (ObjectMgr::*)(uint32);

InstanceFn g_instance = nullptr;
LoadFn g_loadModels = nullptr;
GetCreatureFn g_getCreature = nullptr;

bool Resolve()
{
    g_instance = reinterpret_cast<InstanceFn>(rw_native::Symbol("?instance@ObjectMgr@@SAPEAV1@XZ"));
    g_loadModels = rw_native::MemberFunction<LoadFn>(
        rw_native::Symbol("?LoadCreatureTemplateModels@ObjectMgr@@QEAAXXZ"));
    g_getCreature = rw_native::MemberFunction<GetCreatureFn>(
        rw_native::Symbol("?GetCreatureTemplate@ObjectMgr@@QEAAPEBUCreatureTemplate@@I@Z"));
    return g_instance && g_loadModels && g_getCreature;
}

bool Ready()
{
    static bool resolved = Resolve();
    return resolved;
}

using ModelBackup = std::vector<std::pair<CreatureTemplate*, std::vector<CreatureModel>>>;

ModelBackup SnapshotAndClear(ObjectMgr* manager)
{
    auto* store = const_cast<CreatureTemplateContainer*>(manager->GetCreatureTemplates());
    ModelBackup backup;
    backup.reserve(store->size());
    for (auto& row : *store)
    {
        CreatureTemplate& creature = row.second;
        backup.emplace_back(&creature, creature.Models);
        creature.Models.clear();
    }
    return backup;
}

void Restore(ModelBackup& backup)
{
    for (auto& [creature, models] : backup)
        creature->Models = std::move(models);
}

void PushInfo(lua_State* L, uint32 creatureId, CreatureTemplate const& creature)
{
    rw::table::Lua& api = rw::table::lua();
    api.pushboolean(L, 1);
    api.createtable(L, 0, 5);
    rw::table::set_string(L, "table", "creature_template_model");
    rw::table::set_int(L, "entry", creatureId);
    rw::table::set_string(L, "action", "rebuild");
    rw::table::set_int(L, "creature_id", creatureId);
    rw::table::set_int(L, "model_count", static_cast<std::int64_t>(creature.Models.size()));

    api.createtable(L, static_cast<int>(creature.Models.size()), 0);
    int index = 1;
    for (CreatureModel const& model : creature.Models)
    {
        api.createtable(L, 0, 3);
        rw::table::set_int(L, "display_id", model.CreatureDisplayID);
        rw::table::set_number(L, "scale", model.DisplayScale);
        rw::table::set_number(L, "probability", model.Probability);
        api.rawseti(L, -2, index++);
    }
    api.setfield(L, -2, "models");
}

int Upsert(lua_State* L)
{
    if (!Ready())
        return rw::table::fail(L, "creature_template_model is unavailable: missing symbols");

    uint32 entry = 0;
    std::string reason;
    if (!rw::table::read_entry(L, 1, entry, reason))
        return rw::table::fail(L, reason);

    ObjectMgr* manager = g_instance();
    if (!(manager->*g_getCreature)(entry))
    {
        rw::table::log_line("creature_template_model " + std::to_string(entry) +
                            " refused: creature is not loaded");
        return rw::table::fail(L, "creature " + std::to_string(entry) + " is not loaded");
    }

    ModelBackup backup = SnapshotAndClear(manager);
    (manager->*g_loadModels)();

    CreatureTemplate const* creature = (manager->*g_getCreature)(entry);
    if (!creature || creature->Models.empty())
    {
        Restore(backup);
        rw::table::log_line("creature_template_model " + std::to_string(entry) +
                            " refused: no creature_template_model rows");
        return rw::table::fail(L, "no creature_template_model rows for " + std::to_string(entry));
    }

    rw::table::log_line("creature_template_model " + std::to_string(entry) + " rebuild ok (" +
                        std::to_string(creature->Models.size()) + " models)");
    PushInfo(L, entry, *creature);
    return 2;
}

int UpsertRange(lua_State* L)
{
    if (!Ready())
        return rw::table::fail(L, "creature_template_model is unavailable: missing symbols");

    uint32 first = 0;
    uint32 last = 0;
    std::string reason;
    if (!rw::table::read_entry(L, 1, first, reason))
        return rw::table::fail(L, reason);
    if (!rw::table::read_entry(L, 2, last, reason))
        return rw::table::fail(L, reason);
    if (first > last)
        return rw::table::fail(L, "range first is greater than last");
    if (last - first + 1 > 512)
        return rw::table::fail(L, "range too large: maximum is 512 entries");

    ObjectMgr* manager = g_instance();
    for (uint32 entry = first; entry <= last; ++entry)
    {
        if (!(manager->*g_getCreature)(entry))
        {
            rw::table::log_line("creature_template_model " + std::to_string(entry) +
                                " refused: creature is not loaded");
            return rw::table::fail(L, "creature " + std::to_string(entry) + " is not loaded");
        }
    }

    ModelBackup backup = SnapshotAndClear(manager);
    (manager->*g_loadModels)();

    for (uint32 entry = first; entry <= last; ++entry)
    {
        CreatureTemplate const* creature = (manager->*g_getCreature)(entry);
        if (!creature || creature->Models.empty())
        {
            Restore(backup);
            rw::table::log_line("creature_template_model " + std::to_string(entry) +
                                " refused: no creature_template_model rows");
            return rw::table::fail(L, "no creature_template_model rows for " +
                                         std::to_string(entry));
        }
    }

    rw::table::log_line("creature_template_model range " + std::to_string(first) + "-" +
                        std::to_string(last) + " rebuilt (" + std::to_string(last - first + 1) +
                        " creatures)");

    rw::table::Lua& api = rw::table::lua();
    api.pushboolean(L, 1);
    api.createtable(L, 0, 4);
    rw::table::set_string(L, "table", "creature_template_model");
    rw::table::set_int(L, "first", first);
    rw::table::set_int(L, "last", last);
    rw::table::set_int(L, "count", static_cast<std::int64_t>(last - first + 1));
    return 2;
}

void Register(lua_State* L)
{
    if (!Ready())
    {
        rw_native::Log("creature_template_model is unavailable: missing symbols");
        return;
    }
    rw::table::add_table(L, "creature_template_model", Upsert, UpsertRange);
}
}

extern "C" __declspec(dllexport) void rw_register_creature_model(lua_State* L)
{
    Register(L);
}
