# S02-04 - Souls combat checked on the server

Status: written, not compiled, not built, not run on a server. Lua only syntax-checked (lupa
lua52 load), Rust rustfmt-clean. Owner/agent: DeepSeek (OpenCode). Rules: S01-00. Ticket:
`.scratch/project-b/issues/S02-02-to-07-server-roadmap.md` (S02-04). Nothing pushed yet.

- Core worktree `D:/Projects/wow/server/rw-dev/wt/S02-04-core`, branch `s02-04` from
  `s02-03` (apply S02-02, S02-03 first). Patch:
  `integrations/server/patches/core/S02-04-souls-server-checks.patch`.
- mod-ale worktree `D:/Projects/wow/server/rw-dev/wt/S02-04-ale`, branch `s02-04` from
  `s02-03`. Patch: `integrations/server/patches/mod-ale/S02-04-souls-server-checks.patch`.
- RustWrath worktree `D:/Projects/wow/worktrees/s02-04-souls-server-checks`, branch
  `feat/s02-04-souls-server-checks`, based on `feat/s02-03-custom-stats` (its dependency).

## Design (the ticket's `design:` line)

- **Which checks move first.** Stamina and i-frames, as recommended, plus the attack window and
  the player's poise buffer because they are the same small state:
  - stamina pool + regeneration at the core tick,
  - a roll spends stamina and opens the i-frame window,
  - a reported hit is accepted only inside the attack window, in range and with stamina,
  - a blow on the player takes poise; at zero it breaks for a window.
- **How the client's decided hit is validated.** The client still decides *what* it hit and
  sends `HIT <mv> <guids> ...`. `on_hit` now calls `player:ValidateRWSoulsHit(nearest, cost)`
  before any damage: the core refuses outside the window (a swing's own attack time),
  farther than `hit_range_yards` from the nearest reported target, or without stamina. On
  refusal the Lua sends `REFUSED stamina` (the client flashes its bar) and lands nothing. A
  `VERDICT ... dodge` is honoured only while `player:InRWSoulsIFrames()` is true; otherwise it
  becomes a hit and the client is told `REFUSED iframes`.
- **What stays in Lua.** Damage, motion values, cleave/blob shares, armour and the ER defense
  curve, sneak attacks, creature stance/poise, parry and riposte, guard, ranged shots, stealth,
  the queued strike, and all presentation. The C++ owns only the pool, the windows and the
  player's poise buffer; the Lua rules call into it.
- **Where the state lives (the same named deviation as S02-03).** mod-ale and mod-rustwrath
  cannot link to each other, so the state is `RustWrath::Souls` in the core patch and
  mod-rustwrath owns its lifecycle (tick, rows, logout). The Lua face is in mod-ale. No
  `Player`/`Unit` member or update field was added.

## Core patch

`src/server/game/RustWrath/RWSouls.h/.cpp` (new):

- `SoulsTuning`: base max stamina 100, regen 20/s, regen delay 750 ms, roll 25, hit 10,
  i-frames 600 ms, attack window 350 ms, base poise 100, poise refill 5 s, break 2 s,
  hit range 14 yd, row interval 200 ms. The Lua table overrides every one.
- `RustWrath::Souls` (singleton, world thread, no lock): a per-player entry with the tuning,
  stamina, poise, regen/refill/attack/iframe/break deadlines and the row throttle. Max stamina is
  `baseMaxStamina + S02-03 SoulsStamina`; max poise is `basePoise + S02-03 Poise`.
  `Update(player, diff)` regenerates after the delay and refills poise; `StartRoll`; `InIFrames`;
  `ValidateHit`; `TakeHit` (poise cost `damage / 10`, an ESTIMATE); `Spend`; the getters; `Clear`.
- Deadlines are uint32 `getMSTime()` compared wrap-safely (`int32(now - at) < 0`).

## mod-ale patch

`PlayerMethods.h` and `LuaFunctions.cpp`: `Player:SetRWSoulsTuning(table)`,
`GetRWSoulsStamina()` (current, max), `StartRWSoulsRoll()`, `InRWSoulsIFrames()`,
`SpendRWSoulsStamina(amount)`, `ValidateRWSoulsHit(target[, cost])`, `TakeRWSoulsHit(damage)`,
`GetRWSoulsPoise()` (current, max), `IsRWSoulsPoiseBroken()`. The patch also initializes the
`RustWrath::Stat` locals in S02-03's `GetRWStat`/`AddRWStatMod`/`RemoveRWStatMod` (a
`-Werror` guard; S02-03's own patch predates it).

## mod-rustwrath

`mod_rustwrath_souls.{h,cpp}` + loader: `OnPlayerUpdate` ticks the core and sends a changed row at
most every `row_interval_ms`, `OnPlayerLogin` sends it, `OnPlayerLogout` clears the entry. Row:
`RWROW\tsouls\t<player guid low>\tstamina=<n>\tmax_stamina=<n>\tpoise=<n>\tmax_poise=<n>\tbroken=<0|1>`.

## Lua

`integrations/ale/rustwrath_souls.lua`:

- `RWSouls.TUNING` and wrappers over the ALE methods; every wrapper degrades to a no-op or "no
  objection" when the method is missing, so an older build behaves exactly as before.
- MODE 1 pushes the tuning.
- ROLL: a new roll calls `RWSouls.start_roll`; refused, the speed-up is dropped and `REFUSED
  stamina` is sent.
- HIT: server validation before any damage (above).
- VERDICT: a dodge outside the server's i-frame window becomes a hit; hit/guard take poise, and
  a break sends `POISEBREAK`.
- The protocol header documents `REFUSED` and `POISEBREAK`.

## Client

- `benilla-app/src/rw_souls.rs` (new): the `souls` row store (player guid low -> stamina,
  max, poise, max, broken), exported through `souls_seam`.
- `server_rows.rs`: the `souls` arm.
- `benilla-souls/src/hud.rs`: the stamina bar prefers the server's pool once a row arrived; the
  prediction stays the fallback.
- `benilla-souls/src/server.rs`: parses `REFUSED <reason>` (flashes the bar) and `POISEBREAK`
  (drops the poise reading); the inbound handler now takes `ResMut<SoulsState>`.

## Checks run

- lupa lua52 `load` of `rustwrath_souls.lua`: OK.
- `rustfmt --edition 2021 --check --config skip_children=true` on the changed Rust files: clean.
- Not run: C++ compile, cargo, worldserver, client, DB. No lupa *test* suite exists for
  `rustwrath_souls.lua` (it is checked by load only), so no behavior test was added.

## Risks and open questions

1. **Verdict timing.** The i-frame check runs when `VERDICT` arrives, not at the strike's
   deadline. With a 600 ms window and the client's 500 ms verdict grace a roll pressed late in the
   windup can still be refused, or an early roll accepted after its window. Passing the strike's
   age to C++ is the precise fix.
2. **One target validated.** `ValidateRWSoulsHit` checks the nearest reported unit; the others
   are still bounded by the Lua's 12-yard gather. A per-target loop (or a max range over the
   list) is the next step.
3. **Sprint drain is not wired**; `SpendRWSoulsStamina` exists for it.
4. **Poise cost is an estimate** (`damage / 10`) and a break only resets the reading; no
   stagger animation or immunity is applied. The client shows the bar flash.
5. **The server row is per player, not per creature**; the creature stance stays the Lua's.
6. **Stamina cost of 10 a hit and 25 a roll** are ESTIMATES; the tuning table changes them live.
7. **No persistence**: stamina and poise reset at login, which is right for a short window.
8. **Deploy order:** S02-02 SQL, S02-03 ALTER, then the exe. No new SQL for S02-04.
