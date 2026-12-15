@echo off
setlocal EnableExtensions EnableDelayedExpansion

set "SCRIPT_DIR=%~dp0"
if "%SCRIPT_DIR:~-1%"=="\" set "SCRIPT_DIR=%SCRIPT_DIR:~0,-1%"
set "MODELS_DIR=%SCRIPT_DIR%\models"
set "CONFIG_FILE=%SCRIPT_DIR%\config\defaults.env"

REM --- Defaults (same keys as ai.sh and ai.ps1) ---
set "AI_HOST=127.0.0.1"
set "AI_PORT=8080"
set "AI_DEFAULT_MODE=server"
set "AI_GPU_MODE=auto"
set "AI_CTX_SIZE=auto"
set "AI_THREADS=auto"
set "AI_ZERO_TRACE=1"
set "AI_OPEN_BROWSER=auto"
set "AI_PROFILE=none"
set "AI_SYSTEM_PROMPT="
set "AI_WEB_PATH=web"

REM --- Load config\defaults.env ---
if exist "%CONFIG_FILE%" (
    for /f "usebackq eol=# tokens=1,* delims==" %%A in ("%CONFIG_FILE%") do (
        set "KEY=%%~A"
        set "VAL=%%~B"
        if defined KEY set "!KEY!=!VAL!"
    )
)

REM --- Detect mode if provided as first positional argument ---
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
) else if /i "%~1"=="-h" (
    goto :usage
) else if /i "%~1"=="--help" (
    goto :usage
)

set "MODEL_FILTER="
set "HOST=%AI_HOST%"
set "PORT=%AI_PORT%"
set "GPU_MODE=%AI_GPU_MODE%"
set "CTX_SIZE=%AI_CTX_SIZE%"
set "THREADS=%AI_THREADS%"
set "ZERO_TRACE=%AI_ZERO_TRACE%"
set "EXPLICIT_PROMPT=0"
set "CUSTOM_PROMPT="
set "EXPLICIT_PROFILE=0"
set "CUSTOM_PROFILE="
set "WEB_UI=%AI_WEB_PATH%"
set "EXPLICIT_WEB_UI=0"

REM --- Default headless: "auto" defaults to --nobrowser on Windows ---
set "HEADLESS=1"
if "%AI_OPEN_BROWSER%"=="1" set "HEADLESS=0"

REM --- Parse CLI options matching ai.sh ---
set "EXTRA_ARGS="
set "STOP_PARSE=0"
:parse_args
if "%~1"=="" goto :args_done
if "%STOP_PARSE%"=="1" (
    set "EXTRA_ARGS=!EXTRA_ARGS! %1"
    shift
    goto :parse_args
)
if "%~1"=="--" (
    set "STOP_PARSE=1"
    shift
    goto :parse_args
)
if /i "%~1"=="-h" goto :usage
if /i "%~1"=="--help" goto :usage
if /i "%~1"=="--lan" (
    set "HOST=0.0.0.0"
    shift
    goto :parse_args
)
if /i "%~1"=="--headless" (
    set "HEADLESS=1"
    shift
    goto :parse_args
)
if /i "%~1"=="--no-sandbox" (
    set "ZERO_TRACE=0"
    shift
    goto :parse_args
)
if /i "%~1"=="--model" (
    if "%~2"=="" (
        call :die "Missing value for --model"
        exit /b 1
    )
    set "MODEL_FILTER=%~2"
    shift
    shift
    goto :parse_args
)
if /i "%~1"=="--port" (
    if "%~2"=="" (
        call :die "Missing value for --port"
        exit /b 1
    )
    set "PORT=%~2"
    shift
    shift
    goto :parse_args
)
if /i "%~1"=="--ctx" (
    if "%~2"=="" (
        call :die "Missing value for --ctx"
        exit /b 1
    )
    set "CTX_SIZE=%~2"
    shift
    shift
    goto :parse_args
)
if /i "%~1"=="--threads" (
    if "%~2"=="" (
        call :die "Missing value for --threads"
        exit /b 1
    )
    set "THREADS=%~2"
    shift
    shift
    goto :parse_args
)
if /i "%~1"=="--gpu" (
    if "%~2"=="" (
        call :die "Missing value for --gpu"
        exit /b 1
    )
    set "GPU_MODE=%~2"
    shift
    shift
    goto :parse_args
)
if /i "%~1"=="--profile" (
    if "%~2"=="" (
        call :die "Missing value for --profile"
        exit /b 1
    )
    set "CUSTOM_PROFILE=%~2"
    set "EXPLICIT_PROFILE=1"
    shift
    shift
    goto :parse_args
)
if /i "%~1"=="--prompt" (
    if "%~2"=="" (
        call :die "Missing value for --prompt"
        exit /b 1
    )
    set "CUSTOM_PROMPT=%~2"
    set "EXPLICIT_PROMPT=1"
    shift
    shift
    goto :parse_args
)
if /i "%~1"=="--ui" (
    if "%~2"=="" (
        call :die "Missing value for --ui"
        exit /b 1
    )
    set "WEB_UI=%~2"
    set "EXPLICIT_WEB_UI=1"
    shift
    shift
    goto :parse_args
)
set "EXTRA_ARGS=!EXTRA_ARGS! %1"
shift
goto :parse_args
:args_done

REM --- Validate mode ---
if /i not "%MODE%"=="server" if /i not "%MODE%"=="chat" if /i not "%MODE%"=="cli" (
    call :die "Unsupported mode: %MODE%"
    exit /b 1
)

REM --- Discover llamafile model ---
set "MODEL_BIN="
for %%F in ("%MODELS_DIR%\*.llamafile.exe") do (
    if defined MODEL_FILTER (
        echo %%~nxF | findstr /i /c:"!MODEL_FILTER!" >nul
        if !errorlevel! equ 0 (
            if not defined MODEL_BIN set "MODEL_BIN=%%~fF"
        )
    ) else (
        if not defined MODEL_BIN set "MODEL_BIN=%%~fF"
    )
)
if not defined MODEL_BIN (
    call :die "No matching *.llamafile.exe model found in %MODELS_DIR%"
    exit /b 1
)

REM --- Detect physical CPU cores (PowerShell CIM works even under AllSigned; fallback NUMBER_OF_PROCESSORS/2) ---
if /i "%THREADS%"=="auto" (
    set "PHYS_CORES="
    for /f "usebackq delims=" %%C in (`powershell -NoProfile -Command "try { (Get-CimInstance Win32_Processor | Measure-Object -Property NumberOfCores -Sum).Sum } catch { '' }" 2^>nul`) do (
        set "PHYS_CORES=%%C"
    )
    if defined PHYS_CORES (
        set "THREADS=!PHYS_CORES!"
    ) else if defined NUMBER_OF_PROCESSORS (
        set /a "THREADS=%NUMBER_OF_PROCESSORS% / 2"
        if !THREADS! lss 1 set "THREADS=1"
    ) else (
        set "THREADS=4"
    )
)

REM --- Detect free RAM in MiB for context sizing ---
if /i "%CTX_SIZE%"=="auto" (
    set "FREE_MIB="
    for /f "usebackq delims=" %%M in (`powershell -NoProfile -Command "try { [math]::Floor((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1024) } catch { '' }" 2^>nul`) do (
        set "FREE_MIB=%%M"
    )
    if defined FREE_MIB (
        if !FREE_MIB! lss 3500 (
            echo ai.bat: warning: Low available RAM ^(!FREE_MIB! MiB^). Limiting context to 2048 tokens.>&2
            set "CTX_SIZE=2048"
        ) else if !FREE_MIB! lss 5500 (
            set "CTX_SIZE=4096"
        ) else (
            set "CTX_SIZE=8192"
        )
    ) else (
        set "CTX_SIZE=4096"
    )
)

REM --- Smart GPU detection ---
set "GPU_ARGS="
if /i "%GPU_MODE%"=="disable" (
    set "GPU_ARGS=--gpu disable -ngl 0 --nocompile"
) else if /i "%GPU_MODE%"=="nvidia" (
    set "GPU_ARGS=--gpu nvidia -ngl 999"
) else if /i "%GPU_MODE%"=="amd" (
    set "GPU_ARGS=--gpu amd -ngl 999"
) else if /i "%GPU_MODE%"=="auto" (
    set "GPU_ARGS=--gpu disable -ngl 0 --nocompile"
    where nvidia-smi >nul 2>&1
    if !errorlevel! equ 0 (
        nvidia-smi -L >nul 2>&1
        if !errorlevel! equ 0 (
            set "GPU_ARGS=--gpu nvidia -ngl 999"
        )
    )
) else (
    call :die "Invalid --gpu mode: %GPU_MODE%"
    exit /b 1
)

REM --- Port collision check in server mode (PORT .. PORT+19) ---
if /i "%MODE%"=="server" (
    set /a "START_PORT=%PORT%"
    set /a "MAX_PORT=!START_PORT! + 19"
    :check_port
    netstat -ano -p tcp 2>nul | findstr /r /c:":!PORT! .*LISTENING" >nul 2>&1
    if !errorlevel! equ 0 (
        set /a "NEXT_PORT=!PORT! + 1"
        if !NEXT_PORT! gtr !MAX_PORT! (
            call :die "No free ports found in range !START_PORT!-!MAX_PORT!"
            exit /b 1
        )
        echo ai.bat: warning: Port !PORT! is already in use, trying !NEXT_PORT!...>&2
        set "PORT=!NEXT_PORT!"
        goto :check_port
    )
)

REM --- Resolve system prompt (single .txt source of truth) ---
REM --- Precedence: --prompt > --profile > AI_SYSTEM_PROMPT > AI_PROFILE ---
set "PROMPT_PATH="
if "%EXPLICIT_PROMPT%"=="1" (
    if defined CUSTOM_PROMPT if /i not "%CUSTOM_PROMPT%"=="none" (
        set "CAND=%CUSTOM_PROMPT:/=\%"
        if exist "!CAND!" (
            set "PROMPT_PATH=!CAND!"
        ) else if exist "%SCRIPT_DIR%\!CAND!" (
            set "PROMPT_PATH=%SCRIPT_DIR%\!CAND!"
        ) else (
            call :die "Prompt file not found: %CUSTOM_PROMPT%"
            exit /b 1
        )
    )
) else if "%EXPLICIT_PROFILE%"=="1" (
    if defined CUSTOM_PROFILE if /i not "%CUSTOM_PROFILE%"=="none" (
        set "CAND=%SCRIPT_DIR%\config\system_prompts\%CUSTOM_PROFILE%.txt"
        if exist "!CAND!" (
            set "PROMPT_PATH=!CAND!"
        ) else (
            call :die "Profile prompt not found: !CAND!"
            exit /b 1
        )
    )
) else if defined AI_SYSTEM_PROMPT (
    if /i not "%AI_SYSTEM_PROMPT%"=="none" (
        set "CAND=%AI_SYSTEM_PROMPT:/=\%"
        if exist "!CAND!" (
            set "PROMPT_PATH=!CAND!"
        ) else if exist "%SCRIPT_DIR%\!CAND!" (
            set "PROMPT_PATH=%SCRIPT_DIR%\!CAND!"
        ) else (
            call :die "Configured AI_SYSTEM_PROMPT not found: %AI_SYSTEM_PROMPT%"
            exit /b 1
        )
    )
) else if defined AI_PROFILE (
    if /i not "%AI_PROFILE%"=="none" (
        set "CAND=%SCRIPT_DIR%\config\system_prompts\%AI_PROFILE%.txt"
        if exist "!CAND!" (
            set "PROMPT_PATH=!CAND!"
        ) else (
            call :die "Configured AI_PROFILE not found: !CAND!"
            exit /b 1
        )
    )
)

REM --- Ephemeral Sandbox ---
set "SANDBOX="
set "SANDBOX_ARGS="
set "TMP_PROMPT_JSON="
if "%ZERO_TRACE%"=="1" (
    set "SANDBOX=%TEMP%\ai_portable_%RANDOM%_%RANDOM%"
    mkdir "!SANDBOX!" >nul 2>&1
    set "USERPROFILE=!SANDBOX!"
    set "LOCALAPPDATA=!SANDBOX!"
    set "HOME=!SANDBOX!"
    set "XDG_CACHE_HOME=!SANDBOX!\.cache"
    set "SANDBOX_ARGS=--log-disable"
)

REM --- Mode-specific flags ---
set "MODE_ARGS="
if /i "%MODE%"=="server" (
    if "%HOST%"=="0.0.0.0" (
        echo ai.bat: warning: SECURITY: Binding to 0.0.0.0 exposes the HTTP API and Web UI to your network WITHOUT authentication ^(llamafile 0.9.2 has no --api-key^). Use only on trusted networks.>&2
    )
    set "MODE_ARGS=--server --host %HOST% --port %PORT%"
    if "%HEADLESS%"=="1" set "MODE_ARGS=!MODE_ARGS! --nobrowser"
    if defined WEB_UI (
        if /i not "%WEB_UI%"=="builtin" if /i not "%WEB_UI%"=="none" (
            set "RESOLVED_WEB_UI=%WEB_UI:/=\%"
            if not "!RESOLVED_WEB_UI:~1,1!"==":" if not "!RESOLVED_WEB_UI:~0,2!"=="\\" set "RESOLVED_WEB_UI=%SCRIPT_DIR%\!RESOLVED_WEB_UI!"
            if exist "!RESOLVED_WEB_UI!\*" (
                set "MODE_ARGS=!MODE_ARGS! --path "!RESOLVED_WEB_UI!""
            ) else if "%EXPLICIT_WEB_UI%"=="1" (
                call :die "Web UI directory not found: !RESOLVED_WEB_UI!"
                exit /b 1
            ) else (
                echo ai.bat: warning: Configured AI_WEB_PATH not found ^(!RESOLVED_WEB_UI!^); falling back to built-in UI>&2
            )
        )
    )
    if defined PROMPT_PATH (
        set "SERVER_PROMPT=!PROMPT_PATH!"
        if /i not "!PROMPT_PATH:~-5!"==".json" (
            if defined SANDBOX (
                set "TMP_PROMPT_JSON=!SANDBOX!\system_prompt.json"
            ) else (
                set "TMP_PROMPT_JSON=%TEMP%\ai_portable_prompt_%RANDOM%_%RANDOM%.json"
            )
            set "AI_SRC_PROMPT=!PROMPT_PATH!"
            set "AI_DST_PROMPT=!TMP_PROMPT_JSON!"
            powershell -NoProfile -Command "$u=[System.Text.UTF8Encoding]::new($false); $t=[System.IO.File]::ReadAllText($env:AI_SRC_PROMPT,$u).Replace([string][char]13+[char]10,[string][char]10).TrimEnd([char]10); [System.IO.File]::WriteAllText($env:AI_DST_PROMPT,(@{prompt=$t}|ConvertTo-Json -Compress),$u)"
            if !errorlevel! neq 0 (
                call :cleanup
                call :die "Failed to convert system prompt to JSON"
                exit /b 1
            )
            set "SERVER_PROMPT=!TMP_PROMPT_JSON!"
        )
        set "MODE_ARGS=!MODE_ARGS! --system-prompt-file "!SERVER_PROMPT!""
    )
    echo AI_Portable [server] -^> http://%HOST%:%PORT% ^(threads=%THREADS%, ctx=%CTX_SIZE%, zero_trace=%ZERO_TRACE%^)
) else if /i "%MODE%"=="chat" (
    set "MODE_ARGS=--chat"
    if defined PROMPT_PATH set "MODE_ARGS=!MODE_ARGS! -f "!PROMPT_PATH!""
    for %%M in ("%MODEL_BIN%") do set "MODEL_NAME=%%~nxM"
    echo AI_Portable [chat] -^> model=!MODEL_NAME! ^(threads=%THREADS%, ctx=%CTX_SIZE%, zero_trace=%ZERO_TRACE%^)
) else if /i "%MODE%"=="cli" (
    set "MODE_ARGS=--cli"
    if "%EXPLICIT_PROMPT%"=="1" if defined PROMPT_PATH set "MODE_ARGS=!MODE_ARGS! -f "!PROMPT_PATH!""
    if "%EXPLICIT_PROFILE%"=="1" if defined PROMPT_PATH set "MODE_ARGS=!MODE_ARGS! -f "!PROMPT_PATH!""
)

REM --- Launch llamafile ---
"%MODEL_BIN%" %GPU_ARGS% %SANDBOX_ARGS% -t %THREADS% -tb %THREADS% -c %CTX_SIZE% %MODE_ARGS% %EXTRA_ARGS%
set "EXIT_CODE=%errorlevel%"

call :cleanup

if %EXIT_CODE% neq 0 (
    echo.
    echo [ERROR] AI_Portable termino con codigo de salida %EXIT_CODE%.
    call :maybe_pause
)

exit /b %EXIT_CODE%

:cleanup
if defined TMP_PROMPT_JSON if exist "%TMP_PROMPT_JSON%" del /f /q "%TMP_PROMPT_JSON%" >nul 2>&1
if defined SANDBOX if exist "%SANDBOX%" rmdir /s /q "%SANDBOX%" >nul 2>&1
exit /b 0

:die
echo ai.bat: error: %~1>&2
call :maybe_pause
exit /b 1

:maybe_pause
if defined AI_NO_PAUSE exit /b 0
echo %cmdcmdline% | findstr /i /c:"/c" >nul 2>&1
if %errorlevel% equ 0 pause
exit /b 0

:usage
echo Usage: ai.bat [MODE] [OPTIONS] [-- EXTRA_LLAMAFILE_ARGS]
echo.
echo Modes:
echo   server          Start Web UI + OpenAI-compatible HTTP API (default)
echo   chat            Start interactive terminal chatbot
echo   cli             Run non-interactive CLI mode
echo.
echo Options:
echo   --model NAME    Select model binary in models/ by substring
echo   --port PORT     HTTP port for server mode (default: 8080, auto-fallback +19)
echo   --lan           Bind to 0.0.0.0 instead of 127.0.0.1 (unauthenticated!)
echo   --headless      Do not open browser automatically (--nobrowser)
echo   --ctx N         Override context size (default: auto by free RAM)
echo   --threads N     Override CPU threads (default: physical cores)
echo   --gpu MODE      auto ^| disable ^| nvidia ^| amd
echo   --profile NAME  System prompt profile in config\system_prompts\^<NAME^>.txt (or "none")
echo   --prompt FILE   Custom system prompt file path (.txt or .json, or "none")
echo   --no-sandbox    Use host profile cache instead of ephemeral sandbox
echo   -h, --help      Show this help message
exit /b 0
