# 12 — B-009: installed addon compatibility

**Status (2026-12-04 audit):** Partly done — the installed-build/API surface is inventoried and focused host tests exist for WMBridge, WM_Multiclass, WMQuestieCompat, Bagnon and Bartender4 (issue 18 Wave 1/2 addendum; `docs/architecture/multiclass-host-2026-11-05.md`), but no target addon has a behavior-level live check, and Bagnon/Bartender remain PARTIAL. The API-gap list is maintained inside issue 18.

**What to build:** port selected WotLK FrameXML/Lua behavior so the installed WM addons load and behave (WMBridge, WM_Multiclass, WMQuestieCompat, Spellwright flow first; owner-picked Bagnon/Bartender4/Questie-335 exact builds second). Audits: API returns, event argument order, load-on-demand, SavedVariables, templates, secure/action semantics, reload lifecycle. Opening without errors is not behavior.

**Blocked by:** 09.

**Status:** ready-for-agent

- [ ] Each target addon: loads + one behavior-level check evidenced
- [ ] API-surface gap list vs 3.3.5 maintained (benilla-lua is an in-house interpreter; extending it is our work)
