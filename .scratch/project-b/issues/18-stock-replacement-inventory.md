# 18 — Inventory the complete stock replacement gate

**F10 source continuation (2026-12-10):** `fix/26-quest-auto-lifecycle` covers the
slot-free auto-complete command path with a focused hosted-VM case and queues fixed
reward-item lines via quest/item caches for completion without a panel. Three new Rust
cases are unrun; rustfmt only. Auto-reward inventory/XP/money remain server-authoritative.
F10 stays PARTIAL: owner auto-complete/auto-reward, chain/reconnect and reward checks
remain open, alongside cache-miss chain teardown and honor/talent/arena message source gaps.

**Local source slice (2026-12-10, F16 / issue 12):** `fix/12-unit-watch-host` replaces
the secure unit-watch no-ops with registration/query/unregister and visibility or
`state-unitexists` updates on the stock polling/refresh cadence. Four new embedded-Lua
checks pass under lupa Lua 5.1 (15 total, zero skips); one native Rust case is added but
unrun. F16 stays PARTIAL: stock FrameXML/reload, taint/lockdown, auto-hide and every
per-addon owner/receiver check remain open. See the unit-watch handoff and current
`docs/architecture/addon-api-gaps.md`. Local commits only; no Cargo or CI command.

**Combined source slice (2026-12-10, F10 / issue 26):** `fix/26-quest-objectives`
supersedes the two local branches recorded below. Required player kills and all six item
slots coexist through decoding, adapters, completion, POIs and leaderboard. Pre-push test
imports are corrected; the mixed test now keeps both completion gates and line order.
Seven Rust cases and the combined wire fixture are unrun; rustfmt only. F10 stays PARTIAL
with the same denominator and all owner quest/loot/reward/reconnect checks still open.

**Status (2026-12-07 ledger re-check):** Partly done — the fixed 32-row denominator was re-read against `origin/main` `19bfaddd4`: **WORKING 0 · PARTIAL 31 · BROKEN 1** (D03: Spellwright, retired by the owner on 2026-12-05) **· UNKNOWN 0**. Per-row current evidence and the exact missing piece are in "2026-12-07 ledger re-check" below. No acceptance box is checked: no row has owner-recorded visible or receiver evidence.

**Status (2026-12-09, C09):** Aura full-snapshot replacement is fixed at source with a focused reducer test; live aura behavior remains owner-run.

**Status (2026-12-09, C03):** Corpse spell-target masks now resolve their object guid as the unit at source (focused reader test); live target/cast acceptance remains owner-run.
**Status (2026-12-09, D15):** `GetArenaTeam` and its roster getters now read real state projected from `SMSG_ARENA_TEAM_QUERY_RESPONSE`/`_ROSTER`/`_STATS` (app `wrath_arena_team.rs` + UI `wrath_arena_team.rs`, focused tests); live `PVPFrame` acceptance remains owner-run.

**Status (2026-12-09, arena outbound):** The outbound arena-team verb chain is wired at source — `CMSG_ARENA_TEAM_ROSTER/INVITE/ACCEPT/DECLINE/LEAVE/REMOVE/DISBAND/LEADER` writers, `ClientCommand`/`WrathScopedCommand` variants, and the stock `ArenaTeamRoster`/`ArenaTeamLeave`/`ArenaTeamDisband`/`ArenaTeamInviteByName`/`ArenaTeamUninviteByName`/`ArenaTeamSetLeaderByName`/`AcceptArenaTeam`/`DeclineArenaTeam` natives (focused wire-layout and scoped-command tests); live server acceptance remains owner-run.

**Status (2026-12-09, arena inbound):** `SMSG_ARENA_TEAM_INVITE`/`_EVENT`/`_COMMAND_RESULT` are now owned at source — projected as `ARENA_TEAM_INVITE_REQUEST`/`ARENA_TEAM_ROSTER_UPDATE`/`ARENA_TEAM_COMMAND_RESULT` notices through `app/wrath_arena_team.rs` + `ui_script/wrath_arena_team_feed.rs` (focused tests); the error-text rendering and live `PVPFrame` behavior remain owner-run.

**Status (2026-12-10, D14 month grid):** The calendar month grid reads the decoded snapshot at source in `ui/wrath_natives.rs` (`CalendarGetMonth`/`CalendarGetAbsMonth`/`CalendarSetMonth`/`CalendarSetAbsMonth`/`CalendarGetMonthNames`/`CalendarGetWeekdayNames`/`CalendarGetNumDayEvents`/`CalendarGetDayEvent`/`CalendarGetDayEventSequenceInfo`/`CalendarGetFirstPendingInvite`/`CalendarGetEventIndex`/`CalendarOpenEvent`/`CalendarCloseEvent`) and the open/RSVP/signup sends are scoped commands (`CMSG_CALENDAR_GET_EVENT`/`_EVENT_RSVP`/`_EVENT_SIGNUP`) drained by `app/ui_script/wrath_rune_calendar_feed.rs` (focused test); live calendar behavior, holiday/raid-reset grid rows and the event-editor natives remain open/owner-run.

**Status (2026-12-10, D15 error texts):** `SMSG_ARENA_TEAM_COMMAND_RESULT`/`_EVENT` errors now render as the stock `ERR_ARENA_TEAM_*` lines: `app/wrath_arena_team.rs` maps the reference switches, `app/wrath.rs` queues the line into the action feed, and `ui/messages/wrath.rs` carries the Wrath-only message rows without widening the 1.12 catalog (focused tests); live `PVPFrame` behavior remains owner-run.

**Status (2026-12-04 audit):** Partly done — the ledger exists and now has a fixed 32-row L2/L3 denominator plus later reconciliations, but the published state is WORKING 0 · PARTIAL 25 · BROKEN 3 · UNKNOWN 4 (2026-11-05) and all acceptance boxes remain unchecked; the 2026-11-29 and 12-02 sections close several rows at source without changing the live status.

**Status:** ready-for-agent

**Plan reference:** C03. Owner approved ticket sizes and blockers on 2026-10-25. See [the approved completion queue](../completion-index.md).

**Implementation state:** Acceptance open — existing code may cover part of this slice; inspect the current checkpoint before starting.

**What to build:** A complete, reviewable compatibility ledger makes it impossible to label the fork a stock-client replacement while required behavior is missing.

**Blocked by:** None — can start immediately.

**Related existing issues:** [14](14-g1-expansion-gate.md). These are traceability links, not additional blocking edges; existing issues and evidence are preserved.

**Suggested owner:** Astra with owner review; workers supply existing coverage facts.

## Acceptance

- [ ] Inventory pinned client-facing server messages, stock UI/API/events, asset variants, settings and installed addon builds; reconcile against all families in the plan.
- [ ] Record one row per independently assessable behavior with owner, dependencies, reference evidence, normal/error/reconnect/persistence scenarios and status.
- [ ] Separate baseline 3.3.5 features, owner-installed extensions, and experimental capabilities without dropping any mandatory release requirement.
- [ ] Record all required rows as WORKING, PARTIAL, BROKEN or UNKNOWN with source-observed/reported/reproduced evidence labels.
- [ ] Identify server-disabled or unavailable scenarios as blocked requirements; do not call them unsupported-by-choice without owner agreement.
- [ ] Produce the first dependency-ordered compatibility slices and a measurable fixed denominator for completion reporting.
- [ ] Record full stock-client replacement as a mandatory release gate; no subset milestone closes it.

## Boundaries and handoff

This is a bounded inventory/decision deliverable, not a claim that the broad compatibility implementation fits one agent context. Do not modify the owner's scope through inference.

Keep the slice within one fresh implementation context. If exploration reveals additional independent behavior, identify the smallest complete child slices before expanding scope. Read the current project context, relevant skill/rules and source checkpoint. Preserve unrelated edits and existing ownership.

Execution checks described above are acceptance requirements, not authorization. Follow explicit permissions applicable to the executing agent. Report source implementation, compilation and runtime evidence separately. An unexecuted required check remains UNKNOWN. Do not commit, deploy, start services or mutate live state merely because this published ticket exists.

Handoff: exact source identity and changed paths; externally visible behavior; evidence actually collected; unresolved acceptance; next dependent slice. Close only after acceptance is supported. See [the completion plan](D:/WOW/PROJECT_B_COMPLETION_PLAN.md) for the mandatory full stock-client replacement release gate.

## 2026-12-07 ledger re-check (32 rows)

Read-only re-check of the fixed 32-row denominator (F01–F17, D01–D15) against `origin/main` at
`19bfaddd4`, after the 2026-11-05 addendum and the 2026-11-29/12-02 reconciliations. Source was
read; no Cargo, client, server or database command was run. **Counts now: WORKING 0 · PARTIAL 31 ·
BROKEN 1 · UNKNOWN 0 of 32.** The 2026-11-05 headline (PARTIAL 25 · BROKEN 3 · UNKNOWN 4) is
superseded: the same 32 rows were reconciled to PARTIAL 32 on 2026-11-10 in the release matrix's
Wave 1/2 delta, and this pass corrects the one row that can no longer be PARTIAL.

No row becomes WORKING here: none has owner-recorded visible or receiver evidence. Every PARTIAL
row below has an integrated source path; each missing piece is the named owner-run or two-client
check.

Paths: `app/` = `crates/benilla-app/src`, `wire/` = `crates/benilla-protocol-wrath/src`,
`ui/` = `crates/benilla-ui/src/script`.

| Row | Behavior | State | Current source evidence | Exact missing piece |
|---|---|---|---|---|
| F01 | Startup, account, character | PARTIAL | `app/wrath.rs:4907` `wrath_login_admission`, `:1514` `wrath_pick_admission`, `:197` `login_generation`; `wire/world.rs:159` `auth_session`; `wire/gameplay.rs:6536` `parse_char_enum`; `app/wrath.rs:16424` `roster_from` | Owner run: wrong password, realm select, roster refresh, create/cancel, relog; one selected GUID and a fresh world. |
| F02 | Replicated world and appearance | PARTIAL | `wire/reducer.rs:324` `reduce_update_object`; `app/wrath.rs:17403` `build_digest`, `:14260` `wrath_apply_world`; `WrathStreamed` spawned `:14199`, consumed `:14303`; `app/entities/equipment/spawn.rs:214` `spawn_slot` | Owner run: create/update/remove/target/visibility on screen, and reconnect restores body and gear. |
| F03 | Assets, rendering and audio | PARTIAL | `benilla-assets/src/profile_source.rs:1055` `open_profile_chain` (the old `read_profile_sync` no longer exists); `benilla-world/src/terrain_stream.rs:245,433,898` colliders; `app/sound/liquid_loop.rs:114` `drive_liquid_loops` | Owner run: same-coordinate base vs wm-hd screenshot/audio; missing asset shows a diagnosable fallback. |
| F04 | Input and movement | PARTIAL | `app/player/movement_net.rs:122` `stream_self_movement`; `app/wrath.rs:16245` `wrath_move_packet`, `:16029` `consume_wrath_position`; `wire/session.rs:613` `take_pending_teleport_acks` | Owner run: walk/stop/turn/jump, forced root/knockback/port, reconnect at the server pose. |
| F05 | Combat, resources and death | PARTIAL | `app/spell/cast_send.rs:732` `send_spell_cast`; `wire/gameplay.rs:4938` `read_cast_failed`, `:5060` `read_spell_start_payloads`, `:5087` `read_spell_go_payloads`; `app/wrath.rs:8927` `repop_request`, `:8946` `resurrect_response`; `app/ui_script/mod.rs:453` power feed; aura `_ALL` replacement fixed 2026-12-09 (`an_aura_update_all_replaces_the_held_set_but_a_delta_merges`); corpse spell-target masks resolved as unit 2026-12-09 (`a_corpse_target_keeps_its_object_guid_as_the_unit`) | Owner run: one pinned fight and spell, a refused cast, death → release → resurrect, XP on relog. |
| F06 | Pets, possession and companions | PARTIAL | `wire/gameplay.rs:995` `encode_pet_action`; `app/ui_talent.rs:404` `build_pet_talent_views`; `ui/wrath_natives.rs:3833` `GetPossessInfo` is now state-backed (the 2026-11-21 "empty possession" note is stale) | Owner run: pet follow/attack/dismiss, stable swap, reconnect; mind-control/charm for the possession bar. |
| F07 | Items, services and economy | PARTIAL | `app/wrath_inventory.rs` 28 bank slots/bags 5–11; `app/wrath.rs:13935` `push_player_inventory_fields`, `:8372` `wrath_mail_list`, `:8339` `wrath_trade_extended`; `wire/gameplay/economy.rs:197` `socket_enchant` | Two-client/receiver check: bank slot 28 and seventh bag, a 12-attachment mail, a socketed trade, relog. |
| F08 | Character progression | PARTIAL | `wire/gameplay.rs:971` `encode_learn_talent`, `:711` glyph word; `app/ui_talent.rs:40` `WrathTalentState`; `ui/talent.rs:136` `WrathTalentUiState` | Owner run: talent spend/refusal, spec switch, glyphs, and XP award/rollover on relog. |
| F09 | Professions | PARTIAL | `app/ui_tradeskill.rs:43` `open_trade_skill`, `:157` `drain_trade_skill`, `:106` `reset_crafts_on_world_enter`, `:84` `fold_dying_vm_repeat` | Owner run: learn, gather, craft, shortage refusal, interrupted repeat, reconnect. |
| F10 | Quests, loot, world interaction | PARTIAL | `wire/gameplay.rs:523` `questgiver_accept`, `:5914` `read_quest_details`, `:6280` `read_loot_response`, `:572` `autostore_loot_item`; `app/ui_quest/net.rs:25` `on_objective_kill` | Owner run: McBride, Kobold Camp Cleanup, first loot, one reward, refusal, reconnect persistence. |
| F11 | Social and group | PARTIAL | `app/wrath.rs:5617` `chat_type_112`, `:7959` `wrath_party_stats`, `:7930` `wrath_group_list_events`; `app/ui_social/mod.rs:722` `WhoisText` | Two-client check: message/refusal, party form/leader/ready check/leave, whois and guild. |
| F12 | Instances, queues and PvP | PARTIAL | `ui/wrath_natives.rs:3577` `SetLFGDungeon` and the LFG/vehicle command set; `wire/gameplay/wrath_systems.rs:711` `LfgProposalUpdate`; tests `ui/wrath_natives.rs:6293,7055` | Two-client check: Dungeon Finder join/decline/accept/enter, leave, reconnect; BG queue and score. |
| F13 | Expansion mechanics | PARTIAL | `ui/wrath_natives.rs:2896` `CalendarGetDate`, `:3337` `GetRuneType`; `wire/gameplay/wrath_systems.rs:1865` vehicle seat/exit; tests `:7085–7149` | Owner run: DK runes, calendar invite/refresh, vehicle seat/exit. |
| F14 | Stock UI and addon host | PARTIAL | `app/ui_script/lifecycle.rs:495` `run_pending_reload`; `ui/secure.rs:5,29` secure templates, `:7` `RegisterStateDriver` | Owner run: `/reloadui` with saved variables, a disabled addon, a protected action and a pending reward. |
| F15 | Controls, macros and settings | PARTIAL | `wire/gameplay.rs:963` `set_action_button`; `app/ui_action/drain.rs:542`; `app/spell/net.rs:51` `ActionButtonsPending`, tests `:4577,4582` | Owner run: high slot set/clear, spec switch, macro, binding change, relog two characters. |
| F16 | Installed extensions, WM and live changes | PARTIAL | `ui/addon_message.rs:110` WHISPER/`SELF_WHISPER`; `app/wrath.rs:11261` `MulticlassRequest`/`MulticlassPoll`, `ui/multiclass.rs:47`; WMBridge channel join in `ui/channel.rs`; local `fix/12-unit-watch-host` adds unit-watch registration and visibility/state updates in `ui/script/secure.rs` (15 lupa checks, native Rust case unrun). Spellwright is **retired** (owner decision 2026-12-05, `docs/baseline/owner-decisions.md:101`): `WM_FORGE3` and its chunking are gone | Live receiver round-trips for WMBridge, WM_Multiclass and WMQuestieCompat; unit-watch/stock FrameXML/reload/combat integration, taint and auto-hide remain open. The Spellwright half is no longer a target. |
| F17 | Operational quality and Windows delivery | PARTIAL | `tools/launch-client.ps1`; `app/quest_trace.rs:7778` `History::export` | Owner run: cold/offline start, clean install, upgrade, interrupted activation, rollback, route. |
| D01 | WMBridge HELLO/TOWM/stone, self-whisper, kill reporting | PARTIAL | `ui/addon_message.rs:600` `wmbridge_self_whisper_hello_and_kill_events`; `app/ui_script/wrath_combat_log_feed.rs` | Live receiver capture of HELLO/KILL on the installed server. |
| D02 | WM_Multiclass request/poll contract | PARTIAL | `ui/wrath_natives.rs:5717` world/glue round-trip test, `:6449` installed-contract test | Live round-trip against `MulticlassTransport.cpp`. |
| D03 | Spellwright quote/purchase/configure and painted buttons | **BROKEN** | Retired by the owner on 2026-12-05: `docs/baseline/owner-decisions.md:101-109`; `WM_FORGE3` and `wm_spellmaking_self_whisper_round_trip` no longer exist | Not a build target. The row should be removed from the denominator by the owner/integrator, or replaced by a new live-change subject (tickets 10/30). |
| D04 | WMQuestieCompat over Questie-335 9.5.1 | PARTIAL | `ui/wrath_natives.rs:6494` suppression test; `ui/quest_log.rs` 3.3.5 `GetQuestLogTitle` order | Live `/reload` check with Questie loaded. |
| D05 | Bagnon 2.13.3 inventory/bank | PARTIAL | `ui/wrath_natives.rs:6556` seven-tuple test; `ui/container.rs` seven values | Live Bagnon bank/bag check. |
| D06 | Bartender4 action/stance/pet bars | PARTIAL | `ui/secure.rs:923` `bartender4_secure_state_driver_surface`; `ui/action.rs`, `ui/shapeshift.rs`, `ui/pet.rs` | Live Bartender4 load, bar visibility, stance and drag. |
| D07 | Action slots 1–144 and dual-spec state 0/1/2 | PARTIAL | `app/spell/net.rs:4577` state-two test, `:4582` 144-cap test; `ActionButtonsPending` `:51` | Live spec switch and relog. |
| D08 | Account vs per-character keybindings and 18+18 macros | PARTIAL | `app/bindings/store.rs:158` diff round-trip test; `app/macros.rs`, `app/ui_macro/store.rs` | Relog two characters; one account binding, one character override, one macro per scope. |
| D09 | `ReloadUI`, SavedVariables, addon enable state | PARTIAL | `app/ui_script/addons.rs:3017` enable-state test, `:3147` saved-variables test; save order in `app/ui_script/lifecycle.rs` | Reload with Bagnon/Bartender saved variables, one disabled addon and a pending quest. |
| D10 | Pet, talent and stable inbound | PARTIAL | `app/ui_talent.rs:1003` talents test, `:1076` pet talent tab; `ui/wrath_natives.rs:6164` dual-spec/glyph test | Live spec switch and pet order. |
| D11 | Economy inbound: bank, trade, mail, auction | PARTIAL | `wire/gameplay/economy.rs:1019` `mail_list_reads_rows_bodies_and_attachments` (the earlier app-level test name is gone; the app mapper test is `app/lib.rs:616`); `app/lib.rs:685` trade extended test | Two-client receiver check: 12-attachment mail and a socketed trade. |
| D12 | Social inbound: party, who, friend, channel, guild | PARTIAL | `wire/gameplay/social.rs:1305` `party_member_stats_full_reads_every_defined_bit` (renamed from the 32-bit-HP test name); `app/ui_social/mod.rs:722` whois | Two-client party check. |
| D13 | LFG and battleground wire | PARTIAL | `ui/wrath_natives.rs:6293` LFG/vehicle state test, `:7055` `lfg_join_sends_from_the_lfd_frame`; `wire/gameplay/wrath_systems.rs` LFG readers | Two-client Dungeon Finder queue. |
| D14 | Calendar, rune and vehicle wire and natives | PARTIAL | `ui/wrath_natives.rs:7085` calendar test, `:7104` rune test, `:7124` vehicle test; 2026-12-09 calendar event detail/alerts owned: `app/wrath.rs` `WrathCalendarDetail` applies `SMSG_CALENDAR_SEND_EVENT` + invite/status/moderator/removed/updated alerts (bounded notice queue, scope clear), `app/ui_script/wrath_rune_calendar_feed.rs` projects the detail and fires the stock calendar signals, `ui/wrath_natives.rs` `CalendarGetEventInfo`/`CalendarEventGetNumInvites`/`CalendarEventGetInvite`/`CalendarEventGetInviteResponseTime` read it; 2026-12-10 month grid and action sends: `ui/wrath_natives.rs` `CalendarGetMonth`/`CalendarGetAbsMonth`/`CalendarSetMonth`/`CalendarSetAbsMonth`/`CalendarGetMonthNames`/`CalendarGetWeekdayNames`/`CalendarGetNumDayEvents`/`CalendarGetDayEvent`/`CalendarGetDayEventSequenceInfo`/`CalendarGetFirstPendingInvite`/`CalendarGetEventIndex`/`CalendarOpenEvent`/`CalendarCloseEvent` read the snapshot rows, and `CalendarEventSetStatus`/`CalendarEventSignUp` queue `CMSG_CALENDAR_EVENT_RSVP`/`_SIGNUP` (with `CalendarOpenEvent`'s `CMSG_CALENDAR_GET_EVENT`), projected by `app/ui_script/wrath_rune_calendar_feed.rs` (focused test, branch `fix/18-d14-calendar-month-grid`) | Live DK rune, calendar and vehicle verification; holiday/raid-reset grid rows, multi-day sequences, and the calendar event-editor natives (`CalendarAddEvent`/`UpdateEvent`/`RemoveEvent`/invite/moderator) remain open. |
| D15 | `wrath_natives.rs` real state vs stubs | PARTIAL | `ui/wrath_natives.rs:7146` rune/calendar/vehicle test, `:4694` real player/pet/title test; tracked achievements now real (`:4824`); 2026-12-09: `GetArenaTeam`/`GetNumArenaTeamMembers`/`GetArenaTeamRosterInfo`/`IsArenaTeamCaptain` read state projected from `SMSG_ARENA_TEAM_QUERY_RESPONSE`/`_ROSTER`/`_STATS` (`app/wrath_arena_team.rs`, `ui/wrath_arena_team.rs`); 2026-12-09: `SMSG_ARENA_TEAM_INVITE`/`_EVENT`/`_COMMAND_RESULT` projected as `ARENA_TEAM_INVITE_REQUEST`/`ARENA_TEAM_ROSTER_UPDATE`/`ARENA_TEAM_COMMAND_RESULT` notices (`ui_script/wrath_arena_team_feed.rs`); outbound `CMSG_ARENA_TEAM_*` verbs wired with `ArenaTeam*`/`AcceptArenaTeam`/`DeclineArenaTeam` natives (focused tests); 2026-12-10: `SMSG_ARENA_TEAM_COMMAND_RESULT`/`_EVENT` errors render as the stock `ERR_ARENA_TEAM_*` lines (`app/wrath_arena_team.rs` maps the reference switches, `app/wrath.rs` queues them into `UiErrorKeys`, `ui/messages/wrath.rs` carries the Wrath-only rows; focused tests, branch `fix/18-arena-team-command-result`) | Live `PVPFrame` behavior remains owner-run. |

### Corrections this pass makes to the older text

- The 2026-11-05 counts (25/3/4) predate the 2026-11-10 Wave 1/2 reconciliation of the same rows.
  The current answer is 0 WORKING, 31 PARTIAL, 1 BROKEN, 0 UNKNOWN.
- F03: `read_profile_sync` no longer exists anywhere under `crates/`; `open_profile_chain`
  (`benilla-assets/src/profile_source.rs:1055`) and `Profile::open` are the reader entry points.
- F06: the "possession empty" wording is stale; `GetPossessInfo` and `IsPossessBarVisible` are
  state-backed (`ui/wrath_natives.rs:3833`), and `build_wrath_talent_views` is now
  `build_pet_talent_views` (`app/ui_talent.rs:404`).
- F16/D03: Spellwright is retired, not merely unverified. `WM_FORGE3` and
  `wm_spellmaking_self_whisper_round_trip` are absent from the tree (grep, whole `crates/`).
- D11/D12: the app-level test names the 2026-11-05 table cites no longer exist; the covering
  tests moved into `benilla-protocol-wrath` and were renamed (`mail_list_reads_rows_bodies_and_attachments`,
  `party_member_stats_full_reads_every_defined_bit`). The rows still have focused coverage.
- F17: `History::export` is at `app/quest_trace.rs:7778`, not the older line the matrix implied.
- D15: tracked achievements have real state; `GetArenaTeam` is the one remaining named stub.

## Inventory family (R06)

Source-level package A (2026-11-05, stacked on `47cba738`): the typed Wrath inventory owner
(`crates/benilla-app/src/wrath_inventory.rs`) now carries 28 bank slots, seven bank bags, the
32-slot keyring and presence-aware item addresses; the donor projection remains 24/6/7 and is
never widened into occupied item offsets. Bank/bag consumers migrated at source: bank containers
and `GetContainerNumSlots(-1)=28`, bags 5..11, 7th purchase/full state, deposit/withdraw wire
39..66 and 67..73, bank-bag button band, `HasKey`, repair/cooldown scans,
`PLAYERBANKSLOTS_CHANGED`/`BAG_UPDATE`, `ui_bank`, `ui_items`, `ui_char`, `ui_merchant` and the
`benilla-ui` script ranges. The item payload tail (12 enchant slots, create-played-time, item text
by guid) is deferred as S3; the general `count_of`/`find_item`/action-bar walks remain donor and
are named in the RFC.

Evidence: SOURCE-OBSERVED only. Not compiled, not focused-checked, not receiver-verified, not
visible gameplay. Acceptance boxes stay unchecked. Runtime acceptance needs an owned character
with an item in bank slot 25 and a bag in bank bag slot 7 (seven purchased bank-bag slots); no
server/DB change was made. Contract and 18-row ledger:
[lossless Wrath inventory](../../../docs/architecture/rfc-lossless-wrath-inventory.md) and
[traceability](../../../docs/architecture/architecture-traceability.md).

## Wave 1/2 compatibility addendum — U1–U3, L2–L3 (2026-11-05, base `906a0812`)

This addendum is the audit result for packages U1–U3 and L2–L3. It appends to the historical R06
inventory above and does not replace it. Every row is **SOURCE-OBSERVED** unless a focused test is
named; no row is compiled, receiver-verified or visible gameplay. Addon files were read from the
actual install at `D:\WOW\world of warcraft 3.3.5a hd\Interface\AddOns`; hashes are the first 16
hex digits of SHA-256 and identify the file only, not a release decision. The `patch-z.mpq` copy of
`WMBridge` was not hashed, and no loose-vs-archive winner is inferred.

**Fixed L2/L3 denominator.** 17 F rows and 15 D rows from the release matrix = **32**. That
document was retired by `da654b846` and last existed at commit `838b03f89` as
`docs/architecture/release-matrix-2026-11-05.md`; its F/D row definitions survive only as this
ticket's diagnostic tables A–F, so this paragraph is the fixed denominator. Status: **WORKING 0 ·
PARTIAL 25 · BROKEN 3 · UNKNOWN 4**. This addendum's
family tables are diagnostic detail under those 32 rows, not extra denominator entries.

### A. Installed build inventory

|Addon|Actual file(s) and hash prefix|TOC / interface|Declared saved state|Required host contract|Status|
|---|---|---|---|---|---|
|WMBridge 0.1.0|`WMBridge\WMBridge.lua` 20,086 B `267ec1624f3f774e`; `.toc` `27e9145ae34dc08a`|`30300`; `## SavedVariables:` empty|none|`SendAddonMessage` CHANNEL-or-WHISPER (`transport=SELF_WHISPER` normalized on fallback), `GetChannelName` (confirmed only on `Wrath335`), channel join/remove, chat filters, `COMBAT_LOG_EVENT_UNFILTERED`, item/cursor/tooltip calls|PARTIAL · focused test (D01)|
|WM_Multiclass (interface 30300)|`WM_Multiclass.lua` 13,175 B `cc4b994ad01c2ab3`; `.toc` `80d96e18a4d28dcb`; `WM_SpellmakingV3.lua` 68,856 B `c6bdf814772a8f9e`|`30300`, no `## Version`; `SavedVariablesPerCharacter: WM_MulticlassSettings`|per character `WM_MulticlassSettings` (`spellwrightV3.draft`, `xpAnchor`)|`MulticlassRequest` returning `1`, `MulticlassPoll` returning one hex packet, `UnitClass`, `UnitPower`/`UnitPowerMax` runic, `GetSpellInfo`, `UIDropDownMenu_*`, secure action attributes|PARTIAL · focused test (D02)|
|WMQuestieCompat 0.1.0|`WMQuestieCompat.lua` 1,701 B `6edb2f3e7812161e`; `.toc` `0c167c0d7cc6a9b0`|`30300`; `OptionalDeps: Questie-335`|none|`ADDON_LOADED`/`PLAYER_LOGIN`, `Questie.Error`, `Questie.db.char.TrackedQuests`|PARTIAL · focused test (D04)|
|Questie-335 9.5.1|`Questie-335.toc` `1ce807739228ce81`; `Questie.lua` `9645d91e7e965dfd`|Seven TOCs; `Questie-335.toc` is `30300`, `Questie-WOTLKC.toc` is `30403` and is not the 3.3.5 selection|`QuestieConfig` account; `QuestieConfigCharacter` per character|stock quest-log/map APIs plus its own `QuestieCompat.C_Map`/`C_Timer`/`C_QuestLog` shims|PARTIAL · focused test (D04)|
|Bagnon 2.13.3|`Bagnon.toc` `835981e2b9ecab9a`; `main.lua` `c21f7a6b8be4e209`|`30300`; `SavedVariables: BagnonGlobalSettings`; `SavedVariablesPerCharacter: BagnonFrameSettings`|account and per character|`GetContainerItemInfo` 7 values, `GetContainerItemQuestInfo`, `GetItemInfo` 11 values, `GetItemQualityColor`, `GetContainerItemCooldown`|PARTIAL · focused test (D05)|
|Bartender4 4.4.2-2-g3b02ee4|`bartender4.toc` `a0b9187368da0c2a`|`30300`; `SavedVariables: Bartender4DB`|account (`Bartender4DB`)|`SecureHandlerStateTemplate`, `RegisterStateDriver`, `UnregisterStateDriver`, `WrapScript`, `GetActionInfo` 3 values, `GetShapeshiftFormInfo` 4 values, `GetPetActionInfo` 7 values|PARTIAL · focused test (D06)|

The Bartender4 directory also carries `changelog-bartender4-4.4.2-12-g94f3b58.txt`; that is a
different build's changelog, not the loaded TOC version. No version is inferred from file presence.

### B. Stock FrameXML/GlueXML surface these addons require

Return arity is the Wrath-mode contract; donor-mode divergences are called out. "Empty" means the
reference's zero-return or nil shape, not a fabricated success.

|API / widget method|Contract relied on|Host locator|Consumer|Status|
|---|---|---|---|---|
|`GetContainerItemInfo(bag, slot)`|texture, count, locked, quality, readable, lootable, link; empty/unknown = zero returns|`container.rs` 1244–1315|Bagnon `utility/itemSlotInfo.lua` 18; WMBridge stone|source matches (`bagnon_item_slot_info_reads_wrath_seven_tuple`)|
|`GetContainerItemQuestInfo(bag, slot)`|isQuestItem, questID, isActive|`container.rs` 1003|Bagnon `components/item.lua` 574|source matches|
|`GetContainerItemCooldown(bag, slot)`|start, duration, enable|`container.rs` 1177|Bagnon `utility/itemEvents.lua` 88/119/145|source matches|
|`GetContainerNumSlots(bag)`|number, 0 outside the range; Wrath accepts -2..11|`container.rs` 1116|Bagnon, bank|source matches|
|`GetItemInfo(item)`|name, link, quality, itemLevel, reqLevel, type, subType, stack, equipLoc, texture, sellPrice; unknown = zero returns|`item_stats/wrath.rs` 147–167|Bagnon `itemSlotInfo.lua` 22; ActionBar tooltips|source matches|
|`GetItemCount(item[, bank[, uses]])`|number, 0 on miss in Wrath 3.3.5|`item_stats/wrath.rs` 131–160|stock bags/Bagnon neighbors|source matches|
|`GetItemQualityColor(quality)`|r, g, b, hex|`item_stats.rs` 608|Bagnon `components/item.lua` 383/400|source matches|
|`GetActionInfo(slot)`|3.3.5 returns type, id, subType (3 values in `Wrath335`)|`action.rs` 408–445|Bartender4 `actionbutton.lua` 106 (`subtype` feeds `IsHelpfulSpell`); WM_SpellmakingV3 281|source matches|
|`GetActionCooldown(slot)`|start, duration, enabled|`action.rs` 735|Bartender4 action button|source matches|
|`GetActionTexture(slot)`|texture or nil|`action.rs` 375|Bartender4 `actionbutton.lua` 266|source matches|
|`IsUsableAction` / `IsActionInRange` / `ActionHasRange`|1/nil or boolean pairs as the reference pushes|`action.rs` 611/623/645|Bartender4 `actionbutton.lua` 25/228|source matches|
|`GetShapeshiftFormInfo(index)`|texture, name, active, castable; out of range four nils|`shapeshift.rs` 94–113|Bartender4 `stancebar.lua` 82/170|source matches|
|`GetPetActionInfo(index)`|name, subtext, texture, isToken, isActive, autocastAllowed, autocastEnabled; empty seven nils|`pet.rs` 475–492|Bartender4 `petbutton.lua` 96/200|source matches|
|`GetBindingKey(command)`|every bound key as a multi-return; none = zero returns|`keybind.rs` 581|Bartender4 `actionbutton.lua` 377–424|source matches|
|`GetQuestLogTitle(index)`|Wrath order title, level, tag, group, header, collapsed, complete, daily, questID; optional display-quest-id bool|`quest_log.rs` 1294–1408|Questie `QuestieCompat.GetQuestLogTitle` (Compat.lua 417–424)|source matches (`wm_questie_compat_suppresses_only_900000_plus_errors`)|
|`GetQuestLogLeaderBoard(i, quest)`|text, type, finished; missing = three nils|`quest_log.rs` 1472–1494|Questie `Compat.lua` 380|source matches|
|`GetNumQuestLogEntries()` / reward/choice/count getters|two counts; detail counts/rows|`quest_log.rs` 1301, 1554–1710|Questie quest log cache|source matches|
|`GetBuildInfo()`|version, build, date, toc|`client.rs` 137; `glue_core.rs` 886|Questie `QuestieCompat.Is335`|source matches|
|`GetSpellInfo(spell)`|host exposes 9 values: name, rank, icon, cost, channeled, powerType, castMs, minRange, maxRange|`wrath_spell.rs` 112–125|WM_SpellmakingV3 277–278 assumes at least 9; stock 3.3.5 expects 9|source matches|
|`SendAddonMessage(prefix, message, distribution, target)`|WHISPER admitted, normalizes `WMBridge` fallback `transport=SELF_WHISPER`, and chunks oversized `WM_FORGE3` whispers into `<=150`-byte `DATA|` frames within the 255-byte server cap|`addon_message.rs` 90–165|WMBridge 135–159; WM_SpellmakingV3 36|source matches (`wm_spellmaking_self_whisper_round_trip`)|
|`GetChannelName(nameOrIndex)`|id, name or nil, instance; requires confirmed slot on `Wrath335`|`channel.rs` 340–374|WMBridge `ensureChannel`|source matches|
|`CreateFrame(kind, name, parent, template)`|admits `SecureHandlerBaseTemplate`, `SecureHandlerClickTemplate`, `SecureHandlerStateTemplate`|`secure.rs` 54–78|Bartender4 secure bars|source matches (bounded non-executing)|
|`RegisterStateDriver` / `UnregisterStateDriver` / `WrapScript`|bounded non-executing secure state-driver globals and frame method|`secure.rs` 80–215|Bartender4 `bar.lua` 133/407/467, `bartender4.lua` 179–199, `actionbutton.lua` 88/97|source matches (bounded non-executing)|
|`hooksecurefunc`|post-hook a global or method|`posthook.rs` 29|WMBridge 465/476; WM_SpellmakingV3 290–305|source matches|
|`UIDropDownMenu_*`|stock FrameXML template and functions|shipped FrameXML, not a Rust native|WM_Multiclass 30–38|not runtime-verified|

GlueXML-specific dependencies checked: `multiclass_glue.lua` uses `GetCharacterInfo` and
`CharacterSelect.selectedIndex` (`glue_select.rs` 560/568); `QuestieCompat.Is335` uses
`GetBuildInfo`; both exist. `WM_Multiclass` world and glue requests are bound via `MulticlassRequest`
and `MulticlassPoll` (`wrath_multiclass_request_matches_installed_addon_contract`).

Generic widget methods used by Bagnon and Bartender4 (`SetBackdrop`, `SetBackdropColor`, `SetMovable`,
`StartMoving`/`StopMovingOrSizing`, `StartSizing`, `SetResizable`, `SetHitRectInsets`,
`SetClampedToScreen`, `SetToplevel`, `SetUserPlaced`, `CreateTexture`/`CreateFontString`,
`SetTexCoord`, `SetJustifyH`/`SetJustifyV`, `SetShadowColor`/`SetShadowOffset`) are implemented in
`object/frame_state.rs`, `object/movable.rs`, `object/toplevel.rs` and `region/text.rs`; this audit
did not re-verify every call. `UIPanelButtonTemplate` and `ActionBarButtonTemplate` ship in the XML
(`ui_script/action_bar_tests.rs` 1596–1657). The blocking gaps are semantic and secure, not method
absence.

### C. Action slots, pages, bindings, macros and reload state

|Behavior|Producer / writer|Host locator|Test or missing test|Status|
|---|---|---|---|---|
|Action slots 1..144|`SMSG_ACTION_BUTTONS` parse `gameplay.rs` 2172, decode 3591–3609; tap cap `wrath.rs` 5384|`spell/net.rs` 717–748 replaces the map on state 1|`spell::net::tests::wrath_action_buttons_144_cap`|PARTIAL|
|Dual-spec state 0/1/2|12340 `Player_C.cpp` 4084–4124: state 0 snapshots into `ActionButtonsPending::held`, state 1 applies and clears `pending`, state 2 marks `pending` without clearing live slots|`spell/net.rs` 706–748 (`ActionButtonsPending`); `wrath.rs` 3717–3739|`spell::net::tests::wrath_action_buttons_state_two_keeps_the_bar`|PARTIAL (source + unit-tested; no spec-switch live run)|
|Page switching|`CURRENT_ACTIONBAR_PAGE` FrameXML-local; `ChangeActionBarPage` fires event (`action.rs` 554–584)|no server packet|stock action-bar tests `ui_script/action_bar_tests.rs`|source matches|
|Bar visibility toggles|`SetActionBarToggles` sends `CMSG_SET_ACTIONBAR_TOGGLES`; getter reads server byte|`action_bar_toggles.rs` 44–86|`set_action_bar_toggles` tests|source matches|
|Per-character keybindings|account diff then `<Realm>-<Char>.txt`; character file presence activates set 2|`bindings.rs` 245–276; `bindings/store.rs` 36–96|`bindings::store::tests::the_diff_round_trips_and_defaults_stay_silent`; `...resolve_steals_across_commands...`|PARTIAL (no relog run)|
|Macros, account vs character|18 account + 18 character; character ids rebased by `0x1000000`|`macros.rs` 7–28, 152–164; `ui_macro/store.rs` 62|`ui_macro::tests` scope tests|PARTIAL (no relog run)|
|`ReloadUI` persistence|save layout, saved variables, addon variables and enable state before VM close|`lifecycle.rs` 1003–1018, 1163+; `addons.rs` 604–731|`ui_script::addons::tests::the_enable_state_round_trips_through_the_file`; `an_addons_saved_variables_survive_the_session`|PARTIAL (no reload run)|
|Addon enable/disable state|per-character `AddOns.txt` hash; realm agreement fallback; TOC `## DefaultState`|`addons.rs` 604–716|same enable-state test|PARTIAL (no relog run)|

### D. Wave 1/2 inbound seams: real consumer, donor projection, or no owner

|Seam|Parse / decode|App translation|Real app/UI consumer|Donor projection or loss|No state owner|Test or missing test|
|---|---|---|---|---|---|---|
|Pet spells/mode/feedback/sounds|`gameplay.rs` 2233–2241; `pet_talent.rs`|`wrath.rs` 4239–4295|`ui_pet/net.rs` 53/80/91/326–411 (`PetBar::pet_guids`, `pet_spell_learned`, `pet_spell_removed`)|stable list synthesizes slots and loyalty 0|none|`pet_talent.rs::tests::pet_spells_reads_family_bar_spells_and_32_bit_cooldown`; `ui_pet/net.rs::tests::pet_guids_and_learned_removed_spells_reach_the_pet_bar`; `wrath_pet_order_reaches_handle_pet_action`|
|Talent info/reset|`gameplay.rs` 2252–2254; `pet_talent.rs`|`wrath.rs` 4296–4331|`ui_talent.rs` (`WrathTalentState`, `build_wrath_talent_groups`, `build_pet_talent_views`, `set_wrath_talents`); `talent.rs` (`isPet` & multi-group support)|none; dual-spec groups, pet talent tab, and glyph sockets projected to Lua|none|`pet_talent.rs::tests::player_talents_info_reads_every_field`; `ui_talent::tests::talents_info_updates_the_talent_window`; `ui_talent::tests::pet_talent_tab`; `wrath_dual_spec_talents_and_glyph_sockets_read_groups`|
|Stable|`gameplay.rs` 2248–2251|`wrath.rs` 4332–4367|`ui_stable/net.rs` 26/46|12340 list has no loyalty column, filled 0|none for list/result; stable swap and purchase display unverified|`pet_talent.rs::tests::stable_list_reads_current_and_stabled_rows`; `ui_stable/mod.rs::a_refused_stabled_pet_is_asked_at_the_next_list_never_by_a_frame`|
|Trade/mail/auction|`gameplay.rs` 2266–2299; `economy.rs`|`wrath.rs` 5076–5149|`ui_trade/net.rs` 58; `ui_mail/net.rs` 54/110/131; `ui_auction/net.rs` 448|none; all 12 mail attachments, inline body, `trade_id`, and `socket_enchant` preserved|none|`economy::tests::wrath_mail_list_preserves_all_attachments_and_inline_body`; `economy::tests::wrath_trade_extended_preserves_trade_id_and_socket_enchants`|
|Party/social/guild|`gameplay.rs` 2300–2346; `social.rs`|`wrath.rs` 4493, 4709–4772|`ui_party/net.rs` 110; `ui_social/mod.rs` 722 (`WhoisText`); `ui_guild/mod.rs` 707–754; `ui_chat/net.rs` 90|none; 32-bit HP/pet HP, 64 aura slots, `vehicle_seat`, and 12340 LFG role bits preserved|none|`social::tests::wrath_party_stats_preserves_32bit_hp_64_aura_slots_and_vehicle_seat`; `social::tests::wrath_group_list_packs_subgroup_and_assistant_flags_for_self_and_members`|
|LFG / battleground|`gameplay.rs` 2347–2365; `wrath_systems.rs` 182–602|`wrath.rs` (`LfgJoinResult`, `LfgQueueStatus`, `LfgUpdatePlayer`, `LfgUpdateParty`, `LfgProposalUpdate`, `wrath_battlefield_status`, `wrath_pvp_log_data`)|`ui_script/wrath_rune_calendar_feed.rs`; `wrath_natives.rs`|none|none|`wrath_natives.rs::tests::lfg_join_sends_from_the_lfd_frame`; `wrath_natives.rs::tests::wrath_lfg_and_vehicle_natives_read_server_state_and_emit_scoped_commands`|
|Calendar / rune / vehicle|`gameplay.rs` 2366–2374; `wrath_systems.rs` 860–1391|`wrath.rs` (`WrathFeedEvent::RuneState`/`RuneConvert`/`RunePower`/`Calendar`/`CalendarCommandResult`, `vehicle_guid`)|`ui_script/wrath_rune_calendar_feed.rs`; `wrath_natives.rs`|none|none|`wrath_natives.rs::tests::calendar_get_calendar_refreshes_native_date_and_invites`; `wrath_natives.rs::tests::rune_frame_reads_resync_state`; `wrath_natives.rs::tests::vehicle_exit_uses_the_seat_transport`|

`SessionEvent` producer additions in this workstream: `PetSpellLearned`/`PetSpellRemoved`/
`PetGuids`/`TalentInfo`/`TalentsInvoluntarilyReset` ([events.rs] 627–645), `WhoisText` (1149), and
the widened `AuctionHello { enabled }` (1225). `PetLearnedSpell` is a wrath-gameplay spelling mapped
to `PetSpellLearned` at `wrath.rs` 4290. Calendar, rune, LFG, and vehicle events travel
`WrathFeedEvent` into `WrathWorldView` and `ui_script/wrath_rune_calendar_feed.rs`.

### E. Decoded records and state owners (resolved)

|Decoded record|Decoder locator|State owner & consumer|Focused test|
|---|---|---|---|
|LFG join result / queue status / player+party update / proposal|`wrath_systems.rs` 268–560|`WrathWorldView` + `WrathLfgState` in `wrath_rune_calendar_feed.rs` and `wrath_natives.rs`|`lfg_join_sends_from_the_lfd_frame`; `wrath_lfg_and_vehicle_natives_read_server_state_and_emit_scoped_commands`|
|Battleground status / PvP log|`wrath_systems.rs` 620–859|`wrath.rs::wrath_battlefield_status` and `wrath_pvp_log_data`|`battlefield_status_queued_arm`|
|Vehicle seat/exit|`wrath_systems.rs` 1259–1391|`WrathWorldView::vehicle_guid` + `WrathScopedCommand::Vehicle*` in `wrath_natives.rs`|`vehicle_exit_uses_the_seat_transport`|
|Pet talent tab UI & glyph sockets|`pet_talent.rs` `read_talents_info`; `ui_talent.rs` `WrathTalentState`|`WrathTalentUiState` (`pet_tabs`, `pet_talent_views`, `groups`) in `talent.rs`|`pet_talent_tab`; `wrath_dual_spec_talents_and_glyph_sockets_read_groups`|
|Mail multi-attachment|`economy.rs` mail reader; `wrath.rs` 5076|`MailListEntry::attachments` (12 slots) and `inline_body` in `ui_mail/net.rs`|`wrath_mail_list_preserves_all_attachments_and_inline_body`|
|Trade socket enchant and 3.3.5 trade id|`economy.rs` trade reader; `wrath.rs` 5047|`TradeItem::socket_enchant` and `TradeStatusExtended::trade_id` in `ui_trade/net.rs`|`wrath_trade_extended_preserves_trade_id_and_socket_enchants`|

### F. `wrath_natives.rs`: real state versus stubs

Real, state-backed at source: `GetNumTitles`/`GetCurrentTitle`/`IsTitleKnown`/`GetTitleName`
(304–356), `GetCombatRating` (367–383), `IsPetAttackAction` (392–415), `UnitIsAFK`/`UnitIsDND`
(417–443), LFG aura predicates and cooldown expirations (918–936), `GetAvailableRoles` (941–961),
`GetModifiedClick`/`IsModifiedClick` (239–274), `GetExpansionLevel`/`GetAccountExpansionLevel`
(741–752), `CanExitVehicle`/`VehicleExit`/`VehiclePrevSeat`/`VehicleNextSeat`/`UnitSwitchToVehicleSeat`,
`GetLFGQueuedList`/`GetLFGProposal`/`GetLFGProposalMember`/`GetLFGInfoServer`/`GetLFGQueueStats`/`IsPartyLFG`/`GetLFGRoles`/`SetLFGRoles`/`SetLFGComment`/`SetLFGDungeon`/`ClearAllLFGDungeons`/`JoinLFG`/`LeaveLFG`/`AcceptProposal`/`RejectProposal`,
`CalendarGetDate`/`CalendarGetNumPendingInvites`/`OpenCalendar`, `GetRuneType`/`GetRuneCooldown`/`GetRuneCount`,
`GetTotemInfo`/`GetTotemTimeLeft`/`DestroyTotem`, `GetMultiCastBarOffset`/`SetMultiCastSpell`/`GetMultiCastTotemSpells`,
`GetPossessInfo`/`IsPossessBarVisible`, `GetMirrorTimerInfo`/`GetMirrorTimerProgress`, `GetQuestLink`,
`GetHonorCurrency`/`GetArenaCurrency`, `GetNumBattlegroundTypes`/`GetBattlegroundInfo`,
`GetWorldPVPQueueStatus`, `GetNumArenaOpponents`, `IsActiveBattlefieldArena`,
and `GetComboPoints([unit [, target]])`.

Remaining empty-shape stubs (not required by Northshire alpha route): `GetArenaTeam` (nil + 21 zeros until arena-team roster packets are decoded), `GetTrackedAchievements`/`GetNumTrackedAchievements` (empty until achievement tracker state is wired).

### G. Dependency-ordered next slices

1. **U4 contract repair (D02)** — make `MulticlassRequest` return `1` and enqueue the caller's own
   serial/args; make `MulticlassPoll` return one bounded `WMC1` hex packet or nil. Add the
   installed-addon contract test before any WMC1 receiver work.
2. **U1 load-blocker surface (D06)** — implement or explicitly reject `SecureHandlerStateTemplate`,
   `RegisterStateDriver`/`UnregisterStateDriver` and `WrapScript`; then load Bartender4 alone.
3. **U2 transport truth (D01)** — emit `COMBAT_LOG_EVENT_UNFILTERED` in Wrath mode, report the
   actual WMBridge transport in HELLO, and receiver-check HELLO/KILL/TOWM.
4. **Pet/talent state owners (D10)** — feed `TalentInfo`/`PetGuids` into the talent/pet UI and add
   the pet talent tab; then owner-driven pet order and stable swap.
5. **Economy state widening (D11)** — extend `MailListEntry` and `TradeStatusExtended`, render all
   attachments/body and the three socket words; receiver-check with a second character.
6. **Social widening (D12)** — add the whois text consumer and widen party HP/aura fields; keep the
   donor structs' nil semantics elsewhere.
7. **Action-state correctness (D07)** — retain `SMSG_ACTION_BUTTONS` state, ignore state 2 payload,
   apply only state 1, and cap at 144; then the spec-switch gate.
8. **LFG/calendar/rune/vehicle owners (D13/D14)** — start with LFG join + proposal because it uses
   the real 3.3.5 queue and has a two-client acceptance gate; calendar and rune follow; vehicle
   last because it has no inbound decoder yet.

**Verification gaps in this audit.** The AzerothCore handler bodies under
`D:/WOW/WM_BridgeLab/src/azerothcore/src/server/game/Handlers` were not re-read; the handler names
above come from the existing matrix. WM `MulticlassProtocol.h`/`MulticlassTransport.cpp` were not
re-read; the addon-side expectations were read directly. The `patch-z.mpq` WMBridge copy was not
hashed or extracted. No Cargo, rustc, client, server or database command was run.

## 2026-11-29 current-checkpoint reconciliation

The historical rows above remain dated audit evidence. The current branch has since closed several
rows that those entries still describe as missing or unsupported. This checkpoint is the current
source identity for those behaviors; runtime and receiver acceptance remain separate.

| Area | Current source status | Evidence |
|---|---|---|
| WM_Multiclass WMC1 request/poll contract (U4/D02) | SOURCE-OBSERVED + focused contract tests | `crates/benilla-ui/src/script/wrath_natives.rs` queues validated six-argument requests and returns one bounded hex reply or nil; `wrath_multiclass_request_matches_installed_addon_contract` |
| Secure handler load surface (U1/D06) | SOURCE-OBSERVED + focused tests | `crates/benilla-ui/src/script/secure.rs` admits the secure templates, validates and stores state drivers, and bounds `WrapScript`; execution is intentionally non-executing and live Bartender loading remains open |
| Tracked achievements | SOURCE-OBSERVED + focused tests | `crates/benilla-ui/src/script/achievements.rs` owns `tracked` IDs and implements `GetTrackedAchievements`, `GetNumTrackedAchievements`, `IsTrackedAchievement`, `AddTrackedAchievement`, and `RemoveTrackedAchievement` |
| Wrath combat-log producers | SOURCE-OBSERVED + focused tests | `crates/benilla-app/src/ui_script/wrath_combat_log_feed.rs` feeds party kills, swings, spell damage/misses, heals, energize, periodic, execute, dispel and related rows; `CombatLogState` retains and filters unfiltered tuples |
| Player/target aura `RAID` filtering | SOURCE-OBSERVED + focused test | `crates/benilla-app/src/ui_aura.rs` owns `RaidFilter`; `crates/benilla-app/src/ui_script/wrath_queries.rs` projects the verdict; `crates/benilla-ui/src/script/wrath_aura.rs` accepts and applies `RAID` |
| Wrath title names | SOURCE-OBSERVED + focused tests | `QuestTitleNames` and the `GetTitleName` projection use localized male/female `CharTitles.dbc` formats with opposite-gender fallback and missing-ID nil behavior |
| Item tooltip comparison and random suffixes | SOURCE-OBSERVED + focused tests | `SetHyperlinkCompareItem` is implemented in `crates/benilla-ui/src/script/tooltip_item/compare.rs`; `RandomProperties` and the Wrath item-link path preserve negative suffix IDs and scale suffix enchant lines. Source inspection found no caller-backed line-law or suffix mismatch; live rendering remains open. |
| Wrath paper-doll combat stats | SOURCE-OBSERVED + focused tests | `crates/benilla-app/src/ui_char.rs` now carries the decoded `PLAYER_EXPERTISE`, `PLAYER_OFFHAND_EXPERTISE`, `PLAYER_SHIELD_BLOCK`, `PLAYER_RANGED_CRIT_PERCENTAGE`, and `PLAYER_SPELL_CRIT_PERCENTAGE1..7` words into `UnitCombatStats`; `crates/benilla-ui/src/script/wrath_natives.rs` projects `GetExpertise`, `GetExpertisePercent`, `GetShieldBlock`, `GetRangedCritChance`, and `GetSpellCritChance`. Focused binding assertions cover values, arities, and school bounds. Implementation: `51ecd76bd`. Runtime rendering remains open. |

The remaining source gap explicitly identified by the current code is `GetArenaTeam`: its empty
shape is intentional until arena-team roster packets and a state owner exist. It is deferred as a
separate protocol/state-owner slice, not counted as an already-working feature. Live checks for
Bartender loading, combat-log stock-frame rendering, aura frames, paper-doll rendering, and all
reconnect/session scenarios remain UNKNOWN until an authorized owner run.



## 2026-11-20 stock-area inventory (OpenCode swarm)

Four workers surveyed one stock UI area each from `origin/main` at `8b7a42fd`. Every row is
SOURCE-OBSERVED or names one focused test; no Cargo, client, server or database command was run.
The installed 3.3.5 `Interface` folder has no loose FrameXML, so the conventional stock file names
are used. Rows already in the tables above are not repeated.

### Bags, bank, merchant, trade, mail, auction

| Stock feature | Status | Evidence | File or "missing" | What our host/consumer does |
|---|---|---|---|---|
| Backpack and equipped bag windows (ContainerFrame) | PARTIAL | focused test: bag_tests::backpack_toggle_plays_open_and_close_kits | crates/benilla-ui/src/script/container.rs (ContainerState, set_container); stock: ContainerFrame.xml | UiScript model stores per-bag snapshots; B/Shift-B toggles backpack/all bags; item-push updates land in the owning bag icon |
| Bag bar buttons and open-state lighting | PARTIAL | focused test: bag_tests::bag_bar_buttons_light_while_their_bag_is_open | crates/benilla-ui/src/script/container.rs (bag bar); stock: ContainerFrame.xml | Bag-bar buttons track open state, name themselves on hover, and drive equipped-bag windows |
| Item slot interactions (pickup, split, use, cooldown) | PARTIAL | focused test: bag_tests::drag_across_two_slots_queues_the_same_move_a_click_pickup_would | crates/benilla-ui/src/script/container.rs (pickup_container_item, queue_split, take_container_uses); stock: ContainerFrame.xml | Pickup/split/use queue UseContainerItem/SplitItem calls; slot cooldowns sweep from XML; gift-wrap arming locks paper and sets cast cursor |
| Keyring (32 slots) and HasKey gating | PARTIAL | focused test: bag_tests::the_keyring_button_opens_a_keyring_window | crates/benilla-ui/src/script/container.rs (set_has_key, keyring surface); stock: ContainerFrame.xml | HasKey-driven keyring button on the bar; first key shows it; hovered keys tooltip through their inventory slot; dropped keys file themselves |
| Bank frame and 28 bank slots (-1) | PARTIAL | focused test: bank_tests::item_slot_paints_from_container_minus_one_and_repaints_on_playerbankslots_changed | crates/benilla-ui/src/script/bank.rs (set_bank) + crates/benilla-app/src/ui_bank/mod.rs,net.rs; stock: BankFrame.xml | SMSG_SHOW_BANK opens bank; container -1 paints 28 slots; repaints on PLAYERBANKSLOTS_CHANGED; close queues close and popouts |
| Bank bags and slot purchase flow | PARTIAL | focused test: bank_tests::purchase_flow_shows_popup_queues_the_intent_and_the_row_hides_when_full | crates/benilla-ui/src/script/bank.rs (BankCall::Purchase) + crates/benilla-app/src/ui_bank; stock: BankFrame.xml | Bags 5..11, bank-bag button band tints by purchase count, purchase popup queues CMSG_BUY_BANK_SLOT, row hides when full |
| Merchant buy/sell/buyback/repair | PARTIAL | focused test: merchant_tests::merchant_tabs_drive_buyback_page_and_repair_pair | crates/benilla-ui/src/script/merchant.rs + crates/benilla-app/src/ui_merchant/mod.rs,net.rs; stock: MerchantFrame.xml | Vendor inventory opens all equipped bags; buy/sell/buyback pages and repair tab; stock counts update on SMSG_BUY_ITEM |
| Merchant hover, sell price and buy cursor | PARTIAL | focused test: merchant_tests::shipped_merchant_frame_arms_the_buy_cursor_on_hover | crates/benilla-ui/src/script/merchant.rs + container.rs (UiCursorMode::Buy/UnableBuy); stock: MerchantFrame.xml | Hover scopes highlight and anchors item tooltip; arms buy/unable-buy cursor; ctrl/shift preview and post without buying |
| Trade window and offers/gold | PARTIAL | focused test: `ui_trade::tests::the_trade_verbs_send_inside_their_calls`; `economy_tests::shipped_trade_frame_paints_both_offers_and_the_accept_state`; `economy_tests::wrath_trade_mail_and_auction_ui_contracts_run_without_mpq` | crates/benilla-ui/src/script/trade.rs + crates/benilla-app/src/ui_trade; stock: TradeFrame.xml | Trade status/extended state drives open/accept/close; slot clicks, money edits and accepts send inside their calls; trade id and socket enchants preserved |
| Mail inbox, read, send and attachments | PARTIAL | focused test: `ui_mail::verb_tests::each_mail_verb_is_on_the_wire_before_the_next_line`; `economy_tests::shipped_mail_frame_opens_a_letter_with_its_attachments`; `economy_tests::shipped_mail_send_tab_attaches_and_sends_through_the_frame`; `economy_tests::wrath_trade_mail_and_auction_ui_contracts_run_without_mpq` | crates/benilla-ui/src/script/mail.rs + crates/benilla-app/src/ui_mail; stock: MailFrame.xml | Mail list/send/result/item-text handlers; all 12 attachments, inline body, checked COD/return flags; inbox/send verbs send in call order |
| Auction house browse/bid/buyout/post | PARTIAL | focused test: `ui_auction::verb_tests::a_bid_refuses_or_sends_inside_the_call`; `economy_tests::shipped_auction_browse_frame_paints_and_selects_rows`; `economy_tests::shipped_auction_bidder_and_owner_tabs_paint_their_lists`; `auction_tests::the_auction_sell_button_paints_the_attached_item_in_place`; `economy_tests::wrath_trade_mail_and_auction_ui_contracts_run_without_mpq` | crates/benilla-ui/src/script/auction.rs + crates/benilla-app/src/ui_auction; stock: AuctionFrame.xml | Hello/list/owner/bidder handlers, house lane; browse/owner/bidder pages sort and patch rows; bid refusal and money checks |
| Trainer window | PARTIAL | focused test: trainer_tests::shipped_trainer_frame_drives_end_to_end | crates/benilla-app/src/ui_trainer/mod.rs,net.rs + crates/benilla-ui script; stock: ClassTrainerFrame.xml | Trainer show/update, service list collapse/filter, learn spell, buy succeeded logging; saved filter state |
| Craft/tradeskill window | PARTIAL | focused test: ui_tradeskill::tests::law_c_paints_the_created_items_icon | crates/benilla-app/src/ui_tradeskill.rs + crates/benilla-ui/src/script/craft.rs; stock: TradeSkillFrame.xml | TradeSkill show/update, recipe list, skill rank with permanent bonus, create-item icon resolution |
| Item tooltip (GameTooltip item) | PARTIAL | focused test: tooltip_compare_tests::doll_hover_renders_the_live_instance | crates/benilla-ui/src/script/tooltip_*.rs + crates/benilla-app/src/ui_unit/tooltip_facts.rs; stock: GameTooltip.xml | Wrath GetItemInfo 11 values, quality color, link identity, compare plates, repair cost and hover anchors |
| Cursor modes for items and containers | PARTIAL | focused test: bag_tests::vendor_bag_hover_shows_sell_price_and_arms_the_pouch_cursor | crates/benilla-ui/src/script/container.rs (UiCursorMode, custom_cursor, take_cursor_write); stock: Cursor.xml | Buy/unable-buy/inspect/point/cast/attack/custom modes; custom 32x32 texture load; reset preserves armed spell cursor |
| Money frame and purse display | PARTIAL | focused test: money_frame_tests::a_money_frame_loads_as_the_player_purse_and_splits_the_denominations | crates/benilla-ui/src/script/cursor/money.rs + money_frame tests; stock: MoneyFrame.xml | Purse splits across copper/silver/gold buttons; seven money types; color and collapse handling |

Smallest missing rows:
- Bank slot 25+ and seventh bank-bag runtime proof is unverified: no receiver check for the 28-slot/7-bag widening (crates/benilla-app/src/wrath_inventory.rs, ui_bank/net.rs).
- Trade/mail/auction live two-character verification remains open (app-level `ui_script` coverage now exists in `economy_tests.rs` and `auction_tests.rs` for Trade, Mail Inbox/Send, Auction Browse/Bids/Owner/Sell, and MPQ-free Wrath economy contracts).
- Item tooltip line-law and negative-suffix scaling remain incomplete for native item links (crates/benilla-app/src/ui_unit/tooltip_facts.rs, item_stats).

### Action bars, spellbook, talents, macros, key bindings

| Stock feature | Status | Evidence | File or "missing" | What our host/consumer does |
|---|---|---|---|---|
| Action button drag/drop and cursor placement | PARTIAL | `ui_script/action_bar_tests.rs` (`shipped_action_bar_drives_end_to_end`) | `crates/benilla-ui/src/script/cursor/bar.rs` (stock: `ActionBarFrame.xml`) | Pushes action slot payloads, accepts drops onto bar slots, clears cursor on dangling macros, and feeds `ActionButton.lua`. |
| Action button state flags (usable, range, cooldown, equipped, auto-repeat, attack) | PARTIAL | `ui_script/action_bar_tests.rs`; `action.rs` unit tests | `crates/benilla-ui/src/script/action.rs` (stock: `ActionBarFrame.xml`) | Computes and exposes `IsUsableAction`, `IsActionInRange`, `ActionHasRange`, `IsCurrentAction`, `IsAutoRepeatAction`, `IsAttackAction`, `IsEquippedAction`. |
| Bonus action bars (bottom-left/right) and layout | PARTIAL | `ui_script/multibar_stance_tests.rs` (`the_bonus_action_bar_exists_hidden_and_takes_layout_calls`) | `crates/benilla-ui/src/script/action.rs` (stock: `ActionBarFrame.xml`) | Keeps the bonus bars present but hidden, applies bar toggles and layout calls from `MultiBarBottomLeft/Right`. |
| Stance bar (shapeshift forms) | PARTIAL | `ui_script/multibar_stance_tests.rs` | `crates/benilla-ui/src/script/shapeshift.rs` (stock: `ActionBarFrame.xml`) | Exposes `GetNumShapeshiftForms`, `GetShapeshiftFormInfo`, cooldown and `CastShapeshiftForm` for the stance buttons. |
| Pet action bar | PARTIAL | `ui_script/pet_bar_tests.rs` (`shift_clicking_a_pet_button_picks_it_up_rather_than_casting`); `ui_pet/net.rs` tests | `crates/benilla-ui/src/script/pet.rs` (stock: `PetActionBarFrame.xml`) | Feeds pet actions, autocast flags, cooldowns and drag/pickup for `PetActionButton`. |
| Possession bar (mind control/charm) | PARTIAL | `wrath_natives.rs` (`wrath_multicast_totem_flyout_and_possess_and_mirror_and_quest_link`); `death/mod.rs` (`possess_bar`) | `crates/benilla-ui/src/script/wrath_natives.rs` / `crates/benilla-app/src/death/mod.rs` / `crates/benilla-app/src/ui_pet/bar.rs` (stock: `PossessBarFrame.xml`) | Projects `UNIT_FIELD_CHARM` into `DeathUiState::possess_bar`, fires `UPDATE_BONUS_ACTIONBAR` and `UPDATE_POSSESS_BAR`, exposes `IsPossessBarVisible()` (`0x005A8820`) and `GetPossessInfo(index)` (`0x005DD4E0`) from `model.pet_bar.slots`. |
| Multi-cast/totem bar | PARTIAL | `wrath_natives.rs` (`wrath_totem_and_multicast_natives_project_created_totems_and_destroy_requests`, `wrath_multicast_totem_flyout_and_possess_and_mirror_and_quest_link`); `wrath.rs` (`totem_created_and_entity_destroy_update_world_view_slots`); `wrath_systems.rs` (`totem_created_and_destroyed_round_trip_wire_layout`) | `crates/benilla-ui/src/script/action.rs` / `wrath_natives.rs` / `crates/benilla-app/src/ui_script/wrath_rune_calendar_feed.rs` / `crates/benilla-app/src/ui_spellbook.rs` (stock: `MultiCastActionBarFrame.xml`, `TotemFrame.xml`) | Decodes `SMSG_TOTEM_CREATED` (`0x3C4`), clears despawned totem GUIDs, projects active slots with `PLAYER_TOTEM_UPDATE`, sends `CMSG_TOTEM_DESTROYED` (`0x414`) from `DestroyTotem`, returns `GetMultiCastBarOffset() == 6`, and populates `SetMultiCastSpell` and `GetMultiCastTotemSpells(slot)` from `Spell.dbc` `RequiredTotemCategoryID` (`TotemCategory.dbc`). |
| Player spellbook (tabs, slots, highest rank, cooldown) | PARTIAL | `ui_script/spellbook_tests.rs` (`shipped_spellbook_drives_end_to_end`, `shipped_spellbook_shows_the_cooldown_pie`); `wrath_ui_slice_tests.rs` (`stock_wrath_spellbook_maps_displayed_ranks_to_known_slots`) | `crates/benilla-app/src/ui_spellbook.rs` + `crates/benilla-ui/src/script/spellbook.rs` (stock: `SpellBookFrame.xml`) | Builds tabs from `SkillLine.dbc`, sorts spells, feeds cooldown triples and fires `SPELLS_CHANGED`/`LEARNED_SPELL_IN_TAB`. |
| Pet spellbook | PARTIAL | `ui_pet/net.rs` tests (`pet_guids_and_learned_removed_spells_reach_the_pet_bar`) | `crates/benilla-ui/src/script/spellbook.rs` (`PetBookState`) (stock: `SpellBookFrame.xml`) | Maintains a separate pet slot list with packed words, autocast bits and pet-specific casts. |
| Spell targeting cursor | PARTIAL | `spellbook.rs` tests (`spell_is_targeting_answers_one_or_nil`) | `crates/benilla-ui/src/script/spellbook.rs` (stock: `SpellBookFrame.xml`) | Tracks `spell_targeting`, supports `SpellIsTargeting`, `SpellStopTargeting` and ESC-chain integration. |
| Spell tooltips (incl. talent refs) | PARTIAL | `benilla-ui/src/script/tests/tooltip_spell.rs` (`spellbook_hover_renders_the_verified_shape`) | `crates/benilla-ui/src/script/tooltip_spell.rs` (stock: `GameTooltip` spell template) | Renders spell/aura hover text, reagent and requirement lines, and talent-driven spell changes. |
| Casting bar (cast/channel) | PARTIAL | `ui_script/cast_tests.rs` (`cast_fills_then_completes_green_and_fades`, `the_casting_bar_publishes_its_status_bar_alias`) | `crates/benilla-app/src/ui_cast.rs` + `crates/benilla-ui/src/script/wrath_spell.rs` (stock: `CastingBarFrame.xml`) | Publishes cast/channel status, timers, failure state and status-bar alias for `CastingBarFrame.lua`. |
| Talent frame (tabs, points, learn) | PARTIAL | `ui_talent.rs` tests (`talents_info_updates_the_talent_window`); `talent_frame.rs` (`an_unavailable_talent_reaches_the_renderer_desaturated`) | `crates/benilla-app/src/ui_talent.rs` + `crates/benilla-ui/src/script/talent.rs` (stock: `Blizzard_TalentUI`) | Feeds talent tabs, ranks, prereqs, point counts and learn/preview calls. |
| Dual spec and talent groups | PARTIAL | `wrath_natives.rs` tests (`wrath_dual_spec_talents_and_glyph_sockets_read_groups`) | `crates/benilla-ui/src/script/talent.rs` + `ui_talent.rs` (stock: `Blizzard_TalentUI`) | Exposes `GetNumTalentGroups`, `GetActiveTalentGroup`, `SetActiveTalentGroup`, preview points and group state. |
| Pet talents | PARTIAL | `ui_talent.rs` tests (`pet_talent_tab`) | `crates/benilla-app/src/ui_talent.rs` (stock: `Blizzard_TalentUI`) | Builds pet talent views and a pet talent tab from `SMSG_PET_TALENTS_INFO`. |
| Talent wipe (respec) | PARTIAL | `ui_talent_call_tests.rs` (`confirm_talent_wipe_answers_inside_its_call`) | `crates/benilla-app/src/ui_talent_wipe.rs` (stock: `Blizzard_TalentUI`) | Feeds wipe cost/confirm state and sends `CMSG_TALENT_WIPE_CONFIRM`. |
| Macro frame/editor (create/edit/delete/icons) | PARTIAL | `ui_script/macro_tests.rs` (`new_then_pick_an_icon_then_okay_creates_the_macro`, `delete_removes_the_macro_and_re_selects`) | `crates/benilla-ui/src/script/macros.rs` + `crates/benilla-app/src/ui_macro/mod.rs` (stock: `Blizzard_MacroUI`) | Stores 18 account + 18 character macros, icon picker, edit/delete and dirty save. |
| Macro execution (run macro lines) | PARTIAL | `ui_macro::tests` (`running_a_macro_runs_its_lines_through_the_references_edit_box`) | `crates/benilla-app/src/ui_macro/mod.rs` (stock: `Blizzard_MacroUI`) | Runs macro body lines through the script VM and tracks running macro/button. |
| Key binding UI | PARTIAL | `ui_script/keybindings_tests.rs` (`the_action_bar_abbreviation_is_the_refs_own_getbindingtext`) + `keybind.rs` tests | `crates/benilla-ui/src/script/keybind.rs` + `crates/benilla-app/src/bindings.rs` (stock: `Blizzard_BindingUI`) | Registers binding sets, commands, modified clicks and exposes `GetBindingKey`/`GetBindingAction`/`GetCurrentBindingSet`. |
| Spell/item/action cooldown display (Cooldown widget) | PARTIAL | `ui_script/spellbook_tests.rs` (`shipped_spellbook_shows_the_cooldown_pie`) | `crates/benilla-ui/src/script/cooldown.rs` (stock: `Cooldown.xml`) | Implements the Wrath `Cooldown` widget (`SetCooldown`, reverse, hide/show) used by action/spell/item buttons. |

## Smallest missing rows

- Possession bar live verification: source coverage for `IsPossessBarVisible`, `GetPossessInfo`, and `UPDATE_POSSESS_BAR` is landed; requires live mind-control/charm session (`crates/benilla-ui/src/script/wrath_natives.rs`, `crates/benilla-app/src/death/mod.rs`).
- Multi-cast totem bar live verification: source coverage for `SMSG_TOTEM_CREATED`, `CMSG_TOTEM_DESTROYED`, `GetTotemInfo`, `GetTotemTimeLeft`, `DestroyTotem`, `GetMultiCastBarOffset`, `SetMultiCastSpell`, and `GetMultiCastTotemSpells` (`RequiredTotemCategoryID`) is landed; requires live Shaman run (`crates/benilla-ui/src/script/action.rs`, `wrath_natives.rs`).
- Pet spellbook/tooltips parity: ensure pet-book hover and autocast state are receiver-checked against the stock pet book (`crates/benilla-ui/src/script/spellbook.rs`, `tooltip_spell.rs`).

### Quest log, world map, quest markers, gossip

| Stock feature | Status | Evidence | File or "missing" | What our host/consumer does |
|---|---|---|---|---|
| Quest log list frame (QuestLogFrame.xml/.lua): titles, levels, tags, headers, collapse, selection | PARTIAL | SOURCE-OBSERVED + `a_selected_quest_answers_its_own_detail_text_not_a_placeholder_or_another_row` | `crates/benilla-ui/src/script/quest_log.rs` (`GetQuestLogTitle`, `GetQuestLogSelection`); `crates/benilla-app/src/ui_quest_log.rs`; stock `QuestLogFrame.xml/.lua` | Feeds 25 `PLAYER_QUEST_LOG` slots plus cached records, rebuilds display rows, folds headers, fires `QUEST_LOG_UPDATE` |
| Quest detail/reward panel: description, objectives, money, XP, rewards/choices, spell, honor, talents, arena, title, reputation | PARTIAL | SOURCE-OBSERVED + `a_reward_list_answers_each_reward_once_in_index_order` | `crates/benilla-ui/src/script/quest_log.rs`; `crates/benilla-app/src/ui_quest_log.rs`; stock `QuestLogFrame.xml` detail scroll | Detail getters read the selected row's record; reward/choice lists use item templates; money and XP formulas implemented |
| Quest accept / quest-giver query and turn-in flow | PARTIAL | SOURCE-OBSERVED | `crates/benilla-app/src/ui_gossip/verbs.rs`; stock `GossipFrame.lua` and `QuestFrame` | Sends `CMSG_QUESTGIVER_QUERY` or `COMPLETE` based on the row icon's one-click flag; gossip rows split active vs available |
| Quest abandon and party share (push/accept confirm) | PARTIAL | SOURCE-OBSERVED + `every_verdict_key_resolves_and_names_a_member` | `crates/benilla-app/src/ui_quest_share.rs`; `crates/benilla-ui/src/script/quest_log.rs` abandon list; stock `QuestLogFrame.lua` | Queues `MSG_QUEST_PUSH_RESULT` verdicts, resolves member names, fires `QUEST_ACCEPT_CONFIRM`; abandon mark holds the selected quest id |
| Quest tracker/watch (WatchFrame): add/remove, completion text, special item | PARTIAL | SOURCE-OBSERVED + `the_wrath_watch_list_adds_removes_and_holds_twenty_five` and `a_watch_special_item_answers_the_held_starting_item_only` | `crates/benilla-ui/src/script/quest_log.rs` (`AddQuestWatch`, `GetQuestIndexForWatch`, `GetQuestLogSpecialItemInfo`); stock `WatchFrame.lua` | 25-entry Wrath watch list, dedupes repeated arms, special item link/icon/charges only while held |
| Quest markers over creatures (gold !, ?, grey/blue variants, flight master green !) | PARTIAL | SOURCE-OBSERVED + `the_status_is_re_asked_on_a_ding_on_re_entry_and_dropped_with_the_flag` | `crates/benilla-app/src/quest_markers/mod.rs` and `query.rs`; stock `Interface\Buttons\TalkToMe*.m2` | Queries dialog status per questgiver, renders marker M2 under the unit overhead slot, trivial gating via minimap tracking |
| Quest markers over GameObjects | WORKING | SOURCE-OBSERVED (`a_gameobject_is_asked_on_a_sweep_and_never_at_first_sight`) | `crates/benilla-app/src/quest_markers/query.rs` | GameObjects are queried on a sweep; the 12340 answer handler at `0x5dca2f` drops the status for typemask 8, so no marker is the reference behavior, not a missing render path |
| Quest log objective names for GameObject objectives | PARTIAL | `quest_log.rs` (`a_gameobject_objective_asks_by_its_stripped_entry_and_repaints_when_its_name_lands`); `ui_quest_log.rs` (`a_gameobject_objectives_miss_asks_the_template_cache_and_lands_with_one_refire`) | `crates/benilla-ui/src/script/quest_log.rs`; `crates/benilla-app/src/ui_quest_log.rs` (`oc/quest-go-name`) | Strips `GO_OBJECTIVE_BIT`, queries `NameCache::resolve_go`, and lands the GameObject name with a `QUEST_LOG_UPDATE` refire |
| World map frame and navigation (WorldMapFrame) | PARTIAL | SOURCE-OBSERVED + `the_engine_selects_the_players_zone_on_first_world_enter` | `crates/benilla-ui/src/script/worldmap.rs`; `crates/benilla-app/src/ui_world_map.rs`; stock `WorldMapFrame.xml/.lua` | Catalog, selection, overlays, landmarks, player/party/raid/corpse positions, clicks, instance maps |
| World map explored overlays and zone hover/click | PARTIAL | SOURCE-OBSERVED + `the_zone_level_icon_gate_drops_rows_without_flags_0x80` | same files; stock `WorldMapFrame.lua` | Revealed overlays by explore bits, hit rects, hover names, continent/zone drill-down |
| World map POI/landmarks (AreaPOI.dbc plus SMSG_GOSSIP_POI guard marker) | PARTIAL | SOURCE-OBSERVED + `gossip_poi_wire_and_event` | `crates/benilla-ui/src/script/worldmap.rs` (`GetMapLandmarkInfo`); `crates/benilla-app/src/ui_world_map.rs`; stock `WorldMapFrame.lua` | Landmark sources projected onto the displayed map; gossip directions marker is ungated |
| World map quest objective display (QuestMapUpdateAllQuests) | PARTIAL | SOURCE-OBSERVED + `quest_poi.rs` (`quest_poi_update_and_blob_draw_follow_watched_log_entries`) | `crates/benilla-ui/src/script/quest_poi.rs`; `crates/benilla-app/src/ui_quest_log.rs` (holds the POI answers) and `crates/benilla-protocol-wrath/src/quest_poi.rs` (decoder) — the `ui_quest_poi.rs` this row used to name never existed on `main`; stock `WorldMapFrame.lua` | `QuestMapUpdateAllQuests`, `QuestPOIUpdateIcons`, `QuestPOIGetQuestIDByVisibleIndex`, `QuestPOIGetIconInfo`, and `QuestPOIBlobFrame` methods project server `SMSG_QUEST_POI_QUERY_RESPONSE` points onto the world map |
| Minimap and zoom/tracking (MinimapFrame) | PARTIAL | SOURCE-OBSERVED + `minimap_zoom_api_and_extract` | `crates/benilla-ui/src/script/minimap.rs`; `crates/benilla-app/src/minimap/mod.rs`; stock `Minimap.xml` | Zoom levels, engine children, tracking cvar `minimapTrackedInfo`, trivial-quest gating |
| Minimap quest/POI blips and tracking menu | PARTIAL | SOURCE-OBSERVED | `crates/benilla-app/src/minimap/blips/mod.rs`; `crates/benilla-ui/src/script/minimap_tracking.rs`; stock `Minimap.xml` | Blips for units and POIs; tracking menu low-level quests gate marker display |
| Gossip frame (GossipFrame): text, options, quest rows, close | PARTIAL | SOURCE-OBSERVED + `gossip_snapshot_reads_and_selects_queue` | `crates/benilla-ui/src/script/gossip.rs`; `crates/benilla-app/src/ui_gossip/mod.rs`; stock `GossipFrame.xml/.lua` | Menu pushed only after greeting; flat text/type pairs; Wrath 5/4-field strides; reset and close |
| Gossip quest rows (available/active) and one-click turn-in | PARTIAL | SOURCE-OBSERVED + `the_two_gossip_quest_lists_split_by_active_and_select_within_themselves` | `crates/benilla-app/src/ui_gossip/verbs.rs`; stock `GossipFrame.lua` | Rows split by active flag; selects query vs. complete based on the one-click icon |
| NPC text/greeting draw (SMSG_NPC_TEXT_UPDATE) | PARTIAL | SOURCE-OBSERVED + `npc_text_update_greeting_extraction` | `crates/benilla-app/src/ui_gossip/mod.rs`; `crates/benilla-protocol/tests/gossip_vendor.rs`; stock `GossipFrame.lua` | Weighted greeting pick by gender; menu opens only once the text has arrived |
| Gossip POI directions marker on world map | PARTIAL | SOURCE-OBSERVED + `gossip_poi_wire_and_event` | `crates/benilla-protocol` plus `crates/benilla-ui/src/script/worldmap.rs`; stock `WorldMapFrame.lua` | `SMSG_GOSSIP_POI` decoded and projected as a landmark on the map |
| Quest log Wrath watch helpers (`GetQuestWatchIndex`, `GetQuestSortIndex`, `ShiftQuestWatches`, `SortQuestWatches`, `GetQuestLogCompletionText`, `GetQuestLogSpecialItemInfo`, `GetQuestLink`) | PARTIAL | SOURCE-OBSERVED + `the_wrath_watch_helpers_answer_real_records_or_nothing` + `wrath_multicast_totem_flyout_and_possess_and_mirror_and_quest_link` | `crates/benilla-ui/src/script/quest_log.rs`; `crates/benilla-ui/src/script/wrath_natives.rs`; stock `WatchFrame.lua` | Installed only on the Wrath target so the tracker's objective list and quest links work |

## Smallest missing rows

- GameObject quest markers are never rendered: `crates/benilla-app/src/quest_markers/query.rs` queries them on a sweep but the answer dies at typemask 8, so the marker render path is missing.
- World map quest objective display live verification: `QuestMapUpdateAllQuests` and `QuestPOIBlobFrame` are implemented in `crates/benilla-ui/src/script/quest_poi.rs`; live world-map blob rendering remains unverified.
- GameObject objective names live verification: source coverage is landed (`oc/quest-go-name`); live quest log observation remains unverified.

### 2026-12-02 combat-log swing reconciliation

The former swing gap is already landed and is no longer an implementation slice. `SMSG_ATTACKERSTATEUPDATE` decodes to `ServerEvent::AttackerState` in `crates/benilla-protocol-wrath/src/gameplay.rs:2315-2331,4491`; `crates/benilla-app/src/wrath.rs:3978-4000` owns the scoped bounded `WrathSwing` queue and records overflow; and `crates/benilla-app/src/ui_script/wrath_combat_log_feed.rs:478-526,1665-1939` classifies rows and emits stock `SWING_DAMAGE` or `SWING_MISSED` tuples. Focused feed coverage exercises damage, block, absorb/resist, dodge, parry and retired melee-spell rows. This is SOURCE-OBSERVED plus focused-test evidence, with no new implementation or test run in this inventory pass.

The remaining acceptance is runtime: observe filtered `COMBAT_LOG_EVENT` delivery and the stock `Blizzard_CombatLog.lua` history walk in the owner client. Class-specific combat outcomes and the separate aura `RAID` policy gap remain open.

### Chat, combat log, unit frames, social and guild

| Stock feature | Status | Evidence | File or "missing" | What our host/consumer does |
|---|---|---|---|---|
| ChatFrame message rendering (say/yell/system/loot/emote) | WORKING | `ui_chat/tests.rs::a_say_line_fires_chat_msg_say_in_the_references_arg_positions` | `crates/benilla-app/src/ui_chat/net.rs` (`chat`); stock `Interface/FrameXML/ChatFrame.lua` | `SMSG_MESSAGECHAT` is parsed into `ChatMessage`, filtered for ignored speakers/addon traffic, and pushed to `ChatLog` for the stock frame |
| Chat edit box send path (say/yell/emote/channel/whisper) | WORKING | SOURCE-OBSERVED | `crates/benilla-ui/src/script/chat_send.rs` + `crates/benilla-app/src/ui_chat/input/*`; stock `ChatFrame.lua` edit box | Slash parsing, AFK/DND handling, language and target tokens, then `CMSG_CHAT_MESSAGE`/channel sends |
| Channel join/leave/list and numbered slots | WORKING | `ui_chat/channels.rs::an_ordinary_zone_joins_general_and_local_defense` | `crates/benilla-app/src/ui_chat/channels.rs`, `slots.rs`; stock `ChatFrame.lua` | Zone-driven auto-join, custom channel verbs, server `ChannelNotify` confirmation and slot reuse |
| Whispers and offline targets | WORKING | `ui_chat/tests.rs::a_received_whisper_triggers_replying_to_tells` | `crates/benilla-app/src/ui_chat/net.rs` (`on_whisper_refusal`); stock `ChatFrame.lua` | Whisper refusal packets print the not-found/wrong-faction lines; ignored senders get `CMSG_CHAT_IGNORED` |
| Chat filters, languages and addon lane | WORKING | `ui_chat/net.rs::addon_chat_never_reaches_the_chat_window` | `crates/benilla-app/src/ui_chat/net.rs` (`chat`), `language.rs`; stock `ChatFrame.lua` | Addon traffic fires `CHAT_MSG_ADDON` without rendering; language headers and GM mode are applied |
| Combat log frame (COMBAT_LOG_EVENT_UNFILTERED) | PARTIAL | `wrath_combat_log_feed.rs::party_kill_event_has_the_eight_wrath_combat_log_values`; focused swing tests; current `feed` | `crates/benilla-app/src/ui_script/wrath_combat_log_feed.rs`; stock `Blizzard_CombatLog/Blizzard_CombatLog.lua` | The feed emits `PARTY_KILL`, `SWING_DAMAGE`, `SWING_MISSED`, `SPELL_DAMAGE`, `SPELL_MISSED`, `SPELL_HEAL`, and `SPELL_ENERGIZE` from decoded server rows. Source producers and history API are landed; rendered stock-frame behavior remains unproven without a live run. Evidence: `f902a884c`, `7e4628ca1`, `519095eb3`, `9b8ba646c`, `cd95c37d9`, `bdf7391cd`, `oc/wrath-combat-log-swing` source and focused tests. |
| Combat log filter and history API | PARTIAL | `benilla-ui/src/script/combat_log.rs::record_unfiltered`, `CombatLogState`; `benilla-ui/src/script/tick.rs::fire_event_into` | `crates/benilla-ui/src/script/combat_log.rs`; stock `Blizzard_CombatLog.lua` | `fire_event_into` records every unfiltered tuple; the `VecDeque` history, retention pruning, filtered count/cursor/current-entry queries, and GUID selector matching are source-backed. CI/runtime execution is absent, so the stock history walk remains unproven. Evidence: `681426a2b`, `8a78e95ef`. |
| Combat log retention (combatLogRetentionTime) | WORKING | `combat_log.rs::retention_round_trips_from_the_stock_default` | `crates/benilla-ui/src/script/combat_log.rs`; stock `Blizzard_CombatLog.lua` | Getter/setter follow the registered CVar or the 300s fallback, including read-only refusal |
| Player frame (health/power/level/class/status) | WORKING | SOURCE-OBSERVED | `crates/benilla-ui/src/script/unit.rs`, `wrath_unit.rs`, `crates/benilla-app/src/ui_unit/*`; stock `Interface/FrameXML/PlayerFrame.lua` | Unit tokens, GUIDs, health/power and power type come from the model and Wrath host getters |
| Player/target auras (UnitAura/UnitBuff/UnitDebuff) | PARTIAL | SOURCE-OBSERVED | `crates/benilla-ui/src/script/wrath_aura.rs`, `aura/mod.rs`; stock `PlayerFrame.lua`/`TargetFrame.lua` | Aura list, counts, durations and filters work; `RAID` aura filtering is explicitly unsupported |
| Target and focus frames | WORKING | `ui_unit/field_events.rs::a_new_targets_slots_are_pushed_before_its_target_event` | `crates/benilla-ui/src/script/target.rs`, `unit/*`; stock `Interface/FrameXML/TargetFrame.lua`, `FocusFrame.lua` | Target/focus tokens resolve through the unit resolver and fire target/aura/health/power events |
| Party and raid frames | WORKING | `ui_party/feed.rs::the_raid_roster_maps_the_wire_to_get_raid_roster_info` | `crates/benilla-app/src/ui_party/*`, `crates/benilla-ui/src/script/party.rs`; stock `PartyMemberFrame.lua` | Party/raid rosters, subgroups, leader/loot, pets and ready checks are projected into stock frames |
| Unit frame update events (UNIT_*) | WORKING | `ui_unit/field_events.rs::each_id_fires_the_event_the_table_names` | `crates/benilla-app/src/ui_unit/field_events.rs`; stock FrameXML | Health, power, aura, target and status changes fire the stock `UNIT_*` events |
| Friends list | WORKING | `ui_social/call_tests.rs::the_list_signals_once_its_last_name_arrives` | `crates/benilla-app/src/ui_social/*`; stock `Interface/FrameXML/FriendsFrame.lua` | 50 friend slots, presence, notes and selection are maintained and signalled |
| Ignore list | WORKING | `ui_social/call_tests.rs::the_ignore_list_signals_once_its_last_name_arrives` | `crates/benilla-app/src/ui_social/*`; stock `FriendsFrame.lua` | 25 ignore slots, add/remove results and name resolution |
| /who query and results | WORKING | `ui_social/who_tests.rs::send_who_sends_its_query_inside_the_call` | `crates/benilla-app/src/ui_social/whois.rs`, `query.rs`; stock `WhoFrame.lua`/FriendsFrame | Query parsing, 50-row answers, chat vs frame presentation and count line |
| Guild roster and ranks | WORKING | `ui_guild/feed.rs::an_offline_row_keeps_its_level_class_and_zone` | `crates/benilla-app/src/ui_guild/*`; stock `Interface/FrameXML/GuildFrame.lua` | Roster, ranks, notes, last-online and identity cache are projected to stock frames |
| Guild events and commands | WORKING | `ui_guild/call_tests.rs::the_guild_verbs_send_inside_their_calls` | `crates/benilla-app/src/ui_guild/*`; stock `GuildFrame.lua` | Invite, promote, demote, remove, note and MOTD verbs send and roster updates signal |

Smallest remaining runtime checks:
- Combat log frame observation: source producers and the history API are landed, but a live Wrath client run must still confirm filtered `COMBAT_LOG_EVENT` delivery and the stock `Blizzard_CombatLog.lua` history walk.
- Class-specific combat behavior: the class ledger below records the available resource/usable-action seams and leaves class-specific server outcomes UNKNOWN.
- Aura raid filtering: `crates/benilla-ui/src/script/wrath_aura.rs` rejects the `RAID` filter with "requires the native raid policy"; raid-frame aura buttons using that filter are incomplete.

### Overseer selection: the three smallest missing rows

1. **GameObject objective names.** A GameObject objective's leaderboard line wears `...` in
   `crates/benilla-ui/src/script/quest_log.rs`; the app already owns the template name. Ticket
   `oc/quest-go-name`.
2. **Combat-log stock-frame runtime proof.** The swing producer and history API are source-backed;
   owner runtime observation is still needed for filtered `COMBAT_LOG_EVENT` delivery and the
   stock `Blizzard_CombatLog.lua` history walk.
3. **Trade/mail/auction app-level UI coverage.** The inbound seams and verb tests exist, but the
   three stock frames have no app-level `ui_script` case like bags/bank/merchant. Ticket
   `oc/economy-ui-coverage`.

Not ticketed tonight: the bank 28-slot/7-bag proof needs an owned character with items in those
slots (`Blocked: needs owner run`); the GameObject quest-marker `BROKEN` row is not a gap, because
the 12340 answer handler at `0x5dca2f` drops a GameObject's questgiver status, so neither client
renders a marker over one.

## Class combat compatibility ledger (2026-11-24)

This section extends issue 18's stock replacement inventory with the nine requested Wrath classes.
It records mechanics that have a current source seam, then separates class-specific server/live
behavior that the repository does not prove. `PARTIAL` means the shared resource, usability, or
UI seam is source-backed; `UNKNOWN` means the class-specific outcome, talent/proc interaction,
server acceptance, or rendered result still needs evidence. No row below claims a live character
run.

The shared owner paths are:

- `crates/benilla-app/src/spell/usable.rs:371-496` (`spell_usable`) and `:622-636`
  (`can_afford`) implement the common dead/control/reagent/equipment/ammo/combo/form/stealth/
  combat/aura/power gates. `crates/benilla-app/src/spell/cast_send.rs:912-918` keeps the
  rogue-specific no-combo refusal selection, while `:1082-1090` applies the same power read to
  the send path.
- `crates/benilla-ui/src/script/wrath_unit.rs:5-43` and `:85-105` expose Wrath `UnitPower`,
  `UnitPowerMax`, and `UnitPowerType`; `crates/benilla-app/src/ui_unit.rs:1841-1848` projects
  the combo count and banked target. `crates/benilla-ui/src/script/shapeshift.rs:37-65` owns
  the form list, cooldowns, and `CastShapeshiftForm` calls.
- `crates/benilla-app/src/wrath.rs:2215-2221`, `:2525-2534`, and `:2560-2588` retain unit
  resources and rune slots; `:9242-9271` applies rune resync, conversion, and power updates.
  The corresponding 12340 packet dispatch is `Player_C.cpp:9811-9826`.

| Class | 3.3.5 mechanics in scope | Repo owner / file lines | 12340 reference addresses | Evidence status |
|---|---|---|---|---|
| Warrior | Rage power (type 1), weapon/equipment and ammo gates, combo-point style finisher gate, and stance/form action-bar usability. Warrior-specific stance changes are represented through the shared form/bar path. | `benilla-app/src/spell/usable.rs:371-496,622-636`; `benilla-app/src/spell/cast_send.rs:912-918`; `benilla-ui/src/script/action.rs:603-607`; `benilla-ui/src/script/shapeshift.rs:37-65` | `Spell_C_IsUsableAction` `0x0080B5D0`; `Spell_C_GetPowerCost` `0x008012F0`; `CGUnit_C::GetShapeshiftForm` `0x0071AF70`; `SpellRec::UsableInShapeshift` `0x007FE850`; `ActionBarFrame.cpp:394`; `ActionBarFrame_Scripts.cpp:268` | PARTIAL shared gates/source; UNKNOWN warrior spell formulas, stance/talent interactions, rage generation/spend outcomes, and live server/UI behavior. |
| Rogue | Energy power (type 3), `SMSG_UPDATE_COMBO_POINTS` (`0x39D`), `UNIT_COMBO_POINTS`, `GetComboPoints([unit [, target]])`, stealth-only gating, weapon requirements, and finisher usability. The repo explicitly keeps the rogue no-combo refusal reason. | `benilla-protocol-wrath/src/gameplay/wrath_systems.rs`; `benilla-app/src/wrath.rs`; `benilla-app/src/ui_unit/field_events.rs`; `benilla-app/src/spell/usable.rs:419-426,622-636`; `benilla-app/src/spell/cast_send.rs:912-918,2233-2258`; `benilla-ui/src/script/unit/bindings.rs:846-880` | `CGPlayer_C::OnUpdateComboPoints` `0x006DF740`; `CGGameUI::GetComboPoints` `0x00513920`; `Script_GetComboPoints` `0x00611670`; `Spell_C_IsUsableAction` `0x0080B5D0`; `Spell_C_GetPowerCost` `0x008012F0` | PARTIAL combo packet/event/getter/energy/stealth source (`update_combo_points_reads_packed_target_and_count`, `wrath_get_combo_points_accepts_two_unit_pair_and_zero_args`); UNKNOWN poison/proc/talent behavior, server outcomes, and live result. |
| Mage | Mana power (type 0), spell power-cost and control/dead-state usability gates. No mage-only formula or spell-result implementation is identified by this ledger. | `benilla-app/src/spell/usable.rs:371-496,622-636`; `benilla-ui/src/script/wrath_unit.rs:5-43,85-105`; `benilla-app/src/spell/cast_send.rs:1082-1090` | `Spell_C_GetPowerCost` `0x008012F0`; `Spell_C_IsUsableAction` `0x0080B5D0`; `CGUnit_C::GetPredictedPower` `0x0071C2E0`; `Spell_C_GetPowerDisplayMod` `0x007FDE00` | PARTIAL generic mana/source; UNKNOWN mage spell coefficients, proc/talent interactions, cast outcomes, and live acceptance. |
| Priest | Mana power (type 0), generic spell usability, aura-state/control checks, and cast-failure text plumbing. | `benilla-app/src/spell/usable.rs:371-496,622-636`; `benilla-app/src/ui_action/cast_fail.rs:179-191,450-464`; `benilla-ui/src/script/wrath_unit.rs:5-43,85-105` | `Spell_C_IsUsableAction` `0x0080B5D0`; `Spell_C_GetPowerCost` `0x008012F0`; `CGUnit_C::GetPredictedPower` `0x0071C2E0`; `Spell_C_GetPowerDisplayMod` `0x007FDE00` | PARTIAL generic mana/refusal source; UNKNOWN priest-specific shadow/holy resource rules, talents, procs, dispels, server outcomes, and live behavior. |
| Warlock | Mana power (type 0), generic spell usability, reagent/totem checks, and the shared dead/control/aura/power gates. Soul-shard inventory/consumption and class spell outcomes are not evidenced here. | `benilla-app/src/spell/usable.rs:371-496,622-636`; `benilla-app/src/spell/cast_send.rs:1082-1090`; `benilla-app/src/ui_action/cast_fail.rs:450-464` | `Spell_C_IsUsableAction` `0x0080B5D0`; `Spell_C_GetPowerCost` `0x008012F0`; `CGUnit_C::GetPredictedPower` `0x0071C2E0` | PARTIAL generic mana/source; UNKNOWN soul shards, demon/talent/proc behavior, fear/control outcomes, server outcomes, and live behavior. |
| Hunter | Focus power (type 2), weapon/ammo requirements, ranged action usability, and pet-related target/control plumbing. The common ammo gate is source-backed; hunter-specific shot and pet outcomes are not. | `benilla-app/src/spell/usable.rs:162-200,371-496`; `benilla-app/src/ui_pet/usable.rs:1-160`; `benilla-app/src/spell/cast_target.rs:1-120` | `Spell_C_IsUsableAction` `0x0080B5D0`; `Spell_C_GetPowerCost` `0x008012F0`; `Spell_C_GetPowerDisplayMod` `0x007FDE00`; `PetInfo.cpp:238` | PARTIAL focus/ammo/pet source; UNKNOWN shot coefficients, ammo consumption, pet ability/talent behavior, server outcomes, and live behavior. |
| Druid | Mana (type 0), rage (type 1), energy (type 3), shapeshift form masks, stance action-bar projection, and form-dependent usability (`SMSG_UPDATE_COMBO_POINTS` also drives Cat Form combo points). | `benilla-app/src/spell/usable.rs:419-426,502-636`; `benilla-app/src/ui_shapeshift.rs:167-270`; `benilla-ui/src/script/shapeshift.rs:37-65`; `benilla-ui/src/script/action.rs:603-607` | `CGUnit_C::GetShapeshiftForm` `0x0071AF70`; `SpellRec::UsableInShapeshift` `0x007FE850`; `SpellRec::NotUsableInShapeshiftForm` `0x007FE890`; `Spell_C_IsUsableAction` `0x0080B5D0` | PARTIAL form/resource/combo/UI source; UNKNOWN druid form transitions, resource conversion, talents/procs, server outcomes, and live behavior. |
| Paladin | Mana power (type 0), generic spell usability, equipped-item checks, and aura/control/refusal plumbing. Holy power is not a 3.3.5/12340 power type in the reference's seven-token table. | `benilla-app/src/spell/usable.rs:371-496,622-636`; `benilla-ui/src/script/wrath_unit.rs:5-43,85-105`; `benilla-app/src/ui_action/cast_fail.rs:179-191` | `GetPowerString` `0x007FE4B0` exposes only MANA/RAGE/FOCUS/ENERGY/HAPPINESS/RUNES/RUNIC_POWER; `Spell_C_IsUsableAction` `0x0080B5D0`; `Spell_C_GetPowerCost` `0x008012F0` | PARTIAL generic mana/source; UNKNOWN paladin seal/judgement/aura/talent/proc behavior, server outcomes, and live behavior; no holy-power claim is made. |
| Shaman | Mana power (type 0), totem slot tracking (`SMSG_TOTEM_CREATED` `0x3C4`, `CMSG_TOTEM_DESTROYED` `0x414`, `PLAYER_TOTEM_UPDATE`), `GetTotemInfo`/`GetTotemTimeLeft`/`DestroyTotem`, and multi-cast totem action bar (`GetMultiCastBarOffset() == 6`, `SetMultiCastSpell`, `GetMultiCastTotemSpells`). | `benilla-protocol-wrath/src/gameplay/wrath_systems.rs`; `benilla-app/src/wrath.rs`; `benilla-app/src/ui_script/wrath_rune_calendar_feed.rs`; `benilla-ui/src/script/action.rs`; `benilla-ui/src/script/wrath_natives.rs` | `CGPlayer_C::OnTotemCreated` `0x006E03A0`; `Script_GetTotemInfo` `0x00612F30`; `Script_GetTotemTimeLeft` `0x006130B0`; `Script_DestroyTotem` `0x00613140`; `Script_GetMultiCastBarOffset` `0x005AA710`; `Script_SetMultiCastSpell` `0x005ABE90`; `Script_GetMultiCastTotemSpells` `0x005AA760` | PARTIAL totem wire/state/UI and multi-cast bar source (`wrath_totem_and_multicast_natives_project_created_totems_and_destroy_requests`); UNKNOWN server totem pulsing, Call of the Elements/Ancestors/Spirits server dispatch, and live behavior. |
| Death knight | Runes and runic power (types 5 and 6), `SpellRuneCost.dbc` join (`Blood`, `Unholy`, `Frost`, `RunePowerGain`), typed + Death-rune affordability (`has_runes_for_spell`), rune-driven spell/action cooldown sweep (`compute_rune_spell_cooldown`), `GetRuneType`/`GetRuneCooldown`/`GetRuneCount`, and `send_spell_cast` rune gate. | `benilla-formats/src/spells/{layout,display,mod}.rs`; `benilla-app/src/spell/usable.rs`; `benilla-app/src/spell/cast_send.rs`; `benilla-app/src/ui_action/state.rs`; `benilla-app/src/ui_script/wrath_queries.rs`; `benilla-ui/src/script/wrath_natives.rs` | `CGRuneInfo::HasRunesForSpell` `0x005EE5B0`; `CGRuneInfo::ComputeRuneSpellCooldown` `0x005EE7E0`; `Script_GetRuneCount` `0x0060EB40`; `CGRuneInfo::ConvertRune` `0x005EE020`; `CGRuneInfo::ResyncRunes` `0x005EE440`; `CGRuneInfo::AddRunePower` `0x005EE520`; `Spell_C_IsUsableAction` `0x0080B5D0` | PARTIAL rune packet/state, `SpellRuneCost.dbc` affordability, action/spell cooldown sweep, and `GetRuneCount` source (`rune_affordability_and_cooldown_cover_typed_and_death_runes`); UNKNOWN runic-power server generation, diseases/presence/talents/procs, server outcomes, and live behavior. |

The ledger deliberately leaves these cross-class questions UNKNOWN: exact spell coefficients and
rank selection, talent and glyph effects, proc/aura ordering, resource gains and spends as observed
by the server, combat-log correctness for each class, cooldown behavior under real combat, and
visible stock-frame behavior. No class-specific row is promoted to WORKING from generic spell
plumbing alone.


## World liquid and structure variant ledger (2026-12-02)

This section holds the variants that issue 21 (C06, route water and collision) records under its
last acceptance line. The rows are source facts at `main` after `9ac3e8c7e`, which made MH2O take
its kind from `LiquidType.dbc`. No row claims a live run. Which shipped ids reach the drop rows is
UNKNOWN until the owner's route log is read (owner queue, 2026-12-01 MH2O LiquidType.dbc).

| Variant | Source fact | Repo owner / lines | 12340 reference | Status |
|---|---|---|---|---|
| `LiquidKind::Rapids` (`XTextures\river\fast_a.*`) | Defined and keyed as WMO tile nibble 8 in the name table. No shipped MCLQ or MLIQ cell carries 8; ADT MCLQ classes by `nibble & 3`, and MH2O by `m_soundBank` 0..=3. | `benilla-formats/src/liquid.rs` (`LiquidKind::Rapids`, `from_nibble`, `from_adt_nibble`); `liquid_type.rs` (`LiquidTypeRow::kind`) | name table `0x86a000`; `LiquidTypeRec.h` `m_soundBank` `+0x0C` | NOT REACHED: there is a render path but no producer. Ledger only, no code gap. |
| MH2O `liquid_type` with no `LiquidType.dbc` row | Builds no surface. It is reported as `Mh2oDropReason::UnknownLiquidType` in the ADT loader's per-tile `warn!`. | `benilla-formats/src/liquid_type.rs` (`mh2o_kind`); `benilla-assets/src/adt.rs` (`read_liquid_types`, drop warning) | `CMapChunk::CreateLiquids` reads the row | UNSUPPORTED by design: it stays dry and is never guessed. Ids seen on the route: UNKNOWN until the owner's log. |
| `LiquidType.dbc` row whose `m_soundBank` is outside 0..=3 | Builds no surface. It is reported as `Mh2oDropReason::UnrenderedLiquidType { id, sound_bank }`. | same as the row above | `LiquidTypeRec.h` `m_soundBank` | UNSUPPORTED: it stays dry. Rows seen on the route: UNKNOWN. |
| A row's own look: `m_texture[6]`, `m_materialID` (`LiquidMaterial.dbc`), `m_flags`, darken and particle columns | The catalog keeps `flags` and `material_id`, but the renderer ignores them. An MH2O surface draws with its bank's stock texture set: lake/ocean/lava/slime. | `benilla-formats/src/liquid_type.rs` (`LiquidTypeRow`); `benilla-world/src/terrain_stream.rs` `spawn_liquids` | `CMapChunk::CreateLiquids` with `LiquidMaterialRec` | PARTIAL: the kind is right, but a row with a custom texture or material (instance slime, coloured lava) draws the stock look. |
| ADT `MDDF` doodad-set selection | Not a gap. `SMDoodadDef` (36 bytes) has no set field. Doodad sets exist only on WMO placements (`MODF` `doodad_set`), and those resolve. | `benilla-adt/src/lib.rs` `DoodadPlacement`; `benilla-world/src/terrain_stream.rs` (`doodad_set: 0` for M2); `terrain_stream/spawn/mod.rs` `resolve_wmo_doodads` | `WoW/Source/WorldClient/Map.h` `SMDoodadDef` vs `SMMapObjDef` | CLOSED: the issue-21 survey's "set-variant route doodads cannot be selected" misread the format. |

## Route model and liquid coverage blockers (2026-12-04)

These rows are the C05/C06 dependencies still unresolved at HEAD; they are not a route-gate
claim. The issue 19 boot-refusal slice opened this record and cites it. Source facts only: no
Cargo, client, server or archive census was run for this section.

| Blocker | What is unresolved | Current source fact and evidence pointer | Status |
|---|---|---|---|
| C05 — M2 version/external-skin census of the wm-hd archives | No per-version or per-model census across `base` and `wm-hd` records which M2 versions the route actually reads. A model that parses in `base` can be overridden by a `wm-hd` copy whose version and external-skin set are unverified. | Parse gate `256..=264` at `crates/benilla-m2/src/lib.rs:46`; external skin is read only for a model whose version word is exactly 264 at `crates/benilla-assets/src/m2.rs:264-283`; the open census item is `docs/baseline/route-assets.md:38`; the winning archive for each required input is named at boot by `crates/benilla-world/src/route_assets.rs`. | UNKNOWN — no census run. |
| C05 — external-skin presence per route model | The loader reads `<stem>00.skin` from the same asset source as the `.m2`, but no record lists which route M2s in `wm-hd` carry a sibling skin, whether that skin is version-compatible, or whether a `wm-hd` model replaces the sampled base one. | `crates/benilla-assets/src/m2.rs:264-283` (sibling skin read and parse); the 2026-10-26 checkpoint verified `HumanMale00.skin` for the sampled human male only (checkpoints/2026-10-26-oc-route-assets.md). | UNKNOWN — per-model list missing. |
| C06 — per-route-tile MH2O/MCLQ coverage | Liquid coverage is proven for one sampled tile only: `Azeroth_31_48.adt` has MH2O and zero MCLQ (`docs/baseline/route-assets.md:24`). No per-tile census of the streamed 3x3 ring records which tiles carry MH2O, MCLQ or neither, or which MH2O `LiquidType` ids the route actually reaches. | `crates/benilla-formats/src/terrain.rs:467-483` appends built MH2O surfaces and keeps `TileMesh::dropped_liquids`; `crates/benilla-assets/src/adt.rs:149-159` names every dropped instance once per tile; drop variants at `crates/benilla-formats/src/liquid.rs:249-287`. | UNKNOWN — owner route log/census pending. |

No row above claims the C04/C05/C06 gate. The rendered extent, height, transitions and collision
remain the owner-run acceptance in issues 20 and 21.

## Addon API gap inventory (2026-12-04, issue 12 slice)

The full file:line audit is [addon-api-gaps.md](../../../docs/architecture/addon-api-gaps.md),
branch `docs/addon-api-gaps` cut from local `origin/main` `5d4603341`. Every row below is
SOURCE-OBSERVED on the installed addons at
`D:\WOW\world of warcraft 3.3.5a hd\Interface\AddOns`. No Cargo, client, server or DB
command was run; no addon was loaded.

| Addon | Current source finding | Status |
|---|---|---|
| WMBridge 0.1.0 | `JoinTemporaryChannel` (`WMBridge.lua:118,521`) only claims an unconfirmed slot in `channel.rs:338-378`; it sends no join, and Wrath `GetChannelName` returns 0 until confirmation (`channel.rs:382-405`). HELLO/KILL/TOWM fall back to self-whisper unless the channel was already confirmed. `SendAddonMessage("CHANNEL")` is refused by both 12340 (`ChatFrame_Scripts.cpp:880-891`) and the host (`addon_message.rs:165-168`); that refusal is not a gap. | PARTIAL |
| WM_Multiclass + loaded files | `MulticlassRequest`/`MulticlassPoll`, `UnitClass`, `UnitPower`/`UnitPowerMax` (including runic 6), `GetSpellInfo`/`GetSpellLink`/`GetSpellName`, spell tabs, `PickupSpell`, `InCombatLockdown`, container/item calls and table-form `hooksecurefunc` all have current owners. `RaidNotice_AddMessage` (BonusXp) and `UIDropDownMenu_*` are FrameXML. Secure action-button click execution is not proven. | NO RUST GAP FOUND / PARTIAL runtime |
| WMQuestieCompat 0.1.0 | `ADDON_LOADED`/`PLAYER_LOGIN` monitor and pure-Lua `Questie.Error` patch; no native gap. | NO RUST GAP FOUND |
| Bagnon 2.13.3 | `GetContainerItemInfo` 7 values, `GetItemInfo` 11, `GetContainerItemCooldown`, `GetContainerNumFreeSlots`, `GetContainerNumSlots` (-2..11), `GetNumBankSlots`, inventory texture/count, `GetItemFamily`, `GetContainerItemQuestInfo` and `GetItemQualityColor` match current source. `GetKeyRingSize` and `SetItemButton*` are FrameXML. | NO RUST GAP FOUND |
| Bartender4 4.4.2-2 | `GetClickFrame` (`actionbutton.lua:40`; 12340 `UIBindings_Scripts.cpp:618-667`) is absent and blocks the first `Button:Create`. `SetBindingClick`, `SetOverrideBindingClick`, `ClearOverrideBindings`, `IsHelpfulSpell` and `IsHarmfulSpell` are absent. `WrapScript` bodies are stored but never dispatched (`secure.rs:566-610`); `_onstate-*` bodies are not run by `secure.rs:270-338`, so `_onstate-vis` and `_onstate-vehicle` do not execute. | BROKEN at source |
| Questie-335 9.5.1 | Second-wave exact build; not re-audited in this slice. Existing rows above remain the evidence. | UNKNOWN |

This addendum supersedes the 2026-11-29 line "execution is intentionally non-executing" for
`RegisterStateDriver` only: the host now evaluates driver conditions and writes
`state-<state>`, but it still does not run the addon's `_onstate-<state>` bodies. `WrapScript`
remains store-only.

## 2026-12-09 D14 calendar event detail and alerts (DeepSeek/OpenCode)

The ten decoded-but-dropped calendar messages now have an app owner: `WrathCalendarDetail` in
`crates/benilla-app/src/wrath.rs` keeps the open event's `SMSG_CALENDAR_SEND_EVENT` detail, applies
the invite/status/moderator/removed/updated messages that name it, keeps the
`SMSG_CALENDAR_SEND_NUM_PENDING` count, and queues one bounded notice per message (capacity 32;
the serial never rewinds across a scope clear). `crates/benilla-app/src/ui_script/wrath_rune_calendar_feed.rs`
projects the detail into the VM (names resolved through the same held name-cache reads the stock
natives use) and fires `CALENDAR_OPEN_EVENT`/`CALENDAR_NEW_EVENT`/`CALENDAR_UPDATE_EVENT`/
`CALENDAR_UPDATE_EVENT_LIST`/`CALENDAR_UPDATE_INVITE_LIST`/`CALENDAR_UPDATE_PENDING_INVITES`/
`CALENDAR_CLOSE_EVENT` per notice. `crates/benilla-ui/src/script/wrath_natives.rs` adds
`CalendarGetEventInfo`, `CalendarEventGetNumInvites`, `CalendarEventGetInvite` and
`CalendarEventGetInviteResponseTime`, and `CalendarGetNumPendingInvites` now prefers the pending
packet over the snapshot count. D14 stays PARTIAL: no Cargo, client, server or database command
was run, and live calendar/rune/vehicle checks remain owner-run.

### F05 / ticket 25 — full-mitigation outcomes (2026-12-10, Sol)

This source-slice row refines F05 and the combat-log frame row; it adds no release-denominator row.

| Source slice | Status | Evidence / remaining acceptance |
|---|---|---|
| Full spell/ranged mitigation and empty outcomes | PARTIAL; source gap closed | `fix/25-combat-outcomes`, `ui_script/wrath_combat_log_feed.rs`: zero damage emits SPELL_MISSED/RANGE_MISSED with ABSORB→BLOCK→RESIST precedence and the integer amount; split damage retains its damage row; empty outcomes retire silently. Four focused cases added, unrun locally; standalone rustfmt check only. 12340 `UnitCombatLogSpellDamage` 0x00751C40 / `UnitCombatLogSplitDamage` 0x00752DE0 at preserved pin e67b6ffef23655dc7da061cb2d36b7963f6ef71a. Owner must observe real mitigation and stock combat-log filtering/history; F05 and the fixed 32-row counts stay unchanged. |

### F05 / ticket 25 — reflected outcome attribution (2026-12-10, Sol)

This source-slice row refines F05 and the combat-log frame row; the fixed denominator is unchanged.

| Source slice | Status | Evidence / remaining acceptance |
|---|---|---|
| Reflected spell source identity and name resolution | PARTIAL; source gap closed | `fix/25-reflected-spell-source`, `ui_script/wrath_combat_log_feed.rs`: hitInfo 0x10 attributes GUID/name/type flags to the target, skips original-caster name waits, and preserves split bit 0x8 precedence. Three focused cases added, unrun locally. Reference: preserved 12340 pin e67b6ffef23655dc7da061cb2d36b7963f6ef71a, `HandleSpellNonMeleeDamageLog` 0x006D3840. Owner checks reflected/normal/split log rows, filters/history and one delivery per result. F05 remains PARTIAL. |

### F05 / ticket 25 — loaded spell outcome visibility (2026-12-10, Sol)

This source-slice row refines F05 and the combat-log frame row; the fixed denominator is unchanged.

| Source slice | Status | Evidence / remaining acceptance |
|---|---|---|
| Loaded hidden/unnamed damage and miss outcomes | PARTIAL; loaded-definition source gap closed | `fix/25-hidden-spell-outcomes`, `ui_script/wrath_combat_log_feed.rs`: retire Attributes 0x80/0x100 or unnamed rows before name waits; preserve the narrower outcome gate rather than cast-only restrictions. Two focused cases added, unrun locally; standalone rustfmt check only. Reference: preserved 12340 pin e67b6ffef23655dc7da061cb2d36b7963f6ef71a, `UnitCombatLogSpellDamage` 0x00751C40 and `UnitCombatLogSpellMissed` 0x00751B80. Missing-catalog fallback remains a limit. Owner checks normal versus hidden results in stock log/filter/history. F05 remains PARTIAL. |

## 2026-12-10 liquid/material/structure variants handed from ticket 21

Recorded for ticket 21's remaining-variant acceptance line. Source read at `origin/main`
`4ad3299c1`; no Cargo, client, server or database command was run.

| Variant | Current source disposition | Evidence |
|---|---|---|
| `LiquidKind::Rapids` | Defined and reachable only through a WMO tile nibble 8 (`from_nibble`); no shipped MCLQ/MLIQ cell carries 8 and the ADT path cannot select it. Not a route gap, but a named unsupported data variant until real data is found. | `crates/benilla-formats/src/liquid.rs` (`Rapids`, `from_nibble`, ADT class comment) |
| MH2O `liquid_type` with no `LiquidType.dbc` row, or a row whose `m_soundBank` has no render path | The cell stays dry and the chunk is named once with its grid coordinates; never a guessed surface. | `crates/benilla-formats/src/liquid.rs` (warn paths), `liquid_type.rs` (`kind`) |
| ADT MDDF doodad set | Not a selectable variant: the MDDF record carries no doodad set, so the spawn path uses set 0 by definition. WMO MODF doodads keep their set. | `crates/benilla-world/src/terrain_stream.rs` (`// M2 doodads carry no doodad set`) |

Slime on ADT and Rapids from ADT stay unreachable by the reference's own liquid dispatch, which
the `LiquidKind` docs already name. Rendered water extent/height/transitions, no-fall-through and
the base-versus-owner-profile collision/visibility comparison remain owner-run.

### F10 / ticket 26 — PvP objective source slice (local, 2026-12-10)

| Source slice | Status | Evidence / remaining acceptance |
|---|---|---|
| Required player-kill objectives | PARTIAL; local source coverage | `fix/26-pvp-objectives` retains the query requirement through protocol/shared/app/UI records, preserves 16-bit Wrath counters, and adds a `player` leaderboard line and completion gate. Four focused cases plus the updated wire-layout fixture are unrun; rustfmt only. Reference: preserved 12340 QuestLog.cpp, IsQuestCompleteEx 0x005E0EA0 and QUEST_PLAYERS_KILLED branch. Owner PvP credit, failure, one reward and reconnect checks remain open. No denominator/status count changes. |

### F10 / ticket 26 — six collect-item slots (local, 2026-12-10)

| Source slice | Status | Evidence / remaining acceptance |
|---|---|---|
| Multi-item collection quest variants | PARTIAL; local source coverage | `fix/26-six-item-objectives` retains all six required-item slots independently of four creature objectives. Completion, leaderboard, POI/held counts, toasts and abandon checks consume the full block. Three new cases and the expanded query fixture are unrun; rustfmt only. Reference: preserved 12340 QuestLog.cpp's six-slot collect loops. Owner must verify a real multi-item dungeon/world-event quest, one turn-in/reward and reconnect; instance/event lifecycle remains unproven. Fixed denominator unchanged. |
