# Owner decision brief

Status: ready to merge
Owner: OpenCode / DeepSeek
Branch: docs/owner-decisions-brief
Issue: none
Next: Owner answers each section in one read; each answer unblocks the noted branch or ticket without more source work.

Written 2026-12-09 against `origin/main` `6dc356a1a`. Every decision the owner still holds is
below, with the options, what each costs, one recommendation, and what changes once it is
decided. Nothing here is implemented; no code was written for any of it.

## 1. Ticket 14 - the expansion gate

**What it decides:** whether RustWrath keeps aiming at broad 12340 compatibility (the P7 matrix)
as the next objective, or explicitly narrows to the alpha route (an offline product option).

**Context:** ticket 14's gate criteria depend on ticket 09 (superseded) and ticket 10 (open, no
live-change proof yet). `docs/architecture/adr-0001-wrath-compatibility-boundary.md` is a
Proposed boundary ADR, not the gate's decision record.

**Options:**
- **A. Keep the gate open until 10 has evidence.** Cost: nothing now; the broad-compatibility
  decision waits on a live-change subject and proof (see section 8). Recommended if the owner
  still wants the wide client.
- **B. Record an offline-product memo now:** continue the viewer/offline product, defer the
  broad-compatibility gate. Cost: one note; commits to less than full compatibility.
- **C. Replace the gate's criteria** (they predate the Souls/client-authority decisions). Cost: a
  rewrite of the ticket and its ADR.

**Recommendation: A,** because 10 has a concrete proposed subject now (section 8) and the gate
can be evaluated once that proof exists. Choose B only if the alpha is the sole goal.
**Once decided:** ticket 14 is updated; the ADR-0001 decision is recorded.

## 2. ADR-0002 - live client modules (still "Proposed")

**What it decides:** whether native module replacement is an accepted architecture, and for which
module kinds.

**Context:** the pose/movement seam is implemented and tested; arbitrary dylib swap is not. The
ADR's section 5.3 lists four open policy questions: developer signing, canary window, latency
budget enforcement, crash-sentinel lifetime.

**Options:**
- **A. Accept ADR-0002 for the verified pose/movement seam only,** with its proposed safe
  defaults (unsigned local dev publications, one canary frame, record-only latency, crash digest
  quarantined until a new digest is published). Cost: none beyond the note.
- **B. Keep it Proposed** until a visible module run exists. Cost: native work stays gated.
- **C. Accept it broadly** (arbitrary presentation modules). Cost: high; no ABI/unload/rollback
  contract exists for that.

**Recommendation: A,** then answer the four section-5.3 questions with their proposed defaults.
**Once decided:** ticket 15 can close its C1/C2 umbrella (section 7).

## 3. `docs/architecture/proposal-12340-behavioral-port.md`

**What it decides:** whether the preserved 12340 decompilation is the default behavioral
blueprint for porting, one connected subsystem at a time.

**Options:**
- **A. Adopt it as guidance** (not an ADR): behaviorally match original contracts, keep the
  explicit extension seams. Cost: none; it mostly describes how the work is already done.
- **B. Keep donor-first** (benilla 1.12 code first, Wrath only where it differs). Cost: less
  fidelity where the donor is wrong; faster where it works.
- **C. Leave it unreviewed.** Cost: every port keeps re-arguing the same question.

**Recommendation: A,** with the existing rule that a donor implementation is reused only when its
behavior matches. **Once decided:** the doc's status changes from "Proposed for owner review".

## 4. The alpha's addon set

**What it decides:** which addons ship with the private alpha, and therefore which behavior checks
the owner run sheet must cover.

**Context:** the WM addons are WMBridge, WM_Multiclass and WMQuestieCompat. Bartender4 is
load-blocked in source by a missing `GetClickFrame` plus five more missing natives
(`docs/architecture/addon-api-gaps.md`); Bagnon and Questie-335 have no behavior-level check.
Opening without errors is not behavior.

**Options:**
- **A. Minimal: WMBridge + WM_Multiclass + WMQuestieCompat.** Cost: cheapest to accept; no
  Bartender4 bars.
- **B. A + Bartender4** (needs the six natives implemented first). Cost: a source slice plus
  owner behavior time.
- **C. A + Bagnon + Questie-335.** Cost: two more runtime-unverified addons.

**Recommendation: A for the alpha;** add Bartender4 only after its natives land. The owner can
still run Bagnon/Questie as non-gating comfort addons.
**Once decided:** the addon-mode setting in the candidate and the step-3 checks of the owner run
sheet are fixed.

## 5. G06 capacity contracts (G06-01 to G06-13)

**What it decides:** approve one capacity/overload contract per session-delivery channel before
any G06 ticket is implemented.

**The proposal is on main:** `.scratch/project-b/handoffs/2026-12-07-g06-capacity-contracts.md`
(bounds, what happens when full, who drops what, how it is observed).

**Options:**
- **A. Approve all rows as proposed.** Cost: none; implementation can be assigned one channel at
  a time.
- **B. Approve with revisions** (e.g. a different parked-command bound or reply cap). Cost: one
  pass over the note.
- **C. Defer.** Cost: thirteen tickets stay blocked.

**Recommendation: A,** then assign G06-02 (session events) first because its contract already
matches the live bounded-delivery design.
**Once decided:** the G06 tickets become assignable.

## 6. Ticket 13 - combat authority

**Brief:** `.scratch/project-b/handoffs/2026-12-07-ticket-13-rescope.md`.

**Options:**
- **A. Close 13 as superseded** by the Souls client-authority decision. Cost: loses the old
  server-dodge acceptance list, which no longer applies.
- **B. Rewrite 13 in place** around the settled seam. Cost: a careful acceptance rewrite;
  keeps traceability under a misleading old title.
- **C. Open a narrow replacement ticket** ("Souls verdict transport and stock damage fallback")
  and close 13. Cost: one new ticket.

**Recommendation: A plus C** if the owner wants the remaining transport/fallback work tracked;
otherwise A alone. **Once decided:** no code changes; the extension carrier work can be assigned.

## 7. Ticket 15 - client hot-patch

**Brief:** `.scratch/project-b/handoffs/2026-12-07-ticket-15-decision.md`.

**Options:**
- **A. Close 15 as C1/C2 complete,** keep C3 as an owner goal. Cost: none.
- **B. Keep 15 open for C3.** Cost: design gates (module kinds, ABI, activation, rollback) before
  any code.
- **C. Split C3** into a narrower native pose/movement acceptance ticket and close the umbrella.

**Recommendation: C** if native presentation work is still wanted, else A. **Once decided:**
ADR-0002's scope (section 2) settles the rest.

## 8. The subject for tickets 10 and 30

**Proposal:** `.scratch/project-b/handoffs/2026-12-07-live-change-item-subject.md` - replace a
`item_template` row on spare entry 861000 (A -> B -> A) and prove selection and rollback.

**Options:**
- **A. Approve the item subject** and schedule the owner-run A/B/rollback proof. Cost: one owner
  session plus the WM selector step in `D:/Projects/wow/server/wm-project`.
- **B. Pick a different subject** (another live-upsertable row). Cost: a new design note.
- **C. Leave 10/30 without a subject.** Cost: ticket 14's gate stays unevidenced.

**Recommendation: A.** It uses the existing H01 live upsert, is harmless (a spare entry), and
its read-through limit is written down.
**Once decided:** tickets 10 and 30 get their proof packet, and ticket 14 can be evaluated.

## What this brief does not cover

Owner-run visible checks (the owner run sheet covers them), Souls ranged and alchemy requests,
and anything in the excluded files of the other session. The 2026-12-09 addition of ranged and
alchemy steps to the owner run sheet is a separate docs branch.
