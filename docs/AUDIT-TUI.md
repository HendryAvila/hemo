Auditoría de [app.blood](file:///mnt/hdd/work/hemo/pkg/tui/app.blood), [view.blood](file:///mnt/hdd/work/hemo/pkg/tui/view.blood), [tui_host.blood](file:///mnt/hdd/work/hemo/app/cli/tui_host.blood), [main.blood](file:///mnt/hdd/work/hemo/app/cli/main.blood) y [core/lib.blood](file:///mnt/hdd/work/hemo/pkg/core/lib.blood):

### 1. Bugs reales
1. **Sesión rota tras error de stream (`tui_host.blood:150-179`):** si `open_stream` falla, `status != 200` o `next_batch()` lanza excepción, **no se llama `st.abort()`**. `st.phase` queda en `.Streaming` y todos los `Submit` siguientes fallan con `"model stream not finished"`. Llama `st.abort()` en los tres caminos de error.
2. **`Abort`/`Shutdown` no despiertan el stream (`tui_host.blood:142-227`):** `cancel = CancelSource.new()` es local al worker; `try_recv(cmd_ch)` solo corre tras retornar `next_batch()`. Con un proveedor lento/colgado, `Esc` no aborta y `task.join()` al salir de `tui.run` puede colgarse. Comparte `CancelSource` vía `Shared.new_mutex(Option<CancelSource>)` para cancelar en vuelo desde la UI.
3. **Colisión de `Id` en la paleta (`view.blood:237-250`):** todas las filas usan `v.row_keyed("pi", ...)` sin `v.indexed(j)`. Envuelve cada fila en `v.indexed(j)`. (`tool_header` sí está bien: `v.on_click` se adjunta al `v.last_node`, que ya es `"h"`.)
4. **Canales sin backpressure en eventos críticos (`tui_host.blood:99,124`):**
   - `tui_emit` ignora `.Err(.Full)` de `try_send` en `ui_ch`. Si se llena, perder `ApprovalNeeded` causa deadlock esperando un modal invisible, y perder `TurnEnded` deja la UI en `busy`. Usa `send` (bloqueante) para mensajes de estado; `try_send` solo para `StreamFlush`.
   - `tui_drain` vacía `s.outbox` aunque `try_send` falle (puede perder `Approval`/`Shutdown`).
   - Valida `call_id` en `WorkerCmd.Approval` ([L273](file:///mnt/hdd/work/hemo/app/cli/tui_host.blood#L273)) para no aprobar una tool distinta por click tardío.
5. **Scroll/clipping (`view.blood:77-98`):** `draw_transcript` no lleva `clip: true` y descarta `top_sp < 0` cuando una fila superior está parcialmente fuera de vista; un bloque alto o scrolleado a mitad se desborda sobre la barra o el composer.

### 2. Rendimiento
- `sync_all` en `draw` solo corre si cambia `v.width()` y `transcript_h` solo si cambia altura; es idempotente respecto a `RENDER_PASSES`.
- El gasto real en caliente está en `s.blocks.get_cloned(i)` ([view.blood:89](file:///mnt/hdd/work/hemo/pkg/tui/view.blood#L89)), que clona `text` de cada bloque visible en cada pase. Cámbialo por `s.blocks[i]` (borrow).
- Para medir: wrapper de `app.draw` con `@budget(max_heap_allocs: 0)` tras 2 frames de warm-up y tiempos con `std.perf.now_ns()`.

### 3. UX/visual y seguridad
- **Cursor oculto:** usa `tui.text_input_themed` en `draw_composer` para ver caret y scroll cuando hay >4 líneas.
- **Spinner congelado (`tui_host.blood:396`):** `RunConfig` deja `tick_ms = 0`, así que `v.now()` solo avanza cuando llegan deltas o teclas.
- **Detalles mínimos:** añade un `badge` discreto cuando `s.steer_count > 0`; la paleta (`#0f0f10` + `#d05c52`) y `Border.LeftThick` solo en `User` quedan muy limpios. Usa `v.text_untrusted` también en `s.model` (viene de flag externo).

### 4. Antes de subir a GitHub
- Quita `ffi: Ffi {}` de [pkg/tui/package.blood](file:///mnt/hdd/work/hemo/pkg/tui/package.blood) (solo lo necesita `app/cli`).
- Recuerda documentar que `fail Exit { code: 2 }` sale con `1`, `pkg/tls` es pre-alpha no auditado y `--autonomous` ejecuta sin confirmación; limpia `tmp-*`, `review-phase0.*` y añade `.gitignore` (`target/`, `.blood/`) + `README.md` + `LICENSE`.
