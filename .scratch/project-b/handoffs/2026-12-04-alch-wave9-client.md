# Alchemy wave 9 client pieces

Status: blocked
Owner: Codex / GPT-6.1 Terra
Branch: feat/alch-wave9-client
Issue: none
Next: resolve the existing origin/main compile failure and publish the local formatting fix when another push is authorized.

Implemented the scoped registry and tint/black world overlay. The protocol is documented in
`docs/architecture/alchemy-essence-mixing.md` under Wave 9 client protocol. Registered effects
are gated on local auras, and are cleared on logout, disconnect or map change. The lowest spell
ID wins when multiple registrations are active. Parsing tests are included. This introduces a
resource and system, so the client needs a restart. Runtime behavior remains unverified.

CI 47333916931 failed. Its fmt step identified the module declaration ordering, corrected in a
local follow-up commit. Both Windows check and live-code-check stopped at the merged main's
`wrath.rs:14799`, passing `&u64` to `retire_wrath_generation`, which expects `u64`. Tests did not
run. Cargo and client runs were not run locally. The owner requested one push and one CI run, so
the formatting correction remains local. The remaining wave 9 pieces are outside this task's scope.
