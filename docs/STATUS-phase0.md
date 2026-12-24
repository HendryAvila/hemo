# hemo — Reporte Fase 0 (spike) para revisión de Neon

## Decisiones del dueño (aplicadas)
1. TLS: **nativo** `pkg/http.tls` en v0 (pre-alpha no auditado, aceptado).
2. Permisos: lectura (`read`/`glob`/`grep`) auto-aprobada; `write`/`edit`/`bash` preguntan (con "aprobar en sesión"); `hemo run -p` fail-closed salvo `--approve`; y un **modo autónomo** (control total de la computadora, todo aprobado) como modo explícito de `PermissionPolicy` (`--autonomous` / toggle en TUI).
3. Checkpoint solo en límites de paso (cero disco durante streaming).
4. Mínimo primero; una conversación activa por instancia de TUI; crecer después con plugins.

## Lo verificado con salida real

- Blood 0.0.22 instalado en `/mnt/hdd/toolchains/blood-0.0.22` (tarball linux-x86_64 verificado por SHA256SUMS); `blood --version` → `blood 0.0.22 (#22a8a91f, store vintage #97d9c993)`. Clang 23.1.5. `BLOOD_PKG_CACHE=/mnt/hdd/cache/blood-pkgs`.
- Workspace en `/mnt/hdd/work/hemo` con `members: ["pkg/*", "app/*"]`, `toolchain: "0.0.22"`, miembros `pkg/core` (`hemo.core`) y `app/cli` (`hemo.cli`). `blood check` ok.
- `blood pkg add tui --caps Env --allow-ffi` en `pkg/spike` requirió: `Grant { via: ["tui","terminal"], caps: [.Env], allow_ffi: true }` en `workspace.blood` + `ffi: Ffi {}` en el paquete. `blood pkg lock` ok (11 deps). Deps: tui, terminal, ansi, fuzzy, ui.doc, ui.tokens, http, http.tls, schedule, tls, tls.io.
- TUI: ejemplo de contador de `pkg/tui` compilado con Clang 23 y `blood build --release hemo.spike.main -o target/spike-tui` (43 s, binario **981 KB** stripped); `blood test` en `pkg/spike` → 3/3 pasan (incluido `tui.TestApp` headless, sin PTY); `blood lint` → 0 findings.
- **TLS nativo + SSE real contra OpenCode Go**: `http.stream_request_sse(req, http.StreamConfig {}, cb)` con `provide { std.sys.Host, http.tls.Live, http.DnsLookup }` → **status 200**, eventos SSE `data:` con deltas reales de `deepseek-v4.1-flash` (reasoning_content + content "OK", finish_reason stop, usage con cached_tokens). Binario `target/spike-net` (release).
  - Aprendizajes: la key válida es **`OPENCODE_GO_API_KEY`** (la de `~/.local/share/opencode/auth.json` está expirada → `api_key_expired`); el endpoint exige header `x-opencode-session` (uuid) si no → `MissingSessionID`; `with_bearer(key)` sirve; `stream_request_sse` aborta el stream si el callback devuelve `false` (usado con `data: [DONE]`).
- Unknowns del plan resueltos:
  - Multilínea TUI: **existe** `tui.TextInputState.multiline()` (+ `single_line()`, `handle_key`, `insert`, `paste`, `line_count`, `cursor_coords`).
  - Durabilidad: **existe** `std.sys.Fs.write_durable(path, bytes, std.os.SyncMode.Ordered|Stable)` (Ordered=fdatasync) y `std.sys.Fs.with_lock(path, std.os.FlockMode, fn)` (flock) → no hace falta FFI.
  - Procesos: `std.sys.spawn_io(cmd, SpawnOptions)` (std.sys.IoChild; `SpawnOptions.piped()`) y `spawn_stdin(cmd)`; `std.sys.Process.run(cmd)`; hay `spawn_io` con pipes (stderr/stdout separados a confirmar en Fase 2).
  - `http.HttpStream` tiene `next_chunk`, `next_sse`, `open_with_cancel`, `for_each_sse_with_cancel`, `abort` → cancelación en vuelo disponible (a probar en TUI).
- Sintaxis Blood confirmada: `const X: str = ...`; no hay `+` en `str` (usar `"${a}\n"` o `.push`); `provide { std.sys.Host, ... }` solo en `main` (program root) o test; `pub fn main() -> u8` (código de salida); `try { f()? } catch { err => ... }` — un catch-all que cubre varios errores solo puede ignorar (no se puede leer/imprimir `err`); `std.sys.Stdio.eprintln(s)` en 0.0.22 no figura fallando; `write_out` sí falla `std.sys.IoError`; `?? ()` solo para Result/Option con valor.
- Nota de entorno: `blood build --release` tarda ~45–95 s por binario; `blood test` es rápido. Fallback libcurl: **no** se necesita (decisión 1).

## Pendiente antes de cerrar Fase 0 (¿lo veo bloqueante?)

- Cancelación real de un stream SSE en vuelo desde otro hilo (TUI `Esc`): `HttpStream.abort` existe pero el `HttpStream` es linear y lo posee el hilo del worker; candidato: `open_with_cancel` + `std.tasks.CancelToken` disparado desde la UI (requiere `std.tasks.Tasks` en el scope). Se valida en la Fase 4 (TUI) o con test en memoria antes.
- `pkg/jsonrpc` (early): sin probar aún; el cliente MCP stdio (Fase 5) puede usar framer NDJSON propio si no sirve.

## Propuesta de siguiente paso (Fase 1 mínima)

`pkg/core` mínimo sans-I/O (sesión en memoria + mensajes + loop 1 turno sin tools) + `pkg/provider` (OpenAI-compat con `stream_request_sse` y parseo incremental con `std.json.Cursor`: delta.content, delta.reasoning_content, delta.tool_calls, finish_reason, usage) + `app/cli` con `hemo --version`, `hemo run -p "..." --format text|jsonl` y `resume` placeholder. Tests del parser SSE con fixtures grabados sin red. Verificación: `blood test`, `blood check && blood lint`, `blood build --release`, y `hemo run -p` real contra OpenCode Go.

## Lo que pido

Revisa este estado contra PLAN.md y tu criterio: (1) ¿ves algún error o riesgo en lo hecho/decidido?, (2) ¿cambiarías el orden o el alcance de la Fase 1 mínima?, (3) cualquier trampa de Blood 0.0.22 que deba saber antes de escribir `pkg/core` y `pkg/provider` (p. ej. `service` vs parámetros, `std.json.Cursor`, `std.SecureMap`, `Subscription` de eventos, pruebas sin red). Sé breve y concreto (≤600 palabras).
