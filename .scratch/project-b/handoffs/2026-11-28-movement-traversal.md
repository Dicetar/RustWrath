# Game-wide movement, collision and traversal on the 12340 path

Status: landed on main; owner runtime matrix open
Owner: Claude Code (Opus 5.5)
Branch: fix/movement-traversal
Issue: 23, 24, 21 (traceability; this note supersedes the Northshire traversal assignment)
Next: the owner runs the runtime matrix below; the open engineering items are flight animation and vehicles

Base: `47e5e28b0`. Source investigation against the 12340 reference (pin `e67b6ffe`, clean) and
the WM_BridgeLab AzerothCore source. No Cargo, client, server, account or DB use. `rustfmt
--check` passes on the changed files; CI compiles the push.

## Who owns movement state

| State | Owner | Where ownership changes |
|---|---|---|
| Server position and flags | `benilla-protocol-wrath` session/reducer → `WorldDigest` → `wrath_apply_world`; mover orders as `SessionEvent`s → `net/session.rs` → `player/wire_in.rs` | login create (seize), worldport (Wrath resets `Player` whole, `wrath.rs` `world_transferred`, and re-seizes from the create), near teleport (snap, now), digest at-rest correction (`wrath.rs` self branch) |
| Local input and prediction | `player::controller::control` → `mover.rs`/`swim.rs` on `Player` | root, stun, control loss, possession (`foreign_mover`), settle hold |
| Collision | avian colliders from `benilla-world` terrain/WMO/doodad streaming; decks via `TransportQuery` | settle hold until the destination is resident (`world_stale`) |
| Rendered pose | `Player.pos` → `SelfPlayer` transform; remotes `net/motion` | ride carry (`player/ride.rs`), taxi (`server_riding`) |
| Active mover | `Player::foreign_mover` (`wire_in` control verdicts); the tap names it in every move | possession grant/restore, `SMSG_CLIENT_CONTROL_UPDATE`, world entry |
| Outgoing movement | `movement_net::stream_self_movement` → `ClientCommand::Move` → `wrath_tap_commands` → `admit_wrath_movement` → outbox → session thread | worldport and near-teleport acknowledgments, written by the session thread or, now, the tap |

## Most consequential finding

Two shared owners on the 12340 path never ran, and a third ran out of order:

1. **Transports never moved.** The create's `UPDATEFLAG_TRANSPORT` path clock was read and
   discarded (`updates.rs`), and no 12340 GameObject received the shared `TransportAnchor` or
   `ElevatorSeed`, so `transport::arm_transports` never armed one. Every lift, boat, zeppelin
   and tram stayed at its create pose. AzerothCore sends no later pose for a transport
   (`StaticTransport::BuildUpdate` sends fields only; a `MotionTransport` sends none), so the
   client must animate them. Player impact: Undercity and Thunder Bluff are entered by lift
   only; every boat and zeppelin route was dead.
2. **Near teleports disagreed with the server while a key was held.** The session thread
   acknowledged `MSG_MOVE_TELEPORT_ACK` on arrival; the app moved the avatar only through the
   digest's at-rest correction, which skips any pose while a direction, turn or falling bit is
   set. AzerothCore ignores moves until the acknowledgment and then places the player at the
   destination (`MovementHandler.cpp:301`, `:355`); it clears the mover's moving bits before
   sending (`Player.cpp:1449`), so only our own held keys blocked the snap. The next move from
   the old pose walked the server back. Affects every same-map teleport: Blink while running,
   graveyard release on the same map, instance and raid teleporters, `.tele`.
3. **Old-map moves after a worldport.** The session thread acknowledges `SMSG_NEW_WORLD` as
   soon as it is processed, before the app retires its outbox one stage later; AzerothCore
   applies any later move to the new map and kills a player reported under that map's floor
   (`MovementHandler.cpp:488`).

## Fixes: `cf56dd051`

- Near teleport: the order (`session::TeleportOrder`, counter and destination) becomes the shared
  `SessionEvent::Teleport`, so `wire_in::snap_near_teleport` places, settles and deboards the
  mover and asks for `ClientCommand::TeleportAck`, which the tap now writes
  (packed guid, counter, client time) in the outbox behind the moves already queued. An order
  without a pose or without the app's reply queue is still acknowledged at once.
- Transports: `MovementSnapshot::transport_progress` → `WrathEntity::transport_progress`;
  `wrath_transport_seed`/`arm_wrath_transport` give a type-11/15 create the anchor and, for a
  lift, the seed keyed by template entry, based at the stationary position and rotated by
  `PARENTROTATION` (AzerothCore's path rotation, `Transport.cpp:930-939`, already mapped onto
  the 1.12 rotation words). A recreate's new clock re-anchors; a repeated digest does not.
- Worldport: `WrathOutbound::world_generation` names the world a move was composed in; the
  session thread drops a move from a world it has left.

Focused cases (4): `updates::tests::a_transport_create_keeps_its_path_clock`,
`tests/session.rs::a_teleport_order_carries_its_counter_and_destination`,
`wrath::command_tap_tests::a_teleport_ack_keeps_its_place_among_the_moves`,
`wrath::command_tap_tests::a_wrath_transport_create_arms_the_shared_tick`.

## CI

- 46152653040 (`60fb1db42`): failed to compile; a `world_generation` tag landed in a nested
  receipt literal. Fixed by `f5303ff5f`.
- 46153378662 (`f5303ff5f`): `windows` passed (6873 `benilla-app` tests, both new tap cases);
  `gates` failed `player-clippy` on one `type_complexity` (the lift tuple). Fixed by a type
  alias in the commit after it; the run on that commit is the task's result.

## Coverage

| Area | Production path | Disposition | Play it affects |
|---|---|---|---|
| 1. Ground movement, server agreement | shared streamer → tap (`wrath_move_packet`, 1.12↔12340 flag remap `wrath_move_flags`, inverse `wrath_shared_move_flags`); forced speeds/modes/knockback/control as `SessionEvent`s; near teleport through the shared snap; create-block speeds installed; observed players through the shared relay chain | implemented; runtime evidence needed | every character, every map; every other player you see |
| 2. Geometry and streaming | shared terrain/WMO/doodad colliders, settle hold on login, teleport and worldport | implemented, shared with 1.12; gameobjects now placed by their full world rotation; runtime evidence needed | slopes, stairs, interiors, doorways, bridges |
| 3. Water, flight, mode changes | shared swim and liquid; mount speed by forced speed and by the create block; flight in `player/flight.rs` on the swim mover | water implemented; flight implemented (runtime pending), flying animation not chosen; gravity orders unsupported | swimming everywhere; every flying mount and flight form |
| 4. Moving frames, control | `transport.rs` tick, `player/ride.rs` board by support; possession and client control in `wire_in` | transports **were unsupported, now armed**; called lifts held at their stops; passengers carried on the deck (runtime pending); vehicles partial | lifts, boats, zeppelins, trams, vehicles |
| 5. Map transitions | session `NEW_WORLD` → `Loading` → ack; app `WorldTransfer` teardown, `Player` reset, re-seize, settle | implemented; near teleport, stale-move and crossing-seat defects fixed (runtime) | hearth, portals, dungeon entry/exit, zeppelin and boat crossings |
| 6. Interaction after movement | range from the `SelfPlayer` transform (`target/cursor_mode.rs`, `ui_session/latch.rs`) | implemented; depends on fixes 1 and 2 for teleports and decks; runtime evidence needed | NPCs, objects, corpses after stops, on decks, inside buildings |

## Second pass (2026-11-29): `1208cab69`, `64eab2a82`, `d8ebe614b`

Rechecked each ranked defect against AzerothCore; two were not defects.

- **Passengers and the crossing seat** (`64eab2a82`, was item 3). The Wrath decoder dropped the
  `MovementInfo` transport block's deck pose (`updates.rs` `read_transport`), so no unit ever got a
  `TransportRider`: a passenger standing still, whom AzerothCore relays only when it moves, was
  left in the water as the boat moved on, and our own body had no tail to be seated from. The
  offset now rides `MovementSnapshot::transport_offset` → `WrathEntity::rider` →
  `sync_wrath_rider`. Take-control (`wire_in.rs`) seats on a world entry as well as a first take,
  since Wrath enters every world, login or a crossing aboard, as a reseat (`player.world_stale`).
- **Called lifts** (`d8ebe614b`, was item 2). `StaticTransport::Update` (`Transport.cpp:878-905`)
  holds a lift with `pauseAtTime` at the pause (state not READY) or at the start (READY), and
  sends the leg's share in `GAMEOBJECT_DYNAMIC`'s high half (`GameObject.cpp:2805-2817`). Wrath
  records it as `transport::LiftLeg`; the shared tick runs such a lift on its leg once
  `GoTemplate::lift_pause_ms` (type 11 `data[0]`) is known. 1.12 lifts carry no leg.
- **Gameobject tilt** (`1208cab69`, was item 5). The packed world rotation is decoded
  (`updates::unpack_world_rotation`, the inverse of `GameObject::UpdatePackedRotation`) and places
  every non-boat gameobject (`wrath_gameobject_placement`); a lift's path rotation still comes from
  the raw `GAMEOBJECT_PARENTROTATION` words (`wrath_parent_rotation`).
- **Not defects.** Self-addressed relays (was item 4): AzerothCore sends a mover its own heartbeat
  only for a charmed unit (`Unit.cpp:8038`) and one Lich King script, so dropping them is right.
  The boarded seat (was item 6) is already written as 0xFF, "no seat", which is AzerothCore's
  default; only the transport time is 0, and the server does not validate it.

Focused cases this pass: one new (`transport::tests::a_called_lift_waits_at_the_end_of_its_leg`);
assertions added to `a_transport_create_keeps_its_path_clock_and_world_rotation` (renamed), the
updates transport-flag case, and `a_wrath_transport_create_arms_the_shared_tick`.

## Third pass (2026-11-29, overnight): `67b36a40f`, `6881c338f`, `66d20f03f`, `4454052de`

- **Create-block speeds** (`67b36a40f`). The Wrath spawn gave every unit the stock speed set and
  never read the nine `LIVING` speeds (`Object.cpp:349-357`), so a unit created mounted, sprinting
  or slowed, our own body after a map change while mounted included, moved and was predicted at
  7 yd/s until its next forced change. `sync_wrath_speeds` installs them once per delivered block
  (stamped, so a re-digest cannot undo a forced change since; the digest runs ahead of the frame's
  gameplay events, so a forced change after the create lands last).
- **Flight** (`6881c338f`, was item 1). `SMSG_MOVE_SET_CAN_FLY` is applied (`MoveMode::CanFly`,
  `MoveModes::can_fly`) and acked (`CMSG_MOVE_SET_CAN_FLY_ACK`); forced flight speeds are acked and
  kept on `Player::flight_speeds`. `player/flight.rs` follows 12340 (`Script_JumpOrAscendStart`,
  `StartFlight`, `StopFlying`, `CGUnit_C::UpdateFlightStatus`, `PlotAscendDescend`): Space with
  the grant takes off, a fall above 1.5 yd turns into flight, a flyer under 1.5 yd for 2 s lands,
  water, a revoked grant or a launch end it; flight rides the swim mover without its water, and
  Space/X held (the Wrath bindings' pitch bits) climb and descend at 45°. The wire carries
  `CAN_FLY`/`FLYING` (with pitch)/`ASCENDING`/`DESCENDING` at 12340's numbers (shared bits
  `0x0080_0000`, `0x0100_0000`, `0x0040_0000`, app-internal `0x0800_0000`), `CMSG_MOVE_SET_FLY` at
  take-off and landing and the ascend/descend relays. Deviation: the landing grace runs from every
  take-off, not only automatic ones.
- **Observed players** (`66d20f03f`, `4454052de`). Wrath folded every `MSG_MOVE_*` relay into the
  reducer and the digest snapped the observed player to it: no relay queue, no dead-reckoning, no
  world resolve, no locomotion flags; another player moved in jumps at heartbeat rate. Relays (and
  an observer's near-teleport) are now decoded whole (`updates::relayed_movement`) and translated
  onto the shared `SessionEvent::UnitMove`, so the 1.12 relay chain (`net::motion`) drives them;
  the digest no longer snaps a mover that chain owns. Observed flyers are dead-reckoned pitched
  and unresolved against the ground. `MSG_MOVE_ROOT` no longer falls to the 1.12 decoder.

Focused cases: `flight::tests` (3), `a_wrath_create_installs_its_speeds_once_per_block`,
`a_flight_frame_writes_the_12340_flight_bits_and_its_pitch`, `a_relays_flags_map_back_to_the_shared_word`,
`updates::tests::a_relay_keeps_its_pitch_fall_time_and_jump`; the mode-bit case gained `CanFly`.

## Remaining defects, in priority order

1. **Flying animation.** A flyer's pose word carries `FLYING` in place of `SWIMMING`, so the body
   and mount play their ground locomotion in the air; the mount's fly animations are not chosen.
   Start: `creature_anim` selection on `move_flags::FLYING`.
2. **Observed flyers' speed.** The shared `MoveSpeeds` has no flight slot, so an observed flyer is
   predicted at its run speed between relays and the reconcile closes the gap; a climb with no
   direction key is not predicted. Start: `net::current_speed`, `net/motion/remote.rs` `advance`.
3. Vehicles partial (seat ack, vehicle UI, gravity orders); out of the alpha route.

## Runtime matrix (owner-driven; recorder and `WOW_MOVE_TRACE_TAGS=ride` on)

| Context | Do | Distinguishes |
|---|---|---|
| Outdoor terrain (Elwynn road and hill) | run, strafe, jump down a slope, stop | the streamer's edges and fall land against the server: no rubber-band after stopping |
| Same-map teleport while moving | as a mage hold W and Blink; or die and release to a same-map graveyard while holding W | snapped and stays at the destination (fixed) vs snap-back to the old spot (ack ordering) vs frozen (ack missing) |
| City lift (Undercity, Ruins of Lordaeron) | ride the lift down and up | car moves in step with the server (armed) vs frozen (anchor missing) vs drifting (clock or rotation wrong); rider stays aboard |
| Called lift (any type-11 lift whose template has a `pauseAtTime`; find one with `SELECT entry,name FROM gameobject_template WHERE type=11 AND Data0>0`) | stand at the bottom, call it, ride | car waits at its stop until called (leg clock) vs cycling regardless (no template pause) |
| Tilted gameobject (a leaning sign, cart or fence) | look at it | drawn at its spawn tilt vs standing upright |
| Moving transport (Menethil–Theramore boat; Orgrimmar–Undercity zeppelin) | board at the dock, ride, cross the map seam | boat path on time, `ride` trace shows the deck, a standing passenger stays on the deck, arrival on the far map aboard vs dropped into the sea |
| Dungeon entrance (Deadmines portal) | walk in, walk out while holding W | loads, first move on the new map, no snap to the old map's pose (stale-move fix) |
| Open water and a flying area | swim, dive, surface; mount a flying mount in Northrend or Outland, press Space, fly, hold Space and X, land | swim edges; take-off on Space vs a jump (grant not applied); climb/descend; lands after 2 s near the ground; no server correction while flying (wire bits wrong) |
| Another player nearby (a second account, or any player in a city) | watch them run, strafe, jump, Blink, fly | smooth running with run animation (relay chain) vs jumps between heartbeats (old snap); Blink snaps without sliding |
| Mounted map change | ride a ground mount through a dungeon portal or take a zeppelin mounted | arrival at mount speed (create-block speeds) vs 7 yd/s until the next speed change |

## Coordination

`wrath_tap_commands` gained one arm (`TeleportAck`) and `WrathOutbound` one field: the
unpublished `wrath-addon-drop-in` clone touches `wrath_tap_commands`, so its next merge needs the
new field in any `WrathOutbound` literal it adds. Nothing here touches reconnect (ClaudeJr),
packaging (DeepSeek) or report attribution (Gemini).

## Not proven

Every runtime row above; compilation (CI); that a 12340 MO transport's local timetable matches
AzerothCore's `TransportMgr` path closely enough to keep passengers on the deck.
