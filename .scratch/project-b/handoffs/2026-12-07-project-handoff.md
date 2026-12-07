# RustWrath: whole-project handoff

Status: parked
Owner: next session (written by Claude Code / Fable 5.2)
Branch: none (a note; nothing in flight on `origin`)
Issue: none
Next: Read "What an agent can do now", agree a task with the owner, claim it with a task note.

Written 2026-12-07 for a session that takes over the project at large. `main` is at
`7171327d5`; `scripts/agent-tasks.sh` reports no unmerged branches and GitHub has no open
issues. Two areas are **not** handed over and stay with the session that wrote this:

- **Souls ranged combat** (bow, crossbow, gun, thrown, wand, stuck arrows, the shot script):
  `crates/benilla-souls/src/ranged.rs`, `crates/benilla-app/src/souls/bolts.rs`, the shot
  parts of `integrations/ale/rustwrath_souls.lua`. Note:
  [2026-12-07-souls-ranged-combat.md](2026-12-07-souls-ranged-combat.md).
- **Alchemy** (essence mixing, the 677 effects, their looks, the window):
  `integrations/ale/rustwrath_alchemy*.lua`, `rustwrath_sfx.lua`, `Alchemy.xml`. Ticket 33
  (a new alchemy window design, owner priority "later") goes with it.

Stay out of those files, or sequence a shared edit with the owner first.

Every status below is quoted from a dated record in the repository. Dated baselines need
revalidating before they are acted on; the record's path is given so that can be done.

## What the project is

A Rust/Bevy client for WoW 3.3.5a (build 12340) against the owner's AzerothCore server
("BridgeLab"), forked from benilla, with new features on top. First delivery: a private
Windows alpha, login to world entry and then one character's Northshire route (combat, quest,
loot, turn-in, reconnect). Souls-style combat, building and generated spaces follow as
modules (`CONTEXT.md`, `docs/baseline/owner-decisions.md`).

## Where it stands

- **The alpha is not release-ready.** `.scratch/project-b/release-campaign.md` (2026-11-29):
  "Not release-ready. Not feature-complete", about 60 % toward the private alpha by its own
  estimate, and no package has been assembled or launched. Every remaining release gate needs
  the owner: a build choice, a package, a second Windows machine, credentials and the visible
  route.
- **The ticket queue 01 to 32** was audited on 2026-12-04 and updated 2026-12-05
  (`.scratch/project-b/issues/AUDIT-2026-12-04.md`): 5 done (01, 02, 03, 06, 07), 3
  superseded (08, 09, 11), 18 partly done, the rest open or dropped. No ticket is done on
  visible gameplay. The partly-done rows have their source half on `main` and wait on an
  owner run.
- **The stock-replacement ledger** (ticket 18) stood at WORKING 0, PARTIAL 25, BROKEN 3,
  UNKNOWN 4 of 32 rows on 2026-11-05. Finishing tickets 16 to 32 does not make the client a
  stock replacement; the ledger decides that.
- **Souls melee combat** is built: every row of
  `docs/architecture/souls-er-combat-roadmap.md` reads done, most of them "not yet checked in
  game". Its "Still open" list is retarget checks in game and tuning of imported jumps,
  left-hand attacks and one-handed parries.
- **Live server content** works without a restart: the `rw_native` loader and its ALE bridge
  are live on BridgeLab (H01, version 5; `handoffs/2026-12-03-h01-finish.md`).

## What is planned and not done

### The alpha route (owner-run)

Gates from `release-campaign.md`: assemble one candidate; the packaged launcher's startup
health check; first launch on a second machine; login, realm, roster, world entry on that
package; the full Northshire route; reconnect with quest, reward and inventory kept; the addon
set for the alpha. Its agent queue has two items, both waiting on the owner's package run: fix
the first broken transition that run shows, and exercise the named alpha addons.

### Tickets with an owner half left

From the audit's 2026-12-05 table (`issues/<NN>-*.md` has each acceptance list):

| Ticket | What is left |
|---|---|
| 05 route assets | Empirical MPQ load-order check |
| 12 addons | Bartender4 visibility, stance and drag; the other addon behaviours |
| 19 route terrain | Visible base-profile render |
| 20 WotLK actor | Visual run; the variant ledger (agent-doable) |
| 21 water and collision | Visible water extent and height, no fall-through |
| 22 live entities | Visible connected lifecycle |
| 23 movement and correction | Walk, stop, turn, jump run |
| 24 route travel and reconnect | Ten-minute route, map transition, reconnect |
| 25 ordinary combat | One pinned fight and one spell, with refusal text |
| 26 quest, loot, reward | Live slot add, loot to bag, reward, reconnect persistence |
| 27 death and recovery | Death, release, resurrect; reconnect while dead |
| 28 WM typed action | One action and one refusal live |
| 31 client reload | Live asset and Lua reload proof |
| 32 WM content publication | The WM sender half (wm-project), then a live proof |
| 16, 17 native state to WM | Receiver acceptance, then WM reading it with a fallback |

### Tickets that need a decision

- **10 and 30** (live-change proof; A/B selection and rollback) lost their subject when the
  owner scrapped Spellwright on 2026-12-05. They need a new live-changeable subject first.
- **13** (custom combat authority) is open. Souls combat went another way since: the client
  decides and a thin server script applies stock damage
  (`docs/architecture/souls-combat-client-authority.md`). The ticket's text predates that.
- **14** (the expansion gate) depends on 09 and 10 and has no usable evidence.
- **29** is dropped.

### Proposed and unassigned

- **G06-01 to G06-13**: thirteen tickets on session command delivery (parked commands, session
  events, login and WM requests, the donor writer swap), each "proposed, unassigned" and
  blocked on approval of its channel's capacity contract.
- **H01-08**: WM publishes items and spells through the live upsert. Source is done on the
  wm-project branch `feat/h01-08-wm-live-publisher`; it lands in that repository, not here.
- **ADR-0002** (live client modules) is still "Proposed". The owner's 2026-11-01 decision
  asks for swappable modules (`PoseModuleV1`, `MovementModuleV1`, `CombatModuleV1`,
  `SpaceModuleV1`, `StoryModuleV1`) after the alpha route.
- **`docs/architecture/crate-splitting-hotpatch-plan.md`** (2026-11-26): peel high-churn
  subsystems out of `benilla-app` to speed live patches. `benilla-souls` is the one done.
- **`docs/architecture/proposal-12340-behavioral-port.md`**: proposed for owner review.
- **Generated spaces**: `benilla-procgen` is an offline library with a CLI (`docs/procgen/`).
  Nothing in the client or on the server consumes it yet.
- **The agent board**: an unbuilt design at `D:/Projects/wow/docs/2026-11-21-agent-board-design.md`,
  awaiting the owner.

### Server

Hotpatch only since 2026-11-20: ALE Lua, a config reload, or a world-DB row. A fix that needs
C++ is written into `.scratch/project-b/server-rebuild-batch.md` as "not live" and is not
scheduled. Known items waiting there or elsewhere:

- `rw_native` does not compute a live-loaded spell's crit-capable mark
  (`integrations/native/rw_native/CONTRACT.md`, "Not computed").
- Training dummies refuse the Souls strike spell (raw damage, no procs).
- mod-ale's `DealDamage` with a spell id deals 0.
- The older "Rebuild" server tree keeps about eight modules BridgeLab lacks; the owner wants
  them later.

### Other threads

- **Enchants**: the T6 and T7 random enchants are live except family 20, Last Horizon,
  parked (`docs/architecture/rustwrath-enchant-catalog.md`). Enchant procs have no looks.
- **The WM brain** (`D:/Projects/wow/server/wm-project`, its own repository): the owner's
  2026-11-27 direction is a rebuild as an author and narrator that tells a story through
  quests and world changes, borrowing ideas from Voxta for Cyberpunk; no voice for now.
- **The female body reshape** is parked, unpushed, on local branch `feat/female-curves`.
  Shapes generated from math were rejected three times on 2026-12-06; the next attempt
  should take the shape from a modelled body as morph deltas and be previewed against the
  owner's references before any client code.
- **A latent aura bug**: the Wrath aura translation writes `flags & 0x7` where `unit_aura()`
  tests `& 0x0E`. Two aura fixes landed on 2026-12-06 (`fcacd9f81`, `81c2f93c0`); check
  whether they closed it before touching it.
- **CI** is one short Windows job on push since 2026-12-06: format, `cargo check`, library
  tests. Clippy, the full tests, doc links and the live-code check run only on manual
  dispatch. Clippy also carries old lint debt (`docs/agents/sync.md`, "Reading CI").

## What an agent can do now

Without the owner at the keyboard, in rough order of value:

1. **Ticket 18's unowned ledger rows.** Source and document work; it is the measure of
   "stock replacement" and stands at 0 WORKING.
2. **Ticket 20's variant ledger** (`docs/architecture/m2-variant-ledger.md` exists; check what
   is missing against the ticket).
3. **The retired-reference clean-up** from the audit's cross-cutting findings: tickets 16, 18,
   19, 21, 30, 31 and 32 cite documents deleted by `da654b846`, and tickets 20, 22 and 23 cite
   commits or paths that are not on `main`.
4. **Ticket 04's pass-2 codec probe.** It needs a compile, so it goes through whoever holds
   the Cargo slot (the owner builds; an agent does not run Cargo unasked).
5. **A new subject for tickets 10 and 30.** The H01 live templates (an item or an enchant row
   changed and rolled back on the running server) are a candidate; proposing one is a design
   note for the owner, not code.
6. **A full CI dispatch.** Several days of code have not been through clippy or the full
   tests. Running it is one dispatch; fixing what it finds is a task of its own. Ask first:
   the owner counts CI runs.

Everything else in the queue waits on an owner run, an owner decision or the wm-project
repository.

## What waits on the owner

- The alpha package run, and every "visible" half in the table above.
- In-game checks of work already landed. The task notes under `handoffs/` end with them; the
  2026-12-02 Wrath slices (barber shop, guild bank logs, LFG teleport, saved instances,
  Wintergrasp queue) and the 2026-12-06 Souls world fixes each list theirs.
- Decisions: ticket 14's gate, a subject for 10 and 30, ADR-0002, the 12340 port proposal,
  the G06 capacity contracts, the alpha's addon set.

## How work is done here

Read `AGENTS.md`, `docs/agents/workflow.md` and `docs/agents/sync.md` first; they are the
rules. The ones that bite:

- One task, one owner, one worktree under `D:/Projects/wow/worktrees/`. `D:/Projects/wow/client`
  is the integration checkout the running client is patched from: no edits, builds or branch
  switches there, only a fast-forward after a push.
- One CI run per task, at the end. Markdown, `.scratch/`, `integrations/ale/`,
  `integrations/native/`, `integrations/sql/` and `tools/live-code/` pushes run none.
- The owner builds and launches. No Cargo and no client start unless asked in that session.
  There is no compiler in an agent's loop, so read changed code twice.
- The server is never rebuilt or restarted by an agent. Script changes are copied to its
  `lua_scripts` folder after checking the live file equals `HEAD`.
- Client changes are written to hot-patch (`crates/benilla-app/src/live.rs`, ADR-0002 "Live
  code"): no new fields on types held in memory, no new plugin registrations.
- `origin` is public. No game data, extracted interface files, credentials or generated kits
  in a commit.
- The task note on the branch is the status. Write it first, keep its header current.
