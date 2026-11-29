# HasLFGRestrictions from the group type

Status: ready to merge
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/has-lfg-restrictions
Issue: none
Next: one final CI run; the event edge remains a follow-up

Base: `origin/main` `3d9437fdffe961291bbad81eb9d8cbfbf8e37ecc` (code `a2512ba1d`).

## Problem

`HasLFGRestrictions` was a stub that answered false and recorded an unsupported-native warning.
The reference (`Script_HasLFGRestrictions`, `0x52C350`) returns `CGPartyInfo::m_lfgRestricted`,
set from the `SMSG_GROUP_LIST` group type's bit 2 (`(groupType >> 2) & 1`; `Player_C.cpp:11739`),
not from the Dungeon Finder queue.

## Change

- `Model` carries `party_lfg_restricted`, default false.
- `UiScript::set_party_lfg_restricted` pushes it; the party feed derives it from
  `GroupState::group_type & GROUPTYPE_LFG_RESTRICTED` (`0x04`) and pushes only on a change.
- `HasLFGRestrictions` answers that value instead of the stub.
- Focused tests:
  - `wrath_natives::tests::has_lfg_restrictions_reads_the_pushed_group_bit` (UI getter);
  - `ui_party::feed::tests::the_lfg_restricted_group_bit_reaches_the_native` (apply a group list
    with and without `0x04` and read the native through the real feed).

## Verification

- `rustfmt --edition 2021 --check` on the four files: clean.
- No Cargo, client, server or game data run locally. CI compiles and runs the `benilla-ui` and
  `benilla-app` tests.

## Boundaries

The getter and the feed push are implemented; the reference's `PARTY_LFG_RESTRICTED` event on the
change edge is not fired by this slice. The value is correct when polled.
