# rw_native live-template contract

Status: active, 2026-12-02. Landed by H01-02; the landing commit is recorded on issue #6. This
file is owned by H01-02; comment on that issue instead of editing it from another ticket.

This is the interface every H01 table ticket codes against. H01-01 builds the loader that exposes
it; H01-03 to H01-06 each own one table implementation in the DLL; H01-07 consumes the client
notice; H01-08 calls it from WM. The live behaviour of each table is accepted by its own ticket,
on the running BridgeLab server, with the owner present.

## The promise

A running worldserver loads a row of `item_template`, `gameobject_template`,
`creature_template_model`, `spell_dbc` or `spellitemenchantment_dbc` from the world DB and makes
it usable **without a rebuild and without a restart**. The server keeps running; the row behaves
like a row that was present at startup, within the limits each table section states.

Nothing is ever written to the DB. The call reads the row that is already there. Deleting,
retiring and client patch generation are out of scope.

## The module

```
rw_native.version()                 -> string
rw_native.abi()                     -> exe/PDB identity, at minimum the exe path, the PDB path,
                                       its GUID and age, and whether they matched
rw_native.tables()                  -> { "<table>", ... } the tables compiled into this DLL
rw_native.<table>.upsert(entry)     -> true, info | nil, reason
rw_native.<table>.upsert_range(first, last)
                                    -> true, info | nil, reason
```

`rw_native` exists only after the loader has verified the running exe's CodeView record against
the PDB it resolves symbols from (H01-01). A mismatched PDB means no module, not a partial one.

Eight table names, exactly (`spell_proc` and `spell_linked_spell` were added for H01-08: WM's spell publishing changes those rows for spells that are already loaded; `quest_template` came with DLL v8):

```
item_template
gameobject_template
creature_template_model
spell_dbc
spellitemenchantment_dbc
spell_proc
spell_linked_spell
quest_template
```

Both calls **never raise into the caller**. A bad argument, a missing row, a refused replace or a
loader check that fails returns `nil, "<reason>"`; it does not call `error`/`luaL_error`.

`info` is a table with at least:

| field | meaning |
|---|---|
| `table` | the table name above |
| `entry` | the id passed in |
| `action` | `"insert"` or `"replace"` |

Table-specific fields are listed per table below. `info` is for logs, WM audit rows and the
enchant roller; callers must not depend on fields a table section does not list.

`upsert_range(first, last)` is a convenience loop over the same per-entry call, ascending,
stopping at the first failure. Each entry is its own DB read, its own store mutation and its own
log line. It is **not** a transaction: entries before the failing one stay loaded. The maximum
range is 512 entries per call; a larger span is refused with `"range too large"` so one call
cannot hold the world thread. Batch work over more entries is the caller's loop.

## Thread and timing (hard rules)

- Call only from Lua running on the world update thread: an ALE script, ALE's world update, or
  `.reload ALE`.
- **Never call from inside a map update.** ALE's player, creature, item, spell and map hooks run
  during `sMapMgr->Update`. A handler that mutates these stores there can be observed by the
  update in progress.
- The one safe slot: defer out of the triggering event with `CreateLuaEvent(fn, 1)`. ALE's global
  event processor runs in `ALE::OnWorldUpdate`, which `World::Update` calls after
  `sMapMgr->Update` has returned. `ALE::OnWorldUpdate` also runs `.reload ALE`, before the
  processor, so a reload cannot interleave with an upsert.
- A `.reload ALE` erases pending timed events. An upsert deferred but not yet run is dropped by
  a reload; the caller must re-issue it. Nothing partial is left behind.
- Never call from a DB callback, an async query completion, WM's DB thread, or the DLL's own
  thread. WM goes through an ALE handler (H01-08).
- The DB read is synchronous (`WorldDatabase`). Do not use async world queries for this.
- One call completes inside the deferred world-update slot. The first implementations of
  `item_template`, `gameobject_template`, `creature_template_model` and
  `spellitemenchantment_dbc` re-read the whole table through the core's own startup loader once
  per call (see below); that costs one startup-shaped read (a few hundred milliseconds for
  `item_template`, less for the others), not a failed tick.

### Table-wide re-reads (first implementation)

The first implementation of `item_template`, `gameobject_template`, `creature_template_model`
and `spellitemenchantment_dbc` does not mutate one node by hand: after the caller has written the
row, it calls the core's own startup loader again. Every check, correction and post-load index
the core applies is therefore applied by the core, with no second copy of the rules in the DLL.
The cost is one startup-shaped table read per call; `upsert_range` pays for one re-read, not one
per entry. A later per-entry implementation may replace this without changing this surface.
`spell_dbc` cannot use this route (the startup loader deletes every live `SpellInfo`), so it is
insert-only per id.

## Telling clients

```
prefix   RWNATIVE
message  <table> <entry>            e.g.  item_template 810000
lane     addon whisper (SMSG_MESSAGECHAT, LANG_ADDON, chat type CHAT_MSG_WHISPER)
to       every player in world, one packet each, in the same deferred event
```

The client receives it as `CHAT_MSG_ADDON("RWNATIVE", "<table> <entry>", "WHISPER", sender)`
(H01-07) and forgets whatever it cached for that entry.

Delivery is the caller's step, immediately after the upsert, once per entry. The helper is
`integrations/ale/rw_native_bridge.lua` (installed under that name): `rw_native_notify` for one entry, `rw_native_apply` for upsert
plus notice, `rw_native_apply_range` for a range plus one notice per entry, and
`rw_native_tables()` for the tables this build registered. Its reference shape:

```lua
local function rw_native_notify(tbl, entry)
    for _, p in ipairs(GetPlayersInWorld()) do
        p:SendAddonMessage("RWNATIVE", tbl .. " " .. entry, CHAT_MSG_WHISPER, p)
    end
end
```

`rw_native.<table>.upsert` is the store mutation only. A caller that skips the notice leaves the
entry live on the server and stale on every client. H01-03 to H01-06 ship their acceptance calls
through a wrapper that does both; H01-08 does the same from its ALE handler.

A notice that fails (no players, a closed session) does not undo a successful upsert; log it.

**Table-wide form** (DLL v6, `item_template` only): after `refresh_all` the message is
`<table> all <epoch>` (e.g. `item_template all 1796327113`), and the client drops every record it
cached or saved for the table. The epoch is stored in the world DB table `rw_native_cache_epoch`
(`table_name`, `epoch`; the bridge creates it) and the bridge repeats the notice at every login,
so a client that was offline during the change drops its saved copy too. The client remembers
the last epoch it obeyed per realm (`benilla-config/cache/<realm>/rwnative_<table>_epoch.bin`),
so the login repeat drops nothing twice. `rw_native_refresh_all(table)` in the bridge does the
reload, the epoch and the notice.

Stock 3.3.5a clients do not understand the prefix and keep their query cache. Their procedure is
to delete `Cache\WDB\enUS` (item, creature and gameobject caches) and log back in. RustWrath's
own disk cache is `benilla-config/cache/<realm>/<store>.bin`; H01-07 must drop that record too, so
a stale disk entry never wins over a notice (see `docs/DEVIATIONS.md`, `wdb`).

## Logging

One `[rw_native]` line per entry, into the server log and the console:

```
[rw_native] item_template 810000 insert ok
[rw_native] item_template 810000 replace ok
[rw_native] gameobject_template 830001 refused: type change is not replaceable
```

Include table, entry and result. The loader's own verification lines (`[rw_native] abi ...`) are
H01-01's.

## Id ranges

RustWrath owns 800000-899999 (`integrations/sql/DUMMY_POOLS.md`); 860000-899999 was added on
2026-12-05 (owner: widen every band at least five times) and was empty in every table below. WM
owns 900000-900999 and 910000-912999 (wm-project `data/specs/reserved_id_ranges.json`), WM's
creatures sit at 915500-920140, and WM, Spellforge and Spellwright own 940000-997999; leave those
alone. Tables are separate id spaces, so each table may use the whole of 860000-899999.

| table | RustWrath band | notes |
|---|---|---|
| `item_template` | 800000-859999, 860000-899999 | 800000-809999 is the seeded item pool; 810000-819999, 835000-849999 and 860000-899999 are spare for new items; 860000 is the test crate and 860001 its test dummy (`integrations/ale/rustwrath_test_crate.lua`) |
| `gameobject_template` | 830000-834999, 860000-899999 | 830000-834999 is the seeded pool |
| `creature_template_model` | 820000-829999, 860000-899999 | creature entry the model list belongs to; 820000-824999 is the seeded pool |
| `spell_dbc` | 850000-859999, 860000-899999 | 850000-857499 is seeded shells; new behaviour spells use 857500-859999 and 860000-899999 (below the 998000 growth cap). 858000-859999 is alchemy's; Souls has 857600-857609; the T6/T7 enchants have 860000-860099 (860000-860019 used) |
| `spellitemenchantment_dbc` | 100600-102999 | WM's is 100500-100599. 100700-100799 is the craft minigames' quality enchants (`integrations/ale/rustwrath_forge.lua`): 100700-100749 Fine, 100750-100799 Masterwork, content-addressed (a changed row takes the next free id); a piece carries them in slots 7-11 and the client raises its grade from the slot-7 id (`crates/benilla-app/src/items.rs` `craft_quality_bump`), so nothing else may use them |

The DLL does not police these bands for existing stock ids; the caller owns the id policy. Bands
matter because a stock client needs a matching DBC patch row for new spells and enchants.

## Table: item_template

- **Entry**: the `item_template.entry` value.
- **Reads**: the full row, the same 137 columns `ObjectMgr::LoadItemTemplates` selects.
- **Store**: `ObjectMgr::_itemTemplateStore` (`unordered_map<uint32, ItemTemplate>`) and the fast
  lookup `_itemTemplateStoreFast` (`vector<ItemTemplate*>`).
- **Insert** (`entry` not loaded): default-construct the map node, fill every field in loader
  order, then apply the loader's checks and corrections, including
  - quality >= `MAX_ITEM_QUALITY` -> normal; `BuyCount <= 0` -> 1; `MaxCount < -1` -> -1;
    `Stackable` 0 -> 1 and < -1 -> -1; `ContainerSlots > MAX_BAG_SIZE` clamped;
    out-of-range stat/damage/socket/bonding/food values, unknown `RequiredSpell`,
    `RequiredReputationFaction`, `LockID`, `PageText`, `RandomProperty`, `RandomSuffix`,
    `ItemSet`, `Area`, `Map`, `BagFamily` bit, `TotemCategory`, `GemProperties`,
    `ItemLimitCategory`, `HolidayId` are corrected or zeroed as the loader does;
  - `ScriptId` from `ScriptName` (the same `GetScriptId` path the loader uses);
  - `BuyPrice`/`SellPrice` multiplied by the same world rates, truncating as the loader does;
  - the `sSpellsByCategoryStore` entries the loader adds for item spells with a category and
    cooldown.
  Then grow the fast index and point it at the map node:
  `if (entry >= fast.size()) fast.resize(entry + 1, nullptr); fast[entry] = &store[entry];`.
- **Replace** (the entry is loaded): overwrite the existing `ItemTemplate` in place. The map node
  does not move, so `ItemTemplate const*` held by live `Item` objects stays valid and those items
  read the new values. What a live item already materialised is not recomputed: enchantments,
  random property rolls, durability, charges, creator, binding state and stack count. Prices
  already paid are not refunded. Equipped or used state is not re-validated. The first use is
  renaming a seeded dummy item before anyone holds one, but the rule above is the contract.
- **Refused**:
  - no `item_template` row for `entry` -> `"no item_template row for <entry>"`;
  - `entry` is not a positive integer -> `"bad argument 1: integer entry expected"`;
  - allocation failure.
  A missing `item.dbc` entry is **not** refused: `LoadItemTemplates` logs
  `Item (Entry: X) does not exist in item.dbc!` and keeps the row, and drop-in items work because
  the server sends the query response. The upsert logs the same warning and proceeds. Stock
  clients may need an `Item.dbc` patch for class-filtered UI; that is the client's job.
- **info extra**: `name`, `class`, `subclass`, `quality`, `display_id`, `inventory_type`.
- **refresh_all()** (DLL v6): re-reads every loaded entry in one loader pass, for a change across
  thousands of rows (first use: every `stackable > 1` doubled, 2026-12-03). Each live node is
  reset before the load, so prices are rate-scaled once and category links are rebuilt; an entry
  with no DB row keeps its live template; entries new in the DB are not added (use `upsert`).
  Returns `true, { table, action = "refresh_all", count, kept }`. About 2 s on BridgeLab
  (56,161 items), on the world thread.
- **Client**: item query response. H01-07 drops the cached item record for the entry; the
  `all <epoch>` notice drops every item record.
- **Live acceptance** (H01-03): insert a brand-new entry, give it with `player:AddItem`, use,
  trade, mail it; tooltip correct on RustWrath and on a stock client with a cleared cache.

## Table: gameobject_template

- **Entry**: the `gameobject_template.entry` value.
- **Reads**: the `gameobject_template` row (entry, type, displayId, name, IconName,
  castBarCaption, unk1, size, Data0-Data23, AIName, ScriptName) and, when present, the
  `gameobject_template_addon` row (faction, flags, mingold, maxgold, artkit0-3).
- **Stores**: `ObjectMgr::_gameObjectTemplateStore` and `_gameObjectTemplateAddonStore`.
- **Insert**: fill the template, run the loader's type switch (`CheckGOLockId`,
  `CheckGONoDamageImmuneId`, `CheckGOConsumable`, `CheckGOLinkedTrapId`, `CheckGOSpellId`,
  `CheckAndFixGOChairHeightId`), set `ScriptId`, keep `AIName` with the loader's unregistered-AI
  log; then store the addon row with its artkit/faction/maxgold checks. Without an addon row the
  addon defaults apply.
- **Replace**: overwrite in place; spawned `GameObject` objects hold
  `GameObjectTemplate const*` (`m_goInfo`), so they read the new values.
  **`type` is not replaceable.** A `GameObject`'s C++ class and its type-specific behaviour are
  chosen at spawn; changing `type` would leave the live object behaving as the old type while
  reading the new data. If the DB row's `type` differs from the loaded one, the whole call is
  refused. Change the type by using a new entry.
- **Refused**:
  - no `gameobject_template` row -> `"no gameobject_template row for <entry>"`;
  - replace with a different `type` -> `"type change is not replaceable"`;
  - bad argument.
  Invalid lock/trap/spell/artkit ids and an unknown `AIName` follow the loader: log and correct,
  do not refuse.
- **info extra**: `type`, `display_id`, `name`.
- **Client**: object query response. H01-07 drops the cached object data for the entry.
- **Live acceptance** (H01-04): spawn a new object type with `PerformIngameSpawn`; it has its own
  type, model, size, name and `DataN` fields, no restart.

## Table: creature_template_model

- **Entry**: the `CreatureID` the model list belongs to. The call loads **all**
  `creature_template_model` rows for that creature, ordered by `Idx`; there is no per-model id.
- **Store**: `CreatureTemplate::Models` (`std::vector<CreatureModel>`) in
  `ObjectMgr::_creatureTemplateStore`.
- **Insert and replace are the same operation**: replace the creature's `Models` vector with the
  rows the DB holds now (`clear()`, then append in `Idx` order). Existing spawned creatures keep
  the display id chosen at spawn; future spawns use the new list. Probability values are read as
  the loader reads them; they need not sum to 1.
- **Refused**:
  - the creature is not in `_creatureTemplateStore` -> `"creature <n> is not loaded"`. Adding a
    new creature template live is **out of scope**: `.reload creature_template <entry>` also
    requires the entry to exist, and H01-01/H01-04 do not add one;
  - no `creature_template_model` rows for the creature -> `"no creature_template_model rows"`;
  - a row whose `CreatureDisplayID` is missing from `CreatureDisplayInfo.dbc` is skipped by
    the core loader with its own log line; the call then installs the rows the loader accepted and
    refuses only if that leaves the creature with no model at all
    (`"no creature_template_model rows for <n>"`);
  - `displayScale <= 0` is corrected to 1.0 as the loader does, not refused.
- **info extra**: `creature_id`, `models` = array of `{ display_id, scale, probability }`.
- **Not this table**: `creature_model_info` (`ObjectMgr::_creatureModelStore`) is a different
  table (display id -> bounding radius, combat reach, gender). It is not part of H01-04 and is not
  changed by this call. A display id without a `creature_model_info` row works; the loader logs a
  warning.
- **Interaction with `.reload creature_template`**: that command re-reads `creature_template` and
  does not clear `Models`, so a model upsert survives it. It cannot add a creature the store does
  not already hold.
- **Client**: creature query response. H01-07 drops the cached creature data for the entry.
- **Live acceptance** (H01-04): spawn a creature whose template uses a newly added model.

## Table: spell_dbc

- **Entry**: the spell id.
- **Reads**: the `spell_dbc` row, `SELECT *` with the target DBC's column order — the same source
  `DBCDatabaseLoader` applies on top of `Spell.dbc`.
- **Stores**: `sSpellStore` (`DBCStorage<SpellEntry>`, filled by the core's DBC database loader; no growth),
  `SpellMgr::mSpellInfoMap` and the spell indexes.
- **Insert only.** As implemented (H01-05, `spell.cpp`): the core's DBC database loader reads the
  one `spell_dbc` row into `sSpellStore`; the row is validated; the core's `SpellInfo`
  constructor builds the spell into its existing `mSpellInfoMap` slot; then the core's own
  startup passes run for the new spell only:
  - against a *solo view* of `mSpellInfoMap` (only the new spells visible, every stock spell
    untouched): spell specific and aura state; custom attributes, which apply the
    `spell_custom_attr` row, the `spell_cooldown_overrides` row, the explicit target mask and the
    `OnLoadSpellCustomAttr` script hook; immunities. The binary-spell/periodic-trigger rule from
    the custom-attribute pass is applied again with the full store;
  - into scratch maps with the full store, merging only entries that involve the new id:
    `spell_cooldown_overrides`, `spell_target_position`, `spell_proc` (with the generated default
    procs), `spell_bonus_data`, `spell_threat`, `spell_linked_spell` (including a stock trigger
    that links to the new spell);
  - `LoadEnchantCustomAttr` when the new spell enchants an item.

  **Not computed** for a new id: the flags `ObjectMgr::InitializeSpellInfoPrecomputedData` sets
  at startup (`SetStackableWithRanks`, `SetCritCapable`, `SetSpellValid`). They keep the
  constructor's values, so a spell loaded live **never crits** (`SpellDoneCritChance` answers 0
  when `IsCritCapable()` is false) and does not stack with ranks, until the server is started
  again and loads its row with the others (found 2026-12-06 on the Souls strikes). A script can
  tell the two apart with `SpellInfo:IsStackableWithRanks()` on a row for which it would be
  true. Open: run the three computations for the new spells in `PostProcess`.

  **Not applied** for a new id; rows for it in these tables are ignored: `spell_ranks` and chains,
  `spell_required`, learn skills, skill-line abilities, spell groups and stack rules,
  `spell_area`, pet auras and pet level-up spells, mixology, jump distances. A spell that needs
  one of them is a startup-only spell.

  **Layout gate**: the module writes private `SpellMgr` state through member pointers compiled
  from the AzerothCore headers. At registration it compares `sizeof(SpellMgr)`,
  `sizeof(SpellInfo)`, `sizeof(SpellEntry)`, `sizeof(DBCStorage<SpellEntry>)` and the offsets of
  every map it touches with the verified PDB's type records, and registers nothing on any
  difference (`rw_native.spell_dbc` is then absent and the loader logs the mismatch).

  Each call re-reads the DB tables named above (one startup-shaped read each, `spell_proc` being
  the largest) and repeats the core's `sql.sql` error lines for invalid stock rows in them.
  `upsert_range` inserts its spells first and runs the post-processing once for the batch.
- **Replace refused, always**: `SpellInfo` copies the entry's data, and auras and caches hold
  `SpellInfo*`. `SetEntry` deletes the old `SpellEntry`; a replace would leave the store and
  every loaded `SpellInfo` disagreeing. Return `"spell <n> is already loaded; spell replays are not
  supported"`. A loaded shell's behaviour is changed live through the ALE setters in
  `integrations/sql/DUMMY_POOLS.md`, not by replacing the row.
- **Refused**:
  - id already in `sSpellStore` -> the replace reason above;
  - no `spell_dbc` row -> `"no spell_dbc row for <id>"`;
  - a row whose effect/aura/target indexes exceed the core's enums, which would trip the
    `ASSERT`s in `SpellMgr::LoadSpellInfoStore` -> `"spell <id> fails SpellInfo validation (<field> = <value>)"`; the row is taken back out of the DBC index
    (never let it reach the assert);
  - id 0 or a negative/non-integer argument;
  - an id at or above `mSpellInfoMap.size()` (the Spell.dbc maximum + 1; 998000 on BridgeLab) ->
    `"spell <id> is above the growth cap <size - 1>"`. H01-05 grows nothing: growing
    `mSpellInfoMap` or the DBC index table would reallocate arrays the running server reads.
  - validation also refuses a `PowerType` outside the power arrays (other than `POWER_HEALTH`),
    which would index the unit's power fields out of bounds.
- **Every observable behaviour after insert**: `sSpellMgr->GetSpellInfo(id)` is non-null;
  `CastSpell`, `CastCustomSpell`, `AddAura`/aura removal and item on-use spells work with it;
  `RegisterSpellEvent(id, ...)` fires; rank and linked-spell lookups see it.
- **info extra**: `name` (the `SpellEntry` name), `school_mask`.
- **Band**: 857500-859999 for new behaviour spells. 850000-857499 is the seeded shell pool; those
  rows are already loaded after the next start, so an insert for them is refused by the
  already-loaded rule.
- **Client**: stock clients need a `Spell.dbc` patch row (name, icon, cast bar). RustWrath reads
  spell data from the server (H01-07).
- **Live acceptance** (H01-05): insert a damage spell and an aura spell, cast both from ALE on a
  creature, see damage and the aura applied and removed.

## Table: spellitemenchantment_dbc

- **Entry**: the enchant id.
- **Reads**: the `spellitemenchantment_dbc` row, `SELECT *` with the 38-column DBC order.
- **Stores**: `sSpellItemEnchantmentStore` (`DBCStorage<SpellItemEnchantmentEntry>`, growth through
  `SetEntry`) and `SpellMgr::mEnchantCustomAttr` for this id.
- **Insert only.** Build the `SpellItemEnchantmentEntry`, `SetEntry(id, entry)`, then set the
  enchant's custom-attribute flag the way `SpellMgr::LoadEnchantCustomAttr` computes it (a
  single-id update, or re-run that pass once).
- **Replace refused**: items store the `EnchantmentId`; the player's stats are applied and cached
  when the enchant is applied. Replacing the row would make the tooltip and every already-applied
  item disagree until each is re-applied. Return
  `"enchant <n> is already loaded; enchant replays are not supported"`.
- **Refused**: id already in `sSpellItemEnchantmentStore`; no `spellitemenchantment_dbc` row;
  id 0 or a non-integer argument.
- **`set_required_level(entry, level)`** (DLL 7, 2026-12-05): the one field of a loaded enchant
  that changes live, RustWrath's band 100600-100999 only, level 0-255; returns `true, info`
  (`before`, `required_level`) or `nil, reason`. The level only gates whether the core applies or
  removes the enchant, and nothing caches it. The caller keeps applied stats consistent: the
  bridge's `rw_native_set_enchant_levels(levels)` clears each equipped enchant whose gate flips
  for its wearer before the change and sets it again after, updates the world DB row and resends
  the rows to clients.
- **info extra**: `required_level` (`RequiredLevel`), `effect_types` and `amounts` arrays.
- **Band**: 100600-100999. WM's 100500-100599 is not ours.
- **Client**: stock clients need a `SpellItemEnchantment.dbc` patch row for the tooltip text.
  RustWrath takes the text from the server (H01-07).
- **The random-enchants roller**: `integrations/ale/rustwrath_random_enchants.lua` currently reads
  `RequiredLevel` from `<DataDir>/dbc/SpellItemEnchantment.dbc` once at load. For ids in
  100600-100999 it must read `spellitemenchantment_dbc` (or the `info.required_level` this call
  returns) instead, so a live-added enchant can be rolled. H01-06 owns that change.
- **Live acceptance** (H01-06): insert an enchant, apply it with `item:SetEnchantment`, see the
  stats on the character and the text on the RustWrath tooltip.

## Tables: spell_proc and spell_linked_spell (refresh)

- **Entry**: a spell id that is already loaded (`sSpellMgr->GetSpellInfo(id)` non-null): WM's
  shell spells in 940000-997999, or a spell `spell_dbc.upsert` inserted.
- **Reads**: the whole `spell_proc` or `spell_linked_spell` table through the core's own loader
  (`SpellMgr::LoadSpellProcs` / `LoadSpellLinked`), built into a scratch map with the full spell
  store visible.
- **Stores**: `SpellMgr::mSpellProcMap` / `mSpellLinkedMap`, only the entries for this id.
- **Refresh, not insert-only**: afterwards the live entries for the id equal the rebuilt ones.
  A row added, changed or deleted in the DB is added, replaced or removed live; `spell_proc`
  falls back to the core's generated default proc when the table has no row for a spell with
  proc flags. For `spell_linked_spell` "for this id" means any key that names the id as trigger
  (cast, hit or aura link, either sign) and any key whose effect list names it; a stock trigger
  that links to the id gets its rebuilt list. The core looks these entries up per use and keeps
  no pointers to them, so replacing or removing one is safe.
- **Refused**: `"spell <id> is not loaded"`; bad arguments as everywhere. The `spell_dbc` layout
  gate covers these tables too.
- **info extra**: `action = "refresh"`, `first`, `last` (and `entry` for one id), `entries` (live
  entries for the id after the call).
- **Range**: `upsert_range(first, last)` checks every id first and refreshes them in one rebuild.
- **Client**: nothing; proc and link rules are server-only. The bridge still sends the notice.
- **Live acceptance** (H01-08): WM publishes a shell spell's linked-spell and proc rows, the
  refresh runs, and the shell's link and proc behaviour changes in game with no restart; a WM
  rollback removes them the same way.

## Table: quest_template

DLL v8. How and why: [live quest data](../../../docs/architecture/live-quest-data.md).

- **Entry**: a quest id, 1-999999. Loaded or new.
- **Reads**: the core's `LoadQuests`, the four starter/ender loaders and `LoadQuestAreaTriggers`,
  run on a scratch copy of the manager. About half a second per call, range or not.
- **Stores**: the quest's contents, replaced in place (a loaded `Quest` never moves and is never
  freed); the derived previous-quest, chain, breadcrumb and exclusive-group lists of every quest
  whose links changed; the quest's givers, enders and area triggers.
- **Refused**, with every live quest left as it was: no row; `QuestType` above 2;
  `RewardXPDifficulty` above 9; `RewardFactionValue` outside -9 to 9; a row the core's own checks
  would blank part of (`run/Errors.log` names the field); a table read that came back incomplete.
- **Range**: all quests with a row in the range, in one load. Gaps are normal and skipped, and one
  refused quest refuses the whole range: it is all or nothing, unlike the other tables.
- **info extra**: `first`, `last`, `count`; `quests` (the ids applied, "101,102"); `relations`
  (givers and enders added or removed); `relinked` (quests whose links were worked out again);
  `warnings` ("" when there are none): a linked quest or giver that does not exist, a giver
  without the quest flag, a quest in `disables`, a pooled quest whose givers were left alone.
- **`check(entry)`**: everything `upsert` does before its first live write, with the same result
  shape and `action = "check"`.
- **`read(entry)`**: what the server holds in memory: the main fields, the derived lists, givers
  and enders, `address`, and `packet` (the quest query answer sent to clients).
- **Client**: no `RWNATIVE` notice. The bridge sends every real player the new quest query answer,
  and repeats it at login for each id in `rw_native_live_quest`. A caller that skips the bridge
  leaves clients with the old text.

## Refusal reasons (common shape)

Every reason is one English sentence, no Lua error, no stack trace. Start with what is wrong, then
the id:

```
"no item_template row for 810000"
"creature 820001 is not loaded"
"spell 850100 is already loaded; spell replays are not supported"
"bad argument 1: integer entry expected"
"range too large: 513 entries, maximum is 512"
```

Refusals are decided **before the first store write**; a refused call leaves the stores as they
were, including no default-constructed item node and no half-filled model vector. A successful
insert that fails in a later per-row pass must erase what it created and return `nil, reason`.

## Who may call it

- ALE scripts on the world update thread, as above.
- WM's publisher (H01-08) through an ALE handler, not through a raw command or its DB thread.
- No GM command, no console command, no HTTP side door.

## What the loader must expose (H01-01)

- The verified `rw_native` table described above, or no table at all.
- One registration line and one file per table; the table files own their own source and do not
  edit each other or this contract.
- `version()` reports the module version; `abi()` reports the exe/PDB identity that was checked.
- Refusing to load on a mismatched PDB is not a table's decision; it is the loader's, and it
  happens before any table is reachable.

## Not in this contract

- Deletes, retirements, batch rollback, transactions.
- Writing the DB or the client patch chain.
- Reloading a whole table (that is what `.reload` and a restart are for).
- Spawning or placing creatures/objects; each table only makes the template usable.
- Cross-table ordering: an item that uses a new spell needs both upserts, in whatever order the
  caller chooses; the item check logs a missing `RequiredSpell` exactly as the loader would.
