"""Runs one mock-world Lua test against a server script, through lupa (never a game tool's Lua).

Usage: python run_lua_test.py <test.lua> <script under test>

The test reads the script's path from `arg[1]` and `dofile`s it inside its own mock of the ALE
API. `souls_shot_test.lua` covers rustwrath_souls.lua's swings and shots:

    python run_lua_test.py souls_shot_test.lua ../rustwrath_souls.lua
"""
import sys

from lupa import LuaRuntime

lua = LuaRuntime(unpack_returned_tuples=True)
lua.globals().arg = lua.table_from({1: sys.argv[2]}) if len(sys.argv) > 2 else None
with open(sys.argv[1], encoding="utf-8") as fh:
    lua.execute(fh.read())
