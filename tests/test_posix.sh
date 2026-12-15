#!/bin/sh
set -eu

# shellcheck disable=SC1007
TEST_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
# shellcheck disable=SC1007
REPO_DIR="$(CDPATH= cd -- "$TEST_DIR/.." && pwd)"

PASS_COUNT=0
FAIL_COUNT=0

pass() {
    PASS_COUNT=$((PASS_COUNT + 1))
    printf '[PASS] %s\n' "$1"
}

fail() {
    FAIL_COUNT=$((FAIL_COUNT + 1))
    printf '[FAIL] %s\n' "$1" >&2
}

assert_contains() {
    haystack="$1"
    needle="$2"
    label="$3"
    case "$haystack" in
        *"$needle"*) pass "$label" ;;
        *) fail "$label (expected to contain: $needle | got: $haystack)" ;;
    esac
}

assert_not_contains() {
    haystack="$1"
    needle="$2"
    label="$3"
    case "$haystack" in
        *"$needle"*) fail "$label (did not expect: $needle | got: $haystack)" ;;
        *) pass "$label" ;;
    esac
}

TMP_WORK="$(mktemp -d "${TMPDIR:-/tmp}/ai_portable_test.XXXXXX")"
BG_PIDS=""
# shellcheck disable=SC2329
cleanup_all() {
    for p in $BG_PIDS; do
        kill "$p" 2>/dev/null || true
        wait "$p" 2>/dev/null || true
    done
    rm -rf "$TMP_WORK"
}
trap cleanup_all EXIT INT TERM

# Prepare isolated repo copy with mock llamafile
WORK_REPO="$TMP_WORK/repo"
mkdir -p "$WORK_REPO/models" "$WORK_REPO/config/system_prompts" "$WORK_REPO/scripts" "$WORK_REPO/checksums" "$WORK_REPO/web"
cp "$REPO_DIR/.ventoyignore" "$WORK_REPO/"
cp "$REPO_DIR/ai.sh" "$REPO_DIR/ai.ps1" "$REPO_DIR/ai.bat" "$WORK_REPO/"
cp "$REPO_DIR/config/defaults.env" "$WORK_REPO/config/"
cp "$REPO_DIR"/config/system_prompts/*.txt "$WORK_REPO/config/system_prompts/"
cp "$REPO_DIR"/scripts/*.sh "$WORK_REPO/scripts/"
cp "$REPO_DIR"/web/* "$WORK_REPO/web/"
cp "$REPO_DIR/checksums/SHA256SUMS" "$WORK_REPO/checksums/" 2>/dev/null || true

CAPTURE_FILE="$TMP_WORK/captured_args.txt"
CAPTURE_PROMPT="$TMP_WORK/captured_prompt.json"
CAPTURE_ENV="$TMP_WORK/captured_env.txt"

cat > "$WORK_REPO/models/Mock-Model-3B.llamafile.exe" <<EOF
#!/bin/sh
if [ "\${1:-}" = "--version" ]; then
    printf 'llamafile v0.9.2-mock\n'
    exit 0
fi
printf '%s\n' "\$*" > "$CAPTURE_FILE"
printf 'HOME=%s\nXDG_CACHE_HOME=%s\n' "\${HOME:-}" "\${XDG_CACHE_HOME:-}" > "$CAPTURE_ENV"
rm -f "$CAPTURE_PROMPT"
prev=""
for a in "\$@"; do
    if [ "\$prev" = "--system-prompt-file" ] && [ -f "\$a" ]; then
        cp "\$a" "$CAPTURE_PROMPT"
    fi
    prev="\$a"
done
case " \$* " in
    *" --cli "*)
        printf 'OK\n'
        printf 'load time = 10.00 ms\n'
        printf 'eval time = 5.00 ms\n'
        ;;
esac
EOF
chmod +x "$WORK_REPO/models/Mock-Model-3B.llamafile.exe"

printf '=== 1. Single-source prompt check ===\n'
dup_found=0
for txt in "$REPO_DIR"/config/system_prompts/*.txt; do
    [ -f "$txt" ] || continue
    if [ -f "${txt%.txt}.json" ]; then
        dup_found=1
        fail "Duplicate JSON found for $txt"
    fi
done
[ "$dup_found" -eq 0 ] && pass "No duplicate .json files alongside .txt prompts"

printf '=== 2. ai.sh default server mode (AI_PROFILE=none) ===\n'
sh "$WORK_REPO/ai.sh" server --headless --gpu disable --threads 4 --ctx 4096 >/dev/null 2>&1
args="$(cat "$CAPTURE_FILE")"
assert_contains "$args" "--server --host 127.0.0.1 --port 8080" "Default server host and port"
assert_contains "$args" "--nobrowser" "Headless passes --nobrowser"
assert_contains "$args" "--log-disable" "Zero-trace passes --log-disable"
assert_contains "$args" "-t 4 -tb 4 -c 4096" "Threads and ctx passed"
assert_not_contains "$args" "--system-prompt-file" "AI_PROFILE=none omits --system-prompt-file"

env_cap="$(cat "$CAPTURE_ENV")"
sandbox_home="$(printf '%s\n' "$env_cap" | awk -F= '/^HOME=/{print $2}')"
if [ -n "$sandbox_home" ] && [ ! -d "$sandbox_home" ]; then
    pass "Ephemeral sandbox cleaned up after exit"
else
    fail "Ephemeral sandbox not cleaned up: $sandbox_home"
fi

HAS_PYTHON3=0
if command -v python3 >/dev/null 2>&1 && python3 --version >/dev/null 2>&1; then
    HAS_PYTHON3=1
fi

printf '=== 3. ai.sh server mode with --profile java_dam (.txt -> ephemeral .json) ===\n'
sh "$WORK_REPO/ai.sh" server --headless --gpu disable --threads 4 --ctx 4096 --profile java_dam >/dev/null 2>&1
args="$(cat "$CAPTURE_FILE")"
assert_contains "$args" "--system-prompt-file" "--profile java_dam passes --system-prompt-file"
if [ -f "$CAPTURE_PROMPT" ]; then
    if [ "$HAS_PYTHON3" -eq 1 ]; then
        if python3 - "$CAPTURE_PROMPT" "$WORK_REPO/config/system_prompts/java_dam.txt" <<'PY'
import json, sys
with open(sys.argv[1], 'r', encoding='utf-8') as f:
    data = json.load(f)
with open(sys.argv[2], 'r', encoding='utf-8') as f:
    expected = f.read().replace('\r\n', '\n').rstrip('\n')
assert data['prompt'] == expected, f"Mismatch:\n{data['prompt']!r}\nvs\n{expected!r}"
PY
        then
            pass "Generated JSON matches java_dam.txt byte-for-byte"
        else
            fail "Generated JSON mismatch"
        fi
    else
        assert_contains "$(cat "$CAPTURE_PROMPT")" '"prompt":"Eres un asistente' "Generated JSON contains java_dam prompt"
    fi
else
    fail "Mock did not capture generated --system-prompt-file"
fi

printf '=== 4. ai.sh reads ALL defaults.env keys (including AI_SYSTEM_PROMPT in server) ===\n'
cat > "$WORK_REPO/config/defaults.env" <<'EOF'
AI_HOST="127.0.0.1"
AI_PORT="9123"
AI_DEFAULT_MODE="server"
AI_GPU_MODE="disable"
AI_CTX_SIZE="2048"
AI_THREADS="2"
AI_ZERO_TRACE="0"
AI_OPEN_BROWSER="0"
AI_PROFILE="none"
AI_SYSTEM_PROMPT="config/system_prompts/systems_engineer.txt"
EOF
sh "$WORK_REPO/ai.sh" >/dev/null 2>&1
args="$(cat "$CAPTURE_FILE")"
assert_contains "$args" "--server --host 127.0.0.1 --port 9123" "defaults.env AI_PORT and AI_DEFAULT_MODE respected"
assert_contains "$args" "--nobrowser" "defaults.env AI_OPEN_BROWSER=0 respected"
assert_contains "$args" "-t 2 -tb 2 -c 2048" "defaults.env AI_THREADS and AI_CTX_SIZE respected"
assert_not_contains "$args" "--log-disable" "defaults.env AI_ZERO_TRACE=0 disables --log-disable"
assert_contains "$args" "--system-prompt-file" "defaults.env AI_SYSTEM_PROMPT respected in server mode"
assert_contains "$(cat "$CAPTURE_PROMPT")" "Systems and Infrastructure Engineering" "AI_SYSTEM_PROMPT content converted to JSON"

# Restore default config
cp "$REPO_DIR/config/defaults.env" "$WORK_REPO/config/defaults.env"

printf '=== 5. ai.sh --lan security warning ===\n'
lan_err="$(sh "$WORK_REPO/ai.sh" server --lan --headless --gpu disable --threads 2 --ctx 2048 2>&1 >/dev/null || true)"
args="$(cat "$CAPTURE_FILE")"
assert_contains "$args" "--host 0.0.0.0" "--lan binds 0.0.0.0"
assert_contains "$lan_err" "WITHOUT authentication" "--lan emits unauthenticated warning"

printf '=== 6. ai.sh chat and cli modes ===\n'
sh "$WORK_REPO/ai.sh" chat --gpu disable --threads 2 --ctx 2048 --profile java_dam >/dev/null 2>&1
args="$(cat "$CAPTURE_FILE")"
assert_contains "$args" "--chat" "chat mode passes --chat"
assert_contains "$args" "java_dam.txt" "chat mode passes -f java_dam.txt"

sh "$WORK_REPO/ai.sh" cli --gpu disable --threads 2 --ctx 2048 -p "hi" >/dev/null 2>&1
args="$(cat "$CAPTURE_FILE")"
assert_contains "$args" "--cli" "cli mode passes --cli"
assert_contains "$args" "-p hi" "cli mode forwards passthrough args"
assert_not_contains "$args" "-f " "cli mode omits -f unless explicitly requested"

printf '=== 7. ai.sh model filter selection ===\n'
cp "$WORK_REPO/models/Mock-Model-3B.llamafile.exe" "$WORK_REPO/models/Special-Beta.llamafile.exe"
cat > "$WORK_REPO/models/Special-Beta.llamafile.exe" <<EOF
#!/bin/sh
printf 'SELECTED=Special-Beta\n' > "$CAPTURE_FILE"
EOF
chmod +x "$WORK_REPO/models/Special-Beta.llamafile.exe"
sh "$WORK_REPO/ai.sh" cli --model Special-Beta --gpu disable --threads 2 --ctx 2048 >/dev/null 2>&1
assert_contains "$(cat "$CAPTURE_FILE")" "SELECTED=Special-Beta" "--model substring selects matching binary"
rm -f "$WORK_REPO/models/Special-Beta.llamafile.exe"

printf '=== 8. ai.sh port fallback above 8099 & api_client.sh JSON escape (including form feed) ===\n'
if [ "$HAS_PYTHON3" -eq 1 ]; then
    # Start tiny echo HTTP server on 19050 for both port-busy test and api_client test
    python3 -c '
import http.server, json, socketserver

class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, fmt, *args): pass
    def do_GET(self):
        if self.path == "/health":
            self.send_response(200); self.end_headers(); self.wfile.write(b"{\"status\":\"ok\"}")
        else:
            self.send_response(404); self.end_headers()
    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0"))
        body = self.rfile.read(length)
        if self.path == "/error":
            self.send_response(400); self.end_headers(); self.wfile.write(b"{\"error\":\"bad_request\"}")
            return
        try:
            data = json.loads(body.decode("utf-8"))
            content = data["messages"][0]["content"]
            resp = json.dumps({"choices": [{"message": {"content": content}}]}).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(resp)
        except Exception as e:
            self.send_response(400)
            self.end_headers()
            self.wfile.write(str(e).encode("utf-8"))

socketserver.TCPServer.allow_reuse_address = True
with socketserver.TCPServer(("127.0.0.1", 19050), Handler) as httpd:
    httpd.serve_forever()
' &
    SRV_PID=$!
    BG_PIDS="$BG_PIDS $SRV_PID"
    sleep 1

    # Test port fallback when busy on 19050 (previously failed due to hardcoded 8099 cap!)
    if command -v ss >/dev/null 2>&1 || command -v netstat >/dev/null 2>&1 || command -v lsof >/dev/null 2>&1; then
        sh "$WORK_REPO/ai.sh" server --headless --gpu disable --threads 2 --ctx 2048 --port 19050 >/dev/null 2>&1
        args="$(cat "$CAPTURE_FILE")"
        assert_contains "$args" "--port 19051" "Port fallback works above 8099 (19050 -> 19051)"
    fi

    # Test api_client.sh with form feed (\f), backspace (\b), quotes, backslashes, tabs, newlines, Spanish UTF-8
    if command -v curl >/dev/null 2>&1; then
        TRICKY_INPUT="$(printf 'Linea "1" \\ \t\b\f\nEspañol: ñáéíóú')"
        API_OUT="$(AI_API_URL="http://127.0.0.1:19050/v1/chat/completions" sh "$WORK_REPO/scripts/api_client.sh" "$TRICKY_INPUT")"
        assert_contains "$API_OUT" "Linea \"1\" \\" "api_client.sh escapes quotes and backslashes"
        assert_contains "$API_OUT" 'Español: ñáéíóú' "api_client.sh preserves form-feed/control chars & UTF-8 without HTTP 400"

        ERR_OUT="$(AI_API_URL="http://127.0.0.1:19050/error" sh "$WORK_REPO/scripts/api_client.sh" "test" 2>&1 || true)"
        assert_contains "$ERR_OUT" "HTTP 400" "api_client.sh reports HTTP error status"
        assert_contains "$ERR_OUT" "bad_request" "api_client.sh surfaces error response body"
    fi

    kill "$SRV_PID" 2>/dev/null || true
    wait "$SRV_PID" 2>/dev/null || true
fi

printf '=== 9. verify.sh end-to-end with mock llamafile ===\n'
if [ "$HAS_PYTHON3" -eq 1 ] && command -v curl >/dev/null 2>&1; then
    cat > "$WORK_REPO/models/Mock-Model-3B.llamafile.exe" <<'EOF'
#!/bin/sh
if [ "${1:-}" = "--version" ]; then
    printf 'llamafile v0.9.2-mock\n'
    exit 0
fi
case " $* " in
    *" --cli "*)
        printf 'OK\nload time = 10 ms\neval time = 5 ms\n'
        exit 0
        ;;
    *" --server "*)
        port="8080"
        prev=""
        for a in "$@"; do
            if [ "$prev" = "--port" ]; then port="$a"; fi
            prev="$a"
        done
        exec python3 -c "
import http.server, json, socketserver
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        self.send_response(200); self.end_headers(); self.wfile.write(b'ok')
    def do_POST(self):
        n = int(self.headers.get('Content-Length', 0))
        _ = self.rfile.read(n)
        self.send_response(200); self.end_headers()
        self.wfile.write(json.dumps({'choices':[{'message':{'content':'OK'}}]}).encode())
socketserver.TCPServer.allow_reuse_address = True
with socketserver.TCPServer(('127.0.0.1', int('$port')), H) as s:
    s.serve_forever()
"
        ;;
esac
EOF
    chmod +x "$WORK_REPO/models/Mock-Model-3B.llamafile.exe"
    if command -v sha256sum >/dev/null 2>&1; then
        (cd "$WORK_REPO" && sha256sum ai.sh ai.ps1 ai.bat scripts/api_client.sh scripts/verify.sh > checksums/SHA256SUMS)
    fi
    if AI_VERIFY_PORT=19060 sh "$WORK_REPO/ai.sh" verify >/dev/null 2>&1; then
        pass "verify.sh passed end-to-end against mock llamafile"
    else
        fail "verify.sh failed against mock llamafile"
    fi
fi

printf '=== 10. Custom Web UI (--path & --ui builtin) ===\n'
sh "$WORK_REPO/ai.sh" server --gpu disable --threads 2 --ctx 2048 >/dev/null 2>&1
CAPTURED_UI="$(cat "$CAPTURE_FILE")"
assert_contains "$CAPTURED_UI" "--path $WORK_REPO/web" "ai.sh default server passes --path web"

sh "$WORK_REPO/ai.sh" server --ui builtin --gpu disable --threads 2 --ctx 2048 >/dev/null 2>&1
CAPTURED_BUILTIN="$(cat "$CAPTURE_FILE")"
assert_not_contains "$CAPTURED_BUILTIN" "--path" "ai.sh --ui builtin omits --path"

if [ -f "$REPO_DIR/web/index.html" ] && ! grep -qiE 'https?://' "$REPO_DIR/web/index.html"; then
    pass "web/index.html exists and has no external URLs (offline-safe)"
else
    fail "web/index.html missing or contains external URLs"
fi

printf '\nResults: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
