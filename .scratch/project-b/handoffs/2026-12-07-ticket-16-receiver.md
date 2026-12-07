# Ticket 16 receiver handshake and store

Status: ready to merge
Owner: Pi / ClaudeJr
Branch: fix/ticket-16-receiver
Issue: 16
Next: Integrator merges the receiver tests; owner runs them in an environment with pytest and performs the real producer-to-receiver lab proof.

## Scope

Ticket 16's receiver half in this repository. The current `integrations/wm-native` implementation is
source-integrated against the v2.1 bridge-health contract, but the audit records receiver acceptance,
stale rejection, and disconnect invalidation as unrun. This branch adds the narrow pytest coverage and
fixes only defects exposed by those cases. No WM-project process is started here.

## Changes

Added `integrations/wm-native/tests/test_receiver.py` with four focused cases: authenticated
health/observation acceptance and matching ACK metadata; wire stale-sequence rejection; immediate
snapshot invalidation after disconnect; and rejection of an unchanged state revision with a new
source timestamp. The acceptance case preserves `target.state == "unknown"` and incomplete
visibility metadata (`total_guid_count` and bounded GUIDs).

## Checks

Attempted the required command:

`python -I -m pytest integrations/wm-native/tests/test_receiver.py`

It was blocked because pytest is not installed in any available Python interpreter. No package was
installed. `git diff --check` passed. Rust is not compiled or run, and no client/server/database
process is started.

## Remaining

The actual Rust producer-to-receiver runtime handshake, receiver absence/recovery, retry behavior,
and WM context consumption remain owner/live acceptance work. Ticket 17's WM-project lifecycle half
is recorded separately on its branch. The test file is ready to run once pytest is available.
