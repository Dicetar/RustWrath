cmake_minimum_required(VERSION 3.24)
project(rw_native LANGUAGES CXX)

if(NOT WIN32)
    message(FATAL_ERROR "rw_native targets the Windows BridgeLab worldserver")
endif()

foreach(required AC_SOURCE_DIR AC_BUILD_DIR)
    if(NOT DEFINED ${required})
        message(FATAL_ERROR "Set -D${required}=<BridgeLab path>")
    endif()
endforeach()

set(AC_COMPILE_DEFINITIONS
    WIN32 _WINDOWS _WIN64 AZEROTHCORE WOTLK MOD_PLAYERBOTS
    NOMINMAX _CRT_SECURE_NO_WARNINGS _CRT_NONSTDC_NO_WARNINGS
    __STDC_LIMIT_MACROS BOOST_DATE_TIME_NO_LIB BOOST_REGEX_NO_LIB
    BOOST_CHRONO_NO_LIB BOOST_SERIALIZATION_NO_LIB BOOST_SYSTEM_USE_UTF8
    BOOST_ASIO_NO_DEPRECATED BOOST_BIND_NO_PLACEHOLDERS SFMT_MEXP=19937 HAVE_SSE2
    FMT_LOCALE FMT_CONSTEVAL= AC_BUILD_TYPE=\"Release\" AC_BUILD_HAS_DEBUG_INFO=0
    ENABLE_VMAP_CHECKS _CRT_SECURE_CPP_OVERLOAD_STANDARD_NAMES BOOST_CONFIG_SUPPRESS_OUTDATED_MESSAGE
    CACHE STRING "Definitions copied from the deployed worldserver target")

# The third-party roots the deployed `game` target compiles with (build/src/server/game/game.vcxproj,
# Release|x64). BridgeLab keeps Boost and OpenSSL next to the source tree, in <BridgeLab>/deps.
get_filename_component(AC_DEPS_DEFAULT "${AC_SOURCE_DIR}/../../deps" ABSOLUTE)
set(AC_DEPS_DIR "${AC_DEPS_DEFAULT}" CACHE PATH "BridgeLab third-party root (Boost, OpenSSL)")
file(GLOB AC_BOOST_DIR LIST_DIRECTORIES true "${AC_DEPS_DIR}/boost_*")
if(NOT AC_BOOST_DIR)
    message(FATAL_ERROR "No boost_* directory under AC_DEPS_DIR=${AC_DEPS_DIR}")
endif()
list(GET AC_BOOST_DIR 0 AC_BOOST_DIR)

# Leaf folders only, exactly like the core: the core includes "ObjectMgr.h", never
# "Globals/ObjectMgr.h". Only the trees `game` itself sees; tools and test mocks stay out.
set(AC_INCLUDE_DIRS
    "${AC_BUILD_DIR}" "${AC_BUILD_DIR}/src/server/game"
    "${AC_BOOST_DIR}" "${AC_DEPS_DIR}/openssl/include"
    "${AC_SOURCE_DIR}/deps/SFMT" "${AC_SOURCE_DIR}/deps/argon2" "${AC_SOURCE_DIR}/deps/fmt/include"
    "${AC_SOURCE_DIR}/deps/g3dlite/include" "${AC_SOURCE_DIR}/deps/recastnavigation/Detour/Include"
    "${AC_SOURCE_DIR}/deps/utf8cpp" "${AC_SOURCE_DIR}/deps/zlib")
foreach(tree common server/database server/game server/shared)
    file(GLOB_RECURSE AC_HEADERS CONFIGURE_DEPENDS "${AC_SOURCE_DIR}/src/${tree}/*.h")
    foreach(header IN LISTS AC_HEADERS)
        get_filename_component(header_dir "${header}" DIRECTORY)
        list(APPEND AC_INCLUDE_DIRS "${header_dir}")
    endforeach()
endforeach()
list(REMOVE_DUPLICATES AC_INCLUDE_DIRS)

set(RW_NATIVE_SOURCES loader.cpp)
# Table modules live in the implementation DLL only; the shim never registers one.
set(RW_NATIVE_TABLE_SOURCES
    item_template.cpp
    gameobject_template.cpp
    creature_model.cpp
    enchant.cpp
    spell.cpp
    quest.cpp)
add_library(rw_native SHARED ${RW_NATIVE_SOURCES})
target_compile_features(rw_native PRIVATE cxx_std_20)
target_compile_options(rw_native PRIVATE /utf-8 /bigobj)
target_compile_definitions(rw_native PRIVATE WIN32_LEAN_AND_MEAN ${AC_COMPILE_DEFINITIONS})
target_include_directories(rw_native PRIVATE ${AC_INCLUDE_DIRS})
target_link_libraries(rw_native PRIVATE dbghelp)
set_target_properties(rw_native PROPERTIES PREFIX "" OUTPUT_NAME "rw_native")

# ALE loads this stable module name with require("rw_native"). The implementation is
# versioned separately so Windows never has to replace a mapped DLL.
set(RW_NATIVE_IMPLEMENTATION_VERSION "1" CACHE STRING "Version suffix for the implementation DLL")
add_library(rw_native_impl SHARED ${RW_NATIVE_SOURCES} ${RW_NATIVE_TABLE_SOURCES})
target_compile_features(rw_native_impl PRIVATE cxx_std_20)
target_compile_options(rw_native_impl PRIVATE /utf-8 /bigobj)
target_compile_definitions(rw_native_impl PRIVATE WIN32_LEAN_AND_MEAN ${AC_COMPILE_DEFINITIONS} RW_NATIVE_IMPLEMENTATION=1)
target_include_directories(rw_native_impl PRIVATE ${AC_INCLUDE_DIRS})
target_link_libraries(rw_native_impl PRIVATE dbghelp)
set_target_properties(rw_native_impl PROPERTIES PREFIX "" OUTPUT_NAME "rw_native_${RW_NATIVE_IMPLEMENTATION_VERSION}")

message(STATUS "AzerothCore source: ${AC_SOURCE_DIR}")
message(STATUS "AzerothCore build:  ${AC_BUILD_DIR}")
message(STATUS "Output: stable rw_native.dll plus versioned rw_native_<n>.dll")
