# Elden Ring casting and archery

- Branch: `docs/er-ranged-casting`, worktree `worktrees/er-ranged-casting`
- Design: `docs/superpowers/specs/2026-12-12-er-ranged-casting-design.md`
- Plan: `docs/superpowers/plans/2026-12-12-er-ranged-casting.md`

Next: the owner runs the import and the bake below, then plays: casting first, then the bow.

## What landed

- **Casting** (`souls/cast_motion.rs`, `cast_action.rs`, `catalyst.rs`): a cast is an engine action
  with a start, a loop and a release. Tap or hold, same mana. Taps chain. Nothing is paused or
  slowed to fill a cast time.
- **The server's half** (`rustwrath_souls_catalysts.lua`): lands the share, for heals and ground
  spells too. Shots and spells wear down stance (`rustwrath_souls.lua`).
- **The body** (`souls/retarget.rs`): standing, a cast moves the whole body; with a movement key held
  the legs walk under it.
- **The bow** (`souls/bow_motion.rs`, `ranged.rs`): Elden Ring's draw, hold, release, stance and
  recovery; a press in the recovery is kept.
- **The bake and the import** (`er-skill-arts.py`, `er_vfx/bake.py`, `kit_import.rs`): the new clips,
  the `Cast…` rows and their effect cues.

The roadmap rows "Casting as in Elden Ring" and "The bow as in Elden Ring" give the numbers.
`[live]`: `cast_start_speed` (1), `er_bow` (on). `wand_release` is gone.

## The owner's steps

From the client folder, one after another. The server script is already live and still understands
the old client.

```powershell
$env:ER_GAME_DIR = "D:\SteamLibrary\steamapps\common\ELDEN RING\Game"
$env:ER_FILES = "D:\Projects\elden-ring-combat-rewrite-reference\er-files"
python scripts/er-skill-arts.py extract
python scripts/er-skill-arts.py bake
python scripts/er_vfx/bake.py
Copy-Item D:\Projects\elden-ring-combat-rewrite-reference\assets\player_anims.bin benilla-config\combat\player_anims.bin
cargo build -p benilla-combat-core --bin import_kit
pwsh scripts/import-kits.ps1
```

Before these steps the casts already tap, hold and loop on the clips baked earlier, and the bow keeps
WoW's clips.

## Nobody has seen in game

- Any of it. See Verification for what was checked.
- Where the bowstring ends: it should follow the right palm. Elden Ring's draw hand pinches the
  string, so it may sit a few centimetres off the fingers.
- The bow's angle. It was measured in Elden Ring's clips (upright at full draw, its front ahead, in
  the same hand frame as a sword), not seen on a WoW body.
- The feet while a cast or a draw starts and stops walking (0.18 s blend).
- Every number: the tap's share, the stance damage, 10 points of stamina a cast.

## Verification

- CI run 48916065814 (`48dc7bfa2`): fmt, `cargo check` and the test build passed, and so did every test
  of this change. The run failed on three library tests of code this change does not touch:
  `lanes::guard_tests::every_handler_queue_a_feed_takes_is_on_a_lane_or_listed` (`live_pass::feed_pass`),
  `er_fx::data::tests::bullets_sounds_and_dummies_read` (a sound id loses digits; it failed on
  2026-12-11 too) and `protected_gate::a_handler_an_addons_call_fires_runs_as_its_own_code`
  (`OnAttributeChanged`). All three are fixed in the commit after it. The sound one was a fault in
  play: 352 of the 387 baked sound ids, and the bullet ids past 16,777,216, lost digits, so those
  sounds never played and those bullets' children were not found.
- Clippy, the player tests and the `live_code` check run only in a hand-started full run, never on a
  push: not run for this change.
- The Lua audits pass. The server loaded both scripts on 2026-12-12 without an error.
- One review of the whole branch; its two faults (a target that died during the cast, leaving Souls mode
  during one) are fixed.

## Left for later

- A second heavy press during the start or the hold is dropped, not kept. A tap pressed after the
  next-cast frame leaves about 0.1 s late.
- A cast's rows reach nearby Souls players as `SWING`; what their clients show is unchecked.
- A cast the server refuses still costs its 10 stamina.
- The bow's draw takes as long as WoW's Load clip, so a long one plays it a little slow.
- A modified client could cast heals and ground spells from its slots at once, at up to 150 %.
- Crossbows and guns: the stance is in; their own shot clips (`a046`) are in the bake and wait for
  the owner to accept the bow.
- A damage-over-time spell tapped and then cast whole from the action bar keeps the tap's share on
  that target until its entry runs out (60 s at most).
