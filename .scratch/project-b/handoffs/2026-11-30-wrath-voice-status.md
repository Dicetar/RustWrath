# Wrath voice status and the skipped VoiceChat helper

Status: landed on main (ba52969ca)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/wrath-voice-status
Issue: none
Next: the remaining native gaps are `GetRandomBGHonorCurrencyBonuses` and
`BNGetNumFriendInvites`

Base: `origin/main` `ed6121430352f0a84411f4d4dd2758f13a25ec53` (code `731eef65`).

## Problem

`GetVoiceStatus` was a stub that always answered nil and recorded an unsupported native, so a
non-string or unresolved token got one value where the reference returns none. `VoiceChat_Animate`
was also a no-op, but `VoiceChat.xml` is skipped forever; its Lua is the only definition, and
`PlayerFrame.xml` calls it at load for `PlayerSpeakerFrame`, so the stock off transition never
hid the speaker frame.

## Change

- `GetVoiceStatus(unit [, session])` follows `ComSatClient_Scripts.cpp` (`0x7DB8D0`):
  `lua_isstring` first, then `CGChat::ChatTokenToGUID` — the unit-token resolver plus the
  names the model holds for nearby units, the party/raid rosters and the social lists. No voice
  session exists, so a resolved token answers nil; an unresolved token, a non-string or nobody
  answers no values.
- `VoiceChat_Animate(frame, animate)` implements the skipped `VoiceChat.lua:197-205` body:
  animate the frame's `Flash` child through `UIFrameFlash(flash, 0.35, 0.35, -1)`, or stop it
  through `UIFrameFlashStop` and hide the frame. Both stock globals load before
  `PlayerFrame.xml`; a missing `Flash` child or helper is skipped.
- Tests: `GetVoiceStatus` covers a unit token, case folding, a name candidate, a party name, the
  ignored session argument, a nobody token, an unknown token, a number, nil and a table.
  `VoiceChat_Animate` covers the flash call, the stop call and the frame hide with the stock
  helper globals stubbed.

## Verification

- `rustfmt --edition 2021 --check` on the touched file: clean.
- No Cargo, client, server or game data run locally.
- CI 46331065561 (first push ba52969ca): **failed** E0599 — this mlua has no
  `Table::call_method`; the frame's `GetName`/`Hide` are read with
  `get::<Function>(...)` and called with the frame as the receiver.
- CI 46331647953 (main de5a70c32): **success**, `gates` and `windows`; `benilla-ui` was the
  changed package and both focused tests ran in `gates` and `windows`:
  `script::wrath_natives::tests::get_voice_status_reads_the_token_against_the_absent_session`
  and `script::wrath_natives::tests::voice_chat_animate_runs_the_skipped_stock_helper`.

## Boundaries

The voice session can never be active here, so the reference's second-argument session lookup is
not simulated: every resolved token takes the no-session nil path. `cached_unit_name` approximates
the reference name cache with the names the UI model already holds; a cached name outside those
lists answers no values. `VoiceChat_Animate` no-ops a non-table frame where stock would raise.
