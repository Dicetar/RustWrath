# RustWrath release campaign — active state

Status: active
Owner: OpenCode / DeepSeek V4.1 Flash
Last updated: 2026-11-29
Campaign skill: `release-campaign` (global) + `references/rustwrath-private-alpha.md`

## Contract

One identifiable Windows package on a second machine: launch with intended data/addons, log in,
choose realm/character, play Firna's Northshire route through combat, quest, loot, turn-in/reward,
reconnect with authoritative state, and produce a diagnostic record tied to the package identity.

## Current verdict

**Not release-ready. Not feature-complete.** P0 owner-run gates remain; the project estimate is
~60% for the private alpha. The diagnostics below are landed and CI-green, but no package has
been assembled or launched. `origin/main` at this record: `91d4f9388`.

## Gates still open

- Assemble one candidate with a deliberate build choice (diagnostics now ship in the
  player build; `dev` only adds the inspector/hotpatch tools; see the note below).
- Package health: the packaged launcher now carries the startup-marker test itself
  (`-WaitForStartupMarker`, landed `c5d143bac`); the health demo is owner-run only.
- First launch on a second Windows machine.
- Login/realm/roster/world entry on that package.
- Full Northshire route, combat, quest, loot to bag, turn-in/reward.
- Reconnect with persisted quest/reward/inventory.
- Addon set for the alpha; broad compatibility is P2.
- Achievements/WM/Souls/building/generated spaces remain P2 / insufficient evidence.

## Landed on main (2026-11-29 integration)

- `fix/release-recovery-selector-guard` — recovery refuses a selector changed since launch.
- `fix/release-health-marker` — opt-in `-WaitForStartupMarker` startup health check.
- `fix/diagnostics-candidate-identity` — package/manifest/addon identity in the recorder header.
- `fix/frame-stall-attribution` — frame stalls name the preceding action/UI input.
- New `session_reply_queue` health rows: depth/peak/capacity, coalesced, dropped, overflowed,
  closed pushes and delivered, coalesced to one row per second plus a 30-second heartbeat, and
  attributed to the queue's own adopted scope.
- Achievements lane/handler-kind guard repair — restores the guard baseline that the
  cancelled pre-integration main run never reported.
- `collect-diagnostics.ps1` now reads a packaged run from `%LOCALAPPDATA%\RustWrath\benilla-config`
  (or `-StateHome`), so the documented manual fallback writes `latest-diagnostics.md`/tickets
  beside the run instead of into the immutable candidate; the launcher's exit watcher already
  inherited `BENILLA_HOME`. It prints the resolved root and marks a snapshot that predates the
  run as stale instead of silently attributing it.
- Assembly prints a copy-ready candidate receipt (version, manifest SHA-256, six file hashes,
  tester/collector commands); `-ReceiptPath` writes it outside the candidate.
- The collector reads retained snapshot rows for a `Relog / Reconnect Evidence` section: the
  last session end, then the post-end login/journal/quest/item/reward/loot rows, explicitly as
  recorded evidence rather than a passed reconnect.
- The report opens with a `Private-alpha route evidence` index: candidate identity, session,
  quest/journal, loot, turn-in, reconnect, frame stalls and reply overflow, each as a recorded-row
  count or retained-row flag, with an explicit "not a passed route" limit.
- The glue VM now defines the stock `TEXT` helper before the custom realmlist layer loads,
  fixing the login dialog's `attempt to call global 'TEXT' (a nil value)`. It is installed on
  both glue targets (the custom layer loads on both) and stays out of the in-game surface.
- `HasLFGRestrictions` now reads `CGPartyInfo::m_lfgRestricted` — the group type's `0x04` bit —
  through the party feed, instead of the false stub. The `PARTY_LFG_RESTRICTED` event edge is
  still a follow-up.
- `IsBattlefieldArena` now answers `1.0`/`nil` from the listed map's `Map.dbc`
  `InstanceType == 4` (the battlemaster map carries the same type as its `BattlemasterList`
  row), instead of the false stub.
- `RequestLFDPartyLockInfo` now sends the scoped `CMSG_LFG_PARTY_LOCK_INFO_REQUEST` with the
  reference throttle; `SMSG_LFG_PARTY_INFO` decodes into `WrathWorldView::lfg_party_lock` and
  the UI LFG state. `GetLFDLockInfo` reads the party rows, their roster names and lock reasons.
- `RequestLFDPlayerLockInfo` now sends the scoped `CMSG_LFG_PLAYER_LOCK_INFO_REQUEST` with the
  reference throttle; `SMSG_LFG_PLAYER_INFO` decodes the reward rows and the player lock block
  into `WrathWorldView::lfg_player_info` / `WrathLfgState.player_lock`, and
  `GetLFDLockInfo(..., 1)` answers from it once a reply is valid.
- `GetLFGDungeonRewards`, `GetLFGDungeonRewardInfo` and `GetLFGDungeonRewardLink` read the
  projected player reward rows; the LFG DBC's type/flags gate is not in the UI model, and the
  reward metadata/hyperlink come from `GetItemInfo`.
- `SMSG_LFG_PLAYER_REWARD` now decodes into `WrathWorldView::lfg_player_reward` and the UI LFG
  state; `GetLFGCompletionReward` answers the nine completion values and
  `GetLFGCompletionRewardItem` the 1-based item icon/quantity, with the dungeon id and
  `TextureFilename` now carried by the `LFGDungeons.dbc` rows. Reward item quantities in both
  reward packets are `u32`, matching the server writers.
- `LFG_COMPLETION_REWARD` now fires from the rune/calendar feed once per decoded
  `SMSG_LFG_PLAYER_REWARD`, with a scope+serial `Local` so an unchanged packet is not
  re-signalled. One frame delivers at most eight signals for a burst; the handlers read the latest
  row.
- `LFG_LOCK_INFO_RECEIVED` then `LFG_UPDATE_RANDOM_INFO` now fire from the same feed once per
  decoded `SMSG_LFG_PLAYER_INFO` or `SMSG_LFG_PARTY_INFO`, from a separate scope+serial
  `Local`; the per-frame burst cap is `WRATH_LFG_EVENT_CAPACITY`.
- `GetVoiceStatus` now keeps the reference arity and resolves unit tokens and cached names
  against the permanently absent voice session; `VoiceChat_Animate` implements the skipped
  `VoiceChat.lua` body over the frame's `Flash` child, so `PlayerFrame`'s load-time off
  transition hides the speaker again.
- The Wrath client now decodes `SMSG_BATTLEFIELD_LIST` (battlemaster, map/type, holiday and
  random reward blocks, instances) and feeds the existing battlefield window;
  `GetRandomBGHonorCurrencyBonuses` answers the reference's five values from the random block.
- `BattlemasterList.dbc` now resolves a Wrath list's `bgTypeId` to its name, first map, group
  cap, holiday world state and level range; Wrath `GetBattlefieldInfo` returns the reference's
  six values instead of the donor nine-value tuple. The donor target keeps its shape.
- `PvPDifficulty.dbc` now backs the Wrath `canEnter` value: the battlemaster's first map's
  bracket rows are carried into the view, and the native accepts a level inside one of them
  (with the reference's exact-level-80 rule for random BG id 32).
- The sampled Northshire route is now an executable pin: `SPAWN_XY` resolves to tile (32, 48)
  with all eight neighbours in the wanted window, and the checkpoint's 25 exact route inputs
  resolve through the stock base profile. At boot the selected profile logs each input's winning
  archive and any missing input; the same report backs the data-gated pin test.
- `BNGetNumFriendInvites` is now the documented disabled-Battle.net one-value zero instead of
  an unsupported-native stub. No listed native stubs remain.

These make the owner run diagnosable. They do not prove it.

## Verification

- CI `46260176394` on `e2aef9dc6`: **success**; `gates` and `windows` both completed. The
  gates job ran fmt, workspace clippy, the changed-package tests, doc-links, message-catalog,
  reference, pass-span-lint, player-clippy, player-tests and live-code-check.
- CI `46265440681` on `39920ad54` (candidate receipt + relog rows): **success**.
- CI `46266508353` on `9e064de5f` (route index + the transport-seat fix): **success**.
- CI `46271685776` on `b14b2614d` (glue `TEXT` helper): **success**.
- CI `46290138046` on `43b64d21f` (glue `TEXT` on both targets): **success**.
- CI `46291718315` on `a2512ba1d` (realmlist dialog-label regression): **success**; the test
  ran in `gates`, `player-tests` and `windows`.
- CI `46296283639` on `81da6fa74` (`HasLFGRestrictions`): **success**, `gates` and `windows`.
- CI `46299780605` on `e0d72d68f` (`IsBattlefieldArena`): **success**, `gates` and `windows`.
- CI `46303611080` on `648314af0` (LFG party lock request/native): **success**.
- CI `46305116002` on `6597c1c9e` (LFG party-info decode integration): **success**.
- CI `46307817558` on `9ab834625` (`GetLFDLockInfo`): **success**, `gates` and `windows`.
- CI `46309835724` on `e46f0838f` (LFG player lock request/decode): **success**, `gates` and
  `windows`; all four focused tests ran.
- CI `46314485660` on `adc1887cc` (LFG dungeon rewards): **success**, `gates` and `windows`; the
  focused reward test ran.
- CI `46316167706` on `4bd517ed3` (LFG reward hyperlink): **success**, `gates` and `windows`.
- CI `46318468681` on `fd85157af` (LFG completion reward): **failed** E0308 in
  `benilla-formats` — `loc_str` takes a `Locale`, and `TextureFilename` is a plain string.
- CI `46319025677` on `495404725` (the texture-read fix): **success**, `gates` and `windows`;
  the changed-package selection ran only the `benilla-formats` tests, while workspace clippy
  compiled the new UI/protocol/app test targets.
- CI `46321731174` on `640faece9` (LFG completion event): **failed** the `private_interfaces`
  lint on the feed's `Local` type.
- CI `46322333215` on `92abaf000` (the visibility fix): **success**, `gates` and `windows`;
  `benilla-app` was the changed package and the three focused tests ran in `gates`,
  `player-tests` and `windows`.
- CI `46325353523` on `55775060e` (LFG lock-info events): **cancelled** by the concurrent
  `fix/rustwrath-p0-session-entry-reconnect` merge.
- CI `46326211051` on the merged `ade4b6e00`: **failed** on that branch's `IsBattlefieldArena`
  test; the LFG lock-info tests ran and passed in `gates` and `windows`.
- CI `46328306082` on `731eef65` (the merged branch's test fix): **success**, `gates` and
  `windows`; the tip includes `55775060e`.
- CI `46331065561` on `ba52969ca` (voice natives): **failed** E0599 — `Table::call_method`
  does not exist in this mlua.
- CI `46331647953` on `de5a70c32` (the frame-method fix): **success**, `gates` and `windows`;
  `benilla-ui` was the changed package and both focused voice tests ran in both jobs.
- CI `46334214251` on `0968f714c` (Wrath battlefield list + random-BG rewards): **success**,
  `gates` and `windows`; `benilla-app`, `benilla-protocol`, `benilla-protocol-wrath` and
  `benilla-ui` were the changed packages, and both focused tests ran in both jobs.
- CI `46336939082` on `227664a0b` (Battle.net friend-invite count): **success**, `gates` and
  `windows`; `benilla-ui` was the changed package and its focused test ran in both jobs.
- CI `46339772996` on `76df89748` (battlemaster list mapping): **failed** E0433 — the branch
  named `UiTarget` outside the test module's import.
- CI `46340404896` on `9132d5ca2`: **success**, `gates` and `windows`; `benilla-ui` was the
  changed package and the Wrath `GetBattlefieldInfo` test ran in both jobs.
- CI `46342514599` on `e63c67f06` (PvPDifficulty `canEnter`): **success**, `gates` and
  `windows`; `benilla-app`, `benilla-formats` and `benilla-ui` were the changed packages, and
  the formats bracket, shipped-data, app list-view and UI native tests all ran in both jobs.
- CI `46547003583` on `fa418a3f1` (route pins): **cancelled** by the concurrent
  wrath-system-decoders merge.
- CI `46551964426` on `91d4f9388` (merged tip with the route pins and boot provenance):
  **success**, `gates` and `windows`; `benilla-world` was the changed package and the report,
  route-pin and start-window tests ran in both jobs.
- `tools/release-set.tests.ps1`: **73 passed, 0 failed**.
- `tools/collect-diagnostics.tests.ps1`: **29 passed, 0 failed** (tools-only; not a CI job).
- `tools/assemble-windows-release.tests.ps1`: **23 passed, 0 failed** (tools-only; not a CI job).
- No Cargo, client, server, game data or package run was performed by this campaign.

## Build-profile note (recorder now ships in the player build)

The in-game InteractionDiagnostics recorder, its JSONL export, the run id and the candidate
identity fields now compile in every build, including `--no-default-features`. The player build
writes the action/loot/quest/frame snapshot automatically on a recorded incident (at most once
per 10 seconds) and on exit, so the collector no longer needs a `dev`-capable build to produce
more than the log report. The inspector, probes, hotpatch and capture services remain `dev`
instruments. `-BuildRelease` still uses `--features hotpatch` and is therefore still a
hotpatch-enabled build, not the minimal player build; that choice is now about hotpatch, not
about whether diagnostics exist.

## Next agent-doable queue

1. **First broken transition from the owner package run** — once the run exists, fix only that
   transition. The package receipt, relog-row evidence and route index are now in the tools.
2. **Named-alpha-addon workflows** — once the owner fixes the set, exercise its main workflows;
   broad compatibility remains P2.

The reconnect source review found no login/roster/session defect to change. The remaining
reconnect question is runtime: the owner must compare the visible quest log, bags and reward
after a relog; the collector now lays out the recorded post-end rows.

Every remaining **release gate** needs the owner: a build choice, a package, a second Windows
machine, credentials, the live client/server and the visible route. No source-only branch can
close them.

## H01 live-template series (2026-12-03)

The server's startup-only world tables are being made live-loadable through a native module
(`integrations/native/rw_native/`), not through a rebuild. Deployment bridge:
`integrations/ale/rw_native_bridge.lua` loads the module, applies a row or range and sends the
`RWNATIVE` notice.

2026-12-03 (task note `handoffs/2026-12-03-h01-finish.md`): first build, offline PDB probe, then
**live on BridgeLab** (version 5, owner present, DB dump first). Bugs only a real build or load
could show were fixed on the way, including the null Lua table that crashed the worldserver once
(11:27:57, restarted) and a bridge name that shadowed the DLL.

| Ticket | State | Live evidence (2026-12-03, `.h01test` by Firna) |
|---|---|---|
| H01-01 loader | landed; gate fixed | loaded, ABI `E6BE9B0C…:230` verified, `probe_item_name(25)` = Worn Shortsword |
| H01-02 contract | landed; spell + refresh sections | `CONTRACT.md` |
| H01-03 item_template | landed (issue #8 closed) | 810900 inserted then replaced live; `GetItemTemplate` reads it; added to Firna's bags |
| H01-04 gameobject_template + creature_template_model | landed | 834999 replace ok; 820000 model list rebuilt |
| H01-05 spell_dbc | landed | 857500/857501 inserted; bolt killed a rabbit; burn aura applied, held 4 s, removed |
| H01-06 spellitemenchantment_dbc | landed | 100600 inserted, set on the H01 Test Blade; equipped: +5 haste; the RustWrath tooltip shows "+5 Haste Rating (H01 test)" from a server-fed `RWROW` row sent at login (owner) |
| H01-07 client cache refresh | landed, CI green | owner saw the renamed blade on hover after the notice, no relog |
| H01-08 WM publish | wm-project `main` | `wm.items.live_publish --mode apply` of 910016 went live through the lane and into Firna's bags; WM republished 910006 through the lane and quest 910021 rewarded it to Firna; a WM-lane link refresh made H01 Test Bolt apply H01 Test Burn on a level 17 creature, and the rollback refresh removed it |

Server-fed rows: `RWROW\t<table>\t<id>\tkey=value...` (bridge `rw_native_bridge.lua`, client
`crates/benilla-app/src/server_rows.rs`) carries data a stock client DBC lacks. One handler with
the whole World applies rows by table, so a new kind of data is a function-body change and new
rows need no client change. Installing it took one client restart.

Follow-ups: quests themselves are still startup-only (a quest can reward a live-published item
only if it already pointed at that slot at startup); WM's `live_publish --summary` still prints
"restart recommended" after a lane upsert (wm-project); dx relaunches the existing
`benilla-<hash>.exe` copy after a full rebuild and does not patch files added after its first
build, so delete the copy and relaunch the launcher after adding a file or a system. Live spell
and enchant rows and the character pane's live rating repaint are done: the bridge's
`rw_native_live_spell` registry and `spell_rows` (e7ad60ea0), and `COMBAT_RATING_UPDATE` on a
rating change (9ab424727).

Test content left in place for the owner's cleanup, not a source item: item 810900 (enchanted, in
Firna's bags), spells 857500/857501, enchant 100600, WM item 910016 (slot active, in Firna's
bags).

The rest of the release contract is unchanged; every package/route gate still needs the owner.

## Stop conditions

Release contract met with evidence; or every remaining gate is blocked on the owner's build
choice, second machine, credentials, live client/server, or a destructive action, with the exact
package/SHA/command and expected evidence recorded.
