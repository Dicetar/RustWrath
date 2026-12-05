"""Parse-only syntax check of Lua files with lupa's bundled Lua 5.3 (no code runs).

It used to load Cheat Engine's lua53-64.dll, which made Black Desert's anticheat close the game.
Do not load anything from the Cheat Engine folder."""
import site
import sys

sys.path.append(site.getusersitepackages())  # lupa is a --user install; python -I hides that
import lupa.lua53 as lupa53  # noqa: E402

lua = lupa53.LuaRuntime(unpack_returned_tuples=True)
check = lua.eval("function(src, name) local f, err = load(src, name, 't'); return f ~= nil, err end")
failed = 0
for path in sys.argv[1:]:
    data = open(path, "rb").read()
    if b" ~ " in data or b"(h1 ~" in data:
        print(f"WARN {path}: '~' operator is Lua 5.3 only")
    ok, err = check(data, "@" + path)
    if not ok:
        failed += 1
        msg = err.decode(errors="replace") if isinstance(err, bytes) else str(err)
        print(f"FAIL {path}: {msg}")
    else:
        print(f"ok   {path}")
sys.exit(1 if failed else 0)
