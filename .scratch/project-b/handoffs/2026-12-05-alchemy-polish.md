# Alchemy polish: summons, effect power, window alignment

Status: landed
Owner: Claude Code / Opus 5.5
Branch: feat/alch-polish
Issue: none
Next: landed on main; owner `/reloadui` and a look at the Cauldron and Notebook tabs; summon a wolf (Okuri-inu) at
level 80 and see that it hits and bites.

The owner asked to "polish some stuff like summons (stats and all that, i think we can give each
summon some skills and scaling from summoner), effects (give more duration or power to effects
where it makes sense) and ui (fix buttons and slots alignment)". All server changes are ALE Lua
(hotpatch only); the window is `crates/benilla-app/assets/ui/Alchemy.xml`.

## Summons

Cause: ALE's `SetLevel` on a creature only sets the level field (`Unit::SetLevel`), so a summon
kept its template's stats for the level it spawned at. A level-5 wolf called by a level-80 brewer
stayed a level-5 wolf.

`rustwrath_alchemy_w8_summons.lua` now has a summon kit (`F.kit`, exported as `E.summon_kit` for
waves 7 and 10). Every fighting summon gets three timed auras on itself, so a later stat update
keeps them:

| Aura (shape) | What | Formula (lvl = summon's level, s = brew strength 1.5..9) |
|---|---|---|
| Summoner's Might (859756, aura 13 physical) | flat damage on every swing | (5 x 1.07^lvl + summoner's best of Str/Agi/Int x 0.1) x (0.35 + 0.07 s) x role |
| Summoner's Vigor (859757, aura 34) | max health, raised only | min(summoner max health, 350 lvl) x role x (0.5 + 0.07 s) |
| Summoner's Hide (859758, aura 22 physical) | armour | (20 lvl + 0.012 lvl^3) x role x (0.5 + 0.07 s) |

Hostile summons (a curse's hunters) get 60 percent. Roles: brute, guard, spirit, swarm, plant,
copy, hunter, decoy. Mock numbers for a level-80 summoner (Str 1200): tier 5 wolf hits 1216 per
swing, 12.7k health, 8750 armour; tier 1 wolf 564 / 6.8k / 4.7k.

Skills run from the summon's own timer and strike through self-cast shapes (the victim casts the
nuke on itself), so no creature casts a player spell. An ally's skill lands only on a foe of its
owner; a hostile summon's only on the one it hunts. New shapes: Rend bleed (859759) and
Guardian's Ward absorb (859760).

| Kinds | Skills |
|---|---|
| hunter_ward, okuri, u_okuri (wolves) | Bite (1.5x hit, 6 s), Hamstring (slow 30 percent 4 s, 10 s) |
| tsuku, phone (blade spirits) | Slash (1.3x, 5 s), Rend (bleed 0.35x per 3 s for 9 s) |
| shepherd, u_shepherd | Guard (pulls the owner's attackers, 4 s), Ward (absorb 3x on the owner in combat, 15 s) |
| guilt_ward, laborer | Guard |
| nahual | Bite, Mend (heal owner 2x when below 90 percent, 10 s) |
| ghost | Shadow Bolt (1.2x, 30 yd, 5 s), Mend |
| arise, u_gebbeth (ally) | Shadow Bolt |
| well, echo, guilt, u_double (ally) | Slash |
| brood, parasite | Venom (nature DoT 0.3x per 3 s for 9 s) |
| thorn | Grasp (root 2 s + 0.8x nature, 10 s), Venom |
| verse (wave 7 Summoned by Verse) | Holy Verse (1.3x holy, 4 s); strength = tier x (0.5 + line length / 60), at most 1.5x |
| hostile: hunter, pursuer, howl, glimmer, scream, nightmare, watcher, lake, u_gebbeth | Hamstring, Bite, Shadow Bolt, Terror (fear 1.5 s, 15 s), Drain (shadow hit that heals the summon), Chill (frost hit and slow) |
| doll, mimic, moulage, hostile u_double | decoy: health and armour only |

No kit (scripted or immune on purpose): the unseen walkers (follower), Koschei's needle token,
the immune dollhouse doll, Fastest Thing Dies, Susto and Spirit Bargain's cosmetic spirits, and
the world-creature copies in waves 3 and 6 (they spawn with their own level's stats).

Wave 8 states now store the brew strength (`st.s`) so the kit reads the real tier; the fallback
reads it back from the stored amount.

## Effects

| Change | Before | After | Why |
|---|---|---|---|
| Per-hit amount `E.unit_amount(level)` (all damage, healing, absorbs, drains, prices) | 4 + 1.2 lvl | 4 + 1.2 lvl + 0.01 lvl^2: 17 at 10, 112 at 60, 164 at 80 | linear amounts fell far behind high-level health pools; low levels barely move |
| Duration by tier `E.tier_duration` (every effect, every wave) | the base's duration at every tier | x0.92 T1, x1.04 T2, x1.2 T3, x1.36 T4, x1.52 T5 | tiers were only stronger, never longer; higher tiers now clearly last longer |
| Glare (disorient) | 3 s at any tier | 2 s + 0.3 s x strength (2.5 s T1, 4.7 s T5) | fixed controls did not follow the tier |
| Static (silence) | 2 s | 1.5 s + 0.3 s x strength (1.9 s T1, 4.2 s T5) | same |
| Thunder (stun) | 1.5 s | 1 s + 0.2 s x strength (1.3 s T1, 2.8 s T5) | same |
| Dread (fear) | 3 s | 2 s + 0.3 s x strength (2.5 s T1, 4.7 s T5) | same |
| Stone, and Brittle's ward (armour) | 6 x strength x level (4320 at T5, 80) | 12 x strength x level (8640) | +17 percent of a level-80 creature's armour was barely felt |
| Brittle (armour down) | 6 x strength x level | 8 x strength x level | kept below Stone: a debuff, but T5 now matters |
| Growth (max health) | 3 x strength x level (2160 at T5, 80) | 8 x strength x level (5760) | under 10 percent of a level-80 player's health |
| Focus (spell power) | 4 x strength + level (116 at T5, 80) | 0.6 x strength x level + level (512) | 116 spell power is noise at 80 |
| Halo (absorb) | 3 x amount | 4 x amount | it only matched one Mending heal (also 3 x amount), though it must be spent before it helps |

Tier order holds: every amount and duration grows with strength, and strength grows with tier
(`TIER_STRENGTH = { 1.5, 3, 5, 7, 9 }`, unchanged).

## Window (Alchemy.xml)

- Catalyst slots moved onto the reagent grid: x 310 + 51 n, so they run from reagent column 4's
  left edge to column 6's (were at 330 + 48 n, 20 px off the grid). Label and warning follow.
- Vessel name now top-aligned with the vessel slot (-18) and the vessel stepper bottom-aligned with
  it (-34 to -54; was -36 to -56); the "of N per pot" text centred on the stepper.
- Clear pot and Brew sit in reagent columns 1 and 2 (98 wide at x 4 and 106); the help text starts
  at column 3 and is centred on the button row.
- Preview: "+N more" moved to the right end of the header line; under eight full rows it fell on
  the volatility label (both at y -192 in the box).
- Notebook: the "1-14 of N (scroll)" range moved from under the list (where it collided with the
  note label) to the right end of the essence filter row; the note line is now 10 px under the
  list, and Save note's right edge sits on the page margin (616). Search box 4 px after the mode
  buttons, its hint at the box's text position; count, still and primer labels centred on their
  rows.

## Checks run

- Mock harnesses (Lua 5.3 runner, `run_lua.py`), run on both the old and the new runner with the
  same numbers: wave 8 summons 0 failures (with new kit checks: tier 5 beats tier 1 in hit, health
  and armour; curse hounds weaker than allied packmates; an allied wolf bites its owner's foe),
  wave 10 uniques 0 failures, wave 7 mind 0 failures, window 44 checks 0 failures (worst function
  25 upvalues, limit 32).
- Full-load integration harness (`.scratch/project-b/alchemy-harness/test_all.lua`, now in the
  repo and covering waves 2-10): finishes in about 25 s, 252 brews, 506 item uses, 404 + 404
  sweep uses, 0 errors on reload, 0 Lua errors. Before the fixes below it hung in sweep 2.
- Skill timers now stop with the summon (they repeated forever and piled up in the harness).
- Live: effects, w8_summons, w10_uniques and w7_mind copied to BridgeLab `run/lua_scripts` at
  03:59, waves 8 and 10 again at 05:00 with the summon fix. ALE reloaded all 34 scripts with no
  error both times: "[alchemy w8 summons] wave 8b ... shapes 859700-859799", "effect shapes ...:
  5 created, 5 loaded live, 1285 of 1285 ready".

## Summon chain fix (found by the full harness)

The harness hang was a chain reaction: a Tsukumogami smoke cloud caught the wisps it had just
called, and each wisp called another every pulse (thousands in the mock). Before this task the
wisps died quickly; with the kit's health they lived long enough to chain. Two fixes:

- A summon never calls summons of its own. Waves 8 and 10 each register a check in
  `E.summon_checks`; `E.is_alchemy_summon(u)` asks them all, and both `F.spawn`s refuse such an
  owner. Mock check: a spirit given Tsukumogami spawns nothing.
- Wave 8's `F.spawn` set level, loot, reputation and faction after spawning but before recording
  the summon; a throw there left a creature the owner cap (3) and server cap (40) never counted.
  It now despawns the creature and rethrows. On the live server those calls exist, so this was
  reached only in the mock (it lacked a `SetDisableReputationGain` stub), but no failure there can
  now leak summons.

The "brew failed ... +ward" lines were the mock's default stack of 100 running out of the Ward
catalyst after 100 brews; the harness restocks it now. The mock also gained the stubs ALE has
but it lacked: SetDisableReputationGain, GetByteValue, InBattleground, InArena, IsFFAPvP,
GetBattlegroundId and GetAttackers (AttackStart records the victim, so Guard finds attackers).
- Not run: Cargo, the client.

## Harness runner: no more Cheat Engine DLL

`.scratch/project-b/alchemy-harness/run_lua.py` and `lua_syntax.py` loaded
`C:\Program Files\Cheat Engine 7.4\lua53-64.dll`. Black Desert's anticheat closes the game while
a process holds it: every abrupt BDO exit on 12-04..05 (8 of 9, from BDO's own logs) followed a
run of these scripts by Claude or OpenCode, and the two long harness runs closed it about 6
minutes in. Both scripts now use lupa's bundled Lua 5.3 (`pip install --user lupa`; same command
line). The same 10-minute harness run on lupa at 04:01-04:11 left BDO running. The copies in the
OpenCode worktrees (`~/.local/share/opencode/worktree/399553/*`) and in the alch-wave9-client and
h01-finish worktrees were replaced with the lupa version too (left as uncommitted changes there).

## Not done or not proven

- Not seen in game. Numbers are tuned on paper and in mocks; the owner should feel them at 80.
- The window was aligned from the anchors only; no screenshot was taken.
- Wave effects other than the base qualities got the global amount and duration lift only, not a
  one-by-one review.
