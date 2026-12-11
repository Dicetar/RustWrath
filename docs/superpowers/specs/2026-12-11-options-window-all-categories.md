# Options window: every category (2026-12-11)

Status: source landed; not yet seen in game, not compiled here (no Cargo by rule).
Lua was compiled as Lua 5.1 (lupa) and the XML parsed; globals checked from the bytecode.

## What the window holds

`crates/benilla-app/assets/ui/RwOptions.xml`, tree:

- **Gameplay / AddOns**: as before (stock pages drawn as our rows, addon pages parented in).
- **RustWrath**
  - *RustWrath*: kit switches (repaint, stock options / character / pet bar: `/reload`;
    "Use the stock pages and windows here": at once), Gossip window text size, roomy rows,
    height (globals added to `Gossip.xml`), Reload button.
  - *Souls combat*: every `[features]` switch, the `[binds]` keys and the `[live]` settings of
    `benilla-config/combat/souls.toml`, plus the stamina bar (Move / Size / Reset through
    `RustWrathStamina_*`). Written through the new bridge below; applied at once.
- **System** (were rows opening stock windows; now our pages, the stock windows redirect here)
  - *Display*: resolution, windowed, maximized, vsync (staged; Apply or closing the window
    runs `RestartGx`), multisampling (next launch), UI scale, gamma.
  - *Graphics*: view distance, ground clutter, weather, spell detail, texture filtering
    (next launch), full-screen glow, death effect.
  - *Sound*: enable sound, four volumes, music / loop / ambience / error speech / emote
    sounds / background / reverb / listener / output limiter.
  - *Key Bindings*: every binding, two keys each, bound as the stock window binds;
    right-click clears; character-specific tick; Defaults asks twice.
- Each System page has a "Stock window" button. `RustWrathOptions_AddRow(page, spec)` lets
  another file add a row.

Left out because the client has no reader (dead stock options): useUiScale, gxTripleBuffer,
gxCursor, gxFixLag, gxRefresh, desktopGamma, TerrainMip, particleDensity, extShadowQuality,
environmentDetail, groundEffect*, BaseMip, componentTextureLevel, specular,
projectedTextures, stereo, windowResizeLock; Sound_EnableSFX, Sound_EnablePetSounds, HRTF,
DSP, OutputQuality, NumChannels, Hardware, voice chat.

## Rust side

- `souls/config.rs` `options_bridge` (run at the end of the Souls `combat_pass` dispatcher):
  reads CVar `rwSoulsSet` (`<n>;section.key=value;...`, sections features / binds / live),
  edits souls.toml line by line (comments kept), validates, writes atomically, swaps
  `SoulsConfig`, answers in `rwSoulsNow` (`ok` or `error=...`, then every entry).
  Test: `the_options_window_edits_souls_toml_in_place`.
- `sound/mod.rs`: Sound_EnableAllSound, Sound_EnableErrorSpeech, Sound_EnableEmoteSounds now
  have readers (removed from the cvars LUA_ONLY list).

## Restart vs reload

- Lua pages: `/reload`.
- Sound arms and the bridge are in hot-patchable bodies, but `SoulsFeatures` / `BindNames`
  gained a `Serialize` derive: if the Souls page says "No answer from the client", restart.

## Follow-ups

- `LUA_CVAR_LIMIT` (30 Lua-created CVars a process): rows at their default are never saved,
  so they count on every boot. This window adds two (`rwSoulsSet`, `rwSoulsNow`); the kit's
  `rwUi_*` rows add up. Worth raising the limit or exempting `rwUi_*`.
- Unseen in game: the stock-window redirects (game menu's Video / Sound / Key Bindings) and
  where closing returns to.
