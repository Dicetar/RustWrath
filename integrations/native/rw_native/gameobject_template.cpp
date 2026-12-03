//! H01-04: live `gameobject_template` upsert.
//!
//! The row is already in the world DB (the caller writes it). `upsert(entry)` re-reads the table
//! through the core's own `ObjectMgr::LoadGameObjectTemplate` and
//! `LoadGameObjectTemplateAddons`, so every check, correction and addon rule the startup load
//! applies is applied here too; there is no second copy of those rules in this DLL. A spawned
//! object holds `GameObjectTemplate const*` and reads the same map node, so fields it reads
//! per use (name, size, dataN, addon) follow the new row.
//!
//! The whole table is re-read per call. That is deliberate for this first version: it is correct
//! by construction and costs one startup-shaped load (a few hundred ms on BridgeLab), where a
//! hand-written per-row path would have to repeat the type switch and would be unverifiable
//! without the owner. `upsert_range` pays for one re-read, not one per entry.
//!
//! `type` is never replaced: a spawned GameObject's C++ class is chosen from the type at spawn, so
//! a live type change would leave the object behaving as the old type while reading the new data.
//! The pre-reload template is snapshotted and restored when the DB row's type differs.

#include "table_support.h"

#include "ObjectMgr.h"

#include <string>
#include <utility>
#include <vector>

namespace
{
using InstanceFn = ObjectMgr* (*)();
using LoadFn = void (ObjectMgr::*)();
using GetFn = GameObjectTemplate const* (ObjectMgr::*)(uint32);

InstanceFn g_instance = nullptr;
LoadFn g_loadTemplates = nullptr;
LoadFn g_loadAddons = nullptr;
GetFn g_getTemplate = nullptr;

bool Resolve()
{
    g_instance = reinterpret_cast<InstanceFn>(rw_native::Symbol("?instance@ObjectMgr@@SAPEAV1@XZ"));
    g_loadTemplates = rw_native::MemberFunction<LoadFn>(
        rw_native::Symbol("?LoadGameObjectTemplate@ObjectMgr@@QEAAXXZ"));
    g_loadAddons = rw_native::MemberFunction<LoadFn>(
        rw_native::Symbol("?LoadGameObjectTemplateAddons@ObjectMgr@@QEAAXXZ"));
    g_getTemplate = rw_native::MemberFunction<GetFn>(
        rw_native::Symbol("?GetGameObjectTemplate@ObjectMgr@@QEAAPEBUGameObjectTemplate@@I@Z"));
    return g_instance && g_loadTemplates && g_loadAddons && g_getTemplate;
}

bool Ready()
{
    static bool resolved = Resolve();
    return resolved;
}

struct Before
{
    uint32 entry = 0;
    bool existed = false;
    GameObjectTemplate row;
};

void Reload(ObjectMgr* manager, uint32 first, uint32 last, std::vector<Before>& before)
{
    before.clear();
    for (uint32 entry = first; entry <= last; ++entry)
    {
        GameObjectTemplate const* current = (manager->*g_getTemplate)(entry);
        Before snapshot;
        snapshot.entry = entry;
        snapshot.existed = current != nullptr;
        if (current)
            snapshot.row = *current;
        before.push_back(std::move(snapshot));
    }

    (manager->*g_loadTemplates)();
    (manager->*g_loadAddons)();
}

std::string EntryText(uint32 entry)
{
    return std::to_string(entry);
}

int Upsert(lua_State* L)
{
    if (!Ready())
        return rw::table::fail(L, "gameobject_template is unavailable: missing symbols");

    uint32 entry = 0;
    std::string reason;
    if (!rw::table::read_entry(L, 1, entry, reason))
        return rw::table::fail(L, reason);

    ObjectMgr* manager = g_instance();
    std::vector<Before> before;
    Reload(manager, entry, entry, before);

    GameObjectTemplate const* current = (manager->*g_getTemplate)(entry);
    if (!current)
    {
        rw::table::log_line("gameobject_template " + EntryText(entry) +
                            " refused: no gameobject_template row");
        return rw::table::fail(L, "no gameobject_template row for " + EntryText(entry));
    }

    Before const& previous = before.front();
    if (previous.existed && current->type != previous.row.type)
    {
        *const_cast<GameObjectTemplate*>(current) = previous.row;
        rw::table::log_line("gameobject_template " + EntryText(entry) +
                            " refused: type change is not replaceable");
        return rw::table::fail(L, "type change is not replaceable");
    }

    rw::table::log_line("gameobject_template " + EntryText(entry) +
                        (previous.existed ? " replace ok" : " insert ok"));

    rw::table::lua().pushboolean(L, 1);
    rw::table::lua().createtable(L, 0, 6);
    rw::table::set_string(L, "table", "gameobject_template");
    rw::table::set_int(L, "entry", entry);
    rw::table::set_string(L, "action", previous.existed ? "replace" : "insert");
    rw::table::set_int(L, "type", current->type);
    rw::table::set_int(L, "display_id", current->displayId);
    rw::table::set_string(L, "name", current->name);
    return 2;
}

int UpsertRange(lua_State* L)
{
    if (!Ready())
        return rw::table::fail(L, "gameobject_template is unavailable: missing symbols");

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
    std::vector<Before> before;
    Reload(manager, first, last, before);

    for (Before const& previous : before)
    {
        GameObjectTemplate const* current = (manager->*g_getTemplate)(previous.entry);
        if (!current)
        {
            rw::table::log_line("gameobject_template " + EntryText(previous.entry) +
                                " refused: no gameobject_template row");
            return rw::table::fail(L, "no gameobject_template row for " + EntryText(previous.entry));
        }
        if (previous.existed && current->type != previous.row.type)
        {
            *const_cast<GameObjectTemplate*>(current) = previous.row;
            rw::table::log_line("gameobject_template " + EntryText(previous.entry) +
                                " refused: type change is not replaceable");
            return rw::table::fail(L, "type change is not replaceable at " + EntryText(previous.entry));
        }
    }

    rw::table::log_line("gameobject_template range " + EntryText(first) + "-" + EntryText(last) +
                        " reloaded (" + std::to_string(before.size()) + " entries)");

    rw::table::lua().pushboolean(L, 1);
    rw::table::lua().createtable(L, 0, 4);
    rw::table::set_string(L, "table", "gameobject_template");
    rw::table::set_int(L, "first", first);
    rw::table::set_int(L, "last", last);
    rw::table::set_int(L, "count", static_cast<std::int64_t>(before.size()));
    return 2;
}

void Register(lua_State* L)
{
    if (!Ready())
    {
        rw_native::Log("gameobject_template is unavailable: missing symbols");
        return;
    }
    rw::table::add_table(L, "gameobject_template", Upsert, UpsertRange);
}
}

extern "C" __declspec(dllexport) void rw_register_gameobject_template(lua_State* L)
{
    Register(L);
}
