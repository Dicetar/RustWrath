# Addon security and auto-hide source continuation

Status: ready for integrator; PARTIAL source coverage, owner acceptance open
Owner: Sol
Branch: fix/12-secure-lockdown-autohide
Worktree: C:\Users\Qraag\.codex\worktrees\12-secure-lockdown-autohide\client
Base: freshly fetched origin/main 850d68d0f
Issue: 12; ledger F16 remains PARTIAL

Taint/security: the existing stack scanner retains running addon/macro provenance.
securecall and the existing securecallfunction compatibility alias now isolate callee
errors, report them through the host error recorder and return zero results on failure.
They preserve successful tuples including nil positions. They do not wash an insecure
caller's context or grant protected actions. A tagged callee retains its own context.
Full data-value taint and the existing forceinsecure no-op remain explicit source gaps.

Combat: a shared guard consults the real player in_combat state and existing explicit/
inherited frame protection. Insecure writes are refused before mutation and raise the
existing blocked-action events with their reentrancy latch. Covered paths: Show/Hide/
SetShown, SetAttribute, SetParent (including a protected new parent), SetPoint,
ClearAllPoints, SetAllPoints, SetWidth/Height/Size, secure handler Execute/Wrap/Unwrap/
SetFrameRef, state-driver register/unregister, unit-watch register/unregister and auto-hide
registration changes. Guarding registrations prevents a refused request becoming a later
clean host-tick mutation. Client-origin tick/state/secure-handler work remains possible;
plain frames and out-of-combat addon changes retain their behavior. The donor target is
unchanged. This is bounded protection, not a sandbox or full taint implementation.

Auto-hide: global RegisterAutoHide/UnregisterAutoHide/AddToAutoHide and restricted-handle
forwarders now work. An independent Lua fallback tracks snapshot rectangles in screen
coordinates, cursor entry, exit deadline, re-entry and one-shot Hide/statehidden. Added
rectangles require a fresh registration; scale is applied. Hidden owners cancel; an owner
that moved when the cursor leaves cancels. Unregister cancels, negative delays clamp to
zero. The existing host tick pumps the fallback even without state drivers. No stock
FrameXML was copied into the repo.

Contract evidence: the pinned local 12340 source and existing taint/protected-action
documentation establish stack tags, player combat and frame protection. The decompilation
does not reconstruct the Lua hover driver. Alternate behavior sources:
[3.3.5 SecureHoverDriver.lua](https://github.com/wowgaming/3.3.5-interface-files/blob/main/SecureHoverDriver.lua)
and [RestrictedFrames.lua](https://github.com/wowgaming/3.3.5-interface-files/blob/main/RestrictedFrames.lua),
registration/update and handle-forwarding contracts, plus
[securecall contract](https://warcraft.wiki.gg/wiki/API_securecallfunction) for error/taint
isolation. securecallfunction remains the host's pre-existing compatibility extension;
it is not claimed to be a 12340 native. No reference implementation or game content copied.

Verification: seven focused lupa.lua51 cases passed (four existing unit-watch plus three
new auto-hide); the three auto-hide cases passed again after final fixture/handle edits.
They execute the actual embedded frame-handle/watch/hover Lua with frame, cursor, clock
and mutation-permission fixtures. Three new Rust cases cover taint/securecall error and
tuple behavior, combat/child/registration refusal including a securecall bypass attempt,
and host-tick auto-hide integration. Rust compilation/tests are NOT RUN (no Cargo/rustc).
Standalone rustfmt --check and git diff --check pass. API reread covers Model::is_wrath,
UnitState.in_combat, frame_handle_of -> Result<FrameHandle>, is_protected_state's parent
visibility, blocked-event helper/reentrancy, Function::call<MultiValue>, Model's crate-visible
record_lua_error, UiScript::lua/errors/model_ref/set_unit/tick/run/eval, script()'s Bar/Plain,
GetFrameHandleFrame's Lua unwrapping before the Rust callback, IsProtected's two booleans,
GetRect/GetEffectiveScale and GetCursorPosition/GetTime. All new imports/types are local.

Remaining SOURCE work: value/global/table/closure/SetScript-slot taint propagation;
per-invocation forceinsecure, issecurevariable, complete call provenance and wrap eligibility;
protected dependencies through anchors/descendants, every remaining frame/binding/input
mutator, temporary AllowAttributeChanges and fixed-strata/level semantics. Stock restricted
FrameXML/reload, callback provenance and full Questie-335 coverage remain unproven.
The host allowlist is not a security boundary and the guards do not close these gaps.

Owner checks: load real Bartender/WM secure buttons, change layouts/bindings/attributes out
of combat, enter combat and verify refused edits plus useful blocked-action reporting;
verify legitimate protected button/state-driver actions still work. Exercise an actual
auto-hide panel and extra rect through pointer entry/exit/re-entry, move, hide, reload and
combat transitions. All prior per-addon receiver/persistence checks remain open.

Changed code: script/object.rs, object/{attributes,frame_state,layout_methods}.rs,
script/{protected,secure,wrath_security}.rs and scripts/test-addon-host.py. Only F16's
source checkpoint is changed in ticket 18. No other held tickets/files, builds, launches,
process inspection, deploy or CI watch/rerun commands. Merge main and check formatting
before the single push; integrator reads CI and owns main.
