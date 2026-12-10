# Weapon skills and attunements (Souls mode)

Design, 2026-12-09; built 2026-12-10. Elden Ring's Ashes of War and affinities, for RustWrath's Souls mode. One of
four sibling threads from the 2026-12-09 brainstorm. The others are mana for every class, weapon
movesets, and catalysts and staff spell slots.

## Intent

Each weapon becomes a build choice, not just a damage number. A weapon carries one **skill**: a
special move on its own key that costs mana. It also carries one **attunement**, which changes
what its hits are made of: more physical, or part fire, cold, lightning and so on, or hits that
build up bleed or poison. Both come with the weapon when it drops or is crafted. Stones change
them. Finding a rare stone, or farming the creature that carries one, is a reward in itself.

## Goals

- Every dropped or crafted weapon in a moveset group rolls one skill that suits the group, and
  one attunement.
- Skills: a Souls key, a mana check and cost, a server cooldown, and the skill shown in the
  tooltip and on the Souls HUD.
- Attunements change how damage is made, **before** defences. The physical part goes through
  armour. The elemental part skips armour and goes through the target's resistance. A magic
  weapon really does more to a plated target, and less to one that resists its school.
- Stones:
  - The **Common Skill Stone** and **Common Attunement Stone** are sold by a vendor. Using one
    opens a picker of every common option that fits the weapon.
  - **Named stones** (rare skills, and the elemental, blood and poison attunements) drop from
    promoted creatures and bosses.
  - Stones are **used up**. Applying one replaces what the weapon had.
- A **stone-lore NPC** in towns tells you where each named stone can be farmed. The NPC can also
  destroy a weapon to extract stones of its skill and attunement.
- Everything server-side is live ALE Lua, with no C++ and no restart.

## Non-goals

- Real Elden Ring skill animations (since added:
  [Ash of War animations](2026-12-10-ash-of-war-animations-design.md)). The first skills reuse kit clips that already exist, and a
  real import comes later.
- Status buildup bars. Blood and poison use a simple hit counter, and bars are parked in
  `docs/backlog/later.md`.
- An Elden Ring-style collection of learned skills (rejected: stones are used up).
- Skills on bows, guns, crossbows, wands, thrown weapons and fishing poles. These are in no
  moveset group.

## Anti-goals

These would be failures even if everything technically worked:

- An element that only splits the number after armour, which would be cosmetic (owner).
- Martial classes priced out of skills at high level by mana costs (owner). Costs grow slowly.
- A client that decides a skill's damage or bypasses mana or the cooldown. The server lands
  everything.
- A weapon whose skill or attunement changes by itself (on relog, mail or bank).

## Constraints

- Server: ALE only (`integrations/ale`, live-reloaded). The live worldserver.exe has no S01
  item affix store, so nothing here uses `Item:AddAffix`.
- Storage: the characters DB table `rw_weapon_traits` of the weapon-movesets session, keyed by
  `item_guid`. That session's `CREATE` already has `skill smallint unsigned` and
  `attunement tinyint unsigned` (0 means none), plus a guarded `ALTER` for an existing table.
  There is no second table.
- New `item_template` rows load only at server start, so stones reuse stock items, as the
  Enchant Bottle and the moveset stone do.
- Mana (mana-for-all session): power type 0. Always pass the type:
  `GetPower(0)`, `GetMaxPower(0)`, `ModifyPower(-cost, 0)`. Until that change is deployed,
  martial classes have `GetMaxPower(0) == 0`. In that case skills are **free** but still on
  cooldown *(my call: they can be played before the mana module is deployed)*.
- Client: code written for live patching (`benilla_app::live`). New settings go in `[live]`,
  with no new resource fields or systems. No Cargo and no client launch by agents.
- Staves: the catalysts session uses a staff's attunement as its catalyst type (which stat scales
  spell power). Attunement ids are therefore one shared list, defined here.

## Approaches

**Skills.**

1. **A new Souls message, server-run** (chosen by the owner). The skill key plays a reused clip,
   and the client sends `SKILL` on the RWSOULS channel. The server checks the skill, mana and
   cooldown, spends the mana, lands the effect and answers with the cooldown. Everything is in
   Lua next to the hit code, reloads live, and needs only a small client change.
2. Each skill as a live `spell_dbc` row. This gives native cooldowns, cost and an icon, but it
   runs beside the Souls hit window and drifts from it, and every tuning change needs a new
   spell id. Rejected.
3. Client-decided skills. Breaks the "server lands damage" rule. Rejected.

**Attunements.** One sensible way: a table in the server's hit path, applied at the roll split,
before armour. Each elemental share goes out as its own school damage.

**Stone items.** One stock item per stone kind. Whether a stone is named or common is set by its
own `rw_weapon_traits` row, keyed by the stone's item guid:

- **No row:** a common stone, which opens the picker.
- **A row with `skill` or `attunement` set:** a named stone of exactly that.

So a stone kind needs only two stock items in all, and the tooltip comes for free through the
same `weapon_traits` row. The alternative was one stock item per named stone. That needs about
20 stock items that look right, and a reload can't add new ones. Rejected.

## Attunements

The ids are shared with the catalysts session.

| id | Attunement | What changes | Scales with |
|---|---|---|---|
| 0 | Standard | nothing (the stock hit) | n/a |
| 1 | Heavy | physical ×(1 + up to 0.10) | Strength |
| 2 | Keen | physical ×(1 + up to 0.10) | Agility |
| 3 | Quality | physical ×(1 + up to 0.05 + up to 0.05) | Strength + Agility |
| 4 | Magic | 30 % → Arcane | Intellect |
| 5 | Cold | 30 % → Frost | Intellect |
| 6 | Fire | 30 % → Fire | Spirit |
| 7 | Sacred | 30 % → Holy | Spirit |
| 8 | Lightning | 30 % → Nature | Agility |
| 9 | Blood | physical, plus the blood counter | Spirit |
| 10 | Poison | physical, plus the poison counter | Intellect |

Ids 1–3 are the common stone's picker. Ids 4–10 are named.

**Stat scaling.** `ratio = stat / expected(level)`, where `expected(level) = 20 + level + level²/10`.
This is the wand curve from `crates/benilla-souls/src/ranged.rs`; at level 80 it gives 740.

- **The physical bonuses** (Heavy, Keen, Quality) are `cap × min(ratio, 1)`. Attack power
  already grows with Strength and Agility, so these only tilt the balance.
- **The elemental share** is `0.30 + 0.15 × clamp(ratio − 0.5, 0, 1)`, so 30 % up to 45 %. A
  martial character with little Intellect gets the flat 30 %. Investing in the stat buys up to
  +15 points.
- *(My call: lightning scales with Agility, as Elden Ring's scales with Dexterity. The owner's
  proposal named only Intellect and Spirit; say if lightning should use one of those.)*

**The split.** This is in `on_hit`, before `defended`. The attack value (the roll × motion value
× grip × counter × riposte × sneak × broken) is split into a physical part and an elemental part.

- The **physical part** goes through `defended` (armour and the Elden Ring defence curve) and the
  Souls Strike spell, as today, with its procs.
- The **elemental part** goes through `player:DealDamage(unit, n, false, school)`, where the
  target's resistance and absorbs apply, as the wand bolt's damage does.
- Both parts crit together, on the strike's roll.
- Stance (poise) damage uses the whole attack, as today.
- The rage reward uses the total dealt.
- The off hand uses the off weapon's own attunement.

**Blood and poison** use a per-target hit counter. It is kept in the script's `managed` creature
state for creatures, and in a per-player table for players.

- **Blood:** each hit adds 1. At 6, it bursts for physical damage equal to `0.10 × the target's
  max health`, capped at `3 × expected hit(level)`, and scaled ×(1 + up to 0.25) with Spirit.
  The counter then resets.
- **Poison:** at 5, it applies a 10 s nature DoT totalling the same cap (scaled by Intellect),
  using a live spell row. The counter then resets.
- The counters decay by 1 every 4 s without a hit.
- The client shows nothing new for now. The burst floats as a number.
- *(Numbers are estimates, tuned in play through `K`.)*

## Skills

**How a skill plays.**

1. The client knows the held weapon's skill from the `weapon_traits` row and the skill's
   details from catalog rows (below).
2. The skill key checks the cooldown and the mana the client can see. If either fails, it shows
   a red error line ("Not enough mana", "Not ready yet") and nothing plays.
3. Otherwise the client plays the skill's clip, a kit action by name, and sends
   `SKILL_START <skill id> <hand>`.
4. The server checks that the skill matches the weapon in that hand, the mana and the cooldown.
   - If they pass, it spends the mana, starts the cooldown and answers
     `SKILL <skill id> OK <cooldown ms>`.
   - If they fail, it answers `SKILL <id> NO <mana|cooldown|weapon>`. The client cancels the
     clip if it is still in windup, and shows the reason.
5. The clip's hit window sends `SKILL_HIT <skill id> <guid,guid,…>` instead of `HIT`. The server
   applies the skill's effect to those targets, and to any area it adds itself.
   - The server uses its own catalog motion value; the client sends none.
   - It drops any guid outside the skill's reach and shape, plus slack, as `HIT` checks reach.
   - It accepts one `SKILL_HIT` per started skill, within the clip's length plus slack.
   *(My call, from the review: this keeps the "server lands damage" anti-goal.)*
6. A buff skill has no hit window. The server applies the buff on start.

**Mana cost** (owner, 2026-12-09, set in the mana session) is the same formula for every skill:
`cost = floor(0.08 × max mana) + 1 + floor(level / 5)`.

**Mana power** (owner): each skill hit deals `+ mana spent / 100` percent, applied to the whole
skill hit, element included. The owner wants this negligible for martials and reasonable for
casters:

| Character | Pays | Bonus |
|---|---|---|
| a level 80 martial, about 900 max mana | about 90 | about +0.9 % |
| a level 80 caster, about 20 000 max mana | about 1 617 | about +16 % |

Cooldowns are what limit casters.

**Cooldowns** are per player and per skill, in the server's state, 6–30 s. They survive weapon
swaps, so you can't swap weapons to dodge a cooldown.

**Skill damage** uses the weapon's roll × the skill's motion value, through the attunement split
above. The skill's own element is added on top. This mirrors Elden Ring, where a fire skill on a
cold weapon deals both.

**The first skills.** The clips come from the existing kits: `JumpHeavy`, `Heavy1Charge`,
`Heavy2Charge`, `GuardCounter`, `RollAttack`, `BackstepAttack`, `RunHeavy`. The server makes each
skill distinct. "All melee" means every moveset group.

| id | Skill | Kind | Groups | Clip | Server effect | CD |
|---|---|---|---|---|---|---|
| 1 | Leaping Strike | common | all melee | JumpHeavy | ×1.6 MV, +50 % stance damage | 8 s |
| 2 | Whirlwind | common | blades-2h, poles, axe-2h, blunt-2h | Heavy2Charge | 360° hit within 5 yd, ×1.2 | 10 s |
| 3 | Bulwark | common | all melee | GuardCounter (pose) | 6 s: guard stamina cost 50 %, poise +50 % (the existing `AURA guard/poise`) | 20 s |
| 4 | War Cry | common | all melee | GuardCounter (pose) | 10 s: +15 % damage, heavy hits +25 % stance damage | 25 s |
| 5 | Lunge | common | blades-1h, poles, dagger | RollAttack | ×1.4 MV, counts as a counter hit | 8 s |
| 6 | Flame Slash | named | blades-1h, blades-2h, axes | Heavy1Charge | +100 % of the roll as fire to a 4 yd cone, a 6 s burn | 12 s |
| 7 | Frost Lunge | named | poles, blades-1h | RollAttack | +80 % frost, target slowed 40 % for 4 s | 12 s |
| 8 | Thunder Leap | named | all melee | JumpHeavy | lightning ring of 6 yd on landing, +90 % nature | 14 s |
| 9 | Bloodletting | named | blades, dagger, fists, axes | BackstepAttack | +3 blood counter on each target hit (bursts if full) | 10 s |
| 10 | Sacred Blade | named | all melee | GuardCounter (pose) | 15 s: +20 % of each hit as holy, heals 2 % max health per hit | 30 s |
| 11 | Venom Sweep | named | poles, fists | Heavy2Charge | 360° within 4 yd, +3 poison counter | 12 s |
| 12 | Earthshaker | named | blunt-2h, mace-1h, axe-2h | JumpHeavy | 8 yd ring, ×1.3, +100 % stance damage, knockdown on a broken stance | 16 s |
| 13 | Charging Rush | named | blades-1h, axe-1h, mace-1h, dagger, held-offhand | RunHeavy | ×1.5, stance damage +75 % | 10 s |

- **Group names** are the weapon-movesets keys:
  - `blades-1h`, `blades-2h`, `poles` (staves included), `blunt-2h`, `fists`;
  - and the fixed groups `dagger`, `axe-1h`, `axe-2h`, `mace-1h`, `held-offhand`.
  - "Blades" means both blade groups, "axes" both axe groups, and "all melee" every group.
  - Shields roll nothing. They are armour and have no row.
- A skill's own element is added to the skill hit only, on top of the weapon's attunement split.
  It also skips armour.
- If a kit lacks the named clip, the client falls back to `Heavy1`. *(My call.)*
- A pose-only skill plays `GuardCounter`'s first 0.6 s, as a short "brace" with no hit window.
- On a random drop or craft, common skills roll 95 % of the time and named skills 5 % (owner: extraction is unlimited, so named rolls are rare). A roll only draws skills that fit the
  weapon's group.

## Stones and sources

- **Stone items.** Four stock items: Common Skill Stone, Common Attunement Stone, Skill Stone
  (named) and Attunement Stone (named). The builder picks stock items with a self-cast use spell,
  caught as the moveset stone's is, as one item per kind.
  - The two **named** kinds must be **non-stackable** (stackable 1), since each stone's guid is
    its identity.
  - Common stones may stack. A named stone is the named-kind item
  plus its `rw_weapon_traits` row (`moveset` ''). The weapon-movesets session must tolerate a
  row with an empty moveset. The tooltip reads, for example, "Skill: Flame Slash".
- **Using a stone** opens a gossip menu:
  1. Pick the weapon: main hand or off hand.
  2. For a common stone, pick the option from the ones that fit the weapon.
  3. Confirm. This uses up the stone, saves, and resends the row.
  - Applying a skill that doesn't fit the weapon's group is refused.
  - A staff takes any attunement; the catalysts session defines what it means there.
- **Vendor.** Weaponsmiths in the main cities and starter towns sell both common stones:
  - the Common Skill Stone at `level² × 3` copper equivalent, a flat 5 g *(my call: tune)*;
  - the Common Attunement Stone at 2 g.
  - Done by the script (gossip "Buy stones") rather than vendor rows, which need a restart.
- **Drops.** Promoted creatures (`rustwrath_souls_bosses.lua`) can drop named stones:
  - elite 4 %, boss 25 %;
  - what drops is drawn from the creature's **stone pool** (below).
- **Stone pools.** Each named skill or attunement belongs to one creature family and a zone
  band. Examples: Flame Slash to elementals and humanoids in fire zones, Bloodletting to beasts,
  Venom Sweep to spiders and murlocs, Frost Lunge to undead in cold zones. These live in a
  data table in the script, so the builder fills it from creature families and zones.
- **The stone-lore NPC** is a stock humanoid spawned once with save beside the bounty boards'
  innkeepers, as the wanted board is. Gossip:
  - **Ask about a stone:** pick a named skill or attunement. The NPC says which creatures carry
    it and in which zones near your level. For a fee, it posts a **lead**: a promoted creature of
    that pool, marked on the map, guaranteed to drop that stone. Leads reuse the bounty board's
    posting and promoting code, at most one at a time, for 24 h.
  - **Extract:** pick a weapon in your bags. The weapon is destroyed, after a confirm. You get a
    named Skill Stone of its skill and a named Attunement Stone of its attunement, if either is
    set (Standard gives none). No limit on which weapons (owner, 2026-12-09).
  - **Buy common stones**, the same as the vendor.

## Order with the sibling sessions

- **Weapon movesets.** This work lands after it, or is built on its branch until it lands. That
  session:
  - creates `rw_weapon_traits` with both columns;
  - calls `rw_weapon_traits_on_roll[name](player, item, row, origin)` before each new roll's
    insert, where `row` is mutable;
  - treats `moveset=''` as no moveset;
  - never overwrites an existing row, and only cleans up rows whose guid is gone;
  - sends extra fields through `rw_weapon_traits_extra_fields`. Its client keeps every key of
    the row.
- **Mana for every class.** Skills are free until it is deployed.
- **Catalysts.** It reads `RUSTWRATH_ATTUNEMENTS[id] = { key, name, school, stats }`, where
  `stats` is a list of ALE stat indexes (0 Str, 1 Agi, 2 Sta, 3 Int, 4 Spi).

## Rolling

- On loot, quest reward, craft and group roll, any weapon in a moveset group that has no row
  gets one. Drop and craft events are already hooked by `rustwrath_random_enchants.lua` and
  `rustwrath_forge.lua`.
- The movesets session rolls the moveset. This script sets the skill and attunement through
  that session's `rw_weapon_traits_on_roll` hook, in the same insert.
- Attunement odds: Standard 60 %, Heavy, Keen and Quality 11.67 % each, and the named ones 5 %
  split evenly.
- A boss's dropped weapon always rolls a named skill.
- Weapons already in the world get a roll the first time they are equipped.

## Server → client

- The `weapon_traits` row gains `skill=<id>` and `attunement=<id>` through
  `rw_weapon_traits_extra_fields`.
- At login, catalog rows are sent: one per skill and one per attunement.
  - `RWROW weapon_skill <id> name=… clip=… cd=… desc=…`, with no cost: the client works out the cost with the same formula, from its own max mana and level
  - `RWROW weapon_attunement <id> name=… desc=…`.
- New skills and attunements need no client change.
- RWSOULS replies: `SKILL <id> OK <cd ms>` and `SKILL <id> NO <reason>`.
- Each skill hit's number floats as normal.

## Client

- `server_rows.rs` takes the `weapon_skill` and `weapon_attunement` rows into a session static.
  The `weapon_traits` fields come from the movesets session's static.
- **Key:** a `skill` bind read through `[live]` (`live_key("skill", "Mouse4")`), which also takes
  a "Shift+" prefix. Rebindable.
- **Playing:** the skill key looks up the main hand's skill (the off hand's while gripping the
  left weapon), checks the cooldown and the visible mana (only when max mana > 0), plays the
  clip's kit action, and sends `SKILL_START`. The clip's hit window sends `SKILL_HIT` instead of
  `HIT`. A `NO` reply cancels the clip during windup.
- **HUD:** a small skill box near the stamina bar shows the skill name, a cooldown sweep and the
  cost. It turns red when mana is short.
- **Tooltip:** "Skill: Flame Slash" and "Attunement: Fire" under the moveset line, with the
  skill's one-line description in grey.

## Left to the builder

- The stock item entries for the four stones and the stone-lore NPC.
- Vendor prices and lead fees.
- The stone pool table's exact families and zones.
- Live spell ids for the poison DoT, burn and slow.
- The HUD box's look.
- How the client cancels a clip.

Numbers marked as estimates are tuned in play through `K`.
