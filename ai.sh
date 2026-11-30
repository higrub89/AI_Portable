#!/bin/sh
set -eu

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
MODELS_DIR="$SCRIPT_DIR/models"
CONFIG_FILE="$SCRIPT_DIR/config/defaults.env"

# Load defaults if present
AI_HOST="127.0.0.1"
AI_PORT="8080"
AI_DEFAULT_MODE="server"
AI_GPU_MODE="auto"
AI_CTX_SIZE="auto"
AI_THREADS="auto"
AI_ZERO_TRACE="1"
AI_OPEN_BROWSER="1"
AI_SYSTEM_PROMPT="config/system_prompts/systems_engineer.txt"

if [ -f "$CONFIG_FILE" ]; then
    # shellcheck disable=SC1090
    . "$CONFIG_FILE"
fi

die() {
    printf 'ai.sh: error: %s\n' "$1" >&2
    exit 1
}

warn() {
    printf 'ai.sh: warning: %s\n' "$1" >&2
}

usage() {
    cat <<'EOF'
Usage: sh ai.sh [MODE] [OPTIONS] [-- EXTRA_LLAMAFILE_ARGS]

Modes:
  server          Start Web UI + OpenAI-compatible HTTP API (default)
  chat            Start interactive terminal chatbot
  cli             Run non-interactive CLI mode (e.g. -p "prompt" -n 128)
  verify          Run integrity, inference, and zero-trace verification suite

Options:
  --model NAME    Select model binary in models/ by substring
  --port PORT     HTTP port for server mode (default: 8080, auto-fallback)
  --lan           Bind to 0.0.0.0 instead of 127.0.0.1
  --headless      Do not open browser automatically (--nobrowser)
  --ctx N         Override context size (default: auto by free RAM)
  --threads N     Override CPU threads (default: physical cores)
  --gpu MODE      auto | disable | nvidia | amd | apple
  --ram           Stage model binary into /dev/shm (tmpfs) before running
  --prompt FILE   Custom system prompt file path
  --no-sandbox    Use host ~/.llamafile cache instead of ephemeral sandbox
  -h, --help      Show this help message
EOF
}

# Detect mode if provided as first positional argument
MODE="$AI_DEFAULT_MODE"
if [ "$#" -gt 0 ]; then
    case "$1" in
        server|chat|cli|verify)
            MODE="$1"
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
    esac
fi

if [ "$MODE" = "verify" ]; then
    exec sh "$SCRIPT_DIR/scripts/verify.sh" "$@"
fi

MODEL_FILTER=""
USE_RAM="0"
CUSTOM_PROMPT=""
EXPLICIT_PROMPT="0"
HOST="$AI_HOST"
PORT="$AI_PORT"
GPU_MODE="$AI_GPU_MODE"
CTX_SIZE="$AI_CTX_SIZE"
THREADS="$AI_THREADS"
ZERO_TRACE="$AI_ZERO_TRACE"
HEADLESS="0"
if [ "$AI_OPEN_BROWSER" = "0" ]; then
    HEADLESS="1"
fi

# Parse ai.sh options while preserving unknown llamafile flags in "$@"
orig_argc=$#
i=0
stop_parse=0
while [ "$i" -lt "$orig_argc" ]; do
    arg=$1
    shift
    i=$((i + 1))

    if [ "$stop_parse" -eq 1 ]; then
        set -- "$@" "$arg"
        continue
    fi

    case "$arg" in
        --)
            stop_parse=1
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        --model)
            [ "$i" -lt "$orig_argc" ] || die "Missing value for --model"
            MODEL_FILTER=$1; shift; i=$((i + 1))
            ;;
        --port)
            [ "$i" -lt "$orig_argc" ] || die "Missing value for --port"
            PORT=$1; shift; i=$((i + 1))
            ;;
        --lan)
            HOST="0.0.0.0"
            ;;
        --headless)
            HEADLESS="1"
            ;;
        --ctx)
            [ "$i" -lt "$orig_argc" ] || die "Missing value for --ctx"
            CTX_SIZE=$1; shift; i=$((i + 1))
            ;;
        --threads)
            [ "$i" -lt "$orig_argc" ] || die "Missing value for --threads"
            THREADS=$1; shift; i=$((i + 1))
            ;;
        --gpu)
            [ "$i" -lt "$orig_argc" ] || die "Missing value for --gpu"
            GPU_MODE=$1; shift; i=$((i + 1))
            ;;
        --ram)
            USE_RAM="1"
            ;;
        --prompt)
            [ "$i" -lt "$orig_argc" ] || die "Missing value for --prompt"
            CUSTOM_PROMPT=$1; EXPLICIT_PROMPT="1"; shift; i=$((i + 1))
            ;;
        --no-sandbox)
            ZERO_TRACE="0"
            ;;
        *)
            set -- "$@" "$arg"
            ;;
    esac
done

# Discover model in models/
select_model() {
    matches=0
    selected=""
    for f in "$MODELS_DIR"/*.llamafile*; do
        [ -f "$f" ] || continue
        if [ -n "$MODEL_FILTER" ]; then
            case "$(basename "$f")" in
                *"$MODEL_FILTER"*) ;;
                *) continue ;;
            esac
        fi
        matches=$((matches + 1))
        if [ "$matches" -eq 1 ]; then
            selected="$f"
        fi
    done

    if [ "$matches" -eq 0 ]; then
        die "No matching .llamafile model found in $MODELS_DIR"
    fi

    if [ "$matches" -gt 1 ] && [ -t 0 ]; then
        printf 'Multiple models found:\n' >&2
        idx=0
        for f in "$MODELS_DIR"/*.llamafile*; do
            [ -f "$f" ] || continue
            idx=$((idx + 1))
            printf '  [%d] %s\n' "$idx" "$(basename "$f")" >&2
        done
        printf 'Select model [1-%d]: ' "$idx" >&2
        read -r choice
        idx=0
        for f in "$MODELS_DIR"/*.llamafile*; do
            [ -f "$f" ] || continue
            idx=$((idx + 1))
            if [ "$idx" = "$choice" ]; then
                selected="$f"
                break
            fi
        done
    fi

    printf '%s\n' "$selected"
}

MODEL_BIN="$(select_model)"

# Detect physical CPU cores
detect_physical_cores() {
    os_name="$(uname -s)"
    if [ "$os_name" = "Linux" ]; then
        if command -v lscpu >/dev/null 2>&1; then
            cores="$(lscpu -p=CORE,SOCKET 2>/dev/null | grep -v '^#' | sort -u | wc -l | tr -d ' ')"
            if [ -n "$cores" ] && [ "$cores" -gt 0 ] 2>/dev/null; then
                printf '%s\n' "$cores"
                return
            fi
        fi
        if command -v nproc >/dev/null 2>&1; then
            n="$(nproc)"
            c=$((n / 2))
            [ "$c" -lt 1 ] && c=1
            printf '%s\n' "$c"
            return
        fi
    elif [ "$os_name" = "Darwin" ]; then
        cores="$(sysctl -n hw.physicalcpu 2>/dev/null || echo 4)"
        printf '%s\n' "$cores"
        return
    fi
    printf '4\n'
}

# Detect available RAM in MiB
detect_avail_ram_mib() {
    if [ -r /proc/meminfo ]; then
        kb="$(awk '/^MemAvailable:/ {print $2; exit}' /proc/meminfo)"
        if [ -n "$kb" ]; then
            printf '%s\n' $((kb / 1024))
            return
        fi
    elif [ "$(uname -s)" = "Darwin" ]; then
        bytes="$(sysctl -n hw.memsize 2>/dev/null || echo 0)"
        if [ "$bytes" -gt 0 ] 2>/dev/null; then
            printf '%s\n' $((bytes / 1048576))
            return
        fi
    fi
    printf '8192\n'
}

if [ "$THREADS" = "auto" ]; then
    THREADS="$(detect_physical_cores)"
fi

if [ "$CTX_SIZE" = "auto" ]; then
    avail_mib="$(detect_avail_ram_mib)"
    if [ "$avail_mib" -lt 3500 ]; then
        warn "Low available RAM (${avail_mib} MiB). Limiting context to 2048 tokens."
        CTX_SIZE="2048"
    elif [ "$avail_mib" -lt 5500 ]; then
        CTX_SIZE="4096"
    else
        CTX_SIZE="8192"
    fi
fi

# Smart GPU detection to avoid unnecessary 129 MiB DSO extraction
resolve_gpu_flags() {
    case "$GPU_MODE" in
        disable)
            printf '%s\n' "--gpu disable -ngl 0 --nocompile"
            ;;
        nvidia|amd|apple)
            printf '%s\n' "--gpu $GPU_MODE -ngl 999"
            ;;
        auto)
            if command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi -L >/dev/null 2>&1; then
                printf '%s\n' "--gpu nvidia -ngl 999"
            elif [ -e /dev/kfd ] && { command -v rocm-smi >/dev/null 2>&1 || [ -d /opt/rocm ]; }; then
                printf '%s\n' "--gpu amd -ngl 999"
            elif [ "$(uname -s)" = "Darwin" ] && [ "$(uname -m)" = "arm64" ]; then
                printf '%s\n' "--gpu apple -ngl 999"
            else
                printf '%s\n' "--gpu disable -ngl 0 --nocompile"
            fi
            ;;
        *)
            die "Invalid --gpu mode: $GPU_MODE"
            ;;
    esac
}

# Find free TCP port in server mode
is_port_busy() {
    p="$1"
    if command -v ss >/dev/null 2>&1; then
        ss -ltn 2>/dev/null | grep -q ":${p}[[:space:]]"
        return $?
    elif command -v netstat >/dev/null 2>&1; then
        netstat -ltn 2>/dev/null | grep -q ":${p}[[:space:]]"
        return $?
    fi
    return 1
}

if [ "$MODE" = "server" ]; then
    while is_port_busy "$PORT"; do
        warn "Port $PORT is already in use, trying $((PORT + 1))..."
        PORT=$((PORT + 1))
        [ "$PORT" -le 8099 ] || die "No free ports found in range 8080-8099"
    done
fi

# Cleanup trap for ephemeral sandbox, RAM staging, and server child signal forwarding
TMP_SANDBOX=""
RAM_BIN=""
CHILD_PID=""
cleanup() {
    if [ -n "$CHILD_PID" ]; then
        kill -TERM "$CHILD_PID" 2>/dev/null || true
        wait "$CHILD_PID" 2>/dev/null || true
    fi
    if [ -n "$RAM_BIN" ] && [ -f "$RAM_BIN" ]; then
        rm -f "$RAM_BIN"
    fi
    if [ -n "$TMP_SANDBOX" ] && [ -d "$TMP_SANDBOX" ]; then
        rm -rf "$TMP_SANDBOX"
    fi
}
trap cleanup EXIT INT TERM HUP

EXEC_BIN="$MODEL_BIN"
if [ "$USE_RAM" = "1" ]; then
    [ -d /dev/shm ] || die "--ram requires /dev/shm (Linux tmpfs)"
    model_bytes="$(wc -c < "$MODEL_BIN" | tr -d ' ')"
    model_mib=$((model_bytes / 1048576))
    shm_avail_mib="$(df -Pm /dev/shm | awk 'NR==2 {print $4}')"
    req_mib=$((model_mib + 256))
    if [ "$shm_avail_mib" -lt "$req_mib" ]; then
        die "Insufficient /dev/shm space: ${shm_avail_mib} MiB free, need ${req_mib} MiB"
    fi
    RAM_BIN="/dev/shm/ai_portable.$$.llamafile.exe"
    printf 'Staging model into RAM (%s MiB)...\n' "$model_mib" >&2
    cp "$MODEL_BIN" "$RAM_BIN"
    EXEC_BIN="$RAM_BIN"
fi

LOG_FLAG=""
if [ "$ZERO_TRACE" = "1" ]; then
    TMP_SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/ai_portable.XXXXXX")"
    export HOME="$TMP_SANDBOX"
    export XDG_CACHE_HOME="$TMP_SANDBOX/.cache"
    LOG_FLAG="--log-disable"
fi

# Resolve system prompt path
PROMPT_PATH=""
if [ "$EXPLICIT_PROMPT" = "1" ]; then
    [ -f "$CUSTOM_PROMPT" ] || die "Prompt file not found: $CUSTOM_PROMPT"
    PROMPT_PATH="$CUSTOM_PROMPT"
elif [ "$MODE" = "server" ] && [ -f "$SCRIPT_DIR/config/system_prompts/systems_engineer.json" ]; then
    PROMPT_PATH="$SCRIPT_DIR/config/system_prompts/systems_engineer.json"
elif [ -n "$AI_SYSTEM_PROMPT" ] && [ -f "$SCRIPT_DIR/$AI_SYSTEM_PROMPT" ]; then
    PROMPT_PATH="$SCRIPT_DIR/$AI_SYSTEM_PROMPT"
fi

GPU_FLAGS="$(resolve_gpu_flags)"

# Build mode-specific flags (prepend before "$@" passthrough args)
case "$MODE" in
    server)
        set -- --server --host "$HOST" --port "$PORT" "$@"
        if [ "$HEADLESS" = "1" ]; then
            set -- --nobrowser "$@"
        fi
        if [ -n "$PROMPT_PATH" ]; then
            set -- --system-prompt-file "$PROMPT_PATH" "$@"
        fi
        printf 'AI_Portable [server] -> http://%s:%s (threads=%s, ctx=%s, zero_trace=%s)\n' \
            "$HOST" "$PORT" "$THREADS" "$CTX_SIZE" "$ZERO_TRACE" >&2
        ;;
    chat)
        set -- --chat "$@"
        if [ -n "$PROMPT_PATH" ]; then
            set -- -f "$PROMPT_PATH" "$@"
        fi
        printf 'AI_Portable [chat] -> model=%s (threads=%s, ctx=%s, zero_trace=%s)\n' \
            "$(basename "$MODEL_BIN")" "$THREADS" "$CTX_SIZE" "$ZERO_TRACE" >&2
        ;;
    cli)
        set -- --cli "$@"
        if [ "$EXPLICIT_PROMPT" = "1" ] && [ -n "$PROMPT_PATH" ]; then
            set -- -f "$PROMPT_PATH" "$@"
        fi
        ;;
esac

rc=0
if [ "$MODE" = "server" ]; then
    # Run in background + wait so INT/TERM traps fire immediately and forward to child
    # shellcheck disable=SC2086
    sh "$EXEC_BIN" $GPU_FLAGS $LOG_FLAG -t "$THREADS" -tb "$THREADS" -c "$CTX_SIZE" "$@" &
    CHILD_PID=$!
    wait "$CHILD_PID" || rc=$?
    CHILD_PID=""
else
    # Foreground execution preserves TTY stdin for interactive chat/cli
    # shellcheck disable=SC2086
    sh "$EXEC_BIN" $GPU_FLAGS $LOG_FLAG -t "$THREADS" -tb "$THREADS" -c "$CTX_SIZE" "$@" || rc=$?
fi
exit "$rc"
