# Wrath battlefield list and random-BG bonuses

Status: landed on main (0968f714c)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/wrath-battlefield-list
Issue: none
Next: the remaining native gap is `BNGetNumFriendInvites`; the Wrath list's `BattlemasterList`
id still needs a map-row mapping for the battlefield window's name/levels

Base: `origin/main` `bae2a256de4a01f8af01ec05c1017c661cb6a9d9` (code `de5a70c32`).

## Problem

The Wrath client did not decode `SMSG_BATTLEFIELD_LIST` at all, so the list window's map and the
random-battleground rewards never reached the UI. `GetRandomBGHonorCurrencyBonuses` was a
four-value stub that recorded an unsupported native, while the reference returns five values
(`hasRandomWinToday, randomWinHonor, randomWinArena, randomLossHonor, 0.0`) from fields the list
packet fills.

## Change

- `benilla-protocol-wrath`: `SMSG_BATTLEFIELD_LIST` (`0x23D`) decodes the 12340 body —
  battlemaster, origin, map/type, two level bytes, holiday rewards, the optional random block,
  then the instance ids — into `BattlefieldList`, with a bounded instance count and a focused
  decoder test for the random and non-random arms.
- `benilla-protocol`: the donor-shaped `BattlefieldList` gains the Wrath fields (defaults for the
  1.12 parser), so one event carries both layouts.
- `benilla-app`: `translate_gameplay` turns the Wrath event into `SessionEvent::BattlefieldList`
  through `wrath_battlefield_list`, the existing battlefield window applies it, and
  `BattlefieldListView` carries the four random-reward fields.
- `GetRandomBGHonorCurrencyBonuses` now answers the reference's five values from the listed
  random rewards; no list or a non-random list answers false/zeros.
- Tests: the protocol decoder covers both arms; the UI test covers the empty list and a random
  list with all three rewards.

## Verification

- `rustfmt --edition 2021 --check` on the touched files: clean.
- No Cargo, client, server or game data run locally.
- CI 46334214251 (main 0968f714c): **success**, `gates` and `windows`; the changed packages
  were `benilla-app`, `benilla-protocol`, `benilla-protocol-wrath` and `benilla-ui`, and
  both focused tests ran in `gates` and `windows`:
  `gameplay::wrath_systems::tests::battlefield_list_reads_the_random_block_and_instances` and
  `script::wrath_natives::focus_tests::random_bg_honor_currency_bonuses_read_the_listed_rewards`.

## Boundaries

The donor view's `bracket` stays 0 because the 12340 list has two level bytes rather than the
donor bracket index. The packet's map/type is a `BattlemasterList` id, while the donor view looks
up `Map.dbc` by map id, so the battlefield window's name/levels stay unresolved for Wrath until
that mapping is added; the random rewards do not depend on it. The two level bytes are stored on
the event but not projected into the view.
