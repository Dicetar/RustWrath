//! H01-05: live `spell_dbc` insert (new spells, insert only).
//!
//! The core has no public way to add one `SpellInfo` to a running `SpellMgr`: `mSpellInfoMap` is
//! private and the only builder, `LoadSpellInfoStore`, deletes every live `SpellInfo` first. A
//! core hook would need a rebuild, which the hotpatch-only rule forbids. This module therefore
//! writes the private state itself, under three guards:
//!
//! 1. Layout gate. Private members are reached through pointers to members taken from the same
//!    AzerothCore headers (an explicit instantiation does not check access; standard C++). Before
//!    registering, the module compares every size and offset it relies on with the verified PDB's
//!    type records (`rw_native::TypeSize` / `MemberOffset`) and does not register on any
//!    difference, so a header that drifted from the binary never writes.
//! 2. The core does every step. The `SpellEntry` comes from the core's DBC database loader (one
//!    row), the `SpellInfo` from its own constructor, and the post-processing from the core's own
//!    startup passes. Nothing here re-implements a core rule except the one noted below.
//! 3. Validation first. The row is checked against the bounds `LoadSpellInfoStore` asserts
//!    (effect, aura and target indexes) and the power type before any `SpellInfo` exists.
//!
//! How the startup passes run for new spells:
//! - Passes that mutate `SpellInfo`s (specific/aura state; custom attributes with the
//!   `spell_custom_attr` row, the cooldown override, the explicit target mask and the
//!   `OnLoadSpellCustomAttr` script hook; immunities) are not idempotent over the whole store:
//!   custom attributes read bits that the same pass sets later. They run against a *solo view*:
//!   `mSpellInfoMap` is swapped for a vector of the same size that holds only the new spells, so
//!   no stock spell is touched, and is swapped back afterwards. The one cross-spell rule in those
//!   passes that can change a new spell (a binary spell whose periodic trigger spells are all
//!   non-binary loses the binary bit) is applied again afterwards against the full store; that
//!   is the copied rule, from `LoadSpellInfoCustomAttributes`.
//! - Passes that only rebuild a DB-table map (`spell_cooldown_overrides`,
//!   `spell_target_position`, `spell_proc` with the generated default procs, `spell_bonus_data`,
//!   `spell_threat`, `spell_linked_spell`) run with the full store against an empty scratch map
//!   swapped in for the live one. Afterwards only the entries that involve a new id are copied
//!   into the live map; inserts keep the address of every existing element.
//! - `LoadEnchantCustomAttr` (idempotent over the whole store) runs when a new spell enchants an
//!   item.
//!
//! Not applied for a new id (rows for it are ignored, as CONTRACT.md states): spell ranks and
//! chains, `spell_required`, learn skills, skill-line abilities, spell groups and stack rules,
//! `spell_area`, pet auras and pet level-up spells, mixology, jump distances.
//!
//! Growth cap: no growth. The id must be below `mSpellInfoMap.size()` (the Spell.dbc maximum + 1;
//! 998000 on BridgeLab), so neither `mSpellInfoMap` nor the DBC index table reallocates.
//!
//! Thread: world update thread only, from the deferred slot CONTRACT.md names. While the solo
//! view is in place every other spell is hidden from `SpellMgr`; nothing else runs then.

#include "table_support.h"

#include "DBCStores.h"
#include "DBCfmt.h"
#include "SpellAuraDefines.h"
#include "SpellInfo.h"
#include "SpellMgr.h"

#include <algorithm>
#include <initializer_list>
#include <set>
#include <string>
#include <type_traits>
#include <utility>
#include <vector>

namespace
{
// ---------------------------------------------------------------------------------------------
// Private members, by pointer to member.
template <typename Tag, typename Tag::type Member>
struct Steal
{
    friend typename Tag::type Get(Tag)
    {
        return Member;
    }
};

#define RW_STEAL(TagName, Type, Member)                                                           \
    struct TagName                                                                                \
    {                                                                                             \
        using type = Type SpellMgr::*;                                                            \
        friend type Get(TagName);                                                                 \
    };                                                                                            \
    template struct Steal<TagName, &SpellMgr::Member>

RW_STEAL(InfoMapTag, SpellInfoMap, mSpellInfoMap);
RW_STEAL(ProcMapTag, SpellProcMap, mSpellProcMap);
RW_STEAL(BonusMapTag, SpellBonusMap, mSpellBonusMap);
RW_STEAL(ThreatMapTag, SpellThreatMap, mSpellThreatMap);
RW_STEAL(LinkedMapTag, SpellLinkedMap, mSpellLinkedMap);
RW_STEAL(CooldownMapTag, SpellCooldownOverrideMap, mSpellCooldownOverrideMap);
RW_STEAL(TargetPositionTag, SpellTargetPositionMap, mSpellTargetPositions);
#undef RW_STEAL

template <typename Tag>
auto& Member(SpellMgr* manager)
{
    return manager->*Get(Tag{});
}

// ---------------------------------------------------------------------------------------------
// Core entry points, from the verified PDB.
using Store = DBCStorage<SpellEntry>;
using SpellMgrInstanceFn = SpellMgr* (*)();
using PassFn = void (SpellMgr::*)();
// A constructor is not addressable as a member pointer. On x64 it is an ordinary call with
// `this` first, returning `this`.
using SpellInfoCtorFn = SpellInfo* (*)(void* self, SpellEntry const* entry);

Store* g_store = nullptr;
SpellMgrInstanceFn g_spellMgr = nullptr;
SpellInfoCtorFn g_construct = nullptr;
// `DBCStorage<T>::_indexTable` is a private member of an unnamed union type, which a member
// pointer cannot name; its offset comes from the PDB and is bounds-checked against the store.
std::int64_t g_indexTableOffset = -1;

struct Passes
{
    PassFn specificAndAuraState = nullptr;
    PassFn customAttributes = nullptr;
    PassFn immunities = nullptr;
    PassFn cooldownOverrides = nullptr;
    PassFn targetPositions = nullptr;
    PassFn procs = nullptr;
    PassFn bonuses = nullptr;
    PassFn threats = nullptr;
    PassFn linked = nullptr;
    PassFn enchantCustomAttr = nullptr;
} g_pass;

PassFn ResolvePass(char const* name)
{
    return rw_native::MemberFunction<PassFn>(rw_native::Symbol(name));
}

bool ResolveSymbols()
{
    g_store = static_cast<Store*>(rw_native::Symbol("?sSpellStore@@3V?$DBCStorage@USpellEntry@@@@A"));
    g_spellMgr = reinterpret_cast<SpellMgrInstanceFn>(
        rw_native::Symbol("?instance@SpellMgr@@SAPEAV1@XZ"));
    g_construct = reinterpret_cast<SpellInfoCtorFn>(
        rw_native::Symbol("??0SpellInfo@@QEAA@PEBUSpellEntry@@@Z"));
    g_pass.specificAndAuraState = ResolvePass("?LoadSpellSpecificAndAuraState@SpellMgr@@QEAAXXZ");
    g_pass.customAttributes = ResolvePass("?LoadSpellInfoCustomAttributes@SpellMgr@@QEAAXXZ");
    g_pass.immunities = ResolvePass("?LoadSpellInfoImmunities@SpellMgr@@QEAAXXZ");
    g_pass.cooldownOverrides = ResolvePass("?LoadSpellCooldownOverrides@SpellMgr@@QEAAXXZ");
    g_pass.targetPositions = ResolvePass("?LoadSpellTargetPositions@SpellMgr@@QEAAXXZ");
    g_pass.procs = ResolvePass("?LoadSpellProcs@SpellMgr@@QEAAXXZ");
    g_pass.bonuses = ResolvePass("?LoadSpellBonuses@SpellMgr@@QEAAXXZ");
    g_pass.threats = ResolvePass("?LoadSpellThreats@SpellMgr@@QEAAXXZ");
    g_pass.linked = ResolvePass("?LoadSpellLinked@SpellMgr@@QEAAXXZ");
    g_pass.enchantCustomAttr = ResolvePass("?LoadEnchantCustomAttr@SpellMgr@@QEAAXXZ");

    return g_store && g_spellMgr && g_construct && g_pass.specificAndAuraState &&
           g_pass.customAttributes && g_pass.immunities && g_pass.cooldownOverrides &&
           g_pass.targetPositions && g_pass.procs && g_pass.bonuses && g_pass.threats &&
           g_pass.linked && g_pass.enchantCustomAttr;
}

// ---------------------------------------------------------------------------------------------
// Layout gate.
template <typename Tag>
std::int64_t CompiledOffset(SpellMgr* manager)
{
    return reinterpret_cast<char const*>(&Member<Tag>(manager)) -
           reinterpret_cast<char const*>(manager);
}

bool CheckOffset(char const* name, std::int64_t compiled, std::string& reason)
{
    std::int64_t binary = rw_native::MemberOffset("SpellMgr", name);
    if (binary == compiled)
        return true;
    reason = std::string("SpellMgr::") + name + " is at " + std::to_string(binary) +
             " in the PDB but at " + std::to_string(compiled) + " in this build";
    return false;
}

bool CheckSize(char const* type, std::size_t compiled, std::string& reason)
{
    std::int64_t binary = rw_native::TypeSize(type);
    if (binary == static_cast<std::int64_t>(compiled))
        return true;
    reason = std::string(type) + " is " + std::to_string(binary) + " bytes in the PDB but " +
             std::to_string(compiled) + " in this build";
    return false;
}

bool CheckLayout(std::string& reason)
{
    SpellMgr* manager = g_spellMgr();
    if (!CheckSize("SpellMgr", sizeof(SpellMgr), reason) ||
        !CheckSize("SpellInfo", sizeof(SpellInfo), reason) ||
        !CheckSize("SpellEntry", sizeof(SpellEntry), reason) ||
        !CheckSize("DBCStorage<SpellEntry>", sizeof(Store), reason) ||
        !CheckOffset("mSpellInfoMap", CompiledOffset<InfoMapTag>(manager), reason) ||
        !CheckOffset("mSpellProcMap", CompiledOffset<ProcMapTag>(manager), reason) ||
        !CheckOffset("mSpellBonusMap", CompiledOffset<BonusMapTag>(manager), reason) ||
        !CheckOffset("mSpellThreatMap", CompiledOffset<ThreatMapTag>(manager), reason) ||
        !CheckOffset("mSpellLinkedMap", CompiledOffset<LinkedMapTag>(manager), reason) ||
        !CheckOffset("mSpellCooldownOverrideMap", CompiledOffset<CooldownMapTag>(manager), reason) ||
        !CheckOffset("mSpellTargetPositions", CompiledOffset<TargetPositionTag>(manager), reason))
        return false;

    g_indexTableOffset = rw_native::MemberOffset("DBCStorage<SpellEntry>", "_indexTable");
    if (g_indexTableOffset < 0 ||
        g_indexTableOffset + static_cast<std::int64_t>(sizeof(void*)) > static_cast<std::int64_t>(sizeof(Store)))
    {
        reason = "DBCStorage<SpellEntry>::_indexTable is missing or outside the store";
        return false;
    }
    return true;
}

std::string g_unavailable;

bool Ready()
{
    static bool ready = [] {
        if (!ResolveSymbols())
        {
            g_unavailable = "spell_dbc is unavailable: missing symbols";
            return false;
        }
        std::string reason;
        if (!CheckLayout(reason))
        {
            g_unavailable = "spell_dbc is unavailable: layout differs from the PDB (" + reason + ")";
            return false;
        }
        return true;
    }();
    return ready;
}

// ---------------------------------------------------------------------------------------------
// Steps.

/// The DBC database loader builds "SELECT * FROM `<table>` ORDER BY `ID` DESC". A table name that
/// carries a WHERE clause and ends in a comment makes the core read this one row, so a call does
/// not re-allocate the ~26,000 other override rows (the core never frees a replaced block).
std::string OneRowTable(uint32 id)
{
    return "spell_dbc` WHERE `ID` = " + std::to_string(id) + " -- ";
}

/// Takes a row that failed validation out of the DBC index again. `SetEntry(id, nullptr)` cannot:
/// it `delete`s the slot, and a database row lives inside the loader's block.
void ClearIndexSlot(uint32 id)
{
    auto** index = *reinterpret_cast<SpellEntry***>(reinterpret_cast<char*>(g_store) + g_indexTableOffset);
    index[id] = nullptr;
}

bool Validate(SpellEntry const& entry, std::string& detail)
{
    for (uint8 i = 0; i < MAX_SPELL_EFFECTS; ++i)
    {
        std::string effect = std::to_string(i + 1);
        if (entry.Effect[i] >= TOTAL_SPELL_EFFECTS)
            detail = "Effect" + effect + " = " + std::to_string(entry.Effect[i]);
        else if (entry.EffectApplyAuraName[i] >= TOTAL_AURAS)
            detail = "EffectApplyAuraName" + effect + " = " + std::to_string(entry.EffectApplyAuraName[i]);
        else if (entry.EffectImplicitTargetA[i] >= TOTAL_SPELL_TARGETS)
            detail = "EffectImplicitTargetA" + effect + " = " + std::to_string(entry.EffectImplicitTargetA[i]);
        else if (entry.EffectImplicitTargetB[i] >= TOTAL_SPELL_TARGETS)
            detail = "EffectImplicitTargetB" + effect + " = " + std::to_string(entry.EffectImplicitTargetB[i]);
        if (!detail.empty())
            return false;
    }
    // Unit power fields are indexed by the power type; POWER_HEALTH (-2) is the one valid value
    // outside that range.
    if (entry.PowerType >= MAX_POWERS && entry.PowerType != uint32(POWER_HEALTH))
    {
        detail = "PowerType = " + std::to_string(entry.PowerType);
        return false;
    }
    return true;
}

/// Runs whole-store passes that mutate SpellInfos against a view holding only the new spells.
void RunSolo(SpellMgr* manager, std::vector<std::pair<uint32, SpellInfo*>> const& added,
             std::initializer_list<PassFn> passes)
{
    SpellInfoMap& live = Member<InfoMapTag>(manager);
    SpellInfoMap solo(live.size(), nullptr);
    for (auto const& [id, info] : added)
        solo[id] = info;

    struct SwapBack
    {
        SpellInfoMap& live;
        SpellInfoMap& kept;
        ~SwapBack() { live.swap(kept); }
    };
    live.swap(solo); // `solo` now holds the full store
    SwapBack restore{ live, solo };
    for (PassFn pass : passes)
        (manager->*pass)();
}

/// The binary-spell rule from the end of LoadSpellInfoCustomAttributes. In the solo view the
/// trigger spells were invisible, so it is applied again with the full store.
void ApplyBinaryTriggerRule(SpellMgr* manager, SpellInfo* info)
{
    if (!(info->AttributesCu & SPELL_ATTR0_CU_BINARY_SPELL))
        return;

    bool allNonBinary = true;
    bool overrideAttr = false;
    for (SpellEffectInfo const& effect : info->GetEffects())
    {
        if (!effect.ApplyAuraName || !effect.TriggerSpell)
            continue;
        switch (effect.ApplyAuraName)
        {
            case SPELL_AURA_PERIODIC_TRIGGER_SPELL:
            case SPELL_AURA_PERIODIC_TRIGGER_SPELL_FROM_CLIENT:
            case SPELL_AURA_PERIODIC_TRIGGER_SPELL_WITH_VALUE:
                if (SpellInfo const* trigger = manager->GetSpellInfo(effect.TriggerSpell))
                {
                    overrideAttr = true;
                    if (trigger->AttributesCu & SPELL_ATTR0_CU_BINARY_SPELL)
                        allNonBinary = false;
                }
                break;
            default:
                break;
        }
    }

    if (overrideAttr && allNonBinary)
        info->AttributesCu &= ~SPELL_ATTR0_CU_BINARY_SPELL;
}

/// Rebuilds one DB-table map with the core's loader into an empty scratch map, then makes the
/// live entries that `involves` selects equal to the rebuilt ones: selected live entries the DB
/// no longer has are erased, selected rebuilt entries are inserted or replace the live value.
/// Every other live entry is untouched, and the live map is swapped out, never cleared. Callers
/// look these entries up per use (no stored pointers), so a replaced value is safe.
template <typename Tag, typename Involves>
std::size_t MergeFromScratch(SpellMgr* manager, PassFn pass, Involves involves)
{
    auto& live = Member<Tag>(manager);
    std::remove_reference_t<decltype(live)> rebuilt;

    struct SwapBack
    {
        decltype(live) a;
        decltype(live) b;
        ~SwapBack() { a.swap(b); }
    };
    live.swap(rebuilt); // `rebuilt` holds the live entries; `live` is empty for the loader
    {
        SwapBack restore{ live, rebuilt };
        (manager->*pass)();
    } // now `live` holds the live entries again and `rebuilt` the loader's result

    for (auto itr = live.begin(); itr != live.end();)
    {
        if (involves(itr->first, itr->second) && !rebuilt.contains(itr->first))
            itr = live.erase(itr);
        else
            ++itr;
    }

    std::size_t kept = 0;
    for (auto const& [key, value] : rebuilt)
        if (involves(key, value))
        {
            live.insert_or_assign(key, value);
            ++kept;
        }
    return kept;
}

/// `spell_linked_spell` keys are the trigger id, offset by `SPELL_LINKED_MAX_SPELLS * type` and
/// negated for remove links (LoadSpellLinked). Any reading that names an id counts; a key that is
/// ambiguous between two spells only ever receives the rebuilt (current DB) value.
bool LinkKeyNames(int32 key, std::set<uint32> const& ids)
{
    std::int64_t base = key < 0 ? -std::int64_t(key) : std::int64_t(key);
    for (std::int64_t type = 0; type <= 2; ++type)
    {
        std::int64_t id = base - type * SPELL_LINKED_MAX_SPELLS;
        if (id > 0 && ids.contains(uint32(id)))
            return true;
    }
    return false;
}

bool LinkInvolves(int32 key, std::vector<int32> const& effects, std::set<uint32> const& ids)
{
    return LinkKeyNames(key, ids) || std::any_of(effects.begin(), effects.end(), [&ids](int32 effect) {
               return ids.contains(uint32(effect < 0 ? -effect : effect));
           });
}

bool EnchantsItem(SpellInfo const* info)
{
    for (SpellEffectInfo const& effect : info->GetEffects())
        switch (effect.Effect)
        {
            case SPELL_EFFECT_ENCHANT_ITEM:
            case SPELL_EFFECT_ENCHANT_ITEM_TEMPORARY:
            case SPELL_EFFECT_ENCHANT_ITEM_PRISMATIC:
            case SPELL_EFFECT_ENCHANT_HELD_ITEM:
                return true;
            default:
                break;
        }
    return false;
}

/// Insert one spell's SpellEntry and SpellInfo, or refuse with the contract's reason.
SpellInfo* InsertOne(SpellMgr* manager, uint32 id, std::string& reason)
{
    SpellInfoMap& infos = Member<InfoMapTag>(manager);
    if (id >= infos.size())
    {
        reason = "spell " + std::to_string(id) + " is above the growth cap " +
                 std::to_string(infos.size() - 1);
        return nullptr;
    }
    if (g_store->LookupEntry(id) || infos[id])
    {
        reason = "spell " + std::to_string(id) +
                 " is already loaded; spell replays are not supported";
        return nullptr;
    }

    std::string table = OneRowTable(id);
    g_store->LoadFromDB(table.c_str(), SpellEntryfmt);
    SpellEntry const* entry = g_store->LookupEntry(id);
    if (!entry)
    {
        reason = "no spell_dbc row for " + std::to_string(id);
        return nullptr;
    }

    std::string detail;
    if (!Validate(*entry, detail))
    {
        ClearIndexSlot(id);
        reason = "spell " + std::to_string(id) + " fails SpellInfo validation (" + detail + ")";
        return nullptr;
    }

    // Same heap as the core's `delete` at shutdown: both sides use the shared UCRT.
    void* memory = ::operator new(sizeof(SpellInfo));
    SpellInfo* info = g_construct(memory, entry);
    infos[id] = info;
    return info;
}

/// The single-spell startup post-processing, for every spell this call added.
void PostProcess(SpellMgr* manager, std::vector<std::pair<uint32, SpellInfo*>> const& added)
{
    std::set<uint32> ids;
    bool enchants = false;
    for (auto const& [id, info] : added)
    {
        ids.insert(id);
        enchants = enchants || EnchantsItem(info);
    }
    auto isNew = [&ids](uint32 id) { return ids.contains(id); };

    // Startup order: cooldown overrides (read inside the custom-attribute pass) first.
    MergeFromScratch<CooldownMapTag>(manager, g_pass.cooldownOverrides,
                                     [&](uint32 key, auto const&) { return isNew(key); });

    RunSolo(manager, added,
            { g_pass.specificAndAuraState, g_pass.customAttributes, g_pass.immunities });
    for (auto const& [id, info] : added)
        ApplyBinaryTriggerRule(manager, info);

    MergeFromScratch<TargetPositionTag>(manager, g_pass.targetPositions,
                                        [&](auto const& key, auto const&) { return isNew(key.first); });
    MergeFromScratch<ProcMapTag>(manager, g_pass.procs,
                                 [&](uint32 key, auto const&) { return isNew(key); });
    MergeFromScratch<BonusMapTag>(manager, g_pass.bonuses,
                                  [&](uint32 key, auto const&) { return isNew(key); });
    MergeFromScratch<ThreatMapTag>(manager, g_pass.threats,
                                   [&](uint32 key, auto const&) { return isNew(key); });
    // A link keyed by a stock trigger that now names a new spell gets the rebuilt list, which is
    // the stock list plus the new effect.
    MergeFromScratch<LinkedMapTag>(manager, g_pass.linked,
                                   [&](int32 key, std::vector<int32> const& effects) {
                                       return LinkInvolves(key, effects, ids);
                                   });

    if (enchants)
        (manager->*g_pass.enchantCustomAttr)();
}

std::string Text(uint32 id)
{
    return std::to_string(id);
}

int Upsert(lua_State* L)
{
    if (!Ready())
        return rw::table::fail(L, g_unavailable);

    uint32 id = 0;
    std::string reason;
    if (!rw::table::read_entry(L, 1, id, reason))
        return rw::table::fail(L, reason);

    SpellMgr* manager = g_spellMgr();
    SpellInfo* info = InsertOne(manager, id, reason);
    if (!info)
    {
        rw::table::log_line("spell_dbc " + Text(id) + " refused: " + reason);
        return rw::table::fail(L, reason);
    }
    PostProcess(manager, { { id, info } });
    rw::table::log_line("spell_dbc " + Text(id) + " insert ok");

    rw::table::Lua& api = rw::table::lua();
    api.pushboolean(L, 1);
    api.createtable(L, 0, 5);
    rw::table::set_string(L, "table", "spell_dbc");
    rw::table::set_int(L, "entry", id);
    rw::table::set_string(L, "action", "insert");
    rw::table::set_string(L, "name", info->SpellName[0] ? info->SpellName[0] : "");
    rw::table::set_int(L, "school_mask", info->SchoolMask);
    return 2;
}

/// Ascending, stopping at the first refusal; spells before it stay inserted (the contract's
/// non-transactional range). The post-processing runs once for the whole batch.
int UpsertRange(lua_State* L)
{
    if (!Ready())
        return rw::table::fail(L, g_unavailable);

    uint32 first = 0;
    uint32 last = 0;
    std::string reason;
    if (!rw::table::read_entry(L, 1, first, reason) || !rw::table::read_entry(L, 2, last, reason))
        return rw::table::fail(L, reason);
    if (first > last)
        return rw::table::fail(L, "range first is greater than last");
    if (last - first + 1 > 512)
        return rw::table::fail(L, "range too large: maximum is 512 entries");

    SpellMgr* manager = g_spellMgr();
    std::vector<std::pair<uint32, SpellInfo*>> added;
    for (uint32 id = first; id <= last; ++id)
    {
        SpellInfo* info = InsertOne(manager, id, reason);
        if (!info)
            break;
        added.emplace_back(id, info);
    }
    if (!added.empty())
        PostProcess(manager, added);
    for (auto const& [id, info] : added)
        rw::table::log_line("spell_dbc " + Text(id) + " insert ok");

    if (added.size() != last - first + 1)
    {
        uint32 failed = first + static_cast<uint32>(added.size());
        rw::table::log_line("spell_dbc " + Text(failed) + " refused: " + reason);
        return rw::table::fail(L, reason);
    }

    rw::table::Lua& api = rw::table::lua();
    api.pushboolean(L, 1);
    api.createtable(L, 0, 4);
    rw::table::set_string(L, "table", "spell_dbc");
    rw::table::set_int(L, "first", first);
    rw::table::set_int(L, "last", last);
    rw::table::set_int(L, "count", static_cast<std::int64_t>(added.size()));
    return 2;
}

// ---------------------------------------------------------------------------------------------
// `spell_proc` and `spell_linked_spell`: refresh the rows of a spell that is already loaded (WM's
// shell spells, H01-08). Insert, replace and delete: after the call the live entries for the id
// equal what the core's loader builds from the DB now, including `spell_proc`'s generated default
// proc when the table has no row. Every other spell's entries are untouched.

struct Refresh
{
    char const* table;
    PassFn Passes::* pass;
    bool linked;
};

constexpr Refresh kProcRefresh{ "spell_proc", &Passes::procs, false };
constexpr Refresh kLinkedRefresh{ "spell_linked_spell", &Passes::linked, true };

int RunRefresh(lua_State* L, Refresh const& refresh, uint32 first, uint32 last)
{
    SpellMgr* manager = g_spellMgr();
    std::set<uint32> ids;
    for (uint32 id = first; id <= last; ++id)
    {
        if (!manager->GetSpellInfo(id))
        {
            std::string reason = "spell " + Text(id) + " is not loaded";
            rw::table::log_line(std::string(refresh.table) + " " + Text(id) + " refused: " + reason);
            return rw::table::fail(L, reason);
        }
        ids.insert(id);
    }

    std::size_t entries = 0;
    if (refresh.linked)
        entries = MergeFromScratch<LinkedMapTag>(
            manager, g_pass.*refresh.pass,
            [&](int32 key, std::vector<int32> const& effects) { return LinkInvolves(key, effects, ids); });
    else
        entries = MergeFromScratch<ProcMapTag>(manager, g_pass.*refresh.pass,
                                               [&](uint32 key, auto const&) { return ids.contains(key); });

    for (uint32 id : ids)
        rw::table::log_line(std::string(refresh.table) + " " + Text(id) + " refresh ok");

    rw::table::Lua& api = rw::table::lua();
    api.pushboolean(L, 1);
    api.createtable(L, 0, 6);
    rw::table::set_string(L, "table", refresh.table);
    if (first == last)
        rw::table::set_int(L, "entry", first);
    rw::table::set_int(L, "first", first);
    rw::table::set_int(L, "last", last);
    rw::table::set_string(L, "action", "refresh");
    rw::table::set_int(L, "entries", static_cast<std::int64_t>(entries));
    return 2;
}

template <Refresh const& refresh>
int RefreshOne(lua_State* L)
{
    if (!Ready())
        return rw::table::fail(L, g_unavailable);
    uint32 id = 0;
    std::string reason;
    if (!rw::table::read_entry(L, 1, id, reason))
        return rw::table::fail(L, reason);
    return RunRefresh(L, refresh, id, id);
}

template <Refresh const& refresh>
int RefreshRange(lua_State* L)
{
    if (!Ready())
        return rw::table::fail(L, g_unavailable);
    uint32 first = 0;
    uint32 last = 0;
    std::string reason;
    if (!rw::table::read_entry(L, 1, first, reason) || !rw::table::read_entry(L, 2, last, reason))
        return rw::table::fail(L, reason);
    if (first > last)
        return rw::table::fail(L, "range first is greater than last");
    if (last - first + 1 > 512)
        return rw::table::fail(L, "range too large: maximum is 512 entries");
    return RunRefresh(L, refresh, first, last);
}

void Register(lua_State* L, char const* table, lua_CFunction upsert, lua_CFunction range)
{
    if (!Ready())
    {
        rw_native::Log(g_unavailable);
        return;
    }
    rw::table::add_table(L, table, upsert, range);
}
}

extern "C" __declspec(dllexport) void rw_register_spell_dbc(lua_State* L)
{
    Register(L, "spell_dbc", Upsert, UpsertRange);
}

extern "C" __declspec(dllexport) void rw_register_spell_proc(lua_State* L)
{
    Register(L, "spell_proc", RefreshOne<kProcRefresh>, RefreshRange<kProcRefresh>);
}

extern "C" __declspec(dllexport) void rw_register_spell_linked_spell(lua_State* L)
{
    Register(L, "spell_linked_spell", RefreshOne<kLinkedRefresh>, RefreshRange<kLinkedRefresh>);
}
