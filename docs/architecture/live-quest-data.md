# Live quest data

A quest fix in the world DB reaches the running BridgeLab worldserver without a restart. The
module is `rw_native` 8 (`integrations/native/rw_native/quest.cpp`); the exact surface is in its
[contract](../../integrations/native/rw_native/CONTRACT.md#table-quest_template).

## Use

1. Test the SQL read-only, then change the rows in `acore_world`.
2. In a server script under `run/lua_scripts`, from a deferred event:

```lua
CreateLuaEvent(function()
    local ok, info = rw_native_apply("quest_template", 4962)           -- or
    -- rw_native_apply_range("quest_template", 4962, 4963)             -- one pause for both
    PrintInfo(ok and info.warnings or info)
end, 1)
```

3. Read `run/Server.log`: the result line, or the refusal. `rw_native.quest_template.check(id)`
   makes every check and changes nothing; `.read(id)` returns what the server holds in memory.

Each call stops the world for about half a second (the core's own quest loaders run once), so put
related quests in one range.

## What it covers

- Every table the core builds a quest from: `quest_template`, `quest_template_addon`,
  `quest_details`, `quest_request_items`, `quest_offer_reward`, `quest_mail_sender`, and the
  `disables` rows already loaded.
- What the core derives from them, for the quest and for every quest linked to its old or new
  values: previous and next quests, exclusive groups, breadcrumbs, special flags.
- Who gives and ends it (`creature_` and `gameobject_queststarter` / `questender`) and its
  `areatrigger_involvedrelation` rows.
- A quest id the server has never seen, up to 999999.
- Clients: every player in world is sent the new quest text; a player who logs in later gets it
  then (`rw_native_live_quest` remembers the ids). Stock clients too.

A quest that names a missing item, creature, spell or similar is refused and the old quest stays.

## What still needs a restart

- Deleting a quest. Switch it off by removing its givers instead.
- Quest rows outside the list above: map markers (`quest_poi`), translations, `conditions`,
  `game_event_*quest`, `pool_quest`, `disables`. A pooled daily's givers are left alone, with a
  warning; its other fields change.
- Playerbots' own lists (which quests a class can take, where to travel for one) are built at
  startup. The quests in them read the new values; a new quest or giver is not added to them.

A player already on the quest keeps the progress they have. If the objectives change under them,
they may have to abandon the quest and take it again.

## Why not `.reload quest_template`

The core's reload deletes every `Quest` and creates new ones. mod-playerbots keeps pointers to
them for the life of the process (`QuestTravelDestination::questTemplate`,
`NewRpgInfo`), so with bots online that is a crash waiting for the next bot that looks. Here a
loaded quest never moves:

1. **Load aside.** The core's own loaders run on a byte copy of `ObjectMgr` whose nine quest
   containers are empty. The rules and corrections are the core's; live quests stay untouched.
2. **Check and plan.** Everything that can be refused is refused before the first live write. The
   links between quests are worked out by `quest_links.h`, which knows nothing of the server and
   has its own test.
3. **Commit.** The new contents are swapped into the existing `Quest`. The old contents are kept,
   never freed (a few kilobytes per apply), so nothing that still points at them breaks.

It runs only in the deferred world-update slot, where map threads are idle. The loader compares
the layout of every type it touches with the server's PDB and leaves the table out if one differs.

After a server rebuild, build the module again against the new binary, as for the other tables.
