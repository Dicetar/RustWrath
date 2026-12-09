"""Runs aura_stats_test.lua against rustwrath_aura_stats.lua in lupa's Lua 5.2 (ALE's dialect).

    python integrations/ale/audit/aura_stats_test.py

Needs `pip install lupa`. Prints one PASS/FAIL line per case; exits 1 on any FAIL.
"""
import pathlib
import sys

import lupa.lua52 as lua

here = pathlib.Path(__file__).resolve().parent
rt = lua.LuaRuntime()
rt.globals().SCRIPT = str(here.parent / "rustwrath_aura_stats.lua")
out = rt.execute((here / "aura_stats_test.lua").read_text(encoding="utf-8"))
print(out)
sys.exit(1 if "FAIL" in out else 0)
