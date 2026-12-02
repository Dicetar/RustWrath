# Wrath barber shop (review 7.8)

Status: in progress
Owner: Claude Code / Claude Opus 5.5 (side session for ClaudeJR's lane)
Branch: feat/wrath-barber-shop
Issue: none
Next: build the barber owner, its natives and CMSG_ALTER_APPEARANCE against BarberShop.cpp
Files: crates/benilla-app/src/wrath_barber.rs (new), crates/benilla-ui/src/script/wrath_barber.rs (new), crates/benilla-app/src/wrath.rs, crates/benilla-protocol-wrath/src/gameplay/barber.rs

Review task 7.8 in `D:\Projects\wow\docs\2026-12-01-project-review.md`: `EnableBarberShop` and
`BarberShopResult` are decoded but dropped in `translate_gameplay`. Taken from ClaudeJR's lane at
the owner's request while ClaudeJR is on `feat/wrath-lfr-browser`.
