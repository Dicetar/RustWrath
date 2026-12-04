"""Parse-only syntax check of Lua files with Cheat Engine's Lua 5.3 DLL (no code runs)."""
import ctypes
import sys

lua = ctypes.CDLL(r"C:\Program Files\Cheat Engine 7.4\lua53-64.dll")
lua.luaL_newstate.restype = ctypes.c_void_p
lua.luaL_loadbufferx.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p, ctypes.c_char_p]
lua.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
lua.lua_tolstring.restype = ctypes.c_char_p
lua.lua_close.argtypes = [ctypes.c_void_p]

failed = 0
for path in sys.argv[1:]:
    data = open(path, "rb").read()
    if b" ~ " in data or b"(h1 ~" in data:
        print(f"WARN {path}: '~' operator is Lua 5.3 only")
    L = lua.luaL_newstate()
    status = lua.luaL_loadbufferx(L, data, len(data), ("@" + path).encode(), b"t")
    if status != 0:
        failed += 1
        print(f"FAIL {path}: {lua.lua_tolstring(L, -1, None).decode(errors='replace')}")
    else:
        print(f"ok   {path}")
    lua.lua_close(L)
sys.exit(1 if failed else 0)
