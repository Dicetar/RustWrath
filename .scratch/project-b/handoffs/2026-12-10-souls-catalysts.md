# Souls catalysts and spell slots (2026-12-10)

Design: `docs/superpowers/specs/2026-12-09-souls-catalysts-spellcasting-design.md` (approved by
the owner 2026-12-09). Plan: `docs/superpowers/plans/2026-12-10-souls-catalysts-spellcasting.md`.

## What landed

- **Server Lua** (`integrations/ale/rustwrath_souls_catalysts.lua`, live without a restart):
  - Spell damage, damage-over-time ticks and heals of spells the player knows gain
    `0.15 × stat / expected`, capped at +40 %, from the catalyst's stat (its attunement, else its
    highest primary stat, Int on a tie). Physical-school spells, creature and item spells and the
    Souls strike spells are not scaled.
  - Spell slots: 2 to start, up to 10. A Memory Stone (item 861010, a consumable) unlocks one
    more. Stones come from promoted creatures (25 %, more with the charms' `catalyst_find`) and
    from every paid bounty.
  - `.memorize` at an innkeeper, out of combat, opens the slots window: drag spells from the
    spellbook onto its sockets, right-click empties one.
  - The `RWCAST` channel: `HELLO`, `SELECT`, `SLOTS`, `WALKCAST`.
  - Table `rw_spell_slots` (characters DB), created by the script.
- **Client** (`crates/benilla-souls/src/catalyst.rs` and seams in `benilla-app`):
  - With a staff in the main hand (or a wand while the ranged stance is drawn), the heavy casts
    the selected slot as the stock cast. Targets: the lock, else a hostile WoW target, else the
    hip assist's pick; a helpful spell takes a friendly target, else the caster; a ground spell
    goes to the lock's or the target's feet, else where the camera's line meets the ground.
  - `T` (`[live] spell_cycle_key`; Mouse4 is the weapon skill) cycles the filled slots.
  - A roll cancels the cast. No swing or sprint starts during it.
  - Moving is held still during the cast. Once the server sends `WALKCAST 1`, the player walks
    instead, with the walk set on the wire.
  - The slot widget (`assets/ui/SpellSlots.xml`): the selected spell's icon, its cooldown and
    `n/count`, left of the stamina bar.
- **Server C++**, built and deployed with batch 2 (2026-12-10): S03-01 walk-cast
  (`integrations/server/patches/{core,mod-ale}/S03-01-walk-cast.patch`; dev branches
  `s03-walkcast`).

## Owner's to-do

1. Build and launch the client from dx (Rust changed: a new module, so a full rebuild, not a
   hot patch).
2. In game: Souls mode, a staff, `.memorize` at an innkeeper, fill a slot, then heavy. Use `T`
   to cycle. A wand works the same in the ranged stance.
3. S03-01 is live: casting walks instead of planting the feet (after the client rebuild).

## Not seen in game (all of it)

- None of this has run in game. Rust is not compiled here; CI compiles it on the landing push.
- That the UI layer receives `CHAT_MSG_ADDON` for the `RWCAST` whispers the tap passes on.
- That `CMSG_CAST_SPELL` with no unit target works for no-target spells, and with the caster's own
  guid for helpful ones.
- The cast animation over walking legs (the spec's upper-body cast hold) is not built: the
  stock cast animation plays as the server sends it.
- The ground point for `g` spells with no lock or target uses the scenery ray (45 yards).

## Bolts: casts with nobody to take them (2026-12-10, owner)

"Casts with no unit target is just ranged projectile shots as with firing a wand." The owner chose
the true projectile over a stock cast at the aim point.

- Client (`catalyst.rs`): a harmful slotted spell with no lock, hostile target or hip pick starts a
  bolt cast. Cost, cast time, cooldown, GCD, speed and range come off the client's spell data
  (`bolts::SpellBoltData`). At release it is loosed along the camera line as an unguided arrow
  (`ranged::claim_arrow`, flown by `ranged::arrow_flight`) with the spell's own missile
  (`bolts::fly_spell_bolt`), and `FREE` goes to the server. A body strike sends `HIT`; the
  landing cast's GO is noted so it flies no second missile (`bolts::take_spell_bolt_go`).
- Server (`rustwrath_souls_catalysts.lua`): `FREE` checks and charges (ModifyPower,
  AddSpellCooldown); `HIT` casts the spell triggered on the struck enemy. Lua tests: 35 pass.
- Owner follow-up (same day): the landing cast lands at once with S03-02
  (`integrations/server/patches/{core,mod-ale}/S03-02-bolt-lands-at-once.patch`, dev branches
  `s03-landnow` from `rw/batch2`; not built, for the next batch); the Lua uses
  `Unit:CastSpellLanded` when it exists. The cast time plays the spell's precast kit (clip, sound
  loop, hand effects) through a synthetic `CastEvent` Start, reaped at release, failed on a
  roll; a bolt striking scenery plays the spell's impact kit on a carrier there.
- Owner follow-up: "Character cast animations must be from ER". Every catalyst cast plays an ER
  cast motion's upper body over the ER locomotion (`catalyst::er_cast_clip`, `ErCast`,
  `retarget::drive_retarget`'s cast layer): Pebble, Flame Sling, Lightning Spear, Cometshard,
  Wrath of Gold, Comet Azur, Heal, Flame Grant Me Strength (each spell's own TAE `a4xx_045010`
  in pack `c0000_a9x`; the `a00` `0500x0` clips first used were item use, eating; table and frames in
  `catalyst.rs`, measured from the TAE). The owner re-runs `python scripts/er-skill-arts.py bake`
  (it now adds `CAST_CLIPS`) and rebuilds; until then the stock cast clip plays. The WoW precast
  kit's sound and hand effects stay. Local only (peers see the stock cast).
- Rough: the client is trusted on the cost and cooldown numbers (the server Lua cannot read them).
  No cast bar during a bolt's cast time. Spells with speed 0 and no missile model (Smite, Shadow
  Word: Pain, Corruption, Fire Blast, Mind Blast, Moonfire, the Shocks, Immolate, Curse of
  Agony, Exorcism, Starfire, Chain Lightning, Icy Touch, Fear) fly nothing visible at 30 yd/s.
  None of it seen in game; needs a client rebuild.

## Semi-final polish (2026-12-10)

- A slot follows its spell chain to the highest rank known (`C.upgrade_ranks`): at the client's
  HELLO and on a learnt spell (Souls players only). A slot memorized at rank 1 used to stay rank 1
  after levelling. Deployed live; Lua tests 37 pass.
- The ER cast motion stops on the server's refusal or interruption of the stock cast
  (`CastEvent` Fail on the player): a refused instant or an interrupted cast no longer plays its
  follow-through. Needs the client rebuild.
- Still rough: other players see the stock cast clip; a bolt the server refuses (a desync on cost
  or cooldown) flies for show with no message; spells with no missile model fly invisibly; casts
  started from the action bar (not the catalyst heavy) keep the stock clip.

## Polish pass (2026-12-10, after batch 2)

- The spell cycle key is `T` (was Mouse4, which the weapon skills took). Claimed while the ER
  layout is on, so WoW's own `T` binding does not fire.
- Stamina is never the catalyst's stat (a Stamina-topped staff sat at the +40 % cap).
- The walk-cast follows the Souls script's state, not the `MODE` line's text.
- Equip events send `SLOTS` only to Souls players (no queries for playerbots).
- `.memorize` drops (SET) are checked like the opening (innkeeper, out of combat).
- ER motion for every hand cast in Souls mode (bar too); missiles from the right hand; charging:
  hold the heavy past the cast time for 1 s, the full charge hits 1.5x (server event 70). A
  harmful cast-time spell at a unit is now a client cast homing on it (no server cast bar, no
  pushback or interrupt), as a bolt is. Unseen in game; needs the ER bake (`CAST_CLIPS`).
- A cast ends a running sprint; no wand or bow shot starts during a cast; the cast honours the
  heavy switch; a cast with no target or ground spot flashes the stamina bar.
- The slot handshake runs again after a relog or a mode restart, and the walk-cast flag is
  cleared with it.
- Checked with batch 2: S03-01 is live (the server answers `WALKCAST 1`); the forced walk's flag
  goes out the frame before the cast. Mana for every class and equip load do not touch the cast
  path (an overloaded roll is refused before it can cancel a cast). The Stamina curve reads
  Stamina; the catalyst no longer does.

## ER cast clips and polish rounds (2026-12-10, evening)

- The ER cast motions were `a00` `0500x0` clips: item use (the owner saw eating). Each spell's cast
  is its own TAE file `a4xx` (pack `c0000_a9x`), `045010` the right hand: Pebble `a401`, Flame
  Sling `a417`, Lightning Spear `a436`, Cometshard `a402`, Wrath of Gold `a429`, Comet Azur
  `a407`, Heal `a434_045011`, Flame Grant Me Strength `a431`. Release is the first event 64.
  Re-baked; the client's `benilla-config/combat/player_anims.bin` is the new bake. f42c97d13.
- A cast bolt whose spell has no missile flies its school's default (47e74da6a).
- Round 1 (25fcd9424): no memorizing while dead. Round 2 (41287d536): a client-refused cast
  shows the stock red error line. Both hot-patched / deployed.
- Unseen in game: the new motions, the borrowed missiles (stand-in spell ids picked from memory;
  a school whose candidates have no missile still flies invisibly), charged damage, the refusal
  lines, the wand wind-up (now 0.4 s to Pebble's release).
- Gap, not built: no cue when a charge completes (ER glows and rings).
- Owner's call: "default spell projectile" was read as the missile-less fallback; if plain WoW
  casting (server missile, no aim or charge) was meant, cast-time spells go back to stock casts.
