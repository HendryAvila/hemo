# Extender y reescribir hemo (maleabilidad)

hemo está diseñado como una **base** que podés cambiar en niveles, de menos a más invasivo.
Hoy funcionan los niveles 0 y 1; los siguientes están en la hoja de ruta.

## Nivel 0 — Configuración sin recompilar

`~/.config/hemo/config.json` (opcional; todo campo es opcional):

```json
{
  "theme": "light",          // "dark" (def.) | "light"; HEMO_THEME lo pisa
  "accent": "#3a7bd5",       // color de acento en hex
  "model": "deepseek-v4.1-flash",
  "base_url": "https://opencode.ai/zen/go/v1"
}
```

Precedencia: flags (`--model`, `--base-url`) > `config.json` > valores por defecto.
`HEMO_THEME=light` pisa el tema. `hemo config` muestra la ruta y los valores activos.
Credenciales aparte (`auth.json`, ver README); `hemo login` / `/login` las escriben.

## Nivel 1 — hemo edita y reconstruye hemo (TUI incluida)

El código de hemo —loop (`pkg/core`), proveedor (`pkg/provider`), herramientas (`pkg/stdtools`),
TUI (`pkg/tui`) y CLI (`app/cli`)— es el checkout donde corre. El prompt de sistema le dice al
agente dónde está (`source_dir()`) y cómo reconstruirse:

- Los tools `read` / `write` / `edit` / `bash` tocan el checkout como cualquier archivo.
- `hemo build` compila: `blood check` → `blood test` → `blood build --release`, escribe el binario
  temporal junto al destino y lo intercambia atómicamente; deja el anterior en `hemo.prev`
  (rollback: movés `.prev` sobre el binario). Todo en ~10–60 s.
- La TUI nueva se ve al reiniciar; la sesión en curso no se pierde en disco hasta la Fase 3 (sesiones
  JSONL), pero las ediciones al código sí quedan.
- `hemo build [--src DIR] [--out PATH] [--fast] [--blood BIN]`. Busca la fuente en `HEMO_SRC`,
  `$XDG_DATA_HOME/hemo/src/repo`, `~/.local/share/hemo/src/repo` o el cwd; y Blood en `BLOOD_BIN`,
  `$XDG_DATA_HOME/hemo/blood-0.0.22/blood`, `~/.local/share/hemo/blood-0.0.22/blood` o `PATH`.

Ejemplo real (hecho por hemo sin intervención humana, modo autónomo):

```sh
hemo run -p "Edita pkg/tui/view.blood: en draw_welcome agrega la pista 'hemo build · reconstruye'. \
Después ejecuta ./target/hemo build." --autonomous
```

Eso agregó los dos nodos a `draw_welcome`, corrió `blood check`, `blood test` y el build release,
y dejó `target/hemo` actualizado con backup en `target/hemo.prev`.

Riesgos: en modo `ask` cada escritura/Bash pide aprobación; en `autonomous` no hay red de seguridad
más que el backup y git — por eso `hemo build` corre check+tests antes de reemplazar el binario.

## Nivel 2 — Plugins declarativos (v1 hecha)

`~/.config/hemo/plugins/<id>/plugin.json` (o `./.hemo/plugins/…`, o `<fuente>/plugins/…`): sin
compilar, aporta herramientas (`<plugin>.<tool>`, argv sin shell con `{arg}`/`{plugin_dir}`,
`replay` safe/unsafe), comandos de paleta con panel de salida con scroll y texto de prompt.
Ejemplos incluidos: `git-diff` (ver diff) y `motion` (animaciones HTML). Contrato en
[`PLUGINS.md`](PLUGINS.md). Pendiente: hooks (`on_submit`, `after_tool`), manifiestos TOML/MD y
previews nativas en la TUI.

## Nivel 3 — Paquetes Blood = plugins nativos (hecho, sin instalador aún)

Una herramienta nueva es un paquete en `pkg/` que devuelve `hemo.core.ToolSpec` y se registra en una
línea (`tui_registry()` en `app/cli/tui_host.blood`, `run_prompt` en `app/cli/main.blood`). Al vivir
en el mismo workspace que la TUI, entra en el mismo `hemo build`. Falta un instalador de plugins
externos (carpeta `~/.config/hemo/plugins/<name>/` compilada aparte) y permisos por plugin.

## Nivel 4 — Cliente MCP stdio (roadmap)

Para servidores MCP externos: `pkg/mcp` de Blood es servidor; el cliente iría en `pkg/plugins`
(caps `.Process`), con nombres canónicos `<plugin>.<tool>` y env limpio para subprocesos.

## Dónde tocar cada cosa

| Querés cambiar | Archivo |
|---|---|
| Colores, espaciado, layout de la TUI | `pkg/tui/view.blood` |
| Estado, atajos, paleta, overlays, markdown ligero | `pkg/tui/app.blood` |
| Worker, canales, login/auth en la TUI | `app/cli/tui_host.blood` |
| Loop, permisos, loop state | `pkg/core/lib.blood` |
| Proveedor OpenAI-compatible / verificación de key | `pkg/provider/lib.blood` |
| Herramientas (read/write/edit/bash) | `pkg/stdtools/lib.blood` |
| Subcomandos CLI, config, auth, build | `app/cli/*.blood` |
