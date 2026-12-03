# Experimental alchemy (design)

> **Superseded in part (2026-12-04):** the mixing — qualities, families, synergies, the compiler,
> distillation, skill caps — is replaced by [alchemy-essence-mixing.md](alchemy-essence-mixing.md).
> The bases, the effect engine, items and the window below still apply.

Status: **owner-approved design, 2026-12-02** (from a grilling session; it replaces the
first draft of the same day). Nothing here is implemented. Numbers marked *(est.)* are first
estimates for tuning in play. The vocabulary (qualities, families, metals, modifiers, reactive
pairs) and the synergy list are in [the catalog](alchemy-catalog.md).

## The idea

Alchemy you can't look up. Every reagent in the world carries hidden **qualities** (warmth,
growth, venom, static…). You pour reagents into a pot in exact amounts, and every quality left
in it becomes an effect on the brew. Cancelling out what you don't want is the craft. Hitting
a hidden ratio makes a **synergy**, a named effect stronger than its parts. Those ratios are the
recipes, and nobody hands them out: they're **professional secrets**, worked out by
experimenting, written in your own notebook and kept from everyone else, much as alchemists do
in Mortal Online 2. Brews come out as real items with names built from their effects, as
Path of Exile does for loot.

Stock Alchemy stays as it is: trainers, recipes and transmutes are still the normal way to
level the profession. Experimental alchemy runs alongside it and needs the profession.

## Qualities and reagents

- **51 qualities in 10 families, plus 10 modifiers** (catalog). Qualities are raw properties,
  not spell effects. Each is written once as an effect primitive (Warmth means heat: it burns
  you, or protects you from fire with Ward), and each base applies it in its own way.
- **Families and metals:** every family has its own metal bar, used in distillation
  (copper for Heat, tin for Cold, and so on).
- **Reagents** carry several qualities, each with a strength from −10 to +10. A negative value
  only subtracts: it cancels that quality in the pot. **Modifiers** sit on reagents alongside
  ordinary qualities (raptor meat might carry Fierce, Haste, Frenzy and Growth), so you can't add
  a modifier on its own.
- **Which items are reagents:** consumables, trade goods, gems, reagents and grey or junk items.
  Equippable gear (the Enchant Bottle's material), quest items, keys and containers are not, and
  neither are the base items and the distilling metals.
- **Where the values come from:** a hand-written theme table for the common Northshire and
  Elwynn reagents says which qualities each one carries. Any other eligible item gets its themes
  from its class, subclass and name keywords. **One seed for the whole server** sets every exact
  strength and adds one surprise quality per reagent. Outside knowledge doesn't help; themes
  keep it learnable.

## The primer

Learning Alchemy gives a **primer**, generated from the seed (first as a tab in the alchemy
window; as a readable book item once items can be added live, H01). It lists:

- every quality, grouped by family, with each family's metal;
- the **themed** reactive pairs (the seed's hidden pairs stay secret);
- the modifiers and the seven bases;
- 2–3 Northshire/Elwynn reagents per family, with their main qualities (no strengths).

It contains **no recipes**. Every synergy has to be found.

## Distillation

Distillation is how you find out what's in a reagent. It needs the Alchemy profession and an
alchemy lab or a cooking fire (any spell-focus object for either), and takes about 5 s.

- **Input:** 5–20 units of one reagent, plus bars of the metal of the family you want to
  extract. The metal chooses the quality. If the reagent has no quality of that family, nothing
  binds: chat says so, and you lose one unit but keep the metal.
- **Amount of metal:** grows with the reagent's rarity *(est.: 1–2 bars per 10 units for
  common reagents, 2–4 uncommon, 4–8 rare)*. The right proportion is **hidden** and set by the
  seed per reagent.
- **Result, always:** your notebook learns every quality the reagent has, with its sign (+/−),
  but not the strengths.
- **Result, extract:** an extract item of the targeted quality, for example *Extract of Warmth
  (7)*. Its strength and how many you get depend on how close your metal proportion was. At
  the perfect proportion the extract carries the reagent's true strength (chat: "the distillate
  runs clear"). Negative qualities give negative extracts, which cancel precisely.
- Extracts are single-quality and of known strength: the precision tool. A recipe needing six
  or more qualities can't be made from extracts alone in five slots, so complex recipes need
  raw multi-quality reagents.

## Brewing

**Where:** an alchemy lab or a cooking fire (campfire, inn hearth, a player's Basic Campfire).
In the Elden Ring control layout, the interact key on one opens the alchemy window.

**The pot:** one **base** slot plus up to **5 reagent slots** (3 at Alchemy 1, 4 at 75, 5 at
150). Each slot takes 1–10 units of one reagent or extract, and **stack size doesn't matter**:
seven non-stackable bones fill one slot, taken from wherever they are in your bags. Everything
in the pot is used up.

**The compiler** is deterministic and runs on the server: the same pot always gives the same
result. Steps:

1. **Sum** every quality across the pot (`units × strength`, signed) and divide by the total
   units. That gives each quality's **concentration**. Concentration is what makes strength
   shared: anything you add dilutes everything already there.
2. **Reactive pairs cancel.** For each pair present with both sides positive, the smaller side
   is subtracted from both. If the larger side is above 3 and the smaller reaches the pair's
   seeded threshold (1–3), the cancellation is **unstable**, and the cancelled amount adds to
   the pot's instability. A side that is net negative never reacts (Warmth 4 against Cold −2 is
   just Warmth 4).
3. **Drop traces:** qualities below 0.5 concentration vanish.
4. **Synergies:** for each synergy whose member qualities are all present, compare their
   proportions with its seeded target. Inside the window, the members merge into one synergy
   effect with strength `sum of members × (1.25 to 1.75 by closeness)`. A quality joins at most
   one synergy; if two compete, the closer match wins.
5. **Effects:** every remaining quality is an effect, and each synergy counts as one.
   Modifiers apply to the whole brew when they reach at least a fifth of the brew's total
   strength, and they count toward the cap too.
6. **Tiers:** each effect gets a tier from its strength. T5 under 2, T4 from 2, T3 from 4, T2
   from 6, T1 from 8 or more *(est.)*.
7. **Cap check:** your **effect cap** comes from Alchemy skill *(est.: 3 at 1, 5 at 75, 7 at
   150, 9 at 225, 12 at 300, 15 at 375)*. Each effect over the cap adds 20% chance of sludge.
8. **Instability check:** a mishap chance of `10% × instability`, at most 75%.
9. **Outcome:**
   - a mishap goes off (see Mishaps), and you get no brew;
   - or **sludge**: you went over the cap, or nothing was left after cancelling;
   - or a **brew**. If it got through a nonzero sludge or mishap chance, it's **volatile**:
     strength ×1.25, with a misfire chance on every use (5–15%, by how risky the pot was).
10. **Yield:** `total units ÷ 5`, at least 1, plus 10% per 75 skill *(est.)*. A bigger batch
    gives more brews; strength comes from concentration, not batch size.

### What the alchemist is told

Everything goes to **system chat**, so nothing clogs your bags.

- **Brew:** each effect with its tier and the names of any synergies. Never the numbers.
- **Sludge, and near misses:** vague hints that get sharper with skill. "It smells faintly of
  smoke" names a quality that came close to a synergy. "Warmth and Ember almost bind" shows a
  near miss. Higher skill gives "too much warmth".
- **Mishap:** what went off and which pair caused it. Hidden pairs are named only once you've
  set them off.

### Mishaps

The family pair that reacted decides what goes off. Mishaps hurt but never kill: self-damage
stops at 30% of maximum health.

| Reacting families | Mishap |
|---|---|
| Heat and Cold | Steam burst: fire damage to you and everyone within 5 yd |
| Life and Decay | Size flux: giant (×1.5, slower) or tiny (×0.6, faster) for 2 min |
| Light and Shadow | Flicker: you glow for 2 min (no stealth, everything sees you) |
| Motion and Earth | Lurch: a random 10 yd blink, then rooted 3 s |
| Mind and Mind | Sheep: polymorphed 10 s |
| Storm and Earth | Grounded: struck by lightning, damage and a 2 s stun |
| A hidden pair | One of the above, chosen by the seed for that pair |

**A volatile brew misfiring when used** does one of three things: it adds a random extra
effect to this use, it goes off at your feet (its effects as a flask splash on you and around
you), or it smokes up at your feet (its effects as a smoke cloud).

### Sludge

Sludge keeps its base. Used, it does one small random effect in its base's shape. **All sludge
of one base shares one stack.**

## Bases

The base is chosen at the pot, as one stock vendor item in the base slot, and fixes how the
brew is used. **Effects are literal:** a
Warming potion (Warmth) burns *you*, and only becomes fire resistance with Ward (catalog).

| Base | Base item | Use | Shape *(est.)* |
|---|---|---|---|
| **Potion** | Empty Vial | Drink | All effects on you, 30 s |
| **Flask** | Leaded Vial | Throw at a point up to 25 yd away | 6 yd splash, effects for 15 s |
| **Oil / poison** | Flask of Oil | Coat your weapon | 60 s or 20 hits. Harmful effects build up on whatever you hit and apply when the meter fills; helpful effects apply to you on hit |
| **Salve** | Salt | Touch yourself or a friendly unit within 5 yd (2 s) | ×2 duration, ×0.75 strength |
| **Elixir** | Crystal Vial | Drink | All effects on you, 30 min, ×0.3 strength |
| **Trap** | Handful of Copper Bolts | Place at your feet or up to 5 yd | Arms after 2 s, lasts 2 min; the first unit entering 3 yd sets it off, and effects hit everything within 4 yd. At most 3 traps per player |
| **Smoke** | Rough Blasting Powder | Place at your feet or throw up to 20 yd | 8 yd cloud for 30 s, applies effects every 3 s at ×0.3 strength to everyone inside |

**Who's hit:** a splash, trap or cloud hits **everyone** in it. Helpful effects reach every unit;
harmful effects reach every unit the core's own attack rules allow, so hitting a PvP-flagged
player flags you as usual. Careless throws heal the kobolds and burn your pet.

**Amounts** scale with character level: `strength × (4 + 1.2 × level)` per tick or hit
*(est.)*, times the base's factor.

**Cooldowns are per brew:** each distinct brew item has its own cooldown, from its base
(potion 60 s, flask 10 s, salve 30 s, trap 20 s, smoke 30 s *(est.)*) scaled by the brew's total
strength. A new oil replaces the old coat, and an elixir refreshes itself.

## Brews as items

A brew is a **real item**, and every distinct brew has its **own item type**. The brew's identity
is its base, its effects with their tiers, and whether it's volatile. The same pot always makes
the same item type, so identical brews **stack** and can be traded, mailed and auctioned. An
item shows its effects, never its recipe.

- **Names**, as in PoE: one effect gives "Warming Potion". Two give "Searing Flask of Haste"
  (prefix from the strongest, suffix from the next). Three or more give a two-word rare name
  generated from the brew's identity, plus the base: "Grimhollow Tincture (Potion)". The
  tooltip lists every effect and tier, and "Volatile" when it is.
- **Extracts** are items too, one type per quality and strength, and they stack. So is
  **sludge**, one type per base.
- **Creating item types live needs H01**
  ([H01-01 to H01-03](../../.scratch/project-b/issues/H01-01-native-loader.md)). New types go
  through `rw_native.item_template.upsert` into a RustWrath item range agreed in H01-02. Every
  brew item's on-use spell is stock spell 18282 ("Dummy Spell", which already exists on server
  and client), and ALE handles the use by item entry.

## Skill

- **Stock Alchemy** recipes and trainers level the skill as usual.
- **Hard brews:** a successful brew gives a skill-up chance from how close its effect count is
  to your cap. At the cap 100%, one under 75%, two under 25%, further under 0%: stock's
  orange/yellow/green/grey idea, applied to complexity.
- **Firsts:** your first synergy of each kind, and your first distillation of each reagent,
  each give a guaranteed point.
- Skill raises the effect cap, the reagent slots and the yield, and sharpens hints.

## Secrecy

- **No public list and no announcements.** A brew kind exists only for whoever made it or
  bought it.
- Your **notebook** (per character, on the server) holds what you've learned: qualities and
  signs per reagent, extract strengths seen, synergies you've made, plus a free-text note per
  reagent. Recipes are kept by players, not handed out by the game.
- **WM is not involved for now.** Names come from the effects. WM hooks (names for rare brews,
  unique synergies behind rumors, journal events) are a later design.

## Where it lives

Same pattern as the Enchant Bottle (`integrations/ale/rustwrath_enchant_bottle.lua`,
`crates/benilla-app/assets/ui/EnchantBottle.xml`): rules in ALE Lua, a RustWrath window talking
to it over addon whispers to yourself, state in DB tables the script creates on load. **No
server rebuild and no restart**, apart from the H01 native loader, which loads live.

| Layer | Owns | Where |
|---|---|---|
| Server (ALE Lua) | Catalog data, seed, distillation, compiler, mishaps, item creation, the seven bases' effects, buildups, skill-ups, chat feedback | `integrations/ale/rustwrath_alchemy.lua` plus a catalog data file |
| Native (H01) | Creating item types live | `rw_native` (H01-01 to H01-03) |
| RustWrath client | Alchemy window (Cauldron, Still, Notebook and Primer tabs; dragging from bags ignores stack limits), throw and placement targeting, splash/trap/smoke visuals, buff icons for alchemy effects | a panel like `EnchantBottle.xml`, plus HUD and targeting next to the Souls code |

**Stock clients** can use, trade and see brew items (name and description) once they exist, but
brewing and distilling need the RustWrath window. Stock-client parity isn't a goal (owner
decision 5).

**Effects** use ALE's direct operations (damage, heal, speed, scale, root, display id, faction)
and a short list of stock spells for what the core does better (polymorph, fear, stun,
knockback, slow fall, water walking, water breathing). Each stock spell on the list is checked in
Spell.dbc for side effects first. Once H01-05 lands, owned spells can replace them. RustWrath draws
every alchemy effect as a buff from the script's messages, so no client patch is needed.

**Action bars:** brews go on action bars like any item. In Souls mode R uses action button 12;
one added key cycles which brew sits on button 12, from a short list you pick.

### Wire protocol: prefix `RWALCH`

Client to server: `HELLO`; `OPEN`; `DISTIL <bag:slot> <units> <metal-entry> <bars>`;
`BREW <base-entry> <bag:slot>x<units> […]`; `USE <bag:slot> [<guid> | <x> <y> <z>]`;
`NOTE <reagent> <text>`; `BOOK <page>`.

Server to client: `STATE <station 0|1> <slots> <cap>`; `KNOWN <reagent> <quality:sign[:strength]>…`;
`EFFECTS <item-entry> <effect:tier>…`; `AURA <id> <effect> <ms>` / `AURA_END <id>`;
`BUILD <guid> <0-100>`; `PRIMER <page> <text>`.

Messages stay under 255 bytes. The server rechecks everything: station range, units and
items actually in bags, throw distance and line of sight, and cooldowns. The server is private
and trusted (as in the Souls design), so the checks are for sanity, not anti-cheat.

### Data

| DB | Table | Holds |
|---|---|---|
| World | `rw_alchemy_world` | Seed and format version, set once on first load |
| World | `rw_alchemy_item` | Brew/extract/sludge identity hash → item entry, base, effects, volatile and misfire band, generated name |
| Characters | `rw_alchemy_known` | guid, reagent, quality, sign, strength if seen, note |
| Characters | `rw_alchemy_first` | guid, kind (synergy or reagent), id |

Short-lived state (auras, buildups, traps, clouds, misfire rolls) lives in Lua memory and is
undone on logout, death, creature reset or a Lua reload.

## Souls mode hooks

- Oil buildup listens to `PLAYER_EVENT_ON_DAMAGE` itself, so it works in stock and Souls
  combat alike.
- Quake, Weight and Grit (stance damage, poise, guard stamina), and Vigor and Haste (stamina),
  need small hooks: `rustwrath_souls.lua` exposes global functions the alchemy script calls if
  they exist, and stamina and poise changes reach the client through `AURA` messages (stamina
  and poise are client-only).
- Shade, Gloom, Fade and Radiance feed the crouch-stealth suspicion that `rustwrath_souls.lua`
  already computes.

**Status (2026-12-03, source; not yet deployed or seen in play):** `rustwrath_souls.lua` exposes
the global `RUSTWRATH_SOULS`: `modify(unit, name, value, ms)` puts a timed modifier on a unit,
`stagger(unit, stance)` (Quake), `steady(unit)` (Weight, for the knockback code) and
`is_on(player)`. Modifiers end with their time, on death, logout and a Lua reload. The client
learned `AURA <regen|guard|poise> <percent> <ms>` and ends each one by itself too.

| Quality | Souls mode |
|---|---|
| Vigor | Stamina regen +15 % a strength point (to +150 %), client-side |
| Grit | Guarded-hit stamina cost −6 % a strength point (to −60 %), client-side |
| Weight | Poise +10 % a strength point (to +100 %): the player's full poise, a creature's stance; `steady` while it lasts. The slow stays |
| Quake | A creature fighting a Souls player loses its strike windup and takes 8 stance damage a strength point (to 60), which can break its stance. The stock interrupt and stun stay |
| Shade | Crouch-stealth suspicion grows 6 % slower a strength point (to −60 %) |
| Fade | Out of combat: no suspicion at all for 2-6 s. The threat cut stays |
| Radiance | A glowing player cannot crouch-hide; a glowing creature sees hidden players up to twice as far. Its ward keeps a glow from revealing you |

Out of Souls mode these do nothing (Weight's slow, Quake's stun, Fade's threat and Radiance's
stealth detection are stock and stay). Haste's stamina and Gloom's suspicion are not wired yet;
Gloom can use the `sight` modifier.

## Phases

| Phase | Delivers | Blocked by |
|---|---|---|
| **1. Engine and window** | Catalog data and seed, distillation knowledge, compiler, chat feedback, notebook, primer tab, skill-ups. A dry run in the window (GM accounts) shows what a pot would make, for tuning, without using anything up; extracts from distillation are owed and handed out as items in phase 2 | nothing; runs in parallel with H01 |
| **2. Items and bases** | Brew, extract and sludge item types; all seven bases; mishaps and misfires; per-brew cooldowns. **Slice 1 live (2026-12-03):** items, real brewing, extract items, potion/elixir/salve uses with the effect engine (`rustwrath_alchemy_effects.lua`), sludge, mishaps, simple misfires, per-brew cooldowns. **Slice 2:** flask, smoke, trap and oil; knockback; aura timers and tooltips. **Recoil, Gale's push, Gloom, Contagion and Mirror written (2026-12-03, waiting for deploy):** knockback is a self-cast `KNOCK_BACK_DEST` shape in four strength tiers (858054-858057) pushed away from the effect's source (the area's centre, the oil wielder), and Anchored (858058, effect immunity) is its Ward; Gloom (858059, detect range) shrinks a creature's aggro radius and drops the targets it can't see, and Clear Sight (858060) is its Ward; Contagion jumps once to a unit within 5 yd when the effects end; Mirror puts the effects, at half strength, on whoever lands a melee hit | H01-01 to H01-03 (live) |
| **3. Souls and visuals** | Souls hooks (written for Vigor, Grit, Shade, Weight, Quake, Fade and Radiance; see "Souls mode hooks"); throw arc, splash, trap and smoke visuals for RustWrath players. **Aiming live on the server (2026-12-03):** flask and smoke use a ground-targeted throw spell (858100/858101, grenade arc); the RWROW row carries its targeting, so the client's ground cursor shows the splash or cloud circle and the brew goes off where it lands. Traps are aimed too (858102, up to 5 yd); the owner checked flask and trap circles. Gloom and knockback call the Souls hooks when `rustwrath_souls.lua` offers them (Gloom shortens a creature's crouch-stealth sight; a steady unit isn't knocked back) | phase 2 |
| **Later** | Primer as a book item, WM hooks, owned spells (H01-05) in place of stock spells | H01, owner |

**First owner check (phase 2):** at a Northshire campfire, distil Peacebloom with silver and
get an extract. Brew a two-effect potion and drink it. Brew a Warmth potion and feel it burn,
then add Ward and get fire resistance. Throw a flask that heals a kobold. Push past your effect
cap and get sludge with a hint in chat. Find one synergy.

## Defaults the owner can veto

These were decided while writing, not in the grilling: modifiers count toward the effect cap;
extracts can be negative; trace qualities under 0.5 vanish; elixirs of different brews stack
(watch this in tuning, since each brew has its own cooldown); at most 3 traps per player.
