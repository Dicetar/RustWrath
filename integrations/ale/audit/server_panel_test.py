"""Runs server_panel_test.lua against rustwrath_server_panel.lua in lupa's Lua 5.2 (ALE's dialect).

    python integrations/ale/audit/server_panel_test.py

Needs `pip install lupa`. Prints one PASS/FAIL line per case; exits 1 on any FAIL.
"""
import pathlib
import sys

import lupa.lua52 as lua

here = pathlib.Path(__file__).resolve().parent
rt = lua.LuaRuntime()
rt.globals().SCRIPT = str(here.parent / "rustwrath_server_panel.lua")
out = rt.execute((here / "server_panel_test.lua").read_text(encoding="utf-8"))
print(out)
sys.exit(1 if "FAIL" in out else 0)
