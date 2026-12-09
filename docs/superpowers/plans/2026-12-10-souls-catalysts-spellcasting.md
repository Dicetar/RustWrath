# Souls catalysts and spellcasting: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Staves and wands become catalysts in Souls mode. The heavy attack casts a memorised spell slot. One key cycles the slots. Memory Stones add slots. The catalyst's stat scales spell damage and heals. Moving mid-cast plants the feet now, and forces a walk once the server batch lands.

**Architecture:** One new ALE script owns the server rules: scaling through `RW_COMBAT`, slot storage, the Memory Stone, `.memorize`, and the `RWCAST` channel. One new client module in `benilla-souls` turns the heavy press into a stock `CMSG_CAST_SPELL`, run through the existing `combat_pass` dispatcher (hot-patchable). The HUD slot widget is a UI-layer XML file using the stock spell icon and cooldown APIs. The walk-cast C++ is a patch pair for the next server batch.

**Tech stack:** ALE Lua 5.2; Rust/Bevy (`benilla-app`, `benilla-souls`); WoW UI XML/Lua (`crates/benilla-app/assets/ui`); AzerothCore C++ patches.

**Spec:** `docs/superpowers/specs/2026-12-09-souls-catalysts-spellcasting-design.md`

## Global constraints

- No Cargo and no client launch. Rust is checked by CI once, at the landing push. Lua tests run locally through lupa only (`python integrations/ale/audit/<name>_test.py`), never through Cheat Engine's Lua DLL.
- Client changes are hot-patchable:
  - New client systems go in a dispatcher through `live::run`.
  - New state goes in `benilla_app::live` vars.
  - New settings go in `[live]` (`live_flag`, `live_number`, `live_key`).
  - No new resource or component fields, no new plugins.
- Server: Lua only, plus C++ written as patches in the dev tree (`D:\Projects\wow\server\rw-dev`) and exported to `integrations/server/patches/`. Never build, never touch the live source.
- Ids:

  | Item | Value |
  |---|---|
  | Memory Stone item entry | **861010** |
  | Addon prefix | **`RWCAST`** |
  | Characters table | **`rw_spell_slots`** |
  | Slots | start **2**, max **10** |

- Scaling: `expected(level) = 20 + level + level²/10`, `bonus = min(0.40, 0.15 × stat / expected)`. `SHARE` and `CAP` are live constants.
- Excluded spells:
  - 857602, 857603 (strikes), 857606 (shot), and the wand bolt.
  - Spells the caster does not know (`HasSpell` on the id or on its chain's first rank).
- Attunements: `rw_weapon_traits.attunement` (characters DB, by item guid low).
  - `RUSTWRATH_ATTUNEMENTS[id].stats` is a list of ALE stat indexes (0 Str, 1 Agi, 2 Sta, 3 Int, 4 Spi). Average it when there are two.
  - Id 0, a missing row or a missing table means the item's own top primary stat. A tie, or no primary stat, means Intellect.
- Cycle key: `[live] spell_cycle_key`, default `Mouse4`.
- Commits end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. The branch is `feat/souls-catalysts`. Land by pushing `HEAD:main` once, at the end.

## Changes to the spec found in recon (folded into the spec in Task 7)

- **The `RWCAST` prefix is new.** The spec had these lines on `RWSOULS`.
  - The Souls script and the client's `RWSOULS` parser stay untouched.
  - The client's chat tap copies `RWCAST` lines for Rust *and lets them through*, so the UI layer sees them as `CHAT_MSG_ADDON`.
- **The server owns the selection**, so the UI widget and Rust read one source of truth, and the selection survives a relog.
  - Mouse4 sends `SELECT <slot>`, and the server stores the selection and echoes `SLOTS`.
  - Rust updates its copy at once, so a heavy right after a cycle uses the new slot.
- **The server tags each slotted spell with its target kind**, so the client needs no Spell.dbc lookup:
  - `h`: harmful unit
  - `f`: friendly unit or self
  - `g`: ground
  - `s`: self or no target
- **The HUD widget is UI-layer XML** (`SpellSlots.xml`), not a Bevy node: it gets `GetSpellTexture` and `GetSpellCooldown` free.

### `RWCAST` protocol (TAB-separated, addon whisper to oneself)

| Direction | Line | Meaning |
|---|---|---|
| client → server | `HELLO` | sent with the Souls link's hello. The answer is `SLOTS`, then `WALKCAST 1` if `Player.SetWalkCast` exists |
| client → server | `SELECT <slot 1-10>` | store the selection, echo `SLOTS` |
| server → client | `SLOTS <count> <selected> <catalyst 0\|1> <id:kind,id:kind,...>` | always the full state. `count` is the unlocked slots, the list has `count` entries, and an empty slot is `0:-`. `catalyst` is 1 when a staff is in the main hand or a wand in the ranged slot, and the player is in Souls mode |
| server → client | `WALKCAST <0\|1>` | the server holds a walking cast |

`SLOTS` is resent on HELLO, SELECT, a slot change, a stone, an equip of the main hand or ranged slot, and a Souls `MODE` change. The script listens to `RWSOULS MODE` itself, read-only.

## Review focus

1. **A heavy with a catalyst but an empty selected slot** must do the kit's melee heavy (staff), or nothing (wand stance), never a cast of spell 0. Tested in Task 4 (`heavy_casts_only_a_filled_slot`).
2. **A selected slot whose spell is on cooldown or unaffordable**: the client still sends the cast, and the server refuses it with its stock error. The client must not start the kit heavy in its place, or the press does two things. Tested in Task 4, same test (the cast decision does not look at cooldown).
3. **F10 off mid-cast, or the cast failing**: the forced walk and the planted feet must end, or the player is stuck walking. The cast state is read each frame from the self entity's `Casting` and channel field, never latched. Tested in Task 4 (`cast_hold_follows_the_cast_only`) and Task 3 (`forced_walk_restores_the_players_own_gait`).
4. **A `SLOTS` line with a bad or short field** must be dropped whole; the old state stays. Tested in Task 4 (`parse_rejects_malformed_slots`).
5. **A damage hook on a creature attacker, an item spell, or a Souls strike** must not be scaled. Tested in Task 1 (`scale_skips_unknown_and_strike_spells`).

---

### Task 1: Catalyst scaling (server)

**Files:**
- Create: `integrations/ale/rustwrath_souls_catalysts.lua` (header block in the style of `rustwrath_combat_hub.lua`: what it owns, the protocol table above, install line)
- Create: `integrations/ale/audit/souls_catalysts_test.lua`, `integrations/ale/audit/souls_catalysts_test.py` (runner as `aura_stats_test.py`, `SCRIPT` = the new file)

**Interfaces:**
- Produces the global `RUSTWRATH_CATALYSTS` (`C` below), kept on reload (`C = RUSTWRATH_CATALYSTS or {}`):
  - `C.K`: live constants `{ SHARE = 0.15, CAP = 0.40, MEMORIZE_ANYWHERE = false, STONE = 861010, START_SLOTS = 2, MAX_SLOTS = 10, STONE_DROP_PROMOTED = 0.25, INN_RANGE = 10 }`
  - `C.expected(level) -> number`
  - `C.bonus(stat, level) -> number`, in 0..CAP
  - `C.item_stats(entry) -> { [statIndex] = value }`: from `item_template` `stat_type1..10`/`stat_value1..10`, cached per entry. ITEM_MOD 3→1 Agi, 4→0 Str, 5→3 Int, 6→4 Spi, 7→2 Sta.
  - `C.catalyst(player) -> item|nil`: main-hand staff (class 2 subclass 10) first, else a ranged-slot wand (2/19)
  - `C.catalyst_stats(item) -> {statIndex,...}`: attunement first (see constraints), else the top primary stat, ties and none → `{3}`
  - `C.multiplier(player, spellId) -> number`: 1 when not in Souls mode (`RUSTWRATH_SOULS.is_on`), no catalyst, an excluded spell, or a spell not known. Otherwise `1 + bonus(avg of player:GetStat(i)), level)`. The result is cached per player and cleared on equip, login and `C.invalidate(player)`.
  - `C.invalidate(player)`

- [ ] **Step 1: Write the failing tests.** Mock ALE as `aura_stats_test.lua` does: a fake player, `GetStat`, `GetEquippedItemBySlot`, `HasSpell`, `WorldDBQuery` rows, and `RW_COMBAT` capturing `modify` and `modify_heal` specs. Cases:
  - `expected_matches_the_wand_curve`: `expected(80) == 740`, `expected(1) == 21.1`.
  - `bonus_is_share_of_ratio_capped`: `bonus(740, 80) == 0.15`, `bonus(1973.4, 80) == 0.40` (cap), `bonus(0, 80) == 0`.
  - `staff_uses_its_top_stat`: an Int 20 / Spi 25 staff → `{4}`. A tie of Int 15 / Spi 15 → `{3}`. No stats → `{3}`.
  - `attunement_overrides`: with `RUSTWRATH_ATTUNEMENTS = { [3] = { stats = {0,1} } }` and a trait row `attunement = 3` → `{0,1}`, averaged in `multiplier`. With the table nil → the item's own stat.
  - `scale_skips_unknown_and_strike_spells`: `multiplier` is 1 for spell 857602, for a spell `HasSpell` denies, and with Souls mode off. The registered `modify` fn returns nil for a creature attacker.
  - `dot_tick_is_scaled`: the event-68 handler returns `floor(damage × multiplier)`.
- [ ] **Step 2: Run** `python integrations/ale/audit/souls_catalysts_test.py`. Expected: FAIL (script missing).
- [ ] **Step 3: Implement the functions above.** Then register:
  - `RW_COMBAT.modify{ owner = "catalysts", name = "spell power", stage = "percent_bonus", priority = 30, side = "dealt", gate = is-in-Souls-mode, fn = ctx.amount × multiplier(ctx.attacker, ctx.spell) }`, only for a spell context (check the hub's ctx fields: a melee context has no spell).
  - `RW_COMBAT.modify_heal{ owner = "catalysts", name = "healing power", fn = h.amount × multiplier(h.healer:ToPlayer(), h.spell) }`. The gate is the receiver, so it is a cheap `true`.
  - `RegisterPlayerEvent(68, …)` for ticks.

  If `RW_COMBAT` is absent at load, log once and register only event 68. The trace line on the first scaled hit per player and spell is `catalyst <guid> spell <id> x<mult>`.
- [ ] **Step 4: Run the test.** Expected: every case PASS.
- [ ] **Step 5: Commit** `Souls catalysts: spell power from the catalyst's stat`.

### Task 2: Slots, Memory Stone and `.memorize` (server)

**Files:**
- Modify: `integrations/ale/rustwrath_souls_catalysts.lua`
- Modify: `integrations/ale/rustwrath_souls_bounties.lua:540-550` (`pay`: after the catalysts, `if RUSTWRATH_CATALYSTS and RUSTWRATH_CATALYSTS.give_stone then RUSTWRATH_CATALYSTS.give_stone(player) end`)
- Test: `integrations/ale/audit/souls_catalysts_test.lua`

**Interfaces:**
- Consumes `C.catalyst`, the `K` constants, `RUSTWRATH_SOULS.is_on`, `RustWrathPanel.Define/Show/Update/Close`, `rw_native_apply` (as `ensure_stone` in `rustwrath_weapon_movesets.lua:642`).
- Produces:
  - `C.slots(player) -> { count, selected, spells = {id,...} }`: loaded from `rw_spell_slots`, cached by guid low.
  - `C.set_slot(player, slot, spellId|0)`: moves the spell if it is already slotted.
  - `C.select(player, slot)`
  - `C.use_stone(player) -> bool`
  - `C.give_stone(player)`
  - `C.kind(spellId) -> "h"|"f"|"g"|"s"`
  - `C.send_slots(player)`
  - `C.memorize(player)`
- Table:
  - `CREATE TABLE IF NOT EXISTS rw_spell_slots (guid INT UNSIGNED PRIMARY KEY, slots TINYINT UNSIGNED NOT NULL DEFAULT 2, selected TINYINT UNSIGNED NOT NULL DEFAULT 1, spells VARCHAR(128) NOT NULL DEFAULT '')`.
  - Written with `CharDBExecute` `REPLACE`.

- [ ] **Step 1: Write the failing tests:**
  - `slots_default_to_two_empty`
  - `set_slot_moves_a_duplicate`: set A in slot 1, then A in slot 2 → slot 1 is empty.
  - `stone_adds_until_ten_then_refuses`: at 10 `use_stone` returns false and does not remove the item.
  - `select_clamps_to_unlocked`
  - `send_slots_line_format`: exactly `SLOTS\t3\t2\t1\t133:h,0:-,2061:f`.
  - `kind_maps_target_masks`: `GetExplicitTargetMask` with 0x40 → `g`. Positive unit → `f`. Otherwise with a unit bit → `h`. 0 → `s`.
  - `addon_select_echoes_slots`: an `RWCAST` `SELECT 2` from the player stores it and sends `SLOTS`.
  - `memorize_refused_away_from_inn`: no innkeeper (npcflag 0x10000) within `INN_RANGE` → a broadcast message, no panel. With `MEMORIZE_ANYWHERE` → the panel shows.
- [ ] **Step 2: Run.** Expected: FAIL on the new cases.
- [ ] **Step 3: Implement.**
  - **Addon handler:** `RegisterServerEvent(30, …)`.
    - Prefix `RWCAST`, accepted only as a whisper to oneself: `HELLO`, `SELECT`.
    - Prefix `RWSOULS` `MODE`: read only, return nothing; resend `SLOTS` and `C.invalidate`.
  - **Player events:** `EQUIP` (invalidate and resend), `LOGIN` (load the row), `LOGOUT` (drop the cache), `COMMAND` `memorize` → `C.memorize`, returns false.
  - **The stone:**
    - `ensure_stone` copy for 861010: the name `Memory Stone`, display 6851, Quality 3, the description `Use: permanently unlocks one more spell slot (Souls mode, up to 10).`, the Dummy Spell 18282, no price, no vendors.
    - `RegisterItemEvent(861010, ON_USE)`: `use_stone`, then `player:RemoveItem(861010, 1)` on success. Return false either way.
    - The kill drop is `STONE_DROP_PROMOTED` through the same promoted test as `on_kill` in `rustwrath_weapon_movesets.lua`. When the global `RustWrathCharms` exists, the odds are multiplied by `1 + RustWrathCharms.special(player, "catalyst_find") / 100` (agreed with the charms session; items 861030-861049 are theirs).
  - **The panel** `RustWrathPanel.Define("memorize", …)`:
    - Rows: one button per slot (`Slot n: <name>`; clicking selects the slot to fill), then `text` `Choose a spell:`, then one button per learnable spell. Button ids: slots 1..10; spells `1000 + index` into a per-player list kept while the panel is open.
    - The spell list: `player:GetSpells()`, minus `IsPassive`, `IsProfession`, `IsProfessionOrRiding`, `IsAutoRepeatRangedSpell`, and ids whose `spell_ranks` chain holds a higher rank the player knows. The query is cached per `first_spell_id`.
    - The click order is slot, then spell → `set_slot`, `send_slots`, `Update` that slot row. Each slot also gets a `clear` button: id `100 + n`.
- [ ] **Step 4: Run.** Expected: every case PASS (Task 1's too).
- [ ] **Step 5: Commit** `Souls catalysts: spell slots, Memory Stone and .memorize`.

### Task 3: App-side seams: the `RWCAST` tap and the forced walk (client, benilla-app)

**Files:**
- Modify: `crates/benilla-app/src/souls/server.rs`. Add `pub const CAST_PREFIX: &str = "RWCAST";` and `pub const CAST_INBOX: &str = "souls.cast.inbox";`. In `tap_addon`, before the `RWSOULS` check, push the body of a `RWCAST\t…` line into the live `Vec<String>` `CAST_INBOX` (capped at `INBOX_CAP`), and return **false**, so the UI gets `CHAT_MSG_ADDON`.
- Modify: `crates/benilla-app/src/player/walk.rs`. Add `pub const FORCE_WALK: &str = "souls.cast.force_walk";`, plus `fn forced_gait(walking: bool, force: bool, forced: bool) -> (bool, bool)` returning `(walking, forced)`. `update` applies it each frame before the toggle press, with `forced` kept in the live var `souls.cast.walk_forced`.
- Modify: `crates/benilla-app/src/lib.rs` `souls_seam`:
  - `creature_anim`: add `Casting`.
  - `souls`: export `CAST_PREFIX`, `CAST_INBOX`.
  - `player`: add `walk::FORCE_WALK`. Make `walk` `pub(crate)` in `player` if needed.

**Interfaces:**
- Produces:
  - Live var `souls.cast.inbox`: `Vec<String>`, drained by Task 4.
  - Live var `souls.cast.force_walk`: `bool`, written by Task 4 every frame.
  - `benilla_app::souls_seam::creature_anim::Casting`.

- [ ] **Step 1: Write the failing tests:**
  - In `souls/server.rs` tests: `a_cast_line_is_copied_and_passed_on`. `tap_addon("RWCAST\tSLOTS\t2\t1\t0\t0:-,0:-")` returns false, and the live inbox holds `"SLOTS\t2\t1\t0\t0:-,0:-"`.
  - In `walk.rs` tests: `forced_walk_restores_the_players_own_gait`.
    - `forced_gait(false, true, false) == (true, true)`
    - `forced_gait(true, false, true) == (false, false)`
    - `forced_gait(true, true, false) == (true, false)`: already walking by choice, so nothing is restored later.
    - `forced_gait(true, false, false) == (true, false)`
- [ ] **Step 2: Implement.**
- [ ] **Step 3: Verify.** No Cargo. Read rust-analyzer diagnostics for the touched files if the session has them. CI runs the tests at landing.
- [ ] **Step 4: Commit** `Client: RWCAST tap and the forced walk seam`.

### Task 4: The cast module (client, benilla-souls)

**Files:**
- Create: `crates/benilla-souls/src/catalyst.rs`
- Modify: `crates/benilla-souls/src/lib.rs`. Add `mod catalyst;`, and in `combat_pass` add `live::run(world, catalyst::cast_slots);` right after `live::run(world, ranged::ranged_stance);`.
- Modify: `crates/benilla-souls/src/input.rs` (`souls_input`):
  - **Heavy branch** (`features.heavy && input.just_pressed(binds.heavy)`): when `catalyst::wants_cast()` is true, set the live var `souls.cast.press = true` and request `None`.
  - **Ranged stance** (`!melee`): the same check before the `None`, so a wand's heavy casts.
  - **Dodge:** a dodge request accepted (`rolled`) sets `souls.cast.rolled = true`.
  - **Light:** a light press while `catalyst::casting()` requests `None`.
  - **Sprint:** a sprint start while `catalyst::casting()` is refused, and a running sprint ends.
- Modify: `crates/benilla-souls/src/drive.rs` (`drive_controller`). While `catalyst::casting()` and not `catalyst::walkcast()`, set `axes = Some((0, 0))` (turning still allowed). With walkcast, leave the axes; the forced walk does the rest.
- Test: `#[cfg(test)] mod tests` in `catalyst.rs`.

**Interfaces:**
- Consumes the live vars of Task 3, `Casting`, `ObjectStore::unit_channel_spell()`, `Wielded::armed_main()` / `.ranged`, `SoulsState.lock: Option<Entity>`, `NetCommands`, `ClientCommand::{CastSpell, CastSpellAtDest, CancelCast, CancelChannelling, SendAddon…}`. Use the variant `ranged.rs`'s `send` path uses for an addon whisper, or the Souls link's own send fn, with the prefix `RWCAST`. Also the ranged hip assist: make `ranged::hip_pick` and `ranged::aim_bodies` `pub(super)`.
- Produces:
  - `pub(super) struct Slots { count: u8, selected: u8, catalyst: bool, spells: Vec<(u32, Kind)> }`, a `live_state!` value under `souls.cast.slots`.
  - `pub(super) enum Kind { Harm, Help, Ground, NoTarget }`.
  - `fn parse(body: &str) -> Option<Inbound>` with `enum Inbound { Slots(Slots), WalkCast(bool) }`.
  - `fn next_filled(slots: &Slots) -> Option<u8>`: the next filled slot after `selected`, wrapping. `None` when all are empty.
  - `fn cast_target(kind: Kind, lock: Option<u64>, target: Option<(u64, bool /*hostile*/)>, hip: Option<u64>, self_guid: u64) -> Target` with `enum Target { Unit(u64), Ground, SelfCast, None }`.
  - `pub(super) fn wants_cast() -> bool`: the catalyst flag and a filled selected slot, read from the live var.
  - `pub(super) fn casting() -> bool` and `pub(super) fn walkcast() -> bool`: live vars written by `cast_slots` each frame.
  - `pub(super) fn cast_slots(...)`: the system.

- [ ] **Step 1: Write the failing tests:**
  - `parse_reads_slots`: `parse("SLOTS\t3\t2\t1\t133:h,0:-,2061:f")` gives count 3, selected 2, catalyst true, spells `[(133,Harm),(0,NoTarget),(2061,Help)]`.
  - `parse_rejects_malformed_slots`: a missing field, a non-number, a list longer than `count`, `count > 10` → `None`.
  - `next_filled_skips_empties_and_wraps`: `[133, 0, 2061]` selected 3 → 1. Selected 1 → 3. All empty → `None`.
  - `heavy_casts_only_a_filled_slot`: `wants_cast` logic as a pure `fn wants(slots: &Slots) -> bool`. False with catalyst=false, false with an empty selected slot, true otherwise.
  - `target_choice`:
    - Harm: a lock wins, then a hostile WoW target, then hip; with none, `None`.
    - Help: a friendly WoW target, else `SelfCast`.
    - Ground: `Ground`.
    - NoTarget: `SelfCast`.
  - `cast_hold_follows_the_cast_only`: a pure `fn hold(cast: Option<u32>, channel: u32) -> bool`. True if either is nonzero.
- [ ] **Step 2: Implement the pure functions.**
- [ ] **Step 3: Implement `cast_slots` frame by frame:**
  1. Drain `souls.cast.inbox` into `Slots` / walkcast.
  2. Once Souls mode is on and the link is reporting, send `RWCAST HELLO` once per session. Key it to the `SelfGuid`, so a relog sends it again.
  3. Write `casting` from `hold(self entity's Casting, store.unit_channel_spell())`.
  4. Write `souls.cast.force_walk = casting && walkcast && souls on`.
  5. If `souls.cast.rolled` and casting, send `CancelCast { spell_id }` (or `CancelChannelling`) and clear the flag.
  6. **Cycle:** `config.live_key("spell_cycle_key", Mouse4)` just pressed (through `KeyRead`, so the UI keyboard capture is honoured): `next_filled` → update the selection locally and send `RWCAST SELECT <n>`.
  7. **Cast press** (`souls.cast.press` taken): pick the spell and kind, then resolve:
     - Unit targets: lock entity → guid, the WoW target from the `Player`/selection resource `ranged.rs` reads, hostile via `RelationWorld`. Hip as in `ranged_stance`.
     - Ground: lock or target position, else the crosshair ray against `bolts::Scenery` up to 40 yd, converted to WoW coordinates as `ranged.rs` does for its aim.
     - Send `CastSpell { spell_id, target: Some(guid) }` / `CastSpell { target: None }` for self / `CastSpellAtDest`.
     - Trace with `info!("souls cast: slot {n} spell {id} -> {target:?}")`.
  8. With Souls mode off, write `casting=false` and `force_walk=false`, then return.
- [ ] **Step 4: Wire `souls_input` and `drive_controller` as listed under Files.**
- [ ] **Step 5: Verify** as in Task 3.
- [ ] **Step 6: Commit** `Souls: cast memorised spells from a catalyst`.

### Task 5: The slot widget (UI layer)

**Files:**
- Create: `crates/benilla-app/assets/ui/SpellSlots.xml`
- Modify: `crates/benilla-app/assets/ui/layer.toc` (append, with a comment line like its neighbours)
- Check: any test that lists the layer files (`grep -rn "ManaBars.xml" crates/`). If one names every file, add the new one.

**Interfaces:**
- Consumes `CHAT_MSG_ADDON` prefix `RWCAST`, `SLOTS` lines (format above), `GetSpellTexture(id)`, `GetSpellCooldown(id)`, `GetSpellInfo(id)`.

- [ ] **Step 1: Implement.**
  - A 40 px icon frame anchored `BOTTOM` of `UIParent` at x −200, y 166 (left of the Souls stamina bar, which is 320 px wide centred at 172 px).
  - A `Cooldown` child.
  - A small font string `n/count` under it.
  - Shown when `catalyst == 1` and the selected slot is filled; hidden otherwise.
  - Refreshes on `SLOTS`, `SPELL_UPDATE_COOLDOWN` and `PLAYER_ENTERING_WORLD`.
  - Written in closures that read neither `this` nor `self` (as `ManaBars.xml`). It returns early if `GetSpellTexture` is missing.
- [ ] **Step 2: Verify.** `xmllint --noout` if it is on PATH, else a careful read. No client run.
- [ ] **Step 3: Commit** `UI: Souls spell slot widget`.

### Task 6: Walk-cast C++ for the next server batch

**Files** (dev tree):
- `rw-dev\azerothcore` worktree branch `s03-walkcast` from `rw/base`
- `rw-dev\mod-ale` worktree branch `s03-walkcast` from `rw/base`
- Export to `integrations/server/patches/core/S03-01-walk-cast.patch` and `integrations/server/patches/mod-ale/S03-01-walk-cast.patch`
- Modify: `docs/architecture/server-rebuild-1.md` (a batch-2 candidate row) and `integrations/server/README.md` (the patch list)

**Interfaces:**
- Produces:
  - Core, in `Spell.h` / `Spell.cpp`: `void SetWalkCast(ObjectGuid::LowType guid, bool on)` and `bool HasWalkCast(Unit const* unit)`. A file-static `std::unordered_set` behind a mutex, so no struct layout changes and rw_native's layout gate is untouched.
  - mod-ale: `Player:SetWalkCast(bool)` → `SetWalkCast(player->GetGUID().GetCounter(), on)`.

- [ ] **Step 1: Find the moving checks.**
  - In `Spell.cpp`: `prepare` (line ~3517), `update` (~4375) and `CheckCast` (~5778).
  - The channel's move interrupt: the `AURA_INTERRUPT_FLAG_MOVE` removal on relocation, `Unit.cpp` ~16222.
- [ ] **Step 2: Add the walk exemption.** Each check gains `&& !(HasWalkCast(m_caster) && m_caster->HasUnitMovementFlag(MOVEMENTFLAG_WALKING) && !m_caster->HasUnitMovementFlag(MOVEMENTFLAG_FALLING))`. For the channel: skip adding `AURA_INTERRUPT_FLAG_MOVE` to the mask under the same condition.
- [ ] **Step 3: Add the Lua method.** In `PlayerMethods.h` and the `LuaFunctions.cpp` table.
- [ ] **Step 4: Server Lua (in `rustwrath_souls_catalysts.lua`).**
  - On `RWSOULS MODE 1`: `if player.SetWalkCast then player:SetWalkCast(true) end`. On `MODE 0` and logout, false.
  - The `HELLO` answer sends `WALKCAST 1` only when `player.SetWalkCast` exists.
  - Test: `walkcast_only_with_the_method` (mock with and without it).
- [ ] **Step 5: Commit the dev-tree branches and the exported patches**, plus the two doc rows (`S03-01 walk-cast: owner builds with the next batch`). No build.

### Task 7: Docs, handoff and landing

**Files:**
- Modify: the spec (the "Changes to the spec found in recon" section above, in its protocol and HUD parts)
- Modify: `docs/architecture/souls-er-combat-roadmap.md` (a row: catalysts and spell slots; status "done in source, not checked in game"; where; the `[live]` names `spell_cycle_key`)
- Create: `.scratch/project-b/handoffs/2026-12-10-souls-catalysts.md` (what landed, what the owner builds and launches, what is unseen in game)

- [ ] **Step 1: Write the docs.**
- [ ] **Step 2: Run** every Lua test of this plan once more through lupa.
- [ ] **Step 3: Land.**
  - `git fetch origin && git merge origin/main` (once).
  - Re-run the Lua tests, then `git push origin HEAD:main` (once).
  - Read that one CI run (`gh run list -R Dicetar/RustWrath --branch main`). If a newer main push cancels it, report the newest run that contains this commit.
- [ ] **Step 4: Copy the Lua to the live server.**
  - Copy `rustwrath_souls_catalysts.lua` and the changed `rustwrath_souls_bounties.lua` into `D:\Projects\wow\server\WM_BridgeLab\run\lua_scripts`; ALE reloads by itself, with no restart.
  - Check `run\Server.log` for the load line and the stone's item row.
