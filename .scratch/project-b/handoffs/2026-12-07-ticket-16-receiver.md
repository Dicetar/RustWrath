# Ticket 16 receiver handshake and store

Status: in progress
Owner: Pi / ClaudeJr
Branch: fix/ticket-16-receiver
Issue: 16
Next: Add focused loopback pytest coverage for authenticated acceptance, stale rejection, and disconnect invalidation.

## Scope

Ticket 16's receiver half in this repository. The current `integrations/wm-native` implementation is
source-integrated against the v2.1 bridge-health contract, but the audit records receiver acceptance,
stale rejection, and disconnect invalidation as unrun. This branch adds the narrow pytest coverage and
fixes only defects exposed by those cases. No WM-project process is started here.

## Checks

Not run yet. Rust is not compiled or run, and no client/server/database process is started.

## Remaining

The actual Rust producer-to-receiver runtime handshake and WM context consumption remain owner/live
acceptance work. Ticket 17's WM-project lifecycle half is recorded separately on its branch.
