# Propuesta: harness agéntico en Blood (inspirado en Pi Durable)

Necesito que actúes como arquitecto. **Tu tarea es producir el PLAN de ingeniería (no implementar nada todavía).** Yo lo reviso, lo explico al dueño y luego lo ejecuto con agentes. Responde en español neutro (tú), en Markdown, denso y concreto.

## 1. Lo que quiere el dueño

Un **harness de agentes** (loop de LLM + herramientas, tipo coding agent) con estas prioridades, en este orden:

1. **Velocidad máxima**: "el harness más rápido". Binario nativo, arranque instantáneo, latencia mínima por token y por frame de TUI, cero overhead innecesario.
2. **Mínimo y maleable**: núcleo pequeño y legible; todo lo demás se construye encima como **plugins**; cualquiera (o un agente) puede modificarlo.
3. **CLI con TUI**: versión de línea de comandos con TUI de pantalla completa (streaming de la respuesta, salida de herramientas, input multilínea, paleta de comandos).
4. **Lenguaje: Blood** (https://github.com/anomalyco/blood, https://blood-lang.org), versión v0.0.22 (pre-alpha).

Inspiración declarada: **Pi Durable** (Earendil, https://earendil.com/posts/pi-durable/). Ver apéndice A con su modelo conceptual.

## 2. Hechos verificados que debes dar por ciertos (no los re-verifiques; si algo no cuadra, márcalo como duda)

### Blood v0.0.22 (pre-alpha, sin back-compat antes de 1.0)
- Compilador + `std-store` precompilados en tarballs por plataforma (`linux-x86_64` 132 MB). Instalación a carpeta propia + PATH. Requiere **Clang 16+** (hay Clang 23.1.5). En esta máquina hay que instalarlo bajo `/mnt/hdd` (disco de trabajo; el SSD raíz va justo).
- CLI: `blood new|check|test|lint|build|run|pkg add|map|show|guide|bench|profile|daemon|lsp`. `blood build --emit exe|dylib|cdylib|staticlib|ir`, `--target` incluye `wasm32-unknown`, `wasm32-wasi`, `linux-x64`, `macos-arm64`.
- Modelo de proyecto: `package.blood` (`Package { name, entry, deps, grants, caps, ffi... }`) + `workspace.blood` (`Workspace { members: ["pkg/*"] }`). Dependencias: `.Blood` (paquete oficial en el tag del compilador), `.Path { path }` (miembro del workspace), `.Git { url, tag|branch|rev, path }`. Lockfile `package.lock`. No hay registro central.
- **Capacidades**: `caps` limita acceso del paquete a `.Fs .Net .Process .Env .Stdio .Tty .Clock .Random .Db .Scheduler`; `grants` en el workspace cubren transitivas. C/FFI requiere declarar `ffi` / `allow_ffi`. Lenguaje **zero `unsafe`**, con efectos tipados (`needs { }`, `fails { }`, `provide { }` para tests/servicios), ownership/valor, sin GC. `Shared<T>`/`Channel<T>` con RC atómico, `fork`/`scope` para concurrencia estructurada, `std.tasks`.
- `--emit dylib` existe y se describe como "hot-reload image paired with a native host built with `--export-rt`" (plumbing no documentado a fondo).
- **Paquetes oficiales relevantes ya existentes** (`blood pkg add <name>`):
  - `tui` (TUI completa: `View<Msg>`, `Runtime<Msg>`, `tui.run`, widgets `tui.kit` panel/card/status_bar/tabs/table/modal/toast, `TextInputState`, `VList` virtualizado, `TestApp` headless para tests, render diferencial sobre `pkg/terminal`; `caps: [.Env]`, `allow_ffi` con grant de `terminal`).
  - `terminal` (pantalla, decodificación de input, dibujo, diff, wake channel), `vt`, `pty`, `ansi`.
  - `mcp` y `mcp/stdio` (servidor MCP en Blood puro; protocolos 2025-06-18, 2025-11-25 y 2026-07-28), `jsonrpc`, `http` (cliente/servidor HTTP/1.1 y HTTP/2, SSE, WebSockets), `http.tls`, `tls` (pre-alpha no auditado), `config` (TOML + `.env`), `toml`, `json` (está en std), `kv`, `sql`/`sql.sqlite` (sobre `bsqlite`, SQLite puro en Blood), `bsqlite`, `watch`, `fuzzy`, `regex`, `diff`, `tree_sitter`, `syntax`, `verify` (property tests/model checking), `log`, `otel`, `metrics`.
  - `std`: `std.json` (encode/decode con `@derive(std.Json)`), `std.sys.Process` (`Process.run`, `spawn_io`), `std.sys.Fs`, `std.sys.Stdio`, `std.sync.Channel`, `std.tasks`, `std.time`, `std.Vec/Map/Set`, `std.bytes.Bytes`, etc.
- Hay un ejemplo oficial `examples/llm-gateway`: proxy inverso de streaming de LLM con `pkg/http`, 1.024 streams concurrentes con 4 workers, sin TLS en loopback. Sirve de referencia de streaming HTTP de alto rendimiento en Blood.
- El propio repo trae `skills/blood/SKILL.md` (guía de sintaxis/idiomas y CLI) y `docs/guide/{packages,effects,ffi,ui,concurrency,perf}.md`.

### Pi Durable (modelo a estudiar, no a copiar)
- Un **harness** = almacenamiento + maquinaria para correr N conversaciones en paralelo: transcripciones, inbox de follow-ups/steers, llamadas a modelo, herramientas, reintentos, recuperación ante crash.
- **Todo es una tarea** con checkpoint; al reabrir el storage se continúa desde el último checkpoint. Replay-safety por herramienta (si es segura se re-ejecuta; si no, el modelo se entera de que se interrumpió). `requestId` da entrega exactly-once. `restartLimit` para tareas que crashean en bucle.
- **Extensiones**: bundle con nombre de secciones de system prompt, herramientas, hooks y tareas; el registro las instala; cada conversación selecciona extensiones por nombre. El system prompt se reconstruye desde las secciones antes de cada request (cambios registrados en la transcripción; se envía solo el delta cuando el proveedor lo soporta → caché de prompt intacta).
- Conversaciones: root, `fork` desde cualquier punto sin copiar historia, dueño/ownership, `viewState` + watch para múltiples clientes (multiplayer), steer mientras corre.
- Ejecución: `env` por conversación (cwd, host local o remoto); almacenamiento enchufable (memoria, SQLite, JSONL) con un solo dueño del storage.
- Pi es TypeScript, ~15k LOC el núcleo de Pi Durable; su FAQ dice que portar a Rust/asm sería fácil. Nosotros vamos directo a nativo con Blood.

## 3. Restricciones y decisiones abiertas que TÚ debes cerrar en el plan

1. **Núcleo mínimo**: define exactamente qué entra en el core (loop, sesión/transcript, proveedor(es) de modelo, ejecución de herramientas, permisos/caps, persistencia, TUI) y qué NO. Presupuesta tamaño (LOC objetivo) y dependencias permitidas.
2. **Modelo de plugins** (lo más importante). Evalúa y elige, con justificación y tradeoffs:
   - (a) plugins **estáticos** en Blood: paquetes del workspace / `.Git` que aportan tools/sections/hooks al registro, compilados dentro del binario (máxima velocidad, tipado, pero requiere rebuild);
   - (b) plugins **de proceso** vía MCP stdio o JSON-RPC sobre stdio: cualquier lenguaje, instalables en caliente, aislados por proceso; el harness actúa de cliente MCP (nota: `pkg/mcp` es servidor; habría que escribir el lado cliente o JSON-RPC propio — dilo claro);
   - (c) plugins **declarativos** en TOML/config: secciones de prompt, "command tools" (comando + JSON Schema), hooks a comandos externos, skills en markdown;
   - (d) hot-reload nativo con `--emit dylib` + `--export-rt` (¿es viable? si no hay documentación suficiente, márcalo como experimental y NO lo pongas en el camino crítico).
   Propón una combinación por capas (p. ej. 3 niveles) con un contrato de plugin único y estable que sirva para todas, y cómo se resuelven nombres/colisiones, permisos (caps), y qué pasa con la durabilidad (replay-safety) de cada tipo.
3. **Durabilidad vs velocidad**: qué parte de Pi Durable merece la pena (checkpoint de tareas, resume tras crash, exactly-once, fork, steer, compaction) y con qué coste. Propón formato de almacenamiento (p. ej. append-only JSONL + índice, o SQLite vía `pkg/sql.sqlite`) y el layout de la transcripción. Nada de esto puede añadir latencia perceptible al streaming.
4. **Proveedores de modelo**: asume que la primera integración es **OpenAI-compatible chat/completions con streaming SSE** (p. ej. OpenCode Go en `https://opencode.ai/zen/go/v1`, y también sirve para Ollama local en HTTP plano). Decide si se hace con `pkg/http` + `http.tls` (TLS pre-alpha no auditado: riesgo a declarar) o con un adaptador desacoplado. Deja Anthropic/Google como plugins/adaptadores posteriores. Define la interfaz `Provider` (stream de eventos: delta de texto, tool_call, usage, error, fin) sin traits si Blood no los tiene (mira `docs/guide/effects.md`/`concurrency.md` si lo necesitas).
5. **Velocidad, medible**: define presupuestos y benchmarks reproducibles en esta máquina (arranque en frío `--version`/`--help`; latencia TTFT añadida por el harness sobre un SSE grabado; tokens/s parseados; frame time de la TUI con stream activo; coste de dispatch de herramienta; RSS en reposo; tamaño del binario). Qué decisiones de diseño compran cada número (arenas, buffers reutilizados, cero copias, parseo incremental de SSE, escritura diferida, render diferencial de `pkg/tui`, `fork` para tools paralelas, `--release` -O3).
6. **CLI/TUI**: comandos no interactivos (`run -p`, modo JSON, RPC) + TUI (chat, streaming, tool output colapsable, input multilínea, paleta, aprobaciones). Usa `pkg/tui` (`tui.Runtime`, `tui.kit`, `tui.TestApp` para tests). Pantalla de bienvenida mínima. Qué se puede testear sin terminal.
7. **Fases**: milestones pequeños verificables (cada uno con comando de verificación), de "hola mundo que habla con el modelo" hasta "plugins + TUI + durabilidad + benchmarks". El primer milestone debe caber en una sesión de un agente.
8. **Riesgos y unknowns a verificar ANTES de codificar**: disponibilidad de paquetes (`blood pkg add tui`, `mcp`, `sql`, `http`), si `blood new --workspace` + deps `.Path` funciona fluido, TLS real contra el endpoint, si `pkg/tui` compila con Clang 23, comportamiento del `std-store`, cómo se prueba un binario interactivo. Propón un "spike" corto (instalar toolchain, `blood new`, `blood pkg add tui`, compilar el ejemplo de la TUI, `blood check/test`) como fase 0.
9. **Nombre y ubicación**: proyecto en `/mnt/hdd/work/<nombre>`; propón nombre corto para CLI (p. ej. `hemo`) y estructura `workspace.blood` con miembros (`core`, `providers`, `tui`, `plugins`, `cli`...). Decide qué va en cada miembro y qué paquetes oficiales usa cada uno.

## 4. Formato de salida esperado

Devuelve el plan con estas secciones (puedes añadir lo que falte):
1. Resumen ejecutivo (5–8 líneas).
2. Arquitectura (diagrama ASCII + responsabilidades de cada componente).
3. Modelo de datos: sesión/transcript, tarea, checkpoint, plugin, configuración (campos concretos).
4. Contrato de plugins (los niveles, la interfaz, instalación/descubrimiento, permisos).
5. Layout del workspace y tamaño objetivo por paquete.
6. Estrategia de rendimiento con presupuestos numéricos y cómo medirlos.
7. CLI y TUI: subcomandos y pantallas.
8. Fases 0..N con criterios de aceptación y comandos de verificación.
9. Riesgos, unknowns y qué NO harías / qué dejas fuera a propósito.
10. Preguntas concretas para el dueño (máximo 5, solo si de verdad bloquean).

Sé específico y decidido: elige una opción y defiéndela en una o dos frases; no me des menús de opciones sin recomendación. No escribas código Blood de implementación (fragmentos de firmas o tipos sí valen). Si un hecho de Blood te parece dudoso, márcalo con **VERIFICAR** en vez de inventarlo.

---

## Apéndice A — Pi Durable, resumen operativo

- `Harness.open(storage, { models, registry, env, settings }, context)` → raíz de conversación `harness.root(context, { agent: { model, cwd } })`.
- `harness.submit(input, context)` devuelve recibo al persistir; `wait()` espera el resultado; `prompt()` hace ambos. `requestId` para exactly-once.
- Cada paso de un run es una tarea con checkpoint; `harness.resume()` continúa tareas abiertas tras un crash. `restartLimit` (def. 5).
- `fork` de una conversación en un punto del transcript; `ownership` decide qué alcanza un `abort`.
- `registry.install(extension)` donde `extension = { name, sections, tools, hooks, tasks }`; la conversación guarda solo nombres; el system prompt se re-renderiza por request y se registra el cambio en la transcripción.
- `viewState` + `subscribe` para clientes; `watch`/`watchEvents` para remotos; `whenBusy: "steer"` para colar mensajes en mitad de un run.
- `ToolRegistration { name, description, parameters(schema), replay: "safe"|..., execute }`.
- Compactación de transcript antes de desbordar la ventana de contexto.
- Settings: `retry { maxRetries, baseDelayMs }`, `compaction`, `toolExecution`, `progress.persistWithinMs`, `restartLimit`.
