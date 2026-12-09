# S02-02 to S02-07 — the server roadmap as tickets

Owner 2026-12-09: "do all besides modules, begin from RW channel". S02-01 (the channel) goes first;
these follow. Each needs a short design note checked by the coordinator before code (the
`design:` line says what must be decided). Rules: S01-00.

## S02-02 — Item instance data

Builds on S01-05's per-item affix store. Generalise it to per-item data the server knows: affixes,
crafted grade (`grade` 0-2, so loot rules, vendors and mail see it without reading slot 7), maker
(character guid), item level bonus. Characters-DB table keyed by item guid, loaded/saved with the
item, deleted with it. Lua: `Item:GetData(key)`, `Item:SetData(key, value)`. Sent to the RustWrath
client over the channel when an item enters view (replaces `craft_grade_mail/_auction` rows and the
slot-7 grade read). Client shows grade, "Made by <name>" and item level bonus on tooltips.
design: key set fixed (columns) or free (key/value rows); recommend fixed columns + affix table.

## S02-03 — Custom stats (Poise, Souls Stamina, Craft Focus)

The 3.3.5 unit fields are fixed, so new stats live server-side in `mod-rustwrath`: a per-unit stat
table (base + modifiers from items, auras, Lua), with Lua `Unit:GetRWStat(name)`,
`Unit:AddRWStatMod(name, source, amount)`, and an item/enchant source (new enchant effect type or
item data from S02-02). Sent to the client over the channel when they change; the client shows
them on the character sheet and in the Souls HUD. Poise feeds S02-04.
design: which stats, their formulas, what replaces today's aura stand-ins
(`docs/architecture/` Souls notes, `handoffs/2026-11-25-er-guard-poise.md`).

## S02-04 — Souls combat checked on the server

Stamina, poise, invulnerability frames and hit windows are decided in Lua timers today. Move the
checks into C++ at the core tick (a `mod-rustwrath` per-player Souls state updated in
`PlayerScript::OnUpdate`/`UnitScript` hooks): stamina pool and regen, poise break, i-frame window
on roll, attack windows the server accepts. Tuning stays in Lua tables pushed to C++ at load
(`RWSouls.SetTuning{...}`), so numbers stay live. Uses S01-02's `SoulsMeleeHit` and S02-03's stats.
design: which checks move first (recommend stamina + i-frames), how the client's decided hit is
validated (range, timing, stamina), what stays in Lua.

## S02-05 — More live table reloads

Core commands (and Lua `RWReload(table)`) that reload, without restart: spell ranks
(`spell_ranks`), `spell_area`, spell stack rules (`spell_group`, `spell_group_stack_rules`),
creature templates and loot templates. AzerothCore has `.reload` commands for some (check
`cs_reload.cpp` first: reuse those, add only the missing ones). Replaces the rw_native DLL's layout
surgery for those tables, which breaks whenever a struct layout moves.
design: list of tables with existing reload vs. new; safety of reloading spell data with live auras.

## S02-06 — The Junk Bag as a real extra container

3.3.5 has exactly 4 bag slots plus the backpack in the player's fixed update fields, so a real
sixth bag slot would break stock clients and the protocol. Instead: a server-side container (items
stored with a `mod-rustwrath` table, like a bank tab), moved in/out by channel messages, shown by
the RustWrath client as a bag window. Read `rustwrath_junk_bag*.lua` and the Junk Bag notes first:
it may already be most of this in Lua; then the ticket is only what needs C++ (item ownership while
stored, so items survive restarts and cannot dupe).
design: confirm the field-layout limit; Lua-only vs. C++ storage.

## S02-07 — Server-driven panels

A generic channel record family (phase 2 kinds): the server describes a window (title, rows of
text/icons/item links/buttons, button ids) and the client draws it with one generic panel; clicks
come back as channel messages. New simple windows (vendors, quest boards, crafting menus) then
need Lua only, no client release.
design: the record schema; which existing window to port first as the proof (recommend the Junk
Bag's sell list or a new one).

Order: S02-01 -> (S02-02, S02-05 in parallel) -> S02-03 -> S02-04; S02-06 and S02-07 after S02-01.
