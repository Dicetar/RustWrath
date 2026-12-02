#pragma once

#include <cstdint>
#include <string>

struct lua_State;
using lua_CFunction = int (*)(lua_State*);
using lua_createtable_fn = void (*)(lua_State*, int, int);
using lua_pushstring_fn = char const* (*)(lua_State*, char const*);
using lua_pushcclosure_fn = void (*)(lua_State*, lua_CFunction, int);
using lua_setfield_fn = void (*)(lua_State*, int, char const*);

namespace rw_native
{
// H01 table modules use this helper instead of resolving Lua symbols themselves.
void SetFunction(lua_State* state, char const* name, lua_CFunction function);

// Loads an optional table registration export from this implementation DLL.
void RegisterNamedHook(lua_State* state, char const* table, char const* exportName);

void RegisterTableHooks(lua_State* state);

// The address of a decorated symbol in the verified worldserver image, or nullptr. Table modules
// resolve their own Lua calls and engine entry points through this; the loader keeps only the
// common path (the Lua functions H01-01 itself uses).
void* Symbol(char const* name);

// One `[rw_native]` line, to stderr and the debugger, exactly like the loader's own.
void Log(std::string const& message);
}
