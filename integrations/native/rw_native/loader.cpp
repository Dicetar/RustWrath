#ifndef RW_NATIVE_IMPLEMENTATION
#define RW_NATIVE_IMPLEMENTATION 0
#endif

#include <Windows.h>
#include <DbgHelp.h>

#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <initializer_list>
#include <iterator>
#include <string>
#include <unordered_map>
#include <vector>

#include "api.h"

#if !RW_NATIVE_IMPLEMENTATION
extern "C" __declspec(dllexport) int luaopen_rw_native(lua_State* state);
#endif

#if RW_NATIVE_IMPLEMENTATION
#include "ObjectMgr.h"
#endif

namespace
{
constexpr char kLogPrefix[] = "[rw_native] ";
constexpr char kImplementationExport[] = "luaopen_rw_native_impl";

struct LuaApi
{
    lua_createtable_fn createtable = nullptr;
    lua_pushstring_fn pushstring = nullptr;
    lua_pushcclosure_fn pushcclosure = nullptr;
    lua_setfield_fn setfield = nullptr;
};

LuaApi g_lua;
HANDLE g_process = GetCurrentProcess();
DWORD64 g_imageBase = 0;
HMODULE g_module = nullptr;
std::string g_abi;

// This DLL's own handle (DllMain), for the log file beside it. g_module can point at another DLL.
HMODULE g_self = nullptr;

// A file beside this DLL (run/lua_cmodules on BridgeLab).
std::wstring ModuleSibling(wchar_t const* name)
{
    wchar_t path[MAX_PATH]{};
    DWORD length = g_self ? GetModuleFileNameW(g_self, path, ARRAYSIZE(path)) : 0;
    if (!length || length >= ARRAYSIZE(path))
        return {};
    std::wstring file(path, length);
    return file.substr(0, file.find_last_of(L"\\/") + 1) + name;
}

// BridgeLab runs worldserver headless, so stderr is lost: every line is also appended to
// rw_native.log beside this DLL.
void AppendLogFile(std::string const& line)
{
    std::wstring file = ModuleSibling(L"rw_native.log");
    if (file.empty())
        return;

    SYSTEMTIME now{};
    GetLocalTime(&now);
    char stamp[32]{};
    std::snprintf(stamp, sizeof(stamp), "%04u-%02u-%02u %02u:%02u:%02u ", now.wYear, now.wMonth,
                  now.wDay, now.wHour, now.wMinute, now.wSecond);
    if (FILE* out = _wfopen(file.c_str(), L"ab"))
    {
        std::fprintf(out, "%s%s%s\r\n", stamp, kLogPrefix, line.c_str());
        std::fclose(out);
    }
}

void LogLine(std::string const& message)
{
    std::fprintf(stderr, "%s%s\n", kLogPrefix, message.c_str());
    std::fflush(stderr);
    OutputDebugStringA(kLogPrefix);
    OutputDebugStringA(message.c_str());
    OutputDebugStringA("\n");
    AppendLogFile(message);
}

void LogLine(char const* message)
{
    LogLine(std::string(message));
}

std::string GuidText(GUID const& guid)
{
    char text[64]{};
    std::snprintf(text, sizeof(text),
                  "%08lX-%04hX-%04hX-%02hhX%02hhX-%02hhX%02hhX%02hhX%02hhX%02hhX%02hhX",
                  static_cast<unsigned long>(guid.Data1), guid.Data2, guid.Data3,
                  guid.Data4[0], guid.Data4[1], guid.Data4[2], guid.Data4[3],
                  guid.Data4[4], guid.Data4[5], guid.Data4[6], guid.Data4[7]);
    return text;
}

// DbgHelp walks the whole PDB for one function or variable name: 0.4-1.5 s each, with the world
// stopped, once per process and DLL version. The answers are fixed for one build of the server, so
// they are kept in rw_native.symbols beside this DLL as "<offset in the exe> <name>" lines under a
// line naming the build. A file for any other build is ignored and replaced.
class SymbolFile
{
public:
    void Open(std::string const& build, DWORD imageSize)
    {
        _known.clear();
        _path = ModuleSibling(L"rw_native.symbols");
        std::ifstream file(_path, std::ios::binary);
        std::string line;
        bool current = std::getline(file, line) && !file.eof() && line == build;
        while (current && std::getline(file, line) && !file.eof()) // eof here: a torn last line
        {
            char* name = nullptr;
            DWORD64 offset = std::strtoull(line.c_str(), &name, 16);
            if (offset && offset < imageSize && *name == ' ')
                _known.emplace(name + 1, offset);
        }
        file.close();
        if (!current)
            std::ofstream(_path, std::ios::binary | std::ios::trunc) << build << '\n';
    }

    DWORD64 Find(char const* name) const
    {
        auto itr = _known.find(name);
        return itr == _known.end() ? 0 : itr->second;
    }

    void Add(char const* name, DWORD64 offset)
    {
        if (_path.empty() || !_known.emplace(name, offset).second)
            return;
        char hex[24];
        std::snprintf(hex, sizeof(hex), "%llx ", static_cast<unsigned long long>(offset));
        std::ofstream(_path, std::ios::binary | std::ios::app) << std::string(hex) + name + '\n';
    }

private:
    std::wstring _path;
    std::unordered_map<std::string, DWORD64> _known;
} g_symbols;

FARPROC ResolveSymbol(char const* name)
{
    if (DWORD64 offset = g_symbols.Find(name))
        return reinterpret_cast<FARPROC>(g_imageBase + offset);

    SYMBOL_INFO_PACKAGE symbol{};
    symbol.si.SizeOfStruct = sizeof(SYMBOL_INFO);
    symbol.si.MaxNameLen = MAX_SYM_NAME;
    if (!SymFromName(g_process, name, &symbol.si))
        return nullptr;
    g_symbols.Add(name, symbol.si.Address - g_imageBase);
    return reinterpret_cast<FARPROC>(symbol.si.Address);
}

FARPROC ResolveSymbol(std::initializer_list<char const*> names)
{
    for (char const* name : names)
        if (FARPROC symbol = ResolveSymbol(name))
            return symbol;
    return nullptr;
}

bool LoadExecutableSymbols()
{
    g_imageBase = reinterpret_cast<DWORD64>(GetModuleHandleW(nullptr));
    if (!g_imageBase)
    {
        LogLine("cannot locate the current executable");
        return false;
    }

    if (!SymInitialize(g_process, nullptr, FALSE))
    {
        DWORD error = GetLastError();
        if (error != ERROR_INVALID_PARAMETER)
        {
            LogLine("SymInitialize failed, error " + std::to_string(error));
            return false;
        }
        LogLine("SymInitialize: DbgHelp was already initialized in this process; reusing it");
    }

    // Load the PDB now and keep decorated names. Checked offline against BridgeLab's
    // run/bin/worldserver.exe (2026-12-03): with SYMOPT_DEFERRED_LOADS the module info below
    // reports no PDB (GUID zero, age 0), so the ABI gate refused every load; with SYMOPT_UNDNAME
    // every decorated name (`?instance@ObjectMgr@@SAPEAV1@XZ`) missed. The eager load takes ~2 s
    // once per process.
    SymSetOptions((SymGetOptions() | SYMOPT_LOAD_LINES) & ~(SYMOPT_UNDNAME | SYMOPT_DEFERRED_LOADS));

    auto* dos = reinterpret_cast<IMAGE_DOS_HEADER*>(g_imageBase);
    if (dos->e_magic != IMAGE_DOS_SIGNATURE)
    {
        LogLine("current executable has an invalid DOS header");
        return false;
    }
    auto* nt = reinterpret_cast<IMAGE_NT_HEADERS*>(g_imageBase + dos->e_lfanew);
    if (nt->Signature != IMAGE_NT_SIGNATURE)
    {
        LogLine("current executable has an invalid NT header");
        return false;
    }

    IMAGE_DATA_DIRECTORY const& debug = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_DEBUG];
    auto* entries = reinterpret_cast<IMAGE_DEBUG_DIRECTORY*>(g_imageBase + debug.VirtualAddress);
    GUID executablePdbGuid{};
    DWORD executablePdbAge = 0;
    bool hasCodeView = false;
    for (DWORD i = 0; i < debug.Size / sizeof(IMAGE_DEBUG_DIRECTORY); ++i)
    {
        if (entries[i].Type != IMAGE_DEBUG_TYPE_CODEVIEW || entries[i].SizeOfData < 24)
            continue;

        auto const* cv = reinterpret_cast<BYTE const*>(g_imageBase + entries[i].AddressOfRawData);
        if (*reinterpret_cast<DWORD const*>(cv) != 0x53445352) // RSDS
            continue;

        std::memcpy(&executablePdbGuid, cv + 4, sizeof(executablePdbGuid));
        std::memcpy(&executablePdbAge, cv + 20, sizeof(executablePdbAge));
        hasCodeView = true;
        break;
    }
    if (!hasCodeView)
    {
        LogLine("executable has no RSDS CodeView record; refusing an unverified ABI");
        return false;
    }

    wchar_t imagePath[MAX_PATH]{};
    DWORD imagePathLength = GetModuleFileNameW(nullptr, imagePath, ARRAYSIZE(imagePath));
    if (!imagePathLength || imagePathLength >= ARRAYSIZE(imagePath))
    {
        LogLine("cannot determine the worldserver executable path");
        return false;
    }

    if (!SymLoadModuleExW(g_process, nullptr, imagePath, nullptr, g_imageBase,
                          nt->OptionalHeader.SizeOfImage, nullptr, 0) &&
        GetLastError() != ERROR_SUCCESS)
    {
        LogLine("SymLoadModuleEx failed to load executable symbols/PDB, error " +
                std::to_string(GetLastError()));
        return false;
    }

    IMAGEHLP_MODULEW64 module{};
    module.SizeOfStruct = sizeof(module);
    if (!SymGetModuleInfoW64(g_process, g_imageBase, &module))
    {
        LogLine("SymGetModuleInfoW64 failed, error " + std::to_string(GetLastError()));
        return false;
    }
    if (module.SymType != SymPdb)
    {
        // A module DbgHelp already knew (loaded earlier, e.g. deferred by another caller) may
        // still be unloaded: load it explicitly and ask again.
        SymUnloadModule64(g_process, g_imageBase);
        SymLoadModuleExW(g_process, nullptr, imagePath, nullptr, g_imageBase,
                         nt->OptionalHeader.SizeOfImage, nullptr, 0);
        module = {};
        module.SizeOfStruct = sizeof(module);
        SymGetModuleInfoW64(g_process, g_imageBase, &module);
    }
    if (std::memcmp(&module.PdbSig70, &executablePdbGuid, sizeof(GUID)) != 0 ||
        module.PdbAge != executablePdbAge)
    {
        std::wstring loaded(module.LoadedPdbName);
        LogLine("matching PDB GUID/age could not be verified; refusing the native module (exe " +
                GuidText(executablePdbGuid) + ":" + std::to_string(executablePdbAge) + ", DbgHelp " +
                GuidText(module.PdbSig70) + ":" + std::to_string(module.PdbAge) + ", SymType " +
                std::to_string(module.SymType) + ", pdb " + std::string(loaded.begin(), loaded.end()) + ")");
        return false;
    }
    LogLine("verified PDB " + GuidText(executablePdbGuid) + ":" + std::to_string(executablePdbAge));
    g_abi = GuidText(executablePdbGuid) + ":" + std::to_string(executablePdbAge);
    g_symbols.Open(g_abi + " " + std::to_string(nt->FileHeader.TimeDateStamp) + " " +
                       std::to_string(nt->OptionalHeader.SizeOfImage),
                   nt->OptionalHeader.SizeOfImage);

    g_lua.createtable = reinterpret_cast<lua_createtable_fn>(ResolveSymbol({"lua_createtable", "lua_createtable@@"}));
    g_lua.pushstring = reinterpret_cast<lua_pushstring_fn>(ResolveSymbol("lua_pushstring"));
    g_lua.pushcclosure = reinterpret_cast<lua_pushcclosure_fn>(ResolveSymbol("lua_pushcclosure"));
    g_lua.setfield = reinterpret_cast<lua_setfield_fn>(ResolveSymbol("lua_setfield"));
    if (!g_lua.createtable || !g_lua.pushstring || !g_lua.pushcclosure || !g_lua.setfield)
    {
        LogLine("one or more required Lua symbols are missing from the verified PDB");
        return false;
    }
    return true;
}

#if RW_NATIVE_IMPLEMENTATION
using ObjectMgrInstance = ObjectMgr* (*)();
using GetItemTemplate = ItemTemplate const* (*)(ObjectMgr*, uint32);
ObjectMgrInstance g_objectMgrInstance = nullptr;
GetItemTemplate g_getItemTemplate = nullptr;

bool ResolveObjectMgr()
{
    g_objectMgrInstance = reinterpret_cast<ObjectMgrInstance>(ResolveSymbol({
        "?instance@ObjectMgr@@SAPEAV1@XZ", "ObjectMgr::instance"}));
    if (!g_objectMgrInstance)
    {
        LogLine("ObjectMgr::instance is missing from the verified PDB");
        return false;
    }

    g_getItemTemplate = reinterpret_cast<GetItemTemplate>(ResolveSymbol({
        "?GetItemTemplate@ObjectMgr@@QEAAPEBUItemTemplate@@I@Z", "ObjectMgr::GetItemTemplate"}));
    if (!g_getItemTemplate)
    {
        LogLine("ObjectMgr::GetItemTemplate is missing from the verified PDB");
        return false;
    }
    return true;
}
#endif

int Version(lua_State* state)
{
    g_lua.pushstring(state, "1");
    return 1;
}

int Abi(lua_State* state)
{
    g_lua.pushstring(state, g_abi.c_str());
    return 1;
}

#if RW_NATIVE_IMPLEMENTATION
int ProbeItemName(lua_State* state)
{
    ItemTemplate const* item = (g_objectMgrInstance && g_getItemTemplate)
        ? g_getItemTemplate(g_objectMgrInstance(), 25)
        : nullptr;
    g_lua.pushstring(state, item ? item->Name1.c_str() : "<missing>");
    return 1;
}
#endif

#if !RW_NATIVE_IMPLEMENTATION
std::wstring ModuleDirectory()
{
    HMODULE module = nullptr;
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                                GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                            reinterpret_cast<LPCWSTR>(&luaopen_rw_native), &module))
        return {};

    wchar_t path[MAX_PATH]{};
    DWORD length = GetModuleFileNameW(module, path, ARRAYSIZE(path));
    if (!length || length >= ARRAYSIZE(path))
        return {};
    std::wstring result(path, length);
    auto slash = result.find_last_of(L"\\/");
    return slash == std::wstring::npos ? L"." : result.substr(0, slash);
}

std::wstring NewestImplementation()
{
    std::wstring directory = ModuleDirectory();
    if (directory.empty())
        return {};

    WIN32_FIND_DATAW data{};
    HANDLE find = FindFirstFileW((directory + L"\\rw_native_*.dll").c_str(), &data);
    if (find == INVALID_HANDLE_VALUE)
        return {};

    int newest = -1;
    std::wstring selected;
    do
    {
        std::wstring name = data.cFileName;
        constexpr wchar_t prefix[] = L"rw_native_";
        if (name.size() <= std::size(prefix) - 1 + 4 ||
            name.substr(0, std::size(prefix) - 1) != prefix ||
            name.substr(name.size() - 4) != L".dll")
            continue;
        try
        {
            int version = std::stoi(name.substr(std::size(prefix) - 1,
                                                name.size() - (std::size(prefix) - 1) - 4));
            if (version > newest)
            {
                newest = version;
                selected = directory + L"\\" + name;
            }
        }
        catch (...) { }
    } while (FindNextFileW(find, &data));
    FindClose(find);
    return selected;
}
#endif
}

namespace rw_native
{
void SetFunction(lua_State* state, char const* name, lua_CFunction function)
{
    g_lua.pushcclosure(state, function, 0);
    g_lua.setfield(state, -2, name);
}

#if RW_NATIVE_IMPLEMENTATION
void RegisterNamedHook(lua_State* state, char const* table, char const* exportName)
{
    using RegisterHook = void (*)(lua_State*);
    auto hook = reinterpret_cast<RegisterHook>(GetProcAddress(g_module, exportName));
    if (!hook)
    {
        LogLine(std::string("cannot register `") + table + "`: missing export " + exportName);
        return;
    }
    LogLine(std::string("registering `") + table + "`");
    hook(state);
}

void RegisterTableHooks(lua_State* state)
{
    // H01-03 through H01-06 each add one registration line here.
    RegisterNamedHook(state, "item_template", "rw_register_item_template");
    RegisterNamedHook(state, "gameobject_template", "rw_register_gameobject_template");
    RegisterNamedHook(state, "creature_template_model", "rw_register_creature_model");
    RegisterNamedHook(state, "spellitemenchantment_dbc", "rw_register_spellitemenchantment");
    RegisterNamedHook(state, "spell_dbc", "rw_register_spell_dbc");
    RegisterNamedHook(state, "spell_proc", "rw_register_spell_proc");
    RegisterNamedHook(state, "spell_linked_spell", "rw_register_spell_linked_spell");
    RegisterNamedHook(state, "quest_template", "rw_register_quest_template");
}

void* Symbol(char const* name)
{
    return reinterpret_cast<void*>(ResolveSymbol(name));
}

namespace
{
bool FindType(char const* type, ULONG& typeIndex)
{
    SYMBOL_INFO_PACKAGE symbol{};
    symbol.si.SizeOfStruct = sizeof(SYMBOL_INFO);
    symbol.si.MaxNameLen = MAX_SYM_NAME;
    if (!SymGetTypeFromName(g_process, g_imageBase, type, &symbol.si))
        return false;
    typeIndex = symbol.si.TypeIndex;
    return true;
}
}

std::int64_t TypeSize(char const* type)
{
    ULONG typeIndex = 0;
    ULONG64 length = 0;
    if (!FindType(type, typeIndex) ||
        !SymGetTypeInfo(g_process, g_imageBase, typeIndex, TI_GET_LENGTH, &length))
        return -1;
    return static_cast<std::int64_t>(length);
}

std::int64_t MemberOffset(char const* type, char const* member)
{
    ULONG typeIndex = 0;
    DWORD count = 0;
    if (!FindType(type, typeIndex) ||
        !SymGetTypeInfo(g_process, g_imageBase, typeIndex, TI_GET_CHILDRENCOUNT, &count) || !count)
        return -1;

    std::vector<char> buffer(sizeof(TI_FINDCHILDREN_PARAMS) + count * sizeof(ULONG));
    auto* children = reinterpret_cast<TI_FINDCHILDREN_PARAMS*>(buffer.data());
    children->Count = count;
    if (!SymGetTypeInfo(g_process, g_imageBase, typeIndex, TI_FINDCHILDREN, children))
        return -1;

    std::wstring wanted(member, member + std::strlen(member));
    for (DWORD i = 0; i < count; ++i)
    {
        WCHAR* name = nullptr;
        if (!SymGetTypeInfo(g_process, g_imageBase, children->ChildId[i], TI_GET_SYMNAME, &name) ||
            !name)
            continue;
        bool match = wanted == name;
        LocalFree(name);
        DWORD offset = 0;
        if (match &&
            SymGetTypeInfo(g_process, g_imageBase, children->ChildId[i], TI_GET_OFFSET, &offset))
            return offset;
    }
    return -1;
}

// The core has a global `class Log`; the loader's own helper is LogLine so a bare call is never
// ambiguous.
void Log(std::string const& message)
{
    LogLine(message);
}
#else
void RegisterNamedHook(lua_State*, char const*, char const*)
{
}

void RegisterTableHooks(lua_State*)
{
}
#endif
}

#if RW_NATIVE_IMPLEMENTATION
extern "C" __declspec(dllexport) int luaopen_rw_native_impl(lua_State* state)
{
    if (!LoadExecutableSymbols() || !ResolveObjectMgr())
        return 0;

    g_lua.createtable(state, 0, 3);
    rw_native::SetFunction(state, "version", Version);
    rw_native::SetFunction(state, "abi", Abi);
    rw_native::SetFunction(state, "probe_item_name", ProbeItemName);
    rw_native::RegisterTableHooks(state);
    LogLine("loaded verified implementation");
    return 1;
}
#else
extern "C" __declspec(dllexport) int luaopen_rw_native(lua_State* state)
{
    std::wstring implementation = NewestImplementation();
    if (implementation.empty())
    {
        LogLine("no versioned implementation DLL found beside rw_native.dll");
        return 0;
    }

    g_module = LoadLibraryW(implementation.c_str());
    if (!g_module)
    {
        LogLine("could not load the newest versioned implementation DLL");
        return 0;
    }

    using OpenModule = int (*)(lua_State*);
    auto open = reinterpret_cast<OpenModule>(GetProcAddress(g_module, kImplementationExport));
    if (!open)
    {
        LogLine("versioned implementation has no luaopen_rw_native_impl entry point");
        return 0;
    }
    return open(state);
}
#endif

BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, LPVOID)
{
    if (reason == DLL_PROCESS_ATTACH)
    {
        g_module = instance;
        g_self = instance;
        DisableThreadLibraryCalls(instance);
    }
    return TRUE;
}
