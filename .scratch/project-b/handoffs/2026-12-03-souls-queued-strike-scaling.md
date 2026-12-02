# Souls: a queued strike rides the swing instead of replacing it

Status: landed
Owner: Claude Code / Opus 5.5
Branch: fix/souls-queued-strike-scaling
Issue: none
Next: owner live check: Heroic Strike on a heavy swing and on a riposte

Owner report (2026-12-02): Heroic Strike + heavy attack dealt about half of a plain heavy attack.

Cause: `on_hit` (`integrations/ale/rustwrath_souls.lua`) cast the queued on-next-swing spell
(Heroic Strike, Cleave, Maul, Raptor Strike) instead of the kit swing and returned. The strike
then dealt a stock WoW hit through WoW armour: no motion value, grip, counter, sneak or
broken-stance bonus, no Elden Ring defense curve, no stance damage. A failed cast (not power) also
swallowed the swing.

First attempt (1619a0d8b) scaled the strike's own hit by the swing's factor. Live log showed it
still under a plain heavy riposte (`62 x 3.75 -> 233` against `71.9 x 1.60 x riposte = 345`): the
strike's hit had already lost to WoW armour, and at low level its flat bonus is smaller than that.

Fix: `queued_strike` casts the strike (cost, cooldown, failure handling stay stock), zeroes its own
hit in `on_damage_dealt` while `state.strike` is set (the cast resolves at once: speed 0,
`Spell::handle_immediate`), and returns its weapon-damage bonus from `Spell.dbc` (effects
17/58/121 flat, 31 percent; `BasePoints + 1..DieSides`). The swing adds it to its roll for the
creatures the strike struck (else the nearest) before mv, grip, counter, riposte, sneak, broken
and the ER defense curve. The swing keeps the riposte. A strike swing earns no auto-attack rage.
With too little power or a failed cast the swing lands plain.

Not modeled: talents that raise the strike's bonus (Improved Cleave) and procs triggered inside the
strike's cast (their damage is zeroed with it). Main chunk is at Lua's 200-local limit: add no
top-level locals here.

Deployed to `D:\WOW\WM_BridgeLab\run\lua_scripts`; ALE reloaded it without error.
Not checked in game.
