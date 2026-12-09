// The loader the AzerothCore module build calls: modules/CMakeLists.txt turns the folder name
// `mod-rustwrath` into `mod_rustwrath` and generates `Addmod_rustwrathScripts()`, which the
// generated ModulesLoader.cpp calls once at startup (modules/CMakeLists.txt:203-215).
// Each feature registers its own scripts; this file only names them.
#include "mod_rustwrath_item_affix.h"
#include "mod_rustwrath_item_data.h"
#include "mod_rustwrath_mana.h"
#include "mod_rustwrath_souls.h"
#include "mod_rustwrath_stats.h"

void Addmod_rustwrathScripts()
{
    AddRustWrathItemAffixScripts();
    AddRustWrathItemDataScripts();
    AddRustWrathStatsScripts();
    AddRustWrathSoulsScripts();
    AddRustWrathManaScripts();
}
