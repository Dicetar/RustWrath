# Battle.net friend-invite count

Status: landed on main (227664a0b)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/bn-friend-invites
Issue: none
Next: no listed native stubs remain; the release is owner-gated on the package run

Base: `origin/main` `8b5ab00f29746860e9c30a815bd0e574fe571a40` (code `0968f714c`).

## Problem

`BNGetNumFriendInvites` answered the right value, 0, but recorded an unsupported native and had
no test. The reference (`BattlenetUI_Scripts.cpp`, `0x535080`) answers one value, 0, whenever
the logon is not Battle.net, the account is a trial, or RID is disabled; this client has no
Battle.net connection, so that branch is the real contract, not a stub.

## Change

- `BNGetNumFriendInvites` is now a documented constant: one value, 0, from the absent Battle.net
  logon. Arguments are ignored, as the reference ignores the stack.
- The unsupported-native record is gone.
- Test: one return value, value 0, and the same one-value answer with an argument.

## Verification

- `rustfmt --edition 2021 --check` on the touched file: clean.
- No Cargo, client, server or game data run locally.
- CI 46336939082 (main 227664a0b): **success**, `gates` and `windows`; `benilla-ui` was the
  changed package and the focused test ran in both jobs:
  `script::wrath_natives::focus_tests::bn_get_num_friend_invites_is_the_disabled_zero`.

## Boundaries

The reference would read `BattlenetUI::m_friendInvites` on a connected Battle.net account; this
client never creates that connection, so only the disabled branch is reachable.
