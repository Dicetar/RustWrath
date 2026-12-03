#pragma once

#include "api.h"

#include <cstddef>
#include <cstdint>
#include <initializer_list>
#include <string>

namespace rw::table
{
// The Lua 5.2 calls a table module needs: enough to take one or two integer arguments, refuse
// without raising, and push a result table. Resolved per module from the verified PDB through
// rw_native::Symbol, so a table file never edits the loader's own binding.
using createtable_fn = void (*)(lua_State*, int, int);
using pushstring_fn = char const* (*)(lua_State*, char const*);
using pushlstring_fn = char const* (*)(lua_State*, char const*, std::size_t);
using pushinteger_fn = void (*)(lua_State*, std::int64_t);
using pushnumber_fn = void (*)(lua_State*, double);
using pushboolean_fn = void (*)(lua_State*, int);
using pushnil_fn = void (*)(lua_State*);
using pushcclosure_fn = void (*)(lua_State*, lua_CFunction, int);
using setfield_fn = void (*)(lua_State*, int, char const*);
using rawseti_fn = void (*)(lua_State*, int, int);
using type_fn = int (*)(lua_State*, int);
using tointegerx_fn = std::int64_t (*)(lua_State*, int, int*);

struct Lua
{
    createtable_fn createtable = nullptr;
    pushstring_fn pushstring = nullptr;
    pushlstring_fn pushlstring = nullptr;
    pushinteger_fn pushinteger = nullptr;
    pushnumber_fn pushnumber = nullptr;
    pushboolean_fn pushboolean = nullptr;
    pushnil_fn pushnil = nullptr;
    pushcclosure_fn pushcclosure = nullptr;
    setfield_fn setfield = nullptr;
    rawseti_fn rawseti = nullptr;
    type_fn type = nullptr;
    tointegerx_fn tointegerx = nullptr;

    bool Resolve()
    {
        createtable = reinterpret_cast<createtable_fn>(rw_native::Symbol("lua_createtable"));
        pushstring = reinterpret_cast<pushstring_fn>(rw_native::Symbol("lua_pushstring"));
        pushlstring = reinterpret_cast<pushlstring_fn>(rw_native::Symbol("lua_pushlstring"));
        pushinteger = reinterpret_cast<pushinteger_fn>(rw_native::Symbol("lua_pushinteger"));
        pushnumber = reinterpret_cast<pushnumber_fn>(rw_native::Symbol("lua_pushnumber"));
        pushboolean = reinterpret_cast<pushboolean_fn>(rw_native::Symbol("lua_pushboolean"));
        pushnil = reinterpret_cast<pushnil_fn>(rw_native::Symbol("lua_pushnil"));
        pushcclosure = reinterpret_cast<pushcclosure_fn>(rw_native::Symbol("lua_pushcclosure"));
        setfield = reinterpret_cast<setfield_fn>(rw_native::Symbol("lua_setfield"));
        rawseti = reinterpret_cast<rawseti_fn>(rw_native::Symbol("lua_rawseti"));
        type = reinterpret_cast<type_fn>(rw_native::Symbol("lua_type"));
        tointegerx = reinterpret_cast<tointegerx_fn>(rw_native::Symbol("lua_tointegerx"));
        return createtable && pushstring && pushlstring && pushinteger && pushnumber &&
               pushboolean && pushnil && pushcclosure && setfield && rawseti && type && tointegerx;
    }
};

/// The Lua calls, resolved on first use. Before 2026-12-03 nothing called Resolve(), so every
/// pointer here was null and the first registration crashed the worldserver (BridgeLab,
/// 11:27:57, rw_native_4).
inline bool& resolved()
{
    static bool value = false;
    return value;
}

inline Lua& lua()
{
    static Lua api = [] {
        Lua resolving;
        resolved() = resolving.Resolve();
        return resolving;
    }();
    return api;
}

/// True when every Lua call resolved; a table whose Lua calls are missing is not registered.
inline bool ready()
{
    lua();
    return resolved();
}

/// nil plus a reason: the contract's refusal, never a Lua error.
inline int fail(lua_State* L, std::string const& reason)
{
    Lua& api = lua();
    api.pushnil(L);
    api.pushlstring(L, reason.data(), reason.size());
    return 2;
}

/// Read one positive integer entry. Anything else is a contract refusal, not a raise.
inline bool read_entry(lua_State* L, int index, std::uint32_t& entry, std::string& reason)
{
    Lua& api = lua();
    if (api.type(L, index) != 3 /* LUA_TNUMBER */)
    {
        reason = "bad argument " + std::to_string(index) + ": integer entry expected";
        return false;
    }

    int isNumber = 0;
    std::int64_t value = api.tointegerx(L, index, &isNumber);
    if (!isNumber || value <= 0 || value > 0x7fffffff)
    {
        reason = "bad argument " + std::to_string(index) + ": integer entry expected";
        return false;
    }

    entry = static_cast<std::uint32_t>(value);
    return true;
}

/// Push the sub-table for a name onto the module table that is second on the stack.
struct ExtraFunction
{
    char const* name;
    lua_CFunction function;
};

inline void add_table(lua_State* L, char const* name, lua_CFunction upsert, lua_CFunction range,
                      std::initializer_list<ExtraFunction> extra = {})
{
    if (!ready())
    {
        rw_native::Log(std::string(name) + " is unavailable: Lua calls missing from the PDB");
        return;
    }
    Lua& api = lua();
    api.createtable(L, 0, 2 + static_cast<int>(extra.size()));
    api.pushcclosure(L, upsert, 0);
    api.setfield(L, -2, "upsert");
    api.pushcclosure(L, range, 0);
    api.setfield(L, -2, "upsert_range");
    for (ExtraFunction const& function : extra)
    {
        api.pushcclosure(L, function.function, 0);
        api.setfield(L, -2, function.name);
    }
    api.setfield(L, -2, name);
}

inline void set_string(lua_State* L, char const* key, std::string const& value)
{
    Lua& api = lua();
    api.pushlstring(L, value.data(), value.size());
    api.setfield(L, -2, key);
}

inline void set_int(lua_State* L, char const* key, std::int64_t value)
{
    Lua& api = lua();
    api.pushinteger(L, value);
    api.setfield(L, -2, key);
}

inline void set_number(lua_State* L, char const* key, double value)
{
    Lua& api = lua();
    api.pushnumber(L, value);
    api.setfield(L, -2, key);
}

inline void set_bool(lua_State* L, char const* key, bool value)
{
    Lua& api = lua();
    api.pushboolean(L, value ? 1 : 0);
    api.setfield(L, -2, key);
}

/// The refusal and success lines the contract fixes: one line per call.
inline void log_line(std::string const& line)
{
    rw_native::Log(line);
}
}
