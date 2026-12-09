"""Runs alchemy_loop_test.lua in lupa's Lua 5.2 (never a game tool's Lua DLL).

Usage: python integrations/ale/audit/alchemy_loop_test.py
"""
import os
import site
import sys

sys.path.append(site.getusersitepackages())  # lupa is a --user install; python -I hides that
import lupa.lua52 as lupa52  # noqa: E402

here = os.path.dirname(os.path.abspath(__file__))
path = os.path.join(here, "alchemy_loop_test.lua")
data = open(path, "rb").read()
lua = lupa52.LuaRuntime(unpack_returned_tuples=True)
# Load with the file's name so the test finds its neighbours from debug.getinfo.
run = lua.eval("""function(src, name)
  local f, err = load(src, name, 't')
  if not f then return false, err end
  local ok, perr = pcall(f)
  return ok, perr
end""")
ok, err = run(data, "@" + path)
sys.stdout.flush()
lua.execute("io.stdout:flush()")
if not ok:
    print("ERROR:", err if isinstance(err, str) else
          err.decode(errors="replace") if isinstance(err, bytes) else str(err))
sys.stdout.flush()
sys.exit(0 if ok else 1)
