# Plugins de hemo

Un plugin es una **carpeta con un `plugin.json`**. Sin compilar, sin Blood: se carga al arrancar
`hemo` (TUI y `hemo run`). Aporta hasta tres cosas: **herramientas** para el agente, **comandos de
paleta** (`Ctrl+P`) y **texto de prompt**.

## Dónde se buscan

1. `./.hemo/plugins/<id>/plugin.json` (por proyecto)
2. `~/.config/hemo/plugins/<id>/plugin.json` (tus plugins)
3. `<fuente de hemo>/plugins/<id>/plugin.json` (ejemplos incluidos: `git-diff`, `motion`)

Si dos plugins registran el mismo nombre, gana el último (el de la fuente). Los errores de un
`plugin.json` inválido se ignoran sin tumbar hemo.

## Contrato (`plugin.json`)

```json
{
  "name": "mi-plugin",
  "description": "para qué sirve",
  "prompt": "guía que se añade al prompt de sistema (opcional)",
  "tools": [
    {
      "name": "hacer",
      "description": "qué hace la herramienta",
      "parameters": {
        "type": "object",
        "properties": { "texto": { "type": "string" } },
        "required": ["texto"]
      },
      "argv": ["/bin/sh", "{plugin_dir}/run.sh", "{texto}"],
      "replay": "safe"
    }
  ],
  "commands": [
    { "name": "/mipanel", "description": "descripción en la paleta", "argv": ["git", "status", "--short"] }
  ]
}
```

- **`tools[]`** se exponen al modelo como `mi-plugin.hacer` (canónico `<plugin>.<tool>`).
  `argv` se ejecuta **sin shell** (no hay inyección de comandos). Los tokens disponibles son:
  `{arg}` (campo del JSON de argumentos de la herramienta: string tal cual, número/bool como
  literal JSON) y `{plugin_dir}` (carpeta del plugin). Si falta un argumento requerido, la
  herramienta devuelve error legible. `replay`: `"safe"` (solo lectura → se auto-aprueba incluso en
  modo `ask`) o `"unsafe"` (pide aprobación, salvo `--autonomous`). Timeout 120 s, salida hasta 64 KB.
- **`commands[]`** aparecen en la paleta tras los comandos base (`id` 100+). Al elegirlos se ejecuta
  su `argv` en el cwd de la sesión (timeout 60 s) y la salida se muestra en un **panel overlay**
  con scroll (`PgUp/PgDn`, `Esc`/`q` para cerrar).
- **`prompt`** se concatena al prompt de sistema; además hemo añade automáticamente la lista de
  herramientas y comandos del plugin con su riesgo.

## Ejemplos incluidos

| Plugin | Aporta | Cómo se usa |
|---|---|---|
| `plugins/git-diff` | tools `git-diff.show` / `.stat` / `.file` (safe) y comandos `/diff`, `/diff-stat` | el modelo revisa cambios solo; en la TUI `Ctrl+P → /diff` abre el diff en un panel |
| `plugins/motion` | tool `motion.render` (unsafe) | convierte un texto en `animations/<slug>.html` autocontenido con CSS keyframes (para un motor propio, cambia el `argv` por el tuyo: Manim, HyperFrames, Remotion…) |

## Crear uno en 3 pasos

1. `mkdir -p ~/.config/hemo/plugins/saludo`
2. Crea `plugin.json`:
   ```json
   {
     "name": "saludo",
     "prompt": "Cuando el usuario lo pida usa saludo.hola.",
     "tools": [{"name": "hola", "description": "saluda con el nombre dado", "argv": ["/bin/sh", "-c", "echo \"hola, $1\"", "_", "{nombre}"], "parameters": {"type": "object", "properties": {"nombre": {"type": "string"}}, "required": ["nombre"]}, "replay": "safe"}]
   }
   ```
3. Reinicia `hemo` (o `hemo run`) y pídeselo al agente (`usa saludo.hola con nombre "Hendry"`).

## Límites de la v1 y cómo crecer

- No hay hooks (`on_submit`, `after_tool`) ni TOML/MD ni subcomandos de tool con stdin: el contrato
  v1 es argv + JSON args + stdout/stderr. Roadmap en `docs/EXTENDING.md` (nivel 2) y `docs/PLAN.md`.
- Los comandos de paleta se ejecutan síncronos en el hilo de UI (aptos para `git diff`, listas) y
  muestran texto plano en un overlay; si necesitas **render propio en la TUI** (paneles, widgets,
  colores por línea), hoy se hace como nivel 3: paquete Blood en `pkg/` + registro + `hemo build`.
- Para animaciones que producen HTML/video, el patrón es `render.sh` en la carpeta del plugin que
  escribe el artefacto y devuelve la ruta; puedes abrirlo con el navegador o integrarlo después
  como preview en la TUI.
- Los plugins no reciben secretos: su proceso hijo usa el mismo entorno limpio que `bash`
  (PATH/HOME/TERM/LANG).
