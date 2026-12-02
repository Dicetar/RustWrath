# Experimental alchemy: the essence system and brewing (design)

Status: **proposed design, 2026-12-02.** Nothing here is implemented. Numbers are first estimates
for tuning in play. Owner questions that change the design are at the end.

## The idea in one paragraph

Every ingredient in the world (herbs, monster parts, grey junk) carries hidden **essences**. At
any cooking fire you throw 2–4 ingredients into a pot. Their essences add up, and the total is
compiled into a real effect. You don't learn recipes; you find them by tasting, brewing and
writing down what happened. Opposing essences make a brew unstable: it may blow up in your
face, or come out stronger than anything a safe recipe makes. Each brew goes into a belt and can
be **drunk, thrown, rubbed on your weapon or fed to a monster**. The same liquid does four
different things. The first character to brew a new kind gets their name on it, and WM gives it
a name and a line of lore.

## What makes it different from stock alchemy

- **No recipe list.** The outcome comes from essence arithmetic, not a lookup table, so combos
  nobody planned still produce something.
- **The world is seeded.** Exact essence values come from a server-wide seed, so outside
  knowledge (wikis, other servers) doesn't help. Themes stay readable: Peacebloom leans to Life,
  but how much and what else it hides is yours to find.
- **Risk is a choice.** A safe, pure brew is reliable. A brew with clashing essences is a gamble
  that pays out in power.
- **Four uses for every brew.** Drinking is the least interesting of them.
- **The world remembers.** Discoveries, mishaps and mutated monsters go into WM's journal as
  events, and WM can tell stories with them.

## Essences

Twelve essences in six opposed pairs. A brew holding both sides of a pair is unstable.

| Pair | | |
|---|---|---|
| 1 | **Fire** | **Frost** |
| 2 | **Life** | **Rot** |
| 3 | **Light** | **Shadow** |
| 4 | **Swift** | **Heavy** |
| 5 | **Mind** | **Wild** |
| 6 | **Storm** | **Earth** |

## Ingredients

An ingredient has 2–3 essences, each with a magnitude of 1–3. Usually one essence is hidden
deeper than the others: the **quirk**.

- **Authored ingredients.** A table of the common Northshire and Elwynn ingredients (herbs,
  candles, meat, fins, pelts, linen, eggs and similar drops) gives each its *themes*: which
  essences it carries. The world seed picks the magnitudes and the quirk. Peacebloom always
  leans to Life and Light, but the seed decides the numbers and what the third essence is.
- **Derived ingredients.** Any other eligible item gets its essences from its template: class
  and subclass (meat leans Life and Wild, ore and stone Earth and Heavy, bone Rot and Shadow,
  feathers Swift and Storm, cloth Light and Mind), name keywords ("Flame", "Frost", "Venom",
  "Spider", "Shadow"…) and quality. A hash of the seed and the item entry adds the quirk. Every
  junk drop becomes something to experiment with.
- **Eligible items:** consumables, trade goods, reagents and grey or junk items. **Excluded:**
  equippable gear (that's the Enchant Bottle's material), quest items, keys, containers and
  bound unique items.

## Learning: what you know about an ingredient

Each character keeps a notebook. For each ingredient it shows the essences you've found, and a
"?" for each one you haven't.

- **Tasting** (from the cauldron window, also away from a fire) eats one ingredient. It reveals
  its strongest unknown essence and gives you a weak drink effect of that essence. Tasting
  something Rot-heavy hurts.
- **Brewing** reveals each used ingredient's essence that became the brew's main essence or its
  rider (see the compiler below).
- **Alchemy skill** (stock skill 171) speeds it up. From 150, a brew reveals every essence of
  the ingredients used, quirk included.
- **WM hints** (phase 3): books, rumors and NPC lines that reveal essences, so the world teaches
  alchemy.

## Brewing

**Where:** near a cooking fire or an alchemy lab: a campfire, an inn hearth, a player-lit Basic
Campfire. In the Elden Ring control layout, the interact key on a fire opens the cauldron.

**Slots:** 2 ingredients without the Alchemy skill, 3 with it, 4 from skill 150. Every ingredient
put in is used up.

**The compiler** is deterministic and runs on the server. The LLM has no part in it.

1. **Sum** the essence vectors of the ingredients put in.
2. **Instability** = for each opposed pair, `2 × min(a, b)`, plus 1 for each distinct essence
   past the third.
3. **Primary** = the strongest essence. Ties go to the one in the first ingredient slot, so the
   player keeps some control.
4. **Rider** = the second-strongest essence, if it's at least half the primary. A rider adds its
   own effect for the same use, at a third of the potency.
5. **Potency** = the primary's total (1–12).
6. **Mishap roll:** chance `10 % × instability`, at most 75 %.
   - **Mishap:** the pot goes off (see Mishaps). No brew.
   - **Survives an instability of 1 or more:** the brew is **volatile**, with potency × 1.5.
7. **Purity:** a brew with one essence and nothing else lasts 1.5× as long.
8. **Doses:** 3 per brew, +1 at Alchemy 150, +1 at Alchemy 300.

**The kind** of a brew is (primary, rider, potency band), with bands 1–4, 5–8 and 9 and up (a
volatile brew's effective potency can pass 12). That gives 432 kinds (12 primaries, 11 riders
or none, 3 bands). Different ingredients can make
the same kind. A kind is what gets discovered and named.

## The belt and the four uses

A belt with **4 slots**, each holding one kind with its doses (at most 10). Every slot has a
chosen **use**, which can be changed out of combat. The quick-use key uses the selected slot (it
replaces `use_item`/R while the Souls mode is on; the cycle key is an owner question). Using a
dose locks you for 1.5 s, and each slot has a 20 s cooldown.

| Use | Target | Shape |
|---|---|---|
| **Drink** | You | An aura on you, 15–60 s |
| **Throw** | A point up to 25 yd away (the lock-on target, else along the camera) | A splash of 6 yd radius |
| **Coat** | Your weapon | 60 s; hits fill a **buildup** meter on the creature you hit, and at 100 it **bursts** |
| **Feed** | A creature within 5 yd | A **mutation** until it dies or 2 min pass (not on bosses; elites for half as long) |

### What each essence does

Amounts scale with character level and potency. Hostile throws and bursts never hit players.
**A beneficial throw hits everything in the splash, enemies included**: that's part of the fun.

| Essence | Drink | Throw | Coat (burst) | Feed (mutation) |
|---|---|---|---|---|
| **Fire** | Your hits deal extra fire damage | Firebomb: fire damage plus a burn | Ignite: a big fire DoT | Pyre-gut: it burns and scorches its own allies near it |
| **Frost** | Frostskin: armor up, melee attackers slowed | Rime: slows everything in the splash | Freeze: stun 2 s, takes +20 % damage | Brittle: crawling slow, and your next heavy hit shatters for bonus damage |
| **Life** | Mending: heal over time | Bloom: heals everyone in the splash (enemies too) | Leech: no burst; every hit heals you a little | Overgrowth: ×1.5 size and +50 % health; +50 % XP when it dies |
| **Rot** | Plague-blood: what hits you is poisoned | Miasma: a poison cloud | Blight: a DoT, and it takes 50 % less healing | Bloat: it explodes on death and hurts the creatures around it |
| **Light** | Radiance: reveals stealthed units near you; you can't hide | Flash: creatures in the splash are disoriented 3 s | Smite: holy damage, double against undead and demons | Beatific: pacified (won't fight) for 30 s |
| **Shadow** | Umbral: suspicion rises half as fast while crouched | Gloom: creatures in the area can't see; suspicion can't rise there | Dread: fear 3 s | Haunted: it turns on its own pack |
| **Swift** | Quicksilver: run speed up, stamina refills faster | Gust: knocks units away from the point | Light swings cost less stamina | Skittish: it flees, then comes back with friends |
| **Heavy** | Ironhide: poise up, armor up, slower | Gravity well: roots the splash 3 s | Crushing: ×1.5 stance damage | Leaden: rooted, attacks slower |
| **Mind** | Clarity: mana regen; your next brew reveals every essence used | Confusion: creatures attack random targets | Daze: interrupts its strike windup | Charmed: fights for you for 30 s |
| **Wild** | Beast-blood: a random beast form with a stat swing | Wild growth: vines root everything, you included | Savage: a bleed | Feral: bigger, double damage, attacks the nearest thing |
| **Storm** | Charged: melee attackers take nature damage | Thunderclap: damage that chains to 3 targets | Shock: stun 1.5 s | Lightning rod: it zaps whatever is near it, allies included |
| **Earth** | Stoneskin: big armor, slower | Quake: interrupts and staggers the splash | Earthen: stance damage and a guard break | Petrify: stone for 8 s; heavy hits do more to it |

Buildup: each hit adds `motion value × coat potency × 2.5`. A light hit at potency 4 fills the
meter in about ten hits. The meter is per creature and decays after 5 s without a hit.

### Mishaps

The clashing pair decides what goes wrong. Mishaps hurt but never kill: self-damage stops at
30 % of maximum health.

| Clash | Mishap |
|---|---|
| Fire / Frost | Steam burst: fire damage to you and everyone within 5 yd |
| Life / Rot | Giant (×1.5 size, slower) or tiny (×0.6, faster) for 2 min |
| Light / Shadow | Flicker: you glow for 2 min (no stealth, everything sees you) |
| Swift / Heavy | Lurch: a random 10 yd blink, then rooted 3 s |
| Mind / Wild | Sheep: you're polymorphed for 10 s |
| Storm / Earth | Grounded: lightning strikes you, damage and a 2 s stun |

With several clashing pairs, the largest one decides (ties: the first in the table).

## Discovery, names and the codex

- A kind no character has brewed before is a **discovery**. The server records the discoverer,
  the place and the time, and the codex (a notebook tab) lists every discovered kind on the
  server, with its discoverer.
- **Placeholder name** right away, built from the parts: *Volatile Ember-Swift Draught*.
- **WM's name** arrives later (phase 3): WM reads unnamed kinds, and its LLM writes a name of at
  most 40 characters and one line of lore from the essences, the place and the discoverer.
  The server cleans the text (length, printable characters, no markup) before showing it. The
  LLM only names; what a brew does never depends on its output.
- Discovering a kind for a use (first throw of it, first feed) also counts, and adds a line to
  the codex.
- A new discovery raises the stock Alchemy skill by 1 (owner question).

## Where it lives

Everything follows the Enchant Bottle's pattern
(`integrations/ale/rustwrath_enchant_bottle.lua` and `crates/benilla-app/assets/ui/EnchantBottle.xml`):
server rules in ALE Lua, a RustWrath window talking to the script over addon whispers to
yourself, state in DB tables the script creates on load. **Phases 1–3 need no server rebuild and
no restart.**

| Layer | Owns | Where |
|---|---|---|
| Server rules (ALE Lua) | Essences, compiler, mishaps, belt, the four uses, buildups, mutations, DB writes | `integrations/ale/rustwrath_alchemy.lua` (+ an ingredient data file) |
| RustWrath client | Cauldron and notebook window, belt HUD, quick-use and target point, throw arc and splash visual, custom buff icons for alchemy auras | a `Cauldron.xml` panel like `EnchantBottle.xml`; HUD next to the Souls stamina bar |
| WM (Python) | Names, journal events, hints, signature recipes | wm-project, phase 3, its own task |

**Stock clients:** the server still applies everything, but there's no window. A stock client
only gets chat lines. Stock-client parity isn't a goal (owner decision 5).

**Visible effects:** each alchemy aura is shown as a buff the RustWrath client draws from the
script's messages, so no client patch is needed. Server effects use ALE's direct operations
(damage, heal, speed, scale, root, display id, faction) plus a short vetted list of stock spells
for effects the core does better (polymorph, fear, stun, knockback). Each stock spell used is
checked in Spell.dbc for side effects before it goes on the list.

### Wire protocol: prefix `RWALCH`

Client to server: `HELLO`; `OPEN`; `TASTE <bag> <slot>`; `BREW <bag:slot> <bag:slot> […]`;
`BELT <slot> <use>`; `USE <slot> [<guid> | <x> <y> <z>]`; `CODEX <page>`; `KIND <id>`.

Server to client: `STATE <fire 0|1> <slots>`; `KNOWN <entry> <essence:magnitude|?>…`;
`BELT <slot> <kind> <doses> <use> <cooldown-ms>`; `RESULT <kind> <potency> <volatile>`;
`MISHAP <type>`; `AURA <id> <kind> <use> <ms>` / `AURA_END <id>`; `BUILD <guid> <essence> <0-100>`;
`NAME <kind> <text>`.

Messages stay under 255 bytes. The server re-checks everything the client claims: fire range
on `BREW`, distance (25 yd) and line of sight on a throw point, 5 yd on a feed target, doses and
cooldowns. The server is private and trusted, as in the Souls design, so the checks are about
sanity, not anti-cheat.

### Data

**World DB** (shared; WM reads it):

| Table | Holds |
|---|---|
| `rw_alchemy_world` | The seed and the format version. The seed is set once, on first load |
| `rw_alchemy_kind` | id, primary, rider, band, placeholder name, WM name and line, discoverer guid and name, place, time, uses discovered |
| `rw_alchemy_event` | Append-only: discovery, mishap, feed, kill of a mutated creature, with guid, kind, map/zone/position and a JSON detail. WM's feed: it senses, the DB holds, WM reads |

**Characters DB:**

| Table | Holds |
|---|---|
| `rw_alchemy_known` | guid, item entry, essence, when revealed |
| `rw_alchemy_belt` | guid, slot, kind, essence vector, potency, volatile, doses, use |

Live and short-lived state (auras, buildups, mutations) stays in Lua memory. It ends when the
player logs out, when the creature dies or resets, or when the Lua state reloads, and the
script undoes each change it made (scale, faction, speed).

### Hooks into the Souls mode (phase 2)

- Coats listen to `PLAYER_EVENT_ON_DAMAGE` on their own, so they work with stock and Souls
  combat alike.
- Crushing, Earthen and Daze need the Souls script: they add stance damage and cancel a strike
  windup. `rustwrath_souls.lua` exposes two small global functions for this, and the alchemy
  script calls them only if they exist.
- Quicksilver's stamina, Ironhide's poise and light swings costing less stamina are client
  numbers (stamina and poise are client-only). `AURA` messages carry the modifier and the client
  applies it.
- Umbral, Gloom and Radiance feed the crouch-stealth suspicion that `rustwrath_souls.lua`
  already computes. That's a third exposed function.

## Phases

| Phase | Delivers | Live on the current server? |
|---|---|---|
| **1. Brew and drink** | Essences, authored and derived ingredients, tasting, cauldron at fires, compiler, mishaps, volatility, belt, **drink and throw** for all 12 essences, kinds and codex with placeholder names, notebook | Yes: ALE plus the client |
| **2. Coat and feed** | Buildups and bursts, mutations, the Souls hooks, throw splash shown to nearby RustWrath players | Yes |
| **3. WM as author** | Names and lore, journal events turned into stories and rumors, hint books and NPC lines, **signature recipes** (see below) | Yes: WM writes DB rows; books and gossip reload live |
| **4. After a server start** | Brews as real items you can trade, using the 800000–804999 usable pool, and cleaner auras from the 850000+ spell shells (see `integrations/sql/DUMMY_POOLS.md`) | No: the pool rows load at the next start, which is never forced |

**Signature recipes (phase 3):** WM can write rare, special outcomes for one exact set of
ingredients, such as a legendary brew behind a rumor chain. WM's LLM chooses only from this
document's effect catalog, within the same numeric caps, and saves the result as a data row. The
script checks it, and unknown effects or out-of-range numbers are refused. The LLM proposes;
the rules and the DB stay the truth.

**First owner check (phase 1):** at a Northshire campfire, taste a Peacebloom and see Life
revealed. Brew two herbs and drink the result. Throw a Fire-led brew at a kobold. Force a clash
and live through the mishap. Find the discovery in the codex under your name.

## Open questions for the owner

1. **Who can brew?** Proposed: anyone. The Alchemy skill adds slots and reveals more, and
   discoveries raise it.
2. **Can volatile doses misfire when used**, or only at the pot? Proposed: only at the pot for
   now.
3. **Friendly fire:** beneficial throws also heal and buff enemies (proposed). Should hostile
   throws hit other players during a duel?
4. **One seed per server or per character?** Proposed: per server, so the codex, discoverer
   names and rumors mean something.
5. **Belt binds:** R uses the selected slot; which key cycles slots?
6. **Feed on elites and bosses:** proposed elites for half as long, bosses never. Too timid?
