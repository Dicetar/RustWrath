# Souls: Elden Ring equip load

Status: landed on main; server half live, client half needs a rebuild
Owner: Claude (side session of the Souls batch-2 session)
Branch: feat/souls-equip-load (landed with `git push origin HEAD:main`)
Next: owner rebuilds the client, then tries each tier in game (checklist below).

Owner decision 2026-12-10: equip load sets the roll and the stamina regen, as in Elden Ring.
light under 30 % of capacity, medium 30-70 %, heavy 70-100 %, overloaded over 100 %.

## What landed

### Server (`integrations/ale/rustwrath_souls.lua`, deployed to `lua_scripts`, live now)

- `RWSouls.equip_load(player)` returns weight, capacity, percent and tier. It replaces the old
  0-44 `load_of` score.
- Weight, in ER-like units (my calls):
  - Armour: a chest weighs its material's figure: cloth 2, leather 5, mail 7, plate 10. Every
    other slot weighs a share of that by size: head and shoulders 0.55, legs 0.8, feet 0.5,
    hands 0.4, waist 0.35, wrists 0.3. A full set weighs about 9 in cloth, 22 in leather, 31 in
    mail and 45 in plate.
  - A cloak weighs 0.5, a shield 6 and any other off-hand item 0.5.
  - Weapons by subclass, in every slot including ranged: dagger 1.5, 1H sword 3.5, 1H axe and
    1H mace 4.5, staff 4, 2H axe and 2H sword 9, 2H mace 10, polearm 8, bow 3, gun 4,
    crossbow 5, wand and thrown 0.5.
  - There is no `K.WEAPON` table in the souls script (the brief named one), so the weapon
    weights are a new table, `K.EQUIP_BY_WEAPON`.
- Capacity = 58 + 28 * (1 - e^(-Stamina/2000)), the same shape as the max stamina curve. That
  is about 60 while levelling, 69 at a fresh level 80, 76 at about 2000 Stamina and 80 at about
  3000.
- What that gives (checked with lupa on mock characters):

  | Character | Load | Tier |
  |---|---|---|
  | Cloth caster, level 80 | 20 % | light |
  | Leather rogue or druid | 38 % | medium |
  | Mail hunter with a 2H weapon and a bow | 63 % | medium |
  | Mail with a shield | 61 % | medium |
  | Plate with a 2H weapon or a shield, fresh level 80 | 80 % | heavy |
  | Plate 2H at about 2000 Stamina | 71 % | heavy |
  | Plate with a shield at about 3000 Stamina | 69 % | medium (Stamina earns a lighter roll, as Endurance does) |
  | Titan's Grip with two 2H maces and a gun | 100 % at 1000 Stamina, 103 % at 800 | overloaded only at 103 % |

  Overloaded is rare: only that last build gets there.
- Per-tier tuning goes through `SetRWSoulsTuning`. `RWSouls.tuning_for` builds it,
  `set_tuning` pushes it, and `refresh_stamina` re-pushes from the Souls tick whenever the
  "max stamina + tier" key changes:

  | Tier | Regen | i-frames | Roll cost |
  |---|---|---|---|
  | light | 30/s (+50 %) | 700 ms | 25 |
  | medium | 20/s | 600 ms | 25 |
  | heavy | 16/s (-20 %) | 450 ms | 30 |
  | overloaded | 16/s (-20 %) | 0 | 100000 |

  The core clamps the overloaded roll cost to 100000, so `StartRoll` always refuses. That is
  the roll-refused flag, done without a rebuild.
- Overloaded also slows the run to 0.4 of the run speed, forward and back. A sprint, a crouch
  or a roll does not change that (`stance_factor`). The server sets the speed, so this works on
  the current client.
- `LOAD <score> <percent> <tier>`: the first field is still the old roll score, drawn from the
  tier and the percent (light 0-6, medium 7-26, heavy 27-37, overloaded 40). That means the
  unrebuilt client already picks its Light, Medium or Heavy roll and its distance from the new
  equip load.
- A chat line names the percent and the tier when the tier changes (and when Souls mode turns
  on), for example `Equip load: 80% of 69 (heavy): slow fat roll, stamina regen -20%`.

### A pre-existing bug fixed on the way: no roll ever reached the core

The client paces its own roll and never sends `ROLL`, so `StartRWSoulsRoll` never ran. Every
dodge verdict therefore met a closed i-frame window and was turned into a hit (`REFUSED
iframes`), and roll stamina was never spent on the server.

The client does send `SWING <action>` at each action start. `RWSouls.on_action` now treats a
dodge's start as the core's roll:
- A dodge is any `Roll…` row of any load prefix except `RollAttack`, plus `Backstep`.
- An accepted roll starts the core's roll, which spends its stamina and opens the window.
- Overloaded, the roll is refused with `REFUSED overloaded`. Short of stamina, it is refused
  with `REFUSED stamina`.

The window opens when the SWING arrives, so a roll pressed later than a round trip before the
blow lands can still be judged outside it. On the local server the round trip is a few ms.

### Client (needs a client rebuild; every change is written hot-patchable)

- `server.rs`:
  - The `LOAD` line's percent and tier go into the live store (`souls.load.percent`,
    `souls.load.tier`). `Inbound::Load` and `SoulsLink` keep their shape.
  - `LoadTier`, `equip_load`, `overloaded`.
  - An older server's bare score still gives a tier from its band.
- `combat_playback.rs`: a running dodge plays at `souls.roll_speed`, 800 per-mille for the
  heavy fat roll, so it is slower as well as shorter (`roll_load`'s 0.95-0.7 distance). Light
  and medium keep the authored pace. Light's speed is already its 2x distance, and a quicker
  clock would shorten the light i-frames, which are meant to be the longest.
- `input.rs`:
  - Overloaded, the dodge press does not roll and flashes the bar red; sprint is off too.
  - The predicted regen top-up now multiplies Alchemy's Vigor by the tier's regen (1.5 or 0.8)
    and can also hold regen back. That uses the new `ActionEngine::take_stamina` in
    `benilla-combat-core/src/engine.rs`, which leaves the clocks alone.
- `server::follow_server_stamina` (new system in `combat_pass`): the predicted bar takes the
  server pool's share when the two differ by 15 % of the bar for 0.6 s while idle.
  - Why: the kit's bar (`stamina_max` x `STAMINA_SCALE`, flat `REGEN_PER_SECOND`) knows nothing
    of the Stamina-curve max (100-400) or the tier regen.
  - The two pools count in different points, so the shares are compared.
  - `[live]` `stamina_follows_server = false` turns it off.
- `hud.rs`: a small load meter under the mana line at the stamina bar's left end, filled to the
  percent. Teal while light, sand medium, orange heavy, red overloaded, with ticks at 30 and
  70 %. It is spawned lazily, as the skill chip is. The HUD has no text (the build has no
  bevy_text), so the percent is read from the chat line.
- Unit test: `the_equip_load_line_carries_its_tier_and_percent` (server.rs).

## Checks

- lupa (Lua 5.2) `load` of `rustwrath_souls.lua`: OK.
- A lupa simulation of `RWSouls.equip_load` and `RWSouls.load_score` on mock characters gives
  the table above.
- Deployed twice. Each reload logged `Executed 52 Lua scripts` with no Lua error.
  - During the first reload another script's item-template reload hit `Lost connection to
    MySQL server during query`. That logged `Loaded 0 item templates` and, after it,
    `[weapon skills] loaded without the stones`.
  - AC's `LoadItemTemplates` returns before touching the store on an empty result, so no item
    was lost.
  - The second reload loaded all 46098 templates and the stones. This was not caused by the
    souls script, but every ALE reload repeats that item-template reload, so a MySQL hiccup
    during one can briefly unload the weapon-skill stones.
- rustfmt --check (edition 2021) on the touched Rust files: clean.
- Not run: Cargo, the client, in-game play. CI runs on the landing push.

## In game, after the client rebuild

1. In cloth, toggle F10: the chat line says light, the meter is teal and short, and the roll
   goes far and fast.
2. In full plate with a 2H weapon or a shield: heavy. The fat roll is visibly slower and
   shorter, and the bar refills more slowly.
3. Overloaded (Titan's Grip with two 2H maces and a gun at low Stamina, or temporarily lower
   `K.EQUIP_CAPACITY_BASE`): the dodge flashes the bar and does not roll, sprint does nothing,
   and the run is a slow walk.
4. Dodge a telegraphed strike in time. It should now count as a dodge, where before it always
   came back as `REFUSED iframes`.

Tuning lives in `K.EQUIP_*` and `K.OVERLOAD_RATE` in the souls script. Each change goes live on
save.

## Polish pass (2026-12-10, later)

An audit of the work above. These fixes landed together; the Lua is deployed and reloaded with
no errors.

- **Fixed: the client's stamina follow handed out stamina.**
  - The server never charges the sprint, a guarded blow or a swing's own kit cost. The follow
    lifted the predicted bar to the server's share after 0.6 s idle, which made an endless
    sprint.
  - It now only pulls the prediction **down** to the server's share (`pulled_down`), and never
    while sprinting.
- **Fixed: Alchemy's Vigor would be undone by that follow.**
  - The client boosts its own regen, but the server pool did not.
  - `RWSouls.tuning_for` now multiplies the regen by Vigor's percent as well (light with Vigor:
    45/s).
  - The tuning key includes the regen, so Vigor starting or ending re-pushes the tuning.
- **Fixed: overloaded slowed a mount, and a speed aura lifted the walk.**
  - `RWSouls.keep_overload` runs every tick. It slows only on foot (`overload_slow`).
  - Mounting forgets the rates held from afoot, so the mount keeps the core's speed, and
    dismounting brings the walk back.
  - A run speed off the walk's (the core recomputed it for an aura) is taken as the new natural
    rate and slowed again.
- **Fixed: `souls.roll_speed` outlived the link.**
  - A heavy pace could stick after Souls mode was turned off, or on a server without the script.
  - It now resets to 1000 when the link resets.
- **Chat line reworded**, for example `Equip load: Heavy, 80% (55.5 of 69.0). Slow, short roll,
  stamina regenerates 20% slower.`
- **Tests:**
  - `audit/souls_shot_test.lua` has failed since the Stamina-curve commit 4ad3299c1, because it
    expected the pushed tuning to be `RWSouls.TUNING` itself. That assertion is now fixed.
  - It now covers the light, heavy and overloaded tuning, the Stamina curve moving plate and a
    shield from heavy to medium, the overloaded walk (refused roll, mount, dismount, core
    recompute, restore), which SWING names start the core's roll, and Vigor in the regen.
    Run it with `python run_lua_test.py souls_shot_test.lua ../rustwrath_souls.lua`; it passes.
  - Two new Rust unit tests: `regen_is_topped_up_or_held_back_by_the_load` (the regen top-up and
    hold-back arithmetic is now `input::regen_adjust`) and
    `the_prediction_is_only_pulled_down_to_the_server`.

Still rough:
- A weapon swap during a roll changes its distance and pace mid-roll.
- The core's i-frame window opens when the SWING arrives, so a last-moment roll can lose the
  network delay.
- The client's kit bar and the server pool still count different costs. The HUD shows the
  server's bar, and the prediction only gates on its own count, plus the pull-down.
- Not seen in game.

## Semi-final polish (2026-12-10, evening)

Checked against what landed around it:
- Rolls: the kits' dodges are Roll*, Light/Medium/HeavyRoll* and Backstep, which `on_action`
  covers. Parry is a dodge-kind row, but the server rightly does not charge it as a roll.
- Ashes: Quickstep and Bloodhound's Step are stance buffs (the GuardCounter clip), not dodges.
- Nightfall's Ember Heart and Alchemy's Vigor reach the regen through `RUSTWRATH_SOULS.mod`.
- Charms' +Stamina raise capacity. Catalysts weigh as staff (4) and wand (0.5).

Fixed: a dead overloaded player's ghost walked at 40%.
- Death now lifts the walk, as a mount does. The run is put back if it is still at the walk's
  speed; a speed the core has set since (the ghost's) is kept.
- Resurrection slows again. souls_shot_test covers it, and the Lua is deployed.

Mount double jump (0e43a7853): it steers along the held keys. It is client-only and needs a
rebuild.

## Polish rounds 1-3 (2026-12-10, night)

- **Sprint bar (363efd68c).** The HUD bar showed the server's pool alone, which never pays for
  the sprint, so it stayed full while sprinting. It now shows the lower of the prediction and
  the server's pool. This supersedes "the HUD shows the server's bar" above.
- **Chat throttle (fcd0787a5).** A weapon swap back and forth across a tier line no longer
  prints a line per swap. The first change is said at once; after it, at most one line in 8 s,
  naming the settled tier.
- **Checked, nothing to fix:**
  - No other script sets player speeds or the Souls tuning.
  - Taxis count as mounted, so a flight is not slowed.
  - The `rustwrath_weapon_skills.lua:1446` load error in Server.log was another thread's, and
    later reloads are clean.

Still unseen in game: the tiers, the overloaded walk and refusal, the dodge verdicts, the
double-jump steer and the sprint bar. The souls trace (`K.TRACE`) is off, so the log shows
none of them.

Try in game:
- Sprint: the bar drains, yellow.
- Mounted, double-jump while holding a new direction: the second arc turns that way.
- Swap a two-hander for a one-hander a few times: one chat line, then the settled tier after
  8 s.
