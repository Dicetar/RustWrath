# Souls catalysts and spellcasting (design)

Status: approved by the owner, 2026-12-10. Part of the 2026-12-09 brainstorm with three other
designs: mana for every class (`2026-12-09-mana-for-all-classes-design.md`), weapon movesets
(`2026-12-09-weapon-movesets-design.md`), and weapon skills and attunements (on its own branch).

## Intent

Souls mode (Elden Ring-style combat) has no place for spells today: a spell is a hotbar press,
outside the Souls engine, and moving cancels it. The owner wants Elden Ring's sorcery loop built
from WoW's own spells. A staff or a wand is a **catalyst**: it casts the spell you have
selected, and it makes your spells stronger with the stat it is built for. Players choose a few
spells to carry, cycle between them, and cast with the heavy attack, keeping the Souls feel of
committing to an action.

## Goals

- Staves and wands are catalysts. With one in hand, the heavy attack (`Shift+MouseLeft`) casts the
  selected spell slot. A staff's light attack swings its pole moveset (landed by the movesets
  session). A wand's light attack shoots it, as now.
- **Spell slots.** Players memorise spells from their spellbook into slots and cycle them with one
  key, as with Elden Ring's d-pad up. The HUD shows the selected spell.
- **Memory Stones** (owner): a consumable item. Using one unlocks a slot permanently. Characters
  start with 2 slots and can reach 10.
- **WoW rules stay.** Each spell keeps its own cast time, mana cost, cooldown, range, reagents and
  effect. The server casts the real spell.
- **Souls rules on top.**
  - A roll cancels the cast.
  - **Moving mid-cast forces a slow walk** (owner): any movement during a cast or channel plays
    the walk animation at walk speed. Sprinting and running are not possible until the cast ends.
    A roll still cancels.
  - The catalyst scales the result.
- **Catalyst scaling.** The spell's damage, its damage-over-time ticks and its heals are
  multiplied by a bonus. The bonus comes from the player's catalyst stat: the primary stat the
  staff or wand carries most of, or the stat its attunement names.

## Non-goals

- Martial classes and staves (what a warrior does with a staff): parked by the owner. Questions
  go to the later-backlog session.
- No new spells, no spell rebalancing, and no Elden Ring sorcery list. The slots hold WoW spells.
- Spells are not scaled outside Souls mode or without a catalyst in hand.
- The attunement's element does not change a spell's school or damage.

## Anti-goals

- Re-implementing WoW's cast checks in Lua (mana, cooldowns, range, reagents, channels). The real
  `CMSG_CAST_SPELL` path stays the only way a slot casts (owner's pick: approach B).
- A cast that silently fails because the server cancels the movement the client allowed. Until the
  server can hold a walking cast, the client keeps the feet planted (below).

## Constraints

- The server rules are ALE Lua and reload live. C++ goes into a planned server batch that the
  owner builds when he chooses (`integrations/server/README.md`).
- New `item_template` rows only load at server start, or live through the `rw_native` bridge, as
  the Moveset Stone does (`rustwrath_weapon_movesets.lua`, `ensure_stone`).
- Client code is written to hot-patch: no new resource fields, systems or plugin registrations.
  New state goes in statics or live vars, and new settings in `[live]`. Agents run no Cargo and
  no client.
- **Mana** for every class is the mana-for-all session's work (landed). The spells use WoW's own
  cost.
- **Attunements** (weapon-skills session, agreed): `rw_weapon_traits.attunement` (characters DB,
  keyed by item guid) holds the id, and `RUSTWRATH_ATTUNEMENTS[id].stats` lists the stats as ALE
  stat indexes (0 Str, 1 Agi, 2 Sta, 3 Int, 4 Spi). Ids:

  | Id | Name |
  |---|---|
  | 0 | Standard |
  | 1 | Heavy (Str) |
  | 2 | Keen (Agi) |
  | 3 | Quality (Str+Agi) |
  | 4 | Magic (Int) |
  | 5 | Cold (Int) |
  | 6 | Fire (Spi) |
  | 7 | Sacred (Spi) |
  | 8 | Lightning (Agi) |
  | 9 | Blood (Spi) |
  | 10 | Poison (Int) |

## Approaches

The open question was how moving and casting coexist.

- **A. Feet planted.** A stock cast, no rebuild, and the player stands still while casting.
- **B. A now, walking later. (Chosen by the owner.)** A stock cast. A C++ change in the next
  server batch lets a Souls player walk during a cast or channel. Until then the client holds the
  feet as in A. The owner added that moving mid-cast forces the slow walk.
- **C. Script-owned cast** (the wand bolt's model: the client times the cast and the script fires
  the spell instantly). Walking works at once, but every WoW check and channel would have to be
  redone in Lua. Rejected: it drifts from the WoW rules the owner wants kept.

## The design

### Catalyst

- **What counts as a catalyst:**
  - A staff (weapon subclass 10) in the main hand.
  - A wand (subclass 19) while the ranged stance is drawn.
  - With neither, the heavy is the melee heavy as before.
- **Catalyst stat:**
  - The attunement read from `rw_weapon_traits` for the catalyst item's guid. Id 0, or no row,
    means the item's own primary stat: the largest of the item template's `stat_type`/
    `stat_value` pairs among Str, Agi, Sta, Int and Spi. A tie, or no primary stats, means
    Intellect.
  - Any other id means `RUSTWRATH_ATTUNEMENTS[id].stats`, averaged when there are two (Quality).
    That table is the weapon-skills session's and may land after this work. While it is absent,
    every staff uses its own stat (as for id 0).
- **Scaling:** `ratio = stat / expected(level)`, with `expected(level) = 20 + level + level²/10`.
  This is the wand-speed and attunement yardstick.
  `bonus = min(CAP, SHARE × ratio)` with `SHARE = 0.15` and `CAP = 0.40`. At the stat a level
  expects that gives +15 %; the cap is reached at 2.67 times it. All of these are live constants.
- **Which catalyst is in use:** the staff in the main hand. A wand is used only when no staff is
  there; a player holds one or the other in practice.
- **What gets scaled.** The bonus multiplies the following when the caster is a player in Souls
  mode with a catalyst equipped:
  - **Spell damage:** event 70 through `RW_COMBAT.modify`, stage `percent_bonus`, side `dealt`.
  - **Damage-over-time ticks:** event 68 (`PLAYER_EVENT_ON_MODIFY_PERIODIC_DAMAGE_AURAS_TICK`), its
    own registration, because the hub does not cover ticks.
  - **Heals:** `RW_COMBAT.modify_heal`, with the healer as the gate subject. The core calls the
    heal hook with healer and receiver swapped; the hub already undoes that.

  The catalyst raises spell power: it scales every spell the player knows while the catalyst is
  in hand and Souls mode is on. A slot cast, a hotbar press and a talent proc of a known spell are
  all scaled; no slot-cast marker is needed.

  Excluded:
  - The Souls strike spells (857602, 857603), the shot spell (857606) and the wand bolt.
  - Any spell from an item (potions, procs on gear).

  The rule is a rough filter, by my call: the spell, or the first rank of its chain
  (`spell_ranks`), is one the caster knows (`player:HasSpell(id)`), so a lower rank cast by a
  higher one still counts. A spell the player does not know (an item's spell, a trinket) is not
  scaled.
- **Equipping in combat:** the stat and the catalyst are read when the hook runs. They are cached
  per player and refreshed on equip, attunement change and login.

### Spell slots and Memory Stones

- **Storage.** A characters DB table `rw_spell_slots` (`guid` PK, `slots` tinyint default 2,
  `spells` varchar: comma-separated spell ids by slot, 0 for empty). The Lua script creates it
  (`CREATE TABLE IF NOT EXISTS`), as the movesets script does.
- **Memory Stone.** A new item made live through `rw_native`, as the Moveset Stone is. It is a
  stock grey gem look with the Dummy Spell use, entry **861010** (the weapon-skills session is told
  this id). Using it adds a slot up to 10 and consumes the stone. At 10 it refuses and is kept.
  Sources (my call; tune later):
  - A 25 % drop from promoted creatures (wandering bosses). This is the movesets script's
    `on_kill` test: `RUSTWRATH_SOULS_BOSSES.promoted` / `.killed`.
  - A guaranteed reward when a bounty pays, in `rustwrath_souls_bounties.lua`'s payout.
  - Never sold.
- **Memorising** (my call: Elden Ring memorises at a site of grace, and the nearest WoW equivalent
  is the inn).
  - `.memorize` opens the client's slots window (`SpellSlots.xml`, owner 2026-12-10: "fill the
    slots like jewel sockets, with drag-and-drop from the spellbook"). It is caught by
    `PLAYER_EVENT_ON_COMMAND`, as `.moveset` is. It opens when the player stands within 10 yd of a
    creature with the innkeeper npcflag (0x10000) and is out of combat. Only creatures count, not
    rest areas.
  - The window shows one socket per slot. A spell dragged from the spellbook onto a socket (or a
    click with it on the cursor) sends `SET <slot> <spell>`; right-click sends `SET <slot> 0`; a
    click on a filled socket selects it. The server accepts a known, active spell: no passives,
    professions, riding or auto-repeat spells. Instants are allowed: walking only matters to
    spells with a cast time or a channel. A spell already slotted moves. Each SET is checked like
    the opening (innkeeper, out of combat), and slots are moved to the top known rank of their
    chain (`spell_ranks`) at `HELLO`, at `.memorize` and when a spell is learnt.
  - With a catalyst in hand an empty slot takes an attack spell the player knows by itself, at
    `HELLO`, when one is learnt and when the catalyst is put on (2026-12-12: the owner's caster had
    nine slots and one spell in them). What is slotted keeps its place. A spell the player took out
    stays out (`rw_spell_slots_out`) until they put it back.
  - A live flag lets the window open anywhere, for testing.
- **Slot list to the client.** The server sends
  `SLOTS <count> <spell1,spell2,...>` on `RWSOULS` at `HELLO`, after any change, and after a
  stone. The client keeps the list in a static.
- **Selection** is client-side: cycling only moves the client's index, which skips empty slots. It
  is kept in the static, so it survives F10 off and on but not a relog (it starts at the first
  filled slot).

### Casting

- **Heavy press with a catalyst and a filled selected slot:** the client sends the stock
  `CMSG_CAST_SPELL` for that spell (the `ClientCommand::CastSpell` family the ranged stance
  already uses).
  - **Harmful spell:** to the lock-on, else the hip-assist pick at the crosshair (the bow's assist
    zone), else the WoW target.
  - **Helpful spell:** to a friendly WoW target, else the player.
  - **Ground spell** (dest-targeted): the lock's feet, else those of the enemy under the crosshair,
    else the point under it on the ground within the spell's range (`TARGET_FLAG_DEST_LOCATION`),
    else the WoW target's feet.
  - **When it is chosen** (owner, 2026-12-12): as the spell leaves the hand, not at the press. A held
    spell follows the aim, and the crosshair's dot is red while it has a unit. A spell the server
    times itself (no tap: a summon, a buff with a cast time) keeps the target of its press.
  - With an empty slot, or no catalyst, the heavy is the kit's melee heavy as today.
  - The kit's charged-heavy and guard-counter rules do not apply to a cast.
- **Light press** still swings the staff's pole moveset (or shoots the wand). The Souls rules for
  a swing during a cast are WoW's: a melee swing does not cancel the cast server-side, but the
  client does not start a swing while the player's own cast or channel runs.
- **Cycle key:** `T` by default (changed from `Mouse4` on 2026-12-10: the weapon skills took
  `Mouse4`, and one press would have fired a staff's skill and cycled too), a `[live]` setting
  (`spell_cycle_key`), claimed like the other Souls keys. Not a new `[binds]` field (hot-patch
  rule).
- **Roll cancels.** A dodge press during the player's own cast or channel sends
  `CMSG_CANCEL_CAST` (channels: `CMSG_CANCEL_CHANNELLING`) and then rolls.
- **Walking mid-cast:**
  - **Server not walk-capable** (default): during the player's own cast or channel with a cast
    time, the Souls drive ignores movement keys, so the feet stay planted. The body may still turn.
  - **Server walk-capable:** the server's `HELLO` reply carries `WALKCAST 1`. During the cast,
    movement keys move the body at walk speed with the walk set on the wire (the same state
    `TOGGLERUN` sets). Running and sprinting are suppressed until the cast ends, the cast plays on
    the upper body over the walking legs (the cast-hold slot the bow draw uses), and the run state
    the player had comes back afterwards.
- **HUD:** an icon left of the stamina bar shows the selected slot's spell icon (`Spell.dbc` →
  `SpellIcon.dbc`), the slot number as `n/count`, and a cooldown sweep from the client's own
  cooldown state. It is hidden without a catalyst or with no spells slotted. As built it is
  UI-layer XML (`assets/ui/SpellSlots.xml`), not a Bevy node, so it gets `GetSpellTexture` and
  `GetSpellCooldown` for free; 40 px, left of the stamina bar.

### Server C++ (next server batch, item for the owner)

- **New Lua method** `Player:SetWalkCast(bool)` (mod-ale patch). Lua calls it while the player's
  Souls mode is on, and off at `MODE 0` and logout.
- **Core patch:** for a player with the flag on and `MOVEMENTFLAG_WALKING` set, the movement checks
  that cancel a cast or channel are skipped:
  - `Spell::prepare` and `Spell::update`. (`Spell::CheckCast`'s moving check covers only
    auto-repeat and seated spells, so it was left as it is.)
  - The channel's `AURA_INTERRUPT_FLAG_MOVE` removal, on relocation.
  - Running, jumping and falling still cancel.
- The script answers `HELLO` with `WALKCAST 1` only when `Player.SetWalkCast` exists, so a server
  without the batch keeps the planted feet.

### Protocol (`RWCAST`, as built 2026-12-10)

Changed in recon: the lines got their own prefix, `RWCAST`, so the Souls script and the client's
`RWSOULS` parser stay untouched. The client's chat tap copies an `RWCAST` line for Rust and lets
it through, so the UI layer sees it as `CHAT_MSG_ADDON`. The server owns the selection (one truth
for the widget and Rust; it survives a relog) and tags each slotted spell with its target kind, so
the client needs no `Spell.dbc` lookup. TAB-separated, an addon whisper to oneself:

| Direction | Line | Meaning |
|---|---|---|
| client → server | `HELLO` | once per character, while the Souls link is up. The answer is `SLOTS`, then `WALKCAST 1` if `Player.SetWalkCast` exists |
| client → server | `SELECT <slot>` | the cycle key's choice; stored (clamped to the unlocked slots) and echoed as `SLOTS` |
| server → client | `SLOTS <count> <selected> <catalyst 0\|1> <id:kind,...>` | always the full state; `count` entries, an empty slot `0:-`. Kinds: `h` harmful unit, `f` friendly unit or self, `g` ground, `s` no target. `catalyst` is 1 in Souls mode with a staff in the main hand or a wand in the ranged slot. A malformed line is dropped whole |
| server → client | `WALKCAST <0\|1>` | the server holds a walking cast |
| client → server | `FREE <spell> <token> <cost> <power> <cooldown ms>` | a harmful spell with nobody to take it was loosed as a bolt (below). The server checks it (Souls mode, a catalyst worn, the spell slotted, known, harmful, off cooldown, the power there) and charges the cost and the cooldown the client read off its spell data |
| client → server | `HIT <token> <guid>` | that bolt struck the enemy `guid`; the server casts the spell on it, triggered (no second cost), once per bolt, within 50 yards and 8 seconds. With S03-02 (`Unit:CastSpellLanded`) it lands at once; an older server's cast flies again from the caster |

A harmful spell with nobody to take it (no lock, no hostile WoW target, nothing in the hip's zone)
is a projectile shot, as a wand's (owner, 2026-12-10). After the spell's cast time (feet planted, or
walking with S03-01; a roll or putting the catalyst away ends it) the client flies the spell's own
missile along the camera's line as an unguided arrow, at the spell's speed (30 yd/s without one)
to its range (30 yards without one, 45 at most). The first enemy body in its way takes it; the
server's cast that lands it flies no second missile. The client gates the cast on its own reading
of the cost, the spell's cooldown and the global cooldown; the server checks again before charging.
The cast time plays the spell's precast kit (its clip, sound loop and hand effects) as a stock
`SMSG_SPELL_START` would; the release plays the cast kit. A bolt that strikes scenery plays the
spell's impact kit there.

Every catalyst cast (stock or bolt) moves the body with an Elden Ring cast motion, chosen by the
spell's kind and shape: a ground spell Glintstone Cometshard (`a402_045010`), a heal Heal
(`a434_045011`), another helpful or untargeted spell Flame, Grant Me Strength (`a431_045010`), a
channel Comet Azur (`a407_045010`), an area around the caster Wrath of Gold (`a429_045010`), and a
harmful spell at one foe by school: fire Flame Sling (`a417_045010`), nature and holy Lightning
Spear (`a436_045010`), the rest Glintstone Pebble (`a401_045010`). The clip is the spell's own ER
TAE file (`a4xx`, pack `c0000_a9x`) and its right-hand cast; the `a00` `05xxxx` clips are item
use (eating, drinking), not casts (owner, 2026-12-10).
Its wind-up runs over the cast time (never slower than ER's pace; at least 0.45 s) and holds at
the release frame (TAE event 64) until the server's cast or channel ends or the bolt looses; the
follow-through plays to the first cancel window and fades. Only its upper body plays, over the
ER locomotion's legs, so the walking cast keeps its gait. It needs the clips in
`player_anims.bin`: `python scripts/er-skill-arts.py bake` adds them (`CAST_CLIPS`); without
them the stock cast clip plays. Local only: other players see the stock cast.

ER casting by default (owner, 2026-12-10: "use ER animations for casting by default"): every spell
the player casts by hand in Souls mode, from the bar or a macro too, plays the same ER motion. It
starts at the server's `SMSG_SPELL_START` (a cast time) or GO (an instant, a channel). Kept out:
physical-school spells, passives, abilities (`Attributes` `0x10`), trade spells, next-swing
strikes and auto-repeat shots, and triggered casts (GO cast flag `0x1`), so a bolt's landing plays
none. The missiles of the Souls player's spells leave from the right hand, where the catalyst is
(`$CSR` first; owner: they came from the left).

Charging, as in Elden Ring (owner, 2026-12-10): a harmful spell with a cast time from the
catalyst's heavy is a client cast, as a bolt is. With a unit to take it (the lock, a hostile
target, the hip's pick) the spell's own missile homes on that unit, and its `HIT` goes to the
server when the missile arrives. The heavy held through the cast time holds the motion at its
release and charges for 1 s; the full charge looses it charged. Let go before then, it looses
uncharged at once (or at the cast's end). `FREE` carries the charge (`... <cooldown> 1`); the
server makes the charged spell's hits deal `CHARGE_DAMAGE` (1.5) times as much for
`CHARGE_WINDOW_MS` (4 s) after it lands (event 70, matched by the spell). A unit farther than the
spell's range refuses the cast. These casts no longer show the server's cast bar.

A cast the client refuses says why, as a stock cast does: the red error line and its sound
(`bolts::show_cast_refusal`): on a cooldown or the global cooldown `ERR_SPELL_COOLDOWN`, short of
power the stock power key (`ERR_OUT_OF_MANA` and kin), a unit past the reach
`SPELL_FAILED_OUT_OF_RANGE`, a ground spell with no ground in sight `SPELL_FAILED_LINE_OF_SIGHT`.
A spell with no missile model of its own flies its school's default bolt (owner, 2026-12-10:
"for casting spells use default spell projectile"; `bolts::default_missile_spells`). Spell slots
are not memorized while dead.

`SLOTS` is resent on HELLO, SELECT, a slot change, a stone, an equip and a Souls `MODE` change
(the script reads `RWSOULS MODE` itself, read-only).

## Left to the builder

- Exact HUD placement and size, and the empty-slot look.
- The slots window's layout.
- Trace lines (`trace(...)` on the server, `info!` on the client).
- How a slotted spell that is later unlearned (a respec) shows: my call is to grey it out, and
  the cast is refused by the server anyway.
- The test cases: Lua audit tests for slot storage, the stat pick and the bonus curve; Rust unit
  tests for the cycle (skipping empties), target choice and the stat curve. Within the 20-case
  budget.

## Owner's to-do after landing

- Reload ALE (automatic) and check `Server.log` for the catalysts script's load line and the
  Memory Stone's item row.
- Build and launch the client (from dx).
- Later: build the next server batch with the walk-cast patch. Until then casts plant the feet.
