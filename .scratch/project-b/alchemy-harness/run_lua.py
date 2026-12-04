"""Runs a Lua file with Cheat Engine's Lua 5.3 DLL (standard libs), printing errors."""
import ctypes
import sys

lua = ctypes.CDLL(r"C:\Program Files\Cheat Engine 7.4\lua53-64.dll")
lua.luaL_newstate.restype = ctypes.c_void_p
lua.luaL_openlibs.argtypes = [ctypes.c_void_p]
lua.luaL_loadbufferx.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p, ctypes.c_char_p]
lua.lua_pcallk.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_void_p, ctypes.c_void_p]
lua.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
lua.lua_tolstring.restype = ctypes.c_char_p
lua.lua_close.argtypes = [ctypes.c_void_p]

path = sys.argv[1]
data = open(path, "rb").read()
L = lua.luaL_newstate()
lua.luaL_openlibs(L)
status = lua.luaL_loadbufferx(L, data, len(data), ("@" + path).encode(), b"t")
if status == 0:
    status = lua.lua_pcallk(L, 0, 0, 0, None, None)
if status != 0:
    print("ERROR:", lua.lua_tolstring(L, -1, None).decode(errors="replace"))
sys.stdout.flush()
lua.lua_close(L)
sys.exit(1 if status else 0)
