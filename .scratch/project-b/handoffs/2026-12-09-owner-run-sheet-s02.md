# Owner run sheet: the S02 batch section

Status: written, not run. `.scratch/project-b/owner-run-sheet-2026-12.md` now has section 10,
"S02 server batch (S02-02..07)", with the one deploy order (characters-DB backup, S01-05 table,
S02-02 table, S02-03 ALTER, then the new exe and restart, then the ALE scripts and the client
build) and one small in-game check per S02 item, each with pass/fail.

Also refreshed the sheet's Date/Source line to `origin/main` `4e4809b34` (fetched 2026-12-09).

No check was run: this is documentation. What needs the build is the check list itself - every
S02-02..07 line waits on the S01/S02 server batch (and the client rebuild). The deploy prelude
is repeated in `server-rebuild-batch.md`'s next-build section.
