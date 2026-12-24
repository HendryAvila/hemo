# Plan de Ingeniería: `hemo` — Harness Agéntico Nativo en Blood

Ubicación propuesta: `/mnt/hdd/work/hemo` · CLI: `hemo` · Toolchain fijado: Blood `v0.0.22` (pre-alpha).

---

## 1. Resumen ejecutivo

`hemo` es un harness agéntico nativo en Blood diseñado para maximizar velocidad (arranque < 5 ms, TTFT añadido < 0.5 ms, TUI a < 1 ms/frame con 0 allocs en caliente) manteniendo un núcleo mínimo (~2.400 LOC, `caps: []`, sin I/O propio) fácil de leer y modificar por humanos o agentes. Adopta la arquitectura durable esencial de **Pi Durable** (turnos como tareas con checkpoint, `resume` tras crash, `request_id` *exactly-once*, `replay_policy` por herramienta, `fork` O(1) sin copia, `steer` y compactación) sobre un log append-only JSONL que elimina cualquier escritura a disco durante el streaming de tokens. La extensibilidad se apoya en un **contrato único de plugin en tres niveles** (declarativo TOML/Markdown, procesos MCP stdio y paquetes estáticos Blood), descartando `--emit dylib` del camino crítico por inmadurez de ABI. Toda la lógica sigue el patrón **sans-I/O + efectos tipados (`service`/`needs`/`provide`)** de Blood —sin closures almacenados ni `unsafe`— aprovechando `pkg/tui`, `pkg/http` y `pkg/schedule` para entregar un único binario nativo con CLI no interactiva, modo RPC y TUI completa verificable headless.

---

## 2. Arquitectura

**Decisión clave de diseño en Blood**: Blood prohíbe guardar closures en campos/locales y no borra efectos `needs`/`fails` tras callbacks dinámicos. Por eso `hemo.core` se diseña como una **máquina de estados sans-I/O** (mismo patrón que `pkg/mcp`): el núcleo nunca ejecuta I/O ni guarda funciones de plugin; consume eventos, avanza la máquina de estados y despacha acciones tipadas contra servicios inyectados (`needs { Storage, ModelProvider, ToolDispatcher, ApprovalGate, EventSink }`).

```text
+------------------------------------------------------------------------------+
|  app/cli (`hemo`) — ensambla `provide { ... }`, flags, señales, modos        |
|    - `hemo` (TUI)       - `hemo run -p` (headless/JSONL)   - `hemo rpc`      |
+------------------------+------------------------------+----------------------+
                         | Channel<UiCmd> / EventSink   |
          +--------------+--------------+               |
          v                             v               v
+-------------------+         +------------------------------------------------+
| pkg/tui           |         | pkg/core (`hemo.core`, caps: [])               |
| (`hemo.tui`)      | <------ | - AgentLoop (máquina de estados por turno)     |
| caps: [.Env]      | WakeCh  | - Session / Transcript / Fork chain            |
| - View<Msg>       | +       | - PromptAssembler (secciones + deltas caché)   |
| - VList (Fenwick) | Channel | - Task/Checkpoint + Resume + RestartLimit      |
| - CommandPalette  |         | - SteerInbox + RequestId dedup + Compaction    |
| - ConfirmModal    |         | - PluginRegistry (metadatos puros + políticas) |
| - TestApp headless|         +---+-------------+--------------+---------------+
+-------------------+             |             |              |
                                  | needs       | needs        | needs
                 +----------------+     +-------+------+       +----------------+
                 v                      v              v                        v
      +---------------------+  +------------------+  +-------------------+  +------------------+
      | pkg/storage         |  | pkg/provider     |  | pkg/plugins       |  | pkg/stdtools     |
      | (`hemo.storage`)    |  | (`hemo.provider`)|  | (`hemo.plugins`)  |  | (`hemo.stdtools`)|
      | caps: [.Fs]         |  | caps: [.Net,.Fs, |  | caps: [.Fs,.Env,  |  | caps: [.Fs,      |
      | - JsonlStorage      |  |  .Clock,.Random, |  |  .Process,.Clock, |  |  .Process,.Env]  |
      |   (append + crash   |  |  .Scheduler]     |  |  .Stdio]          |  | Nivel 3 nativo:  |
      |    truncate)        |  | - ProviderRouter |  | - Nivel 1: TOML/MD|  | read, write,     |
      | - MemStorage (test) |  | - OpenAiCompat   |  |   + CmdRunner     |  | edit, glob,      |
      | - SessionLock       |  | - SseParser 0-cp |  | - Nivel 2: MCP    |  | grep, bash       |
      |                     |  | - HttpStream     |  |   stdio client    |  |                  |
      +---------------------+  +------------------+  +-------------------+  +------------------+
```

### Qué entra en `core` y qué queda fuera

| En `hemo.core` (`caps: []`) | Fuera de `hemo.core` |
|---|---|
| Loop agéntico, reintentos (`pkg/schedule`), cancelación/abort y `steer`. | HTTP, TLS, SSE y protocolos de proveedores concretos (`pkg/provider`). |
| Modelo de transcript, `fork` O(1), ensamblado de system prompt por secciones y compactación. | Persistencia en disco/SQLite (`pkg/storage`). |
| Tareas con checkpoint, `resume()`, `request_id` idempotente, `restart_limit`. | Herramientas de disco/shell (`pkg/stdtools` como plugin estático #0). |
| Catálogo in-memory de plugins/tools/hooks/secciones y evaluador de `PermissionPolicy`. | Cliente MCP, spawn de procesos, carga de archivos TOML/MD (`pkg/plugins`). |
| Definición de los `service` frontera y tipos de eventos. | Renderizado TUI, terminal, PTY, Markdown, syntax highlight (`pkg/tui`). |

**Defensa**: mantener `hemo.core` en `caps: []` hace que el compilador de Blood garantice aislamiento de efectos y permite testear el 100 % de la durabilidad, crashes, forks y reintentos en memoria y a velocidad determinista sin tocar red ni disco.

---

## 3. Modelo de datos

Todos los tipos de protocolo y almacenamiento usan `@derive(std.Json)` con campos planos y mapas de claves externas en `std.SecureMap` (los `Map` de Blood no están seeded contra HashDoS).

### 3.1 Sesión, transcripción y fork

```blood
@derive(std.Json)
pub struct SessionHeader {
    pub id: str                       // ULID/UUIDv7 ordenable por tiempo
    pub version: u32                  // versión de esquema del log (1)
    pub created_ns: u64
    pub model: ModelRef               // { provider: str, model_id: str }
    pub cwd: str                      // ExecEnv local
    pub plugins: Vec<str>             // nombres habilitados en la sesión
    pub fork: Option<ForkOrigin>      // Some => hereda 0..parent_seq sin copiar
}

@derive(std.Json)
pub struct ForkOrigin {
    pub parent_session_id: str
    pub parent_seq: u64               // último seq incluido del padre
}

@derive(std.Json)
pub struct TranscriptEvent {
    pub seq: u64                      // monotónico desde 1 (o parent_seq+1)
    pub ts_ns: u64
    pub task_id: Option<str>
    pub kind: EventKind
}

@derive(std.Json)
pub enum EventKind {
    SessionInit(SessionHeader)
    PromptSectionDelta { section_id: str, hash: str, content: Option<str>, removed: bool }
    TurnSubmitted { request_id: str, role: Role, text: str, mode: SubmitMode } // Normal | Steer
    AssistantMessage { text: str, reasoning: Option<str>, tool_calls: Vec<ToolCall>, usage: Usage }
    ToolStarted { call_id: str, tool: str, args_json: str, replay: ReplayPolicy }
    ToolFinished { call_id: str, status: ToolStatus, output: str, is_error: bool, duration_ms: u64 }
    CompactionBoundary { covers_up_to_seq: u64, summary: str, tokens_saved: u64 }
    TaskCheckpoint(Checkpoint)
    TurnAborted { reason: str }
}
```

**Preservación de caché de prompt**: `PromptAssembler` ordena las secciones por `(priority, stable_first, name)` —las estáticas primero como prefijo inmutable, las dinámicas al final— y solo emite `PromptSectionDelta` en el transcript cuando cambia el hash de una sección; si el proveedor admite caché de prefijo, el bloque estable no cambia entre turnos.

### 3.2 Tarea, checkpoint y recuperación

```blood
@derive(std.Json, Copy, Eq)
pub enum ReplayPolicy { Safe, UnsafeOnce }

@derive(std.Json, Copy, Eq)
pub enum TaskPhase { Queued, CallingModel, RunningTools, Compacting, Completed, Failed, Aborted }

@derive(std.Json)
pub struct Checkpoint {
    pub task_id: str
    pub request_id: str               // clave de idempotencia exactly-once
    pub phase: TaskPhase
    pub turn_index: u32
    pub restart_count: u32
    pub restart_limit: u32            // default 5
    pub last_seq: u64
    pub pending_calls: Vec<PendingCall>
    pub last_error: Option<str>
}

@derive(std.Json)
pub struct PendingCall {
    pub call_id: str
    pub tool: str
    pub args_json: str
    pub replay: ReplayPolicy
    pub started: bool
    pub finished: bool
}
```

### 3.3 Durabilidad vs velocidad: formato de almacenamiento

**Decisión**: **Append-only JSONL por sesión** (`<state_dir>/sessions/<id>.jsonl`) + índice ligero `sessions.index.jsonl`, abstraído tras `service Storage`. Descartamos SQLite (`pkg/sql.sqlite` / `bsqlite`) como backend por defecto en v1.

**Defensa**:
1. En `/mnt/hdd` (disco rotacional) los appends secuenciales son órdenes de magnitud más rápidos que escrituras aleatorias de páginas B-tree + WAL checkpoints de SQLite.
2. Mantiene `hemo.core` libre de dependencias de DB pre-alpha, permite recuperación ante crash en ~40 LOC (si la última línea es JSON truncado, se trunca al último `\n` válido al abrir) y hace toda sesión inspeccionable con `jq`/`grep`.
3. **Cero I/O de disco durante el streaming de tokens**: el almacenamiento solo recibe escrituras en límites durables (`TurnSubmitted`, `AssistantMessage`, `ToolStarted` de tools `.UnsafeOnce`, `ToolFinished`, `Checkpoint`, `CompactionBoundary`) —entre 2 y 6 escrituras por turno.
4. `DurabilityMode` configurable: `.StepSync` (default: `fdatasync` en límites durables; **VERIFICAR** si `std.sys.Fs` expone `sync_data` o si requiere `extern service` de 1 símbolo en `pkg/storage`) y `.Buffered` (sin `fsync`, para benchmarks o `--no-persist`).
5. `service Storage` mantiene la puerta abierta a enchufar `SqliteStorage` sobre `bsqlite` en una fase posterior si se requiere búsqueda SQL sobre miles de sesiones.

### 3.4 Interfaces `Provider` y `Storage` (firmas idiomáticas en Blood)

```blood
@derive(std.Json)
pub struct ModelRequest {
    pub provider: str
    pub model: str
    pub system_blocks: Vec<PromptBlock>
    pub messages: Vec<WireMessage>
    pub tools: Vec<ToolSchema>
    pub max_tokens: Option<u32>
    pub temperature: Option<f64>
}

pub enum ModelEvent {
    TextDelta(str)
    ReasoningDelta(str)
    ToolCallStart { index: u32, id: str, name: str }
    ToolCallArgsDelta { index: u32, json_chunk: str }
    Usage(Usage)
    Finish(FinishReason)
    Error(ProviderError)
}

// VERIFICAR sintaxis exacta de declaración de `service` genérico/no-genérico con
// std.sync.Sink en Blood v0.0.22; si `service` no acepta `Sink<T>`, pasar un
// `Channel<ModelEvent>` o exponer pull (`open_stream` -> `StreamId` + `next_event`).
pub service ModelProvider {
    fn stream(
        req: ModelRequest,
        cancel: CancelToken,
        sink: std.sync.Sink<ModelEvent>,
    ) -> () fails { ProviderError }
}

pub service Storage {
    fn append(session_id: str, ev: TranscriptEvent, sync: bool) -> u64 fails { StorageError }
    fn load(session_id: str) -> Vec<TranscriptEvent> fails { StorageError }
    fn list_sessions() -> Vec<SessionSummary> fails { StorageError }
}
```

**Proveedores y TLS**:
- Primera integración: **OpenAI-compatible `POST /v1/chat/completions`** (`stream: true`, `stream_options.include_usage: true`), cubriendo `https://opencode.ai/zen/go/v1` y Ollama/vLLM locales en HTTP plano.
- **Decisión de transporte**: aislar la red tras un `service HttpStream` interno a `pkg/provider`, con **`pkg/http` + `pkg/http.tls`** como implementación por defecto (binario 100 % nativo, keep-alive, streaming sin copias al estilo `examples/llm-gateway`). Declaramos explícitamente el riesgo de `pkg/tls` pre-alpha no auditado: si Fase 0 detecta fallo real contra `opencode.ai` o el usuario exige TLS auditado en producción, se activa un `layer CurlFfiHttpStream` (FFI mínimo a `libcurl` del sistema) sin tocar una sola línea del parser SSE ni del core.
- Anthropic y Google se conectan después como nuevos adaptadores detrás de `ProviderRouter` (que implementa `service ModelProvider` enrutando por `req.provider`).

### 3.5 Configuración

Cargada con `pkg/config` (`TOML` + `.env`, que mantiene secretos fuera de errores). Precedencia: CLI flags > env (`HEMO_*`) > `.hemo/config.toml` (proyecto) > `~/.config/hemo/config.toml` (usuario) > defaults.

```toml
[model]
provider = "opencode"
id = "minimax-m2.5"          # ejemplo
base_url = "https://opencode.ai/zen/go/v1"
api_key_env = "OPENCODE_API_KEY"
timeout_idle_ms = 60000

[durability]
mode = "step_sync"           # step_sync | buffered | memory
restart_limit = 5
retry_max = 3
retry_base_ms = 400
compaction_trigger_ratio = 0.80

[permissions]
default = "ask"              # allow | ask | deny
allow = ["read(*)", "glob(*)", "grep(*)"]
deny = ["bash(*rm -rf /*)"]

[tui]
fps_cap = 60
stream_coalesce_ms = 12
```

---

## 4. Contrato de plugins

### 4.1 Evaluación y arquitectura en 3 niveles (+ 1 descartado)

| Nivel | Mecanismo | Latencia dispatch | Hot-install | Aislamiento | Veredicto |
|---|---|---|---|---|---|
| **Nivel 1 — Declarativo** | TOML + Markdown (`sections`, `command tools`, `hooks`) | ~1–2 ms (solo si ejecuta comando) | Sí (sin rebuild) | Subproceso con `env` filtrado | **En v1 (Fase 2)** — maleabilidad inmediata para humanos y agentes |
| **Nivel 2 — Proceso** | Cliente **MCP stdio** (JSON-RPC 2.0 NDJSON) | ~0.2–0.4 ms (proceso residente) | Sí (cualquier lenguaje) | Proceso separado + crash restart | **En v1 (Fase 5)** — interoperabilidad con todo el ecosistema MCP |
| **Nivel 3 — Estático Blood** | Paquete `.Path` / `.Git` en `workspace.blood` | < 5 µs (llamada directa) | No (requiere `blood build`) | Verificado en compilación vía `caps`/`grants` | **En v1 (Fase 2)** — máxima velocidad y herramientas nativas (`stdtools`) |
| **Nivel X — `--emit dylib`** | Hot-reload nativo (`--export-rt`) | < 5 µs | Parcial (`--dev`) | Ninguno (mismo espacio de direcciones, sin `caps` por dylib) | **Descartado del camino crítico** — solo documentado para `--dev --state-type`, sin ABI estable pre-1.0 |

**Nota explícita sobre MCP**: `pkg/mcp` y `pkg/mcp/stdio` de Blood son **solo servidor**. `hemo.plugins` implementará el **cliente MCP stdio** (~500 LOC) usando `std.sys.Process.spawn_io` y `pkg/jsonrpc` (o un framer NDJSON propio de ~250 LOC si Fase 0 muestra que `pkg/jsonrpc` `early` está incompleto). Negociará protocolo `2025-11-25` (handshake estándar universal hoy) y soportará detección opcional de `2026-07-28` (`server/discover`). Además, los plugins de proceso en Blood podrán escribirse trivialmente reutilizando el `pkg/mcp` oficial como servidor.

### 4.2 Contrato unificado

Todos los niveles compilan/cargan hacia las mismas estructuras de registro en `hemo.core`:

```blood
@derive(std.Json)
pub struct PluginDescriptor {
    pub name: str                     // ej. "std", "git", "github-mcp"
    pub version: str
    pub level: PluginLevel            // Static | Declarative | McpStdio
    pub sections: Vec<SectionSpec>    // { id, priority, stable, content_or_source }
    pub tools: Vec<ToolSpec>          // { name, description, input_schema_json, replay, origin }
    pub hooks: Vec<HookSpec>          // { event: HookEvent, priority, origin }
}

pub enum HookEvent { PreModel, PostModel, PreTool, PostTool, OnTurnEnd, OnCompact }
pub enum HookDecision { Continue, ModifyArgs(str), Deny(str) }

pub enum ToolOrigin {
    Static(u32)                       // índice resuelto al arrancar en el dispatcher estático
    Command(CommandToolSpec)          // argv, timeout_ms, pass_env, stdin_mode
    Mcp { server: str, remote_name: str }
}
```

### 4.3 Descubrimiento, colisiones, permisos y durabilidad

- **Descubrimiento**:
  1. Estáticos (Nivel 3): registrados en `app/cli/registry.blood` en compilación (archivo pequeño y editable; añadir un plugin `.Git` = `blood pkg add` + 1 línea de registro).
  2. Declarativos (Nivel 1) y MCP (Nivel 2): descubiertos en `~/.config/hemo/plugins/*.toml` y `.hemo/plugins/*.toml` (además de skills `.md` en `.hemo/skills/*.md`). El proyecto local puede añadir plugins pero **nunca elevar permisos** sin aprobación explícita del usuario.
- **Nombres y colisiones**:
  - Identificador canónico: `<plugin>.<tool>` (ej. `std.read`, `mcp_gh.create_issue`).
  - Solo el plugin `std` (o overrides explícitos en `config.toml` `[tools.aliases]`) expone nombres cortos sin prefijo (`read`, `write`, `edit`, `glob`, `grep`, `bash`).
  - **Cualquier colisión de nombre al registrar falla en el arranque** (error claro con ambos orígenes; jamás sobrescritura silenciosa).
- **Permisos (`caps`)**:
  - Nivel 3: doble barrera — `caps`/`grants` estáticos de Blood + `PermissionPolicy` en runtime.
  - Niveles 1 y 2: subprocesos arrancados con `env` limpio (solo `PATH`, `HOME` y variables en `pass_env` explícito; **nunca heredan API keys** del harness) + evaluación de `PermissionPolicy` (`allow`/`ask`/`deny`) antes de cada invocación.
- **Durabilidad (`replay_policy`)**:
  - Nivel 3: obligatorio declararlo explícito (`read`/`glob`/`grep` = `.Safe`; `write`/`edit`/`bash` = `.UnsafeOnce`).
  - Nivel 1: defecto `.UnsafeOnce`; solo pasa a `.Safe` si el autor lo declara en el TOML.
  - Nivel 2 (MCP): defecto `.UnsafeOnce`; solo pasa a `.Safe` si `Tool.Annotations.readOnlyHint == true` y `idempotentHint == true` (o override explícito del usuario en config). Si un crash interrumpe una tool `.UnsafeOnce`, `resume()` nunca la re-ejecuta: inyecta `ToolFinished { status: .Interrupted, is_error: true }` para que el modelo inspeccione el estado antes de reintentar.

---

## 5. Layout del workspace y tamaño objetivo por paquete

Ubicación: `/mnt/hdd/work/hemo` (con toolchain en `/mnt/hdd/toolchains/blood-0.0.22` y `BLOOD_PKG_CACHE=/mnt/hdd/cache/blood-pkgs`).

```text
/mnt/hdd/work/hemo/
├── workspace.blood            # members, grants transitivos, toolchain: "0.0.22"
├── package.lock
├── pkg/
│   ├── core/                  # hemo.core
│   ├── storage/               # hemo.storage
│   ├── provider/              # hemo.provider
│   ├── plugins/               # hemo.plugins
│   ├── stdtools/              # hemo.stdtools (plugin Nivel 3 por defecto)
│   └── tui/                   # hemo.tui
├── app/
│   └── cli/                   # hemo (binario único)
└── bench/                     # hemo.bench (no entra en el binario release)
```

**Regla estricta de seguridad en Blood**: todo paquete del workspace declara `caps` explícito (en Blood, omitir `caps` concede todas las capacidades del host).

| Miembro | LOC objetivo | `caps` propios | Paquetes oficiales `.Blood` | Responsabilidad |
|---|---:|---|---|---|
| `pkg/core` | ~2.400 | `[]` | `schedule` | Loop, sesión, transcript, fork, checkpoints, `resume`, compaction, registry, permisos |
| `pkg/storage` | ~900 | `[.Fs]` | *(solo `std`)* | `JsonlStorage` (append + crash truncate + session lock) y `MemStorage` |
| `pkg/provider` | ~1.400 | `[.Net, .Fs, .Clock, .Random, .Scheduler]` | `http`, `http.tls` | `ProviderRouter`, OpenAI-compat, parser SSE zero-copy, capa `HttpStream` |
| `pkg/plugins` | ~1.800 | `[.Fs, .Process, .Env, .Clock, .Stdio]` | `toml`, `config`, `jsonrpc` *(o framer propio)* | Loader Nivel 1 (TOML/MD), `CmdRunner`, hooks externos, cliente MCP stdio Nivel 2 |
| `pkg/stdtools` | ~1.200 | `[.Fs, .Process, .Env]` | `walk`, `regex`, `diff` | Plugin Nivel 3: `read`, `write`, `edit` (patch unificado), `glob`, `grep`, `bash` |
| `pkg/tui` | ~1.800 | `[.Env]` (`allow_ffi: true`) | `tui`, `terminal`, `fuzzy` | `View<Msg>`, `VList`, input multilínea, paleta, modal de aprobación, `TestApp` |
| `app/cli` | ~900 | `[.Fs, .Net, .Process, .Env, .Stdio, .Tty, .Clock, .Random, .Scheduler]` (`ffi: Ffi {}`) | `log` *(opcional)* | Entrypoint `hemo.main`, wiring `provide`, subcomandos, `rpc --stdio` |
| `bench/` | ~500 | `[.Fs, .Net, .Clock, .Stdio, .Scheduler]` | `http`, `tui` | Mock SSE loopback, micro/macro benchmarks, fixtures de sesión |
| **Total producción** | **~10.400** | — | 9–10 pkgs oficiales | Menor que Pi Durable (~15k LOC TS) y 100 % nativo |

`workspace.blood` concentrará todos los `grants` transitivos requeridos por `tui` (`via: ["tui", "terminal"]`, `allow_ffi: true`) y `http` (`schedule`, `tls`, `tls.io`).

---

## 6. Estrategia de rendimiento con presupuestos numéricos

### Presupuestos (binario `--release` x86_64-v3, Clang 23, medido en esta máquina)

| Métrica | Presupuesto v1 | Stretch | Cómo se mide (reproducible) |
|---|---:|---:|---|
| Arranque en frío (`hemo --version` / `--help`) | **< 5 ms** | < 2 ms | `hyperfine --warmup 5 './hemo --version'` |
| Latencia TTFT añadida por el harness (1.er byte SSE → evento listo) | **< 0.5 ms** (p99 < 1.5 ms) | < 0.2 ms | `hemo-bench sse-ttft` contra mock HTTP loopback en el mismo host |
| Throughput parser SSE + JSON delta | **> 500k tok/s** | > 1M tok/s | `blood bench -k sse_parse` sobre fixture de 100k chunks OpenAI SSE grabados |
| Frame time TUI con stream activo (120x40, 10k líneas en `VList`) | **< 1.0 ms** p99 | < 0.4 ms | `blood bench -k tui_frame` + `tui.TestApp` + `std.perf.now_ns()` |
| Heap allocs por frame TUI caliente (sin crecimiento de buffer) | **0 allocs** | 0 | Test con `@budget(max_heap_allocs: 0)` tras warm-up de 2 frames |
| Coste dispatch tool Nivel 3 (noop) / Nivel 2 (MCP warm) / Nivel 1 (`/bin/true`) | **< 5 µs / < 0.4 ms / < 2.5 ms** | < 1 µs / < 0.2 ms / < 1.5 ms | `blood bench -k tool_dispatch` |
| RSS en reposo (TUI abierta, sesión vacía) | **< 15 MB** | < 10 MB | `/usr/bin/time -v` / `/proc/$PID/status` (`VmRSS`) |
| Tamaño binario `--release` stripped | **< 12 MB** | < 7 MB | `strip target/hemo && stat -c%s target/hemo` |

### Decisiones de diseño que compran cada número

- **Sin GC ni runtime embebido**: `buf<T>` y `str` de 24 bytes sin refcount (strings ≤ 23 B inline) + compilación nativa `-O3` compran el arranque < 5 ms y RSS < 15 MB.
- **Parser SSE incremental zero-copy**: lee chunks de socket en un `Bytes` reutilizado (`.clear()`), escanea líneas `data: ` por offset de byte sin `split`/`Vec<str>`, y extrae `choices[0].delta.{content,tool_calls}` con `std.json.Cursor` (sin decodificar a un objeto genérico ni alocar árbol JSON por token).
- **Arenas por turno y reutilización de buffers**: `provide { std.mem.Arena }` para el armado del request JSON y para parsing transitorio; buffers de salida y scratch reutilizados entre frames/turnos.
- **Escritura desacoplada del streaming**: cero syscalls de disco por token; persistencia solo en límites de paso, evitando bloqueos del HDD en el camino caliente.
- **Coalescing de eventos hacia TUI**: el worker acumula deltas de texto en memoria y despierta `terminal.WakeChannel` como máximo cada `stream_coalesce_ms` (12 ms) o al cambiar de fase; la TUI usa `tui.VList` (Fenwick tree O(log N)) y render diferencial de `pkg/terminal`.
- **Concurrencia estructurada**: cuando el modelo emite múltiples `tool_calls` en un mismo turno, las marcadas `.Safe` (y aprobadas) se ejecutan en paralelo con `scope`/`fork`; las `.UnsafeOnce` se serializan por defecto para evitar condiciones de carrera sobre el repo.
- **Verificación de memoria**: `blood profile bench.main --alloc --heap-live` integrado en la Fase 6 como puerta de cierre.

---

## 7. CLI y TUI

### 7.1 Subcomandos CLI

Nota de Blood: `std.os.args()[0]` es el primer argumento real (no el nombre del binario).

| Comando | Uso y comportamiento |
|---|---|
| `hemo` / `hemo -c` / `hemo -r <id>` | Abre la TUI (nueva sesión, última sesión del `cwd` o sesión específica; si tenía tarea abierta, ejecuta `resume`). |
| `hemo run -p "<prompt>"` | Modo no interactivo (también lee stdin si `-p` se omite y hay pipe). Flags: `--format text\|json\|jsonl`, `--session <id>`, `--fork <id>@<seq>`, `--model <p/m>`, `--request-id <id>`, `--no-persist`, `--approve safe\|all\|none`. |
| `hemo resume [id]` | Reanuda una sesión interrumpida; sin `id`, lista sesiones con checkpoints abiertos. |
| `hemo sessions [list\|show\|fork\|export\|prune]` | Inspección, bifurcación manual (`fork <id>@<seq>`) y limpieza de transcripciones. |
| `hemo plugins [list\|check\|test <name>]` | Lista plugins de los 3 niveles, valida schemas/colisiones/permisos y prueba handshake MCP o command tool. |
| `hemo rpc --stdio` | Modo headless JSON-RPC 2.0 sobre NDJSON/stdio para editores u orquestadores: `session.open`, `session.submit`, `session.steer`, `session.abort`, `session.fork`, `session.state` + notificaciones en streaming. |
| `hemo --version` / `hemo --help` | Salida inmediata sin cargar plugins ni storage (ruta ultra-rápida < 5 ms). |

### 7.2 Pantallas y componentes TUI (`pkg/tui`)

Hilo principal: `tui.run` (posee `terminal.HostSys` y `TermWakeCtlSys`). Hilo(s) worker dentro de `scope`/`fork`: corren el loop de `hemo.core`, envían `UiUpdate` por `std.sync.Channel` y llaman `waker.wake()`.

1. **Pantalla de bienvenida mínima** (sesión vacía): cabecera de 1 línea (`hemo` + modelo + `cwd`), recuento discreto de plugins activos y 3 atajos (`Ctrl+P` paleta · `Enter` enviar · `Ctrl+C` salir), con foco inmediato en el compositor.
2. **Vista de conversación**:
   - **Barra de estado superior** (`tui.kit.status_bar`): modelo, sesión (y ancestro si es fork), tokens `in/out/cache`, estado (`idle` / `streaming` + `tui.kit.spinner_glyph` / `running tool`), modo de permisos.
   - **Transcripción virtualizada** (`tui.VList` dentro de `v.scroll`):
     - Respuestas en streaming actualizan solo la altura del último ítem (`VList.set_height`) respetando `is_following_tail()` (si el usuario sube el scroll, no le robamos la posición).
     - **Bloques de tool colapsables**: línea compacta `▸ bash · git status · 14ms · ok` expandible con `Enter`/click o `Ctrl+O`.
     - **Sanitización obligatoria**: todo texto de modelo o stdout de herramientas pasa por `v.text_untrusted` / `terminal.has_term_hazard` + `terminal.sanitize` para bloquear inyección de secuencias ANSI.
   - **Compositor multilínea** (base fija, 1–8 líneas auto-ajustables): construido sobre `tui.TextInputState` / `ui.doc.Document` (**VERIFICAR** en Fase 0 si `TextInputState` ya soporta multilínea o si se envuelve `ui.doc.Document` directamente). `Enter` envía, `Shift+Enter`/`Alt+Enter` salta línea; si el agente está ocupado, enviar encola un **`steer`** (badge visible `steer queued`) y `Esc` dispara `abort`.
3. **Overlays (`tui.kit.modal` / `confirm_dialog`) y `toast`**:
   - **Paleta de comandos** (`Ctrl+P` o `/`): `tui.CommandSpec` + `pkg/fuzzy` (`/model`, `/fork`, `/compact`, `/plugins`, `/sessions`, `/permissions`, `/resume`, `/quit`).
   - **Modal de aprobación**: nombre canónico de herramienta, `replay_policy`, argumentos sanitizados, acciones `[A]probar una vez`, `[S]esión`, `[D]enegar`.
   - **Toasts** (`tui.kit.toast`): avisos de reintento, compactación ejecutada o recuperación de crash.

### 7.3 Cobertura headless (sin terminal)

Usando `tui.TestApp<Msg>` dentro de `blood test` se prueban sin PTY:
- Render inicial de bienvenida y layout en tamaños `40x12`, `80x24`, `160x50`.
- Flujo completo de streaming (inyección sintética de deltas + `VList` tail-follow vs scroll manual).
- Colapso/expansión de tool output, filtrado fuzzy de paleta de comandos, foco atrapado en modal de aprobación.
- Invariantes automáticos con `tui.lint_layout`, `tui.audit_frame`, `tui.audit_focus`, snapshots `tui.golden_diff` y presupuesto `@budget(max_heap_allocs: 0)` en frame caliente.

---

## 8. Fases 0..6 con criterios de aceptación

### Fase 0 — Spike de verificación y toolchain (0.5 sesión)
**Objetivo**: eliminar todos los *unknowns* críticos de Blood `v0.0.22` antes de escribir arquitectura real.
- Instalar Blood `v0.0.22` + `std-store` en `/mnt/hdd/toolchains/blood-0.0.22`; exportar `PATH` y `BLOOD_PKG_CACHE=/mnt/hdd/cache/blood-pkgs`.
- Crear `/mnt/hdd/work/hemo` con `workspace.blood` mínimo (2 miembros `.Path`) y añadir `tui`, `http`, `http.tls`, `schedule`, `toml`, `config`, `jsonrpc`.
- Compilar y correr: (a) ejemplo mínimo `pkg/tui` con Clang 23.1.5 + `TestApp`, (b) petición HTTPS streaming real contra `https://opencode.ai/zen/go/v1` (o endpoint de prueba) con `pkg/http.tls`, (c) inspección de APIs de `std.sys.Fs` (`fsync`), `std.sys.Process.spawn_io`, `tui.TextInputState` (multilínea) y cancelación de stream HTTP.
- **Verificación**:
  ```sh
  blood --version && blood check && blood test && blood build app.main -o /tmp/spike-hemo
  ```
- **Aceptación**: binario compila y enlaza con Clang 23, `TestApp` pasa en headless, y queda documentada la decisión de transporte TLS (nativo `http.tls` vs Plan B `libcurl` FFI) y los 4 puntos **VERIFICAR**.

### Fase 1 — Vertical slice: "Hola mundo que habla con el modelo" (1 sesión de agente)
**Objetivo**: primer binario útil de extremo a extremo.
- Implementar `hemo.core` mínimo (sesión en memoria, ensamblador de mensajes, loop de 1 turno sin tools), `hemo.provider` (OpenAI-compat + parser SSE incremental con `std.json.Cursor`) y `app/cli` (`hemo --version`, `hemo run -p "..." --format text|jsonl`).
- **Verificación**:
  ```sh
  blood test pkg/core pkg/provider && blood check && blood lint && blood build --release hemo.main -o target/hemo
  ./target/hemo run -p "Responde solo OK" --model opencode/<modelo>
  ```
- **Aceptación**: tests pasan sobre SSE grabado sin red; binario real hace streaming de tokens en vivo contra el endpoint OpenAI-compatible y Ollama local.

### Fase 2 — Tool loop + Plugins Nivel 3 (`stdtools`) y Nivel 1 (Declarativos) + Permisos (1–2 sesiones)
**Objetivo**: coding agent real con herramientas nativas y extensibilidad declarativa.
- Implementar `ToolDispatcher`, `PluginRegistry` (resolución de nombres y rechazo de colisiones), `PermissionPolicy`, ejecución paralela de tools `.Safe` con `scope`/`fork`, y reintentos de proveedor con `pkg/schedule`.
- Implementar `pkg/stdtools` (`read`, `write`, `edit`, `glob`, `grep`, `bash`) y `pkg/plugins` Nivel 1 (carga TOML/Markdown: sections, command tools con `env` filtrado, hooks `PreTool`/`PostTool`).
- **Verificación**:
  ```sh
  blood test pkg/core pkg/stdtools pkg/plugins && blood check && blood lint
  ./target/hemo run -p "Lee workspace.blood y resume los miembros" --approve safe
  ```
- **Aceptación**: el agente encadena múltiples tool calls, un plugin declarativo TOML de prueba añade una tool y un hook bloqueante que se verifican en tests sin recompilar.

### Fase 3 — Durabilidad Pi-style (`JsonlStorage`, checkpoints, `resume`, `fork`, `steer`, compactación) (1–2 sesiones)
**Objetivo**: resiliencia ante crashes sin penalizar el streaming.
- Implementar `pkg/storage` (`JsonlStorage` + truncado de línea incompleta + session lock + `MemStorage`), `TaskCheckpoint`, `request_id` *exactly-once*, `restart_limit`, `fork` O(1), `steer` inbox, compactación con `CompactionBoundary` y subcomandos `hemo resume` / `hemo sessions`.
- Tests deterministas de crash injection (`MemStorage` + `pkg/verify` property tests) simulando muerte en cada `TaskPhase` y validando que `.Safe` re-ejecuta y `.UnsafeOnce` emite `.Interrupted`.
- **Verificación**:
  ```sh
  blood test pkg/storage pkg/core --seeds 0:50 && blood check && blood lint
  ```
- **Aceptación**: matar `hemo run` con `SIGKILL` a mitad de una tool y ejecutar `hemo resume <id>` recupera exactamente el turno sin duplicar herramientas `.UnsafeOnce`; `fork` crea sesión hija en < 1 ms sin copiar el log padre.

### Fase 4 — TUI completa (`pkg/tui`) y modo `rpc --stdio` (2 sesiones)
**Objetivo**: experiencia interactiva de pantalla completa y control programático.
- Implementar `pkg/tui` (`hemo.tui`): pantalla bienvenida, barra de estado, `VList` virtualizado con tool blocks colapsables, sanitización de texto untrusted, compositor multilínea, paleta fuzzy (`Ctrl+P`), modal de aprobación, `steer` en vivo y `Esc` abort.
- Implementar `hemo rpc --stdio` sobre NDJSON/JSON-RPC para driving headless.
- **Verificación**:
  ```sh
  blood test pkg/tui app/cli && blood check && blood lint && blood build --release hemo.main -o target/hemo
  ```
- **Aceptación**: toda la suite `TestApp` (layout, focus, golden diffs, `@budget(max_heap_allocs: 0)` en frame caliente) pasa sin terminal; prueba manual en TTY real confirma streaming fluido, resize limpio y aprobación interactiva.

### Fase 5 — Plugins Nivel 2: Cliente MCP stdio (1–2 sesiones)
**Objetivo**: conectar cualquier servidor MCP externo al contrato unificado de plugins.
- Implementar cliente MCP stdio en `pkg/plugins` (`2025-11-25` + detección opcional `2026-07-28`): spawn supervisado, filtrado de `env`, `tools/list`, `tools/call`, `prompts/list`/`get` (como secciones), `notifications/progress` (hacia UI), `notifications/cancelled` (al abortar) y mapeo de `annotations` → `ReplayPolicy`.
- Añadir un servidor MCP de prueba en Blood (usando el `pkg/mcp` oficial) como test E2E dentro de `test_deps`.
- **Verificación**:
  ```sh
  blood test pkg/plugins && ./target/hemo plugins check && ./target/hemo plugins test echo-mcp
  ```
- **Aceptación**: `hemo` descubre y ejecuta tools de un servidor MCP externo en vivo, sobrevive a un crash del servidor MCP reiniciándolo con límite de reintentos y propaga cancelaciones en < 50 ms.

### Fase 6 — Benchmarks, profiling y cierre v1 (1 sesión)
**Objetivo**: demostrar con números reproducibles todos los presupuestos de la sección 6.
- Construir `bench/` (mock SSE loopback + fixtures grabados + script `bench/run.sh`).
- Medir y optimizar hot paths con `blood bench`, `blood profile --alloc --heap-live`, `hyperfine` y `/usr/bin/time -v`; documentar resultados en `BENCHMARKS.md` y guía de creación de plugins en `PLUGINS.md`.
- **Verificación**:
  ```sh
  ./bench/run.sh && blood check && blood lint && blood test --release
  ```
- **Aceptación**: los 7 presupuestos numéricos se cumplen (o cualquier desviación queda documentada con cuello de botella medido en perfilador).

---

## 9. Riesgos, unknowns a verificar ANTES de codificar y qué queda fuera

### Riesgos y puntos **VERIFICAR** (todos se resuelven en Fase 0)

1. **`pkg/http.tls` pre-alpha contra endpoints HTTPS reales** (**Riesgo Alto**): `pkg/tls` no está auditado y puede fallar handshake TLS 1.3/ALPN/SNI/certificados contra `https://opencode.ai/zen/go/v1`. *Mitigación*: aislar tras `service HttpStream` y tener listo `layer CurlFfiHttpStream` (FFI a `libcurl` del sistema).
2. **Compatibilidad Clang 23.1.5 + Blood `v0.0.22`** (**VERIFICAR**): Blood exige Clang 16+, pero Clang 23 es muy reciente y podría endurecer diagnostics/flags al enlazar `pkg/tui` o `pkg/http`. *Mitigación*: probar enlace completo en Fase 0; fallback `BLOOD_CC` si hace falta ajustar flags.
3. **Cancelación de stream HTTP en vuelo** (**VERIFICAR**): comprobar si `pkg/http` permite cerrar/abortar una conexión streaming activa desde otro hilo o mediante poll con timeout corto para que `Esc` / `abort` responda en < 50 ms.
4. **Input multilínea en `pkg/tui`** (**VERIFICAR**): confirmar si `tui.TextInputState` ya soporta saltos de línea o es single-line; si es single-line, construir un widget `MultilineComposer` (~150 LOC) directamente sobre `ui.doc.Document` (que ya viene como dependencia de `pkg/tui`).
5. **Durabilidad `fsync`/`fdatasync` en `std.sys.Fs`** (**VERIFICAR**): confirmar si `std.sys.Fs` expone `sync`/`sync_data` o `OpenHow` con `O_DSYNC`. Si no, exponer 1 símbolo `fdatasync` vía `extern service` acotado únicamente a `pkg/storage`.
6. **Concurrencia de pipes en `std.sys.Process.spawn_io`** (**VERIFICAR**): verificar lectura simultánea de stdout + stderr sin deadlock de pipe lleno (clave para `bash` y servidores MCP).
7. **Madurez de `pkg/jsonrpc` (`early`)** (**VERIFICAR**): comprobar si su capa cliente es usable o conviene escribir un framer NDJSON/JSON-RPC 2.0 propio (~250 LOC sobre `std.json`).
8. **Sintaxis de `service` y workspace `caps`/`grants`** (**VERIFICAR**): confirmar exactamente cómo `blood new --workspace` propaga `allow_ffi: true` transitivo para `pkg/tui` y las reglas de parámetros `linear` (`Sink`/`Channel`) en firmas de `service`.
9. **Almacenamiento en disco raíz lleno**: asegurar que `.blood/store`, `BLOOD_PKG_CACHE`, el toolchain y `target/` vivan todos bajo `/mnt/hdd` para no llenar el SSD raíz.
10. **Volatilidad pre-alpha de Blood**: sin back-compat antes de 1.0; mitigar fijando `toolchain: "0.0.22"` en `workspace.blood` y commiteando `package.lock`.

### Qué NO hacemos (fuera de alcance a propósito)

- **Hot-reload `--emit dylib`**: ABI inestable, solo orientado a `--dev`, sin aislamiento de `caps`.
- **Motor de scripting embebido (`pkg/lua`, JS, Wasm plugins)**: añade peso, superficie de bugs y complejidad cuando TOML + MCP + paquetes Blood cubren 100 % del espectro.
- **SQLite (`bsqlite`) en el camino crítico**: innecesario para un log append-only y penaliza en HDD; queda enchufable después tras `service Storage`.
- **Multiplayer en red / ejecución remota SSH / multi-host**: dejamos `ExecEnv` y `hemo rpc --stdio` preparados para construirlo encima sin ensuciar v1.
- **Proveedores Anthropic/Google en v1**: la interfaz `ProviderRouter` los soporta desde el día 1, pero v1 cierra primero OpenAI-compatible a máxima calidad.
- **GUI desktop (`pkg/ui`)**: fuera de alcance; `pkg/tui` no arrastra `pkg/ui` ni dependencias GPU.
- **Resaltado sintáctico pesado (`tree_sitter` / `md`) en Fase 1–4**: se evalúa solo tras medir que mantiene el presupuesto de < 1 ms/frame.

---

## 10. Preguntas concretas para el dueño (máximo 5)

1. **TLS no auditado vs FFI del sistema**: `pkg/tls` en Blood `v0.0.22` está marcado oficialmente como pre-alpha no auditado. ¿Aceptas usarlo contra `opencode.ai` durante v0.x (binario 100 % puro Blood sin deps C externas) o prefieres enlazar `libcurl`/OpenSSL del sistema vía FFI desde la Fase 1?
2. **Política de permisos por defecto**: En la TUI interactiva, ¿prefieres que lectura (`read`/`glob`/`grep`) sea auto-aprobada y escritura/shell (`write`/`edit`/`bash`) pida confirmación con opción "aprobar en esta sesión", o un modo permisivo dentro del `cwd`? En `hemo run -p` no interactivo, ¿confirmas política *fail-closed* (`deny` salvo `--approve`)?
3. **Checkpoint a mitad de streaming de texto**: El plan hace checkpoint en cada límite de paso (submit, respuesta completa, inicio/fin de cada tool) para garantizar 0 I/O durante el streaming. ¿Te basta así (si crashea a mitad de respuesta, `resume` re-pide ese turno al modelo) o quieres además persistencia periódica del texto parcial cada N segundos?
4. **Concurrencia de sesiones en v1**: ¿Basta 1 conversación activa por instancia de TUI/CLI (con `fork`, cambio rápido de sesión y múltiples terminales independientes) o necesitas desde v1 un daemon / TUI con pestañas corriendo N agentes en paralelo dentro del mismo proceso?
5. **Política de versión de Blood**: Como Blood no tiene back-compat antes de 1.0, ¿congelamos `toolchain = "0.0.22"` hasta terminar la Fase 6 o actualizamos oportunamente si una nueva versión arregla bugs de `pkg/tui` / `pkg/http`?
