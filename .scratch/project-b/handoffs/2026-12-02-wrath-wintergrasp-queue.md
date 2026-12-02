# The world-PvP queue row behind GetWorldPVPQueueStatus

Status: landed
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/wrath-wintergrasp-queue
Issue: none
Next: none; the owner checks below need a Wintergrasp queue
Files: crates/benilla-ui/src/script/model.rs, crates/benilla-ui/src/script/wrath_natives.rs, crates/benilla-app/src/wrath.rs, crates/benilla-app/src/ui_script/wrath_rune_calendar_feed.rs

Follow-up to `2026-12-01-wrath-wintergrasp-mgr` (review 7.10b), whose note lists
`SetWorldPvPQueue` as not modelled. It turned out the existing native was also **wrong**, so
this slice fixes the contract and feeds it.

## Survey (12340 client)

`Script_GetWorldPVPQueueStatus` (`BattlefieldInfo_Scripts.cpp:534`, `0x54C8A0`):

- `lua_isnumber(L, 1)` else `"Usage: GetWorldPVPQueueStatus(index)"`;
- `index = tonumber - 1` and `index < 1` unsigned → **only 1 answers**; anything else, 1.5 and
  negatives included, returns **no values**;
- the client's table is **one** slot (`WorldPvPQueueStatus CGBattlefieldInfo::m_worldPvPQueues[1]`,
  `BattlefieldInfo.cpp:35`), so slot 1 always answers, its zeroed row reading `("none", nil, 0, 0)`;
- four values: the status token (`m_status` 0 `none`, 1 `queued`, 2 `confirm`, 3 `active`,
  else `error`), the `AreaTable.dbc` name of `m_areaID` (nil with no row), `m_queueID`, and
  `m_expireTime - CGWorldStateInfo::GetUITime()` while the status is `confirm` (else 0).

`SetWorldPvPQueue` (`BattlefieldInfo.cpp:206`, with `FindWorldPvPQueue` `:188`): one slot; a
non-zero `areaID` or `expireTime` replaces the held one, the queue id and status always do.
Writers: `ENTRY_INVITE` → status 2 with the area and expiry; `QUEUE_REQUEST_RESPONSE` → status
`accepted` with the area; `ENTERED` → status 0; `EJECTED` → status 0 for reasons
1,2,4,5,7,8,9,10,11 only.

## Change

- **Model**: `WrathWorldPvpQueueSlot` gains `expire_time` (the raw `m_expireTime`, the native
  subtracts `GetTime()`); the array shrinks to the reference's one slot.
- **Owner** (`wrath.rs`): `WrathWorldPvpQueueRow` (queue id, status number, area id, expiry) and
  `world_pvp_queue` + its serial on `WrathWorldView`; `apply_battlefield_mgr` now performs
  `SetWorldPvPQueue`'s merge for the four writing messages; cleared with the scope. The
  `QueueResponse` feed event carries `zone_id` for the area write.
- **Native**: `GetWorldPVPQueueStatus` follows the reference — usage line, only index 1, four
  values, the countdown only on `confirm`. It used to answer three values with a nil queue id and
  a `("none", nil, nil)` for an empty or out-of-range slot.
- **Feed**: pushes the row into the model with the area's name from `AreaTableRes`.

## Not modelled

- `CGWorldStateInfo::GetUITime()` is our `Model::now` (the UI clock); the reference's own clock
  is the same `GetTime` domain.
- The status `error` token (any `m_status` above 3): no writer produces one.
- The area name's three-part parent resolve: `AreaTableCatalog::name` alone, as
  `ui_dialog_verbs::area_name` does.

## Tests (three)

- `wrath::tests::battlefield_manager_writes_the_world_pvp_queue_row` — the four writers, the
  zero area/expiry merge, the leave-reason set, the scope clear.
- `wrath_natives::tests::world_pvp_queue_status_answers_four_values_for_index_one_only` — the
  four values, the `confirm` countdown, no values for 0/2/-1, the usage line, a non-confirm row's
  zero countdown.
- The existing `wrath_pvp_currency_…` test's three-value assertions moved to the four-value shape.

No local Cargo, client or server run; `rustfmt --edition 2021 --check` is clean; CI is the first
compile.

## Owner checks

1. Queue for Wintergrasp: `/dump GetWorldPVPQueueStatus(1)` prints four values, `queued` after
   the queue response and `confirm` with a countdown while the entry invite stands.
2. `GetWorldPVPQueueStatus(2)` prints nothing.
3. The Battlefield frame's Wintergrasp row shows the zone name and the status text.

## Landing

Landed on `main` as `8da123752`. CI 46850210817: **failed** at compile — the native used the bare
`binding_abi` path (the file has no such import; the fix is `crate::script::binding_abi`). CI
46853244347: `windows` **success**, `gates` red only at `player-clippy` — `redundant_guards` on
the leave-reason match (fixed by matching `reason: 1 | 2 | …` in the pattern). CI 46857016629:
**success**, `gates` and `windows`; this task's owner and feed tests ran green in `test`,
`player-tests` and the Windows job, the native test and the updated PvP test ran green in both
jobs of 46853244347.
