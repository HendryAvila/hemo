# vendor/ — dependencias de Blood incluidas en el repo

Copias de los paquetes oficiales del compilador Blood **v0.0.22** (`anomalyco/blood`, licencia MIT,
ver `LICENSE` en esta carpeta), necesarios para compilar `hemo`:

| Paquete | Usado por |
|---|---|
| `tui`, `terminal`, `ansi`, `fuzzy`, `ui.doc`, `ui.tokens` | TUI (`hemo.tui`, `hemo.cli`) |
| `http`, `http.tls`, `schedule`, `tls`, `tls.io` | proveedor OpenAI-compatible con TLS+SSE (`hemo.provider`, `hemo.cli`) |

Están vendorizados para que `blood build` funcione **sin red y sin `git`** (en redes corporativas
`blood pkg fetch` clona los paquetes con git y puede quedar bloqueado). Cambios respecto al original:
se quitaron los archivos `*_tests.blood`, los directorios de fixtures (`vendor/http/refusals`) y las
secciones `test_caps` / `test_deps` / `batches` / `unloaded` de cada `package.blood`. El código
`.blood` no está modificado.

Actualizar: copiar de nuevo los paquetes de `anomalyco/blood` en el tag `v0.0.22` y repetir el recorte.
