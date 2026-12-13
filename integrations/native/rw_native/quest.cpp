//! Live `quest_template` apply: one quest (or a range) re-read from the world DB and updated in
//! place while the server runs.
//!
//! `.reload quest_template` is not safe with playerbots: `ObjectMgr::LoadQuests` deletes every
//! `Quest` and creates new ones, while mod-playerbots' `QuestTravelDestination::questTemplate` and
//! `NewRpgInfo` keep `Quest const*` for the life of the process. Here a loaded quest keeps its
//! address for ever; only its contents change.
//!
//! Three steps:
//!
//! 1. Load into a scratch manager. The core's own loaders (`LoadQuests`, the four starter/ender
//!    loaders, `LoadQuestAreaTriggers`) run on a byte copy of the live `ObjectMgr` whose nine quest
//!    containers are fresh and empty. The loaders read items, creatures and objects through the
//!    copied stores (reads only) and write nothing but those nine containers, so every rule and
//!    correction is the core's and the live quests are never hidden or half loaded. The starter
//!    loaders also refill two `PoolMgr` maps; those are swapped out around the calls.
//! 2. Check and plan. Everything that can be refused is refused here, before the first live write.
//! 3. Commit. The new contents are swapped into the existing `Quest`; the old contents (strings,
//!    lists, query packet) are kept allocated, so a reference taken earlier stays readable.
//!    The lists other quests derive from this one's links are rewritten (quest_links.h), then the
//!    givers and enders, the exclusive group and the area triggers.
//!
//! Thread: the deferred world-update slot CONTRACT.md names, nothing else. Map threads are idle
//! there and no module reads quests from a thread of its own (checked 2026-12-13).

#include "quest_links.h"
#include "table_support.h"

#include "DisableMgr.h"
#include "GameEventMgr.h"
#include "ObjectMgr.h"
#include "PoolMgr.h"
#include "QuestDef.h"

#include <cstddef>
#include <cstring>
#include <list>
#include <malloc.h>
#include <memory>
#include <new>
#include <string>
#include <utility>
#include <vector>

namespace
{
using rw::quest::Ids;
using rw::quest::RelationEdits;

constexpr uint32 kMaxQuestId = 999999; // the fast lookup is an array with one slot per id
constexpr uint32 kMaxRange = 512;
constexpr uint32 kRewardColumns = 10; // QuestXPEntry::Exp, QuestFactionRewEntry, money rewards

// ---------------------------------------------------------------------------------------------
// Private members, by pointer to member (see spell.cpp).
template <typename Tag, typename Tag::type Member>
struct Steal
{
    friend typename Tag::type Get(Tag)
    {
        return Member;
    }
};

#define RW_STEAL(TagName, Owner, Type, Member)                                                    \
    struct TagName                                                                                \
    {                                                                                             \
        using type = Type Owner::*;                                                               \
        friend type Get(TagName);                                                                 \
    };                                                                                            \
    template struct Steal<TagName, &Owner::Member>

using QuestMap = ObjectMgr::QuestMap;
using FastQuests = std::vector<Quest*>;
using TriggerMap = std::unordered_map<uint32, uint32>;
using EventQuests = std::vector<std::list<std::pair<uint32, uint32>>>;

RW_STEAL(QuestsTag, ObjectMgr, QuestMap, _questTemplates);
RW_STEAL(FastTag, ObjectMgr, FastQuests, _questTemplatesFast);
RW_STEAL(TriggersTag, ObjectMgr, TriggerMap, _questAreaTriggerStore);
RW_STEAL(EventCreatureTag, GameEventMgr, EventQuests, _gameEventCreatureQuests);
RW_STEAL(EventObjectTag, GameEventMgr, EventQuests, _gameEventGameObjectQuests);
RW_STEAL(NextChainTag, Quest, uint32, RewardNextQuest);
RW_STEAL(QuestIdTag, Quest, uint32, Id);
RW_STEAL(SpecialFlagsTag, Quest, uint32, SpecialFlags);
#undef RW_STEAL

QuestMap& Quests(ObjectMgr* manager) { return manager->*Get(QuestsTag{}); }
FastQuests& Fast(ObjectMgr* manager) { return manager->*Get(FastTag{}); }
TriggerMap& Triggers(ObjectMgr* manager) { return manager->*Get(TriggersTag{}); }

// ---------------------------------------------------------------------------------------------
// Core entry points, from the verified PDB.
using LoadFn = void (ObjectMgr::*)();
using InitQueryFn = void (Quest::*)();
using DisabledFn = bool (*)(DisableType type, uint32 entry, Unit const* unit, uint8 flags);

constexpr char kScriptMap[] =
    "@@3V?$map@IV?$multimap@IUScriptInfo@@U?$less@I@std@@V?$allocator@U?$pair@$$CBIUScriptInfo@@@"
    "std@@@3@@std@@U?$less@I@2@V?$allocator@U?$pair@$$CBIV?$multimap@IUScriptInfo@@U?$less@I@std@"
    "@V?$allocator@U?$pair@$$CBIUScriptInfo@@@std@@@3@@std@@@std@@@2@@std@@A";

struct Core
{
    ObjectMgr* (*objects)() = nullptr;
    PoolMgr* (*pools)() = nullptr;
    GameEventMgr* (*events)() = nullptr;
    LoadFn quests = nullptr;
    LoadFn creatureStarters = nullptr;
    LoadFn creatureEnders = nullptr;
    LoadFn objectStarters = nullptr;
    LoadFn objectEnders = nullptr;
    LoadFn areaTriggers = nullptr;
    InitQueryFn initQuery = nullptr;
    DisabledFn disabled = nullptr;
    ScriptMapMap* scripts[3] = {};
} g_core;

LoadFn ResolveLoad(char const* name)
{
    return rw_native::MemberFunction<LoadFn>(rw_native::Symbol(name));
}

bool Resolve(std::string& missing)
{
    auto need = [&missing](auto& slot, auto value, char const* name)
    {
        slot = value;
        if (!slot && missing.empty())
            missing = name;
    };
    auto call = [](char const* name) { return rw_native::Symbol(name); };

    need(g_core.objects, reinterpret_cast<ObjectMgr* (*)()>(call("?instance@ObjectMgr@@SAPEAV1@XZ")),
         "ObjectMgr::instance");
    need(g_core.pools, reinterpret_cast<PoolMgr* (*)()>(call("?instance@PoolMgr@@SAPEAV1@XZ")),
         "PoolMgr::instance");
    need(g_core.events, reinterpret_cast<GameEventMgr* (*)()>(call("?instance@GameEventMgr@@SAPEAV1@XZ")),
         "GameEventMgr::instance");
    need(g_core.quests, ResolveLoad("?LoadQuests@ObjectMgr@@QEAAXXZ"), "LoadQuests");
    need(g_core.creatureStarters, ResolveLoad("?LoadCreatureQuestStarters@ObjectMgr@@QEAAXXZ"),
         "LoadCreatureQuestStarters");
    need(g_core.creatureEnders, ResolveLoad("?LoadCreatureQuestEnders@ObjectMgr@@QEAAXXZ"),
         "LoadCreatureQuestEnders");
    need(g_core.objectStarters, ResolveLoad("?LoadGameobjectQuestStarters@ObjectMgr@@QEAAXXZ"),
         "LoadGameobjectQuestStarters");
    need(g_core.objectEnders, ResolveLoad("?LoadGameobjectQuestEnders@ObjectMgr@@QEAAXXZ"),
         "LoadGameobjectQuestEnders");
    need(g_core.areaTriggers, ResolveLoad("?LoadQuestAreaTriggers@ObjectMgr@@QEAAXXZ"),
         "LoadQuestAreaTriggers");
    need(g_core.initQuery,
         rw_native::MemberFunction<InitQueryFn>(call("?InitializeQueryData@Quest@@QEAAXXZ")),
         "Quest::InitializeQueryData");
    need(g_core.disabled,
         reinterpret_cast<DisabledFn>(
             call("?IsDisabledFor@DisableMgr@@SA_NW4DisableType@@IPEBVUnit@@E@Z")),
         "DisableMgr::IsDisabledFor");
    char const* scripts[] = { "?sSpellScripts", "?sEventScripts", "?sWaypointScripts" };
    for (int i = 0; i < 3; ++i)
        need(g_core.scripts[i],
             static_cast<ScriptMapMap*>(call((std::string(scripts[i]) + kScriptMap).c_str())),
             scripts[i]);
    return missing.empty();
}

// ---------------------------------------------------------------------------------------------
// Layout gate.
std::int64_t Offset(void const* owner, void const* member)
{
    return static_cast<char const*>(member) - static_cast<char const*>(owner);
}

bool CheckLayout(std::string& reason)
{
    auto size = [&reason](char const* type, std::size_t compiled)
    {
        std::int64_t binary = rw_native::TypeSize(type);
        if (binary == static_cast<std::int64_t>(compiled))
            return true;
        reason = std::string("sizeof(") + type + ") is " + std::to_string(binary) + ", not " +
                 std::to_string(compiled);
        return false;
    };
    auto offset = [&reason](char const* type, char const* member, std::int64_t compiled)
    {
        std::int64_t binary = rw_native::MemberOffset(type, member);
        if (binary == compiled)
            return true;
        reason = std::string(type) + "::" + member + " is at " + std::to_string(binary) + ", not " +
                 std::to_string(compiled);
        return false;
    };

    ObjectMgr* m = g_core.objects();
    PoolMgr* p = g_core.pools();
    GameEventMgr* e = g_core.events();
    // Addresses only; nothing is read through this pointer.
    Quest const* q = reinterpret_cast<Quest const*>(m);
    ScriptInfo const* s = reinterpret_cast<ScriptInfo const*>(m);
    return size("ObjectMgr", sizeof(ObjectMgr)) && size("Quest", sizeof(Quest)) &&
           size("PoolMgr", sizeof(PoolMgr)) && size("GameEventMgr", sizeof(GameEventMgr)) &&
           size("ScriptInfo", sizeof(ScriptInfo)) && size("WorldPacket", sizeof(WorldPacket)) &&
           size("CreatureTemplate", sizeof(CreatureTemplate)) &&
           offset("ObjectMgr", "_questTemplates", Offset(m, &Quests(m))) &&
           offset("ObjectMgr", "_questTemplatesFast", Offset(m, &Fast(m))) &&
           offset("ObjectMgr", "_questAreaTriggerStore", Offset(m, &Triggers(m))) &&
           offset("ObjectMgr", "mExclusiveQuestGroups", Offset(m, &m->mExclusiveQuestGroups)) &&
           offset("ObjectMgr", "_breadcrumbsForQuest", Offset(m, &m->_breadcrumbsForQuest)) &&
           offset("ObjectMgr", "_creatureQuestRelations", Offset(m, m->GetCreatureQuestRelationMap())) &&
           offset("ObjectMgr", "_creatureQuestInvolvedRelations",
                  Offset(m, m->GetCreatureQuestInvolvedRelationMap())) &&
           offset("ObjectMgr", "_goQuestRelations", Offset(m, m->GetGOQuestRelationMap())) &&
           offset("ObjectMgr", "_goQuestInvolvedRelations", Offset(m, m->GetGOQuestInvolvedRelationMap())) &&
           offset("ObjectMgr", "_creatureTemplateStore", Offset(m, m->GetCreatureTemplates())) &&
           offset("Quest", "queryData", Offset(q, &q->queryData)) &&
           offset("Quest", "prevQuests", Offset(q, &q->prevQuests)) &&
           offset("Quest", "prevChainQuests", Offset(q, &q->prevChainQuests)) &&
           offset("Quest", "Id", Offset(q, &(q->*Get(QuestIdTag{})))) &&
           offset("Quest", "RewardNextQuest", Offset(q, &(q->*Get(NextChainTag{})))) &&
           offset("Quest", "SpecialFlags", Offset(q, &(q->*Get(SpecialFlagsTag{})))) &&
           offset("PoolMgr", "mQuestCreatureRelation", Offset(p, &p->mQuestCreatureRelation)) &&
           offset("PoolMgr", "mQuestGORelation", Offset(p, &p->mQuestGORelation)) &&
           offset("GameEventMgr", "_gameEventCreatureQuests", Offset(e, &(e->*Get(EventCreatureTag{})))) &&
           offset("GameEventMgr", "_gameEventGameObjectQuests", Offset(e, &(e->*Get(EventObjectTag{})))) &&
           offset("GameEventMgr", "_activeEvents", Offset(e, &e->GetActiveEventList())) &&
           offset("ScriptInfo", "command", Offset(s, &s->command));
}

std::string g_unavailable;

bool Ready()
{
    static bool ready = []
    {
        std::string detail;
        if (!Resolve(detail))
            g_unavailable = "quest_template is unavailable: missing symbol " + detail;
        else if (!CheckLayout(detail))
            g_unavailable = "quest_template is unavailable: layout differs from the PDB (" + detail + ")";
        return g_unavailable.empty();
    }();
    return ready;
}

// ---------------------------------------------------------------------------------------------
// Step 1: the scratch manager.
class Scratch
{
public:
    explicit Scratch(ObjectMgr* live)
    {
        // The loaders only read the copied stores. Nothing of the copy but the nine containers
        // below is ever constructed, written or destroyed, so the live stores keep sole ownership.
        _memory = _aligned_malloc(sizeof(ObjectMgr), 64);
        if (!_memory)
            throw std::bad_alloc();
        std::memcpy(_memory, static_cast<void const*>(live), sizeof(ObjectMgr));
        _manager = static_cast<ObjectMgr*>(_memory);

        Fresh(Quests(_manager));
        Fresh(Fast(_manager));
        Fresh(Triggers(_manager));
        Fresh(_manager->mExclusiveQuestGroups);
        Fresh(_manager->_breadcrumbsForQuest);
        Fresh(*_manager->GetCreatureQuestRelationMap());
        Fresh(*_manager->GetCreatureQuestInvolvedRelationMap());
        Fresh(*_manager->GetGOQuestRelationMap());
        Fresh(*_manager->GetGOQuestInvolvedRelationMap());
    }

    ~Scratch()
    {
        for (auto const& [id, quest] : Quests(_manager))
            delete quest;
        std::destroy_at(&Quests(_manager));
        std::destroy_at(&Fast(_manager));
        std::destroy_at(&Triggers(_manager));
        std::destroy_at(&_manager->mExclusiveQuestGroups);
        std::destroy_at(&_manager->_breadcrumbsForQuest);
        std::destroy_at(_manager->GetCreatureQuestRelationMap());
        std::destroy_at(_manager->GetCreatureQuestInvolvedRelationMap());
        std::destroy_at(_manager->GetGOQuestRelationMap());
        std::destroy_at(_manager->GetGOQuestInvolvedRelationMap());
        _aligned_free(_memory);
    }

    Scratch(Scratch const&) = delete;
    Scratch& operator=(Scratch const&) = delete;

    void Load()
    {
        (_manager->*g_core.quests)();

        struct PoolGuard
        {
            PoolMgr* pools;
            PooledQuestRelation& creature;
            PooledQuestRelation& object;
            PoolGuard(PoolMgr* manager, PooledQuestRelation& c, PooledQuestRelation& o)
                : pools(manager), creature(c), object(o)
            {
                Swap();
            }
            ~PoolGuard() { Swap(); }
            void Swap()
            {
                pools->mQuestCreatureRelation.swap(creature);
                pools->mQuestGORelation.swap(object);
            }
        } guard(g_core.pools(), creaturePools, objectPools);

        (_manager->*g_core.objectStarters)();
        (_manager->*g_core.objectEnders)();
        (_manager->*g_core.creatureStarters)();
        (_manager->*g_core.creatureEnders)();
        // Marks the quests its rows name as exploration quests, as at startup.
        (_manager->*g_core.areaTriggers)();
    }

    ObjectMgr* Manager() { return _manager; }

    PooledQuestRelation creaturePools;
    PooledQuestRelation objectPools;

private:
    template <typename T>
    static void Fresh(T& member)
    {
        ::new (static_cast<void*>(std::addressof(member))) T();
    }

    void* _memory = nullptr;
    ObjectMgr* _manager = nullptr;
};

// ---------------------------------------------------------------------------------------------
// Step 2: checks and plan.
rw::quest::Row LinkRow(uint32 id, Quest const& quest)
{
    rw::quest::Row row;
    row.prev = quest.GetPrevQuestId();
    row.next = quest.GetNextQuestId();
    row.nextChain = quest.GetNextQuestInChain();
    row.exclusive = quest.GetExclusiveGroup();
    row.breadcrumb = quest.GetBreadcrumbForQuestId();
    row.disabled = g_core.disabled(DISABLE_TYPE_QUEST, id, nullptr, 0);
    return row;
}

bool SameBytes(WorldPacket const& left, WorldPacket const& right)
{
    return left.size() == right.size() &&
           (left.empty() || !std::memcmp(left.contents(), right.contents(), left.size()));
}

/// True when the core's post-load checks changed something the client is told: LoadQuests builds
/// the query packet from the raw row before it runs them, so a rebuilt packet differs.
bool Corrected(Quest const& quest)
{
    Quest copy(quest);
    (copy.*g_core.initQuery)();
    return !SameBytes(copy.queryData, quest.queryData);
}

/// Values the core uses as array indexes without a check of its own.
std::string BadIndex(Quest const& quest)
{
    if (quest.GetQuestMethod() > 2)
        return "QuestType is " + std::to_string(quest.GetQuestMethod()) + ", not 0-2";
    if (quest.GetXPId() >= kRewardColumns)
        return "RewardXPDifficulty is " + std::to_string(quest.GetXPId()) + ", above 9";
    for (int i = 0; i < QUEST_REPUTATIONS_COUNT; ++i)
        if (quest.RewardFactionValueId[i] <= -int32(kRewardColumns) ||
            quest.RewardFactionValueId[i] >= int32(kRewardColumns))
            return "RewardFactionValue" + std::to_string(i + 1) + " is outside -9 to 9";
    return {};
}

/// A map script that completes this quest by exploration makes it one (ObjectMgr::LoadScripts).
bool ExploredByScript(uint32 id)
{
    for (ScriptMapMap const* scripts : g_core.scripts)
        for (auto const& [scriptId, steps] : *scripts)
            for (auto const& [delay, step] : steps)
                if (step.command == SCRIPT_COMMAND_QUEST_EXPLORED && step.QuestExplored.QuestID == id)
                    return true;
    return false;
}

/// The givers that running game events add on top of the table.
std::vector<uint32> EventGivers(EventQuests const& quests, uint32 id)
{
    std::vector<uint32> givers;
    for (uint16 event : g_core.events()->GetActiveEventList())
        if (event < quests.size())
            for (auto const& [owner, quest] : quests[event])
                if (quest == id)
                    givers.push_back(owner);
    return givers;
}

struct QuestPlan
{
    uint32 id = 0;
    bool insert = false;
    bool explored = false;
    uint32 nextChain = 0;
    int32 exclusive = 0;
    RelationEdits creatureStarters;
    RelationEdits creatureEnders;
    RelationEdits objectStarters;
    RelationEdits objectEnders;
    std::vector<uint32> triggers;
    std::string warnings;
};

void Warn(QuestPlan& plan, std::string const& text)
{
    plan.warnings += (plan.warnings.empty() ? "" : "; ") + text;
}

void PlanStarters(QuestPlan& plan, RelationEdits& edits, QuestRelations const& live,
                  QuestRelations const& loaded, PooledQuestRelation const& livePool,
                  PooledQuestRelation const& loadedPool, EventQuests const& events, char const* what)
{
    auto poolBefore = livePool.equal_range(plan.id);
    auto poolNow = loadedPool.equal_range(plan.id);
    if (poolBefore.first != poolBefore.second || poolNow.first != poolNow.second)
    {
        // The pool rotation decides who offers it now and keeps its own copy of the rows.
        Warn(plan, std::string("pooled quest: its ") + what + " givers were left alone");
        return;
    }
    std::vector<uint32> wanted = rw::quest::OwnersOf(loaded, plan.id);
    for (uint32 giver : EventGivers(events, plan.id))
        wanted.push_back(giver);
    edits = rw::quest::PlanRelations(rw::quest::OwnersOf(live, plan.id), wanted);
}

void WarnNotQuestGivers(QuestPlan& plan, ObjectMgr* live, RelationEdits const& edits)
{
    for (uint32 entry : edits.add)
    {
        auto itr = live->GetCreatureTemplates()->find(entry);
        if (itr == live->GetCreatureTemplates()->end())
            Warn(plan, "creature " + std::to_string(entry) + " does not exist");
        else if (!(itr->second.npcflag & UNIT_NPC_FLAG_QUESTGIVER))
            Warn(plan, "creature " + std::to_string(entry) + " has no quest giver flag");
    }
}

struct Plan
{
    std::vector<QuestPlan> quests;
    Ids affected;
    rw::quest::Derived derived;
};

/// Builds the whole plan, or returns why the call is refused. Writes nothing live.
std::string MakePlan(ObjectMgr* live, Scratch& scratch, Ids const& ids, Plan& plan)
{
    QuestMap& liveQuests = Quests(live);
    QuestMap& loadedQuests = Quests(scratch.Manager());

    for (uint32 id : ids)
    {
        std::string name = "quest " + std::to_string(id);
        auto loaded = loadedQuests.find(id);
        if (loaded == loadedQuests.end())
            return "no quest_template row for " + std::to_string(id);
        Quest const& fresh = *loaded->second;

        QuestPlan quest;
        quest.id = id;
        auto current = liveQuests.find(id);
        quest.insert = current == liveQuests.end();

        std::string bad = BadIndex(fresh);
        if (!bad.empty())
            return name + " refused: " + bad;
        // A stock quest the server already corrects at startup stays editable.
        if (Corrected(fresh) && (quest.insert || !Corrected(*current->second)))
            return name + " refused: the server would blank part of it (an item, creature, object, "
                          "spell, faction, title or next quest it names does not exist, or its flags "
                          "conflict); run/Errors.log names the field";

        quest.explored = ExploredByScript(id);
        quest.nextChain = fresh.GetNextQuestInChain();
        plan.quests.push_back(std::move(quest));
    }

    rw::quest::Rows before;
    before.reserve(liveQuests.size());
    for (auto const& [id, quest] : liveQuests)
        before.emplace(id, LinkRow(id, *quest));
    rw::quest::Rows after = before;
    for (uint32 id : ids)
        after[id] = LinkRow(id, *loadedQuests.at(id));

    GameEventMgr* events = g_core.events();
    PoolMgr* pools = g_core.pools();
    ObjectMgr* loaded = scratch.Manager();
    for (QuestPlan& quest : plan.quests)
    {
        rw::quest::Row& row = after.at(quest.id);
        auto missing = [&](char const* column, uint32 other)
        {
            if (other && !after.contains(other))
                Warn(quest, std::string(column) + " " + std::to_string(other) + " is not loaded");
        };
        missing("PrevQuestID", rw::quest::Magnitude(row.prev));
        missing("NextQuestID", row.next);
        missing("BreadcrumbForQuestId", row.breadcrumb);
        missing("RewardNextQuest", row.nextChain);
        if (!after.contains(row.nextChain))
            row.nextChain = quest.nextChain = 0; // as LoadQuests does for a quest it has not loaded
        quest.exclusive = row.disabled ? 0 : row.exclusive;
        if (row.disabled)
            Warn(quest, "the quest is switched off in `disables`");

        PlanStarters(quest, quest.creatureStarters, *live->GetCreatureQuestRelationMap(),
                     *loaded->GetCreatureQuestRelationMap(), pools->mQuestCreatureRelation,
                     scratch.creaturePools, events->*Get(EventCreatureTag{}), "creature");
        PlanStarters(quest, quest.objectStarters, *live->GetGOQuestRelationMap(),
                     *loaded->GetGOQuestRelationMap(), pools->mQuestGORelation, scratch.objectPools,
                     events->*Get(EventObjectTag{}), "object");
        quest.creatureEnders = rw::quest::PlanRelations(
            rw::quest::OwnersOf(*live->GetCreatureQuestInvolvedRelationMap(), quest.id),
            rw::quest::OwnersOf(*loaded->GetCreatureQuestInvolvedRelationMap(), quest.id));
        quest.objectEnders = rw::quest::PlanRelations(
            rw::quest::OwnersOf(*live->GetGOQuestInvolvedRelationMap(), quest.id),
            rw::quest::OwnersOf(*loaded->GetGOQuestInvolvedRelationMap(), quest.id));
        WarnNotQuestGivers(quest, live, quest.creatureStarters);
        WarnNotQuestGivers(quest, live, quest.creatureEnders);
        quest.triggers = rw::quest::OwnersOf(Triggers(loaded), quest.id);
    }

    plan.affected = rw::quest::Affected(before, after, ids);
    plan.derived = rw::quest::Derive(after);
    return {};
}

// ---------------------------------------------------------------------------------------------
// Step 3: commit.

/// Replaced contents, never freed: a few kilobytes per applied quest, so that a string, list or
/// packet reference someone took before the change still points at valid memory.
struct Retired
{
    std::vector<Quest*> quests;
    std::list<std::vector<int32>> previous;
    std::list<std::vector<uint32>> chains;
    std::list<FastQuests> fast;
};

Retired& Graveyard()
{
    static Retired* retired = new Retired();
    return *retired;
}

template <typename T>
void ReplaceList(std::vector<T>& live, std::vector<T> const& wanted, std::list<std::vector<T>>& retired)
{
    if (rw::quest::SameEntries(live, wanted))
        return;
    retired.push_back(wanted);
    live.swap(retired.back());
}

void Publish(ObjectMgr* live, Quest* quest, uint32 id)
{
    FastQuests& fast = Fast(live);
    if (id >= fast.size())
    {
        FastQuests grown;
        grown.reserve(id + 1);
        grown = fast;
        grown.resize(id + 1, nullptr);
        fast.swap(grown);
        Graveyard().fast.push_back(std::move(grown));
    }
    Quests(live)[id] = quest;
    fast[id] = quest;
}

void Commit(ObjectMgr* live, Scratch& scratch, Plan const& plan)
{
    QuestMap& liveQuests = Quests(live);
    QuestMap& loadedQuests = Quests(scratch.Manager());

    for (QuestPlan const& quest : plan.quests)
    {
        auto loaded = loadedQuests.find(quest.id);
        Quest* fresh = loaded->second;
        loadedQuests.erase(loaded); // from here on the scratch no longer deletes it

        fresh->*Get(NextChainTag{}) = quest.nextChain;
        if (quest.explored)
            fresh->SetSpecialFlag(QUEST_SPECIAL_FLAGS_EXPLORATION_OR_EVENT);
        // The scratch lists follow every DB row, including changes nobody applied yet.
        auto lists = plan.derived.find(quest.id);
        fresh->prevQuests = lists == plan.derived.end() ? std::vector<int32>{} : lists->second.prevQuests;
        fresh->prevChainQuests =
            lists == plan.derived.end() ? std::vector<uint32>{} : lists->second.prevChainQuests;

        if (quest.insert)
        {
            Publish(live, fresh, quest.id);
        }
        else
        {
            Quest* kept = liveQuests.at(quest.id);
            fresh->SetEventIdForQuest(kept->GetEventIdForQuest()); // set by GameEventMgr, not a column
            std::swap(*kept, *fresh);
            Graveyard().quests.push_back(fresh); // now the old contents
        }
    }

    static rw::quest::Lists const none;
    for (uint32 id : plan.affected)
    {
        auto itr = plan.derived.find(id);
        rw::quest::Lists const& lists = itr == plan.derived.end() ? none : itr->second;
        Quest* quest = liveQuests.at(id);
        ReplaceList(quest->prevQuests, lists.prevQuests, Graveyard().previous);
        ReplaceList(quest->prevChainQuests, lists.prevChainQuests, Graveyard().chains);
        auto crumbs = live->_breadcrumbsForQuest.find(id);
        if (crumbs != live->_breadcrumbsForQuest.end())
            ReplaceList(crumbs->second, lists.breadcrumbs, Graveyard().chains);
        else if (!lists.breadcrumbs.empty())
            live->_breadcrumbsForQuest.emplace(id, lists.breadcrumbs);
    }

    TriggerMap& triggers = Triggers(live);
    for (QuestPlan const& quest : plan.quests)
    {
        rw::quest::SetExclusiveGroup(live->mExclusiveQuestGroups, quest.id, quest.exclusive);
        rw::quest::ApplyRelations(*live->GetCreatureQuestRelationMap(), quest.id, quest.creatureStarters);
        rw::quest::ApplyRelations(*live->GetCreatureQuestInvolvedRelationMap(), quest.id,
                                  quest.creatureEnders);
        rw::quest::ApplyRelations(*live->GetGOQuestRelationMap(), quest.id, quest.objectStarters);
        rw::quest::ApplyRelations(*live->GetGOQuestInvolvedRelationMap(), quest.id, quest.objectEnders);
        std::erase_if(triggers, [&quest](auto const& entry) { return entry.second == quest.id; });
        for (uint32 trigger : quest.triggers)
            triggers[trigger] = quest.id;
    }
}

// ---------------------------------------------------------------------------------------------
// Lua.
template <typename T>
std::string Join(std::vector<T> const& values)
{
    std::string text;
    for (T value : values)
        text += (text.empty() ? "" : ",") + std::to_string(value);
    return text;
}

std::string EditsText(QuestPlan const& quest)
{
    std::string text;
    auto add = [&text](char const* what, RelationEdits const& edits)
    {
        if (!edits.remove.empty())
            text += std::string(text.empty() ? "" : "; ") + what + " removed " + Join(edits.remove);
        if (!edits.add.empty())
            text += std::string(text.empty() ? "" : "; ") + what + " added " + Join(edits.add);
    };
    add("creature giver", quest.creatureStarters);
    add("creature ender", quest.creatureEnders);
    add("object giver", quest.objectStarters);
    add("object ender", quest.objectEnders);
    return text;
}

void PushResult(lua_State* L, Plan const& plan, uint32 first, uint32 last, bool dryRun)
{
    rw::table::Lua& api = rw::table::lua();
    api.pushboolean(L, 1);
    api.createtable(L, 0, 10);
    rw::table::set_string(L, "table", "quest_template");
    if (first == last)
        rw::table::set_int(L, "entry", first);
    rw::table::set_int(L, "first", first);
    rw::table::set_int(L, "last", last);
    rw::table::set_int(L, "count", static_cast<std::int64_t>(plan.quests.size()));
    std::string applied;
    std::string warnings;
    std::string relations;
    for (QuestPlan const& quest : plan.quests)
    {
        std::string id = std::to_string(quest.id);
        applied += (applied.empty() ? "" : ",") + id;
        if (!quest.warnings.empty())
            warnings += (warnings.empty() ? "" : " | ") + id + ": " + quest.warnings;
        std::string edits = EditsText(quest);
        if (!edits.empty())
            relations += (relations.empty() ? "" : " | ") + id + ": " + edits;
    }
    rw::table::set_string(L, "action",
                          dryRun ? "check"
                          : plan.quests.size() == 1 && plan.quests.front().insert ? "insert" : "replace");
    rw::table::set_string(L, "quests", applied);
    rw::table::set_string(L, "warnings", warnings);
    rw::table::set_string(L, "relations", relations);
    rw::table::set_string(L, "relinked",
                          Join(std::vector<uint32>(plan.affected.begin(), plan.affected.end())));
}

int Run(lua_State* L, uint32 first, uint32 last, bool dryRun)
{
    std::string label = "quest_template " + std::to_string(first) +
                        (first == last ? "" : "-" + std::to_string(last));
    auto refuse = [&](std::string const& reason)
    {
        rw::table::log_line(label + " refused: " + reason);
        return rw::table::fail(L, reason);
    };
    if (last > kMaxQuestId)
        return refuse("quest ids above " + std::to_string(kMaxQuestId) + " are not supported");

    ULONGLONG started = GetTickCount64();
    Plan plan;
    try
    {
        ObjectMgr* live = g_core.objects();
        Scratch scratch(live);
        scratch.Load();
        // A failed or partial read must never count as "the rows are gone".
        if (Quests(scratch.Manager()).size() * 2 < Quests(live).size())
            return refuse("the quest tables could not be read completely");

        Ids ids;
        if (first == last)
            ids.insert(first);
        else
            for (QuestMap const* quests : { &Quests(live), &Quests(scratch.Manager()) })
                for (auto const& [id, quest] : *quests)
                    if (id >= first && id <= last)
                        ids.insert(id);
        if (ids.empty())
            return refuse("no quest_template row in " + std::to_string(first) + "-" + std::to_string(last));

        std::string reason = MakePlan(live, scratch, ids, plan);
        if (!reason.empty())
            return refuse(reason);
        if (!dryRun)
            Commit(live, scratch, plan);
    }
    catch (std::exception const& error)
    {
        return refuse(std::string("internal error: ") + error.what());
    }

    rw::table::log_line(label + (dryRun ? " check ok (" : " apply ok (") +
                        std::to_string(plan.quests.size()) + " quests, " +
                        std::to_string(GetTickCount64() - started) + " ms)");
    PushResult(L, plan, first, last, dryRun);
    return 2;
}

int RunOne(lua_State* L, bool dryRun)
{
    if (!Ready())
        return rw::table::fail(L, g_unavailable);
    uint32 entry = 0;
    std::string reason;
    if (!rw::table::read_entry(L, 1, entry, reason))
        return rw::table::fail(L, reason);
    return Run(L, entry, entry, dryRun);
}

int Upsert(lua_State* L)
{
    return RunOne(L, false);
}

/// Everything an apply does up to the first live write.
int DryRun(lua_State* L)
{
    return RunOne(L, true);
}

/// All quests with a row in the range, in one load. Unlike the other tables, gaps are normal here:
/// quest ids of one chain are rarely contiguous.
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
    if (last - first + 1 > kMaxRange)
        return rw::table::fail(L, "range too large: maximum is 512 entries");
    return Run(L, first, last, false);
}

/// What the server holds in memory for one quest. `packet` is the cached SMSG_QUEST_QUERY_RESPONSE
/// body, which the bridge sends to clients after an apply.
int Read(lua_State* L)
{
    if (!Ready())
        return rw::table::fail(L, g_unavailable);
    uint32 id = 0;
    std::string reason;
    if (!rw::table::read_entry(L, 1, id, reason))
        return rw::table::fail(L, reason);
    ObjectMgr* live = g_core.objects();
    auto itr = Quests(live).find(id);
    if (itr == Quests(live).end())
        return rw::table::fail(L, "quest " + std::to_string(id) + " is not loaded");
    Quest const& quest = *itr->second;

    rw::table::Lua& api = rw::table::lua();
    api.pushboolean(L, 1);
    api.createtable(L, 0, 24);
    rw::table::set_int(L, "entry", quest.GetQuestId());
    rw::table::set_int(L, "address", reinterpret_cast<std::intptr_t>(&quest) & 0xffffffffffff);
    rw::table::set_string(L, "title", quest.GetTitle());
    rw::table::set_int(L, "level", quest.GetQuestLevel());
    rw::table::set_int(L, "min_level", quest.GetMinLevel());
    rw::table::set_int(L, "suggested_players", quest.GetSuggestedPlayers());
    rw::table::set_int(L, "flags", quest.GetFlags());
    rw::table::set_int(L, "special_flags", quest.*Get(SpecialFlagsTag{}));
    rw::table::set_int(L, "classes", quest.GetRequiredClasses());
    rw::table::set_int(L, "races", quest.GetAllowableRaces());
    rw::table::set_int(L, "prev", quest.GetPrevQuestId());
    rw::table::set_int(L, "next", quest.GetNextQuestId());
    rw::table::set_int(L, "next_in_chain", quest.GetNextQuestInChain());
    rw::table::set_int(L, "exclusive_group", quest.GetExclusiveGroup());
    rw::table::set_int(L, "breadcrumb_for", quest.GetBreadcrumbForQuestId());
    rw::table::set_int(L, "event", quest.GetEventIdForQuest());
    rw::table::set_string(L, "prev_quests", Join(quest.prevQuests));
    rw::table::set_string(L, "prev_chain_quests", Join(quest.prevChainQuests));
    std::vector<uint32> const* crumbs = live->GetBreadcrumbsForQuest(id);
    rw::table::set_string(L, "breadcrumbs", crumbs ? Join(*crumbs) : "");
    std::vector<uint32> group;
    if (quest.GetExclusiveGroup())
    {
        auto range = live->mExclusiveQuestGroups.equal_range(quest.GetExclusiveGroup());
        for (auto member = range.first; member != range.second; ++member)
            group.push_back(member->second);
    }
    rw::table::set_string(L, "group_quests", Join(group));
    auto owners = [&](char const* key, QuestRelations const* relations)
    { rw::table::set_string(L, key, Join(rw::quest::OwnersOf(*relations, id))); };
    owners("creature_givers", live->GetCreatureQuestRelationMap());
    owners("creature_enders", live->GetCreatureQuestInvolvedRelationMap());
    owners("object_givers", live->GetGOQuestRelationMap());
    owners("object_enders", live->GetGOQuestInvolvedRelationMap());
    WorldPacket const& packet = quest.queryData;
    rw::table::set_string(L, "packet",
                          packet.empty() ? std::string()
                                         : std::string(reinterpret_cast<char const*>(packet.contents()),
                                                       packet.size()));
    return 2;
}

void Register(lua_State* L)
{
    if (!Ready())
    {
        rw_native::Log(g_unavailable);
        return;
    }
    rw::table::add_table(L, "quest_template", Upsert, UpsertRange, { { "check", DryRun }, { "read", Read } });
}
}

extern "C" __declspec(dllexport) void rw_register_quest_template(lua_State* L)
{
    Register(L);
}
