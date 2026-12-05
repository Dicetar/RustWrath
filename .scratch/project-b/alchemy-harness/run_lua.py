"""Runs a Lua file with lupa's bundled Lua 5.3 (standard libs), printing errors.

It used to load Cheat Engine's lua53-64.dll, which made Black Desert's anticheat close the game.
Do not load anything from the Cheat Engine folder."""
import site
import sys

sys.path.append(site.getusersitepackages())  # lupa is a --user install; python -I hides that
import lupa.lua53 as lupa53  # noqa: E402

path = sys.argv[1]
data = open(path, "rb").read()
lua = lupa53.LuaRuntime(unpack_returned_tuples=True)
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
    print("ERROR:", err if isinstance(err, str) else err.decode(errors="replace")
          if isinstance(err, bytes) else str(err))
sys.stdout.flush()
sys.exit(0 if ok else 1)
