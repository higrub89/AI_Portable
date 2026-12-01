#!/bin/sh
set -eu

# shellcheck disable=SC1007
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
# shellcheck disable=SC1007
ROOT_DIR="$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)"
CHECKSUMS_FILE="$ROOT_DIR/checksums/SHA256SUMS"
MODELS_CHECKSUMS_FILE="$ROOT_DIR/checksums/MODELS.SHA256"

pass() { printf '[PASS] %s\n' "$1"; }
warn() { printf '[WARN] %s\n' "$1"; }
fail() { printf '[FAIL] %s\n' "$1" >&2; exit 1; }

printf '=== AI_Portable Verification Suite ===\n'

# 1. Ventoy guard check
[ -f "$ROOT_DIR/.ventoyignore" ] || fail "Missing .ventoyignore"
pass "Ventoy ignore guard present"

# 2. Prompt single-source-of-truth check (no duplicate .json beside .txt)
for txt in "$ROOT_DIR"/config/system_prompts/*.txt; do
    [ -f "$txt" ] || continue
    dup_json="${txt%.txt}.json"
    if [ -f "$dup_json" ]; then
        fail "Duplicate derived JSON prompt found alongside .txt: $(basename "$dup_json")"
    fi
done
pass "Prompt single source of truth (.txt only) verified"

# 3. SHA-256 integrity check (core scripts separated from 2+ GiB model binaries)
[ -f "$CHECKSUMS_FILE" ] || fail "Missing $CHECKSUMS_FILE"
if command -v sha256sum >/dev/null 2>&1; then
    (cd "$ROOT_DIR" && sha256sum -c "$CHECKSUMS_FILE" >/dev/null) || fail "SHA-256 checksum mismatch in checksums/SHA256SUMS"
    pass "Core script SHA-256 checksums verified"
else
    warn "sha256sum not found; skipping core checksum validation"
fi

# 4. Locate model binary & optionally verify model hash
MODEL_BIN=""
for f in "$ROOT_DIR"/models/*.llamafile*; do
    [ -f "$f" ] || continue
    MODEL_BIN="$f"
    break
done
[ -n "$MODEL_BIN" ] || fail "No model binary found in models/"

if [ "${AI_SKIP_MODEL_HASH:-0}" != "1" ] && [ -f "$MODELS_CHECKSUMS_FILE" ] && command -v sha256sum >/dev/null 2>&1; then
    MODEL_REL="models/$(basename "$MODEL_BIN")"
    if grep -q "$MODEL_REL" "$MODELS_CHECKSUMS_FILE"; then
        (cd "$ROOT_DIR" && grep "$MODEL_REL" "$MODELS_CHECKSUMS_FILE" | sha256sum -c - >/dev/null) || fail "Model SHA-256 checksum mismatch for $MODEL_REL"
        pass "Model SHA-256 checksum verified ($MODEL_REL)"
    else
        warn "Model $MODEL_REL not listed in checksums/MODELS.SHA256; skipping model hash check"
    fi
fi

# 5. APE / POSIX execution check
VER="$(sh "$MODEL_BIN" --version 2>/dev/null || true)"
[ -n "$VER" ] || fail "Failed to execute $MODEL_BIN via sh"
pass "APE execution OK ($VER)"

# 6. CLI deterministic smoke test & ephemeral sandbox cleanup check
BEFORE_TMP_COUNT="$(find "${TMPDIR:-/tmp}" -maxdepth 1 -name 'ai_portable.*' 2>/dev/null | wc -l | tr -d ' ')"
HAD_HOST_CACHE="0"
[ -e "${HOME:-}/.llamafile" ] && HAD_HOST_CACHE="1"

CLI_OUT="$(sh "$ROOT_DIR/ai.sh" cli -p "Reply with exactly: OK" -n 8 --temp 0 --no-display-prompt 2>&1)" || fail "CLI smoke test failed"
printf '%s\n' "$CLI_OUT" | grep -qi "OK" || fail "CLI smoke test output did not contain expected 'OK': $CLI_OUT"
printf '%s\n' "$CLI_OUT" | grep -E "load time|eval time" || true

AFTER_TMP_COUNT="$(find "${TMPDIR:-/tmp}" -maxdepth 1 -name 'ai_portable.*' 2>/dev/null | wc -l | tr -d ' ')"
[ "$BEFORE_TMP_COUNT" = "$AFTER_TMP_COUNT" ] || fail "Ephemeral sandbox leaked in ${TMPDIR:-/tmp}"
if [ "$HAD_HOST_CACHE" = "0" ] && [ -e "${HOME:-}/.llamafile" ]; then
    fail "Host ~/.llamafile was created during sandboxed execution"
fi
pass "CLI smoke inference (OK) & ephemeral sandbox cleanup verified"

# 7. HTTP server + OpenAI API health check
if command -v curl >/dev/null 2>&1; then
    TEST_PORT="${AI_VERIFY_PORT:-18080}"
    SRV_LOG="$(mktemp "${TMPDIR:-/tmp}/ai_verify_srv.XXXXXX")"
    sh "$ROOT_DIR/ai.sh" server --headless --port "$TEST_PORT" >"$SRV_LOG" 2>&1 &
    SRV_PID=$!

    # shellcheck disable=SC2329
    cleanup_srv() {
        kill "$SRV_PID" 2>/dev/null || true
        wait "$SRV_PID" 2>/dev/null || true
        rm -f "$SRV_LOG"
    }
    trap cleanup_srv EXIT INT TERM

    READY="0"
    tries=0
    while [ "$tries" -lt 60 ]; do
        if ! kill -0 "$SRV_PID" 2>/dev/null; then
            cat "$SRV_LOG" >&2
            fail "Server process exited prematurely"
        fi
        if curl -fsS "http://127.0.0.1:${TEST_PORT}/health" >/dev/null 2>&1; then
            READY="1"
            break
        fi
        sleep 1
        tries=$((tries + 1))
    done
    [ "$READY" = "1" ] || fail "HTTP server did not become ready within 60s"

    API_RES="$(AI_API_URL="http://127.0.0.1:${TEST_PORT}/v1/chat/completions" sh "$SCRIPT_DIR/api_client.sh" "Reply with OK")" || fail "API completion request failed"
    [ -n "$API_RES" ] || fail "Empty API response"
    pass "HTTP OpenAI API (/health & /v1/chat/completions) verified"

    cleanup_srv
    trap - EXIT INT TERM
else
    warn "curl not found; skipping HTTP API check"
fi

printf '=== All checks passed ===\n'
