Revisión contra [PLAN.md](file:///mnt/hdd/work/hemo/PLAN.md), el repo y los `blood map`/`blood guide` de `0.0.22`:

### 1. Errores y riesgos en lo hecho/decidido

- **Faltan `caps` explícitos (regla de [PLAN.md](file:///mnt/hdd/work/hemo/PLAN.md#L287) incumplida):** [pkg/core/package.blood](file:///mnt/hdd/work/hemo/pkg/core/package.blood) y [app/cli/package.blood](file:///mnt/hdd/work/hemo/app/cli/package.blood) omiten `caps`, lo que en Blood concede todas las capacidades que pidan sus `needs`. Añadir `caps: []` a `hemo.core` y `caps` explícitos a `hemo.cli` hoy. Además, [pkg/spike/package.blood](file:///mnt/hdd/work/hemo/pkg/spike/package.blood) vive bajo `pkg/*` (entra en el workspace); sacarlo o retirarlo al cerrar Fase 0 y revisar si `http` realmente necesita `.Process` en `Dep.caps`.
- **`write_durable` ≠ `fdatasync` en append:** `std.sys.Fs.write_durable(path, bytes, mode)` reescribe el archivo completo, no sincroniza un `Fd` abierto en append. Para el JSONL de Fase 3 sí existe sin FFI `std.os.sync_ordered(fd)` / `sync_as` / `sync_dir`, **pero** requieren `needs { std.os.Libc }` (no solo `std.sys.Fs`, y `MemFs` no los cubre). Mantén `service Storage` + `MemStorage`.
- **TLS nativo y defaults de `StreamConfig`:** `blood guide packages` advierte que `tls` es pre-alpha no auditado. Aceptado para v0, pero aísla `http` tras `service HttpStream` y fija `package.lock`. Ojo: `StreamConfig` (`allow_http: false`, `allow_private_ips: false`) bloqueará Ollama/mock loopback salvo que los actives explícitamente.
- **`--autonomous` fuera de [PLAN.md](file:///mnt/hdd/work/hemo/PLAN.md):** documentarlo en §3.5/§4.3/§7.1 y garantizar por contrato que `.hemo/config.toml` **no** pueda activarlo y si la lista `deny` sigue ganando sobre `--autonomous`.
- **Detalles de [net.blood](file:///mnt/hdd/work/hemo/pkg/spike/net.blood):** `x-opencode-session` está fijo ([L16](file:///mnt/hdd/work/hemo/pkg/spike/net.blood#L16)) — en `provider` debe generarse por sesión. El `catch` ([L39-L44](file:///mnt/hdd/work/hemo/pkg/spike/net.blood#L39-L44)) traga el error devolviendo `0` (imprime el tipo de error con su propio brazo).

### 2. Ajustes a la Fase 1 mínima

El alcance está bien, con 3 cambios:
1. **No uses `http.stream_request_sse` en `pkg/provider`:** provee `std.tasks.Tasks.Deterministic` internamente, así que no permite cancelación cross-thread real. Entra directo con `HttpStream.open_with_cancel` + `next_sse_with_cancel`/`for_each_sse_with_cancel` y pruébalo contra un mock loopback en `blood test` para cerrar el pendiente de `Esc` antes de Fase 4.
2. **No reescribas el escáner SSE de bytes:** `http` ya entrega `SseEvent` parseado (WHATWG §9.2.6). `pkg/provider` solo debe parsear el JSON de `ev.data` (y cortar en `"[DONE]"`).
3. **Omite `resume` placeholder** (o que salga con error explícito `!= 0` indicando no implementado) y fija `caps: []` + `service ModelProvider` desde el día 1.

### 3. Trampas de Blood 0.0.22 para `pkg/core` y `pkg/provider`

- **`std.SecureMap.new()` rompe `caps: []`:** su firma real es `needs { std.sys.Random } fails { std.sys.IoError }`. En `hemo.core` usa `SecureMap.with_key(key: std.crypto.SipKey)` pasando la clave desde el host (o fija en tests).
- **`std.json.Cursor` vs `Pull`:** `Cursor.as_str()` aloca `str` decodificado; `as_str_raw()` devuelve `[u8]` **sin desescapar** (`\n`, `\"`, `\uXXXX`). Para streaming sin allocs por token con escapes correctos usa `Cursor.to_pull()` + `Pull.read_str_bytes(mut scratch)`. Ojo con `null` en OpenAI SSE (`delta.content: null`, `finish_reason: null`).
- **`service`, `Sink` y `Subscription`:**
  - `std.sync.Sink<T>` es `linear struct`; los layers no aceptan `mut` (`layer_captures_borrow`). Si un `service` rechaza parámetros `linear`, usa API pull (`open_stream` → `next_event`).
  - **`Subscription` no existe** en `pkg/tui`/`pkg/terminal`: en Fase 4 usa `terminal.WakeChannel.open()` (single-owner por proceso; cerrar siempre incluso si falla) + `wch.waker()` + `std.sync.Channel`.
- **`CancelSource.token(s)` es `from { s }` (borrow):** comparte entre hilos con `CancelSource.share(s)` y pide `.token()` dentro del worker (`CancelSource.close(move s)` al salir).
- **Catch-all y tests:** solo un catch-all que mezcla varios tipos impide leer `e`; da un brazo por tipo (`http.ClientError`, `std.sys.IoError { path, kind }`). Reserva `blood build --release` (45–95 s) para cerrar hitos e itera con `blood check && blood test`.
