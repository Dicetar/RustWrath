# Polish: how creature projectiles at us fly and are shown

Status: ready to merge
Owner: Claude Code / Opus 5.5
Branch: feat/mob-projectile-polish
Issue: none
Next: Owner builds, launches through dx, and checks the in-game list below against an archer and a caster in Northshire.

Owner request, 2026-12-07: "polish ranged combat more - especially mob's projectiles and how
they work and shown".

## What was wrong

- A straight bolt that missed flew on for half a second and vanished in mid-air: no landing, no
  arrow left in the ground, no burst.
- A bolt that met the roll or a raised guard still played its impact and our flinch on arrival;
  only the damage waited for the verdict, so a perfect dodge looked like being hit.
- A creature's arrow that hit us vanished; the player's own arrows stay in creatures.

## What changed (client only; the server script is unchanged)

Design and rules: `docs/architecture/souls-projectile-defence.md`, "How it works", item 4.

- `benilla-souls` `server::drive_link` publishes the defence each frame (`souls.bolt_defence`
  live var: i-frames with the judge's tolerance, and the guard's facing while one is up). The
  guard cone is now one constant (`souls::bolts::BOLT_GUARD_HALF_ANGLE`) for the judge and the
  look.
- `benilla-app` `entities::missile::move_missiles`, at a judged bolt's arrival, shows the likely
  verdict (`souls::bolts::bolt_look`):
  - passed (off our body, or into the roll): it comes loose (`LooseBolt`) and flies on;
  - guarded: shield block clip, the spell's impact without a flinch; an arrow glances off;
  - hit: stock impact and flinch; an arrow stays in us (`StuckArrow` on our body).
- `souls::bolts::fly_loose_bolts` (run from the Souls `combat_pass` dispatcher, before
  `stuck_arrows`) flies loose bolts against the scenery (`Scenery::first_hit`): an arrow falls
  and sticks where it lands, with its weapon's impact sound; a spell's bolt plays its ground
  impact there. Nothing met in `loose_bolt_seconds` (2 s): it goes.
- New `[live]` settings: `loose_bolt_seconds` (2), `loose_arrow_gravity` (9).

Hot-patchable: no new field on a held type (`Missile::overshoot` is kept, unused), no new system
registration (the new system is a dispatcher line), no changed system parameters on a scheduled
system. `LooseBolt` is a new component type.

## Checked

- rustfmt on the touched files.
- Source review of every changed line against `origin/main` (types, fields, visibility).
- Focused tests added in `souls/bolts.rs`: `a_bolt_is_shown_as_the_judge_will_say`,
  `arrows_stick_and_glance` (2 cases). Not compiled, not run locally; CI runs them.

## In game (owner, not seen)

With Souls on and `enemy_projectiles` on, near an archer and a caster:

1. Sidestep an arrow: it flies past and sticks in the ground or a wall behind you.
2. Sidestep a frostbolt: it flies past and bursts where it hits the ground.
3. Roll through either: no flinch and no impact on you; it flies on as in 1/2. Server log
   `souls: bolt ... judged dodge`.
4. Guard facing the archer: block clip, no flinch, the arrow bounces off and lands nearby.
   Guard facing away: a normal hit.
5. Take an arrow: it stays in your body, moves with you, and goes after `arrow_stuck_seconds`.

What could look wrong: a stuck arrow in the player poking into the camera (lower
`arrows_stuck` or `arrow_stuck_seconds`), arrows that stick in the air (scenery missed by the
pick occluders: transports and some doodads), or a spell missile whose model name contains
"arrow" sticking when it should burst.

## Left

- A dodge begun within the 0.1 s tolerance after the arrival still shows the hit (prediction).
- No on-screen "Dodged" / "Guarded" word: floating text on oneself is gated off in the client,
  and the block clip and pass-through are the cue for now.

CI: main run 47870074614 on 17ce19206, success (check and the new tests).
