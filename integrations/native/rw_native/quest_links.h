#pragma once
//! The quest lists the core derives from other quests' rows, as pure functions.
//!
//! `ObjectMgr::LoadQuests` fills four lists after it has read every row: `Quest::prevQuests`,
//! `Quest::prevChainQuests`, `ObjectMgr::_breadcrumbsForQuest` and `mExclusiveQuestGroups`. One
//! quest's row adds to the lists of the quests it names, so changing a row must also take its old
//! entries out. `Derive` computes all lists from the rows alone and `Affected` names every quest
//! whose lists a change can touch. No AzerothCore header here: tests/quest_links_test.cpp runs it.

#include <algorithm>
#include <cstdint>
#include <cstdlib>
#include <iterator>
#include <map>
#include <set>
#include <unordered_map>
#include <utility>
#include <vector>

namespace rw::quest
{
/// The link fields of one loaded quest.
struct Row
{
    std::int32_t prev = 0;        // PrevQuestID; negative: that quest must be active
    std::uint32_t next = 0;       // NextQuestID
    std::uint32_t nextChain = 0;  // RewardNextQuest
    std::int32_t exclusive = 0;   // ExclusiveGroup
    std::uint32_t breadcrumb = 0; // BreadcrumbForQuestId
    bool disabled = false;        // the core derives nothing from a disabled quest
};

using Rows = std::unordered_map<std::uint32_t, Row>;
using Ids = std::set<std::uint32_t>;

struct Lists
{
    std::vector<std::int32_t> prevQuests;
    std::vector<std::uint32_t> prevChainQuests;
    std::vector<std::uint32_t> breadcrumbs;
};

using Derived = std::unordered_map<std::uint32_t, Lists>;

/// |PrevQuestID| without the overflow of abs(INT32_MIN).
inline std::uint32_t Magnitude(std::int32_t value)
{
    std::int64_t wide = value;
    return static_cast<std::uint32_t>(wide < 0 ? -wide : wide);
}

/// What LoadQuests derives from these rows. A link to a quest that is not loaded derives nothing.
inline Derived Derive(Rows const& rows)
{
    std::vector<std::uint32_t> ids;
    ids.reserve(rows.size());
    for (auto const& [id, row] : rows)
        ids.push_back(id);
    std::sort(ids.begin(), ids.end());

    Derived derived;
    for (std::uint32_t id : ids)
    {
        Row const& row = rows.at(id);
        if (row.disabled)
            continue;
        if (row.nextChain && rows.contains(row.nextChain))
            derived[row.nextChain].prevChainQuests.push_back(id);
        if (row.prev && rows.contains(Magnitude(row.prev)))
            derived[id].prevQuests.push_back(row.prev);
        if (row.next && rows.contains(row.next))
            derived[row.next].prevQuests.push_back(static_cast<std::int32_t>(id));
        if (row.breadcrumb && rows.contains(row.breadcrumb))
            derived[row.breadcrumb].breadcrumbs.push_back(id);
    }
    return derived;
}

/// Every loaded quest whose lists can differ between the two row sets, when only `changed` differ.
inline Ids Affected(Rows const& before, Rows const& after, Ids const& changed)
{
    Ids affected;
    auto add = [&](std::uint32_t id)
    {
        if (id && after.contains(id))
            affected.insert(id);
    };

    bool inserted = false;
    for (std::uint32_t id : changed)
    {
        add(id);
        inserted |= !before.contains(id);
        for (Rows const* rows : { &before, &after })
        {
            auto itr = rows->find(id);
            if (itr == rows->end())
                continue;
            add(itr->second.next);
            add(itr->second.nextChain);
            add(itr->second.breadcrumb);
        }
    }

    // A quest that names a newly added one as its previous quest gains that entry itself.
    if (inserted)
        for (auto const& [id, row] : after)
            if (row.prev && changed.contains(Magnitude(row.prev)))
                affected.insert(id);
    return affected;
}

/// Same entries, any order: the core reads these lists as sets.
template <typename T>
bool SameEntries(std::vector<T> left, std::vector<T> right)
{
    std::sort(left.begin(), left.end());
    std::sort(right.begin(), right.end());
    return left == right;
}

/// The edits that turn the quest's current givers (or enders) into the wanted ones. Repeats count:
/// the core keeps one entry per source (the table, each running game event).
struct RelationEdits
{
    std::vector<std::uint32_t> remove;
    std::vector<std::uint32_t> add;
};

inline RelationEdits PlanRelations(std::vector<std::uint32_t> current, std::vector<std::uint32_t> wanted)
{
    std::sort(current.begin(), current.end());
    std::sort(wanted.begin(), wanted.end());
    RelationEdits edits;
    std::set_difference(current.begin(), current.end(), wanted.begin(), wanted.end(),
                        std::back_inserter(edits.remove));
    std::set_difference(wanted.begin(), wanted.end(), current.begin(), current.end(),
                        std::back_inserter(edits.add));
    return edits;
}

/// The owners (creature or object entries) that hold `quest` in an owner -> quest multimap.
template <typename Relations>
std::vector<std::uint32_t> OwnersOf(Relations const& relations, std::uint32_t quest)
{
    std::vector<std::uint32_t> owners;
    for (auto const& [owner, held] : relations)
        if (held == quest)
            owners.push_back(owner);
    return owners;
}

/// Applies the edits, touching no entry of another quest.
template <typename Relations>
void ApplyRelations(Relations& relations, std::uint32_t quest, RelationEdits const& edits)
{
    for (std::uint32_t owner : edits.remove)
    {
        auto range = relations.equal_range(owner);
        for (auto itr = range.first; itr != range.second; ++itr)
            if (itr->second == quest)
            {
                relations.erase(itr);
                break;
            }
    }
    for (std::uint32_t owner : edits.add)
        relations.emplace(owner, quest);
}

/// Makes `quest` a member of exactly `group` (0: of none) in the group -> quest multimap.
template <typename Groups>
void SetExclusiveGroup(Groups& groups, std::uint32_t quest, std::int32_t group)
{
    bool present = false;
    for (auto itr = groups.begin(); itr != groups.end();)
    {
        if (itr->second != quest)
            ++itr;
        else if (group && itr->first == group && !present)
        {
            present = true;
            ++itr;
        }
        else
            itr = groups.erase(itr);
    }
    if (group && !present)
        groups.emplace(group, quest);
}
}
