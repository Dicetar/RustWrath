# Alchemy wave 9 client pieces

Status: in progress
Owner: Codex / GPT-6.1 Terra
Branch: feat/alch-wave9-client
Issue: none
Next: merge origin/main, push once and read CI.

Implemented the scoped registry and tint/black world overlay. The protocol is documented in
`docs/architecture/alchemy-essence-mixing.md` under Wave 9 client protocol. Registered effects
are gated on local auras, and are cleared on logout, disconnect or map change. The lowest spell
ID wins when multiple registrations are active. Parsing tests are included. This introduces a
resource and system, so the client needs a restart. Runtime behavior remains unverified.

CI: pending final push. Cargo and client runs were not run. The remaining wave 9 pieces are
outside this task's scope.
