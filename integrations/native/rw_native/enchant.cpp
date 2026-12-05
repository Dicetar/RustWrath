//! H01-06: live `spellitemenchantment_dbc` insert.
//!
//! The row is already in the world DB (the caller writes it). `upsert(id)` re-applies the override
//! table through the same call the core's `LoadDBC` makes for this store:
//! `DBCStorage<SpellItemEnchantmentEntry>::LoadFromDB("spellitemenchantment_dbc", fmt)`, then
//! `SpellMgr::LoadEnchantCustomAttr` so the enchant's custom-attribute cell matches the row. The
//! format string is the core's own `SpellItemEnchantmentfmt` literal from
//! `src/server/shared/DataStores/DBCfmt.h`; the store was built with the same one.
//!
//! Insert only. An id the store already holds (the DBC file's rows included) is refused before
//! the load: items store the enchantment id and the player's stats are applied and cached when
//! the enchantment is applied, so replacing the row would leave tooltips and applied stats
//! disagreeing until every item is re-applied. The whole override table is re-read per call; that
//! is one small table, and `upsert_range` pays for one re-read rather than one per id.
//!
//! Client: stock clients need a `SpellItemEnchantment.dbc` patch row for the tooltip text;
//! RustWrath takes the text from the server (H01-07). The random-enchants roller must read
//! `RequiredLevel` for ids in the RustWrath band from `spellitemenchantment_dbc` (or this call's
//! returned `required_level`) rather than the DBC file; that change is H01-06's.

#include "table_support.h"

#include "DBCStores.h"
#include "SpellMgr.h"

#include <string>

namespace
{
using Store = DBCStorage<SpellItemEnchantmentEntry>;
using SpellMgrInstanceFn = SpellMgr* (*)();
using LoadCustomAttrFn = void (SpellMgr::*)();

Store* g_store = nullptr;
SpellMgrInstanceFn g_spellMgr = nullptr;
LoadCustomAttrFn g_loadCustomAttr = nullptr;

// The core's SpellItemEnchantmentfmt (DBCfmt.h): 38 columns, n + 7 i + 3 x + 3 i + 16 s + x + 7 i.
constexpr char kFormat[] = "niiiiiiixxxiiissssssssssssssssxiiiiiii";

bool Resolve()
{
    g_store = reinterpret_cast<Store*>(rw_native::Symbol(
        "?sSpellItemEnchantmentStore@@3V?$DBCStorage@USpellItemEnchantmentEntry@@@@A"));
    g_spellMgr = reinterpret_cast<SpellMgrInstanceFn>(
        rw_native::Symbol("?instance@SpellMgr@@SAPEAV1@XZ"));
    g_loadCustomAttr = rw_native::MemberFunction<LoadCustomAttrFn>(
        rw_native::Symbol("?LoadEnchantCustomAttr@SpellMgr@@QEAAXXZ"));
    return g_store && g_spellMgr && g_loadCustomAttr;
}

bool Ready()
{
    static bool resolved = Resolve();
    return resolved;
}

void Reload()
{
    g_store->LoadFromDB("spellitemenchantment_dbc", kFormat);
    (g_spellMgr()->*g_loadCustomAttr)();
}

void PushRow(lua_State* L, SpellItemEnchantmentEntry const& row)
{
    rw::table::Lua& api = rw::table::lua();
    rw::table::set_int(L, "required_level", row.requiredLevel);

    api.createtable(L, 3, 0);
    for (int i = 0; i < 3; ++i)
    {
        api.pushinteger(L, row.type[i]);
        api.rawseti(L, -2, i + 1);
    }
    api.setfield(L, -2, "effect_types");

    api.createtable(L, 3, 0);
    for (int i = 0; i < 3; ++i)
    {
        api.pushinteger(L, row.amount[i]);
        api.rawseti(L, -2, i + 1);
    }
    api.setfield(L, -2, "amounts");
}

int Upsert(lua_State* L)
{
    if (!Ready())
        return rw::table::fail(L, "spellitemenchantment_dbc is unavailable: missing symbols");

    uint32 entry = 0;
    std::string reason;
    if (!rw::table::read_entry(L, 1, entry, reason))
        return rw::table::fail(L, reason);

    if (g_store->LookupEntry(entry))
    {
        rw::table::log_line("spellitemenchantment_dbc " + std::to_string(entry) +
                            " refused: already loaded");
        return rw::table::fail(L, "enchant " + std::to_string(entry) +
                                      " is already loaded; enchant replays are not supported");
    }

    Reload();

    SpellItemEnchantmentEntry const* row = g_store->LookupEntry(entry);
    if (!row)
    {
        rw::table::log_line("spellitemenchantment_dbc " + std::to_string(entry) +
                            " refused: no spellitemenchantment_dbc row");
        return rw::table::fail(L, "no spellitemenchantment_dbc row for " + std::to_string(entry));
    }

    rw::table::log_line("spellitemenchantment_dbc " + std::to_string(entry) + " insert ok");

    rw::table::lua().pushboolean(L, 1);
    rw::table::lua().createtable(L, 0, 5);
    rw::table::set_string(L, "table", "spellitemenchantment_dbc");
    rw::table::set_int(L, "entry", entry);
    rw::table::set_string(L, "action", "insert");
    PushRow(L, *row);
    return 2;
}

int UpsertRange(lua_State* L)
{
    if (!Ready())
        return rw::table::fail(L, "spellitemenchantment_dbc is unavailable: missing symbols");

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

    for (uint32 entry = first; entry <= last; ++entry)
    {
        if (g_store->LookupEntry(entry))
        {
            rw::table::log_line("spellitemenchantment_dbc " + std::to_string(entry) +
                                " refused: already loaded");
            return rw::table::fail(L, "enchant " + std::to_string(entry) +
                                          " is already loaded; enchant replays are not supported");
        }
    }

    Reload();

    for (uint32 entry = first; entry <= last; ++entry)
    {
        if (!g_store->LookupEntry(entry))
        {
            rw::table::log_line("spellitemenchantment_dbc " + std::to_string(entry) +
                                " refused: no spellitemenchantment_dbc row");
            return rw::table::fail(L, "no spellitemenchantment_dbc row for " +
                                         std::to_string(entry));
        }
    }

    rw::table::log_line("spellitemenchantment_dbc range " + std::to_string(first) + "-" +
                        std::to_string(last) + " loaded (" + std::to_string(last - first + 1) +
                        " enchants)");

    rw::table::lua().pushboolean(L, 1);
    rw::table::lua().createtable(L, 0, 4);
    rw::table::set_string(L, "table", "spellitemenchantment_dbc");
    rw::table::set_int(L, "first", first);
    rw::table::set_int(L, "last", last);
    rw::table::set_int(L, "count", static_cast<std::int64_t>(last - first + 1));
    return 2;
}

// `set_required_level(entry, level)`: the one field of a loaded enchant that may change live. The
// required level only gates whether the core applies or removes the enchant (PlayerStorage's
// ApplyEnchantment), and nothing caches it, so the row is edited in place. The caller keeps
// applied stats consistent: an equipped enchant the old level blocked has to be cleared before
// the change and set again after it, or removing it later takes off stats never given.
// RustWrath's band only (100600-100999): stock and WM rows are not ours to change.
int SetRequiredLevel(lua_State* L)
{
    if (!Ready())
        return rw::table::fail(L, "spellitemenchantment_dbc is unavailable: missing symbols");

    uint32 entry = 0;
    std::string reason;
    if (!rw::table::read_entry(L, 1, entry, reason))
        return rw::table::fail(L, reason);
    if (entry < 100600 || entry > 100999)
        return rw::table::fail(L, "enchant " + std::to_string(entry) +
                                      " is outside RustWrath's band 100600-100999");

    rw::table::Lua& api = rw::table::lua();
    int isNumber = 0;
    std::int64_t level = api.type(L, 2) == 3 /* LUA_TNUMBER */ ? api.tointegerx(L, 2, &isNumber) : 0;
    if (!isNumber || level < 0 || level > 255)
        return rw::table::fail(L, "bad argument 2: level 0-255 expected");

    SpellItemEnchantmentEntry const* row = g_store->LookupEntry(entry);
    if (!row)
        return rw::table::fail(L, "enchant " + std::to_string(entry) + " is not loaded");

    uint32 const before = row->requiredLevel;
    const_cast<SpellItemEnchantmentEntry*>(row)->requiredLevel = static_cast<uint32>(level);
    rw::table::log_line("spellitemenchantment_dbc " + std::to_string(entry) + " required level " +
                        std::to_string(before) + " -> " + std::to_string(level));

    api.pushboolean(L, 1);
    api.createtable(L, 0, 5);
    rw::table::set_string(L, "table", "spellitemenchantment_dbc");
    rw::table::set_int(L, "entry", entry);
    rw::table::set_string(L, "action", "required_level");
    rw::table::set_int(L, "before", before);
    rw::table::set_int(L, "required_level", level);
    return 2;
}

void Register(lua_State* L)
{
    if (!Ready())
    {
        rw_native::Log("spellitemenchantment_dbc is unavailable: missing symbols");
        return;
    }
    rw::table::add_table(L, "spellitemenchantment_dbc", Upsert, UpsertRange,
                         { { "set_required_level", SetRequiredLevel } });
}
}

extern "C" __declspec(dllexport) void rw_register_spellitemenchantment(lua_State* L)
{
    Register(L);
}
