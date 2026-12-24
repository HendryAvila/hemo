Buen salto en Fase 2. Bugs y riesgos reales encontrados en el código antes de Fase 3/TUI:

### Corregir ya (bugs reales)
1. **`edit` con `old == ""`:** [stdtools/lib.blood:150-154](file:///mnt/hdd/work/hemo/pkg/stdtools/lib.blood#L150-L154) no lo rechaza (`text.contains("")` es `true` y `replace` corrompe el archivo). Exige `old.len() > 0` (y considera exigir coincidencia única o devolver el número de reemplazos).
2. **`bash` ignora errores, timeout y overflow:** [stdtools/lib.blood:183-198](file:///mnt/hdd/work/hemo/pkg/stdtools/lib.blood#L183-L198):
   - `timeout_ms * 1_000_000` hace *trap* `integer_overflow` si el modelo pasa un valor grande; acota `timeout_ms` (p. ej. `<= 600_000`).
   - Devuelve `ok(...)` incluso con `exit != 0` o `out.timed_out == true`, así que `tool_result.is_error` siempre sale `false` y no marca `[timeout]`.
3. **Stream silencioso en fallo:** [main.blood:217-222](file:///mnt/hdd/work/hemo/app/cli/main.blood#L217-L222) cierra `ChatStream` y hace `return 1` sin imprimir nada a `stderr`. Usa brazos por tipo (`http.ClientError`, `std.json.Bad`) para no quedar ciego ante timeouts, cancelación o JSON inválido.
4. **`allow_local` demasiado amplio:** `base_url.starts_with("http://")` ([main.blood:171](file:///mnt/hdd/work/hemo/app/cli/main.blood#L171)) habilita HTTP plano y IPs privadas hacia cualquier host; acótalo a `127.0.0.1`/`localhost`/`[::1]` (o un flag explícito).
5. **Códigos de salida:** `fail Exit { code: 2|3 }` ([main.blood:318-337](file:///mnt/hdd/work/hemo/app/cli/main.blood#L318-L337)) imprime `blood failure: ...` y sale siempre con **1** en Blood 0.0.22; no dependas de `2`/`3` hasta cambiarlo.

### Ajustar antes de Fase 3 (durabilidad JSONL) / TUI
- **Pérdida de metadatos en `core`:** `feed_tool_result` ([core/lib.blood:378](file:///mnt/hdd/work/hemo/pkg/core/lib.blood#L378)) descarta `result.is_error`; el log durable necesitará `{ is_error, status, duration_ms }`.
- **Colisiones y límites:** `ToolRegistry.register` ([core/lib.blood:132](file:///mnt/hdd/work/hemo/pkg/core/lib.blood#L132)) debe rechazar nombres duplicados; acota `index` en `ToolCallDelta` ([L210](file:///mnt/hdd/work/hemo/pkg/core/lib.blood#L210)) para evitar *alloc* gigante ante un `index` corrupto, y valida `call.id` no vacío.
- **Permisos:** cuando agregues `deny`, `decide` debe recibir `(mode, tool, args_json, replay)` con orden `deny → allow → mode`, y `ask_approval` debe fallar cerrado si stdin no es TTY.
- **`cwd`:** `Env.var("PWD")` puede faltar o estar desfasado; validar contra `getcwd` al llegar `stdtools`/`storage`.
