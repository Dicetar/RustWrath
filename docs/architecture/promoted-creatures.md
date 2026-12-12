# Promoted creatures (Souls minibosses)

Owner request 2026-12-09: "world bosses" became minibosses that grow out of ordinary creatures.
Kept: new attack types, combos, phases by health, roaming, loot. Dropped: arena fog walls. The
owner's picture: Elden Ring's Night's Cavalry (a visible patroller you choose to engage) and the
Margit illusion in Leyndell (a sudden ambush). The owner chose a random system over hand-made
bosses: any creature may step up a tier, each step rarer, with a randomized moveset. Loot ties
into alchemy. The owner handed every other call to the builder (AFK); those calls are marked
*builder's call* below.

## What it does

- **Promotion.** A living, attackable, non-friendly creature within 200 yd of a Souls player (40 until 2026-12-11; widened so ranged classes meet it promoted) rolls
  once per life: common -> rare (6 %), elite (2 %), boss (0.6 %). A creature that is already
  elite in the DB can only roll boss (3x the chance). Dungeon and world bosses, critters,
  vendors, pets and summons never roll. *Builder's call:* rolled on approach, not on the first
  swing, so a roaming boss can be seen and avoided (Night's Cavalry). A creature already in a
  fight does not roll (promotion would heal it); it rolls once the fight is over.
- **What a tier gives.** Body scale x1.15 / x1.3 / x1.5; health x1.5 / x2.5 / x4; stance x1.5 /
  x2 / x3; blow damage x1.05 / x1.15 / x1.3 (trimmed from x1.15 / x1.3 / x1.5 on 2026-12-10, when
  Souls strikes grew 20 %). Kept modest: Diablo's lesson is that a tougher monster should be one
  with more moves, not one with mountains of health. When AutoBalance gives a promoted creature a
  new health pool (the party size changed), the tier is put back on top of it.
- **Announcement.** Every promotion tells Souls players within 200 yd, in the tier's colour, with
  its first affix as a word and its compass direction from each player: "A hardened X lurks to the
  west.", "A dread burning X stalks to the north.", "A hulking storm-wreathed X prowls to the
  northeast." Escorts are not announced; inside a dungeon only a Tyrant is.
- **Marks** (tier mark, affix rings, escort strands) are sent to each Souls player within 200 yd
  by name; the looks script alone reaches 80 yd.
- **Roaming.** A boss walks a loop of four points around its spawn (25 yd), out of combat, in the
  open world only: inside a dungeon instance it holds its post. The loop is laid out the first
  time it stands near its spawn. It returns home on evade as any creature does, untouched by the
  loop, and resumes 4 s after getting there. A script reload sends a roamer home.
- **Moves, by category** (Diablo groups monster affixes so bad combinations cannot stack; here a
  creature draws at most one move from each category):
  - gap closer: **leap** (a jump onto the target, then a fast slam) or **charge** (a flat dash,
    then a long thrust); never out of a root, and not across a height gap over 8 yd (leap) or
    3 yd (charge);
  - area: **shockwave** (a slam with +4 yd reach and a long windup);
  - hold: **grab** (a narrow thrust that, on a hit, stuns 1.5 s and hits for 1.7x; spell 56
    "Stun", lifted early).
  Rare: one move. Elite: two moves and one combo. Boss: all categories it can roll and two combos.
- **Combos.** Strings of 2-4 of the three shapes (sweep, thrust, slam) with 250-500 ms gaps:
  each blow is a normal telegraphed strike, so the client needs nothing new.
- **Phases (boss).** At 60 % health: stance refills, windups x0.85, it learns one more combo and
  an emote marks the change. At 30 %: windups x0.75 and blows x1.2.
- **Loot** (rebalanced 2026-12-12 on the owner's word: fewer stones, more money, better gear). Numbers
  are in `K` (`RICH`, `CATALYST`, `STONE_CHANCE`, `GEAR_CHANCE`). Escorts get none of this.
  - Corpse money: the creature's own gold plus x5 / x10 / x20 of it for rare / elite / boss, its gold
    counted as at least level^2 / 2 + 5 x level copper and at most 2 x level^2.
  - Corpse items: the creature's own chance of a green, a blue and an epic (bags, weapons, armour,
    recipes; never quest items) is x5 / x10 / x20, at most one extra of each. Its loot tables are
    read once per creature; one with less good loot than 2 % green and 0.2 % blue counts as those.
  - 20 %: one more random green (3 in 4) or blue (1 in 4) bind-on-equip item of the creature's level.
  - Stones and catalysts, never above 10 % each, charms included: a catalyst 3 / 4 / 5 % (doubled at
    most by `catalyst_find`), a Memory Stone 5 % (same), a Moveset Stone 10 %, a Skill or Attunement
    Stone 4 / 4 / 10 %, Enchanting Stones 0 / 10 / 10 % (one from an elite, three from a boss).
  - A boss also gives one weapon or armour piece with extra enchants, every time. Weapons and armour
    looted from a promoted corpse gain an extra enchant; trade goods may come twice, stones never.

## How it is built

*Builder's call*, approach A of the three laid out (server-only, reusing the three telegraphs;
client pass B left for later; C++ promotion C dropped): one new ALE script,
`integrations/ale/rustwrath_souls_bosses.lua`, live-reloaded, no client build.
`rustwrath_souls.lua` gains a small hook table, `RUSTWRATH_SOULS.boss`, called (in `pcall`) at
four points: `adopt` (tier stats), `start_strike` (the plan: kind, windup, reach, weight, combo
gap), `resolve_strike` (a landed special) and the tick's out-of-reach branch (gap closers).
Without the boss script the souls script behaves as before. `rustwrath_random_enchants.lua`
exports its level-safe enchant picker for the loot.

Every change to a creature (scale, max health) is recorded and restored on death and on a
script reload.

## Batch 2 (built 2026-12-09)

[promoted-creatures-batch-2.md](promoted-creatures-batch-2.md) is built: tier marks, affix rings
and special-move telegraphs (server-drawn over RWSFX), escort packs, elemental affixes, and the
wanted board (`rustwrath_souls_bounties.lua`). How it was built and the builder's calls are in
that document's "As built" section.

## Left for later

Still later: a nameplate tier marker (needs a client build), Nemesis bosses that
remember and hunt the player, flee/enrage/ambush behaviour.
