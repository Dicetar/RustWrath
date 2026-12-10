# Unit-watch host continuation

Status: ready for integrator; owner authorized the single final push
Owner: Sol
Branch: fix/12-unit-watch-host
Worktree: D:\Projects\wow\worktrees\12-unit-watch-host
Issue: 12; ledger F16 remains PARTIAL
Base: freshly fetched origin/main c06266e09
Pre-handoff origin/main merge: fast-forward to b9db61fbf, before the final local commit.
Pre-push refresh: merged origin/main 30443b03f on the owner's new publication brief.
No unit-watch source changed during this refresh; secure.rs passes standalone rustfmt
again. The earlier 15-case lupa result remains the Lua evidence; Rust tests are unrun.

`secure.rs` replaces no-op unit watches with a Lua fallback installed after frame/clock
methods exist. Watches immediately set visibility or `state-unitexists`, poll every
0.2 seconds, refresh on the stock event list and cache unit lookups per scan. Registered
visibility watches return true; unregister retains their last output. A live stock
SecureButton_GetUnit takes precedence; without it, only the direct unit attribute is
resolved. Lua unwraps restricted handles with the existing GetFrameHandleFrame helper;
Rust validates the resulting frame wrappers. The host
tick invokes watches before its empty-state-driver return and records callback errors.
The hidden refresh-event frame is created lazily on the first registration.

Reference: preserved 12340 checkout e67b6ffef23655dc7da061cb2d36b7963f6ef71a has no
reconstructed Lua unit-watch implementation. Alternate behavior evidence:
[3.3.5 SecureStateDriver.lua](https://github.com/wowgaming/3.3.5-interface-files/blob/main/SecureStateDriver.lua),
registration/query/update, throttle and refresh events. No source was copied from the
reference or installed game content.

Changed files: crates/benilla-ui/src/script/secure.rs; scripts/test-addon-host.py;
docs/architecture/addon-api-gaps.md; issues 12 and 18; this note. Only F16's source
checkpoint is changed in ticket 18. Fishing/cooking/Forge.xml, ticket 27 and D05/D08/D09
are untouched.

Verification: 15 lupa.lua51 cases passed, zero skips, with the installed addon root
read in place. Four new cases execute the actual embedded Lua; the other eleven retain
the prior host/addon coverage. The fixture supplies frames/unit existence/clock, so
this is not native VM or game acceptance. One Rust host case adds tick-without-drivers,
refresh-event and restricted-handle coverage, unrun. Standalone rustfmt --check and
git diff --check pass. New Rust calls were checked against actual definitions:
resolve_frame_table -> Result<Table>, frame_handle_of -> Result<FrameHandle>,
Lua load/eval and Function::call, named registry Function storage, Model's crate-visible
record_lua_error, UiScript::tick(f32) and fire_event(&str, Vec<ScriptValue>). No integer
narrowing or extra imports are required. No Cargo, CI, launch, deploy or process command.

Owner check: target/focus/pet visibility/state transitions, including unregister, then
stock FrameXML, inherited/modified unit attributes, reload and combat entry/exit.
Remaining source: taint/lockdown, auto-hide, stock restricted-FrameXML integration and
full Questie-335. Every existing per-addon receiver/persistence checklist stays open.

Owner now authorizes one final branch push; the integrator owns main and CI results. The parallel
quest branches have independent issue-18 source checkpoints: preserve all three when
combining their Markdown additions; do not replace the ledger wholesale.

## CI correction (2026-12-10)

Owner-reported run 48500413257 failed this branch's native unit-watch case at the first
RegisterUnitWatch(GetFrameHandle(Bar)). The shared Rust resolver cannot round-trip this
full-userdata key: benilla-mlua's Lua::wrap maps VM User to LightUserData, and unwrap maps
it back to VM Light. It therefore misses the Lua HANDLE_TO_FRAME table's User key.

The unit-watch check now calls the existing Lua GetFrameHandleFrame before entering
the Rust callback, retaining full-userdata identity for that established handle lookup.
It then uses the existing resolve_frame_table/frame_handle_of validation for the raw
wrapper. Register, query and unregister share this check; no new handle map or Rust
userdata conversion path was added. {} and nil remain invalid for register/unregister,
and the registration query returns false for them.

The existing Rust case now queries registrations through handles, unregisters both
handle-registered and wrapper-registered watches, and explicitly checks both invalid
inputs. It remains unrun locally. The lupa fixture now installs the actual embedded
FRAME_HANDLE_LUA together with UNIT_WATCH_LUA, so passing a proxy directly to its raw
frame validator fails instead of being hidden by a proxy mock. Four focused cases pass
with `python scripts/test-addon-host.py UnitWatchChecks`; standalone rustfmt --check
and git diff --check pass. API reread: GetFrameHandleFrame returns frame,true or nil;
the Lua `or` expression passes one raw-wrapper value to the unchanged Rust validator.
Current origin/main c53305fbd was merged before the corrective push. No Cargo/rustc,
CI lookup/watch/rerun/cancel, launch or process inspection; the integrator reads CI.
