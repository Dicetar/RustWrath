# RustWrath T6 and T7 random enchants

**Approval draft — 4 December 2026.** The values below are proposed, untested design targets. No IDs are assigned yet. Each numbered catalog entry is a family with a T6 and T7 version. T6 and T7 bottle values are 32 and 64 charges respectively.

**Status, 5 December 2026:** the owner accepted the values; every family except #20 Last Horizon (parked) is live on the server, with ids 100610-100657 and effect spells 860000-860019. What was built and where it differs from the notes below: [`souls-strike-delivery-and-damage-hub.md`](souls-strike-delivery-and-damage-hub.md) part 3. Required levels removed 5 December 2026 (owner): any character can use them.

**Early access, 7 December 2026** (owner: early-level characters get a real way to T6 and T7;
`rustwrath_enchant_rows.lua`, "Early access"):

- **Levels.** T6 is handed out from level 10 and T7 from 20.
- **Percent families** (#4-#8, #10, #13-#17) are handed out at full strength from 10 / 20: every number is a share of something that already grows with level.
- **Flat families** (#1-#3, #9, #11, #12, #18, #19, #21-#24) keep their full rows for level 60 / 70 and gain early rows (enchants 100658-100681), handed out from 10 / 20 until 59 / 69. A scripted early row deals the full number times the wearer's early strength (3 % at 10, 7 % at 20, 33 % at 60, 100 % at 80, following creature health), so it grows into the full row. The early stat rows (#21-#24) carry a third of the stats.
- **Loot.** White, green and blue items get a spark roll per enchant slot before their window: T7 at 0.1 / 0.25 / 0.5 % and T6 at 0.5 / 1 / 2 %. The chat says "A spark".
- **Enchant Bottle.** The same windows apply to Reroll, Gamble, Empower and Awaken. An early row shares its full row's family, so Empower climbs from an early T6 to the early T7, and a Reroll after level 60 / 70 reaches the full row.

## Research notes

The bullets below are original game-design ideas prompted by the cited works, not claims that the works contain these exact mechanics. Multiple ideas may come from the same source. The anime and myth references are thematic inspirations. The directly documented game mechanics are identified in the linked sources.

### Proc and on-hit effects

1. A rare perfectly timed impact releases a second blow. Jujutsu Kaisen's Black Flash ties cursed energy to the instant of impact. [Official episode quiz](https://jujutsukaisen.jp/news/20220826_01.php)
2. A weapon stores strikes before spending them in one burst. Monster Hunter's Long Sword charges a Spirit Gauge. [Capcom manual](https://game.capcom.com/manual/MH_Gen/en/page-102.html)
3. Hits build pressure that becomes a bleed on the next strike. Monster Hunter's charge mechanics inspire the build-and-spend rhythm. [Capcom manual](https://game.capcom.com/manual/MH4U/en/page-92.html)
4. An attack marks a target and the next attack detonates the mark. Elden Ring's guard counter inspires a deliberate follow-up. [Bandai Namco guide](https://en.bandainamcoent.eu/elden-ring/news/elden-ring-starter-guide-tips-know-playing-the-game)
5. Attacks alternate between a snare and an execution hit. Bleach's distinct weapon releases inspire changing attack identities. [Bleach official character profiles](https://bleach-anime.com/character/)
6. A weapon releases a strike after the wearer suffers damage. Berserk's Dragonslayer and its wielder inspire a retaliatory blade. Kentaro Miura, *Berserk*, manga, Black Swordsman and Conviction arcs.

### Conditional power

7. An opening blow gains strength against an unhurt enemy. Arthurian Excalibur inspires a decisive first encounter. [Britannica, Excalibur](https://www.britannica.com/topic/Excalibur-Arthurian-legend)
8. A wounded wielder gains power until healed. Berserk's Berserker Armor inspires fighting through injury. Miura, *Berserk*, Millennium Falcon arc.
9. A kill extends a brief attack window. Monster Hunter's Spirit Gauge inspires maintaining offensive momentum. [Capcom manual](https://game.capcom.com/manual/MH_Gen/en/page-102.html)
10. Surrounded fighters gain a short-lived damage bonus. One Piece's Conqueror's Haki inspires presence against a crowd. [Official Luffy profile](https://one-piece.com/character/luffy/index.html)
11. A target that has just struck an ally becomes vulnerable to a counterattack. Elden Ring's guard counter inspires answering an attack. [Bandai Namco guide](https://en.bandainamcoent.eu/elden-ring/news/elden-ring-starter-guide-tips-know-playing-the-game)
12. Keeping the same target under pressure unlocks a finisher. Monster Hunter's Spirit Blade inspires sustained commitment. [Capcom manual](https://game.capcom.com/manual/MH_Gen/en/page-102.html)

### Trade-offs and curses

13. Deal more damage while receiving less healing. Berserk's Berserker Armor inspires power through bodily cost. Miura, *Berserk*, Millennium Falcon arc.
14. Gain speed at the price of increased damage taken. One Piece's costly transformations inspire a risky surge. Eiichiro Oda, *One Piece*, Enies Lobby arc.
15. Gain a large opening attack while forfeiting damage for several seconds afterward. Fate's Noble Phantasm releases inspire committing power to a single moment. Type-Moon, *Fate/stay night*, visual novel.
16. Sacrifice a portion of current health to discharge a weapon. Jujutsu Kaisen binding vows inspire a measurable price. Gege Akutami, *Jujutsu Kaisen*, manga.
17. Gain damage while moving slowly. Monster Hunter's overheated Charge Blade inspires a penalty for mismanaging power. [Capcom manual](https://game.capcom.com/manual/MH4U/en/page-92.html)
18. Trade burst potential for reliable damage. Path of Exile's Resolute Technique inspires consistency purchased with critical strikes. [PoE Wiki, Resolute Technique](https://www.poewiki.net/wiki/Resolute_Technique)

### Stacking and momentum

19. Consecutive hits build a capped damage stack that fades on inactivity. Monster Hunter Long Sword inspires maintaining a gauge. [Capcom manual](https://game.capcom.com/manual/MH_Gen/en/page-102.html)
20. Taking hits charges a counterstrike. Elden Ring's guard counter inspires defensive pressure turning outward. [Bandai Namco guide](https://en.bandainamcoent.eu/elden-ring/news/elden-ring-starter-guide-tips-know-playing-the-game)
21. Heal allies repeatedly to charge a burst of healing. Monster Hunter Hunting Horn's musical staff inspires a supportive sequence. [Capcom manual](https://game.capcom.com/manual/Multi-Platform/en/windows/page/4/1)
22. Each kill adds movement speed until a short timer expires. Berserk's relentless pursuit inspires the chase. Miura, *Berserk*, Black Swordsman arc.
23. A repeated target accumulates a vulnerability that a different attack consumes. Jujutsu Kaisen's precise impact inspires a setup and release. [Official episode quiz](https://jujutsukaisen.jp/news/20220826_01.php)
24. Switching targets spends accumulated pressure on a splash. Monster Hunter's weapon gauges inspire transferable stored energy. [Capcom manual](https://game.capcom.com/manual/Multi-Platform/en/windows/page/4/1)

### Transformation and awakening

25. At low health, enter a short offensive release with a cooldown. Bleach's Bankai inspires a named escalation. [Bleach official interview](https://bleach-anime.com/special/interview03/33.html)
26. After enough hits, enter a state that changes attacks into self-healing blows. Monster Hunter's Demon Gauge inspires building a temporary mode. [Capcom manual](https://game.capcom.com/manual/Multi-Platform/en/windows/page/4/1)
27. After absorbing damage, awaken a defensive state that reduces further hits. Arthurian Excalibur's protective association inspires a scabbard-like ward. [Britannica, Excalibur](https://www.britannica.com/topic/Excalibur-Arthurian-legend)
28. Alternate between a damage phase and a recovery phase. Bleach's releases inspire a weapon with changing states. [Bleach official interview](https://bleach-anime.com/special/interview03/33.html)
29. An awakening amplifies attacks but leaves the user weakened afterward. Berserk's armor inspires power with exhaustion. Miura, *Berserk*, Millennium Falcon arc.
30. A near-death trigger grants a brief chance to escape. One Piece's Devil Fruit powers inspire an extraordinary emergency transformation with a drawback. [Official Luffy profile](https://one-piece.com/character/luffy/index.html)

### Set and resonance effects

31. A blade marks enemies and armor consumes the mark to heal its wearer. Arthurian sword and scabbard inspire a two-piece relationship. [Britannica, Excalibur](https://www.britannica.com/topic/Excalibur-Arthurian-legend)
32. Two armor pieces trade a fraction of their individual power for a stronger shared threshold. Fate's conditional Noble Phantasms inspire a requirement before release. Type-Moon, *Fate/stay night*.
33. Weapon stacks charge faster while matching armor is equipped. Monster Hunter's charge systems inspire the shared meter. [Capcom manual](https://game.capcom.com/manual/Multi-Platform/en/windows/page/4/1)
34. An armor proc primes the next weapon strike. Elden Ring's guard counter inspires defense feeding offense. [Bandai Namco guide](https://en.bandainamcoent.eu/elden-ring/news/elden-ring-starter-guide-tips-know-playing-the-game)
35. Matching pieces turn an offensive curse into a defensive reward. Jujutsu Kaisen vows inspire two linked prices and rewards. Akutami, *Jujutsu Kaisen*.
36. Two pieces unlock a stronger awakening but share its cooldown. Bleach's release stages inspire a coordinated state. [Bleach official interview](https://bleach-anime.com/special/interview03/33.html)

### Defensive and reactive effects

37. Damage taken triggers a small heal with a cooldown. Arthurian scabbard legends inspire protection from wounds. [Britannica, Excalibur](https://www.britannica.com/topic/Excalibur-Arthurian-legend)
38. A heavy hit grants temporary armor. Monster Hunter's guarded counterplay inspires answering impact with a defensive window. [Capcom manual](https://game.capcom.com/manual/MH4U/en/)
39. On a threshold hit, slow the attacker to make an escape possible. One Piece's rubber body inspires an unconventional answer to being struck. [Official Luffy profile](https://one-piece.com/character/luffy/index.html)
40. A dodge opens a short counterattack window. Souls combat and Elden Ring's guard counter inspire a timed answer. [Bandai Namco guide](https://en.bandainamcoent.eu/elden-ring/news/elden-ring-starter-guide-tips-know-playing-the-game)
41. A lethal hit is intercepted once per long cooldown. Arthurian protective scabbard imagery inspires a last chance. [Britannica, Excalibur](https://www.britannica.com/topic/Excalibur-Arthurian-legend)
42. Reflect part of an attack, with a cap. Japanese myth's mirror imagery inspires an attacker seeing its own force returned. [Britannica, Amaterasu](https://www.britannica.com/topic/Amaterasu)
43. A weapon oath gains strength after repeated danger. Norse Tyr and Fenrir inspire power purchased by personal sacrifice. [Britannica, Tyr](https://www.britannica.com/topic/Tyr-Norse-god)

## Catalog rules

- **Candidate live** means the design fits the documented Lua and native approach, subject to implementation and live verification. It is not a claim that the hook or shape has already been tested for this use.
- All damage and healing values below are flat level-80 starting points. Bonuses apply to player-owned events only, exclude these enchant-generated effects, and do not recursively trigger. Player pets do not trigger them. Timers, stacks and cooldowns belong to the wearer and family, reset on death, logout or unequip, and repeated copies of a family grant only its highest equipped tier. PvP receives the same values pending owner review.
- A hit means direct, positive damage after mitigation. Damage-over-time ticks, heals and proc-generated damage do not count as hits. Weapon entries require the triggering hit to come from the enchanted weapon. This needs source-hand verification in the available Lua/native event arguments. If attribution cannot be established live, those entries are **not live** until a reliable existing hook is found.
- Percent modifiers are applied once to the eligible damage or healing amount. Cooldowns start on activation. Effects that require a timed stat or control aura need suitable spell shapes cloned from seeded shells into 857500–857999. Shapes and enchant rows are permanent once loaded. All live status is conditional on confirming the required shapes, target handling and event ordering without touching alchemy-owned files.
- A catalog family retains one identity across tiers for Empower. Existing bottle families are inferred from effect type and argument, so custom proc IDs and script-driven rows need an explicit family map. Matching T5 stat families must keep the stock effect signature. Existing stock hybrid signatures and available T5 precursors must be inventoried before offering those ladders.

## Proposed enchants

Each row specifies T6 / T7 values. Proc chances are per eligible hit. ICD means internal cooldown.

**Live: no ICDs** (owner, 2026-12-05). Every ICD in the table below is removed from the live
enchants: procs roll on every eligible hit and the triggered armour effects fire on every
qualifying hit. Unbound Form alone waits for its own 10 s form and 10 s recoil to end before it
starts again, so two recoils never stack; Predator's Shift can build a new hunt as soon as one
ends. The ICD values stay in the table as the design reference.

| # | Name and inspiration | Slot | Trigger and exact effect | Build and feasibility |
|---|---|---|---|---|
| 1 | **Seam Breaker** — Black Flash's perfectly aligned impact. | WEAPON | 8% chance on hit, 8 s ICD. Deal 450 / 800 additional shadow damage. | Cloned direct-damage shape plus weapon-hit hook. Candidate live, subject to source-hand attribution. |
| 2 | **Cinder Debt** — a cursed tool that demands a price. | WEAPON | 10% on hit, 10 s ICD. Deal 700 / 1,200 fire damage and lose 3% / 3% of current health, never reducing the wearer below 1. | Damage shape plus hook and health adjustment. Candidate live, subject to source-hand attribution. |
| 3 | **First Light** — Excalibur's decisive drawn blade. | WEAPON | First hit against a target at or above 95% health deals 550 / 1,000 extra holy damage. 20 s wearer ICD. | Damage shape and hook. Candidate live, subject to source-hand attribution. |
| 4 | **Giant's Last Breath** — Berserker Armor's pain-fed fury. | ARMOR | While below 35% maximum health, deal 8% / 14% more direct damage and receive 8% / 12% less effective healing. Updates immediately as health crosses threshold. | Lua damage/heal hooks. Candidate live pending hook composition and heal-order validation. |
| 5 | **Crownbreaker** — Conqueror's Haki against a crowd. | ARMOR | While at least 3 / 3 hostile living units are within 10 yards and in combat with the wearer, deal 7% / 12% more direct damage. Recheck every 1 s. | Lua proximity timer and damage hook. Candidate live pending hostile/combat query validation. |
| 6 | **Widow's Pursuit** — a hunter's kill-fueled chase. | ANY | Killing a hostile creature that grants XP or honor, or an opposing player, grants 12% / 20% movement speed for 6 / 8 s. Refreshes, no stacks. | Kill hook and timed speed shape. Candidate live pending credit and bot handling. |
| 7 | **Oath of Ash** — binding-vow power at a cost. | ARMOR | While equipped, deal 10% / 16% more direct damage and take 8% / 12% more direct damage. | Lua damage hub. Candidate live pending ordering with alchemy hooks. |
| 8 | **Heavy Crown** — a charge that makes retreat costly. | ARMOR | While equipped, deal 8% / 14% more direct damage and suffer 10% / 15% movement-speed reduction. | Lua damage hook and equip speed aura. Candidate live pending negative-speed shape validation. |
| 9 | **Red Ledger** — a blade that spends its wielder's blood. | WEAPON | Every fifth eligible hit within 8 s of the preceding hit deals 900 / 1,600 extra shadow damage and costs 4% / 4% current health, minimum 1 health. Counter then resets. | Lua counter, damage shape, health adjustment. Candidate live subject to hand attribution. |
| 10 | **Spirit Thread** — Monster Hunter's Spirit Gauge. | WEAPON | Each hit grants 1 stack for 6 s, maximum 5. Each stack increases eligible weapon direct damage by 2% / 3%. Fifth hit gains the prior four stacks, then reaches five. Refresh duration on hit. | Lua hit counter and damage hook. Candidate live subject to hand attribution. |
| 11 | **Iron Memory** — guard pressure stored for a counter. | ARMOR | Each direct hit received grants 1 stack for 10 s, maximum 5. Your next direct hit consumes all stacks and deals 100 / 180 extra damage per stack. | Damage hook and direct-damage shape. Candidate live pending event-order validation. |
| 12 | **Kindled Mercy** — a Hunting Horn's accumulated rhythm. | ARMOR | Every fifth effective direct heal to another player within a rolling 12 s window restores 450 / 800 health to that recipient. Counter resets after release. | Heal hook, timer and direct-heal shape. Candidate live pending heal-hook validation. |
| 13 | **Unbound Form** — a zanpakuto's release. | ARMOR | Taking direct damage below 40% health activates for 10 s, once per 90 s. Deal 12% / 20% more direct damage, then take 8% / 8% more direct damage for 10 s. | Lua state machine and damage hook. Candidate live pending hook composition. |
| 14 | **Predator's Shift** — Demon Gauge becomes a short hunting mode. | WEAPON | After 8 eligible hits within 12 s, the next 8 s restore health equal to 4% / 7% of eligible weapon direct damage, capped at 250 / 400 per hit. 60 s ICD starts on activation. | Lua hit counter and heal shape. Candidate live subject to hand attribution. |
| 15 | **Scabbard's Promise** — Excalibur's protective companion. | ARMOR | On receiving a direct hit while below 30% health, heal 8% / 14% of maximum health. 90 s ICD. The triggering hit resolves first. | Lua damage observation and delayed direct-heal shape. Candidate live pending post-damage ordering and survival check. |
| 16 | **Mirror of the Storm** — the Japanese sacred mirror. | ARMOR | On direct damage received, 20% chance to deal 15% / 25% of that hit back as holy damage, capped at 500 / 900. 8 s ICD. | Lua damage hook and damage shape. Candidate live pending attacker and recursion checks. |
| 17 | **Winter's Reprieve** — a desperate escape after impact. | ARMOR | A direct hit leaving the wearer below 40% health slows the attacker by 30% / 45% for 4 s. 45 s ICD. | Lua damage hook and cloned slow shape. Candidate live pending post-hit ordering and immunity behavior. |
| 18 | **Blade of the Paired Oath** — sword and scabbard acting together. | WEAPON | 15% on hit, 10 s ICD, marks target for 8 s. Your next direct hit consumes the mark for 350 / 600 extra holy damage. With Oathbound Mantle equipped, consumption also heals you for 350 / 600. | Lua mark and equipment scan, damage/heal shapes. Candidate live subject to hand attribution. Matching tiers need not be equal, blade tier controls values. |
| 19 | **Oathbound Mantle** — armor that answers its paired blade. | ARMOR | A direct hit received grants 300 / 500 armor for 8 s, 20 s ICD. While Blade of the Paired Oath is equipped, its mark consumption gains the heal in entry 18. | Lua equipment scan and timed armor shape. Candidate live. Mantle tier controls its armor. |
| 20 | **Last Horizon** — the scabbard's impossible reprieve. | ARMOR | A lethal direct hit instead leaves wearer at 1 health and grants 20% / 35% movement speed for 4 s. 5 minute ICD. | **Not live** until a pre-health-change hook is confirmed to intercept all relevant lethal damage safely, including simultaneous events. Lua damage rewrite is a candidate but has not established complete lethal coverage. |
| 21 | **Titan's Measure** — a giant's reliable strength. | ANY | Always active, +48 / +72 strength. | Stock enchant stat effect in custom row. Candidate live. Existing T5 matching family must be confirmed. |
| 22 | **Quickening** — the hunter's relentless pace. | ANY | Always active, +48 / +72 haste rating. | Stock enchant stat effect in custom row. Candidate live. T5 +34 haste is seeded by rating enchants. |
| 23 | **Keen Covenant** — precision paired with speed. | ANY | Always active, +32 / +48 critical strike rating and +32 / +48 haste rating. | Two stock enchant stat effects in custom row. Candidate live. T5 hybrid precursor needs verification. |
| 24 | **Keeper's Balance** — protection paired with recovery. | ARMOR | Always active, +32 / +48 defense rating and +32 / +48 stamina. | Two stock enchant stat effects in custom row. Candidate live. T5 hybrid precursor needs verification. |

## Implementation observations for the approval decision

The current roller folds tiers above its `MAX_TIER = 5` and reads required levels from the stock DBC. The bottle loads the stock DBC and its pool at script load, uses the effect type and argument tuple for family matching, and caps tiers at five. Both readers must merge world `spellitemenchantment_dbc` rows. The bottle needs another ALE reload after pool insertion. Its existing Gamble probabilities are 25% down, 50% same, 25% up, capped at the tier limits. Empower costs twice the target tier value, so T5 to T6 costs 64 and T6 to T7 costs 128 charges under the existing formula.

If the existing loot window is retained with a cap of seven, epic quality 4 rolls T4/T5/T6/T7 at 50%/30%/15%/5%, and legendary quality 5 rolls T5/T6/T7 at 50%/30%/20% because the last two steps fold into T7. These are per attempted enchant slot, conditional on the separate enchant chance and an eligible pool row. They are a proposed consequence of the existing rule, not a balance measurement. A uniform pool means each additional row changes the odds of every other eligible row.

The shell catalog predates the native bridge. Its statement that new rows need a server start is superseded for supported insertions by the [native contract](D:/Projects/wow/client/integrations/native/rw_native/CONTRACT.md). Live enchant and spell insertions refuse existing IDs, so allocate only after catalog approval and check DB and native-store occupancy before insertion. Client-facing names and descriptions need the existing bridge display path verified for the relevant client. A visible custom spell icon or tooltip is not established by server behavior alone.

The alchemy hub owns its registered hooks and wave files. Enchant handlers need an independent composition strategy that preserves its damage and heal rewrites, including script reload behavior. The exact callback signatures, weapon hand attribution, kill credit, equipment-change cleanup, PvP behavior, multi-copy handling and aura removal require implementation-time inspection and owner-driven in-game checks. No balance simulation, client launch, build, test, database write or live deployment has been performed for this draft.
