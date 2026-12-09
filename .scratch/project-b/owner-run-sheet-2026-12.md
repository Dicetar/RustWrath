# Owner run sheet — private alpha route and outstanding visible checks

Date: 2026-12-07; refreshed 2026-12-09 (S02 batch section).
Source: `origin/main` at `4e4809b34` (fetched 2026-12-09).
Purpose: one human-driven session, ordered from launch through login, roster, Firna and Northshire. This is a checklist and evidence index, not proof that any step passed. Ticket acceptance remains open until results are recorded against the corresponding ticket/task note.

## Before launch: assemble and preserve a candidate

**Owner-only release gate (separate package and second machine).** Choose the intended build profile and addon set, assemble one candidate per `docs/architecture/windows-release-assembly.md`, record its receipt and manifest SHA-256, then copy the candidate intact to the second Windows machine. Keep the required WoW 3.3.5a data root separate; use `wm-hd` only with its declared archives or choose `base` for stock enUS data. The clean machine needs the 2015–2022 MSVC Redistributable. Do not edit the manifest or use a remote endpoint not approved for this test. The package is not release-ready until the second-machine launch and full route gates pass.

**Evidence to retain by filename, outside this public repository:** assembly receipt (`-ReceiptPath` output or copied receipt), `release-manifest.json` and its SHA-256, `launch.txt`, `stdout.log`, `stderr.log`, the package startup-marker/health result if enabled, `latest-diagnostics.md`, `latest-tickets.md`, and the full launcher run directory. Copy these before another launch because only three launch generations are retained. Diagnostic evidence can contain identifying details; redact before sharing. The package receipt, report, and startup marker record evidence; none alone proves a passed route.

## One session, in route order

### 1. Launch and login (alpha package; owner)

1. On the second machine, start the assembled candidate with the selected `DataPath`, profile and addon mode using the command in `docs/launching.md`. For the package test, do not rebuild from a checkout. Confirm the package identity in the launch record matches the receipt. Enter credentials only in the game window.
2. **Pass:** launcher health/startup marker reaches the game UI; the login screen is usable; the intended realm appears and login succeeds without a parser/session failure. **Fail:** marker timeout, missing/corrupt profile archive, crash/modal/black screen, connection refusal, or wrong candidate identity. Preserve the launch record and stdout/stderr; copy the run directory before relaunch.
3. **Closes/evidence:** private-alpha packaged startup, second-machine launch, and issue 06's existing session/login baseline. No ticket is closed solely by reaching the login screen. The artifact names above (receipt, manifest, launch record, stdout/stderr, diagnostics and tickets) are the logs/traces to retain for this and later route steps unless a step names a more specific file.

### 2. Realm and roster

1. Select the intended realm; inspect the roster and select **Firna** by name. Do not create/delete a character as a test shortcut. Confirm the selected character identity and expected Northshire location before interaction.
2. **Pass:** realm selection proceeds to a populated roster; Firna is selected and enters the world. **Fail:** empty/wrong roster, wrong character or location, timeout, disconnect, or error dialog. Preserve `launch.txt`, `stdout.log`, `stderr.log`, `latest-diagnostics.md`, and `latest-tickets.md`; record the visible screen/state in the private test record (not a public game-data screenshot).
3. **Closes/evidence:** package login/realm/roster/world-entry gate; issue 22's self/entity connected lifecycle begins here. Do not claim this proves issue 22's complete create/update/remove/reconnect acceptance.

### 3. Firna and named alpha addons (owner chooses addon set first)

1. Record the candidate's addon mode and selected addon corpus from `launch.txt`; record each chosen addon's folder/TOC version in the private run record. Exercise the agreed core workflow, then only the selected alpha addon workflows. Do not treat broad compatibility as an alpha gate unless the owner selects it.
2. **Pass:** agreed addons load without blocking errors and each selected addon performs its named behavior; for Bartender4 that means visible action bars, stance/page behavior as applicable, and drag/reposition working (not merely a loaded message). Check the other selected addons' actual workflows against `docs/architecture/addon-api-gaps.md` and the addon gap list in issue 12. **Fail:** missing load, nil/API/secure-action failure, invisible/wrong bars, bad stance/page update, or drag failure. Record the addon names, versions, behavior and exact error text in a private note; retain `latest-diagnostics.md` and the launcher logs. Do not publish addon/game files.
3. **Closes/evidence:** issue 12's owner half (Bartender4 visibility/stance/drag and other selected addon behaviors) and the alpha's addon-set gate. API gap source audit is not runtime acceptance. Owner must select the addon set before this step; if no set is selected, record **blocked — owner decision**, not pass.

### 4. Firna: barber, guild services, LFG, saved instances, Wintergrasp

These are optional side checks dependent on an appropriate character, guild, group, instance lockout or live event. Do not create persistent character, guild, item, quest or server state just to make a check available. If the prerequisite is absent, mark that step **not run — prerequisite unavailable**, not failed or passed. The production local-launch guide specifies loopback auth/world endpoints; this run sheet assumes only the already-approved local test environment and does not authorize remote service access.

1. **Barber shop** (requires a 3.3.5 barber chair and sufficient/insufficient money for both paths): sit in the chair, inspect current style/cost, cycle choices, cancel/stand, then apply a chosen style when authorized. **Pass:** frame opens, names and total update; cancel/stand closes; apply reports success, charges money, closes and server-updated appearance is visible; insufficient money shows the red refusal. **Fail:** no frame, wrong cost/refusal, stuck seated/open UI, or appearance not updated after server success. Model preview before apply is a named limitation, not a failed acceptance. **Keep:** launcher logs + diagnostics and a private note of visible result/chat/currency/appearance. **Ticket:** 2026-12-02 barber shop handoff, owner checks; not one of tickets 05/12/19–31.
2. **Guild vault logs and tab text** (requires guild membership, vault access, purchased tab/history; officer permission for text edit): inspect item and money logs, switch tabs/back to exercise redraw, inspect tab text; if authorized edit text and reselect. **Pass:** names/item links/counts/ages and money entries appear; delayed metadata fills in; authorized text persists. **Fail:** blank/stale logs, missing rows/metadata, failed authorized edit or non-persisted text. **Keep:** launcher logs/diagnostics and private observation of tab, rows and text; do not capture or publish private guild/player data. **Tickets:** 2026-12-02 guild-bank logs and guild-event-log handoffs. The separately landed guild event log is checked by opening Guild → Guild Info → Guild Log; rows/names/rank/age appear, and remain after closing/reopening vault.
3. **LFG teleport** (requires a real LFD group): click Teleport to enter and leave; when naturally safe/appropriate, observe an in-combat refusal. **Pass:** server changes map in/out; combat refusal prints its stock line and does not teleport. **Fail:** no transition, stale map/session or missing refusal. Do not deliberately provoke death/falling or alter server state to test remaining guard cases. **Keep:** launcher logs, diagnostics and private note of group/map/refusal. **Ticket:** 2026-12-02 LFG teleport handoff.
4. **Saved raid instances** (requires an existing raid lockout): inspect Social → Raid → Raid Info for each saved raid; exercise extend only if intended. **Pass:** each row has the correct raid name, remaining time, size and extended state; extend reports success and survives relog/reopen. **Fail:** shifted/garbled/absent rows or server state not preserved. **Keep:** launcher logs/diagnostics and a private note of raid/difficulty/visible values (no character identifiers in public). **Ticket:** 2026-12-02 saved-instances handoff.
5. **Wintergrasp queue** (requires the battleground available): use `/dump GetWorldPVPQueueStatus(1)` and the Battlefield frame; check index 2 returns nothing; if invited, observe invite/accept/entry and leave/ejection. **Pass:** four-value status reflects queued then confirm/countdown as applicable; frame has correct zone/status; server transitions and stock refusal/ejection are coherent. **Fail:** wrong tuple/status, no invite/transition, or stale queue row. **Keep:** launcher logs/diagnostics and private typed command result/status sequence. **Ticket:** 2026-12-02 Wintergrasp queue handoff; the 2026-12-02 battlefield-manager-rest handoff adds no expected events because AzerothCore does not send those two messages.

### 5. Northshire route: terrain, actor, water, collision, movement, entities

Use the selected candidate/profile and Firna. This is the focused visible route pass; the broader movement matrix is in `.scratch/project-b/handoffs/2026-11-28-movement-traversal.md` and can be run only where the route or environment provides the required context.

1. Enter the sampled Northshire area using the `base` profile first (the release-required stock profile), then compare `wm-hd` only if its candidate/data are part of the agreed run. Inspect the pinned terrain boundary, structures/doodads and one Kobold Vermin actor. Walk across terrain, slope/stairs/bridge and observed water edge; stop, turn, jump, target an entity, observe it update/remove where available. **Pass:** terrain scale/orientation and route dependencies render; WotLK creature has expected mesh/skin/basic locomotion; liquid surface/extent and transitions look coherent; ground/structures support Firna with no fall-through; server movement settles without rubber-band; entity target/cleanup follows server lifecycle. **Fail:** missing profile inputs, empty/partial route, wrong actor/texture/orientation, dry/misplaced water, collision gap/fall-through, snap-back, stuck entity or stale target. A source pin or boot provenance line alone is not a visual pass.
2. **Issue 05 — load order:** source census says route asset files are resolved through declared manifests, but actual client MPQ load order for `enus/backup-enus.mpq` and `enus/base-enus.mpq` remains empirical. If the installed data has them and the test can distinguish their precedence without modifying archives, record the observed selected asset/archive and whether it matches the profile. Do not rename/edit archives. **Pass:** reproducible observation demonstrates intended precedence; **fail/unknown:** cannot identify the winning input or client behavior contradicts the manifest. If no safe distinguishing asset exists, record not tested and keep open. A mismatch is not a cue for an unapproved archive modification; stop and report it. **Keep:** `launch.txt` (profile and archive count), launcher `stdout.log`/`stderr.log`, plus private asset observation; never copy game assets. **Ticket:** 05 closes only with this empirical load-order observation.
3. **Issue 19 — base profile render:** visibly confirm the required base-profile route, water and boundaries load; switch only by a new authorized launch if needed. **Pass:** complete sampled route renders, no required-input warning/refusal inconsistent with the selected profile. **Fail:** missing required inputs or partial active profile. **Keep:** `launch.txt`, stdout/stderr and diagnostics. **Ticket:** 19 visible base-profile render.
4. **Issue 20 — actor:** observe Kobold Vermin orientation, scale, skin, basic walk/idle animation and relevant attachments. **Pass:** no malformed visual/animation and the actor uses the matched profile. **Fail:** missing/wrong skin, animation, orientation, attachment or diagnostic. **Keep:** diagnostic + private visual description; screenshots only in private local evidence if desired, not the public repository. **Ticket:** 20 owner visual run; its variant ledger is separate source documentation and not closed by this route.
5. **Issue 21 — water/collision:** cross a selected water edge, enter/leave water and walk required ground/WMO surfaces. **Pass:** visible water extent/height follows terrain and Firna does not fall through required ground/structure; compare `base` vs owner override only when both are in the intended scope. **Fail:** absent/wrong water, stuck transition, void/fall-through or profile-specific collision defect. **Keep:** diagnostics and private route notes naming the location/profile; do not include extracted assets. **Ticket:** 21 owner-visible water/collision and profile comparison.
6. **Issues 22/23 — entities and movement:** walk, stop, turn, jump, acquire/release a nearby target, observe a replicated entity lifecycle if available. **Pass:** Firna moves and server corrections settle within the recorded tolerance; target/entity references do not survive despawn/recreate as stale bindings. **Fail:** rubber-band, wrong forced mode, missing entity, stale target/aura/nameplate or scope error. **Keep:** `latest-diagnostics.md`, `latest-tickets.md`, launcher logs; if `WOW_MOVE_TRACE_TAGS=ride` is explicitly used for a ride/transport context, keep that run's diagnostics and movement trace privately. **Tickets:** 22 connected create/update/remove/reconnect lifecycle; 23 walk/stop/turn/jump and tolerance run. Landed source fixes do not replace these owner runs.

### 6. Combat, quest/loot/reward, death and reconnect (Firna)

Only the owner drives combat. Confirm Firna is the intended character and the scenario prerequisites before action. The pinned source scenario is Firna (human warrior, starting sword/shield), Young Wolf, auto-attack plus Heroic Strike rank 1 (spell 78); quest 6 “Bounty on Garrick Padfoot” from Deputy Willem (entry 823), objective/loot item 182, reward choice 0 Tapered Pants (6076). If Firna is below quest level, the source note names quest 5261 as a no-loot control; do not alter levels/content to force the scenario. Record the actual available path and any prerequisite mismatch.

1. **Issue 25 — ordinary combat:** target the pinned Young Wolf; perform auto-attack and Heroic Strike only if learned/usable. Also observe a safe server refusal (range/resource) if naturally available; do not deliberately risk Firna or persistently alter her state. **Pass:** accepted server swing/cast, server-owned damage/XP, enemy reaction/death, relevant resources and visible refusal text agree. **Fail:** client-only damage, rejected valid action, absent outcome/refusal or state mismatch. **Keep:** `latest-diagnostics.md`, `latest-tickets.md`, `stdout.log`/`stderr.log`, and private action/outcome note. **Ticket:** 25 pinned fight, cast and refusal text.
2. **Issue 26 — quest/loot/reward:** record initial quest log and bag state privately; accept the chosen real quest, observe slot/objective, complete it via the ordinary route, loot item, turn in, choose the intended reward once. **Pass:** server quest slot/objective update, item enters bag, reward appears exactly once and UI agrees; repeated/failed interaction does not duplicate. **Fail:** missing slot/counter/loot/reward, duplicate item/reward, or client/server disagreement. **Keep:** diagnostics and tickets (route trace includes quest/loot/reward correlations), launcher stdout/stderr and private before/after quest/bag comparison. **Ticket:** 26 live slot add, loot-to-bag, single reward.
3. **Issue 27 — death/recovery:** only if the normal route produces a safe, authorized death/recovery opportunity. Exercise a chosen release/reclaim or resurrection path; do not intentionally kill the character for a test. If an authorized recovery naturally occurs, reconnect while dead only when practical and safe. **Pass:** corpse/ghost/recovery state is server-authoritative, no duplicate self/entity, and a rejected action leaves resources/outcomes coherent. **Fail:** stale cast/target/movement/action, lost/duplicated corpse/self state or incorrect recovery. **Keep:** diagnostics, tickets and private state note. **Ticket:** 27 death→release→resurrect/reclaim, dead reconnect and refusal/resource checks. Mark unavailable if not naturally exercised.
4. **Issue 24 — route and reconnect:** complete the agreed ten-minute Northshire/Elwynn route, including available tile transition, required water/structure, entity selection and chat; if the server/session disconnects or owner-authorized reconnect is scheduled, return through normal login. **Pass:** no parser/session error or stale old-map entity; route and movement remain coherent; after reconnect the authoritative quest/bag/reward state persists. **Fail:** disconnect failure, old scope/pose, duplicate entities or state not restored. **Keep:** full run directory and diagnostics/tickets copied before another launch; private route timeline/profile/package identity and before/after state. **Tickets:** 24 route/travel/reconnect and release-campaign reconnect gate. Do not force a disconnect if it risks persistent progress.
5. **Issue 28 — WM typed action:** this is not part of normal alpha unless the native receiver/WM integration is explicitly enabled and available; no WM/server process is started by this checklist. If separately approved in an owner-run integrated setup, observe exactly one scoped typed action and one refusal, human override and no replay after reconnect. **Pass:** status matches server outcome and old-scope action is rejected; **fail:** stale/replayed/freeform action or status claims success on send alone. **Keep:** private receiver/WM trace plus client diagnostics, redacted before sharing. **Ticket:** 28 live action/refusal; dependency issues 16/17 remain open until their own acceptance.

### 7. Reload and Souls world checks (separate from alpha gate)

1. **Issue 31 and 15 C1 reload:** only in an authorized developer session on the `dev` profile with a test asset and Lua behavior already staged through the documented revision path; do not edit the packaged candidate or claim native dylib swapping. **Pass:** same client session shows the selected asset and Lua behavior change; invalid input/rollback returns to the prior revision and trace names revision/scope. **Fail:** stale asset cache, partial Lua reload, no rollback or restart required. **Keep:** `dx.log`, launcher `launch.txt`, `latest-diagnostics.md`/`latest-tickets.md`, and private before/after revision note. **Tickets:** 31 visible asset/Lua proof; 15 C1 proof. This is separate and should be scheduled only if it does not compromise the alpha candidate.
2. **Souls world fixes (not ranged combat):** on a suitable authorized Souls session, confirm lock-on verdicts/sneak flash/world effects reach the client; with stance-broken target off-screen and no riposte prompt, marker stays red on locked target; old effects disappear after map teleport and logout/login. **Pass:** all three behaviors; **fail:** wrong/missing marker, effect delivery failure or stale effects across world scope. **Keep:** private client diagnostics and a concise written scenario/result. **Ticket:** `.scratch/project-b/handoffs/2026-12-06-souls-world-bugs.md`. Souls ranged combat and alchemy are sections 8 and 9.

### 8. Souls ranged combat (separate from the alpha gate)

Only in an authorized developer session with the Souls client; `enemy_projectiles` on for part B.
Sources: `2026-12-07-souls-ranged-combat.md` ("Not checked in game", "Not done"), `2026-12-07-mob-projectile-polish.md`
(the in-game list), rules in `docs/architecture/souls-projectile-defence.md`. The numbers are guesses with
`[live]` settings or script constants.

**A. Your own shots, in Northshire on a wolf or kobold**
1. Fire at a locked target: the reticle marks the hit, the arrow leaves the bow hand, the number floats. Keep `Server.log`: a draw held about a second reads `drawn 1.00`, and 0.8 of a draw is exactly 1x damage. **Pass:** the number lands where the reticle said; **fail:** arrow and number disagree.
2. Full draw: flies flatter and farther (hip shots reach about 70 yd, aimed ones 350).
3. Ammunition: each shot spends one; with none left it still flies. Kill something, then walk over a stuck arrow or a dead body: one arrow comes back, never more than were spent.
4. Kill a creature: the arrow stays in the part it hit and falls with the body, not floating.
5. Manual aim (no lock): holdover at range, a body hit and a headshot all land as shown.
6. Stealth: a swing from crouch that misses keeps you hidden; a hit from hiding is a sneak attack.
7. Wand: the cast clip plays, the bolt has the wand school's look, and the combat log shows that school.

**B. Against archers and casters**
1. Sidestep an arrow: it flies past and sticks in the ground or wall behind you.
2. Sidestep a frostbolt: it flies past and bursts where it hits the ground.
3. Roll through either: no flinch and no impact on you, it flies on; `Server.log` shows `souls: bolt ... judged dodge`.
4. Guard facing the archer: block clip, no flinch, the arrow bounces off and lands nearby. Guard facing away: a normal hit.
5. Take an arrow: it stays in your body, moves with you, and goes after `arrow_stuck_seconds`.

What could look wrong: an arrow poking into the camera; an arrow stuck in the air (transports and some doodads are not in the arrow's scenery yet); a spell whose model name contains "arrow" sticking where it should burst.

**C. Feel (tuning, not pass/fail):** attack speed on the clips, the dodge cancel window, the hip-fire assist zone, the lock's free camera, projectile lead.

**Keep:** the launcher run directory, `latest-diagnostics.md`, `latest-tickets.md`, the `Server.log` shot/strike/bolt lines, and a private note of the scene. No game data in the public repository.

### 9. Alchemy (separate from the alpha gate)

At a cooking fire or an alchemy lab, with the profession and the window. The mock already proves the protocol loop and the Junk Bag cases (`2026-12-09-alchemy-loop.md`); these are the game-only checks (`2026-12-05-alchemy-polish.md`).

1. **Window**: `.alch` opens Cauldron, Still, Notebook and Primer; the reagent slots take a real herb stack and the vessel slot a vial stack; Preview fills and its volatility line matches the Brew's result.
2. **Primer and tooltips**: the primer lists real herbs; a reagent's tooltip shows essence icons, unknown ones as `?`.
3. **Distil**: 5 units of one herb at a fire gives an extract and marks that essence with its amount; the 5 units are gone.
4. **Discovery**: the first brew that forms a new effect says "Discovered: <name>" (and a skill up); the notebook lists it, and still does after a relog.
5. **Notebook**: save a note on a reagent, relog, and it is still there.
6. **Volatile**: a Wild catalyst pot previews Volatile, the brew says it misfires, and a use can misfire (an extra effect or a splash at your feet).
7. **Brew use**: a potion gives its aura icon and announce line; a flask, smoke or trap aims and lands where thrown; the effect does what the line says.
8. **Sludge**: a deliberately overloaded pot can turn to sludge with a hint, and the sludge item arrives.
9. **Junk Bag**: with the Junk Bag holding part of a reagent, brew: the Junk Bag part goes first, then the bags; a reagent stack that is exactly enough disappears from both; with the script disabled the brew still works from the bags and the Junk Bag keeps its items.

**Keep:** launcher logs, `latest-diagnostics.md`, and a private note of pot, reagents and result. Ticket 33 (window redesign) is not part of this.

### 10. S02 server batch (S02-02..07)

Separate from the alpha gate: these need the S01/S02 server batch deployed (`server-rebuild-batch.md`).
Deploy order, once: back up the characters DB; apply
`integrations/server/mod-rustwrath/data/sql/db-characters/updates/2026_12_09_00_rustwrath_item_affix.sql`
(the S01-05 table, if absent), `2026_12_09_01_rustwrath_item_data.sql` (S02-02 table) and
`2026_12_09_02_rustwrath_item_data_stats.sql` (S02-03 ALTER); then install the new `worldserver.exe`
and restart. Copy the ALE scripts into `run\lua_scripts` (S02-06 `rustwrath_junk_bag.lua`, S02-07
`rustwrath_server_panel.lua`), `.reload ALE`, and rebuild the client (it carries the S02-02 tooltips,
S02-03 `GetRWStat`, S02-04 Souls bar and the S02-07 panel). The stores are read once at startup, so
the SQL must precede the exe.

1. **S02-02 item instance data:** craft a piece at the Forge and hover it: the tooltip shows the
   grade and `+N Item Level`, and `Made by <name>` when the item has no creator; the matching
   `item_instance_data` row agrees. **Pass:** tooltip and row agree. **Fail:** no row, wrong grade,
   or a missing line.
2. **S02-03 custom stats:** equip an item carrying Poise, Souls Stamina or Craft Focus;
   `/dump GetRWStat("player", "poise")` (also `"souls_stamina"`, `"craft_focus"`) changes by the
   item's amount and returns on unequip. **Pass:** exact totals. **Fail:** no change or a stuck
   modifier. Craft Focus has no HUD surface yet; Souls Stamina is drawn on the Souls bar.
3. **S02-04 Souls server checks:** in Souls mode (F10), roll into a strike: the stamina bar drops
   by the roll cost and shows the server's pool, and the blow is dodged inside the i-frame window;
   with the bar empty a swing is refused and the bar flashes `REFUSED stamina`. **Pass:** the
   server's numbers and refusal agree with the bar. **Fail:** the bar only predicts, a hit lands
   inside i-frames, or a swing at no stamina lands.
4. **S02-05 live table reloads:** in the worldserver console `.reload spell_ranks`: Server.log
   shows "Reloading Spell Rank chains..." and ">> Loaded N spell ranks..." without errors, and an
   existing aura still ticks. **Pass:** both lines and the aura. **Fail:** an error or a dropped
   aura. In a Lua script `RWReload("spell_ranks")` returns true and `RWReload("nope")` returns nil.
5. **S02-06 Junk Bag container:** put a grey stack in the Junk Bag, take it out, then relog with one
   still inside: the stack is in the bag exactly once and `rw_junk_bag_journal` is empty.
   **Pass:** nothing lost or duplicated. **Fail:** a missing/duplicated stack or a journal row left
   after login.
6. **S02-07 server-driven panel:** `.rwpanel` opens the generic window; click Update (row 1
   changes), hover the item row (tooltip), click Done (it closes); no error in the server log.
   **Pass:** all four. **Fail:** no window, a stale row, or a click error.

**Keep:** launcher logs, `latest-diagnostics.md`, `latest-tickets.md`, and a private note of the
item, stat and roll values.

## Additional owner-gated visible checks (if prerequisites are present)

The scope above folds the designated 2026-12-02 barber, guild bank logs/event log, LFG teleport, saved raid instances and Wintergrasp queue notes into the route session. Each remains optional if its precondition is absent; record **not run — prerequisite unavailable**. Other extant owner-only checks can be taken in the same sitting if the required state is already present; do not let them block the Northshire alpha route:

- Threat: in a party/dungeon with a mob, create threat; expected target-frame threat glow and `/dump UnitDetailedThreatSituation("player", "target")` five values; check `/dump IsThreatWarningEnabled()` and toggle `threatWarning 0` only if the setting change is acceptable. Notes: `2026-12-01-wrath-threat-meter.md`, `2026-12-01-wrath-threat-presentation.md`.
- Saved-instance bind dialog/reset: only with an unsaved raid bind opportunity or an eligible heroic; verify countdown/accept/save chat, then reset offer and server refusal while a party member is inside. Notes: `2026-12-01-wrath-instance-binds.md` and `2026-12-02-wrath-saved-instances.md`.
- LFR browser and role-check/boot: only with a suitable group/search result; verify list rows/join/leave, role-check/boot dialog and server replies. Notes: `2026-12-01-wrath-lfr-browser.md`, `2026-12-01-wrath-lfg-role-boot.md`.
- Guild vault base read path: inspect tabs/items/money/permissions against server, in addition to logs/text above. Note: `2026-12-01-wrath-guild-bank-read.md`.
- Realm-first achievement chat, if one naturally occurs or is already available via an approved test: yellow line and links; if absent, the handoff names `ChatFrame_AddMessageGroup` diagnostic. Note: `2026-12-02-wrath-realm-first.md`.
- Moving traversal matrix items (lifts, boats/zeppelins, crossing seats, dungeon portal, flight) are not on the short Northshire route; schedule only when an appropriate route/context exists. Never query DB or issue GM commands just to provision prerequisites. Note: `2026-11-28-movement-traversal.md`.

## End of session: preserve and classify

1. Close normally; wait for launcher collection to finish. Copy the newest run directory, `latest-diagnostics.md`, `latest-tickets.md`, receipt and report to a private evidence folder before another launch. Preserve `dx.log` only for a separately authorized live-code session. Redact account names/endpoints before sharing.
2. For every item above, write **pass / fail / not run** plus actual candidate/profile/addon identity and exact visible outcome. A missing prerequisite is not a pass. Link or update the owning ticket/task note on an authorized branch; do not put private logs, credentials, game data, screenshots or server details in a public commit.
3. Triage the first reproducible broken transition as a separate source task. Keep compilation/tests, runtime observations and visible gameplay as distinct evidence levels. Do not infer full stock replacement or release readiness from this one run.

## Separately gated items: second machine or package

- **Second Windows machine:** first candidate launch, startup health marker, login, realm, roster and world entry; run the intended addon set there. Preserve receipt/manifest identity and full run evidence. The machine needs matching 3.3.5a data/addons and MSVC Redistributable. Do not distribute credentials or data.
- **Package/build choice:** owner chooses a dev/player build profile before assembly. The release note records `-BuildRelease` currently includes `hotpatch`; a minimal player build choice is not automatically equivalent to the developer profile. The candidate must be assembled once with the chosen configuration and identified by receipt/hash.
- **Route and reconnect:** full Firna Northshire route, quest/loot/reward, then reconnect persistence requires the owner, live client/server, credentials and safe character state. It is not a source-only gate.
- **Addon set:** owner must choose the alpha addon corpus; broad addon compatibility is not the alpha acceptance.

## Revalidated scope and excluded items

- Ticket 05's load-order check; 12's addon behavior; 19's visible base-profile render; 20's visual actor run; 21's water/collision; 22's connected lifecycle; 23's walk/stop/turn/jump; 24's route/reconnect; 25's pinned combat/refusal; 26's quest/loot/reward; 27's death/recovery; 28's WM action/refusal; and 31's live asset/Lua reload remain owner-run checks on current `origin/main`.
- Ticket 16 receiver handshake/store/stale/disconnect acceptance is **not** an owner-run checklist step: source contract and dated producer note say receiver not exercised. It needs its own authorized receiver integration run. Ticket 17's context fallback/lifecycle needs its own WM-project integration; that repository is read-only here. Both remain open; no WM service is started by this sheet.
- Ticket 19's missing-route-input refusal, ticket 20's M2 v264/error checks, ticket 20 variant ledger, issue 12 API gap list, ticket 22 generation cleanup, ticket 23 source/tolerance fixes, ticket 28 non-cast `Sent`, and ticket 31 cache/rollback/revision/validation source slices are landed; this sheet only concerns their remaining visible acceptance where applicable.
- Ticket 15 C1/C2 source slices are landed; C3 dylib swap remains optional/proposed and no dylib swap is tested here. ADR-0002 says `dx` live code patches function bodies and does not provide an ABI/revision/rollback contract for dylib modules; `benilla_app::live` is the patch-proof pattern, not evidence of runtime acceptance. The `Live` path is developer-profile-only and is not required for this packaged alpha run.
- Sections 8 and 9 now cover Souls ranged combat and alchemy. Not included: ticket 33, any actions in excluded server files, and anything requiring a server process/DB operation by this agent. Owner decides if/when such work is scheduled.
