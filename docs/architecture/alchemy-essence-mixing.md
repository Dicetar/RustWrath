# Alchemy: essence mixing (redesign, 2026-12-04)

Status: **owner-approved design** from a grilling session on 2026-12-04. It replaces the mixing
half of [alchemy-experimental-brewing.md](alchemy-experimental-brewing.md) (qualities, families,
synergies, the old compiler and distillation). That doc's bases, effect engine (spell shapes,
throws, Ward, timers), items and window stay. Research behind the effect menu:
`.scratch/project-b/research/alchemy-effect-catalog.md` (690 effects, 41 hidden-unique candidates,
86 modifiers) and the three `feasibility-*.md` reviews beside it.

## The idea

Work backwards from designed effects instead of mixing chaos. Reagents carry a few **essences**
in amounts; designed **recipes** of essences form **effects** (states like burn, slow, float,
leech, shield) whose **tier** comes from how much formed; the alchemist's skill decides how many
of the formed effects activate. **Catalysts** change every active effect. Experiments brew
knowledge.

## The brew

- **Form slot**: a stack of the vessel item; the vessel decides the delivery (potion, flask,
  smoke, trap, oil, salve, elixir — the bases of the old doc). One brew per vessel, all the same
  brew; vessels per pot are capped by skill (below).
- **6 reagent slots**, each a stack of 1-5 of one reagent (or extract).
- **5 catalyst slots**, one catalyst item each; any catalyst, cap catalysts included. A second
  copy of the same modifier does nothing (the window says so); cap catalysts add up.

## Essences (13, four categories)

| Category | Essence | Also covers |
|---|---|---|
| Elemental | **Heat** | fire, burning, embers, smoke, explosions |
| | **Cold** | ice, frost, chill, water, mist |
| | **Storm** | lightning, wind, air, thunder |
| | **Earth** | stone, weight, roots, metal, ground and surfaces |
| Body | **Life** | healing, growth, vigor, blood, bonds, hunger, soul |
| | **Decay** | poison, rot, disease, withering, corrosion |
| | **Motion** | speed, pushes, space, teleports, swaps, distance |
| Spirit | **Light** | holy, radiance, revealing, purity, stars |
| | **Shadow** | darkness, fear, stealth, void, absence, moon |
| | **Mind** | thought, charm, confusion, sound, voice, silence, words |
| Principle | **Time** | delay, rewind, pause, aging, ripening, stasis |
| | **Law** | rules, oaths, conditions, order, balance, prices |
| | **Chaos** | randomness, fate, luck, debt, wealth, the fey |

## Reagents

- Each reagent kind carries **1-3 essences**, each with an amount per unit from **-5 to +10**
  (bigger magnitude, rarer).
- The **main essence is authored** from what the item is (Peacebloom Life, Firebloom Heat, iron
  Earth). The **world seed rolls** its amount (rarer reagents higher) and 0-2 secondary
  essences, tilted by the reagent's **category**:

  | Category | Leans toward |
  |---|---|
  | Herbs | Life, Decay, Mind, Light |
  | Mushrooms | Decay, Shadow, Mind |
  | Ore, bars, stone | Earth, Heat, Cold |
  | Gems | Light, Law, Time |
  | Meat | Life, Heat |
  | Fish | Cold, Motion |
  | Beast parts (fang, claw, hide, scale) | Motion, Life, Earth |
  | Feathers | Motion, Storm |
  | Bones, undead parts | Decay, Shadow, Time |
  | Insect parts | Decay, Chaos, Motion |
  | Elemental motes | their own element, strongly |
  | Dusts, enchanting materials | Law, Chaos, Mind |
  | Blood, ichor | Life, Chaos |

- About **1% of reagent kinds** (seeded, per kind: stacks can't carry per-item properties)
  secretly carry a **rare or legendary catalyst property**. It can only be discovered when
  Herbalism + Mining + Enchanting + Alchemy is **400 or more**.

## Forming effects

1. **Totals**: every essence's total over the pot (units x amount, extracts included). A total
   below zero counts as **zero**; the overshoot adds to volatility.
2. **Recipes use essences up.** Biggest recipes form first: hidden uniques, then 3-, 2-, then
   1-essence recipes; within a size, the one that can form the most sets first. A recipe forms
   `floor(min(total[e] / ratio[e]))` **sets** and removes them from the totals. Leftovers fall
   through; what's left at the end is **leftover** (adds to volatility).
3. **Recipes are seeded**: each effect has an authored **anchor** essence (Burning always
   involves Heat); the seed rolls its partners and ratio.
4. **Tier** from sets (wide bands): T1 1-3, T2 4-7, T3 8-13, T4 14-21, T5 22+. Single-essence
   recipes need about twice the sets per tier.
5. **Activation**: formed effects are ranked by sets; only the top N activate.

## Skill

| Alchemy | Active effects | Highest tier | Vessels per pot |
|---|---|---|---|
| 1-149 | 3 | T3 | 2 |
| 150-299 | 4 | T4 | 3 |
| 300+ | 5 | T5 | 5 |

- An effect formed above the tier cap is **clamped**; the excess adds volatility.
- **Ties at the cut**: below 300 one is picked at random; at 300+ they **overload** (all tied
  activate) and the brew gains volatility.
- **Cap catalysts** adjust the active count after the table: Potent +1 each, Impotent -1 each
  (minimum 1).

## Volatility

One score from: negative overshoot, tier-clamp excess, overload, and leftover essences at half.
Skill 300+ cuts it by a quarter. Stabiliser and Wild catalysts move it.

| Score | At brewing | When used |
|---|---|---|
| 0-9 | stable | stable |
| 10-24 | brew is **Volatile** | misfire chance (extra effect, splash at your feet, cloud at your feet) |
| 25+ | a roll, likelier the higher it is: the pot turns to **sludge**, with a hint | — |

## Catalysts

- A catalyst's modifier changes **every active effect** of the brew (duration, area, Ward flip,
  delay, echo, contagion, mirror, sticky, ...); mixing catalysts act on the essences in the pot;
  cap catalysts change the active count.
- **Common and uncommon** catalysts are **existing items** with a new use (looted or bought).
- **Rare and legendary** catalysts are **new items** from rare and elite mobs, chests, fishing,
  and distillation; plus the ~1% hidden catalyst property on ordinary reagents.

## Knowledge

- **Experiments brew knowledge**: every recipe forms whether known or not; the first time an
  effect forms is a **discovery** (notebook, skill-up).
- **Brewing teaches by results**: a formed effect reveals which reagents in the pot gave which of
  its essences (the essence becomes known on that reagent, **without its amount**).
- **Distillation** (at a lab or a cooking fire) picks **one** of the reagent's essences at
  random, weighted by the size of its amount (negatives included), reveals it **with its amount**,
  and gives an **extract of exactly that essence**: a pure, precise ingredient (a negative
  extract is a clean canceller). At 400+ combined skill the hidden catalyst property joins the
  roll with a small weight; hitting it reveals it and gives a catalyst extract.
- The window's preview names discovered effects and their tier; an undiscovered one shows as
  "???" with its size.

## Tooltips

Only what *you* know shows; **nothing unknown shows**. A reagent's tooltip gets an essence line
of small, clearly readable icons in category colours (amounts once distilled, negatives red);
a discovered catalyst property adds a line in its rarity colour; catalysts show their modifier
in words; hovering an icon names the essence and its category.

## The effect menu

The research catalog minus the owner's NO list: borrowing a body (possession), player-controlled
clones, on-the-fly model editing, anything needing a C++ server change. **Script polymorph is
allowed**: curated existing creature models, always on a timer, undone on death, logout and
reload, skipped while mounted or shapeshifted.

## Changeover

Full backup of the old alchemy, then a **hard reset**: old brew, extract and sludge items removed
from every character, owed extracts, notebooks, qualities, synergies and item rows deleted. The
effect engine (spell shapes 858000+, throw spells 858100-858102) stays.

## Delivery: ten waves

No owner test per wave: each ships after a brief review by subagents, then goes live.

1. Backup and reset; the mixing engine (essences, reagent profiles, seeded recipes, forming,
   tiers, caps, volatility, distillation into extracts, discovery); window slots; tooltip icons;
   the old 51 qualities re-expressed as effects; the common catalysts plus Potent and Impotent.
2. Damage, decay and wounds; healing and life (catalog A, B).
3. Movement and space; control and binding (C, D; scripted player movement after a live check).
4. Rules and conditions; time and fate (H, G).
5. Defence, links and wards; bargains; magic and abilities (N, Q, P).
6. Area and surface; stealth and light; chaos (J, M, O).
7. Mind and social; transformation and body, polymorph included (F, I).
8. Economy, loot and crafting; AI-driven summons and companions (L, K).
9. Client pieces (screen overlay, per-unit overrides, input lock, mirror-image rendering), then
   perception (E) and every GO+C effect.
10. Hidden uniques, rare and legendary catalysts, the remaining modifiers, the simplified
    versions, a balance pass.

## Wave 9 client protocol

The server sends addon whispers to the local player using prefix `RWALCH`. The payload is
TAB-separated, with exact, case-sensitive command and kind names:

```text
CFX<TAB>spell_id<TAB>tint<TAB>r,g,b,a
CFX<TAB>spell_id<TAB>black
CFX_CLEAR
```

`spell_id` is a nonzero decimal u32. Tint components are decimal bytes from 0 to 255,
including alpha. `black` takes no parameters. A registration replaces any previous effect for
that spell. Malformed or unknown messages are ignored. `CFX_CLEAR` removes all registrations.
Only addon whispers whose sender GUID is the local player are accepted. Registrations clear on
logout, disconnect and map change, so the server must send them again after those events. While
the local player has registered auras, the effect for the lowest spell ID takes precedence. The
screen effect covers the world beneath the UI, keeping the minimap and V-key nameplates visible.

These additions introduce a resource and system and require a client restart.

## Wave 10 additions (built, 2026-12-04)

- **Hidden unique recipes.** A data row with `unique = true` and four or five `essences` gets a
  recipe of exactly those essences; the ratios roll from the row's own id and are stored in
  `rw_alch2_recipe` like every other recipe. A stored unique row that is short (under four
  essences) or names a different set is re-rolled and replaced (uniques were never live). Sizes
  4-5 form before the ordinary 3-, 2- and 1-essence recipes; tiers, leftovers, caps, ties and
  volatility work as above. An undiscovered unique shows as ??? in the preview; the primer's
  anchor pages leave uniques out, and the notebook shows one once it is discovered.
- **Cap catalysts (act in the pot after the effects form).** Net Sieve (common, Wool Cloth) drops
  one random effect; Prune Ash (rare, 814300) drops the weakest and raises the rest a tier;
  Throne Room Crown (rare, 814301) gives the strongest a second slot and a tier; King's Court
  Signet (legendary, 814302) wakes only the strongest, two tiers higher; Exhaust Crack (rare,
  814303) wakes two more and never lets the pot turn to sludge; Fusing Salt (rare, 814304) merges
  the two weakest into one; Unravel Thread (rare, 814305) adds a lesser cousin of the strongest;
  Dregs Salt (uncommon, Forest Mushroom Cap) wakes one T1 effect from the biggest leftover. A pot
  never wakes more than eight effects; a second copy of one cap catalyst does nothing.
- **Mixing catalysts (act on the essences before forming).** Double Essence (uncommon, Iridescent
  Pearl) doubles the largest essence; Hinge Stone (uncommon, Vision Dust) swaps the two largest;
  Copper Mirror (rare, 814306) counts the largest reagent twice and eats the smallest as its fee
  (only when there are two or more reagent slots). The new cap and mixing items use 814300-814306;
  814000 and 814001 remain Potent and Impotent.
- **Drop sources.** Every new rare catalyst item can drop (Potent, Impotent, the wave 10b rows
  and the cap/mixing rows). Rare catalysts share a 2% roll on every rare or elite kill; legendary
  ones share a 0.2% roll and only drop from rare elites and dungeon or raid bosses. The existing
  level-gap rule (killer no more than 10 levels above the creature) still applies. Chests and
  fishing pools also give a 1% chance at a rare catalyst per item looted (through
  `PLAYER_EVENT_ON_LOOT_ITEM` and the loot source's GUID); they never give a legendary one.

## Wave 1 build spec

### Ids

| What | Band |
|---|---|
| Brew items | 812000-812899 |
| Sludge items | 812990-812999 |
| Extract items (one kind per essence and amount) | 813000-813999 |
| New catalyst items | 814000-814199 (814000 Potent, 814001 Impotent) |
| New effect shapes (later waves) | spell_dbc 858200-859999 |

Old band 811000-811999 is retired by the reset.

### Server (`integrations/ale/`)

- `rustwrath_alchemy_data.lua`: essences (ids `heat cold storm earth life decay motion light
  shadow mind time law chaos`, names, categories, colours, icons), reagent categories and their
  leanings, authored main essences (category defaults plus name keywords plus a hand table for
  the Northshire/Elwynn primer herbs), effects (wave 1: the 51 old qualities with their old ids,
  names, texts, Ward forms, harmful flag, and an anchor essence = their old family's essence),
  catalysts (modifier id, rarity, text, existing item entries for common ones; 814000/814001).
- `rustwrath_alchemy.lua` (rewritten engine; the old one is in git and in the backup): seed,
  reagent profiles, recipes, forming, ranking, tiers, volatility, brewing into items (one per
  vessel), distillation into extracts, knowledge tables, notebook, primer pages for the new
  rules, item use (unchanged path: E.apply / throws), the hidden catalyst property, Potent and
  Impotent drops (2% from rare and elite kills), and the reset of the old alchemy.
- `rustwrath_alchemy_effects.lua` stays the effect engine; catalysts reach it as the brew's
  modifier entries (Ward, Linger, Fierce, Spread, Echo, Delay, Sticky, Contagion, Mirror,
  Hidden), new tier t maps to strength `{3, 4.5, 6, 7.5, 9}[t]` (`{1.5, 3, 5, 7, 9}` until
  2026-12-06; see "Tuning pass").
- Character tables: `rw_alch2_reagent` (guid, entry, essence, amount_known), `rw_alch2_effect`
  (guid, effect), `rw_alch2_catalyst` (guid, entry), `rw_alch2_note` (guid, entry, text); world:
  `rw_alch2_world` (seed), `rw_alch2_item` (hash, entry, kind, form, data, name).

### Protocol (prefix `RWALCH`, TAB-separated, addon whisper to oneself)

Client to server:

```
HELLO | OPEN                                    -> STATE, CATS, KNOWN..., KNOWN_END
PREVIEW <form> <vessels> R <entry> <units> ... C <entry> ...
                                                -> PREVIEW_LINE..., PREVIEW_END
BREW    <form> <vessels> R <entry> <units> ... C <entry> ...
                                                -> RESULT..., STATE, KNOWN changes
DISTIL <entry>                                  -> RESULT..., STATE, KNOWN <entry> ..., CATS... (new catalyst extract)
BOOK                                            -> EFFECT..., NOTE..., BOOK_END
NOTE <entry> <text>
PRIMER <page>                                   -> PAGE, PLINE...
```

Server to client:

```
SHOW
STATE <station 0/1> <skill> <active cap> <tier cap> <vessel cap> <combined skill> <gm 0/1> <primer pages>
CATS <entry>:<modifier>:<rarity>:<text>|...     common catalysts everyone knows (several lines if long)
KNOWN <entry> <essence>:<amount or ?>,...[;cat=<rarity>:<text>]
KNOWN_END
PREVIEW_LINE <name or ???> <tier> <sets> <active 0/1>
PREVIEW_END <volatility> <outcome text>
RESULT <ok 0/1> <text>
EFFECT <id> <name> <text>
NOTE <entry> <text>                             the notebook's saved notes, before BOOK_END
BOOK_END <count>
PAGE <page> <title> <lines>
PLINE <page> <index> <text>
```

`KNOWN` is the per-character knowledge the tooltip draws: `?` for an essence known without its
amount. Distillation costs **5 units** of the reagent at a station; the extract's amount is
**5 x** the essence's per-unit amount. The server checks everything the client sends.

### Client (`crates/benilla-app`)

- `assets/ui/Alchemy.xml`: Cauldron page with a form slot (vessel stack, count stepper capped by
  `vessel cap`), 6 reagent slots (units 1-5), 5 catalyst slots, Preview (everyone) and Brew;
  Still page with one reagent slot and Distil; Notebook (effects, reagents' known essences,
  notes); Primer. A `GameTooltip` `OnTooltipSetItem` hook appends the essence line from `KNOWN`
  and catalyst lines from `CATS`/`KNOWN`.
- Rust: render inline textures `|T<path>:<h>[:<w>]|t` in UI text (3.3.5 behaviour; today the
  donor markup draws them as text), so the essence icons are real icons at ~14 px.

## Tuning pass, 2026-12-06

The owner tested brews and asked for every effect to be usable in at least some situation.

- **Audit.** `integrations/ale/audit/` loads the real effect engine and every wave file in a mock
  world (lupa, Lua 5.2), uses each of the 677 effects alone at tiers 1, 3 and 5 on a level 80
  target (a potion drunk, or a flask on a hostile creature, with a second foe and a friend near),
  runs 20-50 s of timers with a hit and a heal every 3 s, and records every cast, damage, heal,
  message and look with its time. `python audit.py <ale dir> <out.tsv>`, then `audit_report.py`
  (effects that did nothing, only talked, or acted late), `audit_compact.py <tsv> <wave>` and
  `audit_line.py <tsv> <wave>...`. It measures what an effect does on use and in a plain fight;
  an effect that waits for a spell cast, a kill, movement or a death shows only its marker.
- **Tier strengths** are `{3, 4.5, 6, 7.5, 9}`. Tier 1 was a sixth of tier 5 (an 8% run speed, a
  4% slow, a 4% miss chance) and is now a third (15%, 15%, 9%). Tier 5 is unchanged. Durations
  follow: tier 1 lasts 104% of the base's time.
- **Cooldowns are per brew.** Every brew's use spell is the same dummy (or its form's throw
  spell) and the core keeps cooldowns per spell, so one potion put every brew on cooldown. The
  script now keeps the cooldown per item entry (`K.BASE_COOLDOWN` x tier) and clears the shared
  spell's cooldown after each cast. The item shows no cooldown sweep; using it early says how
  long is left and keeps the item.
- **A used brew says what it does**: one chat line per effect (name, tier, effect or ward text;
  `K.ANNOUNCE_USE`).
- **Every harmful effect does something to a creature.** Run a second time with a hostile player
  as the target (`audit.py <ale dir> <out.tsv> - foe-player`), the audit named the harmful
  effects that act on a player and not on a creature: ten of 290. The six screen effects of
  wave 9: a blinded creature misses, a nightmare makes it flee, a call makes it wander, heavy
  lids slow its attacks, washed-out sight weakens its blows, cut-off senses leave it lost. And
  Pillar Drift (banished a moment), Clamour (takes more damage), Mana Crystallisation (loses mana
  to the brewer) and Soured Tongue (heals poorly, attacks slowly). Their texts say so.
- Glimmer's and Chattering Ancients' spell power scale with level (the latter was 6-18 at 80).
- **Every effect has a look**: the engine's automatic marks, strands and bursts
  (`rustwrath-sfx.md`, "Automatic looks").
- The use line also names each catalyst and what it does. A brew with Delay (3 s) or Suspension
  Salt (6 s) lands late by design, and read as a slow or broken brew until it was said.

Left as they are: 16 effects the audit saw do nothing and 10 that only say why they did
nothing. The ones read (Many Gods' Prayer, Underdog Banner, Mounting Burden, Magic Drought,
Unwritten Name, Mundane Bane, Venom Kindling, Sealed Flask, and Vigor, Grit and Shade, which
act through Souls) wait for a condition the mock world does not offer: a spell cast, a stronger
foe, a kind of creature, a poison already on the target, a summoned servant. The rest were not
read one by one. Fusion, as a potion, works only on creatures. Damage and healing over time
tick first after 3 s, as stock ones do. No effect's own numbers were changed beyond the ones
named above: the tier lift moves all of them.
