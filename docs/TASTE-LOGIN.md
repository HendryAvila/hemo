### (a) Veredicto de diseño + spec visual

**Qué se ve amateur en `docs/screenshots/` y [view.blood](file:///mnt/hdd/work/hemo/pkg/tui/view.blood):**
- **`conversation.png`:** la raya roja de `User` deja 1 fila huérfana vacía debajo (`measure_block` mete el `+1` *dentro* del `col` con `Border.LeftThick`). `read` muestra JSON crudo (`{"path": "workspace.blood"}`). Los backticks salen literales sin jerarquía. El texto corre de pared a pared sin ancho de lectura.
- **`welcome.png` / `light.png`:** el caret `▏` aparece *después* del placeholder (`escribe un mensaje…▏`). El toast verde `"nueva sesión"` queda clavado al arrancar. La bienvenida flota perdida en un vacío enorme.
- **`approval.png` / `palette.png`:** `align: .Center` centra los argumentos JSON y el input `› comandos…`. Los botones sólidos verde/salmón con subrayado en foco parecen diálogo antiguo. En `palette.png` falta aire entre input, lista y pie.
- **`streaming.png` / `light.png`:** spinner braille pegado al borde derecho; `light` tiene contraste débil en `faint` (`#9c988f` sobre `#faf9f7`) y barra casi indistinguible del fondo.

**Spec concreta ("minimalismo hermoso", sin cajas por mensaje):**
- **Dark:** `bg #0d0e11` · `bar/composer #13151a` · `panel #171a21` · `sunken #101216` · `sel #1e222b` · `border #232730` · `text #e6e7ea` · `quiet #8b909a` · `faint #5a606c` · `accent #e06c65` · `ok #6ec08a` · `warn #d9a85f` · `err #f07178`.
- **Light:** `bg #f8f7f4` · `bar/composer #efede8` · `panel #ffffff` · `sunken #f2f0eb` · `sel #e6e3dc` · `border #d8d5ce` · `text #1b1d22` · `quiet #5c6069` · `faint #858a94` · `accent #c2413b` · `ok #2e7d4b` · `warn #9a6700` · `err #c62828`.
- **Medida de lectura:** si `viewport_w > 96`, centrar transcript y composer a **max 92 cols** (`padding.x = (w - 92) / 2`, mín. `2`).
- **Barra superior (1 fila, no 2):** izquierda `hemo` (bold `accent`) `  deepseek-v4.1-flash  2bcddc88` (espacios, sin cadena de `·`); derecha `<spinner>` + `ask` (`autonomous` en `accent`) + `2.4k tok`.
- **Bienvenida:** alineada a la izquierda dentro de la columna de 92 cols: `hemo` + `modelo · OpenCode Go` + 3 pistas (`Enter` enviar · `Ctrl+P` comandos · `/login` cuenta). Sin toast `"nueva sesión"` al iniciar.
- **Usuario:** quitar `Border.LeftThick`. Usar prefijo `›` (bold `accent`) + fondo `sel` con `padding: .xy(1, 0)` y espacio **fuera** del bloque (cero raya huérfana).
- **Asistente (mini-markdown ligero, sin AST):** en una pasada por línea usar `v.rich`/`v.span` para fences ```` ``` ```` (`sunken`, `padding.x(1)`), `` `inline` `` (`sunken`/`accent` suave), `**negrita**` (`bold`) y `# título` (`bold`).
- **Reasoning:** 1 fila `▸ razonamiento · 285c` (`faint` italic); expandido con `Border.LeftThin` en `border`.
- **Tool:** resumen humano en vez de JSON (`read  workspace.blood`, `write  a.txt`, `bash  ls -la`). Glyph ASCII/seguro (`+` ok, `x` err, `spinner_glyph` en curso) y `12ms` en `quiet`. Expandido: `sunken`, args en `quiet`, output recortado.
- **Error:** `Border.LeftThin` en `err` + `x` + mensaje (si 401: `usa /login para conectar tu cuenta`).
- **Compositor:** 1 fila vacía de aire arriba + `Border.TopThin` en `border`, fondo `bar`, caret `▏` **antes** del placeholder (`› ▏Pregunta algo…`), 1–5 líneas.
- **Hints:** visibles **solo** si el composer está vacío y no hay toast; con texto o aviso, ceder la fila al toast / `steer xN`.
- **Overlays (`approval`, `palette`, `login`):** `align: .Start`, `padding: .all(1)`, `gap: 1`, borde `.Rounded` en `border` (`accent` solo en `approval`/error), sin halo de fondo extra. Botones sobrios tipo outline/texto (`[a] Aprobar` en `ok` sobre `sel`, `[d] Denegar` en `err`/`quiet` sobre `sunken`).
- **Qué NO vale la pena en Blood/tui:** syntax highlighting pesado, Markdown AST (tablas/notas), scrim translúcido real (sin alpha en celdas), sombras ni cajas por mensaje.

---

### (b) Spec de `/login` y credenciales

- **Precedencia:** `OPENCODE_GO_API_KEY` > `~/.config/hemo/auth.json` (respetar `XDG_CONFIG_HOME`). Evitar `--api-key` en argv (queda en `ps`/historial). Solo OpenCode Go en esta fase; no guardar tokens de sesión.
- **Archivo (`0700` dir / `0600` file, cero FFI):** `{ "version": 1, "provider": "opencode_go", "api_key": "...", "base_url": "https://opencode.ai/zen/go/v1" }`. Usar `std.os.mkdir(dir, 0o700)` y `std.os.replace_file_bytes_with_mode(path, bytes, durability, 0o600)` (atómico sin ventana `0644`; `std.os.fchmod` si ya existía con permisos laxos). Nunca `write_atomic`.
- **Input enmascarado:** `TextInputState.single_line()` normal en `AppState`, pintando `•` por cada carácter + `▏` (manejar `Event.Paste` y `Ctrl+V` en `on_event`).
- **Flujo TUI:** si falta key al arrancar, **no fallar**: entrar en `auth_missing: true` con aviso elegante (`Sin credenciales · ejecuta /login`) y ofrecer `/login` en paleta (id 7) y `/logout` (id 8). Al confirmar en `OverlayKind.Login`, la UI envía `WorkerCmd.SetAuth { api_key, base_url }`; el worker valida (timeout 10 s, máx. 3 intentos/cooldown 1 s: `GET /models`, si 404/405 fallback a `POST /chat/completions` mínimo), guarda `0600`, actualiza su `key` en memoria **sin reiniciar** y responde `Msg.AuthSaved { source, last4 }` o `Msg.AuthError { message }`. UI muestra spinner sin bloquearse; `Esc` cancela.
- **CLI:** `hemo login` (stdin; `--stdin` para pipes), `hemo logout` (borra archivo), `hemo auth status` (imprime fuente `env|file|none` y `…xxxx`).
- **Seguridad:** validar `base_url` (`https://` o loopback `http://`) al guardar y al cargar; jamás filtrar la key en `StreamFlush`, toasts, errores, `Ask` ni `child_env`.
- **Archivos:**
  - `app/cli/auth.blood` (nuevo): `AuthFile`, `auth_path`, `load_auth`, `save_auth_0600`, `remove_auth`, `validate_base_url`, `mask_key`.
  - [pkg/provider/lib.blood](file:///mnt/hdd/work/hemo/pkg/provider/lib.blood): `verify_key(base_url, key, session_id, cancel)`.
  - [pkg/tui/app.blood](file:///mnt/hdd/work/hemo/pkg/tui/app.blood) + [view.blood](file:///mnt/hdd/work/hemo/pkg/tui/view.blood): `OverlayKind.Login`, `login_input`, flags `auth_*`, `WorkerCmd.SetAuth/Logout`, `Msg.Auth*`, resúmenes humanos de tools, mini-markdown y nueva paleta.
  - [app/cli/tui_host.blood](file:///mnt/hdd/work/hemo/app/cli/tui_host.blood) + [main.blood](file:///mnt/hdd/work/hemo/app/cli/main.blood): arranque sin key, manejo `SetAuth`/`Logout`, subcomandos `login`/`logout`/`auth status`. (`pkg/core` no requiere cambios.)

---

### (c) Plan de pasos y tests

1. **Paleta + columna 92 + welcome + composer/hints** en `view.blood`/`app.blood` (quitar toast inicial, `Border.LeftThick`, caret al inicio del placeholder, `align: .Start` en overlays, botones sobrios). Verificar: `blood check && blood test pkg/tui` + captura PTY `welcome`/`light`.
2. **Resúmenes humanos de tools + mini-markdown (code fence, inline, bold)** en `pkg/tui` + tests `TestApp` (incluye ANSI untrusted y bloques `User` sin fila extra).
3. **`app/cli/auth.blood` + `verify_key` + `hemo login|logout|auth status`**. Tests unitarios con dir temporal (`MemFs` o tempdir): round-trip, rechazo de `http://` no-loopback, `mask_key`, precedencia `env > file`, permisos `0600`.
4. **Flujo `/login` y `/logout` en `hemo.tui` + `tui_host.blood`**: `TestApp` para `auth_missing`, input enmascarado (`••••` y nunca la key en `app.text()`), pegado, `AuthValidating` → `AuthSaved` / `AuthError`, y prueba real en PTY (dark/light, `/login` → prompt → bash).
