# 12 — B-009: installed addon compatibility

**Security/auto-hide continuation (2026-12-10):** `fix/12-secure-lockdown-autohide`
adds secure-call error isolation without washing caller/callee taint, blocks insecure
combat writes on covered protected-frame and driver-registration paths, and implements
the bare-host auto-hide globals/handle methods with cursor/clock-driven updates. Seven
focused lupa checks pass; three new Rust cases are unrun. See the security/auto-hide
handoff for exact paths and API review. Value/closure/slot taint, forceinsecure, complete
protected dependencies/mutators and stock FrameXML/reload remain SOURCE gaps, alongside
all owner addon/combat/hover/receiver checks. This is not full taint or security acceptance.

**Unit-watch CI correction (2026-12-10):** The owner reported run 48500413257 failing
restricted-handle registration. `fix/12-unit-watch-host` now unwraps with the existing
Lua GetFrameHandleFrame helper before Rust converts the userdata argument, then uses
the shared raw-frame validator. Register/query/unregister share the fix; {} and nil
retain their rejection/false-query behavior. Four focused lupa checks with the actual
embedded handle bootstrap pass; rustfmt passes. The expanded Rust case is unrun locally.
See the unit-watch handoff's CI-correction section; no CI monitoring was performed.

**Local continuation (2026-12-10):** `fix/12-unit-watch-host` replaces the no-op
unit-watch fallback with immediate registration updates, visibility/state mode, registration
queries, unregister, 0.2-second polling and stock refresh-event invalidation. The actual
embedded Lua passes four new lupa Lua 5.1 cases; all 15 harness cases pass with the installed
addon root (zero skips). One native-host Rust case is added but unrun. See
`.scratch/project-b/handoffs/2026-12-10-12-unit-watch-host.md`. Local commits only;
the integrator publishes. Full taint, auto-hide, stock FrameXML/reload integration and
second-wave Questie coverage remain source work; all owner behavior checks remain open.

**Status (2026-12-10 alpha source slice):** Source repair and 11 lupa Lua 5.1 checks
complete on `fix/12-addon-alpha`; owner acceptance remains open. The December 4 missing
native/dispatch items below have landed. This branch preserves header-owned restricted
globals (Bartender assist state) and adds a reproducible read-only addon harness.
See the current checkpoint and per-addon in-game checklist in
`docs/architecture/addon-api-gaps.md`, and
`.scratch/project-b/handoffs/2026-12-10-12-addon-alpha.md` for limits and CI state.
Spellwright is retired (owner decision, 2026-12-05). Full taint/auto-hide,
stock restricted-FrameXML integration and full Questie-335 coverage remain source work;
these are not reclassified as owner-only checks. The older findings below are historical.

**Status (2026-12-04 audit):** Partly done — the installed-build/API surface is inventoried and focused host tests exist for WMBridge, WM_Multiclass, WMQuestieCompat, Bagnon and Bartender4 (issue 18 Wave 1/2 addendum; `docs/architecture/multiclass-host-2026-11-05.md`), but no target addon has a behavior-level live check, and Bagnon/Bartender remain PARTIAL. The API-gap list is maintained inside issue 18.

**What to build:** port selected WotLK FrameXML/Lua behavior so the installed WM addons load and behave (WMBridge, WM_Multiclass, WMQuestieCompat, Spellwright flow first; owner-picked Bagnon/Bartender4/Questie-335 exact builds second). Audits: API returns, event argument order, load-on-demand, SavedVariables, templates, secure/action semantics, reload lifecycle. Opening without errors is not behavior.

**Blocked by:** 09.

**Status:** ready-for-agent

- [ ] Each target addon: loads + one behavior-level check evidenced
- [ ] API-surface gap list vs 3.3.5 maintained (benilla-lua is an in-house interpreter; extending it is our work)

## Addon API gap list (2026-12-04 source slice)

The current source audit is [docs/architecture/addon-api-gaps.md](../../../docs/architecture/addon-api-gaps.md).
It covers WMBridge, WM_Multiclass (including its loaded Spellmaking/BonusXp/Hunt files),
WMQuestieCompat, Bagnon and Bartender4, and names the second-wave Questie-335 status.

What it settles from source:

- WMBridge: `JoinTemporaryChannel` claims a slot but submits no join, so a cold-start
  `GetChannelName` stays 0 and the addon falls back to self-whisper. The CHANNEL
  `SendAddonMessage` refusal is the 3.3.5 contract, not a host gap.
- Bartender4: `GetClickFrame` is missing and is a load-blocker at the first
  `Button:Create`. `SetBindingClick`, `SetOverrideBindingClick`,
  `ClearOverrideBindings`, `IsHelpfulSpell` and `IsHarmfulSpell` are also absent;
  `WrapScript` bodies and `_onstate-*` handlers are stored but not run.
- WM_Multiclass, WMQuestieCompat and Bagnon: no missing 3.3.5 native found in the
  audited paths. Their FrameXML dependencies and secure-action click behavior remain
  runtime-unverified.

Source only: no addon, Cargo build, client, server or database run was made by this
slice.
