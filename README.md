# hemo

**Harness agéntico nativo, mínimo y rápido, escrito íntegramente en [Blood](https://github.com/anomalyco/blood).**

`hemo` es un loop de agente con herramientas (read / write / edit / bash), streaming de tokens,
permisos y una TUI de pantalla completa — todo en un único binario nativo (~2.6 MB, sin runtime, sin GC)
inspirado en el modelo de durabilidad y extensiones de [Pi Durable](https://earendil.com/posts/pi-durable/).

```
┌──────────────────────────────────────────────────────────────────────────────┐
│ hemo · deepseek-v4.1-flash · 5c86c780 ·  ⠋  ask  1204 tok                    │
│                                                                              │
│ ┃ Lee workspace.blood y dime los miembros                                     │
│                                                                              │
│ Miembros: pkg/*, app/* — toolchain 0.0.22                                    │
│                                                                              │
│ ✓ bash · {"command": "ls pkg"} · 6ms                                         │
│                                                                              │
│ ──────────────────────────────────────────────────────────────────────────── │
│ › escribe un mensaje…▏                                                       │
│   Enter enviar  Alt+Enter línea  Ctrl+P comandos  PgUp/PgDn scroll  Esc abortar│
└──────────────────────────────────────────────────────────────────────────────┘
```

## Capturas

| Bienvenida | Login (`/login`) | Conversación |
|---|---|---|
| ![bienvenida](docs/screenshots/welcome.png) | ![login](docs/screenshots/login.png) | ![conversación](docs/screenshots/conversation.png) |

| Aprobación | Paleta de comandos | Tema claro (`HEMO_THEME=light`) |
|---|---|---|
| ![aprobación](docs/screenshots/approval.png) | ![paleta](docs/screenshots/palette.png) | ![tema claro](docs/screenshots/light.png) |

## Documentación

**[hendryavila.github.io/hemo](https://hendryavila.github.io/hemo/)** — arquitectura completa, cómo funciona el loop, la TUI, los hilos, las credenciales, la auto-construcción y el contrato de plugins.

## Instalación

Linux x86-64 (v3) o macOS 15+ arm64, con Clang 16+ (`xcode-select --install` en macOS):

Todo desde GitHub (`github.com`, `raw.githubusercontent.com` y las descargas de *releases* de
`github.com`), sin CDNs externos ni repositorios de terceros:

```sh
# Opción A — script directo de GitHub
curl -fsSL https://raw.githubusercontent.com/HendryAvila/hemo/main/install.sh | sh
```

```sh
# Opción B — clonar el repo y ejecutar su instalador (sin descargar una segunda copia)
git clone https://github.com/HendryAvila/hemo.git
cd hemo
sh install.sh
```

El script instala el toolchain oficial de Blood 0.0.22 (tarball de release de `anomalyco/blood` en
GitHub, verificado por SHA-256) en `~/.local/share/hemo/`, compila `hemo` con `blood build --release`
y deja el binario en `~/.local/bin/hemo`. El propio script se puede leer antes de ejecutarlo.
Variables opcionales: `PREFIX`, `BLOOD_BIN`, `HEMO_REF`.

Las dependencias de Blood (`tui`, `http`, `tls`, …) están **vendorizadas en [`vendor/`](vendor/)**:
la compilación no necesita red ni `git` (útil en redes corporativas que bloquean `git clone`).


Desde el código:

```sh
git clone https://github.com/HendryAvila/hemo && cd hemo
# requiere blood 0.0.22 en el PATH (https://github.com/anomalyco/blood/releases)
blood test                                  # 21 tests, sin red (deps vendorizadas en vendor/)
blood build --release hemo.cli.main -o target/hemo
```

## Uso

```sh
hemo login                                  # conecta tu cuenta de OpenCode Go (valida la key y la guarda 0600)
hemo                                        # TUI de pantalla completa
hemo auth status                            # de dónde sale la credencial: env | archivo | ninguna
hemo logout                                 # borra la credencial guardada
hemo build                                  # reconstruye hemo desde su código (check+tests+build, backup .prev)
hemo config                                 # muestra ~/.config/hemo/config.json (tema, acento, modelo)

hemo tui --autonomous                       # TUI con todo aprobado (control total)
hemo tui --read-only                        # TUI solo lectura
hemo tui --model deepseek-v4.1-flash --max-turns 24
HEMO_THEME=light hemo                       # tema claro

hemo run -p "Lee workspace.blood y resume los miembros" --read-only
hemo run -p "Crea hola.txt con 'hola' y léelo" --autonomous
hemo run -p "..." --format jsonl            # eventos: text_delta, tool_start, tool_result, done…
```

Credenciales: precedencia `--base-url` / flag > `OPENCODE_GO_API_KEY` (env) >
`~/.config/hemo/auth.json` (0600, escrito atómicamente). Dentro de la TUI, `/login` (o pulsar
Enter sin credenciales) abre el modal de conexión: la key se enmascara al escribirla, se valida
contra `GET /models` y se guarda sin reiniciar la sesión. `/logout` la borra.

Para un modelo local (Ollama, vLLM) usa `--base-url http://127.0.0.1:11434/v1` (no requiere API key).

### TUI

| Tecla | Acción |
|---|---|
| `Enter` | enviar (o encolar `steer` si el agente está ocupado) |
| `Alt+Enter` / `Shift+Enter` | nueva línea en el compositor |
| `Ctrl+P` | paleta: `/new` `/read-only` `/ask` `/autonomous` `/help` `/login` `/logout` `/quit` |
| `Ctrl+O` | expandir/colapsar el último bloque de razonamiento o tool |
| `PgUp` / `PgDn` | mover la conversación (el seguimiento del final se reactiva al volver abajo) |
| `Esc` | cerrar overlay → abortar el turno → limpiar la entrada |
| `Ctrl+C` | salir en reposo · abortar si hay un turno en curso |

### Permisos

| Modo | read / glob / grep | write / edit / bash |
|---|---|---|
| `ask` (defecto) | automático | pregunta (modal en TUI, stdin en `run -p`) |
| `read-only` | automático | denegado |
| `autonomous` | automático | aprobado sin preguntar |

## Hackeá tu hemo (base maleable)

- **Sin recompilar**: `~/.config/hemo/config.json` define `theme`, `accent` (hex), `model` y
  `base_url`; `HEMO_THEME` y los flags pisan la config.
- **hemo edita y reconstruye hemo**, TUI incluida: el agente conoce su checkout (va en el prompt de
  sistema) y usa `read`/`write`/`edit`/`bash`; `hemo build` hace `blood check` → `blood test` →
  `blood build --release` y cambia el binario de forma atómica dejando `hemo.prev` para rollback
  (~10–60 s). Reiniciá la TUI para ver los cambios.
- Las dependencias de Blood viven en `vendor/`, así que reconstruir no necesita red ni `git`.
- Hoja de ruta de extensión (plugins declarativos TOML/MD, paquetes Blood, MCP): ver
  [`docs/EXTENDING.md`](docs/EXTENDING.md).

## Plugins (sin compilar)

Una carpeta con `plugin.json` en `~/.config/hemo/plugins/<id>/`, `./.hemo/plugins/<id>/` o
`<fuente>/plugins/` aporta **herramientas** al agente (`<plugin>.<tool>`), **comandos** en la
paleta (`Ctrl+P`, con panel de salida con scroll) y **texto de prompt**. `argv` sin shell, tokens
`{arg}` y `{plugin_dir}`; `replay: "safe"` = solo lectura auto-aprobada, `"unsafe"` = pide permiso.

Incluidos como ejemplo: `git-diff` (tools `git-diff.show/.stat/.file` + `/diff` y `/diff-stat`)
y `motion` (tool `motion.render` que genera una animación HTML autocontenida).
Contrato completo y cómo crear uno: [`docs/PLUGINS.md`](docs/PLUGINS.md).

## Arquitectura

```
app/cli       hemo        entrypoint, flags, worker del agente, rpc futuro
pkg/tui       hemo.tui    TUI: estado/Msg, VList virtualizada, overlays, teclado (sans-I/O, testeable headless)
pkg/core      hemo.core   loop agéntico como máquina de estados sans-I/O (caps: []): Session, LoopState,
                          StepAction, PermissionPolicy, ToolRegistry, ReplayPolicy, steer/abort
pkg/provider  hemo.provider  OpenAI-compatible /chat/completions con SSE streaming (pull-based ChatStream)
pkg/stdtools  hemo.stdtools  tools nativas: read, write, edit, bash (replay policy explícita)
```

- **Sans-I/O en el núcleo**: `hemo.core` no hace I/O ni guarda closures; devuelve acciones
  (`CallModel`, `RequestApproval`, `RunTool`, `Done`, `Failed`) y el host las ejecuta. Todo el loop se
  testea en memoria.
- **Streaming de bajo overhead**: parser SSE incremental, deltas de texto/razonamiento coalescidos
  (~12 ms) antes de tocar la UI, render diferencial de `pkg/tui` y `VList` por alturas.
- **Durabilidad (base para la Fase 3)**: cada tool declara `Safe` o `UnsafeOnce`; el loop ya registra
  checkpoints lógicos de turno y soporta `steer` y `abort`.
- **Seguridad**: `caps` de Blood por paquete (`hemo.core` sin capacidades), subproceso `bash` con
  entorno limpio (PATH/HOME/TERM/LANG), texto de modelo y de tools sanitizado por la TUI.
- **Plataforma**: Blood 0.0.22 es pre-alpha; `pkg/tls` (TLS 1.3) **no está auditado** — no usar en
  producción para secretos críticos.

## Estado y hoja de ruta

- [x] Fase 0 — spike de toolchain, TUI y TLS+SSE nativos
- [x] Fase 1 — `run -p` con streaming real y parser SSE testeado
- [x] Fase 2 — loop multi-turno, tools, permisos, modos
- [x] Fase 4a — TUI de pantalla completa
- [x] Fase 4b — rediseño visual (paleta, columna de 92, mini-markdown, tools legibles) + `/login` con auth.json 0600
- [ ] Fase 3 — durabilidad JSONL: sesiones persistentes, `resume` tras crash, `fork`, compaction
- [x] Auto-modificación: `hemo build` (check+tests+build atómico con backup) + `config.json`
- [x] Plugins v1: `plugin.json` declarativo (tools con argv sin shell, comandos de paleta con panel, prompt); ejemplos `git-diff` y `motion`
- [ ] Plugins v1.1: hooks (`on_submit`, `after_tool`), TOML/MD, previews en la TUI
- [ ] Plugins nivel 2 (cliente MCP stdio)
- [ ] Extensión del protocolo: tool calls múltiples en paralelo, `glob`/`grep`
- [ ] Benchmarks reproducibles y `hemo rpc --stdio`

Los documentos de diseño y las revisiones de Gemini Neon están en [`docs/`](docs/).

## Licencia

MIT — ver [LICENSE](LICENSE).
