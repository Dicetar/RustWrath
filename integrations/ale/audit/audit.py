"""Runs audit.lua in lupa's Lua 5.2 (never Cheat Engine's Lua DLL).

Usage: python audit.py <ale dir> <out tsv> [id pattern or -] [foe-player]
"""
import glob
import os
import site
import sys

sys.path.append(site.getusersitepackages())
import lupa.lua52 as lupa52  # noqa: E402

ale, out = sys.argv[1], sys.argv[2]
lua = lupa52.LuaRuntime(unpack_returned_tuples=True)
g = lua.globals()
g.ALE_DIR = ale
g.OUT_PATH = out
g.ONLY = sys.argv[3] if len(sys.argv) > 3 and sys.argv[3] != "-" else None
g.FOE_PLAYER = len(sys.argv) > 4 and sys.argv[4] == "foe-player"
waves = sorted(
    os.path.basename(p)[len("rustwrath_alchemy_"):-len(".lua")]
    for p in glob.glob(os.path.join(ale, "rustwrath_alchemy_w*.lua"))
)
g.WAVES = lua.table_from(waves)
here = os.path.dirname(os.path.abspath(__file__))
with open(os.path.join(here, "audit.lua"), encoding="utf-8") as f:
    lua.execute(f.read())
