@echo off
setlocal EnableExtensions EnableDelayedExpansion
cd /d "%~dp0"

REM --- Defaults ---
set "AI_HOST=127.0.0.1"
set "AI_PORT=8080"
set "AI_DEFAULT_MODE=server"
set "AI_GPU_MODE=auto"
set "AI_CTX_SIZE=auto"
set "AI_THREADS=auto"
set "AI_ZERO_TRACE=1"
set "AI_OPEN_BROWSER=1"
set "AI_SYSTEM_PROMPT=config/system_prompts/systems_engineer.txt"

REM --- Load config\defaults.env ---
if exist "config\defaults.env" (
    for /f "usebackq tokens=1,* delims==" %%A in ("config\defaults.env") do (
        set "KEY=%%A"
        if not "!KEY:~0,1!"=="#" (
            set "VAL=%%B"
            if defined VAL set "VAL=!VAL:"=!"
            set "!KEY!=!VAL!"
        )
    )
)

REM --- Parse mode and extra arguments ---
set "MODE=%AI_DEFAULT_MODE%"
if /i "%~1"=="server" (
    set "MODE=server"
    shift
) else if /i "%~1"=="chat" (
    set "MODE=chat"
    shift
) else if /i "%~1"=="cli" (
    set "MODE=cli"
    shift
)

set "EXTRA_ARGS="
:collect_args
if "%~1"=="" goto :args_done
set "EXTRA_ARGS=!EXTRA_ARGS! %1"
shift
goto :collect_args
:args_done

REM --- Discover llamafile model ---
set "MODEL_BIN="
for %%F in ("models\*.llamafile.exe") do (
    set "MODEL_BIN=%%~fF"
    goto :model_found
)
:model_found
if not defined MODEL_BIN (
    echo [ERROR] No se encontro ningun modelo *.llamafile.exe en "%~dp0models".
    pause
    exit /b 1
)

REM --- Hardware detection ---
if /i "%AI_THREADS%"=="auto" (
    if defined NUMBER_OF_PROCESSORS (
        set "THREADS=%NUMBER_OF_PROCESSORS%"
    ) else (
        set "THREADS=4"
    )
) else (
    set "THREADS=%AI_THREADS%"
)

if /i "%AI_CTX_SIZE%"=="auto" (
    set "CTX=4096"
) else (
    set "CTX=%AI_CTX_SIZE%"
)

set "GPU_ARGS=--gpu disable -ngl 0 --nocompile"
if /i "%AI_GPU_MODE%"=="nvidia" (
    set "GPU_ARGS=--gpu nvidia -ngl 999"
) else if /i "%AI_GPU_MODE%"=="amd" (
    set "GPU_ARGS=--gpu amd -ngl 999"
) else if /i "%AI_GPU_MODE%"=="auto" (
    where nvidia-smi >nul 2>&1
    if !errorlevel! equ 0 (
        set "GPU_ARGS=--gpu nvidia -ngl 999"
    )
)

REM --- Zero-Trace Sandbox ---
set "SANDBOX="
set "SANDBOX_ARGS="
if "%AI_ZERO_TRACE%"=="1" (
    set "SANDBOX=%TEMP%\ai_portable_%RANDOM%_%RANDOM%"
    mkdir "!SANDBOX!" >nul 2>&1
    set "USERPROFILE=!SANDBOX!"
    set "LOCALAPPDATA=!SANDBOX!"
    set "SANDBOX_ARGS=--log-disable"
)

REM --- Mode-specific flags ---
set "MODE_ARGS="
set "PROMPT_TXT=%AI_SYSTEM_PROMPT:/=\%"
set "PROMPT_JSON=config\system_prompts\systems_engineer.json"

if /i "%MODE%"=="server" (
    set "MODE_ARGS=--server --host %AI_HOST% --port %AI_PORT%"
    if "%AI_OPEN_BROWSER%"=="0" set "MODE_ARGS=!MODE_ARGS! --nobrowser"
    if exist "%PROMPT_JSON%" set "MODE_ARGS=!MODE_ARGS! --system-prompt-file "%~dp0%PROMPT_JSON%""
    echo AI_Portable [server] -^> http://%AI_HOST%:%AI_PORT% ^(threads=%THREADS%, ctx=%CTX%^)
    echo Modelo: %MODEL_BIN%
    echo Presiona Ctrl+C para detener el servidor.
) else if /i "%MODE%"=="chat" (
    set "MODE_ARGS=--chat"
    if exist "%PROMPT_TXT%" set "MODE_ARGS=!MODE_ARGS! -f "%~dp0%PROMPT_TXT%""
) else if /i "%MODE%"=="cli" (
    set "MODE_ARGS=--cli"
)

REM --- Launch llamafile ---
"%MODEL_BIN%" %GPU_ARGS% %SANDBOX_ARGS% -t %THREADS% -tb %THREADS% -c %CTX% %MODE_ARGS% %EXTRA_ARGS%
set "EXIT_CODE=%errorlevel%"

REM --- Cleanup sandbox ---
if defined SANDBOX rmdir /s /q "%SANDBOX%" >nul 2>&1

if %EXIT_CODE% neq 0 (
    echo.
    echo [ERROR] AI_Portable termino con codigo de salida %EXIT_CODE%.
    pause
)

exit /b %EXIT_CODE%
