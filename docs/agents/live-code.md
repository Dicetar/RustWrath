# Writing client changes that hot-patch

The owner plays through `dx serve --hot-patch` (`tools/launch-client.ps1 -LiveCode`). Every
landed client change reaches the running client as a patch, and a restart ends the owner's
game session. Write every client change so it patches. The design and its limits are in
[ADR-0002, "Live code"](../architecture/adr-0002-live-client-modules.md#live-code).

A patch replaces **function bodies** in every workspace crate the client links: `benilla-app`,
`benilla-souls`, `benilla-ui`, `benilla-lua`, `benilla-mlua`, `benilla-world`, `benilla-formats`,
`benilla-net`, the protocol crates and the rest. It cannot change what is already in memory or
already built: the Bevy schedule, the layout of values that exist, statics, and pointers kept
from before.

## What patches, and the form to use

| You want to… | Patch-proof form |
|---|---|
| Change what a function, system, decoder or Lua native does | Edit its body. Patches as is. |
| Add a system in `benilla-souls` | A `live::run(world, system)` line in a Souls dispatcher (`claim_pass`, `input_pass`, `drive_pass`, `combat_pass`, `effect_pass`, `retarget::pose_pass`). |
| Add a system anywhere else in the client | A `live::run(world, system)` line in a pass in `crates/benilla-app/src/live_pass.rs`: `feed_pass` (a push the UI tick must see), `before_control_pass` / `after_control_pass` (around the player controller), `drain_pass` (a drain of what the Lua asked for), `post_update_pass`. |
| Change a scheduled system's parameters | Move it into a pass or dispatcher first, then change them; `live::run` rebuilds its state. |
| Keep new state | `live::var` / `set_var` / `with_var` under a prefixed name; a struct goes in `live_state!`. Never a new field on a resource, component or long-lived value. |
| Add a setting or key bind | The `[live]` table of `souls.toml`, read with `live_flag` / `live_number` / `live_key` and a default in code. Never a new field on a config struct. |
| Fix a Lua native or library function (`benilla-lua`, `benilla-mlua`, UI natives) | Edit the body; it takes effect at the next `/reload` (the VM keeps the pointers it registered). Say "needs /reload" in the commit. |
| Change Lua, XML or an addon | `/reload`, as always. |
| Add a new source file (module) | Patches: dx adds the file to its watch list. |
| Keep state in a `static`, `LazyLock` or `thread_local!`, new or old | Use the live store, or a `LiveShared` (`benilla_world::live_shared`) connected in `live::share_tables`. A patch rebuilds the changed crates and every crate above them, and each static of a rebuilt crate starts over at its initial value in the patch's own image. That empties a plain table at every patch; a cache that refills itself is fine. |
| Fix data derived before the patch (templates, spell catalog) | Put the deriver in `live_code::Rederive`; it re-runs on the frame after a patch. |

## Still a restart

Only these, and say so in the commit message ("needs a client restart: …") before landing:

- a changed layout of a type the ECS or a long-lived value already holds (a new field on a
  resource or component, a changed enum held in one);
- a changed initializer of an existing `static` or `thread_local!`;
- an `add_systems`, `add_plugins`, `init_resource`, `add_message` or `configure_sets` line, or a
  system that must sit at a point of the frame no pass covers;
- a new dependency, a Bevy upgrade, a `Cargo.toml` feature change;
- a change to the dx patch or the launcher itself.

When one of these is truly unavoidable, batch it with other restart work and tell the
coordinator, so the owner restarts once for all of them.

## When a patch does not land

dx's own trace is the run folder's `benilla-config/Logs/Launcher/<stamp>/dx.log`:

- `Patch rebuild: changed_crates=[…]` names what the patch saw.
- `not replaying '<crate>': not part of the fat build` for a crate the client links is a dx
  bug, not your change: report it. (A sibling binary such as `benilla-wm-driver` is expected.)
- `Recompiling workspace crates with no captured rustc args` at launch is the capture fix
  making every linked crate patchable; it costs one longer first build.
- `Build failed: Failed to replay workspace crate` is a compile error in the patch, shown
  below it. The running client keeps the last code that loaded; fix and save again.
