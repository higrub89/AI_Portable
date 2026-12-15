# Models Directory

Los binarios de modelos (`.llamafile.exe` / `.gguf`) están excluidos de Git por tamaño (>100 MB) y por licencia de terceros.

## Modelos verificados

### 1. Llama 3.2 3B Instruct (precompilado oficial)
- **Archivo local**: `Llama-3.2-3B-Instruct-Q4_K_M.llamafile.exe`
- **Origen oficial**: `mozilla-ai/Llama-3.2-3B-Instruct-llamafile` en Hugging Face (`Llama-3.2-3B-Instruct-Q4_K_M.llamafile`, renombrado con sufijo `.exe` para ejecución directa en Windows + POSIX sin duplicar el archivo)
- **Tamaño exacto**: `2,327,140,381` bytes (~2.17 GiB)
- **SHA-256**: `7b2d41c8ea2b6bb6d68ea0dbf025a85f6e5949a6b322e6efed353460958a032d`
- **Contrastado con Hugging Face LFS API**: `2026-12-01` (coincidencia exacta de SHA-256 y tamaño en bytes)

### 2. Qwen2.5-Coder 3B Instruct (empaquetado oficial reproducible)
No existe un repositorio precompilado oficial `mozilla-ai/Qwen2.5-Coder-3B-Instruct-llamafile`; para evitar binarios ejecutables compilados por terceros, se empaqueta directamente a partir de los artefactos oficiales:
- **Archivo local**: `Qwen2.5-Coder-3B-Instruct-Q4_K_M.llamafile.exe`
- **Pesos oficiales**: `Qwen/Qwen2.5-Coder-3B-Instruct-GGUF` → `qwen2.5-coder-3b-instruct-q4_k_m.gguf`
  - Tamaño exacto: `2,104,932,800` bytes (~1.96 GiB)
  - SHA-256 (LFS API): `724fb256bec1ff062b2f65e4569e871ad2e95ab2a3989723d1769c54294730b7`
- **Runtime oficial**: `mozilla-ai/llamafile` release `0.9.3` (`llamafile-0.9.3`: `307,741,491` bytes, SHA-256 `c62b303d2fa6ca6829f10cf9b3c9bfae38a28182eacea92502a399b90547b24b`) + `zipalign-0.9.3` (`694,446` bytes, SHA-256 `d5f6d54de80f2e9f0546517752db49771a0f9791c45d66f1436ae7d13900c8c3`)
- **`.args` embebido** (UTF-8 sin BOM, fin de línea LF):
  ```text
  -m
  qwen2.5-coder-3b-instruct-q4_k_m.gguf
  --gpu
  auto
  ```
- **Resultado empaquetado** (`zipalign-0.9.3 -j -0`):
  - Tamaño exacto: `2,412,730,405` bytes (~2.25 GiB)
  - SHA-256: `52e553d829344305c97bcd1fde2f7e78b549c44ed6989569a5b656db557b4b71`

## Verificación de integridad de modelos
Coloca el binario en esta carpeta y valida que no haya corrupción de almacenamiento (`exFAT` / desmontaje sucio) con:
```sh
sha256sum -c --ignore-missing checksums/MODELS.SHA256
```

## Licencias de los modelos
Este repositorio está licenciado bajo MIT ([`LICENSE`](../LICENSE)), pero **no distribuye pesos de modelos**. Si descargas o redistribuyes los binarios, aplican las licencias upstream correspondientes (**Meta Llama 3.2 Community License**, **Qwen Research License** para Qwen2.5-Coder-3B y **Apache 2.0** para `llamafile` / `llama.cpp`).
