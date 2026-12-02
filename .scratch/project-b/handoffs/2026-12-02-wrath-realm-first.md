# Wrath realm-first chat line (review 7.7)

Status: landed
Owner: Claude Code / Claude Opus 5.5 (side session for ClaudeJR's lane)
Branch: feat/wrath-realm-first
Issue: none
Next: none; owner checks below. Follow-ups: the 12340 message-group table, SMSG_MESSAGECHAT achievement types
Files: crates/benilla-app/src/wrath.rs, crates/benilla-app/src/ui_chat/{broadcast,event,frames,net}.rs, crates/benilla-protocol/src/events.rs

Review task 7.7 in `D:\Projects\wow\docs\2026-12-01-project-review.md`: `ServerFirstAchievement`
(0x498) was decoded but dropped in `translate_gameplay`. Taken from ClaudeJR's lane at the owner's
request while ClaudeJR is on `feat/wrath-lfr-browser`.

## Reference (wowdecomp `e67b6ffef23655dc7da061cb2d36b7963f6ef71a`)

- `CGChat::OnServerFirstAchievement` (`0x0050B010`, `WoW/Source/Ui/ChatFrame.cpp:2220`): reads
  `name, guid, achievementID, linked`; linked → `PLAYER_SERVER_FIRST_ACHIEVEMENT` with the name
  twice, else `SERVER_FIRST_ACHIEVEMENT` with it once; then
  `AddChatMessage(text, CHAT_MSG_ACHIEVEMENT, name, 0, -, -, -, guid, 0, guid, achievementID)`.
- `AddChatMessage` runs `QuestParserParseText` for `CHAT_MSG_ACHIEVEMENT`
  (`ChatFrame.cpp:1149`); its `$a` token (`QuestParserParseToken`, `0x00578F20`,
  `QuestTextParser.cpp:1219`) packs `CGTooltip::GetAchievementHyperlink(id, guid, 1,
  g_clientGameTime, -1, -1, -1, -1)` (`Tooltip.cpp:590`), or nothing without the DBC row.
- `ACHIEVEMENT` colour row `FF FF 00` (`ChatFrame.cpp:112`).
- The name/guild flag (`linked`) does change the line: only the linked form makes the name a
  `|Hplayer:` link. The guild form (a realm-first by a guild) and the other faction use the plain
  one. The event, arguments and colour are the same in both forms.

## What exists now

- `SessionEvent::ServerFirstAchievement` (benilla-protocol), emitted by `translate_gameplay`;
  the variant left the no-owner block.
- `ui_chat::net` parks it as `Broadcast::ServerFirst`; `ui_chat::broadcast::feed_broadcasts`
  resolves it once the VM is up: `server_first_line`, `expand_achievement_token`,
  `achievement_link` (game clock date from `ServerTime`, title from `AchievementRes`), pushed as
  a `ChatEventKind::Achievement` event, arg2 the name, arg11 a fresh line id, arg12 the guid.
- New `ChatEventKind::Achievement` → `CHAT_MSG_ACHIEVEMENT`, colour 255/255/0; the log tee
  composes it as the stock frame's `format(arg1, playerLink)`.
- `GameTime::time()` is no longer test-only.
- The `READS_FRAME_FINAL` guard row for `feed_broadcasts` now names `ServerTime` (that test is
  `#[ignore]`d on main).

## Not modelled (named)

- The reference holds the line until the earner's name query answers and sends that name as arg5
  (`AddChatMessage`'s target lookup); here arg5 is empty and the line prints at once.
- `QuestParserParseText`'s other `$` tokens stay as written (neither template has one), and the
  achievement title is not itself parsed for tokens.
- **Message groups.** The client's `MESSAGE_GROUPS` (`benilla-ui` `chat_window.rs`) is the 1.12
  68-entry table and has no `ACHIEVEMENT` group. 12340's `s_chatMessageGroups` has 46 entries,
  including `ACHIEVEMENT` and `GUILD_ACHIEVEMENT` at addedVersion 8 (`ChatFrame.cpp:311`). A chat
  window restored from the cache may therefore not register `CHAT_MSG_ACHIEVEMENT`, so the event
  fires but no window prints it. This gap covers the whole client and is a follow-up of its own.
- `SMSG_MESSAGECHAT`'s own achievement types (`0x30`, `0x31`) still have no owner
  (`chat_type_112`).

## Checks

- Source and reference review: done.
- `rustfmt --edition 2021 --check` on the touched files: clean.
- Focused tests added (4): `a_wrath_server_first_reaches_the_chat_broadcasts` (wrath.rs),
  `a_realm_first_fills_its_template_by_the_link_flag`,
  `the_achievement_token_becomes_the_references_link`, `a_realm_first_line_composes_verbatim`
  (broadcast.rs). Not compiled or run locally (owner rule).
- Landed on `main` as `ba73aa3d6` (code `b9db0b12f`). CI 46861815750 was in progress when the owner said to skip CI; its result was not read here. rust-analyzer flycheck on the worktree reported no diagnostics in the touched files.

## Owner checks

1. On a 3.3.5 realm, have a character earn a realm-first achievement, or use a GM command that
   completes one, such as `.achievement add 457`. Expect a yellow line in chat:
   "[Name] has earned the achievement [Realm First! Level 80]!". The name is a clickable player
   link for the earner's own faction, and the achievement is a clickable link.
2. If nothing prints, run `/run ChatFrame_AddMessageGroup(ChatFrame1, "ACHIEVEMENT")` and try
   again. If the line now shows, the 1.12 message-group table is the cause (see Not modelled).
