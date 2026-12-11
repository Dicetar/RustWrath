//! Handler firing: the FrameScript calling convention for events, ticks and show/hide. The
//! reference sets `this` (`0x872e64`) and `arg1..argN` (`0x8722dc`) around each handler's call
//! (`0x704f10`), restoring each after, and `pcall`s with no arguments; so does
//! [`invoke_with_globals`], which sets only the args it is given, so a script fired with none
//! leaves `arg1..argN` as found. `event` (`0x84b648`) is the walk's: set once before the first
//! listener and restored after the last (`0x703ea4`, `0x703f04`), by [`super::tick::fire_event_into`].
//! Handler errors return to the caller, which records them in [`super::Model::errors`].

use std::borrow::Cow;

use mlua::{Function, Lua, MultiValue, Table, Value};

use super::{Model, ScriptValue, REG_SCRIPTS};
use crate::script::object::frame_wrapper;

const REG_SCRIPT_HOOKS: &str = "__benilla_script_hooks";

pub(super) fn install_wrath(lua: &Lua) -> mlua::Result<()> {
    lua.set_named_registry_value(REG_SCRIPT_HOOKS, lua.create_table()?)?;
    // Installed IgnoreMore consumes frame varargs. The independent Wowless events module
    // confirms this unpacked view; use the host's existing ordered registration owner.
    lua.globals().set(
        "GetFramesRegisteredForEvent",
        lua.create_function(|lua, name: String| {
            let ids: Vec<u32> = {
                let model = lua.app_data_ref::<Model>().expect("model");
                model
                    .target
                    .event_key(model.vm, &name)
                    .and_then(|event| model.event_to_frames.get(event))
                    .into_iter()
                    .flatten()
                    .filter(|handle| model.arena.frame(**handle).is_some())
                    .filter_map(|handle| model.frame_to_id.get(handle).copied())
                    .collect()
            };
            // Wrapper lookup can reach Lua globals/metamethods; retain no Model borrow.
            let frames = ids
                .into_iter()
                .map(|id| frame_wrapper(lua, id).map(Value::Table))
                .collect::<mlua::Result<Vec<_>>>()?;
            Ok(MultiValue::from_vec(frames))
        })?,
    )
}

fn script_hooks(lua: &Lua, id: u32, script: &str) -> mlua::Result<Vec<Function>> {
    let Some(hooks) = lua.named_registry_value::<Option<Table>>(REG_SCRIPT_HOOKS)? else {
        return Ok(Vec::new());
    };
    let Some(per) = hooks.raw_get::<Option<Table>>(id)? else {
        return Ok(Vec::new());
    };
    let Some(list) = per.raw_get::<Option<Table>>(script)? else {
        return Ok(Vec::new());
    };
    list.sequence_values::<Function>().collect()
}

pub(crate) fn has_script_hooks(lua: &Lua, id: u32, script: &str) -> bool {
    let read = || -> mlua::Result<bool> {
        let Some(hooks) = lua.named_registry_value::<Option<Table>>(REG_SCRIPT_HOOKS)? else {
            return Ok(false);
        };
        let Some(per) = hooks.raw_get::<Option<Table>>(id)? else {
            return Ok(false);
        };
        Ok(per
            .raw_get::<Option<Table>>(script)?
            .is_some_and(|list| list.raw_len() > 0))
    };
    read().unwrap_or(false)
}

pub(crate) fn append_script_hook(
    lua: &Lua,
    id: u32,
    script: &str,
    hook: Function,
) -> mlua::Result<()> {
    let hooks: Table = lua.named_registry_value(REG_SCRIPT_HOOKS)?;
    let per = match hooks.raw_get::<Option<Table>>(id)? {
        Some(per) => per,
        None => {
            let per = lua.create_table()?;
            hooks.raw_set(id, per.clone())?;
            per
        }
    };
    let list = match per.raw_get::<Option<Table>>(script)? {
        Some(list) => list,
        None => {
            let list = lua.create_table()?;
            per.raw_set(script, list.clone())?;
            list
        }
    };
    list.raw_set(list.raw_len() + 1, hook)
}

/// `UiScript::fire_event` for engine code that holds only the Lua context.
pub(super) fn fire_global(lua: &Lua, event: &str, args: &[ScriptValue]) {
    super::tick::fire_event_into(lua, event, args.to_vec());
}

/// Fire a frame's `OnEvent` with the given args; the walk has set `event`.
pub(super) fn fire_event_handler(
    lua: &Lua,
    id: u32,
    event: &str,
    args: &[ScriptValue],
) -> mlua::Result<()> {
    let mut extra: Vec<Value> = args
        .iter()
        .cloned()
        .map(|a| a.into_lua(lua))
        .collect::<mlua::Result<_>>()?;
    if lua.app_data_ref::<Model>().expect("model").target == super::UiTarget::Wrath335 {
        extra.insert(0, Value::String(lua.create_string(event)?));
    }
    fire(lua, id, "OnEvent", extra)
}

/// Fire a frame's `OnUpdate` with `arg1 = elapsed`.
pub(super) fn fire_update_handler(lua: &Lua, id: u32, elapsed: f32) -> mlua::Result<()> {
    fire(lua, id, "OnUpdate", vec![Value::Number(f64::from(elapsed))])
}

/// Fire a handler that carries no `event` name (`OnEnter`, `OnClick`, `OnValueChanged`, ...), with
/// `extra` as its `arg1..argN`; a no-op when the frame has no such script.
pub(super) fn fire_widget_handler(
    lua: &Lua,
    id: u32,
    script: &str,
    extra: Vec<Value>,
) -> mlua::Result<()> {
    fire(lua, id, script, extra)
}

/// Drain [`Model::pending_size_changed`], queued by the resolve pass, and fire `OnSizeChanged` for
/// each, recording errors. It drains once: a size a handler changes fires on the next resolve, as
/// the reference's `ApplyRect` does, so a handler that grows its own frame cannot spin forever.
pub(super) fn fire_size_changes(lua: &Lua) {
    let pending = std::mem::take(
        &mut lua
            .app_data_mut::<Model>()
            .expect("model")
            .pending_size_changed,
    );
    for (id, w, h) in pending {
        fire_size_changed(lua, id, w, h);
    }
}

/// `OnSizeChanged(width, height)` on frame `id`, its error recorded.
pub(super) fn fire_size_changed(lua: &Lua, id: u32, w: f32, h: f32) {
    if let Err(e) = fire(
        lua,
        id,
        "OnSizeChanged",
        vec![Value::Number(f64::from(w)), Value::Number(f64::from(h))],
    ) {
        lua.app_data_mut::<Model>()
            .expect("model")
            .record_lua_error(&e);
    }
}

/// Whether a handler is bound under `script`, without firing it: the keyboard walk consumes on
/// the slot's presence (`0x76b7d0`). A failed lookup reads absent, so the gate never raises.
pub(super) fn has_widget_handler(lua: &Lua, id: u32, script: &str) -> bool {
    let Ok(scripts) = lua.named_registry_value::<Table>(REG_SCRIPTS) else {
        return false;
    };
    let primary = match scripts.get::<Value>(id) {
        Ok(Value::Table(per)) => matches!(per.get::<Value>(script), Ok(Value::Function(_))),
        _ => false,
    };
    primary
        || has_script_hooks(lua, id, script)
        || super::secure::has_wrap_for_script(lua, id, script)
}

/// The one firing path: `extra` is the `arg1..argN`. Holds no model borrow across the call. An
/// engine step that cannot lend the host holds the handler for it ([`super::host::holding`]).
fn fire(lua: &Lua, id: u32, script: &str, extra: Vec<Value>) -> mlua::Result<()> {
    let scripts: Table = lua.named_registry_value(REG_SCRIPTS)?;
    let func: Option<Function> = match scripts.get::<Value>(id)? {
        Value::Table(per) => match per.get::<Value>(script)? {
            Value::Function(f) => Some(f),
            _ => None,
        },
        _ => None,
    };
    let hooks = script_hooks(lua, id, script)?;
    let wraps = super::secure::wraps_for_script(lua, id, script);
    if func.is_none() && hooks.is_empty() && wraps.is_empty() {
        return Ok(());
    }
    if super::host::holding(lua) {
        let script = script.to_string();
        super::calls::hold(lua, super::calls::Held::Handler { id, script, extra });
        return Ok(());
    }

    let wrapper = frame_wrapper(lua, id)?;
    // The profiler's fire opens after `frame_wrapper`, where no model borrow is held, and closes
    // when the guard drops, unwinds included.
    let _fire =
        super::handler_prof::armed().then(|| super::handler_prof::Fire::open(lua, id, script));
    if wraps.is_empty() {
        invoke_with_hooks(
            lua,
            wrapper,
            func.as_ref(),
            hooks,
            extra,
            script == "OnEvent",
        )
    } else {
        invoke_wrapped(lua, script, wrapper, func.as_ref(), hooks, extra, wraps)
    }
}

/// The 3.3.5a wrapped-handler kinds (`LOCAL_Wrap_Handlers`, `SecureHandlers.lua`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum WrapKind {
    Click,
    ShowHide,
    EnterLeave,
    MouseWheel,
    Drag,
    Attribute,
}

fn wrap_kind(script: &str) -> Option<WrapKind> {
    match script {
        "OnClick" | "OnDoubleClick" | "PreClick" | "PostClick" => Some(WrapKind::Click),
        "OnShow" | "OnHide" => Some(WrapKind::ShowHide),
        "OnEnter" | "OnLeave" => Some(WrapKind::EnterLeave),
        "OnMouseWheel" => Some(WrapKind::MouseWheel),
        "OnDragStart" | "OnReceiveDrag" => Some(WrapKind::Drag),
        "OnAttributeChanged" => Some(WrapKind::Attribute),
        _ => None,
    }
}

/// What a `preBody` decided: stop this wrapper (and everything inside it), or continue with the
/// possibly changed arguments and the optional message that triggers `postBody`.
enum WrapStep {
    Halt,
    Continue {
        args: Vec<Value>,
        message: Option<Value>,
    },
}

/// Run the registered wraps and the original handler. `wraps` is in registration order; the
/// newest wrapper is outermost, so it runs its `preBody` first and its `postBody` last.
fn invoke_wrapped(
    lua: &Lua,
    script: &str,
    wrapper: Table,
    func: Option<&Function>,
    hooks: Vec<Function>,
    extra: Vec<Value>,
    wraps: Vec<super::secure::DispatchWrap>,
) -> mlua::Result<()> {
    let Some(kind) = wrap_kind(script) else {
        return invoke_with_hooks(lua, wrapper, func, hooks, extra, false);
    };
    let hook_extra = extra.clone();
    let result = run_wrapped_level(lua, kind, &wrapper, func, &wraps, wraps.len() - 1, extra);
    for hook in hooks {
        if let Err(error) =
            invoke_with_globals(lua, wrapper.clone(), &hook, hook_extra.clone(), false)
        {
            lua.app_data_mut::<Model>()
                .expect("model")
                .record_lua_error(&error);
        }
    }
    result
}

fn run_wrapped_level(
    lua: &Lua,
    kind: WrapKind,
    target: &Table,
    func: Option<&Function>,
    wraps: &[super::secure::DispatchWrap],
    index: usize,
    args: Vec<Value>,
) -> mlua::Result<()> {
    let wrap = &wraps[index];
    let control = frame_wrapper(lua, wrap.owner_id)?;
    let WrapStep::Continue { args, message } =
        run_wrap_before(lua, kind, target, &control, wrap, args)?
    else {
        return Ok(());
    };
    if index == 0 {
        // `SafeCallWrappedHandler` pcalls the wrapped script and reports its error without
        // aborting the wrapper, so the post body still runs.
        if let Some(func) = func {
            if let Err(error) = invoke_with_globals(lua, target.clone(), func, args.clone(), false)
            {
                lua.app_data_mut::<Model>()
                    .expect("model")
                    .record_lua_error(&error);
            }
        }
    } else {
        run_wrapped_level(lua, kind, target, func, wraps, index - 1, args.clone())?;
    }
    if let Some(message) = message {
        run_wrap_after(lua, kind, target, &control, wrap, message, &args)?;
    }
    Ok(())
}

fn run_wrap_before(
    lua: &Lua,
    kind: WrapKind,
    target: &Table,
    control: &Table,
    wrap: &super::secure::DispatchWrap,
    args: Vec<Value>,
) -> mlua::Result<WrapStep> {
    match kind {
        WrapKind::Click => {
            let out = run_restricted(
                lua,
                control,
                target,
                "self,button,down",
                &wrap.before,
                args.clone(),
            )?;
            let newbutton = out.front().cloned().unwrap_or(Value::Nil);
            if matches!(&newbutton, Value::Boolean(false)) {
                return Ok(WrapStep::Halt);
            }
            let mut next = args;
            if !matches!(&newbutton, Value::Nil) {
                let text = match newbutton {
                    Value::String(s) => s.to_string_lossy(),
                    other => lua
                        .coerce_string(other)?
                        .map(|s| s.to_string_lossy())
                        .unwrap_or_default(),
                };
                if next.is_empty() {
                    next.push(Value::Nil);
                }
                next[0] = Value::String(lua.create_string(&text)?);
            }
            Ok(WrapStep::Continue {
                args: next,
                message: message_at(&out, 1),
            })
        }
        WrapKind::ShowHide | WrapKind::EnterLeave => {
            let out = run_restricted(lua, control, target, "self", &wrap.before, Vec::new())?;
            if vetoed(&out) {
                return Ok(WrapStep::Halt);
            }
            Ok(WrapStep::Continue {
                args,
                message: message_at(&out, 1),
            })
        }
        WrapKind::MouseWheel => {
            let out = run_restricted(
                lua,
                control,
                target,
                "self,offset",
                &wrap.before,
                args.clone(),
            )?;
            if vetoed(&out) {
                return Ok(WrapStep::Halt);
            }
            Ok(WrapStep::Continue {
                args,
                message: message_at(&out, 1),
            })
        }
        WrapKind::Attribute => {
            let name = args.first().cloned().unwrap_or(Value::Nil);
            let hidden =
                matches!(&name, Value::String(s) if s.to_str().is_ok_and(|s| s.starts_with('_')));
            if hidden {
                return Ok(WrapStep::Continue {
                    args,
                    message: None,
                });
            }
            let out = run_restricted(
                lua,
                control,
                target,
                "self,name,value",
                &wrap.before,
                args.clone(),
            )?;
            if vetoed(&out) {
                return Ok(WrapStep::Halt);
            }
            Ok(WrapStep::Continue {
                args,
                message: message_at(&out, 1),
            })
        }
        WrapKind::Drag => run_drag_before(lua, target, control, wrap, args),
    }
}

fn run_drag_before(
    lua: &Lua,
    target: &Table,
    control: &Table,
    wrap: &super::secure::DispatchWrap,
    args: Vec<Value>,
) -> mlua::Result<WrapStep> {
    let button = args.first().cloned().unwrap_or(Value::Nil);
    let mut pre_args = vec![button];
    if let Ok(Value::Function(get_cursor)) = lua.globals().get::<Value>("GetCursorInfo") {
        if let Ok(values) = get_cursor.call::<MultiValue>(()) {
            pre_args.extend(values);
        }
    }
    let out = run_restricted(
        lua,
        control,
        target,
        "self,button,kind,value,...",
        &wrap.before,
        pre_args,
    )?;
    match out.front().cloned().unwrap_or(Value::Nil) {
        Value::Boolean(false) => Ok(WrapStep::Halt),
        Value::Nil => Ok(WrapStep::Continue {
            args,
            message: None,
        }),
        Value::String(kind) if kind.to_str().is_ok_and(|kind| kind == "message") => {
            Ok(WrapStep::Continue {
                args,
                message: message_at(&out, 1),
            })
        }
        other => {
            if let Value::String(kind) = other {
                let kind = kind.to_str()?.to_owned();
                let target_value = out.get(1).cloned().unwrap_or(Value::Nil);
                let detail = out.get(2).cloned().unwrap_or(Value::Nil);
                let x2 = out.get(3).cloned().unwrap_or(Value::Nil);
                let x3 = out.get(4).cloned().unwrap_or(Value::Nil);
                pickup_any(lua, &kind, target_value, detail, x2, x3)?;
            }
            Ok(WrapStep::Halt)
        }
    }
}

fn run_wrap_after(
    lua: &Lua,
    kind: WrapKind,
    target: &Table,
    control: &Table,
    wrap: &super::secure::DispatchWrap,
    message: Value,
    args: &[Value],
) -> mlua::Result<()> {
    let arg = |index: usize| args.get(index).cloned().unwrap_or(Value::Nil);
    let (signature, post_args) = match kind {
        WrapKind::Click => ("self,message,button,down", vec![message, arg(0), arg(1)]),
        WrapKind::ShowHide | WrapKind::EnterLeave => ("self,message", vec![message]),
        WrapKind::MouseWheel => ("self,message,offset", vec![message, arg(0)]),
        WrapKind::Drag => ("self,message,button", vec![message, arg(0)]),
        WrapKind::Attribute => ("self,message,name,value", vec![message, arg(0), arg(1)]),
    };
    run_restricted(lua, control, target, signature, &wrap.after, post_args).map(|_| ())
}

fn run_restricted(
    lua: &Lua,
    control: &Table,
    target: &Table,
    signature: &str,
    body: &str,
    args: Vec<Value>,
) -> mlua::Result<MultiValue> {
    super::wrath_security::run_restricted_args(
        lua,
        control,
        target,
        signature,
        body,
        MultiValue::from_vec(args),
    )
}

fn message_at(values: &MultiValue, index: usize) -> Option<Value> {
    match values.get(index) {
        Some(Value::Nil) | None => None,
        Some(value) => Some(value.clone()),
    }
}

fn vetoed(values: &MultiValue) -> bool {
    matches!(values.front(), Some(Value::Boolean(false)))
}

/// `SecureHandlers.lua`'s `PickupAny`: the drag `preBody` return selects the cursor gesture and
/// halts the wrapped handler. Missing verbs are named rather than silently ignored.
fn pickup_any(
    lua: &Lua,
    kind: &str,
    target: Value,
    detail: Value,
    x2: Value,
    x3: Value,
) -> mlua::Result<()> {
    let (name, argc) = match kind {
        "action" => ("PickupAction", 1),
        "bag" => ("PickupBagFromSlot", 1),
        "bagslot" => ("PickupContainerItem", 2),
        "inventory" => ("PickupInventoryItem", 1),
        "item" => ("PickupItem", 1),
        "macro" => ("PickupMacro", 1),
        "merchant" => ("PickupMerchantItem", 1),
        "petaction" => ("PickupPetAction", 1),
        "money" => ("PickupPlayerMoney", 1),
        "spell" => ("PickupSpell", 2),
        "companion" => ("PickupCompanion", 2),
        "equipmentset" => ("PickupEquipmentSet", 1),
        _ => return Ok(()),
    };
    let Value::Function(pickup) = lua.globals().get::<Value>(name)? else {
        return Err(mlua::Error::runtime(format!(
            "wrapped drag: {name} is not registered"
        )));
    };
    let mut args = vec![target, detail, x2, x3];
    args.truncate(argc);
    pickup.call::<()>(MultiValue::from_vec(args))
}

pub(crate) fn invoke_onload(lua: &Lua, wrapper: Table, func: &Function) -> mlua::Result<()> {
    let id = super::object::decode_id(&wrapper)?;
    let hooks = script_hooks(lua, id, "OnLoad")?;
    invoke_with_hooks(lua, wrapper, Some(func), hooks, Vec::new(), false)
}

fn invoke_with_hooks(
    lua: &Lua,
    wrapper: Table,
    func: Option<&Function>,
    hooks: Vec<Function>,
    extra: Vec<Value>,
    event_payload: bool,
) -> mlua::Result<()> {
    if hooks.is_empty() {
        return match func {
            Some(func) => invoke_with_globals(lua, wrapper, func, extra, event_payload),
            None => Ok(()),
        };
    }
    let result = match func {
        Some(func) => invoke_with_globals(lua, wrapper.clone(), func, extra.clone(), event_payload),
        None => Ok(()),
    };
    for hook in hooks {
        if let Err(error) =
            invoke_with_globals(lua, wrapper.clone(), &hook, extra.clone(), event_payload)
        {
            lua.app_data_mut::<Model>()
                .expect("model")
                .record_lua_error(&error);
        }
    }
    result
}

/// The `argN` global names, spelled out so the common arities allocate nothing.
const ARG_NAMES: [&str; 16] = [
    "arg1", "arg2", "arg3", "arg4", "arg5", "arg6", "arg7", "arg8", "arg9", "arg10", "arg11",
    "arg12", "arg13", "arg14", "arg15", "arg16",
];

/// The global name for arg `i`, 1-based like the globals.
fn arg_name(i: usize) -> Cow<'static, str> {
    match ARG_NAMES.get(i - 1) {
        Some(&name) => Cow::Borrowed(name),
        None => Cow::Owned(format!("arg{i}")),
    }
}

/// The calling convention, shared by [`fire`] and the loader's `OnLoad`: sets `this` and
/// `arg1..argN`. Vanilla passes no arguments; Wrath also passes self and the explicit payload.
/// OnEvent's event name is an explicit argument, not legacy arg1. Globals restore on errors too.
pub(crate) fn invoke_with_globals(
    lua: &Lua,
    wrapper: Table,
    func: &Function,
    extra: Vec<Value>,
    event_payload: bool,
) -> mlua::Result<()> {
    let wrath = lua.app_data_ref::<Model>().expect("model").target == super::UiTarget::Wrath335;
    let arguments = if wrath {
        let mut arguments = Vec::with_capacity(extra.len() + 1);
        arguments.push(Value::Table(wrapper.clone()));
        arguments.extend(extra.iter().cloned());
        Some(mlua::MultiValue::from_vec(arguments))
    } else {
        None
    };
    let event_global = if wrath && event_payload {
        extra.first().cloned()
    } else {
        None
    };
    let payload: Vec<Value> = if wrath && event_payload {
        extra.into_iter().skip(1).collect()
    } else {
        extra
    };
    let mut globals: Vec<(&str, Value)> = Vec::with_capacity(4 + payload.len());
    // 3.3.5a FrameXML keeps legacy handler chunks that read `self` and `event` as globals
    // (the donor's chunks read `this` and `argN` only).
    globals.push(("this", Value::Table(wrapper.clone())));
    if wrath {
        globals.push(("self", Value::Table(wrapper)));
        if let Some(name) = event_global {
            globals.push(("event", name));
        }
    }
    let names: Vec<Cow<'static, str>> = (1..=payload.len()).map(arg_name).collect();
    for (name, v) in names.iter().zip(payload) {
        globals.push((name.as_ref(), v));
    }
    // The slot runs under its own context, not its caller's (`0x7026ad`).
    let _slot = super::taint::enter_slot(lua, func);
    // A protected call; the globals are put back before its outcome returns.
    match arguments {
        Some(arguments) => lua.call_with_globals_args(func, &globals, arguments),
        None => lua.call_with_globals(func, &globals),
    }
}
