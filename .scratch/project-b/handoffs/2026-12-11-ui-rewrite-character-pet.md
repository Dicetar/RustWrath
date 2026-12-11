# Interface rewrite: the character window, first pass (the Pet page)

Status: landed on main; waiting for the owner to build and look
Owner: Claude Code / Opus 5.5 (session started on Fable 5.2)
Branch: feat/ember-ui
Issue: none
Next: the owner builds the client (one new layer file) and opens the Pet tab. Then the
character window's other pages, in the owner's order ("pet window right now and other features
next"): Character (paper doll, stats), Reputation, Skills, Currency.

Design: `docs/superpowers/specs/2026-12-10-ui-rewrite-design.md`, step 5. On 2026-12-11 the
owner asked for the character window next, with the pet window first. The stock source was read
from the install with the repo's `mpqx` (read-only, into the session scratchpad, not committed):
`CharacterFrame.lua`, `PetPaperDollFrame.lua/.xml`, `PaperDollFrame.lua`, `StaticPopup.lua`,
`UIParent.lua`.

## What landed

- `crates/benilla-app/assets/ui/RwCharacter.xml`: `RustWrathCharacterFrame`, an `RW.Window`
  (384 x 512) registered as a left UI panel where the stock `CharacterFrame` sits, with the stock
  window's five tabs along the bottom.
  - Pet: model (drag or arrows to turn), name, `UNIT_TYPE_LEVEL_TEMPLATE` level and family, XP
    bar when the pet can gain XP, the happiness icon with its tooltip (happiness, damage share,
    diet), Attributes (the five stats with base and buffs), Combat (damage worked out as the stock
    `PaperDollFrame_SetDamage` does, with speed and DPS in its tooltip; attack power; armor; spell
    bonus when `GetPetSpellBonusDamage` exists), the five resistances with the stock icons, and
    Rename / Abandon through the stock `RENAME_PET` / `ABANDON_PET` pop-ups when
    `PetCanBeRenamed` / `PetCanBeAbandoned` say so.
  - Companions and Mounts: one list of every one learned (no pages of twelve), a search with a
    count, a model preview, Summon / Dismiss (Mount / Dismount), Random (any one not out), right
    click to summon or dismiss, drag a row to an action bar (`PickupCompanion`).
  - The Pet / Companions / Mounts tabs show only what there is; with none, a line says so.
  - Refresh on the stock pet page's events, once a frame.
  - `ToggleCharacter` is wrapped: `"PetPaperDollFrame"` opens or closes ours and hides the stock
    window; any other tab closes ours and calls the stock `ToggleCharacter`. A hook on the stock
    `PetPaperDollFrame`'s `OnShow` catches any other path to the stock pet page.
  - `rwUi_stock_character = 1` keeps the stock window (at `/reload`); an error while ours opens
    hands back to the stock window for the session with one chat line.
- `RwKit.xml`: `bar.tabs` and `bar:SetTabShown(i, on)` on `RW.Tabs`; theme colours `xp`, `good`,
  `bad`.
- `layer.toc`, `manifest::WRATH_LAYER` and its test list: the file, after `RwOptions.xml`.
- `shipped_xml_tests.rs`: `the_character_window_takes_the_pet_tab` (data-gated).

## What the owner looks at

Build the client. Press C, then the Pet tab (or the Pet tab's key binding): ours opens in the
stock window's place. With a hunter or warlock pet: the model, stats, tooltips, happiness. Then
Companions and Mounts: search, Summon, Random, right click, drag to a bar. Click Character: the
stock window opens at the paper doll, and its Pet tab comes back to ours.

## Not done

- The Character, Reputation, Skills and Currency pages (stock until built).
- Pet talents stay in the talent window, as stock.
- Companion cooldowns are not drawn on the rows.

## Checks

- Every `<Script>` in `assets/ui` compiles as Lua 5.1 (lupa `lua51`); every file parses as XML.
- A stubbed run in lupa with stand-in pet, companion and stat calls: the Pet tab opens ours
  without asking the stock window; the pet page lists name and the five stats (a buffed one in
  the good colour); companions list two with the active one marked; a search narrows to one;
  mounts list one; with the pet gone, asking for the pet page stays on mounts; another tab closes
  ours and opens the stock window at that tab; the Pet tab toggles; an error while opening hands
  back to the stock pet page, says so once, and stays stock for the session.
- The kit, style sheet and options checks still pass, with a stricter stand-in frame (only method
  names answer with a function).
- rustfmt on the two Rust files. No Cargo run (owner rule). The new Rust test is data-gated, so
  CI skips it: unrun. Run locally: `cargo test -p benilla-app the_character_window`.
- Not seen in the client.
