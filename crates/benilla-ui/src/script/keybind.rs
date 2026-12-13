//! The key-binding table behind `GetBinding`, `SetBinding`, `LoadBindings` and their kin, in the
//! reference's two halves. The commands are what `Bindings.xml` declared (the core's off the
//! player's chain, then each addon's, through the one loader `0x4b6f70`): a name, its Lua body,
//! `runOnUp`, and the one flat list `GetBinding` walks, whose section headers are rows of their
//! own. The keys are a separate table of chord to command name, spelled
//! `[ALT-][CTRL-][SHIFT-]<TOKEN>` and matched by string equality, which `SetBinding` writes without
//! reading the command (`0x4b7490`): the live set the dispatcher probes, the stored account and
//! character sets, and the defaults `WTF\DefaultBindings.wtf` fills (`0x4b62b0`).

use std::collections::HashMap;

use mlua::{Lua, MultiValue, Table, Value};

use crate::bindings_xml::{Binding, ModifiedClick};

pub(crate) mod clicks;

use super::Model;

/// A host request queued by Lua. `Save(set)` persists set 1 or 2 under `benilla-config/bindings/`;
/// `Save(1)` also deletes the character set's file.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum KeybindRequest {
    Save(u32),
}

/// One key of a set: the chord and the command name it runs, as `SetBinding` stored it.
pub type KeyBinding = (String, String);

/// `SetBinding`'s only refusal: the alias step of `CBindings::SetBinding` (`0x4b7490`), then
/// `IsValidBindingKeyString` (`0x4b7890`); no command is consulted. `Some` is the key to store,
/// upper-cased because the table's hash and compare fold case (`0x64b3f0`, `0x64a4c0`). The alias
/// step ignores case but the validator does not (`0x64a480`), so `"mousewheelup"` is refused.
pub fn normalize_binding_key(key: &str) -> Option<String> {
    // Eleven punctuation names become their character on a whole-string match only, so
    // `SHIFT-LEFTBRACKET` is refused where `SHIFT-[` passes.
    const ALIASES: [(&str, &str); 11] = [
        ("LEFTBRACKET", "["),
        ("RIGHTBRACKET", "]"),
        ("SLASH", "/"),
        ("BACKSLASH", "\\"),
        ("SEMICOLON", ";"),
        ("APOSTROPHE", "'"),
        ("COMMA", ","),
        ("PERIOD", "."),
        ("TILDE", "`"),
        ("PLUS", "="),
        ("MINUS", "-"),
    ];
    let key = ALIASES
        .iter()
        .find(|(name, _)| name.eq_ignore_ascii_case(key))
        .map_or(key, |(_, literal)| literal);
    is_valid_binding_key(key).then(|| key.to_ascii_uppercase())
}

/// `IsValidBindingKeyString 0x4b7890`, arm for arm.
fn is_valid_binding_key(key: &str) -> bool {
    // 1. Modifier prefixes, in any order and any number of times (`0x4b78a0`-`0x4b78d0`).
    let mut rest = key;
    while let Some(next) = ["SHIFT-", "CTRL-", "ALT-"]
        .iter()
        .find_map(|p| rest.strip_prefix(p))
    {
        rest = next;
    }
    // 2. One character or none passes (`0x4b78e6`): `SHIFT-` alone is a legal key.
    if rest.chars().count() <= 1 {
        return true;
    }
    // 3. `F`, `NUMPAD` or `BUTTON` (`0x846c04`) followed by digits only.
    for prefix in ["F", "NUMPAD", "BUTTON"] {
        if let Some(digits) = rest.strip_prefix(prefix) {
            if !digits.is_empty() && digits.bytes().all(|b| b.is_ascii_digit()) {
                return true;
            }
        }
    }
    // 4. The 26 names at `0x846c20`-`0x846c84`: no lone modifier, `SCROLLLOCK` or `PAUSE`.
    const NAMES: [&str; 26] = [
        "SPACE",
        "NUMPADPLUS",
        "NUMPADMINUS",
        "NUMPADMULTIPLY",
        "NUMPADDIVIDE",
        "NUMPADDECIMAL",
        "ESCAPE",
        "ENTER",
        "BACKSPACE",
        "TAB",
        "LEFT",
        "UP",
        "RIGHT",
        "DOWN",
        "INSERT",
        "DELETE",
        "HOME",
        "END",
        "PAGEUP",
        "PAGEDOWN",
        "NUMLOCK",
        "CAPSLOCK",
        "PRINTSCREEN",
        "NUMPADEQUALS",
        "MOUSEWHEELDOWN",
        "MOUSEWHEELUP",
    ];
    NAMES.contains(&rest)
}

/// One command a `Bindings.xml` declared.
#[derive(Clone, Debug)]
struct Entry {
    name: String,
    /// `runOnUp="true"`: the release runs the body again (`0x4b7bf1`).
    run_on_up: bool,
    /// `hidden="true"`: a full binding, left out of `GetNumBindings`/`GetBinding`.
    hidden: bool,
    /// The `<Binding>` element's Lua chunk, verbatim.
    body: String,
    /// The insecure addon whose load registered it, whose code the body is (`0x51f443`,
    /// [`super::taint`]); `None` for the core's and a secure addon's.
    context: Option<String>,
}

/// One row of the list `GetNumBindings`/`GetBinding` walk, in load order.
#[derive(Clone, Debug)]
enum Row {
    /// A section header, `HEADER_<header>`: the reference stores `sprintf("HEADER_%s", header)`
    /// (`0x846f58`) as a row of its own with a display ordinal and no script (`0x4b72f5`-`0x4b72fa`).
    Header(String),
    /// A command, an index into [`KeybindState::entries`].
    Command(usize),
}

/// The commands, the key sets and the queued host requests; lives in [`Model`].
#[derive(Clone, Default)]
pub(crate) struct KeybindState {
    entries: Vec<Entry>,
    /// The display list, headers and commands in load order.
    rows: Vec<Row>,
    by_name: HashMap<String, usize>,
    /// The live keys the dispatcher probes, in bind order: one command per chord, and a command's
    /// keys in the order `GetBindingKey` answers them.
    live: Vec<KeyBinding>,
    /// Set 0, the defaults `LoadBindings(0)` restores, in file order.
    defaults: Vec<KeyBinding>,
    /// Stored sets: `[0]` account (set 1), `[1]` character (set 2, if any).
    stored: [Option<Vec<KeyBinding>>; 2],
    /// The set the live table edits (`GetCurrentBindingSet`): 1 account, 2 character.
    current_set: u32,
    /// Bumped by every change to the live table or the commands: the app's signal to re-derive
    /// dispatch. It says nothing of `UPDATE_BINDINGS`.
    generation: u64,
    /// A host-side load of a set into the live table (the seed at the VM's birth) is owed its
    /// `UPDATE_BINDINGS`, which the reference signals at the copy into set 3 (`0x4b649d`). The Lua
    /// verbs signal in place (`SetBinding` `0x4b805b`, `LoadBindings`) and leave the debt, a
    /// separate signal; a registration (`0x4b6f70`) signals nothing, so it moves
    /// [`Self::generation`] alone.
    signal_owed: bool,
    requests: Vec<KeybindRequest>,
    /// The 3.3.5a modified clicks, held per set beside the keys ([`clicks`]).
    pub(crate) clicks: clicks::ClickState,
    /// The 3.3.5a override bindings, keyed by chord and owner ([`OverrideState`]).
    overrides: OverrideState,
}

/// One override binding entry: the frame that owns it and the command it runs.
#[derive(Clone, Debug, PartialEq, Eq)]
struct OverrideEntry {
    owner: u64,
    command: String,
}

/// The 3.3.5a override bindings: per key, the two priority lists, each head-first. The active
/// entry is the head of priority 1, else priority 0 (`OVERRIDEKEYBINDING::GetActiveBinding`,
/// `0x0055E5E0`); `SetOverrideBinding` removes the owner's old entry from both lists before it
/// adds the new one (`0x005603D0`), and `ClearOverrideBindings` walks every key
/// (`0x005604F0`).
#[derive(Clone, Default)]
struct OverrideState {
    by_key: HashMap<String, [Vec<OverrideEntry>; 2]>,
}

impl OverrideState {
    /// `CGUIBindings::SetOverrideBinding` (`0x00563480`): a nil or empty command removes the
    /// owner's entry on this key and adds nothing.
    fn set(&mut self, owner: u64, priority: bool, key: &str, command: Option<&str>) {
        let key = key.to_ascii_uppercase();
        let lists = self.by_key.entry(key.clone()).or_default();
        for list in lists.iter_mut() {
            list.retain(|entry| entry.owner != owner);
        }
        if let Some(command) = command.filter(|command| !command.is_empty()) {
            let priority = if priority { 1 } else { 0 };
            lists[priority].insert(
                0,
                OverrideEntry {
                    owner,
                    command: command.to_owned(),
                },
            );
        }
        if lists.iter().all(Vec::is_empty) {
            self.by_key.remove(&key);
        }
    }

    /// `CGUIBindings::ClearOverrideBindings` (`0x005604F0`): every key's entry for `owner`.
    fn clear(&mut self, owner: u64) {
        for lists in self.by_key.values_mut() {
            for list in lists.iter_mut() {
                list.retain(|entry| entry.owner != owner);
            }
        }
        self.by_key
            .retain(|_, lists| lists.iter().any(|list| !list.is_empty()));
    }

    /// The key's active command: priority 1's head, else priority 0's.
    fn active(&self) -> impl Iterator<Item = (&str, &str)> {
        self.by_key.iter().filter_map(|(key, lists)| {
            lists[1]
                .first()
                .or_else(|| lists[0].first())
                .map(|entry| (key.as_str(), entry.command.as_str()))
        })
    }
}

impl KeybindState {
    /// A verb's change, signalled in place: `UPDATE_BINDINGS` (`0x182`) before the verb returns.
    fn signal(model: &mut Model) {
        model.raise("UPDATE_BINDINGS", Vec::new());
    }
}

/// `SetBinding(set, key, command)` on one key list: unbind `key` everywhere, then bind it to the
/// command unless that is empty (`0x4b7490`, where an empty action is the unbind). The key is one
/// [`normalize_binding_key`] accepted.
fn bind_key(list: &mut Vec<KeyBinding>, key: String, command: Option<&str>) {
    list.retain(|(k, _)| k != &key);
    if let Some(command) = command.filter(|c| !c.is_empty()) {
        list.push((key, command.to_owned()));
    }
}

/// A list of `(key, command)` pairs applied in order through [`bind_key`], a key the validator
/// refuses dropped: how the `.wtf` loader (`0x4b6140`) fills a set, line by line.
fn key_list(pairs: impl IntoIterator<Item = KeyBinding>) -> Vec<KeyBinding> {
    let mut list = Vec::new();
    for (key, command) in pairs {
        if let Some(key) = normalize_binding_key(&key) {
            bind_key(&mut list, key, Some(&command));
        }
    }
    list
}

/// A `.wtf` bindings file as the reference's reader (`0x4b6140`) takes it: lines split on CR and
/// LF, a line counted only when it opens with `bind ` in any case (`0x4b61ea`), then the key up to
/// the next space and the rest of the line as the command (`0x4b620d`), handed to `SetBinding`.
pub fn parse_bindings_wtf(text: &str) -> Vec<KeyBinding> {
    text.split(['\r', '\n'])
        .filter_map(|line| {
            let rest = line
                .get(..5)
                .filter(|p| p.eq_ignore_ascii_case("bind "))
                .map(|_| &line[5..])?;
            let (key, command) = rest.split_once(' ').unwrap_or((rest, ""));
            Some((key.to_owned(), command.to_owned()))
        })
        .collect()
}

impl KeybindState {
    /// The rows `GetNumBindings`/`GetBinding` enumerate: every header and every command but a
    /// `hidden="true"` one, which the reference numbers from a second counter, negated
    /// (`0x4b73da`-`0x4b73e5`), so `GetBinding`'s ordinal walk (`0x4b7c80`) never reaches it and
    /// `GetNumBindings` (`0x4b7f40`) counts only the first.
    fn visible(&self) -> impl Iterator<Item = &Row> {
        self.rows.iter().filter(|r| match r {
            Row::Header(_) => true,
            Row::Command(i) => !self.entries[*i].hidden,
        })
    }

    /// The live keys bound to `command`, in bind order; names compare case-insensitively
    /// (`0x64a4c0`). Every one, as `GetBindingKey` and `GetBinding` loop until no key is left
    /// (`0x4b80d0`-`0x4b80f6`, `0x4b7fb5`-`0x4b7fd8`).
    ///
    /// Deviation: a key rebound to the command it already has keeps a duplicate index in 1.12.1
    /// (`0x4b7786` lowers the other keys' indices before `0x4b77ac` returns on the same name), so
    /// both getters there answer one key too few; that client fault is not reproduced.
    fn keys_of<'a>(&'a self, command: &'a str) -> impl Iterator<Item = &'a String> + 'a {
        self.live
            .iter()
            .filter(move |(_, c)| c.eq_ignore_ascii_case(command))
            .map(|(k, _)| k)
    }

    /// Open a section: a `HEADER_<header>` row, unless one of that name exists, which the reference
    /// refuses (`0x4b71c9`-`0x4b7258`) and loads the binding under the section already open.
    fn open_header(&mut self, header: &str) {
        let name = format!("HEADER_{header}");
        if !self
            .rows
            .iter()
            .any(|r| matches!(r, Row::Header(h) if h.eq_ignore_ascii_case(&name)))
        {
            self.rows.push(Row::Header(name));
        }
    }

    /// `SetBinding(key[, command])` on the live set: refused only for a key string the validator
    /// rejects (`0x4b762c`). The command is never read (`0x4b7490`), so a name no `Bindings.xml`
    /// declared is stored and answered like any other.
    fn set_binding(&mut self, key: &str, command: Option<&str>) -> bool {
        let Some(key) = normalize_binding_key(key) else {
            return false;
        };
        bind_key(&mut self.live, key, command);
        self.generation += 1;
        true
    }

    /// `LoadBindings(set)`: 0 defaults, 1 account, 2 character, which falls back to the account
    /// set (the reference's starts as a copy), each falling back to the defaults. Loading defaults
    /// keeps the current set, as the window's Reset To Default does.
    fn load(&mut self, set: u32) {
        let list = match set {
            0 => &self.defaults,
            1 => self.stored[0].as_ref().unwrap_or(&self.defaults),
            2 => self.stored[1]
                .as_ref()
                .or(self.stored[0].as_ref())
                .unwrap_or(&self.defaults),
            _ => return,
        };
        self.live = list.clone();
        self.clicks.load(set);
        if set != 0 {
            self.current_set = set;
        }
        self.generation += 1;
    }

    /// `SaveBindings(which)`: store the live table as set `which` and make it current. Saving the
    /// account set drops the character set, the window's confirmed delete.
    fn save(&mut self, which: u32) {
        if which != 1 && which != 2 {
            return;
        }
        self.stored[(which - 1) as usize] = Some(self.live.clone());
        if which == 1 {
            self.stored[1] = None;
        }
        self.clicks.save(which);
        self.current_set = which;
        self.requests.push(KeybindRequest::Save(which));
    }

    /// Append one parsed `Bindings.xml`, as the loader `0x4b6f70` does: a foreign `platform` skips
    /// the node (`0x4b70c3`-`0x4b70e5`); a name already defined skips it before its header is
    /// read (`0x4b70f1`-`0x4b717e`), so the first definition keeps it and no handed-out index
    /// moves; a `header` adds its `HEADER_<header>` row before the binding's own.
    ///
    /// `fallback_header` is an addon's name. Deviation: an addon file whose first binding has no
    /// header opens a `HEADER_<addon>` row, where the reference files those rows under the
    /// previous file's last header, because under a foreign header the player could not find
    /// them. The core file passes `None` and is read as the reference reads it.
    fn register(
        &mut self,
        fallback_header: Option<&str>,
        context: Option<&str>,
        bindings: &[Binding],
    ) {
        let mut opened = false;
        for b in bindings {
            if b.platform.as_deref().is_some_and(|p| p != THIS_PLATFORM) {
                continue;
            }
            let key = b.name.to_ascii_uppercase();
            if self.by_name.contains_key(&key) {
                continue;
            }
            match (&b.header, fallback_header) {
                (Some(h), _) => self.open_header(h),
                (None, Some(addon)) if !opened => self.open_header(addon),
                _ => {}
            }
            opened = true;
            let idx = self.entries.len();
            self.by_name.insert(key, idx);
            self.entries.push(Entry {
                name: b.name.clone(),
                run_on_up: b.run_on_up,
                hidden: b.hidden,
                body: b.body.clone(),
                context: context.map(str::to_owned),
            });
            self.rows.push(Row::Command(idx));
        }
        self.generation += 1;
    }
}

/// The `platform="…"` value that registers: `"windows"` (`0x846f98`), the PC build's, on every OS,
/// since benilla answers as the PC build (`IsMacClient` nil, `client.rs`); the Mac build compares
/// against `"mac"` (`0x4e28f8`) and so has the `ITUNES_*` rows.
const THIS_PLATFORM: &str = "windows";

impl super::UiScript {
    /// Register the core's `Interface\FrameXML\Bindings.xml`, at the reference's point in the UI
    /// load: after the `FrameXML.toc` walk (`0x48ffed`), before the addons (`0x490018`).
    pub fn register_bindings(&self, bindings: &[Binding]) {
        self.model_mut().keybinds.register(None, None, bindings);
    }

    /// Register one addon's parsed `Bindings.xml`, at the reference's point in the addon load:
    /// after its `.toc` files, before its saved variables (`0x51f443`).
    pub fn register_addon_bindings(&self, addon: &str, bindings: &[Binding]) {
        register_addon_bindings(self.lua(), addon, bindings);
    }

    /// Register a `Bindings.xml`'s `<ModifiedClick>` rows, the core's or an addon's, beside its
    /// bindings ([`clicks::ClickState::register`]).
    pub fn register_modified_clicks(&self, rows: &[ModifiedClick]) {
        self.model_mut().keybinds.clicks.register(rows);
    }

    /// Seed stored set 1 (account) or 2 (character) with its modified-click changes, `(action,
    /// chord)`, beside [`Self::seed_binding_set`]; `None` clears it.
    pub fn seed_click_set(&mut self, set: u32, overrides: Option<Vec<(String, String)>>) {
        self.model_mut().keybinds.clicks.seed(set, overrides);
    }

    /// The live set's modified clicks that differ from their defaults, `(action, chord)`, for the
    /// save beside [`Self::keybind_snapshot`].
    pub fn modified_click_overrides(&self) -> Vec<(String, String)> {
        self.model_mut().keybinds.clicks.overrides()
    }

    /// Set 0, the defaults, from `WTF\DefaultBindings.wtf` ([`parse_bindings_wtf`]), as
    /// `0x4b62b0` loads it: each pair through `SetBinding(0, key, command)`.
    pub fn set_default_bindings(&mut self, pairs: Vec<KeyBinding>) {
        self.model_mut().keybinds.defaults = key_list(pairs);
    }

    /// Set 0, the defaults, in file order.
    pub fn default_bindings(&self) -> Vec<KeyBinding> {
        self.model_mut().keybinds.defaults.clone()
    }

    /// Seed stored set 1 (account) or 2 (character) from `benilla-config/bindings/`; `None` clears
    /// it. The live table is untouched until [`Self::load_binding_set`].
    pub fn seed_binding_set(&mut self, set: u32, keys: Option<Vec<KeyBinding>>) {
        let keys = keys.map(key_list);
        let mut model = self.model_mut();
        match set {
            1 => model.keybinds.stored[0] = keys,
            2 => model.keybinds.stored[1] = keys,
            _ => {}
        }
    }

    /// Host-side `LoadBindings` (world entry: character set if it exists, else account).
    pub fn load_binding_set(&mut self, set: u32) {
        let mut model = self.model_mut();
        model.keybinds.load(set);
        model.keybinds.signal_owed = true;
    }

    /// The keys the dispatcher probes as `(chord, command)`, in bind order: the live table, with
    /// every active override binding laid over it. An override key with no base binding is added;
    /// the reference's `GetKeyBinding` consults `m_overrideBindings` before the live set
    /// (`0x00562140`).
    pub fn binding_keys(&self) -> Vec<KeyBinding> {
        let model = self.model_mut();
        let kb = &model.keybinds;
        let mut out = kb.live.clone();
        for (key, command) in kb.overrides.active() {
            match out
                .iter_mut()
                .find(|(bound, _)| bound.eq_ignore_ascii_case(key))
            {
                Some((_, bound_command)) => *bound_command = command.to_owned(),
                None => out.push((key.to_owned(), command.to_owned())),
            }
        }
        out
    }

    /// The live table as `(command, chords)`: every declared command in registration order, then
    /// any other name a key is bound to, for the save and the tests.
    pub fn keybind_snapshot(&self) -> Vec<(String, Vec<String>)> {
        let model = self.model_mut();
        let kb = &model.keybinds;
        let mut out: Vec<(String, Vec<String>)> = kb
            .entries
            .iter()
            .map(|e| (e.name.clone(), kb.keys_of(&e.name).cloned().collect()))
            .collect();
        for (key, command) in &kb.live {
            if kb.by_name.contains_key(&command.to_ascii_uppercase()) {
                continue;
            }
            match out
                .iter_mut()
                .find(|(n, _)| n.eq_ignore_ascii_case(command))
            {
                Some((_, keys)) => keys.push(key.clone()),
                None => out.push((command.clone(), vec![key.clone()])),
            }
        }
        out
    }

    /// Bumped by every table change; re-derive dispatch when it moves.
    pub fn keybinds_generation(&self) -> u64 {
        self.model_mut().keybinds.generation
    }

    /// Whether a host-side load still owes its `UPDATE_BINDINGS` (`0x4b649d`); taking it clears
    /// the debt. A Lua verb's change signals in place and leaves it.
    pub fn take_keybinds_signal_owed(&mut self) -> bool {
        std::mem::take(&mut self.model_mut().keybinds.signal_owed)
    }

    /// Drain the queued host requests.
    pub fn take_keybind_requests(&mut self) -> Vec<KeybindRequest> {
        std::mem::take(&mut self.model_mut().keybinds.requests)
    }

    /// Which set the live table edits: 1 account, 2 character.
    pub fn current_binding_set(&self) -> u32 {
        self.model_mut().keybinds.current_set
    }

    /// Whether a character-specific stored set exists (the window's checkbox).
    pub fn character_bindings_exist(&self) -> bool {
        self.model_mut().keybinds.stored[1].is_some()
    }
}

/// Register one addon's `<ModifiedClick>` rows from a bare `&Lua`, beside
/// [`register_addon_bindings`].
pub(crate) fn register_addon_modified_clicks(lua: &Lua, rows: &[ModifiedClick]) {
    let mut model = lua.app_data_mut::<Model>().expect("model app_data");
    model.keybinds.clicks.register(rows);
}

/// Register one addon's `Bindings.xml` from a bare `&Lua`: `LoadAddOn` runs inside a Lua binding
/// with no `UiScript` to reach.
pub(crate) fn register_addon_bindings(lua: &Lua, addon: &str, bindings: &[Binding]) {
    let mut model = lua.app_data_mut::<Model>().expect("model app_data");
    // The context the load runs under: the addon's name unless it is secure (`0x51f387`).
    let context = model.exec_context.borrow().clone();
    model
        .keybinds
        .register(Some(addon), context.as_deref(), bindings);
}

/// `CBindings::RunCommand` (`0x4b7b50`): look the command up by name (`0x4b7b77`); on a release
/// run nothing unless it is `runOnUp` (`0x4b7bf1`); else set the global `keystate` to `"down"` or
/// `"up"` (`0x4b7c0f`), run the body, and set `keystate` to nil (`0x4b7c42`-`0x4b7c4e`), since the
/// 1.12 client's in-world `_G` has none (`reference/lua_globals.tsv`). `Ok(false)` when nothing
/// ran.
pub(crate) fn run_command(lua: &Lua, command: &str, down: bool) -> mlua::Result<bool> {
    let (name, body, context) = {
        let model = lua.app_data_ref::<Model>().expect("model app_data");
        let kb = &model.keybinds;
        let Some(&i) = kb.by_name.get(&command.to_ascii_uppercase()) else {
            return Ok(false);
        };
        let e = &kb.entries[i];
        if !down && !e.run_on_up {
            return Ok(false);
        }
        (e.name.clone(), e.body.clone(), e.context.clone())
    };
    let g = lua.globals();
    g.set("keystate", if down { "down" } else { "up" })?;
    // The body was compiled under its addon's context when the file loaded (`0x4b73f9`), and the
    // runner's call of it makes that the context again (`0x704cf0`).
    let ran = lua
        .load(body.as_str())
        .set_name(name)
        .set_mode(mlua::ChunkMode::Text)
        .into_function()
        .and_then(|chunk| {
            if let Some(addon) = context {
                super::taint::tag(lua, &chunk, &super::taint::Context::Addon(addon));
            }
            chunk.call::<()>(())
        });
    g.set("keystate", Value::Nil)?;
    ran.map(|()| true)
}

/// The action bound to one chord, for `GetBindingAction` and its Wrath alias `GetBindingByKey`.
fn action_for_key(lua: &Lua, key: &str) -> String {
    let key = key.to_ascii_uppercase();
    let model = lua.app_data_mut::<Model>().expect("model app_data");
    model
        .keybinds
        .live
        .iter()
        .find(|(k, _)| k == &key)
        .map(|(_, c)| c.as_str())
        .unwrap_or("")
        .to_string()
}

/// The frame a 3.3.5a click name resolves to, `GetClickFrame`'s lookup (`0x00564130`): the
/// global's table when it is a live frame wrapper whose own name is `name`, else `None`. The
/// reference caches the hit in `s_clickFrames`; the cache is only an optimisation, so the same
/// frame is answered without it.
fn click_frame(lua: &Lua, name: &str) -> Option<Table> {
    let Value::Table(table) = lua.globals().raw_get::<Value>(name).ok()? else {
        return None;
    };
    if !super::wrath_security::is_frame_wrapper(&Value::Table(table.clone())) {
        return None;
    }
    let model = lua.app_data_ref::<Model>().expect("model app_data");
    match super::binding_abi::handle_name(&model, &table) {
        Some(Some(frame_name)) if frame_name == name => Some(table),
        _ => None,
    }
}

/// `CGUIBindings::ExecKey`'s `CLICK <frame>:<button>` arm (`0x0055F860`, `0x00563150`): resolve the
/// name with `GetClickFrame`, then run the button's click on the release. The host has no
/// `OnLayerMouseDown`/`OnLayerMouseUp` pair, so its one click slot (`click_button`) runs on the
/// release, where `OnClick` fires.
pub(super) fn run_click_command(lua: &Lua, command: &str, down: bool) -> mlua::Result<bool> {
    let Some(rest) = command.get(6..) else {
        return Ok(false);
    };
    let Some((name, button)) = rest.split_once(':') else {
        return Ok(false);
    };
    // The reference excludes the current world frame from a `CLICK` command
    // (`0x00563150`, `frame != CGWorldFrame::s_currentWorldFrame`).
    if name.eq_ignore_ascii_case("WorldFrame") {
        return Ok(false);
    }
    let Some(table) = click_frame(lua, name) else {
        return Ok(false);
    };
    if down {
        return Ok(true);
    }
    let handle = super::object::frame_handle_of(lua, &table)?;
    let id = lua
        .app_data_mut::<Model>()
        .expect("model app_data")
        .frame_id(handle);
    super::button::click_button(lua, id, button, false, false);
    Ok(true)
}

/// The frame a `SetOverrideBinding*` owner argument names. The reference reads `[0]` as a
/// `CSimpleFrame` and raises its usage line for anything else (`UIBindings_Scripts.cpp:200-214`);
/// `resolve_frame_wrapper` also accepts the restricted handle the secure-handler helper passes.
fn override_owner(lua: &Lua, value: Value, usage: &'static str) -> mlua::Result<u64> {
    let Some(table) = super::wrath_security::resolve_frame_wrapper(lua, &value)? else {
        return Err(mlua::Error::runtime(usage));
    };
    let handle = super::object::frame_handle_of(lua, &table)?;
    Ok(handle.fingerprint_bits())
}

/// The binding globals. `GetBinding(i)` answers the row's name and then every key bound to it
/// (`0x4b7f60`: `1 + matches` values), so a `HEADER_*` row answers its name alone, which the stock
/// window reads as three names (`Blizzard_BindingUI.lua:84`, `:87`). Only `GetNumBindings` and
/// `GetBinding` skip hidden rows. Each verb gates its arguments as the reference does and raises
/// its own `Usage:` line.
pub(super) fn install(lua: &Lua) -> mlua::Result<()> {
    lua.globals().set(
        "GetNumBindings",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_mut::<Model>().expect("model app_data");
            Ok(model.keybinds.visible().count())
        })?,
    )?;
    lua.globals().set(
        "GetBinding",
        lua.create_function(|lua, i: Value| {
            // `lua_isnumber` else the usage line (`0x4b7fe4`); the ordinal is `__ftol(i) - 1`
            // (`0x4b7f92`), and a miss leaves the name `""` (`0x4b7f98`), whose keys follow it.
            let i = super::binding_abi::number_arg(lua, i, "Usage: GetBinding(index)")?;
            let model = lua.app_data_mut::<Model>().expect("model app_data");
            let kb = &model.keybinds;
            let row = usize::try_from(i.wrapping_sub(1))
                .ok()
                .and_then(|i| kb.visible().nth(i));
            let name = match row {
                Some(Row::Header(h)) => h.as_str(),
                Some(Row::Command(c)) => kb.entries[*c].name.as_str(),
                None => "",
            };
            let mut out = vec![Value::String(lua.create_string(name)?)];
            for k in kb.keys_of(name) {
                out.push(Value::String(lua.create_string(k)?));
            }
            Ok(MultiValue::from_vec(out))
        })?,
    )?;
    // A stored binding signals `UPDATE_BINDINGS` before the verb returns 1 (`0x4b805b`); a refused
    // key returns nil and signals nothing. The key is `lua_isstring`-gated (`0x4b8083`); the command
    // is read only when `lua_isstring` (`0x4b8022`), so anything else, a boolean or a table
    // included, unbinds.
    lua.globals().set(
        "SetBinding",
        lua.create_function(|lua, (key, command): (Value, Value)| {
            let key = super::binding_abi::string_arg(
                lua,
                key,
                "Usage: SetBinding(\"KEY\"[, \"COMMAND\"])",
            )?;
            let command = super::binding_abi::optional_string(lua, &command);
            let ok = super::tick::verb(lua, |model| {
                let ok = model.keybinds.set_binding(&key, command.as_deref());
                if ok {
                    KeybindState::signal(model);
                }
                ok
            });
            Ok(if ok { Some(1) } else { None })
        })?,
    )?;
    // `RunBinding(command[, "up"])` (`0x4b8180`): the command's body through `RunCommand`
    // (`0x4b81e0`), a release when the second argument is `"up"` in any case (`0x4b81c5`), else a
    // press. Not a hardware event, so the movement functions' gate refuses unless a key's own
    // body is already running.
    lua.globals().set(
        "RunBinding",
        lua.create_function(|lua, (command, state): (Value, Option<Value>)| {
            let command =
                super::binding_abi::string_arg(lua, command, "Usage: RunBinding(\"COMMAND\")")?;
            let up = state
                .as_ref()
                .and_then(|v| super::binding_abi::optional_string(lua, v))
                .is_some_and(|s| s.eq_ignore_ascii_case("up"));
            run_command(lua, &command, !up)?;
            Ok(())
        })?,
    )?;
    lua.globals().set(
        "GetBindingKey",
        lua.create_function(|lua, command: Value| {
            let command =
                super::binding_abi::string_arg(lua, command, "Usage: GetBindingKey(\"COMMAND\")")?;
            let model = lua.app_data_mut::<Model>().expect("model app_data");
            let kb = &model.keybinds;
            let mut out = Vec::new();
            for k in kb.keys_of(&command) {
                out.push(Value::String(lua.create_string(k)?));
            }
            Ok(MultiValue::from_vec(out))
        })?,
    )?;
    lua.globals().set(
        "GetBindingAction",
        lua.create_function(|lua, key: Value| {
            let key = super::binding_abi::string_arg(lua, key, "Usage: GetBindingAction(\"KEY\")")?;
            let name = action_for_key(lua, &key);
            lua.create_string(&name)
        })?,
    )?;
    // 3.3.5's `GetBindingFromClick` (`UIParent.lua:3195`) calls this name; it is the same
    // key-to-command lookup as `GetBindingAction`, which 1.12 has. Only the Wrath host installs
    // it, keeping the 1.12 global surface exact.
    if lua
        .app_data_ref::<Model>()
        .is_some_and(|model| model.is_wrath())
    {
        lua.globals().set(
            "GetBindingByKey",
            lua.create_function(|lua, key: Value| {
                let key =
                    super::binding_abi::string_arg(lua, key, "Usage: GetBindingByKey(\"KEY\")")?;
                let name = action_for_key(lua, &key);
                lua.create_string(&name)
            })?,
        )?;
        clicks::install(lua)?;

        // `GetClickFrame(name)` (`0x00564130`): the frame for the click name, nil when the
        // global is absent, not a frame, or a frame under another name.
        lua.globals().set(
            "GetClickFrame",
            lua.create_function(|lua, name: Value| {
                let name =
                    super::binding_abi::string_arg(lua, name, r#"Usage: GetClickFrame("name")"#)?;
                Ok(click_frame(lua, &name))
            })?,
        )?;
        // `SetBindingClick(key, buttonName[, mouseButton][, mode])` (`0x00563940`): stores the
        // `CLICK <buttonName>:<mouseButton>` command on the current set, defaulting the mouse
        // button to `LeftButton`, signals `UPDATE_BINDINGS`, and answers 1; a refused key
        // answers nil. The host has one command per key, so the mode argument is not modelled.
        lua.globals().set(
            "SetBindingClick",
            lua.create_function(
                |lua, (key, button, mouse, _mode): (Value, Value, Option<Value>, Option<Value>)| {
                    let usage =
                        r#"Usage: SetBindingClick("KEY", "buttonName"[, "mouseButton"][, mode])"#;
                    let key = super::binding_abi::string_arg(lua, key, usage)?;
                    let button = super::binding_abi::string_arg(lua, button, usage)?;
                    let mouse = mouse
                        .as_ref()
                        .and_then(|value| super::binding_abi::optional_string(lua, value))
                        .unwrap_or_else(|| "LeftButton".to_string());
                    let command = format!("CLICK {button}:{mouse}");
                    let ok = super::tick::verb(lua, |model| {
                        let ok = model.keybinds.set_binding(&key, Some(&command));
                        if ok {
                            KeybindState::signal(model);
                        }
                        ok
                    });
                    Ok(if ok { Some(1) } else { None })
                },
            )?,
        )?;
        // `SetOverrideBindingClick(owner, isPriority, key, buttonName[, mouseButton])`
        // (`0x00563F10`): the override twin of `SetBindingClick`, with the owner's old entry on
        // that key removed first (`0x005603D0`). Returns no values.
        lua.globals().set(
            "SetOverrideBindingClick",
            lua.create_function(
                |lua,
                 (owner, priority, key, button, mouse): (
                    Value,
                    Option<Value>,
                    Value,
                    Value,
                    Option<Value>,
                )| {
                    let usage = r#"Usage: SetOverrideBindingClick(owner, isPriority, "KEY", "buttonName"[, "mouseButton"])"#;
                    let owner = override_owner(lua, owner, usage)?;
                    let key = super::binding_abi::string_arg(lua, key, usage)?;
                    let button = super::binding_abi::string_arg(lua, button, usage)?;
                    let mouse = mouse
                        .as_ref()
                        .and_then(|value| super::binding_abi::optional_string(lua, value))
                        .unwrap_or_else(|| "LeftButton".to_string());
                    let priority = super::binding_abi::bool_or_default(priority.as_ref(), false);
                    let command = format!("CLICK {button}:{mouse}");
                    let mut model = lua.app_data_mut::<Model>().expect("model app_data");
                    model
                        .keybinds
                        .overrides
                        .set(owner, priority, &key, Some(&command));
                    model.keybinds.generation += 1;
                    Ok(())
                },
            )?,
        )?;
        // `SetOverrideBinding(owner, isPriority, key[, command])` (`0x00563DB0`): the owner's
        // entry on that key, none with no command.
        lua.globals().set(
            "SetOverrideBinding",
            lua.create_function(
                |lua, (owner, priority, key, command): (Value, Option<Value>, Value, Option<Value>)| {
                    let usage = r#"Usage: SetOverrideBinding(owner, isPriority, "KEY"[, "COMMAND"])"#;
                    let owner = override_owner(lua, owner, usage)?;
                    let key = super::binding_abi::string_arg(lua, key, usage)?;
                    let command = command
                        .as_ref()
                        .and_then(|value| super::binding_abi::optional_string(lua, value));
                    let priority = super::binding_abi::bool_or_default(priority.as_ref(), false);
                    let mut model = lua.app_data_mut::<Model>().expect("model app_data");
                    model
                        .keybinds
                        .overrides
                        .set(owner, priority, &key, command.as_deref());
                    model.keybinds.generation += 1;
                    Ok(())
                },
            )?,
        )?;
        // `ClearOverrideBindings(owner)` (`0x005604F0`): every key's entry for that frame.
        lua.globals().set(
            "ClearOverrideBindings",
            lua.create_function(|lua, owner: Value| {
                let owner = override_owner(lua, owner, "Usage: ClearOverrideBindings(owner)")?;
                let mut model = lua.app_data_mut::<Model>().expect("model app_data");
                model.keybinds.overrides.clear(owner);
                model.keybinds.generation += 1;
                Ok(())
            })?,
        )?;
    }
    // The set's copy into the live table (`0x4b8252` → `0x4b6310`, destination 3) signals
    // `UPDATE_BINDINGS` (`0x4b649d`) before the verb returns. The set is read by `tonumber`
    // alone (`0x4b8228`, a non-number is 0); 3 and above raise the usage (`0x4b8232`-`0x4b823d`).
    lua.globals().set(
        "LoadBindings",
        lua.create_function(|lua, set: Value| {
            let set = super::binding_abi::ftol(super::binding_abi::coerced_number(lua, Some(set)));
            if set >= 3 {
                return Err(mlua::Error::RuntimeError(
                    "Usage: LoadBindings(0||1||2)".into(),
                ));
            }
            super::tick::verb(lua, |model| {
                if let Ok(set) = u32::try_from(set) {
                    model.keybinds.load(set);
                    KeybindState::signal(model);
                }
            });
            Ok(())
        })?,
    )?;
    // `SaveBindings` reads its set by `tonumber` alone (`0x4b8269`, a non-number is 0) and raises
    // the usage for any but 1 and 2 (`0x4b8275`-`0x4b8285`).
    lua.globals().set(
        "SaveBindings",
        lua.create_function(|lua, which: Value| {
            let which =
                super::binding_abi::ftol(super::binding_abi::coerced_number(lua, Some(which)));
            let which = match which {
                1 | 2 => which.unsigned_abs(),
                _ => {
                    return Err(mlua::Error::RuntimeError(
                        "Usage: SaveBindings(1||2)".into(),
                    ))
                }
            };
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            model.keybinds.save(which);
            Ok(())
        })?,
    )?;
    lua.globals().set(
        "GetCurrentBindingSet",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_mut::<Model>().expect("model app_data");
            Ok(model.keybinds.current_set)
        })?,
    )?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::{parse_bindings_wtf, KeybindRequest};
    use crate::bindings_xml::parse;
    use crate::script::UiScript;

    /// Three commands in the reference's shape, bodies counting their runs, and their defaults.
    const CORE: &str = r#"<Bindings>
        <Binding name="MOVEFORWARD" runOnUp="true" header="MOVEMENT">
            FWD_LAST = keystate
        </Binding>
        <Binding name="JUMP">JUMPS = (JUMPS or 0) + 1</Binding>
        <Binding name="CAMERAZOOMIN" header="CAMERA">ZOOMS = (ZOOMS or 0) + 1</Binding>
    </Bindings>"#;
    const DEFAULTS: &str = "bind W MOVEFORWARD\r\nbind UP MOVEFORWARD\r\nbind SPACE JUMP\r\n\
                            bind NUMPAD0 JUMP\r\nbind MOUSEWHEELUP CAMERAZOOMIN\r\n";

    pub(super) fn wrath_script() -> UiScript {
        let mut s = UiScript::with_target(crate::script::UiTarget::Wrath335).unwrap();
        s.set_default_bindings(parse_bindings_wtf(DEFAULTS));
        s.load_binding_set(1);
        s.register_bindings(&parse(CORE).unwrap());
        s
    }

    fn script() -> UiScript {
        let mut s = UiScript::new().unwrap();
        s.set_default_bindings(parse_bindings_wtf(DEFAULTS));
        s.load_binding_set(1);
        s.register_bindings(&parse(CORE).unwrap());
        s
    }

    /// Every row `GetBinding` answers, each as its values in order.
    fn rows(s: &UiScript) -> Vec<Vec<String>> {
        s.eval(
            "local out = {} \
             for i = 1, GetNumBindings() do out[i] = { GetBinding(i) } end \
             return out",
        )
        .unwrap()
    }

    fn row(values: &[&str]) -> Vec<String> {
        values.iter().map(|v| v.to_string()).collect()
    }

    #[test]
    fn the_list_reads_like_the_reference() {
        let s = script();
        // A header row answers its name alone; a command, its name and then every key, no
        // category (`0x4b7f60`).
        assert_eq!(
            rows(&s),
            [
                row(&["HEADER_MOVEMENT"]),
                row(&["MOVEFORWARD", "W", "UP"]),
                row(&["JUMP", "SPACE", "NUMPAD0"]),
                row(&["HEADER_CAMERA"]),
                row(&["CAMERAZOOMIN", "MOUSEWHEELUP"]),
            ]
        );
        // Every key, not two.
        s.run(r#"SetBinding("F", "JUMP")"#).unwrap();
        assert_eq!(rows(&s)[2], row(&["JUMP", "SPACE", "NUMPAD0", "F"]));
        assert!(s
            .eval::<bool>(r#"return GetBinding(0) == "" and GetBinding(6) == """#)
            .unwrap());
        assert_eq!(
            s.eval::<String>(r#"return GetBindingAction("NUMPAD0")"#)
                .unwrap(),
            "JUMP"
        );
        assert_eq!(
            s.eval::<String>(r#"return GetBindingAction("G")"#).unwrap(),
            "",
            "an unbound key reads as the empty command, like the client"
        );
    }

    /// `GetBindingKey` answers every key of a command (`0x4b80d0`-`0x4b80f6`), and `GetBinding`
    /// every key after the name, which is `""` for an ordinal that names no row (`0x4b7f98`).
    #[test]
    fn the_getters_answer_every_key_and_an_empty_name_past_the_list() {
        let s = script();
        s.run(r#"SetBinding("F", "JUMP") SetBinding("G", "JUMP")"#)
            .unwrap();
        let count = |code: &str| -> u32 {
            s.eval(&format!(
                "local function n(...) return arg.n end return n({code})"
            ))
            .unwrap()
        };
        assert_eq!(count(r#"GetBindingKey("JUMP")"#), 4);
        assert_eq!(
            s.eval::<Vec<String>>(r#"return { GetBindingKey("jump") }"#)
                .unwrap(),
            row(&["SPACE", "NUMPAD0", "F", "G"])
        );
        assert_eq!(count("GetBinding(3)"), 5);
        // The ordinal is `__ftol(i) - 1`: 3.7 is row 3, and "3" coerces.
        assert_eq!(count("GetBinding(3.7)"), 5);
        assert_eq!(count(r#"GetBinding("3")"#), 5);
        for miss in ["0", "-1", "99", "0.5"] {
            assert_eq!(
                s.eval::<Vec<String>>(&format!("return {{ GetBinding({miss}) }}"))
                    .unwrap(),
                row(&[""]),
                "GetBinding({miss})"
            );
        }
    }

    /// Wrath's `GetBindingFromClick` asks for the action by chord; the answer must match
    /// `GetBindingAction`, and an unbound chord is `""` rather than an error.
    #[test]
    fn get_binding_by_key_is_the_action_lookup() {
        let s = wrath_script();
        for (key, want) in [("W", "MOVEFORWARD"), ("SPACE", "JUMP"), ("F", "")] {
            assert_eq!(
                s.eval::<String>(&format!("return GetBindingByKey(\"{key}\")"))
                    .unwrap(),
                want
            );
            assert_eq!(
                s.eval::<String>(&format!("return GetBindingAction(\"{key}\")"))
                    .unwrap(),
                want
            );
        }
    }

    /// Each binding verb's bad argument raises its own usage line (`0x4b7fe4`, `0x4b8083`,
    /// `0x4b8101`, `0x4b8166`, `0x4b8284`); `SetBinding`'s command is read only when it is a string
    /// or number (`0x4b8022`), so a boolean or a table unbinds.
    #[test]
    fn the_binding_verbs_gate_their_arguments_as_the_client_does() {
        let s = script();
        for (code, want) in [
            (r#"GetBinding("x")"#, "Usage: GetBinding(index)"),
            ("GetBinding()", "Usage: GetBinding(index)"),
            ("SetBinding()", r#"Usage: SetBinding("KEY"[, "COMMAND"])"#),
            ("SetBinding({})", r#"Usage: SetBinding("KEY"[, "COMMAND"])"#),
            ("GetBindingKey()", r#"Usage: GetBindingKey("COMMAND")"#),
            ("GetBindingAction(nil)", r#"Usage: GetBindingAction("KEY")"#),
            ("SaveBindings(3)", "Usage: SaveBindings(1||2)"),
            ("SaveBindings(0)", "Usage: SaveBindings(1||2)"),
            (r#"SaveBindings("x")"#, "Usage: SaveBindings(1||2)"),
            ("SaveBindings()", "Usage: SaveBindings(1||2)"),
        ] {
            let e = s.run(code).unwrap_err().to_string();
            assert!(e.contains(want), "{code}: {e}");
        }
        assert_eq!(
            s.eval::<i64>(r#"return SetBinding("SPACE", false)"#)
                .unwrap(),
            1
        );
        assert_eq!(
            s.eval::<String>(r#"return GetBindingAction("SPACE")"#)
                .unwrap(),
            "",
            "a boolean command unbinds"
        );
        s.run(r#"SetBinding("NUMPAD0", {})"#).unwrap();
        assert_eq!(
            s.eval::<String>(r#"return GetBindingAction("NUMPAD0")"#)
                .unwrap(),
            ""
        );
        s.run(r#"SaveBindings("1")"#).unwrap();
        assert_eq!(s.eval::<u32>("return GetCurrentBindingSet()").unwrap(), 1);
    }

    /// The core file is read as the reference reads it: a first row with no header files under
    /// none, where an addon's opens a row of its own name (the deviation on `register`).
    #[test]
    fn the_core_file_opens_no_header_of_its_own() {
        let s = UiScript::new().unwrap();
        s.register_bindings(
            &parse(r#"<Bindings><Binding name="A">x()</Binding></Bindings>"#).unwrap(),
        );
        assert_eq!(rows(&s), [row(&["A"])]);
    }

    /// `SetBinding` signals `UPDATE_BINDINGS` before it returns 1 (`0x4b805b`), its handler reading
    /// the new key; a refused key signals nothing. `LoadBindings` signals from the copy into the
    /// live set (`0x4b649d`).
    #[test]
    fn the_binding_verbs_signal_update_bindings_in_place() {
        let mut s = script();
        let _ = s.take_keybinds_signal_owed(); // the fixture's own load
        crate::script::tick::heard::listen(&s, &["UPDATE_BINDINGS"], Some("GetBindingAction('F')"));
        s.run(r#"SetBinding("F", "JUMP")"#).unwrap();
        assert_eq!(
            crate::script::tick::heard::take(&s),
            ["UPDATE_BINDINGS JUMP"]
        );
        s.run(r#"SetBinding("NOT A KEY", "JUMP")"#).unwrap();
        assert!(crate::script::tick::heard::take(&s).is_empty());
        s.run("LoadBindings(0)").unwrap();
        assert_eq!(crate::script::tick::heard::take(&s), ["UPDATE_BINDINGS "]);
        assert!(
            !s.take_keybinds_signal_owed(),
            "a verb's signal makes no debt"
        );
    }

    /// The seed's copy into set 3 (`0x4b649d`) and `SetBinding` (`0x4b805b`) signal separately: a
    /// verb in between does not pay the load's debt.
    #[test]
    fn a_verb_does_not_pay_a_host_loads_signal() {
        let mut s = script();
        s.load_binding_set(1);
        s.run(r#"SetBinding("F", "JUMP") LoadBindings(1)"#).unwrap();
        assert!(
            s.take_keybinds_signal_owed(),
            "the load's own signal is still owed"
        );
        assert!(!s.take_keybinds_signal_owed());
    }

    /// `LoadBindings` reads its set with a bare `tonumber` (`0x4b8228`) and raises its usage for
    /// 3 and above (`0x4b8232`-`0x4b823d`), loading and signalling nothing; a non-number is set 0.
    #[test]
    fn load_bindings_raises_its_usage_past_set_two() {
        let s = script();
        crate::script::tick::heard::listen(&s, &["UPDATE_BINDINGS"], None);
        let err = s.run("LoadBindings(3)").unwrap_err().to_string();
        assert!(err.contains("Usage: LoadBindings(0||1||2)"), "{err}");
        assert!(crate::script::tick::heard::take(&s).is_empty());
        s.run(r#"SetBinding("F", "JUMP") LoadBindings("x")"#)
            .unwrap();
        assert_eq!(
            s.eval::<String>(r#"return GetBindingAction("F")"#).unwrap(),
            "",
            "a non-number restores the defaults"
        );
    }

    #[test]
    fn set_binding_steals_and_refuses_only_a_key_string_that_is_not_a_key() {
        let s = script();
        let g0 = s.keybinds_generation();
        // W leaves MOVEFORWARD (UP slides up) and joins the end of JUMP's list.
        assert!(s
            .eval::<bool>(r#"return SetBinding("W", "JUMP") == 1"#)
            .unwrap());
        assert!(s
            .eval::<bool>(
                r#"local k1, k2 = GetBindingKey("MOVEFORWARD"); return k1 == "UP" and k2 == nil"#
            )
            .unwrap());
        assert_eq!(
            s.eval::<String>(r#"return GetBindingAction("W")"#).unwrap(),
            "JUMP"
        );
        s.run(r#"SetBinding("SPACE")"#).unwrap();
        assert_eq!(
            s.eval::<String>(r#"return GetBindingAction("SPACE")"#)
                .unwrap(),
            ""
        );
        // The command is never read (`0x4b7490`): a name no file declared is stored and
        // answered.
        assert!(s
            .eval::<bool>(r#"return SetBinding("CTRL-Y", "TOGGLESTATS") == 1"#)
            .unwrap());
        assert_eq!(
            s.eval::<String>(r#"return GetBindingAction("CTRL-Y")"#)
                .unwrap(),
            "TOGGLESTATS"
        );
        // The wheel binds to a `runOnUp` command: `0x4b7490` never reads the command.
        assert!(s
            .eval::<bool>(r#"return SetBinding("SHIFT-MOUSEWHEELUP", "MOVEFORWARD") == 1"#)
            .unwrap());
        assert!(s
            .eval::<bool>(r#"return SetBinding("MOUSEWHEELDOWN", "CAMERAZOOMIN") == 1"#)
            .unwrap());
        // Refused by `IsValidBindingKeyString` (`0x4b7890`), on the pure unbind too.
        for bad in ["SHIFT", "ALT", "UNKNOWN", "SCROLLLOCK", "SHIFT-LEFTBRACKET"] {
            assert!(
                s.eval::<bool>(&format!(r#"return SetBinding("{bad}", "JUMP") == nil"#))
                    .unwrap(),
                "{bad} is not a bindable key string"
            );
            assert!(
                s.eval::<bool>(&format!(r#"return SetBinding("{bad}") == nil"#))
                    .unwrap(),
                "{bad} fails the same validator on the pure unbind"
            );
        }
        for good in [
            "SHIFT-CTRL-ALT-K",
            "CTRL-SHIFT-K",
            "-",
            "BUTTON5",
            "NUMPAD7",
            "F11",
            "NUMPADEQUALS",
            "PRINTSCREEN",
        ] {
            assert!(
                s.eval::<bool>(&format!(r#"return SetBinding("{good}", "JUMP") == 1"#))
                    .unwrap(),
                "{good} is a bindable key string"
            );
        }
        assert!(s
            .eval::<bool>(r#"return SetBinding("LEFTBRACKET", "JUMP") == 1"#)
            .unwrap());
        assert_eq!(
            s.eval::<String>(r#"return GetBindingAction("[")"#).unwrap(),
            "JUMP",
            "the alias is normalized to its literal character before it is stored"
        );
        // The validator is case-sensitive: a lower-case key string is refused.
        assert!(s
            .eval::<bool>(r#"return SetBinding("shift-w", "JUMP") == nil"#)
            .unwrap());
        assert!(
            s.keybinds_generation() > g0,
            "mutations bump the generation"
        );
    }

    #[test]
    fn the_three_set_model_loads_saves_and_deletes_like_the_reference() {
        let mut s = script();
        assert_eq!(s.current_binding_set(), 1);
        assert!(!s.character_bindings_exist());
        s.run(r#"SetBinding("F", "JUMP")"#).unwrap();
        s.run("SaveBindings(2)").unwrap();
        assert_eq!(s.current_binding_set(), 2);
        assert!(s.character_bindings_exist());
        assert_eq!(s.take_keybind_requests(), vec![KeybindRequest::Save(2)]);
        // Reset To Default keeps the character set current.
        s.run("LoadBindings(0)").unwrap();
        assert_eq!(
            s.eval::<String>(r#"return GetBindingAction("F")"#).unwrap(),
            ""
        );
        assert_eq!(
            s.eval::<String>(r#"return GetBindingAction("W")"#).unwrap(),
            "MOVEFORWARD"
        );
        assert_eq!(s.current_binding_set(), 2);
        // Cancel reloads the saved character set.
        s.run("LoadBindings(2)").unwrap();
        assert_eq!(
            s.eval::<String>(r#"return GetBindingAction("F")"#).unwrap(),
            "JUMP"
        );
        // Saving the account set drops the character set, the confirmed delete.
        s.run("SaveBindings(1)").unwrap();
        assert_eq!(s.current_binding_set(), 1);
        assert!(!s.character_bindings_exist());
        assert_eq!(s.take_keybind_requests(), vec![KeybindRequest::Save(1)]);
    }

    #[test]
    fn an_addons_bindings_xml_registers_as_ordinary_rows() {
        let s = script();
        let parsed = parse(
            r#"<Bindings>
                <Binding name="PROBEHOLD" runOnUp="true" header="PROBE">
                    PROBE_LAST = keystate
                </Binding>
                <Binding name="PROBEEDGE">PROBE_EDGE = 1</Binding>
                <Binding name="PROBEHIDDEN" hidden="true">Hidden();</Binding>
                <Binding name="MOVEFORWARD">HIJACKED = 1</Binding>
            </Bindings>"#,
        )
        .expect("well-formed");
        let g0 = s.keybinds_generation();
        s.register_addon_bindings("ProbeAddon", &parsed);
        assert!(
            s.keybinds_generation() > g0,
            "registration must move the generation — it is the app's re-derive-dispatch signal"
        );

        // Its header row, then two commands: the addon's `MOVEFORWARD` is skipped and
        // `PROBEHIDDEN` is not listed.
        assert_eq!(s.eval::<usize>("return GetNumBindings()").unwrap(), 8);
        assert_eq!(
            rows(&s)[5..],
            [
                row(&["HEADER_PROBE"]),
                row(&["PROBEHOLD"]),
                row(&["PROBEEDGE"])
            ]
        );
        assert!(s
            .eval::<bool>(
                r#"local k1, k2 = GetBindingKey("MOVEFORWARD"); return k1 == "W" and k2 == "UP""#
            )
            .unwrap());
        assert!(s.execute_binding("MOVEFORWARD", true).unwrap());
        assert!(
            s.eval::<bool>("return HIJACKED == nil").unwrap(),
            "the first definition keeps the name"
        );

        // The hidden row is not enumerated, but binds and is found by key.
        assert!(s
            .eval::<bool>(
                r#"for i = 1, GetNumBindings() do
                       if GetBinding(i) == "PROBEHIDDEN" then return false end
                   end
                   return true"#
            )
            .unwrap());
        assert!(s
            .eval::<bool>(r#"return SetBinding("H", "PROBEHIDDEN") == 1"#)
            .unwrap());
        assert_eq!(
            s.eval::<String>(r#"return GetBindingAction("H")"#).unwrap(),
            "PROBEHIDDEN"
        );

        // A duplicate's header is never read (`0x4b70f1`-`0x4b717e`); a header already in the
        // list is refused and the row files under the open one (`0x4b71c9`-`0x4b7258`); a hidden
        // row's header is a row, since the header is written before the hidden test (`0x4b73bc`).
        let parsed = parse(
            r#"<Bindings>
                <Binding name="JUMP" header="DUPLICATE">Dup();</Binding>
                <Binding name="PROBEAGAIN" header="PROBE">Again();</Binding>
                <Binding name="PROBEHIDDENHEAD" header="QUIET" hidden="true">Quiet();</Binding>
            </Bindings>"#,
        )
        .expect("well-formed");
        s.register_addon_bindings("ProbeMore", &parsed);
        assert_eq!(
            rows(&s)[8..],
            [row(&["PROBEAGAIN"]), row(&["HEADER_QUIET"])]
        );

        // A file with no header opens a row of the addon's name (the deviation on `register`).
        let parsed = parse(r#"<Bindings><Binding name="LIBKEY">Lib();</Binding></Bindings>"#)
            .expect("well-formed");
        s.register_addon_bindings("ProbeLib", &parsed);
        assert_eq!(
            rows(&s)[10..],
            [row(&["HEADER_ProbeLib"]), row(&["LIBKEY"])]
        );
    }

    /// The PC build's filter on every OS (`0x4b70c3`-`0x4b70e5` against `"windows"`), so the
    /// stock `platform="mac"` iTunes rows are never commands.
    #[test]
    fn a_binding_for_another_platform_does_not_register() {
        let s = script();
        let parsed = parse(
            r#"<Bindings>
                <Binding name="PROBEHERE" platform="Windows">Here();</Binding>
                <Binding name="PROBEMAC" platform="mac" header="ITUNES_REMOTE">Mac();</Binding>
                <Binding name="PROBEANYWHERE">Anywhere();</Binding>
            </Bindings>"#,
        )
        .unwrap();
        s.register_addon_bindings("Probe", &parsed);

        let names: Vec<String> = s.keybind_snapshot().into_iter().map(|(n, _)| n).collect();
        assert!(names.iter().any(|n| n == "PROBEHERE"), "{names:?}");
        assert!(names.iter().any(|n| n == "PROBEANYWHERE"), "{names:?}");
        assert!(
            !names.iter().any(|n| n == "PROBEMAC"),
            "a foreign-platform row registered: {names:?}"
        );
        assert!(
            !rows(&s).contains(&row(&["HEADER_ITUNES_REMOTE"])),
            "the skipped node's header is never read"
        );
    }

    /// A stored set is the whole key table, as the reference's `bindings-cache.wtf` is: loading it
    /// replaces the live keys, and a key it lacks is unbound.
    #[test]
    fn host_seeding_feeds_load() {
        let mut s = script();
        s.seed_binding_set(1, Some(vec![("F".into(), "JUMP".into())]));
        s.load_binding_set(1);
        assert_eq!(
            s.eval::<String>(r#"return GetBindingAction("F")"#).unwrap(),
            "JUMP"
        );
        assert_eq!(
            s.eval::<String>(r#"return GetBindingAction("W")"#).unwrap(),
            ""
        );
        let snap = s.keybind_snapshot();
        assert_eq!(snap[1], ("JUMP".to_string(), vec!["F".to_string()]));
    }

    /// The `.wtf` reader (`0x4b6140`): CR or LF ends a line, `bind ` opens one in any case, the key
    /// runs to the next space and the command is the rest; `SetBinding` then refuses a bad key and
    /// a later line steals an earlier one's key.
    #[test]
    fn a_bindings_wtf_reads_as_the_reference_reads_it() {
        let pairs = parse_bindings_wtf(
            "bind W MOVEFORWARD\r\nBIND UP MOVEFORWARD\n# a note\r\nbound X Y\r\n\
             bind SCROLLLOCK JUMP\r\nbind SPACE JUMP\r\nbind SPACE SITORSTAND\r\n",
        );
        assert_eq!(pairs.len(), 5, "{pairs:?}");
        let mut s = UiScript::new().unwrap();
        s.set_default_bindings(pairs);
        assert_eq!(
            s.default_bindings(),
            [
                ("W".to_string(), "MOVEFORWARD".to_string()),
                ("UP".to_string(), "MOVEFORWARD".to_string()),
                ("SPACE".to_string(), "SITORSTAND".to_string()),
            ]
        );
    }

    /// `RunBinding(command[, "up"])` runs the body through `RunCommand` in the call
    /// (`0x4b8180`-`0x4b81e0`): `keystate` set for the run and nil after (`0x4b7c42`), a release
    /// only for a `runOnUp` command (`0x4b7bf1`), an unknown name a no-op, no name an error.
    #[test]
    fn run_binding_runs_the_body_in_the_call() {
        let s = script();
        s.run(r#"RunBinding("JUMP") RunBinding("JUMP", "up") RunBinding("NOSUCHCOMMAND")"#)
            .unwrap();
        assert_eq!(s.eval::<i64>("return JUMPS").unwrap(), 1);
        s.run(r#"RunBinding("moveforward")"#).unwrap();
        assert_eq!(s.eval::<String>("return FWD_LAST").unwrap(), "down");
        s.run(r#"RunBinding("MOVEFORWARD", "UP")"#).unwrap();
        assert_eq!(s.eval::<String>("return FWD_LAST").unwrap(), "up");
        assert!(s.eval::<bool>("return keystate == nil").unwrap());
        let err = s.run("RunBinding()").unwrap_err().to_string();
        assert!(err.contains(r#"Usage: RunBinding("COMMAND")"#), "{err}");
        // Nested, the inner run's nil is what the outer body sees after it: nothing restores.
        s.register_bindings(
            &parse(
                r#"<Bindings><Binding name="OUTER">
                    RunBinding("JUMP") OUTER_AFTER = tostring(keystate)
                </Binding></Bindings>"#,
            )
            .unwrap(),
        );
        assert!(s.execute_binding("OUTER", true).unwrap());
        assert_eq!(s.eval::<String>("return OUTER_AFTER").unwrap(), "nil");
    }

    /// `execute_binding` is `ExecuteBinding`'s `RunCommand`: the press runs, the release runs only
    /// a `runOnUp` body, and nothing ran answers false.
    #[test]
    fn execute_binding_answers_whether_a_body_ran() {
        let s = script();
        assert!(s.execute_binding("JUMP", true).unwrap());
        assert!(!s.execute_binding("JUMP", false).unwrap());
        assert!(s.execute_binding("MOVEFORWARD", false).unwrap());
        assert!(!s.execute_binding("TOGGLESTATS", true).unwrap());
        assert_eq!(s.eval::<i64>("return JUMPS").unwrap(), 1);
    }

    /// The dispatch view of one chord: the base key or an active override, whichever wins.
    fn command_for(s: &UiScript, key: &str) -> Option<String> {
        s.binding_keys()
            .into_iter()
            .find(|(bound, _)| bound.eq_ignore_ascii_case(key))
            .map(|(_, command)| command)
    }

    /// `GetClickFrame(name)` (`0x00564130`): the global's live frame when its own name matches,
    /// nil for a missing or non-frame global, and the Wrath-only name.
    #[test]
    fn get_click_frame_answers_the_named_frame_and_nil_elsewhere() {
        let s = wrath_script();
        s.run(r#"CreateFrame("Frame", "ClickTarget") NotAFrame = 1"#)
            .unwrap();
        assert!(s
            .eval::<bool>(r#"return GetClickFrame("ClickTarget") == ClickTarget"#)
            .unwrap());
        assert!(s
            .eval::<bool>(r#"return GetClickFrame("Missing") == nil"#)
            .unwrap());
        assert!(s
            .eval::<bool>(r#"return GetClickFrame("NotAFrame") == nil"#)
            .unwrap());
        let err = s.run("GetClickFrame()").unwrap_err().to_string();
        assert!(err.contains(r#"Usage: GetClickFrame("name")"#), "{err}");
        let vanilla = UiScript::new().unwrap();
        assert!(
            vanilla.eval::<bool>("return GetClickFrame == nil").unwrap(),
            "the 1.12.1 surface has no click-frame verb"
        );
    }

    /// `SetBindingClick` (`0x00563940`): stores `CLICK <button>:<mouse>`, defaults the mouse
    /// button to `LeftButton`, signals and answers 1, and the stored command clicks the frame.
    #[test]
    fn set_binding_click_stores_and_dispatches_a_click_command() {
        let s = wrath_script();
        s.run(
            r#"
            ClickMe = CreateFrame("Button", "ClickMe")
            Clicked = 0
            ClickMe:SetScript("OnClick", function() Clicked = Clicked + 1 end)
            R = SetBindingClick("CTRL-1", "ClickMe", "LeftButton")
            R2 = SetBindingClick("CTRL-2", "ClickMe")
            "#,
        )
        .unwrap();
        assert_eq!(s.eval::<i64>("return R").unwrap(), 1);
        assert_eq!(
            s.eval::<Vec<String>>(r#"return { GetBindingKey("CLICK ClickMe:LeftButton") }"#)
                .unwrap(),
            vec!["CTRL-1".to_string(), "CTRL-2".to_string()],
            "the explicit and default mouse button compose the same command"
        );
        assert!(s
            .execute_binding("CLICK ClickMe:LeftButton", false)
            .unwrap());
        assert_eq!(s.eval::<i64>("return Clicked").unwrap(), 1);
        assert!(
            s.eval::<bool>(r#"return SetBindingClick("NOT A KEY", "ClickMe") == nil"#)
                .unwrap(),
            "a refused key answers nil, as SetBinding does"
        );
        let err = s.run("SetBindingClick('CTRL-3')").unwrap_err().to_string();
        assert!(err.contains("Usage: SetBindingClick"), "{err}");
    }

    /// `SetOverrideBindingClick` (`0x00563F10`) and `ClearOverrideBindings` (`0x005604F0`):
    /// the override lays over the live key, priority 1 beats priority 0, and clearing one owner
    /// leaves the other's entry.
    #[test]
    fn override_click_bindings_overlay_dispatch_and_clear_per_owner() {
        let s = wrath_script();
        s.run(
            r#"
            Owner = CreateFrame("Frame", "OverrideOwner")
            Other = CreateFrame("Frame", "OtherOwner")
            First = CreateFrame("Button", "OverrideFirst")
            Second = CreateFrame("Button", "OverrideSecond")
            FirstClicks = 0
            SecondClicks = 0
            First:SetScript("OnClick", function() FirstClicks = FirstClicks + 1 end)
            Second:SetScript("OnClick", function() SecondClicks = SecondClicks + 1 end)
            SetOverrideBindingClick(Owner, false, "CTRL-3", "OverrideFirst", "LeftButton")
            "#,
        )
        .unwrap();
        assert_eq!(
            command_for(&s, "CTRL-3"),
            Some("CLICK OverrideFirst:LeftButton".to_string()),
            "an override key with no base binding joins the dispatch view"
        );
        s.run(r#"SetOverrideBindingClick(Other, true, "CTRL-3", "OverrideSecond", "LeftButton")"#)
            .unwrap();
        assert_eq!(
            command_for(&s, "CTRL-3"),
            Some("CLICK OverrideSecond:LeftButton".to_string()),
            "priority 1 wins over priority 0"
        );
        assert!(s
            .execute_binding("CLICK OverrideSecond:LeftButton", false)
            .unwrap());
        assert_eq!(s.eval::<i64>("return SecondClicks").unwrap(), 1);

        s.run("ClearOverrideBindings(Other)").unwrap();
        assert_eq!(
            command_for(&s, "CTRL-3"),
            Some("CLICK OverrideFirst:LeftButton".to_string()),
            "clearing the priority owner uncovers the other owner's entry"
        );
        s.run("ClearOverrideBindings(Owner)").unwrap();
        assert_eq!(command_for(&s, "CTRL-3"), None);

        let err = s.run("ClearOverrideBindings({})").unwrap_err().to_string();
        assert!(err.contains("Usage: ClearOverrideBindings(owner)"), "{err}");
        let err = s
            .run(r#"SetOverrideBindingClick({}, false, "CTRL-4", "OverrideFirst")"#)
            .unwrap_err()
            .to_string();
        assert!(err.contains("Usage: SetOverrideBindingClick"), "{err}");
    }
}

#[cfg(test)]
mod addon_persistence_tests {
    use super::tests::wrath_script;
    use crate::bindings_xml::Binding;
    use crate::script::UiScript;

    fn binding(name: &str) -> Binding {
        Binding {
            name: name.into(),
            header: None,
            run_on_up: false,
            hidden: false,
            platform: None,
            body: "AddonBindingRan = true".into(),
        }
    }

    fn keys(s: &UiScript, name: &str) -> Vec<String> {
        s.keybind_snapshot()
            .into_iter()
            .find(|(n, _)| n == name)
            .map(|(_, k)| k)
            .unwrap_or_default()
    }

    /// The stored set is seeded at boot, before the addon's `Bindings.xml` registers at world
    /// entry; the keys are their own table, so the chord is there when the command arrives.
    #[test]
    fn an_addon_binding_restores_its_stored_chord_registered_after_the_seed() {
        let mut s = UiScript::new().unwrap();
        s.seed_binding_set(
            1,
            Some(vec![
                ("SPACE".into(), "JUMP".into()),
                ("CTRL-X".into(), "MYADDONTOGGLE".into()),
            ]),
        );
        s.load_binding_set(1);
        s.register_addon_bindings("MyAddon", &[binding("MYADDONTOGGLE")]);
        assert_eq!(keys(&s, "MYADDONTOGGLE"), ["CTRL-X"]);
        assert!(s.execute_binding("MYADDONTOGGLE", true).unwrap());
    }

    #[test]
    fn an_addon_binding_with_no_stored_chord_registers_unbound() {
        let mut s = UiScript::new().unwrap();
        s.seed_binding_set(1, Some(vec![("Q".into(), "SOMETHINGELSE".into())]));
        s.load_binding_set(1);
        s.register_addon_bindings("MyAddon", &[binding("MYADDONTOGGLE")]);
        assert!(keys(&s, "MYADDONTOGGLE").is_empty());
    }

    #[test]
    fn the_character_set_wins_for_an_addon_command() {
        let mut s = UiScript::new().unwrap();
        s.seed_binding_set(1, Some(vec![("CTRL-X".into(), "MYADDONTOGGLE".into())]));
        s.seed_binding_set(2, Some(vec![("ALT-Z".into(), "MYADDONTOGGLE".into())]));
        s.load_binding_set(2);
        s.register_addon_bindings("MyAddon", &[binding("MYADDONTOGGLE")]);
        assert_eq!(keys(&s, "MYADDONTOGGLE"), ["ALT-Z"]);
    }

    /// The modified clicks follow the `<ModifiedClick>` rows (an empty action dropped at parse, a
    /// repeated one refused at registration), `SetModifiedClick` edits the live set and refuses an
    /// undeclared action or an unparsable chord, a mouse-button chord matches only the click being
    /// dispatched, and `SaveBindings`/`LoadBindings` carry the clicks with the keys.
    #[test]
    fn modified_clicks_follow_their_rows_and_the_binding_sets() {
        let mut s = wrath_script();
        let file = crate::bindings_xml::parse_file(
            r#"<Bindings>
                <ModifiedClick action="SELFCAST" default="ALT"/>
                <ModifiedClick action="CHATLINK" default="SHIFT-BUTTON1"/>
                <ModifiedClick action="SELFCAST" default="CTRL"/>
                <ModifiedClick action="" default="SHIFT"/>
            </Bindings>"#,
        )
        .unwrap();
        assert_eq!(file.modified_clicks.len(), 3, "the empty action is skipped");
        s.register_modified_clicks(&file.modified_clicks);
        assert_eq!(
            s.eval::<(i64, String, String, Option<String>)>(
                "return GetNumModifiedClickActions(), GetModifiedClickAction(1), \
                 GetModifiedClick('selfcast'), GetModifiedClickAction(3)"
            )
            .unwrap(),
            (2, "SELFCAST".into(), "ALT".into(), None),
            "the repeated SELFCAST keeps its first default"
        );
        assert_eq!(
            s.eval::<Option<String>>("return GetModifiedClick('NOPE')")
                .unwrap(),
            None
        );

        s.eval::<()>("SetModifiedClick('CHATLINK', 'ctrl-button1')")
            .unwrap();
        for bad in [
            "SetModifiedClick('NOPE', 'ALT')",
            "SetModifiedClick('CHATLINK', 'SHIFT-Q')",
        ] {
            let e = s.run(bad).unwrap_err().to_string();
            assert!(
                e.contains("SetModifiedClick(): Unknown action"),
                "{bad}: {e}"
            );
        }
        assert_eq!(
            s.eval::<String>("return GetModifiedClick('CHATLINK')")
                .unwrap(),
            "CTRL-BUTTON1"
        );

        s.set_modifiers(false, true, false);
        let during = |button: &str| {
            super::clicks::with_click_button(s.lua(), button, || {
                s.eval::<Option<i64>>("return IsModifiedClick('CHATLINK')")
                    .unwrap()
            })
        };
        assert_eq!(during("LeftButton"), Some(1), "ctrl-left click");
        assert_eq!(
            during("RightButton"),
            None,
            "the chord names the left button"
        );
        assert_eq!(
            s.eval::<Option<i64>>("return IsModifiedClick('CHATLINK')")
                .unwrap(),
            Some(1),
            "outside a click the button is not asked"
        );

        s.eval::<()>("SaveBindings(1)").unwrap();
        assert_eq!(
            s.modified_click_overrides(),
            [("CHATLINK".to_string(), "CTRL-BUTTON1".to_string())],
            "only the changed action is stored"
        );
        s.eval::<()>("LoadBindings(0)").unwrap();
        assert_eq!(
            s.eval::<String>("return GetModifiedClick('CHATLINK')")
                .unwrap(),
            "SHIFT-BUTTON1",
            "set 0 is the rows' defaults"
        );
        s.seed_click_set(2, Some(vec![("SELFCAST".into(), "NONE".into())]));
        s.eval::<()>("LoadBindings(2)").unwrap();
        assert_eq!(
            s.eval::<(String, String)>(
                "return GetModifiedClick('SELFCAST'), GetModifiedClick('CHATLINK')"
            )
            .unwrap(),
            ("NONE".into(), "SHIFT-BUTTON1".into()),
            "the character set is its own diff against the defaults"
        );
        s.eval::<()>("LoadBindings(1)").unwrap();
        assert_eq!(
            s.eval::<String>("return GetModifiedClick('CHATLINK')")
                .unwrap(),
            "CTRL-BUTTON1"
        );
    }
}
