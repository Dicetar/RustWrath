# ERR_ARENA_TEAM_* error-text catalog entries (ticket 18, D15 area)

Status: deferred, no branch
Owner: OpenCode / DeepSeek (queue 7)
Issue: 18
Next: fold into the arena-team notice slice.

## Why no branch

The queue item was conditional: do it only if it does not need
`crates/benilla-ui/src/script/wrath_arena_team.rs`. At `origin/main` `f8d088bfd` the arena-team
command-result/event rendering has no text consumer yet, and the notice path that would render
`ERR_ARENA_TEAM_*` is exactly the state and natives in that file (landed from queue 6's
`fix/18-arena-team-inbound-notices`). Adding catalog rows without that consumer would be dead
text, and editing the file is out of bounds. The 1.12 `messages::CATALOG` is also a generated
465-row table of the 1.12 reference, not a Wrath string list, so the entries belong with the
Wrath arena-team renderer when it grows one.
