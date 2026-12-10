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
  - `.memorize` at an innkeeper, out of combat, opens the server panel to fill the slots.
  - The `RWCAST` channel: `HELLO`, `SELECT`, `SLOTS`, `WALKCAST`.
  - Table `rw_spell_slots` (characters DB), created by the script.
- **Client** (`crates/benilla-souls/src/catalyst.rs` and seams in `benilla-app`):
  - With a staff in the main hand (or a wand while the ranged stance is drawn), the heavy casts
    the selected slot as the stock cast. Targets: the lock, else a hostile WoW target, else the
    hip assist's pick; a helpful spell takes a friendly target, else the caster; a ground spell
    goes to the lock's or the target's feet, else where the camera's line meets the ground.
  - Mouse4 (`[live] spell_cycle_key`) cycles the filled slots.
  - A roll cancels the cast. No swing or sprint starts during it.
  - Moving is held still during the cast. Once the server sends `WALKCAST 1`, the player walks
    instead, with the walk set on the wire.
  - The slot widget (`assets/ui/SpellSlots.xml`): the selected spell's icon, its cooldown and
    `n/count`, left of the stamina bar.
- **Server C++ for the next batch**, not built: S03-01 walk-cast
  (`integrations/server/patches/{core,mod-ale}/S03-01-walk-cast.patch`; dev branches
  `s03-walkcast`).

## Owner's to-do

1. Build and launch the client from dx (Rust changed: a new module, so a full rebuild, not a
   hot patch).
2. In game: Souls mode, a staff, `.memorize` at an innkeeper, fill a slot, then heavy. Use Mouse4
   to cycle. A wand works the same in the ranged stance.
3. With the next server batch, build S03-01. Until then, casting plants the feet.

## Not seen in game (all of it)

- None of this has run in game. Rust is not compiled here; CI compiles it on the landing push.
- That the UI layer receives `CHAT_MSG_ADDON` for the `RWCAST` whispers the tap passes on.
- That `CMSG_CAST_SPELL` with no unit target works for no-target spells, and with the caster's own
  guid for helpful ones.
- The cast animation over walking legs (the spec's upper-body cast hold) is not built: the
  stock cast animation plays as the server sends it.
- The ground point for `g` spells with no lock or target uses the scenery ray (45 yards).
