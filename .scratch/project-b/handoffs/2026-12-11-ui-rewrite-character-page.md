# Interface rewrite: the character window, second pass (the Character page)

Status: landed on main; waiting for the owner to look
Owner: Claude Code / Opus 5.5
Branch: feat/ember-ui
Issue: none
Next: the owner `/reload`s (no new file) and presses C. Then Reputation, Skills and Currency, and
the title picker. A separate session (`options-actionbars`) is doing the options window's second
pass in parallel; it owns `RwOptions.xml`.

Follows `2026-12-11-ui-rewrite-character-pet.md`. The owner picked the Character page next on
2026-12-11.

## What landed

- `RwCharacter.xml`: the window is 600 wide now (the Pet page widens with it) and has a
  Character page.
  - The 19 stock slot buttons (`CharacterHeadSlot` ... `CharacterAmmoSlot`) are moved into the
    page, each centred on a sunken well, so every stock behaviour stays: click and drag to equip,
    right click to use, shift click to link, sockets, the Alt flyout, durability tints, the
    compare tooltip. `PaperDollFrameItemFlyout` and `GearManagerDialog` move with them. Their
    first place is remembered; the error fallback hands them all back to the stock page.
  - Our own model of the player (drag or the arrows turn it; an item dropped on it is equipped,
    as on the stock one).
  - Level, race and class (`PLAYER_LEVEL`), guild (`GUILD_TITLE_TEMPLATE`), and the average item
    level of what is worn (new; a two-hander with the off hand empty counts twice; shirt, tabard
    and ammo left out).
  - Stats: one scrolling list of foldable groups, Attributes, Melee, Ranged, Spell, Defense,
    Resistances. Each row is worked out by the stock `PaperDollFrame_Set*` function on a hidden
    probe frame shaped like the stock stat frame, so values, colours and tooltips (including the
    damage, ranged damage, spell bonus and spell crit tooltips) are the stock ones. A row whose
    function errors or hides itself is left out. Folds are kept (`rwUi_charOpen_<group>`); by
    default Attributes, Defense and the class's own combat group are open.
  - Equipment Sets opens the stock equipment manager beside the window (when the game allows
    sets).
  - `ToggleCharacter("PaperDollFrame")` opens ours at the Character page; the Pet tab switches
    page; the same tab again closes it. A hook on the stock `PaperDollFrame`'s `OnShow` catches
    other paths.
- `layer.toc` comment; `shipped_xml_tests.rs`: the test is now
  `the_character_window_takes_the_character_and_pet_tabs` (data-gated).

## What the owner looks at

`/reload`, press C. Equip, unequip and drag items on the slots; drop one on the model; hold Alt
over a slot for the flyout; hover stats for the stock tooltips; fold a group, reopen the window;
Equipment Sets; switch to Pet and back; Reputation goes to the stock window.

Most likely to be off, since none of it was seen: the slot buttons' stock square border over the
well (it is hidden only where `GetNormalTexture` exists, and the host has no `GetNormalTexture`),
the 27 px ammo slot's well, and the equipment manager's place beside a 600-wide window.

## Not done

- Reputation, Skills, Currency pages; the title picker; durability summary (the host has no
  `GetInventoryItemDurability`).

## Checks

- Every `<Script>` compiles as Lua 5.1 (lupa); XML parses.
- Stubbed lupa run, with stand-ins for the paper doll calls: the Character tab opens ours without
  asking the stock window; the slots leave the stock page; the view lists level, the class's
  default folds, every stat row, and leaves out a row whose function errors and one that hides
  itself; a saved fold is honoured; the Pet tab switches page and again closes; an error while
  opening hands the stock character page back with the slots back on it. The pet checks still
  pass. The stand-in frames now carry names and parents (two harness gaps found and fixed).
- rustfmt. No Cargo run (owner rule); the Rust test is data-gated, so CI skips it: unrun. Run
  locally: `cargo test -p benilla-app the_character_window`.
