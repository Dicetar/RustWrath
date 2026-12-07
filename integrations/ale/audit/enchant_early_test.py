"""Runs enchant_early_test.lua against rustwrath_enchant_rows.lua in lupa's Lua 5.2 (ALE's dialect).

    python integrations/ale/audit/enchant_early_test.py

Needs `pip install lupa`. Prints one PASS/FAIL line per case; exits 1 on any FAIL.
"""
import pathlib
import site
import sys

sys.path.append(site.getusersitepackages())  # lupa may be a --user install; python -I hides that
import lupa.lua52 as lua  # noqa: E402

here = pathlib.Path(__file__).resolve().parent
rt = lua.LuaRuntime()
rt.globals().SCRIPT = str(here.parent / "rustwrath_enchant_rows.lua")
out = rt.execute((here / "enchant_early_test.lua").read_text(encoding="utf-8"))
print(out)
sys.exit(1 if "FAIL" in out else 0)
