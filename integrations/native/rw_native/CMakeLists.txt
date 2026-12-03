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
    CACHE STRING "Definitions copied from the deployed worldserver target")

file(GLOB_RECURSE AC_HEADERS CONFIGURE_DEPENDS
    "${AC_SOURCE_DIR}/src/*.h" "${AC_SOURCE_DIR}/src/*.hpp"
    "${AC_SOURCE_DIR}/deps/*.h" "${AC_SOURCE_DIR}/deps/*.hpp")
set(AC_INCLUDE_DIRS "${AC_SOURCE_DIR}/src" "${AC_SOURCE_DIR}/deps" "${AC_BUILD_DIR}")
foreach(header IN LISTS AC_HEADERS)
    get_filename_component(header_dir "${header}" DIRECTORY)
    list(APPEND AC_INCLUDE_DIRS "${header_dir}")
endforeach()
list(REMOVE_DUPLICATES AC_INCLUDE_DIRS)

set(RW_NATIVE_SOURCES loader.cpp)
# Table modules live in the implementation DLL only; the shim never registers one.
set(RW_NATIVE_TABLE_SOURCES
    item_template.cpp
    gameobject_template.cpp
    creature_model.cpp
    enchant.cpp)
add_library(rw_native SHARED ${RW_NATIVE_SOURCES})
target_compile_features(rw_native PRIVATE cxx_std_20)
target_compile_definitions(rw_native PRIVATE WIN32_LEAN_AND_MEAN ${AC_COMPILE_DEFINITIONS})
target_include_directories(rw_native PRIVATE ${AC_INCLUDE_DIRS})
target_link_libraries(rw_native PRIVATE dbghelp)
set_target_properties(rw_native PROPERTIES PREFIX "" OUTPUT_NAME "rw_native")

# ALE loads this stable module name with require("rw_native"). The implementation is
# versioned separately so Windows never has to replace a mapped DLL.
set(RW_NATIVE_IMPLEMENTATION_VERSION "1" CACHE STRING "Version suffix for the implementation DLL")
add_library(rw_native_impl SHARED ${RW_NATIVE_SOURCES} ${RW_NATIVE_TABLE_SOURCES})
target_compile_features(rw_native_impl PRIVATE cxx_std_20)
target_compile_definitions(rw_native_impl PRIVATE WIN32_LEAN_AND_MEAN ${AC_COMPILE_DEFINITIONS} RW_NATIVE_IMPLEMENTATION=1)
target_include_directories(rw_native_impl PRIVATE ${AC_INCLUDE_DIRS})
target_link_libraries(rw_native_impl PRIVATE dbghelp)
set_target_properties(rw_native_impl PROPERTIES PREFIX "" OUTPUT_NAME "rw_native_${RW_NATIVE_IMPLEMENTATION_VERSION}")

message(STATUS "AzerothCore source: ${AC_SOURCE_DIR}")
message(STATUS "AzerothCore build:  ${AC_BUILD_DIR}")
message(STATUS "Output: stable rw_native.dll plus versioned rw_native_<n>.dll")
