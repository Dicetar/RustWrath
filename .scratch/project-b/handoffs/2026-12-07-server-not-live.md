# Server not-live route audit

Status: in progress
Owner: Pi / ClaudeJr
Branch: audit/server-not-live
Issue: server-rebuild-batch
Next: Inspect every item in the server rebuild batch and handoff, classify an ALE/config/DB route where one exists, and record owner deployment work without deploying it.

## Scope

Read-only source audit plus documentation of routes. Excluded Souls ranged files and all alchemy
files remain untouched. No server checkout is modified, no native server module is built, no Lua is
deployed, and no database/client/live process is started.
