# Souls: a queued strike lands as the swing it replaces

Status: landed
Owner: Claude Code / Opus 5.5
Branch: fix/souls-queued-strike-scaling
Issue: none
Next: owner live check: Heroic Strike on a heavy swing and on a riposte

Owner report (2026-12-02): Heroic Strike + heavy attack dealt about half of a plain heavy attack.

Cause: `on_hit` (`integrations/ale/rustwrath_souls.lua`) cast the queued on-next-swing spell
(Heroic Strike, Cleave, Maul) instead of the kit swing and returned, so the strike dealt its stock
100 % hit: the kit's motion value (heavy), the two-hand grip, the counter, sneak and broken-stance
bonuses and the swing's stance (poise) damage were all dropped. Only the riposte multiplier
reached it, through `on_damage_dealt`.

Fix: `on_hit` computes each reported target's swing factor (mv x grip x counter x sneak x broken)
into `state.strike` around the `Spell:Cast`, which resolves synchronously (speed 0,
`Spell::handle_immediate`). `on_damage_dealt` (`PLAYER_EVENT_ON_DAMAGE`) multiplies the strike's
damage by that factor (an unreported Cleave target gets mv x grip), and the riposte on top. After
the cast the strike's targets take the swing's stance damage and the player leaves hiding.
The stance block moved into a helper local to `on_hit`: the main chunk is at Lua's 200-local
limit (a top-level helper failed to load live once, `too many local variables`).

Deployed to `D:\WOW\WM_BridgeLab\run\lua_scripts`; ALE reloaded it without error.
Not checked in game. The strike's damage still goes through WoW armour, not the ER defense curve.
