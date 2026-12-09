# Weapon Skills and Attunements Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Elden Ring-style weapon skills (a Souls key that spends mana) and attunements (damage
split before defences) for Souls mode, with stones, a stone-lore NPC, and client tooltips and HUD.

**Architecture:**
- **Server.** A new live ALE script, `rustwrath_weapon_skills.lua`, owns the data, rolls, stones,
  NPC and skill rules, and exports `RUSTWRATH_WEAPON_SKILLS` (`W`). `rustwrath_souls.lua` keeps
  the hit path. Its per-target landing becomes one function that splits each attack by the
  weapon's attunement and also lands skill hits. The new verbs `SKILL_START` and `SKILL_HIT` go to
  `W`.
- **Storage.** The movesets session's `rw_weapon_traits` table (`skill`, `attunement`).
- **Client.** Takes catalog rows, plays a skill's kit clip on a `[live]` key, reports
  `SKILL_HIT` for that clip's hits, and draws tooltip lines and a HUD chip.

**Tech Stack:** ALE (Eluna) Lua 5.2 on AzerothCore 3.3.5a, tested with lupa mocks; Rust/Bevy client
crates `benilla-app` and `benilla-souls`.

**Spec:** `docs/superpowers/specs/2026-12-09-weapon-skills-attunements-design.md`

## Global Constraints

**Server and storage**
- ALE only, live reload, no C++ and no server restart. Item rows load live through
  `rw_native_apply("item_template", id)`, as `rustwrath_weapon_movesets.lua` does.
- Storage is `rw_weapon_traits.skill` and `rw_weapon_traits.attunement` (0 means none). No new
  table except a `stone` column added to `rw_souls_bounty` for leads.
- Use the movesets globals: `rw_weapon_group(item)`, `rw_weapon_traits(guid)`,
  `rw_weapon_traits_send(player, item)`, `rw_weapon_traits_on_roll[name]`,
  `RUSTWRATH_WEAPON_MOVESETS`. Its `save` is local, so stone and NPC writes use
  `REPLACE INTO rw_weapon_traits` with all six columns, then update the cached row through
  `rw_weapon_traits(guid)`.
- Item entries: 861010 Common Skill Stone, 861011 Common Attunement Stone, 861012 Skill Stone
  (named, stackable 1), 861013 Attunement Stone (named, stackable 1). 861000 belongs to
  movesets.
- Gossip menu ids: 920720 for the stones, 920721 for the NPC.

**Mana**
- Power type 0, always passed: `GetPower(0)`, `GetMaxPower(0)`, `ModifyPower(-cost, 0)`.
- `GetMaxPower(0) == 0` means a free skill (the cooldown still applies).
- `cost = floor(0.08 * maxmana) + 1 + floor(level / 5)`.
- The skill hit bonus is `× (1 + spent / 10000)`, i.e. +1 % per 100 mana.

**Attunement and status numbers**
- The expected stat is `20 + level + level² / 10`.
- The elemental share is `0.30 + 0.15 * clamp(ratio - 0.5, 0, 1)`.
- The physical bonuses are Heavy and Keen `0.10 * min(ratio, 1)`, and Quality `0.05 * min(rS, 1)
  + 0.05 * min(rA, 1)`.
- Blood bursts at 6 hits, poison at 5. Counters decay by 1 every 4 s. The burst cap is
  `3 × weapon_mean(player)`.

**Rolls**
- Skills: 95 % common, 5 % named.
- Attunements: Standard 60 %, Heavy, Keen and Quality 11.67 % each, the named ones 5 % in all.
- A weapon looted within 120 s of the player killing a promoted creature rolls a named skill.

**Drops and stones**
- Named stone drops: 4 % from an elite, 25 % from a promoted creature.
- Common stones cost 5 g (skill) and 2 g (attunement), from weapon merchants and the NPC.

**Client**
- Hot-patchable: new state in `benilla_app::live` vars, systems through `live::run` dispatchers,
  keys through `SoulsConfig::live_key`. No new fields on existing resources or components.
- The skill key defaults to `Mouse4` (`MouseButton::Back`), read as `live_key("skill", …)`.
- No Cargo and no client launch by agents. Lua checks only through
  `python run_lua_test.py <test> <script> </dev/null` from `integrations/ale/audit`.
- Land by pushing `HEAD:main` once at the end. CI runs once.

## Review Focus

1. **Off-hand and shield hits with an attuned weapon.** The off hand uses the off weapon's own
   row; a shield bash is never split. Pinned in Task 2.
2. **A target that resists the element completely, or is immune.** The elemental part may land
   0, the physical part still lands, and nothing errors. Pinned in Task 2.
3. **A skill started, then the weapon swapped before `SKILL_HIT`.** The hit is refused because
   the hand's item guid changed, and no second spend happens. Pinned in Task 3.
4. **Spamming `SKILL_HIT` or sending guids out of reach.** One hit is accepted per start, and
   unreachable guids are dropped. Pinned in Task 3.
5. **A stone used with no weapon, or a skill that doesn't fit the group.** The stone is refused
   and not spent. Pinned in Task 5.

---

### Task 1: Data, formulas and rolls (`rustwrath_weapon_skills.lua` core)

**Files:**
- Create: `integrations/ale/rustwrath_weapon_skills.lua`
- Test: `integrations/ale/audit/weapon_skills_test.lua`

**Interfaces:**
- Produces, on the global `RUSTWRATH_WEAPON_SKILLS = W`:
  - **Attunements.** `W.ATTUNEMENTS[id] = { key, name, school, stats, kind, desc }`.
    - `school` is a SpellSchool number, or nil for physical: 6 arcane, 4 frost, 2 fire, 1 holy,
      3 nature.
    - `stats` is a list of ALE stat indexes (0 Str, 1 Agi, 2 Sta, 3 Int, 4 Spi).
    - `kind` is `"common"` (ids 1–3), `"named"` (4–10), or `"none"` (0).
    - Values follow the spec's table, with lightning `{1}`.
  - **Skills.** `W.SKILLS[id] = { key, name, kind, groups, clip, cd_ms, desc, mv, stance, area,
    element, buff }`, for ids 1–13 as in the spec.
    - `groups` is a set keyed by the movesets group keys. "Blades", "axes" and "all melee" are
      expanded.
    - `area` is `{ radius, arc_deg }` or nil.
    - `element` is `{ school, share, dot_ms, slow_pct, slow_ms }` or nil.
    - `buff` is `{ ms, damage_pct, stance_pct, guard_pct, poise_pct, holy_share, heal_pct }` or
      nil.
  - **Formulas.**
    - `W.expected_stat(level) -> number`.
    - `W.attune_split(player, attunement_id) -> phys_mult, elem_share, school`.
    - `W.skill_cost(max_mana, level) -> integer`.
    - `W.mana_bonus(spent) -> multiplier`.
  - **Rolls.**
    - `W.fits(skill_id, group) -> bool`.
    - `W.roll_skill(group, named) -> id`, where `named` true forces a named skill.
    - `W.roll_attunement() -> id`.
  - **Bounty hook.** `W.STONE_POOLS[kind .. ":" .. id] = { types = { creature types }, text = "…" }`,
    by creature type only. `creature.zoneId` is unset in this DB, so zones are not used.
- Install the on-roll hook: `rw_weapon_traits_on_roll.weapon_skills = function(player, item,
  row, origin)`. It sets `row.skill` and `row.attunement` for a grouped weapon.
  - It uses `named = true` when `W.recent_promoted_kill[player low]` is within 120 s; Task 4 fills
    that table.

- [ ] **Step 1: Write the failing tests** in `weapon_skills_test.lua`. Use the movesets test's
  mock style: stubs for `PrintInfo`, `RegisterPlayerEvent`, `CreateLuaEvent`, `CharDBQuery` and
  `WorldDBQuery`, plus a stub player with `GetLevel` and `GetStat(i)`.

```lua
assert(W.expected_stat(80) == 740)
assert(W.skill_cost(900, 80) == 72 + 1 + 16)           -- 89
assert(W.skill_cost(0, 1) == 1)
assert(math.abs(W.mana_bonus(1617) - 1.1617) < 1e-9)
-- level 80, Int 0: flat 30 % arcane; Int 1110 (ratio 1.5): capped 45 %
local p = player{ level = 80, stats = { [3] = 0 } }
local m, share, school = W.attune_split(p, 4); assert(m == 1 and share == 0.30 and school == 6)
p = player{ level = 80, stats = { [3] = 1110 } }
m, share = W.attune_split(p, 4); assert(math.abs(share - 0.45) < 1e-9)
p = player{ level = 80, stats = { [0] = 740 } }
m, share, school = W.attune_split(p, 1); assert(math.abs(m - 1.10) < 1e-9 and share == 0 and school == nil)
m = W.attune_split(p, 0); assert(m == 1)
assert(W.fits(2, "blades-2h") and not W.fits(2, "dagger"))
for _ = 1, 200 do local id = W.roll_skill("dagger", false); assert(W.fits(id, "dagger")) end
for _ = 1, 50 do assert(W.SKILLS[W.roll_skill("poles", true)].kind == "named") end
for id, a in pairs(W.ATTUNEMENTS) do assert(type(a.stats) == "table") end
-- on-roll hook sets both columns on a grouped weapon
local row = { skill = 0, attunement = 0 }
rw_weapon_traits_on_roll.weapon_skills(p, item{ group = "poles" }, row, 0)
assert(row.skill > 0 and W.fits(row.skill, "poles"))
```

- [ ] **Step 2: Run it and make sure it fails.**
  `cd integrations/ale/audit && python run_lua_test.py weapon_skills_test.lua ../rustwrath_weapon_skills.lua </dev/null`.
  Expected: FAIL, because the script is missing.
- [ ] **Step 3: Implement the tables and functions** named above. Write a header comment in the
  style of the movesets script, with the design link and the globals.
- [ ] **Step 4: Run the test and make sure it passes.** Expected: PASS.
- [ ] **Step 5: Commit** with the message "Weapon skills: data, formulas and rolls".

### Task 2: Attunement split in the Souls hit path

**Files:**
- Modify: `integrations/ale/rustwrath_souls.lua`. The per-unit body of `on_hit` (about
  1560–1625) becomes `land_attack`.
- Test: `integrations/ale/audit/souls_attune_test.lua`. Load both scripts: souls first, then
  weapon skills.

**Interfaces:**
- **Consumes:** `W.attune_split` and `W.ATTUNEMENTS` (Task 1). `rw_weapon_traits(guid)`, absent
  in a test with no movesets script, means no attunement.
- **Produces:**
  - `land_attack(player, state, unit, attack, opts) -> dealt, crit`, local in `rustwrath_souls.lua`.
    `opts` is `{ off, bash, procs, native, share, stance_mv, riposte, skill }`.
  - The split itself:
    1. The weapon row is the hand's item (`opts.off` → `SLOT_OFFHAND`). A bash never splits.
    2. `phys = attack * phys_mult * (1 - share)` goes through `defended` and the existing
       delivery.
    3. `elem = attack * share` goes through `player:DealDamage(unit, floor(elem * cleave share),
       false, school)`, and is doubled when the physical part crit.
    4. The stance cost uses the unsplit attack, as today.
  - `RUSTWRATH_SOULS.status_hit(player, unit, attunement_id)` and the blood and poison counters,
    in `W`, called after each landed hit:
    - The counters live in `W.status[unit guid key] = { blood, poison, at }`.
    - Blood bursts with physical `DealDamage(unit, n, true)`.
    - Poison starts a Lua tick event that does 10 nature ticks over 10 s
      (`CreateLuaEvent(..., 1000, 10)`) through `DealDamage(unit, n, false, 3)`.
- The existing trace line gains ` + %d school %d` when it splits.

- [ ] **Step 1: Write the failing tests.** Use `souls_dummy_test.lua`'s mock world, with a fake
  `rw_weapon_traits` returning `attunement = 6` (fire) for the main-hand guid and `4` for the
  off-hand guid. Send `HIT\t100\t<guid>\t1` and `HIT\t100\t<guid>\t1\toff`.

```lua
-- main hand fire: one physical delivery (CastCustomSpell or DealDamage(.., true)) and one DealDamage(.., false, 2)
assert(count(DEALT, function(d) return d.school == 2 end) == 1)
-- the fire part is ~30 % of the pre-armour attack, untouched by armour: target armour 5000 changes only the physical part
-- off hand uses its own row: an arcane part, school 6
assert(count(DEALT, function(d) return d.school == 6 end) == 1)
-- shield bash (shield in off hand, `off`): no school damage at all
-- a fully resisting target (DealDamage returns 0) still takes the physical part and no error is raised
-- blood (attunement 9): the 6th HIT on the same unit produces one extra physical DealDamage, capped at 3 x weapon_mean
```

- [ ] **Step 2: Run it and make sure it fails.**
  `python run_lua_test.py souls_attune_test.lua ../rustwrath_souls.lua </dev/null`. The test
  `dofile`s `../rustwrath_weapon_skills.lua` itself. Expected: FAIL.
- [ ] **Step 3: Implement it.** Extract `land_attack` from `on_hit` without changing behaviour
  when there is no attunement: `souls_dummy_test.lua` must still pass unchanged. Then add the
  split and the call to `status_hit`.
- [ ] **Step 4: Run both `souls_attune_test.lua` and `souls_dummy_test.lua`.** Expected: PASS.
- [ ] **Step 5: Commit** with the message "Souls: attunements split hits before defences".

### Task 3: Skill verbs, mana, cooldowns and effects

**Files:**
- Modify: `integrations/ale/rustwrath_souls.lua`:
  - `on_addon` gets the verbs `SKILL_START` and `SKILL_HIT`;
  - the protocol header comment;
  - `RUSTWRATH_SOULS.land_attack` exported for `W`.
- Modify: `integrations/ale/rustwrath_weapon_skills.lua` (`W.on_start`, `W.on_hit`, buffs).
- Test: `integrations/ale/audit/weapon_skills_play_test.lua`.

**Interfaces:**
- **Wire, client → server:**
  - `SKILL_START\t<skill id>\t<main|off>`
  - `SKILL_HIT\t<skill id>\t<guid,guid,…>\t<hands 1|2>`
- **Wire, server → client:**
  - `SKILL\t<id>\tOK\t<cd ms>`
  - `SKILL\t<id>\tNO\t<mana|cooldown|weapon|busy>`
  - On NO it also calls `player:SendNotification("Not enough mana")` (or the matching text).
- **`W.on_start(player, state, fields)`:**
  1. Checks that the hand item's `rw_weapon_traits(guid).skill == id`.
  2. Checks the cooldown in `W.cooldowns[player low][id]`. It is per skill and survives weapon
     swaps.
  3. Checks and spends the mana by the cost formula, and stores
     `state.skill = { id, guid, hand, spent, at, hit = false }`.
  4. Buff skills apply at once:
     - **Bulwark:** `RUSTWRATH_SOULS.modify(player, "guard", 50, ms)` and `"poise", 150`, plus
       `send_aura`.
     - **War Cry and Sacred Blade:** they set `W.buffs[player low] = { until, … }`, which
       `land_attack` reads (damage and stance multipliers; the holy share and heal per hit).
- **`W.on_hit(player, state, fields)`:**
  - It accepts one hit per `state.skill`, within `clip time + 1500 ms` of the start. The same id
    and hand item guid must still be held.
  - Targets: the reported guids that are within `melee_reach + 1.5` yd and inside the skill's
    arc. Area skills add the unfriendly units within `area.radius` and `arc_deg` themselves.
  - The attack is `weapon_roll × skill.mv × grip × W.mana_bonus(spent)`, through `land_attack`
    with `opts.skill = skill`.
  - Shares come from `shares(units, c)` with the weapon's cleave c and no cap for area skills.
  - The skill element: `elem2 = roll × skill.mv × element.share`, as its own school damage.
    - Burn: a 6 s Lua DoT at 10 % of `elem2` per second.
    - Slow: stock aura `31589` (builder may pick another slow) for `slow_ms`.
  - Stance damage multiplies by `skill.stance`.
  - Earthshaker knocks down on a broken stance through the existing `break_stance`.

- [ ] **Step 1: Write the failing tests.**

```lua
-- free when max mana 0; costs 89 at max 900 lvl 80 and replies SKILL 1 OK 8000
send("SKILL_START\t1\tmain"); assert(last_reply() == "SKILL\t1\tOK\t8000"); assert(POWER0 == 900 - 89)
-- second start inside the cooldown: SKILL 1 NO cooldown, no spend
-- not enough mana (power 10): NO mana, no spend, no state.skill
-- weapon's skill is 2, START 1: NO weapon
-- SKILL_HIT accepted once: a second SKILL_HIT for the same start lands nothing
-- SKILL_HIT after swapping the main-hand item (guid changed): lands nothing
-- a guid 30 yd away in the SKILL_HIT list is dropped; Whirlwind (area 5 yd, 360) adds an unreported unit at 3 yd behind
-- the hit's damage is roll x 1.6 x mana_bonus for Leaping Strike (mock roll fixed)
-- War Cry: a following plain HIT lands x1.15
```

- [ ] **Step 2: Run it and make sure it fails.**
  `python run_lua_test.py weapon_skills_play_test.lua ../rustwrath_souls.lua </dev/null`.
  Expected: FAIL.
- [ ] **Step 3: Implement it** as specified. `on_addon` routes the verbs only when
  `RUSTWRATH_WEAPON_SKILLS` exists (`pcall`, traced on failure).
- [ ] **Step 4: Run the new test plus `souls_attune_test.lua` and `souls_dummy_test.lua`.**
  Expected: PASS.
- [ ] **Step 5: Commit** with the message "Souls: weapon skills on SKILL_START/SKILL_HIT".

### Task 4: Catalog rows, promoted-kill tracking, named drops

**Files:**
- Modify: `integrations/ale/rustwrath_weapon_skills.lua`.
- Test: extend `weapon_skills_test.lua`.

**Interfaces:**
- **`W.send_catalog(player)`**, on login and on level up (events 3 and 13). For each skill it
  calls `rw_native_send_row(player, "weapon_skill", id, { {"name"}, {"clip"}, {"cd"}, {"desc"},
  {"kind"}, {"pose"} })`, where `pose=1` marks a buff skill with no hit window. For each
  attunement, `"weapon_attunement"` with `{ {"name"}, {"desc"} }`.
- **`KILL_CREATURE` (7):**
  - If the killed creature is promoted (`B.promoted[ck]` or `B.killed(ck)`), it sets
    `W.recent_promoted_kill[low] = os.time()`.
  - Drops: an elite (`IsElite`) drops a named stone with 4 % chance, a promoted creature 25 %.
    The stone comes from the pool entries whose `types` contain `killed:GetCreatureType()`,
    through `W.give_named_stone(player, kind, id)`.
- **`W.give_named_stone(player, kind, id) -> item|nil`** adds 861012 or 861013 and writes its
  row (`moveset=''`, `skill` or `attunement` set). The item guid comes from
  `player:AddItem(...)`'s return.
- **Backfill.** Rows the movesets script saved before this script existed have `skill = 0`. On
  login (after the movesets login handler) and on equip, any grouped weapon whose row has
  `moveset ~= ''` and `skill == 0` rolls a skill and an attunement, is saved, and is resent.
  `skill == 0` on a grouped weapon means "not rolled yet"; a rolled weapon always has a skill.

- [ ] **Step 1: Write the failing tests.**
  - Login sends 13 `weapon_skill` rows and 11 `weapon_attunement` rows.
  - A promoted kill with `math.random` stubbed to 0 gives one 861012 or 861013, with a REPLACE
    for its guid where `moveset ''`.
  - The on-roll hook within 120 s of that kill gives a named skill.
- [ ] **Step 2: Run it and make sure it fails.** Expected: FAIL.
- [ ] **Step 3: Implement it.**
- [ ] **Step 4: Run it and make sure it passes.** Expected: PASS.
- [ ] **Step 5: Commit** with the message "Weapon skills: catalog rows and named stone drops".

### Task 5: Stone items, their use menu and vendors

**Files:**
- Modify: `integrations/ale/rustwrath_weapon_skills.lua`.
- Test: extend `weapon_skills_test.lua`.

**Interfaces:**
- **`ensure_items()`** inserts and live-loads 861010–861013, as `ensure_stone` does in the
  movesets script:
  - use spell 18282, display 6851 or similar;
  - stackable 20 for common stones, 1 for named ones;
  - prices: 861010 sells for 50000 copper, 861011 for 20000;
  - it runs from `CreateLuaEvent(…, 1000, 1)`;
  - it registers `ITEM_ON_USE` for all four, returning false;
  - the commons go on weapon merchants through the movesets vendor query.
- **`W.open_stone(player, item)`:** the gossip menu is 920720.
  1. Pick the hand. Only hands whose item has a group are listed.
  2. A common stone lists `W.fits` options of its kind. A named stone goes straight to confirm,
     showing its id.
  3. Confirm checks again that the stone is still in the bags (by guid) and that the weapon is
     still in that hand.
     - It removes that exact stone item (`player:RemoveItem(item, 1)` on the item object), writes
       the weapon row's column, and deletes the stone's row.
     - It calls `rw_weapon_traits_send` and announces "now carries …".
  - A named skill stone on a weapon whose group doesn't fit is refused, and the stone is not
    spent.

- [ ] **Step 1: Write the failing tests.**
  - Using 861010 with a dagger in the main hand lists exactly the common skills that fit
    `dagger` (1, 3, 4, 5).
  - Confirming sets `skill` and removes one stone.
  - Using 861012 (row: `skill = 7`, Frost Lunge) on a `blunt-2h` weapon refuses, and the stone
    stays.
  - Using a stone with empty hands shows only Close and spends nothing.
  - Two items are added to each vendor list.
- [ ] **Step 2: Run it and make sure it fails.** Expected: FAIL.
- [ ] **Step 3: Implement it.**
- [ ] **Step 4: Run it and make sure it passes.** Expected: PASS.
- [ ] **Step 5: Commit** with the message "Weapon skills: stones, their menu and vendors".

### Task 6: Stone-lore NPC and leads

**Files:**
- Modify: `integrations/ale/rustwrath_weapon_skills.lua`.
- Modify: `integrations/ale/rustwrath_souls_bounties.lua`, which exports
  `RUSTWRATH_SOULS_BOUNTIES.post_lead` and pays a lead's stone.
- Test: extend `weapon_skills_test.lua` and `souls_bounties_test.lua`.

**Interfaces:**
- **The NPC** is a stock humanoid with no gossip or script of its own (builder picks the entry).
  It is spawned once with save (`PerformIngameSpawn(1, entry, map, 0, x, y, z, o, true)`), 4 yd
  beside each bounty board innkeeper in `K.BOARD_INNKEEPERS`. It skips any spot that already has
  one within 6 yd. Its gossip menu is 920721, `RegisterCreatureGossipEvent(entry, 1/2, …)`.
- **Menu:**
  - **"Ask about a stone":** a list of the named skills and attunements. Each shows its pool
    text ("carried by beasts and humanoids") and an option "Post a lead (fee)". The fee is
    `level² × 20` copper.
  - **"Extract stones from a weapon":** bag weapons with a row and a nonzero skill or
    attunement, then a confirm. It destroys the weapon (`player:RemoveItem(item, 1)`), calls
    `W.give_named_stone` for each nonzero column, and deletes the weapon's row.
  - **"Buy a Common Skill Stone (5 g)"** and **"Buy a Common Attunement Stone (2 g)"**.
- **`RUSTWRATH_SOULS_BOUNTIES.post_lead(player, { types = {...}, stone = "skill:7" }) -> ok, why`**:
  1. It runs the `make_postings` query on the player's map, at the player's level band, adding
     `ct.type IN (types)`. It takes the first candidate as an elite posting with its rolled
     affixes.
  2. It stores the posting through `take` with `b.stone`. `rw_souls_bounty` gets a
     `stone varchar(16) NOT NULL DEFAULT ''` column, through a guarded ALTER.
  3. It allows one lead at a time (`b.stone ~= ''`), outside the two-bounty cap.
  4. On pay, if `b.stone ~= ''`, it calls `RUSTWRATH_WEAPON_SKILLS.give_named_stone(player,
     kind, id)` instead of the catalyst.

- [ ] **Step 1: Write the failing tests.**
  - The NPC spawns once per innkeeper, and a reload spawns no second one.
  - Extracting a weapon with `skill = 9`, `attunement = 6` removes it and gives one 861012 row
    (`skill = 9`) and one 861013 row (`attunement = 6`).
  - Extracting with both columns 0 isn't offered.
  - `post_lead` with `types {1}` queries `ct.type IN (1)` and stores `stone = 'skill:9'`.
  - Paying that bounty gives the stone and no catalyst.
  - A second lead is refused.
- [ ] **Step 2: Run both tests and make sure they fail.** Expected: FAIL.
- [ ] **Step 3: Implement it.**
- [ ] **Step 4: Run both tests plus `souls_bosses_test.lua`.** Expected: PASS.
- [ ] **Step 5: Commit** with the message "Weapon skills: stone-lore NPC, extraction and leads".

### Task 7: Client catalog rows and tooltip lines

**Files:**
- Create: `crates/benilla-app/src/weapon_skills.rs`, declared in `lib.rs` as
  `pub mod weapon_skills;`. It is pub so `benilla-souls` can read it.
- Modify: `crates/benilla-app/src/server_rows.rs`, which gains the arms `"weapon_skill"` and
  `"weapon_attunement"`.
- Modify: `crates/benilla-app/src/ui_char.rs:528` and `crates/benilla-app/src/ui_items/feed.rs:977`,
  which push `weapon_skills::tooltip_lines(guid)` after the moveset line.

**Interfaces:**
- `pub struct SkillInfo { pub id: u32, pub name: String, pub clip: String, pub cd_ms: u32, pub desc: String, pub pose: bool }`.
  It is a static `Mutex<BTreeMap<u32, SkillInfo>>`, and the same holds for attunement names.
- `pub fn skill(id: u32) -> Option<SkillInfo>`.
- `pub fn held_skill(hand_off: bool) -> Option<SkillInfo>`. It reads
  `weapon_traits::wielded()` and `traits(guid).fields["skill"]`.
- `pub(crate) fn tooltip_lines(guid: u64) -> Vec<String>`, giving `["Skill: Flame Slash",
  "Attunement: Fire"]`. Stones with `moveset=''` show these too.
- `pub fn skill_cost(max_mana: u32, level: u32) -> u32`, the same formula as the server.

- [ ] **Step 1: Write the failing unit tests** in `weapon_skills.rs`:
  - a `weapon_skill` row stores name, clip and cd;
  - `tooltip_lines` for a traits row `skill=6 attunement=6` is
    `["Skill: Flame Slash", "Attunement: Fire"]`;
  - an unknown id shows no line;
  - `skill_cost(900, 80) == 89` and `skill_cost(0, 1) == 1`.
  - Also add one `server_rows.rs` test that the `weapon_skill` row is taken.
- [ ] **Step 2: Commit.** No Cargo here: CI runs these at the final push, and rust-analyzer
  diagnostics are read if available. Use the message "Client: weapon skill catalog and tooltip
  lines".

### Task 8: Client skill key, protocol and HUD chip

**Files:**
- Modify: `crates/benilla-souls/src/input.rs`, the press chain near the heavy and parry branches.
- Modify: `crates/benilla-souls/src/targets.rs:455-467`, so a skill's hits report `SKILL_HIT`.
- Modify: `crates/benilla-souls/src/server.rs`, which gains `report_skill_start`,
  `report_skill_hit` and the `SKILL` inbound.
- Modify: `crates/benilla-souls/src/controls.rs` or `benilla-app/src/souls/config.rs`'s claim
  list, so the skill key is claimed.
- Modify: `crates/benilla-souls/src/hud.rs`, which gets the skill chip.

**Interfaces:**
- **Live vars:**
  - `"souls.skill.active"`: `(skill_id: u32, action_id: u32, started_at: f32, reported: bool)`.
  - `"souls.skill.cooldown"`: `BTreeMap`-free `Vec<(u32, f32)>`, holding the skill id and the
    app second it ends.
  - `"souls.skill.refused_at"`: `f32`.
- **The press:**
  1. When `config.live_key("skill", SoulsKey::Mouse(MouseButton::Back))` is just pressed, melee,
     not mounted and idle, it reads `weapon_skills::held_skill(kit.off_in_both_hands())`.
  2. If the skill is on cooldown, or `max mana > 0 && mana < skill_cost`, it sets `refused_at`,
     and nothing else happens.
  3. Otherwise `kit_row(kit, clip).or(kit_row(kit, "Heavy1"))` becomes the request. It sends
     `SKILL_START\t<id>\t<main|off>` and sets `active`.
  4. A pose-only skill (`SkillInfo.pose`) plays the clip and sends no hit.
- **The hit:** in `targets.rs`, while the running action id equals `active.action_id` and
  `!reported`, it calls `link.report_skill_hit(id, &guids, two_handing)` instead of
  `report_hit` and sets `reported`.
- **Replies:** `SKILL\t<id>\tOK\t<cd>` sets the cooldown to `now + cd / 1000`.
  `SKILL\t<id>\tNO\t…` sets `refused_at` and clears `active`. The clip plays on, and the server
  lands nothing.
- **The HUD chip:** a 14 px square at the right end of the stamina bar.
  - Its fill is grey for the remaining cooldown fraction, blue when ready, and red for 0.4 s
    after `refused_at`, or while mana is short.
  - It is hidden with no held skill.
  - It is spawned lazily from `drive_hud` if missing, so there is no new startup system.

- [ ] **Step 1: Write the failing unit tests.**
  - `server.rs`: `report_skill_start(6, Hand::Main)` queues `"SKILL_START\t6\tmain"`, and
    `report_skill_hit(6, &[42, 7], true)` queues `"SKILL_HIT\t6\t42,7\t2"`.
  - The inbound parse of `"SKILL\t6\tOK\t12000"` and of `"SKILL\t6\tNO\tmana"`.
  - A pure helper `skill_ready(now, cooldown_end, mana, max, cost) -> Result<(), Refusal>`
    covers: on cooldown, short of mana, `max == 0` is free, and ready.
- [ ] **Step 2: Implement it**, and add the `skill = "Mouse4"` example to the `[live]` doc
  comment in `config.rs`.
- [ ] **Step 3: Commit** with the message "Souls client: weapon skill key, SKILL protocol and HUD
  chip".

### Task 9: Docs, live install, land

**Files:**
- Modify: `docs/architecture/souls-er-combat-roadmap.md`, which gets a row "Weapon skills and
  attunements" with its status.
- Modify: the spec's status line, which becomes "built 2026-12-09".
- Copy `rustwrath_weapon_skills.lua`, `rustwrath_souls.lua` and `rustwrath_souls_bounties.lua`
  into `D:\Projects\wow\server\WM_BridgeLab\run\lua_scripts`. ALE reloads them live, with no
  restart. Then check `run\Server.log` for the `[weapon skills] loaded` line and no Lua errors.

- [ ] **Step 1:** Run every Lua test touched (`weapon_skills_test`, `weapon_skills_play_test`,
  `souls_attune_test`, `souls_dummy_test`, `souls_bounties_test`, `souls_bosses_test`,
  `weapon_movesets_test`). Expected: all PASS.
- [ ] **Step 2:** Update the docs and commit.
- [ ] **Step 3:** `git fetch && git merge origin/main` once, rerun the Lua tests, then
  `git push origin HEAD:main`. Read that one CI run.
- [ ] **Step 4:** Copy the scripts live and check the log.
