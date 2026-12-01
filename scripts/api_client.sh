#!/bin/sh
set -eu

API_URL="${AI_API_URL:-http://127.0.0.1:8080/v1/chat/completions}"
MODEL_NAME="${AI_MODEL:-local}"
TEMPERATURE="${AI_TEMPERATURE:-0.2}"
MAX_TOKENS="${AI_MAX_TOKENS:-512}"

if [ "$#" -gt 0 ]; then
    PROMPT="$*"
elif [ ! -t 0 ]; then
    PROMPT="$(cat)"
else
    printf 'Usage: sh api_client.sh "Your prompt here"\n' >&2
    exit 1
fi

command -v curl >/dev/null 2>&1 || {
    printf 'api_client.sh: error: curl is required\n' >&2
    exit 1
}

# JSON-escape prompt using POSIX awk (handles quotes, backslashes, and all control chars 0x01..0x1f)
ESCAPED_PROMPT="$(printf '%s' "$PROMPT" | awk '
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
}
{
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
}')"

PAYLOAD=$(printf '{"model":"%s","temperature":%s,"max_tokens":%s,"messages":[{"role":"user","content":"%s"}]}' \
    "$MODEL_NAME" "$TEMPERATURE" "$MAX_TOKENS" "$ESCAPED_PROMPT")

TMP_BODY="$(mktemp "${TMPDIR:-/tmp}/ai_api_resp.XXXXXX")"
# shellcheck disable=SC2329
cleanup_api() {
    rm -f "$TMP_BODY"
}
trap cleanup_api EXIT INT TERM

HTTP_CODE="$(curl -sS -o "$TMP_BODY" -w '%{http_code}' "$API_URL" \
    -H "Content-Type: application/json" \
    -d "$PAYLOAD")" || {
    printf 'api_client.sh: error: request to %s failed\n' "$API_URL" >&2
    exit 1
}

if [ "$HTTP_CODE" -lt 200 ] || [ "$HTTP_CODE" -ge 300 ]; then
    printf 'api_client.sh: error: HTTP %s from %s\n' "$HTTP_CODE" "$API_URL" >&2
    cat "$TMP_BODY" >&2
    printf '\n' >&2
    exit 1
fi

if command -v jq >/dev/null 2>&1; then
    jq -r '.choices[0].message.content' < "$TMP_BODY"
elif command -v python3 >/dev/null 2>&1 && python3 --version >/dev/null 2>&1; then
    python3 -c 'import json,sys; print(json.load(sys.stdin)["choices"][0]["message"]["content"])' < "$TMP_BODY"
else
    cat "$TMP_BODY"
    printf '\n'
fi
