#!/bin/sh
set -eu

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
ROOT_DIR="$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)"
CHECKSUMS_FILE="$ROOT_DIR/checksums/SHA256SUMS"

pass() { printf '[PASS] %s\n' "$1"; }
fail() { printf '[FAIL] %s\n' "$1" >&2; exit 1; }

printf '=== AI_Portable Verification Suite ===\n'

# 1. Ventoy guard check
[ -f "$ROOT_DIR/.ventoyignore" ] || fail "Missing .ventoyignore"
pass "Ventoy ignore guard present"

# 2. SHA-256 integrity check
[ -f "$CHECKSUMS_FILE" ] || fail "Missing $CHECKSUMS_FILE"
if command -v sha256sum >/dev/null 2>&1; then
    (cd "$ROOT_DIR" && sha256sum -c "$CHECKSUMS_FILE" >/dev/null) || fail "SHA-256 checksum mismatch"
    pass "SHA-256 integrity verified"
else
    printf '[WARN] sha256sum not found; skipping checksum validation\n'
fi

# 3. Locate model binary
MODEL_BIN=""
for f in "$ROOT_DIR"/models/*.llamafile*; do
    [ -f "$f" ] || continue
    MODEL_BIN="$f"
    break
done
[ -n "$MODEL_BIN" ] || fail "No model binary found in models/"

# 4. APE / POSIX execution check
VER="$(sh "$MODEL_BIN" --version 2>/dev/null || true)"
[ -n "$VER" ] || fail "Failed to execute $MODEL_BIN via sh"
pass "APE execution OK ($VER)"

# 5. CLI deterministic smoke test & zero-trace audit
BEFORE_COUNT="$(find "${TMPDIR:-/tmp}" -maxdepth 1 -name 'ai_portable.*' 2>/dev/null | wc -l | tr -d ' ')"
CLI_OUT="$(sh "$ROOT_DIR/ai.sh" cli -p "Reply with exactly: OK" -n 8 --temp 0 --no-display-prompt 2>&1)" || fail "CLI smoke test failed"
printf '%s\n' "$CLI_OUT" | grep -E "load time|eval time" || true
AFTER_COUNT="$(find "${TMPDIR:-/tmp}" -maxdepth 1 -name 'ai_portable.*' 2>/dev/null | wc -l | tr -d ' ')"
[ "$BEFORE_COUNT" = "$AFTER_COUNT" ] || fail "Ephemeral sandbox leaked in ${TMPDIR:-/tmp}"
pass "CLI smoke inference & zero-trace cleanup verified"

# 6. HTTP server + OpenAI API health check
if command -v curl >/dev/null 2>&1; then
    TEST_PORT="18080"
    SRV_LOG="$(mktemp "${TMPDIR:-/tmp}/ai_verify_srv.XXXXXX")"
    sh "$ROOT_DIR/ai.sh" server --headless --port "$TEST_PORT" >"$SRV_LOG" 2>&1 &
    SRV_PID=$!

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
    printf '[WARN] curl not found; skipping HTTP API check\n'
fi

printf '=== All checks passed ===\n'
