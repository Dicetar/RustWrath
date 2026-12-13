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
  Key; the "restart the game" alert; the screenshot key while binding.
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
