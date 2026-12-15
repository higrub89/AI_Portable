#!/bin/sh
set -eu

# shellcheck disable=SC1007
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
AI_OPEN_BROWSER="auto"
AI_PROFILE="none"
AI_SYSTEM_PROMPT=""
AI_WEB_PATH="web"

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
  verify          Run integrity, inference, and sandbox cleanup verification suite

Options:
  --model NAME    Select model binary in models/ by substring
  --port PORT     HTTP port for server mode (default: 8080, auto-fallback +19)
  --lan           Bind to 0.0.0.0 instead of 127.0.0.1 (unauthenticated!)
  --headless      Do not open browser automatically (--nobrowser)
  --ctx N         Override context size (default: auto by available RAM)
  --threads N     Override CPU threads (default: physical cores)
  --gpu MODE      auto | disable | nvidia | amd | apple
  --ram           Stage model binary into /dev/shm (tmpfs) before running
  --profile NAME  System prompt profile in config/system_prompts/<NAME>.txt (or "none")
  --prompt FILE   Custom system prompt file path (.txt or .json, or "none")
  --ui DIR        Web UI directory for server mode ("web", "builtin", or path)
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
CUSTOM_PROFILE=""
EXPLICIT_PROFILE="0"
WEB_UI="$AI_WEB_PATH"
EXPLICIT_WEB_UI="0"
HOST="$AI_HOST"
PORT="$AI_PORT"
GPU_MODE="$AI_GPU_MODE"
CTX_SIZE="$AI_CTX_SIZE"
THREADS="$AI_THREADS"
ZERO_TRACE="$AI_ZERO_TRACE"

# Resolve default headless behavior from AI_OPEN_BROWSER
HEADLESS="0"
case "$AI_OPEN_BROWSER" in
    0)
        HEADLESS="1"
        ;;
    1)
        HEADLESS="0"
        ;;
    auto)
        if [ "$(uname -s)" != "Darwin" ] && [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then
            HEADLESS="1"
        fi
        ;;
    *)
        warn "Unknown AI_OPEN_BROWSER value '$AI_OPEN_BROWSER'; defaulting to headless"
        HEADLESS="1"
        ;;
esac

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
        --profile)
            [ "$i" -lt "$orig_argc" ] || die "Missing value for --profile"
            CUSTOM_PROFILE=$1; EXPLICIT_PROFILE="1"; shift; i=$((i + 1))
            ;;
        --prompt)
            [ "$i" -lt "$orig_argc" ] || die "Missing value for --prompt"
            CUSTOM_PROMPT=$1; EXPLICIT_PROMPT="1"; shift; i=$((i + 1))
            ;;
        --ui)
            [ "$i" -lt "$orig_argc" ] || die "Missing value for --ui"
            WEB_UI=$1; EXPLICIT_WEB_UI="1"; shift; i=$((i + 1))
            ;;
        --no-sandbox)
            ZERO_TRACE="0"
            ;;
        *)
            set -- "$@" "$arg"
            ;;
    esac
done

case "$PORT" in
    ''|*[!0-9]*) die "Invalid --port value: $PORT" ;;
esac

# Discover model in models/
model_matches_filter() {
    f="$1"
    if [ -z "$MODEL_FILTER" ]; then
        return 0
    fi
    case "$(basename "$f")" in
        *"$MODEL_FILTER"*) return 0 ;;
        *) return 1 ;;
    esac
}

select_model() {
    matches=0
    selected=""
    for f in "$MODELS_DIR"/*.llamafile*; do
        [ -f "$f" ] || continue
        model_matches_filter "$f" || continue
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
            model_matches_filter "$f" || continue
            idx=$((idx + 1))
            printf '  [%d] %s\n' "$idx" "$(basename "$f")" >&2
        done
        printf 'Select model [1-%d] (default 1): ' "$idx" >&2
        read -r choice
        if [ -n "$choice" ]; then
            case "$choice" in
                *[!0-9]*) die "Invalid model selection: $choice" ;;
            esac
            if [ "$choice" -lt 1 ] || [ "$choice" -gt "$idx" ]; then
                die "Model selection out of range [1-$idx]: $choice"
            fi
            idx=0
            for f in "$MODELS_DIR"/*.llamafile*; do
                [ -f "$f" ] || continue
                model_matches_filter "$f" || continue
                idx=$((idx + 1))
                if [ "$idx" -eq "$choice" ]; then
                    selected="$f"
                    break
                fi
            done
        fi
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
        if command -v vm_stat >/dev/null 2>&1; then
            avail_mib="$(vm_stat 2>/dev/null | awk '
                /page size of/ {
                    for (i = 1; i <= NF; i++) if ($i ~ /^[0-9]+$/) { ps = $i; break }
                }
                /^Pages free:|^Pages inactive:|^Pages speculative:|^Pages purgeable:/ {
                    val = $NF; gsub(/[^0-9]/, "", val); pages += val
                }
                END {
                    if (ps > 0 && pages > 0) printf "%d\n", int((pages * ps) / 1048576)
                }
            ')"
            if [ -n "$avail_mib" ] && [ "$avail_mib" -gt 0 ] 2>/dev/null; then
                printf '%s\n' "$avail_mib"
                return
            fi
        fi
        bytes="$(sysctl -n hw.memsize 2>/dev/null || echo 0)"
        if [ "$bytes" -gt 0 ] 2>/dev/null; then
            printf '%s\n' $((bytes / 1048576))
            return
        fi
    fi
    printf '4096\n'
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

# Check if TCP port is listening (Linux + macOS/BSD)
is_port_busy() {
    p="$1"
    if [ "$(uname -s)" = "Darwin" ]; then
        if command -v lsof >/dev/null 2>&1; then
            lsof -nP -iTCP:"$p" -sTCP:LISTEN >/dev/null 2>&1
            return $?
        elif command -v netstat >/dev/null 2>&1; then
            netstat -an -p tcp 2>/dev/null | grep -E "(\.|:${p})[[:space:]].*LISTEN" >/dev/null 2>&1
            return $?
        fi
        return 1
    fi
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
    START_PORT="$PORT"
    MAX_PORT=$((START_PORT + 19))
    while is_port_busy "$PORT"; do
        warn "Port $PORT is already in use, trying $((PORT + 1))..."
        PORT=$((PORT + 1))
        [ "$PORT" -le "$MAX_PORT" ] || die "No free ports found in range ${START_PORT}-${MAX_PORT}"
    done
fi

# Cleanup trap for ephemeral sandbox, RAM staging, generated prompt JSON, and server child
TMP_SANDBOX=""
TMP_PROMPT_JSON=""
RAM_BIN=""
CHILD_PID=""
# shellcheck disable=SC2329
cleanup() {
    if [ -n "$CHILD_PID" ]; then
        kill -TERM "$CHILD_PID" 2>/dev/null || true
        wait "$CHILD_PID" 2>/dev/null || true
    fi
    if [ -n "$RAM_BIN" ] && [ -f "$RAM_BIN" ]; then
        rm -f "$RAM_BIN"
    fi
    if [ -n "$TMP_PROMPT_JSON" ] && [ -f "$TMP_PROMPT_JSON" ]; then
        rm -f "$TMP_PROMPT_JSON"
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

# Resolve system prompt path (single .txt source of truth)
# Precedence: --prompt > --profile > AI_SYSTEM_PROMPT > AI_PROFILE
resolve_rel_path() {
    p="$1"
    case "$p" in
        /*) printf '%s\n' "$p" ;;
        *)  printf '%s/%s\n' "$SCRIPT_DIR" "$p" ;;
    esac
}

PROMPT_PATH=""
if [ "$EXPLICIT_PROMPT" = "1" ]; then
    if [ -n "$CUSTOM_PROMPT" ] && [ "$CUSTOM_PROMPT" != "none" ]; then
        if [ -f "$CUSTOM_PROMPT" ]; then
            PROMPT_PATH="$CUSTOM_PROMPT"
        elif [ -f "$SCRIPT_DIR/$CUSTOM_PROMPT" ]; then
            PROMPT_PATH="$SCRIPT_DIR/$CUSTOM_PROMPT"
        else
            die "Prompt file not found: $CUSTOM_PROMPT"
        fi
    fi
elif [ "$EXPLICIT_PROFILE" = "1" ]; then
    if [ -n "$CUSTOM_PROFILE" ] && [ "$CUSTOM_PROFILE" != "none" ]; then
        cand="$SCRIPT_DIR/config/system_prompts/${CUSTOM_PROFILE}.txt"
        [ -f "$cand" ] || die "Profile prompt not found: $cand"
        PROMPT_PATH="$cand"
    fi
elif [ -n "$AI_SYSTEM_PROMPT" ] && [ "$AI_SYSTEM_PROMPT" != "none" ]; then
    cand="$(resolve_rel_path "$AI_SYSTEM_PROMPT")"
    [ -f "$cand" ] || die "Configured AI_SYSTEM_PROMPT not found: $cand"
    PROMPT_PATH="$cand"
elif [ -n "$AI_PROFILE" ] && [ "$AI_PROFILE" != "none" ]; then
    cand="$SCRIPT_DIR/config/system_prompts/${AI_PROFILE}.txt"
    [ -f "$cand" ] || die "Configured AI_PROFILE not found: $cand"
    PROMPT_PATH="$cand"
fi

# Convert plain-text prompt into ephemeral JSON for llamafile --server
build_server_prompt_json() {
    src="$1"
    dst="$2"
    awk '
    BEGIN {
        ORS = ""
        for (i = 1; i < 32; i++) {
            c = sprintf("%c", i)
            if (i == 8) esc[c] = "\\b"
            else if (i == 9) esc[c] = "\\t"
            else if (i == 10) esc[c] = "\\n"
            else if (i == 12) esc[c] = "\\f"
            else if (i == 13) esc[c] = "\\r"
            else esc[c] = sprintf("\\u%04x", i)
        }
        printf "{\"prompt\":\""
    }
    {
        sub(/\r$/, "")
        line = $0
        out = ""
        n = length(line)
        for (j = 1; j <= n; j++) {
            ch = substr(line, j, 1)
            if (ch == "\\") out = out "\\\\"
            else if (ch == "\"") out = out "\\\""
            else if (ch in esc) out = out esc[ch]
            else out = out ch
        }
        if (NR > 1) printf "\\n"
        printf "%s", out
    }
    END {
        printf "\"}\n"
    }' "$src" > "$dst"
}

GPU_FLAGS="$(resolve_gpu_flags)"

# Build mode-specific flags (prepend before "$@" passthrough args)
case "$MODE" in
    server)
        if [ "$HOST" = "0.0.0.0" ]; then
            warn "SECURITY: Binding to 0.0.0.0 exposes the HTTP API and Web UI to your network WITHOUT authentication (llamafile 0.9.2 has no --api-key). Use only on trusted networks."
        fi
        set -- --server --host "$HOST" --port "$PORT" "$@"
        if [ "$HEADLESS" = "1" ]; then
            set -- --nobrowser "$@"
        fi
        if [ -n "$WEB_UI" ] && [ "$WEB_UI" != "builtin" ] && [ "$WEB_UI" != "none" ]; then
            RESOLVED_WEB_UI="$(resolve_rel_path "$WEB_UI")"
            if [ -d "$RESOLVED_WEB_UI" ]; then
                set -- --path "$RESOLVED_WEB_UI" "$@"
            elif [ "$EXPLICIT_WEB_UI" = "1" ]; then
                die "Web UI directory not found: $RESOLVED_WEB_UI"
            else
                warn "Configured AI_WEB_PATH not found ($RESOLVED_WEB_UI); falling back to built-in UI"
            fi
        fi
        if [ -n "$PROMPT_PATH" ]; then
            case "$PROMPT_PATH" in
                *.json)
                    SERVER_PROMPT="$PROMPT_PATH"
                    ;;
                *)
                    if [ -n "$TMP_SANDBOX" ]; then
                        TMP_PROMPT_JSON="$TMP_SANDBOX/system_prompt.json"
                    else
                        TMP_PROMPT_JSON="$(mktemp "${TMPDIR:-/tmp}/ai_portable_prompt.XXXXXX")"
                    fi
                    build_server_prompt_json "$PROMPT_PATH" "$TMP_PROMPT_JSON"
                    SERVER_PROMPT="$TMP_PROMPT_JSON"
                    ;;
            esac
            set -- --system-prompt-file "$SERVER_PROMPT" "$@"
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
        if { [ "$EXPLICIT_PROMPT" = "1" ] || [ "$EXPLICIT_PROFILE" = "1" ]; } && [ -n "$PROMPT_PATH" ]; then
            set -- -f "$PROMPT_PATH" "$@"
        fi
        ;;
    *)
        die "Unsupported mode: $MODE"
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
