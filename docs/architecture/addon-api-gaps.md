# Addon API gaps (issue 12 slice)

## Bartender4 pass (2026-12-11)

Owner request: Bartender4 for the action bars. Installed copy: 4.4.2-2 (`## Interface: 30300`,
the 3.3.5a build, not MoP code despite its changelog name), enabled in the WTF `AddOns.txt` but
`disabled` in every `benilla-config/addon-state/*.txt` since 2026-11-16. Source only; no Cargo,
client or addon load.

How Bartender runs in this client: the stock `SecureHandlerTemplates.xml` chain
(`RestrictedFrames.lua`, `RestrictedExecution.lua`, `SecureHandlers.lua`) and
`SecureStateDriver.lua` load from the MPQs after the host's `secure.rs`/`wrath_security.rs`
natives, so their Lua `GetFrameHandle`, `RegisterStateDriver`, `WrapScript` and `_onstate-*`
dispatch are the live ones. The host supplies what they call natively: `SecureCmdOptionParse`,
synchronous `OnAttributeChanged` on `SetAttribute`, explicit protection, `newproxy`, `issecure`,
`scrub`.

Static sweep: every global function and widget method Bartender4 and its bundled libraries call
was checked against the host's registrations and the extracted 3.3.5a FrameXML. Three gaps:

- `EditBox:SetCountInvisibleLetters`/`IsCountInvisibleLetters` were missing; AceGUI's
  MultiLineEditBox constructor calls the setter, so `/bt`'s custom visibility and custom paging
  fields raised. Now flags bit 0x20 per `CSimpleEditBox::SetCountInvisibleLetters`
  (`0x00962BD0`): with it set the `maxLetters` trim counts escapes (`SStrLenUTF8`).
- `SecureCmdOptionParse`'s `[mod:...]` read only shift/ctrl/alt. It is now
  `EvaluateModifier` (`0x005EF040`): each `/` alternative through `IsModifiedClick`, so
  Bartender's `[mod:SELFCAST]player`, `[mod:FOCUSCAST,...]` and modifier paging work.
- The host state driver dropped a `"nil"` result; stock `SecureStateDriver.lua` writes it, and
  Bartender's assist drivers use it to clear the unit. Fixed for the host fallback too.

RustWrath's own bars: the pet-bar plate (`RwPetBar.xml`) is a child of the stock
`PetActionBarFrame`, itself under `MainMenuBar`, which Bartender hides, so the two never draw
together; Bartender's pet bar is its own buttons. `SpellSlots.xml` is anchored to UIParent and
independent of every action bar (it may overlap a bar placed at the bottom centre).

Owner check (enable `bartender4` in the AddOns list at character select, then restart, since
the EditBox state gained a field): bars draw with icons and hotkeys; `/bt` opens; unlock, drag
and scale a bar, snapping; stance/`[mod:alt]` paging; `/kb` keybinding mode binds a key and it
survives `/reload`; pet and stance bars; vehicle swap.

## Local unit-watch continuation (2026-12-10)

CI correction on this same branch: owner-reported run 48500413257 exposed userdata
identity loss across the Rust callback. Unit watches now unwrap through the existing
Lua GetFrameHandleFrame helper before raw-frame validation. All three watch APIs share
that path. The four focused lupa checks pass with both actual embedded bootstraps,
including restricted-handle and invalid-input cases; the expanded Rust regression is
unrun locally. Rustfmt passes. This repair has no native-VM acceptance claim yet.

Branch `fix/12-unit-watch-host`, base `c06266e09`. `secure.rs` now supplies a working
bare-host unit-watch fallback: registration immediately updates visibility or the boolean
`state-unitexists`; unregister retains the last output; registration queries include
visibility-mode watches. Polling runs before the empty state-driver fast path, every 0.2
seconds, with the stock refresh events invalidating the timer and a per-scan unit cache.
It uses the live `SecureButton_GetUnit` resolver when FrameXML provides it; the bare host
otherwise reads the direct `unit` attribute. Modified/inherited unit resolution still
depends on the stock resolver. Raw wrappers and restricted handles share registration.

Contract evidence: [3.3.5 SecureStateDriver.lua](https://github.com/wowgaming/3.3.5-interface-files/blob/main/SecureStateDriver.lua),
unit-watch registration/query/update and refresh-event list. The pinned 12340 decompilation
does not reconstruct this Lua implementation; no reference code was copied.

`python scripts/test-addon-host.py --addon-root <Interface/AddOns>` passed **15 cases,
zero skips**, using `lupa.lua51`: the prior eleven plus four checks of the actual embedded
unit-watch Lua. New cases cover registration/unregister, state-change-only writes, throttling,
event refresh/cache and stock resolver precedence. Native Rust registration and the
in-house VM are represented by one added, **unrun** Rust case. Standalone rustfmt and
diff checks pass. No Cargo or CI command ran; the branch stays local for the integrator.

Owner check: a real unit button hides/shows when target/focus/pet existence changes;
state-mode watchers update their attribute without changing visibility; unregister leaves
the last output. Repeat after loading stock SecureStateDriver.lua, changing inherited unit
attributes, reload and combat entry/exit. This does not accept secure lockdown, taint or
auto-hide. The per-addon checklist below and full Questie/FrameXML integration stay open.

## Current alpha source checkpoint (2026-12-10)

This checkpoint supersedes the December 4 gap statuses below, which remain historical
evidence. Base `7aeb6f2cb`; branch `fix/12-addon-alpha`. The channel join, click/override
binding natives, spell classification, wrapped-script dispatch and state-handler dispatch
are now present in source. They are no longer missing-native tasks.

This branch repairs header-owned restricted environments in `wrath_security.rs`: snippet
globals persist across Execute/RunFor/ChildUpdate/wrapped dispatch, each header is isolated,
and `owner` remains the header while `self` changes. Contract corroboration:
[3.3.5 SecureHandlers.lua](https://github.com/wowgaming/3.3.5-interface-files/blob/main/SecureHandlers.lua),
`ManagedEnvironmentsIndex`, `SecureHandler_Other_Execute`, `LOCAL_CTRL:RunFor` and
`ChildUpdate_Helper`. The pinned local decompilation has no reconstructed implementation
of these managed-environment helpers; no reference implementation was copied.

`python scripts/test-addon-host.py --addon-root <Interface/AddOns>` passed **11 cases**
using `lupa.lua51`. Six exercise the actual embedded host runner with a frame fixture;
five read installed addon code without copying it: WMBridge HELLO/kill tuple and self-whisper
fallback; WMQuestieCompat late load/filter; Bagnon live/cached item adapter; multiclass
spellbook combat deferral/pet fallback; Bartender assist child-update→action-refresh snippets.
The mocks supply native inputs; these are Lua logic checks, not Rust native, XML/template,
in-house VM, rendering or network acceptance. A corresponding Rust regression case was
added for CI; no local Cargo command ran.

| Addon | Owner check still required in game |
|---|---|
| WMBridge 0.1.0 | Cold login: confirmed private-channel join; HELLO reaches WM through self-whisper after CHANNEL refusal. One owner-driven kill produces one received KILL; `/towm` receives a response. |
| WM_Multiclass | Load talents and owned-class spellbook; server-approved learned spell appears and casts from its secure button; change class/spec, reload and reconnect without stale state. BonusXp/Hunt panels must consume actual server snapshots. |
| WMQuestieCompat 0.1.0 | Load before and after Questie-335; custom missing-quest warning is filtered while ordinary errors survive. Verify tracker cleanup with actual SavedVariables. |
| Bagnon 2.13.3 | Open inventory/bank/keyring; move/split/loot an item, inspect locked/count/quality rows; verify cached character bags after reload/reconnect and load-on-demand. |
| Bartender4 4.4.2-2 | Bind and click actions; change stance/page and combat visibility; change assist target then refresh/drag action and cast; verify pet/vehicle overrides and saved layout after reload. |
| Questie-335 9.5.1 (second wave) | Full database/TOC and map/tracker load remains unproven; accept/progress/turn in a real quest, inspect pins and tracker after reload/reconnect. This harness loads its compat receiver, not the full addon. |

Remaining source limitations are separate from those owner checks: the restricted host is
an allowlist without full taint/combat enforcement; auto-hide helpers remain partial,
and the local unit-watch continuation above still needs native/FrameXML acceptance;
pointer motion and multi-owner wrap ordering retain the limits recorded in the
December 4 secure-handler handoff. Full stock restricted-FrameXML integration and the
Questie database surface need their own host coverage; the checks here do not close them.
Spellwright was retired by owner decision on 2026-12-05 and is not an alpha acceptance path.
Issue 12 remains open until the owner records addon loading and behavior in the real client.

## Historical audit (2026-12-04)

Source audit, 2026-12-04. **Source-observed only; no addon was loaded and no Cargo, client,
server or database command was run.** This note lists the WoW 3.3.5a API functions and events
the installed addons call and the Rust UI host does not implement, stubs, or implements only
partly. It is the issue 12 acceptance item "API-surface gap list vs 3.3.5 maintained".

## Source identity

- Branch `docs/addon-api-gaps`, cut from local `origin/main` `5d4603341`.
  The `origin` fetch attempted on 2026-12-04 failed with a TLS/SSL error; revalidate the base
  before landing.
- Installed addon root: `D:\WOW\world of warcraft 3.3.5a hd\Interface\AddOns`.
- Host UI VM: `crates/benilla-ui/src/script/` (the native registrations; these moved here from
  the paths in the 2026-11-05 audit).
- Host app wiring: `crates/benilla-app/src/ui_script/` (loading, feeds and session plumbing).
- 12340 reference: `D:/Projects/wow/reference/wowdecomp-reference`,
  pin `e67b6ffef23655dc7da061cb2d36b7963f6ef71a`.

Files cited below, with the first 16 hex digits of SHA-256 (file identity only):

| Addon | File | Bytes | SHA-256 prefix |
|---|---|---|---|
| WMBridge 0.1.0 | `WMBridge\WMBridge.lua` | 20,086 | `267EC1624F3F774E` |
| WM_Multiclass | `WM_Multiclass\WM_Multiclass.lua` | 13,175 | `CC4B994AD01C2AB3` |
| WM_Multiclass | `WM_Multiclass\WM_MulticlassSpellbook.lua` | 7,021 | `FDD215FF216F05E3` |
| WM_Multiclass | `WM_Multiclass\WM_MulticlassBonusXp.lua` | 10,953 | `447DB38E5EE10202` |
| WM_Multiclass | `WM_Multiclass\WM_MulticlassHunt.lua` | 9,279 | `56E15F9AB6C4375C` |
| WMQuestieCompat 0.1.0 | `WMQuestieCompat\WMQuestieCompat.lua` | 1,701 | `6EDB2F3E7812161E` |
| Bagnon 2.13.3 | `Bagnon\main.lua` | 9,441 | `C21F7A6B8BE4E209` |
| Bagnon | `Bagnon\utility\itemSlotInfo.lua` | 1,136 | `7B187BAED73C602B` |
| Bartender4 4.4.2-2 | `bartender4\actionbutton.lua` | 14,471 | `BA4193D5349C11AE` |
| Bartender4 | `bartender4\bar.lua` | 13,421 | `AF7D31C9905D0CF5` |

## Status legend

- **MISSING** - the addon calls a 3.3.5 native the host has no registration for.
- **STUB** - the host has the name but does not perform the call's contract.
- **PARTIAL** - a branch or follow-through of the contract is absent.
- **FRAMEXML** - the name is a 3.3.5 FrameXML/GlueXML function, not a Rust native. It is not a
  Rust gap, but it is a load-order/runtime dependency that must be checked with the interface.
- **NO RUST GAP FOUND** - every native call in the audited path has a current host owner. It does
  not mean the addon works; runtime remains unverified.

FrameXML-only names that the audited addons use (`UIDropDownMenu_*`,
`ChatFrame_AddMessageEventFilter`, `ChatFrame_RemoveChannel`, `StaticPopup_Show`,
`RaidNotice_AddMessage`, `GetKeyRingSize`, `SetItemButton*`, `GetMacroIcons`,
`GetMacroItemIcons`, `OpenBackpack`, `ToggleBag`, `CloseAllBags`, `BankFrame_OnEvent`)
are marked FRAMEXML rather than MISSING. They exist only if the loaded 3.3.5 interface is
complete; this audit did not prove that load.

## Gap summary

| Addon | Missing/stub host surface | Status |
|---|---|---|
| WMBridge | `JoinTemporaryChannel` claims a slot but sends no join; a cold-start join therefore never confirms in Wrath, and `GetChannelName` stays 0. `SendAddonMessage` CHANNEL refusal is the 3.3.5 contract, not a gap. | PARTIAL |
| WM_Multiclass | No missing native found in the audited files. Secure action-button click execution and FrameXML dependencies remain unproven. | NO RUST GAP FOUND / PARTIAL runtime |
| WMQuestieCompat | No missing native found. Depends on `ADDON_LOADED`/`PLAYER_LOGIN` and Questie's own database. | NO RUST GAP FOUND |
| Bagnon | No missing native found. Container/item shapes match; FrameXML item-button and keyring helpers remain unproven. | NO RUST GAP FOUND |
| Bartender4 | `GetClickFrame`, `SetBindingClick`, `SetOverrideBindingClick`, `ClearOverrideBindings`, `IsHelpfulSpell`, `IsHarmfulSpell` are absent. `WrapScript` bodies are stored and never run; `_onstate-*` handlers are not run by the Rust state-driver path. | BROKEN at source |
| Questie-335 9.5.1 | Second-wave build; not audited in this slice. Existing issue 18 rows remain the evidence. | UNKNOWN |

## WMBridge

| Addon call | Expected 3.3.5 contract | Host owner | Status | Effect |
|---|---|---|---|---|
| `JoinTemporaryChannel(CHANNEL_NAME)` at `WMBridge.lua:118`; the user channel at `:521` | Sends the same join request as `JoinChannelByName` (`ChatFrame_Scripts.cpp:2353-2356`: both call `JoinChannelFromScript`). A later `YOU_JOINED` confirms the slot. | `channel.rs:338-378` claims an unconfirmed `JoinedChannel` but submits no `ChannelCommand::Join`; `GetChannelName` in Wrath returns 0 until `confirmed` (`channel.rs:382-405`). | **PARTIAL/STUB** | The `WMBridgePrivate` channel cannot confirm from this call, so HELLO/KILL/TOWM fall back to self-whisper unless the channel was already confirmed. `/wm` cannot join its user channel either. |
| `SendAddonMessage(PREFIX, payload, "CHANNEL", channelId)` at `WMBridge.lua:141` | 3.3.5 rejects CHANNEL in `SendAddonMessage` (`ChatFrame_Scripts.cpp:880-891`); WMBridge wraps it in `pcall` and falls back to WHISPER at `:150-153`. | `addon_message.rs:165-168` raises `Unknown addon chat type` for CHANNEL, matching the reference. | **not a gap** | The fallback is the intended path. The host's documented branch is correct; no CHANNEL send should be added for this server. |
| `ChatFrame_AddMessageEventFilter` at `WMBridge.lua:654-657`; `ChatFrame_RemoveChannel` at `:76` | FrameXML filter and channel-window helpers. | No Rust registration. | **FRAMEXML** | Cosmetic chat filtering only. Not proven with the loaded 3.3.5 `ChatFrame.lua`. |
| `COMBAT_LOG_EVENT_UNFILTERED` at `WMBridge.lua:603,643` | Wrath tuple order: timestamp, subevent, source GUID/name/flags, dest GUID/name/flags. WMBridge reads only `PARTY_KILL`. | `crates/benilla-app/src/ui_script/wrath_combat_log_feed.rs:445` and the surrounding feed tests. | **NO RUST GAP FOUND** | The producer exists; live delivery and the addon's KILL send are unverified. |
| `GetContainerItemInfo`, `GetInventoryItemTexture`, `GetInventoryItemLink`, `PickupContainerItem`, `PickupInventoryItem`, `ClearCursor`, `CursorHasItem`, `hooksecurefunc` | Enchanting-stone frame, its cursor pickup and its post-hooks. | `container.rs:1437`, `char_stats.rs:1195/1216`, `cursor.rs`, `posthook.rs:29-70`. | **NO RUST GAP FOUND** | Source names and shapes are present; the stone workflow is not loaded in this audit. |

The WMBridge `transport=CHANNEL` tag is composed before `sendPayload` chooses a lane
(`WMBridge.lua:149-175`). The host rewrites a stale CHANNEL tag on the WHISPER fallback
(`addon_message.rs:150-160`). That is a host accommodation, not a substitute for the missing
temporary-channel join.

## WM_Multiclass and its loaded files

The TOC loads `WM_Multiclass.lua`, `WM_MulticlassSpellbook.lua`, `WM_MulticlassResources.lua`,
`WM_MulticlassBonusXp.lua`, `WM_MulticlassHunt.lua` and the three `WM_Spellmaking*.lua`
files. No 3.3.5 native used by these files was found missing.

| File / call | Expected contract | Host owner | Status |
|---|---|---|---|
| `WM_Multiclass.lua:24-26`: `MulticlassRequest(op, serial, talent, selected, rank, 0)` returning `1` | Native WMC1 admission; one outstanding request. | `multiclass.rs:25`, `wrath_natives.rs:4045-4111`. | **NO RUST GAP FOUND** |
| `WM_Multiclass.lua:202-203`: `MulticlassPoll()` returning one packet or nil | One bounded hex reply per call. | `multiclass.rs:47`, `wrath_natives.rs:4111`. | **NO RUST GAP FOUND** |
| `WM_Multiclass.lua:184,193`: `UnitClass("player")` | Localized class name, token. | `unit.rs` unit/class projection. | **NO RUST GAP FOUND** |
| `WM_Multiclass.lua:210-213`: `UnitPowerMax`/`UnitPower("player", 0/1/3/6)` | Wrath power types including runic power (6). | `wrath_unit.rs:5-43,80-102`; app `wrath_queries.rs:230-251` admits kinds 0..=6. | **NO RUST GAP FOUND** |
| `WM_Multiclass.lua:171`: `GetSpellInfo(spellId)` | Nine-value Wrath shape; icon at 3. | `wrath_spell.rs:200-260`. | **NO RUST GAP FOUND** |
| `WM_MulticlassSpellbook.lua:52-57`: `GetNumSpellTabs`, `GetSpellTabInfo`, `GetSpellLink`, `GetSpellName` | Wrath six-value tab info; spell link/name from the player book. | `spellbook.rs:512-620`, `wrath_spell.rs:232-260`. | **NO RUST GAP FOUND** |
| `WM_MulticlassSpellbook.lua:35`: `PickupSpell(slot, BOOKTYPE_SPELL)`; `InCombatLockdown` | Drag pickup of a known spell; combat gate. | `spellbook.rs:921`, `wrath_natives.rs:2874-2885`. | **NO RUST GAP FOUND** |
| `WM_MulticlassSpellbook.lua:27,83-86`: `SecureActionButtonTemplate` + `SetAttribute("type","spell")` + `SetAttribute("spell", ...)` | A secure button that casts the attributed spell on click. | `secure.rs` admits the template and `object/attributes.rs` stores attributes. Click execution depends on the secure template path. | **PARTIAL / runtime unverified** |
| `WM_MulticlassBonusXp.lua:125,131`: `RaidNotice_AddMessage(RaidWarningFrame, ...)` | FrameXML raid-warning line. | No Rust registration; FrameXML only. The calls are unguarded. | **FRAMEXML dependency** |
| `WM_MulticlassHunt.lua:40-42,98-99`: `GetContainerItemLink`, `GetItemInfo` (11 values), `GetInventoryItemLink`, `UnitIsUnit`, `hooksecurefunc(table, method, hook)` | Bags/inventory scan and item-tooltip decoration. | `container.rs:1415`, `item_stats/wrath.rs:220`, `char_stats.rs:1216`, `unit.rs`, `posthook.rs:48-70` (table + method form). | **NO RUST GAP FOUND** |
| `WM_MulticlassHunt.lua:26,33,45`: `StaticPopup_Show` | FrameXML confirmation dialogs. | FrameXML `StaticPopup.lua`. | **FRAMEXML** |
| `WM_SpellmakingAdvanced.lua:461`: `GetMacroIcons`/`GetMacroItemIcons` | FrameXML/UI icon catalogue. | No Rust registration. The addon guards both with `if` and falls back to five icons. | **FRAMEXML / guarded fallback** |
| `WM_SpellmakingV3.lua`: `SendAddonMessage("WM_FORGE3", ..., "WHISPER", target)`, `GetSpellInfo`, `GetItemInfo`, `GetItemIcon` | Spellwright upload and item/reagent rendering. | `addon_message.rs:150-200` (WHISPER and `WM_FORGE3` chunking), `wrath_spell.rs`, `item_stats/wrath.rs`. | **NO RUST GAP FOUND** |

`UIDropDownMenu_*`, `CloseDropDownMenus` and `SpellBook_GetSpellBookSlot` in the same files are
FrameXML functions, not 3.3.5 natives, so they are not Rust gaps. They still depend on the
loaded interface version.

The separately configured `multiclass_glue.lua` under the WM tree is not a TOC-loaded installed
addon. Its native calls (`MulticlassRequest`/`MulticlassPoll`, `GetCharacterInfo`, the
`CharacterSelect.selectedIndex` field, and `time`) have host owners (`multiclass.rs`,
`glue_select.rs:574`, glue stdlib); `GluePanelButtonTemplate` is GlueXML. This slice did not
load it, so it makes no new gap or runtime claim there.

## WMQuestieCompat

| Call | Contract | Host owner | Status |
|---|---|---|---|
| `CreateFrame("Frame")`, `RegisterEvent("ADDON_LOADED")` / `RegisterEvent("PLAYER_LOGIN")`, `SetScript("OnEvent", ...)` at `WMQuestieCompat.lua:51-64` | A monitor that patches `Questie.Error` once Questie loads. | `object.rs` frame creation; `addons.rs` fires ADDON_LOADED with the folder name; `event.rs`. | **NO RUST GAP FOUND** |
| `Questie.Error`, `Questie.db.char.TrackedQuests`, `Questie.db.char.AutoUntrackedQuests` | Pure Lua table/function access inside Questie. | No host contract. | **NO RUST GAP** |

The filter itself does not call a WoW API. The remaining risk is Questie-335's load order and
its SavedVariables, not the Rust host.

## Bagnon

| Addon call | Expected contract | Host owner | Status |
|---|---|---|---|
| `GetContainerItemInfo` at `itemSlotInfo.lua:18` | Seven Wrath values: texture, count, locked, quality, readable, lootable, link; empty slot = zero values. | `container.rs:1437-1492` (quality `-1` when unknown, link in slot 7). | **NO RUST GAP FOUND** |
| `GetItemInfo(link)` at `itemSlotInfo.lua:22` | Eleven values; quality at 3. | `item_stats/wrath.rs:220-260`. | **NO RUST GAP FOUND** |
| `GetContainerItemCooldown` at `itemEvents.lua:88,119,145` | start, duration, enable. | `container.rs:1359-1390`. | **NO RUST GAP FOUND** |
| `GetContainerNumFreeSlots` at `itemEvents.lua:179` | free, family (two values on Wrath). | `container.rs:915-945`. | **NO RUST GAP FOUND** |
| `GetContainerNumSlots` at `bagSlotInfo.lua:88` | 0 outside Wrath's -2..11 range. | `container.rs:1304-1325`. | **NO RUST GAP FOUND** |
| `GetNumBankSlots` at `bagSlotInfo.lua:61` | count, full flag. | `bank.rs:53-70`. | **NO RUST GAP FOUND** |
| `GetInventoryItemTexture`/`GetInventoryItemCount` at `bagSlotInfo.lua:103-104` | Bank-bag/container inventory slots. | `char_stats.rs:1195-1210,1252-1275`. | **NO RUST GAP FOUND** |
| `GetItemFamily` at `bagSlotInfo.lua:123` | Bag-type bitmask. | `item_stats/wrath.rs:144`. | **NO RUST GAP FOUND** |
| `GetContainerItemQuestInfo` at `components/item.lua:574` | isQuestItem, questID, isActive. | `container.rs:1031-1050`. | **NO RUST GAP FOUND** |
| `GetItemQualityColor` at `components/item.lua:383,400` | r, g, b, hex. | `item_stats.rs:609-635`. | **NO RUST GAP FOUND** |
| `GetKeyRingSize` at `bagSlotInfo.lua:86` | FrameXML keyring size ladder. | No Rust registration; 3.3.5 `ContainerFrame.lua:773` supplies it. | **FRAMEXML** |
| `OpenBackpack`, `ToggleBag`, `ToggleKeyRing`, `OpenAllBags`, `CloseAllBags`, `BankFrame_OnEvent`, `SetItemButton*` | FrameXML bag/button/window helpers. | FrameXML `ContainerFrame.lua`/`ItemButtonTemplate.lua`. | **FRAMEXML** |

No 3.3.5 native used by Bagnon's required path is missing. The remaining Bagnon risk is the
loaded FrameXML item-button/keyring surface and the optional `BagnonDB` cache, not a Rust
registration.

## Bartender4

### Missing natives

| Addon call | Expected contract | Host status | Effect |
|---|---|---|---|
| `GetClickFrame(name)` at `actionbutton.lua:40` | 3.3.5 native (`UIBindings_Scripts.cpp:618-667`) that returns the click frame for a name; Bartender calls it for every action button before setting attributes. | **MISSING** - no `GetClickFrame` registration in `crates/benilla-ui/src/script/` (grep finds none). | `Bartender4.Button:Create` raises on the first button; bar creation cannot complete. This is a load-blocker. |
| `SetBindingClick(key, buttonName, mouseButton)` at `actionbutton.lua:411`, `actionbars.lua:171` | 3.3.5 native (`UIBindings_Scripts.cpp:468,648`). | **MISSING** - only `SetBinding` exists (`keybind.rs:576`). | Binding a non-action bar button errors. |
| `SetOverrideBindingClick(owner, isPriority, key, buttonName, mouseButton)` at `stancebar.lua:74`, `petbar.lua:70`, `actionbars.lua:160` | 3.3.5 native (`UIBindings_Scripts.cpp:586,653`). | **MISSING** - the secure handle helper checks `_G.SetOverrideBindingClick`, but no global is registered (`wrath_security.rs:516-520`). | Stance/pet override bindings error during `ReassignBindings`. |
| `ClearOverrideBindings(owner)` at `stancebar.lua:69`, `petbar.lua:65`, `actionbars.lua:155` | 3.3.5 native (`UIBindings_Scripts.cpp:200,654`). | **MISSING** - no global registration; the handle helper also checks `_G.ClearOverrideBindings` (`wrath_security.rs:553-555`). | `ReassignBindings` errors before it can set the new override. |
| `IsHelpfulSpell(id, subtype)` / `IsHarmfulSpell(id, subtype)` at `actionbutton.lua:108,111` | 3.3.5 natives (`SpellBookFrame_Scripts.cpp:448,469,1306-1307`). | **MISSING** - no registration; grep finds no host owner. | The auto-assist snippet cannot classify a spell. Currently masked by the `WrapScript` stub below. |

The override-binding family also lacks `SetOverrideBinding` itself, but these addons do not call
that global directly.

### Stubbed secure-handler behavior

| Addon call | Expected contract | Host behavior | Status | Effect |
|---|---|---|---|---|
| `parent:WrapScript(button, "OnDragStart"/"OnReceiveDrag", pre, post)` at `actionbutton.lua:88-99` | Runs the before body around the wrapped handler and the after body after it, inside the secure context. | `secure.rs:566-610` validates and stores `SecureWrap` rows; the module states the bodies are never evaluated (`secure.rs:9`), and no event dispatch consumes `model.secure_wraps`. | **STUB** | The post-body `control:RunFor(... UpdateAutoAssist)` never runs; auto-assist state is not refreshed on drag. |
| `RegisterStateDriver(self, "vis", driver)` at `bar.lua:467`, with `_onstate-vis` at `bar.lua:411-419`; `vehicleController` state at `bartender4.lua:185-199` | The driver evaluates the condition and runs `_onstate-<state>`; the bar's Show/Hide/fade logic lives in that handler. | `secure.rs:270-338` evaluates the condition, writes `state-<state>`, and special-cases the literal `visibility` state with Show/Hide. No Rust path looks up or runs `_onstate-<state>`; the only `_onstate` occurrence is a test's manual `RunAttribute` (`wrath_security.rs:793-797`). | **PARTIAL/STUB** | `vis` bars write `state-vis` but do not show/hide/fade; vehicle bindings in `_onstate-vehicle` do not swap. A loaded FrameXML `OnAttributeChanged` path could change this, but it is not proven by the current host tests. |
| Secure-handler `RunFor`/`RunAttribute`/`ChildUpdate` | Methods on a secure handler frame. | Implemented on the restricted frame-handle proxy (`wrath_security.rs:461-486`), and the restricted environment binds `control` to that handle (`wrath_security.rs:183-185`). | **NO GAP on the handle path** | The addon's `control:RunFor` is valid if the wrapped body runs; the blocker is the missing `WrapScript` dispatch. |

### Native calls with a current owner

`GetActionInfo` (`action.rs:441`, three Wrath values), `GetActionTexture` (`action.rs:398`),
`GetActionCooldown`/`IsUsableAction`/`IsActionInRange` (`action.rs:82`), `ActionHasRange`
(`action.rs:92`), `GetShapeshiftFormInfo` (`shapeshift.rs:94`), `GetNumShapeshiftForms`
(`shapeshift.rs:86`), `GetPetActionInfo` (`pet.rs:475`), `GetPetActionCooldown`
(`pet.rs:502`), and `GetBindingKey` (`keybind.rs:612`) are present. They are source matches,
not live passes.

## Questie-335 (second wave)

Questie-335 9.5.1 is the owner-picked exact build for the second wave. This slice did not
re-audit its data tables or its own `QuestieCompat.C_Map`/`C_Timer`/`C_QuestLog` shims. The
existing issue 18 rows remain the current evidence. Its stock calls in the audited
`QuestieCompat.lua` path (`GetQuestLogTitle`, `GetQuestLogLeaderBoard`,
`GetNumQuestLogEntries`, `GetBuildInfo`, `GetQuestLink`) already have host owners in
`quest_log.rs`, `client.rs` and `wrath_natives.rs`; no new claim is made for its tracker UI.

## What is not verified

- No addon was loaded. No Cargo build/test, client, server or database command ran.
- The installed interface's FrameXML/GlueXML chain was not proven complete. Every FRAMEXML row
  depends on it.
- Secure action-button click execution (`WM_MulticlassSpellbook`, Bartender's action buttons)
  was not exercised. The host stores attributes; the click path is FrameXML plus the restricted
  runner.
- No event delivery was exercised: `COMBAT_LOG_EVENT_UNFILTERED`, `ADDON_LOADED`,
  `PLAYER_LOGIN`, `UPDATE_BINDINGS`, `ACTIONBAR_PAGE_CHANGED`, `UPDATE_SHAPESHIFT_FORMS`,
  `PET_BAR_UPDATE`, `PET_BAR_UPDATE_COOLDOWN` and the vehicle events have source owners but no
  addon-level receiver check in this slice.
- No SavedVariables round-trip, load-on-demand, reload or reconnect path was run for any addon.

## Next source slices

1. Register `GetClickFrame` and the used override-binding natives
   (`SetBindingClick`, `SetOverrideBindingClick`, `ClearOverrideBindings`), then load
   Bartender4 alone. `GetClickFrame` is the first hard failure.
2. Make `JoinTemporaryChannel` submit the same join as `JoinChannelByName`, then check
   WMBridge's CHANNEL/WHISPER transport in HELLO.
3. Wire `WrapScript` before/after bodies into the wrapped-script dispatch and run
   `_onstate-<state>` from the state-driver tick; then load Bartender4's visibility/stance
   paths.
4. Register `IsHelpfulSpell`/`IsHarmfulSpell` before exercising the auto-assist snippet.
5. Only after those, run the owner-driven addon behavior checks in issue 12's acceptance list.

## References

- 12340 natives: `WoW/Source/Ui/UIBindings_Scripts.cpp:200,468,586,618,648-667`;
  `WoW/Source/Ui/SpellBookFrame_Scripts.cpp:448,469,1306-1307`;
  `WoW/Source/Ui/ChatFrame_Scripts.cpp:880-891,2353-2356`.
- Host registrations: `crates/benilla-ui/src/script/channel.rs`,
  `addon_message.rs`, `container.rs`, `item_stats/wrath.rs`, `item_stats.rs`,
  `char_stats.rs`, `bank.rs`, `spellbook.rs`, `wrath_spell.rs`, `wrath_unit.rs`,
  `action.rs`, `shapeshift.rs`, `pet.rs`, `keybind.rs`, `secure.rs`,
  `wrath_security.rs`, `posthook.rs`.
- App feeds: `crates/benilla-app/src/ui_script/wrath_combat_log_feed.rs`,
  `ui_script/addons.rs`, `ui_script/lifecycle.rs`.
