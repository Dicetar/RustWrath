# First connected loop behavior and evidence inventory

Date: 2026-10-26, Europe/Moscow. Owner of inventory: Astra. Implementation owner for every client row: OpenCode, using existing server/client owners. Initial source anchor: `c42cbe2d`; reconciled through `e0be0d95` for OC's cooldown/channel, aura, item-query and death deliveries. Later in-flight OC work is excluded until a cohesive handoff is reviewed. This reconciliation checks affected source seams, not every newly added parser variant.

Purpose: refine entry, movement, combat, inventory/quest, death and re-entry into independently assessable behaviors. These 56 local behavior IDs are inventory references, not new issue numbers or TR-registry entries. They are a subset of approved issue 18 and the release requirement; they are not a complete stock-client denominator. Preserve the original issues and the Proposed status of ADR-0001.

## Evidence and acceptance rules

2026-10-28 verification supersession: the previously unused Astra bounded grant
was consumed at `3e97bc4d17a76309f47a3e94a3511e6611243741`. UI/app-lib check passed;
existing UI suite: 3337 passed, 2 known stdlib timezone failures, 1 ignored. The
low-edge clamp case passed. Source stayed pinned and clean; no OC source changed,
new tests or reruns occurred. The 21.8-second pass and exact logs are indexed in
[the verification summary](../verification/2026-10-28-astra-bounded/summary.md).
All connected-behavior acceptance rows remain UNKNOWN. Compilation and suite
results do not establish installed-addon, real-data, rendered or server acceptance.

All rows have acceptance **UNKNOWN** in this inventory. The initial inventory was source-only; later bounded verification is recorded in the dated supersessions below and does not accept connected behavior. Source support is marked Partial; a static contradiction is Broken; a missing Wrath tap arm is Missing; insufficient inspection is Unknown. Existing or reported tests are identified separately, never counted as accepted connected behavior.

Every behavior requires a pinned source/binary/profile, intended account/character and server-side outcome. A UI animation, sent packet, item-push notification, or matching static SQL does not establish authoritative state or persistence. Reconnect/persistence refers to the same declared character, not whatever character happens to be first in an enumeration.

Case notation: N = normal flow; R = refusal/malformed/stale/duplicate flow; T = transfer/scope transition; P = logout/re-entry/persistence. Where a behavior itself is transient, P means clean reconstruction/reset rather than saving the transient action.

Pinned scenario from OC: quest 6, Deputy Willem 823/base spawn 79942, Garrick 103/base spawn 80247, required item 182, reward choice 0/item 6076, Fireball 133, eligible human mage. Quest 5261 is the explicit-accept control because quest 6 has AUTO_ACCEPT in base SQL. Real character state, actual live DB/spawns/loot/flags, reachability and source/profile identity are not established by this inventory.

## Source map

Paths below are relative to `D:/Projects/project-b-client` unless an absolute server path is given. Use named functions at the pinned commit because line numbers move during OC work.

| Ref | Existing owner / source |
|---|---|
| S1 | `crates/benilla-app/src/wrath.rs`: WrathControl, ownership/pick admission, parked run loop, roster_from |
| S2 | `crates/benilla-protocol-wrath/src/gameplay.rs`: parse_char_enum, typed builders/readers, ServerEvent |
| S3 | `crates/benilla-protocol-wrath/src/session.rs` and `reducer.rs`: phases, delivered fields, world/session identity, authoritative replica |
| S4 | `crates/benilla-app/src/wrath.rs`: wrath_apply_world, build_digest, scope_is_older, wrath_dispatch_events |
| S5 | `wrath.rs`: wrath_tap_commands, shared WrathOutbox, wrath_stream_movement; `benilla-app/src/player/**` |
| S6 | `wrath.rs`: push_player_inventory_fields, push_item_fields, apply_item_world; existing ItemObject/ObjectStore/Inventory/BagCache owners |
| S7 | `gameplay.rs`: read_item_info, loot/item-push/quest readers; `benilla-protocol-wrath/src/cast_failure.rs` |
| S8 | `benilla-app/src/spell/**`, `ui_action/**`, `net/handlers.rs`, donor quest/loot/inventory owners, selected SessionEvent handlers |
| S9 | `benilla-app/src/net.rs`: stock ClientCommand variants, including item mutation and corpse/recovery commands |
| S10 | `benilla-ui/src/script/{target.rs,addon_gate.rs,event.rs,wrath_spell.rs,wrath_unit.rs}`, `framexml.rs`, `loader/**`, `benilla-app/src/ui_script/**`: selected host identity/API/event contract; Astra source follow-up through `b6d427e8` |
| S11 | Pinned server: `D:/WOW/WM_BridgeLab/src/azerothcore/src/server/game/Handlers/{Item,Spell,Quest,Movement,Character}Handler.cpp`, `Entities/Item/ItemTemplate.h`, `Entities/Unit/UnitDefines.h` |
| S12 | `docs/architecture/architecture-review-2026-10-26.md` R01–R10, latest OC delivery checkpoints and the scenario checkpoint |

## Entry and character selection — issue 24 and full account gate

| ID | Behavior | Source assessment | N and R cases | T and P cases / dependencies |
|---|---|---|---|---|
| E01 | Authenticate the intended account | Partial, S1; credentials from protected environment | N correct account/endpoints; R invalid/absent credentials and unreachable server produce a usable visible result | P no credential disclosure or stale worker; account ownership must be pinned |
| E02 | Decode and display the real roster | Partial, S1/S2; count-driven 23-slot enumeration | N zero/one/multiple records and appearance; R truncated record/count or failed enumeration does not invent a character | P fresh roster after logout; no prior-scope appearance reuse |
| E03 | Enter the intended character on first boot | Partial; Auto selects the first record in S1, not the scenario's declared mage | N explicit intended selection; R empty roster/unsuitable first record cannot silently become the scenario character | P same GUID must be reselected; initial selection remains a full-client gap |
| E04 | Re-enumerate in parked character select | Partial, S1: Enumerate → CharacterList with cause | N request yields current roster; R stale asks outside CharSelect are refused without killing the parked link | P repeat after clean logout and changed roster; O1 prerequisite |
| E05 | Validate an Enter World pick | Partial, S1 validates against the current enumeration | N picked known GUID sends player login; R removed/unknown/stale GUID does not enter another character | T prior session retired first; P fresh roster validation each time |
| E06 | Establish received self/world state | Partial, S3/S4 login phase, self GUID and digest | N server confirms map/position and player ownership; R login failure/incomplete self state stays ineligible | T no old-map entities/observations; P received state rebuilt, not cached as authority |
| E07 | Present the actual player and nearby actors | Partial, S4 plus profile/M2/SKIN source | N actual GUID/display/appearance/body and player camera; R missing assets diagnosed instead of accepted cubes | T remove/recreate by world and object generation; P consistent appearance restoration; issues 19–22 |
| E08 | Keep donor and Wrath UI host contracts explicit | Partial source integration, S10; explicit target/dialect/interface, production selection and selected addon API paths; full host remains incomplete | N 3.3.5 API/event/addon identity matches behavior; R unsupported interfaces fail explicitly | T no stale glue/game host state; P addon/settings state restored; ADR-0001 remains Proposed |

## Movement and targeting — issues 23–25

| ID | Behavior | Source assessment | N and R cases | T and P cases / dependencies |
|---|---|---|---|---|
| M01 | Walk/run forward/backward and stop | Partial, S5; ordinary direction bits coincide | N server accepts direction/pose/stop and controller agrees; R rooted/control-lost/inactive input sends no invalid move | T old outbox cleared; P fresh time/flags/self GUID after entry |
| M02 | Strafe and turn | Partial, S5 edge opcode selection | N left/right/stop transitions reach authoritative pose; R simultaneous edges do not leave stuck motion | T scope-specific controller; P controls return neutral |
| M03 | Jump and land | Broken, S5/S11/R01: donor falling bit reused as Wrath falling | N correct Wrath falling flag, launch/fall tail and landing; R malformed/invalid jump refused without invented landing | T clear local movement history; P no old fall state |
| M04 | Swim and leave water | Broken, S5/S11/R01 maps swimming to flying | N real liquid boundary, correct swim flag/pitch/speed; R no unauthorized flight/unsupported tail | T new-map water/controller state; P correct received pose; issue 21 |
| M05 | Apply server correction at rest | Partial, S4/S5 correction rule | N authoritative correction updates stopped player; R do not classify a falling player as stationary via wrong masks | T server world identity before correction; P fresh correction origin |
| M06 | Reconcile while moving | Unknown full behavior; S4/S5 only partial rule inspected | N bounded disagreement during input; R corrections/teleports do not oscillate or bypass validation | T teleport/loading cancels incompatible prediction; P reconstruct from server |
| M07 | Traverse route terrain, WMO and water | Partial source dependencies; no accepted route | N Willem→Garrick and back across required structures/tiles; R blocked/colliding path does not tunnel/fly around | T adjacent tile loads coherent; P correct location/reachability; issues 19–24 |
| M08 | Use transport/forced/flight motion | Missing/partial selected path: S5 returns for donor transport; broader modes not established | N explicit transport block/forced move acknowledgements; R unavailable transport/flight authority refused | T transfer/re-entry handles mover ownership; release family remains blocking beyond first route |
| M09 | Select/clear an observed target | Partial, S5 SetSelection and S3 target state | N server target/clear reflected; R unstreamed/stale GUID not admitted | T target clears with incompatible scope; P no retained stale target |
| M10 | Bound motion without losing actions | Broken, shared outbox R03; reply queue R04 | N movement can coalesce only replacement poses; R overload returns defined results rather than removing quest/cast/logout | T terminal barriers survive backlog; P no old intent replay; prerequisite for reliable loop |

## Combat and resources — issue 25

| ID | Behavior | Source assessment | N and R cases | T and P cases / dependencies |
|---|---|---|---|---|
| C01 | Start/stop baseline attack on selected enemy | Partial, S2/S5/S8 | N authoritative attack start, damage and stop; R dead/out-of-range/facing refusal matches UI | T old victim/actions invalidated; P attack does not resume accidentally |
| C02 | Cast Fireball 133 at the actual target | Partial, S2/S5; unit target builder | N learned eligible spell follows server start/go; R missing spell, dead/stale target and resource shortage show real refusal | T cancel old target/cast; P current spell rank must come from server |
| C03 | Preserve full received spell target blocks | Partial source from ccb25a5a, S2/S8; 2026-12-09: corpse masks (`TARGET_FLAG_CORPSE_ENEMY/ALLY`) now resolve the one object guid as the unit (`a_corpse_target_keeps_its_object_guid_as_the_unit`) | N unit/item/object/source/destination and conditional payload decoded; R unsupported/malformed masks cannot shift later fields | T caster/target scope retained; P transient casts cleared |
| C04 | Explain cast failure by meaning | Partial, S7 maps Wrath reasons and arguments | N correct message/argument for known failure; R unknown reason logged/generic, never foreign numeric passthrough | T old failure cannot cancel new-scope cast; P no persistent stale error |
| C05 | Interrupt the right caster | Partial, S2/S8 caster-keyed SpellFailedOther | N self or nearby caster animation/cast clears; R remote interruption must not fail player's different cast | T old caster GUID/generation excluded; P pending cast cleared |
| C06 | Render server melee/non-melee outcomes | Partial source from 3755ed88, S2/S8 | N real damage/absorb/resist/block and combat log; R conditional hit flags and malformed sub-blocks handled | T stale damage cannot change new world; P health reconstructed, not replayed logs |
| C07 | Render periodic effects and resources | Partial source from 3755ed88; selected periodic forms | N damage/heal/energize/mana-leech reflect server values; R unknown aura log shape rejected | T ticks follow scope; P persistent effects require aura reconstruction, not log history |
| C08 | Reconstruct and update cooldowns/channel timers | Partial, 3ef23b0f adds deltas/self-channel events; initial spell cooldown payload still discarded | N initial plus deltas and channel end; R rejected cast does not invent/reset cooldowns | T cancel appropriate timers; P current server cooldowns survive re-entry accurately |
| C09 | Reconstruct and update aura state | Partial, 160d648e adds reducer/digest/projection; 2026-12-09: `SMSG_AURA_UPDATE_ALL` now replaces the held set (omitted slots and receipts dropped, focused reducer test), durations are presented and Wrath slots reach 128 (the 48-slot donor mirror is intentional) | N add/update/remove stacks, duration, caster and dispel identity; R unsupported slots/flags refused | T scoped cleanup; P initial aura state restored from server |
| C10 | Observe combat completion and objective credit | Partial, S2/S3/S8 plus quest update | N actual Garrick death and server quest state; R no credit/damage synthesized from attack animation or loot UI | T stop old combat; P server quest state, health/power and item state retained |

## Quest and inventory — issue 26 and full economy gate

| ID | Behavior | Source assessment | N and R cases | T and P cases / dependencies |
|---|---|---|---|---|
| I01 | Open Willem gossip/quest menu | Partial, S2/S5/S8; gossip menu ID retained and delivered | N correct text/options/quest rows; R stale NPC/menu or code rejected explicitly | T menu invalidated by scope; P freshly queried menu |
| I02 | Query quest 6 with AUTO_ACCEPT behavior | Partial, S2/S5; static flags only | N actual server auto-accept path recorded; R already-completed/ineligible/full log unchanged | T quest state owner stays server; P real quest log rebuilt |
| I03 | Explicitly accept control quest 5261 | Partial builder/parser, S2/S5 | N wire divider and server acceptance; R duplicate/ineligible accept cannot duplicate state | T no queued old-scope acceptance; P authoritative log retained |
| I04 | Show objective progress and held item count | Partial, S3/S4/S6/S8 | N kill/item/log updates reach stock surfaces; R stale update cannot invent completed objective | T inventory/log projection coherent; P real counts after re-entry |
| I05 | Open Garrick loot response | Partial, S2/S7 | N item 182 slot/type/property payload shown; R no-loot/wrong GUID/server refusal visible | T close invalid corpse window; P corpse availability re-queried, not cached |
| I06 | Autostore the chosen loot slot | Partial, S2/S5/S6 | N removed slot plus actual item object/player slot update; R full bags/duplicate/stale slot does not create an item | T no stale loot command; P actual item retained once |
| I07 | Query complete item template | Partial; 430c4ce7 repairs R02 with two damage triplets. Stats count still clamps at 64; full malformed/count fidelity not established | N item 182/6076 fields, strings and use data align; R count/truncation rejected instead of clamped/misaligned | T template identity stable but scope references rebuilt; P correct tooltip after reconnect |
| I08 | Replicate item/container create/update/delete | Partial, S3/S6 | N GUID, stack, durability, enchant and owner fields map; R missing/deleted owner/item cannot resolve as another object | T preserve only appropriate received inventory, teardown scope safely; P reconstruct from server |
| I09 | Resolve bags and count quest material | Partial, S6 and existing Inventory/BagCache owners | N item 182 in backpack/bag reaches held count; R missing container/slot and split updates handled without duplicate count | T cache invalidated/rebuilt with owner identity; P exact counts after re-entry |
| I10 | Use/equip/swap/split items | Missing Wrath tap arms at anchor: S9 variants fall through S5 default | N existing UI commands reach correct 12340 builders/results; R locked/full/ineligible/duplicate operations visibly refused | T no old mutations replay; P final authoritative slots/counts retained |
| I11 | Access complete required inventory/bank attributes | Partial with deliberate loss, S6/R06 | N all 28 bank slots/seven bank bags and required enchant/suffix data addressable; R unsupported state remains a blocker | T owner/generation fidelity; P no hidden/truncated persistent state |
| I12 | Request completion/reward panel | Partial, S2/S5/S8 | N held head enables actual server completion; R missing head/ineligible choice does not fabricate panel success | T pending panel/cast scope invalidated; P quest state from server |
| I13 | Choose reward 0 and receive item 6076 | Partial with R02/R03 dependencies | N one authoritative pants object, slot and completed quest; R repeated/invalid reward request gives no duplicate reward | T admitted/result correlation; P retained reward/consumed head/completed quest |
| I14 | Abandon/fail/restore quest state | Partial/unknown; complete abandon/timer-failure/log-removal source chain was not established in this inventory | N abandon/timer failure and log removal; R invalid quest/stale slot refused | T quest owner not replaced by UI cache; P final log/credit remains authoritative |

## Death and recovery — issue 27

| ID | Behavior | Source assessment | N and R cases | T and P cases / dependencies |
|---|---|---|---|---|
| D01 | Enter authoritative dead state | Partial; e0be0d95 adds PLAYER_FLAGS ghost projection to existing death owner | N server death disables invalid actions and presents actual state; R zero/unknown health not conflated with a complete death transition | T corpse/ghost/world state coherent; P dead state restored |
| D02 | Release spirit | Partial, e0be0d95 adds one-byte Wrath RepopRequest, S9/S5 | N release reaches server and ghost state; R alive/duplicate release refused | T map/ghost transition acknowledged; P correct ghost/corpse state |
| D03 | Locate corpse | Partial, e0be0d95 adds CorpseQuery request/result, S9/S5/S2 | N server location/map identifies own corpse; R absent/wrong corpse does not invent a marker | T cross-map corpse representation; P correct corpse identity |
| D04 | Reclaim corpse with delay/range rules | Partial, e0be0d95 adds reclaim and delay path | N eligible reclaim restores server state; R premature/distant/wrong GUID refused | T stale corpse scope excluded; P no duplicate recovery |
| D05 | Accept/decline resurrection | Partial, e0be0d95 adds offer/answer/self-res/healer paths; `SMSG_RESURRECT_FAILED` needs no app change: the reference handler (`0x006CE470`) only calls `CGGameUI::UpdateActivePlayer()`, whose alive/dead state the descriptor-driven death feed already derives, and AzerothCore registers the opcode `STATUS_NEVER` | N actual request, answer and resource state; R stale/declined/invalid resurrector respected | T no obsolete request acceptance; P server life state restored |
| D06 | Refuse incompatible combat/item actions while dead/ghost | Partial local donor owners; complete Wrath refusal path Unknown | N allowed ghost actions; R attack/cast/loot/equip restrictions follow server and selected UI | T override/transfer clears pending actions; P no deferred invalid commands after revival |

## Death edge cases (2026-11-23)

Instance-bound corpse and pet death/revive edges added for issue 27 acceptance 5. Source owners
are the existing app owners; every behavior here is source-only and **live-only** for proof. No
live client/server run, invented offset or visible result is claimed.

| ID | Behavior | Source assessment | N and R cases | T and P cases / dependencies |
|---|---|---|---|---|
| D07 | Instance-bound corpse: the corpse map differs from the display map | Partial — source owner OpenCode (`death/net.rs::on_corpse_query` / `corpse_query`, `death/mod.rs` corpse-run range gate); proof live-only | N `on_corpse_query` reads the `MSG_CORPSE_QUERY` answer's `found`, `display_map`, `position`, `corpse_map` and `corpse_query` latches a `CorpsePoint` with those fields; the `death/mod.rs` range gate compares `display_map == corpse_map` and fires `CORPSE_IN_INSTANCE` at a dungeon entrance when they differ | R `on_corpse_not_in_instance` raises `ERR_CORPSE_IS_NOT_IN_INSTANCE` on the instance entrance's refusal (`SMSG_AREA_TRIGGER_NO_CORPSE`) | T `display_map` routes to the entrance while `corpse_map` is kept unadjusted for the marker | P live-only: accepting the marker/route needs a live ghost whose corpse lies on a different map; static source only |
| D08 | Pet death and revive | Partial for dead-pet gating/refusals, Missing for the Revive Pet command — source owner OpenCode (`ui_pet/usable.rs::actions_usable`, `ui_action/cast_fail.rs`, `spell/cast_target.rs`); proof live-only | N `actions_usable` reads the pet's stun/confuse/flee flags and never its health (`ui_pet/usable_tests.rs::a_dead_pet_is_still_usable`); dead-pet assist leg in `spell/cast_target.rs` | R `ERR_PET_SPELL_DEAD` / `ERR_PET_SPELL_TARGETS_DEAD` in `ui_action/cast_fail.rs`; `SMSG_PET_TAME_FAILURE` decoded as `PetTameFailure` (`events.rs`) is the only decoded refusal | T no `CMSG_STABLE_REVIVE_PET` verb (`messages/stable.rs`) and no PetRevive `ClientCommand` in `ui_pet`; AzerothCore's `HandleStableRevivePet` only logs "Not implemented" (`NPCHandler.cpp:634-637`), so the verb would have no server effect | P live-only: accepting any dead-pet revive outcome needs a live client+server; no live proof |
| D09 | Transport-bound corpse: the corpse rides a transport | Missing at source — no owner: `CorpseLocation` (`messages/death.rs`) and the Wrath reader (`benilla-protocol-wrath/src/gameplay.rs::read_corpse_query`) keep `found`, `display_map`, `position` and `corpse_map` only; the packet's trailing transport guid is dropped. Reference owner `CGGameUI::GetCorpsePosition` (`0x0051F430`) transforms by `MovementGetTransportMtxX` or sends `CMSG_CORPSE_MAP_POSITION_QUERY`; no client writer for that opcode exists | N a corpse on a transport reaches the ghost at the transport's world position; R a stale or unstreamed transport object falls back to the stored corpse position and re-asks at most every 30 s | T the transport matrix is applied once, never to a stale stored position; P live-only: the marker/range on a moving transport needs a live client+server |

## Logout, transfer and re-entry — issues 24/26/27 and operational gate

| ID | Behavior | Source assessment | N and R cases | T and P cases / dependencies |
|---|---|---|---|---|
| R01 | Request/cancel clean logout | Partial, S2/S5/S1 | N actual logout response/countdown/cancel; R combat/invalid logout refusal visible | T cancel old queued actions; P char select and next entry coherent |
| R02 | Retire old worker/publisher before admission | Partial source through df8c7527, S1 | N cancel/join/drain precede replacement; R timeout keeps tracked retirement, panic produces terminal diagnostic | T no overlap; P one worker/publisher ownership chain |
| R03 | Return to character select and re-enter same GUID | Partial parked source, S1 | N fresh roster/pick/login; R removed/stale GUID refused without killing link | T terminal events drained before new channel; P item/quest/state checked on intended GUID |
| R04 | Handle connection loss separately from logout | Partial explicit no-retry parked/lost policy | N visible disconnected UI; R no invisible redial/worker overlap or accidental first-character fallback | T teardown incompatible state; P future recovery must choose correct identity |
| R05 | Process map/world transfer and acknowledgements | Partial, S3 phases and S4 scope | N correct loading/worldport acknowledgement; R update tail/stale commands rejected | T same-map new instance still changes world generation; P current world reconstructed |
| R06 | Reject stale replies without accepting premature new scope | Partial tagging/ordering, S4; newer replies currently allowed | N matching reply delivered once; R older/forced/newer interleavings scrutinized | T no old damage/menu/item update or terminal into new world; P no cross-session replay |
| R07 | Survive bounded overload/shutdown | Partial lifecycle; Broken action overflow and unbounded replies, S1/S5/R03/R04 review | N prompt stop/cancel and coherent visible terminal; R backlog never silently discards critical actions or grows without bound | T terminal barrier survives queued traffic; P no lingering worker/intent |
| R08 | Retain quest reward and restore usable UI | Unknown connected persistence; depends on I04–I13 and E08 | N same character has quest completion, head consumed and pants retained; R interrupted/duplicate/failed turn-in preserves actual server state | T correct caches cleared/refilled; P spellbook/cooldowns/auras/action bars/options consistent |

## Existing check linkage and missing proof

Source-only linkage, not passing results:

- E02: `gameplay.rs::tests::{char_enum_count_then_build_enum_data_records,char_enum_parses_two_records_and_takes_the_count_along,char_enum_refuses_a_record_cut_short}`.
- E04/E05/R03: `wrath.rs` parked-command tests and `the_wrath_record_translates_onto_the_stock_roster_record`.
- C02/I03/I05: gameplay target/accept/loot parser tests plus `wrath.rs::command_tap_tests::stock_commands_become_the_335_messages`.
- R02/R05: `wrath.rs` cleanup regression `terminal_scope_loss_clears_ecs_and_input_without_a_digest`; reducer/session inline tests exercise component invariants, not full reconnect/persistence.
- Donor UI shape/surface gates validate their declared 1.12 reference. They are not Wrath host acceptance.

The earlier OC build/test reports apply only to their recorded revisions and exclusions. None of these source references proves current compilation, actual server packet acceptance, visual correctness or the pinned scenario. Most rows do not yet have a reviewed normal/refusal/transfer/persistence test chain. That absence must stay visible rather than count as WORKING.

## Dependency-ordered implementation children

These are refinements under existing issues, not duplicate tickets or new permission grants:

1. Issues 23/25/26: repair R01 movement flags and R03 critical-command admission; verify the source repair for R02 item alignment in 430c4ce7 under an applicable check grant. M03/M04/M10/R07 remain concrete source blockers; I07 acceptance is unverified.
2. Issues 24/26: establish intended-character boot/re-entry selection and bounded terminal/scope ordering (E03/R02–R06). Do not prove persistence on a different enumerated character.
3. Issue 25: build on 3ef23b0f/160d648e; finish initial cooldown reconstruction and aura duration/slot/flag fidelity, then rejected/interrupt cases and outcome/UI mapping (C02–C10). An initial aura/descriptor projection is not full Wrath coverage.
4. Issue 26: complete actual item/container count and reward ownership; add required item mutation intents and full bank/attribute fidelity as separate cohesive children (I06–I13).
5. Issue 27: validate the e0be0d95 release/corpse/reclaim/resurrection path, complete explicit refusal/edge cases and then connected recovery (D01–D06).
6. Issues 19–24: finish profile/model/WMO/liquid/collision route dependencies in parallel source work; do not replace the connected route with a camera demo.
7. Issue 18: selected-mode UI/addon host behavior and the unenumerated broad baseline families remain release blockers. The first-loop inventory does not close them.

No new behavior is accepted by this inventory. Source changes use exact ownership claims and cohesive commits. Build/check/graphical/lab/WM evidence remains separately gated. Full stock-client replacement remains mandatory; use no completion percentage derived from these 56 rows.

## Reconciliation and provenance

Astra UI reconciliation through `dd316dd3`: production glue/game creation selects an explicit Wrath target, addon dependency gates use interface 30300, and the host selects the Lua 5.1 dialect while retaining vanilla defaults. Source now connects addon chunk name/private namespaces, explicit handler arguments plus legacy globals, named XML handlers, post-hooks, frame attributes (including XML), shared sizing, selected tooltip/spell/resource APIs and targeted addon whispers. E08's original fixed-version contradiction is superseded by these inspected paths. Acceptance remains UNKNOWN: coroutine support, complete collector/client API fidelity, secure execution, native cast/aura UI consumption, atomic cross-host asset reload, full installed-addon loading and runtime/rendered behavior are not established. This updates one source-support row, not the 56-row denominator or any release percentage. OC's current uncommitted native contract is not accepted by this update.

Loader continuation through `b6d427e8`: explicit Wrath template lists now flow through runtime admission, recursive expansion and inherited layout levels (`16b37928`), inline anchor offsets survive deferred resolution (`1bc1f73c`), and parentKey publishes existing child wrappers before frame OnLoad (`b6d427e8`). Consumers were traced from installed Bartender4 and Questie/GatherMate XML plus the target ActionBarFrame.xml/UI.xsd. Secure action authority and animation/specialized-builder completeness are not established by these source repairs. No execution evidence or acceptance status changed.

Native UI continuation: `8ee9a66f` consumes `f8a1993b`'s seven-resource observed-state accessor and active type; `4b08d118` adds Wrath-only cast listener admission consistently across registration, unregistration and all-events registration. These do not deliver native cast getters/events or establish connected resource behavior. The Astra UI-host checkpoint records the remaining cast clock/identity contract and the lossy mutually exclusive target-context projection found in the new native source. Compilation, event delivery and all behavior acceptance remain UNKNOWN.

Source-inspected follow-ups: 3ef23b0f adds cooldown list/event/clear/item deltas and player-gated channel events; 160d648e adds ordered aura state and a shortened descriptor projection; 430c4ce7 reads the correct two item damage records; e0be0d95 adds the death command/result path and ghost flag projection. Initial spellbook translation still supplies empty cooldowns; aura durations and upper slots remain gaps. Movement flags and shared action/movement eviction remain as described in the original source review. No build, test or live proof was added by this reconciliation.

The initial inventory/audit/handoff documents were swept from the shared Git index into OC's e0be0d95 commit while Astra authored them. They are Astra-owned content despite that commit title. Follow-up 07e1aefe refines the handoff schema names; this reconciliation is a later explicit-path document commit. History is preserved and no OC source is reset or amended. Do not infer the author of each staged document from the mixed commit title.

2026-10-27 Astra source continuation supersedes the earlier absence of coroutine machinery and cast getters/events: `7897e642`, `6a9965c1`, `1368a420` and `f4552cf0` add rooted real thread values, suspended contexts/upvalues/GC and the explicit Wrath coroutine library. `1fbd4010` connects UnitCastingInfo/UnitChannelInfo to the existing scoped native mirror; `9cf1594b` feeds its native cast/channel lifecycle into the hosted Wrath event path using the same attempt IDs. This establishes source paths only. These commits have no compiler/test/runtime evidence. Coroutine edge behavior, scheduler/host admission, reload/transfer/teardown, exact cast timeline fidelity, unknown interruptibility, complete unit-token/event coverage, aura UI, secure execution and installed-addon behavior remain open. The detailed cases and limitations are in the existing Astra UI-host checkpoint. No behavior row is promoted to WORKING, no full-replacement gate closes and no percentage is derived from these commits.

Native aura/resource continuation: `703d238b` reads full native slots into Wrath aura tuples and filtered queries; `d11013d9` reuses the existing aura tooltip builder/cache with native identity and caster level; `b7ec8f41` reuses the established reverse unit-token resolver; `ce6ac75b` connects native full-slot change notifications; `1783b6e0` admits runic-power listeners and emits scoped power/type notifications from the existing native seven-pair read model. These are Wrath adaptations of the inherited vanilla client, not implementations of previously absent whole client subsystems. Aura expiration/identical refresh anchors, RAID/stealability/consolidation policy, out-of-range group raw resources, individual rune state/cooldowns, focus/vehicle token support and connected UI/mod behavior remain incomplete. Native expirations are unavailable rather than renewed from query time. These commits remain uncompiled and untested; no behavior acceptance is promoted.

Native aura availability review at db63ec50: both producers currently derive Known/empty from an existing object entry whose aura vector may only have been default-initialized. The reducer does not record receipt of an empty full snapshot, distinguish full replacement from delta merge, or retain refresh clocks/revisions. The checked AzerothCore self-init path sends create followed by a forced aura snapshot; remote empty snapshots can be omitted. Exact source counterexamples and the native-owner repair contract are in the UI-host checkpoint. Therefore unknown-versus-observed-empty, complete full-snapshot reconciliation and aura timing are not accepted from schema/helper round-trip evidence. No live failure is claimed.

Verification supersession at e3c83d90: OC's adc8a631 now propagates per-generation aura availability and full-snapshot receipt edges through both producer paths; it gates the UI query until observation. Astra's newly authorized one-time pass confirms the current app compiles with warnings. Completed Lua/mlua suites passed; the UI suite has 3321 pass / 3 fail / 1 ignored, matching the prior census-path/timezone assertions. It is not a green full suite; doctests/later targets were not reached. Exact logs are retained in the 2026-10-27 verification folder. Initial cooldowns, identical delta refresh timing, expiration/replacement policy, actual Wrath host test admission, native/live/UI integration and rendered acceptance remain open. No behavior row or full-replacement gate is promoted from these checks.

Later source-only UI continuation: c1de419f adds aura-availability notification when slot payloads stay empty. 679c92ec adds Wrath-only strsplit/strtrim/strjoin/strconcat through the existing VM/string owners; GetCVarBool now reads the existing applied CVar mirror in explicit Wrath mode. The string/CVar compatibility contracts use target FrameXML consumers plus explicitly identified independent Elune/Wowless behavioral references, not exact target-binary proof. These later changes have no compiler/test/runtime evidence. The receipt-bound aura expiration/event/tooltip integration remains in three claimed uncommitted Astra UI files, pending OC's native receipt dependency. Wrath spellbook rank-collapsed tab counts and slot translation, passive/selection API names and broader CVar defaults remain open; no installed-mod, connected UI or replacement acceptance is promoted.

Verification/source supersession: the new explicit one-time pass at 29ff13f9 checked benilla-lua/mlua/ui successfully and ran existing suites once. Completed Lua/mlua suites passed; UI 3322 passed / 2 failed / 1 ignored. The census caller-path assertion now passes; the same two timezone assertions remain. Total 237.7s, no timeout or reruns; doctests/later targets were not reached. This compiles the committed string/CVar/allocation repairs without proving their complete target behavior. OC's 6feb5d4d supplies the native receipt dependency; Astra's c002a798 now commits the three previously pending aura UI consumers. That later integration is excluded from this verification pin and remains unverified by Astra. See .scratch/project-b/verification/2026-10-27-astra-ui2/summary.md and the UI-host checkpoint. No connected, rendered or full-replacement acceptance changed.

Existing Wrath host-fixture source correction after e9d61d4d: the same smoke case now chooses Wrath335, requires an explicit profile/manifest, validates the selected TOC interface and loads the real TOC prefix through PlayerFrame.xml without shared-loader stand-ins. It refuses loader warnings/errors/missing files and corrects the target health-bar name. This fixture has not been compiled or run after the edit. Its prior vanilla-mode/possibly skipped result cannot be promoted into a Wrath pass; future acceptance requires BENILLA_REQUIRE_DATA=1 and retained data-admission output. Actual API gaps, including the current CVar-table gap, remain failures to resolve, not stubs to add. No new test case or live acceptance is claimed.

Focused host execution supersession at 404cea29: one explicitly authorized, required-data wm-hd invocation compiled the app test target and ran exactly one smoke case. Wrath335/interface30300/profile admission succeeded, then Constants.lua:87 failed on missing FillLocalizedClassList. No PlayerFrame, manual event or CVar assertion was reached. Result 0 passed / 1 failed / 6601 filtered out, 680.8s total under 20 minutes, no timeout/rerun. Evidence is retained under .scratch/project-b/verification/2026-10-27-astra-wrath-smoke/. E08 remains blocked by actual host initialization; prior source-only statements about fixture/aura-consumer compilation are superseded for this pin, while semantic/native/live/mod/rendered/full-replacement acceptance stays open. No new test case or graphical/socket/WM/server/DB operation was performed.

Class-list/Lua follow-up at f70be142: FillLocalizedClassList is now installed for both Wrath VMs,
with an explicit real-catalog publication seam, separate gender labels and target locale handling.
OC's actual catalog/bootstrap publication is still required; no synthetic list or success fallback
was added. Wrath table boundaries and binary/localized formatting were also repaired. One fresh
authorized 20-minute-bounded check/existing-test pass consumed 272.2s: check passed; completed
Lua/mlua suites passed; UI had 3,322 passed, the same two known timezone/date failures and one
ignored. No new cases/files or reruns. See ../verification/2026-10-27-astra-ui3/summary.md.
This is compilation/inherited regression evidence, not a passing real-data app smoke or direct
new-Wrath-branch acceptance. E08 and all connected/rendered/full-replacement gates remain open.

Event-admission follow-up at 2318d773 (outside that verification pin): 47 additional event names
observed in the pinned target UIParent and unit-frame files now register in the Wrath in-game
VM rather than being silently dropped. Existing donor/glue catalogs are unchanged. This is
listener admission only; event producers, payload contracts and complete addon/native event
coverage are not established. No test/build/runtime run covered this later source addition.

Installed-addon event-query follow-up: IgnoreMore 1.1.1 and Details source on the selected install
demonstrates calls to GetFramesRegisteredForEvent and Frame:IsEventRegistered, both previously
absent. The Wrath host now supplies ordered frame varargs and boolean membership over the
existing registration owner, preserving cached wrapper identity and unregister behavior.
See the UI-host checkpoint for exact file hashes and independent behavioral reference.
No addon was executed or modified; no compile/test run covered this later addition. This closes
two source-level API omissions, not the installed-addon workflow or full-replacement gate.

Mouse-over source follow-up: target UIParent's MouseIsOver forwards directly to the previously
missing Region:IsMouseOver. Wrath now supplies both frame/region arms using the existing
resolved layout, scale and cursor owners, so the same method reaches textures/fontstrings.
Installed Bagnon/Bartender4/HandyNotes/Questie/Details wrapper call sites motivated this repair.
No hover-frame substitution, fake geometry or addon execution was added. The strict-edge and
optional-offset policy uses a documented independent compatibility implementation derived
from 4.3.4; exact 12340 ABI remains unproven. This later source is outside the f70be142 test
snapshot and has not been compiled/tested. Stock-map, dropdown, installed-mod and full-release
acceptance remain open.

Installed Questie setter follow-up: the selected LibUIDropDownMenu copy calls SetShown and
SetEnabled without supplying a shim. The Wrath fork now exposes these installed-mod extensions
through existing frame/region visibility and Button/CheckButton enable owners, preserving
Lua truthiness and vanilla's method tables. No stock 12340 method-presence claim is inferred
from this modern library requirement. Its Get/SetMotionScriptsWhileDisabled and broader helper
requirements remain open. No compile/test/addon/UI run covered these later edits and no secure-
frame or installed-mod workflow acceptance follows from the setters.

Disabled-button motion source follow-up: the Wrath installed-mod extension now has a real
per-button flag, getter/setter, inherited XML attribute application and script-only hover
dispatch. It allows the disabled-control tooltip enter/leave scripts without enabling button
input or normal visual tails, and uses existing removal/window-exit cleanup. Branch choice is
captured before Lua callbacks; Wrath enter admission is read after the prior leave handler.
This addresses the recorded source-level motion dependency, not Questie's broader helper,
template/mixin, secure-UI or workflow acceptance. Reference semantics are explicitly from an
independent 4.3.4-derived compatibility implementation. Compilation and new targeted behavior
cases have not run; the earlier f70be142 verification does not cover these later sources.

Reference refinement: the pinned independent ClassicAPI raw 3.3.5 registration dumps report
IsMouseOver, IsEventRegistered, GetFramesRegisteredForEvent and both motion-script methods as
target APIs. This supports presence separately from their installed-mod call sites; it does
not prove callback, edge, coercion or error behavior. Astra has not locally verified the dump's
binary or executed these paths. SetShown/SetEnabled remain separately labeled installed-mod
extensions. See the UI-host checkpoint for the pinned files and reported native addresses.

Metadata locale counter-evidence after OC b543578d: the SQL-label-derived interleaving map
contradicted the pinned binary loader and World::DetectDBCLang's direct race-name indexing.
Astra corrected only the clean locale helper to slots 0..8 and the class source comment;
both class/race consumers use the helper. No app/runtime interface or parser layout changed.
See ../checkpoints/2026-10-27-astra-oc-metadata-source-review.md for the source chain and
owner documentation still requiring reconciliation. The source defect is repaired, but no
compile/test/non-English data or real host acceptance ran after it. Owner WIP is preserved.

Authorized regression supersession at b52ad4d3: exactly eight new cases in the existing UI
target source file, then one check and one UI library test invocation in a clean pinned
checkout. Check passed; UI: 3,329 passed, three failed, one ignored. Seven new cases passed
(class projection, Lua boundaries, event queries, geometry, disabled motion, inherited XML,
re-entrant enter lifecycle). The eighth exposed SetShown missing from texture/fontstring leaf
tables; 67511a2a repairs only that publication in source. The failing test remains intact and
the repair was not rerun. The two other failures are the known timezone expectations.
Evidence and exact scope: ../verification/2026-10-27-astra-ui4/summary.md. No app, real-profile
bootstrap, installed-addon, graphical/live, WM or full-replacement acceptance changed.

Installed-mod item-query continuation: b4ba2d25 admits Wrath spell hyperlink tooltips through
the existing spell renderer; 99928786 adds the Wrath GetItemInfo eleven-value projection and
GetItemIcon over the existing cache, plus heirloom query/link color; 86e2b776 separates real
Wrath gem/property link positions; 91c381f1 makes quest/craft/trade-skill template link producers
target-aware. Source only, no check/tests/new cases. This closes concrete source mismatches
seen in installed WM spellbook/spellmaking and Bagnon consumers, not their runtime acceptance.
The app's live-object link producer still emits donor payloads, negative suffix scaling and
Wrath tooltip line-law coverage remain incomplete. Exact consumer/owner dependencies and
evidence are in ../handoffs/2026-10-27-astra-wrath-item-query-consumer.md. No acceptance row or
whole-project percentage is advanced from these commits.

Live-item presentation follow-through: 535ac85f emits proper Wrath links in the five production
container walks; 98e00eed does the same for own equipment/equipped bags/bank-bag items and
target-aware template-only ammo. The existing projected ObjectFields supply permanent/socket
enchants, property/seed and identity; the actual UiScript target selects format and the player
store supplies render level. Donor resolver/tests and event/lock owners are unchanged. No
compile/test/runtime result is claimed. Native projection still drops four bank slots, one
bank-bag slot and five item-enchant slots; inspect/trade/loot/auction links and negative-suffix
scaling remain open. See the updated item-query handoff for exact boundaries and counter-evidence.

Spellmaking source continuation at 74a250ba: GetSpellCooldown(spellID/name) in Wrath mode now
reads the existing cooldown owner through the lent host and shared UiClock projection. The
installed WM_SpellmakingV3.lua:296 call no longer goes through a mandatory donor book-slot
marshaller. Missing query context remains nil; a resolved cold owner read is (0,0,1).
Explicit book-slot/pet-book calls retain their existing path and shared held/expiry shaping.
No new timer state, protocol command or test case was added. No check/test/runtime run occurred;
host SystemParam admission, exact target ABI, Spellwright behavior and sweep rendering remain
unverified/open. The item-query handoff also records the native loot suffix-factor loss that
blocks a complete loot-link migration; formatting alone cannot repair dropped source data.

2026-10-28 item presentation continuation: 3bc849ae uses the ten playable Wrath class IDs
and the already seated localized class projection for item class restrictions, including
Death Knight-only items and donor-full masks that still exclude DK. Required missing labels
remain unavailable rather than falling back to English. Cached heirloom titles use Artifact's
color; f11e74e3 applies the same selection to pending-template titles. Donor behavior and
server/item permission owners remain unchanged. Source-only: no compilation, tests/new cases,
installed-addon or rendered acceptance. Race restrictions still use the donor list; exact
target gender selection and broader Wrath line-law behavior remain open in the item handoff.

Race-label supersession at 8f61e99e: existing ChrRaces data now seats a locale-bound UI read
projection through the production and from-chain metadata paths. Tooltips use the ten playable
Wrath IDs (mask 0x6ff), including Blood Elf/Draenei, and no longer treat donor mask 0xff as
unrestricted. Locale changes retire the projection; missing labels remain unavailable.
Donor mode and server permission checks are unchanged. OC's dirty Model/loader files were
preserved. Source-only, with no check/test/new case or runtime execution; non-English data,
exact native gender selection and full item/addon/gameplay acceptance remain unverified.

Tooltip callback identity at fdfd077a: existing loot/roll/trade/auction/merchant/held-item links
now survive into ItemBuild and held-item rebuilds. Wrath GetItem prefers the instance/source
name over the unsuffixed template name, with template-link synthesis confined to genuine
template-only builds. This addresses the source dependency in WM_MulticlassHunt's
OnTooltipSetItem handler for item 910031. It preserves existing source-link bytes and does
not restore fields dropped upstream or migrate remaining producer formats. No builds,
tests/new cases, addon or rendered/live acceptance ran; inbox blocks without links remain open.

Tooltip unit/spell continuation at 2c101af6: Wrath GameTooltip now exposes GetUnit and
GetSpell, required by installed Questie-335 Modules/Tooltips/Tooltip.lua:389-391. Unit
content retains the setter token alongside the health-watcher GUID, returns a current
matching snapshot rather than a different unit after retargeting, and fires the existing
OnTooltipSetUnit callback after rendering. Spell content retains its real ID and observed
view/fallback name before existing callbacks, including delayed view answers and talent
renders. The shared content-clear owner retires both identities, including hide/SetOwner
and item/unit/spell replacement. Donor registration remains unchanged. Aura-as-spell
identity and alternate-token selection after retargeting are not claimed. No build,
test/new case or installed-addon/runtime acceptance was performed.

2026-10-28 Bagnon container continuation: Wrath GetContainerItemInfo now returns the
seven-value shape read by installed Bagnon utility/itemSlotInfo.lua:18 and
utility/itemEvents.lua:87/118, including the actual ContainerSlot link at position seven.
The sixth value reads ITEM_FLAG_HAS_LOOT (0x4) from the existing template cache; absent
flags stay unknown and use the existing cache-only item_stat_reads path. Source link bytes
and instance fields are retained rather than rebuilt from an item ID. Donor five-value
arity, empty-slot behavior and existing lock/readable/quality owners are unchanged.
No compilation, tests/new cases, Bagnon runtime or rendered acceptance occurred. Full
bank capacity and remaining producer-link format gaps still belong to native integration.

2026-10-28 item-count continuation at 0d2029f7: Wrath GetItemCount now has a source
path through the existing lent item host and inventory traversal, supplying the API
called by Questie's quest-item charge display and Skillet's bank-inclusive item counts.
Numeric/link and uniquely cached-name resolution, optional bank scope and template/
instance charge weighting are implemented. The possession query includes broken items;
existing donor action/reagent counters retain their original whole-item predicate.
No second cache, inventory owner or packet was added. Missing required facts remain
unavailable. Exact target charge/name behavior, unavailable-state addon handling and
the native bank/keyring capacity gaps remain open. No builds/tests/new cases or runtime
acceptance occurred; the earlier OC stock-UI smoke does not cover this new path.

2026-10-28 catalog admission repairs: 82999308 adds the exact 24-column 12340
ItemRandomProperties layout; fd5d7479 adds the 38-column SpellItemEnchantment layout
and its actual localized-name/visual/flag offsets. The donor layouts remain selected
for their existing shapes. This removes source-observed schema mismatches in the
existing startup-to-UI property/enchant path, without a new catalog owner or renderer.
No actual table load, checks/tests/new cases or runtime run occurred. Positive item
names/enchant lines/glows remain unaccepted, and negative ItemRandomSuffix allocation/
seed scaling plus the native item-field/link gaps remain explicitly open.

Negative-suffix data supersession at ae6b8953: the existing roll catalog now strictly
loads ItemRandomSuffix's 29-field 12340 layout, retains localized names/enchant IDs/
allocation percentages and exposes AC seed-scaled amounts. The shared app item-name
formatter resolves signed IDs through their actual separate tables. Donor get/iter and
fixtures retain their original positive-property behavior. Raw-link Lua name queries,
localized scaled enchant text and native descriptor/loot-factor losses remain open;
the scaled data accessor is not yet a rendered stat consumer. No checks/tests/new cases,
real catalog load or runtime acceptance occurred.

719d1b6d connects negative-suffix raw GetItemInfo names to the existing catalog via
the lent item host, without duplicating suffix data in the VM. It uses the observed
localized suffix plus ITEM_SUFFIX_TEMPLATE and retains all supplied link fields;
missing host/catalog/name data remains unavailable. Positive/donor behavior and the
independent icon query remain unchanged. Source-only: the optional resource access
and all query/addon behavior are uncompiled/untested. Numeric allocation data still
has no established localized tooltip-token renderer, and native descriptor/loot losses
remain open. Questie's global GetItemCooldown(itemID) dependency is separately absent.

cd071ceb supplies that raw item-ID query through the existing lent host and
Cooldowns::info_item/UiClock owner, retaining the item category override, held enable
state and cold/expired distinction. Missing required adopted-world/template/catalog/
clock/recovery facts remain unavailable. No new resource, timer, packet or widget
implementation was added, and donor registration is unchanged. Exact target raw-item
ABI and Questie behavior remain unverified; there was no check/test/new case or runtime
run. This source path does not establish OC's native cooldown sweep/render acceptance.

50654b1c adds source presentation for retained Wrath secondary/rating item stats using
AC's actual ItemModType IDs and the target localized ITEM_MOD_* templates. It handles
stock numeric formats and installed zzzmopitemtooltips sign/value overrides through
the existing strict formatter. Donor/primary/resistance behavior is unchanged. Exact
native block ordering, addon behavior, scaled heirloom/suffix stats and rendered
acceptance remain open. No tests/new cases/builds or runtime run occurred; one bounded
verification pass is requested but still requires an explicit human answer.

Keyring supersession at c095756b: native Wrath source already preserves/translates all
32 keyring seats. Target-aware UI feed, GetContainerNumSlots(-2), raw free/item counts,
key-family mask and direct item/bind-replay addressing now retain them. Donor helpers
keep their original behavior. Bank loss remains native; late-keyring merchant/trade/
action consumers still using donor helpers remain open. No check/test/new case or live
action occurred, and neither full keyring acceptance nor full replacement is claimed.

O5 follow-up at `920273d5`: route checkpoint adds static tile/model/icon/visual pins, but changes no parser/application source. The alleged WMO +8 header shift mixes whole-chunk and payload offsets; the current Rust reads agree with the cited extractor when both strip the eight-byte prefix. See [Astra's O5 counter-evidence](../checkpoints/2026-10-26-astra-o5-source-review.md). Do not shift the header or treat it as an unresolved version decision on this evidence. E07/M07 remain source-partial with exact WMO/doodad/kit-texture pins and rendered acceptance open; M03/M04/M10/R07 retain their observed movement/admission blockers. O5 preparation does not accept any behavior row.
