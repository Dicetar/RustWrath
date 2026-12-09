"""Runs hooks_test.lua in lupa's Lua 5.2 (ALE's dialect) against the S01-04 hook-example mock.

    python integrations/ale/audit/hooks_test.py

Needs `pip install lupa`. Prints one PASS/FAIL line per case; exits 1 on any FAIL.
"""
import pathlib
import sys

import lupa.lua52 as lua

here = pathlib.Path(__file__).resolve().parent
rt = lua.LuaRuntime()
out = rt.execute((here / "hooks_test.lua").read_text(encoding="utf-8"))
print(out)
sys.exit(1 if "FAIL" in out else 0)
