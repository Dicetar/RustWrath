# Alchemy wave 9 client pieces

Status: CI pending
Owner: Codex / GPT-6.1 Terra
Branch: feat/alch-wave9-client
Issue: none
Next: push the corrected branch and inspect its CI result before landing.

Implemented the scoped registry and tint/black world overlay. The protocol is documented in
`docs/architecture/alchemy-essence-mixing.md` under Wave 9 client protocol. Registered effects
are gated on local auras, and are cleared on logout, disconnect or map change. The lowest spell
ID wins when multiple registrations are active. Parsing tests are included. This introduces a
resource and system, so the client needs a restart. Runtime behavior remains unverified.

Main CI 47348433244 passed at 489e28a48. Branch CI 47359032891 failed on the
`SessionEvent::Disconnected` pattern, corrected locally to include `{ .. }`. The module ordering
format fix is included. Cargo and client runs were not run locally. The next branch CI result is
pending. Runtime CFX tint and black remain unverified. A client restart is required for the new
resource and system.
