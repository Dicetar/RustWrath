# Elden Ring effects as Elden Ring draws them: plan

Owner, 2026-12-11: "I think you need to implement some way to display ER effects as it is in ER".
The server stand-ins for Storm Blade and Vacuum Slice are gone (c5ccc31c5), so what the client
draws is all there is. This plan replaces the approximation in
[the first design](2026-12-10-ash-of-war-effects-design.md) step by step. Each step ends in
something the owner can look at in game, and each says what it needs from him.

## Where the approximation falls short

What the bake reads from an FXR today, and what Elden Ring also uses:

| FXR part | Today | Elden Ring | Seen as |
|---|---|---|---|
| Node transforms | translation only, summed down the tree | translation + rotation per node, and the emitter's own axis | wisps rise straight up instead of along the blade or forward |
| Emitter direction | a cone around world up | the shape's direction in the node's frame | same |
| Attachment frame | a point (dummy position) | the dummy's full frame (position + orientation), following the bone | effects don't turn with the weapon |
| Colour | HDR keys squeezed into 0..1 | HDR colour into an HDR target, then bloom and tone mapping | white blades faint, dark smoke dominant |
| Blend | add / alpha by the appearance, maskless textures forced to add | the material's blend and its texture channels (mask, colour, normal) | some parts too opaque, some missing |
| Tracer (weapon trail) | ribbon between grip and tip, or a level band | ribbon in the emitter's frame with its width along a set axis, UV per segment | close for blades, guessed for bullets |
| Model parts (605, 10015) | not drawn | a FLVER mesh with its own material, scaled and faded by curves | Vacuum Slice's and Storm Blade's travelling wind blade is missing |
| Distortion (607), radial blur (608) | not drawn | screen-space refraction of what is behind | the "air" of wind effects missing |
| GPU particles | not drawn | compute-driven particle sets | dust, sparks missing on some Ashes |
| Effect ids < 1000 (400, 410, 420, 430) | unresolved | resolved per weapon (ids in no common bank) | the main slash effect missing on ~half the Ashes |

## Steps

Each step is one landing: bake changes (Python, no game data in git) and client changes. "Hot"
means dx can patch it into the running client; "restart" means a client restart from dx (new
files, systems or render pipeline); "rebuild" means a full build.

1. **Frames, not points** (restart once, then hot).
   - Bake: each node's full static transform (translation + rotation), the emitter shape's
     direction and the dummy's orientation (FLVER dummy forward/up vectors).
   - Client: each effect keeps a frame (position + rotation) from its anchor: dummy → its bone's
     posed rotation × the dummy's bind orientation, bullet → its flight direction, blade →
     grip-to-tip. Particles start and move in that frame; tracers span their frame's axis.
   - Fixes: wisps flying up, bullet trails' orientation guessed.
   - Research first: the meaning of the rotation fields and of each shape action's direction,
     checked against [EvenTorset's FXR docs](https://github.com/EvenTorset/fxr) and SoulsFormats.

2. **The missing effect ids** (hot, bake only).
   - Find how TAE effect ids below 1000 resolve: candidate sources are EquipParamWeapon's
     effect fields, the weapon model's own effects, and the reinforcement (element) fields;
     then bake the resolved effect per kit weapon type.
   - Fixes: the main slash effect on about half the Ashes (Storm Blade's 410, Vacuum Slice's).
   - Research first: dump the 400–440 cue sites against the weapons that play them.

3. **HDR colour and bloom** (restart: render pipeline).
   - Client: ER effects draw into an HDR colour target (`Rgba16Float`) with their real colour
     values, add a bloom pass on that target only, then tone map and composite over the frame.
     The world keeps its own look; only ER effects glow.
   - Fixes: faint white blades, smoke dominating.
   - Owner check: brightness against footage. A `[live]` exposure value tunes it without a
     rebuild.

4. **Model parts** (restart).
   - Bake: the FLVER meshes that model appearances use (sfx model banks), as plain
     vertex/index buffers with their textures; their curves (scale, colour, alpha, UV scroll).
   - Client: draw them in the effect's frame with those curves, through the step 3 target.
   - Fixes: the travelling wind blade of Storm Blade and Vacuum Slice, glintblades.

5. **Distortion and radial blur** (restart).
   - Client: a post pass that offsets the scene by the effect's normal-map texture, in the
     effect's screen area.
   - Fixes: the air of wind effects.

6. **Blend and material channels** (hot).
   - Bake: each material's blend mode and which texture channel is the mask, instead of the
     maskless guess.
   - Fixes: the remaining too-opaque or too-faint parts.

7. **GPU particles** (restart). Last: the fewest Ashes need them.

## How each Ash is checked

- A reference per Ash: ER footage (the owner's, or a published clip), frame-stepped at the cue
  times the bake gives.
- An in-client view: `/erfx <skill>` plays one Ash's effects on the spot, slowed, with no
  server, so a comparison does not need a fight. Needs a restart once (new command).
- Order: Vacuum Slice, Storm Blade, then the coverage list's order. Each Ash's row in
  `docs/souls/ash-effects-coverage.md` gets a "looks like ER" column: yes, close (what
  differs) or no.

## What needs the owner

- A client restart for steps 1, 3, 4, 5 and the `/erfx` view; the rest hot-patches.
- No server work and no rebuild of anything but the client.
- Reference footage, or a yes to using published clips, for the comparison.
- His look at each step's result, since nothing here can be seen from the session.

## Size

Steps 1 and 2 are each about a day of work and research. Step 3 is two to three days, because
it adds render-graph work in `benilla-world`'s effect lane, owned by the world renderer. Steps 4
and 5 are about a week together. Step 7 is optional. Steps 1 and 2 come first: they fix the most
visible faults with the least risk.
