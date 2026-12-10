"""Runs skinning_test.lua against rustwrath_skinning.lua in lupa's Lua 5.2 (ALE's dialect), and
compile-checks the client chunk in crates/benilla-app/assets/ui/Skinning.xml.

    python integrations/ale/audit/skinning_test.py

Needs pip install lupa. Prints one PASS/FAIL line per case; exits 1 on any FAIL.
"""
import pathlib
import sys
import xml.etree.ElementTree as ET

import lupa.lua52 as lua

here = pathlib.Path(__file__).resolve().parent
repo = here.parents[2]
rt = lua.LuaRuntime()
rt.globals().SCRIPT = str(here.parent / "rustwrath_skinning.lua")
out = rt.execute((here / "skinning_test.lua").read_text(encoding="utf-8"))
print(out)

failed = "FAIL" in out

xml_path = repo / "crates/benilla-app/assets/ui/Skinning.xml"
try:
    chunks = [el.text or "" for el in ET.parse(xml_path).iter("Script")]
    if not chunks or not chunks[0].strip():
        raise ValueError("no <Script> chunk")
    rt.globals().CLIENT_CHUNK = chunks[0]
    # Compile only: the chunk needs the game's globals to run.
    rt.execute("local f, err = load(CLIENT_CHUNK, 'Skinning.xml'); if not f then error(err) end")
    print("PASS Skinning.xml parses and its Lua chunk compiles (Lua 5.2)")
except Exception as exc:  # noqa: BLE001 - any parse or compile failure is the report
    print(f"FAIL Skinning.xml: {exc}")
    failed = True

sys.exit(1 if failed else 0)
