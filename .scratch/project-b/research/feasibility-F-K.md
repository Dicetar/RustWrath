# Alchemy effects F-K: can we build them?

Scope: sections F, G, H, I, J and K of `alchemy-effect-catalog.md` (271 effects: F 49, G 33, H 46, I 43, J 47, K 53). Each verdict was checked against source, not guessed:

- ALE hooks: `mod-ale/src/LuaEngine/Hooks.h`; which ones fire: `mod-ale/src/ALE_SC.cpp`; how return values are applied: `LuaEngine/hooks/*.cpp`; methods: `LuaEngine/LuaFunctions.cpp` and `methods/*.h`.
- Auras and effects: `SpellAuraDefines.h`, the handler table at the top of `SpellAuraEffects.cpp` (no-op handlers checked), `SharedDefines.h`, and where needed `Unit.cpp`, `Spell.cpp`, `Player.cpp` and `SpellMgr.cpp`.
- Client: `crates/benilla-app/src` (chat language gate, possession/embody, far sight, vehicle seats, GameObject colliders, nameplates).

## Verdict rules used

- **GO** means every part of the sentence maps to a named aura or effect plus a firing hook or method. Small gaps are written as notes (for example "creature casts are not counted").
- **SIMPLIFY** is used when a headline part cannot be built. That covers a body-shape change that would need model editing (owner NO list), frozen projectiles, frozen cooldowns, outcome-roll replacement, and player-controlled copies. The simplified version is the buildable one.
- **NO** in section K means the player steers a unit other than their own character (the brief's K rule). There is one owner question here, raised in the summary: possession is stock and the client already supports it.

## Building blocks (referenced as BB-x in the tables)

| Code | What it is | Source facts |
|---|---|---|
| BB-CHAT | Read, block or rewrite any chat line | `PLAYER_EVENT_ON_CHAT`(18), `_WHISPER`(19), `_GROUP_CHAT`(20), `_GUILD_CHAT`(21), `_CHANNEL_CHAT`(22). They are wired through `OnPlayerCanUseChat` in ALE_SC.cpp. Returning `false` blocks the line; returning a string replaces the message for everyone. Chat types include SAY, YELL and EMOTE (/e). |
| BB-EMOTE | React to a text emote (/bow, /cheer, /rude...) and know its target | `PLAYER_EVENT_ON_TEXT_EMOTE`(24) passes `(player, textEmote, emoteNum, targetGuid)`. `CREATURE_EVENT_ON_RECEIVE_EMOTE`(8) works per creature entry. `PLAYER_EVENT_ON_EMOTE`(23) never fires. Text emotes cannot be blocked: the hook is void. |
| BB-DMG | Change or redirect any damage that has an attacker | All Unit hooks are keyed on the attacker. Player attacker: `PLAYER_EVENT_ON_DAMAGE`(66) and `_ON_DEAL_DAMAGE`(72), `_MODIFY_MELEE_DAMAGE`(69), `_MODIFY_SPELL_DAMAGE_TAKEN`(70, carries spellInfo), `_MODIFY_PERIODIC_DAMAGE_AURAS_TICK`(68, carries spellInfo). Creature attacker hitting any victim: `ALL_CREATURE_EVENT_ON_DAMAGE`(7), `_MODIFY_MELEE`(10), `_MODIFY_SPELL_DAMAGE_TAKEN`(11), `_MODIFY_PERIODIC_..._TICK`(9). All of them can return a new amount (checked in PlayerHooks.cpp and AllCreatureHooks.cpp). Victim-side rules check `target:HasAura(x)` inside the hook. `ALL_CREATURE_EVENT_ON_DEAL_DAMAGE`(13) does not fire, so `_ON_DAMAGE`(7) is used instead. Every `Unit::DealDamage` call passes the script `DealDamage` and `OnDamage` hooks (Unit.cpp:1183, 1198), DoT ticks included. |
| BB-LETHAL | "Cannot die" / "cheat death" / "takes the blow instead" | Inside BB-DMG: if `damage >= target:GetHealth()`, return `health-1` (or 0), then redirect with `Unit:DealDamage(other, amt[, dur, school, spell])`. `Unit:DealDamage` without a school skips armor (UnitMethods.h:2498-2523). |
| BB-HEAL | Change any heal, HoT ticks included | `PLAYER_EVENT_ON_HEAL`(65), `_MODIFY_HEAL_RECEIVED`(71), `ALL_CREATURE_EVENT_ON_HEAL`(6), `_MODIFY_HEAL_RECEIVED`(12). HoT ticks also go through `ModifyHealReceived` (SpellAuraEffects.cpp:6649). `Unit:DealHeal`. |
| BB-TRACK | Know which auras a unit has | ALE has no aura enumerator, only `GetAura(id)` and `HasAura(id)`. `PLAYER_EVENT_ON_AURA_APPLY/REMOVE`(64/67) and `ALL_CREATURE_EVENT_ON_AURA_APPLY/REMOVE`(5/8) fire for every unit (UnitScript in ALE_SC.cpp), so an always-on Lua table keeps the per-unit list. Aura object: `GetDuration`, `SetDuration`, `SetMaxDuration`, `SetStackAmount`, `GetCaster`, `Remove`. `GetSpellInfo(id)` exposes `HasAura`, `IsPositive`, `GetDispel`, `GetSchoolMask`, `GetSpellSpecific` (food/drink) and more. Effect amounts are not readable. |
| BB-CAST | Watch or veto casts | `SPELL_EVENT_ON_PREPARE/CAST/CAST_CANCEL` (`RegisterSpellEvent`, keyed by spell id, any caster; hooks enabled in ALE_SpellSC), plus `spell:Cancel()`. `PLAYER_EVENT_ON_SPELL_CAST`(5) covers every player cast (observe only). A spell is "locked" by registering ON_PREPARE for that id at runtime and cancelling there. There is no generic hook for every creature cast. |
| BB-PROC | Events on crit, dodge, parry, miss or block | Aura `PROC_TRIGGER_SPELL`(42) plus a `spell_proc` row with a HitMask (`.reload spell_proc` exists, cs_reload.cpp:160) triggers a marker spell, and `SPELL_EVENT_ON_CAST` on that marker runs Lua. DONE masks fire for the attacker, TAKEN masks for the victim. The roll itself cannot be changed, only observed or shifted with chance auras. |
| BB-CHANCE | Shift outcome odds | `MOD_HIT_CHANCE`(54), `MOD_SPELL_HIT_CHANCE`(55), `MOD_CRIT_PCT`(290), `MOD_SPELL_CRIT_CHANCE`(57), `MOD_DODGE_PERCENT`(49), `MOD_PARRY_PERCENT`(47), attacker-side `MOD_ATTACKER_MELEE/RANGED/SPELL_HIT_CHANCE`(184/185/186), `MOD_ATTACKER_MELEE/RANGED_CRIT_CHANCE`(187/188), `MOD_ATTACKER_SPELL_AND_WEAPON_CRIT_CHANCE`(197), `MOD_EXPERTISE`(240), `MOD_IGNORE_TARGET_RESIST`(269). |
| BB-ZONE | Areas | Ground: `PERSISTENT_AREA_AURA`(effect 27) dynobj. Its TargetB selects allies (`TARGET_DEST_DYNOBJ_ALLY`), anyone attackable (`_NONE`) or AoE enemies (SpellAuras.cpp:2896). Moving: `APPLY_AREA_AURA_FRIEND/ENEMY/PARTY/RAID`(128/129/35/65) on an invisible trigger creature. Otherwise a Lua poll with `GetPlayersInRange`/`GetCreaturesInRange`. |
| BB-HELPER | AI helper creatures | `SpawnCreature`/`PerformIngameSpawn` temporary summons, Lua AI (`RegisterCreatureEvent` AIUPDATE, `MoveTo(id,x,y,z,genPath)` where `genPath=false` walks a straight line through walls, `MoveChase`/`MoveFollow`/`MoveRandom`/`MoveFleeing`, `AttackStart`, `CastSpell`/`CastCustomSpell`), `SetFaction`, `SetDisplayId`, `SetScale`, `SetEquipmentSlots`, `DespawnOrUnsummon`. New helper entries go in through the DB plus `.reload creature_template` (exists, cs_reload.cpp:97), callable from Lua `RunCommand`. |
| BB-POLL | Timers and sensors | `CreateLuaEvent`/`RegisterEvent`; position deltas (speed, direction, standing still), `Player:IsMoving`, `IsFalling` (catches jumps and knockbacks), `IsInWater`/`IsUnderWater`, `GetStandState` (sit/kneel), `IsWithinLoS`, `IsInFront`/`IsInBack`/`GetAngle`, `GetSelection`, `GetVictim`, `GetAttackers`, `GetThreatList`, `GetCreatureType`/`GetCreatureFamily`, `GetGameTime`/`os.time`, `IsGameEventActive`. |
| BB-FACTION | Sides and attitudes | `Unit:SetFaction` (creatures and players), `MOD_FACTION`(243) on players (sets faction, drops PLAYER_CONTROLLED), `FORCE_REACTION`(139). Forced reaction works both ways: creature to player and player to creature (Unit.cpp:7285-7297). |
| BB-MORPH | Shapes | `TRANSFORM`(56, misc = creature entry, so one spell row per shape), `MOD_SHAPESHIFT`(36), `MOD_SCALE`(61), `CLONE_CASTER`(247, copies the caster's display onto the aura owner and sets MIRROR_IMAGE), creature `SetDisplayId`. A shape cannot be picked at runtime on a player: misc is fixed per spell row and ALE has no misc setter. |
| BB-CC | Control and stat auras | stun 12, root 26, silence 27, pacify 25, pacify+silence 60, disarm 67/254/278, fear 7, confuse 5, charm 6, unattackable 93, decrease speed 33, damage done/taken % 79/87, healing % 118/136, scale 61, stealth 16, invisibility 18, MOD_POWER_COST_SCHOOL_PCT 72, MOD_HOT_PCT 259, MOD_HEALTH_REGEN_PERCENT 88, MOD_REGEN_DURING_COMBAT 116, PREVENT_REGENERATE_POWER 294, SPLIT_DAMAGE_PCT 81, SHARE_DAMAGE_PCT 300 (Unit.cpp:1257), SPELL_MAGNET 96, water walk 104, feather fall 105, fly 201, water breathing 82, ALLOW_ONLY_ABILITY 263, OVERRIDE_SPELLS 293 (existing OverrideSpellData rows only). |
| BB-IMMUNE | Immunities | SCHOOL_IMMUNITY 39, DAMAGE_IMMUNITY 40, MECHANIC_IMMUNITY 77, EFFECT_IMMUNITY 37, STATE_IMMUNITY 38, DISPEL_IMMUNITY 41, MECHANIC_DURATION_MOD 232. |
| BB-SEE | What each player sees (per viewer) | `MOD_INVISIBILITY`(18, misc = type) plus `MOD_INVISIBILITY_DETECT`(19, same type): only units holding the detect see or target the invisible unit. The server decides this. Phasing: `SetPhaseMask` or `PHASE`(261). |
| BB-OUTDOOR | Indoors or outdoors? | A spell with `SPELL_ATTR0_ONLY_OUTDOORS` fails indoors (Spell.cpp:5681), and such auras are removed when the player goes indoors (Player.cpp:5830). So a non-triggered test cast or a marker aura answers "is this unit outdoors". |
| BB-FALL | Fall damage | Environmental damage runs `DealDamage(self, self, SELF_DAMAGE)` (Player.cpp:808), so `PLAYER_EVENT_ON_DEAL_DAMAGE`(72) can scale it. |
| BB-GO | Objects | `SummonGameObject`, `SetGoState`, `UseDoorOrButton`, `Despawn`, `GAMEOBJECT_EVENT_ON_USE` (per entry). The client has GameObject colliders (go_anim.rs:289-297), so spawned walls and platforms block or carry the player. Server pathing for creatures ignores them. |
| BB-SPELLDATA | Live spell tweaks | `GetSpellInfo(id)` setters (recovery time, attributes, mana cost, school mask, dispel...) change a spell for every caster. `ADD_PCT_MODIFIER`(108) with an all-ones class mask needs one row per class family for range or cooldown spellmods. |
| BB-MSG | Show text to the player | `SendBroadcastMessage`, `SendAreaTriggerMessage`, `SendNotification`, creature `SendUnitSay/Yell/Whisper`, `Player:Say/Yell`. `SendAddonMessage` feeds a small client widget the way `RWROW` does today. Aura stack counts on the aura bar can act as a meter with no client work. |
| C-MIRROR | Client piece (one, reused by many K entries) | `CLONE_CASTER` sets `UNIT_FLAG2_MIRROR_IMAGE`; the client must then request and render `SMSG_MIRRORIMAGE_DATA` (race, skin, gear) for a creature. There are no references to it in `crates/`, so today a copy of a player shows as the bare race model. Reusing the player gear renderer for a creature makes it medium-small. |
| C-LANG | Client piece | `COMPREHEND_LANGUAGE`(244) sets `UNIT_FLAG2_COMPREHEND_LANG`, but `ui_chat/language.rs` never checks it. The fix is to treat the flag as fluency 300. |
| C-FX | Client piece | A screen tint or overlay, unit alpha or tint, hiding names or nameplates, greying action buttons, or ignoring the jump key while a given aura id is on a unit. Each is driven by aura ids the client already receives. |

Client facts that change verdicts. Possession (`MOD_POSSESS`, aura 2) is already supported by the client: `player/embody.rs` keeps the possessed body as the active mover. Far sight (`view_subject.rs`) and vehicle seats (`WrathVehicleSeats`, `SMSG_PLAYER_VEHICLE_DATA` in protocol-wrath) are also handled.

## F. Mind and social

| ID | Effect | Verdict | How (aura/effect ids, hooks, methods, client piece) or why not | Simplified version (SIMPLIFY only) |
|---|---|---|---|---|
| F1 ★ | Two-Coloured Hat | GO | BB-POLL: enemies near or attacking the bearer (`GetAttackers`, `GetUnfriendlyUnitsInRange`) are split by side with `IsInFront`/`GetAngle` against the bearer's facing. Each half gets an existing red or blue glow aura (cloned dummy aura). One half gets `SetFaction` to a template hostile to the other, then `AttackStart`/`AddThreat` across halves. Ward: MECHANIC_IMMUNITY(77) confuse and charm. Optional per-viewer look in PvP through BB-SEE (two overlay helpers, each visible only to one side). | |
| F2 | Satire Blisters | GO | BB-EMOTE: mocking emote ids (RUDE, LAUGH, TAUNT, POINT...) whose target guid is the bearer and whose emoter is hostile lead to `CastCustomSpell` blister damage on the bearer. Ward: friendly emotes lead to `DealHeal`. Only players emote. | |
| F3 | Yuki-onna's Secret | GO | SCHOOL_IMMUNITY(39) frost on the bearer. BB-CHAT: any line from the bearer removes the aura and casts a frost-nova-style AoE. | |
| F4 ★ | Susto | GO | On fear (BB-TRACK, mechanic fear) or on the brew: BB-HELPER wisp spawned nearby (`MoveRandom`) plus listless debuff (33 + 79 negative). BB-POLL: within 2 yd of the wisp, despawn it and remove the debuff. Ward: MECHANIC_DURATION_MOD(232) fear -50%. | |
| F5 | Lotus Forgetting | GO | BB-CAST: `SPELL_EVENT_ON_PREPARE` on Hearthstone (8690) and the teleport/portal spell ids calls `spell:Cancel()`. MECHANIC_IMMUNITY(77) fear. | |
| F6 | Borrowed Allegiance | GO | BB-DMG (attacker = bearer) gives the victim; `SetFaction(victim:GetFaction())` on the bearer (creature, or player through `Unit:SetFaction`, restored with `SetFactionForRace`). Ward: aura check skips the swap. | |
| F7 | Forgotten Side | GO | Players: `MOD_FACTION`(243) misc 35 (friendly to all). Creatures: `SetFaction(35)`. Either way it cannot attack or be attacked. | |
| F8 | Forgotten Toy | GO+C | `MOD_CHARM`(6) cast by the brewer (stock charm; the client has pet UI). Ward: MECHANIC_IMMUNITY charm. Client C-FX: hide a party member carrying the aura from party frames. | |
| F9 | Changeling Swap | GO+C | Target hidden with `SetPhaseMask` to a private phase plus root and pacify. BB-HELPER double with the brewer's faction and the target's look: creature targets use `SetDisplayId`; player targets get `CLONE_CASTER`(247) cast by the target on the double. On end: despawn and restore the phase. Client C-MIRROR so player doubles wear the target's gear. Ward: aura check. | |
| F10 | Angel Fall | SIMPLIFY | A true swap between players is not possible. A player's look can only change through TRANSFORM to a creature entry, and no creature entry carries another player's face and gear. | Everyone in the area takes one random creature shape drawn from the creatures present: creatures with `SetDisplayId`, players with TRANSFORM(56) rows prepared for those shapes. Client C-FX hides names and nameplates of units with the aura. GO+C. |
| F11 | Common Tongue | SIMPLIFY | Lie flagging needs a truth model; there is none. | Understand every language: `COMPREHEND_LANGUAGE`(244) plus client C-LANG. GO+C. |
| F12 ★ | Word-Spirit | GO | BB-CHAT keyword table on the bearer's lines ("I'm fine" leads to `DealHeal` self, "I'm doomed" to `DealDamage` self), with a per-phrase cooldown. | |
| F13 ★ | Forbidden Words | GO | BB-CHAT on every chat type: a word list plus the brewer's name lead to `CastCustomSpell` heart-squeeze (stun + damage); the line can also be blocked. Ward: aura check. | |
| F14 | Deepest Fear | GO | Root(26) + silence(27); silence does not block chat. BB-CHAT: a line containing a fear keyword ("fear", "afraid", "scared") removes both. | |
| F15 | Recited Verse | GO | BB-CHAT keywords lead to `CastSpell` on `player:GetSelection()` or self (light, knockback(98) wind, silence). Ward: aura check on the target. | |
| F16 | Summoned by Verse | GO | BB-CHAT (SAY) spawns a timed BB-HELPER ally with the player's faction; `SetMaxHealth`/`SetLevel` scale with `#msg`; `AttackStart(player:GetVictim())`. | |
| F17 | Backward Name | GO | BB-CHAT: `msg:lower() == player:GetName():reverse():lower()` leads to `RemoveAura`. No client needed. | |
| F18 | True-Name Seal | GO | BB-LETHAL on the sealed unit. The clue is the scrambled name, sent with BB-MSG or as the creature's own `SendUnitSay`; `SetName` does not reach clients, which show the cached template name. BB-CHAT: anyone in range typing the true name removes the seal. | |
| F19 | Garbled Tongue | GO | BB-CHAT returns the rewritten message (slur, reverse, cipher), so everyone sees it scrambled with no client work. | |
| F20 | Verse Tongue | SIMPLIFY | Turning free text into rhyme or haiku needs a language model. | BB-CHAT rewrites the line into three "/"-split lines and appends a rhyming tag from a word table. GO. |
| F21 | Barbed Tongue | GO | Timer: `player:Yell(insult)` plus a nearby-allies damage-done debuff (79 negative, area aura friend 128 or CastSpell on friends in range). | |
| F22 | Voice Thief | GO | BB-CHAT/GROUP_CHAT stores party lines. Zone creatures speak them through `SendUnitSay`; the chat packet carries the speaker name, so `SetName(memberName)` first works for chat. They `MoveRandom` or `MoveTo` away to lure. | |
| F23 | Rust Voice | GO | BB-CHAT: speaker inside the zone (distance to the trigger) gets a rust/slow area cast around them. | |
| F24 | Wordless Shield | GO | BB-CHAT blocks the bearer's lines. Emotes cannot be blocked by hook; `Player:Mute(sec)` covers them but is an account mute (note). BB-DMG: damage to allies in range is reduced and the amount banks into a Lua absorb pool on the bearer. | |
| F25 | Comic Relief | GO | BB-EMOTE (LAUGH, JOKE, SILLY, CHICKEN, DANCE) refreshes a window; BB-DMG returns 1 while the window is open; the window lapsing removes the aura. | |
| F26 | Applause Power | GO | BB-EMOTE CHEER/APPLAUD/PRAY targeting the bearer raises `SetStackAmount` on a damage aura; a timer decays it. | |
| F27 | Small God | GO | BB-POLL counts players with `GetSelection()==bearer`, creatures with `GetVictim()==bearer`, and units with `IsInFront` + `IsWithinLoS`, then sets stacks. Ward: inverse stacks near the ward holder. | |
| F28 | Witnessed | GO | BB-POLL counts units in range with LOS facing the bearer; `SetStackAmount` on 79 negative (spells). Ward: inverse. | |
| F29 | Muscle Mystery | GO | BB-EMOTE FLEX while `IsMoving()==false` gives a random boon: nearest trap GO `Despawn`, nearest door `UseDoorOrButton`, or flag next hit (BB-DMG bonus). | |
| F30 | Sanity Leak | GO | Lua meter per unit near the target, shown as aura stacks. At 0: players get AoE-charm by a hostile trigger (6) or `MOD_FACTION`(243) hostile; creatures get `SetFaction` + `AttackStart` on their own side. A nicer HUD meter is optional C-FX. | |
| F31 | Madness Field | GO+C | BB-HELPER phantom decoys spawned per enemy (display picked by enemy type) that `CastSpell` MOD_TAUNT(11) on their enemy. Client C-FX: fever screen tint/overlay while inside. Ward: aura skips taunt and tint. | |
| F32 | Haunted Smoke | GO | Deaths in the zone (`PLAYER_EVENT_ON_KILL_CREATURE`, BB-LETHAL detection) record a mood. The smoke trigger applies rage (79+ and taunt), fear (7) or grief (33) to units passing through. | |
| F33 | Itcher | GO | Zone tick, per-unit roll: rage (creatures `SetFaction(14)` + `AttackStart` nearest; players AoE charm 6 by a hostile trigger), panic fear(7), gloom 88 -100 + 294, nosebleed periodic damage(3). Ward: aura skip. | |
| F34 | Creeping Dread | GO | On apply: `RemoveAura` on a list of contentment auras. Timer: no joyful aura by T leads to despair. Ward: aura check. | |
| F35 | Dread Gauge | GO | BB-PROC crit taken plus BB-DMG fill a Lua meter shown as stacks; full meter rolls an affliction or virtue aura. | |
| F36 | Rage Meter | GO | BB-PROC own miss/dodge/parry, BB-DMG hits taken, BB-EMOTE RUDE at the bearer fill the meter; 100% applies the power aura. | |
| F37 | Orsted's Revulsion | SIMPLIFY | No hook or aura changes vendor prices. | `FORCE_REACTION`(139) hostile for town, guard and beast factions (vendors refuse, guards and beasts attack); BB-POLL makes nearby hostiles sometimes `MoveFleeing` or cast fear on themselves. Ward: `FORCE_REACTION` friendly. GO. |
| F38 | Witch's Scent | GO | `MOD_TOTAL_THREAT`(103) high plus `MOD_DETECTED_RANGE`(152) positive, with a BB-POLL `AddThreat` sweep in a wide radius. `FORCE_REACTION`(139) friendly to Scourge and cult factions. Ward: aura skips the sweep. | |
| F39 | Beast Calling | GO | BB-POLL: `GetCreatureType()==1` (beast) in range gets `SetFaction` to the player's, `MoveFollow`, and `AttackStart` on the bearer's attackers. BB-DMG: the bearer hitting a called beast reverts all of them. | |
| F40 | Haint-Speaker | GO | BB-POLL: undead (`GetCreatureType()==6`) in radius get `ClearThreat`/`AttackStop` plus knockback(98) or `MoveFleeing` out of radius. BB-EMOTE: a "stand aside" emote at an undead makes it `MoveTo` away. Ward: `AddThreat` sweep. | |
| F41 | Spirit Bargain | GO | BB-HELPER spirits with a Lua mood value; they act only after the right BB-EMOTE or BB-CHAT phrase, with odds weighted by mood. | |
| F42 | Against Conscience | SIMPLIFY | The server cannot steer a player's choices. | Targeting the bearer (BB-POLL `GetSelection`) applies a role-flip debuff: `HasHealSpec` players have their heals on others cut and turned into self-damage through BB-HEAL; `HasTankSpec` players get MOD_THREAT(10) -100% and 79 negative. Creature attackers get MOD_DETAUNT(221). GO. |
| F43 | Divine Punishment | GO | BB-POLL: creatures whose threat list holds the bearer (`GetThreatList`/`GetThreat`) and that the bearer faces with LOS get stun and damage scaled by threat. Players count as hostile when they damaged the bearer recently (BB-DMG). | |
| F44 | Paranoia | GO | BB-HEAL returns 0 when the healer is not the target. BB-TRACK: positive auras (`IsPositive`) from other casters get `aura:Remove()`. Ward: heal multiplier. | |
| F45 | Background Extra | GO | `MOD_TOTAL_THREAT`(103) negative and `MOD_DETECTED_RANGE`(152) negative; BB-POLL `ClearThreat` on creatures for the bearer. `PLAYER_EVENT_ON_DAMAGE`/`_ON_HEAL` by the bearer ends it. Ward: 103 positive. | |
| F46 | Hidden Mana | GO+C | Creature attitude: BB-POLL compares levels and uses `AddThreat` (weak creatures) or `ClearThreat` (strong creatures). Client C-FX: nearby clients get an addon message telling them to show the unit at a fake level and health on frames and nameplates. | |
| F47 | Two-Mouth Herb | GO | BB-TRACK food/drink aura applies (`GetSpellSpecific`) on the two linked players; timestamps within 2 s give both a big buff, otherwise both get sick. | |
| F48 | Ravenous Hunger | GO | Timer: no food/drink aura means damage. Nearby creatures get `AttackStop`, `MoveTo` the nearest dead creature, then `EmoteState` eat. Ward: BB-HEAL doubles regen while eating. | |
| F49 | Guide's Lantern | GO | `PLAYER_EVENT_ON_DAMAGE` on undead or ghost creatures leads to a visual cast + `DespawnOrUnsummon` (optional `KilledMonsterCredit`). | |

## G. Time and fate

| ID | Effect | Verdict | How (aura/effect ids, hooks, methods, client piece) or why not | Simplified version (SIMPLIFY only) |
|---|---|---|---|---|
| G1 ★ | Time Fault | GO | `_MODIFY_PERIODIC_DAMAGE_AURAS_TICK`(68/9) returns 0 and calls `DealHeal(target, amt)`. `_MODIFY_HEAL_RECEIVED`(71/12), with `spellInfo:HasAura(8)` (periodic heal), returns 0 and calls `DealDamage`. Applies inside the zone or for aura holders. Ward: aura skip. A 0 tick still shows in the log (cosmetic). | |
| G2 ★ | Timeless | SIMPLIFY | Cooldowns cannot be frozen: ALE has only `ResetSpellCooldown`/`GetSpellCooldownDelay`, and no cooldown setter exists. Tick timers cannot be paused either. | Durations hold (BB-TRACK + `SetDuration` refresh every 200 ms), periodic ticks are nulled while frozen through the 68/9 and 71/12 hooks (so effects resume later), and the unit is stunned. Sleep version: stun until BB-DMG sees a hit above X. Cooldowns keep running. GO. |
| G3 ★ | Ripening | GO | BB-TRACK lists the auras. Buffs and debuffs get `aura:Remove()`. DoTs and HoTs deal remaining ticks (duration / `GetEffectAmplitude`) times the per-tick amount cached from the 68/71 hooks (`GetEffectBasePoints` if nothing has ticked yet) through `DealDamage`/`DealHeal`, then are removed. | |
| G4 | Encystment | SIMPLIFY | Pausing all timers runs into G2's limits (cooldowns). | Stone shell: stun(12) + SCHOOL_IMMUNITY(39) all schools + unattackable(93) + TRANSFORM(56) to a rock display; aura timers held as in G2. Ward: MECHANIC_IMMUNITY banish and stun. GO. |
| G5 | Unchanging | SIMPLIFY | Expiry and dispel cannot be prevented generically; ALE cannot veto aura removal. | Immune to damage (39 all schools), healing (118 -100) and new effects (BB-TRACK removes new auras); existing effects run on. Ends when the keeper dies (death hooks). GO. |
| G6 ★ | Stopped Clock | SIMPLIFY | Projectiles already in flight cannot be stopped; nothing can reach a missile mid-flight. | Every unit in range except the bearer is stunned(12) with a frozen-time visual (area aura enemy+friend, BB-POLL excludes the bearer). Spells that land on frozen units deal 0 until the freeze ends (BB-DMG). GO. |
| G7 | Digitalis Pulse | GO | Per-aura counter in the 68/9 and 71/12 tick hooks: odd ticks return 0, even ticks return twice the amount. Same total, half the cadence. | |
| G8 | Dawdle | SIMPLIFY | Delaying the player's own inputs needs client input interception; instant casts cannot be postponed server-side without re-casting them as triggered spells, which skip cost and cooldown. | Random hesitations: `PLAYER_EVENT_ON_SPELL_CAST` sometimes applies a 1 s pacify+silence(60) "stall"; MOD_CASTING_SPEED_NOT_STACK(65) negative. GO. |
| G9 | Clockwork Limit | GO | `PLAYER_EVENT_ON_SPELL_CAST` counter per zone; every 12th cast stuns everyone in the zone for 1 s and stacks a buff on creatures. Note: creature casts are not counted (no generic creature cast hook). | |
| G10 | Overtime | GO | `PLAYER_EVENT_ON_ENTER_COMBAT` timestamp, or `GetGameTime()` dusk; a timer raises stacks to full after 60 s. | |
| G11 | Planetary Hour | GO | `os.date` hour and weekday plus `IsGameEventActive` (holidays) feed `CastCustomSpell` base points. | |
| G12 | Paradox Unmake | GO | Last spell recorded in `PLAYER_EVENT_ON_SPELL_CAST` (id plus `GetPowerCost`); last damage recorded through BB-DMG. A 50/50 roll then either refunds (`ModifyPower` + `ResetSpellCooldown`) or `DealHeal`s the last damage. The spell's effects are not undone. Player targets only for the refund branch. | |
| G13 ★ | Tarot Spread | GO+C | Server draws 3 forceable events from a table (lightning `CastSpell`, stun "stumble", heal "fortune", one-charge MOD_CRIT_PCT(290)+100 "next blow true"), announces them (BB-MSG), and fires them on timers. Client C-FX card strip via addon message; text works without it. | |
| G14 | Riddle Prophecy | GO | Fixed riddle pool, each mapped to a checkable condition (`IsInWater`, kill a beast, stand still, face north). Hooks or BB-POLL check the condition and grant a buff. Sent by whisper. | |
| G15 | Envious Eye | GO | BB-PROC own crit, `PLAYER_EVENT_ON_KILL_CREATURE`, BB-TRACK new positive aura each lead to a sting. Ward: the next harmful aura is removed by BB-TRACK, consuming the charm. | |
| G16 | Coincidence Road | GO | Timer, random table: enemy 1 s stun; nearby trap fires (`CastSpellAoF` with the trap's spell from `gameobject_template` via `WorldDBQuery`); door `UseDoorOrButton`; coin `ModifyMoney` or a GO. Ward: aura skip. | |
| G17 | Pursuer's Calamity | GO | BB-POLL: hostile units whose distance to the bearer shrinks, or that attack it, get mishaps (stun, debris damage from a trigger above, MOD_SPELL_HIT_CHANCE(55) negative). | |
| G18 | Invited Ruin | GO | BB-PROC on the bearer, TAKEN melee/ranged/spell with HitMask MISS, DODGE or PARRY; the marker spell hits the attacker (the proc actor). | |
| G19 ★ | Collateral Luck | GO | BB-DMG: victim is the bearer and the roll succeeds, so return 0 and `attacker:DealDamage(randomFriendWithin8yd, amt)`. BB-PROC crit-taken raises the odds. Ward: excluded from friend selection. | |
| G20 | Luck Thief | SIMPLIFY | A crit cannot be taken away after it is rolled: procs fire after the damage. | Paired chance auras: the target gets MOD_CRIT_PCT(290), 57 and MOD_DODGE_PERCENT(49) negative, the brewer the same values positive. GO. |
| G21 | Coinflip Fate | SIMPLIFY | The outcome roll cannot be re-rolled; no hook exists. | Odds shifted against the unit with BB-CHANCE (own crit and dodge down, attackers' crit up) and extra durability loss (`DurabilityPointsLossAll`). Ward: the reverse. GO. |
| G22 | Coin Fate | GO | BB-CHANCE: own hit -50 (54, 55) and crit +100 (290, 57); attackers 184/186 -50 and 187/197 +100. Note: dodge, parry and block still occur between. | |
| G23 | Probability Lean | GO | Own crit +X (290, 57); an area aura gives nearby enemies crit +X. "Better procs" is read as crit and dodge chance. | |
| G24 | Fixed Outcome | SIMPLIFY | The damage roll range is not reachable from Lua. | Never crits (290 and 57 at -100) and +X% damage and healing (79, 136) standing in for a max roll. GO. |
| G25 | Possible Blade | GO | `_MODIFY_MELEE_DAMAGE`(69/10) on the bearer's swings adds `DealDamage` extra instances ("crit" 2x frac and "glance" 0.7x frac). Ward: 187 -100 (crit). | |
| G26 | Inevitable | GO | BB-PROC records the last outcome; the next attack gets a one-shot aura (crit 290 +100, dodge 49 +100, or hit 54 -100), removed by BB-DMG or BB-PROC on the next swing. | |
| G27 | Banked Miracles | GO | BB-PROC dodge and crit add stacks; BB-LETHAL consumes N stacks to survive at 1 hp. | |
| G28 | Slot Weapon | GO | `PLAYER_EVENT_ON_ENTER_COMBAT` or BB-DMG hit rolls 1 of 9 bonus auras (consumed on use); the jackpot gives a big regen + BB-LETHAL window. | |
| G29 | The Collector | GO | Wager announced (BB-MSG) and tracked (BB-PROC hit/miss, BB-DMG). On a loss a BB-HELPER collector spawns and takes a positive aura (BB-TRACK `Remove`), a consumable (`RemoveItem`) or coin (`ModifyMoney`). | |
| G30 | Probability Debt | GO | `PLAYER_EVENT_ON_SPELL_CAST` counter; over the limit, a random backlash: lightning `CastSpell` on self, `NearTeleport` to a random point, or AoE. | |
| G31 | Visitation Curse | GO | BB-POLL anchor distance; time spent near it scales hazards spawned near the other players (`SummonGameObject` traps, damaging trigger creatures). | |
| G32 | Corpse Candle | GO | BB-HELPER light walks (`MoveTo`) to a random ground spot; if the target is within 2 yd of the spot before the end, huge damage. Ward: heal instead. | |
| G33 | True-Named | GO | BB-POLL toggles the brewer's 54/55 +100, 269 and 251 (enemy dodge) only while `GetVictim()` or `GetSelection()` is the named target. BB-PROC crit taken from the target flips the edge. | |

## H. Rules and conditions

| ID | Effect | Verdict | How (aura/effect ids, hooks, methods, client piece) or why not | Simplified version (SIMPLIFY only) |
|---|---|---|---|---|
| H1 | Geas | GO | Taboo shown with BB-MSG. Checks: backward motion (BB-POLL displacement against `GetO()`), repeated spell id (`PLAYER_EVENT_ON_SPELL_CAST`), hitting someone other than the last attacker (BB-DMG), fire school (`GetSchoolMask`). A breach deals damage or locks a spell (BB-CAST runtime ON_PREPARE + `Cancel`). Greying the button is optional C-FX. | |
| H2 ★ | Sworn Motto | GO | Vow picked by BB-CHAT phrase or item gossip. Breaks: retreat (distance to `GetVictim` rising while moving), block (BB-PROC TAKEN HitMask BLOCK), heal (`PLAYER_EVENT_ON_HEAL`). Buff while kept, stun on a break. | |
| H3 | Book of Ritual | GO | Three ids from `player:GetSpells()` shown (BB-MSG); `PLAYER_EVENT_ON_SPELL_CAST` checks the sequence: stacks, or a daze on error. | |
| H4 ★ | Arbiter's Law | GO | Zone trigger with a random law. Fire: `PLAYER_EVENT_ON_SPELL_CAST` school, plus creature spell damage via 11 and its spellInfo. Running: BB-POLL speed above walk. Healing: BB-HEAL. Breakers are punished. Ward: aura skip. | |
| H5 ★ | Courtroom | GO | Crimes logged from `PLAYER_EVENT_ON_KILL_CREATURE` (non-hostile victim) and `PLAYER_EVENT_ON_LOOT_ITEM/LOOT_MONEY`. A judge BB-HELPER speaks the verdict; guilty locks an ability (BB-CAST); a repeat offence spawns an executioner. Ward: lock skip. | |
| H6 ★ | Commandments | GO | Statue helpers `SendUnitYell` a demand; within the window BB-EMOTE must match the emote id, otherwise punishment. | |
| H7 ★ | Scenario Clause | GO | Task plus timer (BB-MSG); checks through `PLAYER_EVENT_ON_KILL_CREATURE` and BB-POLL `IsMoving`; failure punishes everyone in the zone. | |
| H8 | Penalty Quest | GO | Goal tracked through hooks; on failure `Teleport` to an arena spot (existing location, or a private `SetPhaseMask`) with helper waves. | |
| H9 | First Blow Law | GO | BB-DMG inside the zone: the first attacker is flagged (players `SetFFA(true)`, creatures `SetFaction(14)`); damage to unflagged retaliators from unflagged sources is zeroed. | |
| H10 | Majority Rule | GO | BB-POLL counts sides (`GetTeam`, hostility to the brewer) and sets buff or debuff stacks. Ward: excluded from the count. | |
| H11 | Law Domain | GO | Zone area aura `MOD_POWER_COST_SCHOOL_PCT`(72), misc = every school except the brewer's, +100. | |
| H12 ★ | Three-Thought Limit | GO | BB-TRACK: a 4th non-passive aura removes the oldest. Ward: `DISPEL_IMMUNITY`(41) plus push-out skip. Note: the tracker must run from login. | |
| H13 | Folded in Fear | GO | Tells: `HealthBelowPct(30)` in BB-DMG, flight (BB-POLL moving away from the attacker), a defensive list in `PLAYER_EVENT_ON_SPELL_CAST`. Then paper-slip TRANSFORM(56) + stun(12) + 39 all + 93 for a few seconds. Ward: tells ignored. | |
| H14 | Answer Missile | GO | Yes/no via player gossip (`GossipMenuAddItem`/`GossipSendMenu`, `RegisterPlayerGossipEvent`; the client has ui_gossip). Contradicting actions (BB-DMG, BB-POLL) add missile stacks or orbiting helpers that strike at N. | |
| H15 | Life or Death | GO | Question via gossip or message; fear signs as in H13 lead to `MOD_INCREASE_HEALTH_PERCENT`(133) negative on the target and positive on the bearer (`CastCustomSpell` with exact base points). | |
| H16 | Three Truths Lock | GO | Curse spell with dispel type none (undispellable). Facts = gossip with 3 spawned helper NPCs or GOs, stored as Lua flags; gossip on the cursed unit's helper removes it once all flags are set. | |
| H17 | Bound Hex | GO | Dispel type none; caster death (`PLAYER_EVENT_ON_KILLED_BY_CREATURE`/`ON_KILL_PLAYER`, creature death via BB-LETHAL detection) removes the hex from all its targets. Ward: a dispel-spell cast on the ward holder (`PLAYER_EVENT_ON_SPELL_CAST`) leads to `Kill` on the curse's caster. | |
| H18 | Quiz Rule | GO | Seven school auras; `PLAYER_EVENT_ON_SPELL_CAST` and creature spell damage (11 with its spellInfo) near the bearer remove the matching one. | |
| H19 | Sage Range | GO | BB-POLL distance to the chosen ally toggles pacify+silence(60). | |
| H20 ★ | Acting Digestion | GO | Role actions scored by hooks (Hunter: BB-DMG; Spectator: stealthed (`HasAura`) and no enemy LOS) and shown as stacks; off-role actions fill a meter whose top is confuse(5) or AoE charm. | |
| H21 | Storybook Roles | GO | Roles assigned in the cloud and announced; role labels via `Group:SetTargetIcon` or a TRANSFORM. BB-DMG checks role pairings (Wolf hits Grandmother, Hunter hits Wolf) and pays out stacks. | |
| H22 | Self-Belief | GO | BB-POLL: the victim is stronger (`GetLevel`/`GetMaxHealth`), the bearer stands between an ally and an enemy (geometry), retreat as in H2. Stacks up or down. | |
| H23 | Solitary Vigil | GO | BB-POLL nearest ally (`GetFriendlyUnitsInRange`) sets stacks. Ward: inverse. | |
| H24 | Kappa's Dish | GO | Spill triggers: `IsFalling` (jump or knockback) via BB-POLL, BOW via BB-EMOTE. | |
| H25 | Vain Fox | GO | Face showing: `HasFlag(PLAYER_FLAGS, HIDE_HELM)` or an empty head slot (`GetEquippedItemBySlot(0)`); the next BB-DMG swing adds a fox-bite `CastSpell`. | |
| H26 | Food Honor | GO | BOW/PRAY BB-EMOTE then `GetStandState` sitting before the food aura applies (BB-TRACK); otherwise the food aura is swapped for "spoiled". | |
| H27 ★ | Unstained | GO | `HasAura` over the list of brew aura ids toggles MOD_DAMAGE_PERCENT_TAKEN(87) negative. | |
| H28 | Stillness Armor | GO | BB-POLL `IsMoving` plus the last-action time (`PLAYER_EVENT_ON_SPELL_CAST`, BB-DMG) toggle 39 all schools or 87 -90. Ward: 87 +100 while still. | |
| H29 ★ | Fastest Thing Dies | GO | BB-POLL speed of every unit in the zone; a BB-HELPER apparition `MoveChase`/`AttackStart`s the fastest. Ward: considers enemies only. | |
| H30 ★ | Framed | GO | BB-POLL still for 3 s leads to stun(12) with a frozen visual and the TAKE_DAMAGE aura interrupt flag (struck ends it). Ward: aura skip. A painted 2D look would be optional client work. | |
| H31 | The Silence | GO+C | BB-POLL idle units get stacking damage; client C-FX unit alpha by stack count. Ward: each action gives a brief absorb (69). | |
| H32 | Heartbeat Drum | GO | `PLAYER_EVENT_ON_SPELL_CAST` interval check toggles a periodic heal(8) while the rhythm holds. | |
| H33 | On the Beat | GO | Server beat clock with `PlayDirectSound` each beat; BB-DMG zeroes the bearer's hits outside the window. | |
| H34 | Endless Rave | GO | Lua averages power across the allies each tick (`SetPower`/`ModifyPower`), plus energize(24). Off-beat movement is stopped with `SetRooted` on off-beats, timed to the `PlayDirectSound` beat. Ward: excluded. Note: root toggling looks choppy. | |
| H35 | Constellation Order | GO | Star marks shown as visual auras or target icons; BB-DMG zeroes hits on any star but the next; BB-POLL closing on the wrong star leads to knockback(98). | |
| H36 | Color Tag | GO | Colour-mark visual auras; BB-DMG zeroes damage to unmarked units. "Wearing" a colour is read as the mark (gear colour is not readable). | |
| H37 | High Ground Tag | GO | BB-DMG compares attacker and victim `GetZ()` and scales. | |
| H38 | Thousand Dreamers | GO | BB-POLL counts allies within 30 yd with `HasAura(same)` and sets the tier. | |
| H39 | Many Gods' Prayer | GO | `PLAYER_EVENT_ON_SPELL_CAST` `GetSchoolMask`: stacks, a repeat wipes them, all schools give a burst then exhaustion. | |
| H40 | First Attempt | GO | First use per id (BB-CAST ON_PREPARE for the player's `GetSpells()`) adds a one-cast 54/55 +100 and 290/57 +100 aura. BB-DMG scales repeats down. A random `Cancel` on repeats is the fizzle (at cast start, not at the end). | |
| H41 | Curiosity Feed | GO | `PLAYER_EVENT_ON_SPELL_CAST` with a positive self spell (`IsPositive`) stacks a buff on enemies in range. | |
| H42 | Progress Seal | GO | BB-TRACK removes new positive auras and resets stacks (`SetStackAmount`) on growth; PREVENT_REGENERATE_POWER(294) stops ramp resources. | |
| H43 | Ink Glyph | GO | Buff; `_MODIFY_MELEE_DAMAGE` (or BB-DMG with a physical school) on the bearer removes it. | |
| H44 | Battle-Cry Key | GO | BB-CHAT SAY/YELL contains the word, so the 60 s aura is applied. | |
| H45 | Underdog Banner | GO | BB-POLL: allies near the bearer, compared with their `GetVictim()` by level and health, get stacks. | |
| H46 | Author's Note | GO | Zone creatures of the chosen `GetCreatureType()` get 87 with misc = the chosen school mask, +X. Ward: aura skip. | |

## I. Transformation and body

| ID | Effect | Verdict | How (aura/effect ids, hooks, methods, client piece) or why not | Simplified version (SIMPLIFY only) |
|---|---|---|---|---|
| I1 | Swollen Toe | SIMPLIFY | One ballooning foot is per-bone model editing (owner NO list). | Heavy-footed: speed(33) down; BB-POLL while `IsMoving` casts a small thump stagger (daze) around the unit every second. GO. |
| I2 | Otter's Forgetting | GO+C | TRANSFORM(56) to a beast + stat auras; every 10 s one spell is locked (BB-CAST ON_PREPARE `Cancel`); leaving early clears the locks. Client C-FX greys the locked buttons. | |
| I3 | Devolution | GO | Stacks: lock the strongest spell (BB-CAST), then armor down (`MOD_BASE_RESISTANCE_PCT`(142) -100 physical), then TRANSFORM to an ooze. Ward: 77 polymorph + lock skip. | |
| I4 | Moly Root | GO | MECHANIC_IMMUNITY(77) polymorph; BB-TRACK: any transform or shapeshift aura (`HasAura(56/36)` in the spellInfo) from another caster is removed and `AddAura`ed onto that caster. | |
| I5 | Wolfsbane | GO | BB-TRACK removes MOD_SHAPESHIFT(36) and TRANSFORM(56) auras on apply and at cast time. | |
| I6 | Moonturn | GO | `GetGameTime()` night leads to TRANSFORM to a beast + night stats; dawn removes it. Ward: 77 polymorph + BB-TRACK. | |
| I7 | Solve et Coagula | GO | TRANSFORM to an existing water/ooze display + DAMAGE_IMMUNITY(40) physical + pacify(25); removal casts the reform burst. Ward: aura skip. | |
| I8 | Rokurokubi | SIMPLIFY | A stretched neck is model editing; WoW has no hit locations ("head"). | Long reach: `SetFloatValue(UNIT_FIELD_COMBATREACH)` raised (the client's melee range check must honour it; verify) + attackers' crit chance up (187). GO. |
| I9 | Adze Firefly | GO | TRANSFORM to a firefly/wisp display + scale(61) small + fly(201) or hover; the TAKE_DAMAGE interrupt flag ends it and the remove hook stuns. | |
| I10 | Halved | GO+C | Hops: BB-POLL alternating `SetRooted`. Client C-FX disables half of the action bar while the aura is up; the server does not know button layout. | |
| I11 | Knowing Fog | GO+C | TRANSFORM to a cloud display + area aura enemy(129) with periodic damage(3). Enemy cooldowns (`GetSpellCooldownDelay`, `GetCreatureSpellCooldownDelay`) are sent to the party by addon message; client C-FX panel. Buffs are already visible stock. | |
| I12 | Night Head | SIMPLIFY | A detaching head is model editing. | A BB-HELPER flying skull (existing display) bites the target while the unit is rooted. If the body is moved (knockback or teleport seen by BB-POLL) or hit by a salt item spell, the skull is lost and a debuff applies. GO. |
| I13 | Doorway Beast | GO | Doorway = indoor/outdoor transition (BB-OUTDOOR marker aura removed or re-applied), `PLAYER_EVENT_ON_UPDATE_AREA`, or a teleport (position jump, `ON_MAP_CHANGE`). Then a random TRANSFORM + temporary `LearnSpell`/`RemoveSpell` animal abilities. | |
| I14 | Beard Bloom | SIMPLIFY | Growing hair is model editing. | Growth stacks: cast speed down(65), client C-FX vignette that closes in by stacks, and enemy melee hits root briefly (BB-PROC TAKEN melee). GO+C. |
| I15 | Throwable Arm | SIMPLIFY | A missing arm is model editing. | Throw a club (existing throw visual) that disarms the main hand(67) and drops a club GO; `GAMEOBJECT_EVENT_ON_USE` on pickup removes the disarm. GO. |
| I16 | Shape Warp | GO | A random shape from TRANSFORM(56) rows prepared per shape (re-rolled by timer), random MOD_STAT(29) +/-, and the creature's basic attack granted with temporary `LearnSpell`. Ward: 77 polymorph + rebound as I4. | |
| I17 | Age Shift | GO | Aura-only: young = scale(61) down, speed(31) up, 79 negative; old = 61, 33, MOD_INCREASE_HEALTH_PERCENT(133) negative, MOD_INCREASE_ENERGY_PERCENT(132) mana up. Pool through BB-ZONE. | |
| I18 | Unzipped | SIMPLIFY | Splitting a body into segments is model editing. | Big dodge (49 +, 184/186 negative) + silence(27), with TRANSFORM to an existing segmented creature display (worm or centipede). GO. |
| I19 ★ | Gilded Curse | GO | Stages by timer: slow(33), then root(26), then stun(12) with an existing petrify/statue visual; a death hook drops coin (`ModifyMoney` to the killer or a coin GO). Ward: armor up + 33. A gold body tint would be optional C-FX. | |
| I20 | Spreading Stone | GO | Stacks: slow, then statue. Allies "scrape" by using a crust GO spawned at the unit (`GAMEOBJECT_EVENT_ON_USE`). Nature or shadow damage on it (BB-DMG school) reverses stacks. Ward: 77 + immunity to 33. | |
| I21 | Wish-Shape | GO | Lua tallies casts, distance run and melee hits, which feed MOD_INCREASE_ENERGY(35), speed(31) and AP(99) or scale(61). No limb visuals. | |
| I22 | Skin Glyph | GO | Dispel type none; wings = feather fall(105) or fly(201) with an existing wing visual, claws = 79; `IsInWater` (BB-POLL) or the water-splash spell removes it. | |
| I23 | Severed Nerve | GO | Random limb: arm = disarm(67) or pacify(25), leg = root(26). | |
| I24 | Restriction Trade | GO | Silence(27); consumables blocked per entry with `ITEM_EVENT_ON_USE` returning false (the global `PLAYER_EVENT_ON_CAN_USE_ITEM` only covers `CanUseItem(proto)`); strength `MOD_TOTAL_STAT_PERCENTAGE`(137) + `DETECT_STEALTH`(228). When overdone: brief `SetFaction(14)` + attack the nearest. Ward: disarm(67) + spell damage up. | |
| I25 | Lost Control | GO | TRANSFORM + stat auras + `MOD_FACTION`(243) misc hostile (14), or AoE charm(6) by a hostile trigger for an AI-driven version. Ward: 77 charm. | |
| I26 | Dragon-Blood Awakening | GO | BB-DMG fire school on the bearer rolls a trait: scales (armor), breath (temporary `LearnSpell` of a cone fire spell), glide (105). | |
| I27 | Wild Mutation | GO | A random aura from the table: extra-limb hit via PROC_TRIGGER_SPELL(42) on melee (EXTRA_ATTACKS 70 is client-side/unused), gills 82, slow skin 33, frail bones 87 +. Ward: aura skip. | |
| I28 | Slime Doom | GO | Countdown aura; fire damage (BB-DMG school) removes it; at zero, TRANSFORM to a slime + silence + a slime attack spell (player), or `UpdateEntry` (creature). | |
| I29 | Rain-Kin | GO | WATER_BREATHING(82) + swim speed(58); BB-POLL dry (`IsInWater` false) builds "drying" stacks that deal damage. No webbed-hand visual. Ward: 82 permanent. | |
| I30 ★ | Paper Body | GO | BB-DMG: attacker in the victim's side arc (not `IsInFront`/`IsInBack` of the victim) returns 0; front or back returns triple. A paper-thin look would need non-uniform render scale in the client (close to the model-edit NO line, so left out). | |
| I31 | Boneless | GO | MECHANIC_IMMUNITY(77) root + snare, disarm 67/254/278. Ward: the 77 part only. | |
| I32 | Unlocked Self | GO | Temporary `LearnSpell` of an OPEN_LOCK(33) spell with high skill; 87 + damage taken. Ward: 87 negative. | |
| I33 | Unmaking Hand | GO | BB-DMG by the bearer: BB-TRACK removes SCHOOL_ABSORB(69) shields on the victim; durability loss (`DurabilityPointsLossAll`, or DURABILITY_DAMAGE 111 by proc); nearby trap GOs `Despawn`; healing done 136 -100. | |
| I34 | Kin Disguise | GO | TRANSFORM rows prepared per creature kind (the last kill maps to the nearest prepared shape); `MOD_FACTION`(243) to that kind's template; `PLAYER_EVENT_ON_DAMAGE` ends it. | |
| I35 | Analeptic Feast | GO | A "Feast" spell that targets a dead creature (`SPELL_EVENT_ON_CAST`, `spell:GetTarget()`); the creature's spells come from `creature_template` via `WorldDBQuery`, granted with temporary `LearnSpell` or `AddAura`. Ward: allied corpses ignored. | |
| I36 | Stitched Borrowing | GO | `PLAYER_EVENT_ON_KILL_CREATURE` type gives a per-type graft spell (`LearnSpell`); one own spell locked (BB-CAST). | |
| I37 | Borne's Absorption | GO | BB-POLL: critters (8), totems (11) and small summons within 2 yd get `DespawnOrUnsummon` + a trait aura. | |
| I38 | Field Borrower | GO | BB-POLL nearest beast `GetCreatureFamily()` maps to a trait aura (wolf speed, turtle armor, bat detect). Ward: aura skip. | |
| I39 | Evolving | GO | BB-POLL: stronger creatures in range add stacks. | |
| I40 | Pain Engine | GO | BB-DMG damage taken accumulates into scale(61) and damage stacks + self periodic damage(3). | |
| I41 | Crisis Engine | GO | `GetAttackers()` count + harmful auras (BB-TRACK) set stacks. Ward: enemies' stacks negative. | |
| I42 | Hungry Strength | GO | BB-TRACK last food aura time; stacks grow and reset on eating. | |
| I43 | Rider on the Back | GO+C | Mount blocked (BB-TRACK removes MOUNTED(78) + `Dismount`), MECHANIC_IMMUNITY fear; removed by a timer or within range of graveyard coordinates (`WorldDBQuery`). Client C-FX ignores the jump key while the aura is up. A corpse visual only if an existing carry visual fits. | |

## J. Area and surface

| ID | Effect | Verdict | How (aura/effect ids, hooks, methods, client piece) or why not | Simplified version (SIMPLIFY only) |
|---|---|---|---|---|
| J1 | Verdant Sprout | GO | Wet = `IsInWater`/`IsUnderWater`, a rain state (`WEATHER_EVENT_ON_CHANGE`, `Map:SetWeather`) or the "Wet" aura from our splash; in the zone, root(26) with a vine visual. Ward: heal instead. | |
| J2 ★ | Drenched | GO | "Wet" aura: on apply, BB-TRACK removes fire DoTs; 87 misc fire -50, 87 misc nature +100; BB-DMG nature hits chain `DealDamage` to wet units nearby; frost hits on a wet unit stun (freeze) and remove Wet. Ward: immune to the Wet aura. | |
| J3 | Charged Puddle | GO | Puddle = PERSISTENT_AREA_AURA(27) or a trigger; units entering get a 1 s stun with a Lua per-unit cooldown; blood puddles spawn from BB-DMG. Ward: chain skip. | |
| J4 | Swamp-Gas Blood | GO | BB-DMG on the bearer spawns gas/oil triggers (slow aura); fire damage within radius (BB-DMG school) or a fire spell destination near one (`spell:GetTargetDest()`) makes it explode. | |
| J5 | Cursed Flame | GO | Burning aura flagged "cursed"; our water and Drenched removal skips it; holy BB-HEAL or holy damage removes it. Ward: fire on allies in the zone returns 0 and heals. | |
| J6 | Rime Halo | GO | Pulse: units over water in range get water walk(104) ("ice"; optional ice-floe GO models); root on adjacent enemies. | |
| J7 | Slime Spittle | GO | BB-POLL drops slime triggers along the path; crossing gives a short knockback "skid" or a 1 s stun "fall". Ward: aura skip. | |
| J8 | Liquefaction | GO | Area aura around the unit: slow(33) on others (BB-POLL excludes the unit) + the unit's `MOD_DETECTED_RANGE`(152) negative ("hushed"). | |
| J9 | Gloo Foam | GO | Hit: root(26) + BB-TRACK removes burning; spawned platform GOs (existing crate or platform models) are solid in the client (GO colliders). | |
| J10 | Creeping Lichen | GO | Timer spawns patches next to the old ones (dynobj or trigger) with a poison aura. | |
| J11 | Witches' Jelly | GO | Zone tick: `DurabilityPointsLossAll` on players; BB-POLL: units within 1.5 yd of an afflicted unit get the debuff `AddAura`ed. | |
| J12 | Court of Rot | GO | Area aura MOD_HOT_PCT(259) -100 on others; BB-TRACK removes food auras in range; beasts in range `MoveFleeing`. Ward: enemies only. | |
| J13 | Chalk Line | SIMPLIFY | Neither invisible collision nor creature blocking exists: creature pathing ignores spawned GOs and the server cannot stop movement. | A low visible fence of spawned GOs (client colliders stop players), and creatures crossing it (BB-POLL segment test) are knocked back(98). Ward: aura skip. GO. |
| J14 | Intent Dome | SIMPLIFY | Projectiles cannot be stopped in flight, and creatures cannot be blocked. | Hostile units entering are knocked back out; BB-DMG zeroes damage from attackers outside the dome to units inside it. GO. |
| J15 | Sanctuary Ground | GO | BB-DMG zeroes damage where the attacker or victim is inside; an attacker inside is knocked back(98) or `NearTeleport`ed out and the radius shrinks. | |
| J16 | Sun Truce | GO | BB-POLL: units with `IsWithinLoS` to the bearer in range get pacify+silence(60). Ward: hostile units only. | |
| J17 | Night Parade | GO | BB-HELPER spirits walk a waypoint line; BB-POLL: units on the path not sitting or kneeling (`GetStandState`) are struck. Crouch is read as sit or kneel. | |
| J18 | Otataral Dust | SIMPLIFY | Auras cannot be "suppressed" (kept but inert) generically. | Everyone in the area is silenced(27) and magic auras are stripped on entry (BB-TRACK `Remove` where `GetDispel` = magic). GO. |
| J19 | Normality Haze | SIMPLIFY | Pausing every stock aura is not possible; re-adding one with `AddAura` changes its caster and its amounts. | Brew states are paused: our own auras are removed with their remaining duration stored, then re-added and `SetDuration` on exit. Everyone inside is silenced(27); stock auras keep running. Ward: aura skip. GO. |
| J20 | Dead Circle | GO | Area aura on everyone (dynobj, ally + NONE targets): SCHOOL_IMMUNITY(39) misc = the chosen school, so spells of that school do nothing. Lava stays (environmental damage is school normal, Player.cpp:808). | |
| J21 | Fungal Shift | GO | BB-DMG of school A returns 0, then `attacker:DealDamage(target, amt, false, schoolB)`; the re-entry is ignored by school. Ward: aura skip. | |
| J22 | Disturbed Weave | GO | As J21 with a random school per cast (BB-DMG spellInfo); non-damage spells are unchanged. Ward: aura skip. | |
| J23 | Thin Reality | GO | `PLAYER_EVENT_ON_SPELL_CAST` in the zone counts per caster: wisps spawn; at the threshold a void creature attacks the top caster. Ward: own casts not counted, wisps take your faction. Creature casts are not counted. | |
| J24 | Dead Calm | GO+C | Silence(27); BB-CHAT blocks SAY/YELL from speakers inside; creatures `SetNoCallAssistance(true)` + `SetNoSearchAssistance(true)`. Client C-FX mutes footstep and ambient sound while the aura is up. | |
| J25 | Moss Hush | GO | Area aura `MOD_STEALTH_LEVEL`(154) + creature `MOD_DETECTED_RANGE`(152) negative. Movement already never breaks stealth (stock). Footstep mute is optional C-FX. | |
| J26 | Steam Veil | GO+C | Area aura on everyone inside: MOD_INVISIBILITY(18) type N + MOD_INVISIBILITY_DETECT(19) type N (BB-SEE). Units inside see each other; outsiders can neither see nor target them. Client C-FX fog or blind tint inside, so you cannot see out. Ward: no tint. | |
| J27 | Stolen Sun | GO+C | Holy spells costlier (72 holy +), stealth easier (154 +), creature detection shorter (152 negative). Client C-FX darkens the scene and fog and fades far nameplates while the aura is up. Ward: no darkening + 72 skip. | |
| J28 | Friendly Street | GO | Periodic PULL_TOWARDS(124) or small `NearTeleport` steps for allies toward the centre + MOD_REGEN_DURING_COMBAT(116); enemies `MoveRandom` or confuse(5). | |
| J29 | Talking House | GO | Trigger `SendUnitYell` insults with player names; hazards are cast on enemies after a whisper or `SendAreaTriggerMessage` warning to allies. | |
| J30 | Mood Colours | GO | Coloured dynobjs (existing ground visuals) apply anger (79 +, taunt), sorrow (33) or cowardice (fear 7). A tint is optional C-FX. | |
| J31 | Patient Chill | GO | Zone tick; per-unit time in the zone doubles frost stacks each minute (`CastCustomSpell` base points). | |
| J32 | Flower Field | GO | Ally area aura MECHANIC_IMMUNITY fear; ally death in the zone leads to `CastSpellAoF` of a heal dynobj at the spot; flower GO models spawned. | |
| J33 | Cubing Field | SIMPLIFY | Missiles cannot be caught in flight. | BB-DMG zeroes missile and ranged hits (`spellInfo:GetSpeed() > 0`, ranged spells) on units inside, and a cube GO drops at the victim; using it gives mana (`GAMEOBJECT_EVENT_ON_USE`). GO. |
| J34 | Gravity Domain | GO+C | Fall damage tripled (BB-FALL); missiles "drop short" via BB-DMG zeroing missile hits beyond X yd. Client C-FX ignores the jump key (server fallback: BB-POLL `IsFalling` leads to a 1 s knockdown). Ward: aura skip. | |
| J35 | Sloth Field | GO | 88 and MOD_POWER_REGEN_PERCENT(110) negative; cooldown +% through `ADD_PCT_MODIFIER`(108) SPELLMOD_COOLDOWN, one row per class family (BB-SPELLDATA); the brewer gets mana or health leech(53/64) from units inside. Ward: aura skip. | |
| J36 | Blessed Land Tribulation | GO | Zone buff stacks + periodic calamity casts scaled to the stacks. | |
| J37 ★ | Meat Grinder | GO | Invisible trigger: BB-POLL, the first unit within radius takes huge damage, then a dormant timer. | |
| J38 | Mosquito Mange | GO | Spots are invisible triggers (MOD_INVISIBILITY type N) that root and damage on entry; a ground-target throw whose `spell:GetTargetDest()` lands near a spot reveals it (spawn a visible marker). Ward: MOD_INVISIBILITY_DETECT type N, so the holder sees the spots (BB-SEE). | |
| J39 | Comet Path | GO | BB-HELPER sphere loops through waypoints (`MoveTo` chain); BB-POLL damages units within 3 yd. | |
| J40 ★ | Emission | GO | At the timer, every player in the area gets a non-triggered ONLY_OUTDOORS test cast (BB-OUTDOOR); `SPELL_EVENT_ON_CAST` fires only outdoors and applies the massive damage. Ward: aura skip. | |
| J41 | Rice Drawing | GO | Zone tick: BB-TRACK removes or shortens (`SetDuration`) one poison, disease or curse aura (`GetDispel`) per tick. | |
| J42 | Necromist | GO | Dead creatures in the fog (`GetCreaturesInRange` + `IsDead`) spawn a zombie with the same display and `SetFaction(14)`; `RemoveCorpse`. Ward: corpses the ward holder touched are flagged and skipped. | |
| J43 | Machine Hush | GO | Mechanical creatures (`GetCreatureType()==9`) and mechanical pets are stunned; engineering items blocked per entry with `ITEM_EVENT_ON_USE` returning false. Ward: owner skip. | |
| J44 | Incense Riddle | GO | Censer helper gossip offers the scents; the right pick gives the buff, a wrong one poisons. | |
| J45 | Fae Feast | GO | Food aura applied in the zone (BB-TRACK) leads to `SetHealth(max)` + a flag; leaving the radius before dawn (`GetGameTime`) leads to `NearTeleport` back. | |
| J46 | Sheathed Ground | GO | Area aura on everyone (brewer included): disarm 67 + 254 + 278. | |
| J47 | Grasping Green | GO | BB-POLL: while `IsMoving`, a roll roots for 1 s. Ward: the roll is applied to enemies adjacent to the bearer. | |

## K. Summons, doubles and companions

Rule from the brief: AI helper creatures acting on their own are allowed; anything the player controls is NO. Every "copy of a player" entry uses `CLONE_CASTER`(247) on an AI helper and is GO+C only because of C-MIRROR. Without C-MIRROR the copy shows the bare race model (same face, no gear).

| ID | Effect | Verdict | How (aura/effect ids, hooks, methods, client piece) or why not | Simplified version (SIMPLIFY only) |
|---|---|---|---|---|
| K1 ★ | Unavoidable Follower | GO | BB-HELPER walker with MOD_INVISIBILITY(18), an unseen type; `MoveTo(..., genPath=false)` re-aimed every second walks straight through obstacles; arrival deals a big hit. A teleport (BB-POLL position jump, `ON_MAP_CHANGE`) respawns it at the same distance. Ward: escort AI intercepts one blow (BB-LETHAL). | |
| K2 | Highway Hunter | GO | Phantom `SetSpeed` fixed, `MoveChase`; within 2 yd a periodic leech(53). Ward: targets whoever last hit the bearer (BB-DMG). | |
| K3 | Lingering Watcher | GO | BB-POLL anchor timer spawns a slow ghost with SCHOOL_IMMUNITY(39) all that chases. | |
| K4 | Hound Howl | GO | A timer spawns hunters that `AttackStart`. Ward: hunters get the bearer's faction. | |
| K5 | Glimmer | GO | Spell power aura + periodic hunter spawns. Ward: hunters `MoveRandom` instead. | |
| K6 | Kinslayer's Pursuit | GO | `PLAYER_EVENT_ON_KILL_PLAYER` (same `GetTeam`) or `ON_KILL_CREATURE` of an own-side creature (faction template list) spawns 3 pursuers with rising damage stacks. | |
| K7 | Scream Made Flesh | GO | `PLAYER_EVENT_ON_KILLED_BY_CREATURE` stores the killer entry; a shade spawns with that display (`SetDisplayId`) and a ghost visual, and hunts. Ward: 168 (damage vs type) on the stored type. | |
| K8 | Haunting Guilt | GO | Recent kills (`ON_KILL_CREATURE` entries with timestamps) rise as ghost copies (same entry or display) that `AttackStart`. Ward: copies with `SPLIT_DAMAGE_PCT`(81) screen the bearer. | |
| K9 ★ | Gebbeth Shadow | GO+C | AI helper with CLONE_CASTER(247) from the unit + a dark visual; BB-POLL moving away from it feeds it stacks; killing it (death detection) grants a big buff. Client: C-MIRROR, or simply a black silhouette tint (C-FX), which fits a "shadow" better. | |
| K10 | Shadow Unstitched | GO+C | As K9 with the brewer's faction; holy damage (BB-DMG) x3, and daylight outdoors (BB-OUTDOOR + `GetGameTime`) makes it melt. Ward: the bearer's faction. | |
| K11 | Lake Follower | SIMPLIFY | Running water cannot be told apart from still water (no liquid-type method). | A water-elemental helper drains (leech 53) and despawns when the target is in any water (`IsInWater`). GO. |
| K12 ★ | Okuri-inu | GO | Dog helper `MoveFollow` + `AttackStart` on the owner's attackers. If the owner stumbles (BB-TRACK stun or knockdown mechanic, BB-POLL `IsFalling` over 1 s, BB-FALL), the dog gets `SetFaction(14)` and attacks the owner. | |
| K13 | Nahual Bond | GO | The spirit animal casts `SPLIT_DAMAGE_PCT`(81) 50 on its owner (stock split to caster); the animal's death deals the death-pain damage to the owner. | |
| K14 | Tsukumogami | GO | Disarm(67); helper with an invisible model + `SetEquipmentSlots(weapon)` (a floating weapon) fights; a timer ends it. | |
| K15 | Homunculus | GO+C | Tiny CLONE_CASTER helper (scale 61) `MoveFollow`; `PLAYER_EVENT_ON_SPELL_CAST` makes it cast the same id on the same target, and BB-DMG/BB-HEAL scale its output to 10%; periodic `DealDamage` to the owner feeds it. C-MIRROR. | |
| K16 | Gum Homunculus | GO+C | A creature target gets a helper with `SetDisplayId(target)` + small scale; a player target is made to `CastSpell(helper, CLONE)`. Brewer's faction, AI. Ward: the target's faction + taunt(11). C-MIRROR. | |
| K17 | Crowd of Reflections | GO+C | CLONE helpers orbit (`MoveTo` around a ring); BB-DMG: on a roll the hit returns 0 and a copy despawns. Ward: copies within 10 yd despawn. C-MIRROR. | |
| K18 | Rain Fleet | GO+C | CLONE helpers from each ally; enemies `AddThreat` toward them; on death a splash AoE slows casting(65). Ward: BB-SEE so the decoys are hidden from the ward holder. C-MIRROR. | |
| K19 ★ | Doomed Double | GO+C | CLONE helper with a 10 s life; BB-LETHAL on the unit sends the lethal hit to the double instead. C-MIRROR. | |
| K20 | Paper Substitute | GO+C | BB-LETHAL or the heavy-hit/low-health check spawns a CLONE decoy at the spot; the unit `NearTeleport`s a few yards with a short invisibility(18); `RemoveItem` reagent. C-MIRROR. | |
| K21 | Future Visitor | GO+C | CLONE helpers; `PLAYER_EVENT_ON_SPELL_CAST` queues the same casts for the echo after a delay ("repeats its actions"); fade on a timer. Ward: CLONE blocked. C-MIRROR. | |
| K22 | Einherjar Double | GO+C | CLONE helper with level and health matched; MOD_HEALING_PCT(118) -100; BB-DMG on the double `DealDamage`s a share to the original. C-MIRROR. | |
| K23 | Radiant Double | SIMPLIFY | A double the player flies while the body lies helpless is a player-controlled double (NO). | The player becomes the radiant form (TRANSFORM or visual + fly 201 + speed 31); an inert CLONE body helper stays behind. Body killed means `Kill(player)`; time out means teleport back. The player only steers their own character. GO+C (C-MIRROR for the body). |
| K24 | D'ivers Split | SIMPLIFY | Four player-steered bodies is NO. | The unit stays one body; 3 AI CLONE copies cast SHARE_DAMAGE_PCT(300) on it (area hits on copies reach the unit) and it splits single-target hits 25% to each copy with SPLIT_DAMAGE_PCT(81). On creatures this is close to the original. GO+C. |
| K25 | Mitosis | GO+C | Creature: `SpawnCreature(sameEntry)`, both at half health (`SetHealth`); at the end, despawn the copy and deal damage equal to the weaker copy's missing health. Player: the copy is an AI CLONE. C-MIRROR. | |
| K26 | Soul Splinter | SIMPLIFY | Splitting a dead player into two playable copies is NO. | Creature: on lethal (BB-LETHAL detection) spawn 2 copies of the entry at half health and scale 0.7 (GO). Player: the lethal blow is negated at 50% health and one weaker AI CLONE copy is spawned. GO+C. |
| K27 ★ | Fusion | SIMPLIFY | Alternating control between two players needs control handover; that is a controllable unit (NO). | Creature-only: two enemies merge; one despawns, the other gets summed health (`SetMaxHealth`), scale up and a Lua AI casting both creatures' spell lists (`creature_template` spells). GO. |
| K28 | Light and Dark Halves | SIMPLIFY | Two player-steered halves is NO. | The player is the light half (heal aura + visual); an AI dark CLONE half (C-FX dark tint) harms enemies; they rejoin when within 3 yd after the minimum time. GO+C. |
| K29 | Walking Skin | GO+C | CLONE decoy that `SendUnitSay`s lines and pulses taunt(11); the unit gets stealth(16) + 87 +. A skinless look only through an existing flayed or ghoul TRANSFORM. C-MIRROR. | |
| K30 ★ | Gum Doll | GO | Doll helper with taunt pulse; BB-DMG where the victim is the doll gives stacks on the attacker: slow(33), then root(26), then disarm(67). Ward: 77 root + snare. | |
| K31 ★ | Dollhouse | GO+C | Mini CLONE (scale 0.3) of each target on a table spot; BB-DMG on a doll returns 0 and `DealDamage(real, amt)` with no school (skips armor, UnitMethods.h:2511). C-MIRROR for player dolls. | |
| K32 | Mimic Shell | GO | The unit hides (stealth 16, root) under a spawned chest GO; `GAMEOBJECT_EVENT_ON_USE` bites and roots the opener. Creature version: TRANSFORM to a chest display + gossip hello hook. Note: use a dedicated chest entry, because GO events are per entry and `gameobject_template` has no reload command. | |
| K33 | Tethered Ghost | GO | Ghost helper `MoveFollow` and scouts ahead (`MoveTo`); every N s it casts SPELL_MAGNET(96) with 1 charge on the owner (Grounding-style redirect of the next hostile spell to the ghost). | |
| K34 | Phone Demon | GO | Blade helper whose master is whoever `HasItem(charm)`; ownership checked by BB-POLL and loot/store hooks; a custom steal spell (`SPELL_EVENT_ON_CAST`: `RemoveItem` from the target, `AddItem` to the caster) moves the charm. | |
| K35 | Ritual Echo | GO | Last damaging action per creature recorded through ALL_CREATURE 11/10 (spellInfo or melee); slain creatures rise briefly and re-cast it on the nearest unit. Non-damage casts are not recorded (no creature cast hook). Ward: zone corpses flagged and skipped. | |
| K36 | Echo in the Well | GO | Death in the zone spawns a copy with the brewer's faction; BB-POLL leashes it to the zone centre. Ward: the ward holder's kills are flagged and skipped. | |
| K37 | Arise Chances | GO | `ON_KILL_CREATURE` gives 3 "Arise" casts on the corpse (`SPELL_EVENT_ON_CAST` roll, falling odds); success spawns a shadow servant AI that follows and assists (no pet bar). | |
| K38 | Laborer's Mask | SIMPLIFY | Units do not collide in WoW, so "blocks a path" cannot work; telling it what to do would be control. | A masked corpse helper acts on its own: it `UseDoorOrButton`s doors and opens chests near the bearer and walks loot GOs to the bearer. GO. |
| K39 | Moulage Return | SIMPLIFY | No unit collision, so it cannot block. | Hollow copies `MoveTo(GetHomePosition())` and slow(33) anyone within 2 yd. GO. |
| K40 | Empty Suit | NO | The player steers a corpse body (K rule). Owner question: possession is stock `MOD_POSSESS`(2) and the client already handles possessed movers (player/embody.rs), so this would be GO if possession is allowed. | |
| K41 | Borrowing | NO | Same as K40: possession of a critter or creature (MOD_POSSESS 2, BIND_SIGHT 1). Technically supported in server and client; blocked by the K rule. | |
| K42 | Astral Split | SIMPLIFY | A separate spirit body that the player flies is a player-controlled double (NO). | The player becomes the spirit (wisp TRANSFORM + fly 201 + pacify+silence 60 + unattackable 93 + invisibility 18); an inert CLONE body helper stays; a hit on the body (BB-DMG) means `NearTeleport` back and removal. Variant: far sight on an AI wisp (`BIND_SIGHT`, client view_subject.rs) for camera-only scouting. GO+C. |
| K43 | Hostile Tenant | NO | Steering an enemy body (possession) is player control (K rule); stranding the player in a doll would be a controllable doll. Possession itself is stock as in K40. | |
| K44 | Parasite Rider | GO | Host player gets SET_VEHICLE_ID(296) (player-only vehicle kit, SpellAuraEffects.cpp:5895); the rider enters with CONTROL_VEHICLE(236) on a seat that hides the passenger and allows casting; unattackable(93). The client handles `SMSG_PLAYER_VEHICLE_DATA` and vehicle seat flags. Risk: pick a Vehicle.dbc id with suitable seat flags and verify passenger hiding in RustWrath. Ward: aura blocks 236. | |
| K45 | Brood Host | GO | BB-POLL corpses near the unit spawn spider helpers with the unit's faction; `RemoveCorpse`. | |
| K46 | Parasite Brood | GO | Armor aura + spit (temporary `LearnSpell`); `PLAYER_EVENT_ON_AURA_REMOVE` with mode EXPIRE (not DISPEL) spawns hostile larvae. Ward: the larvae get the host's faction. | |
| K47 | Thornbloom | GO | Plant helpers spawned beside enemies near the unit, AI attack, wither timer. | |
| K48 | Leaking Nightmare | GO | BB-POLL `GetStandState` sitting or resting spawns hostile phantoms around the target. | |
| K49 | Naming Bond | GO | BB-CHAT "I name you X" with `GetSelection` leads to scale(61) + stat aura on the creature and a drain on the namer (mana leech 64 + 29 negative); the named one's death stuns the namer. `SetName` shows only in the creature's own chat lines (nameplates use the cached template name). | |
| K50 | Sealed Flask | GO | `RemovePet` or `DespawnOrUnsummon` (entry stored); uncorking `SpawnCreature`s the entry with the brewer's faction for a while; the pet is restored after (`SummonPet`/`SetTemporaryUnsummonedPetNumber`). Ward: aura skip. | |
| K51 | Chattering Ancients | GO | Passive auras; warnings whispered by named voices (BB-MSG); a timer `CastSpell`s on the player's target; arguments: BB-POLL `IsCasting()` with a roll leads to `InterruptSpell`. | |
| K52 | Inner Voice | GO | BB-POLL facts: hidden enemies in range, creatures with `IsCasting` and `GetVictim()==player`, nearby trap GOs. Whispered hints; a random share are lies. Ward: always lies. | |
| K53 | Mother's Hair | GO | Hair aura + visual; BB-DMG or BB-PROC TAKEN on the bearer roots(26) the attacker. | |

## Summary

### Counts per verdict

| Section | Effects | GO | GO+C | SIMPLIFY | HARD | NO |
|---|---|---|---|---|---|---|
| F. Mind and social | 49 | 40 | 4 | 5 | 0 | 0 |
| G. Time and fate | 33 | 24 | 1 | 8 | 0 | 0 |
| H. Rules and conditions | 46 | 45 | 1 | 0 | 0 | 0 |
| I. Transformation and body | 43 | 33 | 4 | 6 | 0 | 0 |
| J. Area and surface | 47 | 38 | 4 | 5 | 0 | 0 |
| K. Summons, doubles and companions | 53 | 28 | 13 | 9 | 0 | 3 |
| **Total** | **271** | **208** | **27** | **33** | **0** | **3** |

Section sizes are the catalog's (F 49, G 33, H 46, I 43, J 47, K 53 = 271).

No effect landed on HARD. In every case where the full effect would need a missing hook, packet interception or a large client system, a close version was buildable, so it is SIMPLIFY. The parts that cannot be built are named in each SIMPLIFY row:

- frozen cooldowns and paused tick timers (G2, G4);
- outcome re-rolls (G20, G21, G24);
- missiles in flight (G6, J14, J33);
- creature blocking (J13, J39, K38);
- aura suppression (J18, J19);
- input delay (G8);
- model editing (I1, I8, I12, I14, I15, I18);
- player-steered copies (K23, K24, K26, K27, K28, K42).

### ★ picks

There are 32 ★ picks in F-K. None turned out HARD or NO. Three became SIMPLIFY:

- **G2 Timeless**: cooldowns cannot be frozen; aura durations and periodic ticks can.
- **G6 Stopped Clock**: units freeze; missiles already in flight do not.
- **K27 Fusion**: alternating player control is out; creature-only fusion stays.

Three ★ picks are GO+C because of C-MIRROR (K9, K19, K31); G13 is GO+C for an optional card strip.

### Reusable building blocks (most leverage first)

1. **BB-DMG + BB-LETHAL + BB-HEAL.** Every damage or heal with an attacker can be changed, zeroed or redirected, DoT and HoT ticks included. This carries about 70 effects, including "takes the hit instead", "cannot die", school conversion, beat and order rules, and zone protection.
2. **BB-POLL timers** on position, movement, falling, stand state, LOS, facing, selection, victim and attackers. Everything "while you stand still / move / face / sit" comes from here.
3. **BB-CHAT and BB-EMOTE.** Server-side chat reading, blocking and rewriting (so garbled speech needs no client work), plus text emotes with their target guid.
4. **BB-HELPER AI creatures** (straight-line `MoveTo(genPath=false)`, chase, follow, faction, display, equipment), plus `.reload creature_template` for new helper entries.
5. **BB-TRACK.** A global Lua aura ledger built from apply/remove hooks. It is required because ALE has no `GetAuras`.
6. **BB-CAST lock.** A spell can be disabled for one unit by registering `SPELL_EVENT_ON_PREPARE` for that id at runtime and calling `spell:Cancel()`.
7. **BB-PROC.** Proc aura 42, a `spell_proc` HitMask row (`.reload spell_proc`) and a marker spell give Lua events on crit, dodge, parry, miss and block.
8. **BB-SEE per-viewer visibility.** Invisibility type plus detect type (18/19) decides who can see or target a unit (Steam Veil, hidden spots, ward-sight); `SetPhaseMask` is the heavier tool.
9. **BB-OUTDOOR.** An ONLY_OUTDOORS test cast or marker aura acts as a roof sensor.
10. **BB-FACTION.** `FORCE_REACTION`(139) is symmetric per faction; `MOD_FACTION`(243) and `SetFaction` handle side swaps.
11. **Stock damage-sharing auras.** SPLIT_DAMAGE_PCT(81), SHARE_DAMAGE_PCT(300) and SPELL_MAGNET(96) cover linked health and decoys without Lua bookkeeping.
12. **BB-GO with client colliders.** Spawned GameObjects are solid for the player in RustWrath (walls, platforms).
13. **Client pieces, three of them.** **C-MIRROR** (render `SMSG_MIRRORIMAGE_DATA` for clone creatures) unlocks 13 GO+C entries in K plus F9. **C-FX** covers aura-driven tint, alpha, name hiding, button greying and jump-ignore. **C-LANG** makes the language gate honour COMPREHEND_LANG.

### Gaps: the hooks and methods we would most want

1. **An outcome-roll hook** (melee/spell hit result before damage: change hit to crit, miss, glance). It would turn G20, G21 and G24 into GO and make G22 and G26 exact.
2. **Cooldown control from Lua** (`AddSpellCooldown`, `ModifySpellCooldown`, pause). Only reset and read exist. It would make G2 and G4 fully GO, give real spell locks (with greyed buttons from the stock cooldown packet), and give the J35 cooldown slow without per-class spellmod rows.
3. **A generic creature spell-cast hook** (an ALL_CREATURE prepare/cast hook). Creature casts are currently invisible to G9, J23 and K35.
4. **`Unit:GetAuras()`** and aura effect amount get/set. These would replace the BB-TRACK ledger and allow exact Ripening (G3) and pausing (G2, J19).
5. **A victim-keyed damage and heal hook.** All current hooks are keyed on the attacker; attacker-less damage (except self/environment) is not seen.
6. **Aura-removal veto** (cancel a dispel or expiry). This would make G5 Unchanging and the "cannot be dispelled or pushed out" wards exact.
7. **A runtime misc-value override for spells** (for example `CastCustomSpell` with a misc value), so TRANSFORM can target any creature entry without one spell row per shape (F10, I16, I34).
8. **Movement veto or collision** for creatures against spawned GOs (J13, J14, K38, K39). This would likely need core work and is low priority.

### Owner questions raised

- **Possession (K40, K41, K43).** Stock MOD_POSSESS is already supported by the client, so "borrow a body" is technically GO. It is NO only by the K rule.
- **Player display ids.** `Unit:SetDisplayId` on a player still only swaps to an existing display id. The NO-list wording allows that, but the helper list says morph auras only. Allowing it would remove the one-spell-row-per-shape cost.
- **K44 Parasite Rider** depends on a player-vehicle seat that hides the passenger and allows casting; this has not been verified in RustWrath.
- **I8 Rokurokubi** needs the client melee-range check to honour a raised `UNIT_FIELD_COMBATREACH`; this has not been verified.
