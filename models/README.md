# Models Directory

Los binarios de modelos (`.llamafile.exe` / `.gguf`) están excluidos de Git por tamaño (>100 MB) y por licencia de terceros.

## Modelo por defecto esperado
- **Archivo local**: `Llama-3.2-3B-Instruct-Q4_K_M.llamafile.exe`
- **Origen oficial**: `mozilla-ai/Llama-3.2-3B-Instruct-llamafile` en Hugging Face (`Llama-3.2-3B-Instruct-Q4_K_M.llamafile`, renombrado con sufijo `.exe` para ejecución directa en Windows + POSIX sin duplicar el archivo)
- **Tamaño exacto**: `2,327,140,381` bytes (~2.17 GiB)
- **SHA-256**: `7b2d41c8ea2b6bb6d68ea0dbf025a85f6e5949a6b322e6efed353460958a032d`
- **Contrastado con Hugging Face LFS API**: `2026-12-01` (coincidencia exacta de SHA-256 y tamaño en bytes)

## Verificación de integridad del modelo
Coloca el binario en esta carpeta y valida que no haya corrupción de almacenamiento (`exFAT` / desmontaje sucio) con:
```sh
sha256sum -c checksums/MODELS.SHA256
```

## Licencia del modelo
Este repositorio está licenciado bajo MIT ([`LICENSE`](../LICENSE)), pero **no distribuye pesos de modelos**. Si descargas o redistribuyes el binario de Llama 3.2, aplican los términos de la **Meta Llama 3.2 Community License** y las licencias upstream de `llamafile` / `llama.cpp`.
