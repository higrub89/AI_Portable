# Registro de Sesión — Fase 2 y Evaluación `Qwen2.5-Coder-3B`

Fecha: 2026-12-15  
Repositorio: `https://github.com/higrub89/AI_Portable` (rama `main`)  
Objetivo de este documento: dejar trazabilidad completa del trabajo realizado en Fase 2 y de la evaluación de `Qwen2.5-Coder-3B-Instruct`, para continuar los ajustes desde un equipo personal tras `git pull`.

---

## 1. Cambios incluidos en este commit

| Área | Archivos | Descripción |
|---|---|---|
| **Web UI propia (sin `localStorage`)** | `web/index.html`, `config/defaults.env`, `ai.sh`, `ai.ps1`, `ai.bat` | Interfaz autocontenida con SSE, Markdown seguro y valores fijos (`temp=0.2`, `max_tokens=1024`), seleccionable con `AI_WEB_PATH` / `--ui` / `-Ui` (`builtin` / `none` para fallback). |
| **Tests de lanzadores** | `tests/test_posix.sh`, `tests/test_windows.ps1` | Cobertura añadida para `AI_WEB_PATH` / `--ui` y paridad entre lanzadores. |
| **Benchmark automatizado DAM Java 21** | `benchmarks/java_dam/run_benchmark.ps1`, `cases.json`, `tests/*.java`, `last_results.json` | 6 ejercicios (3 PROG + 3 PSP) compilados y ejecutados con JDK 21 (`javac`/`java`). Añadido `-ModelFilter` para elegir modelo cuando hay varios `.llamafile.exe` en `models/` y sanitización de rutas temporales en los errores de compilación. |
| **Trazabilidad de modelos y auditoría** | `checksums/SHA256SUMS`, `checksums/MODELS.SHA256`, `models/README.md`, `auditoria_AI_Portable.md`, `REGISTRO_SESION_FASE2.md` | Checksums actualizados y documentación reproducible del empaquetado oficial de `Qwen2.5-Coder-3B`. |

---

## 2. Empaquetado oficial de `Qwen2.5-Coder-3B-Instruct`

> **Nota**: Los binarios `.llamafile.exe` / `.gguf` están excluidos de Git (`.gitignore`). Al hacer `git pull` en otro equipo, hay que descargar o reconstruir el binario dentro de `models/`.

### Por qué se empaquetó desde fuentes oficiales
- No existe un repositorio oficial `mozilla-ai/Qwen2.5-Coder-3B-Instruct-llamafile` en Hugging Face.
- El único precompilado 3B disponible en Hugging Face (`Bojun-Feng/Qwen2.5-Coder-3B-Instruct-GGUF-llamafile`) es de un tercero y embebe una compilación no oficial de `llamafile` (commit `29b5f27`).
- En su lugar se ensambló un ejecutable APE 100 % trazable combinando el runtime oficial `mozilla-ai/llamafile` `0.9.3` (última versión 0.9.x 100 % compatible con `--server`, `--path`, `--system-prompt-file`, `--gpu`, `--nocompile` y `--log-disable`) con los pesos GGUF oficiales de Qwen.
  - *Nota técnica sobre `llamafile 0.10.x`*: a partir de `0.10.0` usa un nuevo sistema de compilación alineado con `llama.cpp` moderno que cambia/elimina flags clásicos como `--system-prompt-file`. Mantener `0.9.3` garantiza compatibilidad exacta con `ai.sh`, `ai.ps1` y `ai.bat`.

### Artefactos y hashes verificados

| Artefacto | Origen oficial | Tamaño (bytes) | SHA-256 |
|---|---|---:|---|
| `qwen2.5-coder-3b-instruct-q4_k_m.gguf` | `Qwen/Qwen2.5-Coder-3B-Instruct-GGUF` (HF) | `2,104,932,800` | `724fb256bec1ff062b2f65e4569e871ad2e95ab2a3989723d1769c54294730b7` *(coincide 100 % con LFS OID)* |
| `llamafile-0.9.3` | `mozilla-ai/llamafile` release `0.9.3` (GitHub) | `307,741,491` | `c62b303d2fa6ca6829f10cf9b3c9bfae38a28182eacea92502a399b90547b24b` |
| `zipalign-0.9.3` | `mozilla-ai/llamafile` release `0.9.3` (GitHub) | `694,446` | `d5f6d54de80f2e9f0546517752db49771a0f9791c45d66f1436ae7d13900c8c3` |
| **`models/Qwen2.5-Coder-3B-Instruct-Q4_K_M.llamafile.exe`** | Resultado de `zipalign-0.9.3 -j -0` | `2,412,730,405` (2.25 GiB) | `52e553d829344305c97bcd1fde2f7e78b549c44ed6989569a5b656db557b4b71` |

### Cómo reproducirlo en el equipo personal

#### Windows (PowerShell 7)
```powershell
$tmp = Join-Path $env:TEMP "build_qwen3b"
New-Item -ItemType Directory -Path $tmp -Force | Out-Null

curl.exe -fL -o "$tmp\zipalign-0.9.3.exe" "https://github.com/mozilla-ai/llamafile/releases/download/0.9.3/zipalign-0.9.3"
curl.exe -fL -o "$tmp\llamafile-0.9.3"    "https://github.com/mozilla-ai/llamafile/releases/download/0.9.3/llamafile-0.9.3"
curl.exe -fL -o "$tmp\qwen2.5-coder-3b-instruct-q4_k_m.gguf" "https://huggingface.co/Qwen/Qwen2.5-Coder-3B-Instruct-GGUF/resolve/main/qwen2.5-coder-3b-instruct-q4_k_m.gguf"

# Verificar SHA-256 del GGUF
(Get-FileHash "$tmp\qwen2.5-coder-3b-instruct-q4_k_m.gguf" -Algorithm SHA256).Hash.ToLower()
# Esperado: 724fb256bec1ff062b2f65e4569e871ad2e95ab2a3989723d1769c54294730b7

# Crear .args (UTF-8 sin BOM, fin de línea LF)
[System.IO.File]::WriteAllText("$tmp\.args", "-m`nqwen2.5-coder-3b-instruct-q4_k_m.gguf`n--gpu`nauto`n", [System.Text.UTF8Encoding]::new($false))

# Empaquetar sin extensión .exe (evita bloqueos de Windows Defender durante la escritura) y mover a models/
Copy-Item "$tmp\llamafile-0.9.3" "$tmp\Qwen2.5-Coder-3B-Instruct-Q4_K_M.llamafile" -Force
& "$tmp\zipalign-0.9.3.exe" -v -j -0 "$tmp\Qwen2.5-Coder-3B-Instruct-Q4_K_M.llamafile" "$tmp\qwen2.5-coder-3b-instruct-q4_k_m.gguf" "$tmp\.args"
Move-Item "$tmp\Qwen2.5-Coder-3B-Instruct-Q4_K_M.llamafile" ".\models\Qwen2.5-Coder-3B-Instruct-Q4_K_M.llamafile.exe" -Force
Remove-Item $tmp -Recurse -Force
```

#### Linux / macOS
```sh
mkdir -p /tmp/build_qwen3b && cd /tmp/build_qwen3b
curl -fL -o zipalign-0.9.3 https://github.com/mozilla-ai/llamafile/releases/download/0.9.3/zipalign-0.9.3
curl -fL -o llamafile-0.9.3 https://github.com/mozilla-ai/llamafile/releases/download/0.9.3/llamafile-0.9.3
curl -fL -o qwen2.5-coder-3b-instruct-q4_k_m.gguf https://huggingface.co/Qwen/Qwen2.5-Coder-3B-Instruct-GGUF/resolve/main/qwen2.5-coder-3b-instruct-q4_k_m.gguf
chmod +x zipalign-0.9.3 llamafile-0.9.3
printf -- '-m\nqwen2.5-coder-3b-instruct-q4_k_m.gguf\n--gpu\nauto\n' > .args
cp llamafile-0.9.3 Qwen2.5-Coder-3B-Instruct-Q4_K_M.llamafile.exe
./zipalign-0.9.3 -v -j -0 Qwen2.5-Coder-3B-Instruct-Q4_K_M.llamafile.exe qwen2.5-coder-3b-instruct-q4_k_m.gguf .args
mv Qwen2.5-Coder-3B-Instruct-Q4_K_M.llamafile.exe /RUTA/A/AI_Portable/models/
rm -rf /tmp/build_qwen3b
```

*(Nota Windows: la primera ejecución de un `.exe` nuevo de >2 GiB puede tardar ~1 minuto en arrancar mientras Windows Defender completa el análisis inicial; las ejecuciones posteriores arrancan en segundos).*

### Alternativas oficiales precompiladas (si el PC personal tiene más RAM / GPU)
- `mozilla-ai/Qwen3-4B-llamafile` → `Qwen_Qwen3-4B-Q4_K_M.llamafile` (2.61 GiB, Apache 2.0)
- `mozilla-ai/Qwen2.5.1-Coder-7B-Instruct-llamafile` → `Qwen2.5.1-Coder-7B-Instruct-Q4_K_M.llamafile` (4.65 GiB, Apache 2.0)

---

## 3. Resultados del Benchmark DAM Java 21 (`profile=java_dam`)

Parámetros comunes: `temperature=0.1`, `max_tokens=1024`, `timeout=15s`, ejecución CPU (`-Gpu disable`, contexto automático) con JDK 21.

### Comparativa completa

| Caso | Módulo | `Llama-3.2-3B` (base) | Tiempo (`Llama`) | `Qwen2.5-Coder-3B` | Tiempo (`Qwen`) | Diagnóstico del fallo (`Qwen2.5-Coder-3B`) |
|---|---|---|---:|---|---:|---|
| `prog_01_inventario` | PROG | `FAIL_TEST` (NPE en `Comparator`) | 24.34 s | **PASS** | 25.71 s | — |
| `prog_02_parser_csv` | PROG | `FAIL_TEST` (NPE con lista `null`) | 25.57 s | **PASS** | 34.99 s | — |
| `prog_03_ficheros_nio` | PROG | `FAIL_COMPILE` (`Files.FilesReader`) | 13.34 s | `FAIL_COMPILE` | 18.88 s | `try (var lines = Files.readAllLines(...))` — `List<String>` no implementa `AutoCloseable` (debería usar `Files.lines(...)` o asignar fuera del `try-with-resources`). |
| `psp_01_contador_seguro` | PSP | **PASS** | 22.47 s | **PASS** | 41.14 s | — |
| `psp_02_pool_callable` | PSP | `TIMEOUT` (deadlock >15 s) | 34.41 s | `FAIL_COMPILE` | 34.02 s | `cannot find symbol: class ArrayList` — omitió `import java.util.ArrayList;`. |
| `psp_03_eco_tcp` | PSP | `FAIL_COMPILE` (`throw new Exception`) | 29.32 s | `FAIL_COMPILE` | 54.66 s | `unreported exception Exception` — lanzó `new Exception(...)` dentro del hilo/lambda sin declarar ni envolver en `UncheckedIOException`/`RuntimeException`. |
| **TOTAL** | **6 casos** | **1/6** (PROG 0/3, PSP 1/3) | **149.45 s** | **3/6** (PROG 2/3, PSP 1/3) | **209.40 s** | **0 `FAIL_TEST`, 0 `TIMEOUT`, 3 `FAIL_COMPILE` menores** |

### Conclusiones clave
1. **Salto de 1/6 → 3/6**: `Qwen2.5-Coder-3B` elimina por completo los fallos de lógica en tiempo de ejecución (`FAIL_TEST`) y el deadlock en concurrencia (`TIMEOUT`).
2. **Cuello de botella identificado**: los 3 fallos restantes son descuidos mecánicos de compilación Java (`import` olvidado, `try-with-resources` sobre `List`, checked exception sin capturar), **no falta de conocimiento del temario DAM**. Por tanto, **Fase 3 (RAG)** sigue sin ser prioritaria mientras no se resuelvan primero estos errores de compilación.

---

## 4. Próximos pasos sugeridos en el equipo personal

1. **Sincronizar repositorio**:
   ```sh
   git pull origin main
   ```
2. **Colocar/generar el modelo en `models/`** (ver Sección 2) y verificar integridad:
   ```sh
   sha256sum -c --ignore-missing checksums/MODELS.SHA256
   ```
3. **Ajustar `config/system_prompts/java_dam.txt`** con 2–3 reglas breves y comprobables para los 3 fallos mecánicos detectados:
   - Incluir **todos los `import` explícitos** necesarios (`java.util.*`, `java.nio.file.*`, `java.util.concurrent.*`, `java.net.*`, etc.).
   - Usar `try-with-resources` **solo** con recursos `AutoCloseable` (`BufferedReader`, `Stream` de `Files.lines`, `ServerSocket`, `Socket`; nunca `Files.readAllLines`).
   - No lanzar excepciones comprobadas (`Exception`/`IOException`) no declaradas en la firma o dentro de `Runnable`/`Thread` (capturarlas o envolverlas en `RuntimeException`/`UncheckedIOException`).
4. **Re-ejecutar el benchmark y comparar**:
   ```powershell
   .\benchmarks\java_dam\run_benchmark.ps1 -ModelFilter "Qwen2.5-Coder" -SaveReport
   ```
5. **(Opcional en equipo con ≥16 GiB RAM libre o GPU)** Probar `mozilla-ai/Qwen3-4B-llamafile` (2.61 GiB) o `mozilla-ai/Qwen2.5.1-Coder-7B-Instruct-llamafile` (4.65 GiB) contra el mismo benchmark para medir el techo de puntuación en local.
6. **Validar tests y checksums antes de cada push**:
   ```powershell
   .\tests\test_windows.ps1
   ```
   ```sh
   sh tests/test_posix.sh
   sha256sum -c checksums/SHA256SUMS
   ```
