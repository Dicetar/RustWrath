# 13 — B-010: server-authoritative dodge (experimental combat v1)

**Status (2026-12-04 audit):** Open — only the offline combat-core model and integration notes exist (`docs/opencode/combat-core-integration.md`); no server-authoritative dodge path, allowlist, stamina state machine or hit-outcome call graph is implemented in this repository.

**What to build:** hit-outcome propagation call graph (melee/spell/periodic/split/shield/environmental paths with irreversible outputs marked); dodge implemented by forcing/reusing the stock dodge outcome under custom eligibility at hit-outcome construction (prior art: stock dodge propagation; sparring HITINFO_FAKE_DAMAGE), carried consistently into the attack packet, procs (ProcSkillsAndAuras/Reactives/TriggerAurasProcOnEvent) and combat log; allowlist of dodgeable sources; timing v1 = server monotonic [start,end) eligibility at authoritative resolution, no rewind; duplicate/sequence rejection; stamina state machine Ready→Windup→Active→Recovery + Dodge/Interrupted. One enemy, one telegraph, one dodge, stamina, death/reset.

**Blocked by:** 09.

**Status (2026-12-07 re-scope):** For owner decision — the original server-authoritative dodge/stamina acceptance is superseded by `docs/architecture/souls-combat-client-authority.md`. Recommendation: close this ticket as superseded and open a narrow “Souls verdict transport and stock damage fallback” ticket if implementation tracking is needed. See `.scratch/project-b/handoffs/2026-12-07-ticket-13-rescope.md`; no code until the owner decides.

**Status:** ready-for-agent

- [ ] Call-graph deliverable with decision point chosen per path
- [ ] Before/during/after-window, insufficient stamina, duplicate/delayed/out-of-order, interruption/death, reconnect all agree client/server
