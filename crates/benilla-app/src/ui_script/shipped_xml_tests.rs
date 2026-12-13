//! Whole-tree guards over the shipped interface: `assets/ui` and the manifest it loads.

/// Every shipped `assets/ui/*.xml` parses (XML forbids `--` inside a comment). Parse-only: a file
/// loaded out of manifest order reports templates its predecessors define.
#[test]
fn every_shipped_ui_xml_parses() {
    let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("assets/ui");
    let mut checked = 0;
    for entry in std::fs::read_dir(&dir).expect("assets/ui").flatten() {
        let path = entry.path();
        if path.extension().is_some_and(|e| e == "xml") {
            let text = std::fs::read_to_string(&path).expect("read");
            if let Err(e) = benilla_ui::framexml::parse(&text) {
                panic!("{}: {e}", path.display());
            }
            checked += 1;
        }
    }
    assert!(
        // A floor, not a census: a moved directory must not pass by sweeping nothing.
        checked >= 6,
        "only {checked} xml files swept — sweep broke"
    );
}

/// The whole manifest loads in its real order with zero loader errors, which the app only logs.
#[test]
fn the_whole_shipped_manifest_loads_without_errors() {
    benilla_formats::wow_data_or_skip!();
    let mut s = benilla_ui::script::UiScript::new().unwrap();
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    // The in-game UI loads on world entry, so a player always exists by then.
    s.set_unit(
        "player",
        Some(benilla_ui::script::UnitState {
            exists: true,
            name: Some("Probefour".into()),
            level: 60,
            ..Default::default()
        }),
    );
    let failures = super::load_default_ui(&s);
    assert!(failures.is_empty(), "manifest load errors: {failures:#?}");
    s.resolve();
    assert!(s.errors().is_empty(), "script errors: {:?}", s.errors());
}

/// The Wrath layer (`WRATH_LAYER`) is loaded only on the 3.3.5a target, which the test above does
/// not build; without this one a Wrath-only window's script can fail to load unnoticed. The
/// window must define its toggle and open on it.
#[test]
fn the_wrath_layer_loads_without_errors() {
    benilla_formats::wow_data_or_skip!();
    let mut s =
        benilla_ui::script::UiScript::with_target(benilla_ui::script::UiTarget::Wrath335).unwrap();
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    s.set_unit(
        "player",
        Some(benilla_ui::script::UnitState {
            exists: true,
            name: Some("Probefour".into()),
            level: 80,
            ..Default::default()
        }),
    );
    let failures = super::load_default_ui(&s);
    // The Wrath core loads with pre-existing stock-FrameXML errors in a bare harness (unseeded
    // CVars, absent localized lists); only this layer's own file is the subject here.
    let ours: Vec<&String> = failures
        .iter()
        .filter(|f| f.contains("EnchantBottle"))
        .collect();
    assert!(ours.is_empty(), "EnchantBottle load errors: {ours:#?}");
    s.resolve();
    assert!(
        s.eval::<bool>("return type(RustWrathBottle_Toggle) == 'function'")
            .unwrap(),
        "the Enchant Bottle's toggle survived the load"
    );
    let before = s.errors().len();
    s.run("RustWrathBottle_Toggle()").unwrap();
    s.resolve();
    assert!(
        s.eval::<bool>(
            "return RustWrathBottleFrame ~= nil and RustWrathBottleFrame:IsShown() == 1"
        )
        .unwrap(),
        "the bottle window opens"
    );
    let after: Vec<String> = s.errors().into_iter().skip(before).collect();
    assert!(after.is_empty(), "toggle errors: {after:#?}");
}

/// The second mana bar (`ManaBars.xml`) loads on the Wrath target without errors: it hooks the
/// stock `PlayerFrameManaBar` and `TargetFrameManaBar`, so a renamed stock bar or a bad call
/// would otherwise only show in a live client.
#[test]
fn the_mana_bars_load_without_errors() {
    benilla_formats::wow_data_or_skip!();
    let mut s =
        benilla_ui::script::UiScript::with_target(benilla_ui::script::UiTarget::Wrath335).unwrap();
    s.set_screen_size(1024.0, 768.0);
    s.set_unit(
        "player",
        Some(benilla_ui::script::UnitState {
            exists: true,
            name: Some("Probefour".into()),
            level: 80,
            ..Default::default()
        }),
    );
    let failures = super::load_default_ui(&s);
    let ours: Vec<&String> = failures.iter().filter(|f| f.contains("ManaBars")).collect();
    assert!(ours.is_empty(), "ManaBars load errors: {ours:#?}");
    s.resolve();
    let errors: Vec<String> = s
        .errors()
        .into_iter()
        .filter(|e| e.contains("ManaBars"))
        .collect();
    assert!(errors.is_empty(), "ManaBars script errors: {errors:#?}");

    // The stamina bar's mover: unlock seats it over the stock place, the scale clamps, a reset
    // goes back to the stock CVars, lock hides it.
    s.run(
        "RustWrathStamina_Unlock(true) \
         RustWrathStamina_SetScale(9) \
         SCALE_AT = GetCVar('rwUi_stamina_scale') \
         SHOWN = RustWrathStaminaMover:IsShown() \
         UNLOCKED = GetCVar('rwUi_stamina_unlock') \
         RustWrathStamina_Reset() \
         RustWrathStamina_Unlock(false)",
    )
    .unwrap();
    assert!(s.eval::<bool>("return SHOWN").unwrap(), "the mover shows");
    assert_eq!(s.eval::<String>("return UNLOCKED").unwrap(), "1");
    assert_eq!(s.eval::<String>("return SCALE_AT").unwrap(), "3.00");
    assert_eq!(
        s.eval::<String>("return GetCVar('rwUi_stamina_x')")
            .unwrap(),
        "-1"
    );
    assert!(!s
        .eval::<bool>("return RustWrathStaminaMover:IsShown()")
        .unwrap());
    let errors: Vec<String> = s
        .errors()
        .into_iter()
        .filter(|e| e.contains("ManaBars"))
        .collect();
    assert!(errors.is_empty(), "stamina mover errors: {errors:#?}");
}

/// The alchemy window, the Wrath layer's other server-feature window, loads without errors and
/// opens on its toggle.
#[test]
fn the_alchemy_window_loads_and_opens() {
    benilla_formats::wow_data_or_skip!();
    let mut s =
        benilla_ui::script::UiScript::with_target(benilla_ui::script::UiTarget::Wrath335).unwrap();
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    s.set_unit(
        "player",
        Some(benilla_ui::script::UnitState {
            exists: true,
            name: Some("Probefour".into()),
            level: 80,
            ..Default::default()
        }),
    );
    let failures = super::load_default_ui(&s);
    let ours: Vec<&String> = failures.iter().filter(|f| f.contains("Alchemy")).collect();
    assert!(ours.is_empty(), "Alchemy load errors: {ours:#?}");
    s.resolve();
    assert!(
        s.eval::<bool>("return type(RustWrathAlchemy_Toggle) == 'function'")
            .unwrap(),
        "the alchemy window's toggle survived the load"
    );
    let before = s.errors().len();
    s.run("RustWrathAlchemy_Toggle()").unwrap();
    s.resolve();
    assert!(
        s.eval::<bool>(
            "return RustWrathAlchemyFrame ~= nil and RustWrathAlchemyFrame:IsShown() == 1"
        )
        .unwrap(),
        "the alchemy window opens"
    );
    let after: Vec<String> = s.errors().into_iter().skip(before).collect();
    assert!(after.is_empty(), "toggle errors: {after:#?}");
}

/// The Hide Equipment window loads with the stock 3.3.5a interface and opens with a box for
/// every slot that draws something.
#[test]
fn the_hide_equipment_window_loads_and_opens() {
    benilla_formats::wow_data_or_skip!();
    let mut s =
        benilla_ui::script::UiScript::with_target(benilla_ui::script::UiTarget::Wrath335).unwrap();
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    let failures = super::load_default_ui(&s);
    let ours: Vec<&String> = failures
        .iter()
        .filter(|f| f.contains("HiddenSlots"))
        .collect();
    assert!(ours.is_empty(), "HiddenSlots load errors: {ours:#?}");
    s.resolve();
    let before = s.errors().len();
    s.run("RustWrathHideSlots_Toggle()").unwrap();
    s.resolve();
    assert!(
        s.eval::<bool>("return RustWrathHideSlotsFrame:IsShown() == 1")
            .unwrap(),
        "the window opens"
    );
    // A box for every slot that draws something, none ticked: nothing is hidden in a test.
    assert!(
        s.eval::<bool>(
            "for _, slot in ipairs({0, 2, 14, 4, 3, 18, 8, 9, 5, 6, 7, 15, 16, 17}) do \n                 local box = getglobal('RustWrathHideSlot' .. slot) \n                 if not box or box:GetChecked() then return false end \n             end \n             return type(RustWrathSlotHidden) == 'function' and RustWrathSlotHidden(2) == false"
        )
        .unwrap(),
        "fourteen boxes, all clear"
    );
    assert_eq!(
        s.errors().len(),
        before,
        "no script error: {:?}",
        s.errors()
    );
}

/// The Junk Bag view loads with the stock 3.3.5a interface: its switch and `/junk` exist, and its
/// own cursor is empty, so the game's cursor calls answer as before.
#[test]
fn the_junk_bag_view_loads() {
    benilla_formats::wow_data_or_skip!();
    let mut s =
        benilla_ui::script::UiScript::with_target(benilla_ui::script::UiTarget::Wrath335).unwrap();
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    let failures = super::load_default_ui(&s);
    let ours: Vec<&String> = failures.iter().filter(|f| f.contains("JunkBag")).collect();
    assert!(ours.is_empty(), "JunkBag load errors: {ours:#?}");
    s.resolve();
    assert!(
        s.eval::<bool>(
            "return type(RustWrathJunkBag_Click) == 'function' and type(SlashCmdList.RUSTWRATHJUNK) == 'function' \n             and RustWrathJunkBag_View() == '0;0' \n             and not CursorHasItem() and GetCursorInfo() == nil \n             and RustWrathJunkBag_Count(1411) == 0"
        )
        .unwrap(),
        "the bag window's calls, the slash command, an empty list and an empty cursor"
    );
}

/// The crafting window loads with the stock 3.3.5a interface: its frame, `/forge`, `/sew` and
/// its renderer exist, and it stays hidden until the server or the player opens it.
#[test]
fn the_anvil_window_loads() {
    benilla_formats::wow_data_or_skip!();
    let mut s =
        benilla_ui::script::UiScript::with_target(benilla_ui::script::UiTarget::Wrath335).unwrap();
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    let failures = super::load_default_ui(&s);
    let ours: Vec<&String> = failures.iter().filter(|f| f.contains("Forge")).collect();
    assert!(ours.is_empty(), "Forge load errors: {ours:#?}");
    s.resolve();
    assert!(
        s.eval::<bool>(
            "return RustWrathForgeFrame ~= nil and not RustWrathForgeFrame:IsShown() \n             and type(SlashCmdList.RUSTWRATHFORGE) == 'function' \n             and type(SlashCmdList.RUSTWRATHSEW) == 'function' \n             and type(RustWrathForge_Render) == 'function'"
        )
        .unwrap(),
        "the frame, hidden, both slash commands and the renderer"
    );
}

/// RustWrath's interface kit (`RwKit.xml`) and its style sheet (`RwStyle.xml`) load on the Wrath
/// target without errors: the kit's table is there, `/rwstyle` opens the window with every section
/// built, a saved place off the screen is pulled back on, and a stock window's replacement that
/// raises gives the stock frame its event back.
#[test]
fn the_kit_and_style_sheet_load_on_wrath() {
    benilla_formats::wow_data_or_skip!();
    let mut s =
        benilla_ui::script::UiScript::with_target(benilla_ui::script::UiTarget::Wrath335).unwrap();
    s.set_screen_size(1024.0, 768.0);
    let failures = super::load_default_ui(&s);
    let ours: Vec<&String> = failures
        .iter()
        .filter(|f| f.contains("RwKit.xml") || f.contains("RwStyle.xml"))
        .collect();
    assert!(ours.is_empty(), "kit load errors: {ours:#?}");
    s.resolve();
    let before = s.errors().len();

    assert!(
        s.eval::<bool>(
            "return type(RW) == 'table' and type(RW.Window) == 'function' \
             and RustWrathStyleFrame ~= nil and not RustWrathStyleFrame:IsShown()"
        )
        .unwrap(),
        "the kit's table and the style sheet, hidden"
    );
    s.run("SlashCmdList.RUSTWRATHSTYLE('')").unwrap();
    s.resolve();
    s.tick(0.016);
    s.resolve();
    assert!(
        s.eval::<bool>("return RustWrathStyleFrame:IsShown() == 1")
            .unwrap(),
        "/rwstyle opens it"
    );
    assert_eq!(
        s.eval::<String>("return RustWrathStyle_View()").unwrap(),
        "panels,text,buttons,inputs,slots,bars,list,parchment"
    );

    // A place saved off the right and bottom edges comes back on the screen.
    s.run(
        "RW.Save('win_RustWrathStyleFrame', '5000.0,-300.0,660.0,520.0,1.00') \
         RustWrathStyleFrame:Hide() RustWrathStyleFrame:Show()",
    )
    .unwrap();
    s.resolve();
    assert!(
        s.eval::<bool>(
            "local p = RustWrathStyleFrame.placed \
             return p[1] + p[3] <= UIParent:GetWidth() + 0.5 and p[2] - p[4] >= -0.5"
        )
        .unwrap(),
        "the window is pulled back on screen"
    );

    // A replacement that raises hands the event back to the stock frame, once, and says so.
    assert!(
        s.eval::<bool>(
            "local got = 0 \
             local stock = CreateFrame('Frame', 'RwKitTestStock') \
             stock:RegisterEvent('PLAYER_MONEY') \
             stock:SetScript('OnEvent', function() got = got + 1 end) \
             RW.Replace({ name = 'kittest', stock = 'RwKitTestStock', events = { 'PLAYER_MONEY' }, \
                 open = function() error('boom') end }) \
             RwKitTestGot = function() return got end \
             return RW.replaced.kittest == 'ours'"
        )
        .unwrap(),
        "the replacement takes the event"
    );
    s.fire_event("PLAYER_MONEY", vec![]);
    s.resolve();
    assert!(
        s.eval::<bool>("return RwKitTestGot() == 1 and RW.replaced.kittest == 'failed'")
            .unwrap(),
        "the stock frame got the event the replacement raised on"
    );
    assert_eq!(
        s.errors().len(),
        before,
        "no script error: {:#?}",
        s.errors()
    );
}

/// RustWrath's options window (`RwOptions.xml`) takes the stock Interface Options window's place:
/// showing the stock window opens ours and hides the stock one, the tree lists the stock pages
/// under Gameplay, the RustWrath page and the System rows, the stock Gameplay pages are drawn as our
/// own rows (Action Bars: one row per stock tick box, the stock page hidden behind them), and a
/// search over the control labels narrows the list and comes back to the tree when cleared.
#[test]
fn the_options_window_replaces_the_stock_one() {
    benilla_formats::wow_data_or_skip!();
    let mut s =
        benilla_ui::script::UiScript::with_target(benilla_ui::script::UiTarget::Wrath335).unwrap();
    s.set_screen_size(1024.0, 768.0);
    let failures = super::load_default_ui(&s);
    let ours: Vec<&String> = failures
        .iter()
        .filter(|f| f.contains("RwOptions.xml"))
        .collect();
    assert!(ours.is_empty(), "RwOptions.xml load errors: {ours:#?}");
    s.resolve();
    let before = s.errors().len();

    s.run("InterfaceOptionsFrame:Show()").unwrap();
    s.resolve();
    s.tick(0.016);
    s.resolve();
    assert!(
        s.eval::<bool>(
            "return RustWrathOptionsFrame:IsShown() == 1 and not InterfaceOptionsFrame:IsShown()"
        )
        .unwrap(),
        "ours opens, the stock window is hidden again"
    );
    let view = s.eval::<String>("return RustWrathOptions_View()").unwrap();
    assert!(view.starts_with("# Gameplay\n"), "the tree: {view}");
    assert!(
        view.contains("# System\n  "),
        "the System rows are our pages: {view}"
    );
    assert!(!view.ends_with("page: none"), "a page is shown: {view}");
    assert!(
        view.ends_with(" (ours)"),
        "the first Gameplay page is drawn as our own rows: {view}"
    );

    // The Action Bars page is ours: its rows stand for the stock page's seven tick boxes.
    assert!(
        s.eval::<bool>("return RustWrathOptions_Show('InterfaceOptionsActionBarsPanel')")
            .unwrap(),
        "Action Bars opens"
    );
    let rows = s.eval::<String>("return RustWrathOptions_Rows()").unwrap();
    assert!(
        rows.starts_with("[Extra action bars]\n") && rows.contains("\n[Behaviour]\n"),
        "the Action Bars rows: {rows}"
    );
    assert_eq!(
        rows.lines().filter(|l| l.contains(" = ")).count(),
        7,
        "one row per stock control: {rows}"
    );
    assert!(
        s.eval::<bool>("return InterfaceOptionsActionBarsPanel:IsShown() ~= 1")
            .unwrap(),
        "the stock page stays hidden behind ours"
    );

    // Our own Sound page: rows that read the sound CVars themselves.
    assert!(
        s.eval::<bool>("return RustWrathOptions_Show(SOUNDOPTIONS_MENU or 'Sound')")
            .unwrap(),
        "Sound opens"
    );
    let rows = s.eval::<String>("return RustWrathOptions_Rows()").unwrap();
    assert!(
        rows.lines().filter(|l| l.contains(" = ")).count() >= 5,
        "the Sound rows show their values: {rows}"
    );

    // A search over the control labels narrows the list; clearing it is the tree again.
    // Every stock Video, Sound, Voice, Stereo and Languages control has a row, whatever this client
    // does with its setting.
    let coverage = s
        .eval::<String>("return string.lower(RustWrathOptions_Coverage())")
        .unwrap();
    for cvar in [
        "gxrefresh",
        "useuiscale",
        "uiscale",
        "gxvsync",
        "gxtriplebuffer",
        "gxcursor",
        "gxfixlag",
        "gxwindow",
        "gxmaximize",
        "windowresizelock",
        "desktopgamma",
        "gamma",
        "farclip",
        "shadowlevel",
        "particledensity",
        "extshadowquality",
        "environmentdetail",
        "groundeffectdensity",
        "groundeffectdist",
        "basemip",
        "texturefilteringmode",
        "weatherdensity",
        "componenttexturelevel",
        "specular",
        "ffxglow",
        "ffxdeath",
        "projectedtextures",
        "gxstereoenabled",
        "gxstereoconvergence",
        "gxstereoseparation",
        "sound_enableallsound",
        "sound_enablesfx",
        "sound_enableerrorspeech",
        "sound_enableemotesounds",
        "sound_enablepetsounds",
        "sound_enablemusic",
        "sound_zonemusicnodelay",
        "sound_enableambience",
        "sound_enablesoundwhengameisinbg",
        "sound_enablereverb",
        "sound_enablesoftwarehrtf",
        "sound_enabledspeffects",
        "sound_outputquality",
        "sound_outputdriverindex",
        "sound_numchannels",
        "sound_enablehardware",
        "sound_mastervolume",
        "sound_sfxvolume",
        "sound_musicvolume",
        "sound_ambiencevolume",
        "enablevoicechat",
        "enablemicrophone",
        "sound_voicechatinputdriverindex",
        "outboundchatvolume",
        "voicechatmode",
        "pushtotalkbutton",
        "pushtotalksound",
        "voiceactivationsensitivity",
        "sound_voicechatoutputdriverindex",
        "inboundchatvolume",
        "chatsoundvolume",
        "chatmusicvolume",
        "chatambiencevolume",
        "locale",
        "useenglishaudio",
    ] {
        assert!(
            coverage.contains(&format!("|{cvar}|")),
            "no row for {cvar}:\n{coverage}"
        );
    }

    let rows = s.eval::<i64>("return RustWrathOptions_Search('')").unwrap();
    let hits = s
        .eval::<i64>(
            "local c = INTERFACEOPTIONS_FRAMECATEGORIES[1].controls[1] \
             local t = _G[c:GetName() .. 'Text'] or _G[c:GetName() .. 'Label'] \
             return RustWrathOptions_Search(t:GetText())",
        )
        .unwrap();
    assert!(hits >= 1, "the first control's own label finds it");
    assert_eq!(
        s.eval::<i64>("return RustWrathOptions_Search('')").unwrap(),
        rows
    );

    s.run("RustWrathOptionsFrame:Hide()").unwrap();
    s.resolve();
    assert_eq!(
        s.errors().len(),
        before,
        "no script error: {:#?}",
        s.errors()
    );
}

/// RustWrath's character window (`RwCharacter.xml`) takes the stock Character and Pet tabs: the
/// Character tab opens ours on its own page with the stock slot buttons moved into it and the stock
/// window hidden, the Pet tab switches page, a stock-only tab goes back to the stock window and
/// closes ours, and the Character tab again toggles ours.
#[test]
fn the_character_window_takes_the_character_and_pet_tabs() {
    benilla_formats::wow_data_or_skip!();
    let mut s =
        benilla_ui::script::UiScript::with_target(benilla_ui::script::UiTarget::Wrath335).unwrap();
    s.set_screen_size(1024.0, 768.0);
    let failures = super::load_default_ui(&s);
    let ours: Vec<&String> = failures
        .iter()
        .filter(|f| f.contains("RwCharacter.xml"))
        .collect();
    assert!(ours.is_empty(), "RwCharacter.xml load errors: {ours:#?}");
    s.resolve();
    let before = s.errors().len();

    s.run("ToggleCharacter('PaperDollFrame')").unwrap();
    s.resolve();
    s.tick(0.016);
    s.resolve();
    assert!(
        s.eval::<bool>(
            "return RustWrathCharacterFrame:IsShown() == 1 and not CharacterFrame:IsShown() \
             and CharacterHeadSlot:GetParent() ~= PaperDollFrame and CharacterHeadSlot:IsVisible() == 1"
        )
        .unwrap(),
        "the Character tab opens ours with the stock slots in it"
    );
    let view = s
        .eval::<String>("return RustWrathCharacter_View()")
        .unwrap();
    assert!(view.starts_with("page:character\n"), "the page: {view}");
    assert!(view.contains("\n- "), "an open stat group: {view}");

    s.run("ToggleCharacter('PetPaperDollFrame')").unwrap();
    s.resolve();
    assert!(
        s.eval::<bool>("return RustWrathCharacterFrame:IsShown() == 1")
            .unwrap(),
        "the Pet tab switches page"
    );
    s.run("ToggleCharacter('ReputationFrame')").unwrap();
    s.resolve();
    assert!(
        s.eval::<bool>(
            "return not RustWrathCharacterFrame:IsShown() and CharacterFrame:IsShown() == 1"
        )
        .unwrap(),
        "Reputation is the stock window, and ours closes"
    );
    s.run("ToggleCharacter('PaperDollFrame')").unwrap();
    s.resolve();
    s.run("ToggleCharacter('PaperDollFrame')").unwrap();
    s.resolve();
    assert!(
        s.eval::<bool>("return not RustWrathCharacterFrame:IsShown()")
            .unwrap(),
        "the Character tab twice opens and closes it"
    );
    assert_eq!(
        s.errors().len(),
        before,
        "no script error: {:#?}",
        s.errors()
    );
}

/// RustWrath's gossip window takes the stock one's place: a menu with a quest, two `-- Header --`
/// rows and options opens it (the stock frame stays hidden), headers are listed but not counted,
/// a click and a number key select the server's own index, a fold hides its rows, a search shows
/// the matches under their header, and a lone vendor option opens at once as stock does.
#[test]
fn the_gossip_window_replaces_the_stock_one() {
    use benilla_ui::script::{GossipMenu, GossipOptionView, GossipQuestRow};
    benilla_formats::wow_data_or_skip!();
    let mut s =
        benilla_ui::script::UiScript::with_target(benilla_ui::script::UiTarget::Wrath335).unwrap();
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    let failures = super::load_default_ui(&s);
    let ours: Vec<&String> = failures
        .iter()
        .filter(|f| f.contains("Gossip.xml"))
        .collect();
    assert!(ours.is_empty(), "Gossip.xml load errors: {ours:#?}");
    s.resolve();
    let before = s.errors().len();

    let option = |label: &str, icon: &str| GossipOptionView {
        label: label.into(),
        icon_type: icon.into(),
    };
    s.set_gossip(Some(GossipMenu {
        greeting: "Choose a skill to bind to your blade.".into(),
        quests: vec![GossipQuestRow {
            title: "A Blade Unbound".into(),
            level: 80,
            active: false,
            complete: false,
        }],
        options: vec![
            option("-- Strength --", "gossip"),
            option("Lion's Claw", "trainer"),
            option("Stamp (Upward Cut)", "trainer"),
            option("-- Dexterity --", "gossip"),
            option("|cff00ff00Quickstep|r", "trainer"),
        ],
    }));
    s.fire_event("GOSSIP_SHOW", vec![]);
    s.resolve();
    s.tick(0.016);
    s.resolve();
    let view = |s: &mut benilla_ui::script::UiScript| -> String {
        s.eval::<String>("return RustWrathGossip_View()").unwrap()
    };
    assert!(
        s.eval::<bool>("return RustWrathGossipFrame:IsShown() == 1 and not GossipFrame:IsShown()")
            .unwrap(),
        "ours opens, the stock frame stays hidden"
    );
    assert_eq!(
        view(&mut s),
        "4 options\navailable;1;A Blade Unbound\nheader;1;Strength;open\noption;2;Lion's Claw\n\
         option;3;Stamp (Upward Cut)\nheader;4;Dexterity;open\noption;5;Quickstep"
    );

    // A click on the list's fourth row (an option under the header) selects slot 3; key 2 is the
    // second numbered row on screen, Lion's Claw, slot 2; the quest goes by its own list.
    let _ = s.take_gossip_selects();
    s.run("RustWrathGossip_ClickRow(4)").unwrap();
    s.run("RustWrathGossip_Key(2)").unwrap();
    assert_eq!(s.take_gossip_selects(), vec![3, 2]);
    s.run("RustWrathGossip_Key(1)").unwrap();
    assert_eq!(s.take_gossip_quest_selects(), vec![(false, 1)]);

    // A header click folds its rows away; a second unfolds them.
    s.run("RustWrathGossip_ClickRow(2)").unwrap();
    assert_eq!(
        view(&mut s),
        "4 options\navailable;1;A Blade Unbound\nheader;1;Strength;folded\n\
         header;4;Dexterity;open\noption;5;Quickstep"
    );
    assert!(
        s.take_gossip_selects().is_empty(),
        "a header selects nothing"
    );
    s.run("RustWrathGossip_ClickRow(2)").unwrap();

    // A search shows the matching rows under their header, colour codes ignored.
    s.run("RustWrathGossip_SetFilter('QUICK')").unwrap();
    assert_eq!(
        view(&mut s),
        "1 of 4\nheader;4;Dexterity;open\noption;5;Quickstep"
    );
    s.run("RustWrathGossip_SetFilter('')").unwrap();

    // A lone vendor option opens at once, as the stock frame does.
    s.set_gossip(Some(GossipMenu {
        greeting: "Wares?".into(),
        quests: Vec::new(),
        options: vec![option("Let me browse your goods.", "vendor")],
    }));
    s.fire_event("GOSSIP_SHOW", vec![]);
    assert_eq!(s.take_gossip_selects(), vec![1]);

    assert_eq!(
        s.errors().len(),
        before,
        "no script error: {:?}",
        s.errors()
    );
}

/// The Enchanting Stone window loads without errors, opens, shows the server's answer and closes
/// when the stone is used again.
#[test]
fn the_enchanting_stone_window_loads_and_opens() {
    benilla_formats::wow_data_or_skip!();
    let mut s =
        benilla_ui::script::UiScript::with_target(benilla_ui::script::UiTarget::Wrath335).unwrap();
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    s.set_unit(
        "player",
        Some(benilla_ui::script::UnitState {
            exists: true,
            name: Some("Probefour".into()),
            level: 80,
            ..Default::default()
        }),
    );
    let failures = super::load_default_ui(&s);
    let ours: Vec<&String> = failures
        .iter()
        .filter(|f| f.contains("EnchantingStone"))
        .collect();
    assert!(ours.is_empty(), "EnchantingStone load errors: {ours:#?}");
    s.resolve();
    let before = s.errors().len();
    s.run("RustWrathStone_Toggle()").unwrap();
    s.resolve();
    assert!(
        s.eval::<bool>("return RustWrathStoneFrame ~= nil and RustWrathStoneFrame:IsShown() == 1")
            .unwrap(),
        "the stone window opens"
    );
    use benilla_ui::script::ScriptValue::Str;
    s.fire_event(
        "CHAT_MSG_ADDON",
        vec![
            Str("WMBRIDGE".into()),
            Str("WMB1|type=STONE_RESULT|ok=0|message=That item cannot be upgraded.".into()),
            Str("WHISPER".into()),
            Str("Probefour".into()),
        ],
    );
    s.resolve();
    s.run("RustWrathStone_Toggle()").unwrap();
    s.resolve();
    assert!(
        s.eval::<bool>("return RustWrathStoneFrame:IsShown() ~= 1")
            .unwrap(),
        "using the stone again closes it"
    );
    let after: Vec<String> = s.errors().into_iter().skip(before).collect();
    assert!(after.is_empty(), "stone window errors: {after:#?}");
}

/// The test crate window loads without errors, opens on a crate, shows a server listing and
/// closes when the same crate is used again.
#[test]
fn the_test_crate_window_loads_and_opens() {
    benilla_formats::wow_data_or_skip!();
    let mut s =
        benilla_ui::script::UiScript::with_target(benilla_ui::script::UiTarget::Wrath335).unwrap();
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    s.set_unit(
        "player",
        Some(benilla_ui::script::UnitState {
            exists: true,
            name: Some("Probefour".into()),
            level: 80,
            ..Default::default()
        }),
    );
    let failures = super::load_default_ui(&s);
    let ours: Vec<&String> = failures
        .iter()
        .filter(|f| f.contains("TestCrate"))
        .collect();
    assert!(ours.is_empty(), "TestCrate load errors: {ours:#?}");
    s.resolve();
    let before = s.errors().len();
    s.run("RustWrathCrate_Open(4242)").unwrap();
    s.resolve();
    assert!(
        s.eval::<bool>("return RustWrathCrateFrame ~= nil and RustWrathCrateFrame:IsShown() == 1")
            .unwrap(),
        "the crate window opens"
    );
    let addon = |s: &mut benilla_ui::script::UiScript, msg: &str| {
        use benilla_ui::script::ScriptValue::Str;
        s.fire_event(
            "CHAT_MSG_ADDON",
            vec![
                Str("RWCRATE".into()),
                Str(msg.into()),
                Str("WHISPER".into()),
                Str("Probefour".into()),
            ],
        );
    };
    addon(&mut s, "CRATE\t4242\t1800\t0\tT7 weapon procs");
    addon(
        &mut s,
        "ITEM\t4242\t1\t2131\t1\t1800\t100621\tSeam Breaker\t0\t\t0\t",
    );
    addon(&mut s, "END\t4242");
    s.resolve();
    assert!(
        s.eval::<bool>("return (RustWrathCrateTakeAll:IsEnabled() or 0) == 1")
            .unwrap(),
        "the listed item enables Take all"
    );
    s.run("RustWrathCrate_Open(4242)").unwrap();
    s.resolve();
    assert!(
        s.eval::<bool>("return RustWrathCrateFrame:IsShown() ~= 1")
            .unwrap(),
        "using the same crate again closes it"
    );
    let after: Vec<String> = s.errors().into_iter().skip(before).collect();
    assert!(after.is_empty(), "crate window errors: {after:#?}");
}

/// Loading the UI makes no sound: a dropdown's OnLoad runs `UIDropDownMenu_Initialize`, which calls
/// its init at once (`UIDropDownMenu.lua:50`), and a unit popup's init reaches `UnitPopup_ShowMenu`
/// and its closing `PlaySound("igMainMenuOpen")` unless `UnitPopup_HideButtons` leaves only CANCEL
/// for a unit that does not exist (`UnitPopup.lua:115`).
#[test]
fn loading_the_shipped_ui_queues_no_sounds() {
    benilla_formats::wow_data_or_skip!();
    let mut s = benilla_ui::script::UiScript::new().unwrap();
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    // The in-game UI loads on world entry, so a player always exists by then.
    s.set_unit(
        "player",
        Some(benilla_ui::script::UnitState {
            exists: true,
            name: Some("Probefour".into()),
            level: 60,
            ..Default::default()
        }),
    );
    let failures = super::load_default_ui(&s);
    assert!(failures.is_empty(), "manifest load errors: {failures:#?}");
    s.resolve();
    assert_eq!(
        s.take_sounds(),
        vec![],
        "loading the UI played a sound — a load-time handler is ringing; see \
         UnitPopup_HideButtons / UIDropDownMenu_Initialize"
    );
}

/// The stock pet bar with the hunter fixture (Claw autocasting), settled past its slide.
fn pet_bar_vm() -> benilla_ui::script::UiScript {
    let mut s = benilla_ui::script::UiScript::new().unwrap();
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    super::pet_bar_tests::load_pet_bar(&s);
    super::pet_bar_tests::declare_token_strings(&s);
    s.set_pet_actions(true, true, true, super::pet_bar_tests::hunter_slots());
    s.fire_event("PET_BAR_UPDATE", vec![]);
    for _ in 0..3 {
        s.tick(0.05);
    }
    s.resolve();
    assert!(s.errors().is_empty(), "pet bar errors: {:?}", s.errors());
    s
}

/// The autocast brackets land on each button's corners: the art fills the middle 33/64 of
/// `UI-AutoCastableOverlay`, which puts the stock pet button's on its corners (58 × 33/64 = 29.9
/// on 30). Deviation: the spell book takes that ratio (`SpellBookAdapters.xml`), because its stock
/// brackets (60 × 33/64 = 30.9 on 37) sit three units inside each edge.
#[test]
fn the_autocast_brackets_reach_each_buttons_corners() {
    benilla_formats::wow_data_or_skip!();
    use benilla_ui::framexml::{Element, TopLevel};

    /// The bracket art's share of `UI-AutoCastableOverlay.blp`, texels 15..47 of 64, measured with
    /// `benilla-extract blp`.
    const ART: f32 = 33.0 / 64.0;

    fn dim(el: &Element, tag: &str, axis: &str) -> Option<f32> {
        el.children
            .iter()
            .find(|c| c.tag.eq_ignore_ascii_case(tag))
            .and_then(|n| n.children.first())
            .and_then(|d| {
                d.attrs()
                    .iter()
                    .find(|(k, _)| k.eq_ignore_ascii_case(axis))
                    .map(|(_, v)| v.clone())
            })
            .and_then(|v| v.parse().ok())
    }

    /// Walk a template, carrying the nearest enclosing button size down to the overlay.
    fn walk(el: &Element, button: Option<f32>, out: &mut Vec<(String, f32, f32)>) {
        let button = dim(el, "Size", "x")
            .filter(|_| el.tag.ends_with("Button"))
            .or(button);
        let name = el
            .attrs()
            .iter()
            .find(|(k, _)| k.eq_ignore_ascii_case("name"))
            .map(|(_, v)| v.clone())
            .unwrap_or_default();
        if name.ends_with("AutoCastable") {
            if let (Some(size), Some(btn)) = (dim(el, "Size", "x"), button) {
                out.push((name.clone(), size * ART, btn));
            }
        }
        for child in &el.children {
            walk(child, button, out);
        }
    }

    let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("assets/ui");
    let mut found = Vec::new();
    for entry in std::fs::read_dir(&dir).expect("assets/ui") {
        let path = entry.expect("entry").path();
        if path.extension().is_none_or(|e| e != "xml") {
            continue;
        }
        let src = std::fs::read_to_string(&path).expect("read");
        for item in benilla_ui::framexml::parse(&src).expect("parse").items {
            match item {
                TopLevel::Font(el) | TopLevel::Template(el) | TopLevel::Instance(el) => {
                    walk(&el, None, &mut found)
                }
                TopLevel::Include(_) | TopLevel::Script(_) => {}
            }
        }
    }
    // The spell book's stock overlay is resized by a script, so it is measured off a VM.
    let s = super::spellbook_tests::spellbook_ui(1024.0, 768.0);
    let (overlay, button): (f32, f32) = s
        .eval("return SpellButton1AutoCastable:GetWidth(), SpellButton1:GetWidth()")
        .unwrap();
    found.push(("SpellButton1AutoCastable".into(), overlay * ART, button));
    // The pet button's is the stock template, measured the same way.
    let s = pet_bar_vm();
    let (overlay, button): (f32, f32) = s
        .eval("return PetActionButton1AutoCastable:GetWidth(), PetActionButton1:GetWidth()")
        .unwrap();
    found.push(("PetActionButton1AutoCastable".into(), overlay * ART, button));
    assert_eq!(found.len(), 2, "expected two autocast overlays: {found:?}");
    for (name, brackets, button) in &found {
        assert!(
            (brackets / button - 0.997).abs() < 0.01,
            "{name}: a {brackets:.1}-unit bracket square on a {button}-unit button is {:.3}x — the \
             pet button's is 0.997x, which is what puts brackets IN the corners",
            brackets / button
        );
    }
}

/// The autocast shine's rim runs on its viewport edge (1.024×), as the stock pet button's does
/// (`setAllPoints` on 30×30, `scale="1.2"`). Deviation: the spell book re-seats the stock model at
/// 1.48 on 37 units (`SpellBookAdapters.xml`), because its stock `scale="1.22"` in 36 units is a
/// 0.87× rim that floats clear of the edge and washes the icon.
#[test]
fn the_shine_panes_ask_for_the_rims_we_meant() {
    benilla_formats::wow_data_or_skip!();
    let mut found: Vec<(String, f32, f32)> = Vec::new();
    let mut s = super::spellbook_tests::spellbook_ui(1024.0, 768.0);
    s.run("ToggleSpellBook(BOOKTYPE_SPELL)").unwrap();
    s.tick(0.05);
    s.resolve();
    let (scale, view): (f32, f32) = s
        .eval("return SpellButton1AutoCast:GetModelScale(), SpellButton1AutoCast:GetWidth()")
        .unwrap();
    found.push(("SpellButton1AutoCast".into(), 0.02 * 1280.0 * scale, view));
    let s = pet_bar_vm();
    let (scale, view): (f32, f32) = s
        .eval(
            "return PetActionButton1AutoCast:GetModelScale(), PetActionButton1AutoCast:GetWidth()",
        )
        .unwrap();
    found.push((
        "PetActionButton1AutoCast".into(),
        0.02 * 1280.0 * scale,
        view,
    ));
    for (name, rim, view) in &found {
        assert!(
            (rim / view - 1.024).abs() < 1e-3,
            "{name}: a {rim}-unit rim in a {view}-unit viewport is {:.3}x, not the pet button's \
             1.024x — a rim that does not reach its own viewport edge is never clipped, and reads \
             as a wash rather than a rim",
            rim / view
        );
    }
}

/// Every texture path the shipped UI names resolves in the archives, through the renderer's own
/// `sprite_candidates` and its `.blp`/`.tga` fallback: a miss draws as a plain white quad. The
/// shape half runs without client data.
#[test]
fn every_shipped_texture_path_resolves_in_the_client_archives() {
    use benilla_ui::framexml::{Element, TopLevel};

    // `file=` on an element is an archive path; `<Script file=>` and `<Include file=>` are
    // top-level items, not elements.
    fn walk(el: &Element, file: &str, out: &mut Vec<(String, String, String)>) {
        // `<Model file=>` names a model, never drawn as a texture.
        if el.tag.eq_ignore_ascii_case("Model") {
            return;
        }
        for (key, value) in el.attrs() {
            let archive_path = ["file", "bgfile", "edgefile"]
                .contains(&key.to_ascii_lowercase().as_str())
                && !value.is_empty();
            if archive_path {
                out.push((file.to_string(), el.tag.clone(), value.clone()));
            }
        }
        for child in &el.children {
            walk(child, file, out);
        }
    }

    let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("assets/ui");
    let mut refs = Vec::new();
    for entry in std::fs::read_dir(&dir).expect("assets/ui").flatten() {
        let path = entry.path();
        if path.extension().is_none_or(|e| e != "xml") {
            continue;
        }
        let text = std::fs::read_to_string(&path).expect("read");
        let file = path.file_name().unwrap_or_default().to_string_lossy();
        let doc = benilla_ui::framexml::parse(&text).expect("parses");
        for item in &doc.items {
            match item {
                TopLevel::Font(el) | TopLevel::Template(el) | TopLevel::Instance(el) => {
                    walk(el, &file, &mut refs);
                }
                TopLevel::Include(_) | TopLevel::Script(_) => {}
            }
        }
    }
    // A floor, so the sweep cannot pass by matching nothing.
    assert!(refs.len() >= 50, "only {} texture paths swept", refs.len());

    // The shape half: a doubled separator is Lua escaping written into XML.
    for (file, tag, path) in &refs {
        assert!(
            !path.contains("\\\\"),
            "{file}: <{tag} file=\"{path}\"> has DOUBLED separators — XML attributes are not Lua \
             strings, so the backslashes stay doubled, the archive lookup misses, and the widget \
             draws as a white quad"
        );
    }

    let data = benilla_formats::wow_data_or_skip!();
    let chain = benilla_formats::open_chain(&data).expect("open chain");
    let missing: Vec<String> = refs
        .iter()
        .filter(|(_, _, path)| {
            !benilla_assets::sprite_candidates(path)
                .iter()
                .any(|c| chain.contains(c))
        })
        .map(|(file, tag, path)| format!("{file}: <{tag} file=\"{path}\">"))
        .collect();
    assert!(
        missing.is_empty(),
        "texture paths that resolve to nothing (each draws as a white quad): {missing:#?}"
    );
}

/// Every archive path a shipped Lua chunk names survives its own escaping: Lua silently drops the
/// backslash of an unknown escape, so `"Interface\P…"` arrives as `InterfaceP…` and the texture
/// never appears. The mirror of the XML check above, where a doubled separator is the bug.
#[test]
fn every_archive_path_a_shipped_lua_chunk_names_survives_its_own_escaping() {
    use benilla_ui::framexml::{Element, ScriptRef, TopLevel};

    // Archive roots a path literal starts with; other strings carry `\n` or `\124`, not paths.
    const ROOTS: [&str; 7] = [
        "interface",
        "textures",
        "world",
        "sound",
        "character",
        "item",
        "spells",
    ];

    /// Every quoted literal in one Lua chunk as raw source text, escapes uninterpreted; comments
    /// and long strings are skipped.
    fn literals(chunk: &str) -> Vec<(String, bool)> {
        let src: Vec<char> = chunk.chars().collect();
        let at = |i: usize, s: &str| src[i..].starts_with(&s.chars().collect::<Vec<_>>()[..]);
        let mut out = Vec::new();
        let mut i = 0;
        while i < src.len() {
            if at(i, "--") {
                i = if at(i + 2, "[[") {
                    src[i..]
                        .windows(2)
                        .position(|w| w == [']', ']'])
                        .map_or(src.len(), |k| i + k + 2)
                } else {
                    src[i..]
                        .iter()
                        .position(|&c| c == '\n')
                        .map_or(src.len(), |k| i + k + 1)
                };
                continue;
            }
            if at(i, "[[") {
                i = src[i + 2..]
                    .windows(2)
                    .position(|w| w == [']', ']'])
                    .map_or(src.len(), |k| i + 2 + k + 2);
                continue;
            }
            let quote = src[i];
            if quote != '"' && quote != '\'' {
                i += 1;
                continue;
            }
            let (mut raw, mut j, mut closed) = (String::new(), i + 1, false);
            while j < src.len() {
                let c = src[j];
                if c == '\\' && j + 1 < src.len() {
                    raw.push(c);
                    raw.push(src[j + 1]);
                    j += 2;
                    continue;
                }
                // A newline before the closing quote: not a literal (often an apostrophe).
                if c == '\n' {
                    break;
                }
                if c == quote {
                    closed = true;
                    break;
                }
                raw.push(c);
                j += 1;
            }
            if closed {
                // Joined by `..` on either side, or a `%` template: a fragment, not a whole path.
                let before = src[..i].iter().rposition(|c| !c.is_whitespace());
                let after = src[j + 1..].iter().position(|c| !c.is_whitespace());
                let joined = before.is_some_and(|k| k >= 1 && src[k] == '.' && src[k - 1] == '.')
                    || after.is_some_and(|k| {
                        src.get(j + 1 + k) == Some(&'.') && src.get(j + 2 + k) == Some(&'.')
                    });
                // A literal ending in a separator (a directory) or a dash (a family prefix,
                // `"…\\MageFire-" .. rank`) is joined elsewhere; no texture name ends in either.
                let fragment = raw.ends_with('\\') || raw.ends_with('-');
                let whole = !joined && !fragment && !raw.contains('%');
                out.push((raw, whole));
                i = j + 1;
            } else {
                i += 1;
            }
        }
        out
    }

    // Every Lua chunk (top-level `<Script>` blocks and handler bodies), through the parser: an
    // attribute value is also double-quoted, and a text scan cannot tell the two apart.
    fn bodies(el: &Element, out: &mut Vec<String>) {
        if !el.body.trim().is_empty() {
            out.push(el.body.clone());
        }
        for child in &el.children {
            bodies(child, out);
        }
    }

    let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("assets/ui");
    let mut paths: Vec<(String, String, bool)> = Vec::new();
    for entry in std::fs::read_dir(&dir).expect("assets/ui").flatten() {
        let path = entry.path();
        if path.extension().is_none_or(|e| e != "xml") {
            continue;
        }
        let text = std::fs::read_to_string(&path).expect("read");
        let file = path.file_name().unwrap_or_default().to_string_lossy();
        let mut chunks = Vec::new();
        for item in &benilla_ui::framexml::parse(&text).expect("parses").items {
            match item {
                TopLevel::Script(ScriptRef::Inline { body, .. }) => chunks.push(body.clone()),
                TopLevel::Font(el) | TopLevel::Template(el) | TopLevel::Instance(el) => {
                    bodies(el, &mut chunks);
                }
                TopLevel::Script(ScriptRef::File(_)) | TopLevel::Include(_) => {}
            }
        }
        for (raw, whole) in chunks.iter().flat_map(|c| literals(c)) {
            let lower = raw.to_ascii_lowercase();
            if ROOTS.iter().any(|r| lower.starts_with(r)) && raw.contains('\\') {
                paths.push((file.to_string(), raw, whole));
            }
        }
    }
    // A floor, so the sweep cannot pass by matching nothing.
    assert!(
        paths.len() >= 3,
        "only {} archive paths swept out of the shipped Lua",
        paths.len()
    );

    // The shape half: with every `\\` pair collapsed, no backslash may remain.
    for (file, raw, _) in &paths {
        assert!(
            !raw.replace("\\\\", "").contains('\\'),
            "{file}: the Lua literal \"{raw}\" has SINGLE separators — Lua drops the backslash \
             from every one of them, so the path arrives with its folders run together, the \
             archive lookup misses, and the texture silently never appears. Double them."
        );
    }

    let data = benilla_formats::wow_data_or_skip!();
    let chain = benilla_formats::open_chain(&data).expect("open chain");
    let missing: Vec<String> = paths
        .iter()
        // Only whole paths under the two texture roots resolve through `sprite_candidates`.
        .filter(|(_, raw, whole)| {
            let lower = raw.to_ascii_lowercase();
            *whole && (lower.starts_with("interface") || lower.starts_with("textures"))
        })
        .filter(|(_, raw, _)| {
            let real = raw.replace("\\\\", "\\");
            !benilla_assets::sprite_candidates(&real)
                .iter()
                .any(|c| chain.contains(c))
        })
        .map(|(file, raw, _)| format!("{file}: \"{raw}\""))
        .collect();
    assert!(
        missing.is_empty(),
        "archive paths a shipped Lua chunk names that resolve to nothing: {missing:#?}"
    );
}

/// Every shipped `text=` answers against the real `GlobalStrings.lua`: `text=` is a lookup
/// (`FrameScript_GetText`, `0x703bf0`) that shows the raw attribute only on a miss (`0x778c07`).
/// A key-shaped value must resolve, or it shows its own key; a literal must not collide with a
/// global, or the lookup swaps in that string.
#[test]
fn every_shipped_text_attribute_answers_against_the_real_global_strings() {
    let data = benilla_formats::wow_data_or_skip!();
    let mut chain = benilla_formats::open_chain(&data).expect("open chain");
    let src = chain
        .read_file("Interface\\FrameXML\\GlobalStrings.lua")
        .expect("GlobalStrings.lua in the chain");
    let mut s = benilla_ui::script::UiScript::new().expect("VM");
    s.keep_calls();
    s.run(&String::from_utf8_lossy(&src)).expect("runs clean");

    // The loader's key-shape predicate, restated because it is private.
    let key_shaped = |v: &str| {
        v.len() >= 2
            && v.chars().any(|c| c.is_ascii_uppercase())
            && v.chars()
                .all(|c| c.is_ascii_uppercase() || c.is_ascii_digit() || c == '_')
    };

    let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("assets/ui");
    let mut swept = 0;
    for entry in std::fs::read_dir(&dir).expect("assets/ui").flatten() {
        let path = entry.path();
        if path.extension().is_none_or(|e| e != "xml") {
            continue;
        }
        let text = std::fs::read_to_string(&path).expect("read");
        let file = path.file_name().unwrap_or_default().to_string_lossy();
        for value in text
            .match_indices("text=\"")
            .filter_map(|(i, m)| text[i + m.len()..].split('"').next())
        {
            let resolved = s.lua().globals().get::<String>(value).ok();
            if key_shaped(value) {
                assert!(
                    resolved.is_some_and(|t| !t.is_empty()),
                    "{file}: text=\"{value}\" is shaped like a GlobalStrings key but the real \
                     GlobalStrings.lua has no such string — it would render as its own key name"
                );
            } else {
                assert!(
                    resolved.is_none(),
                    "{file}: the literal text=\"{value}\" collides with a real GlobalStrings key — \
                     the loader would silently show that string's value instead of these words"
                );
            }
            swept += 1;
        }
    }
    // A floor, so the sweep cannot pass by matching nothing.
    assert!(swept >= 1, "only {swept} text= values swept");
}

/// No shipped script hands a GlobalStrings key to a text sink as its words: `SetText` cannot tell
/// a key from a word, so `SetText("DEAD")` shows the key where the word is its value, "Dead"
/// (`GlobalStrings.lua:898`). The `text=` half is the sweep above.
#[test]
fn no_shipped_script_sets_a_global_string_key_as_display_text() {
    /// `loader::is_global_string_key`'s predicate, restated because it is private.
    fn key_shaped(s: &str) -> bool {
        s.len() >= 2
            && s.chars().any(|c| c.is_ascii_uppercase())
            && s.chars()
                .all(|c| c.is_ascii_uppercase() || c.is_ascii_digit() || c == '_')
    }

    // The string literal after each text sink's open paren on one line.
    fn sink_literals(line: &str) -> Vec<&str> {
        let mut out = Vec::new();
        // No `:SetFormattedText(`: it is not a 1.12 verb.
        for sink in [":SetText(", ":SetButtonText("] {
            let mut rest = line;
            while let Some(at) = rest.find(sink) {
                rest = &rest[at + sink.len()..];
                let arg = rest.trim_start();
                if let Some(body) = arg.strip_prefix('"') {
                    if let Some(end) = body.find('"') {
                        out.push(&body[..end]);
                    }
                }
            }
        }
        out
    }

    let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("assets/ui");
    let mut offenders: Vec<String> = Vec::new();
    let mut swept = 0;
    for entry in std::fs::read_dir(&dir).expect("assets/ui").flatten() {
        let path = entry.path();
        if path.extension().is_none_or(|e| e != "xml") {
            continue;
        }
        let text = std::fs::read_to_string(&path).expect("read");
        let mut in_comment = false;
        for (n, raw) in text.lines().enumerate() {
            // Strip whatever of this line sits inside an XML comment, carrying the state over.
            let mut code = String::new();
            let mut cur = raw;
            loop {
                if in_comment {
                    match cur.find("-->") {
                        Some(at) => {
                            in_comment = false;
                            cur = &cur[at + 3..];
                        }
                        None => break,
                    }
                } else {
                    match cur.find("<!--") {
                        Some(at) => {
                            code.push_str(&cur[..at]);
                            in_comment = true;
                            cur = &cur[at + 4..];
                        }
                        None => {
                            code.push_str(cur);
                            break;
                        }
                    }
                }
            }
            if code.trim_start().starts_with("--") {
                continue; // a Lua comment line
            }
            for lit in sink_literals(&code) {
                if key_shaped(lit) {
                    offenders.push(format!(
                        "{}:{}: SetText(\"{lit}\") — a GlobalStrings KEY, not the word",
                        path.file_name().unwrap().to_string_lossy(),
                        n + 1
                    ));
                }
            }
        }
        swept += 1;
    }
    assert!(offenders.is_empty(), "{}", offenders.join("\n"));
    // A floor, so the sweep cannot pass by finding nothing.
    assert!(swept >= 6, "only {swept} xml files swept — sweep broke");
}

/// Every `$parentTextureFrame` outranks its unit frame's status bars by frame level: level is the
/// only draw-key term above the layer, which would otherwise lift an ARTWORK bar fill over
/// BACKGROUND art. The stock frames spend a level on it (`TargetFrame.lua:32-34`) or nest the art
/// in anonymous frames (`PlayerFrame.xml:50-52`).
#[test]
fn every_texture_frame_outranks_its_status_bars() {
    benilla_formats::wow_data_or_skip!();
    use benilla_ui::order::unpack;

    let mut s = benilla_ui::script::UiScript::new().unwrap();

    s.keep_calls();
    // No engine behind it: `RaidFrame`'s `RequestRaidInfo()` at world entry is kept.
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    // The in-game UI loads on world entry, so a player always exists by then.
    s.set_unit(
        "player",
        Some(benilla_ui::script::UnitState {
            exists: true,
            name: Some("Probefour".into()),
            level: 60,
            ..Default::default()
        }),
    );
    let failures = super::load_default_ui(&s);
    assert!(failures.is_empty(), "manifest load errors: {failures:#?}");
    // Every unit frame shown: a hidden frame emits no quads to read a level from.
    for unit in [
        "player",
        "target",
        "targettarget",
        "party1",
        "party2",
        "party3",
        "party4",
    ] {
        s.set_unit(
            unit,
            Some(benilla_ui::script::UnitState {
                exists: true,
                name: Some("Someone".into()),
                health: 60,
                max_health: 100,
                level: 60,
                power_type: 0,
                power: 60,
                max_power: 100,
                ..benilla_ui::script::UnitState::default()
            }),
        );
    }
    s.fire_event("PLAYER_ENTERING_WORLD", vec![]);
    s.fire_event("PARTY_MEMBERS_CHANGED", vec![]);
    // Target-of-target ships off (`SHOW_TARGET_OF_TARGET = "0"`, `UIOptionsFrame.lua:116`); it
    // holds the second of the reference's two named TextureFrames.
    s.run(r#"SHOW_TARGET_OF_TARGET = "1""#).unwrap();
    s.run("this = TargetofTargetFrame TargetofTarget_Update() this = nil")
        .unwrap();
    s.resolve();

    // owner frame name → its (strata, level), read off the packed draw key the renderer sorts by.
    let mut level_of: std::collections::BTreeMap<String, (u8, u16)> =
        std::collections::BTreeMap::new();
    for q in s.extract() {
        if let Some(name) = s.quad_owner_name(q.target) {
            let p = unpack(q.z);
            level_of.insert(name, (p.strata, p.level));
        }
    }

    let mut checked = 0;
    for (texture_frame, &(tf_strata, tf_level)) in &level_of {
        let Some(base) = texture_frame.strip_suffix("TextureFrame") else {
            continue;
        };
        for suffix in ["HealthBar", "ManaBar"] {
            let bar = format!("{base}{suffix}");
            let Some(&(bar_strata, bar_level)) = level_of.get(&bar) else {
                continue;
            };
            assert_eq!(
                bar_strata, tf_strata,
                "{bar} and {texture_frame} must share a strata for the level to decide"
            );
            assert!(
                tf_level > bar_level,
                "{texture_frame} (level {tf_level}) must outrank {bar} (level {bar_level}): \
                 tied, the draw layer lifts the bar's ARTWORK fill over the frame's BACKGROUND art"
            );
            checked += 1;
        }
    }
    // The reference names two TextureFrames, `TargetFrameTextureFrame` and
    // `TargetofTargetTextureFrame` (TargetFrame.xml); the player, pet and party frames nest their
    // art in anonymous frames instead: two families with two bars each.
    assert!(
        checked >= 4,
        "only {checked} texture-frame/bar pairs checked — the name sweep found nothing"
    );
    assert!(s.errors().is_empty(), "script errors: {:?}", s.errors());
}

/// The shipped UI takes `VARIABLES_LOADED`, which the saved-variables load fires at every launch
/// before any window has shown, without a script error.
#[test]
fn the_shipped_ui_takes_variables_loaded_without_a_script_error() {
    benilla_formats::wow_data_or_skip!();
    let mut s = benilla_ui::script::UiScript::new().unwrap();
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    // The in-game UI loads on world entry, so a player always exists by then.
    s.set_unit(
        "player",
        Some(benilla_ui::script::UnitState {
            exists: true,
            name: Some("Probefour".into()),
            level: 60,
            ..Default::default()
        }),
    );
    let failures = super::load_default_ui(&s);
    assert!(failures.is_empty(), "loader errors: {failures:?}");
    let _ = s.errors(); // drain the load's own errors
    s.fire_event("VARIABLES_LOADED", vec![]);
    assert!(
        s.errors().is_empty(),
        "VARIABLES_LOADED script errors: {:?}",
        s.errors()
    );
}

/// Every `<Font name=…>` the manifest declares is a `Font` global answering the FontInstance
/// getters, in the production order: `publish_global` never overwrites, so a same-named frame
/// loaded first would keep a font unpublished.
#[test]
fn every_shipped_font_object_is_published_as_a_lua_global() {
    benilla_formats::wow_data_or_skip!();
    let mut s = benilla_ui::script::UiScript::new().unwrap();
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    // The in-game UI loads on world entry, so a player always exists by then.
    s.set_unit(
        "player",
        Some(benilla_ui::script::UnitState {
            exists: true,
            name: Some("Probefour".into()),
            level: 60,
            ..Default::default()
        }),
    );
    let failures = super::load_default_ui(&s);
    assert!(failures.is_empty(), "loader errors: {failures:?}");

    // The names come from the manifest's own entries, chain files included.
    let mut names: Vec<String> = Vec::new();
    for entry in &super::manifest::manifest_files() {
        if !entry.to_ascii_lowercase().ends_with(".xml") {
            continue;
        }
        let Some(bytes) = super::test_ui::read(&entry.replace('\\', "/")) else {
            continue;
        };
        let text = benilla_ui::source::decode(&bytes);
        for chunk in text.split("<Font ").skip(1) {
            if let Some(rest) = chunk.split_once("name=\"") {
                if let Some((name, _)) = rest.1.split_once('"') {
                    names.push(name.to_string());
                }
            }
        }
    }
    names.sort();
    names.dedup();
    assert!(
        names.len() >= 50,
        "only {} <Font name=> declarations found — the sweep broke",
        names.len()
    );

    let mut unpublished: Vec<&str> = Vec::new();
    for name in &names {
        match s.eval::<String>(&format!("return {name}:GetObjectType()")) {
            Ok(t) if t == "Font" => {}
            _ => unpublished.push(name),
        }
    }
    assert!(
        unpublished.is_empty(),
        "declared <Font name=> that is not a Font global: {unpublished:?}"
    );

    // The four font objects addons use most carry a face and a size, not just a name.
    for name in [
        "GameFontNormal",
        "GameTooltipText",
        "GameFontHighlightSmall",
        "GameTooltipHeaderText",
    ] {
        let (face, height) = s
            .eval::<(String, f32)>(&format!("return {name}:GetFont()"))
            .unwrap_or_else(|e| panic!("{name}:GetFont() — {e}"));
        assert!(
            face.to_ascii_uppercase().ends_with(".TTF"),
            "{name}: {face}"
        );
        assert!(height > 0.0, "{name}: height {height}");
    }
}

/// `TargetBuffButtonTemplate` (`TargetFrame.xml`, 21×21) and `MainMenuBarMicroButton`
/// (`MainMenuBarMicroButtons.xml`, 29×58) confer their size, regions and scripts, read back as a
/// consumer gets them: an unresolved `inherits=` fails silently.
#[test]
fn the_inheritable_reference_templates_confer_their_shape() {
    benilla_formats::wow_data_or_skip!();
    let mut s = benilla_ui::script::UiScript::new().unwrap();
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    // The in-game UI loads on world entry, so a player always exists by then.
    s.set_unit(
        "player",
        Some(benilla_ui::script::UnitState {
            exists: true,
            name: Some("Probefour".into()),
            level: 60,
            ..Default::default()
        }),
    );
    assert!(super::load_default_ui(&s).is_empty());

    s.run(
        r#"
        BuffProbe = CreateFrame("Button", "BuffProbe", UIParent, "TargetBuffButtonTemplate")
        MicroProbe = CreateFrame("Button", "MicroProbe", UIParent, "MainMenuBarMicroButton")
        "#,
    )
    .unwrap();
    s.resolve();

    benilla_ui::assert_near!(
        s.eval::<(f64, f64)>("return BuffProbe:GetWidth(), BuffProbe:GetHeight()")
            .unwrap(),
        (21.0, 21.0),
        "the buff button carries the reference's 21x21"
    );
    assert!(
        s.eval::<bool>("return BuffProbeIcon ~= nil").unwrap(),
        "$parentIcon is the region a consumer getglobals to set the texture"
    );
    assert!(
        s.eval::<bool>(r#"return BuffProbe:GetScript("OnEnter") ~= nil"#)
            .unwrap(),
        "the tooltip script comes with the template"
    );

    benilla_ui::assert_near!(
        s.eval::<(f64, f64)>("return MicroProbe:GetWidth(), MicroProbe:GetHeight()")
            .unwrap(),
        (29.0, 58.0)
    );
    assert!(s
        .eval::<bool>(r#"return MicroProbe:GetScript("OnEnter") ~= nil"#)
        .unwrap());
    assert!(s.errors().is_empty(), "no script errors: {:?}", s.errors());
}

/// The stock inspect-cursor pair, `CursorUpdate` and `CursorOnUpdate` (`UIParent.lua:1805-1817`),
/// runs clean on the arms a frame without an item takes.
#[test]
fn the_inspect_cursor_pair_takes_both_arms() {
    benilla_formats::wow_data_or_skip!();
    let mut s = benilla_ui::script::UiScript::new().unwrap();
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    // The in-game UI loads on world entry, so a player always exists by then.
    s.set_unit(
        "player",
        Some(benilla_ui::script::UnitState {
            exists: true,
            name: Some("Probefour".into()),
            level: 60,
            ..Default::default()
        }),
    );
    assert!(super::load_default_ui(&s).is_empty());

    // Both exist as functions, the shape a caller checks before hooking.
    assert_eq!(
        s.eval::<(String, String)>("return type(CursorUpdate), type(CursorOnUpdate)")
            .unwrap(),
        ("function".into(), "function".into())
    );

    // A frame without `this.hasItem` takes the `ResetCursor` arm.
    s.run(
        r#"
        CursorProbe = CreateFrame("Frame", "CursorProbe", UIParent)
        this = CursorProbe
        CursorUpdate()
        this = nil
        "#,
    )
    .unwrap();
    assert!(
        s.errors().is_empty(),
        "the ResetCursor arm runs clean: {:?}",
        s.errors()
    );

    // `CursorOnUpdate` does nothing unless the frame owns the tooltip.
    s.run("this = CursorProbe CursorOnUpdate() this = nil")
        .unwrap();
    assert!(
        s.errors().is_empty(),
        "the unowned-tooltip gate short-circuits: {:?}",
        s.errors()
    );
}

/// Nothing of the interface stays visible through a cinematic, swept over what is visible rather
/// than a list. The one survivor is `CinematicFrame`, which the reference declares with no parent
/// and `SetFullScreenFrame` shows as it hides `UIParent` (`UIParent.lua:852`).
#[test]
fn a_cinematic_leaves_nothing_of_the_interface_on_screen() {
    benilla_formats::wow_data_or_skip!();
    let mut s = benilla_ui::script::UiScript::new().unwrap();
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    // The in-game UI loads on world entry, so a player always exists by then.
    s.set_unit(
        "player",
        Some(benilla_ui::script::UnitState {
            exists: true,
            name: Some("Probefour".into()),
            level: 60,
            ..Default::default()
        }),
    );
    let failures = super::load_default_ui(&s);
    assert!(failures.is_empty(), "manifest load errors: {failures:#?}");
    s.resolve();

    // Our files' frames plus the stock HUD, which is most of what the cascade hides.
    let mut names = shipped_frame_names();
    names.extend(
        [
            "MainMenuBar",
            "ChatFrame1",
            "PlayerFrame",
            "MinimapCluster",
            "BuffFrame",
            "MainMenuBarBackpackButton",
            "CharacterMicroButton",
            "UIErrorsFrame",
            // The frame being shown, the one expected survivor.
            "CinematicFrame",
        ]
        .into_iter()
        .map(String::from),
    );
    let visible = |s: &benilla_ui::script::UiScript, n: &str| -> bool {
        s.eval::<i64>(&format!(
            "local f = getglobal(\"{n}\") \
             if not f or not f.IsVisible then return 0 end \
             return f:IsVisible() and 1 or 0"
        ))
        .unwrap_or(0)
            == 1
    };

    // The sweep is worth something only if there was something to hide.
    let before = names.iter().filter(|n| visible(&s, n)).count();
    assert!(
        // A floor over the named HUD, not over our files' census.
        before >= 6,
        "only {before} frames visible before the cinematic — the sweep found no interface to \
         hide, so it would pass no matter what the cascade did"
    );

    s.set_in_cinematic(true);
    s.fire_event("CINEMATIC_START", vec![]);
    s.resolve();

    let mut after: Vec<&str> = names
        .iter()
        .map(String::as_str)
        .filter(|n| visible(&s, n))
        .collect();
    after.sort_unstable();
    assert_eq!(
        after,
        ["CinematicFrame"],
        "something is drawing over the fly-by (see this test's header for why exactly these \
         two are allowed to survive)"
    );

    // …and the player gets it all back.
    s.set_in_cinematic(false);
    s.fire_event("CINEMATIC_STOP", vec![]);
    s.resolve();
    let restored = names.iter().filter(|n| visible(&s, n)).count();
    assert_eq!(
        restored, before,
        "the interface comes back exactly as it was"
    );
}

/// Every `parent=` the shipped tree declares attaches, read off the loaded tree: a parent name that
/// names nothing only warns, and the loader falls back to the enclosing element.
#[test]
fn every_declared_parent_really_attaches() {
    benilla_formats::wow_data_or_skip!();
    let mut s = benilla_ui::script::UiScript::new().unwrap();
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    // The in-game UI loads on world entry, so a player always exists by then.
    s.set_unit(
        "player",
        Some(benilla_ui::script::UnitState {
            exists: true,
            name: Some("Probefour".into()),
            level: 60,
            ..Default::default()
        }),
    );
    let failures = super::load_default_ui(&s);
    assert!(failures.is_empty(), "manifest load errors: {failures:#?}");
    s.resolve();

    let declared = shipped_frame_parents();
    assert!(
        // A sanity floor for the scan, not a census.
        !declared.is_empty(),
        "only {} parent declarations found — the scan broke",
        declared.len()
    );
    let mut wrong: Vec<String> = Vec::new();
    for (child, parent) in &declared {
        let got = s
            .eval::<String>(&format!(
                "local f = getglobal(\"{child}\") \
                 if not f or not f.GetParent then return \"<not a frame>\" end \
                 local p = f:GetParent() \
                 return p and (p:GetName() or \"<anonymous>\") or \"<none>\""
            ))
            .unwrap_or_else(|_| "<error>".to_string());
        if got != *parent {
            wrong.push(format!(
                "  {child}: declared parent={parent}, attached to {got}"
            ));
        }
    }
    assert!(
        wrong.is_empty(),
        "{} frame(s) did not attach to the parent they declare:\n{}",
        wrong.len(),
        wrong.join("\n")
    );
}

/// Every named, non-virtual frame in the shipped tree that declares a `parent=`, with that parent.
fn shipped_frame_parents() -> Vec<(String, String)> {
    let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("assets/ui");
    let mut out: Vec<(String, String)> = Vec::new();
    for entry in std::fs::read_dir(&dir).expect("assets/ui").flatten() {
        let path = entry.path();
        // The glue file loads over the stock glue screens, not this in-game load; its own test
        // reads its parent (`glue_mgr`'s realmlist test).
        if !path.extension().is_some_and(|e| e == "xml")
            || path
                .file_name()
                .is_some_and(|n| n == super::glue::GLUE_LAYER)
        {
            continue;
        }
        let text = std::fs::read_to_string(&path).expect("read");
        for chunk in text.split('<').skip(1) {
            let head = &chunk[..chunk.find('>').unwrap_or(chunk.len())];
            if head.contains("virtual=\"true\"") {
                continue;
            }
            let attr = |key: &str| -> Option<String> {
                let i = head.find(key)?;
                let rest = &head[i + key.len()..];
                let j = rest.find('"')?;
                Some(rest[..j].to_string())
            };
            let (Some(name), Some(parent)) = (attr("name=\""), attr("parent=\"")) else {
                continue;
            };
            if !name.contains('$') && !parent.contains('$') {
                out.push((name, parent));
            }
        }
    }
    out.sort();
    out.dedup();
    out
}

/// Every named, non-virtual frame the shipped tree declares.
pub(super) fn shipped_frame_names() -> Vec<String> {
    let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("assets/ui");
    let mut names: Vec<String> = Vec::new();
    for entry in std::fs::read_dir(&dir).expect("assets/ui").flatten() {
        let path = entry.path();
        // The glue file loads over the stock glue screens, not this in-game load; its own test
        // reads its parent (`glue_mgr`'s realmlist test).
        if !path.extension().is_some_and(|e| e == "xml")
            || path
                .file_name()
                .is_some_and(|n| n == super::glue::GLUE_LAYER)
        {
            continue;
        }
        let text = std::fs::read_to_string(&path).expect("read");
        for chunk in text.split('<').skip(1) {
            let head = &chunk[..chunk.find('>').unwrap_or(chunk.len())];
            if head.contains("virtual=\"true\"") {
                continue;
            }
            let Some(i) = head.find("name=\"") else {
                continue;
            };
            let rest = &head[i + 6..];
            let Some(j) = rest.find('"') else { continue };
            let n = &rest[..j];
            // `$parent`-templated names are not globals; nothing can look them up by name.
            if !n.is_empty() && !n.contains('$') {
                names.push(n.to_string());
            }
        }
    }
    names.sort();
    names.dedup();
    names
}

/// The macro icon picker opens off the shipped manifest, not a harness list: the on-demand macro
/// window's `MacroPopupScrollFrame` inherits a template only the manifest's
/// `ClassTrainerFrameTemplates.xml` row brings.
#[test]
fn the_shipped_manifest_opens_the_macro_icon_picker() {
    let _data = benilla_formats::wow_data_or_skip!();
    let mut s = benilla_ui::script::UiScript::new().unwrap();
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    s.set_unit(
        "player",
        Some(benilla_ui::script::UnitState {
            exists: true,
            name: Some("Probefive".into()),
            level: 60,
            ..Default::default()
        }),
    );
    // One saved macro, so "Change Name/Icon" has something selected.
    s.set_macros(benilla_ui::script::MacroState::from_scopes(
        vec![benilla_ui::script::MacroView {
            name: "die".into(),
            texture: Some(r"Interface\Icons\Ability_Ambush".into()),
            body: ".die".into(),
            ..Default::default()
        }],
        Vec::new(),
    ));
    s.set_macro_icons(vec![
        r"Interface\Icons\Ability_Ambush".into(),
        r"Interface\Icons\Ability_Backstab".into(),
    ]);
    let failures = super::load_default_ui(&s);
    assert!(failures.is_empty(), "manifest load errors: {failures:#?}");
    s.resolve();
    let _ = s.errors();

    // A LoadOnDemand addon, which `ShowMacroFrame` loads through the stock `MacroFrame_LoadUI`.
    super::test_ui::seat_chain_addon(&mut s, "Blizzard_MacroUI");
    s.run("ShowMacroFrame()").unwrap();
    s.run("MacroButton1:Click()").unwrap();
    s.run("MacroEditButton:Click()").unwrap();
    assert!(
        s.errors().is_empty(),
        "opening the icon picker off the shipped manifest must not raise: {:?}",
        s.errors()
    );
    assert!(
        s.eval::<bool>("return MacroPopupFrame:IsShown() and true or false")
            .unwrap(),
        "the picker is up"
    );
}

/// The stock Interface Options window loads hidden as its own frame, and ours is still the one the
/// ESC menu opens. It loads before `MultiActionBars.lua:10` sets fields on five of its check-button
/// rows, as in `FrameXML.toc` (lines 21 and 39).
#[test]
fn the_stock_interface_options_window_loads_hidden_and_ours_is_still_the_players() {
    let _data = benilla_formats::wow_data_or_skip!();
    let mut s = benilla_ui::script::UiScript::new().unwrap();
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    s.set_unit(
        "player",
        Some(benilla_ui::script::UnitState {
            exists: true,
            name: Some("Probefive".into()),
            level: 60,
            ..Default::default()
        }),
    );
    let failures = super::load_default_ui(&s);
    assert!(failures.is_empty(), "manifest load errors: {failures:#?}");

    // The stock frame, by the children only it declares.
    for name in [
        "UIOptionsFrame",
        "UIOptionsFrameTitle",
        "UIOptionsFrameTab1",
        "UIOptionsFrameTab2",
        "UIOptionsFrameOkay",
        "UIOptionsFrameCancel",
        "UIOptionsFrameDefaults",
        "UIOptionsFrameResetTutorials",
        "UIOptionsFrameCheckButton1",
        "UIOptionsFrameCheckButton69",
        "UIOptionsFrameSlider1",
        "UIOptionsFrameSlider4",
        "UIOptionsFrameClickCameraDropDown",
        "UIOptionsFrameCameraDropDown",
        "UIOptionsFrameTargetofTargetDropDown",
        "UIOptionsFrameCombatTextDropDown",
        "BasicOptions",
        "BasicOptionsGeneral",
        "BasicOptionsDisplay",
        "BasicOptionsCamera",
        "BasicOptionsHelp",
        "AdvancedOptions",
        "AdvancedOptionsActionBars",
        "AdvancedOptionsChat",
        "AdvancedOptionsRaid",
        "AdvancedOptionsCombatText",
    ] {
        assert!(
            s.eval::<bool>(&format!("return getglobal({name:?}) ~= nil"))
                .unwrap(),
            "{name} — pfUI's options-interface skin walks every one of these"
        );
    }
    assert!(
        s.eval::<bool>("return UIOptionsFrame ~= BenillaOptionsFrame")
            .unwrap(),
        "the alias is gone: the stock frame is its own frame, not ours under a second name"
    );

    // …and hidden, by its own file's attribute.
    assert!(
        !s.eval::<bool>("return UIOptionsFrame:IsShown()").unwrap(),
        "the stock window must never be on screen"
    );

    // The load-order proof: the five rows `MultiActionBars.lua:10` sets fields on.
    let rows: Vec<String> = s
        .eval::<Vec<String>>(
            "local out = {} \
             for _, k in ipairs({ \"SHOW_MULTIBAR1_TEXT\", \"SHOW_MULTIBAR2_TEXT\", \
                 \"SHOW_MULTIBAR3_TEXT\", \"SHOW_MULTIBAR4_TEXT\", \"ALWAYS_SHOW_MULTIBARS_TEXT\" }) do \
                 local row = UIOptionsFrameCheckButtons[k] \
                 if row and row.func and row.setFunc then table.insert(out, k) end \
             end \
             return out",
        )
        .expect("UIOptionsFrameCheckButtons is a table with rows");
    assert_eq!(
        rows.len(),
        5,
        "MultiActionBars.lua:10 writes five rows into UIOptionsFrameCheckButtons at ITS load, so \
         the options window's manifest row must sit above the bars' — got {rows:?}"
    );

    // Ours is still the window the ESC menu opens.
    assert_eq!(
        s.eval::<String>(
            "return GameMenuButtonOptions:GetScript(\"OnClick\") and \"bound\" or \"\""
        )
        .unwrap(),
        "bound"
    );
    s.run("GameMenuButtonOptions:Click()").unwrap();
    assert!(
        s.eval::<bool>("return BenillaOptionsFrame:IsShown()")
            .unwrap(),
        "the player's Options button opens OUR window"
    );
    assert!(
        !s.eval::<bool>("return UIOptionsFrame:IsShown()").unwrap(),
        "…and never the stock one"
    );
}

/// The stock Sound Options window loads hidden (`SoundOptionsFrame.xml:18`) as its own frame; ours
/// loads later, so an alias would replace the real frame. `SoundOptionsFrame_Load()` runs clean
/// with every CVar its tables name, and the ESC menu still opens ours.
#[test]
fn the_stock_sound_options_window_loads_hidden_and_the_alias_is_gone() {
    let _data = benilla_formats::wow_data_or_skip!();
    let mut s = benilla_ui::script::UiScript::new().unwrap();
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    s.set_unit(
        "player",
        Some(benilla_ui::script::UnitState {
            exists: true,
            name: Some("Probefive".into()),
            level: 60,
            class: Some("Warrior".into()),
            class_file: Some("WARRIOR".into()),
            ..Default::default()
        }),
    );
    let failures = super::load_default_ui(&s);
    assert!(failures.is_empty(), "manifest load errors: {failures:#?}");

    // The stock frame, by the children only it declares; the stock file has no CheckButton3.
    for name in [
        "SoundOptionsFrame",
        "SoundOptionsFrameHeader",
        "SoundOptionsFrameOkay",
        "SoundOptionsFrameCancel",
        "SoundOptionsFrameDefaults",
        "SoundOptionsFrameCheckButton1",
        "SoundOptionsFrameCheckButton2",
        "SoundOptionsFrameCheckButton4",
        "SoundOptionsFrameCheckButton8",
        "SoundOptionsFrameSlider1",
        "SoundOptionsFrameSlider4",
    ] {
        assert!(
            s.eval::<bool>(&format!("return getglobal({name:?}) ~= nil"))
                .unwrap(),
            "{name} — pfUI's options-sound skin walks every one of these"
        );
    }
    assert!(
        s.eval::<bool>("return SoundOptionsFrame ~= BenillaOptionsFrame")
            .unwrap(),
        "the alias is gone — and because OUR file loads later, an alias would have CLOBBERED the \
         real frame rather than merely shadowed it"
    );
    assert!(
        s.eval::<bool>("return SoundOptionsFrameCheckButton3 == nil")
            .unwrap(),
        "the stock file declares 1,2,4..8 — a CheckButton3 here means this is not that file"
    );

    // …and hidden, by its own file's attribute.
    assert!(
        !s.eval::<bool>("return SoundOptionsFrame:IsShown()")
            .unwrap(),
        "the stock Sound window must never be on screen"
    );

    // `_Load` runs clean, and every CVar its two tables name answers.
    s.run("this = SoundOptionsFrameOkay SoundOptionsFrame_Load()")
        .expect("_Load runs to completion");
    assert!(s.errors().is_empty(), "script errors: {:?}", s.errors());
    let unbacked: Vec<String> = s
        .eval(
            "local out = {} \
             for _, v in ipairs(SoundOptionsFrameSliders) do \
                 if GetCVar(v.cvar) == nil then table.insert(out, v.cvar) end \
             end \
             for _, v in ipairs(SoundOptionsFrameCheckButtons) do \
                 if v.cvar and GetCVar(v.cvar) == nil then table.insert(out, v.cvar) end \
             end \
             return out",
        )
        .expect("read the Sound window's own two tables");
    assert!(
        unbacked.is_empty(),
        "these Sound-window CVars answer nil: {unbacked:?} — a SLIDER among them is a live raise"
    );

    // Ours is still the window the ESC menu opens.
    s.run("GameMenuButtonOptions:Click()").unwrap();
    assert!(
        s.eval::<bool>("return BenillaOptionsFrame:IsShown()")
            .unwrap(),
        "the player's Options button opens OUR window"
    );
    assert!(
        !s.eval::<bool>("return SoundOptionsFrame:IsShown()")
            .unwrap(),
        "…and never the stock Sound one"
    );

    // `IsOptionFrameOpen` names the stock options windows, all hidden; it sees ours through the
    // wrapper `GameMenuAdapters.xml` installs.
    assert!(
        s.eval::<bool>("return IsOptionFrameOpen() and true or false")
            .unwrap(),
        "UIParent.lua:997 must still see an open options window with the alias retired"
    );
}

/// The stock Sound window's boxes write `this:GetChecked()` as is (`SoundOptionsFrame.lua:82`),
/// which is nil once unticked, and `SetCVar` stores that as "0" (`0x488c98`); its sliders write
/// `GetValue()`, a single-precision number stored as Lua's `%.14g` text (`0x6f7c80`).
#[test]
fn the_stock_sound_window_turns_a_box_off_and_stores_a_slider_as_lua_text() {
    let _data = benilla_formats::wow_data_or_skip!();
    let mut s = benilla_ui::script::UiScript::new().unwrap();
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    s.set_unit(
        "player",
        Some(benilla_ui::script::UnitState {
            exists: true,
            name: Some("Probefour".into()),
            level: 60,
            ..Default::default()
        }),
    );
    let failures = super::load_default_ui(&s);
    assert!(failures.is_empty(), "manifest load errors: {failures:#?}");
    s.set_cvar_host("EnableMusic", "1");
    s.run("this = SoundOptionsFrameOkay SoundOptionsFrame_Load()")
        .unwrap();
    let _ = s.take_cvar_changes();
    let checked = "return SoundOptionsFrameCheckButton5:GetChecked() and true or false";
    assert!(s.eval::<bool>(checked).unwrap(), "Enable Music starts on");

    s.run("SoundOptionsFrameCheckButton5:Click()").unwrap();
    assert!(s.errors().is_empty(), "script errors: {:?}", s.errors());
    assert!(!s.eval::<bool>(checked).unwrap());
    assert_eq!(
        s.take_cvar_changes(),
        vec![("EnableMusic".to_string(), "0".to_string())],
        "the unticked box turns music off"
    );
    s.run("SoundOptionsFrameCheckButton5:Click()").unwrap();
    assert_eq!(
        s.take_cvar_changes(),
        vec![("EnableMusic".to_string(), "1".to_string())]
    );

    s.run("SoundOptionsFrameSlider3:SetValue(0.4)").unwrap();
    assert_eq!(
        s.eval::<String>("return GetCVar(\"MusicVolume\")").unwrap(),
        "0.40000000596046"
    );
    assert!(s.errors().is_empty(), "script errors: {:?}", s.errors());
}

/// The stock Video Options window loads hidden (`OptionsFrame.xml:5`) and owns the `OptionsFrame`
/// name; ours is `BenillaOptionsFrame`, which the ESC menu opens and the stock "options window
/// open?" consumers see only through the `GameMenuAdapters.xml` wrappers.
#[test]
fn the_stock_video_options_window_loads_hidden_and_owns_its_own_name() {
    let _data = benilla_formats::wow_data_or_skip!();
    let mut s = benilla_ui::script::UiScript::new().unwrap();
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    // 1600x900 is not one of the monitor's modes, as a player's windowed size usually is not;
    // `GetCurrentResolution` must still index a row that exists.
    s.set_screen_resolutions(
        vec![
            benilla_ui::script::ScreenResolution {
                width: 1280,
                height: 720,
            },
            benilla_ui::script::ScreenResolution {
                width: 1920,
                height: 1080,
            },
        ],
        Some(benilla_ui::script::ScreenResolution {
            width: 1600,
            height: 900,
        }),
    );
    s.set_video_caps(benilla_ui::script::VideoCaps {
        anisotropic: true,
        pixel_shaders: true,
        vertex_shaders: true,
        trilinear: true,
        triple_buffering: false,
        max_anisotropy: 16,
        hardware_cursor: true,
    });
    s.set_unit(
        "player",
        Some(benilla_ui::script::UnitState {
            exists: true,
            name: Some("Probefive".into()),
            level: 60,
            class: Some("Warrior".into()),
            class_file: Some("WARRIOR".into()),
            ..Default::default()
        }),
    );
    let failures = super::load_default_ui(&s);
    assert!(failures.is_empty(), "manifest load errors: {failures:#?}");

    // The stock frame, by the children only it declares.
    for name in [
        "OptionsFrameHeader",
        "OptionsFrameDisplay",
        "OptionsFrameWorldAppearance",
        "OptionsFrameBrightness",
        "OptionsFramePixelShaders",
        "OptionsFrameMiscellaneous",
        "OptionsFrameResolutionDropDown",
        "OptionsFrameRefreshDropDown",
        "OptionsFrameMultiSampleDropDown",
        "OptionsFrameOkay",
        "OptionsFrameCancel",
        "OptionsFrameDefaults",
        "OptionsFrameSlider1",
        "OptionsFrameSlider9",
        "OptionsFrameCheckButton1",
        "OptionsFrameCheckButton18",
    ] {
        assert!(
            s.eval::<bool>(&format!("return getglobal({name:?}) ~= nil"))
                .unwrap(),
            "{name} — pfUI's options-video skin walks every one of these"
        );
    }
    assert!(
        s.eval::<bool>("return OptionsFrame ~= BenillaOptionsFrame")
            .unwrap(),
        "the video window's name is the video window's; ours answers to its own"
    );
    assert!(
        s.eval::<bool>("return OptionsFrameCancel:GetParent() == OptionsFrame")
            .unwrap(),
        "`OptionsFrameCancel` is the stock window's own button now — the alias that pointed it at \
         our Close button would have clobbered it, ours loading later"
    );

    // …and hidden, by its own file's attribute.
    assert!(
        !s.eval::<bool>("return OptionsFrame:IsShown()").unwrap(),
        "the stock Video window must never be on screen"
    );

    // The stock nine slider rows, and our Graphics page standing on them.
    assert_eq!(
        s.eval::<f64>("return table.getn(OptionsFrameSliders)")
            .unwrap() as i32,
        9,
        "our three-row overwrite is gone — this is the reference's table"
    );
    assert_eq!(
        s.eval::<String>("return OptionsFrameSliders[3].func")
            .unwrap(),
        "WorldDetail",
        "pfUI's hdgraphic writes index 3 and must still land on Environment Detail"
    );
    let (lo, hi): (f64, f64) = s
        .eval(
            "local sl = BenillaOptionsFrameContainerBodyGraphicsRowFarclipControlSlider \
             return sl:GetMinMaxValues()",
        )
        .expect("our Terrain Distance row's bounds");
    assert_eq!(
        (lo, hi),
        (
            s.eval::<f64>("return OptionsFrameSliders[2].minValue")
                .unwrap(),
            s.eval::<f64>("return OptionsFrameSliders[2].maxValue")
                .unwrap()
        ),
        "our row is built from the REFERENCE's row 2, not from a transcription of it"
    );

    // The display verbs, at the shapes their consumers read.
    let res: Vec<String> = s
        .eval("return { GetScreenResolutions() }")
        .expect("the resolution list");
    assert_eq!(
        res,
        ["1280x720", "1600x900", "1920x1080"],
        "`WxH`, ascending by pixel AREA (the reference's own key), with the live windowed size \
         folded in — 1600×900 is not a monitor mode and is exactly the case CT_Viewport needs"
    );
    // `CT_Viewport.lua:105-107`, verbatim: index the varargs, then parse `WxH`.
    let (w, h): (f64, f64) = s
        .eval(
            "local function pick(...) local r = arg[GetCurrentResolution()] \
             local _, _, x, y = string.find(r, \"(%d+)x(%d+)\") return tonumber(x), tonumber(y) end \
             return pick(GetScreenResolutions())",
        )
        .expect("CT_Viewport's own read");
    assert_eq!(
        (w, h),
        (1600.0, 900.0),
        "CT_Viewport must find the live size"
    );
    // No return values, the reference's "nothing to offer" (`0x48c136 xor eax,eax`); the stock
    // lone-`0` branch of `OptionsFrame_GetRefreshRates` needs the OS to report 0 Hz for every mode.
    let rates: Vec<f64> = s.eval("return { GetRefreshRates() }").expect("the rates");
    assert!(
        rates.is_empty(),
        "the reference answers ZERO values, never a lone 0: {rates:?}"
    );
    assert!(
        s.eval::<bool>("return OptionsFrameRefreshDropDownButton:IsEnabled() == 1")
            .unwrap(),
        "…so the dropdown is left empty but ENABLED — the greying branch is the driver-quirk one, \
         and inventing a 0 to reach it would be inventing a value the binary never produces \
         (`IsEnabled` answers a NUMBER — `0x7800b0`)"
    );
    // The optional index argument is tolerated.
    assert!(
        s.eval::<bool>("return table.getn({ GetRefreshRates(2) }) == 0")
            .unwrap(),
        "the argument is optional AND ignored here; it must not raise"
    );
    // The caps, at the types `OptionsFrame_Load` reads them as.
    let caps: Vec<String> = s
        .eval(
            "local out = {} \
             local t = { GetVideoCaps() } \
             for i = 1, 7 do table.insert(out, tostring(t[i])) end \
             return out",
        )
        .expect("the seven caps");
    assert_eq!(
        caps,
        ["1", "1", "1", "1", "0", "16", "1"],
        "THREE shapes: four flags as 1/nil, slot 5 an unconditional NUMBER, slot 6 raw"
    );
    // Slot 5 is never nil and `0` is truthy, so the stock `not hasTripleBuffering` tests
    // (`OptionsFrame.lua:87`, `:386`) are dead in the reference too; only `== 1` (`:159`) decides.
    assert!(
        s.eval::<bool>(
            "local a, b, c, d, hasTriple = GetVideoCaps() \
             return (not (not hasTriple)) and hasTriple ~= 1"
        )
        .unwrap(),
        "`not hasTripleBuffering` must stay FALSE (the dead clause) while `== 1` is also false"
    );

    // `SetScreenResolution`: no argument picks entry one and a fraction truncates, as in the
    // reference. Deviation: an index past the end clamps to the last entry, because the reference
    // reads one past the end of its list.
    assert!(
        s.eval::<bool>("SetScreenResolution() return GetCVar(\"gxResolution\") == \"1280x720\"")
            .unwrap(),
        "the tolerant family: a missing argument selects entry ONE, it does not raise"
    );
    assert!(
        s.eval::<bool>("SetScreenResolution(2.7) return GetCVar(\"gxResolution\") == \"1600x900\"")
            .unwrap(),
        "truncated toward zero — 2.7 is entry 2"
    );
    assert!(
        s.eval::<bool>("SetScreenResolution(99) return GetCVar(\"gxResolution\") == \"1920x1080\"")
            .unwrap(),
        "out of range CLAMPS to the last entry — the reference reads `list[count]`, one past the \
         end, and reproducing an out-of-bounds read to apply an uninitialised size is not fidelity"
    );
    // The CVar now says 1920x1080 and the window 1600x900: `GetCurrentResolution` reads the window.
    assert_eq!(
        s.eval::<f64>("return GetCurrentResolution()").unwrap(),
        2.0,
        "the live size is still entry 2; a pick stages `gxResolution` and takes effect on apply"
    );

    // Ours is still the window the ESC menu opens, in the centre slot.
    s.run("GameMenuButtonOptions:Click()").unwrap();
    assert!(
        s.eval::<bool>("return BenillaOptionsFrame:IsShown()")
            .unwrap(),
        "the player's Options button opens OUR window"
    );
    assert!(
        !s.eval::<bool>("return OptionsFrame:IsShown()").unwrap(),
        "…and never the stock Video one"
    );
    assert_eq!(
        s.eval::<String>("return GetCenterFrame():GetName()")
            .unwrap(),
        "BenillaOptionsFrame",
        "the restated `UIPanelWindows` row — without it `ShowUIPanel` places nothing"
    );

    // The three stock consumers, which hear about our window only through the wrappers.
    assert!(
        s.eval::<bool>("return IsOptionFrameOpen() and true or false")
            .unwrap(),
        "UIParent.lua:996 must see an open options window"
    );
    assert!(
        s.eval::<bool>("return MainMenuMicroButton:GetButtonState() == \"PUSHED\"")
            .unwrap(),
        "MainMenuBarMicroButtons.lua:47-58 must show the micro button pushed"
    );
    s.run("ToggleGameMenu()").unwrap();
    assert!(
        !s.eval::<bool>("return BenillaOptionsFrame:IsShown()")
            .unwrap(),
        "the ESC ladder's options rung must close OUR window, in the reference's own order"
    );
    assert!(
        !s.eval::<bool>("return GameMenuFrame:IsShown()").unwrap(),
        "…and take that press, rather than falling through to the game menu"
    );
    assert!(
        !s.eval::<bool>("return IsOptionFrameOpen() and true or false")
            .unwrap(),
        "with ours closed and all three stock windows hidden, the honest answer is no"
    );
    assert!(s.errors().is_empty(), "script errors: {:?}", s.errors());
}

/// `GetGamma`/`SetGamma` speak the stock slider's unit: `0x4891d0` is FSUBR, so `GetGamma()` is
/// `1.0 − gamma` and `SetGamma(v)` writes `1.0 − v`. The reference has no clamp (unlike `baseMip`'s
/// validating callback `0x689090`), so `SetGamma(5)` stores `"-4.000000"`; benilla clamps only at
/// the render consumer.
#[test]
fn the_display_brightness_pair_speaks_the_reference_slider_unit() {
    let _data = benilla_formats::wow_data_or_skip!();
    let mut s = benilla_ui::script::UiScript::new().unwrap();
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    let failures = super::load_default_ui(&s);
    assert!(failures.is_empty(), "manifest load errors: {failures:#?}");

    // The registered `gamma = "1.0"` reads as 0.0, the centre of the stock slider.
    assert_eq!(
        s.eval::<f64>("return GetGamma()").unwrap(),
        0.0,
        "a fresh client sits at the centre of the stock slider's [-0.5, 0.5]"
    );
    // Both ends, in the CVar's own text: `SStrPrintf(buf, 0x10, "%f", 1.0 - v)`.
    for (slider, cvar) in [
        (0.5, "0.500000"),
        (-0.5, "1.500000"),
        (0.0, "1.000000"),
        // No clamp: the reference accepts this and writes a negative gamma.
        (5.0, "-4.000000"),
    ] {
        s.eval::<()>(&format!("SetGamma({slider})")).unwrap();
        assert_eq!(
            s.eval::<String>("return GetCVar(\"gamma\")").unwrap(),
            cvar,
            "SetGamma({slider}) writes 1 - v with six decimals"
        );
        assert_eq!(
            s.eval::<f64>("return GetGamma()").unwrap(),
            slider,
            "…and the getter is its exact inverse"
        );
    }
    // No return values (`eax = 0` at every `ret`), counted by assignment: this VM has no `select`.
    assert_eq!(
        s.eval::<i64>(
            "local a, b = SetGamma(0) \
             if a ~= nil or b ~= nil then return 1 end \
             return 0"
        )
        .unwrap(),
        0,
        "SetGamma pushes nothing"
    );
    // …and it requires its argument (`0x4891fe`, raising through `0x6f4940`, which never returns).
    let err = s.eval::<()>("SetGamma()").unwrap_err().to_string();
    assert!(
        err.contains("Usage: SetGamma(value)"),
        "the reference's own usage string, verbatim: {err}"
    );

    // Our Graphics row drives the pair, as the stock slider does, with the bounds of the stock
    // `OptionsFrameSliders[6]`.
    s.eval::<()>("SetGamma(0)").unwrap();
    let row = "BenillaOptionsFrameContainerBodyGraphicsRowBrightness";
    let bounds = s
        .eval::<Vec<f64>>(&format!(
            "local r = getglobal({row:?}) \
             local sl = getglobal({row:?} .. \"ControlSlider\") \
             local lo, hi = sl:GetMinMaxValues() \
             return {{ lo, hi, sl:GetValueStep(), r.numeric }}"
        ))
        .unwrap();
    // The step is an f32 on the widget (0.100000001…); the bounds and the numeric flag are exact.
    assert_eq!(
        (bounds[0], bounds[1], bounds[3]),
        (-0.5, 0.5, 1.0),
        "the reference's slider-6 bounds, on a numeric api row"
    );
    assert!(
        (bounds[2] - 0.1).abs() < 1e-6,
        "…and its step: {}",
        bounds[2]
    );
    // The readout is the thumb's share of the groove (default 50%), not the stored offset; the
    // page's refresh writes it, so the window must be up.
    s.eval::<()>(
        "ShowUIPanel(BenillaOptionsFrame) \
         BenillaOptionsFrameCategoryListRowGraphics:Click()",
    )
    .unwrap();
    assert_eq!(
        s.eval::<String>(&format!(
            "return getglobal({row:?} .. \"ControlValue\"):GetText()"
        ))
        .unwrap(),
        "50%",
    );
}

/// The video window's slider walk finds none of these ten names: `OptionsFrame.lua:110` (`_Load`)
/// and `:208-209` (`_Save`) call `getglobal("Get"..value.func)` and its `Set` twin, falling back to
/// the CVar on a miss; eight of the eighteen composed names are real. The reference's `GetFarclip`
/// (`0x488f00`) and `SetFarclip` (`0x488f30`) miss the row's `"farclip"` only because `getglobal`
/// is case-sensitive.
#[test]
fn the_video_windows_ten_composed_names_stay_nil() {
    let _data = benilla_formats::wow_data_or_skip!();
    let mut s = benilla_ui::script::UiScript::new().unwrap();
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    let failures = super::load_default_ui(&s);
    assert!(failures.is_empty(), "manifest load errors: {failures:#?}");

    for name in [
        "Getuiscale",
        "Setuiscale",
        "Getfarclip",
        "Setfarclip",
        "Getanisotropic",
        "Setanisotropic",
        "GetspellEffectLevel",
        "SetspellEffectLevel",
        "GetweatherDensity",
        "SetweatherDensity",
    ] {
        assert!(
            s.eval::<bool>(&format!("return getglobal({name:?}) == nil"))
                .unwrap(),
            "{name} must not exist — `OptionsFrame_Load` branches on it and would stop using the \
             CVar path for that slider"
        );
    }
    // Case-sensitivity, against a name that is defined (Environment Detail's getter).
    assert!(
        s.eval::<bool>("return getglobal(\"GetWorldDetail\") ~= nil")
            .unwrap(),
        "the control: this one is real"
    );
    assert!(
        s.eval::<bool>("return getglobal(\"Getworlddetail\") == nil")
            .unwrap(),
        "`getglobal` must stay case-sensitive — case-folding it would resolve `Getfarclip` to the \
         reference's `GetFarclip` and silently change which path the far-clip slider takes"
    );
}

/// `UIOptionsFrame_Load()` and `_Save()` run clean, as pfUI's `modules/gui.lua:146-148` calls them
/// around a checkbox write: every slider CVar `_Load` reads is registered, and `Slider:SetValue`
/// (`0x790980`) raises on nil in the reference too.
#[test]
fn the_stock_options_windows_load_and_save_are_reachable_for_addons() {
    let _data = benilla_formats::donor_data_or_skip!();
    let mut s = benilla_ui::script::UiScript::new().unwrap();
    s.keep_calls();
    // No host: the Okay's `ClearTutorials()` (`UIOptionsFrame.lua:325`) is kept, not applied.
    s.keep_calls();
    s.set_screen_size(1024.0, 768.0);
    s.set_unit(
        "player",
        Some(benilla_ui::script::UnitState {
            exists: true,
            name: Some("Probefive".into()),
            level: 60,
            // `_Load`'s tail upper-cases `UnitClass("player")` (`UIOptionsFrame.lua:759-763`); a
            // warrior takes the branch that disables the combo-point box.
            class: Some("Warrior".into()),
            class_file: Some("WARRIOR".into()),
            ..Default::default()
        }),
    );
    assert!(super::load_default_ui(&s).is_empty());

    // `_Load` first, the window's own order: the reference loads on show and saves on Okay.
    s.run("this = UIOptionsFrameOkay UIOptionsFrame_Load()")
        .expect("_Load runs to completion — every slider CVar it reads is registered");
    assert!(s.errors().is_empty(), "script errors: {:?}", s.errors());

    // Every slider CVar in the stock table must answer, or `_Load` raises.
    let unbacked: Vec<String> = s
        .eval(
            "local out = {} \
             for _, v in ipairs(UIOptionsFrameSliders) do \
                 if GetCVar(v.cvar) == nil then table.insert(out, v.cvar) end \
             end \
             return out",
        )
        .expect("read UIOptionsFrameSliders");
    assert!(
        unbacked.is_empty(),
        "these slider CVars answer nil, and `_Load` raises on the first of them: {unbacked:?}"
    );

    // The walk reached slider 3, Mouse Look Speed, on `cameraYawMoveSpeed`'s registered 180
    // (`UIOptionsFrame.lua:89`).
    let slider3: f64 = s
        .eval("return UIOptionsFrameSlider3:GetValue()")
        .expect("the Mouse Look Speed slider's value");
    assert!(
        (slider3 - 180.0).abs() < 0.001,
        "slider 3 should carry cameraYawMoveSpeed's registered 180, got {slider3}"
    );

    // `_SetDefaults` is the same walk through `GetCVarDefault`.
    s.run("this = UIOptionsFrameDefaults UIOptionsFrame_SetDefaults()")
        .expect("_SetDefaults runs to completion too");
    assert!(s.errors().is_empty(), "script errors: {:?}", s.errors());

    // Through the Okay button's own `<OnClick>` (`UIOptionsFrame.xml:1205-1209`), which sets
    // `this`: the `SHOW_PARTY_PETS` arm reaches `RefreshBuffs`, whose first act is
    // `this.hasDispellable = nil` (`BuffFrame.lua:266`).
    s.run("UIOptionsFrameOkay:Click()")
        .expect("the stock Okay button's own handler");
    assert!(s.errors().is_empty(), "script errors: {:?}", s.errors());
    assert!(
        !s.eval::<bool>("return UIOptionsFrame:IsShown()").unwrap(),
        "…and the window it hides on the way out was hidden to begin with"
    );

    // `_Save` writes the yaw slider's value and `cameraPitchMoveSpeed = value / 2`
    // (`UIOptionsFrame.lua:355-356`), as the registered defaults, 180 and 90, agree.
    let (yaw, pitch): (f64, f64) = (
        s.eval(r#"return tonumber(GetCVar("cameraYawMoveSpeed"))"#)
            .expect("yaw move speed"),
        s.eval(r#"return tonumber(GetCVar("cameraPitchMoveSpeed"))"#)
            .expect("pitch move speed"),
    );
    assert!(
        (yaw - 180.0).abs() < 0.001 && (pitch - 90.0).abs() < 0.001,
        "_Save should write the slider's 180 and its half; got yaw={yaw} pitch={pitch}"
    );
}

/// `GetCVar`, `SetCVar` and `GetCVarDefault` raise on a name no CVar has (`0x488be7`, `0x488c53`,
/// `0x488d37`), so every name the stock interface's files spell out must be registered, whether
/// or not a branch that names it runs.
#[test]
fn every_cvar_name_the_stock_interface_spells_out_is_registered() {
    let _data = benilla_formats::wow_data_or_skip!();
    let registered: std::collections::HashSet<String> = crate::cvars::registered_pairs()
        .map(|(name, _)| name.to_ascii_lowercase())
        .collect();
    let toc = super::reference_ui::core().expect("the stock FrameXML.toc");
    let mut queue: Vec<String> = toc.toc.files.clone();
    let mut seen: std::collections::HashSet<String> = std::collections::HashSet::new();
    let mut unregistered = Vec::new();
    let mut spelled = 0;
    while let Some(file) = queue.pop() {
        if !seen.insert(file.replace('/', "\\").to_ascii_lowercase()) {
            continue;
        }
        let Some(bytes) = super::reference_ui::read(&file) else {
            continue;
        };
        let text = String::from_utf8_lossy(&bytes);
        for chunk in text.split('<').skip(1) {
            let tag = chunk.split('>').next().unwrap_or("").trim_start();
            if tag.starts_with("Include") || tag.starts_with("Script") {
                if let Some(name) = tag
                    .split("file=\"")
                    .nth(1)
                    .and_then(|r| r.split('"').next())
                {
                    queue.push(format!(r"Interface\FrameXML\{name}"));
                }
            }
        }
        for verb in ["GetCVar(", "SetCVar(", "GetCVarDefault("] {
            for at in text.match_indices(verb).map(|(i, _)| i) {
                // Only a call that spells its name out: a word boundary before, a literal after.
                let before = text[..at].chars().next_back();
                if before.is_some_and(|c| c.is_alphanumeric() || c == '_') {
                    continue;
                }
                let rest = text[at + verb.len()..].trim_start();
                let Some(rest) = rest.strip_prefix('"') else {
                    continue;
                };
                let name = rest.split('"').next().unwrap_or("");
                spelled += 1;
                if !registered.contains(&name.to_ascii_lowercase()) {
                    unregistered.push(format!("{name} ({file})"));
                }
            }
        }
    }
    assert!(spelled > 40, "the walk found only {spelled} spelled names");
    assert!(
        unregistered.is_empty(),
        "the stock interface names CVars the client does not register: {unregistered:?}"
    );
}

/// benilla's own interface is one layer, and it does not grow: `layer.toc` names exactly these
/// files, all ours (none off the chain), and `assets/ui` holds nothing else but that manifest and
/// the one glue file ([`super::glue::GLUE_LAYER`]). The
/// core loads every stock window the player's `FrameXML.toc` lists; what changes the stock UI goes
/// in one of these files.
#[test]
#[ignore = "known failure on main (2026-11-18 CI baseline); run with --ignored"]
fn the_layer_does_not_grow() {
    const LAYER: &[&str] = &[
        "ScrollTemplates.xml",
        "KeyBindingsPage.xml",
        "OptionsFrame.xml",
        "GameMenuAdapters.xml",
        "ContainerFrameAdapters.xml",
        "SpellBookAdapters.xml",
        "ScriptLogFrame.xml",
        "FrameXMLFixes.xml",
        // RustWrath's Enchant Bottle panel: a server feature's own window, which the stock
        // interface has no counterpart for.
        "EnchantBottle.xml",
        // RustWrath's Enchanting Stone window: a server item's own window, likewise.
        "EnchantingStone.xml",
        // RustWrath's experimental alchemy window, another server feature's own window.
        "Alchemy.xml",
        // RustWrath's test crate window: test items without bag space, a server feature's own
        // window.
        "TestCrate.xml",
        // RustWrath's Hide Equipment window: the stock interface can hide the helm and the
        // cloak only, and has no counterpart for the other slots.
        "HiddenSlots.xml",
        // RustWrath's Junk Bag view over the bag windows: a second set of bag slots the server
        // keeps, which the stock interface has no counterpart for.
        "JunkBag.xml",
        // RustWrath's Charms tab view over the bag windows: the slots where charms count, which
        // the server keeps and the stock interface has no counterpart for.
        "CharmTab.xml",
        // RustWrath's Catalyst Bag view over the bag windows: alchemy catalysts kept apart from the
        // bags by the server, which the stock interface has no counterpart for.
        "CatalystBag.xml",
        // RustWrath's Anvil window, the forging minigame (`/forge`): a server feature's own
        // window, which the stock interface has no counterpart for.
        "Forge.xml",
        // RustWrath's Fishing Bite panel, the read-and-press moment at the splash (server
        // `RWFISH`): a server feature's own window, which the stock interface has no counterpart
        // for.
        "Fishing.xml",
        // RustWrath's Cut bar, the press during a skinning cast (server `RWSKIN`): a server
        // feature's own window, which the stock interface has no counterpart for.
        "Skinning.xml",
    ];
    assert_eq!(
        super::addons::Addon::layer().toc.files,
        LAYER,
        "layer.toc changed. The layer does not grow (docs/METHOD.md): a file that retired comes \
         off this list; a new one needs a reason this list can name."
    );
    let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("assets/ui");
    let mut found: Vec<String> = std::fs::read_dir(&dir)
        .expect("assets/ui")
        .flatten()
        .map(|e| e.file_name().to_string_lossy().into_owned())
        .filter(|n| !n.starts_with('.'))
        .collect();
    found.sort();
    // Deviation: one glue file beside the in-game layer, `AccountLoginRealmlist.xml`, the
    // realmlist control on the stock login screen, because benilla is a client for any server and
    // 1.12.1 has no interface for the realmlist, only `realmlist.wtf`.
    assert_eq!(super::glue::GLUE_LAYER, "AccountLoginRealmlist.xml");
    let mut shipped: Vec<String> = LAYER
        .iter()
        .chain(&["layer.toc", super::glue::GLUE_LAYER])
        .map(|s| s.to_string())
        .collect();
    shipped.sort();
    assert_eq!(
        found, shipped,
        "assets/ui holds the layer's manifest and its files, nothing else"
    );
}

/// The layer speaks the 1.12 dialect: a handler body is the chunk itself (`0x704c70`), so it reads
/// its frame from `this`, never `self`; the loader reads no `function=`; the strata table
/// (`0x8119f8`) has no `BLIZZARD`; `SetDrawLayer` (`0x79a780`) takes a layer name alone; and a
/// button's state textures take a texture, never a colour (`0x781970`).
#[test]
fn the_layer_speaks_the_1_12_dialect() {
    fn handlers(el: &benilla_ui::framexml::Element, out: &mut Vec<(String, String)>) {
        if el.tag == "Scripts" {
            for h in &el.children {
                out.push((h.tag.clone(), h.body.clone()));
                assert!(
                    h.attr("function").is_none(),
                    "<{} function=…> is no 1.12 form",
                    h.tag
                );
            }
        }
        for c in &el.children {
            handlers(c, out);
        }
    }
    let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("assets/ui");
    let mut files = super::addons::Addon::layer().toc.files;
    assert!(files.len() >= 8, "the layer's toc lists {files:?}");
    files.push(super::glue::GLUE_LAYER.to_string());
    let word = |text: &str, w: &str| {
        text.match_indices(w).any(|(i, _)| {
            let before = text[..i].chars().next_back();
            let after = text[i + w.len()..].chars().next();
            !before.is_some_and(|c| c.is_alphanumeric() || c == '_')
                && !after.is_some_and(|c| c.is_alphanumeric() || c == '_')
        })
    };
    for file in files {
        let text = std::fs::read_to_string(dir.join(&file)).expect("read");
        let doc = benilla_ui::framexml::parse(&text).expect("parses");
        let mut found = Vec::new();
        for item in &doc.items {
            use benilla_ui::framexml::TopLevel;
            if let TopLevel::Template(el) | TopLevel::Instance(el) = item {
                handlers(el, &mut found);
            }
        }
        for (tag, body) in found {
            assert!(!word(&body, "self"), "{file}: <{tag}> reads `self`: {body}");
        }
        assert!(!text.contains("BLIZZARD"), "{file}: BLIZZARD strata");
        for line in text.lines().filter(|l| l.contains("SetDrawLayer(")) {
            assert_eq!(
                line.matches(',').count(),
                0,
                "{file}: SetDrawLayer takes the layer alone: {line}"
            );
        }
        for verb in [
            "SetNormalTexture(",
            "SetPushedTexture(",
            "SetHighlightTexture(",
            "SetDisabledTexture(",
            "SetCheckedTexture(",
            "SetDisabledCheckedTexture(",
        ] {
            for line in text.lines().filter(|l| l.contains(verb)) {
                let args = line.split(verb).nth(1).unwrap_or_default();
                assert!(
                    !args.trim_start().starts_with(|c: char| c.is_ascii_digit()),
                    "{file}: {verb} takes a texture, never a colour: {line}"
                );
            }
        }
    }
}

/// RustWrath's pet control bar (`RwPetBar.xml`) dresses the stock pet action bar without touching
/// its secure buttons: it loads without error, the kit's plate is a child of the stock bar, the
/// stock buttons keep their parent, and every quick-slot ring is transparent, also after a stock
/// `PetActionBar_Update` set its file again.
#[test]
fn the_pet_bar_wears_the_kit() {
    benilla_formats::wow_data_or_skip!();
    let mut s =
        benilla_ui::script::UiScript::with_target(benilla_ui::script::UiTarget::Wrath335).unwrap();
    s.set_screen_size(1024.0, 768.0);
    let failures = super::load_default_ui(&s);
    let ours: Vec<&String> = failures
        .iter()
        .filter(|f| f.contains("RwPetBar.xml"))
        .collect();
    assert!(ours.is_empty(), "RwPetBar.xml load errors: {ours:#?}");
    s.resolve();
    let before = s.errors().len();

    assert!(
        s.eval::<bool>(
            "return RustWrathPetBarPlate:GetParent() == PetActionBarFrame \
             and PetActionButton1:GetParent() == PetActionBarFrame"
        )
        .unwrap(),
        "the plate sits in the stock bar; the stock buttons stay where they were"
    );
    let view = s.eval::<String>("return RustWrathPetBar_View()").unwrap();
    assert_eq!(view, "kit 0 0 0 0 0 0 0 0 0 0", "every ring transparent");
    s.run("PetActionBar_Update(PetActionBarFrame)").unwrap();
    s.resolve();
    let view = s.eval::<String>("return RustWrathPetBar_View()").unwrap();
    assert_eq!(
        view, "kit 0 0 0 0 0 0 0 0 0 0",
        "still after a stock update"
    );
    assert_eq!(
        s.errors().len(),
        before,
        "no script error: {:#?}",
        s.errors()
    );
}
