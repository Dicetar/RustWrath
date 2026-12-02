# Wrath barber shop (review 7.8)

Status: landed
Owner: Claude Code / Claude Opus 5.5 (side session for ClaudeJR's lane)
Branch: feat/wrath-barber-shop
Issue: none
Next: none; owner checks below. Follow-up: the model preview (see Not modelled)
Files: crates/benilla-ui/src/script/wrath_barber.rs (new), crates/benilla-app/src/ui_script/wrath_barber_feed.rs (new), crates/benilla-formats/src/barber_shop.rs (new), crates/benilla-app/src/wrath.rs, crates/benilla-app/src/net.rs, crates/benilla-protocol-wrath/src/gameplay/barber.rs

Review task 7.8 in `D:\Projects\wow\docs\2026-12-01-project-review.md`: `EnableBarberShop` and
`BarberShopResult` were decoded but dropped in `translate_gameplay`. Taken from ClaudeJR's lane at
the owner's request while ClaudeJR is on `feat/wrath-lfr-browser`.

## Reference (wowdecomp `e67b6ffef23655dc7da061cb2d36b7963f6ef71a`)

- `WoW/Source/Ui/BarberShop.cpp` and `BarberShop_Scripts.cpp`: `Packet_SMSG_ENABLE_BARBER_SHOP`
  (`0x0052F9B0`), `Packet_SMSG_BARBER_SHOP_RESULT` (`0x0052E5B0`: 0 `BARBER_SHOP_SUCCESS`, 1/3
  `ERR_NOT_ENOUGH_MONEY`, 2 `ERR_NOT_BARBER_SITTING`), `GetStyle`, `IsCurrentStyle`,
  `GetTotalCost`, `SetNextBarberShopStyle`, `Reset`, `DisableBarberShop`,
  `ApplyAppearanceChange` (`CMSG_ALTER_APPEARANCE`), and the nine natives.
- `BARBER_SHOP_APPEARANCE_APPLIED`: `Player_C.cpp:519-614`, the hair colour, skin, hair style and
  facial hair field watchers for the active player.
- Close triggers: the stand state leaving the chair (`Player_C.cpp:1000-1012`), a display id change
  (`Unit_C.cpp:403`), a world load (`Client.cpp:907`), battlefield entry
  (`BattlefieldInfo.cpp:518`).
- **Fork change.** Two lines are marked `// HoT: barber shop changes are free`: `GetTotalCost` and
  `GetBarberShopStyleInfo`'s cost. This follows the code those lines bypass, the 12340 price.
- AzerothCore `5e741c37`: `HandleAlterAppearance` (`CharacterHandler.cpp:1503-1573`) reads four
  u32s (hair row, colour, facial row, skin row or 0) and validates them against
  `BarberShopStyle.dbc` (`BarberShopStyleEntryfmt`, 40 fields).
- The 2026-11-29 draft (`2026-11-29-wrath-guild-bank-world-pvp-barber-socket.md`) is not on main;
  its barber code was in the reverted `b91d3a9c1`. Nothing of it was reused.

## What exists now

- `benilla-formats`: `load_barber_shop_styles` (`BarberShopStyle.dbc`); the cost base loads
  through `load_game_table("BarberShopCostBase")`.
- `benilla-protocol-wrath`: `CMSG_ALTER_APPEARANCE` (0x426) and `encode_alter_appearance`.
- `benilla-ui` `wrath_barber.rs`: the `CGBarberShop` owner (enabled flag, preview, the current
  hair, facial-hair and skin rows) and `GetBarberShopStyleInfo`, `SetNextBarberShopStyle`,
  `GetBarberShopTotalCost`, `ApplyBarberShopStyle`, `CancelBarberShop`, `GetHairCustomization`,
  `GetFacialHairCustomization`, `BarberShopReset` and `CanAlterSkin`. Only the Wrath target
  installs them.
- `benilla-app`: `WrathFeedEvent::BarberShop` (IO thread → `WrathWorldView` serials, scoped).
  `ui_script::wrath_barber_feed` seats the catalog once per VM and keeps the player's look
  (race, sex, skin, hair, facial hair, level, coinage) and `ChrRaces` customization tokens
  current. It fires `BARBER_SHOP_OPEN`, `_SUCCESS`, `_APPEARANCE_APPLIED` and `_CLOSE`, and the
  two red errors. It closes the chair on standing, a display change or a world change, and sends
  `CMSG_ALTER_APPEARANCE` (scoped) and the stand-up.

## Not modelled (named)

- **The model preview.** The character component re-renders the player on each style step,
  hides the helm and shoulders, dresses tabard 54559, and moves the camera
  (`BarberShopSetView`). Here the cursor, names, costs and apply all work, but the world model
  keeps the worn look until the server applies the change. This needs a preview override in
  `entities::attach::char_skin` and is a follow-up.
- Cycling steps through the `BarberShopStyle.dbc` Data values for the race and sex, which is
  exactly the set the server accepts. The component instead filters CharSections rows by a
  selection context, which the catalog does not keep. Hair colour cycles over the create grid's
  colour count for the previewed style, and the colour is not re-validated after a style step.
- The battlefield-entry close, and the `DisplayError` sound with the two red errors.
- `BarberShopReset` returns nothing; the reference returns whatever its stack holds.
- `BARBER_SHOP_APPEARANCE_APPLIED` compares the frame's final bytes, so an A→B→A within one frame
  does not fire.

## Checks

- Source and reference review: done.
- `rustfmt --edition 2021 --check` on the touched files: clean.
- First CI after the landing: 46882889916 failed `apply_and_cancel_queue_the_clients_packets` in
  both jobs because its expected packet called `SetNextBarberShopStyle(2)` a facial step; the
  reference's handler subtracts one from the Lua type, so 2 is hair colour and 3 is facial.
  `65b76f886` exercises all three steps and expects the colour index and facial row they produce;
  CI 46889722892 is green for it.
- Focused tests (6): `alter_appearance_is_four_words_in_the_handlers_order` (protocol),
  `a_closed_chair_answers_nothing_and_sends_nothing`,
  `the_cursor_steps_and_prices_as_the_client_does`,
  `apply_and_cancel_queue_the_clients_packets` (benilla-ui),
  `the_result_codes_follow_the_clients_switch`, `the_chair_closes_on_standing_or_a_new_display`
  (benilla-app). Not compiled or run: rust-analyzer does not index this worktree. Landed on `main` with `[skip ci]` at the owner's request (code `de9091063`), so CI
  did not run; the next main push compiles and tests it.

## Owner checks

1. On a 3.3.5 realm, sit in a barber chair (Stormwind barber). The barber frame opens and shows
   the worn hair style and facial hair with their prices. The arrows step the names and the total.
   Expect the model in the world not to change until you accept (named gap).
2. Accept with enough money. Expect "success", the coins taken, the frame closed, the player
   standing, and the new hair on the model.
3. Accept with too little money. Expect the red "You don't have enough money" error.
4. Sit, then stand up or click Cancel. Expect the frame to close and the player to stand.
