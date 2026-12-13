# Promoted creatures, batch 2: visible threat, escort packs, affixes, bounties

Design agreed with the owner on 2026-12-09, building on
[promoted-creatures.md](promoted-creatures.md) (batch 1, landed in 935e6fd17, polished in bf74882b3). The owner picked
four of six offered mechanics: **visible threat**, **escort packs**, **elemental affixes** and
**bounties** with a **wanted board in towns**. Left out for now: Nemesis bosses that remember and
hunt the player, and flee/enrage/ambush behaviour. Everything else was handed to the builder; those
calls are marked *builder's call*.

## Why

Batch 1 made promoted creatures that fight with new moves, but nothing shows them: a leap, a
shockwave and a grab look like the three plain strike shapes, and a Dread elite looks like any
creature a bit larger. Batch 2 makes them readable (marks and telegraphs), makes them a group
fight rather than a bigger single mob (escorts), gives them identity (affixes), and gives the
player a reason and a place to go hunt them (bounties).

Goals: every special move is visible before it lands; a promoted creature is recognisable at a
glance, tier and affix; a bounty sends the player somewhere in the world with a clear target.
Non-goals: reputation (a new faction needs client DBC data), renamed creatures or nameplate text
(creature names come from the client's cache), persistence of promoted creatures across a restart
(only held bounties persist), Nemesis, flee/ambush. Anti-goals: health-sponge enemies (batch 1's
rule: tougher means more moves, not more health); effects that hit without a visible tell; a
board that hides stock quests.

## Constraints

- Server-only, ALE (Eluna, Lua 5.2), live-reloaded. No client build, no C++.
- The client already draws server-described effects over the `RWSFX` channel
  (`integrations/ale/rustwrath_sfx.lua`, client `crates/benilla-souls/src/sfx.rs`): `ring`,
  `ring_on`, `mark`, `strand`, `burst`, `burst_at`, `off`; a line with a shown id replaces it, so a
  look may be resent to reach a player who came near later. Playerbots are skipped.
- The client already shows `SMSG_GOSSIP_POI` on the minimap and world map
  (`crates/benilla-app/src/poi_marker.rs`); scripts send it with `Player:GossipSendPOI`.
- Promotion only happens within 200 yd of a Souls player, so a bounty cannot point at a promoted
  creature that already exists elsewhere: a bounty creates its target.
- `rustwrath_souls.lua` stays the owner of the fight; promoted behaviour goes through its
  `RUSTWRATH_SOULS.boss` hooks, called in `pcall`. Without the boss script the souls script
  behaves exactly as before.
- One server restart may be needed for the board's world-DB entry (see Bounties). Ask the owner
  before restarting.

## Approaches

1. **ALE only, RWSFX for the looks** (chosen, builder's call stated to the owner). The boss script
   gains marks, telegraphs, escorts and affixes; a new `rustwrath_souls_bounties.lua` holds the
   board and the bounties. No client build.
2. Client pass for dedicated telegraphs and a nameplate tier marker: dropped; RWSFX already draws
   rings, marks and strands, and the owner builds in batches.
3. C++ for affixes or the board: dropped; nothing here needs it, and a C++ batch costs a rebuild.

## 1. Visible threat

All looks go through `RUSTWRATH_SFX`, ids prefixed `pc:<creature guid>:`, so a creature's looks
can be cleared together when it dies, is forgotten or the script reloads.

- **Tier mark.** A turning `mark` under every promoted creature: rare `C8C8C8`, elite `A335EE`,
  boss `FF8000`; minions a dim `808080`. An affixed creature also gets a `ring_on` at about its
  body radius in its affix colour (two affixes: two rings, the second slightly wider). The scan
  resends both every 4 s with a 5 s life, so players arriving late see them and they fade on
  their own if the script stops.
- **Telegraphs** (only for specials; plain strikes keep the client's own telegraph):
  - shockwave: a red (`FF2020`) `ring` at the creature, radius = the strike's reach, for the windup;
  - leap: a red `ring` at the landing point (computed before `MoveJump` in `H.close`), radius 3,
    for the flight plus the follow-up slam's windup;
  - charge: a red `strand` from the creature to the victim for the flight;
  - grab: on a hit, a red `mark` on the victim for the hold.
- **Phase change:** a `burst` in the tier colour with the existing roar.
- **Death:** `off` for every look of that creature.

Hook change: the shockwave ring needs the real windup and reach, which `start_strike` computes
after the plan. `rustwrath_souls.lua` gains one call at the end of `start_strike`:
`boss_call("started", creature, m, victim, m.strike, windup)`. `H.started` draws the ring when
`strike.special == "shockwave"`.

## 2. Escort packs

- When an **elite** is promoted it recruits up to **2** minions; a **boss** up to **3**.
- A minion is an unpromoted, eligible creature within 15 yd of the leader, with the same creature
  type and faction (kobolds recruit kobolds). Already-promoted creatures are skipped. *Builder's
  call:* none nearby is fine, the leader fights alone.
- A minion gets the "minion" tier: scale x1.1, health x1.5, stance x1.25, damage x1.1, no special
  moves, no combos. Its record is kept and restored like any promoted creature.
- Out of combat a minion follows the leader (`MoveFollow`, spread around it at 3-4 yd), so a
  boss's escort roams its loop with it. A faint `strand` (leader's tier colour, low count) links
  each minion to the leader, resent with the marks.
- When the leader or a minion enters combat, the rest of the pack is put on the same victim.
- **Leader dies:** the minions **scatter**: flee for 4 s (`MoveFleeing`), then fight on with
  damage x0.8 and no follow.
- **All minions die while the leader lives:** the leader **enrages**: windups x0.85, blows x1.15,
  a roar and a burst, and "%s is enraged by the loss of its pack!" to Souls players near.
- Minions give no catalyst; their corpse loot gets the rare tier's richer-loot rules.

## 3. Elemental affixes

Elites roll **1** affix, bosses **1-2** (two distinct). Rares and minions get none. An affix shows
in the boss announcement ("A hulking **burning** X prowls nearby.") and as the affix ring.

| Affix | Colour | What it does | Tell |
|---|---|---|---|
| burning | `FF6020` | In combat, every 4-6 s it leaves a fire patch at its feet: radius 3, 8 s, at most 3 at once. A player inside at a 1 s tick takes fire damage, 3 % of max health. | The patch is an orange `ring` |
| frozen | `80E0FF` | Its landed blows chill: a movement slow for 3 s. On death, a frost ring of radius 8 appears and 1.2 s later roots players still inside for 2 s. | Ring for the 1.2 s fuse |
| storm | `FFF060` | In combat, every 9-12 s it marks up to 2 players within 20 yd with a radius-2.5 ring; 1.5 s later a lightning bolt hits whoever is still inside, for 8 % of max health. | Yellow ring under the player |
| vampiric | `C00020` | Its landed blows heal it for 25 % of the damage dealt. | A short red `strand` victim -> creature |
| warded | `4080FF` | Once, at 50 % health, it raises a ward: incoming damage is absorbed until its stance breaks or 12 s pass. | Blue `ring_on`, a `burst` when it breaks |

- Damage numbers are percentages of the player's max health so they scale with level; all in K.
- Spells: recon found that the ALE scripts cast no stock combat spells. Alchemy's effects are
  custom `spell_dbc` shapes from 858000 up (`rustwrath_alchemy_effects.lua`: `slow` 858013, `root`
  858035, `dot_fire`, `nuke_nature` 858008, `absorb` 858029), cast with `CastCustomSpell` and an
  amount; its cast path puts them on the caster. The only stock aura put on a player is the grab's
  stock Stun 56 (`AddAura`). Builder's call, in this order: (1) apply an alchemy shape to the player when
  that works from a creature (`AddAura` of the shape id, or `CastCustomSpell` aimed at the
  player); (2) failing that, a stock spell checked against the 12340 reference (for example
  Frost Nova 122, Lightning Bolt 403, as the alchemy loan list names them); (3) the fallback is
  plain `DealDamage` with the right school, plus the RWSFX look. Effects that only damage need
  nothing but (3). A slow, root or ward with no working spell is done by hand: the player's
  speed (`SetSpeed`, restored after) for the slow, `SetRooted` for the root, and for warded the
  stance route below.
- **Hook change:** vampiric and frozen need every landed blow of a promoted creature, not only
  specials. `resolve_strike` calls `boss_call("landed", creature, m, victim, strike, dealt)` for
  every hit when the creature is promoted (the boss script answers `promoted` lookups cheaply),
  and passes the damage dealt. `H.landed` keeps its grab branch.
- **Warded** needs damage taken: the builder may use a stock absorb aura sized to the shield, or,
  if none fits, raise the stance to double and make the creature immune for up to 12 s (the
  stance break ends it). *Builder's call.*
- Loot: affixes added a 50 % chance each of one extra rare catalyst until 2026-12-12; they no longer
  do (the loot rules are in promoted-creatures.md). (Catalysts have no
  element, so "a matching catalyst" would be arbitrary; owner was told this.)

## 4. Bounties (wanted board in towns)

New script `integrations/ale/rustwrath_souls_bounties.lua`, beside the boss script. It asks the
boss script to promote (an exported `H.promote(creature, tier, opts)` with fixed affixes and
escort), so promotion stays in one place.

### The board

- A **wanted board** object in towns, from a K list of locations (map, x, y, z, o). *Builder's
  call:* seed it with the capitals and the starter-zone towns of both factions; the owner can add
  more.
- Prefer a board that needs no restart. Stock wanted boards carry stock quests (Wanted: Hogger),
  and taking over their gossip would hide those quests: not allowed. So the board is our own
  gameobject entry, shown with the stock wanted-board model, inserted the way alchemy registers
  its custom entries, and spawned once with `PerformIngameSpawn(..., save = true)` (recorded, so a
  reload never spawns a second one). If the new entry needs a server restart to load, that is
  the one restart this batch asks the owner for.
- Using the board opens a gossip menu: up to **3 postings** for the player's level, then "Your
  bounties" (held ones, with "Abandon"), then "Close". A posting reads:
  `Wanted: Dread Kobold Tunneler (burning), Elwynn Forest, near Fargodeep Mine. Reward: 1g 44s, a rare catalyst.`

### Postings

- A posting **points at an existing spawn row** of the `creature` table: nothing is spawned or
  deleted, the target is that spawn's creature, promoted when a holder arrives. Its point is the
  row's x, y, z, so it is reachable ground in a hostile area.
- The spawn is on the **board's own map** (a board in Stormwind posts Eastern Kingdoms targets),
  so the map marker always works (see Holding). Its template is within -1..+2 of the player's
  level, rank 0, no NPC flags, not a critter or totem, not a dungeon or world boss, and the row is
  at least 150 yd from any board. *Builder's call:* prefer rows with at least two rows of the
  same entry within 15 yd (a camp), so the escort usually has someone to recruit.
- Tier: elite 70 %, boss 30 %; affixes rolled at posting time and stored with it. The escort is
  recruited on arrival from the creatures around it, as for any promotion; a target with no
  neighbours fights alone.
- Postings live in memory (no table): per board and level band (5 levels), regenerated every 2
  hours and on reload. A held bounty copies everything it needs, so a refresh never touches it.
  *Builder's call.* A spawn that turns out not hostile or not eligible when the player arrives is
  swapped for a fitting row within 60 yd, and the player is told.
- Bounties are a Souls feature, as promotion is: the board offers postings only to a player in
  Souls mode (others are told the bounties are for the Souls path), and arrival
  promotes only for a holder in Souls mode, so a target never fights without its specials.
- The location text is the zone and subzone of the spawn point (`GetAreaId` on its map, then the
  area's name).

### Holding a bounty

- A player holds at most **2** bounties; one expires 24 h after it was taken. Held bounties are
  saved in a character-DB table (`rw_souls_bounty`: player guid, spawn id, entry, map, x, y, z,
  tier, affixes, taken_at), created with `CREATE TABLE IF NOT EXISTS` as alchemy does, so they
  survive restarts and reloads.
- Map marker: `GossipSendPOI` at the spawn point, name "Wanted: <creature>". The client's marker
  lasts 8 minutes, belongs to the current map and is cleared by any teleport or logout
  (`crates/benilla-app/src/poi_marker.rs`), so the bounty script resends it every 5 minutes, and
  at once after a take, login or map change, while the player is on the bounty's map. Off that
  map, the "Your bounties" page gives the zone and subzone as text. Only one POI shows at a time;
  it points at the newest held bounty. *Builder's call.*
- **Arrival:** each scan, a player within 60 yd of a held bounty's spawn point has the creature
  looked up by spawn id among nearby creatures of that entry. Alive: it is promoted with the
  posting's tier, affixes and escort (an earlier random promotion is replaced), and the player is
  told "Your quarry is here: the burning Dread Kobold Tunneler." Dead: "Your quarry has not
  returned yet." and the check repeats.
- **Kill:** every player holding that bounty who landed the blow, or is within 40 yd of the corpse (or in the killer's
  group) is paid and the bounty is cleared for them. Payment: gold = level^2 x 4 copper for an
  elite, x 10 for a boss (level 60: 1g 44s / 3g 60s), plus one rare catalyst; a boss bounty adds
  a 50 % legendary catalyst. On top of the normal promoted loot. Numbers in K.
- If someone else kills it without a holder near, the holder is told "Your quarry was slain by
  another." and the bounty is cleared without pay.

## What changes in which file

- `rustwrath_souls.lua`: the `started` hook call at the end of `start_strike`; `landed` for every
  hit of a promoted creature, with the damage dealt.
- `rustwrath_souls_bosses.lua`: looks (marks, telegraphs, clearing), the minion tier and packs,
  affixes, `H.started`, the wider `H.landed`, `H.promote(creature, tier, opts)`, and the extra
  affix catalyst roll.
- `rustwrath_souls_bounties.lua` (new): board, postings, held bounties, arrival, pay.
- `integrations/ale/audit/`: focused lupa cases. One each: pack recruited and scattered;
  each affix's effect fires; a shockwave draws its ring; a bounty is posted, taken, promoted on
  arrival and paid. Owner rule: features first, no test churn.
- `docs/architecture/promoted-creatures.md`: point "left for later" at this file and drop the
  items this batch covers.

## Left to the builder

Exact spell ids; the board's model and entry numbers; the town list; spacing of minions; how the
pack's victim is shared; trace lines under `[souls bosses]` / `[souls bounties]`; K numbers not
fixed above. Live checks go through `run\Server.log` traces; nothing here is seen in game until the
owner plays it.

## As built (2026-12-09)

All four parts are built, server-only, in `rustwrath_souls.lua` (the `started` hook; `landed`
on every hit with the damage dealt), `rustwrath_souls_bosses.lua` and the new
`rustwrath_souls_bounties.lua`. Tests: `audit/souls_bosses_test.lua` steps 17-19,
`audit/souls_bounties_test.lua`. Nothing here has been seen in game yet.

Builder's calls made while building:

- **Warded** gives health back at each 1 s scan, up to 15 % of its max health, for up to 12 s;
  it does not double the stance (ALE has no damage-taken hook without per-entry registration).
  A single hit bigger than its remaining health inside one second can still kill it.
- **Frozen** slows with stock 6136 "Chilled" (slow plus slower swings, removed after 3 s) and
  roots with `SetRooted` for 2 s; a script reload lifts any root it placed.
- **Burning** and **storm** deal plain `DealDamage` with the fire or nature school; the ring is
  the tell. Storm's bolt is a burst at the marked spot.
- **Escorts** are recruited once, at promotion; a re-promotion (a bounty replacing a random
  promotion) keeps the pack. An escort that lost its leader out of a fight follows again.
- **Boards** are stock gameobject 254 ("Wanted: Chok'Sul", wanted-board model, no quests or
  spawns). No restart was needed. A board that lands in a wall can be moved with `.gob move` or
  its row in `K.BOARD_SPOTS` edited.
  - *2026-12-10:* 254's template carries `GO_FLAG_INTERACT_COND` (4) under faction 84, so the
    client never used it and the board did nothing. Every live board has both cleared (a
    gameobject AI-update hook, once per object), and the template addon is fixed for the next start.
  - *2026-12-10:* the boards moved out of the inns to hand-picked spots per town
    (`K.BOARD_SPOTS`, exported as `RUSTWRATH_SOULS_BOUNTIES.BOARD_SPOTS`): 3 yd to the right of
    the inn's mailbox, by a guard post in Darnassus and Undercity, and outside the northwest door in
    Dolanaar. The first in-inn boards were
    deleted, and any 254 away from a spot is removed.
  - *2026-12-13:* all twelve measured on the server's terrain and collision files. Stormwind's stood in
    a planter's edge, Darnassus's in a bench and Brill's on a guard's round: moved 2-3 yd. Ironforge's
    and Orgrimmar's had the poster to a wall: turned round. The rest are set on the real floor. A saved
    board at another height or facing counts as old and is replaced. Cromi's and the crystal's spots
    live in their own scripts (`rustwrath_dungeon_rewards.lua`, `rustwrath_nightfall.lua`).
  - The towns are Stormwind, Goldshire, Kharanos, Ironforge, Dolanaar, Darnassus, Orgrimmar,
    Razor Hill, Bloodhoof Village, Thunder Bluff, Brill and Undercity. There is no board for
    Outland or Northrend, so above about level 66 a board has nothing to post and says so.
- **Board text:** the stock header "Jobs/Lost & Found/Wanted:" (npc_text 7274). Outside Souls mode
  the board says the bounties are for the Souls path. An empty board or bounty page says so.
- **Kills by a pet or totem** (`PLAYER_EVENT_ON_PET_KILL`, 58) count as the owner's for spoils and
  bounty pay.
- **Postings** span the 5-level band, one level under to two over; hostility is a list of
  creature factions in K. A target that turns out friendly is not promoted (no swap); the
  holder abandons it on the board.
- **Held bounties** also keep the creature's name and place, so messages read right after a
  restart.
