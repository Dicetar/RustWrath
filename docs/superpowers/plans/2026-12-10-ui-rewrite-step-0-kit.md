# Interface rewrite, step 0: the kit and the style sheet. Implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** One shared Lua kit (theme, window base, controls, list, replacement helper, HUD
registry) and a `/rwstyle` window that shows all of it, so the owner can judge the look in the
client before any window is converted.

**Architecture:** Two new files in the layer, loaded on the Wrath target before every RustWrath
window. `RwKit.xml` defines one global table, `RW`; nothing in it touches a stock frame at load.
`RwStyle.xml` is the kit's first consumer. State is CVars. Art is solid colour, gradients and
install textures, each with a solid-colour fallback when the file does not load.

**Tech Stack:** Lua 5.1 in `<Ui><Script><![CDATA[` files, closures that read neither `this` nor
`self` (as `Gossip.xml`); Rust only for the layer list and one data-gated test.

**Spec:** `docs/superpowers/specs/2026-12-10-ui-rewrite-design.md`

## Global Constraints

- No install art in the repo; textures are named by install path and read at runtime.
- No Cargo, no client launch, no screenshots by the agent. Lua is checked with lupa `lua51`.
- A new layer file needs a row in `layer.toc`, in `manifest::WRATH_LAYER` and in the test
  `wrath_layer_is_the_bottle_panel_and_in_the_manifest`.
- Both files return at once when `GetNumGossipOptions` is nil (the 1.12 donor target).
- A window never holds a literal colour: every colour comes from `RW.theme`.
- Work stops after this step until the owner has seen `/rwstyle`.
- CI once, at the end: merge `origin/main`, push `HEAD:main` once.

## Review Focus

1. A texture path the install lacks: the part falls back to the theme's solid colour, never a
   blank or placeholder quad. (Task 1: `RW.Paint` fallback; lupa stub returns nil for paths.)
2. A saved position off screen after a resolution or UI-scale change: the window is brought back
   on screen when shown. (Task 1: `RW.Window` clamp; lupa test with a saved point outside.)
3. A corrupt or missing saved value (CVar text that is not a number): the default is used. (Task
   1: `RW.Load` test.)
4. An error inside a replacement's `open`: our frame hides, the stock frame gets its events back
   and the event is replayed to it, one chat line is printed, later events go to stock. (Task 1:
   `RW.Replace` lupa test.)
5. A list given 0 rows, and 10 000 rows: no error, row frames stay bounded by what fits. (Task 1:
   `RW.List` lupa test.)

---

### Task 1: The kit, `RwKit.xml`

**Files:**
- Create: `crates/benilla-app/assets/ui/RwKit.xml`
- Test: `F:\AI\tmp\claude\s\030308527302\scratchpad\rwkit_check.py` (scratch, not committed: a
  stubbed-frame lupa run, as the gossip window's check was)

**Interfaces (produces):**

- `RW.theme`: `color` (named `{r,g,b,a}`), `font` (`body`, `title`), `tex` (named install paths).
- `RW.Color(name) -> r,g,b,a`; `RW.Hex(name) -> "|cffrrggbb"`.
- `RW.Load(key, default) -> number|string` (type of `default`); `RW.Save(key, value)`. CVar name
  `rwUi_<key>`.
- `RW.Paint(texture, texKey, colorName) -> texture`: install art, else the solid colour.
- `RW.Panel(frame, kind)`: kind `"window" | "inset" | "parchment" | "tip"`.
- `RW.Text(parent, style, text) -> FontString`: style `"title" | "heading" | "label" | "value" |
  "dim" | "ink"`.
- `RW.Window{name, title, width, height, resizable, minW, minH, maxW, maxH, medallion} -> frame`
  with `frame.content`, `frame:SetTitle(text)`, `frame:SetMedallion(pathOrUnit)`,
  `frame:Toggle()`; drag by the title bar; position, size and scale saved under `name`;
  `RW.ResetWindow(name)`; brought on screen at every show; closes on Escape.
- Controls, each returning its frame: `RW.Button(parent, text, kind, width)` (kind `"action" |
  "plain"`), `RW.Check(parent, label, get, set)`, `RW.Slider(parent, {min, max, step, get, set,
  format, width})`, `RW.Stepper(parent, {values, labels, get, set, width})`, `RW.Dropdown(parent,
  {items, get, set, width})`, `RW.Search(parent, width, onChange)`, `RW.Tabs(parent, labels,
  onSelect)`, `RW.Section(parent, text, onToggle)`, `RW.Slot(parent, size)` with
  `:SetItem(texture, count, quality)`, `RW.Bar(parent, width, height, colorName)` with
  `:SetValue(fraction, text)`.
- `RW.List(parent, {rowHeight, render(row, item, index), onClick(item), match(item, query)}) ->
  list` with `:SetItems(items)`, `:SetQuery(text)`, `:Refresh()`, `:ScrollTo(index)`,
  `list.shown` (the filtered items), wheel and its own scroll bar.
- `RW.Replace{name, stock, events, open(event, ...), close()} -> ok`: CVar `rwUi_stock_<name>`
  (1 keeps the stock window); the failure path of Review Focus 4. `RW.Guard(name, frame, fn,
  ...)` for a window with no stock counterpart: on an error hides `frame` and prints one line.
- `RW.Hud.Register{name, frame, point, settings}`; `RW.Hud.SetEditing(on)`; position, scale and
  shown saved under `hud_<name>`.

- [ ] **Step 1:** Write the lupa check with a minimal frame stub: it loads the `<Script>` body
  and asserts Review Focus 1-5, plus that every control constructor returns a frame.
- [ ] **Step 2:** Run it; it fails on a missing file.
- [ ] **Step 3:** Write `RwKit.xml` to the interfaces above.
- [ ] **Step 4:** Run the check; all assertions pass. Parse the file as XML.
- [ ] **Step 5:** Commit.

### Task 2: The style sheet, `RwStyle.xml`

**Files:**
- Create: `crates/benilla-app/assets/ui/RwStyle.xml`

**Interfaces:** consumes Task 1. Produces `RustWrathStyleFrame`, `/rwstyle`, and
`RustWrathStyle_View() -> string` (one line per section shown, for the test).

- [ ] **Step 1:** Extend the lupa check: after loading both files, `SlashCmdList["RUSTWRATHSTYLE"]("")`
  shows the frame and `RustWrathStyle_View()` names the sections `panels, text, buttons, inputs,
  list, slots, bars, parchment`.
- [ ] **Step 2:** Write the window: a resizable `RW.Window` with a medallion, bottom tabs
  (`Controls`, `List`, `Parchment`), one of every control wired to a live value, a 500-row
  searchable list, a slot grid in every quality, bars in every resource colour, a parchment page,
  and a `Reset window` button.
- [ ] **Step 3:** Run the check; parse as XML. Commit.

### Task 3: Layer wiring and the Rust test

**Files:**
- Modify: `crates/benilla-app/assets/ui/layer.toc` (two rows after `BackdropCompat.xml`)
- Modify: `crates/benilla-app/src/ui_script/manifest.rs` (`WRATH_LAYER`, its doc, its test)
- Modify: `crates/benilla-app/src/ui_script/shipped_xml_tests.rs` (new data-gated test
  `the_kit_and_style_sheet_load_on_wrath`: no load failure naming either file, `/rwstyle` shows
  the frame, the view names the eight sections, no new script error)

- [ ] **Step 1:** Add the rows and the test. rustfmt the two Rust files.
- [ ] **Step 2:** Read rust-analyzer diagnostics for the two files if available. Commit.

### Task 4: Task note and landing

- [ ] Write `.scratch/project-b/handoffs/2026-12-10-ui-rewrite-step-0.md` (what landed, what the
  owner looks at, what is unverified).
- [ ] Merge `origin/main`, push `HEAD:main` once, read that one CI run.
