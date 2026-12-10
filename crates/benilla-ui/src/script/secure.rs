//! The minimum 3.3.5a `SecureHandler*` surface installed addons need to load. The host evaluates
//! wrapped scripts and state-driver handlers through its restricted snippet runner. Stack-context
//! taint blocks covered protected-frame mutations during combat; data-value taint remains absent.
//!
//! - `SecureHandlerStateTemplate`/`SecureHandlerClickTemplate` are registered as native empty
//!   templates so `CreateFrame` resolves them and the frame loads.
//! - `RegisterStateDriver` validates and stores a bounded `(state, condition)` row;
//!   `tick_state_drivers` re-evaluates it and runs `_onstate-<state>` when the value changes,
//!   matching `SecureHandler_StateOnAttributeChanged` (`SecureHandlers.lua`).
//! - Unit watches update visibility or `state-unitexists` immediately on registration and on
//!   the stock state-driver refresh cadence, using `SecureButton_GetUnit` when FrameXML supplies it.
//! - `WrapScript` validates and stores bounded before/after bodies; `event::fire` runs them
//!   around the wrapped widget script with the 3.3.5 signatures and return-value rules
//!   (`LOCAL_Wrap_Handlers`/`CreateWrapClosure`, `SecureHandlers.lua`).
//! - `hasSecureHandler` is a true field on a frame created with one of those templates, matching
//!   the client's marker without claiming the frame is protected from taint.
//!
//! The restricted environment is an allowlist, not a sandbox. Data-value taint, complete protected
//! dependency tracking and `IsWrapEligible` gating are absent; this is not a security boundary.

use mlua::{Function, Lua, MultiValue, ObjectLike, Table, Value};

use super::{Model, REG_FRAME_METHODS};
use crate::widget::FrameHandle;

/// The native secure-handler templates this host recognises and marks with `hasSecureHandler`.
const SECURE_TEMPLATES: &[&str] = &[
    "SecureHandlerBaseTemplate",
    "SecureHandlerClickTemplate",
    "SecureHandlerStateTemplate",
    "SecureHandlerAttributeTemplate",
    "SecureHandlerEnterLeaveTemplate",
    "SecureHandlerShowHideTemplate",
    "SecureHandlerMouseUpDownTemplate",
    "SecureHandlerDragTemplate",
    "SecureHandlerDoubleClickTemplate",
    "SecureHandlerMouseWheelTemplate",
    "SecureFrameTemplate",
];

/// Fallback button/header templates registered under a non-client context (`Some(...)`) so bare
/// VMs and unit tests resolve `CreateFrame(..., "SecureActionButtonTemplate")`, while loading
/// real `SecureTemplates.xml` / `SecureHandlerTemplates.xml` in client context (`None`) replaces
/// them cleanly (`Registration::Replaced`).
const FALLBACK_TEMPLATES: &[(&str, &str)] = &[
    ("SecureActionButtonTemplate", "CheckButton"),
    ("SecureUnitButtonTemplate", "Button"),
    ("ActionButtonTemplate", "CheckButton"),
    ("SecureAuraHeaderTemplate", "Frame"),
    ("SecureGroupHeaderTemplate", "Frame"),
    ("SecurePartyHeaderTemplate", "Frame"),
    ("SecureRaidGroupHeaderTemplate", "Frame"),
];

const FALLBACK_CONTEXT: Option<&str> = Some("__benilla_secure_fallback");

const REG_UNIT_WATCH_TICK: &str = "benilla.secure.unit_watch_tick";
const REG_AUTO_HIDE_TICK: &str = "benilla.secure.auto_hide_tick";

// Host fallback for SecureStateDriver.lua's unit-watch contract. Stock FrameXML can replace
// these globals. Keep the executable Lua shared with scripts/test-addon-host.py's lupa checks.
const UNIT_WATCH_LUA: &str = r##"
return function(check_raw_frame, can_change)
    local function check_frame(frame)
        -- Unwrap before the Rust callback: its Value adapter loses full-userdata identity.
        return check_raw_frame(GetFrameHandleFrame(frame) or frame)
    end
    local watches = setmetatable({}, {__mode = "k"})
    local manager
    local next_scan = 0
    local function update(frame, as_state, cache)
        local unit
        if SecureButton_GetUnit then
            unit = SecureButton_GetUnit(frame)
        else
            unit = frame:GetAttribute("unit")
        end
        local exists = false
        if unit then
            if cache[unit] == nil then cache[unit] = not not UnitExists(unit) end
            exists = cache[unit]
        end
        if as_state then
            if frame:GetAttribute("state-unitexists") ~= exists then
                frame:SetAttribute("state-unitexists", exists)
            end
        elseif exists then
            frame:Show()
        else
            frame:Hide()
        end
    end
    function RegisterUnitWatch(frame, as_state)
        frame = check_frame(frame)
        if not can_change(frame, "RegisterUnitWatch") then return end
        if not manager then
            manager = CreateFrame("Frame")
            manager:Hide()
            manager:SetScript("OnEvent", function() next_scan = 0 end)
            for _, event in ipairs({
                "MODIFIER_STATE_CHANGED", "ACTIONBAR_PAGE_CHANGED", "UPDATE_BONUS_ACTIONBAR",
                "PLAYER_ENTERING_WORLD", "UPDATE_SHAPESHIFT_FORM", "UPDATE_STEALTH",
                "PLAYER_TARGET_CHANGED", "PLAYER_FOCUS_CHANGED", "PLAYER_REGEN_DISABLED",
                "PLAYER_REGEN_ENABLED", "UNIT_PET", "RAID_ROSTER_UPDATE", "PARTY_MEMBERS_CHANGED"
            }) do manager:RegisterEvent(event) end
        end
        watches[frame] = not not as_state
        update(frame, watches[frame], {})
    end
    function UnregisterUnitWatch(frame)
        frame = check_frame(frame)
        if can_change(frame, "UnregisterUnitWatch") then watches[frame] = nil end
    end
    function UnitWatchRegistered(frame)
        -- Querying an unregistered value is false, including nil and non-frame tables.
        local valid, resolved = pcall(check_frame, frame)
        return valid and watches[resolved] ~= nil
    end
    return function()
        local now = GetTime()
        if now < next_scan then return end
        next_scan = now + 0.2
        local cache = {}
        for frame, as_state in pairs(watches) do update(frame, as_state, cache) end
    end
end
"##;

// Host fallback: track cursor entry/exit over a snapshot of screen-space rectangles.
// This implements the SecureHoverDriver contract without importing stock FrameXML.
const AUTO_HIDE_LUA: &str = r##"
return function(check_raw_frame, can_change)
    local active = setmetatable({}, {__mode = "k"})
    local function frame_of(frame)
        return check_raw_frame(GetFrameHandleFrame(frame) or frame)
    end
    local function rect(frame)
        local l, b, w, h = frame:GetRect()
        if not (l and b and w and h) then return {0, 0, 0, 0} end
        local scale = frame:GetEffectiveScale()
        return {l * scale, (l + w) * scale, b * scale, (b + h) * scale}
    end
    local function over(r, x, y)
        return x >= r[1] and x <= r[2] and y >= r[3] and y <= r[4]
    end
    function RegisterAutoHide(frame, duration)
        frame = frame_of(frame)
        if not can_change(frame, "RegisterAutoHide") then return end
        duration = tonumber(duration)
        if not duration then return end
        active[frame] = {state = "new", ttl = math.max(0, duration), rects = {rect(frame)}}
    end
    function AddToAutoHide(frame, child)
        frame, child = frame_of(frame), frame_of(child)
        if not can_change(frame, "AddToAutoHide") then return end
        local row = active[frame]
        if not row then error("Parent frame is not registered for auto-hide", 2) end
        if row.state ~= "new" then error("Parent frame is not freshly registered", 2) end
        row.rects[#row.rects + 1] = rect(child)
    end
    function UnregisterAutoHide(frame)
        frame = frame_of(frame)
        if can_change(frame, "UnregisterAutoHide") then active[frame] = nil end
    end
    return function()
        local x, y = GetCursorPosition()
        local now, pending = GetTime(), {}
        for frame, row in pairs(active) do
            if not frame:IsVisible() then
                active[frame] = nil
            else
                local inside = false
                for _, r in ipairs(row.rects) do if over(r, x, y) then inside = true; break end end
                if inside then
                    row.state = true
                elseif row.state == true then
                    local current, original = rect(frame), row.rects[1]
                    local same = true
                    for i = 1, 4 do if current[i] ~= original[i] then same = false end end
                    if same then row.state = now + row.ttl else active[frame] = nil end
                elseif row.state == "new" then
                    row.state = false
                end
                if active[frame] == row and type(row.state) == "number" and now >= row.state then
                    active[frame] = nil
                    pending[#pending + 1] = frame
                end
            end
        end
        for _, frame in ipairs(pending) do frame:Hide(); frame:SetAttribute("statehidden", true) end
    end
end
"##;

const MAX_STATE_LEN: usize = 64;
const MAX_CONDITION_LEN: usize = 1024;
const MAX_WRAP_LEN: usize = 4096;
const MAX_WRAPS_PER_OWNER: usize = 64;
const MAX_WRAPS: usize = 1024;

/// Whether a `CreateFrame` inherits string names a native secure-handler template. Wrath splits
/// `inherits` on commas, so any element counts.
pub(super) fn is_secure_template(template: &str) -> bool {
    template.split(',').map(str::trim).any(|name| {
        SECURE_TEMPLATES
            .iter()
            .any(|t| name.eq_ignore_ascii_case(t))
    })
}

/// Scripts 3.3.5 can wrap (`LOCAL_Wrap_Handlers`, `SecureHandlers.lua`). The reference's
/// `_wrap` handler raises for any other name, so registration does the same.
pub(super) fn is_wrappable_script(script: &str) -> bool {
    matches!(
        script,
        "OnClick"
            | "OnDoubleClick"
            | "PreClick"
            | "PostClick"
            | "OnEnter"
            | "OnLeave"
            | "OnShow"
            | "OnHide"
            | "OnDragStart"
            | "OnReceiveDrag"
            | "OnMouseWheel"
            | "OnAttributeChanged"
    )
}

/// One stored `WrapScript` row prepared for dispatch, in registration order.
#[derive(Clone, Debug)]
pub(super) struct DispatchWrap {
    pub(super) owner_id: u32,
    pub(super) before: String,
    pub(super) after: String,
}

/// All wraps on `target_id`'s `script`, in registration order. Owners are ordered by their
/// fingerprint so a chain is stable across map iteration; rows within one owner keep the order
/// they were stored. The newest wrapper is the outermost one, as `CreateWrapper` makes it.
pub(super) fn wraps_for_script(lua: &Lua, target_id: u32, script: &str) -> Vec<DispatchWrap> {
    let Some(model) = lua.app_data_ref::<Model>() else {
        return Vec::new();
    };
    if model.secure_wraps.is_empty() {
        return Vec::new();
    }
    let Some(&target) = model.id_to_frame.get(&target_id) else {
        return Vec::new();
    };
    let bits = target.fingerprint_bits();
    let mut owners: Vec<_> = model
        .secure_wraps
        .iter()
        .map(|(&owner_bits, rows)| (owner_bits, rows))
        .collect();
    owners.sort_by_key(|(owner_bits, _)| *owner_bits);
    let mut out = Vec::new();
    for (owner_bits, rows) in owners {
        let owner = FrameHandle::from_fingerprint_bits(owner_bits);
        let Some(&owner_id) = model.frame_to_id.get(&owner) else {
            continue;
        };
        for row in rows {
            if row.target == bits && row.script.eq_ignore_ascii_case(script) {
                out.push(DispatchWrap {
                    owner_id,
                    before: row.before.clone(),
                    after: row.after.clone(),
                });
            }
        }
    }
    out
}

/// Whether `target_id` has any stored wrap on `script`; the widget-presence walks use this so a
/// wrapped script with no original handler still fires.
pub(super) fn has_wrap_for_script(lua: &Lua, target_id: u32, script: &str) -> bool {
    !wraps_for_script(lua, target_id, script).is_empty()
}

fn key(h: FrameHandle) -> u64 {
    h.fingerprint_bits()
}

/// Resolve a frame wrapper table or a restricted frame-handle userdata into its underlying
/// FrameScript wrapper table.
fn resolve_frame_table(lua: &Lua, value: Value, usage: &'static str) -> mlua::Result<Table> {
    super::wrath_security::resolve_frame_wrapper(lua, &value)?
        .ok_or_else(|| mlua::Error::runtime(usage))
}

pub(super) fn install(lua: &Lua) -> mlua::Result<()> {
    {
        let model = lua.app_data_ref::<Model>().expect("model app_data");
        let mut templates = model.framexml_templates.borrow_mut();
        for name in SECURE_TEMPLATES {
            if !templates.contains(name) {
                let el = crate::framexml::Element::empty("Frame").with_attr("protected", "true");
                templates.register(name, el, FALLBACK_CONTEXT);
            }
        }
        for &(name, tag) in FALLBACK_TEMPLATES {
            if !templates.contains(name) {
                let el = crate::framexml::Element::empty(tag).with_attr("protected", "true");
                templates.register(name, el, FALLBACK_CONTEXT);
            }
        }
    }

    let methods: Table = lua.named_registry_value(REG_FRAME_METHODS)?;
    methods.set("WrapScript", lua.create_function(wrap_script)?)?;
    methods.set("UnwrapScript", lua.create_function(unwrap_script)?)?;
    methods.set("Execute", lua.create_function(execute_body)?)?;
    methods.set("SetFrameRef", lua.create_function(set_frame_ref)?)?;
    methods.set("GetFrameRef", lua.create_function(get_frame_ref)?)?;

    lua.globals().set(
        "SecureHandlerWrapScript",
        lua.create_function(
            |lua, (frame, script, header, pre, post): (Value, Value, Value, Value, Option<Value>)| {
                let header = resolve_frame_table(
                    lua,
                    header,
                    "Usage: SecureHandlerWrapScript(frame, script, header, preBody [, postBody])",
                )?;
                wrap_script(lua, (header, frame, script, pre, post))
            },
        )?,
    )?;
    lua.globals().set(
        "SecureHandlerUnwrapScript",
        lua.create_function(|lua, (frame, script): (Value, Value)| {
            let table = resolve_frame_table(
                lua,
                frame.clone(),
                "Usage: SecureHandlerUnwrapScript(frame, script)",
            )?;
            unwrap_script(lua, (table, frame, script))
        })?,
    )?;
    lua.globals().set(
        "SecureHandlerExecute",
        lua.create_function(|lua, (frame, body): (Value, Value)| {
            let table =
                resolve_frame_table(lua, frame, "Usage: SecureHandlerExecute(frame, body)")?;
            execute_body(lua, (table, body))
        })?,
    )?;
    lua.globals().set(
        "SecureHandlerSetFrameRef",
        lua.create_function(|lua, (frame, label, ref_frame): (Value, Value, Value)| {
            let table = resolve_frame_table(
                lua,
                frame,
                "Usage: SecureHandlerSetFrameRef(frame, label, refFrame)",
            )?;
            set_frame_ref(lua, (table, label, ref_frame))
        })?,
    )?;
    lua.globals().set(
        "SecureCmdOptionParse",
        lua.create_function(|lua, text: Value| {
            let Some(s) = lua.coerce_string(text)? else {
                return Ok((Value::Nil, Value::Nil));
            };
            let raw = s.to_string_lossy();
            let (result, target) = eval_secure_cmd_options(lua, &raw);
            let res_val = match result {
                Some(body) => Value::String(lua.create_string(&body)?),
                None => Value::Nil,
            };
            let tgt_val = match target {
                Some(t) => Value::String(lua.create_string(&t)?),
                None => Value::Nil,
            };
            Ok((res_val, tgt_val))
        })?,
    )?;

    lua.globals().set(
        "RegisterStateDriver",
        lua.create_function(|lua, (frame, state, condition): (Value, Value, Value)| {
            let frame = resolve_frame_table(
                lua,
                frame,
                "Usage: RegisterStateDriver(frame, state, values)",
            )?;
            let owner = super::object::frame_handle_of(lua, &frame)?;
            if !super::object::can_change_protected(lua, owner, "RegisterStateDriver") {
                return Ok(());
            }
            // 12340's SecureStateDriver.lua silently ignores a nil/empty state or condition;
            // raising here would abort the secure-header setup an addon expects to tolerate.
            let Some(state) = lua.coerce_string(state)? else {
                return Ok(());
            };
            let state = state.to_string_lossy();
            if state.is_empty() {
                return Ok(());
            }
            validate_state(&state).map_err(mlua::Error::runtime)?;
            let Some(condition) = lua.coerce_string(condition)? else {
                return Ok(());
            };
            let condition = condition.to_string_lossy();
            if condition.is_empty() {
                return Ok(());
            }
            validate_condition(&condition).map_err(mlua::Error::runtime)?;
            {
                let mut model = lua.app_data_mut::<Model>().expect("model app_data");
                let rows = model.secure_drivers.entry(key(owner)).or_default();
                if rows.len() >= 16 && !rows.contains_key(&state) {
                    return Err(mlua::Error::runtime(
                        "RegisterStateDriver: too many states on one frame",
                    ));
                }
                rows.insert(state.clone(), condition.clone());
            }
            apply_state_driver_value(lua, &frame, &state, &condition)?;
            Ok(())
        })?,
    )?;
    lua.globals().set(
        "UnregisterStateDriver",
        lua.create_function(|lua, (frame, state): (Value, Value)| {
            let frame =
                resolve_frame_table(lua, frame, "Usage: UnregisterStateDriver(frame, state)")?;
            let owner = super::object::frame_handle_of(lua, &frame)?;
            if !super::object::can_change_protected(lua, owner, "UnregisterStateDriver") {
                return Ok(());
            }
            let Some(state) = lua.coerce_string(state)? else {
                return Ok(());
            };
            let state = state.to_string_lossy();
            if state.is_empty() {
                return Ok(());
            }
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if let Some(rows) = model.secure_drivers.get_mut(&key(owner)) {
                rows.remove(&state);
                if rows.is_empty() {
                    model.secure_drivers.remove(&key(owner));
                }
            }
            Ok(())
        })?,
    )?;
    // Cataclysm's attribute-driver names are aliases of the state-driver store; a 4.x-style
    // addon that calls them gets the same bounded behaviour instead of a nil global.
    if let Ok(register) = lua.globals().get::<Function>("RegisterStateDriver") {
        lua.globals().set("RegisterAttributeDriver", register)?;
    }
    if let Ok(unregister) = lua.globals().get::<Function>("UnregisterStateDriver") {
        lua.globals().set("UnregisterAttributeDriver", unregister)?;
    }
    let check_frame = lua.create_function(|lua, frame: Value| {
        let frame = resolve_frame_table(lua, frame, "Usage: unit watch requires a frame")?;
        super::object::frame_handle_of(lua, &frame)?;
        Ok(frame)
    })?;
    let can_change = lua.create_function(|lua, (frame, method): (Table, String)| {
        let h = super::object::frame_handle_of(lua, &frame)?;
        Ok(super::object::can_change_protected(lua, h, &method))
    })?;
    let init: Function = lua.load(UNIT_WATCH_LUA).eval()?;
    let tick: Function = init.call((check_frame.clone(), can_change.clone()))?;
    lua.set_named_registry_value(REG_UNIT_WATCH_TICK, tick)?;
    let init: Function = lua.load(AUTO_HIDE_LUA).eval()?;
    let tick: Function = init.call((check_frame, can_change))?;
    lua.set_named_registry_value(REG_AUTO_HIDE_TICK, tick)?;
    Ok(())
}

/// Re-evaluates all registered state drivers (`RegisterStateDriver`) against the current UI and
/// gameplay state, updating `state-<name>` attributes and `visibility` (`Show`/`Hide`) whenever a
/// condition's resolved value changes. A non-visibility change also runs the frame's
/// `_onstate-<name>` body, as `SecureHandler_StateOnAttributeChanged` does.
pub(super) fn tick_state_drivers(lua: &Lua) {
    // Run before the empty state-driver fast path: unit watches have their own registrations.
    for registry in [REG_UNIT_WATCH_TICK, REG_AUTO_HIDE_TICK] {
        if let Ok(tick) = lua.named_registry_value::<Function>(registry) {
            if let Err(error) = tick.call::<()>(()) {
                if let Some(mut model) = lua.app_data_mut::<Model>() {
                    model.record_lua_error(&error);
                }
            }
        }
    }
    let entries: Vec<(u32, Vec<(String, String)>)> = {
        let Some(model) = lua.app_data_ref::<Model>() else {
            return;
        };
        if model.secure_drivers.is_empty() {
            return;
        }
        model
            .secure_drivers
            .iter()
            .filter_map(|(&bits, rows)| {
                let handle = FrameHandle::from_fingerprint_bits(bits);
                let id = model.frame_to_id.get(&handle).copied()?;
                let pairs = rows
                    .iter()
                    .map(|(s, c)| (s.clone(), c.clone()))
                    .collect::<Vec<_>>();
                Some((id, pairs))
            })
            .collect()
    };
    for (id, pairs) in entries {
        let Ok(frame) = super::object::frame_wrapper(lua, id) else {
            continue;
        };
        for (state, condition) in pairs {
            let _ = apply_state_driver_value(lua, &frame, &state, &condition);
        }
    }
}

fn apply_state_driver_value(
    lua: &Lua,
    frame: &Table,
    state: &str,
    condition: &str,
) -> mlua::Result<()> {
    let (resolved, _) = eval_secure_cmd_options(lua, condition);
    let value = match resolved.as_deref() {
        None | Some("nil") => None,
        Some(val) => Some(val),
    };
    // 3.3.5's `SecureStateDriverManager` treats `state-visibility` as a Show/Hide command and
    // never writes the attribute (it would otherwise run `_onstate-visibility`).
    if state.eq_ignore_ascii_case("visibility") {
        match value {
            Some(val) if val.eq_ignore_ascii_case("show") => {
                frame.call_method::<()>("Show", ())?;
            }
            Some(val) if val.eq_ignore_ascii_case("hide") => {
                frame.call_method::<()>("Hide", ())?;
            }
            _ => {}
        }
        return Ok(());
    }
    let Some(val) = value else {
        // `if (newValue and newValue ~= oldValue) then SetAttribute(...)`: a nil resolution
        // leaves the last non-nil state in place.
        return Ok(());
    };
    let attr_name = format!("state-{state}");
    let current = frame
        .call_method::<Value>("GetAttribute", attr_name.as_str())
        .ok()
        .and_then(|v| match v {
            Value::String(s) => s.to_str().ok().map(|s| s.to_owned()),
            _ => None,
        });
    if current.as_deref() == Some(val) {
        return Ok(());
    }
    frame.call_method::<()>("SetAttribute", (attr_name, val))?;
    run_onstate_handler(lua, frame, state, val)
}

/// Run `_onstate-<state>` the way `SecureHandler_StateOnAttributeChanged` does:
/// `self, stateid, newstate` in the frame's own restricted environment.
fn run_onstate_handler(lua: &Lua, frame: &Table, state: &str, value: &str) -> mlua::Result<()> {
    let attr_name = format!("_onstate-{state}");
    let body = match frame.call_method::<Value>("GetAttribute", attr_name.as_str()) {
        Ok(Value::String(body)) => body.to_str()?.to_owned(),
        _ => return Ok(()),
    };
    let args = MultiValue::from_vec(vec![
        Value::String(lua.create_string(state)?),
        Value::String(lua.create_string(value)?),
    ]);
    super::wrath_security::run_restricted_args(
        lua,
        frame,
        frame,
        "self,stateid,newstate",
        &body,
        args,
    )
    .map(|_| ())
}

fn eval_secure_cmd_options(lua: &Lua, raw: &str) -> (Option<String>, Option<String>) {
    for clause in raw.split(';') {
        let trimmed = clause.trim();
        if !trimmed.starts_with('[') {
            return (Some(trimmed.to_string()), None);
        }
        let mut rest = trimmed;
        let mut groups = Vec::new();
        while let Some(after_open) = rest.strip_prefix('[') {
            let Some(close_idx) = after_open.find(']') else {
                break;
            };
            groups.push(&after_open[..close_idx]);
            rest = after_open[close_idx + 1..].trim_start();
        }
        let action = rest.trim();
        for group in groups {
            if let (true, target) = eval_condition_group(lua, group) {
                return (Some(action.to_string()), target);
            }
        }
    }
    (None, None)
}

fn eval_condition_group(lua: &Lua, group: &str) -> (bool, Option<String>) {
    let mut target: Option<String> = None;
    for raw_term in group.split(',') {
        let term = raw_term.trim();
        if term.is_empty() {
            continue;
        }
        if let Some(unit) = term.strip_prefix('@') {
            let unit = unit.trim();
            if !unit.is_empty() {
                target = Some(unit.to_string());
            }
            continue;
        }
        if let Some((k, v)) = term.split_once('=') {
            if k.trim().eq_ignore_ascii_case("target") {
                let unit = v.trim();
                if !unit.is_empty() {
                    target = Some(unit.to_string());
                }
                continue;
            }
        }
        let unit = target.as_deref().unwrap_or("target");
        if !eval_single_condition(lua, term, unit) {
            return (false, target);
        }
    }
    (true, target)
}

fn lua_bool_call<A: mlua::IntoLuaMulti>(lua: &Lua, func: &str, args: A) -> bool {
    let Ok(Value::Function(f)) = lua.globals().get::<Value>(func) else {
        return false;
    };
    match f.call::<Value>(args) {
        Ok(Value::Nil) | Ok(Value::Boolean(false)) => false,
        Ok(Value::Integer(0)) => false,
        Ok(Value::Number(n)) => n != 0.0,
        Ok(_) => true,
        Err(_) => false,
    }
}

fn lua_i64_call<A: mlua::IntoLuaMulti>(lua: &Lua, func: &str, args: A) -> i64 {
    let Ok(Value::Function(f)) = lua.globals().get::<Value>(func) else {
        return 0;
    };
    f.call::<i64>(args).unwrap_or(0)
}

fn matches_int_arg(arg: Option<&str>, current: i64) -> bool {
    match arg {
        None | Some("") => current > 0,
        Some(list) => list
            .split('/')
            .map(str::trim)
            .filter_map(|s| s.parse::<i64>().ok())
            .any(|n| n == current),
    }
}

fn eval_single_condition(lua: &Lua, raw: &str, unit: &str) -> bool {
    let (name_part, arg_part) = match raw.split_once(':') {
        Some((k, v)) => (k.trim(), Some(v.trim())),
        None => (raw.trim(), None),
    };
    let lower = name_part.to_ascii_lowercase();
    let (negated, key) = match lower.strip_prefix("no") {
        Some(rest) if !rest.is_empty() => (true, rest),
        _ => (false, lower.as_str()),
    };
    let matched = match key {
        "bonusbar" => matches_int_arg(arg_part, lua_i64_call(lua, "GetBonusBarOffset", ())),
        "bar" | "actionbar" => matches_int_arg(arg_part, lua_i64_call(lua, "GetActionBarPage", ())),
        "form" | "stance" => matches_int_arg(arg_part, lua_i64_call(lua, "GetShapeshiftForm", ())),
        "spec" => matches_int_arg(arg_part, lua_i64_call(lua, "GetActiveTalentGroup", ())),
        "stealth" => lua_bool_call(lua, "IsStealthed", ()),
        "combat" => lua_bool_call(lua, "UnitAffectingCombat", "player"),
        "mounted" => lua_bool_call(lua, "IsMounted", ()),
        "swimming" => lua_bool_call(lua, "IsSwimming", ()),
        "flying" => lua_bool_call(lua, "IsFlying", ()),
        "flyable" => lua_bool_call(lua, "IsFlyableArea", ()),
        "indoors" => lua_bool_call(lua, "IsIndoors", ()),
        "outdoors" => lua_bool_call(lua, "IsOutdoors", ()),
        // 3.3.5 spells this condition through `UnitHasVehicleUI("player")`; there is no
        // `HasVehicleActionBar` global in 12340 (the stock UI never calls one).
        "vehicleui" => lua_bool_call(lua, "UnitHasVehicleUI", "player"),
        "possessbar" => lua_bool_call(lua, "IsPossessBarVisible", ()),
        "channeling" => lua_bool_call(lua, "UnitChannelInfo", "player"),
        "pet" => lua_bool_call(lua, "UnitExists", "pet"),
        "exists" => lua_bool_call(lua, "UnitExists", unit),
        "help" => lua_bool_call(lua, "UnitCanAssist", ("player", unit)),
        "harm" => lua_bool_call(lua, "UnitCanAttack", ("player", unit)),
        "dead" => lua_bool_call(lua, "UnitIsDeadOrGhost", unit),
        "group" => match arg_part.map(|s| s.to_ascii_lowercase()).as_deref() {
            Some("raid") => lua_i64_call(lua, "GetNumRaidMembers", ()) > 0,
            Some("party") => lua_i64_call(lua, "GetNumPartyMembers", ()) > 0,
            _ => {
                lua_i64_call(lua, "GetNumPartyMembers", ()) > 0
                    || lua_i64_call(lua, "GetNumRaidMembers", ()) > 0
            }
        },
        "mod" | "modifier" => match arg_part.map(|s| s.to_ascii_lowercase()).as_deref() {
            Some("shift") => lua_bool_call(lua, "IsShiftKeyDown", ()),
            Some("ctrl") | Some("control") => lua_bool_call(lua, "IsControlKeyDown", ()),
            Some("alt") => lua_bool_call(lua, "IsAltKeyDown", ()),
            _ => lua_bool_call(lua, "IsModifierKeyDown", ()),
        },
        _ => false,
    };
    if negated {
        !matched
    } else {
        matched
    }
}

/// The client stores secure handlers on a frame created with a secure template; here it is the
/// same marker plus the owner set `WrapScript` checks.
pub(super) fn mark_frame(model: &mut Model, h: FrameHandle) {
    model.secure_frames.insert(key(h));
}

fn unwrap_script(lua: &Lua, (this, target, script): (Table, Value, Value)) -> mlua::Result<()> {
    let owner = super::object::frame_handle_of(lua, &this)?;
    if !super::object::can_change_protected(lua, owner, "UnwrapScript") {
        return Ok(());
    }
    let target_table = resolve_frame_table(
        lua,
        target,
        "Usage: SecureHandler:UnwrapScript(frame, scriptName)",
    )?;
    let target = super::object::frame_handle_of(lua, &target_table)?;
    let script = text_arg(
        lua,
        &script,
        "Usage: SecureHandler:UnwrapScript(frame, scriptName)",
    )?;
    let mut model = lua.app_data_mut::<Model>().expect("model app_data");
    if let Some(rows) = model.secure_wraps.get_mut(&key(owner)) {
        if let Some(pos) = rows
            .iter()
            .rposition(|w| w.target == key(target) && w.script.eq_ignore_ascii_case(&script))
        {
            rows.remove(pos);
        }
        if rows.is_empty() {
            model.secure_wraps.remove(&key(owner));
        }
    }
    Ok(())
}

fn execute_body(lua: &Lua, (this, body): (Table, Value)) -> mlua::Result<()> {
    let owner = super::object::frame_handle_of(lua, &this)?;
    if !super::object::can_change_protected(lua, owner, "Execute") {
        return Ok(());
    }
    let body = text_arg(lua, &body, "Usage: SecureHandler:Execute(body)")?;
    if body.len() > MAX_WRAP_LEN {
        return Err(mlua::Error::runtime(
            "Execute: body exceeds the 4096-byte limit",
        ));
    }
    if body.contains('\0') {
        return Err(mlua::Error::runtime("Execute: body contains a NUL"));
    }
    {
        let model = lua.app_data_ref::<Model>().expect("model app_data");
        if !model.secure_frames.contains(&key(owner)) {
            return Err(mlua::Error::runtime(
                "Execute: frame is not a secure handler in this host",
            ));
        }
    }
    super::wrath_security::run_restricted_body(lua, &this, &body)
}

fn set_frame_ref(lua: &Lua, (this, label, ref_frame): (Table, Value, Value)) -> mlua::Result<()> {
    let owner = super::object::frame_handle_of(lua, &this)?;
    if !super::object::can_change_protected(lua, owner, "SetFrameRef") {
        return Ok(());
    }
    let label = text_arg(
        lua,
        &label,
        "Usage: SecureHandler:SetFrameRef(label, frame)",
    )?;
    validate_state(&label).map_err(mlua::Error::runtime)?;
    let attr_key = format!("_frameref-{}", label.to_ascii_lowercase());
    if matches!(ref_frame, Value::Nil) {
        return this.call_method::<()>("SetAttribute", (attr_key, Value::Nil));
    }
    let ref_table = resolve_frame_table(
        lua,
        ref_frame,
        "Usage: SecureHandler:SetFrameRef(label, frame)",
    )?;
    let _ref_h = super::object::frame_handle_of(lua, &ref_table)?;
    this.call_method::<()>("SetAttribute", (attr_key, ref_table))
}

fn get_frame_ref(lua: &Lua, (this, label): (Table, Value)) -> mlua::Result<Value> {
    let _owner = super::object::frame_handle_of(lua, &this)?;
    let label = text_arg(lua, &label, "Usage: SecureHandler:GetFrameRef(label)")?;
    let attr_key = format!("_frameref-{}", label.to_ascii_lowercase());
    this.call_method::<Value>("GetAttribute", attr_key)
}

/// `SecureHandler:WrapScript(frame, script, preBody [, postBody])`. The reference runs `preBody`
/// before and `postBody` after the wrapped script inside its secure context. Registration only
/// validates and records the bounded bodies; `event::fire` runs them when the script fires.
fn wrap_script(
    lua: &Lua,
    (this, target, script, before, after): (Table, Value, Value, Value, Option<Value>),
) -> mlua::Result<()> {
    const USAGE: &str = "Usage: SecureHandler:WrapScript(frame, scriptName, preBody [, postBody])";
    let owner = super::object::frame_handle_of(lua, &this)?;
    if !super::object::can_change_protected(lua, owner, "WrapScript") {
        return Ok(());
    }
    let target_table = resolve_frame_table(lua, target, USAGE)?;
    let target = super::object::frame_handle_of(lua, &target_table)?;
    let script = text_arg(lua, &script, USAGE)?;
    validate_script_name(&script).map_err(mlua::Error::runtime)?;
    if !is_wrappable_script(&script) {
        return Err(mlua::Error::runtime(format!(
            "WrapScript: unsupported script type '{script}'"
        )));
    }
    let before = text_arg(lua, &before, USAGE)?;
    let after = match after {
        Some(value) => text_arg(lua, &value, USAGE)?,
        None => String::new(),
    };
    if before.len() > MAX_WRAP_LEN || after.len() > MAX_WRAP_LEN {
        return Err(mlua::Error::runtime(
            "WrapScript: a before/after body exceeds the 4096-byte limit",
        ));
    }
    if before.contains('\0') || after.contains('\0') {
        return Err(mlua::Error::runtime("WrapScript: body contains a NUL"));
    }
    let mut model = lua.app_data_mut::<Model>().expect("model app_data");
    if !model.secure_frames.contains(&key(owner)) {
        // Do not pretend a plain frame protects the wrapped handler.
        return Err(mlua::Error::runtime(
            "WrapScript: frame is not a secure handler in this host",
        ));
    }
    let total: usize = model.secure_wraps.values().map(Vec::len).sum();
    if total >= MAX_WRAPS {
        return Err(mlua::Error::runtime(
            "WrapScript: the stored wrapped-script budget is exhausted",
        ));
    }
    let rows = model.secure_wraps.entry(key(owner)).or_default();
    if rows.len() >= MAX_WRAPS_PER_OWNER {
        return Err(mlua::Error::runtime(
            "WrapScript: too many wrapped scripts on one frame",
        ));
    }
    rows.push(super::model::SecureWrap {
        target: key(target),
        script,
        before,
        after,
    });
    Ok(())
}

fn text_arg(lua: &Lua, value: &Value, usage: &'static str) -> mlua::Result<String> {
    let Some(text) = lua.coerce_string(value.clone())? else {
        return Err(mlua::Error::runtime(usage));
    };
    Ok(text.to_string_lossy())
}

fn validate_script_name(script: &str) -> Result<(), String> {
    if script.is_empty() || script.len() > MAX_STATE_LEN {
        return Err("WrapScript: script name is empty or too long".to_owned());
    }
    if script.contains(['\0', '\n', '\r']) {
        return Err("WrapScript: script name contains a control character".to_owned());
    }
    Ok(())
}

fn validate_state(state: &str) -> Result<(), String> {
    if state.is_empty() || state.len() > MAX_STATE_LEN {
        return Err("RegisterStateDriver: state is empty or too long".to_owned());
    }
    if !state
        .chars()
        .all(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '-'))
    {
        return Err("RegisterStateDriver: state must be [A-Za-z0-9_-]".to_owned());
    }
    Ok(())
}

/// A bounded syntax check, not a macro evaluator: brackets/braces balance, quotes close and no
/// control characters cross. A valid condition is stored for a future controller tick; it is
/// never evaluated here.
fn validate_condition(condition: &str) -> Result<(), String> {
    if condition.is_empty() || condition.len() > MAX_CONDITION_LEN {
        return Err("RegisterStateDriver: condition is empty or too long".to_owned());
    }
    let mut depth = 0i32;
    let mut quote = None;
    let mut escaped = false;
    for c in condition.chars() {
        if matches!(c, '\0' | '\n' | '\r') {
            return Err("RegisterStateDriver: condition contains a control character".to_owned());
        }
        if let Some(q) = quote {
            if escaped {
                escaped = false;
            } else if c == '\\' {
                escaped = true;
            } else if c == q {
                quote = None;
            }
            continue;
        }
        match c {
            '\'' | '"' => quote = Some(c),
            '[' | '{' => depth += 1,
            ']' | '}' => {
                depth -= 1;
                if depth < 0 {
                    return Err("RegisterStateDriver: unbalanced condition bracket".to_owned());
                }
            }
            _ => {}
        }
    }
    if quote.is_some() || depth != 0 {
        return Err("RegisterStateDriver: unbalanced condition".to_owned());
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::script::{UiScript, UiTarget};

    fn script() -> UiScript {
        let mut script = UiScript::with_target(UiTarget::Wrath335).unwrap();
        script
            .run(r#"
                Bar = CreateFrame("Frame", "SecureHandlerTestBar", nil, "SecureHandlerStateTemplate")
                Plain = CreateFrame("Frame", "SecureHandlerTestPlain")
            "#)
            .unwrap();
        script
    }

    #[test]
    fn unit_watches_update_without_state_drivers_and_accept_restricted_handles() {
        let mut script = script();
        script
            .run(
                r#"
                Present = false
                UnitExists = function(unit) return unit == "target" and Present end
                Bar:SetAttribute("unit", "target")
                RegisterUnitWatch(GetFrameHandle(Bar))
                assert(UnitWatchRegistered(Bar) and not Bar:IsShown())
                assert(UnitWatchRegistered(GetFrameHandle(Bar)))
                Plain:SetAttribute("unit", "target")
                RegisterUnitWatch(Plain, true)
                assert(Plain:GetAttribute("state-unitexists") == false and Plain:IsShown())
                assert(UnitWatchRegistered(GetFrameHandle(Plain)))
                assert(not pcall(RegisterUnitWatch, {}))
                assert(not pcall(RegisterUnitWatch, nil))
                assert(not pcall(UnregisterUnitWatch, {}))
                assert(not pcall(UnregisterUnitWatch, nil))
                assert(not UnitWatchRegistered(nil) and not UnitWatchRegistered({}))
                Present = true
            "#,
            )
            .unwrap();
        script.tick(0.25);
        script
            .run(
                r#"
                assert(Bar:IsShown() and Plain:GetAttribute("state-unitexists") == true)
                Present = false
            "#,
            )
            .unwrap();
        // A stock refresh event invalidates the 0.2-second timer before the next host tick.
        script.fire_event("PLAYER_TARGET_CHANGED", vec![]);
        script.tick(0.01);
        script
            .run(
                r#"
                assert(not Bar:IsShown() and Plain:GetAttribute("state-unitexists") == false)
                UnregisterUnitWatch(GetFrameHandle(Bar))
                assert(not UnitWatchRegistered(Bar) and not Bar:IsShown())
                assert(not UnitWatchRegistered(GetFrameHandle(Bar)))
                UnregisterUnitWatch(Plain)
                assert(not UnitWatchRegistered(GetFrameHandle(Plain)))
            "#,
            )
            .unwrap();
    }

    #[test]
    fn secure_templates_resolve_and_mark_the_frame() {
        let script = script();
        assert!(script
            .eval::<bool>("return Bar.hasSecureHandler == true")
            .unwrap());
        assert!(script
            .eval::<bool>("return Plain.hasSecureHandler == nil")
            .unwrap());
        // ClickTemplate is native too, even though this installed addon does not use it.
        script
            .run(r#"local b = CreateFrame("Button", "SecureHandlerTestButton", nil, "SecureHandlerClickTemplate"); assert(b.hasSecureHandler)"#)
            .unwrap();
    }

    #[test]
    fn combat_blocks_insecure_frame_changes_and_delayed_driver_registration() {
        let mut s = script();
        s.run(
            r#"
            Bar:SetAttribute('unit', 'target')
            Bar:SetAttribute('probe', 'original')
            Child = CreateFrame('Frame', nil, Bar)
            Blocked = 0
            local listener = CreateFrame('Frame')
            listener:RegisterEvent('MACRO_ACTION_BLOCKED')
            listener:SetScript('OnEvent', function() Blocked = Blocked + 1 end)
        "#,
        )
        .unwrap();
        let mut player = crate::script::UnitState::default();
        player.exists = true;
        player.in_combat = true;
        s.set_unit("player", Some(player.clone()));
        s.run(
            r#"
            RunScript([[
                Bar:Hide(); Child:Hide(); Bar:SetAttribute('probe', 'changed')
                Bar:SetWidth(123); Bar:ClearAllPoints(); Bar:SetParent(nil)
                RegisterStateDriver(Bar, 'visibility', 'hide')
                RegisterUnitWatch(Bar)
                RegisterAutoHide(Bar, 0)
                securecallfunction(Bar.Hide, Bar)
                Plain:Hide()
            ]])
            assert(Bar:IsShown() and Child:IsShown() and not Plain:IsShown())
            assert(Bar:GetAttribute('probe') == 'original')
            assert(not UnitWatchRegistered(Bar))
            assert(Blocked == 10)
        "#,
        )
        .unwrap();
        assert!(s.model_ref().secure_drivers.is_empty());
        player.in_combat = false;
        s.set_unit("player", Some(player));
        s.run("RunScript([[Bar:Hide(); Bar:SetAttribute('probe', 'out of combat')]]); assert(not Bar:IsShown()); assert(Bar:GetAttribute('probe') == 'out of combat')").unwrap();
    }

    #[test]
    fn auto_hide_fallback_runs_from_the_host_tick_without_state_drivers() {
        let mut s = script();
        s.run(
            r#"
            -- Geometry/cursor fixtures; the clock, wrapper validation and mutations are native.
            Bar.GetRect = function() return 10, 10, 20, 20 end
            Bar.GetEffectiveScale = function() return 1 end
            Bar.IsVisible = function(self) return self:IsShown() end
            CursorX = 20
            GetCursorPosition = function() return CursorX, 20 end
            GetFrameHandle(Bar):RegisterAutoHide(0)
        "#,
        )
        .unwrap();
        s.tick(0.01);
        assert!(s.eval::<bool>("return Bar:IsShown()").unwrap());
        s.run("CursorX = 100").unwrap();
        s.tick(0.01);
        assert!(s
            .eval::<bool>("return not Bar:IsShown() and Bar:GetAttribute('statehidden') == true")
            .unwrap());
    }

    #[test]
    fn state_drivers_are_validated_stored_and_removed_without_running() {
        let mut script = script();
        script
            .run(r#"
                Exploded = nil
                RegisterStateDriver(Bar, "page", "[bonusbar:1]1;0")
                RegisterStateDriver(Bar, "assist-help", "[help]nil; [target=targettarget, help]targettarget; nil")
            "#)
            .unwrap();
        {
            let model = script.model_ref();
            let rows = model
                .secure_drivers
                .values()
                .next()
                .expect("one frame's rows");
            assert_eq!(
                rows.get("page").map(String::as_str),
                Some("[bonusbar:1]1;0")
            );
            assert_eq!(
                rows.get("assist-help").map(String::as_str),
                Some("[help]nil; [target=targettarget, help]targettarget; nil")
            );
            assert!(model.secure_wraps.is_empty());
        }
        assert!(script.eval::<bool>("return Exploded == nil").unwrap());
        script.run(r#"UnregisterStateDriver(Bar, "page")"#).unwrap();
        {
            let model = script.model_ref();
            let rows = model
                .secure_drivers
                .values()
                .next()
                .expect("the other row remains");
            assert!(!rows.contains_key("page"));
            assert!(rows.contains_key("assist-help"));
        }
        // Bad states and unbalanced conditions are refused before anything is stored.
        assert!(script
            .run(r#"RegisterStateDriver(Bar, "bad state", "0")"#)
            .is_err());
        assert!(script
            .run(r#"RegisterStateDriver(Bar, "page", "[bonusbar:1")"#)
            .is_err());
    }

    #[test]
    fn wrap_script_stores_bounded_bodies_and_never_executes_them() {
        let mut script = script();
        script
            .run(
                r#"
                Executed = nil
                Bar:WrapScript(Bar, "OnShow", [[Executed = "before"]], [[Executed = "after"]])
            "#,
            )
            .unwrap();
        {
            let model = script.model_ref();
            let wraps: Vec<_> = model.secure_wraps.values().flatten().collect();
            assert_eq!(wraps.len(), 1);
            assert_eq!(wraps[0].script, "OnShow");
            assert_eq!(wraps[0].before, r#"Executed = "before""#);
            assert_eq!(wraps[0].after, r#"Executed = "after""#);
        }
        assert!(
            script.eval::<bool>("return Executed == nil").unwrap(),
            "storing a body must never run it"
        );
        // A plain frame is refused: no fake secure owner, no stored body.
        assert!(script
            .run(r#"Plain:WrapScript(Plain, "OnShow", "Executed = true")"#)
            .is_err());
        assert!(script.eval::<bool>("return Executed == nil").unwrap());
        // The reference's `LOCAL_Wrap_Handlers` table has no `OnEvent` entry.
        assert!(script
            .run(r#"Bar:WrapScript(Bar, "OnEvent", "Executed = true")"#)
            .is_err());
        // Oversized bodies are refused at admission.
        let oversized = "x".repeat(MAX_WRAP_LEN + 1);
        let chunk = format!(r#"Bar:WrapScript(Bar, "OnShow", [=[{oversized}]=])"#);
        assert!(script.run(&chunk).is_err());
    }

    #[test]
    fn bartender4_secure_state_driver_surface() {
        let mut script = script();
        script
            .run(
                r#"
                local btn = CreateFrame("CheckButton", "BT4Button1", Bar, "SecureActionButtonTemplate")
                Bar:WrapScript(btn, "OnClick", [[return "wrapped"]])
                Bar:SetFrameRef("action1", btn)
                assert(Bar:GetFrameRef("action1") == btn)
                Bar:UnwrapScript(btn, "OnClick")
                local cmd, unit = SecureCmdOptionParse("[nocombat, target=player] heal; harm")
                assert(cmd == "heal" and unit == "player")
                RegisterStateDriver(Bar, "page", "[bonusbar:1] 7; 1")
                assert(Bar:GetAttribute("state-page") == "1")
                Bar:Hide()
                RegisterStateDriver(Bar, "visibility", "[petbattle]hide;show")
                assert(Bar:IsShown() == 1)
                UnregisterStateDriver(Bar, "visibility")
                "#,
            )
            .unwrap();
        // The Wrath verb exists and answers nothing for an empty action slot (the reference's
        // `GetActionInfo` miss); the secure surface's own checks are above.
        assert_eq!(script.arity("GetActionInfo(1)").unwrap(), 0);
    }

    /// `Wrapped_Click` (`SecureHandlers.lua`): a `false` first return halts the original and the
    /// post body; a non-nil message lets the original run and then passes the message to the post
    /// body with the 3.3.5 `self,message,button,down` signature.
    #[test]
    fn wrapped_script_pre_can_veto_and_post_runs_on_a_message() {
        let mut script = script();
        script
            .run(
                r#"
                WrappedRuns = 0
                WrappedButton = CreateFrame("Button", "SecureHandlerWrappedButton", Bar, "SecureActionButtonTemplate")
                WrappedButton:SetScript("OnClick", function() WrappedRuns = WrappedRuns + 1 end)
                Bar:WrapScript(WrappedButton, "OnClick", [[
                    assert(type(IsModifiedClick) == "function")
                    if self:GetAttribute("veto") then return false end
                    return nil, "after"
                ]], [[
                    self:SetAttribute("post-message", message)
                ]])
                "#,
            )
            .unwrap();
        script.run("WrappedButton:Click()").unwrap();
        assert_eq!(script.eval::<i64>("return WrappedRuns").unwrap(), 1);
        assert_eq!(
            script
                .eval::<String>("return WrappedButton:GetAttribute('post-message')")
                .unwrap(),
            "after"
        );

        script
            .run("WrappedButton:SetAttribute('veto', true) WrappedButton:Click()")
            .unwrap();
        assert_eq!(script.eval::<i64>("return WrappedRuns").unwrap(), 1);
        assert_eq!(
            script
                .eval::<String>("return WrappedButton:GetAttribute('post-message')")
                .unwrap(),
            "after"
        );
    }

    /// `SecureHandler_StateOnAttributeChanged` runs `_onstate-<state>` with
    /// `self,stateid,newstate`. The state driver only reaches it when the evaluated value changes,
    /// so an unchanged tick must not run the body again.
    #[test]
    fn state_driver_runs_onstate_when_the_value_changes() {
        let mut script = script();
        let mut player = crate::script::UnitState::default();
        player.exists = true;
        player.has_object = true;
        script.set_unit("player", Some(player.clone()));
        script
            .run(
                r#"
                Bar:SetAttribute("_onstate-vis", [[
                    assert(type(GetBindingKey) == "function")
                    self:SetAttribute("seen-state", newstate)
                    self:SetAttribute("seen-id", stateid)
                ]])
                RegisterStateDriver(Bar, "vis", "[combat]hide;show")
                "#,
            )
            .unwrap();
        assert_eq!(
            script
                .eval::<String>("return Bar:GetAttribute('seen-state')")
                .unwrap(),
            "show"
        );
        assert_eq!(
            script
                .eval::<String>("return Bar:GetAttribute('seen-id')")
                .unwrap(),
            "vis"
        );

        player.in_combat = true;
        script.set_unit("player", Some(player));
        script.tick(0.0);
        assert_eq!(
            script
                .eval::<String>("return Bar:GetAttribute('seen-state')")
                .unwrap(),
            "hide"
        );

        script
            .run("Bar:SetAttribute('seen-state', 'unchanged')")
            .unwrap();
        script.tick(0.0);
        assert_eq!(
            script
                .eval::<String>("return Bar:GetAttribute('seen-state')")
                .unwrap(),
            "unchanged"
        );
    }

    #[test]
    fn real_framexml_replaces_fallback_secure_templates_cleanly() {
        let script = script();
        let model = script.model_ref();
        let mut templates = model.framexml_templates.borrow_mut();
        assert_eq!(
            templates.register(
                "SecureActionButtonTemplate",
                crate::framexml::Element::empty("CheckButton"),
                None,
            ),
            crate::framexml::Registration::Replaced
        );
        assert_eq!(
            templates.register(
                "SecureHandlerStateTemplate",
                crate::framexml::Element::empty("Frame"),
                None,
            ),
            crate::framexml::Registration::Replaced
        );
    }

    #[test]
    fn is_protected_and_can_change_protected_state_follow_hierarchy_and_combat() {
        let mut script = script();
        script
            .run(
                r#"
                Child = CreateFrame("Frame", "SecureHandlerTestChild", Bar)
                local btn = CreateFrame("CheckButton", "SecureActionBtn", nil, "SecureActionButtonTemplate")
                local p_bar, e_bar = Bar:IsProtected()
                local p_child, e_child = Child:IsProtected()
                local p_plain, e_plain = Plain:IsProtected()
                local p_btn, e_btn = btn:IsProtected()
                assert(p_bar == true and e_bar == true, "secure template is explicitly protected")
                assert(p_child == true and e_child == false, "child inherits protection non-explicitly")
                assert(p_plain == false and e_plain == false, "plain frame is unprotected")
                assert(p_btn == true and e_btn == true, "SecureActionButtonTemplate is explicitly protected")
                assert(Bar:CanChangeProtectedState() == true)
                assert(Child:CanChangeProtectedState() == true)
                assert(Plain:CanChangeProtectedState() == true)
                "#,
            )
            .unwrap();

        let mut player = crate::script::UnitState::default();
        player.exists = true;
        player.has_object = true;
        player.in_combat = true;
        script.set_unit("player", Some(player.clone()));

        assert!(!script
            .eval::<bool>("return Bar:CanChangeProtectedState()")
            .unwrap());
        assert!(!script
            .eval::<bool>("return Child:CanChangeProtectedState()")
            .unwrap());
        assert!(script
            .eval::<bool>("return Plain:CanChangeProtectedState()")
            .unwrap());

        player.in_combat = false;
        script.set_unit("player", Some(player));
        assert!(script
            .eval::<bool>("return Bar:CanChangeProtectedState()")
            .unwrap());

        // XML `protected="true"` and inheriting from an explicit template both mark protected.
        let xml = r#"<Ui>
            <Frame name="XmlProtectedBase" virtual="true" protected="true"/>
            <Frame name="XmlProtectedFrame" inherits="XmlProtectedBase">
                <Frames>
                    <Frame name="XmlProtectedChild"/>
                </Frames>
            </Frame>
        </Ui>"#;
        let doc = crate::framexml::parse(xml).unwrap();
        let report = crate::loader::load(&script, &doc, &|_| None);
        assert!(report.errors.is_empty(), "{:?}", report.errors);
        script
            .run(
                r#"
                local p_xml, e_xml = XmlProtectedFrame:IsProtected()
                local p_xchild, e_xchild = XmlProtectedChild:IsProtected()
                assert(p_xml == true and e_xml == true)
                assert(p_xchild == true and e_xchild == false)

                Plain:SetParent(Bar)
                local p_rep, e_rep = Plain:IsProtected()
                assert(p_rep == true and e_rep == false)
                Plain:SetParent(nil)
                local p_un, e_un = Plain:IsProtected()
                assert(p_un == false and e_un == false)
                "#,
            )
            .unwrap();
    }
}
