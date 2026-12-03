# Feasibility review: sections L-Q, hidden uniques, modifiers

Scope: `alchemy-effect-catalog.md` sections **L, M, N, O, P, Q** (170 effects), **section 4** (41 hidden-unique candidates, A-K entries looked up in the same file) and **section 5** (86 modifiers and catalysts). Every verdict is checked against the real sources listed below. The catalog itself was not edited.

Verdicts: **GO** = buildable now (live: ALE Lua, spell_dbc shapes, DB, no C++); **GO+C** = GO plus a small RustWrath client feature; **SIMPLIFY** = not buildable as written, a close version is GO/GO+C; **HARD** = needs something big; **NO** = impossible here or on the owner's NO list.

## What was checked, and the building blocks every row below uses

Sources read: `mod-ale/src/LuaEngine/Hooks.h`, `mod-ale/src/ALE_SC.cpp` (which hooks are wired), `LuaEngine/hooks/*.cpp`, `LuaEngine/LuaFunctions.cpp` (registered Lua methods), `LuaEngine/methods/*.h`, AzerothCore `SpellAuraDefines.h` + `SpellAuraEffects.cpp` handler table, `Unit.cpp`, `Spell.cpp`, `Player.cpp`, `PlayerStorage.cpp`, `WorldSession.cpp`, `run/configs/worldserver.conf`, and the alchemy engine `integrations/ale/rustwrath_alchemy.lua`, `rustwrath_alchemy_effects.lua`, `rustwrath_alchemy_data.lua`.

Short codes used in the tables:

| Code | What it is | Grounding |
|---|---|---|
| **DMG** | Damage interceptor for any victim: `PLAYER_EVENT_ON_DAMAGE` (66, attacker is a player) + `ALL_CREATURE_EVENT_ON_DAMAGE` (7, attacker is a creature). Both may return a new amount. | Called from `Unit::DealDamage` via `sScriptMgr->OnDamage` (Unit.cpp:1198) before health changes; `ALE_UnitScript` enables all unit hooks. Already used live by Mirror. Misses environmental/GO damage (no attacker). `PLAYER_EVENT_ON_DEAL_DAMAGE` (72) adds the damage type. `ALL_CREATURE_EVENT_ON_DEAL_DAMAGE` (13) never fires (ALE_SC.cpp DealDamage calls only the per-entry hook). |
| **LETHAL** | Death guard: DMG clamps damage to `health - 1`. | DMG runs before health is subtracted. |
| **HEAL** | `PLAYER_EVENT_ON_HEAL` (65) / `ALL_CREATURE_EVENT_ON_HEAL` (6), return new amount; `..._MODIFY_HEAL_RECEIVED` (71/12) also gives the spell. | Unit.cpp:8270, 8553. |
| **TICK** | `..._MODIFY_PERIODIC_DAMAGE_AURAS_TICK` (68/9): every DoT tick, and also every periodic heal tick. | SpellAuraEffects.cpp:6334, 6447, 6648. Skipped when the aura's caster is gone. |
| **SPDMG** | `..._MODIFY_SPELL_DAMAGE_TAKEN` (70/11): spell damage with its `SpellInfo` (id, school), so "which spell hit me" is known, also for creature casters. | Unit.cpp:1699. |
| **LEDGER** | Aura ledger: `PLAYER_EVENT_ON_AURA_APPLY/REMOVE` (64/67) + `ALL_CREATURE_EVENT_ON_AURA_APPLY/REMOVE` (5/8) record every aura per unit. Aura methods: `GetAuraId, GetCaster, Get/SetDuration, SetMaxDuration, SetStackAmount, Remove`; `GetSpellInfo(id)`: `IsPositive, IsPassive, HasAura(type), GetSchoolMask, GetAllEffectsMechanicMask`. | ALE has **no `Unit:GetAuras`**, so the ledger is the only way to list a unit's auras. It starts empty at every ALE reload and cannot read an aura's amount. |
| **CAST** | Player cast gate: `PLAYER_EVENT_ON_SPELL_CAST` (5) gives the `Spell` (`GetEntry, GetTarget, GetPowerCost, Cancel`). `Spell:Cancel()` there really stops the cast: `Spell::_cast` re-checks `SPELL_STATE_FINISHED` right after target selection (Spell.cpp:3846). Fires when the cast bar completes. | Spell.cpp:3776. |
| **CWATCH** | Creature cast watcher: poll `Unit:GetCurrentSpell` + `Spell:Cancel` / `GetTarget`. Catches cast-time spells only; creature instants slip through. | No all-creature cast hook exists (`SPELL_EVENT_*` are per spell id). |
| **USE** | Item-use gate: `PLAYER_EVENT_ON_CAN_USE_ITEM` (31) gives the item entry and can return an `InventoryResult` to block. | `Player::CanUseItem` from the use handler (SpellHandler.cpp:146, PlayerStorage.cpp:2429). Also fires on equip checks. |
| **ECON** | `ON_MONEY_CHANGE` (14, returns new amount), `ON_GIVE_XP` (12, returns new XP), `ON_LOOT_ITEM` (32), `ON_LOOT_MONEY` (37, read only), `ON_REPUTATION_CHANGE` (15), `ON_CREATE_ITEM` (52), `ON_BEFORE_UPDATE_SKILL` (61, returns new value); `Creature:GetLoot()` -> `Loot:Clear/SetMoney/AddItem/RemoveItem/GetItems`; `Player:ModifyMoney/GetCoinage/GiveXP`, `Object:SetUInt32Value` (PLAYER_XP); `DurabilityLoss*`, `DurabilityRepairAll`. | All listed in ALE_SC's player hook list. Loot is filled before the kill hook (Unit.cpp:14257 FillLoot, 14485 `OnPlayerCreatureKill`). Creature-kills-creature has no hook. |
| **PKT** | Packet filter: `RegisterPacketEvent(opcode, 7 send / 5 receive)`; return `false` blocks the packet. The handler gets a readable copy (`ReadPackedGUID` etc.) but cannot rewrite it. | `WorldSession::SendPacket` calls `CanPacketSend` (WorldSession.cpp:337). |
| **CHAT** | `ON_CHAT`/`WHISPER`/`GROUP_CHAT`... can block or rewrite a message; `ON_TEXT_EMOTE` (24) gives emote + target GUID (`ON_EMOTE` 23 never fires). | ALE_SC `OnPlayerCanUseChat`, `OnPlayerTextEmote`. |
| **POLL** | A `RegisterEvent` timer loop reading `GetX/Y/Z/O`, `IsMoving`, `IsFalling`, `IsInWater`, `GetHealthPct`, `IsInFront/IsInBack`, `IsWithinLoS`. | WorldObject/Unit methods. |
| **TRIG** | An area centre: invisible trigger 12999 with the user's faction + `Get(Un)FriendlyUnitsInRange`, exactly like `E.flask/E.smoke/E.trap`. | rustwrath_alchemy_effects.lua `centre`/`pulse`. |
| **SHAPE n** | A new row appended to `SHAPES` (a spell_dbc clone with aura type `n`) cast with `CastCustomSpell` at an exact amount and removed by timer, like the live shapes. | Every aura number cited was checked in the `SpellAuraEffects.cpp` handler table: it has a real handler, or `HandleNoImmediateEffect` with a consumer in Unit/Player/Spell code. |
| **MOVE** | `NearTeleport`, `MoveTo(id,x,y,z,genPath)` (genPath=false walks a straight line through walls), `MoveFollow`, `MoveChase`, `MoveJump`, `MoveHome`, `MoveFleeing`. | UnitMethods. `Unit:SetVisible`, `SummonGuardian`, `DisableMelee`, `SetCanFly` are **commented out** in UnitMethods.h; do not use them. |
| **PHASE** | `WorldObject:SetPhaseMask` on players and spawned creatures; aura 261 also exists. | Server visibility, so the client needs nothing. |
| **INVIS** | Per-viewer visibility: aura 18 (`MOD_INVISIBILITY`, misc = type) on the hidden unit, aura 19 (`..._DETECT`) on whoever may see it; 16/17 stealth; 91 (`MOD_DETECT_RANGE` on a creature, used live by Gloom); 152 (`MOD_DETECTED_RANGE` on the target, Creature.cpp). | Handler table. |
| **PROBE** | Indoor/outdoor probe: a marker spell with `SPELL_ATTR0_ONLY_OUTDOORS` fails or is removed indoors. **Players only.** | Spell.cpp:5681 (cast check), Player.cpp:5830 (removed on change); `vmap.enableIndoorCheck = 1` in worldserver.conf. No `IsOutdoors` for creatures in ALE. |
| **PICKUP** | Something on the ground to take: a summoned GameObject with `GameObject:AddLoot` (needs a chest-type GO entry with loot id 0) or a small creature picked up by proximity (POLL). | GameObjectMethods `AddLoot`, `SummonGameObject`. |
| **GOSSIP** | A choice menu without client work: `RegisterPlayerGossipEvent` + `GossipMenuAddItem/GossipSendMenu`. | PlayerMethods. |
| **PERSIST** | Anything that takes an item or a spell away, or must outlive a logout or an ALE reload, is written to CharDB and undone on login. Lua timers die with a reload. | Owner rule: hotpatch-only means reloads are routine. |
| **ADDON** | `Player:SendAddonMessage` to the RustWrath client (as RWROW/RWALCH do). | Used for every GO+C client feature. |

---

## L. Economy, loot and crafting

| ID | Name | Verdict | How or why not | Simplified version (SIMPLIFY only) |
|---|---|---|---|---|
| L1 | Sampo Churn | GO | POLL every few s: PICKUP pouch GO at the feet with `AddLoot(random consumable entry)`; fallback `Player:AddItem`. | |
| L2 | Midas Corpse | GO | `PLAYER_EVENT_ON_KILL_CREATURE` (7) / `ON_PET_KILL` (58): loot is already filled, so `GetLoot():Clear()` + `SetMoney(x)`. Kills by other creatures are not hooked. | |
| L3 | ★ Copying Gut | GO | In `E.flask`'s `pulse`: if the hit unit carries the flag, summon a PICKUP holding one of the same brew item. Needs the brew's item entry passed into the brew table (small engine change). | |
| L4 | Firefly Cigar | GO | SHAPE 256 `NO_REAGENT_USE` with an all-ones class mask (Player::CanNoReagentCast matches family flags only); SHAPE 274 `ABILITY_CONSUME_NO_AMMO` (hunter family 9); consumables: USE + `AddItem(entry,1)` after the cast. | |
| L5 | Receipt Rerun | GO | USE records consumable entries (item class 0); a live "Receipt" item (rw_native item upsert) whose use re-adds one, once each. | |
| L6 | Potion Echo | GO | Brews: `E.apply` again with `scale = 0.5` (Echo already does this at +5 s). Stock potions: re-cast the item spell triggered and halve it inside HEAL for that window. | |
| L7 | Mirror Fee | GO | USE: next consumable `AddItem` again; LEDGER picks a random positive aura and removes it. | |
| L8 | Swallowed Trinket | GO | `GetEquippedItemBySlot(12/13)`, `Item:GetSpellId(0)`, cast it triggered and stretch the aura with `SetDuration`; remove the item; PERSIST. | |
| L9 | Counterfeit | GO | `ON_LOOT_ITEM`/`ON_LOOT_MONEY` record items/coin; after 60 s `RemoveItem(item)` / `ModifyMoney(-x)`. Block selling and trading the fakes in time: PKT receive on `CMSG_SELL_ITEM`, `ON_CAN_INIT_TRADE`, `ON_CAN_SEND_MAIL`. The ward "see fakes" can only be an immunity. | |
| L10 | ★ Debt Hex | GO | `ON_MONEY_CHANGE` / `ON_GIVE_XP` return the reduced amount and pay the brewer (`ModifyMoney`, `GiveXP`); HEAL cuts heals on the target and `DealHeal`s the brewer. Coin/XP only on players. | |
| L11 | Gold Blood | GO | DMG on a player victim: reduce damage, `ModifyMoney(-x)`. | |
| L12 | Gilded Bruise | GO | DMG both ways: attacker player `ModifyMoney(+)`, victim player `ModifyMoney(-)`. Needs a per-minute cap (dummies). | |
| L13 | Spent Power | GO | `ON_MONEY_CHANGE` negative amounts sum into a SHAPE 29 stats amount. | |
| L14 | Dimmed Torch | GO | SHAPE 187/188/179 (attacker crit chance); loot boost on kill via `GetLoot():SetMoney/AddItem`. | |
| L15 | Informant's Whisper | GO | `ModifyMoney(-fee)`; `GetCreaturesInRange` filtered by `GetRank()` (rare / rare elite) and chest GOs; tell direction in chat and `Player:GossipSendPOI` for a map pin. | |
| L16 | Taste of History | SIMPLIFY | Items carry no history ("last owner") and a meat item is not tied to the creature it came from. | Eating or using an item whispers where it drops: USE + `WorldDBQuery` on `creature_loot_template` + `creature` spawns. |
| L17 | Talking Dead | GO | `ON_TEXT_EMOTE` (/talk at a target) whose GUID is a dead creature within range: `SendUnitSay` a scrap from it and a small SHAPE buff, once per corpse. | |
| L18 | Conserved Essence | GO | Death via kill hooks/POLL: spawn an orb PICKUP creature (existing wisp display); the taker gets SHAPE 29 scaled to the victim level; orbs `MoveTo` each other. | |
| L19 | Mana Crystallisation | GO | SHAPE 35 (max mana, negative, re-cast growing); CAST `GetPowerCost` spawns a shard PICKUP restoring that mana. | |
| L20 | Matter-Eater | GO | Junk: PKT receive `CMSG_DESTROYITEM` (bag/slot -> `GetItemByPos`, quality 0) heals; ground objects: /eat `ON_TEXT_EMOTE` near a GO -> `Despawn` + heal. | |
| L21 | Hand-Cooked Flavor | GO | USE on food: vendor food = entry in `npc_vendor` (`WorldDBQuery`) -> remove the food's auras via LEDGER; crafted food -> extra SHAPE 29 buff. | |
| L22 | Soured Tongue | GO | USE flags food/drink; LEDGER removes the "well fed"/regen auras it brings and applies a negative SHAPE 29 or a nature DoT. | |
| L23 | Fey Mood | GO | `ON_LOOT_ITEM` matches the chosen herb/ore entry; crafting bonus via `ON_CREATE_ITEM` (extra `AddItem`) and `ON_BEFORE_UPDATE_SKILL`; timeout -> frenzy shapes (79/87). | |
| L24 | Madness Place | SIMPLIFY | Instant crafting is not reachable: haste skips trade spells and spell mods need class family masks; hooking every trade spell id is impractical. | Crafts and item uses give double (`ON_CREATE_ITEM` extra copy, USE refund), spell cast speed up (SHAPE 65), immune to fear (77), and the unit babbles (`SendUnitSay`). |
| L25 | Full Pain | GO+C | SHAPE 87 (+damage taken); `ON_CREATE_ITEM`, gathering `ON_LOOT_ITEM` extra, `ON_BEFORE_UPDATE_SKILL` bigger steps. Client: a camera flinch per hit taken (camera_shake.rs) on an ADDON flag. | |
| L26 | Verdant Surge | GO | `GAMEOBJECT_EVENT_ON_LOOT_STATE_CHANGE` (9) registered for the herb node entries -> `SetRespawnTime`/`Respawn`, or `SummonGameObject` a temporary copy where pooled nodes refuse. | |
| L27 | Swarming Hour | GO | `Creature:Respawn` dead nearby creatures early, or `SpawnCreature` temporary extras of the marked entry. | |
| L28 | Long Reach | GO | On own kills within range: move `GetLoot()` items and coin into the bags (`AddItem`, `ModifyMoney`, `Loot:RemoveItem/SetMoney(0)`); own orbs/pickups `MoveTo` the unit. | |
| L29 | Spoiling Hands | GO | POLL: beasts (`GetCreatureType()==1`) in range `MoveTo`/`AttackStart` the target; meat in bags swapped for a junk item (`RemoveItem`/`AddItem`). | |
| L30 | Lemon Grenade | SIMPLIFY | Nothing is "dropped" on the ground in WoW, so there is no fruit to blow up. | Creatures that die within 10 yd of the unit burst: kill hooks/POLL -> `DealDamage` fire to the unit's enemies around the corpse, never the unit. |
| L31 | Stolen Treasure | GO | Take a bag item (`RemoveItem`) or spell (`RemoveSpell`); a fleeing spirit creature (`MoveFleeing`/`MoveTo`) carries it; killing it or timeout returns it (`AddItem`/`LearnSpell`). PERSIST. | |
| L32 | Story-Thief | GO | DMG (attacker = unit) picks a positive LEDGER aura on the victim: `RemoveAura` + `AddAura` on the unit; CAST on an ally passes it on; timer returns it. Amounts reset to the base spell (ledger cannot read amounts). | |
| L33 | Cut From the Page | SIMPLIFY | Armor pieces cannot be disabled by an aura, and removing and re-adding an item instance loses enchants and gems. | Only the weapon, off-hand or ranged slot is "cut": disarm auras 67/254/278 for the duration. |
| L34 | Mending Cupboard | GO | SHAPE 289 `PREVENT_DURABILITY_LOSS` (Player.cpp:4740) + `DurabilityRepairAll` at the end. | |
| L35 | Unmaking Grip | GO | DMG: victim player -> `DurabilityPointLossForEquipSlot` on a random slot; attacker -> weapon slot. Ward = SHAPE 289. | |
| L36 | Rupture Grass | GO | SHAPE 101 (armor % down), SHAPE 67 disarm by chance, 152 (quieter); doors in range `UseDoorOrButton` (door entries from `gameobject_template` type 0). | |
| L37 | Unshoeing | GO | TRIG POLL: `Dismount` mounted players; LEDGER removes any new aura with `HasAura(78)`; doors open as L36. Ward = skip flag. | |
| L38 | Cursed Strength | GO | SHAPE 29 (strength); USE: chance to refuse and `RemoveItem(1)` ("it shatters"); gathering `ON_LOOT_ITEM` -> `RemoveItem` the yield. | |

## M. Stealth, light and darkness

| ID | Name | Verdict | How or why not | Simplified version (SIMPLIFY only) |
|---|---|---|---|---|
| M1 | Fuligin | GO+C | Server: ADDON flag on the bearer's GUID to nearby players, SHAPE 120 `UNTRACKABLE`. Client: hide its nameplate and target frame beyond 15 yd and skip it in tab-target (nameplates.rs + targeting). Does nothing against creatures. | |
| M2 | Void Obscurity | SIMPLIFY | Hiding a unit from every UI (frames, minimap, party, chat) is several client systems, not a small feature. | GO+C: the client hides the flagged GUID's nameplate, target frame and minimap dot only. |
| M3 | Eaten Name | GO+C | Server: creatures in range `ClearThreat(bearer)`; POLL players whose `GetSelection()` is the bearer -> SHAPE 7 fear 1 s. Client: one name override to "???" for the flagged GUID (names.rs: nameplate, party frame, chat sender). | |
| M4 | Crosshatched | GO | INVIS: aura 18 type K on the unit, aura 19 type K given by POLL to every other enemy (players and creatures). Ward Breach = 19 for all types. | |
| M5 | Warren Step | GO | PHASE: unit to its own phase bit (keeps bit 1 or not); `SpawnCreature` hostile denizens with `SetPhaseMask` of that bit. | |
| M6 | Mirror Keep | GO | PHASE a private bit; members chosen from party or selection; dragged enemies get SHAPE 67/254/278 (disarm). | |
| M7 | Ghostwalk | SIMPLIFY | Walking through barriers is collision, which the server cannot change. | Spectral: SHAPE 184/186 (attackers miss more) or 40 (immune), PKT receive blocks `CMSG_LOOT` and `CMSG_GAMEOBJ_USE`, SHAPE 25 (no attacks). |
| M8 | Shade-Phase | GO | SHAPE 40 `DAMAGE_IMMUNITY` misc 1 (physical in) + SHAPE 79 misc 1 at -100% (physical out); after N s LEDGER strips its buffs. | |
| M9 | Pillar Drift | GO | PHASE cycles the unit among 2-3 bits (each with bit 1 for the world) holding spawned creature sets. | |
| M10 | Mystery Book | GO | Players: `NearTeleport`/`Teleport` to an unused spot + private PHASE; a clue GO/creature with a gossip or use event on a reserved entry teleports back; PERSIST the return point. Creatures: banished (12 + 40) for the duration. | |
| M11 | Sold Shadow | GO+C | LEDGER removes stealth auras (`HasAura(16)`); SHAPE 79 misc 32 -100% (no shadow damage dealt); SHAPE 87 misc 32 (+shadow taken). Client: no blob shadow for the flagged GUID (blob_shadow.rs). | |
| M12 | Shadow Toll | SIMPLIFY | "Standing in shade" (under trees, in a building's shadow) is not known to the server. | Heavy shadow damage each second while indoors (PROBE, players only) or at night (game time); safe outdoors by day. |
| M13 | Shadowless | SIMPLIFY | Sunlight on the body and "sees perfectly in darkness" are lighting and client view, not server state. | Outdoors by day (PROBE + clock) and within 5 yd of fire GOs burns (DoT shape); +holy damage taken (SHAPE 87 misc 2); safe indoors and at night. |
| M14 | Belladonna Eyes | GO+C | Server: SHAPE 154 stealth level up at night/indoors; SPDMG fire/holy/nature hits -> 1 s blind (SHAPE 54 hit -75%). Client: night-vision exposure boost for the bearer on an ADDON flag. | |
| M15 | Hoarlight | GO | SHAPE 17 (high stealth detect) on the unit; LEDGER removes stealth (`HasAura(16)`) from units within range; SHAPE 185 (ranged attackers hit more); LEDGER blocks its own stealth. | |
| M16 | Druid Mist | GO | TRIG POLL: units moving slowly (position delta below walk speed) get aura 18 type K, runners and leavers lose it. | |
| M17 | Fern-Seed Veil | SIMPLIFY | The server has no ground-texture data, so grass vs stone underfoot is unknown. | Invisible (18) while outdoors (PROBE) outside cities and not `IsInWater`; seen indoors, in towns or in water. |
| M18 | Pebble Under the Tongue | GO | SHAPE 18 invisibility + SHAPE 27 silence; CHAT blocks its messages. | |
| M19 | Backward Feet | GO | POLL creatures whose victim is the unit; when `not IsWithinLoS(unit)`: `ClearThreat`, `MoveTo` a point in the opposite direction. | |
| M20 | Blink Vanish | GO | POLL toggles SHAPE 18 for 0.5 s every few seconds. | |
| M21 | Rank-Gated Stealth | GO | INVIS: aura 18 type K on the unit; POLL gives aura 19 type K to units in range whose `GetLevel()` is at least the unit's. | |
| M22 | Unwritten Name | GO | POLL demons/undead (`GetCreatureType` 3/6) near the unit: aura 91 shrinks their sight to the 5 yd minimum (the live Gloom mechanism). | |
| M23 | Held Breath | GO | POLL: still and no CAST/DMG -> undead near get aura 91 and `ClearThreat`; any action resets; after N s a choking DoT. | |
| M24 | Kraken Lungs | GO | `E.smoke`'s pulse skips flagged units; CAST resets a growing SHAPE 79 stack. | |
| M25 | Instant Disguise | GO | SHAPE 56 `TRANSFORM` to an existing prop creature's display; SHAPE 152 while still (POLL), new prop on each move. Ward "see through" needs a per-viewer display override: GO+C at best. | |
| M26 | Shadowcrawl | GO | SHAPE 16 stealth + 31 speed + 60 pacify-silence. | |
| M27 | Ashen Kill | GO | Kill hook -> `RemoveCorpse`/`DespawnOrUnsummon` (loot first, or move it to bags as L28). | |
| M28 | Clamour | GO | CAST and DMG by the unit -> creatures within the ring `MoveTo` the spot or `AttackStart`. | |
| M29 | Silent Casting | GO | PKT send: block `SMSG_SPELL_START`, `SMSG_SPELL_GO`, `SMSG_SPELLNONMELEEDAMAGELOG` whose caster (`ReadPackedGUID`) is the unit, for every viewer except itself and ward holders. | |
| M30 | Wordless Flight | GO | CHAT blocks its messages; PKT send blocks its combat-log packets to others; our own noise effects (M28) skip it. | |
| M31 | Black Dog Blood | GO | LEDGER removes auras with `HasAura` 56/36/18/16 and `DeMorph()`; while active the apply hook removes any new one. | |

## N. Defence, links and wards

| ID | Name | Verdict | How or why not | Simplified version (SIMPLIFY only) |
|---|---|---|---|---|
| N1 | ★ Sorrowful Toll | GO | TRIG: average `GetHealthPct()` of all units in range, `SetHealth(max * avg)` on each. | |
| N2 | ★ Domino Link | GO | DMG on one -> `DealDamage` the others (re-entry guard); LEDGER control auras (mechanic mask) -> `AddAura` on the others; POLL `IsDead` -> `Kill` the rest. | |
| N3 | Wrath Resonance | GO | DMG: set the victim's share, `DealDamage` the rest evenly to the group (guard). | |
| N4 | Living Simile | GO | LEDGER positive auras on either -> `AddAura` on the other; SHAPE 81 `SPLIT_DAMAGE_PCT` cast by the unit on the ally (damage split to the caster). | |
| N5 | Love-Parting Pair | GO | HEAL on one copies a share to the other (`DealHeal`); POLL death -> `Kill` the other. | |
| N6 | Tragic Play | GO | Act 1 SHAPE 300 `SHARE_DAMAGE_PCT` (copies damage to the caster, Unit.cpp:1257) both ways; act 2 LEDGER copies debuffs; act 3 one death `Kill`s the other. | |
| N7 | The Bill | GO | SHAPE 81 at 100% cast by the bearer (pet `GetPet`, ally or summon) + `DealDamage` the extra 50% to the bearer. | |
| N8 | Citizen Proxy | GO | DMG: zero it, `DealDamage` a nearby critter (`GetCreatureType()==8`) or `IsCivilian()` creature. | |
| N9 | Proxy Vessel | GO | Companion creature `MoveFollow`; LEDGER harmful auras on the unit -> `Remove`, companion `SetScale` up; at the cap `Kill` it or `SetFaction` + `AttackStart(unit)`. | |
| N10 | Rose Transfer | GO | DMG on the unit: zero a share, `DealDamage` the marked target, `DealHeal` the unit. | |
| N11 | ★ Baku's Appetite | GO | LEDGER on allies: auras whose `GetAllEffectsMechanicMask` is stun/fear/root/sleep/charm/polymorph -> `aura:Remove()`, `DealHeal` the unit. | |
| N12 | Origin Word | GO | DMG keeps a set of attackers seen; later blows from them `DealHeal` a share. | |
| N13 | Sage Adaptation | GO | SPDMG per spell id counts hits and lowers damage by stacks; LEDGER shortens repeat auras of the same id (`SetDuration`). | |
| N14 | Abracadabra Triangle | SIMPLIFY | Aura amounts cannot be read or changed (no AuraEffect access in ALE), so a generic "one step weaker" is impossible. | DoT ticks shrink by a step every 2 s (TICK by aura age), stacked debuffs lose a stack (`SetStackAmount`), other debuffs lose extra duration. The ward reverses it. |
| N15 | Story Damage | GO | DMG halves and books the told half; `ON_LEAVE_COMBAT` (34) / POLL `IsInCombat` -> `DealHeal`. | |
| N16 | Ambrosial Stain | GO | SHAPE 40 misc 127; POLL `IsInWater` and DMG (attacker = unit) remove it. | |
| N17 | Threshold Barrier | GO | DMG: small hits pass, the first hit above X% of max health is zeroed once. | |
| N18 | Malleable Hide | GO | DMG on the unit -> re-cast SHAPE 69 absorb at a growing amount; reset after N s unhit. | |
| N19 | Pain Sun | GO | DMG stores a share; on release, or when the absorb shape is removed with an enemy-spell remove mode (LEDGER), `DealDamage` fire around. | |
| N20 | Simple Circle | GO | TRIG POLL 3 yd: first hostile entrant `DealDamage` + SHAPE 12 stun; cooldown. | |
| N21 | Free Wind | GO | LEDGER: root (26) or snare (33) aura -> `Remove` + SHAPE 31 speed; pulls blocked by SHAPE 37 (effect immunity to the pull effects). | |
| N22 | Loophole | GO | LEDGER: stun -> remove + slow shape, fear -> remove + confuse shape, and so on. | |
| N23 | Vector Battery | SIMPLIFY | Physical projectiles and knockbacks cannot be reflected, only ignored. | SHAPE 28 `REFLECT_SPELLS` with proc charges reflects magic; SHAPE 37 ignores knockbacks; SHAPE 185 makes arrows miss; when the reflect aura is used up (LEDGER remove) -> SHAPE 12 + 27. |
| N24 | Lodestone Lash | SIMPLIFY | Only magic spells can be redirected (`GetMagicHitRedirectTarget` skips abilities, Unit.cpp:8324); arrows and thrown weapons cannot curve. | Area-aura SHAPE 96 `SPELL_MAGNET` owned by the target sits on everyone near it, so hostile magic aimed at them flies to the target; SHAPE 184/185/186 makes all attacks on it hit. |
| N25 | Lightning Rod | GO | POLL: nature nuke shape on the unit every few s, SHAPE 87 misc 8, `DealDamage` allies in 5 yd. | |
| N26 | Conductor | GO | POLL: nature nuke on the nearest enemy; allies whose chest item `GetSubClass()` is mail/plate are hit too. | |
| N27 | Black Blood | GO | LEDGER leech auras (`HasAura` 53/64/62) from a caster, and DMG melee from beasts -> nature DoT shape on the attacker. | |
| N28 | Scrying Mine | GO | LEDGER marks/sight auras on the unit from others (`HasAura` 68 stalked, 1 bind sight); PKT receive `CMSG_INSPECT` naming it -> `DealDamage` the caster or inspector. | |
| N29 | Veiled | SIMPLIFY | No aura blocks single-target spells only, and creature instants cannot be caught. | Player single-target spells aimed at it fizzle (CAST + `Cancel` when `GetTarget()` is the unit); creature cast-time spells too (CWATCH); creature instants still land. |
| N30 | Magic Drought | GO | SHAPE 39 `SCHOOL_IMMUNITY` misc 126 (all magic, friend and foe: `IsImmunedToSchool` ignores positivity) + SHAPE 27 silence. | |
| N31 | Fourth Wall | GO | SHAPE 147 `MECHANIC_IMMUNITY_MASK` for charm/fear/confuse/sleep/disorient/polymorph; CHAT blocks its group chat and PKT send drops party `SMSG_MESSAGECHAT` to it. | |
| N32 | Negating Hand | GO | Melee DMG -> cast a dispel shape (`SPELL_EFFECT_DISPEL`, magic) on the target; SHAPE 267 (no magic auras applied to it) + SHAPE 118 heals down; SHAPE 54 hit down for the bad luck. | |
| N33 | Crystal Thorn | GO | LEDGER harmful, non-passive auras -> `Remove` each + a physical DoT shape per removal. | |
| N34 | Devil Salts | GO | `CastSpell(unit, 59752, true)` (Every Man for Himself) or a `DISPEL_MECHANIC` shape for stun/fear/sleep; remove feign death; then SHAPE 5 confuse 3 s. | |
| N35 | Statue Polish | GO | Dispel shapes for disease and poison + remove our rot/venom shapes; first attacker (DMG) gets a blind (SHAPE 54). | |
| N36 | Level Upper | GO | `GetStat(0..4)` summed over the network -> SHAPE 29 share each; at the end SHAPE 12 "asleep". | |
| N37 | Mana Channel | GO | POLL party in range: average `GetPowerPct(0)`, `SetPower`. | |
| N38 | Breath Tithe | GO | Stacks as one aura (`SetStackAmount`); passing via a learned dummy shape (CAST) or emote at an ally; zero stacks -> weakness shapes. "Goes grey" is flavour only. | |
| N39 | Antithesis | GO | Record start health of both; at the end swap the lost amounts with `SetHealth`. | |
| N40 | Property Swap | GO | Health % via `SetHealth`; speed via speed/slow shapes from `GetSpeed`; a resistance via `GetUInt32Value(UNIT_FIELD_RESISTANCES+i)` + SHAPE 22. | |
| N41 | Vein Swap | GO | `SetHealth` / `SetPower` from each other's percentages. | |

## O. Chaos and wild

| ID | Name | Verdict | How or why not | Simplified version (SIMPLIFY only) |
|---|---|---|---|---|
| O1 | Delirium's Weather | GO | POLL: `E.apply` a random quality every few s (cast() replaces shapes); frog/fish critters `SpawnCreature` around it, timed despawn. | |
| O2 | ★ Living Sound-Word | GO | The word is the aura's name (RWROW spell_dbc row). BOING: melee hook (as Mirror) knocks the attacker; SIZZLE: SHAPE 15 fire thorns; HUSH: SHAPE 152. | |
| O3 | Many Selves | GO | POLL every 10 s swaps a set of shapes plus optional SHAPE 56 to an existing display (crow). | |
| O4 | Arguing Serpents | GO | POLL every 3 s casts a shape then its opposite amount. | |
| O5 | Upside-Down Logic | SIMPLIFY | Foreign buff/debuff amounts cannot be inverted (no AuraEffect access). | HEAL turns heals into `DealDamage`, TICK turns DoT ticks into heals, and every 2 s each LEDGER buff burns it and each debuff mends it. |
| O6 | Inverted Intent | GO | DMG with the unit as attacker -> zero + `DealHeal` the victim; HEAL with the unit as healer -> zero + `DealDamage`. Short form: only the next one. | |
| O7 | Crossed Wires | GO | Players: CAST -> `Cancel` + `CastSpell` a random spell from `Player:GetSpells()`. Creatures: CWATCH cancels and casts a random spell from `creature_template_spell` (cast-time spells only). | |
| O8 | Uncertain Blood | GO | POLL every minute re-casts SHAPE 29 per stat with a random +/- amount. | |
| O9 | River Gamble | GO | 5 s window: SPDMG nature from any caster, or our spark/thunder, decides; then big buff shapes or a sickness DoT. | |
| O10 | Prototype | GO | At the end roll: the promised `E.apply` or a random quality from the same family. | |
| O11 | One Small Gift | GO | Pick one tiny scripted perk from a Lua list (sense gold = L15 lite, warm blade = small fire proc, and so on). | |
| O12 | Spots as Tools | GO | Live items (rw_native item upsert) with `ITEM_EVENT_ON_USE`: a trap (`E.trap`), a short blink (`NearTeleport`), a small absorb shape. | |
| O13 | Biting Fever | GO+C | CHAT rewrites every message to the one word; melee DMG spreads it (like Contagion). Client: tint the flagged GUID's model (a per-entity colour multiply). | |
| O14 | Petty Mishaps | GO | POLL random: 0.25 s SHAPE 12, short SHAPE 67 disarm, a slick puddle TRIG with a slow, melee DMG zeroed, CAST/CWATCH fizzles. A player's client target cannot be cleared server-side; creatures `AttackStop`. | |
| O15 | Wrongway Aim | GO | Players: CAST `Cancel` + re-cast triggered at a random other unit; creatures: SHAPE 54/55 hit chance down. | |
| O16 | Magical Contamination | GO | LEDGER counts magic-school auras landing; past the threshold `E.apply` a random harmful quality. | |

## P. Magic, abilities and brews

| ID | Name | Verdict | How or why not | Simplified version (SIMPLIFY only) |
|---|---|---|---|---|
| P1 | Spent Spells | GO | CAST: first use of an id is boosted (SPDMG for that id) or refunded (`ModifyPower(+GetPowerCost)`); later casts of it `Cancel`. Players only. | |
| P2 | Belgaer's Unremembering | SIMPLIFY | ALE cannot start a spell cooldown (no AddSpellCooldown; aura 196 only lengthens cooldowns started while it is up). | The target "forgets" its last three spells (CAST history): `RemoveSpell`, relearned by timer and on login (PERSIST); creatures get SHAPE 27 silence. |
| P3 | Sator Palindrome | GO | CAST records five spell ids and targets; replays them triggered in reverse, scaled down in DMG/HEAL during the replay window. | |
| P4 | Maestro Echo | GO | DMG (attacker = unit) -> `RegisterEvent` a repeat `DealDamage` of a share. | |
| P5 | Copycat Eye | GO | SPDMG / LEDGER record the spell ids that hit the unit; a learned dummy shape (CAST) casts the copy triggered at the target. | |
| P6 | Open Head | GO | Players: `RemoveSpell` one learned spell / `LearnSpell` one; restored at the end (PERSIST). Creatures: CWATCH cancels one of their spells. | |
| P7 | Bookmark | GO | `GetStat` difference -> SHAPE 29 per stat, or `LearnSpell` one of the ally's `GetSpells()` temporarily. | |
| P8 | Inherited Diary | GO | CAST tracks allies' last spell; on an ally's death `LearnSpell` it for a while (PERSIST). | |
| P9 | Past-Life Memory | GO | `LearnSpell` one random spell from a curated other-class list that needs no rage/energy/runes; removed at the end (PERSIST). | |
| P10 | Spin Thinker | GO | POLL `GetO()` every 100-200 ms; each 360 degrees `ResetSpellCooldown` one spell on cooldown (`HasSpellCooldown`) or adds a next-hit DMG bonus. | |
| P11 | Spellsap | GO | CAST (and SPDMG for creatures) adds stacks; at N -> SHAPE 27. | |
| P12 | Dud Cards | GO | CAST: chance to `Cancel` (no cost taken); CWATCH for creature cast-time spells; creature instants: SPDMG zeroed by chance. | |
| P13 | Scrambled Costs | GO | After each CAST re-cast SHAPE 72 `MOD_POWER_COST_SCHOOL_PCT` (all schools) with a random percent. | |
| P14 | Mounting Burden | GO | CAST / SPDMG adds to a growing SHAPE 87. | |
| P15 | Borrowed Rites | GO | SHAPE 79/13 up; CAST -> `DealDamage` self and `ModifyPower` scaled by `GetPowerCost()`. | |
| P16 | Blood-Coughing Heir | GO | CAST -> `DealDamage` self, `PerformEmote`/`TextEmote` cough, creatures in combat `ModifyThreatPct(unit, -x)`. | |
| P17 | Overflowing Vessel | GO | SHAPE 85/110 (huge mana regen); POLL at full mana -> `DealDamage` self. | |
| P18 | Heat Sink | GO | CAST adds heat stacks (`SetStackAmount`); past N a fire hit on self; SPDMG frost taken vents. | |
| P19 | Lifespan Forge | GO | LEDGER positive auras: sum `GetDuration()`, remove them; "forge" = a temporary weapon enchant (`Item:SetEnchantment` in the temp slot) or a weapon damage shape scaled to the time. | |
| P20 | Notarised | GO | One LEDGER aura: POLL keeps `SetDuration` frozen; removed by dispel (LEDGER remove mode) -> `AddAura` again; re-applied -> old duration restored. | |
| P21 | Toxic Wellspring | GO | Needs the brew toxicity counter (Lua per player, see Toxic Residue); while above half, CAST -> `DealHeal` self. | |
| P22 | Pill Toxin | GO | Same counter; `E.apply` scales strength down above the threshold; POLL residue damage. | |
| P23 | Fermentation | GO+C | `E.apply` with x0.5 strength / x2 duration for the unit (like Linger); `SetDrunkValue` for slurred chat. Client: a screen blur while the flag (or drunk value) is set. | |
| P24 | Degenerate Fusion | GO | Needs a per-unit registry of active shapes in `cast()` (key, amount, expiry); merge two: remove both, re-cast the stronger with summed duration. | |
| P25 | Dao Mark | GO | `E.apply` keeps per-unit marks per family (`C.quality[q].family`) and scales same/opposite families. | |
| P26 | Twitch Trigger | GO | POLL trinket slots: `Item:GetSpellId(0)`, not `HasSpellCooldown` -> `CastCustomSpell(target, spell, false, nil, nil, nil, item)` so the item cooldown starts. | |
| P27 | Fumbled Pack | GO | USE returns an `InventoryResult` error (blocks equip checks too, acceptable). | |
| P28 | Aptitude Clash | GO | Resist shapes (22, all schools) + SHAPE 186; CAST near a mechanical creature (`GetCreatureType()==9`) -> chance to `Cancel`. | |

## Q. Bargains and prices

| ID | Name | Verdict | How or why not | Simplified version (SIMPLIFY only) |
|---|---|---|---|---|
| Q1 | Two-Year Flame | GO | Big SHAPE 79/136/13 with a spell_dbc row that cannot be cancelled or dispelled (dispel type none, can't-cancel attribute); LEDGER re-adds if removed; `Kill` at the end; PERSIST. | |
| Q2 | Wish Debt | GO | After the surge: POLL `SetUInt32Value(PLAYER_XP, max(0, xp - n))`, no level loss; PERSIST. | |
| Q3 | Fair Price | GO | LEDGER remove with cancel/dispel mode -> remove the most valuable consumable in bags (`GetItemByPos`, class 0, `GetSellPrice`) or the longest LEDGER buff. | |
| Q4 | Secret Price | GO | Hostile players nearby get the secret by whisper and `GossipSendPOI`; creatures: the location secret pulls creatures in range (`AttackStart`). | |
| Q5 | Muse's Kiss | GO | SHAPE 57/crit; `ON_CREATE_ITEM` bonus copy; each successful CAST / craft `DealDamage` self. | |
| Q6 | Spend Before Sunset | GO | Windfall `SetPower` + SHAPE 35; CAST sums `GetPowerCost()`; unspent at the end -> SHAPE 26 + mana drain. | |
| Q7 | Value Exchange | GO | GOSSIP menu: pick a buff shape or `ResetSpellCooldown`; pay with a negative SHAPE 34 until the end. | |
| Q8 | ★ Starving Worm | GO | POLL every interval: `GetItemCount(reagent)` -> `RemoveItem(1)` ("the worm eats"), else a bite (`DealDamage` + DoT); boon shapes while fed. | |
| Q9 | Creeping Hunger | GO | Weapon damage shape; `ON_KILL_CREATURE`/`ON_DEAL_DAMAGE` reset the hunger timer; starved -> `DealDamage` self. | |
| Q10 | Hemalurgic Edge | GO+C | Kill hook: victim's highest `GetStat(i)` -> a stacking per-stat SHAPE 29 (new shapes misc 0..4). Client: the whisper pulse and hidden own health bar on an ADDON flag. | |
| Q11 | Pride's Harvest | GO | Kill hook stacks SHAPE 29; at the end the same total as a negative shape for a while. | |
| Q12 | Golden Sphere | GO | Kill hooks + POLL `IsDead` near the unit unlock a GOSSIP boon menu. | |
| Q13 | Real Stakes | GO | `ON_GIVE_XP`, `ON_MONEY_CHANGE`, `ON_REPUTATION_CHANGE` doubled, extra loot via `GetLoot():AddItem`; `ON_KILLED_BY_CREATURE`/`ON_KILL_PLAYER` -> a long penalty shape (PERSIST). | |
| Q14 | Even Trade | GO | HEAL on the unit -> `ModifyPower(-gain)`; DMG with the unit as attacker -> `DealDamage` self a slice. | |
| Q15 | Rebound Toll | GO | Count LEDGER buffs or brew strength; past the cap a "limb" fails: disarm 67 (arm), SHAPE 26/33 (leg) or 27 (head). | |
| Q16 | Breakthrough Tribulation | GO | POLL: nature nuke on the unit plus `DealDamage` to units within 5 yd; survives to the end -> big buff shapes. | |

---

## 4. Hidden-unique candidates

| ID | Name | Verdict | How or why not | Simplified version (SIMPLIFY only) |
|---|---|---|---|---|
| N1 | Sorrowful Toll | GO | See N1: TRIG + `SetHealth` to the average percentage. | |
| G1 | Time Fault | GO | TICK: DoT ticks zeroed + `DealHeal`; HoT ticks (also passed through TICK, SpellAuraEffects.cpp:6648, told apart by `HasAura(8)`) zeroed + `DealDamage`. Ticks whose caster has left are not hooked. | |
| G6 | Stopped Clock | SIMPLIFY | Spell missiles already in flight cannot be frozen. | Every unit within range but the brewer gets SHAPE 12 stun (+ 40 immunity so the freeze is fair) for the duration; projectiles already flying still land. |
| N2 | Domino Link | GO | See N2. | |
| D26 | Moth-Wing Pattern | SIMPLIFY | The mirrored camera is real client work, and in WoW a player facing away cannot attack anyway, so the core loop does not hold. | Moth-Wing Gaze: POLL every 0.5 s; enemies within 20 yd facing the bearer (`IsInFront`) are dazed (SHAPE 25 pacify 1 s) and burned for mana (`ModifyPower`), so foes must strafe and side-step. |
| B9 | Koschei's Needle | GO | LETHAL while the token lives; token = a spawned attackable creature (existing small display) hidden nearby, optionally aura 18 with aura 19 for the ward. | |
| B7 | Scheherazade's Night | GO | CAST + `ON_DEAL_DAMAGE` stamp "acted"; LETHAL books the overflow; 2 s idle -> `DealDamage` the sum. | |
| K1 | Unavoidable Follower | GO | Unseen walker = trigger creature; POLL `MoveTo(..., genPath=false)` through walls at a fixed speed; on arrival `DealDamage`; a big position jump (teleport) only resets its distance. | |
| F1 | Two-Coloured Hat | GO | POLL: creatures left of the bearer `SetFaction(A)`, right `SetFaction(B)`, `AttackStart` across; `RestoreFaction` at the end. The red/blue look is flavour (creatures do not see colours). | |
| A10 | Compound Interest | GO | DMG zeroes and books damage; POLL grows it every 10 s; lump `DealDamage` at the end or past its health; its kills (kill hooks) pay some off. Debt shown as aura stacks. | |
| C3 | Wraparound Border | GO | TRIG POLL: a unit past the radius `NearTeleport`s to the mirrored point on the edge. | |
| C12 | Clap Swap | GO | `ON_TEXT_EMOTE` clap by the bearer -> swap the two marked units with `NearTeleport`. | |
| K27 | Fusion | SIMPLIFY | Two players in one body with alternating control is a player-controllable merge (owner's NO list) and a vehicle/charm system. | Soul-Fused: both keep their bodies; DMG/HEAL mirror one pooled health (`SetHealth`), LEDGER shares buffs both ways. |
| D21 | Eggshell | GO | SHAPE 12 + 40 + SHAPE 56 to an existing egg creature display; creatures `MoveFollow` the brewer; players `NearTeleport` behind the brewer on a 250 ms POLL (a little choppy). | |
| C21 | Six-Second Snapback | GO | POLL ring buffer of position and health every 0.5 s; LETHAL or a chat/emote command -> `NearTeleport` + `SetHealth`. | |
| K19 | Doomed Double | GO | A non-controllable creature copy (`SetDisplayId(unit:GetNativeDisplayId())`; a shade display if the client cannot draw a character display on a creature); LETHAL moves each killing blow onto it (`DealDamage`); despawn at 10 s. | |
| B8 | Three Claimants | GO | LEDGER counts harmful auras by `GetSchoolMask`; with three schools present, LETHAL. | |
| H4 | Arbiter's Law | GO | TRIG; law rolled: fire = CAST school / SPDMG fire, running = POLL `IsMoving`, healing = HEAL; breakers punished with damage or stun. | |
| H5 | Courtroom | GO | A global always-on history of each player's kills (critters type 8, `IsCivilian()`) and loots (`ON_LOOT_*`); guilty -> silence shape or temporary `RemoveSpell` (PERSIST); repeat -> spawn an executioner that `AttackStart`s. | |
| H6 | Commandments | GO | Statues = spawned creatures (existing displays) `SendUnitYell` the demand; `ON_TEXT_EMOTE` checks players in range; misses punished. Creatures cannot emote, so they are always punished. | |
| H7 | Scenario Clause | GO | TRIG: task from a list checked by kill hooks / POLL `IsMoving`; timer; failure damages or stuns everyone inside. | |
| H12 | Three-Thought Limit | GO | LEDGER: count non-passive auras gained while cursed; a fourth removes the oldest (`aura:Remove`). Auras already on it before the curse are not counted (no aura list in ALE). | |
| J37 | Meat Grinder | GO | TRIG POLL: first unit within 1.5 yd takes a huge `DealDamage`, then the spot sleeps. No client needed. | |
| J40 | Emission | GO | At the timer, players in range who pass PROBE (outdoors) take massive damage. Players only (creatures cannot be probed). | |
| G3 | Ripening | SIMPLIFY | Foreign DoTs cannot "tick out" at once because their amounts cannot be read. | Every LEDGER aura on the target expires at once (`SetDuration(1)`), and our own brew DoTs/HoTs (amounts known) pay their remaining ticks in one burst. |
| O2 | Living Sound-Word | GO | See O2. | |
| I19 | Gilded Curse | GO | Staged: slow shape -> SHAPE 26 -> SHAPE 12 + SHAPE 56 to an existing statue display; killed while gilded -> `GetLoot():SetMoney`. | |
| A7 | Kamaitachi Wind | GO | DMG defers all damage (zero + book) so health does not move; PKT send blocks combat-log packets naming the victim (`SMSG_ATTACKERSTATEUPDATE`, `SMSG_SPELLNONMELEEDAMAGELOG`, `SMSG_PERIODICAURALOG`); at the end one `DealDamage`. | |
| E8 | Headology | GO+C | Unknown debuffs at half strength: LEDGER halves harmful aura durations, TICK halves DoT ticks. Client: the bearer's own aura bar hides harmful auras (ADDON flag). | |
| F12 | Word-Spirit | GO | CHAT matches self-statements ("I'm fine", "I'm doomed", ...) -> heal/damage/buff shapes. | |
| K12 | Okuri-inu | GO | Spectral dog (existing ghost wolf display) `MoveFollow`, attacks the unit's attackers; LEDGER stun/knockdown or POLL `IsFalling` -> `SetFaction` hostile + `AttackStart(unit)`. Not controllable. | |
| K9 | Gebbeth Shadow | GO | A dark existing-display creature hunts the unit; POLL distance: fleeing buffs it; killing it (kill hook) gives a big buff. | |
| A27 | Lethal Dose | SIMPLIFY | A foreign buff's size cannot be read, so "a buff above a set size" cannot be judged. | Heals (HEAL) and hits (DMG) above the threshold become a poison DoT; brew effects above tier 3 (strength known) do too. |
| A33 | Plague Carrier | GO | `GetPlayersInRange`/`Map:GetPlayers` in the zone get a growing DoT; the carrier is a secretly chosen creature or player (Lua state only); its death (kill hook / POLL) ends it. | |
| K31 | Dollhouse | GO | Doll = spawned creature with the target's display, `SetScale` small; DMG on the doll -> `DealDamage` the real unit with a magic school (no armor). | |
| D29 | Mind Wipe | GO | `ClearThreatList`, `AttackStop`, `MoveHome`, `SetRegeneratingHealth(false)`, and `SetHealth` back to the saved value once home. | |
| A21 | Downhill Rot | GO | POLL Z every 0.5 s; a drop while moving -> decay `DealDamage` scaled to the height. | |
| B4 | Death's Door | GO | LETHAL -> health 1 + a shade look (SHAPE 56 to an existing ghost display) and a flag; further hits roll to finish; HEAL total over N pulls it back. | |
| H29 | Fastest Thing Dies | GO | POLL position deltas in the area; the apparition creature `MoveChase`s the fastest and strikes on contact. | |
| B40 | Nigredo | SIMPLIFY | Lost buffs cannot be given back "doubled" because their amounts cannot be read. | Strip all LEDGER buffs, weaken for 10 s, then re-add each (`AddAura`) with double duration plus a Rebirth shape (+X% damage and healing per buff lost). |
| M1 | Fuligin | GO+C | See M1. Only matters against players. | |

---

## 5. Modifiers and catalysts

Where they hook: `compile()` (brew time: concentrations, synergies, the effect list and `over`/sludge), `brew()`/`brew_item()` (item creation and description), `on_item_use` (use time), `E.apply` (one landing: factor, ms, Delay, Echo, Contagion, Mirror), the area forms `E.flask/E.smoke/E.trap/E.oil` and `pulse()`.

### Timing

| ID | Name | Verdict | How or why not | Simplified version (SIMPLIFY only) |
|---|---|---|---|---|
| T1 | Suspension Salt | GO | `E.apply`: like `mods.delay` but N pulses and `strength x` tier step on firing. | |
| T2 | Contingency Knot | GO | `E.apply` parks the brew per unit; fires from DMG (health below a third), LEDGER stun, POLL `IsFalling`. | |
| T3 | Timer Fuse | GO | `E.flask`/`E.trap`: the centre waits N s (N from the catalyst's units, no UI needed); a foe within 2 yd sets it off early (trap loop). | |
| T4 | Lingering Splash | GO | `E.flask`: a second `centre` + `pulse` at the same point 3 s later. | |
| T5 | Hidden Payload | GO | `E.apply`: a timer at `delay + ms` (as Contagion) pulses harmful-only effects around the unit. | |
| T6 | Trojan Draught | GO | `brew_description` leaves harmful effects out of the item text; `E.apply` schedules harmful ones at `ms` (after the helpful end). No client needed. | |
| T7 | Subroutine Cog | GO | `E.apply` keeps a queue; CAST (players) or SPDMG/CWATCH (creatures) releases the next effect. | |
| T8 | Heartbeat Pulse | GO | A re-apply loop whose interval reads `IsInCombat`/`IsMoving` (needs the pulse loop, see gaps). | |
| T9 | Flicker Phase | GO | Loop: apply, then remove the shapes, every pulse, for double `ms`. | |
| T10 | Shout Seal | GO | Word = a word of the brew's generated name (`brew_name`); CHAT (`ON_CHAT`) releases the parked brew. | |

### Duration and shape over time

| ID | Name | Verdict | How or why not | Simplified version (SIMPLIFY only) |
|---|---|---|---|---|
| D1 | Dwindling Resin | GO | Pulse loop calling `once(u, scale)` with a falling scale; `cast()` re-applies shapes at the new amount. Instant effects repeat each pulse (design choice). | |
| D2 | Crescendo Ember | GO | Same loop, rising scale, then remove all shapes. | |
| D3 | Rebound Seal | GO | Timer at `delay + ms` -> `E.apply` with `ms = ms/2` and no Rebound. | |
| D4 | Retained Core | GO | Timer at `delay + ms` re-runs the strongest effect for another `ms`. | |
| D5 | Overtime Coil | GO | `ON_ENTER_COMBAT` stamp (players; creatures POLL `IsInCombat`); re-apply at -1 tier, then +1 after 60 s. | |
| D6 | Fermenting Must | GO | A Linger variant: `ms x2, factor x0.5` in `E.apply`. | |
| D7 | Echo Drop | GO | Echo's timer moved to `delay + ms + X`. | |

### Targeting

| ID | Name | Verdict | How or why not | Simplified version (SIMPLIFY only) |
|---|---|---|---|---|
| G-1 | Breathable Aroma | GO | `on_item_use`: a potion runs `pulse()` around the drinker with every effect on friend and foe (no `only = helpful`). | |
| G-2 | Careful Hand | GO | `pulse()` skips the user's party (`IsInSameGroupWith`). Needs the user passed into `pulse`. | |
| G-3 | Long Throw | GO | `E.flask`: instead of `pulse`, `E.apply` on the farthest of `GetUnfriendlyUnitsInRange(40)`. | |
| G-4 | Backstabber's Lens | GO | `pulse()`: only units with `u:IsInBack(user)` (facing away). Needs the user in `pulse`. | |
| G-5 | Bonded Pair | GO | First two units hit: LEDGER copies every aura landing on one to the other (`AddAura`). | |
| G-6 | Living Brew | GO | Needs the per-unit shape registry: each pulse remove the shapes from the holder, `E.apply` on the nearest unit. | |
| G-7 | Overload Flux | GO | `on_item_use`: a potion/salve applies to every unit within 8 yd at `scale` one tier lower. | |
| G-8 | Thief's Hook | SIMPLIFY | "Strongest" buff or debuff cannot be measured (no aura amounts). | Swaps the brew's weakest effect for the target's longest-lasting LEDGER aura (`GetDuration`): `RemoveAura` on the target, `AddAura` on the brewer. |
| G-9 | Contagion Spore | GO | The Mirror melee hooks in reverse: when the holder hits (`ON_DEAL_DAMAGE` / creature swing+damage), `E.apply(victim, scale one tier lower)`. | |

### Conditions

| ID | Name | Verdict | How or why not | Simplified version (SIMPLIFY only) |
|---|---|---|---|---|
| C-1 | Moon-and-Stars Dust | GO | Night from `GetGameTime`/`os.date`, open sky = PROBE (players; creatures night only), full moon from a lunar-phase formula on the real date. | |
| C-2 | City Grime | GO | Indoors = PROBE; city = a list of capital zone/area ids (`GetZoneId`). | |
| C-3 | Runner's Spur | GO | Pulse loop applies/removes shapes by `IsMoving()`. | |
| C-4 | Still-Water Pearl | GO | Same, inverted. | |
| C-5 | Drunkard's Proof | GO | `Player:GetDrunkValue()` scales `factor` at use. | |
| C-6 | Miser's Coin | GO | `GetCoinage()` scales `factor`; `ModifyMoney(-slice)`. | |
| C-7 | Last-Stand Thorn | GO | Pulse loop by `HealthBelowPct(50)`. | |
| C-8 | Quiet Brew | GO | `#GetPlayersInRange(visibility distance)` at use. | |
| C-9 | Archetype Mask | GO | `HasTankSpec/HasHealSpec/HasMeleeSpec/HasCasterSpec` vs the role set by the catalyst variant. | |
| C-10 | Threshold Shard | GO | `GetItemCount(empty vial entry) >= 7` at use. | |
| C-11 | Hellbent Coal | GO | `GetInventoryFreeSlots()` scales `factor`. | |
| C-12 | Planetary Hour Dust | GO | `os.date` hour/weekday and `IsGameEventActive` -> favoured families get `x factor`. | |
| C-13 | Maker's Dye | GO | Write the brewer's GUID into the item's creator field (`SetUInt32Value` on ITEM_FIELD_CREATOR) at brew; compare at use. | |
| C-14 | Digest Knot | GO | Start at the lowest tier; DMG (attacking), HEAL (healing), stealth/out of combat POLL (lurking) step it up via `cast()` re-apply. | |

### Transformation

| ID | Name | Verdict | How or why not | Simplified version (SIMPLIFY only) |
|---|---|---|---|---|
| X1 | Mutagen Drift | GO | Pulse loop: swap one effect for another quality of the same `family` (`C.quality`). | |
| X2 | Form-Wheel Pin | GO | `compile()`: remap each quality to the same-index quality of the next family in the wheel (data table). | |
| X3 | Turncoat End | GO | Timer at `ms`: re-apply with each effect's opposite for `ms/2`. Needs an `opposite` field per quality in the data (Ward forms cover the harmful ones). | |
| X4 | Mirror Pact | GO | `pulse()`/`on_item_use`: the user gets the opposite set. Needs the user and the `opposite` table. | |
| X5 | Prototype Fizz | GO | At use, a roll swaps effects for random qualities of the same families. | |

### Cost

| ID | Name | Verdict | How or why not | Simplified version (SIMPLIFY only) |
|---|---|---|---|---|
| K-1 | Kicker Pinch | GO+C | `on_item_use`: if the player chose to kick, `RemoveItem(reagent,1)` and +1 tier. Client: a "kick" toggle/modifier sent by ADDON before the use (CMSG_USE_ITEM carries no flag). | |
| K-2 | Flashback Ash | GO | After use, `AddItem` a live "spent flask" item (rw_native upsert) whose use costs health (`DealDamage` self) and replays the brew. | |
| K-3 | Buyback Clasp | GO | `on_item_use`: enough mana -> `ModifyPower(-cost)` and `AddItem(entry,1)`. | |
| K-4 | Bloodprice Drop | GO | `compile()`: the `near` entry's missing synergy member is added at the needed concentration and the brewer takes `DealDamage`. | |
| K-5 | Spellburn Ink | GO | At brew: a negative SHAPE 29 on the brewer with a real 1 h duration (`SetMaxDuration`, so a logout cannot leave it permanent); tiers up. | |
| K-6 | Echo Toll | GO | Past `ms/2` a loop takes `ModifyPower(-x)` each pulse or removes the shapes. | |
| K-7 | Rising Upkeep | GO | Loop with a growing cost; unpaid -> remove. Players can already cancel auras by hand. | |
| K-8 | Exploit Bone | GO | `on_item_use`: `GetPet()` -> `RemovePet`/kill, or a minion via `GetMinionGUID`; `ms x2`. | |
| K-9 | Delve Grit | GO | Scan bags (`GetItemByPos`, `GetQuality()==0`), `RemoveItem` each, add duration. | |
| K-10 | Convoke Bell | GO | `#GetFriendlyUnitsInRange(5)` -> that many random +1 tier steps. | |

### Risk

| ID | Name | Verdict | How or why not | Simplified version (SIMPLIFY only) |
|---|---|---|---|---|
| R1 | Miscast Grain | GO | A 2-die roll per effect at use; doubles -> `E.MISHAPS` entry on the brewer. | |
| R2 | Warping Vis | GO | Tiers x2; a per-character warp counter in CharDB; past N a random quirk (long harmful shape). | |
| R3 | All-or-Nothing Die | GO | At use each effect's strength set to the top or bottom tier value. | |
| R4 | Cypher Strain | GO | `ON_STORE_NEW_ITEM` + login + POLL count flagged brew entries; more than three -> `E.flask` at the feet and `RemoveItem`. | |
| R5 | Madness Spark | GO | PKT receive `CMSG_DESTROYITEM` and `CMSG_SELL_ITEM` (read slot/GUID, `GetItemByPos`/`GetItemByGUID`) -> `E.flask` at the player. | |
| R6 | Ethereal Mist | GO | The brew item type gets a 60 s `Duration` in its live item_template row; the extra effect is always present while it exists. | |
| R7 | Aftermath Ash | GO | +1 tier; timer at `ms` rolls a long weakness shape. | |
| R8 | Toxic Residue | GO | +1 tier; per-player toxicity counter (Lua + PERSIST, decays); above the threshold `E.apply` weakens and POLL residue damage. | |
| R9 | Wager Seal | GO | Wagers only from hookable conditions: hits landed (DMG), no hit above X taken (DMG), a kill within N s (kill hooks), no spell cast (CAST). Crits are not reported by DMG; read them from `SMSG_ATTACKERSTATEUPDATE` hit info (PKT) if wanted. | |

### Stacking and protection

| ID | Name | Verdict | How or why not | Simplified version (SIMPLIFY only) |
|---|---|---|---|---|
| S1 | Unbreakable Seal | GO | A second shape set with dispel type none and the can't-cancel attribute; `cast()` skips re-casting an existing sealed shape. | |
| S2 | Artifact Shell | GO | LEDGER: the first two harmful auras not cast by this brew are removed on apply. | |
| S3 | Viral Counter | GO | CAST / SPDMG / CWATCH counts; at 5 re-apply at +1 tier. | |
| S4 | Storm Count | GO | `on_item_use` keeps per-player brew-use timestamps; apply once more per other brew in the last 30 s. | |
| S5 | Chorus Root | GO | Per-unit active-brew registry; count `GetFriendlyUnitsInRange` with the same brew hash. | |

### Cap catalysts

| ID | Name | Verdict | How or why not | Simplified version (SIMPLIFY only) |
|---|---|---|---|---|
| P-1 | Net Sieve | GO | `compile()`: drop a random effect; store a per-effect duration bonus in the encoded item data. | |
| P-2 | Prune Ash | GO | `compile()`: drop the weakest, raise the rest. | |
| P-3 | Throne Room Crown | GO | `compile()`: the strongest counts as two toward `cap`; since `cast()` replaces a shape, "twice" means double strength. | |
| P-4 | King's Court Signet | GO | `compile()`: only the strongest, at x3 strength. | |
| P-5 | Drafter's Quill | GO+C | `compile()` takes a pick list. Client: checkboxes on the RESULT lines in Alchemy.xml and a PICK message. | |
| P-6 | Exhaust Crack | GO | `compile()`: `cap + 2` with no sludge; the live item type gets max stack 1. | |
| P-7 | Cascade Dregs | GO | `compile()` stores the cancelled/under-trace qualities; at use one random cheaper one fires. | |
| P-8 | Dregs Salt | GO | `compile()`: the largest under-`TRACE` leftover becomes a T1 effect. | |
| P-9 | Fusing Salt | GO | `compile()`: the two weakest become one synthetic synergy (`members = {a, b}`, summed strength) that counts once toward `cap`. | |
| P-10 | Unravel Thread | GO | `compile()`: the strongest becomes two qualities of its family at lower strength, past the cap. | |

### Mixing catalysts

| ID | Name | Verdict | How or why not | Simplified version (SIMPLIFY only) |
|---|---|---|---|---|
| Mx1 | Double Essence | GO | `compile()`: the catalyst variant's family counts twice in `conc` (the choice is the catalyst variant; a picker would be GO+C). | |
| Mx2 | Hinge Stone | GO | `compile()`: swap two families' concentrations before the reactive-pair cancel. | |
| Mx3 | Name Roll | GO | `brew_name` already rolls two words (`RARE_A`/`RARE_B`); a word table adds one bonus effect and one modifier. No client needed. | |
| Mx4 | Morph Wax | GO | The live item type is created as "Unmarked Bottle" with a grey icon and no effect text; the brew report hides the effects. Item names come from the server, so no client work. | |
| Mx5 | Mercurial Quirk | GO | Quirk stored per brew hash in the alchemy tables; quirks: sprites (`SpawnCreature` wisps), song (`PlayDirectSound`/`SendUnitSay`), glow (a stock visual spell). | |
| Mx6 | Twin Bottle | GO | A `.alch merge` command (`PLAYER_EVENT_ON_COMMAND` is already hooked) or a window button: two brew items of one base -> one new live item type with both effect lists. | |
| Mx7 | Copper Mirror | GO | `compile()`: add one slot's concentrations again; a random other slot's reagents are used up and contribute nothing. | |

---

## Summary

### Counts per verdict

| Section | Rows | GO | GO+C | SIMPLIFY | HARD | NO |
|---|---|---|---|---|---|---|
| L. Economy, loot and crafting | 38 | 33 | 1 | 4 | 0 | 0 |
| M. Stealth, light and darkness | 31 | 22 | 4 | 5 | 0 | 0 |
| N. Defence, links and wards | 41 | 37 | 0 | 4 | 0 | 0 |
| O. Chaos and wild | 16 | 14 | 1 | 1 | 0 | 0 |
| P. Magic, abilities and brews | 28 | 26 | 1 | 1 | 0 | 0 |
| Q. Bargains and prices | 16 | 15 | 1 | 0 | 0 | 0 |
| **L-Q total** | **170** | **147** | **8** | **15** | **0** | **0** |
| 4. Hidden uniques | 41 | 33 | 2 | 6 | 0 | 0 |
| 5. Modifiers and catalysts | 86 | 83 | 2 | 1 | 0 | 0 |

No row in these sections needs C++, input/movement interception or a large client system. That is mostly because the four "big" server levers really exist and fire: DMG (damage before it lands, any victim), HEAL/TICK, the player cast gate (`Spell:Cancel` really stops the cast) and packet blocking. What these sections ask for is mostly bookkeeping on top of them. The real limits are listed under Gaps; they turned 15 + 6 + 1 rows into SIMPLIFY.

### Hidden uniques that survive

All **41** survive (33 GO, 2 GO+C, 6 SIMPLIFY), well above the ~25 floor. Flags:

- **Identity lost when simplified:** D26 Moth-Wing Pattern (its point was the mirrored camera) and K27 Fusion (its point was two players in one body). Both still work, but they are no longer the "nothing else plays like it" moment.
- **Matter only against players:** M1 Fuligin (creatures do not use nameplates, so it does nothing in PvE). E8 Headology works in PvE. H6, C12 and F12 rely on player emotes and chat; J40 can only check players for a roof.
- **Need the aura ledger** (empty again after every ALE reload): H12, B8, G3, B40.
- **Strongest secrets (GO, server-only, readable):** N1, N2, G1, B9, B7, K1, C3, C12, C21, A10, A7, H4, H7, K31, D29, H29.

Suggested replacements or extra candidates from GO-rated catalog effects in L-Q, if the weak three (D26, K27, M1) are dropped: **L10 Debt Hex** ★, **N11 Baku's Appetite** ★, **L3 Copying Gut** ★, **Q8 Starving Worm** ★, **N39 Antithesis** (wounds swap when it ends), **M29 Silent Casting** (spells arrive with no warning), **P3 Sator Palindrome** (five spells replay backwards), **N19 Pain Sun**, **M5 Warren Step**, **L31 Stolen Treasure**, **O9 River Gamble**, **Q16 Breakthrough Tribulation**. Promoted ones leave the ordinary recipe pool, as section 4 says.

### Reusable building blocks (build once, used by many rows)

1. **DMG + LETHAL**: one shared damage-interceptor module with a re-entry guard (our own `DealDamage` calls go through the same hooks). Used by ~45 rows (links, debts, death guards, redirects).
2. **HEAL/TICK**: heal and periodic hooks; inversion and theft effects.
3. **LEDGER**: a per-unit aura registry from the four aura hooks, with `GetSpellInfo` classification (positive, passive, mechanic, school, aura types). Used by ~30 rows. Must tolerate starting empty after a reload.
4. **CAST + CWATCH**: player cast gate with `Spell:Cancel`, plus a creature cast-poller.
5. **USE + ECON**: item-use gate, money/XP/rep/skill hooks, loot editing on the kill hook.
6. **PKT**: packet blocklist by opcode and GUID (silence, hidden combat text, loot/inspect blocks).
7. **TRIG zones and POLL loops**: the existing area-centre pattern generalised (borders, circles, laws, apparitions).
8. **PHASE / INVIS**: per-viewer visibility without client work.
9. **PROBE**: outdoor marker spell (players).
10. **Engine additions** for the modifiers: a per-unit registry of active brew shapes in `cast()`; a pulse loop for potions (re-apply `once(u, scale)` every 3 s); the user and the item entry carried in the brew table into `E.apply`/`pulse`; an `opposite` table per quality; a toxicity counter; per-effect extra fields in the item encoding.
11. **Client (small, ADDON-driven)**: a per-GUID flag set read by nameplates/target frame/tab-target (M1, M2-lite), a name override (M3), a model tint (O13), no blob shadow (M11), own-aura-bar filtering (E8), screen blur / night vision / flinch (P23, M14, L25), a hidden own health bar (Q10), a kick toggle and pick checkboxes in Alchemy.xml (K-1, P-5).

### ★ picks that turned out HARD or NO

None. In L-Q every ★ (L3, L10, N1, N2, N11, O2, Q8) is GO. Among the starred hidden uniques, **G6 Stopped Clock, K27 Fusion, G3 Ripening, A27 Lethal Dose and B40 Nigredo** are SIMPLIFY (see their rows); the rest are GO.

### Gaps (what stops a straight GO)

- **ALE cannot list a unit's auras** (`Unit:GetAuras` does not exist) and **cannot read or change an aura's amount** (no AuraEffect methods). Only our own shapes have known amounts. This is behind N14, O5, G3, B40, A27 and G-8.
- **No way to start a spell cooldown** from Lua (aura 196 only adds to cooldowns started while it is up; `ResetSpellCooldown` only clears). P2.
- **No all-creature cast hook**: creature instants cannot be intercepted (N29, partly O7, P12).
- **`ALL_CREATURE_EVENT_ON_DEAL_DAMAGE` never fires**; use `ALL_CREATURE_EVENT_ON_DAMAGE` (7), as Mirror does.
- **No outdoor check for creatures**, and no ground-material data at all (M17, J40, M12, M13).
- **Physical projectiles cannot be redirected or reflected**; the spell magnet and reflect auras cover magic only (N23, N24).
- **Collision and the camera are client/geometry**: walking through barriers (M7), the mirrored camera (D26).
- **Auras that look useful but do nothing server-side**: 233 `CHANGE_MODEL_FOR_ALL_HUMANOIDS` (HandleUnused), 260 `SCREEN_EFFECT` and 273 `X_RAY` (client only), 205, 183, 242, 257, 258 (HandleNULL). `Unit:SetVisible`, `SummonGuardian`, `DisableMelee`, `SetCanFly` are commented out in UnitMethods.h.
- **Engine shape**: modifiers today are reagent qualities of the "arcane" family, not a catalyst slot, so separate catalyst items need either new modifier qualities or a catalyst slot in the pot and Alchemy.xml. The code's skill "cap" (3 to 15) only raises the sludge chance; it does not drop effects as the catalog's 3/4/5 cap does, so the cap catalysts must define their own rule in `compile()`.
- **Persistence**: Lua timers and Lua state die on every ALE reload, which is routine on a hotpatch-only server. Anything that takes an item or a spell away (L8, L31, P2, P6, P8, P9, M10) or punishes beyond a session (Q1, Q2, Q13, R2, R8) must write to CharDB and repair on login. Our shapes are "until removed" auras with a Lua removal timer: long ones must get a real `SetMaxDuration` so a reload cannot leave them on forever.
- **Ward forms that cannot work as written**: M25 Seer's Squint (seeing through a disguise is per viewer: GO+C at best), L9 Appraiser's Eye (becomes an immunity), M1 Daylit Outline (client).
- **Checks still worth a live test**, since they were read from source and not run: creatures with a player display id drawn by RustWrath (K19), herb respawn against the pool manager (L26), `GossipSendPOI` drawn by RustWrath (L15, Q4), and a chest GO entry with loot id 0 for PICKUP.
