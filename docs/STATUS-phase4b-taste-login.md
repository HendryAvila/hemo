# hemo — Fase 4b: taste/belleza de la TUI + `/login` de OpenCode Go

El dueño instaló la TUI en su Mac y dice que **no le gusta mucho**: quiere que discutamos cómo darle
**taste y belleza** (sin perder minimalismo ni velocidad) y además agregar **`/login`** para conectar su
cuenta de OpenCode Go. Lee el código actual en `/mnt/hdd/work/hemo`: `pkg/tui/view.blood` (draw,
paleta, bloques, overlays), `pkg/tui/app.blood` (AppState/Msg/update/on_event/paleta), `pkg/tui/lib.blood`,
`app/cli/tui_host.blood` (worker, run_tui), `app/cli/main.blood` (CLI, need_key), `app/cli/package.blood`.
Capturas actuales en `docs/screenshots/` (welcome, approval, streaming, conversation, palette, light).

## Estado actual (resumen de lo que ya hay)

- Layout de 4 zonas: barra (1 fila, SpaceBetween, `hemo · model · short_id` / `spinner modo tokens`),
  transcript (`VList` virtualizada, padding x2, spacer top/bottom, `clip: true`), compositor (fila `›`
  + texto con caret `▏` + placeholder, 1–4 líneas), hints (1 fila). Overlays centrados con borde
  `.Rounded`: approval (2 botones), paleta (6 comandos), help.
- Paleta propia hex dark/light (dark bg #0f0f10, bar #17171a, panel #1b1b1f, sunken #141416,
  text #e8e6e3, quiet #9a9894, faint #6b6966, accent #d05c52, ok #7fb58a, err #e07a72, border #26262b;
  light bg #faf9f7 …). `HEMO_THEME=light`.
- Bloques: user con `Border.LeftThick` accent + `text_untrusted`; assistant plano (sin markdown);
  reasoning 1 línea `▸ pensamiento · N chars` expandible; tool 1 línea `◌|✓|✖ name · meta · Nms`
  expandible (meta + output en sunken); error `✖ …`. `Ctrl+O` expande el último. Sin cursor de ratón
  real (caret `▏` como sufijo del texto).
- `tui.RunConfig { title, tick_ms: 120 }` (redibuja 8 fps para animar el spinner braille).
- Sin `/login`: la key sale de `OPENCODE_GO_API_KEY` (env) vía `need_key()`; si falta, la TUI arranca
  igual y el primer turno falla con `WorkerError` (HTTP 401 o "no se pudo abrir el stream").
- Worker en `fork`: no puede leer `std.sys.Env` (EnvSys no shareable); sí puede `std.sys.Fs`.
  La key y el `cwd` se le pasan desde el hilo UI; `WorkerCmd {Submit, Steer, Approval, SetMode,
  NewSession, Abort, Shutdown}`.

## Lo que necesito de ti (respuesta ≤ 800 palabras, concreto, sin relleno)

1. **Crítica de diseño honesta** de lo que se ve en `docs/screenshots/` y `view.blood`: qué se ve
   barato/amateur/incoherente (jerarquía, espaciado, color, tipografía, cromo, proporciones, estados
   vacíos, transiciones) y **qué cambiarías exactamente** (números: paddings, gaps, pesos, roles de
   color y hex para dark y light, tamaños de línea, qué eliminar). Quiero "minimalismo hermoso" tipo
   Linear/Ghostty/Claude Code pero en TUI: nada de cajas por mensaje, mucho aire, jerarquía por
   color/peso, un solo acento. Prioriza por impacto/esfuerzo y dime qué NO vale la pena en Blood/tui.
   Incluye: barra superior (¿dividir en dos filas? ¿quitar cromo?), bienvenida, mensaje de usuario
   (¿seguir con barra izquierda o mejor prefijo `›`/`❯` + fondo sutil?), texto del asistente
   (¿mini-render de bloques de código / inline code / negritas sin parser completo?), bloque de
   reasoning, bloque de tool (compacto vs expandido, iconografía ASCII segura en IosevkaTerm NF /
   ghostty), error, compositor (placeholder, foco, multilínea), hints (¿siempre visibles o solo
   cuando el composer está vacío?), overlays (modal, paleta con scrim/fondo), spinner, toast, tema claro.
2. **`/login` + credenciales**: diseñá el flujo completo:
   - Comando en la TUI (`/login` en la paleta → overlay con input enmascarado `••••` + instrucciones
     de dónde sacar la key de OpenCode Go) y subcomandos CLI (`hemo login`, `hemo logout`, quizá
     `hemo auth status`). ¿Validamos la key contra el endpoint antes de guardar (GET /models o un
     chat mínimo)? ¿Qué hacemos con el estado (spinner/error) mientras valida sin bloquear la UI?
   - Dónde y cómo guardar: ruta (`~/.config/hemo/auth.json`?), formato, permisos 0600, directorio
     0700, escritura atómica (`write_atomic`), residuo en argumentos/logs evitando; precedencia
     `--api-key` > `OPENCODE_GO_API_KEY` > archivo; `base_url`/`model` por defecto si el archivo
     los trae; multi-proveedor o solo OpenCode Go en esta fase. Cómo pasa la key nueva al worker
     ya arrancado sin reiniciar (¿`WorkerCmd.SetKey`? ¿releer archivo en cada `CallModel`? recordá
     que el worker sí puede `std.sys.Fs`). ¿Qué hacer si `need_key()` falla al arrancar la TUI:
     arrancar en modo "sin credenciales" mostrando un aviso elegante que invita a `/login`?
   - Input enmascarado en TUI: `AppState` ya tiene `TextInputState`; ¿campo normal + dibujar `•` por
     char, o API de password de tui? ¿Portapapeles (OSC 52) o pegado con Ctrl+V? ¿Cómo evitamos
     que la key aparezca en `StreamFlush`/toasts/errores/`Ask`?
   - Seguridad: qué NO guardar (tokens de sesión), qué validar (base_url https salvo loopback),
     límite de intentos, mensajes de error sin filtrar la key.
3. **Orden de implementación** (pasos pequeños verificables con `blood check`/`blood test` y PTY real),
   y qué tests headless añadir para el login y para los cambios de layout.

Devuélveme: (a) veredicto de diseño + spec concreta con hex/dimensiones/copys en español,
(b) spec de login/auth con tipos de `hemo.core`/`hemo.cli` que tocaría y archivo por archivo,
(c) plan numerado de pasos y tests. No escribas código completo.
