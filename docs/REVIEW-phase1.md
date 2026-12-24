Revisado contra [pkg/core/lib.blood](file:///mnt/hdd/work/hemo/pkg/core/lib.blood), [pkg/provider/lib.blood](file:///mnt/hdd/work/hemo/pkg/provider/lib.blood) y [app/cli/main.blood](file:///mnt/hdd/work/hemo/app/cli/main.blood) — excelente avance en Fase 1.

### 1. Errores y riesgos en lo hecho

- **`fail Exit { code: 2 }` no devuelve código 2:** según `blood guide effects`, todo fallo no capturado en `main()` imprime `blood failure: ...` y sale con **1**. Si quieres códigos 0/1/2 reales, devuelve `u8` desde `run_prompt` y maneja los errores antes o mantén solo `0`/`1` en el contrato CLI.
- **Acumulación de `usage`:** `Session.apply` sobrescribe `s.usage = u` ([lib.blood:96](file:///mnt/hdd/work/hemo/pkg/core/lib.blood#L96)). En Fase 2 multi-turno perderás los tokens de vueltas previas; separa `turn_usage` y `total_usage` (o suma).
- **Bugs de flags y `--base-url` local:**
  - En [main.blood:38-50](file:///mnt/hdd/work/hemo/app/cli/main.blood#L38-L50), `args.get(i + 1) ?? ""` se come el siguiente flag si falta valor, y `--format foo` cae silenciosamente a `text`.
  - [main.blood:63](file:///mnt/hdd/work/hemo/app/cli/main.blood#L63) exige `OPENCODE_GO_API_KEY` incluso para Ollama local.
  - [provider/lib.blood:127](file:///mnt/hdd/work/hemo/pkg/provider/lib.blood#L127) usa `http.StreamConfig {}` (`allow_http: false`, `allow_private_ips: false`), bloqueando `http://127.0.0.1:...`.
  - `base_url.contains("opencode.ai")` ([L122](file:///mnt/hdd/work/hemo/pkg/provider/lib.blood#L122)) acepta subcadenas en query/path; mejor verificar host/prefijo.
- **Errores HTTP y SSE:** si `status != 200`, `next_batch` devuelve `None` y descarta el cuerpo del error del proveedor (clave para diagnosticar 400/401/429). Además, `parse_chunk` aborta el stream con `std.json.Bad` y nunca emite `ModelEvent.Malformed`. En `jsonl`, falta emitir `finish` (y `error`).
- **Clones evitables y `CancelToken`:** en [main.blood:70](file:///mnt/hdd/work/hemo/app/cli/main.blood#L70) pasa `s.messages` por lectura (no `.clone()`) y usa `match move ev` para mover `t`/`r` sin clonar cada token. Guardar `CancelToken` dentro de `ChatStream` funciona hoy por orden LIFO de `defer`, pero si en Fase 4 mueves `ChatStream` entre hilos, pasa `CancelSource.share` o mantén el token fuera.

### 2. Arquitectura del loop en `hemo.core` (Fase 2)

**Usa máquina de estados sans-I/O con enum `StepAction` (pull)**, no `service ToolRunner`:
- Mantiene `hemo.core` en `caps: []`, sin `needs`, sin `fails`, sin `linear` en `service` y sin closures guardadas.
- El mismo núcleo sirve idéntico para CLI, TUI (`WakeChannel`), `rpc --stdio` y tests deterministas.

```blood
pub enum StepAction {
    CallModel { turn: u32 },
    RequestApproval { call_id: str, tool: str, args_json: str, replay: ReplayPolicy },
    RunTool { call_id: str, tool: str, args_json: str, replay: ReplayPolicy },
    Done { reason: FinishReason },
    Failed { message: str },
}
```
Ciclo del host (CLI/TUI): `loop { match loop_state.next_action() { ... } }` y retroalimenta con `feed_model_event` (acumulando `delta.tool_calls` por `index`), `feed_model_done`, `feed_approval` y `feed_tool_result`. Guarda `max_turns` en `hemo.core` y convierte `args_json` inválido en `ToolResult { is_error: true }` para que el modelo se corrija solo.

### 3. Trampas de `spawn_io` / `Process.run` / `Fs` para `bash`

- **`Process.run` falla `std.sys.Nonzero` con rc ≠ 0:** usa `spawn_io(cmd, SpawnOptions.piped())` para conservar stdout/stderr y exit code en comandos que fallan (`grep`, tests).
- **Deadlock de pipes:** intercala `read_stdout_within(mut out, slice_ns)` y `read_stderr_within(mut err, slice_ns)` (10–25 ms) revisando deadline y cancelación en cada vuelta; nunca leas uno hasta EOF antes que el otro.
- **Cierra stdin al arrancar** (`c.close_stdin()`), o comandos interactivos colgarán hasta timeout.
- **Abort y huérfanos:** `IoChild.abort(move c)` consume `c`; verifica en test si `bash -c "sleep 60 & wait"` deja nietos vivos (`SPAWN_SETPGROUP`).
- **Tope y UTF-8:** limita la captura total (p. ej. 64–128 KB) y trunca en borde UTF-8 (evita trap `utf8_boundary`).
- **Fuga de secretos:** limpia el entorno con `ChildEnv.clear()` (o allowlist mínima) para no filtrar `OPENCODE_GO_API_KEY` a `bash`.
- **`Fs` en `read`/`write`/`edit`:** usa `Fs.read_regular_bounded_nofollow(path, max)` (evita FIFOs/symlinks) y `Fs.write_atomic`.

### 4. Huecos de permisos

1. **Orden fijo: `deny` → `allow` → modo (`ReadOnly` / `Ask` / `Autonomous`).** `deny` debe ganar incluso sobre `--autonomous` (salvo un flag explícito distinto si algún día lo quieres).
2. **No bloquear en `run -p` sin TTY:** si stdin no es interactivo (pipe/CI), `Ask` debe fallar cerrado (`deny`).
3. **Config de proyecto (`.hemo/`)** solo puede restringir, nunca activar `--autonomous` ni quitar reglas `deny`.
4. **Aprobación "en sesión":** granúrala (no des `bash(*)` por aprobar un `git status`) y valida/normaliza `args_json` *antes* de pedir aprobación.
5. **Lectura sensible:** decide si `read`/`glob`/`grep` auto-aprobados pueden leer `~/.ssh` o `.env` o si conviene una `deny` list por defecto.
