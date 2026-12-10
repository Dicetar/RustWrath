# Crafting: the Recipe Book and the Work Panel (design, 2026-12-09)

Status: design for owner review. The owner gave reference screenshots of a crafting log, a
synthesis panel and an efficiency popup, and a long crafting guide (local PDF, not in the repo).
We take the **mechanics** (progress, quality, durability, conditions, buffs, chance actions,
quality materials) and build our own version: our names, WoW-style art, our numbers. Not a copy of
that game's UI, names or icons.

It grows out of what is live: the Anvil (`.forge`) and Sewing Table (`.sew`) minigames in
`integrations/ale/rustwrath_forge.lua` + `Forge.xml`, with Plain/Fine/Masterwork tiers that write
the crafted-quality enchant (slot 7, `2026-12-08-craft-quality-slot.md`).

## The two windows

### 1. Recipe Book (replaces the tradeskill list for our professions)

- **Left:** profession tabs (Blacksmithing, Tailoring, then Leatherworking, Engineering,
  Jewelcrafting, Cooking), a search box, Favorites, and recipe-level brackets (1-5, 6-10, ...),
  plus groups for special recipes (Commissions, Expert).
- **Middle:** the recipe list: icon, name, recipe level, a check mark once made at least once
  (unlocks Quick Craft), a star rating on Expert recipes. Paging or scroll.
- **Right:** the selected recipe: difficulty (progress needed), durability, max quality, how many
  you can make, how many are in your bags; the **materials** with a Plain / Fine split per material
  (how many of each grade you put in; Fine materials raise starting quality); the result's grade
  chances; buttons **Practice** (no materials used, no item), **Quick Craft** (only made-before
  recipes; low Fine chance, little XP) and **Craft**.
- A two-line header with the crafter's level and what 100% efficiency gives now
  ("progress +N, quality +M").

### 2. Work Panel (the crafting itself; replaces the Anvil/Sewing timing bar)

- Item icon and name, **Step N**.
- **Durability** as a number and pips; **Condition** (see below) with its colour.
- **Progress** bar `x / difficulty` and **Quality** bar `x / max`, with the **Fine chance %**.
- **Calculations** button: a popup listing every action with what it would do now
  ("at 150% efficiency, progress +1344"), greyed when not usable, with a reason.
- **Quit** (materials lost as today) and the action bar: crafting actions are spells of the
  profession, placed on the normal action bar, so key binds work.

## Mechanics

- **Stats:** **Skill** (progress per action), **Finesse** (quality per action), **Focus** (a pool
  spent by actions; FFXIV's CP). They come from S02-03 custom stats (`Craft Focus` there), fed by
  gear, food and enchants. Until S02-03 lands: derived from profession skill rank and level.
- **Efficiency:** each action has a progress or quality efficiency (100% = base). Base progress =
  f(Skill, recipe level), base quality = f(Finesse, recipe level), shown in the header and popup.
- **Durability:** most actions cost 10; at 0 with progress unfinished the craft fails and the
  materials are lost.
- **Conditions** (rolled each step): Steady (normal), Bright (quality x1.5), Brilliant (x4, always
  followed by Dim then Steady), Dim (x0.5). Expert recipes add more: Sturdy (half durability cost),
  Pliant (half Focus cost), Centred (+25% success).
- **Finish:** progress full = item made. Quality % -> grade chances: Fine and Masterwork chances
  grow on an S curve (low until ~70%, steep to ~90%, near-certain at 100%). The grade writes the
  existing quality enchant (slot 7; S01-05/S02-02 per-item data later) and makes the maker's name
  part of the item (S02-02).
- **Fine materials:** each Fine material put in adds starting quality in proportion to its share
  of the recipe (answers the owner's earlier question: higher-quality reagents raise the result).
- **Action set (first pass, 14):**
  - progress: Hammer Blow (100%), Heavy Blow (250%, 50% success), Measured Blow (150%, Focus),
    Final Shaping (progress up to 1 below full, no step: for setting up a finisher);
  - quality: Polish (100%), Fine Polish (125%, cheaper after Polish), Risky Polish (100%, 60%
    success, no Focus), Careful Polish (100%, half durability, more Focus);
  - buffs: Rhythm (stacks per quality action, each stack +10% quality; spent by Masterstroke,
    +20%/stack), Momentum (progress +50% for 4 steps), Inspiration (quality +50% for 4 steps),
    Steady Hands (next quality action x2);
  - care: Temper (restore 30 durability), Spare the Metal (half durability cost for 4 steps),
    Second Wind (gain Focus, Bright/Brilliant only), Watch (do nothing, step passes: bait a
    condition).
  Names per profession (Tailoring: Stitch, Seam, Press ...) with the same effects.
- **Practice** (trial): same panel, nothing consumed or given. **Quick Craft:** one server roll,
  no panel.

## Server and client split

- **Server (Lua, live):** the authority. A `rustwrath_craft.lua` (evolving `rustwrath_forge.lua`)
  holds recipes, actions, the formulas and the craft state per player; it validates every action
  (Focus, durability, conditions, success rolls) and gives the item. Numbers in Lua tables: live
  tuning without restart. Recipes reuse `skillline_ability`/`spell_dbc` data where they exist.
- **Transport:** the RustWrath channel (S02-01), one message per step (state snapshot), so no 255
  byte splitting. Before S02-01 is deployed: the current addon whispers (compact state).
- **Client:** two windows in our UI layer (`assets/ui/`, like `Forge.xml`) drawing the server's
  state; actions are buttons/spells that send the action id. Live-code patchable.

## Phases

1. Work Panel + action set + conditions for the two live recipes (belt, vest), replacing the timing
   bars; Calculations popup; Practice.
2. Recipe Book window with brackets, check marks, Plain/Fine material split, Quick Craft.
3. Stats from S02-03; gear and food that raise Skill/Finesse/Focus.
4. Expert recipes (extra conditions, star ratings), Commissions (collectable-style deliveries for
   rewards), more professions.

## Owner decisions

- 2026-12-09: **replace the timing minigames, keep timing.** The Work Panel replaces the
  Anvil/Sewing bars; the risky actions (Heavy Blow, Risky Polish and their Tailoring twins) open a
  short timing press: a good press raises that action's success chance (+0 to +30 points), a miss
  leaves the base chance. Practice uses the same press.

## Open for the owner

- Which professions after Blacksmithing and Tailoring: **Fishing and Cooking** (planned 2026-12-10,
  `fishing-and-cooking.md`).
