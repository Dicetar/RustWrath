#pragma once

#include <cstdint>
#include <cstring>
#include <string>
#include <type_traits>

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

// A resolved code address as a pointer to member function, so the call keeps the member calling
// convention (`this` first, hidden return slot after it). C++ has no cast from `void*` to a member
// pointer; for the classes H01 calls into (no virtual bases) MSVC's member pointer is exactly the
// code address, which the size check pins.
template <typename Member>
Member MemberFunction(void* address)
{
    static_assert(std::is_member_function_pointer_v<Member>);
    static_assert(sizeof(Member) == sizeof(void*), "member pointer is not a single code address");
    Member member{};
    if (address)
        std::memcpy(&member, &address, sizeof(address));
    return member;
}

// One `[rw_native]` line, to stderr and the debugger, exactly like the loader's own.
void Log(std::string const& message);
}
