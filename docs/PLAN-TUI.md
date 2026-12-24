Plan concreto para Fase 4a (`hemo.tui`), verificado contra `pkg/tui` `0.0.22`, [pkg/tui/README.md](file:///mnt/hdd/work/hemo/.blood/pkgs/7671ad47e2a834645208677813b4795e203a0b0ed9e7a6ca6db099c07a872463/README.md), `input.blood`, `commands.blood`, `theme.blood` y `engine/settle.blood`.

---

### 1. Archivos y responsabilidades

**`pkg/tui/` (`hemo.tui`)** — añade `caps: [.Env]` explícito en [pkg/tui/package.blood](file:///mnt/hdd/work/hemo/pkg/tui/package.blood) y deps `hemo.core` (+ `hemo.provider`/`hemo.stdtools` solo en `worker.blood` o mejor aún: **mantén `hemo.tui` sin red ni procesos** y pasa el worker desde `app/cli` usando un módulo `app/cli/tui_host.blood`, así `hemo.tui` se testea puro con `caps: [.Env]`).

- `pkg/tui/package.blood`: `caps: [.Env]`, deps `tui` (`caps: [.Env], allow_ffi: true`) y `hemo.core`.
- `pkg/tui/model.blood`: `UiMsg`, `WorkerCmd`, `Block`, `BlockKind`, `ToolView`, `OverlayKind`, `PendingApproval`, `AppState`, `update(mut s, move msg) -> tui.Action` y `on_event(mut s, ev, raw) -> tui.Action`.
- `pkg/tui/theme.blood`: `build_theme(mode, depth, ground) -> tui.Theme` (minimalismo oscuro/claro, un único acento).
- `pkg/tui/layout.blood`: cálculo/cache de altura por bloque (`measure_block(b, inner_w, wm)`) y sincronización con `tui.VList` (scroll, follow-tail, invalidación al resize o colapso).
- `pkg/tui/view.blood`: árbol de dibujo top→bottom (`draw(s, mut v)`), helpers de bloques (`user`, `assistant`, `reasoning`, `tool`), modal de aprobación y paleta fuzzy.
- `pkg/tui/tests.blood`: suite `tui.TestApp` (40×12, 80×24, 160×50, streaming, colapso, aprobación, paleta, follow-tail, `@budget(max_heap_allocs: 0)` en frame caliente).

**`app/cli/` (cambios mínimos)**:
- [app/cli/package.blood](file:///mnt/hdd/work/hemo/app/cli/package.blood): añade `ffi: Ffi {}`, `Dep { name: "tui", source: .Blood, caps: [.Env], allow_ffi: true }` y `Dep { name: "hemo.tui", caps: [.Env], allow_ffi: true }`.
- `app/cli/tui_host.blood`: `run_tui(opts)` — abre `WakeChannel`, `ui_ch`, `cmd_ch`, `cancel_slot`, lanza `scope { fork { worker(...) }; tui.run(...) }`, y cierra/join en orden al salir. El worker reusa `hemo.core.LoopState`, `hemo.provider.open_stream` y `hemo.stdtools.run`.
- [app/cli/main.blood](file:///mnt/hdd/work/hemo/app/cli/main.blood): `args.len() == 0` o `cmd == "tui"` llama `run_tui(...)`; `run -p` queda intacto; `main` añade `std.os.Libc`, `std.os.ExitCleanup`, `terminal.HostSys`, `terminal.TermWakeCtlSys`, `terminal.TermWakeSys`.

---

### 2. Tipos y protocolo worker↔UI

**`UiMsg`** (debe satisfacer `std.Portable + std.Clone + std.Storable`; usa solo `str`, ints, bools, enums planos, sin `View`/`CancelToken`/linears):
```blood
@derive(std.Clone)
pub enum UiMsg {
    // Desde worker
    TurnStarted { turn: u32, session_id: str },
    StreamFlush { text: str, reasoning: str }, // lote coalescido (~12–16 ms)
    ToolStart { call_id: str, name: str, summary: str, args_json: str, replay: hemo.core.ReplayPolicy },
    ToolEnd { call_id: str, output: str, is_error: bool, duration_ms: u64 },
    ApprovalNeeded { call_id: str, name: str, args_json: str, replay: hemo.core.ReplayPolicy },
    UsageUpdate { total: hemo.core.Usage },
    TurnEnded { turn: u32, reason: hemo.core.FinishReason, denied: u32 },
    WorkerError { message: str },
    SessionReset { session_id: str },
    SteerQueued { count: u32 },
    // Desde controles UI (botones / paleta)
    ApproveOnce,
    DenyOnce,
    ToggleBlock { idx: u64 },
    RunPaletteCmd { id: u32 },
    CloseOverlay,
    Noop,
}
```

**`WorkerCmd`** (UI→worker):
```blood
pub enum WorkerCmd {
    Submit { text: str },
    Steer { text: str },
    Approval { call_id: str, allow: bool },
    SetMode { mode: hemo.core.PermissionMode },
    SetModel { model: str },
    NewSession,
    Shutdown,
}
```

**`AppState`**:
- Identidad/estado: `model`, `session_id` (mostrar últimos 8 chars), `mode: PermissionMode`, `busy: bool`, `spinner_tick: u64`, `total_usage: Usage`, `denied: u32`, `steer_count: u32`, `toast_text: str`, `toast_kind: ToastKind`.
- Transcript: `blocks: Vec<Block>` (`Kind { User, Reasoning, Assistant, Tool, Error }`, `call_id`, `title`, `text`, `meta`, `is_error`, `expanded: bool`, `measured_h: i64`, `measured_w: u16`) + `list: tui.VList` (una fila por bloque; `active_text_row` / `active_reason_row: Option<u64>` para mutar solo el último bloque en streaming).
- Input y overlays: `composer: tui.TextInputState` (`.multiline()`), `palette_query: tui.TextInputState` (`.single_line()`), `palette_cmds: Vec<tui.CommandSpec>`, `palette_hits: Vec<u64>`, `palette_sel: u64`, `overlay: OverlayKind { None, Palette, Approval, Help }`, `approval: Option<PendingApproval>`, `selected_block: Option<u64>`.
- Layout/tema: `theme: tui.Theme`, `viewport_w: u16`, `viewport_h: u16`, `transcript_h: i64`, `width_method: ui.tokens.WidthMethod`, `ctrl_c_armed: bool`.
- Canales compartidos (no en `AppState` si impide `Storable`; pásalos por cierre al `on_event` / `on`): `cmd_ch`, `cancel_slot: std.sync.Shared<Mutex<Option<CancelSource>>>` (o en `AppState` solo si `CancelSource` no aplica — mejor mantener `cmd_ch` y `cancel_slot` como refs capturadas en los closures de `tui.run`).

**Protocolo exacto**:
1. Main thread abre `wch = terminal.WakeChannel.open()` (`defer close`), `waker = wch.waker()`, `ui_ch = Channel.new<UiMsg>(64)`, `cmd_ch = Channel.new<WorkerCmd>(16)`.
2. Inside `scope { fork { worker(cmd_ch, ui_ch, waker, cancel_slot) }; tui.run(mut rt, mut state, cfg, wch, ui_ch, ...) }`.
3. **Streaming sin bloquear render (coalescing)**: el worker acumula `buf_text`/`buf_reason`; al pasar `14 ms` (o al llegar `ToolStart`/`TurnEnded`/`len >= 2048`), hace `ui_ch.try_send(StreamFlush { .. })` y `waker.wake()` **una sola vez**. `tui.run` ya drena un lote (`drain_rx_batch`) antes de redibujar.
4. **Abort instantáneo (`Esc`)**: `ui` llama `cancel_slot.with_mutex { c => if c is .Some(cs) { cs.cancel() } }` (interrumpe `next_sse_with_cancel` al instante sin esperar a `cmd_ch`). Al empezar cada turno, el worker crea un `CancelSource` nuevo y lo guarda en `cancel_slot`; al terminar lo limpia y cierra.
5. **Steer**: si `busy == true`, `Enter` envía `WorkerCmd.Steer { text }`; el worker drena `cmd_ch.try_recv()` entre batches SSE y entre tool calls, inyectándolo como mensaje `User` en el siguiente `CallModel` (requiere en `core` un `push_steer` / drenar antes de `NeedModel`, ~10 LOC).
6. **Cierre**: `tui.run` sale → UI envía `WorkerCmd.Shutdown` (y cancela `cancel_slot`), hace `Channel.close(ui_ch)`, `Channel.close(cmd_ch)` y `scope` hace join antes de `WakeChannel.close`.

---

### 3. Árbol de dibujo y tokens visuales

Estética: **cero cajas alrededor de mensajes**; jerarquía por superficie, sangría y un único acento.

- **Tema** (`build_theme`): parte de `tui.Theme.from_ground(mode, depth, ground)` y fija rampa neutra (inspirada en `ui.tokens.ThemeSpec.neutral_dark()`):
  - **Dark**: `base: #111111`, `raised: #1a1a1a`, `overlay: #202020`, `text: #e7e7e7`, `quiet: #9a9a9a`, `faint: #6e6e6e`, **acento único `#d46a64`** (o `#9cb8d4` si prefieres frío), `ok: #8fbe94`, `warn: #d4b27a`, `danger: #e0918b`.
  - **Light**: `Theme.light(depth)` con `base`/`raised`/`overlay` de `ui.tokens` y acento discreto oscurecido.
- **Árbol top→bottom** (`v.col(width: .Fill, height: .Fill, background: th.base)`):
  1. **Status bar (1 fila, sin borde)**: `tui.kit.status_bar(v, "bar", left, right)` (`th.raised`, `padding: .x(1)`).
     - Izquierda: `hemo · deepseek-v4.1-flash · s:<8ch>` (bold).
     - Derecha: `<spinner|idle> · <read-only|ask|auto> · <tokens>` (`th.quiet`; `warn`/`danger` en el badge de modo si es `auto`).
  2. **Transcript (`height: .Fill`, `padding: .x(2)`)**: iterar solo `vr = s.list.visible_range(s.transcript_h, 2)`.
     - Espaciador superior (`s.list.top(vr.first) - s.list.offset()`) / inferior para scroll exacto, dentro de `v.scroll` con `clip: true` (o dibujado directo con `VList` sin `offset_y` gigante).
     - **User**: `v.col_keyed(id, padding: .xy(1, 0), border: .LeftThick, border_color: th.accent.foreground)` + `v.text_untrusted(text, wrap: true)`.
     - **Reasoning** (colapsado por defecto): 1 línea `▸ pensamiento · <N> chars` (`dim`, `faint`); expandido: `v.text_untrusted` en `th.faint` + `italic: true`.
     - **Assistant**: sin borde ni fondo; `v.text_untrusted(text, wrap: true)` en `th.text`.
     - **Tool** (colapsado por defecto): 1 fila `▸|▾ <ok/err/spin> <name> · <summary> · <ms>` (`th.ok`/`th.danger`/`th.quiet`, sin caja, clicable con `v.keyed` / `on_click(ToggleBlock)`). Expandido: args + output por `v.text_untrusted` con fondo `th.sunken` y `padding: .x(1)`.
     - **Vacío (welcome)**: centrado sobrio: `hemo` + 1 línea de modelo/cwd + 3 atajos (`Enter` enviar · `Ctrl+P` paleta · `Esc` abortar).
  3. **Composer (auto 1–6 filas, sin caja completa)**: `v.divider(foreground: th.border)` (1 fila tenue) + `v.row(background: th.raised, padding: .x(1), gap: 1)` con prompt `›` (`th.accent`) y `tui.text_input_themed(v, "composer", mut s.composer, "Escribe un mensaje…", .{ width: .Fill, height: .fixed(composer_h) })`. Si `steer_count > 0`, `v.badge("steer xN", ...)`.
  4. **Key hints (1 fila, sin borde)**: `tui.kit.key_hints` (`Enter` enviar · `Alt+Enter` línea · `Ctrl+P` paleta · `Ctrl+O` tool · `Esc` abortar · `Ctrl+C` salir).
  5. **Overlays** (condicionales, `th.overlay` + `Border.Rounded` + `th.border_focus`):
     - `Approval`: `tui.kit.confirm_dialog` (título `Aprobar <tool> (<replay>)`, args sanitizados truncados a 400 chars, `[A]probar` / `[D]enegar`).
     - `Palette`: `tui.kit.modal` con `palette_query` + filas filtradas con `tui.filter_commands`.
     - `Help` / `toast`: `tui.kit.toast` efímero sobre la esquina superior derecha.

**Alturas en `VList`**: guarda `measured_h` en cada `Block`. Solo llama `wrap_break_with` + `s.list.set_height(row, h)` cuando: (a) cambia el texto del bloque activo (`StreamFlush`), (b) cambia `expanded`, o (c) cambia `viewport_w` (invalida todas en resize). En frames de cursor/spinner/hover: **O(1)**, cero remediación.

---

### 4. Interacción

- `Enter` (en composer): si vacío ignora; si `busy` → `Steer`; si libre → `Submit` + limpia composer + `set_follow_tail(true)`.
- `Alt+Enter` / `Shift+Enter` (y `Ctrl+J` en terminales Kitty): nueva línea.
- `Ctrl+P`: abre/cierra paleta (`/model`, `/new`, `/quit`, `/help`, `/autonomous`, `/read-only`, `/ask`). En paleta: `↑/↓` mueven `palette_sel`, `Enter` ejecuta, `Esc` cierra.
- `Approval`: `a`/`y`/`Enter` aprueba; `d`/`n`/`Esc` deniega (foco atrapado en el modal).
- `Ctrl+O`: colapsa/expande último bloque de tool; clic o `Enter` sobre un bloque lo alterna (`selected_block`).
- `PgUp`/`PgDn` / rueda: `list.scroll_by` (desactiva `follow_tail` al subir); `End` o bajar al fondo reactiva `follow_tail`.
- `Esc`: cierra overlay → si `busy` aborta el stream → si composer no vacío lo limpia.
- `Ctrl+C`: primer toque aborta si `busy` o avisa `Ctrl+C de nuevo para salir` (`toast`); segundo toque seguido (o idle sin abort) devuelve `.Quit`.

---

### 5. Tests headless y presupuestos

En `pkg/tui/tests.blood` (sin PTY):
- Layout en `40×12`, `80×24`, `160×50` + `tui.lint_layout` / `tui.audit_frame` / `tui.audit_focus`.
- Streaming sintético: 50 `StreamFlush` verifican `VList.is_following_tail()` vs scroll manual (`scroll_by(-5)` no es pisado por nuevos deltas).
- Colapso/expansión de reasoning y tool block (`ToggleBlock`).
- Modal `Approval`: foco atrapado, `a`/`d` y `confirm_dialog` emiten `ApproveOnce`/`DenyOnce`.
- Paleta `Ctrl+P`: filtrado fuzzy (`"auto"` → `/autonomous`), `Esc` restaura foco al composer.
- Sanitización: `ToolEnd` con `\x1b]52;...` / `\x1b[2J` no aparece crudo en `app.text()`.
- **Presupuestos**: frame caliente 120×40 (1000 bloques en `VList`) **`< 1.0 ms` p99** y **`@budget(max_heap_allocs: 0)`** en test wrapper de `draw` tras 2 frames de warm-up; arranque `hemo --version` sigue `< 5 ms`; render TUI inicial `< 15 ms` en PTY real.

---

### 6. Orden de trabajo (pasos verificables)

1. **`pkg/tui` mínimo que compila y muestra shell**: `package.blood` (`caps: [.Env]`), `theme.blood`, `model.blood` mínimo, `view.blood` (status bar + bienvenida + composer + hints) + 1 test `TestApp` → `blood check && blood test pkg/tui`.
2. **`app/cli/tui_host.blood` + wiring en `main.blood`**: `hemo` abre pantalla real con `WakeChannel` y `Ctrl+C` sale limpio (sin worker aún) → `blood check && blood build --release` (prueba manual rápida en TTY).
3. **`VList` + transcript + colapso + tests 40×12 / 80×24 / 160×50** (con datos sintéticos y follow-tail).
4. **Worker real en `scope`/`fork`**: conectar `LoopState` + `ChatStream` + `stdtools` + coalescing 14 ms + `cancel_slot` (`Esc` abort) + `Steer` (~10 LOC en `core`).
5. **Overlays**: modal de aprobación (`Ask`), paleta `Ctrl+P` (`filter_commands`), toasts y ayuda.
6. **Pulido y presupuesto**: sanitización test, `@budget(max_heap_allocs: 0)` en frame caliente, `blood lint`, prueba real contra OpenCode Go en TTY (y luego ya GitHub + `install.sh`).

---

### 7. Trampas de `pkg/tui`/`terminal` y qué NO hacer

- **`TextInputState.multiline().handle_key`**: `Enter` con `mods == 0` ya devuelve `InputAction.Submit`, y `Shift+Enter`/`Alt+Enter` inserta `\n`. Ojo: `pkg/terminal/input.blood:270-271` normaliza LF legado (`0x0A`) a `KEY_ENTER` con `mods == 0`, así que **`Ctrl+J` solo funciona con Kitty protocol** (`kitty: true`); documenta `Alt+Enter` como fallback universal.
- **`tui.run` `tick_ms`**: no envía un evento `Tick` a `on_event`, solo marca `rt.mark_dirty()` y llama `draw` de nuevo. Avanza `spinner_tick` leyendo el reloj (`h.now()`) o pon `tick_ms: 100` **solo cuando `busy == true`** (o siempre 0 cuando está idle para 0 % CPU en reposo).
- **`draw` se llama hasta 4 veces por frame** (`RENDER_PASSES` en settle): `draw` debe ser 100 % idempotente (no incrementes contadores ni mutes `VList` dentro de `draw`).
- **Bounds de `Msg` y `S`**: `tui.run` exige `S: std.Storable` y `Msg: std.Portable + std.Clone + std.Storable`. No metas `CancelToken`, `HttpStream` ni refs no `Portable` dentro de `UiMsg`.
- **`Sizing.Fixed { cells: N }`** (struct variant, no `Fixed(N)`; usa `.fixed(N)`).
- **Hover y `keyed`**: `v.scope_hovered()` siempre da `false` bajo `v.keyed`; usa `v.row_keyed`/`v.col_keyed`/`v.box_keyed` + `v.is_hovered(id)`.
- **`WakeChannel`**: single-owner por proceso (falla con `-EBUSY` si se abre dos veces); ciérralo siempre con `defer` incluso si `!wch.is_open()`.
- **`terminal.sanitize`**: `v.text_untrusted` ya hace fast-path sin allocs si `!has_term_hazard(s)` y reutiliza buffer; úsalo siempre para modelo, reasoning y output de tools (no concatenes strings en `draw`; usa `v.text_with_suffix`).
- **Qué NO hacer en 4a**: no añadas syntax highlighting (`tree_sitter`), no renderices Markdown complejo aún (texto plano limpio primero), no hagas `audit_frame` en el loop real, no metas cajas/bordes en cada mensaje y no mezcles persistencia JSONL (Fase 3) en el mismo commit que la TUI.
