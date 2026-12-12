"""Runs any_gear_test.lua against rustwrath_any_gear.lua in lupa's Lua 5.2 (ALE's dialect).

    python integrations/ale/audit/any_gear_test.py

Needs `pip install lupa`. Prints one PASS/FAIL line per case; exits 1 on any FAIL.
"""
import pathlib
import sys

import lupa.lua52 as lua

here = pathlib.Path(__file__).resolve().parent
rt = lua.LuaRuntime()
rt.globals().SCRIPT = str(here.parent / "rustwrath_any_gear.lua")
out = rt.execute((here / "any_gear_test.lua").read_text(encoding="utf-8"))
print(out)
sys.exit(1 if "FAIL" in out else 0)
