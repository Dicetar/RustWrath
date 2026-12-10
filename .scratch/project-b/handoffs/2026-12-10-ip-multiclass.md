# Individual Progression and Multiclass in RustWrath (2026-12-10)

Branch `ip-multiclass`. The owner asked on 2026-12-10 for mod-individual-progression and
mod_multiclass to work fully in the client and be tuned for a solo Souls player with ~1500 bots.
Everything here comes from reading the module source and the client. No Cargo build, no client
launch, no database access (read access was refused), and no worldserver restart.

## Individual Progression: how it works (module source)

- A character's tier (0-18) is the highest hidden quest 66001-66018 it has been rewarded. The module
  rewards these quests silently (`RewardQuest(..., announce=false)`), so no quest text appears.
- Tiers rise on raid boss kills (Ragnaros, Onyxia, Nefarian, C'Thun, Kel'Thuzad 40, Malchezaar,
  Kael'thas, Illidan, Zul'jin, Kil'jaeden, then the Wrath raid bosses), on achievements for those
  kills at login, and on quests: Bang a Gong (4), Chaos and Destruction (5), Into the Breach (8).
  Only kills above elite rank count (`OnPlayerCreatureKill`, `rank > CREATURE_ELITE_NORMAL`); the
  killer and grouped non-bot members in loot range get credit.
- Level cap: 60 below tier 8, 70 below tier 13 (`OnPlayerSetMaxLevel`; XP is zeroed at the cap).
- Phasing (AQ war, Scourge invasion and others) uses server-only auras 89501-89519 (`spell_dbc`).
- `.ip get/set/tele/setbot` is GM-only. A player sees only "Individual Progression: enabled" at
  login and "Progression Level Required = N" when a portal refuses them.

## Individual Progression in our client

- System chat, the area-trigger notice and the boss achievements are all stock paths the client
  already handles.
- The phase auras are absent from the client's Spell.dbc. `wrath_queries.rs::unit_auras` skips
  auras whose spell is not in the catalog, so they show nothing, exactly as on the stock client.
- **Gap found: a player can never see their tier.** Fixed in ALE:
  `integrations/ale/rustwrath_progression.lua`.
  - `.progress` (also `.progression`) for any player: tier, level cap, what is open now, and the
    next gate.
  - When the module records a new tier, a centre-screen notice and a chat line appear. Rewards in
    the first 10 s after login are the module's own login fix-ups and are not announced (this
    also keeps the 1500 bot logins quiet).
  - Optional solo dungeon gates, `SOLO_GATES = false` until the owner picks them (see tuning).
  - Check: `python integrations/ale/audit/progression_test.py` (pip lupa, never Cheat Engine's
    Lua DLL). Both cases pass.

## Multiclass in our client

The native host (U4, `docs/architecture/multiclass-host-2026-11-05.md`) already exists:
WMC1 v3 Request/Poll on opcodes 0x51b/0x51a, the Glue rebirth panel, world talent read/learn,
pushes 6/7/8 (Massacre, bonus XP, Hunt), and the trainer fallback for owned-class rows
(`ui_trainer/multiclass.rs`). `docs/architecture/addon-api-gaps.md` found no missing native
API for `WM_Multiclass`.

- **Gap found: the owner's normal launch never turned it on.** `tools/launch-client.ps1` enabled the
  host only with `-WithMulticlass`, and neither `Launch RustWrath.cmd` nor `-LiveCode` passes it.
  Without it the addon says "Multiclass client extension is missing", there is no Multiclass
  button at character selection, no `/multiclass` talents, no owned-class spellbook, no trainer
  rows for added classes, and the server's Massacre/bonus XP/Hunt pushes are dropped.
  **Fixed:** the launcher now turns the host on by itself when
  `Interface\AddOns\WM_Multiclass\WM_Multiclass.toc` and the Glue script are installed (both are
  on this machine). `-NoMulticlass` keeps it off; `-WithMulticlass` still makes missing files an
  error. Needs a client relaunch (the bridge resource is created at startup); not hot-patchable.
- Server: `Server.log` reports "Multiclass schema v8 ready; rebirth, hunting and persistent bonus
  XP are available", so the running worldserver answers the transport.
- Steps, what drives them, and their state:
  - Pick a class: character selection → Multiclass → refresh → class → Rebirth (Glue ops 1-3).
    Wired; unseen in game.
  - Switch: rebirth is the only switch. Classes accumulate; the original class stays.
  - Spellbook: the `WM_MulticlassSpellbook.lua` class dropdown and learned-spell pages. Natives
    audited; secure button casting unseen in game.
  - Talents: the `/multiclass` window (ops 4/5) shows every owned class's trees. The stock
    talent frame still shows only the original class; that is the addon's design.
  - Trainers: the client groups added-class rows through the owned-class mask from op 4.
  - Resources: the addon's "Resources" frame shows mana/rage/energy/runic for owned classes.
- **Mana for all (mod-rustwrath) does not conflict.** Multiclass writes the owned classes' base
  mana into the class level info (`MulticlassProgression.cpp`, `resources.basemana`), so a
  character who owns a caster class has `GetCreateMana() > 0` and mod-rustwrath leaves it alone.
  A martial-only mix (for example warrior + rogue) has base mana 0 and gets the mod-rustwrath
  pool. Multiclass's `OnPlayerAfterUpdateMaxPower` only clamps. Display: a caster-owning
  character shows mana in both the WM Resources frame and the ManaBars.xml bar. That is a
  duplicate display, not a conflict. mod-rustwrath mana is still unbuilt (S01 batch).
- Rebirth keeps the hidden progression quests 66001-66018 (multiclass README), so the two modules
  agree.

## Tuning proposal (owner's choice; my pick first)

Current `individualProgression.conf`: the power and healing adjustments are all 1 (no Vanilla/TBC
damage or healing penalty), `EnforceGroupRules = 1`, and default raid gates.

1. **Gates: add solo dungeon gates (pick).** Raising the cap above 60 needs MC, Onyxia, BWL, AQ40
   and Naxx40 kills; reaching 80 needs every TBC raid. That is heavy for a solo Souls player, even
   with bots. Config cannot fix it (`CustomProgression` goes through the same "above elite"
   check, and dungeon bosses are rank 1). The ALE gate table, verified against the core's
   creature_template, is: Thaurissan → 1, Wyrmthalak → 2, Drakkisath → 3, Rivendare → 6,
   Gandling → 7, then "Into the Breach" (quest) → 8 / cap 70; Kargath → 9, Kalithresh → 10,
   Murmur → 11, Skyriss → 12, Kael'thas (Magisters' Terrace) → 13 / cap 80. Raids still count.
   Turning it on means setting `SOLO_GATES = true`: live, no restart.
   Other options: keep the raid gates; start every character at tier 8
   (`StartingProgression = 8`, restart); or turn the module off.
2. **`EnforceGroupRules = 0` (pick).** With 1, a Vanilla-tier player can invite random bots only at
   level ≤ 60, and their own alt bots only at exactly the same tier. Progression is personal and
   bots are synced to the leader anyway. Needs a worldserver restart.
3. **Stat penalties: keep them off (decided).** They are already 1.0. A Vanilla 0.x damage or
   healing multiplier would undercut Souls combat tuning.

## Landed / deployed

- `integrations/ale/rustwrath_progression.lua` was copied to `run/lua_scripts` (ALE auto-reload),
  with gates off.
- `tools/launch-client.ps1`: multiclass is on by default when installed.
- No C++ and no config change. Nothing here needs a server rebuild.

## Not verified

Nothing was seen in game. Still to check: `.progress` output; the advance notice at the next tier;
the Multiclass button at character selection; one rebirth (owner-driven); the `/multiclass`
talents; the owned-class spellbook and a cast from it; an added-class trainer; and the Resources
frame.

## Owner decision (2026-12-10): "Yes, both"

- Solo dungeon gates: `SOLO_GATES = true`, copied to `run/lua_scripts`; ALE reloaded 55 scripts
  with no errors.
- `IndividualProgression.EnforceGroupRules = 0` in `run/configs/modules/individualProgression.conf`.
  Backup of the old file: `D:\WOW\WM_BridgeLab\backups\2026-12-10-ip-group-rules`.
- Worldserver restart: SaveAllPlayers from a temporary Lua script, stopped PID 68364, WMI Create
  started PID 69292. Port 8095 came up and all 55 Lua scripts ran. "Multiclass schema v8 ready" is
  in the log. Errors.log has only the usual startup noise.
- Not seen in game: a gate kill, and inviting bots at another tier.

## Polish pass (2026-12-10)

- Gates: removed a wrong level-50/60 requirement. ALE's AddQuest goes through
  `Player::CanAddQuest`, which checks only quest-log space, so a level 58 who kills Drakkisath now
  records tier 3 the way a raid kill would. A full quest log is still refused and told (`.ip set`
  is no way around it from the console: it reads the caller's target). A reward that does not
  record is told to the player and logged with `PrintInfo`.
- Text: the Onyxia and Naxxramas (40) portals refuse silently, so `.progress` now names their entry
  rules (level 50 and the Drakefire Amulet; a Naxxramas attunement quest). Tier 2 no longer claims
  to open Blackwing Lair again. Tier 12 names the Isle of Quel'Danas and Magisters' Terrace (the
  module gates both at 12; the Kael'thas gate needs it).
- Known differences from the module's own path: ALE's RewardQuest announces, so a gate kill also
  prints "Progression Quest completed."; ProgressionLimit (0) is not read.
- Launcher: the auto-enable rule is the function `Test-MulticlassAutoEnable`, tested by
  `tools/launch-client-multiclass.tests.ps1` (8 cases). The existing startup-marker test still
  passes, and the real install resolves to "on".
- Multiclass audit, no change needed:
  - The Glue script uses stock frame calls, `GetCharacterInfo`, `CharacterSelect.selectedIndex`
    and the two natives, which the lifecycle attaches before it loads the script.
  - The spellbook casts through `SecureActionButtonTemplate` → `CastSpellByName("Name(Rank N)")`;
    `by_name.rs` follows the reference parse and has tests.
  - Action-bar cost checks read each spell's own power type (`spell/usable.rs`), so energy and
    rage abilities work on a mana-display character.

## Semi-final polish (2026-12-10): checks against neighbouring features

- Multiclass and Souls stealth (fixed, `rustwrath_souls.lua`): `rogue_rank` and the quieter
  movement share checked `GetClass() == ROGUE`, which stays the character's first class. A
  character who added Rogue through multiclass and learned Stealth got neither the Stealth aura on
  hiding nor the rogue noise share. Both now follow owning a Stealth rank (Stealth comes only from
  Rogue). Deployed; ALE reloaded 57 scripts cleanly.
- Left alone, by design: `rustwrath_dungeon_rewards.lua` gear rolls and the charms cooldown spell
  use the first class only, so added classes get no class-specific rewards or cooldown charm.
- Gates vs Nightfall, wandering bosses and the Dungeon Finder: no gate entry appears in another
  script. The Nightlord copies a creature already killed in the run, so a gate-boss copy only
  rises after the real boss has given the tier. Promotions keep a creature's entry. Dungeon Finder
  kills count like any kill. The module's teleport checks gate Outland (map 530), Northrend and
  their raids, not TBC five-player maps; levels keep players out of those anyway.
- Live copies of `rustwrath_progression.lua` and `rustwrath_souls.lua` matched origin/main before
  this deploy.

## Polish round 1 of 3 (2026-12-10)

- Gate kills by a pet or totem now count. A pet or totem killing blow goes to the core's
  `OnPlayerCreatureKilledByPet`, not `OnPlayerCreatureKill`, so a hunter's or warlock's pet
  finishing a gate boss gave no tier. ALE event 58 (PLAYER_EVENT_ON_PET_KILL) now runs the same
  handler for the owner. A guardian or summon finish (for example an alchemy summon) still gives
  none. ALE creature death events were ruled out: binding them swaps in ALE's AI and would drop the
  bosses' own C++ scripts.
- Group credit also requires the same instance id, not only the same map.
- Tests: pet-kill and other-instance cases added; `off OK`, `on OK`. Deployed; 58 scripts, clean.
- Startup noise: `Multiclass.Massacre.ZoneRespawns.Enable` is missing from the live
  mod_multiclass.conf. The default (on) matches the dist file, so behaviour is right; adding the
  line silences the warning at the next restart. Live config left untouched.
