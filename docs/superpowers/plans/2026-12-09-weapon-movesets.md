# Weapon Movesets Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** every melee weapon carries a server-stored Souls moveset type and per-slot move picks,
rolled on acquisition, changed with a Moveset Stone, and swung by the client.

**Architecture:** one ALE script owns `rw_weapon_traits`, rolls, the stone item and its gossip
menu, and sends `RWROW weapon_traits` rows. The client keeps those rows in a session static,
reads `kits/moveset-{key}-{one|two}.kit` for a wielded item's type and swaps slot contents by
move name. `import-kits.ps1` generates the moveset kits from a new CSV.

**Tech Stack:** ALE Lua 5.x (tests through lupa, `integrations/ale/audit/run_lua_test.py`), Rust/Bevy
client (`benilla-app`), PowerShell import script.

**Spec:** `docs/superpowers/specs/2026-12-09-weapon-movesets-design.md`

## Global Constraints

- ALE only on the server; no C++; no server restart (the stone item loads live through
  `rw_native_apply("item_template", entry)`, as `rustwrath_test_crate.lua` does).
- No Cargo runs and no client launch; rust-analyzer diagnostics and CI on the final push are the
  compile check. Lua tests: `python run_lua_test.py <test> <script> </dev/null` from
  `integrations/ale/audit`.
- No game data committed (kits and `extracted.rs` stay local).
- `moveset = ''` rows belong to other systems: never rolled over, no kit lookup, no tooltip line.
- Type keys (kebab case) and group keys exactly as sent to weapon-skills: blades-1h, blades-2h,
  poles, blunt-2h, fists, dagger, axe-1h, axe-2h, mace-1h, held-offhand.
- Stone item entry 861000 "Moveset Stone", use spell 18282 (Dummy Spell; the script returns false
  so nothing is cast).

## Review Focus

- A row arriving after the weapon is already equipped (login order): the client must reload the
  kit. Test: a traits row for the wielded guid sets the changed flag.
- A pick naming a move the held grip's kit lacks: the slot keeps the kit's own move. Test in
  `weapon_traits.rs`.
- A stone used with no weapon in the chosen hand, or the item moved/destroyed while the menu is
  open: the menu refuses and the stone is not used up. Lua test.
- Script reload (ALE live reload) must not add the stone to vendors twice. Lua test counts
  `VendorRemoveItem` before `AddVendorItem`.
- Items with an existing row are never rerolled by login, loot, equip or store. Lua test.

---

### Task 1: Server script — table, rules, rolls, rows

**Files:**
- Create: `integrations/ale/rustwrath_weapon_movesets.lua`
- Test: `integrations/ale/audit/weapon_movesets_test.lua`

**Interfaces (globals, as promised to weapon-skills):**
- `rw_weapon_group(item) -> group_key|nil`
- `rw_weapon_traits(guid) -> row|nil` (`{item_guid, moveset, moves, origin, skill, attunement}`)
- `rw_weapon_traits_send(player, item)`
- `rw_weapon_traits_extra_fields[name] = fn(guid) -> {{key, value}, ...}`
- `rw_weapon_traits_on_roll[name] = fn(player, item, row, origin)` (called before the INSERT)
- `RUSTWRATH_WEAPON_MOVESETS = { pick_type = fn(group, name, delay, entry, quality, crafted), GROUPS, SLOTS }` for tests and the stone.

- [ ] Test: `pick_type` — blue "Glaive of X" polearm → halberd; blue 1h sword delay 1600 no
  keyword → rapier; blue 2h mace delay 3700 → colossal-weapon; blue dagger → dagger; blue 1h
  mace "Morning Star" → flail; green polearm "Scythe" pool contains reaper, plain green polearm
  pool never yields reaper over 200 seeded rolls; staff group is poles.
- [ ] Test: login sweep rolls an unrolled weapon once (INSERT seen once), sends a
  `weapon_traits` row for it and for an existing `moveset=''` row, and a second sweep inserts
  nothing; an on-roll hook's `row.skill = 5` lands in the INSERT.
- [ ] Test: load runs CREATE TABLE with `skill`/`attunement` and the orphan DELETE.
- [ ] Implement; run `python run_lua_test.py weapon_movesets_test.lua ../rustwrath_weapon_movesets.lua </dev/null` → all pass.
- [ ] Commit.

Events: login (3) sweep worn/bags/backpack/bank/bank bags; loot (32) roll; create (52) roll as
crafted; equip (29) ensure + send; store new item (53) ensure + send. Speed rule reads
`item_template.delay` once per entry (cached).

### Task 2: Server — Moveset Stone

**Files:** same script and test.

- [ ] Test: `.moveset` opens the menu; choosing hand → type → slot → move, then Confirm,
  UPDATEs the row with `origin=2` and the picks string (`Light2:Light4,Heavy1:Heavy2`), removes
  one stone, resends the row. Cancel removes nothing. No weapon in that hand: refused, stone kept.
  Staves list no heavy slots. A dagger offers only `dagger`.
- [ ] Test: reload calls `VendorRemoveItem` before each `AddVendorItem`.
- [ ] Implement: item 861000 ensured live; `RegisterItemEvent(861000, 2, ...)` opens the menu;
  player gossip menu id 920710; drop on kill (3% elite, 25% promoted via
  `RUSTWRATH_SOULS_BOSSES.killed`/`promoted`); vendor on capital weapon merchants (zone ids
  1519 1537 1657 1637 1638 1497 3557 3487 3703 4395, subname LIKE '%Weapon%', npcflag & 128).
- [ ] Run tests → pass. Commit.

### Task 3: Client — traits store, kit picks, kit selection, tooltip

**Files:**
- Create: `crates/benilla-app/src/weapon_traits.rs`
- Modify: `crates/benilla-app/src/lib.rs` (module), `server_rows.rs` (`weapon_traits` arm),
  `combat_kit.rs` (`read_kit`, `read_off_kit`, `select_player_kit`, held-offhand row),
  `ui_char.rs` and `ui_items/feed.rs` (tooltip line), `scripts/combat-kits.csv` (`253,held,Torch,one`).

**Interfaces:**
- `pub(crate) struct WeaponTraits { moveset: String, moves: Vec<(String, String)>, fields: BTreeMap<String,String> }`
- `pub(crate) fn set_traits(guid: u32, t: WeaponTraits)`; `pub(crate) fn traits(guid: u64) -> Option<WeaponTraits>`
- `pub(crate) fn take_changed() -> bool`
- `pub(crate) fn moveset_kit_name(key: &str, both: bool) -> String` → `moveset-{key}-{one|two}.kit`
- `pub(crate) fn apply_picks(kit: Kit, moves: &[(String, String)]) -> Kit`
- `pub(crate) fn tooltip_line(guid: u64) -> Option<String>` → `Moveset: Rapier[ (custom)]`

- [ ] Tests in `weapon_traits.rs`: parse `moves=Light2:Light4,Heavy1:Heavy2`; `apply_picks`
  keeps slot id/name/links and takes source timing/hits/source clip; Heavy1=Heavy2 also swaps
  Heavy1Charge from Heavy2Charge; a missing source leaves the slot; `moveset=''` gives no kit
  name and no tooltip line.
- [ ] Test in `server_rows.rs`: a `weapon_traits` row stores the traits and sets the changed flag.
- [ ] Implement; check rust-analyzer diagnostics on touched files are clean. Commit.

### Task 4: Kit import

**Files:** Create `scripts/combat-movesets.csv`; modify `scripts/import-kits.ps1`.

- [ ] CSV `key,weapon` for all 23 types (Torch included).
- [ ] Script imports `moveset-{key}-one.kit` (`--grip one --off-hand`) and `moveset-{key}-two.kit`
  per row; a failure warns and continues.
- [ ] Commit.

### Task 5: Land

- [ ] Merge `origin/main` once, rerun the Lua test, push `HEAD:main` once, read the CI run.
- [ ] Message weapon-skills and catalysts-spells with the final names; list owner steps.
