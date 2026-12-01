# Manual Operativo — `AI_Portable`

Guía técnica en español para operar, ajustar, depurar y mantener la estación de inferencia local offline alojada en `AI_Portable/` (USB Ventoy / `exFAT` o carpeta local).

---

## 1. Arquitectura y Mapa del Directorio

### Estructura de archivos

| Ruta | Propósito |
| :--- | :--- |
| `.ventoyignore` | Archivo vacío de guardia: impide que el gestor de arranque Ventoy escanee esta carpeta al iniciar el PC. |
| `LICENSE` | Licencia MIT del código y documentación del repositorio (no incluye pesos de modelos de terceros). |
| `ai.sh` | Lanzador POSIX (`/bin/sh` estricto) para Linux, macOS, BSD y entornos Live/Rescate. Detecta hardware, crea sandbox efímero, gestiona colisiones de puertos y soporta staging en RAM (`--ram`). |
| `ai.bat` | Lanzador principal para Windows (CMD nativo). Funciona con doble clic sin requerir firma de scripts PowerShell (`MachinePolicy = AllSigned`) ni depender de `.ps1`. Comparte las mismas claves de `defaults.env` y flags que `ai.sh`. |
| `ai.ps1` | Lanzador alternativo en PowerShell para Windows 10/11 (requiere firma si el equipo aplica `MachinePolicy = AllSigned`). Comparte las mismas claves de `defaults.env` que `ai.sh` y `ai.bat`. |
| `config/defaults.env` | Parámetros por defecto compartidos y leídos de forma homogénea por los tres lanzadores (`ai.sh`, `ai.ps1`, `ai.bat`). |
| `config/system_prompts/*.txt` | Fuente única de verdad en texto plano para los perfiles de system prompt (`java_dam.txt`, `systems_engineer.txt`). En modo `server`, los lanzadores generan un `.json` efímero al vuelo y lo borran al salir. |
| `models/Llama-3.2-3B-Instruct-Q4_K_M.llamafile.exe` | Binario único políglota APE (*Actually Portable Executable*, `llamafile v0.9.2` + pesos GGUF V3 de 3.21B parámetros, `2,327,140,381` bytes / ~2.17 GiB). Excluido de Git. |
| `checksums/SHA256SUMS` | Manifiesto SHA-256 de detección de corrupción para los scripts núcleo (`ai.sh`, `ai.ps1`, `ai.bat`, `scripts/*.sh`). |
| `checksums/MODELS.SHA256` | Manifiesto SHA-256 separado para validar el binario del modelo (`models/*.llamafile.exe`) sin acoplarlo a cambios de documentación o configuración. |
| `scripts/verify.sh` | Suite automatizada de comprobación (integridad SHA-256, unicidad de prompts, arranque APE, inferencia CLI con validación de `OK`, limpieza del sandbox efímero y test HTTP real). |
| `scripts/api_client.sh` | Cliente CLI POSIX sin dependencias (`curl` + `awk`) con escape JSON completo (incluyendo caracteres de control `0x01..0x1f`) para consultar la API local. |
| `tests/` | Suite de pruebas automatizadas (`test_posix.sh` y `test_windows.ps1`) con binario simulado, ejecutada también en GitHub Actions. |
| `README.md` | Guía rápida técnica de referencia en inglés. |
| `MANUAL_DE_USO.md` | Este manual operativo completo. |

### Principios de diseño

1. **Binario único APE sin duplicación (`.llamafile.exe`)**:
   Un `llamafile` es un ejecutable políglota (cabecera DOS/MZ + script POSIX + contenedor ZIP con el modelo `.gguf`). La extensión `.llamafile.exe` permite ejecutarlo directamente en Windows sin duplicar `2.17 GiB`, mientras que en Linux/macOS/BSD `ai.sh` lo lanza mediante `sh "$MODEL_BIN"`.
2. **Sandbox efímero de disco (`AI_ZERO_TRACE="1"`)**:
   Por defecto, `llamafile` extrae librerías dinámicas (`ggml-cuda.so`, `ggml-rocm.so`, etc., hasta ~`129 MiB`) en `~/.llamafile`. Con `AI_ZERO_TRACE="1"`, los lanzadores redirigen `HOME` y `XDG_CACHE_HOME` (y `USERPROFILE`/`LOCALAPPDATA` en Windows) a un directorio temporal que se elimina automáticamente al salir, y añaden `--log-disable`. *(Ver Sección 7 para el alcance real y lo que este mecanismo **no** cubre).*
3. **Fuente única `.txt` para prompts y neutro por defecto**:
   Por defecto `AI_PROFILE="none"` y `AI_SYSTEM_PROMPT=""`, evitando imponer un prompt de otro dominio o idioma. Al elegir `--profile java_dam` o `--prompt archivo.txt`, el modo `server` convierte el `.txt` en un `.json` efímero y lo elimina al terminar.

### Flujo de ejecución

```text
  [Usuario] ---> ai.sh (POSIX) / ai.bat (CMD) / ai.ps1 (PowerShell)
                      |
                      +--> Lee las mismas 10 claves de config/defaults.env
                      +--> Selecciona binario en models/*.llamafile*
                      +--> Sonda Hardware:
                      |      * CPU: núcleos físicos reales (-t / -tb)
                      |      * RAM disponible: -c 2048 | 4096 | 8192
                      |      * GPU: NVIDIA/AMD/Metal o --gpu disable -ngl 0 --nocompile
                      |
                      +--> [Opcional --ram en Linux] Copia a /dev/shm (tmpfs)
                      +--> Crea sandbox efímero + [server con .txt] JSON efímero
                      |
                      v
             <binario>.llamafile.exe (127.0.0.1 por defecto; pledge() solo en Linux)
                      |
                      +--> Al salir o recibir señal:
                           limpieza de sandbox, JSON temporal y /dev/shm
```

---

## 2. Guía de Arranque por Sistema Operativo

> **Regla de oro en Linux/macOS/BSD**: Invoca siempre con `sh ai.sh` (no dependas de `./ai.sh`). El sistema de archivos `exFAT` suele montarse con `noexec` o interceptarse por Wine en ciertos escritorios; `sh` evita ambos problemas.

### Linux (Ubuntu, Debian, Fedora, Arch)
Abre una terminal en el directorio donde esté montado `AI_Portable` (habitualmente `/media/$USER/Ventoy/AI_Portable` o `/run/media/$USER/Ventoy/AI_Portable`):
```sh
cd /media/$USER/Ventoy/AI_Portable
sh ai.sh
# O con el perfil Java/DAM en español:
sh ai.sh server --profile java_dam
```

### Entornos Live / Rescate (`systemrescue`, Live ISO sin entorno gráfico)
En consolas TTY sin `DISPLAY` ni `WAYLAND_DISPLAY`, `AI_OPEN_BROWSER="auto"` activa `--nobrowser` automáticamente:
```sh
# Opción A: Chat interactivo directo en la TTY (perfil de ingeniería de sistemas)
sh ai.sh chat --profile systems_engineer

# Opción B: Cargar el modelo en RAM (/dev/shm) y consultar desde otra TTY
sh ai.sh server --ram --headless
```

### macOS (Apple Silicon e Intel)
```sh
cd /Volumes/Ventoy/AI_Portable
sh ai.sh
```
En Mac con Apple Silicon (`arm64`), `ai.sh` detecta `Darwin` + `arm64` y activa `--gpu apple -ngl 999` (Apple Metal). Para la RAM disponible, `ai.sh` consulta `vm_stat` (páginas libres, inactivas, especulativas y purgables) en lugar de la RAM física total.
> **Nota**: `pledge()` no existe en macOS (solo Linux).

### Windows 10 / 11 y WinPE
* **Doble clic**: Haz doble clic sobre `ai.bat` desde el Explorador de archivos. Arranca el servidor en CMD nativo (sin depender de archivos `.ps1`, por lo que funciona incluso con `MachinePolicy = AllSigned`).
* **Navegador en Windows**: Con `AI_OPEN_BROWSER="auto"` (valor por defecto), `ai.bat` y `ai.ps1` pasan `--nobrowser` automáticamente para evitar el aviso `failed to open ... explorer.exe` de `llamafile 0.9.2` en Windows. Abre manualmente `http://127.0.0.1:8080` en tu navegador (o fija `AI_OPEN_BROWSER="1"` si quieres intentar abrirlo automáticamente).
* **Desde CMD** (acepta los mismos flags que `ai.sh`):
  ```bat
  cd /d D:\AI_Portable
  ai.bat server --profile java_dam
  ai.bat chat --profile java_dam
  ai.bat cli -p "Explica que hace chkdsk /f" -n 128 --temp 0
  ```
* **Desde PowerShell** (solo si la política del equipo permite ejecutar `.ps1` o el script está firmado):
  ```powershell
  cd D:\AI_Portable
  .\ai.ps1 -Mode server -Profile java_dam
  .\ai.ps1 -Mode chat -Profile java_dam
  .\ai.ps1 -Mode cli -ExtraArgs @("-p", "Explica que hace chkdsk /f", "-n", "128", "--temp", "0")
  ```
* **Limitaciones medidas en Windows**:
  1. **Unidad extraíble (`D:`) frente a disco local (`C:`)**: Se ha observado que el mismo binario `.llamafile.exe` puede fallar con `Acceso denegado` (código `5`) al ejecutarse desde una unidad extraíble (`D:`) y arrancar con normalidad al copiarse a una ruta local en `C:`. Esto responde a directivas de denegación de ejecución en unidades extraíbles (GPO de almacenamiento extraíble), no necesariamente a AppLocker/WDAC si la ejecución en `C:` está permitida.
  2. **Sin `pledge()` en Windows**: El sandboxing de llamadas al sistema `pledge()` de Cosmopolitan/llamafile solo está implementado en Linux; en Windows el proceso se ejecuta sin `pledge()`.

### iOS (iPhone)
iOS impide ejecutar binarios externos desde USB por firma de código obligatoria (AMFI). Existen dos opciones:
1. **Vía Red Local / Hotspot (solo en red privada de confianza)**:
   ```sh
   sh ai.sh server --lan --headless
   ```
   Conecta el teléfono a la misma red privada y abre `http://<IP_DEL_EQUIPO>:8080`. *(Atención: `--lan` expone la API sin clave; ver Sección 7).*
2. **100% Offline dentro del iPhone (extrayendo el `.gguf`)**:
   ```sh
   unzip -j models/Llama-3.2-3B-Instruct-Q4_K_M.llamafile.exe \
     Llama-3.2-3B-Instruct-Q4_K_M.gguf -d models/
   ```
   Importa el `.gguf` (`1.88 GiB`) en una app compatible con `llama.cpp` (*PocketPal AI*, *LLM Farm*, etc.). No interfiere con los lanzadores, que solo filtran `*.llamafile*`.

---

## 3. Modos de Operación

### 1) Modo `server` (por defecto)
Levanta un servidor HTTP con Web UI de chat y API compatible con OpenAI:
```sh
sh ai.sh server
sh ai.sh server --profile java_dam --port 9000 --headless
```
* **Colisión de puertos**: Si el puerto inicial `P` está ocupado, los tres lanzadores (`ai.sh`, `ai.ps1`, `ai.bat`) prueban automáticamente hasta `P + 19` (no limitado a `8099`).
* **Cierre limpio**: Pulsa `Ctrl+C`. El lanzador detiene el servidor y borra el sandbox temporal y el JSON de prompt generado.

### 2) Modo `chat`
Sesión conversacional interactiva en terminal:
```sh
sh ai.sh chat --profile java_dam
```
Comandos internos útiles: `/clear` (borra historial manteniendo el prompt), `/forget` (elimina el mensaje más antiguo), `Ctrl+C` / `Ctrl+D` (cierre y limpieza).

### 3) Modo `cli`
Inferencia única por línea de comandos para automatización y tuberías (*pipelines*). Por defecto no inyecta prompt de sistema salvo que pases explícitamente `--profile` o `--prompt`:
```sh
sh ai.sh cli -p "Write a POSIX sh function to check if port 8080 is listening" -n 150 --temp 0 --no-display-prompt
```

### 4) Modo `verify` (POSIX)
Ejecuta [`scripts/verify.sh`](scripts/verify.sh):
```sh
sh ai.sh verify
```
Comprueba: `.ventoyignore`, ausencia de `.json` duplicados en `config/system_prompts/`, `checksums/SHA256SUMS` (scripts), `checksums/MODELS.SHA256` (si el modelo listado está presente), ejecución APE (`--version`), inferencia CLI verificando respuesta `OK`, ausencia de fugas en `/tmp/ai_portable.*` y `~/.llamafile`, y prueba HTTP contra `/health` y `/v1/chat/completions`.

---

## 4. Referencia de Flags y Tuning de Hardware

### Equivalencia de opciones (`ai.sh` / `ai.bat` / `ai.ps1`)

| `ai.sh` (POSIX) | `ai.bat` (Windows CMD) | `ai.ps1` (PowerShell) | Descripción |
| :--- | :--- | :--- | :--- |
| `server \| chat \| cli \| verify` | `server \| chat \| cli` | `-Mode server \| chat \| cli` | Modo de ejecución (`verify` exclusivo POSIX). |
| `--model SUBSTR` | `--model SUBSTR` | `-ModelFilter SUBSTR` | Selecciona el modelo en `models/` por subcadena. |
| `--port N` | `--port N` | `-Port N` | Puerto HTTP inicial en `server` (auto-fallback `+19`). |
| `--lan` | `--lan` | `-Lan` | Escucha en `0.0.0.0` (**sin autenticación**; emite aviso). |
| `--headless` | `--headless` | `-Headless` | No abre navegador automáticamente (`--nobrowser`). |
| `--ctx N` | `--ctx N` | `-Ctx N` | Ventana de contexto (`auto` o entero). |
| `--threads N` | `--threads N` | `-Threads N` | Hilos CPU (`auto` = núcleos físicos reales). |
| `--gpu MODO` | `--gpu MODO` | `-Gpu MODO` | `auto`, `disable`, `nvidia`, `amd` (`apple` solo macOS). |
| `--ram` | *(No aplica)* | *(No aplica)* | Copia el binario a `/dev/shm` (`tmpfs`, Linux). |
| `--profile NOMBRE` | `--profile NOMBRE` | `-Profile NOMBRE` | Perfil `config/system_prompts/<NOMBRE>.txt` o `none`. |
| `--prompt RUTA` | `--prompt RUTA` | `-Prompt RUTA` | Archivo `.txt` o `.json` personalizado (o `none`). |
| `--no-sandbox` | `--no-sandbox` | `-NoSandbox` | Usa caché persistente del host en lugar de sandbox efímero. |
| `-- <args>` | `-- <args>` | `-ExtraArgs @(...)` | Pasa flags nativas directamente a `llamafile`. |

### Reglas automáticas de Hardware (`auto`)

* **Hilos (`AI_THREADS="auto"`)**:
  Detecta núcleos físicos reales en Linux (`lscpu -p=CORE,SOCKET`), macOS (`sysctl -n hw.physicalcpu`) y Windows (`Win32_Processor.NumberOfCores` tanto en `ai.ps1` como en `ai.bat`, con fallback a `hilos_lógicos / 2`).
* **RAM disponible y contexto (`AI_CTX_SIZE="auto"`)**:
  Con `-c 8192`, `Llama-3.2-3B-Instruct-Q4_K_M` reserva aproximadamente **3,238 MiB = 3.16 GiB** en RAM según log de `llama.cpp` (`1,918 MiB` pesos + `896 MiB` KV cache + `424 MiB` compute buffer).
  Los tres lanzadores aplican la misma escala según RAM disponible:
  * RAM disponible `< 3500 MiB` → `-c 2048` (emite aviso).
  * RAM disponible `3500–5499 MiB` → `-c 4096`.
  * RAM disponible `>= 5500 MiB` → `-c 8192`.
* **GPU Smart-Probing (`AI_GPU_MODE="auto"`)**:
  Solo activa GPU offloading (`-ngl 999`) si detecta hardware y drivers funcionales en el host. Si no, pasa `--gpu disable -ngl 0 --nocompile` para evitar extraer librerías `.so`/`.dll`.

### Modo `--ram` (Staging en `/dev/shm`, Linux)
Copia el binario a RAM (`tmpfs`) antes de arrancar. Requiere `tamaño_binario + 256 MiB` libres en `/dev/shm` (aprox. `2.5 GiB` para el modelo de 3B). Acelera recargas posteriores respecto a lectura desde USB lento (el tiempo exacto depende de la velocidad del pendrive y de la caché de página del SO; no se incluye todavía un script de benchmark automatizado) y evita caídas `SIGBUS` si se desmonta el USB tras el arranque.

---

## 5. Personalización: Configuración, Prompts y Multi-Modelo

### Archivo [`config/defaults.env`](config/defaults.env)
Leído de forma consistente por `ai.sh`, `ai.ps1` y `ai.bat`:
```sh
AI_HOST="127.0.0.1"          # Cambia a "0.0.0.0" solo en redes privadas de confianza
AI_PORT="8080"               # Puerto inicial preferido
AI_DEFAULT_MODE="server"     # "server" | "chat" | "cli"
AI_GPU_MODE="auto"           # "auto" | "disable" | "nvidia" | "amd" | "apple"
AI_CTX_SIZE="auto"           # "auto" o fijo (2048, 4096, 8192, 16384)
AI_THREADS="auto"            # "auto" (núcleos físicos) o número fijo
AI_ZERO_TRACE="1"            # "1" = sandbox efímero + --log-disable; "0" = caché en host
AI_OPEN_BROWSER="auto"       # "auto" (--nobrowser en Windows/TTY), "0" (nunca), "1" (abrir)
AI_PROFILE="none"            # "none" | "java_dam" | "systems_engineer"
AI_SYSTEM_PROMPT=""          # Ruta a .txt/.json; sobrescribe AI_PROFILE si no está vacía
```

### Precedencia de System Prompts (fuente única `.txt`)
1. Flag `--prompt` / `-Prompt` (si es `none`, desactiva el prompt).
2. Flag `--profile` / `-Profile` (`config/system_prompts/<NOMBRE>.txt`, o `none`).
3. `AI_SYSTEM_PROMPT` en `config/defaults.env`.
4. `AI_PROFILE` en `config/defaults.env`.
5. Si ninguno aplica, `llamafile` arranca **sin system prompt forzado**.

En modo `server`, si el archivo resuelto es `.txt`, los tres lanzadores generan automáticamente un JSON válido `{"prompt": "..."}` en un archivo temporal y lo borran al salir. No mantengas archivos `.json` duplicados en `config/system_prompts/`.

### Cómo añadir más modelos
1. Guarda cualquier `.llamafile` en `models/` terminado en `.llamafile.exe`.
2. Si hay varios modelos en terminal interactiva, `ai.sh` y `ai.ps1` muestran un menú (respetando `--model`), o puedes filtrar directamente con `--model <subcadena>`.
3. Añade su hash a `checksums/MODELS.SHA256` si deseas validar su integridad con `sha256sum -c checksums/MODELS.SHA256`.

---

## 6. API Local Compatible con OpenAI

En modo `server` se expone `http://127.0.0.1:8080/v1/chat/completions`.

### Cliente CLI incluido ([`scripts/api_client.sh`](scripts/api_client.sh))
Solo requiere `curl` y `awk` POSIX. Escapa correctamente comillas, barras invertidas y caracteres de control (`0x01..0x1f`, incluidos `\b`, `\f`, `\t`, `\r`, `\n`), y muestra el cuerpo de error si el servidor devuelve HTTP 4xx/5xx:
```sh
# Consulta directa
sh scripts/api_client.sh "Diferencia entre ArrayList y LinkedList en Java"

# Entrada desde stdin (pipe)
git diff | sh scripts/api_client.sh

# Variables opcionales
AI_API_URL="http://127.0.0.1:8081/v1/chat/completions" \
AI_TEMPERATURE="0.0" \
AI_MAX_TOKENS="256" \
sh scripts/api_client.sh "Hola"
```

---

## 7. Seguridad, Alcance del Sandbox Efímero e Integridad

### Controles activos y límites reales

| Mecanismo | Qué hace / qué verifica | Qué NO cubre |
| :--- | :--- | :--- |
| **Bind local (`127.0.0.1`)** | Evita exposición en red por defecto. | Si usas `--lan`, `llamafile 0.9.2` **no tiene `--api-key`**: cualquier dispositivo en la red local puede usar la API sin autenticación. |
| **Sandbox efímero (`AI_ZERO_TRACE="1"`)** | Redirige `HOME`/`XDG_CACHE_HOME` (y `USERPROFILE`/`LOCALAPPDATA` en Windows) a un temporal borrado al salir y añade `--log-disable`. `verify.sh` comprueba que no queden `/tmp/ai_portable.*` ni se cree `~/.llamafile`. | Historial, caché y `localStorage` del navegador (`llamacpp_server_local_storage` de la Web UI), historial del shell, logs del sistema operativo, ni Windows Prefetch / Event Log / antivirus (Defender). |
| **Sandboxing `pledge()`** | Activo por defecto en **Linux** (no se pasa `--unsecure`). | **No existe en Windows ni en macOS** (en esos SO `llamafile` corre sin `pledge()`). |
| **Manifiestos `SHA256SUMS` y `MODELS.SHA256`** | Detectan corrupción accidental de archivos (ej. desmontajes sucios en `exFAT`). El hash del modelo está contrastado con Hugging Face (`models/README.md`). | Un archivo `SHA256SUMS` dentro del mismo repositorio **no prueba autenticidad ni protege frente a manipulación** sin firma externa (GPG/minisign). |

### Verificación y regeneración de checksums
* **Validar scripts núcleo** (rápido, sin re-hashear el modelo de 2.17 GiB):
  ```sh
  sha256sum -c checksums/SHA256SUMS
  ```
* **Validar binario del modelo**:
  ```sh
  sha256sum -c checksums/MODELS.SHA256
  ```
* **Regenerar `checksums/SHA256SUMS` tras modificar lanzadores o scripts**:
  ```sh
  sha256sum ai.sh ai.ps1 ai.bat scripts/api_client.sh scripts/verify.sh > checksums/SHA256SUMS
  ```

---

## 8. Troubleshooting (Resolución de Problemas)

| Síntoma | Causa raíz | Solución |
| :--- | :--- | :--- |
| `Permission denied`, `Exec format error` o se abre **Wine** en Linux | USB montado con `noexec` o `binfmt_misc` asocia cabeceras `MZ` a Wine. | Lanza siempre con `sh ai.sh`. |
| Windows: `failed to open ... explorer.exe` al arrancar `server` | `llamafile 0.9.2` intenta abrir el navegador si `AI_OPEN_BROWSER="1"`. | Deja `AI_OPEN_BROWSER="auto"` (o `"0"`) y abre `http://127.0.0.1:8080` manualmente. |
| Windows: `Acceso denegado` (código `5`) al ejecutar desde USB (`D:`), pero funciona en `C:` | Directiva del equipo que bloquea ejecución de `.exe` desde unidades extraíbles (`Removable`). | Copia `AI_Portable` a una ruta local autorizada en `C:` o ejecuta en un equipo sin bloqueo de medios extraíbles. |
| Respuestas en inglés o con sesgo hacia C/Linux al preguntar sobre Java | Perfil `systems_engineer` activo en `defaults.env` o por flag. | Usa `AI_PROFILE="none"` o `AI_PROFILE="java_dam"` (o `--profile java_dam`). |
| `Insufficient /dev/shm space` con `--ram` | Menos de `~2.5 GiB` libres en `/dev/shm`. | Comprueba `df -h /dev/shm` o arranca sin `--ram`. |
| `Killed` / OOM en equipos con poca RAM | Contexto demasiado alto para la RAM libre (con `-c 8192` requiere ~`3.16 GiB`). | Deja `AI_CTX_SIZE="auto"` o fuerza `--ctx 2048`. |
| `SHA-256 checksum mismatch` en `verify` | Modificaste un script sin regenerar `checksums/SHA256SUMS`, o hubo corrupción en `exFAT`. | Si editaste un script, regenera `checksums/SHA256SUMS`. Si falla `MODELS.SHA256`, vuelve a copiar el binario limpio. |

---

## 9. Cheat Sheet (Referencia Rápida)

```sh
# 1. Arranque estándar (Web UI + API en http://127.0.0.1:8080, sin prompt forzado)
sh ai.sh

# 2. Arranque con perfil Java/DAM en español
sh ai.sh server --profile java_dam

# 3. Arranque en RAM (/dev/shm) en Linux sin abrir navegador
sh ai.sh server --ram --headless

# 4. Exponer en red privada de confianza (aviso: sin autenticación)
sh ai.sh server --lan --headless

# 5. Chatbot interactivo en terminal (perfil sistemas o Java)
sh ai.sh chat --profile systems_engineer

# 6. Pregunta única determinista por CLI
sh ai.sh cli -p "Explain POSIX fork+exec" -n 150 --temp 0 --no-display-prompt

# 7. Consultar la API local desde otra terminal
sh scripts/api_client.sh "Explica que es una interfaz funcional en Java"

# 8. Seleccionar un modelo específico cuando hay varios en models/
sh ai.sh server --model Llama-3.2

# 9. Ejecutar suite de verificación y tests automatizados
sh ai.sh verify
sh tests/test_posix.sh

# 10. Regenerar checksums de scripts núcleo tras cambios
sha256sum ai.sh ai.ps1 ai.bat scripts/api_client.sh scripts/verify.sh > checksums/SHA256SUMS
```
