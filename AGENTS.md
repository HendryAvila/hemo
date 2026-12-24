# hemo — notas para agentes

Workspace Blood (`workspace.blood`): miembros `pkg/*` y `app/*`; toolchain fijo `0.0.22` en `workspace.blood` y `package.lock`.

- Build: `blood build --release hemo.cli.main -o target/hemo` (~1–2 min; incremental ~30 s). Sin red:
  las dependencias oficiales de Blood (tui, terminal, http, tls, …) viven vendorizadas en `vendor/`
  (`package.lock` queda sin deps externas; por eso no se usa `blood pkg fetch`).
- Tests: `blood test` (21 tests, sin red). Gate: `blood check && blood lint`.
- Docs de diseño/revisiones: `docs/`.
- Regla: todo miembro del workspace declara `caps` explícito; `hemo.core` debe quedar en `caps: []` (sans-I/O).
- El worker de la TUI (`app/cli/tui_host.blood`) corre en `fork`: no puede tocar servicios `extern` no
  `shareable` (por eso `std.sys.Env` se lee en el hilo UI y se pasa como `env: Vec<str>`).
