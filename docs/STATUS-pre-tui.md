# hemo — Brief para plan de TUI (Fase 4a)

Estado actual (Fases 0–2 cerradas, revisadas por ti y con tus fixes aplicados):
- `/mnt/hdd/work/hemo`: `pkg/core` (hemo.core, caps []): Session/LoopState sans-I/O (`StepAction {CallModel, RequestApproval, RunTool, Done, Failed}`, `feed_model_event/feed_model_end/feed_approval/feed_tool_result`, `PermissionMode {ReadOnly, Ask, Autonomous}`, `ReplayPolicy`, `ToolRegistry`, `ToolCall/ToolSpec/ToolCallResult`), tests 9.
- `pkg/provider` (hemo.provider): `ChatStream` linear pull (`open_stream(base_url, api_key, session_id, model, messages, tools, allow_local, cancel)` + `next_batch() -> Option<Vec<ModelEvent>>` + `status/error_body/abort/close`), parser SSE/tool_calls, 12 tests.
- `pkg/stdtools` (hemo.stdtools): specs + run de read/write/edit/bash con `is_error` (bash exit≠0/señal/timeout), tests con MemFs.
- `app/cli` (hemo.cli): `--version/--help`, `run -p` con `--model --format text|jsonl --base-url --max-turns --autonomous --read-only`, aprobación por stdin en Ask. Binario `target/hemo` ~1.8 MB.
- Workspace: `members ["pkg/*","app/*"]`, `toolchain "0.0.22"`, grants http→schedule/tls/tls.io y `Grant { via: ["tui","terminal"], caps: [.Env], allow_ffi: true }` (ya repuesto).
- Acabo de crear `pkg/tui` (`hemo.tui`) con `Dep { name: "tui", source: .Blood, caps: [.Env], allow_ffi: true }`. No se pueden añadir `terminal` ni `ui.tokens` como Dep directa (autoridad: "upstream edge missing caps"); pero sus símbolos (`terminal.Event`, `terminal.HostSys`, `ui.tokens.Theme`) sí se pueden nombrar desde código con solo el dep `tui` (verificado en el spike de Fase 0).

Hechos verificados de `pkg/tui` 0.0.22 (de `pkg/tui/README.md`, `INTERFACE.md` y `blood map`):
- Entry: `tui.run<S: std.Storable, Msg: std.Portable + std.Clone + std.Storable>(mut rt: Runtime<Msg>, mut state: S, config: RunConfig, wch: terminal.WakeChannel, rx_ch: std.sync.Channel<Msg>, draw: |mut S, mut View<Msg>| -> (), on: |mut S, move Msg| -> Action, on_event: |mut S, terminal.Event, [u8]| -> Action) -> i32 needs { terminal.HostSys, terminal.TermWakeCtlSys, std.os.Libc, std.os.ExitCleanup }`.
- `tui.RunConfig { alt_screen=true, inline_rows=0, mouse=true, kitty=true, probes=true, tick_ms=0, title="", init_cap=256 }`.
- `tui.Runtime.new<Msg>(cols: u16, rows: u16, mode: ui.tokens.Theme, caps: terminal.Caps, config: RunConfig)`; `terminal.caps_from_env()`.
- Worker->UI: `terminal.WakeChannel.open()` (single-owner por proceso, `defer terminal.WakeChannel.close(move wch)`), `let waker = wch.waker()` antes de `tui.run`; el worker envía `UiMsg` a `std.sync.Channel.new<Msg>(cap)` y llama `waker.wake()`; el `fork` y `tui.run` van dentro de un `scope`; tras `tui.run`, `std.sync.Channel.close(inbox)` y join; `main` también provee `std.tasks.PoolTasks` y `terminal.TermWakeSys`.
- `View<Msg>`: `v.col(Box{..}) { mut v => ... }`, `v.row`, `v.box`, `v.keyed(key) {..}`, `v.scroll(key, Scroll{..}) {..}`, `v.overlay(key, Overlay{..}) {..}`, leaves `v.text(s, TextOptions{..})`, `v.text_untrusted(s, opts)`, `v.text_with_suffix`, `v.button(key, label, move msg, opts)`, `v.badge(label, Style)`, `v.divider()`, `v.spacer(width, height)`, `v.progress(...)`, `v.input_box(key, display_text, InputOptions)`, `v.on_click(msg)`.
- `tui.TextOptions { foreground, background, width: Sizing, height: Sizing, cut, align, bold, dim, italic, underline, reverse, strike, wrap, attributes }`; `tui.Box { background, hover_background, border_color, padding: Insets, width/height: Sizing (.Hug/.Fill/.Fixed(n)?), min/max, gap: u8, align, justify, ... }` (hay más campos; `blood show tui.Box`).
- Tema: `ui.tokens.Theme { Dark, Light }`; `tui.Theme.dark(depth)`, `.light(depth)`, `.from(mode, depth)`, `.from_ground(mode, depth, ground)`; semánticos `Theme.tone(tone)`, `Theme.ink(ink)`, campos `sunken/base/raised/overlay/selected/text/title/quiet/faint/accent/link/ok/warn/danger/border/border_focus/depth/mode`. Colores: `Color.hex(0xRRGGBB)`, `Color.rgb(r,g,b)`, `Color.ansi(idx)`, `Color.palette(idx)`, `Color.tint(base, overlay, alpha)`.
- Widgets `tui.kit`: `status_bar(v, key, left, right)`, `key_hints(v, key, Vec<KeyHint>)`, `tabs`, `panel(v, key, title, Box, body)`, `card`, `modal(v, key, title, Overlay, body)`, `confirm_dialog(v, key, title, prompt, on_ok: Msg, on_cancel: Msg, options: ConfirmOptions)`, `toast(v, key, kind: ToastKind, msg)`, `spinner_glyph(frame, style)`.
- `tui.TextInputState.multiline()` / `.single_line()`, `.handle_key(KeyEvent) -> InputAction`, `.insert(text)`, `.paste(raw)`, `.set_text(text)`, `.clear()`, `.line_count()`, `.cursor_coords()`, `.caret()`; `tui.text_input_themed(v, key, mut state, placeholder, TextInputOptions{..})`. `tui.matches_chord(tui.chord('q', mods), ev)`; `terminal.Event`, `terminal.KEY_ENTER`, etc.
- `tui.VList.new(cap)` + `.push(h: i64)`, `.set_height(row, h)`, `.set_follow_tail(on, viewport_h)`, `.is_following_tail()`, `.scroll_by(dy, viewport_h)`, `.scroll_to(y, viewport_h)`, `.visible_range(viewport_h, overscan) -> VisibleRange { first, last, ... }`, `.seek(y)`, `.total_rows()`, `.top(row)`.
- Headless: `tui.TestApp.new<Msg>(cols, rows)`, `.draw { mut v => ... }`, `.press(terminal.KEY_ENTER, 0) -> Option<u32>` (índice en `app.rt.view.msgs`), `.contains("...")`, `.text()`, `.row(r)`, `.resize(w,h)`, `.click(col,row)`, `.tick(dt_ns)`; auditores `tui.lint_layout`, `tui.audit_frame`, `tui.audit_focus`, `tui.golden_diff`.
- Seguridad: todo texto de modelo/stdout de tools va por `v.text_untrusted` o `terminal.sanitize` / `has_term_hazard` (ANSI injection). `draw` debe ser repetible (se reconstruye hasta 4 veces por frame). `WakeChannel` es single-owner por proceso; cerrar siempre. `VList.is_following_tail()` es la intención del usuario vs `VisibleRange.at_bottom` geometría.
- `pkg/tui` no depende de `pkg/ui`; render diferencial sobre `pkg/terminal`; 0 allocs en frame caliente posible con buffers reutilizados.

## Lo que pide el dueño para la TUI

"Algo visualmente bonito pero muy rápido. Minimalismo pero hermoso. Todo el proyecto es Blood."
- Binario `hemo` sin argumentos (o `hemo tui`) abre la TUI de pantalla completa; `hemo run -p ...` (headless/jsonl) se mantiene intacto.
- Mismo agente y mismas herramientas/permisos de Fase 2 (`ReadOnly` auto, `Ask` con confirmación, `Autonomous` total), ahora con:
  - streaming visible token a token (texto + razonamiento atenuado y colapsable),
  - bloques de tool colapsables (línea compacta: símbolo de estado, nombre, resumen de args, duración/estado; expandir con Enter/click o tecla),
  - compositor multilínea (`TextInputState.multiline()`; Enter envía, Shift/Alt+Enter nueva línea; si el agente está ocupado, enviar encola `steer` si es viable en la máquina de estados o al menos se indica; Esc aborta/cierra),
  - modal de aprobación (confirm_dialog o modal propio) para tools `unsafe_once` en modo Ask, con [A]probar / [D]enegar,
  - barra de estado sobria (modelo, sesión corta, estado/streaming con spinner, tokens, modo de permisos), paleta de comandos mínima (`Ctrl+P`: /model /new /quit /help /autonomous /read-only), atajos visibles y poco ruido.
- Estética: minimalismo hermoso y legible (sin cajas por todas partes; jerarquía por color/espaciado; un acento; soporte Light/Dark del terminal si es barato). Debe seguir siendo rapidísima: render diferencial, `VList`, coalescing de deltas (~12–16 ms), sin I/O de disco en el hot path.
- Todo testeable headless con `TestApp` (layout en 40x12/80x24/160x50, streaming sintético, modal de aprobación, paleta, follow-tail vs scroll manual, sin allocs en frame caliente si es viable).

## Además (para después de la TUI, no lo planifiques en detalle)

Subir el proyecto a GitHub (HendryAvila) e incluir `install.sh` que instale Blood 0.0.22 (SHA-256) y compile/instale `hemo` en `~/.local/bin` en Linux x86_64 y macOS arm64.

## Lo que necesito de ti (≤1200 palabras, en español)

Plan concreto de implementación que yo pueda aplicar directo:
1. **Archivos** dentro de `pkg/tui` (y cambios mínimos en `app/cli`) y responsabilidad de cada uno.
2. **Tipos**: `Msg` (enum de UI: WorkerEvent/Key/Approval/…), estado de la app (`AppState`: sesión/loop, transcript de bloques, VList, TextInputState, overlay activo, modal de aprobación, hitos de render), y el **protocolo worker↔UI** exacto con `Channel`/`WakeChannel`/`scope`/`fork` (qué viaja en cada mensaje; cómo se envía el stream sin bloquear el render; cómo se para/aborta un run; cómo se encola un `steer`).
3. **Árbol de dibujo** (top→bottom) con tokens visuales concretos (colores hex/ansi para dark y light, paddings, gaps, qué lleva borde y qué no) para que quede "minimalismo hermoso", y cómo se renderiza cada bloque del transcript con `VList` sin medir de más (alturas por fila).
4. **Interacción**: keybindings, paleta, modal de aprobación, colapso de tools, scroll/follow-tail, qué pasa con Esc/Ctrl+C.
5. **Tests headless** y **presupuestos/mediciones** de velocidad concretos (frame calc, render, allocs, arranque TUI).
6. **Orden de trabajo** en pasos pequeños verificables (cada uno con `blood check`/`blood test`), con el primer paso que compile y muestre algo.
7. **Trampas** de `pkg/tui`/`terminal` que crees que voy a pisar (p. ej. closures repetibles, `VList` con streaming, `TextInputState` + Enter, `Channel<Msg>` tipado, `Storable`/`Portable`/`Clone` en Msg, `WakeChannel` single-owner, `Theme.from_ground`, `box_keyed` para hover, focus con modal, `strip`/sanitize de ANSI) y cosas que **no** harías para mantenerlo rápido y mínimo.
