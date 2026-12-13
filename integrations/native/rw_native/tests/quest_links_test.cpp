// Checks quest_links.h against a plain re-statement of ObjectMgr::LoadQuests' derived-link passes.
// Build and run: see ../README.md, "Quest link test". Needs no AzerothCore source.
#include "../quest_links.h"

#include <cstdio>
#include <random>

using namespace rw::quest;

namespace
{
int g_failed = 0;

void Check(bool ok, char const* what, int line)
{
    if (!ok)
    {
        ++g_failed;
        std::printf("FAILED line %d: %s\n", line, what);
    }
}
#define CHECK(expression) Check((expression), #expression, __LINE__)

using Groups = std::multimap<std::int32_t, std::uint32_t>;

struct World
{
    Rows rows;
    Derived lists;
    Groups groups;
};

// The post-load loop of ObjectMgr::LoadQuests, line for line, in hash order as the core runs it.
World CoreLoad(Rows const& rows)
{
    World world{ rows, {}, {} };
    for (auto const& [id, q] : rows)
    {
        if (q.disabled)
            continue;
        if (q.nextChain && rows.find(q.nextChain) != rows.end())
            world.lists[q.nextChain].prevChainQuests.push_back(id);
        if (q.prev && rows.find(std::abs(q.prev)) != rows.end())
            world.lists[id].prevQuests.push_back(q.prev);
        if (q.next && rows.find(q.next) != rows.end())
            world.lists[q.next].prevQuests.push_back(static_cast<std::int32_t>(id));
        if (q.exclusive)
            world.groups.emplace(q.exclusive, id);
        if (q.breadcrumb && rows.find(q.breadcrumb) != rows.end())
            world.lists[q.breadcrumb].breadcrumbs.push_back(id);
    }
    return world;
}

// What quest.cpp does on an apply: derive, then write only the affected quests.
void Apply(World& world, Rows const& after, Ids const& changed)
{
    Ids affected = Affected(world.rows, after, changed);
    Derived derived = Derive(after);
    for (std::uint32_t id : affected)
        world.lists[id] = derived[id];
    for (std::uint32_t id : changed)
        SetExclusiveGroup(world.groups, id, after.at(id).disabled ? 0 : after.at(id).exclusive);
    world.rows = after;
}

bool SameWorld(World const& left, World const& right)
{
    for (auto const& [id, row] : right.rows)
    {
        auto l = left.lists.find(id);
        auto r = right.lists.find(id);
        Lists const a = l == left.lists.end() ? Lists{} : l->second;
        Lists const b = r == right.lists.end() ? Lists{} : r->second;
        if (!SameEntries(a.prevQuests, b.prevQuests) ||
            !SameEntries(a.prevChainQuests, b.prevChainQuests) ||
            !SameEntries(a.breadcrumbs, b.breadcrumbs))
            return false;
    }
    auto sorted = [](Groups const& groups)
    {
        std::vector<std::pair<std::int32_t, std::uint32_t>> all(groups.begin(), groups.end());
        std::sort(all.begin(), all.end());
        return all;
    };
    return sorted(left.groups) == sorted(right.groups);
}

void NamedCases()
{
    // 2 is reached from 1 (NextQuestID) and from its own PrevQuestID: two equal entries, and
    // taking one link away must leave the other.
    Rows rows{ { 1, {} }, { 2, {} }, { 3, {} } };
    rows[1].next = 2;
    rows[2].prev = 1;
    World world = CoreLoad(rows);
    CHECK(world.lists[2].prevQuests.size() == 2);

    Rows after = rows;
    after[1].next = 3;
    Apply(world, after, { 1 });
    CHECK((world.lists[2].prevQuests == std::vector<std::int32_t>{ 1 }));
    CHECK((world.lists[3].prevQuests == std::vector<std::int32_t>{ 1 }));

    // A negative PrevQuestID set live, then taken back.
    after[3].prev = -1;
    Apply(world, after, { 3 });
    CHECK((SameEntries<std::int32_t>(world.lists[3].prevQuests, { 1, -1 })));
    after[3].prev = 0;
    Apply(world, after, { 3 });
    CHECK((world.lists[3].prevQuests == std::vector<std::int32_t>{ 1 }));

    // A new quest that an existing one already names as its previous quest.
    after[2].prev = 9;
    Apply(world, after, { 2 });
    CHECK(world.lists[2].prevQuests.empty());
    after[9] = {};
    Apply(world, after, { 9 });
    CHECK((world.lists[2].prevQuests == std::vector<std::int32_t>{ 9 }));
}

void RelationCases()
{
    std::multimap<std::uint32_t, std::uint32_t> givers{ { 10, 1 }, { 10, 2 }, { 11, 1 }, { 11, 1 } };
    // Moved from 10 to 12; 11 stays, once from the table and once from a running event.
    auto edits = PlanRelations(OwnersOf(givers, 1), { 11, 11, 12 });
    CHECK((edits.remove == std::vector<std::uint32_t>{ 10 }));
    CHECK((edits.add == std::vector<std::uint32_t>{ 12 }));
    ApplyRelations(givers, 1, edits);
    CHECK((OwnersOf(givers, 1) == std::vector<std::uint32_t>{ 11, 11, 12 }));
    CHECK((OwnersOf(givers, 2) == std::vector<std::uint32_t>{ 10 }));

    auto none = PlanRelations(OwnersOf(givers, 1), { 12, 11, 11 });
    CHECK(none.remove.empty() && none.add.empty());
}

// Random worlds and random one- to three-quest changes, always equal to a full load.
void RandomCases()
{
    std::mt19937 random(4962);
    auto pick = [&](int low, int high) { return std::uniform_int_distribution<int>(low, high)(random); };
    // Ids 1-12, of which 10-12 are often not loaded, so links to absent quests are common.
    auto row = [&]
    {
        Row r;
        if (pick(0, 1))
            r.prev = pick(-12, 12);
        if (pick(0, 1))
            r.next = pick(0, 12);
        if (pick(0, 2) == 0)
            r.nextChain = pick(0, 12);
        if (pick(0, 2) == 0)
            r.exclusive = pick(-2, 2);
        if (pick(0, 2) == 0)
            r.breadcrumb = pick(0, 12);
        r.disabled = pick(0, 9) == 0;
        return r;
    };

    for (int round = 0; round < 3000; ++round)
    {
        Rows rows;
        for (int id = 1; id <= 12; ++id)
            if (id <= 9 || pick(0, 3) == 0)
                rows[id] = row();
        World world = CoreLoad(rows);
        for (int step = 0; step < 12; ++step)
        {
            Rows after = world.rows;
            Ids changed;
            for (int count = pick(1, 3); count > 0; --count)
            {
                std::uint32_t id = pick(1, 12);
                after[id] = row();
                changed.insert(id);
            }
            Apply(world, after, changed);
            if (!SameWorld(world, CoreLoad(after)))
            {
                Check(false, "an apply equals a full load", __LINE__);
                return;
            }
        }
    }
}
}

int main()
{
    NamedCases();
    RelationCases();
    RandomCases();
    std::puts(g_failed ? "quest links: FAILED" : "quest links: ok");
    return g_failed ? 1 : 0;
}
