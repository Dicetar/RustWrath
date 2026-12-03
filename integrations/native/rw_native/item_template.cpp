//! H01-03: live `item_template` upsert.
//!
//! The core's item loader is the source of truth for all 137 fields and its validation rules. A
//! straight second call to ObjectMgr::LoadItemTemplates would be unsafe: it multiplies already
//! rate-adjusted prices and appends duplicate spell-category links. This module therefore snapshots
//! the live item nodes and category index, lets the verified core loader parse the DB rows, keeps
//! only the requested parsed rows, restores every unrelated node, and rebuilds the two indexes.
//!
//! The verified BridgeLab loader does not clear `_itemTemplateStore`; it writes through
//! `_itemTemplateStore[entry]`, and unordered_map node addresses remain stable across rehash.
//! Existing nodes are restored and a requested replacement is assigned in place. State already
//! materialised on an Item (charges, random rolls, durability, binding and stack count) is outside
//! this call.

#include "table_support.h"

#include "DBCStores.h"
#include "ObjectMgr.h"

#include <algorithm>
#include <iterator>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>

namespace
{
using InstanceFn = ObjectMgr* (*)();
using LoadFn = void (ObjectMgr::*)();
using GetFn = ItemTemplate const* (ObjectMgr::*)(uint32);

InstanceFn g_instance = nullptr;
LoadFn g_loadTemplates = nullptr;
GetFn g_getTemplate = nullptr;

// The core's global lives in worldserver.exe, which this DLL never links against: a direct
// reference is an unresolved external. Resolve it from the verified PDB like the entry points.
constexpr char kCategoriesSymbol[] =
    "?sSpellsByCategoryStore@@3V?$unordered_map@IV?$set@U?$pair@_NI@std@@U?$less@U?$pair@_NI@std@@"
    "@2@V?$allocator@U?$pair@_NI@std@@@2@@std@@U?$hash@I@2@U?$equal_to@I@2@V?$allocator@U?$pair@"
    "$$CBIV?$set@U?$pair@_NI@std@@U?$less@U?$pair@_NI@std@@@2@V?$allocator@U?$pair@_NI@std@@@2@"
    "@std@@@std@@@2@@std@@A";
SpellCategoryStore* g_categories = nullptr;

SpellCategoryStore& Categories()
{
    return *g_categories;
}

bool Resolve()
{
    g_instance = reinterpret_cast<InstanceFn>(rw_native::Symbol("?instance@ObjectMgr@@SAPEAV1@XZ"));
    g_loadTemplates = rw_native::MemberFunction<LoadFn>(
        rw_native::Symbol("?LoadItemTemplates@ObjectMgr@@QEAAXXZ"));
    g_getTemplate = rw_native::MemberFunction<GetFn>(
        rw_native::Symbol("?GetItemTemplate@ObjectMgr@@QEAAPEBUItemTemplate@@I@Z"));
    g_categories = static_cast<SpellCategoryStore*>(rw_native::Symbol(kCategoriesSymbol));
    return g_instance && g_loadTemplates && g_getTemplate && g_categories;
}

bool Ready()
{
    static bool resolved = Resolve();
    return resolved;
}

using ItemSnapshot = std::unordered_map<uint32, ItemTemplate>;
using LoadedRows = std::unordered_map<uint32, ItemTemplate>;

struct StoreSnapshot
{
    ItemSnapshot items;
    SpellCategoryStore categories;
};

StoreSnapshot Snapshot(ObjectMgr* manager)
{
    StoreSnapshot snapshot;
    ItemTemplateContainer const* store = manager->GetItemTemplateStore();
    snapshot.items.reserve(store->size());
    for (auto const& [entry, item] : *store)
        snapshot.items.emplace(entry, item);
    snapshot.categories = Categories();
    return snapshot;
}

void AddItemCategoryLinks(ItemTemplate const& item)
{
    for (uint8 i = 0; i < MAX_ITEM_PROTO_SPELLS; ++i)
    {
        if (item.Spells[i].SpellId && item.Spells[i].SpellCategory &&
            item.Spells[i].SpellCategoryCooldown)
            Categories()[item.Spells[i].SpellCategory].emplace(
                true, item.Spells[i].SpellId);
    }
}

void RebuildIndexes(ObjectMgr* manager, StoreSnapshot const& snapshot)
{
    auto* store = const_cast<ItemTemplateContainer*>(manager->GetItemTemplateStore());
    auto* fast = const_cast<std::vector<ItemTemplate*>*>(manager->GetItemTemplateStoreFast());

    // LoadItemTemplates adds `true` links for item spells. Preserve the DBC/non-item links and
    // regenerate all item links from the final store, so a replacement cannot leave a stale link.
    Categories() = snapshot.categories;
    for (auto& [category, spells] : Categories())
        for (auto itr = spells.begin(); itr != spells.end();)
            itr = itr->first ? spells.erase(itr) : std::next(itr);

    for (auto const& [entry, item] : *store)
        AddItemCategoryLinks(item);

    uint32 max = 0;
    for (auto const& [entry, item] : *store)
        max = std::max(max, entry);

    fast->clear();
    if (max)
    {
        fast->resize(max + 1, nullptr);
        for (auto& [entry, item] : *store)
            (*fast)[entry] = &item;
    }
}

void RestoreSnapshot(ObjectMgr* manager, StoreSnapshot const& snapshot)
{
    auto* store = const_cast<ItemTemplateContainer*>(manager->GetItemTemplateStore());

    for (auto itr = store->begin(); itr != store->end();)
    {
        if (!snapshot.items.contains(itr->first))
            itr = store->erase(itr);
        else
            ++itr;
    }

    for (auto const& [entry, item] : snapshot.items)
        store->at(entry) = item;

    RebuildIndexes(manager, snapshot);
}

enum class OnMissing
{
    Stop, // upsert/upsert_range: rows after the first missing entry are discarded
    Skip, // refresh_all: a missing row keeps its live template
};

LoadedRows ReloadRequested(ObjectMgr* manager, std::vector<uint32> const& entries,
                           StoreSnapshot const& snapshot, OnMissing onMissing = OnMissing::Stop)
{
    auto* store = const_cast<ItemTemplateContainer*>(manager->GetItemTemplateStore());
    for (uint32 entry : entries)
    {
        auto itr = store->find(entry);
        if (itr != store->end())
            itr->second = ItemTemplate{};
    }

    (manager->*g_loadTemplates)();

    auto const* loadedStore = manager->GetItemTemplateStore();
    LoadedRows loaded;
    loaded.reserve(entries.size());
    for (uint32 entry : entries)
    {
        auto itr = loadedStore->find(entry);
        if (itr == loadedStore->end() || itr->second.ItemId != entry ||
            (manager->*g_getTemplate)(entry) != &itr->second)
        {
            if (onMissing == OnMissing::Stop)
                break;
            continue;
        }
        loaded.emplace(entry, itr->second);
    }

    // Keep the contract's stop-at-first-failure behavior: rows before the first missing entry
    // remain applied, while rows after it are discarded from this batch.
    RestoreSnapshot(manager, snapshot);
    auto* mutableStore = const_cast<ItemTemplateContainer*>(manager->GetItemTemplateStore());
    for (auto const& [entry, item] : loaded)
        (*mutableStore)[entry] = item;

    RebuildIndexes(manager, snapshot);
    return loaded;
}

std::string EntryText(uint32 entry)
{
    return std::to_string(entry);
}

void PushInfo(lua_State* L, uint32 entry, char const* action, ItemTemplate const& item)
{
    rw::table::log_line("item_template " + EntryText(entry) + " " + action + " ok");

    rw::table::Lua& api = rw::table::lua();
    api.pushboolean(L, 1);
    api.createtable(L, 0, 8);
    rw::table::set_string(L, "table", "item_template");
    rw::table::set_int(L, "entry", entry);
    rw::table::set_string(L, "action", action);
    rw::table::set_string(L, "name", item.Name1);
    rw::table::set_int(L, "class", item.Class);
    rw::table::set_int(L, "subclass", item.SubClass);
    rw::table::set_int(L, "quality", item.Quality);
    rw::table::set_int(L, "display_id", item.DisplayInfoID);
    rw::table::set_int(L, "inventory_type", item.InventoryType);
}

int Upsert(lua_State* L)
{
    if (!Ready())
        return rw::table::fail(L, "item_template is unavailable: missing symbols");

    uint32 entry = 0;
    std::string reason;
    if (!rw::table::read_entry(L, 1, entry, reason))
        return rw::table::fail(L, reason);

    ObjectMgr* manager = g_instance();
    StoreSnapshot snapshot = Snapshot(manager);
    bool existed = snapshot.items.contains(entry);
    LoadedRows loaded = ReloadRequested(manager, { entry }, snapshot);
    auto item = loaded.find(entry);
    if (item == loaded.end())
    {
        rw::table::log_line("item_template " + EntryText(entry) +
                            " refused: no item_template row");
        return rw::table::fail(L, "no item_template row for " + EntryText(entry));
    }

    PushInfo(L, entry, existed ? "replace" : "insert", item->second);
    return 2;
}

int UpsertRange(lua_State* L)
{
    if (!Ready())
        return rw::table::fail(L, "item_template is unavailable: missing symbols");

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

    std::vector<uint32> entries;
    entries.reserve(last - first + 1);
    for (uint32 entry = first; entry <= last; ++entry)
        entries.push_back(entry);

    ObjectMgr* manager = g_instance();
    StoreSnapshot snapshot = Snapshot(manager);
    LoadedRows loaded = ReloadRequested(manager, entries, snapshot);

    for (uint32 entry : entries)
    {
        auto item = loaded.find(entry);
        if (item == loaded.end())
        {
            rw::table::log_line("item_template " + EntryText(entry) +
                                " refused: no item_template row");
            return rw::table::fail(L, "no item_template row for " + EntryText(entry));
        }

        char const* action = snapshot.items.contains(entry) ? "replace" : "insert";
        rw::table::log_line("item_template " + EntryText(entry) + " " + action + " ok");
    }

    rw::table::Lua& api = rw::table::lua();
    api.pushboolean(L, 1);
    api.createtable(L, 0, 4);
    rw::table::set_string(L, "table", "item_template");
    rw::table::set_int(L, "first", first);
    rw::table::set_int(L, "last", last);
    rw::table::set_int(L, "count", static_cast<std::int64_t>(last - first + 1));
    return 2;
}

// Re-reads every live item from the DB in one loader pass, for a change across thousands of rows
// (a server-wide stack size change). Each live node is reset before the load, so the loader's
// price scaling and category links apply once; a row no longer in the DB keeps its live template.
// New DB rows are not added (use upsert for those).
int RefreshAll(lua_State* L)
{
    if (!Ready())
        return rw::table::fail(L, "item_template is unavailable: missing symbols");

    ObjectMgr* manager = g_instance();
    StoreSnapshot snapshot = Snapshot(manager);
    std::vector<uint32> entries;
    entries.reserve(snapshot.items.size());
    for (auto const& [entry, item] : snapshot.items)
        entries.push_back(entry);

    LoadedRows loaded = ReloadRequested(manager, entries, snapshot, OnMissing::Skip);
    std::size_t kept = entries.size() - loaded.size();
    rw::table::log_line("item_template refresh_all ok: " + std::to_string(loaded.size()) +
                        " reloaded, " + std::to_string(kept) + " kept (no DB row)");

    rw::table::Lua& api = rw::table::lua();
    api.pushboolean(L, 1);
    api.createtable(L, 0, 4);
    rw::table::set_string(L, "table", "item_template");
    rw::table::set_string(L, "action", "refresh_all");
    rw::table::set_int(L, "count", static_cast<std::int64_t>(loaded.size()));
    rw::table::set_int(L, "kept", static_cast<std::int64_t>(kept));
    return 2;
}

void Register(lua_State* L)
{
    if (!Ready())
    {
        rw_native::Log("item_template is unavailable: missing symbols");
        return;
    }
    rw::table::add_table(L, "item_template", Upsert, UpsertRange, { { "refresh_all", RefreshAll } });
}
}

extern "C" __declspec(dllexport) void rw_register_item_template(lua_State* L)
{
    Register(L);
}
