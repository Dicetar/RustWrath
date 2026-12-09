"""Runs craft_core_test.lua against rustwrath_craft_core.lua in lupa's Lua 5.2 (ALE's dialect).

    python integrations/ale/audit/craft_core_test.py

Needs `pip install lupa`. Exits 1 on any FAIL.
"""
import pathlib
import sys

import lupa.lua52 as lua

here = pathlib.Path(__file__).resolve().parent
rt = lua.LuaRuntime()
rt.globals().SCRIPT = str(here.parent / "rustwrath_craft_core.lua").replace("\\", "/")
out = rt.execute((here / "craft_core_test.lua").read_text(encoding="utf-8"))
print(out)
sys.exit(1 if "FAIL" in out else 0)
