# Server-described effects (SFX)

Status: first version, 2026-12-06. Compiled and tested by CI; the server half is mock-tested. Not
yet checked in game.

## What it is for

Alchemy and enchant effects borrow stock spell visuals, which cannot show an area's edge, the
units an effect can act on, or a strand between two units. With SFX the server describes a look
as one line of text and the RustWrath client draws it, so a new look is a server change alone.

## The layers

| Layer | What is drawn | Anchor |
|---|---|---|
| Ring | A circle on the ground, with a slow pulse inside its edge; optionally upright jointed stalks round it (a bamboo fence) | A world point, or a unit's feet (it follows the unit) |
| Mark | A small turning ring: "this one can be acted on" | A unit |
| Strand | Swaying lines from one unit to another; with no second unit, rising from the first and waving about it | One or two units |
| Burst | Streaks thrown out from a point and falling | A unit or a world point |

Everything fades over its last half second. The client keeps at most 96 looks and none longer
than ten minutes. The screen tint and black-out of alchemy wave 9 are a separate, older channel
(`CFX`, `alchemy_fx.rs`).

They are drawn with gizmo lines, as the fishing line and the bowstring are: two pixels wide, no
textures. That is what lets the whole client half patch into a running client, and it is the
limit of this version: a look is line work, not particles or models.

## Wire

Addon whispers to oneself, prefix `RWSFX`, TAB-separated. Positions are world x y z (the server's
axes), units their GUIDs, colours `RRGGBB`, times in seconds.

```text
RING   <id> <unit|0> <x> <y> <z> <radius> <colour> <seconds> <posts>
MARK   <id> <unit> <colour> <seconds>
STRAND <id> <from unit> <to unit|0> <colour> <seconds> <count>
BURST  <id> <unit|0> <x> <y> <z> <colour> <seconds> <count>
OFF    <id>
CLEAR
```

A line whose id is already shown replaces it, so a long look is sent again every few seconds to
reach players who came near later.

## Where the code is

- Server: `integrations/ale/rustwrath_sfx.lua` (`RUSTWRATH_SFX.ring`, `ring_on`, `mark`,
  `strand`, `burst`, `burst_at`, `off`). A look goes to every player within 80 yards of the unit
  it is about, or to one named player; playerbots are skipped.
- Client: `crates/benilla-souls/src/sfx.rs` (`receive`, `draw`, on the combat dispatcher, in any
  combat mode). The chat handler puts the lines in the live store
  (`benilla_app::souls::server::tap_addon`).

## What uses it

| Effect | Look |
|---|---|
| Bamboo Loop | A green ring at the loop's edge with bamboo stalks round it |
| Red Gate, Wraparound Border, Leshy's Path | A ring at the edge (red, blue, moss) |
| Every alchemy zone (wave 6, 41 kinds) | A ring at its edge: red-orange if harmful, green if kind; a kind may set its own colour (`look`) or none (`ring = false`) |
| Meat Grinder | Unseen: only its owner sees a faint dark ring. On a catch, a red spray off the victim and a stain for three seconds, for everyone near |
| Clap Swap | The bearer sees a blue mark under every unit it could trade places with (at most 12, the nearest); a flash at both ends on a swap |
| Mother's Hair | Dark strands waving about the bearer; a lash to whoever they wrap |

Clap Swap's rule changed with it (owner, 2026-12-06): drunk by yourself, it trades places with
any friendly unit in sight within 40 yards, world NPCs included, as well as groupmates, your own
servants and hostile creatures. With no target, the nearest such unit. A swapped world NPC walks
home eight seconds later if it is out of combat.

## Automatic looks

Since 2026-12-06 the alchemy effect engine (`rustwrath_alchemy_effects.lua`, "Automatic looks")
gives every effect a look without anyone drawing one. It hangs on the engine's `cast`, which
every lasting shape and every instant hit passes through; the few wave files that cast a shape
themselves call `E.look(unit, key, ms, from)`.

| Look | When | Id |
|---|---|---|
| Mark | A shape settles on a unit for 1.5 s or longer: one turning ring per unit, in the colour of the effect's essence, for as long as the longest such shape lasts (at least 3 s) | `alch:<unit>` |
| Strand | An effect borne by one unit puts a shape on another: a strand from the bearer to it, kept up while the effect keeps reaching it; at most six per bearer | `alch:<bearer>:<unit>` |
| Burst | A damaging shape lands after the application itself (a debt come due, a bomb, a bolt) | `alch:b:<unit>` |

Whose effect a cast belongs to is known while the effect applies. A cast from a timer is given
to the unit's own running application, else to the newest application running within 45 yd, so
with several brews at work near each other a strand or a colour can be attributed wrongly.
A hiding player's looks (shapes `E.LOOK_PRIVATE` names: the stealth wave's, and any key with
stealth, hide or burrow in it) go to that player alone. `E.LOOKS` switches each layer.

Measured by the effect audit (`integrations/ale/audit/`): 630 of the 677 effects show a look in
a plain fight. The rest either act only through an instant hit or heal at the moment of use,
which the brew's own impact visual shows, or wait for a condition the audit does not offer.
The automatic looks say that something is on a unit, that two units are linked, or that a hit
came from an effect; they do not say what the effect does. A look made by hand (the table
above) is drawn as well.

## Not done

- Enchant procs have no looks yet (the automatic looks cover alchemy effects only).
- Bamboo is line work; no stock bamboo model exists in the 3.3.5 files.
- Rings are flat at their centre's height, so on a slope part of a large ring is under or above
  the ground.
