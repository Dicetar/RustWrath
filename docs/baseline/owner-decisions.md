# Owner decisions — adopted defaults (vetoable)

Read dated amendments before applying an earlier proposal. The 2026-11-01 sequencing and
single-owner workflow below supersede older permanent agent/crate partitions. Current
assignments belong in [active ownership](../agents/active-ownership.md); operational rules
are in [the workflow](../agents/workflow.md). This record does not establish that planned
modules or alpha acceptance are implemented.

Recorded 2026-10-24 after owner granted execution authority ("you can build, code and do anything you need").
These defaults were recommended by GLM and adopted under a standing execution authorization; **absence of objection is not owner consent** — especially row 1 (maintenance-restart boundary), which stays a proposal until the owner confirms it.
The owner may override any row; later documents must not treat them as owner-confirmed until then.

| # | Question | Adopted default | Basis |
|---|---|---|---|
| 1 | Maintenance boundary | Routine WM definitions/behaviors update live (proven lane). Rare *new native capabilities* (new C++ primitives, new wire framing) may use a declared, planned maintenance restart; goal is rarity, each preceded by a recorded gap. | GLM recommendation, response 02; Astra flagged as open owner question |
| 2 | Addon compatibility targets | First: installed WM addons (WMBridge, WM_Multiclass, WMQuestieCompat; the Spellwright flow was dropped 2026-12-05). Then: owner to pick exact Bagnon/Bartender4/Questie-335 builds. | Plan rev 3 P5 |
| 3 | First route | Northshire → Elwynn tile boundary (Hogger stretch optional). | GLM R4 default |
| 4 | Souls combat sequencing | Optional parallel work, never a gate prerequisite. | Astra correction, accepted |
| 5 | Stock-client coexistence | Not a product goal. Fallback deployment retained; baseline-protocol invariant maintained as regression check. | Response 01 R8 / plan rev 3 |

## Long-term goals added by owner

| # | Goal | Added | Staged interpretation (proposal, vetoable) |
|---|---|---|---|
| 6 | **Client-side hot-patching** — live client changes without client restart/rebuild, mirroring the server-side live-change rule | 2026-10-24, owner message | **C1:** hot-reload of client data — assets via a file-watch/re-import path on the manifest loader (ticket 05 must leave a seam), tuning/config files, and Lua/XML (the addon host already has a reload lifecycle; stock `/reload` semantics). **C2:** WM-pushed client-side definitions — the native client channel (ticket 11) carries versioned client-content publications (UI tweaks, shell visuals, tuning) to connected clients. **C3, optional/last:** hot-swappable native presentation modules (dylib with stable ABI, swap at state boundaries) — explicitly not promised by the base plan's extension model; only if C1+C2 prove insufficient. |

2026-10-31 update: the owner promoted native presentation hotpatching to immediate work and
approved the one-time host rebuild/restart. Routine supported changes should then activate in
place, using `/reload` for UI. ADR-0002 records the supported interfaces and maintenance limits.
The owner subsequently transferred graphics, rig math and integration scheduling to Astra;
OpenCode retains playable combat. The post-edit pose seam and restoration adapter are now
implemented, with a focused reload/non-accumulation check passing. Actual client activation
still requires rendered acceptance. File-watch support alone does not establish complete
asset/model hotpatching.

2026-11-01 owner-confirmed decisions:
1. **Track Sequencing**: Finish the playable Northshire alpha route first (roaming creature
   position sync, NPC Unknown/Dead state, cast-state gate, remaining FrameXML/UI parity, and
   camera-dependent magenta lighting / HD model fixes), then expand the hot-pluggable module
   system and implement Souls / Elden Ring combat.
2. **Modular Hot-Pluggable Gameplay Seams**: Movement, combat (including the `Funny-Bones/ELDEN-RING-Combat-Rewrite`
   Souls combat rewrite), procedural terrain generation (with dynamic spawns of mobs, decorations,
   and items), and story quests must be implemented as hot-pluggable/swappable modules
   (`PoseModuleV1`, `MovementModuleV1`, `CombatModuleV1`, `SpaceModuleV1`, `StoryModuleV1`) so
   subsystems can be swapped or unloaded at runtime without breaking the base project.
3. **Single-Owner Workflow**: Retire the split Astra-vs-OC crate lockouts in favor of a unified
   single-owner workflow where any agent can touch any crate per ticket.

2026-11-04 owner-confirmed decision:
1. **3.3.5a + New Features First (No Mandatory 1.12 Preservation)**: RustWrath's target is a
   WoW 3.3.5a (build 12340) client reimplemented in Rust with new features. Agents do not need
   to cling to 1.12 donor behavior or maintain strict 1.12 version-boundary gates; retain 1.12
   donor code only where it is genuinely useful and fitting.

2026-11-13 owner-confirmed decisions (Souls combat direction session):
1. **Global toggle**: Souls combat applies as a global mode switch — when enabled it converts
   combat across the world; stock combat returns when it is off. This amends the RFC's
   player-facing per-encounter admission: the server still acknowledges the mode before any
   rule applies, but the choice is world-wide, not per-encounter. See
   `docs/architecture/souls-combat-action-profiles.md`.
2. **New stamina bar**: a separate Souls-style stamina resource powers dodge, guard and melee
   swings; spells keep their normal power type and costs.
3. **Auto-attack disabled in Souls mode**: every swing is a deliberate input; the server gates
   auto-attack while the mode is active.
4. **Native telegraphs first**: enemies read through their own attack clips; added visual
   tells (VFX or authored telegraph animations) only where a clip proves unreadable.
5. **First playable milestone**: the 1v1 melee loop — dodge versus one telegraphed enemy, then
   a light-attack punish — before player moveset breadth or the spell hybrid.
6. **Keyboard and mouse first**: rebindable experimental binds (light, heavy, dodge, guard,
   lock-on); gamepad support later.

2026-11-14 owner-confirmed decisions (Souls combat **client-authority** redesign):
Recorded in full, with source anchors and the open build-order item, in
[the direction handoff](../../.scratch/project-b/handoffs/2026-11-14-souls-client-authority-direction.md)
and [the design record](../architecture/souls-combat-client-authority.md). Summary:
1. **Client decides, thin server module**: the client runs the full Elden Ring player moveset,
   decides its own hits (weapon collider), dodge/guard/parry outcomes and keeps stamina
   client-only; a new opcode pair reports swing start/hit and strike verdicts; the server
   applies stock damage so log, threat, loot and XP stay stock. The server is private/trusted.
2. **Player kit is Elden Ring data**: clips and timings extracted locally from the owner's
   install, retargeted onto the WoW rig (this supersedes the compile-from-stock-clips
   direction for the player kit). Generated data is never committed or shared.
3. **Enemy melee becomes a server-side cast-time strike** while the mode is on (windup 40% of
   attack time, 0.6–1.5 s clamp, facing lock, 120° cone at melee reach, nameplate timer);
   playerbots stay stock. One coordinated server rebuild/restart.
4. **Sequencing**: one owner-driven stock Northshire run first (login, world entry, movement,
   one fight, one spell cast), fixing nameplates; retirement of the superseded foundation and
   the build order after that run remain open (decision 19, recommendation: client slice first).
5. Cleave, blob, weight and damage tables as recorded in the direction handoff (§3 items 6–10).


2026-11-14 owner decision (**VoiceChat.xml stays skipped on Wrath**): the owner chose to keep
`WRATH_SKIPPED_FILES = ["VoiceChat.xml"]` (`04563c9e`) rather than load it with voice reported
disabled. Known consequence, accepted: the file defines `VoiceChatSpeakerTemplate` and
`VoiceChatButtonTemplate`, which four stock frames inherit (`ChannelFrame.xml:39`, `:152`,
`:1023`; `PlayerFrame.xml:262` `PlayerSpeakerFrame`). Those buttons build without their
`On`/`Flash` textures, so the undefined-template warnings and the `ChannelFrame.lua:716`
nil-texture errors in `ChannelFrame_Desaturate` are expected under the skip. Do not suppress
them or stub the textures; reopening the decision is the owner's call.

2026-12-05 owner decision (**Spellwright is scrapped**): "scrap old Spellwright, its crap in ui and
effects". The old composable-spell system (the `WM_Spellmaking`, `WM_SpellmakingAdvanced` and
`WM_SpellmakingV3` windows, the `WM_FORGE`/`WM_FORGE2`/`WM_FORGE3` addon channels and the
`wm_spellforge_*` tables) is no longer a target. Consequences:
1. Issue 29 (publish a Spellwright revision through WM) is dropped, and issue 30 (A/B selection
   and rollback) and issue 10 (the live-change proof) lose their candidate system. A live-change
   proof needs another subject before either is picked up again.
2. The client keeps no Spellwright-specific code; the `WM_FORGE3` whisper splitting was removed.
   Row 2's addon-compatibility list no longer includes the Spellwright flow.
3. The server module (`SpellmakingV3.cpp` in mod-multiclass) stays compiled into the running
   worldserver, since the server is never rebuilt; with no client window it is unused.
4. The owner also had the existing forged spells removed ("You can scrap existing spells as
   well"). On 2026-12-05 Jecia's six v3 spells (980002-980007), her leftover v2 spell (948002),
   their action-bar slot, bindings, modules and revisions were deleted from `acore_characters`,
   and the three spellmaking files were taken out of `WM_Multiclass.toc` (installed copy and the
   wm-project source). Backup: `D:/Projects/wow/backups/spellwright-scrap-2026-12-05/`.
