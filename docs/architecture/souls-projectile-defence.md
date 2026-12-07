# Souls combat: dodging and guarding enemy projectiles

**Status:** implemented, 2026-12-05, not yet tried in play. Builds on
[client authority](souls-combat-client-authority.md) and the melee strike pipeline in
`integrations/ale/rustwrath_souls.lua` and `crates/benilla-souls/src/server.rs`. Server half:
`integrations/ale/rustwrath_souls_bolts.lua`. Client half: `crates/benilla-app/src/souls/bolts.rs`,
the bolt flight in `crates/benilla-app/src/entities/missile.rs`, and the judging in
`crates/benilla-souls/src/server.rs`.

## Why

In Souls (ER) mode, enemy melee is a telegraphed strike the player can roll through, guard or
parry. Enemy arrows, throws and spell bolts were still stock WoW: they home in, the server rolls
the outcome on its own, and the player's roll and guard never count. The owner asked why they
can't dodge or block projectiles. This design makes them answerable the Elden Ring way.

## Goals

- A Souls player can avoid a creature's single-target projectile or spell by rolling or by
  moving, and can take it on a raised guard.
- What the player sees is what counts: the bolt the client draws is the bolt the client judges.
- A dodged bolt does no damage and leaves no slow, stun or damage over time.
- Tuning (which spells home, how much the rest steer, guard shares) lives in the server script,
  so it changes with a hotpatch, not a client build.

## Non-goals

- Players' own projectiles, PvP, and playerbots.
- Ground and area spells (Blizzard, Rain of Fire, Frost Nova, breath cones): they stay stock.
- Periodic ticks of an aura that already landed.
- A server rebuild or restart: the server takes ALE Lua only (no DB rows needed).

## Anti-goals

- A dropped or late message must never make the player immune: no answer means the hit lands.
- No change for players with Souls mode off, or with the client's `server` or
  `enemy_projectiles` switch off.
- No breakage of creature AI: the creature's cast, cast bar, cooldowns and scripts run as stock.

## Decisions (the owner's)

1. **Two kinds of incoming projectile, picked per spell.**
   - **Homing:** arcane spells, spells with no projectile (`Spell.dbc` Speed 0), and a chosen
     list (`BOLT_HOMING` in the server script). They lock on as in stock WoW; the player avoids
     them by timing: a roll whose i-frames cover the moment of impact.
   - **Straight:** every other projectile. It flies at a spot a little ahead of where the
     player stood at launch (half of the way their run will carry them in its flight time, at
     most 3 yd), with only a little steering. Since 2026-12-06 (owner: "seeking on projectiles
     is a bit much. lets drop it by half and instead add a bit of target leading") the steer
     is half what it was and the lead is new. Turning or stopping after the launch, stepping
     aside from a standing start, or outrunning a long shot makes it miss; rolling through it
     also works.
2. **Guard blocks both.** Arrows and throws (physical) are guarded exactly like melee: the
   shield and weapon formulas of `resolve_strike`. Spell bolts taken on a guard are cut, not
   stopped: a shield lets about 30 % through, a weapon about 60 % (both ESTIMATE), and the
   bolt's slow or stun still lands.
3. **Approach: hold and re-apply**, chosen over a server-side judge and over replacing enemy
   casts with scripted strikes.

## Approaches considered

| Approach | What it does | Trade-off | Verdict |
| --- | --- | --- | --- |
| Hold and re-apply | The stock cast runs; on impact the server zeroes the damage, waits for the client's verdict, then deals the hit, a cut hit, or nothing | Keeps client authority and creature AI; riders are live until the verdict | **Chosen** |
| Server judges | The server checks the player's position against the bolt's spot; the client only draws | Fewer messages, but the server doesn't know the exact i-frames or guard; breaks the client-decides rule | Rejected |
| Scripted strikes | Cancel enemy casts and replace them with STRIKE-like bolts | Breaks creature spell scripts; every rider rebuilt by hand | Rejected |

## How it works

### The shared moment

Stock WoW fixes a projectile's arrival at launch: distance to the target divided by Speed
(AzerothCore's delayed spell; the client's `launch_flight`). A straight bolt aimed at the
player's launch spot reaches that spot at exactly that moment. So the server lands the stock
spell and the client judges at about the same moment, apart from network delay. A spell with no
projectile lands at its GO. The two can still differ by a few hundred ms: AzerothCore floors a
flight at 5 yards and measures to the target's centre, so a close bolt can land on the server
after the client has already judged it (handled below).

### Server (`rustwrath_souls_bolts.lua`)

A separate script, so the melee script stays untouched; it reads `RUSTWRATH_SOULS.is_on` from
`rustwrath_souls.lua` to know who plays in Souls mode. Both go into `lua_scripts`.

1. **Hold.** `ALL_CREATURE_EVENT_ON_MODIFY_SPELL_DAMAGE_TAKEN` (event 11,
   `(event, creature, target, damage, spellInfo)`, `creature` is the attacker, returns the new
   damage). AzerothCore runs it at the top of `Unit::CalculateSpellDamageTaken` for every spell's
   direct damage, ranged weapon shots (Shoot, Throw) included, before armour, critical roll and
   resilience. When the target is a Souls player and the spell is harmful and single-target, it
   records a hold `{ caster, name, damage, school, at }` and returns 0.
2. **Verdict.** The client sends `BOLT <creature guid> <spell id> <hit|guard|dodge|miss>`. The
   id maps to a name with `GetSpellInfo(id):GetName()` (ALE's `SpellInfo` has no id getter, so
   holds match by caster and name, oldest first):
   - `hit`: `creature:DealDamage(player, damage, false, school)`.
   - `guard`: the same, cut by the guard share (decision 2); sent even at 0 so the hit registers.
   - `dodge` / `miss`: no damage, and the spell's aura from that caster is removed.
3. **Verdict before its hold.** A verdict with no hold yet is kept for `BOLT_GRACE_MS`; when the
   hit lands within that time it is applied inside the stock hit (`hit` returns the damage as is
   and keeps its critical roll, `guard` returns the cut, `dodge`/`miss` return 0 and remove the
   aura a moment later). For a spell with no direct damage (a pure slow, a damage over time) the
   kept verdict never meets a hold; a `dodge`/`miss` removes its aura at once.
4. **Timeout.** A hold with no verdict after `BOLT_GRACE_MS` (ESTIMATE 600) lands as a hit. A
   verdict that comes later than that (up to `BOLT_LATE_MS`) is ignored: the hit stands. On
   `MODE 0`, logout or script close, every hold of that player lands as a hit.
5. **Tuning sent to the client.** On `MODE 1` the server sends
   `BOLTS <steer yd/s> <homing ids, comma-separated>`: how fast a straight bolt's aim drifts
   toward its target (ESTIMATE 0.75 yd/s; 1.5 until 2026-12-06) and the homing list. Edits are a hotpatch; clients get
   them on their next MODE keepalive. Keep the list short: an addon message holds 255 bytes.

ALE's `DealDamage` with a spell argument ignores the amount, so held damage goes through the
school form, which logs as a plain hit of that school, not the spell's name, and runs armour
(physical) and absorb/resist once. The critical roll and a physical shot's block are lost on a
held hit.

### Client (`benilla-app` missile code, `benilla-souls` judging)

1. **Which bolts are ours to judge.** A harmful single-target missile from a creature (guid high
   word `0xF130`/`0xF150`) aimed at us, while the link is up and `enemy_projectiles` is on.
   Instant spells with no projectile (a creature's `SPELL_GO` with Speed 0, one hit, us, no
   destination) are judged at the GO.
2. **Classify.** Homing if the school is arcane, Speed is 0, or the id is in the server's homing
   list; else straight.
3. **Fly.** A homing bolt flies as before (`missile.rs`, arrives on time). A straight bolt aims at
   our position at launch moved by the lead (`souls::bolts::lead_point`: our smoothed ground
   velocity times the lead share, over what is left of the flight, capped), and its aim point
   drifts toward our live position at no more than the steer rate, arriving at the same
   deadline. `benilla-souls` publishes the lead velocity and the cap through the live store
   each frame (`server::bolt_lead`), because the missile system takes no Souls parameters; the
   share and the cap are the `[live]` settings `bolt_lead` (0.5) and `bolt_lead_cap` (3 yd) of
   `souls.toml`.
4. **Show it as the judge will say** (2026-12-07). The verdict reaches the server a moment after
   the arrival, so the flight shows the likely verdict at once (`souls::bolts::bolt_look`), from
   the defence `benilla-souls` publishes each frame (`souls.bolt_defence`: the i-frame span with
   the tolerance, and the guard's facing while one is up):
   - **off our body, or into the roll's i-frames:** no impact and no flinch. It flies on along
     its heading (`souls::bolts::LooseBolt`, flown by `fly_loose_bolts` in the Souls dispatcher)
     until its line meets the scenery: an arrow (ammunition, or a missile model named as an
     arrow) falls under gravity and stays stuck where it lands, as the player's own do; a spell's
     bolt bursts there (its ground impact). One that meets nothing in `loose_bolt_seconds`
     (2 s) goes.
   - **a raised guard facing its caster:** the shield block clip and the spell's impact with no
     flinch. An arrow glances off the guard, tumbles and sticks where it falls; a spell's bolt
     is spent.
   - **a hit:** the stock impact and flinch, and an arrow stays in us, riding the bone it struck
     (`StuckArrow`, the same follower as the player's arrows in creatures).
   - A miss the wire already reported keeps the stock arrival on our body.
   `[live]` settings: `loose_bolt_seconds` (2), `loose_arrow_gravity` (9 yd/s²); the stuck
   arrows share `arrow_stuck_seconds` and `arrows_stuck` with the player's.
5. **Judge at the deadline** (plus `DODGE_TOLERANCE_SECONDS`), like a melee strike:
   - a straight bolt that ended farther than `BOLT_HIT_RADIUS_YARDS` (ESTIMATE 1.0) from us:
     `miss`;
   - then `dodge` if the i-frame span covered the arrival;
   - then `guard` if guarding and the caster is inside our frontal 120 ° (ESTIMATE); a caster we
     can't see counts as in front;
   - else `hit`. Projectiles can't be parried.

## Known gaps (accepted)

- **Riders are live until the verdict.** The stock hit puts its slow or stun on as it lands; a
  dodge or miss removes it up to `BOLT_GRACE_MS` later. Entering combat and losing stealth come
  from the stock hit and are not undone. Stripping riders at once and re-adding them on a hit
  would refresh their durations and need an id the hook doesn't get, so it was not done.
- **A held hit lands a round trip after the bolt** (the judge's 0.1 s tolerance, then the
  verdict's trip to the server), up to `BOLT_GRACE_MS` when the verdict is lost. ALE's
  `DealDamage` sends it as a melee swing; the client notes each `hit`/`guard` verdict it sends
  and takes that caster's next swing on us as the bolt's hit (`bolts::take_bolt_landing`): no
  swing clip on the caster, no second flinch (2026-12-07).
- **Held hits show a 0-damage line in the combat log**, then the real hit as a plain school hit.
  Floating combat text on oneself is not drawn by the client, so nothing flashes on screen.
- **A miss or resist the server rolls before the hook stays stock**: no hold, nothing to judge.
- **The look is a prediction.** It follows the defence at the arrival; a roll begun within the
  tolerance after it still judges `dodge` while the bolt was shown striking. Instant spells with
  no projectile keep the stock impact.
- **Any creature single-target spell damage goes through the hold**, procs and power burns
  included. Ones the client never saw a missile or GO for get no verdict and land after the
  timeout, up to 600 ms late.
- **`GetAura` takes no caster:** with two casters of the same spell on the player, the strip
  checks only the first aura it finds and may leave the dodged one on.

## Calls I made (the owner can overrule)

- Spells that are instant and have no projectile give nothing to react to; they still go through
  the hold, so a roll that happens to cover them counts. No extra warning is drawn.
- Homing bolts get no new HUD marker; the cast bar and the bolt itself are the tell.
- The hit radius, steer rate, lead share and cap, guard cone, guard shares and grace time are ESTIMATE values, tuned
  in play.

## Verification

The owner's live run: a caster and an archer in Northshire, one dodge, one guard and one hit of
each kind. `TRACE` in the server script prints every hold and verdict to the server log.
