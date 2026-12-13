# Options: every stock option in the new window

Status: landed on main; waiting for the owner to `/reload` and look
Owner: Claude Code / Opus 5.5
Branch: feat/ember-ui
Issue: none
Follows: `2026-12-11-options-second-pass.md` and `cb98ad4b2` (Display, Graphics, Sound, Key Bindings).

The owner's goal (2026-12-13): "move every option, suboption, window, check and so on from original
options/interface to new UI. Check 3 times and stop only then 100% is done." Read as the whole stock
options system: the Interface, Video, Sound and Key Bindings windows and the game menu.

## What was added

- Display: refresh, disable resize, triple buffering, hardware cursor, reduce input lag, use UI
  scale, use desktop gamma; resolution and multisampling have defaults.
- Graphics: the video quality presets (the stock `GraphicsQualityLevels`), terrain blending,
  particle density, shadow quality, environment detail, ground clutter density and radius, texture
  resolution, player textures, specular lighting, projected textures.
- New pages: Stereo, Voice, Languages, and Battle.net where the stock page does not register.
- Sound: sound effects, pet sounds, headphone mode, death knight voices, quality, output device,
  channels, hardware.
- Interface pages: a control the stock page hides keeps its row, dim, "(not in use)": the
  conversation options without Battle.net, and the chat window click, which comes and goes with
  the chat style.
- Cancel (everything back to what the window opened with, key bindings and their set included);
  Defaults asks first, All Settings (the pages the stock window holds) or These Settings; Unbind
  Key; the "restart the game" alert; the screenshot key and the wheel while binding.
- The game menu has the kit's title bar.
- `RW.Slider` (kit): rounding to the step no longer leaves the range (View distance at its maximum
  asked for 780 and the client refused it).

**Honest labels.** A setting the client stores but nothing reads says "(no effect yet)"; one the
client has no CVar for (voice chat, English audio, the Battle.net toasts) says "(not in this
client)" and is dim. These are rows, not features: making them act is renderer, mixer or server
work.

Not moved: `MacOptionsFrame` (Mac only; the stock menu hides its button on Windows) and
`GameMenuButtonRatings` (hidden in stock).

`/reload` shows it; no Rust outside a test changed.

## The three checks

1. **Coverage, by machine.** Every named control in the stock `InterfaceOptionsPanels.xml`,
   `VideoOptionsPanels.xml` and `AudioOptionsPanels.xml` against our rows: 218 controls, 0 missing.
   Ranges against the stock `*Options` tables: 8 differ on purpose (finer volume, gamma and
   particle steps, a wider UI scale, view distance and particle density kept to what the client
   accepts). Every global the window reads exists in the stock files or the client.
2. **Behaviour**, in lupa over the real stock panel code and strings: the five presets, staged
   display rows, Okay, Cancel (stock controls, our rows, bindings and their set, the resolution),
   Defaults (these / all), Unbind, the wheel as a key, the restart alert, gamma's direction, controls
   stock hides, 39 per-choice tooltips against the stock source.
3. **An independent reviewer**, twice. First pass, 18 findings, the worst one real and missed by 1
   and 2: stock keeps its page list in a local, so `INTERFACEOPTIONS_FRAMECATEGORIES` never existed
   and the tree had **no Gameplay pages** in the real client (Action Bars among them); opening from
   the game menu also left a hidden panel in the center slot. Both are older than this pass. The
   stand-ins had defined that global; they no longer do. Second pass: 3 small ones. All fixed.

Escape is Cancel, as in the stock windows (a frame of its own stands in `UISpecialFrames` for the
window, so Escape can be told from Okay). The title bar's X, which stock does not have, keeps.

**Not confirmed on the real engine.** Agents do not run Cargo or the client here, and there is no
built test program to run, so whether the Gameplay pages (Action Bars among them) show in the list
is proven only against the stock files in lupa. One command confirms it on the real engine:
`cargo test -p benilla-app the_options_window`; or `/reload`, Escape > Interface.

Unseen in the client. The Rust test now checks the coverage list; it is data-gated, so CI skips it:
`cargo test -p benilla-app the_options_window`.
