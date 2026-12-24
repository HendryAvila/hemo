# hemo — Reporte Fase 1 (vertical slice) para revisión

## Hecho (con salida real)

- `pkg/core` (`hemo.core`, **caps: []**): `Role`, `Usage`, `FinishReason`, `ModelEvent` (TextDelta/ReasoningDelta/Usage/Finish/Malformed), `Message`, `Session` con `pending`/`pending_reasoning` y `commit_assistant()`. Tests en el mismo archivo; `blood test` 4/4 (core 1 + provider 3).
- `pkg/provider` (`hemo.provider`, caps `[.Clock,.Fs,.Net,.Process,.Random,.Scheduler]`): `parse_chunk` con `@derive(std.Json)` (acepta campos desconocidos y `null`/ausentes como `None`), `endpoint`, y **API pull sin closures**:
  - `pub linear struct ChatStream { stream: http.HttpStream, parser: http.SseParser, cancel: CancelToken, status: u64, done: bool }`
  - `open_stream(base_url, api_key, session_id, model, messages, cancel)` usa `HttpStream.open_with_cancel` (cancelación cross-thread real, sin `stream_request_sse`); agrega `x-opencode-session` solo si `base_url` contiene `opencode.ai`.
  - `next_batch() -> Option<Vec<ModelEvent>>` (None en `[DONE]`/EOF/no-200); `abort()`, `close(move s)` (destructura `let ChatStream { stream, .. } = move s`).
- `app/cli` (`hemo.cli`): `hemo --version`, `hemo --help`, `hemo run -p "<prompt>" [--model M] [--format text|jsonl] [--base-url URL]`; `hemo resume` responde "Fase 3" y falla no-cero. Key de `OPENCODE_GO_API_KEY`; sesión con `std.Uuid.v7()`; cancel source con defer; HTTP != 200 → mensaje y return 1; error propio `pub struct Exit { code: u8 }` (no `std.Malformed`).
- Verificación: `blood check` ok; `blood test` 4/4; `blood build --release hemo.cli.main -o target/hemo` → binario **1.58 MB** (1m38s).
- **En vivo** contra OpenCode Go (`deepseek-v4.1-flash`):
  - `hemo --version` → `hemo 0.1.0`
  - `hemo run -p "Responde exactamente: OK"` → `OK` + stderr `hemo: tokens in=61 out=19 total=80`, 1.46 s total (proceso + red), rc 0.
  - `hemo run -p "Di exactamente: hola" --format jsonl` → 8 `reasoning_delta`, 1 `text_delta` ("hola"), `usage` 61/34/95. JSON escapado con `std.json.encode(str)`.

## Aprendizajes de sintaxis Blood 0.0.22 (para tenerlos en cuenta)

- `let mut` no existe: `let` ya es mutable hasta que se presta.
- `for x in v` presta cada elemento (no se puede mover `x` a un owned result): iterar `0..v.len()` + `v.get_cloned(i)` (clona auto para structs/enums con `str`).
- Parámetros que se guardan en un owned resultado: `move x: T` o `.clone()` en el call site (`fn f(move s: str)` → `f(move x)` / `f(x.clone())`).
- Struct linear no se puede desensamblar por campo (`s.field`); usar `let S { a, .. } = move s`.
- `fail` es expresión (`x ?? fail std.NotFound {}` o rama de `match`); `std.Malformed { at: u64 }` requiere campo; error propio si quieres control de código.
- Funciones helper con `needs { std.sys.Env }` / `std.sys.Random` deben declararlo (no lo heredan de main).
- `main()` con `fails` y sin `-> u8` es lo que acepta el compilador; no hay retorno de código junto con fails (por eso `Exit { code }`).
- `provide { std.sys.Host, std.tasks.PoolTasks, http.tls.Live, http.DnsLookup }` en `main` es suficiente para `open_with_cancel` + TLS.

## Siguiente: Fase 2 mínima propuesta

1. `pkg/core`: `ToolSpec`/`ToolCall` en el modelo de mensajes (asistente con `tool_calls` → mensajes `tool` con `tool_call_id`), `PermissionPolicy` con modos `ReadOnly`/`Ask`/`Autonomous` (lectura auto-aprobada; write/edit/bash preguntan; autónomo = todo permitido sin preguntar; `run -p` fail-closed salvo `--approve safe|all`; `--autonomous` explícito) y la máquina de estados del loop (CallingModel → RunningTools → CallingModel → Done) **sans-I/O** con callbacks/acciones tipadas para: ejecutar tool, pedir aprobación, emitir eventos.
2. `pkg/stdtools` (`hemo.stdtools`, caps `[.Fs,.Process,.Env]`): `read`, `write`, `edit`, `glob`, `grep`, `bash` con `replay` explícito (read/glob/grep Safe; write/edit/bash UnsafeOnce), ejecutados como plugin nivel 3 registrado en una línea del CLI.
3. `app/cli`: loop multi-turno real (hasta N vueltas), aprobación por stdin en `run -p` cuando el modo es `ask` (`--approve safe|all`, `--autonomous`), `--format jsonl` con eventos de tool.

## Lo que pido

Revisa: (1) ¿ves errores o riesgos en lo hecho?, (2) para la Fase 2 mínima, ¿cómo estructuro la máquina de estados del loop en `hemo.core` (caps: []) sin closures guardadas ni `service` problemáticos: enum de acciones devueltas por `step()` + `Effect` consumido por el CLI, o `service ToolRunner`?; (3) trampas concretas de `std.sys.spawn_io`/`Process.run`/`Fs` para `bash` con timeout y captura de stdout+stderr; (4) cualquier cosa del diseño de permisos que me esté saltando (p. ej. `deny` debe ganar sobre `--autonomous`). ≤600 palabras.
