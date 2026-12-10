# Later

The owner's "do it later" list. Nothing here is being built. An item moves out only when the
owner asks for it.

Each entry says when it was parked, who sent it and why it waits.

## Classes

- **Martial classes and spell slots.** What warriors, rogues and death knights do with staves
  and spell slots once every class has Intellect-based mana.
  Parked 2026-12-09, brainstorm. Waits: the owner wants to think about it later.

## Combat

- **Status buildup bars.** Bleed, frost, poison and madness meters that fill, then burst, on the
  player and on creatures.
  Parked 2026-12-09, brainstorm. Waits: the owner likes it, but it doesn't fit right now.
- **Bow movesets.** Light bow, bow and greatbow as a moveset group.
  Parked 2026-12-09, brainstorm. Waits: the ranged system handles bows today.
- **Shadow of the Erdtree movesets.** Backhand Blade, Great Katana, Beast Claw, Hand-to-Hand,
  Thrusting Shield, Throwing Blade, Perfume Bottle.
  Parked 2026-12-09, brainstorm. Waits: the owner hasn't picked them up yet.
  Light Greatsword is done (main 9b12f626e, from the SOTE Light Greatsword session); the owner
  still runs scripts/import-kits.ps1 to build its kits.
  How to add the rest: the weapon rows (animation categories 60–68) are in
  er-files/regulation.bin, and the clips are in `chr/c0000_dlc02.anibnd.dcx` (not c0000_a6x,
  which holds only six a069 clips). Follow the Light Greatsword commit: WEAPONS and PACKS in
  tools/extract.py, regenerate extracted.rs, then a row in scripts/combat-movesets.csv.

## World

- **Rest sites.** Sites of Grace style: refill flasks, set a respawn point, respawn enemies, fast
  travel. With it, losing what you carry on death: drop the XP and gold earned since your last
  rest, recoverable at the spot.
  Parked 2026-12-09, brainstorm. Waits: deferred in the brainstorm.
  Proposal from the project handoff session, parked again 2026-12-10, not to be built yet:
  - Every graveyard (spirit healer) and inn gets a glowing marker. Resting there refills health,
    mana and flasks, sets your respawn point, respawns creatures you killed nearby, and unlocks
    travel, from a menu at any site, to every site you've rested at.
  - New Crimson (heal) and Cerulean (mana) flasks share charges, 4 to start, refilled only by
    resting. Seeds from wanderers add charges; tears from bosses make each sip stronger.
  - On death you drop what you gathered since your last rest at a bloodstain. Touch it to
    recover everything; die again before reaching it and it's gone.
  - Open: what drops. A: gold and XP progress since your last rest, with no deleveling (the
    proposal). B: a new Runes currency, spent at sites. C: gold only.
  - Souls-mode players only. Server ALE, plus a flask counter on the client HUD.
- **Messages on the ground.** Written by the WM brain from real events.
  Parked 2026-12-09, brainstorm. Waits: deferred in the brainstorm.

## Alchemy

- **Summoned helpers.** Spirit-ash style summons, made by alchemy.
  Parked 2026-12-09, brainstorm. Waits: deferred in the brainstorm.

## Professions

- **Rich nodes.** Each gathering node has a rare variant (Rich, Ancient or Moonlit) that yields
  more and rarer materials, sometimes with a guardian. Harvesting a zone too much thins its
  nodes for a while, and material prices follow.
  Parked 2026-12-10 by the owner, sent by the project handoff session. Waits: the owner liked it
  but parked it. When picked up, coordinate with the Alchemy/professions thread
  (local_8884b18f-cbe6-4b32-82fd-f371f07bc98c), which owns Fishing, Cooking, Skinning and
  Leatherworking.

## Nightfall expeditions

Sent 2026-12-10 by the Nightfall expeditions planning session. Each waits as the "Later"
section of the spec, docs/superpowers/specs/2026-12-10-nightfall-expeditions-design.md, puts it.

- **Run HUD.** A client HUD for the run's timer and Nightfall meter. Today the run uses server
  messages and raid warnings only.
- **Nightfall in the open world.** A ring closes on a zone at night, creatures promote heavily,
  and a Tyrant waits at the centre.
- **Weekly seeded runs.** A fixed dungeon with fixed curses and blessings.
