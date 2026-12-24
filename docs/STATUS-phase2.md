# hemo — Reporte Fase 2 (tools + loop + permisos) para revisión

## Hecho (con salida real)

- **`pkg/core`** (caps: []): `ReplayPolicy {Safe, UnsafeOnce}`, `PermissionMode {ReadOnly, Ask, Autonomous}`, `decide(mode, replay)` con orden fijo; `ToolCall/ToolSpec/ToolCallResult/ToolRegistry`; `ModelEvent.ToolCallDelta{index,id,name,args_chunk}`; `Message.{tool_calls,tool_call_id}`; `Session` con `pending_calls` ensambladas por índice, `turn_usage` + `total_usage` acumulado (`Usage.plus`); `commit_assistant() -> Vec<ToolCall>`; máquina sans-I/O `LoopState` con `next_action(registry) -> StepAction {CallModel, RequestApproval, RunTool, Done, Failed}` y `feed_model_event/feed_model_end/feed_approval/feed_tool_result`. 9 tests (incluye Ask→RequestApproval→RunTool→CallModel turn 2, y ReadOnly deniega `bash` y ejecuta `read` sin preguntar).
- **`pkg/provider`**: `WireToolCall/WireMessage.{tool_calls,tool_call_id}` con `@std.Json(rename:"type")` y `@std.Json(omit_empty:true)`; `ChatBody.{tools,tool_choice}` (schema con `std.json.Value`); parseo de `delta.tool_calls` → `ToolCallDelta`; `open_stream(..., tools, allow_local, cancel)` con `StreamConfig{allow_http: allow_local, allow_private_ips: allow_local}`; `error_body()` lee el cuerpo cuando status != 200; header `x-opencode-session` solo si `base_url` contiene `opencode.ai/`. 12 tests (incluye que el body omita `tools`/`tool_choice` sin tools y los incluya con tools).
- **`pkg/stdtools`** (`hemo.stdtools`, caps `[.Env,.Fs,.Process]`): `specs()` con 4 tools (read Safe; write/edit/bash UnsafeOnce) y `run(name,args,cwd)` que nunca falla: errores como `ToolCallResult{is_error}`. `read` con `Fs.read_regular_bounded_nofollow` (256 KB); `write` con `make_dir_all` + `write_atomic`; `edit` replace con verificación previa; `bash` con `shell_command` + `in_dir(cwd)` + `timeout_ns` (30 s def.) + env allowlist (`PATH`, `HOME`, `TERM=dumb`, `LANG`) + `run_status` capturando stdout/stderr/exit, clipping 64 KB en borde UTF-8. Tests con `provide { std.sys.MemFs }` (round-trip write/read/edit) + specs.
- **`app/cli`**: loop multi-turno real; flags validados (`-p/--prompt`, `--model`, `--format text|jsonl`, `--base-url`, `--max-turns`, `--autonomous`, `--read-only`); sin key si `base_url` no es opencode; aprobación interactiva por stdin en modo Ask (EOF/`n` = deny; `y`/`s` = allow), modo jsonl emite `approval_request` y deniega; eventos jsonl `text_delta/reasoning_delta/tool_start/tool_result/turn_end/done(reason,turns,usage)`; `hemo resume` sigue siendo stub (falla 2). `emit()` ignora errores de stdout en el stream (para no dejar `ChatStream` linear sin cerrar).
- **En vivo** (OpenCode Go, `deepseek-v4.1-flash`, binario `target/hemo` 1.81 MB, build 1m55s):
  - `--read-only "Lee workspace.blood y dime una línea..."`: `→ read {"path":"workspace.blood"}` → respuesta `Miembros: pkg/*, app/* — Toolchain: 0.0.22`, vueltas=2, 1478 tokens, 3.9 s.
  - `--autonomous "Crea tmp-hemo.txt con 'hola hemo'. Luego léelo..."`: `→ write` → `→ read` → respuesta correcta; archivo en disco comprobado con `cat` (`hola hemo`), vueltas=3.
  - Ask + `printf 'y\n'`: pregunta `¿Aprobar bash (unsafe_once) {"command":"echo hemo-bash-ok"}? [y/N]` → `← bash: hemo-bash-ok [exit 0]` → responde `hemo-bash-ok`.
  - Ask + `printf 'n\n'`: denegado (`denegadas=1`), el modelo responde `DENEGADO`.
  - `blood check` ok; `blood test` 15/15.

## Cosas aprendidas / decisiones

- `let` es mutable; `let mut` prohibido. `for x in v` presta el elemento → iterar `0..v.len()` + `v.get_cloned(i)`. `v[i].campo.push(..)` sí compila (índice mutable).
- Variantes con varios campos con nombre: patrón `.Variante { campo, .. }`; `is` con struct-variant exige braces (no `.V(a, b)`).
- Parámetros `move` para guardar en owned; `run` de stdtools con `move text`.
- En catch-all `err => ...` no se puede leer `err`; un `catch` que cubre varios tipos solo puede ignorar/re-lanzar; usar brazos por tipo (`std.sys.IoError { kind, .. } => ...`) o `?? fallback`.
- `try { f() }` solo captura fallos con `?`/`fail` (no llamadas sin `?`).
- Valor linear (`ChatStream`) obliga a consumir en TODO camino de salida: en el loop de streaming no se puede usar `?` en `out()?`; por eso `emit()` (try/catch interno).
- `std.sys.spawn_*` no se usó: `Process.run_status(cmd)` con `timeout_ns` en el `Command` fue suficiente para bash (devuelve Output con stdout/stderr/status/timed_out).
- `std.json` derive: ignora campos desconocidos; `Option<T>` ausente/null → `None`; `@std.Json(omit_empty: true)` omite `None` y `Vec` vacío; `@std.Json(rename: "type")` funciona en campos.
- `std.num.parse_u64` devuelve u64; `.to_u32()` para asignar a u32.

## Pendiente deliberado (no Fase 2 mínima)

- Plugins nivel 1 (TOML/MD declarativos), nivel 2 (cliente MCP stdio), `glob`/`grep`, deny-list de config, aprobación "en sesión", TUI (`pkg/tui`), durabilidad JSONL (`hemo.storage`), `rpc --stdio`, benchmarks.
- `pkg/spike` (scaffold Fase 0) se retira ahora del workspace.

## Pido

Revisión breve (≤300 palabras): ¿ves algún bug o riesgo en este código de Fase 2?, ¿algo que deba corregir antes de pasar a Fase 3 (durabilidad JSONL) o a la TUI?
