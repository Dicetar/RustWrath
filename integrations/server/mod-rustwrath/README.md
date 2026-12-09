# mod-rustwrath

Our AzerothCore module: the C++ side of RustWrath features that Lua cannot reach. Linked into
the dev tree's `modules/mod-rustwrath`; the module build collects every `*.cpp`/`*.h` under
`src/` and calls `Addmod_rustwrathScripts()` (the name comes from the folder, see
`modules/CMakeLists.txt` in the core). `src/mod_rustwrath_loader.cpp` is the only file that
function needs to know: it calls each feature's own `Add...Scripts()`.

| Feature | Ticket | Where |
|---|---|---|
| Item affix rows for the RustWrath client | S01-05 | `src/mod_rustwrath_item_affix.*` |
| Item instance rows (grade, maker, item level bonus) | S02-02 | `src/mod_rustwrath_item_data.*` |
| The shared `RWROW` sender (channel, else whisper) | S02-02 | `src/mod_rustwrath_rows.*` |
| Custom stat rows and the equipped-item stat source | S02-03 | `src/mod_rustwrath_stats.*` |
| Mana for every class (pool, active power type, regen; tuning in `conf/mod_rustwrath.conf.dist`) | mana design 2026-12-09 | `src/mod_rustwrath_mana.*` |

SQL lives in `data/sql/db-characters/{base,updates}/` in the AzerothCore module convention. The
module's tables must be created **before** the worldserver that uses them starts:

```
mysql -u <user> -p <characters-db> < data/sql/db-characters/base/rustwrath_item_affix.sql
mysql -u <user> -p <characters-db> < data/sql/db-characters/base/rustwrath_item_data.sql
```

(or apply `updates/2026_12_09_00_rustwrath_item_affix.sql` and
`updates/2026_12_09_01_rustwrath_item_data.sql` to an existing characters DB).
