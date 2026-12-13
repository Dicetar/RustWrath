# Caster and archer polish, second pass

Status: source complete, live on the owner's server and client; not seen in game
Owner: Claude Code / Opus 5.5
Branch: feat/caster-archer-polish
Issue: none
Next: the owner plays it (list below); then tune the ESTIMATE numbers

Owner, 2026-12-12: "Staff now shoots glintstone instead of selected spell, in effect and sound.
Damage lags and range is too low, increase range of all spells casted from catalyst to x3", then
"these archetypes is still rough. Polish them more and bring new features".

## The three spell faults

- **Glintstone in every spell's place**: the cast motion's own clip cues (effects and sounds) fired
  for spells too. They are the wand's alone now (`Cast::er_cue`).
  Since 2026-12-13 (owner: "too bright", a wand shot with the glintstone projectile) the wand has none
  either: it flies its school's own bolt (`bolts::wand_bolt`), with that spell's precast and impact.
  `[live]` `er_wand_bolts = true` brings the Elden Ring look back.
- **Late damage**: the server was told of a hit when the missile arrived, and then flew its own.
  A bolt with a unit is now named at the release with its flight time (`HIT <token> <guid> <ms>`).
- **Range**: aura 857610 (+200 % range) is worn around a cast, as the core range-checks even
  triggered spells; the client's reach and the lock are three times as far.
- Critters were missed by every landing cast ("bolt found nobody"): the search leaves them out, so
  it looks through creatures too.

Left: a bolt with no unit that strikes someone still waits for the core's own second flight. That
needs server patch S03-02 (a C++ build and a restart).

## New

| What | Where | Numbers |
|---|---|---|
| Mighty Shot: skill key, bow slower than 2.4 s, crossbow, gun | `bow_art.rs`, `ranged.rs`, `RUSTWRATH_SOULS.ARTS` | x1.6 damage, x4 stance, arrow x1.35 as fast, falls x0.35 |
| Barrage: skill key, bow of 2.4 s or less | the same | 5 arrows, x0.6 damage each, half stamina each |
| Terra Magica: skill key, catalyst with no weapon skill | `bow_art.rs`, `C.lay_sigil` | +25 % spell damage within 5 yd, 20 s |
| Perfect release, within 0.25 s of whole | `bow_art::perfect`, `Cast::perfect` | shot x1.15, spell x1.25 |
| A caster's reticle: charge, perfect moment, unit, hits | `ranged::crosshair` (late pass, from this frame's camera `Transform`: in `Update` the camera's `GlobalTransform` is a frame old and the reticle jumped while running), `Cast::charge` | `[live]` `crosshair` |
| Out of a roll: draw from the roll's cancel frame, draws and cast starts faster | `bow_art` | x1.5 |
| Cast start | `[live]` `cast_start_speed` | 1.35 (was 1) |
| A press during a cast is kept for the next one | `input.rs`, `catalyst::holds` | 1 s |
| Flurry: skill key, thrown weapon | `bow_art.rs`, `ARTS.flurry` | 3 throws, x0.9 damage each, half stamina each |
| A shot from the hip: lock, then the reticle's enemy, then the selected one (the selected one came second, and the last enemy struck is selected by itself) | `ranged::hip_target` | |
| The aiming reticle's red is sighted on the camera's own line, as the shot is sent; it was a line beside it | `ranged::sight_from` | |
| A bar under the aiming reticle: where the shot falls to at that range | `ranged::falls_to` | |
| Reticle from the hip: the dot is red with an enemy to home on; the ticks keep showing the draw | `ranged::crosshair` | |
| A press during a gun's, crossbow's or thrown weapon's recovery is kept, as a bow's is | `ranged_stance` | 1 s |
| Empty spell slots take the attack spells the caster knows; one taken out stays out | `C.fill_empty`, `rw_spell_slots_out` | |
| The cycle key (`T`) held goes back to the first spell | `catalyst.rs` | 0.45 s |

Arts and the sigil cost mana as a weapon skill does, with no cooldown. Fixed on the way: with a bow
drawn the skill key played the melee weapon's skill.

## Bow faults after the Elden Ring clips (owner, 2026-12-13)

| Seen | Cause | Now |
|---|---|---|
| The nocked arrow points the wrong way | It takes the turn of the HandArrow bone (attachment 35), which WoW sets for its own draw's hand; on the HD bodies it was up to 108 degrees off | `bow_motion::nock_arrow` turns that bone: from the string hand over the bow. Every one of the 40 playable bodies has that bone to itself |
| The string is not drawn | The driver takes `NockLatch` off a moving shooter every frame | A Souls draw keeps it (`bolts::walks_nocked`), and the hands put it on (`BowMotion::nocked`), whatever becomes of the unseen Load clip |
| A side step slides on still legs | `KEYS_MOVE` left out A and D (turn keys) on a held line | `drive.rs` counts the line's bearing; under a shot any movement walks (`retarget::legs_walk`). Casts under a lock had the same fault |
| A side step aims 45 degrees beside the target | The stock strafe turns the body a quarter, and the chest only half the way back | The body stays on its line and side steps (`SQUARE_BODY`, `gait.rs`); on a diagonal it turns an eighth and the chest the rest (`retarget::turn_chest`) |
| The limbs do not bend in a draw begun on the move | The pull read its time off the whole-body clip, and that one plays on the torso | `ranged_flex::remaining` |
| A flinch could finish the draw early | Ready when the Load clip was gone | An Elden Ring draw goes by its time alone |

Other players still see WoW's own bow clips. On the old low-poly bodies with no grip bone the bow
itself is tilted in the hand.

## Checks

- `souls_shot_test.lua`, `weapon_skills_play_test.lua`: pass. `souls_catalysts_test.py`: 59 pass.
- The client compiled and hot-patched the running game. Rust tests run in CI only.

## To check in game

1. A spell from a staff shows and sounds as itself, hits as it arrives, and reaches far.
2. Hold the heavy: the ticks close, turn green at the perfect moment, then gold, then orange.
3. Tap the heavy again during a cast: the next one follows by itself.
4. Skill key with a slow bow, a fast bow, and a staff with no skill of its own. A roll ends a Barrage.
5. Roll, then shoot or cast at once.
6. Two enemies side by side, with a bow or a thrown weapon and no lock: the shot takes the one the
   reticle is on, not the last one hit.
7. Skill key with a thrown weapon: three quick throws. The stock clips play up to 5 times as fast.
8. Aim a thrown weapon (right button) at something 40 yd away: the bar under the reticle is where
   it lands.
9. Draw a bow standing, walking, side stepping and on a diagonal: the arrow lies on the bow, the
   string follows the hand, the legs step, and the bow stays on the reticle.
10. The sigil's look: gameobject 182590 may be the wrong size for 5 yd (`K.SIGIL_OBJECT`).

## Wand damage numbers (2026-12-13)

A resisted wand bolt showed 4294967231 (-65). ALE's school `DealDamage` (no spell id) passes
`SendAttackStateUpdate` the damage left after the resistance, and the core takes the resistance off
again. The health taken is right; the number shown is not. A wand's bolt now lands as its school's
own spell (857611-857616, `strike_spell.wand_row`), cast triggered so the client plays no cast motion.

Still on the old call, so still wrong when resisted: the elemental parts of a swing
(`rustwrath_souls.lua`), poison and burst damage (`rustwrath_weapon_skills.lua`), creature bolts
(`rustwrath_souls_bolts.lua`), boss affixes and two alchemy effects. Server patch S03-03 fixes them
all. It is written, not built: it waits for the next server build with S03-02
(`docs/architecture/server-rebuild-1.md`, "Next batch candidates").
