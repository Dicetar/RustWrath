# H01-04 — Live `gameobject_template` and `creature_template_model` upsert

Status: accepted live 2026-12-07; BridgeLab v5 source/load evidence for the object and creature-model arms is recorded in `handoffs/2026-12-03-h01-finish.md` and `integrations/native/rw_native/README.md`. Priority: P0 (series H01, see H01-01).
Blocked by: owner follow-up only if replacement semantics change. Runs in parallel with H01-03, H01-05 and H01-06. It owns
`gameobject_template.cpp` and `creature_model.cpp` in the DLL.

## Goal

- `rw_native.gameobject_template.upsert(entry)`: a new object type can be spawned
  (`PerformIngameSpawn`) with its own type, model, size, name and `DataN` fields.
- `rw_native.creature_template_model.upsert(entry)`: a creature template gets its default models
  without a start. `creature_template` itself already reloads (`.reload creature_template`).

## Notes

- Stores: `ObjectMgr::_gameObjectTemplateStore` and `_creatureModelStore`. Follow
  `LoadGameObjectTemplate` and `LoadCreatureTemplateModels` for each row, including the addon
  data and the per-type checks those loaders apply.
- Replace rule for an object type that's already spawned comes from H01-02. Changing the type of
  a spawned object is refused.

## Acceptance

On BridgeLab with the owner present: spawn a new object type and a creature using a newly added
model; both look and behave right, with no restart.
