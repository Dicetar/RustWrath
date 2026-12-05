# Alchemy mock harness

Lua 5.3 mock tests for the ALE alchemy scripts in `integrations/ale`. Nothing here touches the
server, the database or the client.

Setup, once: `python -m pip install --user lupa` (a Python package with its own Lua 5.3).

    python -I run_lua.py <this folder>/test_all.lua          # every ALE file in one mock server, ~25 s
    python -I run_lua.py <this folder>/test_w8_summons.lua   # one wave (also w7_mind, w10_uniques)
    python -I lua_syntax.py <files...>                       # parse only

`test_all.lua` and the `test_w7`/`test_w8`/`test_w10` files find `integrations/ale` from their own
path, so they run from any worktree. The older `test_w2`..`test_w4` and `test_alch_h01` files still
name a fixed worktree in their `path` line. `data/` holds ALE's method and hook lists and two
table column lists the mock checks calls against.

**Never load Lua from the Cheat Engine folder.** The runners used to load
`C:\Program Files\Cheat Engine 7.4\lua53-64.dll`, and Black Desert's anticheat closed the game
whenever such a run was alive (2026-12-05).

A `STUB MISSING X` error means a script called an ALE method the mock has no stub for. If
`LuaFunctions.cpp` in mod-ale has it, add a stub; if not, the script is calling a method the
server does not have.
