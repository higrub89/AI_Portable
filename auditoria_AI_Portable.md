# Auditoría de AI_Portable

Repositorio: https://github.com/higrub89/AI_Portable · Fecha: 1 de diciembre de 2026
Prioridad = valoración de impacto. "Verificación" indica si el hallazgo está comprobado.

## Hallazgos

| ID | Hallazgo | Prioridad | Verificación | Fase | Estado |
|---|---|---|---|---|---|
| 1 | El prompt de sistema es de ingeniería de sistemas, en inglés | Alta | Verificado en código | Prueba previa / 2 | Resuelto (neutro por defecto + perfil `java_dam`) |
| 2 | Los lanzadores no se comportan igual y no como documenta el manual | Alta | Verificado | 1 | Resuelto (`ai.sh`, `ai.ps1`, `ai.bat` unificados + tests) |
| 3 | El `.json` y el `.txt` del prompt han divergido | Media | Verificado | 1 | Resuelto (fuente única `.txt` + JSON efímero en `server`) |
| 4 | Afirmaciones sin respaldo medible ("zero-trace", "cryptographic") | Media | Verificado | 1 | Resuelto (alcance y exclusiones documentados) |
| 5 | El hash del modelo sigue sin contrastarse con el de Hugging Face | Alta | Verificado contra HF API | 1 | Resuelto (coincidencia exacta anotada en `models/README.md`) |
| 6 | Cifras sueltas del manual | Baja | Verificado el cálculo | 1 | Resuelto (`3,238 MiB = 3.16 GiB` corregido y benchmark acotado) |
| 7 | `--lan` abre la API a la red sin clave | Media | Verificado (`llamafile 0.9.2` no tiene `--api-key`) | 1 | Resuelto (aviso de seguridad en los 3 lanzadores + manual) |
| 8 | `AI_OPEN_BROWSER=1` por defecto | Baja | Verificado | 1 | Resuelto (`AI_OPEN_BROWSER="auto"` → `--nobrowser` en Windows/TTY) |
| 9 | El manual cubre mal Windows | Media | Verificado | 1 | Resuelto (documentado `D:` vs `C:`, ausencia de `pledge()` y `explorer.exe`) |
| 10 | Higiene del repo público | Media | Verificado | 1 | Resuelto (`LICENSE` MIT, rutas limpiadas, git noreply local) |

## Hallazgos adicionales de ingeniería detectados y corregidos

| ID | Hallazgo adicional | Archivo | Resolución |
|---|---|---|---|
| 11 | Límite fijo `8099` al buscar puerto libre (fallaba con `--port 9000` o `18080` ocupado) | `ai.sh` | Sustituido por ventana relativa `PORT .. PORT+19` en los 3 lanzadores |
| 12 | `is_port_busy()` usaba `netstat -ltn` (no válido en macOS) | `ai.sh` | Añadido soporte `lsof` / `netstat -an -p tcp` en macOS |
| 13 | Menú interactivo de `select_model()` ignoraba `MODEL_FILTER` y no validaba la entrada | `ai.sh` | Aplicado `model_matches_filter` en el menú y validación de rango |
| 14 | `detect_avail_ram_mib()` en macOS devolvía RAM física total (`hw.memsize`), no disponible | `ai.sh` | Cálculo de RAM disponible vía `vm_stat` con fallback seguro |
| 15 | `SHA256SUMS` acoplaba scripts, docs y el binario de 2.17 GiB en un solo manifiesto | `checksums/SHA256SUMS` | Separado en `checksums/SHA256SUMS` (scripts núcleo) y `checksums/MODELS.SHA256` |
| 16 | `verify.sh` no validaba que la salida CLI contuviera `OK` ni comprobaba `~/.llamafile` | `scripts/verify.sh` | Añadidas comprobaciones de contenido `OK`, `~/.llamafile` y unicidad `.txt` |
| 17 | `api_client.sh` no escapaba caracteres de control (`\f`, `\b`, `0x01..0x1f`) y ocultaba errores HTTP | `scripts/api_client.sh` | Escape completo `0x01..0x1f` en `awk` POSIX + reporte de código y cuerpo HTTP |

### Detalle de verificaciones clave

* **Hallazgo 5 (Hash de Hugging Face)**: Contrastado el `2026-12-01` contra la API LFS de `mozilla-ai/Llama-3.2-3B-Instruct-llamafile` (`Llama-3.2-3B-Instruct-Q4_K_M.llamafile`) y contra `Get-FileHash` del archivo local:
  * Tamaño exacto: `2,327,140,381` bytes
  * SHA-256: `7b2d41c8ea2b6bb6d68ea0dbf025a85f6e5949a6b322e6efed353460958a032d` (coincidencia exacta).
* **Hallazgo 7 y capacidades de `llamafile 0.9.2`**: Inspeccionadas las páginas de manual embebidas en el binario (`llama.cpp/main/main.1.asc` y `llamafile/server/main.1.asc`) y `llama.cpp/server/public/index.html`:
  * `--server` **no** implementa `--api-key`; sí implementa `--path PUBLIC_PATH` (por defecto `/zip/llama.cpp/server/public`).
  * `pledge()` solo está soportado en Linux (confirmado en `llamafile/server/main.1.asc`).
  * `index.html` usa `localStorage` (`llamacpp_server_local_storage`), documentado en la sección de exclusiones del sandbox.

## Plan

| Fase | Tarea | Criterio medible | Estado |
|---|---|---|---|
| 1 | Una sola fuente `.txt` para el prompt | Sin `.json` duplicados; conversión efímera validada por tests | Completado |
| 1 | Los tres lanzadores leen las mismas claves de `defaults.env` | Tests automatizados comprueban paridad efectiva | Completado |
| 1 | Banco de pruebas con llamafile simulado y GitHub Actions | `tests/test_posix.sh`, `tests/test_windows.ps1` y `.github/workflows/ci.yml` | Completado |
| 1 | Reescribir "zero-trace" y "cryptographic" | Documentado lo que `verify.sh` verifica y lo que no cubre | Completado |
| 1 | `LICENSE` y limpieza de rutas y metadatos | `LICENSE` MIT añadido, rutas personales eliminadas, email noreply en repo | Completado |
| 2 | Perfil `java_dam` seleccionable con `AI_PROFILE` / `--profile` | `config/system_prompts/java_dam.txt` listo; `AI_PROFILE="none"` por defecto | Completado |
| 2 | Página de chat propia con valores por defecto fijos (`--path`) | `web/index.html` autocontenida (sin `localStorage`, SSE, Markdown seguro, `temp=0.2`/`max=1024`) + `AI_WEB_PATH`/`--ui` en los 3 lanzadores | Completado |
| 2 | Banco de ejercicios Java con comprobación automática | `benchmarks/java_dam/` (3 PROG + 3 PSP con `javac21`/`java21`); `Llama-3.2-3B`: **1/6** (PROG 0/3, PSP 1/3) · `Qwen2.5-Coder-3B`: **3/6** (PROG 2/3, PSP 1/3; 0 `FAIL_TEST`, 0 `TIMEOUT`) | Completado |
| 3 | RAG sobre la documentación del DAM | Solo si el banco demuestra que el cuello de botella es conocimiento y no razonamiento | Pendiente |
