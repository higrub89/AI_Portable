# Manual Operativo — `AI_Portable`

Guía técnica completa en español para operar, ajustar, depurar y mantener la estación de inferencia local offline alojada en `AI_Portable/` (USB Ventoy / `exFAT`).

---

## 1. Arquitectura y Mapa del USB

### Estructura de archivos

| Ruta | Propósito |
| :--- | :--- |
| `.ventoyignore` | Archivo vacío de guardia: impide que el gestor de arranque Ventoy escanee esta carpeta al iniciar el PC. |
| `ai.sh` | Lanzador maestro POSIX (`/bin/sh` estricto). Detecta hardware, aísla el entorno, gestiona puertos y soporta staging en RAM (`--ram`). |
| `ai.bat` | Lanzador principal para Windows (CMD nativo). Funciona con doble clic sin depender de PowerShell (evita bloqueos `AllSigned` y funciona en WinPE), lee `defaults.env`, detecta hardware/GPU y crea sandbox efímero en `%TEMP%`. |
| `ai.ps1` | Lanzador alternativo en PowerShell para Windows 10/11 (requiere firma si el equipo aplica `MachinePolicy = AllSigned`). |
| `config/defaults.env` | Parámetros por defecto compartidos por los lanzadores (`127.0.0.1:8080`, `AI_ZERO_TRACE=1`, etc.). |
| `config/system_prompts/systems_engineer.json` | System prompt por defecto en formato JSON (exigido por el modo `server`). |
| `config/system_prompts/systems_engineer.txt` | System prompt por defecto en texto plano (usado en modo `chat`). |
| `models/Llama-3.2-3B-Instruct-Q4_K_M.llamafile.exe` | Binario único políglota APE (*Actually Portable Executable*, `llamafile v0.9.2` + pesos GGUF V3 de 3.21B parámetros, 2.17 GiB). |
| `checksums/SHA256SUMS` | Manifiesto criptográfico SHA-256 para detectar corrupción silenciosa o desmontajes sucios en `exFAT`. |
| `scripts/verify.sh` | Suite automatizada de autodiagnóstico (integridad, inferencia CLI, API HTTP y auditoría zero-trace). |
| `scripts/api_client.sh` | Cliente CLI POSIX sin dependencias (`curl` + `awk`) para consultar la API local desde terminal o pipes. |
| `README.md` | Guía rápida técnica de referencia en inglés. |
| `MANUAL_DE_USO.md` | Este manual operativo completo. |

### Principios de diseño

1. **Binario único APE sin duplicación (`.llamafile.exe`)**:
   Un `llamafile` es un ejecutable políglota (cabecera DOS/MZ + script POSIX + contenedor ZIP con el modelo `.gguf`). La extensión `.llamafile.exe` permite ejecutarlo directamente en Windows sin copiar otros `2.17 GiB`, mientras que en Linux/macOS/BSD `ai.sh` lo lanza mediante `sh "$MODEL_BIN"`.
2. **Rastro cero (*Zero-Trace*)**:
   Por defecto, `llamafile` extrae librerías dinámicas (`ggml-cuda.so`, `ggml-rocm.so`, etc., hasta `129 MiB`) en `~/.llamafile` del equipo anfitrión. Con `AI_ZERO_TRACE=1`, los lanzadores redirigen `HOME`/`XDG_CACHE_HOME` (o `USERPROFILE`/`LOCALAPPDATA` en Windows) a un directorio temporal que se destruye automáticamente al salir.

### Flujo de ejecución (diagrama ASCII)

```text
  [Usuario] ---> ai.sh (POSIX) / ai.bat + ai.ps1 (Windows)
                      |
                      +--> Lee config/defaults.env
                      +--> Selecciona binario en models/*.llamafile*
                      +--> Sonda Hardware:
                      |      * CPU: nucleos fisicos reales (-t / -tb)
                      |      * RAM: MemAvailable -> -c 2048 | 4096 | 8192
                      |      * GPU: NVIDIA/AMD/Metal o --gpu disable -ngl 0 --nocompile
                      |
                      +--> [Opcional --ram] Copia a /dev/shm (tmpfs)
                      +--> Crea sandbox efimero (/tmp/ai_portable.XXXXXX)
                      |
                      v
             sh <binario>.llamafile.exe (pledge() activo, 127.0.0.1)
                      |
                      +--> Al salir o recibir SIGINT/SIGTERM:
                           trap cleanup -> reenvia SIGTERM + borra sandbox y /dev/shm
```

---

## 2. Guía de Arranque por Sistema Operativo

> **Regla de oro en Linux/macOS/BSD**: Invoca siempre con `sh ai.sh` (nunca dependas únicamente de `./ai.sh`). El sistema de archivos `exFAT` suele montarse con permisos `noexec` o interceptarse por Wine en ciertos escritorios; `sh` evita ambos problemas.

### Linux (Ubuntu, Debian, Fedora, Arch)
Abre una terminal en el directorio del USB (habitualmente `/media/$USER/Ventoy/AI_Portable` o `/run/media/$USER/Ventoy/AI_Portable`):
```sh
cd /media/$USER/Ventoy/AI_Portable
sh ai.sh
```
Esto inicia el servidor web en `http://127.0.0.1:8080` y abre la interfaz de chat en el navegador predeterminado.

### Entornos Live / Rescate (`systemrescue-13.02`, Live ISO sin entorno gráfico)
En consolas TTY sin navegador ni servidor X/Wayland:
```sh
# Opción A: Chat interactivo directo en la TTY
sh ai.sh chat

# Opción B: Cargar el modelo en RAM (/dev/shm), modo headless y consultar desde otra TTY
sh ai.sh server --ram --headless
```
Útil para consultar comandos de `fdisk`/`parted`/`fsck`/`grub-install`/`nftables` o analizar logs locales 100% offline.

### macOS (Apple Silicon M1–M4 e Intel)
En terminal de macOS (puede requerir `xattr` limpio si Gatekeeper bloquea algún wrapper, aunque la ejecución vía `sh` evita el bloqueo del Finder):
```sh
cd /Volumes/Ventoy/AI_Portable
sh ai.sh
```
En Mac con Apple Silicon (`arm64`), `ai.sh` detecta `Darwin` + `arm64` y activa automáticamente `--gpu apple -ngl 999` para acelerar la inferencia con **Apple Metal**.

### Windows 10 / 11 y WinPE (`HBCD_PE`)
* **Doble clic**: Haz doble clic sobre `ai.bat` desde el Explorador de archivos. Arrancará el servidor web local en CMD nativo (sin depender de PowerShell ni verse afectado por políticas `AllSigned`) y abrirá el navegador automáticamente. Si ocurriese algún error, la ventana permanecerá pausada para poder leer el diagnóstico.
* **Desde CMD** (con selección de modo y argumentos extra):
  ```bat
  cd /d D:\AI_Portable
  ai.bat server
  ai.bat chat
  ai.bat cli -p "Explica que hace chkdsk /f" -n 128 --temp 0
  ```
* **Desde PowerShell** (solo si el equipo permite ejecutar scripts `.ps1` sin firma o si `ai.ps1` está firmado):
  ```powershell
  cd D:\AI_Portable
  .\ai.ps1 -Mode server
  .\ai.ps1 -Mode chat
  .\ai.ps1 -Mode cli -ExtraArgs @("-p", "Explica que hace chkdsk /f", "-n", "128", "--temp", "0")
  ```

### iPhone 17 (iOS)
iOS impide ejecutar binarios externos desde USB por firma de código obligatoria (AMFI) y ausencia de shell POSIX abierto. Existen **dos formas operativas** de usar el modelo con tu iPhone 17:

1. **Vía Red Local / Hotspot (recomendado cuando llevas un portátil)**:
   Arranca el servidor en tu portátil escuchando en la red local (`--lan`):
   ```sh
   sh ai.sh server --lan --headless
   ```
   Conecta el iPhone 17 al mismo Wi‑Fi (o activa el Punto de Acceso del iPhone y conecta el portátil a él). Luego abre Safari en el iPhone y entra a `http://<IP_DEL_PORTATIL>:8080`.

2. **100% Offline dentro del propio iPhone 17 (extrayendo el `.gguf`)**:
   El binario contiene internamente el modelo estándar `Llama-3.2-3B-Instruct-Q4_K_M.gguf` (`1.88 GiB`). Si quieres ejecutarlo nativamente en el iPhone usando aceleración Apple Metal (con apps gratuitas del App Store basadas en `llama.cpp` como *PocketPal AI* o *LLM Farm*):
   ```sh
   unzip -j /media/ruben/Ventoy/AI_Portable/models/Llama-3.2-3B-Instruct-Q4_K_M.llamafile.exe \
     Llama-3.2-3B-Instruct-Q4_K_M.gguf -d /media/ruben/Ventoy/AI_Portable/models/
   ```
   Conecta el USB-C al iPhone 17, abre la app **Archivos** e importa el `.gguf` desde `AI_Portable/models/`. *(Nota: esto ocupa `1.88 GiB` extra en el USB y no interfiere con `ai.sh` ni `ai.ps1`, que filtran solo `*.llamafile*`)*.

---

## 3. Dominio de los 4 Modos de Operación

### 1) Modo `server` (por defecto)
Levanta un servidor HTTP con interfaz Web UI de chat y API compatible con OpenAI.
```sh
sh ai.sh server
sh ai.sh server --headless --port 9000
sh ai.sh server --lan --headless
```
* **Colisión de puertos**: Si el puerto `8080` está ocupado, `ai.sh` prueba automáticamente `8081..8099` e imprime la URL final.
* **Cierre limpio**: Pulsa `Ctrl+C`. `ai.sh` intercepta la señal, envía `SIGTERM` al servidor y limpia el sandbox temporal.

### 2) Modo `chat`
Abre una sesión conversacional interactiva directamente en la terminal.
```sh
sh ai.sh chat
```
Comandos internos útiles dentro de la sesión `chat`:
* `/clear`: Borra el historial manteniendo el *system prompt* inicial.
* `/forget`: Elimina el mensaje más antiguo fuera del *system prompt* para liberar contexto.
* `Ctrl+C` o `Ctrl+D`: Termina la sesión y ejecuta la limpieza *zero-trace*.

### 3) Modo `cli`
Ejecuta una única inferencia por línea de comandos e imprime el resultado a `stdout`. Ideal para automatización y tuberías (*pipelines*).
```sh
# Consulta determinista (--temp 0) limitando salida a 150 tokens
sh ai.sh cli -p "Write a POSIX sh function to check if port 8080 is listening" -n 150 --temp 0 --no-display-prompt

# Analizar un log o diff del sistema mediante entrada estándar (-f /dev/stdin)
dmesg -T | tail -n 40 | {
  printf 'Analyze these Linux kernel messages and highlight hardware or I/O errors:\n'
  cat
} | sh ai.sh cli -f /dev/stdin -n 250 --temp 0 --no-display-prompt 2>/dev/null
```

### 4) Modo `verify`
Ejecuta la suite de autodiagnóstico [`scripts/verify.sh`](scripts/verify.sh).
```sh
sh ai.sh verify
```
Valida 6 puntos: presencia de `.ventoyignore`, integridad `SHA256SUMS`, arranque APE, inferencia CLI con métricas (`load time`, `eval tok/s`), limpieza del sandbox `/tmp/ai_portable.*` y test real HTTP contra `/health` y `/v1/chat/completions`.

---

## 4. Referencia Completa de Flags y Tuning de Hardware

### Equivalencia de opciones (`ai.sh` vs `ai.ps1`)

| Flag `ai.sh` (POSIX) | Parámetro `ai.ps1` (Windows) | Descripción |
| :--- | :--- | :--- |
| `server \| chat \| cli \| verify` | `-Mode server \| chat \| cli` | Modo de ejecución (`verify` exclusivo POSIX). |
| `--model SUBSTR` | `-ModelFilter SUBSTR` | Selecciona el modelo en `models/` por subcadena. |
| `--port N` | `-Port N` | Puerto HTTP en modo `server` (default `8080`). |
| `--lan` | `-Lan` | Escucha en `0.0.0.0` (red local) en lugar de `127.0.0.1`. |
| `--headless` | `-Headless` | No abre el navegador automáticamente (`--nobrowser`). |
| `--ctx N` | `-Ctx N` | Ventana de contexto en tokens (`auto` o entero). |
| `--threads N` | `-Threads N` | Número de hilos CPU (`auto` = núcleos físicos). |
| `--gpu MODO` | `-Gpu MODO` | `auto`, `disable`, `nvidia`, `amd`, `apple` (`apple` solo macOS). |
| `--ram` | *(No aplica)* | Copia el modelo a `/dev/shm` (`tmpfs`) antes de ejecutar. |
| `--prompt FILE` | *(Vía `defaults.env`)* | Archivo de system prompt personalizado. |
| `--no-sandbox` | `-NoSandbox` | Usa caché persistente del host (`~/.llamafile`). |
| `-- <args>` | `-ExtraArgs @(...)` | Pasa flags nativas directamente a `llamafile`. |

### Reglas automáticas de Hardware (`auto`)

* **Hilos (`AI_THREADS="auto"`)**:
  Usa los núcleos físicos reales (ej. `4` en un Intel i5 de 4 cores / 8 threads). Evita saturar las cachés L1/L2 con hilos lógicos SMT que ralentizan las operaciones vectoriales AVX2.
* **RAM y Ventana de Contexto (`AI_CTX_SIZE="auto"`)**:
  Con `-c 8192`, `Llama-3.2-3B-Instruct-Q4_K_M` reserva aproximadamente **3.24 GiB** en RAM (`1.92 GiB` pesos + `896 MiB` KV cache + `424 MiB` compute buffer).
  El selector automático aplica:
  * RAM libre `< 3500 MiB` → `-c 2048` (emite aviso).
  * RAM libre `3500–5499 MiB` → `-c 4096`.
  * RAM libre `>= 5500 MiB` → `-c 8192`.
* **GPU Smart-Probing (`AI_GPU_MODE="auto"`)**:
  Solo activa GPU offloading (`-ngl 999`) si detecta hardware y drivers reales en el host. Si no detecta GPU dedicada, pasa `--gpu disable -ngl 0 --nocompile`, evitando extraer `129 MiB` de librerías `.so`/`.dll` desde el USB.

### Modo `--ram` (Staging en `/dev/shm`)
Cuándo usarlo: cuando vayas a trabajar una sesión larga, reiniciar el servidor varias veces o necesites **desconectar el USB** tras arrancar.
* **Requisito**: `/dev/shm` debe tener libre al menos `tamaño_binario + 256 MiB` (aprox. **2.5 GiB libres** en `/dev/shm` para el modelo de 3B).
* **Efecto medido**: La carga tras el staging ronda `~0.6–0.7 s` (vs `~24.6 s` en frío desde USB) y evita caídas `SIGBUS` si el pendrive se desconecta accidentalmente.
* **Expulsión segura del USB**: Si lanzaste `sh ai.sh server --ram` desde otra ruta (no con tu terminal abierta dentro de `/media/.../AI_Portable`), una vez ves `AI_Portable [server] -> ...` y responde `http://127.0.0.1:8080`, el proceso ya no lee del USB y puedes desmontarlo con seguridad (`umount`).

### Passthrough avanzado (`--`)
Cualquier flag desconocida por `ai.sh` (o todo lo colocado tras `--`) se reenvía intacta a `llamafile`:
```sh
# Temperatura determinista + Flash Attention + bloqueo de memoria contra swap
sh ai.sh cli -p "Generate a C99 ring buffer" -n 300 -- --temp 0 --flash-attn --mlock

# Restringir salida estricta con gramática BNF (ideal para scripts bash)
sh ai.sh cli -p "Is 10.0.0.1 a private IPv4?" --no-display-prompt -- --temp 0 --grammar 'root ::= "yes" | "no"'
```

---

## 5. Personalización: Configuración, Prompts y Multi-Modelo

### Archivo [`config/defaults.env`](config/defaults.env)
Permite cambiar el comportamiento por defecto sin pasar flags cada vez:
```sh
AI_HOST="127.0.0.1"          # Cambia a "0.0.0.0" si siempre expones en LAN
AI_PORT="8080"               # Puerto inicial preferido
AI_DEFAULT_MODE="server"     # Cambia a "chat" si prefieres arrancar en terminal
AI_GPU_MODE="auto"           # "auto" | "disable" | "nvidia" | "amd" | "apple"
AI_CTX_SIZE="auto"           # "auto" o fijo (2048, 4096, 8192, 16384)
AI_THREADS="auto"            # "auto" o número fijo
AI_ZERO_TRACE="1"            # "1" = sandbox temporal; "0" = caché en host
AI_OPEN_BROWSER="1"          # "0" = equivale a --headless por defecto
AI_SYSTEM_PROMPT="config/system_prompts/systems_engineer.txt"
```

### Regla crítica de System Prompts (`.json` vs `.txt`)
`llamafile` trata distinto el prompt de sistema según el modo:
* **Modo `server`** (`--system-prompt-file`): **Exige JSON válido** con clave `"prompt"`. Por eso `ai.sh` busca por defecto `config/system_prompts/systems_engineer.json`:
  ```json
  {
    "prompt": "You are a concise, precise Systems Engineering assistant."
  }
  ```
* **Modo `chat` y `cli`** (`-f`): Lee **texto plano** (`.txt`).
* Si pasas un archivo personalizado con `--prompt ruta/archivo`, asegúrate de usar `.json` en modo `server` y `.txt` en `chat`/`cli`.

### Cómo añadir más modelos al USB
1. Descarga cualquier `.llamafile` (ej. `Qwen2.5-Coder-3B.llamafile` o `Phi-3.5-mini.llamafile`).
2. Guárdalo en `models/` **terminado en `.llamafile.exe`** (por ejemplo `models/Qwen2.5-Coder-3B.llamafile.exe`).
3. Comportamiento al arrancar:
   * Si hay **1 modelo**, se selecciona automáticamente.
   * Si hay **varios modelos** en terminal interactiva, `ai.sh` muestra un menú numerado `[1], [2]...`.
   * Para elegir sin menú: `sh ai.sh server --model Qwen`.
4. Actualiza el manifiesto de integridad (`SHA256SUMS`, ver Sección 7).

---

## 6. Integración de la API Local Compatible con OpenAI

Cuando `ai.sh server` está activo, expone una API compatible con el estándar OpenAI en `http://127.0.0.1:8080/v1`:

### Cliente ligero incluido ([`scripts/api_client.sh`](scripts/api_client.sh))
No requiere Python ni Node.js (solo `curl` y `awk` POSIX):
```sh
# Consulta directa
sh scripts/api_client.sh "Difference between SIGTERM and SIGKILL in 3 bullets"

# Entrada desde stdin (pipe)
git diff | sh scripts/api_client.sh

# Apuntar a otro puerto o IP
AI_API_URL="http://127.0.0.1:8081/v1/chat/completions" sh scripts/api_client.sh "Hola"
```

### Petición `curl` directa
```sh
curl -s http://127.0.0.1:8080/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "model": "local",
    "temperature": 0.2,
    "messages": [
      {"role": "system", "content": "Answer concisely."},
      {"role": "user", "content": "Explain mmap MAP_PRIVATE vs MAP_SHARED."}
    ]
  }'
```

### Conexión desde editores / clientes externos
En herramientas como **Continue (VS Code)**, **Open WebUI** o scripts en Python (`openai` SDK):
* **Base URL**: `http://127.0.0.1:8080/v1`
* **API Key**: cualquier cadena no vacía (ej. `sk-local`)
* **Model name**: `local` (el servidor usa el modelo cargado en memoria)

---

## 7. Seguridad, Privacidad (Zero-Trace) y Mantenimiento de Integridad

### Controles de seguridad activos por defecto
* **Exposición mínima**: Bind exclusivo a `127.0.0.1`. Nadie en la red puede consultar tu modelo salvo que pases explícitamente `--lan`.
* **Sandboxing de kernel**: Se mantiene activo `pledge()` de OpenBSD/Cosmopolitan en Linux (nunca se pasa `--unsecure`).
* **Sin persistencia de conversaciones ni DSOs**: Con `AI_ZERO_TRACE=1`, al cerrar `ai.sh` / `ai.ps1`, el host queda libre de ficheros temporales y librerías `.so`/`.dll`.

### Cuándo usar `--no-sandbox`
Si trabajas siempre en **tu propio equipo personal con GPU NVIDIA o AMD**, usar `--no-sandbox` permite que `llamafile` compile/guarde una sola vez sus librerías optimizadas en `~/.llamafile` para reutilizarlas en futuras sesiones.

### Verificación y regeneración de `checksums/SHA256SUMS`
* **Verificar integridad** (recomendado tras cortes de luz o extracciones sin desmontar):
  ```sh
  cd /media/ruben/Ventoy/AI_Portable
  sha256sum -c checksums/SHA256SUMS
  ```
* **Regenerar tras editar `defaults.env`, prompts, documentación o añadir modelos**:
  ```sh
  cd /media/ruben/Ventoy/AI_Portable
  sha256sum models/*.llamafile* ai.sh ai.ps1 ai.bat config/defaults.env config/system_prompts/* scripts/*.sh README.md MANUAL_DE_USO.md > checksums/SHA256SUMS
  ```

---

## 8. Troubleshooting (Resolución de Problemas)

| Síntoma | Causa raíz | Solución exacta |
| :--- | :--- | :--- |
| `Permission denied` o `Exec format error` o se abre **Wine** al lanzar el modelo | El USB está montado con `noexec` o `binfmt_misc` asocia cabeceras `MZ` a Wine. | No ejecutes el `.exe` directo en Linux. Lanza siempre vía `sh ai.sh`. |
| Crash `nlohmann::json parse_error` al iniciar `server` | Se pasó un archivo de texto plano (`.txt`) a `--system-prompt-file` en modo `server`. | Usa formato JSON `{"prompt": "..."}` (ej. `systems_engineer.json`) para `server`, y `.txt` solo para `chat`/`cli`. |
| `Insufficient /dev/shm space` al usar `--ram` | El sistema tiene menos de `~2.5 GiB` libres en `/dev/shm` (`tmpfs`). | Comprueba `df -h /dev/shm` o ejecuta sin `--ram` (`sh ai.sh server`). |
| El equipo se congela o mata el proceso (`Killed` / OOM) | Host con 4 GiB RAM totales intentando asignar `-c 8192` (~3.24 GiB). | Fuerza contexto reducido: `sh ai.sh chat --ctx 2048`. |
| `SHA-256 checksum mismatch` en `verify` | Editaste `defaults.env`/prompts sin actualizar el manifiesto, o el archivo sufrió corrupción en `exFAT`. | Si editaste tú un config, regenera `SHA256SUMS`. Si falla en `models/*.exe`, reemplaza el binario desde copia limpia. |
| `Port 8080 is already in use` | Otro servicio local ocupa el puerto `8080`. | Normal: `ai.sh` salta automáticamente al siguiente libre (`8081..8099`) o usa `--port 9090`. |
| Windows: `Acceso denegado` (código `5`) al ejecutar `ai.bat` | El equipo tiene una directiva de seguridad (GPO / AppLocker / WDAC) que bloquea la ejecución de `.exe` desde unidades extraíbles (`Removable`). | Ejecuta `AI_Portable` en un equipo sin bloqueo de ejecución en USB, o solicita autorización al administrador del sistema. |

---

## 9. Cheat Sheet (Referencia Rápida)

```sh
# 1. Arranque estándar (Web UI + API en http://127.0.0.1:8080)
sh /media/ruben/Ventoy/AI_Portable/ai.sh

# 2. Arranque máximo rendimiento en RAM (/dev/shm) sin abrir navegador
sh /media/ruben/Ventoy/AI_Portable/ai.sh server --ram --headless

# 3. Exponer en red local para usar desde iPhone 17 u otro equipo
sh /media/ruben/Ventoy/AI_Portable/ai.sh server --lan --headless

# 4. Chatbot interactivo en terminal (ideal SystemRescue / SSH)
sh /media/ruben/Ventoy/AI_Portable/ai.sh chat

# 5. Pregunta única determinista por CLI
sh /media/ruben/Ventoy/AI_Portable/ai.sh cli -p "Explain POSIX fork+exec" -n 150 --temp 0 --no-display-prompt

# 6. Consultar la API local desde otra terminal
sh /media/ruben/Ventoy/AI_Portable/scripts/api_client.sh "Write a Makefile rule with -MMD -MP"

# 7. Modo bajo consumo RAM (equipos de 4 GiB)
sh /media/ruben/Ventoy/AI_Portable/ai.sh chat --ctx 2048

# 8. Seleccionar un modelo específico (cuando haya varios en models/)
sh /media/ruben/Ventoy/AI_Portable/ai.sh server --model Llama-3.2

# 9. Verificar integridad SHA-256, inferencia, API y zero-trace
sh /media/ruben/Ventoy/AI_Portable/ai.sh verify

# 10. Regenerar SHA256SUMS tras cambios de configuración o modelos
cd /media/ruben/Ventoy/AI_Portable && sha256sum models/*.llamafile* ai.sh ai.ps1 ai.bat config/defaults.env config/system_prompts/* scripts/*.sh README.md MANUAL_DE_USO.md > checksums/SHA256SUMS
```
